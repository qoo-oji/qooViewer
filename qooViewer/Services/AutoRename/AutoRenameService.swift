import AppKit
import Combine
import Foundation

/// 自動リネームの実行役(2026-09-15、ユーザー要望。設計と決定事項は docs/plans/auto-rename-study.md)。アプリ全体で 1 つ(AppStores)。
///
/// ■ 何を契機に動くか(§7)
/// 起動時の走査、規則・対象の変更、FSEvents(対象の配下すべてに届く。フォルダごと移ってきたときは中身のイベントが来ないので配下を読む。
/// あふれたら配下を全部読む)、ボリュームのマウント、よく使う項目・フォルダの許可・読み取り専用モードの変更、見送った項目の見直し。
/// **アプリが起動している間だけ動く**(終了中の変更は次の起動時の走査で拾う)。
///
/// ■ いつ名前を変えないか
/// - 読み取り専用モードの間(§8 の 1)。
/// - 対象が使えないとき(よく使う項目の外・未接続・ネットワーク・権限なし・見つからない。AutoRenameTargetProbe)。在るか・未接続か・
///   動いたかは同定の記録の判定(`FileRecordStore.statusByPath`)の答えを読む。
/// - 今ある項目に掛けることをまだ確認していない対象(§8 の 2)。確認の一覧に出す。変わる項目が 1 つも無ければ、確認は要らないので黙って印を付ける。
/// - 書き込みが終わっていない(Finder のコピー中の印・2 回の観測。§5.2)。
/// - ビューアで開いている本(またはそれを含むフォルダ)。
/// - 規則をもう一度かけると変わる・使えない名前(§5.1・§5.3)。実行ログに 1 回だけ残す。
///
/// ■ 見つからない対象・動いた対象(§6.2。2026-12-06、段 6 で同定を共通の判定へ移した)
/// 判定が「見つからない」(ゴミ箱の中も)と答えたら、1 秒ほど置いて判定し直してもらい、まだ見つからなければその対象を自動で OFF にする。
/// アプリの外で動いた対象は、判定が見つけて共通の知らせで付け替わり、確認待ちになる(`AutoRenameStore.relocateTargets`)。以前は
/// OFF にしてから自前のブックマークを解き、「移動しましたか」と提案していた(移動の提案は消した)。見つからない対象には「場所を指定…」。
///
/// 名前の変更は `FileOperationService.rename`(RENAME_EXCL・名前を正確に保つ・宛先の名前の長さの上限・ロックされた項目は断る)。
/// ウインドウの ⌘Z の履歴には積まない(どのウインドウの操作でもない)。戻すのは実行ログから(段階 7)。
@MainActor
final class AutoRenameService: ObservableObject {
    struct PreviewItem: Identifiable, Equatable, Sendable {
        var id: String { folder + "/" + name }
        let folder: String
        let name: String
        /// 変える名前。変えない(見送る)項目は nil で `skipMessage` を持つ。
        let newName: String?
        let skipMessage: String?
        let ruleNames: [String]
    }

    /// 対象ごとの、いま使えるか。
    @Published private(set) var availability: [UUID: AutoRenameTargetAvailability] = [:]
    /// 今ある項目に掛ける前の確認を待っている対象(§8 の 2)。
    @Published private(set) var targetsAwaitingConfirmation: Set<UUID> = []
    /// 読み取り専用モードで止まっている。
    @Published private(set) var isPausedForReadOnly = false
    /// 規則の変更のたびに、利用者の操作で開く確認を促す通し番号(画面は値の変化だけを見る)。
    @Published private(set) var revision: UInt64 = 0
    /// 設定ウインドウで選んでほしい規則(右クリックから開いたとき)。ウインドウが読んだら nil に戻す。
    @Published var requestedRuleID: UUID?

    private let store: AutoRenameStore
    private let log: AutoRenameActivityLog
    private let favorites: FavoriteLocationStore
    private let preferences: AppPreferences
    private let fileOps: FileOperationService
    /// 同定の記録(段 6)。対象の在る・無い・未接続・動いたは、これの判定の答えを読む。
    let fileRecords: FileRecordStore
    /// そのフォルダに読み書きの許可があるか。本番は `FolderAccessStore.isPathCovered`。テストはコンテナの中を許可済みとして渡す。
    private let hasAccess: @MainActor (URL) -> Bool
    /// ビューアで開いている本のパス。
    private let inUsePaths: @MainActor () -> [String]
    private let locale: @MainActor () -> Locale

    private var subscriptions: [AnyCancellable] = []
    private var watcher: FolderChangeWatcher?
    /// 動いているか。**外から呼ばれる口と、予約・走査の入口はどれもこれを見る**(`stop()` のコメント)。
    private(set) var isStarted = false
    /// `stop()` のたびに進む世代。`stop()` より前に作った Task は、await から戻るたびに自分の世代と比べ、古ければ何も触らずに抜ける
    /// (`isCurrent`)。取り消しを見るだけでは足りない ―― 取り消された Task の後始末(`self.runTask = nil` など)が、`stop()` → `start()` の
    /// 後に作られた**新しい世代の Task の変数を消してしまう**(CollectionCoverExtractor.runGeneration と同じ形)。
    private var generation: UInt64 = 0

