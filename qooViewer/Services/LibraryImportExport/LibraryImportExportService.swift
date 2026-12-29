import Foundation
import SwiftUI
import SwiftData

/// JSON入出力(設計コンセプト6節)。ブックマーク・ページレイアウト設定などを1つの
/// JSONファイルにまとめて書き出し/読み込みする。
///
/// ブックマーク(Bookmark.pageIndex: 実際の読書順インデックス)・レイアウト設定
/// (PageLayoutOverride.pageKey: ファイル名相当の文字列)はそれぞれ異なる単位で保存されているため、
/// 書き出し・読み込みのどちらでも対象の本を実際にBookLoaderで読み込み、EffectivePageOrderで
/// 変換する必要がある(ComicInfo.xmlは対象外)。
///
/// お気に入り(`favorites`)は 2026-10-24 に機能ごと削除した。以前のファイルにあっても読み飛ばす(QooLibraryExportFile のコメント)。
@MainActor
enum LibraryImportExportService {

    /// JSON に入れる情報の種類。書き出しは入れる種類の組を、読み込みは種類ごとの方針(`ImportPolicies`)を選ぶ。並びは画面に出す順。
    ///
    /// 読書位置から下は 2026-09-23(利用者の運用: この JSON とコレクション表紙の組をバックアップとして持ち、フォルダのアクセス権以外は
    /// JSON を読めば環境が戻るようにしたい)。
    enum Category: CaseIterable {
        /// ライブラリ・コレクション・その中の本(改善要望5)。
        case collections
        case bookmarks
        case layouts
        case metadata
        /// ファイル名からメタデータを作る規則(qooMeta。2026-09-21 までは「フォーマット定義」)。
        case metadataRules
        /// 本ごとの読書位置と表示の状態(`BookReadingState`)。
        case readingStates
        /// スマートライブラリのスマートコレクション・対象フォルダ・ピン留め。
        case smartLibrary
        /// ファイルブラウザのよく使う項目と自動リネームの規則。
        case fileBrowser
        /// 環境設定(`AppPreferences` / `AppearanceSettings` / キー・マウスの割り当て)とシークレットフォルダ。
        case settings

        var titleKey: LocalizedStringKey {
            switch self {
            case .collections: "Collections"
            case .bookmarks: "Bookmarks"
            case .layouts: "Page Layout Settings"
            case .metadata: "Metadata"
            case .metadataRules: "Metadata Rules"
            case .readingStates: "Reading Positions"
            case .smartLibrary: "Smart Library"
            case .fileBrowser: "File Browser"
            case .settings: "Settings"
            }
        }

        /// 本ごとのデータではなく「アプリ全体で1組の設定」か。mergeという概念が無く(2つの差分を混ぜても意味のある結果に
        /// ならない)、取り込みは overwrite(規則は丸ごと差し替え、環境設定は書いてあるキーだけ上書き)か ignore の2択になる。
        /// 取り込み側の設定を置き換えるものなので、書き出しでは既定で外し、読み込みの既定は ignore
        /// (相手の設定で自分の設定を勝手に置き換えない、という安全側)。
        var replacesAppSettings: Bool { self == .metadataRules || self == .settings }

        var policyChoices: [ImportPolicy] { replacesAppSettings ? [.overwrite, .ignore] : ImportPolicy.allCases }
        var defaultPolicy: ImportPolicy { replacesAppSettings ? .ignore : .merge }

        /// ファイルに、この種類の中身が入っているか。
        func isContained(in file: QooLibraryExportFile) -> Bool {
            switch self {
            case .collections: file.libraries?.isEmpty == false
            case .bookmarks: file.bookmarks?.isEmpty == false
            case .layouts: file.layouts?.isEmpty == false
            case .metadata: file.metadata?.isEmpty == false
            case .metadataRules: file.metadataRules != nil || file.metadataFormats != nil
            case .readingStates: file.readingStates?.isEmpty == false
            case .smartLibrary: file.smartLibrary != nil
            case .fileBrowser: file.fileBrowser != nil
            case .settings: file.settings?.values.isEmpty == false || file.secretFolders?.isEmpty == false
            }
        }
    }

    /// 書き出しと読み込みが触る持ち主を 1 つにまとめた値。
    @MainActor
    struct Stores {
        var bookmarks: BookmarkStore
        var layouts: LayoutStore
        var metadata: BookMetadataStore
        var metadataRules: MetadataRulesStore
        var collections: CollectionStore
        /// 読書位置(`BookReadingState`)は保存データの行の窓口から読み書きする(2026-12-14 の段 1。アプリに 1 つ ―― `AppStores.records`)。
        var records: Records
        var smartLibrary: SmartLibraryStore
        var favoriteLocations: FavoriteLocationStore
        var autoRename: AutoRenameStore
        var preferences: AppPreferences
        var keyBindings: KeyBindingStore
        /// 環境設定の保存先。テストは専用の suite を渡す。
        var defaults: SavedSettings = .app
        /// シークレットフォルダ(formatVersion 7。「環境設定」のカテゴリと一緒に運ぶ)。nil なら書き出さない・取り込まない。
        var secretFolders: SecretFolderStore? = nil
    }

