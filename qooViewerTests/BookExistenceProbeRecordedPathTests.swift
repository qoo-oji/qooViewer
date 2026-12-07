import Foundation
import Testing

@testable import qooViewer

/// 裏のブックマークの解決のオプション(`BookmarkResolution`)。この名前のファイルには以前「記録したパスに今、本があるか」
/// (`BookExistenceProbe.evaluateAtRecordedPath`)のテストがあった。2026-12-06(同定の共通化の段 3d)にその判定は同定の記録の判定へ
/// 移り(`FileRecordStoreTests` の使うときの判定)、ここにはこの 1 件だけが残った。
struct BookExistenceProbeRecordedPathTests {
    @Test("裏の解決は繋がっていないボリュームへ繋ぎに行かず画面も出さない、開く操作は繋ぎに行く")
    func backgroundResolutionNeverMounts() {
        let background = BookmarkResolution.options(for: .background)
        #expect(background.contains(.withSecurityScope))
        #expect(background.contains(.withoutMounting))
        #expect(background.contains(.withoutUI))
        let userOpen = BookmarkResolution.options(for: .userOpen)
        #expect(userOpen.contains(.withSecurityScope))
        #expect(!userOpen.contains(.withoutMounting))
    }
}
