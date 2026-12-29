import Foundation
import SwiftData

/// 保存データのブックマーク(書き出しと読み込み)。
extension LibraryImportExportService {
    static func applyBookmarks(
        _ bookmarks: [ExportedBookmarkEntry], policy: ImportPolicy,
        stores: Stores,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        let follower = BookIDFollower()  // ほかの本を読み込んでいる間に移った本は、移った先へ
        for entry in bookmarks {
            guard !entry.bookmarks.isEmpty else { continue }
            let (bookID, loaded) = await loadBook(
                bookID: follower.current(of: entry.bookID), fileNodeIdentifier: entry.fileNodeIdentifier,
                stores: stores,
                cachesPageList: cachesPageList, makesBookmark: false
            )
            // フォルダの本の鍵は絶対パスなので、書き出した後に本が動いていれば鍵の頭も付け替える(2026-09-22 の監査。
            // 以前はそのまま引いて見つからず、ブックマークが数えられもせずに黙って落ちた。PageKeyRelocation)。
            let relocatedKey = { (key: String) in
                PageKeyRelocation.relocated(key, fromBookID: entry.bookID, toBookID: bookID) ?? key
            }
            guard let book = loaded else {
                // 本を読み込めないときは、JSON の鍵のまま足す(読書状態と同じ形。2026-12-21 ―― 以前は飛ばしていた)。番号はファイルの中の
                // 並びで、本を開いたときに鍵から振り直される(BookmarkStore.resolveKeys)。名前は鍵がファイルを指さない本だけが持つ。
                let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
                guard recording == .kept else {
                    summary.secretFolderSkippedBookIDs.insert(bookID)
                    continue
                }
                if policy == .overwrite { stores.bookmarks.deleteAllBookmarks(forBookID: bookID) }
                let rows = entry.bookmarks.enumerated().map { index, bookmark in
                    BookmarkRow(bookID: bookID, pageIndex: index,
                                pageKey: relocatedKey(bookmark.page), name: bookmark.name)
                }
                let addedCount = stores.bookmarks.addBookmarks(
                    rows, forBookID: bookID, anchors: BookRowAnchors(name: entry.name), recording: recording)
                if addedCount > 0 {
                    summary.bookmarksImportedBooks += 1
                    summary.bookmarksImportedEntries += addedCount
                }
                continue
            }
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbookID(実際の現在のパス)を
            // 使う(JSONのbookIDはここまでの解決処理でのみ参考情報として使う)。
            // ユーザー要望: JSON側のinodeNumber/volumeDeviceNumberをそのまま信用せず、今実際に
            // 解決できたbook.sourceURLから改めて取得し直した識別子をDBに記録する(誤って削除した
            // ファイルをバックアップからコピーしてきた場合など、実体のinodeがJSONの記録時点と
            // 変わっているケースに対応するため。qooViewer改善要望.md「ファイルパスならば実在する
            // 場合、inodeをDB上のinodeはそのファイルパスから再取得してinodeで設定すること」参照)。
            // 読み込みと一緒に FileSystem の上で(スコープを開いたまま)求めてある(`loadBook` の `sourceFacts`。2026-10-11 の規約監査)。
            let resolvedFileNodeIdentifier = book.sourceFacts?.fileNodeIdentifier
            // シークレットフォルダの本は、上書きで消す前に飛ばす(書く口は捨てるので、消して足せないことになる)。
            let recording = Recording.of(bookID: bookID, leavesNoRecord: false)
            guard recording == .kept else {
                summary.secretFolderSkippedBookIDs.insert(bookID)
                continue
            }
            let settings = stores.layouts.bookLayoutSettings(forBookID: bookID)
            let excludedKeys = stores.layouts.excludedPageKeys(forBookID: bookID)
            let orderedKeys = EffectivePageOrder.pageKeys(
                for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
            )
            var keyToIndex: [String: Int] = [:]
            for (index, key) in orderedKeys.enumerated() { keyToIndex[key] = index }

            if policy == .overwrite {
                stores.bookmarks.deleteAllBookmarks(forBookID: bookID)
            } else if let resolvedFileNodeIdentifier {
                // merge時、この本の記録が識別子を持たなければ、ついでに補完しておく(exportBookmarksの同種の処理と同じ理由)。
                stores.bookmarks.itemRecords.backfill(bookID, identifier: resolvedFileNodeIdentifier, recording: recording)
            }
            // この本の分をまとめて 1 回で足す(`BookmarkStore.addBookmarks`)。
            var pendingRows: [BookmarkRow] = []
            for bookmarkEntry in entry.bookmarks {
                let pageKey = relocatedKey(bookmarkEntry.page)
                guard let pageIndex = keyToIndex[pageKey] else { continue }
                // JSONは元から鍵で持っているので、そのまま鍵として保存する
                // (番号だけの行にしない。Bookmark.pageKeyのコメント参照)。
                pendingRows.append(BookmarkRow(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: bookmarkEntry.name))
            }
            let addedCount = stores.bookmarks.addBookmarks(
                pendingRows, forBookID: bookID, anchors: BookRowAnchors(fileNodeIdentifier: resolvedFileNodeIdentifier),
                recording: recording
            )
            if addedCount > 0 {
                summary.bookmarksImportedBooks += 1
                summary.bookmarksImportedEntries += addedCount
            }
        }
    }
}
