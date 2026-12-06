import Foundation
import Testing

@testable import qooViewer

/// 行へ手がかり(識別子・ブックマーク)を書くのをやめた後(計画 docs/plans/file-identity-plan-2026-12-06.md §5 の 3c の 2 = 段 8b)。
/// 行を作る経路のどれでも、行の手がかりは空のまま、同定の記録に番号とブックマークが入る。
@MainActor
struct RowHintTests {
    @Test("コレクションへ足す・メタデータを登録する・ブックマークを足すのどれでも、行は手がかりを持たず、同定の記録が持つ")
    func rowsCarryNoHintsAndTheRecordsDo() async throws {
        let library = try InMemoryLibrary(label: "row-hints")
        defer { library.close() }
        let temporary = try TemporaryDirectory("row-hints")
        let shelved = temporary.file("shelved.cbz"), described = temporary.file("described.cbz"), marked = temporary.file("marked.cbz")
        for url in [shelved, described, marked] { try Data("x".utf8).write(to: url) }

        let pending = try #require(await CollectionStore.makePendingItems(for: [shelved]).first)
        let target = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(name: "Shelf", in: target, items: [pending]))
        let item = try #require(collection.items.first)
        #expect(item.bookmarkData.isEmpty)
        #expect(item.fileNodeIdentifier == nil)

        let anchors = await FileIO.perform { BookRowAnchors.probe(described) }
        library.metadata.upsert(bookID: described.path, values: BookMetadataValues(title: "題"), anchors: anchors)
        let row = try #require(library.metadata.metadata(forBookID: described.path))
        #expect(row.bookmarkData == nil && row.fileNodeIdentifier == nil)

        let identifier = await FileIO.perform { FileNodeIdentifier.current(for: marked) }
        #expect(library.bookmarks.addBookmark(bookID: marked.path, pageIndex: 0, name: "b", fileNodeIdentifier: identifier))
        let bookmark = try #require(library.bookmarks.bookmarks(forBookID: marked.path).first)
        #expect(bookmark.bookmarkData == nil && bookmark.fileNodeIdentifier == nil)

        let records = library.fileRecords
        #expect(records.probe(forPath: shelved.path)?.bookmark != nil)
        #expect(records.node(forPath: shelved.path) != nil)
        #expect(records.probe(forPath: described.path)?.bookmark != nil)
        #expect(records.node(forPath: marked.path)?.inodeNumber == identifier?.inodeNumber)
    }
}
