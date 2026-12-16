import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の窓口の大きな表の計測(1 万行のブックマーク・5 万行のメタデータ。段 1・段 4 の計測で、もとは RecordsTests にあった)。
/// どちらも量る読みの間メインを何秒もふさぐ(以前の読みはメインのコンテキストで、窓口の最初の読みは実行者を待つ)ので、CI では
/// 並んで走るほかのテストと分けて流す(.github/workflows/build.yml の「Timing tests」。2026-12-16、run 49731578492 では
/// 5 万行の読みの間に FinderTagStoreTests の 10 秒の期限が切れた)。手元の全体のテストでは今まで通りほかと一緒に走る。
@MainActor
@Suite(.serialized)
struct RecordsTimingTests {
    /// 開き直した窓口(前の窓口とコンテナは呼び出し側が手放してあること)。
    private func reopen(_ store: DisposableStore) throws -> (ModelContainer, Records) {
        let container = try store.openCurrent()
        return (container, Records(container: container))
    }

    @Test("1 万行のブックマークの写しを最初に読む時間(メインで)")
    func firstLoadOfTenThousandBookmarks() async throws {
        let store = try DisposableStore("records-bookmark-10k")
        // 行を作るのはメインの外で(下の `fillOffMain` のコメント)。
        try await Self.fillOffMain(try store.openCurrent()) { context in
            for index in 0..<10_000 {
                context.insert(
                    Bookmark(bookID: "/books/\(index % 500)", pageIndex: index, pageKey: "\(index).jpg", name: "\(index)"))
            }
        }
        let (_, records) = try reopen(store)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = records.rows(BookmarkRow.self, bookID: "/books/0") }
        // 計測値は結果に残す(合否は CI の遅い VM でも越えない上限だけで見る)。
        print("RecordsTests: first load of 10k bookmarks took \(elapsed)")
        #expect(records.all(BookmarkRow.self).count == 10_000)
        #expect(elapsed < .seconds(5))
    }

    @Test("5 万行のメタデータ: 窓口の写しを最初に読む時間を、以前の init の読み(全件を取って本の鍵だけ読む)と並べる")
    func firstLoadOfFiftyThousandMetadataRows() async throws {
        let store = try DisposableStore("records-metadata-50k")
        // 行を作るのはメインの外で(下の `fillOffMain` のコメント)。
        try await Self.fillOffMain(try store.openCurrent()) { context in
            for index in 0..<50_000 {
                let model = BookMetadata(bookID: "/books/\(index)", title: "題 \(index)")
                model.author = "著者 \(index % 300)"
                model.series = "シリーズ \(index % 2000)"
                model.seriesIndex = "\(index % 30)"
                context.insert(model)
            }
        }
        let clock = ContinuousClock()
        // 以前の起動(段 4 の前)を同じ順でなぞる: init(全件を取り、本の鍵と更新日で選んだ辞書を作る)→ 刈り込み(選んだ行の 4 列を読む)。
        let before: Duration
        let beforePrune: Duration
        let beforeRecords: Duration
        do {
            let container = try store.openCurrent()
            var byBookID: [String: BookMetadata] = [:]
            before = try clock.measure {
                for model in try container.mainContext.fetch(FetchDescriptor<BookMetadata>()) {
                    if let chosen = byBookID[model.bookID], chosen.updatedAt >= model.updatedAt { continue }
                    byBookID[model.bookID] = model
                }
            }
            beforePrune = clock.measure {
                _ = byBookID.values.filter { !$0.isLocked && $0.editsData == nil && $0.ruleSet == nil && !$0.didImportSourceMetadata }
            }
            // その後のメタデータ生成の 1 回目の `allRecords()`(以前は選んだ行の欄をここで読んでいた。値の型を経るので列は少し多めに読む)。
            beforeRecords = clock.measure {
                _ = Dictionary(uniqueKeysWithValues: byBookID.map { ($0.key, BookMetadataRow(model: $0.value).record) })
            }
        }
        // 段 4 の init: 窓口の写しを作って本の鍵を集める。
        let container = try store.openCurrent()
        let records = Records(container: container)
        let after = clock.measure {
            _ = BookMetadataStore(rows: records)
        }
        let metadata = BookMetadataStore(rows: records)
        // 起動のすぐ後に同じ流れで呼ばれる刈り込み(以前はここで全行の欄を初めて読んでいた。段 4 からは写しを読むだけ)。
        let prune = clock.measure { _ = metadata.pruneParsedOnlyRows(keeping: [], keepingFolders: []) }
        let records50k = clock.measure { _ = metadata.allRecords() }
        print("RecordsTests: 50k metadata rows — first allRecords(): before \(beforeRecords), stage 4 \(records50k); "
              + "launch total: before \(before + beforePrune + beforeRecords), stage 4 \(after + prune + records50k)")
        // 計測値は結果に残す(合否は CI の遅い VM でも越えない上限だけで見る。手元の比較は計画の「段 4 の中身」)。
        print("RecordsTests: 50k metadata rows — before: init \(before) + prune \(beforePrune) = \(before + beforePrune); "
              + "stage 4: init \(after) + prune \(prune) = \(after + prune)")
        #expect(after < .seconds(15))
    }

    /// 計測の前に何万行も作って保存するのは、メインの外の自分のコンテキストで行う(2026-12-16)。以前はメインのコンテキストで作り、
    /// CI ではメインを 36〜54 秒ふさいだ ―― その間、並んで走るほかのテストの `eventuallyHere` が期限を越え、ふさがりが解けた直後の
    /// 1 回の確かめで落ちた(run 49674288585 の HomeInspectorTagsModelTests、49681303728 の RecordsTests)。量るのは作った後の読みだけ。
    @concurrent
    nonisolated private static func fillOffMain(_ container: ModelContainer, _ fill: @Sendable (ModelContext) -> Void) async throws {
        let context = ModelContext(container)
        fill(context)
        try context.save()
    }
}
