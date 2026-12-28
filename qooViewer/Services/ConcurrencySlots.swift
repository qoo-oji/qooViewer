import Foundation

/// 「同時に走らせてよい数」の枠と、空き待ちの列(表示要求の列と、後回しにする列の 2 本)。ページのフルサイズのデコード・サムネイルの
/// デコード・コレクションの札の合成・表紙の名前の読み込み・StackNest の要求の門・ファイルブラウザの絵がそれぞれ写していたものを
/// まとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の E3)。持ち主(actor・メインアクターの型・
/// `Mutex`)の隔離の中で使う。
///
/// 使い方:
/// ```
/// if slots.takeIfFree() { return }
/// _ = await withCheckedContinuation { slots.enqueue($0) }
/// ...
/// slots.release()
/// ```
/// **起こされた時点で枠は自分のもの**(`release` が数えてから起こす)。取り消されたタスクも一度は起こされ、呼び出し側の
/// 取り消しの確かめで即座に `release` へ進むので、枠が漏れることはない。並んでいる間に抜けたい所は `cancel(id:)`(枠を持たずに nil で
/// 起きる)。空きが出たら表示要求の列を先に起こす。
nonisolated struct ConcurrencySlots {
    enum Lane: Sendable { case display, background }

    let limit: Int
    /// そのうち後回しの列が使える数(残りは表示要求のために空けておく)。nil なら分けない。
    let backgroundLimit: Int?
    private(set) var active = 0
    /// 後回しの列に渡した数(`backgroundLimit` があるときだけ数える)。
    private(set) var activeInBackground = 0

    private struct Waiter {
        /// この待ちだけのもの(`cancel(id:)`)。鍵では取り消さない ―― 同じ鍵の別の待ちを外しうる。
        let id: UUID
        /// 突き合わせ用の鍵(`promote(key:)`)。無い経路は nil。
        let key: String?
        let continuation: CheckedContinuation<Lane?, Never>
    }
    private var display: [Waiter] = []
    private var background: [Waiter] = []

    init(limit: Int, backgroundLimit: Int? = nil) {
        self.limit = limit
        self.backgroundLimit = backgroundLimit
    }

    /// 空いていれば取る(取れたら true)。
    mutating func takeIfFree(_ lane: Lane = .display) -> Bool {
        guard active < limit else { return false }
        if lane == .background, let backgroundLimit {
            guard activeInBackground < backgroundLimit else { return false }
            activeInBackground += 1
        }
        active += 1
        return true
    }

    /// 空き待ちに並ぶ。起きたときに受け取るのは、枠を取った列(`promote` で移っていれば表示要求の列)。取り消されたら nil。
    mutating func enqueue(
        _ continuation: CheckedContinuation<Lane?, Never>, id: UUID = UUID(), key: String? = nil, lane: Lane = .display
    ) {
        let waiter = Waiter(id: id, key: key, continuation: continuation)
        if lane == .display { display.append(waiter) } else { background.append(waiter) }
    }

    /// 枠を返し、空いたぶんを待っている人へ渡す(表示要求の列が先)。
    mutating func release(_ lane: Lane = .display) {
        active -= 1
        if lane == .background, backgroundLimit != nil { activeInBackground -= 1 }
        resumeWaiters()
    }

    /// 後回しの列に並んでいる `key` の待ちを、表示要求の列の末尾へ移す(表示要求として空いていればその場で起こす)。同じ鍵が 2 つ
    /// あるときは新しい方(後ろ)。前の方は、取り消した読み込みの古い待ちでありうる。
    mutating func promote(key: String) {
        guard let index = background.lastIndex(where: { $0.key == key }) else { return }
        display.append(background.remove(at: index))
        resumeWaiters()
    }

    /// `id` の待ちを列から外して起こす(枠は渡さない)。もう起こされていれば何もしない。
    mutating func cancel(id: UUID) {
        if let index = display.firstIndex(where: { $0.id == id }) {
            display.remove(at: index).continuation.resume(returning: nil)
        } else if let index = background.firstIndex(where: { $0.id == id }) {
            background.remove(at: index).continuation.resume(returning: nil)
        }
    }

    private mutating func resumeWaiters() {
        while !display.isEmpty, takeIfFree(.display) { display.removeFirst().continuation.resume(returning: .display) }
        while !background.isEmpty, takeIfFree(.background) { background.removeFirst().continuation.resume(returning: .background) }
    }

    /// テスト用: 空いているぶんすべてを塞ぐ(塞いだ数を返す)。
    mutating func occupyAllForTesting() -> Int {
        let free = max(limit - active, 0)
        active += free
        return free
    }

    /// テスト用: 待ちの数(表示要求の列・後回しの列)。
    var waiterCounts: (display: Int, background: Int) {
        (display.count, background.count)
    }
}
