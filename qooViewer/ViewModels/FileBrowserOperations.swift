import AppKit
import Combine
import Foundation

/// ファイルブラウザの書く操作の窓口(改善要望7 段階4、2026-09-13)。コピー・カット・ペースト・ゴミ箱・
/// 新規フォルダ・名前の変更・取り消し/やり直しを、リスト・アイコン・ツリー・メニューバーの全部が
/// **ここ1つ**を通して行う。
///
/// `FileBrowserState`が1つ持つ(ウインドウごと)。本を開いてファイルブラウザが画面から消えても生きているので、
/// 走っている操作は途中で捨てられない。
///
/// ■ 同時に走る操作は1本
/// 次の操作は前の操作が終わるのを待つ(`enqueue`)。2本を並べると、進捗の帯が2本要るうえ、
/// 前の操作の衝突の確認と次の操作の確認が重なる。
///
/// ■ 見せるのは`presenter`
/// 確認(完全削除・衝突)と問題の報告はここでは描かず、`FileBrowserOperationPresenting`へ渡す
/// (本番はウインドウのシート。テストは台本どおりに答える偽物)。**問題を見せる前に進捗の帯を片付ける**
/// (qooLibrary で、帯が出たままダイアログが出て「まだ動いている」ように見えた)。
///
/// ■ 「置き換える」
/// 置き換えの途中でアプリが落ちると、元の項目が隠しフォルダに退避されたまま残る(FileOperationServiceの
/// checkConflictのコメント)。退避は作る前に `ReplaceBackupJournal` へ記録し、次の起動で戻す
/// (`ReplaceBackupRecovery`)。それが入るまで(2026-09-13〜14)衝突の確認は「両方残す / スキップ / 中止」だけだった。
/// ゴミ箱の無い場所では置き換えた元をすぐに消すしかないので、確認の文でそう伝える(`replacingDeletesImmediately`)。
///
/// ■ 読み取り専用モード(決定事項 Q12、段階 8.5)
/// ON の間、ファイルを変える操作は**ここの入り口で断る**(`isReadOnly`)。メニュー・キー・D&D の経路ごとに判定を散らさない
/// ―― 画面の側は項目を淡色にするために同じ値を読むだけで、淡色にし忘れた経路があってもここで止まる。
/// 判定は**呼ばれた時点**と、**順番が来て始める時点**(`enqueue`)で行う。走っている操作は止めないが、順番を待っている操作は
/// ON にした時点で取りやめる(2026-09-23、利用者の決定。以前は並んでいた「すぐに削除…」が ON にした後に確認を出し、承諾すれば消した)。
/// 取り消しの履歴は消さず、ON の間は取り消し/やり直しを断るだけ。⌘C(ペーストボードへ載せるだけ)は断らない。
@MainActor
final class FileBrowserOperations: ObservableObject {
    /// いま走っている操作(進捗の帯)。nil なら帯を出さない。
    @Published private(set) var activity: FileBrowserActivity?
    /// 走っている操作の後ろに並んでいる操作の数(帯に「ほか n 件が待機中」を出す。2026-10-06 の応答性の点検 R6-1 ―― 以前は長い
    /// コピーの最中の名前の変更・新規フォルダ・ゴミ箱が、並んでいることを何も見せずに数分後に突然実行された)。
    @Published private(set) var queuedOperationCount = 0

    weak var state: FileBrowserState?
    /// 確認と報告を見せる相手。ペインが出たときに本物を入れる。
    var presenter: (any FileBrowserOperationPresenting)?

    // 以下はテストで差し替える口(本番は既定のまま)。
    var fileOps: FileOperationService = .shared
    var pasteboard: NSPasteboard = .general
    /// ゴミ箱の有無の判定。FileSystem の上で呼ばれる。
    var hasTrash: @Sendable (URL) -> Bool = { TrashAvailability.hasTrash(for: $0) }
    /// 移動する項目を、取り消しで元のフォルダへ戻せるか。FileSystem の上で呼ばれる。
    var canPutBack: @Sendable (URL, borrowing FileAccess) -> Bool = { FileBrowserOperations.canPutBack($0, access: $1) }
    /// 帯を出すまでの猶予(一瞬で終わる操作で帯がちらつかないように)。
    var activityRevealDelay: Duration = .milliseconds(400)
    /// ビューアで開いている本のパス(`MangaBook.pathsInUse`。全ウインドウ・全タブのぶん)。ペインが繋ぐ。
    var openBookPaths: @MainActor () -> [String] = { [] }
    /// 走っている・並んでいる操作を数える先(⌘Q の確認。`RunningWorkRegistry`)。テストでは既定が nil。
    var runningWork: RunningWorkRegistry? = .forCurrentProcess

    private var queueTail: Task<Void, Never>?
    private var activityCancellation: Cancellation?
    /// 走っている・並んでいる操作の数。
    private var pendingWorkCount = 0

    /// 操作が走っているか(並んでいるものを含む)。`FileBrowserState.handleFileSystemChange` が、自分の操作の途中の知らせで一覧を
    /// 読み直さないために見る。
    var isBusy: Bool { pendingWorkCount > 0 }

    init() {}

    /// ウインドウを閉じるとき(FileBrowserState.releaseResources)。**走っている・並んでいる操作は止めずに**、確認は
    /// 「中止」で答え、報告だけは見せる相手へ差し替える(2026-09-14 の 2 回目の監査 12)。以前は `presenter` を nil にしていたので、
    /// 閉じた後に終わった操作の失敗の報告(「元の項目を削除できなかった」「隠し項目として残した」を含む)が捨てられ、
    /// 残りの衝突は黙ってスキップされた。
    func detachFromWindow() {
        guard let presenter, !(presenter is DetachedFileBrowserOperationPresenter) else { return }
        self.presenter = DetachedFileBrowserOperationPresenter(reportingTo: presenter)
    }

    // MARK: - 読み取り専用モード

    /// ファイルを変える操作を断るか(環境設定「読み取り専用」、**または「ファイルブラウザを有効にする」が OFF**)。環境設定が届いていなければ
    /// 断る側に倒す。
    ///
    /// 見るのは操作の入口、順番が来て始めるとき(`enqueue`。並んでいる間に切り替わったら始めない)、確認・シートを出す前と
    /// **出している間に切り替わったとき**(`asking`)。ファイルに触り始めた操作は、途中で切り替わっても最後までやる。
    var isReadOnly: Bool {
        guard let preferences = state?.preferences else { return true }
        return preferences.refusesFileChanges
    }

    /// 操作を始める前の確認・シートを出し、答えを返す。**出している間に変更を断る状態へ切り替わっていたら nil**(どの呼び出し元でも
    /// 「キャンセル」と同じ扱いになる)。
    ///
    /// 2026-09-21 の実機: 一括リネームのシートを出したままファイルブラウザを OFF にし、シートの「名前を変更」を押すと名前が変わった
    /// (入口が見ていたのはシートを出す前の読み取り専用だけ。シートはウインドウの持ち物なので、ペインが消えても残る)。シートを出したまま
    /// 読み取り専用へ切り替えた場合も同じ穴だった。利用者が設定を切り替えたのは答えるより後なので、新しいほうの意思を採る。
    /// 出す**前から**断る状態だったら、確認を出さずに断る(2026-09-23、利用者の決定。以前は「切り替えの前に受け付けて並んでいた操作」を
    /// 最後までやるために通していた。確認はどれもファイルに触る前なので、断っても半端な状態は残らない)。
    /// コピー・移動の途中の衝突の確認(`resolveConflict`)はここを通さない ―― 半分だけ済んだ状態で止めない。
    ///
    /// - Parameter openBookCheck: 変える項目。答えが返った時点で、どれかが**ビューアで開いている本**になっていたら断る
    ///   (`refusesBecauseOpenInViewer`。問題として見せて nil)。確認のシートはそのウインドウだけを塞ぐので、出している間に別の
    ///   ウインドウでその本を開けた ―― 2026-09-23 の 3 回目の監査の中 7。「すぐに削除…」では開いている本を完全に消していた。
    private func asking<Answer>(
        openBookCheck: [URL] = [], _ ask: (any FileBrowserOperationPresenting) async -> Answer
    ) async -> Answer? {
        guard let presenter, !isReadOnly else { return nil }
        // 尋ねている間は前段の帯(「準備しています…」)を下げる ―― 確認の後ろで「準備しています」が出続けないように。答えを
        // もらったら出し直す(`enqueue` の title)。
        let hiddenPreparing = pendingActivity.flatMap { $0.id == preparingActivityID ? $0 : nil }
        if let hiddenPreparing { endActivity(hiddenPreparing.id) }
        let answer = await ask(presenter)
        if let hiddenPreparing, pendingActivity == nil {
            _ = beginActivity(title: hiddenPreparing.title, cancellation: nil, id: hiddenPreparing.id)
        }
        if isReadOnly { return nil }
        if !openBookCheck.isEmpty, refusesBecauseOpenInViewer(openBookCheck) { return nil }
        return answer
    }

    // MARK: - 開いている本

    /// **ビューアで開いている本は、名前の変更・移動・ゴミ箱を断る**(2026-09-19 の監査の H4、ユーザー決定)。自動リネームが開いている本を
    /// 避けるのと同じ決まり(`AutoRenameService` の `inUsePaths`)。許すと、ウインドウの題と「次の本 / 前の本」が古い名前のまま迷子になり、
    /// フォルダの本はページを読めなくなる。断るのは項目が開いている本そのもの・その祖先(フォルダごと動かす)・その中身(フォルダの本の
    /// 中の画像)のとき。コピー・圧縮・展開は元を変えないので断らない。取り消し・やり直しは確かめない(受領書を一律に覗く口が無い)。
    /// **衝突の「置き換える」で宛先の側が開いている本だったときは、エンジンがその項目だけを飛ばして報告する**(2026-10-04 の監査 FBA-1・
    /// 決定 17(a)。`FileOperationOptions.protectedFromReplacing` を `transferOptions` が繋ぐ。やり直しも同じ Options で走るので当たる)。
    /// - Returns: 断ったら true(問題として見せ終えている)。
    private func refusesBecauseOpenInViewer(_ urls: [URL]) -> Bool {
        guard let conflict = Self.openBookConflict(among: urls, openBookPaths: openBookPaths()) else { return false }
        let locale = AppLanguage.currentLocale
        presenter?.showProblem(FileBrowserProblem(
            title: String(format: String(localized: "“%@” is open in qooViewer.", language: locale), conflict.lastPathComponent),
            message: String(localized: "Close the book, then try again.", language: locale)
        ))
        return true
    }

