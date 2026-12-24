import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 書き込みを記録するか(`Recording`、2026-12-16、要求 Q38。計画 .claude/plans/write-permission-plan-2026-12-16.md の表 6)。
///
/// シークレットフォルダの一覧はアプリの一覧(共有の状態)に触らず、`Recording.$secretFoldersForTesting` で渡す。
@MainActor
struct RecordingTests {
    private static let secret = SecretFolderStore.Matcher(["/架空/秘密"])

    private func reopen(_ store: DisposableStore) throws -> (ModelContainer, Records) {
        let container = try store.openCurrent()
        return (container, Records(container: container))
    }

    @Test("判定は記録を残さない本と、書く瞬間のシークレットフォルダの一覧で決まる(足した直後・外した直後も)")
    func judgesSecretFolderAtWriteTime() {
        let inside = "/架空/秘密/本.zip", outside = "/架空/普通/本.zip"
        #expect(Recording.of(bookID: outside, leavesNoRecord: true) == .discarded)
        Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher([])) {
            #expect(Recording.of(bookID: inside, leavesNoRecord: false) == .kept)
        }
        Recording.$secretFoldersForTesting.withValue(Self.secret) {
            #expect(Recording.of(bookID: inside, leavesNoRecord: false) == .discarded)
            #expect(Recording.of(bookID: outside, leavesNoRecord: false) == .kept)
            #expect(Recording.of(bookID: outside, leavesNoRecord: true) == .discarded)
        }
        // 外した直後(一覧が空に戻った)は、同じ本でも記録する。
        Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher([])) {
            #expect(Recording.of(bookID: inside, leavesNoRecord: false) == .kept)
        }
    }

    @Test("`.discarded` の insert は行も記録も足さず、返した id の update は何もしない。`.discarded` の update は値を変えない")
    func discardedRowsAreNotWritten() throws {
        let store = try DisposableStore("recording-rows")
        do {
            let (_, records) = try reopen(store)
            let anchors = BookRowAnchors(bookmarkData: Data([0x01]))
            let ghost = records.insert(BookmarkRow(bookID: "/架空/秘密/本.zip", pageIndex: 1, name: "1"), anchors: anchors,
                                       recording: .discarded)
            let ghosts = records.insert([ReadingStateRow(bookID: "/架空/秘密/本.zip")], recording: .discarded)
            #expect(records.all(BookmarkRow.self).isEmpty && records.all(ReadingStateRow.self).isEmpty)
            #expect(records.all(ItemRecordRow.self).isEmpty)
            records.update(BookmarkRow.self, id: ghost, recording: .kept) { $0.name = "書いた" }
            records.update(ReadingStateRow.self, id: ghosts[0], recording: .kept) { $0.lastPageIndex = 3 }
            #expect(records.all(BookmarkRow.self).isEmpty && records.all(ReadingStateRow.self).isEmpty)

            let kept = records.insert(BookmarkRow(bookID: "/架空/普通/本.zip", pageIndex: 1, name: "元"), anchors: anchors,
                                      recording: .kept)
            records.update(BookmarkRow.self, id: kept, recording: .discarded) { $0.name = "変えた" }
            #expect(records.all(BookmarkRow.self).map(\.row.name) == ["元"])
            #expect(records.waitForWrites())
        }
        // 保存して開き直しても、記録しなかった行は無い。
        let (_, records) = try reopen(store)
        #expect(records.all(BookmarkRow.self).map(\.row.bookID) == ["/架空/普通/本.zip"])
        #expect(records.all(ReadingStateRow.self).isEmpty)
    }

    @Test("`.discarded` の register・backfill は同定の記録を作らず、変えない")
    func discardedRecordsAreNotWritten() throws {
        let library = try InMemoryLibrary(label: "recording-item-records")
        defer { library.close() }
        let items = ItemRecords(records: library.records)
        let anchors = BookRowAnchors(bookmarkData: Data([0x02]))
        #expect(!items.register("/架空/秘密/本.zip", anchors: anchors, owner: .history, recording: .discarded))
        #expect(!items.register(["/架空/秘密/別.zip": anchors], owner: .history, recording: .discarded))
        #expect(library.records.all(ItemRecordRow.self).isEmpty)

        items.register("/架空/普通/本.zip", anchors: anchors, owner: .history, recording: .kept)
        let identifier = FileNodeIdentifier(inodeNumber: 12345, volumeDeviceNumber: 16777220)
        items.backfill("/架空/普通/本.zip", identifier: identifier, recording: .discarded)
        #expect(items.anchorsNow(for: ["/架空/普通/本.zip"])["/架空/普通/本.zip"]?.fileNodeIdentifier == nil)
        items.backfill("/架空/普通/本.zip", identifier: identifier, recording: .kept)
        #expect(items.anchorsNow(for: ["/架空/普通/本.zip"])["/架空/普通/本.zip"]?.fileNodeIdentifier == identifier)
    }

    @Test("`.discarded` の write・saveLatest は文書を書かない(終わりの知らせは返す)")
    func discardedDocumentsAreNotWritten() async throws {
        let temporary = try TemporaryDirectory("recording-documents")
        let folder = DocumentFolder(testRoot: temporary.file("documents"))
        try folder.write(Data([0x01]), as: "a.json", recording: .discarded)
        #expect(!folder.exists("a.json"))

        let finished = OneShotSignal()
        folder.saveLatest("b.json", recording: .discarded, make: { _ in .write(Data([0x02])) }, done: { _ in finished.fire() })
        #expect(await finished.wait())
        #expect(!folder.exists("b.json"))

        try folder.write(Data([0x03]), as: "a.json", recording: .kept)
        #expect(folder.read("a.json") == Data([0x03]))
    }
}
