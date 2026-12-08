import Combine
import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 段 0 のレビューの直し(docs/plans/db-access-review-triage-2026-12-07.md の R0-3、2026-12-07)。仕様 docs/plans/db-access-spec-2026-12-07.md の
/// 表 A の「追」(K6a・K6b・K8・K10・K13・K14)と表 E の受け手のマスのうち、段 0 の根拠のテストがマスの言うことを一部しか確かめていなかった
/// ところを足す:
/// - 表 A: パネルの場所(`.panelDirectory`)の付け替え、フォルダの設定を書く入口が**自分で**同定の記録へ登録すること(許可の登録と
///   見分けるため、許可は足さない)、判定で見つからない履歴の行を落とすこと。
/// - 表 E: ほかの所が書いた S3・S5・S7 が開いているビューアへ、S4・S6・S7 が編集の画面へ、S3・S7 がコレクション表紙の抽出へ、S7 が
///   ファイルブラウザのサムネイルへ届くこと(S3・S5・S6 では頼み直させないことも)。サイドパネルの木・ホームメニューの `$libraries` だけでの
///   作り直し、母体の記録の `$revision`、見つからない設定の一覧の `AutoRenameStore.$rules` を、ほかの契機と混ぜずに起こす。
@MainActor
struct PersistenceReviewTableAETests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    /// 知らせが受け手へ届き、付け替えの仕事と判定の回が終わるまで待つ(PersistenceRelocationListTests.deliver と同じ)。
    private func deliver(_ harness: AppStoresHarness, _ operation: () async throws -> Void) async rethrows {
        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        try await operation()
        _ = await delivered.wait()
        await harness.stores.lastFileSystemChangeHandling?.value
        await harness.stores.fileRecords.waitForJudgement()
        await harness.stores.collectionStore.settleExistenceRefresh()
    }

    /// アプリの中で `shelf` の名前を変え、付け替えが済むまで待つ。
    private func renameShelf(_ harness: AppStoresHarness, _ shelf: URL) async throws -> URL {
        var renamed = shelf
        try await deliver(harness) { renamed = try await harness.fileOperations.rename(shelf, to: "shelf-renamed").renamed }
        return renamed
    }

    // MARK: - 表 A の「追」

    @Test("フォルダ選択の前回位置は、パネルを閉じた時点の場所(.panelDirectory)もアプリの中の名前の変更に付いていき、didRelocate を出す(A:K6a:追)")
    func thePanelDirectoryFollowsAnInAppRename() async throws {
        let harness = try AppStoresHarness(label: "review-ae-panel-directory")
        defer { harness.close() }
        let shelf = try harness.temporary.directory("shelf")
        let chosen = try harness.temporary.directory("shelf/chosen")
        let looking = try harness.temporary.directory("shelf/looking")
        let memory = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastCbzExportFolderBookmark", defaults: harness.defaults)
        await memory.remember(chosen, panelDirectory: looking)
        #expect(memory.folderPanelStartDirectory().map { MountTable.normalized($0.path) } == canonical(looking))

        var relocatedNotices = 0
        let observer = NotificationCenter.default.addObserver(
            forName: LastUsedFolderMemory.didRelocate, object: harness.defaults, queue: nil
        ) { _ in MainActor.assumeIsolated { relocatedNotices += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        let renamed = try await renameShelf(harness, shelf)

        #expect(memory.lastFolderPath().map(MountTable.normalized) == canonical(renamed.appendingPathComponent("chosen")))
        #expect(memory.folderPanelStartDirectory().map { MountTable.normalized($0.path) }
            == canonical(renamed.appendingPathComponent("looking")))
        #expect(relocatedNotices >= 1)
    }

    @Test("書き出しの固定の保存先は、覚えるときに自分で同定の記録へ登録し(許可は作らない)、名前の変更で記録・パスとも付いていく(A:K6b:追)")
    func theFixedExportFolderRegistersItsOwnRecordAndFollows() async throws {
        let harness = try AppStoresHarness(label: "review-ae-fixed-export")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let exports = try harness.temporary.directory("shelf/exports")
        let path = canonical(exports)
        #expect(stores.fileRecords.record(forPath: path) == nil)

        let fixed = LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
        #expect(await fixed.rememberFolder(exports, records: stores.fileRecords))
        // 記録はこの設定が作ったもの(ほかの種類・許可は同じフォルダを足していない)。
        #expect(stores.fileRecords.record(forPath: path) != nil)
        #expect(stores.fileRecords.accessGrants.isEmpty)

        let renamed = try await renameShelf(harness, shelf)
        let moved = canonical(renamed.appendingPathComponent("exports"))
        #expect(stores.fileRecords.record(forPath: moved) != nil)
        #expect(stores.fileRecords.record(forPath: path) == nil)
        #expect(fixed.lastFolderPath() == moved)
        let located = await fixed.lastFolder(records: stores.fileRecords)
        #expect(located.map(canonical) == moved)
    }

    @Test("履歴は、判定で見つからない(アプリの外で消えた)本の行を落とし、在る本の行は残す(A:K8:追)")
    func historyDropsRowsTheJudgementFindsMissing() async throws {
        let harness = try AppStoresHarness(label: "review-ae-history-missing")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let kept = shelf.appendingPathComponent("kept.cbz")
        let gone = shelf.appendingPathComponent("gone.cbz")
        // 本を開いたときと同じく、同定の記録へ登録してから履歴へ書く(履歴の在る・無いは記録の判定から ―― RecentFilesStore の型コメント)。
        for url in [kept, gone] {
            try Data("x".utf8).write(to: url)
            let facts = await FileIO.perform { () -> FileRegistration.Facts? in
                if case .accepted(let facts) = FileRegistration.inspect(url, makesBookmark: true) { return facts }
                return nil
            }
            stores.fileRecords.register(try #require(facts))
            await stores.recentFiles.recordInBackground(url: url).value
        }
        let keptPath = canonical(kept)
        let gonePath = canonical(gone)
        #expect(Set(stores.recentFiles.entries.map { MountTable.normalized($0.path) }) == [keptPath, gonePath])

        // アプリの外で消す(ファイル操作の知らせは出ない)。判定は記録の側が頼む(起動・アプリへの切り替え・着脱と同じ口)。
        try FileManager.default.removeItem(at: gone)
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()

        #expect(stores.fileRecords.statusByPath[gonePath]?.isNotFoundForSavedData == true)
        #expect(await eventuallyHere { stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [keptPath] })
    }

    @Test("よく使う項目は、画面の入口(addFolders)で自分で同定の記録へ登録し(許可は作らない)、名前の変更で項目・記録とも付いていく(A:K10:追)")
    func favoriteLocationsRegisterTheirOwnRecordAndFollow() async throws {
        let harness = try AppStoresHarness(label: "review-ae-favorites")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let folder = try harness.temporary.directory("shelf/favorite")
        let path = canonical(folder)
        #expect(stores.fileRecords.record(forPath: path) == nil)

        let result = await stores.favoriteLocations.addFolders([folder])
        #expect(result.refused.isEmpty)
        #expect(stores.favoriteLocations.items.map(\.path) == [path])
        #expect(stores.fileRecords.record(forPath: path) != nil)
        #expect(stores.fileRecords.accessGrants.isEmpty)

        let renamed = try await renameShelf(harness, shelf)
        let moved = canonical(renamed.appendingPathComponent("favorite"))
        #expect(stores.favoriteLocations.items.map(\.path) == [moved])
        #expect(stores.fileRecords.record(forPath: moved) != nil)
        #expect(stores.fileRecords.record(forPath: path) == nil)
    }

    @Test("スマートライブラリの対象は、画面の入口(SmartLibraryTargetAdding.add)で自分で同定の記録へ登録し(許可は渡さない)、名前の変更で対象・記録とも付いていく(A:K13:追)")
    func smartLibraryTargetsRegisterTheirOwnRecordAndFollow() async throws {
        let harness = try AppStoresHarness(label: "review-ae-smart-targets")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let folder = try harness.temporary.directory("shelf/targets")
        let path = canonical(folder)
        #expect(stores.fileRecords.record(forPath: path) == nil)

        // 許可の登録(folderAccess)は渡さない ―― 記録が対象の登録だけで作られることを見分ける。
        let result = await SmartLibraryTargetAdding.add(
            [folder], store: stores.smartLibraryStore, folderAccess: nil, isFeatureEnabled: { true })
        #expect(result?.added.count == 1)
        #expect(stores.smartLibraryStore.folders.map(\.path) == [path])
        #expect(stores.fileRecords.record(forPath: path) != nil)
        #expect(stores.fileRecords.accessGrants.isEmpty)

        let renamed = try await renameShelf(harness, shelf)
        let moved = canonical(renamed.appendingPathComponent("targets"))
        #expect(stores.smartLibraryStore.folders.map(\.path) == [moved])
        #expect(stores.fileRecords.record(forPath: moved) != nil)
        #expect(stores.fileRecords.record(forPath: path) == nil)
    }

    @Test("シークレットフォルダは、画面の入口(addFolders)で自分で同定の記録へ登録し(許可は作らない)、名前の変更で一覧・記録とも付いていく(A:K14:追)")
    func secretFoldersRegisterTheirOwnRecordAndFollow() async throws {
        let harness = try AppStoresHarness(label: "review-ae-secret")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let folder = try harness.temporary.directory("shelf/secret")
        let path = canonical(folder)
        #expect(stores.fileRecords.record(forPath: path) == nil)

        let refused = await stores.secretFolderStore.addFolders([folder])
        #expect(refused.isEmpty)
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [path])
        #expect(stores.fileRecords.record(forPath: path) != nil)
        #expect(stores.fileRecords.accessGrants.isEmpty)

        let renamed = try await renameShelf(harness, shelf)
        let moved = canonical(renamed.appendingPathComponent("secret"))
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [moved])
        #expect(stores.fileRecords.record(forPath: moved) != nil)
        #expect(stores.fileRecords.record(forPath: path) == nil)
    }

    // MARK: - 表 E の受け手(S3〜S7)

    @Test("開いているビューアは、ほかの所が書いた読み方向・見開き・ページ順(S3)、補正(S5)、向き(S7)を .layoutDataDidChange で読み直す(E:ViewerViewModel:S3〜S7)")
    func theOpenViewerRereadsS3S5AndS7WrittenElsewhere() async throws {
        let harness = try ViewerHarness(label: "review-ae-viewer-layout")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        let keys = book.pages.map(\.sortKey)
        let layouts = harness.library.layouts
        let viewer = await harness.open(book)
        #expect(viewer.displayMode == .spread)
        #expect(!viewer.isContrastCorrectionEnabled)
        #expect(viewer.pageRotations.isEmpty)

        // S3: 読み方向。
        let direction: ReadingDirection = viewer.readingDirection == .rightToLeft ? .leftToRight : .rightToLeft
        layouts.setReadingDirectionOverride(for: book, direction)
        #expect(await eventuallyHere { viewer.readingDirection == direction })
        await viewer.settle()
        // S3: 見開きの強制。
        layouts.setForcedDisplayMode(for: book, .single)
        #expect(await eventuallyHere { viewer.displayMode == .single })
        await viewer.settle()
        // S3: ページ順。
        let reversed = Array(keys.reversed())
        layouts.setPageOrderOverride(for: book, reversed)
        #expect(await eventuallyHere { viewer.book.pages.map(\.sortKey) == reversed })
        await viewer.settle()
        // S5: 補正。
        layouts.setContrastCorrectionEnabled(for: book, true)
        #expect(await eventuallyHere { viewer.isContrastCorrectionEnabled })
        await viewer.settle()
        // S7: 向き。
        let rotationBefore = viewer.pageRotationRevision
        layouts.setPageRotation(for: book, pageKey: keys[0], rotation: 90)
        #expect(await eventuallyHere { viewer.pageRotations == [keys[0]: 90] })
        #expect(viewer.pageRotationRevision != rotationBefore)
    }

    @Test("ブックマーク・レイアウトの編集は、ほかの所が書いたページ単位の指定(S6 単独)・向き(S7)・カバーの指定(S4)の .layoutDataDidChange を受けて読み直す(E:ブックマーク・レイアウトの編集:S3〜S7)")
    func theLayoutEditorRereadsS4S6AndS7WrittenElsewhere() async throws {
        let harness = try ViewerHarness(label: "review-ae-editor-layout")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let keys = book.pages.map(\.sortKey)
        let layouts = harness.library.layouts
        let editor = BookLayoutEditorViewModel(
            bookID: book.id, layoutStore: layouts, readingStates: harness.library.readingStates, preferences: harness.preferences, bookmarkStore: harness.library.bookmarks)
        editor.load(book: book, usesDiskCaches: false)
        #expect(editor.pageLayoutStates.isEmpty)

        // S6 単独(並び・ほかの列は変えない)。
        layouts.setPageLayoutState(for: book, pageKey: keys[1], state: .single)
        #expect(await eventuallyHere { editor.pageLayoutStates == [keys[1]: .single] })
        #expect(editor.rows.map(\.pageKey) == keys)

        // S7: 向きが変わると PageLoader へ渡してサムネイルを読み直させる(pageLoaderGeneration が進む)。
        let generationBefore = editor.pageLoaderGeneration
        layouts.setPageRotation(for: book, pageKey: keys[0], rotation: 90)
        #expect(await eventuallyHere { editor.pageLoaderGeneration != generationBefore })

        // S4: カバーの指定でも知らせを受けて読み直す(行・指定はそのまま)。
        var rereads = 0
        let subscription = editor.$pageLayoutStates.dropFirst().sink { _ in rereads += 1 }
        defer { subscription.cancel() }
        layouts.setCoverPageKey(for: book, pageKey: keys[2], displayName: "p03.png")
        #expect(await eventuallyHere { rereads >= 1 })
        #expect(editor.pageLayoutStates == [keys[1]: .single])
        #expect(editor.rows.map(\.pageKey) == keys)
    }

    /// 001・002 の 2 ページが並んだフォルダの本(CollectionCoverExtractorTests.makeFolderBook と同じ形)。
    private func makeTwoPageFolderBook(_ temporary: TemporaryDirectory, named name: String = "book") throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1), .init("002.png", number: 2)])
        return directory
    }

    private func coverNumber(of item: CollectionItemValue, in library: InMemoryLibrary) async -> Int? {
        guard let image = await library.collectionCovers.image(for: item.id) else { return nil }
        return PageColorReader.number(in: image)
    }

    @Test("コレクション表紙の抽出は、表紙の指定の無い本のページ順(S3)と向き(S7)の変化で作り直す(E:コレクション表紙の抽出:S3〜S7)")
    func theCoverExtractorRedoesOnPageOrderAndRotation() async throws {
        let library = try InMemoryLibrary(label: "review-ae-extractor")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-ae-extractor")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("review-ae-extractor")
        let url = try makeTwoPageFolderBook(temporary)
        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(library.collections.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults)
        defer { extractor.releaseResources() }
        extractor.enqueue([item])
        await extractor.waitUntilIdle()
        #expect(await coverNumber(of: item, in: library) == 1)
        #expect((library.collections.item(withID: item.id)?.coverAspect ?? .infinity) < 1)
        let book = MangaBook(id: url.path, title: "book", sourceURL: url, pages: [])
        let first = url.appendingPathComponent("001.png").path
        let second = url.appendingPathComponent("002.png").path

        // S3: ページ順を入れ替えると、1 ページ目(表紙)が 002 になる。
        let attemptsBeforeOrder = extractor.extractionAttemptCount
        library.layouts.setPageOrderOverride(for: book, [second, first])
        #expect(await eventuallyHere { extractor.extractionAttemptCount == attemptsBeforeOrder + 1 })
        await extractor.waitUntilIdle()
        #expect(library.collections.item(withID: item.id)?.coverState == .ready)
        #expect(await coverNumber(of: item, in: library) == 2)

        // S7: 表紙のページを回すと作り直し、横長の表紙になる。
        let attemptsBeforeRotation = extractor.extractionAttemptCount
        library.layouts.setPageRotation(for: book, pageKey: second, rotation: 90)
        #expect(await eventuallyHere { extractor.extractionAttemptCount == attemptsBeforeRotation + 1 })
        await extractor.waitUntilIdle()
        #expect(library.collections.item(withID: item.id)?.coverState == .ready)
        #expect((library.collections.item(withID: item.id)?.coverAspect ?? 0) > 1)
        #expect(await coverNumber(of: item, in: library) == 2)
    }

    @Test("ファイルブラウザのサムネイルは、表紙のページの向き(S7)が変わると revision を進め、S3・S5・S6 と表紙でないページの向きでは進めない(E:ファイルブラウザのサムネイル:S3〜S7)")
    func theThumbnailProviderFollowsOnlyTheCoverPageRotation() async throws {
        let library = try InMemoryLibrary(label: "review-ae-provider")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-ae-provider")
        let shelf = try temporary.directory("shelf")
        let bookURL = try temporary.directory("shelf/book")
        for (index, number) in [UInt8(10), 40, 80].enumerated() {
            try PageImageFactory.png(number: number).write(to: bookURL.appendingPathComponent(String(format: "%03d.png", index + 1)))
        }
        let bookEntry = try #require(FileBrowserListing.entries(in: shelf).first { $0.url.lastPathComponent == "book" })
        let provider = FileBrowserThumbnailProvider(
            diskCache: FileBrowserThumbnailDiskCache(directory: temporary.file("cache")), layoutStore: library.layouts)
        let loaded = try await FixtureBook.load(bookEntry.url)
        let keys = loaded.pages.map(\.sortKey)
        #expect(keys.count == 3)
        let book = MangaBook(id: bookEntry.id, title: "book", sourceURL: bookEntry.url, pages: [])
        // 表紙のページ(3 ページ目)を指定し、一度絵にする(提供役が比べる控えを持つ)。共有のページ一覧キャッシュへ書かないよう
        // シークレットウインドウの頼みで取る。
        library.layouts.setShelfCoverPageKey(
            forBookID: bookEntry.id, anchors: .probe(bookEntry.url), pageKey: keys[2], displayName: "003.png")
        #expect(await provider.thumbnail(for: bookEntry, kind: .folder, pixelSize: 128, savesToDisk: false) != nil)
        let revision = provider.revision
        let keyBefore = provider.sourceKey(for: bookEntry, kind: .folder)

        // S3・S5・S6・表紙でないページの向き: 提供役が比べて捨てる。
        library.layouts.setPageOrderOverride(for: book, [keys[2], keys[1], keys[0]])
        library.layouts.setContrastCorrectionEnabled(for: book, true)
        library.layouts.setPageLayoutState(for: book, pageKey: keys[0], state: .single)
        library.layouts.setPageRotation(for: book, pageKey: keys[0], rotation: 90)
        // 待ち: 起きないこと(知らせは .main の上で届く。周回を 1 つ送ってから revision が進んでいないことを見る)
        await Task.yield()
        #expect(provider.revision == revision)

        // S7: 表紙のページを回すと頼み直させ、絵の出どころの鍵も変わる。
        library.layouts.setPageRotation(for: book, pageKey: keys[2], rotation: 90)
        #expect(await eventuallyHere { provider.revision != revision })
        let keyAfter = provider.sourceKey(for: bookEntry, kind: .folder)
        #expect(keyAfter != keyBefore)
        #expect(keyAfter.contains("rot90"))
    }

    // MARK: - 表 E の受け手(S9)

    @Test("サイドパネルの木は、CollectionStore.$libraries だけが出たとき(revision は進まない)にも作り直す(E:サイドパネルの木:S9)")
    func theSidePanelTreeRebuildsOnLibrariesAlone() async throws {
        let library = try InMemoryLibrary(label: "review-ae-tree-libraries")
        defer { library.close() }
        let model = SidePanelLibraryTreeModel()
        let inputs = SidePanelLibraryTreeModel.Inputs(
            expandedLibraryIDs: [], expandedCollectionIDs: [], collectionSort: .nameAscending, itemSort: .nameAscending,
            captionStyle: .none, language: Locale(identifier: "en"), rulesHash: "")
        model.attach(to: library.collections, inputs: inputs)
        let created = try #require(library.collections.createLibrary(name: "架空のグループ"))
        #expect(await eventuallyHere { model.rows.contains { $0.title == "架空のグループ" } })

        // 書く関数はすべて saveAndNotify(revision)と reload($libraries)を組で呼ぶ(CollectionStore.createLibrary ほか)ので、
        // $libraries だけを出せるのは reload() を直に呼ぶときだけ。行の名前を保存も知らせもせずに変え、reload() で $libraries だけを出す。
        let revisionBefore = library.collections.revision
        // 窓口が返すのは値の写しなので、テストが自分の DB から行を引いて書く(2026-12-08、段 5e の決定 4 ―― 仕様 M7 の許した形)。
        try library.context.libraryRowForTesting(created.id).name = "架空のグループ 改"
        library.collections.reload()
        #expect(library.collections.revision == revisionBefore)
        #expect(await eventuallyHere { model.rows.contains { $0.title == "架空のグループ 改" } })
    }

    @Test("ホームメニューの写しは CollectionStore.$libraries だけでも作り直し、母体の記録はコレクションの revision だけで(シークレットフォルダを触らずに)本を記録し直す(E:ホームメニュー・母体の記録:S9)")
    func theHomeMenuFollowsLibrariesAloneAndTheCorpusFollowsRevision() async throws {
        let harness = try AppStoresHarness(label: "review-ae-home-corpus") { $0.startsMetadataGeneration = true }
        defer { harness.close() }
        let stores = harness.stores
        let homeMenu = stores.homeMenuDirectory

        // ホームメニュー: $libraries だけ(上のサイドパネルの木のテストと同じ起こし方)。
        let created = try #require(stores.collectionStore.createLibrary(name: "架空のグループ"))
        #expect(await eventuallyHere { homeMenu.directory.libraries.contains { $0.name == "架空のグループ" } })
        let revisionBefore = stores.collectionStore.revision
        // 上のテストと同じ(段 5e の決定 4)。
        try harness.context.libraryRowForTesting(created.id).name = "架空のグループ 改"
        stores.collectionStore.reload()
        #expect(stores.collectionStore.revision == revisionBefore)
        #expect(await eventuallyHere { homeMenu.directory.libraries.contains { $0.name == "架空のグループ 改" } })

        // 母体の記録: コレクションに本を入れる・消す($revision)だけ。シークレットフォルダの一覧($folders の受け口も記録し直す)は触らない。
        #expect(stores.metadataCorpusStore.collectionBookIDs.isEmpty)
        let bookURL = harness.temporary.file("book")
        try FixtureFolder.make(at: bookURL, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: bookURL))
        let collection = try #require(stores.collectionStore.createCollection(name: "Shelf", inLibraryID: created.id, items: [pending]))
        let bookID = try #require(stores.collectionStore.items(inCollectionID: collection.id).first?.bookID)
        #expect(await eventuallyHere { stores.metadataCorpusStore.collectionBookIDs == [bookID] })
        stores.collectionStore.delete(collectionID: collection.id)
        #expect(await eventuallyHere { stores.metadataCorpusStore.collectionBookIDs.isEmpty })
    }

    // MARK: - 表 E の受け手(K11)

    @Test("見つからない設定の一覧は、自動リネームの規則だけが変わったとき(AutoRenameStore.$rules。ほかの設定は触らない)に作り直す(E:K11 の AppStores)")
    func missingFolderSettingsFollowRuleChangesAlone() async throws {
        let harness = try AppStoresHarness(label: "review-ae-missing-rules")
        defer { harness.close() }
        let stores = harness.stores
        let renameTarget = try harness.temporary.directory("rename-target")
        var rule = try #require(stores.autoRenameStore.addRule())
        rule.find = "x"
        stores.autoRenameStore.update(rule: rule)
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: renameTarget.path), toRule: rule.id))
        await stores.registerFolderSettingsIfNeeded()
        try FileManager.default.removeItem(at: renameTarget)
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.isMissing(renameTarget.path))
        #expect(stores.missingFolderSettings.entries.count == 1)

        // 規則だけを書き換える(refresh は呼ばない。よく使う項目・スマートライブラリ・シークレットフォルダ・許可は触らない)。
        stores.autoRenameStore.removeTarget(path: renameTarget.path, fromRule: rule.id)
        #expect(await eventuallyHere { stores.missingFolderSettings.entries.isEmpty })
    }
}
