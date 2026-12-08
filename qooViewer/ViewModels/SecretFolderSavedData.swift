import Foundation

/// シークレットフォルダの設定の「このフォルダ内の保存データを削除」が数える・消すもの(2026-12-08、保存データの読み書きの共通化の段 4 で
/// `SecretFolderSettingsView` の中から取り出した ―― 計画 §9.3「画面の中だけにある処理は、触る段で先に取り出して固めてから変える」。表 C の U11 の
/// 入口のテストのため)。数え直しをまとめる時間(250 ms)と、いつ数え直すか(知らせ・窓の表示)は画面に残す。
@MainActor
enum SecretFolderSavedData {
    /// 「既存の保存データの削除」の確認の文(2026-12-08、保存データの読み書きの共通化の段 5g でシークレットフォルダの設定の画面から移した ――
    /// 確認の文が「取り消せない」と言うことをテストから確かめるため。台帳 B:(E4 の続き))。鍵は画面にあったものと同じ。
    ///
    /// **開いている本は消さない**(deleteData)ので、消す冊数からは外し、外した冊数を添えて「閉じてから」と言う
    /// (2026-10-04 の監査 ST-8。以前は開いている本も数えた冊数を出し、実際にはそれより少なく消して何も言わなかった)。
    /// - Parameters:
    ///   - saved: フォルダの中の、保存データを持つ本の冊数(開いている本も含む)。
    ///   - history: フォルダの中の、履歴の本の冊数。
    ///   - open: そのうちビューアで開いている冊数(消さない)。
    nonisolated static func deletionMessage(saved: Int, history: Int, open: Int, locale: Locale) -> String {
        let bundle = locale.displayLanguageBundle
        func localized(_ key: String, _ arguments: any CVarArg...) -> String {
            String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: locale, arguments: arguments)
        }
        let message = localized(
            "The saved data of %1$lld books and %2$lld books in the history are deleted. The books themselves are not deleted. This can't be undone.",
            saved - open, history)
        guard open > 0 else { return message }
        return message + "\n\n" + (open == 1
            ? localized("1 book is open in a viewer, so its saved data is kept. Close it first to delete it.")
            : localized("%lld books are open in a viewer, so their saved data is kept. Close them first to delete it.", open))
    }

    /// フォルダごとの、保存データを持つ本(行のある本すべて ―― 読みだけのメタデータの行の本も、補正などだけの本も。仕様 §10 の Q1・Q3)。
    static func savedBookIDsByFolder(_ folders: [String], savedData: BookSavedData) -> [String: [String]] {
        guard !folders.isEmpty else { return [:] }
        let known = savedData.bookIDsWithRows
        var result: [String: [String]] = [:]
        for folder in folders {
            let secret = SecretFolderStore.Matcher([folder])
            result[folder] = known.filter { secret.contains(path: $0) }.sorted()
        }
        return result
    }

    /// フォルダの中の履歴の項目。
    static func historyEntries(in folder: String, recentFiles: RecentFilesStore) -> [RecentFilesStore.Entry] {
        let secret = SecretFolderStore.Matcher([folder])
        return recentFiles.entries.filter { secret.contains(path: $0.path) }
    }

    /// フォルダの中の本の保存データ(「保存データの削除」ウインドウと同じ一式 ―― BookSavedData.deleteAllData)と履歴を消す。
    /// 消す本は**削除を押した時点の数え**(`savedBookIDs` ―― 画面が最後に数えた一覧)。開いている本は見送る(ビューアが行を握っている。
    /// BookRecordRelocator.excludingOpenBooks と同じ考え方)。
    static func deleteData(
        in folder: String, savedBookIDs: [String], openBookIDs: Set<String>,
        savedData: BookSavedData, recentFiles: RecentFilesStore
    ) {
        let bookIDs = savedBookIDs.filter { !openBookIDs.contains($0) }
        savedData.deleteAllData(forBookIDs: bookIDs)
        recentFiles.remove(historyEntries(in: folder, recentFiles: recentFiles))
    }
}
