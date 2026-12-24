import Foundation
import SwiftData

/// 保存データの行の窓口(`Records`)が返す・受け取る行の id(2026-12-14、DB 操作の共通部品化の段 1 ―― .claude/plans/db-commonization-plan-2026-12-14.md)。
///
/// 中身は窓口が行ごとに振る番号で、SwiftData の `PersistentIdentifier` ではない。SwiftData の識別子は挿入した直後は仮のもので、
/// 保存すると別の値に替わる(提案 §11 の検索の結果)ので、それを鍵にすると「作った行を後で直す」が保存をまたいで引けなくなる。
/// 窓口の外はこの値を比べる・持つだけで、中身を読まない。
nonisolated struct RecordID: Hashable, Sendable {
    let value: UUID
}

/// 窓口が扱う行の値の型の約束(全部の表)。機能が見るのは値の型(例: `ReadingStateRow`)と `Records` だけで、`@Model` の型は窓口の
/// フォルダ(Services/Persistence/)の外に出さない。準拠は値とモデルの写し替えだけを持ち、表の性質は下の約束で宣言する:
/// 本の鍵を持つ表は `RecordRow`、自前の id を持つ表は `IdentifiedRow`、親を持つ表は `ChildRow`(段 5 でコレクションの 3 つの表のために
/// 分けた。本の鍵の約束は段 1〜4 の名前 `RecordRow` のまま)。
nonisolated protocol StoredRow: Equatable, Sendable {
    associatedtype Model: PersistentModel

    /// モデルの今の値から行を作る。
    init(model: Model)
    /// 新しいモデルを作る(挿入はしない)。欄の値は続けて `write(to:changedFrom: nil)` が書く。親への関係は窓口がつなぐ(`ChildRow`)。
    func makeModel() -> Model
    /// `old` から変わった欄だけをモデルへ書く(`old` が nil なら全部)。同じ行を 2 つのウインドウが別々の欄で直しても、
    /// 互いの欄を古い値で書き戻さない(ViewerViewModel.persistState の「このウインドウで変えた欄だけ」と同じ)。
    func write(to model: Model, changedFrom old: Self?)

    // 窓口だけが使う、行の型を消した口。窓口と実行者の本体は `any StoredRow` だけを扱い、型の要る仕事をここへ頼む ―― 本体を総称にすると、
    // 表の数だけ同じ機械語ができた(2026-12-20 の実測で 248KB)。既定の実装(下の拡張)を使い、準拠する型は書かない。

    /// 表の全部の行を、モデルと組で読む(組の配列は作らない ―― 起動のときに何万行も読む)。
    static func fetch(in context: ModelContext, _ body: (_ model: any PersistentModel, _ row: any StoredRow) -> Void) throws
    /// 欄を書き終えた新しいモデル(`makeModel` + 全部の欄)。
    func makeWrittenModel() -> any PersistentModel
    func write(toErased model: any PersistentModel, changedFrom old: any StoredRow)
    func isSame(as other: any StoredRow) -> Bool
    /// 自前の id(`IdentifiedRow`)・本の鍵(`RecordRow`)・親の id(`ChildRow`)。持たない表は nil。
    var ownID: UUID? { get }
    var bookKey: String? { get }
    var parentKey: UUID? { get }
}

nonisolated extension StoredRow {
    static func fetch(in context: ModelContext, _ body: (_ model: any PersistentModel, _ row: any StoredRow) -> Void) throws {
        for model in try context.fetch(FetchDescriptor<Model>()) { body(model, Self(model: model)) }
    }

    func makeWrittenModel() -> any PersistentModel {
        let model = makeModel()
        write(to: model, changedFrom: nil)
        return model
    }

    func write(toErased model: any PersistentModel, changedFrom old: any StoredRow) {
        guard let model = model as? Model, let old = old as? Self else { return }
        write(to: model, changedFrom: old)
    }

    func isSame(as other: any StoredRow) -> Bool { other as? Self == self }

    var ownID: UUID? { nil }
    var bookKey: String? { nil }
    var parentKey: UUID? { nil }
}

