import Foundation

/// 同定・追従の共通部品の窓口 C: 項目ごとに 1 つの、居場所の手がかり(ブックマーク・ファイルノード識別子)の記録
/// (.claude/plans/identity-complete-plan-2026-12-13.md)。
///
/// ■ 機能から見えるもの
/// 鍵(機能が今持っている鍵の文字列。本なら bookID)と値の型 `BookRowAnchors` と、下の口だけ。記録の型(`ItemRecord`・
/// `ItemRecordRow`)は見せない。読む口は async にしてある(置き場所がメインの外へ移っても呼び出し元が変わらない)。
///
/// ■ 置き場所
/// 行の窓口 `Records` の表 `ItemRecordRow`(2026-12-15、DB 操作の共通部品化の段 6。以前は共用の `ModelContext` を直に取得していた)。
/// 鍵と iノードは窓口の欄の索引で引く。この型は状態を持たない(同じ窓口から作ったものはどれも同じ記録を見る)ので、使う所が
/// アプリに 1 つの窓口から作る。
///
/// ■ 鍵
/// 記録は鍵の `PlaceKey` で引く(同じ項目の別の綴り ―― 末尾の `/`・`/private`・NFD など ―― は同じ記録)。機能の鍵の決め方は
/// 変えない(計画の「入れないもの」の L7)。
///
/// ■ 書く量
/// 書く口は窓口へ書くだけ。保存は窓口が書いた回の終わりに 1 回送る(同じ回の呼び出し元のストアの書き込みと一緒。1 件ごとの保存は
/// 1 万件で 10 分を超えた ―― 2026-12-06)。記録の表を読めなかった回は記録を足さない(窓口の I17)。
///
/// ■ 記録するか(2026-12-16、要求 Q38)
/// `register`・`backfill` は `Recording` を受け、`.discarded` なら何も書かない。付け替え・`keep`・移し替えは今ある記録を動かす・
/// 減らすだけ(新しい痕跡を作らない)なので受けず、窓口へは `.kept` を渡す。
@MainActor
struct ItemRecords {
    /// 記録を使う機能の札。窓口は札の意味を知らない(`keep` で「この札の鍵はこれで全部」を受け取るだけ)。
    enum Owner: String, CaseIterable, Sendable {
        case layout, bookmark, metadata, collection
        /// パスだけで覚えているフォルダの設定(シークレットフォルダ・スマートライブラリの対象フォルダ・よく使う項目・自動登録フォルダ。
        /// `FolderSettingBookmarks`)。
        case folderSetting
        /// 最近開いた本の履歴(`RecentFilesStore`)。
        case history
        /// 起動時に開き直す「前回開いていた本」(`LastActiveBookStore`)。
        case lastBook
        /// 書き出しの固定の保存先(`LastUsedFolderMemory.fixedExportFolder`)。
        case exportFolder
        /// 自動リネームの規則の対象フォルダ(`AutoRenameStore`)。
        case autoRenameTarget
        /// 書き出し用のカバーに指定した、本に含まれない専用ファイル(`BookLayoutSettings.externalCoverPath`)。
        case externalCover

        /// 札の鍵を持つ行の表(`keep` に渡す鍵の出どころ。読めなかった回は `keep` が何もしない)。行の表の外(設定・UserDefaults)に
        /// 鍵を持つ札は空。
        var keyTables: [any StoredRow.Type] {
            switch self {
            case .layout: [BookLayoutRow.self, PageLayoutRow.self, PageRotationRow.self]
            case .bookmark: [BookmarkRow.self]
            case .metadata: [BookMetadataRow.self]
            case .collection: [CollectionItemRow.self]
            case .history: [RecentBookRow.self]
            case .externalCover: [BookLayoutRow.self]
            case .folderSetting, .lastBook, .exportFolder, .autoRenameTarget: []
            }
        }
    }

    let records: Records

    // MARK: - 書く(値だけ。ファイルに触れない)

