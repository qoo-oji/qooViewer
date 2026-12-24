import Foundation
import SwiftData

/// ブックマーク(`Bookmark` の値の型。2026-12-14、DB 操作の共通部品化の段 2 ―― .claude/plans/db-commonization-plan-2026-12-14.md)。
/// 列の意味はモデルのコメントのとおり。
///
/// `id` はブックマーク自身の id(モデルの `id`)で、窓口が行ごとに振る `RecordID` とは別のもの。画面・取り消しの控えはこの id で
/// ブックマークを指し、書く・消す前に窓口の行から引き直す(BookmarkStore)。取り消しで同じ値の行を作り直すので、作り直した行も同じ id。
///
/// 2026-12-13 から読み書きしない旧列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)は持たない。差分の書き込みは
/// 持たない列に触れないので、残っている値はそのまま(`ItemRecords.migrateIfNeeded` が読む移行の元)。
nonisolated struct BookmarkRow: Equatable, Identifiable {
    var id: UUID
    var bookID: String
    var pageIndex: Int
    var pageKey: String?
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var isEpubDerived: Bool

    /// 新しいブックマーク(モデルの init と同じ既定: id は新しく、作成日・更新日は今)。
    init(bookID: String, pageIndex: Int, pageKey: String? = nil, name: String, isEpubDerived: Bool = false) {
        id = UUID()
        self.bookID = bookID
        self.pageIndex = pageIndex
        self.pageKey = pageKey
        self.name = name
        let now = Date()
        createdAt = now
        updatedAt = now
        self.isEpubDerived = isEpubDerived
    }

    /// 本が付け替えられた後の値(bookID と、フォルダの本ならページの鍵も。`PageKeyRelocation`)。2026-10-04 の監査 BE-13:
    /// 消した時点の値のまま書き戻すと、その間に改名・移動された本では古いパスに行ができた(取り消しの控え ―― DataUndoSteps)。
    func relocated(to newBookID: String) -> BookmarkRow {
        var moved = self
        moved.pageKey = pageKey.map { PageKeyRelocation.relocated($0, fromBookID: bookID, toBookID: newBookID) ?? $0 }
        moved.bookID = newBookID
        return moved
    }
}

nonisolated extension BookmarkRow: OwnedRow {
    static var owner: ItemRecords.Owner { .bookmark }

    typealias Model = Bookmark

    /// 本ごとに何行も持つ(`rows(bookID:)` はその本の行を全部返す)。
    static var rowsPerBook: RowsPerBook<BookmarkRow> { .many }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {
        if let key = pageKey.flatMap(relocate) { pageKey = key }
    }

    init(model: Bookmark) {
        id = model.id
        bookID = model.bookID
        pageIndex = model.pageIndex
        pageKey = model.pageKey
        name = model.name
        createdAt = model.createdAt
        updatedAt = model.updatedAt
        isEpubDerived = model.isEpubDerived
    }

    func makeModel() -> Bookmark {
        Bookmark(bookID: bookID, pageIndex: pageIndex, name: name)
    }

    func write(to model: Bookmark, changedFrom old: BookmarkRow?) {
        // 作り直し(取り消しの書き戻し)でも元の行と同じ id・日付になるよう、old が nil なら全部を書く。
        if old?.id != id { model.id = id }
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.pageIndex != pageIndex { model.pageIndex = pageIndex }
        if old == nil || old?.pageKey != pageKey { model.pageKey = pageKey }
        if old?.name != name { model.name = name }
        if old?.createdAt != createdAt { model.createdAt = createdAt }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
        if old?.isEpubDerived != isEpubDerived { model.isEpubDerived = isEpubDerived }
    }
}
