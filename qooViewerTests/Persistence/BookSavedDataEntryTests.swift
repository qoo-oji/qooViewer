import AppKit
import Combine
import Foundation
import SwiftData
import SwiftUI
import Testing

@testable import qooViewer

/// 本ごとの保存データの窓口 `BookSavedData`(2026-12-08、保存データの読み書きの共通化の段 4 ―― 仕様 docs/plans/db-access-spec-2026-12-07.md の
/// M2・M3・V4・V5、§10 の Q1・Q3・Q4、表 D の D-15・D-17〜D-22・D-27。作業表 docs/plans/db-access-stage4-worktable-2026-12-08.md)を、
/// **マスの言う入口から**確かめる(本を開く・掃除のウインドウ・シークレットフォルダの設定・本でないフォルダの掃除・起動時の記録の掃除・
/// コレクション表紙の zip の読み込み)。
@MainActor
struct BookSavedDataEntryTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    private func book(_ url: URL) -> MangaBook { MangaBook(id: url.path, title: "b", sourceURL: url, pages: []) }

    private func parsedOnly(_ library: InMemoryLibrary, _ bookID: String) {
        library.metadata.upsertAll([
            .init(bookID: bookID, values: BookMetadataValues(title: "読みだけ"), state: BookMetadataRowState(isLocked: false)),
        ])
    }

    // MARK: - V4: 付け替えの道は 1 本

    private func coverNumber(ofItemID itemID: UUID, in library: InMemoryLibrary) async -> Int? {
        guard let image = await library.collectionCovers.image(for: itemID) else { return nil }
        return PageColorReader.number(in: image)
    }

    @Test("V4・B:E5(続き)・C:U2:E5・D-20: 本を開いて見つかった移動は、5 つの窓口(レイアウトは狭義・表紙の指定・補正・ページ単位・向きも)と表紙の抽出の控えを付け替え、機能を ON に戻すと移った先で表紙を作り直す")
    func openingAMovedBookRelocatesEveryWindowAndTheCoverList() async throws {
        let library = try InMemoryLibrary(label: "saved-data-open-relocate")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-open-relocate")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("saved-data-open-relocate")
        let url = temporary.file("before.zip")
        var zip = ZipFixtureBuilder()
        zip.add("001.png", PageImageFactory.png(number: 1))
        zip.add("002.png", PageImageFactory.png(number: 2))
        try zip.write(to: url)
        // 5 つの窓口に行を置く(コレクションへの登録が同定の記録に識別子を残す ―― 開いたときに元のパスを引く手がかり)。
        let shelf = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(library.collections.createCollection(name: "Shelf", inLibraryID: shelf.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        #expect(library.bookmarks.addBookmark(bookID: url.path, pageIndex: 1, pageKey: "002.png", name: "p2"))
        library.layouts.setReadingDirectionOverride(for: book(url), .leftToRight)
        _ = library.metadata.upsert(bookID: url.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(url))
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: url.path, lastPageIndex: 1))
        library.readingStates.flushPendingSave()
        // ライブラリ機能が OFF の間に表紙の指定を変えた本の控え(最初の表紙は 1 ページ目で作っておく)。
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
        )
        defer { extractor.releaseResources() }
        extractor.refill()
        await extractor.waitUntilIdle()
        #expect(await coverNumber(ofItemID: item.id, in: library) == 1)
        extractor.setLibraryFeatureEnabled(false)
        library.layouts.setShelfCoverPageKey(forBookID: url.path, anchors: .probe(url), pageKey: "002.png", displayName: "002.png")
        let rememberedKey = CollectionCoverExtractor.booksChangedWhileDisabledKey
        #expect((suite.defaults.stringArray(forKey: rememberedKey) ?? []).contains(url.path))
        // S3〜S7: 書き出し用のカバーの指定・補正・ページ単位・向き(最初の表紙を作った後に置く ―― 表紙の作り直しと混ざらないように)。
        library.layouts.setCoverPageKey(for: book(url), pageKey: "002.png", displayName: "002.png")
        library.layouts.setContrastCorrectionEnabled(for: book(url), true)
        library.layouts.setPageLayoutState(for: book(url), pageKey: "001.png", state: .single)
        library.layouts.setPageRotation(for: book(url), pageKey: "001.png", rotation: 90)

        let moved = temporary.file("after.zip")
        try FileManager.default.moveItem(at: url, to: moved)
        let savedData = BookSavedData(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            collectionStore: library.collections, readingStates: library.readingStates, coverExtractor: extractor,
            pageListCache: nil)
        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        state.preferences = suite.makePreferences()
        state.bookmarkStore = library.bookmarks
        state.layoutStore = library.layouts
        state.metadataStore = library.metadata
        state.readingStates = library.readingStates
        state.collectionStore = library.collections
        state.bookSavedData = savedData
        let recentFiles = RecentFilesStore(defaults: suite.defaults)
        state.recentFiles = recentFiles
        state.open(request: BookOpenRequest(moved))
        await state.openTask?.value

        #expect(library.bookmarks.rows(forBookID: moved.path).map(\.name) == ["p2"])
        #expect(library.bookmarks.rows(forBookID: url.path).isEmpty)
        #expect(library.layouts.bookLayoutSettings(forBookID: moved.path)?.readingDirectionOverride == .leftToRight)
        #expect(library.layouts.bookLayoutSettings(forBookID: url.path) == nil)
        let movedSettings = try #require(library.layouts.bookLayoutSettings(forBookID: moved.path))
        #expect(movedSettings.coverPageKey == "002.png")
        #expect(movedSettings.shelfCoverPageKey == "002.png")
        #expect(movedSettings.contrastCorrectionEnabled == true)
        #expect(library.pageStates(forBookID: moved.path) == ["001.png": .single])
        #expect(library.layouts.pageRotations(forBookID: moved.path) == ["001.png": 90])
        #expect(library.pageStates(forBookID: url.path).isEmpty)
        #expect(library.layouts.pageRotations(forBookID: url.path).isEmpty)
        #expect(library.metadata.isRegistered(bookID: moved.path))
        #expect(!library.metadata.isRegistered(bookID: url.path))
        #expect(library.collections.item(withID: item.id)?.bookID == moved.path)
        #expect(library.readingStates.value(forBookID: moved.path)?.lastPageIndex == 1)
        #expect(library.readingStates.value(forBookID: url.path) == nil)
        #expect(library.fileRecords.record(forPath: moved.path) != nil)
        #expect(library.fileRecords.record(forPath: url.path) == nil)
        // V4: 以前はこの道だけ控えを付け替えず、古いパスが残った。
        let remembered = suite.defaults.stringArray(forKey: rememberedKey) ?? []
        #expect(remembered.contains(moved.path))
        #expect(!remembered.contains(url.path))
        // ON に戻すと、移った先の本で表紙を作り直す(古いパスの控えが残っていれば見つからない本として試すだけだった)。
        extractor.setLibraryFeatureEnabled(true)
        await library.collections.settleExistenceRefresh()
        await extractor.waitUntilIdle()
        #expect(await coverNumber(ofItemID: item.id, in: library) == 2)
        withExtendedLifetime(recentFiles) {}
    }

    @Test("B:E5(続き)・表 0: シークレットウインドウで開いた本は、見つかった移動を付け替えない")
    func aPrivateWindowDoesNotRelocateOnOpen() async throws {
        let library = try InMemoryLibrary(label: "saved-data-private-open")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-private-open")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("saved-data-private-open")
        let url = temporary.file("before.zip")
        var zip = ZipFixtureBuilder()
        zip.add("001.png", PageImageFactory.png(number: 1))
        try zip.write(to: url)
        let shelf = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(library.collections.createCollection(name: "Shelf", inLibraryID: shelf.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        #expect(library.bookmarks.addBookmark(bookID: url.path, pageIndex: 0, name: "p1"))
        let moved = temporary.file("after.zip")
        try FileManager.default.moveItem(at: url, to: moved)

        let state = AppState(isPrivateWindow: true, usesPageListCache: false)
        state.preferences = suite.makePreferences()
        state.bookmarkStore = library.bookmarks
        state.layoutStore = library.layouts
        state.metadataStore = library.metadata
        state.readingStates = library.readingStates
        state.collectionStore = library.collections
        state.bookSavedData = library.savedData
        let recentFiles = RecentFilesStore(defaults: suite.defaults)
        state.recentFiles = recentFiles
        state.open(request: BookOpenRequest(moved))
        await state.openTask?.value

        #expect(state.currentBook?.id == moved.path)
        #expect(library.bookmarks.rows(forBookID: url.path).count == 1)
        #expect(library.bookmarks.rows(forBookID: moved.path).isEmpty)
        #expect(library.collections.item(withID: item.id)?.bookID == url.path)
        withExtendedLifetime(recentFiles) {}
    }

    // MARK: - V5・Q1・Q3・Q4: 行のある本の集合

    @Test("V5・Q1・C:U10:E3: 掃除のウインドウには補正などだけを持つ本が出て消せる。読みだけのメタデータの行しか無い本は出ない")
    func theCleanupWindowListsCorrectionOnlyBooksButNotParsedOnlyBooks() throws {
        let library = try InMemoryLibrary(label: "saved-data-cleanup")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-cleanup")
        defer { withExtendedLifetime(suite) {} }
        let corrected = URL(filePath: "/架空/saved-data-cleanup/補正.cbz")
        library.layouts.setContrastCorrectionEnabled(for: book(corrected), true)
        let cropped = "/架空/saved-data-cleanup/切り出し.cbz"
        library.layouts.setCoverCropAnchor(forBookID: cropped, anchors: nil, anchor: .center)
        let parsed = "/架空/saved-data-cleanup/読みだけ.cbz"
        parsedOnly(library, parsed)
        let access = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)

        let viewModel = LibraryCleanupViewModel(savedData: library.savedData, folderAccess: access)
        let listed = Set(viewModel.rows.map(\.bookID))
        #expect(listed.contains(corrected.path))
        #expect(listed.contains(cropped))
        #expect(!listed.contains(parsed))

        viewModel.deleteAllData(forBookIDs: [corrected.path, cropped])
        #expect(library.layouts.bookLayoutSettings(forBookID: corrected.path) == nil)
        #expect(library.layouts.bookLayoutSettings(forBookID: cropped) == nil)
        #expect(!viewModel.rows.contains { [corrected.path, cropped].contains($0.bookID) })
    }

    // MARK: - C:U10:E5: 「場所を指定…」の後の読み直し

    @Test("C:U10:E5: 掃除のウインドウの「場所を指定…」は、自分の付け替えが済んだ後に一覧を読み直す(付け替えが遅れても待つ)")
    func theCleanupWindowRereadsAfterItsOwnRelocation() async throws {
        let harness = try AppStoresHarness(label: "saved-data-cleanup-locate")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let elsewhere = try harness.temporary.directory("elsewhere")
        let original = shelf.appendingPathComponent("volume.cbz")
        try Data("x".utf8).write(to: original)
        let pending = try #require(CollectionStore.makePendingItem(for: original))
        let group = try #require(stores.collectionStore.libraries.first)
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [pending]))
        let old = try #require(stores.collectionStore.items(inCollectionID: collection.id).first?.bookID)
        #expect(stores.bookmarkStore.addBookmark(bookID: old, pageIndex: 0, name: "p1"))
        // 写して消す(番号が変わるので記録のブックマークでは追えない ―― FileLocatingTests と同じ形)。
        let moved = elsewhere.appendingPathComponent("volume.cbz")
        try FileManager.default.copyItem(at: original, to: moved)
        try FileManager.default.removeItem(at: original)
        stores.collectionStore.scheduleExistenceRefresh()
        await stores.collectionStore.settleExistenceRefresh()
        // 付け替え役が計画を作り終えたところで止める(遅いボリュームで計画作りが長引いた形)。
        let planned = OneShotSignal()
        let release = OneShotSignal()
        stores.bookRecordRelocator.afterPlanningForTesting = {
            planned.fire()
            _ = await release.wait()
        }

        let viewModel = LibraryCleanupViewModel(savedData: stores.bookSavedData, folderAccess: stores.folderAccess)
        let row = try #require(viewModel.rows.first { $0.bookID == old })
        let responder = ScriptedSheetResponder(replies: [.choose([moved])])
        SheetScripting.$responder.withValue(responder) {
            viewModel.locate(row, undo: nil, locale: Locale(identifier: "en"))
        }
        #expect(await planned.wait())
        // 止めている間にほかの本の付け替えが届いても、読み直さない(以前はどの知らせでも起きた)。
        BookRelocationNotice.post(FileSystemChange(relocations: [
            .init(from: URL(filePath: "/架空/saved-data-cleanup-locate/他.cbz"), to: URL(filePath: "/架空/saved-data-cleanup-locate/他2.cbz")),
        ]))
        // 待ち: 起きないこと(ほかの本の知らせで読み直さないのを確かめる間)
        try await Task.sleep(for: .milliseconds(100))
        #expect(viewModel.rows.contains { $0.bookID == old }, "自分の付け替えの前に一覧を作り直した")

        release.fire()
        let destination = FileIdentityChecks.canonicalPath(of: moved) ?? moved.path
        #expect(await eventuallyHere { viewModel.rows.contains { $0.bookID == destination } })
        #expect(!viewModel.rows.contains { $0.bookID == old })
        await stores.lastFileSystemChangeHandling?.value
        await stores.collectionStore.settleExistenceRefresh()
    }

    @Test("C:U10:E5: 付け替えの見張りは、待ち始める前に届いた自分の知らせも拾い、ほかの本の知らせでは起きず、取り消せばすぐ戻る")
    func theRelocationWatchWaitsForItsOwnNotice() async throws {
        let from = "/架空/saved-data-watch/元.cbz"
        func post(_ path: String) {
            BookRelocationNotice.post(FileSystemChange(relocations: [
                .init(from: URL(filePath: path), to: URL(filePath: path + ".moved")),
            ]))
        }
        // 待ち始める前に届いた(`locate` が尋ねている間に届いた)知らせ。
        let early = FileLocating.RelocationWatch()
        post(from)
        await early.wait(for: [from])

        // ほかの本の知らせでは起きず、自分の知らせで起きる。
        final class Woke { var value = false }
        let woke = Woke()
        let watch = FileLocating.RelocationWatch()
        let waiting = Task { @MainActor in
            await watch.wait(for: [from])
            woke.value = true
        }
        // 待ち: 見張りが待ち始めるまで(Task が走る番を 1 回渡す)
        await Task.yield()
        post("/架空/saved-data-watch/他.cbz")
        // 待ち: 起きないこと(ほかの本の知らせで起きないのを確かめる間)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!woke.value, "ほかの本の知らせで起きた")
        post(from)
        await waiting.value
        #expect(woke.value)

        // 取り消せば戻る(画面を閉じた)。
        let cancelled = FileLocating.RelocationWatch()
        let task = Task { @MainActor in await cancelled.wait(for: ["/架空/saved-data-watch/来ない.cbz"]) }
        task.cancel()
        await task.value
    }

    @Test("V5・Q1・Q3・C:U11:E3: シークレットフォルダの設定は、補正などだけの本も読みだけの行の本も数えて消し、履歴も消す。開いている本は残す")
    func secretFolderDeletionCountsEveryRowAndSkipsOpenBooks() async throws {
        let library = try InMemoryLibrary(label: "saved-data-secret")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-secret")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("saved-data-secret")
        let folderURL = try temporary.directory("secret")
        let folder = canonical(folderURL)
        func file(_ name: String) throws -> URL {
            let url = folderURL.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return URL(filePath: canonical(url))
        }
        let corrected = try file("補正.cbz")
        library.layouts.setContrastCorrectionEnabled(for: book(corrected), true)
        let parsed = try file("読みだけ.cbz").path
        parsedOnly(library, parsed)
        let open = try file("開いている.cbz").path
        #expect(library.bookmarks.addBookmark(bookID: open, pageIndex: 0, name: "p1"))
        let outside = "/架空/saved-data-secret-outside/外.cbz"
        #expect(library.bookmarks.addBookmark(bookID: outside, pageIndex: 0, name: "p1"))
        let recentFiles = RecentFilesStore(defaults: suite.defaults)
        await recentFiles.recordInBackground(url: corrected).value
        let historyInFolder = { SecretFolderSavedData.historyEntries(in: folder, recentFiles: recentFiles) }
        #expect(historyInFolder().count == 1)

        let counted = SecretFolderSavedData.savedBookIDsByFolder([folder], savedData: library.savedData)
        #expect(counted[folder] == [corrected.path, open, parsed].sorted())

        SecretFolderSavedData.deleteData(
            in: folder, savedBookIDs: counted[folder] ?? [], openBookIDs: [open],
            savedData: library.savedData, recentFiles: recentFiles)
        #expect(library.layouts.bookLayoutSettings(forBookID: corrected.path) == nil)
        #expect(!library.metadata.isRegistered(bookID: parsed))
        #expect(historyInFolder().isEmpty, "フォルダの中の履歴を消していない")
        #expect(library.bookmarks.rows(forBookID: open).count == 1, "開いている本の保存データを消した")
        #expect(library.bookmarks.rows(forBookID: outside).count == 1, "フォルダの外の本を消した")
    }

    @Test("V5・Q1・Q3・C:U24:E3: 本でないフォルダの起動時の掃除は、補正などだけを持つフォルダの行も、読みだけのメタデータの行しか無いフォルダの行も消す")
    func theNonBookFolderSweepAlsoRemovesCorrectionOnlyRows() async throws {
        let library = try InMemoryLibrary(label: "saved-data-sweep")
        defer { library.close() }
        let temporary = try TemporaryDirectory("saved-data-sweep")
        // 本の並んだ棚(直下に書庫だけ)。
        let shelf = try temporary.directory("棚")
        try Data("x".utf8).write(to: shelf.appendingPathComponent("中の本.cbz"))
        library.layouts.setContrastCorrectionEnabled(for: book(shelf), true)
        // 読みだけのメタデータの行しか無い棚も消す相手(Q3)。
        let parsedShelf = try temporary.directory("読みだけの棚")
        try Data("x".utf8).write(to: parsedShelf.appendingPathComponent("中の本.cbz"))
        parsedOnly(library, parsedShelf.path)

        let swept = await NonBookFolderSweeper.sweep(savedData: library.savedData)
        #expect(swept == 2)
        #expect(library.layouts.bookLayoutSettings(forBookID: shelf.path) == nil)
        #expect(!library.metadata.isRegistered(bookID: parsedShelf.path))
    }

    @Test("V5・Q1・Q3・B:E13:S10: 起動時の同定の記録の掃除は、補正などだけの本と読みだけの行の本のパスも残す")
    func theRecordPruneKeepsCorrectionOnlyAndParsedOnlyBooks() async throws {
        let harness = try AppStoresHarness(label: "saved-data-prune")
        defer { harness.close() }
        let stores = harness.stores
        func file(_ name: String) throws -> URL {
            let url = harness.temporary.file(name)
            try Data("x".utf8).write(to: url)
            return URL(filePath: canonical(url))
        }
        let corrected = try file("補正.cbz")
        stores.layoutStore.setContrastCorrectionEnabled(for: book(corrected), true)
        let parsed = try file("読みだけ.cbz")
        stores.metadataStore.upsertAll([
            .init(bookID: parsed.path, values: BookMetadataValues(title: "読みだけ"), state: BookMetadataRowState(isLocked: false)),
        ])
        let keep = Set(stores.referencedFileRecordPaths().map(MountTable.normalized))
        #expect(keep.contains(MountTable.normalized(corrected.path)))
        #expect(keep.contains(MountTable.normalized(parsed.path)))
    }

    @Test("V5・Q1・Q3・C:U13:E2: コレクション表紙の zip の読み込みは、補正などだけの本と読みだけの行の本にも名前で当たる")
    func theShelfCoverImportMatchesCorrectionOnlyAndParsedOnlyBooks() async throws {
        let library = try InMemoryLibrary(label: "saved-data-cover-import")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-cover-import")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("saved-data-cover-import")
        library.layouts.setContrastCorrectionEnabled(for: book(URL(filePath: "/books/補正.cbz")), true)
        parsedOnly(library, "/books/読みだけ.cbz")
        var builder = ZipFixtureBuilder()
        builder.add("補正.jpg", PageImageFactory.jpeg(number: 1))
        builder.add("読みだけ.jpg", PageImageFactory.jpeg(number: 2))
        let zipURL = temporary.file("covers.zip")
        try builder.write(to: zipURL)

        // シークレットフォルダの一覧はこのテストのもの(アプリの一覧は共有の状態 ―― 段 4 のレビュー R4-5)。
        let viewModel = ShelfCoverImportViewModel(
            savedData: library.savedData, preferences: suite.makePreferences(), secretFolders: { SecretFolderStore.Matcher([]) })
        await viewModel.load(zipAt: zipURL)
        #expect(viewModel.rows.first { $0.entryName == "補正.jpg" }?.candidates == ["/books/補正.cbz"])
        #expect(viewModel.rows.first { $0.entryName == "読みだけ.jpg" }?.candidates == ["/books/読みだけ.cbz"])
    }

    @Test("Q4: メタデータ生成の母体と読みだけの行の掃除で残す本は今と同じ顔ぶれ(補正などだけの本・読みだけの行の本は入らない)")
    func theFeatureFreeSetKeepsTheOldMembers() throws {
        let library = try InMemoryLibrary(label: "saved-data-feature-free")
        defer { library.close() }
        let corrected = URL(filePath: "/架空/saved-data-feature-free/補正.cbz")
        library.layouts.setContrastCorrectionEnabled(for: book(corrected), true)
        let narrow = URL(filePath: "/架空/saved-data-feature-free/向き.cbz")
        library.layouts.setReadingDirectionOverride(for: book(narrow), .leftToRight)
        let parsed = "/架空/saved-data-feature-free/読みだけ.cbz"
        parsedOnly(library, parsed)

        for includingCollections in [false, true] {
            let ids = library.savedData.bookIDsWithFeatureFreeData(includingCollections: includingCollections)
            #expect(ids.contains(narrow.path))
            #expect(!ids.contains(corrected.path))
            #expect(!ids.contains(parsed))
        }
        // 付け替え・置き換えは行のある本すべて(どの行も運ぶ)。
        #expect(library.savedData.bookIDsWithRows.isSuperset(of: [corrected.path, narrow.path, parsed]))
    }

    // MARK: - 点検表 F10(B18)

    @Test("W:B18・F10: 編集ウインドウの行の「＋」(画面はボタンの値をそのまま渡す)はその場で足す。続けて「すべて削除」すれば残らない(K3)。記録に識別子を足さず、足した後に本が動けばほかの行と同じく付いていく(K4)。後の名前の変更が残る・同じページには足さない(K6)。番号の無い行では何もしない")
    func theEditorPlusAddsAtOnce() async throws {
        let library = try InMemoryLibrary(label: "saved-data-editor-plus")
        defer { library.close() }
        let temporary = try TemporaryDirectory("saved-data-editor-plus")
        let url = temporary.file("book.cbz")
        try Data("x".utf8).write(to: url)
        let english = Locale(identifier: "en")
        // 待ち: 無い(その場で行ができている)。K3: 続けて「すべて削除」すれば残らない。
        #expect(library.bookmarks.addPageBookmark(bookID: url.path, pageIndex: 2, pageKey: "003.png", locale: english))
        #expect(library.bookmarks.rows(forBookID: url.path).map(\.name) == ["Page 3"])
        library.bookmarks.deleteAllBookmarks(forBookID: url.path)
        #expect(library.bookmarks.rows(forBookID: url.path).isEmpty)
        // 番号の分からない行では何もしない(以前は画面が見ていた)。
        #expect(!library.bookmarks.addPageBookmark(bookID: url.path, pageIndex: nil, pageKey: "001.png", locale: english))
        #expect(library.bookmarks.rows(forBookID: url.path).isEmpty)

        // K4: 記録には識別子を足さない(識別子は本を開いたときに登録する)。足した後に本が動けば、ほかの行と同じく付け替わる。
        library.fileRecords.register(.init(path: url.path, isDirectory: false, bookmark: nil, node: nil))
        #expect(library.bookmarks.addPageBookmark(bookID: url.path, pageIndex: 0, pageKey: "001.png", locale: english))
        #expect(library.fileRecords.node(forPath: url.path) == nil, "「＋」が記録に識別子を足した")
        let moved = temporary.file("moved.cbz")
        try FileManager.default.moveItem(at: url, to: moved)
        await BookRecordRelocator(bookSavedData: library.savedData)
            .apply(FileSystemChange(relocations: [.init(from: url, to: moved)])).value
        #expect(library.bookmarks.rows(forBookID: url.path).isEmpty)
        #expect(library.bookmarks.rows(forBookID: moved.path).map(\.name) == ["Page 1"])

        // K6: 後の操作が勝つ ―― 足した後の名前の変更が残り(遅れて書き戻さない)、同じページへの 2 度目の「＋」は足さない。
        let added = try #require(library.bookmarks.rows(forBookID: moved.path).first)
        #expect(library.bookmarks.rename(bookmarkID: added.id, to: "改名"))
        #expect(!library.bookmarks.addPageBookmark(bookID: moved.path, pageIndex: 0, pageKey: "001.png", locale: english))
        #expect(library.bookmarks.rows(forBookID: moved.path).map(\.name) == ["改名"])
    }

    // MARK: - D-20: 本を開いたときの鍵の直しと補完

    @Test("D-20: 本を開くと、付け替え漏れのページの鍵(レイアウト・ブックマーク)を直し、同定の記録に識別子と手がかりがそろう")
    func openingRepairsStalePageKeysAndFillsTheRecord() async throws {
        let library = try InMemoryLibrary(label: "saved-data-open-repair")
        defer { library.close() }
        let suite = PreferencesSuite(label: "saved-data-open-repair")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("saved-data-open-repair")
        let folder = temporary.file("book-now")
        try FixtureFolder.make(at: folder, pages: [.init("001.png", number: 1), .init("002.png", number: 2), .init("003.png", number: 3)])
        let loaded = try await FixtureBook.load(folder)
        // 以前の版の結果を作る: bookID は今のパス、鍵は昔のパスのまま(PageKeyRelocationTests.staleKeysAreRepairedOnOpen と同じ形)。
        let oldRoot = temporary.file("book-before").path
        library.layouts.setPageLayoutState(for: loaded, pageKey: "\(oldRoot)/002.png", state: .single)
        library.layouts.setShelfCoverPageKey(forBookID: loaded.id, anchors: .probe(folder), pageKey: "\(oldRoot)/002.png", displayName: "002.png")
        #expect(library.bookmarks.addBookmark(bookID: loaded.id, pageIndex: 2, pageKey: "\(oldRoot)/003.png", name: "p3"))

        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        state.preferences = suite.makePreferences()
        state.bookmarkStore = library.bookmarks
        state.layoutStore = library.layouts
        state.metadataStore = library.metadata
        state.readingStates = library.readingStates
        state.collectionStore = library.collections
        state.bookSavedData = library.savedData
        let recentFiles = RecentFilesStore(defaults: suite.defaults)
        state.recentFiles = recentFiles
        state.open(request: BookOpenRequest(folder))
        await state.openTask?.value

        let bookID = try #require(state.currentBook?.id)
        #expect(bookID == loaded.id)
        #expect(library.layouts.shelfCoverPageKey(forBookID: bookID) == "\(bookID)/002.png")
        #expect(library.pageStates(forBookID: bookID) == ["\(bookID)/002.png": .single])
        #expect(library.bookmarks.rows(forBookID: bookID).map(\.pageKey) == ["\(bookID)/003.png"])
        // 補完と登録の結果(本を開いた入口からは両方が同じ記録を書くので、補完だけを見分けることはできない ―― 窓口ごとの条件は
        // backfillFollowsEachWindowsCondition が見る)。
        #expect(library.fileRecords.node(forPath: bookID) != nil)
        #expect(library.fileRecords.probe(forPath: bookID)?.bookmark != nil)
        withExtendedLifetime(recentFiles) {}
    }

    // MARK: - D-22: 書き出し後の片付け

    @Test("D-22: 書き出し後の片付けは、設定が「削除」ならブックマーク・狭義のレイアウト・メタデータ・読書位置を消し(書き出したビューアも以後書かない)、コレクションの所属・コレクション表紙・書き出し用のカバー・切り出し位置・補正は残し、履歴の設定が「削除」なら履歴も消す。「残す」とシークレットでは何も消さない")
    func exportCleanupFollowsThePreferences() async throws {
        let harness = try ViewerHarness(label: "saved-data-export-cleanup")
        defer { harness.close() }
        let library = harness.library
        let book = try await harness.makeBook(pageCount: 3)
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 1)
        await viewer.settle()
        #expect(library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[0].sortKey, name: "p1"))
        library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        library.layouts.setShelfCoverPageKey(forBookID: book.id, anchors: nil, pageKey: book.pages[1].sortKey, displayName: "002.png")
        _ = library.metadata.upsert(bookID: book.id, author: "A", title: "T", series: "", seriesIndex: "")
        // 残すもの(台帳 C:U8:E3 ―― 2026-12-08、段 5g で足した): コレクションの所属・書き出し用のカバー・切り出し位置・補正。
        let shelf = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book.sourceURL))
        let collection = try #require(library.collections.createCollection(name: "棚", inLibraryID: shelf.id, items: [pending]))
        let collectionBookIDs = library.collections.bookIDs(inCollectionID: collection.id)
        #expect(collectionBookIDs.count == 1)
        library.layouts.setCoverPageKey(for: book, pageKey: book.pages[2].sortKey, displayName: "003.png")
        library.layouts.setCoverCropAnchor(forBookID: book.id, anchors: .probe(book.sourceURL), anchor: .center)
        library.layouts.setContrastCorrectionEnabled(for: book, true)
        let recentFiles = RecentFilesStore(defaults: harness.preferencesSuite.defaults)
        await recentFiles.recordInBackground(url: book.sourceURL).value
        #expect(recentFiles.entries.count == 1)
        func cleanUp(skipsPersistence: Bool) {
            ExportedBookCleanup.perform(
                book: book, skipsPersistence: skipsPersistence, format: .epub, preferences: harness.preferences,
                savedData: library.savedData, recentFiles: recentFiles)
        }
        func untouched() -> Bool {
            library.bookmarks.rows(forBookID: book.id).count == 1
                && library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == .leftToRight
                && library.metadata.isRegistered(bookID: book.id)
                && library.readingStates.value(forBookID: book.id) != nil
                && recentFiles.entries.count == 1
        }

        // 既定(「残す」)では何も消さない。
        cleanUp(skipsPersistence: false)
        #expect(untouched())
        // 「削除」でも、記録を残さない本(シークレットウインドウ・その場限りの本)では何もしない。
        harness.preferences.bookExportDataCleanupBinding(for: .epub).wrappedValue = .delete
        harness.preferences.bookExportHistoryCleanupBinding(for: .epub).wrappedValue = .delete
        cleanUp(skipsPersistence: true)
        #expect(untouched())

        cleanUp(skipsPersistence: false)
        #expect(library.bookmarks.rows(forBookID: book.id).isEmpty)
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == nil)
        #expect(library.layouts.shelfCoverPageKey(forBookID: book.id) == book.pages[1].sortKey, "コレクション表紙を消した")
        #expect(library.collections.bookIDs(inCollectionID: collection.id) == collectionBookIDs, "コレクションから外した")
        let keptRow = try #require(library.layouts.bookLayoutSettings(forBookID: book.id))
        #expect(keptRow.coverPageKey == book.pages[2].sortKey, "書き出し用のカバーを消した")
        #expect(keptRow.coverCropAnchor == .center, "切り出し位置を消した")
        #expect(keptRow.contrastCorrectionEnabled, "補正を消した")
        #expect(!library.metadata.isRegistered(bookID: book.id))
        #expect(library.readingStates.value(forBookID: book.id) == nil)
        #expect(recentFiles.entries.isEmpty)
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        #expect(library.readingStates.value(forBookID: book.id) == nil, "書き出したビューアが消えた読書位置を書いた")
    }

    // MARK: - D-21: Debug の制御口からの削除

    @Test("D-21: Debug の制御口の「保存データの削除」は、本ごとの保存データの窓口で 5 つの窓口から消す")
    func theDebugPortErasesThroughTheWindow() async throws {
        let harness = try AppStoresHarness(label: "saved-data-debug-erase")
        defer { harness.close() }
        let stores = harness.stores
        let bookID = "/架空/saved-data-debug-erase/本.cbz"
        #expect(stores.bookmarkStore.addBookmark(bookID: bookID, pageIndex: 0, name: "p1"))
        stores.layoutStore.setContrastCorrectionEnabled(for: book(URL(filePath: bookID)), true)
        _ = stores.readingStateStore.create(ReadingStateStore.Value(bookID: bookID))
        let port = DebugControlPort(directory: harness.temporary.file("control"), stores: stores)
        _ = try await port.perform("eraseSavedData", arguments: ["bookIDs": [bookID]])
        #expect(stores.bookmarkStore.rows(forBookID: bookID).isEmpty)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: bookID) == nil)
        #expect(stores.readingStateStore.value(forBookID: bookID) == nil)
    }

    // MARK: - V5・D-15: 入口からの集合

    @Test("V5・Q1・Q3・D-15: 指紋だけ・取り込み済みの印だけの本も掃除のウインドウに出る。起動時の記録の掃除はそれらと読みだけの行の本の記録を残し、残った記録で Finder での移動に付いていく")
    func fingerprintAndMarkOnlyBooksAreKeptAndFollowed() async throws {
        let harness = try AppStoresHarness(label: "saved-data-v5-entry")
        defer { harness.close() }
        let stores = harness.stores
        func registeredFile(_ name: String) async throws -> URL {
            let url = harness.temporary.file(name)
            try Data("x".utf8).write(to: url)
            let facts = await FileIO.perform { () -> FileRegistration.Facts? in
                if case .accepted(let facts) = FileRegistration.inspect(url, makesBookmark: true) { return facts }
                return nil
            }
            let accepted = try #require(facts)
            stores.fileRecords.register(accepted)
            return URL(filePath: accepted.path)
        }
        // 指紋だけ: 向きを付けて外した行(行を作ると指紋が入る)。
        let fingerprintOnly = try await registeredFile("指紋.cbz")
        stores.layoutStore.setReadingDirectionOverride(for: book(fingerprintOnly), .rightToLeft)
        stores.layoutStore.setReadingDirectionOverride(for: book(fingerprintOnly), nil)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: fingerprintOnly.path) != nil)
        // 取り込み済みの印だけ: ファイルの向きを取り込んでから外した行。
        let markOnly = try await registeredFile("印.cbz")
        var marked = book(markOnly)
        marked.sourceLayoutHint = SourceLayoutHint(pageProgressionDirection: .rightToLeft, forcedDisplayMode: nil)
        stores.layoutStore.importSourceLayoutIfNeeded(for: marked)
        stores.layoutStore.setReadingDirectionOverride(for: marked, nil)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: markOnly.path)?.didImportSourceLayout == true)
        let parsed = try await registeredFile("読みだけ.cbz")
        stores.metadataStore.upsertAll([
            .init(bookID: parsed.path, values: BookMetadataValues(title: "読みだけ"), state: BookMetadataRowState(isLocked: false)),
        ])

        let viewModel = LibraryCleanupViewModel(savedData: stores.bookSavedData, folderAccess: stores.folderAccess)
        let listed = Set(viewModel.rows.map(\.bookID))
        #expect(listed.isSuperset(of: [fingerprintOnly.path, markOnly.path]))
        #expect(!listed.contains(parsed.path))

        stores.pruneUnreferencedFileRecords()
        for url in [fingerprintOnly, markOnly, parsed] {
            #expect(stores.fileRecords.record(forPath: url.path) != nil, "起動時の記録の掃除が \(url.lastPathComponent) の記録を消した")
        }

        // 残った記録で、アプリの外での名前の変更に付いていく(アプリへ切り替えたときの判定 ―― ExternalMoveTests と同じ形)。
        let appCenter = NotificationCenter(), workspaceCenter = NotificationCenter()
        stores.fileRecords.startAutomaticJudgement(appCenter: appCenter, workspaceCenter: workspaceCenter)
        await stores.fileRecords.waitForJudgement()
        let renamed = harness.temporary.file("指紋-改名.cbz")
        try FileManager.default.moveItem(at: fingerprintOnly, to: renamed)
        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        appCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(await delivered.wait())
        await stores.lastFileSystemChangeHandling?.value
        let destination = FileIdentityChecks.canonicalPath(of: renamed) ?? renamed.path
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: destination) != nil)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: fingerprintOnly.path) == nil)
    }

    @Test("Q4・D-15: メタデータ生成の母体と、起動時の読みだけの行の掃除で残す本は以前と同じ顔ぶれ(補正などだけの本は入らない。コレクションの本は掃除で残す側だけ)")
    func theGeneratorAndTheParsedOnlyPruneUseTheFeatureFreeSet() async throws {
        let harness = try AppStoresHarness(label: "saved-data-q4-entry")
        defer { harness.close() }
        let stores = harness.stores
        func file(_ name: String) throws -> URL {
            let url = harness.temporary.file(name)
            try Data("x".utf8).write(to: url)
            return URL(filePath: canonical(url))
        }
        let narrow = try file("向き.cbz")
        stores.layoutStore.setReadingDirectionOverride(for: book(narrow), .leftToRight)
        let corrected = try file("補正.cbz")
        stores.layoutStore.setContrastCorrectionEnabled(for: book(corrected), true)
        let collected = try file("コレクション.cbz")
        let pending = try #require(CollectionStore.makePendingItem(for: collected))
        let group = try #require(stores.collectionStore.libraries.first)
        #expect(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [pending]) != nil)
        let orphan = try file("どこにも無い.cbz")
        let parsedOnlyState = BookMetadataRowState(isLocked: false)
        stores.metadataStore.upsertAll([narrow, corrected, collected, orphan].map {
            .init(bookID: $0.path, values: BookMetadataValues(title: $0.lastPathComponent), state: parsedOnlyState)
        })

        // 起動時の読みだけの行の掃除(入口の関数そのもの)。
        stores.pruneParsedOnlyMetadata()
        #expect(stores.metadataStore.isRegistered(bookID: narrow.path))
        #expect(stores.metadataStore.isRegistered(bookID: collected.path), "コレクションの本の行を消した")
        #expect(!stores.metadataStore.isRegistered(bookID: corrected.path), "補正だけの本の行を残した")
        #expect(!stores.metadataStore.isRegistered(bookID: orphan.path))

        // メタデータ生成の母体(AppStores が配線した knownBooks を、生成の入口 update から)。行の無い本だけが母体で決まる。
        let narrowRowless = try file("向き-行なし.cbz")
        stores.layoutStore.setReadingDirectionOverride(for: book(narrowRowless), .leftToRight)
        let correctedRowless = try file("補正-行なし.cbz")
        stores.layoutStore.setContrastCorrectionEnabled(for: book(correctedRowless), true)
        await stores.metadataGenerator.update()
        #expect(stores.metadataGenerator.proposal(for: narrowRowless.path) != nil, "狭義のレイアウトの本が母体に入らなかった")
        #expect(stores.metadataGenerator.proposal(for: correctedRowless.path) == nil, "補正だけの本が母体に入った")
        // コレクションの本は、生成の母体へは機能が記録した一覧から入る(knownBooks では数えない)。掃除で残す側だけが数える。
        #expect(!stores.bookSavedData.bookIDsWithFeatureFreeData(includingCollections: false).contains(collected.path))
        #expect(stores.bookSavedData.bookIDsWithFeatureFreeData(includingCollections: true).contains(collected.path))
    }

    // MARK: - S2 の O8: 補完の条件

    @Test("S2:O8: 同定の記録への補完は窓口ごとの条件どおり(ブックマーク・レイアウトは識別子があるときだけ、メタデータは識別子が無くても手がかりで足し、読書位置だけの本は足さない)")
    func backfillFollowsEachWindowsCondition() throws {
        let library = try InMemoryLibrary(label: "saved-data-backfill")
        defer { library.close() }
        let temporary = try TemporaryDirectory("saved-data-backfill")
        func file(_ name: String) throws -> URL {
            let url = temporary.file(name)
            try Data("x".utf8).write(to: url)
            return url
        }
        func identifier(_ url: URL) throws -> FileNodeIdentifier { try #require(FileNodeIdentifier.current(for: url)) }
        let bookmarked = try file("bookmark.cbz")
        #expect(library.bookmarks.addBookmark(bookID: bookmarked.path, pageIndex: 0, name: "p1"))
        // テストが組んだ本(`sourceFacts` なし)で行を書くと、その場でディスクから手がかりを作って記録へ足す(BookSourceFacts.swift)ので、
        // 物が無いうちに行を置いてからファイルを作る(計画 §9.3)。
        let laidOut = temporary.file("layout.cbz")
        library.layouts.setReadingDirectionOverride(for: book(laidOut), .leftToRight)
        try Data("x".utf8).write(to: laidOut)
        let described = try file("metadata.cbz")
        _ = library.metadata.upsert(bookID: described.path, author: "A", title: "T", series: "", seriesIndex: "")
        let readingOnly = try file("reading.cbz")
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: readingOnly.path))
        let noIdentifier = try file("bookmark-no-id.cbz")
        #expect(library.bookmarks.addBookmark(bookID: noIdentifier.path, pageIndex: 0, name: "p1"))
        for url in [bookmarked, laidOut, described, readingOnly, noIdentifier] {
            #expect(library.fileRecords.record(forPath: url.path) == nil)
        }
        // 識別子だけを渡す補完に手がかり(ブックマーク)を持たせないため、識別子が無い場合の手がかりは空にする。
        let empty = BookRowAnchors(fileNodeIdentifier: nil, bookmarkData: nil)

        library.savedData.backfillIdentity(forBookID: bookmarked.path, identifier: try identifier(bookmarked), anchors: empty)
        library.savedData.backfillIdentity(forBookID: laidOut.path, identifier: try identifier(laidOut), anchors: empty)
        library.savedData.backfillIdentity(forBookID: described.path, identifier: nil, anchors: .probe(described))
        library.savedData.backfillIdentity(forBookID: readingOnly.path, identifier: try identifier(readingOnly), anchors: .probe(readingOnly))
        library.savedData.backfillIdentity(forBookID: noIdentifier.path, identifier: nil, anchors: .probe(noIdentifier))
        #expect(library.fileRecords.record(forPath: bookmarked.path) != nil)
        #expect(library.fileRecords.record(forPath: laidOut.path) != nil)
        #expect(library.fileRecords.probe(forPath: described.path)?.bookmark != nil, "メタデータの行の本に手がかりを足していない")
        #expect(library.fileRecords.record(forPath: readingOnly.path) == nil, "読書位置だけの本を補完した")
        #expect(library.fileRecords.record(forPath: noIdentifier.path) == nil, "識別子の無いブックマークの本を補完した")
    }
}
