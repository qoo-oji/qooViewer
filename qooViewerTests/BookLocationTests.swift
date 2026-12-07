import Foundation
import Testing

@testable import qooViewer

/// 登録済みの本が「いまどうなっているか」(`BookLocation`)。2026-12-06(計画の段 2)から、割り出しは同定の共通の判定
/// (`FileJudgement`)で、この型はその答えを写すだけ(`BookLocation.init(_:recordedPath:isDirectory:)`)。以前の
/// `BookLocationResolver` のテストを、同じ場面で判定を通す形に書き直した。
///
/// ここが間違うと、**生きている本をコレクションから消す**ところまで行ける
/// (CollectionStore.missingBookSweep → MissingBooksCleanupSheet)。外付けを外しているだけの本を「見つからない」にしないことを押さえる。
/// 変わった所(仕様 docs/plans/file-identity-spec-2026-12-06.md §3): 記録したパスに在れば、ブックマークが壊れていても「在る」。
/// 壊れたブックマークで記録したパスにも無い本は「見つからない」(以前は「場所を確定できない」)―― 消すかは利用者が一覧で決める。
struct BookLocationTests {
    private func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func location(path: String, bookmark: Data?, mountedVolumeUUIDs: Set<String>? = nil) -> BookLocation {
        var context = FileJudgement.Context.current()
        if let mountedVolumeUUIDs { context.mountedVolumeUUIDs = mountedVolumeUUIDs }
        let status = FileJudgement.judge(.init(path: path, isDirectory: false, bookmark: bookmark), context: context)
        return BookLocation(status, recordedPath: path, isDirectory: false)
    }

    @Test("実体があれば found(そのURLを返す)")
    func anExistingFileIsFound() throws {
        let workspace = try TemporaryDirectory("location-found")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        let location = location(path: url.path, bookmark: try bookmark(for: url))
        #expect(location.exists)
        #expect(location.url?.path == url.path)
    }

    @Test("リネームされただけの本は found(ブックマークが追いかける)")
    func aRenamedFileIsStillFound() throws {
        let workspace = try TemporaryDirectory("location-renamed")
        let original = workspace.file("before.cbz")
        try Data("a".utf8).write(to: original)
        let data = try bookmark(for: original)
        let renamed = workspace.file("after.cbz")
        try FileManager.default.moveItem(at: original, to: renamed)

        #expect(location(path: original.path, bookmark: data).url?.path == renamed.path)
    }

    @Test("ボリュームは健在で実体が消えていれば missing(掃除の対象)")
    func aDeletedFileOnAHealthyVolumeIsMissing() throws {
        let workspace = try TemporaryDirectory("location-missing")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let data = try bookmark(for: url)
        try FileManager.default.removeItem(at: url)

        #expect(location(path: url.path, bookmark: data) == .missing)
    }

    @Test("ゴミ箱の中まで追った本は found に数えない(missing)。ゴミ箱から戻せばまた found")
    func aTrashedFileIsNotFound() throws {
        // 2026-09-19 の監査の H2。本物のゴミ箱には触らず、同じ綴り(.Trash)のフォルダで確かめる。
        let workspace = try TemporaryDirectory("location-trashed")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let data = try bookmark(for: url)
        let trash = try workspace.directory(".Trash")
        let trashed = trash.appendingPathComponent("a.cbz")
        try FileManager.default.moveItem(at: url, to: trashed)

        #expect(FileIdentityChecks.isInTrash(trashed))
        #expect(FileIdentityChecks.isInTrash(URL(fileURLWithPath: "/Volumes/X/.Trashes/501/a.cbz")))
        #expect(!FileIdentityChecks.isInTrash(url))
        #expect(location(path: url.path, bookmark: data) == .missing)

        try FileManager.default.moveItem(at: trashed, to: url)
        #expect(location(path: url.path, bookmark: data).exists)
    }

    @Test("ボリュームが付いていなければ volumeUnavailable(実体の有無は問わない)")
    func anAbsentVolumeIsNeverMissing() throws {
        let workspace = try TemporaryDirectory("location-volume")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)
        let data = try bookmark(for: url)
        try FileManager.default.removeItem(at: url)

