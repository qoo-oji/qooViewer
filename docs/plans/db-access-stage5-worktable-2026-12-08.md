# 段 5 の作業表: 値の型(2026-12-08)

計画 `db-access-plan-2026-12-07.md` §4 の段 5。仕様 `db-access-spec-2026-12-07.md` の M1d・V10・R14、§8.2 の 78 ファイル。窓口ごとに小段に分け、
各小段で、その窓口の関数の引数・戻り値を `@Model` から値の型へ変え、§8.2 の該当ファイルを直し、直のアクセスの検査の許可の残りから
その窓口の `@Model` の型名を消す(計画 §4 の段 5)。

| 小段 | 窓口 | 状態 |
|---|---|---|
| 5a | 読書位置 | 確かめた(下の §1) |
| 5b | ブックマーク | 実装した(下の §2) |
| 5c | レイアウト | ― |
| 5d | メタデータ | ― |
| 5e | コレクション | ― |
| 5f | 同定の記録 | ― |

## 1. 5a 読書位置(確かめだけ)

段 2 で値の型で作った。`ReadingStateStore` の公開の関数が返す・受け取るのは `ReadingStateStore.Value`(値の型)と、開いている本の書き口
`ReadingStateStore.Handle`(行を `fileprivate` に握る ―― 窓口の外からは行に触れない)だけ。窓口の外で `BookReadingState` の型名を書くのは、
コンテナを作る所(`QooViewerApp.modelTypes`)と起動前の移行(`StoreHintMigration` ―― 表 D の D-29、そのまま)と、削除の知らせの鍵の型
(`BookReadingStateDeletionNotification` ―― `@Model` ではない)だけ(2026-12-08 に grep で確かめた)。直す所は無い。

## 2. 5b ブックマーク

### 2.1 洗い出し(読むだけのエージェント、2026-12-08)

`Bookmark` の行を受け取る・持つ所は、アプリ 16 ファイル・テスト約 20 ファイル。使い方の分類と、値の写しへ替えたときに見え方が変わりうる所:

- 属性を読むだけ: ほとんど(`ViewerAction`・`ComicInfoXML` は `Bookmark` の型を使っていない ―― §8.2 の数は名前の一致の拾い過ぎ)。
- 行の属性を直に書き換える: `ViewerViewModel` のシークレットの窓の写し(`ephemeralBookmarks` の番号)と、静的な `BookmarkStore.resolveKeys`
  (渡された行を書き換えていた)。→ 写しは作り直す形に、計算は値の上で行い、行へ書くのは窓口の中(`applyRewritten`)だけにした。
- 行の観測で描き直していた所: サイドパネルの名前(`SidePanelView`)。改名の後、ビューアの読み直しが**同じ行の配列**を代入するので
  `.onChange(of: viewModel.bookmarks)` は発火せず、名前は行の観測で変わっていたと見られる。→ 値の型は**全部の欄で比べる**ので配列が変わり、
  既存の道(`.onChange` → `AppState.updateCurrentBookmarks` → サイドパネル・メニュー)で描き直される。編集ウインドウの右ペインはストアを
  観測していて、改名のたびにストアが一覧を組み直して知らせるので、値でも描き直される。
- 行を窓口へ戻す: 削除・改名。→ id で頼む(`delete(bookmarkID:)`・`deleteRecording(ids:)`・`renameBookmarks(renames: [(bookmarkID:newName:)])`)。
  古い一覧の行を渡して消した行に触れうる作りが無くなった(安全側)。

### 2.2 窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `rows(forBookID:)`・`bookmarks(forBookID:)` | `[Bookmark]` | `[BookmarkValue]` |
| `rename(_:to:)` | 行を受け取る | 窓口の中だけ(`renameRow`)。外は `rename(bookmarkID:to:)` |
| `renameBookmarks(bookID:renames:)` | `(bookmark: Bookmark, newName:)` | `(bookmarkID: UUID, newName:)`(id で引き直し、もう無い行は飛ばす) |
| `delete(_:)` | 行 | `delete(bookmarkID:)` |
| `deleteRecording(_:)` | `[Bookmark]` → `[Bookmark.Snapshot]` | `deleteRecording(ids:)` → `[BookmarkValue]` |
| `restore(_:)`・`deleteAllBookmarksRecording` | `Bookmark.Snapshot` | `BookmarkValue`(以前の控えの型をそのまま値の型にした) |
| `resolveKeys(forBookID:extraTargets:…)` | 写しの行 `[Bookmark]` | `[BookmarkValue]`(呼び出し側は対応表で作り直す) |
| 静的な `resolveKeys(for:…)` | 行を書き換える | 値の上で計算し、行へ書くべき値(`rewritten`)を返す(書くのは窓口の `applyRewritten`) |