/// 本の鍵を持つ表の性質(本の鍵の列・ページの鍵の書き換え・本ごとに何行か)。窓口は宣言どおりに付け替え・消去・本ごとの読みを行い、
/// どの機能の表かは知らない。
nonisolated protocol RecordRow: StoredRow {
    /// 本の鍵(`MangaBook.id` = 本のパス)。付け替え・本ごとの消去・本ごとの読みはこの列で行う。
    var bookID: String { get set }
    /// 本ごとに何行を持つ表か(2026-12-14、段 3 で 2 通りから 3 通りに)。1 行の表は `insert` が同じ鍵の行を書き換えて 1 行に保ち、
    /// 付け替えで同じ行き先へいくつもの元が向かうときの動かし方もこれで決まる(`Records.rekeyBooks`)。
    static var rowsPerBook: RowsPerBook<Self> { get }

    /// ページの鍵(`PageRef.sortKey`)を持つ欄を `relocate` で書き換える(nil が返った鍵はそのまま)。フォルダの本の鍵は絶対パスなので、
    /// 付け替えで窓口が `PageKeyRelocation` を渡して呼ぶ。本の設定は鍵を任意の列と鍵の並び(JSON の配列)に持つので、列の一覧ではなく
    /// 行が自分で書き換える(段 3)。
    mutating func relocatePageKeys(_ relocate: (String) -> String?)

    /// 付け替えで、題がファイル名から作った題なら新しいファイル名の題にする(段 7。コレクションの本のキャプション ―― 利用者や読み込みが
    /// 入れた題は残す)。題を持たない表は何もしない(下の拡張)。
    mutating func relocateTitle(fromBookID old: String, toBookID new: String)

    /// 付け替えで移った先にあっても、移ってくる行に場所を譲ってよい行か(2026-12-14、段 4。メタデータのファイル名の読みだけの行 ――
    /// 消してもまた同じ行ができる)。`rekeyBooks` は、移った先の行がすべて譲ってよい行で、元に譲らない行があれば、移った先の行を消してから
    /// 動かす。既定は false(下の拡張)。
    var yieldsToRelocatedRow: Bool { get }

    /// 同じ本の行 `other` と、ページの鍵まで同じか(`.onePerPage` だけ。ほかの表はいつも真)。窓口が 1 つの鍵に 1 行を保つのに使う。
    func sharesPage(with other: any StoredRow) -> Bool
    /// 本の鍵・ページの鍵・題を、移った先のものにした行。
    func relocated(to newBookID: String) -> any StoredRow
}

/// 同定の記録の札を持つ表(2026-12-16、段 8。.claude/plans/db-stage8-window-pairs-plan-2026-12-16.md)。行を作る口(`Records.insert(_:anchors:)`)が
/// 手がかりを受け取り、窓口がその本の記録にこの札を付ける ―― 行を作る所が別に登録を呼ぶ形だと、取り消しの戻しのように呼び忘れる所が
/// 出た。札を持たない表は `UnownedRow` で、手がかりを受け取らない `insert` はそちらだけが選べる(どちらかを必ず宣言する)。
nonisolated protocol OwnedRow: RecordRow {
    static var owner: ItemRecords.Owner { get }
}

/// 同定の記録の札を持たない表(`OwnedRow` のコメント)。
nonisolated protocol UnownedRow: StoredRow {}

/// 自前の id を持つ表(段 5。提案 §6.9 の L2)。窓口の行の id(`RecordID`)をこの値にするので、起動をまたいで同じ行を指せる
/// (表紙のファイル名・選択・固定の指定が行の id を使う)。同じ id の行が 2 つ読まれたら、先に読んだほうを残す。
nonisolated protocol IdentifiedRow: StoredRow {
    var id: UUID { get }
}

nonisolated extension IdentifiedRow {
    var ownID: UUID? { id }
}

