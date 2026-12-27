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
            let (bookmarks, skipped) = await exportBookmarks(
                stores: stores,
                cachesPageList: cachesPageList
            )
            file.bookmarks = bookmarks
            result.skippedBookmarkBookIDs = skipped
        }
        if selection.contains(.layouts) {
            let (layouts, skipped) = await exportLayouts(stores: stores)
            file.layouts = layouts
            result.skippedLayoutsBookIDs = skipped
        }
        if selection.contains(.metadata) {
            file.metadata = exportMetadata(stores: stores)
        }
        if selection.contains(.metadataRules) {
            file.metadataRules = stores.metadataRules.exportableRulesBundle
        }
        if selection.contains(.collections) {
            file.libraries = await exportCollections(stores: stores)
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
            var hints: [(index: Int, hint: BookLocatorHints)] = []
            // 識別子は項目ごとの記録(窓口 C)から 1 回の問い合わせで。
            let anchors = stores.layouts.records.anchorsNow(for: states.map(\.bookID))
            for state in states {
                let identifier = anchors[state.bookID]?.fileNodeIdentifier
                if identifier == nil {
                    hints.append((entries.count, bookLocatorHints(
                        bookID: state.bookID, fileNodeIdentifier: nil, records: stores.layouts.records
                    )))
                }
                entries.append(ExportedBookReadingState(
                    bookID: state.bookID,
                    inodeNumber: identifier?.inodeNumber,
                    volumeDeviceNumber: identifier?.volumeDeviceNumber,
                    volumeUUID: identifier?.volumeUUID,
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
                ))
            }
            // 識別子の取れない本の場所探しと識別子の取得は、まとめて `FileSystem` の上で(`locateAll`)。
            let located = await locateAll(hints.map(\.hint), identifies: true)
            for (pending, found) in zip(hints, located) {
                guard let identifier = found?.identifier else { continue }
                entries[pending.index].fileNodeIdentifier = identifier
                stores.layouts.records.backfill(entries[pending.index].bookID, identifier: identifier, recording: .kept)  // 記録のある本を補うだけ
            }
            file.readingStates = entries.sorted { $0.bookID < $1.bookID }
        }
        if selection.contains(.smartLibrary) {
            file.smartLibrary = exportSmartLibrary(stores: stores)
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

    // MARK: - JSONの読み書き

    /// 符号化はここ(メイン。JSON の型の `Codable` はメインに分離されている)、書き込みは FileSystem の上で(保存先が応答しない共有でも
    /// メインを止めない。2026-10-05 の効率の監査 A4)。`FileItems.place` で置く(計画 fs-commonization の表 2 の 14 ――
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

        if let libraries = file.libraries, policy(.collections) != .ignore {
            await applyCollections(
                libraries, policy: policy(.collections),
                stores: stores,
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
            let added = stores.smartLibrary.importBackup(
                shelves: smart.shelves, folderPaths: smart.folderPaths,
                pins: decodePins(smart.pins), replacingExisting: policy(.smartLibrary) == .overwrite, importable: importable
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
