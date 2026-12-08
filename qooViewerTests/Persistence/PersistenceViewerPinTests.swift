import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 開いているビューア(仕様の表 C の U1、表 E の `ViewerViewModel` の行)が、ほかの所の書き込み・削除・読み込みをどう受けるかを固める
/// (段 0、2026-12-07 ―― docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。段 2・3 で読書位置とブックマークの書き込みを窓口へ移した後も、
/// 同じ結果になることをこのテストで確かめる。
@MainActor
struct PersistenceViewerPinTests {
    private func makeEraser(_ harness: ViewerHarness) -> BookSavedData {
        BookSavedData(
            bookmarkStore: harness.library.bookmarks, layoutStore: harness.library.layouts, metadataStore: harness.library.metadata,
            collectionStore: harness.library.collections, readingStates: harness.library.readingStates,
            pageListCache: harness.diskCaches.pageLists)
    }

    @Test("ほかの所が本ごとの保存データを消すと、開いているビューアは読書位置を以後書かず、ブックマークとレイアウトは知らせで読み直す(E:ViewerViewModel:S1・C:U1:E4)")
    func erasingSavedDataStopsTheOpenViewerWritingAndReloadsTheRest() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 4)
        await viewer.settle()
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, name: "p2"))
        harness.library.layouts.setPageLayoutState(for: book, pageKey: book.pages[0].sortKey, state: .single)
        await viewer.settle()
        #expect(viewer.bookmarks.count == 1)
        #expect(viewer.hasPageLayoutOverride(atIndex: 0))
        #expect(harness.readingState(for: book) != nil)

        var deletedBookIDs: Set<String> = []
        let observer = NotificationCenter.default.addObserver(forName: .bookReadingStatesDidDelete, object: nil, queue: nil) { note in
            let ids = note.userInfo?[BookReadingStateDeletionNotification.bookIDsUserInfoKey] as? Set<String> ?? []
            MainActor.assumeIsolated { deletedBookIDs.formUnion(ids) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        await makeEraser(harness).deleteAllData(forBookIDs: [book.id])?.value
        await viewer.settle()

        #expect(deletedBookIDs.contains(book.id))
        #expect(viewer.bookmarks.isEmpty)
        #expect(!viewer.hasPageLayoutOverride(atIndex: 0))
        // ページを送っても、消した読書位置の行を作り直さない。
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        #expect(harness.readingState(for: book) == nil)
    }

    @Test("ほかの所(ストア・別のビューア)がブックマークを足す・消す・読み込みで上書きすると、開いているビューアは知らせで読み直す(E:ViewerViewModel:S2・B:C1:S2・B:C2:S2)")
    func bookmarksWrittenElsewhereReachTheOpenViewer() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        let other = await harness.open(book)

        // ストア(ブックマークの編集・目次の取り込みなど)が足す。
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, name: "from-store"))
        await viewer.settle()
        #expect(viewer.bookmarks.map(\.name) == ["from-store"])
        // 同じ本を開いている別のビューアが足す。
        other.jump(toPageIndex: 3)
        await other.settle()
        #expect(other.addBookmark())
        await viewer.settle()
        #expect(viewer.bookmarks.count == 2)
        // ストアが消す。
        let stored = harness.library.bookmarks.bookmarks(forBookID: book.id)
        let fromStore = try #require(stored.first { $0.name == "from-store" })
        harness.library.bookmarks.delete(bookmarkID: fromStore.id, bookID: book.id)
        await viewer.settle()
        #expect(viewer.bookmarks.map(\.pageIndex) == [3])
        // 保存データの読み込みで上書きする。
        await harness.library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(
                bookID: book.id, bookmarks: [ExportedBookmark(page: book.pages[5].sortKey, name: "imported")])]),
            policies: LibraryImportExportService.ImportPolicies(bookmarks: .overwrite))
        await viewer.settle()
        #expect(viewer.bookmarks.map(\.name) == ["imported"])
    }

    @Test("ほかの所がメタデータを書く・消すと、開いているビューアは題を作り直す(E:ViewerViewModel:S8・B:C1:S8・B:C2:S8)")
    func metadataChangesRebuildTheOpenViewersTitle() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 3)
        let viewer = await harness.open(book)
        let original = viewer.displayTitle

        _ = harness.library.metadata.upsert(
            bookID: book.id, author: "架空の作者", title: "架空の題", series: "", seriesIndex: "", anchors: nil)
        #expect(await eventuallyHere { viewer.displayTitle != original })
        #expect(viewer.displayTitle.contains("架空の題"))

        harness.library.metadata.delete(forBookID: book.id)
        #expect(await eventuallyHere { viewer.displayTitle == original })
    }

    @Test("保存データの読み込みで読書位置を上書きしても、開いているビューアは気づかず、次のページ送りで自分の位置を書き戻す(B:E8 上書きの S1・C:U1:E8 ―― 今のまま、R0 の (ii))")
    func anOverwriteImportIsWrittenBackByTheOpenViewer() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 4)
        await viewer.settle()

        await harness.library.apply(
            QooLibraryExportFile(readingStates: [ExportedBookReadingState(
                bookID: book.id, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: 1,
                lastPageKey: book.pages[1].sortKey, displayMode: DisplayMode.single.rawValue,
                readingDirection: ReadingDirection.leftToRight.rawValue, scalingMode: ScalingMode.fitWidth.rawValue,
                updatedAt: Date(), recordedPageCount: 6, recordedSourceModificationDate: nil, recordedSourceFileSize: nil,
                isAtLastPage: false)]),
            policies: LibraryImportExportService.ImportPolicies(readingStates: .overwrite))
        #expect(harness.readingState(for: book)?.lastPageKey == book.pages[1].sortKey)
        // ビューアは知らせを受けず、表示はそのまま。
        #expect(viewer.currentIndex == 4)

        viewer.jump(toPageIndex: 5)
        await viewer.settle()
        #expect(harness.readingState(for: book)?.lastPageKey == book.pages[5].sortKey)
    }

    @Test("保持冊数の上限は、新しい行を作った本を開いたときだけ見る(知っている本を開いても間引かない)。古い順に消し、知らせは出さない(B:E7 の S1)")
    func theRetentionLimitRunsOnlyForNewRowsAndSilently() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.preferences.maxTrackedBooksCount = 2
        let known = try await harness.makeBook(named: "known", pageCount: 3)
        let fresh = try await harness.makeBook(named: "fresh", pageCount: 3)
        let base = Date(timeIntervalSince1970: 1_000_000)
        for index in 0..<3 {
            let old = BookReadingState(bookID: "/nonexistent/pin-retention/old\(index)")
            old.updatedAt = base.addingTimeInterval(TimeInterval(index))
            harness.library.context.insert(old)
        }
        let knownState = BookReadingState(bookID: known.id)
        knownState.updatedAt = base.addingTimeInterval(10)
        harness.library.context.insert(knownState)
        try harness.library.context.save()

        // 知らせはアプリで 1 つの通知センターに出る(並んで走るほかのテストの削除も届く)ので、このテストの本の知らせだけを数える。
        var notices = 0
        let observer = NotificationCenter.default.addObserver(forName: .bookReadingStatesDidDelete, object: nil, queue: nil) { note in
            let ids = note.userInfo?[BookReadingStateDeletionNotification.bookIDsUserInfoKey] as? Set<String> ?? []
            MainActor.assumeIsolated {
                if ids.contains(where: { $0.hasPrefix("/nonexistent/pin-retention/") || $0 == known.id || $0 == fresh.id }) { notices += 1 }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        func ids() throws -> Set<String> { Set(try harness.library.context.fetch(FetchDescriptor<BookReadingState>()).map(\.bookID)) }

        let knownViewer = await harness.open(known)
        #expect(try ids().count == 4, "知っている本を開いて間引いた")
        knownViewer.releaseResources()

        _ = await harness.open(fresh)
        #expect(await eventuallyHere { ((try? ids()) ?? []).count == 2 })
        #expect(try ids() == [known.id, fresh.id])
        #expect(notices == 0)
    }

    @Test("同じ本を 2 つの窓で開いているとき、片方の位置・向きの変更をもう片方は読み直さない(B:C1 の S1)")
    func anotherWindowsReadingStateChangesAreNotReloaded() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let first = await harness.open(book)
        let second = await harness.open(book)
        let secondDirection = second.readingDirection

        first.jump(toPageIndex: 4)
        first.toggleReadingDirection()
        await first.settle()
        await second.settle()

        #expect(harness.readingState(for: book)?.lastPageKey == book.pages[4].sortKey)
        #expect(second.currentIndex == 0)
        #expect(second.readingDirection == secondDirection)
    }

    @Test("保存データの読み込みが書いたレイアウトとメタデータは、開いているビューアが知らせで読み直す(C:U1 の E8)")
    func importedLayoutsAndMetadataReachTheOpenViewer() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        let originalTitle = viewer.displayTitle
        #expect(!viewer.hasPageLayoutOverride(atIndex: 0))

        await harness.library.apply(
            QooLibraryExportFile(
                layouts: [ExportedBookLayoutEntry(
                    bookID: book.id,
                    layout: ExportedBookLayout(readingDirection: nil, forcedDisplayMode: nil, pageOrder: nil,
                                               pages: [book.pages[0].sortKey: ExportedPageState(state: PageLayoutState.single.rawValue)]))],
                metadata: [ExportedBookMetadataEntry(bookID: book.id, author: "架空の作者", title: "読み込んだ題", series: "", seriesIndex: "")]),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite, metadata: .overwrite))
        await viewer.settle()

        #expect(await eventuallyHere { viewer.hasPageLayoutOverride(atIndex: 0) })
        #expect(await eventuallyHere { viewer.displayTitle != originalTitle && viewer.displayTitle.contains("読み込んだ題") })
    }

    @Test("初めて開いた本は、読書位置の行を環境設定の既定の表示で作り、中身の指紋(除外前のページ数)を記録する(B:E1a の S1)")
    func aFirstOpenRecordsTheFingerprint() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.preferences.defaultReadingDirectionSetting = .rightToLeft
        let book = try await harness.makeBook(pageCount: 6)
        #expect(harness.readingState(for: book) == nil)

        let viewer = await harness.open(book)
        viewer.flushPendingSave()

        let state = try #require(harness.readingState(for: book))
        #expect(state.recordedPageCount == 6)
        #expect(state.readingDirection == .rightToLeft)
    }
}
