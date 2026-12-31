import Foundation

// 取り消せる削除の 1 回分(DataUndoStep)。どれも「消す前に控えた値」をストアへ渡して書き戻す・もう一度消すだけで、
// 控えの取り方と書き戻し方はストアの側にある(BookmarkStore / RecentFilesStore / CollectionStore の「取り消せる削除」)。
// ストアは弱く持つ(ストアはアプリと同じだけ生きるが、テストのストアを積み場所が生かし続けないように)。

/// ブックマークの削除(1 件・見開きの 2 件・1 冊分)。
@MainActor
final class BookmarkDeletionUndo: DataUndoStep {
    private weak var store: BookmarkStore?
    private var snapshots: [BookmarkRow]
    let title: String

    init(store: BookmarkStore, snapshots: [BookmarkRow]) {
        self.store = store
        self.snapshots = snapshots
        title = AppLanguage.menuBarLocale.text("Bookmark Deletion")
    }

    func follow(_ notice: BookRelocationNotice) {
        guard let store else { return }
        snapshots = notice.following(snapshots, in: store.itemRecords)
    }

    func undo() -> DataUndoOutcome {
        guard let store else { return .failed }
        return store.restore(snapshots).isEmpty ? .failed : .done
    }

    func redo() -> DataUndoOutcome {
        guard let store else { return .failed }
        store.delete(ids: Set(snapshots.map(\.id)), bookIDs: Set(snapshots.map(\.bookID)))
        return .done
    }

    func discard() {}
}

/// 履歴の削除(1 件・選んだもの・すべて)。
@MainActor
final class HistoryRemovalUndo: DataUndoStep {
    private weak var store: RecentFilesStore?
    private var record: RecentFilesStore.RemovalRecord
    let title: String

    init(store: RecentFilesStore, record: RecentFilesStore.RemovalRecord) {
        self.store = store
        self.record = record
        title = AppLanguage.menuBarLocale.text("History Deletion")
    }

    func undo() -> DataUndoOutcome {
        guard let store else { return .failed }
        store.restore(record)
        return .done
    }

    func redo() -> DataUndoOutcome {
        guard let store else { return .failed }
        store.reapply(record)
        return .done
    }

    func follow(_ notice: BookRelocationNotice) {
        guard let store else { return }
        for (index, row) in notice.following(record.removed.map(\.row), in: store.records).enumerated() { record.removed[index].row = row }
    }

    func discard() {}
}

/// コレクション・ライブラリの削除と、コレクションからの本の削除。表紙のファイルは、削除したまま積み場所から捨てられたときに消す
/// (CollectionStore のコメント)。
@MainActor
final class CollectionRemovalUndo: DataUndoStep {
    private weak var store: CollectionStore?
    // 下の 4 つは同じ控え(init の `record`)を握る。`relocate` が控えを新しい場所へ書き換えると、残りの 3 つもそれを使う。
    // 「ある」と分かっていた本の場所は古いので捨て、戻した後の確かめ直しに任せる(古いままだと、同期しているコレクションで
    // 「フォルダの外」に見える ―― `CollectionStore.relocateAutoFolders` と同じ理由)。
    private let restore: (CollectionStore) -> DataUndoOutcome
    private let reapply: (CollectionStore) -> DataUndoOutcome
    private let finalize: (CollectionStore) -> Void
    private let relocate: (BookRelocationNotice, CollectionStore) -> Void
    /// いま削除した状態か(取り消した後に捨てられたなら、表紙は消さない)。
    private var isRemoved = true
    let title: String

    init(store: CollectionStore, record: CollectionStore.CollectionDeletionRecord) {
        self.store = store
        title = AppLanguage.menuBarLocale.text(record.library == nil ? "Collection Deletion" : "Collection Group Deletion")
        var record = record
        restore = { $0.restore(record) }
        reapply = { $0.reapply(record) ? .done : .failed }
        finalize = { $0.finalizeDeletion(record) }
        relocate = { notice, store in
            for index in record.collections.indices {
                record.collections[index].items.follow(notice, in: store.records)
                // 「置き換える」でゴミ箱へ行ったフォルダには付いていかない(消していないコレクションと同じ ―― `FileSystemChange.replacedIntoTrash`)。
                if let folder = record.collections[index].row.autoFolderPath.flatMap(notice.newBookID),
                   !ItemStatus.isInTrash(URL(filePath: folder)) {
                    record.collections[index].row.autoFolderPath = folder
                }
            }
            record.locations = record.locations.filter { !$1.exists }
        }
    }

    init(store: CollectionStore, record: CollectionStore.ItemRemovalRecord) {
        self.store = store
        title = AppLanguage.menuBarLocale.text("Removal from Collection")
        var record = record
        restore = { $0.restore(record) }
        reapply = { $0.reapply(record) }
        finalize = { $0.finalizeRemoval(record) }
        relocate = { notice, store in
            record.items.follow(notice, in: store.records)
            record.locations = record.locations.filter { !$1.exists }
        }
    }

