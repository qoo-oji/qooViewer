import Foundation
import Synchronization

@testable import qooViewer

/// ビューアで開いている本のパスの代わり(テストごとに 1 つ)。操作の環境(`FileOperationEnvironment.openBookPaths`)がここを読むので、
/// 操作の途中でも差し替えられる。
nonisolated final class OpenBookPaths: Sendable {
    private let storage = Mutex<[String]>([])

    var paths: [String] {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }
}

nonisolated extension FileOperationEnvironment {
    /// 開いている本を `books` から読む環境。
    func reading(_ books: OpenBookPaths) -> FileOperationEnvironment {
        var environment = self
        environment.openBookPaths = { books.paths }
        return environment
    }
}

nonisolated extension FileSystem {
    /// 書きかけの項目を 1 つ作って `body` に書かせ、そのまま利用者のものにする(書き手だけを確かめるテスト)。
    static func writing<T>(at url: URL, _ body: (PendingItem, borrowing FileAccess) throws -> T) rethrows -> T {
        let item = PendingItem(target: url)
        let result = try FileSystem.onCurrentThread { try body(item, $0) }
        item.didPlace()
        return result
    }
}

/// 書き出しのテストは、アプリと同じ「1 ファイルを置く」口(`FileItems.place(at:)`)を通して書く。
extension CbzExporter {
    static func export(_ input: BookExportInput, options: BookExportOptions, to url: URL) async throws {
        try await FileItems().place(at: url) { try await export(input, options: options, to: $0) }
    }
}

extension EpubExporter {
    static func export(_ input: BookExportInput, options: BookExportOptions, to url: URL) async throws {
        try await FileItems().place(at: url) { try await export(input, options: options, to: $0) }
    }
}

extension PDFExporter {
    static func export(_ input: BookExportInput, options: BookExportOptions, to url: URL) async throws {
        try await FileItems().place(at: url) { try await export(input, options: options, to: $0) }
    }
}
