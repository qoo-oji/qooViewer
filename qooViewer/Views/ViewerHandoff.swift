import SwiftUI
import Combine

/// ウインドウに出す本(ビューア)を切り替えるときに、**新しい本に見せるものができるまで前の中身を出しておく**ための受け渡し役。
/// ContentView が 1 ウインドウに 1 つ持つ。
///
/// ■ なぜ要るか(2026-09-27、表示の切り替えの監査の 7)
/// ViewerView は本ごとに作り直し(`.id(book.id)`)、ビューモデルは `currentImages = []` から始まって、最初の見開きは init の後に
/// 非同期でデコードする。そのため、ホーム → 本・次の本・前の本・新しいウインドウで開く、のたびに、ページ領域が 1〜3 フレーム
/// (33〜50ms)ビューアの地(黒)だけになっていた(画面の取り込みで毎回実測)。
/// そこで、`AppState.currentBook` が別の本になったら、先にその本のビューモデルを作って最初の見開きを読ませ、揃うまでは今の中身
/// (前の本のビューア、またはホーム)を出したままにする。見せるものができたら、そのビューモデルを渡して ViewerView を作る。
/// 見せるものは次のどれか(どれもビューモデルの知らせで、ここでは時間を決めない):
/// - 最初の見開きの絵
/// - 読めなかったという知らせ(`unreadablePageIndex`)
/// - 待っている印(`isWaitingForPageImage`)。大きな本・遅いボリュームでは、地の上にこの回転表示を出して読み込みを待つ
///
/// ビューモデルは最初の見開きをビューの大きさに関係なく読む(`ViewerViewModel.loadCurrentSpread`)ので、ビューより先に作ってよい。
/// 使われずに捨てるビューモデル(待っている間にさらに別の本・ホームへ替わった)は `releaseResources()` で資源を手放す。
///
/// 「同じ本」かどうかは `viewIdentity(of:)`(`MangaBook.viewerIdentity`)で見る(パスとシークレットフォルダの本か。
/// StackNest の参照ファイルの本は参照の中身も)。
@MainActor
final class ViewerHandoff: ObservableObject {
    /// いまビューアに出している本とそのビューモデル。nil ならビューアを出していない(ホームなど)。
    @Published private(set) var shown: Entry?

    struct Entry {
        let book: MangaBook
        let model: ViewerViewModel
    }

    /// 最初の見開きを待っている本。
    private var pending: Entry?
    /// 待ち終わりのきっかけ(新しい本に見せるものができた知らせ)。
    private var readinessSubscription: AnyCancellable?

    /// `AppState.currentBook` が変わったら呼ぶ。
    /// - Parameter makeModel: その本のビューモデルを作る(ViewerView の init と同じ引数で)。
    func update(to book: MangaBook?, makeModel: (MangaBook) -> ViewerViewModel) {
        guard let book else {
            discardPending()
            shown = nil
            return
        }
        // 同じ本(ページの並べ替え・除外で中身だけ変わった、同じ本の開き直し)は、今までどおり同じ ViewerView のまま
        // (`.id(viewIdentity)` が同じなので、ビューモデルも作り直されない)。シークレットフォルダかが変わった開き直しは別の本と
        // して作り直す(ビューモデルの `skipsPersistence` は作るときに決まるので、外観だけ替わって書き込みが残る食い違いになる)。
        if let shown, Self.viewIdentity(of: shown.book) == Self.viewIdentity(of: book) {
            discardPending()
            self.shown = Entry(book: book, model: shown.model)
            return
        }
        if let pending, Self.viewIdentity(of: pending.book) == Self.viewIdentity(of: book) {
            self.pending = Entry(book: book, model: pending.model)
            return
        }
        discardPending()
        let model = makeModel(book)
        pending = Entry(book: book, model: model)
        let bookID = Self.viewIdentity(of: book)
        // 最初の値(まだ読んでいない空)を除けば、次に入るのは読み終えた結果。読めなかったときも空が入る(`showImages`)。
        readinessSubscription = model.$currentImages.dropFirst().map { _ in }
            .merge(with: model.$isWaitingForPageImage.filter { $0 }.map { _ in })
            .first()
            .sink { [weak self] in
                self?.showPending(bookID: bookID)
            }
    }

    private func showPending(bookID: MangaBook.ViewerIdentity) {
        guard let pending, Self.viewIdentity(of: pending.book) == bookID else { return }
        stopWaiting()
        self.pending = nil
        shown = pending
    }

    /// ビューア(ViewerView とビューモデル)を作り直す単位。本の id に、シークレットフォルダの本かと StackNest の参照を足したもの。
    static func viewIdentity(of book: MangaBook) -> MangaBook.ViewerIdentity {
        book.viewerIdentity
    }

    private func stopWaiting() {
        readinessSubscription?.cancel()
        readinessSubscription = nil
    }

    /// 待っている本を捨てる(使わなかったビューモデルの資源を手放す)。
    func discardPending() {
        stopWaiting()
        if let pending {
            pending.model.releaseResources()
            self.pending = nil
        }
    }
}
