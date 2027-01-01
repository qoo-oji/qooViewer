import Foundation
import Testing

@testable import qooViewer

/// 記録している本を探して渡す所(`BookOpening.locate`・履歴・並びの次の本・インスペクタ)が、どの画面でも同じ答えになるか。2026-12-27。
@MainActor
struct BookLocatingTests {
    private struct Environment {
        let library: InMemoryLibrary
        let suite = PreferencesSuite(label: "locating")
        let temporary: TemporaryDirectory
        let window = AppState(usesPageListCache: false)
        let preferences: AppPreferences

        init() throws {
            library = try InMemoryLibrary(label: "locating")
            temporary = try TemporaryDirectory("locating")
            preferences = suite.makePreferences()
            window.preferences = preferences
            window.records = library.records
            window.metadataStore = library.metadata
            window.collectionStore = library.collections
        }

        var records: ItemRecords { library.metadata.records }

        func makeFile(_ name: String) throws -> URL {
            let url = temporary.file(name)
            try Data("a".utf8).write(to: url)
            return url
        }

        func makeFolder(_ name: String) throws -> URL {
            let url = temporary.file(name)
            try FixtureFolder.make(at: url, pages: (1...2).map { .init(String(format: "p%02d.png", $0), number: UInt8($0)) })
            return url
        }

        func register(_ url: URL) throws {
            records.register(
                url.path, anchors: BookRowAnchors(bookmarkData: try BookLocatingTests.bookmark(url)), owner: .layout)
        }

        /// `BookOpening.locate` の答え(見つかった URL と、`missing` へ渡った番号と理由)。
        func locate(
            _ paths: [String], purpose: BookOpening.Wait.Purpose = .opening, offersMissing: Bool = true
        ) async -> (urls: [URL], missing: Int?, reason: BookOpenFailure?) {
            var missing: (index: Int, reason: BookOpenFailure)?
            let urls = await BookOpening.locate(
                paths.map { ($0, URL(filePath: $0).lastPathComponent) }, records: records, grants: nil, in: window.opening, purpose: purpose,
                notify: BookOpenFailure.notice(in: window, missing: offersMissing ? { missing = ($0, $1) } : nil))
            return (urls, missing?.index, missing?.reason)
        }

        func makeEditor(_ folderAccess: FolderAccessStore? = nil) -> MetadataEditorModel {
            MetadataEditorModel(
                metadataStore: library.metadata, rulesStore: library.metadataRules,
                stores: .init(collectionStore: library.collections, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
                              metadataStore: library.metadata,
                              folderAccess: folderAccess ?? FolderAccessStore(defaults: suite.defaults), generator: nil),
                preferences: library.preferences, foundMoves: nil, fileSystemChanges: FileSystemChangeCenter(), rulesPicked: MetadataRulesPicked())
        }
    }

    fileprivate static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func same(_ url: URL?, _ other: URL) -> Bool { url.map { PlaceKey($0) } == PlaceKey(other) }

    // MARK: - 判定

    @Test("ブックマークを解いてから見るまでの間に同じボリュームの中で動いた項目は、解き直して動いた先で見つける")
    func aBookMovedDuringTheCheckIsFound() throws {
        let temporary = try TemporaryDirectory("moved-during-check")
        let book = temporary.file("book.cbz")
        let moved = temporary.file("moved.cbz")
        try Data("a".utf8).write(to: book)
        let bookmark = try Self.bookmark(book)
        // 最初に尋ねられた時に動かす(2 回目からは元の場所に無いので何も起きない)。
        let files = ItemStatus.FileProbe { path, followsLink in
            try? FileManager.default.moveItem(at: book, to: moved)
            return ItemStatus.FileProbe.live.errnoAt(path, followsLink)
        }
        let status = ItemStatus.judge(.init(recordedPath: book.path, bookmark: bookmark), volumes: .current(), files: files)
        #expect(Self.same(status.usableURL, moved))
    }

    @Test("「見つかりません」と言うのは、無い・ゴミ箱の中・ボリュームが繋がっていないときだけ")
    func onlyGoneItemsAreMissing() {
        let url = URL(filePath: "/books/a.cbz")
        let all: [ItemStatus] = [
            .present(url), .inTrash(url), .absent, .volumeNotConnected, .notResponding, .noPermission,
            .undetermined(somethingAtRecordedPath: url), .undetermined(somethingAtRecordedPath: nil), .opensFromItsApp(reason: nil),
        ]
        #expect(all.filter(\.isGone) == [.inTrash(url), .absent, .volumeNotConnected])
    }

