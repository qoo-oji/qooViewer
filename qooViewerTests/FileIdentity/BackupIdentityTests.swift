import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 保存データの書き出し・読み込みを同定の記録の上へ移した後(計画 docs/plans/file-identity-plan-2026-12-06.md §10 = 段 8a)。
/// 書き出しの識別子は記録の番号・書き出しは何も書き換えない・読み込みは記録の番号 → パスの順で場所を求め、見つけた本を登録し、
/// ゴミ箱の中の本は読み込まない。
@MainActor
struct BackupIdentityTests {
    private func register(_ url: URL, in library: InMemoryLibrary) async throws -> FileRegistration.Facts {
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(url, makesBookmark: true) { return facts }
            return nil
        }
        let registered = try #require(facts)
        library.fileRecords.register(registered)
        return registered
    }

    private func readingStatesOnly() -> LibraryImportExportService.ImportPolicies {
        var policies = LibraryImportExportService.ImportPolicies.all(.ignore)
        policies.readingStates = .merge
        return policies
    }

    @Test("書き出しの識別子は同定の記録の番号(デバイス番号は 0)。記録の無い本は書かない。書き出しは記録も行も書き換えない")
    func exportWritesIdentifiersFromTheRecords() async throws {
        let library = try InMemoryLibrary(label: "backup-identity-export")
        defer { library.close() }
        let temporary = try TemporaryDirectory("backup-identity-export")
        let recorded = temporary.file("recorded.cbz"), unrecorded = temporary.file("unrecorded.cbz")
        for url in [recorded, unrecorded] { try Data("x".utf8).write(to: url) }
        let facts = try await register(recorded, in: library)
        let node = try #require(facts.node, "テストの一時フォルダは番号が永続するボリューム(APFS)")
        for url in [recorded, unrecorded] {
            library.context.insert(BookReadingState(bookID: url.path, lastPageIndex: 1))
            library.metadata.upsert(bookID: url.path, values: BookMetadataValues(title: url.lastPathComponent))
        }
        try library.context.save()
        let saves = library.fileRecords.saveCount

        let (file, _) = await library.buildExportFile(.everything)

        let states = try #require(file.readingStates)
        let recordedState = try #require(states.first { $0.bookID == recorded.path })
        #expect(recordedState.inodeNumber == node.inodeNumber)
        #expect(recordedState.volumeUUID == node.volumeUUID)
        #expect(recordedState.volumeDeviceNumber == 0)
        let unrecordedState = try #require(states.first { $0.bookID == unrecorded.path })
        #expect(unrecordedState.inodeNumber == nil && unrecordedState.volumeUUID == nil)
        let metadata = try #require(file.metadata?.first { $0.bookID == recorded.path })
        #expect(metadata.inodeNumber == node.inodeNumber)
        #expect(library.fileRecords.saveCount == saves, "書き出しで記録を保存した")
        #expect(library.fileRecords.probe(forPath: unrecorded.path) == nil, "書き出しで記録を作った")
        #expect(library.metadata.metadata(forBookID: unrecorded.path)?.inodeNumber == nil, "書き出しで行へ書き足した")
    }

    @Test("読み込みは記録の番号で引く: 書き出した後に名前を変えた本も、同じ Mac へ読み込めば今の場所へ付く")
    func importFindsRenamedBooksByTheRecordNumber() async throws {
        let library = try InMemoryLibrary(label: "backup-identity-renamed")
        defer { library.close() }
        let temporary = try TemporaryDirectory("backup-identity-renamed")
        let old = temporary.file("old.cbz")
        try Data("x".utf8).write(to: old)
        _ = try await register(old, in: library)
        library.context.insert(BookReadingState(bookID: old.path, lastPageIndex: 4))
        try library.context.save()
        let (file, _) = await library.buildExportFile(.everything)
        for state in try library.context.fetch(FetchDescriptor<BookReadingState>()) { library.context.delete(state) }
        try library.context.save()
        let new = temporary.file("new.cbz")
        try FileManager.default.moveItem(at: old, to: new)

        _ = await library.apply(file, policies: readingStatesOnly())

        let states = try library.context.fetch(FetchDescriptor<BookReadingState>())
        #expect(states.map { MountTable.normalized($0.bookID) } == [FileIdentityChecks.canonicalPath(of: new) ?? new.path])
        #expect(states.first?.lastPageIndex == 4)
    }

    @Test("番号が合わない(別の Mac の)JSON はパスで付き、見つけた本は記録へ登録する。ゴミ箱の中の本は読み込まない")
    func importFallsBackToPathsRegistersAndRefusesTrash() async throws {
        let library = try InMemoryLibrary(label: "backup-identity-path")
        defer { library.close() }
        let temporary = try TemporaryDirectory("backup-identity-path")
        let present = temporary.file("present.cbz"), gone = temporary.file("gone.cbz")
        try Data("x".utf8).write(to: present)
        let trashed = try temporary.directory(".Trash").appendingPathComponent("trashed.cbz")
        try Data("x".utf8).write(to: trashed)
        var file = QooLibraryExportFile()
        file.readingStates = [present, gone, trashed].map { url in
            ExportedBookReadingState(
                bookID: url.path, inodeNumber: 12_345, volumeDeviceNumber: 0, volumeUUID: "OTHER-MAC-VOLUME",
                lastPageIndex: 2, lastPageKey: nil, displayMode: "", readingDirection: "", scalingMode: "",
                updatedAt: Date(), recordedPageCount: nil, recordedSourceModificationDate: nil, recordedSourceFileSize: nil,
                isAtLastPage: nil)
        }
        let saves = library.fileRecords.saveCount

        _ = await library.apply(file, policies: readingStatesOnly())

        let bookIDs = Set(try library.context.fetch(FetchDescriptor<BookReadingState>()).map { MountTable.normalized($0.bookID) })
        let presentPath = FileIdentityChecks.canonicalPath(of: present) ?? present.path
        #expect(bookIDs == [presentPath, MountTable.normalized(gone.path)], "見つからない本はパスのまま、ゴミ箱の中は読み込まない")
        #expect(library.fileRecords.probe(forPath: presentPath)?.bookmark != nil, "見つけた本を登録していない")
        #expect(library.fileRecords.probe(forPath: trashed.path) == nil)
        #expect(library.fileRecords.saveCount == saves + 1, "登録の保存はまとめて 1 回")
    }
}
