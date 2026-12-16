import Foundation
@testable import qooViewer

extension DocumentRef {
    /// テストの使い捨ての場所のファイルを、保存物の窓口の参照にする(フォルダはテストの根として作る)。
    nonisolated static func testFile(_ url: URL) -> DocumentRef {
        DocumentRef(folder: DocumentFolder(testRoot: url.deletingLastPathComponent()), name: url.lastPathComponent)
    }
}
