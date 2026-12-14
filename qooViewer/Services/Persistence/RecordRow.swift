import Foundation
import SwiftData

/// 保存データの行の窓口(`Records`)が返す・受け取る行の id(2026-12-14、DB 操作の共通部品化の段 1 ―― docs/plans/db-commonization-plan-2026-12-14.md)。
///
/// 中身は窓口が行ごとに振る番号で、SwiftData の `PersistentIdentifier` ではない。SwiftData の識別子は挿入した直後は仮のもので、
/// 保存すると別の値に替わる(提案 §11 の検索の結果)ので、それを鍵にすると「作った行を後で直す」が保存をまたいで引けなくなる。
/// 窓口の外はこの値を比べる・持つだけで、中身を読まない。
struct RecordID: Hashable, Sendable {
    let value: UUID
}

/// 窓口が扱う行の値の型の約束。機能が見るのは値の型(例: `ReadingStateRow`)と `Records` だけで、`@Model` の型は窓口の
/// フォルダ(Services/Persistence/)の外に出さない。
///
/// 準拠は値とモデルの写し替えと、表の性質(本の鍵の列・ページの鍵の書き換え・本ごとに何行か)を宣言する。窓口は宣言どおりに付け替え・
/// 消去・読みを行い、どの機能の表かは知らない。ほかの表が要る性質(親子・同定の記録の札など)は、その表を窓口へ移す段で足す
/// (段 1 は読書位置、段 2 はブックマークが使う分だけ)。
protocol RecordRow: Equatable {
    associatedtype Model: PersistentModel

    /// 本の鍵(`MangaBook.id` = 本のパス)。付け替え・本ごとの消去・本ごとの読みはこの列で行う。
    var bookID: String { get set }
    /// 本ごとに何行を持つ表か(2026-12-14、段 3 で 2 通りから 3 通りに)。1 行の表は `insert` が同じ鍵の行を書き換えて 1 行に保ち、
    /// 付け替えで同じ行き先へいくつもの元が向かうときの動かし方もこれで決まる(`Records.rekeyBooks`)。
    static var rowsPerBook: RowsPerBook<Self> { get }

    /// ページの鍵(`PageRef.sortKey`)を持つ欄を `relocate` で書き換える(nil が返った鍵はそのまま)。フォルダの本の鍵は絶対パスなので、
    /// 付け替えで窓口が `PageKeyRelocation` を渡して呼ぶ。本の設定は鍵を任意の列と鍵の並び(JSON の配列)に持つので、列の一覧ではなく
    /// 行が自分で書き換える(段 3)。
    mutating func relocatePageKeys(_ relocate: (String) -> String?)

    /// 付け替えで移った先にあっても、移ってくる行に場所を譲ってよい行か(2026-12-14、段 4。メタデータのファイル名の読みだけの行 ――
    /// 消してもまた同じ行ができる)。`rekeyBooks` は、移った先の行がすべて譲ってよい行で、元に譲らない行があれば、移った先の行を消してから
    /// 動かす。既定は false(下の拡張)。
    var yieldsToRelocatedRow: Bool { get }

    /// モデルの今の値から行を作る。
    init(model: Model)
    /// 新しいモデルを作る(挿入はしない)。欄の値は続けて `write(to:changedFrom: nil)` が書く。
    func makeModel() -> Model
    /// `old` から変わった欄だけをモデルへ書く(`old` が nil なら全部)。同じ行を 2 つのウインドウが別々の欄で直しても、
    /// 互いの欄を古い値で書き戻さない(ViewerViewModel.persistState の「このウインドウで変えた欄だけ」と同じ)。
    func write(to model: Model, changedFrom old: Self?)
}

extension RecordRow {
    /// 譲らない(読書位置・ブックマーク・レイアウト。移った先に行があれば、どの表も動かさない)。
    var yieldsToRelocatedRow: Bool { false }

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
