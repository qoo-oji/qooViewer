import Foundation
import SwiftData

/// 本ごとの 3 つの一覧の行の値の型(2026-12-16、DB 段 11。docs/plans/db-stage11-book-lists-plan-2026-12-16.md)。
/// どれも本ごとに 1 行で、付け替えは窓口の `rekeyBooks`(`BookRecordRelocator.apply` が表ごとに呼ぶ ―― 以前は 3 つのストアが自分で
/// パスを付け替えていた)。

/// 最近開いた本の履歴の 1 行(`RecentFilesStore`)。ブックマークは項目の記録の札 `.history`(`insert(_:anchors:)` が付ける)。
nonisolated struct RecentBookRow: Equatable {
    var bookID: String
    var openedAt: Date
    var isDirectory: Bool
}

nonisolated extension RecentBookRow: RecordRow, OwnedRow {
    typealias Model = RecentBook

    static var owner: ItemRecords.Owner { .history }
    static var rowsPerBook: RowsPerBook<RecentBookRow> { .one }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {}

    init(model: RecentBook) {
        bookID = model.bookID
        openedAt = model.openedAt
        isDirectory = model.isDirectory
    }

    func makeModel() -> RecentBook {
        RecentBook(bookID: bookID)
    }

    func write(to model: RecentBook, changedFrom old: RecentBookRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.openedAt != openedAt { model.openedAt = openedAt }
        if old?.isDirectory != isDirectory { model.isDirectory = isDirectory }
    }
}

/// ライブラリ機能が OFF の間にレイアウトが変わった本(`CollectionCoverExtractor`)。
nonisolated struct CoverRedoRow: Equatable {
    var bookID: String
}

nonisolated extension CoverRedoRow: RecordRow, UnownedRow {
    typealias Model = CoverRedoBook

    static var rowsPerBook: RowsPerBook<CoverRedoRow> { .one }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {}

    init(model: CoverRedoBook) {
        bookID = model.bookID
    }

    func makeModel() -> CoverRedoBook {
        CoverRedoBook(bookID: bookID)
    }

    func write(to model: CoverRedoBook, changedFrom old: CoverRedoRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
    }
}
