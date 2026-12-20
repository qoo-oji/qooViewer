import AppKit
import Combine
import Testing

@testable import qooViewer

/// 端に近づけて出すもの(ツールバー・プログレスバー・サイドパネル)の出し入れ(`EdgeReveal`)。カーソルの位置は差し込む。
@MainActor
struct EdgeRevealTests {
    /// 400×300 のウインドウ。下から 50 と上から 50 がツールバー側の帯、左から 20 がサイドパネルの帯。
    @MainActor
    final class Harness {
        let window = TestWindows.window(size: NSSize(width: 400, height: 300), styleMask: [.borderless])
        var cursor = CGPoint(x: 200, y: 150)
        var isKey = true
        var chromeDelays: [EdgeReveal.Part: UInt64] = [.toolbar: 0, .progressBar: 0]
        var panelDelay: UInt64 = 0
        var isPanelHeld = false
        private(set) lazy var reveal = EdgeReveal(
            cursor: { [unowned self] in window.convertPoint(toScreen: cursor) }, isKeyWindow: { [unowned self] _ in isKey })

        static let middle = CGPoint(x: 200, y: 150)
        static let top = CGPoint(x: 200, y: 290)
        static let left = CGPoint(x: 5, y: 150)
        static let outside = CGPoint(x: -50, y: 150)

        init() {
            reveal.start { [weak self] in self?.window }
            reveal.setRule({ [unowned self] location, _ in
                location.y >= 250 || location.y < 50 ? .inside(chromeDelays) : .outside
            }, for: .chrome)
            reveal.setRule({ [unowned self] location, _ in
                if isPanelHeld { return .hold }
                return location.x <= 20 ? .inside([.sidePanel: panelDelay]) : .outside
            }, for: .sidePanel)
        }

        func move(to point: CGPoint) {
            cursor = point
            for edge in EdgeReveal.Edge.allCases { reveal.follow(edge, at: point) }
        }
    }

    private static let shortDelay: UInt64 = 20_000_000
    private static let longDelay: UInt64 = 3_600_000_000_000

    @Test("待ち時間は部品ごとに数え、待つ間に動かしても数え直さない。登録し直すと隠した所から始まる")
    func waitsOnceThenShowsTheParts() async {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.chromeDelays = [.toolbar: Self.shortDelay, .progressBar: Self.longDelay]
        harness.move(to: Harness.top)
        #expect(harness.reveal.shown.isEmpty)
        // 動かし続けている間に出る = 積み直していない(積み直すなら、20ms より短い間隔で動かす限り出ない)。
        let deadline = ContinuousClock.now + TestPatience.condition
        while harness.reveal.shown.isEmpty, ContinuousClock.now < deadline {
            harness.move(to: Harness.top)
            await Task.yield()  // 待ち: 周回(条件が成り立つまで動かし続ける)
        }
        #expect(harness.reveal.shown == [.toolbar])

        harness.reveal.setRule({ _, _ in .outside }, for: .chrome)
        #expect(harness.reveal.shown.isEmpty)
    }

    @Test("待つ間に帯を離れる・ウインドウの外へ出る・キーウインドウでなくなると、出ない")
    func leavingTheBandCancelsTheWait() async {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.chromeDelays = [.toolbar: Self.shortDelay]
        harness.move(to: Harness.top)
        harness.move(to: Harness.middle)
        try? await Task.sleep(for: .milliseconds(100))  // 待ち: 起きないこと
        #expect(harness.reveal.shown.isEmpty)

        // 外へ出た知らせが届かなくても、待ちが明けたときに今の位置で確かめ直す。
        harness.move(to: Harness.top)
        harness.cursor = Harness.outside
        try? await Task.sleep(for: .milliseconds(100))  // 待ち: 起きないこと
        #expect(harness.reveal.shown.isEmpty)

        harness.move(to: Harness.top)
        harness.isKey = false
        try? await Task.sleep(for: .milliseconds(100))  // 待ち: 起きないこと
        #expect(harness.reveal.shown.isEmpty)
    }

    @Test("先に出ている端があれば、もう片方は新しく出ない(両方向)。角に同時に入ればツールバー側")
    func theEdgeShownFirstKeepsTheOtherAway() {
        let harness = Harness()
        defer { harness.reveal.stop() }
        let corner = CGPoint(x: 5, y: 290)
        harness.move(to: Harness.top)
        harness.move(to: corner)
        #expect(harness.reveal.shown == [.toolbar, .progressBar])
        harness.move(to: Harness.left)
        #expect(harness.reveal.shown == [.sidePanel])
        harness.move(to: corner)
        #expect(harness.reveal.shown == [.sidePanel])
        harness.move(to: Harness.middle)
        harness.move(to: corner)
        #expect(harness.reveal.shown == [.toolbar, .progressBar])
    }

