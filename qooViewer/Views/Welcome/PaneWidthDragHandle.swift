import SwiftUI

/// 区切り線の上の、隣のペインの幅を変える掴みどころ(ホームの左右のペイン・サイドパネル・しおりの一覧の列)。
///
/// **座標はウインドウ全体で読む** ―― 掴みどころ自身は幅に合わせて動くので、自分の座標で読むとドラッグの出力が
/// 自分の位置を動かし、震える(サイドパネルで実際に起きた自己参照ループ)。
/// ドラッグ中の幅は呼び出し側の `liveWidth` に置き、**離したときだけ** `onCommit` で保存させる(毎フレーム保存しない)。
struct PaneWidthDragHandle: View {
    /// 広げる向き。左のペイン(ツリー)は右へ引くと広がり、右のペイン(インスペクタ)は左へ引くと広がる。
    enum GrowthDirection {
        case trailing, leading
    }

    let currentWidth: CGFloat
    let range: ClosedRange<CGFloat>
    let growth: GrowthDirection
    @Binding var liveWidth: CGFloat?
    let onCommit: (CGFloat) -> Void

    @State private var dragStartWidth: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            // 左右矢印のカーソルは hoverCursor で(2026-09-27、監査 38。以前は onHover で直に push / pop していて、掴んだまま
            // ペインが消えると pop されずにカーソルが残りえた ―― HoverCursor.swift の決まり)。
            .hoverCursor(.resizeLeftRight)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if liveWidth == nil { dragStartWidth = currentWidth }
                        let delta = value.location.x - value.startLocation.x
                        let proposed = dragStartWidth + (growth == .trailing ? delta : -delta)
                        liveWidth = range.clamping(proposed)
                    }
                    .onEnded { _ in
                        if let liveWidth { onCommit(liveWidth) }
                        liveWidth = nil
                    }
            )
    }
}

extension View {
    /// 端を引いて幅を変えられるペイン(ホームの左右のペイン・サイドパネル)。`width` は選んだ幅、`liveWidth` はドラッグの間の幅。
    ///
    /// ウインドウが狭ければ、選んだ幅は変えずに `range` の下限まで縮める(並べる HStack は、隣に要る幅を先に取り置いてから、
    /// 優先するペインへ残りを渡す)。幅を固定していたら、隣の最小の幅との合計が入りきらず、中身が左右へはみ出した
    /// (2026-12-28 の実機: 幅 900 で 480 まで広げたサイドパネルと、左右とも 480 にしたホーム)。
    ///
    /// 縮んでいる間に引いたら、見えている幅から測り、離した所を新しく選んだ幅にする(引くのは選び直し。縮む前の幅は残さない)。
    func resizablePane(
        width: Binding<CGFloat>, liveWidth: Binding<CGFloat?>, range: ClosedRange<CGFloat>, growth: PaneWidthDragHandle.GrowthDirection
    ) -> some View {
        modifier(ResizablePane(width: width, liveWidth: liveWidth, range: range, growth: growth))
    }
}

private struct ResizablePane: ViewModifier {
    @Binding var width: CGFloat
    @Binding var liveWidth: CGFloat?
    let range: ClosedRange<CGFloat>
    let growth: PaneWidthDragHandle.GrowthDirection

    /// ドラッグしていない間に、実際に取れた幅(掴みどころの位置)。
    @State private var restingWidth: CGFloat?

    func body(content: Content) -> some View {
        content
            .frame(minWidth: range.lowerBound, maxWidth: range.clamping(liveWidth ?? width))
            // 隣との境目の掴みどころ。**確定した幅の位置から動かさない**(ドラッグ中の幅に合わせて動かすと震えた。
            // PaneWidthDragHandle の型コメント)。
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    PaneWidthDragHandle(
                        currentWidth: proxy.size.width, range: range, growth: growth,
                        liveWidth: $liveWidth, onCommit: { width = $0 }
                    )
                    .offset(x: growth == .trailing ? (restingWidth ?? proxy.size.width) - 4 : -4)
                    .onChange(of: liveWidth == nil ? proxy.size.width : nil, initial: true) { _, resting in
                        if let resting { restingWidth = resting }
                    }
                }
            }
            .layoutPriority(1)
            .zIndex(1)
    }
}
