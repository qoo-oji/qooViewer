import AppKit
import Testing

@testable import qooViewer

/// 本のウインドウの動き: 本を替える・閉じる・ページを送る・パネルを隠す・記録を残さない窓(2026-12-28)。
@MainActor
@Suite(.serialized)
struct BookWindowBehaviorTests {
    private typealias Kind = BookWindowSurfaceTests.Kind
    private typealias Book = BookWindowSurfaceTests.Book

    private func hasContents(_ screen: [WindowHarness.Element]) -> Bool { screen.buttonCount("Enclosing Folder") == 2 }

    @Test("ページを送って章をまたぐと、サイドパネルの下段の見出しと行も、その章に替わる")
    func contentsFollowThePages() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        let book = try Book(.chapterFolder, in: window.app.temporary)
        try await window.open(book.url)
        try await window.waitForTexts("c1", "p1.png", "p2.png")
        window.state.viewer?.performViewerAction(.lastPage)
        try await window.waitForScreen("見出しが 2 章目にならない") { $0.texts.contains("c2") && !$0.texts.contains("c1") }
        window.state.viewer?.performViewerAction(.firstPage)
        try await window.waitForScreen("見出しが 1 章目に戻らない") { $0.texts.contains("c1") && !$0.texts.contains("c2") }
    }

    /// B16。以前は本を替えるたびに下段が消え、上段が全高へ広がって戻るのが見えた。見出しだけ先に消えて一覧がずれたこともある。
    @Test("次の本へ替わる間、サイドパネルの下段は前の本の見出しと行のまま残り、1 回で次の本に替わる")
    func contentsStayWhileSwitchingBooks() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        let first = try Book(.chapterFolder, in: window.app.temporary)
        let second = try Book(.nestedArchive, in: window.app.temporary)
        try await window.open(first.url)
        try await window.waitForTexts("c1", "p1.png", "p2.png")
        window.state.opening.open(request: BookOpenRequest(second.url))
        var seen: [String] = []
        let didSwitch = await eventuallyHere {
            let screen = window.screen()
            let shown = !hasContents(screen) ? "無し" : screen.texts.contains("c1") && screen.texts.contains("p1.png") ? "前の本"
                : screen.texts.contains { $0.hasPrefix("ch0") } ? "次の本" : "どちらでもない"
            if seen.last != shown { seen.append(shown) }
            return shown == "次の本"
        }
        #expect(didSwitch)
        #expect(seen == ["前の本", "次の本"])
    }

    @Test("PDF へ替えると下段は消え、戻すとまた出る")
    func contentsLeaveForPDFs() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        let folder = try Book(.folder, in: window.app.temporary)
        let pdf = try Book(.pdf, in: window.app.temporary)
        try await window.open(folder.url)
        try await window.waitForScreen("下段が出ない") { hasContents($0) }
        try await window.open(pdf.url)
        try await window.waitForScreen("下段が残った") { !hasContents($0) && $0.texts.contains("pdf") }
        try await window.open(folder.url)
        try await window.waitForScreen("下段が戻らない") { hasContents($0) && $0.texts.contains("p1.png") }
    }

    @Test("本の中身を読めなくなっていたら、サイドパネルの下段を黙って消さずに知らせる")
    func unreadableContentsAreReported() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        window.state.hideSidePanel = true
        let book = try Book(.folder, in: window.app.temporary)
        try await window.open(book.url)
        try FileManager.default.removeItem(at: book.url)
        window.state.hideSidePanel = false
        try await window.waitForTexts("The contents of “\(book.url.lastPathComponent)” couldn’t be read, so they aren’t shown in the side panel.")
    }

    @Test("サイドパネルを隠す・機能を OFF にすると消え、戻すと本の中身ごと出る。右に置くとツールバーの右へ")
    func hidingAndMovingThePanel() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        let book = try Book(.folder, in: window.app.temporary)
        try await window.open(book.url)
        func shows(_ screen: [WindowHarness.Element]) -> Bool { screen.button("Browser") != nil && hasContents(screen) && screen.texts.contains("p1.png") }
        try await window.waitForScreen("パネルが出ない", shows)
        window.state.hideSidePanel = true
        try await window.waitForScreen("隠れない") { $0.button("Browser") == nil }
        window.state.hideSidePanel = false
        try await window.waitForScreen("戻らない", shows)
        window.preferences.sidePanelFeatureEnabled = false
        try await window.waitForScreen("機能を OFF にしても出ている") { $0.button("Browser") == nil }
        window.preferences.sidePanelFeatureEnabled = true
        try await window.waitForScreen("機能を ON にしても出ない", shows)
        func panelIsLeft(_ screen: [WindowHarness.Element]) -> Bool? {
            guard let panel = screen.button("Browser"), let page = screen.button("Next Image") else { return nil }
            return panel.frame.minX < page.frame.minX
        }
        try await window.waitForScreen("左に無い") { panelIsLeft($0) == true }
        window.preferences.sidePanelPosition = .right
        try await window.waitForScreen("右へ移らない") { panelIsLeft($0) == false }
        // 右のパネルもウインドウからはみ出さない(B13)。
        try await window.waitForScreen("ウインドウからはみ出す") { screen in
            guard let frame = screen.first(where: { $0.role == kAXWindowRole })?.frame else { return false }
            return screen.filter { !$0.frame.isEmpty && $0.role != kAXMenuItemRole }.allSatisfy { $0.frame.maxX <= frame.maxX + 1 }
        }
    }

    @Test("ツールバーから: ページ送り・ブックマークの追加と削除・次の本・ホームへ戻る・直前の本へ戻る")
    func toolbarButtonsWork() async throws {
        let window = try await WindowHarness.openBookWindow { $0.stores.preferences.sidePanelMode = .bookmarks }
        defer { window.close() }
        let first = try FixtureFolder.make(at: window.app.temporary.file("shelf/Book 1"), pages: (1...4).map { .init("\($0).png", number: UInt8($0)) })
        try FixtureFolder.make(at: window.app.temporary.file("shelf/Book 2"), pages: [.init("1.png", number: 1)])
        try await window.open(first)
        try await window.press("Next Image by One")
        try await window.waitForTexts("(2 / 4)")
        try await window.press("Previous Image")
        try await window.waitForTexts("(1 / 4)")
        try await window.press("Add This Page to Bookmarks")
        try await window.waitForScreen("ブックマークの一覧に出ない") { !$0.texts.contains("(No Bookmarks)") && $0.button("Remove This Page from Bookmarks") != nil }
        #expect(window.stores.bookmarkStore.bookmarks(forBookID: first.path).count == 1)
        try await window.press("Remove This Page from Bookmarks")
        try await window.waitForTexts("(No Bookmarks)")
        try await window.press("Next Book")
        try await window.waitForScreen("次の本へ移らない") { _ in window.window.title == "Book 2" }
        window.state.viewer?.performViewerAction(.returnToWelcome)
        try await window.waitForScreen("ホームへ戻らない") { $0.button("Return to Last Book")?.isEnabled == true && $0.button("Next Image") == nil }
        try await window.press("Return to Last Book")
        try await window.waitForScreen("直前の本が開かない") { $0.button("Next Image") != nil && window.window.title == "Book 2" }
    }

    @Test("開けないファイルを開いても、読んでいた本はそのまま残り、理由が出る")
    func aFailedOpenKeepsTheBook() async throws {
        let window = try await WindowHarness.openBookWindow()
        defer { window.close() }
        let book = try Book(.folder, in: window.app.temporary)
        try await window.open(book.url)
        window.state.opening.open(request: BookOpenRequest(Fixtures.url("zip/zip-not-a-zip.cbz")))
        try #require(await eventuallyHere { window.state.viewerNotice != nil })
        try await window.waitForTexts("(1 / 3)", "p1.png", try #require(window.state.viewerNotice).message)
        #expect(await eventuallyHere { window.window.title == "Plain Folder" })
    }

    @Test("シークレットウインドウは題に印が付き、履歴・読書位置・ブックマークを残さず、書き込むボタンは淡色。ふつうのウインドウは全部残す",
          arguments: [true, false])
    func onlyNormalWindowsRecord(isPrivate: Bool) async throws {
        let window = try await WindowHarness.openBookWindow(isPrivate: isPrivate)
        defer { window.close() }
        let book = try Book(.folder, in: window.app.temporary)
        try await window.open(book.url)
        try await window.waitForScreen("書き込むボタンの濃さが違う") {
            $0.texts.contains("(1 / 3)") && $0.button("Add This Page to Bookmarks")?.isEnabled == !isPrivate
        }
        #expect(await eventuallyHere { window.window.title == (isPrivate ? window.preferences.privateWindowTitle(for: "Plain Folder") : "Plain Folder") })
        window.state.viewer?.performViewerAction(.lastPage)
        window.state.viewer?.performViewerAction(.toggleBookmark)
        window.state.opening.closeBook()
        try await window.waitForScreen("ホームへ戻らない") { $0.button("Next Image") == nil }
        await window.stores.recentFiles.waitForPendingRecords()
        #expect(window.stores.recentFiles.entries.isEmpty == isPrivate)
        #expect(window.stores.bookmarkStore.knownBookIDs.isEmpty == isPrivate)
        #expect((ReadingStates(records: window.stores.records).entry(forBookID: book.url.path) == nil) == isPrivate)
    }
}
