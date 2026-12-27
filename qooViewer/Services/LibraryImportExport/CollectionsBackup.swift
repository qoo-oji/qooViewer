import Foundation
import SwiftData

/// 保存データのコレクション(書き出しと読み込み)。
extension LibraryImportExportService {
    /// ライブラリ → コレクション → 本を、ストアの公開APIだけを経由して書き出す。
    ///
    /// レイアウトと違い「ファイルが見つからなかった本」を`ExportResult`へ積まない ―― 参考情報
    /// (パス・タイトル・追加日時)だけで書き出せるうえ、書き出しのたびに全冊ぶんのブックマーク
    /// 解決を走らせると、未接続のボリューム上の本があるだけで1件あたり秒単位ブロックしうる。
    /// 識別子を持たない古い行についてだけ、実体を1回探して補完する(exportLayoutsの同種の
    /// 処理と同じ理由)。
    ///
    /// 並びは追加日時の昇順で固定する。同じ内容のライブラリから書き出したJSONが毎回同じ並びに
    /// なり、差分を取りやすい(exportMetadataがbookID順に揃えているのと同じ理由)。
    ///
    /// 識別子を持たない行の実体探しと識別子の取得は、まとめて `FileSystem` の上で(2026-10-11 の規約監査。以前は 1 冊ごとにメインで
    /// 解いていた)。
    static func exportCollections(stores: Stores) async -> [ExportedLibrary] {
        // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。識別子の欄は後から埋める。
        var missing: [(path: [Int], bookID: String, bookmarkData: Data)] = []
        var libraries: [ExportedLibrary] = []
        // 手がかりは項目ごとの記録(窓口 C)から 1 回の問い合わせで。
        let anchors = stores.collections.records.anchorsNow(for: Array(stores.collections.knownBookIDs))
        for library in stores.collections.libraries {
            var collections: [ExportedCollection] = []
            // 並びそのものには指定を効かせない(applyingPins: false)。ここは差分を取りやすく
            // するための固定の並びで、画面の見え方とは別物。
            for collection in stores.collections.collections(in: library, sort: .dateAddedAscending, applyingPins: false) {
                var books: [ExportedCollectionBook] = []
                for item in stores.collections.items(in: collection, sort: .dateAddedAscending) {
                    let identifier = anchors[item.bookID]?.fileNodeIdentifier
                    if identifier == nil, let bookmark = anchors[item.bookID]?.bookmarkData {
                        missing.append(([libraries.count, collections.count, books.count], item.bookID, bookmark))
                    }
                    books.append(ExportedCollectionBook(
                        bookID: item.bookID,
                        inodeNumber: identifier?.inodeNumber,
                        volumeDeviceNumber: identifier?.volumeDeviceNumber,
                        volumeUUID: identifier?.volumeUUID,
                        title: item.title,
                        addedAt: item.addedAt
                    ))
                }
                collections.append(ExportedCollection(
                    name: collection.name,
                    createdAt: collection.createdAt,
                    autoFolderPath: collection.autoFolderPath,
                    autoFolderSyncs: collection.isSynced ? true : nil,
                    books: books
                ))
            }
            libraries.append(ExportedLibrary(
                // 既定のライブラリは表示言語の見出しで書き出す(DBの文字列は表示に使って
                // いないため。LibraryRow.displayName参照)。
                name: library.displayName(language: AppLanguage.currentLocale),
                usesDefaultName: library.usesDefaultName,
                coverAspectRatio: library.coverAspectRatio.rawValue,
                coverCropAnchor: library.coverCropAnchor.rawValue,
                coverFit: library.coverFit.rawValue,
                // 常に先頭/末尾の指定は**名前で**書き出す(ExportedLibrary.pinnedFirstCollection)。
                pinnedFirstCollection: stores.collections.pinnedFirstCollection(in: library)?.name,
                pinnedLastCollection: stores.collections.pinnedLastCollection(in: library)?.name,
                collections: collections
            ))
        }

        let bookmarks = missing.map { (bookID: $0.bookID, data: $0.bookmarkData) }
        let volumes = ItemStatus.Volumes.current()
        let identifiers = await FileSystem.each(bookmarks, at: \.bookID) { pending, access -> FileNodeIdentifier? in
            guard let url = ItemStatus.judge(
                .init(recordedPath: pending.bookID, bookmark: pending.data), volumes: volumes, access: access).trackedURL
            else { return nil }
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            return FileNodeIdentifier.current(for: url, access: access)
        }
        for (pending, identifier) in zip(missing, identifiers) {
            guard let identifier = identifier ?? nil else { continue }
            let (l, c, b) = (pending.path[0], pending.path[1], pending.path[2])
            libraries[l].collections[c].books[b].fileNodeIdentifier = identifier
            stores.collections.records.backfill(pending.bookID, identifier: identifier, recording: .kept)  // コレクションの行は常に記録する
        }
        return libraries
    }

