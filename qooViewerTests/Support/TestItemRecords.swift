import Foundation
import SwiftData

@testable import qooViewer

/// 項目の記録(窓口 C の `ItemRecords`)だけが要るテストのための、その場限りの置き場所。`InMemoryLibrary` を作るまでもない
/// テスト(履歴のストアだけを試すものなど)が使う。共用のストア(`QooViewerApp.modelContainer`)には触れない。
@MainActor
enum TestItemRecords {
    /// アプリと同じスキーマのメモリ上のストアの記録(段 11 から履歴の行も窓口の表で、付け替えの役は読書位置の表も読む)。
    /// 窓口がコンテナを持ち続けるので、戻り値を持っている間は生きている。
    static func make() throws -> ItemRecords {
        let container = try ModelContainer(
            for: QooViewerApp.modelSchema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ItemRecords(records: Records(container: container))
    }
}
