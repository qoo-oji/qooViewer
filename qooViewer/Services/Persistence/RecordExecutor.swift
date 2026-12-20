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
    func load(_ type: any StoredRow.Type) -> [(id: RecordID, row: any StoredRow)]? {
        queue.sync {
            let fetched: [(model: any PersistentModel, row: any StoredRow)]
            do {
                if faults.failsFetch(String(describing: type)) { throw InjectedFault() }
                fetched = try type.fetch(in: context)
            } catch {
                Self.logger.fault("fetch failed for \(String(describing: type), privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
            var map: [RecordID: any PersistentModel] = [:]
            var rows: [(id: RecordID, row: any StoredRow)] = []
            for (model, row) in fetched {
                let id = RecordID(value: row.ownID ?? UUID())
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
    func insert(_ type: any StoredRow.Type, _ rows: [(id: RecordID, row: any StoredRow)]) {
        queue.async { [self] in
            let added = rows.map { id, row in
                let model = row.makeWrittenModel()
                context.insert(model)
                if models[ObjectIdentifier(type)]?[id] == nil { models[ObjectIdentifier(type), default: [:]][id] = model }
                return (row: row, model: model)
            }
            link(type, added)
        }
    }

    /// 行の `old` から変わった欄だけをモデルへ書く。親を持つ表で親の id が変わったら、前の親から外して新しい親へつなぐ。消えた行には
    /// 何もしない。
    func update(_ type: any StoredRow.Type, id: RecordID, old: any StoredRow, new: any StoredRow) {
        queue.async { [self] in
            guard let model = models[ObjectIdentifier(type)]?[id] else { return }
            new.write(toErased: model, changedFrom: old)
            guard old.parentKey != new.parentKey else { return }
            unlink(type, [(old, model)])
            link(type, [(new, model)])
        }
    }

    /// 行を消す。`rows` は消す行の今の値(親を持つ表なら、親ごとにまとめて親から外してから消す)。`unlinks` が false なら外さない
    /// (付け替えで移った先の行を譲らせるとき ―― 以前の `rekeyBooks` と同じ)。
    func delete(_ type: any StoredRow.Type, rows: [(id: RecordID, row: any StoredRow)], unlinks: Bool = true) {
        queue.async { [self] in
            let removing = rows.compactMap { id, row in
                models[ObjectIdentifier(type)]?.removeValue(forKey: id).map { (row: row, model: $0) }
            }
            if unlinks { unlink(type, removing) }
            for (_, model) in removing { context.delete(model) }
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

    /// 足した子の行を、親ごとにまとめて親の子の並びへつなぐ(1 行ずつ足すと逆向きの配列を毎回書き直す ―― CLAUDE.md)。親を持たない表では
    /// 何もしない(`unlink` も)。
    private func link(_ type: any StoredRow.Type, _ added: [(row: any StoredRow, model: any PersistentModel)]) {
        forEachParent(type, added) { type, models, parent in type.attach(models, to: parent) }
    }

    /// 消す子の行を、親ごとにまとめて親の子の並びから外す。
    private func unlink(_ type: any StoredRow.Type, _ removing: [(row: any StoredRow, model: any PersistentModel)]) {
        forEachParent(type, removing) { type, models, parent in
            type.detach(Set(models.map { ObjectIdentifier($0) }), from: parent)
        }
    }

    private func forEachParent(
        _ type: any StoredRow.Type, _ rows: [(row: any StoredRow, model: any PersistentModel)],
        _ body: (any ChildRow.Type, [any PersistentModel], _ parent: any PersistentModel) -> Void
    ) {
        guard let type = type as? any ChildRow.Type, let parents = models[ObjectIdentifier(type.parentRowType)] else { return }
        var groups: [UUID: [any PersistentModel]] = [:]
        for (row, model) in rows {
            if let parent = row.parentKey { groups[parent, default: []].append(model) }
        }
        for (parent, children) in groups {
            if let parent = parents[RecordID(value: parent)] { body(type, children, parent) }
        }
    }
}
