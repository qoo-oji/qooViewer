import Foundation

nonisolated extension StringProtocol {
    /// 前後の空白と改行を落としたもの。
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 前後の空白と改行を落としたもの。空なら nil。
    var nonBlank: String? {
        let text = trimmed
        return text.isEmpty ? nil : text
    }

    /// 欄に打たれたパス。前の空白と、後ろの改行だけを落とす ―― 末尾の空白はフォルダの名前の一部でありうる(macOS は許す)。落とすと、
    /// 在るフォルダが「見つかりません」になる(2026-12-30、利用者の報告)。
    var typedPath: String {
        String(drop(while: \.isWhitespace)).replacing(/\n+$/, with: "")
    }

    /// 同じ名前か(前後の空白を除いた完全一致。空の名前は何とも同じにならない)。コレクションとグループの名前の重複の判定。
    func isSameName(as other: some StringProtocol) -> Bool {
        nonBlank.map { $0 == other.nonBlank } ?? false
    }
}
