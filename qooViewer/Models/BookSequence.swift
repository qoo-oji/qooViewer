import Foundation

/// 本を開いた**一覧の並び**(2026-09-22、利用者の指示)。ライブラリのコレクション・スマートライブラリから本を開いたとき、
/// 「次の本へ」「前の本へ」(キー・メニュー・最後/最初のページでの移動)は、同じフォルダの本ではなく**開いた一覧に
/// 見えていた並び**(検索・絞り込み・並べ替えの後)をたどる。
///
/// `BookOpenRequest.sequence` に載って運ばれ(新しいタブ/ウインドウで開いても一緒に渡る)、`BookOpening.bookSequence` に
/// 置かれる。**一覧の外から本を開く(履歴・ファイルブラウザ・ドロップなど)と消え**、同じフォルダの本をたどる従来の動きに
/// 戻る。一覧をたどって開いた本では、並びを持ったまま `position` だけが進む。
///
/// 並びは開いた時点の写し。一覧の側で後から絞り込みを変えても、開いている本の並びは変わらない(ブラウザの「戻る」と同じ
/// 考え方 ―― 読んでいる最中に行き先が入れ替わらない)。
///
/// nonisolated: `BookOpenRequest`(`WindowGroup(for:)` の値)に載るため。
nonisolated struct BookSequence: Codable, Hashable, Sendable {
    enum Entry: Codable, Hashable, Sendable {
        /// パスで開く本(スマートライブラリ。権限は対象フォルダの許可 ―― FolderAccessStore)。
        case file(path: String)
        /// コレクションの本(開くときは項目のブックマークから、無ければ記録したパスで ―― `BookOpening.openInSequence`、FileSystem の上)。
        /// `path` は項目が見つからなくなったとき(コレクションから外した)の予備。
        case collectionItem(id: UUID, path: String)

        var path: String {
            switch self {
            case .file(let path), .collectionItem(_, let path): path
            }
        }
    }

    let entries: [Entry]
    /// いま開いている(これから開く)本の位置。
    let position: Int

    /// `position` が範囲の外なら nil(空の並びも)。
    init?(entries: [Entry], position: Int) {
        guard entries.indices.contains(position) else { return nil }
        self.entries = entries
        self.position = position
    }

    /// ファイル・フォルダの本の並び。
    init?(files paths: [String], position: Int = 0) {
        self.init(entries: paths.map { .file(path: $0) }, position: position)
    }

    /// 同じ並びで位置だけ変えたもの。
    func moved(to position: Int) -> BookSequence? {
        BookSequence(entries: entries, position: position)
    }

    /// 次(`forward`)/前へたどるときに試す順の位置(近い順)。見つからない本は飛ばして次を試すため、全部を返す。
    /// 端では空(並びの外へは出ない ―― 同じフォルダの本へは戻らない)。
    func candidatePositions(forward: Bool) -> [Int] {
        forward ? Array(entries.indices.suffix(from: position + 1)) : Array(entries.indices.prefix(upTo: position).reversed())
    }
}

extension BookSequence {
    /// コレクションの本の並び(`opening` の位置つき)。見えている並び(検索・並べ替えの後)を渡すこと。
    @MainActor
    static func collection(_ items: [CollectionItemRow], opening item: CollectionItemRow) -> BookSequence? {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        return BookSequence(entries: items.map { .collectionItem(id: $0.id, path: $0.bookID) }, position: index)
    }
}
