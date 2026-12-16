import Foundation
import enum QooMetaKit.Confirmation
import struct QooMetaKit.ConfirmedFields
import SwiftData
import Testing

@testable import qooViewer

/// 保存データの行の窓口(`Records`。2026-12-14、DB 操作の共通部品化の段 1 ―― docs/plans/db-commonization-plan-2026-12-14.md
/// 「確かめる項目(段 1)」)。窓口の公開の口はどれもここから呼ぶ。
///
/// 開き直しを通すものはディスク上の使い捨てのストア(`DisposableStore`)で、窓口とコンテナを `do { }` の中で使い切ってから開き直す
/// (保存は実行者で走るので、`do { }` の終わりに `waitForWrites` で済むのを待つ ―― 段 8)。
@MainActor
struct RecordsTests {
    /// 開き直した窓口(前の窓口とコンテナは呼び出し側が手放してあること)。
    private func reopen(_ store: DisposableStore) throws -> (ModelContainer, Records) {
        let container = try store.openCurrent()
        return (container, Records(container: container))
    }

    @Test("書いた行は、閉じて開き直しても残る")
    func writesSurviveReopening() throws {
        let store = try DisposableStore("records-reopen")
        do {
            let (_, records) = try reopen(store)
            var row = ReadingStateRow(bookID: "/books/a", lastPageIndex: 3, lastPageKey: "003.jpg",
                                      displayMode: .single, readingDirection: .leftToRight, scalingMode: .fitWidth)
            row.recordedPageCount = 12
            let id = records.insert(row)
            records.update(ReadingStateRow.self, id: id) {
                $0.lastPageIndex = 7
                $0.isAtLastPage = true
            }
            // 開き直す前に、実行者へ送った保存が済むのを待つ(段 8)。
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let found = try #require(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row)
        #expect(found.lastPageIndex == 7)
        #expect(found.lastPageKey == "003.jpg")
        #expect(found.displayMode == .single)
        #expect(found.readingDirection == .leftToRight)
        #expect(found.scalingMode == .fitWidth)
        #expect(found.recordedPageCount == 12)
        #expect(found.isAtLastPage)
        #expect(records.all(ReadingStateRow.self).count == 1)
    }

    @Test("欄の値で引く索引は、足す・直す(欄の値が変わる)・消すの後も、全部の行を選んだ結果と合う(段 6)")
    func fieldIndexFollowsWrites() throws {
        let library = try InMemoryLibrary(label: "records-field-index")
        defer { library.close() }
        let records = library.records
        func matches(_ inode: Int64?) -> [String] {
            records.rows(ItemRecordRow.self, where: \.inodeNumber, equals: inode).map(\.row.key).sorted()
        }
        func scanned(_ inode: Int64?) -> [String] {
            records.all(ItemRecordRow.self).map(\.row).filter { $0.inodeNumber == inode }.map(\.key).sorted()
        }
        var a = ItemRecordRow(key: "/a", spelling: "/a")
        a.inodeNumber = 1
        var b = ItemRecordRow(key: "/b", spelling: "/b")
        b.inodeNumber = 1
        let ids = records.insert([a, b])
        #expect(matches(1) == ["/a", "/b"])
        // 索引ができた後に足した行・直した行・消した行。
        var c = ItemRecordRow(key: "/c", spelling: "/c")
        c.inodeNumber = 2
        records.insert(c)
        records.update(ItemRecordRow.self, id: ids[0]) { $0.inodeNumber = 2 }
        records.delete([ids[1]])
        for inode: Int64? in [1, 2, nil] { #expect(matches(inode) == scanned(inode)) }
        #expect(matches(2) == ["/a", "/c"])
        #expect(records.rows(ItemRecordRow.self, where: \.key, equals: "/c").map(\.row.spelling) == ["/c"])
    }

    @Test("2 つの書き手が同じ行の別の欄を書くと、両方残る")
    func twoWritersKeepEachOthersFields() throws {
        let store = try DisposableStore("records-two-writers")
        do {
            let (_, records) = try reopen(store)
            let id = records.insert(ReadingStateRow(bookID: "/books/a"))
            // 片方は向きだけ、もう片方は位置だけを直す(ViewerViewModel.persistState の「このウインドウで変えた欄だけ」)。
            records.update(ReadingStateRow.self, id: id) { $0.readingDirection = .leftToRight }
            records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 5 }
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let found = try #require(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row)
        #expect(found.readingDirection == .leftToRight)
        #expect(found.lastPageIndex == 5)
    }

    @Test("本ごとに 1 行の表へ同じ本の行を insert すると、足さずに今の行を書き換えて同じ id を返す(段 R。何行も持つ表は足す)")
    func insertKeepsOneRowPerBook() throws {
        let library = try InMemoryLibrary(label: "records-one-per-book")
        defer { library.close() }
        let first = library.records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 1))
        let second = library.records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 2))
        #expect(second == first)
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/books/a").map(\.row.lastPageIndex) == [2])
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookReadingState>()).map(\.lastPageIndex) } == [2])
        // 本ごとに何行も持つ表(ブックマーク)は足す。
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 1, name: "1"), anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 1, name: "2"), anchors: nil)
        #expect(library.records.rows(BookmarkRow.self, bookID: "/books/a").count == 2)
    }

    @Test("allIfReadable は、読めた表では all と同じ行を返す(空の表も nil ではなく空 ―― 段 3後)")
    func allIfReadableMatchesAllOnReadableTables() throws {
        let library = try InMemoryLibrary(label: "records-all-if-readable")
        defer { library.close() }
        #expect(library.records.allIfReadable(BookLayoutRow.self)?.isEmpty == true)
        library.records.insert(BookLayoutRow(bookID: "/books/a"), anchors: nil)
        library.records.insert(BookLayoutRow(bookID: "/books/b"), anchors: nil)
        let readable = try #require(library.records.allIfReadable(BookLayoutRow.self))
        #expect(readable.map(\.id) == library.records.all(BookLayoutRow.self).map(\.id))
        #expect(readable.map(\.row.bookID) == ["/books/a", "/books/b"])
    }

    @Test("消した行への update は何もしない(id の行が無ければ row は nil)")
    func updateAfterDeleteDoesNothing() throws {
        let library = try InMemoryLibrary(label: "records-deleted")
        defer { library.close() }
        let id = library.records.insert(ReadingStateRow(bookID: "/books/a"))
        library.records.delete([id])
        library.records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 9 }
        #expect(library.records.row(ReadingStateRow.self, id: id) == nil)
        #expect(library.records.all(ReadingStateRow.self).isEmpty)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookReadingState>()).isEmpty })
        // 同じ本の行を作り直しても、古い id は新しい行を指さない。
        let again = library.records.insert(ReadingStateRow(bookID: "/books/a"))
        library.records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 9 }
        #expect(library.records.row(ReadingStateRow.self, id: again)?.lastPageIndex == 0)
    }

    @Test("rekeyBooks はページの鍵も付け替え、移った先に行があれば動かさず、更新日を進めない")
    func rekeyFollowsPlanRules() throws {
        let library = try InMemoryLibrary(label: "records-rekey")
        defer { library.close() }
        var folderBook = ReadingStateRow(bookID: "/x/old", lastPageIndex: 2, lastPageKey: "/x/old/003.jpg")
        folderBook.updatedAt = Date(timeIntervalSince1970: 100)
        library.records.insert(folderBook)
        library.records.insert(ReadingStateRow(bookID: "/x/a.cbz", lastPageIndex: 4))
        library.records.insert(ReadingStateRow(bookID: "/x/b.cbz", lastPageIndex: 6))

        library.records.rekeyBooks(["/x/old": "/y/new", "/x/a.cbz": "/x/b.cbz"], in: [ReadingStateRow.self])

        let moved = try #require(library.records.rows(ReadingStateRow.self, bookID: "/y/new").first?.row)
        #expect(moved.lastPageKey == "/y/new/003.jpg")
        #expect(moved.updatedAt == Date(timeIntervalSince1970: 100))
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/old").isEmpty)
        // 移った先(b)に行があったので a は動かない。
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/a.cbz").first?.row.lastPageIndex == 4)
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/b.cbz").first?.row.lastPageIndex == 6)
        // モデルにも書いてある。
        let stored = try library.storeContext { try $0.fetch(FetchDescriptor<BookReadingState>()).map(\.bookID) }
        #expect(Set(stored) == ["/y/new", "/x/a.cbz", "/x/b.cbz"])
    }

    @Test("rekeyBooks はファイル名から作った題を新しい名前にし、フォルダの本は名前の点の後ろも残し、入れた題は残す(段 7)")
    func rekeyBooksRelocatesDerivedTitles() throws {
        let library = try InMemoryLibrary(label: "records-rekey-title")
        defer { library.close() }
        let group = try #require(library.collections.libraries.first)
        let books: [(String, String)] = [("/x/vol-01.cbz", "vol-01"), ("/x/folder", "folder"), ("/x/kept.cbz", "Imported Title")]
        let pending = books.map {
            CollectionStore.PendingItem(url: URL(filePath: $0.0), bookmarkData: Data(), title: $0.1, identifier: nil)
        }
        let collection = try #require(library.collections.createCollection(name: "c", in: group, items: pending))

        let moved = library.records.rekeyBooks(
            ["/x/vol-01.cbz": "/y/vol-02.cbz", "/x/folder": "/y/series.vol2", "/x/kept.cbz": "/y/renamed.cbz"],
            in: [CollectionItemRow.self], directoryBookIDs: ["/y/series.vol2"]
        )

        #expect(moved.count == 3)
        let titles = Dictionary(uniqueKeysWithValues: library.collections.items(in: collection).map { ($0.bookID, $0.title) })
        #expect(titles == ["/y/vol-02.cbz": "vol-02", "/y/series.vol2": "series.vol2", "/y/renamed.cbz": "Imported Title"])
    }

    @Test("rekeyBooks に表を 2 つ渡すと、移った先にどちらかの表で行があれば、どちらの表も動かさない(段 3a)")
    func rekeyDecidesMovesAcrossTheGivenTables() throws {
        let library = try InMemoryLibrary(label: "records-rekey-union")
        defer { library.close() }
        // a → b: b には読書位置だけがある。a のブックマークも動かない(表ごとに決めると、ブックマークだけ b へ動いていた)。
        library.records.insert(ReadingStateRow(bookID: "/x/a.cbz", lastPageIndex: 4))
        library.records.insert(BookmarkRow(bookID: "/x/a.cbz", pageIndex: 1, name: "a"), anchors: nil)
        library.records.insert(ReadingStateRow(bookID: "/x/b.cbz", lastPageIndex: 6))
        // c → d: d にはどちらの表にも行が無いので、両方動く。
        library.records.insert(ReadingStateRow(bookID: "/x/c.cbz", lastPageIndex: 8))
        library.records.insert(BookmarkRow(bookID: "/x/c.cbz", pageIndex: 2, name: "c"), anchors: nil)

        let moved = library.records.rekeyBooks(["/x/a.cbz": "/x/b.cbz", "/x/c.cbz": "/x/d.cbz"],
                                               in: [ReadingStateRow.self, BookmarkRow.self])
        // 返すのは実際に動かした組だけ(段 4a。付け替えの知らせ・数を決める所が使う)。
        #expect(moved == ["/x/c.cbz": "/x/d.cbz"])

        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/a.cbz").map(\.row.lastPageIndex) == [4])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/a.cbz").map(\.row.name) == ["a"])
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/b.cbz").map(\.row.lastPageIndex) == [6])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/b.cbz").isEmpty)
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/d.cbz").map(\.row.lastPageIndex) == [8])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/d.cbz").map(\.row.name) == ["c"])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/c.cbz").isEmpty)
    }

    @Test("eraseBooks はその本の行をすべて消す")
    func eraseBooksRemovesAllRowsOfThoseBooks() throws {
        let library = try InMemoryLibrary(label: "records-erase")
        defer { library.close() }
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 1, name: "1"), anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 2, name: "2"), anchors: nil)
        library.records.insert(ReadingStateRow(bookID: "/books/a"))
        library.records.insert(ReadingStateRow(bookID: "/books/b"))
        library.records.eraseBooks(["/books/a"], in: [ReadingStateRow.self, BookmarkRow.self])
        #expect(library.records.all(BookmarkRow.self).isEmpty)
        #expect(library.records.all(ReadingStateRow.self).map(\.row.bookID) == ["/books/b"])
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookReadingState>()).map(\.bookID) } == ["/books/b"])
    }

    @Test("知らない生の値(新しい版の読み方向など)は、読み書きで落ちない")
    func unknownRawValuesSurvive() throws {
        let store = try DisposableStore("records-raw")
        do {
            let (_, records) = try reopen(store)
            var row = ReadingStateRow(bookID: "/books/a")
            row.readingDirectionRaw = "futureDirection"
            row.displayModeRaw = "futureMode"
            let id = records.insert(row)
            // ほかの欄を直しても、知らない値はそのまま。
            records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 3 }
            #expect(records.row(ReadingStateRow.self, id: id)?.readingDirection == .rightToLeft)   // 読むところで既定へ落とす
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let found = try #require(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row)
        #expect(found.readingDirectionRaw == "futureDirection")
        #expect(found.displayModeRaw == "futureMode")
        #expect(found.lastPageIndex == 3)
    }

    @Test("窓口が表を読む前にストアにあった行も読む(写しは最初に使うときに全件を 1 度だけ読む)")
    func readsRowsAlreadyInTheStore() throws {
        let store = try DisposableStore("records-preexisting")
        do {
            let container = try store.openCurrent()
            container.mainContext.insert(BookReadingState(bookID: "/books/a", lastPageIndex: 4))
            try container.mainContext.save()
        }
        let (_, records) = try reopen(store)
        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 4)
    }

    @Test("シークレットウインドウで初めて開いた本は、読書位置の行を作らない")
    func privateWindowCreatesNoRow() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let viewer = await harness.open(book, skipsPersistence: true)
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        viewer.closeReadingSync()
        #expect(harness.library.records.all(ReadingStateRow.self).isEmpty)
        #expect(harness.readingState(for: book) == nil)
    }

    // MARK: - ブックマーク(段 2 ―― 計画「確かめる項目(段 2)」)

    @Test("ブックマークの行は、閉じて開き直しても全部の欄が残る(id・作成日・更新日も)")
    func bookmarkRowsSurviveReopening() throws {
        let store = try DisposableStore("records-bookmark-reopen")
        var written = BookmarkRow(bookID: "/books/a", pageIndex: 3, pageKey: "003.jpg", name: "三", isEpubDerived: true)
        written.createdAt = Date(timeIntervalSince1970: 1_000)
        written.updatedAt = Date(timeIntervalSince1970: 2_000)
        do {
            let (_, records) = try reopen(store)
            let id = records.insert(written, anchors: nil)
            records.update(BookmarkRow.self, id: id) { $0.name = "第三話" }
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        var expected = written
        expected.name = "第三話"
        #expect(records.rows(BookmarkRow.self, bookID: "/books/a").map(\.row) == [expected])
    }

    @Test("本ごとに何行もある表では、rows(bookID:) がその本の行を全部、作った順に返す")
    func rowsReturnsEveryRowOfAMultiRowTable() throws {
        let library = try InMemoryLibrary(label: "records-bookmark-rows")
        defer { library.close() }
        for index in [5, 1, 3] {
            library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: index, name: "a\(index)"), anchors: nil)
        }
        library.records.insert(BookmarkRow(bookID: "/books/b", pageIndex: 0, name: "b0"), anchors: nil)
        #expect(library.records.rows(BookmarkRow.self, bookID: "/books/a").map(\.row.name) == ["a5", "a1", "a3"])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/books/b").map(\.row.name) == ["b0"])
        #expect(library.records.all(BookmarkRow.self).count == 4)
    }

    @Test("rekeyBooks はブックマークのページの鍵も付け替え、移った先に行があれば動かさず、更新日を進めない")
    func rekeyMovesBookmarksByThePlanRules() throws {
        let library = try InMemoryLibrary(label: "records-bookmark-rekey")
        defer { library.close() }
        var folderBookmark = BookmarkRow(bookID: "/x/old", pageIndex: 2, pageKey: "/x/old/003.jpg", name: "f")
        folderBookmark.updatedAt = Date(timeIntervalSince1970: 100)
        library.records.insert(folderBookmark, anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/x/old", pageIndex: 4, pageKey: "/x/old/005.jpg", name: "f2"), anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/x/a.cbz", pageIndex: 1, pageKey: "001.jpg", name: "a"), anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/x/b.cbz", pageIndex: 1, pageKey: "001.jpg", name: "b"), anchors: nil)

        library.records.rekeyBooks(["/x/old": "/y/new", "/x/a.cbz": "/x/b.cbz"], in: [BookmarkRow.self])

        let moved = library.records.rows(BookmarkRow.self, bookID: "/y/new").map(\.row)
        #expect(moved.map(\.pageKey) == ["/y/new/003.jpg", "/y/new/005.jpg"])
        #expect(moved.first?.updatedAt == Date(timeIntervalSince1970: 100))
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/old").isEmpty)
        // 移った先(b)に行があったので a は動かない。
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/a.cbz").map(\.row.name) == ["a"])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/b.cbz").map(\.row.name) == ["b"])
    }

    @Test("いくつもの元が同じ行き先へ向かうとき、本ごとに何行も持つ表だけのまとまりは全部を動かし、1 行の表を含むまとまりは名前の順で最初の 1 つだけ(段 R)")
    func rekeyMergesSourcesOnlyForMultiRowTables() throws {
        let library = try InMemoryLibrary(label: "records-rekey-merge")
        defer { library.close() }
        library.records.insert(BookmarkRow(bookID: "/x/old1", pageIndex: 1, pageKey: "/x/old1/001.jpg", name: "1"), anchors: nil)
        library.records.insert(BookmarkRow(bookID: "/x/old2", pageIndex: 2, pageKey: "/x/old2/002.jpg", name: "2"), anchors: nil)
        let moved = library.records.rekeyBooks(["/x/old1": "/y/new", "/x/old2": "/y/new"], in: [BookmarkRow.self])
        #expect(moved == ["/x/old1": "/y/new", "/x/old2": "/y/new"])
        let rows = library.records.rows(BookmarkRow.self, bookID: "/y/new").map(\.row)
        #expect(Set(rows.map(\.name)) == ["1", "2"])
        #expect(Set(rows.compactMap(\.pageKey)) == ["/y/new/001.jpg", "/y/new/002.jpg"])
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/old1").isEmpty)
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/old2").isEmpty)
        // 行き先に行があれば動かさない(ブックマークだけのまとまりでも)。
        library.records.insert(BookmarkRow(bookID: "/x/old3", pageIndex: 3, name: "3"), anchors: nil)
        #expect(library.records.rekeyBooks(["/x/old3": "/y/new"], in: [BookmarkRow.self]).isEmpty)
        #expect(library.records.rows(BookmarkRow.self, bookID: "/x/old3").map(\.row.name) == ["3"])

        // 1 行の表を含むまとまりは、名前の順で最初の 1 つだけ。
        library.records.insert(ReadingStateRow(bookID: "/x/s1", lastPageIndex: 1))
        library.records.insert(ReadingStateRow(bookID: "/x/s2", lastPageIndex: 2))
        let movedStates = library.records.rekeyBooks(["/x/s1": "/y/s", "/x/s2": "/y/s"], in: [ReadingStateRow.self])
        #expect(movedStates == ["/x/s1": "/y/s"])
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/y/s").map(\.row.lastPageIndex) == [1])
        #expect(library.records.rows(ReadingStateRow.self, bookID: "/x/s2").map(\.row.lastPageIndex) == [2])
    }

    @Test("同定の記録の持ち主の表の行を足すと、手がかりが無くても窓口がその表の札で記録を登録する(段 8)")
    func ownedRowsGetTheirOwnerOnInsert() throws {
        let library = try InMemoryLibrary(label: "records-owned-insert")
        defer { library.close() }
        let records = ItemRecords(records: library.records)
        let collectionID = library.records.insert(CollectionRow(name: "S", libraryID: nil))

        library.records.insert(BookLayoutRow(bookID: "/books/layout"), anchors: BookRowAnchors(bookmarkData: Data([0x01])))
        library.records.insert([BookmarkRow(bookID: "/books/mark", pageIndex: 1, name: "1")], anchors: ["/books/mark": BookRowAnchors(bookmarkData: Data([0x02]))])
        // まとめて足す口は、本ごとの手がかりをその本の記録へ入れる(手がかりの無い本は札だけ)。
        let marked = Data([0x07])
        library.records.insert(
            [BookmarkRow(bookID: "/books/batch-a", pageIndex: 1, name: "a"), BookmarkRow(bookID: "/books/batch-b", pageIndex: 1, name: "b")],
            anchors: ["/books/batch-a": BookRowAnchors(bookmarkData: marked)]
        )
        library.records.insert(BookMetadataRow(bookID: "/books/meta"), anchors: BookRowAnchors(bookmarkData: Data([0x03])))
        library.records.insert(
            CollectionItemRow(bookID: "/books/item", title: "item", collectionID: collectionID.value),
            anchors: BookRowAnchors(bookmarkData: Data([0x04]))
        )
        // 持ち主でない表(読書位置)は記録を作らない。
        library.records.insert(ReadingStateRow(bookID: "/books/reading"))

        #expect(records.recordForTesting("/books/layout")?.owners == ",layout,")
        #expect(records.recordForTesting("/books/mark")?.owners == ",bookmark,")
        #expect(records.recordForTesting("/books/meta")?.owners == ",metadata,")
        #expect(records.recordForTesting("/books/item")?.owners == ",collection,")
        #expect(records.recordForTesting("/books/reading") == nil)
        for (key, byte) in [("/books/layout", 0x01), ("/books/mark", 0x02), ("/books/meta", 0x03), ("/books/item", 0x04)] as [(String, UInt8)] {
            #expect(records.recordForTesting(key)?.bookmarkData == Data([byte]), "\(key) の手がかり")
        }
        #expect(records.anchorsNow(for: ["/books/batch-a"])["/books/batch-a"]?.bookmarkData == marked)
        #expect(records.recordForTesting("/books/batch-b")?.owners == ",bookmark,")
        #expect(records.recordForTesting("/books/batch-b")?.bookmarkData == nil)
    }

    @Test("書き込みは、書いた回の終わりに窓口が保存を 1 回送る(呼ぶ側は保存を呼ばない ―― 段 8)")
    func writesAreSavedAtTheEndOfTheTurn() async throws {
        let library = try InMemoryLibrary(label: "records-end-of-turn")
        defer { library.close() }
        _ = library.records.all(ReadingStateRow.self)
        let saves = library.countSaves()
        let id = library.records.insert(ReadingStateRow(bookID: "/books/a"))
        library.records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 3 }
        library.records.delete([library.records.insert(ReadingStateRow(bookID: "/books/b"))])
        // この回の中ではまだ送らない。
        #expect(saves.count == 0)
        #expect(await eventuallyHere { saves.count == 1 })
        #expect(library.records.waitForWrites())
        #expect(saves.count == 1)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookReadingState>()).map(\.lastPageIndex) } == [3])
    }

    @Test("同じ回の何行もの追加は 1 回に保存され、保存するものが無ければもう保存しない")
    func insertsInOneTurnSaveOnce() throws {
        let library = try InMemoryLibrary(label: "records-bookmark-once")
        defer { library.close() }
        // 窓口が表を読み込むときの保存は数えない(数えるのは追加の分だけ)。
        _ = library.records.all(BookmarkRow.self)
        let saves = library.countSaves()
        for index in 0..<20 {
            library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: index, name: "\(index)"), anchors: nil)
        }
        #expect(saves.count == 0)
        // waitForWrites は予約した保存を送ってから待つ。
        #expect(library.records.waitForWrites())
        #expect(saves.count == 1)
        #expect(library.records.waitForWrites())
        #expect(saves.count == 1)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<Bookmark>()).count } == 20)
    }

    @Test("窓口が出さない旧列(bookmarkData・inode など)は、行を書き換えても残る(ItemRecords の移行の元)")
    func legacyBookmarkColumnsSurviveUpdates() throws {
        let store = try DisposableStore("records-bookmark-legacy")
        let legacyData = Data([1, 2, 3])
        do {
            let container = try store.openCurrent()
            let model = Bookmark(bookID: "/books/a", pageIndex: 0, name: "古い")
            model.bookmarkData = legacyData
            model.inodeNumber = 42
            model.volumeDeviceNumber = 7
            container.mainContext.insert(model)
            try container.mainContext.save()
        }
        do {
            let (_, records) = try reopen(store)
            let entry = try #require(records.rows(BookmarkRow.self, bookID: "/books/a").first)
            records.update(BookmarkRow.self, id: entry.id) {
                $0.name = "新しい"
                $0.pageKey = "001.jpg"
            }
            #expect(records.waitForWrites())
        }
        let container = try store.openCurrent()
        let model = try #require(try container.mainContext.fetch(FetchDescriptor<Bookmark>()).first)
        #expect(model.name == "新しい")
        #expect(model.pageKey == "001.jpg")
        #expect(model.bookmarkData == legacyData)
        #expect(model.inodeNumber == 42)
        #expect(model.volumeDeviceNumber == 7)
    }

    @Test("1 万行のブックマークの写しを最初に読む時間(メインで)")
    func firstLoadOfTenThousandBookmarks() async throws {
        let store = try DisposableStore("records-bookmark-10k")
        // 行を作るのはメインの外で(下の `fillOffMain` のコメント)。
        try await Self.fillOffMain(try store.openCurrent()) { context in
            for index in 0..<10_000 {
                context.insert(
                    Bookmark(bookID: "/books/\(index % 500)", pageIndex: index, pageKey: "\(index).jpg", name: "\(index)"))
            }
        }
        let (_, records) = try reopen(store)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = records.rows(BookmarkRow.self, bookID: "/books/0") }
        // 計測値は結果に残す(合否は CI の遅い VM でも越えない上限だけで見る)。
        print("RecordsTests: first load of 10k bookmarks took \(elapsed)")
        #expect(records.all(BookmarkRow.self).count == 10_000)
        #expect(elapsed < .seconds(5))
    }

    @Test("以前は知らせなかった書き込み(鍵の付け替え漏れの直し・開いたときと読み直しの振り直し)の後に知らせが出て、一覧が新しい値になる")
    func previouslySilentBookmarkWritesNotify() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let keys = book.pages.map(\.sortKey)
        // 並んで走るほかのテストの知らせも届くので、自分の本の鍵で見る。
        let notices = NotificationLog(.bookmarksDidChange)

        // 1. 本を開いたときの振り直し(鍵の無い古い行に鍵が入る)。
        harness.library.records.insert(BookmarkRow(bookID: book.id, pageIndex: 4, pageKey: nil, name: "古い"), anchors: nil)
        let viewer = await harness.open(book)
        #expect(await eventuallyHere { notices.bookIDs.contains(book.id) })
        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).first?.pageKey == keys[4])

        // 2. 読み直しの振り直し(手前のページを除外すると番号が詰まる)。
        notices.removeAll()
        harness.library.layouts.setPageLayoutState(for: book, pageKey: keys[1], state: .excluded)
        await viewer.settle()
        #expect(await eventuallyHere { notices.bookIDs.contains(book.id) })
        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).first?.pageIndex == 3)

        // 3. 付け替え漏れの鍵の直し(BookmarkStore.repairStalePageKeys)。古い置き場所のフォルダの鍵を持つ行を、今の鍵へ。
        let staleBookID = "/stale/book"
        harness.library.records.insert(
            BookmarkRow(bookID: staleBookID, pageIndex: 0, pageKey: "/old/place/001.jpg", name: "漏れ"), anchors: nil)
        notices.removeAll()
        harness.library.bookmarks.repairStalePageKeys(forBookID: staleBookID, currentPageKeys: ["\(staleBookID)/001.jpg"])
        #expect(notices.bookIDs.filter { $0 == staleBookID } == [staleBookID])
        #expect(harness.library.bookmarks.bookmarks(forBookID: staleBookID).first?.pageKey == "\(staleBookID)/001.jpg")
    }

    // MARK: - レイアウトの 3 つの表(段 3b)

    @Test("レイアウトの 3 つの表の行は、閉じて開き直しても残る")
    func layoutRowsSurviveReopening() throws {
        let store = try DisposableStore("records-layout-reopen")
        do {
            let (_, records) = try reopen(store)
            var settings = BookLayoutRow(bookID: "/books/a")
            settings.readingDirectionOverride = .leftToRight
            settings.forcedDisplayMode = .single
            settings.pageOrderOverride = ["002.jpg", "001.jpg"]
            settings.didImportSourceLayout = true
            settings.recordedPageCount = 2
            settings.coverPageKey = "001.jpg"
            settings.shelfCoverImageFileName = "cover.jpg"
            settings.coverCropAnchor = .center
            settings.contrastCorrectionEnabled = true
            records.insert(settings, anchors: nil)
            records.insert(PageLayoutRow(bookID: "/books/a", pageKey: "001.jpg", state: .spreadLeft))
            records.insert(PageRotationRow(bookID: "/books/a", pageKey: "002.jpg", rotation: 90))
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let settings = try #require(records.rows(BookLayoutRow.self, bookID: "/books/a").first?.row)
        #expect(settings.readingDirectionOverride == .leftToRight)
        #expect(settings.forcedDisplayMode == .single)
        #expect(settings.pageOrderOverride == ["002.jpg", "001.jpg"])
        #expect(settings.didImportSourceLayout)
        #expect(settings.recordedPageCount == 2)
        #expect(settings.coverPageKey == "001.jpg")
        #expect(settings.shelfCoverImageFileName == "cover.jpg")
        #expect(settings.coverCropAnchor == .center)
        #expect(settings.contrastCorrectionEnabled)
        #expect(records.rows(PageLayoutRow.self, bookID: "/books/a").map(\.row.state) == [.spreadLeft])
        #expect(records.rows(PageRotationRow.self, bookID: "/books/a").map(\.row.rotation) == [90])
    }

    @Test("ページごとに 1 行の表へ同じ本・同じページの行を insert すると、足さずに書き換える(別のページ・別の本は足す。段 R)")
    func insertKeepsOneRowPerPage() throws {
        let library = try InMemoryLibrary(label: "records-one-per-page")
        defer { library.close() }
        let first = library.records.insert(PageLayoutRow(bookID: "/books/a", pageKey: "001.jpg", state: .single))
        let again = library.records.insert(PageLayoutRow(bookID: "/books/a", pageKey: "001.jpg", state: .spreadLeft))
        library.records.insert(PageLayoutRow(bookID: "/books/a", pageKey: "002.jpg", state: .excluded))
        library.records.insert(PageLayoutRow(bookID: "/books/b", pageKey: "001.jpg", state: .single))
        #expect(again == first)
        let shown = library.records.rows(PageLayoutRow.self, bookID: "/books/a").map(\.row)
        #expect(shown.map(\.pageKey) == ["001.jpg", "002.jpg"])
        #expect(shown.first?.state == .spreadLeft)
        #expect(library.records.all(PageLayoutRow.self).count == 3)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<PageLayoutOverride>()).count } == 3)
    }

    @Test("レイアウトの 3 つの表を一緒に付け替えると、ページの鍵(並びを含む)と合成の鍵が新しい本になり、更新日は進まず、行き先に 1 つの表でも行があれば動かさない")
    func rekeyMovesTheThreeLayoutTablesTogether() throws {
        let library = try InMemoryLibrary(label: "records-layout-rekey")
        defer { library.close() }
        let date = Date(timeIntervalSince1970: 100)
        var settings = BookLayoutRow(bookID: "/x/old")
        settings.pageOrderOverride = ["/x/old/002.jpg", "/x/old/001.jpg"]
        settings.coverPageKey = "/x/old/001.jpg"
        settings.shelfCoverPageKey = "/x/old/002.jpg"
        settings.updatedAt = date
        library.records.insert(settings, anchors: nil)
        var page = PageLayoutRow(bookID: "/x/old", pageKey: "/x/old/001.jpg", state: .spreadLeft)
        page.updatedAt = date
        library.records.insert(page)
        var rotation = PageRotationRow(bookID: "/x/old", pageKey: "/x/old/002.jpg", rotation: 90)
        rotation.updatedAt = date
        library.records.insert(rotation)
        // a → b: b には画像の向きの行だけがある。a の本の設定も動かない。
        library.records.insert(BookLayoutRow(bookID: "/x/a.cbz"), anchors: nil)
        library.records.insert(PageRotationRow(bookID: "/x/b.cbz", pageKey: "0001", rotation: 180))

        library.records.rekeyBooks(
            ["/x/old": "/y/new", "/x/a.cbz": "/x/b.cbz"], in: [BookLayoutRow.self, PageLayoutRow.self, PageRotationRow.self])

        let moved = try #require(library.records.rows(BookLayoutRow.self, bookID: "/y/new").first?.row)
        #expect(moved.pageOrderOverride == ["/y/new/002.jpg", "/y/new/001.jpg"])
        #expect(moved.coverPageKey == "/y/new/001.jpg")
        #expect(moved.shelfCoverPageKey == "/y/new/002.jpg")
        #expect(moved.updatedAt == date)
        let movedPage = try #require(library.records.rows(PageLayoutRow.self, bookID: "/y/new").first?.row)
        #expect(movedPage.pageKey == "/y/new/001.jpg")
        #expect(movedPage.updatedAt == date)
        let movedRotation = try #require(library.records.rows(PageRotationRow.self, bookID: "/y/new").first?.row)
        #expect(movedRotation.pageKey == "/y/new/002.jpg")
        #expect(movedRotation.updatedAt == date)
        #expect(library.records.rows(BookLayoutRow.self, bookID: "/x/old").isEmpty)
        // 合成の鍵(デバッグ用の列)も新しい本から書き直してある(保存した値は NUL の手前 ―― 本の鍵 ―― で切れて読める。
        // PageLayoutOverride.compositeKey のコメント)。
        let compositeKey = try #require(try library.storeContext { try $0.fetch(FetchDescriptor<PageLayoutOverride>()).first?.compositeKey })
        #expect(compositeKey.hasPrefix("/y/new"))
        // 行き先(b)に画像の向きの行があったので、a の本の設定は動かない。
        #expect(library.records.rows(BookLayoutRow.self, bookID: "/x/a.cbz").count == 1)
        #expect(library.records.rows(BookLayoutRow.self, bookID: "/x/b.cbz").isEmpty)
    }

    @Test("本の設定の値の型が出さない旧列(bookmarkData・inode など)は、行を書き換えても残る(ItemRecords の移行の元)")
    func legacyLayoutColumnsSurviveUpdates() throws {
        let library = try InMemoryLibrary(label: "records-layout-legacy")
        defer { library.close() }
        try library.storeContext { context in
            let model = BookLayoutSettings(bookID: "/books/a")
            model.bookmarkData = Data([1, 2, 3])
            model.inodeNumber = 42
            model.volumeDeviceNumber = 7
            model.volumeUUID = "volume"
            context.insert(model)
            try context.save()
        }
        // ストアへ直に入れた行を読ませるため、新しい窓口で読む(同じ容れ物の、別の実行者)。
        let records = Records(container: library.container)
        let id = try #require(records.rows(BookLayoutRow.self, bookID: "/books/a").first?.id)
        records.update(BookLayoutRow.self, id: id) { $0.readingDirectionOverride = .leftToRight }
        #expect(records.waitForWrites())
        let stored = try #require(try records.withStoreContextForTesting { context in
            try context.fetch(FetchDescriptor<BookLayoutSettings>()).first.map {
                ($0.readingDirectionOverrideRaw, $0.bookmarkData, $0.inodeNumber, $0.volumeDeviceNumber, $0.volumeUUID)
            }
        })
        #expect(stored.0 == ReadingDirection.leftToRight.rawValue)
        #expect(stored.1 == Data([1, 2, 3]))
        #expect(stored.2 == 42)
        #expect(stored.3 == 7)
        #expect(stored.4 == "volume")
    }

    @Test("ビューアは、ほかの書き手がレイアウトを書いた直後(知らせで読み直す前)に新しい値を読む(持っていた設定を、引く形にした見張り)")
    func viewerReadsLayoutWrittenJustBefore() async throws {
        let harness = try ViewerHarness(label: "records-viewer-layout")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        // 本の設定の行はあるが、見開きの強制は無い。
        harness.library.layouts.setContrastCorrectionEnabled(for: book, true)
        let viewer = await harness.open(book)
        // ほかのウインドウ(編集ウインドウ)が見開きを強制する。ビューアの読み直しは知らせの後のデバウンスで、まだ走っていない。
        harness.library.layouts.setForcedDisplayMode(for: book, viewer.displayMode)
        viewer.toggleDisplayMode()
        // 強制があると読めたので、切り替えた値を強制として書く(古い値を持っていたら書かなかった)。
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: book.id)?.forcedDisplayMode == viewer.displayMode)
        await viewer.settle()
    }

    // MARK: 段 4(メタデータ)

    @Test("メタデータの行は、閉じて開き直しても全部の欄が残る(2 つ目からの値・直した欄・作成日・更新日も)")
    func metadataRowsSurviveReopening() throws {
        let store = try DisposableStore("records-metadata-reopen")
        var written = BookMetadataRow(bookID: "/books/a")
        written.values = BookMetadataValues(title: "題", authors: ["著者1", "著者2"], genre: "ジャンル", event: "催し",
                                            source: "元", info: "情報", series: "シリーズ", volume: "3", volumeSort: 3.5,
                                            moreValues: ["source": ["元2"]])
        written.fieldsVersion = BookMetadataRow.currentFieldsVersion
        written.apply(BookMetadataRowState(isLocked: false,
                                           edits: Confirmation.series(name: "直したシリーズ", volume: "2", fields: ConfirmedFields([.title: ["直した題"]])),
                                           ruleSet: "doujinshi"))
        written.didImportSourceMetadata = true
        written.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        written.updatedAt = Date(timeIntervalSince1970: 1_700_100_000)
        do {
            let (_, records) = try reopen(store)
            records.insert(written, anchors: nil)
            #expect(records.waitForWrites())
        }
        let (_, records) = try reopen(store)
        let found = try #require(records.rows(BookMetadataRow.self, bookID: "/books/a").first?.row)
        #expect(found == written)
        #expect(found.values.moreValues == ["source": ["元2"]])
        #expect(!found.isParsedOnly)
    }

    @Test("メタデータの値の型が書かない旧列(bookmarkData・inode など)は、行を書き換えても残り、移行の旧列の口で読める(段 6)")
    func legacyMetadataColumnsSurviveUpdates() throws {
        let library = try InMemoryLibrary(label: "records-metadata-legacy")
        defer { library.close() }
        try library.storeContext { context in
            let model = BookMetadata(bookID: "/books/a", title: "古い")
            model.bookmarkData = Data([1, 2, 3])
            model.inodeNumber = 42
            model.volumeDeviceNumber = 7
            model.volumeUUID = "volume"
            context.insert(model)
            try context.save()
        }
        // ストアへ直に入れた行を読ませるため、新しい窓口で読む(同じ容れ物の、別の実行者)。
        let records = Records(container: library.container)
        let entry = try #require(records.rows(BookMetadataRow.self, bookID: "/books/a").first)
        records.update(BookMetadataRow.self, id: entry.id) { $0.title = "新しい" }
        #expect(records.waitForWrites())
        let stored = try #require(try records.withStoreContextForTesting { context in
            try context.fetch(FetchDescriptor<BookMetadata>()).first.map {
                ($0.title, $0.bookmarkData, $0.inodeNumber, $0.volumeDeviceNumber, $0.volumeUUID)
            }
        })
        #expect(stored.0 == "新しい")
        #expect(stored.1 == Data([1, 2, 3]))
        #expect(stored.2 == 42)
        #expect(stored.3 == 7)
        #expect(stored.4 == "volume")
        let legacy = try #require(records.legacyAnchors(of: BookMetadataRow.self).first)
        #expect(legacy.bookID == "/books/a")
        #expect(legacy.identifier == FileNodeIdentifier(inodeNumber: 42, volumeDeviceNumber: 7, volumeUUID: "volume"))
        #expect(legacy.bookmarkData == Data([1, 2, 3]))
    }

    @Test("付け替えの行き先にファイル名の読みだけの行しか無く、元に譲らない行があれば、行き先の行を消して付け替える(段 4。それ以外は動かさない)")
    func rekeyReplacesRowsThatYield() throws {
        let library = try InMemoryLibrary(label: "records-metadata-yield")
        defer { library.close() }
        let records = library.records
        func row(_ bookID: String, title: String, locked: Bool) -> BookMetadataRow {
            var row = BookMetadataRow(bookID: bookID)
            row.title = title
            row.isLocked = locked
            return row
        }
        // 1. 元はロックした行、行き先は読みだけの行 → 行き先の行を消して付け替える。
        records.insert(row("/books/a", title: "直した題", locked: true), anchors: nil)
        records.insert(row("/books/b", title: "読んだ題", locked: false), anchors: nil)
        // 2. 元も読みだけの行 → 動かさない(行き先の行が残る)。
        records.insert(row("/books/c", title: "読んだ題 c", locked: false), anchors: nil)
        records.insert(row("/books/d", title: "読んだ題 d", locked: false), anchors: nil)
        // 3. 行き先がロックした行 → 動かさない。
        records.insert(row("/books/e", title: "直した題 e", locked: true), anchors: nil)
        records.insert(row("/books/f", title: "直した題 f", locked: true), anchors: nil)
        let moved = records.rekeyBooks(["/books/a": "/books/b", "/books/c": "/books/d", "/books/e": "/books/f"],
                                       in: [BookMetadataRow.self])
        #expect(moved == ["/books/a": "/books/b"])
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/a").isEmpty)
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/b").map(\.row.title) == ["直した題"])
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/c").map(\.row.title) == ["読んだ題 c"])
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/d").map(\.row.title) == ["読んだ題 d"])
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/e").map(\.row.title) == ["直した題 e"])
        #expect(records.rows(BookMetadataRow.self, bookID: "/books/f").map(\.row.title) == ["直した題 f"])
        // 消した行はストアからも消えている(保存済み)。
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookMetadata>()).count } == 5)
    }

    @Test("メタデータのストアの upsertAll は、500 件を 1 回の保存で書く")
    func metadataUpsertAllSavesOnce() throws {
        let library = try InMemoryLibrary(label: "records-metadata-batch")
        defer { library.close() }
        // 窓口が表を読み込むときの保存は数えない。
        _ = library.records.all(BookMetadataRow.self)
        let saves = library.countSaves()
        let entries = (0..<500).map {
            BookMetadataStore.BatchEntry(bookID: "/books/\($0)", values: BookMetadataValues(title: "\($0)"), anchors: nil,
                                         fieldsVersion: BookMetadataRow.currentFieldsVersion, state: nil)
        }
        #expect(library.metadata.upsertAll(entries) == 500)
        // 保存は実行者で走る(段 8)。済むのを待ってから数える(待つ口は残った変更が無ければ保存しない)。
        #expect(library.records.waitForWrites())
        #expect(saves.count == 1)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookMetadata>()).count } == 500)
    }

    @Test("5 万行のメタデータ: 窓口の写しを最初に読む時間を、以前の init の読み(全件を取って本の鍵だけ読む)と並べる")
    func firstLoadOfFiftyThousandMetadataRows() async throws {
        let store = try DisposableStore("records-metadata-50k")
        // 行を作るのはメインの外で(下の `fillOffMain` のコメント)。
        try await Self.fillOffMain(try store.openCurrent()) { context in
            for index in 0..<50_000 {
                let model = BookMetadata(bookID: "/books/\(index)", title: "題 \(index)")
                model.author = "著者 \(index % 300)"
                model.series = "シリーズ \(index % 2000)"
                model.seriesIndex = "\(index % 30)"
                context.insert(model)
            }
        }
        let clock = ContinuousClock()
        // 以前の起動(段 4 の前)を同じ順でなぞる: init(全件を取り、本の鍵と更新日で選んだ辞書を作る)→ 刈り込み(選んだ行の 4 列を読む)。
        let before: Duration
        let beforePrune: Duration
        let beforeRecords: Duration
        do {
            let container = try store.openCurrent()
            var byBookID: [String: BookMetadata] = [:]
            before = try clock.measure {
                for model in try container.mainContext.fetch(FetchDescriptor<BookMetadata>()) {
                    if let chosen = byBookID[model.bookID], chosen.updatedAt >= model.updatedAt { continue }
                    byBookID[model.bookID] = model
                }
            }
            beforePrune = clock.measure {
                _ = byBookID.values.filter { !$0.isLocked && $0.editsData == nil && $0.ruleSet == nil && !$0.didImportSourceMetadata }
            }
            // その後のメタデータ生成の 1 回目の `allRecords()`(以前は選んだ行の欄をここで読んでいた。値の型を経るので列は少し多めに読む)。
            beforeRecords = clock.measure {
                _ = Dictionary(uniqueKeysWithValues: byBookID.map { ($0.key, BookMetadataRow(model: $0.value).record) })
            }
        }
        // 段 4 の init: 窓口の写しを作って本の鍵を集める。
        let container = try store.openCurrent()
        let records = Records(container: container)
        let after = clock.measure {
            _ = BookMetadataStore(rows: records)
        }
        let metadata = BookMetadataStore(rows: records)
        // 起動のすぐ後に同じ流れで呼ばれる刈り込み(以前はここで全行の欄を初めて読んでいた。段 4 からは写しを読むだけ)。
        let prune = clock.measure { _ = metadata.pruneParsedOnlyRows(keeping: [], keepingFolders: []) }
        let records50k = clock.measure { _ = metadata.allRecords() }
        print("RecordsTests: 50k metadata rows — first allRecords(): before \(beforeRecords), stage 4 \(records50k); "
              + "launch total: before \(before + beforePrune + beforeRecords), stage 4 \(after + prune + records50k)")
        // 計測値は結果に残す(合否は CI の遅い VM でも越えない上限だけで見る。手元の比較は計画の「段 4 の中身」)。
        print("RecordsTests: 50k metadata rows — before: init \(before) + prune \(beforePrune) = \(before + beforePrune); "
              + "stage 4: init \(after) + prune \(prune) = \(after + prune)")
        #expect(after < .seconds(15))
    }

    /// 計測の前に何万行も作って保存するのは、メインの外の自分のコンテキストで行う(2026-12-16)。以前はメインのコンテキストで作り、
    /// CI ではメインを 36〜54 秒ふさいだ ―― その間、並んで走るほかのテストの `eventuallyHere` が期限を越え、ふさがりが解けた直後の
    /// 1 回の確かめで落ちた(run 49674288585 の HomeInspectorTagsModelTests、49681303728 の RecordsTests)。量るのは作った後の読みだけ。
    @concurrent
    nonisolated private static func fillOffMain(_ container: ModelContainer, _ fill: @Sendable (ModelContext) -> Void) async throws {
        let context = ModelContext(container)
        fill(context)
        try context.save()
    }
}

/// 届いた知らせを控える(メインで受ける。並んで走るほかのテストの知らせも届くので、受け手は自分の本の鍵で見る)。
final class NotificationLog {
    private(set) var count = 0
    private(set) var bookIDs: [String] = []
    private var token: NSObjectProtocol?

    init(_ name: Notification.Name, object: AnyObject? = nil) {
        token = NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] note in
            let bookID = note.userInfo?["bookID"] as? String
            MainActor.assumeIsolated {
                self?.count += 1
                if let bookID { self?.bookIDs.append(bookID) }
            }
        }
    }

    func removeAll() {
        count = 0
        bookIDs = []
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}