    @Test("今の位置に合わせるときは待たずに出す。帯の外・キーウインドウでない・サイドパネルが出ているときは出さない")
    func settlingShowsWithoutWaitingOnlyInsideTheBand() {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.chromeDelays = [.toolbar: Self.longDelay]
        harness.cursor = Harness.top
        harness.reveal.settle(.chrome)
        #expect(harness.reveal.shown == [.toolbar])
        harness.cursor = Harness.middle
        harness.reveal.settle(.chrome)
        #expect(harness.reveal.shown.isEmpty)

        harness.isKey = false
        harness.cursor = Harness.top
        harness.reveal.settle(.chrome)
        #expect(harness.reveal.shown.isEmpty)

        harness.isKey = true
        harness.move(to: Harness.left)
        harness.cursor = Harness.top
        harness.reveal.settle(.chrome)
        #expect(harness.reveal.shown == [.sidePanel])
    }

    @Test("片方を隠してももう片方は残る。変わらなければ知らせない")
    func hidingOneEdgeLeavesTheOther() {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.move(to: Harness.left)
        var changes = 0
        let watch = harness.reveal.objectWillChange.sink { changes += 1 }
        harness.reveal.hide(.chrome)
        harness.move(to: Harness.left)
        #expect(harness.reveal.shown == [.sidePanel])
        #expect(changes == 0)
        harness.reveal.hide()
        #expect(harness.reveal.shown.isEmpty)
        #expect(changes == 1)
        // 待ち時間が同じ 2 つは、1 回の知らせで出る。
        harness.move(to: Harness.top)
        #expect(changes == 2)
        watch.cancel()
    }

    @Test("見張りを外すと、規則も出ているものも無くなり、待ちがあっても解放される")
    func stoppingDropsRulesAndWaits() {
        weak var released: EdgeReveal?
        do {
            let harness = Harness()
            harness.move(to: Harness.left)
            harness.reveal.stop()
            #expect(harness.reveal.shown.isEmpty)
            harness.move(to: Harness.left)
            #expect(harness.reveal.shown.isEmpty)

            harness.reveal.start { [weak harness] in harness?.window }
            harness.reveal.setRule({ _, _ in .inside([.toolbar: Self.longDelay]) }, for: .chrome)
            harness.move(to: Harness.top)
            released = harness.reveal
            harness.reveal.stop()
        }
        #expect(released == nil)
    }

    @Test("ウインドウの外へ出たら全部閉じ、待ちも取り消す。メニュー・名前の変更のダイアログの間は閉じない")
    func leavingTheWindowClosesEverythingUnlessHeld() async {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.move(to: Harness.left)
        #expect(!harness.reveal.closeIfCursorLeft())

        harness.cursor = Harness.outside
        harness.isPanelHeld = true
        #expect(harness.reveal.closeIfCursorLeft())
        #expect(harness.reveal.shown == [.sidePanel])
        harness.isPanelHeld = false
        harness.reveal.menuTrackingChanged(true)
        #expect(harness.reveal.closeIfCursorLeft())
        #expect(harness.reveal.shown == [.sidePanel])
        // メニューが閉じた時点で外にあれば、改めて閉じる。
        harness.reveal.menuTrackingChanged(false)
        #expect(await eventuallyHere { harness.reveal.shown.isEmpty })

        // 待つ間に外へ出て戻ると、戻った時から数え直す(前の待ちは残っていない)。
        harness.chromeDelays = [.toolbar: Self.shortDelay]
        harness.move(to: Harness.top)
        harness.cursor = Harness.outside
        harness.reveal.closeIfCursorLeft()
        harness.cursor = Harness.top
        try? await Task.sleep(for: .milliseconds(100))  // 待ち: 起きないこと
        #expect(harness.reveal.shown.isEmpty)
    }

    @Test("メニューを開いている間は、動いても、待ちが明けても、どれも出ない")
    func nothingAppearsWhileAMenuIsOpen() async {
        let harness = Harness()
        defer { harness.reveal.stop() }
        harness.chromeDelays = [.toolbar: Self.shortDelay]
        harness.move(to: Harness.top)
        harness.reveal.menuTrackingChanged(true)
        try? await Task.sleep(for: .milliseconds(100))  // 待ち: 起きないこと
        #expect(harness.reveal.shown.isEmpty)
        harness.move(to: Harness.left)
        #expect(harness.reveal.shown.isEmpty)
        harness.reveal.menuTrackingChanged(false)
        harness.move(to: Harness.left)
        #expect(harness.reveal.shown == [.sidePanel])
    }

    @Test("上端の帯は測ったツールバーの下端から上。測れていない間は下端だけ")
    func topBandFollowsTheMeasuredToolbar() {
        func isInside(_ y: CGFloat, toolbarBottom: CGFloat) -> Bool {
            ViewerView.isInChromeBand(y: y, toolbarBottom: toolbarBottom, progressBarHeight: 60)
        }
        #expect(isInside(700, toolbarBottom: 680))
        #expect(isInside(680, toolbarBottom: 680))
        #expect(!isInside(400, toolbarBottom: 680))
        #expect(isInside(30, toolbarBottom: 680))
        #expect(!isInside(700, toolbarBottom: 0))
        #expect(!isInside(400, toolbarBottom: 0))
        #expect(isInside(30, toolbarBottom: 0))
    }
}
