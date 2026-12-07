import AppKit
import Combine
import Foundation
import os
import QooMetaKit
import SwiftData

/// スマートライブラリに並べる本の一覧を集める役(アプリで 1 つ。AppStores)。2026-09-21。
///
/// 対象は**スマートライブラリに登録した対象フォルダ(`SmartLibraryStore.folders`)の中の本だけ**(2026-09-22、利用者の指示)。
/// 最初はライブラリの本とファイルブラウザの「よく使う項目」の中の本も混ぜていたが、ライブラリとファイルブラウザは環境設定で
/// 個別に OFF にできるので、その中身がここへ漏れ出さないように切り分けた。フォルダの中は `SmartLibraryScanner` で探す
/// (FileIO の上)。
///
/// **スマートライブラリは読むだけ**(2026-09-22、利用者の方針。docs/plans/metadata-generator-plan.md): 探した本の一覧を
/// 記録し(`MetadataCorpusStore` ―― メタデータ生成の母体)、並べるメタデータは DB の値(メタデータ生成が書いたもの)。行が
/// まだ無い本だけ、メタデータ生成の読みをつなぎに使う。以前はここでも qooMeta の索引を持って読み、DB へ書いていた
/// (メタデータの編集ウインドウと見比べる本の範囲が違い、読みが食い違った)。読書位置も集めた時点の値を持つ(並べ替え・絞り込みの
/// 間はディスクにも DB にも触れない)。
///
/// ■ 速さ(2026-09-22、利用者の要望。2,439 冊を実測: フォルダを探す 0.16 秒)
/// **前回の一覧を保存しておき、画面を出したらまずそれを出す**(`cacheURL`。起動直後は読み直しが終わるまで前回の中身が
/// 見え、終わったら差し替わる)。対象フォルダが変わっていれば使わない。
///
/// ■ 環境設定でスマートライブラリを OFF にしたとき(`setFeatureEnabled`。2026-09-22 の監査)
/// 画面が消えるので新しい集め直しは始まらないが、それだけでは足りなかった: 走っている最中の集め直し(フォルダの探索・
/// 保存)が最後まで走り、集めた一覧・探した結果がメモリに残り、保存した一覧の読み込みも後から
/// 一覧を出した。OFF にしたら**全部取り消して手放す**(世代を進め、await の後で世代を見る)。入り口(`activate`・
/// アプリ自身のファイル操作の知らせ)も OFF の間は何もしない。保存した一覧・対象フォルダ・スマートコレクション・記録した本の一覧
/// (メタデータ生成の母体。OFF の間もメタデータの対象は変わらない)は
/// 消さない(ON へ戻せば、画面を出したときに今までどおり集める)。止めないのは対象フォルダの付け替え
/// (`SmartLibraryStore.relocate` ―― 保存したパスを正しく保つ仕事)だけ。
///
/// ■ いつ集め直すか
/// 画面(スマートライブラリのペイン)が出ている間だけ(`activate` / `deactivate`)。出ている間は、メタデータ・対象フォルダ・
/// 規則が変わったら少し待ってから集め直す。フォルダの中を探すのは、対象フォルダが変わったとき・アプリ自身がその中の
/// ファイルを動かしたとき・利用者が「本を探し直す」を押したときだけ(ネットワークのボリュームでは遅いので、
/// メタデータが変わっただけで探し直さない)。
@MainActor
final class SmartLibraryCatalog: ObservableObject {
    @Published private(set) var books: [SmartBook] = []
    /// 集めている最中か。
    @Published private(set) var isLoading = false
    /// 「タグを更新」で読み直している最中(`refreshTags`)。
    @Published private(set) var isRefreshingTags = false
    /// 一度でも集め終えたか。**まだ集めていない(空)と、集めたが 1 冊も無い(空)を画面が見分けるため**(2026-09-22、
    /// 利用者の指摘: 起動直後に「表示する本がありません」が一瞬出た。集め始める前のコマでは isLoading もまだ false だった)。
    @Published private(set) var hasLoaded = false
    /// フォルダを探すのを上限で打ち切ったか。
    @Published private(set) var isTruncated = false
    /// 中身が変わるたびに進む番号(画面の作り置きを作り直す鍵)。
    @Published private(set) var revision = 0

    private let metadataStore: BookMetadataStore
    private let store: SmartLibraryStore
    private let rulesStore: MetadataRulesStore
    /// 読書位置の窓口(進み具合・読み終えたか。2026-12-08、段 2 ―― 以前は共有の `ModelContext` から全件を直に読んでいた。表 D の D-14)。
    private let readingStates: ReadingStateStore
    /// 前回の一覧の保存先(型コメント「速さ」の 1)。nil なら保存しない(テスト)。
    private let cacheURL: URL?