    // 走査の待ち行列
    private var pendingFullScan = false
    private var pendingShallowFolders: Set<String> = []
    private var pendingDeepFolders: Set<String> = []
    private var runTask: Task<Void, Never>?
    private var runScheduled: Task<Void, Never>?
    /// 書き終わりの判定の前回の観測(項目のパスごと)。
    private var observations: [String: AutoRename.Observation] = [:]
    /// 見直しの予約(フォルダごと。二重に積まない)。
    private var rechecks: [String: Task<Void, Never>] = [:]
    /// 見直しの予約の時刻(`scheduleRecheck`。早い方の頼みで入れ直すため)。
    private var recheckDeadlines: [String: Date] = [:]
    /// 自分が名前を変えたパス(元と新しい方)。そのイベントは読み飛ばす。
    private var recentlyRenamed: [String: Date] = [:]
    /// 同じ見送りを何度も実行ログに書かない(パス + 理由)。
    private var loggedSkips: Set<String> = []
    /// 「新しい名前が塞がっていた」で見直した回数と最後の時刻(パス + 新しい名前。`process`)。上限を超えたら見直さない。
    /// `collisionAttemptWindow` より前の失敗は数え直す(何時間も離れた一時的な衝突を積み上げない)。
    private var collisionAttempts: [String: (count: Int, at: Date)] = [:]
    /// 書き終わりを待って続けて見直した回数(パスごと。`process`)。続くほど見直しの間を空ける。
    private var unsettledRechecks: [String: Int] = [:]
    /// 走査に使った対象ごとの中身(規則の並び + 印)。変わった対象だけを走査し直す。
    private var activeTargetKeys: [UUID: String] = [:]
    /// 見つからないと 1 回目に分かった時刻(1 秒置いて確かめ直す)。
    private var missingSince: [UUID: Date] = [:]
    private var availabilityTask: Task<Void, Never>?
    private var needsAnotherAvailabilityPass = false
    private var availabilityRecheck: Task<Void, Never>?
    private var missingRecheckTask: Task<Void, Never>?
    /// 最後に記録の判定の回が終わった時刻(`judgementFinished`)。見つからない対象を OFF にするのは、1 回目に見つからないと分かってから
    /// 置いた時間より後に終わった判定でも見つからないときだけ(判定の答えは判定が回るまで変わらないので、時間だけ置いても見直しにならない)。
    private var lastJudgementFinishedAt: Date?
    /// 見つからない対象のパスの、確かめ直しを頼んだ時刻(`missingRecheckTask`)。**OFF にするのは、この後に判定の回が終わってもまだ
    /// 見つからないときだけ** ―― 判定の終わりの知らせは列が空になったときに届くので、頼んだ後の知らせは、そのパスを確かめ直した回の後。
    /// 以前は 1 回目から置いた時間より後に終わった回なら何でも数え、確かめ直しの前に別のパスの回が終わると、古い「見つからない」のまま
    /// OFF にしえた(名前を変えている最中の一瞬など。2026-12-07、PR #5 のレビュー)。
    private var missingRecheckRequestedAt: [String: Date] = [:]
    /// 判定・登録を頼んだが、まだ答えの無い対象のパス。**同じパスを答えが出るまで頼み直さない** ―― 判定の終わりの知らせ
    /// (`judgementFinished`)で読み直すので、答えの出ないパスを頼み続けると、判定 → 読み直し → 頼み直しが回り続ける
    /// (段 5 でテスト全体が止まった形。FileRecordStore の「守ること」)。答えが出たら外す。
    private var requestedJudgements: Set<String> = []

    /// 見送った項目を見直すまでの待ち。
    var recheckDelay: TimeInterval = 1.0
    /// 開いている本を見直すまでの待ち。
    var inUseRecheckDelay: TimeInterval = 5.0
    /// 見つからない対象を OFF にする前に置く時間(§6.2)。
    var missingConfirmationDelay: TimeInterval = 1.0
    /// 変更をまとめる時間。
    var coalescingDelay: TimeInterval = 0.3

    init(
        store: AutoRenameStore,
        log: AutoRenameActivityLog,
        favorites: FavoriteLocationStore,
        preferences: AppPreferences,
        fileOps: FileOperationService = FileOperationService(),
        fileRecords: FileRecordStore,
        hasAccess: @escaping @MainActor (URL) -> Bool,
        inUsePaths: @escaping @MainActor () -> [String] = { [] },
        locale: @escaping @MainActor () -> Locale = { AppLanguage.currentLocale }
    ) {
        self.store = store
        self.log = log
        self.favorites = favorites
        self.preferences = preferences
        self.fileOps = fileOps
        self.fileRecords = fileRecords
        self.hasAccess = hasAccess
        self.inUsePaths = inUsePaths
        self.locale = locale
    }

