import AppKit
import Combine
import Foundation

/// 自動登録フォルダ(`BookCollection.autoFolderPath`)を見に行って、まだ入っていない本を
/// コレクションへ足す(ユーザー要望 2026-09-09)。**同期を選んだコレクション**(`BookCollection.autoFolderSyncs`)では、
/// 中身をそのフォルダの直下の本に合わせる。
///
/// ■ 同期(2026-12-05、利用者の決定。コレクションごとに選ぶ。既定は足すだけ)
/// 既定の**足すだけ**(自動登録)では、フォルダから無くなった本はコレクションに残り、コレクションから外した本は次の走査で
/// また入る。「フォルダと同期させるなら、コレクションの中身とフォルダの中身が一致し続けるのが自然」という利用者の指摘で、
/// 同期を足した。足すだけと同期は違う動きなので、置き換えずに選べるようにしてある(同じ日に一度置き換えてから改めた)。
/// 同期を選んだコレクションでは:
///   ・フォルダに増えた本は入る(足すだけと同じ)
///   ・フォルダの一覧に無い本は外す。フォルダが空でも、フォルダがある限りコレクションは残す
///   ・フォルダそのものが無くなったら、コレクションも削除する
/// 勝手に消える方向の仕事なので、**「読めない」を「無い」と取り違えない**(`CollectionAutoFolderScan.survey`)。外すのは
/// 一覧を最後まで読めたときだけ、削除するのは親フォルダの一覧にそのフォルダが無いと確かめられたときだけ(ボリュームが
/// 繋がっていない・権限が無い・時間切れ・アプリの外で動いただけ、は何もしない)。そのうえで、**間を空けた 2 回**続けて
/// 無かったときにだけ手を下す(上書き保存やコピーのやり直しで、ファイルやフォルダは一瞬無くなる。本は `absenceGrace`、
/// コレクションの削除は `folderGoneGrace`)。削除するのは、**同期を始めてから一覧を読めたことのあるフォルダ**が無くなった
/// ときだけ(`confirmedFolders`)。「在るか」は名前が一覧に在るかで決め、本と判定できたかでは決めない
/// (`CollectionAutoFolderScan.survey`)。同期による削除は取り消し(⌘Z)に載らないので、コレクションを削除したときは知らせる。
/// 名前の変更は同じ本として追う(一覧に同じファイル ―― ファイルノード識別子が同じ ―― が別の名前で居る間は外さない。
/// 行のパスは、存在の確認とアプリの中での移動の付け替えが書き換える)。
///
/// 外すのはコレクションへの登録だけで、その本の保存データ(読書位置・ブックマーク・表紙の指定)には触らない。
/// 同期へ切り替えた時点でフォルダの外の本(手で足したもの)が入っていれば、それも「一覧に無い本」として外れる。設定の面が
/// 切り替える前に冊数を言う(CollectionSettingsPopover)。
///
/// ■ 監視する(2026-09-09に方針変更)
/// 最初は FSEvents を入れず、契機を人の操作(アプリのアクティブ化・画面の表示)だけにしていた。
/// 「見にきたときに走査すれば見え方は同じ」という判断だったが、**ユーザーの要望は「コピーした
/// 瞬間に増えてほしい」**だったので、`FolderChangeWatcher` で実際に監視する形へ変えた。
///
/// 人の操作を契機にする経路は**残してある**。FSEvents はネットワークボリューム(SMB/AFP)では
/// 飛ばず、アプリが止められている間の変更も取りこぼしうるため、監視は「見ている間の即時反映」、
/// 従来の契機は「取りこぼしの回収」という役割分担にする。
///
/// ■ 書き終わっていないファイルを登録しない
/// コピーの途中(まだ書き終わっていない書庫)をその瞬間に登録すると、カバーの抽出が `.failed` の
/// まま固定される(抽出をやり直す契機はカバーの上書きが変わったときだけ ――
/// CollectionCoverExtractor の型コメント参照)。
///
/// 当初は「更新時刻が10秒以内のものは見送る」という一律の待ちにしていたが、**これも撤回した**
/// ―― 即時反映を求められている以上、小さな本まで10秒待たせる理由が無い。代わりに
/// `CollectionAutoFolderScan.isSettled` で「書き込みが止まったか」を見る:
///   ・更新時刻が `quietInterval` より古い → もう書かれていない(同じボリューム内の移動など、
///     元の更新時刻を引き継いだファイルはここで即座に通る)
///   ・そうでなければ、`recheckDelay` を空けた2回の観測で大きさも更新時刻も変わっていない →
///     書き込みが止まった
/// どちらでもないものはその回は見送り、`recheckDelay` 後にもう一度見る。大きな書庫のコピーは
/// 「終わった直後」に入り、小さなファイルは1回の見直し(0.5秒)で入る。
///
/// ■ 棚の判定は増やさない
/// 「そのフォルダに並んでいる本」は ShelfFolderResolver.role(of:order:) の `.shelf(books:)`
/// そのもの ―― **直下だけ**で、ファイルの本と画像を直接持つフォルダが並び順どおりに入る。
/// そのフォルダをドロップしてコレクションを作ったときに入る本と、1冊のずれもなく一致する
/// (CollectionDropClassifier も同じ判定を通っている)。
///
/// ■ アクセス権は FolderAccessStore に一本化する
/// フォルダを列挙してよいか(監視してよいか)は `FolderAccessStore.isPathCovered` にだけ訊く。
/// 覆われていなければ**黙って見送る**(設定の面が「アクセスを許可」を出す。
/// BookCollection.autoFolderPath のコメント参照)。
@MainActor
final class CollectionAutoFolderScanner: ObservableObject {
    private let collectionStore: CollectionStore
    private let coverExtractor: CollectionCoverExtractor
    private let folderAccess: FolderAccessStore
    private let preferences: AppPreferences