    struct ExportResult {
        /// ブックマークはあるがファイルが見つからずページキーへ変換できなかった本のbookID(=ファイル
        /// パス)一覧。
        var skippedBookmarkBookIDs: [String] = []
        /// レイアウト設定はあるが、ファイルが見つからなかった本のbookID(=ファイルパス)一覧
        /// (エクスポート自体は行う)。
        var skippedLayoutsBookIDs: [String] = []

        /// ユーザー要望: エクスポート画面下部に、見つからなかったファイルのパスをカテゴリ
        /// (ブックマーク/レイアウト)をまたいで重複なく1つのリストにまとめて
        /// 表示したい。以前は「N冊はファイルが見つからなかったためスキップしました」という
        /// カテゴリごとの件数だけの文言だったが、同じファイルが複数カテゴリで見つからない
        /// 場合に何度も似た文言が出てしまい分かりづらかったため、実際のパスへ差し替える。
        var allSkippedFilePaths: [String] {
            Array(Set(skippedBookmarkBookIDs + skippedLayoutsBookIDs)).sorted()
        }
    }

    /// - Parameter cachesPageList: 取り込み/書き出しの途中で読み直す本を、ページ一覧の
    ///   ディスクキャッシュ(BookPageListCache)へ書き戻すかどうか。単体テストはここをfalseに
    ///   して、実物のアプリと同じ保存先(テストはTEST_HOST=実物のアプリの中で走る)へ
    ///   テスト用の本の痕跡を残さないようにする。通常の経路(取り込み/書き出しウインドウ)は
    ///   既定のtrueのまま ―― 一度読んだ本のページ一覧は、次に開くときの近道として残しておく。
    static func buildExportFile(
        selection: Set<Category>,
        stores: Stores,
        cachesPageList: Bool = true
    ) async -> (QooLibraryExportFile, ExportResult) {
        var file = QooLibraryExportFile()
        var result = ExportResult()
        // 規則は設定ファイルを読み終えてから写す(読む前の既定の規則を書き出さない。MetadataRulesStore.isLoaded)。
        await stores.metadataRules.waitUntilLoaded()

        if selection.contains(.bookmarks) {
            let exportBookmarks: ([ExportedBookmarkEntry], [String])
            do {
                var result: [ExportedBookmarkEntry] = []
                var skipped: [String] = []
                for group in stores.bookmarks.groups {
                    // 行(SwiftData のモデル)は**待つ前に値へ写す**(2026-10-25 のハング・クラッシュの監査 A6-4)。下の loadBook は本を
                    // 読み込むので数秒待ちうる。その間にこの本のブックマークが消される(ビューアのトグル・編集ウインドウ・「差し替わった本」の
                    // 片付け)と、待った後に消えた行を読んで落ちうる。ほかの書き出し(読書位置・レイアウト・コレクション)は先に写していた。
                    let bookmarks = stores.bookmarks.bookmarks(forBookID: group.bookID)
                        .sorted { $0.pageIndex < $1.pageIndex }
                        .map { (pageKey: $0.pageKey, pageIndex: $0.pageIndex, name: $0.name) }
                    guard !bookmarks.isEmpty else { continue }
                    // この本の識別子と名前は項目ごとの記録(窓口 C)から(記録が無い・識別子を持たない場合はnilのまま)。
                    let anchors = stores.bookmarks.itemRecords.anchorsNow(for: [group.bookID])[group.bookID]
                    var fileNodeIdentifier = anchors?.fileNodeIdentifier
                    guard let book = await loadBook(
                        bookID: group.bookID, fileNodeIdentifier: fileNodeIdentifier,
                        stores: stores,
                        cachesPageList: cachesPageList, makesBookmark: false
                    ).book else {
                        // 本を読み込めない(見つからない・ボリュームが繋がっていない・ファイルでない本)ときも、鍵を持つ行は記録の鍵のまま運ぶ
                        // (読書状態と同じ形。2026-12-21 ―― 以前は外していた)。鍵の無い古い行(1.36 以前)は本が無いと鍵へ直せないので落とし、
                        // その本を「見つからなかったファイル」に並べる。
                        if bookmarks.contains(where: { $0.pageKey == nil }) { skipped.append(group.bookID) }
                        let entries = bookmarks.compactMap { bookmark in
                            bookmark.pageKey.map { ExportedBookmark(page: $0, name: bookmark.name) }
                        }
                        guard !entries.isEmpty else { continue }
                        result.append(ExportedBookmarkEntry(
                            bookID: group.bookID, name: anchors?.name, bookmarks: entries).identified(by: fileNodeIdentifier))
                        continue
                    }
                    // ユーザー要望(後方互換性): この本のブックマークに1件も識別子が無かった場合でも、
                    // 本自体は(パスなどを手がかりに)実際に読み込めている=実在が確認できているため、
                    // 今読み込めたbook.sourceURLから識別子を取得し直し、書き出すJSONに含める。
                    // ついでにDB側の該当行にも補完しておく(ItemRecords.backfill 参照。
                    // 次回以降のエクスポートで再び同じ手間をかけずに済む)。
                    // 識別子は読み込みと一緒に FileSystem の上で求めてある(`loadBook` の `sourceFacts`)。
                    if fileNodeIdentifier == nil {
                        fileNodeIdentifier = book.sourceFacts?.fileNodeIdentifier
                        if let fileNodeIdentifier {
                            stores.bookmarks.itemRecords.backfill(group.bookID, identifier: fileNodeIdentifier, recording: .kept)  // 行のある本の記録を補うだけ
                        }
                    }
                    let settings = stores.layouts.bookLayoutSettings(forBookID: group.bookID)
                    let excludedKeys = stores.layouts.excludedPageKeys(forBookID: group.bookID)
                    // 鍵を持っていればそれが権威(Bookmark.pageKey参照)。持っていない古い行だけ、
                    // 番号から引く ―― ただしその番号は**従来順**で記録されているため、今の実効順で
                    // 引くと別のページの鍵を書き出してしまう(BookExportViewModel.prepareの
                    // 同種の変換と同じ規則。あちらに施した修正がここだけ漏れていた)。
                    let legacyOrderedKeys = EffectivePageOrder.legacyOrderedPageKeys(
                        for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
                    )
                    var entries: [ExportedBookmark] = []
                    for bookmark in bookmarks {
                        if let key = bookmark.pageKey {
                            entries.append(ExportedBookmark(page: key, name: bookmark.name))
                            continue
                        }
                        guard legacyOrderedKeys.indices.contains(bookmark.pageIndex) else { continue }
                        entries.append(ExportedBookmark(page: legacyOrderedKeys[bookmark.pageIndex], name: bookmark.name))
                    }
                    guard !entries.isEmpty else { continue }
                    result.append(
                        ExportedBookmarkEntry(
                            bookID: group.bookID,
                            name: anchors?.name,
                            bookmarks: entries
                        ).identified(by: fileNodeIdentifier)
                    )
                }
                exportBookmarks = (result, skipped)
            }
            let (bookmarks, skipped) = exportBookmarks
            file.bookmarks = bookmarks
            result.skippedBookmarkBookIDs = skipped
        }
        if selection.contains(.layouts) {
            // レイアウト設定はpageKeyをそのまま使うため、本を読み込み直す必要が無く軽量に書き出せる。
            //
            // ユーザー要望(後方互換性): 識別子を持たない古いBookLayoutSettings行についても、
            // 記録の手がかり(`ItemStatus.trackedURL`。FileSystem の上)でファイルの実在が確認できる場合は、そこから
            // 改めて識別子を取得してJSONに含める(ついでにDB側にも補完しておく。exportBookmarksの
            // 同種の処理と同じ理由)。返るのは在ると確かめた場所だけなので、ここで本自体を読み込み直す(BookLoader)必要は無い。
            //
            // 存在の確かめと識別子の取得は、まとめて `FileSystem` の上で(2026-10-11 の規約監査。以前は 1 冊ごとにメインで解いていた)。
            let exportLayouts: ([ExportedBookLayoutEntry], [String])
            do {
                // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。
                var entries: [ExportedBookLayoutEntry] = []
                // 手がかりは項目ごとの記録(窓口 C)から 1 回の問い合わせで。
                let anchors = stores.layouts.records.anchorsNow(for: Array(stores.layouts.layoutBookIDs))
                for bookID in stores.layouts.layoutBookIDs {
                    let settings = stores.layouts.bookLayoutSettings(forBookID: bookID)
                    let overrides = stores.layouts.pageOverrides(forBookID: bookID)
                    let rotations = stores.layouts.pageRotations(forBookID: bookID)
                    guard settings != nil || !overrides.isEmpty || !rotations.isEmpty else { continue }

                    var pages: [String: ExportedPageState] = [:]
                    for override in overrides {
                        pages[override.pageKey] = ExportedPageState(state: override.state.rawValue)
                    }
                    entries.append(
                        ExportedBookLayoutEntry(
                            bookID: bookID,
                            name: anchors[bookID]?.name,
                            layout: ExportedBookLayout(
                                readingDirection: settings?.readingDirectionOverride?.stableID,
                                forcedDisplayMode: settings?.forcedDisplayMode?.stableID,
                                pageOrder: settings?.pageOrderOverride,
                                pages: pages.isEmpty ? nil : pages,
                                rotations: rotations.isEmpty ? nil : rotations
                            )
                        ).identified(by: anchors[bookID]?.fileNodeIdentifier)
                    )
                }
                // ユーザー要望: ファイルが見つからなかった本のパスを、書き出しの画面の下にまとめて出すために
                // 集めておく(レイアウト設定自体は従来通り、実ファイルの有無に関わらずエクスポートする)。
                var skipped: [String] = []
                // 応答しない場所の本は「見つからなかった」に並べない。
                for case (let index, let result?) in await StoredBookLocator.identify(entries.map(\.bookID), records: stores.layouts.records).enumerated() {
                    if let identifier = result.identifier { entries[index].fileNodeIdentifier = identifier }
                    // 「見つからなかったファイル」に並べるのは鍵がファイルを指す本だけ(StackNest から渡された本は置き場所を持たない)。
                    if !result.isFound, PlaceKey.pointsToFile(entries[index].bookID) { skipped.append(entries[index].bookID) }
                }
                exportLayouts = (entries, skipped)
            }
            let (layouts, skipped) = exportLayouts
            file.layouts = layouts
            result.skippedLayoutsBookIDs = skipped
        }
        if selection.contains(.metadata) {
            // 登録済みのメタデータをすべて書き出す。
            //
            // 他のカテゴリと違い「ファイルが見つからなかった本」を集めていない(ExportResultへも
            // 積まない)。メタデータは本の中身に一切依存しない情報で、書き出すために実ファイルを
            // 開く必要が無く、ファイルが今そこにあるかどうかは書き出せるかどうかに影響しないため。
            let rows = stores.metadata.allMetadata()
            // 識別子は項目ごとの記録(窓口 C)から 1 回の問い合わせで(読書位置・ブックマーク・レイアウトと同じ)。
            let anchors = stores.metadata.records.anchorsNow(for: rows.map(\.bookID))
            file.metadata = rows
                .map { ExportedBookMetadataEntry($0, identifier: anchors[$0.bookID]?.fileNodeIdentifier) }
                // 出力の並びを安定させる(allMetadata()は辞書の値のため順不同)。同じ内容の
                // ライブラリから書き出したJSONが毎回同じ並びになり、差分を取りやすい。
                .sorted { $0.bookID < $1.bookID }
        }
        if selection.contains(.metadataRules) {
            file.metadataRules = stores.metadataRules.exportableRulesBundle
        }
        if selection.contains(.collections) {
            // ライブラリ → コレクション → 本を、ストアの公開APIだけを経由して書き出す。
            //
            // レイアウトと違い「ファイルが見つからなかった本」を`ExportResult`へ積まない ―― 参考情報
            // (パス・タイトル・追加日時)だけで書き出せるうえ、書き出しのたびに全冊ぶんのブックマーク
            // 解決を走らせると、未接続のボリューム上の本があるだけで1件あたり秒単位ブロックしうる。
            // 識別子を持たない古い行についてだけ、実体を1回探して補完する(exportLayoutsの同種の
            // 処理と同じ理由)。
            //
            // 並びは追加日時の昇順で固定する。同じ内容のライブラリから書き出したJSONが毎回同じ並びに
            // なり、差分を取りやすい(buildExportFileがbookID順に揃えているのと同じ理由)。
            //
            // 識別子を持たない行の実体探しと識別子の取得は、まとめて `FileSystem` の上で(2026-10-11 の規約監査。以前は 1 冊ごとにメインで
            // 解いていた)。
            // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。識別子の欄は後から埋める。
            var missing: [(path: [Int], bookID: String)] = []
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
                        if identifier == nil, anchors[item.bookID]?.bookmarkData != nil {
                            missing.append(([libraries.count, collections.count, books.count], item.bookID))
                        }
                        books.append(ExportedCollectionBook(bookID: item.bookID, title: item.title, addedAt: item.addedAt).identified(by: identifier))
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
            for (pending, found) in zip(missing, await StoredBookLocator.identify(missing.map(\.bookID), records: stores.collections.records)) {
                guard let identifier = found?.identifier else { continue }
                let (l, c, b) = (pending.path[0], pending.path[1], pending.path[2])
                libraries[l].collections[c].books[b].fileNodeIdentifier = identifier
            }
            file.libraries = libraries
        }
        if selection.contains(.readingStates) {
            // 読書位置をすべて書き出す。`BookReadingState` はファイルノード識別子を持たないので、
            // 同じ本のレイアウト設定が覚えているものを使い、無ければその場で実ファイルから取る
            // (`exportLayouts` と同じ手順)。識別子が取れなくても bookID(パス)で書き出す ――
            // メタデータと同じで、実ファイルが今そこに無くても書き出せることに意味がある。
            // 全部の行を書き出す(以前の全件フェッチと同じ)。
            let states = stores.records.all(ReadingStateRow.self).map(\.row)
            // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。
            var entries: [ExportedBookReadingState] = []
            var missing: [(index: Int, bookID: String)] = []
            // 識別子は項目ごとの記録(窓口 C)から 1 回の問い合わせで。
            let anchors = stores.layouts.records.anchorsNow(for: states.map(\.bookID))
            for state in states {
                let identifier = anchors[state.bookID]?.fileNodeIdentifier
                if identifier == nil { missing.append((entries.count, state.bookID)) }
                entries.append(ExportedBookReadingState(
                    bookID: state.bookID,
                    lastPageIndex: state.lastPageIndex,
                    lastPageKey: state.lastPageKey,
                    displayMode: state.displayModeRaw,
                    readingDirection: state.readingDirectionRaw,
                    scalingMode: state.scalingModeRaw,
                    updatedAt: state.updatedAt,
                    recordedPageCount: state.recordedPageCount,
                    recordedSourceModificationDate: state.recordedSourceModificationDate,
                    recordedSourceFileSize: state.recordedSourceFileSize,
                    isAtLastPage: state.isAtLastPage ? true : nil
                ).identified(by: identifier))
            }
            for (pending, found) in zip(missing, await StoredBookLocator.identify(missing.map(\.bookID), records: stores.layouts.records)) {
                if let identifier = found?.identifier { entries[pending.index].fileNodeIdentifier = identifier }
            }
            file.readingStates = entries.sorted { $0.bookID < $1.bookID }
        }
        if selection.contains(.smartLibrary) {
            var pins: [String: [SmartFacetValue]] = [:]
            for (field, values) in stores.smartLibrary.pins where !values.isEmpty {
                pins[field.rawValue] = values
            }
            file.smartLibrary = ExportedSmartLibrary(
                shelves: stores.smartLibrary.shelves, folderPaths: stores.smartLibrary.folders.map(\.path), pins: pins
            )
        }
        if selection.contains(.fileBrowser) {
            file.fileBrowser = ExportedFileBrowser(
                favoriteLocationPaths: stores.favoriteLocations.items.map(\.path),
                autoRenameRules: stores.autoRename.rules.map(ExportedAutoRenameRule.init),
                startupFavoritePath: stores.favoriteLocations
                    .item(idString: stores.preferences.fileBrowserStartupFavoriteID)?.path
            )
        }
        if selection.contains(.settings) {
            file.settings = SettingsBackup.export(from: stores.defaults)
            file.secretFolders = stores.secretFolders?.folders
        }
        return (file, result)
    }

