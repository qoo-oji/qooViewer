import Foundation

/// 保存データの変更の知らせ(`.bookmarksDidChange` / `.layoutDataDidChange` / `.bookMetadataDidChange` / `.collectionsDidChange` /
/// `.lastShownDisplaySettingsDidChange`)の中身。出すのは、その行を書いたストアだけ(docs/03「通知」)。
///
/// 以前は userInfo の文字列の鍵(`"bookID"` など 5 つ)を、送る側と受ける側がそれぞれ書いていた(2026-12-20)。形は
/// `BookRelocationNotice` と同じ。あちらは古い → 新しいの対応を運ぶので別の型。
nonisolated struct SavedDataChange: Sendable, Equatable {
    /// 変わった本。nil は本を特定しない知らせ(全件の変更・読み込み)で、受け手は全部を見直す。付け替えなら古い・新しい bookID の両方
    /// (`BookRelocationPlan.relocatedBookIDs`。2026-09-25 の監査 ―― 以前はアプリの中でファイルを 1 つ動かすたびに、開いている全冊の
    /// ビューアがブックマークの取り直しとレイアウトの組み直しをしていた)。
    var bookIDs: Set<String>?
    /// 利用者が直接操作したページ(`LayoutStore.noteEditedPage`)。ビューアは更新後の表示にこのページを含める。
    var focusPageKey: String?
    /// ブックマークの番号を振り直した・鍵を補っただけ(`BookmarkStore.resolveKeys`)。一覧のための知らせで、ビューアは読み飛ばす。
    var renumberedOnly = false
    /// 表紙の抽出の結果(`.ready` / `.failed`)を書いただけ(2026-09-25)。抽出役は待ち行列を組み直さない ―― 結果が新しい「抽出待ち」を
    /// 生むことは無いのに、以前は 1 冊終わるたびに全登録の走査をやり直していた(冊数の 2 乗)。
    var isCoverResult = false
}

nonisolated extension SavedDataChange {
    private static let userInfoKey = "change"

    /// 知らせから取り出す。この型の知らせでなければ nil。
    init?(_ notification: Notification) {
        guard let change = notification.userInfo?[Self.userInfoKey] as? SavedDataChange else { return nil }
        self = change
    }

    /// 1 冊だけの変更なら、その本。
    var onlyBookID: String? { bookIDs?.count == 1 ? bookIDs?.first : nil }

    /// `bookID` の本に関わるか。
    func concerns(_ bookID: String) -> Bool { bookIDs?.contains(bookID) ?? true }

    func post(_ name: Notification.Name, from sender: AnyObject?) {
        NotificationCenter.default.post(name: name, object: sender, userInfo: [Self.userInfoKey: self])
    }
}
