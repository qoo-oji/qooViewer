import AppKit
import Combine
import SwiftUI
import Testing

@testable import qooViewer

/// 画面に出ないウインドウに `HomeShelfGrid` を置く(並びと場面は後から替えられる)。
@MainActor
final class HomeGridHost {
    struct Item: Identifiable {
        let id = UUID()
    }

    final class Counter {
        var cells = 0
    }

    final class Model: ObservableObject {
        @Published var items: [Item]
        @Published var scrollKey = "a"

        init(itemCount: Int) { items = (0..<itemCount).map { _ in Item() } }
    }

    private struct Grid: View {
        @ObservedObject var state: WelcomeLibraryState
        @ObservedObject var model: Model
        let counter: Counter
        let tracker: PanelListScrollTracker

        var body: some View {
            HomeShelfGrid(
                state: state, home: state, rows: model.items, order: { model.items.map(\.id) }, selection: $state.itemSelection,
                size: \.coverSize, sizeRange: WelcomeLibraryState.coverSizeRange, itemHeight: 100, scrollTracker: tracker,
                cellImageBudget: .init(byteBudget: 96 * 1024 * 1024, memoryUsageRole: .collectionItemCells),
                scrollMemory: state.scrollMemory, scrollKey: model.scrollKey, name: { _ in "a" }, open: { _ in },
                rowID: UUID.init(uuidString:)
            ) { _, _ in
                let _ = counter.cells += 1
                Color.gray.frame(height: 100)
            }
        }
    }

    let model: Model
    let state: WelcomeLibraryState
    let counter = Counter()
    let tracker = PanelListScrollTracker(verticalPadding: 24, rowSpacing: 16)
    let scroll: NSScrollView
    private let suite = PreferencesSuite(label: "home-shelf-grid")
    private let host: NSView
    private let window: NSWindow

    init(itemCount: Int) throws {
        model = Model(itemCount: itemCount)
        state = WelcomeLibraryState(defaults: suite.defaults, restoresMode: false)
        host = NSHostingView(rootView: Grid(state: state, model: model, counter: counter, tracker: tracker)
            .environmentObject(suite.makePreferences()).environmentObject(AppearanceSettings(profile: .normal, defaults: suite.defaults)))
        window = TestWindows.window(size: NSSize(width: 900, height: 700))
        window.contentView = host
        for _ in 0..<20 { Self.settle(host) }
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        scroll = try #require(scrollView(in: host))
    }

    func settle() { Self.settle(host) }

    private static func settle(_ host: NSView) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }

    func close() { window.close() }
}

@MainActor
@Suite(.serialized)
struct HomeShelfGridTests {
    /// 場面 b に替えた後、最初に描いた位置。
    private func firstOffset(_ grid: HomeGridHost, items: Int, prepare: ([HomeGridHost.Item]) -> Void) -> CGFloat? {
        let items = (0..<items).map { _ in HomeGridHost.Item() }
        prepare(items)
        grid.model.items = items
        grid.model.scrollKey = "b"
        grid.settle()
        return grid.tracker.currentOffsetY
    }

    @Test("場面を替えると、最初から控えの位置で出る(先頭のコマを見せない)。控えが無ければ先頭から")
    func aNewSceneStartsAtItsSavedPosition() throws {
        let grid = try HomeGridHost(itemCount: 300)
        defer { grid.close() }
        #expect(grid.tracker.currentOffsetY == 0)
        #expect(firstOffset(grid, items: 200) { _ in grid.state.scrollMemory.save(CGPoint(x: 0, y: 1_000), for: "b") } == 1_000)
        grid.model.scrollKey = "c"
        grid.settle()
        #expect(grid.tracker.currentOffsetY == 0)
    }

    @Test("控えが無く、選んでいる枠が先頭では見えないなら、最初からその枠が見える位置で出る")
    func aNewSceneStartsAtTheSelection() throws {
        let grid = try HomeGridHost(itemCount: 3)
        defer { grid.close() }
        let offset = try #require(firstOffset(grid, items: 200) { grid.state.itemSelection.select($0[150].id) })
        let row = CGFloat(150 / grid.tracker.columns)
        let top = 24 + row * 116
        #expect(offset < top && top + 100 < offset + 700)
    }

    @Test("控えの位置まで中身が届かなくなっていたら、届く所から見せる")
    func aSavedPositionBeyondTheEndIsBroughtBack() async throws {
        let grid = try HomeGridHost(itemCount: 300)
        defer { grid.close() }
        _ = firstOffset(grid, items: 3) { _ in grid.state.scrollMemory.save(CGPoint(x: 0, y: 1_000), for: "b") }
        #expect(await eventuallyHere { grid.tracker.currentOffsetY == 0 })
    }
}
