import Foundation
import Testing

@testable import qooViewer

/// 中の章(書庫・子フォルダ・PDF・EPUB)のどれかを読めなかった本(`MangaBook.isIncomplete`。2026-12-29)。読めた分のページで開くが、
/// 「無いページ」とは扱わない。
@MainActor
struct IncompleteBookTests {
    enum Part: CaseIterable { case subfolder, archive, pdf, epub, nestedArchive }

    private static func chapter(_ number: Int) throws -> Data {
        var builder = ZipFixtureBuilder()
        for page in 1...2 { builder.add("00\(page).png", PageImageFactory.png(number: UInt8(number * 10 + page))) }
        let temporary = try TemporaryDirectory("incomplete-chapter")
        try builder.write(to: temporary.file("chapter.cbz"))
        return try Data(contentsOf: temporary.file("chapter.cbz"))
    }

    /// 2 ページの章 `ch1` と、読めない `part` を持つ本。
    private func makeBook(_ part: Part, in temporary: TemporaryDirectory) throws -> URL {
        if part == .nestedArchive {
            var builder = ZipFixtureBuilder()
            builder.add("ch1.cbz", try Self.chapter(1))
            builder.add("ch2.cbz", Data("broken".utf8))
            let book = temporary.file("book.cbz")
            try builder.write(to: book)
            return book
        }
        let book = try temporary.directory("book")
        try Self.chapter(1).write(to: book.appendingPathComponent("ch1.cbz"))
        switch part {
        case .subfolder:
            let folder = book.appendingPathComponent("ch2")
            try FixtureFolder.make(at: folder, pages: [.init("001.png", number: 21)])
            chmod(folder.path, 0)
        case .archive: try Data("broken".utf8).write(to: book.appendingPathComponent("ch2.cbz"))
        case .pdf: try Data("broken".utf8).write(to: book.appendingPathComponent("ch2.pdf"))
        case .epub: try Data("broken".utf8).write(to: book.appendingPathComponent("ch2.epub"))
        case .nestedArchive: break
        }
        return book
    }

    private func unlock(_ book: URL) { chmod(book.appendingPathComponent("ch2").path, 0o755) }

    @Test("読めない章のある本は、読めたページだけで開き、欠けていると分かる", arguments: Part.allCases)
    func theLoaderTellsWhatItSkipped(_ part: Part) async throws {
        let temporary = try TemporaryDirectory("incomplete-load")
        let url = try makeBook(part, in: temporary)
        defer { unlock(url) }
        let book = try await FixtureBook.load(url)
        #expect(book.pages.count == 2)
        #expect(book.isIncomplete)
    }

    @Test("全部読めた本は欠けていない")
    func aWholeBookIsNotIncomplete() async throws {
        let temporary = try TemporaryDirectory("incomplete-none")
        let url = try temporary.directory("book")
        try Self.chapter(1).write(to: url.appendingPathComponent("ch1.cbz"))
        try FixtureFolder.make(at: url.appendingPathComponent("ch2"), pages: [.init("001.png", number: 21)])
        let book = try await FixtureBook.load(url)
        #expect(book.pages.count == 3 && !book.isIncomplete)
    }

    @Test("欠けた一覧は控えない(読めるようになったら全部のページで開く)")
    func anIncompletePageListIsNotCached() async throws {
        let temporary = try TemporaryDirectory("incomplete-cache")
        let caches = BookDiskCaches(folder: DocumentFolder(testRoot: temporary.file("caches")))
        let url = try makeBook(.nestedArchive, in: temporary)
        let stored = OneShotSignal()
        let book = try await BookLoader.load(from: url, caches: caches, onPageListStored: { stored.fire() })
        #expect(book.isIncomplete)
        // 欠けていない本は控える(控えの経路が働いていることの対照)。
        var builder = ZipFixtureBuilder()
        builder.add("ch1.cbz", try Self.chapter(1))
        let whole = temporary.file("whole.cbz")
        try builder.write(to: whole)
        _ = try await BookLoader.load(from: whole, caches: caches, onPageListStored: { stored.fire() })
        _ = await stored.wait()
        #expect(await caches.pageLists.pageList(forBookID: whole.path) != nil)
        #expect(await caches.pageLists.pageList(forBookID: url.path) == nil)
    }

