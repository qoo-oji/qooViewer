import AppKit
import SwiftUI

extension View {
    /// ツールチップ。`.help` ではなく、カーソルが乗っている間だけ敷く AppKit のツールチップ(`NSView.toolTip`)で出す。
    ///
    /// **`.help` を使わないこと**(check-api-bans が止める)。カーソルを止めても出なくなることがある(2026-12-23、ユーザー報告)。
    /// macOS 27.2.1 で、`.help` を受け持つ AppKit の内部の追跡(`NSViewDynamicToolTipManager`。ウインドウの中身全体で 1 つ)を記録した:
    /// カーソルが何も無い所で止まると追跡は休み、「カーソルが離れた」の知らせで再開するが、その知らせが届かないことがあり、休んだままの間は
    /// どの `.help` も出なかった(ウインドウがキーになり直すと戻った)。SwiftUI だけの小さなアプリでも同じになった。同じ状態でも
    /// `NSView.toolTip` は出た。
    ///
    /// 常に敷かず `onHover` の間だけにするのは、`NSView.toolTip` が SwiftUI の透明度・当たり判定・上に重なったビューに関わらず出るため
    /// (隠した・覆われた部品のものまで出た)と、一覧の行ごとに NSView を持たないため
    /// (置いたまま文だけ出し入れする形は、行の多い一覧のスクロールの CPU が約 35% 増えた。今の形は約 8%)。右クリックのメニューの表示中は
    /// `onHover` が届かず、出し入れは起きない(macOS 27.2.1 で実測。メニュー中の構造の変化は `SidePanelContextHighlight` の注意)。
    ///
    /// 同じ範囲に 2 つ重ねないこと。内側だけが出る。
    func toolTip(_ key: String.LocalizationValue) -> some View {
        modifier(LocalizedToolTip(key: key))
    }

    /// 訳さない文字列(名前・パス・訳し終えた文)のツールチップ。空なら出さない。文字列リテラルは上(訳す方)が選ばれる。
    @_disfavoredOverload
    func toolTip(_ text: String) -> some View {
        modifier(ToolTip(text: text))
    }
}

private struct LocalizedToolTip: ViewModifier {
    @Environment(\.locale) private var locale
    let key: String.LocalizationValue

    func body(content: Content) -> some View {
        content.modifier(ToolTip(text: locale.text(key)))
    }
}

private struct ToolTip: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @State private var isInnerShown = false
    let text: String

    func body(content: Content) -> some View {
        let isShown = isHovered && !text.isEmpty
        content
            // 無効な部品の説明も出す。`onHover` は無効な間は呼ばれないので、外側だけ有効にし、中身には元の値を渡す。
            .environment(\.isEnabled, isEnabled)
            .onPreferenceChange(ToolTipShownKey.self) { isInnerShown = $0 }
            .onHover { isHovered = $0 }
            .environment(\.isEnabled, true)
            // 内側のツールチップ(行の中のボタンなど)の上では外側を外す。敷いたままだと、内側から戻ったときに外側が出ない。
            .background { if isShown && !isInnerShown { ToolTipArea(text: text) } }
            .preference(key: ToolTipShownKey.self, value: isShown || isInnerShown)
            // `.help` が付けていた読み上げの説明。
            .accessibilityHint(Text(verbatim: text))
    }
}

private struct ToolTipShownKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct ToolTipArea: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> ToolTipAreaView { ToolTipAreaView() }

    func updateNSView(_ nsView: ToolTipAreaView, context: Context) {
        // 同じ文字列でも入れ直すと、出ているツールチップが消えうる。
        if nsView.toolTip != text { nsView.toolTip = text }
    }
}

/// クリックは受けない(背景に敷くだけ)。
private final class ToolTipAreaView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
