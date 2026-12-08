import AppKit
import Combine
import Foundation
import Testing

@testable import qooViewer

/// 同定と追従の網羅表(`docs/plans/file-identity-coverage-matrix-2026-12-07.md`)の「一部・無し」のマスを、**出来事ごとに 1 本**で確かめる。
/// 1 つの出来事を `AppStoresHarness`(アプリの配線そのまま)の上で起こし、その出来事が触れる使う側をまとめて見る。マスの番号(B1 S2 など)は
/// 網羅表の表 B のもの。
@MainActor
struct CoverageMatrixTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    /// 知らせが受け手へ届き、付け替えの仕事と、知らせが頼んだ判定の回が終わるまで待つ。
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

    /// 網羅表の表 A の O2(W1)→ O3(W1 ⌘Z): アプリの中でゴミ箱へ入れ、取り消しで戻す。表 B の S2(ゴミ箱)と S5(戻った)。
    /// 本の入ったフォルダと、フォルダの設定に使っているフォルダを、まとめてゴミ箱へ入れる。
    @Test("アプリの中でゴミ箱へ入れると、本の記録は「ゴミ箱の中」になり、コレクションの本と保存データは元のパスに残り、履歴の行は落ち、フォルダの設定・控えは動かず使われず、許可は閉じる。⌘Z で戻すと元に戻り、落ちた履歴の行は戻らない(網羅表 B1・B2・B3・B6・B7・B12〜B15・B18〜B20 の S2・S5)")
    func trashingInTheAppAndUndoing() async throws {
        let harness = try AppStoresHarness(label: "matrix-trash")
        defer { harness.close() }
        let stores = harness.stores
        // ゴミ箱の判定はパスの綴り(`.Trash`)で見るので、このテストの送り先は `.Trash` の名前のフォルダ(本物のゴミ箱には触らない)。
        let trash = try harness.temporary.directory(".Trash")
        let service = FileOperationService(
            environment: .pseudoTrash(at: trash), changeObserver: { [center = harness.changeCenter] in center.report($0) })

        // 本: コレクション・ブックマーク・履歴。
        let shelf = try harness.temporary.directory("shelf")
        let bookURL = shelf.appendingPathComponent("volume.cbz")
        try Data("x".utf8).write(to: bookURL)
        let book = canonical(bookURL)
        let group = try #require(stores.collectionStore.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: bookURL))
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [pending]))
        #expect(stores.bookmarkStore.addBookmark(bookID: book, pageIndex: 0, name: "p1"))
        await stores.recentFiles.recordInBackground(url: bookURL).value
        // フォルダの設定: シークレット・スマートライブラリの対象・よく使う項目・アクセス許可。
        let settings = try harness.temporary.directory("settings")
        let settingsPath = canonical(settings)
        // 設定は実体のパスで書く(アプリの入口は登録の確かめを通して実体のパスで足す。サンドボックスの外の CI では一時フォルダが
        // `/var/…` と `/private/var/…` の 2 つの綴りになり、渡した URL のまま足すと比べるパスと食い違う)。
        stores.secretFolderStore.add(paths: [settingsPath])
        _ = stores.smartLibraryStore.addFolder(path: settingsPath)
        _ = stores.favoriteLocations.add(path: settingsPath)
        #expect(await stores.folderAccess.add(url: settings).coversFolder)
        #expect(await eventuallyHere { stores.fileRecords.record(forPath: settingsPath) != nil })
        // 自動登録フォルダ(B12)・最後に開いていた本(B7)・書き出し先(B19)・外部のカバー画像(B20 ―― 本と同じフォルダ)。
        let auto = try harness.temporary.directory("auto")
        let autoPath = canonical(auto)
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(auto, registeringIn: stores.fileRecords).folder, forCollectionID: collection.id)
        LastActiveBookStore.record(url: bookURL, defaults: harness.defaults)
        let exports = try harness.temporary.directory("exports")
        let fixed = LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
        #expect(await fixed.rememberFolder(exports, records: stores.fileRecords))
        let cover = shelf.appendingPathComponent("cover.png")
        try Data([0]).write(to: cover)
        try await stores.layoutStore.setExternalCover(forBookID: book, anchors: nil, fileURL: cover)
        let coverPath = canonical(cover)
        #expect(await stores.layoutStore.resolvedExternalCoverURL(forBookID: book) != nil)
        await stores.collectionStore.settleExistenceRefresh()
        #expect(stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [book])

        // ゴミ箱へ。
        var receipts: [TrashReceipt] = []
        try await deliver(harness) {
            receipts = try await service.trash([shelf, settings, auto, exports]).receipts
        }
        #expect(receipts.count == 4)

        // B1 S2: 記録は元のパスのまま「ゴミ箱の中」。
        #expect(await eventuallyHere { stores.fileRecords.statusByPath[book] == .inTrash })
        #expect(stores.fileRecords.statusByPath[settingsPath] == .inTrash)
        // B2 S2: コレクションの本は元のパスに残る(淡色。外すのは利用者)。
        #expect(stores.collectionStore.items(inCollectionID: collection.id).map(\.bookID) == [book])
        // B3 S2: 保存データは元のパスに残る。
        #expect(stores.bookmarkStore.bookmarks(forBookID: book).count == 1)
        // B6 S2: 履歴の行は落ちる。
        #expect(await eventuallyHere { stores.recentFiles.entries.isEmpty })
        // B13〜B15 S2: フォルダの設定は動かない(何もしない)。
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [settingsPath])
        #expect(stores.smartLibraryStore.folders.map(\.path) == [settingsPath])
        #expect(stores.favoriteLocations.items.map(\.path) == [settingsPath])
        // B18 S2: 許可は閉じて「ゴミ箱の中」。
        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.inTrash] })
        #expect(!stores.folderAccess.isPathCovered(settings.appendingPathComponent("x")))
        // B12・B7・B19・B20 S2: 設定・控えはパスのまま残り(付いていかない)、使えないものは使わない。
        #expect(stores.collectionStore.collection(withID: collection.id)?.autoFolderPath == autoPath)
        #expect(LastActiveBookStore.recorded(defaults: harness.defaults) == .path(book))
        #expect(fixed.lastFolderPath() == canonical(exports))
        #expect(await fixed.lastFolder(records: stores.fileRecords) == nil, "ゴミ箱の中の書き出し先を使った")
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: book)?.externalCoverPath == coverPath)
        #expect(await stores.layoutStore.resolvedExternalCoverURL(forBookID: book) == nil, "ゴミ箱の中のカバー画像を使った")

        // ⌘Z(ゴミ箱から戻す)。
        await deliver(harness) {
            _ = await service.restoreFromTrash(receipts)
        }

        // B1 S5・B2 S5・B3 S5: 元に戻る。
        #expect(await eventuallyHere { stores.fileRecords.statusByPath[book] == .present })
        #expect(stores.collectionStore.items(inCollectionID: collection.id).map(\.bookID) == [book])
        #expect(stores.bookmarkStore.bookmarks(forBookID: book).count == 1)
        // B6 S5: 落ちた履歴の行は戻らない(開き直せば新しい行 ―― 振り分け 9)。
        #expect(stores.recentFiles.entries.isEmpty)
        // B13〜B15 S5: 設定はそのまま効く。
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [settingsPath])
        #expect(stores.favoriteLocations.items.map(\.path) == [settingsPath])
        // B18 S5: 許可は開き直す。
        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.active] })
        #expect(stores.folderAccess.isPathCovered(settings.appendingPathComponent("x")))
        // B12・B7・B19・B20 S5: また使う。
        #expect(stores.collectionStore.collection(withID: collection.id)?.autoFolderPath == autoPath)
        #expect(LastActiveBookStore.recorded(defaults: harness.defaults) == .path(book))
        #expect(await fixed.lastFolder(records: stores.fileRecords) != nil)
        #expect(await stores.layoutStore.resolvedExternalCoverURL(forBookID: book) != nil)
    }

    /// 本を 1 冊、コレクション・ブックマーク・履歴に入れる(以下のテストの共通の準備)。
    private func seedBook(_ harness: AppStoresHarness, in folder: URL, name: String = "volume.cbz")
        async throws -> (url: URL, path: String, collection: BookCollectionValue) {
        let stores = harness.stores
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        let group = try #require(stores.collectionStore.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: url))
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [pending]))
        let path = canonical(url)
        #expect(stores.bookmarkStore.addBookmark(bookID: path, pageIndex: 0, name: "p1"))
        await stores.recentFiles.recordInBackground(url: url).value
        await stores.collectionStore.settleExistenceRefresh()
        return (url, path, collection)
    }

    /// 網羅表の表 A の O9(外す → 付ける)。表 B の S3(未接続)→ S5。判定の答えを差し込む(テストホストからボリュームは外せない ――
    /// 表 A の写し方は FileIdentityPartsTests が確かめる)。
    @Test("ボリュームが繋がっていない間、本の記録は「未接続」で、コレクションの本・保存データ・履歴の行・フォルダの設定・控えは残り、掃除にも見つからない項目にも並ばない。繋ぎ直せば元に戻る(網羅表 B1〜B3・B6・B7・B12〜B15・B19・B20 の S3・S5)")
    func offlineThenBack() async throws {
        let harness = try AppStoresHarness(label: "matrix-offline")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        // フォルダの設定(B12〜B15)・控え(B7・B19)・外部のカバー画像(B20)も、同じボリュームに在るものとして並べる。
        let settings = try harness.temporary.directory("settings")
        let settingsPath = canonical(settings)
        stores.secretFolderStore.add(paths: [settingsPath])
        _ = stores.smartLibraryStore.addFolder(path: settingsPath)
        _ = stores.favoriteLocations.add(path: settingsPath)
        let auto = try harness.temporary.directory("auto")
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(auto, registeringIn: stores.fileRecords).folder, forCollectionID: seeded.collection.id)
        LastActiveBookStore.record(url: seeded.url, defaults: harness.defaults)
        let exports = try harness.temporary.directory("exports")
        let fixed = LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
        #expect(await fixed.rememberFolder(exports, records: stores.fileRecords))
        let cover = shelf.appendingPathComponent("cover.png")
        try Data([0]).write(to: cover)
        try await stores.layoutStore.setExternalCover(forBookID: seeded.path, anchors: nil, fileURL: cover)
        await stores.registerFolderSettingsIfNeeded()

        let offlinePaths = Set([seeded.path, settingsPath, canonical(auto), canonical(exports), canonical(cover)])
        await stores.fileRecords.waitForJudgement()  // 設定の登録が頼んだ回を先に済ませる
        stores.fileRecords.judgeProbe = { probe, _ in offlinePaths.contains(probe.path) ? .offline : .present }
        stores.fileRecords.scheduleJudgement()
        #expect(await eventuallyHere { stores.fileRecords.statusByPath[seeded.path] == .offline })
        await stores.fileRecords.waitForJudgement()
        #expect(stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [seeded.path])
        #expect(stores.bookmarkStore.bookmarks(forBookID: seeded.path).count == 1)
        #expect(stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [seeded.path])
        #expect(stores.collectionStore.missingBookSweep().books.isEmpty, "未接続の本を掃除の一覧に並べた")
        // B12〜B15・B7・B19・B20 S3: 設定・控えは残り、見つからない項目にも並ばない。
        #expect(stores.collectionStore.collection(withID: seeded.collection.id)?.autoFolderPath == canonical(auto))
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [settingsPath])
        #expect(stores.smartLibraryStore.folders.map(\.path) == [settingsPath])
        #expect(stores.favoriteLocations.items.map(\.path) == [settingsPath])
        #expect(LastActiveBookStore.recorded(defaults: harness.defaults) == .path(seeded.path))
        #expect(fixed.lastFolderPath() == canonical(exports))
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: seeded.path)?.externalCoverPath == canonical(cover))
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty, "未接続の設定を見つからないとして並べた")

        stores.fileRecords.judgeProbe = FileJudgement.judge
        stores.fileRecords.scheduleJudgement()
        #expect(await eventuallyHere { stores.fileRecords.statusByPath[seeded.path] == .present })
        await stores.fileRecords.waitForJudgement()
        #expect(stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [seeded.path])
        #expect(stores.recentFiles.entries.count == 1)
        #expect(await fixed.lastFolder(records: stores.fileRecords) != nil)
        #expect(await stores.layoutStore.resolvedExternalCoverURL(forBookID: seeded.path) != nil)
    }

    /// 網羅表の表 A の O5(W2): 外で元の本を動かし、同じ名前の別のファイルを置いた。表 B の F3(パスが先 ―― 仕様 §9)。
    @Test("外で本を動かして同じ名前の別のファイルを置くと、パスが先: 記録・コレクションの本・保存データ・履歴は元のパスのまま新しいファイルに付き、動かした本へは付いていかない(網羅表 B1・B2・B3・B6 の F3)")
    func outsideReplacementKeepsThePath() async throws {
        let harness = try AppStoresHarness(label: "matrix-outside-replace")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        // 元の本を同じボリュームの別の場所へ(ブックマークはそちらへ解ける)、元のパスへ別のファイルを置く。
        let aside = try harness.temporary.directory("aside").appendingPathComponent("volume.cbz")
        try FileManager.default.moveItem(at: seeded.url, to: aside)
        try Data("another".utf8).write(to: seeded.url)

        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        await stores.lastFileSystemChangeHandling?.value

        #expect(stores.fileRecords.statusByPath[seeded.path] == .present)
        #expect(stores.fileRecords.record(forPath: seeded.path) != nil)
        #expect(stores.fileRecords.record(forPath: canonical(aside)) == nil, "動かした本へ記録が付いていった")
        #expect(harness.stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [seeded.path])
        #expect(stores.bookmarkStore.bookmarks(forBookID: seeded.path).count == 1)
        #expect(stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [seeded.path])
    }

    /// 網羅表の表 A の O5(W1、ファイル): アプリの「置き換え」。表 B の F2: 置き換えられた本の記録・コレクションの本・保存データは
    /// その本と一緒にゴミ箱の中のパスへ(R3)、履歴(アプリ内の控え)はパスに残る。知らせはエンジンが送る形(`replacedIntoTrash` +
    /// `relocations`)を組み立てる(エンジンが送ることは FileSystemChangeTests `serviceReportsReplacedDestinations` が確かめる)。
    @Test("アプリで本を置き換えると、置き換えられた本の記録・コレクションの本・保存データはゴミ箱の中のパスへ付いていき、履歴の行はパスに残る(網羅表 B1・B2・B3・B6 の F2)")
    func replacingInTheApp() async throws {
        let harness = try AppStoresHarness(label: "matrix-replace")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        let incoming = try harness.temporary.directory("incoming").appendingPathComponent("volume.cbz")
        try Data("new".utf8).write(to: incoming)
        let trashed = try harness.temporary.directory(".Trash").appendingPathComponent("volume.cbz")
        let trashedPath = MountTable.normalized(trashed.path)
        let incomingPath = canonical(incoming)
        try FileManager.default.moveItem(at: seeded.url, to: trashed)
        try FileManager.default.moveItem(at: incoming, to: seeded.url)
        var change = FileSystemChange(relocations: [.init(from: URL(filePath: incomingPath), to: URL(filePath: seeded.path))])
        change.replacedIntoTrash = [.init(from: URL(filePath: seeded.path), to: trashed)]
        await harness.report(change)
        await stores.lastFileSystemChangeHandling?.value

        #expect(stores.fileRecords.record(forPath: trashedPath) != nil, "置き換えられた本の記録がゴミ箱へ付いていかない")
        #expect(harness.stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [trashedPath])
        #expect(stores.bookmarkStore.bookmarks(forBookID: trashedPath).count == 1)
        #expect(stores.bookmarkStore.bookmarks(forBookID: seeded.path).isEmpty)
        #expect(stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [seeded.path])
    }

    /// 表 B の B7・B19・B20・B6 の S1(アプリの中の移動の配線)。外の移動は ExternalMoveTests `appMemoriesFollowAnOutsideRename`。
    @Test("アプリの中で名前を変えると、履歴・最後に開いていた本・書き出し先・外部のカバー画像が付いていく(網羅表 B6・B7・B19・B20 の S1、アプリの中の配線)")
    func appMemoriesFollowAnInAppRename() async throws {
        let harness = try AppStoresHarness(label: "matrix-memos-in-app")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        LastActiveBookStore.record(url: seeded.url, defaults: harness.defaults)
        let destination = try harness.temporary.directory("exports")
        let fixed = LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
        #expect(await fixed.rememberFolder(destination, records: stores.fileRecords))
        let image = shelf.appendingPathComponent("cover.png")
        try Data([0]).write(to: image)
        try await stores.layoutStore.setExternalCover(forBookID: seeded.path, anchors: nil, fileURL: image)

        // フォルダごと名前を変える(本・カバー画像は配下)と、書き出し先の名前を変える。
        // 知らせが届き、付け替えの仕事が終わるまで待つ(待たずに畳むと、付け替えの仕事が閉じた保存データを読んでテストホストが落ちる)。
        var renamedShelf = shelf
        try await deliver(harness) { renamedShelf = try await harness.fileOperations.rename(shelf, to: "shelf-renamed").renamed }
        var renamedDestination = destination
        try await deliver(harness) {
            renamedDestination = try await harness.fileOperations.rename(destination, to: "exports-renamed").renamed
        }

        let newBook = canonical(renamedShelf.appendingPathComponent("volume.cbz"))
        #expect(await eventuallyHere { stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [newBook] })
        #expect(LastActiveBookStore.recorded(defaults: harness.defaults) == .path(newBook))
        #expect(fixed.lastFolderPath() == canonical(renamedDestination))
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: newBook)?.externalCoverPath
            == canonical(renamedShelf.appendingPathComponent("cover.png")))
    }

    /// 表 B の B11(切り取りの控え)の S2・S4・外の移動: 動いた・消えた項目を指す切り取りは捨てる(R7。別のファイルを動かさない)。
    @Test("切り取りの控えは、アプリの中でゴミ箱へ入れた・外で動いたと分かった項目を指していれば捨てる(網羅表 B11)")
    func cutMemoryIsDroppedWhenItsItemsAreDisplaced() {
        let clipboard = FileCutClipboard()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("qoo-matrix-cut-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        clipboard.set(["/nowhere/a/book.cbz"], on: pasteboard)
        clipboard.forget(displacedBy: FileSystemChange(removed: [URL(filePath: "/nowhere/a")]))
        #expect(clipboard.paths.isEmpty, "ゴミ箱へ入れた項目の切り取りが残った")

        clipboard.set(["/nowhere/b/book.cbz"], on: pasteboard)
        clipboard.forget(displacedBy: .foundOutsideTheApp([.init(from: URL(filePath: "/nowhere/b/book.cbz"),
                                                                   to: URL(filePath: "/nowhere/c/book.cbz"))]))
        #expect(clipboard.paths.isEmpty, "外で動いた項目の切り取りが残った")
    }

    /// 表 B の B5(開いている本)の S1 と決まり R12: 開いている本の外での移動は、閉じるまで付け替えず(ビューアが古いパスへ書き続ける
    /// ため)、閉じた後の判定で付け替える。
    @Test("ビューアで開いている本を外で動かしても、閉じるまで保存データを付け替えず、閉じた後の判定で付け替える(網羅表 B5 の S1・R12)")
    func openBooksAreRelocatedAfterClosing() async throws {
        let viewers = try ViewerHarness(label: "matrix-open-book")
        defer { viewers.close() }
        let harness = try AppStoresHarness(label: "matrix-open-book")
        defer { harness.close() }
        let stores = harness.stores
        let book = try await viewers.makeBook(named: "open-book", pageCount: 2)
        let bookPath = MountTable.normalized(book.id)
        // 閉包の外で取り出す(`MangaBook` はメインアクターの型。CI の Xcode 26.6 は Sendable な閉包からの参照を断る)。
        let sourceURL = book.sourceURL
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(sourceURL, makesBookmark: true) { return facts }
            return nil
        }
        stores.fileRecords.register(try #require(facts))
        #expect(stores.bookmarkStore.addBookmark(bookID: bookPath, pageIndex: 0, name: "p1"))
        // 読書位置も同じく閉じるまで待つ(表 B の C2 の S1 ―― 2026-12-08、保存データの読み書きの共通化の段 4)。
        _ = stores.readingStateStore.create(ReadingStateStore.Value(bookID: bookPath, lastPageIndex: 1))
        stores.readingStateStore.flushPendingSave()
        let viewer = await viewers.open(book)
        #expect(ViewerViewModel.openBookIDs.contains(book.id))

        let renamed = book.sourceURL.deletingLastPathComponent().appendingPathComponent("open-book-renamed", isDirectory: true)
        try FileManager.default.moveItem(at: book.sourceURL, to: renamed)
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.bookmarkStore.bookmarks(forBookID: bookPath).count == 1, "開いている本の保存データを付け替えた")
        #expect(stores.readingStateStore.value(forBookID: bookPath)?.lastPageIndex == 1, "開いている本の読書位置を付け替えた")

        viewer.releaseResources()
        #expect(!ViewerViewModel.openBookIDs.contains(book.id))
        await deliver(harness) {
            stores.fileRecords.scheduleJudgement()
        }
        #expect(await eventuallyHere { stores.bookmarkStore.bookmarks(forBookID: canonical(renamed)).count == 1 })
        #expect(stores.bookmarkStore.bookmarks(forBookID: bookPath).isEmpty)
        #expect(stores.readingStateStore.value(forBookID: canonical(renamed))?.lastPageIndex == 1)
        #expect(stores.readingStateStore.value(forBookID: bookPath) == nil)
    }

    /// 表 B の B12(自動登録フォルダ・足すだけ)・B13(スマートライブラリの対象)・B14(シークレットフォルダ)の S4 と「場所を指定…」。
    /// よく使う項目は FolderSettingIdentityTests `missingSettingsAreListedAndLocatable`。
    @Test("見つからない自動登録フォルダ・スマートライブラリの対象・シークレットフォルダは「見つからない項目」に並び、「場所を指定…」で設定が付いていく(網羅表 B12・B13・B14 の S4)")
    func missingFolderSettingsAreListedAndLocatable() async throws {
        let harness = try AppStoresHarness(label: "matrix-missing-settings")
        defer { harness.close() }
        let stores = harness.stores
        let seeded = try await seedBook(harness, in: try harness.temporary.directory("shelf"))
        let autoAdd = try harness.temporary.directory("auto")
        let smart = try harness.temporary.directory("smart")
        let secret = try harness.temporary.directory("secret")
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(autoAdd, registeringIn: nil).folder, forCollectionID: seeded.collection.id)
        stores.smartLibraryStore.addFolder(path: smart.path)
        stores.secretFolderStore.add(paths: [secret.path])
        await stores.registerFolderSettingsIfNeeded()
        await stores.fileRecords.waitForJudgement()
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty)

        // 写して消す(別のボリュームへ移したのと同じ形 ―― 記録のブックマークでは追えない)。
        var moved: [String: URL] = [:]
        for (name, folder) in [("auto", autoAdd), ("smart", smart), ("secret", secret)] {
            let destination = harness.temporary.file("\(name)-elsewhere")
            try FileManager.default.copyItem(at: folder, to: destination)
            try FileManager.default.removeItem(at: folder)
            moved[name] = destination
        }
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        stores.missingFolderSettings.refresh()
        #expect(Set(stores.missingFolderSettings.entries.map(\.kind))
            == [.autoAdd(collectionName: "Series"), .smartLibrary, .secret])

        let locating = FileLocating(fileRecords: stores.fileRecords, collectionStore: stores.collectionStore, undo: nil,
                                    locale: Locale(identifier: "en"))
        for (name, folder) in [("auto", autoAdd), ("smart", smart), ("secret", secret)] {
            let destination = try #require(moved[name])
            let responder = ScriptedSheetResponder(replies: [.choose([destination])])
            var outcome: FileLocating.Outcome = .cancelled
            await deliver(harness) {
                outcome = await SheetScripting.$responder.withValue(responder) {
                    await locating.locate(bookID: MountTable.normalized(folder.path), name: name)
                }
            }
            #expect(outcome.relocatedCount == 1, "\(name) を付け替えなかった")
        }
        #expect(stores.collectionStore.collection(withID: seeded.collection.id)?.autoFolderPath == canonical(try #require(moved["auto"])))
        #expect(stores.smartLibraryStore.folders.map(\.path) == [canonical(try #require(moved["smart"]))])
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [canonical(try #require(moved["secret"]))])
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty)
    }

    /// 表 B の B4(取り消しの控え)の S1 のうち、コレクションから外した控え(ブックマークの控えは DataUndoTests
    /// `undoingABookmarkDeletionFollowsARelocation`)。
    @Test("コレクションから外した本を、アプリの中で名前を変えた後に取り消すと、新しいパスで戻る(網羅表 B4 の S1)")
    func undoingACollectionRemovalFollowsARelocation() async throws {
        let harness = try AppStoresHarness(label: "matrix-undo-removal")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        let item = try #require(harness.stores.collectionStore.items(inCollectionID: seeded.collection.id).first)
        let stack = DataUndoStack()
        DataUndoStack.removeItems([item], in: stores.collectionStore, recordingOn: stack)
        #expect(stores.collectionStore.items(inCollectionID: seeded.collection.id).isEmpty)

        var renamed = seeded.url
        try await deliver(harness) {
            renamed = try await harness.fileOperations.rename(seeded.url, to: "volume-renamed.cbz").renamed
        }
        stack.undo()

        #expect(await eventuallyHere { stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [canonical(renamed)] },
                "取り消しが古いパスへ戻した")
    }

    @Test("削除したコレクションと、消した履歴の行も、アプリの中で名前を変えた後に取り消すと新しいパスで戻る(網羅表 B4 の S1)")
    func undoingCollectionAndHistoryDeletionsFollowsARelocation() async throws {
        let harness = try AppStoresHarness(label: "matrix-undo-deletions")
        defer { harness.close() }
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let seeded = try await seedBook(harness, in: shelf)
        let collectionID = seeded.collection.id
        let stack = DataUndoStack()
        DataUndoStack.removeHistory(stores.recentFiles.entries, in: stores.recentFiles, recordingOn: stack)
        DataUndoStack.deleteCollections(collectionIDs: [seeded.collection.id], in: stores.collectionStore, recordingOn: stack)
        #expect(stores.recentFiles.entries.isEmpty)
        #expect(stores.collectionStore.collection(withID: collectionID) == nil)

        var renamed = seeded.url
        try await deliver(harness) {
            renamed = try await harness.fileOperations.rename(seeded.url, to: "volume-renamed.cbz").renamed
        }
        stack.undo()  // コレクションの削除
        stack.undo()  // 履歴の削除

        let restored = try #require(stores.collectionStore.collection(withID: collectionID))
        #expect(stores.collectionStore.items(inCollectionID: restored.id).map(\.bookID) == [canonical(renamed)], "コレクションの削除の取り消しが古いパスへ戻した")
        #expect(stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [canonical(renamed)],
                "履歴の削除の取り消しが古いパスへ戻した")
    }

    /// 表 B の B9(表紙の選び直し)の S1: 行の無い本の切り出し位置は、手がかりを求めて書くまで待つ。その間に本が付け替えられたら、
    /// 待っている指定も書く先も新しい bookID へ移る(`CoverOverrideController` の `.booksDidRelocate` の購読)。
    @Test("行の無い本の表紙の切り出し位置を選んだ直後に本が付け替えられると、指定は新しいパスの本へ書かれ、古いパスには行を作らない(網羅表 B9 の S1)")
    func coverCropAnchorFollowsARelocationWhileWaiting() async throws {
        let library = try InMemoryLibrary(label: "matrix-cover-anchor")
        defer { library.close() }
        let temporary = try TemporaryDirectory("matrix-cover-anchor")
        let oldURL = temporary.file("volume.cbz")
        try Data("x".utf8).write(to: oldURL)
        let oldID = MountTable.normalized(oldURL.path)
        let newURL = temporary.file("volume-renamed.cbz")
        let newID = MountTable.normalized(newURL.path)
        // 手がかりを求めている間(本の場所を解く ―― `resolveURL`)に付け替えの知らせが届く形にする。
        let entered = OneShotSignal()
        let gate = OneShotSignal()
        let controller = CoverOverrideController(
            target: .collectionCover, layoutStore: library.layouts, preferences: library.preferences,
            resolveURL: { _ in
                entered.fire()
                _ = await gate.wait()
                return nil
            })

        controller.setCropAnchor(forBookID: oldID, .start)
        #expect(controller.cropAnchor(forBookID: oldID) == .start)
        #expect(await entered.wait())
        try FileManager.default.moveItem(at: oldURL, to: newURL)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: oldURL, to: newURL)]))
        gate.fire()

        #expect(controller.cropAnchor(forBookID: newID) == .start, "待っている指定が新しいパスへ移らない")
        #expect(await eventuallyHere { library.layouts.bookLayoutSettings(forBookID: newID)?.coverCropAnchor == .start })
        #expect(library.layouts.bookLayoutSettings(forBookID: oldID) == nil, "古いパスに行を作った")
    }

    /// 表 B の B18(アクセス許可)の S3: 許可したフォルダのボリュームが付いていなければ「繋がっていない」(閉じて試し続ける)。
    /// 付け直して開き直すのは、テストホストからボリュームを着脱できず、実機でも Debug 版の「/」の許可がすべてを覆って別の許可を作れない
    /// ので確かめていない(網羅表 5.2)。
    @Test("許可したフォルダのボリュームが付いていなければ、許可は「繋がっていない」で、「見つからない項目」には並ばない(網羅表 B18 の S3)")
    func grantsOnAnAbsentVolumeAreNotConnected() async throws {
        let harness = try AppStoresHarness(label: "matrix-grant-offline")
        defer { harness.close() }
        let stores = harness.stores
        let folder = try harness.temporary.directory("granted")
        let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let absent = "/Volumes/qooViewer-matrix-absent-\(UUID().uuidString)/granted"
        stores.fileRecords.grantAccess(FileRegistration.Facts(path: absent, isDirectory: true, bookmark: bookmark, node: nil))
        stores.fileRecords.scheduleJudgement(paths: [absent])
        await stores.fileRecords.waitForJudgement()

        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.notConnected] })
        stores.missingFolderSettings.refresh()
        #expect(!stores.missingFolderSettings.entries.contains { $0.kind == .folderAccess }, "繋がっていない許可を見つからないとして並べた")
    }
}
