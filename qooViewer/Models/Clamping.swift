import Foundation

nonisolated extension ClosedRange {
    /// 範囲に収めた値(数でない値 ―― NaN ―― は下限になる)。
    func clamping(_ value: Bound) -> Bound {
        Swift.min(upperBound, Swift.max(lowerBound, value))
    }
}

nonisolated extension Array {
    /// 範囲の外なら nil。
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

nonisolated extension FixedWidthInteger {
    /// あふれない足し算(あふれるなら端の値)。書庫・ファイルの中の値やファイルシステムの答えなど、信用できない大きさを足す所で使う
    /// (`+` は trap する)。
    func addingClamped(_ other: Self) -> Self {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other < 0 ? .min : .max) : sum
    }
}
