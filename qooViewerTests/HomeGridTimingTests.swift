import AppKit
import Testing

@testable import qooViewer

/// ホームのグリッド(HomeShelfGrid)に 1 万件を並べたときの、スクロールとキー 1 回ぶんの描き直しの時間とセルの組み立ての回数。
/// 前後を同じテストで比べる(.claude/plans/remaining-common-parts-plan-2026-12-28.md の R8)。時間は合否にしない。
@MainActor
@Suite(.serialized)
struct HomeGridTimingTests {
    @Test func tenThousandCoversAreScrolledAndSelected() throws {
        let grid = try HomeGridHost(itemCount: 10_000)
        defer { grid.close() }
        let (scroll, state, items, counter) = (grid.scroll, grid.state, grid.model.items, grid.counter)
        func settle() { grid.settle() }

        let clock = ContinuousClock()
        counter.cells = 0
        let scrolled = clock.measure {
            for step in 1...100 {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 50))
                scroll.reflectScrolledClipView(scroll.contentView)
                settle()
            }
        }
        #expect(scroll.contentView.bounds.minY == 5_000)
        let scrolledCells = counter.cells
        counter.cells = 0
        let selected = clock.measure {
            for index in 0..<50 {
                state.itemSelection.select(items[index].id)
                settle()
            }
        }
        let line = "HOMEGRIDTIMING scroll x100 \(scrolled) cells \(scrolledCells), select x50 \(selected) cells \(counter.cells)"
        Attachment.record(Data(line.utf8), named: "HOMEGRIDTIMING.txt")
        print(line)
    }
}
