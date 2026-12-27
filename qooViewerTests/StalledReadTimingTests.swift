import Foundation
import Testing

@testable import qooViewer

/// 応答しない場所の読み取り(`FileSystem.each`)の前後の計測。前の形(1 回の `FileSystem.run` で順に全部)と交互に繰り返し、中央値を
/// 添付と標準出力の `STALLTIMING` の行に書く。時間は合否にしない。
@Suite(.serialized)
nonisolated struct StalledReadTimingTests {
    private static func median(_ rounds: Int = 9, _ body: () async -> Void) async -> Duration {
        var times: [Duration] = []
        for _ in 0..<rounds { times.append(await ContinuousClock().measure(body)) }
        return times.sorted()[rounds / 2]
    }

    private static func report(_ line: String) {
        Attachment.record(Data(("STALLTIMING " + line).utf8), named: "STALLTIMING.txt")
        print("STALLTIMING " + line)
    }

    @Test("1 万件の確かめ: まとめて 1 回と each")
    func readsAreNotSlower() async throws {
        let temporary = try TemporaryDirectory("stall-timing")
        let paths = (0..<10_000).map { temporary.file("\($0).cbz").path }
        for path in paths { #expect(FileManager.default.createFile(atPath: path, contents: nil)) }
        for round in 0..<3 {
            let before = await Self.median {
                let answers = await FileSystem.run { access in
                    let volumes = ItemStatus.Volumes.current()
                    return paths.map { path in ItemStatus.judge(.init(recordedPath: path, bookmark: nil), volumes: volumes, access: access) }
                }
                #expect(answers.count == paths.count)
            }
            let after = await Self.median {
                let volumes = await FileSystem.run { _ in ItemStatus.Volumes.current() }
                let answers = await FileSystem.each(paths, at: { $0 }) { path, access in
                    ItemStatus.judge(.init(recordedPath: path, bookmark: nil), volumes: volumes, access: access)
                }
                #expect(answers.count == paths.count)
            }
            let one = await Self.median(99) { _ = await FileSystem.run { $0.exists(URL(filePath: paths[0]), followingLinks: true) } }
            let oneAfter = await Self.median(99) {
                _ = await FileSystem.read(at: URL(filePath: paths[0])) { $0.exists(URL(filePath: paths[0]), followingLinks: true) }
            }
            Self.report("round \(round): 10000 judged \(before) -> \(after); one read \(one) -> \(oneAfter)")
        }
    }
}
