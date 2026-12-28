/// 引き直せば済む控え(表・集合)の、上限つきの足し方。上限に達していたら丸ごと忘れてから覚える ―― 古い順に外す帳簿は持たない
/// (引き直すだけで害は無い。使った順に外すものは `RecencyOrdered`)。
nonisolated extension Dictionary {
    mutating func remember(_ value: Value, forKey key: Key, limit: Int) {
        if count >= limit, self[key] == nil { removeAll() }
        self[key] = value
    }
}

nonisolated extension Set {
    /// - Returns: 新しく覚えたか(もう覚えていたら false)。
    @discardableResult
    mutating func remember(_ member: Element, limit: Int) -> Bool {
        guard !contains(member) else { return false }
        if count >= limit { removeAll() }
        insert(member)
        return true
    }
}