    /// **macOS が要るフォルダ(ホーム・その標準のフォルダ・/Users など)は、移動・名前の変更・ゴミ箱・削除を断る**(2026-10-04 の監査 FBA-11。
    /// `FileOperationService.isProtectedLocation`)。ツリーでは根の行(ホーム)をもともと淡色にしていたが、`/` や `/Users` の許可で右ペインに
    /// 出したホームフォルダの行は効いた。画面も同じ判定で淡色にする(`FileBrowserActions.canChange`)。パスの文字列だけで見る。
    /// - Returns: 断ったら true(問題として見せ終えている)。
    private func refusesProtectedLocation(_ urls: [URL]) -> Bool {
        guard let protected = urls.first(where: FileOperationService.isProtectedLocation) else { return false }
        presenter?.showProblem(FileBrowserProblem(
            title: FileOperationError.protectedLocation(protected).localizedDescription, message: "", presentation: .finderDialog
        ))
        return true
    }

    /// `urls` のうち、開いている本に当たる最初の項目(`refusesBecauseOpenInViewer` のコメント)。
    /// 規則は `FileOperationService.overlaps`(綴りの違い ―― 大文字小文字・NFC/NFD・データ側の書き方 ―― を畳んで比べる。2026-10-04 の
    /// レビュー R3-1: 以前は綴りどおりだったので、「フォルダへ移動」で打ち込んだ綴りで開いた一覧から、開いている本の名前を変え・動かし・
    /// ゴミ箱へ送れた)。メインで呼ばれるのでファイルには触らない ―― 大文字小文字を区別するボリュームで綴りだけ違う別の項目も断るが、
    /// 断る側へ倒れるだけ。「置き換える」の宛先の側はエンジンが実体で確かめる(`FileOperationService.replacedItemOverlaps`)。
    nonisolated static func openBookConflict(among urls: [URL], openBookPaths: [String]) -> URL? {
        guard !openBookPaths.isEmpty else { return nil }
        let open = openBookPaths.map { PlaceKey.Candidate(path: $0) }
        return urls.first { FileOperationService.overlaps(PlaceKey.Candidate(path: $0.path), anyOf: open) }
    }

    // MARK: - 取り消し・やり直し

    var commandStack: FileCommandStack? { state?.commandStack }

    /// ⌘Z。**押した時点の一番上の操作だけを戻す**(走っている操作の後ろに並んでいる間に一番上が変わったら何もしない ――
    /// FileCommandStack.undo の `expecting`)。進捗の帯と中止ボタンを出す(取り消しでも別ボリュームの移動は全量を写し直す)。
    /// - Parameter shownTitle: メニューに出ていた操作の名前。**一番上の操作と名前が違えば何もしない**(2026-09-15 の 3 回目の監査。メニューを開いている間は
    ///   表示の更新が保留される(MenuBarMenuGate)ので、その間に操作が終わると、表示と違う操作を戻していた)。nil なら確かめない。
    @discardableResult
    func undo(shownTitle: String? = nil) -> Task<Void, Never> {
        guard !isReadOnly, let expected = commandStack?.nextUndo else { return Task {} }
        if let shownTitle, expected.displayName != shownTitle { return Task {} }
        return enqueue { [weak self] in
            guard let self, let stack = self.commandStack else { return }
            await self.runUndoOrRedo(expected, isRedo: false) { context in
                await stack.undo(in: context, expecting: expected)
            }
        }
    }

    @discardableResult
    func redo(shownTitle: String? = nil) -> Task<Void, Never> {
        guard !isReadOnly, let expected = commandStack?.nextRedo else { return Task {} }
        if let shownTitle, expected.displayName != shownTitle { return Task {} }
        return enqueue { [weak self] in
            guard let self, let stack = self.commandStack else { return }
            await self.runUndoOrRedo(expected, isRedo: true) { context in
                await stack.redo(in: context, expecting: expected)
            }
        }
    }

    private func runUndoOrRedo(
        _ command: any FileCommand, isRedo: Bool, _ body: (FileCommandContext) async -> FileUndoOutcome
    ) async {
        let cancellation = Cancellation()
        let locale = AppLanguage.currentLocale
        let title = String(
            format: isRedo ? String(localized: "Redoing %@…", language: locale) : String(localized: "Undoing %@…", language: locale),
            command.displayName
        )
        let token = beginActivity(title: title, cancellation: cancellation)
        // やり直しの衝突は、このときの中止の旗に繋いだ口で尋ねる(実行時の口は実行時の旗を立てる)。
        let options = transferOptions(policy: .ask, cancellation: cancellation)
        let outcome = await body(FileCommandContext(
            progress: options.progress, cancellation: cancellation, conflictResolver: options.conflictResolver
        ))
        endActivity(token)
        didChangeFileSystem(inUnknownScope: true)
        // 中止は FileCommandStack が `.cancelled` にして返す(知らせることが無ければ黙る)。**中止ボタンを押していても `.failed` は見せる**
        // (2026-09-15 の 3 回目の監査。以前はここで黙ったので、中止を見ないコマンドの本当の失敗や、まとめた操作の巻き戻しの失敗が消えた)。
        presentIfNeeded(outcome, isRedo: isRedo)
    }

    // MARK: - コピー・カット・ペースト

    /// ⌘C。ペーストボードへファイルの URL を書く(Finder へ貼ればコピーになる)。
    func copy(_ entries: [FileBrowserEntry]) {
        write(entries, cut: false)
    }

    /// ⌥⌘C / 右クリックで ⌥ を押している間の「パス名をコピー」(Finder と同じ。2026-09-21)。パスを文字列で載せる ――
    /// 複数なら 1 行に 1 つ。ファイルには触らないので読み取り専用の間も使え、ボリュームのパスも載せる。ファイルの参照は
    /// 載せない(ペーストは淡色になる)ので、前のカットの覚えも捨てる。
    func copyPathnames(_ entries: [FileBrowserEntry]) {
        guard !entries.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(Self.pathnames(of: entries.map(\.url)), forType: .string)
        state?.cutClipboard.set([], on: pasteboard)
        state?.refreshPasteboardState()
    }

    /// 「パス名をコピー」で載せる文字列。フォルダの末尾の `/` は付けない(Finder と同じ)。
    nonisolated static func pathnames(of urls: [URL]) -> String {
        urls.map { $0.path(percentEncoded: false) }
            .map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .joined(separator: "\n")
    }

    /// ⌘X。書く内容は⌘Cと同じで、**アプリの中で覚えておく**(ペーストしたときに一致すれば移動)。
    /// Finder のカットの判定は非公開の API なので、Finder へ貼るとコピーになる(検討メモ §3.2)。
    func cut(_ entries: [FileBrowserEntry]) {
        // カットは移動の前段なので、読み取り専用の間は断る(ペーストボードにも書かない)。
        guard !isReadOnly else { return }
        write(entries, cut: true)
    }

