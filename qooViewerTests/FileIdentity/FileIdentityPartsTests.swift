import Foundation
import Testing

@testable import qooViewer

/// 同定の共通の部品のうち、状態を持たない 2 つ(登録の確かめ・判定)。仕様 docs/plans/file-identity-spec-2026-12-06.md §2・§3、
/// 実測 docs/plans/file-identity-review-2026-12-06.md §4。
///
/// テストホストの中でもスコープ付きのブックマークを作れるとは限らない(計画 §14)ので、判定の 2 段目は**素のブックマーク**で確かめる
/// (部品はオプションを引数で受ける)。スコープ付きの振る舞いはサンドボックスの探査アプリで測った(review §4-8)。
@MainActor
struct FileIdentityPartsTests {
    private static let plainContext: FileJudgement.Context = {
        var context = FileJudgement.Context.current()
        context.resolutionOptions = [.withoutUI, .withoutMounting]
        context.refreshOptions = []
        return context
    }()

    private func write(_ url: URL) throws {
        try Data("x".utf8).write(to: url)
    }

    private func plainBookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func probe(_ url: URL, isDirectory: Bool = false, bookmark: Data?) -> FileJudgement.Probe {
        FileJudgement.Probe(path: url.path, isDirectory: isDirectory, bookmark: bookmark)
    }

    // MARK: - 登録の確かめ

    @Test("ふつうのファイルとフォルダは受け、実体のパス・種類・番号を返す")
    func acceptsPlainItems() throws {
        let temporary = try TemporaryDirectory("identity-plain")
        let file = temporary.file("book.cbz")
        try write(file)
        let folder = try temporary.directory("shelf")

        guard case .accepted(let fileFacts) = FileRegistration.inspect(file, makesBookmark: true, bookmarkOptions: []) else {
            Issue.record("ファイルが受けられなかった"); return
        }
        #expect(fileFacts.path == file.path)
        #expect(!fileFacts.isDirectory)
        #expect(fileFacts.bookmark != nil)
        // 一時フォルダは APFS(番号が永続する)。
        #expect(fileFacts.node != nil)

        guard case .accepted(let folderFacts) = FileRegistration.inspect(folder, makesBookmark: false) else {
            Issue.record("フォルダが受けられなかった"); return
        }
        #expect(folderFacts.path == MountTable.normalized(folder.path))
        #expect(folderFacts.isDirectory)
        #expect(folderFacts.bookmark == nil)
    }

    @Test("物そのものがリンク(ファイル・フォルダ)なら断る")
    func refusesSymbolicLinks() throws {
        let temporary = try TemporaryDirectory("identity-link")
        let file = temporary.file("book.cbz")
        try write(file)
        let folder = try temporary.directory("shelf")
        let fileLink = temporary.file("book-link.cbz")
        let folderLink = temporary.file("shelf-link")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: file)
        try FileManager.default.createSymbolicLink(at: folderLink, withDestinationURL: folder)

