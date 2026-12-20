import Combine
import Foundation
import Testing

@testable import qooViewer

/// シークレットフォルダ(2026-10-03。SecretFolderStore、docs/plans/secret-folder-plan.md)。
///
/// アプリの一覧の写し(`SecretFolderStore.appWideMatcher`)は共有の状態なので触らない。ここで作るストアは
/// どれも `isAppWide: false`(既定)で、写しへは書かない。
@MainActor
struct SecretFolderTests {
    @Test("中とサブフォルダの本が対象。似た名前の隣のフォルダは対象外")
    func containsBooksUnderTheFolder() {
        let store = SecretFolderStore(defaults: nil)
        store.add(URL(fileURLWithPath: "/架空/秘密", isDirectory: true))
        #expect(store.contains(path: "/架空/秘密"))
        #expect(store.contains(path: "/架空/秘密/本.zip"))
        #expect(store.contains(path: "/架空/秘密/下の階/本.zip"))
        #expect(!store.contains(path: "/架空/秘密ではない/本.zip"))
        #expect(!store.contains(path: "/架空/本.zip"))
        // 一覧にそのまま載っているのはフォルダそのものだけ(右クリックの「外す」)。
        #expect(store.isListed(URL(fileURLWithPath: "/架空/秘密", isDirectory: true)))
        #expect(!store.isListed(URL(fileURLWithPath: "/架空/秘密/下の階", isDirectory: true)))
        // 同じフォルダは 2 度入らない。
        store.add(URL(fileURLWithPath: "/架空/秘密/", isDirectory: true))
        #expect(store.folders == ["/架空/秘密"])
        store.remove("/架空/秘密")
        #expect(store.folders.isEmpty)
        #expect(!store.contains(path: "/架空/秘密/本.zip"))
    }

    @Test("/private/var と /var は同じ場所として比べる(standardizedFileURL は実在するときだけ /private を外す。CI で判明)")
    func privatePrefixIsIgnored() {
        let store = SecretFolderStore(defaults: nil)
        store.add(paths: ["/private/var/架空の一時/秘密"])
        #expect(store.contains(path: "/var/架空の一時/秘密/本.zip"))
        #expect(store.isListed(URL(fileURLWithPath: "/var/架空の一時/秘密", isDirectory: true)))
        // 綴りの違う同じ場所は 2 度入らず、どちらの綴りでも外せる。
        store.add(paths: ["/var/架空の一時/秘密"])
        #expect(store.folders.count == 1)
        store.remove("/var/架空の一時/秘密")
        #expect(store.folders.isEmpty)

        store.add(paths: ["/var/架空の一時/別"])
        #expect(store.contains(path: "/private/var/架空の一時/別/本.zip"))
    }

    @Test("使い回す判定(Matcher)は 1 回きりの判定と同じ答え。一覧の変化の知らせの中でも、ストアは新しい一覧で答える(2026-10-04 の監査)")
    func matcherAgreesAndIsUpdatedBeforePublishing() {
        // NFD と NFC(濁点・半濁点)も同じ場所として比べる。
        let folders = ["/架空/秘密", "/private/var/架空の一時/別", "/架空/末尾/", "/架空/ガイド".decomposedStringWithCanonicalMapping]
        let matcher = SecretFolderStore.Matcher(folders)
        for path in ["/架空/秘密/本.zip", "/架空/秘密ではない/本.zip", "/var/架空の一時/別/本.zip", "/架空/末尾", "/架空/本.zip",
                     "/架空/ガイド/本.zip", "/架空/ガイドブック/本.zip", "/架空/秘密"] {
            #expect(matcher.contains(path: path) == SecretFolderStore.contains(path: path, in: folders), "\(path)")
        }
        #expect(SecretFolderStore.Matcher([]).isEmpty && !SecretFolderStore.Matcher([]).contains(path: "/架空/本.zip"))
        #expect(matcher.contains(path: "/架空/ガイド/本.zip") && !matcher.contains(path: "/架空/ガイドブック/本.zip"))
        #expect(SecretFolderStore.Matcher(["/"]).contains(path: "/架空/本.zip"))

        // `$folders` は値が替わる前に知らせる。受け手がストアに尋ねても、もう新しい一覧で答える(AppStores の記録し直し)。
        let store = SecretFolderStore(defaults: nil)
        var answers: [Bool] = []
        let subscription = store.$folders.dropFirst().sink { _ in
            answers.append(store.contains(path: "/架空/秘密/本.zip"))
        }
        store.add(URL(fileURLWithPath: "/架空/秘密", isDirectory: true))
        store.remove("/架空/秘密")
        subscription.cancel()
        #expect(answers == [true, false])
    }