    /// ペーストボードにファイルがあるか(メニューの淡色の判定。ファイルシステムには触らない)。
    var canPaste: Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: Self.fileURLOptions)
    }

    /// ⌘V(`forceMove` なら ⌥⌘V「ここに項目を移動」)。`folder` へ貼る。
    ///
    /// カットした集合と**ペーストボードの集合がそのまま一致したときだけ移動**(他のアプリで別のものを
    /// コピーした後に、前のカットの記憶で移動してしまわない)。移動したらカットの記憶を消す。
    /// 同じフォルダへのコピーは「両方残す」で複製にする(Finder の「のコピー」に当たる。名前は `name 2`)。
    ///
    /// **Finder などほかのアプリでコピーした項目も、許可の無い場所から貼れる**(2026-09-14、許可を持たない Debug で実測)。
    /// ペーストボードから読んだ URL には、**その項目自身**への読み書きの許可が付く(フォルダなら中身ごと)。
    /// 拡張を添えずに型のバイト列だけを置いた URL でも同じだったので、付けているのは書き手ではなくペーストボードの側。
    /// 親フォルダへの許可は付かないが、⌥⌘V の移動は通る(元の削除は項目自身の許可で足りる)。
    /// ただし**その移動の取り消しは、元のフォルダへ書けず「アクセス権がありません」で失敗する**(運んだものは宛先に残る)。
    /// なので移動の前に確かめ、戻せない項目があれば「取り消せません」と尋ねる(`transfer` の中。2026-09-14)。
    @discardableResult
    func paste(into folder: URL, forceMove: Bool = false) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let urls = readPasteboardURLs()
        guard !urls.isEmpty else { return Task {} }
        // カットの記憶はアプリで 1 つ(別のウインドウでカットしたものも移動になる。FileCutClipboard の型コメント)。
        let clipboard = state?.cutClipboard
        clipboard?.validate(against: pasteboard)
        let cutPaths = clipboard?.paths ?? []
        let isMove = forceMove || (!cutPaths.isEmpty && Self.paths(of: urls) == cutPaths)
        // カットの記憶を下ろすのは**移動を実際に始めるとき**(2026-09-21 の監査の L2)。以前はここで下ろしていたので、確認
        // (ロック・取り消せない移動)で止めた・確認の最中に読み取り専用やファイルブラウザ OFF へ切り替えて捨てられた・開いている
        // 本で断られた、どの場合も覚えだけが消え、もう一度 ⌘V するとコピーになった。
        guard !isReadOnly else { return Task {} }
        return transfer(
            moving: isMove ? urls : [], copying: isMove ? [] : urls, to: folder,
            releasingCut: isMove ? clipboard.map { ($0, cutPaths) } : nil
        )
    }

    /// 移動またはコピー(ペースト)。
    @discardableResult
    func transfer(_ urls: [URL], to folder: URL, isMove: Bool) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        return transfer(moving: isMove ? urls : [], copying: isMove ? [] : urls, to: folder)
    }

    /// ドラッグ&ドロップ(段階4b)。移動とコピーが混ざった 1 回のドロップは**1 回の取り消しで戻る**
    /// (`CompositeFileCommand`。検討メモ §9)。
    @discardableResult
    func drop(_ plan: FileDropPlan, into folder: URL) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        return transfer(moving: plan.moves, copying: plan.copies, to: folder)
    }

    /// - Parameter releasingCut: 移動を始めるときに下ろすカットの記憶と、ペーストの時点の中身(`paste`)。
    private func transfer(
        moving moves: [URL], copying copies: [URL], to folder: URL,
        releasingCut: (clipboard: FileCutClipboard, paths: Set<String>)? = nil
    ) -> Task<Void, Never> {
        enqueue { [weak self] in
            guard let self else { return }
            let destinationPath = FileBrowserState.id(for: folder)
            let isInDestination = { (url: URL) in FileBrowserState.id(for: url.deletingLastPathComponent()) == destinationPath }
            // 自分のフォルダへの移動は何もしない(エンジンの決まり)ので、同じフォルダの項目は外す。
            var movers = moves.filter { !isInDestination($0) }
            guard !self.refusesBecauseOpenInViewer(movers), !self.refusesProtectedLocation(movers) else { return }
            let duplicates = copies.filter(isInDestination)
            var copiers = copies.filter { !isInDestination($0) }
            // **ロックされた項目の移動は先に尋ねる**(2026-09-14。以前は OS が断って「権限がありません」と出るだけだった)。
            // 「続ける」ならロックを外して運び、運んだ先で掛け直す。「ロックされた項目をスキップ」なら外す。
            var unlocksMovers = false
            if !movers.isEmpty {
                let candidates = movers
                let locked = await FileSystem.run { access in
                    let mounts = FileSystem.volumes()
                    return candidates.filter { FileOperationService.movingIsBlockedByLock($0, to: folder, mounts: mounts, access: access) }
                }
                if !locked.isEmpty {
                    switch await self.asking(openBookCheck: movers, { await $0.confirmLockedItems(locked, totalCount: movers.count + copies.count, action: .move) }) ?? .stop {
                    case .proceed:
                        unlocksMovers = true
                    case .skipLocked:
                        let lockedSet = Set(locked)
                        movers.removeAll { lockedSet.contains($0) }
                    case .stop:
                        return
                    }
                }
            }
            // **取り消しで戻せない移動は、先に尋ねる**(2026-09-14、ユーザー決定)。Finder などでコピーした許可の無い場所の
            // 項目は、項目自身の許可で移動できてしまうが、元のフォルダへは書けないので ⌘Z が「アクセス権がありません」で
            // 失敗する(paste のコメント)。「移動」なら取り消しに積まない(積むと ⌘Z が失敗の報告になるだけ)、
            // 「コピー」なら戻せない項目だけをコピーに変える(戻せる項目は移動のまま、全体を 1 回で取り消せる)。
            var movesAreUndoable = true
            if !movers.isEmpty {
                let canPutBack = self.canPutBack
                let candidates = movers
                let stranded = await FileSystem.run { access in candidates.filter { !canPutBack($0, access) } }
                if !stranded.isEmpty {
                    switch await self.asking(openBookCheck: movers, { await $0.confirmIrreversibleMove(of: stranded, totalCount: movers.count + copies.count) }) ?? .stop {
                    case .move:
                        movesAreUndoable = false
                    case .copy:
                        let strandedSet = Set(stranded)
                        movers.removeAll { strandedSet.contains($0) }
                        copiers += stranded
                    case .stop:
                        return
                    }
                }
            }
            let cancellation = Cancellation()
            let options = self.transferOptions(policy: .ask, cancellation: cancellation)
            var commands: [any FileCommand] = []
            if !movers.isEmpty {
                var moveOptions = options
                moveOptions.unlockingLocked = unlocksMovers
                commands.append(MoveFilesCommand(
                    items: movers, destination: folder, options: moveOptions, isUndoable: movesAreUndoable, fileOps: self.fileOps
                ))
            }
            if !duplicates.isEmpty {
                // 同じフォルダへのコピーは複製(「両方残す」。Finder の「のコピー」に当たる)。
                var duplicate = options
                duplicate.conflictPolicy = .keepBoth
                commands.append(CopyFilesCommand(items: duplicates, destination: folder, options: duplicate, fileOps: self.fileOps))
            }
            if !copiers.isEmpty {
                commands.append(CopyFilesCommand(items: copiers, destination: folder, options: options, fileOps: self.fileOps))
            }
            guard !commands.isEmpty else { return }
            let urls = movers + duplicates + copiers
            let count = urls.count
            // 題は、移すものと写すものの両方があれば「移動とコピー」(2026-10-04 の監査 FBA-12。以前は 1 つでも写すものがあれば
            // 「コピー」で、移動が混ざっていても取り消しの題・進捗の題が「コピー」になった。取り消しの中身は正しかった)。
            let kind = TransferKind(moves: !movers.isEmpty, copies: !duplicates.isEmpty || !copiers.isEmpty)
            let command: any FileCommand = commands.count == 1
                ? commands[0]
                : CompositeFileCommand(displayName: Self.transferName(count: count, kind: kind), children: commands)
            let title = Self.activityTitle(count: count, kind: kind)
            // ここから先は運ぶ(途中で中止しても、運び終えたぶんはもう移っている)。
            releasingCut?.clipboard.clear(ifHolding: releasingCut?.paths ?? [])
            await self.run(command, title: title, cancellation: cancellation, affected: [folder] + urls.map { $0.deletingLastPathComponent() }) { result in
                // 運んだものを選ぶ(今のフォルダへ貼ったとき)。
                let placed = commands.flatMap { child -> [URL] in
                    (child as? MoveFilesCommand)?.outcome.receipts.map(\.destination)
                        ?? (child as? CopyFilesCommand)?.outcome.receipts.map(\.destination) ?? []
                }
                return placed
            }
        }
    }

    // MARK: - ゴミ箱

    /// ⌘⌫。ゴミ箱の無い場所(ネットワーク共有)が混ざっていれば、「すぐに削除されます」と確認してから
    /// 完全に削除する(決定事項 Q4。取り消せない)。
    @discardableResult
    func moveToTrash(_ entries: [FileBrowserEntry]) -> Task<Void, Never> {
        remove(entries, immediately: false)
    }

    /// 右クリックで ⌥ を押している間の「すぐに削除…」(Finder と同じ。2026-09-23)。ゴミ箱があっても使わず、
    /// **必ず確認してから**完全に削除する(取り消せない)。
    @discardableResult
    func deleteImmediately(_ entries: [FileBrowserEntry]) -> Task<Void, Never> {
        remove(entries, immediately: true)
    }

    private func remove(_ entries: [FileBrowserEntry], immediately: Bool) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let selected = entries.filter { !$0.isVolume }.map(\.url)
        return enqueue { [weak self] in
            guard let self, !selected.isEmpty, !self.refusesBecauseOpenInViewer(selected) else { return }
            // **列の順番が来た時点でまだ在る項目だけ**を相手にする(2026-09-23 の実機確認)。「すぐに削除…」の確認を出している間も
            // メニューバーの項目は押せるので、同じ項目への 2 回目の依頼が列に並び、1 回目で消えた後に「もう無い項目を削除しますか」と
            // 尋ね、承諾すると「見つかりませんでした」になっていた。受け付けた時点で在ったものが消えているのは、先に並んだ操作か
            // 外で消されたか ―― どちらも尋ねる相手ではない。1 つも残らなければ黙って終える(消したいものはもう無い)。
            let remaining = await FileSystem.run { _ in selected.filter { FileOperationService.itemExists(at: $0) } }
            guard !remaining.isEmpty else { return }
            // ボリュームそのもの・ボリュームがマウントされているフォルダは、確認を出す前に断る(2026-09-23 の 3 回目の監査の高 1。
            // 画面は淡色にしている ―― `FileBrowserActions.canChange`。消すエンジンも断る)。ゴミ箱の無い共有のマウントポイントを
            // 「ゴミ箱に入れる」も、ここで止まる。
            let mountPoints = await FileSystem.run { access in
                let mounts = FileSystem.volumes()
                return remaining.filter { FileOperationService.containsMountPoint($0, mounts: mounts, access: access) }
            }
            if let volume = mountPoints.first {
                self.presenter?.showProblem(FileBrowserProblem(
                    title: FileOperationError.volumeCannotBeDeleted(volume).localizedDescription,
                    message: String(localized: "To remove it, eject it in the Finder.", language: AppLanguage.currentLocale)
                ))
                return
            }
            // macOS が要るフォルダ(ホームとその標準のフォルダなど)は、確認を出す前に断る(2026-10-04 の監査 FBA-11。画面は淡色 ――
            // `FileBrowserActions.canChange`。エンジンも断る)。
            guard !self.refusesProtectedLocation(remaining) else { return }
            var urls = remaining
            let hasTrash = self.hasTrash
            let canTrash = immediately
                ? false
                : await FileSystem.run { _ in TrashAvailability.hasTrash(forAll: selected, using: hasTrash) }
            if !canTrash {
                // **完全に削除するなら、親を変える許可の無い項目は確認を出す前に断る**(2026-10-04 の監査 FBA-11、実測: 書き込めない親の
                // 中のフォルダは、中身を全部消した後で「削除できませんでした」になり、フォルダだけが空で残った)。エンジンも消す前に断るが、
                // 確認で「削除」を押させてから断るより先に知らせる。ゴミ箱へ送るほうは見ない(改名なので、許可が無ければ何も動かない)。
                let deleting = urls
                let refusal = await FileSystem.run { (access: borrowing FileAccess) -> FileOperationError? in
                    // 最初に断る 1 件で止める(`lazy` の閉包は逃げるので取っ手を捕まえられない ―― 素の繰り返しで書く)。
                    for item in deleting {
                        if let refusal = FileOperationService.removalRefusal(for: item, access: access) { return refusal }
                    }
                    return nil
                }
                if let refusal {
                    self.presenter?.showProblem(FileBrowserProblem(title: refusal.localizedDescription, message: "", presentation: .finderDialog))
                    return
                }
                let reason: ImmediateDeletionReason = immediately ? .requested : .noTrash
                guard await self.asking(openBookCheck: urls, { await $0.confirmImmediateDeletion(of: urls, reason: reason) }) == true else { return }
            }
            // ロックされた項目は確認してから(Finder と同じ「続ける / 中止」)。ゴミ箱へ送るなら項目自身のロックだけが
            // 邪魔をする(中にロックされた項目があるフォルダは送れる。実測)が、完全に削除するなら中の項目も見る。
            let candidates = urls
            let locked = await FileSystem.run { _ in
                candidates.filter { canTrash ? FileOperationService.isLocked($0) : FileOperationService.containsLockedItem($0) }
            }
            var unlocking = false
            if !locked.isEmpty {
                let action: LockedItemAction = canTrash ? .trash : .deleteImmediately
                switch await self.asking(openBookCheck: urls, { await $0.confirmLockedItems(locked, totalCount: urls.count, action: action) }) ?? .stop {
                case .proceed:
                    unlocking = true
                case .skipLocked:
                    let lockedSet = Set(locked)
                    urls.removeAll { lockedSet.contains($0) }
                    guard !urls.isEmpty else { return }
                case .stop:
                    return
                }
            }
            let command: any FileCommand = canTrash
                ? TrashFilesCommand(items: urls, unlockingLocked: unlocking, fileOps: self.fileOps)
                : DeleteFilesImmediatelyCommand(items: urls, unlockingLocked: unlocking, fileOps: self.fileOps)
            let locale = AppLanguage.currentLocale
            let title = canTrash
                ? (urls.count == 1
                    ? String(format: String(localized: "Moving “%@” to the Trash…", language: locale), urls[0].lastPathComponent)
                    : String(format: String(localized: "Moving %lld items to the Trash…", language: locale), urls.count))
                : (urls.count == 1
                    ? String(format: String(localized: "Deleting “%@”…", language: locale), urls[0].lastPathComponent)
                    : String(format: String(localized: "Deleting %lld items…", language: locale), urls.count))
            await self.run(command, title: title, cancellation: nil, affected: urls.map { $0.deletingLastPathComponent() }) { _ in [] }
        }
    }

    // MARK: - 新規フォルダ・名前の変更

    /// 新規フォルダ。作ったら選んで、名前の編集を始めてもらう(`state.requestRename`)。
    @discardableResult
    func newFolder(in folder: URL) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        return enqueue(title: String(localized: "Creating a New Folder…", language: AppLanguage.currentLocale)) { [weak self] in
            guard let self else { return }
            let existing = await Self.names(in: folder) ?? []
            let name = FileNameValidation.untitledFolderName(existing: existing)
            let url = folder.appendingPathComponent(name, isDirectory: true)
            let command = CreateFolderCommand(url: url, fileOps: self.fileOps)
            await self.run(command, title: nil, cancellation: nil, affected: [folder]) { _ in [url] }
            if let state = self.state, FileBrowserState.id(of: state.currentFolder) == FileBrowserState.id(for: folder),
               await FileSystem.run({ _ in FileOperationService.itemExists(at: url) }) {
                state.requestRename(FileBrowserState.id(for: url))
            }
        }
    }

    /// 「エイリアスを作成」(2026-10-01)。選んだ項目のそれぞれの隣に Finder と同じ名前で作り(`FinderAliasName`)、作ったものを選ぶ
    /// (Finder と同じく名前の編集は始めない)。全体で 1 回の取り消し(作ったエイリアスをゴミ箱へ)。ボリュームそのものは外す。
    @discardableResult
    func makeAliases(_ entries: [FileBrowserEntry]) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let items = entries.filter { !$0.isVolume }.map(\.url)
        return enqueue(title: String(localized: "Making Aliases…", language: AppLanguage.currentLocale)) { [weak self] in
            guard let self, !items.isEmpty else { return }
            let command = MakeAliasesCommand(items: items, fileOps: self.fileOps)
            let affected = Array(Set(items.map { $0.deletingLastPathComponent() }))
            await self.run(command, title: nil, cancellation: nil, affected: affected) { _ in command.receipts.map(\.destination) }
        }
    }

    /// 名前の変更(インラインの編集が確定したとき)。同じ名前なら何もしない。
    @discardableResult
    func rename(_ entry: FileBrowserEntry, to newName: String) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let url = entry.url
        let renamingTitle = String(
            format: String(localized: "Renaming “%@”…", language: AppLanguage.currentLocale), url.lastPathComponent
        )
        return enqueue(title: renamingTitle) { [weak self] in
            guard let self else { return }
            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != url.lastPathComponent, !self.refusesBecauseOpenInViewer([url]), !self.refusesProtectedLocation([url]) else { return }
            // Finder と同じ確認(2026-10-24、ユーザー決定): ドットで始まる名前・拡張子の変更・同じ名前。断ったら打った名前のまま
            // 編集へ戻す(Finder も戻す)。
            guard let newName = await self.confirmedRenameName(for: entry, typed: newName) else { return }
            // ロックされた項目は尋ねてから(移動と同じ。2026-09-14)。
            var unlocking = false
            if await FileSystem.run({ _ in FileOperationService.isLocked(url) }) {
                guard await self.asking(openBookCheck: [url], { await $0.confirmLockedItems([url], totalCount: 1, action: .rename) }) == .proceed else { return }
                unlocking = true
            }
            let command = RenameFileCommand(item: url, newName: newName, unlockingLocked: unlocking, fileOps: self.fileOps)
            await self.run(command, title: nil, cancellation: nil, affected: [url.deletingLastPathComponent()]) { [weak self] _ in
                // **名前を変えた項目がまだ選ばれているときだけ**選び直す(2026-09-14)。アイコン表示で編集中に余白をクリックすると、
                // 焦点が外れて確定する間に余白のクリックが選択を外すが、確定した名前の変更が済んでから選び直していたので、
                // 選択が外れなかった(計画 §4.10)。Return で確定したときは選ばれたままなので、今までどおり選ぶ。
                guard self?.state?.selection.contains(FileBrowserState.id(for: url)) == true else { return [] }
                return command.receipt.map { [$0.renamed] } ?? []
            }
        }
    }

    /// インラインの名前の変更で Finder が出す確認を出し、変える名前を返す。やめたら nil(打った名前のまま編集へ戻してある)。
    ///
    /// - ドットで始まる名前(元はドットで始まらない): 隠しファイルを出していなければ「“.”(ドット)で始まる名前はシステムだけが
    ///   使用できます。」(OK)で断り、出していれば「…使ってもよろしいですか?」(キャンセル / ドットを使用)で尋ねる(Finder と同じ ――
    ///   隠しファイルを出していない Finder は断った。2026-10-24 に実測)。
    /// - 拡張子を変える・消す(フォルダは除く): 「拡張子を“.zip”から“.cbz”に変更してもよろしいですか?」(“.zip”を保持 / “.cbz”を使用)。
    ///   保持なら、打った名前の後ろに元の拡張子を足す(Finder と同じ)。
    /// - 同じ名前の項目がある: 「名前“…”はすでに使用されています。別の名前を選んでください。」(OK)のあと編集へ戻す。以前は名前の変更を
    ///   走らせてから操作ウインドウの行で「同じ名前の項目がすでにあります」と知らせ、編集には戻らなかった。
    private func confirmedRenameName(for entry: FileBrowserEntry, typed: String) async -> String? {
        let url = entry.url
        let original = url.lastPathComponent
        // 確かめるのは**実際に付く名前**(前後の空白を落とした名前 ―― RenameFileCommand は FileNameValidation.validated で落としてから
        // 変える)。打ったままの名前で確かめると、末尾に空白を足しただけの「別の本.zip␣」が拡張子を消す確認になり、「保持」で
        // 「別の本.zip .zip」という名前になった(2026-10-24 のレビューで指摘、実機で再現)。編集へ戻すときだけ打ったままの文字を使う。
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        func backToEditing() -> String? {
            state?.requestRename(entry.id, text: typed)
            return nil
        }
        // 空の名前は確かめずに渡す(名前の変更が「使えない名前」として断る。拡張子を消す確認を出さない)。
        if name.isEmpty { return name }
        if name.hasPrefix("."), !original.hasPrefix(".") {
            let allowsUse = state?.showsHiddenFiles ?? false
            guard await asking({ await $0.confirmLeadingDot(allowsUse: allowsUse) }) == true else { return backToEditing() }
        }
        if !entry.isNavigableFolder, state?.preferences?.fileBrowserWarnsBeforeChangingExtension ?? true {
            let oldExtension = (original as NSString).pathExtension
            let newExtension = (name as NSString).pathExtension
            if !oldExtension.isEmpty, oldExtension != newExtension {
                switch await asking({ await $0.confirmExtensionChange(from: oldExtension, to: newExtension) }) {
                case .use?: break
                case .keep?: name += "." + oldExtension
                case nil: return nil
                }
            }
        }
        // 「保持」で元の名前に戻った(拡張子を消して保持した)。何も変わらないので変えない ―― 以前はそのまま名前の変更を走らせ、
        // 何も変えていない「名前の変更」が取り消しに積まれた(2026-10-24 のレビュー、実機で再現)。
        if name == original { return nil }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        let taken = await FileSystem.run { access in
            FileOperationService.itemExists(at: target) && !FileOperationService.isSameEntry(url, target, access: access)
        }
        if taken {
            await presenter?.reportNameTaken(name)
            return backToEditing()
        }
        return name
    }

    // MARK: - 一括リネーム(段階 5)

    /// 複数の項目の「名前を変更…」。シートで方式を尋ね、Finder と同じ規則で名前を決めて(BulkRename)、全体を 1 回の取り消しで戻せる形で変える。
    ///
    /// 番号は**表示順**(`state.entries` の並び)に振る。選択は集合なので、渡された順のままだと Finder と違う順に番号が付く
    /// (qooLibrary で踏んだ)。名前は**押した時点で**決め直す(シートを開いている間にフォルダが変わっても、日付が進んでも、
    /// 付くのは押した瞬間の結果)。
    @discardableResult
    func bulkRename(_ entries: [FileBrowserEntry]) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let order = Dictionary((state?.entries ?? []).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let targets = entries.filter { !$0.isVolume }
            .enumerated()
            .sorted { (order[$0.element.id] ?? Int.max, $0.offset) < (order[$1.element.id] ?? Int.max, $1.offset) }
            .map(\.element.url)
        return enqueue { [weak self] in
            guard let self, let state = self.state, let first = targets.first else { return }
            guard !self.refusesBecauseOpenInViewer(targets), !self.refusesProtectedLocation(targets) else { return }
            let folder = first.deletingLastPathComponent()
            let folderID = FileBrowserState.id(for: folder)
            guard targets.allSatisfy({ FileBrowserState.id(for: $0.deletingLastPathComponent()) == folderID }) else { return }
            let names = targets.map(\.lastPathComponent)
            guard let existing = await Self.names(in: folder) else { return }
            let request = BulkRenameRequest(names: names, existingNames: existing, settings: state.bulkRenameSettings)
            guard let settings = await self.asking(openBookCheck: targets, { await $0.requestBulkRename(request) }) ?? nil else { return }
            state.bulkRenameSettings = settings
            let locale = AppLanguage.currentLocale
            let mode = settings.mode(locale: locale)
            guard BulkRename.canApply(mode) else { return }
            // シートを開いている間に Finder などで変わっていてもよいよう、押した時点の中身で決め直す。
            let current = await Self.names(in: folder) ?? existing
            let plan = BulkRename.plan(names: names, existingNames: current, mode: mode, locale: locale)
            if let problem = BulkRename.firstProblem(in: plan), let reason = problem.problem {
                // シートが押させないはずだが、決め直した結果で出たときの受け皿。何も変えない(Finder と同じ)。
                self.presenter?.showProblem(FileBrowserProblem(
                    title: String(localized: "The items couldn’t be renamed.", language: locale),
                    message: reason.message(for: problem.originalName, locale: locale)
                ))
                return
            }
            var renames = zip(targets, plan).filter { $0.1.isChanged }.map { (item: $0.0, newName: $0.1.newName) }
            guard !renames.isEmpty else { return }
            // ロックされた項目は尋ねてから(1 件の名前の変更と同じ)。
            let candidates = renames.map(\.item)
            let locked = await FileSystem.run { _ in candidates.filter { FileOperationService.isLocked($0) } }
            var unlocking = false
            if !locked.isEmpty {
                switch await self.asking(openBookCheck: targets, { await $0.confirmLockedItems(locked, totalCount: renames.count, action: .rename) }) ?? .stop {
                case .proceed:
                    unlocking = true
                case .skipLocked:
                    let lockedSet = Set(locked)
                    renames.removeAll { lockedSet.contains($0.item) }
                    guard !renames.isEmpty else { return }
                case .stop:
                    return
                }
            }
            let cancellation = Cancellation()
            let sink = progressSink()
            let command = BulkRenameFileCommand(
                renames: renames, unlockingLocked: unlocking, progress: sink, cancellation: cancellation, fileOps: self.fileOps
            )
            let title = String(format: String(localized: "Renaming %lld items…", language: locale), renames.count)
            await self.run(command, title: title, cancellation: cancellation, affected: [folder]) { _ in
                command.receipts.map(\.renamed)
            }
        }
    }

    // MARK: - 圧縮・展開(段階 6)

    /// 限度(伸長爆弾よけ)。**テストで小さくする口。**
    var extractionLimits = ArchiveExtractionLimits.standard

    /// 「ここに圧縮」(`choosingDestination` なら「保存先を選んで圧縮…」)。同じフォルダの項目を 1 つの zip に固める。
    /// 拡張子は環境設定(zip / cbz)。名前は 1 件ならその名前、複数ならフォルダの名前(ZipCompressor.archiveBaseName)。
    @discardableResult
    /// - Parameter items: 実際に入れるもの(エイリアスを先の実体に置き換えたもの。`FileBrowserActions.compress`)。nil なら `entries` そのもの。
    ///   zip の置き場所と「同じフォルダ」の検査は**選んだ項目**(`entries`)で行い、zip の名前は入れるものから付ける。
    func compress(_ entries: [FileBrowserEntry], items: [URL]? = nil, choosingDestination: Bool = false) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let selected = entries.filter { !$0.isVolume }.map(\.url)
        let urls = items ?? selected
        let fileExtension = state?.preferences?.fileBrowserCompressionFormat.fileExtension ?? "zip"
        return enqueue { [weak self] in
            guard let self, let first = urls.first, let anchor = selected.first else { return }
            let parent = anchor.deletingLastPathComponent()
            let parentID = FileBrowserState.id(for: parent)
            guard selected.allSatisfy({ FileBrowserState.id(for: $0.deletingLastPathComponent()) == parentID }) else { return }
            var destination = parent
            if choosingDestination {
                guard let chosen = await self.asking({ await $0.chooseDestinationFolder(for: .compress(count: urls.count), startingAt: parent) }) ?? nil
                else { return }
                destination = chosen
            }
            let cancellation = Cancellation()
            // 名前: 1 つなら入れるものの名前(エイリアスなら先の実体の名前)、複数なら選んだ項目のフォルダの名前。
            let command = CompressFilesCommand(
                items: urls, destination: destination, baseName: ZipCompressor.archiveBaseName(for: urls.count == 1 ? urls : selected),
                fileExtension: fileExtension, progress: self.progressSink(), cancellation: cancellation, fileOps: self.fileOps
            )
            let locale = AppLanguage.currentLocale
            let title = urls.count == 1
                ? String(format: String(localized: "Compressing “%@”…", language: locale), first.lastPathComponent)
                : String(format: String(localized: "Compressing %lld items…", language: locale), urls.count)
            await self.run(command, title: title, cancellation: cancellation, affected: [destination]) { _ in
                command.receipt.map { [$0.destination] } ?? []
            }
        }
    }

    /// 「ここに展開」「〈名前〉に展開」(`choosingDestination` なら「展開先を選んで展開…」。置き方は `placement`)。
    /// 書庫でない項目は外す。1 冊ずつ順に展開し、全体で 1 回の取り消し。
    /// - Parameter archives: 展開する書庫(記号リンク・エイリアスを解いた先。`FileBrowserActions.extract`)。nil なら `entries` の書庫。
    ///   展開先は**選んだ項目のあるフォルダ**(リンクなら先ではなくリンクの隣。利用者が見ている場所)。
    @discardableResult
    func extract(
        _ entries: [FileBrowserEntry], archives: [URL]? = nil, placement: ArchiveExtractor.Placement,
        choosingDestination: Bool = false
    ) -> Task<Void, Never> {
        guard !isReadOnly else { return Task {} }
        let archives = archives ?? entries.filter(\.isExtractableArchive).map(\.url)
        let anchor = entries.first?.url
        let limits = extractionLimits
        return enqueue { [weak self] in
            guard let self, let first = archives.first, let anchor else { return }
            var destination = anchor.deletingLastPathComponent()
            if choosingDestination {
                let startingFolder = destination
                guard let chosen = await self.asking({
                    await $0.chooseDestinationFolder(for: .extract(count: archives.count), startingAt: startingFolder)
                }) ?? nil else { return }
                destination = chosen
            }
            let cancellation = Cancellation()
            let command = ExtractArchivesCommand(
                archives: archives, destination: destination, placement: placement, limits: limits,
                progress: self.progressSink(), cancellation: cancellation, fileOps: self.fileOps
            )
            let locale = AppLanguage.currentLocale
            let title = archives.count == 1
                ? String(format: String(localized: "Extracting “%@”…", language: locale), first.lastPathComponent)
                : String(format: String(localized: "Extracting %lld archives…", language: locale), archives.count)
            await self.run(command, title: title, cancellation: cancellation, affected: [destination]) { _ in
                command.receipts.map(\.destination)
            }
        }
    }

    /// 帯へ繋ぐ進捗の受け口。**最新の 1 件だけを、間を空けてメインアクターへ渡す**(`ProgressRelay`。2026-09-15 の実機検証)。
    /// 以前は報告ごとに `Task { @MainActor }` を作っていたので、小さなファイルが多い移動(項目ごとに始まり・最初のバイト・終わりを間引かずに
    /// 報告する ―― 4000 件で約 1 万回)でメインが報告の列に追いつかず、帯のバーが実際より大きく遅れた(件数 20% のときバー 7%)。
    /// 作った Task どうしの順番も保証されないので、古い値が新しい値を上書きしうる。
    private func progressSink() -> ProgressSink {
        let relay = ProgressRelay()
        return ProgressSink { [weak self] progress in
            relay.push(progress) { [weak self] latest in self?.report(latest, from: relay) }
        }
    }

    /// フォルダの中の名前全部(隠しファイルを含む)。読めなければ nil。
    private nonisolated static func names(in folder: URL) async -> Set<String>? {
        await FileSystem.run { access in
            (try? access.list(folder, ListOptions(includesHidden: true, childFailure: .fail))).map { Set($0.map(\.name)) }
        }
    }

    // MARK: - 進捗の帯

    /// 帯の中止ボタン。次の区切り(項目の境目・copyfile の callback)で止まる。
    func cancelActivity() {
        activityCancellation?.request()
    }

    /// 走っている(または待っている)操作が全部終わるまで待つ。**テストのための口。**
    func settle() async {
        while let task = queueTail {
            await task.value
            if queueTail == task { return }
        }
    }

    // MARK: - 下請け

    /// 前の操作が終わってから `work` を始める。
    ///
    /// - Parameter title: 順番が来てから実行(`run`)が帯を出すまでの間 ―― 確かめ・数え上げ・ロックの確認などの前段 ―― に出す帯の題
    ///   (2026-10-06 の応答性の点検 R6-2。以前は帯を出すのが `run` だけで、別ボリュームへの移動のロックの確認(木を全部歩く)・
    ///   ネットワーク上のゴミ箱の有無の問い合わせ・一括リネームの前のフォルダの列挙の間は何も出ず、名前の変更・新規フォルダ・
    ///   エイリアスは実行の間も帯が出なかった)。帯は猶予(`activityRevealDelay`)を過ぎてから出るので、すぐ済む前段では出ない。
    ///   `run` が自分の帯を出せば、その帯に替わる。
    @discardableResult
    private func enqueue(title: String? = nil, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = queueTail
        let preparingTitle = title ?? String(localized: "Preparing…", language: AppLanguage.currentLocale)
        // **並んでいる間も自分と状態を持っておく**(2026-09-15 の 3 回目の監査)。仕事の閉包は `[weak self]` で、状態は弱く持つので、以前は
        // 走っている操作の途中でウインドウを閉じると、後ろに並んでいた操作(ペースト・取り消し)が確認も報告も無く捨てられていた
        // (`detachFromWindow` の「並んでいる操作は止めない」と食い違う)。持つのは並んだ仕事が終わるまでだけ。
        let state = state
        // 前の操作を待つか。待たないなら受け付けた時点で始まっている(Task へ移るのは実装の都合)。
        let waitsForPrevious = pendingWorkCount > 0
        pendingWorkCount += 1
        updateQueuedOperationCount()
        // 並んでいる間も数える(⌘Q で、並んでいた操作も黙って捨てられないように)。
        let workToken = runningWork?.begin()
        let task = Task { @MainActor [self] in
            await previous?.value
            // 並んでいる間に読み取り専用を ON にした(ファイルブラウザ機能を OFF にした)なら始めない(型コメント「読み取り専用モード」)。
            // ここに並ぶのはどれもファイルを変える操作。
            if !waitsForPrevious || !isReadOnly {
                let preparing = beginActivity(title: preparingTitle, cancellation: nil)
                preparingActivityID = preparing
                await work()
                endActivity(preparing)
                if preparingActivityID == preparing { preparingActivityID = nil }
            }
            pendingWorkCount -= 1
            updateQueuedOperationCount()
            if let workToken { runningWork?.end(workToken) }
            _ = (self, state)
        }
        queueTail = task
        return task
    }

    /// 前段の帯(`enqueue` の title)の id。尋ねている間は下げる(`asking`)。
    private var preparingActivityID: UUID?

    private func updateQueuedOperationCount() {
        let queued = max(0, pendingWorkCount - 1)
        if queuedOperationCount != queued { queuedOperationCount = queued }
    }

    /// コマンドを積み場所で実行し、帯・読み直し・選択・報告までを済ませる。
    ///
    /// - Parameter placed: 成功後に選ぶ項目(今のフォルダの中のものだけが効く)。
    private func run(
        _ command: any FileCommand, title: String?, cancellation: Cancellation?, affected: [URL],
        placed: (FileCommandResult?) -> [URL]
    ) async {
        guard let stack = commandStack else { return }
        let token = title.map { beginActivity(title: $0, cancellation: cancellation) }
        var problem: FileBrowserProblem?
        var result: FileCommandResult?
        do {
            result = try await stack.run(command)
            problem = result.flatMap { FileBrowserProblem.afterRun($0, operationName: command.displayName) }
        } catch let rollback as CompositeRollbackError {
            problem = FileBrowserProblem(
                title: rollback.localizedDescription, message: FileBrowserProblem.listing(rollback.failures), presentation: .row(item: nil)
            )
        } catch {
            if !FileCommandStack.isCancellation(error) {
                problem = FileBrowserProblem.failure(error, operationName: command.displayName, items: command.primaryItems)
            }
        }
        if let token { endActivity(token) }
        didChangeFileSystem(affected: affected, selecting: placed(result))
        // **帯を片付けてから見せる**(型コメント)。
        if let problem { presenter?.showProblem(problem) }
    }

    private func beginActivity(title: String, cancellation: Cancellation?, id: UUID = UUID()) -> UUID {
        activityCancellation = cancellation
        let delay = activityRevealDelay
        let pending = FileBrowserActivity(id: id, title: title, progress: FileOperationProgress(), isCancellable: cancellation != nil)
        pendingActivity = pending
        // 帯が既に出ていれば(前段の帯から実行の帯へ替わる)、猶予を置かずに差し替える ―― 古い題のまま中止ボタンも無い帯を 400ms
        // 残さない(コードレビュー)。
        if activity != nil { activity = pending }
        // 猶予は `DispatchQueue.main.asyncAfter` で計る(CLAUDE.md「待ちを見せる」の決まり。2026-10-11 の規約監査 ―― 以前の `Task.sleep`
        // は協調スレッドプールが塞がっていると発火せず、まさに待ちが長いとき(応答しない共有へのコピー)に帯が出なかった)。
        DispatchQueue.main.asyncAfter(deadline: .now() + delay.fileIOSeconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let pending = self.pendingActivity, pending.id == id else { return }
                self.activity = pending
            }
        }
        return id
    }

    /// 帯を出す前(猶予の間)の進捗もここへ溜める(出した瞬間から正しい数字を見せる)。
    private var pendingActivity: FileBrowserActivity? {
        didSet {
            if activity != nil, let pendingActivity, activity?.id == pendingActivity.id { activity = pendingActivity }
        }
    }

    private func endActivity(_ id: UUID) {
        guard pendingActivity?.id == id else { return }
        pendingActivity = nil
        activity = nil
        activityCancellation = nil
    }

    /// - Parameter relay: 報告を運んだ中継。**最初に届けた帯の操作に結び付け、別の操作の帯へは入れない**(2026-09-15 の 4 回目の監査)。
    ///   中継は 50ms 空けて渡すので、終わった操作の最後の報告が、すぐ後に始まった次の操作の帯へ入り、その数字を上書きしえた。
    private func report(_ progress: FileOperationProgress, from relay: ProgressRelay) {
        // 前段の帯(「準備しています…」)は進み具合を受けない ―― 前の操作の最後の報告が、次の操作の前段の帯に入らないように(コードレビュー)。
        guard var pending = pendingActivity, pending.id != preparingActivityID else { return }
        if let bound = relay.activityID, bound != pending.id { return }
        relay.activityID = pending.id
        if pending.bytesStartedAt == nil, progress.completedBytes > 0 { pending.bytesStartedAt = Date() }
        pending.progress = progress
        pendingActivity = pending
    }

    private func transferOptions(policy: ConflictPolicy, cancellation: Cancellation) -> FileOperationOptions {
        let sink = progressSink()
        return FileOperationOptions(
            conflictPolicy: policy,
            conflictResolver: { [weak self] conflict in
                // 尋ねる相手がいない(ウインドウを閉じた後)なら、黙ってスキップせずに残りを止める(2026-09-14 の 2 回目の監査 12)。
                guard let self, let presenter = self.presenter else {
                    cancellation.request()
                    return ConflictDecision(.skip)
                }
                let hasTrash = self.hasTrash
                let folder = conflict.destination.deletingLastPathComponent()
                let deletesImmediately = await FileSystem.run { _ in !hasTrash(folder) }
                var answer = await presenter.resolveConflict(conflict, replacingDeletesImmediately: deletesImmediately, cancellation: cancellation)
                // 置き換えられる項目がロックされていたら、置き換える前に尋ねる(2026-09-14。以前はゴミ箱の無い場所で
                // 中のロックに当たって退避を消しきれず、次の起動で警告が出た ―― 計画 §4.11)。
                guard answer.policy == .replace else { return answer }
                let target = conflict.destination
                let blocked = await FileSystem.run { _ in
                    FileOperationService.replacingIsBlockedByLock(target, deletesImmediately: deletesImmediately)
                }
                guard blocked else { return answer }
                switch await presenter.confirmLockedItems([target], totalCount: 1, action: .replace(deletesImmediately: deletesImmediately)) {
                case .proceed:
                    answer.unlockingLocked = true
                    return answer
                case .skipLocked, .stop:
                    // 衝突の確認の「中止」と同じ: 残りを止め、この項目はスキップ。
                    cancellation.request()
                    return ConflictDecision(.skip)
                }
            },
            progress: sink,
            cancellation: cancellation,
            // 置き換えられる側がビューアで開いている本なら、その項目は置き換えずに飛ばす(2026-10-04 の監査 FBA-1)。閉包はペインが繋いだ
            // ものをそのまま持つ ―― 弱参照の self 越しにすると、ウインドウを閉じた後に走り続ける操作・やり直しで守りが外れる。
            protectedFromReplacing: openBookPaths,
            // 名前が宛先の上限を超える項目は、Finder と同じく「スキップして続ける / 中止」を尋ねる(2026-10-24)。尋ねる相手がいなければ中止。
            longNameResolver: { [weak self] urls in
                guard let presenter = self?.presenter else { return false }
                return await presenter.confirmSkippingLongNames(urls)
            }
        )
    }

    /// 操作のあとで一覧とツリーを読み直す。ネットワークでは FSEvents が飛ばないので、待たずに明示的に読む。
    /// - Parameter inUnknownScope: 取り消し・やり直し。どのフォルダが変わったか分からないので、ツリーには全体を
    ///   見直してもらう(以前は何も知らせず、取り消しで戻ったフォルダがツリーに出てこなかった。実機 2026-09-13)。
    private func didChangeFileSystem(affected: [URL] = [], selecting placed: [URL] = [], inUnknownScope: Bool = false) {
        guard let state else { return }
        // エンジンが溜めた「変えた」の知らせを、待たずに配る(ほかのウインドウ・サイドパネル・棚・保存データ。`FileSystemChange` の型コメント)。
        // 自分の状態は操作の途中なので読み直さず(`isBusy`)、下でいつもどおり読み直す。
        state.changeCenter.flush()
        let current = FileBrowserState.id(of: state.currentFolder)
        let selectable = Set(placed.filter { FileBrowserState.id(for: $0.deletingLastPathComponent()) == current }
            .map(FileBrowserState.id(for:)))
        state.reload(selecting: selectable.isEmpty ? nil : selectable)
        if inUnknownScope {
            state.noteFileSystemChangeInUnknownScope()
        } else {
            state.noteFileSystemChange(in: affected)
        }
    }

    private func presentIfNeeded(_ outcome: FileUndoOutcome, isRedo: Bool) {
        // 走っている操作の後ろに並んでいる間に一番上が変わって、何もしなかった(`FileCommandStack.undo` の `expecting`)。待たせた末に
        // 黙らない(2026-10-06 の応答性の点検 R6-4)。
        if outcome == .nothingToDo {
            // テストの間は UserFeedback が鳴らさない(記録先があれば数える。CLAUDE.md「file-operation sounds are silent」)。
            UserFeedback.beep()
            return
        }
        guard outcome.needsAttention, let problem = FileBrowserProblem.undo(outcome, isRedo: isRedo) else { return }
        presenter?.showProblem(problem)
    }

    private func write(_ entries: [FileBrowserEntry], cut: Bool) {
        let urls = entries.filter { !$0.isVolume }.map(\.url)
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        state?.cutClipboard.set(cut ? Self.paths(of: urls) : [], on: pasteboard)
        state?.refreshPasteboardState()
    }

    private func readPasteboardURLs() -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: Self.fileURLOptions) as? [URL]) ?? []
    }

    private static let fileURLOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    /// `item` を移動したあと、取り消しで元のフォルダへ戻せるか = 元のフォルダへ書けるか。
    ///
    /// `access(W_OK)` はサンドボックスの判定も返す(2026-09-14 実測。Finder でコピーした項目の親フォルダは拒否、
    /// 許可のあるフォルダは通る、で許可の有無と一致した)。**読み取り専用のボリュームは戻せる扱い**にする ――
    /// そもそも移動が断られるので、尋ねてから失敗を報告する二度手間になる。
    ///
    /// **POSIX の権限で書けないフォルダも戻せる扱い**(2026-09-14、計画 §4.14)。そこから項目を出すにはそのフォルダへの
    /// 書き込みが要るので移動そのものが「権限がありません」で断られ、尋ねると「移動」を選んだ直後に失敗を見せる二度手間になる。
    /// 尋ねるのは「POSIX では書けるのに `access` が断る」= サンドボックスの許可が無いときだけ。
    nonisolated static func canPutBack(_ item: URL, access: borrowing FileAccess) -> Bool {
        let parent = item.deletingLastPathComponent()
        if access.volumeDetails(of: parent)?.isReadOnly == true { return true }
        let info = try? access.info(parent, followingLinks: true, [.accessibility]).get()
        if info?.isWritable == true { return true }
        return !posixModeAllowsWrite(parent, access: access)
    }

    /// モードビットだけで見た、このプロセスがそのフォルダへ書けるか(ACL は見ない ―― ACL が許すフォルダでは
    /// 尋ねずに移動し、取り消しが失敗しうるが、以前の動作に戻るだけ)。stat できなければ書ける扱い(尋ねる側に倒す)。
    nonisolated static func posixModeAllowsWrite(_ folder: URL, access: borrowing FileAccess) -> Bool {
        (try? access.info(folder, followingLinks: true, [.permissions]).get())?.permissionsAllowWriting ?? true
    }

    /// カットの判定に使うパスの集合。**読み戻した URL は末尾の `/` などで `==` が外れる**(qooLibrary 実測)ので、
    /// 標準化したパスで比べる。
    /// 揃え方は共通部品の `PlaceKey`(2026-12-13 に引き取った。切り取った時点で項目は実在するので、`standardizedFileURL` で揃えていた
    /// 頃と同じ形 ―― `/private` の外れた `/var/…`)。
    nonisolated static func paths(of urls: [URL]) -> Set<String> {
        Set(urls.map { PlaceKey($0).value })
    }

    /// ドロップ・ペーストで運ぶものの内訳(題を決める。監査 FBA-12)。
    enum TransferKind: Equatable {
        case move, copy, moveAndCopy

        init(moves: Bool, copies: Bool) {
            switch (moves, copies) {
            case (true, true): self = .moveAndCopy
            case (true, false): self = .move
            default: self = .copy
            }
        }
    }

    /// 取り消しの題(「%lld 項目の移動」など)。
    static func transferName(count: Int, kind: TransferKind, locale: Locale = AppLanguage.currentLocale) -> String {
        let format = switch kind {
        case .move: String(localized: "Move of %lld Items", language: locale)
        case .copy: String(localized: "Copy of %lld Items", language: locale)
        case .moveAndCopy: String(localized: "Move and Copy of %lld Items", language: locale)
        }
        return String(format: format, count)
    }

    /// 進捗の帯の題。
    static func activityTitle(count: Int, kind: TransferKind, locale: Locale = AppLanguage.currentLocale) -> String {
        let format = switch kind {
        case .move: String(localized: "Moving %lld items…", language: locale)
        case .copy: String(localized: "Copying %lld items…", language: locale)
        case .moveAndCopy: String(localized: "Moving and copying %lld items…", language: locale)
        }
        return String(format: format, count)
    }
}

