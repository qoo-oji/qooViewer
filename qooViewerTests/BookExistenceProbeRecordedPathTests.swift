import Foundation
import Testing

@testable import qooViewer

/// メタデータの編集ウインドウが使う「記録したパスに今、本があるか」(`BookExistenceProbe.evaluateAtRecordedPath`)。
///
/// ここが「ある」と言いすぎると、名前を変えた本の古いパスや、本ではないフォルダ(棚)が、メタデータを削除しても
/// 窓を開くたびに登録し直される(2026-09-22、利用者の報告)。
struct BookExistenceProbeRecordedPathTests {
    private func probe(_ path: String, bookmarkOf url: URL? = nil) throws -> BookExistenceProbe {
        let bookmarks = try url.map {
            [try $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)]
        } ?? []
        return BookExistenceProbe(material: .init(bookID: path, bookmarks: bookmarks), isPathCovered: true)
    }

    @Test("記録どおりの場所にある本のファイルは exists")
    func anExistingFileExists() throws {
        let workspace = try TemporaryDirectory("probe-exists")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        #expect(try probe(url.path).evaluateAtRecordedPath() == .exists)
        #expect(try probe(url.path, bookmarkOf: url).evaluateAtRecordedPath() == .exists)
    }

    @Test("改名した本の古いパスは missing(ブックマークが新しい名前を追っても)")
    func theOldPathOfARenamedFileIsMissing() throws {
        let workspace = try TemporaryDirectory("probe-renamed")
        let original = workspace.file("before.cbz")
        try Data("a".utf8).write(to: original)
        let probe = try probe(original.path, bookmarkOf: original)
        try FileManager.default.moveItem(at: original, to: workspace.file("after.cbz"))

        #expect(probe.evaluateAtRecordedPath() == .missing)
        // 付け替え先(保存データを新しい名前へ移すのに使う)。
        #expect(probe.locateAtRecordedPath().movedTo?.hasSuffix("/after.cbz") == true)
    }

    @Test("記録どおりの場所にある本には付け替え先が無い")
    func anUnmovedFileHasNoRelocation() throws {
        let workspace = try TemporaryDirectory("probe-unmoved")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        #expect(try probe(url.path, bookmarkOf: url).locateAtRecordedPath().movedTo == nil)
    }

    @Test("画像フォルダは exists、本が並んでいるだけのフォルダ(棚)は missing")
    func onlyImageFoldersAreBooks() throws {
        let workspace = try TemporaryDirectory("probe-folders")
        let imageFolder = try workspace.directory("images")
        try Data("a".utf8).write(to: imageFolder.appendingPathComponent("001.jpg"))
        let shelf = try workspace.directory("shelf")
        try Data("a".utf8).write(to: shelf.appendingPathComponent("01.cbz"))
        try Data("a".utf8).write(to: shelf.appendingPathComponent("02.cbz"))

        #expect(try probe(imageFolder.path).evaluateAtRecordedPath() == .exists)
        #expect(try probe(shelf.path).evaluateAtRecordedPath() == .missing)
        #expect(try probe(shelf.path, bookmarkOf: shelf).evaluateAtRecordedPath() == .missing)
    }

    @Test("使えないブックマークの本は、記録したパスが棚でも「本ではないフォルダ」と言わない(掃除で消さない。2026-12-13 のレビューの L1)")
    func anUnusableBookmarkNeverMakesANonBookFolder() throws {
        let workspace = try TemporaryDirectory("probe-nonbook-undetermined")
        let shelf = try workspace.directory("shelf")
        try Data("a".utf8).write(to: shelf.appendingPathComponent("01.cbz"))
        let broken = BookExistenceProbe(material: .init(bookID: shelf.path, bookmarks: [Data([0xFF, 0x00, 0x01])]), isPathCovered: true)
        #expect(!broken.isNonBookFolderAtRecordedPath())
        // ブックマークの無い本は、以前どおり記録したパスを読んで確かめる。
        #expect(BookExistenceProbe(material: .init(bookID: shelf.path, bookmarks: []), isPathCovered: true).isNonBookFolderAtRecordedPath())
    }

    @Test("許可済みの場所で見つからなければ missing、許可の外なら unknown")
    func aMissingPathDependsOnCoverage() throws {
        let workspace = try TemporaryDirectory("probe-missing")
        let path = workspace.file("gone.cbz").path

        #expect(BookExistenceProbe(material: .init(bookID: path, bookmarks: []), isPathCovered: true)
            .evaluateAtRecordedPath() == .missing)
        #expect(BookExistenceProbe(material: .init(bookID: path, bookmarks: []), isPathCovered: false)
            .evaluateAtRecordedPath() == .unknown)
    }

    @Test("繋がっていないボリュームの上の本は、許可済みの場所でも missing と言わない(NAS の電源が落ちているとき)")
    func aBookOnAnUnmountedVolumeIsUnknown() {
        // マウントされていない /Volumes の下(マウントの一覧だけで判定するので、パスには触らない)。
        let path = "/Volumes/qooViewerTestsNotMounted-\(UUID().uuidString)/book.cbz"
        for bookmarks in [[], [Data([0xFF, 0x00, 0x01])]] {
            let probe = BookExistenceProbe(material: .init(bookID: path, bookmarks: bookmarks), isPathCovered: true)
            #expect(probe.evaluateAtRecordedPath() == .unknown)
        }
    }

    @Test("記録したボリュームが繋がっていなければ、記録したパスに何があっても unknown(2026-12-13 のレビューの M3)")
    func aBookWhoseRecordedVolumeIsGoneIsUnknown() throws {
        let workspace = try TemporaryDirectory("probe-volume-gone")
        let url = workspace.file("book.cbz")
        try Data("a".utf8).write(to: url)
        let gone = FileNodeIdentifier(inodeNumber: 1, volumeDeviceNumber: 1, volumeUUID: "NOT-MOUNTED-\(UUID().uuidString)")
        let probe = BookExistenceProbe(material: .init(bookID: url.path, identifier: gone), isPathCovered: true)
        #expect(probe.evaluateAtRecordedPath() == .unknown)
        #expect(!probe.isNonBookFolderAtRecordedPath())
    }
}
