import AppKit
import Testing

@testable import qooViewer

/// ホームの画面(コレクション・スマートライブラリ・ファイルブラウザ・3 つとも OFF のとき)に、出るべきものが出ること(2026-12-28)。
@MainActor
@Suite(.serialized)
struct HomeSurfaceTests {
    private nonisolated static let names = ["Alpha 1", "Alpha 2", "Beta"]

    /// ホームを出したウインドウ。`shelf` フォルダに本が並び、ファイルブラウザはそのフォルダから始まる(実際のホームを見に行かない)。
    private func openHome(
        books: [String] = names, isPrivate: Bool = false, size: NSSize = NSSize(width: 1300, height: 900),
        configure: (AppPreferences) -> Void = { _ in }
    ) async throws -> WindowHarness {
        try await WindowHarness.openBookWindow(label: "home", isPrivate: isPrivate, size: size) { app in
            for name in books {
                try FixtureFolder.make(at: app.temporary.file("shelf/\(name)"), pages: [.init("1.png", number: 1), .init("2.png", number: 2)])
            }
            app.stores.preferences.fileBrowserStartupLocation = .lastFolder
            app.defaults.set(app.temporary.file("shelf").path, forKey: FileBrowserState.lastFolderPathKey)
            app.stores.preferences.appearance.collectionCoverCaptionStyle = .fileName
            configure(app.stores.preferences)
        }
    }

    private func shelfFolder(_ window: WindowHarness) -> URL { window.app.temporary.file("shelf") }

