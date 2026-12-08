import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行を作る経路のどれでも、本の手がかり(識別子・ブックマーク)は同定の記録に入る(計画 docs/plans/file-identity-plan-2026-12-06.md
/// §5 の 3c の 2 = 段 8b)。世代 9 から行には手がかりの列そのものが無い(以前の版の値は StoreHintMigration が写す ――
/// StoreHintMigrationTests)。
@MainActor
struct RowHintTests {
    @Test("コレクションへ足す・メタデータを登録する・ブックマークを足すのどれでも、同定の記録が番号とブックマークを持つ")
    func theRecordsCarryTheHints() async throws {
        let library = try InMemoryLibrary(label: "row-hints")
        defer { library.close() }
        let temporary = try TemporaryDirectory("row-hints")
        let shelved = temporary.file("shelved.cbz"), described = temporary.file("described.cbz"), marked = temporary.file("marked.cbz")
        for url in [shelved, described, marked] { try Data("x".utf8).write(to: url) }

        let pending = try #require(await CollectionStore.makePendingItems(for: [shelved]).first)
        let target = try #require(library.collections.libraries.first)
        let created = try #require(library.collections.createCollection(name: "Shelf", inLibraryID: target.id, items: [pending]))
        #expect(library.collections.itemCount(inCollectionID: created.id) == 1)

        let anchors = await FileIO.perform { BookRowAnchors.probe(described) }
        library.metadata.upsert(bookID: described.path, values: BookMetadataValues(title: "題"), anchors: anchors)
        #expect(library.metadata.metadata(forBookID: described.path) != nil)

        let identifier = await FileIO.perform { FileNodeIdentifier.current(for: marked) }
        #expect(library.bookmarks.addBookmark(bookID: marked.path, pageIndex: 0, name: "b", fileNodeIdentifier: identifier))
        #expect(library.bookmarks.bookmarks(forBookID: marked.path).count == 1)

        let records = library.fileRecords
        #expect(records.probe(forPath: shelved.path)?.bookmark != nil)
        #expect(records.node(forPath: shelved.path) != nil)
        #expect(records.probe(forPath: described.path)?.bookmark != nil)
        #expect(records.node(forPath: marked.path)?.inodeNumber == identifier?.inodeNumber)
    }

    @Test("記録の無いコレクションの行に記録を作るときは、パスだけの記録(手がかりは作らない)")
    func adoptingARecordMakesAPathOnlyRecord() throws {
        let library = try InMemoryLibrary(label: "row-hints-adopt")
        defer { library.close() }
        let item = CollectionItem(bookID: "/legacy/shelved.cbz", title: "shelved", collection: nil)
        library.context.insert(item)

        #expect(library.collections.bookmarkData(for: item) == nil)
        #expect(library.collections.locatorMaterial(for: item).bookmarks.isEmpty)
        library.collections.adoptRecord(for: item)
        #expect(library.fileRecords.record(forPath: "/legacy/shelved.cbz") != nil)
        #expect(library.fileRecords.probe(forPath: "/legacy/shelved.cbz")?.bookmark == nil)
        #expect(library.fileRecords.node(forPath: "/legacy/shelved.cbz") == nil)
    }
}
