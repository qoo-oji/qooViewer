import SwiftUI
import AppKit

/// ページ一覧パネルの上で始まったマウス操作の押し始め(スクリーン座標・時刻・ボタン)を
/// 持つだけの入れ物。
///
/// `@State`にしていないのは、マウスのボタンを押す/離すたびに値が変わるため、そのたびに
/// bodyの再構築を誘発してしまうから。ページ一覧は数十〜数百セルを並べることがあり、
/// 無駄な再描画の影響が大きい。bodyから読まない参照型に入れて、更新が再描画を起こさない
/// ようにする(ScrollGeometryBoxと同じ理由・同じ作り)。
final class ThumbnailGridGesturePressBox {
    var press: (location: NSPoint, timestamp: TimeInterval, button: MouseTrigger.Button)?
}

/// クリックでのページ送り(pageArea内の左右クリックゾーン)用の、透明な当たり判定領域。
/// 実体はClickZoneView(下記)というただのNSView。
///
/// SwiftUIのButton/onTapGestureをそのまま使わない理由: SwiftUIのNSHostingViewは
/// acceptsFirstMouse(for:)をtrueで実装しており、ウインドウがキーウインドウでない状態で
/// クリックすると、ウインドウをアクティブにするのと同時にSwiftUI側のアクションも
/// 発火してしまう。これにより「他のウインドウへフォーカスを移すためにこのウインドウを
/// クリックしただけなのに、意図せずページが送られる」という不具合があった。
/// 素のNSView(既定でacceptsFirstMouseがfalse)をこの領域にだけ差し込むことで、
/// macOS標準の「非アクティブウインドウへの最初のクリックはウインドウをアクティブにする
/// だけで、そのクリック自体は無視する」という挙動をこの領域だけに戻している。
struct ClickZoneArea: NSViewRepresentable {
    /// クリックされたときに、押されたボタンと修飾キーを渡して呼ばれる。
    /// 位置(画面の左半分/右半分)はこの領域そのものが表しているため、呼び出し側が補う。
    let onClick: (MouseTrigger.Button, MouseTrigger.Modifiers) -> Void
    /// ドラッグジェスチャー(cooViewerの「drag left/right/up/down」相当)が成立したときに、
    /// ボタン・向き・修飾キーを渡して呼ばれる。
    let onGesture: (MouseTrigger.Button, MouseTrigger.DragDirection, MouseTrigger.Modifiers) -> Void
    /// ドラッグで画像を掴んで動かせるようにするかどうか(スクロールできる表示モードのときだけ)。
    let isDragScrollEnabled: Bool

    func makeNSView(context: Context) -> ClickZoneView {
        let view = ClickZoneView()
        view.onClick = onClick
        view.onGesture = onGesture
        view.isDragScrollEnabled = isDragScrollEnabled
        return view
    }

    func updateNSView(_ nsView: ClickZoneView, context: Context) {
        nsView.isDragScrollEnabled = isDragScrollEnabled
        // onClick/onGestureはperform(...)を都度キャプチャしたクロージャのため、View再構築の
        // たびに(viewModel/keyBindingStoreの状態変化などで)新しいインスタンスに差し替わりうる。
        // 古いクロージャを握ったままにしないよう、更新のたびに必ず上書きする。
        nsView.onClick = onClick
        nsView.onGesture = onGesture
    }

    /// **ビューが外れたら閉包を切る**(実測 2026-09-13。閉じたウインドウの中身が残る件)。
    /// ここに入る閉包はViewerView(struct)の写しを丸ごと掴んでおり、写しはappState・viewModel
    /// (→PageLoaderと画像キャッシュ)を強参照している。AppKitはこのNSViewをウインドウが閉じた後も
    /// グローバルな表(`_MergedGlobals`のCFDictionary)から手放さないことがあり、閉包を残すと
    /// 本1冊ぶんの中身がアプリ終了まで残る(leaks --traceTreeでClickZoneView.onGesture →
    /// ViewerViewの写し → ViewerViewModel の経路を実測)。NSView自体が残るのは止められないが、
    /// 閉包を切れば残るのは空のNSView1つになる。
    static func dismantleNSView(_ nsView: ClickZoneView, coordinator: ()) {
        nsView.onClick = nil
        nsView.onGesture = nil
    }
}

