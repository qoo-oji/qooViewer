import Foundation
import Testing
@testable import qooViewer

/// ファイルシステムの窓口の段 6 の前後の計測(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 1 の 10): 文書の窓口
/// (`DocumentFolder`)の読む側 ―― 読む・在るか・中身の一覧・合計の大きさ ―― を窓口の口(`FileAccess.read`・`exists`・`list`)へ移した分。
/// 前の数は段 6 の前のコミット(4706ad0c)で同じテストを流して取る。呼ぶのは前後どちらにもある形の口(後は
/// qooViewerTests/Support/FileAccessOnTestThread.swift の写しが取っ手を渡す)。結果はテストの添付と標準出力の `S6TIMING` の行。
/// 時間は合否にしない(テストは時間で落とさない決まり)。
@Suite(.serialized)
struct ItemChangesTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S6TIMING " + line).utf8), named: "S6TIMING.txt")
        print("S6TIMING " + line)
    }

    /// 5 回の中央値。
    private static func median(_ body: () throws -> Void) rethrows -> Duration {
        var samples: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            try body()
            samples.append(ContinuousClock.now - start)
        }
        return samples.sorted()[2]
    }

    @Test func documentReads() throws {
        let temp = try TemporaryDirectory("item-changes-timing-documents")
        let folder = DocumentFolder(testRoot: temp.url.appending(path: "docs", directoryHint: .isDirectory))
        let bytes = Data(repeating: 7, count: 2048)
        let names = (0..<10_000).map { "\($0 % 100)/\($0).json" }
        for name in names { try folder.write(bytes, as: name) }
        var total = 0
        let reads = Self.median { for name in names { total += folder.read(name)?.count ?? 0 } }
        let mapped = Self.median { for name in names { total += folder.read(name, mapped: true)?.count ?? 0 } }
        let exists = Self.median { for name in names where folder.exists(name) { total += 1 } }
        let entries = Self.median { total += folder.entries(recursive: true).count }
        let bytesOnDisk = Self.median { total += folder.totalBytes() }
        #expect(total > 0)
        Self.report("document folder reads 10000: \(reads)")
        Self.report("document folder mapped reads 10000: \(mapped)")
        Self.report("document folder exists 10000: \(exists)")
        Self.report("document folder entries recursive 10100: \(entries)")
        Self.report("document folder totalBytes 10100: \(bytesOnDisk)")
    }
}
