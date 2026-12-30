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
        /// セルの実際の高さ(グリッドへ渡す見積もりは 100)。
        var height: CGFloat = 100
    }

    final class Model: ObservableObject {
        @Published var items: [Item]
        @Published var scrollKey = "a"
        /// スマートライブラリの渡し方(先頭から見せる合図と、束から出たときの「見せて」)。
        @Published var scrollResetSerial: Int?
        @Published var revealRequest: GridRevealRequest<UUID>?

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
                scrollMemory: state.scrollMemory, scrollKey: model.scrollKey,
                revealRequest: model.revealRequest, scrollResetSerial: model.scrollResetSerial, name: { _ in "a" }, open: { _ in },
                rowID: UUID.init(uuidString:)
            ) { _, _ in
                let _ = counter.cells += 1
                Color.gray.frame(height: counter.height)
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

    /// 画面の側が次の周回へ回した仕事まで済ませる。
    private func turn(_ grid: HomeGridHost) async {
        for _ in 0..<10 {
            grid.settle()
            await Task.yield()  // 待ち: 次の周回へ回した仕事。起きないことも見るので、待つ相手が無い
        }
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

    @Test("控えの位置から出した一覧が、触らないうちに短くなっても(検索)、位置が中身より下に残らない")
    func aRestoredListThatShrinksIsBroughtBack() async throws {
        let grid = try HomeGridHost(itemCount: 300)
        defer { grid.close() }
        #expect(firstOffset(grid, items: 600) { _ in grid.state.scrollMemory.save(CGPoint(x: 0, y: 5_000), for: "b") } == 5_000)
        await turn(grid)
        #expect(grid.tracker.currentOffsetY == 5_000)
        grid.model.items = Array(grid.model.items.prefix(3))
        await turn(grid)
        #expect(grid.tracker.currentOffsetY == 0)
    }

    @Test("見積もりの行の高さが実際より高く、全部がちょうど収まる一覧で最後の行を選んでいても、作り直しを繰り返さない")
    func anOverestimatedRowHeightDoesNotRebuildForever() async throws {
        let grid = try HomeGridHost(itemCount: 3)
        defer { grid.close() }
        grid.counter.height = 94
        // 6 行: 実際は 692pt で画面(700pt)に収まり、見積もりでは 728pt で収まらない。
        _ = firstOffset(grid, items: grid.tracker.columns * 6) { grid.state.itemSelection.select($0.last!.id) }
        // 遅い機械では、落ち着くまでに何周かかかる(2026-12-31 の macOS 26 の CI)。止まらないことだけを落とす。
        var settles = false
        for _ in 0..<20 where !settles {
            let before = grid.counter.cells
            await turn(grid)
            settles = grid.counter.cells == before
        }
        #expect(settles)
        #expect(grid.tracker.currentOffsetY == 0)
    }

    @Test("先頭から見せる画面では、選んでいるものが残っていても先頭から出る。束から出たときだけ、元の位置か、見えなければ中央")
    func aShelfStartsAtTheTopUnlessLeavingAGroup() throws {
        let grid = try HomeGridHost(itemCount: 3)
        defer { grid.close() }
        grid.model.scrollResetSerial = 0
        grid.settle()
        #expect(firstOffset(grid, items: 200) { grid.state.itemSelection.select($0[150].id) } == 0)

        let columns = grid.tracker.columns
        let ids = grid.model.items.map(\.id)
        func leave(to key: String, selecting row: Int) -> CGFloat? {
            grid.state.itemSelection.select(ids[row * columns])
            grid.model.revealRequest = GridRevealRequest(id: ids[row * columns], serial: row, restoringY: 1_000)
            grid.model.scrollKey = key
            grid.settle()
            return grid.tracker.currentOffsetY
        }
        #expect(leave(to: "c", selecting: 10) == 1_000)
        let offset = try #require(leave(to: "d", selecting: 1))
        #expect(offset <= 24 + 116)
    }

    @Test("寸法を待っている間に選択が外れた「見せて」は、後から効かない(検索を消した一覧が跳ばない)")
    func aRevealWaitingForGeometryIsDroppedWithTheSelection() async throws {
        let grid = try HomeGridHost(itemCount: 300)
        defer { grid.close() }
        let all = grid.model.items
        // 全部が収まる 2 つの長さは高さが同じなので、行の数の控えが古いままになる。
        for count in [grid.tracker.columns * 3, 1] {
            grid.model.items = Array(all.suffix(count))
            grid.settle()
        }
        grid.state.itemSelection.select(all[299].id)
        grid.model.revealRequest = GridRevealRequest(id: all[299].id)
        grid.settle()
        grid.state.itemSelection.clear()
        grid.model.items = all
        await turn(grid)
        #expect(grid.tracker.currentOffsetY == 0)
    }
}
