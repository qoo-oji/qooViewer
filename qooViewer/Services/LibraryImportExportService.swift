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

    // MARK: - エクスポート: 選択・結果

    struct ExportSelection {
        var includeBookmarks: Bool
        var includeLayouts: Bool
        var includeMetadata: Bool
        /// ファイル名からメタデータを作る規則(qooMeta。アプリ全体の設定)を含めるかどうか。
        var includeMetadataRules: Bool
        /// ライブラリ・コレクション・その中の本(改善要望5)を含めるかどうか。
        var includeCollections: Bool
        // ここから下は 2026-09-23(利用者の運用: この JSON とコレクション表紙の組をバックアップとして
        // 持ち、フォルダのアクセス権以外は JSON を読めば環境が戻るようにしたい)。
        /// 本ごとの読書位置と表示の状態(`BookReadingState`)。
        var includeReadingStates: Bool = true
        /// スマートライブラリのスマートコレクション・対象フォルダ・ピン留め。
        var includeSmartLibrary: Bool = true
        /// ファイルブラウザのよく使う項目と自動リネームの規則。
        var includeFileBrowser: Bool = true
        /// 環境設定(`AppPreferences` / `AppearanceSettings` / キー・マウスの割り当て)。
        var includeSettings: Bool = false

        /// 書き出しのウインドウが開いたときのチェック(`LibraryExportWindow`)。2026-12-08、段 5g でウインドウの `@State` の初期値から
        /// ここへ移した(既定をテストから確かめるため。台帳 B:E8:設定)。本ごとのデータは入れ、アプリ全体の設定(規則・環境設定)は外す ――
        /// 取り込み側の設定を丸ごと置き換えるものなので(バックアップとして丸ごと取っておくときは「すべて」で入れる)。
        static let windowDefault = ExportSelection(
            includeBookmarks: true, includeLayouts: true, includeMetadata: true,
            includeMetadataRules: false, includeCollections: true,
            includeReadingStates: true, includeSmartLibrary: true, includeFileBrowser: true,
            includeSettings: false
        )
    }

    /// 本ごとのデータ以外を読み書きするための持ち主(2026-09-23 に足した 4 カテゴリだけが使う)。
    ///
    /// **省略できる**(nil ならその 4 カテゴリは書き出さない・取り込まない)。「ブックマーク・
    /// レイアウトの編集」など、これらに用の無い画面の呼び出しをそのままにしておくため。
    @MainActor
    struct BackupStores {
        /// 読書位置の窓口(2026-12-08、保存データの読み書きの共通化の段 2 ―― 以前は窓口が無く、共有の `ModelContext` から直に読み書きしていた。
        /// 表 D の D-23)。
        var readingStates: ReadingStateStore
        var smartLibrary: SmartLibraryStore
        var favoriteLocations: FavoriteLocationStore
        var autoRename: AutoRenameStore
        var preferences: AppPreferences
        var keyBindings: KeyBindingStore
        /// 環境設定の保存先。テストは専用の suite を渡す。
        var defaults: UserDefaults = .standard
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
        selection: ExportSelection,
        bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore,
        metadataStore: BookMetadataStore,
        metadataRulesStore: MetadataRulesStore,
        collectionStore: CollectionStore,
        backupStores: BackupStores? = nil,
        cachesPageList: Bool = true
    ) async -> (QooLibraryExportFile, ExportResult) {
        var file = QooLibraryExportFile()
        var result = ExportResult()

        if selection.includeBookmarks {
            let (bookmarks, skipped) = await exportBookmarks(
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                cachesPageList: cachesPageList
            )
            file.bookmarks = bookmarks
            result.skippedBookmarkBookIDs = skipped
        }
        if selection.includeLayouts {
            let (layouts, skipped) = await exportLayouts(layoutStore: layoutStore)
            file.layouts = layouts
            result.skippedLayoutsBookIDs = skipped
        }
        if selection.includeMetadata {
            file.metadata = exportMetadata(metadataStore: metadataStore, records: layoutStore.fileRecords)
        }
        if selection.includeMetadataRules {
            file.metadataRules = metadataRulesStore.exportableRulesBundle
        }
        if selection.includeCollections {
            file.libraries = exportCollections(collectionStore: collectionStore)
        }
        if let backupStores {
            if selection.includeReadingStates {
                file.readingStates = exportReadingStates(
                    readingStates: backupStores.readingStates, records: layoutStore.fileRecords
                )
            }
            if selection.includeSmartLibrary {
                file.smartLibrary = exportSmartLibrary(store: backupStores.smartLibrary)
            }
            if selection.includeFileBrowser {
                file.fileBrowser = ExportedFileBrowser(
                    favoriteLocationPaths: backupStores.favoriteLocations.items.map(\.path),
                    autoRenameRules: backupStores.autoRename.rules.map(ExportedAutoRenameRule.init),
                    startupFavoritePath: backupStores.favoriteLocations
                        .item(idString: backupStores.preferences.fileBrowserStartupFavoriteID)?.path
                )
            }
            if selection.includeSettings {
                file.settings = SettingsBackup.export(from: backupStores.defaults)
                file.secretFolders = backupStores.secretFolders?.folders
            }
        }
        return (file, result)
    }

    // MARK: - 読書位置の書き出し(2026-09-23)

    /// 読書位置をすべて書き出す。識別子は同定の記録の番号から書く(`exportIdentifier`。2026-12-06、段 8 ―― 以前は同じ本のレイアウトの
    /// 行が覚えている値を使い、無ければその場で実ファイルから取っていた)。識別子が無くても bookID(パス)で書き出す ――
    /// メタデータと同じで、実ファイルが今そこに無くても書き出せることに意味がある。
    private static func exportReadingStates(
        readingStates: ReadingStateStore, records: FileRecordStore?
    ) -> [ExportedBookReadingState] {
        return readingStates.exportValues().map { state in
            let identifier = exportIdentifier(forBookID: state.bookID, records: records)
            return ExportedBookReadingState(
                bookID: state.bookID,
                inodeNumber: identifier.inodeNumber,
                volumeDeviceNumber: identifier.volumeDeviceNumber,
                volumeUUID: identifier.volumeUUID,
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
            )
        }
        .sorted { $0.bookID < $1.bookID }
    }

    /// 書き出す本の識別子(2026-12-06、段 8)。**同定の記録の番号**(inode + ボリューム UUID。値の写しを引くだけで、記録の属性も
    /// 行も読まず、ファイルにも触らない)。デバイス番号はマウント順で変わるので意味が無く、0 を書く(欄は形のために残す ―― 読み込みは
    /// inode とボリューム UUID だけで照らす)。記録の無い本(番号が永続しないボリューム・一度も開いていない本)は書かない。
    /// 以前は行の列から書き、無ければ書き出しの最中に本を探して取り、行にも書き足していた。
    static func exportIdentifier(forBookID bookID: String, records: FileRecordStore?)
        -> (inodeNumber: Int64?, volumeDeviceNumber: Int64?, volumeUUID: String?) {
        guard let node = records?.node(forPath: bookID) else { return (nil, nil, nil) }
        return (node.inodeNumber, 0, node.volumeUUID)
    }

    // MARK: - スマートライブラリの書き出し(2026-09-23)

    private static func exportSmartLibrary(store: SmartLibraryStore) -> ExportedSmartLibrary {
        var pins: [String: [SmartFacetValue]] = [:]
        for (field, values) in store.pins where !values.isEmpty {
            pins[field.rawValue] = values
        }
        return ExportedSmartLibrary(
            shelves: store.shelves, folderPaths: store.folders.map(\.path), pins: pins
        )
    }

    // MARK: - 書誌メタデータの書き出し

    /// 登録済みのメタデータをすべて書き出す。
    ///
    /// 他のカテゴリと違い「ファイルが見つからなかった本」を集めていない(ExportResultへも
    /// 積まない)。メタデータは本の中身に一切依存しない情報で、書き出すために実ファイルを
    /// 開く必要が無く、ファイルが今そこにあるかどうかは書き出せるかどうかに影響しないため。
    private static func exportMetadata(metadataStore: BookMetadataStore, records: FileRecordStore?) -> [ExportedBookMetadataEntry] {
        metadataStore.allMetadata()
            .map { ExportedBookMetadataEntry($0, identifier: exportIdentifier(forBookID: $0.bookID, records: records)) }
            // 出力の並びを安定させる(allMetadata()は辞書の値のため順不同)。同じ内容の
            // ライブラリから書き出したJSONが毎回同じ並びになり、差分を取りやすい。
            .sorted { $0.bookID < $1.bookID }
    }

    // MARK: - 本の場所(2026-12-06、同定の共通化の段 8)

    // 保存データの本の場所は、同定の記録から求める。読み込みは 1 冊ずつ: (1) JSON の inode + ボリューム UUID で記録を引き、その記録の
    // パスで、(2) 引けなければ JSON のパスで、`StoredBookLocator.locateNow`(共通の判定。手がかりは記録のブックマーク)。見つけた本で
    // 記録の無いものは登録する(`FileRegistration.inspect` → `register`)。リンク・エイリアスそのもの・ゴミ箱の中なら、その本の保存データは
    // 読み込まない(仕様 §2)。メインでは値を写すだけ(1 冊あたり辞書の引き 2 回)、ファイルに触るのはまとめて 1 回の FileIO の上。
    //
    // 以前(`bookLocatorHints`・`gatherHints`・`FileNodeIndexes`・`locate`)は、JSON の識別子と一致する**行のブックマーク**を 3 つの
    // ストアから集め、1 つずつ解いて `fileExists` を見ていた(行の索引を段ごとに作り直しながら)。

    /// 1 冊ぶんの手がかり(メインで写した値。FileIO へ渡す)。
    nonisolated struct BookLocatorMaterial: Sendable {
        /// JSON(または行)に書いてあるパス。
        let bookID: String
        /// 場所を求める材料(記録のパスと、記録のブックマーク)。
        let material: StoredBookLocator.Material
        /// 記録がある(見つけても登録は要らない)。
        let isRecorded: Bool
    }

    /// 見つけた場所。
    nonisolated enum BookLocation: Sendable {
        /// 見つかった。`registration` は記録の無い本の登録の材料(登録済み・登録しないときは nil)。
        case found(URL, registration: FileRegistration.Facts?)
        /// リンク・エイリアスそのもの・ゴミ箱の中(仕様 §2。保存データを読み込まない)。
        case refused
        case notFound

        var url: URL? {
            if case .found(let url, _) = self { return url }
            return nil
        }
    }

    @MainActor
    static func locatorMaterial(
        bookID: String, inodeNumber: Int64?, volumeUUID: String?, records: FileRecordStore?
    ) -> BookLocatorMaterial {
        var path = MountTable.normalized(bookID)
        if let inodeNumber, let volumeUUID, let records,
           let recorded = records.path(forNode: .init(inodeNumber: inodeNumber, volumeUUID: volumeUUID)) {
            path = recorded
        }
        return BookLocatorMaterial(
            bookID: bookID, material: StoredBookLocator.material(forRecordedPath: path, records: records),
            isRecorded: records?.probe(forPath: path) != nil)
    }

    /// 1 冊の場所。**ブロッキングする**ので FileIO の上で。
    /// - Parameter registers: 見つけた本で記録の無いものを登録の材料にするか(読み込みだけ。書き出しは記録を作らない)。
    nonisolated static func locate(
        _ material: BookLocatorMaterial, context: FileJudgement.Context, registers: Bool
    ) -> BookLocation {
        switch StoredBookLocator.locateNow(material.material, purpose: .background, context: context) {
        case .found(let url):
            guard registers, !material.isRecorded else { return .found(url, registration: nil) }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            switch FileRegistration.inspect(url, makesBookmark: true) {
            case .accepted(let facts): return .found(url, registration: facts)
            case .refused: return .refused
            case .notFound: return .notFound
            }
        case .inTrash:
            return .refused
        case .offline, .missing, .unverifiable:
            return .notFound
        }
    }

    /// 何冊ぶんもまとめて、1 回の `FileIO` で(並びは `materials` のまま)。
    static func locateAll(_ materials: [BookLocatorMaterial], registers: Bool) async -> [BookLocation] {
        guard !materials.isEmpty else { return [] }
        return await FileIO.perform(qos: .utility) {
            let context = FileJudgement.Context.current()
            return materials.map { locate($0, context: context, registers: registers) }
        }
    }

    /// 見つけた本を記録へ登録する(まとめて 1 回の保存)。
    @MainActor
    static func register(_ locations: [BookLocation], in records: FileRecordStore?) {
        guard let records else { return }
        var registered = false
        for location in locations {
            guard case .found(_, let facts?) = location else { continue }
            records.register(facts, saving: false)
            registered = true
        }
        if registered { records.save() }
    }

    /// bookIDの本を実際に読み込む(場所 + セキュリティスコープの開始/終了 + BookLoader)。
    /// 失敗した場合(見つからない/リンク・ゴミ箱の中/読み込みエラー)はnilを返す。
    ///
    /// 場所は同定の記録から(上の節)。読み込んだ本の居場所の事実(識別子・指紋・ブックマーク。`BookSourceFacts`)は `FileIO` の上で
    /// 求める。返す本の `sourceFacts` が埋まっているので、レイアウトの行を作る書き込み(`LayoutStore.applyImportedLayout`)もメインで
    /// ファイルに触らない。
    ///
    /// - Parameter makesBookmark: 行に添えるブックマークも作るか(レイアウトの取り込み ―― 行を作る ―― だけ)。
    /// - Parameter registers: 見つけた本で記録の無いものを登録するか(読み込みだけ。書き出しは記録を作らない)。
    private static func loadBook(
        bookID: String, inodeNumber: Int64?, volumeUUID: String?, records: FileRecordStore?,
        cachesPageList: Bool, makesBookmark: Bool, registers: Bool
    ) async -> MangaBook? {
        // StackNest の参照ファイルの本は、保存データの書き出しでも読み込みでも本を読み込まない(読み込みは StackNest へ問い合わせる。
        // 読み込みでは `apply` が先に外している ―― removingStackNestBooks)。
        guard !isStackNestReferenceFile(bookID) else { return nil }
        let material = locatorMaterial(bookID: bookID, inodeNumber: inodeNumber, volumeUUID: volumeUUID, records: records)
        let locations = await locateAll([material], registers: registers)
        guard let url = locations.first?.url else { return nil }
        if registers { register(locations, in: records) }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        guard var book = try? await BookLoader.load(from: url, cachesPageList: cachesPageList) else { return nil }
        let sourceURL = book.sourceURL
        book.sourceFacts = await FileIO.perform(qos: .utility) { BookSourceFacts.probe(sourceURL, makesBookmark: makesBookmark) }
        return book
    }

    /// `loadBook` で読み込み、読み込みの待ち(W1)の間に本が動いていたら、移った先でもう一度読み込む(点検表 D10 の K4 ―― F7。
    /// 段 3 でブックマークの読み込みに入れた形を、段 5g でレイアウトの読み込みにも使うため 1 つにした)。読み込み直すので、ページの鍵(フォルダの
    /// 本は絶対パス)・並び・除外は移った先の本と保存データで揃い、付け替えの分岐は要らない。
    ///
    /// 読み込み直す間にまた動いたら、もう一度。動き続ける本は 3 回で諦め、読み込めなかった本と同じく nil を返す。
    ///
    /// **控えは最初に見つけた本の ID から 1 回だけ当てる**(2026-12-08、段 5g のレビュー R5g-1。以前は読み込み直した本の ID へ控えを最初から当て直したので、
    /// 待つ間に P の本 B が Z へ、続いて本 A が P へ動くと、P で読み直した A に「P→Z」をもう一度当てて B を読み、A の保存データを B へ書いた)。
    ///
    /// - Parameter relocations: **この本の読み込みの待ちの直前に**作った控え(その前に届いた別の本の付け替えを当てない ―― 段 3 のレビュー R3-3)。
    private static func loadBookFollowingRelocations(
        bookID: String, inodeNumber: Int64?, volumeUUID: String?, records: FileRecordStore?,
        cachesPageList: Bool, makesBookmark: Bool, registers: Bool, relocations: BookRelocationLog
    ) async -> MangaBook? {
        guard var book = await loadBook(
            bookID: bookID, inodeNumber: inodeNumber, volumeUUID: volumeUUID, records: records,
            cachesPageList: cachesPageList, makesBookmark: makesBookmark, registers: registers
        ) else { return nil }
        let found = book.id
        var reloads = 0
        while relocations.current(found) != book.id {
            guard reloads < 3, let reloaded = await loadBook(
                bookID: relocations.current(found), inodeNumber: inodeNumber, volumeUUID: volumeUUID, records: records,
                cachesPageList: cachesPageList, makesBookmark: makesBookmark, registers: registers
            ) else { break }
            book = reloaded
            reloads += 1
        }
        return relocations.current(found) == book.id ? book : nil
    }

    private static func exportBookmarks(
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        cachesPageList: Bool
    ) async -> ([ExportedBookmarkEntry], [String]) {
        var result: [ExportedBookmarkEntry] = []
        var skipped: [String] = []

        for group in bookmarkStore.groups {
            // 行(SwiftData のモデル)は**待つ前に値へ写す**(2026-10-25 のハング・クラッシュの監査 A6-4)。下の loadBook は本を
            // 読み込むので数秒待ちうる。その間にこの本のブックマークが消される(ビューアのトグル・編集ウインドウ・「差し替わった本」の
            // 片付け)と、待った後に消えた行を読んで落ちうる。ほかの書き出し(読書位置・レイアウト・コレクション)は先に写していた。
            let bookmarks = bookmarkStore.bookmarks(forBookID: group.bookID)
                .sorted { $0.pageIndex < $1.pageIndex }
                .map { (pageKey: $0.pageKey, pageIndex: $0.pageIndex, name: $0.name) }
            guard !bookmarks.isEmpty else { continue }
            // 識別子は同定の記録の番号(`exportIdentifier`。段 8 ―― 以前は行の値、無ければ読み込んだ本から取り、行にも書き足していた)。
            let identifier = exportIdentifier(forBookID: group.bookID, records: layoutStore.fileRecords)
            // 本を読み込むのは、古い行のページ番号を鍵へ直すため(下)。場所は同定の記録から。書き出しは記録を作らない。
            guard let book = await loadBook(
                bookID: group.bookID, inodeNumber: nil, volumeUUID: nil, records: layoutStore.fileRecords,
                cachesPageList: cachesPageList, makesBookmark: false, registers: false
            ) else {
                skipped.append(group.bookID)
                continue
            }
            let settings = layoutStore.bookLayoutSettings(forBookID: group.bookID)
            let excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: group.bookID)
                    .filter { $0.state == .excluded }
                    .map(\.pageKey)
            )
            // 鍵を持っていればそれが権威(Bookmark.pageKey参照)。持っていない古い行だけ、
            // 番号から引く ―― ただしその番号は**従来順**で記録されているため、今の実効順で
            // 引くと別のページの鍵を書き出してしまう(BookExportViewModel.exportOneの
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
                    inodeNumber: identifier.inodeNumber,
                    volumeDeviceNumber: identifier.volumeDeviceNumber,
                    volumeUUID: identifier.volumeUUID,
                    bookmarks: entries
                )
            )
        }
        return (result, skipped)
    }

    /// レイアウト設定はpageKeyをそのまま使うため、本を読み込み直す必要が無く軽量に書き出せる。識別子は同定の記録の番号
    /// (`exportIdentifier`。段 8 ―― 以前は行の値、無ければ見つけた本から取り、行にも書き足していた)。
    ///
    /// ファイルが見つからなかった本のパスを、書き出しの画面の下にまとめて出す(ユーザー要望。レイアウト設定そのものは実ファイルの
    /// 有無に関わらず書き出す)。在るかの確かめは保存データから本の場所を割り出す口(`StoredBookLocator`)で、まとめて `FileIO` の上。
    private static func exportLayouts(layoutStore: LayoutStore) async -> ([ExportedBookLayoutEntry], [String]) {
        // 行の値は待つ前に写し取る(待っている間にほかの窓が行を消しうる)。
        var entries: [ExportedBookLayoutEntry] = []
        var materials: [StoredBookLocator.Material] = []
        let records = layoutStore.fileRecords
        for bookID in layoutStore.layoutBookIDs {
            // 全冊を回るので、本全体は 3 つの欄だけ読む(値を丸ごと写さない ―― 段 5c のレビュー R5c-4)。
            let settings = layoutStore.bookLevelLayout(forBookID: bookID)
            let overrides = layoutStore.pageOverrides(forBookID: bookID)
            let rotations = layoutStore.pageRotations(forBookID: bookID)
            guard settings != nil || !overrides.isEmpty || !rotations.isEmpty else { continue }

            let identifier = exportIdentifier(forBookID: bookID, records: records)
            materials.append(StoredBookLocator.material(forRecordedPath: bookID, records: records))

            var pages: [String: ExportedPageState] = [:]
            for override in overrides {
                pages[override.pageKey] = ExportedPageState(state: override.state.rawValue)
            }
            entries.append(
                ExportedBookLayoutEntry(
                    bookID: bookID,
                    inodeNumber: identifier.inodeNumber,
                    volumeDeviceNumber: identifier.volumeDeviceNumber,
                    volumeUUID: identifier.volumeUUID,
                    layout: ExportedBookLayout(
                        readingDirection: settings?.readingDirection?.stableID,
                        forcedDisplayMode: settings?.displayMode?.stableID,
                        pageOrder: settings?.pageOrder,
                        pages: pages.isEmpty ? nil : pages,
                        rotations: rotations.isEmpty ? nil : rotations
                    )
                )
            )
        }

        let sendableMaterials = materials
        let found: [Bool] = await FileIO.perform(qos: .utility) {
            let context = FileJudgement.Context.current()
            return sendableMaterials.map { StoredBookLocator.resolveNow($0, purpose: .background, context: context) != nil }
        }
        let skipped = zip(entries, found).filter { !$0.1 }.map(\.0.bookID)
        return (entries, skipped)
    }

    // MARK: - コレクションの書き出し

    /// ライブラリ → コレクション → 本を、ストアの公開APIだけを経由して書き出す。
    ///
    /// レイアウトと違い「ファイルが見つからなかった本」を`ExportResult`へ積まない ―― 参考情報
    /// (パス・タイトル・追加日時)だけで書き出せる。識別子は同定の記録の番号(`exportIdentifier`。段 8 ―― 以前は行の値、無ければ
    /// 実体を探して取り、行にも書き足していた)。ファイルには触らない。
    ///
    /// 並びは追加日時の昇順で固定する。同じ内容のライブラリから書き出したJSONが毎回同じ並びに
    /// なり、差分を取りやすい(exportMetadataがbookID順に揃えているのと同じ理由)。
    private static func exportCollections(collectionStore: CollectionStore) -> [ExportedLibrary] {
        let records = collectionStore.fileRecords
        var libraries: [ExportedLibrary] = []
        for library in collectionStore.libraries {
            var collections: [ExportedCollection] = []
            // 並びそのものには指定を効かせない(applyingPins: false)。ここは差分を取りやすく
            // するための固定の並びで、画面の見え方とは別物。
            for collection in collectionStore.collections(inLibraryID: library.id, sort: .dateAddedAscending, applyingPins: false) {
                var books: [ExportedCollectionBook] = []
                for item in collectionStore.items(inCollectionID: collection.id, sort: .dateAddedAscending) {
                    let identifier = exportIdentifier(forBookID: item.bookID, records: records)
                    books.append(ExportedCollectionBook(
                        bookID: item.bookID,
                        inodeNumber: identifier.inodeNumber,
                        volumeDeviceNumber: identifier.volumeDeviceNumber,
                        volumeUUID: identifier.volumeUUID,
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
                // いないため。BookLibrary.displayName参照)。
                name: library.displayName(language: AppLanguage.currentLocale),
                usesDefaultName: library.usesDefaultName,
                coverAspectRatio: library.coverAspectRatio.rawValue,
                coverCropAnchor: library.coverCropAnchor.rawValue,
                coverFit: library.coverFit.rawValue,
                // 常に先頭/末尾の指定は**名前で**書き出す(ExportedLibrary.pinnedFirstCollection)。
                pinnedFirstCollection: collectionStore.pinnedFirstCollection(inLibraryID: library.id)?.name,
                pinnedLastCollection: collectionStore.pinnedLastCollection(inLibraryID: library.id)?.name,
                collections: collections
            ))
        }
        return libraries
    }

    // MARK: - JSONの読み書き

    /// 符号化はここ(メイン。JSON の型の `Codable` はメインに分離されている)、書き込みは FileIO の上で(保存先が応答しない共有でも
    /// メインを止めない。2026-10-05 の効率の監査 A4)。
    static func write(_ file: QooLibraryExportFile, to url: URL) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(file)
        try await FileIO.perform { try data.write(to: url, options: .atomic) }
    }

    /// 読み込みは FileIO の上で、復号はここ(メイン)で(`write` と同じ分け方。2026-10-11 の規約監査 ―― 以前はパネルの完了ハンドラ
    /// から同期で読み、選んだファイルが応答しない共有の上だとメインが止まった)。
    static func read(from url: URL) async throws -> QooLibraryExportFile {
        let data = try await FileIO.perform { try Data(contentsOf: url) }
        return try JSONDecoder().decode(QooLibraryExportFile.self, from: data)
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

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            switch self {
            case .overwrite: return "Overwrite"
            case .merge: return "Merge"
            case .ignore: return "Ignore"
            }
        }
    }

    struct ImportPolicies {
        var bookmarks: ImportPolicy = .merge
        var layouts: ImportPolicy = .merge
        var metadata: ImportPolicy = .merge
        /// 規則(qooMeta。以前はフォーマット定義)は「アプリ全体で1組の設定」であって本ごとのデータではないため、
        /// mergeという概念が無い(2つの差分を混ぜても意味のある結果にならない)。
        /// overwrite(丸ごと差し替え)かignore(取り込まない)の2択として扱い、UIでもそのように
        /// 出し分ける(LibraryImportWindow参照)。既定はignore = 相手の規則で
        /// 自分の設定を勝手に置き換えない、という安全側。
        var metadataRules: ImportPolicy = .ignore
        /// コレクション(改善要望5)。overwriteはライブラリ・コレクション・登録した本を
        /// すべて消してから取り込む(カバー画像も消える)。
        var collections: ImportPolicy = .merge
        /// 読書位置(2026-09-23)。merge は読書位置をまだ持っていない本にだけ入れる。
        var readingStates: ImportPolicy = .merge
        /// スマートライブラリ(2026-09-23)。overwrite は手元のスマートコレクション・対象フォルダ・
        /// ピン留めを捨ててから入れる。
        var smartLibrary: ImportPolicy = .merge
        /// ファイルブラウザのよく使う項目と自動リネームの規則(2026-09-23)。
        var fileBrowser: ImportPolicy = .merge
        /// 環境設定(2026-09-23)。規則(metadataRules)と同じく「アプリ全体で1組の設定」なので
        /// merge という概念が無く、overwrite(書いてあるキーだけ上書き)か ignore の2択。
        /// 既定は ignore ―― 相手の設定で自分の設定を勝手に置き換えない、という安全側。
        var settings: ImportPolicy = .ignore

        /// 読み込みのウインドウが開いたときの方針(`LibraryImportWindow`。開き直すたびにここから始める)。2026-12-08、段 5g でウインドウの
        /// `defaultPolicies` からここへ移した(既定をテストから確かめるため。台帳 B:E8:設定)。ウインドウは、ここの各欄の既定と同じ値
        /// (規則・環境設定は無視、ほかは足す)を別に書いていた ―― 1 つにした。
        /// 以前のファイルの `favorites`(お気に入り。2026-10-24 に機能ごと削除)は読み飛ばす。
        static var windowDefault: ImportPolicies { ImportPolicies() }
    }

    /// 取り込むファイルから、StackNest の本(参照ファイルのパスの本)をすべてのカテゴリで外す(`apply` のコメント)。外した本の bookID も返す。
    static func removingStackNestBooks(from file: QooLibraryExportFile) -> (QooLibraryExportFile, Set<String>) {
        var file = file
        var removed = Set<String>()
        func keeps(_ bookID: String) -> Bool {
            guard isStackNestReferenceFile(bookID) else { return true }
            removed.insert(bookID)
            return false
        }
        file.bookmarks = file.bookmarks?.filter { keeps($0.bookID) }
        file.layouts = file.layouts?.filter { keeps($0.bookID) }
        file.metadata = file.metadata?.filter { keeps($0.bookID) }
        file.readingStates = file.readingStates?.filter { keeps($0.bookID) }
        if var libraries = file.libraries {
            for libraryIndex in libraries.indices {
                for collectionIndex in libraries[libraryIndex].collections.indices {
                    libraries[libraryIndex].collections[collectionIndex].books.removeAll { !keeps($0.bookID) }
                }
            }
            file.libraries = libraries
        }
        return (file, removed)
    }

    struct ImportSummary {
        /// StackNest の本なので読み込まなかった本の数(`removingStackNestBooks`)。
        var stackNestSkippedBooks = 0
        var bookmarksImportedBooks = 0
        var bookmarksImportedEntries = 0
        var bookmarksSkippedBookIDs: [String] = []
        var layoutsImportedBooks = 0
        var layoutsSkippedBookIDs: [String] = []
        var metadataImportedBooks = 0
        /// 本がゴミ箱の中・リンクだったので読み込まなかったメタデータ・読書位置の本の数(登録の決まり。知らせるために数える ――
        /// 2026-12-07、同定の外の点検表の G12。以前は数えずに落とした)。
        var metadataRefusedBooks = 0
        var readingStatesRefusedBooks = 0
        var didImportMetadataRules = false
        /// 規則を読めずに取り込まなかったときの理由(なければ空)。
        var metadataRuleErrors: [String] = []
        var collectionsImportedLibraries = 0
        var collectionsImportedCollections = 0
        var collectionsImportedBooks = 0
        /// 実体が見つからず、コレクションへ入れられなかった本のbookID(=JSON上のパス)。
        var collectionsSkippedBookIDs: [String] = []
        /// 読み込む先の既存のコレクションがフォルダと同期しているため、足さなかった本の数(同期しているコレクションは手で足さない ――
        /// `CollectionStore.syncedAddRefusal`。断ったら知らせる決まり。2026-12-07、PR #5 のレビュー: 以前は黙って飛ばした)。
        var collectionsSkippedSyncedBooks = 0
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
    }

    /// - Parameter cachesPageList: 取り込み/書き出しの途中で読み直す本を、ページ一覧の
    ///   ディスクキャッシュ(BookPageListCache)へ書き戻すかどうか。単体テストはここをfalseに
    ///   して、実物のアプリと同じ保存先(テストはTEST_HOST=実物のアプリの中で走る)へ
    ///   テスト用の本の痕跡を残さないようにする。通常の経路(取り込み/書き出しウインドウ)は
    ///   既定のtrueのまま ―― 一度読んだ本のページ一覧は、次に開くときの近道として残しておく。
    static func apply(
        _ file: QooLibraryExportFile,
        policies: ImportPolicies,
        bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore,
        metadataStore: BookMetadataStore,
        metadataRulesStore: MetadataRulesStore,
        collectionStore: CollectionStore,
        backupStores: BackupStores? = nil,
        cachesPageList: Bool = true
    ) async -> ImportSummary {
        var summary = ImportSummary()
        // StackNest の本(参照ファイル)には保存データを残さない(MangaBook.leavesNoRecord)。取り込むファイルにあっても、どのカテゴリでも
        // 読み込まない(本を読み込むカテゴリは StackNest へ問い合わせることにもなる)。飛ばした冊数は結果に出す(見つからなかった本とは
        // 分けて数える)。
        let (file, stackNestBookIDs) = Self.removingStackNestBooks(from: file)
        summary.stackNestSkippedBooks = stackNestBookIDs.count

        if let libraries = file.libraries, policies.collections != .ignore {
            await applyCollections(
                libraries, policy: policies.collections,
                collectionStore: collectionStore,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                summary: &summary
            )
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
        if let layouts = file.layouts, policies.layouts != .ignore {
            await applyLayouts(
                layouts, policy: policies.layouts,
                layoutStore: layoutStore, bookmarkStore: bookmarkStore,
                cachesPageList: cachesPageList, summary: &summary
            )
        }
        if let bookmarks = file.bookmarks, policies.bookmarks != .ignore {
            await applyBookmarks(
                bookmarks, policy: policies.bookmarks,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                cachesPageList: cachesPageList, summary: &summary
            )
        }
        if let metadata = file.metadata, policies.metadata != .ignore {
            await applyMetadata(
                metadata, policy: policies.metadata,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                metadataStore: metadataStore, summary: &summary
            )
        }
        if policies.metadataRules != .ignore {
            if let bundle = file.metadataRules {
                summary.metadataRuleErrors = metadataRulesStore.replaceRules(withBundle: bundle)
                summary.didImportMetadataRules = summary.metadataRuleErrors.isEmpty
            } else if let formats = file.metadataFormats {
                // 以前の形(formatVersion 3・4)。ファイル名フォーマットだけを利用者のルールセットとして取り込む
                // (QooLibraryExportFile.formatVersion のコメント)。
                summary.metadataRuleErrors = metadataRulesStore.importLegacyFilenameFormats(formats.filenameFormats)
                summary.didImportMetadataRules = summary.metadataRuleErrors.isEmpty
            }
        }
        if let backupStores {
            if let states = file.readingStates, policies.readingStates != .ignore {
                await applyReadingStates(
                    states, policy: policies.readingStates, readingStates: backupStores.readingStates,
                    bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                    summary: &summary
                )
            }
            if let smart = file.smartLibrary, policies.smartLibrary != .ignore {
                // 在るかの確かめは FileIO の上で(段 5。BackupFolderPaths.importable)。
                let importable = await BackupFolderPaths.importable(smart.folderPaths)
                let added = backupStores.smartLibrary.importBackup(
                    shelves: smart.shelves, folderPaths: smart.folderPaths,
                    pins: decodePins(smart.pins), replacingExisting: policies.smartLibrary == .overwrite,
                    importable: importable
                )
                summary.smartLibraryImportedShelves += added.shelves
                summary.smartLibraryImportedFolders += added.folders
            }
            if let browser = file.fileBrowser, policies.fileBrowser != .ignore {
                let replacing = policies.fileBrowser == .overwrite
                let importable = await BackupFolderPaths.importable(browser.favoriteLocationPaths)
                summary.fileBrowserImportedLocations += backupStores.favoriteLocations.importBackup(
                    paths: browser.favoriteLocationPaths, replacingExisting: replacing, importable: importable
                )
                let importedRules = browser.autoRenameRules.map(\.rule)
                let importableTargets = await BackupFolderPaths.importable(AutoRenameStore.targetPaths(of: importedRules))
                summary.fileBrowserImportedAutoRenameRules += backupStores.autoRename.importBackup(
                    rules: importedRules, replacingExisting: replacing, importable: importableTargets
                )
            }
            // シークレットフォルダは足すだけ(上書きでも外さない。QooLibraryExportFile.secretFolders のコメント)。
            if let secretFolders = file.secretFolders, policies.settings != .ignore, let store = backupStores.secretFolders {
                summary.importedSecretFolderCount = store.importBackup(paths: secretFolders, replacingExisting: false)
            }
            if let settings = file.settings, policies.settings != .ignore {
                summary.importedSettingsCount = SettingsBackup.apply(settings, to: backupStores.defaults)
                // 保存先を書き替えただけでは、画面が握っている値は変わらない。3 つの持ち主へ読み直させる。
                backupStores.preferences.reloadFromDefaults()
                for profile in AppearanceProfile.allCases {
                    let live = profile == .normal
                        ? backupStores.preferences.appearance : backupStores.preferences.privateAppearance
                    live.copyValues(from: AppearanceSettings(profile: profile, defaults: backupStores.defaults))
                }
                backupStores.keyBindings.reloadFromDefaults()
                // ブックマークの並べ方は `UserDefaults.standard` に直に持つ(テストの保存先では読まない ―― 実物の
                // 設定に触らない)。
                if backupStores.defaults === UserDefaults.standard {
                    bookmarkStore.reloadSortOptionsFromDefaults()
                }
            }
            // 「起動時のフォルダ: よく使う項目」の相手を、取り込んだ一覧の id に合わせ直す(2026-10-04 の監査 ST-12。設定の id は
            // 書き出した側の項目のもの)。よく使う項目か設定のどちらかを取り込んだときだけ。
            if (file.fileBrowser != nil && policies.fileBrowser != .ignore) || (file.settings != nil && policies.settings != .ignore) {
                backupStores.favoriteLocations.reconcileStartupFavorite(
                    preferences: backupStores.preferences, exportedPath: file.fileBrowser?.startupFavoritePath
                )
            }
        }
        return summary
    }

    /// 件数ぶんのループ(保存データの読み込みの段)で、ときどきメインを譲る(2026-10-06 の応答性の点検 R4-2)。`Task.yield()` ではなく
    /// 眠る ―― 譲った先がメインキューの同じ汲み出しの中で戻ってくると、入力・描画が挟まらない(`BookMetadataStore.upsertAllInBatches`)。
    ///
    /// - Returns: 譲ったか。**譲った後は、段の頭で取った行の控え(識別子の索引・行の辞書)を取り直すこと** ―― 譲っている間にほかの
    ///   ウインドウが行を消す・作る(本を開いたビューアが読書位置の行を消し直す、など)ので、古い控えのまま使うと消えた行へ書く・
    ///   同じ本の行を 2 つ作る(コードレビュー)。
    @discardableResult
    private static func yieldPeriodically(_ index: Int) async -> Bool {
        guard index > 0, index.isMultiple(of: 200) else { return false }
        try? await Task.sleep(for: .milliseconds(1))
        // 待ちの口(テストのための口。差し込まれていなければ素通り ―― WaitGate の型コメント)。
        await WaitGate.pass(.importYield)
        return true
    }

    /// 書き出した形(欄の `rawValue` → 値)を、ストアの形へ。知らない欄は捨てる。
    private static func decodePins(_ pins: [String: [SmartFacetValue]]) -> [SmartFacetField: [SmartFacetValue]] {
        var result: [SmartFacetField: [SmartFacetValue]] = [:]
        for (key, values) in pins {
            guard let field = SmartFacetField(rawValue: key) else { continue }
            result[field] = values
        }
        return result
    }

    // MARK: - 読書位置の取り込み(2026-09-23)

    /// 取り込むページ番号(`applyReadingStates`)。0 以上、記録されたページ数があれば `0..<pageCount` に丸める。
    static func clampedPageIndex(_ index: Int, pageCount: Int?) -> Int {
        let nonNegative = max(index, 0)
        guard let pageCount, pageCount > 0 else { return nonNegative }
        return min(nonNegative, pageCount - 1)
    }

    /// 読書位置を取り込む。メタデータと同じく、本を読み直す必要が無い(ページ番号も鍵もそのまま
    /// 写すだけ)ので、実ファイルが今そこに無い本の読書位置もそのまま取り込める。
    ///
    /// - overwrite: 同じ本の既存の行を書き替える。
    /// - merge: まだ読書位置を持っていない本にだけ入れる。
    private static func applyReadingStates(
        _ entries: [ExportedBookReadingState], policy: ImportPolicy, readingStates: ReadingStateStore,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        summary: inout ImportSummary
    ) async {
        // 他のカテゴリと同じく、同定の記録の番号での照合を優先する(移動後でパスが変わっていても引き継げる)。場所はまとめて
        // FileIO の上で(`locateAll`)、見つけた本は記録へ登録する。リンク・ゴミ箱の中の本の読書位置は読み込まない(段 8)。
        let records = layoutStore.fileRecords
        // 場所を探す間(W1)と途中で譲る間(W2)に本が動いたら、移った先の本の ID へ書く(点検表 D8 の K4 ―― F7。2026-12-08、段 2。以前は待つ前に
        // 見つけたパスへ書き、付け替えの後に古いパスへ読書位置の行を作った)。
        let relocations = BookRelocationLog()
        let located = await locateAll(entries.map {
            locatorMaterial(bookID: $0.bookID, inodeNumber: $0.inodeNumber, volumeUUID: $0.volumeUUID, records: records)
        }, registers: true)
        register(located, in: records)
        /// 上書きで表示設定(読み方向・見開き)が変わった本(保存の後に「最後に表示していた向き」の知らせを出す ―― V2)。
        var displayChangedBookIDs: [String] = []
        for (index, entry) in entries.enumerated() {
            if await yieldPeriodically(index) {
                // 譲っている間の書き込みを残すため、ここまでの分を保存する(窓口の写しは譲っている間の窓口の書き込みも持つので、取り直しは要らない)。
                readingStates.saveImported()
            }
            if case .refused = located[index] {
                summary.readingStatesRefusedBooks += 1
                continue
            }
            let bookID = relocations.current(located[index].url.map { MountTable.normalized($0.path) } ?? entry.bookID)
            // フォルダの本のページの鍵は絶対パスなので、本が別のパスで見つかったら鍵も付け替える(PageKeyRelocation。ブックマーク・
            // レイアウトの取り込みと同じ。2026-09-23 の 3 回目の監査の低 ―― 以前はそのまま写し、ページ番号へ落ちていた)。
            let lastPageKey = entry.lastPageKey.map {
                PageKeyRelocation.relocated($0, fromBookID: entry.bookID, toBookID: bookID) ?? $0
            }
            // ページ番号は書かれた値をそのまま信じない(手で直した・壊れた JSON。Int.max がスマートライブラリの進み具合の計算で
            // 溢れた ―― 2026-10-25 のハング・クラッシュの監査 #7)。0 以上、ページ数が分かればその範囲へ丸める。
            let lastPageIndex = Self.clampedPageIndex(entry.lastPageIndex, pageCount: entry.recordedPageCount)
            // 生の rawValue で写す(知らない値でも落とさない。読む側が既定へ落とす)。
            var value = ReadingStateStore.Value(bookID: bookID, lastPageIndex: lastPageIndex, lastPageKey: lastPageKey,
                                                updatedAt: entry.updatedAt)
            value.displayModeRaw = entry.displayMode
            value.readingDirectionRaw = entry.readingDirection
            value.scalingModeRaw = entry.scalingMode
            value.recordedPageCount = entry.recordedPageCount
            value.recordedSourceModificationDate = entry.recordedSourceModificationDate
            value.recordedSourceFileSize = entry.recordedSourceFileSize
            value.isAtLastPage = entry.isAtLastPage ?? false
            // 行があれば上書きのときだけその場で書き換え(開いているビューアは気づかず次のページ送りで位置を書き戻す ―― 表 B の E8 上書き)、無ければ作る。
            let applied = readingStates.applyImported(value, overwrite: policy == .overwrite)
            guard applied.written else { continue }
            if applied.displayChanged { displayChangedBookIDs.append(bookID) }
            summary.readingStatesImportedBooks += 1
        }
        readingStates.saveImported()
        for bookID in displayChangedBookIDs { readingStates.noteDisplaySettingsChanged(forBookID: bookID) }
    }

    // MARK: - 書誌メタデータの取り込み

    /// メタデータを取り込む。
    ///
    /// 他のカテゴリと異なり、本を読み込む必要が無い(ページキーへの変換が要らない)ため、
    /// ファイルが今そこに無い本のメタデータもそのまま取り込める。これは意図した挙動で、
    /// 「外付けボリュームを繋いでいない状態で別マシンの設定を取り込む」ような使い方ができる。
    ///
    /// - overwrite: ファイルの内容で既存の登録を置き換える。
    /// - merge: まだ登録が無い本にだけ追加する(既存の登録は一切変更しない)。
    ///
    /// ■ メインを長く止めない(2026-10-06 の応答性の点検 R4-2)
    /// 以前は 1 件ごとの場所の照合と、行ごとのブックマークの作成・識別子の stat(`upsertAll` の `sourceURL`)を、await を挟まずに
    /// メインで回していた。メタデータ生成が作った行はブックマークを持たないので、同じ Mac への復元でも行の数だけ作り、実在する本
    /// 5000 件で 8.6 秒止まった(実測。読み込み中の回転表示も止まる)。いまは照合を区切ってメインを譲り(`yieldPeriodically`)、書き込みも
    /// 区切り(`upsertAllInBatches`)、見つけた本の登録(同定の記録)は FileIO の上でまとめて確かめてから入れる(段 8)。
    private static func applyMetadata(
        _ entries: [ExportedBookMetadataEntry], policy: ImportPolicy,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        metadataStore: BookMetadataStore, summary: inout ImportSummary
    ) async {
        // 1件ずつupsertせず、まとめてupsertAllへ渡す。1件ごとにsave()と変更通知が出ると、
        // 通知を購読しているウインドウのreload()が件数ぶん走り、件数の二乗に比例した
        // ディスクI/Oになる(BookMetadataStore.upsertAll(_:)のコメント参照)。
        var batch: [BookMetadataStore.BatchEntry] = []
        batch.reserveCapacity(entries.count)
        var sourceImported = Set<String>()
        // 他のカテゴリと同じく、同定の記録の番号による照合を優先し、見つかった場合は現在のパスをbookIDとして使う(移動後で
        // パスが変わっていても引き継げる)。場所はまとめて FileIO の上で(`locateAll`)、見つけた本は記録へ登録する(段 8 ―― 以前は
        // 行へ手がかりを書き足していた `fillLocators`)。リンク・ゴミ箱の中の本のメタデータは読み込まない。
        let records = metadataStore.fileRecords
        // 場所を探す間(W1)と途中で譲る間・書く区切りの間(W2)に本が動いたら、移った先の本の ID へ書く(点検表 D9 の K4 ―― F7 のメタデータの部分。
        // 2026-12-08、段 5g。読書位置と同じ形)。以前は待つ前に見つけたパスへ書き、付け替えの後に古いパスへメタデータの行を作った。
        let relocations = BookRelocationLog()
        let located = await locateAll(entries.map {
            locatorMaterial(bookID: $0.bookID, inodeNumber: $0.inodeNumber, volumeUUID: $0.volumeUUID, records: records)
        }, registers: true)
        register(located, in: records)
        for (index, entry) in entries.enumerated() {
            await yieldPeriodically(index)
            if case .refused = located[index] {
                summary.metadataRefusedBooks += 1
                continue
            }
            // 見つけた本の ID(控えはここから 1 回だけ当てる ―― 下の `prepare`。段 5g のレビュー R5g-1)と、今の本の ID。
            let found = located[index].url.map { MountTable.normalized($0.path) } ?? entry.bookID
            let bookID = relocations.current(found)
            // 「足す」は、利用者が手を入れた行を変えない ―― 画面の約束は「既存のものは変えない」。置き換えるのはファイル名の読み
            // だけの行(`isParsedOnly`。2026-09-22 から解析した本はすべて行を持つので、それを「まだ無い」とみなす)。以前はロックした
            // 行だけを除いていて、ロックしていない行の直した欄・ルールセットが、読み込んだ値で黙って置き換わった(2026-09-22 の監査)。
            // 項目ごとに回るので、4 属性だけ読む(2026-12-08、段 5d ―― 全冊を回る所なので、値を丸ごと写さず目的の欄だけ読む)。
            if policy == .merge, metadataStore.hasUserMetadata(forBookID: bookID) { continue }
            // 書き出した版の欄の版のまま入れる。版の無い以前のファイル(formatVersion 4 以前・qooMeta の書き出し)の行は、
            // qooMeta の欄が無ければ以前の版の欄の登録として入れる(空の欄を埋めるかを尋ねる。importedFieldsVersion)。
            // 区切りに入れるのは見つけた本の ID(書く直前の `prepare` が今の本の ID へ移す)。
            batch.append(BookMetadataStore.BatchEntry(bookID: found, values: entry.values,
                                                      fieldsVersion: entry.importedFieldsVersion,
                                                      state: entry.importedState))
            if entry.importedSourceMetadata == true { sourceImported.insert(found) }
        }
        // 書く区切りごとに、今の状態で決め直す(点検表 D9 の K4・K6。2026-12-08、段 5g ―― 以前は書き始める前に 1 回だけ確かめ、区切りの間に
        // 譲っている間の変化を見なかった): (1) 照合の間・前の区切りの間に本が動いたら、移った先の本の ID へ書く。(2)「足す」は、その間に利用者が
        // 手を入れた行(またはほかの窓が作った行)を変えない ―― 書く直前に確かめ直す(コードレビュー)。
        // 控えは見つけた本の ID から 1 回だけ当てる(区切りに入れた ID は見つけた本の ID ―― 段 5g のレビュー R5g-1)。取り込み済みの印を付ける本も、
        // その区切りの分だけ今の本の ID で控える(区切りごとに全件の印を引き直さない ―― 同じレビューの R5g-2)。
        var markedInChunk = Set<String>()
        let prepare: ([BookMetadataStore.BatchEntry]) -> [BookMetadataStore.BatchEntry] = { chunk in
            markedInChunk = []
            var current = chunk.map { entry -> BookMetadataStore.BatchEntry in
                var moved = entry
                moved.bookID = relocations.current(entry.bookID)
                if sourceImported.contains(entry.bookID) { markedInChunk.insert(moved.bookID) }
                return moved
            }
            if policy == .merge {
                current.removeAll { metadataStore.hasUserMetadata(forBookID: $0.bookID) }
            }
            return current
        }
        // ファイルの書誌を取り込み済みの印(行の値とは別に持つので、書いた後で立てる)は、区切りごとに立てる ―― 最後にまとめて立てると、
        // 区切りの間にその本を開いたとき、ファイルの書誌を取り込み直してしまう(コードレビュー)。
        summary.metadataImportedBooks += await metadataStore.upsertAllInBatches(batch, prepare: prepare) { written in
            metadataStore.markSourceMetadataImported(Set(written.map(\.bookID)).intersection(markedInChunk))
        }
    }

    // MARK: - コレクションの取り込み

    /// JSONの中のコレクションの位置(何番目のライブラリの何番目のコレクションか)。
    private struct CollectionPosition: Hashable {
        let library: Int
        let collection: Int
    }

    /// 手がかりから、コレクションへ登録する材料を作る。見つからない・リンク・ゴミ箱の中ならその本はnil。
    ///
    /// **`FileIO` の上で走る**(applyCollectionsのコメント参照)。場所は同定の記録から(`locate`。段 8 ―― 以前は行のブックマークを
    /// 1 つずつ解いていた)。見つけた URL は**アクセスを開始してから**触る(監査で指摘 2026-09-13。許可済みフォルダの外の本)。
    static func makePendingItems(
        for materials: [BookLocatorMaterial]
    ) async -> [CollectionStore.PendingItem?] {
        await FileIO.perform(qos: .utility) {
            let context = FileJudgement.Context.current()
            return materials.map { material in
                guard case .found(let url, _) = locate(material, context: context, registers: false) else { return nil }
                let didAccess = url.startAccessingSecurityScopedResource()
                defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                return CollectionStore.makePendingItem(for: url)
            }
        }
    }

    /// 待つ間に本が動いた材料を、移った先で作り直す(`applyCollections`。点検表 D10 の K4 ―― F7)。材料(`PendingItem`)は本の事実・ブックマークを
    /// 持つので、パスだけを書き換えず作り直す。作り直す間にまた動いたら、もう一度。動き続ける本は 3 回で諦め、見つからなかった本に数える(nil)。
    ///
    /// **控えは最初に見つけた本のパスから 1 回だけ当てる**(2026-12-08、段 5g のレビュー R5g-1。作り直した材料のパスへ控えを最初から当て直すと、
    /// 待つ間に P の本 B が Z へ、続いて本 A が P へ動いたとき、P で作り直した A に「P→Z」をもう一度当てて B を入れた)。
    private static func pendingItemsFollowingRelocations(
        _ items: [CollectionStore.PendingItem?], relocations: BookRelocationLog, records: FileRecordStore?
    ) async -> [CollectionStore.PendingItem?] {
        var items = items
        let found = items.map { $0.map { MountTable.normalized($0.url.path) } }
        /// 今の本のパスが、材料のパスと違う(動いた)なら、今の本のパス。
        func movedPath(_ index: Int) -> String? {
            guard let item = items[index], let original = found[index] else { return nil }
            let current = relocations.current(original)
            return current == MountTable.normalized(item.url.path) ? nil : current
        }
        for _ in 0..<3 {
            let moved = items.indices.compactMap { index in movedPath(index).map { (index, $0) } }
            guard !moved.isEmpty else { return items }
            let redone = await makePendingItems(for: moved.map {
                locatorMaterial(bookID: $0.1, inodeNumber: nil, volumeUUID: nil, records: records)
            })
            for (entry, item) in zip(moved, redone) { items[entry.0] = item }
        }
        return items.indices.map { movedPath($0) == nil ? items[$0] : nil }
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
    /// いまは(1)メインで同定の記録から手がかりを写し(locatorMaterial)、(2)場所と登録の材料づくりを外で済ませ
    /// (makePendingItems)、(3)メインへ戻って行を作る。
    ///
    /// 手がかりは**上書きで消す前に**集める(上書きで消すのはコレクションの行で、同定の記録は残る)。
    ///
    /// **`libraries`が空なら何もしない**(上書きでも消さない)。アプリ自身は必ずライブラリを
    /// 1つ以上書き出す(CollectionStore.ensureDefaultLibrary)ので、空の配列は手で編集した
    /// ファイルにしか現れない。そこへ前のファイルで選んだ「上書き」が残っていると、何も
    /// 取り込まれないまま全コレクションと表紙が消えていた(監査で指摘 2026-09-13)。
    private static func applyCollections(
        _ libraries: [ExportedLibrary], policy: ImportPolicy,
        collectionStore: CollectionStore,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        summary: inout ImportSummary
    ) async {
        guard !libraries.isEmpty else { return }

        // (1) 手がかりを集める(メイン。DBを読むだけ)。本はJSONの並びどおりに平らに並べ、
        //     どのコレクションの何冊目からかを控えておく ―― 下のループはライブラリを作れずに
        //     飛ばすことがあるので、順に読み出す形にするとそこから先が1冊ずつずれる。
        var materials: [BookLocatorMaterial] = []
        var startIndexByCollection: [CollectionPosition: Int] = [:]
        // 手がかりは同定の記録から(段 8。記録の番号 → 記録のパス、無ければ JSON のパス)。
        let records = collectionStore.fileRecords
        for (libraryIndex, exportedLibrary) in libraries.enumerated() {
            for (collectionIndex, exportedCollection) in exportedLibrary.collections.enumerated() {
                startIndexByCollection[CollectionPosition(library: libraryIndex, collection: collectionIndex)] = materials.count
                for book in exportedCollection.books {
                    materials.append(locatorMaterial(
                        bookID: book.bookID, inodeNumber: book.inodeNumber, volumeUUID: book.volumeUUID, records: records))
                }
            }
        }
        // (2) 場所と登録の材料づくり(外)。登録そのものはコレクションへ入れるときに行われる(CollectionStore.insertItems)。
        // 材料づくりとフォルダの確かめを待つ間(W1)に本が動いたら、移った先で材料を作り直してから書く(点検表 D10 の K4 ―― F7 のコレクションの部分。
        // 2026-12-08、段 5g。以前は待つ前に見つけたパスのまま登録し、付け替えの後に古いパスの本をコレクションへ入れた)。
        let relocations = BookRelocationLog()
        var resolved = await makePendingItems(for: materials)
        // 自動登録フォルダを実体のパスにする(外。CollectionStore.AutoFolder ―― ほかの入り口と同じく、実体のパスで書く)。
        // 入れないフォルダ(繋がっていないボリューム・ネットワークの共有。BackupFolderPaths.shouldImport)は確かめない。
        // 確かめ(`fileExists`)は FileIO の上で、ほかのパスだけのフォルダの設定と同じ `importable` で(2026-12-07、同定の外の点検表 ――
        // 以前はここだけメインで呼んでいた)。照らすのは正規化した形、残すのは JSON に書いてあるパス(`applyAutoFolder` がそれで引く)。
        let writtenFolderPaths = Set(libraries.flatMap { $0.collections.compactMap(\.autoFolderPath) }.filter { !$0.isEmpty })
        let importableFolders = await BackupFolderPaths.importable(Array(writtenFolderPaths))
        let folderPaths = writtenFolderPaths.filter { importableFolders.contains(MountTable.normalized($0)) }
        // 書いてあるパスのまま写す(ファイルに触らない。綴りが実体と違えば、記録の判定の「綴り違い」が付け替える ――
        // CollectionStore.AutoFolder.recorded。2026-12-07 に自前のリンクの解き方をやめた)。
        let autoFolders: [String: CollectionStore.AutoFolder] = Dictionary(uniqueKeysWithValues: folderPaths.map {
            ($0, CollectionStore.AutoFolder.recorded(path: $0))
        })
        // 待ちはここまで。この後(3)はメインで書くだけなので、ここで付け替えを当てる。
        resolved = await pendingItemsFollowingRelocations(resolved, relocations: relocations, records: records)

        // (3) ここからメイン。
        if policy == .overwrite {
            collectionStore.deleteAll()
        }
        // 上書きの後始末に使う(下の「空のライブラリを片付ける」参照)。
        var touchedLibraryIDs: Set<UUID> = []

        for (libraryIndex, exportedLibrary) in libraries.enumerated() {
            let name = exportedLibrary.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            // 同名のライブラリがあれば合流する。JSON側に同名のライブラリが2つあった場合も、
            // 2つ目は1つ目へ合流する(createLibraryが重複を作らないため)。
            let library: BookLibraryValue
            // その名前そのもののグループがあれば、そちらへ(利用者が「ライブラリ」と名付けたグループがあるなら、古い JSON の
            // 「ライブラリ」は既定のグループではなくそこへ入る)。無ければ、既定のグループは全言語の既定名と以前の既定名で
            // 合流させる ―― 英語環境で書き出した既定のグループが、日本語環境の既定のグループへ入るように
            // (BookLibrary.importMergeNames)。
            let exact = collectionStore.libraries.first {
                !$0.usesDefaultName && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == name
            }
            // 既定のグループかどうかが JSON に書いてあれば(2026-12-05 から。ExportedLibrary.usesDefaultName)、それで決める:
            // 既定のグループなら手元の既定のグループへ、そうでなければ名前そのもののグループにだけ合流する。書いていない
            // 古い JSON は、名前で決める。
            let merged: BookLibraryValue? = switch exportedLibrary.usesDefaultName {
            case true?: collectionStore.libraries.first(where: \.usesDefaultName) ?? exact
            case false?: exact
            case nil: exact ?? collectionStore.libraries.first(where: { $0.importMergeNames.contains(name) })
            }
            if let existing = merged {
                library = existing
            } else if let created = collectionStore.createLibrary(name: name) {
                library = created
                summary.collectionsImportedLibraries += 1
            } else if let occupant = collectionStore.libraries.first(where: { $0.occupiedNames.contains(name) }) {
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
                // 書く口は id で受ける(段 5e)。続けて読む欄は書く前の `library` の値(書いた後は読まない)。
                collectionStore.setCoverAppearance(
                    libraryID: library.id,
                    aspectRatio: importedAspect ?? library.coverAspectRatio,
                    anchor: importedAnchor ?? library.coverCropAnchor,
                    fit: importedFit ?? library.coverFit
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
                    // ユーザー要望: JSONのファイルパスは参考情報。まず同定の記録の番号を手がかりに、今の場所を求める
                    // (locatorMaterial 参照)。
                    guard let item = resolved[startIndex + offset] else {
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

                if let existing = collectionStore.collections(inLibraryID: library.id, sort: .nameAscending)
                    .first(where: {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == collectionName
                    }) {
                    // フォルダと同期している既存のコレクションへは足さない(ほかの入口と同じ ―― 同期しているコレクションの中身は
                    // フォルダで決まり、手で足さない。`CollectionStore.syncedAddRefusal`)。読み込んだ数には入れず、足さなかった数として
                    // 結果に出す(断ったら知らせる決まり。2026-12-07、PR #5 のレビュー)。
                    if existing.isSynced {
                        // 数えるのは、コレクションにまだ無い本だけ(既にある本は断ったのではない。同じ本かはパスで見る ―― 読み込みの
                        // 解決は今の場所のパスを返す。2026-12-07、PR #5 のレビュー)。
                        let present = Set(collectionStore.bookIDs(inCollectionID: existing.id).map { MountTable.normalized($0) })
                        summary.collectionsSkippedSyncedBooks += pending.filter {
                            !present.contains(MountTable.normalized($0.url.path))
                        }.count
                    } else if !pending.isEmpty {
                        summary.collectionsImportedBooks += collectionStore.add(pending, toCollectionID: existing.id).count
                    }
                    // 既にあるコレクションへ混ぜる場合は、**こちらの設定を上書きしない**
                    // (まだ設定されていないときだけ入れる)。JSONを追加で取り込んだだけで、
                    // 手元で決めた自動登録フォルダが差し替わるのは筋が通らない。
                    if existing.autoFolderPath == nil {
                        // 既にあるコレクションへは、同期の印は入れない(手元で集めた本が、読み込んだだけで外れる。
                        // 2026-12-05 のコードレビュー)。フォルダだけ入れる(足すだけ)。
                        applyAutoFolder(
                            exportedCollection, to: existing, collectionStore: collectionStore, autoFolders: autoFolders, allowsSync: false)
                    }
                } else if let created = collectionStore.createCollection(
                    // 同期するコレクションにも、見つかった本はそのまま入れる(フォルダの外の本は、同期の確認の一覧で尋ねる ――
                    // ここで絞ると、リンク越しのフォルダ・読み込まれなかったフォルダで本が落ちる。docs/08)。
                    name: collectionName, inLibraryID: library.id, items: pending,
                    allowsEmpty: restoresEmptySynced
                ) {
                    summary.collectionsImportedCollections += 1
                    summary.collectionsImportedBooks += collectionStore.itemCount(inCollectionID: created.id)
                    applyAutoFolder(
                        exportedCollection, to: created, collectionStore: collectionStore, autoFolders: autoFolders, allowsSync: true)
                }
            }

            // 常に先頭/末尾の指定は、そのライブラリのコレクションを作り終えてから名前で
            // 引き直して設定する(applyPinnedCollections参照)。
            applyPinnedCollections(exportedLibrary, to: library, collectionStore: collectionStore)
        }

        // 上書きのときだけ: 取り込み先にならなかった空のライブラリを片付ける。
        // deleteAll()の直後にCollectionStore.reload()が「ライブラリは必ず1つ以上」を保つため
        // 既定の「Library」を作り直しており、JSON側にその名前が無いと空のまま残ってしまう。
        if policy == .overwrite {
            for library in collectionStore.libraries
            where !touchedLibraryIDs.contains(library.id) && collectionStore.collectionCount(inLibraryID: library.id) == 0 {
                collectionStore.delete(libraryID: library.id)
            }
        }
    }

    /// JSONに書かれていた自動登録フォルダを設定する(ExportedCollection.autoFolderPath参照)。
    /// 登録してよいかは、ほかのパスだけのフォルダの設定と同じ `BackupFolderPaths.shouldImport` で決める(applyCollections の (2) で
    /// 決め、入れるものだけを実体のパスにして `autoFolders` に入れてある): 繋がっているローカルの
    /// ボリュームでフォルダが無いものだけを落とし、繋がっていないボリューム・ネットワークのボリュームの上は確かめずに登録する。
    /// 以前は `fileExists` をメインでコレクションごとに呼んでいて、応答しない共有では 1 つあたり 30 秒〜無期限止まった
    /// (2026-10-25 のハング・クラッシュの監査 #10)。
    private static func applyAutoFolder(
        _ exported: ExportedCollection, to collection: BookCollectionValue,
        collectionStore: CollectionStore, autoFolders: [String: CollectionStore.AutoFolder], allowsSync: Bool
    ) {
        // 入れるフォルダだけが、実体のパスにして `autoFolders` に入っている(applyCollections の (2))。
        guard let path = exported.autoFolderPath, let folder = autoFolders[path] else { return }
        collectionStore.setAutoFolder(folder, forCollectionID: collection.id)
        // 同期するかも、**新しく作ったコレクションに**フォルダを入れたときだけ一緒に入れる(BookCollection.autoFolderSyncs。
        // 書かれていなければ足すだけ)。繋がっているローカルのボリュームに無いフォルダは、上の shouldImport が落としている。
        if allowsSync, exported.autoFolderSyncs == true { collectionStore.setAutoFolderSyncs(true, forCollectionID: collection.id) }
    }

    /// JSONに書かれていた「常に先頭/末尾に表示するコレクション」を設定する
    /// (ExportedLibrary.pinnedFirstCollection参照。ユーザー要望 2026-09-10)。
    ///
    /// **名前で引き直す** ―― 取り込み側ではコレクションのidが作り直されるため。書かれていない、
    /// あるいはその名前のコレクションが取り込み先に無い(本が1冊も見つからず作られなかった等)
    /// ときは何もしない。「JSONにあるときだけ上書きする」というライブラリの設定の扱いに揃えて
    /// あり(カバーの見せ方と同じ)、手元の指定を黙って消すことはない。
    private static func applyPinnedCollections(
        _ exported: ExportedLibrary, to library: BookLibraryValue, collectionStore: CollectionStore
    ) {
        func resolve(_ name: String?) -> BookCollectionValue? {
            guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty
            else { return nil }
            return collectionStore.collections(inLibraryID: library.id).first {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
            }
        }
        if let first = resolve(exported.pinnedFirstCollection) {
            collectionStore.setPinnedCollection(collectionID: first.id, atStart: true, inLibraryID: library.id)
        }
        if let last = resolve(exported.pinnedLastCollection) {
            collectionStore.setPinnedCollection(collectionID: last.id, atStart: false, inLibraryID: library.id)
        }
    }

    // MARK: - ブックマークの取り込み

    private static func applyBookmarks(
        _ bookmarks: [ExportedBookmarkEntry], policy: ImportPolicy,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        // 本を読み込む待ち(W1)の間に本が動いたら、移った先でもう一度読み込んでから、移った先の本の ID へ書く(点検表 D10 の K4 ―― F7 のブックマークの部分。
        // 2026-12-08、段 3。利用者の決定: 読書位置と同じく移った先へ書く)。読み込み直すので、ページの鍵(フォルダの本は絶対パス)・並び・除外は移った先の
        // 本と保存データで揃い、付け替えの分岐は要らない。以前は古いパスへ書いた。
        for entry in bookmarks {
            guard !entry.bookmarks.isEmpty else { continue }
            // この本の読み込みの待ちの直前から数える(その前に届いた別の本の付け替えを当てない ―― 段 3 のレビュー R3-3)。
            let relocations = BookRelocationLog()
            // 待つ間に動いていたら、移った先で読み込み直す(読み込み直す間にまた動いたら、もう一度。動き続ける本は 3 回で諦めて読み込めなかった本に数える)。
            guard let book = await loadBookFollowingRelocations(
                bookID: entry.bookID, inodeNumber: entry.inodeNumber, volumeUUID: entry.volumeUUID,
                records: bookmarkStore.fileRecords,
                cachesPageList: cachesPageList, makesBookmark: false, registers: true, relocations: relocations
            ) else {
                summary.bookmarksSkippedBookIDs.append(entry.bookID)
                continue
            }
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbook.id(実際の現在のパス)を
            // 使う(JSONのbookIDはここまでの解決処理でのみ参考情報として使う)。
            let bookID = book.id
            // ユーザー要望: JSON側のinodeNumber/volumeDeviceNumberをそのまま信用せず、今実際に
            // 解決できたbook.sourceURLから改めて取得し直した識別子をDBに記録する(誤って削除した
            // ファイルをバックアップからコピーしてきた場合など、実体のinodeがJSONの記録時点と
            // 変わっているケースに対応するため。qooViewer改善要望.md「ファイルパスならば実在する
            // 場合、inodeをDB上のinodeはそのファイルパスから再取得してinodeで設定すること」参照)。
            // 読み込みと一緒に FileIO の上で(スコープを開いたまま)求めてある(`loadBook` の `sourceFacts`。2026-10-11 の規約監査)。
            let resolvedFileNodeIdentifier = book.sourceFacts?.fileNodeIdentifier
            let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
            let excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
            )
            let orderedKeys = EffectivePageOrder.pageKeys(
                for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
            )
            var keyToIndex: [String: Int] = [:]
            for (index, key) in orderedKeys.enumerated() { keyToIndex[key] = index }

            if policy == .overwrite {
                bookmarkStore.deleteAllBookmarks(forBookID: bookID)
            } else if let resolvedFileNodeIdentifier {
                // merge時、この本に既にある(識別子を持たない古い)ブックマークにも、ついでに
                // 補完しておく(exportBookmarksの同種の処理と同じ理由)。
                bookmarkStore.backfillFileNodeIdentifier(forBookID: bookID, identifier: resolvedFileNodeIdentifier)
            }
            // 経緯(ユーザー報告): JSONインポートが非常に遅い。Xcodeのコンソールを見る限りJSONを
            // 1行読むたびにSQLiteへの書き込みが起きているように見える、との指摘。実際、以前は
            // ここでbookmarkStore.addBookmark(bookID:pageIndex:name:)をこの本のブックマーク件数
            // ぶんループで個別に呼んでおり、そのたびに同期save()+reload()+通知が走っていた
            // (本1冊で数百件になることも珍しくない)。対象ページが見つかったブックマークを
            // いったんpendingEntriesに貯めておき、addBookmarks(bookID:entries:)へまとめて渡す
            // ことで、この本につき保存・再フェッチ・通知を1回にまとめる(重複防止の意味は
            // addBookmarkのループ呼び出しと変わらない)。
            var pendingEntries: [(pageIndex: Int, pageKey: String?, name: String)] = []
            for bookmarkEntry in entry.bookmarks {
                // フォルダの本の鍵は絶対パスなので、書き出した後に本が動いていれば鍵の頭も付け替える(2026-09-22 の監査。
                // 以前はそのまま引いて見つからず、ブックマークが数えられもせずに黙って落ちた。PageKeyRelocation)。
                let pageKey = PageKeyRelocation.relocated(bookmarkEntry.page, fromBookID: entry.bookID, toBookID: bookID)
                    ?? bookmarkEntry.page
                guard let pageIndex = keyToIndex[pageKey] else { continue }
                // JSONは元から鍵で持っているので、そのまま鍵として保存する
                // (番号だけの行にしない。Bookmark.pageKeyのコメント参照)。
                pendingEntries.append(
                    (pageIndex: pageIndex, pageKey: pageKey, name: bookmarkEntry.name)
                )
            }
            let addedCount = bookmarkStore.addBookmarks(
                bookID: bookID, entries: pendingEntries, fileNodeIdentifier: resolvedFileNodeIdentifier
            )
            if addedCount > 0 {
                summary.bookmarksImportedBooks += 1
                summary.bookmarksImportedEntries += addedCount
            }
        }
    }

    // MARK: - レイアウト設定の取り込み

    private static func applyLayouts(
        _ layouts: [ExportedBookLayoutEntry], policy: ImportPolicy,
        layoutStore: LayoutStore, bookmarkStore: BookmarkStore,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        // 本を読み込む待ち(W1)の間に本が動いたら、移った先でもう一度読み込んでから、移った先の本の ID へ書く(点検表 D10 の K4 ―― F7 のレイアウトの部分。
        // 2026-12-08、段 5g。ブックマークの読み込みと同じ形)。以前は待つ前に見つけたパスへ書き、付け替えの後に古いパスへレイアウトの行を作った。
        for entry in layouts {
            // この本の読み込みの待ちの直前から数える(ブックマークと同じ ―― 段 3 のレビュー R3-3)。
            let relocations = BookRelocationLog()
            guard let book = await loadBookFollowingRelocations(
                bookID: entry.bookID, inodeNumber: entry.inodeNumber, volumeUUID: entry.volumeUUID,
                records: layoutStore.fileRecords,
                cachesPageList: cachesPageList, makesBookmark: true, registers: true, relocations: relocations
            ) else {
                summary.layoutsSkippedBookIDs.append(entry.bookID)
                continue
            }
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbook.id(実際の現在のパス)を使う。
            let bookID = book.id
            let layout = entry.layout
            // 差し替え検知(2.5節)の指紋を正しく記録するため、必ず実ファイルを読み込んだ
            // MangaBook(book)を使う(ページを持たないスタブでは指紋が不正確になり、次に
            // この本を開いたときに誤って「差し替えられた」と判定されてしまう)。
            let existingSettings = layoutStore.bookLayoutSettings(forBookID: bookID)
            // 手元のブックマークのうち鍵を持たない古い行(1.36 以前)の番号は、取り込む前の並びの従来順で数えたもの。並びを
            // 書き換える前に、その従来順の鍵を控えておく(下の振り直し。鍵を持つ行しか無ければ作らない ―― 並べ直しが要るので)。
            let legacyKeysBeforeImport: [String] = bookmarkStore.bookmarks(forBookID: bookID).contains { $0.pageKey == nil }
                ? EffectivePageOrder.legacyOrderedPageKeys(
                    for: book, pageOrderOverride: existingSettings?.pageOrderOverride,
                    excludedKeys: Set(layoutStore.pageOverrides(forBookID: bookID)
                        .filter { $0.state == .excluded }.map(\.pageKey))
                )
                : []

            if policy == .overwrite {
                // 行ごとは消さない ―― JSONに無いコレクション表紙・カバー画像などが同居している
                // (LayoutStore.discardPageLayoutのコメント参照)。
                layoutStore.discardPageLayout(forBookID: bookID)
            }

            // マージ時、本全体の設定(読み方向・見開き強制・ページ順)は「まだ何も設定されて
            // いない場合にのみ」まとめて適用する(一部の項目だけ穴埋めするのではなく、
            // 「本全体設定」を1つの単位として扱う。既存の一部だけを上書きして中途半端な
            // 組み合わせになるのを避けるため)。
            let hasExistingBookLevelSettings = policy == .merge && existingSettings?.isBookLevelSettingEmpty == false
            let readingDirection = hasExistingBookLevelSettings
                ? nil : layout.readingDirection.flatMap(ReadingDirection.init(stableID:))
            let forcedDisplayMode = hasExistingBookLevelSettings
                ? nil : layout.forcedDisplayMode.flatMap(DisplayMode.init(stableID:))
            // フォルダの本の鍵は絶対パスなので、書き出した後に本が動いていれば鍵の頭も付け替える(ブックマークと同じ。
            // 2026-09-22 の監査。PageKeyRelocation)。
            let relocatedKey = { (key: String) in
                PageKeyRelocation.relocated(key, fromBookID: entry.bookID, toBookID: bookID) ?? key
            }
            // 重なった鍵はここでは落とさない(本の側に同じ sortKey のページが 2 枚ある本では正しい並びの一部。数は読む側の
            // EffectivePageOrder がページ数までに抑える ―― 2026-10-25 の監査 A1-6)。
            let pageOrder = hasExistingBookLevelSettings
                ? nil : layout.pageOrder.flatMap { $0.isEmpty ? nil : $0.map(relocatedKey) }

            // 経緯(ユーザー報告): JSONインポートが非常に遅い。Xcodeのコンソールを見る限りJSONを
            // 1行読むたびにSQLiteへの書き込みが起きているように見える、との指摘。実際、以前は
            // 本全体設定を最大3回、ページ単位設定をpages.countぶんループしてそれぞれ
            // setReadingDirectionOverride等/setPageLayoutStateを個別に呼んでおり、そのたびに
            // 同期save()+reloadLayoutBookIDs()(全件フェッチ)+通知が走っていた(ページ単位設定は
            // 本によっては数百〜数千件になる)。ここでは反映すべき変更をpageChangesへ集計するに
            // とどめ、実際の書き込みはapplyImportedLayout(_:)へまとめて渡すことで、この本につき
            // 保存・再フェッチ・通知を1回にまとめる。
            var pageChanges: [String: PageLayoutState] = [:]
            if let pages = layout.pages {
                let existingKeys = policy == .merge
                    ? Set(layoutStore.pageOverrides(forBookID: bookID).map(\.pageKey))
                    : []
                for (exportedKey, pageState) in pages {
                    let pageKey = relocatedKey(exportedKey)
                    if policy == .merge, existingKeys.contains(pageKey) { continue }
                    guard let state = PageLayoutState(rawValue: pageState.state) else { continue }
                    pageChanges[pageKey] = state
                }
            }

            // ページごとの画像の向き(2026-11-23)。マージ時は、手元に記録のあるページを上書きしない(ページ単位の設定と同じ)。
            var rotationChanges: [String: Int] = [:]
            if let rotations = layout.rotations {
                let existingKeys = policy == .merge ? Set(layoutStore.pageRotations(forBookID: bookID).keys) : []
                for (exportedKey, rotation) in rotations {
                    let pageKey = relocatedKey(exportedKey)
                    if policy == .merge, existingKeys.contains(pageKey) { continue }
                    rotationChanges[pageKey] = PageRotation.normalized(rotation)
                }
            }

            layoutStore.applyImportedLayout(
                for: book,
                readingDirection: readingDirection,
                forcedDisplayMode: forcedDisplayMode,
                pageOrder: pageOrder,
                pageChanges: pageChanges,
                rotationChanges: rotationChanges
            )
            // 並び(並べ替え・除外)が変わったので、手元のブックマークの番号を今の並びへ振り直す(ビューアが開いていなくても ――
            // docs/07「ページの鍵」。2026-10-04 のレビューの R2-7: 以前は振り直さず、次に本を開くまで、ブックマーク一覧の番号・
            // 一括リネームの連番・「次のブックマーク」が古い並びのページを見た)。JSON のブックマークはこの後 `applyBookmarks` が
            // 取り込んだ後の並びで数えて足す。
            let importedSettings = layoutStore.bookLayoutSettings(forBookID: bookID)
            let currentOrderedKeys = EffectivePageOrder.pageKeys(
                for: book, pageOrderOverride: importedSettings?.pageOrderOverride,
                excludedKeys: Set(layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey))
            )
            bookmarkStore.renumberBookmarks(forBookID: bookID, currentOrderedKeys: currentOrderedKeys) {
                legacyKeysBeforeImport
            }
            summary.layoutsImportedBooks += 1
        }
    }
}