    @Test("保存して読み直しても残り、名前を変えたフォルダに付いていく")
    func persistsAndFollowsRenames() {
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let store = SecretFolderStore(defaults: suite.defaults)
        store.add(URL(fileURLWithPath: "/架空/秘密", isDirectory: true))
        var change = FileSystemChange()
        change.relocations = [.init(from: URL(fileURLWithPath: "/架空/秘密"), to: URL(fileURLWithPath: "/架空/移した"))]
        store.relocate(using: change)
        #expect(store.folders == ["/架空/移した"])
        #expect(SecretFolderStore(defaults: suite.defaults).folders == ["/架空/移した"])
    }

    @Test("パスだけで覚えるフォルダの設定は、登録する綴りを窓口 A(PlaceKey.spelling)で揃える(2026-12-13 の 2 回目のレビューの F1)")
    func folderSettingsRegisterTheSharedSpelling() {
        // 実在しないパス(`standardizedFileURL` は実在するときだけ `/private` を外す)と、データ側の頭の付いたパス。
        let missingPrivate = URL(filePath: "/private/var/qooTest-\(UUID().uuidString)/秘密/", directoryHint: .isDirectory)
        let dataVolume = URL(filePath: FileBrowserState.dataVolumePrefix + "/架空/対象", directoryHint: .isDirectory)
        let expected = [PlaceKey.spelling(of: missingPrivate), "/架空/対象"]
        #expect(expected[0].hasPrefix("/var/") && !expected[0].hasSuffix("/"))

        let secret = SecretFolderStore(defaults: nil)
        secret.add(missingPrivate)
        secret.add(paths: [dataVolume.path(percentEncoded: false)])
        #expect(secret.folders == expected)

        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let smart = SmartLibraryStore(defaults: suite.defaults)
        #expect([smart.addFolder(missingPrivate).path, smart.addFolder(dataVolume).path] == expected)
        let favorites = FavoriteLocationStore(defaults: suite.defaults)
        #expect([favorites.add(missingPrivate).path, favorites.add(dataVolume).path] == expected)
    }

    @Test("保存データの読み込みは足すだけ(上書きでも手元のシークレットフォルダを外さない)")
    func importOnlyAdds() {
        let store = SecretFolderStore(defaults: nil)
        store.add(URL(fileURLWithPath: "/架空/手元", isDirectory: true))
        #expect(store.importBackup(paths: ["/架空/持ち込み", "/架空/手元"], replacingExisting: false) == 1)
        #expect(store.folders == ["/架空/手元", "/架空/持ち込み"])
    }

    @Test("書き出しの「環境設定」に入り、読み込むと足される")
    func savedDataRoundTrip() async throws {
        let origin = try InMemoryLibrary(label: "secret-origin")
        defer { origin.close() }
        origin.secretFolders.add(URL(fileURLWithPath: "/架空/秘密", isDirectory: true))
        let (file, _) = await origin.buildExportFile(.everything)
        #expect(file.secretFolders == ["/架空/秘密"])

        let destination = try InMemoryLibrary(label: "secret-destination")
        defer { destination.close() }
        destination.secretFolders.add(URL(fileURLWithPath: "/架空/手元", isDirectory: true))
        // 環境設定のカテゴリを読まないなら足さない。
        await destination.apply(file, policies: LibraryImportExportService.ImportPolicies())
        #expect(destination.secretFolders.folders == ["/架空/手元"])
        let summary = await destination.apply(file, policies: LibraryImportExportService.ImportPolicies(settings: .overwrite))
        #expect(summary.importedSecretFolderCount == 1)
        #expect(destination.secretFolders.folders == ["/架空/手元", "/架空/秘密"])
    }

    @Test("「常にシークレットウインドウで開く」は、ON で、ノーマルの行き先で、シークレットフォルダの本のときだけ回す")
    func privateRoutingDecision() {
        let secret = BookOpenRequest(URL(fileURLWithPath: "/架空/秘密/本.zip"))
        let normal = BookOpenRequest(URL(fileURLWithPath: "/架空/普通/本.zip"))
        let isSecret: (URL) -> Bool = { SecretFolderStore.contains(path: $0.path, in: ["/架空/秘密"]) }
        #expect(BookWindowOpener.shouldOpenPrivately(secret, opensPrivately: false, isEnabled: true, isSecret: isSecret))
        // OFF・もともとシークレットの行き先・シークレットフォルダの外の本は回さない。
        #expect(!BookWindowOpener.shouldOpenPrivately(secret, opensPrivately: false, isEnabled: false, isSecret: isSecret))
        #expect(!BookWindowOpener.shouldOpenPrivately(secret, opensPrivately: true, isEnabled: true, isSecret: isSecret))
        #expect(!BookWindowOpener.shouldOpenPrivately(normal, opensPrivately: false, isEnabled: true, isSecret: isSecret))
        // テストの中では、実物の設定に関わらず回さない(AppPreferences.opensSecretFolderBooksPrivately)。
        #expect(!AppPreferences.opensSecretFolderBooksPrivately)
    }

