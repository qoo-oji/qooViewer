import Foundation

/// 頭文字で選ぶ(type-select)の入力の控えと規則。ホームのグリッド・ファイルブラウザ・スマートライブラリが同じ規則をそれぞれ写していた
/// ものをまとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B9)。
///
/// - 前の入力から `resetInterval` 過ぎたら打ち直し(溜めた文字を捨てる)。
/// - 1 文字(同じ文字の連打を含む)は今の位置の次から一巡、2 文字以上は先頭から。
/// - 大小文字・濁点の有無・全角半角は区別しない。
struct TypeSelect {
    /// 打ち直しまでの間隔(秒)。
    static let resetInterval: TimeInterval = 1

    private var buffer = ""
    private var lastInput: Date?

    /// 打った文字に合う項目の位置。見つからなければ nil。名前は合うものが見つかるまでしか引かない(10 万件のフォルダでも先頭で
    /// 当たれば 1 件で済む)。
    mutating func match(_ characters: String, count: Int, current: Int?, now: Date = Date(), name: (Int) -> String) -> Int? {
        guard !characters.isEmpty else { return nil }
        if let lastInput, now.timeIntervalSince(lastInput) < Self.resetInterval {
            buffer += characters
        } else {
            buffer = characters
        }
        lastInput = now
        guard count > 0 else { return nil }
        let isSingleCharacter = Set(buffer.lowercased()).count == 1
        let needle = isSingleCharacter ? String(buffer.prefix(1)) : buffer
        let start = isSingleCharacter ? ((current ?? -1) + 1) : 0
        let options: String.CompareOptions = [.anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        for offset in 0..<count {
            let index = (start + offset) % count
            if name(index).range(of: needle, options: options) != nil { return index }
        }
        return nil
    }

    mutating func match(_ characters: String, names: [String], current: Int?, now: Date = Date()) -> Int? {
        match(characters, count: names.count, current: current, now: now) { names[$0] }
    }
}
