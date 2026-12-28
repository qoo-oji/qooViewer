import AppKit
import SwiftUI
import Testing

@testable import qooViewer

@MainActor
@Suite(.serialized)
struct ResizablePaneTests {
    private final class Widths {
        var byName: [String: CGFloat] = [:]
    }

    /// ホームと同じ並び(左のペイン・操作列・右のペイン)を、選んだ幅はどちらも 480 で、幅 `width` のウインドウに置く。
    private func widths(inWindowOf width: CGFloat) -> [String: CGFloat] {
        let widths = Widths()
        func pane(_ name: String, _ growth: PaneWidthDragHandle.GrowthDirection) -> some View {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.byName[name] = $0 }
                .resizablePane(width: .constant(480), liveWidth: .constant(nil), range: 200...480, growth: growth)
        }
        let window = TestWindows.window(size: NSSize(width: width, height: 600))
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            pane("left", .trailing)
            WelcomePaneHeaderLayout(centerMinWidth: 140) {
                Color.clear
                Color.clear
                Color.clear.frame(width: 200, height: 30)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.byName["center"] = $0 }
            pane("right", .leading)
        })
        window.contentView?.layoutSubtreeIfNeeded()
        return widths.byName
    }

    @Test("入りきらないウインドウでは、中央に要る幅を残してペインが縮み、広ければ選んだ幅で出る")
    func panesYieldToTheCenter() throws {
        let narrow = widths(inWindowOf: 900)
        let left = try #require(narrow["left"]), center = try #require(narrow["center"]), right = try #require(narrow["right"])
        #expect(left + center + right <= 900)
        #expect(center >= 352)
        #expect(left >= 200 && right >= 200)
        #expect(widths(inWindowOf: 1_400) == ["left": 480, "center": 440, "right": 480])
    }
}