    // MARK: - インポート: 方針・結果

    /// カテゴリごとに選べる取り込み方針。ファイルにそのカテゴリのキー自体が無い場合は、
    /// この値に関わらず何も変更しない(呼び出し側のUIも、キーが存在するカテゴリだけ
    /// ピッカーを表示する)。
    enum ImportPolicy: String, CaseIterable, Identifiable {
        /// 対象の本の既存データを削除してから、ファイルの内容に置き換える。
        case overwrite
        /// 既存データは変更せず、まだ無いものだけを追加する。
        case merge
        /// このカテゴリは取り込まない。
        case ignore

        var titleKey: LocalizedStringKey {
            switch self {
            case .overwrite: return "Overwrite"
            case .merge: return "Merge"
            case .ignore: return "Ignore"
            }
        }
    }

    /// 種類ごとの方針。書いていない種類は既定(`Category.defaultPolicy`)。
    typealias ImportPolicies = [Category: ImportPolicy]

    struct ImportSummary {
        var bookmarksImportedBooks = 0
        var bookmarksImportedEntries = 0
        var layoutsImportedBooks = 0
        var metadataImportedBooks = 0
        var didImportMetadataRules = false
        /// 規則を読めずに取り込まなかったときの理由(なければ空)。
        var metadataRuleErrors: [String] = []
        var collectionsImportedLibraries = 0
        var collectionsImportedCollections = 0
        var collectionsImportedBooks = 0
        /// 実体が見つからず、コレクションへ入れられなかった本のbookID(=JSON上のパス)。
        var collectionsSkippedBookIDs: [String] = []
        /// 場所が応答しなくて、確かめられなかった本・自動登録フォルダ。
        var collectionsNotRespondingPaths: [String] = []
        /// 上書きのとき、応答しない場所の本があったので、今のコレクションに手を付けなかった。
        var didKeepCollections = false
        // 2026-09-23 に足したカテゴリ。
        var readingStatesImportedBooks = 0
        var smartLibraryImportedShelves = 0
        var smartLibraryImportedFolders = 0
        var fileBrowserImportedLocations = 0
        var fileBrowserImportedAutoRenameRules = 0
        /// 取り込んだ環境設定の数(`UserDefaults` のキーの数)。
        var importedSettingsCount = 0
        /// 新しく足したシークレットフォルダの数(formatVersion 7)。
        var importedSecretFolderCount = 0
        /// シークレットフォルダの本なので、ブックマーク・レイアウト・メタデータ・読書位置を取り込まなかった本(2026-12-16、要求 Q38 ――
        /// 書く口が `Recording.of` で捨てる本を、消す前に飛ばして数える。コレクションは今どおり取り込む)。
        var secretFolderSkippedBookIDs: Set<String> = []
    }

