import Foundation
@testable import qooViewer

extension DocumentRef {
    /// テストの使い捨ての場所のファイルを、保存物の窓口の参照にする(フォルダはテストの根として作る)。
    nonisolated static func testFile(_ url: URL) -> DocumentRef {
        DocumentRef(folder: DocumentFolder(testRoot: url.deletingLastPathComponent()), name: url.lastPathComponent)
    }
}

extension DocumentRef {
    /// 文書のファイルの場所(テストが中身を直に確かめる・壊すため)。
    nonisolated var fileURLForTesting: URL {
        folder.url.appendingPathComponent(name, isDirectory: false)
    }
}