    private var isScanning = false
    private var needsAnotherScan = false
    /// まだ書き込みが止まっていないファイルの、直前の観測。次の走査で見比べる。
    private var observations: [URL: CollectionAutoFolderScan.Observation] = [:]
    /// そのファイルをどのコレクションへ入れる途中か(observationsと同じ鍵)。見直し
    /// (recheckPendingFiles)が、フォルダを列挙し直さずにそのファイルだけを見るために持つ。
    private var pendingCollectionIDByURL: [URL: UUID] = [:]
    /// 見送ったファイルを見直すために予約した走査(二重に積まない)。
    private var recheckTask: Task<Void, Never>?
    /// 走っている走査(settleが待つためだけに持つ)。
    private var scanTask: Task<Void, Never>?
    /// 自動登録フォルダ 1 つの走査を待つ上限(応答しない共有で、ほかのコレクションの自動登録まで止めない。R6-6)。
    private static let folderScanLimit: Duration = .seconds(30)
    /// 期限を過ぎてもまだ走っているフォルダの列挙(コレクションの id ごと)。次の走査は新しく出さずにこれを待ち直す(`scheduleScan`)。
    private var runningFolderScans: [FolderScanKey: Task<CollectionAutoFolderScan.FolderResult?, Never>] = [:]
    /// コレクションとフォルダの組(自動登録フォルダを替えたら、前のフォルダの列挙は待ち直さない)。
    private struct FolderScanKey: Hashable {
        let collectionID: UUID
        let folderPath: String
    }
    private var activationObserver: NSObjectProtocol?
    private var volumeObservers: [NSObjectProtocol] = []

    // MARK: 同期(外す・削除する)

    /// アプリの設定の置き場(テストは自分の suite)。**共有の置き場(`.standard`)のままテストの間に動いているか**を見るためだけに
    /// 持つ(finishScan の `touchesSharedDataUnderTests`)。
    private let defaults: UserDefaults
    /// 同期フォルダがアプリの外で動いていないかを確かめるためのブックマーク(パス → ブックマーク。`FolderSettingBookmarks`)。
    /// 無くなったように見えるフォルダが、動いただけなら削除しない(付け替えは AppStores の追従が行う)。
    var relocationBookmark: (String) -> Data? = { _ in nil }
    /// 一覧に無かった本(コレクション → パス → 最初に無かった時刻)。次に見たときも無ければ外す。
    private var absentSince: [UUID: [String: Date]] = [:]
    /// 無くなっていた同期フォルダ(コレクション → 最初に無かった時刻)。次に見たときも無ければコレクションを削除する。
    private var folderMissingSince: [UUID: Date] = [:]
    /// 「次に見る」の予約(猶予の後)。
    private var followUpTask: Task<Void, Never>?
    /// 無いままでなければならない時間(本を外す / コレクションを削除する)。テストは短くする。
    var absenceGrace = CollectionAutoFolderScan.absenceGrace
    var folderGoneGrace = CollectionAutoFolderScan.folderGoneGrace
    /// 同期を始めてから、一覧を読めたことのある同期フォルダ(コレクション → フォルダのパス。`defaults` に置く)。
    ///
    /// **一度も読めていないフォルダが「無い」だけでは、コレクションを削除しない**(2026-12-05 のコードレビュー): 実在しない
    /// フォルダ(ずっと前に消えていた・打ち間違えた・読み込んだ保存データが指していた)のまま同期を ON にした瞬間に、
    /// コレクションが丸ごと消えるのを防ぐ。削除するのは「在ることを見ていたフォルダが、無くなった」ときだけ。
    ///
    /// **ボリュームも覚える**(`confirmedVolumes`。2 回目のコードレビュー): `/Volumes` の外にマウントした共有を外すと、空の
    /// マウント先が残って「親の一覧に名前が無い」になる。削除するのは、無いことを確かめた親が、一覧を読めたときと同じ
    /// ボリュームの上に在るときだけ(どちらかのボリュームが読めなければ削除しない)。
    static let confirmedFoldersKey = "qooViewer.collectionSync.confirmedFolders"
    static let confirmedVolumesKey = "qooViewer.collectionSync.confirmedVolumes"
    private var confirmedFolders: [String: String]
    private var confirmedVolumes: [String: String]
    /// 同期がコレクションを削除したことの知らせ(ホームが下に出す)。取り消し(⌘Z)には載らないので、黙って消さない。
    @Published private(set) var removalNotice: RemovalNotice?
    /// その知らせを、どこかのホームが出したか。本を読んでいる間はホームが畳まれていて誰も出せないので、ホームは現れたときにも
    /// 出していない知らせを出す(WelcomeView。2 回目のコードレビュー: 読んでいる間に消えたコレクションが、何の説明もなく
    /// 無くなっていた)。
    private(set) var isRemovalNoticeShown = true

    func markRemovalNoticeShown() { isRemovalNoticeShown = true }

    struct RemovalNotice: Equatable {
        let id = UUID()
        let message: String
    }
    /// 監視役。**`init`の中では作れない** ―― あそこの`self`はまだ確定しておらず、並行に走る
    /// クロージャへ渡せない(Swift 6 ではエラー)。最初に`scheduleScan()`が呼ばれたときに作る。
    private var watcher: FolderChangeWatcher?
    /// `releaseResources()`を通ったか(**テストのための口**)。通ったあとは監視を作り直さない。
    private var didRelease = false
    /// ライブラリ機能が有効か(環境設定「ライブラリを有効にする」。AppStores.applyLibraryFeature)。OFFの間は走査も監視もしない。
    private(set) var isLibraryFeatureEnabled = true

