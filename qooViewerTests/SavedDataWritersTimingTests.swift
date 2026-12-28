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

    /// 1 冊 1 万ページの、ページごとの行(ページの状態)の差し込みと書き換え。
    @Test func tenThousandPageRowsAreInsertedAndUpdated() throws {
        let library = try InMemoryLibrary(label: "page-row-writes")
        defer { library.close() }
        let book = MangaBook(id: "/page-row-writes/a.cbz", title: "a", sourceURL: URL(filePath: "/page-row-writes/a.cbz"), pages: [])
        let keys = (0..<10_000).map { "page-\($0)" }
        let clock = ContinuousClock()
        let insert = clock.measure {
            library.layouts.setPageLayoutStates(for: book, Dictionary(uniqueKeysWithValues: keys.map { ($0, .excluded) }))
        }
        #expect(library.layouts.excludedPageKeys(forBookID: book.id).count == 10_000)
        // 続けて 21 回の中央値(1 回だけだと、直前の挿入の長さと裏の保存に左右された)。裏の保存は毎回待つ。
        let updates = (0..<21).map { round in
            library.records.waitForWrites()
            return clock.measure {
                library.layouts.setPageLayoutStates(
                    for: book, Dictionary(uniqueKeysWithValues: keys.map { ($0, round.isMultiple(of: 2) ? .single : .excluded) }))
            }
        }
        let update = updates.sorted()[updates.count / 2]
        #expect(library.layouts.excludedPageKeys(forBookID: book.id).isEmpty)

        // 1 ページずつ足す(ふつうの大きさの本 20 冊)。
        let single = clock.measure {
            for number in 0..<20 {
                let id = "/page-row-writes/single-\(number).cbz"
                let book = MangaBook(id: id, title: "a", sourceURL: URL(filePath: id), pages: [])
                for key in keys.prefix(300) { library.layouts.setPageRotation(for: book, pageKey: key, rotation: 90) }
            }
        }
        #expect(library.layouts.pageRotations(forBookID: "/page-row-writes/single-19.cbz").count == 300)

        let line = "PAGEROWSTIMING insert 10k \(insert), update 10k \(update), one by one 20x300 \(single)"
        Attachment.record(Data(line.utf8), named: "PAGEROWSTIMING.txt")
        print(line)
    }
}