/// ClickZoneAreaが実際に使うNSView本体。マウスの押下(mouseDown)と離す(mouseUp)が
/// どちらも自身の領域内で起きたときだけ「クリックされた」とみなしてonClickを呼ぶ
/// (押した位置と離した位置が両方とも領域内にあることを確認する、NSButtonの基本的な
/// クリック判定にならった実装)。
final class ClickZoneView: NSView {
    var onClick: ((MouseTrigger.Button, MouseTrigger.Modifiers) -> Void)?
    var onGesture:
        ((MouseTrigger.Button, MouseTrigger.DragDirection, MouseTrigger.Modifiers) -> Void)?
    /// ドラッグスクロールを許すか(ClickZoneArea参照)。
    var isDragScrollEnabled = false

    /// いま押されている最中のボタン(この領域の中で押し始めた場合のみ)。
    /// 押し始めたボタンと離したボタンが一致しなければクリックとみなさない。
    private var trackingButton: MouseTrigger.Button?
    /// このマウス操作で実際に画像を動かしたかどうか。動かした場合、ボタンを離したときの
    /// クリック動作は行わない(下のmouseUp参照)。
    private var didDragScroll = false
    /// 直前のドラッグ位置(ウインドウ座標)。ドラッグスクロールの移動量を差分で求めるために持つ。
    private var lastDragLocationInWindow: NSPoint?
    /// ボタンを押した位置と時刻。ジェスチャーの判定は、途中経過ではなく
    /// **押した点から離した点までの合計の移動量**で行う(cooViewerと同じ)。
    private var pressLocationInWindow: NSPoint?
    private var pressTimestamp: TimeInterval = 0
    /// closedHandCursorをpushしたかどうか(pushとpopを対にするため)。
    private var didPushDragCursor = false

    /// 既定値(false)のままでも良いが、このクラスの存在意義そのものであるため、
    /// 意図を明示するためにあえて上書きしておく。falseにすることで、ウインドウが
    /// キーウインドウでない状態でのクリックは、ウインドウをアクティブにするだけに留まり、
    /// mouseDown/mouseUp自体がこのビューに届かなくなる(=onClickは呼ばれない)。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    /// バグ修正(実機で確認): クリックゾーンはScrollViewの上に全面を覆って重なるため、
    /// 何もしないとスクロールバーの上のクリックまで飲み込んでしまう。実際、単ページ幅に合わせた状態で
    /// スクロールバーを掴もうとすると、ドラッグではなくページ送り(1画面分進む+次のページ)が
    /// 実行されてしまい、**スクロールバーを操作できなくなっていた**。
    ///
    /// nilを返すとこのビューはヒットテストの対象外になり、クリックは下にあるScrollView
    /// (=スクロールバー)へ届く。オーバーレイ表示のスクロールバーは普段alphaValueが0で、
    /// 端にカーソルを寄せたときだけ現れる。見えていないときは従来どおりクリックゾーンとして
    /// 働き、見えているときだけ譲る形になるため、ページ送りの操作感は損なわれない。
    override func hitTest(_ point: NSPoint) -> NSView? {
        if isPointOverVisibleScroller(point) { return nil }
        return super.hitTest(point)
    }

    /// hitTestに渡される座標は**親ビューの座標系**である点に注意(自身のboundsではない)。
    private func isPointOverVisibleScroller(_ pointInSuperview: NSPoint) -> Bool {
        guard let superview else { return false }
        let pointInWindow = superview.convert(pointInSuperview, to: nil)
        guard let scrollView = siblingScrollView(covering: pointInWindow) else { return false }
        for scroller in [scrollView.verticalScroller, scrollView.horizontalScroller] {
            guard let scroller, !scroller.isHidden, scroller.alphaValue > 0 else { continue }
            if scroller.convert(scroller.bounds, to: nil).contains(pointInWindow) { return true }
        }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        beginTracking(.left, with: event)
    }

    /// 中ボタン(ホイールクリック)。左ボタン以外はここへ来る。
    ///
    /// cooViewerはbutton0〜10までを割り当ての対象にしていたが、qooViewerが扱うのは
    /// 中ボタン(buttonNumber == 2)だけで、それ以外の拡張ボタンは素通しする
    /// (MouseTrigger.Button参照)。右ボタン(buttonNumber == 1)はrightMouseDownとして
    /// 届くのでここには来ず、従来どおりコンテキストメニューが開く。
    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == MouseTrigger.Button.middle.eventButtonNumber else {
            super.otherMouseDown(with: event)
            return
        }
        beginTracking(.middle, with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == MouseTrigger.Button.middle.eventButtonNumber else {
            super.otherMouseUp(with: event)
            return
        }
        finishTracking(.middle, with: event)
    }

