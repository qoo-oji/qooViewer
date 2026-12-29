import Foundation
import Testing
@testable import qooViewer

/// 1 冊のページ数が増えたときの、取り込み・付け替え・鍵の直し・中身の一覧の時間(.claude/plans/remaining-common-parts-plan-2026-12-28.md の R10)。
/// ふつうの大きさ(500 ページ。くり返しの中央値)と 1 万ページ(1 回)を、前後で同じテストで比べる。時間は合否にしない。
@MainActor
@Suite(.serialized)
struct PagesPerBookTimingTests {
    @Test(arguments: [(pages: 500, rounds: 31), (pages: 10_000, rounds: 1)])
    func wholeBookWorkIsMeasured(pages n: Int, rounds: Int) throws {
        let library = try InMemoryLibrary(label: "pages-per-book-\(n)")
        defer { library.close() }
        let clock = ContinuousClock()
        func median(_ body: (Int) -> Void) -> Duration {
            (0..<rounds).map { round in
                library.records.waitForWrites()
                return clock.measure { body(round) }
            }.sorted()[rounds / 2]
        }
        func keys(_ folder: String) -> [String] { (0..<n).map { "\(folder)/\(String(format: "%05d", $0)).jpg" } }

        let books = (0..<rounds).map { round in
            let id = "/pages-per-book/a\(round)"
            return MangaBook(id: id, title: "a", sourceURL: URL(filePath: id), pages: keys(id).map {
                PageRef(id: $0, sortKey: $0, source: .file(URL(filePath: $0)), epubSpreadPosition: .left)
            })
        }
        let imported = median { library.layouts.importSourceLayoutIfNeeded(for: books[$0], recording: .kept) }
        #expect(library.layouts.pageOverrides(forBookID: books[0].id).count == n)

        let rekeyed = median {
            library.records.rekeyBooks([books[$0].id: "/pages-per-book/b\($0)"], in: [BookLayoutRow.self, PageLayoutRow.self, PageRotationRow.self])
        }
        #expect(library.layouts.pageOverrides(forBookID: "/pages-per-book/b0").count == n)

        let (stale, current) = (keys("/pages-per-book/old"), keys("/pages-per-book/new"))
        var repaired = 0
        let repair = median { _ in
            repaired = PageKeyRelocation.repairs(forStaleKeys: stale, bookID: "/pages-per-book/new", currentPageKeys: current).count
        }
        #expect(repaired == n)

        // 絵の無いフォルダが 1 つの本(絵が 1 つのフォルダの中・直下・半分ずつ)と、ページと同じ数の本。
        func contents(emptyFolders: Int, imagesIn folder: String = "z/", flat: Int = 0) throws -> Duration {
            let images = (0..<n).map { "\($0 < flat ? "" : folder)\(String(format: "%05d", $0)).jpg" }
            let paths = (0..<emptyFolders).map { "a\(String(format: "%05d", $0))/note.txt" } + images
            let order = Dictionary(uniqueKeysWithValues: images.enumerated().map { ($0.element, $0.offset) })
            var names: [String] = []
            let time = median { _ in
                names = ((try? FileSystem.onCurrentThread {
                    try BookInternalBrowsing.entries(
                        from: .archive(allPaths: paths, prefix: "", matchKeyPrefix: nil), pageOrder: order, access: $0)
                }) ?? []).map(\.displayName)
            }
            #expect(names.first == (flat > 0 ? "00000.jpg" : "z") && names.count == emptyFolders + flat + (flat < n ? 1 : 0))
            return time
        }
        let line = try "PAGESPERBOOKTIMING \(n): import \(imported), rekey \(rekeyed), repairs \(repair), "
            + "contents \(contents(emptyFolders: 1)), flat contents \(contents(emptyFolders: 1, flat: n)), half flat \(contents(emptyFolders: 1, flat: n / 2)), contents with empty folders \(contents(emptyFolders: n))"
        Attachment.record(Data(line.utf8), named: "PAGESPERBOOKTIMING-\(n).txt")
        print(line)
    }
}
