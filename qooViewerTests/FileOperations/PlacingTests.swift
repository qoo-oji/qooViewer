import Foundation
import Synchronization
import Testing

@testable import qooViewer

/// 書いて置く手順(`FileItems.beginPlacing`・`finishPlacing`・`PendingItem`、2026-12-26)。操作ごとの違いは値で渡すだけなので、同じ決まりを
/// 全部の操作に当てる。ゴミ箱は疑似ゴミ箱。
///
/// `.serialized`: 小さい(20 MB の)ボリュームを丸ごと使うテストがあるため。
@Suite(.serialized)
struct PlacingTests {
    private let temporary: TemporaryDirectory
    private let trash: URL
    private let openBooks = OpenBookPaths()
    private let environment: FileOperationEnvironment
    /// クローンを禁じて、別のボリュームへ写すのと同じ経路(書いている途中がある)を通す。
    private let service: FileItems

    init() throws {
        temporary = try TemporaryDirectory("placing")
        trash = try temporary.directory("PseudoTrash")
        environment = .pseudoTrash(at: trash).reading(openBooks)
        service = FileItems(environment: environment, allowsCloning: false)
    }

    @discardableResult
    private func write(_ text: String, to path: String, bytes: Int = 0) throws -> URL {
        let url = temporary.file(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (Data(text.utf8) + Data(count: bytes)).write(to: url)
        return url
    }

    private nonisolated static func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    private nonisolated static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private nonisolated static func isUnfinished(_ url: URL) -> Bool {
        FileSystem.onCurrentThread { (try? $0.info(url, followingLinks: false, [.timestamps]).get())?.isUnfinished(at: url) ?? false }
    }

    private nonisolated static func created(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date
    }

    /// 書いている途中に 1 回だけ `body` を呼ぶ進み具合。
    private static func once(_ body: @escaping @Sendable () -> Void) -> ProgressSink {
        let done = Mutex(false)
        return ProgressSink { progress in
            guard progress.completedBytes > 0, done.withLock({ let was = $0; $0 = true; return !was }) else { return }
            body()
        }
    }

    private func options(
        _ policy: ConflictPolicy = .ask, cancellation: Cancellation = Cancellation(), whileWriting body: @escaping @Sendable () -> Void = {}
    ) -> TransferOptions {
        TransferOptions(conflictPolicy: policy, progress: Self.once(body), cancellation: cancellation)
    }

    /// 印を付けて、書きかけで止まった項目の代わりにする。
    private static func markUnfinished(_ url: URL) throws {
        try FileManager.default.setAttributes(
            [.creationDate: Date(timeIntervalSince1970: TimeInterval(ItemTimestamp.unfinished.seconds))], ofItemAtPath: url.path
        )
    }

    // MARK: - 新しく置く(表 2 の 1・8・9・12)

    @Test("新しいものは本来の名前へ直に書く: 書いている途中も後も、フォルダには本来の名前だけ(隠しの名前・仮の名前が無い)。途中だけ書きかけの印がある")
    func newItemsAreWrittenUnderTheirOwnName() async throws {
        let file = try write("file", to: "src/a.bin", bytes: 4 << 20)
        try write("in", to: "src/Book/01.bin", bytes: 4 << 20)
        let folder = temporary.file("src/Book")
        let seen = Mutex<[String: [String]]>([:])
        func look(_ label: String, _ destination: URL) -> @Sendable () -> Void {
            {
                let names = Self.names(in: destination)
                seen.withLock { $0[label] = names + names.filter { Self.isUnfinished(destination.appendingPathComponent($0)) }.map { "*" + $0 } }
            }
        }

        let copies = try temporary.directory("copy")
        _ = try await service.transfer([file], to: copies, .copy, options: options(whileWriting: look("file", copies)))
        let trees = try temporary.directory("tree")
        _ = try await service.transfer([folder], to: trees, .copy, options: options(whileWriting: look("folder", trees)))
        let zips = try temporary.directory("zip")
        let zip = try await service.compress(
            [folder], into: zips, baseName: "Book", fileExtension: "zip", progress: Self.once(look("zip", zips)), cancellation: Cancellation()
        )
        let extracted = try temporary.directory("extracted")
        _ = try await service.extract(
            [zip.destination], into: extracted, placement: .ownFolder, progress: Self.once(look("extract", extracted)),
            cancellation: Cancellation()
        )
        let saved = try temporary.directory("saved")
        let looking = look("save", saved)
        try await service.place(at: saved.appendingPathComponent("page.png")) { item in
            try await FileSystem.run { access in
                let written = try item.createFile(using: access)
                try written.write(Data("x".utf8))
                looking()
                try written.close()
            }
            return .file
        }

        #expect(seen.withLock { $0 } == [
            "file": ["a.bin", "*a.bin"], "folder": ["Book", "*Book"], "zip": ["Book.zip", "*Book.zip"], "extract": ["Book", "*Book"],
            "save": ["page.png", "*page.png"],
        ])
        for (place, name) in [(copies, "a.bin"), (trees, "Book"), (zips, "Book.zip"), (extracted, "Book"), (saved, "page.png")] {
            #expect(Self.names(in: place) == [name])
            #expect(!Self.isUnfinished(place.appendingPathComponent(name)), "\(name) に書きかけの印が残った")
        }
        #expect(!Self.isUnfinished(extracted.appendingPathComponent("Book/Book/01.bin")))
    }

    @Test("中止・失敗では、自分が書いたものだけを消す。途中で他人が入れた項目は残り、同じ名前のフォルダには混ざらない")
    func cancellingRemovesOnlyWhatWasWritten() async throws {
        for name in ["s1", "s2"] { try write("x", to: "src/Book/\(name)/01.bin", bytes: 4 << 20) }
        let source = temporary.file("src/Book")

        let first = try temporary.directory("cancelled").appendingPathComponent("Book")
        let cancellation = Cancellation()
        let outcome = try await service.transfer([source], to: first.deletingLastPathComponent(), .copy, options: options(cancellation: cancellation) {
            try? Data("theirs".utf8).write(to: first.appendingPathComponent("theirs.txt"))
            cancellation.request()
        })
        #expect(outcome.wasCancelled)
        #expect(Self.names(in: first) == ["theirs.txt"])
        #expect(!Self.isUnfinished(first), "残したフォルダに書きかけの印が付いたまま")

        let second = try temporary.directory("taken").appendingPathComponent("Book")
        await #expect(throws: (any Error).self) {
            _ = try await service.transfer([source], to: second.deletingLastPathComponent(), .copy, options: options {
                // まだ写していない方の名前で、他人のフォルダができる。
                for name in ["s1", "s2"] {
                    let theirs = second.appendingPathComponent(name)
                    guard (try? FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: false)) != nil else { continue }
                    try? Data("theirs".utf8).write(to: theirs.appendingPathComponent("theirs.txt"))
                }
            })
        }
        let kept = Self.names(in: second)
        #expect(kept.count == 1)
        #expect(Self.names(in: second.appendingPathComponent(kept.first ?? "")) == ["theirs.txt"])
    }

    @Test("0555・ロックされたフォルダ・リンクを含む木も写り、日時・権限・ロックは元のもの。読めないファイルがあれば失敗して何も残さない")
    func foldersWithReadOnlyChildrenAndLinksAreCopied() async throws {
        let source = temporary.file("tree/Book")
        let file = try write("a", to: "tree/Book/ro/a.txt")
        let locked = try write("b", to: "tree/Book/locked/b.txt").deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "missing")
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        for url in [file, locked, source] {
            try FileManager.default.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: url.path)
        }
        let readOnly = file.deletingLastPathComponent()
        chmod(readOnly.path, 0o555)
        FileItems.setLocked(locked, true)
        let copies = [true, false].map { ($0, temporary.file("copied-\($0)")) }
        defer {
            for root in [source] + copies.map({ $0.1.appendingPathComponent("Book") }) {
                chmod(root.appendingPathComponent("ro").path, 0o755)
                FileItems.setLocked(root.appendingPathComponent("locked"), false)
            }
        }
        for (allowsCloning, destination) in copies {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            _ = try await FileItems(environment: environment, allowsCloning: allowsCloning).transfer([source], to: destination, .copy)
            let copy = destination.appendingPathComponent("Book")
            #expect(Self.text(copy.appendingPathComponent("ro/a.txt")) == "a")
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("link").path) == "missing")
            #expect(FileItems.isLocked(copy.appendingPathComponent("locked")))
            for path in ["", "ro/a.txt", "locked"] {
                let attributes = try FileManager.default.attributesOfItem(atPath: copy.appendingPathComponent(path).path)
                #expect(attributes[.creationDate] as? Date == old, "\(path)")
                #expect(attributes[.modificationDate] as? Date == old, "\(path)")
            }
        }

        let unreadable = try write("x", to: "unreadable/Book/a.txt")
        try write("y", to: "unreadable/Book/b.txt")
        chmod(unreadable.path, 0)
        defer { chmod(unreadable.path, 0o644) }
        let empty = try temporary.directory("unreadable-copy")
        await #expect(throws: (any Error).self) { _ = try await service.transfer([unreadable.deletingLastPathComponent()], to: empty, .copy) }
        #expect(Self.names(in: empty).isEmpty)
    }

    @Test("写している途中のフォルダに Finder や利用者が項目を足しても、写しは失敗にならず、足した項目も残る")
    func anItemAddedWhileCopyingDoesNotFailTheCopy() async throws {
        for name in ["1", "2"] { try write(name, to: "src/Book/\(name).bin", bytes: 4 << 20) }
        let copy = try temporary.directory("dst").appendingPathComponent("Book")
        let outcome = try await service.transfer([temporary.file("src/Book")], to: copy.deletingLastPathComponent(), .copy, options: options {
            for name in [".DS_Store", "note.txt"] { try? Data("theirs".utf8).write(to: copy.appendingPathComponent(name)) }
        })
        #expect(outcome.isCompleteSuccess)
        #expect(Self.names(in: copy) == [".DS_Store", "1.bin", "2.bin", "note.txt"])
        #expect(!Self.isUnfinished(copy))
    }

    @Test("名前を決めてから書くまでの間に現れた項目を、上書きしない(保存・CBZ・EPUB・PDF・zip)")
    @MainActor
    func anItemThatAppearsBeforeWritingIsNeverOverwritten() async throws {
        let source = try await ExportSource.folder(pages: 1, label: "placing-appears")
        let writers: [(String, (PendingItem) async throws -> Written)] = [
            ("cbz", { try await CbzExporter.export(ExportInputs.cbz(source), options: ExportInputs.cbzOptions, to: $0) }),
            ("epub", { try await EpubExporter.export(ExportInputs.epub(source), options: ExportInputs.epubOptions, to: $0) }),
            ("pdf", { try await PDFExporter.export(ExportInputs.pdf(source), options: ExportInputs.pdfOptions, to: $0) }),
            ("json", { item in
                try await FileSystem.run { access in try item.createFile(using: access).close() }
                return .file
            }),
            ("zip", { item in
                try await FileSystem.run { access in _ = try ZipWriter.create(at: item, access: access) }
                return .file
            }),
        ]
        for (name, write) in writers {
            let destination = temporary.file("out.\(name)")
            await #expect(throws: (any Error).self, "\(name)") {
                try await service.place(at: destination) { item in
                    try Data("theirs".utf8).write(to: destination)
                    return try await write(item)
                }
            }
            #expect(Self.text(destination) == "theirs", "\(name)")
        }
        // エイリアスは番号が付くので、次の名前で書く。
        let item = try write("x", to: "alias/a.txt")
        let taken = temporary.file("alias/a alias")
        let outcome = await service.makeAliases(of: [item]) { name, isTaken in
            if !isTaken("a alias") { try? Data("theirs".utf8).write(to: taken) } else { return "a alias 2" }
            return "a alias"
        }
        #expect(outcome.receipts.map(\.destination.lastPathComponent) == ["a alias 2"])
        #expect(Self.text(taken) == "theirs")
    }

    @Test("「両方残す」・圧縮の番号は、名前を取る直前に塞がれたら次の番号で書き直す。塞いだ項目には触らない")
    func keepingBothTakesTheNextNumberWhenTaken() throws {
        let folder = try temporary.directory("numbered")
        let target = folder.appendingPathComponent("a.txt")
        try Data("first".utf8).write(to: target)
        let placing = Placing.numbered(for: "a.txt", isDirectory: false)
        let receipt = try FileSystem.onCurrentThread { access in
            var attempts = 0
            let item = try FileItems.beginPlacing(target, placing, access: access) { item in
                attempts += 1
                if attempts == 1 { try Data("theirs".utf8).write(to: item.url) }
                let file = try item.createFile(using: access)
                try file.write(Data("ours".utf8))
                try file.close()
            }
            return try FileItems.finishPlacing(item, placing, from: target, written: .file, environment: environment, access: access)
        }
        #expect(receipt.destination.lastPathComponent == "a 3.txt")
        #expect(["a.txt", "a 2.txt", "a 3.txt"].map { Self.text(folder.appendingPathComponent($0)) } == ["first", "theirs", "ours"])
    }

    // MARK: - 置き換える(表 2 の 2・3・4・10・13)

    @Test("置き換えるものを書いている間、元の項目は元の名前・元の中身のまま在り、隣に見える「.part」だけがある。書き終えると入れ替わる")
    func originalStaysInPlaceWhileReplacing() async throws {
        let source = try write("new", to: "src/a.bin", bytes: 4 << 20)
        let seen = Mutex<[[String]]>([])
        func look(_ target: URL) -> @Sendable () -> Void {
            {
                let names = Self.names(in: target.deletingLastPathComponent())
                seen.withLock { $0.append(names + [Self.text(target) ?? "-"]) }
            }
        }
        let copied = try write("old", to: "copy/a.bin")
        _ = try await service.transfer([source], to: copied.deletingLastPathComponent(), .copy, options: options(.replace, whileWriting: look(copied)))
        let saved = try write("old", to: "save/a.bin")
        let looking = look(saved)
        try await service.place(at: saved) { item in
            try await FileSystem.run { access in
                let file = try item.createFile(using: access)
                try file.write(Data("new".utf8))
                looking()
                try file.close()
            }
            return .file
        }
        #expect(seen.withLock { $0 } == Array(repeating: ["a.bin", "a.bin.part", "old"], count: 2))
        for target in [copied, saved] {
            #expect(Self.names(in: target.deletingLastPathComponent()) == ["a.bin"])
            #expect(Self.text(target)?.hasPrefix("new") == true)
        }
        #expect(Self.names(in: trash) == ["a.bin"], "書き出し・保存の置き換えはゴミ箱に入れない")
    }

    @Test("名前を付け直せなければ元をゴミ箱から戻す。戻せもしなければ、書き終えたものと元の両方を残して、両方の場所を伝える")
    func failedPlacingPutsTheOriginalBack() async throws {
        let source = try write("new", to: "src/a.txt")
        let target = try write("old", to: "dst/a.txt")
        let part = target.deletingLastPathComponent().appendingPathComponent("a.txt.part")
        let base = environment

        var losesWritten = base
        losesWritten.trashItemSynchronously = { url, access in
            defer { try? FileManager.default.removeItem(at: part) }
            return try base.trashItemSynchronously(url, access)
        }
        await #expect(throws: (any Error).self) {
            _ = try await FileItems(environment: losesWritten).transfer(
                [source], to: target.deletingLastPathComponent(), .copy, options: options(.replace)
            )
        }
        #expect(Self.text(target) == "old")
        #expect(Self.names(in: trash).isEmpty)

        var isTakenMeanwhile = base
        isTakenMeanwhile.trashItemSynchronously = { url, access in
            defer { try? Data("theirs".utf8).write(to: url) }
            return try base.trashItemSynchronously(url, access)
        }
        await #expect(throws: FileOperationError.replaceInterrupted(target: target, written: part, original: trash.appendingPathComponent("a.txt"))) {
            _ = try await FileItems(environment: isTakenMeanwhile).transfer(
                [source], to: target.deletingLastPathComponent(), .copy, options: options(.replace)
            )
        }
        #expect(Self.text(target) == "theirs")
        #expect(Self.text(part) == "new")
        #expect(Self.text(trash.appendingPathComponent("a.txt")) == "old")
    }

    @Test("書いている間に、置き換える相手をビューアで開いたら、置き換えない")
    func aBookOpenedWhileWritingIsNotReplaced() async throws {
        let source = try write("new", to: "src/a.cbz", bytes: 4 << 20)
        let target = try write("old", to: "dst/a.cbz")
        await #expect(throws: FileOperationError.itemIsOpenBook(target)) {
            _ = try await service.transfer(
                [source], to: target.deletingLastPathComponent(), .copy,
                options: options(.replace) { [openBooks] in openBooks.paths = [target.path] }
            )
        }
        #expect(Self.text(target) == "old")
        #expect(Self.names(in: target.deletingLastPathComponent()) == ["a.cbz"])
    }

    @Test("名前が上限いっぱいの項目も置き換えられる(「.part」の分を空けて名前を付ける)", arguments: [
        String(repeating: "a", count: 251) + ".cbz", String(repeating: "あ", count: 83) + ".cbz",
    ])
    func longNamesFitThePartName(name: String) async throws {
        let source = try write("new", to: "src/" + name)
        let target = try write("old", to: "dst/" + name)
        let outcome = try await service.transfer([source], to: target.deletingLastPathComponent(), .copy, options: options(.replace))
        #expect(outcome.isCompleteSuccess)
        #expect(Self.text(target) == "new")
        #expect(Self.names(in: target.deletingLastPathComponent()).count == 1)
    }

    @Test("ゴミ箱の無い場所の置き換え(ファイル・フォルダのコピー、同じボリュームの移動): 作成日は写した側。待ちが失敗したら元が残る")
    func replacesWhereThereIsNoTrash() async throws {
        var noTrash = environment
        noTrash.hasTrash = { _, _ in false }
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        for (index, mode) in [FileItems.TransferMode.copy, .move].enumerated() {
            let file = try write("new", to: "src\(index)/a.txt")
            try write("new", to: "src\(index)/Book/a.txt")
            let sources = [file, temporary.file("src\(index)/Book")]
            for url in sources { try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: url.path) }
            let target = try write("old", to: "dst\(index)/a.txt")
            let inside = try write("old", to: "dst\(index)/Book/old.txt")
            let destination = target.deletingLastPathComponent()

            var failing = noTrash
            failing.settle = { _, _ in throw ItemProblem.ioError }
            await #expect(throws: (any Error).self) {
                _ = try await FileItems(environment: failing).transfer(sources, to: destination, mode, options: options(.replace))
            }
            #expect(Self.text(target) == "old")
            #expect(Self.names(in: destination) == ["Book", "a.txt"])
            #expect(sources.allSatisfy { FileItems.itemExists(at: $0) })

            let outcome = try await FileItems(environment: noTrash).transfer(sources, to: destination, mode, options: options(.replace))
            #expect(outcome.isCompleteSuccess)
            #expect(outcome.receipts.allSatisfy { $0.didReplace && $0.replacedItemInTrash == nil })
            #expect(Self.names(in: destination) == ["Book", "a.txt"])
            #expect(Self.text(target) == "new")
            #expect(!FileItems.itemExists(at: inside), "前のフォルダの中身が混ざった")
            #expect(Self.created(target) == date)
            #expect(Self.created(destination.appendingPathComponent("Book")) == date)
        }
        #expect(Self.names(in: trash).isEmpty)
    }

    /// SMB は書けない開き方への待ちを断るので、まず読み書きで開く。その分、開けない項目で待ちが失敗してはいけない(NAS そのものは実機で確かめた)。
    @Test("ディスクへ落ちるのを待つのは、書けない・読めない項目、リンク、フォルダを相手にしても通る")
    func settlingWorksForItemsThatCannotBeWritten() async throws {
        let items = try ["plain", "readOnly", "unreadable", "locked"].map { try write("x", to: "settle/\($0)") }
        chmod(items[1].path, 0o444)
        chmod(items[2].path, 0)
        lchflags(items[3].path, UInt32(UF_IMMUTABLE))
        defer { lchflags(items[3].path, 0) }
        let link = temporary.file("settle/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: temporary.file("nowhere"))
        for url in items + [link, temporary.file("settle")] {
            try await FileSystem.run { access in try access.synchronizeVolume(of: url) }
        }
    }

    @Test("ロックされた項目を置く・動かす・戻しても、ロックは残る")
    func replacingWithALockedItemKeepsTheLock() async throws {
        let source = try write("new", to: "src/a.txt")
        let target = try write("old", to: "dst/a.txt")
        for url in [source, target] { FileItems.setLocked(url, true) }
        defer { for url in [source, target, trash.appendingPathComponent("a.txt")] { FileItems.setLocked(url, false) } }
        let options = TransferOptions(
            conflictPolicy: .ask, conflictResolver: { _ in ConflictDecision(.replace, unlockingLocked: true) }
        )
        let outcome = try await service.transfer([source], to: target.deletingLastPathComponent(), .copy, options: options)
        #expect(outcome.isCompleteSuccess)
        #expect(Self.text(target) == "new")
        #expect(FileItems.isLocked(target))
        let trashed = try #require(outcome.receipts.first?.replacedItemInTrash)
        #expect(FileItems.isLocked(trashed), "置き換えた元のロックがゴミ箱の中で外れている")
    }

    @Test("書けたものが途中で切れていたら、前のファイルを置き換えずに失敗にする(zip は読み直して確かめる)")
    @MainActor
    func truncatedOutputNeverReplacesTheExistingFile() async throws {
        let source = try await ExportSource.folder(pages: 2, label: "placing-truncated")
        let writers: [(String, (PendingItem) async throws -> Written)] = [
            ("book.cbz", { try await CbzExporter.export(ExportInputs.cbz(source), options: ExportInputs.cbzOptions, to: $0) }),
            ("book.epub", { try await EpubExporter.export(ExportInputs.epub(source), options: ExportInputs.epubOptions, to: $0) }),
            // 表紙の zip と「圧縮」も、この書き手と `.zip` で置く。
            ("covers.zip", { item in
                try await FileSystem.run { access in
                    let archive = try ZipWriter.create(at: item, access: access)
                    try archive.addEntry(path: "a", data: Data(repeating: 1, count: 1000), compressed: false, access: access)
                    archive.close(access: access)
                    return .zip(entryCount: archive.entryCount)
                }
            }),
        ]
        for (name, write) in writers {
            let destination = try self.write("old", to: "out/" + name)
            await #expect(throws: (any Error).self, "\(name)") {
                try await service.place(at: destination) { item in
                    let written = try await write(item)
                    truncate(item.url.path, 200)
                    return written
                }
            }
            #expect(Self.text(destination) == "old", "\(name)")
        }
        #expect(Self.names(in: temporary.file("out")) == ["book.cbz", "book.epub", "covers.zip"])
    }

    @Test("書いている間の OS の失敗は、どの書き手のものでも、コピーと同じ文になる")
    func writingFailuresReadTheSame() async throws {
        let destination = temporary.file("full.bin")
        let expected = FileOperationError.posixFailure(item: destination, errnoCode: ENOSPC)
        for error in [POSIXError(.ENOSPC), ItemProblem.noSpace, CocoaError(.fileWriteOutOfSpace)] as [any Error] {
            await #expect(throws: expected) { try await service.place(at: destination) { _ in throw error } }
            let reason = PosixFailure.reason(ENOSPC)
            #expect(BookExportError.writeFailed(.cbz, underlying: error).localizedDescription.contains(reason))
            #expect(ImageExporter.ExportError.writeFailed(underlying: error).localizedDescription.contains(reason))
        }
    }

    @Test("途中で止まったフォルダを結合で書き終えると、作成日と権限も元のものになる")
    func mergingAnUnfinishedFolderRestoresItsDatesAndPermissions() async throws {
        let source = try write("x", to: "src/Book/a.txt").deletingLastPathComponent()
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.creationDate: date, .posixPermissions: 0o750], ofItemAtPath: source.path)
        let copy = try temporary.directory("dst").appendingPathComponent("Book")
        try FileSystem.onCurrentThread { access in
            let unfinished = PendingItem(target: copy)
            try unfinished.createFolder(using: access)
            unfinished.didPlace()
        }
        #expect(Self.isUnfinished(copy))
        let outcome = try await service.transfer([source], to: copy.deletingLastPathComponent(), .copy, options: options(.merge))
        #expect(outcome.isCompleteSuccess)
        #expect(Self.created(copy) == date)
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int == 0o750)
    }

    @Test("ゴミ箱の中で開いた本は、元の場所へ戻さない")
    func anOpenBookInTheTrashIsNotReturned() async throws {
        let book = try write("x", to: "shelf/a.cbz")
        let trashed = try await service.moveToTrash([book])
        let place = try #require(trashed.receipts.first?.trashURL)
        openBooks.paths = [place.path]
        let refused = await service.restoreFromTrash(trashed.receipts)
        #expect(refused.failures.map(\.reason) == [FileOperationError.itemIsOpenBook(place).localizedDescription])
        #expect(FileItems.itemExists(at: place) && !FileItems.itemExists(at: book))
        openBooks.paths = []
        #expect(await service.restoreFromTrash(trashed.receipts).restored == [book])
    }

    @Test("やり直しで置き換える相手・ゴミ箱から戻す項目も、始める前に確かめる項目に入る")
    @MainActor
    func redoNamesTheItemsItWillReplace() async throws {
        let source = try write("new", to: "src/a.cbz")
        let target = try write("old", to: "dst/a.cbz")
        let copy = CreateItemsCommand.copy([source], to: target.deletingLastPathComponent(), options: options(.replace), fileOps: service)
        _ = try await copy.execute(in: nil)
        #expect(copy.itemsToChange(isRedo: true) == [target])
        let trash = TrashFilesCommand(items: [target], fileOps: service)
        _ = try await trash.execute(in: nil)
        #expect(trash.itemsToChange(isRedo: false) == trash.outcome.receipts.compactMap(\.trashURL))
        #expect(!trash.itemsToChange(isRedo: false).isEmpty)
    }

    // MARK: - 始める前(表 2 の 11・15)

    @Test("書けないフォルダ・空きの不足は、置く操作のどれでも、1 つも書かずに同じ失敗で断る")
    func everyPlacingOperationRefusesBeforeWriting() async throws {
        let source = try write("x", to: "src/a.txt")
        let archive = temporary.file("src/book.zip")
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: 1))
        try builder.write(to: archive)
        let locked = try temporary.directory("read-only")
        let inside = locked.appendingPathComponent("item.txt")
        try Data("x".utf8).write(to: inside)
        chmod(locked.path, 0o555)
        defer { chmod(locked.path, 0o755) }
        let service = service
        let operations: [(String, () async throws -> Void)] = [
            ("copy", { _ = try await service.transfer([source], to: locked, .copy) }),
            ("move", { _ = try await service.transfer([source], to: locked, .move) }),
            ("folder", { try await service.createFolder(at: locked.appendingPathComponent("New")) }),
            ("compress", {
                _ = try await service.compress(
                    [source], into: locked, baseName: "a", fileExtension: "zip", progress: nil, cancellation: Cancellation()
                )
            }),
            ("extract", {
                _ = try await service.extract([archive], into: locked, placement: .contents, progress: nil, cancellation: Cancellation())
            }),
        ]
        for (name, run) in operations {
            await #expect(throws: FileOperationError.destinationNotWritable(locked, errnoCode: EACCES), "\(name)") { try await run() }
        }
        let alias = await service.makeAliases(of: [inside]) { name, _ in name + " alias" }
        #expect(alias.failures.map(\.reason) == [FileOperationError.destinationNotWritable(locked, errnoCode: EACCES).localizedDescription])
        #expect(Self.names(in: locked) == ["item.txt"])

        // 名前とパスの長さは、書けるフォルダで。
        let deep = String(repeating: "あ/", count: 600)
        #expect(throws: (any Error).self) {
            try FileSystem.onCurrentThread { access in
                var load = PlaceLoad(folder: temporary.url)
                load.note(relativePath: deep, item: source)
                try FileOperationPreflight.checkBeforePlacing(load, access: access)
            }
        }
        // 縮む前の合計は、1 ファイルの大きさとして扱わない。
        #expect(PlaceLoad(source, bytes: 1 << 40).largestFile == nil)

        let destination = temporary.file("large.bin")
        await #expect {
            try await service.place(at: destination, bytes: 1 << 54) { _ in .file }
        } throws: { error in
            if case .insufficientFreeSpace = error as? FileOperationError { true } else { false }
        }
        #expect(!FileItems.itemExists(at: destination))
    }

    // MARK: - 動かしてよいか(表 2 の 13・14)

    @Test("動かす操作はどれも、直前に、ビューアで開いている本を断る。コピーの元・書き出しの相手は断らない")
    func everyChangeIsRefusedForOpenBooks() async throws {
        let book = try write("book", to: "shelf/book.cbz")
        let shelf = book.deletingLastPathComponent()
        let destination = try temporary.directory("dst")
        openBooks.paths = [book.path]
        for item in [book, shelf] {
            let refusal = FileOperationError.itemIsOpenBook(item)
            await #expect(throws: refusal) { _ = try await service.transfer([item], to: destination, .move) }
            await #expect(throws: refusal) { _ = try await service.rename(item, to: "renamed") }
            await #expect(throws: refusal) { _ = try await service.moveToTrash([item]) }
            #expect(await service.deletePermanently([item]).failures.map(\.reason) == [refusal.localizedDescription])
        }
        #expect(Self.text(book) == "book")
        #expect(Self.names(in: destination).isEmpty)

        #expect(try await service.transfer([book], to: destination, .copy).isCompleteSuccess)
        try await service.place(Data("again".utf8), at: book)
        #expect(Self.text(book) == "again")
        for change in [ItemChange.move, .rename, .trash, .delete, .replace, .overwrite] {
            let movies = FileBrowserListing.realHomeDirectory().appendingPathComponent("Movies")
            #expect(FileItems.changeRefusal(for: movies, change) == .protectedLocation(movies), "\(change)")
        }
    }

    @Test("親のフォルダに書けない項目は、移動・ゴミ箱を先回りして断らない(判定は実際の操作に任せる)")
    func itemsWithoutParentPermissionCanStillBeMovedAndTrashed() throws {
        let file = try write("x", to: "parent/a.txt")
        let parent = file.deletingLastPathComponent()
        chmod(parent.path, 0o555)
        defer { chmod(parent.path, 0o755) }
        #expect(FileItems.changeRefusal(for: file, .move) == nil)
        #expect(FileItems.changeRefusal(for: file, .trash) == nil)
        #expect(FileItems.changeRefusal(for: file, .delete) == .removalNotPermitted(item: file, folder: parent))
    }

    // MARK: - 元を消す(表 2 の 16)

    @Test("別のボリュームへの移動は、写したものが落ちてから元を消す。待ちが失敗したら元が全部残り、付け替えも知らせない")
    func originalsAreErasedOnlyAfterTheCopiesAreOnDisk() async throws {
        guard let volume = DisposableVolume.make(.apfs, "placing-settle") else { return }
        let sources = try ["a", "b", "c"].map { try write($0, to: "src/\($0).txt") }
        let changes = Mutex<[FileSystemChange]>([])
        func items(_ settle: @escaping @Sendable () throws -> Void) -> FileItems {
            var environment = environment
            environment.settle = { _, _ in try settle() }
            return FileItems(environment: environment, changeObserver: { change in changes.withLock { $0.append(change) } })
        }

        let failed = try volume.directory("failed")
        let kept = try await items { throw ItemProblem.ioError }.transfer(sources, to: failed, .move)
        #expect(kept.receipts.count == 3)
        #expect(kept.receipts.map(\.sourceRemains) == [true, true, true])
        #expect(kept.failures.map(\.url) == sources)
        #expect(sources.allSatisfy { FileItems.itemExists(at: $0) })
        #expect(changes.withLock { $0.flatMap(\.relocations).isEmpty && $0.flatMap(\.created).count == 3 })

        // 待ちの間は元が全部あり、写した後に書き換わった元(b)だけが残る。
        let moved = try volume.directory("moved")
        let outcome = try await items {
            #expect(sources.allSatisfy { FileItems.itemExists(at: $0) }, "待つ前に元を消した")
            try Data("changed".utf8).write(to: sources[1])
        }.transfer(sources, to: moved, .move)
        #expect(outcome.receipts.map(\.sourceRemains) == [false, true, false])
        #expect(Self.names(in: temporary.file("src")) == ["b.txt"])
        #expect(Self.text(sources[1]) == "changed")
        #expect(Self.names(in: moved) == ["a.txt", "b.txt", "c.txt"])
    }

    @Test("別のボリュームへの移動を途中で中止すると、写し終えた分だけが移り、残りは元のまま")
    func cancellingAMoveKeepsWhatWasFinished() async throws {
        guard let volume = DisposableVolume.make(.apfs, "placing-cancel-move") else { return }
        let sources = try ["a", "b"].map { try write($0, to: "src/\($0).bin", bytes: 4 << 20) }
        let cancellation = Cancellation()
        let progress = ProgressSink { progress in
            if progress.completedItems == 1, progress.completedBytes > (4 << 20) + 1 { cancellation.request() }
        }
        let outcome = try await service.transfer(sources, to: volume.url, .move, options: TransferOptions(progress: progress, cancellation: cancellation))
        #expect(outcome.wasCancelled)
        #expect(outcome.unprocessed == [sources[1]])
        #expect(Self.names(in: temporary.file("src")) == ["b.bin"])
        #expect(Self.names(in: volume.url) == ["a.bin"])
    }

    // MARK: - 書きかけの印(表 2 の 5・8)

    @Test("書きかけの印は、APFS・exFAT・FAT32 のどれでも読め、書き終えると消える", arguments: [
        DisposableVolume.Kind.apfs, .exfat, .fat32,
    ])
    func theMarkHoldsOnEveryVolumeKind(kind: DisposableVolume.Kind) throws {
        guard let volume = DisposableVolume.make(kind, "placing-mark") else { return }
        let url = volume.file("a.bin")
        let item = PendingItem(target: url)
        try FileSystem.onCurrentThread { access in
            let file = try item.createFile(using: access)
            try file.write(Data("x".utf8))
            try file.closeSynchronized()
        }
        #expect(Self.isUnfinished(url))
        item.complete()
        #expect(!Self.isUnfinished(url))
        item.didPlace()
    }

    @Test("途中で止まった書きかけは、もう一度結合すると完全になる(大きさ・更新日に関わらず古い方として書き直し、フォルダの印も外れる)")
    func unfinishedCopyIsRepairedByMergingAgain() async throws {
        let source = temporary.file("src/Book")
        for name in ["empty.jpg", "small.jpg", "done.jpg"] { try write(name, to: "src/Book/\(name)") }
        let copy = temporary.file("dst/Book")
        try write("", to: "dst/Book/empty.jpg")
        try write("sma", to: "dst/Book/small.jpg")
        try write("done.jpg", to: "dst/Book/done.jpg")
        for name in ["empty.jpg", "small.jpg"] { try Self.markUnfinished(copy.appendingPathComponent(name)) }
        try Self.markUnfinished(copy)

        let options = TransferOptions(conflictPolicy: .ask, conflictResolver: { _ in ConflictDecision(.merge) })
        let outcome = try await service.transfer([source], to: copy.deletingLastPathComponent(), .copy, options: options)
        #expect(outcome.isCompleteSuccess)
        #expect(!Self.isUnfinished(copy))
        for name in ["empty.jpg", "small.jpg", "done.jpg"] {
            #expect(Self.text(copy.appendingPathComponent(name)) == name)
            #expect(!Self.isUnfinished(copy.appendingPathComponent(name)))
        }
        for name in ["empty.jpg", "small.jpg"] {
            #expect(Self.created(copy.appendingPathComponent(name)) == Self.created(source.appendingPathComponent(name)))
        }
    }

    @Test("実コピーでも、ファイル・中のフォルダ・ロックされた項目の作成日と更新日が元と同じになる")
    func copyKeepsTheCreationDates() async throws {
        let source = try temporary.directory("dates/src/Book")
        let names = ["", "in", "in/a.jpg", "in/locked.jpg"]
        _ = try temporary.directory("dates/src/Book/in")
        for name in names.suffix(2) { try write(name, to: "dates/src/Book/\(name)") }
        for name in names.reversed() {
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: 1_400_000_000), .modificationDate: Date(timeIntervalSince1970: 1_500_000_000)],
                ofItemAtPath: source.appendingPathComponent(name).path
            )
        }
        let locked = source.appendingPathComponent("in/locked.jpg").path
        try #require(lchflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        defer { lchflags(locked, 0) }
        let copying = FileItems(environment: .pseudoTrash(at: temporary.file("trash")), allowsCloning: false)
        let destination = try temporary.directory("dates/dst")
        _ = try await copying.transfer([source], to: destination, .copy, options: TransferOptions(conflictPolicy: .ask))
        let copy = destination.appendingPathComponent("Book")
        defer { lchflags(copy.appendingPathComponent("in/locked.jpg").path, 0) }
        for name in names {
            let attributes = try FileManager.default.attributesOfItem(atPath: copy.appendingPathComponent(name).path)
            #expect(attributes[.creationDate] as? Date == Date(timeIntervalSince1970: 1_400_000_000), "\(name)")
            #expect(attributes[.modificationDate] as? Date == Date(timeIntervalSince1970: 1_500_000_000), "\(name)")
        }
    }

    @Test("書きかけの項目は、自動リネーム・本棚と同期・スマートライブラリの対象にしない。印が外れると対象になる")
    func unfinishedItemsAreNotRenamedOrRegistered() throws {
        let shelf = try temporary.directory("shelf")
        let done = try write("x", to: "shelf/done [tag].cbz")
        let half = try write("x", to: "shelf/half [tag].cbz")
        let part = try write("x", to: "shelf/half [tag].cbz.part")
        for url in [half, part] { try Self.markUnfinished(url) }
        let plan = AutoRenamePlan(
            rules: [.init(id: UUID(), name: "1", text: AutoRename.RuleText(find: " [tag]", replaceWith: "", includesFolders: true))],
            targets: [.init(id: UUID(), ruleIndex: 0, path: PlaceKey.spelling(of: shelf.path), includesSubfolders: false)]
        )
        func found() throws -> [[String]] {
            let renaming = AutoRenameScanner.examine(
                folder: shelf.path, recursive: false, plan: plan, takesSnapshots: false, isProtected: { _ in false }
            ).candidates.map(\.name)
            let books = try DirectoryBrowser.entries(in: shelf, sort: .default).filter { entry in
                FileSystem.onCurrentThread { ShelfFolderResolver.isBookEntry(entry, access: $0) }
            }.map(\.url.lastPathComponent)
            let smart = SmartLibraryScanner.scan(roots: [shelf.path], protectedPrefixes: []).books.map { ($0.path as NSString).lastPathComponent }
            return [renaming, books, smart].map { $0.sorted() }
        }
        #expect(try found() == Array(repeating: [done.lastPathComponent], count: 3))
        try FileManager.default.setAttributes([.creationDate: Date()], ofItemAtPath: half.path)
        let both = [done, half].map(\.lastPathComponent)
        #expect(try found() == Array(repeating: both, count: 3))
    }

    @Test("1.94 までが残した隠しの作業フォルダは、「隠しファイルを表示」で見える(.DS_Store は出さない)")
    func oldHiddenLeftoversAreListed() throws {
        try write("old", to: "folder/\(ReplaceBackupJournal.holderPrefix)1/a.txt")
        try write("x", to: "folder/.DS_Store")
        let folder = temporary.file("folder")
        #expect(try FileBrowserListing.entries(in: folder, includesHidden: true).map(\.url.lastPathComponent) == ["\(ReplaceBackupJournal.holderPrefix)1"])
        #expect(try FileBrowserListing.entries(in: folder).isEmpty)
    }
}