    func undo() -> DataUndoOutcome {
        let outcome = store.map(restore) ?? .failed
        if outcome.applied { isRemoved = false }
        return outcome
    }

    func redo() -> DataUndoOutcome {
        let outcome = store.map(reapply) ?? .failed
        if outcome.applied { isRemoved = true }
        return outcome
    }

    func follow(_ notice: BookRelocationNotice) {
        if let store { relocate(notice, store) }
    }

    func discard() {
        if isRemoved { store.map(finalize) }
    }
}

extension BookRelocationNotice {
    /// 消した行の控えを、動いた先の行にする(本の鍵・ページの鍵・題。`RecordRow.relocated`)。
    ///
    /// 消した本は保存データの付け替え(`BookRecordRelocator`)の相手に入らず、手がかりの記録は古い鍵に残っている。同じボリュームの中で
    /// 動いたなら、新しい鍵へ写す(記録がもうあれば触らない。古い鍵の記録は、そこへ来た別の本が使っているかもしれないので消さない)。
    @MainActor
    func following<Row: OwnedRow>(_ rows: [Row], in records: ItemRecords) -> [Row] {
        let moves = Dictionary(
            rows.compactMap { row in newBookID(for: row.bookID).map { (row.bookID, $0) } }, uniquingKeysWith: { $1 })
        guard !moves.isEmpty else { return rows }
        let anchors = records.anchorsNow(for: moves.flatMap { [$0, $1] })
        let mounts = FileSystem.volumes()
        var sameVolume: [[String]: Bool] = [:]  // 答えはフォルダの組ごとに 1 つ(1 冊ずつ調べると 1 万冊で 0.9 秒メインを止めた)
        let copied = moves.filter { old, new in
            guard anchors[old] != nil && anchors[new] == nil && Recording.of(bookID: new, leavesNoRecord: false) == .kept else { return false }
            let folders = [old, new].map { ($0 as NSString).deletingLastPathComponent }
            if let known = sameVolume[folders] { return known }
            let answer = mounts.areOnSameVolume(
                URL(fileURLWithPath: folders[0], isDirectory: true), URL(fileURLWithPath: folders[1], isDirectory: true))
            sameVolume[folders] = answer
            return answer
        }
        records.register(Dictionary(copied.map { ($1, anchors[$0]) }, uniquingKeysWith: { $1 }), owner: Row.owner, recording: .kept)
        return rows.map { row in moves[row.bookID].map(row.relocated(to:)) ?? row }
    }
}

// MARK: - 呼ぶ側の口

extension DataUndoStack {
    /// ブックマークを消して積む(積み場所が無ければ消すだけ)。
    static func deleteBookmarks(_ bookmarks: [BookmarkRow], in store: BookmarkStore, recordingOn stack: DataUndoStack?) {
        let snapshots = store.deleteRecording(bookmarks)
        guard let stack, !snapshots.isEmpty else { return }
        stack.push(BookmarkDeletionUndo(store: store, snapshots: snapshots))
    }

    static func deleteAllBookmarks(forBookID bookID: String, in store: BookmarkStore, recordingOn stack: DataUndoStack?) {
        let snapshots = store.deleteAllBookmarksRecording(forBookID: bookID)
        guard let stack, !snapshots.isEmpty else { return }
        stack.push(BookmarkDeletionUndo(store: store, snapshots: snapshots))
    }

    static func removeHistory(_ entries: [RecentFilesStore.Entry], in store: RecentFilesStore, recordingOn stack: DataUndoStack?) {
        guard let record = store.removeRecording(entries), let stack else { return }
        stack.push(HistoryRemovalUndo(store: store, record: record))
    }

    static func removeAllHistory(in store: RecentFilesStore, recordingOn stack: DataUndoStack?) {
        guard let record = store.removeAllRecording(), let stack else { return }
        stack.push(HistoryRemovalUndo(store: store, record: record))
    }

    /// 積み場所が無いときは、今までどおり表紙のファイルまで消す(取り消せないので残す理由が無い)。
    static func deleteCollections(_ collections: [CollectionRow], in store: CollectionStore, recordingOn stack: DataUndoStack?) {
        guard let stack else {
            store.delete(collections)
            return
        }
        guard let record = store.deleteRecording(collections) else { return }
        stack.push(CollectionRemovalUndo(store: store, record: record))
    }

    static func deleteLibrary(_ library: LibraryRow, in store: CollectionStore, recordingOn stack: DataUndoStack?) {
        guard let stack else {
            store.delete(library)
            return
        }
        guard let record = store.deleteRecording(library) else { return }
        stack.push(CollectionRemovalUndo(store: store, record: record))
    }

