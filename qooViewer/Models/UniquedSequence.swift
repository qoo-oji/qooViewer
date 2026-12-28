nonisolated extension Sequence {
    /// `key` が同じものは先のものだけを残す(並びはそのまま)。
    func uniqued<Key: Hashable>(by key: (Element) -> Key) -> [Element] {
        var seen: Set<Key> = []
        return filter { seen.insert(key($0)).inserted }
    }
}
