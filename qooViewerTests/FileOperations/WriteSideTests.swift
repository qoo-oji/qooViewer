import Foundation
import Synchronization
import Testing

@testable import qooViewer

/// 窓口の書く側の口(段 5、2026-12-18。計画 fs-commonization の表 6): 書く・開いて書く・作る・移す・写す・消す・情報を変える、
/// 一時の場所、書き上げたものを置く、利用者の項目の操作(写す・移す・ゴミ箱・名前の変更・エイリアス・問い合わせ)。
struct WriteSideTests {
    /// `FileItems` の知らせを受け取って並べる(テストの FileItems は既定では何にも繋がない)。
    private final class ChangeLog: Sendable {
        private let received = Mutex<[FileSystemChange]>([])
        var observer: @Sendable (FileSystemChange) -> Void { { change in self.received.withLock { $0.append(change) } } }
        var created: [URL] { received.withLock { $0.flatMap(\.created) } }
    }

    private static func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    // MARK: - 書く・開いて書く

    @Test("write は元の項目を書き終えるまで残し、書きかけを残さない(atomically)。一時の場所へも書ける")
    func writeAtomicallyLeavesNoPartialFile() throws {
        let temporary = try TemporaryDirectory("write-side-write")
        let file = temporary.file("rules.json")
        try Data("old".utf8).write(to: file)
        try FileSystem.onCurrentThread { access in
            try access.write(Data("new".utf8), to: .anyPlace(file))
            let scratch = try access.temporaryFile(.untilNextLaunch, extension: "json")
            try access.write(Data("scratch".utf8), to: .temporary(scratch))
            #expect(Self.text(scratch.url) == "scratch")
            scratch.discard(using: access)
            #expect(!FileManager.default.fileExists(atPath: scratch.url.path))
        }
        #expect(Self.text(file) == "new")
        #expect(Self.names(in: temporary.url) == ["rules.json"], "書きかけが残った")
    }

    @Test("openForWriting: createNew は在れば断る・replace は切り詰める・update は中身を残して位置へ書く")
    func openForWritingModes() throws {
        let temporary = try TemporaryDirectory("write-side-open")
        let file = temporary.file("page.pdf")
        try FileSystem.onCurrentThread { access in
            let created = try access.openForWriting(.anyPlace(file), .createNew)
            try created.write(Data("abcdef".utf8))
            try created.close()
            #expect(throws: POSIXError.self) { try access.openForWriting(.anyPlace(file), .createNew) }

            let updating = try access.openForWriting(.anyPlace(file), .update)
            try updating.write(Data("XY".utf8), at: 2)
            #expect(try updating.length() == 6)
            #expect(try updating.read(at: 0, count: 6) == Data("abXYef".utf8))
            try updating.truncate(at: 4)
            try updating.close()
            #expect(Self.text(file) == "abXY")

            let replacing = try access.openForWriting(.anyPlace(file), .replace)
            try replacing.write(Data("z".utf8))
            try replacing.close()
            #expect(Self.text(file) == "z")
        }
    }

    @Test("createFolder: 既定は途中も作り在っても断らない。failsIfExists は在れば断り、intermediate: false は親が無ければ断る")
    func createFolderIntermediate() throws {
        let temporary = try TemporaryDirectory("write-side-folder")
        let deep = temporary.file("a/b/c")
        try FileSystem.onCurrentThread { access in
            try access.createFolder(deep)
            try access.createFolder(deep)
            #expect(throws: (any Error).self) { try access.createFolder(deep, failsIfExists: true) }
            #expect(throws: (any Error).self) { try access.createFolder(temporary.file("x/y"), intermediate: false) }
        }
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: deep.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(!FileManager.default.fileExists(atPath: temporary.file("x").path))
    }

    // MARK: - 移す・写す・消す

    /// 移す口を `folder` の中で確かめる(起動ボリューム・使い捨ての APFS・exFAT)。
    private static func checkMove(in folder: URL) throws {
        let a = folder.appendingPathComponent("a.txt")
        let b = folder.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        try FileSystem.onCurrentThread { access in
            #expect(throws: (any Error).self) { try access.move(a, to: b) }
            #expect(text(a) == "a" && text(b) == "b", "置き換えないはずの移動で中身が変わった")
            try access.move(a, to: folder.appendingPathComponent("c.txt"))
        }
        #expect(names(in: folder) == ["b.txt", "c.txt"])
        #expect(text(folder.appendingPathComponent("c.txt")) == "a")
    }

