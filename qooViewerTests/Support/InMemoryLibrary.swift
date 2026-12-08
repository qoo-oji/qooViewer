import Foundation
import SwiftData

@testable import qooViewer

/// 保存データ(ブックマーク・レイアウト設定・書誌メタデータ・コレクション)を持つ、
/// **テスト 1 つぶんのライブラリ**。
///
/// `ModelConfiguration(isStoredInMemoryOnly: true)` の `ModelContainer` をテストが自前で作り、
/// その `mainContext` の上にアプリと同じ 4 つのストアを載せる。**実物のアプリの
/// `QooViewerApp.modelContainer.mainContext` には触れない** ―― テストは TEST_HOST =
/// 実物のアプリの中で走るので、あちらへ書くと利用者の保存データが増減してしまう。
///
/// スキーマはアプリのものをそのまま使う(`QooViewerApp.modelSchema`)。モデル型の一覧を
/// ここへ書き写すと、アプリにモデルを足したときにテストだけ古いスキーマで走り続けてしまう。
///
/// 1 つの `ModelContext` を 4 つのストアで共有するのもアプリと同じ(CLAUDE.md /
/// docs/06。コンテキストを分けると片方の変更がもう片方に見えない)。
///
/// ■ このライブラリを作ると、走っているアプリ側に少しだけ触れる
/// - `BookmarkStore` は固定のキーで `MenuBarMenuGate.shared` へ
///   「メニューを閉じたら一覧を作り直す」処理を登録する(アプリ全体で 1 つという前提)。
///   同じキーなので、テストのストアの登録がアプリのストアの登録を**置き換える**。置き換えた
///   処理はテストのストアが消えた時点で何もしなくなるが、影響はテストホストのメニューの
///   更新だけで、保存されるものは何も無い。
/// - ブックマークの書き込みは `NotificationCenter.default` へ `.bookmarksDidChange` を投げる。開いているビューア(テストのものもアプリのものも)は
///   本の ID が合えば読み直す(自分の窓口の写しを引くだけ)。ストアはこの知らせを購読しない(2026-12-08、段 3 ―― 書くのはストアだけになった)。
@MainActor
final class InMemoryLibrary {
    let container: ModelContainer
    let context: ModelContext
    let bookmarks: BookmarkStore
    let layouts: LayoutStore
    let metadata: BookMetadataStore
    /// 読書位置の窓口(2026-12-08、保存データの読み書きの共通化の段 2)。
    let readingStates: ReadingStateStore
    /// コレクション(ライブラリ → コレクション → 本)。カバー画像の保管庫だけは
    /// SwiftData の外(ディスク上の JPEG)なので、**このライブラリ専用の一時フォルダ**を渡す
    /// ―― 既定のままだと利用者の `Application Support` へテスト用のカバーが残る。
    let collections: CollectionStore
    /// 本ごとの保存データの窓口(5 つの窓口から組む。ページ一覧のキャッシュは持たない ―― 共有のキャッシュに触らない。2026-12-08、段 4)。
    let savedData: BookSavedData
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
    /// ファイル・フォルダの同定の記録(2026-12-06。ほかのストアと同じコンテナ)。
    let fileRecords: FileRecordStore
    /// このライブラリの上に作ったメタデータ生成(`close()` で止める ―― `adoptMetadataGenerator`)。
    private var metadataGenerators: [MetadataGenerator] = []

    /// メタデータ生成を `close()` で止める対象に加える(`makeMetadataGenerator` が呼ぶ。テストが直に作った生成も渡す)。
    func adoptMetadataGenerator(_ generator: MetadataGenerator) {
        metadataGenerators.append(generator)
    }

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
    let backupDefaults: UserDefaults
    private let backupSuite: TestDefaultsPool.Lease
    /// 失敗する保存先の作り物の置き場所(`allowsSave: false` のときだけ。手放すと消える)。
    private let failingStoreDirectory: TemporaryDirectory?

