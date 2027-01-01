import Foundation

/// 同じ結果を待つ人の束。1 人が取り消されたらその人だけを nil で起こし、結果が出たら残りの全員へ配る。
/// **待っている人には必ず答える**(CheckedContinuation を捨てると待つ側が永遠に止まる)。
@MainActor
final class ResultWaiters<Value: Sendable> {
    private var continuations: [UUID: CheckedContinuation<Value?, Never>] = [:]

    nonisolated init() {}

    var isEmpty: Bool { continuations.isEmpty }

    /// 束に加わって待つ。
    /// - Parameters:
    ///   - joined: 加わった直後に呼ぶ(仕事を始める)。
    ///   - left: 取り消されて抜けた直後に呼ぶ(`isEmpty` なら要らなくなった仕事を捨てる)。
    func wait(joined: () -> Void = {}, left: @escaping @MainActor () -> Void = {}) async -> Value? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    left()
                    return
                }
                continuations[id] = continuation
                joined()
            }
        } onCancel: {
            Task { @MainActor in
                guard let continuation = self.continuations.removeValue(forKey: id) else { return }
                continuation.resume(returning: nil)
                left()
            }
        }
    }

    func resumeAll(returning value: Value?) {
        let waiting = continuations.values
        continuations = [:]
        for continuation in waiting { continuation.resume(returning: value) }
    }
}