    /// JSONの中のコレクションの位置(何番目のライブラリの何番目のコレクションか)。
    struct CollectionPosition: Hashable {
        let library: Int
        let collection: Int
    }

    /// 手がかりから、コレクションへ登録する材料を作る。見つからない本は `.some(nil)`、応答しない場所の本は nil。
    ///
    /// **`FileSystem` の上で走る**(applyCollectionsのコメント参照)。以前は `@concurrent` で協調スレッドプールの上を走り、応答しない共有の
    /// 本があるとプールのスレッドを塞いだ(同じ形の `CollectionStore.makePendingItems` は先に FileSystem へ移してあった。2026-10-11 の
    /// 規約監査で揃えた)。
    ///
    /// **ブックマークを解決したURLは、アクセスを開始してから触る**(監査で指摘 2026-09-13)。
    /// 以前は開始しないまま存在確認とブックマークの生成をしていたので、許可済みフォルダの外に
    /// ある本は、実在して有効なブックマークもあるのに「見つからない」として飛ばされえた。
    /// 見つからなかったブックマークは次の候補へ進む(以前は最初の1件目が解決できた
    /// 時点で打ち切り、それが消えた場所を指していても次を試さなかった)。
    static func makePendingItems(
        for hints: [BookLocatorHints]
    ) async -> [CollectionStore.PendingItem??] {
        let volumes = ItemStatus.Volumes.current()
        return await FileSystem.each(hints, at: \.bookID) { hint, access in
            var item: CollectionStore.PendingItem?
            firstLocated(hint, volumes: volumes, access: access) { url, access in
                item = CollectionStore.makePendingItem(for: url, access: access)
                return item != nil
            }
            return item
        }
    }

