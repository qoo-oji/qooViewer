import Foundation

/// 本ごとの読書状態(BookReadingState。最後に読んだページ・表示モード・読み方向など)が、
/// 時間の経過とともに際限なく増え続けないようにする。
///
/// qooViewerは開いたことのある本ごとに1件のBookReadingStateをSwiftDataに保存し続けるため、
/// 長期間使い続けて多数の異なる本(フォルダ/アーカイブファイル)を開くと、二度と開かれない
/// 古い本のデータがデータベースに残り続けてしまう。これを避けるため、BookReadingStateの
/// 総数が環境設定の上限を超えたら、最後に読んだ時刻(updatedAt)が最も古いものから順に削除する。
///
/// 以前はここでBookReadingStateに紐づくBookmarkもあわせて削除していたが、「手間をかけて
/// 作ったブックマーク・レイアウト設定が、単に読書履歴が古くなったというだけでアプリの都合により
/// 勝手に消えることを避けたい」という方針(設計コンセプト10.3節)により、この連動削除は廃止した。
/// Bookmark/BookLayoutSettings/PageLayoutOverrideはこのプルーナーの対象外とし、無制限に保持する。
/// 不要になったブックマーク・レイアウト設定は、「ブックマーク・レイアウトの編集」ウインドウから
/// 手動で削除する(一括削除ボタンも含む)。
enum LibraryDataPruner {
    /// 新しい本を開いた(BookReadingStateを新規作成した)直後に呼ぶ。
    /// maxTrackedBooks以下のときは何もしない。
    ///
    /// - Parameter excludedBookIDs: 削除の対象から外す本(今どこかのウインドウ/タブで開いて
    ///   いる本。ViewerViewModel.openBookIDs参照)。開いている本の読書位置を消すと、そのウインドウはもう書けない
    ///   (窓口は消えた行への書き込みを何もしない。以前は削除済みのオブジェクトへの書き込みになるので除いていた ―― 監査で指摘)。
    ///   長時間放置しているウインドウの本は`updatedAt`が古く、別のウインドウで次々に
    ///   本を開くと削除の候補に上がりうるので、件数ではなく本で除外する。除外したぶんは
    ///   その次に古い本を削るので、総数の上限は変わらず守られる。
    static func pruneIfNeeded(records: Records, maxTrackedBooks: Int, excludedBookIDs: Set<String>) {
        guard maxTrackedBooks > 0 else { return }
        // 行は窓口(Records)の写しから(2026-12-14 の段 1。以前は件数を数えてから古い順のフェッチ)。数は環境設定の上限
        // (最大 2,000)の前後なので、並べ替えはメインで済む。
        let all = records.all(ReadingStateRow.self)
        guard all.count > maxTrackedBooks else { return }
        let excessCount = all.count - maxTrackedBooks

        // 最後に読んだ時刻(updatedAt)が古い順に、開いている本を飛ばしながら超過した件数分だけ削除する。
        var doomed: [RecordID] = []
        for (id, row) in all.sorted(by: { $0.row.updatedAt < $1.row.updatedAt }) where doomed.count < excessCount {
            guard !excludedBookIDs.contains(row.bookID) else { continue }
            doomed.append(id)
        }
        records.delete(doomed)
    }
}
