import Foundation

@testable import qooViewer

/// テストの「応答しない場所」と時計(`FileSystem.stalling`。`each` の入口で待たせる)。
nonisolated final class StallTesting: ReadStalling, @unchecked Sendable {
    private let folder: PlaceKey
    private let fails: Bool
    private let condition = NSCondition()
    private var isHeld = true
    private var clocks: [ObjectIdentifier: @Sendable () -> Void] = [:]
    private var held: Set<ObjectIdentifier> = []
    private var waiting = 0
    /// 止まっている読み取りの数。
    var waitingCount: Int { condition.withLock { waiting } }

    /// - Parameter folder: この下のパスを読もうとした `each` は、`release()` まで止まる。
    /// - Parameter fails: 止まる代わりに、共有の失敗(`ETIMEDOUT`)がすぐ返る。
    init(holding folder: URL, fails: Bool = false) {
        self.folder = PlaceKey(folder)
        self.fails = fails
    }

    /// 止める場所のパスか(並んで走るほかのテストの場所と混ざらないよう、場所の名前にもこれを使う)。
    func root(of path: String) -> String? {
        PlaceKey(path: path).isAtOrUnder(folder) ? "stalled \(ObjectIdentifier(self))" : nil
    }

    func wait(at path: String) {
        guard root(of: path) != nil else { return }
        if fails {
            _ = ItemProblem(errno: ETIMEDOUT)
            return
        }
        condition.withLock {
            waiting += 1
            guard isHeld, let mine = Cancellation.currentProgress.map(ObjectIdentifier.init) else { return }
            held.insert(mine)
            while isHeld { condition.wait() }
        }
    }

    /// 止まっていた場所の応答が戻る。
    func release() {
        condition.withLock {
            isHeld = false
            held = []
            condition.broadcast()
        }
    }

    /// 期限の時計を預かる(`FileSystem.withDeadline`。時間では進めない)。
    func keep(_ tick: @escaping @Sendable () -> Void, of progress: ReadProgress) {
        condition.withLock {
            clocks[ObjectIdentifier(progress)] = tick
            condition.broadcast()
        }
    }

    /// 見切るまでの時間が過ぎたことにする。止めている読み取りがあれば、その期限だけを進める(同じ時に読んでいるほかの場所を巻き込まない)。
    func passStallLimit() { pass(FileSystem.ticksPerDeadline + 1) }

    /// いま止めている読み取りだけを見切らせる(止めていなければ何もしない)。
    func passStallLimitOfHeldReads() {
        if condition.withLock({ !held.isEmpty }) { passStallLimit() }
    }

    /// 見切る手前まで。
    func passMostOfStallLimit() { pass(FileSystem.ticksPerDeadline - 1) }

    private func pass(_ count: Int) {
        let ticks = condition.withLock {
            while held.contains(where: { clocks[$0] == nil }) { condition.wait() }
            return held.isEmpty ? Array(clocks.values) : held.compactMap { clocks[$0] }
        }
        for _ in 0..<count { ticks.forEach { $0() } }
    }
}
