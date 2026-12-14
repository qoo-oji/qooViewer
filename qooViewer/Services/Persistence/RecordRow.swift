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
/// 準拠は値とモデルの写し替えと、表の性質(本の鍵の列・ページの鍵の列・本ごとに 1 行か)を宣言する。窓口は宣言どおりに付け替え・
/// 消去・読みを行い、どの機能の表かは知らない。ほかの表が要る性質(親子・同定の記録の札など)は、その表を窓口へ移す段で足す
/// (段 1 は読書位置、段 2 はブックマークが使う分だけ)。
protocol RecordRow: Equatable {
    associatedtype Model: PersistentModel

    /// 本の鍵(`MangaBook.id` = 本のパス)。付け替え・本ごとの消去・本ごとの読みはこの列で行う。
    var bookID: String { get set }
    /// 選び方(本ごとに 1 行の表で行が重なっていたとき)に使う更新日。新しい行を採る(I10)。
    var updatedAt: Date { get }
    /// ページの鍵(`PageRef.sortKey`)を持つ列。フォルダの本の鍵は絶対パスなので、付け替えで `PageKeyRelocation` が書き換える。
    static var pageKeyColumns: [WritableKeyPath<Self, String?>] { get }
    /// 本ごとに 1 行の表か(読書位置は true、ブックマークは false)。true の表で行が重なっていたら、`rows(bookID:)` は更新日の新しい
    /// 1 行を返す(I10)。false の表では、その本の行を全部返す(2026-12-14、段 2)。
    static var holdsOneRowPerBook: Bool { get }

    /// モデルの今の値から行を作る。
    init(model: Model)
    /// 新しいモデルを作る(挿入はしない)。欄の値は続けて `write(to:changedFrom: nil)` が書く。
    func makeModel() -> Model
    /// `old` から変わった欄だけをモデルへ書く(`old` が nil なら全部)。同じ行を 2 つのウインドウが別々の欄で直しても、
    /// 互いの欄を古い値で書き戻さない(ViewerViewModel.persistState の「このウインドウで変えた欄だけ」と同じ)。
    func write(to model: Model, changedFrom old: Self?)
}
