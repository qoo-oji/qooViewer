import SwiftUI

/// 「画像を回転」の 1 ページ分の項目(メニューバーと右クリックメニュー。2026-12-18 に、並びと文言を手で揃えていた 2 つの写しを
/// まとめた。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B17)。
/// 「元の向きに戻す」は記録のあるページでだけ押せる(押せるのに何もしない項目を作らない ―― CLAUDE.md。項目の数は変えない)。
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
