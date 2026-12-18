import Foundation
import Testing

@testable import qooViewer

/// 窓口の読む側の口(段 4、2026-12-17。計画 fs-commonization の表 6): 記号リンクの字面・エイリアス・拡張属性・失敗の意味。
struct ReadSideTests {
    @Test("linkTarget はリンクに書かれた先を字面のまま返す(相対は相対、絶対は絶対)。リンクでなければ投げる")
    func linkTargetRelativeAndAbsolute() throws {
        let temporary = try TemporaryDirectory("read-side-link")
        let file = temporary.file("book.cbz")
        try Data("x".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(atPath: temporary.file("relative").path, withDestinationPath: "book.cbz")
        try FileManager.default.createSymbolicLink(atPath: temporary.file("absolute").path, withDestinationPath: file.path)
        let (relative, absolute, plainFails) = try FileSystem.onCurrentThread { access in
            (try access.linkTarget(of: temporary.file("relative")), try access.linkTarget(of: temporary.file("absolute")),
             (try? access.linkTarget(of: file)) == nil)
        }
        #expect(relative == "book.cbz")
        #expect(absolute == file.path)
        #expect(plainFails)
    }

    @Test("エイリアス: 記録されたパスは解かずに読め、resolveAlias は先のファイルへ解く。先を動かしても(同じボリューム)追う")
    func resolveAliasToFile() throws {
        let temporary = try TemporaryDirectory("read-side-alias")
        let file = temporary.file("book.cbz")
        try Data("x".utf8).write(to: file)
        let alias = temporary.file("book alias")
        try FileSystem.onCurrentThread { access in
            try URL.writeBookmarkData(try access.bookmark(for: file, use: .aliasFileContents), to: alias)
            #expect(access.aliasRecordedPath(alias).map { PlaceKey(path: $0) } == PlaceKey(file))
            #expect(PlaceKey(try access.resolveAlias(alias, purpose: .background)) == PlaceKey(file))
            let moved = temporary.file("moved.cbz")
            try FileManager.default.moveItem(at: file, to: moved)
            #expect(PlaceKey(try access.resolveAlias(alias, purpose: .userOpen)) == PlaceKey(moved))
            // エイリアスでないファイル。
            #expect(access.aliasRecordedPath(moved) == nil)
            #expect(throws: (any Error).self) { try access.resolveAlias(moved, purpose: .background) }
        }
    }

    @Test("extendedAttribute・setExtendedAttribute: 書いた値が読め、無い属性は nil、無いファイルは notFound。followingLinks: false はリンクそのもの")
    func extendedAttributeRoundTrip() throws {
        let temporary = try TemporaryDirectory("read-side-xattr")
        let file = temporary.file("book.cbz")
        try Data("x".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: file.path)
        let name = "com.example.qooViewer-test"
        let value = Data([1, 2, 3, 4])
        // 窓口の外(Finder など)が書いた値も読めること。窓口の書く口(`setExtendedAttribute`)は下で別に確かめる。
        let written = value.withUnsafeBytes { setxattr(file.path, name, $0.baseAddress, value.count, 0, 0) }
        #expect(written == 0)
        try FileSystem.onCurrentThread { access in
            #expect(access.extendedAttribute(name, of: file) == .success(value))
            #expect(access.extendedAttribute(name, of: link) == .success(value), "既定はリンクの先")
            #expect(access.extendedAttribute(name, of: link, followingLinks: false) == .success(nil), "リンクそのものには無い")
            #expect(access.extendedAttribute("com.example.absent", of: file) == .success(nil))
            #expect(access.extendedAttribute(name, of: temporary.file("missing")) == .failure(.notFound))
            // 窓口の書く口: 書いた値が読める。
            try access.setExtendedAttribute(name, Data([5]), of: file)
            #expect(access.extendedAttribute(name, of: file) == .success(Data([5])))
        }
    }

    @Test("空き容量は 2 つの値(volumeAvailableCapacity と ForImportantUsage)の大きい方(計画の表 2 の 12)。書き出し・下調べ・ストアが同じ値を読む")
    func availableCapacityIsTheLargerOfTheTwo() throws {
        let temporary = try TemporaryDirectory("read-side-capacity")
        let values = try temporary.url.resourceValues(forKeys: [
            .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        let expected = [values.volumeAvailableCapacity.map(Int64.init), values.volumeAvailableCapacityForImportantUsage].compactMap { $0 }.max()
        let (details, preflight, export) = FileSystem.onCurrentThread { access in
            (access.availableCapacity(of: temporary.url),
             FileOperationPreflight.availableCapacity(at: temporary.url, access: access),
             BookExportViewModel.availableCapacity(at: temporary.url, access: access))
        }
        // 空きは測る間にも動くので、桁(1 MB)で比べる。
        func megabytes(_ value: Int64?) -> Int64? { value.map { $0 >> 20 } }
        #expect(expected != nil)
        #expect(megabytes(details) == megabytes(expected))
        #expect(megabytes(preflight) == megabytes(expected))
        #expect(megabytes(export) == megabytes(expected))
    }

    @Test("ItemProblem: 機能が分けている errno を意味へ写し、残りは OS の説明を持つ other")
    func itemProblemFromErrnoAndNSError() {
        #expect(ItemProblem(errno: ENOENT) == .notFound)
        #expect(ItemProblem(errno: ENOTDIR) == .notFound)
        #expect(ItemProblem(errno: EACCES) == .notPermitted)
        #expect(ItemProblem(errno: EPERM) == .notPermitted)
        #expect(ItemProblem(errno: EEXIST) == .exists)
        #expect(ItemProblem(errno: ENOSPC) == .noSpace)
        #expect(ItemProblem(errno: EDQUOT) == .noSpace)
        #expect(ItemProblem(errno: EROFS) == .readOnlyVolume)
        #expect(ItemProblem(errno: ENAMETOOLONG) == .nameTooLong)
        #expect(ItemProblem(errno: EFBIG) == .tooLarge)
        #expect(ItemProblem(errno: ENOTEMPTY) == .inUse)
        #expect(ItemProblem(errno: EBUSY) == .inUse)
        #expect(ItemProblem(errno: ENOTSUP) == .notSupported)
        #expect(ItemProblem(errno: ELOOP) == .tooManyLinks)
        #expect(ItemProblem(errno: EINVAL) == .invalid)
        #expect(ItemProblem(errno: EIO) == .ioError)
        guard case .other(let message) = ItemProblem(errno: ETIMEDOUT) else {
            Issue.record("ETIMEDOUT は機能が分けていないので other")
            return
        }
        #expect(!message.isEmpty)
    }
}