    /// 探した本の一覧を記録する先(メタデータ生成の母体。nil ならしない ―― テスト)。
    private let corpusStore: MetadataCorpusStore?
    /// 行がまだ無い本の読みを借りる相手(メタデータ生成)。
    private weak var generator: MetadataGenerator?
    /// 保存した前回の一覧を読んでいる最中か(2 度読まない)。
    private var isRestoringCache = false
    /// 環境設定「スマートライブラリを有効にする」(型コメント)。
    private(set) var isFeatureEnabled = true

    /// 画面に出ている数(ウインドウごと)。0 なら何もしない。
    private var activeCount = 0
    /// そのうち、記録の残るウインドウ(シークレットウインドウでない)の数。0 の間は並べた本をディスクに残さない ―― 母体の記録
    /// (`recordSmartLibraryScan`。ビューアの登録が `skipsPersistence` で止まるのと同じ。2026-09-22 の 2 回目の監査の 8)も、
    /// 前回の一覧(`saveCache`。2026-11-03、それまでは判定が無く、シークレットウインドウだけでも `catalog.json` を書いていた)も。
    /// 読むのは止めない(シークレットウインドウにも前回の一覧を先に出す。絵のディスクキャッシュと同じ扱い)。
    private var persistingCount = 0
    private var subscriptions: Set<AnyCancellable> = []
    private var pending: Task<Void, Never>?
    private var building: Task<Void, Never>?
    /// 最後にフォルダを探した結果(探す場所ごと)。探す場所が同じなら使い回す。
    ///
    /// 捨てる(探し直しを頼む)ときは `invalidateScan()` を通す。**探し終えた結果は、その集め直しが後の集め直しに取り消されても
    /// 覚える**(2026-09-27 の監査): 以前は取り消された集め直しが探し終えた結果を捨て、後の集め直しがもう一度探していた。探すのは
    /// ネットワーク上のフォルダでは数十秒かかり、メタデータの更新の知らせ(400ms ごとにまとめる)が続く間は、探し終えることが無かった。
    /// **覚えるのは探し終えた結果だけ**(2026-10-25 の機能の ON/OFF の監査): 探すのは集め直しとは別の仕事(`scanning`)にし、
    /// 集め直しを取り消しても止めない。それまでは集め直しの取り消しが FileIO を通って探索まで届き(`FileIO.perform` は取り消しを
    /// 中へ伝える)、途中で戻った一覧 ―― 探し終えた起点の本だけ、探していた起点の本は無し ―― を探し終えた結果として覚え、
    /// 次の集め直しがそのまま並べ、corpus.json・catalog.json にも書いていた。
    private var scanned: (roots: [String], result: SmartLibraryScanner.Result)?
    /// `scanned` を捨てるたびに進める番号。探している間に探し直しを頼まれたら、その探した結果は覚えない(古い)。
    private var scanEpoch = 0
    /// 探している最中の探索(`scan(roots:)`)。同じ場所・同じ `scanEpoch` を頼んだ集め直しは、新しく探さずにこれを待つ。
    private var scanning: (roots: [String], epoch: Int, task: Task<SmartLibraryScanner.Result?, Never>)?
    /// 「タグを更新」の読み直し(`refreshTags`)。
    private var tagRefresh: Task<Void, Never>?
    /// 「タグを更新」の読み方(**テストのための口**: 応答しない共有の代わりに待たせる)。
    var tagRefreshReader: @Sendable (inout [SmartLibraryScanner.ScannedBook]) -> Void = { SmartLibraryScanner.readTags(of: &$0) }

    private func invalidateScan() {
        scanned = nil
        scanEpoch &+= 1
        // 探している最中のものは古い(探し直し・ボリュームの着脱・機能 OFF)。止める ―― 取り消しは FileIO を通って探索の中へ届く。
        scanning?.task.cancel()
        scanning = nil
        // 読み直している本の一覧も古い(結果は `scanEpoch` を見て捨てる)。**ボタンはここで戻す**: 取り消しが届いても、応答しない共有の
        // `getxattr` が返るまで読み直しは終わらず、その間「タグを更新」が押せないままになる。
        tagRefresh?.cancel()
        tagRefresh = nil
        isRefreshingTags = false
    }

