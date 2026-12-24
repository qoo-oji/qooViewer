import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の窓口(`Records`)の、読めなかった回と保存できなかった回の決まり(2026-12-17、計画
/// .claude/plans/test-ports-and-sync-folder-plan-2026-12-17.md の表 1 の 1)。失敗は `RecordFaults` で起こす ―― 本物の失敗と同じ道を通る。
@MainActor
struct RecordsFaultTests {
    /// 失敗させるかを途中で切り替える(閉包は実行者のキューの上で読む)。
    private nonisolated final class FaultSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var isOn: Bool
        init(_ isOn: Bool) { self.isOn = isOn }
        var on: Bool {
            get { lock.withLock { isOn } }
            set { lock.withLock { isOn = newValue } }
        }
    }

    @Test("読めなかった回は空で答え、写しにせず、行を足さず、返した id の update は何もしない。読めるようになれば保存した行を読む(I17)")
    func fetchFailureIsNotCachedAndAddsNothing() throws {
        let store = try DisposableStore("records-fetch-fault")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 3))
            #expect(records.waitForWrites())
        }
        let failing = FaultSwitch(true)
        let faults = RecordFaults(failsFetch: { table in failing.on && table == String(describing: ReadingStateRow.self) })
        let records = Records(container: try store.openCurrent(), faults: faults)

        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").isEmpty)
        let id = records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 9))
        records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 11 }
        #expect(records.waitForWrites())

        failing.on = false
        let rows = records.all(ReadingStateRow.self).map(\.row)
        #expect(rows.count == 1)
        #expect(rows.first?.lastPageIndex == 3)
    }

    @Test("保存できなかった回は waitForWrites が偽で、写しは書いた値のまま。次の保存でまた試し、開き直しても残る")
    func saveFailureKeepsTheCopyAndRetries() throws {
        let store = try DisposableStore("records-save-fault")
        do {
            let failing = FaultSwitch(true)
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsSave: { failing.on }))
            records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 5))
            #expect(!records.waitForWrites())
            #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 5)

            failing.on = false
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 5)
    }

    // MARK: - 2026-12-17 のレビューの直し(計画 .claude/plans/review-fixes-2026-12-17.md)

    @Test("終了の前の知らせを受けて書いた行も、保存を待ってから終わる(インスペクタの書きかけのメタデータ)")
    func writesMadeOnTheTerminationNoticeAreSaved() throws {
        let store = try DisposableStore("records-finish-writes")
        do {
            let records = Records(container: try store.openCurrent())
            let center = NotificationCenter()
            let token = center.addObserver(forName: Records.willFinishWritesNotification, object: records, queue: nil) { _ in
                MainActor.assumeIsolated { _ = records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 7)) }
            }
            defer { center.removeObserver(token) }
            #expect(records.finishWritesBeforeTermination(center: center))
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 7)
    }

    @Test("本ごとの 3 つの一覧の移行は、表を読めなかった回と保存できなかった回は元を消さず、次の起動で移す")
    func bookListMigrationKeepsItsSourcesUntilSaved() async throws {
        let store = try DisposableStore("records-book-list-migration")
        let suite = PreferencesSuite(label: "records-book-list-migration")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("records-book-list-migration")
        let folder = DocumentFolder(testRoot: temporary.file("corpus"))
        let corpus = DocumentRef(folder: folder, name: "corpus.json")
        struct StoredHistory: Codable { let path: String; let isDirectory: Bool }
        suite.defaults.set(try JSONEncoder().encode([StoredHistory(path: "/架空/履歴.cbz", isDirectory: false)]),
                           forKey: BookListMigration.historyKey)
        suite.defaults.set(["/架空/変えた本.cbz"], forKey: BookListMigration.coverRedoKey)
        try folder.write(Data(#"{"version":1,"collectionBookIDs":["/架空/棚の本.cbz"],"smartLibrary":{}}"#.utf8), as: "corpus.json")
        func sourcesRemain() -> Bool {
            suite.storedDomain[BookListMigration.historyKey] != nil && suite.storedDomain[BookListMigration.coverRedoKey] != nil
                && folder.exists("corpus.json")
        }

        let tables: Set<String> = ["RecentBookRow", "CoverRedoRow", "CorpusBookRow"]
        do {
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsFetch: { tables.contains($0) }))
            BookListMigration.migrateIfNeeded(records: records, settings: suite.defaults)
            await BookListMigration.migrateCorpus(records: records, document: corpus)
            #expect(sourcesRemain(), "表を読めなかった回に元を消した")
        }
        do {
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsSave: { true }))
            BookListMigration.migrateIfNeeded(records: records, settings: suite.defaults)
            await BookListMigration.migrateCorpus(records: records, document: corpus)
            #expect(sourcesRemain(), "保存できなかった回に元を消した")
        }
        do {
            // 記録の表を読めない回は、履歴を移さない(ブックマークを記録へ移せない)。
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsFetch: { $0 == "ItemRecordRow" }))
            BookListMigration.migrateIfNeeded(records: records, settings: suite.defaults)
            #expect(suite.storedDomain[BookListMigration.historyKey] != nil, "記録の表を読めなかった回に履歴の元を消した")
            #expect(records.all(RecentBookRow.self).isEmpty)
        }
        do {
            let records = Records(container: try store.openCurrent())
            BookListMigration.migrateIfNeeded(records: records, settings: suite.defaults)
            await BookListMigration.migrateCorpus(records: records, document: corpus)
            #expect(suite.storedDomain[BookListMigration.historyKey] == nil)
            #expect(suite.storedDomain[BookListMigration.coverRedoKey] == nil)
            #expect(!folder.exists("corpus.json"))
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.all(RecentBookRow.self).map(\.row.bookID) == ["/架空/履歴.cbz"])
        #expect(records.all(CoverRedoRow.self).map(\.row.bookID) == ["/架空/変えた本.cbz"])
        #expect(records.all(CorpusBookRow.self).map(\.row.bookID) == ["/架空/棚の本.cbz"])
    }

    @Test("同定の記録の移行は、旧列を読めなかった回は何も移さず印も立てない。読めるようになれば移す")
    func itemRecordMigrationWaitsForUnreadableLegacyColumns() throws {
        let failing = FaultSwitch(true)
        let library = try InMemoryLibrary(
            label: "item-records-legacy-fault", faults: RecordFaults(failsFetch: { failing.on && $0 == "BookmarkRow" }))
        defer { library.close() }
        let bookmark = Data("架空のブックマーク".utf8)
        try library.storeContext { context in
            let layout = BookLayoutSettings(bookID: "/books/a")
            layout.bookmarkData = bookmark
            context.insert(layout)
            try context.save()
        }
        let records = ItemRecords(records: library.records)

        #expect(records.migrateIfNeeded(defaults: library.backupDefaults) == 0)
        #expect((library.backupDefaults.value(forKey: ItemRecords.migratedDefaultsKey) as Bool?) == nil)
        #expect(records.recordForTesting("/books/a") == nil)

        failing.on = false
        #expect(records.migrateIfNeeded(defaults: library.backupDefaults) == 1)
        #expect(records.recordForTesting("/books/a")?.bookmarkData == bookmark)
    }

    @Test("記録の片付け(keep)は、札の鍵を持つ表を読めなかった回は札を外さず記録を消さない")
    func keepLeavesRecordsWhileTheOwnerTableIsUnreadable() throws {
        let failing = FaultSwitch(true)
        let library = try InMemoryLibrary(
            label: "item-records-keep-fault", faults: RecordFaults(failsFetch: { failing.on && $0 == "BookmarkRow" }))
        defer { library.close() }
        let records = ItemRecords(records: library.records)
        records.register("/books/a", anchors: BookRowAnchors(bookmarkData: Data([0x01])), owner: .bookmark)

        records.keep(library.bookmarks.knownBookIDs, owner: .bookmark)
        #expect(records.recordForTesting("/books/a")?.owners.contains(",bookmark,") == true)

        // 読めるようになれば、ブックマークの無い本の札は外れ、ほかの札の無い記録は消える(以前と同じ)。
        failing.on = false
        records.keep(library.bookmarks.knownBookIDs, owner: .bookmark)
        #expect(records.recordForTesting("/books/a") == nil)
    }

    @Test("同じ id の行を 2 度足しても、保存される行は 1 つ(先の行を残す)")
    func duplicateIdentifiedRowIsNotSavedTwice() throws {
        let store = try DisposableStore("records-duplicate-id")
        let group = LibraryRow(name: "架空のグループ")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(group)
            var renamed = group
            renamed.name = "架空の別の名前"
            records.insert(renamed)
            #expect(records.all(LibraryRow.self).map(\.row.name) == ["架空のグループ"])
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        let saved = try records.withStoreContextForTesting { try $0.fetch(FetchDescriptor<BookLibrary>()).map(\.name) }
        #expect(saved == ["架空のグループ"])
    }

    @Test("親の表を読めなかった回は、子の行も足さない(親につながらない子を保存しない)")
    func childIsNotAddedWhileTheParentTableIsUnreadable() throws {
        let store = try DisposableStore("records-child-without-parent")
        let group = LibraryRow(name: "架空のグループ")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(group)
            #expect(records.waitForWrites())
        }
        do {
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsFetch: { $0 == "LibraryRow" }))
            records.insert(CollectionRow(name: "架空の棚", libraryID: group.id))
            #expect(records.all(CollectionRow.self).isEmpty)
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.all(CollectionRow.self).isEmpty)
    }

    @Test("親の表を読めなかった回は、子の親を付け替えない(写しと保存が食い違わない)")
    func childIsNotMovedWhileTheParentTableIsUnreadable() throws {
        let store = try DisposableStore("records-child-move-without-parent")
        let first = LibraryRow(name: "架空のグループ 1")
        let second = LibraryRow(name: "架空のグループ 2")
        let shelf = CollectionRow(name: "架空の棚", libraryID: first.id)
        do {
            let records = Records(container: try store.openCurrent())
            records.insert([first, second])
            records.insert(shelf)
            #expect(records.waitForWrites())
        }
        do {
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsFetch: { $0 == "LibraryRow" }))
            let id = try #require(records.all(CollectionRow.self).first?.id)
            records.update(CollectionRow.self, id: id) { $0.libraryID = second.id }
            #expect(records.row(CollectionRow.self, id: id)?.libraryID == first.id)
            records.update(CollectionRow.self, id: id) { $0.name = "架空の別の棚" }
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.all(CollectionRow.self).map(\.row.libraryID) == [first.id])
        #expect(records.all(CollectionRow.self).map(\.row.name) == ["架空の別の棚"])
        #expect(records.rows(CollectionRow.self, parent: first.id).count == 1)
    }
}
