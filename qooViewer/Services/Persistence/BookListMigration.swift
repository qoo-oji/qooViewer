import Foundation

/// 本ごとの 3 つの一覧を、以前の置き場(UserDefaults の 2 つの鍵と corpus.json)から行の窓口の表へ移す(2026-12-16、DB 段 11。
/// 計画 docs/plans/db-stage11-book-lists-plan-2026-12-16.md の表 1 の 4)。移し替えは窓口の中で閉じ、外に出るのはきっかけ 1 つ
/// (`AppStores` の組み立て。3 つのストアを作る前、`ItemRecords.migrateIfNeeded` の直後)。
///
/// 表ごとに、表が空で元があるときだけ移し、**元は移したかどうかに関わらず消す**(残すと、表を空にした後の起動でやり直さないための印が
/// 要る。古いアプリは新しい表を知らずに落とすので、元を残しても戻り道にならない)。起動の組み立ての中でメインで同期(以前の corpus.json の
/// 起動の読み込みと同じ所。段 8 で依頼者が残すと決めた起動の読み込み)。
nonisolated enum BookListMigration {
    /// 以前の履歴の置き場(並び・パス・フォルダか。2026-12-13 より前はブックマークも)。
    static let historyKey = "recentBookEntries"
    /// v1.20 より前の履歴の置き場(ブックマークの配列だけ)。パスが無いので移さない(計画の表 2 の 2)。
    static let legacyHistoryKey = "recentBookBookmarks"
    /// 以前のライブラリ機能が OFF の間にレイアウトが変わった本の置き場。
    static let coverRedoKey = "qooViewer.collections.booksChangedWhileLibraryDisabled"

    /// 以前の履歴の 1 件(UserDefaults の JSON の形のまま)。
    private struct StoredHistoryEntry: Decodable {
        var bookmark: Data?
        var path: String
        var isDirectory: Bool
    }

    @MainActor
    static func migrateIfNeeded(records: Records, settings: SavedSettings) {
        migrateHistory(records: records, settings: settings)
        migrateCoverRedo(records: records, settings: settings)
    }

    /// 履歴。ブックマークは記録(`ItemRecords`)がまだブックマークを持たない鍵にだけ移す(先に移した 4 つの表の記録のほうが新しい ――
    /// 以前の `RecentFilesStore.adoptLegacyBookmarks` と同じ決まり)。並びは今から 1 秒ずつ前の時刻にして保つ。
    @MainActor
    private static func migrateHistory(records: Records, settings: SavedSettings) {
        let stored = settings.decoded([StoredHistoryEntry].self, forKey: historyKey)
        let hasLegacy = (settings.value(forKey: legacyHistoryKey) as [Data]?) != nil
        guard stored != nil || hasLegacy else { return }
        defer {
            settings.remove(forKey: historyKey)
            settings.remove(forKey: legacyHistoryKey)
        }
        guard let stored, records.all(RecentBookRow.self).isEmpty else { return }
        var seen: Set<String> = []
        let entries = stored.filter { !$0.path.isEmpty && seen.insert($0.path).inserted }
        guard !entries.isEmpty else { return }
        let known = ItemRecords(records: records).anchorsNow(for: entries.map(\.path))
        let now = Date()
        var rows: [RecentBookRow] = []
        var anchors: [String: BookRowAnchors?] = [:]
        for (index, entry) in entries.enumerated() {
            rows.append(RecentBookRow(bookID: entry.path, openedAt: now.addingTimeInterval(-Double(index)), isDirectory: entry.isDirectory))
            let lacks = known[entry.path]?.bookmarkData == nil
            anchors.updateValue(lacks ? entry.bookmark.map { BookRowAnchors(bookmarkData: $0) } : nil, forKey: entry.path)
        }
        records.insert(rows, anchors: anchors)
    }

    @MainActor
    private static func migrateCoverRedo(records: Records, settings: SavedSettings) {
        guard let bookIDs = settings.value(forKey: coverRedoKey) as [String]? else { return }
        defer { settings.remove(forKey: coverRedoKey) }
        guard records.all(CoverRedoRow.self).isEmpty else { return }
        var seen: Set<String> = []
        records.insert(bookIDs.filter { seen.insert($0).inserted }.map { CoverRedoRow(bookID: $0) })
    }
}
