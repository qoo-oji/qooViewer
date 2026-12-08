import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 本を開く経路の登録(計画 docs/plans/file-identity-plan-2026-12-06.md §5 = 段 3 の 1 つ目)。仕様 §2: 受けた本は実体のパスで開いて
/// 記録し、断った本(リンク・エイリアスそのもの、ゴミ箱の中)は開くが記録を残さない。
@MainActor
struct OpenIdentityTests {
    private struct Environment {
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

        func makeAppState() -> AppState {
            let state = AppState(isPrivateWindow: false, usesPageListCache: false)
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

        func makeFolder(at directory: URL) throws {
            try FixtureFolder.make(at: directory, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2)])
        }

        func open(_ url: URL, in state: AppState) async {
            state.open(request: BookOpenRequest(url))
            await state.openTask?.value
        }
    }

    @Test("途中にリンクがあるパスで開いた本は、実体のパスで開き(ページの鍵も)、そのパスで記録する")
    func openingThroughALinkUsesTheRealPath() async throws {
        let env = try Environment("open-identity-link")
        defer { env.close() }
        let shelf = try env.temporary.directory("shelf")
        let book = shelf.appendingPathComponent("book", isDirectory: true)
        try env.makeFolder(at: book)
        let link = env.temporary.file("via")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)
        let state = env.makeAppState()

        await env.open(link.appendingPathComponent("book", isDirectory: true), in: state)

        let shown = try #require(state.currentBook)
        #expect(shown.id == book.path)
        #expect(shown.pages.allSatisfy { $0.sortKey.hasPrefix(book.path + "/") })
        #expect(shown.unregisteredReason == nil)
        #expect(!shown.leavesNoRecord)
        #expect(env.library.fileRecords.record(forPath: book.path) != nil)
    }

    @Test("リンクそのもの・ゴミ箱の中の本は開くが、記録を残さない(記録・履歴なし、理由つき)")
    func linksAndTrashOpenWithoutRecords() async throws {
        let env = try Environment("open-identity-refused")
        defer { env.close() }
        let book = env.temporary.file("book")
        try env.makeFolder(at: book)
        let link = env.temporary.file("book-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book)
        // ゴミ箱の判定はパスの綴りだけで見る(本物のゴミ箱には触れない)。
        let trashed = try env.temporary.directory(".Trash").appendingPathComponent("old", isDirectory: true)
        try env.makeFolder(at: trashed)

        for (url, reason) in [(link, FileRegistration.Refusal.symbolicLink), (trashed, .inTrash)] {
            let state = env.makeAppState()
            await env.open(url, in: state)
            let shown = try #require(state.currentBook, "\(reason): \(state.errorMessage ?? "-") \(state.viewerNotice.map { "\($0)" } ?? "-")")
            #expect(shown.unregisteredReason == reason)
            #expect(shown.leavesNoRecord)
            #expect(shown.showsAsPrivateBook)
            #expect(NoRecordReason(shown: shown) == (reason == .inTrash ? .trash : .link))
        }
        #expect(env.library.fileRecords.allPaths.isEmpty)
        await env.recentFiles.waitForPendingRecords()
        #expect(env.recentFiles.entries.isEmpty)
    }

    @Test("記録を残さない理由の文は、ゴミ箱とリンクで分かれる")
    func noticesNameTheReason() throws {
        let locale = Locale(identifier: "en")
        var book = MangaBook(id: "/x/book", title: "book", sourceURL: URL(filePath: "/x/book", directoryHint: .isDirectory), pages: [])
        book.unregisteredReason = .inTrash
        #expect(ViewerView.nothingIsRecordedNotice(isPrivateWindow: false, book: book, locale: locale)
            == "Nothing is saved for items in the Trash.")
        book.unregisteredReason = .alias
        #expect(ViewerView.nothingIsRecordedNotice(isPrivateWindow: false, book: book, locale: locale)
            == "Nothing is saved for links or aliases.")
    }

    // MARK: - 移した本を開いたときの追従(以前の 4 つの reconcileBookIDIfMoved)

    @Test("Finder で移した本を開くと、同定の記録の inode で元のパスを見つけ、4 つのストア・読書位置・ページの鍵・コレクションの題名が付いてくる")
    func reopeningAMovedBookFollowsEverything() async throws {
        let env = try Environment("open-identity-follow")
        defer { env.close() }
        let original = env.temporary.file("book-a")
        try FixtureFolder.make(at: original, pages: (1...3).map { .init(String(format: "%03d.png", $0), number: UInt8($0)) })
        let state = env.makeAppState()
        await env.open(original, in: state)
        let opened = try #require(state.currentBook)
        // ページごとの指定・ブックマーク・読書位置・コレクションの登録(どれもパスとページの鍵で持つ)。
        let second = opened.pages[1].sortKey
        env.library.layouts.setPageLayoutState(for: opened, pageKey: second, state: .single)
        #expect(env.library.bookmarks.addBookmark(bookID: opened.id, pageIndex: 1, pageKey: second, name: "p2", fileNodeIdentifier: nil))
        let reading = BookReadingState(bookID: opened.id)
        reading.lastPageKey = second
        env.library.context.insert(reading)
        try env.library.context.save()
        let target = try #require(env.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: original))
        let collection = try #require(env.library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: [pending]))
        state.closeBook()

        let moved = env.temporary.file("book-a-renamed")
        try FileManager.default.moveItem(at: original, to: moved)
        await env.open(moved, in: state)

        #expect(state.currentBook?.id == moved.path)
        #expect(env.library.layouts.pageOverrides(forBookID: moved.path).map(\.pageKey) == ["\(moved.path)/002.png"])
        #expect(env.library.bookmarks.bookmarks(forBookID: moved.path).map(\.pageKey) == ["\(moved.path)/002.png"])
        let states = try env.library.context.fetch(FetchDescriptor<BookReadingState>())
        #expect(states.map(\.bookID) == [moved.path])
        #expect(states.map(\.lastPageKey) == ["\(moved.path)/002.png"])
        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [moved.path])
        // 表示名も新しいフォルダ名へ追従する(カバー下のキャプションに古い名前が残らない)。
        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.title) == ["book-a-renamed"])
        #expect(env.library.fileRecords.record(forPath: moved.path) != nil)
        #expect(env.library.fileRecords.record(forPath: original.path) == nil)
    }

    @Test("名前を変えた書庫の表示名は、登録時と同じ規則(拡張子を落とす)で付け直される")
    func aRenamedArchiveKeepsTheRegistrationTitleRule() async throws {
        let env = try Environment("open-identity-archive")
        defer { env.close() }
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: 1))
        let original = env.temporary.file("volume-01.cbz")
        try builder.write(to: original)
        let target = try #require(env.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: original))
        let collection = try #require(env.library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: [pending]))
        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.title) == ["volume-01"])

        let renamed = env.temporary.file("volume-02.cbz")
        try FileManager.default.moveItem(at: original, to: renamed)
        let state = env.makeAppState()
        await env.open(renamed, in: state)

        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [renamed.path])
        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.title) == ["volume-02"])
    }

    @Test("inode の合わない別の本を開いても、登録も表示名も書き換えない")
    func anUnrelatedBookLeavesTheEntryAlone() async throws {
        let env = try Environment("open-identity-other")
        defer { env.close() }
        let registered = env.temporary.file("book-a")
        let other = env.temporary.file("book-b")
        try env.makeFolder(at: registered)
        try env.makeFolder(at: other)
        let target = try #require(env.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: registered))
        let collection = try #require(env.library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: [pending]))

        let state = env.makeAppState()
        await env.open(other, in: state)

        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [registered.path])
        #expect(env.library.collections.items(inCollectionID: collection.id).map(\.title) == ["book-a"])
        #expect(env.library.fileRecords.allPaths == [registered.path, other.path])
    }

    // MARK: - 本へ届くブックマーク(段 3 の 3 つ目)

    @Test("保存データだけの本・コレクションの本へ届くブックマークは、同定の記録のものを先に使う")
    func reachingABookUsesTheRecordFirst() async throws {
        let env = try Environment("open-identity-reach")
        defer { env.close() }
        let original = env.temporary.file("before.cbz")
        try Data("x".utf8).write(to: original)
        let bookmark = try original.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        // 行には手がかりが無い(または古い)。記録だけが今のブックマークを持つ。
        env.library.layouts.setForcedDisplayMode(for: MangaBook(id: original.path, title: "before", sourceURL: original, pages: []), .single)
        env.library.fileRecords.register(.init(path: original.path, isDirectory: false, bookmark: bookmark, node: nil))
        let moved = env.temporary.file("after.cbz")
        try FileManager.default.moveItem(at: original, to: moved)

        let material = StoredBookLocator.material(forBookID: original.path, savedData: env.library.savedData)
        #expect(material.bookmarks.first == bookmark)
        guard case .found(let url) = await StoredBookLocator.resolve(material, purpose: .background) else {
            Issue.record("記録のブックマークで見つからなかった"); return
        }
        #expect(url.path == moved.path)

        let pending = CollectionStore.PendingItem(url: original, bookmarkData: Data([1, 2, 3]), title: "before", identifier: nil)
        let target = try #require(env.library.collections.libraries.first)
        let collection = try #require(env.library.collections.createCollection(name: "Series", inLibraryID: target.id, items: [pending]))
        let item = try #require(env.library.collections.items(inCollectionID: collection.id).first)
        #expect(env.library.collections.bookmarkData(forItemID: item.id) == bookmark)
    }
}
