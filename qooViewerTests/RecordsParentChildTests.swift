import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の窓口の、段 5 で足した口と約束(2026-12-15 ―― docs/plans/db-commonization-plan-2026-12-14.md「段 5 の中身」の確かめる項目 1):
/// 親子(`ChildRow`・`rows(_:parent:)`)、まとめての `insert`、自前の id(`IdentifiedRow`)、写しの手放し(`release`)、コレクションの 3 つの行の型。
///
/// どれもディスク上の使い捨てのストアで、窓口とコンテナを `do { }` の中で実行者の保存を待って使い切ってから開き直して確かめる(写しではなくストアに残ったか)。
@MainActor
struct RecordsParentChildTests {
    private func reopen(_ store: DisposableStore) throws -> (ModelContainer, Records) {
        let container = try store.openCurrent()
        return (container, Records(container: container))
    }

    /// グループ 1・コレクション 1・本 `count` 冊を作る。
    private func makeTree(_ records: Records, count: Int) -> (library: LibraryRow, collection: CollectionRow, items: [CollectionItemRow]) {
        let library = LibraryRow(name: "Group")
        records.insert(library)
        let collection = CollectionRow(name: "Shelf", libraryID: library.id)
        records.insert(collection)
        let items = (0..<count).map { CollectionItemRow(bookID: "/books/\($0)", title: "Book \($0)", collectionID: collection.id, sortOrder: $0) }
        records.insert(items, anchors: [:])
        return (library, collection, items)
    }

