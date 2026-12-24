import Foundation
import Testing
@testable import qooViewer

/// ブックマークのまとめての追加・取り消しの書き戻し・番号の振り直しでメインが使う時間
/// (.claude/plans/saved-data-writers-plan-2026-12-20.md の表 6)。書く口をストアへ集める前後を、同じテストで比べる。
/// 時間は合否にしない(RecordExecutorTimingTests と同じ決まり)。
@MainActor
@Suite(.serialized)
struct SavedDataWritersTimingTests {
    @Test func tenThousandBookmarksAreAddedRestoredAndRenumbered() throws {
        let library = try InMemoryLibrary(label: "bookmark-writes")
        defer { library.close() }
        let clock = ContinuousClock()
        let books = (0..<5).map { "/bookmark-writes/\($0).cbz" }
        let keys = (0..<2_000).map { "page-\($0)" }

        var added = 0
        let add = clock.measure {
            for bookID in books {
                added += library.bookmarks.addBookmarks(
                    bookID: bookID,
                    entries: keys.enumerated().map { (pageIndex: $0.offset, pageKey: $0.element, name: $0.element) }
                )
            }
        }
        #expect(added == 10_000)

        let reversed = Array(keys.reversed())
        let renumber = clock.measure {
            for bookID in books {
                library.bookmarks.renumberBookmarks(forBookID: bookID, currentOrderedKeys: reversed) { [] }
            }
        }
        #expect(library.bookmarks.bookmarks(forBookID: books[0]).first { $0.pageKey == "page-0" }?.pageIndex == 1_999)

        let snapshots = books.flatMap { library.bookmarks.bookmarks(forBookID: $0) }
        for bookID in books { library.bookmarks.deleteAllBookmarks(forBookID: bookID) }
        var restored = 0
        let restore = clock.measure { restored = library.bookmarks.restore(snapshots).count }
        #expect(restored == 10_000)

        let line = "WRITERSTIMING add 10k \(add), renumber 10k \(renumber), restore 10k \(restore)"
        Attachment.record(Data(line.utf8), named: "WRITERSTIMING.txt")
        print(line)
    }
}
