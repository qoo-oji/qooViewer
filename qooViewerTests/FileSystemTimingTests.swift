import Foundation
import QooMetaKit
import Synchronization
import Testing
@testable import qooViewer

/// ファイルシステムの窓口の段 1(実行の場)の前後の計測(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 1 の 10)。
/// 前の数は段 1 の前の作業ツリーで同じテストを流して取る(下の「前後で違う所」の関数だけが違う)。
/// 結果はテストの添付と標準出力の `S1TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
/// `TemporaryFileStore` のこのプロセスのセッションのフォルダを消すので、このスイートだけを流す(-only-testing)。
@MainActor
@Suite(.serialized)
struct FileSystemTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S1TIMING " + line).utf8), named: "S1TIMING.txt")
        print("S1TIMING " + line)
    }

    // MARK: - 前後で違う所

    private static func runOnFileThread(_ body: @escaping @Sendable () -> Void) async {
        await FileSystem.run { _ in body() }
    }

    private static func runInContainerLanes(_ body: @escaping @Sendable () -> Void) async {
        await FileSystem.run(touching: .appContainerOnly) { _ in body() }
    }

    /// 規則のストアを作り、読み終えるまで待つ。返すのはメインで費やした時間(作る所と、読み終えて効かせる所)。
    private static func makeRulesStore(_ document: DocumentRef) async -> (store: MetadataRulesStore, main: Duration) {
        var store: MetadataRulesStore?
        let create = ContinuousClock().measure { store = MetadataRulesStore(document: document, legacyDefaults: nil) }
        let total = await ContinuousClock().measure { await store!.waitUntilLoaded() }
        report("rules: create on main \(create), until loaded \(total)")
        return (store!, create)
    }

    /// 下書きを読み、DB へ移す。返すのは移し終えるまでの時間(メインの外で読む・消す間を含む)。
    private static func migrateDrafts(_ document: DocumentRef, library: InMemoryLibrary) async -> Duration {
        await ContinuousClock().measure {
            let store = MetadataDraftStore(document: document)
            await store.migrate(into: library.metadata, records: library.records, rules: library.metadataRules.rules)
        }
    }

    /// corpus.json を移す。返すのは移し終えるまでの時間(メインの外で読む・消す間を含む)。
    private static func migrateCorpus(_ document: DocumentRef, library: InMemoryLibrary, suite: PreferencesSuite) async -> Duration {
        await ContinuousClock().measure {
            BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)
            await BookListMigration.migrateCorpus(records: library.records, document: document)
        }
    }

    /// 表紙の分離の移行(抽出の司会役を作る)。返すのはメインで費やした時間(作る所)。
    private static func makeExtractor(_ library: InMemoryLibrary, suite: PreferencesSuite)
        async -> (extractor: CollectionCoverExtractor, main: Duration) {
        var extractor: CollectionCoverExtractor?
        let main = ContinuousClock().measure {
            extractor = CollectionCoverExtractor(
                collectionStore: library.collections, coverStore: library.collectionCovers,
                layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults)
        }
        let total = await ContinuousClock().measure { await extractor!.waitUntilPrepared() }
        report("shelf cover separation: create on main \(main), until prepared \(total)")
        return (extractor!, main)
    }

    /// 終了の時の片付け(セッションの一時フォルダと、予約した全削除)。返すのはメインが待った時間(メインはファイルに触らない)。
    private static func cleanUpAtTermination(
        suite: PreferencesSuite, folders: [DocumentFolder], storeURL: URL, sessionDirectory: URL
    ) -> Duration {
        ContinuousClock().measure {
            QooViewerApp.cleanUpAtTermination(
                defaults: suite.defaults, storeURL: storeURL, folders: folders,
                replaceBackups: DocumentRef(folder: folders[0], name: "replace-backups.json"), sessionDirectory: sessionDirectory)
        }
    }

    // MARK: - 実行の場

    /// 1 万件の投入にかかった時間と、同時に走った数の最大・使ったスレッドの数(投入ごとに新しい実行先・決まった 4 本の実行先)。
    @Test func tenThousandSubmissions() async throws {
        let temporary = try TemporaryDirectory("s1-run")
        let file = temporary.file("probe")
        try Data("x".utf8).write(to: file)
        let path = file.path
        for (label, lanes) in [("anyVolume", false), ("appContainerOnly", true)] {
            let counter = ConcurrencyCounter()
            let count = 10_000
            let elapsed = await ContinuousClock().measure {
                await withTaskGroup(of: Void.self) { group in
                    for _ in 0..<count {
                        group.addTask {
                            let body: @Sendable () -> Void = {
                                counter.enter()
                                var info = stat()
                                _ = stat(path, &info)
                                counter.leave()
                            }
                            if lanes { await Self.runInContainerLanes(body) } else { await Self.runOnFileThread(body) }
                        }
                    }
                }
            }
            Self.report("\(label) x\(count): \(elapsed), peak concurrent \(counter.peak), threads \(counter.threads)")
        }
    }

    // MARK: - 起動の読み込み(表 2 の 6)

    @Test func launchLoads() async throws {
        let temporary = try TemporaryDirectory("s1-launch")
        let count = 10_000

        // 規則: スタンプ 1 万件(実物の settings.json は 73 バイト ―― 大きいほうの上限の目安)。
        let rulesFolder = DocumentFolder(testRoot: temporary.file("rules"))
        struct StoredRules: Encodable { var rulesDiff = ""; var stamps: [MetadataStamp]; var excludedFolders: [String] = [] }
        let stamps = (0..<count).map { MetadataStamp(name: "s\($0)", values: [.title: ["t\($0)"]]) }
        try rulesFolder.write(try JSONEncoder().encode(StoredRules(stamps: stamps)), as: "settings.json")
        let (rules, rulesMain) = await Self.makeRulesStore(DocumentRef(folder: rulesFolder, name: "settings.json"))
        #expect(rules.stamps.count == count)
        Self.report("rules (\(count) stamps): main \(rulesMain)")

        // 下書き 1 万件。
        let library = try InMemoryLibrary(label: "s1-launch")
        defer { library.close() }
        let draftsFolder = DocumentFolder(testRoot: temporary.file("drafts"))
        let draft = MetadataDraftStore.Draft(
            confirmation: .notInSeries(fields: ConfirmedFields([.title: ["架空の題"]])), preset: nil)
        let drafts = Dictionary(uniqueKeysWithValues: (0..<count).map { ("/s1-books/\($0).cbz", draft) })
        try draftsFolder.write(try JSONEncoder().encode(drafts), as: "drafts.json")
        let draftsMain = await Self.migrateDrafts(DocumentRef(folder: draftsFolder, name: "drafts.json"), library: library)
        #expect(library.metadata.record(forBookID: "/s1-books/0.cbz") != nil)
        Self.report("drafts (\(count)): main \(draftsMain)")

        // corpus.json 1 万件。
        let suite = PreferencesSuite(label: "s1-launch")
        defer { withExtendedLifetime(suite) {} }
        let corpusFolder = DocumentFolder(testRoot: temporary.file("corpus"))
        let ids = (0..<count).map { "\"/s1-books/\($0).cbz\"" }.joined(separator: ",")
        try corpusFolder.write(Data(#"{"version":1,"collectionBookIDs":[\#(ids)],"smartLibrary":{}}"#.utf8), as: "corpus.json")
        let corpusMain = await Self.migrateCorpus(DocumentRef(folder: corpusFolder, name: "corpus.json"), library: library, suite: suite)
        #expect(MetadataCorpusStore(records: library.records).collectionBookIDs.count == count)
        Self.report("corpus (\(count)): main \(corpusMain)")
    }

    /// 表紙の分離の一度きりの移行(1,000 冊。失われた外部カバーの指定を、棚の絵ごと引き取る)。
    @Test func shelfCoverSeparation() async throws {
        let library = try InMemoryLibrary(label: "s1-separation")
        defer { library.close() }
        let suite = PreferencesSuite(label: "s1-separation")
        defer { withExtendedLifetime(suite) {} }
        suite.defaults.set(CollectionCoverExtractor.coverStorageGeneration, forKey: "qooViewer.collections.coverStorageGeneration")
        let temporary = try TemporaryDirectory("s1-separation")
        let count = 1_000
        var pending: [CollectionStore.PendingItem] = []
        for index in 0..<count {
            let url = temporary.file("b\(index)")
            try FixtureFolder.make(at: url, pages: [.init("001.png", number: 1)])
            pending.append(try #require(CollectionStore.makePendingItem(for: url)))
        }
        let shelf = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(name: "Shelf", in: shelf, items: pending))
        let image = PageImageFactory.cgImage(number: 7)
        for item in library.collections.items(in: collection) {
            try await library.collectionCovers.write(image, for: item.id)
            library.collections.setCoverStatus(.ready, aspect: 1, for: item)
            library.layouts.setCoverPageKey(
                forBookID: item.bookID, anchors: .probe(URL(fileURLWithPath: item.bookID)), pageKey: "001.png", displayName: "001.png")
            let id = try #require(library.records.rows(BookLayoutRow.self, bookID: item.bookID).first?.id)
            library.records.update(BookLayoutRow.self, id: id) { settings in
                settings.coverPageKey = nil
                settings.coverPageDisplayName = nil
                settings.externalCoverBookmarkData = Data([0xAB, 0xCD])
                settings.externalCoverFileName = "cover.webp"
            }
        }
        let (extractor, main) = await Self.makeExtractor(library, suite: suite)
        defer { extractor.releaseResources() }
        await extractor.waitUntilIdle()
        let moved = library.collections.items(in: collection)
            .filter { library.layouts.bookLayoutSettings(forBookID: $0.bookID)?.shelfCoverImageFileName != nil }.count
        #expect(moved == count)
        Self.report("shelf cover separation (\(count)): main \(main)")
    }

    // MARK: - フォルダの許可(段 3、表 2 の 2・15)

    /// ローカルの許可 1,000 件で起動したとき(ストアを作る)のメインの時間と、全部が開くまでの時間。許可を 1 件足す時間(足し終えるまで)。
    @Test func folderAccessLaunch() async throws {
        let count = 1_000
        let temporary = try TemporaryDirectory("s3-folder-access")
        let suite = PreferencesSuite(label: "s3-folder-access")
        defer { withExtendedLifetime(suite) {} }
        let seed = FolderAccessStore(defaults: suite.defaults)
        var addTotal = Duration.zero
        for index in 0..<count {
            let folder = try temporary.directory("granted-\(index)")
            addTotal += await ContinuousClock().measure { _ = await seed.add(url: folder) }
        }
        var store: FolderAccessStore?
        let create = ContinuousClock().measure { store = FolderAccessStore(defaults: suite.defaults) }
        let untilOpen = await ContinuousClock().measure { await store!.waitForPendingResolutions() }
        #expect(store!.entries.count == count)
        Self.report("folder access (\(count) local grants): create on main \(create), until all open \(untilOpen), add total \(addTotal)")
    }

    // MARK: - 終了(表 2 の 7)

    /// セッションの一時フォルダ 1 万ファイルと、予約した全削除(置き場 1 万ファイル)。
    @Test func termination() async throws {
        let count = 10_000
        // セッションの一時フォルダは自分の一時フォルダの中に作って渡す(テストのホストの本物を消すと、並んで走るほかのテストの
        // 一時ファイルまで消える ―― 2026-12-18 の点検。terminationCleanupOffMain と同じ渡し方)。
        let temporary = try TemporaryDirectory("s1-termination")
        let session = temporary.file("session")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        for index in 0..<count {
            try Data("x".utf8).write(to: session.appendingPathComponent("\(index).tmp"))
        }
        let folder = DocumentFolder(testRoot: temporary.file("caches"))
        for index in 0..<count { try folder.write(Data("x".utf8), as: "\(index).bin") }
        let suite = PreferencesSuite(label: "s1-termination")
        defer { withExtendedLifetime(suite) {} }
        suite.defaults.set(true, forKey: QooViewerApp.pendingStoreResetDefaultsKey)
        suite.defaults.set(true, forKey: QooViewerApp.pendingFullResetDefaultsKey)
        let main = Self.cleanUpAtTermination(
            suite: suite, folders: [folder], storeURL: temporary.file("store/default.store"), sessionDirectory: session)
        #expect(!FileManager.default.fileExists(atPath: session.path))
        #expect(!folder.exists("0.bin"))
        Self.report("termination (\(count) session files + \(count) reset files): main \(main)")
    }
}

/// 同時に走った数の最大と、使ったスレッドの数。
nonisolated private final class ConcurrencyCounter: Sendable {
    private let state = Mutex((running: 0, peak: 0, threads: Set<UInt64>()))

    func enter() {
        var id: UInt64 = 0
        pthread_threadid_np(nil, &id)
        state.withLock {
            $0.running += 1
            $0.peak = max($0.peak, $0.running)
            $0.threads.insert(id)
        }
    }

    func leave() { state.withLock { $0.running -= 1 } }
    var peak: Int { state.withLock { $0.peak } }
    var threads: Int { state.withLock { $0.threads.count } }
}