    /// 鍵の記録に手がかりを書き、札を付ける。
    ///
    /// - ブックマークは渡されたら置き換える(開いた時点の新しいもの。以前は行ごとに作った時点のものが残っていた)。
    /// - 載っているボリューム(`mountVolume`)も渡されたら置き換える(その項目がそこに在るのを見た時点の値)。
    /// - 名前(一覧に出す名前)は、ファイルを指さない鍵の記録にだけ書く(2026-12-21)。
    /// - 識別子は、記録が識別子を持たないか、ボリューム UUID を持たないときだけ書く(`FileNodeIdentifier.needsBackfill` ―― 以前の
    ///   2026-12-13 まで各ストアにあった `backfillFileNodeIdentifier` と同じ決まり。同じパスで入れ替わったファイルの識別子で、元のファイルの識別子を
    ///   上書きしない)。`replacesIdentifier` は、行を作り直す所(付け替え先の手がかりが分かっている所)が置き換えるときに使う。
    /// - Returns: 記録の手がかりか札を変えたか(保存は窓口が書いた回の終わりに送る)。
    @discardableResult
    func register(
        _ key: String, anchors: BookRowAnchors?, owner: Owner, recording: Recording, replacesIdentifier: Bool = false
    ) -> Bool {
        register([key: anchors], owner: owner, recording: recording, replacesIdentifier: replacesIdentifier)
    }

    /// まとめて登録する(`register(_:anchors:owner:recording:replacesIdentifier:)` と同じ決まり。引くのは 1 回の問い合わせ)。
    /// `.discarded` なら何もせず false。
    @discardableResult
    func register(
        _ entries: [String: BookRowAnchors?], owner: Owner, recording: Recording, replacesIdentifier: Bool = false
    ) -> Bool {
        guard recording == .kept, !entries.isEmpty else { return false }
        var changed = false
        // 鍵 → 記録(id が nil なのはこの回に足す記録)。同じ鍵の別の綴りが 2 つ来ても 1 つにまとまる。
        var current = records(forKeys: Array(entries.keys)).mapValues { (id: Optional($0.id), row: $0.row) }
        var dirty: Set<String> = []
        for (key, anchors) in entries {
            let placeKey = PlaceKey(path: key).value
            var row = current[placeKey]?.row ?? ItemRecordRow(key: placeKey, spelling: key)
            var rowChanged = current[placeKey] == nil
            if let data = anchors?.bookmarkData, row.bookmarkData != data {
                row.bookmarkData = data
                rowChanged = true
            }
            if let volume = anchors?.mountVolume, row.mountVolume != volume {
                row.mountVolume = volume
                rowChanged = true
            }
            // 名前はファイルを指さない鍵の記録だけ(ファイルの本の名前は鍵のパスから作る ―― `names(for:)`。手で書いた JSON の欄も入れない)。
            if let name = anchors?.name, !PlaceKey.pointsToFile(key), row.name != name {
                row.name = name
                rowChanged = true
            }
            if let identifier = anchors?.fileNodeIdentifier,
               replacesIdentifier || FileNodeIdentifier.needsBackfill(row.fileNodeIdentifier),
               row.fileNodeIdentifier != identifier || row.volumeUUID != identifier.volumeUUID {
                row.fileNodeIdentifier = identifier
                rowChanged = true
            }
            if Self.add(owner, to: &row) { rowChanged = true }
            if rowChanged {
                row.updatedAt = Date()
                changed = true
                dirty.insert(placeKey)
            }
            current[placeKey] = (current[placeKey]?.id, row)
        }
        var added: [ItemRecordRow] = []
        for placeKey in dirty {
            guard let entry = current[placeKey] else { continue }
            if let id = entry.id {
                records.update(ItemRecordRow.self, id: id, recording: recording) { $0 = entry.row }
            } else {
                added.append(entry.row)
            }
        }
        records.insert(added, recording: recording)
        return changed
    }

    /// 識別子だけを書き足す(`register` と同じ決まり。札は付けない ―― 記録が無ければ何もしない)。
    func backfill(_ key: String, identifier: FileNodeIdentifier, recording: Recording) {
        guard recording == .kept, let found = record(forKey: key), FileNodeIdentifier.needsBackfill(found.row.fileNodeIdentifier),
              found.row.fileNodeIdentifier != identifier || identifier.volumeUUID != nil else { return }
        records.update(ItemRecordRow.self, id: found.id, recording: recording) {
            $0.fileNodeIdentifier = identifier
            $0.updatedAt = Date()
        }
    }

