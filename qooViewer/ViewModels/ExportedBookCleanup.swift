import Foundation

/// 書き出した本についてアプリが保存しているものを、設定に従って片付ける(環境設定「レイアウト」の「保存データ」「履歴」が「削除」のとき)。
///
/// 2026-12-08(保存データの読み書きの共通化の段 4)に `ViewerView.cleanUpExportedBook` の中から取り出した ―― 計画 §9.3「画面の中だけにある
/// 処理は、触る段で先に取り出して固めてから変える」。表 D の D-22(書き出し後の片付けは読書位置まで本ごとの保存データの窓口の中で)を入口から
/// 確かめるため。中身は以前の画面の処理のまま。
@MainActor
enum ExportedBookCleanup {
    /// DBへ書かない本(シークレットウインドウ・その場限りの本 ―― `skipsPersistence`)では、そもそも消すものが無いので何もしない。
    static func perform(
        book: MangaBook, skipsPersistence: Bool, format: BookExportFormat,
        preferences: AppPreferences, savedData: BookSavedData, recentFiles: RecentFilesStore
    ) {
        guard !skipsPersistence else { return }

        if preferences.bookExportDataCleanup(for: format) == .delete {
            // レイアウトは狭義のものだけ。コレクション表紙・切り出し位置は残す(コレクションの所属を残すのと揃える。2026-10-04 の
            // 監査 BE-2 / §3 の決定 7。以前は行ごと消していた)。
            // 読書位置まで本ごとの保存データの窓口が消す(2026-12-08、段 4 ―― 表 D の D-22)。読書位置の窓口が `.bookReadingStatesDidDelete` を
            // 出すので、書き出したビューアも同じ本を開いているほかの窓も以後その行へ書かない(V2。以前は画面が `viewModel.discardReadingState()` を
            // 別に呼んだ)。
            savedData.deleteAfterExport(forBookID: book.id)
        }

        if preferences.bookExportHistoryCleanup(for: format) == .delete {
            // 履歴の項目はブックマークとパスで照合する(RecentFilesStore.remove(_:)参照)。
            // 同じ実体を指す項目が複数入っていることがあるので、一致するものをまとめて渡す。
            let path = book.sourceURL.standardizedFileURL.path
            let matches = recentFiles.entries.filter {
                // パスから作るだけ(`URL(fileURLWithPath:)` は項目ごとに lstat し、応答しない共有の項目で止まった。2026-10-06 の
                // 応答性の点検 R3-8)。
                URL(filePath: $0.path).standardizedFileURL.path == path
            }
            recentFiles.remove(matches)
        }
    }
}
