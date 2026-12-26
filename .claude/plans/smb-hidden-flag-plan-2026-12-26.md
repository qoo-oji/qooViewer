# NAS へ写した・書き出した項目が隠れたまま残るのを直す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | NAS(SMB)へコピー・移動・書き出し・エイリアス作成・フォルダに展開した項目が、隠れずに見える |
| 2 | 直すのはファイルを置く共通部品(`Services/FileSystem/`・`Services/FileItems/`)の中だけ。機能・ボリュームの種類ごとの分岐を足さない |
| 3 | 利用者が自分で隠した項目の写しと、隠した項目を置き換えた書き出しは隠したまま |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | SMB の NAS へコピー(別ボリュームからの移動)したファイル・フォルダが「隠し」のまま残り、Finder・ファイルブラウザ・Windows で見えない | 隠れない。元が隠しなら写しも隠し(今と同じ) | ファイル(「隠し」の印だけ。中身・日時は変わらない) | ファイルブラウザ・Finder の一覧 | docs/15 1277〜 |
| 2 | SMB の NAS へ書き出した本・表紙・画像・規則・保存データが「隠し」のまま残る | 隠れない。置き換える相手が隠しなら隠したまま(今と同じ) | ファイル(同上) | 書き出し先のフォルダ | docs/15 1277〜 |
| 3 | SMB の NAS に作ったエイリアスも同じ一時名の置き方 | 隠れない | ファイル(同上) | ファイルブラウザ・Finder の一覧 | docs/15 1277〜 |
| 5 | SMB の NAS の上で「フォルダに展開」したフォルダも、作業フォルダの隠れた名前から改名して置く | 隠れない | ファイル(同上) | ファイルブラウザ・Finder の一覧 | docs/15 1277〜 |
| 4 | コードの量(--count、HEAD から) | 行 +13・型の宣言 ±0・func +1(印を外す口) | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| clearHiddenFlagLeftByTemporaryName | `func clearHiddenFlagLeftByTemporaryName(at url: URL)`(`FileAccess`) | 無し。`setInfo` はロック・日時・タグだけ(Services/FileSystem/Writing.swift を見た)。印を見るのは既存の `info` の `ItemFlags.hidden` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 一時名から置いた後の印 | 外さない(コピー・置く・エイリアス・フォルダに展開の 4 か所) | 共通の口で置いた後に外す・一時名の点をやめる | 0・1 | 共通の口で置いた後に外す | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/FileSystem/ItemChanges.swift | FileAccess.clearHiddenFlagLeftByTemporaryName(at:) | 無し(表 3) |
| qooViewer/Services/FileSystem/ItemChanges.swift | FileAccess.copyItem(_:to:allowsCloning:onBytesCopied:) | 表 3 の口と `info` を使う |
| qooViewer/Services/FileItems/FileItems+Archives.swift | FileItems.placeExtracted(_:of:into:placement:access:) | 表 3 の口を使う |
| qooViewer/Services/FileItems/FileItems.swift | FileItems.place(_:at:) | 表 3 の口と `info` の `ItemFlags.hidden` を使う |
| qooViewer/Services/FileItems/FileItems.swift | FileItems.makeAlias(of:naming:access:) | 表 3 の口を使う |
| qooViewerTests/FileOperations/WriteSideTests.swift | テスト 5 本を足す | テスト |
| docs/15-file-browser.md | 一時名の節に足す | 文書 |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1 | copyKeepsHiddenFlagOfSource(元の印のとおりになる) | CI |
| 2・一時名から置いた後の印 | placeClearsHiddenFlag(新しく置く・置き換える・隠した相手) | CI |
| 3・clearHiddenFlagLeftByTemporaryName | clearHiddenFlagKeepsLock(隠しだけ外す) | CI |
| 3・clearHiddenFlagLeftByTemporaryName | dotNamedItemStaysHidden(点で始まる名前は隠しのまま) | CI |
| 5 | extractedFolderIsNotHidden(作業フォルダの印) | CI |
| 1 | copyKeepsHiddenFlagOfSource(加えて Debug 版の制御口 fileBrowserTransfer で、合成のファイルとフォルダを NAS へ写す) | 実機(SMB のサーバーが付ける印は手元のボリュームで起きない。画面の操作は無し) |
| 4 | --count | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 名前を変えた後に外す | 実機の NAS の実測: 置く前に外すと残る、置いた後に外すと消える。Samba Bug 14977 に似た報告 |
| 根拠を求められた判断 | エイリアス(3)・書き出し(2)は実機で確かめない | 同じ口・同じ置き方で、1 の実機の確かめが口を通る |
| 範囲外 | 利用者が NAS の上で `.名前` を `名前` に変えたとき印が残りうる | 利用者が隠した項目かアプリから区別できない。今回の報告に無い |
| 範囲外 | 印が残る仕組みが macOS 側か NAS 側か | 未確認。外す手順はどちらでも同じ |