    /// ライブラリ → コレクション → 本を取り込む。
    ///
    /// - overwrite: 既存のライブラリ・コレクション・登録をすべて消してから入れ直す
    ///   (カバー画像のファイルも消える)。
    /// - merge: 同じ名前のライブラリ/コレクションがあればそこへ合流し、無ければ作る。
    ///   同じコレクションに同じ本は入らない(CollectionStore.addがパス・iノードで弾く)。
    ///
    /// 取り込んだ本のカバーは`CollectionCoverStatus.pending`のまま置く。実際の抽出は
    /// ウェルカム画面の`CollectionCoverExtractor.refill()`が行う ―― 取り込みの最中に
    /// 全冊ぶんの本を開き始めると、件数によっては終わりが見えなくなるため。
    ///
    /// ■ 本の場所の解決は、先にまとめてメインアクターの外で行う(監査で指摘 2026-09-13)
    /// 以前は本1冊ごとに、メインアクター上で各ストアのブックマークを解決して存在を確かめ、
    /// さらにブックマークを作り直していた。数千冊のJSONで、到達できないボリュームを指す
    /// ブックマークが混ざると、1冊あたり秒単位でメインが止まり、取り込み中の表示すら出ない。
    /// いまは(1)メインで各ストアから**ブックマークのバイト列だけ**を集め(bookLocatorHints)、
    /// (2)解決・存在確認・ブックマークの生成を外で済ませ(makePendingItems)、(3)メインへ
    /// 戻って行を作る。
    ///
    /// 手がかりは**上書きで消す前に**集める。以前は消してから探していたので、コレクション自身の
    /// 登録の手がかりが上書きのときには必ず空振りしていた(いまは項目ごとの記録 ―― 窓口 C ―― で、行を消しても残る)。
    ///
    /// **`libraries`が空なら何もしない**(上書きでも消さない)。アプリ自身は必ずライブラリを
    /// 1つ以上書き出す(CollectionStore.ensureDefaultLibrary)ので、空の配列は手で編集した
    /// ファイルにしか現れない。そこへ前のファイルで選んだ「上書き」が残っていると、何も
    /// 取り込まれないまま全コレクションと表紙が消えていた(監査で指摘 2026-09-13)。
    static func applyCollections(
        _ libraries: [ExportedLibrary], policy: ImportPolicy,
        stores: Stores,
        summary: inout ImportSummary
    ) async {
        guard !libraries.isEmpty else { return }

        // (1) 手がかりを集める(メイン。DBを読むだけ)。本はJSONの並びどおりに平らに並べ、
        //     どのコレクションの何冊目からかを控えておく ―― 下のループはライブラリを作れずに
        //     飛ばすことがあるので、順に読み出す形にするとそこから先が1冊ずつずれる。
        var hints: [BookLocatorHints] = []
        var startIndexByCollection: [CollectionPosition: Int] = [:]
        // 手がかりは項目ごとの記録(窓口 C。コレクションの本の手がかりも同じ記録)。
        let records = stores.collections.records
        for (libraryIndex, exportedLibrary) in libraries.enumerated() {
            for (collectionIndex, exportedCollection) in exportedLibrary.collections.enumerated() {
                startIndexByCollection[CollectionPosition(library: libraryIndex, collection: collectionIndex)] = hints.count
                for book in exportedCollection.books {
                    hints.append(bookLocatorHints(
                        bookID: book.bookID, fileNodeIdentifier: book.fileNodeIdentifier, records: records
                    ))
                }
            }
        }
        // (2) 解決と登録の材料づくり(外)。
        let resolved = await makePendingItems(for: hints)
        // 自動登録フォルダを実体のパスにする(外。CollectionStore.AutoFolder ―― ほかの入り口と同じく、実体のパスで書く)。
        // 入れないフォルダ(繋がっていないボリューム・ネットワークの共有。BackupFolderPaths.shouldImport)は確かめない。
        // マウントの一覧は MNT_NOWAIT で、応答しない共有でも止まらない。
        let mounts = FileSystem.volumes()
        let candidates = Array(Set(libraries.flatMap { $0.collections.compactMap(\.autoFolderPath) }.filter { !$0.isEmpty }))
        // 有無の確かめも外で(表 2 の 5)。
        let folders = await FileSystem.each(candidates, at: \.self) { path, access -> CollectionStore.AutoFolder? in
            guard BackupFolderPaths.shouldImport(path, mounts: mounts, access: access) else { return nil }
            return .canonicalBlocking(URL(fileURLWithPath: path, isDirectory: true), mounts: mounts, access: access)
        }
        var autoFolders: [String: CollectionStore.AutoFolder] = [:]
        for case (let path, let folder??) in zip(candidates, folders) { autoFolders[path] = folder }

        // 応答しない場所の本は「見つからない」と区別する。**上書きでは、1 冊でもあれば何もしない** ―― 消してから入れ直すので、入れられない本の
        // 分だけコレクションが減る(応答が戻ってから読み込み直せばよい)。
        summary.collectionsNotRespondingPaths = zip(hints, resolved).filter { $1 == nil }.map(\.0.bookID)
            + zip(candidates, folders).filter { $1 == nil }.map(\.0)
        if policy == .overwrite, !summary.collectionsNotRespondingPaths.isEmpty {
            summary.didKeepCollections = true
            return
        }

        // (3) ここからメイン。
        if policy == .overwrite {
            stores.collections.deleteAll()
        }
        // 上書きの後始末に使う(下の「空のライブラリを片付ける」参照)。
        var touchedLibraryIDs: Set<UUID> = []

        for (libraryIndex, exportedLibrary) in libraries.enumerated() {
            let name = exportedLibrary.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            // 同名のライブラリがあれば合流する。JSON側に同名のライブラリが2つあった場合も、
            // 2つ目は1つ目へ合流する(createLibraryが重複を作らないため)。
            let library: LibraryRow
            // その名前そのもののグループがあれば、そちらへ(利用者が「ライブラリ」と名付けたグループがあるなら、古い JSON の
            // 「ライブラリ」は既定のグループではなくそこへ入る)。無ければ、既定のグループは全言語の既定名と以前の既定名で
            // 合流させる ―― 英語環境で書き出した既定のグループが、日本語環境の既定のグループへ入るように
            // (LibraryRow.importMergeNames)。
            let exact = stores.collections.libraries.first {
                !$0.usesDefaultName && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == name
            }
            // 既定のグループかどうかが JSON に書いてあれば(2026-12-05 から。ExportedLibrary.usesDefaultName)、それで決める:
            // 既定のグループなら手元の既定のグループへ、そうでなければ名前そのもののグループにだけ合流する。書いていない
            // 古い JSON は、名前で決める。
            let merged: LibraryRow? = switch exportedLibrary.usesDefaultName {
            case true?: stores.collections.libraries.first(where: \.usesDefaultName) ?? exact
            case false?: exact
            case nil: exact ?? stores.collections.libraries.first(where: { $0.importMergeNames.contains(name) })
            }
            if let existing = merged {
                library = existing
            } else if let created = stores.collections.createLibrary(name: name) {
                library = created
                summary.collectionsImportedLibraries += 1
            } else if let occupant = stores.collections.libraries.first(where: { $0.occupiedNames.contains(name) }) {
                // その名前では作れない = 既定のグループが塞いでいる名前(利用者が「コレクショングループ」と名付けていたグループ。
                // 11 回目のコードレビュー: 黙って読み飛ばし、そのグループのコレクションが全部落ちた)。塞いでいるグループへ入れる。
                library = occupant
            } else {
                continue
            }
            touchedLibraryIDs.insert(library.id)
            // カバーの見せ方はJSONにあるときだけ上書きする(古いJSON・未知の値では触らない)。
            // 合流先が既存のライブラリでも書き替える ―― 保存データの取り込みは「向こうの状態を
            // 再現する」ものなので、名前だけ合流させて見た目が元のまま、では復元にならない。
            let importedAspect = exportedLibrary.coverAspectRatio
                .flatMap(CoverAspectRatio.init(rawValue:))
            let importedAnchor = CoverCropAnchor.stored(exportedLibrary.coverCropAnchor)
            let importedFit = exportedLibrary.coverFit.flatMap(CoverFit.init(rawValue:))
            if importedAspect != nil || importedAnchor != nil || importedFit != nil {
                stores.collections.setCoverAppearance(
                    library, aspectRatio: importedAspect, anchor: importedAnchor, fit: importedFit
                )
            }

            for (collectionIndex, exportedCollection) in exportedLibrary.collections.enumerated() {
                let collectionName = exportedCollection.name
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !collectionName.isEmpty,
                      let startIndex = startIndexByCollection[
                          CollectionPosition(library: libraryIndex, collection: collectionIndex)
                      ]
                else { continue }

                var pending: [CollectionStore.PendingItem] = []
                var resolvedPaths: Set<String> = []
                for (offset, book) in exportedCollection.books.enumerated() {
                    // (2)で解決済み。
                    //
                    // ユーザー要望: JSONのファイルパスは参考情報。まずファイルノード識別子を
                    // 手がかりに、ローカルに保存済みのセキュリティスコープ付きブックマークから
                    // 現在のURLを解決する(bookLocatorHints参照)。
                    guard let answer = resolved[startIndex + offset] else { continue }
                    guard let item = answer else {
                        summary.collectionsSkippedBookIDs.append(book.bookID)
                        continue
                    }
                    guard !resolvedPaths.contains(item.url.path) else { continue }
                    pending.append(item)
                    resolvedPaths.insert(item.url.path)
                }
                // 1冊も見つからなかったコレクションは作らない(空のコレクションは作らない
                // というアプリ全体の方針。CollectionStore.createCollection参照)。**フォルダと同期するコレクションは別**
                // (4 回目のコードレビュー): フォルダが空でも在るコレクションなので、読み込めるフォルダがあれば本が無くても
                // 作る(中身は同期が入れる。作らないと、空のフォルダと同期していたコレクションが復元されない)。
                let restoresEmptySynced = exportedCollection.autoFolderSyncs == true
                    && exportedCollection.autoFolderPath.map { autoFolders[$0] != nil } == true
                guard !pending.isEmpty || restoresEmptySynced else { continue }

                if let existing = stores.collections.collections(in: library, sort: .nameAscending)
                    .first(where: {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == collectionName
                    }) {
                    // フォルダと同期している既存のコレクションへは足さない(ほかの入口と同じ。足しても、フォルダに無い本は
                    // 同期がすぐ外す ―― 2 回目のコードレビュー: 「N 冊読み込みました」と食い違った)。数にも入れない。
                    if !existing.isSynced, !pending.isEmpty {
                        summary.collectionsImportedBooks += stores.collections.add(pending, to: existing).count
                    }
                    // 既にあるコレクションへ混ぜる場合は、**こちらの設定を上書きしない**
                    // (まだ設定されていないときだけ入れる)。JSONを追加で取り込んだだけで、
                    // 手元で決めた自動登録フォルダが差し替わるのは筋が通らない。
                    if existing.autoFolderPath == nil {
                        // 既にあるコレクションへは、同期の印は入れない(手元で集めた本が、読み込んだだけで外れる。
                        // 2026-12-05 のコードレビュー)。フォルダだけ入れる(足すだけ)。
                        applyAutoFolder(
                            exportedCollection, to: existing, stores: stores, autoFolders: autoFolders, allowsSync: false)
                    }
                } else if let created = stores.collections.createCollection(
                    // 同期するコレクションにも、見つかった本はそのまま入れる(フォルダの外の本は、同期の確認の一覧で尋ねる ――
                    // ここで絞ると、リンク越しのフォルダ・読み込まれなかったフォルダで本が落ちる。docs/08)。
                    name: collectionName, in: library, items: pending,
                    allowsEmpty: restoresEmptySynced
                ) {
                    summary.collectionsImportedCollections += 1
                    summary.collectionsImportedBooks += stores.collections.items(in: created).count
                    applyAutoFolder(
                        exportedCollection, to: created, stores: stores, autoFolders: autoFolders, allowsSync: true)
                }
            }

            // 常に先頭/末尾の指定は、そのライブラリのコレクションを作り終えてから名前で
            // 引き直して設定する(applyPinnedCollections参照)。
            applyPinnedCollections(exportedLibrary, to: library, stores: stores)
        }

        // 上書きのときだけ: 取り込み先にならなかった空のライブラリを片付ける。
        // deleteAll()の直後にCollectionStore.reload()が「ライブラリは必ず1つ以上」を保つため
        // 既定の「Library」を作り直しており、JSON側にその名前が無いと空のまま残ってしまう。
        if policy == .overwrite {
            for library in stores.collections.libraries
            where !touchedLibraryIDs.contains(library.id) && stores.collections.collections(in: library).isEmpty {
                stores.collections.delete(library)
            }
        }
    }

