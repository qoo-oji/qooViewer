import Foundation

nonisolated extension StringProtocol {
    /// 前後の空白と改行を落としたもの。
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 前後の空白と改行を落としたもの。空なら nil。
    var nonBlank: String? {
        let text = trimmed
        return text.isEmpty ? nil : text
    }

    /// 同じ名前か(前後の空白を除いた完全一致。空の名前は何とも同じにならない)。コレクションとグループの名前の重複の判定。
    func isSameName(as other: some StringProtocol) -> Bool {
        nonBlank.map { $0 == other.nonBlank } ?? false
    }
}
