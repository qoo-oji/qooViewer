import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 保存データの JSON の読み込み(仕様の表 B の E8)の、今のテストに無かったマスを固める(段 0、2026-12-07 ――
/// docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。
@MainActor
struct PersistenceImportPinTests {
    private func collectionsFile(_ books: [URL], group: String, collection: String) -> QooLibraryExportFile {
        QooLibraryExportFile(libraries: [ExportedLibrary(
            name: group,
            collections: [ExportedCollection(
                name: collection, createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: books.map {
                    ExportedCollectionBook(bookID: $0.path, title: $0.lastPathComponent,
                                           addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001))
                }
            )]
        )])
    }

    @Test("上書きの読み込みは狭義のレイアウトを入れ替え、明るさの補正は残す(B:E8 上書きの S3〜S7)")
    func anOverwriteImportKeepsTheCorrection() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "pin-import-correction")
        let library = try InMemoryLibrary(label: "pin-import-correction")
        defer { library.close() }
        library.layouts.setReadingDirectionOverride(for: source.book, .rightToLeft)
        library.layouts.setContrastCorrectionEnabled(for: source.book, true)

        await library.apply(
            QooLibraryExportFile(layouts: [ExportedBookLayoutEntry(
                bookID: source.book.id,
                layout: ExportedBookLayout(readingDirection: nil, forcedDisplayMode: DisplayMode.single.stableID, pageOrder: nil,
                                           pages: nil))]),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite))

        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        #expect(settings.readingDirectionOverride == nil)
        #expect(settings.forcedDisplayMode == .single)
        #expect(settings.contrastCorrectionEnabled == true)
    }

    @Test("上書きの読み込みは、ロックした行のメタデータも書き換える(B:E8 上書きの S8)")
    func anOverwriteImportRewritesALockedRow() async throws {
        let library = try InMemoryLibrary(label: "pin-import-locked")
        defer { library.close() }
        let bookID = "/nonexistent/pin-import-locked/book.cbz"
        library.metadata.upsertAll([.init(bookID: bookID, values: BookMetadataValues(title: "ロックした題"), state: .locked)])
        #expect(library.metadata.record(forBookID: bookID)?.isLocked == true)

        await library.apply(
            QooLibraryExportFile(metadata: [ExportedBookMetadataEntry(
                bookID: bookID, author: "", title: "読み込んだ題", series: "", seriesIndex: "")]),
            policies: LibraryImportExportService.ImportPolicies(metadata: .overwrite))

        #expect(library.metadata.record(forBookID: bookID)?.values.title == "読み込んだ題")
    }

    @Test("上書きの読み込みはコレクションをすべて消してから作り、コレクション表紙のファイルも消す(B:E8 上書きの S9)。見つかった本は同定の記録に登録する(S10)")
    func anOverwriteImportDeletesCollectionCoversAndRegistersFoundBooks() async throws {
        let library = try InMemoryLibrary(label: "pin-import-covers")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-import-covers")
        let old = temporary.file("old.cbz"), new = temporary.file("new.cbz")
        try Data("x".utf8).write(to: old)
        try Data("x".utf8).write(to: new)
        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: old))
        let collection = try #require(library.collections.createCollection(name: "古い棚", inLibraryID: group.id, items: [pending]))
        let itemID = try #require(library.collections.items(inCollectionID: collection.id).first?.id)
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: itemID)
        let cover = library.collectionCovers.url(for: itemID)
        #expect(FileManager.default.fileExists(atPath: cover.path))

        await library.apply(collectionsFile([new], group: "New", collection: "新しい棚"),
                            policies: LibraryImportExportService.ImportPolicies(collections: .overwrite))

        #expect(library.collections.libraries.map(\.name) == ["New"])
        #expect(await eventually { !FileManager.default.fileExists(atPath: cover.path) })
        let newPath = FileIdentityChecks.canonicalPath(of: new) ?? new.path
        #expect(library.fileRecords.record(forPath: newPath) != nil, "見つかった本を登録していない")
    }

    @Test("読み込みは StackNest の本をすべての種類から外す(B:E8 の続きの StackNest の部分)")
    func stackNestBooksAreDroppedFromEveryCategory() {
        let reference = "/nonexistent/pin-import/StackNest/book.stacknestbook"
        let kept = "/nonexistent/pin-import/kept.cbz"
        func readingState(_ id: String) -> ExportedBookReadingState {
            ExportedBookReadingState(
                bookID: id, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: 0, lastPageKey: nil,
                displayMode: "", readingDirection: "", scalingMode: "", updatedAt: Date(), recordedPageCount: nil,
                recordedSourceModificationDate: nil, recordedSourceFileSize: nil, isAtLastPage: nil)
        }
        var file = collectionsFile([URL(filePath: reference), URL(filePath: kept)], group: "G", collection: "C")
        file.bookmarks = [reference, kept].map { ExportedBookmarkEntry(bookID: $0, bookmarks: [ExportedBookmark(page: "1.jpg", name: "p")]) }
        file.layouts = [reference, kept].map {
            ExportedBookLayoutEntry(bookID: $0, layout: ExportedBookLayout(readingDirection: nil, forcedDisplayMode: nil, pageOrder: nil, pages: nil))
        }
        file.metadata = [reference, kept].map {
            ExportedBookMetadataEntry(bookID: $0, author: "", title: "t", series: "", seriesIndex: "")
        }
        file.readingStates = [reference, kept].map(readingState)

        let (filtered, removed) = LibraryImportExportService.removingStackNestBooks(from: file)

        #expect(removed == [reference])
        #expect(filtered.bookmarks?.map(\.bookID) == [kept])
        #expect(filtered.layouts?.map(\.bookID) == [kept])
        #expect(filtered.metadata?.map(\.bookID) == [kept])
        #expect(filtered.readingStates?.map(\.bookID) == [kept])
        #expect(filtered.libraries?.flatMap { $0.collections.flatMap { $0.books.map(\.bookID) } } == [kept])
    }

    private func readingState(_ path: String, page: Int = 2) -> ExportedBookReadingState {
        ExportedBookReadingState(
            bookID: path, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: page, lastPageKey: nil,
            displayMode: "", readingDirection: "", scalingMode: "", updatedAt: Date(), recordedPageCount: nil,
            recordedSourceModificationDate: nil, recordedSourceFileSize: nil, isAtLastPage: nil)
    }

    @Test("足す読み込みは、リンクそのもの・ゴミ箱の中の本の読書位置を入れず、入れなかった数を結果に出す(B:E8 足すの S1)")
    func mergeRefusesLinksAndTrashAndCountsThem() async throws {
        let library = try InMemoryLibrary(label: "pin-import-refused")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-import-refused")
        let present = temporary.file("present.cbz")
        try Data("x".utf8).write(to: present)
        let link = temporary.file("link.cbz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: present)
        let trashed = try temporary.directory(".Trash").appendingPathComponent("trashed.cbz")
        try Data("x".utf8).write(to: trashed)
        var policies = LibraryImportExportService.ImportPolicies.all(.ignore)
        policies.readingStates = .merge

        let summary = await library.apply(
            QooLibraryExportFile(readingStates: [present, link, trashed].map { readingState($0.path) }), policies: policies)

        let ids = Set(try library.context.fetch(FetchDescriptor<BookReadingState>()).map { MountTable.normalized($0.bookID) })
        #expect(ids == [FileIdentityChecks.canonicalPath(of: present) ?? present.path])
        #expect(summary.readingStatesRefusedBooks == 2)
    }

    @Test("足す読み込みは、同じページのブックマークを足さず、既にある本の同定の記録を補う(B:E8 足すの S2)")
    func mergeKeepsExistingBookmarksAndBackfillsTheRecord() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "pin-import-backfill")
        let library = try InMemoryLibrary(label: "pin-import-backfill")
        defer { library.close() }
        library.bookmarks.addBookmark(bookID: source.book.id, pageIndex: 0, pageKey: source.key(1), name: "自分で付けた名前")
        #expect(library.fileRecords.probe(forPath: source.book.id)?.bookmark == nil)

        await library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(
                bookID: source.book.id, bookmarks: [ExportedBookmark(page: source.key(1), name: "JSON の名前")])]),
            policies: .all(.merge))

        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.name) == ["自分で付けた名前"])
        #expect(library.fileRecords.probe(forPath: source.book.id)?.bookmark != nil, "既にある本の記録を補っていない")
    }
}
