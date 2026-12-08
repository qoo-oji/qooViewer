import Foundation

/// **待ちの口**(テストのための口。2026-12-07、保存データの読み書きの共通化の段 0 ―― docs/plans/db-access-plan-2026-12-07.md §3)。
///
/// ■ なぜ要るのか
/// 保存データを書く前に待つ所(`FileIO.perform` の I/O など)では、待つ間に状況が変わったとき(機能の OFF・シークレットフォルダにする・
/// 削除・移動・窓を閉じる・後の操作)に、待つ前の判定のまま書かないことが要る(点検表 docs/plans/db-access-wait-checklist-2026-12-07.md の
/// P0)。それをテストで確かめるには「待ちの最中」に出来事を起こす必要があるが、I/O は一瞬で終わるので、時間で狙うことはできない
/// (CLAUDE.md「Tests wait for conditions, not time」)。ここでテストは、待ちに入った合図を受け、その間に出来事を起こし、それから待ちを進める。
///
/// ■ アプリの動きは変えない
/// 置き場所は **TaskLocal**(`UserFeedback.recorder`・`SheetScripting.responder` と同じ)。テストが `WaitGate.$current.withValue(gate) { … }`
/// の中で入口を叩いたときだけ働き、差し込んでいない経路(アプリ・ほかのテスト)は TaskLocal を 1 回読むだけで素通りする。入口から同期で
/// 作った `Task { }` までは届く(`Task.detached` には届かない ―― 届かない待ちはこの口では止められない)。
///
/// ■ 止める所
/// 待ちの**終わり**(`FileIO.perform` なら、借りたスレッドで本体が済み、呼び出し側へ戻る直前)。本体は待つ前の状態で読み終えているので、
/// ここで止めると「古い材料を持ったまま、書く手前で待っている」状態を作れる。
nonisolated final class WaitGate: @unchecked Sendable {
    /// 差し込まれた口(テストのための口)。
    @TaskLocal static var current: WaitGate?

    /// 待ちの種類(点検表の「待ち」の列)。
    enum Kind: Sendable, Equatable {
        /// `FileIO.perform` の I/O(W1)。
        case fileIO
        /// 保存データの読み込みが途中で譲る間(W2 ―― `LibraryImportExportService.yieldPeriodically`。2026-12-08、段 2 のレビュー R2-4 で足した)。
        case importYield
        /// 区切って書く間に譲るところ(`BookMetadataStore.upsertAllInBatches` の区切りの間。2026-12-08、段 5g ―― 保存データの読み込みの
        /// メタデータの区切りの間の付け替え・利用者の書き込み(点検表 D9 の K4・K6)をテストで起こすため)。
        case batchYield
    }

    private let lock = NSLock()
    /// 止める到着の番号(0 始まり、到着順)。
    private let heldArrivals: Set<Int>
    private var arrivals: [Kind] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    private var isReleased = false

    /// - Parameter holding: 止める到着の番号(0 始まり)。既定は最初の 1 つだけ。止めない到着は記録してすぐ通す。
    init(holding: Set<Int> = [0]) {
        heldArrivals = holding
    }

    /// 待ちの終わりで呼ぶ(アプリの側)。止める番号なら、`release()` まで戻らない。
    static func pass(_ kind: Kind) async {
        guard let gate = current else { return }
        await gate.arrive(kind)
    }

    private func arrive(_ kind: Kind) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            let index = arrivals.count
            arrivals.append(kind)
            let holds = !isReleased && heldArrivals.contains(index)
            if holds { held.append(continuation) }
            lock.unlock()
            if !holds { continuation.resume() }
        }
    }

    /// ここまでに届いた到着(テストの側)。
    var arrivedKinds: [Kind] {
        lock.lock(); defer { lock.unlock() }
        return arrivals
    }

    /// 止めている到着の数(テストの側)。
    var heldCount: Int {
        lock.lock(); defer { lock.unlock() }
        return held.count
    }

    /// 止めている到着をすべて進め、以後は止めない(テストの側)。
    func release() {
        lock.lock()
        isReleased = true
        let waiting = held
        held = []
        lock.unlock()
        waiting.forEach { $0.resume() }
    }
}
