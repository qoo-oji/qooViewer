/// 最後に触った順を覚える辞書。上限を超えたぶんを古い順に手放す入れ物(`MemoryLRUCache`・`NestedArchiveResolver`・`PDFDocumentCache`)の芯で、
/// 上限の決め方は使う側が持つ。
///
/// 配列の先頭削除・中間削除は O(n) だが、n は最大でも数百で、ページ送り 1 回あたり数回しか動かないので問題にならない。
nonisolated struct RecencyOrdered<Key: Hashable, Value> {
    private(set) var values: [Key: Value] = [:]
    /// 最後に触った順(先頭が最も古い)。`values` と同じキーを持つ。
    private(set) var order: [Key] = []

    /// 取り出して「最後に触った」扱いにする(しないなら `values` から)。
    mutating func use(_ key: Key) -> Value? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    mutating func store(_ value: Value, forKey key: Key) {
        values[key] = value
        touch(key)
    }

    @discardableResult
    mutating func remove(_ key: Key) -> Value? {
        guard let value = values.removeValue(forKey: key) else { return nil }
        order.removeAll { $0 == key }
        return value
    }

    mutating func removeAll() {
        values.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: Key) {
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        order.append(key)
    }
}
