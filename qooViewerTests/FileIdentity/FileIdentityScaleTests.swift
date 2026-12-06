import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 同定の記録を何千冊ぶん扱う経路が、メインアクターで冊数ぶんの重い仕事(保存・SwiftData の属性の読み出し)をしないこと
/// (2026-12-06、段 2 の実機確認で 1 万冊の登録が 10 分を超え、確かめの準備がメインを 1.7 秒塞いだ ―― メモリの
/// main-thread-cost-check-per-function)。保存の回数は数えて確かめ、かかった時間は記録に残す(CI の速さは揃わないので、時間では落とさない)。
@MainActor
struct FileIdentityScaleTests {
    private static let count = 3000

    private func record(_ label: String, _ start: ContinuousClock.Instant) {
        let elapsed = ContinuousClock.now - start
        print("FileIdentityScale \(label): \(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) ms for \(Self.count)")
    }

    @Test("何千冊をコレクションへ足しても、同定の記録の保存は冊数ぶん走らない。確かめでも同じ")
    func addingAndRefreshingManyBooksSavesOnce() async throws {
        let library = try InMemoryLibrary(label: "identity-scale-add")
        defer { library.close() }
        let temporary = try TemporaryDirectory("identity-scale-add")
        var urls: [URL] = []
        for index in 0..<Self.count {
            let url = temporary.file("b\(index).cbz")
            try Data("x".utf8).write(to: url)
            urls.append(url)
        }
        let pending = await CollectionStore.makePendingItems(for: urls)
        #expect(pending.count == Self.count)
        let target = try #require(library.collections.libraries.first)
        let saves = library.fileRecords.saveCount
        var start = ContinuousClock.now
        let collection = try #require(library.collections.createCollection(name: "Many", in: target, items: pending))
        record("createCollection (main)", start)
        #expect(collection.items.count == Self.count)
        #expect(library.fileRecords.saveCount == saves)
        #expect(library.fileRecords.allPaths.count == Self.count)

        start = ContinuousClock.now
        library.collections.scheduleExistenceRefresh()
        record("refresh preparation (main)", start)
        await library.collections.settleExistenceRefresh()
        record("refresh total", start)
        #expect(library.fileRecords.saveCount == saves)
        #expect(library.collections.missingBookSweep().isEmpty)
    }

    @Test("既存の行からの写し取りと、記録の索引の読み直しは、何千冊でも 1 回の保存で済む")
    func seedingAndIndexingManyRows() async throws {
        let library = try InMemoryLibrary(label: "identity-scale-seed")
        defer { library.close() }
        let context = library.context
        var bookIDs: Set<String> = []
        for index in 0..<Self.count {
            let bookID = "/scale/book-\(index).cbz"
            bookIDs.insert(bookID)
            let layout = BookLayoutSettings(bookID: bookID)
            layout.bookmarkData = Data([UInt8(index % 256)])
            context.insert(layout)
            context.insert(Bookmark(bookID: bookID, pageIndex: 0, name: "p", bookmarkData: Data([1])))
        }
        try context.save()

        var start = ContinuousClock.now
        let items = await FileRecordSeed.items(knownBookIDs: bookIDs, modelContext: context, folders: [], history: [])
        record("seed items (main)", start)
        start = ContinuousClock.now
        #expect(await library.fileRecords.seedIfEmpty(items) == Self.count)
        record("seed insert (main)", start)
        #expect(library.fileRecords.saveCount == 1)

        // 次の起動と同じく、索引を表から読み直す(新しいストアで最初に引く)。
        let reopened = FileRecordStore(modelContext: context)
        start = ContinuousClock.now
        #expect(reopened.probe(forPath: "/scale/book-0.cbz") != nil)
        record("index build (main)", start)
    }

    @Test("2 万件の記録の判定の回で、メインに載る仕事は 1 秒を大きく下回る(材料の写しと答えの反映だけ。計測の口 lastJudgementMainCost)")
    func judgingManyRecordsKeepsTheMainActorFree() async throws {
        // 起動・アプリへの切り替え・着脱のたびに全部の記録を判定する(段 3d)。メインの負担を見積もりでなく測る(2026-12-06、利用者の
        // 指示「CI で可能な限り検証する」)。見込みは数十 ms(Debug・CI の混んだ機で数倍)。**上限は桁の崩れだけを捕まえる値**
        // (この型の「時間では落とさない」の例外 ―― 冊数ぶんの属性の読み出し・保存が入ると秒の単位になる)。
        let library = try InMemoryLibrary(label: "identity-scale-judge")
        defer { library.close() }
        let records = library.fileRecords
        let total = 20_000
        for index in 0..<total {
            records.register(FileRegistration.Facts(
                path: "/scale/judge/book-\(index).cbz", isDirectory: false, bookmark: nil, node: nil), saving: false)
        }
        records.save()
        // ファイルに触らない判定(FileIO の上の時間はここでは見ない)。
        records.judgeProbe = { _, _ in .present }
        let saves = records.saveCount

        records.scheduleJudgement()
        await records.waitForJudgement()
        let cost = records.lastJudgementMainCost
        print("FileIdentityScale judgement main cost: \(cost) for \(total)")

        #expect(records.judgementPassCount == 1)
        #expect(records.statusByPath.count == total)
        #expect(records.saveCount == saves, "判定は保存しない(付け替えが無ければ)")
        #expect(cost < .seconds(1))
    }

    @Test("何千冊の保存データの書き出し・読み込みでも、同定の記録の保存は冊数ぶん走らない(書き出しは 0 回、読み込みの登録は 1 回)")
    func exportingAndImportingManyBooksSavesOnce() async throws {
        let library = try InMemoryLibrary(label: "identity-scale-backup")
        defer { library.close() }
        let temporary = try TemporaryDirectory("identity-scale-backup")
        for index in 0..<Self.count {
            let url = temporary.file("b\(index).cbz")
            try Data("x".utf8).write(to: url)
            library.context.insert(BookReadingState(bookID: url.path, lastPageIndex: 1))
        }
        try library.context.save()
        let saves = library.fileRecords.saveCount
        var start = ContinuousClock.now
        let (file, _) = await library.buildExportFile(.everything)
        record("backup export", start)
        #expect(file.readingStates?.count == Self.count)
        #expect(library.fileRecords.saveCount == saves)

        for state in try library.context.fetch(FetchDescriptor<BookReadingState>()) { library.context.delete(state) }
        try library.context.save()
        var policies = LibraryImportExportService.ImportPolicies.all(.ignore)
        policies.readingStates = .merge
        start = ContinuousClock.now
        _ = await library.apply(file, policies: policies)
        record("backup import", start)
        #expect(try library.context.fetch(FetchDescriptor<BookReadingState>()).count == Self.count)
        #expect(library.fileRecords.saveCount == saves + 1)
        #expect(library.fileRecords.allPaths.count == Self.count)
    }
}
