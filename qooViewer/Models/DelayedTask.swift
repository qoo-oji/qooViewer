extension Task where Success == Void, Failure == Never {
    /// `delay` だけ待ち、その間に取り消されていなければ `work` をする。
    @discardableResult
    nonisolated static func after(_ delay: Duration, _ work: @escaping @MainActor () async -> Void) -> Task {
        Task { @MainActor in
            if delay > .zero { try? await Task<Never, Never>.sleep(for: delay) }
            guard !Task<Never, Never>.isCancelled else { return }
            await work()
        }
    }
}
