import Foundation
import Testing

@testable import qooViewer

/// 登録済みの本が「いまどうなっているか」の判定(Services/BookLocationResolver.swift)。
///
/// ここが間違うと、**生きている本をコレクションから消す**ところまで行ける
/// (CollectionStore.missingBookSweep → MissingBooksCleanupSheet)。そのため
/// 「消してよい」(.missing)を返す条件と、迷ったら消せない側に倒れることの両方を押さえる。
struct BookLocationTests {
    /// 実体のあるURLからブックマークを作る(コレクションへの登録と同じ `.withSecurityScope`)。
    private func probe(for url: URL, recordedPath: String? = nil) throws -> StoredBookLocator.Material {
        let bookmark = try url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
        )
        return .init(bookID: recordedPath ?? url.path, bookmarks: [bookmark], identifier: FileNodeIdentifier.current(for: url))
    }

    private var mounted: Set<String> { ItemStatus.Volumes.current().mountedVolumeUUIDs }

    @Test("実体があれば found(そのURLを返す)")
    func anExistingFileIsFound() throws {
        let workspace = try TemporaryDirectory("location-found")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        let location = BookLocationResolver.resolve(try probe(for: url), mountedVolumeUUIDs: mounted)
        #expect(location.exists)
        #expect(location.url?.path == url.path)
    }

    @Test("リネームされただけの本は found(ブックマークが追いかける)")
    func aRenamedFileIsStillFound() throws {
        let workspace = try TemporaryDirectory("location-renamed")
        let original = workspace.file("before.cbz")
        try Data("a".utf8).write(to: original)
        let probe = try probe(for: original)

        let renamed = workspace.file("after.cbz")
        try FileManager.default.moveItem(at: original, to: renamed)

        let location = BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted)
        #expect(location == .found(renamed))
    }

    @Test("ボリュームは健在で実体が消えていれば missing(掃除の対象)")
    func aDeletedFileOnAHealthyVolumeIsMissing() throws {
        let workspace = try TemporaryDirectory("location-missing")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let probe = try probe(for: url)
        try FileManager.default.removeItem(at: url)

        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted) == .missing)
    }

    @Test("ゴミ箱の中まで追った本は found に数えない(missing)。ゴミ箱から戻せばまた found")
    func aTrashedFileIsNotFound() throws {
        // 2026-09-19 の監査の H2。本物のゴミ箱には触らず、同じ綴り(.Trash)のフォルダで確かめる。
        let workspace = try TemporaryDirectory("location-trashed")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let probe = try probe(for: url)
        let trash = try workspace.directory(".Trash")
        let trashed = trash.appendingPathComponent("a.cbz")
        try FileManager.default.moveItem(at: url, to: trashed)

        #expect(ItemStatus.isInTrash(trashed))
        #expect(ItemStatus.isInTrash(URL(fileURLWithPath: "/Volumes/X/.Trashes/501/a.cbz")))
        #expect(!ItemStatus.isInTrash(url))
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted) == .missing)

        try FileManager.default.moveItem(at: trashed, to: url)
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted).exists)
    }

    @Test("ボリュームが付いていなければ volumeUnavailable(実体の有無は問わない)")
    func anAbsentVolumeIsNeverMissing() throws {
        let workspace = try TemporaryDirectory("location-volume")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let probe = try probe(for: url)
        try FileManager.default.removeItem(at: url)

        // 記録してあるボリュームUUIDが、いまマウントされている一覧に無い状態
        // (外付けを外しているのと同じ)。外付けの本を消さないための、いちばん大事な一線。
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: []) == .volumeUnavailable)
    }

    @Test("ブックマークが壊れていれば unreachable(実体は生きているかもしれない)")
    func aCorruptBookmarkIsUnreachable() {
        // 実測(2026-09-10): 壊れたブックマークデータは NSFileReadCorruptFileError で失敗し、
        // 実体が消えたブックマークは NSFileNoSuchFileError で失敗する。前者では場所が
        // 分からないので、実体の有無を判断してはいけない。
        let probe = StoredBookLocator.Material(bookID: "/Users/nobody/ghost.cbz", bookmarks: [Data(repeating: 0xAB, count: 256)])
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted) == .unreachable)
    }

    @Test("ブックマークが使えなくても、記録してあるパスに実体があれば found(ゴミ箱の中なら unreachable)")
    func anExistingRecordedPathIsFound() throws {
        let workspace = try TemporaryDirectory("location-path")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        let probe = StoredBookLocator.Material(bookID: url.path, bookmarks: [Data(repeating: 0xAB, count: 256)])
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted) == .found(URL(fileURLWithPath: url.path)))

        let trashed = try workspace.directory(".Trash").appendingPathComponent("a.cbz")
        #expect(BookLocationResolver.location(for: .undetermined(somethingAtRecordedPath: trashed)) == .unreachable)
    }

    @Test("許可の外で見えない本は unreachable ―― 掃除の対象(missing)にしない(2026-12-13 の見直し、H2)")
    func aBookOutsideThePermissionIsUnreachable() {
        #expect(BookLocationResolver.location(for: .noPermission) == .unreachable)
        #expect(BookLocationResolver.location(for: .absent) == .missing)
    }

    @Test("ブックマークを持たないコレクションの本は、記録したパスで見つかる(2026-12-13 の見直し、H2)")
    func anItemWithoutABookmarkIsFoundAtItsRecordedPath() throws {
        let workspace = try TemporaryDirectory("location-no-bookmark")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        #expect(ItemStatus.judge(.init(recordedPath: url.path), volumes: .current()).usableURL?.path == url.path)
        #expect(ItemStatus.judge(.init(recordedPath: workspace.file("gone.cbz").path), volumes: .current()).usableURL == nil)
        let probe = StoredBookLocator.Material(bookID: url.path, bookmarks: [])
        #expect(BookLocationResolver.resolve(probe, mountedVolumeUUIDs: mounted) == .found(URL(fileURLWithPath: url.path)))
    }

    @Test("UUIDを持たない古い行は、/Volumes の下かどうかでボリュームの有無を見る")
    func legacyRowsFallBackToThePath() throws {
        let workspace = try TemporaryDirectory("location-legacy")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let bookmark = try url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
        )
        try FileManager.default.removeItem(at: url)

        // 起動ボリューム上の本(= /Volumes の下ではない)。ボリュームは必ず付いている。
        let onBootVolume = StoredBookLocator.Material(bookID: url.path, bookmarks: [bookmark])
        #expect(BookLocationResolver.resolve(onBootVolume, mountedVolumeUUIDs: []) == .missing)

        // 付いていない外付けを指すパス。UUIDが無くても消さない側に倒れる。
        let onAbsentVolume = StoredBookLocator.Material(bookID: "/Volumes/NoSuchVolume-\(UUID().uuidString)/book.cbz", bookmarks: [bookmark])
        #expect(
            BookLocationResolver.resolve(onAbsentVolume, mountedVolumeUUIDs: []) == .volumeUnavailable
        )
    }

    @Test("マウント中のボリュームのUUIDが数えられる(サンドボックス下でも)")
    func mountedVolumeUUIDsAreAvailable() throws {
        let workspace = try TemporaryDirectory("location-mounted")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let identifier = try #require(FileNodeIdentifier.current(for: url))
        let volumeUUID = try #require(identifier.volumeUUID)
        // いま書いたファイルがあるボリュームは、当然マウント一覧に居る。ここが空振りすると
        // 「ボリュームが付いていない」と誤判定し、掃除が永久に何も見つけなくなる。
        #expect(ItemStatus.Volumes.current().mountedVolumeUUIDs.contains(volumeUUID))
    }
}

