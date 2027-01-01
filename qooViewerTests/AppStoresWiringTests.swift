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

    @Test("どのストアも、メニューバーを作り直す一覧に入れるか、入れないと決めてあるかのどちらか(足したストアの並べ忘れを見つける)")
    func everyStoreIsListedOrExcluded() throws {
        let harness = try AppStoresHarness(label: "wiring-publishers")
        defer { harness.close() }
        let listed = Set(harness.stores.allObjectWillChangePublishers.map(ObjectIdentifier.init))
        var unlisted: Set<String> = []
        for child in Mirror(reflecting: harness.stores).children {
            guard let label = child.label, let store = child.value as? any ObservableObject else { continue }
            let publisher = store.objectWillChange as any Publisher
            if (publisher as? ObservableObjectPublisher).map({ listed.contains(ObjectIdentifier($0)) }) != true { unlisted.insert(label) }
        }
        // メニューバーが読まないもの(理由は AppStores の各宣言のコメント)。
        #expect(unlisted == [
            "resourceSampler", "secretFolderStore", "collectionStore", "collectionCoverExtractor", "collectionAutoFolderScanner",
            "favoriteLocations", "smartLibraryStore", "smartLibraryCatalog", "fileBrowserThumbnails", "networkServers",
            "autoRenameStore", "autoRenameLog", "autoRenameService",
        ])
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
        // よく使う項目・除外・フォルダのアクセス権も同じ並び(relocateSettings)。自動リネームの対象も付いていく。
        #expect(stores.favoriteLocations.contains(to) && stores.favoriteLocations.items.count == 1)
        #expect(stores.autoRenameStore.excludedPaths == [PlaceKey.spelling(of: to) + "/01.jpg"])
        #expect(stores.autoRenameStore.rules[0].targets.map(\.path) == [PlaceKey.spelling(of: to)])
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

    @Test("アプリの外で動いたフォルダには、自動リネームの対象も付いていく。確認し直し、見つからなくなっていたものは前の状態に戻る", arguments: ["Comics", "Renamed"])
    func ruleTargetsFollowOutsideMoves(newName: String) async throws {
        let harness = try AppStoresHarness(label: "wiring-targets") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let store = stores.autoRenameStore
        let folder = try harness.temporary.directory("comics").standardizedFileURL
        stores.favoriteLocations.add(folder)
        for _ in 0..<3 {
            let rule = try #require(store.addRule())
            #expect(store.add(target: AutoRenameTarget(path: PlaceKey.spelling(of: folder)), anchors: .probe(folder), toRule: rule.id))
        }
        let ids = store.rules.map { $0.targets[0].id }
        store.confirm(targetIDs: Set(ids))
        store.setTarget(id: ids[1], inRule: store.rules[1].id, enabled: false)
        store.markMissing(targetIDs: [ids[2]])
        await stores.followFolderSettingsMovedOutsideTheApp()

        #expect(rename(folder.path, harness.temporary.file(newName).path) == 0)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(store.rules.map { ($0.targets[0].path as NSString).lastPathComponent } == [newName, newName, newName])
        #expect(store.rules.map { $0.targets[0].state } == [.enabled, .disabledByUser, .enabled])
        #expect(store.rules.allSatisfy { $0.targets[0].confirmedSignature == nil })
    }

    @Test("同じ規則の対象の番号を振り直しても(2 → 3、1 → 2)、すべて付いていく")
    func renumberedRuleTargetsAllFollow() async throws {
        let harness = try AppStoresHarness(label: "wiring-renumbered") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let store = harness.stores.autoRenameStore
        let rule = try #require(store.addRule())
        let places = (1...3).map { harness.temporary.file("\($0)") }
        for place in places.prefix(2) {
            store.add(target: AutoRenameTarget(path: PlaceKey.spelling(of: place)), anchors: BookRowAnchors(), toRule: rule.id)
        }
        harness.stores.receiveFoundMoves([.init(from: places[0], to: places[1]), .init(from: places[1], to: places[2])])
        #expect(store.rules[0].targets.map { ($0.path as NSString).lastPathComponent } == ["2", "3"])
    }

    /// 番号の振り直し(2 → 3、1 → 2)が 1 回の知らせで届く 2 つの形: アプリの中(起きた順)と、アプリの外で見つけた(同時の写し)。
    @Test("番号の振り直しで、フォルダの手がかり(ブックマーク)が別のフォルダのものと入れ替わらない", arguments: [false, true])
    func renumberingMovesEachRecordOnce(foundOutside: Bool) async throws {
        let harness = try AppStoresHarness(label: "wiring-records-once")
        defer { harness.close() }
        let stores = harness.stores
        let records = stores.metadataStore.records
        let places = try (1...3).map { try harness.temporary.directory("\($0)").standardizedFileURL }
        let rule = try #require(stores.autoRenameStore.addRule())
        let home = try #require(stores.collectionStore.libraries.first)
        // 1 は自動登録フォルダ・自動リネームの対象・本・前回の本、2 は本だけ(フォルダの設定ではない)。
        let collection = try #require(stores.collectionStore.createCollection(name: "Shelf", in: home, items: [], allowsEmpty: true))
        stores.collectionStore.setAutoFolder(await CollectionStore.AutoFolder.canonical(places[0]), for: collection)
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: PlaceKey.spelling(of: places[0])), toRule: rule.id))
        for (index, place) in places.prefix(2).enumerated() {
            let anchors = BookRowAnchors(bookmarkData: Data("\(index + 1)".utf8))
            _ = stores.metadataStore.upsert(
                bookID: place.path, author: "", title: "T\(index + 1)", series: "", seriesIndex: "", anchors: anchors)
            records.register(place.path, anchors: anchors, owner: .metadata)
        }
        harness.defaults.set(places[1].path, forKey: "qooViewer.lastActiveBookPath")
        func bookmark(_ index: Int) -> String? {
            records.anchors(for: [places[index].path])[places[index].path]?.bookmarkData.map { String(decoding: $0, as: UTF8.self) }
        }
        let moves = [
            FileSystemChange.Relocation(from: places[1], to: places[2]), .init(from: places[0], to: places[1]),
        ]
        if foundOutside {
            await stores.receiveFoundMoves(moves).done?.value
        } else {
            await harness.report(FileSystemChange(relocations: moves))
            await stores.lastFileSystemChangeHandling?.value
        }
        #expect(stores.collectionStore.current(collection)?.autoFolderPath == places[1].path)
        #expect([bookmark(0), bookmark(1), bookmark(2)] == [nil, "1", "2"])
        #expect(LastActiveBookStore.recordedPath(defaults: harness.defaults) == places[2].path)
        #expect(stores.metadataStore.metadata(forBookID: places[2].path)?.title == "T2")
    }

    @Test("書き出しの固定の保存先は、アプリの中・外での移動に付いていき、書き出せるまま")
    func theFixedExportFolderFollowsMoves() async throws {
        let harness = try AppStoresHarness(label: "wiring-export-folder") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let records = stores.metadataStore.records
        let shelf = try harness.temporary.directory("shelf").standardizedFileURL
        let exports = try harness.temporary.directory("shelf/exports").standardizedFileURL
        let memory = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.fixedExportFolderBookmark.epub", defaults: harness.defaults)
        await memory.remember(PanelPlace(chosen: exports, seen: shelf), records: records)
        let favorite = stores.favoriteLocations.add(exports).id

        let inApp = harness.temporary.file("shelf-2").standardizedFileURL
        try FileManager.default.moveItem(at: shelf, to: inApp)
        await harness.report(FileSystemChange(relocations: [.init(from: shelf, to: inApp)]))
        await stores.lastFileSystemChangeHandling?.value
        #expect(memory.lastFolderPath() == inApp.path + "/exports")
        #expect(memory.folderPanelStartDirectory()?.path == inApp.path)
        #expect(await memory.lastFolder(records: records) != nil)

        stores.favoriteLocations.remove(id: favorite)
        await stores.followFolderSettingsMovedOutsideTheApp()
        let outside = harness.temporary.file("shelf-3").standardizedFileURL
        try FileManager.default.moveItem(at: inApp, to: outside)
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(memory.lastFolderPath().map { PlaceKey(path: $0) } == PlaceKey(path: outside.path + "/exports"))
        #expect(await memory.lastFolder(records: records) != nil)
    }

    @Test("アプリの外での番号の振り直しでも、開いている本の手がかりは本の保存データと一緒に元の場所に残る")
    func anOpenBookKeepsItsRecordInPlace() async throws {
        let viewers = try ViewerHarness(label: "wiring-open-book")
        defer { viewers.close() }
        let harness = try AppStoresHarness(label: "wiring-open-book-stores")
        defer { harness.close() }
        let stores = harness.stores
        let records = stores.metadataStore.records
        let book = try await viewers.makeBook(named: "2", pageCount: 1)
        _ = await viewers.open(book)
        let place = book.sourceURL, first = viewers.temporary.file("1"), third = viewers.temporary.file("3")
        let anchors = BookRowAnchors(bookmarkData: Data("2".utf8))
        _ = stores.metadataStore.upsert(bookID: book.id, author: "", title: "T", series: "", seriesIndex: "", anchors: anchors)
        records.register(book.id, anchors: anchors, owner: .metadata)
        stores.favoriteLocations.add(first)
        records.register(first.path, anchors: BookRowAnchors(bookmarkData: Data("1".utf8)), owner: .folderSetting)
        await stores.receiveFoundMoves([.init(from: place, to: third), .init(from: first, to: place)]).done?.value
        #expect(stores.metadataStore.metadata(forBookID: book.id)?.title == "T")
        #expect(records.anchors(for: third.path)?.bookmarkData == nil)
    }

    @Test("本として開いて見つけたフォルダの移動にも、同じフォルダのよく使う項目・固定の保存先が付いていく")
    func settingsFollowAMoveFoundByOpeningTheBook() async throws {
        let harness = try AppStoresHarness(label: "wiring-opened-move") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let records = stores.metadataStore.records
        let folder = harness.temporary.file("book").standardizedFileURL
        let moved = harness.temporary.file("moved").standardizedFileURL
        try FixtureFolder.make(at: folder, pages: [.init("p1.png", number: 1)])
        let memory = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.fixedExportFolderBookmark.epub", defaults: harness.defaults)
        await memory.remember(PanelPlace(chosen: folder), records: records)
        stores.favoriteLocations.add(folder)
        let anchors = BookRowAnchors.probe(folder)
        _ = stores.metadataStore.upsert(bookID: folder.path, author: "", title: "T", series: "", seriesIndex: "", anchors: anchors)
        records.register(folder.path, anchors: anchors, owner: .metadata)

        try FileManager.default.moveItem(at: folder, to: moved)
        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        state.preferences = stores.preferences
        state.metadataStore = stores.metadataStore
        state.records = stores.records
        state.collectionStore = stores.collectionStore
        state.opening.open(request: BookOpenRequest(moved))
        await state.opening.openTask?.value
        #expect(stores.metadataStore.metadata(forBookID: moved.path)?.title == "T")
        #expect(stores.favoriteLocations.items.map(\.url.lastPathComponent) == ["moved"])
        #expect(memory.lastFolderPath() == moved.path)
        #expect(await memory.lastFolder(records: records) != nil)
    }

    @Test("起動時に出す「最後に表示したフォルダ」と環境設定の表示も、フォルダの移動に付いていく")
    func theLastShownFolderAndTheSettingsPageFollowMoves() async throws {
        let harness = try AppStoresHarness(label: "wiring-last-shown")
        defer { harness.close() }
        let key = "qooViewer.fileBrowser.lastFolderPath"
        let folder = harness.temporary.file("shelf"), moved = harness.temporary.file("moved")
        var redraws = 0
        let subscription = harness.stores.preferences.objectWillChange.sink { redraws += 1 }
        defer { subscription.cancel() }
        let change = FileSystemChange(relocations: [.init(from: folder, to: moved)])
        harness.defaults.set(folder.path + "/inner", forKey: key)
        await harness.report(change)
        #expect(harness.defaults.value(forKey: key) as String? == moved.path + "/inner")
        #expect(redraws == 0)
        // コンピュータにいた記録(空文字)は変えない。
        harness.defaults.set("", forKey: key)
        harness.defaults.set(folder.path, forKey: "qooViewer.pref.fixedExportFolderBookmark.epub.path")
        await harness.report(change)
        #expect(harness.defaults.value(forKey: key) as String? == "")
        #expect(redraws > 0)
    }

    @Test("自動リネームの実行ログは、フォルダの移動に付いていく(元の名前に戻せるまま)")
    func theRenameLogFollowsMovedFolders() async throws {
        let harness = try AppStoresHarness(label: "wiring-rename-log")
        defer { harness.close() }
        let folder = harness.temporary.file("shelf"), moved = harness.temporary.file("moved")
        harness.stores.autoRenameLog.append([
            .init(folderPath: PlaceKey.spelling(of: folder) + "/inner", originalName: "a", outcome: .renamed(newName: "b"), ruleNames: []),
            .init(folderPath: "/elsewhere", originalName: "a", outcome: .renamed(newName: "b"), ruleNames: []),
        ])
        await harness.report(FileSystemChange(relocations: [.init(from: folder, to: moved)]))
        #expect(harness.stores.autoRenameLog.entries.map(\.folderPath) == ["/elsewhere", PlaceKey.spelling(of: moved) + "/inner"])
    }

    @Test("付け替えた控えを作り直せない間も元の場所へ戻らず、次の移動には付いていく")
    func aFavoriteStaysWhenItsBookmarkCannotBeRemade() async throws {
        let harness = try AppStoresHarness(label: "wiring-unmade") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("A").standardizedFileURL
        let renamed = harness.temporary.file("B").standardizedFileURL
        stores.favoriteLocations.add(folder)
        await stores.followFolderSettingsMovedOutsideTheApp()
        // 移った先にまだ無い間に知らせが届く = 作り直しは失敗する。元の場所のフォルダは残っている。
        await harness.report(FileSystemChange(relocations: [.init(from: folder, to: renamed)]))
        for _ in 0..<2 { await stores.followFolderSettingsMovedOutsideTheApp() }
        #expect(stores.favoriteLocations.items.map(\.url.lastPathComponent) == ["B"])
        try FileManager.default.moveItem(at: folder, to: harness.temporary.file("C"))
        await stores.followFolderSettingsMovedOutsideTheApp()
        #expect(stores.favoriteLocations.items.map(\.url.lastPathComponent) == ["C"])
    }

    @Test("アプリの中で名前を変えた直後に、元の場所へ同じ名前のフォルダができても、元の場所へ戻らない")
    func aRelocatedFavoriteStaysWhenTheOldNameIsReused() async throws {
        let harness = try AppStoresHarness(label: "wiring-reused-in-app") { $0.runsLaunchSweeps = true }
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("A").standardizedFileURL
        let renamed = harness.temporary.file("B").standardizedFileURL
        stores.favoriteLocations.add(folder)
        await stores.followFolderSettingsMovedOutsideTheApp()
        try FileManager.default.moveItem(at: folder, to: renamed)
        await harness.report(FileSystemChange(relocations: [.init(from: folder, to: renamed)]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for _ in 0..<2 { await stores.followFolderSettingsMovedOutsideTheApp() }
        #expect(stores.favoriteLocations.items.map(\.url.lastPathComponent) == ["B"])
    }

    @Test("元の場所に同じ名前のフォルダを作って登録し直しても、前の移動先と混ざらない")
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
        let probes = await BookExistenceProbe.make(
            bookIDs: [present, missing].map(\.path), records: stores.metadataStore.records, folderAccess: stores.folderAccess)
        let existing = await AppStores.probeExistence(probes)
        #expect(existing == [present.path: true, missing.path: false])
    }
}