    /// 動かし始める(AppStores。テストの中で走る実物のアプリでは呼ばない ―― 開発機の本物のフォルダの名前を変えないため)。
    func start(folderAccessChanges: AnyPublisher<Void, Never>? = nil) {
        guard !isStarted else { return }
        isStarted = true
        store.$rules.dropFirst()
            .sink { [weak self] _ in self?.rulesDidChange() }
            .store(in: &subscriptions)
        favorites.$items.dropFirst()
            .sink { [weak self] _ in self?.refreshAvailabilitySoon() }
            .store(in: &subscriptions)
        preferences.$fileBrowserReadOnly.dropFirst().removeDuplicates()
            .sink { [weak self] _ in
                // didSet の前に届くので、1 ランループ後に読み直す。
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.readOnlyDidChange() } }
            }
            .store(in: &subscriptions)
        folderAccessChanges?
            .sink { [weak self] _ in self?.refreshAvailabilitySoon() }
            .store(in: &subscriptions)
        // 記録の判定が終わったら読み直す(段 6)。ボリュームの着脱・アプリへの切り替えでは記録の側が判定を回す
        // (FileRecordStore.startAutomaticJudgement)ので、着脱の知らせを自分では受けない。**ここで判定を頼まない**(頼むのは答えの無い
        // パスだけ、1 回ずつ ―― `requestedJudgements`)。
        fileRecords.judgementFinished
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lastJudgementFinishedAt = Date()
                    self?.refreshAvailabilitySoon()
                }
            }
            .store(in: &subscriptions)
        isPausedForReadOnly = preferences.fileBrowserReadOnly
        refreshAvailability(thenScanEverything: true)
    }

    /// 止める(テスト・終了と、環境設定「ファイルブラウザを有効にする」を OFF にしたとき ―― AppStores.applyFileBrowserFeature)。
    ///
    /// **実行中に止めて、また `start` で動かせること**(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の F1・F2。それまではテストと終了時に
    /// しか呼ばれず、どれも表に出なかった)。そのための約束が 3 つ:
    /// - Task の変数は取り消すだけでなく **nil に戻す**。取り消された Task は自分の後始末(`self.runScheduled = nil` など)を通らずに抜けるので、
    ///   残すと `scheduleRun` の `guard runScheduled == nil` が弾き続け、ON へ戻しても二度と走査しなかった。
    /// - 走っている最中の Task は取り消しでは止まらない(`FileIO.perform` や名前の変更の await から戻ってくる)。戻ってきた側は `isCurrent` で
    ///   世代を比べ、古ければ何も触らない ―― 下ろした監視を張り直したり、見直しを予約し直したりしない。
    /// - 止まっているあいだに外から呼ばれる口(`refreshAvailability`・`handle`)は `isStarted` を見て何もしない。
    /// 覚えている状態も捨てる: `missingSince` が残ると、再開の最初のパスで「1 秒置いて確かめ直す」を飛ばして対象を OFF にしうる。
    /// 公開している値(`availability` など)も古いまま見せない。規則と実行ログ(AutoRenameStore / AutoRenameActivityLog)は触らない。
    func stop() {
        generation &+= 1
        isStarted = false
        subscriptions.removeAll()
        watcher?.tearDown()
        watcher = nil
        runTask?.cancel()
        runTask = nil
        runScheduled?.cancel()
        runScheduled = nil
        availabilityTask?.cancel()
        availabilityTask = nil
        availabilityRecheck?.cancel()
        availabilityRecheck = nil
        missingRecheckTask?.cancel()
        missingRecheckTask = nil
        rechecks.values.forEach { $0.cancel() }
        rechecks.removeAll()
        recheckDeadlines.removeAll()
        needsAnotherAvailabilityPass = false
        pendingFullScan = false
        pendingShallowFolders.removeAll()
        pendingDeepFolders.removeAll()
        observations.removeAll()
        recentlyRenamed.removeAll()
        loggedSkips.removeAll()
        collisionAttempts.removeAll()
        unsettledRechecks.removeAll()
        activeTargetKeys.removeAll()
        missingSince.removeAll()
        missingRecheckRequestedAt.removeAll()
        requestedJudgements.removeAll()
        lastJudgementFinishedAt = nil
        if !availability.isEmpty { availability = [:] }
        if !targetsAwaitingConfirmation.isEmpty { targetsAwaitingConfirmation = [] }
        if isPausedForReadOnly { isPausedForReadOnly = false }
    }

    /// その世代の Task が、まだ状態に触ってよいか(`generation` のコメント)。
    private func isCurrent(_ generation: UInt64) -> Bool {
        isStarted && generation == self.generation
    }

    // MARK: - 画面から

    /// 対象の状態(画面の淡色と理由)。
    func availability(of targetID: UUID) -> AutoRenameTargetAvailability? {
        availability[targetID]
    }

    /// 確認の一覧に出した中身(§8 の 2)。**どの対象を・どの規則で**見せたかを一緒に持ち、`confirm(_:)` がそれと今を突き合わせる。
    struct ConfirmationPreview: Sendable {
        /// シートを開いた時点の確認待ちの対象。開いている間に増えたものは入れない(次の確認へ回す)。
        let targetIDs: Set<UUID>
        /// 見せた変更を作った計画(規則の中身・並び・対象・元に戻した項目)。
        let plan: AutoRenamePlan
        let items: [PreviewItem]
    }

    /// 確認のシートの中身(AutoRenameConfirmationSheet)。`preview(targetIDs:)` と同じ一覧に、作った計画を添える。
    func previewForConfirmation(targetIDs: Set<UUID>) async -> ConfirmationPreview {
        let plan = makePlan(including: targetIDs)
        let items = await preview(plan: plan, targetIDs: targetIDs)
        return ConfirmationPreview(targetIDs: targetIDs, plan: plan, items: items)
    }

    /// 確認の一覧の中身(§8 の 2)。`targetIDs` の対象を確認したとして、今ある項目のどれがどう変わるか。
    func preview(targetIDs: Set<UUID>) async -> [PreviewItem] {
        await preview(plan: makePlan(including: targetIDs), targetIDs: targetIDs)
    }

    private func preview(plan: AutoRenamePlan, targetIDs: Set<UUID>) async -> [PreviewItem] {
        let roots = Set(store.rules.flatMap(\.targets).filter { targetIDs.contains($0.id) }.map(\.path))
        let currentLocale = locale()
        let results = await FileIO.perform { () -> [AutoRenameScanner.Result] in
            roots.sorted().map { root in
                AutoRenameScanner.examine(folder: root, recursive: true, plan: plan, takesSnapshots: false)
            }
        }
        var seen: Set<String> = []
        var items: [PreviewItem] = []
        for result in results {
            for candidate in result.candidates where seen.insert(candidate.path).inserted {
                items.append(PreviewItem(
                    folder: candidate.folder, name: candidate.name, newName: candidate.newName, skipMessage: nil,
                    ruleNames: candidate.ruleNames
                ))
            }
            for skip in result.skips where seen.insert(skip.path).inserted {
                items.append(PreviewItem(
                    folder: skip.folder, name: skip.name, newName: nil, skipMessage: skip.reason.message(locale: currentLocale),
                    ruleNames: skip.ruleNames
                ))
            }
        }
        return items
    }

    /// 確認した(§8 の 2)。
    func confirm(targetIDs: Set<UUID>) {
        store.confirm(targetIDs: targetIDs)
        targetsAwaitingConfirmation.subtract(targetIDs)
    }

    /// 確認のシートで「名前を変更」を押した(2026-10-04 の監査 TW-11)。**見せた一覧と同じ規則のときだけ**、見せた対象だけを確認済みにする。
    /// - Returns: 確認したか。シートを開いた後で規則・並び・対象・使えるかどうかが変わっていたら false で、何も確認しない ―― 呼び出し側は
    ///   一覧を作り直して見せ直す。
    ///
    /// 以前のシートは親の body が描き直されるたびに**その時点の**確認待ちの集合で作り直され、一覧(`@State`)と `.task` は最初のまま
    /// だった。開いた後で別のウインドウから同じ規則に対象を足す(またはボリュームが繋がって既存の対象が使えるようになる)と、
    /// 「名前を変更」が一覧に出ていない対象まで確認済みにし、**見ていない既存の項目を改名した**(実測)。`store.confirm` はその時点の
    /// 規則で印を付けるので、開いた後で規則を変えた場合も、見せたのと違う変更を確認済みにしていた。
    ///
    /// **確認済みにするのは、見せた計画に入っていた対象だけ**(2026-10-04 のレビュー R1-1)。`preview.targetIDs` は開いた時点の確認待ちの写しで、
    /// 使えない(取り出したボリューム・よく使う項目の外・権限が無い)対象や OFF の対象は計画に入らず、一覧にも出ない。以前はその写し全部に
    /// 印を付けたので、シートを開いた後でボリュームを取り出す → 「名前を変更」(計画が食い違って作り直し)→ もう一度押す、または開く前から
    /// 使えなかった対象があると、見せていない対象まで確認済みになり、繋ぎ直したときに中の今ある項目を見せないまま改名した。
    /// 計画から外れた対象は確認待ちのまま残り、使えるようになったら次の確認で見せる。
    @discardableResult
    func confirm(_ preview: ConfirmationPreview) -> Bool {
        guard makePlan(including: preview.targetIDs) == preview.plan else { return false }
        confirm(targetIDs: preview.targetIDs.intersection(preview.plan.targets.map(\.id)))
        return true
    }

    /// 実行ログの行を元の名前に戻す。戻した項目は規則の対象から外す(AutoRenameStore.excludedPaths)。
    /// - Returns: 戻せなかった項目があれば、その説明(1 件目)。
    ///
    /// **ビューアで開いている本(とそれを含むフォルダ)は戻さず、そう報告する**(2026-10-04 の監査 TW-16。ボタンは淡色にしない ―― 開いて
    /// いるかは戻す直前に確かめる)。
    /// **読み取り専用の間は何も戻さない**(2026-09-21 の監査の L4。ボタンは淡色にしてある ―― AutoRenameActivityLogSheet)。
    /// 戻している途中で読み取り専用へ切り替わったら、残りは戻さずにそう報告する(戻したぶんはそのまま)。
    func restore(entryIDs: Set<UUID>) async -> String? {
        let currentLocale = locale()
        var firstProblem: String?
        for entry in log.entries where entryIDs.contains(entry.id) {
            guard case .renamed(let newName) = entry.outcome else { continue }
            guard !preferences.fileBrowserReadOnly else {
                return String(localized: "Original names can’t be restored while the file browser is in read-only mode.", language: currentLocale)
            }
            // パスから作るだけ(`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する。2026-10-11 の規約監査)。
            let current = URL(filePath: entry.folderPath + "/" + newName)
            let originalPath = entry.folderPath + "/" + entry.originalName
            // **ビューアで開いている本(それを含むフォルダ・その中の項目)は戻さない**(2026-10-04 の監査 TW-16)。自動の改名が開いている本を
            // 飛ばす(`inUsePaths`)・ファイルブラウザの名前の変更が断る(`FileBrowserOperations.refusesBecauseOpenInViewer`)のと同じ決まりで、
            // 以前はここだけ素通しだった ―― 開いたまま名前が変わり、フォルダの本ならページのパスが切れた。規則は開いている本との照合の
            // 共通のもの(`FileOperationService.overlaps`)、パスの書き方は自動の改名と同じ `AutoRename.canonicalPath` で揃える。項目ごとに、
            // 戻す直前の一覧で見る(前の項目を戻す間に開かれた本も当たる)。
            //
            // 照合は**実体の確かめ(`matches`)の await の後、名前を変える直前**(2026-10-04 のレビュー R3-3。以前は確かめの前に照合していたので、
            // `FileIO` を待つ間に別のウインドウで開いた本を戻していた)。ここから `fileOps.rename` までは await を挟まない(`rename` の中の
            // FileIO を待つ間に開かれたぶんは、ファイルブラウザの名前の変更と同じく防げない)。
            let identity = entry.identity
            // 名前を変えた後に同じパスへ別の項目が来ていたら触らない(ファイルブラウザの取り消しと同じ考え方)。
            let matches = await FileIO.perform { FileIdentity.matches(current, identity) }
            guard matches else {
                firstProblem = firstProblem ?? String(
                    format: String(localized: "“%@” couldn’t be restored because it was moved, renamed or replaced.", language: currentLocale),
                    newName
                )
                continue
            }
            // 待つ間に読み取り専用へ切り替わったら、残りは戻さない(上の確かめと同じ答え)。
            guard !preferences.fileBrowserReadOnly else {
                return String(localized: "Original names can’t be restored while the file browser is in read-only mode.", language: currentLocale)
            }
            if FileOperationService.overlaps(
                URL(fileURLWithPath: AutoRename.canonicalPath(current.path), isDirectory: false),
                anyOf: inUsePaths().map(AutoRename.canonicalPath)
            ) {
                firstProblem = firstProblem ?? String(
                    format: String(localized: "“%@” is open in qooViewer, so its original name wasn’t restored. Close the book, then try again.", language: currentLocale),
                    newName
                )
                continue
            }
            // 先に除外してから戻す(戻した瞬間の FSEvents でまた変えないように)。
            store.exclude(path: originalPath)
            recentlyRenamed[current.path] = Date()
            recentlyRenamed[originalPath] = Date()
            do {
                _ = try await fileOps.rename(current, to: entry.originalName, keepsNameExactly: true)
                var restored = entry
                restored.outcome = .restored(fromName: newName)
                restored.date = Date()
                log.replace(restored)
            } catch {
                firstProblem = firstProblem ?? error.localizedDescription
            }
        }
        return firstProblem
    }

    enum AddTargetResult: Equatable {
        case added
        case alreadyAdded
        case limitReached
        case ineligible(AutoRenameTargetAvailability)
        /// リンク・エイリアスそのもの・ゴミ箱の中(書く入口の確かめ ―― `FileRecordStore.prepareFolderSettings`。段 6)。
        case refused(FileRegistration.Refusal)
    }

    /// 規則に対象フォルダを足す(設定ウインドウの「フォルダを追加…」と右クリック)。よく使う項目の配下のローカルのフォルダだけ。
    ///
    /// 書くパスは実体のパス(段 6。フォルダの設定を書く入口の口 `FileRecordStore.prepareFolderSettings` を通し、記録へ登録する ――
    /// 以前は自前でボリュームの UUID とスコープの無いブックマークを取っていた)。よく使う項目の配下か・ネットワークでないかは、
    /// 登録の前に渡された綴りで、登録の後に実体のパスでもう一度見る(途中にリンクがあれば実体のパスで外れうる)。
    func addTarget(folder url: URL, toRule ruleID: UUID) async -> AddTargetResult {
        let eligibility = eligibility(ofFolder: url)
        guard eligibility == .available else { return .ineligible(eligibility) }
        guard let rule = store.rule(withID: ruleID) else { return .limitReached }
        if rule.targets.contains(where: { $0.path == AutoRename.canonicalPath(of: url) }) { return .alreadyAdded }
        guard rule.targets.count < AutoRename.maxTargetsPerRule else { return .limitReached }
        let prepared = await FileRecordStore.prepareFolderSettings([url], registeringIn: fileRecords)
        if let refusal = prepared.refused.first { return .refused(refusal) }
        guard let path = prepared.accepted.first?.path else { return .alreadyAdded }
        let real = URL(filePath: path, directoryHint: .isDirectory)
        let realEligibility = self.eligibility(ofFolder: real)
        guard realEligibility == .available else { return .ineligible(realEligibility) }
        return store.add(target: AutoRenameTarget(path: path), toRule: ruleID) ? .added : .alreadyAdded
    }

    /// そのフォルダを対象にできるか(よく使う項目の配下のローカルのフォルダ。§6.1)。できなければ理由。
    func eligibility(ofFolder url: URL) -> AutoRenameTargetAvailability {
        let path = AutoRename.canonicalPath(of: url)
        guard isUnderFavorite(path) else { return .outsideFavorites }
        if MountTable.current().isRemote(URL(fileURLWithPath: path, isDirectory: true)) { return .networkVolume }
        return .available
    }

    func isUnderFavorite(_ path: String) -> Bool {
        let path = AutoRename.canonicalPath(path)
        return favorites.items.contains { MountTable.path(path, isAtOrUnder: AutoRename.canonicalPath($0.path)) }
    }

    // MARK: - 変化

    private func rulesDidChange() {
        revision &+= 1
        refreshAvailabilitySoon()
    }

    private func readOnlyDidChange() {
        // 1 ランループ遅れて届くので、そのあいだに止まっていることがある。
        guard isStarted else { return }
        isPausedForReadOnly = preferences.fileBrowserReadOnly
        if !isPausedForReadOnly {
            // 止めていた間の変化は見ていないので、全部読み直す。
            activeTargetKeys.removeAll()
            requestFullScan()
        }
        updateWatcher()
    }

    private func refreshAvailabilitySoon() {
        guard isStarted else { return }
        availabilityRecheck?.cancel()
        let delay = coalescingDelay
        let generation = generation
        availabilityRecheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.isCurrent(generation) else { return }
            self.refreshAvailability()
        }
    }

    /// 全部の対象の状態を読み直し、見つからない対象を OFF にし、確認を待つ対象と走査し直す対象を決める。
    ///
    /// 設定ウインドウからも直に呼ばれる(「アクセスを許可」)。**止まっている間は何もしない** ―― ここに確認が無かった
    /// ころは、ファイルブラウザ機能が OFF でもパスの末尾が監視を張り直し、走査を予約して、裏で名前を変え始めた(`stop()` のコメント)。
    func refreshAvailability(thenScanEverything: Bool = false) {
        guard isStarted else { return }
        if thenScanEverything { pendingFullScan = true }
        guard availabilityTask == nil else {
            needsAnotherAvailabilityPass = true
            return
        }
        let generation = generation
        availabilityTask = Task { [weak self] in
            await self?.performAvailabilityPass(generation: generation)
            guard let self, self.isCurrent(generation) else { return }
            self.availabilityTask = nil
            if self.needsAnotherAvailabilityPass {
                self.needsAnotherAvailabilityPass = false
                self.refreshAvailability()
            }
        }
    }

    private func performAvailabilityPass(generation: UInt64) async {
        let targets = store.rules.flatMap(\.targets)
        let statuses = fileRecords.statusByPath
        requestJudgementsForUnansweredTargets(targets.map(\.path), statuses: statuses)
        let inputs = targets.map { target in
            (target.id, AutoRenameTargetProbe.Input(
                path: target.path, status: statuses[target.path], isUnderFavorite: isUnderFavorite(target.path),
                hasAccess: hasAccess(target.url)
            ))
        }
        let probed = await FileIO.perform { () -> [UUID: AutoRenameTargetAvailability] in
            let mounts = MountTable.current()
            var result: [UUID: AutoRenameTargetAvailability] = [:]
            // 同じパスは 1 回だけ見る(判定の答えはパスごとに 1 つ)。
            var byPath: [String: AutoRenameTargetAvailability?] = [:]
            for (id, input) in inputs {
                let key = [input.path, input.isUnderFavorite ? "f" : "", input.hasAccess ? "a" : ""].joined(separator: "\u{0}")
                let value: AutoRenameTargetAvailability?
                if let known = byPath[key] {
                    value = known
                } else {
                    value = AutoRenameTargetProbe.availability(input, mounts: mounts)
                    byPath[key] = value
                }
                if let value { result[id] = value }
            }
            return result
        }
        // 待っているあいだに止められていたら、ここから先(公開する値・対象の OFF・監視・走査の予約)へ進まない。以下の await の後も同じ。
        guard isCurrent(generation) else { return }
        if availability != probed { availability = probed }

        // 見つからない対象: 1 回目は時刻を控え、置いた時間の後にそのパスの判定し直しを頼む。頼んだ後に終わった判定でもまだ見つからなければ
        // OFF にする(§6.2。`missingRecheckRequestedAt` のコメント)。
        let now = Date()
        var confirmedMissing: Set<UUID> = []
        var recheckPaths: Set<String> = []
        var stillMissingPaths: Set<String> = []
        for target in targets {
            guard probed[target.id] == .missing, target.state == .enabled else {
                missingSince[target.id] = nil
                continue
            }
            stillMissingPaths.insert(target.path)
            if missingSince[target.id] != nil, let requested = missingRecheckRequestedAt[target.path],
               let judged = lastJudgementFinishedAt, judged >= requested {
                confirmedMissing.insert(target.id)
                missingSince[target.id] = nil
            } else {
                if missingSince[target.id] == nil { missingSince[target.id] = now }
                // 頼んで答えを待っている間は頼み直さない。
                if missingRecheckRequestedAt[target.path] == nil { recheckPaths.insert(target.path) }
            }
        }
        // 見つかった・OFF にした対象の頼みは忘れる(次に見つからなくなったら、また 1 回目から)。
        missingRecheckRequestedAt = missingRecheckRequestedAt.filter { stillMissingPaths.contains($0.key) }
        for target in targets where confirmedMissing.contains(target.id) { missingRecheckRequestedAt[target.path] = nil }
        if !confirmedMissing.isEmpty {
            store.markMissing(targetIDs: confirmedMissing)
        }
        if !recheckPaths.isEmpty, missingRecheckTask == nil {
            let delay = missingConfirmationDelay
            missingRecheckTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay + 0.05))
                guard let self, !Task.isCancelled, self.isCurrent(generation) else { return }
                self.missingRecheckTask = nil
                // 判定し直してもらう。終わりの知らせ(`judgementFinished`)で読み直す。頼んだ時刻を控える(OFF にするのは、この後に
                // 終わった回でも見つからないときだけ)。
                let requestedAt = Date()
                for path in recheckPaths { self.missingRecheckRequestedAt[path] = requestedAt }
                self.fileRecords.scheduleJudgement(paths: recheckPaths)
            }
        }
        await refreshConfirmations(generation: generation)
        guard isCurrent(generation) else { return }
        updateWatcher()
        scheduleScansForChangedTargets()
    }

    /// 判定の答えの無い対象のパスについて、記録があれば判定を、無ければ登録を頼む(登録すると記録の側が判定する ――
    /// `FileRecordStore.registerFolderSettings`)。答えが出るまで同じパスは頼み直さない(`requestedJudgements` のコメント)。
    /// メインでの手間は対象の数(400 以下)だけの辞書の引き。
    private func requestJudgementsForUnansweredTargets(_ paths: [String], statuses: [String: FileJudgement.Status]) {
        requestedJudgements = requestedJudgements.filter { statuses[$0] == nil }
        var unregistered: [String] = []
        var unjudged: Set<String> = []
        for path in Set(paths) where statuses[path] == nil && !requestedJudgements.contains(path) {
            requestedJudgements.insert(path)
            if fileRecords.probe(forPath: path) == nil { unregistered.append(path) } else { unjudged.insert(path) }
        }
        if !unjudged.isEmpty { fileRecords.scheduleJudgement(paths: unjudged) }
        if !unregistered.isEmpty {
            let records = fileRecords
            Task { @MainActor in await records.registerFolderSettings(unregistered) }
        }
    }

    // MARK: - 確認(§8 の 2)

    /// 使える・ON・未確認の対象について、今ある項目に変わるものがあるかを見る。無ければ黙って印を付け、あれば確認を待つ。
    private func refreshConfirmations(generation: UInt64) async {
        var awaiting: Set<UUID> = []
        var noChanges: Set<UUID> = []
        for rule in store.rules where rule.isEnabled && rule.hasEffect {
            for target in rule.targets where target.state == .enabled && availability[target.id] == .available
                && !target.isConfirmed(for: rule) {
                let items = await preview(targetIDs: [target.id]).filter { item in
                    MountTable.path(item.folder, isAtOrUnder: target.path)
                        && (item.folder == target.path || target.includesSubfolders)
                }
                guard isCurrent(generation) else { return }
                // 取り込んだ規則・動いた対象は、変えるものが無くても利用者の確認を待つ(AutoRenameTarget.awaitsReview)。
                if items.isEmpty, target.awaitsReview != true {
                    noChanges.insert(target.id)
                } else {
                    awaiting.insert(target.id)
                }
            }
        }
        if !noChanges.isEmpty {
            store.confirm(targetIDs: noChanges)
        }
        if targetsAwaitingConfirmation != awaiting { targetsAwaitingConfirmation = awaiting }
    }

    // MARK: - 走査の計画

    /// いま名前を変えてよい対象の計画。`extraTargetIDs` は未確認でも含める(確認の一覧の中身を作るとき)。
    func makePlan(including extraTargetIDs: Set<UUID> = []) -> AutoRenamePlan {
        let currentLocale = locale()
        var rules: [AutoRenamePlan.Rule] = []
        var targets: [AutoRenamePlan.Target] = []
        for rule in store.rules where rule.isEnabled && rule.hasEffect {
            let active = rule.targets.filter { target in
                target.state == .enabled && availability[target.id] == .available
                    && (target.isConfirmed(for: rule) || extraTargetIDs.contains(target.id))
            }
            guard !active.isEmpty else { continue }
            let index = rules.count
            rules.append(.init(id: rule.id, name: rule.displayName(locale: currentLocale), text: .init(rule)))
            targets += active.map { .init(id: $0.id, ruleIndex: index, path: $0.path, includesSubfolders: $0.includesSubfolders) }
        }
        return AutoRenamePlan(rules: rules, targets: targets, excludedPaths: Set(store.excludedPaths))
    }

    /// 走査に使う中身が変わった対象(新しく使えるようになった・確認した・規則の並びが変わった)の配下を走査し直す。
    private func scheduleScansForChangedTargets() {
        let plan = makePlan()
        var keys: [UUID: String] = [:]
        for target in plan.targets {
            let rule = plan.rules[target.ruleIndex]
            keys[target.id] = "\(target.ruleIndex)\u{0}\(rule.id)\u{0}\(target.path)\u{0}\(target.includesSubfolders)\u{0}\(rule.text)"
        }
        let changed = plan.targets.filter { activeTargetKeys[$0.id] != keys[$0.id] }
        activeTargetKeys = keys
        if pendingFullScan {
            pendingFullScan = false
            for root in plan.roots { pendingDeepFolders.insert(root) }
            scheduleRun()
        } else if !changed.isEmpty {
            for target in changed { pendingDeepFolders.insert(target.path) }
            scheduleRun()
        }
    }

    private func requestFullScan() {
        pendingFullScan = true
        refreshAvailability()
    }

    // MARK: - FSEvents

    /// 見張るのは**使える ON の対象全部**(確認待ちも含む)。名前を変えるのは確認済みだけ(`handle` が計画で振り分ける)だが、
    /// 対象そのものが消えたことはどの対象でもすぐ知りたい(§6.2)。
    private func updateWatcher() {
        // 止まっている間に監視を張り直さない(`stop()` のコメント)。
        guard isStarted else { return }
        let usable = store.rules.filter(\.isEnabled).flatMap(\.targets)
            .filter { $0.state == .enabled && availability[$0.id] == .available }
        let paths = isPausedForReadOnly ? [] : Set(usable.map(\.path))
        if watcher == nil, !paths.isEmpty {
            watcher = FolderChangeWatcher(onEvents: { [weak self] events in
                // FSEvents 自身のキューから呼ばれる(FolderChangeWatcher.init のコメント)。
                Task { @MainActor [weak self] in self?.handle(events) }
            })
        }
        guard let watcher else { return }
        Task { await watcher.watch(paths) }
    }

    func handle(_ events: [FolderChangeWatcher.Event]) {
        // 下ろした監視のイベントが、メインへ渡る途中で遅れて届くことがある。
        guard isStarted else { return }
        let now = Date()
        recentlyRenamed = recentlyRenamed.filter { now.timeIntervalSince($0.value) < 5 }
        let plan = makePlan()
        let allTargetPaths = Set(store.rules.flatMap(\.targets).map(\.path))
        var touchedTargetPaths: Set<String> = []
        for event in events {
            let path = AutoRename.canonicalPath(event.path)
            // 対象そのもの(か祖先)が改名・削除された。WatchRoot が無くても対象自身のパスで届く(§9.1)。
            touchedTargetPaths.formUnion(allTargetPaths.filter { MountTable.path($0, isAtOrUnder: path) })
            guard recentlyRenamed[path] == nil else { continue }
            if event.mustScanSubdirectories {
                if plan.isRelevant(folder: path) { pendingDeepFolders.insert(path) }
                continue
            }
            let parent = (path as NSString).deletingLastPathComponent
            if !plan.ruleIndices(forFolder: parent).isEmpty { pendingShallowFolders.insert(parent) }
            if event.isDirectoryCreatedOrRenamed, plan.isRelevant(folder: path) { pendingDeepFolders.insert(path) }
        }
        // 在るか・動いたかは記録の判定に確かめ直してもらう(段 6)。終わりの知らせ(`judgementFinished`)で読み直す。記録のある
        // パスだけ(記録の無いパスは答えが出ない ―― 無ければ読み直しの側が登録を頼む)。
        let judgeable = touchedTargetPaths.filter { fileRecords.probe(forPath: $0) != nil }
        if !judgeable.isEmpty { fileRecords.scheduleJudgement(paths: judgeable) }
        scheduleRun()
    }

    // MARK: - 走査と名前の変更

    private func scheduleRun() {
        guard isStarted, runScheduled == nil else { return }
        let delay = coalescingDelay
        let generation = generation
        runScheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.isCurrent(generation) else { return }
            self.runScheduled = nil
            self.startRunIfNeeded()
        }
    }

    private func startRunIfNeeded() {
        guard isStarted, runTask == nil else { return }
        let generation = generation
        runTask = Task { [weak self] in
            await self?.runPendingWork(generation: generation)
            guard let self, self.isCurrent(generation) else { return }
            self.runTask = nil
            if !self.pendingShallowFolders.isEmpty || !self.pendingDeepFolders.isEmpty {
                self.scheduleRun()
            }
        }
    }

    /// テストの待ち合わせ用: 予約済みの走査が終わるまで待つ。
    func waitUntilIdle() async {
        while true {
            if let availabilityTask { await availabilityTask.value; continue }
            if let runScheduled { await runScheduled.value; continue }
            if let runTask { await runTask.value; continue }
            if let missingRecheckTask { await missingRecheckTask.value; continue }
            // 記録の判定が回っていれば待つ(終わりの知らせで読み直しが予約される)。
            if fileRecords.isJudging { await fileRecords.waitForJudgement(); continue }
            if availabilityRecheck != nil, !(availabilityRecheck?.isCancelled ?? true) {
                await availabilityRecheck?.value
                availabilityRecheck = nil
                continue
            }
            break
        }
    }

    private func runPendingWork(generation: UInt64) async {
        guard isCurrent(generation) else { return }
        guard !isPausedForReadOnly, !preferences.fileBrowserReadOnly else {
            pendingShallowFolders.removeAll()
            pendingDeepFolders.removeAll()
            return
        }
        let plan = makePlan()
        guard !plan.isEmpty else {
            pendingShallowFolders.removeAll()
            pendingDeepFolders.removeAll()
            return
        }
        // 深く読むフォルダの配下は浅く読む必要が無い。祖先を深く読むなら子を深く読む必要も無い。
        let deep = pendingDeepFolders.sorted { $0.count < $1.count }.reduce(into: [String]()) { kept, path in
            if !kept.contains(where: { MountTable.path(path, isAtOrUnder: $0) }) { kept.append(path) }
        }
        let shallow = pendingShallowFolders.filter { folder in !deep.contains { MountTable.path(folder, isAtOrUnder: $0) } }
        pendingDeepFolders.removeAll()
        pendingShallowFolders.removeAll()
        let jobs = deep.map { ($0, true) } + shallow.sorted().map { ($0, false) }
        let inUse = inUsePaths()
        for (folder, recursive) in jobs {
            // 読み取り専用は設定の値も直に見る(`isPausedForReadOnly` は切り替えの 1 ランループ後に追いつく。2026-09-21 の監査の L4)。
            guard isCurrent(generation), !isPausedForReadOnly, !preferences.fileBrowserReadOnly else { return }
            // 書き終わりを見ている項目のうち、このフォルダの範囲のもの。走査のついでに、もう無いものを確かめる(下)。
            let scope = AutoRename.canonicalPath(folder)
            let observed = observations.keys.filter { path in
                recursive
                    ? MountTable.path(path, isAtOrUnder: scope)
                    : (path as NSString).deletingLastPathComponent == scope
            }
            let (result, vanished) = await FileIO.perform { () -> (AutoRenameScanner.Result, [String]) in
                let result = AutoRenameScanner.examine(
                    folder: folder, recursive: recursive, plan: plan, inUsePaths: inUse, takesSnapshots: true
                )
                let vanished = observed.filter { path in
                    var info = stat()
                    return lstat(path, &info) != 0 && errno == ENOENT
                }
                return (result, vanished)
            }
            // 書き終わりを待っていた項目が消えた・外で動いた・手で名前が変わったら、その観測を捨てる(2026-10-05 の効率の監査 C12。
            // 以前は名前を変えたときと止めたときにしか消えず、フォルダの観測 ―― 中身の写しで 1 つ数 MB になりうる ―― が残り続けた)。
            // あるものは残す(使っている本で見送った項目が、閉じた後にすぐ変えられる今の振る舞いを変えない)。
            for path in vanished {
                observations[path] = nil
                unsettledRechecks[path] = nil
            }
            // 走査のあいだに止められていたら、その結果では名前を変えない。
            guard isCurrent(generation) else { return }
            await process(result, plan: plan, generation: generation)
        }
    }

    /// 書き終わりを見ている項目の観測を、これより長く見直していなければ捨てる(`process`)。
    static let observationLifetime: TimeInterval = 10 * 60
    /// 同じ見送りを書かないための控え(`loggedSkips`)の上限。超えたら空にする(同じ見送りがもう 1 度だけ実行ログに出る)。
    /// `collisionAttempts` / `unsettledRechecks` も同じ上限で空にする。
    static let loggedSkipsLimit = 5000
    /// 「新しい名前が塞がっていた」(`alreadyExists`)で見直す回数の上限(2026-10-25 のハング・クラッシュの監査 #8)。
    ///
    /// 決めた名前がファイルシステムの上では塞がっているのに、こちらの比べ方では空いて見える組み合わせがあった(大文字小文字を
    /// 区別しない APFS は `straße` と `strasse` を同じ名前として扱う)。決め直しても同じ名前になり、`EEXIST` → 1 秒後に見直し →
    /// また `EEXIST` が、アプリが動いている間ずっと続いた(実行ログにも出なかった)。比べ方も揃えたが(`FileNameValidation.
    /// foldedForComparison`)、ほかの食い違いでも回り続けないよう、数回で見送って失敗として実行ログに 1 度書く。
    static let maxCollisionAttempts = 3
    /// `collisionAttempts` を数え続ける時間。続けて失敗している間(見直しは 1 秒ごと)だけを数える。
    static let collisionAttemptWindow: TimeInterval = 60
    /// 書き終わりを待つ見直しを、この回数までは `recheckDelay` で、その後は倍々に(最大 `maxUnsettledRecheckDelay` まで)空ける。
    /// 中断されたコピーの印(Finder の `brok`/`MACS`)が残った項目や、更新日時が未来の項目は書き終わりにならず、配下の写しを
    /// 取り直す見直し(最大 2 万項目の lstat)が 1 秒ごとに止まらなかった(同監査の A3-2)。
    static let unsettledRechecksAtFullRate = 10
    static let maxUnsettledRecheckDelay: TimeInterval = 60

    /// 書き終わりを待つ `count` 回目の見直しまでの待ち(`unsettledRechecksAtFullRate`)。
    func unsettledRecheckDelay(afterRechecks count: Int) -> TimeInterval {
        let extra = count - Self.unsettledRechecksAtFullRate
        guard extra > 0 else { return recheckDelay }
        return min(recheckDelay * pow(2, Double(min(extra, 16))), max(Self.maxUnsettledRecheckDelay, recheckDelay))
    }

    /// 決め直せば通りうる名前の変更の失敗(塞がっていた・消えていた)。
    private static func isRetriableRenameError(_ error: FileOperationError) -> Bool {
        switch error {
        case .alreadyExists, .itemMissing: true
        default: false
        }
    }

    private func process(_ result: AutoRenameScanner.Result, plan: AutoRenamePlan, generation: UInt64) async {
        let currentLocale = locale()
        var entries: [AutoRenameActivityLog.Entry] = []
        // 動いている間に増え続けないようにする(2026-10-25 のリークの点検)。観測は書き終わりを待つ項目を見直すたび(1 秒ごと)に
        // 新しくなるので、長く見直されていないものは候補でなくなった項目(規則を変えた・除外した・名前を変える必要が無くなった)。
        // フォルダの観測は配下の写しを持ち、1 つで数 MB になりうる。以前は書き終えたか消えたときにしか外れなかった。
        let staleBefore = Date().addingTimeInterval(-Self.observationLifetime)
        if observations.values.contains(where: { $0.at < staleBefore }) {
            observations = observations.filter { $0.value.at >= staleBefore }
            // 書き終わりを待った回数も、観測と一緒に捨てる(観測が無い項目は、次に見たときに 1 回目から数える)。
            unsettledRechecks = unsettledRechecks.filter { observations[$0.key] != nil }
        }
        if loggedSkips.count > Self.loggedSkipsLimit { loggedSkips.removeAll() }
        if collisionAttempts.count > Self.loggedSkipsLimit { collisionAttempts.removeAll() }
        if unsettledRechecks.count > Self.loggedSkipsLimit { unsettledRechecks.removeAll() }
        for skip in result.skips {
            let key = skip.path + "\u{0}" + skip.reason.result
            guard loggedSkips.insert(key).inserted else { continue }
            entries.append(.init(
                folderPath: skip.folder, originalName: skip.name,
                outcome: .skipped(result: skip.reason.result, reason: skip.reason.message(locale: currentLocale)),
                ruleNames: skip.ruleNames
            ))
        }
        for folder in result.foldersWithItemsInUse {
            scheduleRecheck(folder: folder, after: inUseRecheckDelay)
        }
        let now = Date()
        /// まだ名前を変えられない項目(書き込み中・開いている本)。**それを含むフォルダの名前は、この回は変えない** ――
        /// 先にフォルダの名前を変えると、見直しの予約が古いパスを指したまま中の項目が取り残される。
        var heldBack: [String] = result.foldersWithItemsInUse.map { $0 }
        for candidate in result.candidates {
            // 止められたら残りの項目は変えない(もう変えたぶんの実行ログは下で書く)。見直しの予約も `scheduleRecheck` が断る。
            // 読み取り専用は設定の値も直に見る(上の runPendingWork と同じ)。
            guard isCurrent(generation), !isPausedForReadOnly, !preferences.fileBrowserReadOnly else { break }
            guard let snapshot = candidate.snapshot else { continue }
            if candidate.isDirectory, heldBack.contains(where: { MountTable.path($0, isAtOrUnder: candidate.path) }) {
                scheduleRecheck(folder: candidate.folder, after: recheckDelay)
                continue
            }
            let observation = AutoRename.Observation(snapshot: snapshot, at: now)
            guard AutoRename.isSettled(observation, previous: observations[candidate.path]) else {
                observations[candidate.path] = observation
                heldBack.append(candidate.path)
                let count = (unsettledRechecks[candidate.path] ?? 0) + 1
                unsettledRechecks[candidate.path] = count
                scheduleRecheck(folder: candidate.folder, after: unsettledRecheckDelay(afterRechecks: count))
                continue
            }
            observations[candidate.path] = nil
            unsettledRechecks[candidate.path] = nil
            let item = URL(fileURLWithPath: candidate.path, isDirectory: candidate.isDirectory)
            recentlyRenamed[candidate.path] = Date()
            recentlyRenamed[candidate.folder + "/" + candidate.newName] = Date()
            do {
                let receipt = try await fileOps.rename(item, to: candidate.newName, keepsNameExactly: true)
                collisionAttempts[candidate.path + "\u{0}" + candidate.newName] = nil
                entries.append(.init(
                    folderPath: candidate.folder, originalName: candidate.name, outcome: .renamed(newName: candidate.newName),
                    ruleNames: candidate.ruleNames, identity: receipt.identity
                ))
            } catch let error as FileOperationError where Self.isRetriableRenameError(error) {
                // 決めてから変えるまでの間に外で変わった。フォルダを読み直して決め直す。ただし何度決め直しても同じ名前が
                // 塞がっているなら、見直しを止めて失敗として 1 度だけ実行ログに書く(`maxCollisionAttempts`)。
                let attemptKey = candidate.path + "\u{0}" + candidate.newName
                let previous = collisionAttempts[attemptKey]
                let isRecent = previous.map { Date().timeIntervalSince($0.at) < Self.collisionAttemptWindow } ?? false
                let attempts = (isRecent ? previous?.count ?? 0 : 0) + 1
                collisionAttempts[attemptKey] = (attempts, Date())
                if attempts <= Self.maxCollisionAttempts {
                    scheduleRecheck(folder: candidate.folder, after: recheckDelay)
                    continue
                }
                let key = candidate.path + "\u{0}failed\u{0}" + candidate.newName
                guard loggedSkips.insert(key).inserted else { continue }
                entries.append(.init(
                    folderPath: candidate.folder, originalName: candidate.name,
                    outcome: .failed(newName: candidate.newName, message: error.localizedDescription),
                    ruleNames: candidate.ruleNames
                ))
            } catch {
                let key = candidate.path + "\u{0}failed\u{0}" + candidate.newName
                guard loggedSkips.insert(key).inserted else { continue }
                entries.append(.init(
                    folderPath: candidate.folder, originalName: candidate.name,
                    outcome: .failed(newName: candidate.newName, message: error.localizedDescription),
                    ruleNames: candidate.ruleNames
                ))
            }
        }
        log.append(entries)
    }

    ///
    /// フォルダごとに 1 つ。**早い方の予約が勝つ**(2026-10-25 の監査の直しのレビュー): 書き終わらない項目の見直しは間を空けて
    /// いく(`unsettledRecheckDelay`)ので、先に「60 秒後」が入っていても、同じフォルダの別の項目の「1 秒後」の頼みが来たら
    /// 入れ直す(以前のように先の予約があれば断ると、新しくコピーした項目の改名まで最大 60 秒遅れた)。
    private func scheduleRecheck(folder: String, after delay: TimeInterval) {
        guard isStarted else { return }
        let deadline = Date().addingTimeInterval(delay)
        if rechecks[folder] != nil {
            guard let current = recheckDeadlines[folder], deadline < current else { return }
            rechecks[folder]?.cancel()
        }
        let generation = generation
        recheckDeadlines[folder] = deadline
        rechecks[folder] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.isCurrent(generation) else { return }
            self.rechecks[folder] = nil
            self.recheckDeadlines[folder] = nil
            self.pendingShallowFolders.insert(folder)
            self.scheduleRun()
        }
    }

    /// テストの待ち合わせ用: 見直しの予約があるか。
    var hasPendingRechecks: Bool { !rechecks.isEmpty }
}