    @Test("インスペクタの読みは、動いた先の情報とフォルダの大きさを返し、分からない本を「無い」にしない")
    func theInspectorTellsMissingFromUnknown() throws {
        let env = try Environment()
        defer { env.library.close() }
        // 使い捨てボリュームの上で(テストの一時フォルダはコンテナの中 ―― 利用者が入っていないので大きさを数えない場所)。
        guard let volume = DisposableVolume.make(.apfs, "inspector") else { return }
        let folder = volume.url.appendingPathComponent("folder")
        try FixtureFolder.make(at: folder, pages: [.init("p01.png", number: 1)])
        let bookmark = try Self.bookmark(folder)
        let moved = volume.url.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)

        func read(_ path: String, _ bookmark: Data?) -> HomeInspectorBookView.Reading {
            FileSystem.onCurrentThread { HomeInspectorBookView.read(.init(bookID: path, bookmarks: [bookmark].compactMap(\.self)), access: $0) }
        }
        let found = read(folder.path, bookmark)
        #expect(Self.same(found.entry?.url, moved))
        #expect((found.folderSize ?? 0) > 0)

        let gone = read(folder.path, nil)
        #expect(gone.entry == nil)
        #expect(gone.status.isGone)

        let unknown = read(folder.path, Data([0xFF, 0x00]))
        #expect(unknown.entry == nil)
        #expect(!unknown.status.isGone)
    }

    // MARK: - 探して渡す

    @Test("何冊かのうち見つからない本があれば、見つかった本を渡して最初の 1 冊の理由を知らせる。1 冊も無ければ呼び出し側へ番号と理由を渡す")
    func theFirstMissingBookIsNamed() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let first = try env.makeFile("first.cbz")
        let last = try env.makeFile("last.cbz")
        let gone = env.temporary.file("gone.cbz")
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/offline.cbz"

        let all = await env.locate([first.path, last.path])
        #expect(all.urls.map(\.lastPathComponent) == ["first.cbz", "last.cbz"])
        #expect(env.window.viewerNotice == nil)

        let some = await env.locate([first.path, gone.path, offline, last.path])
        #expect(some.urls.map(\.lastPathComponent) == ["first.cbz", "last.cbz"])
        #expect(env.window.viewerNotice?.message == BookOpenFailure.missing.toast(name: "gone.cbz", locale: env.preferences.effectiveLocale))

        let none = await env.locate([offline, gone.path])
        #expect(none.missing == 0)
        #expect(none.reason == .volumeNotConnected)
    }

    @Test("1 冊も渡せない理由が「応答しない」なら、呼び出し側のダイアログではなく窓の知らせにする")
    func aStalledBookIsAnnouncedInTheWindow() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let book = try env.makeFile("stalled.cbz")
        let stall = StallTesting(holding: book)
        defer { stall.release() }
        let locating = FileSystem.$stalling.withValue(stall) { Task { await env.locate([book.path]) } }
        #expect(await eventuallyHere { stall.waitingCount == 1 })
        stall.passStallLimit()
        #expect(await eventuallyHere { env.window.viewerNotice != nil })
        #expect(env.window.viewerNotice?.message == BookOpenFailure.timedOut.toast(name: "stalled.cbz", locale: env.preferences.effectiveLocale))
        let answer = await locating.value
        #expect(answer.urls.isEmpty)
        #expect(answer.missing == nil)
    }

    @Test("記録のある本を Finder で動かしても、探して渡す所・並びの次の本・履歴・開いている本を示す所のどれも動いた先を渡す")
    func everyScreenFollowsAMovedBook() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let shown = try env.makeFolder("a")
        let book = try env.makeFolder("b")
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        await history.recordInBackground(url: book).value
        let entry = try #require(history.entries.first)
        try env.register(shown)

        let sequence = try #require(BookSequence(entries: [.file(path: shown.path), .file(path: book.path)], position: 0))
        env.window.opening.open(request: BookOpenRequest(shown, sequence: sequence))
        await env.window.opening.openTask?.value
        let moved = env.temporary.file("moved-b")
        try FileManager.default.moveItem(at: book, to: moved)

        #expect(Self.same(await env.locate([book.path]).urls.first, moved))
        #expect(Self.same(try await history.resolveForOpening(entry).get(), moved))
        // メタデータの編集(Finder で表示・ファイルブラウザで表示・コレクションに登録)。
        let editor = env.makeEditor()
        #expect(Self.same(await editor.locate([book.path], purpose: .revealing, notify: { _, _ in }).first, moved))

        // 開いている本。
        let movedShown = env.temporary.file("moved-a")
        try FileManager.default.moveItem(at: shown, to: movedShown)
        let revealed: URL = await withCheckedContinuation { continuation in
            env.window.locateCurrentBook(nil) { url, _ in continuation.resume(returning: url) }
        }
        #expect(Self.same(revealed, movedShown))

        env.window.opening.openSibling(of: shown, forward: true)
        await env.window.opening.sequenceTask?.value
        await env.window.opening.openTask?.value
        #expect(Self.same(env.window.currentBook?.sourceURL, moved))
    }

    @Test("メタデータの編集は、見つかった本だけを渡し、見つからない最初の 1 冊の理由を知らせる(2026-12-27 までは記録したパスのまま進んだ)")
    func theEditorSkipsMissingBooks() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let first = try env.makeFile("first.cbz")
        let trashed = try env.temporary.directory(".Trash").appendingPathComponent("trashed.cbz")
        try Data("a".utf8).write(to: trashed)
        var notices: [String] = []
        let urls = await env.makeEditor().locate([trashed.path, first.path, env.temporary.file("gone.cbz").path], purpose: .locating) { message, noneFound in
            notices.append(message)
            #expect(!noneFound)
        }
        #expect(urls.map(\.lastPathComponent) == ["first.cbz"])
        #expect(notices == [BookOpenFailure.inTrash.toast(name: "trashed.cbz", locale: env.library.preferences.effectiveLocale)])
    }

    @Test("場所を読めない本は、示すだけなら記録したパスで答え、開く・コピーするなら理由を返す。外してあるボリュームの本は、どちらでもそう言う")
    func anUnreadableBookIsRevealedAtItsRecordedPath() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let unreadable = env.temporary.file("unreadable.cbz").path
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/offline.cbz"
        for path in [unreadable, offline] {
            env.records.register(path, anchors: BookRowAnchors(bookmarkData: Data([0xFF, 0x00])), owner: .layout)
        }
        #expect(await env.locate([unreadable], purpose: .revealing).urls.map(\.path) == [unreadable])
        for purpose in [BookOpening.Wait.Purpose.opening, .locating] {
            let answer = await env.locate([unreadable], purpose: purpose)
            #expect(answer.urls.isEmpty)
            #expect(answer.reason == .unreadable)
        }
        for purpose in [BookOpening.Wait.Purpose.opening, .revealing] {
            #expect(await env.locate([offline], purpose: purpose).reason == .volumeNotConnected)
        }
    }

    @Test("「Finder で表示」の種別は、許可の外で読めなければ名前から決める。無い項目は「無い」")
    func theKindOfAnUnreadableItemComesFromItsName() async throws {
        let temporary = try TemporaryDirectory("reveal-kind")
        let locked = try temporary.directory("locked")
        try FileManager.default.createDirectory(at: locked.appendingPathComponent("folder"), withIntermediateDirectories: false)
        try Data().write(to: locked.appendingPathComponent("book.cbz"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        #expect(await FinderReveal.isDirectory(at: locked.appendingPathComponent("folder")) == .success(true))
        #expect(await FinderReveal.isDirectory(at: locked.appendingPathComponent("book.cbz")) == .success(false))
        #expect(await FinderReveal.isDirectory(at: temporary.file("gone.cbz")) == .failure(.missing))
    }

    @Test("起動直後、ブックマークの無い本は、それを覆うフォルダの許可の解決を待ってから探す(履歴・メタデータの編集)")
    func everyEntryWaitsForTheFolderGrant() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let granted = try env.temporary.directory("granted")
        let book = granted.appendingPathComponent("book.cbz")
        try Data("a".utf8).write(to: book)
        #expect(await FolderAccessStore(defaults: env.suite.defaults).add(url: granted))
        env.library.records.insert(RecentBookRow(bookID: book.path, openedAt: Date(), isDirectory: false), anchors: nil)
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        let entry = try #require(history.entries.first)

        // 止めるのは許可の解決だけ(本を読む側は止めない)。
        let stall = StallTesting(holding: granted)
        defer { stall.release() }
        let access = FileSystem.$stalling.withValue(stall) { FolderAccessStore(defaults: env.suite.defaults) }
        history.folderAccess = access
        let editor = env.makeEditor(access)
        var found: [String] = []
        let opening = history.resolveForOpening(entry, reportingTo: env.window, replacesBook: false) { url, _ in found.append(url.path) }
        let editing = Task { found += await editor.locate([book.path], purpose: .opening, notify: { _, _ in }).map(\.path) }
        #expect(await eventuallyHere { env.window.opening.openWaitPurpose == .opening && stall.waitingCount == 1 })
        // 許可を待たなければ、この確かめと同じくもう答えている。
        #expect(await StoredBookLocator.check([.init(bookID: book.path)])[0].status.usableURL != nil)
        #expect(found.isEmpty)

        stall.release()
        await opening.value
        await editing.value
        #expect(found == [book.path, book.path])
    }

    /// ボリュームの名前を変えた後の状態: 記録したパスのボリューム名は今のマウントに無く、ブックマークは今の場所に解ける(実物の名前を変えた
    /// 計測は 2027-01-01、計画 book-check-plan の表 7)。
    @Test("名前を変えたボリュームの本は、履歴・並びの次の本・起動時の付け替えのどれもブックマークで今の場所を見つける")
    func booksOnARenamedVolumeAreFollowed() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let shown = try env.makeFolder("a")
        let (book, gone) = (try env.makeFolder("b"), try env.makeFolder("c"))
        let oldVolume = "/Volumes/qooViewer-old-name-\(UUID().uuidString)"
        for url in [book, gone] {
            env.library.records.insert(
                RecentBookRow(bookID: oldVolume + "/" + url.lastPathComponent, openedAt: Date(), isDirectory: true),
                anchors: .probe(url))
        }
        let offline = oldVolume + "/offline.cbz"
        env.library.records.insert(RecentBookRow(bookID: offline, openedAt: Date(), isDirectory: false), anchors: nil)
        let old = oldVolume + "/b"
        _ = env.library.metadata.upsert(bookID: old, author: "A", title: "T", series: "", seriesIndex: "", anchors: nil)

        let moved = await ExternalMoveSweeper.movedBooks(
            collectionStore: env.library.collections, bookmarkStore: env.library.bookmarks, layoutStore: env.library.layouts,
            metadataStore: env.library.metadata, folderAccess: FolderAccessStore(defaults: env.suite.defaults),
            records: env.library.records, skipsCollectionBooks: true)
        #expect(moved.first { $0.from.path == old }.map { Self.same($0.to, book) } == true)
        #expect(!moved.contains { $0.from.path == offline })

        try FileManager.default.removeItem(at: gone)
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        history.scheduleRefresh()
        #expect(await eventuallyHere { !history.entries.contains { $0.path == oldVolume + "/c" } && !history.isRefreshing })
        #expect(history.entries.contains { Self.same(URL(filePath: $0.path), book) })
        #expect(history.entries.contains { $0.path == offline })
        #expect(!history.entries.contains { $0.path == old })

        let sequence = try #require(BookSequence(entries: [.file(path: shown.path), .file(path: old)], position: 0))
        env.window.opening.open(request: BookOpenRequest(shown, sequence: sequence))
        await env.window.opening.openTask?.value
        env.window.opening.openSibling(of: shown, forward: true)
        await env.window.opening.sequenceTask?.value
        await env.window.opening.openTask?.value
        #expect(Self.same(env.window.currentBook?.sourceURL, book))
    }

    @Test("消した本を示そうとすると、履歴からでも開いている本でも理由を知らせる。履歴から頼んだときは行も消える")
    func aMissingBookIsExplained() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let book = try env.makeFolder("book")
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        await history.recordInBackground(url: book).value
        let entry = try #require(history.entries.first)
        env.window.opening.open(request: BookOpenRequest(book))
        await env.window.opening.openTask?.value
        try FileManager.default.removeItem(at: book)
        let message = BookOpenFailure.missing.toast(name: "book", locale: env.preferences.effectiveLocale)

        env.window.locateCurrentBook(nil) { _, _ in Issue.record("消した本を示した") }
        #expect(await eventuallyHere { env.window.viewerNotice?.message == message })

        env.window.postViewerNotice("-")
        await history.resolveForOpening(entry, reportingTo: env.window, replacesBook: false, purpose: .revealing) { _, _ in
            Issue.record("消した本を示した")
        }.value
        #expect(env.window.viewerNotice?.message == message)
        #expect(history.entries.isEmpty)
    }

    @Test("コレクションから開いた後にアプリの中で移した本へも、「次の本へ」で進める")
    func theListFollowsABookMovedAfterOpening() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let first = try env.makeFolder("a")
        let second = try env.makeFolder("b")
        let group = try #require(env.library.collections.libraries.first)
        let pending = [first, second].map { CollectionStore.PendingItem(url: $0, bookmarkData: Data(), title: "t", identifier: nil) }
        let collection = try #require(env.library.collections.createCollection(name: "c", in: group, items: pending))
        let items = env.library.collections.items(in: collection)
        let sequence = try #require(BookSequence(entries: items.map { .collectionItem(id: $0.id, path: $0.bookID) }, position: 0))
        env.window.opening.open(request: BookOpenRequest(first, sequence: sequence))
        await env.window.opening.openTask?.value

        let moved = env.temporary.file("moved")
        try FileManager.default.moveItem(at: second, to: moved)
        let relocator = BookRecordRelocator(
            bookmarkStore: env.library.bookmarks, layoutStore: env.library.layouts, metadataStore: env.library.metadata,
            collectionStore: env.library.collections, records: env.library.records)
        await relocator.apply(FileSystemChange(relocations: [.init(from: second, to: moved)])).value

        env.window.opening.openSibling(of: first, forward: true)
        await env.window.opening.sequenceTask?.value
        await env.window.opening.openTask?.value
        #expect(Self.same(env.window.currentBook?.sourceURL, moved))
    }

    // MARK: - 履歴の行

    @Test("場所を読めない本の行は、裏の確かめでも開こうとしても残り、場所を示すときは記録したパスを渡す")
    func historyKeepsRowsItCannotJudge() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let unknown = env.temporary.file("unknown.cbz")
        let gone = try env.makeFile("gone.cbz")
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        await history.recordInBackground(url: gone).value
        env.library.records.insert(
            RecentBookRow(bookID: unknown.path, openedAt: Date(), isDirectory: false),
            anchors: BookRowAnchors(bookmarkData: Data([0xFF, 0x00])))
        try FileManager.default.removeItem(at: gone)

        history.scheduleRefresh()
        // 消えた本の行が落ちたら、確かめは済んでいる。
        #expect(await eventuallyHere { !history.entries.contains { $0.path == gone.path } && !history.isRefreshing })
        #expect(history.entries.map(\.path) == [unknown.path])

        let entry = try #require(history.entries.first)
        #expect(await history.resolveForOpening(entry) == .failure(.unreadable))
        #expect(history.entries == [entry])

        var revealed: [URL] = []
        await history.resolveForOpening(entry, reportingTo: env.window, replacesBook: false) { url, _ in revealed.append(url) }.value
        #expect(revealed.isEmpty)
        await history.resolveForOpening(entry, reportingTo: env.window, replacesBook: false, purpose: .revealing) { url, _ in
            revealed.append(url)
        }.value
        #expect(revealed.map(\.path) == [unknown.path])
    }

    @Test("作業の間は「無い」と見えた本の行を消さず、終わったら確かめ直して消す(裏の確かめと、履歴から開くときの両方)")
    func aRowIsKeptWhileItemsAreBeingMoved() async throws {
        let env = try Environment()
        defer { env.library.close() }
        let book = try env.makeFile("book.cbz")
        let history = RecentFilesStore(defaults: env.suite.defaults, records: env.records)
        await history.recordInBackground(url: book).value
        let entry = try #require(history.entries.first)
        let work = RunningWorkRegistry()
        var askedCount = 0
        history.pendingMoves = {
            askedCount += 1
            return work.isRunning(.operation) ? Task { await work.waitUntilIdle(.operation) } : nil
        }
        let (first, second) = (Gate(), Gate())
        RunningWorkRegistry.$current.withValue(work) {
            for gate in [first, second] { RunningWorkRegistry.start(.operation) { await gate.wait() } }
        }
        try FileManager.default.removeItem(at: book)

        history.scheduleRefresh()
        #expect(await eventuallyHere { askedCount >= 1 && !history.isRefreshing })
        #expect(history.entries == [entry])
        #expect(await history.resolveForOpening(entry) == .failure(.missing))
        #expect(history.entries == [entry])

        first.open()
        #expect(work.isRunning(.operation))
        second.open()
        #expect(await eventuallyHere { history.entries.isEmpty })
    }

    @Test("続けて頼んだ付け替えは順に当たり、済めば残りが無くなる(消しただけの変更の後も)。その間は履歴が行を消さない")
    func relocationsStayInOrderAndSettle() async throws {
        let harness = try AppStoresHarness(label: "relocations-settle")
        defer { harness.close() }
        let history = harness.stores.recentFiles
        let (first, second, third) = (harness.temporary.file("1.cbz"), harness.temporary.file("2.cbz"), harness.temporary.file("3.cbz"))
        try Data("a".utf8).write(to: first)
        await history.recordInBackground(url: first).value
        #expect(history.pendingMoves() == nil)

        try FileManager.default.moveItem(at: first, to: third)
        await harness.report(FileSystemChange(relocations: [.init(from: first, to: second)]))
        await harness.report(FileSystemChange(relocations: [.init(from: second, to: third)]))
        let pending = try #require(history.pendingMoves())
        await pending.value
        #expect(history.entries.map(\.path) == [third.path])
        #expect(history.pendingMoves() == nil)

        await harness.report(FileSystemChange(replaced: [harness.temporary.file("other.cbz")]))
        await harness.stores.lastFileSystemChangeHandling?.value
        #expect(history.pendingMoves() == nil)
    }

    // MARK: - ページを指定して開く

    @Test("ページの鍵で開く位置が決まる(フォルダの本は画像のパス、書庫の本は本の中の名前)")
    func thePageKeyDecidesWhereABookOpens() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        let folder = try await harness.makeBook(pageCount: 6)
        #expect(folder.pages[4].sortKey == folder.pages[4].id)
        #expect(await harness.open(folder, initialPageKey: folder.pages[4].sortKey).currentIndex == 4)
        harness.close()
        // 動いたフォルダの本: 記録したページの鍵(絶対パス)を今の場所のものにして渡す(ブックマークの編集)。
        let old = "/elsewhere/book"
        let recorded = folder.pages[2].sortKey.replacingOccurrences(of: folder.sourceURL.path, with: old)
        let key = try #require(PageKeyRelocation.relocated(recorded, fromBookID: old, toBookID: folder.sourceURL.path))
        #expect(await harness.open(folder, initialPageKey: key).currentIndex == 2)
        harness.close()

        var archive = folder
        archive.pages = folder.pages.enumerated().map { index, page in
            PageRef(id: "/books/a.cbz#\(index).png", sortKey: "\(index).png", source: page.source)
        }
        #expect(await harness.open(archive, initialPageKey: "3.png").currentIndex == 3)
    }
}

