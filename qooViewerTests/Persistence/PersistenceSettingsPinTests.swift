import Combine
import Foundation
import Testing

@testable import qooViewer

/// 設定・控え(仕様の表 A の K の種類)と、機能の操作(表 C-1)の、今のテストに無かったマスを固める(段 0、2026-12-07 ――
/// docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。
@MainActor
struct PersistenceSettingsPinTests {
    @Test("スマートライブラリの対象フォルダ・スマートコレクションを外すと、開き直しても外れたまま(C:U18:E3)")
    func smartLibraryRemovalsPersist() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let store = SmartLibraryStore(defaults: suite.defaults)
        let kept = store.add(SmartShelf(name: "残す棚", conditions: SmartShelfConditions()))
        let removed = store.add(SmartShelf(name: "外す棚", conditions: SmartShelfConditions()))
        let keptFolder = store.addFolder(path: "/nonexistent/pin-smart/kept")
        let removedFolder = store.addFolder(path: "/nonexistent/pin-smart/removed")

        store.removeShelf(id: removed.id)
        store.removeFolder(id: removedFolder.id)

        let reopened = SmartLibraryStore(defaults: suite.defaults)
        #expect(reopened.shelves.map(\.id) == [kept.id])
        #expect(reopened.folders.map(\.id) == [keptFolder.id])
    }

    @Test("よく使う項目・自動リネームの規則と対象を外すと、開き直しても外れたまま(C:U19:E3)")
    func favoriteAndAutoRenameRemovalsPersist() throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let favorites = FavoriteLocationStore(defaults: suite.defaults)
        favorites.add(path: "/nonexistent/pin-favorites/kept")
        favorites.add(path: "/nonexistent/pin-favorites/removed")
        let removedFavorite = try #require(favorites.items.first { $0.path.hasSuffix("removed") })
        favorites.remove(id: removedFavorite.id)
        #expect(FavoriteLocationStore(defaults: suite.defaults).items.map(\.path) == ["/nonexistent/pin-favorites/kept"])

        let rules = AutoRenameStore(defaults: suite.defaults)
        var kept = try #require(rules.addRule())
        kept.find = "x"
        rules.update(rule: kept)
        #expect(rules.add(target: AutoRenameTarget(path: "/nonexistent/pin-rename/kept"), toRule: kept.id))
        #expect(rules.add(target: AutoRenameTarget(path: "/nonexistent/pin-rename/removed"), toRule: kept.id))
        let removedRule = try #require(rules.addRule())
        rules.removeTarget(path: "/nonexistent/pin-rename/removed", fromRule: kept.id)
        rules.removeRule(id: removedRule.id)

        let reopened = AutoRenameStore(defaults: suite.defaults)
        #expect(reopened.rules.map(\.id) == [kept.id])
        #expect(reopened.rule(withID: kept.id)?.targets.map(\.path) == ["/nonexistent/pin-rename/kept"])
    }

    @Test("メタデータ生成は行を消さない: 母体に無い本の行も残る(読みだけの行の掃除は起動時の別の仕事 ―― C:U9:E3)")
    func theGeneratorNeverDeletesRows() async throws {
        let library = try InMemoryLibrary(label: "pin-generator-keeps")
        defer { library.close() }
        let outside = "/nonexistent/pin-generator/[架空工房] 外の本 1.zip"
        library.metadata.registerParsedForTesting(bookID: outside, rules: library.metadataRules.rules)
        library.metadata.upsertAll([.init(bookID: "/nonexistent/pin-generator/locked.zip",
                                          values: BookMetadataValues(title: "ロックした題"), state: .locked)])

        await library.makeMetadataGenerator().update()

        #expect(library.metadata.isRegistered(bookID: outside))
        #expect(library.metadata.isRegistered(bookID: "/nonexistent/pin-generator/locked.zip"))
    }

    // MARK: - 保存データの JSON に入らない控え・画面の状態・印(B:E8 の控え・画面の状態・印と以前の形)

    /// 表 A の K6・K8・K9・K12・K15・K16(控え)、K17〜K19・K24(画面の状態)、K20〜K23(印と以前の形)の今のキー。
    private static let keysLeftOutOfTheBackup: [String] = [
        // 控え
        "qooViewer.pref.lastCbzExportFolderBookmark", "qooViewer.pref.lastCbzExportFolderBookmark.path",
        "qooViewer.pref.fixedExportFolderBookmark.cbz", "recentBookEntries", "recentBookBookmarks",
        "qooViewer.lastActiveBookPath", "qooViewer.lastActiveBookBookmark", "qooViewer.fileBrowser.autoRename.activityLog",
        "qooViewer.grantedFolderBookmarks", "qooViewer.folderSettingBookmarks",
        // 画面の状態
        "qooViewer.fileBrowser.lastFolderPath", "qooViewer.fileBrowser.bulkRename", "qooViewer.fileBrowser.viewMode",
        "qooViewer.welcome.mode", "qooViewer.welcome.coverSize", "qooViewer.smartLibrary.selectedShelf",
        "qooViewer.smartLibrary.viewMode", "qooViewer.mainWindowFrame",
        // 印と以前の形
        "qooViewer.collections.booksChangedWhileLibraryDisabled", "qooViewer.collections.coverStorageGeneration",
        "qooViewer.metadata.filenameFormats", "qooViewer.store.schemaGeneration", "qooViewer.pendingStoreReset",
        "qooViewer.pendingFullReset",
    ]

    @Test("保存データの JSON の「環境設定」は、控え・画面の状態・印を書き出さず、手で足した JSON から読み込みもしない(B:E8 の控え・画面の状態・印と以前の形)")
    func theSettingsBackupLeavesOutMemosStateAndMarks() {
        let source = TestDefaultsPool.checkout()
        defer { source.release() }
        for key in Self.keysLeftOutOfTheBackup { source.defaults.set("x", forKey: key) }
        source.defaults.set(true, forKey: "qooViewer.pref.pin-backup-included")

        let exported = SettingsBackup.export(from: source.defaults)
        #expect(exported.values.keys.contains("qooViewer.pref.pin-backup-included"))
        for key in Self.keysLeftOutOfTheBackup {
            #expect(exported.values[key] == nil, "書き出した: \(key)")
        }

        let target = TestDefaultsPool.checkout()
        defer { target.release() }
        var handWritten = exported
        for key in Self.keysLeftOutOfTheBackup { handWritten.values[key] = .string("x") }
        _ = SettingsBackup.apply(handWritten, to: target.defaults)
        #expect(target.defaults.bool(forKey: "qooViewer.pref.pin-backup-included"))
        for key in Self.keysLeftOutOfTheBackup {
            #expect(target.defaults.object(forKey: key) == nil, "読み込んだ: \(key)")
        }
    }

    // MARK: - 上限(B:E7 の設定・控え)

    @Test("自動リネームの上限: 規則 20・1 つの規則の対象 20・除外 2,000(古いものから落とす)、実行ログ 500 件(新しい順)(B:E7 の設定・控え)")
    func autoRenameLimits() throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let store = AutoRenameStore(defaults: suite.defaults)
        for _ in 0..<AutoRename.maxRules { #expect(store.addRule() != nil) }
        #expect(AutoRename.maxRules == 20)
        #expect(store.addRule() == nil)
        let rule = try #require(store.rules.first)
        for index in 0..<25 {
            _ = store.add(target: AutoRenameTarget(path: "/nonexistent/pin-limits/t\(index)"), toRule: rule.id)
        }
        #expect(store.rule(withID: rule.id)?.targets.count == 20)
        for index in 0..<2_005 { store.exclude(path: "/nonexistent/pin-limits/e\(index)") }
        #expect(store.excludedPaths.count == 2_000)
        #expect(store.excludedPaths.first == AutoRename.canonicalPath("/nonexistent/pin-limits/e5"))

        let log = AutoRenameActivityLog(defaults: suite.defaults)
        log.append((0..<505).map {
            AutoRenameActivityLog.Entry(folderPath: "/nonexistent/pin-limits", originalName: "n\($0)",
                                        outcome: .renamed(newName: "m\($0)"), ruleNames: [])
        })
        #expect(log.entries.count == 500)
        #expect(log.entries.first?.originalName == "n504")
        #expect(AutoRenameActivityLog(defaults: suite.defaults).entries.count == 500)
    }

    // MARK: - 移動(B:E5 の控え・印と以前の形)

    @Test("アプリの中で名前を変えると、コレクション機能 OFF の間の控え(K20)は付け替わり、自動リネームの実行ログ(K12)は付け替わらない(B:E5 の控え・印と以前の形)")
    func renamesMoveTheDisabledLibraryMemoButNotTheActivityLog() async throws {
        let harness = try AppStoresHarness(label: "pin-k20-k12")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let book = shelf.appendingPathComponent("volume.cbz")
        try Data("x".utf8).write(to: book)
        let bookPath = FileIdentityChecks.canonicalPath(of: book) ?? book.path
        let shelfPath = FileIdentityChecks.canonicalPath(of: shelf) ?? shelf.path
        // 控えに入るのは、OFF の間に表紙の指定が変わった本(レイアウトの行がある)。
        stores.layoutStore.setCoverCropAnchor(forBookID: bookPath, anchors: nil, anchor: .start)
        harness.defaults.set([bookPath], forKey: CollectionCoverExtractor.booksChangedWhileDisabledKey)
        stores.autoRenameLog.append([AutoRenameActivityLog.Entry(
            folderPath: shelfPath, originalName: "volume.cbz", outcome: .renamed(newName: "volume.cbz"), ruleNames: [])])

        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        let renamed = try await harness.fileOperations.rename(shelf, to: "shelf-renamed").renamed
        #expect(await delivered.wait())
        await stores.lastFileSystemChangeHandling?.value

        let newBook = FileIdentityChecks.canonicalPath(of: renamed.appendingPathComponent("volume.cbz"))
        #expect(harness.defaults.stringArray(forKey: CollectionCoverExtractor.booksChangedWhileDisabledKey) == [newBook].compactMap { $0 })
        #expect(stores.autoRenameLog.entries.map(\.folderPath) == [shelfPath])
    }

    // MARK: - 2 つの窓(B:C1 の画面の状態)

    @Test("窓ごとの画面の状態(ホーム・スマートライブラリ・ファイルブラウザ)は、2 つの窓が書くと最後に書いた窓の値が残り、次の窓がそれを引き継ぐ(B:C1 の画面の状態)")
    func perWindowStateKeepsTheLastWriter() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let defaults = suite.defaults

        let homeA = WelcomeLibraryState(defaults: defaults, restoresMode: false)
        let homeB = WelcomeLibraryState(defaults: defaults, restoresMode: false)
        homeA.coverSize = 120
        homeB.coverSize = 200
        #expect(WelcomeLibraryState(defaults: defaults, restoresMode: false).coverSize == 200)

        let smartA = SmartLibraryViewState(defaults: defaults)
        let smartB = SmartLibraryViewState(defaults: defaults)
        smartA.coverSize = 140
        smartB.coverSize = 180
        #expect(SmartLibraryViewState(defaults: defaults).coverSize == 180)

        let browserA = FileBrowserState(defaults: defaults)
        let browserB = FileBrowserState(defaults: defaults)
        browserB.showsHiddenFiles = !browserA.showsHiddenFiles
        let lastWritten = browserB.showsHiddenFiles
        #expect(FileBrowserState(defaults: defaults).showsHiddenFiles == lastWritten)
    }

    // MARK: - 起動時: 以前のキー(B:E13 の画面の状態)

    @Test("画面の状態の以前のキー(ホームの左ペインの幅・スマートライブラリのまとめ方)は、読んで引き継ぐだけで消さない(B:E13 の画面の状態)")
    func legacyViewStateKeysAreReadButKept() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let defaults = suite.defaults
        defaults.set(260.0, forKey: "qooViewer.fileBrowser.treeWidth")
        defaults.set(300.0, forKey: "qooViewer.smartLibrary.sidebarWidth")
        defaults.set(true, forKey: "qooViewer.smartLibrary.groupsBySeries")

        let home = WelcomeLibraryState(defaults: defaults, restoresMode: false)
        let smart = SmartLibraryViewState(defaults: defaults)

        #expect(home.leftPaneWidth == 300)
        #expect(smart.grouping == .series)
        #expect(defaults.object(forKey: "qooViewer.fileBrowser.treeWidth") != nil)
        #expect(defaults.object(forKey: "qooViewer.smartLibrary.sidebarWidth") != nil)
        #expect(defaults.object(forKey: "qooViewer.smartLibrary.groupsBySeries") != nil)
    }

    // MARK: - キャッシュの設定(B:E13・E14 のキャッシュ)

    @Test("ページのサムネイルのキャッシュ(F6)は、OFF にするとその場で消える(B:E14 のキャッシュ)")
    func turningThePageThumbnailCacheOffDeletesIt() async throws {
        let temporary = try TemporaryDirectory("pin-thumbnail-off")
        let cache = ThumbnailDiskCache(directory: temporary.url)
        await cache.configure(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024, generation: 1)
        let key = ThumbnailDiskCache.BookKey(
            sourceURL: URL(fileURLWithPath: "/nonexistent/pin/a"), bookID: "/nonexistent/pin/a",
            contrastCorrectionEnabled: false, maxPixelSize: 256)
        let image = try #require(ImageDecoder.decode(PageImageFactory.data(number: 3, fileExtension: "png"), maxPixelSize: 4096))
        await cache.store(image, bookKey: key, pageID: "p1")
        #expect(await cache.totalBytes() > 0)

        await cache.configure(isEnabled: false, maxTotalBytes: 10 * 1024 * 1024, generation: 2)
        #expect(await eventually { await cache.totalBytes() == 0 })
        #expect(await cache.hasThumbnail(bookKey: key, pageID: "p1") == false)
    }

    @Test("キャッシュの上限の今の値: ページ一覧 50MB、ページのサムネイル・ファイルブラウザの絵 200MB(環境設定の既定)、コレクションの札 128MB。ファイルブラウザの絵は上限を超えると古いものから 8 割まで刈り込む(B:E7 のキャッシュ)")
    func cacheLimitsAndTheFileBrowserTrim() async throws {
        #expect(BookPageListCache.maxTotalBytes == 50 * 1024 * 1024)
        #expect(AppPreferences.defaultThumbnailDiskCacheLimitMB == 200)
        #expect(AppPreferences.defaultFileBrowserThumbnailCacheLimitMB == 200)
        #expect(CollectionTileImageStore.maxTotalBytes == 128 * 1024 * 1024)

        let temporary = try TemporaryDirectory("pin-file-browser-trim")
        let limit = 64 * 1024
        let cache = FileBrowserThumbnailDiskCache(
            directory: temporary.file("cache"), configuration: .init(isEnabled: true, maxTotalBytes: limit))
        // 刈り込みは、前の刈り込みから書いた量が閾値(ThumbnailDiskCache.trimThreshold ―― 最小 1MB)を超えたときに見る。
        let chunk = Data(repeating: 7, count: 16 * 1024)
        let count = 70
        for index in 0..<count {
            await cache.store(chunk, for: FileBrowserThumbnailKey(volume: "v", inode: UInt64(index), modified: 1, size: 1))
        }
        let total = await cache.totalBytes()
        #expect(total < count * chunk.count / 3, "刈り込んでいない: \(total)")
        #expect(await cache.data(for: FileBrowserThumbnailKey(volume: "v", inode: 0, modified: 1, size: 1)) == nil, "古いものが残った")
        #expect(await cache.data(for: FileBrowserThumbnailKey(volume: "v", inode: UInt64(count - 1), modified: 1, size: 1)) != nil,
                "新しいものを消した")
    }

    @Test("「環境設定」の読み込みは、既定が「無視」で、書いてあるキーだけ上書きして書いていないキーを残す。割り当て(K7)は読み直すと、保存先に無いキーを出荷時へ戻す(B:E8 の設定)")
    func settingsImportRules() throws {
        #expect(LibraryImportExportService.ImportPolicies().settings == .ignore)

        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        suite.defaults.set("kept", forKey: "qooViewer.pref.pin-unwritten")
        suite.defaults.set("old", forKey: "qooViewer.pref.pin-written")
        _ = SettingsBackup.apply(ExportedSettings(values: ["qooViewer.pref.pin-written": .string("new")]), to: suite.defaults)
        #expect(suite.defaults.string(forKey: "qooViewer.pref.pin-written") == "new")
        #expect(suite.defaults.string(forKey: "qooViewer.pref.pin-unwritten") == "kept")

        let bindings = KeyBindingStore(defaults: suite.defaults)
        let someKey = try #require(KeyBindingStore.defaultKeyBindings.keys.sorted().first)
        bindings.keyBindings[someKey] = nil
        #expect(bindings.keyBindings[someKey] == nil)
        // 読み込んだファイルに割り当てのキーが無かった(保存先に無い)。
        suite.defaults.removeObject(forKey: "qooViewer.keyBindings.v1")
        bindings.reloadFromDefaults()
        #expect(bindings.keyBindings == KeyBindingStore.defaultKeyBindings)
    }

    @Test("前回の本(K9)の以前のブックマークは、読むだけで記録へ写さず、新しく記録したとき・消したときに消える(B:E13 の控えの K9)")
    func theLegacyLastBookBookmarkIsReadUntilReplaced() throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let defaults = suite.defaults
        let legacy = Data([1, 2, 3])
        defaults.set(legacy, forKey: "qooViewer.lastActiveBookBookmark")

        #expect(LastActiveBookStore.recorded(defaults: defaults) == .legacyBookmark(legacy))
        // 読んでも消えない(起動時に写さない)。
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .legacyBookmark(legacy))
        #expect(defaults.data(forKey: "qooViewer.lastActiveBookBookmark") == legacy)

        LastActiveBookStore.record(url: URL(filePath: "/nonexistent/pin-last/book.zip"), defaults: defaults)
        #expect(defaults.data(forKey: "qooViewer.lastActiveBookBookmark") == nil)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .path("/nonexistent/pin-last/book.zip"))

        defaults.set(legacy, forKey: "qooViewer.lastActiveBookBookmark")
        LastActiveBookStore.clear(defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil)
    }

    @Test("起動後の最初の設定でページのサムネイルのキャッシュ(F6)が OFF なら、残っていた分を消す(B:E13 のキャッシュ)")
    func theFirstConfigurationDeletesADisabledPageThumbnailCache() async throws {
        let temporary = try TemporaryDirectory("pin-thumbnail-first-off")
        let leftover = temporary.url.appendingPathComponent("ab/leftover.png")
        try FileManager.default.createDirectory(at: leftover.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: leftover)
        let cache = ThumbnailDiskCache(directory: temporary.url)

        await cache.configure(isEnabled: false, maxTotalBytes: 10 * 1024 * 1024, generation: 1)

        #expect(await eventually { !FileManager.default.fileExists(atPath: leftover.path) })
    }

    @Test("起動時のコレクションの札(F8)の孤児の掃除は、コレクション機能が ON のときだけ走る(B:E13 のキャッシュ)", arguments: [true, false])
    func launchSweepsOrphanedTilesOnlyWhileCollectionsAreOn(enabled: Bool) async throws {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        AppPreferences(defaults: suite.defaults).libraryFeatureEnabled = enabled
        var orphan: URL?
        let harness = try AppStoresHarness(label: "pin-tile-sweep-\(enabled)") { dependencies in
            dependencies.defaults = suite.defaults
            // どのコレクションにも当たらない札(「<コレクションの id>-<署名>.jpg」の形)。
            guard let directory = dependencies.collectionTileDirectory else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("\(UUID().uuidString)-0123.jpg")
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

    @Test("起動後の最初の設定でファイルブラウザの絵(F7)が ON なら、上限まで刈り込む(B:E13 のキャッシュ)")
    func theFirstConfigurationTrimsTheFileBrowserCache() async throws {
        let temporary = try TemporaryDirectory("pin-file-browser-first-on")
        let directory = temporary.file("cache")
        let filler = FileBrowserThumbnailDiskCache(
            directory: directory, configuration: .init(isEnabled: true, maxTotalBytes: 100 * 1024 * 1024))
        for index in 0..<16 {
            await filler.store(Data(repeating: 1, count: 16 * 1024), for: FileBrowserThumbnailKey(volume: "v", inode: UInt64(index), modified: 1, size: 1))
        }
        let before = await filler.totalBytes()
        let limit = 64 * 1024
        #expect(before > limit)

        // 起動したときの持ち主(最初の設定を受けていない)に、小さい上限で最初の設定を渡す。
        let cache = FileBrowserThumbnailDiskCache(directory: directory)
        await cache.configure(isEnabled: true, maxTotalBytes: limit, generation: 1)
        #expect(await eventually { await cache.totalBytes() <= limit })
    }

    @Test("メタデータの削除はその起動の間だけ覚え、次の起動(新しいストアとメタデータ生成)では母体にある本の行を作り直す(C:U9:E4)")
    func deletedMetadataComesBackOnTheNextLaunch() async throws {
        let library = try InMemoryLibrary(label: "pin-deleted-next-launch")
        defer { library.close() }
        let bookID = "/書庫/[架空工房] 月の庭 1.zip"
        let generator = library.makeMetadataGenerator(books: [bookID])
        await generator.update()
        #expect(library.metadata.record(forBookID: bookID) != nil)
        library.metadata.delete(forBookID: bookID)
        await generator.update()
        #expect(library.metadata.record(forBookID: bookID) == nil)

        // 次の起動: 同じ保存先の上に、新しいストアとメタデータ生成を作る。
        let nextStore = BookMetadataStore(modelContext: library.context)
        let nextGenerator = MetadataGenerator(
            metadataStore: nextStore, rulesStore: library.metadataRules, corpusStore: MetadataCorpusStore(url: nil),
            secretFolders: library.secretFolders, knownBooks: { [] }, probe: { Set($0) })
        library.adoptMetadataGenerator(nextGenerator)
        nextGenerator.noteBookOpened(bookID)
        await nextGenerator.update()
        #expect(nextStore.record(forBookID: bookID) != nil)
    }
}
