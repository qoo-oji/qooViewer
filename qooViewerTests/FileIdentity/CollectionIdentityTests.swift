import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// コレクションの本を同定の共通の部品へ移した後(計画 docs/plans/file-identity-plan-2026-12-06.md §4 = 段 2)。
/// 登録の確かめ(仕様 §2)・確かめの判定(§3)・見つけた移動が共通の知らせを通ること(§5)。
@MainActor
struct CollectionIdentityTests {
    private func write(_ url: URL) throws {
        try Data("x".utf8).write(to: url)
    }

    // MARK: - 登録

    @Test("リンク越しに足した本は実体のパスで登録され、確かめ直しても綴りが行き来しない(inventory §5 の S1)")
    func registeringThroughALinkUsesTheRealPath() async throws {
        let library = try InMemoryLibrary(label: "identity-collection-link")
        defer { library.close() }
        let temporary = try TemporaryDirectory("identity-collection-link")
        let real = try temporary.directory("real")
        let book = real.appendingPathComponent("book.cbz")
        try write(book)
        let link = temporary.file("via")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let pending = try #require(CollectionStore.makePendingItem(for: link.appendingPathComponent("book.cbz")))
        let target = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(name: "Series", inLibraryID: target.id, items: [pending]))
        #expect(library.collections.items(inCollectionID: collection.id).map(\.bookID) == [book.path])
        #expect(library.fileRecords.record(forPath: book.path) != nil)

        var reported: [FileSystemChange] = []
        library.fileRecords.onFoundRelocations = { reported.append($0) }
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()

        #expect(reported.isEmpty)
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        #expect(library.collections.cachedLocation(forItemID: item.id)?.url?.path == book.path)
    }

    @Test("リンク・エイリアスそのもの、ゴミ箱の中の本は登録を断り、数を返す")
    func linksAliasesAndTrashAreRefused() async throws {
        let temporary = try TemporaryDirectory("identity-collection-refuse")
        let book = temporary.file("book.cbz")
        try write(book)
        let link = temporary.file("link.cbz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book)
        let alias = temporary.file("book alias")
        try URL.writeBookmarkData(
            try book.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil), to: alias)
        let trashed = try temporary.directory(".Trashes/501").appendingPathComponent("old.cbz")
        try write(trashed)

        let result = await CollectionStore.makePendingItemsReportingRefusals(for: [book, link, alias, trashed])

        #expect(result.items.map(\.url.path) == [book.path])
        #expect(result.refused == [.symbolicLink, .alias, .inTrash])
        let locale = Locale(identifier: "en")
        #expect(CollectionStore.refusedRegistrationMessage(result.refused, locale: locale)
            == "2 links or aliases were not added. Add the original items instead. 1 items in the Trash were not added.")
        #expect(CollectionStore.refusedRegistrationMessage([], locale: locale) == nil)
    }

    // MARK: - 確かめ

    @Test("記録の無い行は確かめのときに行の値から記録を写す(写し取りより後に足された行)")
    func rowsWithoutRecordsAreAdopted() async throws {
        let library = try InMemoryLibrary(label: "identity-collection-adopt")
        defer { library.close() }
        let temporary = try TemporaryDirectory("identity-collection-adopt")
        let book = temporary.file("book.cbz")
        try write(book)
        let bookmark = try book.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        // 確かめた材料を持たない材料(保存データの読み込み・登録済みの行の引き継ぎと同じ形)。
        let pending = CollectionStore.PendingItem(url: book, bookmarkData: bookmark, title: "book", identifier: nil)
        let target = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(name: "Series", inLibraryID: target.id, items: [pending]))
        let record = try #require(library.fileRecords.record(forPath: book.path))
        #expect(record.bookmarkData == bookmark)
        #expect(!record.isDirectory)

        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()
        #expect(library.collections.cachedFileExists(forItemID: try #require(library.collections.items(inCollectionID: collection.id).first).id))
    }

    // MARK: - 見つけた移動の付け替え(配線)

    @Test("アプリの外で名前を変えた本は、判定が見つけて共通の知らせで流し、行と記録の両方が付け替わる")
    func renamedBooksFollowThroughTheSharedChannel() async throws {
        let harness = try AppStoresHarness(label: "identity-collection-wiring")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let book = shelf.appendingPathComponent("before.cbz")
        try write(book)
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let target = try #require(stores.collectionStore.libraries.first)
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: target.id, items: [pending]))
        await stores.collectionStore.settleExistenceRefresh()

        let renamed = shelf.appendingPathComponent("after.cbz")
        try FileManager.default.moveItem(at: book, to: renamed)
        stores.collectionStore.scheduleExistenceRefresh()
        await stores.collectionStore.settleExistenceRefresh()

        // 判定 → 知らせの箱(まとめる間隔の後)→ AppStores.handleFileSystemChange → BookRecordRelocator。
        let followed = await eventuallyHere { stores.collectionStore.items(inCollectionID: collection.id).map(\.bookID) == [renamed.path] }
        #expect(followed)
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.fileRecords.record(forPath: renamed.path) != nil)
        #expect(stores.fileRecords.record(forPath: book.path) == nil)
        // 付け替えの後に頼まれた確かめも済ませてから畳む。
        await stores.collectionStore.settleExistenceRefresh()
    }
}