    /// - Parameter allowsSave: false なら、保存(`ModelContext.save()`)がいつも失敗する保存先にする(失敗する保存先の作り物 ――
    ///   保存の失敗を窓口が記録するかを確かめる。計画 docs/plans/db-access-plan-2026-12-07.md の段 1・仕様 §9 の V3)。
    init(label: String = "library", allowsSave: Bool = true) throws {
        let configuration: ModelConfiguration
        if allowsSave {
            configuration = ModelConfiguration(schema: QooViewerApp.modelSchema, isStoredInMemoryOnly: true)
            failingStoreDirectory = nil
        } else {
            // メモリの上のストアは allowsSave: false では開けない(読み取り専用で /dev/null を開こうとして失敗する ―― 2026-12-07 に実測)。
            // 一時フォルダにストアを作ってから、読み取り専用で開き直す。
            let directory = try TemporaryDirectory("failing-store-\(label)")
            let url = directory.file("default.store")
            do {
                _ = try ModelContainer(
                    for: QooViewerApp.modelSchema,
                    configurations: [ModelConfiguration(schema: QooViewerApp.modelSchema, url: url)])
            }
            configuration = ModelConfiguration(schema: QooViewerApp.modelSchema, url: url, allowsSave: false)
            failingStoreDirectory = directory
        }
        container = try ModelContainer(for: QooViewerApp.modelSchema, configurations: [configuration])
        context = container.mainContext
        fileRecords = FileRecordStore(modelContext: context)
        bookmarks = BookmarkStore(modelContext: context)
        // コレクション表紙の元画像も SwiftData の外(ディスク上の JPEG)なので、
        // **このライブラリ専用の一時フォルダ**を渡す ―― 既定のままだと利用者の
        // `Application Support` へテスト用の画像が残る(カバー画像の保管庫と同じ理由)。
        coverSourcesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).covers.\(UUID().uuidString)", isDirectory: true)
        layouts = LayoutStore(
            modelContext: context,
            coverSourceStore: CollectionCoverSourceStore(directory: coverSourcesDirectory)
        )
        metadata = BookMetadataStore(modelContext: context)
        readingStates = ReadingStateStore(modelContext: context)
        bookmarks.fileRecords = fileRecords
        layouts.fileRecords = fileRecords
        metadata.fileRecords = fileRecords
        collectionCoversDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).\(UUID().uuidString)", isDirectory: true)
        collectionCovers = CollectionCoverStore(directory: collectionCoversDirectory)
        collectionTileImagesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).tiles.\(UUID().uuidString)", isDirectory: true)
        collectionTileImages = CollectionTileImageStore(
            coverStore: collectionCovers, directory: collectionTileImagesDirectory
        )
        // フォーマットのルールは**コレクションより先に**作る ―― 並び順「タイトル」の鍵を
        // 作る BookTitleResolver が、メタデータのストアとルールの両方を要るため。
        let rulesSuite = TestDefaultsPool.checkout()
        metadataRulesSuite = rulesSuite
        metadataRulesDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).rules.\(UUID().uuidString)", isDirectory: true)
        metadataRules = MetadataRulesStore(
            url: metadataRulesDirectory.appendingPathComponent("settings.json"),
            legacyDefaults: rulesSuite.defaults
        )
        bookTitles = BookTitleResolver(metadataStore: metadata, rulesStore: metadataRules)
        collections = CollectionStore(
            modelContext: context, fileRecords: fileRecords, coverStore: collectionCovers, tileStore: collectionTileImages,
            titleResolver: bookTitles
        )
        savedData = BookSavedData(
            bookmarkStore: bookmarks, layoutStore: layouts, metadataStore: metadata,
            collectionStore: collections, readingStates: readingStates, pageListCache: nil
        )
        let backup = TestDefaultsPool.checkout()
        backupSuite = backup
        backupDefaults = backup.defaults
        smartLibrary = SmartLibraryStore(defaults: backup.defaults)
        favoriteLocations = FavoriteLocationStore(defaults: backup.defaults)
        autoRename = AutoRenameStore(defaults: backup.defaults)
        preferences = AppPreferences(defaults: backup.defaults)
        keyBindings = KeyBindingStore(defaults: backup.defaults)
    }

    /// `LibraryImportExportService` の 2026-09-23 に足したカテゴリの持ち主。
    var backupStores: LibraryImportExportService.BackupStores {
        LibraryImportExportService.BackupStores(
            readingStates: readingStates, smartLibrary: smartLibrary, favoriteLocations: favoriteLocations,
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
        // このライブラリの上に作ったメタデータ生成を止める(走りかけの回は、次の待ちから戻ったところで書かずに終わる ――
        // MetadataGenerator.lifeGeneration。2026-12-08、手放した DB へ書いてテストのホストが落ちた)。
        for generator in metadataGenerators { generator.stop() }
        metadataGenerators = []
        bookmarks.releaseResources()
        readingStates.releaseResources()
        collections.releaseResources()
        fileRecords.releaseResources()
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
