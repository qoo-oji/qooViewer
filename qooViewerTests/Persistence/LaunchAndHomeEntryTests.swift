import Foundation
import Testing

@testable import qooViewer

/// `ContentView`・ホームの画面の中にあった処理を `AppState`・`WelcomeLibraryState` へ取り出した所を、画面が呼ぶ入口から確かめる(2026-12-08、
/// 保存データの読み書きの共通化の段 5g ―― 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g11・g12・g14)。
///
/// - 前回の本(g12、台帳 C:U3:文脈・C:U27:E1・B:E13:控え の K9): シークレットウインドウでは開き直さない・開いた本を書く(シークレット・
///   記録を残さない本・キーでないウインドウでは書かない)・以前の版のブックマークの記録から開き直す。
/// - 起動時の見つからない本(g11、台帳 C:U24:E3・B:E13:S9 の「尋ねる」): 消さずに尋ねる。シークレットウインドウ・設定 OFF・待つ間に OFF なら尋ねない。
/// - ホームメニューのコレクションの削除・外す(g14、台帳 C:U22 の E3・E10): 出ているものだけ・同期中は断る・⌘Z で戻る。
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct LaunchAndHomeEntryTests {
    private struct Environment {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let temporary: TemporaryDirectory
        /// AppState は履歴を弱く持つので、ここで持つ。
        let recentFiles: RecentFilesStore

        init(_ label: String) throws {
            library = try InMemoryLibrary(label: label)
            suite = PreferencesSuite(label: label)
            preferences = suite.makePreferences()
            temporary = try TemporaryDirectory(label)
            recentFiles = RecentFilesStore(defaults: suite.defaults)
        }

        func close() { library.close() }

        func makeAppState(isPrivate: Bool = false) -> AppState {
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

        func makeFolder(_ name: String) throws -> URL {
            let directory = temporary.file(name)
            try FixtureFolder.make(at: directory, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2)])
            return directory
        }
    }

    // MARK: - 前回の本(g12)

    @Test("台帳 C:U3:文脈: 起動時の「前回の本を開き直す」はシークレットウインドウでは行わず、通常のウインドウでは開き直す")
    func theLastBookIsReopenedOnlyInARegularWindow() async throws {
        let env = try Environment("launch-reopen")
        defer { env.close() }
        let book = try env.makeFolder("前回の本")
        LastActiveBookStore.record(url: book, defaults: env.suite.defaults)

        let privateState = env.makeAppState(isPrivate: true)
        #expect(privateState.reopenLastActiveBookAtLaunch(
            opensLastBook: true, readingStates: env.library.readingStates, deadline: TestPatience.condition,
            defaults: env.suite.defaults) == nil, "シークレットウインドウで開き直した")
        #expect(privateState.currentBook == nil)

        let regular = env.makeAppState()
        #expect(regular.reopenLastActiveBookAtLaunch(
            opensLastBook: false, readingStates: env.library.readingStates, deadline: TestPatience.condition,
            defaults: env.suite.defaults) == nil, "設定が OFF なのに開き直した")
        let reopening = try #require(regular.reopenLastActiveBookAtLaunch(
            opensLastBook: true, readingStates: env.library.readingStates, deadline: TestPatience.condition,
            defaults: env.suite.defaults))
        await reopening.value
        await regular.openTask?.value
        #expect(regular.currentBook?.sourceURL.path == book.path)
    }

    @Test("台帳 B:E13:控え の K9: 以前の版の記録(ブックマーク)からも、起動時に前回の本を開き直す")
    func theLastBookIsReopenedFromALegacyBookmark() async throws {
        let env = try Environment("launch-reopen-legacy")
        defer { env.close() }
        let book = try env.makeFolder("前回の本")
        let data = try book.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        env.suite.defaults.set(data, forKey: "qooViewer.lastActiveBookBookmark")
        #expect(LastActiveBookStore.recorded(defaults: env.suite.defaults) == .legacyBookmark(data), "前提: 以前の版の記録だけがある")

        let state = env.makeAppState()
        let reopening = try #require(state.reopenLastActiveBookAtLaunch(
            opensLastBook: true, readingStates: env.library.readingStates, deadline: TestPatience.condition,
            defaults: env.suite.defaults))
        await reopening.value
        await state.openTask?.value
        #expect(state.currentBook.map { MountTable.normalized($0.sourceURL.path) } == MountTable.normalized(book.path))
    }

    @Test("台帳 C:U27:E1: 開いた本は、キーウインドウのときに「前回の本」として書く(シークレットウインドウ・記録を残さない本・キーでないウインドウ・確かめる前のウインドウでは書かない)。本が無ければ記録を消す")
    func theOpenBookIsRecordedAsTheLastBook() async throws {
        let env = try Environment("launch-record")
        defer { env.close() }
        let book = try env.makeFolder("開いた本")
        let defaults = env.suite.defaults

        let privateState = env.makeAppState(isPrivate: true)
        privateState.open(request: BookOpenRequest(book))
        await privateState.openTask?.value
        privateState.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: true, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil, "シークレットウインドウの本を書いた")

        let state = env.makeAppState()
        state.open(request: BookOpenRequest(book))
        await state.openTask?.value
        state.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: true, isKeyWindow: false, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil, "キーでないウインドウの本を書いた")
        state.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: false, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil, "確かめる前のウインドウの本を書いた")
        state.recordLastActiveBook(opensLastBook: false, isConfirmedLegitimateWindow: true, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil, "設定が OFF なのに書いた")
        state.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: true, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .path(book.path))

        // 記録を残さない本(シークレットフォルダの本など ―― leavesNoRecord)は書かず、前の記録も消さない。
        state.currentBook?.isInSecretFolder = true
        state.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: true, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .path(book.path))

        // 本を閉じたら(ホームを見て終われば、次もホームから)記録を消す。
        state.closeBook()
        state.recordLastActiveBook(opensLastBook: true, isConfirmedLegitimateWindow: true, isKeyWindow: true, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil)
    }

    // MARK: - 起動時の見つからない本(g11)

    @Test("台帳 C:U24:E3・B:E13:S9: 起動時の見つからない本は消さずに尋ねる(シークレットウインドウ・設定 OFF・待つ間に機能 OFF なら尋ねない)")
    func missingBooksAreOfferedNotRemovedAtLaunch() async throws {
        let env = try Environment("launch-missing")
        defer { env.close() }
        let collections = env.library.collections
        let book = try env.makeFolder("無くなる本")
        let shelf = try #require(collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let collection = try #require(collections.createCollection(name: "棚", inLibraryID: shelf.id, items: [pending]))
        try FileManager.default.removeItem(at: book)
        collections.scheduleExistenceRefresh()
        env.preferences.offersRemovingMissingCollectionBooks = true

        #expect(env.makeAppState(isPrivate: true).offerMissingBookSweepAtLaunch(
            preferences: env.preferences, collectionStore: collections) == nil, "シークレットウインドウで尋ねた")

        let state = env.makeAppState()
        let offer = try #require(state.offerMissingBookSweepAtLaunch(preferences: env.preferences, collectionStore: collections))
        await offer.value
        let sweep = try #require(state.pendingMissingBookSweep, "見つからない本を尋ねない")
        #expect(!sweep.isEmpty)
        #expect(collections.itemCount(inCollectionID: collection.id) == 1, "尋ねる前に消した")

        // 設定が OFF なら尋ねない。
        let off = env.makeAppState()
        env.preferences.offersRemovingMissingCollectionBooks = false
        #expect(off.offerMissingBookSweepAtLaunch(preferences: env.preferences, collectionStore: collections) == nil)
        env.preferences.offersRemovingMissingCollectionBooks = true

        // 待つ間にコレクション機能を OFF にしたら尋ねない。
        let waiting = env.makeAppState()
        collections.scheduleExistenceRefresh()
        let late = try #require(waiting.offerMissingBookSweepAtLaunch(preferences: env.preferences, collectionStore: collections))
        env.preferences.libraryFeatureEnabled = false
        await late.value
        #expect(waiting.pendingMissingBookSweep == nil, "待つ間に機能を OFF にしたのに尋ねた")
    }

    // MARK: - ホームメニューのコレクションの削除・外す(g14)

    @Test("台帳 C:U22:E3・E10: ホームメニューの「コレクションを削除」は、いま出ているものだけを確かめて消し(残らなければ鳴らす)、⌘Z で戻る")
    func theHomeMenuDeletesShownCollectionsUndoably() throws {
        let env = try Environment("home-menu-delete")
        defer { env.close() }
        let collections = env.library.collections
        let shelf = try #require(collections.libraries.first)
        let firstItem = try #require(CollectionStore.makePendingItem(for: try env.makeFolder("a")))
        let secondItem = try #require(CollectionStore.makePendingItem(for: try env.makeFolder("b")))
        let shown = try #require(collections.createCollection(name: "出ている", inLibraryID: shelf.id, items: [firstItem]))
        let hidden = try #require(collections.createCollection(name: "隠れた", inLibraryID: shelf.id, items: [secondItem]))
        let state = WelcomeLibraryState(defaults: env.suite.defaults)
        let undo = DataUndoStack()
        let recorder = FeedbackRecorder()

        // メニューが頼む(HomeMenuCommands と同じ口)→ 画面が拾う → 出ているものに絞る。
        state.request(.deleteCollections([shown.id, hidden.id]))
        guard case .deleteCollections(let ids)? = state.takeMenuRequest(where: { if case .deleteCollections = $0 { true } else { false } }) else {
            Issue.record("頼みが拾えない")
            return
        }
        let targets = state.collectionDeletionTargets(requested: ids, shownCollectionIDs: [shown.id])
        #expect(targets == [shown.id])
        UserFeedback.$recorder.withValue(recorder) {
            #expect(state.collectionDeletionTargets(requested: [hidden.id], shownCollectionIDs: [shown.id]).isEmpty)
        }
        #expect(recorder.beeps.count == 1, "出ていない相手だけの頼みで鳴らさない")

        state.confirmCollectionDeletion(targets, shownCollectionIDs: [shown.id], in: collections, recordingOn: undo)
        #expect(collections.collection(withID: shown.id) == nil)
        #expect(collections.collection(withID: hidden.id) != nil, "出ていないコレクションを消した")
        undo.undo()
        #expect(collections.collections(inLibraryID: shelf.id).map(\.name).contains("出ている"), "⌘Z で戻らない")
    }

    @Test("台帳 C:U22:E3・E10: ホームメニューの「コレクションから外す」は、並んでいる本だけを外し(⌘Z で戻る)、フォルダと同期しているコレクションでは断って理由を返す")
    func theHomeMenuRemovesShownItemsUndoably() throws {
        let env = try Environment("home-menu-remove")
        defer { env.close() }
        let collections = env.library.collections
        let shelf = try #require(collections.libraries.first)
        let first = try #require(CollectionStore.makePendingItem(for: try env.makeFolder("a")))
        let second = try #require(CollectionStore.makePendingItem(for: try env.makeFolder("b")))
        let collection = try #require(collections.createCollection(name: "棚", inLibraryID: shelf.id, items: [first, second]))
        let items = collections.items(inCollectionID: collection.id)
        let shownItem = try #require(items.first)
        let state = WelcomeLibraryState(defaults: env.suite.defaults)
        let undo = DataUndoStack()

        let refusal = state.removeItems(
            items.map(\.id), shownItemIDs: [shownItem.id], from: collection, in: collections, recordingOn: undo, locale: Locale(identifier: "ja"))
        #expect(refusal == nil)
        #expect(collections.items(inCollectionID: collection.id).map(\.id) == items.map(\.id).filter { $0 != shownItem.id },
                "並んでいない本まで外した、または並んでいる本を外さない")
        undo.undo()
        #expect(collections.itemCount(inCollectionID: collection.id) == 2, "⌘Z で戻らない")

        // フォルダと同期しているコレクションからは外さず、理由を返す(画面が知らせる)。
        collections.setAutoFolder(.recorded(path: env.temporary.url.path), forCollectionID: collection.id)
        collections.setAutoFolderSyncs(true, forCollectionID: collection.id)
        let synced = try #require(collections.collection(withID: collection.id))
        #expect(synced.isSynced)
        let recorder = FeedbackRecorder()
        let syncedRefusal = UserFeedback.$recorder.withValue(recorder) {
            state.removeItems([shownItem.id], shownItemIDs: [shownItem.id], from: synced, in: collections, recordingOn: undo,
                              locale: Locale(identifier: "ja"))
        }
        #expect(syncedRefusal == CollectionStore.syncedRemoveRefusal(collectionName: synced.name, locale: Locale(identifier: "ja")))
        #expect(recorder.beeps.count == 1)
        #expect(collections.itemCount(inCollectionID: collection.id) == 2, "同期しているコレクションから外した")
    }

    @Test("台帳 C:U22:E3・E10: コレクションの中の画面の「削除」(ホームメニューの「コレクションを削除」もここへ来る)は、一覧へ戻してから消し、⌘Z で戻る。確認の間に別の所で消されていたら何もしない")
    func deletingTheOpenedCollectionReturnsToTheListUndoably() throws {
        let env = try Environment("home-menu-delete-opened")
        defer { env.close() }
        let collections = env.library.collections
        let shelf = try #require(collections.libraries.first)
        let item = try #require(CollectionStore.makePendingItem(for: try env.makeFolder("a")))
        let collection = try #require(collections.createCollection(name: "開いている", inLibraryID: shelf.id, items: [item]))
        let state = WelcomeLibraryState(defaults: env.suite.defaults)
        state.openedCollectionID = collection.id
        let undo = DataUndoStack()

        state.deleteOpenedCollection(collection.id, in: collections, recordingOn: undo)
        #expect(state.openedCollectionID == nil, "一覧へ戻さない")
        #expect(collections.collection(withID: collection.id) == nil)
        #expect(undo.undoTop != nil, "取り消しの積み場所に積まない")
        undo.undo()
        #expect(collections.collections(inLibraryID: shelf.id).map(\.name).contains("開いている"), "⌘Z で戻らない")

        // 確認を出している間に、別のウインドウが消していた(id から引き直して何もしない)。
        let other = try #require(collections.collections(inLibraryID: shelf.id).first { $0.name == "開いている" })
        state.openedCollectionID = other.id
        collections.delete(collectionID: other.id)
        let topBefore = undo.undoTop
        #expect(topBefore == nil, "前提: 取り消した後で、積まれた歩みは無い")
        state.deleteOpenedCollection(other.id, in: collections, recordingOn: undo)
        #expect(state.openedCollectionID == nil)
        #expect(undo.undoTop == topBefore, "消えていたコレクションの削除を積んだ")
    }
}
