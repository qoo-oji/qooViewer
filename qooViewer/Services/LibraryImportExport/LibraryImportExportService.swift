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
    }

    /// 本ごとのデータ以外を読み書きするための持ち主(2026-09-23 に足した 4 カテゴリだけが使う)。
    ///
    /// **省略できる**(nil ならその 4 カテゴリは書き出さない・取り込まない)。「ブックマーク・
    /// レイアウトの編集」など、これらに用の無い画面の呼び出しをそのままにしておくため。
    @MainActor
    struct BackupStores {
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
        // 規則は設定ファイルを読み終えてから写す(読む前の既定の規則を書き出さない。MetadataRulesStore.isLoaded)。
        await metadataRulesStore.waitUntilLoaded()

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
            file.metadata = exportMetadata(metadataStore: metadataStore)
        }
        if selection.includeMetadataRules {
            file.metadataRules = metadataRulesStore.exportableRulesBundle
        }
        if selection.includeCollections {
            file.libraries = await exportCollections(collectionStore: collectionStore)
        }
        if let backupStores {
            if selection.includeReadingStates {
                file.readingStates = await exportReadingStates(
                    records: backupStores.records,
                    bookmarkStore: bookmarkStore, layoutStore: layoutStore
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

    // MARK: - JSONの読み書き

    /// 符号化はここ(メイン。JSON の型の `Codable` はメインに分離されている)、書き込みは FileSystem の上で(保存先が応答しない共有でも
    /// メインを止めない。2026-10-05 の効率の監査 A4)。窓口の一時の場所で書き上げてから置く(計画 fs-commonization の表 2 の 14 ――
    /// 以前は選んだ場所へ直に書き、置いたことを知らせなかった)。
    /// - Parameter fileItems: 置く窓口(アプリは `.shared`。テストは自前のもの)。
    static func write(_ file: QooLibraryExportFile, to url: URL, placingWith fileItems: FileItems) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(file)
        try await fileItems.place(data, at: url)
    }

    /// 読み込みは FileSystem の上で、復号はここ(メイン)で(`write` と同じ分け方。2026-10-11 の規約監査 ―― 以前はパネルの完了ハンドラ
    /// から同期で読み、選んだファイルが応答しない共有の上だとメインが止まった)。
    static func read(from url: URL) async throws -> QooLibraryExportFile {
        let data = try await FileSystem.run { access in try access.read(url) }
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
        var didImportMetadataRules = false
        /// 規則を読めずに取り込まなかったときの理由(なければ空)。
        var metadataRuleErrors: [String] = []
        var collectionsImportedLibraries = 0
        var collectionsImportedCollections = 0
        var collectionsImportedBooks = 0
        /// 実体が見つからず、コレクションへ入れられなかった本のbookID(=JSON上のパス)。
        var collectionsSkippedBookIDs: [String] = []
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
        bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore,
        metadataStore: BookMetadataStore,
        metadataRulesStore: MetadataRulesStore,
        collectionStore: CollectionStore,
        backupStores: BackupStores? = nil,
        cachesPageList: Bool = true
    ) async -> ImportSummary {
        var summary = ImportSummary()
        // 規則は設定ファイルを読み終えてから置き換える(読み終えた中身で上書きされない。MetadataRulesStore.isLoaded)。
        await metadataRulesStore.waitUntilLoaded()
        // StackNest の本(参照ファイル)には保存データを残さない(MangaBook.leavesNoRecord)。取り込むファイルにあっても、どのカテゴリでも
        // 読み込まない(本を読み込むカテゴリは StackNest へ問い合わせることにもなる)。飛ばした冊数は結果に出す(見つからなかった本とは
        // 分けて数える)。
        let (file, stackNestBookIDs) = Self.removingStackNestBooks(from: file)
        summary.stackNestSkippedBooks = stackNestBookIDs.count
        // シークレットフォルダは足すだけ(上書きでも外さない。QooLibraryExportFile.secretFolders のコメント)。ほかのカテゴリより先に
        // 足す(2026-12-16、要求 Q38): ファイルのシークレットフォルダの中の本の保存データは、下のカテゴリが書く前に飛ばす。
        if let backupStores, let secretFolders = file.secretFolders, policies.settings != .ignore,
           let store = backupStores.secretFolders {
            summary.importedSecretFolderCount = store.importBackup(paths: secretFolders, replacingExisting: false)
        }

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
                    states, policy: policies.readingStates, records: backupStores.records, layoutStore: layoutStore,
                    summary: &summary
                )
            }
            if let smart = file.smartLibrary, policies.smartLibrary != .ignore {
                // フォルダの有無はメインの外で(BackupFolderPaths。表 2 の 5)。
                let importable = await BackupFolderPaths.importable(smart.folderPaths.map(PlaceKey.trimmingTrailingSlashes))
                let added = backupStores.smartLibrary.importBackup(
                    shelves: smart.shelves, folderPaths: smart.folderPaths,
                    pins: decodePins(smart.pins), replacingExisting: policies.smartLibrary == .overwrite, importable: importable
                )
                summary.smartLibraryImportedShelves += added.shelves
                summary.smartLibraryImportedFolders += added.folders
            }
            if let browser = file.fileBrowser, policies.fileBrowser != .ignore {
                let replacing = policies.fileBrowser == .overwrite
                let rules = browser.autoRenameRules.map(\.rule)
                // フォルダの有無はメインの外で(BackupFolderPaths。表 2 の 5)。
                let importable = await BackupFolderPaths.importable(
                    browser.favoriteLocationPaths.map(FavoriteLocationStore.importPath(for:))
                        + rules.flatMap { $0.targets.map(\.path) }
                )
                summary.fileBrowserImportedLocations += backupStores.favoriteLocations.importBackup(
                    paths: browser.favoriteLocationPaths, replacingExisting: replacing, importable: importable
                )
                summary.fileBrowserImportedAutoRenameRules += backupStores.autoRename.importBackup(
                    rules: rules, replacingExisting: replacing, importable: importable
                )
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
                // ブックマークの並べ方は `SavedSettings.app` に直に持つ(テストの保存先では読まない ―― 実物の
                // 設定に触らない)。
                if backupStores.defaults.isApp {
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
    static func yieldPeriodically(_ index: Int) async -> Bool {
        guard index > 0, index.isMultiple(of: 200) else { return false }
        try? await Task.sleep(for: .milliseconds(1))
        return true
    }
}