/// 進捗の帯に出す 1 本の操作。
/// 進捗の受け口(どのスレッドからでも呼ばれる)から、メインアクターへ**最新の 1 件だけ**を渡す箱。
/// 渡しに行く Task は同時に 1 つだけなので、値は必ず新しい順に届き、メインの仕事は報告の数ではなく間隔で決まる。
nonisolated final class ProgressRelay: @unchecked Sendable {
    /// 渡す間隔。帯の更新はこれで足りる(ProgressTracker の間引きと同じ桁)。
    static let interval: Duration = .milliseconds(50)

    /// 届け先の帯の操作(`FileBrowserOperations.report`)。メインアクターだけが読み書きする。
    @MainActor var activityID: UUID?

    private let lock = NSLock()
    private var latest: FileOperationProgress?
    private var isScheduled = false

    func push(_ progress: FileOperationProgress, deliver: @escaping @MainActor @Sendable (FileOperationProgress) -> Void) {
        lock.lock()
        latest = progress
        let schedules = !isScheduled
        isScheduled = true
        lock.unlock()
        guard schedules else { return }
        // 間引きの時限も `asyncAfter` で(上の帯の猶予と同じ理由。`Task.sleep` ではプールが塞がると数字が止まった)。
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.interval.fileIOSeconds) {
            MainActor.assumeIsolated {
                if let value = self.take() { deliver(value) }
            }
        }
    }

    private func take() -> FileOperationProgress? {
        lock.lock()
        defer { lock.unlock() }
        isScheduled = false
        let value = latest
        latest = nil
        return value
    }
}

