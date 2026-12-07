import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 本ごとの保存データ(仕様の表 B-1 の S1〜S10)の、今のテストに無かったマスを固める(段 0、2026-12-07 ――
/// docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。マスの名前(B:E6:S3〜S7 など)は台帳 docs/plans/db-access-ledger.tsv のもの。
@MainActor
struct PersistenceBookDataPinTests {
    private func makeBookFolder(at url: URL) throws {
        try FixtureFolder.make(at: url, pages: [.init("001.jpg", number: 1)])
    }

    private func makeRelocator(_ library: InMemoryLibrary) -> BookRecordRelocator {
        BookRecordRelocator(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, collectionStore: library.collections, readingStates: library.readingStates
        )
    }

    private func book(_ url: URL) -> MangaBook {
        MangaBook(id: url.path, title: url.lastPathComponent, sourceURL: url, pages: [])
    }

    /// 1 冊にレイアウト(狭義・ページ単位・向き)・メタデータ・コレクションの本・同定の記録を付ける。
    private func seedLayoutMetadataCollectionAndRecord(_ url: URL, in library: InMemoryLibrary) throws -> BookCollection {
        library.layouts.setReadingDirectionOverride(for: book(url), .rightToLeft)
        library.layouts.setPageLayoutState(for: book(url), pageKey: "001.jpg", state: .single)
        library.layouts.setPageRotation(for: book(url), pageKey: "001.jpg", rotation: 90)
        _ = library.metadata.upsert(bookID: url.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(url))
        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(library.collections.createCollection(name: "Series", in: group, items: [pending]))
        library.fileRecords.register(FileRegistration.Facts(path: url.path, isDirectory: true, bookmark: nil, node: nil))
        return collection
    }

    private func expectLayoutMetadataCollectionAndRecord(
        at path: String, in library: InMemoryLibrary, collection: BookCollection, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(library.layouts.bookLayoutSettings(forBookID: path)?.readingDirectionOverride == .rightToLeft,
                sourceLocation: sourceLocation)
        #expect(library.layouts.pageOverrides(forBookID: path).count == 1, sourceLocation: sourceLocation)
        #expect(library.layouts.pageRotations(forBookID: path) == ["001.jpg": 90], sourceLocation: sourceLocation)
        #expect(library.metadata.metadata(forBookID: path)?.author == "A", sourceLocation: sourceLocation)
        #expect(collection.items.map(\.bookID) == [path], sourceLocation: sourceLocation)
        #expect(library.fileRecords.record(forPath: path) != nil, sourceLocation: sourceLocation)
    }

    // MARK: - E6 置き換え

    @Test("置き換えられた本のレイアウト・メタデータ・コレクションの本・同定の記録は、ゴミ箱の中のパスへ付け替わり、⌘Z で戻る(B:E6 の S3〜S10)")
    func aReplacedBookCarriesEveryKindIntoTheTrashAndBack() async throws {
        let library = try InMemoryLibrary(label: "pin-replace-trash")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-replace-trash")
        let from = temporary.file("from"), to = temporary.file("to"), trashed = temporary.file("PseudoTrash/to")
        try makeBookFolder(at: from)
        try makeBookFolder(at: to)
        let collection = try seedLayoutMetadataCollectionAndRecord(to, in: library)
        let relocator = makeRelocator(library)

        // アプリと同じ順(AppStores.handleFileSystemChange): 同定の記録が先、保存データが後。
        let replace = FileSystemChange(
            relocations: [.init(from: from, to: to)], replaced: [to], replacedIntoTrash: [.init(from: to, to: trashed)])
        library.fileRecords.relocate(replace)
        await relocator.apply(replace).value
        expectLayoutMetadataCollectionAndRecord(at: trashed.path, in: library, collection: collection)

        let undoMove = FileSystemChange(relocations: [.init(from: to, to: from)])
        library.fileRecords.relocate(undoMove)
        await relocator.apply(undoMove).value
        let restore = FileSystemChange(returnedFromTrash: [.init(from: trashed, to: to)])
        library.fileRecords.relocate(restore)
        await relocator.apply(restore).value
        expectLayoutMetadataCollectionAndRecord(at: to.path, in: library, collection: collection)
    }

    @Test("ゴミ箱へ行かなかった置き換えでは、置き換えられた本のレイアウト・メタデータ・コレクションの本・同定の記録が消える(B:E6 の S3〜S10)")
    func aReplacedBookThatDidNotGoToTheTrashLosesEveryKind() async throws {
        let library = try InMemoryLibrary(label: "pin-replace-gone")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-replace-gone")
        let from = temporary.file("from"), to = temporary.file("to")
        try makeBookFolder(at: from)
        try makeBookFolder(at: to)
        let collection = try seedLayoutMetadataCollectionAndRecord(to, in: library)

        let replace = FileSystemChange(relocations: [.init(from: from, to: to)], replaced: [to])
        library.fileRecords.relocate(replace)
        await makeRelocator(library).apply(replace).value

        #expect(library.layouts.bookLayoutSettings(forBookID: to.path) == nil)
        #expect(library.layouts.pageOverrides(forBookID: to.path).isEmpty)
        #expect(library.layouts.pageRotations(forBookID: to.path).isEmpty)
        #expect(library.metadata.metadata(forBookID: to.path) == nil)
        #expect(collection.items.isEmpty)
        #expect(library.fileRecords.record(forPath: to.path) == nil)
    }

    // MARK: - E4 本ごとの保存データの削除

    @Test("本ごとの保存データの削除は、同定の記録を消さない(B:E4 の S10。記録は次の起動の掃除で、どこからも指されていなければ消える)")
    func erasingSavedDataKeepsTheFileRecord() async throws {
        let library = try InMemoryLibrary(label: "pin-erase-record")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-erase-record")
        let url = temporary.file("book")
        try makeBookFolder(at: url)
        _ = try seedLayoutMetadataCollectionAndRecord(url, in: library)
        let eraser = BookSavedDataEraser(
            collectionStore: library.collections, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, readingStates: library.readingStates,
            pageListCache: BookPageListCache(directory: temporary.file("page-lists")))

        await eraser.deleteAllData(forBookIDs: [url.path])?.value

        #expect(library.metadata.metadata(forBookID: url.path) == nil)
        #expect(library.fileRecords.record(forPath: url.path) != nil)
    }

    // MARK: - E7 上限

    @Test("件数の上限で消えるのは読書位置だけ: 保持冊数を超えても、ブックマーク・レイアウト・メタデータ・コレクション・同定の記録は残る(B:E7 の S2〜S10)")
    func onlyReadingStatesHaveACountLimit() throws {
        let library = try InMemoryLibrary(label: "pin-limits")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-limits")
        let group = try #require(library.collections.libraries.first)
        var ids: [String] = []
        var pendings: [CollectionStore.PendingItem] = []
        let base = Date(timeIntervalSince1970: 1_000_000)
        for index in 0..<6 {
            let url = temporary.file("book\(index).cbz")
            try Data("x".utf8).write(to: url)
            let id = url.path
            ids.append(id)
            let state = BookReadingState(bookID: id)
            state.updatedAt = base.addingTimeInterval(TimeInterval(index))
            library.context.insert(state)
            #expect(library.bookmarks.addBookmark(bookID: id, pageIndex: 0, name: "p"))
            library.layouts.setReadingDirectionOverride(for: book(url), .rightToLeft)
            _ = library.metadata.upsert(bookID: id, author: "A", title: "T", series: "", seriesIndex: "")
            library.fileRecords.register(FileRegistration.Facts(path: id, isDirectory: false, bookmark: nil, node: nil))
            pendings.append(try #require(CollectionStore.makePendingItem(for: url)))
        }
        try library.context.save()
        let collection = try #require(library.collections.createCollection(name: "All", in: group, items: pendings))

        library.readingStates.pruneIfNeeded(maxTrackedBooks: 2, excludingBookIDs: [])

        let remainingStates = try library.context.fetch(FetchDescriptor<BookReadingState>()).map(\.bookID)
        #expect(Set(remainingStates) == Set(ids.suffix(2)))
        for id in ids {
            #expect(library.bookmarks.bookmarks(forBookID: id).count == 1)
            #expect(library.layouts.bookLayoutSettings(forBookID: id) != nil)
            #expect(library.metadata.metadata(forBookID: id) != nil)
            #expect(library.fileRecords.record(forPath: id) != nil)
        }
        #expect(collection.items.count == ids.count)
    }

    // MARK: - E14 キャッシュの削除

    @Test("環境設定「キャッシュ」の削除(3 つのディスクキャッシュの removeAll)は、本ごとの保存データに触れない(B:E14 の S1〜S10)")
    func clearingTheCachesLeavesSavedData() async throws {
        let library = try InMemoryLibrary(label: "pin-cache-clear")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-cache-clear")
        let url = temporary.file("book")
        try makeBookFolder(at: url)
        let collection = try seedLayoutMetadataCollectionAndRecord(url, in: library)
        library.context.insert(BookReadingState(bookID: url.path, lastPageIndex: 4))
        try library.context.save()
        #expect(library.bookmarks.addBookmark(bookID: url.path, pageIndex: 0, name: "p"))

        await ThumbnailDiskCache(directory: temporary.file("thumbnails")).removeAll()
        await BookPageListCache(directory: temporary.file("page-lists")).removeAll()
        await FileBrowserThumbnailDiskCache(directory: temporary.file("file-browser")).removeAll()

        expectLayoutMetadataCollectionAndRecord(at: url.path, in: library, collection: collection)
        #expect(library.bookmarks.bookmarks(forBookID: url.path).count == 1)
        #expect(try library.context.fetch(FetchDescriptor<BookReadingState>()).map(\.lastPageIndex) == [4])
    }

    // MARK: - E13 起動時: 本でないフォルダの掃除

    @Test("本でないフォルダの掃除は、そのフォルダのブックマークとレイアウトも消す(B:E13 の S2・S3〜S7)")
    func theNonBookFolderSweepAlsoRemovesBookmarksAndLayouts() async throws {
        let library = try InMemoryLibrary(label: "pin-non-book-sweep")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-non-book-sweep")
        // 本の入った棚(本ではないフォルダ)と、本(画像のフォルダ)。
        let shelf = try temporary.directory("shelf")
        try Data("a".utf8).write(to: shelf.appendingPathComponent("01.cbz"))
        let imageFolder = try temporary.directory("images")
        try Data("a".utf8).write(to: imageFolder.appendingPathComponent("001.jpg"))
        for folder in [shelf, imageFolder] {
            #expect(library.bookmarks.addBookmark(bookID: folder.path, pageIndex: 0, name: "p"))
            library.layouts.setReadingDirectionOverride(for: book(folder), .rightToLeft)
            library.layouts.setPageLayoutState(for: book(folder), pageKey: "001.jpg", state: .single)
        }

        let swept = await NonBookFolderSweeper.sweep(
            collectionStore: library.collections, bookmarkStore: library.bookmarks,
            layoutStore: library.layouts, metadataStore: library.metadata, readingStates: library.readingStates)

        #expect(swept == 1)
        #expect(library.bookmarks.bookmarks(forBookID: shelf.path).isEmpty)
        #expect(library.layouts.bookLayoutSettings(forBookID: shelf.path) == nil)
        #expect(library.layouts.pageOverrides(forBookID: shelf.path).isEmpty)
        #expect(library.bookmarks.bookmarks(forBookID: imageFolder.path).count == 1)
        #expect(library.layouts.bookLayoutSettings(forBookID: imageFolder.path) != nil)
    }

    // MARK: - 起動時: 表紙の元画像の掃除

    @Test("起動時の掃除は、どの行からも指されていない表紙の元画像を隔離する。コレクション機能が OFF なら走らない(B:E4・E13 の表紙の元画像)",
          arguments: [true, false])
    func launchQuarantinesOrphanedCoverSourcesOnlyWhileCollectionsAreOn(enabled: Bool) async throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        AppPreferences(defaults: suite.defaults).libraryFeatureEnabled = enabled
        var orphan: URL?
        var quarantine: URL?
        let harness = try AppStoresHarness(label: "pin-cover-sources-\(enabled)") { dependencies in
            dependencies.defaults = suite.defaults
            // 行ごと消えた表紙の指定の画像と同じ形: 元画像の置き場所にあって、どの行からも指されていない(書いてから時間が経った)もの。
            let store = CollectionCoverSourceStore(directory: dependencies.coverSourceDirectory)
            guard let name = try? store.store(imageData: PageImageFactory.jpeg(number: 1)), let url = store.url(forFileName: name)
            else { return }
            try? FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-2 * CollectionCoverSourceStore.recentFileGrace)], ofItemAtPath: url.path)
            orphan = url
            quarantine = store.directory.appendingPathComponent(CollectionCoverSourceStore.quarantineFolderName)
                .appendingPathComponent(name)
        }
        defer { harness.close() }
        let orphanURL = try #require(orphan)
        let quarantined = try #require(quarantine)

        // 掃除は FileIO の上で走る(LayoutStore.sweepOrphanedShelfCoverImages)。
        if enabled {
            #expect(await eventually { FileManager.default.fileExists(atPath: quarantined.path) })
            #expect(!FileManager.default.fileExists(atPath: orphanURL.path))
        } else {
            // 待ち: 起きないこと(OFF では掃除を呼ばない。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
            try await Task.sleep(for: .milliseconds(300))
            #expect(FileManager.default.fileExists(atPath: orphanURL.path))
            #expect(!FileManager.default.fileExists(atPath: quarantined.path))
        }
    }

    // MARK: - E4 の続き(コレクション表紙・表紙の元画像)

    @Test("本ごとの保存データの削除はコレクションの登録を外し、その本のコレクション表紙の JPEG も消す(B:E4 の S9)")
    func erasingRemovesCollectionItemsAndTheirCoverFiles() async throws {
        let library = try InMemoryLibrary(label: "pin-erase-cover")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-erase-cover")
        let url = temporary.file("book")
        try makeBookFolder(at: url)
        let collection = try seedLayoutMetadataCollectionAndRecord(url, in: library)
        let itemID = try #require(collection.items.first?.id)
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: itemID)
        let cover = library.collectionCovers.url(for: itemID)
        #expect(FileManager.default.fileExists(atPath: cover.path))

        library.collections.removeItems(forBookIDs: [url.path])

        #expect(collection.items.isEmpty)
        #expect(await eventually { !FileManager.default.fileExists(atPath: cover.path) })
    }

    @Test("本ごとの保存データの削除は表紙の指定の行ごと消し、その表紙の元画像は次の起動の掃除で参照の無いものとして隔離される(B:E4 の S3〜S7)")
    func erasingTheLayoutRowOrphansItsCoverSource() async throws {
        let library = try InMemoryLibrary(label: "pin-erase-cover-source")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-erase-cover-source")
        let url = temporary.file("book")
        try makeBookFolder(at: url)
        library.layouts.setReadingDirectionOverride(for: book(url), .rightToLeft)
        _ = try await library.layouts.setShelfCoverImage(forBookID: url.path, anchors: nil, data: PageImageFactory.jpeg(number: 2))
        let name = try #require(library.layouts.bookLayoutSettings(forBookID: url.path)?.shelfCoverImageFileName)
        let sources = library.layouts.coverSourceStore
        let stored = try #require(sources.url(forFileName: name))
        let eraser = BookSavedDataEraser(
            collectionStore: library.collections, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, readingStates: library.readingStates,
            pageListCache: BookPageListCache(directory: temporary.file("page-lists")))

        await eraser.deleteAllData(forBookIDs: [url.path])?.value
        #expect(library.layouts.bookLayoutSettings(forBookID: url.path) == nil)
        // 消したその場では元画像は残る(次の起動の掃除まで)。
        #expect(FileManager.default.fileExists(atPath: stored.path))

        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-2 * CollectionCoverSourceStore.recentFileGrace)], ofItemAtPath: stored.path)
        await library.layouts.sweepOrphanedShelfCoverImages()?.value
        #expect(!FileManager.default.fileExists(atPath: stored.path))
        #expect(FileManager.default.fileExists(atPath: sources.directory
            .appendingPathComponent(CollectionCoverSourceStore.quarantineFolderName).appendingPathComponent(name).path))
    }

    @Test("起動時の表紙の移行(コレクション表紙と書き出し用のカバーの分離・表紙の保存の世代)は、コレクション機能が ON のときだけ走る(B:E13 の S3〜S7・S9)",
          arguments: [true, false])
    func coverMigrationsRunOnlyWhileCollectionsAreOn(enabled: Bool) async throws {
        let library = try InMemoryLibrary(label: "pin-cover-migrations-\(enabled)")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers, layoutStore: library.layouts,
            cachesPageList: false, defaults: suite.defaults, isLibraryFeatureEnabled: enabled)
        defer { extractor.releaseResources() }
        await extractor.waitUntilIdle()

        #expect(suite.defaults.bool(forKey: "qooViewer.collections.shelfCoverSeparation") == enabled)
        #expect(suite.defaults.integer(forKey: "qooViewer.collections.coverStorageGeneration")
            == (enabled ? CollectionCoverExtractor.coverStorageGeneration : 0))
    }

    // MARK: - C4 写し(書いたストアが写しをその場で直す)

    @Test("レイアウトのストアは、書いたその場で写し(レイアウトを持つ本・表紙を指定した本)を直す ―― 狭義・ページ単位・向き・表紙の指定・破棄・行ごとの削除(B:C4 の S3〜S7)")
    func theLayoutStoreUpdatesItsCopiesOnEveryWrite() throws {
        let library = try InMemoryLibrary(label: "pin-layout-copies")
        defer { library.close() }
        let layouts = library.layouts
        let a = URL(filePath: "/nonexistent/pin-copies/a"), b = URL(filePath: "/nonexistent/pin-copies/b")
        let c = URL(filePath: "/nonexistent/pin-copies/c")

        layouts.setReadingDirectionOverride(for: book(a), .rightToLeft)
        #expect(layouts.layoutBookIDs.contains(a.path))
        layouts.setPageLayoutState(for: book(b), pageKey: "001.jpg", state: .single)
        #expect(layouts.layoutBookIDs.contains(b.path))
        layouts.setPageRotation(for: book(c), pageKey: "001.jpg", rotation: 90)
        #expect(layouts.layoutBookIDs.contains(c.path))
        layouts.setCoverPageKey(for: book(a), pageKey: "002.jpg", displayName: "002.jpg")
        #expect(layouts.coverOverrideBookIDs().contains(a.path))

        layouts.discardPageLayout(forBookID: b.path)
        #expect(!layouts.layoutBookIDs.contains(b.path))
        layouts.deleteLayoutRow(forBookID: a.path)
        #expect(!layouts.layoutBookIDs.contains(a.path))
        #expect(!layouts.coverOverrideBookIDs().contains(a.path))
    }

    @Test("メタデータのストアは、書いたその場で控え(全件の値)と revision を直す(B:C4 の S8)")
    func theMetadataStoreUpdatesItsCopiesOnEveryWrite() throws {
        let library = try InMemoryLibrary(label: "pin-metadata-copies")
        defer { library.close() }
        let store = library.metadata
        let bookID = "/nonexistent/pin-copies/book.zip"
        _ = store.allRecords()
        let start = store.revision

        _ = store.upsert(bookID: bookID, author: "A", title: "最初の題", series: "", seriesIndex: "")
        #expect(store.allRecords()[bookID]?.values.title == "最初の題")
        let afterInsert = store.revision
        #expect(afterInsert != start)
        _ = store.upsert(bookID: bookID, author: "A", title: "直した題", series: "", seriesIndex: "")
        #expect(store.allRecords()[bookID]?.values.title == "直した題")
        #expect(store.revision != afterInsert)
        let afterUpdate = store.revision
        store.delete(forBookID: bookID)
        #expect(store.allRecords()[bookID] == nil)
        #expect(store.revision != afterUpdate)
    }

    @Test("コレクションのストアは、書いたその場で一覧と revision を直す(B:C4 の S9)")
    func theCollectionStoreUpdatesItsCopiesOnEveryWrite() throws {
        let library = try InMemoryLibrary(label: "pin-collection-copies")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-collection-copies")
        let url = temporary.file("book")
        try makeBookFolder(at: url)
        let store = library.collections
        let group = try #require(store.libraries.first)
        let start = store.revision

        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(store.createCollection(name: "Shelf", in: group, items: [pending]))
        #expect(store.collections(in: group, sort: .nameAscending).map(\.id) == [collection.id])
        #expect(store.allRegisteredBookIDs().contains(url.path))
        #expect(store.revision != start)
        let afterCreate = store.revision
        store.removeItems(forBookIDs: [url.path])
        #expect(!store.allRegisteredBookIDs().contains(url.path))
        #expect(store.revision != afterCreate)
    }

    @Test("同定の記録のストアは、付け替え・置き換えの削除のその場で写し(記録・番号)を直す(B:C4 の S10)")
    func theFileRecordStoreUpdatesItsCopiesOnRelocationsAndRemovals() throws {
        let library = try InMemoryLibrary(label: "pin-record-copies")
        defer { library.close() }
        let records = library.fileRecords
        let node = FileIdentityChecks.PersistentNode(inodeNumber: 42, volumeUUID: "PIN-COPIES-VOLUME")
        let from = URL(filePath: "/nonexistent/pin-copies/from"), to = URL(filePath: "/nonexistent/pin-copies/to")
        records.register(FileRegistration.Facts(path: from.path, isDirectory: true, bookmark: nil, node: node))
        #expect(records.node(forPath: from.path) == node)

        records.relocate(FileSystemChange(relocations: [.init(from: from, to: to)]))
        #expect(records.record(forPath: from.path) == nil)
        #expect(records.record(forPath: to.path) != nil)
        #expect(records.node(forPath: to.path) == node)
        #expect(records.record(node: node)?.path == to.path)

        records.relocate(FileSystemChange(replaced: [to]))
        #expect(records.record(forPath: to.path) == nil)
        #expect(records.node(forPath: to.path) == nil)
    }
}