    /// - Parameter cachesPageList: 取り込み/書き出しの途中で読み直す本を、ページ一覧の
    ///   ディスクキャッシュ(BookPageListCache)へ書き戻すかどうか。単体テストはここをfalseに
    ///   して、実物のアプリと同じ保存先(テストはTEST_HOST=実物のアプリの中で走る)へ
    ///   テスト用の本の痕跡を残さないようにする。通常の経路(取り込み/書き出しウインドウ)は
    ///   既定のtrueのまま ―― 一度読んだ本のページ一覧は、次に開くときの近道として残しておく。
    static func apply(
        _ file: QooLibraryExportFile,
        policies: ImportPolicies,
        stores: Stores,
        cachesPageList: Bool = true
    ) async -> ImportSummary {
        var summary = ImportSummary()
        func policy(_ category: Category) -> ImportPolicy { policies[category] ?? category.defaultPolicy }
        // 規則は設定ファイルを読み終えてから置き換える(読み終えた中身で上書きされない。MetadataRulesStore.isLoaded)。
        await stores.metadataRules.waitUntilLoaded()
        // シークレットフォルダは足すだけ(上書きでも外さない。QooLibraryExportFile.secretFolders のコメント)。ほかのカテゴリより先に
        // 足す(2026-12-16、要求 Q38): ファイルのシークレットフォルダの中の本の保存データは、下のカテゴリが書く前に飛ばす。
        if let secretFolders = file.secretFolders, policy(.settings) != .ignore,
           let store = stores.secretFolders {
            summary.importedSecretFolderCount = store.importBackup(paths: secretFolders, replacingExisting: false)
        }

        // ライブラリ → コレクション → 本を取り込む。
        //
        // - overwrite: 既存のライブラリ・コレクション・登録をすべて消してから入れ直す
        //   (カバー画像のファイルも消える)。
        // - merge: 同じ名前のライブラリ/コレクションがあればそこへ合流し、無ければ作る。
        //   同じコレクションに同じ本は入らない(CollectionStore.addがパス・iノードで弾く)。
        //
        // 取り込んだ本のカバーは`CollectionCoverStatus.pending`のまま置く。実際の抽出は
        // ウェルカム画面の`CollectionCoverExtractor.refill()`が行う ―― 取り込みの最中に
        // 全冊ぶんの本を開き始めると、件数によっては終わりが見えなくなるため。
        //
        // ■ 本の場所の解決は、先にまとめてメインアクターの外で行う(監査で指摘 2026-09-13)
        // 以前は本1冊ごとに、メインアクター上で各ストアのブックマークを解決して存在を確かめ、
        // さらにブックマークを作り直していた。数千冊のJSONで、到達できないボリュームを指す
        // ブックマークが混ざると、1冊あたり秒単位でメインが止まり、取り込み中の表示すら出ない。
        // いまは(1)メインで各ストアから**ブックマークのバイト列だけ**を集め(bookLocatorHints)、
        // (2)解決・存在確認・ブックマークの生成を外で済ませ(makePendingItems)、(3)メインへ
        // 戻って行を作る。
        //
        // 手がかりは**上書きで消す前に**集める。以前は消してから探していたので、コレクション自身の
        // 登録の手がかりが上書きのときには必ず空振りしていた(いまは項目ごとの記録 ―― 窓口 C ―― で、行を消しても残る)。
        //
        // **`libraries`が空なら何もしない**(上書きでも消さない)。アプリ自身は必ずライブラリを
        // 1つ以上書き出す(CollectionStore.reload)ので、空の配列は手で編集した
        // ファイルにしか現れない。そこへ前のファイルで選んだ「上書き」が残っていると、何も
        // 取り込まれないまま全コレクションと表紙が消えていた(監査で指摘 2026-09-13)。
        let collectionsPolicy = policy(.collections)
        collections: if let libraries = file.libraries, collectionsPolicy != .ignore, !libraries.isEmpty {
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
            // (2) 解決と登録の材料づくり(外)。本は最後に(作り終えてから (3) まで待たない)。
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
            let resolved = await makePendingItems(for: hints)

            // 応答しない場所の本は「見つからない」と区別する。**上書きでは、1 冊でもあれば何もしない** ―― 消してから入れ直すので、入れられない本の
            // 分だけコレクションが減る(応答が戻ってから読み込み直せばよい)。
            summary.collectionsNotRespondingPaths = zip(hints, resolved).filter { $1 == nil }.map(\.0.bookID)
                + zip(candidates, folders).filter { $1 == nil }.map(\.0)
            if collectionsPolicy == .overwrite, !summary.collectionsNotRespondingPaths.isEmpty {
                summary.didKeepCollections = true
                break collections
            }

            // (3) ここからメイン。
            if collectionsPolicy == .overwrite {
                stores.collections.deleteAll()
            }
            // 上書きの後始末に使う(下の「空のライブラリを片付ける」参照)。
            var touchedLibraryIDs: Set<UUID> = []

            for (libraryIndex, exportedLibrary) in libraries.enumerated() {
                guard let name = exportedLibrary.name.nonBlank else { continue }
                // 同名のライブラリがあれば合流する。JSON側に同名のライブラリが2つあった場合も、
                // 2つ目は1つ目へ合流する(createLibraryが重複を作らないため)。
                let library: LibraryRow
                // その名前そのもののグループがあれば、そちらへ(利用者が「ライブラリ」と名付けたグループがあるなら、古い JSON の
                // 「ライブラリ」は既定のグループではなくそこへ入る)。無ければ、既定のグループは全言語の既定名と以前の既定名で
                // 合流させる ―― 英語環境で書き出した既定のグループが、日本語環境の既定のグループへ入るように
                // (LibraryRow.importMergeNames)。
                let exact = stores.collections.libraries.first {
                    !$0.usesDefaultName && $0.name.nonBlank == name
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
                    guard let collectionName = exportedCollection.name.nonBlank,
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
                            $0.name.nonBlank == collectionName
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
                // 引き直して設定する(apply参照)。
                // JSONに書かれていた「常に先頭/末尾に表示するコレクション」を設定する
                // (ExportedLibrary.pinnedFirstCollection参照。ユーザー要望 2026-09-10)。
                //
                // **名前で引き直す** ―― 取り込み側ではコレクションのidが作り直されるため。書かれていない、
                // あるいはその名前のコレクションが取り込み先に無い(本が1冊も見つからず作られなかった等)
                // ときは何もしない。「JSONにあるときだけ上書きする」というライブラリの設定の扱いに揃えて
                // あり(カバーの見せ方と同じ)、手元の指定を黙って消すことはない。
                func resolve(_ name: String?) -> CollectionRow? {
                    guard let trimmed = name?.nonBlank
                    else { return nil }
                    return stores.collections.collections(in: library).first {
                        $0.name.nonBlank == trimmed
                    }
                }
                if let first = resolve(exportedLibrary.pinnedFirstCollection) {
                    stores.collections.setPinnedCollection(first, atStart: true, in: library)
                }
                if let last = resolve(exportedLibrary.pinnedLastCollection) {
                    stores.collections.setPinnedCollection(last, atStart: false, in: library)
                }
            }

            // 上書きのときだけ: 取り込み先にならなかった空のライブラリを片付ける。
            // deleteAll()の直後にCollectionStore.reload()が「ライブラリは必ず1つ以上」を保つため
            // 既定の「Library」を作り直しており、JSON側にその名前が無いと空のまま残ってしまう。
            if collectionsPolicy == .overwrite {
                for library in stores.collections.libraries
                where !touchedLibraryIDs.contains(library.id) && stores.collections.collections(in: library).isEmpty {
                    stores.collections.delete(library)
                }
            }
        }
        // レイアウト(除外・並べ替え)を必ずブックマークより先に取り込む。
        //
        // 経緯(ユーザー報告): 同じJSONにブックマークとレイアウト(除外ページの追加など)の
        // 両方が含まれている場合、以前はブックマークを先に取り込んでいたため、
        // applyBookmarks内のpageKey→pageIndex変換(EffectivePageOrder.pageKeys)が、
        // まだこのJSONのレイアウトが反映されていない「古い」除外・並べ替え状態を基準に
        // 計算されていた。その直後にapplyLayoutsが新しい除外・並べ替え状態を書き込むと、
        // 有効なページの並びがずれてしまい、さっき書き込んだBookmark.pageIndexが指すページが
        // 変わってしまう(例: 006.jpgに紐づくはずのブックマークが008.jpgに化ける)。
        // レイアウトを先に確定させてからブックマークのpageKey→pageIndex変換を行うことで、
        // 変換に使う有効なページの並びが最終状態と一致するようにする。
        if let layouts = file.layouts, policy(.layouts) != .ignore {
            await applyLayouts(
                layouts, policy: policy(.layouts),
                stores: stores,
                cachesPageList: cachesPageList, summary: &summary
            )
        }
        if let bookmarks = file.bookmarks, policy(.bookmarks) != .ignore {
            await applyBookmarks(
                bookmarks, policy: policy(.bookmarks),
                stores: stores,
                cachesPageList: cachesPageList, summary: &summary
            )
        }
        if let metadata = file.metadata, policy(.metadata) != .ignore {
            await applyMetadata(
                metadata, policy: policy(.metadata),
                stores: stores, summary: &summary
            )
        }
        if policy(.metadataRules) != .ignore {
            if let bundle = file.metadataRules {
                summary.metadataRuleErrors = stores.metadataRules.replaceRules(withBundle: bundle)
                summary.didImportMetadataRules = summary.metadataRuleErrors.isEmpty
            } else if let formats = file.metadataFormats {
                // 以前の形(formatVersion 3・4)。ファイル名フォーマットだけを利用者のルールセットとして取り込む
                // (QooLibraryExportFile.formatVersion のコメント)。
                summary.metadataRuleErrors = stores.metadataRules.importLegacyFilenameFormats(formats.filenameFormats)
                summary.didImportMetadataRules = summary.metadataRuleErrors.isEmpty
            }
        }
        if let states = file.readingStates, policy(.readingStates) != .ignore {
            await applyReadingStates(
                states, policy: policy(.readingStates), stores: stores,
                summary: &summary
            )
        }
        if let smart = file.smartLibrary, policy(.smartLibrary) != .ignore {
            // フォルダの有無はメインの外で(BackupFolderPaths。表 2 の 5)。
            let importable = await BackupFolderPaths.importable(smart.folderPaths.map { PlaceKey.spelling(of: $0) })
            // 書き出した形(欄の `rawValue` → 値)を、ストアの形へ。知らない欄は捨てる。
            let pins = smart.pins
            var result: [SmartFacetField: [SmartFacetValue]] = [:]
            for (key, values) in pins {
                guard let field = SmartFacetField(rawValue: key) else { continue }
                result[field] = values
            }
            let decodePins = result
            let added = stores.smartLibrary.importBackup(
                shelves: smart.shelves, folderPaths: smart.folderPaths,
                pins: decodePins, replacingExisting: policy(.smartLibrary) == .overwrite, importable: importable
            )
            summary.smartLibraryImportedShelves += added.shelves
            summary.smartLibraryImportedFolders += added.folders
        }
        if let browser = file.fileBrowser, policy(.fileBrowser) != .ignore {
            let replacing = policy(.fileBrowser) == .overwrite
            let rules = browser.autoRenameRules.map(\.rule)
            // フォルダの有無はメインの外で(BackupFolderPaths。表 2 の 5)。
            let importable = await BackupFolderPaths.importable(
                browser.favoriteLocationPaths.map { PlaceKey.spelling(of: $0) }
                    + rules.flatMap { $0.targets.map(\.path) }
            )
            summary.fileBrowserImportedLocations += stores.favoriteLocations.importBackup(
                paths: browser.favoriteLocationPaths, replacingExisting: replacing, importable: importable
            )
            summary.fileBrowserImportedAutoRenameRules += stores.autoRename.importBackup(
                rules: rules, replacingExisting: replacing, importable: importable
            )
        }
        if let settings = file.settings, policy(.settings) != .ignore {
            summary.importedSettingsCount = SettingsBackup.apply(settings, to: stores.defaults)
            // 保存先を書き替えただけでは、画面が握っている値は変わらない。3 つの持ち主へ読み直させる。
            stores.preferences.reloadFromDefaults()
            for profile in AppearanceProfile.allCases {
                let live = profile == .normal
                    ? stores.preferences.appearance : stores.preferences.privateAppearance
                live.copyValues(from: AppearanceSettings(profile: profile, defaults: stores.defaults))
            }
            stores.keyBindings.reloadFromDefaults()
            // ブックマークの並べ方は `SavedSettings.app` に直に持つ(テストの保存先では読まない ―― 実物の
            // 設定に触らない)。
            if stores.defaults.isApp {
                stores.bookmarks.reloadSortOptionsFromDefaults()
            }
        }
        // 「起動時のフォルダ: よく使う項目」の相手を、取り込んだ一覧の id に合わせ直す(2026-10-04 の監査 ST-12。設定の id は
        // 書き出した側の項目のもの)。よく使う項目か設定のどちらかを取り込んだときだけ。
        if (file.fileBrowser != nil && policy(.fileBrowser) != .ignore) || (file.settings != nil && policy(.settings) != .ignore) {
            // 設定の id が今の一覧のどれでもなく、書き出した側で選んでいた項目のパスが一覧にあれば、その項目の id を入れる。
            // パスを持たない以前の JSON では何もしない(推測で別の項目を選ばない)。
            if stores.favoriteLocations.item(idString: stores.preferences.fileBrowserStartupFavoriteID) == nil,
               let path = file.fileBrowser?.startupFavoritePath, let match = stores.favoriteLocations.items.folder(at: path) {
                stores.preferences.fileBrowserStartupFavoriteID = match.id.uuidString
            }
        }
        return summary
    }
}
