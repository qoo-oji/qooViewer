import CoreGraphics
import Testing

@testable import qooViewer

/// ホームの一覧のスクロール位置の控え(`HomeScrollMemory`)。
@MainActor
struct HomeScrollMemoryTests {
    @Test("控えは一度取り出したら無くなる")
    func takeRemovesTheEntry() {
        let memory = HomeScrollMemory()
        memory.save(CGPoint(x: 0, y: 120), for: "a")
        #expect(memory.take(for: "a") == CGPoint(x: 0, y: 120))
        #expect(memory.take(for: "a") == nil)
    }
}