// MARK: - 保存データの手がかりから開く前の解決(StoredBookLocator。2026-10-04 の監査 BE-12・O-12)

extension BookLocationTests {
    @Test("保存データの手がかり(ブックマーク)から、移った本を見つける。手がかりが無ければ記録したパス、どちらも無ければ見つからない")
    func storedBookLocatorFollowsTheBookmarks() async throws {
        let workspace = try TemporaryDirectory("stored-locator")
        let original = workspace.file("before.cbz")
        try Data("a".utf8).write(to: original)
        let bookmark = try original.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
        )
        let moved = workspace.file("after.cbz")
        try FileManager.default.moveItem(at: original, to: moved)

        // ブックマークしか持たない本(BE-12: 以前の右ペインはレイアウトの行しか見ず、記録したパスだけで「見つかりません」)。
        // 手がかりが無くても、記録したパスに在れば見つかる。どちらも無ければ見つからない。
        let answers = await StoredBookLocator.check([
            .init(bookID: original.path, bookmarks: [bookmark]), .init(bookID: moved.path), .init(bookID: workspace.file("gone.cbz").path),
        ])
        let found = answers.map { $0.status.usableURL?.lastPathComponent }
        #expect(found == ["after.cbz", "after.cbz", nil])
    }

    @Test("候補のブックマークは順に試す: 先のものが使えなくても、記録したパスにある別の本ではなく、次の候補が指す本を答える。読めない本なら次へ進む")
    func candidatesAreTriedInOrder() throws {
        let workspace = try TemporaryDirectory("stored-candidates")
        func bookmark(_ url: URL) throws -> Data {
            try Data("a".utf8).write(to: url)
            return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        let recorded = workspace.file("recorded.cbz")
        let (first, second) = (workspace.file("first.cbz"), workspace.file("second.cbz"))
        _ = try bookmark(recorded)
        let (firstBookmark, secondBookmark) = (try bookmark(first), try bookmark(second))

        let afterBroken = StoredBookLocator.status(of: .init(bookID: recorded.path, bookmarks: [Data([0xFF, 0x00]), secondBookmark]))
        #expect(afterBroken.usableURL?.lastPathComponent == "second.cbz")
        let both = StoredBookLocator.Material(bookID: recorded.path, bookmarks: [firstBookmark, secondBookmark])
        #expect(StoredBookLocator.status(of: both).usableURL?.lastPathComponent == "first.cbz")
        let readable = StoredBookLocator.status(of: both) { $0.usableURL?.lastPathComponent == "first.cbz" ? nil : () }
        #expect(readable.usableURL?.lastPathComponent == "second.cbz")
    }

    @Test("保存データの書き出しは、ゴミ箱の中の本も在るものとして識別子を求め、記録へ補う")
    @MainActor
    func exportsIdentifyBooksInTheTrash() async throws {
        let workspace = try TemporaryDirectory("stored-identify")
        let records = try TestItemRecords.make()
        let book = workspace.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let bookmark = try book.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        records.register(book.path, anchors: BookRowAnchors(bookmarkData: bookmark), owner: .layout)
        // 本物のゴミ箱には触らない。
        let trashed = try workspace.directory(".Trash").appendingPathComponent("book.cbz")
        try FileManager.default.moveItem(at: book, to: trashed)

        let found = await LibraryImportExportService.identify([book.path, workspace.file("gone.cbz").path], records: records)
        let expected = FileNodeIdentifier.current(for: trashed)
        #expect(found.map { $0?.isFound } == [true, false])
        #expect(found[0]?.identifier == expected)
        #expect(records.anchorsNow(for: [book.path])[book.path]?.fileNodeIdentifier == expected)
    }
}
