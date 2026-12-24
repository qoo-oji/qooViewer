import Foundation
import Testing
@testable import qooViewer

/// ファイルシステムの窓口の段 2(ボリューム)の前後の計測(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 1 の 10)。
/// 前の数は段 2 の前のコミットで同じテストを流して取る(下の「前後で違う所」の関数だけが違う)。
/// 結果はテストの添付と標準出力の `S2TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
@MainActor
@Suite(.serialized)
struct VolumeTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S2TIMING " + line).utf8), named: "S2TIMING.txt")
        print("S2TIMING " + line)
    }

    // MARK: - 前後で違う所

    /// マウントの表を 1 回読み、`url` がどのボリュームに載っているかと、止まりうるかを答える。
    nonisolated private static func readTable(_ url: URL) -> Bool {
        FileSystem.volumes().traits(of: url).mayStall
    }

    // MARK: - 計測

    /// パスバーの成分(表 2 の 4: 根の表示名をメインで問い合わせていた)。1 万回、メインで。
    @Test func pathBarComponentsOnMain() {
        let paths = ["/", "/Users", NSTemporaryDirectory()]
        for path in paths {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let elapsed = ContinuousClock().measure {
                for _ in 0..<10_000 { _ = FileBrowserPathBar.Coordinator.components(of: url) }
            }
            Self.report("path bar components x10000 (\(path == "/" ? "root" : "folder")): main \(elapsed)")
        }
    }

    /// マウントの表の読み出し(1 万回)。表示名を添える分が増えるかを見る。
    @Test func volumeTableReads() async {
        let url = URL(fileURLWithPath: "/Users", isDirectory: true)
        let elapsed = await FileSystem.run { _ in
            ContinuousClock().measure {
                for _ in 0..<10_000 { _ = Self.readTable(url) }
            }
        }
        Self.report("volume table reads x10000: \(elapsed)")
    }
}
