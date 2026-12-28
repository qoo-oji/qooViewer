/// 取り消し・やり直しの 2 本の積み場所。深さの上限と「新しい操作をしたらやり直し先を捨てる」の決まりはここだけが持つ(ファイル操作の
/// `FileCommandStack`・保存データの削除の `DataUndoStack`・メタデータの編集の `MetadataWorkspace` が使う。積む 1 件の中身は
/// 使う側ごとに違うので型引数にする)。
nonisolated struct UndoHistory<Step> {
    /// 積む深さ。超えたら古いものから捨てる。
    static var depth: Int { 50 }

    var undo: [Step] = []
    var redo: [Step] = []

    /// 新しい操作を積む。捨てたもの(やり直し先と、深さを超えた古いもの)を返す。
    @discardableResult
    mutating func push(_ step: Step) -> [Step] {
        var dropped = redo
        redo.removeAll()
        undo.append(step)
        if undo.count > Self.depth { dropped.append(undo.removeFirst()) }
        return dropped
    }

    /// 積んだものを書き換える(nil を返したものは捨てる)。
    mutating func compactMap(_ transform: (Step) -> Step?) {
        undo = undo.compactMap(transform)
        redo = redo.compactMap(transform)
    }
}
