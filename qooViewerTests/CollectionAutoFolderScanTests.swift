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
            folderAccess = FolderAccessStore(defaults: suite.defaults)
            extractor = CollectionCoverExtractor(
                collectionStore: library.collections, coverStore: library.collectionCovers,
                layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
            )
            scanner = CollectionAutoFolderScanner(
                collectionStore: library.collections, coverExtractor: extractor,
                folderAccess: folderAccess, preferences: suite.makePreferences(), defaults: suite.defaults
            )
            // 同期の猶予(本を外す 10 秒・コレクションを削除する 30 秒)は、テストでは短くする。
            scanner.absenceGrace = 0.2
            scanner.folderGoneGrace = 0.3
        }

        /// 走査と、それが積んだ抽出が終わるまで待つ。
        func settle() async {
            await scanner.settle()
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
        harness.library.collections.setAutoFolder(shelf, for: collection)
        #expect(harness.folderAccess.add(url: shelf))

        // 更新が止まって久しいもの(同じボリューム内の移動など)と、書かれたばかりのもの。
        let settled = shelf.appendingPathComponent("01.cbz")
        let fresh = shelf.appendingPathComponent("02.cbz")
        try writeArchive(settled, number: 2, modifiedAgo: 60)
        try writeArchive(fresh, number: 3)

        harness.scanner.scheduleScan()
        await harness.settle()

        // 書かれたばかりのものも、見直し(recheckDelay 後)で「書き込みが止まった」と分かれば入る。
        #expect(Set(collection.items.map(\.bookID)) == [seed.path, settled.path, fresh.path])
        // 入った本のカバーはそのまま抽出される。
        #expect(collection.items.allSatisfy { $0.coverState == .ready })

        // もう一度走らせても増えない。
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.count == 3)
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
        harness.library.collections.setAutoFolder(shelf, for: collection)
        try writeArchive(shelf.appendingPathComponent("01.cbz"), number: 2, modifiedAgo: 60)

        harness.scanner.scheduleScan()
        await harness.settle()

        #expect(collection.items.count == 1)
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
    ) throws -> (shelf: URL, first: URL, second: URL, collection: BookCollection) {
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
        harness.library.collections.setAutoFolder(shelf, for: collection)
        harness.library.collections.setAutoFolderSyncs(true, for: collection)
        #expect(harness.folderAccess.add(url: shelf))
        return (shelf, first, second, collection)
    }

    @Test("同期フォルダから無くなった本はコレクションから外れ、フォルダが空になってもコレクションは残る")
    @MainActor
    func booksGoneFromTheSyncFolderLeaveTheCollection() async throws {
        let harness = try ScannerHarness("sync-remove")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-remove")
        let (_, first, second, collection) = try makeSyncedCollection(harness, temporary)
        let collectionID = collection.id

        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(Set(collection.items.map(\.bookID)) == [first.path, second.path])

        // 1 冊を消す。間を空けた 2 回の確認の後で外れる(settle は 2 回目まで待つ)。
        try FileManager.default.removeItem(at: first)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.map(\.bookID) == [second.path])

        // 残りも消してフォルダが空になっても、コレクションは残る(中身だけが空になる)。
        try FileManager.default.removeItem(at: second)
        harness.scanner.scheduleScan()
        await harness.settle()
        let remaining = try #require(harness.library.collections.collection(withID: collectionID))
        #expect(remaining.items.isEmpty)
        #expect(remaining.isSynced)

        // 本を戻せば入り直す。
        try writeArchive(first, number: 1, modifiedAgo: 60)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(remaining.items.map(\.bookID) == [first.path])
    }

    @Test("中身を読めなくなっただけのフォルダの本は、名前が在る限り外さない")
    @MainActor
    func anUnreadableFolderBookIsNotTreatedAsGone() async throws {
        let harness = try ScannerHarness("sync-unreadable")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-unreadable")
        let (shelf, _, _, collection) = try makeSyncedCollection(harness, temporary)
        let folderBook = shelf.appendingPathComponent("03-folder")
        try FixtureFolder.make(at: folderBook, pages: [.init("001.png", number: 3)])
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.count == 3)

        // 中身を読めなくする(本と判定できなくなるが、名前は一覧に在る)。
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folderBook.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folderBook.path) }
        harness.scanner.scheduleScan()
        await harness.settle()
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.contains { $0.bookID == folderBook.path })
    }

    @Test("一覧を読めたときと違うボリュームで「無い」と見えても、コレクションは削除されない。設定を変えたら記録は取り直す")
    @MainActor
    func aFolderMissingOnAnotherVolumeDoesNotDeleteTheCollection() async throws {
        let harness = try ScannerHarness("sync-other-volume")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-other-volume")
        let (shelf, _, _, collection) = try makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        let collectionID = collection.id
        #expect(harness.folderAccess.add(url: shelf.deletingLastPathComponent()))
        harness.scanner.scheduleScan()
        await harness.settle()
        let bookmark = try shelf.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        harness.scanner.relocationBookmark = { _ in bookmark }

        // 一覧を読めたときのボリュームを、別のものに書き換える(`/Volumes` の外にマウントした共有が外れて、空のマウント先が
        // 残った場面の代わり ―― 今その場所に在るのは別のボリューム)。
        collection.autoFolderConfirmedVolume = "another-volume"
        try FileManager.default.removeItem(at: shelf)
        for _ in 0..<3 {
            harness.scanner.scheduleScan()
            await harness.settle()
        }
        #expect(store.collection(withID: collectionID) != nil)

        // フォルダの指定を外して入れ直す・同期を入れ直すと、「一覧を読めた」記録は消える(同じパスを指定し直しても、
        // 読めるまでは削除しない)。
        collection.autoFolderConfirmedVolume = "x"
        store.setAutoFolder(nil, for: collection)
        #expect(collection.autoFolderConfirmedPath == nil)
        store.setAutoFolder(shelf, for: collection)
        store.setAutoFolderSyncs(true, for: collection)
        #expect(collection.autoFolderConfirmedPath == nil && collection.autoFolderConfirmedVolume == nil)
        for _ in 0..<3 {
            harness.scanner.scheduleScan()
            await harness.settle()
        }
        #expect(store.collection(withID: collectionID) != nil)
    }

    @Test("一度も一覧を読めていないフォルダと同期しても、コレクションは削除されない")
    @MainActor
    func syncingWithAFolderThatNeverExistedDoesNotDeleteTheCollection() async throws {
        let harness = try ScannerHarness("sync-never-listed")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-never-listed")
        let store = harness.library.collections
        let library = try #require(store.libraries.first)
        let book = temporary.file("book.cbz")
        try writeArchive(book, number: 1, modifiedAgo: 60)
        let seed = try #require(CollectionStore.makePendingItem(for: book))
        let collection = try #require(store.createCollection(name: "Shelf", in: library, items: [seed]))
        let collectionID = collection.id
        // ずっと前に消えていた・打ち間違えたフォルダ(親は読める)のまま、同期を ON にする。
        #expect(harness.folderAccess.add(url: temporary.url))
        store.setAutoFolder(temporary.file("no-such-shelf"), for: collection)
        store.setAutoFolderSyncs(true, for: collection)

        for _ in 0..<3 {
            harness.scanner.scheduleScan()
            await harness.settle()
        }
        #expect(store.collection(withID: collectionID)?.items.count == 1)
    }

    @Test("同期フォルダそのものが無くなったら、コレクションも削除される")
    @MainActor
    func theCollectionGoesWhenItsSyncFolderIsDeleted() async throws {
        let harness = try ScannerHarness("sync-folder-gone")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-gone")
        let (shelf, _, _, collection) = try makeSyncedCollection(harness, temporary)
        let collectionID = collection.id
        // フォルダが無くなった後も見に行けるよう、親フォルダの許可を持たせる(同期フォルダそのものの許可だけだと、無くなった時点で
        // 見に行けなくなり、コレクションは残る ―― 「読めない」は「無い」ではない)。
        let parent = shelf.deletingLastPathComponent()
        #expect(harness.folderAccess.add(url: parent))
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.count == 2)
        // 一覧を読めたことが、行に記録される。
        #expect(collection.autoFolderConfirmedPath == shelf.path)
        #expect(collection.autoFolderConfirmedVolume != nil)

        // 控えのブックマークが無い間は、フォルダが無くなっても削除しない(アプリの外で名前を変えた・移しただけのフォルダと
        // 見分けられない)。
        let bookmark = try shelf.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.removeItem(at: shelf)
        for _ in 0..<2 {
            harness.scanner.scheduleScan()
            await harness.settle()
        }
        #expect(harness.library.collections.collection(withID: collectionID) != nil)

        // 控えのブックマークがあり、それがどこも指さなくなっていれば、削除する。知らせも出る。
        harness.scanner.relocationBookmark = { _ in bookmark }
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(harness.library.collections.collection(withID: collectionID) == nil)
        #expect(harness.scanner.removalNotice != nil)
        #expect(!harness.scanner.isRemovalNoticeShown)
    }

    @Test("アプリの外で名前を変えただけのフォルダ(控えのブックマークが新しい場所を指す)では、コレクションは削除されない")
    @MainActor
    func aFolderRenamedOutsideTheAppDoesNotDeleteTheCollection() async throws {
        let harness = try ScannerHarness("sync-folder-renamed")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-folder-renamed")
        let (shelf, _, _, collection) = try makeSyncedCollection(harness, temporary)
        let collectionID = collection.id
        #expect(harness.folderAccess.add(url: shelf.deletingLastPathComponent()))
        harness.scanner.scheduleScan()
        await harness.settle()
        let bookmark = try shelf.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        harness.scanner.relocationBookmark = { _ in bookmark }

        try FileManager.default.moveItem(at: shelf, to: shelf.deletingLastPathComponent().appendingPathComponent("renamed"))
        for _ in 0..<3 {
            harness.scanner.scheduleScan()
            await harness.settle()
        }
        // 削除されず、本も外れない(付け替えは AppStores の追従の仕事)。
        #expect(harness.library.collections.collection(withID: collectionID)?.items.count == 2)
    }

    @Test("既定の足すだけでは何も外れず、同期へ切り替えると、フォルダに無い本(外の本も)が外れる")
    @MainActor
    func addOnlyKeepsEverythingUntilSyncIsTurnedOn() async throws {
        let harness = try ScannerHarness("sync-choice")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-choice")
        let (shelf, first, second, collection) = try makeSyncedCollection(harness, temporary)
        let store = harness.library.collections
        let collectionID = collection.id
        // 既定(足すだけ)へ戻す。新しく作ったコレクションの既定も足すだけ。
        store.setAutoFolderSyncs(false, for: collection)
        #expect(!collection.isSynced)
        // 手で足した、フォルダの外の本。
        let outside = temporary.file("elsewhere.cbz")
        try writeArchive(outside, number: 9, modifiedAgo: 60)
        let pending = try #require(CollectionStore.makePendingItem(for: outside))
        store.add([pending], to: collection)

        // 足すだけ: フォルダから消した本も、外の本も残る(今までの動き)。
        try FileManager.default.removeItem(at: first)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(Set(collection.items.map(\.bookID)) == [first.path, second.path, outside.path])

        // 同期へ切り替えると、フォルダの直下に無い本が外れる。
        store.setAutoFolderSyncs(true, for: collection)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.map(\.bookID) == [second.path])

        // 足すだけへ戻せば、フォルダが無くなってもコレクションは削除されない。
        store.setAutoFolderSyncs(false, for: collection)
        #expect(harness.folderAccess.add(url: shelf.deletingLastPathComponent()))
        try FileManager.default.removeItem(at: shelf)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(store.collection(withID: collectionID)?.items.count == 1)
    }

    @Test("フォルダの中で名前を変えただけの本は、無くなった本として外さない")
    @MainActor
    func aRenamedBookIsNotTreatedAsGone() async throws {
        let harness = try ScannerHarness("sync-rename")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-rename")
        let (shelf, first, second, collection) = try makeSyncedCollection(harness, temporary)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(collection.items.count == 2)

        // 同じファイル(ファイルノード識別子が同じ)が別の名前で一覧に居る間は、行を外さない(パスは存在の確認が付け替える)。
        let renamed = shelf.appendingPathComponent("01-renamed.cbz")
        try FileManager.default.moveItem(at: first, to: renamed)
        harness.scanner.scheduleScan()
        await harness.settle()
        #expect(Set(collection.items.map(\.bookID)) == [first.path, second.path])
    }

    @Test("同期フォルダの様子: 読めた・無い・分からないを取り違えない")
    func surveyTellsListedMissingAndUnknownApart() throws {
        let (temporary, shelf) = try makeShelf("sync-survey")
        // 読めた: 直下の本。
        let survey = CollectionAutoFolderScan.survey(of: shelf, order: .byName, relocationBookmark: nil)
        guard case .listed(let present, _) = survey.state else {
            Issue.record("the shelf was not listed")
            return
        }
        // 足す本は直下の 3 冊。「在るもの」は本かどうかを問わない(本を持たないフォルダも数える)。
        #expect(survey.books.count == 3)
        #expect(present.count == 4)
        #expect(present.contains(CollectionAutoFolderScan.presenceKey(shelf.appendingPathComponent("zz-empty").path)))
        // 空のフォルダ: 読めて、本は無い(コレクションを空にする)。
        let empty = try temporary.directory("empty")
        guard case .listed(let none, _) = CollectionAutoFolderScan.survey(of: empty, order: .byName, relocationBookmark: nil).state
        else {
            Issue.record("the empty folder was not listed")
            return
        }
        #expect(none.isEmpty)
        // 無い: 親の一覧に無いことまで確かめられた。
        let gone = try temporary.directory("no-such-folder")
        let goneBookmark = try gone.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.removeItem(at: gone)
        #expect(CollectionAutoFolderScan.isConfirmedGone(gone))
        if case .missing = CollectionAutoFolderScan.survey(of: gone, order: .byName, relocationBookmark: goneBookmark).state {} else {
            Issue.record("a deleted folder was not reported missing")
        }
        // 控えのブックマークが無ければ、無いとは言い切らない(動いただけかどうかを確かめられない)。
        if case .frozen = CollectionAutoFolderScan.survey(of: gone, order: .byName, relocationBookmark: nil).state {} else {
            Issue.record("a missing folder without a bookmark was not frozen")
        }
        // 親ごと無いフォルダも、実在するいちばん近い親の一覧で確かめる。
        #expect(CollectionAutoFolderScan.isConfirmedGone(gone.appendingPathComponent("deeper")))
        // それ自体が 1 冊の本になっているフォルダ: 足す本は無いが、在る名前は読める(在る本を外さない)。
        let single = try temporary.directory("single")
        try FixtureFolder.make(at: single, pages: [.init("001.png", number: 1)])
        let singleSurvey = CollectionAutoFolderScan.survey(of: single, order: .byName, relocationBookmark: nil)
        #expect(singleSurvey.books.isEmpty)
        if case .listed(let names, _) = singleSurvey.state {
            #expect(names.count == 1)
        } else {
            Issue.record("a folder that is itself a book was not listed")
        }
        // 分からない: 繋がっていないボリュームの上(「無い」にしない)。
        let unmounted = URL(fileURLWithPath: "/Volumes/qooViewerTests-no-such-volume-\(UUID().uuidString)/shelf", isDirectory: true)
        #expect(!CollectionAutoFolderScan.isConfirmedGone(unmounted))
        if case .frozen = CollectionAutoFolderScan.survey(of: unmounted, order: .byName, relocationBookmark: nil).state {} else {
            Issue.record("a folder on an unmounted volume was not frozen")
        }
        // ある名前を「無い」にしない(大文字小文字の違い)。
        #expect(!CollectionAutoFolderScan.isConfirmedGone(shelf))
    }

    @Test("同期しているコレクションへは手で足せず、足すだけのコレクションへは足せる")
    @MainActor
    func syncedCollectionsRefuseManualAdds() async throws {
        let harness = try ScannerHarness("sync-manual")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("sync-manual")
        let store = harness.library.collections
        let (_, _, _, collection) = try makeSyncedCollection(harness, temporary)
        let book = temporary.file("book.cbz")
        try writeArchive(book, number: 1, modifiedAgo: 60)

        let refused = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, collectionStore: store, coverExtractor: harness.extractor))
        #expect(refused.refusedAsSynced)
        #expect(collection.items.count == 1)

        store.setAutoFolderSyncs(false, for: collection)
        let added = try #require(await CollectionBookAdding.add(
            [book], to: collection.id, collectionStore: store, coverExtractor: harness.extractor))
        #expect(!added.refusedAsSynced)
        #expect(collection.items.count == 2)
    }
}
