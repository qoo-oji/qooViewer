import Combine
import Foundation
import Testing

@testable import qooViewer

/// 応答しない場所の本・フォルダが混ざっているときの、画面と保存データ(2026-12-27。決まりそのものは `StalledReadsTests`)。
/// 止まる場所は `StallTesting` で作り、見切るまでの時間も進める ―― 時間では待たない。
@MainActor
@Suite("応答しない場所が混ざっているとき", .timeLimit(.minutes(2)))
struct StalledPlacesTests {
    /// 応答しない場所の本 1 冊と、応答する場所の本。
    final class Places {
        let temporary: TemporaryDirectory
        let stalled: URL
        let plain: URL
        let stall: StallTesting

        /// - Parameter fails: 戻らない代わりに失敗を返す共有(`StallTesting`)。
        init(_ label: String, fails: Bool = false) throws {
            temporary = try TemporaryDirectory(label)
            stalled = try temporary.directory("stalled").appendingPathComponent("a.cbz")
            plain = temporary.file("b.cbz")
            for book in [stalled, plain] {
                var builder = ZipFixtureBuilder()
                builder.add("001.png", PageImageFactory.png(number: 1))
                try builder.write(to: book)
            }
            stall = StallTesting(holding: stalled.deletingLastPathComponent(), fails: fails)
            if fails { NetworkVolumeReading.treatAsRemoteForTesting(stalled.deletingLastPathComponent()) }
        }

        deinit {
            stall.release()
            NetworkVolumeReading.endTreatingAsRemoteForTesting(stalled.deletingLastPathComponent())
        }