    @Test("章が一時的に読めない間に開いても、ブックマークと読書位置は残る", arguments: [Part.subfolder, .archive])
    func openingAnIncompleteBookKeepsItsRecords(_ part: Part) async throws {
        let harness = try ViewerHarness(label: "incomplete-viewer")
        defer { harness.close() }
        let url = try harness.temporary.directory("book")
        let second = url.appendingPathComponent(part == .archive ? "ch2.cbz" : "ch2")
        try Self.chapter(1).write(to: url.appendingPathComponent("ch1.cbz"))
        if part == .archive {
            try Self.chapter(2).write(to: second)
        } else {
            try FixtureFolder.make(at: second, pages: [.init("001.png", number: 21), .init("002.png", number: 22)])
        }
        let book = try await FixtureBook.load(url)
        let key = try #require(book.pages.last?.sortKey)
        let first = await harness.open(book)
        first.jump(toPageIndex: 3)
        await first.settle()
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 3, pageKey: key, name: "mark"))
        first.releaseResources()
        let position = try #require(harness.readingState(for: book)?.lastPageKey)

        chmod(second.path, 0)
        let short = try await FixtureBook.load(url)
        #expect(short.isIncomplete && short.pages.count == 2)
        await harness.open(short).releaseResources()
        chmod(second.path, 0o755)

        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).map(\.pageKey) == [key])
        #expect(harness.readingState(for: book)?.lastPageKey == position)
        let again = await harness.open(try await FixtureBook.load(url))
        #expect(again.pageKey(at: again.currentIndex) == position)
    }

    @Test("欠けた本は書き出さずに失敗にする", arguments: Part.allCases)
    func anIncompleteBookIsNotExported(_ part: Part) async throws {
        let library = try InMemoryLibrary(label: "incomplete-export")
        defer { library.close() }
        let temporary = try TemporaryDirectory("incomplete-export")
        let url = try makeBook(part, in: temporary)
        defer { unlock(url) }
        let output = try temporary.directory("out")
        let model = BookExportViewModel(
            format: .cbz, bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            preferences: PreferencesSuite(label: "incomplete-export").makePreferences(), loadsEligibleRows: false)
        model.fileOperations = FileItems()
        model.usesPageListCache = false
        let failure = await model.exportOpenBook(
            MangaBook(id: url.path, title: "book", sourceURL: url, pages: []), displayState: nil, to: output)
        #expect(failure == BookExportError.bookIncomplete.localizedDescription)
        #expect(model.successCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    @Test("欠けた本を開くと、画面に知らせが出る")
    func openingAnIncompleteBookTellsTheUser() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        try await window.open(try makeBook(.nestedArchive, in: window.app.temporary))
        try await window.waitForTexts("Some of the files or folders in this book couldn't be read, so their pages aren't shown.")
    }

    @Test("保存データの読み込み: 欠けた本では、読めなかったページのブックマークも残る")
    func importingKeepsBookmarksOfUnreadPages() async throws {
        let library = try InMemoryLibrary(label: "incomplete-import")
        defer { library.close() }
        let temporary = try TemporaryDirectory("incomplete-import")
        let url = try makeBook(.archive, in: temporary)
        let key = url.appendingPathComponent("ch2.cbz/001.png").path
        _ = await library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(
                bookID: url.path, bookmarks: [ExportedBookmark(page: key, name: "mark")])]),
            policies: .all(.overwrite))
        #expect(library.bookmarks.bookmarks(forBookID: url.path).map(\.pageKey) == [key])
    }

    @Test("書庫・PDF という名のフォルダの本は、ファイルとして扱わない", arguments: ["book.zip", "book.pdf", "book.epub"])
    func aFolderNamedLikeAFileIsAFolder(name: String) async throws {
        let harness = try ViewerHarness(label: "folder-name")
        defer { harness.close() }
        let book = try await harness.makeBook(named: name, pageCount: 2)
        #expect(book.sourceFileName == nil)
        let source = try await ExportSource.zip(pages: 1, label: "folder-name-zip")
        #expect(source.book.sourceFileName == source.book.sourceURL.lastPathComponent)
    }
}
