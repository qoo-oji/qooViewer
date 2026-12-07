import Foundation

/// シークレットフォルダの設定の「このフォルダ内の保存データを削除」が数える・消すもの(2026-12-08、保存データの読み書きの共通化の段 4 で
/// `SecretFolderSettingsView` の中から取り出した ―― 計画 §9.3「画面の中だけにある処理は、触る段で先に取り出して固めてから変える」。表 C の U11 の
/// 入口のテストのため)。数え直しをまとめる時間(250 ms)と、いつ数え直すか(知らせ・窓の表示)は画面に残す。
@MainActor
enum SecretFolderSavedData {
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
