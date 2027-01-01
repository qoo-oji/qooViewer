import SwiftUI

/// 「画像を回転」の 1 ページ分の項目(メニューバーと右クリックメニュー。2026-12-18 に、並びと文言を手で揃えていた 2 つの写しを
/// まとめた。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B17)。
/// 「元の向きに戻す」は記録のあるページでだけ押せる(押せるのに何もしない項目を作らない ―― .claude/rules/dialogs-and-failures.md。項目の数は変えない)。
struct PageRotationMenuItems: View {
    let hasOverride: Bool
    let rotate: (PageRotationCommand) -> Void

    var body: some View {
        Button("Rotate Right 90°") { rotate(.rotateRight) }
        Button("Rotate Left 90°") { rotate(.rotateLeft) }
        Button("Rotate 180°") { rotate(.rotate180) }
        Divider()
        Button("Reset to Original Orientation") { rotate(.reset) }
            .disabled(!hasOverride)
    }
}

/// 「レイアウト」の 1 ページ分の項目(設計コンセプト 3.2 節。メニューバーと右クリックメニュー)。「レイアウト情報を削除」は、記録の
/// あるページでだけ出す。
struct PageLayoutMenuItems: View {
    let hasOverride: Bool
    let set: (PageLayoutState) -> Void
    let clear: () -> Void

    var body: some View {
        Button("Set as Single Page") { set(.single) }
        Button("Set as Spread Right Page") { set(.spreadRight) }
        Button("Set as Spread Left Page") { set(.spreadLeft) }
        Button("Set as Excluded (Hidden)") { set(.excluded) }
        if hasOverride {
            Divider()
            Button("Delete Layout Info", action: clear)
        }
    }
}