    /// 鍵の付け替え(本が動いた・名前が変わった)。`moves` は古い鍵 → 新しい鍵。新しい鍵に記録がもうあれば、古い記録の手がかりで
    /// 空いている所だけを埋めて古い記録を消す(新しい場所で作られた手がかりのほうが新しい)。
    ///
    /// 載っているボリューム(`mountVolume`)は、別のボリュームへ付け替えた記録では消す(次に在るのを見た所が記録し直す)。以前の
    /// 同期フォルダは付け替えのたびに消し、自動リネームの対象は同じボリュームの中でだけ付け替えて値を保っていた ―― どちらも
    /// 「同じボリュームなら同じ値、違えば分からない」の決まりで、ここに 1 つにした。
    /// - Parameter locators: 付け替え先で求め直した手がかり(あれば置き換える。`BookRelocationPlan.locators`)。
    ///
    /// **1 回の知らせで動く記録は 1 度だけ動かす**(2026-12-28)。設定の付け替えと本の付け替えが同じ組を続けて当てるので、番号の振り直し
    /// (1 → 2、2 → 3)では、2 へ来たばかりの記録を 2 度目が 3 へ運び、別の項目の手がかりとまとめた。先に当てる側は `change` を渡し
    /// (移った先にいる、これから動く記録もいっしょに動かす)、答えの id を後に当てる側が `settled` に渡す。
    /// - Parameter change: `moves` の元の知らせ。
    /// - Parameter settled: 同じ知らせでもう動かした記録。ここでは動かさない。
    /// - Parameter mounts: ボリュームの判定に使うマウントの表(`getmntinfo` の写しを読むだけで、ファイルには触れない)。
    /// - Returns: 付け替えた先にある記録。
    @discardableResult
    func rekey(
        _ moves: [String: String], locators: [String: BookRowAnchors] = [:], using change: FileSystemChange? = nil,
        settled: Set<RecordID> = [], mounts: VolumeTable = FileSystem.volumes()
    ) -> Set<RecordID> {
        guard !moves.isEmpty else { return [] }
        var moves = moves
        if let relocator = change?.relocator() {
            var moving = Set(moves.keys.map { PlaceKey(path: $0) })
            var destinations = Array(moves.values)
            while !destinations.isEmpty {
                let spellings = records(forKeys: destinations).values.map(\.row.spelling)
                destinations = []
                for spelling in spellings {
                    guard let new = relocator.relocatedPath(for: spelling), moving.insert(PlaceKey(path: spelling)).inserted else { continue }
                    moves[spelling] = new
                    destinations.append(new)
                }
            }
        }
        // 先に全部を引いてから書き換える(入れ替え `A→B, B→A` で、書き換えた行を引き直さないように)。引くのは窓口の鍵の索引で、
        // 古い鍵と新しい鍵の 2 回だけ(フォルダの移動で千冊が動いても、1 冊ごとに表をなめない)。
        let byOldKey = records(forKeys: Array(moves.keys)).filter { !settled.contains($0.value.id) }
        let byNewKey = records(forKeys: Array(moves.values))
        // 書き換える記録の今の値(id → 行)。最後に変わったものだけを窓口へ書く。
        var working: [RecordID: ItemRecordRow] = [:]
        for found in Array(byOldKey.values) + Array(byNewKey.values) { working[found.id] = found.row }
        let original = working
        var removed: [RecordID] = []
        let sources = moves.compactMap { old, new in byOldKey[PlaceKey(path: old).value].map { ($0.id, new) } }
        let movingRows = Set(sources.map(\.0))
        // 付け替えた先の鍵 → 記録(下の手がかりの書き込みはこれで引く)。付け替えた記録もここへ入れるので、別々の古い鍵 2 つが記録の無い
        // 同じ新しい鍵へ移ると、2 つ目は 1 つ目へまとまる(2026-12-13 のレビューの L3 ―― 以前は問い合わせで引いた `byNewKey` だけを見て、
        // 同じ鍵の記録が 2 つできた)。
        var landed = byNewKey.filter { !movingRows.contains($0.value.id) }.mapValues(\.id)
        for (id, new) in sources {
            // 同じ記録の別の綴りが 2 つ動き、1 つ目でほかの記録へまとめて消した記録には何もしない。
            guard var row = working[id] else { continue }
            let newKey = PlaceKey(path: new).value
            if row.mountVolume != nil, newKey != row.key,
               !mounts.areOnSameVolume(URL(filePath: row.spelling), URL(filePath: new)) {
                row.mountVolume = nil
            }
            if newKey == row.key {
                row.spelling = new
                landed[newKey] = landed[newKey] ?? id
            } else if let existingID = landed[newKey], existingID != id, var existing = working[existingID] {
                if existing.bookmarkData == nil { existing.bookmarkData = row.bookmarkData }
                if existing.mountVolume == nil { existing.mountVolume = row.mountVolume }
                if existing.fileNodeIdentifier == nil { existing.fileNodeIdentifier = row.fileNodeIdentifier }
                for owner in Self.owners(of: row) { Self.add(owner, to: &existing) }
                working[existingID] = existing
                working[id] = nil
                removed.append(id)
                continue
            } else {
                row.key = newKey
                row.spelling = new
                landed[newKey] = id
            }
            row.updatedAt = Date()
            working[id] = row
        }
        for (new, anchors) in locators {
            guard let id = landed[PlaceKey(path: new).value], var row = working[id] else { continue }
            if let data = anchors.bookmarkData { row.bookmarkData = data }
            if let volume = anchors.mountVolume { row.mountVolume = volume }
            if let identifier = anchors.fileNodeIdentifier { row.fileNodeIdentifier = identifier }
            working[id] = row
        }
        for (id, row) in working where row != original[id] {
            records.update(ItemRecordRow.self, id: id, recording: .kept) { $0 = row }
        }
        records.delete(removed)
        return Set(landed.values)
    }

