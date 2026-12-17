import Foundation
import SwiftData

@testable import qooViewer

/// 保存データ(ブックマーク・レイアウト設定・書誌メタデータ・コレクション)を持つ、
/// **テスト 1 つぶんのライブラリ**。
///
/// `ModelConfiguration(isStoredInMemoryOnly: true)` の `ModelContainer` をテストが自前で作り、
/// その容れ物の行の窓口(`Records`)の上にアプリと同じ 4 つのストアを載せる。**実物のアプリの
/// `QooViewerApp.modelContainer` には触れない** ―― テストは TEST_HOST =
/// 実物のアプリの中で走るので、あちらへ書くと利用者の保存データが増減してしまう。
///
/// スキーマはアプリのものをそのまま使う(`QooViewerApp.modelSchema`)。モデル型の一覧を
/// ここへ書き写すと、アプリにモデルを足したときにテストだけ古いスキーマで走り続けてしまう。
///
/// 1 つの `ModelContext`(窓口の実行者が持つ)を 4 つのストアで共有するのもアプリと同じ(CLAUDE.md /
/// docs/06。コンテキストを分けると片方の変更がもう片方に見えない)。モデルを直に組み・読むテストは `storeContext` を通す。
///
/// ■ このライブラリを作ると、走っているアプリ側に少しだけ触れる
/// - `BookmarkStore` は固定のキーで `MenuBarMenuGate.shared` へ
///   「メニューを閉じたら一覧を作り直す」処理を登録する(アプリ全体で 1 つという前提)。
///   同じキーなので、テストのストアの登録がアプリのストアの登録を**置き換える**。置き換えた
///   処理はテストのストアが消えた時点で何もしなくなるが、影響はテストホストのメニューの
///   更新だけで、保存されるものは何も無い。
/// - ブックマークの書き込みは `NotificationCenter.default` へ `.bookmarksDidChange` を投げる。
///   アプリ側のストアはこれを受けて**自分の**保存先を読み直すだけ(読み取りのみ)。
@MainActor
final class InMemoryLibrary {
    let container: ModelContainer
    /// 保存データの行の窓口(読書位置。アプリの `AppStores.records` にあたる、このライブラリの 1 つ)。読書位置の行はこれで読み書きする
    /// (`storeContext` で直に入れた行は、窓口が表を読んだ後なら窓口に見えない)。
    let records: Records
    let bookmarks: BookmarkStore
    let layouts: LayoutStore
    let metadata: BookMetadataStore
    /// コレクション(ライブラリ → コレクション → 本)。カバー画像の保管庫だけは
    /// SwiftData の外(ディスク上の JPEG)なので、**このライブラリ専用の一時フォルダ**を渡す
    /// ―― 既定のままだと利用者の `Application Support` へテスト用のカバーが残る。
    let collections: CollectionStore
    let collectionCovers: CollectionCoverStore
    private let collectionCoversDirectory: URL
    /// コレクション表紙の元画像(利用者が指定した画像の複製)の置き場所。
    private let coverSourcesDirectory: URL
    /// 焼いた札の絵(コレクションのタイル1枚ぶんのJPEG)。カバーと同じ理由で、
    /// **このライブラリ専用の一時フォルダ**を渡す ―― 既定のままだと利用者の `Caches` へ
    /// テスト用の札が残る。
    let collectionTileImages: CollectionTileImageStore
    private let collectionTileImagesDirectory: URL
    /// ファイル名からメタデータを作る規則(qooMeta)は SwiftData ではなくファイル(settings.json)に載っているため、
    /// このライブラリ専用の一時フォルダを渡す。既定の場所に書くと利用者の規則を書き換えてしまう。
    /// 以前の規則の引き継ぎ(`legacyDefaults`)も、このライブラリ専用の領域(suite)から読む。
    let metadataRules: MetadataRulesStore
    private let metadataRulesDirectory: URL
    private let metadataRulesSuite: TestDefaultsPool.Lease
    /// 本のタイトルを求める役(コレクションの並び順「タイトル」が使う)。
    let bookTitles: BookTitleResolver
    /// シークレットフォルダ(メモリの上だけ。アプリの一覧の写し `SecretFolderStore.appWideMatcher` には触らない)。
    let secretFolders = SecretFolderStore(defaults: nil)