    @Test("シークレットフォルダの本は保存データに何も残さない本で、ビューアは別の本として作り直す")
    func secretBooksLeaveNoRecord() {
        var book = MangaBook(id: "/架空/秘密/本.zip", title: "本", sourceURL: URL(fileURLWithPath: "/架空/秘密/本.zip"),
                             pages: [])
        #expect(!book.leavesNoRecord)
        let normalIdentity = ViewerHandoff.viewIdentity(of: book)
        book.isInSecretFolder = true
        #expect(book.leavesNoRecord)
        // isTransient(メニューの可否にも使う)は広げない。
        #expect(!book.isTransient)
        // 同じ本でも、シークレットフォルダかが変わった開き直しはビューモデルを作り直す(skipsPersistence は作るときに決まる)。
        #expect(ViewerHandoff.viewIdentity(of: book) != normalIdentity)
    }

    @Test("メタデータの記録(corpus)から、シークレットフォルダの本を外せる")
    func corpusDropsSecretBooks() throws {
        let library = try InMemoryLibrary(label: "secret-corpus")
        defer { library.close() }
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.recordCollectionBooks(["/架空/秘密/本.zip", "/架空/普通/本.zip"])
        corpus.recordSmartLibraryScan(roots: ["/架空"], bookIDs: ["/架空/秘密/別の本.zip", "/架空/普通/別の本.zip"],
                                      isTruncated: false)
        corpus.removeBooks(where: { SecretFolderStore.contains(path: $0, in: ["/架空/秘密"]) })
        #expect(corpus.collectionBookIDs == ["/架空/普通/本.zip"])
        #expect(corpus.smartLibraryBookIDs == ["/架空/普通/別の本.zip"])
    }
}

// MARK: - 書く瞬間の判定(2026-12-16、要求 Q38。計画 docs/plans/write-permission-plan-2026-12-16.md の表 6)
//
// シークレットフォルダの一覧はアプリの一覧(共有の状態)に触らず、`Recording.$secretFoldersForTesting` で渡す。

extension SecretFolderTests {
    private func matcher(_ folder: URL) -> SecretFolderStore.Matcher { SecretFolderStore.Matcher([folder.path]) }
    /// シークレットフォルダの無い一覧。`withValue` の外で `Recording.of` を読むとアプリの一覧(テストホストの保存データ)を
    /// 読むので、「シークレットではない」ときの値もこれを渡して確かめる。
    private var noSecretFolders: SecretFolderStore.Matcher { SecretFolderStore.Matcher([]) }

    @Test("シークレットフォルダの本を開いても、読書位置・ブックマーク・レイアウト・メタデータ・項目の記録・ページ一覧のキャッシュを残さない")
    func secretFolderBookWritesNothing() async throws {
        let harness = try ViewerHarness(label: "secret-writes-nothing")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        try await Recording.$secretFoldersForTesting.withValue(matcher(harness.temporary.url)) {
            // ページ一覧のキャッシュ: BookLoader が書かない(書く仕事を始めないので、待たずに確かめられる)。
            _ = try await BookLoader.load(from: book.sourceURL, cachesPageList: true, caches: harness.diskCaches)
            #expect(await harness.diskCaches.pageLists.pageList(forBookID: book.id) == nil)

            let viewer = await harness.open(book, usesDiskCaches: true)
            #expect(viewer.recording == .discarded)
            #expect(!viewer.addBookmark())
            await viewer.setPageLayout(atIndex: 1, to: .single, scope: .thisPageOnly)
            viewer.jump(toPageIndex: 2)
            await viewer.settle()
            viewer.closeReadingSync()
        }
        let records = harness.library.records
        #expect(records.all(ReadingStateRow.self).isEmpty)
        #expect(records.all(BookmarkRow.self).isEmpty)
        #expect(records.all(BookLayoutRow.self).isEmpty && records.all(PageLayoutRow.self).isEmpty)
        #expect(records.all(BookMetadataRow.self).isEmpty)
        #expect(records.all(ItemRecordRow.self).isEmpty)
    }