    /// `roots` を探し、探し終えたら `scanned` に覚える。同じ場所を探している最中ならそれを待つ。途中で止められたら nil
    /// (`scanned` の型コメント。途中までの一覧は誰にも渡さない)。
    ///
    /// 待っている集め直しが取り消されても探索は止まらない(`Task.value` を待つことは、待たれる仕事を取り消さない)。
    private func scan(roots: [String]) async -> SmartLibraryScanner.Result? {
        let epoch = scanEpoch
        if let scanning, scanning.roots == roots, scanning.epoch == epoch { return await scanning.task.value }
        scanning?.task.cancel()
        let task = Task<SmartLibraryScanner.Result?, Never> { [weak self] in
            let result = await FileIO.perform { () -> SmartLibraryScanner.Result? in
                let result = SmartLibraryScanner.scan(roots: roots)
                // 探索は取り消されると途中で戻る(探し終えた起点の本だけを返す)。そうなった回は結果ごと捨てる。
                return Cancellation.isRequestedInCurrentScope ? nil : result
            }
            guard let self, let result, epoch == self.scanEpoch else { return nil }
            if roots == self.scanRoots() { self.scanned = (roots, result) }
            if self.scanning?.epoch == epoch, self.scanning?.roots == roots { self.scanning = nil }
            return result
        }
        scanning = (roots, epoch, task)
        return await task.value
    }
    private var generation = 0
    /// 保存した前回の一覧の読み込みが古くなったかの番号(`restoreCacheIfNeeded`)。機能を OFF にしたときだけ進める。
    ///
    /// **集め直しの `generation` と分ける**(2026-09-26、実機の確認で判明): 読み込みは `activate` で集め直しの予約と同時に始まり、
    /// 集め直しは最初に `generation += 1` する。読み込みは画面の外でファイルを読むので、読み終える前に必ず番号が進み、`generation`
    /// と比べていた間(2026-09-22 に作ってから)は読んだ一覧を毎回捨てていた ―― 前回の一覧を先に出すことが一度も効かず、
    /// 最初の集め直しで同じ `catalog.json` を書き直してもいた。対象フォルダが変わったかは、読み終えたときに今の対象フォルダと
    /// 比べ直す。集め直しが先に終わっていれば `hasLoaded` で捨てる(集め直した一覧のほうが新しい)。
    private var restoreEpoch = 0