/// 親を持つ表(段 5。提案 §6.8 の N5)。窓口が親への関係をつなぐ: 足すときは同じ親の子をまとめてつなぎ、消すときは親ごとにまとめて外してから
/// 消し(1 冊ずつつなぐ・外すと、逆向きの配列を毎回書き直して 1 万冊で 7.9 秒 ―― CLAUDE.md)、親を消したら子と孫を写しからも消し、
/// 親の id が変わったらつなぎ替える。親のモデルの子の並びは、削除の連鎖(`deleteRule: .cascade`)を持つ関係であること。
nonisolated protocol ChildRow: IdentifiedRow {
    associatedtype Parent: IdentifiedRow
    /// 親の行の id(親が無ければ nil)。
    var parentID: UUID? { get set }
    /// 親のモデルの子の並び。
    static var children: ReferenceWritableKeyPath<Parent.Model, [Model]> { get }

    /// 子をまとめて親の並びへつなぐ・外す(既定の実装を使う。`StoredRow` の「型を消した口」)。
    static func attach(_ models: [any PersistentModel], to parent: any PersistentModel)
    static func detach(_ models: Set<ObjectIdentifier>, from parent: any PersistentModel)
}

nonisolated extension ChildRow {
    /// 親の行の型(窓口が、親を消したときに子の写しを外すのに使う)。
    static var parentRowType: any StoredRow.Type { Parent.self }

    var parentKey: UUID? { parentID }

    static func attach(_ models: [any PersistentModel], to parent: any PersistentModel) {
        (parent as? Parent.Model)?[keyPath: children].append(contentsOf: models.compactMap { $0 as? Model })
    }

    static func detach(_ models: Set<ObjectIdentifier>, from parent: any PersistentModel) {
        (parent as? Parent.Model)?[keyPath: children].removeAll { models.contains(ObjectIdentifier($0)) }
    }
}

nonisolated extension RecordRow {
    var bookKey: String? { bookID }

    func sharesPage(with other: any StoredRow) -> Bool {
        guard case .onePerPage(let pageKey) = Self.rowsPerBook else { return true }
        return (other as? Self)?[keyPath: pageKey] == self[keyPath: pageKey]
    }

    func relocated(to newBookID: String) -> any StoredRow {
        var new = self
        new.relocatePageKeys { PageKeyRelocation.relocated($0, fromBookID: bookID, toBookID: newBookID) }
        new.relocateTitle(fromBookID: bookID, toBookID: newBookID)
        new.bookID = newBookID
        return new
    }

    /// 譲らない(読書位置・ブックマーク・レイアウト。移った先に行があれば、どの表も動かさない)。
    var yieldsToRelocatedRow: Bool { false }

    /// 題を持たない。
    mutating func relocateTitle(fromBookID old: String, toBookID new: String) {}

    /// 本ごとに何行も持つ表か(`.many`)。
    static var holdsManyRowsPerBook: Bool {
        if case .many = rowsPerBook { return true }
        return false
    }
}

/// 本ごとに何行を持つ表か。1 行の表(本ごと、またはページごと)は、窓口が書き込みで同じ鍵に 1 行を保つ(`Records.insert`)。
enum RowsPerBook<Row> {
    /// 本ごとに 1 行(読書位置・本のレイアウトの設定)。
    case one
    /// 本とページの組ごとに 1 行(ページ単位のレイアウト・画像の向き)。列はその表のページの鍵。
    case onePerPage(KeyPath<Row, String>)
    /// 本ごとに何行も(ブックマーク)。`rows(bookID:)` はその本の行を全部、読み込み・作った順で返す。
    case many
}

/// 本の表のモデルが持つ、2026-12-13 から読み書きしない旧列(ブックマーク・識別子)の値(段 6)。同定の記録の移行だけが読む
/// (`Records.legacyAnchors(of:)` → `ItemRecords.migrateIfNeeded`)。`date` は同じ本の写しのどのブックマークを採るかを決める行の日時。
nonisolated struct LegacyAnchor: Sendable {
    let bookID: String
    let bookmarkData: Data?
    let identifier: FileNodeIdentifier?
    let date: Date
}

/// 旧列を持つモデル(ブックマーク・本の設定・メタデータ・コレクションの本)。窓口の中(`Records.legacyAnchors(of:)`)だけが読む。
/// モデルは `nonisolated HoldsFileNode` も並べて書く。書かないと Xcode 26 の Swift がその準拠をメインアクタ限定とみなし、`PersistentModel` の
/// 約束に合わないとして拒む(2026-12-20、CI だけが落ちた。Xcode 27 は書かなくても通す)。
nonisolated protocol HoldsLegacyAnchors: PersistentModel, HoldsFileNode {
    var legacyAnchor: LegacyAnchor { get }
}
