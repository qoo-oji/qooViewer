import CoreGraphics
import Testing

@testable import qooViewer

/// ホームの一覧のスクロール位置の控えと、SwiftUI の一覧の位置を控える役(`HomeScrollMemory` / `HomeScrollRestorer`)。
@MainActor
struct HomeScrollMemoryTests {
    private func metrics(offset: CGFloat = 0, content: CGFloat, visible: CGFloat = 400) -> HomeScrollRestorer.Metrics {
        HomeScrollRestorer.Metrics(offsetY: offset, contentHeight: content, visibleHeight: visible)
    }

    @Test("控えは一度取り出したら無くなる")
    func takeRemovesTheEntry() {
        let memory = HomeScrollMemory()
        memory.save(CGPoint(x: 0, y: 120), for: "a")
        #expect(memory.take(for: "a") == CGPoint(x: 0, y: 120))
        #expect(memory.take(for: "a") == nil)
    }

    @Test("スクロールのたびに控えを書き換える")
    func savesTheOffset() {
        let memory = HomeScrollMemory()
        let restorer = HomeScrollRestorer()
        restorer.begin()
        #expect(restorer.observe(metrics(offset: 250, content: 1000), key: "k", memory: memory) == nil)
        #expect(memory.take(for: "k") == CGPoint(x: 0, y: 250))
    }

    @Test("渡した最初の位置に中身が届かなければ、届く所を返す(離れている間に項目が減った)。控えはその後から書き換える")
    func fallsBackToTheReachableEnd() {
        let memory = HomeScrollMemory()
        let restorer = HomeScrollRestorer()
        restorer.begin()
        #expect(restorer.observe(metrics(offset: 900, content: 700), key: "k", memory: memory) == 300)
        #expect(memory.peek(for: "k") == nil)
        #expect(restorer.observe(metrics(offset: 300, content: 700), key: "k", memory: memory) == nil)
        #expect(memory.peek(for: "k") == CGPoint(x: 0, y: 300))
        // 置いた後の行き過ぎ(端の跳ね返り)は直さない。
        #expect(restorer.observe(metrics(offset: 320, content: 700), key: "k", memory: memory) == nil)
    }

    @Test("中身の高さが 0 の実測(作り直しの途中・捨てる途中)では控えを書き換えない")
    func ignoresEmptyGeometry() {
        let memory = HomeScrollMemory()
        memory.save(CGPoint(x: 0, y: 80), for: "k")
        let restorer = HomeScrollRestorer()
        #expect(restorer.observe(metrics(offset: 0, content: 0), key: "k", memory: memory) == nil)
        #expect(memory.take(for: "k") == CGPoint(x: 0, y: 80))
    }
}
