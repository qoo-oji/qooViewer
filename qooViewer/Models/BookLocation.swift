import Foundation

/// 登録済みの本1冊が「いまどうなっているか」。コレクションの実体確認(`CollectionStore`)が
/// 本ごとにこれを出し、一覧の淡い表示・「本が見つかりません」の文言・
/// 起動時の掃除(`CollectionStore.missingBookSweep`)の判定に使う。
///
/// ■ なぜ Bool(あるか / 無いか)では足りないのか
/// 以前は「ブックマークが解決できて実体もあるか」の Bool だけを持っていた。淡く描くだけなら
/// それで足りるが、**行を消してよいかの判断には使えない**。見つからない理由には、消しても
/// よいもの(実体が無くなった)と、消してはいけないもの(ボリュームが付いていない、
/// ブックマーク自体が使えなくなった)が混ざっている。
nonisolated enum BookLocation: Equatable, Sendable {
    /// 場所が分かり、実体もある。
    case found(URL)
    /// **ボリュームは付いているのに、どの手がかりでも実体に届かない。** 削除・ゴミ箱を空にした・
    /// 別のボリュームへ移した、のいずれか(この3つは区別できない。だから文言は「見つからない」
    /// であって「削除された」ではない)。掃除の対象になるのはこれだけ。
    case missing
    /// その本があったボリュームがマウントされていない。外付けを外しているだけなので何も言えない。
    case volumeUnavailable
    /// ボリュームは付いているが、場所を確定できない。保存してあるブックマークが使えなくなった
    /// (別のMacへ移行した・Time Machineから戻した等)場合がこれで、**実体は別の場所に生きて
    /// いるかもしれない**。消してはいけない。
    case unreachable

    /// 一覧を淡く描くかどうかの従来の判定(`.found`以外はすべて淡く描く)。
    var exists: Bool {
        if case .found = self { return true }
        return false
    }

    var url: URL? {
        if case .found(let url) = self { return url }
        return nil
    }
}

nonisolated extension BookLocation {
    /// 同定の共通の判定(`FileJudgement`)の答えを、この型へ写す(2026-12-06、計画の段 2。以前は `BookLocationResolver` が
    /// コレクションの行のブックマーク・パス・ボリューム UUID から自前で割り出していた)。画面と文言は今までのまま。
    ///
    /// - 在る・綴り違い・動いた → `.found`(綴り違い・動いたは、判定がアプリの中の移動と同じ知らせで付け替えを流す)
    /// - ゴミ箱の中 → `.missing`(ゴミ箱の中まで追ったものは「ある」に数えない ―― 2026-09-19 の監査の H2。同期の確認で
    ///   尋ねないための印は呼ぶ側が別に持つ)
    /// - 未接続 → `.volumeUnavailable`、見つからない → `.missing`、確かめられない → `.unreachable`
    init(_ status: FileJudgement.Status, recordedPath: String, isDirectory: Bool) {
        let hint: URL.DirectoryHint = isDirectory ? .isDirectory : .notDirectory
        switch status {
        case .present: self = .found(URL(filePath: recordedPath, directoryHint: hint))
        case .respelled(let path): self = .found(URL(filePath: path, directoryHint: hint))
        case .moved(let path, _): self = .found(URL(filePath: path, directoryHint: hint))
        case .inTrash, .missing: self = .missing
        case .offline: self = .volumeUnavailable
        case .unverifiable: self = .unreachable
        }
    }
}
