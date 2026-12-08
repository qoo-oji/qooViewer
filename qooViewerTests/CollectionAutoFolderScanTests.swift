import Foundation
import Testing

@testable import qooViewer

/// 自動登録フォルダから拾う本を決めるところ(Services/CollectionAutoFolderScanner.swift の
/// `CollectionAutoFolderScan`)。
///
/// ここで押さえるのは2つ:
/// - **拾う範囲がドロップと一致すること。** 判定はShelfFolderResolver.role の `.shelf(books:)`
///   そのもの ―― 直下だけで、ファイルの本と画像を直接持つフォルダが並び順どおりに入る。
///   ここがずれると「フォルダを落としたときに入る本」と「自動で入る本」が食い違う。
/// - **書き終わっていないファイルを登録しないこと。** コピー中のファイルを本として登録すると、
///   カバーの抽出が`.failed`のまま固定される(`isSettled`のコメント参照)。一律の待ち時間では
///   なく「書き込みが止まったか」で判定するので、その境界を全部通しておく。
struct CollectionAutoFolderScanTests {
    /// 書庫・PDF が名前順に並び、画像フォルダの本と、本を持たない中間フォルダが混ざった棚。
    private func makeShelf(_ label: String) throws -> (TemporaryDirectory, URL) {
        let temporary = try TemporaryDirectory(label)
        let shelf = try temporary.directory("shelf")
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: 1))
        try builder.write(to: shelf.appendingPathComponent("01.cbz"))
        try PDFFixtureBuilder.write(to: shelf.appendingPathComponent("02.pdf"), pageNumbers: [2])
        // 画像を直接持つフォルダは、ファイルの本と同列に並ぶ1冊。
        try FixtureFolder.make(
            at: shelf.appendingPathComponent("03-folder"), pages: [.init("001.png", number: 3)]
        )
        // その中に本を持たないフォルダは、棚の中身にならない(奥まで降りない)。
        try FileManager.default.createDirectory(
            at: shelf.appendingPathComponent("zz-empty"), withIntermediateDirectories: true
        )
        return (temporary, shelf)
    }

    // MARK: - 拾う範囲

    @Test("拾うのは棚の直下だけで、並び順はフォルダブラウザと同じ")
    func picksUpOnlyTheBooksDirectlyInTheShelf() throws {
        let (temporary, shelf) = try makeShelf("auto-folder-shelf")
        defer { _ = temporary }

        let books = CollectionAutoFolderScan.books(in: shelf, order: .byName)

        #expect(books == [
            shelf.appendingPathComponent("01.cbz"),
            shelf.appendingPathComponent("02.pdf"),
            shelf.appendingPathComponent("03-folder"),
        ])
        // ドロップで同じフォルダを落としたときに入る本と、1冊のずれもなく一致する。
        #expect(CollectionDropClassifier.classify([shelf], order: .byName) == [
            .shelf(folder: shelf, books: books)
        ])
    }

    @Test("棚でないフォルダからは何も拾わない(指定そのものは弾かない)")
    func foldersThatAreNotShelvesYieldNothing() throws {
        let temporary = try TemporaryDirectory("auto-folder-not-a-shelf")
        // それ自体が1冊(直下に画像がある)。
        let singleBook = temporary.file("book")
        try FixtureFolder.make(at: singleBook, pages: [.init("001.jpg", number: 1)])
        // 空のフォルダ。
        let empty = try temporary.directory("empty")

        #expect(CollectionAutoFolderScan.books(in: singleBook, order: .byName).isEmpty)
        #expect(CollectionAutoFolderScan.books(in: empty, order: .byName).isEmpty)
        #expect(
            CollectionAutoFolderScan.books(in: temporary.file("does-not-exist"), order: .byName)
                .isEmpty
        )
    }

    // MARK: - 書き込みが止まったかどうか

    private func observation(
        size: Int64, modifiedAgo: TimeInterval, atAgo: TimeInterval = 0, now: Date
    ) -> CollectionAutoFolderScan.Observation {
        CollectionAutoFolderScan.Observation(
            snapshot: .init(size: size, modified: now.addingTimeInterval(-modifiedAgo)),
            at: now.addingTimeInterval(-atAgo)
        )
    }

    @Test("更新が止まってしばらく経っていれば、その場で通す")
    func afileThatStoppedChangingLongAgoIsSettledImmediately() {
        let now = Date()
        // 同じボリューム内の移動・リネームは元の更新時刻を引き継ぐので、ここで即座に通る。
        let old = observation(size: 100, modifiedAgo: 60, now: now)
        #expect(CollectionAutoFolderScan.isSettled(old, previous: nil))
    }

    @Test("書かれたばかりのファイルは、1回目の観測では通さない")
    func afreshlyWrittenFileIsNotSettledOnTheFirstLook() {
        let now = Date()
        let fresh = observation(size: 100, modifiedAgo: 0.1, now: now)
        #expect(CollectionAutoFolderScan.isSettled(fresh, previous: nil) == false)
    }

    @Test("間隔を空けた2回の観測で変わっていなければ通す")
    func twoIdenticalLooksFarEnoughApartCountAsSettled() {
        let now = Date()
        let previous = observation(
            size: 100, modifiedAgo: 0.6,
            atAgo: CollectionAutoFolderScan.recheckDelay, now: now
        )
        let current = observation(size: 100, modifiedAgo: 0.6, now: now)
        #expect(CollectionAutoFolderScan.isSettled(current, previous: previous))
    }

    @Test("まだ大きさが増えている間は通さない")
    func agrowingFileIsNotSettled() {
        let now = Date()
        let previous = observation(
            size: 100, modifiedAgo: 0.6,
            atAgo: CollectionAutoFolderScan.recheckDelay, now: now
        )
        let current = observation(size: 200, modifiedAgo: 0.1, now: now)
        #expect(CollectionAutoFolderScan.isSettled(current, previous: previous) == false)
    }

    @Test("2回の観測が近すぎるときは通さない(一瞬止まっただけを拾わない)")
    func twoLooksTooCloseTogetherDoNotCount() {
        let now = Date()
        let previous = observation(size: 100, modifiedAgo: 0.2, atAgo: 0.01, now: now)
        let current = observation(size: 100, modifiedAgo: 0.2, now: now)
        #expect(CollectionAutoFolderScan.isSettled(current, previous: previous) == false)
    }

    @Test("更新時刻が未来のファイルも通す(通さないと永久に登録されない)")
    func afileDatedInTheFutureIsSettled() {
        let now = Date()
        let future = CollectionAutoFolderScan.Observation(
            snapshot: .init(size: 100, modified: now.addingTimeInterval(3600)), at: now
        )
        #expect(CollectionAutoFolderScan.isSettled(future, previous: nil))
    }

    // MARK: - 走査役(端から端まで)

    /// 走査役 1 つぶんの支度。フォルダのアクセス権と環境設定は、その場限りの suite に載せる。
    @MainActor
    private struct ScannerHarness {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let folderAccess: FolderAccessStore
        let extractor: CollectionCoverExtractor
        let scanner: CollectionAutoFolderScanner

        init(_ label: String) throws {
            library = try InMemoryLibrary(label: label)
            suite = PreferencesSuite(label: label)
            folderAccess = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
            extractor = CollectionCoverExtractor(
                collectionStore: library.collections, coverStore: library.collectionCovers,
                layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
            )
            scanner = CollectionAutoFolderScanner(
                collectionStore: library.collections, coverExtractor: extractor,
                folderAccess: folderAccess, preferences: suite.makePreferences()
            )
        }

        /// 走査と、それが頼んだ実体の確認(同期で本を外すのはその後ろ)、積んだ抽出が終わるまで待つ。
        func settle() async {
            await scanner.settle()
            await library.collections.settleExistenceRefresh()
            await extractor.waitUntilIdle()
        }

        func close() {
            scanner.releaseResources()
            extractor.releaseResources()
            library.close()
        }
    }

    private func writeArchive(_ url: URL, number: UInt8, modifiedAgo: TimeInterval? = nil) throws {
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: number))
        try builder.write(to: url)
        if let modifiedAgo {
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-modifiedAgo)], ofItemAtPath: url.path
            )
        }
    }

    @Test("自動登録フォルダに置いた本は、書き終わっているものから順に入る(二重には入らない)")
    @MainActor
    func booksPlacedInTheAutoFolderAreAdded() async throws {
        let harness = try ScannerHarness("auto-folder-scanner")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("auto-folder-scanner")
        let shelf = try temporary.directory("shelf")
        let seed = shelf.appendingPathComponent("00.cbz")
        try writeArchive(seed, number: 1, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        // `#require` の中に `#require` を入れると、マクロが再帰的に展開されて通らない。
        let seedItem = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", inLibraryID: library.id, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)
        #expect(await harness.folderAccess.add(url: shelf).coversFolder)

        // 更新が止まって久しいもの(同じボリューム内の移動など)と、書かれたばかりのもの。
        let settled = shelf.appendingPathComponent("01.cbz")
        let fresh = shelf.appendingPathComponent("02.cbz")
        try writeArchive(settled, number: 2, modifiedAgo: 60)
        try writeArchive(fresh, number: 3)

        harness.scanner.folderDidChange()
        await harness.settle()

        // 書かれたばかりのものも、見直し(recheckDelay 後)で「書き込みが止まった」と分かれば入る。
        #expect(Set(harness.library.collections.items(inCollectionID: collection.id).map(\.bookID)) == [seed.path, settled.path, fresh.path])
        // 入った本のカバーはそのまま抽出される。
        #expect(harness.library.collections.items(inCollectionID: collection.id).allSatisfy { $0.coverState == .ready })

        // もう一度走らせても増えない。
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 3)
    }

    @Test("走査の待ちの間にコレクション機能が OFF になったら、待ちの後で確かめ直して本を足さない(db-access の台帳 C:U15〜U17 の C3。2026-12-07 段 0)")
    @MainActor
    func turningCollectionsOffDuringAScanAddsNothing() async throws {
        let harness = try ScannerHarness("auto-folder-scanner-off-midway")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("auto-folder-scanner-off-midway")
        let shelf = try temporary.directory("shelf")
        let seed = shelf.appendingPathComponent("00.cbz")
        try writeArchive(seed, number: 1, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        let seedItem = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", inLibraryID: library.id, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)
        #expect(await harness.folderAccess.add(url: shelf).coversFolder)
        await harness.settle()
        try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2, modifiedAgo: 60)

        // 走査の I/O の終わりで止め、その間に機能を OFF にしてから進める。
        let gate = WaitGate(holding: Set(0..<50))
        WaitGate.$current.withValue(gate) { harness.scanner.folderDidChange() }
        #expect(await eventuallyHere { gate.heldCount >= 1 })
        harness.scanner.setLibraryFeatureEnabled(false)
        gate.release()
        await harness.settle()

        #expect(harness.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [seed.path])
    }

    @Test("コレクション機能が OFF の間は走査しない(フォルダの変化の契機が来ても本を足さない ―― db-access の台帳 C:U16 の文脈。2026-12-07 段 0)")
    @MainActor
    func noScanWhileCollectionsAreOff() async throws {
        let harness = try ScannerHarness("auto-folder-scanner-off")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("auto-folder-scanner-off")
        let shelf = try temporary.directory("shelf")
        let seed = shelf.appendingPathComponent("00.cbz")
        try writeArchive(seed, number: 1, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        let seedItem = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", inLibraryID: library.id, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)
        #expect(await harness.folderAccess.add(url: shelf).coversFolder)
        harness.scanner.setLibraryFeatureEnabled(false)
        try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2, modifiedAgo: 60)

        harness.scanner.folderDidChange()
        harness.scanner.scheduleScan()
        await harness.settle()

        #expect(harness.library.collections.items(inCollectionID: collection.id).map(\.bookID) == [seed.path])
    }

    @Test("列挙する権限の無いフォルダは黙って見送る")
    @MainActor
    func foldersWithoutAccessAreSkipped() async throws {
        let harness = try ScannerHarness("auto-folder-scanner-no-access")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("auto-folder-scanner-no-access")
        let shelf = try temporary.directory("shelf")
        let seed = shelf.appendingPathComponent("00.cbz")
        try writeArchive(seed, number: 1, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        // `#require` の中に `#require` を入れると、マクロが再帰的に展開されて通らない。
        let seedItem = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", inLibraryID: library.id, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)
        try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2, modifiedAgo: 60)

        harness.scanner.folderDidChange()
        await harness.settle()

        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 1)
    }

    @Test("大きさと更新時刻を実ファイルから読める")
    func snapshotReadsTheSizeAndModificationDate() throws {
        let temporary = try TemporaryDirectory("auto-folder-snapshot")
        let file = temporary.file("01.cbz")
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: 1))
        try builder.write(to: file)
        let stamp = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)

        let snapshot = try #require(CollectionAutoFolderScan.snapshot(of: file))

        #expect(snapshot.size > 0)
        #expect(abs(snapshot.modified.timeIntervalSince(stamp)) < 1)
        // 読めないものはnil(呼び出し側は「判定の材料が無い」として通す)。
        #expect(CollectionAutoFolderScan.snapshot(of: temporary.file("missing")) == nil)
    }

    // MARK: - 同期(2026-12-05。コレクションごとに選ぶ。フォルダの一覧に無い本は外す・フォルダが無くなったらコレクションを削除する)

    /// 自動登録フォルダの棚(本 2 冊)と、それに**同期する**コレクション。
    @MainActor
    private func makeSyncedCollection(
        _ harness: ScannerHarness, _ temporary: TemporaryDirectory
    ) async throws -> (shelf: URL, first: URL, second: URL, collection: BookCollectionValue) {
        let shelf = try temporary.directory("shelf")
        let first = shelf.appendingPathComponent("01.cbz")
        let second = shelf.appendingPathComponent("02.cbz")
        try writeArchive(first, number: 1, modifiedAgo: 60)
        try writeArchive(second, number: 2, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        let seed = try #require(CollectionStore.makePendingItem(for: first))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", inLibraryID: library.id, items: [seed])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)
        harness.library.collections.setAutoFolderSyncs(true, forCollectionID: collection.id)
        #expect(await harness.folderAccess.add(url: shelf).coversFolder)
        return (shelf, first, second, collection)
    }

    @Test("フォルダの外へ移した本も削除した本も自動では外さず、確認の一覧に並び、チェックしたものが外れて ⌘Z で戻る")
    @MainActor
    func movedOutBooksLeaveAndDeletedBooksAreAskedAbout() async throws {
        let harness = try ScannerHarness("sync-remove")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-remove")
        let (_, first, second, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(inCollectionID: collection.id).map(\.bookID)) == [first.path, second.path])

        // フォルダの外へ移した本も、削除した本も、自動では外さない(外すものはすべて確認の一覧を通す)。帯の印が立つ。
        try FileManager.default.moveItem(at: second, to: temporary.file("moved-out.cbz"))
        try FileManager.default.removeItem(at: first)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(store.itemCount(inCollectionID: collection.id) == 2)
        #expect(store.needsSyncAttention(collectionID: collection.id))
        let sweep = store.syncReviewSweep(first: collection.id)
        #expect(Set(sweep.books.map(\.reason)) == [.outsideFolder, .missing])
        #expect(sweep.books.allSatisfy { $0.collectionName == "Shelf" })
        #expect(sweep.emptiedCollectionNames.isEmpty)

        // 一覧でチェックしたもの(利用者の操作)だけが外れ、⌘Z で戻る。フォルダが空になってもコレクションは残る。
        let undo = DataUndoStack()
        let checked = Set(sweep.books.filter { $0.reason == .missing }.map(\.id))
        DataUndoStack.applyMissingBookSweep(sweep, books: checked, collections: [], in: store, recordingOn: undo)
        #expect(store.itemCount(inCollectionID: collection.id) == 1)
        undo.undo()
        #expect(store.itemCount(inCollectionID: collection.id) == 2)
        DataUndoStack.applyMissingBookSweep(
            sweep, books: Set(sweep.books.map(\.id)), collections: [], in: store, recordingOn: undo)
        #expect(store.items(inCollectionID: collection.id).isEmpty)
        #expect(store.collection(withID: collection.id)?.isSynced == true)
    }

    @Test("ホームのメニューの「見つからない項目…」は同期している本としていない本を 1 つに並べ、本ごとに外して ⌘Z 1 回で戻る(段 4)")
    @MainActor
    func theHomeMenuListMixesSyncedAndUnsyncedBooks() async throws {
        let harness = try ScannerHarness("sync-home-menu-list")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-home-menu-list")
        let (_, first, _, synced) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        // 同期していないコレクションの本(1 冊は残すので、コレクションは空にならない)。
        let loose = temporary.file("loose.cbz")
        let kept = temporary.file("kept.cbz")
        try writeArchive(loose, number: 3, modifiedAgo: 60)
        try writeArchive(kept, number: 4, modifiedAgo: 60)
        let group = try #require(store.libraries.first)
        let loosePending = try #require(CollectionStore.makePendingItem(for: loose))
        let keptPending = try #require(CollectionStore.makePendingItem(for: kept))
        let plain = try #require(store.createCollection(name: "Plain", inLibraryID: group.id, items: [loosePending, keptPending]))
        #expect(!store.hasItemsToReview)

        try FileManager.default.removeItem(at: first)
        try FileManager.default.removeItem(at: loose)
        harness.scanner.folderDidChange()
        await harness.settle()
        store.scheduleExistenceRefresh()
        await store.settleExistenceRefresh()

        #expect(store.hasItemsToReview)
        let sweep = store.homeMenuReviewSweep()
        #expect(sweep.includesSynced)
        #expect(Set(sweep.books.map(\.collectionName)) == ["Shelf", "Plain"])
        #expect(sweep.books.first { $0.collectionName == "Shelf" }?.wasSynced == true)
        #expect(sweep.books.first { $0.collectionName == "Plain" }?.wasSynced == false)

        let undo = DataUndoStack()
        DataUndoStack.applyMissingBookSweep(
            sweep, books: Set(sweep.books.map(\.id)), collections: [], in: store, recordingOn: undo)
        #expect(store.itemCount(inCollectionID: synced.id) == 1)
        #expect(store.items(inCollectionID: plain.id).map(\.title) == ["kept"])
        undo.undo()
        #expect(store.itemCount(inCollectionID: synced.id) == 2)
        #expect(store.itemCount(inCollectionID: plain.id) == 2)
    }

    @Test("一覧を出した後に同期を始めた・やめた本は外さない(本ごとの wasSynced と今の状態を比べる)")
    @MainActor
    func booksWhoseSyncChangedAreNotRemoved() async throws {
        let harness = try ScannerHarness("sync-home-menu-changed")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-home-menu-changed")
        let (_, first, _, synced) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        try FileManager.default.removeItem(at: first)
        harness.scanner.folderDidChange()
        await harness.settle()
        let sweep = store.homeMenuReviewSweep()
        #expect(sweep.books.contains { $0.wasSynced })

        store.setAutoFolderSyncs(false, forCollectionID: synced.id)
        #expect(store.missingBookSweepPlan(sweep).itemIDs.isEmpty)
    }

    @Test("アプリの中で同期フォルダの名前を変えると、覚えている本の場所も同時に付いていき、確かめ直す前から何も尋ねない(2026-12-06)")
    @MainActor
    func renamingTheSyncFolderInTheAppAsksNothing() async throws {
        let harness = try ScannerHarness("sync-folder-rename-in-app")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-rename-in-app")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(store.itemCount(inCollectionID: collection.id) == 2)
        #expect(!store.needsSyncAttention(collectionID: collection.id))

        // ファイルブラウザで名前を変えたときと同じ知らせ(実体の確認はまだ走らせない)。
        let renamed = temporary.file("shelf-renamed")
        try FileManager.default.moveItem(at: shelf, to: renamed)
        #expect(store.relocateAutoFolders(using: FileSystemChange(relocations: [.init(from: shelf, to: renamed)])))
        #expect(store.collection(withID: collection.id)?.autoFolderPath == renamed.path)
        #expect(store.syncReviewItems(inCollectionID: collection.id).isEmpty)
        #expect(!store.needsSyncAttention(collectionID: collection.id))
    }

    @Test("書いてあるパスを写す自動登録フォルダ(保存データの読み込み)は、ファイルにも共有にも触らずにそのまま。綴りは記録の判定が直す(2026-12-07)")
    func recordedAutoFoldersAreCopiedWithoutTouchingFiles() {
        // 2026-12-06 の「共有を指すリンク越しの同期フォルダは、共有に触らずにリンクを解いたパスで登録される」は、自前のリンクの解き方
        // (`AutoFolder.canonical`)を確かめていた。2026-12-07 に共通の手順へ移し(利用者の判断)、利用者が選んだフォルダは共通の登録の
        // 確かめ(選んだ直後なので共有は応答する)、書いてあるパスを写すとき(読み込み)はファイルに触らない ―― `registerFolderSettings` と同じ。
        let folder = CollectionStore.AutoFolder.recorded(path: "/nowhere/share/folder-a/")
        #expect(folder.url.path == "/nowhere/share/folder-a")
    }

    @Test("同期フォルダの様子は共通の判定の答えから決まる: 在る → 尋ねる、見つからない → 削除の候補、それ以外は何もしない(段 5)")
    func syncFolderStatusFollowsTheSharedJudgement() {
        typealias Status = CollectionStore.SyncFolderStatus
        #expect(Status(.present) == .present)
        #expect(Status(.missing) == .missing)
        for other: FileJudgement.Status? in [.offline, .unverifiable, .inTrash, .moved(to: "/elsewhere"),
                                             .respelled("/Other"), nil] {
            #expect(Status(other) == .unknown)
        }
    }

    @Test("確認の一覧を出している間に外すものが無くなったら、「外す」は鳴らして知らせる(2026-12-06)")
    @MainActor
    func removingNothingFromTheReviewListBeeps() async throws {
        let harness = try ScannerHarness("sync-review-nothing-left")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-review-nothing-left")
        let (_, first, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        try FileManager.default.removeItem(at: first)
        store.scheduleExistenceRefresh()
        await harness.settle()
        let sweep = store.syncReviewSweep(first: collection.id)
        #expect(sweep.books.count == 1)
        // 一覧を出している間に、別のウインドウで同期を外した。
        store.setAutoFolderSyncs(false, forCollectionID: collection.id)
        let recorder = FeedbackRecorder()
        let undo = DataUndoStack()

        UserFeedback.$recorder.withValue(recorder) {
            DataUndoStack.applyMissingBookSweep(
                sweep, books: Set(sweep.books.map(\.id)), collections: [], in: store, recordingOn: undo)
        }

        #expect(recorder.beeps.count == 1)
        #expect(store.itemCount(inCollectionID: collection.id) == 2)
        #expect(undo.undoTop == nil)
    }

    @Test("ゴミ箱へ入れた本は、尋ねずに残す(戻せる)")
    @MainActor
    func aTrashedBookIsKeptWithoutAsking() async throws {
        let harness = try ScannerHarness("sync-trash-book")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-trash-book")
        let (_, first, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        let trash = try temporary.directory(".Trash")
        try FileManager.default.moveItem(at: first, to: trash.appendingPathComponent(first.lastPathComponent))
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.items(inCollectionID: collection.id).contains { $0.bookID == first.path })
        #expect(store.syncReviewItems(inCollectionID: collection.id).isEmpty)
    }

    @Test("同期フォルダが見つからなければ尋ね、ゴミ箱の中なら尋ねない(フォルダの設定も同定の記録 ―― 段 5)")
    @MainActor
    func aMissingSyncFolderIsAskedAboutOnlyWhenItIsGone() async throws {
        let harness = try ScannerHarness("sync-folder-missing")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-missing")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        // フォルダの設定の登録(setAutoFolder が裏で頼む)が済んでから動かす。
        await store.fileRecords.registerFolderSettings([shelf.path])
        #expect(store.fileRecords.record(forPath: shelf.path) != nil)
        harness.scanner.folderDidChange()
        await harness.settle()

        // 記録のブックマークがゴミ箱の中へ解ける: まだ戻せるので尋ねない。コレクションも本も何も変わらない。
        let trash = try temporary.directory(".Trash")
        let trashed = trash.appendingPathComponent("shelf")
        try FileManager.default.moveItem(at: shelf, to: trashed)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(!store.isSyncFolderMissing(collectionID: collection.id))
        #expect(store.itemCount(inCollectionID: collection.id) == 2)

        // ゴミ箱を空にした: 見つからないので尋ねる(コレクションは自動では消えない)。一覧に削除の候補として並ぶ。
        try FileManager.default.removeItem(at: trashed)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.isSyncFolderMissing(collectionID: collection.id))
        #expect(store.collection(withID: collection.id) != nil)
        let sweep = store.syncReviewSweep()
        #expect(sweep.goneFolderCollections.map(\.id) == [collection.id])
        #expect(sweep.books.isEmpty)

        // チェックしたコレクションが削除され、⌘Z で戻る。
        let undo = DataUndoStack()
        DataUndoStack.applyMissingBookSweep(sweep, books: [], collections: [collection.id], in: store, recordingOn: undo)
        #expect(store.collection(withID: collection.id) == nil)
        undo.undo()
        #expect(store.collection(withID: collection.id)?.isSynced == true)
    }

    @Test("中身を読めなくなっただけのフォルダの本は外さない(実体は在る)")
    @MainActor
    func anUnreadableFolderBookIsNotTreatedAsGone() async throws {
        let harness = try ScannerHarness("sync-unreadable")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-unreadable")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let folderBook = shelf.appendingPathComponent("03-folder")
        try FixtureFolder.make(at: folderBook, pages: [.init("001.png", number: 3)])
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 3)

        // 中身を読めなくする(本と判定できなくなるが、実体は在る)。
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folderBook.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folderBook.path) }
        harness.scanner.folderDidChange()
        await harness.settle()
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.items(inCollectionID: collection.id).contains { $0.bookID == folderBook.path })
    }

    @Test("途中にリンクのあるパスで指定した同期フォルダは実体のパスで登録され、中の本も、中で名前を変えた本も確認の一覧に並ばない。リンクそのものは断る(仕様 §8。2026-12-07)")
    @MainActor
    func booksInASyncFolderSetThroughASymlinkStay() async throws {
        let harness = try ScannerHarness("sync-folder-symlink")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-symlink")
        let (shelf, first, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        let ids = Set(store.items(inCollectionID: collection.id).map(\.id))
        #expect(ids.count == 2)
        // リンクそのものは断る(共通の登録の確かめ ―― 仕様 §8。2026-12-07 に自前のリンクの解き方をやめた)。
        let parentLink = temporary.file("parent-link")
        try FileManager.default.createSymbolicLink(at: parentLink, withDestinationURL: shelf.deletingLastPathComponent())
        let link = temporary.file("shelf-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)
        guard case .refused(.symbolicLink) = await CollectionStore.AutoFolder.prepared(link, registeringIn: nil) else {
            Issue.record("リンクそのものを自動登録フォルダとして受けた"); return
        }
        // 途中にリンクのあるパスで指定する。登録されるのは実体のパス(CollectionStore.AutoFolder)。
        let throughLink = parentLink.appendingPathComponent(shelf.lastPathComponent, isDirectory: true)
        store.setAutoFolder(await CollectionStore.AutoFolder.prepared(throughLink, registeringIn: nil).folder, forCollectionID: collection.id)
        #expect(store.collection(withID: collection.id)?.autoFolderPath == shelf.path)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(inCollectionID: collection.id).map(\.id)) == ids)
        #expect(store.syncReviewItems(inCollectionID: collection.id).isEmpty)

        // 中で名前を変えた本も、ブックマークが実体のパスへ解けて、直下の本のまま。
        try FileManager.default.moveItem(at: first, to: shelf.appendingPathComponent("01-renamed.cbz"))
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(Set(store.items(inCollectionID: collection.id).map(\.id)) == ids)
        #expect(store.syncReviewItems(inCollectionID: collection.id).isEmpty)
    }

    @Test("同期フォルダがそのパスに無い間は、本を外さない(アプリの外で名前を変えた・取り外した)")
    @MainActor
    func booksStayWhileTheSyncFolderIsAbsent() async throws {
        let harness = try ScannerHarness("sync-folder-absent")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-absent")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 2)
        // 名前を変えた(本のブックマークは新しい場所に解け、「フォルダの外に在る」に見える)。設定の付け替えが済むまで外さない。
        try FileManager.default.moveItem(at: shelf, to: shelf.deletingLastPathComponent().appendingPathComponent("renamed"))
        harness.library.collections.scheduleExistenceRefresh()
        await harness.settle()
        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 2)
    }

    @Test("既定の足すだけでは何も外れず、同期へ切り替えると、フォルダに無い本(外の本も)が外れる")
    @MainActor
    func addOnlyKeepsEverythingUntilSyncIsTurnedOn() async throws {
        let harness = try ScannerHarness("sync-choice")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-choice")
        let (shelf, first, second, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        let collectionID = collection.id
        // 既定(足すだけ)へ戻す。新しく作ったコレクションの既定も足すだけ。
        // 前提: 同期している(写しの古い値で通らないように、取り直して確かめる ―― 2026-12-08、段 5e-C)。
        #expect(store.collection(withID: collection.id)?.isSynced == true)
        store.setAutoFolderSyncs(false, forCollectionID: collection.id)
        #expect(store.collection(withID: collection.id)?.isSynced == false)
        // 手で足した、フォルダの外の本。
        let outside = temporary.file("elsewhere.cbz")
        try writeArchive(outside, number: 9, modifiedAgo: 60)
        let pending = try #require(CollectionStore.makePendingItem(for: outside))
        store.add([pending], toCollectionID: collection.id)

        // 足すだけ: フォルダから消した本も、外の本も残る(今までの動き)。
        try FileManager.default.removeItem(at: first)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(inCollectionID: collection.id).map(\.bookID)) == [first.path, second.path, outside.path])

        // 同期へ切り替えても何も外れない。フォルダの外の本と消した本が、確認の一覧に理由つきで並ぶ。
        store.setAutoFolderSyncs(true, forCollectionID: collection.id)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(inCollectionID: collection.id).map(\.bookID)) == [first.path, second.path, outside.path])
        let review = Dictionary(uniqueKeysWithValues: store.syncReviewItems(inCollectionID: collection.id).map { ($0.item.bookID, $0.reason) })
        #expect(review == [outside.path: .outsideFolder, first.path: .missing])

        // 足すだけへ戻せば、尋ねることも無い。
        store.setAutoFolderSyncs(false, forCollectionID: collection.id)
        try FileManager.default.removeItem(at: shelf)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(store.itemCount(inCollectionID: collectionID) == 3)
        #expect(store.syncReviewItems(inCollectionID: collection.id).isEmpty)
    }

    @Test("フォルダの中で名前を変えただけの本は、無くなった本として外さない")
    @MainActor
    func aRenamedBookIsNotTreatedAsGone() async throws {
        let harness = try ScannerHarness("sync-rename")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-rename")
        let (shelf, first, second, collection) = try await makeSyncedCollection(harness, temporary)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.itemCount(inCollectionID: collection.id) == 2)

        // 本のブックマークが新しい名前を指す = 同じ本がフォルダの直下に在る。外さず、新しい名前を別の本として足しもしない
        // (パスの付け替えは存在の確認の知らせを受けた側の仕事で、ここでは繋いでいない)。
        let renamed = shelf.appendingPathComponent("01-renamed.cbz")
        try FileManager.default.moveItem(at: first, to: renamed)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(harness.library.collections.items(inCollectionID: collection.id).map(\.bookID)) == [first.path, second.path])
    }

    @Test("同期しているコレクションへは手で足せず、足すだけのコレクションへは足せる")
    @MainActor
    func syncedCollectionsRefuseManualAdds() async throws {
        let harness = try ScannerHarness("sync-manual")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-manual")
        let store = harness.library.collections
        let (_, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let book = temporary.file("book.cbz")
        try writeArchive(book, number: 1, modifiedAgo: 60)

        let refused = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, collectionStore: store, coverExtractor: harness.extractor))
        #expect(refused.refusedAsSynced)
        #expect(store.itemCount(inCollectionID: collection.id) == 1)

        store.setAutoFolderSyncs(false, forCollectionID: collection.id)
        let added = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, collectionStore: store, coverExtractor: harness.extractor))
        #expect(!added.refusedAsSynced)
        #expect(store.itemCount(inCollectionID: collection.id) == 2)
    }
}
