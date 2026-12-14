import Foundation
import OSLog
import SwiftData

/// 保存データの行(SwiftData)の窓口(2026-12-14、DB 操作の共通部品化の段 1。計画は docs/plans/db-commonization-plan-2026-12-14.md、
/// 形の考え方は docs/plans/db-commonization-proposal-2026-12-13.md §6)。
///
/// 機能は値の型(`RecordRow` の準拠。段 1 は `ReadingStateRow`、段 2 は `BookmarkRow`、段 3 はレイアウトの 3 つ、段 4 は `BookMetadataRow`)とこのクラスだけを使い、`ModelContext`・`FetchDescriptor`・`@Model`
/// の行を持たない。アプリに 1 つ(`AppStores` が作って渡す。テストは `InMemoryLibrary` の容れ物に 1 つ)で、ウインドウ・タブはこれを共有する。
///
/// - **写し**: 表ごとに、最初に使われたときに全行を 1 度だけ読み、以後の読みは写しから返す。書くと写しとモデルを一緒に直す。
///   写しを持つのはここだけなので、窓口へ移した表のモデルに窓口の外から触らない(台帳で確かめる ―― docs/16)。
/// - **選び方**: 本ごと・ページごとに 1 行のはずの表(`rowsPerBook`)で行が重なっていたら、更新日の新しい行を採る(I10。2026-12-14 の依頼者の決定)。重なった行は消さない。
/// - **消えた行**: id で引いて無ければ何もしない。以前は読書位置を握っているビューアへ「消した」の知らせを送り、受けた側が書くのを
///   やめていた(docs/06 の規約 9)。id は行ごとに振るので、同じ本の行を作り直しても古い id は新しい行を指さない。
/// - **保存**: 書くたびに保存する。`deferred` はページ送りのように素早く続く書き込みで、0.4 秒まとめて保存する(以前のビューアの
///   デバウンスと同じ)。段 1〜7 は中のコンテキストがメインの共有のもの(docs/06 の規約 1)なので、保存はほかのストアの保存していない
///   変更も一緒に書く(I14。段 8 で取引に分ける)。
@MainActor
final class Records {
    private let modelContext: ModelContext
    /// 遅らせた保存が容れ物の解放の後に走らないよう、容れ物を窓口と同じだけ生かしておく(テストの後始末で
    /// 「ModelContext.save() called after its ModelContainer has been deallocated」で落ちたことがある ―― ViewerViewModel.releaseResources)。
    private let container: ModelContainer
    private var tables: [ObjectIdentifier: Table] = [:]
    private var deferredSave: Task<Void, Never>?
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "qooViewer", category: "Records")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.container = modelContext.container
    }

    // MARK: 読む(写しから)

    /// その本の行。本ごとに 1 行の表は 0〜1 行、ページごとに 1 行の表はページごとに 1 行(どちらも重なっていれば更新日の新しい行)。
    /// 本ごとに何行も持つ表(ブックマーク)は、その本の行を全部。順はどれも読み込み・作った順。
    func rows<R: RecordRow>(_ type: R.Type, bookID: String) -> [(id: RecordID, row: R)] {
        let table = table(type)
        guard let ids = table.idsByBook[bookID], !ids.isEmpty else { return [] }
        let chosen: [RecordID]
        switch R.rowsPerBook {
        case .many:
            chosen = ids
        case .one:
            chosen = table.newest(of: ids).map { [$0] } ?? []
        case .onePerPage(let pageKey):
            let byPage = Dictionary(grouping: ids) { id in table.row(id, as: type)?[keyPath: pageKey] ?? "" }
            chosen = byPage.values.compactMap { table.newest(of: $0) }
        }
        return chosen.sorted { (table.order[$0] ?? 0) < (table.order[$1] ?? 0) }
            .compactMap { id in table.row(id, as: type).map { (id, $0) } }
    }

    /// 全部の行(重なった行も)。順は読み込んだ順に、後から作った行が続く。
    func all<R: RecordRow>(_ type: R.Type) -> [(id: RecordID, row: R)] {
        let table = table(type)
        return table.order.sorted { $0.value < $1.value }.compactMap { id, _ in table.row(id, as: type).map { (id, $0) } }
    }

    /// id の行。消えていれば nil。
    func row<R: RecordRow>(_ type: R.Type, id: RecordID) -> R? {
        table(type).row(id, as: type)
    }

    // MARK: 書く

    @discardableResult
    func insert<R: RecordRow>(_ row: R, deferred: Bool = false) -> RecordID {
        let table = table(R.self)
        let model = row.makeModel()
        row.write(to: model, changedFrom: nil)
        modelContext.insert(model)
        let id = table.add(model: model, row: row)
        save(deferred: deferred)
        return id
    }

    /// 今の行に `change` を当て、変わった欄だけをモデルへ書く。消えた行には何もしない。
    func update<R: RecordRow>(_ type: R.Type, id: RecordID, deferred: Bool = false, _ change: (inout R) -> Void) {
        let table = table(type)
        guard let old = table.row(id, as: type), let model = table.models[id] as? R.Model else { return }
        var new = old
        change(&new)
        guard new != old else { return }
        new.write(to: model, changedFrom: old)
        table.replace(id: id, old: old, new: new)
        save(deferred: deferred)
    }

    /// 行を消す。`deferred` は `insert`・`update` と同じ(本を開くときの差し替えの片付けのように、続けて書くとき)。
    func delete(_ ids: [RecordID], deferred: Bool = false) {
        var deleted = false
        for table in tables.values {
            for id in ids {
                guard let model = table.remove(id: id) else { continue }
                modelContext.delete(model)
                deleted = true
            }
        }
        if deleted { save(deferred: deferred) }
    }

    /// その本たちの行を、指定した表からすべて消す。
    func eraseBooks(_ bookIDs: Set<String>, in kinds: [any RecordRow.Type]) {
        guard !bookIDs.isEmpty else { return }
        var ids: [RecordID] = []
        for kind in kinds {
            ids += idsOfBooks(bookIDs, in: kind)
        }
        delete(ids)
    }

    /// 本の鍵を `moves`(古い → 新しい)のとおり付け替える。動かす組は付け替えの後の姿で決め(`BookRelocationPlan.moves`。
    /// 移った先に `kinds` のどれかの表で行があれば、どの表も動かさない ―― 一緒に動く表のまとまりで決める。段 3 で表ごとから替えた。
    /// 以前の LayoutStore.applyBookRelocation の 3 つの表の和と同じ)、ページの鍵はフォルダの本なら書き換え(`PageKeyRelocation`)、
    /// 更新日は進めない(I11。付け替えは利用者の編集ではない)。
    ///
    /// ただし移った先の行がすべて譲ってよい行(`yieldsToRelocatedRow`)で、元に譲らない行があり、移った先がこの付け替えで出ていかないなら、
    /// 移った先の行を消してから組を決める(段 4。以前の BookMetadataStore の reconcileBookIDIfMoved・applyBookRelocation が自分で
    /// していたこと ―― 解析した本はすべて行を持つので、新しい名前の読みだけの行が先にできていると、直した値とロックが古い名前に残った)。
    /// - Returns: 実際に動かした組(古い → 新しい)。付け替えの知らせ・数を決める所が使う。
    @discardableResult
    func rekeyBooks(_ moves: [String: String], in kinds: [any RecordRow.Type]) -> [String: String] {
        guard !moves.isEmpty else { return [:] }
        var present: Set<String> = []
        for kind in kinds {
            present.formUnion(bookIDs(in: kind))
        }
        var yielded: [RecordID] = []
        for (old, new) in moves where moves[new] == nil && present.contains(new) {
            var destination: [RecordID] = []
            var destinationYields = true
            var sourceHoldsLastingRow = false
            for kind in kinds {
                let found = yieldingRows(at: new, in: kind)
                destination += found.ids
                destinationYields = destinationYields && found.allYield
                sourceHoldsLastingRow = sourceHoldsLastingRow || holdsLastingRow(at: old, in: kind)
            }
            guard destinationYields, sourceHoldsLastingRow, !destination.isEmpty else { continue }
            yielded += destination
            present.remove(new)
        }
        for table in tables.values {
            for id in yielded {
                if let model = table.remove(id: id) { modelContext.delete(model) }
            }
        }
        let actual = BookRelocationPlan(bookIDs: moves, locators: [:], directoryBookIDs: []).moves(present: present)
        var changed = !yielded.isEmpty
        for kind in kinds where !actual.isEmpty {
            changed = rekey(actual, in: kind) || changed
        }
        if changed { save(deferred: false) }
        return actual
    }

    /// 遅らせている保存を今すぐ行う(本を閉じるとき・テスト)。
    /// - Returns: 保存できたか。遅らせている保存が無ければ true(書いた分はもう保存を試みた後 ―― 以前のストアの `lastSaveErrorMessage` を
    ///   見ていた下書きの移行が、失敗したらファイルを消さないために使う。段 4)。
    @discardableResult
    func flush() -> Bool {
        guard let pending = deferredSave else { return true }
        pending.cancel()
        deferredSave = nil
        return saveNow()
    }

    // MARK: 中

    private func table<R: RecordRow>(_ type: R.Type) -> Table {
        if let table = tables[ObjectIdentifier(type)] { return table }
        let table = Table()
        do {
            for model in try modelContext.fetch(FetchDescriptor<R.Model>()) {
                table.add(model: model, row: R(model: model))
            }
        } catch {
            // 読めなかった表は写しにしない(次に使うときに読み直す)。以前の `(try? fetch) ?? []` と同じく、この回は空として答える。
            Self.logger.fault("fetch failed for \(String(describing: R.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
            return table
        }
        tables[ObjectIdentifier(type)] = table
        return table
    }

    private func idsOfBooks<R: RecordRow>(_ bookIDs: Set<String>, in type: R.Type) -> [RecordID] {
        let table = table(type)
        return bookIDs.flatMap { table.idsByBook[$0] ?? [] }
    }

    private func bookIDs<R: RecordRow>(in type: R.Type) -> Set<String> {
        Set(table(type).idsByBook.keys)
    }

    /// その本のこの表の行(重なった行も)と、それがすべて譲ってよい行か。
    private func yieldingRows<R: RecordRow>(at bookID: String, in type: R.Type) -> (ids: [RecordID], allYield: Bool) {
        let table = table(type)
        let ids = table.idsByBook[bookID] ?? []
        return (ids, ids.allSatisfy { table.row($0, as: type)?.yieldsToRelocatedRow ?? true })
    }

    /// その本のこの表に、譲らない行があるか(選び方 `rows(bookID:)` で見える行で)。
    private func holdsLastingRow<R: RecordRow>(at bookID: String, in type: R.Type) -> Bool {
        rows(type, bookID: bookID).contains { !$0.row.yieldsToRelocatedRow }
    }

    /// 決まった組(`rekeyBooks` が付け替えの後の姿で決めたもの)で、この表の行を付け替える。
    private func rekey<R: RecordRow>(_ actual: [String: String], in type: R.Type) -> Bool {
        let table = table(type)
        var changed = false
        for (id, stored) in table.rows {
            guard let old = stored as? R, let newBookID = actual[old.bookID], let model = table.models[id] as? R.Model else { continue }
            var new = old
            new.relocatePageKeys { PageKeyRelocation.relocated($0, fromBookID: old.bookID, toBookID: newBookID) }
            new.bookID = newBookID
            new.write(to: model, changedFrom: old)
            table.replace(id: id, old: old, new: new)
            changed = true
        }
        return changed
    }

    private func save(deferred: Bool) {
        if deferred {
            deferredSave?.cancel()
            deferredSave = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, let self else { return }
                self.deferredSave = nil
                self.saveNow()
            }
        } else {
            // 今の保存は遅らせていた分も一緒に書く(共有のコンテキスト全体の保存)。
            deferredSave?.cancel()
            deferredSave = nil
            saveNow()
        }
    }

    @discardableResult
    private func saveNow() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            // 以前は読書位置の保存の失敗を `try?` で黙っていた(I1)。見え方は変えず、ここで 1 か所に記録する。
            Self.logger.error("save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

/// 1 つの表の写し: id → 行の値・モデル、本の鍵 → id、読み込み・作った順。
///
/// 行の型で総称にしない(値とモデルは型を消して持ち、`Records` の総称の口が取り出すときに型を戻す)。総称のクラスにすると、
/// CI の Xcode 26.6 の Release(-O、配布先 macOS 15)で、合成された deinit を最適化する EarlyPerfInliner がコンパイラごと落ちた
/// (2026-12-14。総称のクラスの deinit での同じ落ち方が報告されている ―― swiftlang/swift #90150、Swift Forums
/// 「Release -Osize crash in EarlyPerfInliner on generic UIViewRepresentable.Coordinator deinit」)。
@MainActor
private final class Table {
    var rows: [RecordID: any RecordRow] = [:]
    var models: [RecordID: any PersistentModel] = [:]
    var idsByBook: [String: [RecordID]] = [:]
    /// 読み込み・作った順の番号(`all` の順と、更新日が同じ行の選び方 ―― 先に読んだ行)。
    var order: [RecordID: Int] = [:]
    private var nextOrder = 0

    func row<R: RecordRow>(_ id: RecordID, as type: R.Type) -> R? {
        rows[id] as? R
    }

    /// 重なった行のうち更新日の新しい行。同じ日時なら先に読んだ行(以前の「取得の順で最初」に近い側)。
    func newest(of ids: [RecordID]) -> RecordID? {
        ids.min { a, b in
            let (dateA, dateB) = (rows[a]?.updatedAt ?? .distantPast, rows[b]?.updatedAt ?? .distantPast)
            if dateA != dateB { return dateA > dateB }
            return (order[a] ?? 0) < (order[b] ?? 0)
        }
    }

    @discardableResult
    func add(model: any PersistentModel, row: any RecordRow) -> RecordID {
        let id = RecordID(value: UUID())
        rows[id] = row
        models[id] = model
        idsByBook[row.bookID, default: []].append(id)
        order[id] = nextOrder
        nextOrder += 1
        return id
    }

    func replace(id: RecordID, old: any RecordRow, new: any RecordRow) {
        rows[id] = new
        guard old.bookID != new.bookID else { return }
        idsByBook[old.bookID]?.removeAll { $0 == id }
        if idsByBook[old.bookID]?.isEmpty == true { idsByBook[old.bookID] = nil }
        idsByBook[new.bookID, default: []].append(id)
    }

    func remove(id: RecordID) -> (any PersistentModel)? {
        guard let row = rows.removeValue(forKey: id), let model = models.removeValue(forKey: id) else { return nil }
        idsByBook[row.bookID]?.removeAll { $0 == id }
        if idsByBook[row.bookID]?.isEmpty == true { idsByBook[row.bookID] = nil }
        order[id] = nil
        return model
    }
}
