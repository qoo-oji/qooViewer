import SwiftUI
import AppKit

/// 検索欄・絞り込み欄のキーボードフォーカスを、**欄の外のクリック・Return・Esc**で外す。
///
/// ■ 経緯(ユーザー要望)
/// サイドパネルの絞り込み欄を一度クリックするとフォーカスが残り続け、ショートカットの
/// つもりで押したキーが絞り込みの文字として吸われてしまう。外すには別のモードへ切り替えて
/// 戻る・Tabを何度か押す、といった手間が要った。「欄の周りの余白をクリックしたら外れて
/// ほしい」という要望を、同じウインドウのどこをクリックしても外れる形で叶える
/// (ブックマーク・レイアウトの編集ウインドウの検索欄も、矢印キーでの移動を吸ってしまう
/// 同じ問題を持つため、アプリ内の検索欄すべてに同じものを付けてある)。
///
/// ■ なぜ自前でクリックを監視するのか
/// AppKitは、クリックされたビューがファーストレスポンダを受け取れるときだけフォーカスを
/// 移す。画像表示エリア・パネルの余白・一覧の行のように受け取らないビューをクリックしても
/// 入力欄のフォーカスは残る。そのため、ローカルモニタでクリックを見張り、自分の欄が編集中で
/// クリックがその外なら、ウインドウのファーストレスポンダを外す。イベントは消費しない
/// (行のクリックで本が開く等はそのまま動く)。別のウインドウへのクリックは関係ないので無視する。
///
/// ■ 文字は消さない
/// 消したければ各欄の×ボタン。フォーカスを外すだけなら絞り込み結果はそのまま残り、
/// 「絞り込んでおいて矢印キーで選ぶ」という使い方ができる。
extension View {
    func releasesFocusOnOutsideClick() -> some View {
        modifier(FocusReleasingField())
    }
}

private struct FocusReleasingField: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onSubmit { isFocused = false }
            .onExitCommand { isFocused = false }
            .background(ClickWatch(events: [.leftMouseDown, .rightMouseDown]) { area, _, event in
                !area.contains(event.locationInWindow)
            })
    }
}

/// 欄・領域の背後に敷く、何も描かないビュー。欄そのもののNSTextFieldはSwiftUIの内部に隠れていて取れないため、同じ大きさの
/// このビューを位置の基準にする。位置はクリックのたびに座標変換で取り直す(控えると、パネルの幅を変えた後などにずれる)。
///
/// **ウインドウに載っている間ずっと**クリックを見張り(フォーカスの有無で張り替える方式は、`@FocusState`の変化がAppKit側の
/// フォーカス移動に追随しないことがあり、実機でクリックが拾えなかった)、自分の範囲の中の欄が編集中で `releases` が true なら
/// フォーカスを外す。判定はAppKitのファーストレスポンダ(編集中はフィールドエディタのNSTextView。その`delegate`が実体の欄)を
/// 直接見るので、SwiftUI側の状態に依存しない。イベントは消費しない。
private struct ClickWatch: NSViewRepresentable {
    let events: NSEvent.EventTypeMask
    /// フォーカスを外すクリックか(自分の範囲 ―― ウインドウの座標 ―― ・ウインドウ・クリック)。
    let releases: @MainActor (NSRect, NSWindow, NSEvent) -> Bool

    func makeNSView(context: Context) -> ClickWatchNSView { ClickWatchNSView(events: events, releases: releases) }

    func updateNSView(_ nsView: ClickWatchNSView, context: Context) {}
}

private final class ClickWatchNSView: NSView {
    private let events: NSEvent.EventTypeMask
    private let releases: @MainActor (NSRect, NSWindow, NSEvent) -> Bool
    /// ビューが外れた知らせの来ないまま手放されても、持ち主と一緒に外れる(2026-10-25 のリークの点検)。
    private let clickMonitor = EventMonitor()

    init(events: NSEvent.EventTypeMask, releases: @escaping @MainActor (NSRect, NSWindow, NSEvent) -> Bool) {
        self.events = events
        self.releases = releases
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("コードで組み立てる") }

    /// 載ったら張り、外れたら外す。`.onDisappear`には頼らない(ウインドウごと閉じると呼ばれないことがあり、モニタが残った)。
    /// 別のウインドウへ移された(タブをドラッグして独立させた等)場合は、載り直した時点で張り直す。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return clickMonitor.remove() }
        clickMonitor.install(matching: events) { [weak self] event in
            self?.releaseFocusIfNeeded(for: event)
            return event
        }
    }

    private func releaseFocusIfNeeded(for event: NSEvent) {
        guard let window, event.window === window,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSView,
              // ウインドウを前に出すだけのクリックでは焦点を外さない(WindowActivationClickFilter。2026-10-07)。
              !WindowActivationClickFilter.shared.isActivationClick(event)
        else { return }
        let area = convert(bounds, to: nil)
        guard area.intersects(field.convert(field.bounds, to: nil)), releases(area, window, event) else { return }
        window.makeFirstResponder(nil)
    }

    /// 背景として敷くだけのビューなので、クリックなどの操作は一切受け取らない
    /// (WindowMouseExitAccessorのhitTestと同じ理由)。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - 領域の余白のクリックで外す(ホームのインスペクタ。2026-10-01)

extension View {
    /// この領域の中の**入力を受けない所**(余白・文字・絵)をクリックしたら、この領域の中で編集中の入力欄のフォーカスを外す。
    ///
    /// ホームのインスペクタのメタデータの欄は、欄を離れたときに書き、「＋」で足したまま空の入力欄は離れたときに消す
    /// (HomeInspectorMetadataSection)。ところが AppKit は、クリックされたビューがファーストレスポンダを受け取れるときしか
    /// フォーカスを移さないので、インスペクタの余白をクリックしても入力欄のフォーカスは残り、空の入力欄も消えなかった
    /// (利用者の指摘)。`releasesFocusOnOutsideClick` は 1 つの欄に付けてウインドウのどこのクリックでも外すが、こちらは
    /// 領域に 1 つ付け、**その領域の中のクリックだけ**を見る(一覧のクリックなどは AppKit のふつうのフォーカス移動に任せる)。
    ///
    /// ボタン・ほかの入力欄・スクロールバー(`NSControl`)と、編集中の入力欄そのもの(フィールドエディタ `NSText`)へのクリックでは
    /// 外さない ―― 「上へ」「下へ」はフォーカスのある入力欄を動かすボタンで、押す前に外すと動かす相手が無くなる。
    /// イベントは消費しない。
    func releasesFieldFocusOnBackgroundClick() -> some View {
        background(ClickWatch(events: [.leftMouseDown]) { area, window, event in
            guard area.contains(event.locationInWindow) else { return false }
            guard let content = window.contentView, let frameView = content.superview else { return true }
            var hit = content.hitTest(frameView.convert(event.locationInWindow, from: nil))
            while let view = hit {
                if view is NSControl || view is NSText { return false }
                hit = view.superview
            }
            return true
        })
    }
}
