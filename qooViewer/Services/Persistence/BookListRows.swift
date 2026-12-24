import Foundation
import SwiftData

/// 本ごとの 3 つの一覧の行の値の型(2026-12-16、DB 段 11。.claude/plans/db-stage11-book-lists-plan-2026-12-16.md)。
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

/// メタデータ生成の母体の記録の 1 行(`MetadataCorpusStore`)。印が 1 つも無くなった行は消す。
nonisolated struct CorpusBookRow: Equatable {
    var bookID: String
    var inCollection = false
    var inSmartLibrary = false
    /// 一度でも探したスマートライブラリの対象フォルダの印(本ではない。本の行と同じく付け替わる)。
    var isScannedSmartLibraryRoot = false

    var isEmpty: Bool { !inCollection && !inSmartLibrary && !isScannedSmartLibraryRoot }
}

nonisolated extension CorpusBookRow: RecordRow, UnownedRow {
    typealias Model = CorpusBook

    static var rowsPerBook: RowsPerBook<CorpusBookRow> { .one }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {}

    init(model: CorpusBook) {
        bookID = model.bookID
        inCollection = model.inCollection
        inSmartLibrary = model.inSmartLibrary
        isScannedSmartLibraryRoot = model.isScannedSmartLibraryRoot
    }

    func makeModel() -> CorpusBook {
        CorpusBook(bookID: bookID)
    }

    func write(to model: CorpusBook, changedFrom old: CorpusBookRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.inCollection != inCollection { model.inCollection = inCollection }
        if old?.inSmartLibrary != inSmartLibrary { model.inSmartLibrary = inSmartLibrary }
        if old?.isScannedSmartLibraryRoot != isScannedSmartLibraryRoot { model.isScannedSmartLibraryRoot = isScannedSmartLibraryRoot }
    }
}
