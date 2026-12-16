import Foundation
import SwiftData
import Testing
@testable import qooViewer

/// 段 11 の前後の計測(計画 docs/plans/db-stage11-book-lists-plan-2026-12-16.md の表 1 の 8)。
/// 前の数は 80e851be の上で同じテストを流して取る(母体の記録の作り方の 2 つの関数 `makeCorpus`・`prepareLaunchCorpus` だけが違う)。
/// 結果はテストの添付と標準出力の `S11TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
@MainActor
@Suite(.serialized)
struct BookListsTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S11TIMING " + line).utf8), named: "S11TIMING.txt")
        print("S11TIMING " + line)
    }

    /// 書き込みを測る母体の記録(保存する形で。段 11 の後は行の窓口の表)。
    private static func makeCorpus(_ library: InMemoryLibrary, _ temporary: TemporaryDirectory) -> MetadataCorpusStore {
        MetadataCorpusStore(records: library.records)
    }

    /// 起動の読みを測るため、`count` 冊を記録した保存データを作り、それを読む母体の記録を作る閉包を返す(段 11 の後は使い捨ての
    /// ストアへ行を書いて保存し、開き直した窓口で読む)。
    private static func prepareLaunchCorpus(
        count: Int, _ temporary: TemporaryDirectory
    ) throws -> () throws -> MetadataCorpusStore {
        let store = try DisposableStore("s11-launch-corpus")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert((0..<count).map { CorpusBookRow(bookID: "/s11-books/launch/\($0).cbz", inCollection: true) })
            #expect(records.waitForWrites())
        }
        let container = try store.openCurrent()
        return { [store] in
            withExtendedLifetime(store) { MetadataCorpusStore(records: Records(container: container)) }
        }
    }

    /// 履歴の記録 200 回(保持件数 200)にかかった時間。
    @Test func historyRecording() async throws {
        let suite = PreferencesSuite(label: "s11-history")
        suite.defaults.set(200.0, forKey: AppPreferences.recentFilesLimitDefaultsKey)
        let temporary = try TemporaryDirectory("s11-history")
        let library = try InMemoryLibrary(label: "s11-history")
        defer { library.close() }
        let store = RecentFilesStore(defaults: suite.defaults, records: library.metadata.records)
        let count = 200
        var urls: [URL] = []
        for index in 0..<count {
            let url = temporary.file("\(index).cbz")
            try Data().write(to: url)
            urls.append(url)
        }
        let clock = ContinuousClock()
        let total = await clock.measure {
            for url in urls { await store.recordInBackground(url: url).value }
        }
        #expect(store.entries.count == count)
        Self.report("history record x\(count): total \(total)")
    }

    /// 母体の記録: 1 万冊を写す・半分を入れ替えて写し直すメインの時間と、起動の読み(作って 1 度読む)の時間。
    @Test func corpusRecordingAndLaunchRead() async throws {
        let temporary = try TemporaryDirectory("s11-corpus")
        let library = try InMemoryLibrary(label: "s11-corpus")
        defer { library.close() }
        let corpus = Self.makeCorpus(library, temporary)
        let count = 10_000
        let first = Set((0..<count).map { "/s11-books/a/\($0).cbz" })
        let second = Set((0..<count).map { $0 % 2 == 0 ? "/s11-books/a/\($0).cbz" : "/s11-books/b/\($0).cbz" })
        let clock = ContinuousClock()
        let record = clock.measure { corpus.recordCollectionBooks(first) }
        let rerecord = clock.measure { corpus.recordCollectionBooks(second) }
        #expect(corpus.collectionBookIDs == second)
        Self.report("corpus record x\(count): main \(record), half replaced: main \(rerecord)")

        let makeLaunchCorpus = try Self.prepareLaunchCorpus(count: count, temporary)
        var read = 0
        let launch = try clock.measure {
            let store = try makeLaunchCorpus()
            read = store.collectionBookIDs.count
        }
        #expect(read == count)
        Self.report("corpus launch read x\(count): main \(launch)")
    }

    /// ライブラリ機能が OFF の間に 500 冊のレイアウトが変わったときのメインの時間。
    @Test func coverRedoRemembering() async throws {
        let suite = PreferencesSuite(label: "s11-redo")
        let library = try InMemoryLibrary(label: "s11-redo")
        defer { library.close() }
        let extractor = CollectionCoverExtractor(
            collectionStore: library.collections, coverStore: library.collectionCovers,
            layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults, isLibraryFeatureEnabled: false
        )
        defer { extractor.releaseResources() }
        let count = 500
        let clock = ContinuousClock()
        let total = clock.measure {
            for index in 0..<count {
                NotificationCenter.default.post(
                    name: .layoutDataDidChange, object: library.layouts, userInfo: ["bookID": "/s11-books/redo/\(index).cbz"])
            }
        }
        Self.report("cover redo remember x\(count): main \(total)")
    }
}
