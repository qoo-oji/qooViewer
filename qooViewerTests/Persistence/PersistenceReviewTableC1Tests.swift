import Combine
import Foundation
import QooMetaKit
import SwiftData
import Testing

@testable import qooViewer

/// 段 0 のレビューの直し(docs/plans/db-access-review-triage-2026-12-07.md の R0-3、2026-12-07)で足したテスト。台帳
/// docs/plans/db-access-ledger.tsv の表 C のマスのうち、レビューで「マスの言うことを一部しか確かめていない」と分かったもの
/// (C:U2・C:U5・C:U7・C:U11・C:U12・C:U15・C:U24・C:U26)の、足りなかった部分を確かめる。
///
/// - 本を開く手順(C:U2・C:U15)は、部品の関数を直に呼ばず、`AppState.open` を通して起こし、本を見せた時点・開き終えた時点の行を見る。
/// - メタデータの編集ウインドウの表紙の列(C:U5・C:U7)は、窓の持ちもの(`MetadataEditorModel.coverController`)を通す。
/// - 起動時の移行(C:U24)は、`AppStores` の組み立て(テストの保存先で組む `AppStoresHarness`)で走る分だけを通す。
///   起動時の仕事を立てた `AppStores`(`runsLaunchSweeps`)を作るテストは置かない(2026-12-07): 起動時の仕事が積む Task(本でないフォルダの掃除)を
///   終わるまで待つ口が無く、テストの終わりより生き残って閉じた保存先を読み、テストのホストごと落ちた。そのマスは台帳で段 7 に回した。
/// - 「起きないこと」は、起きうる経路(本を開く・読み込む・初期設定に戻す)を走らせた後で起きていないことを見る。
///
/// 今あるテストの口だけでは確かめられない部分(アプリで 1 つの写し・ビューのコードの中だけの振る舞い)は、ここでは書かずに台帳へ
/// 「未」と段を書く(段 5・段 7 で口を作る)。本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct PersistenceReviewTableC1Tests {
    // MARK: - 本を開く手順の環境(AppState)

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

        func makeAppState(isPrivate: Bool = false) -> AppState {
            let state = AppState(isPrivateWindow: isPrivate, usesPageListCache: false)
            state.preferences = preferences
            state.bookmarkStore = library.bookmarks
            state.layoutStore = library.layouts
            state.metadataStore = library.metadata
        state.readingStates = library.readingStates
            state.collectionStore = library.collections
            state.recentFiles = recentFiles
            return state
        }

        /// p01.png・p02.png の 2 ページのフォルダの本。
        func makeBook(at url: URL) throws {
            try FixtureFolder.make(at: url, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2)])
        }

        func open(_ url: URL, in state: AppState) async {
            state.open(request: BookOpenRequest(url))
            await state.openTask?.value
        }

        /// 行を置くための本(ページは要らない)。
        func book(_ url: URL) -> MangaBook {
            MangaBook(id: url.path, title: url.lastPathComponent, sourceURL: url, pages: [])
        }

        /// 以前の版で付け替え漏れになった鍵(どこにも無い古い根の下)を、その本のレイアウトとブックマークに置く。
        func seedStaleKeys(forBookAt url: URL, oldRoot: String) {
            library.layouts.setPageLayoutState(for: book(url), pageKey: "\(oldRoot)/p02.png", state: .single)
            _ = library.bookmarks.addBookmark(bookID: url.path, pageIndex: 1, pageKey: "\(oldRoot)/p02.png", name: "p2")
        }

        func layoutKeys(_ url: URL) -> [String] { library.layouts.pageOverrides(forBookID: url.path).map(\.pageKey) }
        func bookmarkKeys(_ url: URL) -> [String?] { library.bookmarks.bookmarks(forBookID: url.path).map(\.pageKey) }
    }

    // MARK: - C:U2:E1 本を開く手順の順序

    @Test("外で動いていた本を開くと、本を見せる時点で、付け替え(読みだけの行の置き換えも)・古い鍵の直し・記録の登録が済んでいる。鍵の直しは付け替えの後(C:U2:E1)")
    func openingAMovedBookRelocatesThenRepairsKeysThenRegistersBeforeShowing() async throws {
        let env = try OpenEnvironment("review-c1-open-order")
        defer { env.close() }
        let original = env.temporary.file("book-a")
        try FixtureFolder.make(at: original, pages: (1...3).map { .init(String(format: "%03d.png", $0), number: UInt8($0)) })
        let state = env.makeAppState()
        // 一度開いて、記録に inode を持たせる(Finder で移した後に、開いて見つけられるように)。
        await env.open(original, in: state)
        let opened = try #require(state.currentBook)
        // 付け替え漏れの鍵: 元のパスの行が、さらに前の根(どこにも無い)の鍵を持つ。付け替え(元のパス → 新しいパスの前置きの書き換え)では
        // 直らず、付け替えた後の行に対して鍵の直し(ページの並びとの突き合わせ)が走ったときだけ直る。
        let ancient = env.temporary.file("book-ancient").path
        env.library.layouts.setPageLayoutState(for: opened, pageKey: "\(ancient)/002.png", state: .single)
        #expect(env.library.bookmarks.addBookmark(bookID: original.path, pageIndex: 2, pageKey: "\(ancient)/003.png", name: "p3"))
        _ = env.library.metadata.upsert(
            bookID: original.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(original))
        state.closeBook()

        let moved = env.temporary.file("book-a-renamed")
        try FileManager.default.moveItem(at: original, to: moved)
        // 新しいパスには、メタデータ生成が作った読みだけの行がある(付け替えが置き換える)。
        env.library.metadata.registerParsedForTesting(bookID: moved.path, rules: env.library.metadataRules.rules)
        var layoutKeysWhenShown: [String]?
        var bookmarkKeysWhenShown: [String?]?
        var registeredWhenShown: Bool?
        let subscription = state.$currentBook.sink { book in
            guard book != nil, layoutKeysWhenShown == nil else { return }
            layoutKeysWhenShown = env.layoutKeys(moved)
            bookmarkKeysWhenShown = env.bookmarkKeys(moved)
            registeredWhenShown = env.library.fileRecords.node(forPath: moved.path) != nil
        }
        defer { subscription.cancel() }

        await env.open(moved, in: state)

        #expect(state.currentBook?.id == moved.path)
        #expect(layoutKeysWhenShown == ["\(moved.path)/002.png"])
        #expect(bookmarkKeysWhenShown == ["\(moved.path)/003.png"])
        #expect(registeredWhenShown == true)
        #expect(env.library.fileRecords.record(forPath: original.path) == nil)
        #expect(env.library.metadata.isRegistered(bookID: original.path) == false)
        #expect(env.library.metadata.metadata(forBookID: moved.path)?.author == "A")
    }

    // MARK: - C:U2 の文脈(付け替え・鍵の直し・補完・登録をしない)

    @Test("シークレットウインドウで開いても、外で動いていた本の付け替え・古い鍵の直し・記録の補完と登録をどれもしない(C:U2 の文脈)")
    func aPrivateWindowNeitherRelocatesRepairsBackfillsNorRegisters() async throws {
        let env = try OpenEnvironment("review-c1-private")
        defer { env.close() }
        let ancient = env.temporary.file("ancient").path
        // 1 冊目: 通常の窓で開いて記録に inode を持たせ、行を置いてから Finder で移す。
        let before = env.temporary.file("before")
        try env.makeBook(at: before)
        await env.open(before, in: env.makeAppState())
        env.library.layouts.setPageLayoutState(for: env.book(before), pageKey: "\(before.path)/p01.png", state: .single)
        let after = env.temporary.file("after")
        try FileManager.default.moveItem(at: before, to: after)
        // 2 冊目: 今のパスに、付け替え漏れの鍵と、番号もブックマークも無い記録。
        let current = env.temporary.file("current")
        // 行と記録は、そのパスにまだ何も無いうちに置く(テストが組んだ本は sourceFacts を持たず、行を書くとその場でディスクから番号と
        // ブックマークを作って記録へ足す ―― BookSourceFacts.swift の recordBookmarkData。2026-12-07 の全体のテストで前提が崩れていた)。
        env.seedStaleKeys(forBookAt: current, oldRoot: ancient)
        env.library.fileRecords.register(FileRegistration.Facts(path: current.path, isDirectory: true, bookmark: nil, node: nil))
        try env.makeBook(at: current)
        // 前提: 開く前の記録は番号もブックマークも持たない(補完しないことを見分けるため)。
        #expect(env.library.fileRecords.node(forPath: current.path) == nil, "前提")
        #expect(env.library.fileRecords.probe(forPath: current.path)?.bookmark == nil, "前提")

        for url in [after, current] {
            let state = env.makeAppState(isPrivate: true)
            await env.open(url, in: state)
            #expect(state.currentBook?.id == url.path, "開くこと自体は止めない")
        }

        // 付け替えない。
        #expect(env.layoutKeys(before) == ["\(before.path)/p01.png"])
        #expect(env.layoutKeys(after).isEmpty)
        #expect(env.library.fileRecords.record(forPath: before.path) != nil)
        #expect(env.library.fileRecords.record(forPath: after.path) == nil, "登録しない")
        // 鍵を直さない。
        #expect(env.layoutKeys(current) == ["\(ancient)/p02.png"])
        #expect(env.bookmarkKeys(current) == ["\(ancient)/p02.png"])
        // 補完しない。
        #expect(env.library.fileRecords.node(forPath: current.path) == nil)
        #expect(env.library.fileRecords.probe(forPath: current.path)?.bookmark == nil)
    }

    @Test("ゴミ箱の中の本を開いても、付け替え・古い鍵の直し・記録の補完と登録をどれもしない(C:U2 の文脈)")
    func aBookInTheTrashIsNeitherRelocatedRepairedBackfilledNorRegistered() async throws {
        let env = try OpenEnvironment("review-c1-trash")
        defer { env.close() }
        let ancient = env.temporary.file("ancient").path
        let before = env.temporary.file("before")
        try env.makeBook(at: before)
        await env.open(before, in: env.makeAppState())
        env.library.layouts.setPageLayoutState(for: env.book(before), pageKey: "\(before.path)/p01.png", state: .single)
        // ゴミ箱かどうかはパスの綴りだけで見る(作業フォルダの .Trash で足りる)。
        let trashed = try env.temporary.directory(".Trash").appendingPathComponent("before", isDirectory: true)
        // 行と記録は、そのパスにまだ何も無いうちに置く(テストが組んだ本は sourceFacts を持たず、行を書くとその場でディスクから番号と
        // ブックマークを作って記録へ足す ―― BookSourceFacts.swift の recordBookmarkData。2026-12-07 の全体のテストで前提が崩れていた)。
        env.seedStaleKeys(forBookAt: trashed, oldRoot: ancient)
        env.library.fileRecords.register(FileRegistration.Facts(path: trashed.path, isDirectory: true, bookmark: nil, node: nil))
        try FileManager.default.moveItem(at: before, to: trashed)
        // 前提: 開く前の記録は番号もブックマークも持たない(補完しないことを見分けるため)。
        #expect(env.library.fileRecords.node(forPath: trashed.path) == nil, "前提")
        #expect(env.library.fileRecords.probe(forPath: trashed.path)?.bookmark == nil, "前提")

        let state = env.makeAppState()
        await env.open(trashed, in: state)

        #expect(state.currentBook?.id == trashed.path, "開くこと自体は止めない")
        #expect(env.layoutKeys(before) == ["\(before.path)/p01.png"])
        #expect(env.library.fileRecords.record(forPath: before.path) != nil)
        #expect(env.layoutKeys(trashed) == ["\(ancient)/p02.png"])
        #expect(env.bookmarkKeys(trashed) == ["\(ancient)/p02.png"])
        #expect(env.library.fileRecords.node(forPath: trashed.path) == nil)
        #expect(env.library.fileRecords.probe(forPath: trashed.path)?.bookmark == nil)
    }

    @Test("リンクそのもので開いた本(記録を残さない本)は、元のパスに行があっても付け替えず、古い鍵の直し・記録の補完と登録もしない(C:U2 の文脈)")
    func aBookOpenedThroughALinkItselfIsNeitherRelocatedRepairedBackfilledNorRegistered() async throws {
        let env = try OpenEnvironment("review-c1-link")
        defer { env.close() }
        let ancient = env.temporary.file("ancient").path
        let before = env.temporary.file("before")
        try env.makeBook(at: before)
        await env.open(before, in: env.makeAppState())
        env.library.layouts.setPageLayoutState(for: env.book(before), pageKey: "\(before.path)/p01.png", state: .single)
        let after = env.temporary.file("after")
        // リンクそのものは断られ、実体(after)を記録を残さない本として開く。実体のパスに付け替え漏れの鍵と、番号の無い記録を置く。
        // 行と記録は、そのパスにまだ何も無いうちに置く(テストが組んだ本は sourceFacts を持たず、行を書くとその場でディスクから番号と
        // ブックマークを作って記録へ足す ―― BookSourceFacts.swift の recordBookmarkData。2026-12-07 の全体のテストで前提が崩れていた)。
        env.seedStaleKeys(forBookAt: after, oldRoot: ancient)
        env.library.fileRecords.register(FileRegistration.Facts(path: after.path, isDirectory: true, bookmark: nil, node: nil))
        try FileManager.default.moveItem(at: before, to: after)
        // 前提: 開く前の記録は番号もブックマークも持たない(補完しないことを見分けるため)。
        #expect(env.library.fileRecords.node(forPath: after.path) == nil, "前提")
        #expect(env.library.fileRecords.probe(forPath: after.path)?.bookmark == nil, "前提")
        let link = env.temporary.file("after-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: after)

        let state = env.makeAppState()
        await env.open(link, in: state)

        let shown = try #require(state.currentBook)
        #expect(shown.unregisteredReason == .symbolicLink)
        #expect(shown.leavesNoRecord)
        #expect(env.layoutKeys(before) == ["\(before.path)/p01.png"], "元のパスの行を付け替えない")
        #expect(env.library.fileRecords.record(forPath: before.path) != nil)
        #expect(env.layoutKeys(after) == ["\(ancient)/p02.png"])
        #expect(env.bookmarkKeys(after) == ["\(ancient)/p02.png"])
        #expect(env.library.fileRecords.node(forPath: after.path) == nil)
        #expect(env.library.fileRecords.probe(forPath: after.path)?.bookmark == nil)
        #expect(env.library.fileRecords.record(forPath: link.path) == nil)
    }

    // MARK: - C:U15:E1 開いた本の識別子の補完(コレクション機能の ON・OFF)

    @Test("コレクションの本を開くと、コレクション機能が ON でも OFF でも、記録に識別子(inode)を補う(C:U15:E1)", arguments: [true, false])
    func openingACollectionBookBackfillsItsRecordWhetherCollectionsAreOnOrOff(enabled: Bool) async throws {
        let env = try OpenEnvironment("review-c1-backfill-\(enabled)")
        defer { env.close() }
        let book = env.temporary.file("book")
        try env.makeBook(at: book)
        // 識別子を持たずに登録した本(以前の版の登録・保存データの読み込みで作られた形)。
        let group = try #require(env.library.collections.libraries.first)
        let pending = CollectionStore.PendingItem(url: book, bookmarkData: Data([1, 2, 3]), title: "book", identifier: nil)
        let collection = try #require(env.library.collections.createCollection(name: "Shelf", in: group, items: [pending]))
        #expect(env.library.fileRecords.node(forPath: book.path) == nil)
        env.preferences.libraryFeatureEnabled = enabled
        env.library.collections.setLibraryFeatureEnabled(enabled)

        let state = env.makeAppState()
        await env.open(book, in: state)

        #expect(state.currentBook?.id == book.path)
        // 補完はコレクションのストアの backfill と、続く記録の登録の両方が同じ記録へ書く(どちらも利用者に見える結果は同じ)。
        #expect(env.library.fileRecords.node(forPath: book.path) != nil)
        #expect(collection.items.map(\.bookID) == [book.path])
    }

    // MARK: - C:U5:E2・C:U7:E2 メタデータの編集ウインドウの表紙の列

    @Test("メタデータの編集ウインドウの表紙の列は、コレクション表紙のページ・画像と切り出し位置をレイアウトの行へ書く(C:U5:E2・C:U7:E2)")
    func theEditorWindowsCoverColumnWritesShelfCoverPagesImagesAndAnchors() async throws {
        let library = try InMemoryLibrary(label: "review-c1-editor-cover")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-c1-editor-cover")
        let suite = PreferencesSuite(label: "review-c1-editor-cover")
        let folder = temporary.file("book")
        try FixtureFolder.make(at: folder, pages: (1...3).map { .init(String(format: "%03d.png", $0), number: UInt8($0)) })
        let book = try await FixtureBook.load(folder)
        let access = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        let model = MetadataEditorModel(
            metadataStore: library.metadata, rulesStore: library.metadataRules,
            stores: .init(collectionStore: library.collections, bookmarkStore: library.bookmarks,
                          layoutStore: library.layouts, metadataStore: library.metadata, folderAccess: access,
                          generator: library.makeMetadataGenerator(books: [book.id]), readingStates: library.readingStates),
            preferences: library.preferences, fileSystemChanges: FileSystemChangeCenter(),
            rulesPicked: MetadataRulesPicked())
        defer { model.close() }
        let controller = model.coverController

        controller.setCover(forBookID: book.id, book: book, page: book.pages[1])
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.shelfCoverPageKey == book.pages[1].sortKey)
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.coverPageKey == nil, "書き出し用のカバーには書かない")

        let image = temporary.file("cover.png")
        try PageImageFactory.png(number: 7).write(to: image)
        #expect(await controller.setCoverFile(forBookID: book.id, fileURL: image))
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.shelfCoverImageFileName != nil)

        controller.setCropAnchor(forBookID: book.id, .end)
        #expect(await eventuallyHere { library.layouts.bookLayoutSettings(forBookID: book.id)?.coverCropAnchor == .end })
        withExtendedLifetime(suite) {}
    }

    // MARK: - C:U11:E2 シークレットフォルダの一覧

    @Test("設定画面が使う addFolders は実体のパスで足し、リンクは断る。足した・外した一覧は保存され、開き直しても同じ(C:U11:E2)")
    func secretFoldersAddedThroughTheSettingsEntryAndRemovedPersist() async throws {
        let library = try InMemoryLibrary(label: "review-c1-secret-folders")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-c1-secret-folders")
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let first = try temporary.directory("secret-1")
        let second = try temporary.directory("secret-2")
        let link = temporary.file("secret-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        let store = SecretFolderStore(defaults: suite.defaults)
        store.fileRecords = library.fileRecords

        let refused = await store.addFolders([first, second, link])

        #expect(refused == [.symbolicLink])
        let expected = [first, second].map { MountTable.normalized(FileIdentityChecks.canonicalPath(of: $0) ?? $0.path) }
        #expect(store.folders == expected)
        #expect(library.fileRecords.record(forPath: expected[0]) != nil, "足したフォルダを記録に登録していない")
        #expect(SecretFolderStore(defaults: suite.defaults).folders == expected)

        store.remove(expected[1])
        #expect(store.folders == [expected[0]])
        #expect(SecretFolderStore(defaults: suite.defaults).folders == [expected[0]])
    }

    // MARK: - C:U12:E2 保存データの JSON の読み込み(足す)

    @Test("足す読み込みは「環境設定」(K1・K2・K7・K14)・よく使う項目(K10)・自動リネームの規則(K11)・スマートライブラリ(K13)・メタデータの規則(F1)を入れ、保存件数の 2 つは下げない(C:U12:E2 ―― B-2 の E8)")
    func aMergeImportCarriesTheSettingsCategories() async throws {
        let origin = try InMemoryLibrary(label: "review-c1-settings-origin")
        defer { origin.close() }
        let destination = try InMemoryLibrary(label: "review-c1-settings-destination")
        defer { destination.close() }
        let temporary = try TemporaryDirectory("review-c1-settings")
        let favorite = try temporary.directory("favorite")
        let renameTarget = try temporary.directory("rename-target")
        let smartFolder = try temporary.directory("smart")
        // K1(と保存件数の 2 つ)・K2・K7。
        origin.preferences.launchFullScreen = !destination.preferences.launchFullScreen
        origin.preferences.appearance.toolbarDockedGlass = !destination.preferences.appearance.toolbarDockedGlass
        origin.preferences.recentFilesLimit = 50
        destination.preferences.recentFilesLimit = 100
        origin.preferences.maxTrackedBooksCount = 2000
        origin.keyBindings.addKeyBinding(.toggleLoupe, for: .character("j"), in: .fitWidth)
        // K10・K11・K13・K14・F1。
        _ = origin.favoriteLocations.add(path: favorite.path)
        var rule = try #require(origin.autoRename.addRule())
        rule.name = "架空の規則"
        rule.find = "x"
        origin.autoRename.update(rule: rule)
        #expect(origin.autoRename.add(target: AutoRenameTarget(path: renameTarget.path), toRule: rule.id))
        _ = origin.smartLibrary.addFolder(path: smartFolder.path)
        _ = origin.smartLibrary.add(SmartShelf(name: "架空の棚", conditions: SmartShelfConditions()))
        origin.secretFolders.add(URL(fileURLWithPath: "/nonexistent/review-c1/秘密", isDirectory: true))
        #expect(origin.metadataRules.importLegacyFilenameFormats(["@title - @author"]).isEmpty)
        let (file, _) = await origin.buildExportFile(.everything)

        await destination.apply(file, policies: .all(.merge))

        #expect(destination.preferences.launchFullScreen == origin.preferences.launchFullScreen)
        #expect(destination.preferences.appearance.toolbarDockedGlass == origin.preferences.appearance.toolbarDockedGlass)
        #expect(destination.preferences.recentFilesLimit == 100, "保存件数を下げた")
        #expect(destination.preferences.maxTrackedBooksCount == 2000)
        #expect(destination.keyBindings.modeKeyBindings[.fitWidth]?[RemappableKey.character("j").id] == .toggleLoupe)
        #expect(destination.favoriteLocations.items.contains { $0.path.hasSuffix("/favorite") })
        #expect(destination.autoRename.rules.contains { $0.name == "架空の規則" && $0.targets.contains { $0.path.hasSuffix("/rename-target") } })
        #expect(destination.smartLibrary.folders.contains { $0.path.hasSuffix("/smart") })
        #expect(destination.smartLibrary.shelves.contains { $0.name == "架空の棚" })
        #expect(destination.secretFolders.folders == ["/nonexistent/review-c1/秘密"])
        #expect(destination.metadataRules.rules.contentHash == origin.metadataRules.rules.contentHash)
    }

    @Test("読み込み(apply)は StackNest の本を外し、ほかの本は入れる(C:U12:E2 ―― B:E8 の続きの StackNest の部分)")
    func applyingAFileDropsStackNestBooks() async throws {
        let library = try InMemoryLibrary(label: "review-c1-stacknest")
        defer { library.close() }
        let reference = "/nonexistent/review-c1/StackNest/book.stacknestbook"
        let kept = "/nonexistent/review-c1/kept.cbz"

        await library.apply(
            QooLibraryExportFile(metadata: [reference, kept].map {
                ExportedBookMetadataEntry(bookID: $0, author: "", title: "架空の題", series: "", seriesIndex: "")
            }),
            policies: .all(.merge))

        #expect(library.metadata.isRegistered(bookID: kept))
        #expect(library.metadata.isRegistered(bookID: reference) == false)
    }

    @Test("足す読み込みは、ファイル名から読んだだけの行の本にはメタデータを入れ、ロックした行は書き換えない(C:U12:E2 ―― B:E8 足すの S8)")
    func aMergeImportFillsParsedOnlyRowsButNotLockedOnes() async throws {
        let library = try InMemoryLibrary(label: "review-c1-merge-parsed")
        defer { library.close() }
        let parsed = "/nonexistent/review-c1/[架空工房] 月の庭 1.zip"
        let locked = "/nonexistent/review-c1/locked.zip"
        library.metadata.registerParsedForTesting(bookID: parsed, rules: library.metadataRules.rules)
        #expect(library.metadata.metadata(forBookID: parsed)?.isParsedOnly == true)
        library.metadata.upsertAll([.init(bookID: locked, values: BookMetadataValues(title: "ロックした題"), state: .locked)])

        await library.apply(
            QooLibraryExportFile(metadata: [parsed, locked].map {
                ExportedBookMetadataEntry(bookID: $0, author: "", title: "読み込んだ題", series: "", seriesIndex: "")
            }),
            policies: LibraryImportExportService.ImportPolicies(metadata: .merge))

        #expect(library.metadata.record(forBookID: parsed)?.values.title == "読み込んだ題")
        #expect(library.metadata.record(forBookID: locked)?.values.title == "ロックした題")
    }

    // MARK: - C:U12:E3 保存データの JSON の読み込み(上書き)

    @Test("上書きの読み込みは、その本のブックマークを消してから入れる(同じページでない既存のものも残らない ―― C:U12:E3 の S2)")
    func anOverwriteImportDeletesTheBooksBookmarksFirst() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "review-c1-overwrite-bookmarks")
        let library = try InMemoryLibrary(label: "review-c1-overwrite-bookmarks")
        defer { library.close() }
        #expect(library.bookmarks.addBookmark(bookID: source.book.id, pageIndex: 0, pageKey: source.key(1), name: "手元の 1"))
        #expect(library.bookmarks.addBookmark(bookID: source.book.id, pageIndex: 1, pageKey: source.key(2), name: "手元の 2"))

        await library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(
                bookID: source.book.id, bookmarks: [ExportedBookmark(page: source.key(3), name: "読み込んだ 3")])]),
            policies: LibraryImportExportService.ImportPolicies(bookmarks: .overwrite))

        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.name) == ["読み込んだ 3"])
    }

    @Test("上書きの読み込みは、狭義のレイアウトを入れ替えても、表紙の指定(書き出し用のカバー・コレクション表紙・切り出し位置)は残す(C:U12:E3 の S3〜S7)")
    func anOverwriteImportKeepsTheCoverSettings() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "review-c1-overwrite-covers")
        let library = try InMemoryLibrary(label: "review-c1-overwrite-covers")
        defer { library.close() }
        let anchors = BookRowAnchors.probe(source.book.sourceURL)
        library.layouts.setReadingDirectionOverride(for: source.book, .rightToLeft)
        library.layouts.setCoverPageKey(for: source.book, pageKey: source.key(2), displayName: "002")
        library.layouts.setShelfCoverPageKey(forBookID: source.book.id, anchors: anchors, pageKey: source.key(3), displayName: "003")
        library.layouts.setCoverCropAnchor(forBookID: source.book.id, anchors: anchors, anchor: .end)

        await library.apply(
            QooLibraryExportFile(layouts: [ExportedBookLayoutEntry(
                bookID: source.book.id,
                layout: ExportedBookLayout(readingDirection: nil, forcedDisplayMode: DisplayMode.single.stableID, pageOrder: nil,
                                           pages: nil))]),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite))

        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        #expect(settings.readingDirectionOverride == nil)
        #expect(settings.forcedDisplayMode == .single)
        #expect(settings.coverPageKey == source.key(2))
        #expect(settings.shelfCoverPageKey == source.key(3))
        #expect(settings.coverCropAnchor == .end)
    }

    @Test("ファイルのコレクショングループが空なら、上書きの読み込みでも何も消さない(C:U12:E2・E3 の S9)")
    func anEmptyGroupListDeletesNothingEvenOnOverwrite() async throws {
        let library = try InMemoryLibrary(label: "review-c1-empty-groups")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-c1-empty-groups")
        let book = temporary.file("book.cbz")
        try Data("x".utf8).write(to: book)
        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let collection = try #require(library.collections.createCollection(name: "手元の棚", in: group, items: [pending]))
        let groupsBefore = library.collections.libraries.map(\.id)

        for policy in [LibraryImportExportService.ImportPolicy.merge, .overwrite] {
            await library.apply(QooLibraryExportFile(libraries: []),
                                policies: LibraryImportExportService.ImportPolicies(collections: policy))
        }

        #expect(library.collections.libraries.map(\.id) == groupsBefore)
        #expect(collection.items.map(\.bookID) == [MountTable.normalized(pending.url.path)])
    }

    // MARK: - C:U24:E2 起動時の移行

    @Test("起動時(AppStores の組み立て): メタデータの規則の以前のキー(K21)を規則のファイル(F1)へ引き継いで消す(C:U24:E2 ―― B-2 の E13)")
    func launchCarriesTheLegacyRuleKeysIntoTheRulesFile() throws {
        let legacy = TestDefaultsPool.checkout()
        defer { legacy.release() }
        struct Legacy: Encodable { var id = UUID(); var pattern: String }
        legacy.defaults.set(try JSONEncoder().encode([Legacy(pattern: "@title - @author")]), forKey: "qooViewer.metadata.filenameFormats")

        let harness = try AppStoresHarness(label: "review-c1-legacy-rules") { dependencies in
            dependencies.metadataRulesLegacyDefaults = legacy.defaults
        }
        defer { harness.close() }

        let rules = harness.stores.metadataRulesStore.rules
        let entry = try #require(rules.presetCatalog.entries.first { $0.id == MetadataRulesStore.legacyPresetName })
        #expect(entry.preset.formats.map(\.text) == ["@title - @author"])
        #expect(legacy.defaults.data(forKey: "qooViewer.metadata.filenameFormats") == nil)
    }

    /// 段 7 より前の履歴の 1 行の形(`RecentFilesStore.StoredEntry` と同じ JSON)。
    private struct LegacyRecentEntry: Encodable {
        var path: String
        var isDirectory: Bool
        var bookmark: Data
    }

    @Test("本でないフォルダの掃除は、表 B の E4 と同じに、メタデータ・読書位置・コレクションの登録も消す(C:U24:E3)")
    func theNonBookFolderSweepAlsoRemovesMetadataReadingStateAndCollectionItems() async throws {
        let library = try InMemoryLibrary(label: "review-c1-non-book-sweep")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-c1-non-book-sweep")
        // 書庫が入った棚(本ではないフォルダ)と、画像のフォルダ(本)。
        let shelf = try temporary.directory("shelf")
        try Data("a".utf8).write(to: shelf.appendingPathComponent("01.cbz"))
        let imageFolder = try temporary.directory("images")
        try Data("a".utf8).write(to: imageFolder.appendingPathComponent("001.jpg"))
        let group = try #require(library.collections.libraries.first)
        var pendings: [CollectionStore.PendingItem] = []
        for folder in [shelf, imageFolder] {
            _ = library.metadata.upsert(bookID: folder.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(folder))
            library.context.insert(BookReadingState(bookID: folder.path, lastPageIndex: 1))
            pendings.append(try #require(CollectionStore.makePendingItem(for: folder)))
        }
        try library.context.save()
        let collection = try #require(library.collections.createCollection(name: "棚", in: group, items: pendings))

        let swept = await NonBookFolderSweeper.sweep(
            collectionStore: library.collections, bookmarkStore: library.bookmarks,
            layoutStore: library.layouts, metadataStore: library.metadata, readingStates: library.readingStates)

        #expect(swept == 1)
        let readingStates = { (try? library.context.fetch(FetchDescriptor<BookReadingState>()))?.map(\.bookID) ?? [] }
        #expect(await eventuallyHere {
            collection.items.map(\.bookID) == [imageFolder.path] && readingStates() == [imageFolder.path]
                && !library.metadata.isRegistered(bookID: shelf.path)
        })
        #expect(library.metadata.isRegistered(bookID: imageFolder.path))
    }

    @Test("起動後の最初の設定でページのサムネイルのキャッシュ(F6)が ON なら、上限まで刈り込む(C:U24:E3 ―― B-2 の E13 のキャッシュ)")
    func theFirstConfigurationTrimsAnEnabledPageThumbnailCache() async throws {
        let temporary = try TemporaryDirectory("review-c1-thumbnail-first-on")
        for index in 0..<16 {
            let file = temporary.url.appendingPathComponent(String(format: "%02x/leftover-%02d.png", index, index))
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 16 * 1024).write(to: file)
        }
        let cache = ThumbnailDiskCache(directory: temporary.url)
        let limit = 64 * 1024
        #expect(await cache.totalBytes() > limit)

        await cache.configure(isEnabled: true, maxTotalBytes: limit, generation: 1)

        #expect(await eventually { await cache.totalBytes() <= limit })
    }

    @Test("起動後の最初の設定でファイルブラウザの絵(F7)が OFF なら、残っていた分を消す(C:U24:E3 ―― B-2 の E13 のキャッシュ)")
    func theFirstConfigurationDeletesADisabledFileBrowserCache() async throws {
        let temporary = try TemporaryDirectory("review-c1-file-browser-first-off")
        let directory = temporary.file("cache")
        let leftover = directory.appendingPathComponent("ab/leftover.png")
        try FileManager.default.createDirectory(at: leftover.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: leftover)
        // 起動したときの持ち主(最初の設定を受けていない)。
        let cache = FileBrowserThumbnailDiskCache(directory: directory)

        await cache.configure(isEnabled: false, maxTotalBytes: 10 * 1024 * 1024, generation: 1)

        #expect(await eventually { !FileManager.default.fileExists(atPath: leftover.path) })
    }

    // MARK: - C:U26 キャッシュの削除(E14)・「初期設定に戻す」(表 A の「初」の列)

    private func storeOnePageThumbnail(in cache: ThumbnailDiskCache) async throws -> ThumbnailDiskCache.BookKey {
        await cache.configure(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024, generation: 1)
        let key = ThumbnailDiskCache.BookKey(
            sourceURL: URL(fileURLWithPath: "/nonexistent/review-c1/a"), bookID: "/nonexistent/review-c1/a",
            contrastCorrectionEnabled: false, maxPixelSize: 256)
        let image = try #require(ImageDecoder.decode(PageImageFactory.data(number: 3, fileExtension: "png"), maxPixelSize: 4096))
        await cache.store(image, bookKey: key, pageID: "p1")
        #expect(await cache.totalBytes() > 0)
        return key
    }

    @Test("環境設定「キャッシュ」の削除(removeAll)で、ページのサムネイル(F6)とファイルブラウザの絵(F7)が消える(C:U26:E2・E3 ―― B-2 の E14)")
    func removingEverythingClearsThePageThumbnailAndFileBrowserCaches() async throws {
        let temporary = try TemporaryDirectory("review-c1-remove-caches")
        let thumbnails = ThumbnailDiskCache(directory: temporary.file("thumbnails"))
        let key = try await storeOnePageThumbnail(in: thumbnails)
        let browser = FileBrowserThumbnailDiskCache(
            directory: temporary.file("file-browser"), configuration: .init(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024))
        let browserKey = FileBrowserThumbnailKey(volume: "v", inode: 1, modified: 1, size: 1)
        await browser.store(Data(repeating: 7, count: 4096), for: browserKey)
        #expect(await browser.totalBytes() > 0)

        await thumbnails.removeAll()
        await browser.removeAll()

        #expect(await thumbnails.totalBytes() == 0)
        #expect(await thumbnails.hasThumbnail(bookKey: key, pageID: "p1") == false)
        #expect(await browser.totalBytes() == 0)
        #expect(await browser.data(for: browserKey) == nil)
    }

    @Test("ファイルブラウザの絵のキャッシュ(F7)は、OFF にするとその場で消える(C:U26:E2・E3 ―― B-2 の E14)")
    func turningTheFileBrowserCacheOffDeletesIt() async throws {
        let temporary = try TemporaryDirectory("review-c1-file-browser-off")
        let cache = FileBrowserThumbnailDiskCache(directory: temporary.file("cache"))
        await cache.configure(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024, generation: 1)
        let key = FileBrowserThumbnailKey(volume: "v", inode: 1, modified: 1, size: 1)
        await cache.store(Data(repeating: 7, count: 4096), for: key)
        #expect(await cache.totalBytes() > 0)

        await cache.configure(isEnabled: false, maxTotalBytes: 10 * 1024 * 1024, generation: 2)

        #expect(await eventually { await cache.totalBytes() == 0 })
        #expect(await cache.data(for: key) == nil)
    }

    /// 表 A の「初」の列が「対象外」(と「―」)の、設定・控え・画面の状態・印のキー(K4・K5・K6a・K7・K10・K11・K13・K14・K17・K18・K20)。
    private static let keysEveryResetLeavesAlone: [String] = [
        "qooViewer.pref.networkVolumeStagedReading",              // K4
        "qooViewer.pref.bookmarkSortOption",                      // K5
        "qooViewer.pref.lastCbzExportFolderBookmark.path",        // K6a
        "qooViewer.keyBindings.v1",                               // K7(画面ごとの「初期設定に戻す」では触らない)
        FavoriteLocationStore.defaultsKey,                        // K10
        AutoRenameStore.defaultsKey,                              // K11
        SmartLibraryStore.defaultsKey,                            // K13
        SecretFolderStore.defaultsKey,                            // K14
        "qooViewer.fileBrowser.lastFolderPath",                   // K17a
        "qooViewer.fileBrowser.viewMode",                         // K17b
        "qooViewer.welcome.mode",                                 // K18
        "qooViewer.collections.booksChangedWhileLibraryDisabled", // K20a
    ]

    @Test("環境設定の各画面の「初期設定に戻す」は、表 A の「初」の列が「対象外」のキーに触れず、書き出しの固定の保存先(K6b)は「レイアウト」でだけ消す(C:U26:E3 ―― 表 A の「初」)")
    func paneResetsFollowTheResetColumnOfTableA() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let defaults = suite.defaults
        for key in Self.keysEveryResetLeavesAlone { defaults.set("review-c1", forKey: key) }
        let fixedKeys = ["qooViewer.pref.fixedExportFolderBookmark.cbz.path", "qooViewer.pref.fixedExportFolderBookmark.cbz.panelDirectory"]
        for key in fixedKeys { defaults.set("/nonexistent/review-c1/fixed", forKey: key) }
        let preferences = AppPreferences(defaults: defaults)

        for pane in SettingsPane.allCases where pane != .layout {
            preferences.resetToDefaults(pane)
            for key in fixedKeys {
                #expect(defaults.object(forKey: key) != nil, "\(pane) が K6b を消した: \(key)")
            }
        }
        preferences.resetToDefaults(.layout)

        for key in fixedKeys {
            #expect(defaults.object(forKey: key) == nil, "「レイアウト」が K6b を消さなかった: \(key)")
        }
        for key in Self.keysEveryResetLeavesAlone {
            #expect(defaults.string(forKey: key) == "review-c1", "初期設定に戻すで触れた: \(key)")
        }
    }

    @Test("割り当ての「初期設定に戻す」は、モードごとに既定で上書き保存し、キーを消さない(C:U26:E3 ―― 表 A の「初」の K7)")
    func resettingBindingsOverwritesWithDefaultsInsteadOfRemovingTheKey() {
        let suite = PreferencesSuite(label: "review-c1-binding-reset")
        let store = KeyBindingStore(defaults: suite.defaults)
        store.addKeyBinding(.toggleLoupe, for: .character("j"), in: .fitWidth)
        #expect(suite.defaults.object(forKey: "qooViewer.modeKeyBindings.v1") != nil)

        store.resetToDefaults(in: .fitWidth)

        #expect(suite.defaults.object(forKey: "qooViewer.modeKeyBindings.v1") != nil, "キーを消した")
        #expect(KeyBindingStore(defaults: suite.defaults).modeKeyBindings[.fitWidth] == KeyBindingStore.defaultOverrideKeyBindings)
    }
}
