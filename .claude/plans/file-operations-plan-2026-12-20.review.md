# 段 4 の計画の照合の振り分け

## 1 回目(計画、2026-12-20)

| 番号 | 指摘 | 採否 | 処置 |
|---|---|---|---|
| 1 | `encoded` は同期の関数なので、表紙に指定したページの JPEG 化と復号がメインに乗る | 採る(提供役は `@MainActor`) | 表紙のページは `FileSystem.run` の中から呼ぶまま残す。枠から出すのは 5 か所ではなく 4 か所。表 1 の 5・表 3・表 4 F・表 7 を直した |
| 2 | `shelfPageIsReadBackFromDisk` を足すテストのファイルが表 5 に無い | 採る | 表 5 に足した |
| 3 | `hasTrash(for:mounts:)` の引数を足すと `identity-dispositions.tsv` の鍵が変わる | 採る(66 行目にある) | 引き継ぎに書いた |
| 4 | `encoded` の確かめに書いたテストが `encoded` を通らない | 採る | `shelfPageIsReadBackFromDisk` に替えた |
| 5 | `FileIdentity.matches` の置き場所が違う | 採る | 表 5 を直した |
| 6 | PDF の書誌としおりは `frameworkURL` で渡している | 採る(変えない結論は同じ) | 表 7 の分類を直した |
| 7 | 移動の確かめは 2 回ずつではない | 採る | 表 1 の 1 を直した |
| 8 | `hasTrash`・`canTrash` の確かめが間接的 | 採る | 直に確かめている既存のテストに替えた |
| 9 | 移動のマウントの表を 1 件ごとに読む形になりうる | 採る(不一致ではなく実装の注意) | 表 3 の `confirmingLocks` に書いた |

## 2 回目(実装の差分、2026-12-20)

| 番号 | 指摘 | 採否 | 処置 |
|---|---|---|---|
| 1 | `bulkRenameIsRefusedWhenAnyChosenItemOpensDuringTheLockPrompt` の「名前が変わらない項目」が、番号の並びでは変わる | 採る(`BulkRename.plan` と並びの既定で確かめた) | ロックする項目を `z.txt` にし、`F00001.txt` が 1 番で今の名前のままになる形にした |
| 2 | `ImageExporterTests` に `await await` が 2 か所 | 採る(置き換えの事故) | 元へ戻した |
| 3 | 引き継ぎの 2 件(`identity-dispositions.tsv` の行、調査 R11 の参照)がまだ | 採る | 参照を足した。台帳の行も書き直し、差 0 を確かめた |
| 4 | 表 2 の行数が書かれていない | 採る | `--count` の値(-74 行)を書いた |
