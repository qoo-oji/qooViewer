import Foundation
import Testing

@testable import qooViewer

/// レイアウトの窓口が値を返すようにしたこと(2026-12-08、保存データの読み書きの共通化の段 5c ―― 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md
/// §3)で見え方が変わらないことを、入口から確かめる。
@MainActor
struct LayoutValueEntryTests {
    @Test("段 5c: ビューアの表示モード・読み方向の切り替えは、ほかの所が書いた上書きを読み直しを待たずに見る(以前は行そのものを持っていたのでその場で見えた)")
    func togglesSeeOverridesWrittenElsewhereBeforeTheReload() async throws {
        let harness = try ViewerHarness(label: "layout-value-toggle")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let viewer = await harness.open(book)
        let layouts = harness.library.layouts

        // ほかの所(編集ウインドウなど)が上書きを書いた直後、ビューアの読み直し(まとめる間隔の後)より前に切り替える。
        // 上書きはビューアの今の値と同じにする(違う値だと、書かなくても行が期待の値に見えてしまう ―― 段 5c のレビュー R5c-10)。
        let mode = viewer.displayMode
        layouts.setForcedDisplayMode(for: book, mode)
        viewer.toggleDisplayMode()
        let expectedMode: DisplayMode = mode == .spread ? .single : .spread
        #expect(layouts.bookLayoutSettings(forBookID: book.id)?.forcedDisplayMode == expectedMode, "上書きがあるのに切り替えを書かなかった")

        let direction = viewer.readingDirection
        layouts.setReadingDirectionOverride(for: book, direction)
        viewer.toggleReadingDirection()
        let expectedDirection: ReadingDirection = direction == .rightToLeft ? .leftToRight : .rightToLeft
        #expect(layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == expectedDirection,
                "上書きがあるのに切り替えを書かなかった")
        await viewer.settle()
    }

    @Test("段 5c: 中身の差し替えを確かめている間の切り替えは、行の上書きを書き換えない(以前は確認中に持つ値が空で書かなかった ―― 監査 V-13、レビュー R5c-1)")
    func togglesDuringAPendingReplacementLeaveTheRowAlone() async throws {
        let harness = try ViewerHarness(label: "layout-value-pending")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 4)
        let layouts = harness.library.layouts
        layouts.setForcedDisplayMode(for: book, .spread)
        layouts.setReadingDirectionOverride(for: book, .rightToLeft)
        // ページが増えた(枚数が変わったので「差し替えられた」と判断される)。
        try FileManager.default.copyItem(
            at: book.sourceURL.appendingPathComponent("p04.png"), to: book.sourceURL.appendingPathComponent("p05.png")
        )
        let replaced = try await harness.reloadBook()
        let viewer = await harness.open(replaced)
        #expect(viewer.pendingLayoutReplacementStatus != nil)

        viewer.toggleDisplayMode()
        viewer.toggleReadingDirection()
        await viewer.settle()
        let row = try #require(layouts.bookLayoutSettings(forBookID: book.id))
        #expect(row.forcedDisplayMode == .spread, "確認中に表示モードの上書きを書き換えた")
        #expect(row.readingDirectionOverride == .rightToLeft, "確認中に読み方向の上書きを書き換えた")
    }

    @Test("段 5c: 窓口が返すのは値の写し。書いた後は取り直すと新しい値で、取った値は変わらない")
    func valuesAreSnapshots() async throws {
        let library = try InMemoryLibrary(label: "layout-value-snapshot")
        defer { library.close() }
        let book = MangaBook(id: "/架空/layout-value/book.cbz", title: "b", sourceURL: URL(filePath: "/架空/layout-value/book.cbz"), pages: [])
        library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        let before = try #require(library.layouts.bookLayoutSettings(forBookID: book.id))
        library.layouts.setReadingDirectionOverride(for: book, .rightToLeft)
        #expect(before.readingDirectionOverride == .leftToRight)
        #expect(library.layouts.bookLayoutSettings(forBookID: book.id)?.readingDirectionOverride == .rightToLeft)
        // 目的に絞った口は値と同じ答え。
        library.layouts.setCoverCropAnchor(forBookID: book.id, anchors: nil, anchor: .center)
        #expect(library.layouts.coverCropAnchor(forBookID: book.id) == library.layouts.bookLayoutSettings(forBookID: book.id)?.coverCropAnchor)
        #expect(library.layouts.hasSettingsRow(forBookID: book.id))
        #expect(!library.layouts.hasPageOverrides(forBookID: book.id))
        #expect(library.layouts.layoutUpdatedAt(forBookID: book.id) == library.layouts.bookLayoutSettings(forBookID: book.id)?.updatedAt)
        // ページ順・除外・ページの指定の有無(段 5c のレビュー R5c-10)。
        library.layouts.setPageOrderOverride(for: book, ["b", "a"])
        #expect(library.layouts.pageOrderOverride(forBookID: book.id) == ["b", "a"])
        #expect(library.layouts.pageOrderOverride(forBookID: book.id) == library.layouts.bookLayoutSettings(forBookID: book.id)?.pageOrderOverride)
        library.layouts.setPageLayoutState(for: book, pageKey: "a", state: .excluded)
        #expect(library.layouts.hasPageOverrides(forBookID: book.id))
        #expect(library.layouts.excludedPageKeys(forBookID: book.id) == ["a"])
        let level = try #require(library.layouts.bookLevelLayout(forBookID: book.id))
        #expect(level.readingDirection == .rightToLeft)
        #expect(level.pageOrder == ["b", "a"])
    }
}
