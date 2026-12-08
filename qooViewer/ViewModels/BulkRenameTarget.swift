import Combine
import Foundation

/// 一括の名前の変更のシート(`BulkRenameBookmarksSheet`)の相手の本と、表紙のページの鍵、書く処理(2026-12-08、保存データの読み書きの共通化の
/// 段 5g でシートの @State と private の関数から移した ―― 表 E の「移動に付いていく画面」の一括の名前の変更と、台帳 C:U4:E2 の一括の名前の変更を、
/// テストから届くようにするため。作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g3)。
@MainActor
final class BulkRenameTarget: ObservableObject {
    /// 「表紙」ブックマークを自動追加するときに使う、実質的な先頭ページの鍵(PageRef.sortKey)。
    ///
    /// applyRenamingは同期処理のためその場でページ一覧を読めない。シートが現れた時点で
    /// ディスクキャッシュ(BookPageListCache)から非同期に解決しておく(BookExportViewModel.
    /// resolveDefaultCoverNameと同じ判定)。キャッシュが無い本ではnilのままで、その場合は
    /// 従来どおり鍵なしで追加される(次に本を開いた時点でresolveKeysが埋めるが、その解釈は
    /// 従来順になる。Bookmark.pageKeyのコメント参照 ―― 並びが入れ替わる命名の本で、かつ
    /// キャッシュも無い、という組み合わせでのみ従来の不正確さが残る)。
    @Published var coverPageKey: String?
    /// いまの相手の bookID。シートを出している間に本が付け替えられたら、移った先へ移す(2026-10-04 の監査 BE-7)。以前は出した時点の
    /// bookID のまま適用し、改名・移動された本では、古いパスに「表紙」のブックマークを作った(左ペインに古い名前の行が現れ、
    /// `bookmarkData` を持たないので外の移動の追従も拾わない)。シートは出したまま(親の `pendingBulkRenameBookID` を書き換えると
    /// `.sheet(item:)` が出し直しになる)、相手だけをここで移す。
    @Published private(set) var bookID: String


    private var relocationSubscription: AnyCancellable?

