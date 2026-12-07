import Combine
import SwiftData
import SwiftUI

/// QooViewerAppが起動時に1度だけ生成して持ち続ける、アプリ全体で共有するストア一式。
///
/// ■ なぜ「入れ物」にまとめるのか(メニュー描画崩れの根本対策)
/// 以前はQooViewerAppがこれらを1つずつ@StateObjectとして持っていた。@StateObjectは
/// objectWillChangeを購読するため、**どれか1つの@Publishedが発火するたびにApp全体のbody
/// (全Scene+.commands)が再評価され、AppKitのメニューが作り直されていた** ―― メニューが
/// その値をまったく読んでいなくても、である(実測: リソースモニタの毎秒の計測値の発火だけで、
/// 開いている「表示」メニューが毎秒作り直されていた。ProcessResourceSampler参照)。
/// メニューバーのメニューを開いている最中の作り直しは、macOS 26のメニュー実装では
/// 描画崩れ/NSRangeExceptionクラッシュの条件になる(MenuBarMenuGateの型コメント参照)。
///
/// この型は**何もpublishしない**。ObservableObjectに適合しているのは、@StateObjectとして
/// 保持してもらうことで生成を1回に固定するためだけで、@Publishedプロパティを持たず、
/// objectWillChangeを流す口も無い。そのため個々のストアの発火がAppのbodyへ直接届くことは
/// なくなり、メニューの再構築はMenuBarMenuRefresher(下記)がMenuBarMenuGate経由で流す
/// 1本に束ねられる。
///
/// **新しい共有ストアを追加するときは、@StateObjectをQooViewerAppへ足すのではなく、
/// 必ずここへ足し、allObjectWillChangePublishersにも並べること。** Appへ@StateObjectとして
/// 足すと、そのストアの発火がこの仕組みを素通りして、開いている最中のメニューを作り直して
/// しまう(publishersへの並べ忘れは逆に「メニューの表示が古いまま残る」という目に見える
/// 形で現れるので、壊れ方としては安全側)。
///
/// 各ウインドウ内のビューはこれまでどおり.environmentObjectで個々のストアを購読するため、
/// パネルや一覧の再描画のされ方・タイミングは何も変わらない。
@MainActor
final class AppStores: ObservableObject {
    let preferences: AppPreferences
    let keyBindingStore: KeyBindingStore
    let recentFiles: RecentFilesStore
    let folderAccess: FolderAccessStore
    /// サイドパネルのリソースモニタの計測役。CPU・メモリ・ディスクI/Oはプロセスの値なので
    /// アプリで1つ(ProcessResourceSamplerのコメント参照)。
    let resourceSampler: ProcessResourceSampler
    /// ファイル名からメタデータを作る規則(qooMeta)の設定。2026-09-21 に `MetadataFormatStore`(3 種の正規表現の規則)
    /// から置き換えた。`@Observable` なので `allObjectWillChangePublishers` には入らない(メニューは規則を読まない)。
    let metadataRulesStore: MetadataRulesStore
    /// シークレットフォルダ(2026-10-03。その中の本は保存データに何も残さない。SecretFolderStore の型コメント)。
    /// メニューバーは読まないので allObjectWillChangePublishers には足さない。
    let secretFolderStore: SecretFolderStore
    /// 複数ウインドウ/タブに対応するための調整役。詳細はLaunchCoordinator.swiftのコメント参照。
    let launchCoordinator: LaunchCoordinator
    /// ブックマーク(すべての本を横断)。RecentFilesStore等と違いSwiftDataで永続化するため、
    /// modelContainerから作ったModelContextを渡して生成する(以下の2つも同じ)。
    let bookmarkStore: BookmarkStore
    /// ページレイアウト設定(すべての本を横断)。
    let layoutStore: LayoutStore
    /// 書誌メタデータ(著者・タイトル・シリーズ・巻数。すべての本を横断)。
    let metadataStore: BookMetadataStore
    /// 読書位置の窓口(2026-12-08、保存データの読み書きの共通化の段 2。以前は窓口が無く、7 か所が `ModelContext` から直に読み書きしていた)。
    /// 何も publish しないので `allObjectWillChangePublishers` には足さない。
    let readingStateStore: ReadingStateStore
    /// 本のタイトルを求める役(登録済みならDBの値、未登録ならファイル名からの推測値)。
    /// コレクションの並び順「タイトル」とカバー下のキャプションが**同じ1つ**を見る必要が
    /// あるため、ここで作って配る(BookTitleResolverの型コメント参照)。
    ///
    /// **allObjectWillChangePublishersには足さない** ―― 何もpublishしない(読まれたその場で
    /// 自分のキャッシュの古さを確かめるだけの)入れ物である。
    let bookTitleResolver: BookTitleResolver
    /// コレクションのカバー画像(ディスク上のJPEG)。CollectionStore/CollectionCoverExtractorの
    /// 両方が同じ1つを見る必要があるため、ここで作って配る。
    let collectionCoverStore: CollectionCoverStore
    /// 焼いた札の絵(コレクションのタイル1枚を1枚のJPEGとして持っておくキャッシュ)。
    /// CollectionStoreが捨てる側、札(CollectionTile)が読む側なので、ここで作って配る。
    let collectionTileImageStore: CollectionTileImageStore
    /// ライブラリ・コレクション・その中の本(改善要望5)。
    ///
    /// **allObjectWillChangePublishersには意図的に足していない。** 表紙の抽出や存在確認のたびに
    /// publishするので、つなぐと名前が変わっていなくてもメニュー全体が作り直される(当時のお気に入りの
    /// publishがメニュー全体を作り直していた轍を踏まない。型コメント参照)。2026-09-15から
    /// 「ホーム」メニューに名前が出るが、それは下のhomeMenuDirectoryが値の写しで受け持つ。
    let collectionStore: CollectionStore
    /// メニューバーの「ホーム」メニューが読む、ライブラリとコレクションの名前の写し(2026-09-15)。
    /// collectionStoreの代わりに**こちらを**allObjectWillChangePublishersへ並べる ―― 名前・並び・所属が
    /// 変わったときだけpublishする(HomeMenuDirectoryStoreの型コメント)。
    let homeMenuDirectory: HomeMenuDirectoryStore
    /// 見つからないフォルダの設定の値の写し(段 5。MissingFolderSettings の型コメント)。
    let missingFolderSettings: MissingFolderSettings
    /// カバー抽出の待ち行列。ウインドウをまたいで1本にするためここが持つ(同上の理由で
    /// allObjectWillChangePublishersには足さない)。
    let collectionCoverExtractor: CollectionCoverExtractor
    /// 自動登録フォルダの走査役(ユーザー要望 2026-09-09)。カバー抽出と同じく、ウインドウを
    /// またいで1つ ―― 同じフォルダを何枚もの画面が同時に走査する意味が無い(同上の理由で
    /// allObjectWillChangePublishersには足さない)。
    let collectionAutoFolderScanner: CollectionAutoFolderScanner
    /// ファイルブラウザの「よく使う項目」(改善要望7 段階3)。メニューバーに現れないので
    /// allObjectWillChangePublishersには足さない(CollectionStoreと同じ理由)。
    let favoriteLocations: FavoriteLocationStore
    /// スマートライブラリで保存するもの(スマートシェルフ・対象フォルダ。2026-09-21)。メニューバーは読まないので
    /// allObjectWillChangePublishers には足さない。
    let smartLibraryStore: SmartLibraryStore
    /// スマートライブラリに並べる本を集める役(画面が出ている間だけ働く)。同じく allObjectWillChangePublishers には足さない。
    let smartLibraryCatalog: SmartLibraryCatalog
    /// メタデータ生成の母体のうち、機能が記録する本の一覧(コレクション・スマートライブラリの対象フォルダ。MetadataCorpusStore)。
    let metadataCorpusStore: MetadataCorpusStore
    /// ファイル名からメタデータを作って DB へ書く、ただ 1 つの役(MetadataGenerator。2026-09-22)。何も publish しない
    /// (知らせは `updates`)ので allObjectWillChangePublishers には足さない。
    let metadataGenerator: MetadataGenerator
    /// ファイルブラウザのアイコン表示の絵(改善要望7 段階 7a)。メモリの絵と作る仕事の待ち行列をウインドウをまたいで
    /// 1 つにする。メニューバーに現れないので allObjectWillChangePublishers には足さない。
    let fileBrowserThumbnails: FileBrowserThumbnailProvider
    /// ファイルブラウザのツリーの「ネットワーク」: LAN で見つかっている SMB のサーバと、その共有への接続(2026-10-25)。
    /// 探すのはツリーが画面にある間だけ。メニューバーに現れないので allObjectWillChangePublishers には足さない。
    let networkServers: NetworkServerDirectory
    /// ホームのメモリキャッシュの、リソースモニタへの届け出(init)。アプリが終わるまで持つ。
    private let homeCacheMemoryRegistration = MemoryUsageRegistration()
    /// よく使う項目の中の動画の絵を裏で先に作る役(段階 7b)。ウインドウに配らない(誰も直接は読まない)。
    let fileBrowserVideoThumbnailWarmer: FileBrowserVideoThumbnailWarmer
    /// ファイルブラウザの自動リネーム(2026-09-15)。規則・実行ログ・実行役。メニューバーに現れないので
    /// allObjectWillChangePublishers には足さない。
    let autoRenameStore: AutoRenameStore
    let autoRenameLog: AutoRenameActivityLog
    let autoRenameService: AutoRenameService
    /// アプリ自身が移した本の保存データの付け替え役(BookRecordRelocator)。
    let bookRecordRelocator: BookRecordRelocator
    /// ファイル・フォルダの同定の記録(FileRecordStore。2026-12-06、docs/plans/file-identity-plan-2026-12-06.md)。段 1 では表を保つ
    /// だけで、どの機能もまだ読まない。メニューバーは読まないので allObjectWillChangePublishers には足さない。
    let fileRecords: FileRecordStore
    /// アプリの外で移った物のうち、付け替えを試したのに記録がまだ古いパスに残っているもの(古いパス。reportFoundRelocations)。
    private var outsideMoveAttempted: Set<String> = []
    /// テキストの欄を編集しているか(編集メニューの「取り消す」「やり直す」の淡色。TextEditingMenuState の型コメント)。
    let textEditingMenuState = TextEditingMenuState()
    /// 自動アップデート(Sparkle。2026-10-10、AppUpdater の型コメント)。アプリのメニューの「アップデートを確認…」が
    /// `canCheckForUpdates` を読むので allObjectWillChangePublishers に並べる(publish するのは確認の始まりと終わりだけ)。
    let appUpdater: AppUpdater
    /// アプリ自身がファイルを動かした知らせの購読(`handleFileSystemChange`)。
    private var fileSystemChangeSubscription: AnyCancellable?
    /// フォルダの許可が裏の解決で開いた知らせの購読(`FolderAccessStore.accessGained`)。
    private var folderAccessGainedSubscription: AnyCancellable?
    /// 起動時の掃除が、フォルダの許可の裏の解決を待つ上限(init の中の掃除のコメント)。
    nonisolated static let launchFolderAccessWaitLimit: Duration = .seconds(10)
    /// 環境設定「ライブラリを有効にする」の購読(`applyLibraryFeature`)。
    private var libraryFeatureSubscription: AnyCancellable?
    /// 環境設定「ファイルブラウザを有効にする」の購読(`applyFileBrowserFeature`)。
    private var fileBrowserFeatureSubscription: AnyCancellable?
    private var smartLibraryFeatureSubscription: AnyCancellable?
    /// コレクションの本の一覧・対象フォルダの変化の購読(`metadataCorpusStore` へ記録する)。
    private var metadataCorpusSubscriptions: Set<AnyCancellable> = []
    /// 綴りの対応表を作り直す契機(よく使う項目の変化・ボリュームの着脱)の購読(`refreshPathSpellings`)。
    private var pathSpellingSubscriptions: Set<AnyCancellable> = []
    /// 綴りの対応表を作り直した回の番号(後から頼んだ回の結果だけを当てる)。
    private var pathSpellingGeneration = 0
    /// 起動時の掃除(行の無い表紙・元画像・札の絵)を済ませたか。ライブラリ機能がOFFで起動したら、最初にONになるまで先送りする。
    private var didSweepLibraryOrphans = false
    /// 作ったときの選択(AppStores.Dependencies)。起動の後で切り替わる仕事(機能の ON/OFF)も、これに従う。
    private let dependencies: Dependencies
    /// 保存データ(SwiftData)。5 つのストアとスマートライブラリが共有する 1 つ。
    let modelContext: ModelContext

