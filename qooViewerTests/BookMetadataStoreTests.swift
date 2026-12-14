import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// メタデータのストアの重なった行の選び方(I10)と、開いたときの付け替えの更新日(I11)。
///
/// 重なった行は今のアプリでは作られない(`@Attribute(.unique)` を外す前後の名残。選ぶのは段 4 から行の窓口 `Records`)。
/// ここではコンテキストへ直に入れて保存し、新しく作った窓口とストアで読む(そういう保存データで起動したのと同じ)。入れる順を逆にした
/// 2 通りで、フェッチの順に頼らず更新日で選んでいることを確かめる(2026-12-14、計画 docs/plans/db-commonization-plan-2026-12-14.md の段 4前)。
@MainActor
struct BookMetadataStoreTests {
    private static let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
    private static let newerDate = Date(timeIntervalSince1970: 1_700_100_000)

    private func rows(_ library: InMemoryLibrary, bookID: String) throws -> [BookMetadata] {
        try library.context.fetch(FetchDescriptor<BookMetadata>()).filter { $0.bookID == bookID }
    }

    @Test("同じ本の行が重なっていたら更新日の新しい行を読み、書き込みもその行へ入る。重なった行は消えない", arguments: [false, true])
    func overlappingRowsUseTheNewerRow(newerFirst: Bool) throws {
        let library = try InMemoryLibrary(label: "metadata-overlap")
        defer { library.close() }
        let bookID = "/qooViewerTests/metadata-overlap/book.cbz"
        let older = BookMetadata(bookID: bookID, title: "古い題")
        older.updatedAt = Self.olderDate
        let newer = BookMetadata(bookID: bookID, title: "新しい題")
        newer.updatedAt = Self.newerDate
        for row in newerFirst ? [newer, older] : [older, newer] { library.context.insert(row) }
        try library.context.save()
        let store = BookMetadataStore(modelContext: library.context, rows: Records(modelContext: library.context))

        #expect(store.metadata(forBookID: bookID)?.title == "新しい題")
        #expect(store.allRecords()[bookID]?.values.title == "新しい題")
        #expect(store.allMetadata().map(\.title) == ["新しい題"])

        store.upsert(bookID: bookID, values: BookMetadataValues(title: "書いた題"))
        #expect(newer.title == "書いた題")
        #expect(older.title == "古い題")
        #expect(store.metadata(forBookID: bookID)?.title == "書いた題")
        #expect(try rows(library, bookID: bookID).count == 2)
    }

    @Test("開いたときに移動を見つけて付け替えても、メタデータの行の更新日は進まない")
    func reconcilingAMovedBookKeepsTheUpdateDate() throws {
        let library = try InMemoryLibrary(label: "metadata-reconcile-date")
        defer { library.close() }
        let temporary = try TemporaryDirectory("metadata-reconcile-date")
        let old = temporary.file("before.cbz")
        try Data("a".utf8).write(to: old)
        _ = library.metadata.upsert(bookID: old.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(old))
        // 行は値の型なので、更新日は窓口で古くする(段 4。以前はモデルを直に書き換えていた)。
        let written = try #require(library.records.rows(BookMetadataRow.self, bookID: old.path).first)
        library.records.update(BookMetadataRow.self, id: written.id) { $0.updatedAt = Self.olderDate }

        let new = temporary.file("after.cbz")
        try FileManager.default.moveItem(at: old, to: new)
        let book = MangaBook(id: new.path, title: "after", sourceURL: new, pages: [])
        #expect(library.metadata.reconcileBookIDIfMoved(book: book) == old.path)
        let relocated = try #require(library.metadata.metadata(forBookID: new.path))
        #expect(relocated.updatedAt == Self.olderDate)
    }
}
