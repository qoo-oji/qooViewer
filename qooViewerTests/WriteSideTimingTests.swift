import Foundation
import Testing
@testable import qooViewer

/// ファイルシステムの窓口の段 5(変える側)の前後の計測(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 1 の 10)。
/// 前の数は段 5 の前のコミット(f9507860)で同じテストを流して取る。呼ぶのは前後どちらにもある形の口(後は
/// qooViewerTests/Support/FileAccessOnTestThread.swift・RecordsKeptForTesting.swift の写しが取っ手を渡す)。
/// 結果はテストの添付と標準出力の `S5TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
@Suite(.serialized)
struct WriteSideTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S5TIMING " + line).utf8), named: "S5TIMING.txt")
        print("S5TIMING " + line)
    }

    /// 5 回の中央値(回ごとに `prepare` で材料を作り直し、`body` だけを測る)。
    private static func median<T>(prepare: () throws -> T, _ body: (T) throws -> Void) rethrows -> Duration {
        var samples: [Duration] = []
        for _ in 0..<5 {
            let material = try prepare()
            let start = ContinuousClock.now
            try body(material)
            samples.append(ContinuousClock.now - start)
        }
        return samples.sorted()[2]
    }

    @Test func documentWrites() throws {
        let temp = try TemporaryDirectory("write-side-timing-documents")
        let bytes = Data(repeating: 7, count: 256)
        var round = 0
        let writes = try Self.median(prepare: { () -> DocumentFolder in
            round += 1
            return DocumentFolder(testRoot: temp.url.appending(path: "round\(round)", directoryHint: .isDirectory))
        }) { folder in
            for i in 0..<10_000 { try folder.write(bytes, as: "\(i % 100)/\(i).png") }
        }
        Self.report("document folder writes 10000: \(writes)")
    }

    @Test func copiesWithVerification() throws {
        let temp = try TemporaryDirectory("write-side-timing-copy")
        let source = temp.url.appending(path: "source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let bytes = Data((0..<(256 * 1024)).map { UInt8($0 % 251) })
        let files = (0..<200).map { source.appending(path: String(format: "p%03d.jpg", $0)) }
        for file in files { try bytes.write(to: file) }
        var round = 0
        func destinationFolder() throws -> URL {
            round += 1
            let folder = temp.url.appending(path: "copy\(round)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        // 手元(クローンしない実コピー + 写した後の確かめ)。
        let local = try Self.median(prepare: destinationFolder) { folder in
            for file in files {
                _ = try FileSystem.writing(at: folder.appending(path: file.lastPathComponent)) { item, _ in
                    try FileCopyEngine.copy(from: file, to: item, allowsCloning: false) { _ in }
                }
            }
        }
        Self.report("copy 200 x 256KB with verification, local: \(local)")
        // 確かめの読みが読み込み層を通るネットワーク扱いのボリューム(表 2 の 9)。
        NetworkVolumeReading.treatAsRemoteForTesting(temp.url)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(temp.url) }
        let remote = try Self.median(prepare: destinationFolder) { folder in
            for file in files {
                _ = try FileSystem.writing(at: folder.appending(path: file.lastPathComponent)) { item, _ in
                    try FileCopyEngine.copy(from: file, to: item, allowsCloning: false) { _ in }
                }
            }
        }
        Self.report("copy 200 x 256KB with verification, treated as remote: \(remote)")
    }
}
