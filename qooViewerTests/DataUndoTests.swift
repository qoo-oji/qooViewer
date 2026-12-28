import Foundation
import Testing

@testable import qooViewer

/// 保存データの削除の取り消し(DataUndoStack。2026-09-27、監査 34)。
///
/// 押さえるのは:
/// - 取り消した行が**元の行と見分けが付かない**こと(id・日付・並び・ピン留め)
/// - 取り消せる間はコレクションの表紙のファイルを消さず、取り消せなくなったら消すこと
/// - 消した後に同じものが足されていたら、取り消しで二重にしないこと
/// - 積み場所の深さとやり直し先の捨て方
@MainActor
struct DataUndoTests {
    private func makeBookFolder(_ temporary: TemporaryDirectory, named name: String) throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.jpg", number: 1)])
        return directory
    }

    private func pendingItems(_ urls: [URL]) -> [CollectionStore.PendingItem] {
        urls.compactMap { CollectionStore.makePendingItem(for: $0) }
    }

    /// 非同期に走る後始末(表紙のファイルの削除)を待つ。時間ではなく条件で待つ。
    private func waitUntil(_ condition: () -> Bool) async {
        if !(await eventuallyHere(condition)) { Issue.record("条件が満たされない") }
    }

    /// 消えないことを確かめるために、裏の後始末が走る機会を与える。
    private func settle() async {
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        for _ in 0..<50 { await Task.yield() }
    }

    /// 積み場所を深さいっぱいまで埋めて、先に積んだものを捨てさせる。
    private func overflow(_ stack: DataUndoStack) {
        for _ in 0..<UndoHistory<Int>.depth { stack.push(NoOpStep()) }
    }

    // MARK: - 積み場所

    @Test("取り消すとやり直し先へ移り、新しい操作を積むとやり直し先は捨てられる")
    func redoIsDroppedByANewStep() {
        let stack = DataUndoStack()
        let first = NoOpStep(title: "一")
        let second = NoOpStep(title: "二")
        stack.push(first)
        #expect(stack.undoTitle == "一")
        stack.undo()
        #expect(stack.undoTitle == nil)
        #expect(stack.redoTitle == "一")
        stack.push(second)
        #expect(stack.redoTitle == nil)
        #expect(first.discardCount == 1)
        #expect(stack.undoTitle == "二")
    }

    @Test("ファイルブラウザが出ている間の編集メニューは、その画面で積んだ削除とファイル操作の新しいほうを出す(2026-10-04 の監査 M-2、決定 13)")
    func theEditMenuRoutesByTheScreenThatRecorded() {
        let stack = DataUndoStack()
        // 閉包は Sendable(@MainActor)なので、捕まえた変数を後から書き換えず、箱の中身を書き換える。
        let screen = ScreenBox()
        stack.recordsOnFileBrowserScreen = { screen.isFileBrowser }

        // 本棚・ビューアで積んだ削除は、ファイルブラウザが出ている間は出さない(見えていない所の操作を戻さない)。
        stack.push(NoOpStep(title: "本棚で"))
        #expect(DataUndoMenuRoute.choose(data: stack.undoTop, fileBrowserShown: true, fileBrowserRecency: nil) == nil)
        #expect(DataUndoMenuRoute.choose(data: stack.undoTop, fileBrowserShown: false, fileBrowserRecency: nil) == .data)

        // ファイルブラウザの画面(帯・吹き出し・メニュー)で積んだ削除は出す。以前は確認文が「取り消せます」と言うのに出なかった。
        let olderFileOperation = UndoRecency.next()
        screen.isFileBrowser = true
        stack.push(NoOpStep(title: "ファイルブラウザで"))
        #expect(DataUndoMenuRoute.choose(data: stack.undoTop, fileBrowserShown: true, fileBrowserRecency: nil) == .data)
        #expect(DataUndoMenuRoute.choose(
            data: stack.undoTop, fileBrowserShown: true, fileBrowserRecency: olderFileOperation) == .data)
        // 後にしたファイル操作のほうが新しければ、そちらが先。
        let newerFileOperation = UndoRecency.next()
        #expect(DataUndoMenuRoute.choose(
            data: stack.undoTop, fileBrowserShown: true, fileBrowserRecency: newerFileOperation) == .fileBrowser)

        // 取り消したことが新しさになる(⇧⌘Z は直前に戻したほう)。
        stack.undo()
        #expect(stack.redoTop?.isFromFileBrowserScreen == true)
        #expect(DataUndoMenuRoute.choose(
            data: stack.redoTop, fileBrowserShown: true, fileBrowserRecency: newerFileOperation) == .data)
        // 下に残った本棚の削除は、ファイルブラウザの間は出ない。
        #expect(DataUndoMenuRoute.choose(
            data: stack.undoTop, fileBrowserShown: true, fileBrowserRecency: newerFileOperation) == .fileBrowser)
    }

    @Test("深さを超えたら古いものから捨てられる")
    func theOldestStepIsDiscardedBeyondTheDepth() {
        let stack = DataUndoStack()
        let oldest = NoOpStep(title: "最初")
        stack.push(oldest)
        overflow(stack)
        #expect(oldest.discardCount == 1)
    }

    @Test("すべて捨てると、取り消し先もやり直し先も空になり、どれも後片付けされる(道具のウインドウを閉じたとき。2026-10-04 の監査 BE-11)")
    func removeAllEmptiesBothSidesAndDiscardsEverything() {
        let stack = DataUndoStack()
        let undone = NoOpStep(title: "一")
        let pending = NoOpStep(title: "二")
        stack.push(undone)
        stack.push(pending)
        stack.undo()
        #expect(stack.undoTitle == "一")
        #expect(stack.redoTitle == "二")

        stack.removeAll()
        #expect(stack.undoTitle == nil)
        #expect(stack.redoTitle == nil)
        #expect(undone.discardCount == 1)
        #expect(pending.discardCount == 1)
        // 空になった後の ⌘Z は何も戻さない(以前は閉じて開き直した窓で、前回の削除が戻った)。
        stack.undo()
        #expect(undone.undoCount == 0)
    }

    @Test("戻せなかった操作は捨てられ、次の操作が出る")
    func aStepThatCannotUndoIsDropped() {
        let stack = DataUndoStack()
        let kept = NoOpStep(title: "残る")
        let failing = NoOpStep(title: "戻せない", undoSucceeds: false)
        stack.push(kept)
        stack.push(failing)
        stack.undo()
        #expect(failing.discardCount == 1)
        #expect(stack.undoTitle == "残る")
        #expect(stack.redoTitle == nil)
    }

    // MARK: - コレクション

    @Test("コレクションの削除を取り消すと、同じ id・日付・並び・ピン留めで戻り、表紙のファイルは消えていない")
    func undoingACollectionDeletionRestoresItExactly() async throws {
        let library = try InMemoryLibrary(label: "undo-collection")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-collection")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let books = try ["a", "b"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let collection = try #require(store.createCollection(name: "シリーズ", in: home, items: pendingItems(books)))
        store.setPinnedCollection(collection, atStart: true, in: home)
        let before = store.items(in: collection).map { ($0.id, $0.bookID, $0.addedAt, $0.sortOrder) }.sorted { $0.3 < $1.3 }
        let createdAt = collection.createdAt
        let coverURLs = store.items(in: collection).map { store.coverStore.document(for: $0.id).fileURLForTesting }
        for item in store.items(in: collection) {
            try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: item.id)
        }
        let collectionID = collection.id
        let stack = DataUndoStack()

        DataUndoStack.deleteCollections([collection], in: store, recordingOn: stack)
        #expect(store.collection(withID: collectionID) == nil)
        #expect(store.library(withID: home.id)?.pinnedFirstCollectionID == nil)
        await settle()
        #expect(coverURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        stack.undo()
        let restored = try #require(store.collection(withID: collectionID))
        #expect(restored.name == "シリーズ")
        #expect(restored.createdAt == createdAt)
        #expect(restored.libraryID == home.id)
        #expect(store.library(withID: home.id)?.pinnedFirstCollectionID == collectionID)
        let after = store.items(in: restored).map { ($0.id, $0.bookID, $0.addedAt, $0.sortOrder) }.sorted { $0.3 < $1.3 }
        #expect(after.map(\.0) == before.map(\.0))
        #expect(after.map(\.1) == before.map(\.1))
        #expect(after.map(\.2) == before.map(\.2))

        stack.redo()
        #expect(store.collection(withID: collectionID) == nil)
        await settle()
        #expect(coverURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        // 取り消せなくなったら(積み場所から落ちたら)表紙のファイルを消す。
        overflow(stack)
        await waitUntil { coverURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } }
    }

    @Test("取り消した後に積み場所から落ちても、戻っているコレクションの表紙は消さない")
    func discardingAnUndoneDeletionKeepsTheCovers() async throws {
        let library = try InMemoryLibrary(label: "undo-collection-kept")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-collection-kept")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let collection = try #require(store.createCollection(name: "A", in: home, items: pendingItems([book])))
        let item = try #require(store.items(in: collection).first)
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: item.id)
        let coverURL = store.coverStore.document(for: item.id).fileURLForTesting
        let stack = DataUndoStack()

        DataUndoStack.deleteCollections([collection], in: store, recordingOn: stack)
        stack.undo()
        // 新しい操作を積むと、やり直し先(= 取り消した削除)が捨てられる。
        stack.push(NoOpStep())
        await settle()
        #expect(FileManager.default.fileExists(atPath: coverURL.path))
    }

    @Test("ライブラリの削除を取り消すと、中のコレクションごと戻る。同じ名前が作られていたら番号を足す")
    func undoingALibraryDeletionRestoresItsCollections() throws {
        let library = try InMemoryLibrary(label: "undo-library")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-library")
        let store = library.collections
        let target = try #require(store.createLibrary(name: "棚"))
        let book = try makeBookFolder(temporary, named: "book")
        let collection = try #require(store.createCollection(name: "A", in: target, items: pendingItems([book])))
        let libraryID = target.id
        let collectionID = collection.id
        let stack = DataUndoStack()

        DataUndoStack.deleteLibrary(target, in: store, recordingOn: stack)
        #expect(store.library(withID: libraryID) == nil)
        #expect(store.collection(withID: collectionID) == nil)
        // 消した後に、同じ名前のライブラリを作った。
        _ = try #require(store.createLibrary(name: "棚"))

        stack.undo()
        let restored = try #require(store.library(withID: libraryID))
        #expect(restored.name == "棚 2")
        #expect(store.collection(withID: collectionID)?.libraryID == libraryID)
    }

    // MARK: - コレクションからの削除

    @Test("コレクションから外した本を取り消すと、同じ id で戻り、コレクションの更新日も元に戻る")
    func undoingARemovalRestoresTheItems() async throws {
        let library = try InMemoryLibrary(label: "undo-removal")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-removal")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let books = try ["a", "b", "c"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let collection = try #require(store.createCollection(name: "S", in: home, items: pendingItems(books)))
        let updatedAt = collection.updatedAt
        let removed = Array(store.items(in: collection, sort: .nameAscending).prefix(2))
        let removedIDs = removed.map(\.id)
        let addedAt = removed.map(\.addedAt)
        let coverURLs = removedIDs.map { store.coverStore.document(for: $0).fileURLForTesting }
        for id in removedIDs {
            try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: id)
        }
        let stack = DataUndoStack()

        DataUndoStack.removeItems(removed, in: store, recordingOn: stack)
        #expect(store.items(in: collection, sort: .nameAscending).count == 1)
        await settle()
        #expect(coverURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        stack.undo()
        #expect(store.items(in: collection, sort: .nameAscending).count == 3)
        #expect(removedIDs.map { store.item(withID: $0)?.addedAt } == addedAt)
        #expect(store.current(collection)?.updatedAt == updatedAt)

        stack.redo()
        #expect(store.items(in: collection, sort: .nameAscending).count == 1)
        overflow(stack)
        await waitUntil { coverURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } }
    }

    @Test("外した後に同じ本が足し直されていたら(自動登録フォルダなど)、取り消しで二重にしない")
    func undoingARemovalDoesNotDuplicateAReaddedBook() throws {
        let library = try InMemoryLibrary(label: "undo-removal-readded")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-removal-readded")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let books = try ["a", "b"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let collection = try #require(store.createCollection(name: "S", in: home, items: pendingItems(books)))
        let removed = try #require(store.items(in: collection, sort: .nameAscending).first)
        let removedURL = URL(fileURLWithPath: removed.bookID)
        let stack = DataUndoStack()

        DataUndoStack.removeItems([removed], in: store, recordingOn: stack)
        _ = store.add(pendingItems([removedURL]), to: collection)
        #expect(store.items(in: collection, sort: .nameAscending).count == 2)

        stack.undo()
        #expect(store.items(in: collection, sort: .nameAscending).count == 2)
    }

    @Test("取り消しは戻せる本だけを戻し、戻せなかった本は理由つきで一覧に出す(コレクションが無い・同期している。2026-12-06)")
    func undoingARemovalRestoresWhatItCanAndReportsTheRest() throws {
        let library = try InMemoryLibrary(label: "undo-removal-partial")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-removal-partial")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let books = try ["a", "b", "c"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let kept = try #require(store.createCollection(name: "Kept", in: home, items: pendingItems([books[0]])))
        let gone = try #require(store.createCollection(name: "Gone", in: home, items: pendingItems([books[1]])))
        let synced = try #require(store.createCollection(name: "Synced", in: home, items: pendingItems([books[2]])))
        let removed = [kept, gone, synced].flatMap { store.items(in: $0, sort: .nameAscending) }
        let stack = DataUndoStack()

        DataUndoStack.removeItems(removed, in: store, recordingOn: stack)
        // 外した後で、入れ先のコレクションを消し、別のコレクションを同期にする。
        store.delete([gone])
        library.records.update(CollectionRow.self, id: RecordID(value: synced.id)) {
            $0.autoFolderPath = temporary.url.path
            $0.autoFolderSyncs = true
        }

        stack.undo()
        #expect(store.items(in: kept, sort: .nameAscending).count == 1)
        #expect(store.items(in: synced, sort: .nameAscending).isEmpty)
        let report = try #require(stack.shortfallReport)
        #expect(!report.isRedo)
        #expect(report.shortfalls.map(\.reason).sorted { "\($0)" < "\($1)" } == [.collectionGone, .collectionSynced])
        #expect(Set(report.shortfalls.map(\.place)) == ["Gone", "Synced"])
        #expect(Set(report.shortfalls.map(\.path)) == [books[1].path, books[2].path])
        // 1 冊でも戻ったので、やり直し先へ移る。
        #expect(stack.redoTitle != nil)
    }

    @Test("まとめた取り消しは一つずつ戻し、コレクショングループが無くて戻せないコレクションの本は本ごとには並べない(2026-12-06)")
    func aCompositeUndoRestoresEachStepOnItsOwn() throws {
        let library = try InMemoryLibrary(label: "undo-composite-partial")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-composite-partial")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let other = try #require(store.createLibrary(name: "Other"))
        let books = try ["a", "b", "c"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let kept = try #require(store.createCollection(name: "Kept", in: home, items: pendingItems([books[0], books[1]])))
        let doomed = try #require(store.createCollection(name: "Doomed", in: other, items: pendingItems([books[2]])))
        let doomedID = doomed.id
        let removedItems = [
            try #require(store.items(in: kept, sort: .nameAscending).first),
            try #require(store.items(in: doomed, sort: .nameAscending).first),
        ]
        let stack = DataUndoStack()
        // 見つからない本の一覧と同じ形: 本を外し、空になったコレクションを削除して 1 回の取り消しに積む。
        var steps: [any DataUndoStep] = []
        steps.append(CollectionRemovalUndo(store: store, record: try #require(store.removeRecording(removedItems))))
        steps.append(CollectionRemovalUndo(store: store, record: try #require(store.deleteRecording([doomed]))))
        stack.push(CompositeDataUndo(steps: steps))
        // その後で、削除したコレクションのグループも消す(取り消しの積み場所の外で)。
        store.delete(other)

        stack.undo()
        // 本は戻り(以前は全部戻せないと何も戻さなかった)、コレクションは理由つきで一覧に出る。
        #expect(store.items(in: kept, sort: .nameAscending).count == 2)
        #expect(store.collection(withID: doomedID) == nil)
        let report = try #require(stack.shortfallReport)
        #expect(report.shortfalls.map(\.reason) == [.groupGone])
        #expect(report.shortfalls.first?.title == "Doomed")
        #expect(report.shortfalls.first?.place == "Other")
    }

    // MARK: - ブックマーク

    /// 2026-10-04 の監査 BE-10 = SP-14(実測: 改名のアラートを出したまま別の窓で消すと、保存は落ちずに黙って失われた)。
    @Test("名前の変更は保存の時点で id から引き直す: 消されていれば何もせず false、削除を取り消した後なら戻った行へ届く")
    func renamingFollowsTheBookmarkByID() throws {
        let library = try InMemoryLibrary(label: "undo-bookmark-rename")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/tmp/undo-bookmark-rename-book"
        store.addBookmark(bookID: bookID, pageIndex: 3, pageKey: "p3", name: "三")
        let held = try #require(store.bookmarks(forBookID: bookID).first)
        let id = held.id
        let stack = DataUndoStack()

        DataUndoStack.deleteBookmarks([held], in: store, recordingOn: stack)
        #expect(!store.rename(bookmarkID: id, to: "消えた後"))
        #expect(store.bookmarks(forBookID: bookID).isEmpty)

        stack.undo()
        #expect(store.rename(bookmarkID: id, to: "戻った後"))
        #expect(store.bookmarks(forBookID: bookID).map(\.name) == ["戻った後"])
    }

    @Test("取り消しで戻したブックマークとコレクションの本の行は、同定の記録に札を付け直す(起動の後の掃除で札が外れていても。段 8)")
    func undoRestoredRowsKeepTheirOwner() throws {
        let library = try InMemoryLibrary(label: "undo-owner")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-owner")
        let records = ItemRecords(records: library.records)
        let bookmarkBook = "/tmp/undo-owner-book"
        library.bookmarks.addBookmark(bookID: bookmarkBook, pageIndex: 3, pageKey: "p3", name: "三")
        let collections = library.collections
        let home = try #require(collections.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let collection = try #require(collections.createCollection(name: "S", in: home, items: pendingItems([book])))
        let item = try #require(collections.items(in: collection).first)
        let stack = DataUndoStack()

        DataUndoStack.deleteBookmarks(library.bookmarks.bookmarks(forBookID: bookmarkBook), in: library.bookmarks, recordingOn: stack)
        DataUndoStack.removeItems([item], in: collections, recordingOn: stack)
        // 起動の後の掃除(行の無い鍵から札を外す)が、取り消しの前に走った。
        records.keep([], owner: .bookmark)
        records.keep([], owner: .collection)
        #expect(records.recordForTesting(bookmarkBook) == nil)
        #expect(records.recordForTesting(item.bookID) == nil)

        stack.undo()
        stack.undo()
        #expect(records.recordForTesting(bookmarkBook)?.owners.contains(",bookmark,") == true)
        #expect(records.recordForTesting(item.bookID)?.owners.contains(",collection,") == true)
    }

    @Test("ブックマークの削除を取り消すと、同じ id・作成日で戻る。同じページに足されていたら戻さない")
    func undoingABookmarkDeletionRestoresIt() throws {
        let library = try InMemoryLibrary(label: "undo-bookmark")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/tmp/undo-bookmark-book"
        store.addBookmark(bookID: bookID, pageIndex: 3, pageKey: "p3", name: "三")
        store.addBookmark(bookID: bookID, pageIndex: 7, pageKey: "p7", name: "七")
        let targets = store.bookmarks(forBookID: bookID)
        let original = targets.sorted { $0.pageIndex < $1.pageIndex }
        let stack = DataUndoStack()

        DataUndoStack.deleteBookmarks(targets, in: store, recordingOn: stack)
        #expect(store.bookmarks(forBookID: bookID).isEmpty)
        // 消した後に、7 ページ目へ別のブックマークを付けた(本を開いて目次から取り込み直した、など)。
        store.addBookmark(bookID: bookID, pageIndex: 7, pageKey: "p7", name: "新しい七")

        stack.undo()
        let restored = store.bookmarks(forBookID: bookID).sorted { $0.pageIndex < $1.pageIndex }
        #expect(restored.count == 2)
        #expect(restored.first == original.first)
        #expect(restored.last?.name == "新しい七")

        stack.redo()
        #expect(store.bookmarks(forBookID: bookID).map(\.name) == ["新しい七"])
    }

    @Test("1 冊分のブックマークを全部消しても取り消せる")
    func undoingDeleteAllBookmarksOfABook() throws {
        let library = try InMemoryLibrary(label: "undo-bookmark-all")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/tmp/undo-bookmark-all-book"
        for index in 0..<4 { store.addBookmark(bookID: bookID, pageIndex: index, pageKey: "p\(index)", name: "\(index)") }
        let stack = DataUndoStack()

        DataUndoStack.deleteAllBookmarks(forBookID: bookID, in: store, recordingOn: stack)
        #expect(store.bookmarks(forBookID: bookID).isEmpty)
        stack.undo()
        #expect(store.bookmarks(forBookID: bookID).count == 4)
    }

    @Test("取り消しを待つ間に本が付け替えられたら、新しいパスとページの鍵で戻る(2026-10-04 の監査 BE-13)")
    func undoingABookmarkDeletionFollowsARelocation() throws {
        let library = try InMemoryLibrary(label: "undo-bookmark-moved")
        defer { library.close() }
        let store = library.bookmarks
        let base = "/架空/undo-bookmark-moved-\(UUID().uuidString)"
        let oldID = base + "/book-a"
        let newID = base + "/book-b"
        // フォルダの本のページの鍵は絶対パス(PageKeyRelocation)。
        store.addBookmark(bookID: oldID, pageIndex: 0, pageKey: oldID + "/001.jpg", name: "一")
        let stack = DataUndoStack()

        DataUndoStack.deleteAllBookmarks(forBookID: oldID, in: store, recordingOn: stack)
        BookRelocationNotice.post(FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: oldID), to: URL(fileURLWithPath: newID)),
        ]))
        stack.undo()

        #expect(store.bookmarks(forBookID: oldID).isEmpty, "古いパスに行ができた")
        #expect(store.bookmarks(forBookID: newID).map(\.pageKey) == [newID + "/001.jpg"])
        stack.redo()
        #expect(store.bookmarks(forBookID: newID).isEmpty)
    }

    /// 本が動いた知らせ(保存データの付け替えの後に届くのと同じもの)。
    private func postMove(_ from: URL, _ to: URL) throws {
        try FileManager.default.moveItem(at: from, to: to)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: from, to: to)]))
    }

    @Test("履歴の削除も、取り消しを待つ間に動いた本は新しい場所で戻り、手がかりの記録も引ける")
    func undoingAHistoryRemovalFollowsARelocation() async throws {
        let suite = PreferencesSuite(label: "undo-history-moved")
        let temporary = try TemporaryDirectory("undo-history-moved")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let (old, new) = (temporary.file("a.cbz"), temporary.file("b.cbz"))
        try Data().write(to: old)
        await store.recordInBackground(url: old).value
        let bookmark = records.anchorsNow(for: [old.path])[old.path]?.bookmarkData
        let stack = DataUndoStack()

        DataUndoStack.removeAllHistory(in: store, recordingOn: stack)
        try postMove(old, new)
        stack.undo()
        #expect(store.entries.map(\.path) == [new.path])
        #expect(bookmark != nil && records.anchorsNow(for: [new.path])[new.path]?.bookmarkData == bookmark)
        stack.redo()
        #expect(store.entries.isEmpty)
    }

    @Test("コレクション・コレクションの本・まとめた削除も、取り消しを待つ間に動いた本と自動登録フォルダは新しい場所で戻る",
          arguments: ["collection", "group", "items", "composite"])
    func undoingFollowsARelocationForEveryKind(kind: String) async throws {
        let library = try InMemoryLibrary(label: "undo-moved-\(kind)")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-moved-\(kind)")
        let store = library.collections
        let group = try #require(store.createLibrary(name: "棚"))
        let shelf = try temporary.directory("shelf")
        let book = try makeBookFolder(temporary, named: "shelf/book-a")
        let collection = try #require(store.createCollection(name: "S", in: group, items: pendingItems([book])))
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(shelf), for: collection)
        let folder = try #require(store.current(collection)?.autoFolderPath)
        let itemID = try #require(store.items(in: collection).first).id
        await store.settleExistenceRefresh()
        #expect(store.cachedLocation(for: try #require(store.item(withID: itemID)))?.exists == true)
        let bookmark = store.records.anchorsNow(for: [book.path])[book.path]?.bookmarkData
        let stack = DataUndoStack()

        switch kind {
        case "collection": DataUndoStack.deleteCollections([collection], in: store, recordingOn: stack)
        case "group": DataUndoStack.deleteLibrary(group, in: store, recordingOn: stack)
        case "items": DataUndoStack.removeItems(store.items(in: collection), in: store, recordingOn: stack)
        default:
            let items = try #require(store.removeRecording(store.items(in: collection)))
            let deleted = try #require(store.deleteRecording([collection]))
            stack.push(CompositeDataUndo(steps: [
                CollectionRemovalUndo(store: store, record: items), CollectionRemovalUndo(store: store, record: deleted),
            ]))
        }
        let movedShelf = temporary.file("shelf-2")
        try postMove(shelf, movedShelf)
        let movedBook = movedShelf.appendingPathComponent("book-b")
        try postMove(movedShelf.appendingPathComponent("book-a"), movedBook)
        stack.undo()

        let restored = try #require(store.item(withID: itemID))
        #expect(restored.bookID == movedBook.path)
        #expect(restored.title == "book-b")
        // 手がかりの記録も引ける。覚えていた古い場所は戻さない(同期の確認が「フォルダの外」と読む)。
        #expect(bookmark != nil && store.records.anchorsNow(for: [movedBook.path])[movedBook.path]?.bookmarkData == bookmark)
        #expect(store.cachedLocation(for: restored) == nil)
        if kind != "items" {
            #expect(PlaceKey(path: try #require(store.collection(withID: collection.id)?.autoFolderPath)) == PlaceKey(movedShelf))
            #expect(PlaceKey(path: folder) != PlaceKey(movedShelf))
        }
        stack.redo()
        #expect(store.item(withID: itemID) == nil)
    }

    @Test("取り消しを待つ間に「置き換える」でゴミ箱へ行った自動登録フォルダには、付いていかない")
    func undoingKeepsAnAutoFolderReplacedIntoTheTrash() async throws {
        let library = try InMemoryLibrary(label: "undo-replaced")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-replaced")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let folder = try temporary.directory("New")
        let collection = try #require(store.createCollection(name: "S", in: home, items: [], allowsEmpty: true))
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(folder), for: collection)
        let path = store.current(collection)?.autoFolderPath
        let stack = DataUndoStack()
        DataUndoStack.deleteCollections([collection], in: store, recordingOn: stack)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: folder, to: temporary.file(".Trash/New"))]))
        stack.undo()
        #expect(path != nil && store.collection(withID: collection.id)?.autoFolderPath == path)
    }

    @Test("コレクションから外した本を取り消すと、「見つからない」の淡色もすぐ戻る(2026-10-04 の監査 H-8)")
    func undoingARemovalKeepsTheMissingState() async throws {
        let library = try InMemoryLibrary(label: "undo-removal-missing")
        defer { library.close() }
        let temporary = try TemporaryDirectory("undo-removal-missing")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let gone = try makeBookFolder(temporary, named: "book-gone")
        let collection = try #require(store.createCollection(name: "S", in: home, items: pendingItems([gone])))
        try FileManager.default.removeItem(at: gone)
        store.scheduleExistenceRefresh()
        await store.settleExistenceRefresh()
        let item = try #require(store.items(in: collection, sort: .nameAscending).first)
        let itemID = item.id
        #expect(!store.cachedFileExists(for: item))
        let stack = DataUndoStack()

        DataUndoStack.removeItems([item], in: store, recordingOn: stack)
        stack.undo()

        // 以前は確かめ直すまで「未確認 = ある」として描かれた。
        let restored = try #require(store.item(withID: itemID))
        #expect(!store.cachedFileExists(for: restored))
        await store.settleExistenceRefresh()
        #expect(!store.cachedFileExists(for: restored))
    }

    // MARK: - 履歴

    @Test("履歴の削除を取り消すと元の位置へ戻る。すべて削除も戻せる")
    func undoingAHistoryRemovalRestoresThePosition() async throws {
        let suite = PreferencesSuite(label: "undo-history")
        let temporary = try TemporaryDirectory("undo-history")
        let store = RecentFilesStore(defaults: suite.defaults, records: try TestItemRecords.make())
        for name in ["c", "b", "a"] {
            let url = temporary.file("\(name).cbz")
            try Data().write(to: url)
            await store.recordInBackground(url: url).value
        }
        let order = store.entries.map(\.path)
        let stack = DataUndoStack()

        DataUndoStack.removeHistory([store.entries[1]], in: store, recordingOn: stack)
        #expect(store.entries.map(\.path) == [order[0], order[2]])
        stack.undo()
        #expect(store.entries.map(\.path) == order)

        DataUndoStack.removeAllHistory(in: store, recordingOn: stack)
        #expect(store.entries.isEmpty)
        stack.undo()
        #expect(store.entries.map(\.path) == order)
    }

    @Test("消した後に同じ本を開き直していたら、取り消しで二重にしない")
    func undoingAHistoryRemovalDoesNotDuplicateAReopenedBook() async throws {
        let suite = PreferencesSuite(label: "undo-history-reopened")
        let temporary = try TemporaryDirectory("undo-history-reopened")
        let store = RecentFilesStore(defaults: suite.defaults, records: try TestItemRecords.make())
        var urls: [URL] = []
        for name in ["b", "a"] {
            let url = temporary.file("\(name).cbz")
            try Data().write(to: url)
            await store.recordInBackground(url: url).value
            urls.append(url)
        }
        let stack = DataUndoStack()

        DataUndoStack.removeAllHistory(in: store, recordingOn: stack)
        await store.recordInBackground(url: urls[0]).value
        stack.undo()
        #expect(store.entries.count == 2)
        #expect(Set(store.entries.map(\.path)).count == 2)
    }
}

/// 積んだときの画面(DataUndoStack.recordsOnFileBrowserScreen)を差し替える箱。
@MainActor
private final class ScreenBox {
    var isFileBrowser = false
}

/// 積み場所の振る舞いだけを見るための、何もしない操作。
@MainActor
private final class NoOpStep: DataUndoStep {
    let title: String
    private let undoSucceeds: Bool
    private(set) var discardCount = 0
    private(set) var undoCount = 0

    init(title: String = "何もしない", undoSucceeds: Bool = true) {
        self.title = title
        self.undoSucceeds = undoSucceeds
    }

    func undo() -> DataUndoOutcome {
        undoCount += 1
        return undoSucceeds ? .done : .failed
    }
    func redo() -> DataUndoOutcome { .done }
    func follow(_ notice: BookRelocationNotice) {}
    func discard() { discardCount += 1 }
}
