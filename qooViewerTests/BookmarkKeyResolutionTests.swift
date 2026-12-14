import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// ブックマークが「どのページを指しているか」を決める 3 つの経路(ViewModels/BookmarkStore.swift)。
///
/// - `resolveKeys`: 本を開いた時点で、鍵を持たない古い行に鍵を埋め、番号を今の並びへ振り直す。
///   **この計算は 1 か所にしか無い**(型コメントの警告)ので、規則はここで固定しておく。
/// - `renumberBookmarks`: 本を開いていない経路(編集ウインドウ)で並びを変えたとき、ブックマークがスロットではなくファイル
///   (鍵)へ追従する(2026-10-04、監査 BE-1。それまでは番号の対応表で書き換える `updatePageIndices` だった)。
/// - `addBookmark`: 同じページかを鍵で見る(監査 BE-1)。
/// - `renameBookmarks`: 一括リネーム。
@MainActor
struct BookmarkKeyResolutionTests {
    private func bookmark(_ pageIndex: Int, key: String? = nil, name: String = "しおり",
                          bookID: String = "/books/a.cbz") -> BookmarkRow {
        BookmarkRow(bookID: bookID, pageIndex: pageIndex, pageKey: key, name: name)
    }

    /// 行を窓口へ入れてから `resolveKeys` を呼び、結果と、呼んだ後に窓口にある行(id → 値)を返す(段 2: `resolveKeys` は渡された値を
    /// 書き換えず、窓口の行へ書く)。
    private func resolve(
        _ targets: [BookmarkRow], legacy: [String], current: [String], persists: Bool = true
    ) throws -> (result: (resolved: [UUID: Int], didChange: Bool), stored: [UUID: BookmarkRow]) {
        let library = try InMemoryLibrary(label: "bookmark-resolve-keys")
        defer { library.close() }
        for target in targets { library.records.insert(target, deferred: true) }
        library.records.flush()
        let result = BookmarkStore.resolveKeys(
            for: targets, legacyOrderedKeys: legacy, currentOrderedKeys: current, persists: persists, records: library.records)
        library.records.flush()
        let stored = Set(targets.map(\.bookID))
            .flatMap { library.records.rows(BookmarkRow.self, bookID: $0) }
            .map { ($0.row.id, $0.row) }
        return (result, Dictionary(uniqueKeysWithValues: stored))
    }

    // MARK: - resolveKeys

    @Test("対象が無ければ何も起きない")
    func anEmptyTargetListChangesNothing() throws {
        let (result, _) = try resolve([], legacy: ["a", "b"], current: ["b", "a"])
        #expect(result.resolved.isEmpty)
        #expect(!result.didChange)
    }

    @Test("鍵を持つ行は、今の並びでの位置へ番号を振り直す")
    func aKeyedBookmarkFollowsItsPage() throws {
        let target = bookmark(0, key: "c.jpg")
        let (result, stored) = try resolve(
            [target], legacy: ["a.jpg", "b.jpg", "c.jpg"], current: ["a.jpg", "b.jpg", "c.jpg"])
        #expect(result.resolved[target.id] == 2)
        #expect(stored[target.id]?.pageIndex == 2)
        #expect(result.didChange)
    }

    @Test("既に正しい位置なら書き換えない")
    func aBookmarkAlreadyInPlaceIsLeftAlone() throws {
        let target = bookmark(1, key: "b.jpg")
        let (result, stored) = try resolve([target], legacy: ["a.jpg", "b.jpg"], current: ["a.jpg", "b.jpg"])
        #expect(result.resolved[target.id] == 1)
        #expect(stored[target.id] == target)
        #expect(!result.didChange)
    }

    @Test("鍵の無い古い行は、必ず**従来順**から鍵を求める(今の並びを使うと別のページを焼き込む)")
    func aLegacyBookmarkTakesItsKeyFromTheLegacyOrder() throws {
        // 1.36 以前に「3 番目のページ」として保存された行。従来順の 3 番目は c.jpg。
        let target = bookmark(2)
        let (result, stored) = try resolve(
            [target],
            legacy: ["a.jpg", "b.jpg", "c.jpg"],
            current: ["c.jpg", "b.jpg", "a.jpg"])  // 利用者が並べ替えた今の順
        #expect(stored[target.id]?.pageKey == "c.jpg")
        #expect(result.resolved[target.id] == 0)   // 今の並びでは先頭
        #expect(stored[target.id]?.pageIndex == 0)
        #expect(result.didChange)
    }

    @Test("鍵に当たるページが今の本に無ければ、番号はそのまま(消えたページを勝手に付け替えない)")
    func aBookmarkWhosePageIsGoneKeepsItsIndex() throws {
        let target = bookmark(5, key: "removed.jpg")
        let (result, stored) = try resolve([target], legacy: ["a.jpg"], current: ["a.jpg"])
        #expect(result.resolved[target.id] == 5)
        #expect(stored[target.id]?.pageIndex == 5)
        #expect(stored[target.id]?.pageKey == "removed.jpg")
        #expect(!result.didChange)
    }

