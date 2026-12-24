import Foundation
import Testing
@testable import qooViewer

/// 段 8 の前後の計測(計画 .claude/plans/db-stage8-executor-plan-2026-12-16.md の表 6「表 1 の 8」)。保存をメインのコンテキストから
/// 窓口の実行者へ移すと、書き込みのときにメインがする仕事が変わるので、同じテストで測る。測るのはメインが書き込みの口で使った時間だけ
/// (後の形では保存はメインの外で進み、ここでは待たない)。結果はテストの添付と、手元で読むための標準出力の `S8TIMING` の行。
/// 時間は合否にしない(段 5・7 の計測と同じ決まり)。
@MainActor
@Suite(.serialized)
struct RecordExecutorTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S8TIMING " + line).utf8), named: "S8TIMING.txt")
        print("S8TIMING " + line)
    }

    /// 読書位置 1 万行の表で、ビューアと同じ書き方(ページ送り 1 回 = メインの処理 1 回に update 1 回)を 1,000 回、1 回の処理の中の
    /// update を 1,000 回、メタデータの一括登録 1 万件。ページ送りの分は保存の回数も数える(段 8 の後半で、ビューアの 0.4 秒の予約を外し
    /// 窓口が書いた回の終わりに保存するようにした ―― 保存の回数が変わる)。
    @Test func mainTimeForTenThousandSavedWrites() async throws {
        let library = try InMemoryLibrary(label: "s8-writes")
        defer { library.close() }
        let records = library.records
        let clock = ContinuousClock()

        let insert = clock.measure {
            records.insert((0..<10_000).map { ReadingStateRow(bookID: "/s8-books/\($0).cbz") })
        }
        let ids = (0..<1_000).compactMap { records.rows(ReadingStateRow.self, bookID: "/s8-books/\($0).cbz").first?.id }
        #expect(ids.count == 1_000)
        #expect(records.waitForWrites())

        let saves = library.countSaves()
        var viewer = Duration.zero
        for (page, id) in ids.enumerated() {
            viewer += clock.measure {
                records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = page }
            }
            // 待ち: ページ送り 1 回をメインの処理 1 回にする(窓口が回の終わりに予約した保存がここで送られる)。
            await Task.yield()
        }
        #expect(records.waitForWrites())
        let viewerSaves = saves.count
        let immediate = clock.measure {
            for (page, id) in ids.enumerated() {
                records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = page + 1 }
            }
        }
        let entries = (0..<10_000).map {
            BookMetadataStore.BatchEntry(bookID: "/s8-books/\($0).cbz", values: BookMetadataValues(title: "\($0)"), anchors: nil,
                                         fieldsVersion: BookMetadataRow.currentFieldsVersion, state: nil)
        }
        let registration = clock.measure { _ = library.metadata.upsertAll(entries) }
        #expect(records.rows(ReadingStateRow.self, bookID: "/s8-books/999.cbz").first?.row.lastPageIndex == 1_000)

        // 最後の保存(メタデータ 1 万件と同定の記録)は待たない。待つとメインを塞ぎ、CI では 26.5 秒のあいだ並んで走るほかのテストの
        // メインの条件待ちが締め切りを過ぎた(2026-12-16、run 49674288585)。測るのはメインが書き込みの口で使った時間だけ。
        Self.report("writes10k: insert 10k \(insert), viewer page turns x1000 \(viewer) saves \(viewerSaves), "
                     + "updates in one turn x1000 \(immediate), metadata upsertAll 10k \(registration)")
    }
}
