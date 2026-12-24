# 2 回目のレビューの指摘(F1〜F5)を窓口へ寄せる ―― 計画(2026-12-13)

目的: 台帳の処置の表とレビューが見つけた、窓口の外でパスを揃える・同定の素材を読む所を共通部品へ寄せ、台帳の検査を差 0 にする。
振り分けは `.claude/plans/identity-review-triage-2026-12-13.md`「2 回目のレビュー」。

## 要件

- R1: F1・F2 の登録・入力の綴りを `PlaceKey.spelling(of:)` にし、呼ぶ側は URL かそのパスを渡す(利用者の発言 2026-12-13「進めて」)。
- R2: F3 の同じ実体の判定を `ItemFacts.isSameEntry` にする(同上)。
- R3: F4 の `ItemRecords.bookmarks(sharing:)` を消し、テストは `bookmarksNow` を使う(同上)。
- R4: F5 の `MountTable` の URL の口を `PlaceKey.spelling(of:)` にし、ファイルに触れない(同上)。
- R5: 台帳の表(処置・関数・宣言ほか)を CI の材料から差 0 にし、台帳の対策(`identity-ledger-countermeasures-plan-2026-12-13.md`)と一緒にコミットする。

## 見える振る舞い

- 比べる答えは変わらない(どこも `PlaceKey` で比べている)。
- 設定に残るフォルダの綴りが、データ側の頭(`/System/Volumes/Data`)の付いたパス と、無い `/private/var|tmp|etc/…` のときだけ頭を外した形になる(F1)。
- 「フォルダへ移動」に データ側の頭(`/System/Volumes/Data`)の付いたパス と打つと頭を外した場所へ行く(F2。行き先の実体は同じ)。
- データ側の頭(`/System/Volumes/Data`)の付いた、ボリュームの下のパスを、そのボリュームが外れていれば「繋がっていない」と答える(F5。以前は「繋がっている」)。

## 調べた結果

.claude/plans/identity-review-triage-2026-12-13.md

## 合意する段

- 段: R2-F 2 回目のレビューの指摘を窓口へ寄せ、台帳を差 0 にする
- 範囲: qooViewer/ViewModels/SecretFolderStore.swift, qooViewer/ViewModels/SmartLibraryStore.swift, qooViewer/ViewModels/FavoriteLocationStore.swift, qooViewer/Views/SidePanelView.swift, qooViewer/Views/FileBrowser/FileBrowserSecretFolderActions.swift, qooViewer/Views/SecretFolderSettingsView.swift, qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift, qooViewer/Services/FileOperations/FileOperationService.swift, qooViewer/Services/Identity/ItemRecords.swift, qooViewer/Services/FileOperations/MountTable.swift, qooViewerTests/*, scripts/ledger/*, scripts/ledger/tables/*, docs/16-resource-ledger.md, .claude/plans/identity-review-triage-2026-12-13.md, .claude/plans/identity-review2-fix-plan-2026-12-13.md, .claude/plans/identity-ledger-countermeasures-plan-2026-12-13.md, .claude/plans/identity-ledger-gap-analysis-2026-12-13.md, .claude/plans/identity-complete-plan-2026-12-13.md, scripts/ci/api-bans-allow.txt
- Bash: 許す

## 段の中身

| 変更 | 要件 | 目的への寄与 | 確かめる項目 |
|---|---|---|---|
| `SecretFolderStore.add`・`SmartLibraryStore.addFolder`・`FavoriteLocationStore.path(for:)` を `PlaceKey.spelling(of:)` に。呼ぶ側 3 か所は URL のパスをそのまま渡す | R1 | 機能ごとの揃えを消す | テスト: データ側の頭(`/System/Volumes/Data`)の付いたパス を足すと頭を外した綴りで残る(直す前の形で落ちる) |
| `FileBrowserGoToFolderSheet.resolve` を `PlaceKey.spelling(of:)` に | R1 | 同上 | 既存の `FileBrowserGoMenuTests` が通り、データ側の頭の行が増える(直す前で落ちる) |
| `refersToSameEntry` を消し `ItemFacts.isSameEntry` を呼ぶ | R2 | 同定の素材の読み手を 1 つに | 既存のファイル操作のテストが通る |
| `bookmarks(sharing:)` を消す | R3 | 口を 1 つに | `ItemRecordsTests` が通る |
| `MountTable.entry(containing: URL)`・`isOnAnUnmountedVolume` を `PlaceKey.spelling(of:)` に | R4 | 窓口がファイルに触れない | テスト: データ側の頭の付いた外れたボリュームのパスが「繋がっていない」(直す前で落ちる) |
| 台帳の表を CI の材料から差 0 に | R5 | 検査を通す | `build-ledger.sh` が 0 で終わる |

## 数(前 → 後)

Swift: 関数 −2(`refersToSameEntry`・`bookmarks(sharing:)`)、状態・公開の口の追加 0。次に足す人が知る決まり: 増えない。

## 自分での点検

- 新しい振る舞いを作っていないか: 揃え方を窓口の 1 つへ寄せるだけ。分岐・状態を足さない。

## 未決

なし
