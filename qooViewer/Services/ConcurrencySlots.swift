/// actor が持つ「同時に走らせてよい数」の枠と、空き待ちの列(表示要求の列と、後回しにする列の 2 本)。ページのフルサイズの
/// デコード・サムネイルのデコード・コレクションの札の合成がそれぞれ写していたものをまとめた(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の E3)。
///
/// 使い方(actor の中で):
/// ```
/// if slots.takeIfFree() { return }
/// await withCheckedContinuation { slots.enqueue($0) }
/// ...
/// slots.release()
/// ```
/// **起こされた時点で枠は自分のもの**(`release` は数を減らさずに次を起こす)。取り消されたタスクも一度は起こされ、呼び出し側の
/// 取り消しの確かめで即座に `release` へ進むので、枠が漏れることはない。空きが出たら表示要求の列を先に起こす。
nonisolated struct ConcurrencySlots {
    let limit: Int
    private(set) var active = 0

    private struct Waiter {
        /// 合流の突き合わせ用の鍵(`promote(key:)`)。無い経路は nil。
        let key: String?
        let continuation: CheckedContinuation<Void, Never>
    }
    private var urgent: [Waiter] = []
    private var deferred: [Waiter] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// 空いていれば取る(取れたら true)。
    mutating func takeIfFree() -> Bool {
        guard active < limit else { return false }
        active += 1
        return true
    }

    /// 空き待ちに並ぶ。`isDeferred` なら後回しの列(先読み)。
    mutating func enqueue(_ continuation: CheckedContinuation<Void, Never>, key: String? = nil, isDeferred: Bool = false) {
        let waiter = Waiter(key: key, continuation: continuation)
        if isDeferred {
            deferred.append(waiter)
        } else {
            urgent.append(waiter)
        }
    }

    /// 枠を返す。待っている人がいれば、数を減らさずにその人へ渡す(表示要求の列が先)。
    mutating func release() {
        if !urgent.isEmpty {
            urgent.removeFirst().continuation.resume()
        } else if !deferred.isEmpty {
            deferred.removeFirst().continuation.resume()
        } else {
            active -= 1
        }
    }

    /// 後回しの列に並んでいる `key` の待ちを、表示要求の列の末尾へ移す。同じ鍵が 2 つあるときは新しい方(後ろ)。
    mutating func promote(key: String) {
        guard let index = deferred.lastIndex(where: { $0.key == key }) else { return }
        urgent.append(deferred.remove(at: index))
    }

    /// テスト用: 空いているぶんすべてを塞ぐ(塞いだ数を返す)。
    mutating func occupyAllForTesting() -> Int {
        let free = max(limit - active, 0)
        active += free
        return free
    }

    /// テスト用: 待ちの数(表示要求の列・後回しの列)。
    var waiterCounts: (urgent: Int, deferred: Int) {
        (urgent.count, deferred.count)
    }
}