    /// 見つからない本の一覧で、チェックした本を外し、コレクションを削除する(起動時の掃除・同期の一覧。MissingBooksCleanupSheet)。
    /// 外すのと削除するのを **1 回の取り消し**にまとめる(⌘Z 1 回で全部戻る)。
    static func applyMissingBookSweep(
        _ sweep: CollectionStore.MissingBookSweep, books: Set<UUID>, collections: Set<UUID>,
        in store: CollectionStore, recordingOn stack: DataUndoStack?
    ) {
        let plan = store.missingBookSweepPlan(sweep, books: books, collections: collections)
        // 一覧を出している間に、外すものが無くなった(別のウインドウで同期を外した・本が外れた・フォルダが戻った)。黙って終わらずに
        // 鳴らす(.claude/rules/dialogs-and-failures.md。2026-12-06 のコードレビュー)。
        guard !plan.items.isEmpty || !plan.collections.isEmpty else {
            UserFeedback.beep()
            return
        }
        guard let stack else {
            store.applyMissingBookSweep(sweep, books: books, collections: collections)
            return
        }
        // 外してから削除する(空になるコレクションの中の本は、外す側の控えに入る)。取り消しは逆順(コレクションを戻してから本を戻す)。
        var steps: [any DataUndoStep] = []
        if let record = store.removeRecording(plan.items, includesSynced: sweep.includesSynced) {
            steps.append(CollectionRemovalUndo(store: store, record: record))
        }
        if let record = store.deleteRecording(plan.collections) {
            steps.append(CollectionRemovalUndo(store: store, record: record))
        }
        guard !steps.isEmpty else { return }
        // 編集メニューの名前は、コレクションの削除を含むならそちら(⌘Z 1 回で削除したコレクションも戻ることが読めるように)。
        stack.push(steps.count == 1 ? steps[0] : CompositeDataUndo(steps: steps, title: steps.last?.title))
    }

    /// - Parameter includesSynced: 同期しているコレクションの本(同期の「コレクションから外す」)。取り消しで戻せるようにする。
    static func removeItems(
        _ items: [CollectionItemRow], in store: CollectionStore, recordingOn stack: DataUndoStack?, includesSynced: Bool = false
    ) {
        // 同期しているコレクションの本は、手では外さない(入口は淡色にするか理由を知らせて断る ―― ここは、入口が確かめた後で同期を
        // 始めた場合の受け止め。同期の確認の一覧からだけ `includesSynced` で外す)。
        let items = includesSynced ? items : items.filter { $0.collectionID.flatMap(store.collection(withID:))?.isSynced != true }
        guard !items.isEmpty else { return }
        guard let stack else {
            store.remove(items)
            return
        }
        guard let record = store.removeRecording(items, includesSynced: includesSynced) else { return }
        stack.push(CollectionRemovalUndo(store: store, record: record))
    }
}

/// いくつかの取り消しを 1 回にまとめたもの。取り消しは逆順、やり直しは順に。名前は渡されたもの(無ければ最初の一つのもの)。
final class CompositeDataUndo: DataUndoStep {
    private let steps: [any DataUndoStep]
    let title: String

    init(steps: [any DataUndoStep], title: String? = nil) {
        self.steps = steps
        self.title = title ?? steps.first?.title ?? ""
    }

    /// どれも、ほかとは別に戻せるものを戻す(ひとつだけの取り消しと同じ扱い ―― 2026-12-06、利用者の決定)。戻せなかったものは
    /// まとめて返す。
    func undo() -> DataUndoOutcome {
        Self.combine(steps.reversed().map { $0.undo() })
    }

    func redo() -> DataUndoOutcome {
        Self.combine(steps.map { $0.redo() })
    }

    /// 1 つでも戻せたら成功。戻せなかったものは並べるが、**グループが無くて戻せなかったコレクションの本は、本ごとには並べない**
    /// (コレクションの行が理由を言っている ―― 同じ理由で一覧が本の数だけ伸びない)。
    private static func combine(_ outcomes: [DataUndoOutcome]) -> DataUndoOutcome {
        let shortfalls = outcomes.flatMap(\.shortfalls)
        let unrestoredCollections = Set(shortfalls.filter { $0.reason == .groupGone }.compactMap(\.collectionID))
        return DataUndoOutcome(
            applied: outcomes.contains { $0.applied },
            shortfalls: shortfalls.filter {
                !($0.reason == .collectionGone && $0.collectionID.map(unrestoredCollections.contains) == true)
            })
    }

    func follow(_ notice: BookRelocationNotice) {
        steps.forEach { $0.follow(notice) }
    }

    func discard() {
        steps.forEach { $0.discard() }
    }
}
