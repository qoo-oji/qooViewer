import Foundation
import Testing

@testable import qooViewer

/// 保存データの読み込みで、パスだけのフォルダの設定を入れてよいか(`BackupFolderPaths`)。有無の確かめはメインの外で
/// (計画 fs-commonization の表 2 の 5)、落とす決まりは以前と同じ。
struct BackupFolderPathsTests {
    @Test("フォルダの有無はメインの外でまとめて確かめ、落とす決まりは今と同じ(繋がっていないボリュームは入れ、ローカルで無いものだけ落とす)")
    func backupFolderPathsCheckedOffMain() async throws {
        let temporary = try TemporaryDirectory("backup-folder-paths")
        let present = try temporary.directory("present")
        let file = temporary.file("plain.txt")
        try Data("a".utf8).write(to: file)
        let missing = temporary.file("missing")
        // 繋がっていないボリュームの上(合成の名前。マウントの一覧だけで分かり、パスには触らない)。
        let unmounted = "/Volumes/qooViewer-test-unmounted-\(UUID().uuidString)/folder"
        #expect(FileSystem.volumes().isOnDisconnectedVolume(URL(filePath: unmounted)), "前提: 繋がっていないボリューム")

        let importable = await BackupFolderPaths.importable([present.path, file.path, missing.path, unmounted])
        #expect(importable == [present.path, unmounted])
        #expect(await BackupFolderPaths.importable([]).isEmpty)
    }
}
