import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// ブックマークの書き込みを `BookmarkStore` だけにしたこと(2026-12-08、保存データの読み書きの共通化の段 3 ―― 仕様 docs/plans/db-access-spec-2026-12-07.md の
/// M1b・§5.3 の S2・V1、表 D の D-1・D-3・D-5〜D-7、点検表 D10 の K4 のブックマークの部分。作業表 docs/plans/db-access-stage3-worktable-2026-12-08.md)を、
/// **マスの言う入口から**確かめる(ビューアを開く・ブックマークを足す・ページを除外した後の読み直し・目次の取り込み・保存データの読み込み)。
@MainActor
struct BookmarkEntryTests {
    /// その本の `.bookmarksDidChange` を、出した相手ごとに数える(知らせはアプリで 1 つの通知センターに出るので、このテストの本だけ)。
    private final class BookmarkNotices {
        var senders: [ObjectIdentifier?] = []
        private var observer: NSObjectProtocol?
        init(bookID: String) {
            observer = NotificationCenter.default.addObserver(forName: .bookmarksDidChange, object: nil, queue: nil) { [weak self] note in
                guard note.userInfo?["bookID"] as? String == bookID else { return }
                let sender = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated { self?.senders.append(sender) }
            }
        }
        func stop() { if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil }
    }

    @Test("V1・D-7・O3・O13・B:C4: ビューアの「ブックマークを追加」は窓口が書いて保存し、知らせも窓口が出す。窓口の写しと一覧はその場で新しく、ビューアにも出る")
    func addingFromTheViewerWritesThroughTheStore() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-add")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        let store = harness.library.bookmarks
        let notices = BookmarkNotices(bookID: book.id)
        defer { notices.stop() }
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        let builds = store.cacheBuildCount