    /// 「この札の鍵はこれで全部」。ここに無い鍵の記録から札を外し、どの札にも残っていない記録を消す
    /// (以前の `FolderSettingBookmarks.sync(paths:)` の決まりを全員へ広げたもの)。札ごとに 1 か所(起動の後)だけが呼ぶ。
    /// 行の削除の取り消し(⌘Z)が記録を当てにできるよう、削除のたびには呼ばない。
    ///
    /// 札の鍵を持つ表か記録の表を読めなかった回は何もしない(読めなかった表は鍵 0 と答えるので、札を全部外し、ほかの札の無い記録を
    /// 消してしまう ―― 2026-12-17 のレビュー)。
    func keep(_ keys: Set<String>, owner: Owner) {
        guard records.isReadable(ItemRecordRow.self), owner.keyTables.allSatisfy(records.isReadable) else { return }
        let kept = Set(keys.map { PlaceKey(path: $0).value })
        let tag = ",\(owner.rawValue),"
        var removing: [RecordID] = []
        for (id, row) in records.all(ItemRecordRow.self) where row.owners.contains(tag) && !kept.contains(row.key) {
            let owners = row.owners.replacingOccurrences(of: tag, with: ",")
            if owners == "," {
                removing.append(id)
            } else {
                records.update(ItemRecordRow.self, id: id, recording: .kept) { $0.owners = owners }
            }
        }
        records.delete(removing)
    }

    // MARK: - 読む

    /// 鍵ごとの手がかり(記録の無い鍵は入らない)。
    func anchors(for keys: [String]) async -> [String: BookRowAnchors] {
        anchorsNow(for: keys)
    }

    /// 鍵 1 つの手がかり。
    func anchors(for key: String) async -> BookRowAnchors? {
        anchorsNow(for: [key])[key]
    }

    /// `identifier` と同じファイルノードを指す記録の鍵(登録したときの綴り)。新しく書かれた順。
    func keys(sharing identifier: FileNodeIdentifier) async -> [String] {
        keysNow(sharing: identifier)
    }

    // MARK: - 同期の読み(移す途中の所だけ)

    /// **同期の読み。** 行の取り消しの写し・既存の同期の流れの中でだけ使う(新しいコードは async の口を使う)。
    /// DB の作り直しで消す前提の口なので、呼び出し元を増やさない。
    func anchorsNow(for keys: [String]) -> [String: BookRowAnchors] {
        var result: [String: BookRowAnchors] = [:]
        let rows = records(forKeys: keys)
        for key in keys {
            guard let row = rows[PlaceKey(path: key).value]?.row else { continue }
            result[key] = BookRowAnchors(fileNodeIdentifier: row.fileNodeIdentifier, bookmarkData: row.bookmarkData,
                                         mountVolume: row.mountVolume, name: row.name)
        }
        return result
    }

    /// 一覧に出す本の名前(鍵 → 名前。2026-12-21)。ファイルを指す鍵は今どおりパスから(`BookFileName.displayName`)、指さない鍵
    /// (StackNest から渡された本)は記録の名前(記録が無ければ鍵の文字列)。**同期の読み**: 呼ぶ所(編集ウインドウの行・ブックマークの
    /// 本の一覧の組み立て・一括の名前変更)は今ある同期の流れ。記録を引くのはファイルを指さない鍵だけで、ほとんどの回は 0 件。
    func names(for keys: [String]) -> [String: String] {
        let nonFileKeys = keys.filter { !PlaceKey.pointsToFile($0) }
        let rows = nonFileKeys.isEmpty ? [:] : records(forKeys: nonFileKeys)
        var result: [String: String] = [:]
        for key in keys {
            result[key] = PlaceKey.pointsToFile(key)
                ? BookFileName.displayName(forBookID: key)
                : rows[PlaceKey(path: key).value]?.row.name ?? key
        }
        return result
    }

