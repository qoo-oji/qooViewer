# 照合役の指摘の振り分け(db-stage10-documents-plan-2026-12-16)

## 1 回目(計画の案、実装前)

| 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 理由・処置 |
|---|---|---|---|---|---|---|---|
| A1 FileIO に揃えず呼んだスレッドのまま(段 10 の目的・R4) | 主計画:204・提案 I8・規則 concurrency:13-19 | 無し | 毎回(元画像の削除はメインで同期) | LayoutStore.swift:638・700・713 がメインで同期に消す | 1 | 採る | 表 1 の 4 を「FileIO の上で」に書き換え、例外を起動の読み込み(依頼者の決定)とストアの削除に限った。表 4 に「読み書きのスレッド」の組 |
| A2 「コンテナは FileIO の目的に当たらない」は規則と食い違う | 規則 concurrency:13-19 | 無し | ― | コメント「アプリの領域だが決まりに揃えた」(SmartLibraryCatalog.swift:471) | 1 | 採る | 表 7 からその判断の行を消した |
| A3 規則の符号化をメインで頼みのたびに行う形になる | CLAUDE.md の計測 | 無し | 規則の編集のたび | MetadataRulesStore.swift:494-534 | 1 | 採る | 値の写しを渡し、符号化は `saveLatest` の閉包で FileIO の上に(表 4)。メインの仕事が変わるので表 1 の 5 で前後を測る |
| A4 表 4 の候補に「揃えない」がある | CLAUDE.md 表 4 の決まり | 無し | ― | ― | 1 | 採る | 候補を 2 つの揃え方にし、規則の形(写す)を選んだ。差を表 2 の 2・3 に |
| A5 DiffPane の台帳の判定を「後で直す」と約束の形で書いた | CLAUDE.md「no promises」 | 無し | ― | ― | 1 | 採る | fs-owners の行を今「選択」へ直し、CI の材料で差 0 を確かめた。表 7 は「台帳の漏れ」で原因を書いた |
| B1 置き場の倒し方の内訳が違う | コードとの食い違い | 無し | ― | MetadataCorpusStore.swift:44-48・SmartLibraryCatalog.swift:186-190 | 1 | 採る | 内訳を数え直し(一時フォルダ 2・`NSTemporaryDirectory` 2・nil 7)、表 3 の各置き場に倒し方を書いた |
| B2 ページ一覧を作り直さないとリソースモニタが「—」になる | 見える差 | 無し | 「今すぐ削除」のたび | BookPageListCache.swift:443-446 | 1 | 採る | 表 4「全部消す」をページ一覧だけ `create` する形にし、差 0。表 6 に pageListsComeBackEmptyAfterRemovingAll |
| B3 窓口の `write` がいつも親を作るとページ一覧の振る舞いが変わる | 作り直せるデータの差 | 無し | 外から消されたときだけ | touch.tsv のページ一覧の `store` | 1 | 採る | `write` に `creatingFolders` を足し、ページ一覧だけ偽(表 4「書き込みの前のフォルダ作り」、差 0) |
| C1 リソースモニタの置き場と全削除の置き場が窓口の外に残る | 表 1 の 1・8 | 無し | ― | ResourceMonitorView.swift:190-207・QooViewerApp.swift:530-570 | 1 | 採る | 表 1 の 6 と表 3 に `StorageUsageScanner.appLocations`・`DocumentFolder.resetTargets` を足した |
| C2 JSON のまま残す根拠が無い(Q19) | requirements Q19 | 無し | ― | ― | 1 | 採る | 表 7 に主計画:122-124 の決定(段 11 の S3 を含む)を根拠として書いた |
| C3 計測が無い | CLAUDE.md の計測 | 無し | ― | ― | 1 | 採る | 表 1 の 5 と表 6 の DocumentsTimingTests(メインの隙間・FileIO を通した読み書きの時間) |
| C4 提案の `DocumentID` の形との違いの判断が無い | 提案 §6.5 | 無し | ― | ― | 1 | 採る | 丸ごとの文書 5 つを `DocumentRef` の `static` で宣言し、キャッシュは名前を計算するので宣言できないことを表 7 に |
| D「失敗したら作ってやり直す」分岐を足す | CLAUDE.md「no rare-case branches」 | 無し | ― | ― | 1 | 採る | その案を消した(B3 の `creatingFolders` で今の書き方のまま) |
| E 移すファイルの関数が表 5 に無い | make-plan.py 手順 8 | 無し | ― | ― | 1 | 採る(手順どおり) | 移す 2 つのファイルの関数は、実装の後に --consumed が出した名前で表 5 を書き直す(手順 8)。窓口の置き場の `static` は今の表 5 に足した |

## 2 回目(実装の照合、2026-12-16)

| 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 理由・直し |
|---|---|---|---|---|---|---|---|
| 下書きの `holdsSaving` と写せなかったときの NSLog が新しく入った | 表 2 の 2 | 影響なし | ― | **既存**(6fecf869 の MetadataDraftStore.swift:29・49-50 に同じ旗とログがある) | 1 | 不採用 | 段 10 で足したものではない。変えたのはログの写しの名前の出し方だけ |
| メインで同期の例外の書き出し(Documents.swift・docs/06・規則)が起動の読み込みと RecordStoreFiles だけで、全削除の予約の実行(起動・終了)・表紙の分離の移行・起動時の keepAside が漏れている | 表 1 の 4・表 7 | 無し | 読む人が見落とす | 文書の新しい書き方の漏れ | 1 | 採用 | 3 か所とも 3 つの例外を並べる形に直し、表 7 の行に終了時を足した |
| docs/06 が `QooViewerApp.deleteStoreFiles` を参照している | docs を保つ | 無し | 参照先が無い | 移した関数の参照の直し漏れ | 1 | 採用 | `RecordStoreFiles.deleteStoreFiles` に直した(docs/13 は経緯の記録なので残す) |