    @Test("move: 宛先が在れば置き換えずに断る(どのファイルシステムでも)。無ければ移す")
    func moveNeverReplacesOnEveryFileSystem() throws {
        let temporary = try TemporaryDirectory("write-side-move")
        try Self.checkMove(in: temporary.url)
        for kind in [DisposableVolume.Kind.apfs, .exfat] {
            guard let volume = DisposableVolume.make(kind, "write-side-move") else { continue }
            try Self.checkMove(in: volume.url)
            withExtendedLifetime(volume) {}
        }
    }

    @Test("copy: ファイルもフォルダも中身ごと写し、宛先が在れば断る(文書の窓口の控えの写し方)")
    func copyMatchesFileCopyEngine() throws {
        let temporary = try TemporaryDirectory("write-side-copy")
        let folder = try temporary.directory("folder")
        try Data("x".utf8).write(to: folder.appendingPathComponent("x.txt"))
        try FileSystem.onCurrentThread { access in
            try access.copy(folder, to: temporary.file("copied"))
            #expect(throws: (any Error).self) { try access.copy(folder, to: temporary.file("copied")) }
        }
        #expect(Self.text(temporary.file("copied/x.txt")) == "x")
        #expect(Self.text(folder.appendingPathComponent("x.txt")) == "x")
    }

    @Test("remove: ファイルもフォルダも中身ごと消す")
    func removeRecursively() throws {
        let temporary = try TemporaryDirectory("write-side-remove")
        let full = try temporary.directory("full")
        try Data("x".utf8).write(to: full.appendingPathComponent("x.txt"))
        let file = temporary.file("file.txt")
        try Data("x".utf8).write(to: file)
        try FileSystem.onCurrentThread { access in
            try access.remove(file)
            try access.remove(full)
            #expect(throws: (any Error).self) { try access.remove(file) }
        }
        #expect(Self.names(in: temporary.url).isEmpty)
    }

    // MARK: - 情報を変える・拡張属性

    @Test("Finder のタグの書き込みの失敗の理由は、窓口の失敗の意味の代表の errno の文(表 2 の 20。依頼者 2026-12-18「A」)")
    func tagWriteFailureReasonUsesRepresentativeErrno() {
        #expect(ItemProblem.notPermitted.representativeErrno == EACCES)
        #expect(ItemProblem.inUse.representativeErrno == EBUSY)
        #expect(ItemProblem.notFound.representativeErrno == ENOENT)
        #expect(ItemProblem.noSpace.representativeErrno == ENOSPC)
        #expect(ItemProblem.ioError.representativeErrno == EIO)
        #expect(ItemProblem.other(message: "x").representativeErrno == EIO)
    }

