import AppKit
import Testing

@testable import qooViewer

/// ディスプレイが消えている間だけ、ウインドウの開け閉めの動きを止める(2026-12-31。`SleepingDisplayWindowAnimations`)。
@MainActor
struct SleepingDisplayWindowAnimationsTests {
    @Test("消えている間は、前からあるウインドウも、出る前の新しいウインドウも動きを止め、点いたら元へ戻す")
    func pausesWhileTheDisplaySleeps() {
        let center = NotificationCenter()
        func window() -> NSWindow {
            let window = TestWindows.window(size: NSSize(width: 200, height: 100))
            window.animationBehavior = .documentWindow
            return window
        }
        let existing = window()
        let animations = SleepingDisplayWindowAnimations(workspaceCenter: center, isAsleep: false)
        existing.setFrameOrigin(NSPoint(x: 10, y: 10))
        #expect(existing.animationBehavior == .documentWindow)

        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(existing.animationBehavior == .none)
        let new = window()
        new.setFrameOrigin(NSPoint(x: 20, y: 20))
        #expect(!new.isVisible)
        #expect(new.animationBehavior == .none)

        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect([existing, new].allSatisfy { $0.animationBehavior == .documentWindow })
        new.setFrameOrigin(NSPoint(x: 30, y: 30))
        #expect(new.animationBehavior == .documentWindow)
        withExtendedLifetime(animations) {}
    }
}
