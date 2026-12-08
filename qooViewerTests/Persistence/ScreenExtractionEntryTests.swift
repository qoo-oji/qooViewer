import Foundation
import Testing

@testable import qooViewer

/// 画面の中にあった処理を、ビューモデル・小さな型へ取り出した所を、**画面が呼ぶ入口から**確かめる(2026-12-08、保存データの読み書きの共通化の
/// 段 5g ―― 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7)。
///
/// - 掃除のウインドウ(g7、台帳 B:(E4 の続き) の S1〜S10): 削除の確認の文が「取り消せない」と言い、確かめて消すとページ一覧のキャッシュも消え、
///   取り消しの積み場所には積まない。
/// - 「ブックマーク・レイアウトの編集」ウインドウ(g7、台帳 B:E10:S3〜S7。g2、表 E の「移動に付いていく画面」のブックマークの一覧): レイアウトの
///   削除の確認の文が「取り消せない」と言い、積まない(ブックマークだけの削除は積む)。選んだ本と確認の相手が付け替えに付いていく。
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct ScreenExtractionEntryTests {
    private let japanese = Locale(identifier: "ja")

    // MARK: - 掃除のウインドウ(g7)

    @Test("台帳 B:(E4 の続き): 掃除のウインドウの削除の確認は「この操作は取り消せません。」と言い、確かめるとページ一覧のキャッシュまで消す(取り消しの積み場所に積まないことは型の作りで保証する ―― 削除の口は積み場所を受け取らない)")
    func theCleanupWindowSaysDeletionCannotBeUndone() async throws {
        let temporary = try TemporaryDirectory("screen-cleanup-confirm")
        let library = try InMemoryLibrary(label: "screen-cleanup-confirm")
        defer { library.close() }
        let suite = PreferencesSuite(label: "screen-cleanup-confirm")
        defer { withExtendedLifetime(suite) {} }
        // ページ一覧のキャッシュを差し込んだ窓口(テストの既定の窓口はキャッシュを持たない ―― BookSavedData.defaultPageListCache)。
        let caches = BookDiskCaches(directory: temporary.file("caches"))
        let savedData = BookSavedData(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            collectionStore: library.collections, readingStates: library.readingStates, pageListCache: caches.pageLists)
        var builder = ZipFixtureBuilder()
        for number in 1...3 { builder.add(String(format: "p%02d.png", number), PageImageFactory.png(number: UInt8(number))) }
        let url = temporary.file("book.cbz")
        try builder.write(to: url)
        let stored = OneShotSignal()
        let book = try await BookLoader.load(from: url, cachesPageList: true, caches: caches, onPageListStored: { stored.fire() })
        #expect(await stored.wait())
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[0].sortKey, name: "p1"))

        let viewModel = LibraryCleanupViewModel(savedData: savedData, folderAccess: FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults))
        viewModel.setPresented(true)
        let row = try #require(viewModel.rows.first { $0.bookID == book.id })
        viewModel.requestDeletion(of: row)
        let deletion = try #require(viewModel.pendingDeletion)
        #expect(deletion.bookIDs == [book.id])
        #expect(LibraryCleanupViewModel.deletionMessage(locale: japanese).contains("この操作は取り消せません。"))
        #expect(LibraryCleanupViewModel.deletionTitle(for: deletion, locale: japanese).contains(row.fileName))

        viewModel.confirmDeletion(deletion)
        #expect(library.bookmarks.rows(forBookID: book.id).isEmpty)
        #expect(!viewModel.rows.contains { $0.bookID == book.id })
        let bookID = book.id
        let pageLists = caches.pageLists
        #expect(await eventually { await pageLists.pageList(forBookID: bookID) == nil }, "ページ一覧のキャッシュを消さない")
        // 掃除のウインドウの削除(`confirmDeletion`)は取り消しの積み場所を受け取らない ―― 型の作りで積めない(確認の文のとおり)。

        // まとめての削除(チェックした本)は冊数を言う。閉じたら確認の相手を捨てる。
        viewModel.selectedBookIDs = ["/架空/screen-cleanup-confirm/a.zip", "/架空/screen-cleanup-confirm/b.zip"]
        viewModel.requestDeletionOfSelection()
        let batch = try #require(viewModel.pendingDeletion)
        #expect(batch.displayName == nil)
        #expect(LibraryCleanupViewModel.deletionTitle(for: batch, locale: japanese).contains("2"))
        viewModel.setPresented(false)
        #expect(viewModel.pendingDeletion == nil, "閉じても確認の相手が残った")
    }

    @Test("台帳 B:(E4 の続き): シークレットフォルダの設定の「既存の保存データの削除」の確認も「この操作は取り消せません。」と言い、開いている本は消す冊数から外して言う")
    func theSecretFolderDeletionSaysItCannotBeUndone() {
        // 数は互いに重ならない値にする(保存データあり 5・開いている 2・履歴 1 ―― 消す冊数 3 と、引く前の 5 を見分ける。段 5g のレビュー R5g-4:
        // 以前は 3・1・2 で、引かなくても履歴の「2」で通った)。
        let message = SecretFolderSavedData.deletionMessage(saved: 5, history: 1, open: 2, locale: japanese)
        #expect(message.contains("この操作は取り消せません。"))
        #expect(message.contains("3"), "開いている本を消す冊数から外していない")
        #expect(!message.contains("5"), "開いている本も消す冊数に数えた")
        let withoutOpen = SecretFolderSavedData.deletionMessage(saved: 3, history: 2, open: 0, locale: japanese)
        #expect(withoutOpen.contains("この操作は取り消せません。"))
        #expect(withoutOpen.count < message.count, "開いている本が無いのに「閉じてから」を足した")
        #expect(SecretFolderSavedData.deletionMessage(saved: 3, history: 2, open: 0, locale: Locale(identifier: "en"))
                    .contains("This can't be undone."))
    }

    // MARK: - ブックマーク・レイアウトの編集(g7・g2)

    @Test("台帳 B:E10:S3〜S7: 編集ウインドウのレイアウトの削除の確認は「この操作は取り消せません。」と言う(積まないことは型の作りで保証する ―― レイアウトの削除の口は積み場所を受け取らない)。ブックマークだけの削除は「取り消せる」と言い、積む")
    func theEditorSaysLayoutDeletionCannotBeUndone() async throws {
        let harness = try ViewerHarness(label: "screen-editor-confirm")
        defer { harness.close() }
        let library = harness.library
        let book = try await harness.makeBook(pageCount: 3)
        library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[0].sortKey, name: "p1"))
        let undo = DataUndoStack()
        let targets = BookmarkEditorTargets()

        #expect(BookmarkEditorTargets.deleteLayoutMessage(locale: japanese).contains("この操作は取り消せません。"))
        #expect(BookmarkEditorTargets.deleteBookmarksAndLayoutMessage(locale: japanese).contains("この操作は取り消せません。"))
        #expect(!BookmarkEditorTargets.deleteBookmarksMessage(locale: japanese).contains("取り消せません"))

        targets.pendingDeleteLayoutBookID = book.id
        targets.confirmDeleteLayout(isListed: { _ in true }, savedData: library.savedData)
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == nil)
        #expect(targets.pendingDeleteLayoutBookID == nil)
        // レイアウトの削除の口(`confirmDeleteLayout`)は取り消しの積み場所を受け取らない ―― 型の作りで積めない(確認の文のとおり)。

        // ブックマークだけの削除は積む(取り消せる)。
        targets.pendingDeleteBookmarksBookID = book.id
        targets.confirmDeleteBookmarks(isListed: { _ in true }, bookmarkStore: library.bookmarks, recordingOn: undo)
        #expect(library.bookmarks.rows(forBookID: book.id).isEmpty)
        #expect(undo.undoTop != nil, "ブックマークの全削除を積まない")

        // 一覧からもう消えた本は消さない(画面が鳴らして false を返す)。確認の相手は外す。
        library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        targets.pendingDeleteBookmarksAndLayoutBookID = book.id
        targets.confirmDeleteBookmarksAndLayout(isListed: { _ in false }, savedData: library.savedData)
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == .leftToRight)
        #expect(targets.pendingDeleteBookmarksAndLayoutBookID == nil)

        // 一覧にある本なら、ブックマークとレイアウトを両方消す(積まないことは型の作りで保証する)。
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, pageKey: book.pages[1].sortKey, name: "p2"))
        targets.pendingDeleteBookmarksAndLayoutBookID = book.id
        targets.confirmDeleteBookmarksAndLayout(isListed: { _ in true }, savedData: library.savedData)
        #expect(library.bookmarks.rows(forBookID: book.id).isEmpty, "ブックマークを消さない")
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == nil, "レイアウトを消さない")
    }

    @Test("表 E の S1・S3〜S7・S9: 編集ウインドウの選んだ本と、出している 3 つの確認の相手は、付け替えの知らせ(.booksDidRelocate)で移った先の本へ移る")
    func theEditorTargetsFollowARelocationNotice() {
        let old = "/架空/screen-editor-relocation/old.zip"
        let new = "/架空/screen-editor-relocation/new.zip"
        let other = "/架空/screen-editor-relocation/other.zip"
        let targets = BookmarkEditorTargets()
        targets.selectedBookID = old
        targets.pendingDeleteBookmarksBookID = old
        targets.pendingDeleteLayoutBookID = old
        targets.pendingDeleteBookmarksAndLayoutBookID = other

        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))

        #expect(targets.selectedBookID == new)
        #expect(targets.pendingDeleteBookmarksBookID == new)
        #expect(targets.pendingDeleteLayoutBookID == new)
        #expect(targets.pendingDeleteBookmarksAndLayoutBookID == other, "関わらない本まで動かした")
    }

    // MARK: - 書き出し・読み込みのウインドウの既定(g8)

    @Test("台帳 B:E8:設定: 保存データの書き出しのウインドウは「環境設定」と規則を外して開き、読み込みのウインドウは「環境設定」と規則を「無視」で開く(本ごとのデータは入れる・足す)")
    func theBackupWindowsLeaveSettingsOutByDefault() {
        let export = LibraryImportExportService.ExportSelection.windowDefault
        #expect(!export.includeSettings)
        #expect(!export.includeMetadataRules)
        let includesPerBookData = export.includeBookmarks && export.includeLayouts && export.includeMetadata && export.includeCollections
            && export.includeReadingStates && export.includeSmartLibrary && export.includeFileBrowser
        #expect(includesPerBookData)
        let policies = LibraryImportExportService.ImportPolicies.windowDefault
        #expect(policies.settings == .ignore)
        #expect(policies.metadataRules == .ignore)
        let perBook: [LibraryImportExportService.ImportPolicy] = [
            policies.bookmarks, policies.layouts, policies.metadata, policies.collections, policies.readingStates,
            policies.smartLibrary, policies.fileBrowser,
        ]
        let allMerge = perBook.allSatisfy { $0 == .merge }
        #expect(allMerge)
    }

    // MARK: - 環境設定「キャッシュ」(g9)

    @Test("台帳 B:E14:キャッシュ: 環境設定「キャッシュ」で消せるのはページのサムネイル・ページ一覧・ファイルブラウザの絵で、コレクションの札は並べない")
    func theCachePaneListsOnlyTheThreeCaches() {
        #expect(CacheSettingsEntry.allCases == [.pageThumbnails, .pageLists, .fileBrowserThumbnails])
    }

    // MARK: - 一括の名前の変更(g3)

    @Test("台帳 C:U4:E2: 一括の名前の変更は、ページ順に名前を付け替える(表紙を割り当てない形はその場で書く)")
    func bulkRenameRenamesInPageOrder() async throws {
        let harness = try ViewerHarness(label: "screen-bulk-rename")
        defer { harness.close() }
        let library = harness.library
        let book = try await harness.makeBook(pageCount: 4)
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 3, pageKey: book.pages[3].sortKey, name: "d"))
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, pageKey: book.pages[1].sortKey, name: "b"))
        let target = BulkRenameTarget(bookID: book.id)
        let sorted = library.bookmarks.bookmarks(forBookID: book.id).sorted { $0.pageIndex < $1.pageIndex }

        let work = target.apply(
            bookmarks: sorted, assignFixedCover: false,
            options: .init(startNumber: 10, prefix: "第", suffix: "話"),
            store: library.bookmarks, savedData: library.savedData)
        #expect(work == nil, "表紙を足さない形は待たずに書く")
        let names = library.bookmarks.bookmarks(forBookID: book.id).sorted { $0.pageIndex < $1.pageIndex }.map(\.name)
        #expect(names == ["第10話", "第11話"])
    }

    @Test("台帳 C:U4:E2・表 E の「移動に付いていく画面」: 表紙を足す一括の名前の変更は、識別子を求める待ちの間に本が動いたら、移った先の本へ表紙を足して名前を付け替える")
    func bulkRenameFollowsABookThatMovedWhileAddingTheCover() async throws {
        let harness = try ViewerHarness(label: "screen-bulk-rename-moved")
        defer { harness.close() }
        let library = harness.library
        let book = try await harness.makeBook(pageCount: 3)
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 2, pageKey: book.pages[2].sortKey, name: "c"))
        let target = BulkRenameTarget(bookID: book.id)
        target.coverPageKey = book.pages[0].sortKey
        let sorted = library.bookmarks.bookmarks(forBookID: book.id).sorted { $0.pageIndex < $1.pageIndex }
        let options = BulkBookmarkRenaming.Options(assignsFixedCover: true, coverName: "表紙", startNumber: 1)

        let gate = WaitGate(holding: [0])
        let work = try #require(WaitGate.$current.withValue(gate) {
            target.apply(bookmarks: sorted, assignFixedCover: true, options: options,
                         store: library.bookmarks, savedData: library.savedData)
        })
        #expect(await eventuallyHere { gate.heldCount == 1 })
        // アプリの中の移動と同じ順: 付け替え役が保存先を書き換えてから、付け替えの知らせを出す。
        let new = MountTable.normalized(book.sourceURL.deletingLastPathComponent().appendingPathComponent("moved-book").path)
        library.bookmarks.applyBookRelocation(BookRelocationPlan(bookIDs: [book.id: new], directoryBookIDs: [new]))
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: book.sourceURL, to: URL(filePath: new))]))
        #expect(target.bookID == new, "シートの相手が付け替えに付いていかない")
        gate.release()
        await work.value

        #expect(library.bookmarks.bookmarks(forBookID: book.id).isEmpty, "待つ前のパスへ表紙を足した")
        let moved = library.bookmarks.bookmarks(forBookID: new).sorted { $0.pageIndex < $1.pageIndex }
        #expect(moved.map(\.name) == ["表紙", "1"])
        // 表紙のページの鍵(フォルダの本は絶対パス)も移った先のもの。
        #expect(moved.first?.pageKey == PageKeyRelocation.relocated(book.pages[0].sortKey, fromBookID: book.id, toBookID: new))
    }
}
