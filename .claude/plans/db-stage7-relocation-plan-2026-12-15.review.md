# 段 7 の計画 ―― 照合役の指摘の振り分け

- 2026-12-15、計画の 1 回目の照合

| # | 指摘 | 採否 | 直した所 |
|---|---|---|---|
| 1 | 開いたときのコレクションの付け替えを `rekeyBooks` へ移すとメインの仕事が変わる(索引で引く → 表の全行を回る)のに前後の計測が無い | 採る(CLAUDE.md の計測の決まり) | 表 5・表 6 に 1 万件の計測のテスト |
| 2 | 段の一覧の 7 の確かめ「4 つのストアの自前の付け替えの関数が無い」に当たらない | 採る(読み方を書く) | 表 7 の判断の行 |
| 3 | `relocate` は「保存しない」が誤り(`rekeyBooks`・`saveAndNotify` が保存する) | 採る | 表 3 relocate |
| 4 | `.many` の表なので `plan.bookIDs` をそのまま渡すと同じ行き先へ全部が動く | 採る(`plan.moves` で絞る) | 表 3 reconcileBookIDIfMoved、表 4 の候補 |
| 5 | 閉じた後(`didRelease`)に窓口の行が動く差 | 採る(`didRelease` の確かめを残す。CollectionStore.swift:408 と同じ) | 表 3、表 4 |

- 2026-12-15、実装の照合

| # | 指摘 | 採否 | 直した所 |
|---|---|---|---|
| 1 | 計測のテストのコメントが「表の全行を回る」のまま | 採る | CollectionStageSevenTimingTests.swift の型コメント |
| 2 | 計画の表 6「表 1 の 4」が古い説明と行番号のまま | 採る | 表 6 |
| 3 | `reconcileBookIDIfMoved` の戻り値の説明が「読書位置を付け替えるのに使う」のまま | 採る(同じ文の 4 つのストアとも) | BookmarkStore・LayoutStore・BookMetadataStore・CollectionStore の説明 |
| 4 | AppState の `records` が nil だと 4 つのストアの付け替えも飛ぶ(以前は読書位置だけが飛び、ストアは動いた) | 採る(以前と同じに) | `relocate` の `records` を optional にし、nil なら読書位置と記録だけ飛ばす。表 3 |
| 5 | CLAUDE.md・make-plan.py・主計画の変更が表 5 に無い | 採らない | 前のセッションが残した未コミットの変更(計画の書き方の手順と段 6 の引き継ぎ)で、段 7 の変更ではない。コミットを分ける |
