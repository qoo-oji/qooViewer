import AppKit
import Testing

@testable import qooViewer

/// 一覧のスクロール位置を戻す部品(Views/Welcome/HomeWheelScroll.swift の `restoreScrollOrigin(_:then:)` / `cancelRestore`)。
///
/// ファイルブラウザの戻る/進むは、着いた一覧をこれで離れたときの位置へ戻し、戻し終えてから元いたフォルダを中央へ寄せる
/// (FileBrowserState.requests.scrollRestore)。ここで見るのは、実機では狙って作れない間合い(レビュー 2026-11-29):
/// - 戻している途中に次のフォルダへ移ったら取りやめ、前のフォルダの位置を当てない(`cancelRestore`)
/// - 戻し終えた後の後始末(中央寄せ)は次の周回で 1 度だけ呼び、それまで透明のまま
///
/// ウインドウには載せない(スクロールビューと中身だけを作る。クリップビューの制約はウインドウが無くても効く)。
@MainActor
struct HomeWheelScrollRestoreTests {
    /// 上下反転の中身(NSTableView・NSCollectionView と同じ向き)。
    private final class FlippedDocument: NSView {
        override var isFlipped: Bool { true }
    }

    private func makeScroll(documentHeight: CGFloat) -> HomeWheelScrollView {
        let scroll = HomeWheelScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        scroll.hasVerticalScroller = true
        scroll.documentView = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 200, height: documentHeight))
        return scroll
    }

    /// メインキューに積まれた仕事を `hops` 周ぶん流す(戻しの試し直しは `DispatchQueue.main.async` で最大 20 周)。
    private func drainMainQueue(hops: Int) async {
        for _ in 0..<hops {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    @Test("戻し終えた後の後始末は次の周回で 1 度だけ呼び、呼び終えるまで透明のまま")
    func completionRunsOnceOnTheNextPassWhileStillTransparent() async {
        let scroll = makeScroll(documentHeight: 2000)
        var calls = 0
        var alphaDuringCompletion: CGFloat?
        scroll.restoreScrollOrigin(CGPoint(x: 0, y: 500)) {
            calls += 1
            alphaDuringCompletion = scroll.alphaValue
        }
        // 位置はその場で戻る(中身が届いている)が、後始末はまだ ―― その間は見せない。
        #expect(scroll.contentView.bounds.origin.y == 500)
        #expect(calls == 0)
        #expect(scroll.alphaValue == 0)
        #expect(await eventuallyHere { calls == 1 })
        #expect(alphaDuringCompletion == 0)
        #expect(scroll.alphaValue == 1)
        await drainMainQueue(hops: 25)
        #expect(calls == 1)
    }

    @Test("戻している途中に取りやめたら、前の位置へは動かさず、後始末も呼ばず、すぐ見せる")
    func cancelStopsPendingRestoreAndCompletion() async {
        // 中身が 300pt しか無いので y = 800 には届かない(項目が減ったフォルダへ戻った形)。届くまで試し直しを続ける。
        let scroll = makeScroll(documentHeight: 300)
        var called = false
        scroll.restoreScrollOrigin(CGPoint(x: 0, y: 800)) { called = true }
        #expect(scroll.alphaValue == 0)
        #expect(scroll.pendingRestoreOrigin != nil)

        scroll.cancelRestore()
        #expect(scroll.alphaValue == 1)
        #expect(scroll.pendingRestoreOrigin == nil)
        // 取りやめる前に積まれた試し直し(最大 20 周)が流れきっても、何も動かさない。
        await drainMainQueue(hops: 25)
        #expect(scroll.contentView.bounds.origin.y == 0)
        #expect(!called)
        #expect(scroll.alphaValue == 1)
    }

    @Test("後始末を待つ間に取りやめたら、後始末は呼ばない")
    func cancelAfterRestoreDropsPendingCompletion() async {
        let scroll = makeScroll(documentHeight: 2000)
        var called = false
        scroll.restoreScrollOrigin(CGPoint(x: 0, y: 500)) { called = true }
        #expect(scroll.alphaValue == 0)
        scroll.cancelRestore()
        #expect(scroll.alphaValue == 1)
        await drainMainQueue(hops: 5)
        #expect(!called)
    }

    @Test("届かない位置は試し直しの末に届く所まで動かし、後始末を呼んで見せる")
    func unreachableOriginEndsAtTheReachableEnd() async {
        let scroll = makeScroll(documentHeight: 300)
        var called = false
        scroll.restoreScrollOrigin(CGPoint(x: 0, y: 800)) { called = true }
        #expect(await eventuallyHere { called })
        // 中身 300pt、見える高さ 200pt なので、届く所は y = 100(スクローラの分だけ見える高さが変わりうるので範囲で見る)。
        #expect(scroll.contentView.bounds.origin.y > 0)
        #expect(scroll.contentView.bounds.origin.y <= 100)
        #expect(scroll.alphaValue == 1)
    }

    @Test("見えきっている行は動かさず、隠れている行は縦の中央へ寄せる(端では届く所まで)")
    func centerVerticallyIfHidden() {
        let scroll = makeScroll(documentHeight: 2000)
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: 0, y: 400))
        // 見えている(400〜600)行はそのまま。
        scroll.scrollToCenterVerticallyIfHidden(NSRect(x: 0, y: 450, width: 200, height: 20))
        #expect(clip.bounds.origin.y == 400)
        // 隠れている行(y = 1000)は中央へ: 1010 - 高さの半分。
        scroll.scrollToCenterVerticallyIfHidden(NSRect(x: 0, y: 1000, width: 200, height: 20))
        #expect(abs(clip.bounds.midY - 1010) < 1)
        // 端の行は届く所まで(先頭)。
        scroll.scrollToCenterVerticallyIfHidden(NSRect(x: 0, y: 0, width: 200, height: 20))
        #expect(clip.bounds.origin.y == 0)
    }

    @Test("中央に保つ行は、中身の大きさが変わるたびに寄せ直し、利用者が動かしたらやめる")
    func centeredRowFollowsSizeChangesUntilTheUserScrolls() async throws {
        let scroll = makeScroll(documentHeight: 1000)
        let window = TestWindows.window(size: NSSize(width: 200, height: 200))
        window.contentView = scroll
        defer { window.close() }
        let document = try #require(scroll.documentView)
        // 行は中身の半分の位置にある(行の高さが変わると、行も動く)。
        scroll.centerWhenLaidOut { NSRect(x: 0, y: document.frame.height / 2, width: 200, height: 20) }
        let half = scroll.contentView.bounds.height / 2
        #expect(scroll.contentView.bounds.minY == 510 - half)
        document.setFrameSize(NSSize(width: 200, height: 2000))
        #expect(await eventuallyHere { scroll.contentView.bounds.minY == 1010 - half })

        scroll.contentView.scroll(to: CGPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        document.setFrameSize(NSSize(width: 200, height: 3000))
        scroll.needsLayout = true
        scroll.layoutSubtreeIfNeeded()
        await drainMainQueue(hops: 5)
        #expect(scroll.contentView.bounds.minY == 300)
    }

    @Test("最初から見えている行は、大きさが変わっても動かさない")
    func visibleRowIsLeftAlone() async throws {
        let scroll = makeScroll(documentHeight: 1000)
        let window = TestWindows.window(size: NSSize(width: 200, height: 200))
        window.contentView = scroll
        defer { window.close() }
        scroll.centerWhenLaidOut { NSRect(x: 0, y: 50, width: 200, height: 20) }
        scroll.documentView?.setFrameSize(NSSize(width: 200, height: 2000))
        await drainMainQueue(hops: 5)
        #expect(scroll.contentView.bounds.minY == 0)
    }
}
