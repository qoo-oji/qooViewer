import Foundation
import SwiftData

/// ページ単位のレイアウト(単ページ/見開き右/見開き左/除外。`PageLayoutOverride` の値の型。2026-12-14、DB 操作の共通部品化の段 3 ――
/// .claude/plans/db-commonization-plan-2026-12-14.md)。列の意味はモデルのコメントのとおり。
///
/// 本とページの組で 1 行(`rowsPerBook` = ページごとに 1 行)。同じ組の行は窓口の `insert` が 1 つに保つ。
/// モデルの `compositeKey`(デバッグ用。保存すると NUL の手前で切れる)は持たず、`write(to:)` が本とページの鍵から書く。
nonisolated struct PageLayoutRow: Equatable {
    var bookID: String
    var pageKey: String
    var stateRaw: String
    var updatedAt: Date

    /// 新しい行(更新日は今。モデルの init と同じ)。
    init(bookID: String, pageKey: String, state: PageLayoutState) {
        self.bookID = bookID
        self.pageKey = pageKey
        stateRaw = state.rawValue
        updatedAt = Date()
    }

    /// 状態。書くと更新日を今にする(以前のモデルの `state` と同じ決まり。同じ状態を書き直しても進む)。
    var state: PageLayoutState {
        get { PageLayoutState(rawValue: stateRaw) ?? .single }
        set {
            stateRaw = newValue.rawValue
            updatedAt = Date()
        }
    }
}

nonisolated extension PageLayoutRow: RecordRow, UnownedRow {
    typealias Model = PageLayoutOverride

    static var rowsPerBook: RowsPerBook<PageLayoutRow> { .onePerPage(\.pageKey) }

    mutating func relocatePageKeys(_ relocate: (String) -> String?) {
        if let key = relocate(pageKey) { pageKey = key }
    }

    init(model: PageLayoutOverride) {
        bookID = model.bookID
        pageKey = model.pageKey
        stateRaw = model.stateRaw
        updatedAt = model.updatedAt
    }

    func makeModel() -> PageLayoutOverride {
        PageLayoutOverride(bookID: bookID, pageKey: pageKey, state: state)
    }

    func write(to model: PageLayoutOverride, changedFrom old: PageLayoutRow?) {
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.pageKey != pageKey { model.pageKey = pageKey }
        if old?.bookID != bookID || old?.pageKey != pageKey {
            model.compositeKey = PageLayoutOverride.makeCompositeKey(bookID: bookID, pageKey: pageKey)
        }
        if old?.stateRaw != stateRaw { model.stateRaw = stateRaw }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
    }
}