    /// ライブラリ機能のON/OFF。OFFにしたら**監視(FSEvents)を下ろし**、見直しの予約も捨てる(走っている走査は終わらせるが、
    /// **その結果は登録しない** ―― `finishScan` が捨てる。2026-10-25 の機能の ON/OFF の監査: 以前は OFF の後も、見つけた本の
    /// ブックマークを作ってコレクションへ足していた)。ONへ戻ったらその場で1回走査する。
    func setLibraryFeatureEnabled(_ isEnabled: Bool) {
        guard isEnabled != isLibraryFeatureEnabled else { return }
        isLibraryFeatureEnabled = isEnabled
        if isEnabled {
            scheduleScan()
        } else {
            recheckTask?.cancel()
            recheckTask = nil
            followUpTask?.cancel()
            followUpTask = nil
            // 「続けて 2 回」の 1 回目の控えも捨てる(OFF の間に戻ってきた本を、ON へ戻した直後の 1 回で外さない)。
            absentSince = [:]
            folderMissingSince = [:]
            needsAnotherScan = false
            if let watcher {
                Task { await watcher.watch([]) }
            }
        }
    }

    init(
        collectionStore: CollectionStore,
        coverExtractor: CollectionCoverExtractor,
        folderAccess: FolderAccessStore,
        preferences: AppPreferences,
        defaults: UserDefaults
    ) {
        self.collectionStore = collectionStore
        self.coverExtractor = coverExtractor
        self.folderAccess = folderAccess
        self.preferences = preferences
        self.defaults = defaults
        confirmedFolders = (defaults.dictionary(forKey: Self.confirmedFoldersKey) as? [String: String]) ?? [:]
        confirmedVolumes = (defaults.dictionary(forKey: Self.confirmedVolumesKey) as? [String: String]) ?? [:]

        // 取りこぼしの回収。CollectionStore が実体の存在確認をやり直すのと同じ契機
        // (あちらの init と同じ形)。画面側の契機(ウェルカム画面が出た・コレクションを開いた)は
        // scheduleScan() を直に呼ぶ。
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        volumeObservers = [NSWorkspace.didMountNotification].map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleScan() }
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in volumeObservers {
            workspaceCenter.removeObserver(observer)
        }
    }

    /// このオブジェクトが張った購読と監視を外す(**テストのための口**。CollectionStore.
    /// releaseResources と同じ理由・同じ形)。
    func releaseResources() {
        didRelease = true
        runningFolderScans = [:]
        recheckTask?.cancel()
        recheckTask = nil
        followUpTask?.cancel()
        followUpTask = nil
        watcher?.tearDown()
        watcher = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in volumeObservers {
            workspaceCenter.removeObserver(observer)
        }
        volumeObservers = []
    }

    /// 自動登録フォルダを持つコレクションを全部見に行き、監視の対象も今の顔ぶれへ合わせる。
    /// 走査中に重ねて呼ばれたら、いま走っているぶんが終わってからもう一度だけ走る
    /// (CollectionStore.scheduleExistenceRefresh と同じ形)。
    func scheduleScan() {
        // 解放したあとに届く契機(取り下げる前に飛んでいた監視の知らせ・見直しの予約)では
        // 何もしない。ストアの側が先に片付いていることがある(テストで実測: 解放済みの
        // ModelContext の行に触って落ちた)。
        guard !didRelease else { return }
        // ライブラリ機能がOFFの間は何もしない(アクティブ化・ボリュームの着脱・監視の知らせ、どの契機でも)。
        guard isLibraryFeatureEnabled else { return }
        // 権限が無いフォルダはここで落とす(走査も監視も始めない)。
        let targets = collectionStore.autoFolderTargets()
            .filter { folderAccess.isPathCovered($0.folder) }
        ensureWatcher()
        // 監視するパスの入れ替えは**待たない**。`FSEventStreamCreate`は到達できない共有上の
        // パスを含むと30秒返ってこないことがあり、ここで待つとアプリが固まる
        // (FolderChangeWatcherの型コメント参照)。
        let watchedPaths = Set(targets.map(\.folder.path))
        if let watcher {
            Task { await watcher.watch(watchedPaths) }
        }

        guard !isScanning else {
            needsAnotherScan = true
            return
        }
        guard !targets.isEmpty else {
            observations = [:]
            pendingCollectionIDByURL = [:]
            // 期限を過ぎた列挙も、待ち直す相手がもう無い(下の「今回の対象でなくなった組」と同じ。レビューで指摘)。
            runningFolderScans = [:]
            return
        }

        isScanning = true
        let order = preferences.siblingBookOrder
        // 既に入っている本のパスを先に写し取っておく。大きさと更新時刻を読む(stat)のは
        // まだ入っていない本だけでよく、それをメインアクターの外で済ませるため
        // (finishScanのコメント参照)。
        let knownPathsByID: [UUID: Set<String>] = targets.reduce(into: [:]) { result, target in
            result[target.id] = Set(
                collectionStore.collection(withID: target.id)?.items.map(\.bookID) ?? []
            )
        }
        // [weak self]で受けたselfをawaitをまたぐ前に強参照へ変換する
        // (理由はRecentFilesStore.scheduleRefresh()の同種のコメント参照)。
        // フォルダの列挙はブロッキングする I/O なので FileIO の上で、**フォルダごとに別々に**走らせ、待つのは期限まで
        // (2026-10-06 の応答性の点検 R7・R6-6。以前は全部のフォルダを 1 つの `Task.detached` で順に回し、応答しない共有のフォルダが
        // 1 つあると、協調スレッドプールのスレッドを塞いだうえに、ほかの全部のコレクションの自動登録もそこで止まった)。
        // 期限を過ぎたフォルダの列挙は**捨てずに走らせ続け**(`runningFolderScans`)、次の走査はそれを待ち直す ―― 大きくて遅いが応答は
        // する棚(NAS の数千冊)が期限のたびに最初から読み直され、いつまでも登録されない、を起こさない。同じフォルダの列挙を重ねて
        // 出すこともない(コードレビュー)。
        let scans: [(key: FolderScanKey, task: Task<CollectionAutoFolderScan.FolderResult?, Never>)] = targets.map { target in
            let key = FolderScanKey(collectionID: target.id, folderPath: target.folder.path)
            if let running = runningFolderScans[key] { return (key, running) }
            let known = knownPathsByID[target.id] ?? []
            // 無くなったように見えたときに「動いただけ」かを確かめる材料(relocationBookmark のコメント)。
            let bookmark = relocationBookmark(MountTable.normalized(target.folder.path))
            let task = Task<CollectionAutoFolderScan.FolderResult?, Never> {
                await FileIO.perform(qos: .utility) { () -> CollectionAutoFolderScan.FolderResult? in
                    // 一覧を読めたか・フォルダが無いのかも持ち帰る(同期。型コメント)。足す本が無くても結果は返す。
                    let survey = CollectionAutoFolderScan.survey(
                        of: target.folder, order: order, relocationBookmark: bookmark)
                    let fresh = survey.books.filter { !known.contains($0.path) }
                    return .init(
                        id: target.id, folderPath: target.folder.path, state: survey.state,
                        books: fresh.map {
                            .init(
                                url: $0, snapshot: CollectionAutoFolderScan.snapshot(of: $0),
                                identifier: FileNodeIdentifier.current(for: $0))
                        },
                        observedAt: Date()
                    )
                }
            }
            runningFolderScans[key] = task
            return (key, task)
        }
        // 今回の対象でなくなった組(コレクションを消した・自動登録フォルダを替えた・許可を外した)の列挙は、もう誰も待ち直さない。
        // 控えから外す(2026-10-25 のリークの点検。外す所が無く、遅い共有で期限を過ぎた列挙の結果 ―― まだ登録していない本ごとの
        // URL と大きさ・更新日時 ―― が終了まで残った)。列挙そのものは止められないが、終われば結果ごと手放される。
        let targetedKeys = Set(scans.map(\.key))
        runningFolderScans = runningFolderScans.filter { targetedKeys.contains($0.key) }
        scanTask = Task { [weak self] in
            var found: [CollectionAutoFolderScan.FolderResult] = []
            for scan in scans {
                guard !Task.isCancelled else { break }
                // 期限を過ぎたら今回は飛ばす(列挙は続く。上のコメント)。「本が無かった」(nil)と期限切れを取り違えない。
                let result: CollectionAutoFolderScan.FolderResult?
                do {
                    result = try await FileIO.withDeadline(Self.folderScanLimit) { await scan.task.value }
                } catch {
                    continue
                }
                self?.runningFolderScans[scan.key] = nil
                if let result { found.append(result) }
            }
            guard let self else { return }
            await self.finishScan(found)
        }
    }

    /// 走っている走査と、見送ったファイルの見直し(recheckDelay後の再走査)がすべて終わるまで
    /// 待つ(**テストのための口**。時間ではなく仕事の終わりで待つ。ViewerViewModel.settleと
    /// 同じ考え方)。見直しが次の走査を予約するので、両方が空になるまで繰り返す。
    func settle() async {
        while true {
            if let task = scanTask {
                await task.value
                if scanTask == task { scanTask = nil }
                continue
            }
            if let task = recheckTask {
                await task.value
                continue
            }
            if let task = followUpTask {
                await task.value
                continue
            }
            return
        }
    }

    /// 監視役を用意する(watcherのコメント参照。`init`ではなくここで作る)。
    private func ensureWatcher() {
        guard watcher == nil, !didRelease else { return }
        watcher = FolderChangeWatcher { [weak self] in
            // `[weak self]`で入る`self`は**var**なので、そのまま中のTaskへ持ち込めない
            // (Swift 6: reference to captured var in concurrently-executing code)。
            // letへ束ね直してから渡す。
            guard let scanner = self else { return }
            Task { @MainActor in scanner.scheduleScan() }
        }
    }

    /// 走査の結果を受けて、書き終わっている本をコレクションへ足す。
    ///
    /// **ファイルに触るところはメインアクターの外で済ませる**(監査で指摘 2026-09-09)。
    /// 大きさ・更新時刻の読み出しは走査の側(scheduleScanのdetached)で、セキュリティスコープ付き
    /// ブックマークの生成はここからもう一度detachedへ出す。千冊規模の棚を初めて指定したときに、
    /// その冊数ぶんのstatとブックマーク生成でメインが秒に近く止まっていた。
    ///
    /// `isScanning`は**この関数を抜けるまで**立てたままにする。途中の`await`の間に届いた
    /// scheduleScan()は`needsAnotherScan`に積まれ、抜けた直後にもう一度だけ走る。
    private func finishScan(_ found: [CollectionAutoFolderScan.FolderResult]) async {
        defer {
            isScanning = false
            if needsAnotherScan {
                needsAnotherScan = false
                scheduleScan()
            }
        }
        // 走査の最中に解放されていたら、結果は捨てる(scheduleScanの同じguardと同じ理由)。
        guard !didRelease else { return }
        // 走査の最中にライブラリ機能をOFFにされていたら、結果は捨てる(setLibraryFeatureEnabled のコメント)。書き終わりを
        // 見張る控え(observations)も前のまま ―― ONへ戻ったときの走査が続きから比べる。
        guard isLibraryFeatureEnabled else { return }

        var stillWriting: [URL: CollectionAutoFolderScan.Observation] = [:]
        var stillWritingCollectionIDs: [URL: UUID] = [:]
        var toRegister: [(id: UUID, urls: [URL])] = []

        // **テストの間のアプリ本体(TEST_HOST)では、外す・削除する仕事をしない** ―― テストホストのウインドウのホームはこの走査を
        // Debug の保存データ(本番の写し)に対して走らせる(テストは共有の状態に触らない)。部品のテストは自分の suite を渡すので、
        // ここを通る。
        let touchesSharedDataUnderTests = RuntimeEnvironment.isRunningTests && defaults === UserDefaults.standard
        let now = Date()
        // 猶予が明ける時刻のうち、いちばん早いもの(この回に待たせたものだけ。次に見に行く時刻)。
        var nextDeadline: Date?
        func waitUntil(_ deadline: Date) { nextDeadline = min(nextDeadline ?? deadline, deadline) }
        // もう対象でないコレクション(削除された・自動登録フォルダを外した)の控えは捨てる(2 回目のコードレビュー: 残った古い
        // 控えが「もう猶予が明けている」と読まれ、0.05 秒おきに全部のフォルダを読み直し続けた)。
        let targetIDs = Set(collectionStore.autoFolderTargets().map(\.id))
        absentSince = absentSince.filter { targetIDs.contains($0.key) }
        folderMissingSince = folderMissingSince.filter { targetIDs.contains($0.key) }

        for entry in found {
            guard let collection = collectionStore.collection(withID: entry.id) else { continue }
            // 走査の間に同期フォルダを替えた・外したコレクションには、前のフォルダの結果を当てない。
            if let folderPath = entry.folderPath, collection.autoFolderPath != folderPath { continue }

            // 同期(型コメント): フォルダが無くなっていたらコレクションを削除し、一覧に無い本は外す。どちらも、間を空けた
            // 2 回続けて無かったときだけ。**同期を選んだコレクションだけ**(既定の足すだけでは、外す・削除する仕事は無い)。
            let removes = collection.isSynced && !touchesSharedDataUnderTests
            if !removes {
                absentSince[entry.id] = nil
                folderMissingSince[entry.id] = nil
                // 同期を外したら、読めたことの控えも捨てる(次に ON にしたときは、また一覧を読めてから)。
                if !touchesSharedDataUnderTests { forgetConfirmedFolder(of: entry.id) }
            }
            switch entry.state {
            case .missing(let volume):
                absentSince[entry.id] = nil
                // 一度も一覧を読めていないフォルダ・一覧を読めたときと違うボリューム(外れて空のマウント先が残っただけかも
                // しれない)なら、削除しない(confirmedFolders のコメント)。
                guard removes, let folderPath = entry.folderPath,
                      confirmedFolders[entry.id.uuidString] == MountTable.normalized(folderPath),
                      let volume, confirmedVolumes[entry.id.uuidString] == volume
                else {
                    folderMissingSince[entry.id] = nil
                    break
                }
                if let since = folderMissingSince[entry.id] {
                    if now.timeIntervalSince(since) >= folderGoneGrace {
                        folderMissingSince[entry.id] = nil
                        let name = collection.name
                        collectionStore.delete(collection)
                        forgetConfirmedFolder(of: entry.id)
                        isRemovalNoticeShown = false
                        removalNotice = RemovalNotice(message: String(
                            format: String(
                                localized: "The collection “%@” was deleted because the folder it was synced with is gone.",
                                language: preferences.effectiveLocale),
                            name))
                        continue
                    }
                    waitUntil(since.addingTimeInterval(folderGoneGrace))
                } else {
                    folderMissingSince[entry.id] = now
                    waitUntil(now.addingTimeInterval(folderGoneGrace))
                }
            case .listed(let present, let volume):
                folderMissingSince[entry.id] = nil
                guard removes else { break }
                // 同期を始めてから一覧を読めたフォルダとして覚える(無くなったときに削除してよい相手。confirmedFolders)。
                if let folderPath = entry.folderPath { rememberConfirmedFolder(folderPath, volume: volume, of: entry.id) }
                // 一覧に別の名前で居る同じファイル(名前を変えた直後)は、無くなった本にしない。
                let freshIdentifiers = entry.books.compactMap(\.identifier)
                let absent = collection.items.filter { item in
                    guard !present.contains(CollectionAutoFolderScan.presenceKey(item.bookID)) else { return false }
                    guard let identifier = item.fileNodeIdentifier else { return true }
                    return !freshIdentifiers.contains { $0 == identifier }
                }
                let previous = absentSince[entry.id] ?? [:]
                var waiting: [String: Date] = [:]
                var confirmed: [CollectionItem] = []
                for item in absent {
                    if let since = previous[item.bookID] {
                        if now.timeIntervalSince(since) >= absenceGrace {
                            confirmed.append(item)
                        } else {
                            waiting[item.bookID] = since
                        }
                    } else {
                        waiting[item.bookID] = now
                    }
                }
                absentSince[entry.id] = waiting.isEmpty ? nil : waiting
                for since in waiting.values { waitUntil(since.addingTimeInterval(absenceGrace)) }
                if !confirmed.isEmpty { collectionStore.remove(confirmed) }
            case .frozen:
                // 読めなかった・それ自体が 1 冊になっている。何もしない(1 回目の控えも捨てる ―― 読めない間を挟んだら数え直す)。
                absentSince[entry.id] = nil
                folderMissingSince[entry.id] = nil
            case .partial:
                break
            }

            // 走査の側でも既知の本は落としているが、走査中に手で足された本がありうるので
            // ここでもう一度落とす(unregisteredURLsのコメント参照)。
            let fresh = Set(collectionStore.unregisteredURLs(entry.books.map(\.url), in: collection))
            guard !fresh.isEmpty else { continue }

            var settled: [URL] = []
            for book in entry.books where fresh.contains(book.url) {
                guard let snapshot = book.snapshot else {
                    // 大きさも更新時刻も読めない = 判定の材料が無い。本かどうかは既に
                    // 決まっているので通す。
                    settled.append(book.url)
                    continue
                }
                let observation = CollectionAutoFolderScan.Observation(
                    snapshot: snapshot, at: entry.observedAt
                )
                if CollectionAutoFolderScan.isSettled(observation, previous: observations[book.url]) {
                    settled.append(book.url)
                } else {
                    stillWriting[book.url] = observation
                    stillWritingCollectionIDs[book.url] = entry.id
                }
            }
            if !settled.isEmpty { toRegister.append((id: entry.id, urls: settled)) }
        }

        observations = stillWriting
        pendingCollectionIDByURL = stillWritingCollectionIDs

        if !toRegister.isEmpty {
            // ブックマークの作成はボリュームに触るので FileIO の上で(R7。以前は `Task.detached`)。
            let registering = toRegister
            let registrations = await FileIO.perform(qos: .utility) {
                registering.map { entry in
                    // シークレットフォルダの本は入れない(SecretFolderStore。画面の入り口の makePendingItems と同じ)。
                    (id: entry.id, pending: entry.urls.filter { !SecretFolderStore.isSecretAppWide($0) }
                        .compactMap(CollectionStore.makePendingItem(for:)))
                }
            }
            // 待っている間にライブラリ機能をOFFにされていたら足さない(上の guard と同じ)。
            guard isLibraryFeatureEnabled, !didRelease else { return }
            for registration in registrations where !registration.pending.isEmpty {
                // 待っている間に消されたコレクションには足さない。
                guard let collection = collectionStore.collection(withID: registration.id) else { continue }
                coverExtractor.enqueue(collectionStore.add(registration.pending, to: collection))
            }
        }

        if !stillWriting.isEmpty { scheduleRecheck() }
        if let nextDeadline { scheduleFollowUp(at: nextDeadline) }
    }

    private func rememberConfirmedFolder(_ folderPath: String, volume: String?, of collectionID: UUID) {
        let key = collectionID.uuidString
        let path = MountTable.normalized(folderPath)
        if confirmedFolders[key] != path {
            confirmedFolders[key] = path
            defaults.set(confirmedFolders, forKey: Self.confirmedFoldersKey)
        }
        if confirmedVolumes[key] != volume {
            confirmedVolumes[key] = volume
            defaults.set(confirmedVolumes, forKey: Self.confirmedVolumesKey)
        }
    }

    private func forgetConfirmedFolder(of collectionID: UUID) {
        let key = collectionID.uuidString
        if confirmedFolders.removeValue(forKey: key) != nil {
            defaults.set(confirmedFolders, forKey: Self.confirmedFoldersKey)
        }
        if confirmedVolumes.removeValue(forKey: key) != nil {
            defaults.set(confirmedVolumes, forKey: Self.confirmedVolumesKey)
        }
    }

    /// 「一覧に無かった」「フォルダが無かった」をもう一度見に行く(`deadline` = この回に待たせたもののうち、いちばん早く猶予が
    /// 明ける時刻)。
    private func scheduleFollowUp(at deadline: Date) {
        guard followUpTask == nil, !didRelease else { return }
        let delay = max(0.05, deadline.timeIntervalSinceNow)
        followUpTask = Task { [weak self] in
            // 待ち: 猶予が明けるまで(一瞬だけ無くなったファイル・フォルダを、無くなったことにしない)。
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.followUpTask = nil
            self.scheduleScan()
        }
    }

    /// まだ書き込みが止まっていないファイルを、少し待ってからもう一度見る。
    private func scheduleRecheck() {
        guard recheckTask == nil else { return }
        recheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(CollectionAutoFolderScan.recheckDelay))
            guard let self, !Task.isCancelled else { return }
            self.recheckTask = nil
            self.recheckPendingFiles()
        }
    }

    /// 見送ったファイル**だけ**の大きさと更新時刻を読み直し、書き終わっていれば登録する。
    ///
    /// ■ なぜフォルダを列挙し直さないのか(監査で指摘 2026-09-13)
    /// 以前はここでscheduleScan()を呼んでいた。書き込み中のファイルが1つでもあると、0.5秒ごとに
    /// **すべての**自動登録フォルダを列挙し直すことになる ―― 大きな書庫をネットワーク
    /// ボリュームへコピーしている間(FSEventsが飛ばないので、見直しだけが頼り)、何十もの
    /// フォルダの一覧をSMB越しに取り続けていた。知りたいのは見送ったファイルが書き終わったか
    /// だけなので、そのファイルをstatすれば足りる。新しく置かれたファイルは、監視と従来の契機
    /// (アクティブ化・画面の表示)が拾う。
    ///
    /// 消えたファイル(コピーを取り消した等)と、自動登録フォルダが外された/権限を失った
    /// コレクションのぶんは、ここで落とす。
    private func recheckPendingFiles() {
        guard !didRelease, isLibraryFeatureEnabled else { return }
        // 走査中なら、その走査が見送ったファイルを見直す(終わった直後にもう一度だけ走らせる)。
        guard !isScanning else {
            needsAnotherScan = true
            return
        }
        let activeIDs = Set(
            collectionStore.autoFolderTargets()
                .filter { folderAccess.isPathCovered($0.folder) }
                .map(\.id)
        )
        let pending = pendingCollectionIDByURL.filter { activeIDs.contains($0.value) }
        guard !pending.isEmpty else {
            observations = [:]
            pendingCollectionIDByURL = [:]
            return
        }
        isScanning = true
        // 見直しの stat も FileIO の上で(R7。以前は `Task.detached`)。
        scanTask = Task { [weak self] in
            let found = await FileIO.perform(qos: .utility) { () -> [CollectionAutoFolderScan.FolderResult] in
                var found: [CollectionAutoFolderScan.FolderResult] = []
                for (id, entries) in Dictionary(grouping: pending, by: \.value) {
                    let books = entries.map(\.key)
                        .filter { FileManager.default.fileExists(atPath: $0.path) }
                        .map { CollectionAutoFolderScan.FreshBook(url: $0, snapshot: CollectionAutoFolderScan.snapshot(of: $0)) }
                    guard !books.isEmpty else { continue }
                    // 見送ったファイルだけを見た結果(一覧は読んでいない)。同期の「外す」には使わない(.partial)。
                    found.append(.init(id: id, folderPath: nil, state: .partial, books: books, observedAt: Date()))
                }
                return found
            }
            guard let self else { return }
            await self.finishScan(found)
        }
    }
}