        #expect(viewer.addBookmark())
        #expect(notices.senders == [ObjectIdentifier(store)], "知らせを出したのが窓口でない: \(notices.senders)")
        #expect(store.rows(forBookID: book.id).map(\.pageKey) == [book.pages[2].sortKey])
        #expect(store.groups.contains { $0.bookID == book.id }, "窓口の一覧が古い(B:C4)")
        #expect(viewer.bookmarks.map(\.pageIndex) == [2])
        #expect(!harness.library.context.hasChanges, "保存していない")
        #expect(store.cacheBuildCount == builds, "書き込みのたびに全件を読み直した")
        // 同じページにもう一度は足さない(窓口も足さない)。
        #expect(!viewer.addBookmark())
        #expect(store.rows(forBookID: book.id).count == 1)
    }

    @Test("D-1・D-5・O1・O7・B:E1b: ビューアの読み直しは窓口の写しを引き、鍵の解決と番号の振り直しは窓口が保存する(知らせは出さない)")
    func renumberingOnReloadIsSavedByTheStoreWithoutNotice() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-renumber")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let store = harness.library.bookmarks
        // 番号が今の並びとずれた行(鍵は 4 ページ目、番号は 0)。開いたときに窓口が鍵から番号を振り直して保存する(D-1)。
        #expect(store.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[3].sortKey, name: "p4"))
        let notices = BookmarkNotices(bookID: book.id)
        defer { notices.stop() }
        let savesBeforeOpen = store.saveCount
        let viewer = await harness.open(book)
        #expect(viewer.bookmarks.map(\.pageIndex) == [3])
        #expect(store.rows(forBookID: book.id).map(\.pageIndex) == [3], "開いたときの振り直しを窓口の行へ書いていない")
        #expect(store.saveCount == savesBeforeOpen + 1, "開いたときの振り直しを保存していない")
        #expect(store.lastSaveErrorMessage == nil)
        #expect(notices.senders.isEmpty, "開いたときの鍵の解決で知らせを出した")
        let builds = store.cacheBuildCount
        let savesBeforeReload = store.saveCount

        // 2 ページ目を除外する(本を開いたまま並びが変わる)。ビューアはレイアウトを読み直すときにブックマークの番号を振り直す。
        harness.library.layouts.setPageLayoutState(for: viewer.book, pageKey: book.pages[1].sortKey, state: .excluded)
        #expect(await eventuallyHere { viewer.bookmarks.map(\.pageIndex) == [2] })
        #expect(store.rows(forBookID: book.id).map(\.pageIndex) == [2], "振り直した番号を窓口の行へ書いていない")
        #expect(store.saveCount == savesBeforeReload + 1, "振り直しを保存していない")
        #expect(notices.senders.isEmpty, "鍵の解決で知らせを出した: \(notices.senders)")
        #expect(store.cacheBuildCount == builds, "読み直しのたびに全件を読んだ")
    }

    @Test("D-3・O4・O12: 中身が差し替わった本を開くと、今の中身に無いページのブックマークを窓口が消して保存し、知らせを出す")
    func aReplacementDeletesMissingBookmarksThroughTheStore() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-replace")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let store = harness.library.bookmarks
        #expect(store.addBookmark(bookID: book.id, pageIndex: 1, pageKey: book.pages[1].sortKey, name: "kept"))
        #expect(store.addBookmark(bookID: book.id, pageIndex: 4, pageKey: book.pages[4].sortKey, name: "gone"))
        let first = await harness.open(book)
        first.releaseResources()
        // p05 を消し、p07・p08 を足す(ページ数も変わる ―― 差し替えと判断される)。
        try FileManager.default.removeItem(at: book.sourceURL.appendingPathComponent("p05.png"))
        for name in ["p07.png", "p08.png"] {
            try FileManager.default.copyItem(at: book.sourceURL.appendingPathComponent("p01.png"), to: book.sourceURL.appendingPathComponent(name))
        }
        let notices = BookmarkNotices(bookID: book.id)
        defer { notices.stop() }
        let saves = store.saveCount
        let reopened = await harness.open(try await harness.reloadBook())
        #expect(store.rows(forBookID: book.id).map(\.name) == ["kept"])
        #expect(reopened.bookmarks.map(\.name) == ["kept"])
        #expect(store.saveCount > saves, "消した後に保存していない")
        // 知らせは以前と同じく次のコマで出る(仕様 O13 ―― 段 3 のレビュー R3-6)。
        #expect(await eventuallyHere { notices.senders.contains(ObjectIdentifier(store)) }, "削除の知らせを窓口が出していない: \(notices.senders)")
        #expect(store.groups.first { $0.bookID == book.id }?.count == 1)
    }

    @Test("D-6・O3: 初めて開く PDF のアウトラインは、窓口が目次由来の行として書き、知らせも窓口が出す")
    func theOutlineImportWritesThroughTheStore() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-outline")
        defer { harness.close() }
        // 共有のフィクスチャは読むだけ(ブックマークは本の ID で、このテストのライブラリにだけ書く)。
        let book = try await FixtureBook.load(fixture: "pdf/pdf-outline.pdf")
        let notices = BookmarkNotices(bookID: book.id)
        defer { notices.stop() }
        let saves = harness.library.bookmarks.saveCount
        let viewer = await harness.open(book)
        await viewer.settle()
        let rows = harness.library.bookmarks.rows(forBookID: book.id)
        #expect(Set(rows.map(\.name)) == ["第1章", "1.1 節", "第2章"])
        let allDerived = rows.allSatisfy { $0.isEpubDerived }
        #expect(allDerived)
        // 共有のフィクスチャの本なので、並んで走るほかのテストのストアも同じ本の ID で知らせを出しうる。このストアが出したことだけを見る(段 3 のレビュー R3-8)。
        #expect(notices.senders.contains(ObjectIdentifier(harness.library.bookmarks)))
        #expect(harness.library.bookmarks.saveCount == saves + 1, "取り込みの保存が 1 回でない")
        #expect(viewer.bookmarks.count == 3)
    }

    @Test("D-6・R3-1: 目次・アウトラインの取り込みは、同じページを指す項目もそれぞれ足す(以前のビューアと同じ)。保存 1 回で、知らせは窓口が出す")
    func tableOfContentsKeepsEntriesThatShareAPage() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-toc-duplicates")
        defer { library.close() }
        let store = library.bookmarks
        let notices = BookmarkNotices(bookID: "/架空/toc/book.pdf")
        defer { notices.stop() }
        let saves = store.saveCount
        let added = store.addTableOfContentsBookmarks(bookID: "/架空/toc/book.pdf", entries: [
            (pageIndex: 0, pageKey: "p01", name: "第1章"), (pageIndex: 0, pageKey: "p01", name: "1.1 節"), (pageIndex: 3, pageKey: "p04", name: "第2章"),
        ])
        #expect(added == 3)
        #expect(store.rows(forBookID: "/架空/toc/book.pdf").map(\.name).sorted() == ["1.1 節", "第1章", "第2章"])
        let allDerived = store.rows(forBookID: "/架空/toc/book.pdf").allSatisfy { $0.isEpubDerived }
        #expect(allDerived)
        #expect(store.saveCount == saves + 1)
        #expect(notices.senders == [ObjectIdentifier(store)])
    }

    @Test("V1・表 E: 同じ本を開いているほかの窓は、窓口が出した知らせで読み直す")
    func anotherWindowReloadsOnTheStoresNotice() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-other-window")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let first = await harness.open(book)
        let second = await harness.open(book)
        first.jump(toPageIndex: 4)
        await first.settle()
        #expect(first.addBookmark())
        #expect(await eventuallyHere { second.bookmarks.map(\.pageIndex) == [4] })
        #expect(first.bookmarks.map(\.pageIndex) == [4])
    }

    @Test("O2・O6: 付け替え役(BookRecordRelocator.apply)は、ブックマークだけを持つ本も数えて付け替える")
    func theRelocatorFollowsBookmarkOnlyBooks() async throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-relocate")
        defer { library.close() }
        let temporary = try TemporaryDirectory("bookmark-entry-relocate")
        let from = temporary.file("a.zip")
        let to = temporary.file("b.zip")
        try Data("x".utf8).write(to: from)
        #expect(library.bookmarks.addBookmark(bookID: from.path, pageIndex: 1, pageKey: "p02.png", name: "p2"))
        try FileManager.default.moveItem(at: from, to: to)
        let relocator = BookRecordRelocator(bookSavedData: library.savedData)
        await relocator.apply(FileSystemChange(relocations: [.init(from: from, to: to)])).value
        #expect(library.bookmarks.rows(forBookID: from.path).isEmpty)
        #expect(library.bookmarks.rows(forBookID: to.path).map(\.name) == ["p2"])
    }

    @Test("O5: すべてのブックマークの削除は、まとめて消して保存し、本を問わない知らせ(bookID なし)を出す")
    func deletingEveryBookmarkSavesAndNotifiesWithoutABook() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-delete-all")
        defer { library.close() }
        let store = library.bookmarks
        #expect(store.addBookmark(bookID: "/架空/delete-all/a.zip", pageIndex: 0, pageKey: "p01.png", name: "a"))
        #expect(store.addBookmark(bookID: "/架空/delete-all/b.zip", pageIndex: 0, pageKey: "p01.png", name: "b"))
        var bookless = 0
        let observer = NotificationCenter.default.addObserver(forName: .bookmarksDidChange, object: store, queue: nil) { note in
            let hasBook = note.userInfo?["bookID"] != nil
            MainActor.assumeIsolated { if !hasBook { bookless += 1 } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        store.deleteAllBookmarks()
        #expect(store.rows(forBookID: "/架空/delete-all/a.zip").isEmpty && store.rows(forBookID: "/架空/delete-all/b.zip").isEmpty)
        #expect(store.groups.isEmpty)
        #expect(try library.context.fetch(FetchDescriptor<Bookmark>()).isEmpty)
        #expect(!library.context.hasChanges)
        #expect(bookless == 1)
    }

    @Test("V1・表 E: ブックマークを足した窓は、窓口が出した自分の書き込みの知らせも受けて読み直す(明示の読み直しと合わせて 2 回)")
    func theWritingWindowAlsoReloadsOnItsOwnNotice() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-own-notice")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 1)
        await viewer.settle()
        let before = viewer.bookmarkReloadCount
        #expect(viewer.addBookmark())
        #expect(await eventuallyHere { viewer.bookmarkReloadCount == before + 2 }, "自分の書き込みの知らせで読み直していない: \(viewer.bookmarkReloadCount - before) 回")
    }

    @Test("D-5: シークレットの窓は、番号のずれたブックマークを表示用の写しで今の並びに合わせ、窓口の行は書き換えず保存もしない")
    func aPrivateWindowRenumbersOnlyItsDisplayCopies() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-private")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let store = harness.library.bookmarks
        // 鍵は 4 ページ目、番号は 0(今の並びとずれた行)。
        #expect(store.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[3].sortKey, name: "p4"))
        let saves = store.saveCount
        let viewer = await harness.open(book, skipsPersistence: true)
        #expect(viewer.bookmarks.map(\.pageIndex) == [3], "表示用の写しに今の番号を当てていない")
        #expect(store.rows(forBookID: book.id).map(\.pageIndex) == [0], "シークレットの窓が窓口の行を書き換えた")
        #expect(store.saveCount == saves, "シークレットの窓が保存した")
    }

    @Test("O3・O13: 名前の変更(1 件・一括)は窓口が書いて保存し、本の ID を付けた知らせを出す")
    func renamingSavesAndNotifies() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-rename")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/架空/rename/book.zip"
        #expect(store.addBookmark(bookID: bookID, pageIndex: 0, pageKey: "p01.png", name: "a"))
        #expect(store.addBookmark(bookID: bookID, pageIndex: 1, pageKey: "p02.png", name: "b"))
        let notices = BookmarkNotices(bookID: bookID)
        defer { notices.stop() }
        var saves = store.saveCount
        let first = try #require(store.rows(forBookID: bookID).first { $0.name == "a" })
        #expect(store.rename(bookmarkID: first.id, to: "改名"))
        #expect(store.rows(forBookID: bookID).contains { $0.name == "改名" })
        #expect(store.saveCount == saves + 1)
        #expect(notices.senders == [ObjectIdentifier(store)])

        saves = store.saveCount
        let renames = store.rows(forBookID: bookID).map { (bookmarkID: $0.id, newName: "一括-\($0.pageIndex)") }
        #expect(store.renameBookmarks(bookID: bookID, renames: renames) == 2)
        #expect(Set(store.rows(forBookID: bookID).map(\.name)) == ["一括-0", "一括-1"])
        #expect(store.saveCount == saves + 1, "一括の名前の変更の保存が 1 回でない")
        #expect(notices.senders == [ObjectIdentifier(store), ObjectIdentifier(store)])
    }

    @Test("R14・V10(段 5b): 名前の変更は、開いているビューアの一覧(値の写し)に新しい値として届き、一覧が変わったと見分けられる(ViewerView が AppState へ渡す契機)。AppState は受け取った新しい名前を持つ。以前は行の観測に頼っていた")
    func aRenameReachesTheViewerAndTheMenuListAsNewValues() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-rename-values")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 3)
        let viewer = await harness.open(book)
        #expect(viewer.addBookmark(atIndex: 1))
        await viewer.settle()
        let before = try #require(viewer.bookmarks.first)
        let state = AppState(usesPageListCache: false)
        state.updateCurrentBookmarks(viewer.bookmarks)

        #expect(harness.library.bookmarks.rename(bookmarkID: before.id, to: "改名"))
        await viewer.settle()
        let after = try #require(viewer.bookmarks.first)
        #expect(after.id == before.id)
        #expect(after.name == "改名")
        // 値の比較は全部の欄 ―― 一覧が変わったと見分けられる(ViewerView の `.onChange(of: viewModel.bookmarks)` が AppState へ渡す契機)。
        #expect(viewer.bookmarks != [before])
        let revision = state.currentBookmarksRevision
        state.updateCurrentBookmarks(viewer.bookmarks)
        #expect(state.currentBookmarks.map(\.name) == ["改名"])
        #expect(state.currentBookmarksRevision == revision &+ 1)
    }

    @Test("段 5b のレビュー R5b-1: 開いている最中に鍵の無い古い行が来たら、通常の窓の一覧では窓口が埋めた鍵を持つ(除外ページの判定に使える)")
    func aLegacyRowAddedWhileOpenShowsWithItsResolvedKey() async throws {
        let harness = try ViewerHarness(label: "bookmark-entry-legacy-while-open")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 3)
        let viewer = await harness.open(book)
        // 鍵を渡さずに足す(一括リネームの表紙の追加で鍵が無いとき・制御口と同じ形)。窓口の知らせでビューアが読み直す。
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, name: "古い"))
        await viewer.settle()
        let shown = try #require(viewer.bookmarks.first { $0.name == "古い" })
        #expect(shown.pageKey == book.pages[1].sortKey, "鍵の解決の前の値を表示に使った")
    }

    @Test("O4: 1 件の削除と 1 冊ぶんの削除は窓口が消して保存し、知らせを出す")
    func deletingOneOrABooksBookmarksSavesAndNotifies() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-delete")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/架空/delete/book.zip"
        for index in 0..<3 { #expect(store.addBookmark(bookID: bookID, pageIndex: index, pageKey: "p0\(index).png", name: "b\(index)")) }
        let notices = BookmarkNotices(bookID: bookID)
        defer { notices.stop() }
        var saves = store.saveCount
        let one = try #require(store.rows(forBookID: bookID).first { $0.pageIndex == 1 })
        store.delete(bookmarkID: one.id, bookID: bookID)
        #expect(store.rows(forBookID: bookID).count == 2)
        #expect(store.saveCount == saves + 1)
        saves = store.saveCount
        store.deleteAllBookmarks(forBookID: bookID)
        #expect(store.rows(forBookID: bookID).isEmpty)
        #expect(store.saveCount == saves + 1)
        #expect(!store.groups.contains { $0.bookID == bookID })
        #expect(try library.context.fetch(FetchDescriptor<Bookmark>()).filter { $0.bookID == bookID }.isEmpty)
        #expect(notices.senders == [ObjectIdentifier(store), ObjectIdentifier(store)])
    }

    @Test("O7・O13: 本を開いていない経路(編集ウインドウ)の番号の振り直しは、窓口が保存して知らせる。変わらなければ何もしない")
    func renumberingFromTheEditorSavesAndNotifies() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-renumber-editor")
        defer { library.close() }
        let store = library.bookmarks
        let bookID = "/架空/renumber/book.zip"
        #expect(store.addBookmark(bookID: bookID, pageIndex: 0, pageKey: "p04.png", name: "p4"))
        let notices = BookmarkNotices(bookID: bookID)
        defer { notices.stop() }
        let keys = ["p01.png", "p02.png", "p03.png", "p04.png"]
        let saves = store.saveCount
        #expect(store.renumberBookmarks(forBookID: bookID, currentOrderedKeys: keys, legacyOrderedKeys: { [] }))
        #expect(store.rows(forBookID: bookID).map(\.pageIndex) == [3])
        #expect(store.saveCount == saves + 1)
        #expect(notices.senders == [ObjectIdentifier(store)])
        #expect(!store.renumberBookmarks(forBookID: bookID, currentOrderedKeys: keys, legacyOrderedKeys: { [] }))
        #expect(store.saveCount == saves + 1)
    }

    @Test("O13: 付け替えは窓口が保存し、古い・新しい本の ID を入れた知らせを出す")
    func relocationNotifiesWithBothBookIDs() throws {
        let library = try InMemoryLibrary(label: "bookmark-entry-relocation-notice")
        defer { library.close() }
        let store = library.bookmarks
        #expect(store.addBookmark(bookID: "/架空/relocate/old.zip", pageIndex: 0, pageKey: "p01.png", name: "a"))
        var received: Set<String> = []
        let observer = NotificationCenter.default.addObserver(forName: .bookmarksDidChange, object: store, queue: nil) { note in
            let ids = note.userInfo?[BookRelocationPlan.relocatedBookIDsUserInfoKey] as? Set<String> ?? []
            MainActor.assumeIsolated { received.formUnion(ids) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let saves = store.saveCount
        let moved = store.applyBookRelocation(BookRelocationPlan(bookIDs: ["/架空/relocate/old.zip": "/架空/relocate/new.zip"], directoryBookIDs: []))
        #expect(moved == 1)
        #expect(store.rows(forBookID: "/架空/relocate/new.zip").map(\.name) == ["a"])
        #expect(store.saveCount == saves + 1)
        #expect(received == ["/架空/relocate/old.zip", "/架空/relocate/new.zip"])
    }

    @Test("点検表 D10 の K4(F7 のブックマークの部分): 読み込みが本を読む待ちの間に本が動いたら、移った先で読み込み直して、移った先の本へ書く(古いパスへ書かない)")
    func importFollowsABookThatMovedDuringTheWait() async throws {
        let temporary = try TemporaryDirectory("bookmark-entry-import-wait")
        let library = try InMemoryLibrary(label: "bookmark-entry-import-wait")
        defer { library.close() }
        let before = temporary.file("book")
        try FixtureFolder.make(at: before, pages: (1...3).map { FixtureFolder.Page(String(format: "p%02d.png", $0), number: UInt8($0)) })
        let found = MountTable.normalized(FileIdentityChecks.canonicalPath(of: before) ?? before.path)
        let entry = ExportedBookmarkEntry(
            bookID: found, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil,
            bookmarks: [ExportedBookmark(page: "\(found)/p02.png", name: "p2")])

        // 本を読み終えた後の待ちで止める(場所の照合・本の読み込みは FileIO の待ちを何回か通る。止めずに同じ読み込みを別のライブラリで 1 回流して
        // 数え、最後の待ちで止める ―― それより前で止めると、解いた後に本を探す時点で本がもう動いていて、直す前の形でも書かれない)。
        let probe = try InMemoryLibrary(label: "bookmark-entry-import-wait-probe")
        defer { probe.close() }
        let counter = WaitGate(holding: [])
        _ = await WaitGate.$current.withValue(counter) {
            await probe.apply(QooLibraryExportFile(bookmarks: [entry]),
                              policies: LibraryImportExportService.ImportPolicies(bookmarks: .merge))
        }
        let lastWait = counter.arrivedKinds.count - 1
        #expect(lastWait >= 0)
        #expect(probe.bookmarks.rows(forBookID: found).count == 1, "対照: 動かなければ書く")

        let gate = WaitGate(holding: [lastWait])
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                await library.apply(QooLibraryExportFile(bookmarks: [entry]),
                                    policies: LibraryImportExportService.ImportPolicies(bookmarks: .merge))
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        let after = temporary.file("book-moved")
        try FileManager.default.moveItem(at: before, to: after)
        let movedTo = MountTable.normalized(FileIdentityChecks.canonicalPath(of: after) ?? after.path)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: found), to: URL(filePath: movedTo))]))
        gate.release()
        let summary = await task.value

        #expect(library.bookmarks.rows(forBookID: found).isEmpty, "待つ前のパスへ書いた")
        // ページの鍵(フォルダの本は絶対パス)も移った先のもの。
        #expect(library.bookmarks.rows(forBookID: movedTo).map(\.pageKey) == ["\(movedTo)/p02.png"])
        #expect(summary.bookmarksSkippedBookIDs.isEmpty)
    }
}