    /// アプリ本体の入口(`Dependencies.live()`)。
    convenience init() {
        self.init(dependencies: .live())
    }

    /// 置き場所と配線を選んで作る。テストは自分の ModelContext・suite・一時フォルダ・知らせの箱を渡す(Dependencies の型コメント)。
    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        let defaults = dependencies.defaults
        // 予約された「すべてのデータを削除」の残り(終了前に落ちた場合)は、**どのストアよりも
        // 先に**片付ける(監査で指摘 2026-09-13)。以前はmodelContainerの初期化の中でだけ
        // 行っていたが、そこへ届くのは下の4つ(環境設定・キーの割り当て・履歴・フォルダの
        // アクセス権)がUserDefaultsを読み終えた後だった。消した直後にそれらのdidSetが古い値を
        // 書き戻すので、この経路の全削除では環境設定が生き残っていた。modelContainerの中の
        // 呼び出しはそのまま残す(予約はここで取り下げられているので、あちらは何もしない)。
        if dependencies.isAppWide { QooViewerApp.performPendingStoreResetIfNeeded() }
        // 生成の順序は、QooViewerAppが@StateObjectを個別に持っていた頃の
        // 「宣言時デフォルト値(宣言順)→ init()内のSwiftData系4つ」の順をそのまま保つ。
        preferences = AppPreferences(defaults: defaults)
        keyBindingStore = KeyBindingStore(defaults: defaults)
        recentFiles = RecentFilesStore(defaults: defaults)
        resourceSampler = ProcessResourceSampler()
        // Debug・テストの中・約束を満たさない Info.plist では Sparkle を起動しない(AppUpdater / UpdaterConfiguration)。
        appUpdater = AppUpdater(preferences: preferences)
        // 規則の置き場所(Dependencies.live() は、テストホストでは使い捨ての場所を渡す)。
        metadataRulesStore = dependencies.metadataRulesURL.map {
            MetadataRulesStore(url: $0, legacyDefaults: dependencies.metadataRulesLegacyDefaults, isAppWide: dependencies.isAppWide)
        } ?? MetadataRulesStore(isAppWide: dependencies.isAppWide)
        secretFolderStore = SecretFolderStore(defaults: dependencies.secretFolderDefaults, isAppWide: dependencies.isAppWide)
        if dependencies.isAppWide, dependencies.secretFolderDefaults != nil {
            secretFolderStore.migrateLegacyExcludedFolders(from: metadataRulesStore)
        }
        // 英単語の辞書(約 24 万語)を画面の外で読んでおく(メタデータの編集ウインドウを初めて開いたときに待たない)。
        MetadataRulesStore.warmUp()
        launchCoordinator = LaunchCoordinator()
        favoriteLocations = FavoriteLocationStore(defaults: defaults)
        let context = dependencies.modelContext
        modelContext = context
        fileRecords = FileRecordStore(modelContext: context)
        // 許可は同定の記録の印(段 10)。記録の表の後で作る(作るときに以前の一覧を記録へ写し、ローカルの許可をその場で開く)。
        folderAccess = FolderAccessStore(fileRecords: fileRecords, defaults: defaults)
        bookmarkStore = BookmarkStore(modelContext: context)
        layoutStore = LayoutStore(
            modelContext: context, coverSourceStore: CollectionCoverSourceStore(directory: dependencies.coverSourceDirectory)
        )
        metadataStore = BookMetadataStore(modelContext: context)
        readingStateStore = ReadingStateStore(modelContext: context)
        // 行に手がかりを書いたら同じ値で同定の記録を作る(FileRecordStore.adoptIfMissing。計画の段 3)。
        bookmarkStore.fileRecords = fileRecords
        // 履歴の開く手がかりと在る・無いは同定の記録から(段 7。RecentFilesStore の型コメント)。
        recentFiles.attach(fileRecords: fileRecords)
        // フォルダの設定を書く入口の確かめと登録(段 5。FileRecordStore.prepareFolderSettings)。
        secretFolderStore.fileRecords = fileRecords
        favoriteLocations.fileRecords = fileRecords
        layoutStore.fileRecords = fileRecords
        metadataStore.fileRecords = fileRecords
        bookTitleResolver = BookTitleResolver(
            metadataStore: metadataStore, rulesStore: metadataRulesStore
        )
        collectionCoverStore = CollectionCoverStore(directory: dependencies.collectionCoverDirectory)
        collectionTileImageStore = CollectionTileImageStore(
            coverStore: collectionCoverStore, directory: dependencies.collectionTileDirectory
        )
        // ライブラリ機能がOFFなら、ライブラリのためだけの仕事を**起動の時点から**始めない(applyLibraryFeature のコメント)。
        let isLibraryEnabled = preferences.libraryFeatureEnabled
        collectionStore = CollectionStore(
            modelContext: context, fileRecords: fileRecords, coverStore: collectionCoverStore,
            tileStore: collectionTileImageStore, titleResolver: bookTitleResolver,
            isLibraryFeatureEnabled: isLibraryEnabled
        )
        homeMenuDirectory = HomeMenuDirectoryStore(collectionStore: collectionStore, isLibraryFeatureEnabled: isLibraryEnabled)
        let bookDiskCaches = dependencies.bookDiskCaches
        collectionCoverExtractor = CollectionCoverExtractor(
            collectionStore: collectionStore, coverStore: collectionCoverStore,
            layoutStore: layoutStore, cachesPageList: bookDiskCaches != nil, diskCaches: bookDiskCaches ?? .shared,
            defaults: defaults,
            cachedPageList: { bookID in await bookDiskCaches?.pageLists.pageList(forBookID: bookID)?.pages },
            isLibraryFeatureEnabled: isLibraryEnabled
        )
        fileBrowserThumbnails = FileBrowserThumbnailProvider(
            diskCache: dependencies.fileBrowserThumbnailDiskCache,
            collectionStore: collectionStore, coverStore: collectionCoverStore, layoutStore: layoutStore
        )
        fileBrowserThumbnails.connect(preferences: preferences)
        networkServers = NetworkServerDirectory(transport: dependencies.networkVolumeConnector)
        fileBrowserThumbnails.setLibraryFeatureEnabled(isLibraryEnabled)
        // ホームのアプリで 1 つのメモリキャッシュを、リソースモニタの「メモリ」の内訳へ届け出る(MemoryUsageRegistry。
        // 2026-10-11 のリソースモニタの点検 ―― 以前はどこにも出ていなかった)。テストの中では届け出ない。
        let thumbnailsForMonitor = fileBrowserThumbnails
        let coverMemoryCache = collectionCoverStore.memoryCache
        let tileMemoryCache = collectionTileImageStore.memoryCache
        homeCacheMemoryRegistration.activate(in: MemoryUsageRegistry.forCurrentProcess, role: .homeCaches) {
            [thumbnailsForMonitor.memoryUsage(), coverMemoryCache.memoryUsage(.collectionCovers),
             tileMemoryCache.memoryUsage(.collectionTiles)]
        }
        fileBrowserVideoThumbnailWarmer = FileBrowserVideoThumbnailWarmer(
            dependencies: .live(diskCache: dependencies.fileBrowserThumbnailDiskCache)
        )
        // テストの中で走る実物のアプリでは動かさない(開発機の本物のよく使う項目を読み、本物のキャッシュに書くため)。
        if dependencies.startsBackgroundServices {
            fileBrowserVideoThumbnailWarmer.connect(favorites: favoriteLocations, preferences: preferences)
        }
        autoRenameStore = AutoRenameStore(defaults: defaults)
        autoRenameStore.fileRecords = fileRecords
        autoRenameLog = AutoRenameActivityLog(defaults: defaults)
        let folderAccessForAutoRename = folderAccess
        let launchCoordinatorForAutoRename = launchCoordinator
        autoRenameService = AutoRenameService(
            store: autoRenameStore, log: autoRenameLog, favorites: favoriteLocations, preferences: preferences,
            // 名前を変えたことをアプリ全体へ知らせるインスタンス(FileSystemChange の型コメント)。
            fileOps: dependencies.fileOperations,
            fileRecords: fileRecords,
            hasAccess: { [weak folderAccessForAutoRename] url in folderAccessForAutoRename?.isPathCovered(url) ?? false },
            inUsePaths: { [weak launchCoordinatorForAutoRename] in
                launchCoordinatorForAutoRename?.allOpenAppStates.compactMap { $0.currentBook?.sourceURL.path } ?? []
            },
            locale: { [weak preferences] in preferences?.effectiveLocale ?? AppLanguage.currentLocale }
        )
        // テストの中で走る実物のアプリでは動かさない(開発機の本物のよく使う項目の中の名前を変えてしまう)。
        // ファイルブラウザ機能がOFFなら始めない(applyFileBrowserFeature のコメント)。
        // (init の途中なので `startAutoRename()` は呼べない ―― 同じ中身を直に書く。)
        if dependencies.startsBackgroundServices, preferences.fileBrowserFeatureEnabled {
            autoRenameService.start(folderAccessChanges: folderAccess.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        }
        smartLibraryStore = SmartLibraryStore(defaults: defaults)
        smartLibraryStore.fileRecords = fileRecords
        missingFolderSettings = MissingFolderSettings(
            fileRecords: fileRecords,
            settings: { [weak collectionStore, weak smartLibraryStore, weak secretFolderStore, weak favoriteLocations,
                         weak autoRenameStore, weak preferences, weak fileRecords] in
                guard let preferences else { return [] }
                var entries: [MissingFolderSettings.Entry] = []
                if preferences.libraryFeatureEnabled, let collectionStore {
                    for target in collectionStore.autoFolderTargets() {
                        // 同期フォルダは同期の確認の一覧が「削除の候補」として扱う(ここでは並べない)。
                        guard let collection = collectionStore.collection(withID: target.id), !collection.isSynced else { continue }
                        entries.append(.init(kind: .autoAdd(collectionName: collection.name), path: target.folder.path))
                    }
                }
                if preferences.smartLibraryFeatureEnabled {
                    entries += smartLibraryStore?.folders.map { .init(kind: .smartLibrary, path: $0.path) } ?? []
                }
                entries += secretFolderStore?.folders.map { .init(kind: .secret, path: $0) } ?? []
                if preferences.fileBrowserFeatureEnabled {
                    entries += favoriteLocations?.items.map { .init(kind: .favorite, path: $0.path) } ?? []
                    // 自動リネームの対象(段 6)。同じフォルダを複数の規則が対象にしていれば、規則の名前を並べて 1 行にする。
                    var ruleNamesByPath: [String: [String]] = [:]
                    for rule in autoRenameStore?.rules ?? [] {
                        let name = rule.nameInSentence(locale: preferences.effectiveLocale)
                        for target in rule.targets where !(ruleNamesByPath[target.path]?.contains(name) ?? false) {
                            ruleNamesByPath[target.path, default: []].append(name)
                        }
                    }
                    entries += ruleNamesByPath.map { .init(kind: .autoRename(ruleNames: $0.value), path: $0.key) }
                }
                // フォルダのアクセス許可(段 10 の決定 3。機能のスイッチは無いので常に)。
                entries += fileRecords?.accessGrants.map { .init(kind: .folderAccess, path: $0.path) } ?? []
                return entries
            },
            changes: [
                secretFolderStore.$folders.map { _ in () }.eraseToAnyPublisher(),
                smartLibraryStore.$folders.map { _ in () }.eraseToAnyPublisher(),
                favoriteLocations.$items.map { _ in () }.eraseToAnyPublisher(),
                autoRenameStore.$rules.map { _ in () }.eraseToAnyPublisher(),
                collectionStore.$revision.map { _ in () }.eraseToAnyPublisher(),
                preferences.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                folderAccess.$grants.map { _ in () }.eraseToAnyPublisher(),
            ]
        )
        // テストの中では記録を保存しない(共有の状態に触らない。Dependencies.live())。
        metadataCorpusStore = MetadataCorpusStore(url: dependencies.metadataCorpusURL)
        // ライブラリが OFF の間に表紙の作り直しを覚えるのは、記録したコレクションの本だけ(CollectionCoverExtractor の同名のコメント)。
        let corpusForCovers = metadataCorpusStore
        collectionCoverExtractor.isRecordedCollectionBook = { [weak corpusForCovers] bookID in
            corpusForCovers?.recordsCollectionBook(bookID) ?? true
        }
        let recordsForProbe = fileRecords
        metadataGenerator = MetadataGenerator(
            metadataStore: metadataStore, rulesStore: metadataRulesStore, corpusStore: metadataCorpusStore,
            secretFolders: secretFolderStore,
            knownBooks: { [bookmarkStore, layoutStore, readingStateStore] in
                KnownBooks.collectWithoutFeatures(bookmarkStore: bookmarkStore, layoutStore: layoutStore, readingStates: readingStateStore)
            },
            probe: { [weak recordsForProbe] bookIDs in
                // 行の無い本は記録どおりの場所に在るか。同定の記録の使うときの判定で確かめる(2026-12-06、段 3d の 2。以前はここで
                // 4 つの表のブックマークを集めて、本ごとに期限を付けて自前で確かめていた ―― probeExistence)。応答しない共有の期限と、
                // 取り外したボリュームの本をブックマークで解かないのは、判定の側が持つ。確かめられなかった本は「無い」の側に入る
                // (以前と同じ。ボリュームを付け直せば、メタデータ生成が「無かった本」を忘れて確かめ直す)。
                guard let records = recordsForProbe else { return [] }
                let statuses = await records.judgeForUse(paths: bookIDs)
                return Set(bookIDs.filter { bookID in
                    switch statuses[bookID] {
                    case .present?, .respelled?: return true
                    default: return false
                    }
                })
            })
        smartLibraryCatalog = SmartLibraryCatalog(
            metadataStore: metadataStore, store: smartLibraryStore, rulesStore: metadataRulesStore, readingStates: readingStateStore,
            // 前回の一覧を保存して次の起動で先に出す。テストの中では保存しない(共有の状態に触らない。Dependencies.live())。
            cacheURL: dependencies.smartLibraryCatalogURL,
            corpusStore: metadataCorpusStore, generator: metadataGenerator
        )
        if dependencies.isAppWide, dependencies.smartLibraryCatalogURL != nil { SmartLibraryCatalog.removeLegacyCache() }
        smartLibraryCatalog.setFeatureEnabled(preferences.smartLibraryFeatureEnabled)
        collectionAutoFolderScanner = CollectionAutoFolderScanner(
            collectionStore: collectionStore, coverExtractor: collectionCoverExtractor,
            folderAccess: folderAccess, preferences: preferences
        )
        collectionAutoFolderScanner.setLibraryFeatureEnabled(isLibraryEnabled)
        // フォルダの許可は起動時・ボリュームの知らせで裏で解決する(2026-09-27、表示の切り替えの監査の 11。
        // FolderAccessStore.reloadInBackground)。解決が済む前に走った自動登録フォルダの走査は、そのフォルダを「許可なし」として
        // 見送っているので、開けたら走査し直す(ライブラリ機能が OFF なら scheduleScan の側で何もしない)。
        // スマートライブラリも、許可が開く前に集めた(読めずに空の)結果を捨てて集め直す(SmartLibraryCatalog.handleFolderAccessGained)。
        let scannerForAccess = collectionAutoFolderScanner
        let catalogForAccess = smartLibraryCatalog
        folderAccessGainedSubscription = folderAccess.accessGained.sink { [weak scannerForAccess, weak catalogForAccess] in
            scannerForAccess?.scheduleScan()
            catalogForAccess?.handleFolderAccessGained()
        }

        bookRecordRelocator = BookRecordRelocator(
            bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            metadataStore: metadataStore, collectionStore: collectionStore, readingStates: readingStateStore,
            coverExtractor: collectionCoverExtractor
        )
        // テストの中で走る実物のアプリでは繋がない(テストの操作で、開発機の本物の保存データとよく使う項目を書き換えない。
        // Dependencies.live() が箱を nil にする)。テストが組み立てるときは、そのテストの箱を渡して配線を確かめる。
        if let changeCenter = dependencies.changeCenter {
            // 同定の記録の判定が、アプリの外で名前を変えた・移した物を見つけたら、アプリの中の移動と同じ知らせへ流す(仕様 §5。
            // 2026-12-06、計画の段 2。以前はコレクションの実在確認が `onBooksFoundAtNewPaths` で付け替え役へ直に渡していた)。
            fileRecords.onFoundRelocations = { [weak self, weak changeCenter] change in
                guard let self, let changeCenter else { return }
                self.reportFoundRelocations(change, to: changeCenter)
            }
            // 利用者の「場所を指定…」(仕様 §6)。同じ入口へ流すが、「起動の間に 1 回」の絞り込みは通さない(利用者の操作)。
            // ビューアで開いている本は付け替えない(そのビューアが古いパスへ書き続ける ―― reportFoundRelocations と同じ)。
            fileRecords.onUserRelocations = { [weak changeCenter] change in
                guard let changeCenter else { return false }
                let allowed = BookRecordRelocator.excludingOpenBooks(change.relocations, openBookIDs: ViewerViewModel.openBookIDs)
                guard allowed.count == change.relocations.count else { return false }
                changeCenter.report(.foundOutsideTheApp(allowed))
                return true
            }
            fileSystemChangeSubscription = changeCenter.changes.sink { [weak self] change in
                MainActor.assumeIsolated { self?.handleFileSystemChange(change) }
            }
        }
        // 「場所を指定…」の「ほかの見つからない本」から、本でない記録を外す(FileRecordStore.notFoundPaths。2026-12-07、PR #5 のレビュー)。
        fileRecords.nonBookPaths = { [weak self] in self?.nonBookRecordPaths() ?? [] }
        // 解析した本はすべて DB に登録する(利用者の指示 2026-09-22。BookMetadataRecord の型コメント)。以前の下書き
        // (drafts.json)を DB へ移し、規則が変わったらロックしていない行を読み直す。テストの中では動かさない(本物の
        // drafts.json を読んで消すため。テストは自分のストアで確かめる)。
        // 綴りの対応表(PathSpellings。2026-12-06、§16-A1)。アプリに 1 つの表なので、アプリに 1 つのストアのときだけ作る(テストは自分の
        // 表を渡す ―― 共有の状態に触らない)。起動時・よく使う項目が変わったとき・ボリュームの着脱のとき。
        if dependencies.isAppWide {
            favoriteLocations.$items
                .map { $0.map(\.path) }
                .removeDuplicates()
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshPathSpellings() } }
                .store(in: &pathSpellingSubscriptions)
            let workspace = NSWorkspace.shared.notificationCenter
            Publishers.Merge(workspace.publisher(for: NSWorkspace.didMountNotification),
                             workspace.publisher(for: NSWorkspace.didUnmountNotification))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshPathSpellings() } }
                .store(in: &pathSpellingSubscriptions)
        }
        if dependencies.runsLaunchSweeps {
            collectionStore.renameGroupsClashingWithDefaultName()
            dependencies.metadataDraftStore?.migrate(into: metadataStore, rules: metadataRulesStore.rules)
            pruneParsedOnlyMetadata()
            // アプリの外で名前を変えた・移した物は、同定の記録の判定が起動・アプリへ切り替えたとき・ボリュームの着脱のたびに全部の記録に
            // ついて探し、アプリの中の移動と同じ知らせへ流す(FileRecordStore.startAutomaticJudgement。2026-12-06、段 3d。以前は起動時に
            // 1 回だけ ExternalMoveSweeper が行ごとのブックマークを解いて探していた)。判定はパスとブックマークだけで答える
            // (フォルダの許可は要らない ―― review §4-8)ので、許可の解決を待たない。
            fileRecords.startAutomaticJudgement()
            // 本ではないフォルダ(棚を 1 冊として開いていた頃の記録)の保存データを消す(NonBookFolderSweeper。2026-09-22、利用者の指示)。
            Task { [weak self] in
                guard let self else { return }
                // フォルダの許可の解決(裏で走る。FolderAccessStore.reloadInBackground)が済んでから始める。済む前は許可したフォルダの
                // 配下の本が「許可の外」に見え、在るかを確かめきれないまま見送られる(2026-09-27、表示の切り替えの監査の 11)。
                // 応答しない共有の許可があると解決が戻らないので、待つのは期限まで(過ぎたら今の許可で進む ―― 見送った本は消さない側に
                // 倒れるだけ。BookExistenceProbe)。材料は同定の記録(段 9a。以前の版の行の手がかりは、ストアを開く前に StoreHintMigration
                // が写してある)。
                let folderAccess = self.folderAccess
                _ = try? await FileIO.withDeadline(Self.launchFolderAccessWaitLimit) { @MainActor in
                    await folderAccess.waitForPendingResolutions()
                }
                await NonBookFolderSweeper.sweep(
                    collectionStore: self.collectionStore,
                    bookmarkStore: self.bookmarkStore, layoutStore: self.layoutStore, metadataStore: self.metadataStore,
                    readingStates: self.readingStateStore)
            }
            // 記録の無いフォルダの設定を登録する(段 5。FileRecordStore.registerFolderSettings ―― 外での移動・「見つからない」の
            // 判定は共通の部品が受け持つ。以前は FolderSettingBookmarks が設定ごとの控えで追っていた)。
            // その後で、アプリの控え(履歴・書き出し先)が持っていた以前のブックマークを記録へ写して消す(段 7。どちらも、無い記録だけを
            // 足す)。保存データの行の手がかりは、ストアを開く前に StoreHintMigration が写してある(段 9b。以前はここで起動後の写し取り
            // seedFileRecordsIfNeeded が、記録の表が空のときだけ走っていた)。
            Task { @MainActor [weak self] in
                await self?.registerFolderSettingsIfNeeded()
                self?.adoptLegacyAppBookmarks()
                // どこからも指されなくなった記録を消す(仕様 §1。登録と引き取りの後 ―― 消してから登録し直さないように)。
                self?.pruneUnreferencedFileRecords()
            }
        }
        // メタデータ生成の母体の記録(コレクションの本・対象フォルダ)を保ち、メタデータ生成を動かす。規則の変更・付け替えた
        // ロックしていない行の読み直しは、メタデータ生成が自分で受ける(以前はここで `reparseUnlockedRows` を呼んでいた)。
        if dependencies.startsMetadataGeneration { startMetadataGeneration() }
        // 起動時の掃除(CollectionCoverExtractorのinitの移行の**後**であること。sweepLibraryOrphansIfNeeded のコメント)。
        if isLibraryEnabled { sweepLibraryOrphansIfNeeded() }
        // `@Published`の投影はwillSetで飛ぶので、届いた値のほうを使う。起動時の値は上で渡し済み。
        fileBrowserFeatureSubscription = preferences.$fileBrowserFeatureEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                MainActor.assumeIsolated { self?.applyFileBrowserFeature(isEnabled) }
            }
        // 「スマートライブラリを有効にする」(2026-09-22)。OFF で止まるものと止まらないものは SmartLibraryCatalog の型コメント
        // 「OFF にしたとき」。画面・「ホーム」メニューの項目・メタデータの編集ウインドウの対象フォルダは、それぞれが設定を読む。
        smartLibraryFeatureSubscription = preferences.$smartLibraryFeatureEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.smartLibraryCatalog.setFeatureEnabled(isEnabled)
                    // `$` の購読は値が書き換わる前に届くので、切り替わった側の値は引数で渡す(AppStores の他の購読と同じ)。
                    self.releaseThumbnailMemoryIfUnused(fileBrowserEnabled: self.preferences.fileBrowserFeatureEnabled,
                                                        smartLibraryEnabled: isEnabled)
                }
            }
        libraryFeatureSubscription = preferences.$libraryFeatureEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                MainActor.assumeIsolated { self?.applyLibraryFeature(isEnabled) }
            }
    }

    /// 環境設定「ライブラリを有効にする」(AppPreferences.libraryFeatureEnabled。2026-09-21、ユーザー要望)を、アプリで 1 つの仕事へ伝える。
    ///
    /// ■ OFFの間に止まるもの(ライブラリのためだけの仕事)
    /// - 登録した本の実体の存在確認(`CollectionStore.scheduleExistenceRefresh` ―― 起動・アクティブ化・ボリュームの着脱・アプリ自身の
    ///   ファイル操作のたびに、全冊のブックマーク解決と stat)
    /// - 表紙の抽出と、その起動時の下ごしらえ(`CollectionCoverExtractor`)
    /// - 自動登録フォルダの走査と FSEvents の監視(`CollectionAutoFolderScanner`)
    /// - 起動時の掃除(行の無い表紙・元画像・札の絵。`sweepLibraryOrphansIfNeeded`)
    /// - 「ホーム」メニューの名前の写し(`HomeMenuDirectoryStore`)
    /// - ファイルブラウザのアイコンの表紙の照会(FileBrowserThumbnailProvider)、起動時の「見つからない本」の確認(ContentView)
    /// どれも登録した本の全件フェッチを伴う。OFFの間は、下の「止めないもの」のどれかが要るまで、その行はメモリに載らない。
    ///
    /// ■ 止めないもの(保存データを正しく保つための仕事)
    /// - アプリ自身が移した・名前を変えた本の付け替え(`BookRecordRelocator`)。別のボリュームへ移した本は、ここで付け替えないと
    ///   ONへ戻したときに「見つからない本」になる(同じボリュームの中ならブックマークが追うが、ボリュームをまたぐと追えない)
    /// - 本を開いたときの、Finder で移した・名前を変えた本への追従と識別子の補完(AppState.open の `reconcileBookIDIfMoved` /
    ///   `backfillFileNodeIdentifier`)。ブックマーク・レイアウト・メタデータと**4つ揃えて**付け替える ―― コレクションの行だけ
    ///   古いパスに残すと、その行から`bookID`で引く表紙の指定とメタデータが外れる(いったんは止めていた。2026-09-21 の監査の D2)
    /// - 保存データの書き出し・読み込み・削除(コレクションも対象のまま)
    /// - 「このアプリが知っている本」の一覧と、本の実体へ届くための最後の手がかり(`KnownBooks.collect`・
    ///   `CollectionStore.allRegisteredBookIDs` ―― 「メタデータの編集」「本の書き出し」「保存データの削除」「コレクション表紙の
    ///   読み込み」)。コレクションにしか無い本も編集・書き出しの対象(本へ届く手がかりは同定の記録が持つ)
    /// これらは登録した本の全件フェッチを伴う(1回引けばキャッシュに残る)。**止めるのは「ライブラリのためだけの仕事」で、
    /// 「`CollectionItem`に触るもの全部」ではない**(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の D1)。
    ///
    /// ■ データは消さない
    /// ONへ戻せば棚は元のまま。止めていた仕事はその場で動き出す(存在確認 → 表紙の待ち行列の組み直し → 自動登録フォルダの走査)。
    /// OFFの間に表紙の指定が変わった本は、ONへ戻ったときに作り直す(CollectionCoverExtractor.isLibraryFeatureEnabled のコメント)。
    private func applyLibraryFeature(_ isEnabled: Bool) {
        collectionStore.setLibraryFeatureEnabled(isEnabled)
        homeMenuDirectory.setLibraryFeatureEnabled(isEnabled)
        collectionCoverExtractor.setLibraryFeatureEnabled(isEnabled)
        collectionAutoFolderScanner.setLibraryFeatureEnabled(isEnabled)
        fileBrowserThumbnails.setLibraryFeatureEnabled(isEnabled)
        if !isEnabled {
            // 棚の札の絵とコレクションの表紙の復号済みの絵は、ライブラリの画面でしか使わない。OFF の間は抱えない(2026-09-25 の
            // 監査。以前はメモリ逼迫が来るまで最大 96MB + 64MB を持ち続けた)。ON に戻れば、ディスクから読み直すだけ。
            collectionTileImageStore.memoryCache.removeAll()
            collectionCoverStore.memoryCache.removeAll()
        }
        if isEnabled {
            sweepLibraryOrphansIfNeeded()
            // OFF の間に変わっていたかもしれない(保存データの読み込みなど)。メタデータ生成は ON/OFF に関わらず動き続け、
            // OFF の間は最後に記録したコレクションの本の一覧を使う(MetadataCorpusStore)。
            recordCollectionBooks()
        }
    }

    /// 環境設定「ファイルブラウザを有効にする」(AppPreferences.fileBrowserFeatureEnabled。2026-09-21、ユーザー要望)を、アプリで 1 つの仕事へ伝える。
    ///
    /// ■ OFFの間に止まるもの(ファイルブラウザのためだけの仕事)
    /// - **自動リネーム**(`AutoRenameService`): よく使う項目の下の監視(FSEvents)・走査・名前の変更。規則を作る・止める入り口
    ///   (右クリックの「自動リネーム」・「ホーム」メニューと環境設定「ファイルブラウザ」の「自動リネームの設定…」)は、OFFの間は
    ///   どれも消える・押せなくなり、開いていた設定ウインドウも自分で閉じる(AutoRenameSettingsWindow。「ウインドウ」メニューの
    ///   自動の項目は `.commandsRemoved()` で落としてある)ので、画面が無い間に裏で名前を変え続けない。止まっている間は
    ///   実行役の口(`refreshAvailability`・`handle`)も何もしない(`AutoRenameService.stop` のコメント。2026-09-21 の監査の F1・F2)。
    ///   規則とログは残り、ONへ戻すとその時点の中身を読み直して動き出す(`start` が全部を走査する)
    /// - よく使う項目の中の動画のサムネイルの先回り(`FileBrowserVideoThumbnailWarmer`。設定を自分で購読している)
    /// - ウインドウごとの一覧の読み込み・監視・サムネイル作り: ペインが画面に出ないので始まらない(`FileBrowserState.activate` は
    ///   ペインの onAppear、`FileBrowserThumbnailProvider` は頼まれたぶんだけ作る)。ここから伝えるものは無い
    ///
    /// ■ 止めないもの
    /// - 置き換えの退避の復旧(`ReplaceBackupRecovery`。起動時)―― 前回の操作が途中で落ちていたら、利用者のファイルを元へ戻す
    /// - アプリ自身がファイルを動かした知らせ(`FileSystemChangeCenter`)とよく使う項目の付け替え ―― サイドパネルのフォルダブラウザも使う
    /// - サムネイルのディスクキャッシュ・よく使う項目・規則などの保存したものは消さない
    private func applyFileBrowserFeature(_ isEnabled: Bool) {
        releaseThumbnailMemoryIfUnused(fileBrowserEnabled: isEnabled, smartLibraryEnabled: preferences.smartLibraryFeatureEnabled)
        guard dependencies.startsBackgroundServices else { return }
        if isEnabled { startAutoRename() } else { autoRenameService.stop() }
    }

    /// ファイルブラウザとスマートライブラリの両方が OFF になったら、アイコン・表紙の絵のメモリ(FileBrowserThumbnailProvider、
    /// 最大 96MB)を手放す(2026-09-25 の監査)。どちらかが ON に戻れば、ディスクキャッシュから引き直すだけ。
    /// 引数は切り替わった後の値(`$` の購読は値が書き換わる前に届く)。
    private func releaseThumbnailMemoryIfUnused(fileBrowserEnabled: Bool, smartLibraryEnabled: Bool) {
        guard !fileBrowserEnabled, !smartLibraryEnabled else { return }
        fileBrowserThumbnails.releaseMemory()
    }

    private func startAutoRename() {
        autoRenameService.start(folderAccessChanges: folderAccess.objectWillChange.map { _ in () }.eraseToAnyPublisher())
    }

    /// 起動時の掃除(1回だけ。`didSweepLibraryOrphans`のコメント)。
    private func sweepLibraryOrphansIfNeeded() {
        guard !didSweepLibraryOrphans else { return }
        didSweepLibraryOrphans = true
        // 行の無いカバー画像(前回の起動が落ちた・ストアを作り直した等)を起動時に1度だけ掃除する。
        collectionStore.sweepOrphanedCovers()
        // コレクション表紙の元画像も同じく(CollectionCoverExtractorのinitが分離の移行で
        // 複製を作るので、**その後で**掃除すること)。
        layoutStore.sweepOrphanedShelfCoverImages()
        // 焼いた札の絵も同じく(こちらは容量の刈り込みも兼ねる)。
        collectionStore.sweepOrphanedTileImages()
    }

    /// フォルダの設定のパス(自動登録・同期フォルダ・スマートライブラリの対象・シークレットフォルダ・よく使う項目・自動リネームの対象)。
    /// 機能の ON/OFF に関わらず全部(OFF の間に動いても付いていけるように ―― 記録を保つのは止めない仕事)。
    private func folderSettingPaths() -> Set<String> {
        var paths = Set(secretFolderStore.folders.map(MountTable.normalized))
        paths.formUnion(smartLibraryStore.folders.map(\.path))
        paths.formUnion(collectionStore.autoFolderTargets().map { MountTable.normalized($0.folder.path) })
        paths.formUnion(favoriteLocations.items.map { MountTable.normalized($0.path) })
        paths.formUnion(autoRenameStore.rules.flatMap(\.targets).map { MountTable.normalized($0.path) })
        // 書き出しの固定の保存先(段 7。書き込みの許可は記録のブックマークが持つ)。
        paths.formUnion(LastUsedFolderMemory.fixedExportFolderPaths(defaults: dependencies.defaults))
        return paths
    }

    /// 本でない同定の記録のパス(フォルダの設定・書き出しの最後のフォルダ・書き出し用のカバー画像 ―― `pruneUnreferencedFileRecords` が
    /// 本の保存データとは別に数える物)。「場所を指定…」で 1 回引くだけ(どれも設定・控えの数の写し。カバー画像の行は LayoutStore が覚える)。
    private func nonBookRecordPaths() -> Set<String> {
        var paths = folderSettingPaths()
        paths.formUnion(LastUsedFolderMemory.all(defaults: dependencies.defaults).compactMap { $0.lastFolderPath() }.map(MountTable.normalized))
        paths.formUnion(layoutStore.externalCoverPaths().map(MountTable.normalized))
        paths.formUnion(fileRecords.accessGrants.map(\.path))
        return paths
    }

    /// 綴りの対応表を作り直す(`PathSpellings.make` を FileIO の上で。共有には触らない)。作り終えたら、シークレットフォルダの照合役を
    /// 新しい表で作り直す。後から頼んだ回の結果だけを当てる。
    func refreshPathSpellings() {
        let roots = favoriteLocations.items.map(\.path)
        pathSpellingGeneration += 1
        let generation = pathSpellingGeneration
        Task { @MainActor [weak self] in
            let spellings = await FileIO.perform { PathSpellings.make(roots: roots) }
            guard let self, generation == self.pathSpellingGeneration else { return }
            PathSpellings.setAppWide(spellings)
            self.secretFolderStore.refreshSpellings()
        }
    }

    /// どこからも指されていない同定の記録を消す(起動時に 1 回。仕様 §1 ―― `FileRecordStore.pruneUnreferenced`)。記録を引く所を
    /// すべて集める: 保存データの本(`KnownBooks`。コレクションの本はライブラリ機能が OFF でも)・フォルダの設定(書き出しの固定の保存先を
    /// 含む)・履歴・前回の本・フォルダを選ぶパネルの控え・外部のカバー画像・いまビューアで開いている本。**記録を引く所を新しく足したら、
    /// ここにも足す**(足し忘れると、その記録のブックマーク ―― 許可 ―― が次の起動で消える)。メインで値を集めるだけ(KnownBooks は
    /// 起動時の `pruneParsedOnlyMetadata` と同じ量)。
    func pruneUnreferencedFileRecords() {
        fileRecords.pruneUnreferenced(keeping: referencedFileRecordPaths())
    }

    /// 記録の掃除で残すパス(どこかの機能が持っているパス)。2026-12-07 に `pruneUnreferencedFileRecords` から取り出した(中身は同じ)。
    /// 段 0 のテストが今の一覧として写す(docs/plans/db-access-plan-2026-12-07.md の段 6 で、保存の登録表から作る一覧と比べる)。
    func referencedFileRecordPaths() -> Set<String> {
        var keep = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, readingStates: readingStateStore))
        keep.formUnion(folderSettingPaths())
        keep.formUnion(recentFiles.entries.map(\.path))
        if case .path(let path)? = LastActiveBookStore.recorded(defaults: dependencies.defaults) { keep.insert(path) }
        keep.formUnion(LastUsedFolderMemory.all(defaults: dependencies.defaults).compactMap { $0.lastFolderPath() })
        keep.formUnion(layoutStore.externalCoverPaths())
        keep.formUnion(ViewerViewModel.openBookIDs)
        return keep
    }

    /// アプリの控えが段 7 より前に持っていたブックマークを同定の記録へ写して消す(起動時に 1 回。写し取りと設定の登録の後)。
    /// 書き出し先の固定のフォルダは、設定の登録(`registerFolderSettingsIfNeeded`)が以前のブックマークごと登録済み。
    func adoptLegacyAppBookmarks() {
        recentFiles.adoptLegacyBookmarks()
        LastUsedFolderMemory.removeLegacyBookmarks(defaults: dependencies.defaults)
    }

    /// 記録の無いフォルダの設定を登録する(起動時に 1 回。写し取りの後 ―― FileRecordStore.registerFolderSettings)。ブックマークは、
    /// 以前の版が設定ごとに作っていた控え(`LegacyFolderSettingBookmarks`)も使う(作った後に Finder で動かしたフォルダにも付いていける)。
    func registerFolderSettingsIfNeeded() async {
        let legacy = LegacyFolderSettingBookmarks.read(dependencies.defaults)
            .merging(LastUsedFolderMemory.legacyFixedExportFolderBookmarks(defaults: dependencies.defaults)) { current, _ in current }
        await fileRecords.registerFolderSettings(folderSettingPaths(), legacyBookmarks: legacy)
    }

    /// 判定が見つけた移動を、アプリの中の移動と同じ知らせへ流す(`fileRecords.onFoundRelocations`)。
    ///
    /// - ビューアで開いている本(その中・その上のフォルダも)は見送る(試したことにもしない。閉じた後の確かめで付け替える ――
    ///   `BookRecordRelocator.excludingOpenBooks`。開いている本の保存データは、そのビューアが古いパスへ書き続けるため)。
    /// - 同じ古いパスを試すのは、記録がそこに残っている間は 1 回(移った先に記録があって付け替わらなかった物を、確かめのたびに流し
    ///   直さない)。付け替えで記録が古いパスを離れたら忘れる(`handleFileSystemChange`) ―― 2026-12-06 のブランチのレビュー: 判定は
    ///   アプリへ切り替えるたびに回るので、起動の間ずっと覚えていると、Finder で A → B → A → B と名前を変えた 3 回目の A → B が流れなかった。
    private func reportFoundRelocations(_ change: FileSystemChange, to changeCenter: FileSystemChangeCenter) {
        let allowed = BookRecordRelocator.excludingOpenBooks(change.relocations, openBookIDs: ViewerViewModel.openBookIDs)
        let fresh = allowed.filter { outsideMoveAttempted.insert(MountTable.normalized($0.from.path)).inserted }
        guard !fresh.isEmpty else { return }
        changeCenter.report(.foundOutsideTheApp(fresh))
    }

    /// 起動時に、ほかに覚えている理由の無いファイル名の読みだけのメタデータの行を消す(`BookMetadataStore.pruneParsedOnlyRows`)。
    /// 覚えている理由 = メタデータ生成の母体(このアプリが知っている本と、機能が記録した本の一覧 ―― MetadataCorpusStore)。
    /// 記録がまだ無い対象フォルダ(一度も探していない)の中の行は残す(無いのではなく、まだ数えていないだけ)。
    /// ライブラリ機能が OFF の間もコレクションの本は数える(「このアプリが知っている本」の一覧は止めない仕事。
    /// `applyLibraryFeature` のコメント)。
    private func pruneParsedOnlyMetadata() {
        var known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore,
            readingStates: readingStateStore
        ), includingMetadata: false)
        known.formUnion(metadataCorpusStore.collectionBookIDs)
        known.formUnion(metadataCorpusStore.smartLibraryBookIDs)
        let recordedRoots = Set(metadataCorpusStore.record.smartLibrary.keys)
        let unrecorded = smartLibraryStore.folders.map(\.path).filter { !recordedRoots.contains($0) }
        metadataStore.pruneParsedOnlyRows(keeping: known, keepingFolders: unrecorded)
    }

    /// メタデータ生成を始める(起動時。テストの中では動かさない ―― テストは自分の MetadataGenerator を作る)。
    ///
    /// 機能が記録する本の一覧(`MetadataCorpusStore`)をここで保つ:
    /// - コレクションの本: ライブラリ機能が ON の間、コレクションが変わるたびに写す(OFF の間は `CollectionItem` を読まない。
    ///   最後に写した一覧がそのまま母体に残る)。
    /// - 対象フォルダ: 外した対象フォルダの本を記録から外す(機能の ON/OFF に関わらず。設定の変化なので)。
    ///   中の本はスマートライブラリが探したときに記録する(SmartLibraryCatalog.rebuild)。
    private func startMetadataGeneration() {
        if dependencies.isAppWide { MetadataGenerator.appWide = metadataGenerator }
        collectionStore.$revision
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    // `revision` は表紙を 1 枚抽出するたびにも進む。本の顔ぶれが変わっていなければ写し直さない(全冊の Set と
                    // シークレットフォルダの照合・並べ替え。2026-10-05 の効率の監査 C13)。
                    guard let self, self.collectionStore.itemMembershipRevision != self.lastRecordedCollectionRevision else { return }
                    self.recordCollectionBooks()
                }
            }
            .store(in: &metadataCorpusSubscriptions)
        smartLibraryStore.$folders
            .sink { [weak self] folders in
                MainActor.assumeIsolated { self?.metadataCorpusStore.keepSmartLibraryRoots(folders.map(\.path)) }
            }
            .store(in: &metadataCorpusSubscriptions)
        // シークレットフォルダの本は記録に残さない(corpus.json は本のパスを持つ。SecretFolderStore の型コメント)。
        // 一覧が変わったら、記録済みの中からも外し、外したフォルダのコレクションの本は記録し直す(スマートライブラリの本は
        // 次に集めたときに記録し直される)。
        // **判定は届いた新しい一覧で**(2026-10-04 の監査): `$folders` は値が替わる前に知らせるので、ストアの一覧を読むと古い一覧で
        // 判定し、足したフォルダのコレクションの本を外した直後に記録し直していた(corpus.json にパスが残る)。
        secretFolderStore.$folders
            .dropFirst()
            .sink { [weak self] folders in
                MainActor.assumeIsolated {
                    let secret = SecretFolderStore.Matcher(folders)
                    self?.metadataCorpusStore.removeBooks(where: { secret.contains(path: $0) })
                    self?.recordCollectionBooks(excluding: secret)
                }
            }
            .store(in: &metadataCorpusSubscriptions)
        let secretFolders = secretFolderStore.matcher
        metadataCorpusStore.removeBooks(where: { secretFolders.contains(path: $0) })
        recordCollectionBooks()
        // 画面を出すのを先に(起動直後の数秒は、母体を集めて索引を読むのに使わない)。
        metadataGenerator.start(initialDelay: .seconds(2))
    }

    /// コレクションの本の一覧を記録する(ライブラリ機能が ON の間だけ)。シークレットフォルダの本は除く。
    /// - Parameter secret: 除くフォルダ。nil ならストアのいまの一覧(一覧の変化の知らせの中では、届いた新しい一覧を渡す)。
    private func recordCollectionBooks(excluding secret: SecretFolderStore.Matcher? = nil) {
        guard preferences.libraryFeatureEnabled else { return }
        let secret = secret ?? secretFolderStore.matcher
        lastRecordedCollectionRevision = collectionStore.itemMembershipRevision
        metadataCorpusStore.recordCollectionBooks(
            collectionStore.allRegisteredBookIDs().filter { !secret.contains(path: $0) })
    }

    /// 最後にコレクションの本を写し取ったときの本の顔ぶれの番号(`CollectionStore.itemMembershipRevision`)。
    private var lastRecordedCollectionRevision: UInt64?

    /// アプリ自身がファイルを動かした(ファイルブラウザの操作・取り消し・やり直し・自動リネーム。`FileSystemChange` の型コメント)。
    /// ウインドウごとの一覧(ファイルブラウザ・サイドパネル)は自分で受ける。ここはアプリで 1 つのもの:
    /// よく使う項目と保存データを新しいパスへ付け替え、それが済んでから棚・履歴の「実体があるか」を確かめ直す
    /// (以前の契機は起動・アクティブ化・ボリュームの着脱だけで、アプリの中で本を移しても消しても表示が変わらなかった)。
    private func handleFileSystemChange(_ change: FileSystemChange) {
        // 同定の記録が先(仕様 §5。段 2 以降、ほかの受け手は記録から引く)。
        fileRecords.relocate(change)
        // 記録が古いパスを離れた外での移動は、試した印を外す(同じパスへ戻って、また動いたときに流せるように ―― reportFoundRelocations)。
        if !outsideMoveAttempted.isEmpty {
            outsideMoveAttempted = outsideMoveAttempted.filter { fileRecords.record(forPath: $0) != nil }
        }
        metadataCorpusStore.relocate(using: change)
        favoriteLocations.relocate(using: change)
        smartLibraryStore.relocate(using: change)
        secretFolderStore.relocate(using: change)
        autoRenameStore.relocateExcludedPaths(using: change)
        recentFiles.relocate(using: change)
        LastUsedFolderMemory.relocateAll(using: change, defaults: dependencies.defaults)
        LastActiveBookStore.relocate(using: change, defaults: dependencies.defaults)
        folderAccess.handleFileSystemChange(change)
        autoRenameStore.relocateTargets(using: change)
        // 書き出し用の外部のカバー画像(行は画像のパスで同定の記録を引く。世代 9)。
        layoutStore.relocateExternalCovers(using: change)
        // 監視するフォルダは走査のときに張り直すので、付け替えたら走査を頼む。
        if collectionStore.relocateAutoFolders(using: change) { collectionAutoFolderScanner.scheduleScan() }
        smartLibraryCatalog.handleFileSystemChange(change)
        let relocation = bookRecordRelocator.apply(change)
        lastFileSystemChangeHandling = Task { @MainActor [weak self] in
            await relocation.value
            guard let self else { return }
            // 確かめ直すのは、その一覧の本に関わる変更のときだけ(2026-09-25 の監査)。確かめ直しは全冊のブックマーク解決と stat
            // なので、以前はテキストファイル 1 つの名前を変えても・空のフォルダを 1 つ作っても、自動リネームが 1 件動いても、
            // 登録した全冊ぶん(共有の上の本ならネットワーク越しに)走っていた。本のパスは付け替えが済んだ後の値で比べる
            // (移した本は新しいパスで当たる)。関わらない変更で実体の有無が変わることは無い。
            // ライブラリ機能がOFFの間は`CollectionItem`を読まない(ストアの側でも何もしない。CollectionStore.isLibraryFeatureEnabled)。
            if self.preferences.libraryFeatureEnabled,
               change.touchesAny(of: self.collectionStore.normalizedRegisteredBookPaths()) {
                self.collectionStore.scheduleExistenceRefresh()
            }
            // この変更が触れた記録(それ自身か祖先が移った・消えた・できた)を判定し直してもらう(仕様 §3「アプリ自身のファイル操作の
            // 後」)。ゴミ箱へ送った履歴の本の行は判定の終わりで落ち(RecentFilesStore.pruneByJudgement)、ゴミ箱へ入れた許可は閉じる
            // (FolderAccessStore.followJudgement)。以前は履歴の行のパスだけを見ていたので、ゴミ箱へ入れて(行が落ちて)⌘Z で戻した
            // 本は「ゴミ箱の中」のまま残り、開き直すと無関係な判定の回で新しい履歴の行がまた落ちた(2026-12-07、PR #5 の振り分け
            // docs/plans/pr5-review-triage-2026-12-07.md の 9 回目)。メインでは記録の数 × 変わった項目の数の前方一致だけ。
            let touchedRecords = change.pathsDisplacedOrCreated(among: self.fileRecords.allPaths)
            if !touchedRecords.isEmpty { self.fileRecords.scheduleJudgement(paths: touchedRecords) }
        }
    }

    /// 張った購読と裏の仕事をすべて畳む。**テストのための口**(アプリの AppStores は終了まで生きる)。InMemoryLibrary.close と
    /// 同じ理由で、deinit に任せず、コンテナを手放す前に呼ぶ(捨てられかけたストアが他のテストの知らせで目を覚まさないように)。
    func releaseResources() {
        fileSystemChangeSubscription = nil
        folderAccessGainedSubscription = nil
        libraryFeatureSubscription = nil
        fileBrowserFeatureSubscription = nil
        smartLibraryFeatureSubscription = nil
        metadataCorpusSubscriptions = []
        pathSpellingSubscriptions = []
        fileRecords.releaseResources()
        metadataGenerator.stop()
        autoRenameService.stop()
        smartLibraryCatalog.setFeatureEnabled(false)
        collectionAutoFolderScanner.releaseResources()
        collectionCoverExtractor.releaseResources()
        collectionStore.releaseResources()
        bookmarkStore.releaseResources()
        readingStateStore.releaseResources()
    }

    /// 最後に受けたファイルの変化の後始末(付け替えの完了 → 実体の確かめ直しの予約)。**テストのための口**で、テストは知らせを
    /// 入れた後これを待ってから保存データを確かめる(アプリは誰も待たない)。
    private(set) var lastFileSystemChangeHandling: Task<Void, Never>?

    /// MenuBarMenuRefresherが購読する、全ストアのobjectWillChange。
    /// ストアを増やしたら必ずここにも足すこと(型コメント参照)。
    var allObjectWillChangePublishers: [ObservableObjectPublisher] {
        [
            preferences.objectWillChange,
            keyBindingStore.objectWillChange,
            recentFiles.objectWillChange,
            folderAccess.objectWillChange,
            // resourceSampler は並べない(2026-09-25 の監査)。どのメニューも計測値を読まないのに、記録中・リソースの節の表示中は
            // 毎秒(ウインドウごとに)発火し、そのたびに App の body(全 Scene + .commands)を作り直させていた。グラフは各ウインドウの
            // ビューが .environmentObject で直接観測する。
            launchCoordinator.objectWillChange,
            bookmarkStore.objectWillChange,
            layoutStore.objectWillChange,
            metadataStore.objectWillChange,
            homeMenuDirectory.objectWillChange,
            // 「見つからない項目…」の淡色(見つからないフォルダの設定の顔ぶれが変わったときだけ publish する)。
            missingFolderSettings.objectWillChange,
            textEditingMenuState.objectWillChange,
            appUpdater.objectWillChange,
        ]
    }
}

