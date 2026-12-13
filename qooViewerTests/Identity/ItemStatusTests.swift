import Foundation
import Testing

@testable import qooViewer

/// 窓口 C の判定(`ItemStatus.judge` / `judgePath`)の 7 通りを、使い捨てのフォルダの上で固定する。各機能の写し方は、それぞれの今のテスト
/// (`BookLocationTests`・`BookURLResolverTests`・`BookExistenceProbeRecordedPathTests` ……)が答えを固定している。
struct ItemStatusTests {
    private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func judge(_ path: String?, bookmark: Data? = nil, volumeUUID: String? = nil) -> ItemStatus {
        ItemStatus.judge(.init(recordedPath: path, bookmark: bookmark, volumeUUID: volumeUUID), volumes: .current())
    }

    @Test("ブックマークが無ければ記録したパスで見る: 在れば present、無ければ absent")
    func pathOnly() throws {
        let temporary = try TemporaryDirectory("item-status-path")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        #expect(Self.judge(book.path) == .present(URL(fileURLWithPath: book.path)))
        #expect(Self.judge(temporary.file("gone.cbz").path) == .absent)
    }

    @Test("ブックマークは動いた先を返す(記録したパスより先に効く)")
    func aBookmarkFollowsAMove() throws {
        let temporary = try TemporaryDirectory("item-status-moved")
        let before = temporary.file("before.cbz")
        try Data("a".utf8).write(to: before)
        let data = try Self.bookmark(before)
        let after = temporary.file("after.cbz")
        try FileManager.default.moveItem(at: before, to: after)

        let status = Self.judge(before.path, bookmark: data)
        #expect(status.presentURL?.lastPathComponent == "after.cbz")
    }

    @Test("ブックマークの先も記録したパスも無ければ absent")
    func bothGoneIsAbsent() throws {
        let temporary = try TemporaryDirectory("item-status-deleted")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        try FileManager.default.removeItem(at: book)

        #expect(Self.judge(book.path, bookmark: data) == .absent)
    }

    @Test("使えないブックマークは場所を確定できない: 記録したパスに何かあればそれを添える")
    func anUnusableBookmarkIsUndetermined() throws {
        let temporary = try TemporaryDirectory("item-status-broken")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let broken = Data([0xFF, 0x00, 0x01])

        #expect(Self.judge(book.path, bookmark: broken) == .undetermined(somethingAtRecordedPath: URL(fileURLWithPath: book.path)))
        #expect(Self.judge(temporary.file("gone.cbz").path, bookmark: broken) == .undetermined(somethingAtRecordedPath: nil))
    }

    @Test("ゴミ箱の中まで追ったものは inTrash(綴りだけで見る)")
    func aBookmarkIntoTheTrash() throws {
        let temporary = try TemporaryDirectory("item-status-trash")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        // 本物のゴミ箱には触らない(CLAUDE.md)。`.Trash` という名前のフォルダへ移すと、綴りの判定が同じに働く。
        let trash = temporary.file(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: book, to: trash.appendingPathComponent("book.cbz"))

        guard case .inTrash(let url) = Self.judge(book.path, bookmark: data) else {
            Issue.record("not reported as in the Trash")
            return
        }
        #expect(url.lastPathComponent == "book.cbz")
    }

    @Test("記録したボリュームが繋がっていなければ volumeNotConnected(UUID でも、/Volumes/<名前> でも)")
    func anUnconnectedVolume() {
        #expect(Self.judge("/Volumes/qooViewer-not-mounted-\(UUID().uuidString)/book.cbz") == .volumeNotConnected)
        #expect(Self.judge("/tmp/book.cbz", volumeUUID: "NOT-MOUNTED-\(UUID().uuidString)") == .volumeNotConnected)
    }

    @Test("パスだけの判定: リンクをたどるか選べる")
    func pathJudgementFollowsLinksOnRequest() throws {
        let temporary = try TemporaryDirectory("item-status-link")
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: temporary.file("nowhere").path)
        let mounts = MountTable.current()

        #expect(ItemStatus.judgePath(link, mounts: mounts) == .absent)
        #expect(ItemStatus.judgePath(link, mounts: mounts, followsLink: false) == .present(link))
    }
}
