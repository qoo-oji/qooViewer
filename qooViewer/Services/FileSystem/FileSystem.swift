import Foundation
import Synchronization

/// **ファイルシステムの窓口**(計画 .claude/plans/fs-commonization-plan-2026-12-17.md)。アプリのファイルシステムへの操作は、すべて
/// ここ(`Services/FileSystem/`)の口を通る。実行の場(`run`・`submit`・`withDeadline`)は以前の `FileIO`(改善要望7 段階 2、
/// 2026-09-13。qooLibrary の `FileIO` を写したもの)を移したもの。
///
/// ■ 取っ手 `FileAccess`
/// ファイルへ同期に触る口は、`run`・`submit`・`onCurrentThread` が閉包へ借用で渡す取っ手 `FileAccess` のメソッドにする
/// (要求 Q41: メインスレッドではファイルシステムへ触らない)。取っ手は `~Copyable` で、閉包の外へ持ち出せない ―― 写す・
/// 逃がす閉包で捕まえるとコンパイルが通らないので、メインの上から触る呼び出しはコンパイラが止める。
///
/// ■ 例外
/// メインで同期に触ってよいのは、それをしないと画面を出せない起動の手順だけ ―― ストアを開く所(開く前の、予約した全削除の実行・
/// 本体の無い -wal/-shm の片付け・ストアの世代の確かめと、開けなかったときの、書けるかの確かめ・消して作り直す前の削除)。
/// それだけを `onCurrentThread` で包む(依頼者 2026-12-17)。
///
/// ■ なぜ `Task.detached` では足りないのか(qooLibrary 実測、論理コア 10 の機)
/// 協調スレッドプールは論理コア数ぶんしかスレッドを持たない。そこで同期のブロッキング I/O を
/// すると、そのスレッドはランタイムから見えないまま塞がる。**コア数ぶんのブロッキング I/O を
/// `Task` で走らせると、ごく普通の `Task` が 5 秒間一度も動かなかった**。`Task.detached` も
/// 同じプールなので逃げ場にならない。応答しない SMB は 30 秒、NFS(hard マウント)は無限に
/// 返ってこないので、ネットワーク上の 1 フォルダがアプリの async 処理を全部止めうる。
///
/// ■ 投入ごとに新しい serial queue を作る(同じく実測)
/// | 実行先 | プールを塞いだ状態で 4 件のブロッキング I/O を始められるか |
/// |---|---|
/// | private concurrent queue | 0/4(10 秒待っても始まらない) |
/// | `DispatchQueue.global()` | 0/4 |
/// | **投入ごとに新しい serial queue** | **4/4 が 0ms で開始**(費用は 1 件約 1µs) |
///
/// libdispatch が「ブロックされたら新しいスレッドを起こす」のは overcommit なキューだけで、
/// concurrent queue も global queue も non-overcommit(幅が CPU 数に縛られる)。serial queue は
/// 1 本ずつが overcommit 扱いなので、並べれば必ずスレッドを貰える。**決まった本数を使い回すと
/// デッドロックする**(同じキューに載った 2 件が互いの開始を待ち合う。qooLibrary で踏んだ)ので、
/// 投入ごとに作る。
///
/// ■ 取り消し
/// 借りたスレッドには Task の文脈が無いので、`body` の中の `Task.isCancelled` は**常に false**。
/// 取り消しは `Cancellation` で伝える(`run` が呼び出し元タスクの取り消しを橋渡しする)。
/// **`body` の中とその先では `Task.isCancelled` ではなく `Cancellation.isRequestedInCurrentScope` を読む。**
///
/// ■ 期限
/// macOS に中断できるファイル I/O は無い。`withDeadline` が行うのは**待つのをやめること**だけで、
/// 走っている I/O は止まらない。
nonisolated enum FileSystem {
    /// 同期のブロッキング処理を、プールとメインスレッドの外で実行し、結果を待つ。
    ///
    /// - Parameters:
    ///   - cancellation: 呼び出し側が持つ中止ボタンの旗。`body` の中からは `Cancellation.isRequestedInCurrentScope` で、
    ///     タスクの取り消しと合わせて見える。
    ///   - urgency: 待っている人がいるか(`Urgency`)。
    ///   - reach: 閉包が何に触るか(`Reach`)。アプリのコンテナの中だけなら、決まった数の実行先へ載せる。
    ///
    /// 取り消されても待つのはやめない(旗を立てて `body` に伝えるだけ)。`body` は最後まで走り、その結果が返る。
    static func run<T: Sendable>(
        cancellation: Cancellation? = nil, urgency: Urgency = .userIsWaiting, touching reach: Reach = .anyVolume,
        _ body: @escaping @Sendable (borrowing FileAccess) throws -> T
    ) async throws -> T {
        let result = await perform(cancellation: cancellation, urgency: urgency, touching: reach) { access in
            Result { try body(access) }
        }
        return try (result as! Result<T, any Error>).get()
    }

    /// 失敗しない処理向け。
    ///
    /// - Note: 引数(既定値を含む)は上の版と同じに揃える。既定値付きの引数が片方にだけある版は、呼び出しの候補として throws の版
    ///   より弱く数えられ、`try` の無い既存の呼び出しがすべて throws の版に解決されて通らなくなった(2026-09-14、以前の `FileIO`)。
    static func run<T: Sendable>(
        cancellation: Cancellation? = nil, urgency: Urgency = .userIsWaiting, touching reach: Reach = .anyVolume,
        _ body: @escaping @Sendable (borrowing FileAccess) -> T
    ) async -> T {
        await perform(cancellation: cancellation, urgency: urgency, touching: reach) { body($0) } as! T
    }

    /// `run` の本体。結果の型を消して受け渡す ―― `run` の中に書くと、待ちと取り消しの同じ機械語が結果の型の数だけできた
    /// (`withDeadline` と合わせて 90KB。2026-12-20 の実測)。
    private static func perform(
        cancellation: Cancellation?, urgency: Urgency, touching reach: Reach,
        _ body: @escaping @Sendable (borrowing FileAccess) -> any Sendable
    ) async -> any Sendable {
        let scope = Cancellation(parent: cancellation, progress: ReadProgress.current)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(urgency: urgency, reach: reach) {
                    continuation.resume(returning: Cancellation.withScope(scope) { body(FileAccess(Grant())) })
                }
            }
        } onCancel: {
            // 既に取り消された状態で入った場合もここが呼ばれる(Swift の保証)ので、
            // body が走り出す前に旗が立つ経路も塞がっている。
            scope.request()
        }
    }

    /// 結果を待たずに投げるだけ(待たないことを前提にしている所 ―― 文書の `saveLatest`・表紙の元画像の削除)。
    /// 実行先は `run` の `.anyVolume` と同じ(投入ごとに新しい直列の実行先)。
    static func submit(urgency: Urgency = .userIsWaiting, _ body: @escaping @Sendable (borrowing FileAccess) -> Void) {
        enqueue(urgency: urgency, reach: .anyVolume) { body(FileAccess(Grant())) }
    }

    /// アプリの終了の手続きの中で、終わるまでその場で待つ(終了の手続きは同期で、この後はメインの Task が走らない)。**終了のほかでは使わない。**
    /// - Returns: `limit` を過ぎたら nil(応答しない場所で終了を止めない)。
    @MainActor
    static func waitAtTermination<T: Sendable>(
        limit: Duration = .seconds(2), _ body: @escaping @Sendable (borrowing FileAccess) -> T
    ) -> T? {
        // 書くのは合図の前、読むのは合図の後だけ。
        nonisolated(unsafe) var result: T?
        let done = DispatchSemaphore(value: 0)
        submit { access in
            result = body(access)
            done.signal()
        }
        return done.wait(timeout: .now() + limit.fileIOSeconds) == .success ? result : nil
    }

    /// いまのスレッドで同期に行う。**使ってよいのは、それをしないと画面を出せない起動の手順だけ**(ファイルの先頭の「例外」)。
    /// メインの上で、この中から文書の窓口を呼んでも止めない(`isInsideOnCurrentThreadOnMain`)。
    static func onCurrentThread<T>(_ body: (borrowing FileAccess) throws -> T) rethrows -> T {
        let onMain = Thread.isMainThread
        if onMain { mainThreadAllowance.withLock { $0 += 1 } }
        defer { if onMain { mainThreadAllowance.withLock { $0 -= 1 } } }
        return try body(FileAccess(Grant()))
    }

    /// メインの上で `onCurrentThread` の中にいるか(入れ子を数える)。文書の窓口が、メインからの呼び出しを止める前に見る。
    static var isInsideOnCurrentThreadOnMain: Bool {
        Thread.isMainThread && mainThreadAllowance.withLock { $0 > 0 }
    }

    private static let mainThreadAllowance = Mutex(0)

    /// 取っ手を作る許し。作れるのはこのファイルの中(`run`・`submit`・`onCurrentThread`)だけ。
    struct Grant {
        fileprivate init() {}
    }

    // MARK: - 実行先

    /// 閉包が何に触るかと急ぎ具合から、実行先を選んで載せる。
    private static func enqueue(urgency: Urgency, reach: Reach, _ work: @escaping @Sendable () -> Void) {
        switch reach {
        case .anyVolume:
            // 実行先は直列(overcommit を得る)で、使い回さない(待ち合いを作らない。型コメント)。
            DispatchQueue(label: "jp.qooViewer.fileSystem", qos: urgency.qos).async(execute: work)
        case .appContainerOnly:
            containerLanes[containerLaneTurn.withLock { turn in
                defer { turn = (turn + 1) % containerLanes.count }
                return turn
            }].async(execute: work)
        }
    }

    /// アプリのコンテナの中だけに触る仕事(ページのサムネイル・ファイルブラウザの絵・コレクションの表紙の合成・ページ一覧の読み出し)。
    ///
    /// 投入ごとに新しい実行先を作ると、一覧が一度に頼む数だけスレッドが立つ(小さな PNG 400 枚を一度に頼むと 403 本・36 ms。
    /// 2026-12-17 の実測 ―― 段 10 で協調スレッドプールの上からここへ移した読み出しが、一覧を開くたびにこの数を頼む)。
    /// ここは決まった数の直列の実行先へ順に載せる(同じ実測で 4 本なら 7 本・55〜69 ms、1 本では 160〜290 ms)。
    /// **載せてよいのは、互いの終わりを待たない、アプリのコンテナの中の仕事だけ**(待ち合うと止まり、応答しないボリュームに
    /// 触ると全部の実行先を塞ぐ ―― 型コメントの「決まった本数を使い回すとデッドロックする」)。
    private static let containerLanes = (0..<4).map {
        DispatchQueue(label: "jp.qooViewer.fileSystem.container\($0)", qos: .userInitiated)
    }
    private static let containerLaneTurn = Mutex(0)

    // MARK: - 期限

    /// 期限付きで待つ。**時間が来たら待つのをやめるだけで、I/O 自体は止まらない。**
    /// 期限は**1 件も進まない時間**で数える(中の `run` の読み取りが返るたびに数え直す。`ReadProgress`)。既定は場所が応答しないと見切る時間。
    /// 期限を過ぎたら `ItemProblem.timedOut` を投げ、`operation` の結果は捨てる。
    ///
    /// - Parameter countsProgress: false なら、読み取りが進んでいても `limit` で切る(場所が応答しないかではなく、待つ合計を決めている所)。
    /// - Note: **タイマーは `DispatchSource`**。`Task.sleep` も `DispatchQueue.asyncAfter`(global)も、
    ///   プールが塞がっていると 5 秒待っても発火しなかった ―― 期限が要るのはまさにその場面
    ///   (qooLibrary 実測)。
    /// - Note: **構造化並行性で書かない。** TaskGroup で本体とスリープを競争させると、
    ///   抜けるときにグループが全子タスクの完了を暗黙に待つので期限が効かない。
    /// - Note: **呼び出し側の取り消しは `operation` へ伝える**(2026-09-14 の監査)。`operation` は構造化されていない `Task` で
    ///   走るので、以前は呼び出し側(一覧の絵を頼んだセル)が取り消されても期限まで走り続けた。待つのは `run` と同じく
    ///   やめない(区切りを持つ処理はすぐ降りてくる)。
    static func withDeadline<T: Sendable>(
        _ limit: Duration = stallLimit, countsProgress: Bool = true,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await race(limit, countsProgress, operation) as! T
    }

    /// `withDeadline` の本体(結果の型を消す理由は `perform` と同じ)。
    private static func race(
        _ limit: Duration, _ countsProgress: Bool, _ operation: @escaping @Sendable () async throws -> any Sendable
    ) async throws -> any Sendable {
        let box = SingleResume<any Sendable, any Error>()
        let relay = TaskCancellationRelay()
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        let progress = ReadProgress()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.arm(continuation)
                let work = Task {
                    // 先に終わったならタイマーは用済み。cancel() がハンドラ(タイマー自身を捕まえている)を
                    // 解放して循環も切れる。
                    defer { timer.cancel() }
                    do { box.resume(.success(try await ReadProgress.$current.withValue(progress, operation: operation))) } catch { box.resume(.failure(error)) }
                }
                relay.attach(work)
                let tick = limit.fileIOSeconds / Double(ticksPerDeadline)
                let idle = Mutex((seen: 0, ticks: 0))
                let check = { @Sendable in
                    guard idle.withLock({ idle in
                        let value = countsProgress ? progress.value : 0
                        idle = value == idle.seen ? (value, idle.ticks + 1) : (value, 0)
                        return idle.ticks >= ticksPerDeadline
                    }) else { return }
                    timer.cancel()
                    guard box.resume(.failure(ItemProblem.timedOut(seconds: limit.fileIOSeconds))) else { return }
                    // 待つのはやめたが、区切りを持つ処理には中止を伝える。
                    work.cancel()
                }
                // **resume() へ必ず到達すること(早期 return を挟まない)。** 一度も resume されないまま
                // 解放された DispatchSource は SIGTRAP で落ちる(qooLibrary 実測)。
                if let testing = stalling { testing.keep(check, of: progress) } else { timer.schedule(deadline: .now() + tick, repeating: tick) }
                timer.setEventHandler(handler: check)
                timer.resume()
            }
        } onCancel: {
            relay.cancel()
        }
    }

    /// 取り消しを、あとから作られる `Task` へ渡す箱(取り消しが先に届いたら、付けた瞬間に取り消す)。
    private final class TaskCancellationRelay: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?
        private var isCancelled = false

        func attach(_ task: Task<Void, Never>) {
            lock.lock()
            self.task = task
            let cancelNow = isCancelled
            lock.unlock()
            if cancelNow { task.cancel() }
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }
    }

    /// 期限のあいだに、進んだかを見る回数。
    static let ticksPerDeadline = 10

    /// 期限の発火専用。**I/O と混ぜない**(見張り役が見張りたい相手に待たされる)。
    /// ここに載るのは継続を 1 回再開するだけの処理なので 1 本を使い回してよい。
    private static let timerQueue = DispatchQueue(label: "jp.qooViewer.fileIO.deadline", qos: .userInitiated)
}

