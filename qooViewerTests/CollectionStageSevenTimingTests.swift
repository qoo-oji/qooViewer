import Foundation
import Testing
@testable import qooViewer

/// 段 7 の前後の計測(計画 docs/plans/db-stage7-relocation-plan-2026-12-15.md の表 6「表 1 の 4」)。コレクションの本の付け替えを
/// ストアの `updateItem`(前)から窓口の `rekeyBooks`(後)へ移すと、メインの仕事が変わるので同じテストで測る。
/// 結果はテストの添付と、手元で読むための標準出力の `S7TIMING` の行。時間は合否にしない(段 5 の計測と同じ決まり)。
@MainActor
@Suite(.serialized)
struct CollectionStageSevenTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S7TIMING " + line).utf8), named: "S7TIMING.txt")
        print("S7TIMING " + line)
    }

    /// コレクションの本 1 万件の中で、開いたときの付け替え 1 冊を 10 回と、アプリの中の移動 100 冊を 1 回。
    @Test func relocatingAmongTenThousandItems() throws {
        let library = try InMemoryLibrary(label: "s7-relocate")
        defer { library.close() }
        let store = library.collections
        let group = try #require(store.libraries.first)
        let pending = (0..<10_000).map {
            CollectionStore.PendingItem(
                url: URL(filePath: "/s7-books/\($0).cbz"), bookmarkData: Data(), title: "\($0)", identifier: nil
            )
        }
        _ = try #require(store.createCollection(name: "c", in: group, items: pending))
        let clock = ContinuousClock()

        let reconcile = clock.measure {
            for index in 0..<10 {
                let new = "/s7-moved/\(index).cbz"
                let book = MangaBook(id: new, title: "\(index)", sourceURL: URL(filePath: new), pages: [])
                store.reconcileBookIDIfMoved(book: book, candidates: ["/s7-books/\(index).cbz"], isDirectory: false)
            }
        }
        #expect(store.items(forBookID: "/s7-moved/0.cbz").first?.title == "0")

        var moves: [String: String] = [:]
        for index in 100..<200 { moves["/s7-books/\(index).cbz"] = "/s7-renamed/\(index).cbz" }
        let plan = BookRelocationPlan(bookIDs: moves, locators: [:], directoryBookIDs: [])
        let relocate = clock.measure { store.applyBookRelocation(plan) }
        #expect(store.items(forBookID: "/s7-renamed/150.cbz").first?.title == "150")

        Self.report("relocate10k: reconcile x10 \(reconcile), applyBookRelocation 100 \(relocate)")
    }
}