    /// 同期の読み(`anchorsNow` のコメント)。
    func keysNow(sharing identifier: FileNodeIdentifier) -> [String] {
        nodeMatches(identifier).sorted { $0.updatedAt > $1.updatedAt }.map(\.spelling)
    }

    // MARK: - 移行

    /// 移行を済ませた印(`migrateIfNeeded`)。`qooViewer.pref.` の外(設定の初期化・保存データの書き出しの対象にしない ―― 記録はブックマークを
    /// 持つので書き出さない決まり)。
    static let migratedDefaultsKey = "qooViewer.itemRecords.migratedFromBookRows"

    /// 4 つのストアの行の列(以前の写し)から記録を作る。値の写しだけでファイルに触れない。旧列の読み(`Records.legacyAnchors(of:)`)× 4 と 1 回の保存。
    ///
    /// 動くのは、**移行の印が無いか、記録の表が空のとき**(2026-12-13 のレビューの C1)。以前は「表が空のとき」だけで、起動の準備より前に記録を
    /// 書く所(自動リネームの以前のボリューム・フォルダの設定の以前の辞書・本を開いたときの登録)があると表が空でなくなり、**一度も**
    /// 移行しなかった。表が空の条件も残す(古いアプリで開かれて表が落ちたとき、そのアプリが書き続けた列から作り直す)。
    /// 既に記録がある鍵は、空いている所(ブックマーク・識別子)だけを埋めて札を足す(先に書いた記録のほうが新しい)。
    ///
    /// 同じ鍵に写しが複数あれば、ブックマークは**行の日時がいちばん新しい行**のもの(レビューの M6。以前は並び順で最初のもの ―― 行ごとに
    /// 作った時点が違い、古いブックマークは動いた本を見失いうる)、識別子はボリューム UUID まで持つものを先に採る。
    /// - Returns: 作った・書き足した記録の数。
    @discardableResult
    func migrateIfNeeded(defaults: SavedSettings) -> Int {
        // 記録の表を読めなかった回は移さない(書けない上に、空と取り違えて移行の印を立てる ―― 2026-12-17 のレビュー)。
        guard let existingRecords = records.allIfReadable(ItemRecordRow.self) else { return 0 }
        let isEmpty = existingRecords.isEmpty
        guard isEmpty || !(defaults.value(forKey: Self.migratedDefaultsKey) as Bool? ?? false) else { return 0 }
        // 旧列を 1 つでも読めなかった回は、印を立てずに次の起動でやり直す(読めた分だけ移して印を立てると、残りは二度と移らない)。
        guard let layouts = records.legacyAnchors(of: BookLayoutRow.self),
              let bookmarks = records.legacyAnchors(of: BookmarkRow.self),
              let metadata = records.legacyAnchors(of: BookMetadataRow.self),
              let collectionItems = records.legacyAnchors(of: CollectionItemRow.self) else { return 0 }
        struct Merged {
            var spelling: String
            var anchors: BookRowAnchors
            var bookmarkDate: Date?
            var owners: Set<Owner>
        }
        var merged: [String: Merged] = [:]
        func merge(_ anchor: LegacyAnchor, _ owner: Owner) {
            let key = PlaceKey(path: anchor.bookID).value
            var entry = merged[key] ?? Merged(spelling: anchor.bookID, anchors: BookRowAnchors(), bookmarkDate: nil, owners: [])
            if let bookmark = anchor.bookmarkData, !bookmark.isEmpty, entry.bookmarkDate.map({ anchor.date > $0 }) ?? true {
                entry.anchors.bookmarkData = bookmark
                entry.bookmarkDate = anchor.date
            }
            if let identifier = anchor.identifier, FileNodeIdentifier.needsBackfill(entry.anchors.fileNodeIdentifier),
               entry.anchors.fileNodeIdentifier == nil || identifier.volumeUUID != nil {
                entry.anchors.fileNodeIdentifier = identifier
            }
            entry.owners.insert(owner)
            merged[key] = entry
        }
        for anchor in layouts { merge(anchor, .layout) }
        for anchor in bookmarks { merge(anchor, .bookmark) }
        for anchor in metadata { merge(anchor, .metadata) }
        for anchor in collectionItems { merge(anchor, .collection) }
        // 既にある記録(先に書いた所のもの)。表が空なら引かない。
        let existing = isEmpty ? [:] : records(forKeys: Array(merged.keys))
        var touched = 0
        var added: [ItemRecordRow] = []
        for (key, entry) in merged {
            var row = existing[key]?.row ?? ItemRecordRow(key: key, spelling: entry.spelling)
            var changed = existing[key] == nil
            if row.bookmarkData == nil, let bookmark = entry.anchors.bookmarkData {
                row.bookmarkData = bookmark
                changed = true
            }
            if let identifier = entry.anchors.fileNodeIdentifier, FileNodeIdentifier.needsBackfill(row.fileNodeIdentifier),
               row.fileNodeIdentifier == nil || identifier.volumeUUID != nil, row.fileNodeIdentifier != identifier {
                row.fileNodeIdentifier = identifier
                changed = true
            }
            for owner in entry.owners where Self.add(owner, to: &row) { changed = true }
            guard changed else { continue }
            touched += 1
            if let id = existing[key]?.id {
                records.update(ItemRecordRow.self, id: id, recording: .kept) { $0 = row }
            } else {
                added.append(row)
            }
        }
        records.insert(added, recording: .kept)
        // 書いた記録を保存できなかった回も印を立てない(次の起動でやり直す ―― 2026-12-17 のレビュー。書くものがあった回だけ待つ)。
        guard touched == 0 || records.waitForWrites() else { return touched }
        defaults.set(true, forKey: Self.migratedDefaultsKey)
        return touched
    }

