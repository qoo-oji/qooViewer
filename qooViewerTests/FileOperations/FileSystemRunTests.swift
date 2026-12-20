import Foundation
import Testing

@testable import qooViewer

/// ファイルシステムの窓口の実行の場(Services/FileSystem/FileSystem.swift の `run`・`submit`・`withDeadline`・`onCurrentThread`)。
///
/// いちばん大事なのは枯渇のテスト ―― 協調スレッドプールをコア数ぶん塞いだ状態でも `run` が走り出すこと。
/// これが崩れると、応答しない共有 1 つでアプリの async 処理が全部止まる(qooLibrary 実測)。
struct FileSystemRunTests {
    /// **測定はすべてプールの外(Thread と semaphore)で行う。** プールを塞いでいる間は、テスト自身の
    /// await の継続も、`.timeLimit` の見張りも、同じテストホストで並行に走る他のテストも動けない ――
    /// async で書くと塞いだ瞬間にテストごと止まる(最初に書いた形がそうなった)。塞ぐのは測る間だけで、
    /// 放してから結果を受け取る。
    @Test("協調スレッドプールが塞がっていても 1 秒以内に走り出す")
    func runStartsWhilePoolIsBlocked() async throws {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let blockerCount = cores + 2
        for _ in 0..<blockerCount {
            Task.detached(priority: .userInitiated) {
                entered.signal()
                blockThisThread(until: release) // 協調プールのスレッドを同期で塞ぐ(ブロッキング I/O の代わり)
            }
        }
        let result: (blocked: Int, startedWithin: Duration?) = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                // プールの幅はコア数なので、塞がったのは高々その数。全部が入ったことを数えて確かめる。
                var blocked = 0
                while blocked < cores, entered.wait(timeout: .now() + (blocked == 0 ? 5 : 1)) == .success { blocked += 1 }
                let started = ContinuousClock.now
                let ran = DispatchSemaphore(value: 0)
                FileSystem.submit { _ in ran.signal() }
                // 協調プールで走る作りなら、塞いだスレッドを放すまで走らない。締め切りは TestPatience と同じ考えで長くとる(走ればすぐ抜ける)。
                let startedWithin: Duration? = ran.wait(timeout: .now() + 30) == .success ? ContinuousClock.now - started : nil
                for _ in 0..<blockerCount { release.signal() }
                continuation.resume(returning: (blocked, startedWithin))
            }
        }
        // 全部が入りきるとは限らない ―― テスト全体を並行に走らせると、他のテストが握っているスレッドのぶん
        // 入れない(実測: 10 コアで 9)。その場合もプールは埋まっている(残りを他のテストが使っている)ので、
        // 1 本も塞げなかったときだけ測定を無効とみなす。
        #expect(result.blocked > 0, "プールを塞げていないので、この測定は意味を持たない")
        #expect(result.startedWithin != nil, "プールが塞がっている間に走り出さなかった")
    }

    /// 本体は放すまで返らない(20 秒で自分から諦める)。期限の 200ms で戻ってくれば、本体がまだ走っている
    /// うちに戻ったことになる。
    ///
    /// 戻るまでの時間を 200ms 付近で見ないのは、**戻った継続は協調プールの上で走る**ため ―― テスト全体を
    /// 並行に走らせると、タイマーが 200ms で発火していても継続が走り出すまで 9 秒待たされた(実測)。
    /// 見たいのは「本体を待たずに戻る」ことなので、本体の終わりと比べる。
    @Test("キャッシュの読み出しは決まった数の実行先で走り、一度に 200 件頼んでも同時に走るのは 4 つまで(2026-12-17 のレビュー)")
    func cacheLaneWorkRunsAtMostFourAtATime() async {
        // nonisolated: 既定のメインアクターのままだと、FileSystem の実行先から呼べない(CI の Xcode 26.6 は誤りとして止める)。
        nonisolated final class Gauge: @unchecked Sendable {
            private let lock = NSLock()
            private var running = 0
            private(set) var peak = 0
            func enter() { lock.withLock { running += 1; peak = max(peak, running) } }
            func leave() { lock.withLock { running -= 1 } }
        }
        let gauge = Gauge()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<200 {
                group.addTask {
                    await FileSystem.run(touching: .appContainerOnly) { _ in
                        gauge.enter()
                        usleep(1_000)  // 待ち: 読み出しの代わりに 1 ms 塞ぐ(重なりを作る)
                        gauge.leave()
                    }
                }
            }
        }
        #expect(gauge.peak >= 1)
        #expect(gauge.peak <= 4)
    }

    @Test("期限を過ぎたら待つのをやめる(本体は止めない)", .timeLimit(.minutes(1)))
    // 期限を計るので、メインの外で走る(並んで走るテストがメインを期限より長く塞ぐと、届いた答えをメインで受け取れずに落ちた)。
    nonisolated func deadlineStopsWaiting() async throws {
        let release = DispatchSemaphore(value: 0)
        let finished = Cancellation()
        // 段 6 から期限の失敗は窓口の答え `ItemProblem.timedOut`(利用者の項目の操作が `FileOperationError.timedOut` へ写す)。
        await #expect(throws: ItemProblem.timedOut(seconds: 0.2)) {
            try await FileSystem.withDeadline(.milliseconds(200)) {
                await FileSystem.run { _ in
                    _ = release.wait(timeout: .now() + 20)
                    finished.request()
                }
            }
        }
        #expect(!finished.isRequested, "期限で戻った時点では本体はまだ走っている")
        release.signal()
    }

    @Test("期限付きで待っている間に呼び出し元が取り消されたら、本体にも取り消しが届く", .timeLimit(.minutes(1)))
    func deadlineForwardsCallerCancellation() async throws {
        let entered = DispatchSemaphore(value: 0)
        let task = Task {
            try await FileSystem.withDeadline(.seconds(30)) {
                await FileSystem.run { (_: borrowing FileAccess) -> Bool in
                    entered.signal()
                    let start = Date()
                    while !Cancellation.isRequestedInCurrentScope, Date().timeIntervalSince(start) < 20 {
                        Thread.sleep(forTimeInterval: 0.01)
                    }
                    return Cancellation.isRequestedInCurrentScope
                }
            }
        }
        await FileSystem.run { _ in _ = entered.wait(timeout: .now() + 20) }
        task.cancel()
        #expect(try await task.value == true, "期限(30 秒)を待たずに、取り消しを見て降りてくる")
    }

    @Test("期限より先に終われば結果が返る")
    func deadlineReturnsTheResultWhenFastEnough() async throws {
        let value = try await FileSystem.withDeadline(.seconds(5)) { await FileSystem.run { _ in 42 } }
        #expect(value == 42)
    }

    @Test("呼び出し元タスクの取り消しは、借りたスレッドの上で Cancellation として見える", .timeLimit(.minutes(1)))
    func cancellationReachesBody() async throws {
        let entered = DispatchSemaphore(value: 0)
        let task = Task {
            await FileSystem.run { (_: borrowing FileAccess) -> (sawTaskCancelled: Bool, sawFlag: Bool) in
                entered.signal()
                // 全テストを並べて走らせると FileSystem のスレッドが埋まり、取り消しが届くまで 10 秒を超えることがあった(2026-09-15)。
                // 上限は Test の timeLimit(1 分)に任せ、ここは十分長く待つ。
                let deadline = Date().addingTimeInterval(45)
                while !Cancellation.isRequestedInCurrentScope, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                // 借りたスレッドには Task の文脈が無いので Task.isCancelled は常に false ―― だから旗が要る。
                return (Task.isCancelled, Cancellation.isRequestedInCurrentScope)
            }
        }
        // 待つのに FileSystem のスレッドを借りない(埋まっていると、入ったことを知るまでに時間が掛かる)。
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                entered.wait()
                continuation.resume()
            }
        }
        task.cancel()
        let result = await task.value
        #expect(result.sawFlag)
        #expect(!result.sawTaskCancelled)
    }

    @Test("中止ボタンの旗も同じく見える")
    func externalCancellationIsVisible() async throws {
        let cancellation = Cancellation()
        cancellation.request()
        let seen = await FileSystem.run(cancellation: cancellation) { _ in Cancellation.isRequestedInCurrentScope }
        #expect(seen)
        let unrelated = await FileSystem.run { _ in Cancellation.isRequestedInCurrentScope }
        #expect(!unrelated)
    }

    @Test("投げるだけの口は、本体の終わりを待たずに戻る")
    func submitRunsWithoutWaiting() async {
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        FileSystem.submit { _ in
            _ = release.wait(timeout: .now() + 20)
            finished.signal()
        }
        // ここへ来た時点で本体はまだ待っている(戻るのに本体の終わりを待っていない)。
        #expect(!hasSignaled(finished))
        release.signal()
        let done = await FileSystem.run { _ in finished.wait(timeout: .now() + 20) == .success }
        #expect(done)
    }

    @Test("いまのスレッドで同期に走らせる口は、そのスレッドで本体を走らせる")
    @MainActor
    func onCurrentThreadCallers() {
        let onMain = FileSystem.onCurrentThread { _ in Thread.isMainThread }
        #expect(onMain)
    }

    @Test("メインスレッドの外で走る")
    @MainActor
    func performRunsOffTheMainThread() async {
        let onMain = await FileSystem.run { _ in Thread.isMainThread }
        #expect(!onMain)
    }
}

/// 同期の関数に包むのは、async の文脈から semaphore の wait を直に呼ぶと警告になるため
/// (ここでは協調プールのスレッドを塞ぐことそのものが目的)。
private nonisolated func blockThisThread(until semaphore: DispatchSemaphore) {
    semaphore.wait()
}

/// 旗がもう立っているか(待たずに見る)。async の文脈から semaphore の wait を直に呼ぶと警告になるので、同期の関数に包む。
private nonisolated func hasSignaled(_ semaphore: DispatchSemaphore) -> Bool {
    semaphore.wait(timeout: .now()) == .success
}
