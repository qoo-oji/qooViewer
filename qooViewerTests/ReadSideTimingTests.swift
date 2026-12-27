import Foundation
import Testing
@testable import qooViewer

/// ファイルシステムの窓口の段 4(読む側: 一覧・項目の情報)の前後の計測(計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 1 の 10)。
/// 前の数は段 4 の前のコミット(afb452d5)で同じテストを流して取る。呼ぶのは前後どちらにもある機能の口(後は
/// qooViewerTests/Support/FileAccessOnTestThread.swift の写しが取っ手を渡す)。
/// 結果はテストの添付と標準出力の `S4TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
@Suite(.serialized)
struct ReadSideTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S4TIMING " + line).utf8), named: "S4TIMING.txt")
        print("S4TIMING " + line)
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

    /// 平らなフォルダ(画像の名前のファイル 1 万)と、100 フォルダ × 100 ファイルの木。
    private final class Material {
        let temp: TemporaryDirectory
        let flat: URL
        let tree: URL
        init() throws {
            temp = try TemporaryDirectory("read-side-timing")
            flat = temp.url.appending(path: "flat", directoryHint: .isDirectory)
            tree = temp.url.appending(path: "tree", directoryHint: .isDirectory)
            let fm = FileManager.default
            try fm.createDirectory(at: flat, withIntermediateDirectories: true)
            let bytes = Data(repeating: 7, count: 64)
            for i in 0..<10_000 { try bytes.write(to: flat.appending(path: String(format: "p%05d.jpg", i))) }
            for f in 0..<100 {
                let folder = tree.appending(path: String(format: "book%03d", f), directoryHint: .isDirectory)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for i in 0..<100 { try bytes.write(to: folder.appending(path: String(format: "p%03d.jpg", i))) }
            }
        }
    }

    @Test func listingAndInfo() async throws {
        let m = try Material()
        let flatFiles = try FileManager.default.contentsOfDirectory(at: m.flat, includingPropertiesForKeys: nil)

        let browser = try Self.median { _ = try FileBrowserListing.entries(in: m.flat) }
        Self.report("file browser listing 10000: \(browser)")
        let side = try Self.median { _ = try DirectoryBrowser.entries(in: m.flat, sort: .default) }
        Self.report("side panel listing 10000: \(side)")
        var scans: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            _ = await SmartLibraryScanner.scan(roots: [m.tree.path])
            scans.append(ContinuousClock.now - start)
        }
        Self.report("smart library scan 100x100: \(scans.sorted()[2])")
        let size = Self.median { _ = HomeInspectorFolderSize.sum(m.tree) }
        Self.report("inspector folder size 100x100: \(size)")
        let fingerprint = Self.median { for url in flatFiles { _ = BookPageListCache.Entry.Fingerprint.current(for: url) } }
        Self.report("page list fingerprint x10000: \(fingerprint)")
        let node = Self.median { for url in flatFiles { _ = FileNodeIdentifier.current(for: url) } }
        Self.report("file node identifier x10000: \(node)")

        // 本の読み込みのフォルダの走査(async なので 5 回を順に)。後は `FixtureBook.load` が事実を 1 回読む(項目 1 つの lstat)。
        var loads: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            _ = try await FixtureBook.load(m.flat)
            loads.append(ContinuousClock.now - start)
        }
        Self.report("folder book load 10000: \(loads.sorted()[2])")
    }
}
