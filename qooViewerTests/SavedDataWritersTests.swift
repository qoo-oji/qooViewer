import Foundation
import Testing
@testable import qooViewer

/// 保存データの書く口と知らせ(.claude/plans/saved-data-writers-plan-2026-12-20.md の表 6)。ブックマークの行を書くのは `BookmarkStore` だけで、
/// 「同じページには 2 つ付けない」の決まりはどの入口でも同じ(`BookmarkedPages`)。
@MainActor
struct SavedDataWritersTests {
    private static let comicInfo = """
        <?xml version="1.0"?><ComicInfo><Pages>
        <Page Image="0" Bookmark="第1章" /><Page Image="0" Bookmark="1.1 節" /><Page Image="2" Bookmark="第2章" />
        </Pages></ComicInfo>
        """

    @Test("目次に同じページを指す見出しが並んでいれば、最初の見出しだけをブックマークにする(シークレットウインドウでも同じ)",
          arguments: [false, true])
    func aTableOfContentsGivesOneBookmarkPerPage(isPrivate: Bool) async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        _ = try await harness.makeBook(pageCount: 4)
        try Data(Self.comicInfo.utf8).write(to: harness.temporary.file("book/ComicInfo.xml"))
        let book = try await harness.reloadBook()

        let viewer = await harness.open(book, skipsPersistence: isPrivate)

        #expect(viewer.bookmarks.map(\.name) == ["第1章", "第2章"])
        #expect(viewer.bookmarks.map(\.pageIndex) == [0, 2])
        #expect(harness.bookmarks(for: book).map(\.name) == (isPrivate ? [] : ["第1章", "第2章"]))
        #expect(harness.library.bookmarks.groups.contains { $0.bookID == book.id } == !isPrivate)
    }

    @Test("足すブックマークが 1 件も無ければ、本の記録も書かない")
    func aTableOfContentsWithoutPagesRecordsNothing() throws {
        let library = try InMemoryLibrary(label: "writers-empty-toc")
        defer { library.close() }
        let bookID = "/writers/empty-toc.cbz"
        let anchors = BookRowAnchors(bookmarkData: Data([1]))

        #expect(library.bookmarks.addBookmarks([], forBookID: bookID, anchors: anchors, recording: .kept) == 0)
        #expect(ItemRecords(records: library.records).anchorsNow(for: [bookID])[bookID] == nil)
        // 対になる確認: 足せば手がかりも書く。
        library.bookmarks.addBookmarks(
            [BookmarkRow(bookID: bookID, pageIndex: 0, pageKey: "1", name: "一")], forBookID: bookID, anchors: anchors, recording: .kept)
        #expect(ItemRecords(records: library.records).anchorsNow(for: [bookID])[bookID]?.bookmarkData == Data([1]))
    }

    @Test("保存データの読み込みは、ブックマークをページそのもので比べる(番号が重なる別のページは足し、番号だけ古い同じページは足さない)")
    func importingKeepsBookmarksOfDifferentPages() async throws {
        let source = try await ExportSource.zip(pages: 4, label: "writers-import")
        let library = try InMemoryLibrary()
        defer { library.close() }
        let bookID = source.book.id
        // 3 枚目は除外したので番号が 2 のまま残り、4 枚目の今の番号と重なる。2 枚目の行の番号は古い(今は 1)。
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.key(3), state: .excluded)
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 2, pageKey: source.key(3), name: "三")
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 3, pageKey: source.key(2), name: "二")

        let summary = await library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(bookID: bookID, bookmarks: [
                ExportedBookmark(page: source.key(2), name: "読み込んだ二"), ExportedBookmark(page: source.key(4), name: "四"),
            ])]),
            policies: .all(.merge)
        )

        #expect(summary.bookmarksImportedEntries == 1)
        #expect(Set(library.bookmarkRows(forBookID: bookID).map(\.name)) == ["二", "三", "四"])
    }

    @Test("番号が同じで別のページのブックマークは、まとめて消して取り消すと両方戻る")
    func undoingRestoresBookmarksWhoseNumbersCollide() throws {
        let library = try InMemoryLibrary(label: "writers-undo")
        defer { library.close() }
        let bookID = "/writers/undo.cbz"
        for key in ["p1", "p2"] { library.bookmarks.addBookmark(bookID: bookID, pageIndex: 1, pageKey: key, name: key) }
        let stack = DataUndoStack()

        DataUndoStack.deleteAllBookmarks(forBookID: bookID, in: library.bookmarks, recordingOn: stack)
        #expect(library.bookmarks.bookmarks(forBookID: bookID).isEmpty)
        stack.undo()
        #expect(Set(library.bookmarks.bookmarks(forBookID: bookID).map(\.name)) == ["p1", "p2"])
    }

    @Test("ほかの並びでの番号の振り直しを、開いているビューアは自分の並びへ書き戻さない")
    func viewersWithDifferentOrdersDoNotRewriteEachOther() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let viewer = await harness.open(book)
        #expect(viewer.addBookmark(atIndex: 0))
        #expect(viewer.bookmarks.map(\.pageIndex) == [0])
        let notices = NotificationLog(.bookmarksDidChange)

        let reversed = Array(book.pages.map(\.sortKey).reversed())
        #expect(harness.library.bookmarks.renumberBookmarks(forBookID: book.id, currentOrderedKeys: reversed) { [] })
        #expect(await eventuallyHere { notices.bookIDs.contains(book.id) })
        await viewer.settle()

        #expect(harness.bookmarks(for: book).map(\.pageIndex) == [3])
        #expect(viewer.bookmarks.map(\.pageIndex) == [0])
    }

    @Test("知らせは関わる本だけに届き、印も一緒に運ばれる")
    func aChangeReachesOnlyItsBooks() throws {
        let one = SavedDataChange(bookIDs: ["a"], focusPageKey: "p", renumberedOnly: true, isCoverResult: true)
        #expect(one.concerns("a") && !one.concerns("b") && one.onlyBookID == "a")
        let moved = SavedDataChange(bookIDs: ["a", "b"])
        #expect(moved.concerns("a") && moved.concerns("b") && !moved.concerns("c") && moved.onlyBookID == nil)
        #expect(SavedDataChange().concerns("a") && SavedDataChange().onlyBookID == nil)

        let name = Notification.Name("writers-\(UUID().uuidString)")
        var received: [SavedDataChange?] = []
        let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { received.append(SavedDataChange(note)) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        one.post(name, from: nil)
        #expect(received == [one])
    }
}
