import SwiftUI
import AppKit
import Combine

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
struct FocusReleasingField: ViewModifier {
    /// Esc を押したとき。2 度呼ばれることがある。
    var onEscape: (() -> Void)?
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onSubmit { isFocused = false }
            .onExitCommand { isFocused = false }
            // Return・Esc も見張る。メインが込み合って、焦点が入ったことがまだ SwiftUI に伝わっていないと、上の 2 つは届かない・何も
            // しない(2026-12-31 に実測)。
            .background(ClickWatch(events: [.leftMouseDown, .rightMouseDown, .keyDown]) { area, window, event in
                guard event.type == .keyDown else { return !area.contains(event.locationInWindow) }
                // 変換中のキーは変換のもの。
                let isEscape = event.keyCode == 53
                guard isEscape || event.isReturnKey,
                      (window.firstResponder as? NSTextView)?.hasMarkedText() == false else { return false }
                if isEscape, let onEscape { DispatchQueue.main.async { onEscape() } }
                return true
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
struct ClickWatch: NSViewRepresentable {
    let events: NSEvent.EventTypeMask
    /// フォーカスを外すクリックか(自分の範囲 ―― ウインドウの座標 ―― ・ウインドウ・クリック)。
    let releases: @MainActor (NSRect, NSWindow, NSEvent) -> Bool

    func makeNSView(context: Context) -> ClickWatchNSView { ClickWatchNSView(events: events, releases: releases) }

    func updateNSView(_ nsView: ClickWatchNSView, context: Context) {}

    /// 閉包を切る(ClickZoneArea.dismantleNSView のコメント参照)。
    static func dismantleNSView(_ nsView: ClickWatchNSView, coordinator: ()) { nsView.releases = nil }
}

final class ClickWatchNSView: NSView {
    private let events: NSEvent.EventTypeMask
    fileprivate var releases: (@MainActor (NSRect, NSWindow, NSEvent) -> Bool)?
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
            // ウインドウを前に出すだけのクリックでは焦点を外さない(WindowActivationClickFilter。2026-10-07)。
            if let self, let window, event.window === window, let field = window.editedField,
               !WindowActivationClickFilter.shared.isActivationClick(event) {
                let area = convert(bounds, to: nil)
                if area.intersects(field.convert(field.bounds, to: nil)), releases?(area, window, event) == true {
                    if event.type == .keyDown {
                        // キーは先に欄へ届ける(確定・Esc の処理は欄がする)。
                        DispatchQueue.main.async { if window.editedField === field { window.makeFirstResponder(nil) } }
                    } else {
                        window.makeFirstResponder(nil)
                    }
                }
            }
            return event
        }
    }

    /// 背景として敷くだけのビューなので、クリックなどの操作は一切受け取らない
    /// (WindowMouseExitAccessorのhitTestと同じ理由)。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension View {
    /// このビューの範囲にある欄の編集が終わった(Return・焦点が外れた)ことを、AppKit から直に受ける。
    ///
    /// `@FocusState` の変化は、メインが込み合って焦点が入ったことがまだ伝わっていない間に離れると**届かない**(2026-12-31 に実測。
    /// 打った値が書かれないまま欄に残る)。離れたときに書く欄は、これも受ける。両方届くこともあるので、2 度呼ばれてよい処理を渡す(渡るのは欄のウインドウ)。
    func onTextEditingEnd(_ action: @escaping (NSWindow) -> Void) -> some View {
        background(TextEditingEndWatch(action: action))
    }
}

private struct TextEditingEndWatch: NSViewRepresentable {
    let action: (NSWindow) -> Void

    func makeNSView(context: Context) -> TextEditingEndWatchNSView { TextEditingEndWatchNSView(action: action) }

    func updateNSView(_ nsView: TextEditingEndWatchNSView, context: Context) { nsView.action = action }

    /// 閉包を切る(ClickZoneArea.dismantleNSView のコメント参照)。
    static func dismantleNSView(_ nsView: TextEditingEndWatchNSView, coordinator: ()) { nsView.action = nil }
}

private final class TextEditingEndWatchNSView: NSView {
    var action: ((NSWindow) -> Void)?
    private var observation: AnyCancellable?

    init(action: @escaping (NSWindow) -> Void) {
        self.action = action
        super.init(frame: .zero)
        observation = NotificationCenter.default.onMain(NSControl.textDidEndEditingNotification) { [weak self] note in
            guard let self, let window, let field = note.object as? NSTextField, field.window === window,
                  convert(bounds, to: nil).intersects(field.convert(field.bounds, to: nil)) else { return }
            self.action?(window)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("コードで組み立てる") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