/// 1 度だけ再開できる継続(最初に来た答えだけで戻る)。二重再開は CheckedContinuation がクラッシュとして検出するので鍵で絞る。
nonisolated final class SingleResume<Value, Failure: Error>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Failure>?
    private var early: Result<Value, Failure>?
    private var hasAnswered = false

    var isFinished: Bool { lock.withLock { hasAnswered } }

    /// 継続を渡す。答えが先に来ていたら、その場で再開して false。
    @discardableResult
    func arm(_ continuation: CheckedContinuation<Value, Failure>) -> Bool {
        lock.lock()
        let early = early
        if early == nil { self.continuation = continuation }
        lock.unlock()
        if let early { continuation.resume(with: early) }
        return early == nil
    }

    /// - Returns: この呼び出しが実際に応答したか(先着だったか)。
    @discardableResult
    func resume(_ result: Result<Value, Failure>) -> Bool {
        lock.lock()
        let isFirst = !hasAnswered
        let pending = continuation
        if isFirst, pending == nil { early = result }
        hasAnswered = true
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
        return isFirst
    }
}

/// **1 つの仕事への取り消し要求**。借りたスレッドの上でも見える(`FileSystem` の型コメント参照)。
///
/// - 中止ボタンを持つ呼び出し側は 1 つ作って `request()` を呼ぶ。
/// - `FileSystem.run` はそれを親にした旗を作り、呼び出し元タスクの取り消しもそこへ立てる。
/// - 中で働く側は `Cancellation.isRequestedInCurrentScope` を読む。スコープの中なら旗を、
///   外なら `Task.isCancelled` を見るので、どちらの世界から呼ばれても正しく動く。
///
/// 旗は 1 度立てたら下ろせない。立てても走っている `copyfile` や `read(2)` は止まらず、
/// 見るのは次の区切り(copyfile の status callback、走査の 1 件ごと)。
nonisolated final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    private let parent: Cancellation?
    private let progress: ReadProgress?

    init() {
        parent = nil
        progress = nil
    }

    fileprivate init(parent: Cancellation?, progress: ReadProgress?) {
        self.parent = parent
        self.progress = progress
    }

    /// 読み取りが 1 つ返った(`FileAccess` の読み取りが呼ぶ)。待っている期限(`FileSystem.withDeadline`)が数え直す。
    static func noteProgress() { currentProgress?.note() }

    static var currentProgress: ReadProgress? {
        // `run` の外で読む仕事(`PageLoader` は書庫のページを actor の上で読む)の進みは、タスクの値から数える。
        guard let raw = pthread_getspecific(key) else { return ReadProgress.current }
        return Unmanaged<Cancellation>.fromOpaque(raw).takeUnretainedValue().progress
    }

    /// 取り消しを要求する。何度呼んでもよい。
    func request() {
        lock.lock()
        requested = true
        lock.unlock()
    }

    var isRequested: Bool {
        lock.lock()
        let mine = requested
        lock.unlock()
        return mine || (parent?.isRequested ?? false)
    }

    /// いま取り消しを要求されているか。`withScope` の中ならその旗を、外なら `Task.isCancelled` を見る。
    static var isRequestedInCurrentScope: Bool {
        if let raw = pthread_getspecific(key) {
            return Unmanaged<Cancellation>.fromOpaque(raw).takeUnretainedValue().isRequested
        }
        return Task.isCancelled
    }

    /// このスレッドの上で走る `body` を `flag` に結び付ける。`flag` の寿命は呼び出し側が持つ
    /// (ここでは所有権を取らない)。入れ子にしても前の結び付きを defer で戻す。
    static func withScope<T>(_ flag: Cancellation, _ body: () throws -> T) rethrows -> T {
        let previous = pthread_getspecific(key)
        pthread_setspecific(key, Unmanaged.passUnretained(flag).toOpaque())
        defer { pthread_setspecific(key, previous) }
        return try body()
    }

    /// スレッドごとの「いまどの旗を見るか」。走査の内側で数万回読むので、threadDictionary
    /// (NSMutableDictionary への橋渡し)ではなく pthread の TLS。値は非所有なので破棄関数は渡さない。
    private static let key: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()
}

nonisolated extension FileSystem {
    /// パスから URL を作る。**ファイルに触らない**(向きは呼ぶ側が知っているものを渡す。向きの分からないパスは取っ手の
    /// `fileURL(path:)` ―― 項目を lstat して決める)。向き無しの `URL(fileURLWithPath:)` は項目を lstat するので、アプリでは使わない
    /// (計画 fs-commonization の表 3。メインで呼ばれていた所があった)。
    static func fileURL(path: String, isFolder: Bool) -> URL {
        URL(fileURLWithPath: path, isDirectory: isFolder)
    }
}

extension Duration {
    /// 小数を含む秒数。`components.seconds` は整数部だけなので、1 秒未満の期限が全部 0 になる。
    nonisolated var fileIOSeconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
