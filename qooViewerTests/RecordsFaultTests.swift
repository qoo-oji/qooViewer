import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の窓口(`Records`)の、読めなかった回と保存できなかった回の決まり(2026-12-17、計画
/// docs/plans/test-ports-and-sync-folder-plan-2026-12-17.md の表 1 の 1)。失敗は `RecordFaults` で起こす ―― 本物の失敗と同じ道を通る。
@MainActor
struct RecordsFaultTests {
    /// 失敗させるかを途中で切り替える(閉包は実行者のキューの上で読む)。
    private nonisolated final class FaultSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var isOn: Bool
        init(_ isOn: Bool) { self.isOn = isOn }
        var on: Bool {
            get { lock.withLock { isOn } }
            set { lock.withLock { isOn = newValue } }
        }
    }

    @Test("読めなかった回は空で答え、写しにせず、行を足さず、返した id の update は何もしない。読めるようになれば保存した行を読む(I17)")
    func fetchFailureIsNotCachedAndAddsNothing() throws {
        let store = try DisposableStore("records-fetch-fault")
        do {
            let records = Records(container: try store.openCurrent())
            records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 3))
            #expect(records.waitForWrites())
        }
        let failing = FaultSwitch(true)
        let faults = RecordFaults(failsFetch: { table in failing.on && table == String(describing: ReadingStateRow.self) })
        let records = Records(container: try store.openCurrent(), faults: faults)

        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").isEmpty)
        let id = records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 9))
        records.update(ReadingStateRow.self, id: id) { $0.lastPageIndex = 11 }
        #expect(records.waitForWrites())

        failing.on = false
        let rows = records.all(ReadingStateRow.self).map(\.row)
        #expect(rows.count == 1)
        #expect(rows.first?.lastPageIndex == 3)
    }

    @Test("保存できなかった回は waitForWrites が偽で、写しは書いた値のまま。次の保存でまた試し、開き直しても残る")
    func saveFailureKeepsTheCopyAndRetries() throws {
        let store = try DisposableStore("records-save-fault")
        do {
            let failing = FaultSwitch(true)
            let records = Records(container: try store.openCurrent(), faults: RecordFaults(failsSave: { failing.on }))
            records.insert(ReadingStateRow(bookID: "/books/a", lastPageIndex: 5))
            #expect(!records.waitForWrites())
            #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 5)

            failing.on = false
            #expect(records.waitForWrites())
        }
        let records = Records(container: try store.openCurrent())
        #expect(records.rows(ReadingStateRow.self, bookID: "/books/a").first?.row.lastPageIndex == 5)
    }
}
