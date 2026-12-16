import Foundation
import SwiftData

/// ライブラリ機能が OFF の間にレイアウトが変わった本(ON へ戻したら表紙を作り直す。2026-12-16、DB 段 11。以前は UserDefaults の
/// `qooViewer.collections.booksChangedWhileLibraryDisabled` に文字列の配列で持っていた)。**機能はこの型を見ない**(値の型 `CoverRedoRow`)。
@Model
nonisolated final class CoverRedoBook {
    var bookID: String

    init(bookID: String) {
        self.bookID = bookID
    }
}
