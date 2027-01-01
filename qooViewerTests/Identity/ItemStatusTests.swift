import Foundation
import Testing

@testable import qooViewer

/// 窓口 C の判定(`ItemStatus.judge` / `judgePath`)の 7 通りを、使い捨てのフォルダの上で固定する。各機能の写し方は、それぞれの今のテスト
/// (`BookLocationTests`・`BookExistenceProbeRecordedPathTests` ……)が答えを固定している。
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
        guard case .present(let url) = status else {
            Issue.record("not reported as present")
            return
        }
        #expect(url.lastPathComponent == "after.cbz")
    }

    @Test("ブックマークの先が消えていれば、記録したパスに在るものを添える(使う所も見分ける所もそれ)")
    func aGoneBookmarkFallsBackToTheRecordedPath() throws {
        let temporary = try TemporaryDirectory("item-status-fallback")
        let recorded = temporary.file("alpha.cbz")
        let other = temporary.file("beta.cbz")
        for url in [recorded, other] { try Data("a".utf8).write(to: url) }
        let data = try Self.bookmark(other)
        // 在る間はブックマークが記録したパスより先に効く。
        #expect(Self.judge(recorded.path, bookmark: data).usableURL?.lastPathComponent == "beta.cbz")
        try FileManager.default.removeItem(at: other)

        let status = Self.judge(recorded.path, bookmark: data)
        #expect(status.usableURL?.path == recorded.path)
        #expect(status.trackedURL?.path == recorded.path)
    }

    // MARK: - 答えの読み方(usableURL・trackedURL)

    private static let outside = URL(fileURLWithPath: "/tmp/book.cbz")
    private static let trashed = URL(fileURLWithPath: "/Volumes/X/.Trashes/501/book.cbz")
    private static let nowhere: [ItemStatus] = [
        .absent, .volumeNotConnected, .notResponding, .noPermission, .undetermined(somethingAtRecordedPath: nil),
    ]

    @Test("usableURL: 利用者が使う場所。ゴミ箱の中は使えない")
    func usableURLLeavesTheTrashOut() {
        #expect(ItemStatus.present(Self.outside).usableURL == Self.outside)
        #expect(ItemStatus.undetermined(somethingAtRecordedPath: Self.outside).usableURL == Self.outside)
        #expect(ItemStatus.undetermined(somethingAtRecordedPath: Self.trashed).usableURL == nil)
        #expect(ItemStatus.inTrash(Self.trashed).usableURL == nil)
        #expect(Self.nowhere.allSatisfy { $0.usableURL == nil })
    }

    @Test("trackedURL: 保存データのために同じ本を見分ける場所。ゴミ箱の中も追う")
    func trackedURLFollowsIntoTheTrash() {
        #expect(ItemStatus.present(Self.outside).trackedURL == Self.outside)
        #expect(ItemStatus.inTrash(Self.trashed).trackedURL == Self.trashed)
        #expect(ItemStatus.undetermined(somethingAtRecordedPath: Self.trashed).trackedURL == Self.trashed)
        #expect(Self.nowhere.allSatisfy { $0.trackedURL == nil })
    }

    @Test("パスだけの判定も、ゴミ箱の中に在るものは inTrash(無ければ absent)")
    func pathJudgementReportsTheTrash() throws {
        let temporary = try TemporaryDirectory("item-status-path-trash")
        let book = try temporary.directory(".Trash").appendingPathComponent("book.cbz")
        let mounts = FileSystem.volumes()
        #expect(ItemStatus.judgePath(book, mounts: mounts) == .absent)
        try Data("a".utf8).write(to: book)
        #expect(ItemStatus.judgePath(book, mounts: mounts) == .inTrash(book))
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
        // 本物のゴミ箱には触らない(.claude/rules/tests-and-verification-ports.md)。`.Trash` という名前のフォルダへ移すと、綴りの判定が同じに働く。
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
        let mounts = FileSystem.volumes()

        #expect(ItemStatus.judgePath(link, mounts: mounts) == .absent)
        #expect(ItemStatus.judgePath(link, mounts: mounts, followsLink: false) == .present(link))
    }

    // MARK: - ファイルへの問い合わせの口(FileProbe)で、許可の外・応答しない場所を CI で作る

    /// 決まったパスにだけ `errno` を返し、ほかは本物の `stat` / `lstat` に任せる口。
    private static func probe(answering answers: [String: Int32]) -> ItemStatus.FileProbe {
        ItemStatus.FileProbe { path, followsLink in
            if let code = answers[path] { return code }
            return ItemStatus.FileProbe.live.errnoAt(path, followsLink)
        }
    }

    private static func judge(_ path: String, bookmark: Data? = nil, files: ItemStatus.FileProbe) -> ItemStatus {
        ItemStatus.judge(.init(recordedPath: path, bookmark: bookmark), volumes: .current(), files: files)
    }

    @Test("記録したパスが許可の外(EPERM・EACCES)なら noPermission ―― 「無い」にはしない")
    func aPathOutsideThePermissionIsNoPermission() throws {
        let temporary = try TemporaryDirectory("item-status-denied")
        let path = temporary.file("book.cbz").path
        #expect(Self.judge(path, files: Self.probe(answering: [path: EPERM])) == .noPermission)
        #expect(Self.judge(path, files: Self.probe(answering: [path: EACCES])) == .noPermission)
    }

    @Test("記録したパスが応答しない(EIO・ETIMEDOUT)なら notResponding")
    func aHungPathIsNotResponding() throws {
        let temporary = try TemporaryDirectory("item-status-hung")
        let path = temporary.file("book.cbz").path
        #expect(Self.judge(path, files: Self.probe(answering: [path: EIO])) == .notResponding)
        #expect(Self.judge(path, files: Self.probe(answering: [path: ETIMEDOUT])) == .notResponding)
    }

    @Test("ブックマークの先が無いと分かっていれば、記録したパスが許可の外でも absent")
    func aGoneBookmarkWinsOverNoPermission() throws {
        let temporary = try TemporaryDirectory("item-status-gone-denied")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        // ブックマークの先(在る)を「無い」と答え、記録したパス(同じ場所)を「許可の外」と答える口: 先の stat は 2 回(1 度だけ解き直す)、パスは 3 回目。
        let calls = Counter()
        let files = ItemStatus.FileProbe { _, _ in calls.next() < 2 ? ENOENT : EPERM }
        #expect(Self.judge(book.path, bookmark: data, files: files) == .absent)
    }

    @Test("ブックマークの先が許可の外なら、記録したパスで見る(在れば、ブックマークがあるので場所は確定しない)")
    func aDeniedBookmarkTargetFallsBackToThePath() throws {
        let temporary = try TemporaryDirectory("item-status-target-denied")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        let calls = Counter()
        // 1 回目(ブックマークの先)は EPERM、2 回目(記録したパス)は本物。
        let files = ItemStatus.FileProbe { path, follows in
            calls.next() == 0 ? EPERM : ItemStatus.FileProbe.live.errnoAt(path, follows)
        }
        #expect(Self.judge(book.path, bookmark: data, files: files)
            == .undetermined(somethingAtRecordedPath: URL(fileURLWithPath: book.path)))
    }

    @Test("ブックマークの先が応答しなければ notResponding(記録したパスは見ない)")
    func aHungBookmarkTargetIsNotResponding() throws {
        let temporary = try TemporaryDirectory("item-status-target-hung")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        let calls = Counter()
        let files = ItemStatus.FileProbe { _, _ in calls.next() == 0 ? EIO : 0 }
        #expect(Self.judge(book.path, bookmark: data, files: files) == .notResponding)
        #expect(calls.count == 1)
    }

    @Test("使えないブックマークで、記録したパスが応答しなければ notResponding、許可の外なら何も添えない")
    func anUnusableBookmarkWithAnUnreachablePath() throws {
        let temporary = try TemporaryDirectory("item-status-broken-hung")
        let path = temporary.file("book.cbz").path
        let broken = Data([0xFF, 0x00, 0x01])
        #expect(Self.judge(path, bookmark: broken, files: Self.probe(answering: [path: ETIMEDOUT])) == .notResponding)
        #expect(Self.judge(path, bookmark: broken, files: Self.probe(answering: [path: EPERM]))
            == .undetermined(somethingAtRecordedPath: nil))
    }

    @Test("ブックマークの先が許可の外で見えず、記録したパスにも無ければ noPermission ―― 「無い」にしない(2026-12-13 の見直し、L2)")
    func aDeniedBookmarkTargetWithNothingAtThePathIsNoPermission() throws {
        let temporary = try TemporaryDirectory("item-status-target-denied-gone")
        let book = temporary.file("book.cbz")
        try Data("a".utf8).write(to: book)
        let data = try Self.bookmark(book)
        let calls = Counter()
        // 1 回目(ブックマークの先)は EPERM、2 回目(記録したパス)は ENOENT ―― 動いた先を見られないだけ。
        let files = ItemStatus.FileProbe { _, _ in calls.next() == 0 ? EPERM : ENOENT }
        #expect(Self.judge(book.path, bookmark: data, files: files) == .noPermission)
    }

    @Test("記録に UUID があっても、ネットワークのボリュームの上ならマウントの一覧で繋がりを見る(2026-12-13 の見直し)")
    func aRemoteVolumeWithAUUIDIsJudgedByTheMountTable() {
        let share = "/Volumes/qooViewer-share-\(UUID().uuidString)"
        let mounts = VolumeTable(mounts: [
            .init(mountPoint: "/", mountedFrom: "/dev/disk3s1s1", fileSystemType: "apfs", isLocal: true, isHiddenFromBrowsing: false),
            .init(mountPoint: share, mountedFrom: "//user@nas._smb._tcp.local/share", fileSystemType: "smbfs",
                  isLocal: false, isHiddenFromBrowsing: false),
        ])
        // ローカルの UUID の一覧には共有の UUID は無い(共有は読まない)。
        let volumes = ItemStatus.Volumes(mounts: mounts, mountedVolumeUUIDs: [])
        let files = ItemStatus.FileProbe { _, _ in 0 }
        let status = ItemStatus.judge(
            .init(recordedPath: share + "/book.cbz", volumeUUID: "SHARE-UUID"), volumes: volumes, files: files)
        #expect(status == .present(URL(fileURLWithPath: share + "/book.cbz")))
        // 共有が付いていなければ繋がっていない(マウントの一覧だけで見る)。
        let unmounted = ItemStatus.judge(
            .init(recordedPath: "/Volumes/qooViewer-share-gone-\(UUID().uuidString)/book.cbz", volumeUUID: "SHARE-UUID"),
            volumes: volumes, files: files)
        #expect(unmounted == .volumeNotConnected)
    }

    @Test("使えないブックマークで、記録したボリュームが繋がっていなければ、記録したパスに触らない(2026-12-13 のレビューの M5)")
    func anUnusableBookmarkOnAnUnconnectedVolumeDoesNotTouchThePath() {
        let broken = Data([0xFF, 0x00, 0x01])
        let calls = Counter()
        let files = ItemStatus.FileProbe { _, _ in _ = calls.next(); return 0 }
        let onAbsentVolume = "/Volumes/qooViewer-not-mounted-\(UUID().uuidString)/book.cbz"
        #expect(Self.judge(onAbsentVolume, bookmark: broken, files: files) == .volumeNotConnected)
        // 名前は在って UUID だけが違うのは、別の Mac から移した記録のこともある ―― 外してあるとは言わない。
        let onAbsentUUID = ItemStatus.judge(
            .init(recordedPath: "/tmp/book.cbz", bookmark: broken, volumeUUID: "NOT-MOUNTED-\(UUID().uuidString)"),
            volumes: .current(), files: files)
        #expect(onAbsentUUID == .undetermined(somethingAtRecordedPath: nil))
        #expect(calls.count == 0)
    }

    @Test("ボリュームの UUID は要るときに 1 度だけ読み、写した Volumes はその値を使い回す(2026-12-13 のレビューの M4)")
    func volumeUUIDsAreReadOnceWhenNeeded() {
        let volumes = ItemStatus.Volumes.current()
        let copy = volumes
        let read = copy.mountedVolumeUUIDs
        #expect(volumes.mountedVolumeUUIDs == read)
        #expect(read == ItemStatus.Volumes.readLocalVolumeUUIDs(in: volumes.mounts))
        let given = ItemStatus.Volumes(mounts: volumes.mounts, mountedVolumeUUIDs: ["GIVEN"])
        #expect(given.mountedVolumeUUIDs == ["GIVEN"])
    }

    @Test("パスだけの判定も同じ口で 4 通りに分かれ、リンクをたどるかを口へ渡す")
    func pathJudgementThroughTheProbe() throws {
        let mounts = FileSystem.volumes()
        let temporary = try TemporaryDirectory("item-status-path-probe")
        let url = temporary.file("x")
        let seen = Recorder()
        func files(_ code: Int32) -> ItemStatus.FileProbe {
            ItemStatus.FileProbe { _, follows in seen.record(follows); return code }
        }
        #expect(ItemStatus.judgePath(url, mounts: mounts, files: files(0)) == .present(url))
        #expect(ItemStatus.judgePath(url, mounts: mounts, files: files(ENOTDIR)) == .absent)
        #expect(ItemStatus.judgePath(url, mounts: mounts, files: files(EACCES)) == .noPermission)
        #expect(ItemStatus.judgePath(url, mounts: mounts, followsLink: false, files: files(EIO)) == .notResponding)
        #expect(seen.values == [true, true, true, false])
    }

    // MARK: - フォルダの判定(judgeFolder。同期フォルダ・自動リネームの対象フォルダ・自動登録フォルダの欄が使う。2026-12-17)

    private static func judgeFolder(
        _ path: String, recordedVolume: String? = nil, hasAccess: Bool = true, bookmark: Data? = nil, followsLink: Bool = true,
        files: ItemStatus.FileProbe = .live
    ) -> ItemStatus {
        ItemStatus.judgeFolder(atPath: path, recordedVolume: recordedVolume, hasAccess: hasAccess, bookmark: bookmark,
                               followsLink: followsLink, volumes: .current(), files: files)
    }

    @Test("judgeFolder: ボリューム(同定まで)→ 許可 → そのパスにフォルダが在るか → ブックマーク の順で答える")
    func judgeFolderFollowsTheSharedOrder() throws {
        let temporary = try TemporaryDirectory("item-status-folder")
        let folder = try temporary.directory("shelf")
        let here = URL(filePath: folder.path, directoryHint: .isDirectory)
        let volume = try #require(FileSystem.volumes().volumeIdentifier(of: folder))

        // 1. 繋がっていない・記録したボリュームがその位置に無い(在っても見ない)。
        #expect(Self.judgeFolder("/Volumes/qooViewer-not-mounted-\(UUID().uuidString)/shelf") == .volumeNotConnected)
        #expect(Self.judgeFolder(folder.path, recordedVolume: "mount:another-volume") == .volumeNotConnected)
        // 2. 許可が無い(在っても見ない)。
        #expect(Self.judgeFolder(folder.path, recordedVolume: volume, hasAccess: false) == .noPermission)
        // 3. 在る。
        #expect(Self.judgeFolder(folder.path, recordedVolume: volume) == .present(here))
        // フォルダでないものは無い。フォルダへのリンクは、リンクを辿らなければフォルダでない。
        let file = temporary.file("file.cbz")
        try Data("a".utf8).write(to: file)
        #expect(Self.judgeFolder(file.path) == .absent)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(Self.judgeFolder(link.path) == .present(URL(filePath: link.path, directoryHint: .isDirectory)))
        #expect(Self.judgeFolder(link.path, followsLink: false) == .absent)
        // 4. 無い: ブックマークが無ければ問い合わせの答えのまま。
        let path = temporary.file("gone").path
        #expect(Self.judgeFolder(path) == .absent)
        #expect(Self.judgeFolder(path, files: Self.probe(answering: [path: EPERM])) == .noPermission)
        #expect(Self.judgeFolder(path, files: Self.probe(answering: [path: EIO])) == .notResponding)
    }

    @Test("judgeFolder: そのパスに無ければブックマークで見分ける(動いた先・ゴミ箱の中・消えた)")
    func judgeFolderAsksTheBookmarkWhenTheFolderIsGone() throws {
        let temporary = try TemporaryDirectory("item-status-folder-bookmark")
        let moved = try temporary.directory("moved")
        let movedData = try Self.bookmark(moved)
        let renamed = temporary.file("renamed")
        try FileManager.default.moveItem(at: moved, to: renamed)
        guard case .present(let found) = Self.judgeFolder(moved.path, bookmark: movedData) else {
            Issue.record("the moved folder was not found")
            return
        }
        #expect(found.lastPathComponent == "renamed")

        let trashed = try temporary.directory("trashed")
        let trashedData = try Self.bookmark(trashed)
        // 本物のゴミ箱には触らない。`.Trash` という名前のフォルダへ移すと、綴りの判定が同じに働く。
        let trash = try temporary.directory(".Trash")
        try FileManager.default.moveItem(at: trashed, to: trash.appendingPathComponent("trashed"))
        guard case .inTrash = Self.judgeFolder(trashed.path, bookmark: trashedData) else {
            Issue.record("not reported as in the Trash")
            return
        }

        let deleted = try temporary.directory("deleted")
        let deletedData = try Self.bookmark(deleted)
        try FileManager.default.removeItem(at: deleted)
        #expect(Self.judgeFolder(deleted.path, bookmark: deletedData) == .absent)
    }

    @Test("isOnRecordedVolume: 外付けの根の下だけ、根に今あるボリュームの同定が記録の UUID と同じときに true。記録のボリュームの同定は ItemFacts.mountVolume")
    func onRecordedVolume() throws {
        guard let volume = DisposableVolume.make(.apfs, "recorded-volume") else { return }
        let mounts = FileSystem.volumes()
        let book = volume.file("book").path
        let current = try #require(FileSystem.onCurrentThread { ItemFacts.mountVolume(of: volume.mountPoint, access: $0) })
        #expect(FileSystem.onCurrentThread { ItemFacts.mountVolume(of: URL(fileURLWithPath: book), access: $0) } == current)
        func onRecorded(_ path: String, _ recorded: Set<String>, _ seen: inout [String: String?]) -> Bool {
            FileSystem.onCurrentThread { ItemStatus.isOnRecordedVolume(path, recordedVolumeUUIDs: recorded, mounts: mounts, seen: &seen, access: $0) }
        }
        var seen: [String: String?] = [:]
        #expect(onRecorded(book, [current], &seen))
        #expect(!onRecorded(book, ["another-volume"], &seen))
        #expect(!onRecorded(book, [], &seen))
        // 根ごとに 1 回だけ読む。
        #expect(seen.count == 1)
        // 外付けの根の下でないパスは照らさない。
        #expect(onRecorded(NSTemporaryDirectory() + "book", [], &seen))
        // 繋がっていない名前の下は、同定が読めないので false。
        #expect(!onRecorded("/Volumes/not-mounted-\(UUID().uuidString)/book", [current], &seen))
    }
}

/// 口の閉包から数を数える(テストの中で同じスレッドから順に呼ばれる)。
private nonisolated final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}

private nonisolated final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []
    var values: [Bool] { lock.withLock { stored } }
    func record(_ value: Bool) { lock.withLock { stored.append(value) } }
}
