import Foundation
import Testing

@testable import qooViewer

/// 段 6(2026-12-18。計画 fs-commonization の表 6 の「段 6 の見直し」の行): 利用者の項目の部品(`Services/FileItems/`)と書庫の部品
/// (`Services/Archives/`)が使う窓口の口 ―― 移す・消す・写す・ロック・読み手の開き方・書き上げの確かめ ―― と、失敗の文の作り方(表 2 の 21)。
struct ItemChangesTests {
    private static func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test("失敗の文の理由は ItemProblem から: errno の文は今と同じで ENOTDIR だけ「見つからない」、Foundation の失敗も短い文になる(表 2 の 21)")
    func failureReasonComesFromItemProblem() {
        for code in [ENOENT, EACCES, EPERM, EEXIST, ENOSPC, EROFS, ENAMETOOLONG, ENOTEMPTY, EIO] {
            #expect(FileItems.failureReason(ItemProblem(errno: code)) == PosixFailure.reason(code), "\(code)")
        }
        #expect(FileItems.failureReason(ItemProblem(errno: ENOTDIR)) == PosixFailure.reason(ENOENT))
        // 完全に削除・ゴミ箱・フォルダの読み取り・展開は Foundation の失敗を受け取る経路。OS の長い文ではなく、errno と同じ短い文。
        let missing = CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/nowhere"])
        #expect(PosixFailure.reason(ItemProblem(foundationError: missing)) == PosixFailure.reason(ENOENT))
        // 本物の Foundation の失敗は下に POSIX の errno を持つ(removeItem・trashItem・contentsOfDirectory の実測の形)。
        let denied = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/nowhere", NSUnderlyingErrorKey: POSIXError(.EACCES)])
        #expect(PosixFailure.reason(ItemProblem(foundationError: denied)) == PosixFailure.reason(EACCES))
        // 名前の無い失敗は OS の文のまま。
        #expect(PosixFailure.reason(ItemProblem.other(message: "odd")) == "odd")
        // 操作の失敗へ写す: 項目の名前を添えた posixFailure、期限と運ぶ間の変化は今の専用の文。
        let item = URL(filePath: "/tmp/a.txt")
        #expect(FileItems.failure(ItemProblem.exists, item: item) as? FileOperationError == .posixFailure(item: item, errnoCode: EEXIST))
        #expect(FileItems.failure(ItemProblem.changedWhileCopying, item: item) as? FileOperationError == .sourceChangedDuringOperation(item))
        #expect(FileItems.failure(ItemProblem.timedOut(seconds: 3), item: item) as? FileOperationError == .timedOut(seconds: 3))
        #expect(ItemProblem(errno: EXDEV) == .crossesVolumes)
    }