    @Test("開いた後でフォルダをシークレットにすると、その時から書かず、書き込みを伴う操作を断る(決定 A)")
    func folderMadeSecretWhileOpenStopsRecording() async throws {
        let harness = try ViewerHarness(label: "secret-while-open")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let viewer = await Recording.$secretFoldersForTesting.withValue(noSecretFolders) {
            let viewer = await harness.open(book)
            #expect(viewer.recording == .kept && viewer.canRotatePages)
            return viewer
        }
        let before = harness.readingState(for: book)?.lastPageIndex
        await Recording.$secretFoldersForTesting.withValue(matcher(harness.temporary.url)) {
            #expect(viewer.recording == .discarded)
            // 開いた時点の値(メモリの上の切り替え)は変わらない。
            #expect(!viewer.skipsPersistence)
            #expect(!viewer.canRotatePages)
            #expect(!viewer.addBookmark())
            await viewer.setPageLayout(atIndex: 1, to: .single, scope: .thisPageOnly)
            viewer.jump(toPageIndex: 3)
            await viewer.settle()
            viewer.closeReadingSync()
        }
        #expect(harness.library.records.all(BookmarkRow.self).isEmpty)
        #expect(harness.library.records.all(PageLayoutRow.self).isEmpty)
        #expect(harness.readingState(for: book)?.lastPageIndex == before)
    }

    @Test("履歴・最後に開いていた本・コレクションに登録の可否は、シークレットウインドウとシークレットフォルダの本で記録しない")
    func noRecordBooksSkipHistoryLastBookAndCollections() async throws {
        let temporary = try TemporaryDirectory("secret-history")
        let library = try InMemoryLibrary(label: "secret-history")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let folder = temporary.file("secret")
        try FixtureFolder.make(at: folder.appendingPathComponent("book"), pages: [FixtureFolder.Page("p01.png", number: 1)])
        let bookURL = folder.appendingPathComponent("book")
        let book = MangaBook(id: bookURL.path, title: "book", sourceURL: bookURL, pages: [])

        // コレクションに登録の可否はコレクションの機能が ON のときだけ真になるので、ON の設定を渡す。
        let preferences = AppPreferences(defaults: suite.defaults)
        preferences.libraryFeatureEnabled = true
        let normal = AppState(isPrivateWindow: false)
        normal.preferences = preferences
        normal.currentBook = book
        let privateWindow = AppState(isPrivateWindow: true)
        privateWindow.preferences = preferences
        privateWindow.currentBook = book
        Recording.$secretFoldersForTesting.withValue(noSecretFolders) {
            #expect(normal.recording(forBookID: book.id) == .kept)
            #expect(normal.canAddCurrentBookToCollection)
            #expect(privateWindow.recording(forBookID: book.id) == .discarded)
            #expect(!privateWindow.canAddCurrentBookToCollection)
        }
        let recentFiles = RecentFilesStore(defaults: suite.defaults, records: ItemRecords(records: library.records))
        await Recording.$secretFoldersForTesting.withValue(matcher(folder)) {
            let recording = normal.recording(forBookID: book.id)
            #expect(recording == .discarded)
            #expect(!normal.canAddCurrentBookToCollection)
            await recentFiles.recordInBackground(url: bookURL, recording: recording).value
            await LastActiveBookStore.record(
                url: bookURL, records: ItemRecords(records: library.records), recording: recording, defaults: suite.defaults
            ).value
        }
        #expect(library.records.all(RecentBookRow.self).isEmpty)
        #expect(library.records.all(ItemRecordRow.self).isEmpty)
        withExtendedLifetime(preferences) {}
    }

    @Test("ページのサムネイルのディスクキャッシュは、シークレットフォルダの本では書かない(PageLoader が決める)")
    func pageThumbnailsSkipSecretFolderBooks() async throws {
        let harness = try ViewerHarness(label: "secret-thumbnails")
        defer { harness.close() }
        let normal = try await harness.makeBook(named: "normal", pageCount: 2)
        let secret = try await harness.makeBook(named: "secret", pageCount: 2)
        // 本ごとに別のキャッシュを渡し、書かれた量で見る。
        let normalCaches = BookDiskCaches(folder: DocumentFolder(testRoot: harness.temporary.file("normal-caches")))
        let secretCaches = BookDiskCaches(folder: DocumentFolder(testRoot: harness.temporary.file("secret-caches")))
        for caches in [normalCaches, secretCaches] {
            await caches.thumbnails.configure(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024, generation: 1)
        }
        await Recording.$secretFoldersForTesting.withValue(matcher(secret.sourceURL)) {
            for (book, caches) in [(normal, normalCaches), (secret, secretCaches)] {
                let loader = PageLoader(book: book, usesThumbnailDiskCache: true, diskCaches: caches)
                _ = await loader.thumbnail(at: 0)
                await loader.releaseAllResources()
            }
        }
        // 対照の本が書かれるまで待ってから、シークレットフォルダの本が無いことを見る(書く仕事は待たずに裏で走る)。
        #expect(await eventually { await normalCaches.thumbnails.totalBytes() > 0 })
        #expect(await secretCaches.thumbnails.totalBytes() == 0)
    }

