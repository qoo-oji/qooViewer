import Combine
import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 段 0 のレビューの直し(docs/plans/db-access-review-triage-2026-12-07.md の R0-3、2026-12-07)で、表 B のマスのうち今のテストが一部しか
/// 確かめていなかった部分を足す。マスの名前(B:E13:S3〜S7 など)は台帳 docs/plans/db-access-ledger.tsv のもの。
///
/// レビューで足りないと分かったのは、マスが言う入口(本を開く `AppState.open`・ほかのビューア・アプリの
/// ファイル操作の知らせ)を通さず部品を直に呼んでいたもの、マスの一部の種類だけを試していたもの、「起きないこと」を見ていなかったもの。
/// ここではその入口から出来事を起こし、マスの言う結果(起きないことは、起きうる経路を走らせた後で起きていないこと)を確かめる。
/// 入口の無いもの(ビューの中だけの振る舞い・テストの中では動かない起動時の仕事)は台帳に段を書いて残してある。
/// 起動時の仕事を立てた `AppStores`(`runsLaunchSweeps`)を作るテストは置かない(2026-12-07): 起動時の仕事が積む Task(本でないフォルダの掃除)を
/// 終わるまで待つ口が無く、テストの終わりより生き残って閉じた保存先を読み、テストのホストごと落ちた。そのマスは台帳で段 7 に回した。
@MainActor
struct PersistenceReviewTableBTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    /// 知らせが受け手へ届き、付け替えの仕事と判定の回が終わるまで待つ(CoverageMatrixTests.deliver と同じ)。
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

    private func makeBookFolder(at url: URL) throws {
        try FixtureFolder.make(at: url, pages: [.init("001.jpg", number: 1)])
    }

    private func mangaBook(_ path: String) -> MangaBook {
        MangaBook(id: path, title: (path as NSString).lastPathComponent, sourceURL: URL(filePath: path), pages: [])
    }

    // MARK: - 本を開く手順(AppState。B:E1b・E1c の S9・S10)

    /// 本を開く手順(`AppState.open`)を、このテストのストアで組む(PersistenceOpenPinTests の OpenEnvironment と同じ形)。
    private struct OpenEnvironment {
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

        func open(_ url: URL) async -> AppState {
            let state = makeAppState()
            state.open(request: BookOpenRequest(url))
            await state.openTask?.value
            return state
        }
    }

    @Test("コレクションにある本を開くと、識別子の補完は同定の記録へ入り、コレクションの行(パス・キャプション)は書き換えない(B:E1b の S9。補完の行き先は記録 ―― 仕様の文の食い違いとして報告)")
    func openingACollectedBookBackfillsTheRecordNotTheRow() async throws {
        let env = try OpenEnvironment("review-b-open-collected")
        defer { env.close() }
        let book = env.temporary.file("book")
        try makeBookFolder(at: book)
        // 手がかりの無い登録(以前の版・保存データの読み込みで作られた形 ―― 記録に番号もブックマークも無い)。
        let pending = CollectionStore.PendingItem(url: book, bookmarkData: Data(), title: "book", identifier: nil)
        let group = try #require(env.library.collections.libraries.first)
        let collection = try #require(env.library.collections.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending]))
        let item = try #require(env.library.collections.items(inCollectionID: collection.id).first)
        #expect(env.library.fileRecords.node(forPath: book.path) == nil)
        #expect(env.library.fileRecords.probe(forPath: book.path)?.bookmark == nil)

        let state = await env.open(book)

        #expect(state.currentBook?.id == book.path)
        #expect(env.library.fileRecords.node(forPath: book.path) != nil, "記録へ番号を補っていない")
        #expect(env.library.fileRecords.probe(forPath: book.path)?.bookmark != nil, "記録へブックマークを補っていない")
        #expect(env.library.collections.item(withID: item.id)?.bookID == book.path)
        #expect(env.library.collections.item(withID: item.id)?.title == "book")
        #expect(env.library.collections.itemCount(inCollectionID: collection.id) == 1)
        withExtendedLifetime(state) {}
    }

    @Test("中身が差し替わった本を開くと、同定の記録は同じ行のまま、開くたびの登録で書き直される(B:E1c の S10 ―― 今のコードの振る舞い。仕様の「変えない」は食い違いとして報告)")
    func openingAReplacedBookRewritesTheRecord() async throws {
        let env = try OpenEnvironment("review-b-open-replaced")
        defer { env.close() }
        let book = env.temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2), .init("p03.png", number: 3)])
        let first = await env.open(book)
        withExtendedLifetime(first) {}
        // 窓口は値の写しを返すので、同じ行か・更新日を戻すのは保存先の行で(2026-12-08、段 5f ―― 仕様 M7 の許した形)。
        let record = try env.library.context.fileRecordRowForTesting(path: book.path)
        let recordID = record.persistentModelID
        let node = env.library.fileRecords.node(forPath: book.path)
        #expect(node != nil)
        // 前に読んだときの読書位置(3 ページの本として記録した)。書き直されたかを見分けるため、記録の更新日を昔へ戻しておく。
        env.library.context.insert(BookReadingState(bookID: book.path, lastPageIndex: 2))
        let state = try #require(try env.library.context.fetch(FetchDescriptor<BookReadingState>()).first { $0.bookID == book.path })
        state.recordedPageCount = 3
        record.updatedAt = Date(timeIntervalSince1970: 0)
        try env.library.context.save()
        // 中身を差し替える(ページ数が変わる)。
        try FileManager.default.removeItem(at: book.appendingPathComponent("p03.png"))

        let reopened = await env.open(book)

        #expect(reopened.currentBook?.pages.count == 2)
        let after = try #require(env.library.fileRecords.record(forPath: book.path))
        #expect(try env.library.context.fileRecordRowIDForTesting(path: book.path) == recordID)
        #expect(after.updatedAt > Date(timeIntervalSince1970: 0), "開いたときの登録で記録を書き直していない")
        #expect(env.library.fileRecords.node(forPath: book.path) == node)
        #expect(env.library.fileRecords.probe(forPath: book.path)?.bookmark != nil)
    }

    // MARK: - E7 保持冊数の上限(S1)

    @Test("保持冊数の上限で間引くとき、ビューアで開いている本は、読書位置がいちばん古くても消さず、その次に古いものを消す(B:E7 の S1 ―― ViewerViewModel が openBookIDs を渡す配線)")
    func theRetentionLimitSkipsBooksOpenInAViewer() async throws {
        let harness = try ViewerHarness(label: "review-b-retention-open")
        defer { harness.close() }
        harness.preferences.maxTrackedBooksCount = 2
        let openBook = try await harness.makeBook(named: "open", pageCount: 3)
        let fresh = try await harness.makeBook(named: "fresh", pageCount: 3)
        harness.library.context.insert(BookReadingState(bookID: openBook.id))
        try harness.library.context.save()
        let openViewer = await harness.open(openBook)
        // 長く放っておいた窓の本と同じ形: 開いている本の行が、いちばん古い。
        let base = Date(timeIntervalSince1970: 1_000_000)
        let openRow = try #require(harness.readingState(for: openBook))
        openRow.updatedAt = base
        for index in 0..<3 {
            let old = BookReadingState(bookID: "/nonexistent/review-b-retention/old\(index)")
            old.updatedAt = base.addingTimeInterval(TimeInterval(index + 1))
            harness.library.context.insert(old)
        }
        try harness.library.context.save()
        func ids() -> Set<String> {
            Set(((try? harness.library.context.fetch(FetchDescriptor<BookReadingState>())) ?? []).map(\.bookID))
        }

        _ = await harness.open(fresh)

        #expect(await eventuallyHere { ids().count == 2 })
        #expect(ids() == [openBook.id, fresh.id])
        // 開いている本の行が残ったのは、新しくなったからではなく、開いている本として外されたから。
        #expect(harness.readingState(for: openBook)?.updatedAt == base)
        withExtendedLifetime(openViewer) {}
    }

    // MARK: - E8 保存データの JSON の読み込み(上書き)

    /// 2026-12-08(段 2)から、表示設定が変わった本だけ「最後に表示していた向き」の知らせを出す(V2 ―― 開いていたブックマーク・レイアウトの編集にすぐ出す)。
    /// 削除の知らせは出さない(消さない)。
    @Test("読書位置の上書きの読み込みは、既存の行をその場で書き換え(同じ行)、削除の知らせは出さず、表示設定が変わった本だけ向きの知らせを出し、保持冊数の上限を超えても間引かない(B:E8 上書きの S1・V2)")
    func anOverwriteImportOfReadingStatesIsSilentAndIgnoresTheLimit() async throws {
        let harness = try ViewerHarness(label: "review-b-overwrite-states")
        defer { harness.close() }
        harness.preferences.maxTrackedBooksCount = 1
        let book = try await harness.makeBook(pageCount: 6)
        let viewer = await harness.open(book)
        viewer.jump(toPageIndex: 4)
        await viewer.settle()
        // 同じ行かは行そのもので比べる(ビューアの行はまだ保存されていないことがあり、persistentModelID は保存の前後で形が変わりうる)。
        let rowBefore = try #require(harness.readingState(for: book))
        var extras: [URL] = []
        for index in 0..<3 {
            let url = harness.temporary.file("extra\(index).cbz")
            try Data("x".utf8).write(to: url)
            extras.append(url)
        }
        // 知らせはアプリで 1 つの通知センターに出る(並んで走るほかのテストの知らせも届く)ので、このテストの作業フォルダの本だけを数える。
        let root = (book.id as NSString).deletingLastPathComponent + "/"
        var notices: [String] = []
        let center = NotificationCenter.default
        let deletionObserver = center.addObserver(forName: .bookReadingStatesDidDelete, object: nil, queue: nil) { note in
            let ids = note.userInfo?[BookReadingStateDeletionNotification.bookIDsUserInfoKey] as? Set<String> ?? []
            MainActor.assumeIsolated { notices.append(contentsOf: ids.filter { $0.hasPrefix(root) }) }
        }
        let displayObserver = center.addObserver(forName: ReadingStateStore.lastShownDisplaySettingsDidChange, object: nil, queue: nil) { note in
            let id = note.userInfo?["bookID"] as? String
            MainActor.assumeIsolated { if let id, id.hasPrefix(root) { notices.append(id) } }
        }
        defer {
            center.removeObserver(deletionObserver)
            center.removeObserver(displayObserver)
        }
        func entry(_ bookID: String, page: Int, key: String?) -> ExportedBookReadingState {
            ExportedBookReadingState(
                bookID: bookID, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: page,
                lastPageKey: key, displayMode: DisplayMode.single.rawValue,
                readingDirection: ReadingDirection.leftToRight.rawValue, scalingMode: ScalingMode.fitWidth.rawValue,
                updatedAt: Date(), recordedPageCount: 6, recordedSourceModificationDate: nil, recordedSourceFileSize: nil,
                isAtLastPage: false)
        }
        let entries = [entry(book.id, page: 1, key: book.pages[1].sortKey)] + extras.map { entry($0.path, page: 0, key: nil) }

        await harness.library.apply(
            QooLibraryExportFile(readingStates: entries),
            policies: LibraryImportExportService.ImportPolicies(readingStates: .overwrite))

        let row = try #require(harness.readingState(for: book))
        #expect(row === rowBefore)
        #expect(row.lastPageKey == book.pages[1].sortKey)
        #expect(try harness.library.context.fetch(FetchDescriptor<BookReadingState>()).count == 4)
        #expect(viewer.currentIndex == 4)
        // 待ち: 起きないこと(読み込みの後に知らせ・間引きが遅れて来ないかを見る間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        // 上書きした本(表示設定を右開き・見開きから左開き・単ページへ変えた)の向きの知らせだけ。新しく作った 3 冊は上書きではないので出ない。
        #expect(notices == [book.id], "読み込みの知らせが違う: \(notices)")
        #expect(try harness.library.context.fetch(FetchDescriptor<BookReadingState>()).count == 4)
    }

    @Test("ブックマークの上書きの読み込みは、その本のブックマークをすべて消してから JSON のものを入れる(JSON に無いページのブックマークも消える ―― B:E8 上書きの S2)")
    func anOverwriteImportReplacesEveryBookmarkOfTheBook() async throws {
        let harness = try ViewerHarness(label: "review-b-overwrite-bookmarks")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[0].sortKey, name: "手で付けた 1"))
        #expect(harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 2, pageKey: book.pages[2].sortKey, name: "手で付けた 3"))

        await harness.library.apply(
            QooLibraryExportFile(bookmarks: [ExportedBookmarkEntry(
                bookID: book.id, bookmarks: [ExportedBookmark(page: book.pages[4].sortKey, name: "読み込んだ")])]),
            policies: LibraryImportExportService.ImportPolicies(bookmarks: .overwrite))

        #expect(harness.bookmarks(for: book).map(\.name) == ["読み込んだ"])
        #expect(harness.bookmarks(for: book).map(\.pageKey) == [book.pages[4].sortKey])
    }

    // MARK: - E13 起動

    @Test("起動時のコレクション表紙(F9)の孤児の掃除は、コレクション機能が ON のときだけ走る(B:E13 の S9)", arguments: [true, false])
    func launchSweepsOrphanedCollectionCoversOnlyWhileCollectionsAreOn(enabled: Bool) async throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        AppPreferences(defaults: suite.defaults).libraryFeatureEnabled = enabled
        var orphan: URL?
        let harness = try AppStoresHarness(label: "review-b-cover-sweep-\(enabled)") { dependencies in
            dependencies.defaults = suite.defaults
            // どのコレクションの本にも当たらない表紙(「<本の行の id>.jpg」の形)。
            guard let directory = dependencies.collectionCoverDirectory else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("\(UUID().uuidString).jpg")
            try? Data(repeating: 1, count: 1024).write(to: url)
            orphan = url
        }
        defer { harness.close() }
        let orphanURL = try #require(orphan)

        if enabled {
            #expect(await eventually { !FileManager.default.fileExists(atPath: orphanURL.path) })
        } else {
            // 待ち: 起きないこと(OFF では掃除を呼ばない。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
            try await Task.sleep(for: .milliseconds(300))
            #expect(FileManager.default.fileExists(atPath: orphanURL.path))
        }
    }

    @Test("起動後の最初の設定でページのサムネイルのキャッシュ(F6)が ON なら、上限まで古いものから刈り込む(B:E13 のキャッシュ)")
    func theFirstConfigurationTrimsAnEnabledPageThumbnailCache() async throws {
        let temporary = try TemporaryDirectory("review-b-thumbnail-first-on")
        let base = Date().addingTimeInterval(-3_600)
        var files: [URL] = []
        for index in 0..<16 {
            let url = temporary.url.appendingPathComponent(String(format: "%02x/leftover%02d.png", index, index))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 16 * 1024).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: base.addingTimeInterval(TimeInterval(index))], ofItemAtPath: url.path)
            files.append(url)
        }
        let limit = 64 * 1024
        let cache = ThumbnailDiskCache(directory: temporary.url)
        #expect(await cache.totalBytes() > limit)

        await cache.configure(isEnabled: true, maxTotalBytes: limit, generation: 1)

        #expect(await eventually { await cache.totalBytes() <= limit })
        #expect(!FileManager.default.fileExists(atPath: files[0].path), "古いものが残った")
        #expect(FileManager.default.fileExists(atPath: files[15].path), "新しいものを消した")
    }

    @Test("表紙の元画像の掃除は、隔離してから 30 日を過ぎたものだけを消す(29 日目は残す ―― B:E13 の表紙の元画像)")
    func quarantinedCoverSourcesArePurgedAfterThirtyDays() throws {
        let temporary = try TemporaryDirectory("review-b-cover-source-retention")
        let store = CollectionCoverSourceStore(directory: temporary.file("sources"))
        let name = try store.store(imageData: PageImageFactory.jpeg(number: 1))
        let quarantined = store.directory.appendingPathComponent(CollectionCoverSourceStore.quarantineFolderName)
            .appendingPathComponent(name)
        let day: TimeInterval = 24 * 60 * 60
        // 書いてから猶予(10 分)を過ぎた画像を、参照の無いものとして隔離する(隔離した時刻が期限の起点)。
        let quarantinedAt = Date().addingTimeInterval(2 * CollectionCoverSourceStore.recentFileGrace)
        store.sweepOrphans(keeping: [], now: quarantinedAt)
        #expect(FileManager.default.fileExists(atPath: quarantined.path))

        store.sweepOrphans(keeping: [], now: quarantinedAt.addingTimeInterval(29 * day))
        #expect(FileManager.default.fileExists(atPath: quarantined.path), "30 日より前に消した")
        store.sweepOrphans(keeping: [], now: quarantinedAt.addingTimeInterval(31 * day))
        #expect(!FileManager.default.fileExists(atPath: quarantined.path), "30 日を過ぎても残った")
        #expect(CollectionCoverSourceStore.orphanRetention == 30 * day)
    }

    // MARK: - C1 2 つの窓・C2 開いている本の行の付け替え(S3〜S7)

    @Test("同じ本を 2 つの窓で開いているとき、片方が書いた読み方向・ページ単位の指定・向きを、もう片方は知らせで読み直す(どちらの窓が書いても ―― B:C1 の S3〜S7)")
    func layoutChangesInOneWindowReachTheOther() async throws {
        let harness = try ViewerHarness(label: "review-b-two-windows-layout")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 6)
        // 読み方向の上書きを持つ本(ビューアの読み方向の切り替えが保存データへ書く)。
        harness.library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        let first = await harness.open(book)
        let second = await harness.open(book)
        #expect(first.readingDirection == .leftToRight)
        #expect(second.readingDirection == .leftToRight)

        // S3: 最初の窓が読み方向を変える → 2 つ目の窓が読み直す。
        first.toggleReadingDirection()
        #expect(await eventuallyHere { second.readingDirection == .rightToLeft })
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == .rightToLeft)
        // S6: 2 つ目の窓がページ単位の指定を書く → 最初の窓が読み直す。
        await second.setPageLayout(atIndex: 2, to: .single, scope: .thisPageOnly)
        #expect(await eventuallyHere { first.hasPageLayoutOverride(atIndex: 2) })
        // S7: 最初の窓が向きを書く → 2 つ目の窓が読み直す。
        await first.rotatePage(atIndex: 0, .rotateRight)
        #expect(await eventuallyHere { second.pageRotation(atIndex: 0) == 90 })
    }

    @Test("ビューアで開いている本を外で動かすと、レイアウト(狭義・ページ単位・向き)は閉じるまで付け替えず、閉じた後の判定で付け替える(B:C2 の S3〜S7 の付け替え)")
    func anOpenBooksLayoutRowsWaitUntilItIsClosed() async throws {
        let viewers = try ViewerHarness(label: "review-b-open-layout")
        defer { viewers.close() }
        let harness = try AppStoresHarness(label: "review-b-open-layout")
        defer { harness.close() }
        let stores = harness.stores
        let book = try await viewers.makeBook(named: "open-book", pageCount: 2)
        let bookPath = MountTable.normalized(book.id)
        // 閉包の外で取り出す(`MangaBook` はメインアクターの型。CoverageMatrixTests.openBooksAreRelocatedAfterClosing と同じ)。
        let sourceURL = book.sourceURL
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(sourceURL, makesBookmark: true) { return facts }
            return nil
        }
        stores.fileRecords.register(try #require(facts))
        let pageKey = book.pages[0].sortKey
        stores.layoutStore.setReadingDirectionOverride(for: book, .rightToLeft)
        stores.layoutStore.setPageLayoutState(for: book, pageKey: pageKey, state: .single)
        stores.layoutStore.setPageRotation(for: book, pageKey: pageKey, rotation: 90)
        let viewer = await viewers.open(book)
        #expect(ViewerViewModel.openBookIDs.contains(book.id))

        let renamed = book.sourceURL.deletingLastPathComponent().appendingPathComponent("open-book-renamed", isDirectory: true)
        try FileManager.default.moveItem(at: book.sourceURL, to: renamed)
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: bookPath)?.readingDirectionOverride == .rightToLeft,
                "開いている本のレイアウトを付け替えた")
        #expect(stores.layoutStore.pageOverrides(forBookID: bookPath).count == 1)
        #expect(stores.layoutStore.pageRotations(forBookID: bookPath).count == 1)

        viewer.releaseResources()
        #expect(!ViewerViewModel.openBookIDs.contains(book.id))
        await deliver(harness) {
            stores.fileRecords.scheduleJudgement()
        }
        let newPath = canonical(renamed)
        #expect(await eventuallyHere {
            stores.layoutStore.bookLayoutSettings(forBookID: newPath)?.readingDirectionOverride == .rightToLeft
        })
        #expect(stores.layoutStore.pageOverrides(forBookID: newPath).count == 1)
        #expect(stores.layoutStore.pageRotations(forBookID: newPath).count == 1)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: bookPath) == nil)
    }

    // MARK: - C5 消す → 取り消すの間に本が動く(S9)

    @Test("コレクションから外した本・削除したコレクションの控えは、移った先に別のコレクションの行があれば付いていかず、取り消すと元のパスで戻る(B:C5 の S9)")
    func undoSnapshotsDoNotFollowOntoAnOccupiedPath() async throws {
        let library = try InMemoryLibrary(label: "review-b-undo-occupied")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-b-undo-occupied")
        let removed = temporary.file("removed.cbz"), occupant = temporary.file("occupant.cbz"), deleted = temporary.file("deleted.cbz")
        for url in [removed, occupant, deleted] { try Data("x".utf8).write(to: url) }
        let store = library.collections
        let group = try #require(store.libraries.first)
        let removedItem = try #require(CollectionStore.makePendingItem(for: removed))
        let occupantItem = try #require(CollectionStore.makePendingItem(for: occupant))
        let deletedItem = try #require(CollectionStore.makePendingItem(for: deleted))
        let removedFrom = try #require(store.createCollection(name: "A", inLibraryID: group.id, items: [removedItem]))
        let holder = try #require(store.createCollection(name: "B", inLibraryID: group.id, items: [occupantItem]))
        let deletedCollection = try #require(store.createCollection(name: "D", inLibraryID: group.id, items: [deletedItem]))
        let deletedID = deletedCollection.id
        let removedPath = try #require(store.items(inCollectionID: removedFrom.id).first?.bookID)
        let occupantPath = try #require(store.items(inCollectionID: holder.id).first?.bookID)
        let deletedPath = try #require(store.items(inCollectionID: deletedCollection.id).first?.bookID)
        let stack = DataUndoStack()
        DataUndoStack.removeItems(store.items(inCollectionID: removedFrom.id), in: store, recordingOn: stack)
        DataUndoStack.deleteCollections(collectionIDs: [deletedCollection.id], in: store, recordingOn: stack)
        let relocator = BookRecordRelocator(bookSavedData: BookSavedData(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            collectionStore: store, readingStates: library.readingStates, pageListCache: nil))

        // 外した本・削除したコレクションの本を、コレクション B の本のパスへ付け替える(「場所を指定…」で、先が別のコレクションの本だった形)。
        await relocator.apply(.foundOutsideTheApp([.init(from: URL(filePath: removedPath), to: URL(filePath: occupantPath))])).value
        await relocator.apply(.foundOutsideTheApp([.init(from: URL(filePath: deletedPath), to: URL(filePath: occupantPath))])).value
        stack.undo()  // コレクションの削除
        stack.undo()  // コレクションから外した本

        #expect(store.items(inCollectionID: removedFrom.id).map(\.bookID) == [removedPath], "外した本の控えが、行のある先へ付いていった")
        let restored = try #require(store.collection(withID: deletedID))
        #expect(store.items(inCollectionID: restored.id).map(\.bookID) == [deletedPath], "削除したコレクションの控えが、行のある先へ付いていった")
        #expect(store.items(inCollectionID: holder.id).map(\.bookID) == [occupantPath])
    }

    // MARK: - E5 本・フォルダが動く(控え・画面の状態・写し)

    @Test("アプリの中で名前を変えても、置き換えの退避の記録(F11)のパスは付け替えない(B:E5 の控えの F11)")
    func renamesDoNotRewriteTheReplaceBackupJournal() async throws {
        let harness = try AppStoresHarness(label: "review-b-f11")
        defer { harness.close() }
        let journal = ReplaceBackupJournal(storageURL: harness.temporary.file("replace-backups.json"))
        let changeCenter = harness.changeCenter
        // アプリと同じく、ファイル操作の知らせが AppStores へ届く組で、退避の記録だけをこのテストのものにする。
        let fileOperations = FileOperationService(
            environment: .pseudoTrash(at: try harness.temporary.directory("PseudoTrash-F11"), replaceJournal: journal),
            changeObserver: { changeCenter.report($0) })
        let shelf = try harness.temporary.directory("shelf")
        let target = shelf.appendingPathComponent("volume.cbz")
        try Data("x".utf8).write(to: target)
        let backup = shelf.appendingPathComponent(".qooViewer-replace-0000/volume.cbz")
        journal.record(backup: backup, target: target)

        try await deliver(harness) { _ = try await fileOperations.rename(shelf, to: "shelf-renamed") }

        let data = try Data(contentsOf: journal.storageURL)
        let entries = try JSONDecoder().decode([ReplaceBackupJournal.Entry].self, from: data)
        #expect(entries == [ReplaceBackupJournal.Entry(backupPath: backup.path, targetPath: target.path)])
    }

    @Test("ファイルブラウザの最後のフォルダ(K17)は、そのフォルダを出している窓が無ければ、アプリの中で名前を変えても古いパスのまま残る(B:E5 の画面の状態の「だけ」の側)")
    func theLastFolderStaysWhenNoWindowShowsIt() async throws {
        let harness = try AppStoresHarness(label: "review-b-last-folder")
        defer { harness.close() }
        let key = "qooViewer.fileBrowser.lastFolderPath"
        let root = try harness.temporary.directory("root")
        let inner = try harness.temporary.directory("root/inner")
        let leaf = try harness.temporary.directory("root/inner/leaf")
        // 別のフォルダ(root)を出している窓はある。
        let window = FileBrowserState(defaults: harness.defaults, changeCenter: harness.changeCenter, cutClipboard: FileCutClipboard())
        window.preferences = harness.stores.preferences
        window.navigate(to: root)
        await window.settle()
        window.makeVisibleWithoutWatching()
        // leaf を出していた窓は閉じた(最後のフォルダの記録だけが残っている)。
        harness.defaults.set(leaf.path, forKey: key)

        try await deliver(harness) { _ = try await harness.fileOperations.rename(inner, to: "renamed") }
        await window.settle()

        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed/leaf").path))
        #expect(harness.defaults.string(forKey: key) == leaf.path)
    }

    @Test("アプリの中の名前の変更は、AppStores からスマートライブラリの一覧(F4)へ届き、集め直して新しいパスの本を出す(B:E5 の続きの写しの F4 の配線)")
    func anInAppRenameReachesTheSmartLibraryCatalog() async throws {
        let harness = try AppStoresHarness(label: "review-b-smart-wiring")
        defer { harness.close() }
        let stores = harness.stores
        let made = try harness.temporary.directory("root")
        let root = URL(filePath: canonical(made), directoryHint: .isDirectory)
        let old = root.appendingPathComponent("vol-a.zip")
        try Data().write(to: old)
        _ = stores.smartLibraryStore.addFolder(path: root.path)
        let catalog = stores.smartLibraryCatalog
        catalog.activate()
        defer { catalog.deactivate() }
        func names() -> [String] { catalog.books.map { ($0.id as NSString).lastPathComponent } }
        #expect(await eventuallyHere { catalog.hasLoaded && names() == ["vol-a.zip"] })

        try await deliver(harness) { _ = try await harness.fileOperations.rename(old, to: "vol-b.zip") }

        #expect(await eventuallyHere { names() == ["vol-b.zip"] })
    }

    // MARK: - E8 画面の状態(K25・K26)

    @Test("保存データの JSON の「環境設定」は、環境設定の前回の画面(K25)・リソースモニタの畳んだ群(K26)を書き出さず、手で足しても読み込まない(B:E8 の画面の状態)")
    func theSettingsBackupLeavesOutTheSettingsPaneAndMonitorGroups() {
        let keys = ["qooViewer.settings.selectedPane", "qooViewer.resourceMonitor.collapsedGroups"]
        let source = TestDefaultsPool.checkout()
        defer { source.release() }
        for key in keys { source.defaults.set("x", forKey: key) }
        source.defaults.set(true, forKey: "qooViewer.pref.review-b-included")

        let exported = SettingsBackup.export(from: source.defaults)
        #expect(exported.values.keys.contains("qooViewer.pref.review-b-included"))
        for key in keys {
            #expect(exported.values[key] == nil, "書き出した: \(key)")
        }

        let target = TestDefaultsPool.checkout()
        defer { target.release() }
        var handWritten = exported
        for key in keys { handWritten.values[key] = .string("x") }
        _ = SettingsBackup.apply(handWritten, to: target.defaults)
        #expect(target.defaults.bool(forKey: "qooViewer.pref.review-b-included"))
        for key in keys {
            #expect(target.defaults.object(forKey: key) == nil, "読み込んだ: \(key)")
        }
    }
}
