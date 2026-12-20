import Foundation
import Testing

@testable import qooViewer

/// **本物のゴミ箱**(`NSWorkspace.recycle`・`FileManager.trashItem`)の経路を、使い捨てボリュームの中だけで確かめる
/// (2026-12-18 の網羅の点検、利用者の判断)。テストは本物のゴミ箱に触らない規約の、唯一の例外。
///
/// 使い捨てボリュームのゴミ箱は、そのボリュームの `.Trashes`(テストの前に付けて後で外すボリューム)。利用者の `~/.Trash` には
/// 入らない。念のため、送る口は**ボリュームの外の項目を断り**、ゴミ箱の中の場所がボリュームの中であることも確かめ、送った項目は
/// テストの終わりに消す。
struct DisposableVolumeTrashTests {
    /// 本物のゴミ箱の口(`FileOperationEnvironment.live`)を、`volume` の中の項目だけに限って使う。退避の記録はこのテストの一時フォルダ。
    private static func realTrash(confinedTo volume: DisposableVolume, journalIn temporary: TemporaryDirectory) -> FileOperationEnvironment {
        let root = volume.mountPoint.standardizedFileURL.path + "/"
        let live = FileOperationEnvironment.live
        var environment = live
        environment.hasTrash = { url, access in isUnder(url, root) && live.hasTrash(url, access) }
        environment.recycle = { urls in
            guard urls.allSatisfy({ isUnder($0, root) }) else {
                return ([:], ItemProblem(foundationError: CocoaError(.fileWriteNoPermission)))
            }
            return await live.recycle(urls)
        }
        environment.trashItemSynchronously = { url, access in isUnder(url, root) ? live.trashItemSynchronously(url, access) : nil }
        environment.replaceJournal = ReplaceBackupJournal(
            document: DocumentRef(folder: DocumentFolder(testRoot: temporary.file("journal")), name: "replace-backups.json"))
        return environment
    }

    /// `url` が `root`(末尾に `/` の付いたマウント先)の下か。ゴミ箱の口の閉包はメインの外で呼ばれるので nonisolated。
    private nonisolated static func isUnder(_ url: URL, _ root: String) -> Bool {
        url.standardizedFileURL.path.hasPrefix(root)
    }

    private static func isInside(_ url: URL?, _ volume: DisposableVolume) -> Bool {
        guard let url else { return false }
        return url.standardizedFileURL.path.hasPrefix(volume.mountPoint.standardizedFileURL.path + "/")
    }

    @Test("ゴミ箱へ送ると、ボリュームのゴミ箱に入り、戻すと元の場所へ帰る(NSWorkspace.recycle)")
    func trashAndRestoreThroughTheRealTrash() async throws {
        let temporary = try TemporaryDirectory("real-trash")
        let volume = try #require(DisposableVolume.make(.apfs, "real-trash"))
        let items = FileItems(environment: Self.realTrash(confinedTo: volume, journalIn: temporary))
        // 名前は一意に: ボリュームとその `.Trashes` はほかのテストと共有で、同じ名前が並んで入ると Finder 式に改名される
        // (2026-12-18 の CI で、下の置き換えのテストと同時に「a.txt」を送って時刻付きの名前になった)。
        let file = volume.file("sent-\(UUID().uuidString).txt")
        try Data("sent".utf8).write(to: file)

        let outcome = try await items.moveToTrash([file])
        let receipt = try #require(outcome.receipts.first)
        defer { if let trashed = receipt.trashURL { try? FileManager.default.removeItem(at: trashed) } }
        #expect(outcome.failures.isEmpty)
        #expect(Self.isInside(receipt.trashURL, volume), "ゴミ箱の中の場所は使い捨てボリュームの中")
        #expect(receipt.identity != nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let restored = await items.restoreFromTrash(outcome.receipts)
        #expect(restored.restored == [file])
        #expect(try String(contentsOf: file, encoding: .utf8) == "sent")
        withExtendedLifetime(volume) {}
    }

