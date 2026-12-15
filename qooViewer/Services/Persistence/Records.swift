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

    /// 親の行(`parent` = 親の id)の子を全部。順は読み込み・作った順(並び順の欄で並べるのは呼ぶ側)。
    func rows<R: ChildRow>(_ type: R.Type, parent: UUID) -> [(id: RecordID, row: R)] {
        let table = table(type)
        guard let ids = table.idsByParent[parent], !ids.isEmpty else { return [] }
        return ids.sorted { (table.order[$0] ?? 0) < (table.order[$1] ?? 0) }
            .compactMap { id in table.row(id, as: type).map { (id, $0) } }
    }

    /// 欄 `field` の値が `value` の行。順は読み込み・作った順。欄ごとの索引は最初に引いたときに作り、足す・直す・消すで保つ(段 6 ――
    /// 同定の記録を鍵と iノードで引く。以前はモデルの `#Index` と `#Predicate` の取得で、1 冊ごとに表全体をなめないためのもの)。
    func rows<R: StoredRow, V: Hashable>(_ type: R.Type, where field: KeyPath<R, V>, equals value: V) -> [(id: RecordID, row: R)] {
        let table = table(type)
        let ids = table.ids(where: field, equals: value)
        guard !ids.isEmpty else { return [] }
        return ids.sorted { (table.order[$0] ?? 0) < (table.order[$1] ?? 0) }
            .compactMap { id in table.row(id, as: type).map { (id, $0) } }
    }

    /// 本の 4 つの表のモデルが持つ、2026-12-13 から読み書きしない旧列(ブックマーク・識別子)。同定の記録の移行
    /// (`ItemRecords.migrateIfNeeded`)だけが使う(段 6。以前は移行が 4 つのモデルを直に取得していた)。行の値の型は旧列を持たないので、
    /// モデルから値だけを写して返す。写し(`Table`)は作らない ―― 移行は起動の後に 1 度だけで、ライブラリ機能が OFF の間も以前と同じく読む。
    func legacyAnchors<R: RecordRow>(of type: R.Type) -> [LegacyAnchor] where R.Model: HoldsLegacyAnchors {
        ((try? modelContext.fetch(FetchDescriptor<R.Model>())) ?? []).map(\.legacyAnchor)
    }

    /// 全部の行。順は読み込んだ順に、後から作った行が続く。
    func all<R: StoredRow>(_ type: R.Type) -> [(id: RecordID, row: R)] {
        let table = table(type)
        return table.order.sorted { $0.value < $1.value }.compactMap { id, _ in table.row(id, as: type).map { (id, $0) } }
    }

    /// `all` と同じ行。表を読めなかった回は nil(読めなかった回を「行が 0」と区別しなければならない所だけが使う ―― 起動の表紙の元画像の
    /// 掃除・表紙の分離の移行。以前はそれぞれが取得の失敗を見ていた。2026-12-15、段 3後)。
    func allIfReadable<R: StoredRow>(_ type: R.Type) -> [(id: RecordID, row: R)]? {
        guard table(type).isLoaded else { return nil }
        return all(type)
    }

    /// id の行。消えていれば nil。
    func row<R: StoredRow>(_ type: R.Type, id: RecordID) -> R? {
        table(type).row(id, as: type)
    }

    // MARK: 書く

    /// 行を足す。本ごと・ページごとに 1 行の表(`rowsPerBook`)で同じ鍵の行が在れば、足さずにその行を `row` の値に書き換え、その id を返す。
    /// 表が読めなかった回は何も足さず、写しに無い id を返す(続く `update` はその id を引けないので何もしない ―― I17)。
    /// 親を持つ表(`ChildRow`)の行は、親の行へつなぐ。
    @discardableResult
    func insert<R: StoredRow>(_ row: R, deferred: Bool = false) -> RecordID {
        insert([row], deferred: deferred).first ?? RecordID(value: UUID())
    }

    /// 何行かを 1 回で足す(保存は 1 回。段 5 ―― コレクションの作成・取り込み・取り消しは千〜万行を 1 度に足す)。行ごとの決まりは
    /// 1 行の `insert` と同じで、親を持つ表の行は親ごとにまとめてつなぐ。返す id は `rows` の順。
    @discardableResult
    func insert<R: StoredRow>(_ rows: [R], deferred: Bool = false) -> [RecordID] {
        let table = table(R.self)
        guard table.isLoaded else { return rows.map { _ in RecordID(value: UUID()) } }
        var ids: [RecordID] = []
        var added: [(row: R, model: R.Model)] = []
        var changed = false
        for row in rows {
            if let keyed = row as? any RecordRow, let id = existingID(sameKeyAs: keyed, in: table) {
                update(R.self, id: id, deferred: true) { $0 = row }
                ids.append(id)
                changed = true
                continue
            }
            let model = row.makeModel()
            row.write(to: model, changedFrom: nil)
            modelContext.insert(model)
            ids.append(table.add(model: model, row: row))
            added.append((row, model))
            changed = true
        }
        if let childType = R.self as? any ChildRow.Type {
            link(childType, added.map { ($0.row as any StoredRow, $0.model as any PersistentModel) })
        }
        if changed { save(deferred: deferred) }
        return ids
    }

    /// 今の行に `change` を当て、変わった欄だけをモデルへ書く。消えた行には何もしない。
    /// 親を持つ表で親の id が変わったら、親の行をつなぎ替える。
    func update<R: StoredRow>(_ type: R.Type, id: RecordID, deferred: Bool = false, _ change: (inout R) -> Void) {
        let table = table(type)
        guard let old = table.row(id, as: type), let model = table.models[id] as? R.Model else { return }
        var new = old
        change(&new)
        guard new != old else { return }
        new.write(to: model, changedFrom: old)
        if let childType = type as? any ChildRow.Type {
            relink(childType, old: old, new: new, model: model)
        }
        table.replace(id: id, old: old, new: new)
        save(deferred: deferred)
    }

    /// 行を消す。`deferred` は `insert`・`update` と同じ(本を開くときの差し替えの片付けのように、続けて書くとき)。
    /// 親を持つ表の行は、親ごとにまとめて親から外してから消す。親を消すと、子と孫は削除の連鎖で消え、写しからも外す。
    func delete(_ ids: [RecordID], deferred: Bool = false) {
        var deleted = false
        for table in Array(tables.values) {
            let mine = ids.filter { table.rows[$0] != nil }
            guard !mine.isEmpty else { continue }
            if let childType = table.rowType as? any ChildRow.Type {
                unlink(childType, mine.compactMap { id in table.rows[id].map { ($0, table.models[id]!) } })
            }
            var removedParents: Set<UUID> = []
            for (id, model) in table.remove(ids: mine) {
                modelContext.delete(model)
                removedParents.insert(id.value)
                deleted = true
            }
            dropChildren(of: removedParents, parentType: table.rowType)
        }
        if deleted { save(deferred: deferred) }
    }

    /// 表の写しを手放す(次に使われたときにまた読む)。ライブラリ機能を OFF にしたときのように、写しを持ち続けない所が使う(段 5。
    /// 以前は CollectionStore が自分の控えを捨てていた)。保存していない変更はコンテキストに残り、次の保存で書かれる。
    func release<R: StoredRow>(_ type: R.Type) {
        tables[ObjectIdentifier(type)] = nil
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
    ///
    /// 行の題がファイル名から作った題なら、新しいファイル名の題にするのも行の型(`RecordRow.relocateTitle`。コレクションの本 ―― 段 7。
    /// 以前は CollectionStore が自分で書き換えていた)。`directoryBookIDs` は新しい `bookID` のうちフォルダの本(題の作り方が違う)。
    /// - Returns: 実際に動かした組(古い → 新しい)。付け替えの知らせ・数を決める所が使う。
    @discardableResult
    func rekeyBooks(
        _ moves: [String: String], in kinds: [any RecordRow.Type], directoryBookIDs: Set<String> = []
    ) -> [String: String] {
        guard !moves.isEmpty else { return [:] }
        // 行のある本は、組に出てくる本の中だけを見る(組を決める所はそれしか問わない。表の全部の本の集合を作らない ―― 段 7。開いたときの
        // 付け替えはコレクションの本 1 万件で 1 冊ごとに全部をなめていた)。
        var present: Set<String> = []
        for bookID in Set(moves.keys).union(moves.values) where kinds.contains(where: { hasRows(at: bookID, in: $0) }) {
            present.insert(bookID)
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
            for (_, model) in table.remove(ids: yielded) { modelContext.delete(model) }
        }
        let mergesSources = kinds.allSatisfy { $0.holdsManyRowsPerBook }
        let actual = mergesSources
            ? Self.mergingMoves(moves, present: present)
            : BookRelocationPlan(bookIDs: moves, locators: [:], directoryBookIDs: []).moves(present: present)
        var changed = !yielded.isEmpty
        for kind in kinds where !actual.isEmpty {
            changed = rekey(actual, in: kind, directoryBookIDs: directoryBookIDs) || changed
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

    private func table<R: StoredRow>(_ type: R.Type) -> Table {
        if let table = tables[ObjectIdentifier(type)] { return table }
        let table = Table(rowType: type, isLoaded: false)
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

    /// 足した子の行を、親ごとにまとめて親の子の並びへつなぐ(1 行ずつ足すと逆向きの配列を毎回書き直す ―― CLAUDE.md)。
    private func link<C: ChildRow>(_ type: C.Type, _ added: [(any StoredRow, any PersistentModel)]) {
        var groups: [UUID: [C.Model]] = [:]
        for (row, model) in added {
            guard let row = row as? C, let parent = row.parentID, let model = model as? C.Model else { continue }
            groups[parent, default: []].append(model)
        }
        guard !groups.isEmpty else { return }
        let parents = table(C.Parent.self)
        for (parent, models) in groups {
            guard let parentModel = parents.models[RecordID(value: parent)] as? C.Parent.Model else { continue }
            parentModel[keyPath: C.children].append(contentsOf: models)
        }
    }

    /// 消す子の行を、親ごとにまとめて親の子の並びから外す。
    private func unlink<C: ChildRow>(_ type: C.Type, _ removing: [(any StoredRow, any PersistentModel)]) {
        var groups: [UUID: Set<ObjectIdentifier>] = [:]
        for (row, model) in removing {
            guard let row = row as? C, let parent = row.parentID else { continue }
            groups[parent, default: []].insert(ObjectIdentifier(model))
        }
        guard !groups.isEmpty else { return }
        let parents = table(C.Parent.self)
        for (parent, models) in groups {
            guard let parentModel = parents.models[RecordID(value: parent)] as? C.Parent.Model else { continue }
            parentModel[keyPath: C.children].removeAll { models.contains(ObjectIdentifier($0)) }
        }
    }

    /// 親の id が変わった子の行を、前の親から外して新しい親へつなぐ。
    private func relink<C: ChildRow>(_ type: C.Type, old: any StoredRow, new: any StoredRow, model: any PersistentModel) {
        guard let old = old as? C, let new = new as? C, old.parentID != new.parentID, let model = model as? C.Model else { return }
        unlink(type, [(old, model)])
        link(type, [(new, model)])
    }

    /// 消した親(`parentType` の行の id)の子と孫を、読み込んだ写しから外す(モデルは削除の連鎖で消える)。
    private func dropChildren(of parents: Set<UUID>, parentType: any StoredRow.Type) {
        guard !parents.isEmpty else { return }
        for table in Array(tables.values) {
            guard let childType = table.rowType as? any ChildRow.Type,
                  ObjectIdentifier(childType.parentRowType) == ObjectIdentifier(parentType) else { continue }
            let children = parents.flatMap { table.idsByParent[$0] ?? [] }
            let removed = Set(table.remove(ids: children).map(\.0.value))
            dropChildren(of: removed, parentType: table.rowType)
        }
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

    private func hasRows<R: RecordRow>(at bookID: String, in type: R.Type) -> Bool {
        !(table(type).idsByBook[bookID] ?? []).isEmpty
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
    private func rekey<R: RecordRow>(_ actual: [String: String], in type: R.Type, directoryBookIDs: Set<String>) -> Bool {
        let table = table(type)
        var changed = false
        // 動かす本の行だけ(本の索引から。表の全行を回らない ―― 段 7)。書き換えで索引が変わるので、先に id を写す。
        let ids = actual.keys.flatMap { table.idsByBook[$0] ?? [] }
        for id in ids {
            guard let old = table.rows[id] as? R, let newBookID = actual[old.bookID], let model = table.models[id] as? R.Model else { continue }
            var new = old
            new.relocatePageKeys { PageKeyRelocation.relocated($0, fromBookID: old.bookID, toBookID: newBookID) }
            new.relocateTitle(fromBookID: old.bookID, toBookID: newBookID, isDirectory: directoryBookIDs.contains(newBookID))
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
    let rowType: any StoredRow.Type
    var rows: [RecordID: any StoredRow] = [:]
    var models: [RecordID: any PersistentModel] = [:]
    /// 本の鍵 → id(本の鍵を持つ表 `RecordRow` だけ)。
    var idsByBook: [String: [RecordID]] = [:]
    /// 親の id → id(親を持つ表 `ChildRow` だけ)。
    var idsByParent: [UUID: [RecordID]] = [:]
    /// 読み込み・作った順の番号(`rows`・`all` の順)。
    var order: [RecordID: Int] = [:]
    /// 欄の値 → id(`Records.rows(_:where:equals:)` が最初に引いた欄だけ)。
    private var fieldIndexes: [AnyKeyPath: FieldIndex] = [:]
    /// 表を読めたか。読めなかった表は写しにせず(次に使うときに読み直す)、`insert` は行を足さない(I17)。
    var isLoaded: Bool
    private var nextOrder = 0

    init(rowType: any StoredRow.Type, isLoaded: Bool) {
        self.rowType = rowType
        self.isLoaded = isLoaded
    }

    func row<R: StoredRow>(_ id: RecordID, as type: R.Type) -> R? {
        rows[id] as? R
    }

    /// 欄 `field` の値が `value` の id。索引が無ければ今の行から作る。
    func ids<R: StoredRow, V: Hashable>(where field: KeyPath<R, V>, equals value: V) -> [RecordID] {
        let index: FieldIndex
        if let existing = fieldIndexes[field] {
            index = existing
        } else {
            index = FieldIndex { AnyHashable(($0 as! R)[keyPath: field]) }
            for (id, row) in rows { index.ids[index.value(row), default: []].append(id) }
            fieldIndexes[field] = index
        }
        return index.ids[AnyHashable(value)] ?? []
    }

    /// 自前の id を持つ表(`IdentifiedRow`)は、その id を窓口の id にする。同じ id の行が既にあれば先のものを残す。
    @discardableResult
    func add(model: any PersistentModel, row: any StoredRow) -> RecordID {
        let id = (row as? any IdentifiedRow).map { RecordID(value: $0.id) } ?? RecordID(value: UUID())
        guard rows[id] == nil else { return id }
        rows[id] = row
        models[id] = model
        if let book = Self.bookKey(row) { idsByBook[book, default: []].append(id) }
        if let parent = Self.parentKey(row) { idsByParent[parent, default: []].append(id) }
        for index in fieldIndexes.values { index.ids[index.value(row), default: []].append(id) }
        order[id] = nextOrder
        nextOrder += 1
        return id
    }

    func replace(id: RecordID, old: any StoredRow, new: any StoredRow) {
        rows[id] = new
        let (oldBook, newBook) = (Self.bookKey(old), Self.bookKey(new))
        if oldBook != newBook {
            if let oldBook { Self.drop(id, from: &idsByBook, key: oldBook) }
            if let newBook { idsByBook[newBook, default: []].append(id) }
        }
        let (oldParent, newParent) = (Self.parentKey(old), Self.parentKey(new))
        if oldParent != newParent {
            if let oldParent { Self.drop(id, from: &idsByParent, key: oldParent) }
            if let newParent { idsByParent[newParent, default: []].append(id) }
        }
        for index in fieldIndexes.values {
            let (oldValue, newValue) = (index.value(old), index.value(new))
            guard oldValue != newValue else { continue }
            Self.drop(id, from: &index.ids, key: oldValue)
            index.ids[newValue, default: []].append(id)
        }
    }

    /// 何行かを写しから外し、外した行のモデルを返す(写しに無い id は飛ばす)。索引からは鍵ごとにまとめて 1 回で外す(段 5 ―― 1 行ずつ
    /// 外すと、同じ親の子を何万行も消すとき「消す行数 × 親の子の数」になる)。
    func remove(ids: [RecordID]) -> [(RecordID, any PersistentModel)] {
        var removed: [(RecordID, any PersistentModel)] = []
        var gone: Set<RecordID> = []
        var books: Set<String> = []
        var parents: Set<UUID> = []
        var fieldValues: [ObjectIdentifier: (index: FieldIndex, values: Set<AnyHashable>)] = [:]
        for id in ids {
            guard let row = rows.removeValue(forKey: id), let model = models.removeValue(forKey: id) else { continue }
            if let book = Self.bookKey(row) { books.insert(book) }
            if let parent = Self.parentKey(row) { parents.insert(parent) }
            for index in fieldIndexes.values {
                fieldValues[ObjectIdentifier(index), default: (index, [])].values.insert(index.value(row))
            }
            order[id] = nil
            gone.insert(id)
            removed.append((id, model))
        }
        for book in books { Self.drop(gone, from: &idsByBook, key: book) }
        for parent in parents { Self.drop(gone, from: &idsByParent, key: parent) }
        for (index, values) in fieldValues.values {
            for value in values { Self.drop(gone, from: &index.ids, key: value) }
        }
        return removed
    }

    private static func bookKey(_ row: any StoredRow) -> String? {
        (row as? any RecordRow)?.bookID
    }

    private static func parentKey(_ row: any StoredRow) -> UUID? {
        (row as? any ChildRow)?.parentID
    }

    private static func drop<Key: Hashable>(_ id: RecordID, from index: inout [Key: [RecordID]], key: Key) {
        drop([id], from: &index, key: key)
    }

    private static func drop<Key: Hashable>(_ ids: Set<RecordID>, from index: inout [Key: [RecordID]], key: Key) {
        index[key]?.removeAll { ids.contains($0) }
        if index[key]?.isEmpty == true { index[key] = nil }
    }
}

/// 1 つの欄の索引(`Table.fieldIndexes`)。行の型を消して持つ(`Table` の型コメント)。クラスにしてその場で書き換える(値の型だと、
/// 辞書から取り出した写しが中の辞書を共有したまま書き戻すたびに全体を写し、1 万行の足し込みが 1 行ごとに 1 万件を写した ―― 段 6 の実測)。
@MainActor
private final class FieldIndex {
    let value: (any StoredRow) -> AnyHashable
    var ids: [AnyHashable: [RecordID]] = [:]

    init(value: @escaping (any StoredRow) -> AnyHashable) {
        self.value = value
    }
}