    private func makeCollections(_ window: WindowHarness) throws -> [CollectionRow] {
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let items = Self.names.compactMap { CollectionStore.makePendingItem(for: shelfFolder(window).appendingPathComponent($0)) }
        try #require(items.count == 3)
        let all = store.createCollection(name: "Shelf A", in: group, items: items)
        let one = store.createCollection(name: "Shelf B", in: group, items: [items[2]])
        return [try #require(all), try #require(one)]
    }

    // MARK: - 機能の ON/OFF

    @Test("3 つの機能の ON/OFF の 8 通り: 左上のボタンと、出る画面", arguments: 0..<8)
    func everyCombinationOfFeatures(bits: Int) async throws {
        let (collections, browser, smart) = (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0)
        let window = try await openHome {
            $0.libraryFeatureEnabled = collections
            $0.fileBrowserFeatureEnabled = browser
            $0.smartLibraryFeatureEnabled = smart
        }
        defer { window.close() }
        try await window.waitForScreen("画面が合わない") { screen in
            screen.texts.contains("COLLECTIONS") == collections
                && screen.texts.contains("Alpha 1") == (browser && !collections)
                && screen.texts.contains("SMART COLLECTIONS") == (smart && !collections && !browser)
                // 3 つとも OFF のときは、以前のウェルカム画面とサイドパネル。
                && (screen.button("Open…") != nil) == (bits == 0) && (screen.button("Browser") != nil) == (bits == 0)
                && (screen.button("Collections") != nil) == collections && (screen.button("File Browser") != nil) == browser
                && (screen.button("Smart Library") != nil) == smart
                && (screen.button("Open Book…") != nil) == (!browser && bits != 0)
                && screen.button("Return to Last Book") != nil
                && (screen.button("Open from History") != nil) == (bits != 0)
                && (screen.button("Inspector") != nil) == (bits != 0)
        }
    }

    @Test("使っている画面の機能を OFF にすると別の画面へ移り、ON に戻すとボタンも戻る")
    func turningFeaturesOffWhileShown() async throws {
        let window = try await openHome()
        defer { window.close() }
        try await window.press("File Browser")
        try await window.waitForTexts("Alpha 1")
        window.preferences.fileBrowserFeatureEnabled = false
        try await window.waitForScreen("コレクションへ移らない") { $0.texts.contains("COLLECTIONS") && $0.button("File Browser") == nil }
        window.preferences.fileBrowserFeatureEnabled = true
        try await window.press("Smart Library")
        try await window.waitForTexts("SMART COLLECTIONS")
        window.preferences.smartLibraryFeatureEnabled = false
        try await window.waitForScreen("コレクションへ移らない") { $0.texts.contains("COLLECTIONS") && $0.button("Smart Library") == nil }
        window.preferences.smartLibraryFeatureEnabled = true
        try await window.waitForScreen("ボタンが戻らない") { $0.button("Smart Library") != nil && $0.button("File Browser") != nil }
    }

    // MARK: - コレクション

    @Test("コレクション: 一覧と冊数、中の本と題、戻る、検索の 0 件")
    func collections() async throws {
        let window = try await openHome()
        defer { window.close() }
        try await window.waitForTexts("No collections to show")
        _ = try makeCollections(window)
        try await window.waitForScreen("コレクションが並ばない") { screen in
            // 左の一覧のボタンと、中央の札の名前・冊数。
            ["Shelf A", "Shelf B"].allSatisfy { name in
                screen.button(name) != nil && screen.contains { $0.text == name && !$0.isButton }
            } && screen.texts.contains("3") && screen.texts.contains("1")
        }
        try await window.press("Shelf A")
        try await window.waitForScreen("中の本が並ばない") { screen in
            Self.names.allSatisfy(screen.texts.contains)
                && ["Back to Collections", "Add Books…", "Collection Settings"].allSatisfy { screen.button($0)?.isEnabled == true }
        }
        #expect(await eventuallyHere { window.window.title == "Shelf A" })
        window.state.welcomeLibrary?.searchText = "nothing"
        try await window.waitForTexts("No books match the search.")
        window.state.welcomeLibrary?.searchText = "beta"
        try await window.waitForScreen("絞り込まれない") { $0.texts.contains("Beta") && !$0.texts.contains("Alpha 1") }
        window.state.welcomeLibrary?.searchText = ""
        try await window.press("Back to Collections")
        try await window.waitForScreen("一覧へ戻らない") { $0.button("Back to Collections") == nil && $0.texts.contains("3") }
        window.state.welcomeLibrary?.searchText = "nothing"
        try await window.waitForTexts("No collections match the search.")
    }

    // MARK: - スマートライブラリ

    @Test("スマートライブラリ: 対象フォルダの本、検索の 0 件と解除、リスト表示、シリーズでまとめた束の出入り")
    func smartLibrary() async throws {
        let window = try await openHome()
        defer { window.close() }
        try await window.press("Smart Library")
        try await window.waitForTexts("No books to show")
        window.stores.smartLibraryStore.addFolder(shelfFolder(window))
        try await window.waitForTexts("shelf", "3 books", "Alpha 1", "Alpha 2", "Beta")
        let smart = try #require(window.state.smartLibrary)
        smart.searchText = "nothing"
        try await window.waitForTexts("No books match", "0 of 3 books")
        try await window.press("Clear All Filters")
        try await window.waitForTexts("3 books", "Alpha 1")
        try await window.press("as List")
        try await window.waitForScreen("リストにならない") { screen in
            screen.contains { $0.role == kAXOutlineRole } && Self.names.allSatisfy(screen.texts.contains)
        }
        try await window.press("as Icons")
        try await window.waitForScreen("グリッドに戻らない") { screen in
            !screen.contains { $0.role == kAXOutlineRole } && Self.names.allSatisfy(screen.texts.contains)
        }
        // 本の ID は、試験で組み立てずにアプリの本から取る(アプリは綴りを揃えるので、CI の一時フォルダでは頭の `/private` が外れる)。
        for (number, name) in [("1", "Alpha 1"), ("2", "Alpha 2")] {
            window.stores.metadataStore.upsert(
                bookID: try #require(smart.visibleBooks.first { $0.fileName == name }).id, author: "", title: name,
                series: "Alpha", seriesIndex: number, recording: .kept)
        }
        smart.grouping = .series
        try await window.waitForScreen("束にまとまらない") { screen in
            ["Alpha", "Beta"].allSatisfy(screen.texts.contains) && !screen.texts.contains("Alpha 1")
        }
        smart.openedGroup = "Alpha"
        try await window.waitForScreen("束の中の本が並ばない") { screen in
            ["Alpha 1", "Alpha 2"].allSatisfy(screen.texts.contains) && !screen.texts.contains("Beta")
        }
        try await window.press("Back to All Books")
        try await window.waitForScreen("束の一覧へ戻らない") { $0.texts.contains("Beta") && !$0.texts.contains("Alpha 1") }
    }

    // MARK: - ファイルブラウザ

    @Test("ファイルブラウザ: 一覧・フォルダへ入る・戻る・アイコン表示。戻ってきたとき、ツリーのボリュームは最初から並ぶ")
    func fileBrowser() async throws {
        let window = try await openHome()
        defer { window.close() }
        window.state.welcomeLibrary?.selectMode(.browser)
        let browser = try #require(window.state.fileBrowser)
        try await window.waitForScreen("一覧とツリーが出ない") { screen in
            browser.treeVolumes.first.map { screen.texts.contains($0.displayName) } == true && Self.names.allSatisfy(screen.texts.contains)
        }
        // B17。以前は、ほかの画面から戻るたびにボリュームの行が遅れて出て、下の行がずれた。
        let volume = try #require(browser.treeVolumes.first).displayName
        try await window.press("Collections")
        try await window.waitForTexts("COLLECTIONS")
        window.state.welcomeLibrary?.selectMode(.browser)
        var tree: NSOutlineView?
        for _ in 0..<100_000 where (tree?.numberOfRows ?? 0) == 0 {
            await Task.yield()  // 待ち: 作り直したツリーに最初に行が並んだところを、読み込みが済む前に見る
            tree = window.views(NSOutlineView.self).first
        }
        let rows = try #require(tree)
        let first = (0..<rows.numberOfRows).compactMap { (rows.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue }
        #expect(first.contains(volume), "最初に並んだ行: \(first)")
        browser.navigate(to: shelfFolder(window).appendingPathComponent("Alpha 1", isDirectory: true))
        try await window.waitForScreen("中へ入らない") { $0.texts.contains("1.png") && $0.texts.contains("2.png") && !$0.texts.contains("Beta") }
        #expect(await eventuallyHere { window.window.title == "Alpha 1" })
        try await window.press("Back")
        try await window.waitForTexts("Beta")
        try await window.press("Forward")
        try await window.waitForTexts("1.png")
        try await window.press("Enclosing Folder")
        try await window.waitForTexts("Beta")
        try await window.press("as Icons")
        // アイコンの中身は、読み上げの木に出ない(NSCollectionView が並べた数で見る)。
        #expect(await eventuallyHere {
            (window.largestScrollView?.documentView as? NSCollectionView)?.visibleItems().count == Self.names.count
        })
    }

