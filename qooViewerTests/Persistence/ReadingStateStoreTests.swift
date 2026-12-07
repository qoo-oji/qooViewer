import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 読書位置の窓口(`ReadingStateStore`)の操作 O1〜O13 と、共通化で変わるマス V2・V6、写し(表 B の C4)(2026-12-08、保存データの読み書きの共通化の段 2 ――
/// 仕様 docs/plans/db-access-spec-2026-12-07.md の M1a・§5.3 の S1、作業表 docs/plans/db-access-stage2-worktable-2026-12-08.md)。
///
/// 写しが窓口の外の行の増減に気づくかを確かめる所だけ、保存先に直に行を置く(段 7 まではテストが行を直に置くため ―― 仕様 M7 が許す種類)。
@MainActor
struct ReadingStateStoreTests {
    private func value(_ bookID: String, page: Int = 0, key: String? = nil, updatedAt: Date = Date(),
                       direction: ReadingDirection = .rightToLeft, mode: DisplayMode = .spread) -> ReadingStateStore.Value {
        ReadingStateStore.Value(bookID: bookID, lastPageIndex: page, lastPageKey: key, displayMode: mode,
                                readingDirection: direction, updatedAt: updatedAt)
    }

    /// その本の削除の知らせを数える(知らせはアプリで 1 つの通知センターに出るので、このテストの本だけ)。
    private final class DeletionNotices {
        var bookIDs: [String] = []
        var displayChanges: [String] = []
        private var observers: [NSObjectProtocol] = []
        init(prefix: String) {
            observers.append(NotificationCenter.default.addObserver(forName: .bookReadingStatesDidDelete, object: nil, queue: nil) { [weak self] note in
                let ids = note.userInfo?[BookReadingStateDeletionNotification.bookIDsUserInfoKey] as? Set<String> ?? []
                MainActor.assumeIsolated { self?.bookIDs.append(contentsOf: ids.filter { $0.hasPrefix(prefix) }.sorted()) }
            })
            observers.append(NotificationCenter.default.addObserver(
                forName: ReadingStateStore.lastShownDisplaySettingsDidChange, object: nil, queue: nil
            ) { [weak self] note in
                let id = note.userInfo?["bookID"] as? String
                MainActor.assumeIsolated { if let id, id.hasPrefix(prefix) { self?.displayChanges.append(id) } }
            })
        }
        func stop() { observers.forEach(NotificationCenter.default.removeObserver); observers = [] }
    }

    // MARK: - O1・O2・写し(C4)

    @Test("O1・O2・C4: 開くときの取り出し・横断の読み出しは窓口から。写しは 1 回だけ作り、窓口の外の保存で行が増えたら作り直す")
    func openingAndCrossBookReadsUseOneSnapshot() throws {
        let library = try InMemoryLibrary(label: "reading-store-snapshot")
        defer { library.close() }
        let store = library.readingStates
        let a = store.create(value("/架空/snapshot/a.zip", page: 3, direction: .leftToRight, mode: .single))
        _ = store.create(value("/架空/snapshot/b.zip", page: 1))
        store.scheduleSave()
        store.flushPendingSave()

        #expect(store.openingHandle(forBookID: "/架空/snapshot/a.zip")?.value.lastPageIndex == 3)
        #expect(store.openingHandle(forBookID: "/架空/snapshot/none.zip") == nil)
        #expect(a.value.lastPageIndex == 3)

        let builds = store.cacheBuildCount
        #expect(store.bookIDs == ["/架空/snapshot/a.zip", "/架空/snapshot/b.zip"])
        #expect(store.values().count == 2)
        let shown = store.lastShownDisplaySettings(forBookID: "/架空/snapshot/a.zip")
        #expect(shown?.readingDirection == .leftToRight)
        #expect(shown?.displayMode == .single)
        #expect(store.value(forBookID: "/架空/snapshot/b.zip")?.lastPageIndex == 1)
        // 写しは上の開くときの取り出し(見つからなかった本の全件の側)で作られている。横断の読み出しは作り直さない(段 2 のレビュー R2-5)。
        #expect(store.cacheBuildCount == builds, "横断の読み出しのたびに全件を読み直した")
        let afterReads = store.cacheBuildCount

        // 窓口の外で行を足して保存する(段 7 まではテストがこうする)。写しは捨てられ、次に読むときに作り直される。
        library.context.insert(BookReadingState(bookID: "/架空/snapshot/c.zip", lastPageIndex: 2))
        try library.context.save()
        #expect(store.bookIDs.contains("/架空/snapshot/c.zip"))
        #expect(store.cacheBuildCount == afterReads + 1)

        // 窓口の外で行を消して保存しても、写しは捨てられ、消えた行を返さない(B:C4)。
        let outside = try library.context.fetch(FetchDescriptor<BookReadingState>()).filter { $0.bookID == "/架空/snapshot/b.zip" }
        for row in outside { library.context.delete(row) }
        try library.context.save()
        #expect(store.value(forBookID: "/架空/snapshot/b.zip") == nil)
        #expect(!store.bookIDs.contains("/架空/snapshot/b.zip"))
    }

    @Test("V6: 同じ本の行が 2 つあっても、窓口が返すのは本ごとに 1 つ(横断の読み出しと 1 冊の読み出しが同じ行)")
    func duplicateRowsYieldOneValuePerBook() throws {
        let library = try InMemoryLibrary(label: "reading-store-duplicates")
        defer { library.close() }
        library.context.insert(BookReadingState(bookID: "/架空/dup/a.zip", lastPageIndex: 1))
        library.context.insert(BookReadingState(bookID: "/架空/dup/a.zip", lastPageIndex: 5))
        try library.context.save()
        let store = library.readingStates
        let values = store.values().filter { $0.bookID == "/架空/dup/a.zip" }
        #expect(values.count == 1)
        #expect(values.first == store.value(forBookID: "/架空/dup/a.zip"))
    }

    // MARK: - O3

    @Test("O3: 位置は毎回、表示設定は渡した(変わった)欄だけを書き、更新日時を進める。最後のページの印も書ける")
    func recordPositionWritesOnlyTheChangedDisplayFields() throws {
        let library = try InMemoryLibrary(label: "reading-store-write")
        defer { library.close() }
        let store = library.readingStates
        let old = Date(timeIntervalSince1970: 1_000)
        let handle = store.create(value("/架空/write/a.zip", page: 0, updatedAt: old, direction: .leftToRight, mode: .single))
        store.recordPosition(handle, pageIndex: 4, pageKey: "p05.png", scalingMode: .fitWidth)
        var current = handle.value
        #expect(current.lastPageIndex == 4)
        #expect(current.lastPageKey == "p05.png")
        #expect(current.readingDirection == .leftToRight, "渡さなかった読み方向を書き換えた")
        #expect(current.displayMode == .single, "渡さなかった表示モードを書き換えた")
        #expect(current.scalingMode == .fitWidth)
        #expect(current.updatedAt > old)
        store.recordPosition(handle, pageIndex: 5, pageKey: nil, readingDirection: .rightToLeft)
        store.recordAtLastPage(handle, true)
        current = handle.value
        #expect(current.readingDirection == .rightToLeft)
        #expect(current.isAtLastPage)
        #expect(store.value(forBookID: "/架空/write/a.zip") == current)
    }

    @Test("D-10: 0.4 秒のまとめの保存は窓口が持ち、閉じるときの確定で保存する")
    func pendingSaveIsFlushed() throws {
        let library = try InMemoryLibrary(label: "reading-store-flush")
        defer { library.close() }
        let store = library.readingStates
        _ = store.create(value("/架空/flush/a.zip"))
        store.scheduleSave()
        #expect(store.hasPendingSave)
        #expect(library.context.hasChanges)
        store.flushPendingSave()
        #expect(!store.hasPendingSave)
        #expect(!library.context.hasChanges)
    }

    // MARK: - O4・V2

    @Test("V2・B:E1c・B:C2: 中身が差し替わった本を別の窓で開くと、窓口が古い行を消して削除の知らせを出し、先頭から開いて表示設定は引き継ぎ、先に開いていた窓は以後書かない")
    func aReplacementInAnotherWindowStopsTheFirstWindow() async throws {
        let harness = try ViewerHarness(label: "reading-store-replace")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let notices = DeletionNotices(prefix: book.id)
        defer { notices.stop() }
        let first = await harness.open(book)
        // 表示モード・読み方向・拡大縮小を変えておく(差し替えで作り直した行へ引き継ぐ ―― B:E1c)。
        first.toggleDisplayMode()
        first.toggleReadingDirection()
        first.setScalingMode(.fitWidth)
        first.jump(toPageIndex: 3)
        await first.settle()
        let carried = (first.displayMode, first.readingDirection, first.scalingMode)
        #expect(harness.library.readingStates.value(forBookID: book.id)?.lastPageIndex == 3, "対照: 先の窓が書いていない")

        try FileManager.default.copyItem(
            at: book.sourceURL.appendingPathComponent("p01.png"), to: book.sourceURL.appendingPathComponent("p07.png"))
        let second = await harness.open(try await harness.reloadBook())
        #expect(notices.bookIDs == [book.id], "差し替えで削除の知らせが出ていない")
        // 先頭から開き、表示モード・読み方向・拡大縮小は引き継ぐ(確認は出さない ―― 開いた直後に位置が 0)。
        #expect(second.currentIndex == 0)
        #expect(second.displayMode == carried.0)
        #expect(second.readingDirection == carried.1)
        #expect(second.scalingMode == carried.2)
        let recreated = harness.library.readingStates.value(forBookID: book.id)
        #expect(recreated?.displayMode == carried.0)
        #expect(recreated?.readingDirection == carried.1)
        #expect(recreated?.scalingMode == carried.2)

        first.jump(toPageIndex: 5)
        await first.settle()
        second.jump(toPageIndex: 2)
        await second.settle()
        // 位置は後の窓のもの(先の窓は消えた行へ書かず、新しい行も書かない)。
        #expect(harness.library.readingStates.value(forBookID: book.id)?.lastPageIndex == 2)
        first.jump(toPageIndex: 4)
        await first.settle()
        #expect(harness.library.readingStates.value(forBookID: book.id)?.lastPageIndex == 2, "先の窓が新しい行へ書いた")
    }

    @Test("V2・O4・D-22: 書き出し後の片付け(BookSavedData.deleteAfterExport)は読書位置を消して保存し、削除の知らせを出す(書き出した窓も、同じ本を開いているほかの窓も止まる)")
    func discardingAfterExportPostsTheDeletion() async throws {
        let harness = try ViewerHarness(label: "reading-store-discard")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let notices = DeletionNotices(prefix: book.id)
        defer { notices.stop() }
        let first = await harness.open(book)
        let second = await harness.open(book)
        first.jump(toPageIndex: 2)
        await first.settle()
        // 以前は書き出した窓のビューアが自分で `discardReadingState` を呼んでいた(2026-12-08、段 4 で本ごとの保存データの窓口へ ―― 表 D の D-22)。
        harness.library.savedData.deleteAfterExport(forBookID: book.id)
        #expect(notices.bookIDs == [book.id])
        #expect(harness.library.readingStates.value(forBookID: book.id) == nil)
        #expect(!harness.library.context.hasChanges, "消した後に保存していない")
        first.jump(toPageIndex: 3)
        await first.settle()
        #expect(harness.library.readingStates.value(forBookID: book.id) == nil, "書き出した窓が消えた本の行を書いた")
        second.jump(toPageIndex: 3)
        await second.settle()
        #expect(harness.library.readingStates.value(forBookID: book.id) == nil, "知らせを受けた窓が消えた本の行を書いた")
    }

    @Test("O4: 本ごとの保存データの削除はまとめて消して保存し、削除の知らせを出す")
    func deleteForBookIDsRemovesAndNotifies() throws {
        let library = try InMemoryLibrary(label: "reading-store-delete")
        defer { library.close() }
        let store = library.readingStates
        let notices = DeletionNotices(prefix: "/架空/delete/")
        defer { notices.stop() }
        _ = store.create(value("/架空/delete/a.zip"))
        _ = store.create(value("/架空/delete/b.zip"))
        _ = store.create(value("/架空/delete/c.zip"))
        store.delete(forBookIDs: ["/架空/delete/a.zip", "/架空/delete/c.zip", "/架空/delete/none.zip"])
        let remaining = store.bookIDs.filter { $0.hasPrefix("/架空/delete/") }
        #expect(remaining == ["/架空/delete/b.zip"] as Set<String>)
        #expect(Set(notices.bookIDs) == ["/架空/delete/a.zip", "/架空/delete/c.zip"])
        #expect(!library.context.hasChanges)
    }

    @Test("O13: ビューアは表示設定を変えたときだけ「最後に表示していた向き」の知らせを窓口から出す(ページ送りだけでは出さない)")
    func displayChangesAreAnnouncedButPageTurnsAreNot() async throws {
        let harness = try ViewerHarness(label: "reading-store-display")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let notices = DeletionNotices(prefix: book.id)
        defer { notices.stop() }
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        #expect(notices.displayChanges.isEmpty, "ページ送りで向きの知らせを出した")
        let before = viewer.readingDirection
        viewer.toggleReadingDirection()
        await viewer.settle()
        #expect(notices.displayChanges == [book.id])
        #expect(harness.library.readingStates.lastShownDisplaySettings(forBookID: book.id)?.readingDirection != before)
        #expect(notices.bookIDs.isEmpty)
    }

    // MARK: - O6・O7

    @Test("O6・O7: 付け替えは移った先に行があれば付け替えず、フォルダの本はページの鍵も付け替える")
    func relocationFollowsMovesAndPageKeys() throws {
        let library = try InMemoryLibrary(label: "reading-store-relocate")
        defer { library.close() }
        let store = library.readingStates
        _ = store.create(value("/架空/move/old", page: 2, key: "/架空/move/old/p03.png"))
        _ = store.create(value("/架空/move/taken-from.zip", page: 1))
        _ = store.create(value("/架空/move/taken-to.zip", page: 7))
        store.relocate(["/架空/move/old": "/架空/move/new", "/架空/move/taken-from.zip": "/架空/move/taken-to.zip"])
        #expect(store.value(forBookID: "/架空/move/old") == nil)
        #expect(store.value(forBookID: "/架空/move/new")?.lastPageKey == "/架空/move/new/p03.png")
        #expect(store.value(forBookID: "/架空/move/taken-to.zip")?.lastPageIndex == 7, "移った先の行を上書きした")
        #expect(store.value(forBookID: "/架空/move/taken-from.zip")?.lastPageIndex == 1)
        #expect(!library.context.hasChanges)
    }

    // MARK: - O9・O10

    /// 読み込みの上書きで表示設定が変わった本の知らせは、窓口の戻り値を受けたサービスが出す(PersistenceReviewTableBTests.anOverwriteImportOfReadingStatesIsSilentAndIgnoresTheLimit)。
    @Test("O9・O10: 書き出しは本の ID の順。読み込みは無い本を作り、上書きのときだけ行を書き換え、上書きで表示設定(読み方向・見開き)が変わったかを返す")
    func exportAndImport() throws {
        let library = try InMemoryLibrary(label: "reading-store-json")
        defer { library.close() }
        let store = library.readingStates
        let notices = DeletionNotices(prefix: "/架空/json/")
        defer { notices.stop() }
        _ = store.create(value("/架空/json/b.zip", page: 1))
        _ = store.create(value("/架空/json/a.zip", page: 2))
        #expect(store.exportValues().map(\.bookID).filter { $0.hasPrefix("/架空/json/") } == ["/架空/json/a.zip", "/架空/json/b.zip"])

        let merged = store.applyImported(value("/架空/json/a.zip", page: 9, direction: .leftToRight), overwrite: false)
        #expect(!merged.written)
        #expect(store.value(forBookID: "/架空/json/a.zip")?.lastPageIndex == 2)
        let overwritten = store.applyImported(value("/架空/json/a.zip", page: 9, direction: .leftToRight), overwrite: true)
        #expect(overwritten.written && overwritten.displayChanged)
        let samePosition = store.applyImported(value("/架空/json/b.zip", page: 4), overwrite: true)
        #expect(samePosition.written && !samePosition.displayChanged)
        let created = store.applyImported(value("/架空/json/c.zip", page: 3), overwrite: false)
        #expect(created.written && !created.displayChanged)
        store.saveImported()
        #expect(store.value(forBookID: "/架空/json/a.zip")?.lastPageIndex == 9)
        #expect(store.value(forBookID: "/架空/json/c.zip")?.lastPageIndex == 3)
        #expect(!library.context.hasChanges)
        #expect(notices.bookIDs.isEmpty, "読み込みが削除の知らせを出した")
    }

    @Test("点検表 D8 の K4(F7): 読み込みの場所を探す間に本が動き付け替えが届いたら、移った先の本の ID へ書く(古いパスに行を作らない)")
    func importFollowsARelocationDuringTheWait() async throws {
        let temporary = try TemporaryDirectory("reading-store-import-wait")
        let before = temporary.file("before.cbz")
        let after = temporary.file("after.cbz")
        try Data("x".utf8).write(to: before)
        // 読み込みが見つける場所の綴り(実体のパス)。
        let found = MountTable.normalized(FileIdentityChecks.canonicalPath(of: before) ?? before.path)
        let library = try InMemoryLibrary(label: "reading-store-import-wait")
        defer { library.close() }
        let entry = ExportedBookReadingState(
            bookID: before.path, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: 2, lastPageKey: nil,
            displayMode: DisplayMode.single.rawValue, readingDirection: ReadingDirection.leftToRight.rawValue,
            scalingMode: ScalingMode.fitWidth.rawValue, updatedAt: Date(), recordedPageCount: 6, recordedSourceModificationDate: nil,
            recordedSourceFileSize: nil, isAtLastPage: false)

        // 読み込みの最初の待ち(場所の照合 ―― locateAll の FileIO)で止める。
        let gate = WaitGate()
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                await library.apply(QooLibraryExportFile(readingStates: [entry]),
                                    policies: LibraryImportExportService.ImportPolicies(readingStates: .merge))
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        // 場所を探し終えて待っている間に、アプリの中の操作で本が動いた(付け替えを終えた知らせが届く ―― BookRecordRelocator.apply と同じ出し方)。
        try FileManager.default.moveItem(at: before, to: after)
        let movedTo = MountTable.normalized(FileIdentityChecks.canonicalPath(of: after) ?? after.path)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: found), to: URL(filePath: movedTo))]))
        gate.release()
        _ = await task.value

        let store = library.readingStates
        #expect(store.value(forBookID: found) == nil, "待つ前のパスへ書いた")
        #expect(store.value(forBookID: movedTo)?.lastPageIndex == 2)
    }

    // MARK: - O12

    @Test("O12・B:E7: 保持冊数の上限は古い順に、除く本を飛ばして消す。知らせは出さない")
    func pruningRemovesTheOldestAndStaysSilent() throws {
        let library = try InMemoryLibrary(label: "reading-store-prune")
        defer { library.close() }
        let store = library.readingStates
        let notices = DeletionNotices(prefix: "/架空/prune/")
        defer { notices.stop() }
        for (index, name) in ["a", "b", "c", "d"].enumerated() {
            _ = store.create(value("/架空/prune/\(name).zip", updatedAt: Date(timeIntervalSince1970: Double(1_000 + index))))
        }
        store.pruneIfNeeded(maxTrackedBooks: 2, excludingBookIDs: ["/架空/prune/a.zip"])
        let remaining = store.bookIDs.filter { $0.hasPrefix("/架空/prune/") }
        #expect(remaining == ["/架空/prune/a.zip", "/架空/prune/d.zip"] as Set<String>)
        #expect(notices.bookIDs.isEmpty)
        store.pruneIfNeeded(maxTrackedBooks: 5, excludingBookIDs: [])
        #expect(store.bookIDs.filter { $0.hasPrefix("/架空/prune/") }.count == 2)
    }
}