        #expect(FileRegistration.inspect(fileLink, makesBookmark: false) == .refused(.symbolicLink))
        #expect(FileRegistration.inspect(folderLink, makesBookmark: false) == .refused(.symbolicLink))
    }

    @Test("途中にフォルダへのリンクがあるパスは、実体のパスで受ける")
    func resolvesIntermediateLinks() throws {
        let temporary = try TemporaryDirectory("identity-through-link")
        let folder = try temporary.directory("real")
        try write(folder.appendingPathComponent("book.cbz"))
        let link = temporary.file("via")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

        let throughLink = link.appendingPathComponent("book.cbz")
        guard case .accepted(let facts) = FileRegistration.inspect(throughLink, makesBookmark: false) else {
            Issue.record("受けられなかった"); return
        }
        #expect(facts.path == folder.appendingPathComponent("book.cbz").path)
    }

    @Test("大小文字の違う綴りは、ディスクの綴りで受ける(大小文字を区別しないボリューム)")
    func usesTheOnDiskSpelling() throws {
        let temporary = try TemporaryDirectory("identity-case")
        let folder = try temporary.directory("Shelf")
        let file = folder.appendingPathComponent("Book.cbz")
        try write(file)

        let typed = temporary.url.appendingPathComponent("SHELF/book.CBZ")
        guard case .accepted(let facts) = FileRegistration.inspect(typed, makesBookmark: false) else {
            Issue.record("受けられなかった"); return
        }
        #expect(facts.path == file.path)
    }

    @Test("エイリアスは断る")
    func refusesAliases() throws {
        let temporary = try TemporaryDirectory("identity-alias")
        let file = temporary.file("book.cbz")
        try write(file)
        let alias = temporary.file("book alias")
        let data = try file.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(data, to: alias)

        #expect(FileRegistration.inspect(alias, makesBookmark: false) == .refused(.alias))
    }

    @Test("ゴミ箱の中の物は断り、無い物は notFound")
    func refusesTrashAndReportsMissing() throws {
        let temporary = try TemporaryDirectory("identity-trash")
        // ゴミ箱の判定はパスの綴りだけで見る(FileIdentityChecks.isInTrash)。実物のゴミ箱には触れない。
        let trashed = try temporary.directory(".Trashes/501").appendingPathComponent("book.cbz")
        try write(trashed)

        #expect(FileRegistration.inspect(trashed, makesBookmark: false) == .refused(.inTrash))
        #expect(FileRegistration.inspect(temporary.file("absent.cbz"), makesBookmark: false) == .notFound)
    }

    // MARK: - 判定

    @Test("記録したパスに在れば「在る」、綴りだけ違えば実体のパスを添えて「綴り違い」")
    func presentAndRespelled() throws {
        let temporary = try TemporaryDirectory("judge-present")
        let folder = try temporary.directory("real")
        let file = folder.appendingPathComponent("book.cbz")
        try write(file)
        let link = temporary.file("via")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

        #expect(FileJudgement.judge(probe(file, bookmark: nil), context: Self.plainContext) == .present)
        let throughLink = link.appendingPathComponent("book.cbz")
        #expect(FileJudgement.judge(probe(throughLink, bookmark: nil), context: Self.plainContext) == .respelled(file.path))
    }

    @Test("名前を変えた物は、ブックマークで「動いた」(新しいパスと取り直したブックマーク)")
    func renamedIsMoved() throws {
        let temporary = try TemporaryDirectory("judge-moved")
        let file = temporary.file("book.cbz")
        try write(file)
        let bookmark = try plainBookmark(file)
        let renamed = temporary.file("book-renamed.cbz")
        try FileManager.default.moveItem(at: file, to: renamed)

        let status = FileJudgement.judge(probe(file, bookmark: bookmark), context: Self.plainContext)
        guard case .moved(let destination, let refreshed) = status else {
            Issue.record("動いたと判定されなかった: \(status)"); return
        }
        #expect(destination == renamed.path)
        #expect(refreshed != nil)
    }

    @Test("記録したパスがゴミ箱の中なら(「置き換える」で付け替えた行き先)、在っても「ゴミ箱の中」")
    func recordedPathInsideTheTrashIsInTrash() throws {
        let temporary = try TemporaryDirectory("identity-recorded-in-trash")
        let trash = try temporary.directory(".Trash")
        let file = trash.appendingPathComponent("book.cbz")
        try write(file)
        #expect(FileJudgement.judge(probe(file, bookmark: nil), context: Self.plainContext) == .inTrash)
    }

    @Test("ゴミ箱の中へ解けたら「ゴミ箱の中」")
    func trashedIsInTrash() throws {
        let temporary = try TemporaryDirectory("judge-trash")
        let file = temporary.file("book.cbz")
        try write(file)
        let bookmark = try plainBookmark(file)
        let trash = try temporary.directory(".Trash")
        try FileManager.default.moveItem(at: file, to: trash.appendingPathComponent("book.cbz"))

        #expect(FileJudgement.judge(probe(file, bookmark: bookmark), context: Self.plainContext) == .inTrash)
    }

    @Test("消した物は、ボリュームが付いていれば「見つからない」、付いていないボリュームなら「未接続」")
    func missingAndOffline() throws {
        let temporary = try TemporaryDirectory("judge-missing")
        let file = temporary.file("book.cbz")
        try write(file)
        let bookmark = try plainBookmark(file)
        try FileManager.default.removeItem(at: file)

        #expect(FileJudgement.judge(probe(file, bookmark: bookmark), context: Self.plainContext) == .missing)
        #expect(FileJudgement.judge(probe(file, bookmark: nil), context: Self.plainContext) == .missing)
        // 付いていないボリューム(マウント表に無い /Volumes/<名前>)。パスには触らない。
        let offline = URL(filePath: "/Volumes/qooViewerTest-absent-\(UUID().uuidString)/book.cbz")
        #expect(FileJudgement.judge(probe(offline, bookmark: nil), context: Self.plainContext) == .offline)
    }

    @Test("APFS のボリュームでは名前を変えた物に付いていき、exFAT・FAT32 では「見つからない」になる")
    func persistentIDsDecideWhetherRenamesAreFollowed() throws {
        // exFAT・FAT32 の上では作成と改名だけ(削除・rmdir・リンク・属性の書き込みをしない ―― 計画 §0 の 7)。
        for (kind, followsRenames) in [(DisposableVolume.Kind.apfs, true), (.exfat, false), (.fat32, false)] {
            guard let volume = DisposableVolume.make(kind, "judge-\(kind.rawValue)") else { continue }
            let file = volume.file("book.cbz")
            try write(file)
            #expect(FileIdentityChecks.supportsPersistentIDs(file) == followsRenames, "\(kind)")
            let bookmark = try plainBookmark(file)
            let renamed = volume.file("book-renamed.cbz")
            try FileManager.default.moveItem(at: file, to: renamed)

            let status = FileJudgement.judge(probe(file, bookmark: bookmark), context: Self.plainContext)
            if followsRenames {
                if case .moved(let destination, _) = status {
                    #expect(destination == renamed.path, "\(kind)")
                } else {
                    Issue.record("\(kind): 動いたと判定されなかった: \(status)")
                }
            } else {
                #expect(status == .missing, "\(kind): \(status)")
                // 番号が永続しないボリュームでは inode を記録しない。
                guard case .accepted(let facts) = FileRegistration.inspect(renamed, makesBookmark: false) else {
                    Issue.record("\(kind): 受けられなかった"); continue
                }
                #expect(facts.node == nil, "\(kind)")
            }
        }
    }
}
