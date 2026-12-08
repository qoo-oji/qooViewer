import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 読書位置の窓口を、**マスの言う入口から**確かめる(2026-12-08、段 2 のレビュー R2-4 ―― 台帳の「済」は、マスが名指す入口(ビューアのページ送り・
/// 閉じるとき・本を開いたとき、スマートライブラリの組み直し、保存データを持つ本の数え上げ、付け替え役、削除役、書き出し・編集のビューモデル、
/// 起動時の前回の本の確かめ、保存データの読み込みの途中の待ち)から出来事を起こし、マスの全部を確かめたときだけ ―― 計画 §9.3)。
/// 窓口の関数そのものは `ReadingStateStoreTests`。
@MainActor
struct ReadingStateEntryTests {
    private func otherDirection(than direction: ReadingDirection) -> ReadingDirection {
        direction == .rightToLeft ? .leftToRight : .rightToLeft
    }

    // MARK: - ビューア(D-8・D-9・D-10・D-12・O3・O12)

    @Test("D-8・O3: ビューアのページ送りは窓口の行へ位置・鍵・更新日時を書き、まとめの保存を予約する。表示設定を変えた窓だけがその欄を書く")
    func turningAPageWritesThroughTheStore() async throws {
        let harness = try ViewerHarness(label: "entry-persist")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        let store = harness.library.readingStates
        // まとめの保存の待ちを、テストの待ちより長くする(重いときに描画を待つ間に保存が済み、予約が消えて外れた ―― 2026-12-08)。
        store.saveDelay = TestPatience.condition * 4
        store.flushPendingSave()
        let before = try #require(store.value(forBookID: book.id))
        viewer.jump(toPageIndex: 3)
        await viewer.settle()
        let after = try #require(store.value(forBookID: book.id))
        #expect(after.lastPageIndex == 3)
        #expect(after.lastPageKey == viewer.book.pages[3].sortKey)
        #expect(after.updatedAt >= before.updatedAt)
        #expect(after.readingDirection == before.readingDirection, "変えていない表示設定を書き換えた")
        #expect(store.hasPendingSave, "まとめの保存を予約していない")
        viewer.toggleReadingDirection()
        await viewer.settle()
        #expect(store.value(forBookID: book.id)?.readingDirection == otherDirection(than: before.readingDirection))
    }

    @Test("D-9・O3: 最後のページを表示すると、窓口の行に「最後のページが写っていた」を書いて保存を予約する(保存した位置がその画面のときだけ)")
    func showingTheLastPageMarksItThroughTheStore() async throws {
        let harness = try ViewerHarness(label: "entry-last-page")
        defer { harness.close() }
        harness.preferences.defaultDisplayMode = .single
        let book = try await harness.makeBook(pageCount: 4)
        let viewer = await harness.open(book)
        let store = harness.library.readingStates
        // まとめの保存の待ちを、テストの待ちより長くする(重いときに描画を待つ間に保存が済み、予約が消えて外れた ―― 2026-12-08)。
        store.saveDelay = TestPatience.condition * 4
        #expect(store.value(forBookID: book.id)?.isAtLastPage == false)
        viewer.jump(toPageIndex: 3)
        await viewer.settle()
        #expect(store.value(forBookID: book.id)?.isAtLastPage == true)
        #expect(store.hasPendingSave)
        viewer.jump(toPageIndex: 1)
        await viewer.settle()
        #expect(store.value(forBookID: book.id)?.isAtLastPage == false)
    }

    @Test("D-10: ページを送るとまとめの保存が窓口に予約され、ビューアを閉じるときの確定で保存される")
    func closingTheViewerFlushesThePendingSave() async throws {
        let harness = try ViewerHarness(label: "entry-flush")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let reader = await harness.open(book)
        let store = harness.library.readingStates
        // まとめの保存の待ちを、テストの待ちより長くする(重いときに描画を待つ間に保存が済み、予約が消えて外れた ―― 2026-12-08)。
        store.saveDelay = TestPatience.condition * 4
        store.flushPendingSave()
        reader.jump(toPageIndex: 4)
        await reader.settle()
        #expect(store.hasPendingSave)
        #expect(harness.library.context.hasChanges)
        reader.flushPendingSave()
        #expect(!store.hasPendingSave)
        #expect(!harness.library.context.hasChanges, "閉じるときに保存していない")
        #expect(store.value(forBookID: book.id)?.lastPageIndex == 4)
    }

    @Test("D-12・O12: 新しい本を開いたときの保持冊数の上限は、今どこかの窓で開いている本を消さない(いちばん古くても)")
    func theRetentionLimitSkipsBooksOpenInAnyWindow() async throws {
        let harness = try ViewerHarness(label: "entry-prune-open")
        defer { harness.close() }
        harness.preferences.maxTrackedBooksCount = 2
        let open = try await harness.makeBook(named: "open", pageCount: 3)
        let fresh = try await harness.makeBook(named: "fresh", pageCount: 3)
        let store = harness.library.readingStates
        let openViewer = await harness.open(open)
        // 開いている本の行をいちばん古くする(長く放置している窓の本)。
        _ = openViewer
        let base = Date(timeIntervalSince1970: 1_000_000)
        let openHandle = try #require(store.openingHandle(forBookID: open.id))
        var aged = openHandle.value
        aged.updatedAt = base
        _ = store.applyImported(aged, overwrite: true)
        _ = store.create(ReadingStateStore.Value(bookID: "/nonexistent/entry-prune/old", updatedAt: base.addingTimeInterval(5)))
        store.saveImported()

        let freshViewer = await harness.open(fresh)
        _ = freshViewer
        let remaining = store.bookIDs.filter { $0 == open.id || $0 == fresh.id || $0.hasPrefix("/nonexistent/entry-prune/") }
        #expect(remaining == [open.id, fresh.id] as Set<String>, "開いている本を消した、または古い本を残した: \(remaining)")
    }

    // MARK: - 横断の読み出し(O1・O2・D-13・D-14・D-16)

    @Test("O2: 読書位置だけを持つ本も「保存データを持つ本」に数える(本ごとの保存データの窓口の 3 つの集合)")
    func knownBooksCountReadingStateOnlyBooks() throws {
        let library = try InMemoryLibrary(label: "entry-known")
        defer { library.close() }
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: "/架空/entry-known/a.zip"))
        #expect(library.savedData.bookIDsWithRows.contains("/架空/entry-known/a.zip"))
        #expect(library.savedData.bookIDsWithSavedData.contains("/架空/entry-known/a.zip"))
        let withoutFeatures = library.savedData.bookIDsWithFeatureFreeData(includingCollections: false)
        #expect(withoutFeatures.contains("/架空/entry-known/a.zip"))
    }

    @Test("O2・O6: 付け替え役(BookRecordRelocator.apply)は、読書位置だけを持つ本も数えて付け替える")
    func theRelocatorFollowsReadingStateOnlyBooks() async throws {
        let library = try InMemoryLibrary(label: "entry-relocate")
        defer { library.close() }
        let temporary = try TemporaryDirectory("entry-relocate")
        let from = temporary.file("a.zip")
        let to = temporary.file("b.zip")
        try Data("x".utf8).write(to: from)
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: from.path, lastPageIndex: 4))
        try FileManager.default.moveItem(at: from, to: to)
        let relocator = BookRecordRelocator(bookSavedData: library.savedData)
        await relocator.apply(FileSystemChange(relocations: [.init(from: from, to: to)])).value
        #expect(library.readingStates.value(forBookID: from.path) == nil)
        #expect(library.readingStates.value(forBookID: to.path)?.lastPageIndex == 4)
    }

    @Test("D-14・O2: スマートライブラリの組み直し(gatherOnMain の入口)は、読み進めた割合・最後に読んだ日・最後のページの印を窓口から作る")
    func theSmartLibraryReadsProgressFromTheStore() async throws {
        let library = try InMemoryLibrary(label: "entry-smart")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let temporary = try TemporaryDirectory("entry-smart")
        let made = try temporary.directory("root")
        let root = URL(filePath: try #require(FileIdentityChecks.canonicalPath(of: made)), directoryHint: .isDirectory)
        let file = root.appendingPathComponent("架空の本.zip")
        try Data().write(to: file)
        let read = Date(timeIntervalSince1970: 2_000_000)
        var value = ReadingStateStore.Value(bookID: file.path, lastPageIndex: 4, updatedAt: read)
        value.recordedPageCount = 10
        value.isAtLastPage = true
        _ = library.readingStates.create(value)
        library.readingStates.saveImported()
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          readingStates: library.readingStates)
        catalog.activate()
        defer { catalog.deactivate() }
        #expect(await eventuallyHere { catalog.hasLoaded })
        let book = try #require(catalog.books.first { $0.id == file.path })
        #expect(book.progress == 0.5)
        #expect(book.lastRead == read)
        #expect(book.isAtLastPage)
    }

    @Test("D-16・O1: 本を開いていない書き出し・ブックマークとレイアウトの編集は、上書きの無い本の読み方向を窓口の「最後に表示していた向き」から取る")
    func exportAndEditorUseTheLastShownDirection() async throws {
        let harness = try ViewerHarness(label: "entry-last-shown")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let shown = otherDirection(than: harness.preferences.defaultReadingDirection)
        _ = harness.library.readingStates.create(ReadingStateStore.Value(bookID: book.id, readingDirection: shown))
        let library = harness.library

        let editor = BookLayoutEditorViewModel(
            bookID: book.id, layoutStore: library.layouts, readingStates: library.readingStates,
            preferences: harness.preferences, bookmarkStore: library.bookmarks)
        defer { editor.releaseResources() }
        #expect(editor.effectiveReadingDirection == shown)

        let export = CbzExportViewModel(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            readingStates: library.readingStates, preferences: harness.preferences, loadsEligibleRows: false)
        let prepared = await export.prepare(
            row: .init(bookID: book.id, hasLayout: false, hasBookmarks: false, hasMetadata: false), book: book, displayState: nil)
        #expect(prepared.readingDirection == shown)
    }

    @Test("D-13・O1: 起動時に前回の本を開き直すかは、窓口の指紋の更新日時と大きさで決める(同じなら開く・違えば開かない・指紋が無ければ開く。ページ数は比べない)")
    func theLaunchReopenComparesTheStoredFingerprint() async throws {
        let library = try InMemoryLibrary(label: "entry-launch")
        defer { library.close() }
        let temporary = try TemporaryDirectory("entry-launch")
        let made = temporary.file("前回の本.zip")
        try Data("abc".utf8).write(to: made)
        let path = try #require(FileIdentityChecks.canonicalPath(of: made))
        let url = URL(filePath: path)
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let store = library.readingStates
        func resolve() async -> URL? {
            await LastActiveBookStore.resolveIfUnchanged(
                .path(path), fileRecords: library.fileRecords, readingStates: store, deadline: TestPatience.condition)
        }
        #expect(await resolve()?.path == path, "指紋が無い本を開き直さない")

        var same = ReadingStateStore.Value(bookID: path)
        same.recordedSourceModificationDate = values.contentModificationDate
        same.recordedSourceFileSize = values.fileSize.map(Int64.init)
        same.recordedPageCount = 999  // ページ数は比べない(更新日時と大きさだけ)。
        _ = store.applyImported(same, overwrite: true)
        #expect(await resolve()?.path == path, "指紋が同じ本を開き直さない")

        var changed = same
        changed.recordedSourceFileSize = (same.recordedSourceFileSize ?? 0) + 1
        _ = store.applyImported(changed, overwrite: true)
        #expect(await resolve() == nil, "中身が変わった本を開き直した")
    }

    // MARK: - 削除役(O4)

    @Test("O4: 本ごとの保存データの削除(BookSavedData.deleteAllData)は、読書位置をまとめて消して保存 1 回、削除の知らせを出す")
    func theEraserDeletesReadingStatesInOneSave() throws {
        let library = try InMemoryLibrary(label: "entry-eraser")
        defer { library.close() }
        let store = library.readingStates
        for name in ["a", "b", "c"] { _ = store.create(ReadingStateStore.Value(bookID: "/架空/entry-eraser/\(name).zip")) }
        store.saveImported()
        var notices: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: .bookReadingStatesDidDelete, object: nil, queue: nil) { note in
            let ids = note.userInfo?[BookReadingStateDeletionNotification.bookIDsUserInfoKey] as? Set<String> ?? []
            MainActor.assumeIsolated { notices.append(contentsOf: ids.filter { $0.hasPrefix("/架空/entry-eraser/") }) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let saves = store.saveCount
        BookSavedData(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            collectionStore: library.collections, readingStates: store,
            pageListCache: nil).deleteAllData(forBookIDs: ["/架空/entry-eraser/a.zip", "/架空/entry-eraser/c.zip"])
        let remaining = store.bookIDs.filter { $0.hasPrefix("/架空/entry-eraser/") }
        #expect(remaining == ["/架空/entry-eraser/b.zip"] as Set<String>)
        #expect(store.saveCount == saves + 1, "まとめて消していない")
        #expect(Set(notices) == ["/架空/entry-eraser/a.zip", "/架空/entry-eraser/c.zip"])
    }

    // MARK: - 保存データの読み込み(O10・D-23・W:D8:K4 の W2)

    @Test("O10・W:D8:K4: 読み込みは途中で譲るたびに保存し、譲っている間に本が動いたら移った先の本の ID へ書く")
    func importSavesAtEachYieldAndFollowsRelocationsDuringIt() async throws {
        let library = try InMemoryLibrary(label: "entry-import-yield")
        defer { library.close() }
        let temporary = try TemporaryDirectory("entry-import-yield")
        let before = temporary.file("late.cbz")
        let after = temporary.file("late-moved.cbz")
        try Data("x".utf8).write(to: before)
        let found = MountTable.normalized(FileIdentityChecks.canonicalPath(of: before) ?? before.path)
        func entry(_ bookID: String) -> ExportedBookReadingState {
            ExportedBookReadingState(
                bookID: bookID, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: 1, lastPageKey: nil,
                displayMode: DisplayMode.spread.rawValue, readingDirection: ReadingDirection.rightToLeft.rawValue,
                scalingMode: ScalingMode.fitToScreen.rawValue, updatedAt: Date(), recordedPageCount: 3,
                recordedSourceModificationDate: nil, recordedSourceFileSize: nil, isAtLastPage: nil)
        }
        // 200 冊ごとに譲る(LibraryImportExportService.yieldPeriodically)。動く本は 2 回目の区切り(400 冊目)の後に読み込む。
        let entries = (0..<450).map { entry("/nonexistent/entry-import-yield/\($0).cbz") } + [entry(before.path)]
        let store = library.readingStates
        let saves = store.saveCount
        // 到着 0 = 場所の照合(FileIO)、1 = 200 冊目の区切り、2 = 400 冊目の区切り。2 つ目の区切りで止める。
        let gate = WaitGate(holding: [2])
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                await library.apply(QooLibraryExportFile(readingStates: entries),
                                    policies: LibraryImportExportService.ImportPolicies(readingStates: .merge))
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        #expect(gate.arrivedKinds == [.fileIO, .importYield, .importYield])
        try FileManager.default.moveItem(at: before, to: after)
        let movedTo = MountTable.normalized(FileIdentityChecks.canonicalPath(of: after) ?? after.path)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: found), to: URL(filePath: movedTo))]))
        gate.release()
        _ = await task.value

        #expect(store.saveCount >= saves + 3, "区切りごと(2 回)と最後に保存していない")
        #expect(store.value(forBookID: found) == nil, "譲る前のパスへ書いた")
        #expect(store.value(forBookID: movedTo)?.lastPageIndex == 1)
        #expect(store.bookIDs.filter { $0.hasPrefix("/nonexistent/entry-import-yield/") }.count == 450)
    }
}
