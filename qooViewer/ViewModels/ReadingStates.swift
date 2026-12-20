import Foundation

/// 読書位置の行(`ReadingStateRow`。本ごとに 1 行 ―― 最後に読んだページ・読み方向・見開き/単ページなど)を書く、ただ 1 つの所
/// (2026-12-20。以前はビューア・保存データの読み込み・古い本の整理がそれぞれ書いていた)。
///
/// `ItemRecords` と同じく行の窓口の上の薄い値で、どこでも作れる。読むだけの所は窓口から直接読んでよい。本の付け替え・保存データの
/// まとめての削除は、複数の表へ同じ決まりを当てる窓口の口(`Records.rekeyBooks`・`eraseBooks`)が行う。
struct ReadingStates {
    let records: Records

    /// その本の行。
    func entry(forBookID bookID: String) -> (id: RecordID, row: ReadingStateRow)? {
        records.rows(ReadingStateRow.self, bookID: bookID).first
    }

    /// 本を最後にビューアでどう表示していたか(読み方向・見開き/単ページ)。行が無ければ nil。
    ///
    /// ビューアの読み方向・見開きの切り替えは、本ごとの上書き(`BookLayoutSettings`)が**既にある本にしか**書き戻さず、
    /// 無い本では `BookReadingState` にだけ保存する(`ViewerViewModel.toggleReadingDirection()`)。本を開いていない場所
    /// ―― 書き出しウインドウ・ブックマークとレイアウトの編集ウインドウ ―― が「上書きが無ければ環境設定の既定」で済ませると、
    /// r キーで左開きに直して読んでいた本が既定の右開きとして扱われる(2026-09-26 の点検で見つけた)。その間に挟むための値。
    func lastShownDisplaySettings(forBookID bookID: String)
        -> (readingDirection: ReadingDirection, displayMode: DisplayMode)?
    {
        entry(forBookID: bookID).map { ($0.row.readingDirection, $0.row.displayMode) }
    }

    /// 本を開いた。前からの行(`id`)なら今回の指紋だけを書き、無ければ `row` を足す。
    /// - Returns: 以後の書き込みに使う行の id。記録しない本は nil(読書位置の書き込みが引く行が無い)。
    func open(_ row: ReadingStateRow, id: RecordID?, recording: Recording) -> RecordID? {
        guard recording == .kept else { return nil }
        guard let id else { return records.insert(row, recording: recording) }
        records.update(ReadingStateRow.self, id: id, recording: recording) {
            $0.recordedPageCount = row.recordedPageCount
            $0.recordedSourceModificationDate = row.recordedSourceModificationDate
            $0.recordedSourceFileSize = row.recordedSourceFileSize
        }
        return id
    }

    /// 読んでいる位置・表示の設定を書く。`displayChanged`(読み方向・見開き/単ページが変わった)のときだけ知らせる ―― ページ送りでは
    /// 出さない。
    func recordPosition(
        id: RecordID, recording: Recording, displayChanged: Bool = false, _ change: (inout ReadingStateRow) -> Void
    ) {
        records.update(ReadingStateRow.self, id: id, recording: recording, change)
        guard displayChanged, let bookID = records.row(ReadingStateRow.self, id: id)?.bookID else { return }
        SavedDataChange(bookIDs: [bookID]).post(.lastShownDisplaySettingsDidChange, from: nil)
    }

    func remove(_ id: RecordID) {
        records.delete([id])
    }

    /// 保存データの読み込みで、控えの値を書き戻す。もう行のある本は `overwrites` のときだけ書き替える。
    /// - Returns: 書いたか。
    func restore(_ row: ReadingStateRow, overwrites: Bool, recording: Recording) -> Bool {
        guard let existing = entry(forBookID: row.bookID) else {
            records.insert(row, recording: recording)
            return true
        }
        guard overwrites else { return false }
        records.update(ReadingStateRow.self, id: existing.id, recording: recording) { $0 = row }
        return true
    }

    /// 新しい本を開いて行が増えた後に呼ぶ。行の数が環境設定の上限を超えていれば、最後に読んだ時刻(updatedAt)の古い順に消す。
    ///
    /// 開いたことのある本ごとに 1 行を保存し続けるので、長く使うと、二度と開かれない古い本の行が残り続ける。これを避けるため。
    ///
    /// 以前はここでBookReadingStateに紐づくBookmarkもあわせて削除していたが、「手間をかけて
    /// 作ったブックマーク・レイアウト設定が、単に読書履歴が古くなったというだけでアプリの都合により
    /// 勝手に消えることを避けたい」という方針(設計コンセプト10.3節)により、この連動削除は廃止した。
    /// Bookmark/BookLayoutSettings/PageLayoutOverrideは対象外とし、無制限に保持する。
    /// 不要になったブックマーク・レイアウト設定は、「ブックマーク・レイアウトの編集」ウインドウから
    /// 手動で削除する(一括削除ボタンも含む)。
    ///
    /// - Parameter excludedBookIDs: 削除の対象から外す本(今どこかのウインドウ/タブで開いて
    ///   いる本。ViewerViewModel.openBookIDs参照)。開いている本の読書位置を消すと、そのウインドウはもう書けない
    ///   (窓口は消えた行への書き込みを何もしない。以前は削除済みのオブジェクトへの書き込みになるので除いていた ―― 監査で指摘)。
    ///   長時間放置しているウインドウの本は`updatedAt`が古く、別のウインドウで次々に
    ///   本を開くと削除の候補に上がりうるので、件数ではなく本で除外する。除外したぶんは
    ///   その次に古い本を削るので、総数の上限は変わらず守られる。
    func prune(keeping maxBooks: Int, excluding excludedBookIDs: Set<String>) {
        guard maxBooks > 0 else { return }
        // 行は窓口の写しから。数は環境設定の上限(最大 2,000)の前後なので、並べ替えはメインで済む。
        let all = records.all(ReadingStateRow.self)
        guard all.count > maxBooks else { return }
        let doomed = all.sorted { $0.row.updatedAt < $1.row.updatedAt }
            .filter { !excludedBookIDs.contains($0.row.bookID) }
            .prefix(all.count - maxBooks)
        records.delete(doomed.map(\.id))
    }
}

extension Notification.Name {
    /// `ReadingStates.lastShownDisplaySettings` の値が変わった、という知らせ。受けるのは本を開いていない画面(ブックマークと
    /// レイアウトの編集ウインドウの右ペイン)。2026-10-04 の監査 BE-5: `BookReadingState` には変更の知らせが無く、上書きの無い本を
    /// r キーで左開きに直しても、開いていた右ペインは「右開き」のまま、見開き右/左を右開きとして計算して書いた。
    /// `.layoutDataDidChange` は使わない ―― あちらを受けるもの(開いている全冊のビューア・書き出しウインドウの読み直し・カバー名の
    /// 控え)は、この値に関わらない。
    static let lastShownDisplaySettingsDidChange = Notification.Name("qooViewer.lastShownDisplaySettingsDidChange")
}
