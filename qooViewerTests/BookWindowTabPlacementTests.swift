import AppKit
import Testing

@testable import qooViewer

/// 新しいウインドウへ行き先を当てる処理(`BookWindowOpener.applyPlacement`・`windowDidArrive`)。
///
/// ウインドウは画面に出さない(`addTabbedWindow`は見えていないウインドウ同士でもタブのまとまりを作る)。
@MainActor
struct BookWindowTabPlacementTests {
    private func makeWindow() -> NSWindow {
        let window = TestWindows.window(
            size: NSSize(width: 480, height: 320), styleMask: [.titled, .closable, .resizable], defer: true
        )
        window.tabbingIdentifier = "BookWindowTabPlacementTests-\(UUID().uuidString)"
        return window
    }

    @Test("タブへ入れた後に届いた「透明にする」は、ウインドウを消さない(元のタブはもう画面から外れている)")
    func hidingAfterTabbingIsIgnored() {
        // 2026-10-25 の報告: SMB のボリュームを「新規タブで開く」とウインドウ全体が消え、1〜2 秒後に出直した。タブへ入れる側が先に
        // 走ると、後から来た画面に出た知らせ・WindowAccessor が、もうタブになったウインドウを透明にしていた。
        let source = makeWindow()
        let newWindow = makeWindow()
        newWindow.tabbingIdentifier = source.tabbingIdentifier
        let sourceFrame = source.frame
        BookWindowOpener.revealIfHiddenUntilTabbed(newWindow)
        source.addTabbedWindow(newWindow, ordered: .above)
        #expect(BookWindowOpener.isTabbedWithOtherWindows(newWindow))

        BookWindowOpener.applyPlacement(
            frame: sourceFrame.offsetBy(dx: 40, dy: -40), hides: true, to: newWindow
        )
        #expect(newWindow.alphaValue == 1)
        #expect(newWindow.frame.origin == sourceFrame.origin)
    }

    @Test("タブへ入れる前なら、行き先を当てて透明にする(タブへ入れる直前に戻す)")
    func hidingBeforeTabbingStillApplies() {
        let newWindow = makeWindow()
        #expect(!BookWindowOpener.isTabbedWithOtherWindows(newWindow))
        let frame = NSRect(x: 100, y: 100, width: 600, height: 400)

        BookWindowOpener.applyPlacement(frame: frame, hides: true, to: newWindow)
        #expect(newWindow.alphaValue == 0)
        #expect(newWindow.frame == frame)

        BookWindowOpener.revealIfHiddenUntilTabbed(newWindow)
        #expect(newWindow.alphaValue == 1)
    }

    @Test("続けて頼んだウインドウは、出来た順が入れ替わっても、番号の合う行き先と開く意図を受け取る")
    func windowsReceiveWhatWasAskedForThem() throws {
        let frames = [NSRect(x: 100, y: 100, width: 600, height: 400), NSRect(x: 160, y: 60, width: 700, height: 500)]
        let ids = [UUID(), UUID()]
        for (id, frame) in zip(ids, frames) { BookWindowOpener.expectNewWindow(id, frame: frame) }
        let intents = try ids.map { try #require(BookWindowOpener.intent(forWindow: $0)) }
        #expect(intents[0] != intents[1])

        let coordinator = LaunchCoordinator()
        for index in [1, 0] {
            let state = AppState(isPrivateWindow: true, usesPageListCache: false)
            let window = makeWindow()
            // ウインドウが先に決まり、後から用意が済む。
            state.hostWindow = window
            BookWindowOpener.windowDidArrive(state, id: ids[index])
            #expect(window.frame == frames[index])
            #expect(BookWindowOpener.intent(forWindow: ids[index]) == intents[index])
            state.launchCoordinator = coordinator
            BookWindowOpener.windowDidArrive(state, id: ids[index])
            #expect(BookWindowOpener.intent(forWindow: ids[index]) == nil)
        }
    }

    @Test("頼んでいないウインドウ(タブバーの「＋」など)の位置は変えない")
    func unexpectedWindowsAreLeftAlone() {
        let state = AppState(isPrivateWindow: true, usesPageListCache: false)
        let window = makeWindow()
        let (frame, alpha) = (window.frame, window.alphaValue)
        state.hostWindow = window
        BookWindowOpener.windowDidArrive(state, id: nil)
        #expect(window.frame == frame)
        #expect(window.alphaValue == alpha)
    }
}