    @Test("ファイルブラウザの絵のディスクキャッシュは、記録しない値では書かない")
    func browserThumbnailsSkipSecretFolderBooks() async throws {
        let temporary = try TemporaryDirectory("secret-browser-thumbnails")
        let cache = FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.file("cache")))
        let url = temporary.file("item.cbz")
        try Data([0x50, 0x4b]).write(to: url)
        let key = try #require(FileBrowserThumbnailKey.of(url, mountTable: FileSystem.volumes()))
        await cache.store(Data([0xff, 0xd8]), for: key, recording: .discarded)
        #expect(await !cache.contains(key))
        await cache.store(Data([0xff, 0xd8]), for: key, recording: .kept)
        #expect(await cache.contains(key))
    }

    @Test("「ブックマーク・レイアウトの編集」は、シークレットフォルダの本では追加・変更を書かず、編集の可否が偽(削除は使える)")
    func layoutEditorRefusesSecretFolderBook() async throws {
        let harness = try ViewerHarness(label: "secret-editor")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 3)
        harness.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: book.pages[0].sortKey, name: "前から")
        let editor = BookLayoutEditorViewModel(
            bookID: book.id, layoutStore: harness.library.layouts,
            preferences: harness.preferences, bookmarkStore: harness.library.bookmarks
        )
        Recording.$secretFoldersForTesting.withValue(noSecretFolders) {
            editor.load(book: book, usesDiskCaches: false)
            #expect(editor.canEdit)
        }
        Recording.$secretFoldersForTesting.withValue(matcher(harness.temporary.url)) {
            #expect(!editor.canEdit)
            editor.setReadingDirectionOverride(.leftToRight)
            editor.clearPageLayout(pageKey: book.pages[1].sortKey)
            harness.library.bookmarks.addBookmark(
                bookID: book.id, pageIndex: 1, pageKey: book.pages[1].sortKey, name: "足した", anchors: nil, recording: editor.recording
            )
        }
        #expect(harness.library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == nil)
        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).map(\.name) == ["前から"])
        // 削除は今どおり。
        harness.library.bookmarks.deleteAllBookmarks(forBookID: book.id)
        #expect(harness.library.bookmarks.bookmarks(forBookID: book.id).isEmpty)
    }

    @Test("保存データの読み込みは、シークレットフォルダの本のブックマーク・レイアウト・読書位置・メタデータを取り込まず冊数を返す(ほかの本とコレクションは取り込む)")
    func importSkipsSecretFolderBooks() async throws {
        // ブックマークとレイアウトは本を読み込んで鍵を解くカテゴリなので、実在する本で確かめる。
        let source = try await ExportSource.zip(pages: 3, label: "secret-import")
        let destination = try InMemoryLibrary(label: "secret-import")
        defer { destination.close() }
        let secretFolder = source.temp.url.path
        let secretBook = source.book.id, normalBook = "/架空/普通/本.zip"
        func state(_ bookID: String) -> ExportedBookReadingState {
            ExportedBookReadingState(
                bookID: bookID, inodeNumber: nil, volumeDeviceNumber: nil, volumeUUID: nil, lastPageIndex: 2,
                lastPageKey: nil, displayMode: DisplayMode.spread.rawValue,
                readingDirection: ReadingDirection.rightToLeft.rawValue, scalingMode: ScalingMode.fitWidth.rawValue,
                updatedAt: Date(timeIntervalSinceReferenceDate: 700_000_000), recordedPageCount: nil,
                recordedSourceModificationDate: nil, recordedSourceFileSize: nil, isAtLastPage: nil
            )
        }
        func metadata(_ bookID: String) -> ExportedBookMetadataEntry {
            ExportedBookMetadataEntry(bookID: bookID, inodeNumber: nil, volumeDeviceNumber: nil,
                                      author: "作者", title: "題", series: "", seriesIndex: "")
        }
        var file = QooLibraryExportFile(
            bookmarks: [ExportedBookmarkEntry(bookID: secretBook, bookmarks: [ExportedBookmark(page: source.key(2), name: "二")])],
            layouts: [ExportedBookLayoutEntry(
                bookID: secretBook,
                layout: ExportedBookLayout(readingDirection: nil, forcedDisplayMode: nil, pageOrder: nil,
                                           pages: [source.key(3): ExportedPageState(state: PageLayoutState.excluded.rawValue)])
            )],
            metadata: [metadata(secretBook), metadata(normalBook)],
            readingStates: [state(secretBook), state(normalBook)],
            secretFolders: [secretFolder]
        )
        file.libraries = [ExportedLibrary(
            name: "棚",
            collections: [ExportedCollection(
                name: "組", createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: [ExportedCollectionBook(bookID: secretBook, title: source.book.title,
                                               addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001))]
            )]
        )]
        // アプリでは読み込みがシークレットフォルダを先にアプリの一覧へ足す。テストではその一覧を `Recording` に渡す。
        let summary = await Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher([secretFolder])) {
            await destination.apply(file, policies: .all(.merge))
        }
        #expect(summary.secretFolderSkippedBookIDs == [secretBook])
        // 一覧は窓口 A の綴り(`PlaceKey.spelling`)で持つので、作業フォルダの `/private/var` と `/var` の違いは同じ場所として比べる
        // (CI の macOS 15 で、一覧が `/var/…` で返った)。
        #expect(destination.secretFolders.folders.count == 1)
        #expect(destination.secretFolders.isListed(URL(filePath: secretFolder)))
        #expect(destination.bookmarkRows(forBookID: secretBook).isEmpty)
        #expect(destination.pageStates(forBookID: secretBook).isEmpty)
        #expect(destination.records.all(ReadingStateRow.self).map(\.row.bookID) == [normalBook])
        #expect(destination.metadata.metadata(forBookID: secretBook) == nil)
        #expect(destination.metadata.metadata(forBookID: normalBook) != nil)
        // コレクションの行はシークレットフォルダの本でも取り込む(記録を残さない対象ではない)。
        #expect(summary.collectionsImportedBooks == 1)
    }

    @Test("取り消しの戻しは、シークレットフォルダの本でも消したブックマークと履歴を戻す(利用者が消したものを戻す操作)")
    func undoRestoresSecretFolderData() async throws {
        let library = try InMemoryLibrary(label: "secret-undo")
        defer { library.close() }
        let bookID = "/架空/秘密/本.zip"
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 3, pageKey: "p3", name: "三")
        let held = try #require(library.bookmarks.bookmarks(forBookID: bookID).first)
        let stack = DataUndoStack()
        Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher(["/架空/秘密"])) {
            DataUndoStack.deleteBookmarks([held], in: library.bookmarks, recordingOn: stack)
            #expect(library.bookmarks.bookmarks(forBookID: bookID).isEmpty)
            stack.undo()
            #expect(library.bookmarks.bookmarks(forBookID: bookID).map(\.name) == ["三"])
        }

        // 履歴: シークレットにする前に記録した本を、シークレットにした後で消して取り消す。
        let temporary = try TemporaryDirectory("secret-undo-history")
        let suite = PreferencesSuite(label: "secret-undo-history")
        let recentFiles = RecentFilesStore(defaults: suite.defaults, records: ItemRecords(records: library.records))
        let url = temporary.file("book.cbz")
        try Data().write(to: url)
        await recentFiles.recordInBackground(url: url).value
        let entry = try #require(recentFiles.entries.first)
        Recording.$secretFoldersForTesting.withValue(matcher(temporary.url)) {
            DataUndoStack.removeHistory([entry], in: recentFiles, recordingOn: stack)
            #expect(recentFiles.entries.isEmpty)
            stack.undo()
            #expect(recentFiles.entries.map(\.path) == [entry.path])
        }
    }

    // MARK: - 場所で断る判定・知らせの受け方(2026-12-17、計画 test-ports-and-sync-folder-plan-2026-12-17 の表 6)

    @Test("コレクション表紙の抽出は、シークレットフォルダの本の表紙を作らず .pending のまま置く")
    func coverExtractionSkipsSecretFolderBooks() async throws {
        let library = try InMemoryLibrary(label: "secret-cover-extraction")
        defer { library.close() }
        let suite = PreferencesSuite(label: "secret-cover-extraction")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("secret-cover-extraction")
        let book = temporary.file("secret/book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let shelf = try #require(library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let collection = try #require(library.collections.createCollection(name: "Shelf", in: shelf, items: [pending]))
        let item = try #require(library.collections.items(in: collection).first)
        // 抽出の列は、走り出した所のタスクの値を受け継ぐ。抽出役はアプリに 1 つの知らせ(ほかのテストも出す)で列を組み直し、空いて
        // いればそこで走り出す ―― テストの一覧の外で。CI で、表紙を作らなかった本(.pending のまま)が、ほかのテストの知らせで組み直されて
        // 一覧の外で抽出された(2026-12-17)。知らせを外して(`releaseResources`)から積み、走り出すのをテストの一覧の中だけにする。
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
        )
        extractor.releaseResources()
        await extractor.waitUntilIdle()
        await Recording.$secretFoldersForTesting.withValue(matcher(temporary.file("secret"))) {
            extractor.enqueue([item])
            await extractor.waitUntilIdle()
        }
        #expect(extractor.extractionAttemptCount == 0)
        #expect(library.collections.current(item)?.coverState == .pending)
        #expect(await library.collectionCovers.image(for: item.id) == nil)
    }

    @Test("コレクションへの追加の材料は、シークレットフォルダの本を外す(FileSystem に入る前に読んだ一覧で)")
    func collectionAddsRefuseSecretFolderBooks() async throws {
        let temporary = try TemporaryDirectory("secret-collection-adds")
        let secret = temporary.file("secret/a.cbz")
        let open = temporary.file("open/b.cbz")
        for url in [secret, open] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("book".utf8).write(to: url)
        }
        let items = await Recording.$secretFoldersForTesting.withValue(matcher(temporary.file("secret"))) {
            await CollectionStore.makePendingItems(for: [secret, open])
        }
        #expect(items.map(\.url.lastPathComponent) == ["b.cbz"])
    }

    @Test("カバーの指定は、シークレットフォルダの本では断り、何も書かない")
    func coverOverrideRefusesSecretFolderBooks() async throws {
        let library = try InMemoryLibrary(label: "secret-cover-override")
        defer { library.close() }
        let temporary = try TemporaryDirectory("secret-cover-override")
        let book = temporary.file("secret/book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let image = book.appendingPathComponent("001.png")
        let controller = CoverOverrideController(
            target: .collectionCover, layoutStore: library.layouts, preferences: library.preferences, resolveURL: { _ in book }
        )
        await Recording.$secretFoldersForTesting.withValue(matcher(temporary.file("secret"))) {
            #expect(!controller.allowsCoverChanges(forBookID: book.path))
            #expect(await controller.setCoverFile(forBookID: book.path, fileURL: image) == false)
        }
        #expect(library.layouts.bookLayoutSettings(forBookID: book.path) == nil)
    }

    @Test("ファイルブラウザの絵は、提供役がアプリの判定(Recording.of)を通し、シークレットフォルダの本なら書かない")
    func browserThumbnailsFollowTheSecretFolderJudgement() async throws {
        let temporary = try TemporaryDirectory("secret-browser-judgement")
        let shelf = try temporary.directory("shelf")
        var zip = ZipFixtureBuilder()
        zip.add("001.png", PageImageFactory.png(number: 1))
        let book = shelf.appendingPathComponent("item.cbz")
        try zip.write(to: book)
        let entry = try #require(try FileBrowserListing.entries(in: shelf).first { $0.url.lastPathComponent == "item.cbz" })
        let key = try #require(FileBrowserThumbnailKey.of(book, mountTable: FileSystem.volumes()))
        func provider(_ name: String) -> (FileBrowserThumbnailProvider, FileBrowserThumbnailDiskCache) {
            let cache = FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.file(name)))
            // 一時フォルダはコンテナの中で既定では保護下なので、規則の一覧は空にする(FileBrowserThumbnailTests と同じ)。
            return (FileBrowserThumbnailProvider(diskCache: cache, protectedPrefixes: [], categoryPrefixes: []), cache)
        }

        let (secretProvider, secretCache) = provider("cache-secret")
        let drawn = await Recording.$secretFoldersForTesting.withValue(matcher(shelf)) {
            await secretProvider.thumbnail(for: entry, kind: .archive, pixelSize: 128)
        }
        #expect(drawn != nil, "絵は出す(書かないだけ)")
        #expect(await !secretCache.contains(key))

        let (plainProvider, plainCache) = provider("cache-plain")
        _ = await Recording.$secretFoldersForTesting.withValue(noSecretFolders) {
            await plainProvider.thumbnail(for: entry, kind: .archive, pixelSize: 128)
        }
        #expect(await plainCache.contains(key))
    }

    @Test("ブックマークの一括リネームは、シークレットフォルダの本では名前を書き換えない")
    func bulkRenameRefusesSecretFolderBooks() throws {
        let library = try InMemoryLibrary(label: "secret-bulk-rename")
        defer { library.close() }
        let bookID = "/nowhere/secret/book.cbz"
        library.bookmarks.addBookmark(bookID: bookID, pageIndex: 2, pageKey: "p2", name: "元")
        let options = BulkBookmarkRenaming.Options(prefix: "第", suffix: "話")
        func rename() {
            let sorted = library.bookmarks.bookmarks(forBookID: bookID).sorted { $0.pageIndex < $1.pageIndex }
            BulkRenameBookmarksSheet.rename(sorted, bookID: bookID, coverPageKey: nil, options: options, store: library.bookmarks)
        }
        Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher(["/nowhere/secret"])) { rename() }
        #expect(library.bookmarks.bookmarks(forBookID: bookID).map(\.name) == ["元"])
        Recording.$secretFoldersForTesting.withValue(noSecretFolders) { rename() }
        #expect(library.bookmarks.bookmarks(forBookID: bookID).map(\.name) == ["第1話"])
    }

    @Test("一覧の変わった知らせは、ストアの知らせ先を受けた AppState・編集のビューモデル・スマートライブラリの一覧に届き、淡色と並ぶ本が変わる。NotificationCenter.default には出ない")
    func secretFolderChangeRedrawsWriteItems() async throws {
        let harness = try ViewerHarness(label: "secret-change-notice")
        defer { harness.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let shelf = try TemporaryDirectory("secret-change-notice")
        let caches = try TemporaryDirectory("secret-change-notice-cache")
        let book = shelf.url.appendingPathComponent("item.zip")
        try Data().write(to: book)
        let store = SecretFolderStore()
        let appState = AppState(secretFolderChanges: store.changes)
        let editor = BookLayoutEditorViewModel(
            bookID: book.path, layoutStore: harness.library.layouts, preferences: harness.preferences,
            bookmarkStore: harness.library.bookmarks, secretFolderChanges: store.changes
        )
        let smartFolders = SmartLibraryStore(defaults: suite.defaults)
        smartFolders.addFolder(shelf.url)
        let catalog = SmartLibraryCatalog(
            metadataStore: harness.library.metadata, store: smartFolders, rulesStore: harness.library.metadataRules,
            records: harness.library.records, catalogDocument: .testFile(caches.file("catalog.json")), secretFolderChanges: store.changes
        )
        catalog.activate()
        defer { catalog.deactivate() }
        #expect(await eventuallyHere { catalog.hasLoaded && catalog.books.count == 1 })
        var appStateChanges = 0
        var editorChanges = 0
        let subscriptions = [
            appState.objectWillChange.sink { appStateChanges += 1 },
            editor.objectWillChange.sink { editorChanges += 1 },
        ]
        final class Count: @unchecked Sendable { var value = 0 }  // 出した糸で同期に数える(queue: nil)
        let defaultCenterNotices = Count()
        let observer = NotificationCenter.default.addObserver(forName: SecretFolderStore.didChange, object: store, queue: nil) { _ in
            defaultCenterNotices.value += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // 知らせはその場で届くので、受け手が始める描き直し・集め直しはこのテストの一覧(タスクの値)を受け継ぐ。
        let secret = matcher(shelf.url)
        Recording.$secretFoldersForTesting.withValue(secret) { store.add(paths: [shelf.url.path]) }
        #expect(await eventuallyHere { appStateChanges > 0 && editorChanges > 0 })
        // ボリュームの着脱の知らせはプロセスで 1 つなので、並んで走るテストが出すと、この一覧を受け継がない集め直しに置き換わる
        // (2026-12-20、全体のテストで 1 度落ちた)。本が残って落ち着いたら、外して足し直して頼み直す。
        var finished = 0
        let loading = catalog.$isLoading.dropFirst().filter { !$0 }.sink { _ in finished += 1 }
        for attempt in 0..<5 {
            let before = finished
            if attempt > 0 {
                Recording.$secretFoldersForTesting.withValue(secret) {
                    store.remove(shelf.url.path)
                    store.add(paths: [shelf.url.path])
                }
            }
            #expect(await eventuallyHere { finished > before })
            if catalog.books.isEmpty { break }
        }
        #expect(catalog.books.isEmpty)
        loading.cancel()
        Recording.$secretFoldersForTesting.withValue(secret) {
            #expect(!editor.canEdit)
            #expect(appState.recording(forBookID: book.path) == .discarded)
        }
        #expect(defaultCenterNotices.value == 0)
        withExtendedLifetime(subscriptions) {}
    }
}
