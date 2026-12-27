import Combine
import Foundation
import QooMetaKit
import SwiftData
import Testing

@testable import qooViewer

/// アプリ全体の入れ物(App/AppStores.swift)の**配線**。部品(BookRecordRelocator・FavoriteLocationStore.relocate …)は
/// それぞれのテストが確かめている。ここで見るのは、AppStores がそれらを正しくつないでいるか ―― 2026-10-11 まではテストホストの
/// 中で配線ごと外していたので、一度も確かめられていなかった。組み立ては `AppStoresHarness`(このテストの置き場所と知らせの箱)。
@MainActor
struct AppStoresWiringTests {
    private func makeBookFolder(at url: URL) throws {
        try FixtureFolder.make(at: url, pages: [.init("001.jpg", number: 1)])
    }

    // MARK: - アプリの値

    @Test("テストホストとして起動したアプリの選択は、共有の状態に触る配線をすべて外している")
    func liveDependenciesUnderTestsStayOffSharedState() {
        let live = AppStores.Dependencies.live()
        #expect(live.changeCenter == nil)
        #expect(live.runsLaunchSweeps == false)
        #expect(live.startsMetadataGeneration == false)
        #expect(live.startsBackgroundServices == false)
        #expect(live.metadataDraftStore == nil)
        #expect(live.metadataCorpus == nil)
        #expect(live.smartLibraryCatalog == nil)
        #expect(live.secretFolderDefaults == nil)
        // 規則は使い捨ての場所(利用者の settings.json ではない)。
        #expect(live.metadataRules?.folder.url.path.hasPrefix(FileManager.default.temporaryDirectory.path) == true)
    }

    // MARK: - アプリ自身がファイルを動かした知らせ

