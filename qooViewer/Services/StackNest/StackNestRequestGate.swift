import Foundation
import Synchronization

/// StackNest の要求の同時数を絞る門(スレッドを塞がずに待つ)。接続先(StackNest の 127.0.0.1 のポート)ごとに 1 つで、同じ StackNest の
/// 本どうしは共有する(StackNestSessions.Book.gate)。
///
/// ■ なぜ要るか(2026-10-18 のレビュー)
/// 以前はページの取り寄せのたびに `FileSystem` のスレッドを 1 本借り、部品の同期の口(`StackNestBlockingReader`)で応答を待っていた。
/// 取り寄せはデコードの枠の外なので、ページ一覧のセル・先読み・寸法の下調べが頼んだ数だけ同時にスレッドが塞がり(1 本最長 25 秒×
/// 最大 3 回)、StackNest が応答しないと数ウインドウでプロセスのスレッドの上限(512)に届いて、ほかの本やファイルブラウザの
/// 読み書きまで止まりえた。StackNest が応答していても、受け取ったバイト列が枠の数を超えて同時にメモリに載った。また、接続先
/// 1 つに同時 6 本までしかつながらないので、後ろに並んだ要求は待ちの時間切れ(部品は並んでいる間も数える)で失敗しえた ―― 先読みの
/// 後ろに並んだ表示のページも。
///
/// 今は部品の async の口で待ち(スレッドを使わない)、その前にこの門で同時数を絞る:
/// - 合わせて `totalLimit`(接続先 1 つの同時の接続数と同じ 6)まで。
/// - 先読み・サムネイル・寸法(`background`)は、そのうち `backgroundLimit`(4)まで。残り(少なくとも 2)は表示が使える。
/// - 表示(`display`)は空いていればいくつでも使える(応答の止まった表示のページが 2 つあっても、3 つ目の表示は通る)。
/// - 空きが出たら、待っている表示を先に通す。
/// PageLoader は許可をデコードが終わるまで持つので、取り寄せたまま枠を待つバイト列も門の数で頭打ちになる。
///
/// 背景の列で待っている読み込みに表示の要求が合流したら(PageLoader の先読みに表示が追いついた)、`promote(key:)` でその待ちを
/// 表示の列へ移す(PageLoader の `promoteDecodeWaiter` と同じ考え)。
///
/// 待っている間に取り消されたら `CancellationError` で抜ける(許可は取らない)。**許可を渡された後、受け取る前に取り消されたときも
/// 同じ**(許可は返す)。空きが出た瞬間に渡された待ちの取り消しは `onCancel` からは止められない(もう並んでいない)ので、受け取る側の
/// `acquire` が見る ―― 以前は「許可を持った呼び出し側が見る」として誰も見ておらず、取り消されたサムネイルの取り寄せが StackNest へ
/// 飛んだ(2026-10-25、CI の macOS 27 で実測: 先に飛んでいた 4 件の取り消しで枠が空き、取り消し待ちの 2 件が門を通った)。
nonisolated final class StackNestRequestGate: @unchecked Sendable {
    /// `display` はいま表示するページ・利用者の操作(書き出し・情報など)、`background` は先読み・サムネイル・寸法の下調べ。
    typealias Lane = ConcurrencySlots.Lane

    /// 合わせた同時数。接続先 1 つの同時の接続数(URLSession の既定の 6。StackNestConnector はこれに manifest と書き戻しの分の
    /// 余りを足した `StackNestConnectorPolicy.maxConnectionsPerHost`)。
    static let totalLimit = 6
    /// そのうち、先読み・サムネイル・寸法が使える数。残りは表示のために空けておく。
    static let backgroundLimit = 4

    /// 許可 1 つ。`release()` を呼ぶか、手放したときに返る(返すのは 1 度だけ)。
    final class Permit: @unchecked Sendable {
        private weak var gate: StackNestRequestGate?
        /// どちらの列の許可か(背景の列で並んでいて表示の列へ移ったものは表示の列)。
        let lane: Lane
        private let isReleased = Mutex(false)

        fileprivate init(gate: StackNestRequestGate, lane: Lane) {
            self.gate = gate
            self.lane = lane
        }

        func release() {
            let wasReleased = isReleased.withLock { value in
                defer { value = true }
                return value
            }
            if !wasReleased { gate?.slots.withLock { $0.release(lane) } }
        }

        deinit { release() }
    }

    private let slots = Mutex(ConcurrencySlots(limit: totalLimit, backgroundLimit: backgroundLimit))

    init() {}

    /// 許可を取る(空くまで待つ)。取り消されたら `CancellationError`。
    /// - Parameter key: `promote(key:)` で表示の列へ移すための鍵(PageLoader の inFlightKey)。
    func acquire(_ lane: Lane, key: String? = nil) async throws -> Permit {
        try Task.checkCancellation()
        let id = UUID()
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Lane?, Never>) in
                slots.withLock {
                    // 取り消しの閉包が先に走っていたら並ばない(この後に走るなら、ロックを待って列から外す)。
                    if Task.isCancelled {
                        continuation.resume(returning: nil)
                    } else if $0.takeIfFree(lane) {
                        continuation.resume(returning: lane)
                    } else {
                        $0.enqueue(continuation, id: id, key: key, lane: lane)
                    }
                }
            }
        } onCancel: {
            slots.withLock { $0.cancel(id: id) }
        }
        guard let granted else { throw CancellationError() }
        let permit = Permit(gate: self, lane: granted)
        // 渡された後に取り消されていたら、許可を返して抜ける(型コメント)。
        if Task.isCancelled {
            permit.release()
            throw CancellationError()
        }
        return permit
    }

    /// 背景の列で `key` の待ちがあれば表示の列へ移す(空いていればその場で許可を渡す)。
    func promote(key: String) {
        slots.withLock { $0.promote(key: key) }
    }

    /// いま使っている数(試験用)。
    func inUseCount(_ lane: Lane) -> Int {
        slots.withLock { lane == .background ? $0.activeInBackground : $0.active - $0.activeInBackground }
    }

    /// 待っている数(試験用)。
    func waiterCount(_ lane: Lane) -> Int {
        slots.withLock { lane == .background ? $0.waiterCounts.background : $0.waiterCounts.display }
    }
}