    @Test("setInfo: 更新日時と、空のタグ(タグを外す)を書ける")
    func setInfoDateAndTags() throws {
        let temporary = try TemporaryDirectory("write-side-info")
        let file = temporary.file("book.cbz")
        try Data("x".utf8).write(to: file)
        try (file as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        try FileSystem.onCurrentThread { access in
            try access.setInfo(file, ItemInfoChange(modified: date, finderTagNames: []))
        }
        var info = stat()
        #expect(lstat(file.path, &info) == 0)
        #expect(info.st_mtimespec.tv_sec == 1_000_000_000)
        let tags = try file.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []  // qoo-allow: COD-278 書いた結果を確かめるテスト
        #expect(tags.isEmpty)
    }

    // MARK: - 一時の場所

    @Test("temporaryFile: untilNextLaunch はこの起動の場所、forPlacing は書ける宛先の隣の隠し名。手放すと窓口が消す")
    func temporaryFileKinds() async throws {
        let temporary = try TemporaryDirectory("write-side-temporary")
        let destination = temporary.file("covers.zip")
        let (sessionURL, placingURL) = try FileSystem.onCurrentThread { access in
            let session = try access.temporaryFile(.untilNextLaunch, extension: "cbz")
            let placing = try access.temporaryFile(.forPlacing(at: destination), extension: "zip")
            try access.write(Data("x".utf8), to: .temporary(session))
            try access.write(Data("x".utf8), to: .temporary(placing))
            return (session.url, placing.url)
        }
        #expect(FileSystem.isTemporaryItem(sessionURL))
        #expect(sessionURL.deletingLastPathComponent().path == TemporaryFileStore.sessionDirectory.path)
        #expect(placingURL.deletingLastPathComponent().path == temporary.url.path)
        #expect(placingURL.lastPathComponent.hasPrefix(TemporaryFileStore.placingPrefix))
        // 持ち主(閉包の中の値)はもう居ない。消すのは窓口の裏の仕事。
        #expect(await eventually { !FileManager.default.fileExists(atPath: sessionURL.path) })
        #expect(await eventually { !FileManager.default.fileExists(atPath: placingURL.path) })
    }

    @Test("起動時の片付け: 生きていないプロセスの場所と前の版の書庫を消し、自分の場所とほかの項目は残す")
    func prepareAtLaunchSweepsStaleSessions() throws {
        let temporary = try TemporaryDirectory("write-side-sweep")
        let dead = try temporary.directory("qooViewer-0")
        try Data("x".utf8).write(to: dead.appendingPathComponent("a.cbz"))
        _ = try temporary.directory("qooViewer-\(ProcessInfo.processInfo.processIdentifier)")
        try Data("x".utf8).write(to: temporary.file("\(UUID().uuidString).cbz"))
        try Data("x".utf8).write(to: temporary.file("other.txt"))
        TemporaryFileStore.removeStaleSessionDirectories(in: temporary.url)
        #expect(Self.names(in: temporary.url) == ["other.txt", "qooViewer-\(ProcessInfo.processInfo.processIdentifier)"])
    }

    @Test("temporaryUsage: この起動の写し・入れ子の書庫と、前の起動の残りを分けて数える")
    func temporaryUsageCountsSessionAndStale() throws {
        let temporary = try TemporaryDirectory("write-side-usage")
        let session = try temporary.directory("qooViewer-\(ProcessInfo.processInfo.processIdentifier)")
        try Data(count: 4096).write(to: session.appendingPathComponent("a.\(TemporaryFileStore.stagedFileExtension)"))
        try Data(count: 4096).write(to: session.appendingPathComponent("b.cbz"))
        try Data(count: 4096).write(to: session.appendingPathComponent("c.rar"))
        let dead = try temporary.directory("qooViewer-0")
        try Data(count: 4096).write(to: dead.appendingPathComponent("d.cbz"))
        let usage = try #require(FileSystem.onCurrentThread { $0.temporaryUsage(root: temporary.url, session: session) })
        #expect(usage.stagedFileCount == 1)
        #expect(usage.nestedFileCount == 2)
        #expect(usage.staleEntryCount == 1)
        #expect(usage.stagedBytes > 0 && usage.nestedBytes > 0 && usage.staleBytes > 0)
    }

    // MARK: - 書き上げたものを置く

    @Test("place: 同じ名前を置き換え、書きかけの隠し名を残さない")
    func placeReplacesExisting() async throws {
        let temporary = try TemporaryDirectory("write-side-place")
        let destination = temporary.file("export.json")
        try Data("old".utf8).write(to: destination)
        try await FileItems().place(Data("new".utf8), at: destination)
        #expect(Self.text(destination) == "new")
        #expect(Self.names(in: temporary.url) == ["export.json"])
    }

    private static func isHidden(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(UF_HIDDEN) != 0
    }

    /// 一時名に付いた「隠し」の印は SMB のサーバーが付ける。手元のボリュームでは付かないので、書き上げた一時の項目へ自分で付けて真似る。
    @Test("place: 一時名に付いた「隠し」の印を残さない(新しく置く・置き換える)。利用者が隠していた項目は隠したまま", arguments: [
        (existing: false, hidden: false), (existing: true, hidden: false), (existing: true, hidden: true),
    ])
    func placeClearsHiddenFlag(existing: Bool, hidden: Bool) async throws {
        let temporary = try TemporaryDirectory("write-side-place-hidden")
        let destination = temporary.file("book.cbz")
        if existing { try Data("old".utf8).write(to: destination) }
        if hidden { #expect(lchflags(destination.path, UInt32(UF_HIDDEN)) == 0) }
        let finished = try await FileSystem.run { access in
            let file = try access.temporaryFile(.forPlacing(at: destination), extension: "cbz")
            try access.write(Data("x".utf8), to: .temporary(file))
            return file
        }
        #expect(lchflags(finished.url.path, UInt32(UF_HIDDEN)) == 0)
        try await FileItems().place(finished, at: destination)
        #expect(Self.isHidden(destination) == hidden)
        #expect(Self.text(destination) == "x")
    }

    @Test("copy: 利用者が隠した項目の写しは隠したまま、隠していない項目の写しは隠れない")
    func copyKeepsHiddenFlagOfSource() throws {
        let temporary = try TemporaryDirectory("write-side-copy-hidden")
        for hidden in [false, true] {
            let source = temporary.file("source-\(hidden)")
            try Data("x".utf8).write(to: source)
            if hidden { #expect(lchflags(source.path, UInt32(UF_HIDDEN)) == 0) }
            let copied = temporary.file("copied-\(hidden)")
            _ = try FileSystem.onCurrentThread { access in try access.copyItem(source, to: copied) { _ in } }
            #expect(Self.isHidden(copied) == hidden)
        }
    }

    @Test("展開したフォルダ: 作業フォルダに付いた「隠し」の印を残さない")
    func extractedFolderIsNotHidden() throws {
        let temporary = try TemporaryDirectory("write-side-extract-hidden")
        let receipts = try FileSystem.onCurrentThread { access in
            let work = try FileItems.makeWorkFolder(in: temporary.url, .extracting, access: access)
            #expect(lchflags(work.url.path, UInt32(UF_HIDDEN)) == 0)
            return try FileItems.placeExtracted(
                work, of: temporary.file("book.zip"), into: temporary.url, placement: .ownFolder, access: access
            )
        }
        #expect(receipts.map(\.destination.lastPathComponent) == ["book"])
        #expect(receipts.allSatisfy { !Self.isHidden($0.destination) })
    }

    @Test("点で始まる名前の項目は、隠しで正しいので印を外さない")
    func dotNamedItemStaysHidden() throws {
        let temporary = try TemporaryDirectory("write-side-dot-hidden")
        let file = temporary.file(".sample")
        try Data("x".utf8).write(to: file)
        #expect(lchflags(file.path, UInt32(UF_HIDDEN)) == 0)
        FileSystem.onCurrentThread { access in access.clearHiddenFlagLeftByTemporaryName(at: file) }
        #expect(Self.isHidden(file))
    }

    @Test("印を外す口は「隠し」だけを外し、ロックは残す")
    func clearHiddenFlagKeepsLock() throws {
        let temporary = try TemporaryDirectory("write-side-clear-hidden")
        let file = temporary.file("a.txt")
        try Data("x".utf8).write(to: file)
        #expect(lchflags(file.path, UInt32(UF_HIDDEN | UF_IMMUTABLE)) == 0)
        FileSystem.onCurrentThread { access in access.clearHiddenFlagLeftByTemporaryName(at: file) }
        #expect(!Self.isHidden(file))
        var info = stat()
        #expect(lstat(file.path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0)
        lchflags(file.path, 0)
    }

    @Test("place: 本・表紙の書き出しが書き上げたファイルを置くと、置いた後に created を知らせる")
    func placeAnnouncesChange() async throws {
        let temporary = try TemporaryDirectory("write-side-place-notice")
        let destination = temporary.file("book.cbz")
        let log = ChangeLog()
        let items = FileItems(changeObserver: log.observer)
        let finished = try await FileSystem.run { access in
            let file = try access.temporaryFile(.forPlacing(at: destination), extension: "cbz")
            try access.write(Data("x".utf8), to: .temporary(file))
            return file
        }
        try await items.place(finished, at: destination)
        #expect(log.created == [destination])
        #expect(Self.text(destination) == "x")
    }

    @Test("画像の保存・規則と保存データの書き出し(place(Data))は、書き上げて置き、created を知らせる")
    func placedSaveAnnouncesChange() async throws {
        let temporary = try TemporaryDirectory("write-side-saved")
        let image = temporary.file("page.png")
        let rules = temporary.file("rules.json")
        let log = ChangeLog()
        let items = FileItems(changeObserver: log.observer)
        try await ImageExporter.write(Data([1, 2, 3]), to: image, placingWith: items)
        try await items.place(Data("{}".utf8), at: rules)
        #expect(log.created == [image, rules])
        #expect(Self.names(in: temporary.url) == ["page.png", "rules.json"])
    }

    // MARK: - 利用者の項目の操作

    @Test("transfer: copy は元を残し、move は元を無くす。どちらも受領書の宛先へ同じ中身")
    func transferCopyAndMoveMatchExisting() async throws {
        let temporary = try TemporaryDirectory("write-side-transfer")
        let source = try temporary.directory("source")
        let a = source.appendingPathComponent("a.txt")
        let b = source.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        let destination = try temporary.directory("destination")
        let items = FileItems(environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")))
        let copied = try await items.transfer([a], to: destination, .copy)
        let moved = try await items.transfer([b], to: destination, .move)
        #expect(copied.receipts.map(\.destination.lastPathComponent) == ["a.txt"])
        #expect(moved.receipts.map(\.destination.lastPathComponent) == ["b.txt"])
        #expect(Self.names(in: source) == ["a.txt"])
        #expect(Self.names(in: destination) == ["a.txt", "b.txt"])
        #expect(Self.text(destination.appendingPathComponent("b.txt")) == "b")
    }

    @Test("名前の変更: 大文字小文字だけの変更はでき、ほかの項目の名前へは断る(exFAT の縮退経路でも)")
    func renameCaseOnlyAndExclusive() async throws {
        let temporary = try TemporaryDirectory("write-side-rename")
        // 使い捨てボリュームの作業フォルダは値を手放すと消えるので、テストの終わりまで持つ。
        let volume = DisposableVolume.make(.exfat, "write-side-rename")
        let folders = [temporary.url] + [volume?.url].compactMap { $0 }
        let items = FileItems(environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")))
        for folder in folders {
            let a = folder.appendingPathComponent("a.txt")
            let b = folder.appendingPathComponent("b.txt")
            try Data("a".utf8).write(to: a)
            try Data("b".utf8).write(to: b)
            let receipt = try await items.rename(a, to: "A.txt")
            #expect(receipt.renamed.lastPathComponent == "A.txt")
            await #expect(throws: FileOperationError.alreadyExists(b)) { _ = try await items.rename(receipt.renamed, to: "b.txt") }
            #expect(Self.names(in: folder).filter { $0.hasSuffix(".txt") } == ["A.txt", "b.txt"])
        }
    }

    @Test("ゴミ箱: 無い場所では trashUnavailable で断る。在れば送って戻せる。置き換えた元はゴミ箱へ送る")
    func trashFallsBackWithoutTrash() async throws {
        let temporary = try TemporaryDirectory("write-side-trash")
        let trash = try temporary.directory("PseudoTrash")
        let file = temporary.file("a.txt")
        try Data("a".utf8).write(to: file)
        let noTrash = FileItems(environment: .pseudoTrash(at: trash, hasTrash: { _, _ in false }))
        await #expect(throws: FileOperationError.trashUnavailable(file)) { _ = try await noTrash.moveToTrash([file]) }

        let items = FileItems(environment: .pseudoTrash(at: trash))
        let trashed = try await items.moveToTrash([file])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let restored = await items.restoreFromTrash(trashed.receipts)
        #expect(restored.restored == [file])
        #expect(Self.text(file) == "a")

        let other = try temporary.directory("other")
        try Data("new".utf8).write(to: other.appendingPathComponent("a.txt"))
        let replaced = try await items.transfer(
            [other.appendingPathComponent("a.txt")], to: temporary.url, .copy, options: TransferOptions(conflictPolicy: .replace)
        )
        let inTrash = try #require(replaced.receipts.first?.replacedItemInTrash)
        #expect(Self.text(inTrash) == "a")
        #expect(Self.text(file) == "new")
    }

    @Test("canTrash の答えと moveToTrash の動きが同じ(テストの口でゴミ箱を無しにしても)")
    func canTrashMatchesOperation() async throws {
        let temporary = try TemporaryDirectory("write-side-can-trash")
        let trash = try temporary.directory("PseudoTrash")
        let file = temporary.file("a.txt")
        try Data("a".utf8).write(to: file)
        let noTrash = FileItems(environment: .pseudoTrash(at: trash, hasTrash: { _, _ in false }))
        #expect(await !noTrash.canTrash([file]))
        await #expect(throws: FileOperationError.trashUnavailable(file)) { _ = try await noTrash.moveToTrash([file]) }
        let items = FileItems(environment: .pseudoTrash(at: trash))
        #expect(await items.canTrash([file]))
        #expect(try await items.moveToTrash([file]).receipts.count == 1)
    }

    @Test("完全に削除: 消して数え、一過性の失敗だけを試し直しの対象にする(EPERM・EBUSY。ENOTEMPTY は試し直さない)")
    func deletePermanentlyAbsorbsTransientFailure() async throws {
        let temporary = try TemporaryDirectory("write-side-delete")
        let folder = try temporary.directory("folder")
        try Data("x".utf8).write(to: folder.appendingPathComponent("x.txt"))
        let outcome = await FileItems(environment: .pseudoTrash(at: try temporary.directory("PseudoTrash"))).deletePermanently([folder])
        #expect(outcome.deleted == [folder])
        #expect(outcome.failures.isEmpty)
        #expect(FileItems.isTransientRemovalFailure(POSIXError(.EPERM)))
        #expect(FileItems.isTransientRemovalFailure(POSIXError(.EBUSY)))
        #expect(!FileItems.isTransientRemovalFailure(POSIXError(.ENOTEMPTY)))
    }

    @Test("新規フォルダは作った後に created を知らせる")
    func createFolderNotifiesChange() async throws {
        let temporary = try TemporaryDirectory("write-side-create-notice")
        let log = ChangeLog()
        let made = try await FileItems(changeObserver: log.observer).createFolder(at: temporary.file("New"))
        #expect(log.created == [made])
    }

    @Test("エイリアス: 名前は機能の決め方(Finder に見えている名前と、塞がっているかの問い)で決め、隣に置いて知らせる")
    func makeAliasesFinderName() async throws {
        let temporary = try TemporaryDirectory("write-side-alias")
        let file = temporary.file("book.cbz")
        try Data("x".utf8).write(to: file)
        try Data("x".utf8).write(to: temporary.file("book.cbz alias"))
        let log = ChangeLog()
        let outcome = await FileItems(changeObserver: log.observer).makeAliases(of: [file]) { shown, isTaken in
            isTaken("\(shown) alias") ? "\(shown) alias 2" : "\(shown) alias"
        }
        let alias = try #require(outcome.receipts.first?.destination)
        #expect(alias.lastPathComponent == "book.cbz alias 2")
        #expect(log.created == [alias])
        #expect(PlaceKey(try FileSystem.onCurrentThread { try $0.resolveAlias(alias, purpose: .background) }) == PlaceKey(file))
    }

    @Test("問い合わせ: 消せるか(守られた場所・書けない親)と、まとめられるフォルダか(フォルダ・パッケージ・リンク・ファイル)")
    func preflightQueriesMatchExisting() throws {
        let temporary = try TemporaryDirectory("write-side-preflight")
        let folder = try temporary.directory("folder")
        let package = try temporary.directory("bundle.app")
        let file = temporary.file("a.txt")
        try Data("a".utf8).write(to: file)
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: folder.path)
        let readOnly = try temporary.directory("read-only")
        let child = readOnly.appendingPathComponent("child.txt")
        try Data("x".utf8).write(to: child)
        chmod(readOnly.path, 0o555)
        defer { chmod(readOnly.path, 0o755) }
        let home = URL(filePath: "/Users", directoryHint: .isDirectory)
        FileSystem.onCurrentThread { access in
            #expect(FileItems.removalRefusal(for: file, access: access) == nil)
            #expect(FileItems.removalRefusal(for: home, access: access) == .protectedLocation(home))
            #expect(FileItems.removalRefusal(for: child, access: access) == .removalNotPermitted(item: child, folder: readOnly))
        }
        #expect(FileItems.isMergeableFolder(folder))
        #expect(!FileItems.isMergeableFolder(package))
        #expect(!FileItems.isMergeableFolder(link))
        #expect(!FileItems.isMergeableFolder(file))
    }
}