    /// JSONに書かれていた自動登録フォルダを設定する(ExportedCollection.autoFolderPath参照)。
    /// 登録してよいかは、ほかのパスだけのフォルダの設定と同じ `BackupFolderPaths.shouldImport` で決める(applyCollections の (2) で
    /// 決め、入れるものだけを実体のパスにして `autoFolders` に入れてある): 繋がっているローカルの
    /// ボリュームでフォルダが無いものだけを落とし、繋がっていないボリューム・ネットワークのボリュームの上は確かめずに登録する。
    /// 以前は `fileExists` をメインでコレクションごとに呼んでいて、応答しない共有では 1 つあたり 30 秒〜無期限止まった
    /// (2026-10-25 のハング・クラッシュの監査 #10)。
    static func applyAutoFolder(
        _ exported: ExportedCollection, to collection: CollectionRow,
        stores: Stores, autoFolders: [String: CollectionStore.AutoFolder], allowsSync: Bool
    ) {
        // 入れるフォルダだけが、実体のパスにして `autoFolders` に入っている(applyCollections の (2))。
        guard let path = exported.autoFolderPath, let folder = autoFolders[path] else { return }
        stores.collections.setAutoFolder(folder, for: collection)
        // 同期するかも、**新しく作ったコレクションに**フォルダを入れたときだけ一緒に入れる(BookCollection.autoFolderSyncs。
        // 書かれていなければ足すだけ)。繋がっているローカルのボリュームに無いフォルダは、上の shouldImport が落としている。
        if allowsSync, exported.autoFolderSyncs == true { stores.collections.setAutoFolderSyncs(true, for: collection) }
    }

    /// JSONに書かれていた「常に先頭/末尾に表示するコレクション」を設定する
    /// (ExportedLibrary.pinnedFirstCollection参照。ユーザー要望 2026-09-10)。
    ///
    /// **名前で引き直す** ―― 取り込み側ではコレクションのidが作り直されるため。書かれていない、
    /// あるいはその名前のコレクションが取り込み先に無い(本が1冊も見つからず作られなかった等)
    /// ときは何もしない。「JSONにあるときだけ上書きする」というライブラリの設定の扱いに揃えて
    /// あり(カバーの見せ方と同じ)、手元の指定を黙って消すことはない。
    static func applyPinnedCollections(
        _ exported: ExportedLibrary, to library: LibraryRow, stores: Stores
    ) {
        func resolve(_ name: String?) -> CollectionRow? {
            guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty
            else { return nil }
            return stores.collections.collections(in: library).first {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
            }
        }
        if let first = resolve(exported.pinnedFirstCollection) {
            stores.collections.setPinnedCollection(first, atStart: true, in: library)
        }
        if let last = resolve(exported.pinnedLastCollection) {
            stores.collections.setPinnedCollection(last, atStart: false, in: library)
        }
    }
}
