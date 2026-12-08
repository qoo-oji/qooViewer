import Combine
import Foundation

/// 「ブックマーク・レイアウトの編集」ウインドウ(`BookmarkEditorView`)が握る本の ID ―― 左ペインで選んだ本と、出している 3 つの削除の確認の
/// 相手(2026-12-08、保存データの読み書きの共通化の段 5g でビューの @State から移した ―― 表 E の「移動に付いていく画面」のブックマークの一覧と、
/// 台帳 B:E10:S3〜S7 の確認を、テストから届くようにするため。作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g2・g7)。
///
/// 編集中の本が付け替えられた(改名・移動・自動リネーム・アプリの外での移動を見つけた付け替え)ら、選択と出している確認の相手を新しい bookID へ
/// 移す(2026-10-04 の監査 BE-7。BookRelocationNotice)。以前は選択が古いパスのまま行を失い、今の本か先頭の本へ飛んだ。「ブックマークをすべて
/// 削除?」を出していれば「削除」で何も消さずに閉じた。一括リネームのシートは自分で付いていく(BulkRenameBookmarksSheet ―― ここで書き換えると
/// `.sheet(item:)` が出し直しになる)。
@MainActor
final class BookmarkEditorTargets: ObservableObject {
    /// 左ペインで選んだ本(未選択・一覧に無いときの扱いは画面の `effectiveSelectedBookID`)。
    @Published var selectedBookID: String?
    /// 4.4節「ブックマークを全削除」の確認ダイアログの対象bookID。
    @Published var pendingDeleteBookmarksBookID: String?
    /// 4.4節「レイアウトを全削除」の確認ダイアログの対象bookID。
    @Published var pendingDeleteLayoutBookID: String?
    /// ユーザー要望: 左ペインの右クリックメニューにあった「ブックマークを全削除」
    /// 「レイアウトを全削除」は別々の2項目に見えて分かりづらい・押し間違えやすいとのことで、
    /// 「ブックマークおよびレイアウトを全削除」の1項目に統合した(右ペインの「一括操作…」
    /// メニューには、既存の個別2項目に加えてこの統合版も追加した)。この確認ダイアログの対象bookID。
    @Published var pendingDeleteBookmarksAndLayoutBookID: String?

    private var relocationSubscription: AnyCancellable?

    init() {
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let notice = BookRelocationNotice(notification) else { return }
                    self.followRelocation(notice)
                }
            }
    }

    /// 握っている ID を、付け替えの後の bookID へ移す。
    func followRelocation(_ notice: BookRelocationNotice) {
        if let id = selectedBookID { selectedBookID = notice.current(id) }
        if let id = pendingDeleteBookmarksBookID { pendingDeleteBookmarksBookID = notice.current(id) }
        if let id = pendingDeleteLayoutBookID { pendingDeleteLayoutBookID = notice.current(id) }
        if let id = pendingDeleteBookmarksAndLayoutBookID { pendingDeleteBookmarksAndLayoutBookID = notice.current(id) }
    }

    // MARK: - 削除の確認の「削除」

    // 一覧にまだあるかは画面が答える(`isListed` ―― 一覧に無ければ画面が鳴らして false を返す。何も消さない)。どれも確認の相手を外す。

    /// 「ブックマークを全削除」。取り消しの積み場所に積む(取り消せる ―― 2026-09-27、監査 34)。
    func confirmDeleteBookmarks(isListed: (String) -> Bool, bookmarkStore: BookmarkStore, recordingOn dataUndo: DataUndoStack?) {
        if let bookID = pendingDeleteBookmarksBookID, isListed(bookID) {
            DataUndoStack.deleteAllBookmarks(forBookID: bookID, in: bookmarkStore, recordingOn: dataUndo)
        }
        pendingDeleteBookmarksBookID = nil
    }

    /// 「レイアウトを全削除」。確認文が言うとおり狭義のレイアウトだけ(コレクション表紙・切り出し位置・書き出し用のカバーは残す。
    /// 2026-10-04 の監査 BE-2 まで行ごと消していた。名前の付いた消し方は本ごとの保存データの窓口 ―― BookSavedData、段 4)。
    /// 取り消しの積み場所には積まない(取り消せない ―― 確認の文がそう言う)。
    func confirmDeleteLayout(isListed: (String) -> Bool, savedData: BookSavedData) {
        if let bookID = pendingDeleteLayoutBookID, isListed(bookID) {
            savedData.deleteLayout(forBookID: bookID)
        }
        pendingDeleteLayoutBookID = nil
    }

    /// 「ブックマークおよびレイアウトを全削除」。レイアウトは上の「レイアウトをすべて削除」と同じ範囲(監査 BE-2。BookSavedData)。
    /// レイアウトを戻せないので、取り消しの積み場所には積まない(取り消せない ―― 確認の文がそう言う)。
    func confirmDeleteBookmarksAndLayout(isListed: (String) -> Bool, savedData: BookSavedData) {
        if let bookID = pendingDeleteBookmarksAndLayoutBookID, isListed(bookID) {
            savedData.deleteBookmarksAndLayout(forBookID: bookID)
        }
        pendingDeleteBookmarksAndLayoutBookID = nil
    }

    // MARK: - 確認の文

    /// 「ブックマークを全削除」の説明。取り消せるようになった(2026-09-27、監査 34)。
    static func deleteBookmarksMessage(locale: Locale) -> String {
        String(localized: "This deletes every bookmark in this book. You can undo this with Edit ▸ Undo.", language: locale)
    }

    /// 「レイアウトを全削除」の説明(取り消せない)。
    static func deleteLayoutMessage(locale: Locale) -> String {
        String(localized: "This permanently deletes every layout setting (reading direction, page order, single/spread page settings, image rotation) in this book. This cannot be undone.", language: locale)
    }

    /// 「ブックマークおよびレイアウトを全削除」の説明(取り消せない)。
    static func deleteBookmarksAndLayoutMessage(locale: Locale) -> String {
        String(localized: "This permanently deletes every bookmark and every layout setting (reading direction, page order, single/spread page settings, image rotation) in this book. This cannot be undone.", language: locale)
    }
}