/// 自動登録フォルダから拾う本を決めるところ(走査の中核)。
///
/// アクターにもストアにも触らない純粋な判定なので、**メインアクターの外から直に呼べる**形で
/// 切り出してある(テストもこちらを直接叩く。ArchiveReading.swift冒頭のコメント参照)。
nonisolated enum CollectionAutoFolderScan {
    /// 最後の更新からこれだけ経っていれば、もう書かれていないとみなす。
    ///
    /// 同じボリューム内の移動やリネームは元の更新時刻を引き継ぐので、ここで即座に通る。
    /// 別ボリュームからのコピーは書いている間ずっと更新時刻が動くため、下の2回観測へ回る。
    static let quietInterval: TimeInterval = 2

    /// 見送ったファイルをもう一度見るまでの待ち。2回の観測の**最短の間隔**でもある
    /// (間隔を空けずに比べると、たまたま書き込みが一瞬止まっただけのものを通してしまう)。
    static let recheckDelay: TimeInterval = 0.5

    /// ある時点で見たファイルの様子。
    struct Snapshot: Equatable, Sendable {
        var size: Int64
        var modified: Date
    }

    /// 観測1回ぶん(いつ見て、どうだったか)。
    struct Observation: Equatable, Sendable {
        var snapshot: Snapshot
        var at: Date
    }

    /// 一覧に無かった本を外すまでに、無いままでなければならない時間(CollectionAutoFolderScanner の型コメント「同期」)。
    ///
    /// 最初は 1 秒だったが、短すぎた(2026-12-05 のコードレビュー): 置き換えのコピーや上書き保存では、元が消えてから新しいものが
    /// 同じ名前で現れるまでに間が空く。名前が現れた時点で「在る」になる(書き終わりは待たない)ので、守るのはその間だけ。
    static let absenceGrace: TimeInterval = 10

    /// 無くなっていた同期フォルダのコレクションを削除するまでに、無いままでなければならない時間。本を外すより重い仕事
    /// (コレクションの名前・並び・設定ごと消える)なので、長く待つ。
    static let folderGoneGrace: TimeInterval = 30

    /// 同期フォルダを見に行った結果(同期。CollectionAutoFolderScanner の型コメント)。
    enum FolderState: Sendable {
        /// 一覧を最後まで読めた。`present` はその直下に在るものすべて(本かどうかを問わない。`presenceKey` の形)。ここに無い
        /// コレクションの本は、フォルダから無くなった本。
        /// `volume` はそのフォルダが載っているボリュームの同定(`MountTable.volumeIdentifier`。読めなければ nil)。
        case listed(present: Set<String>, volume: String?)
        /// 見送ったファイルだけを見た(一覧は読んでいない)。足すことにしか使わない。
        case partial
        /// 分からない: 読めなかった(繋がっていないボリューム・権限・エラー)、アプリの外で動いただけ。何も外さない・削除しない。
        case frozen
        /// フォルダが無い(親フォルダの一覧に無いことまで確かめた。ゴミ箱へ移したものを含む)。`volume` は、無いことを確かめた
        /// 親フォルダが載っているボリュームの同定 ―― 一覧を読めたときのボリュームと同じでなければ、ボリュームが外れて
        /// 空のマウント先が残っているだけかもしれないので、削除の根拠にしない(CollectionAutoFolderScanner.confirmedFolders)。
        case missing(volume: String?)
    }

    /// `survey` の答え。
    struct Survey: Sendable {
        var state: FolderState
        /// 直下に並んでいる本(`.listed` のときだけ中身がある)。
        var books: [URL]
    }

    /// 走査がフォルダ1つについて持ち帰るもの。まだ入っていない本と、その時点の様子。
    struct FolderResult: Sendable {
        var id: UUID
        /// 見に行ったフォルダ(走査の間に同期フォルダを替えたコレクションへ、前のフォルダの結果を当てないため)。
        /// 見送ったファイルだけを見た結果では nil。
        var folderPath: String?
        var state: FolderState
        var books: [FreshBook]
        /// `books`の様子を読んだ時刻(Observation.atに使う)。
        var observedAt: Date
    }

    /// まだ入っていない本1冊。`snapshot`がnilなら大きさも更新時刻も読めなかった。
    struct FreshBook: Sendable {
        var url: URL
        var snapshot: Snapshot?
        /// そのファイルの同一性(名前を変えただけの本を、無くなった本と取り違えないため。同期)。読めなければ nil。
        var identifier: FileNodeIdentifier?
    }

    /// 同期フォルダを見に行く: 直下に並んでいる本と、「一覧を読めたのか・フォルダが無いのか・分からないのか」。
    ///
    /// **「分からない」を「無い」にしない**(外す・削除する仕事の根拠になる)。
    /// - 繋がっていないボリュームの上 → 分からない(パスの実体には触らない。MountTable)
    /// - フォルダが見つからない → 親をたどって、実在するいちばん近いフォルダの一覧にその名前が無いと確かめられたときだけ
    ///   「無い」(`isConfirmedGone`)。確かめられなければ分からない。無くても、控えのブックマークが別の場所(ゴミ箱の外)の
    ///   実在するフォルダを指すなら、アプリの外で動いただけなので分からない(付け替えは AppStores の追従が行う)
    /// - 一覧を読めない → 分からない
    /// - 読めたら、直下に在る名前すべてを持ち帰る(外すかどうかは、名前が在るかで決める ―― 本と判定できたかではない)
    static func survey(of folder: URL, order: SiblingBookOrder, relocationBookmark: Data?) -> Survey {
        let frozen = Survey(state: .frozen, books: [])
        let mounts = MountTable.current()
        guard !mounts.isOnAnUnmountedVolume(folder) else { return frozen }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            guard let ancestor = ancestorConfirmingAbsence(of: folder) else { return frozen }
            if let relocationBookmark, let moved = BookmarkResolution.resolve(relocationBookmark),
               !BookLocationResolver.isInTrash(moved), FileManager.default.fileExists(atPath: moved.path) {
                return frozen
            }
            return Survey(state: .missing(volume: mounts.volumeIdentifier(ancestor)), books: [])
        }
        // 「在るか」は**名前が一覧に在るか**で決める(本と判定できたかではない。2026-12-05 のコードレビュー): 中身を一時的に
        // 読めないフォルダの本は「本」の一覧から落ちるが、名前は在る ―― それを「無い」にしない。隠しファイルも含めた素の一覧。
        guard isDirectory.boolValue,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              let listing = try? DirectoryBrowser.listing(in: folder, sort: order.sort)
        else { return frozen }
        let present = Set(names.map { presenceKey(folder.appendingPathComponent($0).path) })
        // 足す本は今までどおり(棚の直下の本だけ。それ自体が 1 冊のフォルダ・本の無いフォルダからは何も足さない)。
        let books: [URL] = if case .shelf(let books) = ShelfFolderResolver.role(of: listing) { books } else { [] }
        return Survey(state: .listed(present: present, volume: mounts.volumeIdentifier(folder)), books: books)
    }

    /// 「在るか」を比べるための鍵(Unicode の正規化の違いを無視する。`FolderState.listed`)。
    static func presenceKey(_ path: String) -> String {
        MountTable.normalized(path).precomposedStringWithCanonicalMapping
    }

    /// `folder` が無いことを確かめる: 親をたどって最初に実在するフォルダの一覧を読み、たどってきた名前がそこに無ければ無い。
    ///
    /// 一覧を読めない・名前はあるのに開けない(リンク切れ・権限)・たどり着いた先が `/Volumes`(ボリュームが外れている)なら、
    /// 確かめられなかった(false)。名前は大文字小文字と Unicode の正規化の違いを無視して比べる(違う綴りで居るものを
    /// 「無い」にしない)。
    ///
    /// **これだけでは、`/Volumes` の外にマウントしたボリュームが外れた場合を見分けられない**(空のマウント先が残り、その一覧に
    /// 名前が無い。2026-12-05 の 2 回目のコードレビュー)。削除の根拠にするときは、確かめた親のボリュームが、一覧を読めたときの
    /// ボリュームと同じかも見る(`FolderState.missing(volume:)`)。
    static func isConfirmedGone(_ folder: URL) -> Bool {
        ancestorConfirmingAbsence(of: folder) != nil
    }

    /// `folder` が無いことを確かめられた親フォルダ(実在するいちばん近い親。その一覧に、たどってきた名前が無い)。
    /// 確かめられなければ nil。
    static func ancestorConfirmingAbsence(of folder: URL) -> URL? {
        var child = URL(fileURLWithPath: MountTable.normalized(folder.path), isDirectory: true)
        while true {
            let parent = child.deletingLastPathComponent()
            guard parent.path != child.path else { return nil }
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory) {
                guard isDirectory.boolValue, MountTable.normalized(parent.path) != "/Volumes",
                      let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path)
                else { return nil }
                let wanted = child.lastPathComponent.precomposedStringWithCanonicalMapping
                let isListed = names.contains {
                    $0.precomposedStringWithCanonicalMapping.caseInsensitiveCompare(wanted) == .orderedSame
                }
                return isListed ? nil : parent
            }
            child = parent
        }
    }

    /// `folder`の直下に並んでいる本。
    ///
    /// フォルダが棚でない(それ自体が1冊、空、中間フォルダだけ)ときは空を返す ――
    /// **指定そのものは弾かない**。いまは本が無くても、後からそこへ書庫が置かれれば棚になる。
    ///
    /// **書き込み中かどうかはここでは見ない**(isSettled の仕事)。ここが返すのは
    /// 「その棚に並んでいる本」だけで、ドロップの振り分けとまったく同じ結果になる。
    static func books(in folder: URL, order: SiblingBookOrder) -> [URL] {
        guard case .shelf(let books) = ShelfFolderResolver.role(of: folder, order: order) else {
            return []
        }
        return books
    }

    /// 大きさと更新時刻を1回読む。読めなければnil。
    ///
    /// フォルダの本(画像を直接持つフォルダ)では、フォルダ自身の更新時刻が中身の増減で動く。
    /// 大きさは意味を持たないが、更新時刻だけでも「まだ書かれている」は捕まえられる。
    static func snapshot(of url: URL) -> Snapshot? {
        guard let values = try? url.resourceValues(
            forKeys: [.contentModificationDateKey, .totalFileSizeKey, .fileSizeKey]
        ), let modified = values.contentModificationDate else { return nil }
        let size = Int64(values.totalFileSize ?? values.fileSize ?? 0)
        return Snapshot(size: size, modified: modified)
    }

    /// もう書き込みが終わっているとみなせるか。
    ///
    /// - 更新時刻が`quietInterval`より古ければ、その場で通す(未来の時刻も通す ―― 時計のずれや
    ///   意図的に先の日付を持つファイルを、永久に登録されないままにしないため)。
    /// - そうでなければ、`recheckDelay`以上空けた前回の観測と**大きさも更新時刻も同じ**ときだけ通す。
    static func isSettled(
        _ observation: Observation, previous: Observation?,
        quietFor quietInterval: TimeInterval = quietInterval,
        minimumGap: TimeInterval = recheckDelay
    ) -> Bool {
        let age = observation.at.timeIntervalSince(observation.snapshot.modified)
        if age < 0 || age >= quietInterval { return true }
        guard let previous, previous.snapshot == observation.snapshot else { return false }
        return observation.at.timeIntervalSince(previous.at) >= minimumGap
    }
}