`BookmarkValue`(Models/Bookmark.swift)は全部の欄で比べる `Equatable`・`Hashable`・`Identifiable`・`Sendable`。`Bookmark.Snapshot` は窓口の中だけの別名。

### 2.3 変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `rows`・`bookmarks(forBookID:)` | R14(値は写し) | メイン | なし | その本の行を値へ写すだけ(1 冊ぶん) |
| 窓口の `resolveKeys`・`renumberBookmarks`・`applyRewritten` | 保存は変わったときだけ 1 回(今と同じ) | メイン | なし | その本の行だけ |
| `renameBookmarks`・`delete(bookmarkID:)`・`deleteRecording(ids:)` | 消した行を読まない(id で引き直す) | メイン | なし | 1 冊ぶんの辞書を作る・全件の写しを引く(以前と同じ) |
| `ViewerViewModel.reloadBookmarks` | シークレットの窓は書かない(R5) | メイン | なし | 1 冊ぶん |
| 画面(`SidePanelView`・`ViewerView`・`ContentView`・`BookmarkListView`・`BulkRenameBookmarksSheet`・`QooViewerApp` のメニュー) | 描き直しの契機は今の道(R14) | メイン | なし | 型が変わるだけ |

### 2.4 結果

- 窓口の外で `Bookmark` の型名を書くのは、窓口・モデル・コンテナを作る所・起動前の移行と、保存先の形を確かめるテストだけになった
  (直のアクセスの検査: 許可の残り 297 → 287 行)。
- テスト: 鍵の解決のテストを値の上の計算(`rewritten`)で確かめる形に、改名・削除のテストを id で頼む形に直した。入口のテスト
  `BookmarkEntryTests.aRenameReachesTheViewerAndTheMenuListAsNewValues`(改名がビューアの一覧に新しい値として届き、`AppState` の一覧へ渡る)を足した。
- §8.2 の行のうち、ブックマークだけが対象だった 4 ファイル(`ViewerAction`・`ComicInfoXML`・`ViewerView`・`StoredBookLocator`)と、段 4 で消えた
  `BookDataDeletion` を済にした(根拠は直のアクセスの検査)。ただし `ViewerAction`・`ComicInfoXML`・`StoredBookLocator` は**候補の誤検出**で、5b の前から
  `@Model` の型名は 0 件だった(§8.2 の数は文字列 `"Toggle Bookmark"`・`"Bookmark="` や、`StoredBookLocator.Material.bookmarks: [Data]` を拾ったもの)。
  `ViewerView` の「ブ: bookmarks, delete」が値と id になったことを固定しているのは、窓口(`BookmarkStore.swift`)の `Bookmark` の数のほう(段 5b のレビュー R5b-4)。
  ほかのファイルの行は、残りの窓口(5c〜5f)が済んでから。
- 段のレビュー(2026-12-08): 振り分けは `db-access-review-triage-2026-12-07.md` の「段 5b のレビュー」(R5b-1〜R5b-7)。直したもの: 通常の窓で鍵の解決の前に値を
  読んでいた(R5b-1 ―― 鍵の無い行が除外ページの判定をすり抜けた。以前の形に戻すとテストが落ちることを確かめた)、削除が全件をなめていた(R5b-2 ―― 値の
  本の ID ごとに引く `deleteRecording(_: [BookmarkValue])`・`delete(bookmarkID:bookID:)`)、不要な別名・古いコメント(R5b-3)、作業表の書き添え(R5b-4)、
  台帳の `BookDataDeletion`(R5b-5)、テストの名前と足りない場面(R5b-7)。止まって報告: R5b-6(表 E に `AppState.currentBookmarks` の受け手の行が無い)→ 利用者の決定 A で行を足した(S2 は未・一部 ―― 画面の中の `.onChange` の 1 行は段 10 の実機の目視)。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,678・失敗 0・既知の問題 1(レビューの直しの後)。`check-all.sh` が通る。
