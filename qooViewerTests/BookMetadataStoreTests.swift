import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// メタデータのストアの付け替えの更新日(2026-12-15、段 R ―― 以前と同じ: 開いたときの付け替えは今にし、アプリの中の移動は進めない。
/// 計画 docs/plans/db-commonization-plan-2026-12-14.md「段 R の中身」)。
@MainActor
struct BookMetadataStoreTests {
    private static let olderDate = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("開いたときに移動を見つけて付け替えると、メタデータの行の更新日が今になる(以前と同じ)")
    func reconcilingAMovedBookUpdatesTheDate() throws {
        let library = try InMemoryLibrary(label: "metadata-reconcile-date")
        defer { library.close() }
        let temporary = try TemporaryDirectory("metadata-reconcile-date")
        let old = temporary.file("before.cbz")
        try Data("a".utf8).write(to: old)
        _ = library.metadata.upsert(bookID: old.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(old))
        // 行は値の型なので、更新日は窓口で古くする。
        let written = try #require(library.records.rows(BookMetadataRow.self, bookID: old.path).first)
        library.records.update(BookMetadataRow.self, id: written.id) { $0.updatedAt = Self.olderDate }

        let new = temporary.file("after.cbz")
        try FileManager.default.moveItem(at: old, to: new)
        let book = MangaBook(id: new.path, title: "after", sourceURL: new, pages: [])
        let before = Date()
        #expect(library.metadata.reconcileBookIDIfMoved(book: book) == old.path)
        let relocated = try #require(library.metadata.metadata(forBookID: new.path))
        #expect(relocated.updatedAt >= before)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookMetadata>()).first?.updatedAt } ?? .distantPast >= before)
    }

    @Test("アプリの中の移動の付け替えでは、メタデータの行の更新日は進まない(以前と同じ)")
    func inAppRelocationKeepsTheDate() throws {
        let library = try InMemoryLibrary(label: "metadata-relocation-date")
        defer { library.close() }
        let oldID = "/qooViewerTests/metadata-relocate/old.cbz"
        let newID = "/qooViewerTests/metadata-relocate/new.cbz"
        _ = library.metadata.upsert(bookID: oldID, author: "A", title: "T", series: "", seriesIndex: "", anchors: nil)
        let written = try #require(library.records.rows(BookMetadataRow.self, bookID: oldID).first)
        library.records.update(BookMetadataRow.self, id: written.id) { $0.updatedAt = Self.olderDate }

        let plan = BookRelocationPlan(bookIDs: [oldID: newID], locators: [:], directoryBookIDs: [])
        #expect(library.metadata.applyBookRelocation(plan) == 1)
        #expect(library.metadata.metadata(forBookID: newID)?.updatedAt == Self.olderDate)
    }
}