    @Test("古い行の番号が従来順の範囲外なら、鍵は埋めずに番号もそのまま")
    func aLegacyIndexBeyondTheLegacyOrderIsLeftAlone() throws {
        let target = bookmark(9)
        let (result, stored) = try resolve([target], legacy: ["a.jpg", "b.jpg"], current: ["a.jpg", "b.jpg"])
        #expect(stored[target.id]?.pageKey == nil)
        #expect(result.resolved[target.id] == 9)
        #expect(!result.didChange)
    }

    @Test("persists: false は行に触れないが、対応表は同じ(シークレットウインドウ)")
    func withoutPersistenceTheRowsAreUntouched() throws {
        let keyed = bookmark(0, key: "c.jpg")
        let legacy = bookmark(2)
        let (result, stored) = try resolve(
            [keyed, legacy],
            legacy: ["a.jpg", "b.jpg", "c.jpg"],
            current: ["c.jpg", "b.jpg", "a.jpg"],
            persists: false)
        #expect(result.resolved[keyed.id] == 0)
        #expect(result.resolved[legacy.id] == 0)
        #expect(!result.didChange)
        // DB の行は 1 つも書き換わっていない。
        #expect(stored[keyed.id] == keyed)
        #expect(stored[legacy.id] == legacy)
    }

    @Test("同じ鍵が今の並びに 2 度出てきたら、先に出てきた方を指す")
    func aDuplicateKeyResolvesToItsFirstOccurrence() throws {
        let target = bookmark(0, key: "dup.jpg")
        let (result, _) = try resolve([target], legacy: ["dup.jpg"], current: ["a.jpg", "dup.jpg", "dup.jpg"])
        #expect(result.resolved[target.id] == 1)
    }

    @Test("複数の行をまとめて解決できる")
    func severalBookmarksResolveTogether() throws {
        let first = bookmark(0, key: "a.jpg")
        let second = bookmark(1, key: "b.jpg")
        let third = bookmark(2)
        let (result, stored) = try resolve(
            [first, second, third],
            legacy: ["a.jpg", "b.jpg", "c.jpg"],
            current: ["c.jpg", "b.jpg", "a.jpg"])
        #expect(result.resolved[first.id] == 2)
        #expect(result.resolved[second.id] == 1)
        #expect(result.resolved[third.id] == 0)
        #expect(stored[third.id]?.pageKey == "c.jpg")
        #expect(result.didChange)
    }

    @Test("窓口に無い行(シークレットウインドウで目次から取り込んだ分)は書かず、対応表だけ返す")
    func rowsOutsideTheWindowAreOnlyResolved() throws {
        let library = try InMemoryLibrary(label: "bookmark-resolve-ephemeral")
        defer { library.close() }
        let ephemeral = bookmark(0, key: "c.jpg")
        let result = BookmarkStore.resolveKeys(
            for: [ephemeral], legacyOrderedKeys: [], currentOrderedKeys: ["c.jpg"], persists: true, records: library.records)
        #expect(result.resolved[ephemeral.id] == 0)
        #expect(!result.didChange)
        #expect(library.records.rows(BookmarkRow.self, bookID: ephemeral.bookID).isEmpty)
    }

    // MARK: - renumberBookmarks(2026-10-04、監査 BE-1)

    private func seedBookmarks(_ library: InMemoryLibrary, bookID: String, indices: [Int]) {
        for index in indices {
            library.bookmarks.addBookmark(
                bookID: bookID, pageIndex: index, pageKey: String(format: "%03d.jpg", index),
                name: "しおり\(index)")
        }
    }

    private static func keys(_ indices: [Int]) -> [String] {
        indices.map { String(format: "%03d.jpg", $0) }
    }

    @Test("今の並びでの位置へ番号を振り直し、並びに無い鍵(除外したページ)の行は動かさない")
    func renumberingFollowsTheKeys() throws {
        let library = try InMemoryLibrary(label: "bookmark-renumber")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [0, 3, 7])

        // 3 を除外し、7 を先頭へ動かした並び。
        let changed = library.bookmarks.renumberBookmarks(
            forBookID: bookID, currentOrderedKeys: Self.keys([7, 0, 1, 2, 4, 5, 6]), legacyOrderedKeys: { [] })
        #expect(changed)
        let rows = library.bookmarkRows(forBookID: bookID)
        #expect(rows.first { $0.pageKey == "007.jpg" }?.pageIndex == 0)
        #expect(rows.first { $0.pageKey == "000.jpg" }?.pageIndex == 1)
        // 除外したページの行は番号を据え置く(表示する側が鍵で外す ―― ViewerViewModel.reloadBookmarks)。
        #expect(rows.first { $0.pageKey == "003.jpg" }?.pageIndex == 3)

