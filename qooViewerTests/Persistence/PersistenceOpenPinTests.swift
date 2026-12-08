import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 本を開いたとき(仕様の表 B の E1a〜E1c)の、今のテストに無かったマスを固める(段 0、2026-12-07 ―― docs/plans/db-access-plan-2026-12-07.md
/// §4 の段 0)。段 2〜4 で読書位置・ブックマーク・付け替えを窓口へ移した後も、同じ結果になることをこのテストで確かめる。
@MainActor
struct PersistenceOpenPinTests {
    @Test("中身が差し替わった本を開くと、鍵の無いブックマークだけを消して .bookmarksDidChange を出し、メタデータ・コレクションの登録・同定の記録は変えない(B:E1c の S2・S8・S9・S10)")
    func openingAReplacedBookTouchesOnlyBookmarksAndReadingState() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.preferences.reopenBehavior = .resume
        let book = try await harness.makeBook(pageCount: 6)
        let first = await harness.open(book)
        first.jump(toPageIndex: 3)
        #expect(first.addBookmark())
        await first.settle()
        _ = harness.library.metadata.upsert(bookID: book.id, author: "架空の作者", title: "架空の題", series: "", seriesIndex: "")
        let group = try #require(harness.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book.sourceURL))
        let collection = try #require(harness.library.collections.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending]))
        harness.library.fileRecords.register(
            FileRegistration.Facts(path: book.id, isDirectory: true, bookmark: nil, node: nil))
        // 窓口は値の写しを返すので、同じ行かは保存先から行を引いて比べる(2026-12-08、段 5f)。
        let recordBefore = try #require(try harness.library.context.fileRecordRowIDForTesting(path: book.id))
        first.releaseResources()

        var changedBookIDs: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: .bookmarksDidChange, object: nil, queue: nil) { note in
            let id = note.userInfo?["bookID"] as? String
            MainActor.assumeIsolated { if let id { changedBookIDs.append(id) } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        // ブックマークを付けた 4 ページ目を消す(ページ数が変わる = 中身が差し替わった)。
        try FileManager.default.removeItem(at: book.sourceURL.appendingPathComponent("p04.png"))
        let reopened = await harness.open(try await harness.reloadBook())

        #expect(reopened.bookmarks.isEmpty)
        #expect(await eventuallyHere { changedBookIDs.contains(book.id) })
        #expect(harness.library.metadata.record(forBookID: book.id)?.values.title == "架空の題")
        #expect(harness.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [book.id])
        #expect(try harness.library.context.fileRecordRowIDForTesting(path: book.id) == recordBefore)
    }

    // MARK: - 本を開く手順(AppState)

    private struct OpenEnvironment {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let recentFiles: RecentFilesStore
        let temporary: TemporaryDirectory

        init(_ label: String) throws {
            library = try InMemoryLibrary(label: label)
            suite = PreferencesSuite(label: label)
            preferences = suite.makePreferences()
            recentFiles = RecentFilesStore(defaults: suite.defaults)
            temporary = try TemporaryDirectory(label)
        }

        func close() { library.close() }

        func makeAppState(isPrivate: Bool) -> AppState {
            let state = AppState(isPrivateWindow: isPrivate, usesPageListCache: false)
            state.preferences = preferences
            state.bookmarkStore = library.bookmarks
            state.layoutStore = library.layouts
            state.metadataStore = library.metadata
        state.readingStates = library.readingStates
        state.bookSavedData = library.savedData
            state.collectionStore = library.collections
            state.recentFiles = recentFiles
            return state
        }

        func makeBook(_ name: String) throws -> URL {
            let directory = temporary.file(name)
            try FixtureFolder.make(at: directory, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2)])
            return directory
        }
    }

    @Test("シークレットウインドウで開いた本は、同定の記録に登録しない(通常の窓では登録する ―― B:E1a の S10)")
    func aPrivateWindowRegistersNothing() async throws {
        let env = try OpenEnvironment("pin-open-private")
        defer { env.close() }
        let book = try env.makeBook("book")

        let privateState = env.makeAppState(isPrivate: true)
        privateState.open(request: BookOpenRequest(book))
        await privateState.openTask?.value
        #expect(privateState.currentBook?.id == book.path)
        #expect(env.library.fileRecords.allPaths.isEmpty)

        let normal = env.makeAppState(isPrivate: false)
        normal.open(request: BookOpenRequest(book))
        await normal.openTask?.value
        #expect(env.library.fileRecords.record(forPath: book.path) != nil)
    }

    @Test("知っている本を開くと、記録の欠けている番号とブックマークを補う(B:E1b の S10)")
    func reopeningAKnownBookBackfillsTheRecord() async throws {
        let env = try OpenEnvironment("pin-open-backfill")
        defer { env.close() }
        let book = try env.makeBook("book")
        // パスだけの記録(以前の版の設定・読み込みで作られた形)。
        env.library.fileRecords.register(FileRegistration.Facts(path: book.path, isDirectory: true, bookmark: nil, node: nil))
        #expect(env.library.fileRecords.probe(forPath: book.path)?.bookmark == nil)

        let state = env.makeAppState(isPrivate: false)
        state.open(request: BookOpenRequest(book))
        await state.openTask?.value

        let probe = try #require(env.library.fileRecords.probe(forPath: book.path))
        #expect(probe.bookmark != nil)
        #expect(env.library.fileRecords.node(forPath: book.path) != nil)
    }

    // MARK: - ファイルが持つ目次・書誌・向きの取り込み(E1a・E1b の S2・S3〜S7・S8)

    private func makeEPUB(_ harness: ViewerHarness, named name: String, direction: String? = nil) async throws -> MangaBook {
        var builder = EpubFixtureBuilder.pages(4)
        builder.title = "架空の題"
        builder.author = "架空の作者"
        builder.pageProgressionDirection = direction
        let url = harness.temporary.file(name)
        try builder.write(to: url)
        return try await FixtureBook.load(url)
    }

    @Test("初めて開く EPUB は、目次をブックマークに、書誌をメタデータに、向きをレイアウトに取り込む(B:E1a の S2・S3〜S7・S8)")
    func aFirstOpenImportsTheFilesTocMetadataAndDirection() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await makeEPUB(harness, named: "book.epub", direction: "rtl")

        let viewer = await harness.open(book)
        await viewer.settle()

        #expect(Set(harness.library.bookmarks.bookmarks(forBookID: book.id).map(\.name)) == ["第1章", "1.1 節", "第2章"])
        #expect(harness.library.metadata.record(forBookID: book.id)?.values.title == "架空の題")
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == .rightToLeft)
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: book.id)?.didImportSourceLayout == true)
    }

    @Test("ブックマークのある本には目次を取り込まず、ロックした行のメタデータは書き換えない(B:E1a・E1b の S2・S8)")
    func existingBookmarksAndLockedRowsAreLeftAlone() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await makeEPUB(harness, named: "known.epub")
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 2, name: "自分で付けた"))
        harness.library.metadata.upsertAll([.init(bookID: book.id, values: BookMetadataValues(title: "ロックした題"), state: .locked)])

        let viewer = await harness.open(book)
        await viewer.settle()

        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).map(\.name) == ["自分で付けた"])
        #expect(harness.library.metadata.record(forBookID: book.id)?.values.title == "ロックした題")
    }

    @Test("ComicInfo の向きは、利用者が向きを変えていなければ開いたときに取り込む(B:E1a の S3〜S7)")
    func comicInfoDirectionIsImportedWhenUntouched() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let pagesFolder = harness.temporary.file("pages")
        try FixtureFolder.make(at: pagesFolder, pages: (1...4).map { FixtureFolder.Page(String(format: "p%02d.png", $0), number: UInt8($0)) })
        var builder = ZipFixtureBuilder()
        for index in 1...4 {
            let name = String(format: "p%02d.png", index)
            builder.add(name, try Data(contentsOf: pagesFolder.appendingPathComponent(name)), stored: true)
        }
        builder.add("ComicInfo.xml", text: "<?xml version=\"1.0\"?><ComicInfo><Manga>YesAndRightToLeft</Manga></ComicInfo>")
        let url = harness.temporary.file("book.cbz")
        try builder.write(to: url)
        let book = try await FixtureBook.load(url)
        harness.preferences.defaultReadingDirectionSetting = .leftToRight

        let viewer = await harness.open(book)
        await viewer.settle()

        #expect(viewer.readingDirection == .rightToLeft)
    }

    @Test("初めて開く PDF は、アウトラインをブックマークに取り込む(B:E1a の S2)")
    func aFirstOpenImportsThePDFOutline() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        // 共有のフィクスチャは読むだけ(ブックマークは本の ID で、このテストのライブラリにだけ書く)。
        let book = try await FixtureBook.load(fixture: "pdf/pdf-outline.pdf")

        let viewer = await harness.open(book)
        await viewer.settle()

        #expect(Set(harness.library.bookmarks.bookmarks(forBookID: book.id).map(\.name)) == ["第1章", "1.1 節", "第2章"])
    }

    @Test("目次の取り込みは、読む待ちの間に利用者がブックマークを足したら取り込まず、待ちの間にビューアを閉じたら書かない(C:U1 の C3)")
    func tocImportRechecksAfterItsWait() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let first = try await makeEPUB(harness, named: "first.epub")
        let second = try await makeEPUB(harness, named: "second.epub")

        // 1 冊目: 待ちの間にブックマークを足す。
        let gate = WaitGate(holding: Set(0..<50))
        let viewer = WaitGate.$current.withValue(gate) { harness.makeViewer(first) }
        #expect(await eventuallyHere { gate.heldCount >= 1 })
        #expect(harness.library.bookmarks.addBookmark(bookID: first.id, pageIndex: 3, name: "自分で付けた"))
        gate.release()
        await viewer.settle()
        #expect(harness.library.bookmarks.bookmarks(forBookID: first.id).map(\.name) == ["自分で付けた"])

        // 2 冊目: 待ちの間に閉じる。
        let secondGate = WaitGate(holding: Set(0..<50))
        let closing = WaitGate.$current.withValue(secondGate) { harness.makeViewer(second) }
        #expect(await eventuallyHere { secondGate.heldCount >= 1 })
        closing.releaseResources()
        secondGate.release()
        // 待ち: 起きないこと(閉じた後に書かないのを確かめる間)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.library.bookmarks.bookmarks(forBookID: second.id).isEmpty)
        #expect(harness.library.metadata.record(forBookID: second.id) == nil)
    }
}
