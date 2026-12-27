import Foundation
import Testing

@testable import qooViewer

/// 共通部品(`Services/FileItems/`)の失敗と巻き戻しの道筋。2026-12-18 の網羅の点検で、CI で一度も通っていなかった所を
/// 一時フォルダの権限(chmod)と注入した名前の決め方で通す。
struct FileItemsFailurePathTests {
    private let temporary: TemporaryDirectory
    private let service: FileItems

    init() throws {
        temporary = try TemporaryDirectory("file-items-failure")
        service = FileItems(environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")))
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test("圧縮: 読めないファイルがあれば失敗し、半端な書庫を残さない")
    func compressionFailureLeavesNothing() async throws {
        let root = try temporary.directory("compress-failure")
        let book = try temporary.directory("compress-failure/Book")
        let unreadable = book.appendingPathComponent("001.jpg")
        try Data(repeating: 7, count: 4096).write(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }

        await #expect(throws: (any Error).self) {
            _ = try await service.compress(
                [book], into: root, baseName: "Book", fileExtension: "zip", progress: nil, cancellation: Cancellation()
            )
        }
        #expect(names(in: root) == ["Book"])
    }

    @Test("エイリアス: 決めた名前が置く直前に塞がっていたら次の名前で置き直し、塞いだ項目には触らない")
    func aliasRetriesWhenTheNameIsTaken() throws {
        let folder = try temporary.directory("alias-retry")
        let item = folder.appendingPathComponent("book.zip")
        try Data("book".utf8).write(to: item)
        try Data("other".utf8).write(to: folder.appendingPathComponent("taken"))
        var asked = 0
        let placed = try FileSystem.onCurrentThread { access in
            try FileItems.makeAlias(of: item, naming: { _, _ in
                // 1 回目は問い合わせを無視して塞がった名前を返す(確かめてから置くまでの間に塞がった場合と同じ)。
                asked += 1
                return asked == 1 ? "taken" : "free"
            }, environment: .live, access: access).destination
        }
        #expect(placed.lastPathComponent == "free")
        #expect(asked == 2)
        #expect(try String(contentsOf: folder.appendingPathComponent("taken"), encoding: .utf8) == "other")
        #expect(names(in: folder) == ["book.zip", "free", "taken"])
    }

    @Test("バイト数: フォルダは隠し項目も含む中のファイルの合計、リンクは数えない、無い項目も数えない")
    func byteCountOfFolders() throws {
        let folder = try temporary.directory("byte-count")
        try temporary.directory("byte-count/inner")
        try Data(count: 100).write(to: folder.appendingPathComponent("a.bin"))
        try Data(count: 20).write(to: folder.appendingPathComponent("inner/.hidden"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"), withDestinationURL: folder.appendingPathComponent("a.bin")
        )
        let counts = FileSystem.onCurrentThread { access in
            (
                folder: ProgressTracker.walk([folder], PlaceLoad(folder: folder), access: access).bytes,
                file: ProgressTracker.walk([folder.appendingPathComponent("a.bin")], PlaceLoad(folder: folder), access: access).bytes,
                link: ProgressTracker.walk([folder.appendingPathComponent("link")], PlaceLoad(folder: folder), access: access).bytes,
                missing: ProgressTracker.walk([folder.appendingPathComponent("missing")], PlaceLoad(folder: folder), access: access).bytes
            )
        }
        #expect(counts.folder == 120)
        #expect(counts.file == 100)
        #expect(counts.link == nil)
        #expect(counts.missing == nil)
    }
}
