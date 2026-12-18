import Foundation
import Testing

@testable import qooViewer

/// 窓のタイトル(Models/WindowTitle.swift)。起動ディスクの名前は、窓口がメインの外で読んだボリュームの表示名
/// (`FileSystem.volumes()`。ファイルシステムの窓口の段 2)から取る。
struct WindowTitleTests {
    @Test("「/」を見ている窓のタイトルは起動ディスクの表示名(読み終えた後は \"/\" ではない)。ほかのフォルダは名前、場所が無ければコンピュータ")
    func folderNames() async throws {
        let expected = try #require(await FileSystem.run { _ in
            (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        })
        // ボリュームの表示名は起動の時にメインの外で読む。テストホストの起動の後に読み終える。
        #expect(await eventually { WindowTitle.startupVolumeName == expected })
        #expect(WindowTitle.folderName(URL(filePath: "/", directoryHint: .isDirectory), computerTitle: "Computer") == expected)
        #expect(WindowTitle.folderName(URL(filePath: "/somewhere/shelf", directoryHint: .isDirectory), computerTitle: "Computer") == "shelf")
        #expect(WindowTitle.folderName(nil, computerTitle: "Computer") == "Computer")
    }
}