    @Test("ロックは項目そのものへ掛け外しし、リンクの先には触らない。同じ状態なら何もしない")
    func setInfoLockAndPermissions() throws {
        let temporary = try TemporaryDirectory("item-changes-lock")
        let file = temporary.file("a.txt")
        try Data("a".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try FileSystem.onCurrentThread { access in
            try access.setInfo(file, ItemInfoChange(locked: true))
            let answer1 = FileItems.isLocked(file, access: access)
            #expect(answer1)
            try access.setInfo(file, ItemInfoChange(locked: true))
            let answer2 = FileItems.isLocked(file, access: access)
            #expect(answer2)
            // リンクのロックを外しても、先のロックは残る。
            try access.setInfo(link, ItemInfoChange(locked: false))
            let answer3 = FileItems.isLocked(file, access: access)
            #expect(answer3)
            try access.setInfo(file, ItemInfoChange(locked: false))
            let answer4 = FileItems.isLocked(file, access: access)
            #expect(!answer4)
        }
    }

    @Test("読み手は followingLinks: false でリンクを開かず、readsOnce ならネットワーク扱いのボリュームでも一時の写しを作らずに読む")
    func readsOnceWithoutFollowingLinks() throws {
        let temporary = try TemporaryDirectory("item-changes-read")
        let file = temporary.file("a.bin")
        try Data("abcd".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: ItemProblem.self) { try FileSystem.openForReading(link, followingLinks: false, readsOnce: true) }
        #expect(try FileSystem.openForReading(link).size == 4)

        NetworkVolumeReading.treatAsRemoteForTesting(temporary.url)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(temporary.url) }
        let staged = try FileSystem.openForReading(file)
        let once = try FileSystem.openForReading(file, followingLinks: false, readsOnce: true)
        func first(_ reader: ReadableFile) -> String {
            var bytes = [UInt8](repeating: 0, count: 4)
            let count = bytes.withUnsafeMutableBytes { reader.read(at: 0, into: $0) }
            return String(decoding: bytes.prefix(max(count, 0)), as: UTF8.self)
        }
        #expect(first(staged) == "abcd")
        #expect(first(once) == "abcd")
        // 同じ大きさのまま書き換える。写しから読む読み手は前のバイト列、素の読みは今のバイト列。
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data("wxyz".utf8))
        try handle.close()
        #expect(first(staged) == "abcd", "見立てたネットワークのボリュームでは写しから読む(比べの基準)")
        #expect(first(once) == "wxyz")
    }

    @Test("移すの置き換え方: .never は既にある宛先で .exists、.overwriting は大文字小文字だけの改名、.replaceItem は置き換え、別のボリュームへは .crossesVolumes")
    func moveReplacingModes() throws {
        let temporary = try TemporaryDirectory("item-changes-move")
        let source = temporary.file("a.txt")
        let other = temporary.file("b.txt")
        try Data("a".utf8).write(to: source)
        try Data("b".utf8).write(to: other)
        try FileSystem.onCurrentThread { access in
            #expect(throws: ItemProblem.exists) { try access.move(source, to: other, replacing: .never) }
            #expect(Self.text(other) == "b")
            let renamed = temporary.file("A.txt")
            try access.move(source, to: renamed, replacing: .overwriting)
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.url.path).sorted() == ["A.txt", "b.txt"])
            try access.move(renamed, to: other, replacing: .replaceItem(keepingAttributes: true))
            #expect(Self.text(other) == "a")
        }
        guard let volume = DisposableVolume.make(.apfs, "item-changes-move") else { return }
        _ = FileSystem.onCurrentThread { access in
            #expect(throws: ItemProblem.crossesVolumes) {
                try access.move(other, to: volume.file("b.txt"), replacing: .never)
            }
        }
        #expect(Self.text(other) == "a")
    }

    @Test("消す範囲: .fileOnly はフォルダを、.emptyFolderOnly は空でないフォルダを消さない。無い項目は成功")
    func removeScopes() throws {
        let temporary = try TemporaryDirectory("item-changes-remove")
        let folder = try temporary.directory("full")
        let file = folder.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        let empty = try temporary.directory("empty")
        try FileSystem.onCurrentThread { access in
            #expect(throws: ItemProblem.self) { try access.remove(folder, .fileOnly) }
            #expect(throws: ItemProblem.inUse) { try access.remove(folder, .emptyFolderOnly) }
            let answer5 = access.exists(file, followingLinks: false)
            #expect(answer5)
            try access.remove(empty, .emptyFolderOnly)
            let answer6 = access.exists(empty, followingLinks: false)
            #expect(!answer6)
            try access.remove(file, .fileOnly)
            try access.remove(file, .fileOnly)
            try access.remove(folder, .recursively)
            try access.remove(folder, .recursively)
            let answer7 = access.exists(folder, followingLinks: false)
            #expect(!answer7)
        }
    }

    @Test("消す試みは一過性の失敗だけ 3 回まで試し直す。中止した後の片付けでも試し直す")
    func removeRetriesTransientFailures() {
        func run(_ answers: [Int32]) -> (tries: Int, problem: ItemProblem?) {
            var tries = 0
            do throws(ItemProblem) {
                try FileSystem.retryingTransientRemoval {
                    defer { tries += 1 }
                    guard tries < answers.count else { return nil }
                    let code = answers[tries]
                    return (ItemProblem(errno: code), code == EPERM || code == EBUSY)
                }
                return (tries, nil)
            } catch {
                return (tries, error)
            }
        }
        #expect(run([EPERM, EBUSY]) == (3, nil))
        #expect(run([EPERM, EPERM, EPERM, EPERM]) == (4, .notPermitted))
        #expect(run([ENOTEMPTY]) == (1, .inUse))
        #expect(run([EACCES]) == (1, .notPermitted))
        let cancellation = Cancellation()
        cancellation.request()
        #expect(Cancellation.withScope(cancellation) { run([EPERM, EBUSY]) } == (3, nil))
        #expect(FileSystem.isTransientRemovalFailure(POSIXError(.EPERM)))
        #expect(!FileSystem.isTransientRemovalFailure(POSIXError(.EACCES)))
    }

    @Test("写す間に元が変わったら .changedWhileCopying を投げ、宛先を残さない")
    func copyItemReportsChangedWhileCopying() throws {
        let temporary = try TemporaryDirectory("item-changes-copy")
        let source = temporary.file("a.bin")
        try Data(count: 4 * 1024 * 1024).write(to: source)
        let destination = temporary.file("b.bin")
        var wrote = false
        FileSystem.onCurrentThread { access in
            let pending = PendingItem(target: destination)
            #expect(throws: ItemProblem.changedWhileCopying) {
                _ = try FileCopyEngine.copy(from: source, to: pending, allowsCloning: false) { _ in
                    guard !wrote else { return }
                    wrote = true
                    let handle = try? FileHandle(forWritingTo: source)
                    try? handle?.seek(toOffset: 3 * 1024 * 1024)
                    try? handle?.write(contentsOf: Data([0xAB]))
                    try? handle?.close()
                }
            }
            pending.discard(using: access)
            let answer8 = access.exists(destination, followingLinks: false)
            #expect(!answer8)
        }
        #expect(wrote)
    }

    @Test("書き上げの確かめ(synchronize)はリンクを辿らず、無い項目は .notFound")
    func synchronizeFlushesWrittenZip() throws {
        let temporary = try TemporaryDirectory("item-changes-sync")
        let book = try temporary.directory("Book")
        try Data("qooViewer".utf8).write(to: book.appendingPathComponent("note.txt"))
        let sources = try ZipCompressor.collect([book])
        let zip = try ZipCompressor.compress(sources, into: temporary.url, baseName: "Book", fileExtension: "zip",
                                                           tracker: ProgressTracker(sink: nil, load: PlaceLoad(folder: temporary.url, bytes: 9), totalItems: 1))
        let link = temporary.file("link.zip")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zip)
        try FileSystem.onCurrentThread { access in
            try access.synchronize(zip)
            #expect(throws: ItemProblem.self) { try access.synchronize(link) }
            #expect(throws: ItemProblem.notFound) { try access.synchronize(temporary.file("missing.zip")) }
        }
    }

    @Test("書庫の部品は窓口の読み手で読む: 固めた zip を同じ部品の読み手で開くと、入れた項目が並ぶ")
    func archivePartReadsThroughWindow() throws {
        let temporary = try TemporaryDirectory("item-changes-archive")
        let book = try temporary.directory("Book")
        try Data("one".utf8).write(to: book.appendingPathComponent("01.txt"))
        try Data("two".utf8).write(to: book.appendingPathComponent("02.txt"))
        let sources = try ZipCompressor.collect([book])
        let zip = try ZipCompressor.compress(sources, into: temporary.url, baseName: "Book", fileExtension: "zip",
                                                           tracker: ProgressTracker(sink: nil, load: PlaceLoad(folder: temporary.url, bytes: 6), totalItems: 2))
        let entries = try makeArchiveReader(kind: .zip, url: zip).entriesInArchiveOrder()
        #expect(entries.map(\.path) == ["Book/", "Book/01.txt", "Book/02.txt"])
        let file = try FileSystem.openForReading(zip, followingLinks: false, readsOnce: true)
        #expect(ZipCompressor.endOfCentralDirectoryIsPresent(in: file))
    }
}
