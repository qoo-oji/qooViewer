import Foundation
import Testing
@testable import qooViewer

/// 段 6 の速さの確かめ方の数(計画 docs/plans/db-stage6-identity-records-plan-2026-12-15.md の表 6)。前の数は段 6 の前の作業ツリーで
/// 同じテストを流して取る(`ItemRecords` の口は段 6 で変わらないので、同じテストがそのまま通る)。
/// 結果はテストの添付と、手元で読むための標準出力の `S6TIMING` の行。時間は合否にしない(テストは時間を待たない・時間で落とさない決まり)。
@MainActor
@Suite(.serialized)
struct ItemRecordsStageSixTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S6TIMING " + line).utf8), named: "S6TIMING.txt")
        print("S6TIMING " + line)
    }

    private static func identifier(_ inode: Int) -> FileNodeIdentifier {
        FileNodeIdentifier(inodeNumber: Int64(inode), volumeDeviceNumber: 7, volumeUUID: "VOL-A")
    }

    /// 1 万件の記録を登録し、1 万件の鍵で読み、1 万冊を識別子で照合し(保存データの取り込みの照合と同じ口)、半分を付け替え、札を整理する。
    @Test func tenThousandRecords() throws {
        let library = try InMemoryLibrary(label: "s6-records")
        defer { library.close() }
        let records = library.layouts.records
        let count = 10_000
        let keys = (0..<count).map { "/s6-books/\($0).cbz" }
        var entries: [String: BookRowAnchors?] = [:]
        for (index, key) in keys.enumerated() {
            entries[key] = BookRowAnchors(fileNodeIdentifier: Self.identifier(index), bookmarkData: Data([1]))
        }
        let clock = ContinuousClock()
        let register = clock.measure {
            records.register(entries, owner: .collection)
            records.save()
        }
        var read = 0
        let anchors = clock.measure { read = records.anchorsNow(for: keys).count }
        #expect(read == count)
        var matched = 0
        let match = clock.measure {
            for index in 0..<count where !records.bookmarksNow(sharing: Self.identifier(index)).isEmpty { matched += 1 }
        }
        #expect(matched == count)
        var moves: [String: String] = [:]
        for index in stride(from: 0, to: count, by: 2) { moves[keys[index]] = "/s6-moved/\(index).cbz" }
        let rekey = clock.measure {
            records.rekey(moves, mounts: MountTable(entries: []))
            records.save()
        }
        let kept = Set(keys.enumerated().filter { !$0.offset.isMultiple(of: 2) && $0.offset < count / 2 }.map(\.element))
        let keep = clock.measure {
            records.keep(kept.union(moves.values), owner: .collection)
            records.save()
        }
        #expect(records.keysNow(sharing: Self.identifier(0)) == ["/s6-moved/0.cbz"])
        Self.report("register=\(register) anchors=\(anchors) match=\(match) rekey=\(rekey) keep=\(keep)")
    }
}