struct FileBrowserActivity: Equatable, Identifiable {
    let id: UUID
    let title: String
    var progress: FileOperationProgress
    /// 中止ボタンを出すか(ゴミ箱は途中で止められない)。
    let isCancellable: Bool
    /// バイトが動き始めた時刻(残り時間の見積りはここからの平均速度。計測 1 秒未満なら出さない)。
    var bytesStartedAt: Date?

    init(id: UUID, title: String, progress: FileOperationProgress, isCancellable: Bool) {
        self.id = id
        self.title = title
        self.progress = progress
        self.isCancellable = isCancellable
    }

    /// 残り秒数。総量が分からない・動き始めて 1 秒未満・まだ速度が出ていないなら nil。
    func estimatedSecondsRemaining(now: Date = Date()) -> TimeInterval? {
        guard let started = bytesStartedAt, progress.totalBytes > 0, progress.completedBytes > 0 else { return nil }
        let elapsed = now.timeIntervalSince(started)
        guard elapsed >= 1 else { return nil }
        let rate = Double(progress.completedBytes) / elapsed
        guard rate > 0 else { return nil }
        return max(0, Double(progress.totalBytes - progress.completedBytes) / rate)
    }
}

/// 利用者に見せる問題 1 件(何が / なぜ / 次に何ができるか を title と message に入れる)。
struct FileBrowserProblem: Equatable {
    /// どこに出すか(2026-10-24、Finder に揃えた)。始める前に断る理由はアラート(Finder の「それ自身にはペーストできません」と同じ)、
    /// 走らせた操作の結果は Finder の操作ウインドウと同じ行(`FileOperationPromptCenter`)。
    enum Presentation: Equatable {
        case alert
        /// Finder と同じ働きの断り。Finder と同じ、ウインドウから切り離したダイアログで出す(docs/09「ダイアログとシートの作法」)。
        case finderDialog
        /// `item` は行のアイコンにする項目(nil なら書類のアイコン)。
        case row(item: URL?)
    }

