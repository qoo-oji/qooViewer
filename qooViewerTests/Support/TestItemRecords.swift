import Foundation
import SwiftData

@testable import qooViewer

/// 項目の記録(窓口 C の `ItemRecords`)だけが要るテストのための、その場限りの置き場所。`InMemoryLibrary` を作るまでもない
/// テスト(履歴のストアだけを試すものなど)が使う。共用のストア(`QooViewerApp.modelContainer`)には触れない。
@MainActor
enum TestItemRecords {
    /// 記録の表だけのメモリ上のストアの記録。窓口がコンテナを持ち続けるので、戻り値を持っている間は生きている。
    static func make() throws -> ItemRecords {
        let container = try ModelContainer(
            for: ItemRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ItemRecords(records: Records(modelContext: ModelContext(container)))
    }
}