    // MARK: - インスペクタ

    @Test("インスペクタ: 3 つの画面のどれでも、選んだ本の名前・メタデータの欄・情報が出る", arguments: [WelcomeMode.shelf, .smart, .browser])
    func inspector(mode: WelcomeMode) async throws {
        let window = try await openHome()
        defer { window.close() }
        let collection = try makeCollections(window)[1]
        window.stores.smartLibraryStore.addFolder(shelfFolder(window))
        let home = try #require(window.state.welcomeLibrary)
        home.selectMode(mode)
        try await window.press("Inspector")
        try await window.waitForTexts("No Selection")
        switch mode {
        case .smart:
            try await window.waitForTexts("Beta")
            let smart = try #require(window.state.smartLibrary)
            smart.selection.select(SmartGridItem.book(try #require(smart.visibleBooks.first { $0.fileName == "Beta" })).id)
        case .browser:
            try await window.waitForTexts("Beta")
            window.state.fileBrowser?.selection = [shelfFolder(window).appendingPathComponent("Beta").path]
        default:
            home.openedCollectionID = collection.id
            try await window.waitForTexts("Beta")
            home.itemSelection.select(try #require(window.stores.collectionStore.items(in: collection).first).id)
        }
        try await window.waitForScreen("本の情報が出ない") { screen in
            // ファイルブラウザのフォルダは、本としてではなくフォルダとして見せる(メタデータの欄が無い)。
            !screen.texts.contains("No Selection") && screen.texts.contains("Metadata") == (mode != .browser)
                && ["Beta", "Information", "Location", "Kind"].allSatisfy(screen.texts.contains)
        }
        try await window.press("Inspector")
        try await window.waitForScreen("閉じない") { !$0.texts.contains("Information") }
    }

    // MARK: - 記録を残さない窓・小さい窓

    @Test("シークレットウインドウのホーム: 作る・履歴のボタンは淡色で、説明が出る")
    func privateHome() async throws {
        let window = try await openHome(isPrivate: true)
        defer { window.close() }
        try await window.waitForScreen("淡色が合わない") { screen in
            ["Open from History", "New Collection", "New Collection Group"].allSatisfy { screen.button($0)?.isEnabled == false }
                && screen.texts.contains("Private Window")
        }
        try await window.press("Smart Library")
        try await window.waitForScreen("淡色が合わない") { $0.button("New Smart Collection…")?.isEnabled == false }
    }

    /// B13。以前は左ペインとインスペクタを広げると、両端がウインドウの外へはみ出した。
    @Test("小さいウインドウで左右のペインを広げても、ウインドウの中に収まる", arguments: [WelcomeMode.shelf, .smart, .browser])
    func smallWindowKeepsPanesInside(mode: WelcomeMode) async throws {
        let window = try await openHome(size: NSSize(width: 900, height: 640))
        defer { window.close() }
        let home = try #require(window.state.welcomeLibrary)
        home.selectMode(mode)
        home.leftPaneWidth = WelcomeLibraryState.leftPaneWidthRange.upperBound
        home.isInspectorShown = true
        try await window.waitForTexts("No Selection")
        try await window.waitForScreen("ウインドウの中に収まらない") { screen in
            guard let frame = screen.first(where: { $0.role == kAXWindowRole })?.frame.insetBy(dx: -1, dy: 0) else { return false }
            return ["Return to Last Book", "Collections", "Sort", "Inspector", "Info", "Resources"].allSatisfy { name in
                screen.button(name).map { $0.frame.minX >= frame.minX && $0.frame.maxX <= frame.maxX } == true
            }
        }
    }

    // MARK: - 位置

    /// B15・B18。
    @Test("スマートライブラリの位置: 本を開いて戻ると元の位置。0 件になる検索を挟んだ後は先頭")
    func scrollPositionOfTheSmartLibrary() async throws {
        let books = (1...90).map { String(format: "Book %03d", $0) }
        let window = try await openHome(books: books)
        defer { window.close() }
        window.stores.smartLibraryStore.addFolder(shelfFolder(window))
        try await window.press("Smart Library")
        try await window.waitForTexts("90 books", "Book 001")
        /// 本の名前と、画面の上での位置。
        func places(_ screen: [WindowHarness.Element]) -> [String] {
            screen.filter { $0.text.hasPrefix("Book 0") }.map { "\($0.text) \($0.frame.minY)" }
        }
        let top = places(window.screen())
        // 現れた一覧は、次の回に最初の位置を置き直す(HomeShelfGrid の onAppear)ので、動いた先の本が出るまで動かす。
        // 本を開くのは、画面がその位置を受け取って控えてから(描き直す前に開くと、控えに入らない)。
        let smart = try #require(window.state.smartLibrary)
        // 全体の並行実行でときどきここが時間切れになった(2026-12-29。下の置き直しとの重なり)。また落ちたときのために値を残す。
        var isPlaced = false
        /// 変わるたびの「実際の位置 / 控え / 作られている最後の本」(控えに届かなかったのか、後から 0 で上書きされたのかを見分ける)。
        var history: [String] = []
        defer {
            if !isPlaced {
                let scroller = window.largestScrollView
                Issue.record("""
                    位置 \(String(describing: scroller?.contentView.bounds)) 中身 \(String(describing: scroller?.documentView?.frame)) \
                    控え \(String(describing: smart.scrollMemory.peek(for: smart.scrollKey(for: .grid)))) \
                    はじめ \(top.first ?? "無し") いま \(places(window.screen()).first ?? "無し") \
                    経過 \(history)
                    """)
            }
        }
        let shown = places(try await window.waitForScreen("下へ動かない") { screen in
            // グリッドができるまでは左ペインの一覧がいちばん広いので、毎回取り直す。
            let scroller = window.largestScrollView
            let state = """
                \(scroller?.contentView.bounds.origin.y ?? -1) / \(smart.scrollMemory.peek(for: smart.scrollKey(for: .grid))?.y ?? -1) / \
                \(screen.map(\.text).filter { $0.hasPrefix("Book 0") }.max() ?? "無し")
                """
            if history.last != state { history.append(state) }
            // SwiftUI の側から動かす。裏の NSScrollView を直に動かすと、置き直しと重なったとき、位置は 700 なのに SwiftUI は 0 と
            // 思っているまま止まった(控えも 0 のまま)。
            guard scroller?.contentView.bounds.origin.y == 700,
                  smart.scrollMemory.peek(for: smart.scrollKey(for: .grid))?.y == 700 else {
                smart.scrollMemory.debugGridTracker?.debugScroll(toY: 700)
                return false
            }
            let now = places(screen)
            return now.contains { $0.hasPrefix("Book 03") } && now.first != top.first
        }).filter { $0.hasPrefix("Book 03") }
        isPlaced = true
        let scroller = try #require(window.largestScrollView)
        let (offset, width) = (scroller.contentView.bounds.origin.y, scroller.frame.width)
        #expect(offset == 700)

        try await window.open(shelfFolder(window).appendingPathComponent("Book 030"))
        try await window.waitForScreen("ビューアにならない") { $0.button("Next Image") != nil && $0.button("Inspector") == nil }
        window.state.opening.closeBook()
        var offsets: Set<CGFloat> = []
        let isBack = await eventuallyHere {
            let screen = window.screen()
            let now = places(screen)
            guard screen.button("Inspector") != nil, !now.isEmpty, let scroller = window.largestScrollView,
                  // グリッドができるまでは、ビューアのサイドパネルの一覧がいちばん広い。
                  scroller.frame.width == width else { return false }
            offsets.insert(scroller.contentView.bounds.origin.y)
            return now.filter { $0.hasPrefix("Book 03") } == shown
        }
        #expect(isBack)
        #expect(offsets == [offset])

        smart.searchText = "nothing"
        try await window.waitForTexts("No books match")
        smart.searchText = ""
        try await window.waitForTexts("Book 001")
        try #require(await eventuallyHere { window.largestScrollView?.frame.width == width })
        #expect(window.largestScrollView?.contentView.bounds.origin.y == 0)
    }
}