    let title: String
    let message: String
    var presentation: Presentation = .alert

    /// 一覧に並べる失敗の上限(超えた分は件数だけ)。
    static let listedFailureLimit = 10

    static func partialFailure(operationName: String, failures: [FailedItem]) -> FileBrowserProblem {
        let locale = AppLanguage.currentLocale
        return FileBrowserProblem(
            title: String(
                // 操作の名前は入れない(「エイリアスを作成で処理できなかった…」のように文が崩れた ―― 2026-10-24。どの項目か・なぜかは一覧が言う)。
                localized: "Some items couldn’t be processed.", language: locale
            ),
            message: listing(failures, locale: locale),
            presentation: .row(item: failures.count == 1 ? failures[0].url : nil)
        )
    }

    /// 操作が 1 件も運べずに失敗した(`FileBrowserOperations.run`)。Finder の行と同じく**理由の文 1 つだけ**を出す(以前は
    /// 「…を完了できませんでした。」の題の下に理由を置いたアラートで、パスが長すぎるときなどに読みにくかった ―― 2026-10-24)。
    /// Finder と同じ働きの断りは Finder の文にする: 空き不足(運ぶ項目が 1 つのとき)と、それ自身へのペースト(アラート)。
    static func failure(_ error: any Error, operationName: String, items: [URL]) -> FileBrowserProblem {
        let locale = AppLanguage.currentLocale
        let item = items.count == 1 ? items[0] : nil
        switch error as? FileOperationError {
        case .insufficientFreeSpace? where item != nil:
            return FileBrowserProblem(
                title: String(format: String(localized: "The item “%@” can’t be copied because there isn’t enough free space.", language: locale), item!.lastPathComponent),
                message: "", presentation: .row(item: item)
            )
        case .destinationInsideSource?:
            return FileBrowserProblem(title: error.localizedDescription, message: "", presentation: .finderDialog)
        case let .pathTooLong(failed, _, _)?:
            return FileBrowserProblem(title: error.localizedDescription, message: "", presentation: .row(item: failed))
        case let .fileTooLargeForDestination(failed, _, _)?:
            return FileBrowserProblem(title: error.localizedDescription, message: "", presentation: .row(item: failed))
        case .some, .none:
            let description = error.localizedDescription
            return FileBrowserProblem(
                title: description.isEmpty
                    ? String(format: String(localized: "%@ couldn’t be completed.", language: locale), operationName.quotedForDialog(locale: locale))
                    : description,
                message: "", presentation: .row(item: item)
            )
        }
    }

