import Foundation
import Testing

@testable import qooViewer

/// ボリュームのアンマウント(ファイルブラウザのツリーの「アンマウント」。`VolumeUnmounting` → 窓口の `FileSystem.unmount`、段 2)を、
/// アンマウント専用の使い捨てボリューム(`scripts/test/test-volumes.sh` の `qooViewerTest-unmount`、2026-12-18)で確かめる。
/// ほかのテストはこのボリュームを使わない。外れたボリュームは後片付け(detach)がディスクイメージごと外す。
///
/// 外すのは 1 回きりなので、確かめは 1 つのテストに順に並べる(使用中で断られる → 手放すと外れる → 表から消える)。
struct VolumeUnmountTests {
    private static let mountPoint = URL(fileURLWithPath: "/Volumes/qooViewerTest-unmount", isDirectory: true)

    @Test("アンマウント: ボタンを付ける対象に入り、使用中なら理由を返して外さず、手放せば外れてボリュームの表から消える")
    func unmountThroughTheWindow() async throws {
        guard FileSystem.volumes().isMountPoint(Self.mountPoint.path) else {
            Issue.record("テスト用ボリューム \(Self.mountPoint.path) がありません。スキーム qooViewer の Test から走らせてください(scripts/test/test-volumes.sh attach)。")
            return
        }
        let mountPoint = Self.mountPoint
        let unmountable = await FileSystem.run { access in
            VolumeUnmounting.unmountableMountPoints(of: [mountPoint], mountTable: FileSystem.volumes(), access: access)
        }
        #expect(unmountable == [mountPoint.path], "ディスクイメージのボリュームにはアンマウントのボタンが付く")

        // 使用中(このテストが開いたままのファイルがある)なら外さず、理由を返す。
        let file = mountPoint.appendingPathComponent("held-\(UUID().uuidString).txt")
        #expect(FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8)))
        let handle = try FileHandle(forReadingFrom: file)
        let busy = await VolumeUnmounting.unmount(mountPoint)
        #expect(busy != nil, "開いているファイルがあればアンマウントは断られる")
        #expect(FileSystem.volumes().isMountPoint(mountPoint.path))
        try handle.close()
        try FileManager.default.removeItem(at: file)

        // 手放せば外れ、ボリュームの表(マウントの知らせで作り直す)から消える。
        let error = await VolumeUnmounting.unmount(mountPoint)
        #expect(error == nil)
        #expect(await eventually { !FileSystem.volumes().isMountPoint(mountPoint.path) })
    }
}