    @Test("ファイルの変化の知らせは、保存データ・よく使う項目・シークレットフォルダ・スマートライブラリの対象へ届く")
    func fileSystemChangeReachesEveryConsumer() async throws {
        let harness = try AppStoresHarness(label: "wiring-change")
        defer { harness.close() }
        let stores = harness.stores
        // パスは在るうちに standardizedFileURL で整えた綴りで扱う(ストアが覚える形。サンドボックスの外の CI では一時フォルダの
        // `/private/var/…` が `/var/…` になり、綴りの違う知らせは付け替えに当たらない)。
        let shelf = try harness.temporary.directory("shelf").standardizedFileURL
        let book = shelf.appendingPathComponent("book-a", isDirectory: true)
        try makeBookFolder(at: book)

        #expect(stores.bookmarkStore.addBookmark(
            bookID: book.path, pageIndex: 0, name: "p1", fileNodeIdentifier: FileNodeIdentifier.current(for: book)
        ))
        _ = stores.metadataStore.upsert(bookID: book.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(book))
        stores.favoriteLocations.add(shelf)
        stores.secretFolderStore.add(shelf)
        _ = stores.smartLibraryStore.addFolder(shelf)

        let renamed = harness.temporary.file("shelf-renamed")
        try FileManager.default.moveItem(at: shelf, to: renamed)
        let to = renamed.standardizedFileURL
        let newBookPath = to.appendingPathComponent("book-a").path
        await harness.report(FileSystemChange(relocations: [.init(from: shelf, to: to)]))
        await stores.lastFileSystemChangeHandling?.value

        #expect(stores.bookmarkStore.bookmarks(forBookID: newBookPath).count == 1)
        #expect(stores.bookmarkStore.bookmarks(forBookID: book.path).isEmpty)
        #expect(stores.metadataStore.metadata(forBookID: newBookPath)?.author == "A")
        #expect(stores.favoriteLocations.items.map(\.path) == [to.path])
        #expect(stores.secretFolderStore.folders.map(PlaceKey.trimmingTrailingSlashes) == [PlaceKey.trimmingTrailingSlashes(to.path)])
        #expect(stores.smartLibraryStore.folders.map(\.path) == [to.path])
    }

    @Test("アプリの外で動いたのを見つけた知らせ(FoundMoves)は、フォルダの設定と本の保存データを同じ組で付け替え、同じ本は 1 度だけ試す")
    func foundMovesReachSettingsAndBooks() async throws {
        let harness = try AppStoresHarness(label: "wiring-found-moves")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf").standardizedFileURL
        let book = shelf.appendingPathComponent("book-a", isDirectory: true)
        try makeBookFolder(at: book)
        _ = stores.metadataStore.upsert(bookID: book.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(book))
        stores.secretFolderStore.add(shelf)
        _ = stores.smartLibraryStore.addFolder(shelf)
        stores.favoriteLocations.add(shelf)
        let renamed = harness.temporary.file("shelf-renamed")
        stores.favoriteLocations.add(renamed)  // 移った先が登録済みなら 1 行にまとまる
        stores.autoRenameStore.exclude(path: PlaceKey.spelling(of: shelf) + "/01.jpg")
        let rule = try #require(stores.autoRenameStore.addRule())
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: PlaceKey.spelling(of: shelf)), toRule: rule.id))
        #expect(await stores.folderAccess.add(url: shelf))

        try FileManager.default.moveItem(at: shelf, to: renamed)
        let to = renamed.standardizedFileURL
        let outcome = stores.foundMoves.report([.init(from: shelf, to: to)])
        await outcome.done?.value

        #expect(outcome.accepted == [shelf.path])
        #expect(stores.metadataStore.metadata(forBookID: to.appendingPathComponent("book-a").path)?.author == "A")
        #expect(stores.secretFolderStore.folders.map(PlaceKey.trimmingTrailingSlashes) == [PlaceKey.trimmingTrailingSlashes(to.path)])
        #expect(stores.smartLibraryStore.folders.map(\.path) == [to.path])
        // よく使う項目・除外・フォルダのアクセス権も同じ並び(relocateSettings)。自動リネームの対象は「移動の提案」で利用者が決める。
        #expect(stores.favoriteLocations.contains(to) && stores.favoriteLocations.items.count == 1)
        #expect(stores.autoRenameStore.excludedPaths == [PlaceKey.spelling(of: to) + "/01.jpg"])
        #expect(stores.autoRenameStore.rules[0].targets.map(\.path) == [PlaceKey.spelling(of: shelf)])
        #expect(stores.autoRenameStore.rules[0].targets.map(\.state) == [.disabledMissing])
        #expect(await eventuallyHere { stores.folderAccess.isPathCovered(to) && !stores.folderAccess.isPathCovered(shelf) })
        // 同じ組をもう一度知らせても、本の付け替えは試さない(この起動の間に 1 度だけ)。
        #expect(stores.foundMoves.report([.init(from: shelf, to: to)]).accepted.isEmpty)
    }

    @Test("よく使う項目だけに登録したフォルダも、アプリの外で名前が変わったら控えから見つけて付いていく")
    func aFavoriteFollowsAnOutsideRename() async throws {
        let harness = try AppStoresHarness(label: "wiring-favorite-moved") { $0.runsLaunchSweeps = true }  // 控えはこのときだけ作る
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("favorite").standardizedFileURL
        let id = stores.favoriteLocations.add(folder).id
        await stores.followFolderSettingsMovedOutsideTheApp()  // 控えを作る
        let renamed = harness.temporary.file("favorite-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(stores.favoriteLocations.items.map(\.id) == [id])
        #expect(stores.favoriteLocations.contains(renamed))
    }

    @Test("よく使う項目が外の移動に付いていっても、自動リネームの対象は移った先を追う手がかりを元の場所に残す")
    func outsideMovesKeepTheRuleTargetsBookmark() async throws {
        let harness = try AppStoresHarness(label: "wiring-target-left") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("favorite").standardizedFileURL
        let path = PlaceKey.spelling(of: folder)
        stores.favoriteLocations.add(folder)
        let enabled = try #require(stores.autoRenameStore.addRule()), disabled = try #require(stores.autoRenameStore.addRule())
        for rule in [enabled, disabled] {
            #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: path), anchors: .probe(folder), toRule: rule.id))
        }
        stores.autoRenameStore.setTarget(id: stores.autoRenameStore.rules[1].targets[0].id, inRule: disabled.id, enabled: false)
        await stores.followFolderSettingsMovedOutsideTheApp()
        let bookmark = try #require(stores.metadataStore.records.anchorsNow(for: [path])[path]?.bookmarkData)

        let renamed = harness.temporary.file("favorite-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)
        await stores.followFolderSettingsMovedOutsideTheApp()

        #expect(stores.favoriteLocations.contains(renamed))
        #expect(stores.autoRenameStore.rules.map { $0.targets[0].path } == [path, path])
        #expect(stores.autoRenameStore.rules.map { $0.targets[0].state } == [.disabledMissing, .disabledByUser])
        #expect(stores.metadataStore.records.anchorsNow(for: [path])[path]?.bookmarkData == bookmark)
    }

    @Test("元の場所に同じ名前のフォルダを作って登録し直しても、残した手がかりで前の移動先へ付け替えない")
    func aNewFolderAtTheOldPlaceIsNotMistakenForTheMovedOne() async throws {
        let harness = try AppStoresHarness(label: "wiring-reused-name") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("favorite").standardizedFileURL
        let rule = try #require(stores.autoRenameStore.addRule())
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: PlaceKey.spelling(of: folder)), anchors: .probe(folder), toRule: rule.id))
        stores.favoriteLocations.add(folder)
        await stores.followFolderSettingsMovedOutsideTheApp()
        let renamed = harness.temporary.file("favorite-old")
        try FileManager.default.moveItem(at: folder, to: renamed)
        await stores.followFolderSettingsMovedOutsideTheApp()

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        stores.favoriteLocations.add(folder)
        for _ in 0..<3 { await stores.followFolderSettingsMovedOutsideTheApp() }
        #expect(stores.favoriteLocations.items.count == 2)
        #expect(stores.favoriteLocations.contains(folder) && stores.favoriteLocations.contains(renamed))
    }

    @Test("大文字小文字だけの名前の変更にも付いていく")
    func aFavoriteFollowsACaseOnlyRename() async throws {
        let harness = try AppStoresHarness(label: "wiring-case-rename") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("favorite").standardizedFileURL
        stores.favoriteLocations.add(folder)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(rename(folder.path, harness.temporary.file("Favorite").path) == 0)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(stores.favoriteLocations.items.map(\.url.lastPathComponent) == ["Favorite"])
    }

    @Test("記号リンクを通る場所のよく使う項目は、動いていなければ書き換えない。動いたら付いていく")
    func aFavoriteThroughALinkStaysUntilItMoves() async throws {
        let harness = try AppStoresHarness(label: "wiring-favorite-link") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let real = try harness.temporary.directory("real/sub").standardizedFileURL
        let link = harness.temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real.deletingLastPathComponent())
        let viaLink = link.appendingPathComponent("sub", isDirectory: true)
        let path = stores.favoriteLocations.add(viaLink).path
        await stores.followFolderSettingsMovedOutsideTheApp()
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(stores.favoriteLocations.items.map(\.path) == [path])

        let renamed = harness.temporary.file("real/renamed")
        try FileManager.default.moveItem(at: real, to: renamed)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(stores.favoriteLocations.contains(renamed) && stores.favoriteLocations.items.count == 1)
    }

    @Test("知らせの箱を渡さなければ購読しない(テストホストとして起動したアプリの形)")
    func withoutChangeCenterNothingFollows() async throws {
        let unsubscribedCenter = FileSystemChangeCenter()
        let harness = try AppStoresHarness(label: "wiring-unsubscribed") { $0.changeCenter = nil }
        defer { harness.close() }
        let folder = try harness.temporary.directory("favorite").standardizedFileURL
        harness.stores.favoriteLocations.add(folder)

        let renamed = harness.temporary.file("favorite-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)
        let to = renamed.standardizedFileURL
        // 箱は誰も購読していない(ハーネスの箱にも、別の箱にも入れてみる)。
        await harness.report(FileSystemChange(relocations: [.init(from: folder, to: to)]))
        unsubscribedCenter.report(FileSystemChange(relocations: [.init(from: folder, to: to)]))

        #expect(harness.stores.lastFileSystemChangeHandling == nil)
        #expect(harness.stores.favoriteLocations.items.map(\.path) == [folder.path])
    }

    @Test("自動リネームのファイル操作の知らせも、渡した箱を通って保存データへ届く")
    func fileOperationsReportThroughTheSameCenter() async throws {
        let harness = try AppStoresHarness(label: "wiring-file-ops")
        defer { harness.close() }
        let stores = harness.stores
        let book = harness.temporary.file("book-a")
        try makeBookFolder(at: book)
        #expect(stores.bookmarkStore.addBookmark(
            bookID: book.path, pageIndex: 0, name: "p1", fileNodeIdentifier: FileNodeIdentifier.current(for: book)
        ))

        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        let renamed = try await harness.fileOperations.rename(book, to: "book-b").renamed
        #expect(await delivered.wait())
        await stores.lastFileSystemChangeHandling?.value

        #expect(stores.bookmarkStore.bookmarks(forBookID: renamed.path).count == 1)
        #expect(stores.bookmarkStore.bookmarks(forBookID: book.path).isEmpty)
    }

    // MARK: - 機能の ON/OFF

    @Test("「ライブラリを有効にする」の切り替えは、ライブラリのためだけの仕事へ伝わる")
    func libraryFeatureToggleReachesLibraryWork() async throws {
        let harness = try AppStoresHarness(label: "wiring-library-toggle")
        defer { harness.close() }
        let stores = harness.stores
        #expect(stores.collectionStore.isLibraryFeatureEnabled)
        #expect(stores.collectionCoverExtractor.isLibraryFeatureEnabled)
        #expect(stores.collectionAutoFolderScanner.isLibraryFeatureEnabled)

        stores.preferences.libraryFeatureEnabled = false
        #expect(stores.collectionStore.isLibraryFeatureEnabled == false)
        #expect(stores.collectionCoverExtractor.isLibraryFeatureEnabled == false)
        #expect(stores.collectionAutoFolderScanner.isLibraryFeatureEnabled == false)

        stores.preferences.libraryFeatureEnabled = true
        #expect(stores.collectionStore.isLibraryFeatureEnabled)
        #expect(stores.collectionCoverExtractor.isLibraryFeatureEnabled)
        #expect(stores.collectionAutoFolderScanner.isLibraryFeatureEnabled)
    }

    @Test("ライブラリ機能を OFF にして作ると、ライブラリの仕事は起動の時点から止まっている")
    func libraryWorkStartsStoppedWhenTheFeatureIsOff() throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        AppPreferences(defaults: suite.defaults).libraryFeatureEnabled = false
        let harness = try AppStoresHarness(label: "wiring-library-off") { $0.defaults = suite.defaults }
        defer { harness.close() }
        #expect(harness.stores.collectionStore.isLibraryFeatureEnabled == false)
        #expect(harness.stores.collectionCoverExtractor.isLibraryFeatureEnabled == false)
        #expect(harness.stores.collectionAutoFolderScanner.isLibraryFeatureEnabled == false)
    }

    // MARK: - メタデータ生成の母体

    @Test("メタデータ生成を始めると、コレクションの本が母体へ記録される(シークレットフォルダの本は除く)")
    func metadataGenerationRecordsCollectionBooks() async throws {
        let harness = try AppStoresHarness(label: "wiring-corpus") { $0.startsMetadataGeneration = true }
        defer { harness.close() }
        let stores = harness.stores
        let visible = harness.temporary.file("visible")
        let secretRoot = try harness.temporary.directory("secret")
        let hidden = secretRoot.appendingPathComponent("hidden", isDirectory: true)
        try makeBookFolder(at: visible)
        try makeBookFolder(at: hidden)
        let previousAppWide = MetadataGenerator.appWide

        let library = try #require(stores.collectionStore.libraries.first)
        let pending = [visible, hidden].compactMap { CollectionStore.makePendingItem(for: $0) }
        #expect(pending.count == 2)
        _ = try #require(stores.collectionStore.createCollection(name: "Series", in: library, items: pending))
        stores.secretFolderStore.add(secretRoot)

        #expect(await eventually { @MainActor in stores.metadataCorpusStore.collectionBookIDs == [visible.path] })
        // アプリで 1 つの生成役は差し替えない(isAppWide: false)。
        #expect(MetadataGenerator.appWide === previousAppWide)
    }

    // MARK: - 起動の下ごしらえ

    /// 起動の下ごしらえの順(AppStores の `launchPreparation`: corpus.json の移し替え → 下書きの移し替え → 名前の読みだけの行の
    /// 片付け)。片付けは母体の記録を読むので、corpus.json を移す前に片付けると、母体にある本の読みだけの行まで消える。
    @Test("起動の下ごしらえは corpus.json と下書きを移してから読みだけの行を片付ける(母体にある本の行は残る)")
    func launchPreparationMigratesBeforePruning() async throws {
        let temporary = try TemporaryDirectory("wiring-launch-order")
        let kept = temporary.file("books/kept.cbz").path
        let dropped = temporary.file("books/dropped.cbz").path
        let drafted = temporary.file("books/drafted.cbz").path
        let corpusFolder = DocumentFolder(testRoot: temporary.file("corpus"))
        try corpusFolder.write(
            Data(#"{"version":1,"collectionBookIDs":["\#(kept)"],"smartLibrary":{}}"#.utf8), as: "corpus.json")
        let draftsFolder = DocumentFolder(testRoot: temporary.file("drafts"))
        let draft = MetadataDraftStore.Draft(
            confirmation: .notInSeries(fields: ConfirmedFields([.title: ["架空の題"]])), preset: nil)
        try draftsFolder.write(try JSONEncoder().encode([drafted: draft]), as: "drafts.json")

        let harness = try AppStoresHarness(label: "wiring-launch-order") {
            $0.runsLaunchSweeps = true
            $0.metadataCorpus = DocumentRef(folder: corpusFolder, name: "corpus.json")
            $0.metadataDraftStore = MetadataDraftStore(document: DocumentRef(folder: draftsFolder, name: "drafts.json"))
        }
        defer { harness.close() }
        let stores = harness.stores
        // 下ごしらえは規則を読み終えるのを待ってから走る。ここまでは同じメインの周回の中なので、先に読みだけの行を置ける。
        let parsedOnly = BookMetadataRowState(isLocked: false)
        stores.metadataStore.upsertAll([
            .init(bookID: kept, values: BookMetadataValues(title: "残る"), state: parsedOnly),
            .init(bookID: dropped, values: BookMetadataValues(title: "消える"), state: parsedOnly),
        ])

        await stores.launchPreparation?.value

        #expect(!corpusFolder.exists("corpus.json"))
        #expect(!draftsFolder.exists("drafts.json"))
        #expect(stores.metadataCorpusStore.collectionBookIDs == [kept])
        #expect(stores.metadataStore.record(forBookID: kept) != nil, "母体にある本の読みだけの行は残る")
        #expect(stores.metadataStore.record(forBookID: dropped) == nil, "ほかに覚えている理由の無い読みだけの行は消える")
        #expect(stores.metadataStore.record(forBookID: drafted) != nil, "下書きは行へ移り、片付けで消えない")
    }

    // MARK: - 在るかの確かめ

    @Test("在るかの確かめは、記録どおりの場所にあるかを本ごとに答える")
    func probeExistenceReturnsBooksAtTheirRecordedPaths() async throws {
        let harness = try AppStoresHarness(label: "wiring-probe")
        defer { harness.close() }
        let stores = harness.stores
        let present = harness.temporary.file("present")
        try makeBookFolder(at: present)
        let missing = harness.temporary.file("missing")
        let probes = BookExistenceProbe.make(
            bookIDs: [present, missing].map(\.path), records: stores.metadataStore.records, folderAccess: stores.folderAccess)
        let existing = await AppStores.probeExistence(probes)
        #expect(existing == [present.path: true, missing.path: false])
    }
}