    private func beginTracking(_ button: MouseTrigger.Button, with event: NSEvent) {
        trackingButton = bounds.contains(convert(event.locationInWindow, from: nil)) ? button : nil
        didDragScroll = false
        lastDragLocationInWindow = event.locationInWindow
        pressLocationInWindow = event.locationInWindow
        pressTimestamp = event.timestamp
    }

    /// 押した点から離した点までの移動量が、ドラッグジェスチャーとして成立するか調べる。
    /// 判定そのものは MouseTrigger.DragDirection.from が持つ(ページ一覧パネルの上での
    /// ジェスチャーを拾う側とまったく同じ規則にするため)。
    private func gestureDirection(for event: NSEvent) -> MouseTrigger.DragDirection? {
        guard let press = pressLocationInWindow else { return nil }
        return MouseTrigger.DragDirection.from(
            dx: event.locationInWindow.x - press.x,
            dy: event.locationInWindow.y - press.y,
            duration: event.timestamp - pressTimestamp
        )
    }

    /// ドラッグで画像を掴んで動かす(cooViewerのCustomImageView.dragScroll:相当)。
    ///
    /// バグ修正(実機で確認): クリックゾーンがScrollViewの上に重なっているため、これが無いと
    /// ドラッグしても画像はまったく動かず、しかもボタンを離した瞬間にクリックとみなされて
    /// ページ送りが発動していた ― 「画像を動かそうとするとページが進む」という誤動作になる。
    /// cooViewerは横幅フィット・原寸・見開き分割のいずれでもドラッグスクロールを既定で有効に
    /// しており(defaultMouseArrayMode2/Mode3のaction 41)、ドラッグした場合はmouseUpで
    /// クリック動作を抑止している(didDragScroll)。
    override func mouseDragged(with event: NSEvent) {
        // 転送先のScrollViewは、ホイールと同じく「カーソルの位置を覆っているもの」に限る
        // (scrollWheelのコメント参照。「画面内に収める」モードでサイドパネルの一覧を
        // ドラッグしてしまわないため)。
        guard isDragScrollEnabled, trackingButton == .left,
              let scrollView = siblingScrollView(covering: event.locationInWindow),
              let documentView = scrollView.documentView, let last = lastDragLocationInWindow
        else { return }
        let deltaX = event.locationInWindow.x - last.x
        let deltaY = event.locationInWindow.y - last.y
        lastDragLocationInWindow = event.locationInWindow
        guard deltaX != 0 || deltaY != 0 else { return }

        // 画像を掴んで動かす向きにする(カーソルの動きに中身が付いてくる)。ウインドウ座標は
        // 上へ動かすとyが増えるため、documentViewが上下反転しているかどうかで符号を合わせる。
        let clipView = scrollView.contentView
        let maxX = max(documentView.frame.width - clipView.bounds.width, 0)
        let maxY = max(documentView.frame.height - clipView.bounds.height, 0)
        let verticalSign: CGFloat = documentView.isFlipped ? 1 : -1
        let origin = clipView.bounds.origin
        let newOrigin = CGPoint(
            x: min(max(origin.x - deltaX, 0), maxX),
            y: min(max(origin.y + verticalSign * deltaY, 0), maxY)
        )
        guard newOrigin != origin else { return }
        clipView.scroll(to: newOrigin)
        scrollView.reflectScrolledClipView(clipView)

        didDragScroll = true
        if !didPushDragCursor {
            NSCursor.closedHand.push()
            didPushDragCursor = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        finishTracking(.left, with: event)
    }

    private func finishTracking(_ button: MouseTrigger.Button, with event: NSEvent) {
        defer {
            trackingButton = nil
            lastDragLocationInWindow = nil
            pressLocationInWindow = nil
            if didPushDragCursor {
                NSCursor.pop()
                didPushDragCursor = false
            }
        }
        // 実際に画像を動かした場合は、クリックともジェスチャーともみなさない。
        //
        // ドラッグスクロールとドラッグジェスチャーの棲み分けはこの1つのフラグで決まる。
        // didDragScrollが立つのは「スクロールできる表示モードで、実際に画像が動いたとき」
        // だけなので、
        //   - 画面内に収めるモード: 常にジェスチャーになる(掴んで動かす余地が無い)
        //   - スクロールできるモード: 画像が動いたならスクロール、動く余地が無かった
        //     (端に着いていた・画像が画面に収まっている)ならジェスチャー
        // という振り分けになる。表示モードで一律に切り分けるより、実際に起きたことに
        // 合わせるほうが「動かせないのにジェスチャーも効かない」死角ができない。
        guard !didDragScroll else {
            didDragScroll = false
            return
        }
        guard trackingButton == button else { return }
        // control(コンテキストメニュー)やcommand(メニューバーのショートカット)が
        // 押されている場合は、このアプリの割り当ての領分ではないので何もしない
        // (MouseTrigger.Modifiers.from参照)。
        guard let modifiers = MouseTrigger.Modifiers.from(event.modifierFlags, allowsShift: true)
        else { return }

        // ジェスチャーの判定が先。成立した時点でクリックではないので、離した位置が
        // この領域の中かどうかは問わない(画面を大きく横切るストロークは、始めた側の
        // 領域から出て終わるのが普通のため)。
        if let direction = gestureDirection(for: event) {
            onGesture?(button, direction, modifiers)
            return
        }
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?(button, modifiers)
    }

    /// バグ修正(実機で確認): クリックゾーンはSwiftUIのZStackの中でScrollViewの**上**に
    /// 重ねられているため、何もしないとホイールイベントをここで飲み込んでしまい、
    /// 横幅に合わせる/同(単ページ)/拡大縮小しないモードで画面をスクロールできなくなる。
    ///
    /// NSViewの既定実装はnextResponder(=親ビュー)へ送るだけだが、ScrollViewはこのビューの
    /// 祖先ではなく**兄弟**として置かれているため、その経路では決して届かない。そこで、
    /// 共通の祖先の下にあるNSScrollViewを探して明示的に転送する。
    ///
    /// この機能を追加するまではクリックゾーンが「画面内に収める」モード(ScrollViewを使わない
    /// モード)でしか有効にならなかったため、この衝突は表面化していなかった。
    ///
    /// バグ修正(ユーザー報告): 「画面内に収める」モードにはページ用のScrollViewが**無い**。
    /// それでも祖先を外へたどり続けると、最後はウインドウ全体の配下にある別のNSScrollView
    /// ―― サイドパネルのフォルダ一覧 ―― が見つかり、画像の上で回したホイールでフォルダ
    /// 一覧がスクロールしてしまっていた(矢印キーでのページ送りはこの経路を通らないため
    /// 無関係)。転送先は「ホイールを回した位置を実際に覆っているScrollView」に限る。
    /// ページ用のScrollViewはこのクリックゾーンと同じ領域を覆うので常に該当し、サイド
    /// パネルの一覧はカーソルが画像の上にある限り該当しない(ホバーで重なる設定のパネルは
    /// こちらより手前にあるので、その上で回したホイールはそもそもここへ来ない)。
    override func scrollWheel(with event: NSEvent) {
        if let scrollView = siblingScrollView(covering: event.locationInWindow) {
            scrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    /// 自分の祖先を1段ずつ外へたどりながら、その配下にあり、かつウインドウ座標
    /// `locationInWindow`を覆っているNSScrollViewを探す。近い祖先から順に見るため、
    /// 最初に見つかるのは同じZStackに置かれたページ表示用のScrollViewになる。
    private func siblingScrollView(covering locationInWindow: NSPoint) -> NSScrollView? {
        var ancestor: NSView? = superview
        while let current = ancestor {
            if let found = Self.firstScrollView(in: current, skipping: self, covering: locationInWindow) {
                return found
            }
            ancestor = current.superview
        }
        return nil
    }

    private static func firstScrollView(
        in view: NSView, skipping excluded: NSView, covering locationInWindow: NSPoint
    ) -> NSScrollView? {
        for subview in view.subviews where subview !== excluded {
            if let scrollView = subview as? NSScrollView {
                let local = scrollView.convert(locationInWindow, from: nil)
                if scrollView.bounds.contains(local) { return scrollView }
                // 覆っていないScrollViewの中まで降りる必要は無い(その子も覆っていない)。
                continue
            }
            if let found = firstScrollView(in: subview, skipping: excluded, covering: locationInWindow) {
                return found
            }
        }
        return nil
    }
}