    @Test("送る口はボリュームの外の項目を断る(このテストの囲いそのもの)")
    func theConfinedTrashRefusesItemsOutsideTheVolume() async throws {
        let temporary = try TemporaryDirectory("real-trash-outside")
        let volume = try #require(DisposableVolume.make(.apfs, "real-trash-outside"))
        let items = FileItems(environment: Self.realTrash(confinedTo: volume, journalIn: temporary))
        let outside = temporary.file("outside.txt")
        try Data("x".utf8).write(to: outside)
        await #expect(throws: (any Error).self) { _ = try await items.moveToTrash([outside]) }
        #expect(FileManager.default.fileExists(atPath: outside.path))
        withExtendedLifetime(volume) {}
    }

    @Test("「置き換える」は、置き換えた元をボリュームのゴミ箱へ送る(FileManager.trashItem)。退避の隠しフォルダも記録も残らない")
    func replaceSendsTheReplacedItemToTheRealTrash() async throws {
        let temporary = try TemporaryDirectory("real-trash-replace")
        let volume = try #require(DisposableVolume.make(.apfs, "real-trash-replace"))
        let environment = Self.realTrash(confinedTo: volume, journalIn: temporary)
        let items = FileItems(environment: environment)
        // 名前は一意に(上のテストのコメントのとおり、ゴミ箱はほかのテストと共有)。
        let name = "replaced-\(UUID().uuidString).txt"
        let source = try volume.directory("src").appendingPathComponent(name)
        try Data("new".utf8).write(to: source)
        let destination = try volume.directory("dst")
        try Data("old".utf8).write(to: destination.appendingPathComponent(name))

        let outcome = try await items.transfer([source], to: destination, .copy, options: .init(conflictPolicy: .replace))
        let receipt = try #require(outcome.receipts.first)
        let replaced = try #require(receipt.replacedItemInTrash)
        defer { try? FileManager.default.removeItem(at: replaced) }
        #expect(outcome.failures.isEmpty)
        #expect(Self.isInside(replaced, volume), "置き換えた元は使い捨てボリュームのゴミ箱")
        #expect(replaced.lastPathComponent == name, "ゴミ箱には元の名前で入る")
        #expect(try String(contentsOf: replaced, encoding: .utf8) == "old")
        #expect(try String(contentsOf: destination.appendingPathComponent(name), encoding: .utf8) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == [name])
        #expect(environment.replaceJournal.pendingBackupCount() == 0)
        withExtendedLifetime(volume) {}
    }

    /// ゴミ箱が元と別のボリュームにある場合(ネットワークのホームなど)の戻し方。ゴミ箱の代わりを起動ボリュームの一時フォルダに置き、
    /// 元の場所を使い捨てボリュームにして、改名では戻せない(EXDEV)経路を通す。本物のゴミ箱は使わない。
    @Test("ゴミ箱が別のボリュームなら写して戻す。元の場所に別の項目があれば上書きしない")
    func restoreAcrossVolumes() async throws {
        let temporary = try TemporaryDirectory("restore-across")
        let volume = try #require(DisposableVolume.make(.apfs, "restore-across"))
        let items = FileItems(environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")))
        func receipt(_ name: String, _ text: String) throws -> TrashReceipt {
            let trashed = temporary.file("PseudoTrash/\(name)")
            try Data(text.utf8).write(to: trashed)
            let identity = FileSystem.onCurrentThread { FileIdentity.of(trashed, access: $0) }
            return TrashReceipt(originalURL: volume.file(name), trashURL: trashed, identity: identity)
        }

        let returning = try receipt("back.txt", "trashed")
        let restored = await items.restoreFromTrash([returning])
        #expect(restored.restored == [volume.file("back.txt")])
        #expect(try String(contentsOf: volume.file("back.txt"), encoding: .utf8) == "trashed")
        #expect(!FileManager.default.fileExists(atPath: temporary.file("PseudoTrash/back.txt").path))

        let blocked = try receipt("taken.txt", "trashed")
        try Data("newer".utf8).write(to: volume.file("taken.txt"))
        let refused = await items.restoreFromTrash([blocked])
        #expect(refused.restored.isEmpty)
        #expect(refused.failures.count == 1)
        #expect(try String(contentsOf: volume.file("taken.txt"), encoding: .utf8) == "newer")
        #expect(FileManager.default.fileExists(atPath: temporary.file("PseudoTrash/taken.txt").path), "戻せなかった項目はゴミ箱に残す")
        withExtendedLifetime(volume) {}
    }
}
