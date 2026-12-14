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
/// - **1 つの鍵に 1 行**: 本ごと・ページごとに 1 行の表(`rowsPerBook`)は、`insert` が同じ鍵の行を書き換えて 1 行に保つ(2026-12-15、段 R)。
///   表が読めなかった回は行を足さない(I17 ―― 足すと、読めるようになった後に同じ鍵の行が重なる)。
/// - **消えた行**: id で引いて無ければ何もしない。以前は読書位置を握っているビューアへ「消した」の知らせを送り、受けた側が書くのを
///   やめていた(docs/06 の規約 9)。id は行ごとに振るので、同じ本の行を作り直しても古い id は新しい行を指さない。
/// - **保存**: 書くたびに保存する。`deferred` は保存しない(この後に呼ぶ側が `flush()` するか、以前と同じく次の保存に任せる ――
///   ビューアの読書位置は自分の 0.4 秒の予約で `flush()` する)。段 1〜7 は中のコンテキストがメインの共有のもの(docs/06 の規約 1)
///   なので、保存はほかのストアの保存していない変更も一緒に書く(I14。段 8 で取引に分ける)。
@MainActor
final class Records {
    private let modelContext: ModelContext
    /// ビューアの遅らせた保存(`flush()`)が容れ物の解放の後に走らないよう、容れ物を窓口と同じだけ生かしておく(テストの後始末で
    /// 「ModelContext.save() called after its ModelContainer has been deallocated」で落ちたことがある ―― ViewerViewModel.releaseResources)。
    private let container: ModelContainer
    private var tables: [ObjectIdentifier: Table] = [:]
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "qooViewer", category: "Records")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.container = modelContext.container
    }

    // MARK: 読む(写しから)

    /// その本の行を全部(本ごとに 1 行の表は 0〜1 行、ページごとに 1 行の表はページごとに 1 行)。順は読み込み・作った順。
    func rows<R: RecordRow>(_ type: R.Type, bookID: String) -> [(id: RecordID, row: R)] {
        let table = table(type)
        guard let ids = table.idsByBook[bookID], !ids.isEmpty else { return [] }
        return ids.sorted { (table.order[$0] ?? 0) < (table.order[$1] ?? 0) }
            .compactMap { id in table.row(id, as: type).map { (id, $0) } }
    }

    /// 全部の行。順は読み込んだ順に、後から作った行が続く。
    func all<R: RecordRow>(_ type: R.Type) -> [(id: RecordID, row: R)] {
        let table = table(type)
        return table.order.sorted { $0.value < $1.value }.compactMap { id, _ in table.row(id, as: type).map { (id, $0) } }
    }

    /// `all` と同じ行。表を読めなかった回は nil(読めなかった回を「行が 0」と区別しなければならない所だけが使う ―― 起動の表紙の元画像の
    /// 掃除・表紙の分離の移行。以前はそれぞれが取得の失敗を見ていた。2026-12-15、段 3後)。
    func allIfReadable<R: RecordRow>(_ type: R.Type) -> [(id: RecordID, row: R)]? {
        guard table(type).isLoaded else { return nil }
        return all(type)
    }

    /// id の行。消えていれば nil。
    func row<R: RecordRow>(_ type: R.Type, id: RecordID) -> R? {
        table(type).row(id, as: type)
    }

    // MARK: 書く

    /// 行を足す。本ごと・ページごとに 1 行の表(`rowsPerBook`)で同じ鍵の行が在れば、足さずにその行を `row` の値に書き換え、その id を返す。
    /// 表が読めなかった回は何も足さず、写しに無い id を返す(続く `update` はその id を引けないので何もしない ―― I17)。
    @discardableResult
    func insert<R: RecordRow>(_ row: R, deferred: Bool = false) -> RecordID {
        let table = table(R.self)
        guard table.isLoaded else { return RecordID(value: UUID()) }
        if let id = existingID(sameKeyAs: row, in: table) {
            update(R.self, id: id, deferred: deferred) { $0 = row }
            return id
        }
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
    /// 更新日は進めない(以前のアプリの中の移動と同じ。開いたときの付け替えで更新日を今にするのはストアの側 ―― 以前と同じ所)。
    ///
    /// いくつもの元が同じ行き先へ向かうとき、本ごとに 1 行の表を含むまとまりは最初の 1 つだけを動かし、`kinds` がすべて本ごとに
    /// 何行も持つ表(`.many`、ブックマーク)なら全部を動かす(以前の BookmarkStore.reconcileBookIDIfMoved が全部の候補を今のパスへ
    /// 集めていたのと同じ。アプリの中の移動の組は 1 対 1 なので、そこでは違いが出ない)。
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
        let mergesSources = kinds.allSatisfy { $0.holdsManyRowsPerBook }
        let actual = mergesSources
            ? Self.mergingMoves(moves, present: present)
            : BookRelocationPlan(bookIDs: moves, locators: [:], directoryBookIDs: []).moves(present: present)
        var changed = !yielded.isEmpty
        for kind in kinds where !actual.isEmpty {
            changed = rekey(actual, in: kind) || changed
        }
        if changed { save(deferred: false) }
        return actual
    }

    /// `deferred` で書いた分を今保存する(続けて書いた後・ビューアの予約の時間が来たとき・テスト)。
    /// - Returns: 保存できたか(以前のストアの `lastSaveErrorMessage` を見ていた下書きの移行が、失敗したらファイルを消さないために使う。段 4)。
    @discardableResult
    func flush() -> Bool {
        guard modelContext.hasChanges else { return true }
        return saveNow()
    }

    // MARK: 中

    private func table<R: RecordRow>(_ type: R.Type) -> Table {
        if let table = tables[ObjectIdentifier(type)] { return table }
        let table = Table(isLoaded: false)
        do {
            for model in try modelContext.fetch(FetchDescriptor<R.Model>()) {
                table.add(model: model, row: R(model: model))
            }
        } catch {
            // 読めなかった表は写しにしない(次に使うときに読み直す)。以前の `(try? fetch) ?? []` と同じく、この回は空として答える。
            Self.logger.fault("fetch failed for \(String(describing: R.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
            return table
        }
        table.isLoaded = true
        tables[ObjectIdentifier(type)] = table
        return table
    }

    /// 本ごと・ページごとに 1 行の表で、`row` と同じ鍵の行の id。
    private func existingID<R: RecordRow>(sameKeyAs row: R, in table: Table) -> RecordID? {
        let ids = table.idsByBook[row.bookID] ?? []
        switch R.rowsPerBook {
        case .many:
            return nil
        case .one:
            return ids.first
        case .onePerPage(let pageKey):
            return ids.first { table.row($0, as: R.self)?[keyPath: pageKey] == row[keyPath: pageKey] }
        }
    }

    /// `.many` の表だけのまとまりで動かす組: 元に行があり、行き先に行が無いか行き先の行もこの付け替えで出ていくなら、同じ行き先へ
    /// 向かう元をすべて動かす。出ていくはずの行き先が止められたら、そこへ向かう組も止める(`BookRelocationPlan.moves` と同じ繰り返し)。
    private static func mergingMoves(_ moves: [String: String], present: Set<String>) -> [String: String] {
        var actual = moves.filter { present.contains($0.key) && $0.key != $0.value }
        var changed = true
        while changed {
            changed = false
            for (old, new) in actual where present.contains(new) && actual[new] == nil {
                actual[old] = nil
                changed = true
            }
        }
        return actual
    }

    private func idsOfBooks<R: RecordRow>(_ bookIDs: Set<String>, in type: R.Type) -> [RecordID] {
        let table = table(type)
        return bookIDs.flatMap { table.idsByBook[$0] ?? [] }
    }

    private func bookIDs<R: RecordRow>(in type: R.Type) -> Set<String> {
        Set(table(type).idsByBook.keys)
    }

    /// その本のこの表の行と、それがすべて譲ってよい行か。
    private func yieldingRows<R: RecordRow>(at bookID: String, in type: R.Type) -> (ids: [RecordID], allYield: Bool) {
        let table = table(type)
        let ids = table.idsByBook[bookID] ?? []
        return (ids, ids.allSatisfy { table.row($0, as: type)?.yieldsToRelocatedRow ?? true })
    }

    /// その本のこの表に、譲らない行があるか。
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

    /// `deferred` なら保存しない(呼ぶ側が後で `flush()` する)。今の保存は、それまでに `deferred` で書いた分も一緒に書く(共有のコンテキスト全体の保存)。
    private func save(deferred: Bool) {
        guard !deferred else { return }
        saveNow()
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
    /// 読み込み・作った順の番号(`rows`・`all` の順)。
    var order: [RecordID: Int] = [:]
    /// 表を読めたか。読めなかった表は写しにせず(次に使うときに読み直す)、`insert` は行を足さない(I17)。
    var isLoaded: Bool
    private var nextOrder = 0

    init(isLoaded: Bool) {
        self.isLoaded = isLoaded
    }

    func row<R: RecordRow>(_ id: RecordID, as type: R.Type) -> R? {
        rows[id] as? R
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
