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
}

struct StoredRowMissing: Error {
    let id: UUID
}
