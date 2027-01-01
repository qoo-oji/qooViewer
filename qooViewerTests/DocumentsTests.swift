import Foundation
import ImageIO
import Synchronization
import Testing
@testable import qooViewer

/// 文書の窓口(Services/Persistence/Documents.swift。DB 段 10、計画 .claude/plans/db-stage10-documents-plan-2026-12-16.md の表 6)。
/// 置き場はテストごとの使い捨てのフォルダ(`DocumentFolder(testRoot:)`)。実物の置き場は場所を比べるだけで、触らない。
struct DocumentsTests {
    private static func applicationSupport() throws -> URL {
        try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
    }

    private static func caches() throws -> URL {
        try #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
    }

    private static func path(_ url: URL) -> String { url.standardizedFileURL.path }

    // MARK: - 置き場

    @Test("置き場の場所は以前の求め方と同じ(Application Support・Caches・<bundle id> の段・テストのホストの置き換えの記録・全削除の並び)")
    func placesKeepTheirPaths() throws {
        let support = try Self.applicationSupport()
        let caches = try Self.caches()
        let bundleID = try #require(Bundle.main.bundleIdentifier)
        let withBundle = { (base: URL, name: String) in base.appendingPathComponent(bundleID).appendingPathComponent(name) }

        #expect(DocumentFolder.metadataRules.url.path == Self.path(support.appendingPathComponent("qooMeta")))
        #expect(DocumentFolder.metadataCorpus?.url.path == Self.path(support.appendingPathComponent("MetadataCorpus")))
        #expect(DocumentFolder.smartLibrary?.url.path == Self.path(support.appendingPathComponent("SmartLibrary")))
        #expect(DocumentFolder.smartLibraryLegacyCache?.url.path == Self.path(caches.appendingPathComponent("SmartLibrary")))
        // テストのホストではプロセスごとの一時フォルダ(以前の ReplaceBackupJournal.defaultStorageURL と同じ)。
        #expect(DocumentFolder.fileOperations.url.path == Self.path(FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests-\(ProcessInfo.processInfo.processIdentifier)")
            .appendingPathComponent("FileOperations")))
        #expect(DocumentFolder.collectionCovers.url.path == Self.path(withBundle(support, "CollectionCovers")))
        #expect(DocumentFolder.collectionCoverSources.url.path == Self.path(withBundle(support, "CollectionCoverSources")))
        #expect(DocumentFolder.collectionTiles?.url.path == Self.path(withBundle(caches, "CollectionTiles")))
        #expect(DocumentFolder.pageThumbnails?.url.path == Self.path(withBundle(caches, "PageThumbnails")))
        #expect(DocumentFolder.browserThumbnails?.url.path == Self.path(withBundle(caches, "FileBrowserThumbnails")))
        #expect(DocumentFolder.pageLists?.url.path == Self.path(withBundle(caches, "BookPageLists")))

        let reset = DocumentFolder.resetTargets
        let expected: [DocumentFolder?] = [
            .pageThumbnails, .pageLists, .collectionTiles, .browserThumbnails,
            .collectionCovers, .collectionCoverSources, .metadataRules, .smartLibrary, .metadataCorpus,
        ]
        #expect(reset == expected.compactMap { $0 })
    }

    @Test("丸ごとの文書の名前は以前と同じで、表紙の参照は保存した絵を読む")
    func coverReferenceReadsTheStoredImage() async throws {
        #expect(DocumentRef.metadataRules.name == "settings.json")
        #expect(DocumentRef.metadataDrafts.name == "drafts.json")
        #expect(DocumentRef.metadataDrafts.folder == .metadataRules)
        #expect(DocumentRef.metadataCorpus?.name == "corpus.json")
        #expect(DocumentRef.smartLibraryCatalog?.name == "catalog.json")
        #expect(DocumentRef.replaceBackups.name == "replace-backups.json")

        let temporary = try TemporaryDirectory("documents-cover")
        let store = CollectionCoverSourceStore(folder: DocumentFolder(testRoot: temporary.file("sources")))
        let name = try await store.store(imageData: PageImageFactory.png(number: 7))
        let document = try #require(store.document(forFileName: name))
        #expect(document.fileExtension == "jpg")
        // store(imageData:) は JPEG へ描き直すので色番号は保たれない ―― 置き場の中身をそのまま返すことを確かめる。
        let data = try #require(document.read())
        #expect(data == (try Data(contentsOf: document.fileURLForTesting)))
        #expect(!data.isEmpty)
        #expect(document.imageSource() != nil)
        #expect(store.document(forFileName: "../escaped.jpg") == nil)
    }

    // MARK: - 読み書き

    @Test("書いた中身が読め、消すと無くなる(親のフォルダを作るか・置き場ごと消す・作る)")
    func roundTripsAndRemoves() throws {
        let temporary = try TemporaryDirectory("documents-roundtrip")
        let folder = DocumentFolder(testRoot: temporary.file("place"))
        let data = Data("中身".utf8)

        try folder.write(data, as: "ab/one.json")
        #expect(folder.exists("ab/one.json"))
        #expect(folder.read("ab/one.json") == data)
        #expect(folder.read("ab/one.json", mapped: true) == data)
        // 親のフォルダを作らない書き方は、無い親へは書けない(ページ一覧の書き方)。
        #expect(throws: (any Error).self) { try folder.write(data, as: "cd/two.json", creatingFolders: false) }
        #expect(!folder.exists("cd/two.json"))
        // 置き場の外・空の段は受けない。
        #expect(throws: (any Error).self) { try folder.write(data, as: "../outside.json") }
        #expect(folder.read("/etc/hosts") == nil)

        folder.remove("ab/one.json")
        #expect(folder.read("ab/one.json") == nil)
        #expect(!folder.exists("ab/one.json"))

        try folder.write(data, as: "three.json")
        folder.removeAll()
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        try folder.create()
        #expect(FileManager.default.fileExists(atPath: folder.url.path))
        #expect(folder.entries().isEmpty)
    }

    @Test("中身の一覧に名前・大きさ・日時・フォルダかが出て、使用量は一覧の和")
    func entriesListNamesSizesAndDates() throws {
        let temporary = try TemporaryDirectory("documents-entries")
        let folder = DocumentFolder(testRoot: temporary.file("place"))
        try folder.write(Data(repeating: 1, count: 5000), as: "top.bin")
        try folder.write(Data(repeating: 2, count: 9000), as: "sub/inner.bin")

        let direct = folder.entries()
        #expect(Set(direct.map(\.name)) == ["top.bin", "sub"])
        #expect(direct.first { $0.name == "sub" }?.isFolder == true)
        let top = try #require(direct.first { $0.name == "top.bin" })
        #expect(!top.isFolder)
        #expect(top.bytes >= 5000)
        #expect(top.modified != nil)

        let all = folder.entries(recursive: true)
        #expect(Set(all.map(\.name)) == ["top.bin", "sub", "sub/inner.bin"])
        let files = all.filter { !$0.isFolder }
        #expect(folder.totalBytes() == files.reduce(0) { $0 + $1.bytes })
        #expect(folder.totalBytes(recursive: false) == top.bytes)
    }

    @Test("読めない文書の写しは中身ごとに 1 つ(写しの名前の形・同じ中身で 2 回でも 1 つ・写せなければ nil)")
    func keepAsideKeepsOneCopyPerContent() throws {
        let temporary = try TemporaryDirectory("documents-keepaside")
        let folder = DocumentFolder(testRoot: temporary.file("place"))
        try folder.write(Data("broken 1".utf8), as: "settings.json")

        let first = try #require(folder.keepAside("settings.json"))
        #expect(first.hasPrefix("settings.unreadable-"))
        #expect(first.hasSuffix(".json"))
        #expect(folder.read(first) == Data("broken 1".utf8))
        // 元のファイルは残る。
        #expect(folder.read("settings.json") == Data("broken 1".utf8))
        #expect(folder.keepAside("settings.json") == first)
        #expect(folder.entries().filter { $0.name.hasPrefix("settings.unreadable-") }.count == 1)

        #expect(folder.keepAside("missing.json") == nil)
    }

    @Test("最終アクセスの印は 1 時間より新しければ動かさず、古ければ今にする")
    func touchRefreshesOnlyStaleStamps() throws {
        let temporary = try TemporaryDirectory("documents-touch")
        let folder = DocumentFolder(testRoot: temporary.file("place"))
        try folder.write(Data("x".utf8), as: "fresh.png")
        try folder.write(Data("x".utf8), as: "stale.png")
        let now = Date()
        let fresh = now.addingTimeInterval(-60)
        let stale = now.addingTimeInterval(-2 * DocumentFolder.accessStampRefreshInterval)
        try folder.setModified("fresh.png", to: fresh)
        try folder.setModified("stale.png", to: stale)

        folder.touchIfStale("fresh.png", now: now)
        folder.touchIfStale("stale.png", now: now)

        let modified = Dictionary(uniqueKeysWithValues: folder.entries().map { ($0.name, $0.modified) })
        let freshAfter = try #require(modified["fresh.png"] ?? nil)
        let staleAfter = try #require(modified["stale.png"] ?? nil)
        #expect(abs(freshAfter.timeIntervalSince(fresh)) < 1)
        #expect(abs(staleAfter.timeIntervalSince(now)) < 1)
    }

    @Test("刈り込みは上限を超えたら古いものから 8 割まで(直下だけ・下の階層まで)")
    func trimKeepsTheNewestWithinEightTenths() throws {
        let temporary = try TemporaryDirectory("documents-trim")
        let block = 4096
        func fill(_ folder: DocumentFolder) throws {
            for index in 0..<5 {
                let name = index < 3 ? "old\(index)" : "deep/old\(index)"
                try folder.write(Data(repeating: 0x41, count: block), as: name)
                try folder.setModified(name, to: Date(timeIntervalSinceReferenceDate: Double(index)))
            }
        }
        let recursive = DocumentFolder(testRoot: temporary.file("recursive"))
        try fill(recursive)
        recursive.trim(toFit: block * 5)
        #expect(recursive.entries(recursive: true).filter { !$0.isFolder }.count == 5)
        recursive.trim(toFit: block * 3)
        #expect(Set(recursive.entries(recursive: true).filter { !$0.isFolder }.map(\.name)) == ["deep/old3", "deep/old4"])

        // 直下だけを見る刈り込み(ページ一覧)は、下の階層のファイルを数えも消しもしない。
        let direct = DocumentFolder(testRoot: temporary.file("direct"))
        try fill(direct)
        direct.trim(toFit: block * 2, recursive: false)
        #expect(Set(direct.entries(recursive: true).filter { !$0.isFolder }.map(\.name))
            == ["old2", "deep/old3", "deep/old4"])
    }

    @Test("ページ一覧を全部消した後も置き場があり、使用量は 0 で、書いて読める")
    func pageListsComeBackEmptyAfterRemovingAll() async throws {
        let temporary = try TemporaryDirectory("documents-pagelists")
        let folder = DocumentFolder(testRoot: temporary.file("lists"))
        try folder.create()
        let cache = BookPageListCache(folder: folder)
        let entry = BookPageListCache.Entry(pages: [])
        await cache.store(entry, forBookID: "/架空/本.zip")
        #expect(await cache.pageList(forBookID: "/架空/本.zip") != nil)

        await cache.removeAll()
        #expect(FileManager.default.fileExists(atPath: folder.url.path))
        #expect(await cache.totalBytes() == 0)
        await cache.store(entry, forBookID: "/架空/本.zip")
        #expect(await cache.pageList(forBookID: "/架空/本.zip") != nil)
    }

    @Test("ページ一覧は、読めたときに「使った」印が付く(2027-01-01。以前は保存し直したときだけ)")
    func readingAPageListMarksItAsUsed() async throws {
        let temporary = try TemporaryDirectory("documents-pagelist-used")
        let folder = DocumentFolder(testRoot: temporary.file("lists"))
        try folder.create()
        let cache = BookPageListCache(folder: folder)
        await cache.store(BookPageListCache.Entry(pages: []), forBookID: "/架空/本.zip")
        let name = try #require(FileManager.default.contentsOfDirectory(atPath: folder.url.path).first)
        let file = folder.url.appendingPathComponent(name).path
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9 * 86400)], ofItemAtPath: file)
        #expect(await cache.pageList(forBookID: "/架空/本.zip") != nil)
        let marked = try #require(FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date)
        #expect(Date().timeIntervalSince(marked) < 3600)
    }

    // MARK: - 最新だけを保存する

    @Test("最新だけを保存する: 走っている間の頼みは最後の 1 つにまとめ、書かない・消すも選べ、失敗は done に届く")
    func saveLatestKeepsOnlyTheLastAndCanSkipOrRemove() async throws {
        let temporary = try TemporaryDirectory("documents-savelatest")
        let folder = DocumentFolder(testRoot: temporary.file("place"))
        let made = Mutex<[Int]>([])
        let onMain = Mutex(false)
        let gate = DispatchSemaphore(value: 0)
        let finished = DoneCounter(target: 10)

        for index in 0..<10 {
            folder.saveLatest("doc.json", make: {
                if Thread.isMainThread { onMain.withLock { $0 = true } }
                made.withLock { $0.append(index) }
                // 最初の頼みの書き込みを止めておき、その間に残りの 9 つを頼む。
                if index == 0 { gate.wait() }
                return .write(Data("\(index)".utf8))
            }, done: { _ in finished.hit() })
        }
        gate.signal()
        #expect(await finished.wait())
        #expect(made.withLock { $0 } == [0, 9])
        #expect(!onMain.withLock { $0 })
        #expect(folder.read("doc.json") == Data("9".utf8))

        // keep は書かない、remove は消す。
        let kept = DoneCounter(target: 1)
        folder.saveLatest("doc.json", make: { .keep }, done: { _ in kept.hit() })
        #expect(await kept.wait())
        #expect(folder.read("doc.json") == Data("9".utf8))
        let removed = DoneCounter(target: 1)
        folder.saveLatest("doc.json", make: { .remove }, done: { _ in removed.hit() })
        #expect(await removed.wait())
        #expect(!folder.exists("doc.json"))

        // 失敗は done に届く。
        struct Failure: Error {}
        let failure = Mutex<(any Error)?>(nil)
        let failed = DoneCounter(target: 1)
        folder.saveLatest("doc.json", make: { throw Failure() }, done: { error in
            failure.withLock { $0 = error }
            failed.hit()
        })
        #expect(await failed.wait())
        #expect(failure.withLock { $0 } is Failure)
    }

    // MARK: - 使用量の置き場

    @Test("リソースモニタの置き場は文書の窓口の置き場と同じ")
    @MainActor func appLocationsMatchTheFolders() {
        let locations = StorageUsageScanner.appLocations
        #expect(locations.thumbnailCacheDirectory == DocumentFolder.pageThumbnails?.url)
        #expect(locations.pageListCacheDirectory == DocumentFolder.pageLists?.url)
        #expect(locations.collectionCoverDirectory == DocumentFolder.collectionCovers.url)
        #expect(locations.collectionCoverSourceDirectory == DocumentFolder.collectionCoverSources.url)
        #expect(locations.collectionTileDirectory == DocumentFolder.collectionTiles?.url)
        #expect(locations.fileBrowserThumbnailCacheDirectory == DocumentFolder.browserThumbnails?.url)
        #expect(locations.smartLibraryCatalogDirectory == DocumentFolder.smartLibrary?.url)
        #expect(locations.metadataRulesDirectory == DocumentFolder.metadataRules.url)
    }
}

/// `done` が届いた回数が `target` に達するのを待つ(時間ではなく条件で待つ。docs/02「テストの待ち方」)。
nonisolated final class DoneCounter: Sendable {
    private let count = Mutex(0)
    private let target: Int

    init(target: Int) { self.target = target }

    func hit() { count.withLock { $0 += 1 } }

    func wait() async -> Bool {
        let target = target
        return await eventually { self.count.withLock { $0 } >= target }
    }
}