    /// 操作を走らせた後に見せる報告(`FileBrowserOperations.run`)。
    ///
    /// 中止で止めても、止める前に起きた本当の失敗(と展開で捨てた危険なエントリ)は見せる。手を付けなかった項目
    /// (`FileCommandStack.notProcessedReason`)だけを外す ―― やり直し(`FileCommandStack.redo`)の中止と同じ絞り込み
    /// (2026-10-04 の監査 FBA-6。以前は中止なら失敗を全部捨てていて、入口によって見せるものが違った)。
    static func afterRun(_ result: FileCommandResult, operationName: String) -> FileBrowserProblem? {
        guard case let .partial(_, failures, wasCancelled) = result else { return nil }
        let shown = wasCancelled ? failures.filter { $0.reason != FileCommandStack.notProcessedReason } : failures
        return shown.isEmpty ? nil : partialFailure(operationName: operationName, failures: shown)
    }

    static func undo(_ outcome: FileUndoOutcome, isRedo: Bool) -> FileBrowserProblem? {
        let locale = AppLanguage.currentLocale
        switch outcome {
        case .nothingToDo, .complete:
            return nil
        case let .cancelled(_, failures) where failures.isEmpty:
            return nil
        case let .partial(name, _, failures), let .cancelled(name, failures):
            return FileBrowserProblem(
                title: String(
                    format: isRedo
                        ? String(localized: "%@ could only be partly redone.", language: locale)
                        : String(localized: "%@ could only be partly undone.", language: locale),
                    // 操作の名前はメニュー(「取り消す」の項目)と同じ「」括りなので、行の題では “…” にする(docs/09 の括りの決まり。
                    // 2026-10-24 の実機確認で「「動かす.zip」の移動は…」と出ていた)。
                    name.quotedForDialog(locale: locale)
                ),
                message: listing(failures, locale: locale),
                presentation: .row(item: nil)
            )
        case let .failed(name, reason, canRetry):
            var message = reason
            if canRetry {
                message += "\n\n" + String(
                    localized: "It’s still in the Undo history, so you can try again after fixing the problem.", language: locale
                )
            }
            return FileBrowserProblem(
                title: String(
                    format: isRedo
                        ? String(localized: "%@ couldn’t be redone.", language: locale)
                        : String(localized: "%@ couldn’t be undone.", language: locale),
                    name.quotedForDialog(locale: locale)
                ),
                message: message,
                presentation: .row(item: nil)
            )
        }
    }

