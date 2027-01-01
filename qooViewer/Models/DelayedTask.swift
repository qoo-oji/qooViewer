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
    /// 途中で打ち切れる計算をメインの外でする。`Task.detached` は外側の取り消しを受け継がないので、手で渡す
    /// (`work` は `Task.isCancelled` を見る)。
    static func offMain<Value: Sendable>(
        priority: TaskPriority, _ work: @escaping @Sendable () async -> Value
    ) async -> Value {
        let task = Task<Value, Never>.detached(priority: priority) { await work() }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// `interval` おきに `probe` を見に行き、値が返ったらそれを返す。`limit` 回見ても・取り消されても無ければ nil。
    /// 知らせの来ない相手(画面に出たウインドウ・別の仕事の終わり)を待つ所はどこもこれを使う。
    nonisolated(nonsending) static func poll<Value>(
        every interval: Duration, limit: Int = .max, _ probe: () async -> Value?
    ) async -> Value? {
        for _ in 0..<limit {
            if let value = await probe() { return value }
            try? await sleep(for: interval)
            if isCancelled { return nil }
        }
        return nil
    }

    /// `condition` が真になるまで待つ(上限・取り消しは `poll` と同じ)。真になったか。
    @discardableResult
    nonisolated(nonsending) static func poll(
        every interval: Duration, limit: Int = .max, until condition: () async -> Bool
    ) async -> Bool {
        await poll(every: interval, limit: limit) { await condition() ? true : nil } ?? false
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

/// 何度頼まれても、まとめて 1 回だけ行う(既定は次のメインの周回。`delay` を渡せば、最初に頼まれてからその間を置いて)。どのスレッド
/// からでも頼める。行うのは最初に頼んだときの `work`(その時点の状態を読む)。印は `work` の前に下ろすので、その間に頼まれたぶんは
/// もう 1 回になる。
nonisolated final class CoalescedWork: Sendable {
    private let isScheduled = Mutex(false)

    func schedule(after delay: Duration = .zero, _ work: @escaping @MainActor () async -> Void) {
        let wasScheduled = isScheduled.withLock { value in
            defer { value = true }
            return value
        }
        guard !wasScheduled else { return }
        Task.after(delay) {
            self.isScheduled.withLock { $0 = false }
            await work()
        }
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

    /// - Parameter counting: **確定した変更を書く列は `.save`**。次の起動でやり直せる仕事・画面のための仕事は nil。既定値を置かないのは、
    ///   列を作る所が必ず決めるため(決め忘れると、終了で変更が黙って消える)。
    init(counting: RunningWorkRegistry.Kind?) { self.counting = counting }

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
        let task = counting.map { RunningWorkRegistry.start($0, run) } ?? Task { await run() }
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
