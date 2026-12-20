import Foundation
import SwiftData

/// 保存データのブックマーク(書き出しと読み込み)。
extension LibraryImportExportService {
    static func exportBookmarks(
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        cachesPageList: Bool
    ) async -> ([ExportedBookmarkEntry], [String]) {
        var result: [ExportedBookmarkEntry] = []
        var skipped: [String] = []

        for group in bookmarkStore.groups {
            // 行(SwiftData のモデル)は**待つ前に値へ写す**(2026-10-25 のハング・クラッシュの監査 A6-4)。下の loadBook は本を
            // 読み込むので数秒待ちうる。その間にこの本のブックマークが消される(ビューアのトグル・編集ウインドウ・「差し替わった本」の
            // 片付け)と、待った後に消えた行を読んで落ちうる。ほかの書き出し(読書位置・レイアウト・コレクション)は先に写していた。
            let bookmarks = bookmarkStore.bookmarks(forBookID: group.bookID)
                .sorted { $0.pageIndex < $1.pageIndex }
                .map { (pageKey: $0.pageKey, pageIndex: $0.pageIndex, name: $0.name) }
            guard !bookmarks.isEmpty else { continue }
            // この本の識別子は項目ごとの記録(窓口 C)から(記録が無い・識別子を持たない場合はnilのまま)。
            var fileNodeIdentifier = bookmarkStore.itemRecords.anchorsNow(for: [group.bookID])[group.bookID]?.fileNodeIdentifier
            guard let book = await loadBook(
                bookID: group.bookID, fileNodeIdentifier: fileNodeIdentifier,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                cachesPageList: cachesPageList, makesBookmark: false
            ) else {
                skipped.append(group.bookID)
                continue
            }
            // ユーザー要望(後方互換性): この本のブックマークに1件も識別子が無かった場合でも、
            // 本自体は(パスなどを手がかりに)実際に読み込めている=実在が確認できているため、
            // 今読み込めたbook.sourceURLから識別子を取得し直し、書き出すJSONに含める。
            // ついでにDB側の該当行にも補完しておく(ItemRecords.backfill 参照。
            // 次回以降のエクスポートで再び同じ手間をかけずに済む)。
            // 識別子は読み込みと一緒に FileSystem の上で求めてある(`loadBook` の `sourceFacts`)。
            if fileNodeIdentifier == nil {
                fileNodeIdentifier = book.sourceFacts?.fileNodeIdentifier
                if let fileNodeIdentifier {
                    bookmarkStore.itemRecords.backfill(group.bookID, identifier: fileNodeIdentifier, recording: .kept)  // 行のある本の記録を補うだけ
                }
            }
            let settings = layoutStore.bookLayoutSettings(forBookID: group.bookID)
            let excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: group.bookID)
                    .filter { $0.state == .excluded }
                    .map(\.pageKey)
            )
            // 鍵を持っていればそれが権威(Bookmark.pageKey参照)。持っていない古い行だけ、
            // 番号から引く ―― ただしその番号は**従来順**で記録されているため、今の実効順で
            // 引くと別のページの鍵を書き出してしまう(BookExportViewModel.exportOneの
            // 同種の変換と同じ規則。あちらに施した修正がここだけ漏れていた)。
            let legacyOrderedKeys = EffectivePageOrder.legacyOrderedPageKeys(
                for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
            )
            var entries: [ExportedBookmark] = []
            for bookmark in bookmarks {
                if let key = bookmark.pageKey {
                    entries.append(ExportedBookmark(page: key, name: bookmark.name))
                    continue
                }
                guard legacyOrderedKeys.indices.contains(bookmark.pageIndex) else { continue }
                entries.append(ExportedBookmark(page: legacyOrderedKeys[bookmark.pageIndex], name: bookmark.name))
            }
            guard !entries.isEmpty else { continue }
            result.append(
                ExportedBookmarkEntry(
                    bookID: group.bookID,
                    inodeNumber: fileNodeIdentifier?.inodeNumber,
                    volumeDeviceNumber: fileNodeIdentifier?.volumeDeviceNumber,
                    volumeUUID: fileNodeIdentifier?.volumeUUID,
                    bookmarks: entries
                )
            )
        }
        return (result, skipped)
    }

    static func applyBookmarks(
        _ bookmarks: [ExportedBookmarkEntry], policy: ImportPolicy,
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore,
        cachesPageList: Bool, summary: inout ImportSummary
    ) async {
        for entry in bookmarks {
            guard !entry.bookmarks.isEmpty else { continue }
            guard let book = await loadBook(
                bookID: entry.bookID, fileNodeIdentifier: entry.fileNodeIdentifier,
                bookmarkStore: bookmarkStore, layoutStore: layoutStore,
                cachesPageList: cachesPageList, makesBookmark: false
            ) else {
                summary.bookmarksSkippedBookIDs.append(entry.bookID)
                continue
            }
            // ファイルノード識別子による解決の結果、実際のbookID(book.id)がJSON上のbookIDと
            // 異なることがある(リネーム・移動後)。以降はすべてbook.id(実際の現在のパス)を
            // 使う(JSONのbookIDはここまでの解決処理でのみ参考情報として使う)。
            let bookID = book.id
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
            let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
            let excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
            )
            let orderedKeys = EffectivePageOrder.pageKeys(
                for: book, pageOrderOverride: settings?.pageOrderOverride, excludedKeys: excludedKeys
            )
            var keyToIndex: [String: Int] = [:]
            for (index, key) in orderedKeys.enumerated() { keyToIndex[key] = index }

            if policy == .overwrite {
                bookmarkStore.deleteAllBookmarks(forBookID: bookID)
            } else if let resolvedFileNodeIdentifier {
                // merge時、この本の記録が識別子を持たなければ、ついでに補完しておく(exportBookmarksの同種の処理と同じ理由)。
                bookmarkStore.itemRecords.backfill(bookID, identifier: resolvedFileNodeIdentifier, recording: recording)
            }
            // この本の分をまとめて 1 回で足す(`BookmarkStore.addBookmarks`)。
            var pendingRows: [BookmarkRow] = []
            for bookmarkEntry in entry.bookmarks {
                // フォルダの本の鍵は絶対パスなので、書き出した後に本が動いていれば鍵の頭も付け替える(2026-09-22 の監査。
                // 以前はそのまま引いて見つからず、ブックマークが数えられもせずに黙って落ちた。PageKeyRelocation)。
                let pageKey = PageKeyRelocation.relocated(bookmarkEntry.page, fromBookID: entry.bookID, toBookID: bookID)
                    ?? bookmarkEntry.page
                guard let pageIndex = keyToIndex[pageKey] else { continue }
                // JSONは元から鍵で持っているので、そのまま鍵として保存する
                // (番号だけの行にしない。Bookmark.pageKeyのコメント参照)。
                pendingRows.append(BookmarkRow(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: bookmarkEntry.name))
            }
            let addedCount = bookmarkStore.addBookmarks(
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
