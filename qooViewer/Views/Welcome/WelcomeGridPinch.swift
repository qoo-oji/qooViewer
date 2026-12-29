import AppKit
import SwiftUI

/// 大きさを、ピンチ1イベントぶんの変化量(`magnification`)で変える(メニューの「拡大」「縮小」も同じ積み上げ方)。
///
/// 変化量なので、いまの大きさに`(1 + magnification)`を掛けて積み上げる(足し込みではいけない理由はViewerView.applyLifecycleHandlers)。
/// 刻みへ丸めない ―― 丸めると、指をゆっくり動かしている間の1イベントぶんの変化が刻みより小さくなり、現在値から計算し直すたびに
/// 同じ値へ戻って一切動かなくなる。
func magnify<Owner: AnyObject, Size: BinaryFloatingPoint>(
    _ owner: Owner, _ size: ReferenceWritableKeyPath<Owner, Size>, in range: ClosedRange<Size>, by magnification: CGFloat
) {
    let next = range.clamping(owner[keyPath: size] * Size(1 + magnification))
    // 上限・下限に張り付いている間、同じ値を書き続けない(知らせとUserDefaultsへの空振りの書き込み)。
    if next != owner[keyPath: size] { owner[keyPath: size] = next }
}

extension View {
    /// トラックパッドのピンチでグリッドの大きさを変える(ユーザー要望 2026-09-13)。コレクションの一覧・コレクションの中・
    /// スマートライブラリ・ビューアのページ一覧が使う。
    ///
    /// - Parameters:
    ///   - scrollBox: グリッドのNSScrollView(マーキーが控えているもの)。**ポインタがこのグリッドの
    ///     上にあるか**をヒットテストで判定するために使う(下記)。
    ///   - owner: 大きさの持ち主(弱く捕まえる)と、その値・範囲。取り付けは最初に現れたときの1回だけ。
    func welcomeGridPinch<Owner: AnyObject, Size: BinaryFloatingPoint>(
        scrollBox: ScrollGeometryBox, resizing owner: Owner, _ size: ReferenceWritableKeyPath<Owner, Size>, in range: ClosedRange<Size>
    ) -> some View {
        modifier(WelcomeGridPinch(scrollBox: scrollBox) { [weak owner] magnification in
            if let owner { magnify(owner, size, in: range, by: magnification) }
        })
    }
}

/// `welcomeGridPinch`の実体。
///
/// ■ 判定は「ポインタの下にあるのがこのグリッドか」(矩形の内外ではない)
/// 矩形だけで見ると、上に重なっている
/// もの(ホバーで浮かせたサイドパネル)の上でのピンチまで横取りする。ウインドウのcontentViewで
/// ヒットテストし、当たったビューがグリッドのNSScrollViewの子孫のときだけ受け取る。
///
/// ■ 既定の処理へは渡さない
/// SwiftUIのScrollViewは既定でmagnificationを受け付けないが、将来にわたって二重に処理されない
/// ことを保証するため。
private struct WelcomeGridPinch: ViewModifier {
    let scrollBox: ScrollGeometryBox
    let onMagnify: (CGFloat) -> Void

    @State private var monitor = MagnifyMonitor()

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.install(scrollBox: scrollBox, onMagnify: onMagnify) }
            .onDisappear { monitor.remove() }
    }
}

/// NSEventモニタの持ち主。モディファイア(struct)にモニタを持たせると、閉包がモディファイアの
/// 写しごと状態を掴んでしまうので、小さな箱に分けてある。
@MainActor
private final class MagnifyMonitor {
    private let monitor = EventMonitor()

    func install(scrollBox: ScrollGeometryBox, onMagnify: @escaping (CGFloat) -> Void) {
        monitor.install(matching: .magnify) { [weak scrollBox] event in
            guard event.magnification != 0, EventMonitor.isEvent(event, over: scrollBox?.scrollView) else { return event }
            onMagnify(event.magnification)
            return nil
        }
    }

    func remove() {
        monitor.remove()
    }
}