    /// `identifier` と同じファイルノードを指す記録のブックマーク(保存データの取り込みの照合)。同期の読み(`anchorsNow` のコメント。
    /// 呼ぶのは同期の流れの中だけなので、async の版は置かない ―― 2026-12-13 に呼び出し元の無い版を消した)。
    func bookmarksNow(sharing identifier: FileNodeIdentifier) -> [Data] {
        nodeMatches(identifier).compactMap(\.bookmarkData)
    }

    // MARK: - 中

    private func nodeMatches(_ identifier: FileNodeIdentifier) -> [ItemRecordRow] {
        let inode: Int64? = identifier.inodeNumber
        return records.rows(ItemRecordRow.self, where: \.inodeNumber, equals: inode).map(\.row)
            .filter { $0.fileNodeIdentifier == identifier }
    }

    /// テストだけ: 記録の今の値(アプリのコードは使わない)。
    func recordForTesting(_ key: String) -> ItemRecordRow? { record(forKey: key)?.row }

    /// テストだけ: 記録を直に書き換える(古い行・マウント順の変化を作るため。アプリのコードは使わない)。
    func updateRecordForTesting(_ key: String, _ change: (inout ItemRecordRow) -> Void) {
        guard let found = record(forKey: key) else { return }
        records.update(ItemRecordRow.self, id: found.id, recording: .kept, change)
    }

    private func record(forKey key: String) -> (id: RecordID, row: ItemRecordRow)? {
        records.rows(ItemRecordRow.self, where: \.key, equals: PlaceKey(path: key).value).first
    }

    /// 鍵(`PlaceKey` の値)ごとの記録。鍵ごとに窓口の索引で引く(同じ鍵の記録が 2 つあれば先に読んだもの)。
    private func records(forKeys keys: [String]) -> [String: (id: RecordID, row: ItemRecordRow)] {
        var byKey: [String: (id: RecordID, row: ItemRecordRow)] = [:]
        for placeKey in Set(keys.map { PlaceKey(path: $0).value }) {
            if let found = records.rows(ItemRecordRow.self, where: \.key, equals: placeKey).first { byKey[placeKey] = found }
        }
        return byKey
    }

    @discardableResult
    private static func add(_ owner: Owner, to row: inout ItemRecordRow) -> Bool {
        let tag = ",\(owner.rawValue),"
        guard !row.owners.contains(tag) else { return false }
        row.owners += "\(owner.rawValue),"
        return true
    }

    private static func owners(of row: ItemRecordRow) -> [Owner] {
        Owner.allCases.filter { row.owners.contains(",\($0.rawValue),") }
    }
}