/// ストアのどれかが変わったことを、**メニューバーが安全なタイミングでだけ**Appのbodyへ
/// 伝える中継役。QooViewerAppが@StateObjectとして観測する唯一のオブジェクト。
///
/// AppStores内の全ストアのobjectWillChangeを購読し、
/// 1. 同じランループターン内の連続した発火を1回にまとめ、
/// 2. MenuBarMenuGate経由でrevisionを進める ―― メニューバーのメニューが開いている間は
///    閉じるまで保留され、閉じた1ランループ後に1回だけ反映される。
///
/// これにより「メニューの内容に影響しうる発火を、メニューを開いている最中にAppのbodyへ
/// 届けない」というMenuBarMenuGateの原則が、個々のストアの実装に頼らず**構造として**
/// 保証される。ストア側が自分の発火タイミングを気にする必要はもう無い(既存のストア内の
/// ゲート経由の発火はそのまま残してある ―― ウインドウ内の一覧の描き替えまで保留したい、
/// というそれぞれの理由が別にあるため。各ストアのコメント参照)。
///
/// revisionの値そのものは誰も読まない。@Publishedの発火だけが目的で、発火を受けた
/// SwiftUIがAppのbodyを再評価し、.commandsが各ストアの**その時点の最新値**を読み直す。
///
/// なおAppのbodyの再評価要因はこれで全てではなく、FocusedValues(qooViewerAppStateReference /
/// qooViewerMenuCheckmarkState)の変化でも再評価される。そちらはAppState側で
/// ゲート経由の値だけを公開することで同じ原則を守っている(MenuCheckmarkStateのコメント参照)。
@MainActor
final class MenuBarMenuRefresher: ObservableObject {
    /// 「どれかのストアが変わった」ことだけを表す通し番号。値は読まれない(型コメント参照)。
    @Published private(set) var revision: UInt64 = 0
    private var subscriptions: [AnyCancellable] = []
    /// 次のランループターンでのrevision更新を予約済みか(同一ターン内の発火をまとめる)。
    private var isBumpScheduled = false

    init(observing stores: AppStores) {
        for publisher in stores.allObjectWillChangePublishers {
            publisher
                .sink { [weak self] _ in
                    // 全ストアが@MainActorなので発火は常にメインスレッド
                    // (違反していればここで即座に落ちて気付ける)。
                    MainActor.assumeIsolated {
                        self?.scheduleBump()
                    }
                }
                .store(in: &subscriptions)
        }
    }

    private func scheduleBump() {
        guard !isBumpScheduled else { return }
        isBumpScheduled = true
        // objectWillChangeは値が変わる**前**に飛ぶため、1ランループ跨いでから進める。
        // これでbodyの再評価は必ず変更後の値を読み、かつ同じターン内の複数ストアの発火が
        // 1回の再評価にまとまる。
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isBumpScheduled = false
                MenuBarMenuGate.shared.run("MenuBarMenuRefresher.revision") { [weak self] in
                    self?.revision &+= 1
                }
            }
        }
    }
}