        /// 応答しない場所がある中で `work` を終わりまで走らせる(止まった読みは、止まるたびに見切らせる)。
        func run<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
            let task = Task { await FileSystem.$stalling.withValue(stall) { await work() } }
            var isDone = false
            Task { _ = await task.value; isDone = true }
            #expect(await eventuallyHere {
                if !isDone { stall.passStallLimitOfHeldReads() }
                return isDone
            })
            return await task.value
        }
    }

    private func collection(_ library: InMemoryLibrary, _ books: [URL]) throws -> CollectionRow {
        let group = try #require(library.collections.libraries.first)
        let items = try books.map { try #require(CollectionStore.makePendingItem(for: $0)) }
        return try #require(library.collections.createCollection(name: "Shelf", in: group, items: items))
    }

    @Test("履歴の確かめ直し: 応答しない本の行は残り、消えた本の行は消える", arguments: [false, true])
    func historyKeepsRowsThatDoNotRespond(fails: Bool) async throws {
        let places = try Places("stalled-history", fails: fails)
        let suite = PreferencesSuite(label: "stalled-history")
        let records = try TestItemRecords.make()
        for book in [places.stalled, places.plain] {
            records.records.insert(RecentBookRow(bookID: book.path, openedAt: Date(), isDirectory: false), anchors: .probe(book))
        }
        try FileManager.default.removeItem(at: places.plain)
        try FileManager.default.removeItem(at: places.stalled)
        await places.run {
            let store = RecentFilesStore(defaults: suite.defaults, records: records)
            #expect(await eventuallyHere { !store.isRefreshing })
            #expect(store.entries.map(\.path) == [places.stalled.path])
        }
    }

    @Test("コレクションの確かめ: 応答しない本は前に分かっていた様子のまま、ほかの本は今の様子になる", arguments: [false, true])
    func existenceKeepsTheLastAnswerOnAStalledPlace(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-existence")
        defer { library.close() }
        let places = try Places("stalled-existence", fails: fails)
        let books = library.collections.items(in: try collection(library, [places.stalled, places.plain]))
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()
        #expect(books.allSatisfy { library.collections.locationByItemID[$0.id]?.url != nil })
        for book in [places.stalled, places.plain] { try FileManager.default.removeItem(at: book) }
        await places.run {
            library.collections.scheduleExistenceRefresh()
            await library.collections.settleExistenceRefresh()
        }
        let locations = Dictionary(uniqueKeysWithValues: books.map { ($0.bookID, library.collections.locationByItemID[$0.id]) })
        #expect(locations[places.stalled.path]??.url != nil)
        #expect(locations[places.plain.path] == .missing)
    }

    @Test("自動リネーム: 応答しない対象は確認済みにも OFF にもならず、ほかの対象は進む。確認の一覧は「変わるものが無い」と言わない")
    func autoRenameNeverConfirmsAStalledTarget() async throws {
        let harness = try AutoRenameServiceTests.Harness("stalled")
        let quiet = try harness.folder("quiet")
        let stalled = try harness.folder("stalled")
        try harness.file("stalled/two [tag].zip")
        harness.favorites.add(quiet)
        harness.favorites.add(stalled)
        let first = harness.addRule(find: " [tag]", replace: "", target: quiet, confirmed: false)
        let second = harness.addRule(find: " [tag]", replace: "", target: stalled, confirmed: false)
        let stalledID = try #require(second.targets.first?.id)
        let stall = StallTesting(holding: stalled)
        defer { stall.release() }
        await FileSystem.$stalling.withValue(stall) {
            harness.service.start()
            #expect(await eventuallyHere {
                stall.passStallLimitOfHeldReads()
                return harness.service.availability[stalledID] == .notResponding
                    && harness.store.rule(withID: first.id)?.targets.first.map { $0.isConfirmed(for: first) } == true
            })
            let preview = Task { await harness.service.preview(targetIDs: [stalledID]) }
            let shown = Task { await preview.value == nil }
            var answered: Bool?
            Task { answered = await shown.value }
            #expect(await eventuallyHere { stall.passStallLimitOfHeldReads(); return answered != nil })
            #expect(answered == true)
        }
        let target = harness.store.rule(withID: second.id)?.targets.first
        #expect(target?.confirmedSignature == nil)
        #expect(harness.exists("stalled/two [tag].zip"))
    }

    @Test("スマートライブラリ: 応答しない対象フォルダの本は並んだまま残り、ほかの対象フォルダは探し直す", arguments: [false, true])
    func smartLibraryKeepsBooksOfAStalledRoot(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-smart")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let places = try Places("stalled-smart", fails: fails)
        let other = try places.temporary.directory("other")
        try FileManager.default.moveItem(at: places.plain, to: other.appendingPathComponent("b.cbz"))
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(places.stalled.deletingLastPathComponent())
        store.addFolder(other)
        let corpus = MetadataCorpusStore(records: library.records)
        let catalog = SmartLibraryCatalog(
            metadataStore: library.metadata, store: store, rulesStore: library.metadataRules, records: library.records,
            corpusStore: corpus, volumeChanges: Empty().eraseToAnyPublisher())
        catalog.activate()
        #expect(await eventuallyHere { catalog.hasLoaded && catalog.books.count == 2 })
        try FileManager.default.moveItem(at: other.appendingPathComponent("b.cbz"), to: other.appendingPathComponent("c.cbz"))
        await places.run {
            catalog.reload()
            #expect(await eventuallyHere { !catalog.isLoading && catalog.books.contains { $0.id.hasSuffix("c.cbz") } })
        }
        #expect(Set(catalog.books.map { ($0.id as NSString).lastPathComponent }) == ["a.cbz", "c.cbz"])
        #expect(corpus.smartLibraryBookIDs.contains { $0.hasSuffix("a.cbz") })
        catalog.deactivate()
        await catalog.waitForPendingSaves()
    }

    @Test("スマートライブラリ: 応答しない対象フォルダを読んでいる間に探し直しても、見切るのは 1 回")
    func smartLibraryGivesUpOnceWhenAskedAgain() async throws {
        let library = try InMemoryLibrary(label: "stalled-smart-again")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let places = try Places("stalled-smart-again")
        let other = try places.temporary.directory("other")
        try FileManager.default.moveItem(at: places.plain, to: other.appendingPathComponent("b.cbz"))
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(places.stalled.deletingLastPathComponent())
        store.addFolder(other)
        let catalog = SmartLibraryCatalog(
            metadataStore: library.metadata, store: store, rulesStore: library.metadataRules, records: library.records,
            volumeChanges: Empty().eraseToAnyPublisher())
        catalog.activate()
        #expect(await eventuallyHere { catalog.hasLoaded && catalog.books.count == 2 })
        let stall = places.stall
        await FileSystem.$stalling.withValue(stall) {
            catalog.reload()
            #expect(await eventuallyHere { stall.waitingCount == 1 })
            try? FileManager.default.moveItem(at: other.appendingPathComponent("b.cbz"), to: other.appendingPathComponent("c.cbz"))
            catalog.reload()
        }
        #expect(await eventuallyHere {
            stall.passStallLimitOfHeldReads()
            return !catalog.isLoading && catalog.books.contains { $0.id.hasSuffix("c.cbz") }
        })
        #expect(Set(catalog.books.map { ($0.id as NSString).lastPathComponent }) == ["a.cbz", "c.cbz"])
        #expect(stall.askedCount == 1)
        catalog.deactivate()
        await catalog.waitForPendingSaves()
    }

    @Test("「タグを更新」: 応答しない本のタグは前のまま、ほかの本は読み直す")
    func updatingTagsFinishesPastAStalledBook() async throws {
        let places = try Places("stalled-tags")
        for book in [places.stalled, places.plain] { try FinderTagStore.apply(.add(name: "A"), at: book) }
        let books = [places.stalled, places.plain].map {
            SmartLibraryScanner.ScannedBook(path: $0.path, isFolder: false, creationDate: nil, modificationDate: nil, fileSize: nil, tags: ["前"])
        }
        let updated = await places.run { await SmartLibraryScanner.readingTags(of: books) }
        #expect(updated.map(\.tags) == [["前"], ["A"]])
    }

    @Test("保存データの掃除: 応答しない本を「見つからない」と言わない", arguments: [false, true])
    func cleanupNeverCallsAStalledBookMissing(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-cleanup")
        defer { library.close() }
        let places = try Places("stalled-cleanup", fails: fails)
        let access = FolderAccessStore(defaults: library.backupDefaults)
        #expect(await access.add(url: places.temporary.url))
        for book in [places.stalled, places.plain] {
            library.bookmarks.addBookmark(bookID: book.path, pageIndex: 0, name: "b")
            try FileManager.default.removeItem(at: book)
        }
        await places.run {
            let model = LibraryCleanupViewModel(
                collectionStore: library.collections, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
                metadataStore: library.metadata, folderAccess: access, records: library.records)
            #expect(await eventuallyHere { !model.isCheckingExistence && model.rows.contains { $0.existence == .missing } })
            #expect(model.rows.first { $0.bookID == places.stalled.path }?.existence == .unknown)
            #expect(model.missingCount == 1)
        }
    }

    @Test("表紙の抽出: 応答しない本は後回しにして、次の本へ進む")
    func coversGoOnPastAStalledBook() async throws {
        let library = try InMemoryLibrary(label: "stalled-covers")
        defer { library.close() }
        let suite = PreferencesSuite(label: "stalled-covers")
        let places = try Places("stalled-covers")
        let shelf = try collection(library, [places.stalled, places.plain])
        let items = library.collections.items(in: shelf).sorted { $0.bookID == places.stalled.path && $1.bookID != places.stalled.path }
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers, layoutStore: library.layouts,
            cachesPageList: false, defaults: suite.defaults)
        defer { extractor.releaseResources() }
        await places.run {
            extractor.enqueue(items)
            await extractor.waitUntilIdle()
        }
        let states = Dictionary(uniqueKeysWithValues: items.map { ($0.bookID, library.collections.current($0)?.coverState) })
        #expect(states == [places.stalled.path: .pending, places.plain.path: .ready])
    }

    @Test("表紙の抽出: 確かめ直しの間に機能を OFF にして戻しても、後回しのまま残さない")
    func aCoverInterruptedWhileCheckingIsTriedAgain() async throws {
        let library = try InMemoryLibrary(label: "stalled-cover-toggle")
        defer { library.close() }
        let suite = PreferencesSuite(label: "stalled-cover-toggle")
        let places = try Places("stalled-cover-toggle")
        let shelf = try collection(library, [places.stalled])
        let item = try #require(library.collections.items(in: shelf).first)
        // 本として開けないので、読んだ後に場所を確かめ直す。
        try Data("x".utf8).write(to: places.stalled)
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers, layoutStore: library.layouts,
            cachesPageList: false, defaults: suite.defaults)
        defer { extractor.releaseResources() }
        let stall = places.stall
        stall.release()
        extractor.willLoadCoverImageForTesting = { stall.hold() }
        await FileSystem.$stalling.withValue(stall) {
            extractor.enqueue([item])
            #expect(await eventuallyHere { stall.waitingCount == 2 })
            extractor.willLoadCoverImageForTesting = nil
            extractor.setLibraryFeatureEnabled(false)
            stall.passStallLimit()
            await extractor.waitUntilIdle()
            stall.release()
            let book = places.stalled
            #expect(await eventuallyHereAwaiting { await FileSystem.read(at: book, urgency: .soon) { _ in true } == true })
            extractor.setLibraryFeatureEnabled(true)
            await extractor.waitUntilIdle()
        }
        #expect(library.collections.current(item)?.coverState == .failed)
    }

    @Test("ブックマークの追加: 場所が応答しなければ、識別子を持たないまま足せる")
    func aBookmarkIsAddedWithoutAnIdentifierWhenStalled() async throws {
        let library = try InMemoryLibrary(label: "stalled-bookmark")
        defer { library.close() }
        let places = try Places("stalled-bookmark")
        let records = library.bookmarks.itemRecords
        #expect(await StoredBookLocator.fileNodeIdentifier(forBookID: places.plain.path, records: records) != nil)
        #expect(await places.run { await StoredBookLocator.fileNodeIdentifier(forBookID: places.stalled.path, records: records) } == nil)
    }

    @Test("コレクションへの登録: 待つ間は札が出て中止できる。応答しない本は入らずに知らせ、ほかの本は入る")
    func addingFromAStalledPlaceSaysSo() async throws {
        let library = try InMemoryLibrary(label: "stalled-adding")
        defer { library.close() }
        let places = try Places("stalled-adding")
        let shelf = try collection(library, [places.plain])
        let added = places.temporary.file("c.cbz")
        try FileManager.default.copyItem(at: places.plain, to: added)
        let window = AppState(usesPageListCache: false)
        let opening = window.opening
        let english = Locale(identifier: "en")
        let add: @MainActor () async -> CollectionBookAdding.Result? = {
            await CollectionBookAdding.add([places.stalled, added], to: shelf.id, in: opening,
                                           collectionStore: library.collections, coverExtractor: nil, locale: english)
        }
        let cancelled = Task { await FileSystem.$stalling.withValue(places.stall) { await add() == nil } }
        #expect(await eventuallyHere { opening.openWaitPurpose == .adding && places.stall.waitingCount == 1 })
        opening.cancelOpen()
        #expect(!opening.isWaitingToOpen)
        places.stall.passStallLimit()
        #expect(await cancelled.value)
        #expect(library.collections.items(in: shelf).count == 1)

        let result = try #require(await places.run { await add() })
        #expect(result.addedTitles == ["c"])
        #expect(result.refusal == "The location of “a.cbz” isn’t responding.")
    }

    @Test("スマートライブラリの対象: 消えたフォルダは「本」ではなく「見つかりません」、応答しないフォルダは「応答しません」と言う")
    func addingSmartFoldersSaysWhyEachWasRefused() async throws {
        let places = try Places("stalled-target")
        let suite = PreferencesSuite(label: "stalled-target")
        let store = SmartLibraryStore(defaults: suite.defaults)
        let gone = places.temporary.file("gone")
        let shelf = try places.temporary.directory("shelf")
        let folders = [gone, places.stalled.deletingLastPathComponent(), shelf, places.plain]
        let result = try #require(await places.run {
            await SmartLibraryTargetAdding.add(folders, in: nil, store: store, folderAccess: nil, isFeatureEnabled: { true })
        })
        #expect(result.added == [shelf])
        #expect(result.refusedBooks.isEmpty)
        #expect(result.refusal(locale: Locale(identifier: "en"))
            == "The location of “stalled” isn’t responding.\n“gone” can’t be found.")

        // 本のフォルダはそう言う。もう対象のフォルダは足さないが、読む許可は付け直す(許可の無い対象を選び直して読めるようにする道)。
        let pages = try places.temporary.directory("pages")
        try FixtureFolder.make(at: pages, pages: [.init("001.jpg", number: 1)])
        let access = FolderAccessStore(defaults: suite.defaults)
        let again = try #require(await SmartLibraryTargetAdding.add(
            [shelf], in: nil, store: store, folderAccess: access, isFeatureEnabled: { true }))
        #expect(again.added.isEmpty && store.folders.count == 1)
        #expect(access.isPathCovered(shelf))
        #expect(again.refusal(locale: Locale(identifier: "en")) == "Already in the smart library’s target folders.")
        let book = try #require(await SmartLibraryTargetAdding.add(
            [shelf, pages], in: nil, store: store, folderAccess: nil, isFeatureEnabled: { true }))
        #expect(book.message(locale: Locale(identifier: "en")) == "“pages” is a book, so it can’t be a target folder.")

        // 「フォルダを追加…」で選んだものは、足しても 1 冊も並ばないフォルダだけを断る(画像フォルダの本が並ぶ本棚は足せる)。
        let volumes = try places.temporary.directory("volumes")
        for name in ["vol1", "vol2"] {
            try FixtureFolder.make(at: places.temporary.directory("volumes/\(name)"), pages: [.init("001.jpg", number: 1)])
        }
        let dropped = try #require(await SmartLibraryTargetAdding.add(
            [volumes], in: nil, store: store, folderAccess: nil, isFeatureEnabled: { true }))
        #expect(dropped.refusedBooks == [volumes])
        let chosen = try #require(await SmartLibraryTargetAdding.add(
            [volumes, pages], in: nil, store: store, folderAccess: nil, isChosenInPanel: true, isFeatureEnabled: { true }))
        #expect(chosen.added == [volumes] && chosen.refusedBooks == [pages])
    }

    @Test("保存データの書き出し: 応答しない本があっても、すべての本を書いて終わる", arguments: [false, true])
    func backupFinishesPastAStalledBook(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-export")
        defer { library.close() }
        let places = try Places("stalled-export", fails: fails)
        _ = try collection(library, [places.stalled, places.plain])
        let file = await places.run { await library.buildExportFile([.collections]).0 }
        #expect(Set(file.libraries?.first?.collections.first?.books.map(\.bookID) ?? []) == [places.stalled.path, places.plain.path])
    }

    @Test("コレクションの上書き: 応答しない本が 1 冊でもあれば、今のコレクションを消さずに知らせる", arguments: [false, true])
    func overwritingNeverErasesWhileABookIsStalled(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-import")
        defer { library.close() }
        let places = try Places("stalled-import", fails: fails)
        let shelf = try collection(library, [places.stalled])
        let (file, _) = await library.buildExportFile([.collections])
        library.collections.add([try #require(CollectionStore.makePendingItem(for: places.plain))], to: shelf)
        let summary = await places.run { await library.apply(file, policies: [.collections: .overwrite]) }
        #expect(summary.didKeepCollections)
        #expect(summary.collectionsNotRespondingPaths == [places.stalled.path])
        #expect(library.collections.items(in: shelf).count == 2)
        // 応答が戻れば、いつもどおり置き換わる。
        #expect(await library.apply(file, policies: [.collections: .overwrite]).didKeepCollections == false)
        #expect(library.collections.allItems().map(\.bookID) == [places.stalled.path])
    }

    @Test("固定の保存先: 遅れて答える場所は、答えるまで待って使う。応答しなければ nil(パネルで選び直す)")
    func aSlowPlaceStillAnswersBeforeAsking() async throws {
        let places = try Places("stalled-folder")
        let suite = PreferencesSuite(label: "stalled-folder")
        let records = try TestItemRecords.make()
        let folder = places.stalled.deletingLastPathComponent()
        let memory = LastUsedFolderMemory(defaultsKey: "stalled-folder", defaults: suite.defaults)
        await memory.remember(folder, records: records)
        #expect(await places.run { await memory.lastFolder(records: records) } == nil)
        let slow = Task { await FileSystem.$stalling.withValue(places.stall) { await memory.lastFolder(records: records) } }
        #expect(await eventuallyHere { places.stall.waitingCount == 2 })
        places.stall.passMostOfStallLimit()
        places.stall.release()
        #expect(await slow.value?.lastPathComponent == folder.lastPathComponent)
    }

    @Test("ネットワーク上の本も、Finder で名前を変えた先を見つける")
    func savedDataFollowsMovesOnNetworkVolumes() async throws {
        let library = try InMemoryLibrary(label: "stalled-moves")
        defer { library.close() }
        let places = try Places("stalled-moves")
        NetworkVolumeReading.treatAsRemoteForTesting(places.temporary.url)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(places.temporary.url) }
        _ = library.metadata.upsert(bookID: places.plain.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(places.plain))
        try FileManager.default.moveItem(at: places.plain, to: places.temporary.file("renamed.cbz"))
        let moved = await ExternalMoveSweeper.movedBooks(
            collectionStore: library.collections, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, folderAccess: FolderAccessStore(defaults: library.backupDefaults),
            records: library.records, skipsCollectionBooks: true)
        #expect(moved.map(\.to.lastPathComponent) == ["renamed.cbz"])
    }

    @Test("インスペクタは、ネットワーク上の本も選ぶたびに読み直す。応答しなければ nil")
    func theInspectorRereadsNetworkBooks() async throws {
        let places = try Places("stalled-inspector")
        NetworkVolumeReading.treatAsRemoteForTesting(places.temporary.url)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(places.temporary.url) }
        let reads = HomeInspectorReads()
        func size(_ book: URL) async -> Int64?? {
            await reads.read(at: book) { access in (try? access.info(book, followingLinks: true, [.size]).get())?.size.map { Int64($0) } }
        }
        try Data(count: 3).write(to: places.plain)
        #expect(await size(places.plain) == .some(3))
        try Data(count: 5).write(to: places.plain)
        #expect(await size(places.plain) == .some(5))
        #expect(await places.run { await size(places.stalled) } == .none)
    }

    @Test("メタデータの生成: 応答しなかった本は外さず、次の契機でもう一度確かめる", arguments: [false, true])
    func aStalledBookIsProbedAgain(fails: Bool) async throws {
        let library = try InMemoryLibrary(label: "stalled-generator")
        defer { library.close() }
        let places = try Places("stalled-generator", fails: fails)
        let books = [places.stalled.path, places.plain.path]
        let access = FolderAccessStore(defaults: library.backupDefaults)
        let generator = MetadataGenerator(
            metadataStore: library.metadata, rulesStore: library.metadataRules, corpusStore: MetadataCorpusStore(records: library.records),
            knownBooks: { Set(books) },
            probe: { ids in
                await AppStores.probeExistence(BookExistenceProbe.make(bookIDs: ids, records: library.metadata.records, folderAccess: access))
            })
        await places.run { await generator.update() }
        #expect(generator.listedBookIDs == [places.plain.path])
        places.stall.release()
        #expect(await eventuallyHereAwaiting {
            await generator.update()
            return Set(generator.listedBookIDs) == Set(books)
        })
    }
}
