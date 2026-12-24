import Foundation
import SwiftData

/// ページごとに利用者が決めた画像の向き(`PageRotationOverride` の値の型。2026-12-14、DB 操作の共通部品化の段 3 ――
/// .claude/plans/db-commonization-plan-2026-12-14.md)。列の意味はモデルのコメントのとおり。
///
/// 本とページの組で 1 行(`rowsPerBook` = ページごとに 1 行)。同じ組の行は窓口の `insert` が 1 つに保つ。
nonisolated struct PageRotationRow: Equatable {
    var bookID: String
    var pageKey: String
    /// 元の画素から見た時計回りの回転(読むときは `PageRotation.normalized` を通す)。
    var rotation: Int
    var updatedAt: Date

    /// 新しい行(回転は 0 / 90 / 180 / 270 へ揃え、更新日は今。モデルの init と同じ)。
    init(bookID: String, pageKey: String, rotation: Int) {
        self.bookID = bookID
        self.pageKey = pageKey
        self.rotation = PageRotation.normalized(rotation)
        updatedAt = Date()
    }
}

nonisolated extension PageRotationRow: RecordRow, UnownedRow {
    typealias Model = PageRotationOverride

    static var rowsPerBook: RowsPerBook<PageRotationRow> { .onePerPage(\.pageKey) }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {
        if let key = relocate(pageKey) { pageKey = key }
    }

    init(model: PageRotationOverride) {
        bookID = model.bookID
        pageKey = model.pageKey
        rotation = model.rotation
        updatedAt = model.updatedAt
    }

    func makeModel() -> PageRotationOverride {
        PageRotationOverride(bookID: bookID, pageKey: pageKey, rotation: rotation)
    }

    func write(to model: PageRotationOverride, changedFrom old: PageRotationRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.pageKey != pageKey { model.pageKey = pageKey }
        if old?.rotation != rotation { model.rotation = rotation }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
    }
}
