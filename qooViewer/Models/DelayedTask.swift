import AppKit
import Foundation
import Observation
import Synchronization

extension Task where Success == Void, Failure == Never {
    /// `delay` だけ待ち、その間に取り消されていなければ `work` をする。
    ///
    /// 時限は main の `DispatchQueue`: `Task.sleep` は協調スレッドプールが塞がると発火しない(FileSystem.swift の型コメントの実測)。
    @discardableResult
    nonisolated static func after(_ delay: Duration, _ work: @escaping @MainActor () async -> Void) -> Task {
        Task { @MainActor in
            if delay > .zero {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay.fileIOSeconds) { continuation.resume() }
                }
            }
            guard !Task<Never, Never>.isCancelled else { return }
            await work()
        }
    }
}

nonisolated extension Task where Success == Never, Failure == Never {
    /// 呼んだ側(メイン・actor)の外で計算し、終わりを待つ。`Task.detached` は外側の取り消しを受け継がないので、手で渡す
    /// (途中で打ち切れる計算は、`work` が `Task.isCancelled` を見る)。
    static func offMain<Value: Sendable, Problem: Error>(
        priority: TaskPriority, _ work: sending @escaping () async throws(Problem) -> Value
    ) async throws(Problem) -> Value {
        let task = Task<Result<Value, Problem>, Never>.detached(priority: priority) {
            do throws(Problem) { return .success(try await work()) } catch { return .failure(error) }
        }
        return try await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }.get()
    }

    /// `interval` おきに `condition` を見に行き、真になるか取り消されるまで待つ。終わりの知らせが来ない相手(押したままのボタン・
    /// 動かし続ける帯)だけに使う。知らせのある相手は、知らせで待つ。
    nonisolated(nonsending) static func poll(every interval: Duration, until condition: () async -> Bool) async {
        while !isCancelled, await !condition() {
            try? await sleep(for: interval)
        }
    }
}

extension Array {
    /// メインで `size` 件ずつ処理し、合間にメインを譲る。`isWanted` が偽になったら残りはしない。
    func forEachBatch(of size: Int, while isWanted: () -> Bool = { true }, _ body: ([Element]) -> Void) async {
        var rest = self[...]
        while !rest.isEmpty, isWanted() {
            body(Array(rest.prefix(Swift.max(1, size))))
            rest = rest.dropFirst(Swift.max(1, size))
            // `Task.yield()` ではなく眠る: 譲った先がメインキューの同じ汲み出しの中で戻ってくると、入力の処理・描画が挟まらない。
            if !rest.isEmpty { try? await Task<Never, Never>.sleep(for: .milliseconds(1)) }
        }
    }
}

/// 何度頼まれても、まとめて 1 回だけ行う(次のメインの周回か、次の画面の更新か、列の順番が来たときに)。どのスレッドからでも頼める。行うのは最初に
/// 頼んだときの `work`(その時点の状態を読む)。印は `work` の前に下ろすので、その間に頼まれたぶんはもう 1 回になる。
nonisolated final class CoalescedWork: Sendable {
    /// いつ行うか。
    enum Moment {
        case nextTurn
        /// 画面が描き直されるとき。続けざまに変わる値を見せるためのもの(それより細かく渡しても見えない)。画面が眠っている間は来ない。
        case nextFrame
        /// 列に並んでいる仕事が済んだら(順番を待つ間に頼まれたぶんも同じ 1 回になる)。1 件ずつ続けて届く変化を、重い受け手へ
        /// 受け手の進む速さで渡すためのもの。列が空なら待たない。
        case turn(in: SerialWork)
    }

    private let isScheduled = Mutex(false)

    func schedule(at moment: Moment = .nextTurn, _ work: @escaping @MainActor () async -> Void) {
        let wasScheduled = isScheduled.withLock { value in
            defer { value = true }
            return value
        }
        guard !wasScheduled else { return }
        Task { @MainActor in
            let run = { @MainActor @Sendable in
                self.isScheduled.withLock { $0 = false }
                await work()
            }
            switch moment {
            case .nextTurn: await run()
            case .nextFrame:
                await ScreenFrame.next()
                await run()
            case .turn(let queue): queue.add(run)
            }
        }
    }
}

/// 次の画面の更新を待つ(`CoalescedWork.Moment.nextFrame`)。
@MainActor
private final class ScreenFrame: NSObject {
    private let continuation: CheckedContinuation<Void, Never>

    private init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

    /// 画面が無ければ待たない。
    static func next() async {
        guard let screen = NSScreen.main else { return }
        await withCheckedContinuation { continuation in
            // `CADisplayLink` は、止めるまで相手を持ち続ける。
            screen.displayLink(target: ScreenFrame(continuation), selector: #selector(fire)).add(to: .main, forMode: .common)
        }
    }

    @objc private func fire(_ link: CADisplayLink) {
        link.invalidate()
        continuation.resume()
    }
}

/// 頼まれた順に 1 つずつ、前の仕事が済んでから次をする列(2026-12-30。以前は 11 か所が、前の仕事の `Task` を控えて待つ書き方をそれぞれ
/// 持っていた)。済んでいない仕事があるかは画面から見張れる。
@MainActor
@Observable
final class SerialWork {
    /// 済んでいない仕事(頼まれた順。先頭が走っているもの)。
    var tasks: [Task<Void, Never>] { entries.map(\.task) }
    private var entries: [(serial: Int, task: Task<Void, Never>)] = []
    @ObservationIgnored private var serial = 0

    /// 並んだ仕事を、終了の前に待つ仕事として数えるか(`RunningWorkRegistry.start` の種類。並んでいる間も数える)。
    private let counting: RunningWorkRegistry.Kind?
    private let priority: TaskPriority?

    /// - Parameter counting: **確定した変更を書く列は `.save`**。次の起動でやり直せる仕事・画面のための仕事は nil。既定値を置かないのは、
    ///   列を作る所が必ず決めるため(決め忘れると、終了で変更が黙って消える)。
    /// - Parameter priority: 数えない仕事の優先度(nil なら頼んだ側のもの)。
    nonisolated init(counting: RunningWorkRegistry.Kind?, priority: TaskPriority? = nil) {
        self.counting = counting
        self.priority = priority
    }

    var isEmpty: Bool { entries.isEmpty }

    /// 列の後ろに並べる。返す Task はその仕事が済むまで。取り消しても順は守り、`work` は呼ぶ(中で `Task.isCancelled` を見る)。
    @discardableResult
    func add(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = entries.last?.task
        serial += 1
        let mine = serial
        let run = { @MainActor @Sendable in
            await previous?.value
            await work()
            self.entries.removeAll { $0.serial == mine }
        }
        let task = counting.map { RunningWorkRegistry.start($0, run) } ?? Task(priority: priority) { await run() }
        entries.append((mine, task))
        return task
    }

    /// 並んでいる仕事が(待つ間に足されたものも)すべて済むまで待つ。
    func settle() async {
        while let last = entries.last { await last.task.value }
    }

    /// すべて取り消して忘れる(次の仕事は、取り消したものの終わりを待たない)。
    func cancelAll() {
        entries.forEach { $0.task.cancel() }
        entries = []
    }
}
