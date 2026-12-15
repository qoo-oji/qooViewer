import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の窓口の実行者(`RecordExecutor`。2026-12-16、DB 操作の共通部品化の段 8 ―― 計画 docs/plans/db-stage8-executor-plan-2026-12-16.md
/// の表 6)。保存がメインの外で走ること、保存の時期(その場・`flush`・残った分は約 15 秒後)、待つ口、書いた順、表の手放し。
///
/// 開き直しを通すものはディスク上の使い捨てのストア(`DisposableStore`)で確かめる(写しではなくストアに残ったか)。
@MainActor
struct RecordExecutorTests {
    /// ストアから読書位置の行を (本の鍵, ページ) で読む(新しい容れ物と窓口で)。
    private func storedStates(_ store: DisposableStore) throws -> [String: Int] {
        let records = Records(container: try store.openCurrent())
        return Dictionary(uniqueKeysWithValues: records.all(ReadingStateRow.self).map { ($0.row.bookID, $0.row.lastPageIndex) })
    }

    @Test("flush されなかった deferred の書き込み(足す・直す・消す)は、すぐには保存されず、約 15 秒後に実行者が保存する")
    func deferredWritesAreSavedLater() async throws {
        let store = try DisposableStore("executor-save-later")
        let records = Records(container: try store.openCurrent())
        _ = records.all(ReadingStateRow.self)
        let saves = StoreSaveCounter(context: records.withStoreContextForTesting { $0 })
        let kept = records.insert(ReadingStateRow(bookID: "/books/kept"), deferred: true)
        let removed = records.insert(ReadingStateRow(bookID: "/books/removed"), deferred: true)
        records.update(ReadingStateRow.self, id: kept, deferred: true) { $0.lastPageIndex = 7 }
        records.delete([removed], deferred: true)
        // 待ち: 保存が約 15 秒後まで走らないことを見る(ビューアの予約の 0.4 秒より長く)。
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(saves.count == 0)
        let saved = await eventuallyHere { saves.count > 0 }
        #expect(saved)
        #expect(saves.count == 1)
        #expect(try storedStates(store) == ["/books/kept": 7])
    }

    @Test("保存はメインの外で走り、書き込みの口はメインで返る")
    func savesDoNotRunOnTheMainThread() throws {
        let library = try InMemoryLibrary(label: "executor-off-main")
        defer { library.close() }
        _ = library.records.all(BookmarkRow.self)
        let threads = SaveThreads(context: library.storeContext { $0 })
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 1, name: "1"))
        #expect(Thread.isMainThread)
        library.records.insert(BookmarkRow(bookID: "/books/a", pageIndex: 2, name: "2"), deferred: true)
        library.records.flush()
        #expect(library.records.waitForWrites())
        #expect(threads.onMain == [false, false])
    }

    @Test("deferred で 1 万行を積んでも、waitForWrites が全部を保存して true を返す(終了の口が呼ぶもの)")
    func waitForWritesSavesEverything() throws {
        let store = try DisposableStore("executor-wait")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert((0..<10_000).map { ReadingStateRow(bookID: "/books/\($0)", lastPageIndex: $0) }, deferred: true)
            #expect(records.waitForWrites())
        }
        let stored = try storedStates(store)
        #expect(stored.count == 10_000)
        #expect(stored["/books/9999"] == 9_999)
    }

    @Test("flush(実行者への保存の送り)は、実行者が手を離せない間もメインで返り、手が空くと保存される")
    func flushDoesNotWait() async throws {
        let configuration = ModelConfiguration(schema: QooViewerApp.modelSchema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: QooViewerApp.modelSchema, configurations: [configuration])
        let executor = RecordExecutor(container: container)
        _ = executor.load(ReadingStateRow.self)
        let saves = StoreSaveCounter(context: executor.withContext { $0 })
        // 実行者のキューを、合図があるまでメインの外から塞ぐ(待つ口はキューへ同期で入る)。
        let blocking = OneShotSignal()
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            executor.withContext { _ in
                blocking.fire()
                release.wait()
            }
        }
        #expect(await blocking.wait())
        executor.insert([(id: RecordID(value: UUID()), row: ReadingStateRow(bookID: "/books/a", lastPageIndex: 3))])
        executor.save()   // `Records.flush()` が呼ぶもの
        // ここまでメインが返ってきた(実行者は塞がったまま)。
        #expect(saves.count == 0)
        release.signal()
        let saved = await eventuallyHere { saves.count > 0 }
        #expect(saved)
        #expect(executor.withContext { (try? $0.fetchCount(FetchDescriptor<BookReadingState>())) ?? 0 } == 1)
    }

    @Test("2 つのビューアが同じ行の別々の欄を交互に 1,000 回書くと、開き直してもそれぞれの最後の値が残る(書いた順に書かれる)")
    func writesKeepTheirOrder() throws {
        let store = try DisposableStore("executor-order")
        do {
            let records = Records(container: try store.openCurrent())
            let id = records.insert(ReadingStateRow(bookID: "/books/a"))
            for step in 0..<1_000 {
                records.update(ReadingStateRow.self, id: id, deferred: true) { $0.lastPageIndex = step }
                records.update(ReadingStateRow.self, id: id, deferred: true) { $0.recordedPageCount = step * 2 }
                if step % 100 == 0 { records.flush() }
            }
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        let row = try #require(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row)
        #expect(row.lastPageIndex == 999)
        #expect(row.recordedPageCount == 1_998)
    }

    @Test("表を手放して読み直した後の書き込みは、読み直したモデルへ書かれる(開き直すと値がある)")
    func releaseDropsTheExecutorModels() throws {
        let store = try DisposableStore("executor-release")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 1))
            records.release(ReadingStateRow.self)
            let id = try #require(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.id)
            records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 5 }
            #expect(records.waitForWrites())
        }
        #expect(try storedStates(store) == ["/books/a": 5])
    }
}

/// 保存の知らせを受けたスレッドがメインだったか(受けた順)。
private final class SaveThreads: @unchecked Sendable {
    private let lock = NSLock()
    private var threads: [Bool] = []
    private var token: NSObjectProtocol?

    init(context: ModelContext) {
        token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] _ in
            guard let self else { return }
            let isMain = Thread.isMainThread
            lock.withLock { self.threads.append(isMain) }
        }
    }

    var onMain: [Bool] { lock.withLock { threads } }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}