/// 本の場所を探す速さ(結果は添付で見る。時間は合否にしない)。ブックマークの解決を 5 万回続けて macOS の係を占めるので、本体の組と
/// 一緒に流すと、並んで走るテストの読み取りが 30 秒待たされて「応答しない」に落ちる(2026-12-28 の CI。保存データの読み込みの 2 件)。
@MainActor
struct BookLocatingTimingTests {
    @Test("1 万冊の材料作りと確かめの時間")
    func locatingManyBooks() async throws {
        let library = try InMemoryLibrary(label: "locating-many")
        defer { library.close() }
        let records = library.metadata.records
        let temporary = try TemporaryDirectory("locating-many")
        var anchors: [String: BookRowAnchors?] = [:]
        for index in 0..<10_000 {
            let url = temporary.file("\(index).cbz")
            try Data().write(to: url)
            anchors[url.path] = BookRowAnchors(bookmarkData: try BookLocatingTests.bookmark(url))
        }
        records.register(anchors, owner: .layout, recording: .kept)
        let paths = Array(anchors.keys)
        let clock = ContinuousClock()
        var lines: [String] = []
        for _ in 0..<5 {
            var found = 0
            let time = await clock.measure {
                let materials = await StoredBookLocator.materials(forBookIDs: paths, records: records)
                found = await StoredBookLocator.check(materials).count { $0.status.usableURL != nil }
            }
            #expect(found == paths.count)
            lines.append("\(time)")
        }
        Attachment.record(lines.joined(separator: "\n"), named: "locating-10000.txt")
    }
}
