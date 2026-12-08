import Combine
import Foundation

// 取り消せる削除の 1 回分(DataUndoStep)。どれも「消す前に控えた値」をストアへ渡して書き戻す・もう一度消すだけで、
// 控えの取り方と書き戻し方はストアの側にある(BookmarkStore / RecentFilesStore / CollectionStore の「取り消せる削除」)。
// ストアは弱く持つ(ストアはアプリと同じだけ生きるが、テストのストアを積み場所が生かし続けないように)。

/// ブックマークの削除(1 件・見開きの 2 件・1 冊分)。
@MainActor
final class BookmarkDeletionUndo: DataUndoStep {
    private weak var store: BookmarkStore?
    private var snapshots: [BookmarkValue]
    let title: String
    /// 本の付け替えの知らせ(`followRelocation`)。
    private var relocationSubscription: AnyCancellable?

    init(store: BookmarkStore, snapshots: [BookmarkValue]) {
        self.store = store
        self.snapshots = snapshots
        title = String(localized: "Bookmark Deletion", language: AppLanguage.menuBarLocale)
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                guard let notice = BookRelocationNotice(notification) else { return }
                MainActor.assumeIsolated { self?.followRelocation(notice) }
            }
    }

    /// 積んでいる間に本が付け替えられたら、控えも新しい bookID・ページの鍵へ移す(2026-10-04 の監査 BE-13)。以前は消した時点の値の
    /// まま書き戻し、その間に改名した本では古いパスに行ができた(左ペインに古い名前の行が現れ、開くと「見つかりません」)。
    /// 控えに `bookmarkData` があれば次の起動の外の移動の追従が拾ったが、編集ウインドウの＋・一括リネームの表紙のように持たない控えは
    /// そのまま残った。
    func followRelocation(_ notice: BookRelocationNotice) {
        snapshots = snapshots.map { snapshot in
            notice.newBookID(for: snapshot.bookID).map(snapshot.relocated(to:)) ?? snapshot
        }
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
    /// 本の付け替えの知らせ(控えの bookID を書き換える ―― 網羅表 B4。`BookmarkDeletionUndo` と同じ)。
    private var relocationSubscription: AnyCancellable?
    let title: String

    init(store: RecentFilesStore, record: RecentFilesStore.RemovalRecord) {
        self.store = store
        self.record = record
        title = String(localized: "History Deletion", language: AppLanguage.menuBarLocale)
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                guard let notice = BookRelocationNotice(notification) else { return }
                MainActor.assumeIsolated { self?.record.followRelocation(notice) }
            }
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

    func discard() {}
}

/// コレクション・ライブラリの削除。表紙のファイルは、削除したまま積み場所から捨てられたときに消す(CollectionStore のコメント)。
@MainActor
final class CollectionDeletionUndo: DataUndoStep {
    private weak var store: CollectionStore?
    private var record: CollectionStore.CollectionDeletionRecord
    /// 本の付け替えの知らせ(控えの bookID を書き換える ―― 網羅表 B4。`BookmarkDeletionUndo` と同じ)。
    private var relocationSubscription: AnyCancellable?
    /// いま削除した状態か(取り消した後に捨てられたなら、表紙は消さない)。
    private var isDeleted = true
    let title: String

    init(store: CollectionStore, record: CollectionStore.CollectionDeletionRecord) {
        self.store = store
        self.record = record
        title = String(
            localized: record.library == nil ? "Collection Deletion" : "Collection Group Deletion",
            language: AppLanguage.menuBarLocale
        )
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                guard let notice = BookRelocationNotice(notification) else { return }
                MainActor.assumeIsolated {
                    guard let self, let store = self.store else { return }
                    self.record.followRelocation(notice) { !store.items(forBookID: $0).isEmpty }
                }
            }
    }

    func undo() -> DataUndoOutcome {
        guard let store else { return .failed }
        let outcome = store.restore(record)
        if outcome.applied { isDeleted = false }
        return outcome
    }

    func redo() -> DataUndoOutcome {
        guard let store, store.reapply(record) else { return .failed }
        isDeleted = true
        return .done
    }

    func discard() {
        guard isDeleted else { return }
        store?.finalizeDeletion(record)
    }
}

/// コレクションからの削除。表紙のファイルの扱いは CollectionDeletionUndo と同じ。
@MainActor
final class CollectionItemRemovalUndo: DataUndoStep {
    private weak var store: CollectionStore?
    private var record: CollectionStore.ItemRemovalRecord
    /// 本の付け替えの知らせ(控えの bookID を書き換える ―― 網羅表 B4。`BookmarkDeletionUndo` と同じ)。
    private var relocationSubscription: AnyCancellable?
    private var isRemoved = true
    let title: String

