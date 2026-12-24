import Foundation

/// 本ごとの 3 つの一覧を、以前の置き場(UserDefaults の 2 つの鍵と corpus.json)から行の窓口の表へ移す(2026-12-16、DB 段 11。
/// 計画 .claude/plans/db-stage11-book-lists-plan-2026-12-16.md の表 1 の 4)。移し替えは窓口の中で閉じ、外に出るのはきっかけ 1 つ
/// (`AppStores` の組み立て。履歴と表紙の作り直しは 3 つのストアを作る前、`ItemRecords.migrateIfNeeded` の直後。corpus.json は
/// 組み立ての後の起動の仕事の初めで、母体を読む・書く所 ―― 名前の読みだけの行の片付けとメタデータ生成 ―― より前)。
///
/// 表ごとに、表が空で元があるときだけ移し、**元は移したかどうかに関わらず消す**(残すと、表を空にした後の起動でやり直さないための印が
/// 要る。古いアプリは新しい表を知らずに落とすので、元を残しても戻り道にならない)。ただし**表を読めなかった回と、移した行を保存できな
/// かった回は元を残す**(次の起動でやり直す。読めなかった表は空と答え、足した行は書かれない ―― 元を消すと履歴がそのまま失われた。
/// 2026-12-17 のレビュー)。保存は移した行があるときだけ待つ(下書きの移行と同じ)。corpus.json を読む・消すのはメインの外(2026-12-17 までは
/// 組み立ての中でメインで同期に読んでいた ―― 計画 .claude/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。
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

    /// 以前の corpus.json の形。
    private struct StoredCorpus: Decodable, Sendable {
        var version: Int
        var collectionBookIDs: [String]
        var smartLibrary: [String: [String]]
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
        // 記録の表も読めること: 履歴のブックマークは記録へ移す(読めない回に移すと行だけ移り、元を消してブックマークを失う)。
        guard stored != nil || hasLegacy, records.isReadable(ItemRecordRow.self),
              let existing = records.allIfReadable(RecentBookRow.self) else { return }
        var seen: Set<String> = []
        let entries = (stored ?? []).filter { !$0.path.isEmpty && seen.insert($0.path).inserted }
        if existing.isEmpty, !entries.isEmpty {
            insertHistory(entries, records: records)
            guard records.waitForWrites() else { return }
        }
        settings.remove(forKey: historyKey)
        settings.remove(forKey: legacyHistoryKey)
    }

    @MainActor
    private static func insertHistory(_ entries: [StoredHistoryEntry], records: Records) {
        let known = ItemRecords(records: records).anchorsNow(for: entries.map(\.path))
        let now = Date()
        var rows: [RecentBookRow] = []
        var anchors: [String: BookRowAnchors?] = [:]
        for (index, entry) in entries.enumerated() {
            rows.append(RecentBookRow(bookID: entry.path, openedAt: now.addingTimeInterval(-Double(index)), isDirectory: entry.isDirectory))
            let lacks = known[entry.path]?.bookmarkData == nil
            anchors.updateValue(lacks ? entry.bookmark.map { BookRowAnchors(bookmarkData: $0) } : nil, forKey: entry.path)
        }
        // 移し替えは既にある記録の置き場所を変えるだけ(新しい痕跡ではない。常に `.kept` ―― 要求 Q38)。
        records.insert(rows, anchors: anchors, recording: .kept)
    }

    @MainActor
    private static func migrateCoverRedo(records: Records, settings: SavedSettings) {
        guard let bookIDs = settings.value(forKey: coverRedoKey) as [String]?,
              let existing = records.allIfReadable(CoverRedoRow.self) else { return }
        if existing.isEmpty, !bookIDs.isEmpty {
            var seen: Set<String> = []
            records.insert(bookIDs.filter { seen.insert($0).inserted }.map { CoverRedoRow(bookID: $0) }, recording: .kept)
            guard records.waitForWrites() else { return }
        }
        settings.remove(forKey: coverRedoKey)
    }

    /// 以前のメタデータ生成の母体の記録(corpus.json)を表へ移す。読むのと消すのは実行の場の上で、行を書くのはメイン。
    /// **表に無い本の行だけを足す**(2026-12-18 のレビュー。以前は表が空のときだけ移していた ―― 移し替えは起動の後の仕事になり、
    /// 待つ間にスマートライブラリの走査が行を書くと、移さずにファイルを消した)。先に書かれた行は機能の新しい記録なので変えない。
    @MainActor
    static func migrateCorpus(records: Records, document: DocumentRef) async {
        // 以前も版の違う・読めない corpus.json は無いものとして始めた(機能が記録し直す写し)。
        guard let read = await FileSystem.run(urgency: .soon, { (access: borrowing FileAccess) -> StoredCorpus?? in
            guard let data = document.read(using: access) else { return nil }
            return .some(try? JSONDecoder().decode(StoredCorpus.self, from: data))
        }), let existing = records.allIfReadable(CorpusBookRow.self) else { return }
        if let stored = read, stored.version == 1 {
            let recorded = Set(existing.map(\.row.bookID))
            var rows: [String: CorpusBookRow] = [:]
            for bookID in stored.collectionBookIDs { rows[bookID, default: CorpusBookRow(bookID: bookID)].inCollection = true }
            for (root, bookIDs) in stored.smartLibrary {
                rows[root, default: CorpusBookRow(bookID: root)].isScannedSmartLibraryRoot = true
                for bookID in bookIDs { rows[bookID, default: CorpusBookRow(bookID: bookID)].inSmartLibrary = true }
            }
            rows = rows.filter { !recorded.contains($0.key) }
            if !rows.isEmpty {
                records.insert(rows.keys.sorted().compactMap { rows[$0] }, recording: .kept)
                guard records.waitForWrites() else { return }
            }
        }
        await FileSystem.run(urgency: .soon) { access in document.folder.remove(document.name, using: access) }
    }
}
