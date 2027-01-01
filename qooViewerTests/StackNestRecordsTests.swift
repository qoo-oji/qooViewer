import Foundation
import StackNestViewerKit
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// ファイルでない本(StackNest から同一性付きで渡された本)の記録を、正規の窓口(同定の記録・Recording・ItemStatus)で扱う
/// (2026-12-21。.claude/plans/external-book-records-plan-2026-12-21.md の表 6)。同一性の付かない本は今どおり記録を残さない
/// (StackNestOpeningTests)。
@MainActor
struct StackNestRecordsTests {
    private static let identity = "identity-records-1"
    private static let key = "stacknest:\(identity)"

    @Test("同一性の付く本の記録は、閉じて開き直しても、改題・新しい鍵の参照ファイルでも同じ鍵で付いてくる")
    func identifiedBookKeepsRecords() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        fixture.server.setBookIdentity(Self.identity)
        let harness = try ViewerHarness(label: "stacknest-records")
        defer { harness.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        #expect(book.id == Self.key)
        #expect(!book.leavesNoRecord)
        #expect(ContentFingerprint.current(for: book) == nil)
        let viewer = await harness.openInWindow(book)
        #expect(!viewer.skipsPersistence)
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        viewer.addBookmark()
        viewer.toggleReadingDirection()
        await viewer.settle()
        viewer.closeReadingSync()
        harness.close()
        #expect(harness.library.bookmarkRows(forBookID: Self.key).map(\.pageKey) == ["000002.jpg"])
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: Self.key)?.readingDirectionOverride == .leftToRight)
        #expect(harness.library.bookmarks.itemRecords.names(for: [Self.key]) == [Self.key: "Reference Title"])

        // StackNest が新しい鍵・新しい題名で書き直した。同じ鍵の行が付いてきて、開く位置は StackNest が渡した位置のまま。
        try fixture.writeReference(token: "renewed-token-0123456789", pageCount: 6, startPage: 4, title: "Renamed Title")
        let renamed = try await FixtureBook.load(fixture.referenceURL)
        #expect(renamed.id == Self.key)
        let again = await harness.openInWindow(renamed)
        #expect(again.book.pages[again.currentIndex].sortKey == "000004.jpg")
        #expect(!again.needsResumeConfirmation)
        #expect(again.bookmarks.map(\.pageKey) == ["000002.jpg"])
        #expect(again.readingDirection == .leftToRight)
        // 行を書くと、記録の名前は新しい題名になる。
        again.jump(toPageIndex: 5)
        await again.settle()
        again.addBookmark()
        #expect(harness.library.bookmarks.itemRecords.names(for: [Self.key]) == [Self.key: "Renamed Title"])
    }

    @Test("初めて開いたときは StackNest の読み方向、切り替えた向きが次に残る")
    func directionIsImportedOnce() async throws {
        let fixture = try StackNestTestBook(pageCount: 4, direction: "ltr")
        defer { fixture.close() }
        fixture.server.setBookIdentity(Self.identity)
        let harness = try ViewerHarness(label: "stacknest-direction")
        defer { harness.close() }
        let first = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        #expect(first.readingDirection == .leftToRight)
        first.toggleReadingDirection()
        await first.settle()
        first.closeReadingSync()
        harness.close()
        let second = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        #expect(second.readingDirection == .rightToLeft)
    }

    @Test("ページの名前を返す本: 鍵と表示は名前、並びは StackNest の順。ページを足した後もブックマークは同じページを指し、取り寄せは正しい番号")
    func pageKeysFollowPageNames() async throws {
        let fixture = try StackNestTestBook(pageCount: 3, startPage: 0)
        defer { fixture.close() }
        fixture.server.setBookIdentity(Self.identity)
        fixture.server.setPageNames(["z/010.jpg", "a/001.jpg", "m/005.jpg"])
        let harness = try ViewerHarness(label: "stacknest-names")
        defer { harness.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        #expect(book.pages.map(\.sortKey) == ["z/010.jpg", "a/001.jpg", "m/005.jpg"])
        // 開くときに manifest を読んだセッションが手放された後でも、名前から StackNest の番号で取り寄せる(編集ウインドウ・書き出しの
        // 表紙選びの PageLoader。番号 n のページは見立てが n + 1 の絵を返す)。
        let loader = PageLoader(book: book, usesThumbnailDiskCache: false)
        #expect(await loader.rawImageData(at: 1) == PageImageFactory.png(number: 2))
        await loader.releaseAllResources()
        let viewer = await harness.openInWindow(book)
        viewer.jump(toPageIndex: 1)
        await viewer.settle()
        viewer.addBookmark()
        viewer.closeReadingSync()
        await viewer.stackNestProgress?.waitUntilIdle()
        #expect(fixture.progressPages == [1])
        harness.close()
        #expect(harness.library.bookmarkRows(forBookID: Self.key).map(\.pageKey) == ["a/001.jpg"])

        // StackNest で先頭にページを足した(番号がずれる)。ブックマークは名前で同じページを指し、そのページは新しい番号で取り寄せる。
        fixture.setPageCount(4)
        fixture.server.setPageNames(["new/000.jpg", "z/010.jpg", "a/001.jpg", "m/005.jpg"])
        let grown = try await FixtureBook.load(fixture.referenceURL)
        let again = await harness.openInWindow(grown)
        let index = try #require(again.bookmarks.first?.pageIndex)
        #expect(again.book.pages[index].sortKey == "a/001.jpg")
        // StackNest へ書き戻す位置も、名前から引いた StackNest の番号(2)。
        again.jump(toPageIndex: index)
        await again.settle()
        again.closeReadingSync()
        await again.stackNestProgress?.waitUntilIdle()
        #expect(fixture.progressPages.last == 2)
        // 名前のページは StackNest の番号 2 のバイト列で読む(番号 n のページは見立てが n + 1 の絵を返す)。reader はブロックするので
        // `FileSystem.run` の中で(メインから呼ぶと部品が Debug で止める ―― StackNestReferenceReaderTests)。
        let reader = try StackNestReferenceReader(referenceFileURL: fixture.referenceURL)
        let names = try await FileSystem.run { _ in try reader.listFilePaths() }
        #expect(names == ["new/000.jpg", "z/010.jpg", "a/001.jpg", "m/005.jpg"])
        let data = try await FileSystem.run { _ in try reader.data(at: "a/001.jpg") }
        #expect(data == PageImageFactory.png(number: 3))

        // 数の合わない一覧は丸ごと使わず、番号の名前。
        fixture.server.setPageNames(["only-one.jpg"])
        let broken = try await FixtureBook.load(fixture.referenceURL)
        #expect(broken.pages.map(\.sortKey) == (0..<4).map(StackNestPageNaming.entryName(forPage:)))
    }

    @Test("編集ウインドウ: 一覧の名前は記録の名前、開こうとすると「渡したアプリから開いてください」")
    func editorListsIdentifiedBookByName() async throws {
        let library = try InMemoryLibrary(label: "stacknest-editor")
        defer { library.close() }
        library.bookmarks.addBookmarks(
            [BookmarkRow(bookID: Self.key, pageIndex: 0, pageKey: "000000.jpg", name: "x")],
            forBookID: Self.key, anchors: BookRowAnchors(name: "Handed Title"), recording: .kept)
        #expect(library.bookmarks.groups.map(\.displayName) == ["Handed Title"])
        let materials = await StoredBookLocator.materials(forBookIDs: [Self.key], records: library.bookmarks.itemRecords)
        let status = await StoredBookLocator.check(materials, purpose: .userOpen)[0].status
        #expect(status == .opensFromItsApp(reason: nil))
        #expect(BookOpenFailure(status) == .opensFromItsApp(reason: nil))
        #expect(BookOpenFailure(status)?.removesEntry == false)
        library.bookmarks.deleteAllBookmarks(forBookID: Self.key)
        #expect(library.bookmarks.groups.isEmpty)
    }

    @Test("編集ウインドウの右ペイン: 渡したアプリから開く本はその文、見つからないファイルの本は今の文")
    func editorPaneShowsHandedOverReason() async throws {
        let harness = try ViewerHarness(label: "stacknest-editor-pane")
        defer { harness.close() }
        setDirection(harness.library.layouts, bookID: Self.key, anchors: BookRowAnchors(name: "Handed Title"))
        let editor = BookLayoutEditorViewModel(
            bookID: Self.key, layoutStore: harness.library.layouts, preferences: harness.preferences,
            bookmarkStore: harness.library.bookmarks, diskCaches: harness.diskCaches
        )
        await editor.load()
        #expect(editor.loadState == .failed)
        #expect(editor.handedOverMessage == BookOpenFailure.opensFromItsApp(reason: nil).message(
            name: "Handed Title", locale: harness.preferences.effectiveLocale))
        editor.releaseResources()

        let missing = BookLayoutEditorViewModel(
            bookID: harness.temporary.file("gone.cbz").path, layoutStore: harness.library.layouts, preferences: harness.preferences,
            bookmarkStore: harness.library.bookmarks, diskCaches: harness.diskCaches
        )
        await missing.load()
        #expect(missing.loadState == .failed)
        #expect(missing.handedOverMessage == nil)
        missing.releaseResources()
    }

    @Test("保存データの JSON: 渡された本と見つからないファイルの本の行(ブックマーク・レイアウト・読書位置)を名前ごと書き出し、消して読み込むと戻る。名前の無い古い JSON も読める")
    func savedDataCarriesUnreadableBooks() async throws {
        let library = try InMemoryLibrary(label: "stacknest-json")
        defer { library.close() }
        let missing = "/nowhere/missing.cbz"
        for bookID in [Self.key, missing] {
            library.bookmarks.addBookmarks(
                [BookmarkRow(bookID: bookID, pageIndex: 1, pageKey: "p1.jpg", name: "mark")],
                forBookID: bookID, anchors: BookRowAnchors(name: PlaceKey.pointsToFile(bookID) ? nil : "Handed Title"),
                recording: .kept)
            setDirection(library.layouts, bookID: bookID, anchors: nil)
            #expect(ReadingStates(records: library.records).restore(
                ReadingStateRow(bookID: bookID, lastPageIndex: 1, lastPageKey: "p1.jpg"), overwrites: true, recording: .kept))
        }
        let (file, result) = await library.buildExportFile([.bookmarks, .layouts, .readingStates])
        #expect(Set(file.readingStates?.map(\.bookID) ?? []) == [Self.key, missing])
        let bookmarks = try #require(file.bookmarks)
        #expect(Set(bookmarks.map(\.bookID)) == [Self.key, missing])
        #expect(bookmarks.first { $0.bookID == Self.key }?.name == "Handed Title")
        #expect(bookmarks.first { $0.bookID == missing }?.name == nil)
        #expect(file.layouts?.first { $0.bookID == Self.key }?.name == "Handed Title")
        // 「見つからなかったファイル」に渡された本は並ばない。
        #expect(!(result.skippedBookmarkBookIDs + result.skippedLayoutsBookIDs).contains(Self.key))

        let restored = try InMemoryLibrary(label: "stacknest-json-restored")
        defer { restored.close() }
        let data = try JSONEncoder().encode(file)
        let decoded = try JSONDecoder().decode(QooLibraryExportFile.self, from: data)
        let summary = await restored.apply(decoded, policies: .all(.merge))
        #expect(summary.bookmarksImportedBooks == 2)
        #expect(summary.layoutsImportedBooks == 2)
        #expect(summary.readingStatesImportedBooks == 2)
        for bookID in [Self.key, missing] {
            #expect(ReadingStates(records: restored.records).entry(forBookID: bookID)?.row.lastPageKey == "p1.jpg")
            #expect(restored.bookmarkRows(forBookID: bookID).map(\.pageKey) == ["p1.jpg"])
            #expect(restored.layouts.bookLayoutSettings(forBookID: bookID)?.readingDirectionOverride == .leftToRight)
        }
        #expect(restored.bookmarks.itemRecords.names(for: [Self.key]) == [Self.key: "Handed Title"])

        // 名前の欄を足す前の JSON(欄が無い)も読める。
        let old = #"{"bookID":"stacknest:old","bookmarks":[{"page":"p.jpg","name":"n"}]}"#
        let entry = try JSONDecoder().decode(ExportedBookmarkEntry.self, from: Data(old.utf8))
        #expect(entry.name == nil)
    }

    @Test("知っている本(掃除・表紙の照合・書き出しの母体)には、ファイルを指さない鍵の本は入らない")
    func knownBooksAreFileBooks() async throws {
        let library = try InMemoryLibrary(label: "stacknest-known")
        defer { library.close() }
        let file = "/架空の棚/月の庭.cbz"
        for bookID in [Self.key, file] {
            setDirection(library.layouts, bookID: bookID, anchors: nil)
        }
        #expect(KnownBooks.collect(from: library.knownBookSources) == [file])
        #expect(KnownBooks.collectWithoutFeatures(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, records: library.records) == [file])
    }

    @Test("ページを指定して開くと、記録の鍵を持つ渡された本でも、StackNest の読書位置ではなくそのページから開く。別の本へは効かない")
    func initialPageAppliesToAnIdentifiedBook() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 1)
        defer { fixture.close() }
        fixture.server.setBookIdentity(Self.identity)
        let suite = PreferencesSuite(label: "stacknest-landing")
        let preferences = suite.makePreferences()
        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        state.preferences = preferences
        let pageKey = StackNestPageNaming.entryName(forPage: 4)
        state.opening.open(request: BookOpenRequest(fixture.referenceURL, initialPagePath: pageKey))
        await state.opening.openTask?.value
        let opened = try #require(state.currentBook)
        #expect(opened.id == Self.key)
        let landing = try #require(state.opening.pendingInitialPage)
        #expect(landing.pageKey == pageKey)
        #expect(landing.isMeant(for: opened))
        let other = MangaBook(id: Self.key, title: "別の本", sourceURL: URL(filePath: "/架空の棚/別の本.stacknestbook"), pages: [])
        #expect(!landing.isMeant(for: other))
        withExtendedLifetime(preferences) {}
    }

    @Test("開き直すための記録(履歴・直前の本・コレクション)とメタデータの登録・本の書き出しは、記録を残す本でも動かない。自動レイアウトは記録の鍵で書き、本全体の下調べはしない")
    func reopenTracesStayOffAndAutoLayoutRuns() async throws {
        let fixture = try StackNestTestBook(pageCount: 20, startPage: 0)
        defer { fixture.close() }
        fixture.server.setBookIdentity(Self.identity)
        let library = try InMemoryLibrary(label: "stacknest-traces")
        defer { library.close() }
        let suite = PreferencesSuite(label: "stacknest-traces")
        let preferences = suite.makePreferences()
        preferences.libraryFeatureEnabled = true
        let recentFiles = RecentFilesStore(defaults: suite.defaults, records: library.metadata.records)
        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        state.preferences = preferences
        state.bookmarkStore = library.bookmarks
        state.layoutStore = library.layouts
        state.metadataStore = library.metadata
        state.recentFiles = recentFiles
        state.opening.open(request: BookOpenRequest(fixture.referenceURL))
        await state.opening.openTask?.value
        let opened = try #require(state.currentBook)
        #expect(opened.id == Self.key)
        #expect(!opened.canBeReopened)
        #expect(state.lastOpenedBook?.canBeReopened == false)
        #expect(!state.canReopenLastBook)
        #expect(!state.canAddCurrentBookToCollection)
        #expect(recentFiles.entries.isEmpty)
        #expect(!opened.canBeExported)
        #expect(!ViewerViewModel.registersMetadata(for: opened, skipsPersistence: false))
        #expect(library.metadata.metadata(forBookID: Self.key) == nil)
        withExtendedLifetime((preferences, recentFiles)) {}

        let harness = try ViewerHarness(label: "stacknest-autolayout")
        defer { harness.close() }
        harness.preferences.prefetchPageCount = 2
        // 開いただけでは本全体を下調べしない(表示した近傍だけ)。
        #expect(!ViewerViewModel.scansWholeBook(opened))
        let viewer = await harness.openInWindow(opened)
        #expect(Set(fixture.pageRequestIndices).allSatisfy { $0 < 10 }, "\(Set(fixture.pageRequestIndices).sorted())")
        // 自動レイアウトは共通の流れのまま(全ページの寸法を取り寄せ、結果を記録の鍵で書く)。
        await viewer.autoLayoutFromCurrentView()
        await viewer.settle()
        #expect(harness.library.layouts.layoutBookIDs.contains(Self.key))
    }

    // MARK: - 窓口

    @Test("記録の鍵がファイルを指すのは絶対パスだけ")
    func pointsToFileOnlyForAbsolutePaths() {
        #expect(PlaceKey.pointsToFile("/a/b.cbz"))
        #expect(!PlaceKey.pointsToFile(Self.key))
        #expect(!PlaceKey.pointsToFile(""))
    }

    @Test("ファイルを指さない鍵の記録には、ファイルに触れずに「渡したアプリから開く」と答える")
    func judgeAnswersOpensFromItsAppForNonFileKeys() {
        let status = ItemStatus.judge(.init(recordedPath: Self.key), volumes: .current())
        #expect(status == .opensFromItsApp(reason: nil))
        #expect(status.usableURL == nil)
        #expect(status.trackedURL == nil)
    }

    @Test("一覧の名前: ファイルを指す鍵は今の名前、指さない鍵は記録の名前、記録が無ければ鍵の文字列")
    func namesComeFromRecordsForNonFileKeys() throws {
        let library = try InMemoryLibrary(label: "stacknest-names-window")
        defer { library.close() }
        library.bookmarks.addBookmarks(
            [BookmarkRow(bookID: Self.key, pageIndex: 0, pageKey: "p.jpg", name: "x")],
            forBookID: Self.key, anchors: BookRowAnchors(name: "Handed Title"), recording: .kept)
        let names = library.bookmarks.itemRecords.names(for: [Self.key, "stacknest:none", "/架空の棚/月の庭.cbz"])
        #expect(names == [Self.key: "Handed Title", "stacknest:none": "stacknest:none", "/架空の棚/月の庭.cbz": "月の庭"])
    }

    @Test("手がかりの名前は記録に入り、保存して閉じて開き直しても残る")
    func registerWritesNameFromAnchors() throws {
        let store = try DisposableStore("stacknest-name")
        do {
            let rows = Records(container: try store.openCurrent())
            let layouts = LayoutStore(rows: rows, coverSourceStore: CollectionCoverSourceStore(folder: DocumentFolder(testRoot: store.file("covers"))))
            setDirection(layouts, bookID: Self.key, anchors: BookRowAnchors(name: "Handed Title"))
            #expect(rows.waitForWrites())
        }
        let layouts = LayoutStore(rows: Records(container: try store.openCurrent()), coverSourceStore: CollectionCoverSourceStore(folder: DocumentFolder(testRoot: store.file("covers"))))
        #expect(layouts.records.names(for: [Self.key]) == [Self.key: "Handed Title"])
    }

    /// 本を読み込まずに、その鍵の行へ読み方向を書く(保存データの読み込みと同じ口 ―― 読み込めない本の行)。
    private func setDirection(_ layouts: LayoutStore, bookID: String, anchors: BookRowAnchors?) {
        layouts.applyImportedLayout(
            forBookID: bookID, book: nil, anchors: anchors, readingDirection: .leftToRight, forcedDisplayMode: nil,
            pageOrder: nil, pageChanges: [:], recording: .kept)
    }
}
