import Foundation
import Testing

@testable import qooViewer

/// ファイル操作エンジン(Services/FileOperations/FileOperationService.swift)のうち、起動ボリュームの一時フォルダで
/// 確かめられること。別ボリュームが要るものは FileOperationVolumeTests。
///
/// ゴミ箱は本物に触れない(`FileOperationEnvironment.pseudoTrash`)。
struct FileOperationServiceTests {
    private let temporary: TemporaryDirectory
    private let trash: URL
    private let service: FileOperationService

    init() throws {
        temporary = try TemporaryDirectory("file-ops")
        trash = try temporary.directory("PseudoTrash")
        service = FileOperationService(environment: .pseudoTrash(at: trash))
    }

    private func write(_ text: String, to relativePath: String) throws -> URL {
        let url = temporary.file(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func inode(_ url: URL) -> UInt64? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    // MARK: - 新規フォルダ・名前の変更

    @Test("新規フォルダは既にあれば失敗する(黙って何も起きないにしない)")
    func createDirectoryRefusesAnExistingName() async throws {
        let url = temporary.file("New")
        try await service.createDirectory(at: url)
        #expect(FileManager.default.fileExists(atPath: url.path))
        await #expect(throws: FileOperationError.alreadyExists(url)) { try await service.createDirectory(at: url) }
    }

    @Test("/ を含む名前で入れ子のフォルダを作らない")
    func createDirectoryRefusesASlash() async throws {
        let root = try temporary.directory("slash-root")
        await #expect(throws: FileOperationError.self) {
            try await service.createDirectory(at: root.appendingPathComponent("a/b"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test("/ を含む名前への変更は、別フォルダへの移動にならず断られる")
    func renameRefusesASlash() async throws {
        let file = try write("x", to: "rename-slash/orig.txt")
        let sub = try temporary.directory("rename-slash/sub")
        await #expect(throws: FileOperationError.self) { _ = try await service.rename(file, to: "sub/new.txt") }
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: sub.path).isEmpty)
    }

    @Test("大文字小文字だけの名前の変更ができる(自分自身を衝突とみなさない)")
    func caseOnlyRenameSucceeds() async throws {
        let file = try write("x", to: "case/comic.cbz")
        let receipt = try await service.rename(file, to: "Comic.cbz")
        #expect(receipt.renamed.lastPathComponent == "Comic.cbz")
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["Comic.cbz"])
    }

    /// 2026-10-04 のレビューの R3-4 で「自分自身への改名」の畳み方を `folding(.caseInsensitive)` にそろえたときの見張り。直す前
    /// (`lowercased()` で排他の改名へ回していた形)でも APFS は通すので、直す前でも通る ―― 結果が変わらないことを押さえる。
    @Test("APFS が同じ名前として扱う ß → ss の名前の変更もできる(2026-10-04 のレビューの R3-4)")
    func sharpSToDoubleSRenameSucceeds() async throws {
        let file = try write("x", to: "case-sharp-s/straße.txt")
        let receipt = try await service.rename(file, to: "strasse.txt")
        #expect(receipt.renamed.lastPathComponent == "strasse.txt")
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["strasse.txt"])
    }

    @Test("別の項目がある名前へは変更しない(上書きしない)")
    func renameRefusesToOverwrite() async throws {
        let a = try write("a", to: "rename-collide/a.txt")
        let b = try write("b", to: "rename-collide/b.txt")
        await #expect(throws: FileOperationError.alreadyExists(b)) { _ = try await service.rename(a, to: "b.txt") }
        #expect(try read(b) == "b")
        #expect(try read(a) == "a")
    }

    @Test("ハードリンクの兄弟の名前へは変更しない(同じ実体でも自分自身ではない。rename(2) の何もしない成功を「変えた」と報告しない)")
    func renameRefusesTheNameOfAHardLinkSibling() async throws {
        let a = try write("same", to: "rename-hardlink/a.txt")
        let b = temporary.file("rename-hardlink/b.txt")
        #expect(link(a.path, b.path) == 0)
        await #expect(throws: FileOperationError.alreadyExists(b)) { _ = try await service.rename(a, to: "b.txt") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: a.deletingLastPathComponent().path).sorted() == ["a.txt", "b.txt"])
        #expect(FileOperationService.namesDifferOnlyInCaseOrNormalization("comic.cbz", "Comic.CBZ"))
        #expect(FileOperationService.namesDifferOnlyInCaseOrNormalization("\u{304B}\u{3099}.txt", "\u{304C}.txt"), "NFD と NFC")
        #expect(!FileOperationService.namesDifferOnlyInCaseOrNormalization("a.txt", "b.txt"))
        // APFS(大文字小文字を区別しない)が同じ名前として扱うもの。パスの照合の鍵と同じ畳み方(2026-10-04 のレビューの R3-4)。
        #expect(FileOperationService.namesDifferOnlyInCaseOrNormalization("straße.txt", "STRASSE.txt"))
    }

    // MARK: - 移動・コピー

    @Test("運ぶ直前の実体の確認: 期待した実体でなくなった項目は運ばず、残りは続けて運ぶ")
    func moveSkipsItemsReplacedSinceTheExpectedIdentity() async throws {
        // 4 回目の監査: 取り消しは元のフォルダごとにまとめて運ぶので、始める前の確認の後に置き換わった項目を運んでいた。
        let first = try write("first", to: "expected/src/a.txt")
        let replaced = try write("original", to: "expected/src/b.txt")
        let third = try write("third", to: "expected/src/c.txt")
        let destination = try temporary.directory("expected/dst")
        var expected: [URL: FileIdentity] = [:]
        for url in [first, replaced, third] { expected[url] = FileIdentity.of(url) }
        // 確かめた後に、同じ名前の別の項目へ置き換わった。
        try FileManager.default.removeItem(at: replaced)
        _ = try write("someone else's", to: "expected/src/b.txt")

        let outcome = try await service.move(
            [first, replaced, third], to: destination, options: .init(conflictPolicy: .keepBoth, expectedIdentities: expected)
        )
        #expect(outcome.receipts.map(\.source) == [first])
        #expect(outcome.failures.map(\.url) == [replaced])
        #expect(outcome.unprocessed == [third])
        #expect(try read(replaced) == "someone else's", "置き換わった項目は元の場所に残る")
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("b.txt").path))
    }

    @Test("同じボリュームの移動はバイトを運ばない(iノードが変わらない)")
    func sameVolumeMoveKeepsTheInode() async throws {
        let file = try write("payload", to: "move-src/book.cbz")
        let destination = try temporary.directory("move-dst")
        let before = inode(file)
        let outcome = try await service.move([file], to: destination, options: .init(conflictPolicy: .ask))
        let moved = destination.appendingPathComponent("book.cbz")
        #expect(outcome.isCompleteSuccess)
        #expect(outcome.receipts == [
            TransferReceipt(source: file, destination: moved, replacedItemInTrash: nil, identity: FileIdentity.of(moved))
        ])
        #expect(outcome.receipts.first?.identity?.inode == before)
        #expect(inode(moved) == before)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("ロックされた項目の移動は、許しが無ければ触らずに「ロックされています」。許せば運んだ先でもロックされている")
    func movingLockedItems() async throws {
        let file = try write("x", to: "locked-move/a.txt")
        let destination = try temporary.directory("locked-move-dst")
        FileOperationService.setLocked(file, true)
        await #expect(throws: FileOperationError.itemLocked(file)) {
            _ = try await service.move([file], to: destination, options: .init(conflictPolicy: .ask))
        }
        #expect(FileOperationService.isLocked(file))

        let outcome = try await service.move([file], to: destination, options: .init(conflictPolicy: .ask, unlockingLocked: true))
        let moved = destination.appendingPathComponent("a.txt")
        #expect(outcome.isCompleteSuccess)
        #expect(FileOperationService.isLocked(moved))
    }

    @Test("同じボリュームの移動では、フォルダの中のロックは邪魔をしない(尋ねない)")
    func lockedChildrenDoNotBlockSameVolumeMoves() async throws {
        let folder = try temporary.directory("locked-inside")
        let inner = folder.appendingPathComponent("inner.txt")
        try Data("x".utf8).write(to: inner)
        FileOperationService.setLocked(inner, true)
        let destination = try temporary.directory("locked-inside-dst")
        #expect(!FileOperationService.movingIsBlockedByLock(folder, to: destination, mounts: FileSystem.volumes()))
        let outcome = try await service.move([folder], to: destination, options: .init(conflictPolicy: .ask))
        #expect(outcome.isCompleteSuccess)
        #expect(FileOperationService.isLocked(destination.appendingPathComponent("locked-inside/inner.txt")))
    }

    @Test("ロックされた項目の名前の変更は、許しが無ければ「ロックされています」。許せば新しい名前でもロックされている")
    func renamingLockedItems() async throws {
        let file = try write("x", to: "locked-rename/a.txt")
        FileOperationService.setLocked(file, true)
        await #expect(throws: FileOperationError.itemLocked(file)) { _ = try await service.rename(file, to: "b.txt") }
        let receipt = try await service.rename(file, to: "b.txt", unlockingLocked: true)
        #expect(FileOperationService.isLocked(receipt.renamed))
        #expect(receipt.identity == FileIdentity.of(receipt.renamed))
    }

    @Test("POSIX の権限で書けない元のフォルダは「戻せる」扱い(尋ねても移動そのものが断られる)")
    func posixUnwritableFolderIsNotAskedAbout() throws {
        let folder = try temporary.directory("posix-readonly")
        let file = folder.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        chmod(folder.path, 0o555)
        defer { chmod(folder.path, 0o755) }
        #expect(!FileBrowserOperations.posixModeAllowsWrite(folder))
        #expect(FileBrowserOperations.canPutBack(file))
        #expect(FileBrowserOperations.posixModeAllowsWrite(temporary.url))
    }

    @Test("同じ APFS ボリュームのコピーはクローンで、1 バイトも書かない")
    func sameVolumeCopyClones() throws {
        let source = temporary.file("clone-src.bin")
        try Data(count: 4 * 1024 * 1024).write(to: source)
        let destination = temporary.file("clone-dst.bin")
        var reported: Int64 = 0
        let outcome = try FileCopyEngine.copy(from: source, to: destination) { reported += $0 }
        #expect(outcome == .completed(bytes: 0))
        #expect(reported == 0)
        #expect(FileManager.default.contentsEqual(atPath: source.path, andPath: destination.path))
    }

    @Test("コピーは既にある宛先を上書きしない(COPYFILE_EXCL を自分で付けている)")
    func copyEngineRefusesToOverwrite() throws {
        let source = try write("new", to: "excl/src.txt")
        let destination = try write("healthy", to: "excl/dst.txt")
        #expect(throws: FileOperationError.self) {
            _ = try FileCopyEngine.copy(from: source, to: destination, allowsCloning: false) { _ in }
        }
        #expect(try read(destination) == "healthy")
    }

    @Test("縮退経路(lstat + rename)も既にある宛先を上書きしない")
    func degradedRenameRefusesToOverwrite() throws {
        let source = try write("new", to: "degraded/src.txt")
        let destination = try write("healthy", to: "degraded/dst.txt")
        #expect(FileOperationService.renameCheckingDestinationFirst(from: source, to: destination) == EEXIST)
        #expect(try read(destination) == "healthy")
        let free = temporary.file("degraded/free.txt")
        #expect(FileOperationService.renameCheckingDestinationFirst(from: source, to: free) == 0)
        #expect(try read(free) == "new")
    }

    @Test("フォルダをそれ自身の中へは運ばない(1 つも作らない)")
    func refusesToCopyAFolderIntoItself() async throws {
        let folder = try temporary.directory("self/A")
        let inside = try temporary.directory("self/A/sub")
        _ = try write("x", to: "self/A/f.txt")
        await #expect(throws: FileOperationError.destinationInsideSource(source: folder, destination: inside)) {
            _ = try await service.copy([folder], to: inside, options: .init(conflictPolicy: .keepBoth))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: inside.path).isEmpty)
        // 名前が前方一致するだけの隣のフォルダへは運べる。
        let sibling = try temporary.directory("self/A2")
        let outcome = try await service.move([folder], to: sibling, options: .init(conflictPolicy: .ask))
        #expect(outcome.receipts.count == 1)
    }

    @Test("出来上がるパスが上限を超えるなら書き始める前に断る")
    func refusesWhenThePathWouldBeTooLong() async throws {
        var deep = try temporary.directory("deep")
        while FileOperationPreflight.resultingPathBytes(destination: deep, relativePath: "") < 900 {
            deep = deep.appendingPathComponent(String(repeating: "d", count: 60), isDirectory: true)
        }
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let source = try write("x", to: String(repeating: "n", count: 200))
        await #expect(throws: FileOperationError.self) {
            _ = try await service.copy([source], to: deep, options: .init(conflictPolicy: .keepBoth))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: deep.path).isEmpty)
    }

    @Test("SMB の名前の上限は NFC に直したバイト数で比べる(分解済みの名前でも、Finder が入れる名前は断らない)")
    func smbNameLimitCountsTheComposedForm() throws {
        let mounts = VolumeTable(mounts: [
            .init(mountPoint: "/", mountedFrom: "/dev/x", fileSystemType: "apfs", isLocal: true, isHiddenFromBrowsing: false),
            .init(mountPoint: "/Volumes/Share", mountedFrom: "//server/share", fileSystemType: "smbfs", isLocal: false, isHiddenFromBrowsing: false),
        ])
        let share = URL(filePath: "/Volumes/Share", directoryHint: .isDirectory)
        // 濁点付きのカナは NFC で 3 バイト、NFD で 6 バイト。
        let fits = (String(repeating: "ガ", count: 80) + ".cbz").decomposedStringWithCanonicalMapping
        #expect(fits.utf8.count > 255)
        #expect(FileOperationPreflight.nameBytesAtDestination(fits) == 244)
        try FileOperationPreflight.checkNameFits(fits, at: share, mounts: mounts)

        let tooLong = (String(repeating: "ガ", count: 85) + ".cbz").decomposedStringWithCanonicalMapping
        #expect(throws: FileOperationError.nameTooLongForDestination(name: tooLong, lengthBytes: 259, limitBytes: 255)) {
            try FileOperationPreflight.checkNameFits(tooLong, at: share, mounts: mounts)
        }
        // 上限を持たない宛先では見ない。
        try FileOperationPreflight.checkNameFits(tooLong, at: URL(filePath: "/Users", directoryHint: .isDirectory), mounts: mounts)
    }

    // MARK: - 衝突

    @Test("尋ねる相手がいないまま衝突したら、何も書かずに失敗する")
    func askWithoutResolverThrows() async throws {
        let source = try write("new", to: "ask/src/a.txt")
        _ = try write("old", to: "ask/dst/a.txt")
        let destination = temporary.file("ask/dst")
        await #expect(throws: FileOperationError.conflictResolutionRequired(destination: destination.appendingPathComponent("a.txt"))) {
            _ = try await service.copy([source], to: destination, options: .init(conflictPolicy: .ask))
        }
        #expect(try read(destination.appendingPathComponent("a.txt")) == "old")
    }

    @Test("両方残すは name 2.ext で置く")
    func keepBothPutsAsNumberedName() async throws {
        let source = try write("new", to: "keep/src/a.txt")
        _ = try write("old", to: "keep/dst/a.txt")
        let destination = temporary.file("keep/dst")
        let outcome = try await service.copy([source], to: destination, options: .init(conflictPolicy: .keepBoth))
        #expect(outcome.receipts.first?.destination.lastPathComponent == "a 2.txt")
        #expect(try read(destination.appendingPathComponent("a.txt")) == "old")
        #expect(try read(destination.appendingPathComponent("a 2.txt")) == "new")
    }

    @Test("置き換えるは、置き換えた元をゴミ箱へ送り、受領書にその場所を残す")
    func replaceSendsTheReplacedItemToTheTrash() async throws {
        let source = try write("new", to: "replace/src/a.txt")
        _ = try write("old", to: "replace/dst/a.txt")
        let destination = temporary.file("replace/dst")
        let outcome = try await service.copy([source], to: destination, options: .init(conflictPolicy: .replace))
        let receipt = try #require(outcome.receipts.first)
        #expect(try read(destination.appendingPathComponent("a.txt")) == "new")
        let replaced = try #require(receipt.replacedItemInTrash)
        #expect(replaced.lastPathComponent == "a.txt", "ゴミ箱には元の名前で入る")
        #expect(try read(replaced) == "old")
        // 退避用の隠しフォルダは残らない。
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["a.txt"])
    }

    @Test("置き換えるで、置き換えた元をゴミ箱へ送れなければ消さずに隠れた退避として残し、記録も残して失敗として伝える")
    func replaceKeepsTheReplacedItemWhenTheTrashFails() async throws {
        let source = try write("new", to: "replace-trash-fails/src/a.txt")
        _ = try write("old", to: "replace-trash-fails/dst/a.txt")
        let destination = temporary.file("replace-trash-fails/dst")
        var environment = FileOperationEnvironment.pseudoTrash(at: trash)
        environment.trashItemSynchronously = { _ in nil }
        let failingTrash = FileOperationService(environment: environment)

        let outcome = try await failingTrash.copy([source], to: destination, options: .init(conflictPolicy: .replace))

        #expect(try read(destination.appendingPathComponent("a.txt")) == "new")
        let receipt = try #require(outcome.receipts.first)
        #expect(receipt.replacedItemInTrash == nil)
        #expect(outcome.failures.compactMap(\.url) == [source], "書けたが片付けられなかったことを伝える")
        // 元の項目は同じフォルダの隠しフォルダの中に、元の名前のまま残っている。
        let holders = try FileManager.default.contentsOfDirectory(atPath: destination.path)
            .filter { $0.hasPrefix(FileOperationService.replaceHolderPrefix) }
        let holder = try #require(holders.first)
        #expect(holders.count == 1)
        #expect(try read(destination.appendingPathComponent(holder).appendingPathComponent("a.txt")) == "old")
        #expect(outcome.failures.first?.reason.contains(holder) == true)
        // 記録も残す(次の起動の復旧が知らせる)。
        #expect(environment.replaceJournal.pendingBackupCount() == 1)
    }

    @Test("書きかけの片付けは、写った保護(0555・0000 のフォルダ、ロック、追記のみ)を外して木ごと消す。リンクの先には触らない")
    func partialWriteCleanupLiftsCopiedProtection() throws {
        // 2 回目の監査の実測: copyfile が写し終えたフォルダに権限を掛け、ロックも写すので、以前の片付け(素の removeItem)は
        // EACCES / EPERM で途中までしか消せず、宛先の名前のまま書きかけが残った。
        let root = try temporary.directory("partial-protected/Book")
        let readOnly = try temporary.directory("partial-protected/Book/ro")
        let closed = try temporary.directory("partial-protected/Book/closed")
        let lockedFolder = try temporary.directory("partial-protected/Book/locked")
        let lockedFile = try write("x", to: "partial-protected/Book/ro/locked.jpg")
        let appendOnly = try write("y", to: "partial-protected/Book/closed/log.txt")
        _ = try write("z", to: "partial-protected/Book/locked/z.jpg")
        let outside = try write("keep", to: "partial-protected/outside.txt")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
        #expect(FileOperationService.setLocked(outside, true))
        defer { FileOperationService.setLocked(outside, false) }
        #expect(FileOperationService.setLocked(lockedFile, true))
        #expect(chflags(appendOnly.path, UInt32(UF_APPEND)) == 0)
        #expect(FileOperationService.setLocked(lockedFolder, true))
        #expect(chmod(readOnly.path, 0o555) == 0)
        #expect(chmod(closed.path, 0o000) == 0)

        FileOperationService.removePartialWrite(at: root)

        #expect(!FileOperationService.itemExists(at: root))
        #expect(FileOperationService.isLocked(outside), "リンクの先のロックは外さない")
        #expect(try read(outside) == "keep")
    }

    @Test("1 回の移動に同じ名前の項目が 2 つあると、2 つ目は先に置いた 1 つ目を置き換えずに name 2 で置く(尋ねもしない)")
    func sameNamedItemsInOneTransferNeverReplaceEachOther() async throws {
        // 2 回目の監査: 以前は 2 件目の衝突の相手(この操作で置いたばかりの 1 件目)を「置き換える」で退避し、ゴミ箱の無い宛先では
        // 移動してきた唯一の実体を消していた。「すべてに適用」の置き換えでも、衝突の確認の答えでも同じ。
        let first = try write("first", to: "same-name/one/a.txt")
        let second = try write("second", to: "same-name/two/a.txt")
        let other = try write("new", to: "same-name/src/b.txt")
        _ = try write("old", to: "same-name/dst/b.txt")
        let destination = temporary.file("same-name/dst")
        let asked = AskCounter()
        let options = FileOperationOptions(conflictPolicy: .ask, conflictResolver: { _ in
            asked.count += 1
            return ConflictDecision(.replace, applyToRemaining: true)
        })

        let outcome = try await service.move([other, first, second], to: destination, options: options)

        #expect(asked.count == 1, "本物の衝突(b.txt)でだけ尋ねる")
        #expect(outcome.isCompleteSuccess)
        #expect(outcome.receipts.map(\.destination.lastPathComponent) == ["b.txt", "a.txt", "a 2.txt"])
        #expect(try read(destination.appendingPathComponent("a.txt")) == "first")
        #expect(try read(destination.appendingPathComponent("a 2.txt")) == "second")
        #expect(outcome.receipts.compactMap(\.replacedItemInTrash).count == 1, "ゴミ箱へ行ったのは元からあった b.txt だけ")
    }

    @Test("尋ねた答えを「以降すべてに適用」すれば、もう尋ねない")
    func applyToRemainingAsksOnce() async throws {
        let names = ["a.txt", "b.txt", "c.txt"]
        let sources = try names.map { try write("new", to: "blanket/src/\($0)") }
        for name in names { _ = try write("old", to: "blanket/dst/\(name)") }
        let asked = AskCounter()
        let options = FileOperationOptions(conflictPolicy: .ask, conflictResolver: { _ in
            asked.count += 1
            return ConflictDecision(.skip, applyToRemaining: true)
        })
        let outcome = try await service.copy(sources, to: temporary.file("blanket/dst"), options: options)
        #expect(asked.count == 1)
        #expect(outcome.skipped == sources)
        #expect(outcome.receipts.isEmpty)
    }

    @Test("途中で失敗しても、動いた分の受領書と手つかずの項目を返す")
    func partialFailureKeepsReceipts() async throws {
        let a = try write("a", to: "partial/src/a.txt")
        let b = try write("b", to: "partial/src/b.txt")
        let c = try write("c", to: "partial/src/c.txt")
        _ = try write("old", to: "partial/dst/b.txt")
        let destination = temporary.file("partial/dst")
        // b で衝突し、尋ねる相手がいないので止まる。
        let outcome = try await service.move([a, b, c], to: destination, options: .init(conflictPolicy: .ask))
        #expect(outcome.receipts.map(\.source) == [a])
        #expect(outcome.failures.map(\.url) == [b])
        #expect(outcome.unprocessed == [c])
        #expect(!outcome.isCompleteSuccess)
        #expect(FileManager.default.fileExists(atPath: c.path))
    }

    @Test("自分のフォルダへの移動は何もしない")
    func movingIntoTheSameFolderIsANoOp() async throws {
        let file = try write("x", to: "same/a.txt")
        let outcome = try await service.move([file], to: file.deletingLastPathComponent(), options: .init(conflictPolicy: .ask))
        #expect(outcome.receipts.isEmpty)
        #expect(outcome.skipped == [file])
        #expect(FileManager.default.fileExists(atPath: file.path))
        // 「両方残す」でも改名しない。コピーなら複製になる。
        let keepBoth = try await service.move([file], to: file.deletingLastPathComponent(), options: .init(conflictPolicy: .keepBoth))
        #expect(keepBoth.receipts.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["a.txt"])
        let duplicate = try await service.copy([file], to: file.deletingLastPathComponent(), options: .init(conflictPolicy: .keepBoth))
        #expect(duplicate.receipts.first?.destination.lastPathComponent == "a 2.txt")
    }

    // MARK: - 実コピーの進捗・中止(クローンを禁じて、別ボリュームと同じ経路を通す)

    @Test("実コピーは進捗を報告し、最後は全バイトに届く")
    func realCopyReportsProgress() async throws {
        let copying = FileOperationService(environment: .pseudoTrash(at: trash), allowsCloning: false)
        let source = temporary.file("progress/big.bin")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 8 * 1024 * 1024).write(to: source)
        let destination = try temporary.directory("progress/dst")
        let reports = ProgressLog()
        let options = FileOperationOptions(conflictPolicy: .keepBoth, progress: ProgressSink { reports.append($0) })
        let outcome = try await copying.copy([source], to: destination, options: options)
        #expect(outcome.isCompleteSuccess)
        let last = try #require(reports.values.last)
        #expect(last.completedItems == 1)
        let total: Int64 = 8 * 1024 * 1024
        #expect(last.totalBytes == total)
        #expect(reports.values.contains { $0.completedBytes > 0 && $0.completedBytes < total }, "最中の報告が 1 度は届く")
        #expect(last.completedBytes == total)
    }

    @Test("置き換えの最中に中止すると、書きかけを消して元を戻す(両方残る側に倒れる)")
    func cancellingAReplaceRestoresTheOriginal() async throws {
        let copying = FileOperationService(environment: .pseudoTrash(at: trash), allowsCloning: false)
        let source = temporary.file("cancel/src/big.bin")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 32 * 1024 * 1024).write(to: source)
        let original = try write("healthy", to: "cancel/dst/big.bin")
        let cancellation = Cancellation()
        // 最初のバイトが届いたら中止する(ProgressTracker は項目の最初のバイトを間引かない)。
        let options = FileOperationOptions(
            conflictPolicy: .replace,
            progress: ProgressSink { if $0.completedBytes > 0 { cancellation.request() } },
            cancellation: cancellation
        )
        let outcome = try await copying.copy([source], to: original.deletingLastPathComponent(), options: options)
        #expect(outcome.wasCancelled)
        #expect(outcome.receipts.isEmpty)
        #expect(try read(original) == "healthy")
        #expect(try FileManager.default.contentsOfDirectory(atPath: original.deletingLastPathComponent().path) == ["big.bin"])
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test("写している間に、抜き取りの窓の外だけが同じ大きさのまま書き換わっても、元の変化として断り、宛先に何も残さない")
    func changeOutsideTheSampledWindowsIsDetected() async throws {
        // 2 回目の監査 7: 以前は大きさと inode が同じなら先頭・中央・末尾の 64KB × 3 窓だけを比べ、窓の外の書き込みを見逃した。
        let copying = FileOperationService(environment: .pseudoTrash(at: trash), allowsCloning: false)
        let source = temporary.file("window/src/image.dmg")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 16 * 1024 * 1024).write(to: source)
        let destination = try temporary.directory("window/dst")
        let wrote = AskCounter()
        let options = FileOperationOptions(conflictPolicy: .ask, progress: ProgressSink { progress in
            guard progress.completedBytes > 0, wrote.count == 0 else { return }
            wrote.count = 1
            // 先頭から 3MB の位置(どの窓にも入らない)を書き換える。大きさは変わらない。
            if let handle = try? FileHandle(forWritingTo: source) {
                try? handle.seek(toOffset: 3 * 1024 * 1024)
                try? handle.write(contentsOf: Data([0xAB]))
                try? handle.close()
            }
        })

        await #expect(throws: FileOperationError.sourceChangedDuringOperation(source)) {
            _ = try await copying.copy([source], to: destination, options: options)
        }
        #expect(wrote.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty, "一時名も残さない")
    }

    @Test("衝突を確かめてから写し終えるまでに宛先に同じ名前のフォルダが現れても、その中へ混ぜず、そのフォルダを消さない")
    func folderAppearingAtTheDestinationDuringACopyIsNeverMergedOrRemoved() async throws {
        // 2 回目の監査 8(a): copyfile の EXCL は既存のフォルダの中へ合流して書くので、以前は他人のフォルダに写しが混ざり、
        // 後の片付けがそのフォルダごと消していた。
        let copying = FileOperationService(environment: .pseudoTrash(at: trash), allowsCloning: false)
        let folder = try temporary.directory("race/src/Book")
        try Data(count: 4 * 1024 * 1024).write(to: folder.appendingPathComponent("01.jpg"))
        let destination = try temporary.directory("race/dst")
        let theirs = destination.appendingPathComponent("Book")
        let options = FileOperationOptions(conflictPolicy: .ask, progress: ProgressSink { progress in
            guard progress.completedBytes > 0, !FileOperationService.itemExists(at: theirs) else { return }
            try? FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: false)
            try? Data("theirs".utf8).write(to: theirs.appendingPathComponent("theirs.txt"))
        })

        await #expect(throws: FileOperationError.alreadyExists(theirs)) {
            _ = try await copying.copy([folder], to: destination, options: options)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: theirs.path) == ["theirs.txt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["Book"], "一時名も残さない")
    }

    @Test("置き換えの途中で宛先の名前に他人の項目が現れたら、それを消さずに、置き換えられるはずだった元を隠れた退避として残す")
    func replaceNeverRemovesAnItemThatAppearedAtTheTarget() async throws {
        // 2 回目の監査 8(b): 以前は元を戻す前に宛先の名前にあるものを書きかけとみなして消していた。
        let environment = FileOperationEnvironment.pseudoTrash(at: trash)
        let copying = FileOperationService(environment: environment, allowsCloning: false)
        let source = temporary.file("race-replace/src/Book.cbz")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 4 * 1024 * 1024).write(to: source)
        let target = try write("old", to: "race-replace/dst/Book.cbz")
        let options = FileOperationOptions(conflictPolicy: .replace, progress: ProgressSink { progress in
            guard progress.completedBytes > 0, !FileOperationService.itemExists(at: target) else { return }
            try? Data("theirs".utf8).write(to: target)
        })

        await #expect(throws: FileOperationError.self) {
            _ = try await copying.copy([source], to: target.deletingLastPathComponent(), options: options)
        }
        #expect(try read(target) == "theirs")
        let holders = try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
            .filter { $0.hasPrefix(FileOperationService.replaceHolderPrefix) }
        let holder = try #require(holders.first)
        #expect(try read(target.deletingLastPathComponent().appendingPathComponent("\(holder)/Book.cbz")) == "old")
        #expect(environment.replaceJournal.pendingBackupCount() == 1, "記録も残して次の起動で知らせる")
        try FileManager.default.removeItem(at: target.deletingLastPathComponent().appendingPathComponent(holder))
    }

    @Test("ロック・追記のみのフラグが付いた項目そのものもコピーでき、写しにもフラグが残る(一時名から置く rename が断られない)")
    func copiesItemsWhoseOwnFlagsBlockRename() async throws {
        let lockedFile = try write("locked", to: "flags/src/locked.txt")
        let lockedFolder = try temporary.directory("flags/src/LockedFolder")
        _ = try write("x", to: "flags/src/LockedFolder/x.txt")
        let appendOnly = try write("append", to: "flags/src/append.txt")
        #expect(FileOperationService.setLocked(lockedFile, true))
        #expect(FileOperationService.setLocked(lockedFolder, true))
        #expect(chflags(appendOnly.path, UInt32(UF_APPEND)) == 0)
        let copying = FileOperationService(environment: .pseudoTrash(at: trash), allowsCloning: false)
        var created: [URL] = []
        defer {
            for url in [lockedFile, lockedFolder, appendOnly] + created { _ = lchflags(url.path, 0) }
        }

        for (label, engine) in [("clone", service), ("copy", copying)] {
            let destination = try temporary.directory("flags/\(label)")
            let outcome = try await engine.copy([lockedFile, lockedFolder, appendOnly], to: destination, options: .init(conflictPolicy: .ask))
            created += outcome.receipts.map(\.destination)
            #expect(outcome.isCompleteSuccess, "\(label)")
            #expect(FileOperationService.isLocked(destination.appendingPathComponent("locked.txt")))
            #expect(FileOperationService.isLocked(destination.appendingPathComponent("LockedFolder")))
            var info = stat()
            #expect(lstat(destination.appendingPathComponent("append.txt").path, &info) == 0 && info.st_flags & UInt32(UF_APPEND) != 0)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted() == ["LockedFolder", "append.txt", "locked.txt"])
        }
    }

    @Test("別ボリュームへ写した元のフォルダは、写した先にもある項目だけを消す(写した後に元へ現れた項目とその親は残し、失敗として伝える)")
    func removingATransferredSourceKeepsItemsThatWereNotCopied() throws {
        // 2 回目の監査 7: 以前は removeItem で木ごと消したので、写し終えてから消し終えるまでに元へ作られた項目も消えた。
        let source = try temporary.directory("transferred/src/Series")
        _ = try write("1", to: "transferred/src/Series/01.cbz")
        _ = try write("2", to: "transferred/src/Series/extra/02.cbz")
        _ = try write("3", to: "transferred/src/Series/done/03.cbz")
        let copy = try temporary.directory("transferred/dst/Series")
        _ = try write("1", to: "transferred/dst/Series/01.cbz")
        _ = try write("2", to: "transferred/dst/Series/extra/02.cbz")
        _ = try write("3", to: "transferred/dst/Series/done/03.cbz")
        // 写した後に元へ現れた項目。
        let arrived = try write("new", to: "transferred/src/Series/extra/arrived.part")

        #expect(throws: (any Error).self) { try FileOperationService.removeTransferredSource(source, copiedTo: copy) }

        // どこまで消してから止まるかは列挙の順しだい。確かめるのは「現れた項目と、それを含むフォルダが残る」こと。
        #expect(try read(arrived) == "new")
        #expect(!FileOperationService.itemExists(at: source.appendingPathComponent("extra/02.cbz")), "同じフォルダの写した項目は消えている")
        #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("extra/02.cbz").path), "写した側には触らない")

        // 余計なものが無ければ全部消える。
        try FileManager.default.removeItem(at: arrived)
        try FileOperationService.removeTransferredSource(source, copiedTo: copy)
        #expect(!FileOperationService.itemExists(at: source))
    }

    @Test("別ボリュームへ写した元の `._` ファイルも消し、空でないフォルダには rmdir を呼ばない")
    func removingATransferredSourceIncludesAppleDoubleNames() throws {
        // 3 回目の監査 1: FileManager.contentsOfDirectory は `._*` を返さないので、以前は `._` だけが残ったフォルダへ rmdir を呼んでいた。
        let source = try temporary.directory("appledouble/src/Series")
        _ = try write("1", to: "appledouble/src/Series/01.jpg")
        _ = try write("meta", to: "appledouble/src/Series/._orphan")
        _ = try write("meta", to: "appledouble/src/Series/inner/._only")
        let copy = try temporary.directory("appledouble/dst/Series")
        _ = try write("1", to: "appledouble/dst/Series/01.jpg")
        _ = try write("meta", to: "appledouble/dst/Series/._orphan")
        _ = try write("meta", to: "appledouble/dst/Series/inner/._only")
        #expect(try FileOperationService.directoryEntryNames(atPath: source.path).sorted() == ["._orphan", "01.jpg", "inner"])

        try FileOperationService.removeTransferredSource(source, copiedTo: copy)
        #expect(!FileOperationService.itemExists(at: source))

        // 写した先に無い `._` が残っていれば、rmdir の前に ENOTEMPTY で止まる。
        let second = try temporary.directory("appledouble/src2/Series")
        _ = try write("meta", to: "appledouble/src2/Series/._arrived")
        let secondCopy = try temporary.directory("appledouble/dst2/Series")
        #expect(throws: (any Error).self) { try FileOperationService.removeTransferredSource(second, copiedTo: secondCopy) }
        #expect(FileOperationService.itemExists(at: second.appendingPathComponent("._arrived")))
    }

    @Test("別ボリュームへ写し始めた後に変わった元のファイルは、元の削除で消さない")
    func removingATransferredSourceKeepsFilesChangedAfterTheCopyStarted() throws {
        // 3 回目の監査 5: 置く前の検証の後に保存・ダウンロードの完了で書き換わった元を消していた。
        let source = try temporary.directory("changed/src/Series")
        _ = try write("1", to: "changed/src/Series/01.cbz")
        let saved = try write("old", to: "changed/src/Series/02.cbz")
        let copy = try temporary.directory("changed/dst/Series")
        _ = try write("1", to: "changed/dst/Series/01.cbz")
        _ = try write("old", to: "changed/dst/Series/02.cbz")
        let started = FileOperationService.currentRealTime()
        Thread.sleep(forTimeInterval: 0.01)
        try Data("new version".utf8).write(to: saved)

        #expect(throws: (any Error).self) {
            try FileOperationService.removeTransferredSource(source, copiedTo: copy, changeCheck: .changedSince(started))
        }
        #expect(try read(saved) == "new version")

        // 1 ファイルだけを運んだときも同じ。
        let single = try write("x", to: "changed/single.cbz")
        let singleCopy = try write("x", to: "changed/dst/single.cbz")
        let before = FileOperationService.currentRealTime()
        Thread.sleep(forTimeInterval: 0.01)
        try Data("y".utf8).write(to: single)
        #expect(throws: (any Error).self) {
            try FileOperationService.removeTransferredSource(single, copiedTo: singleCopy, changeCheck: .changedSince(before))
        }
        #expect(FileOperationService.itemExists(at: single))
    }

    @Test("FAT・exFAT の元は時刻でなく写しと比べる: 未来の更新日時でも消し、日時を保つ上書きは残す")
    func removingATransferredSourceFromFATComparesWithTheCopy() throws {
        // 4 回目の監査 1(実測: FAT・exFAT の ctime は更新日時そのもので、touch -t で過去にも未来にも動く)。
        let fileManager = FileManager.default
        func setModificationDate(_ date: Date, of url: URL) throws {
            try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        let future = Date().addingTimeInterval(3 * 3600)
        let past = Date().addingTimeInterval(-3600)

        // 更新日時が未来のファイル(カメラの時計のずれ)。写しと同じなら消す。宛先の粒度(FAT32 の 2 秒切り捨て)のずれも許す。
        let source = try temporary.directory("fat/src/Card")
        let photo = try write("photo", to: "fat/src/Card/a.jpg")
        let truncated = try write("12345", to: "fat/src/Card/b.jpg")
        let copy = try temporary.directory("fat/dst/Card")
        let photoCopy = try write("photo", to: "fat/dst/Card/a.jpg")
        let truncatedCopy = try write("12345", to: "fat/dst/Card/b.jpg")
        try setModificationDate(future, of: photo)
        try setModificationDate(future, of: photoCopy)
        try setModificationDate(future.addingTimeInterval(1.5), of: truncated)
        try setModificationDate(future, of: truncatedCopy)
        try FileOperationService.removeTransferredSource(source, copiedTo: copy, changeCheck: .matchesCopy)
        #expect(!FileOperationService.itemExists(at: source))

        // 写した後に、更新日時を保つ書き込み(Finder のコピー・cp -p)で過去の日時の別の中身に上書きされた。
        let second = try temporary.directory("fat/src2/Card")
        let overwritten = try write("new!!", to: "fat/src2/Card/c.jpg")
        let secondCopy = try temporary.directory("fat/dst2/Card")
        let overwrittenCopy = try write("old!!", to: "fat/dst2/Card/c.jpg")
        try setModificationDate(Date(), of: overwrittenCopy)
        try setModificationDate(past, of: overwritten)
        #expect(throws: (any Error).self) {
            try FileOperationService.removeTransferredSource(second, copiedTo: secondCopy, changeCheck: .matchesCopy)
        }
        #expect(try read(overwritten) == "new!!")

        // 大きさが変わった 1 ファイル。
        let single = try write("longer", to: "fat/single.jpg")
        let singleCopy = try write("short", to: "fat/dst/single.jpg")
        try setModificationDate(past, of: single)
        try setModificationDate(past, of: singleCopy)
        #expect(throws: (any Error).self) {
            try FileOperationService.removeTransferredSource(single, copiedTo: singleCopy, changeCheck: .matchesCopy)
        }
        #expect(FileOperationService.itemExists(at: single))
    }

    @Test("元の変化の確かめ方はボリュームで決める: FAT・exFAT は写しと比べ、ほかのローカルは時刻、ネットワークは見ない")
    func sourceChangeCheckFollowsTheFileSystem() {
        func entry(_ mountPoint: String, _ type: String, local: Bool = true) -> VolumeTable.Mount {
            VolumeTable.Mount(mountPoint: mountPoint, mountedFrom: "/dev/x", fileSystemType: type, isLocal: local, isHiddenFromBrowsing: false)
        }
        let mounts = VolumeTable(mounts: [
            entry("/", "apfs"), entry("/Volumes/Card", "msdos"), entry("/Volumes/Stick", "exfat"),
            entry("/Volumes/Share", "smbfs", local: false),
        ])
        // パスはマウント先と名前を繋いで作る(実在しそうな絶対パスを書かない ―― check-private-terms.sh)。
        func check(_ mountPoint: String, _ name: String) -> FileOperationService.SourceChangeCheck {
            FileOperationService.sourceChangeCheck(for: URL(fileURLWithPath: mountPoint).appendingPathComponent(name), mounts: mounts)
        }
        guard case .matchesCopy = check("/Volumes/Card", "a.jpg"), case .matchesCopy = check("/Volumes/Stick", "a.cbz") else {
            Issue.record("FAT・exFAT が写しとの比較にならなかった")
            return
        }
        guard case .changedSince = check("/", "a.cbz") else {
            Issue.record("APFS が時刻との比較にならなかった")
            return
        }
        guard case .none = check("/Volumes/Share", "a.cbz") else {
            Issue.record("ネットワークの元を確かめようとした")
            return
        }
    }

    // MARK: - ゴミ箱・完全削除

    @Test("ゴミ箱へ送って戻す")
    func trashAndRestore() async throws {
        let file = try write("x", to: "trash/a.txt")
        let outcome = try await service.trash([file])
        let receipt = try #require(outcome.receipts.first)
        #expect(receipt.trashURL != nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let restored = await service.restoreFromTrash(outcome.receipts)
        #expect(restored.restored == [file])
        #expect(try read(file) == "x")
    }

    @Test("戻す場所に別の項目ができていたら上書きしない")
    func restoreDoesNotOverwrite() async throws {
        let file = try write("trashed", to: "restore-collide/a.txt")
        let outcome = try await service.trash([file])
        _ = try write("newer", to: "restore-collide/a.txt")
        let restored = await service.restoreFromTrash(outcome.receipts)
        #expect(restored.restored.isEmpty)
        #expect(restored.failures.count == 1)
        #expect(try read(file) == "newer")
    }

    @Test("ゴミ箱の中の同じ場所が別の項目に変わっていたら戻さない(ゴミ箱を空にした後で同じ名前を捨てた、2 回目の監査)")
    func restoreChecksTheIdentityInTheTrash() async throws {
        let file = try write("sent", to: "restore-identity/a.txt")
        let outcome = try await service.trash([file])
        let trashURL = try #require(outcome.receipts.first?.trashURL)
        try FileManager.default.removeItem(at: trashURL)
        try Data("stranger".utf8).write(to: trashURL)

        let restored = await service.restoreFromTrash(outcome.receipts)
        #expect(restored.restored.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try read(trashURL) == "stranger", "別の項目はゴミ箱に残す")
    }

    @Test("ゴミ箱の無い場所では送らずに断る")
    func trashRefusesWhereThereIsNoTrash() async throws {
        let noTrash = FileOperationService(environment: .pseudoTrash(at: trash, hasTrash: { _ in false }))
        let file = try write("x", to: "no-trash/a.txt")
        await #expect(throws: FileOperationError.trashUnavailable(file)) { _ = try await noTrash.trash([file]) }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test("完全削除は 1 件の失敗で止まらない")
    func deletePermanentlyContinuesPastFailures() async throws {
        let a = try write("a", to: "delete/a.txt")
        let missing = temporary.file("delete/missing.txt")
        let folder = try temporary.directory("delete/folder")
        _ = try write("x", to: "delete/folder/inner.txt")
        let outcome = await service.deletePermanently([a, missing, folder])
        #expect(outcome.deleted == [a, folder])
        #expect(outcome.failures.map(\.url) == [missing])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: - ロックされた項目

    @Test("ロックの判定と掛け外しはシンボリックリンクを辿らない")
    func lockingDoesNotFollowSymbolicLinks() throws {
        let file = try write("x", to: "lock-link/a.txt")
        let link = temporary.file("lock-link/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(FileOperationService.setLocked(file, true))
        #expect(FileOperationService.isLocked(file))
        #expect(!FileOperationService.isLocked(link))
        #expect(FileOperationService.lockedItems(atOrUnder: link).isEmpty)
        #expect(FileOperationService.setLocked(file, false))
        #expect(!FileOperationService.isLocked(file))
    }

    @Test("ロックされた項目は、許されなければゴミ箱へ送らず「ロックされています」の失敗にする")
    func trashLeavesLockedItemsUnlessAllowed() async throws {
        let locked = try write("locked", to: "trash-locked/locked.txt")
        let plain = try write("plain", to: "trash-locked/plain.txt")
        FileOperationService.setLocked(locked, true)

        let outcome = try await service.trash([locked, plain])
        #expect(outcome.receipts.map(\.originalURL) == [plain])
        #expect(outcome.failures.map(\.url) == [locked])
        #expect(outcome.failures.first?.reason == FileOperationError.itemLocked(locked).localizedDescription)
        #expect(FileOperationService.isLocked(locked))

        await #expect(throws: FileOperationError.itemLocked(locked)) { _ = try await service.trash([locked]) }
    }

    @Test("ロックを外して送ると、ゴミ箱の中でもロックされていて、戻すとロックも戻る")
    func trashUnlockingKeepsTheLockInTheTrash() async throws {
        let locked = try write("locked", to: "trash-unlock/locked.txt")
        FileOperationService.setLocked(locked, true)

        let outcome = try await service.trash([locked], unlockingLocked: true)
        let trashed = try #require(outcome.receipts.first?.trashURL)
        #expect(!FileManager.default.fileExists(atPath: locked.path))
        #expect(FileOperationService.isLocked(trashed))

        let restored = await service.restoreFromTrash(outcome.receipts)
        #expect(restored.restored == [locked])
        #expect(FileOperationService.isLocked(locked))
        #expect(try read(locked) == "locked")
    }

    @Test("中にロックされた項目があるフォルダは、許されなければ 1 つも消さない。許されれば全部消す")
    func deletePermanentlyWithLockedDescendants() async throws {
        let folder = try temporary.directory("delete-locked/folder")
        let first = try write("1", to: "delete-locked/folder/1.txt")
        let inner = try write("2", to: "delete-locked/folder/sub/2.txt")
        FileOperationService.setLocked(inner, true)

        let refused = await service.deletePermanently([folder])
        #expect(refused.deleted.isEmpty)
        #expect(refused.failures.first?.reason == FileOperationError.itemLocked(folder).localizedDescription)
        #expect(FileManager.default.fileExists(atPath: first.path), "触る前に断っていない(途中まで消えた)")
        #expect(FileOperationService.isLocked(inner))

        let allowed = await service.deletePermanently([folder], unlockingLocked: true)
        #expect(allowed.deleted == [folder])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: - 消せないものは消さない(2026-10-04 の監査 FBA-11)

    /// 実測(使い捨てボリューム): 書き込めない親の中のフォルダの「すぐに削除…」は、中身を全部消してから最後に親から外すところで
    /// 「アクセス権がありません」になり、フォルダだけが空で残った。
    @Test("親に書けない項目・中に書けないフォルダがある項目は、完全削除で 1 つも消さずに断る。書けるようになれば消せる")
    func deletePermanentlyRefusesWhatItCannotFinish() async throws {
        let parent = try temporary.directory("delete-readonly/RO")
        let child = parent.appendingPathComponent("child")
        let first = try write("1", to: "delete-readonly/RO/child/1.txt")
        let second = try write("2", to: "delete-readonly/RO/child/sub/2.txt")
        let sub = second.deletingLastPathComponent()
        chmod(parent.path, 0o555)
        defer {
            // 一時フォルダを片付けられるように。
            chmod(parent.path, 0o755)
            chmod(sub.path, 0o755)
        }

        let refused = await service.deletePermanently([child])
        #expect(refused.deleted.isEmpty)
        #expect(refused.failures.first?.reason
            == FileOperationError.removalNotPermitted(item: child, folder: parent).localizedDescription)
        #expect(FileManager.default.fileExists(atPath: first.path), "中身が消えた")
        #expect(FileManager.default.fileExists(atPath: second.path), "中身が消えた")

        // 親は書けるが、中のフォルダに書けない。
        chmod(parent.path, 0o755)
        chmod(sub.path, 0o555)
        let blocked = await service.deletePermanently([child])
        #expect(blocked.deleted.isEmpty)
        #expect(blocked.failures.first?.reason
            == FileOperationError.removalNotPermitted(item: child, folder: sub).localizedDescription)
        #expect(FileManager.default.fileExists(atPath: first.path), "中身が消えた")

        chmod(sub.path, 0o755)
        let allowed = await service.deletePermanently([child])
        #expect(allowed.deleted == [child])
        #expect(!FileManager.default.fileExists(atPath: child.path))
    }

    @Test("macOS が要るフォルダ: ホームとその標準のフォルダ・/Users など。中の項目・ほかの場所は当たらない。データ側の書き方も同じ")
    func protectedLocationsArePathsOnly() {
        // パスの文字列だけで答える(ホームの中には触らない)。
        let home = FileBrowserListing.realHomeDirectory()
        #expect(FileOperationService.isProtectedLocation(home))
        #expect(FileOperationService.isProtectedLocation(home.appendingPathComponent("Documents")))
        #expect(FileOperationService.isProtectedLocation(home.appendingPathComponent("Pictures/")))
        #expect(FileOperationService.isProtectedLocation(URL(fileURLWithPath: "/System/Volumes/Data" + home.path + "/Movies")))
        #expect(FileOperationService.isProtectedLocation(URL(fileURLWithPath: "/Users")))
        #expect(!FileOperationService.isProtectedLocation(home.appendingPathComponent("Documents/架空の棚")))
        #expect(!FileOperationService.isProtectedLocation(home.appendingPathComponent("架空の棚")))
        #expect(!FileOperationService.isProtectedLocation(temporary.url))
    }

    /// 2026-10-04 のレビュー R3-2。移動・名前の変更・ゴミ箱は断っていたのに、「置き換える」の相手だけは素通しだった。宛先は運ぶ元の綴りの
    /// まま届く(`movies` を写すと `~/movies`)ので、綴りの違いも畳んで当てる。**実際のホームには触らない**(判定はパスの文字列だけ ――
    /// エンジンを本物のホームで走らせて確かめることはしない。直し損ねていたら `~/Movies` を退避してしまう)。
    @Test("「置き換える」は macOS が要るフォルダを相手にしない。大文字小文字・データ側の書き方の違う綴りで届いても当てる")
    func replacingAProtectedLocationIsRefused() {
        let home = FileBrowserListing.realHomeDirectory()
        let movies = URL(fileURLWithPath: home.path + "/movies", isDirectory: true)
        #expect(FileOperationService.replaceRefusal(for: movies, protectedPaths: []) == .protectedLocation(movies))
        #expect(FileOperationService.isProtectedLocation(URL(fileURLWithPath: home.path.uppercased() + "/DOCUMENTS", isDirectory: true)))
        #expect(FileOperationService.isProtectedLocation(path: "/users"))
        #expect(FileOperationService.isProtectedLocation(path: "/System/Volumes/Data" + home.path + "/pictures/"))
        #expect(!FileOperationService.isProtectedLocation(path: home.path + "/movies/架空の棚"))
        let other = temporary.url.appendingPathComponent("movies")
        #expect(FileOperationService.replaceRefusal(for: other, protectedPaths: []) == nil)
    }

    /// 2026-10-04 のレビュー R3-1。照合の鍵は大文字小文字・NFC/NFD・データ側の書き方を畳む(文字列だけ)。実体での確かめは綴りが畳んで一致した
    /// ときだけ ―― 綴りどおりに当たれば触らずに真、畳んでも当たらなければ触らずに偽。
    @Test("開いている本との照合は綴りの違いを畳み、「置き換える」の守りは実体で確かめる")
    func openBookOverlapFoldsSpellingAndChecksTheItem() async throws {
        let shelf = try temporary.directory("Shelf")
        let book = shelf.appendingPathComponent("Caf\u{E9}.zip")
        try Data("b".utf8).write(to: book)
        let values = try shelf.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        try #require(values.volumeSupportsCaseSensitiveNames == false)
        let shelfPath = shelf.path
        let lower = URL(fileURLWithPath: shelfPath.replacingOccurrences(of: "/Shelf", with: "/shelf"), isDirectory: true)

        #expect(PlaceKey.Candidate(path: shelfPath) == PlaceKey.Candidate(path: lower.path + "/"))
        #expect(FileOperationService.overlaps(lower, anyOf: [book.path]))
        #expect(FileOperationService.overlaps(lower.appendingPathComponent("CAFE\u{301}.ZIP"), anyOf: [book.path]))
        #expect(!FileOperationService.overlaps(lower.appendingPathComponent("other.zip"), anyOf: [book.path]))

        let bookPath = book.path
        let (folder, same, inside, other) = await FileSystem.run { _ in
            (
                FileOperationService.replacedItemOverlaps(lower, anyOf: [bookPath]),
                FileOperationService.replacedItemOverlaps(lower.appendingPathComponent("CAFE\u{301}.ZIP"), anyOf: [bookPath]),
                FileOperationService.replacedItemOverlaps(lower.appendingPathComponent("CAFE\u{301}.ZIP/x"), anyOf: [bookPath]),
                FileOperationService.replacedItemOverlaps(lower.appendingPathComponent("other.zip"), anyOf: [bookPath])
            )
        }
        #expect(folder, "開いている本を含むフォルダの綴り違いを見逃した")
        #expect(same, "開いている本そのものの綴り違いを見逃した")
        #expect(inside, "開いている本の中の綴り違いを見逃した")
        #expect(!other)
    }

    /// 2026-10-05 の監査 A1-2。本は実在のパスで開いていて、ファイルブラウザはリンクを経たフォルダに居る。
    @Test("「置き換える」の守りは、親のシンボリックリンクを経た綴りでも開いている本を見つける。項目そのもののリンクは本ではない")
    func openBookOverlapResolvesSymlinkedParents() async throws {
        let shelf = try temporary.directory("RealShelf")
        let book = shelf.appendingPathComponent("book.zip")
        try Data("b".utf8).write(to: book)
        let link = temporary.url.appendingPathComponent("LinkedShelf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shelf)
        let linkToBook = shelf.appendingPathComponent("alias.zip")
        try FileManager.default.createSymbolicLink(at: linkToBook, withDestinationURL: book)

        let bookPath = book.path
        let linkedBook = link.appendingPathComponent("book.zip")
        let (viaLink, folderViaLink, theLinkItself, other) = await FileSystem.run { _ in
            (
                FileOperationService.replacedItemOverlaps(linkedBook, anyOf: [bookPath]),
                // 開いている本の側がリンクの綴りでも同じ。
                FileOperationService.replacedItemOverlaps(shelf, anyOf: [linkedBook.path]),
                FileOperationService.replacedItemOverlaps(linkToBook, anyOf: [bookPath]),
                FileOperationService.replacedItemOverlaps(link.appendingPathComponent("other.zip"), anyOf: [bookPath])
            )
        }
        #expect(viaLink, "リンクを経た綴りの開いている本を見逃した")
        #expect(folderViaLink, "リンクを経た綴りで開いた本を含むフォルダを見逃した")
        #expect(!theLinkItself, "置き換えで消えるのはリンクで、本ではない")
        #expect(!other)
    }

    @Test("消せないフォルダの下調べは、フォルダの中のファイルを積まずに見つける(2026-10-05 の監査 A1-4)")
    func unremovableFolderSearchSkipsFiles() throws {
        let root = try temporary.directory("tree")
        for index in 0..<50 { try Data().write(to: root.appendingPathComponent("f\(index).jpg")) }
        let inner = root.appendingPathComponent("inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let entries = try FileOperationService.directoryEntries(atPath: root.path)
        #expect(entries.filter { $0.type == UInt8(DT_DIR) }.map(\.name) == ["inner"])
        #expect(FileOperationService.firstUnremovableFolder(under: root) == nil)
        chmod(inner.path, 0o555)
        defer { chmod(inner.path, 0o755) }
        #expect(FileOperationService.firstUnremovableFolder(under: root)?.path == inner.path)
    }

    @Test("起動ボリュームにはゴミ箱がある")
    func bootVolumeHasATrash() async {
        let url = temporary.url
        let hasTrash = await FileSystem.run { _ in TrashAvailability.hasTrash(for: url) }
        #expect(hasTrash)
    }
}

/// 元が運ぶ間に変わったかの規則(MoveVerification)。時間に依存しない形で直に確かめる。
struct MoveVerificationTests {
    @Test("大きさが変わったら変わった、日時だけなら中身で決める")
    func modificationRules() throws {
        let temporary = try TemporaryDirectory("move-verification")
        let source = temporary.file("src.bin")
        let destination = temporary.file("dst.bin")
        let content = Data((0..<200_000).map { UInt8($0 % 251) })
        try content.write(to: source)
        try content.write(to: destination)
        let before = MoveVerification.stamp(of: source)

        // 何も変わらない。
        #expect(!MoveVerification.sourceWasModified(before: before, source: source, destination: destination, trustsModificationDate: true))

        // 日時だけ変わった(SMB が書き込み直後に差し替えるのと同じ形)。ネットワークの元なら中身で決めるので変わっていない。
        // ローカルの元なら日時の違いを信じる(窓の外だけが書き換わったのと見分けられないため。2 回目の監査 7)。
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: source.path)
        #expect(!MoveVerification.sourceWasModified(before: before, source: source, destination: destination, trustsModificationDate: false))
        #expect(MoveVerification.sourceWasModified(before: before, source: source, destination: destination, trustsModificationDate: true))

        // 同じ大きさで中身が入れ替わった。
        var changed = content
        changed[100_000] ^= 0xFF
        try changed.write(to: source)
        #expect(MoveVerification.sourceWasModified(before: before, source: source, destination: destination, trustsModificationDate: false))

        // 書き足された。
        try (content + Data([1, 2, 3])).write(to: source)
        #expect(MoveVerification.sourceWasModified(before: before, source: source, destination: destination, trustsModificationDate: false))
    }
}

/// `@Sendable` なクロージャから数えるための箱(テストの中だけで使う)。
nonisolated final class AskCounter: @unchecked Sendable {
    var count = 0
}

nonisolated final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [FileOperationProgress] = []

    func append(_ value: FileOperationProgress) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [FileOperationProgress] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