    @Test("同じ親の子をまとめて足すと、モデルの子の並びと写しが一致し、開き直しても親につながっている")
    func bulkInsertLinksChildrenToTheirParent() throws {
        let store = try DisposableStore("records-children-insert")
        let ids: [UUID]
        let collectionID: UUID
        do {
            let (_, records) = try reopen(store)
            let tree = makeTree(records, count: 5)
            ids = tree.items.map(\.id)
            collectionID = tree.collection.id
            #expect(Set(records.rows(CollectionItemRow.self, parent: collectionID).map(\.row.id)) == Set(ids))
            let modelItems = try #require(try records.withStoreContextForTesting { try $0.fetch(FetchDescriptor<BookCollection>()).first.map { $0.items.map(\.id) } })
            #expect(Set(modelItems) == Set(ids))
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let children = records.rows(CollectionItemRow.self, parent: collectionID)
        #expect(Set(children.map(\.row.id)) == Set(ids))
        #expect(children.allSatisfy { $0.row.collectionID == collectionID })
        #expect(records.rows(CollectionRow.self, parent: try #require(records.all(LibraryRow.self).first?.row.id)).count == 1)
    }

    @Test("親を消すと、子と孫が写しとストアから消える")
    func deletingAParentRemovesChildrenAndGrandchildren() throws {
        let store = try DisposableStore("records-children-cascade")
        do {
            let (_, records) = try reopen(store)
            let tree = makeTree(records, count: 3)
            let other = LibraryRow(name: "Other")
            records.insert(other)
            records.delete([RecordID(value: tree.library.id)])
            #expect(records.all(CollectionRow.self).isEmpty)
            #expect(records.all(CollectionItemRow.self).isEmpty)
            #expect(records.all(LibraryRow.self).map(\.row.id) == [other.id])
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(records.all(LibraryRow.self).count == 1)
        #expect(records.all(CollectionRow.self).isEmpty)
        #expect(records.all(CollectionItemRow.self).isEmpty)
    }

    @Test("子を何冊か消すと、親の子の並びから外れ、残りはつながったまま")
    func deletingSomeChildrenUnlinksThem() throws {
        let store = try DisposableStore("records-children-delete")
        let collectionID: UUID
        let kept: [UUID]
        do {
            let (_, records) = try reopen(store)
            let tree = makeTree(records, count: 4)
            collectionID = tree.collection.id
            records.delete(tree.items.prefix(2).map { RecordID(value: $0.id) })
            kept = tree.items.suffix(2).map(\.id)
            #expect(Set(records.rows(CollectionItemRow.self, parent: collectionID).map(\.row.id)) == Set(kept))
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(Set(records.rows(CollectionItemRow.self, parent: collectionID).map(\.row.id)) == Set(kept))
        let modelItems = try #require(try records.withStoreContextForTesting { try $0.fetch(FetchDescriptor<BookCollection>()).first.map { $0.items.map(\.id) } })
        #expect(Set(modelItems) == Set(kept))
    }

    @Test("子の親の id を変えると、新しい親につながる(開き直しても)")
    func changingTheParentRelinks() throws {
        let store = try DisposableStore("records-children-move")
        let moving: UUID
        let target: UUID
        do {
            let (_, records) = try reopen(store)
            let tree = makeTree(records, count: 1)
            let second = LibraryRow(name: "Second")
            records.insert(second)
            moving = tree.collection.id
            target = second.id
            records.update(CollectionRow.self, id: RecordID(value: moving)) { $0.libraryID = target }
            #expect(records.rows(CollectionRow.self, parent: target).map(\.row.id) == [moving])
            #expect(records.rows(CollectionRow.self, parent: tree.library.id).isEmpty)
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(records.rows(CollectionRow.self, parent: target).map(\.row.id) == [moving])
        #expect(records.row(CollectionRow.self, id: RecordID(value: moving))?.libraryID == target)
        // 孫(本)は移したコレクションにつながったまま。
        #expect(records.rows(CollectionItemRow.self, parent: moving).count == 1)
    }

    @Test("自前の id の行は、窓口の id がその値で、開き直しても同じ id で引ける")
    func identifiedRowsKeepTheirIDsAcrossReopening() throws {
        let store = try DisposableStore("records-identified")
        let library = LibraryRow(name: "Group")
        do {
            let (_, records) = try reopen(store)
            #expect(records.insert(library) == RecordID(value: library.id))
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(records.row(LibraryRow.self, id: RecordID(value: library.id))?.name == "Group")
    }

    @Test("手放した表は、次に読むと保存した行をそのまま返し、手放した後に足した行も保存される")
    func releasedTablesAreReadAgain() throws {
        let store = try DisposableStore("records-release")
        let added: CollectionItemRow
        do {
            let (_, records) = try reopen(store)
            let tree = makeTree(records, count: 2)
            records.release(CollectionItemRow.self)
            #expect(Set(records.all(CollectionItemRow.self).map(\.row.id)) == Set(tree.items.map(\.id)))
            records.release(CollectionItemRow.self)
            added = CollectionItemRow(bookID: "/books/new", title: "New", collectionID: tree.collection.id)
            records.insert(added, anchors: nil)
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(records.all(CollectionItemRow.self).count == 3)
        #expect(records.row(CollectionItemRow.self, id: RecordID(value: added.id))?.bookID == "/books/new")
    }

    @Test("3 つの行の型は、行 → モデル → 行で全部の欄が同じになる(開き直しても)")
    func collectionRowsRoundTripEveryField() throws {
        let store = try DisposableStore("records-collection-rows")
        var library = LibraryRow(name: "Group", sortOrder: 3, usesDefaultName: true)
        library.coverAspectRatio = .landscape
        library.coverCropAnchor = .end
        library.coverFit = .pad
        library.pinnedFirstCollectionID = UUID()
        library.pinnedLastCollectionID = UUID()
        library.coverBackgroundColorRaw = "#123456"
        var collection = CollectionRow(name: "Shelf", libraryID: library.id)
        collection.autoFolderPath = "/folders/auto"
        collection.autoFolderSyncs = true
        collection.legacyAutoFolderVolume = "VOLUME-UUID"
        var item = CollectionItemRow(bookID: "/books/a.cbz", title: "a", collectionID: collection.id, sortOrder: 7)
        item.coverState = .ready
        item.coverAspect = 0.7
        do {
            let (_, records) = try reopen(store)
            records.insert(library)
            records.insert(collection)
            records.insert(item, anchors: nil)
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        #expect(records.row(LibraryRow.self, id: RecordID(value: library.id)) == library)
        #expect(records.row(CollectionRow.self, id: RecordID(value: collection.id)) == collection)
        #expect(records.row(CollectionItemRow.self, id: RecordID(value: item.id)) == item)
        #expect(records.rows(CollectionItemRow.self, bookID: "/books/a.cbz").map(\.row.id) == [item.id])
    }

    @Test("行の型の計算した欄(モデルから移した名前と同期の答え)")
    func computedFieldsOfTheRows() {
        let named = LibraryRow(name: " Mine ")
        let standard = LibraryRow(name: "x", usesDefaultName: true)
        let english = AppLanguage.allCases.first { $0.locale.identifier.hasPrefix("en") }?.locale ?? Locale(identifier: "en")
        #expect(named.displayName(language: english) == " Mine ")
        #expect(standard.displayName(language: english) == "Collection Group")
        #expect(named.occupiedNames == ["Mine"])
        #expect(standard.occupiedNames == LibraryRow.allDefaultNames)
        #expect(standard.importMergeNames == LibraryRow.allDefaultNames.union(["Library", "ライブラリ", "x"]))
        var collection = CollectionRow(name: "c", libraryID: nil)
        #expect(!collection.isSynced)
        collection.autoFolderPath = "/folders/auto"
        collection.autoFolderSyncs = true
        #expect(collection.isSynced)
        #expect(collection.autoFolderURL?.path == "/folders/auto")
    }
}