    init(store: CollectionStore, record: CollectionStore.ItemRemovalRecord) {
        self.store = store
        self.record = record
        title = String(localized: "Removal from Collection", language: AppLanguage.menuBarLocale)
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                guard let notice = BookRelocationNotice(notification) else { return }
                MainActor.assumeIsolated {
                    guard let self, let store = self.store else { return }
                    self.record.followRelocation(notice) { !store.items(forBookID: $0).isEmpty }
                }
            }
    }

    func undo() -> DataUndoOutcome {
        guard let store else { return .failed }
        let outcome = store.restore(record)
        if outcome.applied { isRemoved = false }
        return outcome
    }

    func redo() -> DataUndoOutcome {
        guard let store else { return .failed }
        let outcome = store.reapply(record)
        if outcome.applied { isRemoved = true }
        return outcome
    }

    func discard() {
        guard isRemoved else { return }
        store?.finalizeRemoval(record)
    }
}

// MARK: - 呼ぶ側の口

extension DataUndoStack {
    /// ブックマークを消して積む(積み場所が無ければ消すだけ)。
    static func deleteBookmarks(_ bookmarks: [BookmarkValue], in store: BookmarkStore, recordingOn stack: DataUndoStack?) {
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
    static func deleteCollections(collectionIDs: [UUID], in store: CollectionStore, recordingOn stack: DataUndoStack?) {
        guard let stack else {
            store.delete(collectionIDs: collectionIDs)
            return
        }
        guard let record = store.deleteRecording(collectionIDs: collectionIDs) else { return }
        stack.push(CollectionDeletionUndo(store: store, record: record))
    }

    static func deleteLibrary(libraryID: UUID, in store: CollectionStore, recordingOn stack: DataUndoStack?) {
        guard let stack else {
            store.delete(libraryID: libraryID)
            return
        }
        guard let record = store.deleteRecording(libraryID: libraryID) else { return }
        stack.push(CollectionDeletionUndo(store: store, record: record))
    }

    /// 見つからない本の一覧で、チェックした本を外し、コレクションを削除する(起動時の掃除・同期の一覧。MissingBooksCleanupSheet)。
    /// 外すのと削除するのを **1 回の取り消し**にまとめる(⌘Z 1 回で全部戻る)。
    static func applyMissingBookSweep(
        _ sweep: CollectionStore.MissingBookSweep, books: Set<UUID>, collections: Set<UUID>,
        in store: CollectionStore, recordingOn stack: DataUndoStack?
    ) {
        let plan = store.missingBookSweepPlan(sweep, books: books, collections: collections)
        // 一覧を出している間に、外すものが無くなった(別のウインドウで同期を外した・本が外れた・フォルダが戻った)。黙って終わらずに
        // 鳴らす(CLAUDE.md「断る・失敗する入口は知らせる」。2026-12-06 のコードレビュー)。
        guard !plan.itemIDs.isEmpty || !plan.collectionIDs.isEmpty else {
            UserFeedback.beep()
            return
        }
        guard let stack else {
            store.applyMissingBookSweep(sweep, books: books, collections: collections)
            return
        }
        // 外してから削除する(空になるコレクションの中の本は、外す側の控えに入る)。取り消しは逆順(コレクションを戻してから本を戻す)。
        var steps: [any DataUndoStep] = []
        if let record = store.removeRecording(itemIDs: plan.itemIDs, includesSynced: sweep.includesSynced) {
            steps.append(CollectionItemRemovalUndo(store: store, record: record))
        }
        if let record = store.deleteRecording(collectionIDs: plan.collectionIDs) {
            steps.append(CollectionDeletionUndo(store: store, record: record))
        }
        guard !steps.isEmpty else { return }
        // 編集メニューの名前は、コレクションの削除を含むならそちら(⌘Z 1 回で削除したコレクションも戻ることが読めるように)。
        stack.push(steps.count == 1 ? steps[0] : CompositeDataUndo(steps: steps, title: steps.last?.title))
    }

    /// - Parameter includesSynced: 同期しているコレクションの本(同期の「コレクションから外す」)。取り消しで戻せるようにする。
    static func removeItems(
        _ items: [CollectionItemValue], in store: CollectionStore, recordingOn stack: DataUndoStack?, includesSynced: Bool = false
    ) {
        // 同期しているコレクションの本は、手では外さない(入口は淡色にするか理由を知らせて断る ―― ここは、入口が確かめた後で同期を
        // 始めた場合の受け止め。同期の確認の一覧からだけ `includesSynced` で外す)。
        // 同期しているかは今の値で見る(窓口から引き直す ―― 2026-12-08、段 5e-I。以前は行の関係 `collection` から読んでいた)。コレクションごとに
        // 1 回だけ引く(本ごとに引くと、1 万冊を外すときにコレクションの値を 1 万回作る ―― 段 5e-I のレビュー R5eI-2)。
        var syncedByCollection: [UUID: Bool] = [:]
        let items = includesSynced ? items : items.filter { item in
            guard let collectionID = item.collectionID else { return true }
            if let synced = syncedByCollection[collectionID] { return !synced }
            let synced = store.collection(withID: collectionID)?.isSynced == true
            syncedByCollection[collectionID] = synced
            return !synced
        }
        guard !items.isEmpty else { return }
        guard let stack else {
            store.remove(itemIDs: items.map(\.id))
            return
        }
        guard let record = store.removeRecording(itemIDs: items.map(\.id), includesSynced: includesSynced) else { return }
        stack.push(CollectionItemRemovalUndo(store: store, record: record))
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

    func discard() {
        steps.forEach { $0.discard() }
    }
}