    // MARK: - 本ごとのデータ以外(2026-09-23 に保存データへ足したカテゴリ)
    //
    // どれも `UserDefaults` に載っているので、**このライブラリ専用の領域(suite)**を渡す。
    // 既定(`.standard`)のままだと、テストが利用者のスマートコレクション・よく使う項目・
    // 自動リネームの規則・環境設定を書き換えてしまう(CLAUDE.md: テストは共有の状態に触らない)。
    let smartLibrary: SmartLibraryStore
    let favoriteLocations: FavoriteLocationStore
    let autoRename: AutoRenameStore
    let preferences: AppPreferences
    let keyBindings: KeyBindingStore
    /// 上の 5 つの保存先。
    let backupDefaults: SavedSettings
    private let backupSuite: TestDefaultsPool.Lease

    /// - Parameter faults: 行の窓口の読み・保存の失敗を起こす口(`RecordsFaultTests`)。既定は失敗しない。
    init(label: String = "library", faults: RecordFaults = .none) throws {
        let configuration = ModelConfiguration(
            schema: QooViewerApp.modelSchema, isStoredInMemoryOnly: true
        )
        container = try ModelContainer(for: QooViewerApp.modelSchema, configurations: [configuration])
        records = Records(container: container, faults: faults)
        bookmarks = BookmarkStore(records: records)
        // コレクション表紙の元画像も SwiftData の外(ディスク上の JPEG)なので、
        // **このライブラリ専用の一時フォルダ**を渡す ―― 既定のままだと利用者の
        // `Application Support` へテスト用の画像が残る(カバー画像の保管庫と同じ理由)。
        coverSourcesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).covers.\(UUID().uuidString)", isDirectory: true)
        layouts = LayoutStore(
            rows: records,
            coverSourceStore: CollectionCoverSourceStore(folder: DocumentFolder(testRoot: coverSourcesDirectory))
        )
        metadata = BookMetadataStore(rows: records)
        collectionCoversDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).\(UUID().uuidString)", isDirectory: true)
        collectionCovers = CollectionCoverStore(folder: DocumentFolder(testRoot: collectionCoversDirectory))
        collectionTileImagesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).tiles.\(UUID().uuidString)", isDirectory: true)
        collectionTileImages = CollectionTileImageStore(
            coverStore: collectionCovers, folder: DocumentFolder(testRoot: collectionTileImagesDirectory)
        )
        // フォーマットのルールは**コレクションより先に**作る ―― 並び順「タイトル」の鍵を
        // 作る BookTitleResolver が、メタデータのストアとルールの両方を要るため。
        let rulesSuite = TestDefaultsPool.checkout()
        metadataRulesSuite = rulesSuite
        metadataRulesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).rules.\(UUID().uuidString)", isDirectory: true)
        metadataRules = MetadataRulesStore(
            document: .testFile(metadataRulesDirectory.appendingPathComponent("settings.json")),
            legacyDefaults: rulesSuite.defaults
        )
        bookTitles = BookTitleResolver(metadataStore: metadata, rulesStore: metadataRules)
        collections = CollectionStore(
            rows: records, coverStore: collectionCovers, tileStore: collectionTileImages,
            titleResolver: bookTitles
        )
        let backup = TestDefaultsPool.checkout()
        backupSuite = backup
        backupDefaults = backup.defaults
        smartLibrary = SmartLibraryStore(defaults: backup.defaults)
        favoriteLocations = FavoriteLocationStore(defaults: backup.defaults)
        autoRename = AutoRenameStore(defaults: backup.defaults, records: ItemRecords(records: records))
        preferences = AppPreferences(defaults: backup.defaults)
        keyBindings = KeyBindingStore(defaults: backup.defaults)
    }

    /// `LibraryImportExportService` の 2026-09-23 に足したカテゴリの持ち主。
    var backupStores: LibraryImportExportService.BackupStores {
        LibraryImportExportService.BackupStores(
            records: records, smartLibrary: smartLibrary, favoriteLocations: favoriteLocations,
            autoRename: autoRename, preferences: preferences, keyBindings: keyBindings,
            defaults: backupDefaults, secretFolders: secretFolders
        )
    }

    /// このライブラリを閉じる。**テストの最後に必ず呼ぶこと**(`defer { library.close() }`)。
    ///
    /// ストアが張っている通知の購読を、コンテナが解放されるより**前に**外すためのもの。
    /// 外さないと、捨てられている最中のストアが他のテストの `.bookmarksDidChange` で
    /// 目を覚まし、解放されかけた保存先へフェッチしに行ってテストホストごと落ちる
    /// (2026-09-06 に実測。`BookmarkStore.releaseResources` のコメント参照)。
    /// deinit に任せられないのは、解放がメインスレッド以外で始まると通知の処理と重なるため。
    func close() {
        bookmarks.releaseResources()
        collections.releaseResources()
        metadataRulesSuite.release()
        backupSuite.release()
        try? FileManager.default.removeItem(at: metadataRulesDirectory)
        try? FileManager.default.removeItem(at: collectionCoversDirectory)
        try? FileManager.default.removeItem(at: collectionTileImagesDirectory)
        try? FileManager.default.removeItem(at: coverSourcesDirectory)
    }

    deinit {
        // `close()` を呼び忘れた場合の保険。`UserDefaults` の領域とカバー画像のフォルダは
        // ファイルとして残るので明示的に消す(メモリ内のコンテナはここで手放されて消える)。
        metadataRulesSuite.release()
        backupSuite.release()
        try? FileManager.default.removeItem(at: metadataRulesDirectory)
        try? FileManager.default.removeItem(at: collectionCoversDirectory)
        try? FileManager.default.removeItem(at: collectionTileImagesDirectory)
        try? FileManager.default.removeItem(at: coverSourcesDirectory)
    }

    /// 窓口と同じコンテキストを、窓口の実行者の上で使う(段 8。モデルを直に組む・数える・保存するテスト)。それまでに窓口へ送った
    /// 書き込みが済んでから走る。
    func storeContext<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try records.withStoreContextForTesting(body)
    }

    /// 窓口のコンテキストの保存(`ModelContext.didSave`)を数え始める。保存は実行者のキューで走る(段 8)ので、数えるのは
    /// `records.waitForWrites()` などで済むのを待ってから。
    func countSaves() -> StoreSaveCounter {
        StoreSaveCounter(context: storeContext { $0 })
    }

    /// 「このアプリが知っている本」を数え上げる母体(KnownBooks参照)。コレクション表紙の
    /// 読み込み(ShelfCoverImportViewModel)が本と名前で照合するために要る。
    var knownBookSources: KnownBooks.Sources {
        KnownBooks.Sources(
            metadataStore: metadata, bookmarkStore: bookmarks, layoutStore: layouts,
            collectionStore: collections, records: records
        )
    }

    // MARK: - 取り込み / 書き出し

    /// `LibraryImportExportService.apply` を、このライブラリの 5 つのストアへ通す。
    /// `cachesPageList: false` は固定 ―― 取り込みは本を読み直すので、既定のままだと
    /// 実物のアプリのページ一覧キャッシュ(`BookPageListCache`)へテスト用の本が残る。
    @discardableResult
    func apply(
        _ file: QooLibraryExportFile, policies: LibraryImportExportService.ImportPolicies
    ) async -> LibraryImportExportService.ImportSummary {
        await LibraryImportExportService.apply(
            file, policies: policies,
            bookmarkStore: bookmarks, layoutStore: layouts,
            metadataStore: metadata, metadataRulesStore: metadataRules,
            collectionStore: collections, backupStores: backupStores, cachesPageList: false
        )
    }

    /// `LibraryImportExportService.buildExportFile` を、このライブラリの 5 つのストアから。
    /// `cachesPageList: false` の理由は `apply` と同じ。
    ///
    /// 既定値(`= .everything`)は付けられない ―― **既定引数の式はメインアクターの外として
    /// 検査される**ので、メインアクターに分離された型の静的プロパティは書けない
    /// (`ExportHarness` に同じ落とし穴の記録がある)。
    func buildExportFile(
        _ selection: LibraryImportExportService.ExportSelection
    ) async -> (QooLibraryExportFile, LibraryImportExportService.ExportResult) {
        await LibraryImportExportService.buildExportFile(
            selection: selection,
            bookmarkStore: bookmarks, layoutStore: layouts,
            metadataStore: metadata, metadataRulesStore: metadataRules,
            collectionStore: collections, backupStores: backupStores, cachesPageList: false
        )
    }

    // MARK: - 中身を読む(期待値の組み立て用)

    /// この本のブックマークを (ページ番号, 鍵, 名前) の列で。ページ番号順。
    func bookmarkRows(forBookID bookID: String) -> [(pageIndex: Int, pageKey: String?, name: String)] {
        bookmarks.bookmarks(forBookID: bookID)
            .sorted { $0.pageIndex < $1.pageIndex }
            .map { (pageIndex: $0.pageIndex, pageKey: $0.pageKey, name: $0.name) }
    }

    /// この本のページ単位設定を 鍵 → 状態 の辞書で。
    func pageStates(forBookID bookID: String) -> [String: PageLayoutState] {
        Dictionary(
            layouts.pageOverrides(forBookID: bookID).map { ($0.pageKey, $0.state) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

extension LibraryImportExportService.ExportSelection {
    /// すべてのカテゴリを書き出す選択。
    static let everything = Self(
        includeBookmarks: true, includeLayouts: true,
        includeMetadata: true, includeMetadataRules: true, includeCollections: true,
        includeReadingStates: true, includeSmartLibrary: true, includeFileBrowser: true,
        includeSettings: true
    )
}

extension LibraryImportExportService.ImportPolicies {
    /// すべてのカテゴリを同じ方針で取り込む(規則は overwrite / ignore の 2 択なので、
    /// merge を渡した場合はそのまま渡す ―― 規則の取り込みは方針の値を見ずに
    /// 丸ごと差し替えるため、ignore 以外は同じ意味になる)。
    static func all(_ policy: LibraryImportExportService.ImportPolicy) -> Self {
        Self(
            bookmarks: policy, layouts: policy, metadata: policy,
            metadataRules: policy, collections: policy, readingStates: policy,
            smartLibrary: policy, fileBrowser: policy, settings: policy
        )
    }
}

extension CollectionStore {
    /// テストが手元に持つ行の写しを、いまの行で読み直す(2026-12-15 の段 5)。窓口の行は値なので、ストアの操作の後に写しを
    /// 読んでも書き換えは見えない ―― 操作の結果を確かめるときは必ずこれを通す(消えていれば nil)。
    func current(_ row: LibraryRow) -> LibraryRow? { library(withID: row.id) }
    func current(_ row: CollectionRow) -> CollectionRow? { collection(withID: row.id) }
    func current(_ row: CollectionItemRow) -> CollectionItemRow? { item(withID: row.id) }
}

/// 1 つのコンテキストの保存の回数(`InMemoryLibrary.countSaves`)。知らせは実行者のキューで届くので、鍵で守って数える。
final class StoreSaveCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var saves = 0
    private var token: NSObjectProtocol?

    init(context: ModelContext) {
        token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] _ in
            guard let self else { return }
            lock.withLock { self.saves += 1 }
        }
    }

    var count: Int { lock.withLock { saves } }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}

extension MetadataRulesStore {
    /// 設定ファイルを読み終えたストア(テストの口。アプリは規則を変える画面を読み終えてから出す ―― `isLoaded`)。
    static func loaded(document: DocumentRef, legacyDefaults: SavedSettings?) async -> MetadataRulesStore {
        let store = MetadataRulesStore(document: document, legacyDefaults: legacyDefaults)
        await store.waitUntilLoaded()
        return store
    }
}
