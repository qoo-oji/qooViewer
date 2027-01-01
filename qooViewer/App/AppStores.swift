import Combine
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
    /// 行の窓口(`Records`)を渡して生成する(以下の2つも同じ)。
    let bookmarkStore: BookmarkStore
    /// ページレイアウト設定(すべての本を横断)。
    let layoutStore: LayoutStore
    /// 書誌メタデータ(著者・タイトル・シリーズ・巻数。すべての本を横断)。
    let metadataStore: BookMetadataStore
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
    /// アプリの外で移った本のうち、この起動の間に付け替えを試したもの(古いパス。receiveFoundMoves)。
    private var outsideMoveAttempted: Set<String> = []
    /// フォルダの設定の、アプリの外での移動に付いていくための控え(FolderSettingBookmarks)。テストの中では持たない。
    private var folderSettingBookmarks: FolderSettingBookmarks?
    var folderSettingObservers: [AnyCancellable] = []
    /// テキストの欄を編集しているか(編集メニューの「取り消す」「やり直す」の淡色。TextEditingMenuState の型コメント)。
    let textEditingMenuState = TextEditingMenuState()
    /// 自動アップデート(Sparkle。2026-10-10、AppUpdater の型コメント)。アプリのメニューの「アップデートを確認…」が
    /// `canCheckForUpdates` を読むので allObjectWillChangePublishers に並べる(publish するのは確認の始まりと終わりだけ)。
    let appUpdater: AppUpdater
    /// アプリ自身がファイルを動かした知らせの購読(受けた後の仕事は `init` の購読の中)。
    var fileSystemChangeSubscription: AnyCancellable?
    /// フォルダの許可が裏の解決で開いた知らせの購読(`FolderAccessStore.accessGained`)。
    var folderAccessGainedSubscription: AnyCancellable?
    /// 環境設定「ライブラリを有効にする」の購読(`AppStores.init`)。
    var libraryFeatureSubscription: AnyCancellable?
    /// 環境設定「ファイルブラウザを有効にする」の購読(`AppStores.init`)。
    var fileBrowserFeatureSubscription: AnyCancellable?
    var smartLibraryFeatureSubscription: AnyCancellable?
    /// コレクションの本の一覧・対象フォルダの変化の購読(`metadataCorpusStore` へ記録する)。
    var metadataCorpusSubscriptions: Set<AnyCancellable> = []
    /// 起動時の掃除(行の無い表紙・元画像・札の絵)を済ませたか。ライブラリ機能がOFFで起動したら、最初にONになるまで先送りする。
    private var didSweepLibraryOrphans = false
    /// 規則の設定ファイルを読み終えてから行う起動の仕事(init の中のコメント)。テストも待てるように持つ。
    private(set) var launchPreparation: Task<Void, Never>?
    /// 作ったときの選択(AppStores.Dependencies)。起動の後で切り替わる仕事(機能の ON/OFF)も、これに従う。
    private let dependencies: Dependencies
    /// 保存データの行の窓口(2026-12-14 の段 1。.claude/plans/db-commonization-plan-2026-12-14.md)。アプリに 1 つで、
    /// ウインドウ・タブはこれを共有する(中のコンテキストは窓口の実行者だけが持つ ―― 段 8)。
    let records: Records

    /// アプリ本体の入口(`Dependencies.live()`)。
    convenience init() {
        self.init(dependencies: .live())
    }

    /// 置き場所と配線を選んで作る。テストは自分の容れ物・suite・一時フォルダ・知らせの箱を渡す(Dependencies の型コメント)。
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
        // 行の窓口は履歴より先に作る(履歴が同定の記録 ―― 窓口の表 ―― を使う。窓口は作っても何も読まない)。
        let records = Records(container: dependencies.modelContainer)
        self.records = records
        if dependencies.runsLaunchSweeps {
            // 保存データの移し替えは、それを読むストアを作る前に(2026-12-16、DB 段 11)。居場所の手がかりの記録(窓口 C)を 4 つの表の
            // 行の写しから作り(初めての起動。`ItemRecords.migrateIfNeeded`)、続けて本ごとの 3 つの一覧(履歴・ライブラリ機能が OFF の
            // 間に表紙の指定が変わった本・メタデータ生成の母体の記録)を以前の置き場から行の窓口の表へ(`BookListMigration`。履歴の
            // ブックマークは、4 つの表から移した記録にブックマークが無い鍵にだけ移す ―― 以前の prepareItemRecords と同じ順)。
            // テストの中では動かさない(テストのホストは Debug の保存データを使う)。
            ItemRecords(records: records).migrateIfNeeded(defaults: defaults)
            BookListMigration.migrateIfNeeded(records: records, settings: defaults)
        }
        recentFiles = RecentFilesStore(defaults: defaults, records: ItemRecords(records: records))
        folderAccess = FolderAccessStore(defaults: defaults)
        resourceSampler = ProcessResourceSampler()
        // Debug・テストの中・約束を満たさない Info.plist では Sparkle を起動しない(AppUpdater / UpdaterConfiguration)。
        appUpdater = AppUpdater(preferences: preferences)
        // 規則の置き場所(Dependencies.live() は、テストホストでは使い捨ての場所を渡す)。
        metadataRulesStore = dependencies.metadataRules.map {
            MetadataRulesStore(document: $0, legacyDefaults: dependencies.metadataRulesLegacyDefaults, isAppWide: dependencies.isAppWide)
        } ?? MetadataRulesStore(isAppWide: dependencies.isAppWide)
        secretFolderStore = SecretFolderStore(defaults: dependencies.secretFolderDefaults, isAppWide: dependencies.isAppWide)
        // 英単語の辞書(約 24 万語)を画面の外で読んでおく(メタデータの編集ウインドウを初めて開いたときに待たない)。
        // 読むのは FileSystem の上で(ファイルを読むので協調スレッドプールに載せない ―― CLAUDE.md の FileSystem の決まり。2026-10-11 の規約監査)。
        Task { await FileSystem.run(urgency: .soon) { _ in _ = MetadataRulesStore.dictionaries } }
        launchCoordinator = LaunchCoordinator()
        favoriteLocations = FavoriteLocationStore(defaults: defaults)
        bookmarkStore = BookmarkStore(records: records)
        layoutStore = LayoutStore(
            rows: records, coverSourceStore: CollectionCoverSourceStore(folder: dependencies.coverSourceFolder)
        )
        metadataStore = BookMetadataStore(rows: records)
        bookTitleResolver = BookTitleResolver(
            metadataStore: metadataStore, rulesStore: metadataRulesStore
        )
        collectionCoverStore = CollectionCoverStore(folder: dependencies.collectionCoverFolder)
        collectionTileImageStore = CollectionTileImageStore(
            coverStore: collectionCoverStore, folder: dependencies.collectionTileFolder
        )
        // ライブラリ機能がOFFなら、ライブラリのためだけの仕事を**起動の時点から**始めない(AppStores.init のコメント)。
        let isLibraryEnabled = preferences.libraryFeatureEnabled
        collectionStore = CollectionStore(
            rows: records, coverStore: collectionCoverStore,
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
        let mounts = FileBrowserVideoThumbnailWarmer.RecentMountTable()
        fileBrowserVideoThumbnailWarmer = FileBrowserVideoThumbnailWarmer(
            dependencies: .init(
                diskCache: dependencies.fileBrowserThumbnailDiskCache,
                loader: CompositeVideoThumbnailLoader(),
                // フォルダごとに呼ばれるので、マウント表は 1 秒に 1 回だけ写し直す(2026-09-14 の 2 回目の監査 23。以前はフォルダごとに
                // `getmntinfo_r_np` で写し直していた)。
                isRemote: { mounts.current().traits(of: $0).mayStall },
                isDataless: { url, access in access.isDataless(url) },
                protectedPrefixes: DirectoryProbe.protectedPrefixes,
                formatFailureThreshold: FileBrowserVideoThumbnailWarmer.formatFailureThreshold
            )
        )
        // テストの中で走る実物のアプリでは動かさない(開発機の本物のよく使う項目を読み、本物のキャッシュに書くため)。
        if dependencies.startsBackgroundServices {
            fileBrowserVideoThumbnailWarmer.connect(
                favorites: favoriteLocations, preferences: preferences, after: launchCoordinator.hasShownWindow
            )
        }
        autoRenameStore = AutoRenameStore(defaults: defaults, records: ItemRecords(records: records))
        autoRenameLog = AutoRenameActivityLog(defaults: defaults)
        let folderAccessForAutoRename = folderAccess
        autoRenameService = AutoRenameService(
            store: autoRenameStore, log: autoRenameLog, favorites: favoriteLocations, preferences: preferences,
            // 名前を変えたことをアプリ全体へ知らせるインスタンス(FileSystemChange の型コメント)。
            fileOps: dependencies.fileOperations,
            hasAccess: { [weak folderAccessForAutoRename] url in folderAccessForAutoRename?.isPathCovered(url) ?? false },
            locale: { [weak preferences] in preferences?.effectiveLocale ?? AppLanguage.currentLocale }
        )
        smartLibraryStore = SmartLibraryStore(defaults: defaults)
        // 記録は行の窓口の表(段 11。以前の corpus.json からの移し替えは上の `BookListMigration`)。
        metadataCorpusStore = MetadataCorpusStore(records: records)
        // ライブラリが OFF の間に表紙の作り直しを覚えるのは、記録したコレクションの本だけ(CollectionCoverExtractor の同名のコメント)。
        let corpusForCovers = metadataCorpusStore
        collectionCoverExtractor.isRecordedCollectionBook = { [weak corpusForCovers] bookID in
            corpusForCovers?.recordsCollectionBook(bookID) ?? true
        }
        let probeStores = (metadataStore, folderAccess)
        metadataGenerator = MetadataGenerator(
            metadataStore: metadataStore, rulesStore: metadataRulesStore, corpusStore: metadataCorpusStore,
            secretFolders: secretFolderStore,
            knownBooks: { [bookmarkStore, layoutStore] in
                KnownBooks.collectWithoutFeatures(bookmarkStore: bookmarkStore, layoutStore: layoutStore, records: records)
            },
            probe: { bookIDs in
                // 手がかりは項目ごとの記録(窓口 C)から読む(コレクションの行は読まない ―― ライブラリ機能が OFF の間の裏の仕事。.claude/rules/feature-switches.md)。
                let (metadata, access) = probeStores
                // 繋がっていないボリュームの本は「無かった本」になり、付けたら確かめ直す(MetadataGenerator がボリュームを付けた知らせで忘れる)。
                return await Self.probeExistence(await BookExistenceProbe.make(bookIDs: bookIDs, records: metadata.records, folderAccess: access))
            })
        smartLibraryCatalog = SmartLibraryCatalog(
            metadataStore: metadataStore, store: smartLibraryStore, rulesStore: metadataRulesStore, records: records,
            // 前回の一覧を保存して次の起動で先に出す。テストの中では保存しない(共有の状態に触らない。Dependencies.live())。
            catalogDocument: dependencies.smartLibraryCatalog,
            corpusStore: metadataCorpusStore, generator: metadataGenerator
        )
        if dependencies.isAppWide, dependencies.smartLibraryCatalog != nil {
            // 以前の保存先(Caches。2026-09-22 の 1 日だけ)。残っていれば消す。起動時に呼ばれるので、消すのは FileSystem の上で
            // (2026-10-11 の規約監査)。
            if let legacy = DocumentFolder.smartLibraryLegacyCache {
                Task { await FileSystem.run(urgency: .soon) { access in legacy.removeAll(using: access) } }
            }
        }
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
        // 同期フォルダの様子(許可の外なら「在る」と言えず、同期の確認の一覧が空になる ―― CollectionStore.syncFolderIsAccessible)も
        // 確かめ直す(ローカルの許可も裏で解決するようになったので、起動時の実在確認が解決より先に走る。計画 fs-commonization の表 2 の 15。
        // ライブラリ機能が OFF なら scheduleExistenceRefresh の側で何もしない)。
        let scannerForAccess = collectionAutoFolderScanner
        let catalogForAccess = smartLibraryCatalog
        let collectionsForAccess = collectionStore
        folderAccessGainedSubscription = folderAccess.accessGained.sink {
            [weak scannerForAccess, weak catalogForAccess, weak collectionsForAccess] in
            scannerForAccess?.scheduleScan()
            catalogForAccess?.handleFolderAccessGained()
            if collectionsForAccess?.hasSyncedCollections == true { collectionsForAccess?.scheduleExistenceRefresh() }
        }

        bookRecordRelocator = BookRecordRelocator(
            bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            metadataStore: metadataStore, collectionStore: collectionStore, records: records,
            pending: dependencies.changeCenter?.relocations ?? SerialWork(counting: .save)
        )
        recentFiles.folderAccess = folderAccess
        // 別のボリュームへ移した本は、元を消してから付け替えが済むまで記録したパスにもブックマークの先にも無い。その間は履歴の行を消さない。
        recentFiles.pendingMoves = { [bookRecordRelocator, work = RunningWorkRegistry.current] in
            guard work?.isRunning(.operation) == true || !bookRecordRelocator.pending.isEmpty else { return nil }
            return Task {
                await work?.waitUntilIdle(.operation)
                await bookRecordRelocator.pending.settle()
            }
        }
        // テストの中で走る実物のアプリでは繋がない(テストの操作で、開発機の本物の保存データとよく使う項目を書き換えない。
        // Dependencies.live() が箱を nil にする)。テストが組み立てるときは、そのテストの箱を渡して配線を確かめる。
        if let changeCenter = dependencies.changeCenter {
            // コレクションの実在確認が、アプリの外で名前を変えた本を見つけたら付け替える(ExternalMoveSweeper の型コメント)。
            // 見つけた所はどれも同じ 1 本の知らせ(FoundMoves)へ渡す。
            collectionStore.foundMoves = foundMoves
            // アプリ自身がファイルを動かした(ファイルブラウザの操作・取り消し・やり直し・自動リネーム。`FileSystemChange` の型コメント)。
            // ウインドウごとの一覧(ファイルブラウザ・サイドパネル)は自分で受ける。ここはアプリで 1 つのもの:
            // よく使う項目と保存データを新しいパスへ付け替え、それが済んでから棚・履歴の「実体があるか」を確かめ直す
            // (以前の契機は起動・アクティブ化・ボリュームの着脱だけで、アプリの中で本を移しても消しても表示が変わらなかった)。
            fileSystemChangeSubscription = changeCenter.changes.sink { [weak self] change in
                guard let self else { return }
                // ゴミ箱へ送った・消した本(移った先の無い本)はメタデータ生成の母体から外す(付け替えは `BookRecordRelocator.apply`。
                // 対象フォルダの印は残す ―― 以前の対象フォルダの鍵と同じ)。
                // 消えた本(この知らせで移った元・消えた項目の下にあり、移った先の無い本)をメタデータ生成の母体から外す(`fileSystemChangeSubscription`)。
                // 以前の `MetadataCorpusStore.relocate` の「付け替わらなかった本は外す」と同じ決まり(付け替えそのものは窓口の `rekeyBooks`)。
                let displaced = change.displacedPathSet
                if !displaced.isEmpty {
                    let relocator = change.relocator()
                    metadataCorpusStore.removeBooks(where: { bookID in
                        FileSystemChange.mayAffect(bookID, displaced: displaced) && relocator.relocatedPath(for: bookID) == nil
                    })
                }
                let relocation = bookRecordRelocator.apply(change, settled: relocateSettings(using: change, books: change))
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
                    if change.touchesAny(of: Set(self.recentFiles.entries.map { PlaceKey.trimmingTrailingSlashes($0.path) })) {
                        self.recentFiles.scheduleRefresh()
                    }
                }
            }
        }
        // 規則の設定ファイルを読み終えてから行う起動の仕事(規則・下書き・corpus.json はメインの外で読む ―― 2026-12-17 までは
        // 組み立ての中でメインで同期に読んでいた。計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。順は以前の
        // 組み立ての中と同じ: 以前の対象外のフォルダの引き継ぎ → corpus.json の移し替え → 下書きの移し替え → 名前の読みだけの行の片付け
        // (母体の記録を読む)→ メタデータ生成(母体を読み書きする)。
        launchPreparation = Task { [weak self] in
            guard let self else { return }
            await self.metadataRulesStore.waitUntilLoaded()
            if self.dependencies.isAppWide, self.dependencies.secretFolderDefaults != nil {
                self.secretFolderStore.migrateLegacyExcludedFolders(from: self.metadataRulesStore)
            }
            // 解析した本はすべて DB に登録する(利用者の指示 2026-09-22。BookMetadataRecord の型コメント)。以前の下書き
            // (drafts.json)を DB へ移し、規則が変わったらロックしていない行を読み直す。テストの中では動かさない(本物の
            // drafts.json を読んで消すため。テストは自分のストアで確かめる)。
            if self.dependencies.runsLaunchSweeps {
                if let corpus = self.dependencies.metadataCorpus {
                    await BookListMigration.migrateCorpus(records: self.records, document: corpus)
                    self.metadataCorpusStore.invalidate()
                }
                await self.dependencies.metadataDraftStore?.migrate(
                    into: self.metadataStore, records: self.records, rules: self.metadataRulesStore.rules)
                // 起動時に、ほかに覚えている理由の無いファイル名の読みだけのメタデータの行を消す(`BookMetadataStore.pruneParsedOnlyRows`)。
                // 覚えている理由 = メタデータ生成の母体(このアプリが知っている本と、機能が記録した本の一覧 ―― MetadataCorpusStore)。
                // 記録がまだ無い対象フォルダ(一度も探していない)の中の行は残す(無いのではなく、まだ数えていないだけ)。
                // ライブラリ機能が OFF の間もコレクションの本は数える(「このアプリが知っている本」の一覧は止めない仕事。
                // `AppStores.init` のコメント)。
                var known = KnownBooks.collect(from: KnownBooks.Sources(
                    metadataStore: self.metadataStore, bookmarkStore: self.bookmarkStore, layoutStore: self.layoutStore,
                    collectionStore: self.collectionStore,
                    records: self.records
                ), includingMetadata: false)
                known.formUnion(self.metadataCorpusStore.collectionBookIDs)
                known.formUnion(self.metadataCorpusStore.smartLibraryBookIDs)
                let roots = self.smartLibraryStore.folders.map(\.path)
                // 外した対象フォルダの本の行はここで消す(`keepSmartLibraryRoots` は読みから除くだけ ―― 移した対象フォルダの本を運ぶため)。
                self.metadataCorpusStore.dropSmartLibraryBooks(outside: roots)
                let recordedRoots = self.metadataCorpusStore.scannedSmartLibraryRoots()
                let unrecorded = roots.filter { !recordedRoots.contains($0) }
                self.metadataStore.pruneParsedOnlyRows(keeping: known, keepingFolders: unrecorded)
            }
            // メタデータ生成の母体の記録(コレクションの本・対象フォルダ)を保ち、メタデータ生成を動かす。規則の変更・付け替えた
            // ロックしていない行の読み直しは、メタデータ生成が自分で受ける(以前はここで `reparseUnlockedRows` を呼んでいた)。
            if self.dependencies.startsMetadataGeneration {
                // メタデータ生成を始める(起動時。テストの中では動かさない ―― テストは自分の MetadataGenerator を作る)。
                //
                // 機能が記録する本の一覧(`MetadataCorpusStore`)をここで保つ:
                // - コレクションの本: ライブラリ機能が ON の間、コレクションが変わるたびに写す(OFF の間は `CollectionItem` を読まない。
                //   最後に写した一覧がそのまま母体に残る)。
                // - 対象フォルダ: 外した対象フォルダの本を記録から外す(機能の ON/OFF に関わらず。設定の変化なので)。
                //   中の本はスマートライブラリが探したときに記録する(SmartLibraryCatalog.rebuild)。
                if self.dependencies.isAppWide { MetadataGenerator.appWide = self.metadataGenerator }
                let recording = CoalescedWork()
                self.collectionStore.$revision
                    .sink { [weak self] _ in recording.schedule {
                        // `revision` は表紙を 1 枚抽出するたびにも進む。本の顔ぶれが変わっていなければ写し直さない(全冊の Set と
                        // シークレットフォルダの照合・並べ替え。2026-10-05 の効率の監査 C13)。
                        guard let self, self.collectionStore.itemMembershipRevision != self.lastRecordedCollectionRevision else { return }
                        self.recordCollectionBooks()
                    } }
                    .store(in: &self.metadataCorpusSubscriptions)
                self.smartLibraryStore.$folders
                    .sink { [weak self] folders in
                        self?.metadataCorpusStore.keepSmartLibraryRoots(folders.map(\.path))
                    }
                    .store(in: &self.metadataCorpusSubscriptions)
                // シークレットフォルダの本は記録に残さない(corpus.json は本のパスを持つ。SecretFolderStore の型コメント)。
                // 一覧が変わったら、記録済みの中からも外し、外したフォルダのコレクションの本は記録し直す(スマートライブラリの本は
                // 次に集めたときに記録し直される)。
                // **判定は届いた新しい一覧で**(2026-10-04 の監査): `$folders` は値が替わる前に知らせるので、ストアの一覧を読むと古い一覧で
                // 判定し、足したフォルダのコレクションの本を外した直後に記録し直していた(corpus.json にパスが残る)。
                self.secretFolderStore.$folders
                    .dropFirst()
                    .sink { [weak self] folders in
                        let secret = SecretFolderStore.Matcher(folders)
                        self?.metadataCorpusStore.removeBooks(where: { secret.contains(path: $0) })
                        self?.recordCollectionBooks(excluding: secret)
                    }
                    .store(in: &self.metadataCorpusSubscriptions)
                let secretFolders = self.secretFolderStore.matcher
                self.metadataCorpusStore.removeBooks(where: { secretFolders.contains(path: $0) })
                self.recordCollectionBooks()
                // 画面を出すのを先に(母体を集めて索引を読むのは、最初のウインドウが見えてから)。
                self.launchCoordinator.hasShownWindow.first { $0 }
                    .sink { [weak self] _ in self?.metadataGenerator.start() }
                    .store(in: &self.metadataCorpusSubscriptions)
            }
        }
        if dependencies.runsLaunchSweeps {
            // 居場所の手がかりの記録(窓口 C)。初めての起動では 4 つのストアの行の写しから作り、使われなくなった記録を片付ける
            // (`ItemRecords.keep` ―― 札ごとに起動のここ 1 か所だけ。行を消した取り消しが記録を当てにできるよう、セッションの途中では
            // 片付けない)。値の写しだけでファイルに触れない。テストの中では動かさない(テストのホストは Debug の保存データを使う)。
            // 記録(窓口 C)の移行と片付け(起動の後に 1 回)。コレクションの札は、ライブラリ機能が OFF の間は渡さない(OFF の間は
            // `CollectionItem` を引かない ―― .claude/rules/feature-switches.md)。渡さない札の記録は、次に ON で起動したときに片付く。
            do {
                let records = metadataStore.records
                // 本の 4 つの表からの移行と履歴のブックマークの移し替えは、ストアを作る前に済んでいる(init の `BookListMigration` の所)。
                records.keep(recentFiles.recordedPaths, owner: .history)
                records.keep(Set([LastActiveBookStore.recordedPath(defaults: self.dependencies.defaults)].compactMap { $0 }), owner: .lastBook)
                // 書き出しの固定の保存先のブックマークを記録へ、パネルの場所だけの記憶からは読む所の無かったブックマークを消す(LastUsedFolderMemory)。
                for memory in LastUsedFolderMemory.panelFolders { memory.adoptLegacyBookmark(into: nil) }
                for folder in fixedExportFolders { folder.adoptLegacyBookmark(into: records) }
                records.keep(Set(fixedExportFolders.compactMap { $0.lastFolderPath() }), owner: .exportFolder)
                records.keep(self.layoutStore.knownBookIDs, owner: .layout)
                records.keep(self.bookmarkStore.knownBookIDs, owner: .bookmark)
                records.keep(metadataStore.knownBookIDs, owner: .metadata)
                if self.preferences.libraryFeatureEnabled {
                    records.keep(collectionStore.knownBookIDs, owner: .collection)
                }
                records.keep(folderSettingPaths(), owner: .folderSetting)
                // 自動リネームの対象フォルダ(ボリュームは AutoRenameStore を作ったときに移してある。ブックマークは作り直すのでメインの外で ――
                // 終わると記録に札が付く。`keep` は札の付いた記録だけを見るので、先に呼んでも作り直したものは消さない)。
                records.keep(autoRenameStore.targetPaths, owner: .autoRenameTarget)
                Task { [autoRenameStore] in await autoRenameStore.adoptLegacyBookmarks() }
                // 書き出し用のカバーの専用ファイル(以前の行のブックマークは、解いたときに記録へ移る ―― LayoutStore.resolvedExternalCoverURL)。
                records.keep(self.layoutStore.externalCoverPaths, owner: .externalCover)
            }
            collectionStore.renameGroupsClashingWithDefaultName()
            // アプリの外で名前を変えた本の保存データを付け替え(ExternalMoveSweeper)、本ではないフォルダ(棚を 1 冊として
            // 開いていた頃の記録)の保存データを消す(NonBookFolderSweeper)。どちらも 2026-09-22、利用者の指示。
            Task { [weak self] in
                guard let self else { return }
                // 下書きの移し替えと名前の読みだけの行の片付けの後に(以前の組み立ての中と同じ順。`launchPreparation`)。
                await self.launchPreparation?.value
                // フォルダの許可の解決(裏で走る。FolderAccessStore.reloadInBackground)が済んでから始める。済む前は許可したフォルダの
                // 配下の本が「許可の外」に見え、在るかを確かめきれないまま見送られる(2026-09-27、表示の切り替えの監査の 11)。
                // 応答しない共有の許可があると解決が戻らないので、待つのは期限まで(過ぎたら今の許可で進む ―― 見送った本は消さない側に
                // 倒れるだけ。BookExistenceProbe)。
                let folderAccess = self.folderAccess
                _ = try? await FileSystem.withDeadline { @MainActor in
                    await folderAccess.waitForPendingResolutions()
                }
                // フォルダの設定が先(フォルダごと動いた本は、フォルダの付け替えでまとめて付いていく)。
                await self.followFolderSettingsMovedOutsideTheApp()
                let moved = await ExternalMoveSweeper.movedBooks(
                    collectionStore: self.collectionStore,
                    bookmarkStore: self.bookmarkStore, layoutStore: self.layoutStore, metadataStore: self.metadataStore,
                    folderAccess: self.folderAccess, records: self.records,
                    skipsCollectionBooks: self.preferences.libraryFeatureEnabled)
                await self.receiveFoundMoves(moved).done?.value
                await NonBookFolderSweeper.sweep(
                    collectionStore: self.collectionStore,
                    bookmarkStore: self.bookmarkStore, layoutStore: self.layoutStore, metadataStore: self.metadataStore,
                    folderAccess: self.folderAccess, records: self.records)
            }
            // フォルダの設定をアプリの外での移動に付いていかせる(FolderSettingBookmarks の型コメント)。戻ったとき・ボリュームを
            // 付けたときに確かめ、離れるときに控えを作る(設定を足してから Finder で名前を変えるまでの間に)。
            let settingBookmarks = FolderSettingBookmarks(records: metadataStore.records, defaults: defaults) { [weak self] in
                self?.folderSettingPaths() ?? []
            }
            folderSettingBookmarks = settingBookmarks
            // 同期フォルダの様子を本と同じ判定に掛けるためのブックマーク(CollectionStore.syncFolderStatus)。
            collectionStore.syncFolderBookmark = { [weak settingBookmarks] path in settingBookmarks?.bookmark(for: path) }
            let grantedFolders = folderAccess
            collectionStore.syncFolderIsAccessible = { [weak grantedFolders] path in
                grantedFolders?.isPathCovered(URL(filePath: path, directoryHint: .isDirectory)) ?? false
            }
            let center = NotificationCenter.default
            folderSettingObservers.append(center.onMain(NSApplication.didBecomeActiveNotification) { [weak self] _ in
                self?.scheduleFolderSettingFollow()
            })
            folderSettingObservers.append(FileSystem.volumeChanges([.mounted]).sink { [weak self] _ in self?.scheduleFolderSettingFollow() })
            folderSettingObservers.append(center.onMain(NSApplication.didResignActiveNotification) { [weak self] _ in
                guard let self, let bookmarks = self.folderSettingBookmarks else { return }
                Task { await bookmarks.sync() }
            })
        }
        // テストの中で走る実物のアプリでは動かさない(開発機の本物のよく使う項目の中の名前を変えてしまう)。
        // ファイルブラウザ機能がOFFなら始めない(AppStores.init のコメント)。
        if dependencies.startsBackgroundServices, preferences.fileBrowserFeatureEnabled { startAutoRename() }
        // 起動時の掃除(CollectionCoverExtractorのinitの移行の**後**であること。sweepLibraryOrphansIfNeeded のコメント)。
        if isLibraryEnabled { sweepLibraryOrphansIfNeeded() }
        // `@Published`の投影はwillSetで飛ぶので、届いた値のほうを使う。起動時の値は上で渡し済み。
        fileBrowserFeatureSubscription = onToggle(of: preferences.$fileBrowserFeatureEnabled) {
            // 環境設定「ファイルブラウザを有効にする」(AppPreferences.fileBrowserFeatureEnabled。2026-09-21、ユーザー要望)を、アプリで 1 つの仕事へ伝える。
            //
            // ■ OFFの間に止まるもの(ファイルブラウザのためだけの仕事)
            // - **自動リネーム**(`AutoRenameService`): よく使う項目の下の監視(FSEvents)・走査・名前の変更。規則を作る・止める入り口
            //   (右クリックの「自動リネーム」・「ホーム」メニューと環境設定「ファイルブラウザ」の「自動リネームの設定…」)は、OFFの間は
            //   どれも消える・押せなくなり、開いていた設定ウインドウも自分で閉じる(AutoRenameSettingsWindow。「ウインドウ」メニューの
            //   自動の項目は `.commandsRemoved()` で落としてある)ので、画面が無い間に裏で名前を変え続けない。止まっている間は
            //   実行役の口(`refreshAvailability`・`handle`)も何もしない(`AutoRenameService.stop` のコメント。2026-09-21 の監査の F1・F2)。
            //   規則とログは残り、ONへ戻すとその時点の中身を読み直して動き出す(`start` が全部を走査する)
            // - よく使う項目の中の動画のサムネイルの先回り(`FileBrowserVideoThumbnailWarmer`。設定を自分で購読している)
            // - ウインドウごとの一覧の読み込み・監視・サムネイル作り: ペインが画面に出ないので始まらない(`FileBrowserState.activate` は
            //   ペインの onAppear、`FileBrowserThumbnailProvider` は頼まれたぶんだけ作る)。ここから伝えるものは無い
            //
            // ■ 止めないもの
            // - 1.94 までの版が残した、置き換えの退避の復旧(`ReplaceBackupRecovery`。起動時)―― 操作が途中で落ちていたら、利用者のファイルを元へ戻す
            // - アプリ自身がファイルを動かした知らせ(`FileSystemChangeCenter`)とよく使う項目の付け替え ―― サイドパネルのフォルダブラウザも使う
            // - サムネイルのディスクキャッシュ・よく使う項目・規則などの保存したものは消さない
            let isEnabled = $1
            $0.releaseThumbnailMemoryIfUnused(fileBrowserEnabled: isEnabled, smartLibraryEnabled: $0.preferences.smartLibraryFeatureEnabled)
            guard $0.dependencies.startsBackgroundServices else { return }
            if isEnabled { $0.startAutoRename() } else { $0.autoRenameService.stop() }
        }
        // 「スマートライブラリを有効にする」(2026-09-22)。OFF で止まるものと止まらないものは SmartLibraryCatalog の型コメント
        // 「OFF にしたとき」。画面・「ホーム」メニューの項目・メタデータの編集ウインドウの対象フォルダは、それぞれが設定を読む。
        smartLibraryFeatureSubscription = onToggle(of: preferences.$smartLibraryFeatureEnabled) { stores, isEnabled in
            stores.smartLibraryCatalog.setFeatureEnabled(isEnabled)
            // `$` の購読は値が書き換わる前に届くので、切り替わった側の値は引数で渡す(AppStores の他の購読と同じ)。
            stores.releaseThumbnailMemoryIfUnused(fileBrowserEnabled: stores.preferences.fileBrowserFeatureEnabled,
                                                  smartLibraryEnabled: isEnabled)
        }
        libraryFeatureSubscription = onToggle(of: preferences.$libraryFeatureEnabled) {
            // 環境設定「ライブラリを有効にする」(AppPreferences.libraryFeatureEnabled。2026-09-21、ユーザー要望)を、アプリで 1 つの仕事へ伝える。
            //
            // ■ OFFの間に止まるもの(ライブラリのためだけの仕事)
            // - 登録した本の実体の存在確認(`CollectionStore.scheduleExistenceRefresh` ―― 起動・アクティブ化・ボリュームの着脱・アプリ自身の
            //   ファイル操作のたびに、全冊のブックマーク解決と stat)
            // - 表紙の抽出と、その起動時の下ごしらえ(`CollectionCoverExtractor`)
            // - 自動登録フォルダの走査と FSEvents の監視(`CollectionAutoFolderScanner`)
            // - 起動時の掃除(行の無い表紙・元画像・札の絵。`sweepLibraryOrphansIfNeeded`)
            // - 「ホーム」メニューの名前の写し(`HomeMenuDirectoryStore`)
            // - ファイルブラウザのアイコンの表紙の照会(FileBrowserThumbnailProvider)、起動時の「見つからない本」の確認(ContentView)
            // どれも登録した本の全件フェッチを伴う。OFFの間は、下の「止めないもの」のどれかが要るまで、その行はメモリに載らない。
            //
            // ■ 止めないもの(保存データを正しく保つための仕事)
            // - アプリ自身が移した・名前を変えた本の付け替え(`BookRecordRelocator`)。別のボリュームへ移した本は、ここで付け替えないと
            //   ONへ戻したときに「見つからない本」になる(同じボリュームの中ならブックマークが追うが、ボリュームをまたぐと追えない)
            // - 本を開いたときの、Finder で移した・名前を変えた本への追従と識別子の補完(BookOpening.open の `reconcileBookIDIfMoved` /
            //   `ItemRecords.backfill`)。ブックマーク・レイアウト・メタデータと**4つ揃えて**付け替える ―― コレクションの行だけ
            //   古いパスに残すと、その行から`bookID`で引く表紙の指定とメタデータが外れる(いったんは止めていた。2026-09-21 の監査の D2)
            // - 保存データの書き出し・読み込み・削除(コレクションも対象のまま)
            // - 「このアプリが知っている本」の一覧と、本の実体へ届くための最後の手がかり(`KnownBooks.collect`・
            //   `CollectionStore.allRegisteredBookIDs` ―― 「メタデータの編集」「本の書き出し」「保存データの
            //   削除」「コレクション表紙の読み込み」)。コレクションにしか無い本も編集・書き出しの対象で、権限もそこにしか無いことがある
            // これらは登録した本の全件フェッチを伴う(1回引けばキャッシュに残る)。**止めるのは「ライブラリのためだけの仕事」で、
            // 「`CollectionItem`に触るもの全部」ではない**(2026-09-21 の監査 .claude/plans/feature-toggle-audit.md の D1)。
            //
            // ■ データは消さない
            // ONへ戻せば棚は元のまま。止めていた仕事はその場で動き出す(存在確認 → 表紙の待ち行列の組み直し → 自動登録フォルダの走査)。
            // OFFの間に表紙の指定が変わった本は、ONへ戻ったときに作り直す(CollectionCoverExtractor.isLibraryFeatureEnabled のコメント)。
            let isEnabled = $1
            $0.collectionStore.setLibraryFeatureEnabled(isEnabled)
            $0.homeMenuDirectory.setLibraryFeatureEnabled(isEnabled)
            $0.collectionCoverExtractor.setLibraryFeatureEnabled(isEnabled)
            $0.collectionAutoFolderScanner.setLibraryFeatureEnabled(isEnabled)
            $0.fileBrowserThumbnails.setLibraryFeatureEnabled(isEnabled)
            if !isEnabled {
                // 棚の札の絵とコレクションの表紙の復号済みの絵は、ライブラリの画面でしか使わない。OFF の間は抱えない(2026-09-25 の
                // 監査。以前はメモリ逼迫が来るまで最大 96MB + 64MB を持ち続けた)。ON に戻れば、ディスクから読み直すだけ。
                $0.collectionTileImageStore.memoryCache.removeAll()
                $0.collectionCoverStore.memoryCache.removeAll()
            }
            if isEnabled {
                $0.sweepLibraryOrphansIfNeeded()
                // OFF の間に変わっていたかもしれない(保存データの読み込みなど)。メタデータ生成は ON/OFF に関わらず動き続け、
                // OFF の間は最後に記録したコレクションの本の一覧を使う(MetadataCorpusStore)。
                $0.recordCollectionBooks()
            }
        }
    }

    /// ファイルブラウザとスマートライブラリの両方が OFF になったら、アイコン・表紙の絵のメモリ(FileBrowserThumbnailProvider、
    /// 最大 96MB)を手放す(2026-09-25 の監査)。どちらかが ON に戻れば、ディスクキャッシュから引き直すだけ。
    /// 引数は切り替わった後の値(`$` の購読は値が書き換わる前に届く)。
    private func releaseThumbnailMemoryIfUnused(fileBrowserEnabled: Bool, smartLibraryEnabled: Bool) {
        guard !fileBrowserEnabled, !smartLibraryEnabled else { return }
        fileBrowserThumbnails.releaseMemory()
    }

    private func onToggle(
        of setting: AnyPublisher<Bool, Never>, _ apply: @escaping (AppStores, Bool) -> Void
    ) -> AnyCancellable {
        setting.dropFirst().removeDuplicates().sink { [weak self] isEnabled in
            if let self { apply(self, isEnabled) }
        }
    }

    private func startAutoRename() {
        autoRenameService.start(folderAccessChanges: folderAccess.objectWillChange.map { _ in () }.eraseToAnyPublisher())
    }

    /// 起動時の掃除(1回だけ。`didSweepLibraryOrphans`のコメント)。
    private func sweepLibraryOrphansIfNeeded() {
        guard !didSweepLibraryOrphans else { return }
        didSweepLibraryOrphans = true
        let extractor = collectionCoverExtractor
        Task { [weak self] in
            // コレクション表紙の元画像は、CollectionCoverExtractor の下ごしらえが分離の移行で複製を作るので、**その後で**掃除すること
            // (移行は複製をメインの外で作る ―― 2026-12-17 から。済むのを待つ)。
            await extractor.waitUntilPrepared()
            guard let self else { return }
            // 行の無いカバー画像(前回の起動が落ちた・ストアを作り直した等)を起動時に1度だけ掃除する。
            self.collectionStore.sweepOrphanedCovers()
            self.layoutStore.sweepOrphanedShelfCoverImages()
            // 焼いた札の絵も同じく(こちらは容量の刈り込みも兼ねる)。
            self.collectionStore.sweepOrphanedTileImages()
        }
    }

    /// パスだけで覚えているフォルダの設定(FolderSettingBookmarks の型コメント)。
    private func folderSettingPaths() -> Set<String> {
        var paths = Set(secretFolderStore.folders.map(PlaceKey.trimmingTrailingSlashes))
        paths.formUnion(smartLibraryStore.folders.map(\.path))
        paths.formUnion(favoriteLocations.items.map(\.path))
        paths.formUnion(collectionStore.autoFolderTargets().map { PlaceKey.trimmingTrailingSlashes($0.folder.path) })
        paths.formUnion(fixedExportFolders.compactMap { $0.lastFolderPath().map(PlaceKey.trimmingTrailingSlashes) })
        return paths
    }

    /// 書き出しの固定の保存先(形式ごと)。
    private var fixedExportFolders: [LastUsedFolderMemory] {
        BookExportFormat.allCases.map { .fixedExportFolder($0, defaults: dependencies.defaults) }
    }

    var folderSettingFollowTask: Task<Void, Never>?

    private func scheduleFolderSettingFollow() {
        guard folderSettingBookmarks != nil, folderSettingFollowTask == nil else { return }
        folderSettingFollowTask = Task { [weak self] in
            await self?.followFolderSettingsMovedOutsideTheApp()
            self?.folderSettingFollowTask = nil
        }
    }

    /// アプリの外で動いたフォルダの設定を、アプリの中での移動と同じ付け替えに通す。その中の本の保存データも同じ組で付け替える
    /// (開いている本は見送る。receiveFoundMoves)。最後に控えを今の設定に合わせる。
    func followFolderSettingsMovedOutsideTheApp() async {
        guard let bookmarks = folderSettingBookmarks else { return }
        let moved = await bookmarks.movedFolders()
        await receiveFoundMoves(moved).done?.value
        await bookmarks.sync()
    }

    /// メタデータ生成の「行の無い本は記録どおりの場所にあるか」(`MetadataGenerator` の `probe`)。応答しなかった本は答えに入れない。
    static func probeExistence(_ probes: [BookExistenceProbe]) async -> [String: Bool] {
        Dictionary(await BookExistenceProbe.check(probes) { $0.evaluateAtRecordedPath($1, access: $2) == .exists }.map { ($0.bookID, $0.value) },
                   uniquingKeysWith: { $1 })
    }

    /// 窓口 C の知らせ(`FoundMoves`)の受け手。見つけた所(コレクションの実在確認・起動後の掃き出し・フォルダの設定の控え・メタデータの
    /// 編集ウインドウ・本を開いたとき)はどれもこれへ渡す。テストでは繋がない(`dependencies.changeCenter` が nil の組み立てでは、コレクションへ渡さない)。
    var foundMoves: FoundMoves {
        FoundMoves { [weak self] relocations in self?.receiveFoundMoves(relocations) ?? .init() }
    }

    /// パスだけで覚えているものを、動いた先へ付け替える。アプリの中の移動(`fileSystemChangeSubscription`)と外で見つけた移動
    /// (`receiveFoundMoves`)の**どちらもここを通る**(2026-12-27。以前は並びが 2 本あり、外の移動ではよく使う項目・自動リネームの
    /// 除外・フォルダのアクセス権が付いていかなかった)。フォルダを覚える設定を足したら、ここと `folderSettingPaths` へ足す。
    ///
    /// 手がかりの記録(窓口 C)は、どの設定のものも**ここで 1 度に**付け替える(2026-12-28。以前は設定ごとに同じ組を当て、番号の振り直しで
    /// 別のフォルダの手がかりと混ざった。`ItemRecords.rekey`)。
    /// - Parameter books: 前回の本と、いっしょに動かす記録に当てる変更(外で見つけた移動では、開いている本を除いたもの)。
    /// - Returns: 動かした記録(続く本の付け替えに渡す)。
    private func relocateSettings(using change: FileSystemChange, books: FileSystemChange, foundOutside: Bool = false) -> Set<RecordID> {
        let relocator = change.relocator()
        // 自動リネームの対象も、よく使う項目と一緒に付いていく(元の場所に残すと「よく使う項目の外」になって止まる)。名前を自動で変える機能
        // なので、外で見つけた移動では確認の印を外して、変わる項目があれば尋ねる(docs/15)。
        var moves = autoRenameStore.relocateTargets(using: change, foundOutside: foundOutside)
        moves.merge(LastActiveBookStore.relocate(using: books, defaults: dependencies.defaults)) { first, _ in first }
        for path in folderSettingPaths() {
            if let moved = relocator.relocatedPath(for: path), moved != path { moves[path] = moved }
        }
        // いっしょに動かす記録は `books` から引く ―― 見送る本(開いている本)の記録は、保存データと一緒に元の場所に残す。
        let settled = metadataStore.records.rekey(moves, using: books.includingTrash)
        for memory in LastUsedFolderMemory.panelFolders { memory.relocate(using: relocator) }
        // 固定の保存先は環境設定に出ているので、動いたら描き直させる(設定の値そのものは `AppPreferences` が持たない)。
        if !fixedExportFolders.filter({ $0.relocate(using: relocator) }).isEmpty { preferences.objectWillChange.send() }
        dependencies.defaults.relocatePath(forKey: FileBrowserState.lastFolderPathKey, using: relocator)
        autoRenameLog.relocate(using: relocator)
        // 控えは設定より先に(今の設定 ―― 古いパス ―― から引く。FolderSettingBookmarks.relocate)。
        folderSettingBookmarks?.relocate(using: change)
        favoriteLocations.relocate(using: change)
        smartLibraryStore.relocate(using: change)
        secretFolderStore.relocate(using: change)
        autoRenameStore.relocateExcludedPaths(using: change)
        folderAccess.handleFileSystemChange(change)
        // 監視するフォルダは走査のときに張り直すので、付け替えたら走査を頼む。
        if collectionStore.relocateAutoFolders(using: change) { collectionAutoFolderScanner.scheduleScan() }
        // スマートライブラリの前の走査結果も捨てる(古いパスのまま組み直して、付け替えた本の古いパスへ行を書き直さないように。
        // 2026-09-22 の監査)。
        smartLibraryCatalog.handleFileSystemChange(change)
        return settled
    }

    /// アプリの外で名前を変えた・移した項目を、アプリの中での移動と同じ付け替えに通す。
    /// - フォルダの設定(`relocateSettings`)は、見つけたものをすべて付け替える(以前のフォルダの設定の追従と同じ。本だけの知らせで変わるのは、本でもあるフォルダ・本の中のフォルダの設定だけ)。
    /// - 本の保存データは、開いている本を見送り(試したことにもしない。閉じた後の実在確認で付け替える。ExternalMoveSweeper.excludingOpenBooks)、
    ///   同じ本はこの起動の間に 1 度だけ試す(新しいパスに行があって付け替わらないストアがあると、実在確認のたびに同じ付け替えを繰り返すため)。
    @discardableResult
    func receiveFoundMoves(_ relocations: [FileSystemChange.Relocation]) -> FoundMoves.Outcome {
        guard !relocations.isEmpty else { return .init() }
        let allowed = ExternalMoveSweeper.excludingOpenBooks(relocations, openBookIDs: ViewerViewModel.openBookIDs)
        let fresh = allowed.filter { outsideMoveAttempted.insert($0.from.path).inserted }
        let change = FileSystemChange.foundOutsideTheApp(fresh)
        let settled = relocateSettings(using: .foundOutsideTheApp(relocations), books: change, foundOutside: true)
        guard !fresh.isEmpty else { return .init() }
        return .init(accepted: Set(fresh.map(\.from.path)), done: bookRecordRelocator.apply(change, settled: settled))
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
    private let bumpRequest = CoalescedWork()

    init(observing stores: AppStores) {
        for publisher in stores.allObjectWillChangePublishers {
            publisher
                .sink { [weak self] _ in
                    // 全ストアが@MainActorなので発火は常にメインスレッド
                    // (違反していればここで即座に落ちて気付ける)。
                    if let self {
                        // objectWillChangeは値が変わる**前**に飛ぶため、1ランループ跨いでから進める。
                        // これでbodyの再評価は必ず変更後の値を読み、かつ同じターン内の複数ストアの発火が
                        // 1回の再評価にまとまる。
                        bumpRequest.schedule { [weak self] in
                            MenuBarMenuGate.shared.run("MenuBarMenuRefresher.revision") {
                                self?.revision &+= 1
                            }
                        }
                    }
                }
                .store(in: &subscriptions)
        }
    }
}

extension AppStores {
    /// 保存データの書き出し・読み込みが触る持ち主。
    var savedData: LibraryImportExportService.Stores {
        LibraryImportExportService.Stores(
            bookmarks: bookmarkStore, layouts: layoutStore, metadata: metadataStore, metadataRules: metadataRulesStore,
            collections: collectionStore, records: records, smartLibrary: smartLibraryStore,
            favoriteLocations: favoriteLocations, autoRename: autoRenameStore,
            preferences: preferences, keyBindings: keyBindingStore, secretFolders: secretFolderStore
        )
    }
}
