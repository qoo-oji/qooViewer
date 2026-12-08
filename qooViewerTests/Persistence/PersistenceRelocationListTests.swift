import Combine
import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 移動への追従と記録の掃除の**今の一覧**を、アプリの配線そのまま(`AppStoresHarness`)で写す(段 0、2026-12-07 ――
/// docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。
///
/// 1 つの名前の変更で、パスを持つ種類(仕様の表 A の「追」が「付いていく」)のすべてが付いていくこと、記録の掃除が持ち主のいるパスを
/// すべて残すことを、種類ごとに 1 行ずつ見る。段 6 で付け替えと掃除を保存の登録表から回す形に替えたとき、この一覧が変わらないこと
/// (仕様 §9 の V7)をこのテストで確かめる。種類を足す・外すのは仕様の表 A を直したときだけ。
@MainActor
struct PersistenceRelocationListTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    /// 知らせが受け手へ届き、付け替えの仕事と判定の回が終わるまで待つ(CoverageMatrixTests.deliver と同じ)。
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

    /// 1 つの棚のフォルダの中に、本 1 冊と、フォルダの設定に使うフォルダ 1 つと、カバー画像を置き、すべての種類に 1 件ずつ入れる。
    private struct Seeded {
        let shelf: URL
        let bookURL: URL
        let book: String
        let settings: URL
        let settingsPath: String
        let collection: BookCollectionValue
        let ruleID: UUID
        let fixedExport: LastUsedFolderMemory
        let panelMemory: LastUsedFolderMemory
    }

    private func seed(_ harness: AppStoresHarness) async throws -> Seeded {
        let stores = harness.stores
        let shelf = try harness.temporary.directory("shelf")
        let bookURL = shelf.appendingPathComponent("volume.cbz")
        try Data("x".utf8).write(to: bookURL)
        let book = canonical(bookURL)
        let settings = try harness.temporary.directory("shelf/settings")
        let settingsPath = canonical(settings)
        let mangaBook = MangaBook(id: book, title: "volume", sourceURL: URL(filePath: book), pages: [])

        // 本ごとの保存データ(S1〜S9)。
        harness.context.insert(BookReadingState(bookID: book, lastPageIndex: 3))
        try harness.context.save()
        #expect(stores.bookmarkStore.addBookmark(bookID: book, pageIndex: 0, name: "p1"))
        stores.layoutStore.setReadingDirectionOverride(for: mangaBook, .rightToLeft)
        stores.layoutStore.setPageLayoutState(for: mangaBook, pageKey: "001.jpg", state: .single)
        stores.layoutStore.setPageRotation(for: mangaBook, pageKey: "001.jpg", rotation: 90)
        _ = stores.metadataStore.upsert(bookID: book, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(bookURL))
        let group = try #require(stores.collectionStore.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: bookURL))
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [pending]))
        // 書き出し用のカバー画像(K・F ではなく S4 の行が画像のパスを持つ)。
        let cover = shelf.appendingPathComponent("cover.png")
        try Data([0]).write(to: cover)
        try await stores.layoutStore.setExternalCover(forBookID: book, anchors: nil, fileURL: cover)

        // フォルダの設定(K10・K11・K13・K14・自動登録フォルダ)と許可。
        stores.secretFolderStore.add(paths: [settingsPath])
        _ = stores.smartLibraryStore.addFolder(path: settingsPath)
        _ = stores.favoriteLocations.add(path: settingsPath)
        #expect(await stores.folderAccess.add(url: settings).coversFolder)
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(settings, registeringIn: stores.fileRecords).folder, forCollectionID: collection.id)
        var rule = try #require(stores.autoRenameStore.addRule())
        rule.name = "Tags"
        rule.find = "x"
        stores.autoRenameStore.update(rule: rule)
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: settingsPath), toRule: rule.id))
        stores.autoRenameStore.exclude(path: book)

        // 控え(K6 フォルダ選択の前回位置・K8 履歴・K9 前回の本)とメタデータ生成の母体の記録(F3)。
        let fixedExport = LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
        #expect(await fixedExport.rememberFolder(settings, records: stores.fileRecords))
        let panelMemory = LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastCbzExportFolderBookmark", defaults: harness.defaults)
        await panelMemory.remember(settings)
        await stores.recentFiles.recordInBackground(url: bookURL).value
        LastActiveBookStore.record(url: bookURL, defaults: harness.defaults)
        stores.metadataCorpusStore.recordCollectionBooks([book])
        await stores.collectionStore.settleExistenceRefresh()

        return Seeded(shelf: shelf, bookURL: bookURL, book: book, settings: settings, settingsPath: settingsPath,
                      collection: collection, ruleID: rule.id, fixedExport: fixedExport, panelMemory: panelMemory)
    }

    @Test("アプリの中で名前を変えると、パスを持つ種類がすべて付いていく(付け替える種類の今の一覧 ―― 表 A の「追」)")
    func everyPathHoldingKindFollowsAnInAppRename() async throws {
        let harness = try AppStoresHarness(label: "relocation-list")
        defer { harness.close() }
        let stores = harness.stores
        let seeded = try await seed(harness)

        var renamed = seeded.shelf
        try await deliver(harness) { renamed = try await harness.fileOperations.rename(seeded.shelf, to: "shelf-renamed").renamed }
        let book = canonical(renamed.appendingPathComponent("volume.cbz"))
        let settingsPath = canonical(renamed.appendingPathComponent("settings"))
        let old = seeded.book

        // S10 同定の記録(先に付け替わり、ほかの受け手はここから引く)。
        #expect(stores.fileRecords.record(forPath: book) != nil)
        #expect(stores.fileRecords.record(forPath: old) == nil)
        // S1 読書位置。
        let states = try harness.context.fetch(FetchDescriptor<BookReadingState>())
        #expect(states.map(\.bookID) == [book])
        // S2 ブックマーク。
        #expect(stores.bookmarkStore.bookmarks(forBookID: book).count == 1)
        #expect(stores.bookmarkStore.bookmarks(forBookID: old).isEmpty)
        // S3 狭義のレイアウト・S6 ページ単位・S7 向き。
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: book) != nil)
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: old) == nil)
        #expect(stores.layoutStore.pageOverrides(forBookID: book).count == 1)
        #expect(stores.layoutStore.pageRotations(forBookID: book) == ["001.jpg": 90])
        // S4 書き出し用のカバー画像(画像のパスも)。
        #expect(stores.layoutStore.bookLayoutSettings(forBookID: book)?.externalCoverPath
            == canonical(renamed.appendingPathComponent("cover.png")))
        // S8 メタデータ。
        #expect(stores.metadataStore.metadata(forBookID: book)?.author == "A")
        // S9 コレクションの本と自動登録フォルダ。
        // 窓口が返すのは値の写しなので、付け替えの後は取り直す(2026-12-08、段 5e-C)。
        #expect(stores.collectionStore.items(inCollectionID: seeded.collection.id).map(\.bookID) == [book])
        #expect(stores.collectionStore.collection(withID: seeded.collection.id)?.autoFolderPath == settingsPath)
        // K10 よく使う項目・K13 スマートライブラリの対象・K14 シークレットフォルダ。
        #expect(stores.favoriteLocations.items.map(\.path) == [settingsPath])
        #expect(stores.smartLibraryStore.folders.map(\.path) == [settingsPath])
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [settingsPath])
        // K11 自動リネームの対象と除外。
        #expect(stores.autoRenameStore.rule(withID: seeded.ruleID)?.targets.map(\.path) == [settingsPath])
        #expect(stores.autoRenameStore.excludedPaths.map(MountTable.normalized) == [book])
        // 許可(同定の記録の印)。
        #expect(stores.fileRecords.accessGrants.map(\.path) == [settingsPath])
        #expect(stores.folderAccess.isPathCovered(renamed.appendingPathComponent("settings/x")))
        // K6 フォルダ選択の前回位置(書き出しの固定の保存先・パネルの前回位置)・K8 履歴・K9 前回の本。
        #expect(seeded.fixedExport.lastFolderPath() == settingsPath)
        #expect(seeded.panelMemory.lastFolderPath().map(MountTable.normalized) == settingsPath)
        #expect(await eventuallyHere { stores.recentFiles.entries.map { MountTable.normalized($0.path) } == [book] })
        #expect(LastActiveBookStore.recorded(defaults: harness.defaults) == .path(book))
        // F3 メタデータ生成の母体の記録。
        #expect(stores.metadataCorpusStore.collectionBookIDs == [book])
        // F4 スマートライブラリの一覧は付け替えず、知らせで組み直す(SmartLibraryTests の handleFileSystemChange のテスト)。
    }

    @Test("記録の掃除は、持ち主のいるパスをすべて残す(残すパスの今の一覧。種類ごとに別のパス)")
    func pruneKeepsEveryReferencedPath() async throws {
        let harness = try AppStoresHarness(label: "prune-list")
        defer { harness.close() }
        let stores = harness.stores
        func file(_ name: String) throws -> URL {
            let url = harness.temporary.file(name)
            try Data("x".utf8).write(to: url)
            return URL(filePath: canonical(url))
        }
        func folder(_ name: String) throws -> URL {
            URL(filePath: canonical(try harness.temporary.directory(name)), directoryHint: .isDirectory)
        }
        func book(_ url: URL) -> MangaBook { MangaBook(id: url.path, title: "b", sourceURL: url, pages: []) }

        // 本(KnownBooks): 種類ごとに 1 冊ずつ。
        let readingOnly = try file("reading.cbz")
        harness.context.insert(BookReadingState(bookID: readingOnly.path, lastPageIndex: 1))
        try harness.context.save()
        let bookmarkOnly = try file("bookmark.cbz")
        #expect(stores.bookmarkStore.addBookmark(bookID: bookmarkOnly.path, pageIndex: 0, name: "p1"))
        let layoutOnly = try file("layout.cbz")
        stores.layoutStore.setReadingDirectionOverride(for: book(layoutOnly), .rightToLeft)
        let metadataOnly = try file("metadata.cbz")
        _ = stores.metadataStore.upsert(
            bookID: metadataOnly.path, author: "A", title: "T", series: "", seriesIndex: "", anchors: .probe(metadataOnly))
        let collected = try file("collected.cbz")
        let group = try #require(stores.collectionStore.libraries.first)
        let collectedItem = try #require(CollectionStore.makePendingItem(for: collected))
        let collection = try #require(stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: [collectedItem]))
        // フォルダの設定。
        let secret = try folder("secret")
        stores.secretFolderStore.add(paths: [secret.path])
        let smart = try folder("smart")
        _ = stores.smartLibraryStore.addFolder(path: smart.path)
        let favorite = try folder("favorite")
        _ = stores.favoriteLocations.add(path: favorite.path)
        let auto = try folder("auto")
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(auto, registeringIn: stores.fileRecords).folder, forCollectionID: collection.id)
        let renameTarget = try folder("rename-target")
        var rule = try #require(stores.autoRenameStore.addRule())
        rule.name = "Tags"
        rule.find = "x"
        stores.autoRenameStore.update(rule: rule)
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: renameTarget.path), toRule: rule.id))
        let fixedExport = try folder("fixed-export")
        #expect(await LastUsedFolderMemory.fixedExportFolder(.cbz, defaults: harness.defaults)
            .rememberFolder(fixedExport, records: stores.fileRecords))
        // 控え。
        let recent = try file("recent.cbz")
        await stores.recentFiles.recordInBackground(url: recent).value
        let lastActive = try file("last-active.cbz")
        LastActiveBookStore.record(url: lastActive, defaults: harness.defaults)
        let panelFolder = try folder("panel")
        await LastUsedFolderMemory(defaultsKey: "qooViewer.pref.lastCbzExportFolderBookmark", defaults: harness.defaults)
            .remember(panelFolder)
        // 書き出し用のカバー画像(レイアウトの本に付ける)。
        let cover = try file("cover.png")
        try await stores.layoutStore.setExternalCover(forBookID: layoutOnly.path, anchors: nil, fileURL: cover)
        // 開いている本(ViewerViewModel.openBookIDs)は、ビューアを開かないと入らない(CoverageMatrixTests の開いた本のテストが確かめる)。

        let expected = Set([
            readingOnly, bookmarkOnly, layoutOnly, metadataOnly, collected,
            secret, smart, favorite, auto, renameTarget, fixedExport,
            recent, lastActive, panelFolder, cover,
        ].map { MountTable.normalized($0.path) })
        // 開いている本(ViewerViewModel.openBookIDs)はプロセスで 1 つの登録簿なので、並んで走るほかのテストのビューアの本も入る。
        // このテストの作業フォルダの中だけを比べる。
        let root = MountTable.normalized(canonical(harness.temporary.url)) + "/"
        let keep = Set(stores.referencedFileRecordPaths().map(MountTable.normalized).filter { $0.hasPrefix(root) })
        #expect(keep == expected, "足りない: \(expected.subtracting(keep).sorted()) / 余分: \(keep.subtracting(expected).sorted())")
    }
}
