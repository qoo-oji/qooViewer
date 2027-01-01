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
    func picksUpOnlyTheBooksDirectlyInTheShelf() async throws {
        let (temporary, shelf) = try makeShelf("auto-folder-shelf")
        defer { _ = temporary }

        let books = CollectionAutoFolderScan.books(in: shelf, order: .byName)

        #expect(books == [
            shelf.appendingPathComponent("01.cbz"),
            shelf.appendingPathComponent("02.pdf"),
            shelf.appendingPathComponent("03-folder"),
        ])
        // ドロップで同じフォルダを落としたときに入る本と、1冊のずれもなく一致する。
        #expect(await CollectionDropClassifier.classify([shelf], order: .byName) == [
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
    ) -> SettlingObservation<CollectionAutoFolderScan.Snapshot> {
        SettlingObservation<CollectionAutoFolderScan.Snapshot>(
            snapshot: .init(size: size, modified: now.addingTimeInterval(-modifiedAgo)),
            at: now.addingTimeInterval(-atAgo)
        )
    }

    @Test("更新が止まってしばらく経っていれば、その場で通す")
    func afileThatStoppedChangingLongAgoIsSettledImmediately() {
        let now = Date()
        // 同じボリューム内の移動・リネームは元の更新時刻を引き継ぐので、ここで即座に通る。
        let old = observation(size: 100, modifiedAgo: 60, now: now)
        #expect(old.isSettled(newestModification: old.snapshot.modified, previous: nil))
    }

    @Test("書かれたばかりのファイルは、1回目の観測では通さない")
    func afreshlyWrittenFileIsNotSettledOnTheFirstLook() {
        let now = Date()
        let fresh = observation(size: 100, modifiedAgo: 0.1, now: now)
        #expect(fresh.isSettled(newestModification: fresh.snapshot.modified, previous: nil) == false)
    }

    @Test("間隔を空けた2回の観測で変わっていなければ通す")
    func twoIdenticalLooksFarEnoughApartCountAsSettled() {
        let now = Date()
        let previous = observation(
            size: 100, modifiedAgo: 0.6,
            atAgo: CollectionAutoFolderScan.recheckDelay, now: now
        )
        let current = observation(size: 100, modifiedAgo: 0.6, now: now)
        #expect(current.isSettled(newestModification: current.snapshot.modified, previous: previous))
    }

    @Test("まだ大きさが増えている間は通さない")
    func agrowingFileIsNotSettled() {
        let now = Date()
        let previous = observation(
            size: 100, modifiedAgo: 0.6,
            atAgo: CollectionAutoFolderScan.recheckDelay, now: now
        )
        let current = observation(size: 200, modifiedAgo: 0.1, now: now)
        #expect(current.isSettled(newestModification: current.snapshot.modified, previous: previous) == false)
    }

    @Test("2回の観測が近すぎるときは通さない(一瞬止まっただけを拾わない)")
    func twoLooksTooCloseTogetherDoNotCount() {
        let now = Date()
        let previous = observation(size: 100, modifiedAgo: 0.2, atAgo: 0.01, now: now)
        let current = observation(size: 100, modifiedAgo: 0.2, now: now)
        #expect(current.isSettled(newestModification: current.snapshot.modified, previous: previous) == false)
    }

    @Test("更新時刻が未来のファイルも通す(通さないと永久に登録されない)")
    func afileDatedInTheFutureIsSettled() {
        let now = Date()
        let future = SettlingObservation<CollectionAutoFolderScan.Snapshot>(
            snapshot: .init(size: 100, modified: now.addingTimeInterval(3600)), at: now
        )
        #expect(future.isSettled(newestModification: future.snapshot.modified, previous: nil))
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

        init(_ label: String, watches: Bool = true) throws {
            library = try InMemoryLibrary(label: label)
            suite = PreferencesSuite(label: label)
            folderAccess = FolderAccessStore(defaults: suite.defaults)
            extractor = CollectionCoverExtractor(
                collectionStore: library.collections, coverStore: library.collectionCovers,
                layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
            )
            scanner = CollectionAutoFolderScanner(
                collectionStore: library.collections, coverExtractor: extractor,
                folderAccess: folderAccess, preferences: suite.makePreferences(),
                makeFolderWatch: { onChange in FileSystem.makeFolderWatch { if watches { onChange($0) } } }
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
            harness.library.collections.createCollection(name: "Shelf", in: library, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.canonical(shelf), for: collection)
        #expect(await harness.folderAccess.add(url: shelf))

        // 更新が止まって久しいもの(同じボリューム内の移動など)と、書かれたばかりのもの。
        let settled = shelf.appendingPathComponent("01.cbz")
        let fresh = shelf.appendingPathComponent("02.cbz")
        try writeArchive(settled, number: 2, modifiedAgo: 60)
        try writeArchive(fresh, number: 3)

        harness.scanner.folderDidChange()
        await harness.settle()

        // 書かれたばかりのものも、見直し(recheckDelay 後)で「書き込みが止まった」と分かれば入る。
        #expect(Set(harness.library.collections.items(in: collection).map(\.bookID)) == [seed.path, settled.path, fresh.path])
        // 入った本のカバーはそのまま抽出される。
        #expect(harness.library.collections.items(in: collection).allSatisfy { $0.coverState == .ready })

        // もう一度走らせても増えない。
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.items(in: collection).count == 3)
    }

    @Test("走査している間に自動登録フォルダを別のフォルダへ変えたら、前のフォルダの本は入らない(親のフォルダへ変えたときも)", arguments: ["former", "next/former"])
    @MainActor
    func booksOfTheFormerAutoFolderAreNotAdded(formerName: String) async throws {
        let harness = try ScannerHarness("auto-folder-changed", watches: false)
        defer { harness.close() }
        let store = harness.library.collections
        let temporary = try TemporaryDirectory("auto-folder-changed")
        let next = try temporary.directory("next"), former = try temporary.directory(formerName)
        try writeArchive(former.appendingPathComponent("01.cbz"), number: 1, modifiedAgo: 60)
        try writeArchive(next.appendingPathComponent("02.cbz"), number: 2, modifiedAgo: 60)
        let home = try #require(store.libraries.first)
        let collection = try #require(store.createCollection(name: "Shelf", in: home, items: [], allowsEmpty: true))
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(former), for: collection)
        #expect(await harness.folderAccess.add(url: temporary.url))
        let changed = await CollectionStore.AutoFolder.canonical(next)

        let stall = StallTesting(holding: former)
        defer { stall.release() }
        FileSystem.$stalling.withValue(stall) { harness.scanner.scheduleScan() }
        #expect(await eventuallyHere { stall.waitingCount > 0 })
        store.setAutoFolder(changed, for: collection)
        stall.release()
        await harness.settle()
        #expect(store.items(in: collection).map(\.title) == [])
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(store.items(in: collection).map { ($0.bookID as NSString).lastPathComponent } == ["02.cbz"])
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
            harness.library.collections.createCollection(name: "Shelf", in: library, items: [seedItem])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.canonical(shelf), for: collection)
        try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2, modifiedAgo: 60)

        harness.scanner.folderDidChange()
        await harness.settle()

        #expect(harness.library.collections.items(in: collection).count == 1)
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
    ) async throws -> (shelf: URL, first: URL, second: URL, collection: CollectionRow) {
        let shelf = try temporary.directory("shelf")
        let first = shelf.appendingPathComponent("01.cbz")
        let second = shelf.appendingPathComponent("02.cbz")
        try writeArchive(first, number: 1, modifiedAgo: 60)
        try writeArchive(second, number: 2, modifiedAgo: 60)
        let library = try #require(harness.library.collections.libraries.first)
        let seed = try #require(CollectionStore.makePendingItem(for: first))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", in: library, items: [seed])
        )
        harness.library.collections.setAutoFolder(await CollectionStore.AutoFolder.canonical(shelf), for: collection)
        harness.library.collections.setAutoFolderSyncs(true, for: collection)
        #expect(await harness.folderAccess.add(url: shelf))
        // 返すのはフォルダと同期を入れた後の行(作った直後の写しには入っていない ―― 行は値)。
        return (shelf, first, second, try #require(harness.library.collections.current(collection)))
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
        #expect(Set(store.items(in: collection).map(\.bookID)) == [first.path, second.path])

        // フォルダの外へ移した本も、削除した本も、自動では外さない(外すものはすべて確認の一覧を通す)。帯の印が立つ。
        try FileManager.default.moveItem(at: second, to: temporary.file("moved-out.cbz"))
        try FileManager.default.removeItem(at: first)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(store.items(in: collection).count == 2)
        #expect(store.needsSyncAttention(collection))
        let sweep = store.syncReviewSweep(first: collection.id)
        #expect(Set(sweep.books.map(\.reason)) == [.outsideFolder, .missing])
        #expect(sweep.books.allSatisfy { $0.collectionName == "Shelf" })
        #expect(sweep.emptiedCollectionNames.isEmpty)

        // 一覧でチェックしたもの(利用者の操作)だけが外れ、⌘Z で戻る。フォルダが空になってもコレクションは残る。
        let undo = DataUndoStack()
        let checked = Set(sweep.books.filter { $0.reason == .missing }.map(\.id))
        DataUndoStack.applyMissingBookSweep(sweep, books: checked, collections: [], in: store, recordingOn: undo)
        #expect(store.items(in: collection).count == 1)
        undo.undo()
        #expect(store.items(in: collection).count == 2)
        DataUndoStack.applyMissingBookSweep(
            sweep, books: Set(sweep.books.map(\.id)), collections: [], in: store, recordingOn: undo)
        #expect(store.items(in: collection).isEmpty)
        #expect(store.collection(withID: collection.id)?.isSynced == true)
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
        #expect(store.items(in: collection).count == 2)
        #expect(!store.needsSyncAttention(collection))

        // ファイルブラウザで名前を変えたときと同じ知らせ(実体の確認はまだ走らせない)。
        let renamed = temporary.file("shelf-renamed")
        try FileManager.default.moveItem(at: shelf, to: renamed)
        #expect(store.relocateAutoFolders(using: FileSystemChange(relocations: [.init(from: shelf, to: renamed)])))
        #expect(store.current(collection)?.autoFolderPath == renamed.path)
        #expect(store.syncReviewItems(in: collection).isEmpty)
        #expect(!store.needsSyncAttention(collection))
    }

    @Test("共有を指すリンク越しの同期フォルダは、共有に触らずに、リンクを解いたパスで登録される(2026-12-06)")
    func aFolderThroughALinkToAShareIsRegisteredByTheSharePath() async throws {
        let temporary = try TemporaryDirectory("auto-folder-link-to-share")
        let share = try temporary.directory("share")
        NetworkVolumeReading.treatAsRemoteForTesting(share)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(share) }
        let link = temporary.file("nas")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: share)

        let folder = await CollectionStore.AutoFolder.canonical(link.appendingPathComponent("Comics", isDirectory: true))
        #expect(folder.url.path == share.appendingPathComponent("Comics").path)
    }

    @Test("ボリュームを記録していない同期フォルダも、許可が無ければ「在る」と読まない(状況の表の順: 許可 → 在るか。2026-12-06)")
    func aFolderWithoutAccessIsNeverPresent() throws {
        let temporary = try TemporaryDirectory("sync-folder-no-access-status")
        let folder = try temporary.directory("shelf")
        let probe = { (accessible: Bool) in
            CollectionStore.SyncFolderProbe(path: folder.path, recordedVolume: nil, isAccessible: accessible, bookmark: nil)
        }
        let volumes = ItemStatus.Volumes(mounts: FileSystem.volumes(), mountedVolumeUUIDs: [])
        #expect(CollectionStore.syncFolderStatus(probe(true), volumes: volumes) == .present)
        #expect(CollectionStore.syncFolderStatus(probe(false), volumes: volumes) == .unknown)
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
        store.setAutoFolderSyncs(false, for: collection)
        let recorder = FeedbackRecorder()
        let undo = DataUndoStack()

        UserFeedback.$recorder.withValue(recorder) {
            DataUndoStack.applyMissingBookSweep(
                sweep, books: Set(sweep.books.map(\.id)), collections: [], in: store, recordingOn: undo)
        }

        #expect(recorder.beeps.count == 1)
        #expect(store.items(in: collection).count == 2)
        #expect(undo.undoTop == nil)
    }

    @Test("ゴミ箱へ入れた本は、削除した本と同じく尋ねる(自動では外さない。戻せば一覧から消える)")
    @MainActor
    func aTrashedBookIsAskedAbout() async throws {
        let harness = try ScannerHarness("sync-trash-book")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-trash-book")
        let (_, first, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        let trashed = try temporary.directory(".Trash").appendingPathComponent(first.lastPathComponent)
        try FileManager.default.moveItem(at: first, to: trashed)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.items(in: collection).contains { $0.bookID == first.path })
        let review = store.syncReviewItems(in: collection)
        #expect(review.map(\.item.bookID) == [first.path])
        #expect(review.map(\.reason) == [.missing])
        #expect(store.needsSyncAttention(collection))

        try FileManager.default.moveItem(at: trashed, to: first)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.syncReviewItems(in: collection).isEmpty)
    }

    @Test("状況の表: ボリュームが繋がっていない・許可が無いときは、フォルダが無くても削除の候補にしない。在るのを見たらボリュームを記録する")
    @MainActor
    func aMissingFolderOnAnUnconnectedVolumeOrWithoutAccessIsNotACandidate() async throws {
        let harness = try ScannerHarness("sync-folder-situations")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-situations")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        let bookmark = try shelf.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        store.syncFolderBookmark = { _ in bookmark }
        harness.scanner.folderDidChange()
        await harness.settle()
        // 在るのを見たので、載っているボリュームをフォルダの記録(窓口 C)に書いた。
        let folderPath = try #require(store.current(collection)?.autoFolderPath)
        let recorded = try #require(store.records.anchors(for: folderPath)?.mountVolume)
        try FileManager.default.removeItem(at: shelf)

        // 1. 記録したボリュームがその位置に繋がっていない(同じ場所に別のボリュームが繋がっている場面の代わり)。
        store.records.register(folderPath, anchors: BookRowAnchors(mountVolume: "another-volume"), owner: .folderSetting)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(!store.isSyncFolderMissing(collection))

        // 2. 許可が無い。
        store.records.register(folderPath, anchors: BookRowAnchors(mountVolume: recorded), owner: .folderSetting)
        store.syncFolderIsAccessible = { _ in false }
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(!store.isSyncFolderMissing(collection))

        // 6. どれでもない: 削除された。
        store.syncFolderIsAccessible = { _ in true }
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.isSyncFolderMissing(collection))
    }

    @Test("同期フォルダが見つからない・ゴミ箱の中なら尋ね、控えが無いなら尋ねない")
    @MainActor
    func aMissingSyncFolderIsAskedAboutWhenGoneOrTrashed() async throws {
        let harness = try ScannerHarness("sync-folder-missing")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-missing")
        let (shelf, _, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        let bookmark = try shelf.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)

        // 控えが無い: 見つからなくても尋ねない(動いただけかもしれない)。
        let trash = try temporary.directory(".Trash")
        let trashed = trash.appendingPathComponent("shelf")
        try FileManager.default.moveItem(at: shelf, to: trashed)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(!store.isSyncFolderMissing(collection))

        // 控えがゴミ箱の中へ解ける: 削除したのと同じく尋ねる。コレクションも本も自動では何も変わらない。
        store.syncFolderBookmark = { _ in bookmark }
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.isSyncFolderMissing(collection))
        #expect(store.items(in: collection).count == 2)

        // ゴミ箱を空にした: 同じく尋ねる(コレクションは自動では消えない)。一覧に削除の候補として並ぶ。
        try FileManager.default.removeItem(at: trashed)
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(store.isSyncFolderMissing(collection))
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
        #expect(harness.library.collections.items(in: collection).count == 3)

        // 中身を読めなくする(本と判定できなくなるが、実体は在る)。
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folderBook.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folderBook.path) }
        harness.scanner.folderDidChange()
        await harness.settle()
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(harness.library.collections.items(in: collection).contains { $0.bookID == folderBook.path })
    }

    @Test("リンク越しに指定した同期フォルダは実体のパスで登録され、中の本も、中で名前を変えた本も確認の一覧に並ばない")
    @MainActor
    func booksInASyncFolderSetThroughASymlinkStay() async throws {
        let harness = try ScannerHarness("sync-folder-symlink")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-symlink")
        let (shelf, first, _, collection) = try await makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        harness.scanner.folderDidChange()
        await harness.settle()
        let ids = Set(store.items(in: collection).map(\.id))
        #expect(ids.count == 2)
        // 同期フォルダをリンク越しに指定する。登録されるのは実体のパス(CollectionStore.AutoFolder)。
        let link = temporary.file("shelf-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(link), for: collection)
        #expect(store.current(collection)?.autoFolderPath == shelf.path)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(in: collection).map(\.id)) == ids)
        #expect(store.syncReviewItems(in: collection).isEmpty)

        // 中で名前を変えた本も、ブックマークが実体のパスへ解けて、直下の本のまま。
        try FileManager.default.moveItem(at: first, to: shelf.appendingPathComponent("01-renamed.cbz"))
        store.scheduleExistenceRefresh()
        await harness.settle()
        #expect(Set(store.items(in: collection).map(\.id)) == ids)
        #expect(store.syncReviewItems(in: collection).isEmpty)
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
        #expect(harness.library.collections.items(in: collection).count == 2)
        // 名前を変えた(本のブックマークは新しい場所に解け、「フォルダの外に在る」に見える)。設定の付け替えが済むまで外さない。
        try FileManager.default.moveItem(at: shelf, to: shelf.deletingLastPathComponent().appendingPathComponent("renamed"))
        harness.library.collections.scheduleExistenceRefresh()
        await harness.settle()
        #expect(harness.library.collections.items(in: collection).count == 2)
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
        store.setAutoFolderSyncs(false, for: collection)
        #expect(store.current(collection)?.isSynced == false)
        // 手で足した、フォルダの外の本。
        let outside = temporary.file("elsewhere.cbz")
        try writeArchive(outside, number: 9, modifiedAgo: 60)
        let pending = try #require(CollectionStore.makePendingItem(for: outside))
        store.add([pending], to: collection)

        // 足すだけ: フォルダから消した本も、外の本も残る(今までの動き)。
        try FileManager.default.removeItem(at: first)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(in: collection).map(\.bookID)) == [first.path, second.path, outside.path])

        // 同期へ切り替えても何も外れない。フォルダの外の本と消した本が、確認の一覧に理由つきで並ぶ。
        store.setAutoFolderSyncs(true, for: collection)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(store.items(in: collection).map(\.bookID)) == [first.path, second.path, outside.path])
        let review = Dictionary(uniqueKeysWithValues: store.syncReviewItems(in: collection).map { ($0.item.bookID, $0.reason) })
        #expect(review == [outside.path: .outsideFolder, first.path: .missing])

        // 足すだけへ戻せば、尋ねることも無い。
        store.setAutoFolderSyncs(false, for: collection)
        try FileManager.default.removeItem(at: shelf)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(store.collection(withID: collectionID).map { store.items(in: $0).count } == 3)
        #expect(store.syncReviewItems(in: collection).isEmpty)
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
        #expect(harness.library.collections.items(in: collection).count == 2)

        // 本のブックマークが新しい名前を指す = 同じ本がフォルダの直下に在る。外さず、新しい名前を別の本として足しもしない
        // (パスの付け替えは存在の確認の知らせを受けた側の仕事で、ここでは繋いでいない)。
        let renamed = shelf.appendingPathComponent("01-renamed.cbz")
        try FileManager.default.moveItem(at: first, to: renamed)
        harness.scanner.folderDidChange()
        await harness.settle()
        #expect(Set(harness.library.collections.items(in: collection).map(\.bookID)) == [first.path, second.path])
    }

    @Test("自動登録: 応答しない自動登録フォルダがあっても、ほかのフォルダの本は入る(走査・見直し・ブックマーク作り)")
    @MainActor
    func autoAddGoesOnPastAStalledFolder() async throws {
        // 監視の知らせは「応答しない」印を持たない所から走査を頼み、止めたはずのフォルダを読んでしまう。走査は手で頼む。
        let harness = try ScannerHarness("auto-folder-stalled", watches: false)
        defer { harness.close() }
        let temporary = try TemporaryDirectory("auto-folder-stalled")
        let store = harness.library.collections
        let group = try #require(store.libraries.first)
        var collections: [CollectionRow] = []
        for name in ["stalled", "plain"] {
            let shelf = try temporary.directory(name)
            let seed = shelf.appendingPathComponent("00.cbz")
            try writeArchive(seed, number: 1, modifiedAgo: 60)
            let item = try #require(CollectionStore.makePendingItem(for: seed))
            let collection = try #require(store.createCollection(name: name, in: group, items: [item]))
            store.setAutoFolder(await CollectionStore.AutoFolder.canonical(shelf), for: collection)
            // 書かれたばかりなので、見直しを経て入る。
            try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2)
            collections.append(collection)
        }
        #expect(await harness.folderAccess.add(url: temporary.url))
        harness.scanner.folderDidChange()
        await harness.settle()
        for collection in collections { #expect(store.items(in: collection).count == 2) }
        for name in ["stalled", "plain"] {
            try writeArchive(temporary.file(name).appendingPathComponent("02.cbz"), number: 3)
        }

        let stall = StallTesting(holding: temporary.file("stalled"))
        defer { stall.release() }
        await FileSystem.$stalling.withValue(stall) {
            harness.scanner.folderDidChange()
            #expect(await eventuallyHere {
                stall.passStallLimitOfHeldReads()
                return store.items(in: collections[1]).count == 3
            })
        }
        #expect(store.items(in: collections[0]).count == 2)
        stall.release()
        // 止まっていた読み取りが戻り切るまでの走査は、そのフォルダを飛ばす(アプリでは、戻った知らせで走査し直す)。
        #expect(await eventuallyHere {
            harness.scanner.folderDidChange()
            return store.items(in: collections[0]).count == 3
        })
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

        let preferences = harness.suite.makePreferences()
        defer { withExtendedLifetime(preferences) {} }
        let adding = CollectionAddingContext(collectionStore: store, coverExtractor: harness.extractor, preferences: preferences)
        let refused = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, in: nil, context: adding))
        #expect(refused.refusedAsSynced)
        #expect(store.items(in: collection).count == 1)

        store.setAutoFolderSyncs(false, for: collection)
        let added = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, in: nil, context: adding))
        #expect(!added.refusedAsSynced)
        #expect(store.items(in: collection).count == 2)
    }
}