    init(metadataStore: BookMetadataStore, store: SmartLibraryStore, rulesStore: MetadataRulesStore,
         readingStates: ReadingStateStore, cacheURL: URL? = nil, corpusStore: MetadataCorpusStore? = nil,
         generator: MetadataGenerator? = nil) {
        self.corpusStore = corpusStore
        self.generator = generator
        self.metadataStore = metadataStore
        self.store = store
        self.rulesStore = rulesStore
        self.readingStates = readingStates
        self.cacheURL = cacheURL
        // ボリュームを付けた・外したら、前に探した結果は捨てる(2026-09-22 の監査。以前は捨てず、外付けが無いときに探した空の結果が
        // 付けた後も残った)。画面が出ていなくても捨てる。
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            // 知らせを出すスレッドは文書に無いので、メインで受ける(ほかの購読と同じ。assumeIsolated がメインの外でトラップしない
            // ように。2026-09-23 の 3 回目の監査の低)。
            workspace.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.handleVolumeChange() } }
                .store(in: &volumeSubscriptions)
        }
    }

    private var volumeSubscriptions: Set<AnyCancellable> = []

    private func handleVolumeChange() {
        guard isFeatureEnabled else { return }
        invalidateScan()
        if activeCount > 0 { scheduleRebuild(rescan: true, delay: .milliseconds(400)) }
    }

    /// フォルダの許可が裏の解決で開いた(FolderAccessStore.accessGained。AppStores が呼ぶ)。
    ///
    /// ネットワークボリュームの上の許可は起動時に裏で解決する(2026-09-27、表示の切り替えの監査の 11)ので、その前に集めた結果は
    /// その対象フォルダを読めずに空になっている。ボリュームを付けたときと同じく、前の結果を捨てて集め直す。
    func handleFolderAccessGained() {
        handleVolumeChange()
    }

    /// 既定の保存先(Application Support の中)。**Caches には置かない** ―― 空きが足りないと macOS が消し、その回は保存した
    /// 一覧が無いまま探すことになる(ネットワークの対象フォルダでは長く待たされる)。消えても次に集めれば作り直される写し。
    static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SmartLibrary", isDirectory: true)
            .appendingPathComponent("catalog.json")
    }

    /// 以前の保存先(Caches。2026-09-22 の 1 日だけ)。残っていれば消す。起動時に呼ばれるので、消すのは FileIO の上で
    /// (2026-10-11 の規約監査)。
    static func removeLegacyCache() {
        guard let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SmartLibrary", isDirectory: true) else { return }
        Task { await FileIO.perform(qos: .utility) { _ = try? FileManager.default.removeItem(at: url) } }
    }

    /// 環境設定「スマートライブラリを有効にする」(型コメント「OFF にしたとき」)。
    func setFeatureEnabled(_ isEnabled: Bool) {
        guard isEnabled != isFeatureEnabled else { return }
        isFeatureEnabled = isEnabled
        guard !isEnabled else { return }
        generation += 1
        restoreEpoch += 1
        subscriptions.removeAll()
        pending?.cancel()
        pending = nil
        building?.cancel()
        building = nil
        invalidateScan()
        lastSavedCache = nil
        books = []
        isTruncated = false
        isLoading = false
        hasLoaded = false
        revision += 1
    }

    // MARK: - 画面が出ている間だけ

    /// - Parameter persistsMetadata: 記録の残るウインドウか(シークレットウインドウなら false。`persistingCount`)。
    func activate(persistsMetadata: Bool = true) {
        guard isFeatureEnabled else { return }
        if persistsMetadata { persistingCount += 1 }
        activeCount += 1
        guard activeCount == 1 else {
            // シークレットウインドウだけで出していたところへ、記録の残るウインドウが来た。ここで集め直さないと、次に何か変わるまで
            // 記録も前回の一覧の保存も起きない(探した結果があれば探し直さず、中身が同じなら画面も変わらない)。
            if persistsMetadata, persistingCount == 1 { scheduleRebuild(rescan: false, delay: .zero) }
            return
        }
        subscribe()
        // 集め直しは次のコマで始まるので、「集めている最中」はここで立てておく(その間を空の一覧として描かない)。
        isLoading = true
        restoreCacheIfNeeded()
        scheduleRebuild(rescan: false, delay: .zero)
    }

    /// 画面ごとの印(`activate(client:persistsMetadata:)`)。同じ画面が 2 度付けても 1 回と数え、外すのも 1 回だけ。
    private var activeClients: [ObjectIdentifier: Bool] = [:]

    /// 画面(`client`。ウインドウごとの SmartLibraryViewState)が出た。`activate` と同じだが、同じ画面の付け外しが重なっても
    /// 数を狂わせない(2026-09-25 の監査。ウインドウを閉じたときに onDisappear が来ないことがあり、ContentView の willClose からも
    /// 外すため ―― 外し損ねると、画面が無いのにメタデータの変更・ボリュームの着脱のたびに集め直し続けた)。
    func activate(client: AnyObject, persistsMetadata: Bool) {
        let id = ObjectIdentifier(client)
        guard isFeatureEnabled, activeClients[id] == nil else { return }
        activeClients[id] = persistsMetadata
        activate(persistsMetadata: persistsMetadata)
    }

    /// 画面(`client`)が消えた。付けていなければ何もしない。
    func deactivate(client: AnyObject) {
        guard let persistsMetadata = activeClients.removeValue(forKey: ObjectIdentifier(client)) else { return }
        deactivate(persistsMetadata: persistsMetadata)
    }

    func deactivate(persistsMetadata: Bool = true) {
        if persistsMetadata { persistingCount = max(0, persistingCount - 1) }
        activeCount = max(0, activeCount - 1)
        guard activeCount == 0 else { return }
        subscriptions.removeAll()
        pending?.cancel()
        pending = nil
        // 始まる前に取り消した集め直しは「最中」を下ろす人がいない。
        if building == nil { isLoading = false }
    }

    /// 「読み直す」(フォルダの中も探し直す)。
    func reload() {
        invalidateScan()
        scheduleRebuild(rescan: true, delay: .zero)
    }

    /// 「タグを更新」。探した本のタグだけ読み直して並べ直す(フォルダの中は探し直さない)。
    ///
    /// **タグは自動では更新しない**(2026-11-03、利用者の決定): タグを変えても mtime は動かず、一覧はアプリの外の変化では探し直さないので、
    /// Finder で変えたタグも、インスペクタで変えたタグも、このボタンか探し直すまで絞り込みに届かない。
    /// - Returns: 読み終えて並べ直しを頼むまでの Task(テストが待つ)。
    @discardableResult
    func refreshTags() -> Task<Void, Never>? {
        guard isFeatureEnabled, !isRefreshingTags else { return nil }
        let roots = scanRoots()
        guard let known = scanned, known.roots == roots else {
            // まだ探していない(探せばタグも読む)。
            reload()
            return nil
        }
        isRefreshingTags = true
        let epoch = scanEpoch
        let books = known.result.books
        let reader = tagRefreshReader
        let task = Task { [weak self] in
            let updated = await FileIO.perform { () -> [SmartLibraryScanner.ScannedBook]? in
                var books = books
                reader(&books)
                return Cancellation.isRequestedInCurrentScope ? nil : books
            }
            // 読んでいる間に探し直しを頼まれた・機能を切られたら捨てる(探し直せばタグも読む)。旗は `invalidateScan` が戻してあり、
            // ここで触ると、後から始めた読み直しの旗を落とす。
            guard let self, epoch == self.scanEpoch else { return }
            self.isRefreshingTags = false
            self.tagRefresh = nil
            guard let updated, !Task.isCancelled, var current = self.scanned, current.roots == roots else { return }
            current.result.books = updated
            self.scanned = current
            // 待たせずに世代を進める(走っている集め直しが、古いタグの結果を `scanned` へ書き戻さないように)。
            self.pending?.cancel()
            self.rebuild()
        }
        tagRefresh = task
        return task
    }

    /// アプリ自身がファイルを動かした(AppStores.handleFileSystemChange から)。探している場所の中なら探し直す。
    func handleFileSystemChange(_ change: FileSystemChange) {
        guard isFeatureEnabled, activeCount > 0 || scanned != nil else { return }
        let roots = scanRoots()
        let touched = change.affectedFolderPaths.contains { folder in
            roots.contains { MountTable.path(folder, isAtOrUnder: $0) }
        }
        guard touched else { return }
        invalidateScan()
        if activeCount > 0 { scheduleRebuild(rescan: true, delay: .milliseconds(300)) }
    }

    private func subscribe() {
        let rebuild: (Bool) -> Void = { [weak self] rescan in
            self?.scheduleRebuild(rescan: rescan, delay: .milliseconds(400))
        }
        metadataStore.$revision.dropFirst().sink { _ in rebuild(false) }.store(in: &subscriptions)
        store.$folders.dropFirst().removeDuplicates().sink { _ in rebuild(true) }.store(in: &subscriptions)
        // メタデータ生成が読み終えた(行がまだ無い本の読みが変わる。値は DB へ書かれ、上の `revision` でも届く)。
        generator?.updates.sink { _ in rebuild(false) }.store(in: &subscriptions)
        // シークレットフォルダが変わった(探し直さずに絞り直す。rebuild の中)。知らせはアプリに 1 つのストアのものだけを受ける
        // (テストが作ったストアの知らせで動かない)。
        NotificationCenter.default.publisher(for: SecretFolderStore.didChange)
            .filter { ($0.object as? SecretFolderStore)?.isAppWideStore == true }
            .sink { _ in rebuild(false) }
            .store(in: &subscriptions)
        // 読書位置は通知が無い。本を開くとホームのペインは消え(deactivate)、戻ると出る(activate)ので、そこで読み直される。
    }

    private func scheduleRebuild(rescan: Bool, delay: Duration) {
        guard isFeatureEnabled else { return }
        if rescan { invalidateScan() }
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    // MARK: - 集める

    /// フォルダを探す起点(対象フォルダ)。
    private func scanRoots() -> [String] {
        store.folders.map(\.path)
    }

    /// 本を集め直す(メインで集められるもの → 画面の外でフォルダを探す → qooMeta で変わった本だけ読む → 入れ替える)。
    ///
    /// **1 本ずつ順に**: 前の集め直しは取り消したうえで終わりを待つ(索引と「最後に渡した本」をいつも揃えておくため。
    /// 取り消された `apply` は索引を呼ぶ前のまま残すので、待つのは一瞬)。
    private func rebuild() {
        generation += 1
        let generation = generation
        let previous = building
        previous?.cancel()
        isLoading = true
        let roots = scanRoots()
        building = Task { [weak self] in
            await previous?.value
            // 前の集め直しが探し終えていれば、その結果を使う(前の集め直しを待ってから読む。scanned のコメント)。
            guard !Task.isCancelled, let epoch = self?.scanEpoch else { return }
            let cachedScan = self?.scanned.flatMap { $0.roots == roots ? $0.result : nil }
            // 1. フォルダの中の本(同じ場所なら前の結果を使う)。
            var scan = cachedScan ?? SmartLibraryScanner.Result()
            if cachedScan == nil, !roots.isEmpty {
                // 探し終えた結果は `scan(roots:)` が覚える(この集め直しが取り消されても)。途中で止められたら(探し直し・機能 OFF)
                // 並べない ―― 止めた側が次の集め直しを頼んでいる。
                guard let found = await self?.scan(roots: roots) else { return }
                scan = found
            }
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            // DB の値はここで集める(2026-10-25 のリークの点検)。以前は Task を作る前に集めて閉包に持たせていた。前の集め直しは
            // 取り消されても探索(`scan(roots:)`)を待ち続けるので、ネットワーク上の対象フォルダを探している間にメタデータの変更が
            // 続くと、集め直しの連鎖(各々が `previous` を持つ)ごとに全行・全読書状態の写しが 1 つずつ探し終えるまで残った。
            // 待った後なら、取り消された回は集めずに抜ける。
            let snapshot = self.gatherOnMain()
            // シークレットフォルダの本は並べない・記録しない・保存しない(catalog.json と corpus.json は本のパスを持つ。
            // SecretFolderStore)。探した結果(`scanned`)には残し、一覧が変わったら探し直さずにここで絞り直す。
            let unfilteredScan = scan
            let secretFolders = SecretFolderStore.currentAppWideMatcher
            if !secretFolders.isEmpty {
                scan.books.removeAll { secretFolders.contains(path: $0.path) }
            }
            // 2. 探した本の一覧を記録する(メタデータを作るのはメタデータ生成。記録の残るウインドウが出ている間だけ ――
            //    シークレットウインドウだけで出した本は記録しない。`persistingCount`)。
            if self.persistingCount > 0 {
                self.corpusStore?.recordSmartLibraryScan(roots: roots, bookIDs: scan.books.map(\.path),
                                                         isTruncated: scan.isTruncated)
            }
            // 3. 組み立てる(画面の外で)。メタデータは DB の値(メタデータ生成が書く)。行がまだ無い本はメタデータ生成の読み。
            let proposals = self.generatorProposals(scan: scan)
            let books = await Task.detached(priority: .userInitiated) {
                Self.assemble(snapshot: snapshot, scan: scan, proposals: proposals)
            }.value
            guard !Task.isCancelled, generation == self.generation else { return }
            // 組み立てている間に探し直しを頼まれていたら、古い結果で上書きしない(頼まれた探し直しが前の結果を使ってしまう)。
            // 覚えるのは絞る前の結果。絞った結果を覚えると、シークレットフォルダから外した本が探し直すまで戻らない。
            if epoch == self.scanEpoch { self.scanned = (roots, unfilteredScan) }
            // 集め直した一覧が今出しているものと同じなら、差し替えも `revision` も進めない(2026-09-25 の監査)。`revision` は
            // ペインを出している全ウインドウの絞り込み・並べ替え・棚ごとの冊数の数え直し(SmartLibraryViewState.update)を呼ぶ。
            // メタデータの行が変わるたび(対象フォルダの外の本でも)・メタデータ生成が読み終えるたび・ホームへ戻るたびに
            // 集め直すので、ほとんどの回は同じ一覧になる。比べるのは冊数ぶんの一度きり。
            let changed = !self.hasLoaded || books != self.books || scan.isTruncated != self.isTruncated
            if changed {
                self.books = books
                self.isTruncated = scan.isTruncated
            }
            self.isLoading = false
            if !self.hasLoaded { self.hasLoaded = true }
            if changed { self.revision += 1 }
            // 対象フォルダのボリュームが繋がっていない回は保存しない(2026-09-22 の監査。以前は空の一覧で上書きし、次の起動の
            // 先出しも失った)。判定は MountTable だけで、パスには触らない。
            // シークレットウインドウだけで出している間も保存しない(`persistingCount`。後から記録の残るウインドウが来れば `activate` が
            // 集め直して、そこで保存する)。
            let mounts = MountTable.current()
            if self.persistingCount > 0,
               !roots.contains(where: { mounts.isOnAnUnmountedVolume(URL(fileURLWithPath: $0, isDirectory: true)) }) {
                self.saveCache(roots: roots, books: books, isTruncated: scan.isTruncated)
            }
            self.building = nil
        }
    }

    /// メタデータ生成の読み(行がまだ無い本の値のつなぎと、型に合ったかの印。`assemble`)。
    private func generatorProposals(scan: SmartLibraryScanner.Result) -> [String: BookProposal] {
        guard let generator else { return [:] }
        var result: [String: BookProposal] = [:]
        for book in scan.books {
            if let proposal = generator.proposal(for: book.path) { result[book.path] = proposal }
        }
        return result
    }

    // MARK: - 前回の一覧(型コメント「速さ」の 1)

    nonisolated struct CachedCatalog: Codable, Sendable {
        var version = CachedCatalog.currentVersion
        var roots: [String]
        var books: [SmartBook]
        var isTruncated: Bool

        /// 形を変えたら上げる(古い形は読まずに捨てる)。2: 表紙の鍵を足した。
        static let currentVersion = 2
    }

    /// まだ何も並んでいなければ、保存した前回の一覧を読んで先に出す。対象フォルダが変わっていれば使わない。
    /// 本当の集め直しが先に終わっていたら何もしない。
    private func restoreCacheIfNeeded() {
        guard let cacheURL, isFeatureEnabled, !hasLoaded, books.isEmpty, !isRestoringCache else { return }
        isRestoringCache = true
        let roots = scanRoots()
        let epoch = restoreEpoch
        Task { [weak self] in
            // 読み込みと解読は FileIO の上で(CLAUDE.md「ブロックするファイル I/O は FileIO を通す、Task.detached は使わない」。アプリの領域だが決まりに揃えた。2026-10-11 の規約監査)。
            let cached = await FileIO.perform(qos: .userInitiated) { () -> CachedCatalog? in
                guard let data = try? Data(contentsOf: cacheURL),
                      let cached = try? JSONDecoder().decode(CachedCatalog.self, from: data),
                      cached.version == CachedCatalog.currentVersion, cached.roots == roots
                else { return nil }
                return cached
            }
            guard let self else { return }
            self.isRestoringCache = false
            guard let cached, self.isFeatureEnabled, epoch == self.restoreEpoch, cached.roots == self.scanRoots(),
                  !self.hasLoaded, self.books.isEmpty
            else { return }
            // 前回の一覧にシークレットフォルダの本があれば出さない(その後に足したフォルダ。保存し直すのは集め直したとき)。
            let secretFolders = SecretFolderStore.currentAppWideMatcher
            self.books = secretFolders.isEmpty ? cached.books
                : cached.books.filter { !secretFolders.contains(path: $0.id) }
            self.isTruncated = cached.isTruncated
            self.revision += 1
            // 読んだものは保存してあるものそのもの。最初の集め直しが同じ一覧なら書き直さない(2026-09-25 の監査。以前は起動のたびに
            // 最初の集め直しで、全冊ぶんの JSON を同じ中身で書き直していた)。
            self.lastSavedCache = cached
        }
    }

    /// 最後に保存した一覧(同じなら書き直さない)。`books` と同じ配列を指すので、持っていても写しは増えない。
    private var lastSavedCache: CachedCatalog?

    /// 集め終えた一覧を保存する(画面の外で。対象フォルダが無ければ消す)。
    ///
    /// **中身が前に保存したものと同じなら書かない**(2026-09-22 の監査)。集め直しは、メタデータの編集中なら 400 ms 待つごとに
    /// 走り、そのたびに全冊ぶんの JSON(数千冊で数 MB)を書き直していた。
    /// 保存の順番(`saveCache`)。最後に頼まれた保存の番号。
    private nonisolated let saveSequence = OSAllocatedUnfairLock(initialState: 0)
    /// 最後に頼まれた保存(次の保存はこれの後に始める)。
    private var saving: Task<Void, Never>?

    /// 頼まれた保存がすべて終わるまで待つ(**テストのための口**。保存は前のものの後に 1 本ずつ走るので、最後のものを待てば足りる)。
    /// 「書かなかったこと」も、集め直しが一覧を出した時点で保存を頼むかは決まっているので、これを待てば時間で待たずに確かめられる。
    func waitForPendingSaves() async {
        await saving?.value
    }

    private func saveCache(roots: [String], books: [SmartBook], isTruncated: Bool) {
        guard let cacheURL else { return }
        let cached = CachedCatalog(roots: roots, books: books, isTruncated: isTruncated)
        if let lastSavedCache, lastSavedCache.roots == roots, lastSavedCache.isTruncated == isTruncated,
           lastSavedCache.books == books { return }
        // まだ何も保存していない(読み込みより集め直しが先に終わった・読めなかった)回は、ファイルの中身と比べてから書く
        // (2026-09-26。読むのは起動後の最初の 1 回だけで、同じなら数 MB の書き込みを省ける)。
        let comparesWithFile = lastSavedCache == nil
        lastSavedCache = cached
        // **保存は 1 本ずつ、頼まれた順に。後から頼まれた保存があれば、前のものは書かない**(2026-09-27 の監査)。以前はそれぞれが
        // 独立した Task で、最初の保存(ファイルを読んで比べる分だけ遅い)が後の保存より後に終わり、古い一覧で上書きしていた
        // (`lastSavedCache` は新しい一覧なので、一覧が次に変わるまで直らず、次の起動で古い一覧が先に出た)。メタデータを続けて
        // 直している間は、数 MB の符号化が直した回数だけ並んでいた。
        let sequence = saveSequence.withLock { value -> Int in
            value &+= 1
            return value
        }
        let latest = saveSequence
        let previous = saving
        saving = Task.detached(priority: .utility) {
            await previous?.value
            guard latest.withLock({ $0 == sequence }) else { return }
            // 読み書きは FileIO の上で(CLAUDE.md「ブロックするファイル I/O は FileIO を通す、Task.detached は使わない」。アプリの領域だが決まりに揃えた。2026-10-11 の規約監査)。
            await FileIO.perform(qos: .utility) {
                if roots.isEmpty {
                    try? FileManager.default.removeItem(at: cacheURL)
                    return
                }
                if comparesWithFile, let data = try? Data(contentsOf: cacheURL),
                   let saved = try? JSONDecoder().decode(CachedCatalog.self, from: data),
                   saved.version == cached.version, saved.roots == cached.roots, saved.isTruncated == cached.isTruncated,
                   saved.books == cached.books {
                    return
                }
                guard let data = try? JSONEncoder().encode(cached) else { return }
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheURL, options: .atomic)
            }
        }
    }

    /// メインで集める値(SwiftData の行とストアの中身)。画面の外へ渡せる値にしておく。
    nonisolated struct Snapshot: Sendable {
        struct Reading: Sendable {
            let updatedAt: Date
            let progress: Double?
            var isAtLastPage = false
        }
        /// DB のメタデータの行。
        var records: [String: BookMetadataRecord] = [:]
        var readings: [String: Reading] = [:]
    }

    private func gatherOnMain() -> Snapshot {
        var snapshot = Snapshot()
        snapshot.records = metadataStore.allRecords()
        // 本ごとに 1 つ(同じ本の行が 2 つあれば先に見つかった行 ―― 窓口の 1 つの決まり、V6。以前はここだけ新しいほうを選んでいたが、
        // 行は探して無いときだけ作るので 2 つにはならない ―― 仕様 R0 の (i))。
        for state in readingStates.values() {
            let progress = state.recordedPageCount.flatMap { count -> Double? in
                // `lastPageIndex + 1` は整数で足さない: 保存データの JSON から Int.max が入ると、スマートライブラリを出すたびに
                // 溢れて落ちた(2026-10-25 のハング・クラッシュの監査 #7。取り込みでも丸めるようにした)。負の値は 0 に。
                count > 0 ? min(1, (Double(max(state.lastPageIndex, 0)) + 1) / Double(count)) : nil
            }
            if let existing = snapshot.readings[state.bookID], existing.updatedAt >= state.updatedAt { continue }
            snapshot.readings[state.bookID] = .init(updatedAt: state.updatedAt, progress: progress,
                                                    isAtLastPage: state.isAtLastPage)
        }
        return snapshot
    }

    /// 集めた値と qooMeta の提案から本の一覧を作る(画面の外で)。
    nonisolated static func assemble(snapshot: Snapshot, scan: SmartLibraryScanner.Result,
                                     proposals: [String: BookProposal]) -> [SmartBook] {
        var byID: [String: SmartBook] = [:]
        for scanned in scan.books where byID[scanned.path] == nil {
            let name = (scanned.path as NSString).lastPathComponent
            var current = SmartBook(id: scanned.path, fileName: name,
                                    kind: SmartBookKind(fileName: name, isFolder: scanned.isFolder),
                                    metadata: BookMetadataValues(), isRegistered: false)
            current.creationDate = scanned.creationDate
            current.modificationDate = scanned.modificationDate
            current.fileSize = scanned.fileSize
            current.dateAdded = scanned.addedDate ?? scanned.creationDate
            current.thumbnailKey = scanned.thumbnailKey
            current.tags = scanned.tags
            byID[scanned.path] = current
        }
        let ids = byID.keys.sorted()
        var result: [SmartBook] = []
        result.reserveCapacity(ids.count)
        for id in ids {
            guard var current = byID[id] else { continue }
            // メタデータ: 行のある本は DB の値(メタデータ生成が書いたもの。ロックした本は利用者が確定したもの)。行がまだ無い本は
            // メタデータ生成の読み(行ができるまでのつなぎ)。スマートライブラリは読むだけで、DB へは書かない(2026-09-22)。
            if let record = snapshot.records[id] {
                current.metadata = record.values
                current.isRegistered = record.isLocked
            }
            if let proposal = proposals[id] {
                if snapshot.records[id] == nil { current.metadata = BookMetadataValues(proposal.metadata) }
                current.matchedFormat = proposal.reading.formatIndex != nil
            }
            if let reading = snapshot.readings[id] {
                current.lastRead = reading.updatedAt
                current.progress = reading.progress
                current.isAtLastPage = reading.isAtLastPage
            }
            result.append(current)
        }
        return result
    }

    /// 索引を使わずに全冊を読んで組み立てる(テストの口。結果は `rebuild` と同じ)。
    nonisolated static func assemble(snapshot: Snapshot, scan: SmartLibraryScanner.Result, rules: CompiledRules) -> [SmartBook] {
        let inputs = MetadataGenerator.inputs(for: scan.books.map(\.path), records: snapshot.records, reusing: [:], rules: rules)
        let set = proposeSync(inputs.ordered, rules: rules, dictionaries: MetadataRulesStore.dictionaries)
        let proposals = Dictionary(set.proposals.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        return assemble(snapshot: snapshot, scan: scan, proposals: proposals)
    }
}
