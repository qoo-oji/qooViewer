import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 保存先の部品 (a) SwiftData(`SwiftDataStorage`)と、5 つの窓口がそれを通して保存の失敗を残すこと(2026-12-07、保存データの読み書きの共通化の段 1 ――
/// 仕様 docs/plans/db-access-spec-2026-12-07.md の M5(a)・R10・R11・V3、表 D の D-28。作業表 docs/plans/db-access-stage1-worktable-2026-12-07.md)。
///
/// 部品そのものを確かめるので、保存先(`ModelContext`・`@Model` の型)に直に触る(仕様 M7 が許す「保存先の形を確かめるテスト」)。
@MainActor
struct SwiftDataStorageTests {
    // MARK: - 部品

    @Test("全件の読み出しは絞らない: 本の ID の違う行も全部返し、読めたときは nil にしない")
    func fetchAllReturnsEveryRowUnfiltered() throws {
        let library = try InMemoryLibrary(label: "storage-fetch")
        defer { library.close() }
        let storage = SwiftDataStorage(context: library.context, ownerName: "Probe")
        for (index, bookID) in ["/架空/a.zip", "/架空/b.zip", "/架空/a.zip"].enumerated() {
            library.context.insert(Bookmark(bookID: bookID, pageIndex: index, pageKey: nil, name: "p\(index)"))
        }
        let fetched = try #require(storage.fetchAll(Bookmark.self))
        #expect(fetched.count == 3)
        #expect(storage.all(Bookmark.self).count == 3)
        #expect(Set(fetched.map(\.bookID)) == ["/架空/a.zip", "/架空/b.zip"])
    }

    @Test("保存の失敗は持ち主の名前と操作の名前を付けて残し、次の成功で消える(R11)")
    func saveRecordsFailureAndClearsOnSuccess() throws {
        let failing = try InMemoryLibrary(label: "storage-failing", allowsSave: false)
        defer { failing.close() }
        let storage = SwiftDataStorage(context: failing.context, ownerName: "Probe")
        failing.context.insert(Bookmark(bookID: "/架空/c.zip", pageIndex: 0, pageKey: nil, name: "p"))
        let saved = storage.save("op()")
        #expect(!saved)
        let message = try #require(storage.lastSaveErrorMessage)
        #expect(message.hasPrefix("qooViewer: Probe.op() failed: "))

        let library = try InMemoryLibrary(label: "storage-ok")
        defer { library.close() }
        let working = SwiftDataStorage(context: library.context, ownerName: "Probe")
        library.context.insert(Bookmark(bookID: "/架空/d.zip", pageIndex: 0, pageKey: nil, name: "p"))
        _ = working.saveAfter("first()") { throw ProbeError.refused }
        #expect(working.lastSaveErrorMessage?.hasPrefix("qooViewer: Probe.first() failed: ") == true)
        #expect(library.context.hasChanges, "変更が投げたら保存しない")
        let savedAfterwards = working.save("second()")
        #expect(savedAfterwards)
        #expect(working.lastSaveErrorMessage == nil)
        #expect(!library.context.hasChanges)
    }

    private enum ProbeError: Error { case refused }

    // MARK: - 5 つの窓口(V3)

    @Test("失敗する保存先で、6 つの窓口がそれぞれ保存の失敗を残す(V3。以前はブックマーク・コレクション・同定の記録が黙って捨て、読書位置は窓口が無かった)")
    func everyStoreRecordsItsSaveFailure() throws {
        let library = try InMemoryLibrary(label: "storage-v3", allowsSave: false)
        defer { library.close() }
        let book = SamplePages.book(sortKeys: ["001.jpg", "002.jpg"])

        library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: "001.jpg", name: "しおり")
        library.layouts.setContrastCorrectionEnabled(for: book, true)
        library.metadata.upsert(bookID: book.id, values: BookMetadataValues(title: "題"))
        library.collections.createLibrary(name: "グループ")
        library.fileRecords.register(
            FileRegistration.Facts(path: "/架空/storage-v3/book.zip", isDirectory: false, bookmark: nil, node: nil),
            saving: true)
        // 読書位置の窓口(段 2)。保存は 0.4 秒のまとめを閉じるときに確定させる経路で。
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: "/架空/storage-v3/reading.zip"))
        library.readingStates.scheduleSave()
        library.readingStates.flushPendingSave()

        // 窓口の名前に加えて、今の操作の名前まで見る(失敗する保存先では初めの失敗 ―― CollectionStore を作ったときの既定のグループ ―― の
        // 変更が残り、以後の保存がすべて失敗する。窓口の名前だけだと、作ったときの文が残っているだけでも通ってしまう ―― 2026-12-08 のレビュー R1-6)。
        let expected: [(String, String?)] = [
            ("qooViewer: BookmarkStore.addBookmark() failed: ", library.bookmarks.lastSaveErrorMessage),
            ("qooViewer: LayoutStore.save() for bookID=\(book.id) failed: ", library.layouts.lastSaveErrorMessage),
            ("qooViewer: BookMetadataStore.save() for bookID=\(book.id) failed: ", library.metadata.lastSaveErrorMessage),
            ("qooViewer: CollectionStore.save() failed: ", library.collections.lastSaveErrorMessage),
            ("qooViewer: FileRecordStore.save() failed: ", library.fileRecords.lastSaveErrorMessage),
            ("qooViewer: ReadingStateStore.save() failed: ", library.readingStates.lastSaveErrorMessage),
        ]
        for (prefix, message) in expected {
            let recorded = message ?? ""
            #expect(recorded.hasPrefix(prefix), "\(prefix) で始まっていない: \(recorded)")
        }
    }

    /// 失敗の文を消すのは部品(`saveRecordsFailureAndClearsOnSuccess` が確かめる)。ここは 5 つの窓口が成功の後に文を持たないことだけを見る
    /// (新しいストアの文は初めから nil なので「消える」ことは示さない ―― 2026-12-08 のレビュー R1-5)。
    @Test("保存できる保存先では、6 つの窓口の書き込みの後に失敗の文が残らない")
    func everyStoreHasNoMessageAfterASuccessfulSave() throws {
        let library = try InMemoryLibrary(label: "storage-v3-ok")
        defer { library.close() }
        let book = SamplePages.book(sortKeys: ["001.jpg", "002.jpg"])

        library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: "001.jpg", name: "しおり")
        library.layouts.setContrastCorrectionEnabled(for: book, true)
        library.metadata.upsert(bookID: book.id, values: BookMetadataValues(title: "題"))
        library.collections.createLibrary(name: "グループ")
        library.fileRecords.register(
            FileRegistration.Facts(path: "/架空/storage-v3-ok/book.zip", isDirectory: false, bookmark: nil, node: nil),
            saving: true)
        _ = library.readingStates.create(ReadingStateStore.Value(bookID: "/架空/storage-v3-ok/reading.zip"))
        library.readingStates.scheduleSave()
        library.readingStates.flushPendingSave()

        #expect(library.bookmarks.lastSaveErrorMessage == nil)
        #expect(library.readingStates.lastSaveErrorMessage == nil)
        #expect(library.layouts.lastSaveErrorMessage == nil)
        #expect(library.metadata.lastSaveErrorMessage == nil)
        #expect(library.collections.lastSaveErrorMessage == nil)
        #expect(library.fileRecords.lastSaveErrorMessage == nil)
        #expect(!library.context.hasChanges)
    }
}