    static func listing(_ failures: [FailedItem], locale: Locale = AppLanguage.currentLocale) -> String {
        // 理由の文がすでに名前を言っているとき(“…”の操作を完了できませんでした。…)は、頭に名前を重ねない(2026-10-24 の実機確認:
        // 「読めない.zip: “読めない.zip”の操作を…」と名前が 2 回出た)。
        // ファイルを指さない失敗(まとめた操作の子の取り消し)の名前はメニューと同じ「」括りの操作名なので、行の中では “…” にする
        // (題と同じ。docs/09 の括りの決まり)。ファイルの名前は変えない(名前そのものに括弧があっても)。
        var lines = failures.prefix(listedFailureLimit).map { item -> String in
            if item.reason.contains("“\(item.name)”") { return item.reason }
            let name = item.url == nil ? item.name.quotedForDialog(locale: locale) : item.name
            return "\(name): \(item.reason)"
        }
        if failures.count > listedFailureLimit {
            lines.append(String(
                format: String(localized: "…and %lld more.", language: locale),
                failures.count - listedFailureLimit
            ))
        }
        return lines.joined(separator: "\n")
    }
}

/// 完全に削除する確認で、なぜゴミ箱へ送らないのか(文面が変わる)。
enum ImmediateDeletionReason: Equatable {
    /// ゴミ箱の無い場所(ネットワーク共有など)が混ざっている。
    case noTrash
    /// 利用者が「すぐに削除…」を選んだ(右クリックで ⌥)。
    case requested
}

/// ロックされた項目の確認で、何をしようとしているか(文面が変わる)。
enum LockedItemAction: Equatable {
    case trash
    case deleteImmediately
    case move
    case rename
    /// 衝突の「置き換える」。置き換えられる既存の項目がロックされている。
    case replace(deletesImmediately: Bool)
}

/// ロックされた項目の確認への答え。
enum LockedItemsDecision: Equatable {
    /// ロックを外して続ける。
    case proceed
    /// ロックされた項目だけを外して、残りで続ける(一部だけがロックされているときに出す)。
    case skipLocked
    case stop
}

/// 取り消せない移動の確認への答え。
enum IrreversibleMoveDecision: Equatable {
    /// 移動する(取り消しには積まない)。
    case move
    /// 戻せない項目だけコピーに変える(元はそのまま残る)。
    case copy
    /// 何もしない。
    case stop
}

/// 確認と報告を見せる相手(本番はシート、テストは偽物)。
@MainActor
protocol FileBrowserOperationPresenting: AnyObject {
    /// 「すぐに削除されます。取り消せません」。削除してよければ true。
    func confirmImmediateDeletion(of urls: [URL], reason: ImmediateDeletionReason) async -> Bool
    /// `urls` はロックされている。ロックを外して `action` を続けるか。
    /// - Parameter totalCount: 1 回の操作の項目の総数。`urls` がその一部なら「ロックされた項目をスキップ」も選べる。
    func confirmLockedItems(_ urls: [URL], totalCount: Int, action: LockedItemAction) async -> LockedItemsDecision
    /// 移動しようとした項目のうち `urls` は、元のフォルダへ書けないので取り消しで戻せない。
    /// - Parameter totalCount: 1 回の操作で運ぶ項目の総数(題に使う。`urls` はその一部のことがある)。
    func confirmIrreversibleMove(of urls: [URL], totalCount: Int) async -> IrreversibleMoveDecision
    /// 同じ名前の項目があった。「中止」は `cancellation.request()` してスキップを返す。
    /// - Parameter replacingDeletesImmediately: 宛先にゴミ箱が無く、「置き換える」と元の項目がすぐに消える。
    func resolveConflict(_ conflict: FileConflict, replacingDeletesImmediately: Bool, cancellation: Cancellation) async -> ConflictDecision
    /// 運ぶ項目のうち `urls` は名前が宛先の上限を超える。飛ばして残りを運ぶなら true(Finder の「スキップ」)、「中止」なら false。
    func confirmSkippingLongNames(_ urls: [URL]) async -> Bool
    /// 名前の変更で、ドットで始まる名前を使うか(Finder の「ドットを使用」)。`allowsUse` が false(隠しファイルを出していない)なら
    /// 尋ねずに断る知らせを出して false。
    func confirmLeadingDot(allowsUse: Bool) async -> Bool
    /// 名前の変更で拡張子を変える・消すか(`to` が空なら消す)。
    func confirmExtensionChange(from oldExtension: String, to newExtension: String) async -> ExtensionChangeDecision
    /// 名前の変更で、同じ名前の項目がある(Finder の「名前“…”はすでに使用されています。」)。閉じられるまで待つ。
    func reportNameTaken(_ name: String) async
    /// 一括リネームのシート。「名称変更」なら入力を、「キャンセル」なら nil を返す。
    func requestBulkRename(_ request: BulkRenameRequest) async -> BulkRenameSettings?
    /// 「保存先を選んで圧縮…」「展開先を選んで展開…」のフォルダ選択。キャンセルなら nil。
    /// 選んだフォルダにはその場で読み書きの許可が付く(サンドボックス。NSOpenPanel)。
    func chooseDestinationFolder(for purpose: ArchiveDestinationPurpose, startingAt folder: URL) async -> URL?
    func showProblem(_ problem: FileBrowserProblem)
}

/// ウインドウを閉じた後の操作の相手(`FileBrowserOperations.detachFromWindow`)。**利用者の見ていないところで新しく何かを
/// 決めない**: 確認はすべて断る側(中止・キャンセル)で答え、衝突は残りを止める。問題の報告だけは元の相手へ渡す
/// (本番の `FileBrowserSheetPresenter` は、シートを出すウインドウが無ければアプリのモーダルで出す)。
@MainActor
final class DetachedFileBrowserOperationPresenter: FileBrowserOperationPresenting {
    private let reporter: any FileBrowserOperationPresenting

    init(reportingTo reporter: any FileBrowserOperationPresenting) {
        self.reporter = reporter
    }

    func confirmImmediateDeletion(of urls: [URL], reason: ImmediateDeletionReason) async -> Bool { false }
    func confirmLockedItems(_ urls: [URL], totalCount: Int, action: LockedItemAction) async -> LockedItemsDecision { .stop }
    func confirmIrreversibleMove(of urls: [URL], totalCount: Int) async -> IrreversibleMoveDecision { .stop }

    func resolveConflict(_ conflict: FileConflict, replacingDeletesImmediately: Bool, cancellation: Cancellation) async -> ConflictDecision {
        cancellation.request()
        return ConflictDecision(.skip)
    }

    func confirmSkippingLongNames(_ urls: [URL]) async -> Bool { false }
    func confirmLeadingDot(allowsUse: Bool) async -> Bool { false }
    func confirmExtensionChange(from oldExtension: String, to newExtension: String) async -> ExtensionChangeDecision { .keep }
    func reportNameTaken(_ name: String) async {}
    func requestBulkRename(_ request: BulkRenameRequest) async -> BulkRenameSettings? { nil }
    func chooseDestinationFolder(for purpose: ArchiveDestinationPurpose, startingAt folder: URL) async -> URL? { nil }

    func showProblem(_ problem: FileBrowserProblem) {
        reporter.showProblem(problem)
    }
}

/// 拡張子の変更の確認への答え(Finder の「“.zip”を保持」「“.cbz”を使用」)。
enum ExtensionChangeDecision: Equatable {
    case keep
    case use
}

/// フォルダを選ぶ理由(パネルの文言が変わる)。
enum ArchiveDestinationPurpose: Equatable {
    case compress(count: Int)
    case extract(count: Int)
}

/// 一括リネームのシートに渡すもの(例の行と、使えない名前の判定に使う)。
struct BulkRenameRequest: Equatable {
    /// 対象の名前(表示順)。
    let names: [String]
    /// そのフォルダの名前全部。
    let existingNames: Set<String>
    /// 前回の入力。
    let settings: BulkRenameSettings
}