        // ブックマークが覚えているボリューム UUID が、いまマウントされている一覧に無い状態(外付けを外しているのと同じ)。
        // 外付けの本を消さないための、いちばん大事な一線。
        #expect(location(path: url.path, bookmark: data, mountedVolumeUUIDs: []) == .volumeUnavailable)
    }

    @Test("ブックマークが使えなくても、記録してあるパスに実体があれば found")
    func anExistingRecordedPathIsFound() throws {
        let workspace = try TemporaryDirectory("location-path")
        let url = workspace.file("a.cbz")
        try Data("a".utf8).write(to: url)

        #expect(location(path: url.path, bookmark: Data(repeating: 0xAB, count: 256)).exists)
    }

    @Test("ブックマークの無い記録は、/Volumes の下かどうかでボリュームの有無を見る")
    func recordsWithoutBookmarksFallBackToThePath() throws {
        let workspace = try TemporaryDirectory("location-legacy")
        // 起動ボリューム上の本(= /Volumes の下ではない)。ボリュームは必ず付いている。
        #expect(location(path: workspace.file("gone.cbz").path, bookmark: nil) == .missing)
        // 付いていない外付けを指すパス。ブックマークが無くても消さない側に倒れる。壊れたブックマークも同じ。
        let absent = "/Volumes/NoSuchVolume-\(UUID().uuidString)/book.cbz"
        #expect(location(path: absent, bookmark: nil) == .volumeUnavailable)
        #expect(location(path: absent, bookmark: Data(repeating: 0xAB, count: 256)) == .volumeUnavailable)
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
        #expect(FileIdentityChecks.mountedVolumeUUIDs(MountTable.current()).contains(volumeUUID))
    }
}

// MARK: - 保存データの手がかりから開く前の解決(StoredBookLocator。2026-10-04 の監査 BE-12・O-12)

extension BookLocationTests {
    @Test("場所の割り出しは共通の判定に従う: ゴミ箱の中は見つからない、記録したパスに在ればそこ(段 3e)")
    func storedBookLocatorFollowsTheSharedJudgement() async throws {
        let workspace = try TemporaryDirectory("stored-locator-judgement")
        // ゴミ箱の中へ移った本(本物のゴミ箱には触らない。`.Trash` という名前のフォルダで同じ形になる ―― FileIdentityChecks.isInTrash)。
        let trashed = workspace.file("trashed.cbz")
        try Data("a".utf8).write(to: trashed)
        let trashedBookmark = try trashed.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let trash = try workspace.directory(".Trash")
        try FileManager.default.moveItem(at: trashed, to: trash.appendingPathComponent("trashed.cbz"))
        let inTrash = await StoredBookLocator.resolve(.init(bookID: trashed.path, bookmarks: [trashedBookmark]), purpose: .background)
        guard case .notFound = inTrash else {
            Issue.record("a book in the Trash was reported as \(inTrash)")
            return
        }

        // 記録したパスに在る本は、ブックマークが同じ場所へ解ければ解いた URL(スコープを開けられる)。
        let present = workspace.file("present.cbz")
        try Data("a".utf8).write(to: present)
        let presentBookmark = try present.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let found = await StoredBookLocator.resolve(.init(bookID: present.path, bookmarks: [presentBookmark]), purpose: .background)
        guard case .found(let url) = found else {
            Issue.record("a present book was reported as \(found)")
            return
        }
        #expect(url.lastPathComponent == "present.cbz")
    }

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
        let followed = await StoredBookLocator.resolve(
            .init(bookID: original.path, bookmarks: [bookmark]), purpose: .background
        )
        guard case .found(let url) = followed else {
            Issue.record("moved book was not found: \(followed)")
            return
        }
        #expect(url.lastPathComponent == "after.cbz")

        // 手がかりが無くても、記録したパスに在れば見つかる。
        let byPath = await StoredBookLocator.resolve(.init(bookID: moved.path, bookmarks: []), purpose: .background)
        guard case .found = byPath else {
            Issue.record("book at the recorded path was not found: \(byPath)")
            return
        }

        // どちらも無ければ見つからない。
        let missing = await StoredBookLocator.resolve(
            .init(bookID: workspace.file("gone.cbz").path, bookmarks: []), purpose: .background
        )
        guard case .notFound = missing else {
            Issue.record("a missing book was reported as \(missing)")
            return
        }
    }
}
