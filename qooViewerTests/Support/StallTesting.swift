import Foundation

@testable import qooViewer

/// テストの「応答しない場所」と時計(`FileSystem.stalling`。`each` の入口で待たせる)。
nonisolated final class StallTesting: ReadStalling, @unchecked Sendable {
    private let folder: PlaceKey
    private let failure: Int32?
    private let condition = NSCondition()
    private var isHeld = true
    private var clocks: [ObjectIdentifier: @Sendable () -> Void] = [:]
    private var held: Set<ObjectIdentifier> = []
    private var waiting = 0
    private var asked = 0
    private var releasedFailure: Int32?
    private var notices = 0
    /// 止まっている読み取りの数。
    var waitingCount: Int { condition.withLock { waiting } }
    /// この場所を読もうとした回数。
    var askedCount: Int { condition.withLock { asked } }
    /// 「応答が戻った」と知らせた回数。
    var noticeCount: Int { condition.withLock { notices } }

    /// - Parameter folder: この下のパスを読もうとした `each` は、`release()` まで止まる。
    /// - Parameter fails: 止まる代わりに、共有の失敗(`failure`)がすぐ返る。
    init(holding folder: URL, fails: Bool = false, with failure: Int32 = ETIMEDOUT) {
        self.folder = PlaceKey(folder)
        self.failure = fails ? failure : nil
    }

    /// 止める場所のパスか(並んで走るほかのテストの場所と混ざらないよう、場所の名前にもこれを使う)。
    func root(of path: String) -> String? {
        PlaceKey(path: path).isAtOrUnder(folder) ? "stalled \(ObjectIdentifier(self))" : nil
    }

    func wait(at path: String) {
        guard root(of: path) != nil else { return }
        condition.withLock { asked += 1 }
        if let failure {
            _ = ItemProblem(errno: failure)
            return
        }
        condition.withLock {
            waiting += 1
            guard isHeld, let mine = Cancellation.currentProgress.map(ObjectIdentifier.init) else { return }
            held.insert(mine)
            while isHeld { condition.wait() }
            if let releasedFailure { _ = ItemProblem(errno: releasedFailure) }
        }
    }

    func noteResponding() { condition.withLock { notices += 1 } }

    /// 止まっていた場所の応答が戻る(`failure` があれば、その失敗で戻る)。
    func release(with failure: Int32? = nil) {
        condition.withLock {
            releasedFailure = failure
            isHeld = false
            held = []
            condition.broadcast()
        }
    }

    /// `release()` の後、また止める。
    func hold() { condition.withLock { isHeld = true } }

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
