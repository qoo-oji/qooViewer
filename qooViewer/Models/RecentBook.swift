import Foundation
import SwiftData

/// 最近開いた本の履歴の 1 行(2026-12-16、DB 段 11。以前は UserDefaults の `recentBookEntries` に JSON で持っていた)。
/// **機能はこの型を見ない**(値の型 `RecentBookRow` と窓口 `Records` だけ)。ブックマークは項目の記録(`ItemRecords` の札 `.history`)。
@Model
nonisolated final class RecentBook {
    /// 本のパス。
    var bookID: String
    /// 開いた時刻(一覧は新しい順)。
    var openedAt: Date
    /// フォルダの本か(アイコンの出し分け)。
    var isDirectory: Bool

    init(bookID: String) {
        self.bookID = bookID
        self.openedAt = Date()
        self.isDirectory = false
    }
}
