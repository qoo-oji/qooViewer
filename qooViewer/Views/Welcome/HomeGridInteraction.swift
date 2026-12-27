import AppKit
import SwiftUI

/// ホームのグリッドのクリックとキーの読み方(2026-09-27、ホームの操作の統一。.claude/plans/home-interaction-design.md)。
///
/// 本棚のコレクションの一覧・コレクションの中・スマートライブラリで、**同じ出来事を同じ意味に読む**ための共通部分。
/// 規則はスマートライブラリのグリッド(2026-09-22)が先に決めたもの ―― クリックで選ぶ、⌘ で足す/外す、⇧ で範囲、
/// ダブルクリック・Return・Enter・⌘↓ で開く、⌘↑・Esc で入れ物(コレクション・束)から出る、矢印・Home/End・PageUp/PageDown・
/// 頭文字(type-select)。環境設定「クリック 1 回で開く」(`AppPreferences.homeOpensWithSingleClick`)を入れると、ふつうの
/// クリックが「開く」になる。
nonisolated enum HomeGridInteraction {
    enum ClickAction: Equatable, Sendable {
        case open
        case select(GridSelectionClick)
        /// 何もしない(「クリック 1 回で開く」のときのダブルクリックの 2 回目)。
        case ignore
    }

    /// セルのクリックの意味。修飾キーと回数は**クリックの出来事から読む**(SwiftUI の `TapGesture` は修飾キーもクリックの回数も
    /// 渡さない。回数ごとに別の `TapGesture` を重ねると、1 回のクリックがダブルクリックの間隔ぶん待たされる)。
    ///
    /// 「クリック 1 回で開く」のとき、ダブルクリックの 2 回目は捨てる ―― 1 回目でコレクションに入ったあと、2 回目が中の同じ位置の
    /// 本に届いて開いてしまうため。
    static func clickAction(clickCount: Int, modifiers: NSEvent.ModifierFlags, opensWithSingleClick: Bool) -> ClickAction {
        if clickCount >= 2 { return opensWithSingleClick ? .ignore : .open }
        if modifiers.contains(.command) { return .select(.toggle) }
        if modifiers.contains(.shift) { return .select(.extend) }
        return opensWithSingleClick ? .open : .select(.plain)
    }

    /// いま処理しているクリックの意味(`NSApp.currentEvent` から)。
    ///
    /// 「クリック 1 回で開く」のとき、ダブルクリックの 1 回目がウインドウを前に出すだけのクリック(`WindowActivationClickFilter`
    /// が受けて、グリッドへ届いていない)なら、2 回目を 1 回目として読む ―― 2 回目を捨てる決まりのせいで、後ろのウインドウの
    /// タイルをダブルクリックしても何も起きなかった(2026-10-07 のレビュー)。ふだんの設定では 2 回目はそのまま「開く」。
    @MainActor
    static func currentClickAction(opensWithSingleClick: Bool) -> ClickAction {
        let event = NSApp.currentEvent
        var clickCount = event?.clickCount ?? 1
        if opensWithSingleClick, clickCount == 2, let event,
           WindowActivationClickFilter.shared.firstClickWasActivation(of: event) {
            clickCount = 1
        }
        return clickAction(
            clickCount: clickCount,
            modifiers: event?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? [],
            opensWithSingleClick: opensWithSingleClick
        )
    }

    enum KeyCommand: Equatable, Sendable {
        /// Return・Enter・⌘↓。
        case open
        /// ⌘↑・Esc(入れ物から出る)。
        case leave
        case move(GridKeyboardNavigation.Direction, extending: Bool)
        case jump(JumpKind, extending: Bool)
        case typeSelect(String)
    }

    enum JumpKind: Equatable, Sendable {
        case first, last, pageUp, pageDown

        /// `GridSelection.jump` に渡す形。`step` は 1 画面ぶんの件数(PageUp / PageDown)。
        func gridJump(step: Int) -> GridSelectionJump {
            switch self {
            case .first: .first
            case .last: .last
            case .pageUp: .pageUp(step)
            case .pageDown: .pageDown(step)
            }
        }
    }

    /// ⌫・⌦。**⌫ は U+007F で届く**(2026-12-20 実測)。`KeyEquivalent.delete` は U+0008 なので一致せず、それまで ⌫ は効いていなかった。
    static func isDelete(_ key: KeyEquivalent) -> Bool {
        key == KeyEquivalent("\u{7F}") || key == .deleteForward
    }

    /// キーの意味。⌥・⌃ の付いたキー、⌘ の付いたほかのキーは受けない(メニューへ渡す)。
    static func keyCommand(key: KeyEquivalent, characters: String, modifiers: EventModifiers) -> KeyCommand? {
        guard modifiers.isDisjoint(with: [.option, .control]) else { return nil }
        let command = modifiers.contains(.command)
        let extending = modifiers.contains(.shift)
        switch key {
        case .return, KeyEquivalent("\u{03}"):
            // Return とテンキーの Enter。
            return command ? nil : .open
        case .upArrow where command:
            return .leave
        case .downArrow where command:
            return .open
        case .escape:
            return command ? nil : .leave
        case _ where command:
            return nil
        case .upArrow: return .move(.up, extending: extending)
        case .downArrow: return .move(.down, extending: extending)
        case .leftArrow: return .move(.left, extending: extending)
        case .rightArrow: return .move(.right, extending: extending)
        case .home: return .jump(.first, extending: extending)
        case .end: return .jump(.last, extending: extending)
        case .pageUp: return .jump(.pageUp, extending: extending)
        case .pageDown: return .jump(.pageDown, extending: extending)
        default:
            // 文字のキーは type-select。制御文字・矢印などの機能キー(U+F700〜)は受けない。
            return characters.isTypeSelectText ? .typeSelect(characters) : nil
        }
    }
}

nonisolated extension String {
    /// type-select に使う文字か(空・制御文字・矢印などの機能キー(U+F700〜U+F8FF)でない)。
    var isTypeSelectText: Bool {
        !isEmpty && unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
        }
    }
}
