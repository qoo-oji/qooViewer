import Combine
import Foundation
import QooMetaKit
import SwiftData
import Testing

@testable import qooViewer

/// 写し・知らせの受け手(仕様の表 E)が、書いた窓口の知らせで読み直すことを固める(段 0、2026-12-07 ―― docs/plans/db-access-plan-2026-12-07.md
/// §4 の段 0)。段 5・6 で窓口と保存先を作り直した後も、同じ受け手が同じ契機で読み直すことをこのテストで確かめる。
@MainActor
struct PersistenceReceiverPinTests {
    private let first = "/書庫/[架空工房] 月の庭 1.zip"
    private let second = "/書庫/秘密/[架空工房] 月の庭 2.zip"

    @Test("メタデータ生成は、母体の記録の変化(changes)で回り、記録した本の行を作る(E:F3)")
    func theGeneratorRunsOnCorpusChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-generator-corpus")
        defer { library.close() }
        let corpus = MetadataCorpusStore(url: nil)
        let generator = library.makeMetadataGenerator(corpus: corpus)
        generator.start()
        defer { generator.stop() }
        #expect(await eventuallyHere { generator.hasCompletedRun })
        #expect(library.metadata.registeredBookIDs.isEmpty)

        corpus.recordCollectionBooks([first])
        #expect(await eventuallyHere { library.metadata.registeredBookIDs == [first] })
    }

    @Test("メタデータ生成は、シークレットフォルダの変化(SecretFolderStore.didChange)で回り直し、その中の本を並べなくなる(E:K14 のメタデータ生成)")
    func theGeneratorRerunsOnSecretFolderChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-generator-secret")
        defer { library.close() }
        let corpus = MetadataCorpusStore(url: nil)
        corpus.recordCollectionBooks([first, second])
        let generator = library.makeMetadataGenerator(corpus: corpus)
        generator.start()
        defer { generator.stop() }
        #expect(await eventuallyHere { Set(generator.listedBookIDs) == [first, second] })

        library.secretFolders.add(paths: ["/書庫/秘密"])
        #expect(await eventuallyHere { generator.listedBookIDs == [first] })
    }

    @Test("メタデータ生成は、規則の変化(rulesDidChange ―― 規則の中身が変わったときだけ)で回り直し、新しい規則を使う(E:F1)")
    func theGeneratorRerunsOnRuleChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-generator-rules")
        defer { library.close() }
        let generator = library.makeMetadataGenerator()
        generator.start()
        defer { generator.stop() }
        #expect(await eventuallyHere { generator.hasCompletedRun })
        let before = generator.rules.contentHash

        let errors = library.metadataRules.update { $0.setPolicy("ownSeries", for: "compilations") }
        #expect(errors.isEmpty)
        #expect(library.metadataRules.rules.contentHash != before)
        #expect(await eventuallyHere { generator.rules.contentHash == library.metadataRules.rules.contentHash })
    }

    // MARK: - コレクション(S9・F9)

    private func makeFolderBook(_ temporary: TemporaryDirectory, named name: String) throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1), .init("002.png", number: 2)])
        return directory
    }

    @Test("コレクション表紙の抽出は、本の登録の知らせ(.collectionsDidChange)で抽出待ちを拾い直す(E:コレクション表紙の抽出:S9)。抽出が済むと CollectionStore の revision が進む(E:F9)")
    func theCoverExtractorRefillsOnCollectionChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-extractor-refill")
        defer { library.close() }
        let suite = PreferencesSuite(label: "pin-extractor-refill")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("pin-extractor-refill")
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults)
        defer { extractor.releaseResources() }
        await extractor.waitUntilIdle()

        // 抽出役へは直に渡さず、ストアへ登録するだけ(ストアが .collectionsDidChange を出す)。
        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: try makeFolderBook(temporary, named: "book")))
        let collection = try #require(library.collections.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        let revisionBeforeCover = library.collections.revision

        #expect(await eventuallyHere { library.collections.item(withID: item.id)?.coverState == .ready })
        #expect(library.collections.revision != revisionBeforeCover)
    }

    @Test("ファイルブラウザのサムネイルは、コレクションの revision が進むと自分の revision を進めて頼み直させる(E:ファイルブラウザのサムネイル:S9)")
    func theFileBrowserThumbnailProviderFollowsCollectionRevisions() async throws {
        let library = try InMemoryLibrary(label: "pin-provider-revision")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-provider-revision")
        let provider = FileBrowserThumbnailProvider(
            diskCache: FileBrowserThumbnailDiskCache(directory: temporary.file("disk")),
            collectionStore: library.collections, coverStore: library.collectionCovers, layoutStore: library.layouts)
        let before = provider.revision

        let group = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: try makeFolderBook(temporary, named: "book")))
        _ = library.collections.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending])

        #expect(await eventuallyHere { provider.revision != before })
    }

    @Test("サイドパネルの木は、コレクショングループの作成・名前の変更(CollectionStore.$libraries)で作り直す(E:メタデータ生成の行の S9 のサイドパネルの木)")
    func theSidePanelTreeFollowsGroupChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-tree-libraries")
        defer { library.close() }
        let model = SidePanelLibraryTreeModel()
        let inputs = SidePanelLibraryTreeModel.Inputs(
            expandedLibraryIDs: [], expandedCollectionIDs: [], collectionSort: .nameAscending, itemSort: .nameAscending,
            captionStyle: .none, language: Locale(identifier: "en"), rulesHash: "")
        model.attach(to: library.collections, inputs: inputs)
        let before = model.rows.count

        let created = try #require(library.collections.createLibrary(name: "架空のグループ"))
        #expect(await eventuallyHere { model.rows.count == before + 1 })
        library.collections.rename(libraryID: created.id, to: "架空のグループ 2")
        #expect(await eventuallyHere { model.rows.contains { $0.title == "架空のグループ 2" } })
    }

    // MARK: - スマートライブラリの一覧(S1・S8・K13)

    private func makeCatalogRoot(_ label: String, names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in names { try Data().write(to: root.appendingPathComponent(name)) }
        return root
    }

    @Test("スマートライブラリの一覧は、メタデータの revision で組み直し(E:スマートライブラリの一覧:S8・C:U18:E4)、組み直すたびに読書位置を DB から読み直す(S1)。対象フォルダの変化(store.$folders)でも組み直す(E:K13・C:U18:E8)")
    func theSmartLibraryCatalogRebuildsOnMetadataReadingAndFolderChanges() async throws {
        let library = try InMemoryLibrary(label: "pin-catalog-rebuild")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = try makeCatalogRoot("pin-catalog-a", names: ["[架空工房] 月の庭 1.zip"])
        defer { try? FileManager.default.removeItem(at: root) }
        let second = try makeCatalogRoot("pin-catalog-b", names: ["星の本.pdf"])
        defer { try? FileManager.default.removeItem(at: second) }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          readingStates: library.readingStates)
        catalog.activate()
        defer { catalog.deactivate() }
        #expect(await eventuallyHere(timeout: .seconds(60)) { catalog.hasLoaded && catalog.books.count == 1 })
        let bookID = try #require(catalog.books.first?.id)
        #expect(catalog.books.first?.lastRead == nil)

        // メタデータを書く → revision → 組み直し。
        _ = library.metadata.upsert(bookID: bookID, author: "架空の作者", title: "書いた題", series: "", seriesIndex: "")
        #expect(await eventuallyHere(timeout: .seconds(60)) { catalog.books.first?.metadata.title == "書いた題" })

        // 読書位置を書いてからメタデータを消す(→ 組み直し)。組み直しは読書位置を DB から読む。
        let state = BookReadingState(bookID: bookID, lastPageIndex: 1)
        library.context.insert(state)
        try library.context.save()
        library.metadata.delete(forBookID: bookID)
        #expect(await eventuallyHere(timeout: .seconds(60)) { catalog.books.first?.lastRead != nil })

        // 対象フォルダを足す → 組み直し。
        store.addFolder(second)
        #expect(await eventuallyHere(timeout: .seconds(60)) { catalog.books.count == 2 })
    }

    // MARK: - 本の題名・ホームメニュー・設定と履歴の知らせ

    @Test("本の題名は、メタデータの削除・読み込み(revision)と規則の変化(規則の中身の hash)で、次に読んだときに作り直す(C:U20 の E4・E8・C4)")
    func bookTitlesFollowMetadataAndRules() async throws {
        let library = try InMemoryLibrary(label: "pin-titles")
        defer { library.close() }
        let bookID = "/nonexistent/pin-titles/[架空工房] 月の庭 1.zip"
        let resolver = BookTitleResolver(metadataStore: library.metadata, rulesStore: library.metadataRules)
        let parsed = resolver.title(forBookID: bookID)

        _ = library.metadata.upsert(bookID: bookID, author: "", title: "書いた題", series: "", seriesIndex: "")
        #expect(resolver.title(forBookID: bookID) == "書いた題")
        library.metadata.delete(forBookID: bookID)
        #expect(resolver.title(forBookID: bookID) == parsed)
        await library.apply(
            QooLibraryExportFile(metadata: [ExportedBookMetadataEntry(
                bookID: bookID, author: "", title: "読み込んだ題", series: "", seriesIndex: "")]),
            policies: .all(.merge))
        #expect(resolver.title(forBookID: bookID) == "読み込んだ題")

        let tokenBefore = resolver.stateToken
        _ = library.metadataRules.update { $0.setPolicy("ownSeries", for: "compilations") }
        #expect(resolver.stateToken != tokenBefore)
    }

    @Test("ホームメニューの写しは、ほかの所の削除・読み込みでコレクションが変わったときに作り直し、本の付け替え(名前・所属が同じ)では作り直さない(C:U22 の E4・E5・E8)")
    func theHomeMenuDirectoryFollowsDeletionsAndImportsButNotRelocations() async throws {
        let library = try InMemoryLibrary(label: "pin-home-menu")
        defer { library.close() }
        let temporary = try TemporaryDirectory("pin-home-menu")
        let store = HomeMenuDirectoryStore(collectionStore: library.collections)
        var publishCount = 0
        let subscription = store.objectWillChange.sink { publishCount += 1 }
        defer { subscription.cancel() }
        let group = try #require(library.collections.libraries.first)
        let first = try makeFolderBook(temporary, named: "book-a")
        let firstItem = try #require(CollectionStore.makePendingItem(for: first))
        let second = try makeFolderBook(temporary, named: "book-b")
        let secondItem = try #require(CollectionStore.makePendingItem(for: second))
        let kept = try #require(library.collections.createCollection(name: "Shelf A", inLibraryID: group.id, items: [firstItem]))
        let erased = try #require(library.collections.createCollection(name: "Shelf B", inLibraryID: group.id, items: [secondItem]))
        #expect(await eventuallyHere { store.directory.libraries.first?.collections.count == 2 })

        // 付け替え(本のパスが変わるだけ)では作り直さない。
        let countBeforeRelocation = publishCount
        let relocator = BookRecordRelocator(bookSavedData: library.savedData)
        let moved = temporary.file("book-a-moved")
        try FileManager.default.moveItem(at: first, to: moved)
        await relocator.apply(FileSystemChange(relocations: [.init(from: first, to: moved)])).value
        #expect(library.collections.items(inCollectionID: kept.id).map(\.bookID) == [moved.path])
        // 待ち: 起きないこと(付け替えで写しが作り直されないのを確かめる間)
        try await Task.sleep(for: .milliseconds(100))
        #expect(publishCount == countBeforeRelocation)

        // ほかの所が消す。
        library.collections.delete(collectionID: erased.id)
        #expect(await eventuallyHere { store.directory.libraries.first?.collections.map(\.name) == ["Shelf A"] })
        // 読み込みが足す。
        let imported = try makeFolderBook(temporary, named: "book-c")
        await library.apply(QooLibraryExportFile(libraries: [ExportedLibrary(
            name: group.name, collections: [ExportedCollection(
                name: "Shelf C", createdAt: Date(), books: [ExportedCollectionBook(bookID: imported.path, title: "c", addedAt: Date())])]
        )]), policies: .all(.merge))
        #expect(await eventuallyHere { store.directory.libraries.first?.collections.map(\.name) == ["Shelf A", "Shelf C"] })
    }

    @Test("環境設定と履歴の持ち主は、書いたその場で publish する(C:U26 の C4・C:U27 の C4)")
    func settingsAndHistoryPublishOnWrite() async throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let preferences = AppPreferences(defaults: suite.defaults)
        var preferenceChanges = 0
        let preferenceSubscription = preferences.objectWillChange.sink { preferenceChanges += 1 }
        defer { preferenceSubscription.cancel() }
        preferences.hideToolbar.toggle()
        #expect(preferenceChanges >= 1)

        let temporary = try TemporaryDirectory("pin-history-publish")
        let book = try makeFolderBook(temporary, named: "book")
        let recentFiles = RecentFilesStore(defaults: suite.defaults)
        var historyChanges = 0
        let historySubscription = recentFiles.$entries.dropFirst().sink { _ in historyChanges += 1 }
        defer { historySubscription.cancel() }
        await recentFiles.recordInBackground(url: book).value
        #expect(await eventuallyHere { historyChanges >= 1 })
        #expect(recentFiles.entries.count == 1)
    }

    @Test("スマートライブラリの組み直しが探す仕事の待ちの間に重なっても、後の組み直しが前を取り消して待ち、探す仕事は取り消されずに最後まで使われる(C:U18 の C3)")
    func overlappingCatalogRebuildsShareTheScan() async throws {
        let library = try InMemoryLibrary(label: "pin-catalog-overlap")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = try makeCatalogRoot("pin-catalog-overlap", names: ["[架空工房] 月の庭 1.zip", "星の本.pdf"])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          readingStates: library.readingStates)
        defer { catalog.deactivate() }

        // 最初の組み直しの、探す仕事の I/O で止める。
        let gate = WaitGate(holding: Set(0..<50))
        WaitGate.$current.withValue(gate) { catalog.activate() }
        #expect(await eventuallyHere(timeout: .seconds(60)) { gate.heldCount >= 1 })
        // 止めている間に組み直しを頼む(メタデータの revision)。
        let bookID = root.appendingPathComponent("星の本.pdf").path
        _ = library.metadata.upsert(bookID: bookID, author: "", title: "重なった間に書いた題", series: "", seriesIndex: "")
        gate.release()

        #expect(await eventuallyHere(timeout: .seconds(60)) {
            catalog.hasLoaded && catalog.books.count == 2
                && catalog.books.contains { $0.metadata.title == "重なった間に書いた題" }
        })
    }

    // MARK: - AppStores の受け口(K10・K11・K13)

    @Test("見つからない設定の一覧は、よく使う項目・自動リネームの規則・スマートライブラリの対象の変化(@Published)を受けて作り直す(E の K10・K11・K13 の AppStores)。母体の記録は対象フォルダの変化で外したフォルダの本を落とす(K13)")
    func appStoresFollowFolderSettingChanges() async throws {
        let harness = try AppStoresHarness(label: "pin-appstores-settings") { $0.startsMetadataGeneration = true }
        defer { harness.close() }
        let stores = harness.stores
        let smart = try harness.temporary.directory("smart")
        let favorite = try harness.temporary.directory("favorite")
        let renameTarget = try harness.temporary.directory("rename-target")
        stores.smartLibraryStore.addFolder(path: smart.path)
        stores.favoriteLocations.add(path: favorite.path)
        var rule = try #require(stores.autoRenameStore.addRule())
        rule.find = "x"
        stores.autoRenameStore.update(rule: rule)
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: renameTarget.path), toRule: rule.id))
        await stores.registerFolderSettingsIfNeeded()
        for folder in [smart, favorite, renameTarget] { try FileManager.default.removeItem(at: folder) }
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        stores.missingFolderSettings.refresh()
        #expect(Set(stores.missingFolderSettings.entries.map(\.kind)).isSuperset(of: [.smartLibrary, .favorite]))
        #expect(stores.missingFolderSettings.isMissing(renameTarget.path))

        // 母体の記録: 対象フォルダの本を記録しておく。
        stores.metadataCorpusStore.recordSmartLibraryScan(roots: [smart.path], bookIDs: [smart.appendingPathComponent("a.zip").path], isTruncated: false)
        #expect(!stores.metadataCorpusStore.smartLibraryBookIDs.isEmpty)

        // 持ち主のストアを書き換えるだけ(refresh は呼ばない)。
        if let item = stores.favoriteLocations.items.first { stores.favoriteLocations.remove(id: item.id) }
        stores.autoRenameStore.removeTarget(path: renameTarget.path, fromRule: rule.id)
        if let folder = stores.smartLibraryStore.folders.first { stores.smartLibraryStore.removeFolder(id: folder.id) }

        #expect(await eventuallyHere { stores.missingFolderSettings.entries.isEmpty })
        #expect(await eventuallyHere { stores.metadataCorpusStore.smartLibraryBookIDs.isEmpty })
    }
}
