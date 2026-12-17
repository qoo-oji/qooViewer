import Foundation
import OSLog
import SwiftData

/// 行の窓口(`Records`)の実行者(2026-12-16、DB 操作の共通部品化の段 8。計画 docs/plans/db-stage8-executor-plan-2026-12-16.md)。
///
/// 保存データの `ModelContext` をアプリに 1 つだけ持ち、**専用の直列のキューの上でだけ**使う。モデルの読み込み・書き込み・保存は
/// すべてここで行い、メインは窓口の値の写しだけを持つ(メインで保存を待たない ―― R4)。窓口は写しを直してから、書き込みをこのキューへ
/// 順に送るので、モデルへ書かれる順は窓口で書いた順と同じ(どのウインドウ・タブの書き込みも 1 本の列に並ぶ ―― R8)。
///
/// - `@ModelActor` は使わない: 試作で、メインで作っても `Task.detached` の中で作ってもメインで走った(提案 §6.3・§6.6)。
/// - コンテキストの自動保存は切る。保存の時期は窓口が決める(`Records` の「保存」の説明 ―― 書いたメインの処理の終わり)。メインの外の
///   コンテキストは、自動保存を有効にしても 65 秒のあいだ一度も保存しなかった(2026-12-16 の実測、計画の表 7)。
/// - ここから先はメインへ同期で戻らない(メインがここを `sync` で待つことがあるので、戻ると止まる)。
/// 読み・保存の失敗をテストから起こす口(2026-12-17)。アプリは既定(`.none`、決して失敗しない)だけを使う。
/// 失敗した回は本物の失敗と同じ道を通る(記録して、読めなければ nil・保存できなければ偽)ので、窓口の決まり(I17・保存の失敗)を
/// CI で確かめられる。閉包は実行者のキューの上で呼ぶ。
nonisolated struct RecordFaults: Sendable {
    /// その表(行の型の名前)を読むと失敗するか。
    var failsFetch: @Sendable (_ table: String) -> Bool = { _ in false }
    /// 保存すると失敗するか。
    var failsSave: @Sendable () -> Bool = { false }

    static let none = RecordFaults()
}

