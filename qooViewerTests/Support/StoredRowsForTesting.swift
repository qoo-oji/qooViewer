import Foundation
import SwiftData

@testable import qooViewer

/// 保存先の行をテストが直に取り出す口(2026-12-08、保存データの読み書きの共通化の段 5e ―― 仕様 M7 の許した形、段 5e の決定 4)。
///
/// 窓口は値の写しを返すので、写しを書き換えても保存データは変わらない。窓口の書く口を通さずに保存先の状態を作る必要があるテスト
/// (窓口が `libraries` だけを知らせる場面・以前の版が残した行の形)だけが、テストが自分で作った DB からここで行を引いて書く。
/// 書いた後は窓口の `reload()` などで写しを取り直す。
@MainActor
extension ModelContext {
    /// その id のコレクショングループの行(無ければ落ちる ―― テストの前提)。
    func libraryRowForTesting(_ id: UUID) throws -> BookLibrary {
        let rows = try fetch(FetchDescriptor<BookLibrary>())
        guard let row = rows.first(where: { $0.id == id }) else {
            throw StoredRowMissing(id: id)
        }
        return row
    }

    /// その場所の同定の記録の行の同一性(段 5f ―― 記録が作り直されずに同じ行のままかを見るテスト)。無ければ nil。
    func fileRecordRowIDForTesting(path: String) throws -> PersistentIdentifier? {
        try fetch(FetchDescriptor<FileRecord>()).first { $0.path == MountTable.normalized(path) }?.persistentModelID
    }

    /// その場所の同定の記録の行(窓口の書く口では作れない形を作るテスト ―― 更新日を昔へ戻すなど。無ければ落ちる)。
    func fileRecordRowForTesting(path: String) throws -> FileRecord {
        guard let row = try fetch(FetchDescriptor<FileRecord>()).first(where: { $0.path == MountTable.normalized(path) }) else {
            throw StoredRowMissing(id: UUID())
        }
        return row
    }
}

struct StoredRowMissing: Error {
    let id: UUID
}
