import CoreGraphics

/// サムネイルの枠の縦横比(幅/高さ)を、読み込めたページの実寸から決める(ページ一覧とプログレスバーのサムネイル。
/// 2026-12-18 に 2 つの写しをまとめた。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B19)。
///
/// - 初期値は 0.66。以前は 0.75 固定(ページ一覧)・1 : 1.2 の枠(プログレスバー)だったが、多くの漫画はもっと縦長(≒0.66)で、
///   サムネイルの左右にプレースホルダの帯が残った(ユーザー報告)。
/// - 「最初の1枚」ではなく、**複数ページの中央値**に合わせる。先頭だけ横長のカバーがある本(ユーザー報告)で、その1枚に枠の形が
///   引きずられないようにするため。中央値なら少数の外れ値(横長カバーや見開き)は無視され、多数派の通常ページに枠が合う。
/// - 中央値を確定したら以降は動かさない(サンプルが増えるたびに枠の形が変わってちらつくのを防ぐ)。
/// - 極端な値でレイアウトが破綻しないよう 0.35〜2.0 へ収める。
struct PageAspectSampler {
    private var samples: [CGFloat] = []
    private var measured: CGFloat?

    /// 実際に使う縦横比。確定前は初期値。
    var aspect: CGFloat {
        (0.35...2.0).clamping(measured ?? 0.66)
    }

    /// サンプルを1つ受け取り、目標数(9。短い本では総ページ数)に達したら中央値を確定する。
    mutating func record(_ aspect: CGFloat, pageCount: Int) {
        guard measured == nil, aspect.isFinite, aspect > 0 else { return }
        samples.append(aspect)
        guard samples.count >= min(pageCount, 9) else { return }
        let sorted = samples.sorted()
        measured = sorted[sorted.count / 2]
    }
}
