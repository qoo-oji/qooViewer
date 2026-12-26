import Foundation
import Testing

@testable import qooViewer

/// 「置き換える」の退避の記録と起動時の復旧(Services/FileOperations/ReplaceBackupJournal.swift)。
///
/// 記録は**テストごとの一時フォルダ**に置く(本物の記録にも、ほかのテストの記録にも触れない)。
struct ReplaceBackupJournalTests {
    private let temporary: TemporaryDirectory
    private let journal: ReplaceBackupJournal
    private let journalURL: URL

    init() throws {
        temporary = try TemporaryDirectory("replace-journal")
        journalURL = temporary.file("journal/replace-backups.json")
        journal = ReplaceBackupJournal(document: .testFile(journalURL))
    }

    /// 置き換えの途中で落ちた状態そのもの: 元の項目は `.qooViewer-replace-<UUID>/<名前>` にあり、元の場所には何も無い。
    private func makeInterruptedReplace(named name: String = "a.txt", contents: String = "healthy") throws -> (backup: URL, target: URL) {
        let folder = try temporary.directory("folder-\(UUID().uuidString)")
        let holder = folder.appendingPathComponent("\(ReplaceBackupJournal.holderPrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: false)
        let backup = holder.appendingPathComponent(name)
        try Data(contents.utf8).write(to: backup)
        return (backup, folder.appendingPathComponent(name))
    }

    private func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    @Test("退避したまま落ちた項目を、次の起動で元の場所へ戻し、隠しフォルダも片付ける")
    func putsBackAnItemLeftBehind() async throws {
        let (backup, target) = try makeInterruptedReplace()
        try journal.record(backup: backup, target: target)

        // 窓口の口(表 3 の recoverAtLaunch)で戻す。
        #expect(await FileItems.recoverAtLaunch(journal: journal) == [.restored(target: target)])
        #expect(try read(target) == "healthy")
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path) == ["a.txt"])
        #expect(journal.pendingBackupCount() == 0)
        #expect(!FileManager.default.fileExists(atPath: journalURL.path), "空になった記録のファイルが残っている")
    }

    @Test("元の場所に何かあれば上書きせず、退避も記録も残す。邪魔が無くなれば次で戻る")
    func neverOverwritesAndRetriesLater() throws {
        let (backup, target) = try makeInterruptedReplace(contents: "old")
        try Data("new".utf8).write(to: target)
        try journal.record(backup: backup, target: target)

        let first = journal.recoverAll()
        guard case .orphaned(let reportedBackup, let reportedTarget, _)? = first.first else {
            Issue.record("上書きを避けたことが報告されていない: \(first)")
            return
        }
        #expect(reportedBackup == backup)
        #expect(reportedTarget == target)
        #expect(try read(target) == "new")
        #expect(try read(backup) == "old")
        #expect(journal.pendingBackupCount() == 1)

        try FileManager.default.removeItem(at: target)
        #expect(journal.recoverAll() == [.restored(target: target)])
        #expect(try read(target) == "old")
    }

    @Test("退避が既に無ければ記録だけを捨て、空の隠しフォルダを片付ける")
    func dropsRecordsWhoseBackupIsGone() throws {
        let (backup, target) = try makeInterruptedReplace()
        try FileManager.default.removeItem(at: backup)
        try journal.record(backup: backup, target: target)

        #expect(journal.recoverAll() == [.alreadyClean])
        #expect(journal.recoverAll().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path).isEmpty)
    }

    @Test("退避先のボリュームが外れているなら、無いとは見なさず記録を残して黙る")
    func keepsRecordsWhoseVolumeIsNotMounted() throws {
        // 2026-09-14 の監査で発見: 外れたボリューム上の退避は lstat が ENOENT なので、以前は「片付いていた」として記録を捨てた。
        let volume = "/Volumes/qooViewerTest-unmounted-\(UUID().uuidString)"
        let backup = URL(fileURLWithPath: "\(volume)/folder/\(ReplaceBackupJournal.holderPrefix)\(UUID().uuidString)/a.txt")
        let target = URL(fileURLWithPath: "\(volume)/folder/a.txt")
        try journal.record(backup: backup, target: target)

        #expect(journal.recoverAll() == [.unreachable(backup: backup)])
        #expect(journal.pendingBackupCount() == 1)
        #expect(ReplaceBackupRecovery.notices(for: [.unreachable(backup: backup)]).isEmpty, "外付けを繋がずに起動するたびに警告しない")
    }

    @Test("記録が壊れていても落ちず、壊れたファイルの写しを隣に 1 つだけ残す")
    func corruptRecordIsPreserved() throws {
        let folder = journalURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: journalURL)

        #expect(journal.recoverAll().isEmpty)
        #expect(journal.recoverAll().isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("replace-backups.unreadable-") && $0.hasSuffix(".json") }
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: folder.appendingPathComponent(try #require(kept.first))) == Data("not json".utf8))
    }

    // MARK: - 知らせる内容

    @Test("戻せたものは知らせ、戻せなかったものは警告にする。片付いていただけなら何も出さない")
    func noticesForOutcomes() {
        let target = URL(fileURLWithPath: "/NoSuchVolume/folder/a.txt")
        let backup = URL(fileURLWithPath: "/NoSuchVolume/folder/.qooViewer-replace-1/b.txt")
        #expect(ReplaceBackupRecovery.notices(for: [.alreadyClean]).isEmpty)
        let notices = ReplaceBackupRecovery.notices(for: [
            .restored(target: target), .orphaned(backup: backup, target: target, reason: "reason"), .alreadyClean,
        ])
        #expect(notices.map(\.isWarning) == [false, true])
        #expect(notices[0].message.contains(target.path))
        // 戻せなかった項目は置き換え先の場所で書く(退避の隠しフォルダのパスは長くて読めない ―― 2026-10-24)。
        #expect(notices[1].message.contains(target.path))
        #expect(!notices[1].message.contains(backup.path))
    }
}
