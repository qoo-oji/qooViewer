import AppKit
import SwiftUI

/// ホームのグリッドのクリックとキーの読み方(2026-09-27、ホームの操作の統一。docs/plans/home-interaction-design.md)。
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
            guard !characters.isEmpty,
                  characters.unicodeScalars.allSatisfy({ scalar in
                      !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
                          && scalar.value != 0x7F
                  })
            else { return nil }
            return .typeSelect(characters)
        }
    }
}

/// グリッドの選んだ枠を見える位置へ送る(本棚の 2 画面。帯の `MarqueeSelection` が控えているセルの矩形と裏の `NSScrollView` を使う)。
///
/// **どのセルも同じ高さ**(タイルは札 + 名前 1 行、コレクションの中はカバー + 文字 0〜1 行で、1 つの画面の中では揃う)なので、
/// 行の位置は「外周の余白 + 行 × (セルの高さ + 行間)」で決まる。セルの高さは作られているセルの矩形から取る(Lazy なので、
/// 行き先のセルはまだ作られていないことがある)。見えていれば動かさず、はみ出したぶんだけ動かす(スマートライブラリと同じ)。
@MainActor
enum HomeGridReveal {
    static func reveal(row: Int, marquee: MarqueeSelection, padding: CGFloat, spacing: CGFloat) {
        guard let cellHeight = marquee.anyFrame?.height, cellHeight > 0,
              let bounds = ScrollViewBounds(marquee.scrollBox.scrollView)
        else { return }
        let top = padding + CGFloat(row) * (cellHeight + spacing)
        let bottom = top + cellHeight
        let visibleTop = bounds.position.y
        let visibleBottom = visibleTop + bounds.visibleSize.height
        let target: CGFloat
        if top - padding < visibleTop {
            target = max(0, top - padding)
        } else if bottom + padding > visibleBottom {
            target = bottom + padding - bounds.visibleSize.height
        } else {
            return
        }
        bounds.scroll(to: CGPoint(x: bounds.position.x, y: target))
    }

    /// 1 画面に収まる行の数(PageUp / PageDown)。
    static func rowsPerPage(marquee: MarqueeSelection, spacing: CGFloat) -> Int {
        guard let cellHeight = marquee.anyFrame?.height, cellHeight > 0,
              let bounds = ScrollViewBounds(marquee.scrollBox.scrollView)
        else { return 1 }
        return max(1, Int(bounds.visibleSize.height / (cellHeight + spacing)))
    }
}

/// 本棚の 2 画面(コレクションの一覧・コレクションの中)のクリックとキーの扱い(2026-12-18。
/// docs/plans/duplicate-implementations-audit-2026-12-18.md の B11)。2 つの画面が同じ `clicked`・`handleKey` を
/// 写していたのを、ここ 1 つにした。画面ごとに違うのは、並び・頭文字で見る名前・Delete の意味・Esc の行き先だけ。
@MainActor
enum HomeGridKeys {
    /// セルのクリック。ふつうは選び、ダブルクリックで開く(環境設定「クリック 1 回で開く」なら 1 回で開く)。
    static func click<ID>(
        _ id: ID, selection: inout GridSelection<ID>, order: [ID], opensWithSingleClick: Bool, open: () -> Void
    ) {
        switch HomeGridInteraction.currentClickAction(opensWithSingleClick: opensWithSingleClick) {
        case .open:
            open()
        case .select(let click):
            selection.click(id, click, order: order)
        case .ignore:
            break
        }
    }

    /// 画面の形(1 行の数と帯)。PageUp / PageDown と、選んだ枠を見える位置へ送るのに使う。
    struct Layout {
        let columns: Int
        let marquee: MarqueeSelection
        let padding: CGFloat
        let spacing: CGFloat
    }

    /// - Parameters:
    ///   - names: 頭文字(type-select)で見る名前(`order` と同じ並び)。頭文字を打ったときだけ求める。
    ///   - focusSidebar: Tab(左ペインの一覧へ焦点を移す。ファイルブラウザのツリー ⇄ 一覧と同じ。2026-12-05)。
    ///     ⇧Tab は受けない(標準のキーの巡回へ渡す。Tab を全部ここで取ると、検索欄やインスペクタの欄へキーで行けなくなる ――
    ///     8 回目のコードレビュー)。
    ///   - delete: Delete(⌫ / ⌦)。断るときは呼ばれた側が鳴らす。
    ///   - leave: Esc・⌘↑(入れ物から出る)。nil ならいちばん外側で、Esc は検索欄などへ渡す。
    static func handle<ID>(
        _ press: KeyPress,
        selection: inout GridSelection<ID>,
        order: [ID],
        names: () -> [String],
        typeSelect: inout TypeSelect,
        layout: Layout,
        focusSidebar: () -> Void,
        delete: () -> Void,
        open: (ID) -> Void,
        leave: (() -> Void)?
    ) -> KeyPress.Result {
        let plain = press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
        if press.key == .tab, plain {
            focusSidebar()
            return .handled
        }
        if press.key == .delete || press.key == .deleteForward, plain {
            delete()
            return .handled
        }
        guard let command = HomeGridInteraction.keyCommand(
            key: press.key, characters: press.characters, modifiers: press.modifiers
        ) else { return .ignored }
        var target: ID?
        switch command {
        case .open:
            let selected = order.filter(selection.ids.contains)
            guard let only = selected.first else { return .handled }
            // 複数を選んでいるときに 1 つだけ開くと、どれが開いたのか読めない(スマートライブラリと同じ)。
            guard selected.count == 1 else {
                UserFeedback.beep()
                return .handled
            }
            open(only)
            return .handled
        case .leave:
            guard let leave else { return .ignored }
            leave()
            return .handled
        case .move(let direction, let extending):
            target = selection.move(direction, extending: extending, order: order, columns: layout.columns)
        case .jump(let kind, let extending):
            let step = HomeGridReveal.rowsPerPage(marquee: layout.marquee, spacing: layout.spacing) * layout.columns
            target = selection.jump(kind.gridJump(step: step), extending: extending, order: order)
        case .typeSelect(let characters):
            let current = selection.cursor.flatMap { order.firstIndex(of: $0) }
            if let index = typeSelect.match(characters, names: names(), current: current) {
                selection.select(order[index])
                target = order[index]
            }
        }
        if let target, let index = order.firstIndex(of: target) {
            HomeGridReveal.reveal(
                row: index / layout.columns, marquee: layout.marquee, padding: layout.padding, spacing: layout.spacing
            )
        }
        return .handled
    }
}
