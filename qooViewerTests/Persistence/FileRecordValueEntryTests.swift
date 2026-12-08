import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 同定の記録の窓口が値を返すようにしたこと(2026-12-08、保存データの読み書きの共通化の段 5f ―― 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md
/// §6)で見え方が変わらないことを、入口から確かめる。
@MainActor
struct FileRecordValueEntryTests {
    @Test("段 5f: 窓口が返す記録は値の写し。書いた後は取り直すと新しい値で、取った値は変わらない。在るかの口は記録と同じ答え")
    func recordsAreSnapshots() throws {
        let library = try InMemoryLibrary(label: "file-record-value-snapshot")
        defer { library.close() }
        let store = library.fileRecords
        let path = "/架空/file-record-value/book.cbz"
        #expect(!store.hasRecord(forPath: path))
        store.register(FileRegistration.Facts(path: path, isDirectory: false, bookmark: Data([1]), node: nil))
        #expect(store.hasRecord(forPath: path))
        let registered = try #require(store.record(forPath: path))
        #expect(registered.bookmarkData == Data([1]))
        // 同じ場所をもう一度登録して番号とブックマークを書き足す。取った値は変わらず、取り直すと新しい値。
        let node = FileIdentityChecks.PersistentNode(inodeNumber: 9, volumeUUID: "V")
        store.register(FileRegistration.Facts(path: path, isDirectory: false, bookmark: Data([2]), node: node))
        #expect(registered.bookmarkData == Data([1]))
        #expect(registered.inodeNumber == nil)
        let after = try #require(store.record(forPath: path))
        #expect(after.bookmarkData == Data([2]))
        #expect(after.inodeNumber == 9)
        #expect(store.record(node: node) == after)
        // 許可の印も取り直すと見える。
        store.grantAccess(FileRegistration.Facts(path: path, isDirectory: false, bookmark: nil, node: nil))
        #expect(store.record(forPath: path)?.keepsAccessOpen == true)
        #expect(!after.keepsAccessOpen)
    }

    @Test("段 5f: コレクションの本の記録の口は値を返す ―― 記録が在ればそれを、無ければパスだけの記録を作って返す")
    func adoptingARecordReturnsAValue() async throws {
        let library = try InMemoryLibrary(label: "file-record-value-adopt")
        defer { library.close() }
        let temporary = try TemporaryDirectory("file-record-value-adopt")
        // 記録が在る本(コレクションへ足すときの登録が作る)。
        let book = temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let group = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(name: "棚", inLibraryID: group.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        let existing = try #require(library.fileRecords.record(forPath: book.path), "前提: 足したときに記録ができている")
        #expect(library.collections.adoptRecord(forItemID: item.id) == existing)

        // 記録の無い以前の行(窓口の書く口では作れないので保存先へ直に入れる ―― 段 5e の決定 4 の形)。作る枝を通る。
        let legacy = CollectionItem(bookID: "/架空/file-record-value/legacy.cbz", title: "legacy", collection: nil)
        library.context.insert(legacy)
        library.collections.reload()
        #expect(!library.fileRecords.hasRecord(forPath: legacy.bookID), "前提: 記録が無い")
        let created = try #require(library.collections.adoptRecord(forItemID: legacy.id))
        #expect(created.path == "/架空/file-record-value/legacy.cbz")
        #expect(created.bookmarkData == nil, "パスだけの記録(手がかりは作らない)")
        #expect(library.fileRecords.record(forPath: legacy.bookID) == created)
    }
}