nonisolated final class RecordExecutor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "qooViewer.records", qos: .userInitiated)
    /// 保存の後に容れ物が解放されないよう、実行者と同じだけ生かしておく(ViewerViewModel.releaseResources の経緯)。
    private let container: ModelContainer
    private let faults: RecordFaults
    // ここから下は `queue` の上でだけ触る。
    private var context: ModelContext!
    /// 表(行の型)ごとの、窓口の id → モデル。窓口の写し(`Table`)と同じ行を指す。
    private var models: [ObjectIdentifier: [RecordID: any PersistentModel]] = [:]
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "qooViewer", category: "Records")

    init(container: ModelContainer, faults: RecordFaults = .none) {
        self.container = container
        self.faults = faults
        queue.sync {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            self.context = context
        }
    }

    // MARK: 待つ口(メインは済むまで待つ)

    /// 表の全部の行を読み、行の値と id を読んだ順で返す。読めなければ nil(窓口はこの回を空として答え、写しにしない)。
    /// 自前の id を持つ表(`IdentifiedRow`)は行の id を窓口の id にし、同じ id の行が 2 つあれば先のものを残す。
    func load<R: StoredRow>(_ type: R.Type) -> [(id: RecordID, row: R)]? {
        queue.sync {
            let fetched: [R.Model]
            do {
                if faults.failsFetch(String(describing: R.self)) { throw InjectedFault() }
                fetched = try context.fetch(FetchDescriptor<R.Model>())
            } catch {
                Self.logger.fault("fetch failed for \(String(describing: R.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
            var map: [RecordID: any PersistentModel] = [:]
            var rows: [(id: RecordID, row: R)] = []
            for model in fetched {
                let row = R(model: model)
                let id = (row as? any IdentifiedRow).map { RecordID(value: $0.id) } ?? RecordID(value: UUID())
                guard map[id] == nil else { continue }
                map[id] = model
                rows.append((id, row))
            }
            models[ObjectIdentifier(type)] = map
            return rows
        }
    }

    /// 本の表のモデルが持つ旧列の値(`Records.legacyAnchors(of:)`)。読めなければ nil。
    func legacyAnchors<R: RecordRow>(of type: R.Type) -> [LegacyAnchor]? where R.Model: HoldsLegacyAnchors {
        queue.sync {
            do {
                if faults.failsFetch(String(describing: R.self)) { throw InjectedFault() }
                return try context.fetch(FetchDescriptor<R.Model>()).map(\.legacyAnchor)
            } catch {
                Self.logger.fault("legacy fetch failed for \(String(describing: R.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    /// 送った仕事が済むのを待ち、残った変更を保存する。保存できたか(保存するものが無ければ true)。
    func waitForWrites() -> Bool {
        queue.sync { saveIfChanged() }
    }

    /// テストだけが使う: このキューの上でコンテキストを渡す(`Records.withStoreContextForTesting`)。
    func withContext<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try queue.sync { try body(context) }
    }

    // MARK: 送る口(メインは待たない)

    /// 行を足す。`rows` の id は窓口の写しが振ったもの。親を持つ表の行は、親ごとにまとめて親の子の並びへつなぐ。
    func insert<R: StoredRow>(_ rows: [(id: RecordID, row: R)]) {
        queue.async { [self] in
            var map = models[ObjectIdentifier(R.self)] ?? [:]
            var added: [(row: R, model: R.Model)] = []
            for (id, row) in rows {
                let model = row.makeModel()
                row.write(to: model, changedFrom: nil)
                context.insert(model)
                if map[id] == nil { map[id] = model }
                added.append((row, model))
            }
            models[ObjectIdentifier(R.self)] = map
            if let childType = R.self as? any ChildRow.Type {
                link(childType, added.map { ($0.row as any StoredRow, $0.model as any PersistentModel) })
            }
        }
    }

    /// 行の `old` から変わった欄だけをモデルへ書く。親を持つ表で親の id が変わったら、つなぎ替える。消えた行には何もしない。
    func update<R: StoredRow>(_ type: R.Type, id: RecordID, old: R, new: R) {
        queue.async { [self] in
            guard let model = models[ObjectIdentifier(type)]?[id] as? R.Model else { return }
            new.write(to: model, changedFrom: old)
            if let childType = type as? any ChildRow.Type {
                relink(childType, old: old, new: new, model: model)
            }
        }
    }

    /// 行を消す。`rows` は消す行の今の値(親を持つ表なら、親ごとにまとめて親から外してから消す)。`unlinks` が false なら外さない
    /// (付け替えで移った先の行を譲らせるとき ―― 以前の `rekeyBooks` と同じ)。
    func delete<R: StoredRow>(_ type: R.Type, rows: [(id: RecordID, row: R)], unlinks: Bool = true) {
        queue.async { [self] in
            var map = models[ObjectIdentifier(type)] ?? [:]
            let removing = rows.compactMap { id, row in map[id].map { (id, row, $0) } }
            if unlinks, let childType = type as? any ChildRow.Type {
                unlink(childType, removing.map { ($0.1 as any StoredRow, $0.2) })
            }
            for (id, _, model) in removing {
                context.delete(model)
                map[id] = nil
            }
            models[ObjectIdentifier(type)] = map
        }
    }

    /// 削除の連鎖で消えた子の行を、対応から外す(モデルは連鎖で消える)。
    func forget(_ type: any StoredRow.Type, ids: [RecordID]) {
        queue.async { [self] in
            for id in ids { models[ObjectIdentifier(type)]?[id] = nil }
        }
    }

    /// 表の対応を捨てる(窓口が写しを手放したとき。次に読むときに作り直す)。
    func release(_ type: any StoredRow.Type) {
        queue.async { [self] in models[ObjectIdentifier(type)] = nil }
    }

    /// 変更があれば保存する。
    func save() {
        queue.async { [self] in _ = saveIfChanged() }
    }

    /// 送った仕事の後で保存し、保存できたかを `work` へ渡す(このキューの上で呼ぶ)。
    func save(then work: @escaping @Sendable (_ saved: Bool) -> Void) {
        queue.async { [self] in work(saveIfChanged()) }
    }

    // MARK: 中(`queue` の上)

    private func saveIfChanged() -> Bool {
        guard context.hasChanges else { return true }
        do {
            if faults.failsSave() { throw InjectedFault() }
            try context.save()
            return true
        } catch {
            // 以前は読書位置の保存の失敗を `try?` で黙っていた(I1)。見え方は変えず、ここで 1 か所に記録する。
            Self.logger.error("save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// `RecordFaults` が起こした失敗。
    private struct InjectedFault: LocalizedError {
        var errorDescription: String? { "injected by RecordFaults" }
    }

    /// 足した子の行を、親ごとにまとめて親の子の並びへつなぐ(1 行ずつ足すと逆向きの配列を毎回書き直す ―― CLAUDE.md)。
    private func link<C: ChildRow>(_ type: C.Type, _ added: [(any StoredRow, any PersistentModel)]) {
        var groups: [UUID: [C.Model]] = [:]
        for (row, model) in added {
            guard let row = row as? C, let parent = row.parentID, let model = model as? C.Model else { continue }
            groups[parent, default: []].append(model)
        }
        let parents = models[ObjectIdentifier(C.Parent.self)] ?? [:]
        for (parent, children) in groups {
            guard let parentModel = parents[RecordID(value: parent)] as? C.Parent.Model else { continue }
            parentModel[keyPath: C.children].append(contentsOf: children)
        }
    }

    /// 消す子の行を、親ごとにまとめて親の子の並びから外す。
    private func unlink<C: ChildRow>(_ type: C.Type, _ removing: [(any StoredRow, any PersistentModel)]) {
        var groups: [UUID: Set<ObjectIdentifier>] = [:]
        for (row, model) in removing {
            guard let row = row as? C, let parent = row.parentID else { continue }
            groups[parent, default: []].insert(ObjectIdentifier(model))
        }
        let parents = models[ObjectIdentifier(C.Parent.self)] ?? [:]
        for (parent, children) in groups {
            guard let parentModel = parents[RecordID(value: parent)] as? C.Parent.Model else { continue }
            parentModel[keyPath: C.children].removeAll { children.contains(ObjectIdentifier($0)) }
        }
    }

    /// 親の id が変わった子の行を、前の親から外して新しい親へつなぐ。
    private func relink<C: ChildRow>(_ type: C.Type, old: any StoredRow, new: any StoredRow, model: any PersistentModel) {
        guard let old = old as? C, let new = new as? C, old.parentID != new.parentID else { return }
        unlink(type, [(old, model)])
        link(type, [(new, model)])
    }
}
