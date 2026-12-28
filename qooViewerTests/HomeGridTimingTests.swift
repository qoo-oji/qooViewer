import AppKit
import SwiftUI
import Testing

@testable import qooViewer

/// ホームのグリッド(HomeShelfGrid)に 1 万件を並べたときの、スクロールとキー 1 回ぶんの描き直しの時間とセルの組み立ての回数。
/// 前後を同じテストで比べる(.claude/plans/remaining-common-parts-plan-2026-12-28.md の R8)。時間は合否にしない。
@MainActor
@Suite(.serialized)
struct HomeGridTimingTests {
    private struct Item: Identifiable {
        let id = UUID()
    }

    @MainActor
    private final class Counter {
        var cells = 0
    }

    private struct Host: View {
        @ObservedObject var state: WelcomeLibraryState
        let items: [Item]
        let counter: Counter

        var body: some View {
            HomeShelfGrid(
                state: state, home: state, rows: items, order: { items.map(\.id) }, selection: $state.itemSelection,
                size: \.coverSize, sizeRange: WelcomeLibraryState.coverSizeRange, itemHeight: 100,
                scrollTracker: .init(verticalPadding: 24, rowSpacing: 16),
                cellImageBudget: .init(byteBudget: 96 * 1024 * 1024, memoryUsageRole: .collectionItemCells),
                scrollMemory: state.scrollMemory, scrollKey: "timing", name: { _ in "a" }, open: { _ in }, rowID: UUID.init(uuidString:)
            ) { _, _ in
                let _ = counter.cells += 1
                Color.gray.frame(height: 100)
            }
        }
    }

    @Test func tenThousandCoversAreScrolledAndSelected() throws {
        let suite = PreferencesSuite(label: "home-grid-timing")
        let state = WelcomeLibraryState(defaults: suite.defaults, restoresMode: false)
        let items = (0..<10_000).map { _ in Item() }
        let counter = Counter()
        let host = NSHostingView(rootView: Host(state: state, items: items, counter: counter)
            .environmentObject(suite.makePreferences()).environmentObject(AppearanceSettings(profile: .normal, defaults: suite.defaults)))
        let window = TestWindows.window(size: NSSize(width: 900, height: 700))
        window.contentView = host
        defer { window.close() }
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        for _ in 0..<20 { settle() }
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = try #require(scrollView(in: host))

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
