import Foundation
import Testing

@testable import qooViewer

/// 本を開いたときにメインの外で求めた事実(`MangaBook.sourceFacts`)が、書き込み側まで届くこと(2026-10-11 の規約監査)。
///
/// 事実には**本物と取り違えようのない値**(番兵)を入れる。書き込み側がその場で元ファイルへ問い合わせ直していれば、行には
/// 本物の iノード・ブックマークが入り、番兵は残らない ―― 「メインで問い合わせていない」ことを値で確かめる。
@MainActor
struct BookSourceFactsTests {
    private static let sentinelIdentifier = FileNodeIdentifier(inodeNumber: 424_242, volumeDeviceNumber: 7, volumeUUID: "SENTINEL")
    private static let sentinelBookmark = Data("sentinel-bookmark".utf8)
    private static let sentinelDate = Date(timeIntervalSinceReferenceDate: 12_345)

    private static func withSentinelFacts(_ book: MangaBook) -> MangaBook {
        var book = book
        book.sourceFacts = BookSourceFacts(
            fileNodeIdentifier: sentinelIdentifier, isDirectory: true,
            modificationDate: sentinelDate, fileSize: nil, bookmarkData: sentinelBookmark
        )
        return book
    }

    @Test("事実を持たない本では、行に添えるブックマークを作らない(メインでファイルに触らない。計画 fs-commonization の表 2 の 16)")
    func aBookWithoutFactsRecordsNoBookmark() throws {
        let temporary = try TemporaryDirectory("source-facts-none")
        let folder = try temporary.directory("book")
        // 実在するフォルダ(以前はここでブックマークを作れた)。
        let book = MangaBook(id: folder.path, title: "book", sourceURL: folder, pages: [], pageOrderSource: .fileName)
        #expect(book.sourceFacts == nil)
        #expect(book.recordBookmarkData == nil)
        #expect(book.recordAnchors.bookmarkData == nil)
        #expect(BookRowAnchors.isIncomplete(book.recordAnchors))
    }

    @Test("事実を持たない本は、行に添えるファイル識別子も作らない(計画 fs-commonization の表 2 の 19。以前はメインで stat していた)")
    func aBookWithoutFactsRecordsNoIdentifier() throws {
        let temporary = try TemporaryDirectory("source-facts-no-identifier")
        let folder = try temporary.directory("book")
        // 実在するフォルダ(以前はここで識別子を読めた)。
        #expect(FileNodeIdentifier.current(for: folder) != nil, "前提: 読めば識別子がある")
        let book = MangaBook(id: folder.path, title: "book", sourceURL: folder, pages: [], pageOrderSource: .fileName)
        #expect(book.recordFileNodeIdentifier == nil)
        #expect(book.recordAnchors.fileNodeIdentifier == nil)
        #expect(BookRowAnchors.isIncomplete(book.recordAnchors))
    }

    @Test("ビューアの本は事実を持ったまま(並べ替え・除外を当てて本を組み直しても落とさない)")
    func theViewerKeepsTheFacts() async throws {
        let harness = try ViewerHarness(label: "source-facts-viewer")
        defer { harness.close() }
        let book = Self.withSentinelFacts(try await harness.makeBook(pageCount: 3))
        // レイアウトの行がある本にする(ビューアは本を組み直す ―― ViewerViewModel.prepareBook)。
        harness.library.layouts.setPageLayoutState(for: book, pageKey: book.pages[1].sortKey, state: .excluded)

        let viewer = await harness.open(book)

        #expect(viewer.book.sourceFacts?.fileNodeIdentifier == Self.sentinelIdentifier)
    }

    @Test("ブックマークの行・レイアウトの行は、事実の識別子・ブックマーク・指紋で作る")
    func rowsAreBuiltFromTheFacts() async throws {
        let harness = try ViewerHarness(label: "source-facts-rows")
        defer { harness.close() }
        let book = Self.withSentinelFacts(try await harness.makeBook(pageCount: 3))
        let viewer = await harness.open(book)

        #expect(viewer.addBookmark(atIndex: 1))
        #expect(harness.bookmarks(for: book).count == 1)
        // 識別子とブックマークは項目ごとの記録(窓口 C)に入る。
        let records = harness.library.layouts.records
        let afterBookmark = try #require(records.anchorsNow(for: [book.id])[book.id])
        #expect(afterBookmark.fileNodeIdentifier == Self.sentinelIdentifier)
        #expect(afterBookmark.bookmarkData == Self.sentinelBookmark)

        harness.library.layouts.setReadingDirectionOverride(for: viewer.book, .leftToRight)
        let settings = try #require(harness.library.layouts.bookLayoutSettings(forBookID: book.id))
        #expect(settings.recordedSourceModificationDate == Self.sentinelDate)
        let afterLayout = try #require(records.anchorsNow(for: [book.id])[book.id])
        #expect(afterLayout.fileNodeIdentifier == Self.sentinelIdentifier)
        #expect(afterLayout.bookmarkData == Self.sentinelBookmark)
    }

    @Test("指紋は事実の更新日時・大きさ・フォルダかを使う")
    func theFingerprintComesFromTheFacts() async throws {
        let harness = try ViewerHarness(label: "source-facts-fingerprint")
        defer { harness.close() }
        let book = Self.withSentinelFacts(try await harness.makeBook(pageCount: 2))

        let snapshot = try #require(ContentFingerprint.current(for: book))

        #expect(snapshot.modificationDate == Self.sentinelDate)
        #expect(snapshot.isDirectory)
        #expect(snapshot.pageCount == 2)
    }

    @Test("本を開かずに作る行(カバーの指定)は、渡した手がかりで作る")
    func bookLessRowsUseTheGivenAnchors() throws {
        let library = try InMemoryLibrary(label: "source-facts-anchors")
        defer { library.close() }
        let anchors = BookRowAnchors(fileNodeIdentifier: Self.sentinelIdentifier, bookmarkData: Self.sentinelBookmark)

        library.layouts.setCoverCropAnchor(forBookID: "/nowhere/anchored.cbz", anchors: anchors, anchor: .center)

        #expect(library.layouts.bookLayoutSettings(forBookID: "/nowhere/anchored.cbz") != nil)
        let recorded = try #require(library.layouts.records.anchorsNow(for: ["/nowhere/anchored.cbz"])["/nowhere/anchored.cbz"])
        #expect(recorded.fileNodeIdentifier == Self.sentinelIdentifier)
        #expect(recorded.bookmarkData == Self.sentinelBookmark)
    }
}