    init(bookID: String) {
        self.bookID = bookID
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let notice = BookRelocationNotice(notification) else { return }
                    self.followRelocation(notice)
                }
            }
    }

    /// 相手が付け替えられたら、移った先へ移す。フォルダの本は表紙のページの鍵も絶対パス(PageKeyRelocation)。
    func followRelocation(_ notice: BookRelocationNotice) {
        guard let new = notice.newBookID(for: bookID) else { return }
        if let key = coverPageKey {
            coverPageKey = PageKeyRelocation.relocated(key, fromBookID: bookID, toBookID: new) ?? key
        }
        bookID = new
    }

    /// 実質的な先頭ページ(表紙)のブックマークか。**鍵で**見る(鍵が分からないときと、鍵の無い古い行だけ番号 0 で)。
    /// 除外したページのブックマークは番号を据え置くので、番号 0 だけで見ると、除外した元の先頭ページのブックマークを
    /// 表紙と取り違えた(2026-10-04、監査 BE-1)。
    static func isOnCoverPage(_ bookmark: BookmarkValue, coverPageKey: String?) -> Bool {
        if let coverPageKey, let key = bookmark.pageKey { return key == coverPageKey }
        return bookmark.pageIndex == 0
    }

    /// 実際にリネームを適用する(設計コンセプト5節)。
    ///
    /// 経緯(ユーザー報告): 他にも「一括で処理できるはずのSQLite書き込みを個別に行っている
    /// 箇所」がないか確認してほしい、との依頼を受けて見つかった箇所。以前はここで
    /// bookmarkStore.rename(_:to:)を対象ブックマーク数ぶんループで個別に呼んでおり、
    /// そのたびに同期save()+reload()+通知が走っていた(本によっては数百件になることも
    /// 珍しくない)。実際のリネームはpendingRenamesへ集計するだけにとどめ、最後に
    /// bookmarkStore.renameBookmarks(bookID:renames:)へまとめて渡すことで、この「一括
    /// リネーム」の実行1回につき保存・再フェッチ・通知を1回にまとめる。
    ///
    /// 2026-12-08、段 5g でシート(`BulkRenameBookmarksSheet.applyRenaming`)から移した(書く処理をテストから通すため)。相手は今の `bookID`
    /// (付け替えに付いていく)。表紙のブックマークを足す枝は識別子を FileIO の上で求めてから書くので、その仕事を返す(テストが待つ。
    /// 画面は待たない ―― シートを閉じた後に走る)。足さない枝はその場で書き、nil を返す。
    /// - Parameter assignFixedCover: 画面の「表紙を割り当てる」(`options.assignsFixedCover` と同じ値)。
    @discardableResult
    func apply(
        bookmarks: [BookmarkValue], assignFixedCover: Bool, options: BulkBookmarkRenaming.Options,
        store: BookmarkStore, savedData: BookSavedData
    ) -> Task<Void, Never>? {
        let bookID = bookID
        let coverPageKey = coverPageKey

        // 先頭ページにブックマークが無い場合は自動で追加する(5節)。本を今開いているかどうかに
        // 関わらず動作させる必要があるため、BookmarkStore.addBookmark(bookID:pageIndex:name:)を
        // 直接呼ぶ(ViewerViewModel.addBookmarkは今開いている本にしか使えないため)。
        // 名前の決定そのものは、この後の共通の規則(BulkBookmarkRenaming)に任せる。
        guard assignFixedCover, !bookmarks.contains(where: { Self.isOnCoverPage($0, coverPageKey: coverPageKey) }) else {
            Self.rename(bookmarks, bookID: bookID, coverPageKey: coverPageKey, options: options, store: store)
            return nil
        }
        // ユーザー要望: ここで作成するブックマークにもファイルノード識別子を記録したい
        // (BookmarkDetailPane.addBookmark(atPageIndex:)と同じ理由・同じ解決手段)。解決はメインの外で
        // (FileIO。2026-10-11 の規約監査 ―― 以前はここだけメインで同期に解いていた。BookmarkDetailPane の側は
        // 2026-10-06 に移してあった)。DB を読む部分だけをここで済ませ、Sendable な値だけを渡す。
        //
        // 解決には期限を付け、過ぎたら識別子なしで作る(以前もそうだったように、識別子は無くてよい)。待っている間に本が移ったら、
        // 移った先の bookID へ書く(`BookIDFollower`。2026-10-11 のレビュー)。
        // 場所は保存データから本の場所を割り出す 1 つの口で(StoredBookLocator。2026-12-06、同定の共通化の段 3e。以前はレイアウトの行の
        // ブックマークだけを LayoutStore.resolvedURL で解いていた)。
        let material = StoredBookLocator.material(forBookID: bookID, savedData: savedData)
        let follower = BookIDFollower(bookID)
        return Task {
            let lookup = try? await FileIO.withDeadline(StoredBookLocator.limit) {
                await FileIO.perform { () -> FileNodeIdentifier? in
                    guard let url = StoredBookLocator.resolveNow(material, purpose: .background) else { return nil }
                    let didAccess = url.startAccessingSecurityScopedResource()
                    defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                    return FileNodeIdentifier.current(for: url)
                }
            }
            let target = follower.current
            // 移っていたら、古い場所で求めた識別子は使わない(別のボリュームへ写して消した本では消えたファイルのもの)。
            let fileNodeIdentifier = target == bookID ? lookup.flatMap { $0 } : nil
            // pageKey: 鍵なしで作ると「1.36以前の番号だけの行」と区別が付かず、次に本を
            // 開いたときに番号0が従来順として解釈される(並びが入れ替わる命名の本では、
            // 実効順の1ページ目=表紙とは別のページに化ける。coverPageKeyのコメント参照)。
            // フォルダの本は表紙のページの鍵も絶対パス(PageKeyRelocation)。
            let targetCoverKey = coverPageKey.map { PageKeyRelocation.relocated($0, fromBookID: bookID, toBookID: target) ?? $0 }
            store.addBookmark(
                bookID: target, pageIndex: 0, pageKey: targetCoverKey,
                name: options.coverName,
                fileNodeIdentifier: fileNodeIdentifier
            )
            let sorted = store.bookmarks(forBookID: target).sorted { $0.pageIndex < $1.pageIndex }
            Self.rename(sorted, bookID: target, coverPageKey: targetCoverKey, options: options, store: store)
        }
    }

    /// 名前を決めて書く(`applyRenaming`)。ページ順のブックマークを渡す。
    private static func rename(
        _ sorted: [BookmarkValue], bookID: String, coverPageKey: String?,
        options: BulkBookmarkRenaming.Options, store: BookmarkStore
    ) {
        // 経緯(ユーザー報告): 他にも「一括で処理できるはずのSQLite書き込みを個別に行っている
        // 箇所」がないか確認してほしい、との依頼を受けて見つかった箇所。以前はここで
        // bookmarkStore.rename(_:to:)を対象ブックマーク数ぶんループで個別に呼んでおり、
        // そのたびに同期save()+reload()+通知が走っていた(本によっては数百件になることも
        // 珍しくない)。まとめて1回で渡すことで、この「一括リネーム」の実行1回につき
        // 保存・再フェッチ・通知を1回にまとめる。
        let targets = sorted.map {
            BulkBookmarkRenaming.Target(
                id: $0.id, pageIndex: $0.pageIndex, currentName: $0.name,
                isOnFirstPage: isOnCoverPage($0, coverPageKey: coverPageKey)
            )
        }
        let pendingRenames = BulkBookmarkRenaming
            .renames(for: targets, options: options)
            // 窓口は id で引き直す(段 5b ―― 以前は行そのものを渡していた)。
            .map { (bookmarkID: $0.id, newName: $0.newName) }
        store.renameBookmarks(bookID: bookID, renames: pendingRenames)
    }
}
