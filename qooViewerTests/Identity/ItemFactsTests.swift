import Foundation
import Testing

@testable import qooViewer

/// 窓口 B(`ItemFacts`)の答えを、使い捨てのフォルダの上で固定する。綴りを揃える `onDiskSpelling` は
/// `FileBrowserTreeWatchPlanTests` が固定している。
struct ItemFactsTests {
    @Test("read: リンクそのもの(lstat)か先(stat)かを選べ、無ければ nil")
    func readFollowsLinksOnRequest() throws {
        let temporary = try TemporaryDirectory("item-facts-read")
        let file = temporary.file("book.cbz")
        try Data("abc".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        let target = try #require(ItemFacts.read(file, followsLink: false))
        #expect(target.size == 3)
        #expect(!target.isDirectory && !target.isSymbolicLink)

        let throughLink = try #require(ItemFacts.read(link, followsLink: true))
        #expect(throughLink.inode == target.inode && throughLink.device == target.device)
        let linkItself = try #require(ItemFacts.read(link, followsLink: false))
        #expect(linkItself.isSymbolicLink)
        #expect(linkItself.inode != target.inode)

        #expect(try #require(ItemFacts.read(temporary.url, followsLink: true)).isDirectory)
        #expect(ItemFacts.read(temporary.file("gone"), followsLink: true) == nil)
    }

    @Test("isSameEntry: 同じ実体なら別の綴りでも true、リンクとその先は別、無ければ false")
    func sameEntry() throws {
        let temporary = try TemporaryDirectory("item-facts-same")
        let folder = temporary.file("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("book.cbz")
        try Data("a".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        #expect(ItemFacts.isSameEntry(file, URL(filePath: folder.path + "/./book.cbz")))
        #expect(!ItemFacts.isSameEntry(file, link))
        #expect(!ItemFacts.isSameEntry(file, temporary.file("gone")))
    }

    @Test("resolvingLinks: 途中のリンクを先頭から解き直し、無い段から先は字面のまま")
    func resolvesLinksStepByStep() throws {
        let temporary = try TemporaryDirectory("item-facts-links")
        let real = temporary.file("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        // 相対のリンクを 2 段: alias2 → alias1 → real
        try FileManager.default.createSymbolicLink(atPath: temporary.file("alias1").path, withDestinationPath: "real")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("alias2").path, withDestinationPath: "./alias1")

        let result = ItemFacts.resolvingLinks(temporary.file("alias2").appendingPathComponent("missing/book.cbz"))
        #expect(result.outcome == .target(result.reached))
        #expect(result.reached.path == real.path + "/missing/book.cbz")
    }

    @Test("resolvingLinks: mayRead が断った段で止まり、そこまで解いたパスを返す")
    func stopsWhereRefused() throws {
        let temporary = try TemporaryDirectory("item-facts-refused")
        let real = temporary.file("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: temporary.file("alias").path, withDestinationPath: "real")

        var asked: [String] = []
        let result = ItemFacts.resolvingLinks(temporary.file("alias").appendingPathComponent("inside")) { url in
            asked.append(url.path)
            return !url.path.hasPrefix(real.path)
        }
        #expect(result.outcome == .refused)
        #expect(asked.last == real.path)
        // 断った段(real)から先は字面のまま。
        #expect(result.reached.path == real.path + "/inside")
    }

    @Test("resolvingLinks: 循環と段の上限は unresolvable")
    func loopsAreUnresolvable() throws {
        let temporary = try TemporaryDirectory("item-facts-loop")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("a").path, withDestinationPath: "b")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("b").path, withDestinationPath: "a")
        #expect(ItemFacts.resolvingLinks(temporary.file("a")).outcome == .unresolvable)

        try FileManager.default.createSymbolicLink(atPath: temporary.file("c").path, withDestinationPath: "d")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("d").path, withDestinationPath: "e")
        try FileManager.default.createDirectory(at: temporary.file("e"), withIntermediateDirectories: true)
        #expect(ItemFacts.resolvingLinks(temporary.file("c"), maxHops: 1).outcome == .unresolvable)
        #expect(ItemFacts.resolvingLinks(temporary.file("c"), maxHops: 2).reached.path == temporary.file("e").path)
    }

    @Test("resolvingParentLinks: 親のリンクだけを解き、項目自身のリンクは残す")
    func parentLinksOnly() throws {
        let temporary = try TemporaryDirectory("item-facts-parent")
        let real = temporary.file("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: temporary.file("alias").path, withDestinationPath: "real")
        try FileManager.default.createSymbolicLink(atPath: real.appendingPathComponent("item").path, withDestinationPath: "/nowhere")

        let resolved = ItemFacts.resolvingParentLinks(temporary.file("alias").appendingPathComponent("item"))
        #expect(resolved.path == real.path + "/item")
    }

    @Test("symbolicLinkTarget: 相対はリンクのあるフォルダから、. と .. は字面で畳む")
    func linkTargets() {
        let link = URL(filePath: "/base/folder/link")
        #expect(ItemFacts.symbolicLinkTarget("/abs/x", linkAt: link).path == "/abs/x")
        #expect(ItemFacts.symbolicLinkTarget("../other/./y", linkAt: link).path == "/base/other/y")
        #expect(ItemFacts.symbolicLinkTarget("z", linkAt: link).path == "/base/folder/z")
    }

    @Test("volumeUUID: ローカルのボリュームは UUID を持ち、無い項目は nil")
    func volumeUUIDOfLocalVolume() throws {
        let temporary = try TemporaryDirectory("item-facts-volume")
        #expect(ItemFacts.volumeUUID(of: temporary.url) != nil)
        #expect(ItemFacts.volumeUUID(of: temporary.file("gone")) == nil)
    }

    @Test("realPath: 途中の段のリンクを解き、綴りをディスクのものに揃え、辿れないリンクは渡したまま(自動登録フォルダの実体のパス)")
    func realPathResolvesLinksAndSpelling() throws {
        let temporary = try TemporaryDirectory("item-facts-real-path")
        let real = try temporary.directory("Real/Shelf")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("alias").path, withDestinationPath: "Real")
        let mounts = MountTable.current()

        // 途中の段のリンク。
        #expect(ItemFacts.realPath(temporary.file("alias/Shelf"), mounts: mounts).path == real.path)
        // 大小文字の違いだけの綴りはディスクのものに(起動ボリュームは大小文字を区別しない)。
        #expect(ItemFacts.realPath(temporary.file("Real/shelf"), mounts: mounts).path == real.path)
        // 辿れない(循環する)リンクは渡したまま。
        try FileManager.default.createSymbolicLink(atPath: temporary.file("a").path, withDestinationPath: "b")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("b").path, withDestinationPath: "a")
        let loop = temporary.file("a/inside")
        #expect(ItemFacts.realPath(loop, mounts: mounts) == loop)
    }
}
