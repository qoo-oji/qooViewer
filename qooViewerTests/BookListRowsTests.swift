import Combine
import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 本ごとの 3 つの一覧(履歴・ライブラリ機能が OFF の間に表紙の指定が変わった本・メタデータ生成の母体の記録)を行の窓口の表へ
/// 移した段 11(2026-12-16、.claude/plans/db-stage11-book-lists-plan-2026-12-16.md)。移し替え・開き直し・付け替え・計画の表 2 の 3〜6。
/// 履歴の移し替えは `RecentFilesAndAccessTests.historyMovesIntoRowsOnce`。
@MainActor
struct BookListRowsTests {
    private final class LoadCounter {
        var count = 0
    }

    private func makeFolderBook(_ temporary: TemporaryDirectory, named name: String) throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1), .init("002.png", number: 2)])
        return directory
    }

    private func register(_ url: URL, in library: InMemoryLibrary, collection name: String = "Shelf") throws -> CollectionItemRow {
        let shelf = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(library.collections.createCollection(name: name, in: shelf, items: [pending]))
        return try #require(library.collections.items(in: collection).first)
    }

    private func relocator(_ library: InMemoryLibrary) -> BookRecordRelocator {
        BookRecordRelocator(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, collectionStore: library.collections, records: library.records
        )
    }

    private func bookIDs<R: RecordRow>(_ type: R.Type, in records: Records) -> Set<String> {
        Set(records.all(type).map(\.row.bookID))
    }

    // MARK: - 移し替え

    @Test("OFF の間に変わった本の一覧は、表が空のときだけ表へ移り、元の鍵は消える")
    func coverRedoListMovesIntoRowsOnce() throws {
        let library = try InMemoryLibrary(label: "s11-redo-migration")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s11-redo-migration")
        defer { withExtendedLifetime(suite) {} }
        suite.defaults.set(["/架空/1.cbz", "/架空/2.cbz", "/架空/1.cbz"], forKey: BookListMigration.coverRedoKey)

        BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)
        #expect(bookIDs(CoverRedoRow.self, in: library.records) == ["/架空/1.cbz", "/架空/2.cbz"])
        #expect(library.records.all(CoverRedoRow.self).count == 2)
        #expect(suite.storedDomain[BookListMigration.coverRedoKey] == nil)

        // 表に行があれば移さない(元の鍵は消す)。
        suite.defaults.set(["/架空/3.cbz"], forKey: BookListMigration.coverRedoKey)
        BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)
        #expect(bookIDs(CoverRedoRow.self, in: library.records) == ["/架空/1.cbz", "/架空/2.cbz"])
        #expect(suite.storedDomain[BookListMigration.coverRedoKey] == nil)
    }

    @Test("母体の記録(corpus.json)は表へ移り、ファイルは消える。表に行があっても、表に無い本の行だけを足す(先の行は変えない)")
    func corpusMigrationAddsOnlyMissingBooks() async throws {
        let library = try InMemoryLibrary(label: "s11-corpus-migration")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s11-corpus-migration")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("s11-corpus-migration")
        let folder = DocumentFolder(testRoot: temporary.file("corpus"))
        let json = #"{"version":1,"collectionBookIDs":["/架空/c.cbz","/架空/s/1.cbz"],"smartLibrary":{"/架空/s":["/架空/s/1.cbz"]}}"#
        try folder.write(Data(json.utf8), as: "corpus.json")
        let document = DocumentRef(folder: folder, name: "corpus.json")

        BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)

        await BookListMigration.migrateCorpus(records: library.records, document: document)
        let corpus = MetadataCorpusStore(records: library.records)
        #expect(corpus.collectionBookIDs == ["/架空/c.cbz", "/架空/s/1.cbz"])
        #expect(corpus.smartLibraryBookIDs == ["/架空/s/1.cbz"])
        #expect(corpus.scannedSmartLibraryRoots() == ["/架空/s"])
        #expect(!folder.exists("corpus.json"))

        // 表に行があっても(移し替えを待つ間に機能が書いた)、表に無い本の行は足す。先に行がある本(c.cbz)は変えない
        // (2026-12-18 のレビュー。以前は表が空でなければ移さずにファイルを消した)。
        let later = #"{"version":1,"collectionBookIDs":["/架空/別.cbz"],"smartLibrary":{"/架空/t":["/架空/c.cbz"]}}"#
        try folder.write(Data(later.utf8), as: "corpus.json")
        BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)
        await BookListMigration.migrateCorpus(records: library.records, document: document)
        let after = MetadataCorpusStore(records: library.records)
        #expect(after.collectionBookIDs == ["/架空/c.cbz", "/架空/s/1.cbz", "/架空/別.cbz"])
        #expect(after.smartLibraryBookIDs == ["/架空/s/1.cbz"])
        #expect(after.scannedSmartLibraryRoots() == ["/架空/s", "/架空/t"])
        #expect(!folder.exists("corpus.json"))
    }

    // MARK: - 開き直し

    @Test("3 つの表の行は、保存して開き直しても同じ値で残る")
    func bookListRowsSurviveReopen() throws {
        let store = try DisposableStore("s11-book-lists")
        let openedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let history = RecentBookRow(bookID: "/架空/本", openedAt: openedAt, isDirectory: true)
        let redo = CoverRedoRow(bookID: "/架空/変えた本.cbz")
        let corpus = CorpusBookRow(bookID: "/架空/対象", inCollection: true, inSmartLibrary: true, isScannedSmartLibraryRoot: true)
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(history, anchors: nil)
            records.insert(redo)
            records.insert(corpus)
            #expect(records.waitForWrites())
        }

        let records = Records(container: try store.openCurrent())
        #expect(records.all(RecentBookRow.self).map(\.row) == [history])
        #expect(records.all(CoverRedoRow.self).map(\.row) == [redo])
        #expect(records.all(CorpusBookRow.self).map(\.row) == [corpus])
        #expect(records.waitForWrites())
    }

    // MARK: - 付け替え

    @Test("アプリの中・外の移動で 3 つの表の行と履歴の手がかりが新しいパスへ移り、履歴の一覧と母体の知らせも付いていく。ゴミ箱へ送った本は母体から外れる")
    func bookListsFollowInAppMoves() async throws {
        let harness = try AppStoresHarness(label: "s11-follow")
        defer { harness.close() }
        let stores = harness.stores
        let records = stores.records
        let book = harness.temporary.file("book.cbz")
        let moved = harness.temporary.file("moved.cbz")
        let outside = harness.temporary.file("outside.cbz")
        let trashed = harness.temporary.file("trashed.cbz")
        for url in [book, trashed] { try Data().write(to: url) }
        await stores.recentFiles.recordInBackground(url: book).value
        records.insert(CoverRedoRow(bookID: book.path))
        stores.metadataCorpusStore.recordCollectionBooks([book.path, trashed.path])
        let changes = Counter()
        let subscription = stores.metadataCorpusStore.changes.sink { changes.count += 1 }
        defer { subscription.cancel() }

        // アプリの中の移動。
        // 履歴の確かめ直しの最中に動かさない。並んで走るテストのボリュームの着脱などの知らせはこのストアにも届いて確かめ直しを始め、
        // その最中に動いた本を「無い」と見て行を消すことがある(2026-12-26、CI の macOS 26 で落ちた)。
        #expect(await eventuallyHere { !stores.recentFiles.isRefreshing })
        try FileManager.default.moveItem(at: book, to: moved)
        await harness.report(FileSystemChange(relocations: [.init(from: book, to: moved)]))
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.recentFiles.entries.map(\.path) == [moved.path])
        #expect(bookIDs(RecentBookRow.self, in: records) == [moved.path])
        #expect(bookIDs(CoverRedoRow.self, in: records) == [moved.path])
        #expect(stores.metadataCorpusStore.collectionBookIDs == [moved.path, trashed.path])
        #expect(changes.count >= 1)
        let anchors = ItemRecords(records: records).anchorsNow(for: [moved.path])[moved.path]
        #expect(anchors?.bookmarkData != nil)

        // アプリの外で見つけた移動(同じ時点の写し)。
        #expect(await eventuallyHere { !stores.recentFiles.isRefreshing })
        try FileManager.default.moveItem(at: moved, to: outside)
        await stores.receiveFoundMoves([.init(from: moved, to: outside)]).done?.value
        #expect(bookIDs(RecentBookRow.self, in: records) == [outside.path])
        #expect(bookIDs(CoverRedoRow.self, in: records) == [outside.path])
        #expect(stores.metadataCorpusStore.collectionBookIDs == [outside.path, trashed.path])

        // ゴミ箱へ送った(移った先の無い)本は母体から外れる。
        var removal = FileSystemChange()
        removal.removed = [trashed]
        await harness.report(removal)
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.metadataCorpusStore.collectionBookIDs == [outside.path])

        // 開いたときに見つけた移動(`BookOpening.open` が通る `BookRecordRelocator.relocate`)では 3 つの表は動かない(付け替えは `apply` だけ)。
        let reopened = harness.temporary.file("reopened.cbz").path
        BookRecordRelocator.relocate(
            BookRelocationPlan(bookIDs: [outside.path: reopened], locators: [:]),
            bookmarkStore: nil, layoutStore: nil, metadataStore: nil, collectionStore: nil, records: records)
        #expect(bookIDs(RecentBookRow.self, in: records) == [outside.path])
        #expect(bookIDs(CoverRedoRow.self, in: records) == [outside.path])
        #expect(stores.metadataCorpusStore.collectionBookIDs == [outside.path])
    }

    @Test("置き換えで、置き換えられた本の 3 つの表の行はゴミ箱の中のパスへ移り、取り消しで戻る(計画の表 2 の 4)")
    func replacingMovesTheReplacedRowsIntoTheTrash() async throws {
        let library = try InMemoryLibrary(label: "s11-replace")
        defer { library.close() }
        let temporary = try TemporaryDirectory("s11-replace")
        let target = temporary.file("target.cbz").path
        let incoming = temporary.file("incoming.cbz").path
        let inTrash = temporary.file("Trash/target.cbz").path
        let records = library.records
        for path in [target, incoming] {
            records.insert(RecentBookRow(bookID: path, openedAt: Date(), isDirectory: false), anchors: nil)
            records.insert(CoverRedoRow(bookID: path))
            records.insert(CorpusBookRow(bookID: path, inCollection: true))
        }
        let url = { (path: String) in URL(fileURLWithPath: path) }
        var replace = FileSystemChange(relocations: [.init(from: url(incoming), to: url(target))])
        replace.replaced = [url(target)]
        replace.replacedIntoTrash = [.init(from: url(target), to: url(inTrash))]
        await relocator(library).apply(replace).value
        for kind in [RecentBookRow.self, CoverRedoRow.self, CorpusBookRow.self] as [any RecordRow.Type] {
            #expect(Self.paths(kind, in: records) == [target, inTrash], "\(kind)")
        }

        var undo = FileSystemChange(relocations: [.init(from: url(target), to: url(incoming))])
        undo.returnedFromTrash = [.init(from: url(inTrash), to: url(target))]
        await relocator(library).apply(undo).value
        for kind in [RecentBookRow.self, CoverRedoRow.self, CorpusBookRow.self] as [any RecordRow.Type] {
            #expect(Self.paths(kind, in: records) == [target, incoming], "\(kind)")
        }
    }

    /// `replacingMovesTheReplacedRowsIntoTheTrash` の続き(取り消しの確かめと分けた ―― 履歴のストアの確かめ直しが取り消しの行も消しうる)。
    @Test("置き換えの後、履歴の一覧には確かめ直しでゴミ箱の中の行が消え、移してきた本の行だけが残る(計画の表 2 の 4)")
    func replacingLeavesOnlyTheIncomingBookInTheHistoryList() async throws {
        let library = try InMemoryLibrary(label: "s11-replace-history")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s11-replace-history")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("s11-replace-history")
        let target = temporary.file("target.cbz")
        let incoming = temporary.file("incoming.cbz")
        let inTrash = temporary.file("Trash/target.cbz")
        for url in [target, incoming] {
            library.records.insert(RecentBookRow(bookID: url.path, openedAt: Date(), isDirectory: false), anchors: nil)
        }
        // 置き換えの後の姿: 移してきた本が target にあり、ゴミ箱の中のパスには何も無い。
        try Data().write(to: target)
        var replace = FileSystemChange(relocations: [.init(from: incoming, to: target)])
        replace.replaced = [target]
        replace.replacedIntoTrash = [.init(from: target, to: inTrash)]
        await relocator(library).apply(replace).value

        // ストアは付け替えの後に作る(作ったときの確かめ直しが、付け替えの前に incoming の行を「無い」で落とさないように)。
        let history = RecentFilesStore(defaults: suite.defaults, records: library.metadata.records)
        #expect(Set(library.records.all(RecentBookRow.self).map(\.row.bookID)) == [target.path, inTrash.path])
        #expect(await eventuallyHere { history.entries.map(\.path) == [target.path] })
    }

    private static func paths(_ kind: any RecordRow.Type, in records: Records) -> Set<String> {
        func read<R: RecordRow>(_ type: R.Type) -> Set<String> { Set(records.all(type).map(\.row.bookID)) }
        return read(kind)
    }

    @Test("移った先に母体の記録があると、移った先の記録を残し、元のパスの記録も残る(計画の表 2 の 6)")
    func corpusKeepsDestinationRowWhenMovedOntoIt() async throws {
        let library = try InMemoryLibrary(label: "s11-corpus-onto")
        defer { library.close() }
        let temporary = try TemporaryDirectory("s11-corpus-onto")
        let from = temporary.file("from.cbz")
        let onto = temporary.file("onto.cbz")
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.recordCollectionBooks([from.path])
        corpus.recordSmartLibraryScan(roots: [temporary.url.path], bookIDs: [onto.path], isTruncated: false)

        await relocator(library).apply(FileSystemChange(relocations: [.init(from: from, to: onto)])).value

        #expect(corpus.collectionBookIDs == [from.path])
        #expect(corpus.smartLibraryBookIDs == [onto.path])
    }

    @Test("対象フォルダの設定の付け替えが先に届いても、対象フォルダを移すと母体の本と印が付いていく")
    func corpusMovedRootKeepsItsBooks() async throws {
        let library = try InMemoryLibrary(label: "s11-corpus-root")
        defer { library.close() }
        let temporary = try TemporaryDirectory("s11-corpus-root")
        let root = temporary.file("root")
        let movedRoot = temporary.file("moved-root")
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.keepSmartLibraryRoots([root.path])
        corpus.recordSmartLibraryScan(roots: [root.path], bookIDs: [root.path + "/1.cbz"], isTruncated: false)

        // アプリと同じ順: 設定の付け替え(対象フォルダの一覧の知らせ)→ 本の付け替え(計画を作った後)。
        corpus.keepSmartLibraryRoots([movedRoot.path])
        #expect(corpus.smartLibraryBookIDs.isEmpty)
        await relocator(library).apply(FileSystemChange(relocations: [.init(from: root, to: movedRoot)])).value

        #expect(corpus.smartLibraryBookIDs == [movedRoot.path + "/1.cbz"])
        #expect(corpus.scannedSmartLibraryRoots() == [movedRoot.path])
    }

    @Test("外した対象フォルダの本は読みから消え、同じ起動で付け直すと前の記録が戻り、起動の片付けで行が消える(計画の表 2 の 5)")
    func corpusReaddedRootUsesPreviousScanUntilNextLaunch() throws {
        let library = try InMemoryLibrary(label: "s11-corpus-readd")
        defer { library.close() }
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.keepSmartLibraryRoots(["/架空/対象", "/架空/別"])
        corpus.recordSmartLibraryScan(roots: ["/架空/対象"], bookIDs: ["/架空/対象/1.cbz"], isTruncated: false)
        #expect(corpus.scannedSmartLibraryRoots() == ["/架空/対象"])

        corpus.keepSmartLibraryRoots(["/架空/別"])
        #expect(corpus.smartLibraryBookIDs.isEmpty)
        #expect(corpus.scannedSmartLibraryRoots().isEmpty)

        corpus.keepSmartLibraryRoots(["/架空/別", "/架空/対象"])
        #expect(corpus.smartLibraryBookIDs == ["/架空/対象/1.cbz"])
        #expect(corpus.scannedSmartLibraryRoots() == ["/架空/対象"])

        corpus.dropSmartLibraryBooks(outside: ["/架空/別"])
        #expect(library.records.all(CorpusBookRow.self).isEmpty)
    }

    // MARK: - OFF の間に変わった本

    @Test("作り直しの途中で本が移っても、その本の登録の抽出が終われば控えの行が消える")
    func coverRedoFinishesABookMovedDuringTheRedo() async throws {
        let library = try InMemoryLibrary(label: "s11-redo-moved")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s11-redo-moved")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("s11-redo-moved")
        let url = try makeFolderBook(temporary, named: "book")
        let item = try register(url, in: library)
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
        )
        defer { extractor.releaseResources() }
        extractor.refill()
        await extractor.waitUntilIdle()

        extractor.setLibraryFeatureEnabled(false)
        library.layouts.setShelfCoverPageKey(
            forBookID: item.bookID, anchors: .probe(url), pageKey: url.appendingPathComponent("002.png").path, displayName: "002.png"
        )
        #expect(bookIDs(CoverRedoRow.self, in: library.records).contains(url.path))

        // 作り直しの読み込みの直前に、アプリがその本の名前を変えた(付け替えの知らせ)。
        let moved = temporary.file("renamed")
        let relocator = relocator(library)
        let loads = LoadCounter()
        extractor.willLoadCoverImageForTesting = { [loads] in
            loads.count += 1
            guard loads.count == 1 else { return }
            await relocator.apply(FileSystemChange(relocations: [.init(from: url, to: moved)])).value
        }
        extractor.setLibraryFeatureEnabled(true)
        await extractor.waitUntilIdle()

        #expect(library.collections.current(item)?.bookID == moved.path)
        let remaining = bookIDs(CoverRedoRow.self, in: library.records)
        #expect(!remaining.contains(url.path))
        #expect(!remaining.contains(moved.path))
    }

    @Test("OFF の間に覚える本が上限を超えたら行を消して印を立て、ON へ戻すと全冊を作り直し、終わると印が下りる")
    func coverRedoOverTheLimitRedoesEveryBook() async throws {
        let library = try InMemoryLibrary(label: "s11-redo-limit")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s11-redo-limit")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("s11-redo-limit")
        let url = try makeFolderBook(temporary, named: "book")
        let item = try register(url, in: library)
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
        )
        defer { extractor.releaseResources() }
        extractor.refill()
        await extractor.waitUntilIdle()
        let attemptsBefore = extractor.extractionAttemptCount

        extractor.setLibraryFeatureEnabled(false)
        for index in 0...CollectionCoverExtractor.maxBooksChangedWhileDisabled {
            SavedDataChange(bookIDs: [temporary.file("fake-\(index).cbz").path]).post(.layoutDataDidChange, from: library.layouts)
        }
        #expect(!bookIDs(CoverRedoRow.self, in: library.records).contains { $0.hasPrefix(temporary.url.path) })
        #expect(suite.defaults.value(forKey: CollectionCoverExtractor.changedTooManyWhileDisabledKey) as Bool? == true)

        extractor.setLibraryFeatureEnabled(true)
        await extractor.waitUntilIdle()
        #expect(extractor.extractionAttemptCount == attemptsBefore + 1)
        #expect(library.collections.current(item)?.coverState == .ready)
        #expect(suite.defaults.value(forKey: CollectionCoverExtractor.changedTooManyWhileDisabledKey) as Bool? == nil)
    }
}

/// 閉包から書き換える数の箱。
@MainActor
private final class Counter {
    var count = 0
}