        // 並びが同じなら書き換えない。
        #expect(!library.bookmarks.renumberBookmarks(
            forBookID: bookID, currentOrderedKeys: Self.keys([7, 0, 1, 2, 4, 5, 6]), legacyOrderedKeys: { [] }))
    }

    @Test("鍵の無い古い行だけ従来順から鍵を埋める(従来順は要るときだけ作る)")
    func renumberingFillsLegacyKeysOnlyWhenNeeded() throws {
        let library = try InMemoryLibrary(label: "bookmark-renumber-legacy")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [1])
        var askedForLegacy = 0
        library.bookmarks.renumberBookmarks(forBookID: bookID, currentOrderedKeys: Self.keys([1, 0])) {
            askedForLegacy += 1
            return []
        }
        #expect(askedForLegacy == 0)

        // 1.36 以前の、番号だけの行(従来順で 3 番目)。
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 2, name: "古い")
        library.bookmarks.renumberBookmarks(forBookID: bookID, currentOrderedKeys: Self.keys([2, 1, 0])) {
            askedForLegacy += 1
            return Self.keys([0, 1, 2])
        }
        #expect(askedForLegacy == 1)
        let legacy = try #require(library.bookmarkRows(forBookID: bookID).first { $0.name == "古い" })
        #expect(legacy.pageKey == "002.jpg")
        #expect(legacy.pageIndex == 0)
    }

    @Test("他の本のブックマークは動かさず、updatedAt も触らない(「更新順」の並びを乱さない)")
    func renumberingTouchesOnlyThatBookAndNotUpdatedAt() throws {
        let library = try InMemoryLibrary(label: "bookmark-renumber-other")
        defer { library.close() }
        seedBookmarks(library, bookID: "/books/a.cbz", indices: [3])
        seedBookmarks(library, bookID: "/books/b.cbz", indices: [3])
        let before = try #require(library.bookmarks.bookmarks(forBookID: "/books/a.cbz").first).updatedAt

        library.bookmarks.renumberBookmarks(
            forBookID: "/books/a.cbz", currentOrderedKeys: Self.keys([3]), legacyOrderedKeys: { [] })
        #expect(library.bookmarkRows(forBookID: "/books/a.cbz").map(\.pageIndex) == [0])
        #expect(library.bookmarkRows(forBookID: "/books/b.cbz").map(\.pageIndex) == [3])
        #expect(library.bookmarks.bookmarks(forBookID: "/books/a.cbz").first?.updatedAt == before)
    }

    @Test("同じページかは鍵で見る ―― 別のページの古い番号と重なっても足せ、同じ鍵には 2 件目を作らない")
    func addingABookmarkComparesKeys() throws {
        let library = try InMemoryLibrary(label: "bookmark-add-by-key")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        // 除外したページ(鍵 004)のブックマークが、古い番号 4 のまま残っている。
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 4, pageKey: "004.jpg", name: "隠れた")
        // 詰まった並びで番号 4 になった別のページ(鍵 005)には足せる(以前は番号の重複で黙って何もしなかった)。
        #expect(library.bookmarks.addBookmark(bookID: bookID, pageIndex: 4, pageKey: "005.jpg", name: "新しい"))
        // 同じ鍵には、番号が違っても 2 件目を作らない。
        #expect(!library.bookmarks.addBookmark(bookID: bookID, pageIndex: 9, pageKey: "005.jpg", name: "重複"))
        #expect(library.bookmarkRows(forBookID: bookID).count == 2)
    }

    // MARK: - renameBookmarks

    @Test("まとめて改名し、実際に変えた件数を返す")
    func renamingReportsHowManyRowsChanged() throws {
        let library = try InMemoryLibrary(label: "bookmark-rename")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [0, 1, 2])
        let rows = library.bookmarks.bookmarks(forBookID: bookID).sorted { $0.pageIndex < $1.pageIndex }

        let changed = library.bookmarks.renameBookmarks(
            bookID: bookID,
            renames: [(rows[0], "表紙"), (rows[1], "第 1 話"), (rows[2], "第 2 話")])
        #expect(changed == 3)
        #expect(library.bookmarkRows(forBookID: bookID).map(\.name) == ["表紙", "第 1 話", "第 2 話"])
    }

    @Test("名前の前後の空白は落とし、空になる名前は飛ばす(件数にも数えない)")
    func blankNamesAreSkipped() throws {
        let library = try InMemoryLibrary(label: "bookmark-blank")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [0, 1])
        let rows = library.bookmarks.bookmarks(forBookID: bookID).sorted { $0.pageIndex < $1.pageIndex }

        let changed = library.bookmarks.renameBookmarks(
            bookID: bookID, renames: [(rows[0], "  表紙  "), (rows[1], "   ")])
        #expect(changed == 1)
        // 行は値なので、書いた後の姿は読み直して見る(段 2)。
        #expect(library.bookmarkRows(forBookID: bookID).map(\.name) == ["表紙", "しおり1"])
    }

    @Test("1 件も変えなければ 0 を返す")
    func renamingNothingReturnsZero() throws {
        let library = try InMemoryLibrary(label: "bookmark-rename-none")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [0])
        let rows = library.bookmarks.bookmarks(forBookID: bookID)

        #expect(library.bookmarks.renameBookmarks(bookID: bookID, renames: []) == 0)
        #expect(library.bookmarks.renameBookmarks(bookID: bookID, renames: [(rows[0], "")]) == 0)
        #expect(library.bookmarkRows(forBookID: bookID).map(\.name) == ["しおり0"])
    }

    @Test("改名は updatedAt を進める(位置の補正との違い)")
    func renamingBumpsUpdatedAt() throws {
        let library = try InMemoryLibrary(label: "bookmark-rename-updatedat")
        defer { library.close() }
        let bookID = "/books/a.cbz"
        seedBookmarks(library, bookID: bookID, indices: [0])
        let target = try #require(library.bookmarks.bookmarks(forBookID: bookID).first)
        let before = target.updatedAt

        library.bookmarks.renameBookmarks(bookID: bookID, renames: [(target, "表紙")])
        let after = try #require(library.bookmarks.bookmarks(forBookID: bookID).first).updatedAt
        #expect(after > before)
    }

    // MARK: - reconcileBookIDIfMoved と取り消せる削除(2026-12-15、段 R ―― 以前と同じ)

    @Test("開いたときの付け替えは、過去の複数のパスに分かれた行を全部今のパスへ集め、更新日は進めない(以前と同じ)")
    func reconcileGathersEveryOldPath() throws {
        let library = try InMemoryLibrary(label: "bookmark-reconcile-gather")
        defer { library.close() }
        let current = "/books/now"
        library.bookmarks.addBookmark(bookID: "/books/old-b", pageIndex: 1, pageKey: "/books/old-b/002.jpg", name: "b")
        library.bookmarks.addBookmark(bookID: "/books/old-a", pageIndex: 0, pageKey: "/books/old-a/001.jpg", name: "a")
        let before = try #require(library.bookmarks.bookmarks(forBookID: "/books/old-a").first).updatedAt
        let book = MangaBook(id: current, title: "now", sourceURL: URL(filePath: current, directoryHint: .isDirectory), pages: [])

        let moved = library.bookmarks.reconcileBookIDIfMoved(
            book: book, candidates: ["/books/old-b", "/books/old-a", "/books/none"])

        // 知らせに載せる元のパスは名前の順で最初のもの。
        #expect(moved == "/books/old-a")
        let rows = library.bookmarks.bookmarks(forBookID: current)
        #expect(Set(rows.map(\.name)) == ["a", "b"])
        // フォルダの本のページの鍵も付け替え、更新日は進めない。
        #expect(Set(rows.compactMap(\.pageKey)) == ["\(current)/001.jpg", "\(current)/002.jpg"])
        #expect(rows.first { $0.name == "a" }?.updatedAt == before)
        #expect(library.bookmarks.bookmarks(forBookID: "/books/old-a").isEmpty)
        #expect(library.bookmarks.bookmarks(forBookID: "/books/old-b").isEmpty)

        // 今のパスに行があれば何もしない。
        library.bookmarks.addBookmark(bookID: "/books/old-c", pageIndex: 2, name: "c")
        #expect(library.bookmarks.reconcileBookIDIfMoved(book: book, candidates: ["/books/old-c"]) == nil)
        #expect(library.bookmarks.bookmarks(forBookID: "/books/old-c").map(\.name) == ["c"])
    }

    @Test("取り消せる削除は、渡したものを全部控える(もう無い行は渡した値で。以前と同じ)")
    func deleteRecordingKeepsEveryPassedBookmark() throws {
        let library = try InMemoryLibrary(label: "bookmark-delete-recording")
        defer { library.close() }
        let bookID = "/books/a"
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 0, name: "x")
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 1, name: "y")
        let both = library.bookmarks.bookmarks(forBookID: bookID)
        #expect(both.count == 2)
        // 片方はほかの所で先に消えた。
        let gone = try #require(both.first { $0.name == "y" })
        library.bookmarks.deleteRecording([gone])
        let snapshots = library.bookmarks.deleteRecording(both)
        #expect(snapshots.map(\.name) == both.map(\.name))
        #expect(library.bookmarks.bookmarks(forBookID: bookID).isEmpty)
    }
}
