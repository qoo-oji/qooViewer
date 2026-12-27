import Foundation

nonisolated extension Sequence {
    /// 人に見せる名前の順に並べる(Finder と同じ照合。FolderBrowserSort.compare のコメント)。
    /// - Parameter isFirst: 名前に関わらず先頭に置くもの。
    func sortedByName(_ name: (Element) -> String, first isFirst: (Element) -> Bool = { _ in false }) -> [Element] {
        sorted {
            let (lhs, rhs) = (isFirst($0), isFirst($1))
            return lhs != rhs ? lhs : name($0).localizedStandardCompare(name($1)) == .orderedAscending
        }
    }
}

nonisolated extension Optional {
    /// 2 つの値を比べる。`missing` は、左だけに値が無いときの答え(既定は「小さい」)。
    static func compare(
        _ lhs: Wrapped?, _ rhs: Wrapped?, missing: ComparisonResult = .orderedAscending, by compare: (Wrapped, Wrapped) -> ComparisonResult
    ) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (lhs?, rhs?): compare(lhs, rhs)
        case (nil, nil): .orderedSame
        case (nil, _): missing
        case (_, nil): missing == .orderedAscending ? .orderedDescending : .orderedAscending
        }
    }
}

nonisolated extension Optional where Wrapped: Comparable {
    static func compare(_ lhs: Wrapped?, _ rhs: Wrapped?, missing: ComparisonResult = .orderedAscending) -> ComparisonResult {
        compare(lhs, rhs, missing: missing) { $0 < $1 ? .orderedAscending : $1 < $0 ? .orderedDescending : .orderedSame }
    }

    /// 2 つの値の前後(同じなら nil ―― 次の決め手で比べる)。値の無い側は、昇順・降順のどちらでも後ろ。
    static func precedes(_ lhs: Wrapped?, _ rhs: Wrapped?, ascending: Bool) -> Bool? {
        let first: ComparisonResult = ascending ? .orderedAscending : .orderedDescending
        let order = compare(lhs, rhs, missing: ascending ? .orderedDescending : .orderedAscending)
        return order == .orderedSame ? nil : order == first
    }
}

nonisolated extension Date {
    /// `now` までの `days` 日以内か。
    func isWithin(days: Int, of now: Date) -> Bool {
        self >= now.addingTimeInterval(-Double(Swift.max(0, days)) * 86_400)
    }
}
