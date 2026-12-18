import Foundation

/// SwiftData のストアのファイル(本体と -wal/-shm)を直に扱う所(DB 段 10、2026-12-16。以前は QooViewerApp にあった)。
///
/// ストアを開く・閉じるのは SwiftData で、行は行の窓口(`Records`)が読み書きする。ここにあるのは、ストアを開く前・閉じた後に
/// ファイルそのものを消す・確かめる 3 つだけ ―― どれも起動の組み立ての中で、ストアを開く前に順に行う(FileSystem へ移さない例外。
/// 段 10 の計画の表 1 の 4)。
nonisolated enum RecordStoreFiles {
    /// 保存データの置き場所に書けないか(空きが 10MB 未満・フォルダかストアのファイルに書けない)。ストアを開けなかったときに、
    /// 消しても直らない失敗かを見分ける(QooViewerApp.modelContainer)。空きの閾値は、消して作り直す空のストアすら書けない量(大きくすると、
    /// 版が合わないなど空きと関係ない失敗でも、たまたま空きが少ないだけで「削除して続行」を出さなくなる ―― 直しのレビュー)。
    /// 起動の最初の 1 回だけで、置き場所はアプリのコンテナ(ローカル)。
    static func storeFolderCannotBeWritten(storeURL: URL, access: borrowing FileAccess) -> Bool {
        let folder = storeURL.deletingLastPathComponent()
        // 在って書けない(以前の `fileExists` + `isWritableFile` ―― どちらもリンクの先で見る。書けるかは access(W_OK))。
        func cannotWrite(_ url: URL, _ access: borrowing FileAccess) -> Bool {
            (try? access.info(url, followingLinks: true, [.accessibility]).get()).map { $0.isWritable == false } ?? false
        }
        if cannotWrite(folder, access) || cannotWrite(storeURL, access) { return true }
        // 空き容量は窓口の `availableCapacity`(2 つの値の大きい方。2026-12-17 まではここだけ ForImportantUsage ―― 計画の表 2 の 12)。
        let capacity = access.availableCapacity(of: folder)
        if let capacity, capacity < 10 * 1024 * 1024 { return true }
        return false
    }

    /// SwiftDataのストア本体、および付随するWAL/SHMファイル(SQLiteの補助ファイル)を削除する。
    /// これらが残っていると、ストア本体だけ削除してもデータの一部が復元されてしまうことがある。
    ///
    /// 環境設定「リセット」タブ(ResetDataSettingsView)も同じ実装を使う。以前はそちらのリセットボタンはModelContext経由で各モデルの行を個別に
    /// delete()するだけだったが、それだとストア自体のスキーマ・リレーションが壊れている場合
    /// (実際に、Bundle Identifierが同じ古いビルドが同じストアファイルを開いてしまい、
    /// リレーションが壊れたと見られる事例が報告された)、削除操作自体が正しいデータを対象に
    /// できているとは限らない。ここでのファイル自体の削除であれば、ストアの内容がどれだけ
    /// 壊れていても関係なく、次回起動時に完全にまっさらな状態のストアを新規作成させられる。
    static func deleteStoreFiles(at url: URL, using access: borrowing FileAccess) {
        let directory = url.deletingLastPathComponent()
        let baseName = url.lastPathComponent
        for suffix in ["", "-wal", "-shm"] {
            let candidate = directory.appendingPathComponent(baseName + suffix)
            try? access.remove(candidate)  // アプリの置き場の中の保存データのストアのファイルだけを消す(QooViewerApp から移した)
        }
    }

    /// ストア本体が無いのに`-wal`/`-shm`だけが残っていれば消す(QooViewerApp.modelContainerのコメント参照)。
    /// テストは、このアプリのストアには触れない別のURLを渡して確かめる。
    static func removeOrphanedAuxiliaryStoreFiles(at url: URL, using access: borrowing FileAccess) {
        guard !access.exists(url, followingLinks: true) else { return }
        let directory = url.deletingLastPathComponent()
        let baseName = url.lastPathComponent
        for suffix in ["-wal", "-shm"] {
            let candidate = directory.appendingPathComponent(baseName + suffix)
            try? access.remove(candidate)  // アプリの置き場の中の保存データのストアのファイルだけを消す(QooViewerApp から移した)
        }
    }
}
