import SwiftUI
import AppKit

/// 取り付けた場所自身のフレームが、ウインドウかスクリーンのどこにあるかを報告する、何も描画しない透明なビュー。
/// `.background` に置くとその相手と同じ大きさになり、高さ 0 で置けばその Y 座標(`minY`)がそのまま下端の位置になる。
///
/// SwiftUI の寸法から逆算せず AppKit に聞くのは、`convert(_:to:)` がイベント配信と同じ座標変換で、タイトルバー・タブバーの有無や
/// 実装の詳細によらず `NSEvent` の位置と直接比べられるため(以前のツールバーの下端は、ウインドウの内容の高さからツールバーの高さを
/// 引いていて、実際の位置と微妙にずれた)。
struct ViewFrameReporter: NSViewRepresentable {
    enum Space {
        /// `NSEvent.locationInWindow` と同じ基準(原点はウインドウの最下端、Y は上向き)。
        case window
        /// `NSEvent.mouseLocation` と同じ基準。
        case screen
    }

    let space: Space
    let onChange: (CGRect) -> Void

    init(in space: Space, onChange: @escaping (CGRect) -> Void) {
        self.space = space
        self.onChange = onChange
    }

    func makeNSView(context: Context) -> ReportingView {
        let view = ReportingView()
        view.space = space
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReportingView, context: Context) {
        view.onChange = onChange
        // SwiftUI 側のレイアウトの変更(ウインドウのリサイズ、タブバーの表示の切り替えなど)が、AppKit の layout() より先に
        // ここへ届くことがあるので、次のランループでも報告しておく。
        DispatchQueue.main.async {
            view.report()
        }
    }

    /// 閉包を切る(ClickZoneArea.dismantleNSViewのコメント参照)。
    static func dismantleNSView(_ view: ReportingView, coordinator: ()) {
        view.onChange = nil
    }

    /// ウインドウに入ったときと、自分の位置・大きさが変わったときに報告する。
    final class ReportingView: NSView {
        fileprivate var space = Space.window
        fileprivate var onChange: ((CGRect) -> Void)?

        override func layout() {
            super.layout()
            report()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        fileprivate func report() {
            guard let window else { return }
            let frame = convert(bounds, to: nil)
            onChange?(space == .window ? frame : window.convertToScreen(frame))
        }
    }
}
