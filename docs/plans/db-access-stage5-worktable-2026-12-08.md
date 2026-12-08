# 段 5 の作業表: 値の型(2026-12-08)

計画 `db-access-plan-2026-12-07.md` §4 の段 5。仕様 `db-access-spec-2026-12-07.md` の M1d・V10・R14、§8.2 の 78 ファイル。窓口ごとに小段に分け、
各小段で、その窓口の関数の引数・戻り値を `@Model` から値の型へ変え、§8.2 の該当ファイルを直し、直のアクセスの検査の許可の残りから
その窓口の `@Model` の型名を消す(計画 §4 の段 5)。

| 小段 | 窓口 | 状態 |
|---|---|---|
| 5a | 読書位置 | 確かめた(下の §1) |
| 5b | ブックマーク | 実装した(下の §2) |
| 5c | レイアウト | 実装した(下の §3) |
| 5d | メタデータ | 実装した(下の §4) |
| 5e | コレクション | 実装した(下の §5) |
| 5f | 同定の記録 | 実装した(下の §6) |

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

## 3. 5c レイアウト

### 3.1 洗い出し(読むだけのエージェント、2026-12-08)

- 窓口の外へ `@Model` を出す関数は 3 つだけ: `bookLayoutSettings(forBookID:)`(アプリ 35 か所)・`pageOverrides(forBookID:)`(17 か所)・
  `pageOverride(forBookID:pageKey:)`(アプリ 0、テストだけ)。`PageRotationOverride` は外へ出ていない(`pageRotations` は辞書)。引数に取る関数は無い。
- 呼び出し側はほぼすべて属性を読むだけ。窓口の外で行を書き換えるのはテスト 1 か所(`ShelfCoverSeparationTests` ―― 移行の前の形を作る)だけ。
- **行の観測で描き直していた所**: コレクションの中・コレクションの一覧の札(`CollectionDetailView`・`CollectionGridView`)とインスペクタのコレクションの札
  (`HomeInspectorPane`)の表紙の切り出し位置。2 画面は `.layoutDataDidChange` で `layoutRevision` を増やすが本体で読んでいない(SwiftUI は読まれない
  `@State` の変化では描き直さない ―― 2026-12-08 に確かめた)。インスペクタは購読も無い。→ スマートライブラリの画面と同じく、本体で `layoutRevision` を
  読む形にする(インスペクタには購読も足す)。
- **ビューアが本の設定を持ち続ける**(`ViewerViewModel.bookLayoutSettings`): 以前は行そのものなので、窓口が書くと取り直す前から新しい値が見えた。
  値にすると、書いてから読み直す(約 16 ms まとめる)までの間は古い。その間に読む「上書きがあるか」の判定(表示モード・読み方向の切り替え)は、
  使う時に窓口から読む形にする(見え方を変えない ―― R1)。
- **メインの負担**: 起動時のコレクション表紙の控え(1 万冊)、本を名指ししない知らせのたびの表紙の控え・ファイルブラウザの絵の鍵の取り直し、
  編集ウインドウの左ペインの本体の評価のたび、掃除のウインドウ。読むたびに値を丸ごと写すと、1 冊あたりの属性の読み出しが 2〜3 回から 17 回に増える。
  → それらの所には、目的に絞った軽い口を置く(下の表)。

### 3.2 窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `bookLayoutSettings(forBookID:)` | `BookLayoutSettings?` | `BookLayoutValue?`(行は窓口の中の `settingsRow(forBookID:)`) |
| `pageOverrides(forBookID:)` | `[PageLayoutOverride]` | `[PageLayoutValue]`(行は `overrideRows(forBookID:)`) |
| `pageOverride(forBookID:pageKey:)` | `PageLayoutOverride?` | `PageLayoutValue?`(行は `overrideRow(forBookID:pageKey:)`) |
| (新)`coverCropAnchor(forBookID:)` | ― | 表紙の札・スマートライブラリ・表紙の指定(1 属性だけ読む) |
| (既存)`shelfCoverPageKey(forBookID:)`・`shelfCoverImageFileName(forBookID:)` | 1 属性 | そのまま(表紙の抽出の控え・ファイルブラウザの絵の鍵が使う ―― レビュー R5c-5) |
| (新)`excludedPageKeys(forBookID:)` | ― | 除外したページの鍵だけ(表紙の抽出の控え ―― R5c-5) |
| (新)`bookLevelLayout(forBookID:)` | ― | 読み方向・見開き・ページ順の 3 属性(保存データの書き出し ―― R5c-4) |
| (新)`pageOrderOverride(forBookID:)` | ― | 表紙の指定の無い本のページ順(表紙の抽出の控え) |
| (新)`layoutUpdatedAt(forBookID:)`・`hasSettingsRow(forBookID:)`・`hasPageOverrides(forBookID:)` | ― | 編集ウインドウの左ペインの日付・掃除のウインドウの有無 |

値の型(Models/BookLayoutSettings.swift・PageLayoutOverride.swift): `BookLayoutValue`(保存する欄をすべて写す)と `PageLayoutValue`(ページの鍵と状態)。
計算の属性(`readingDirectionOverride`・`forcedDisplayMode`・`pageOrderOverride`・`coverCropAnchor`・`isBookLevelSettingEmpty`・`hasCoverOverride`・
`hasShelfCoverOverride`・`holdsNonExportedData`)は、行と値が同じ約束(`BookLayoutFields`)に適合して 1 か所で書く(計算を 2 か所に書かない)。
`pageOrderOverride` の JSON は今と同じく読んだ時に解く(値を作る時には解かない)。

### 3.3 変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `bookLayoutSettings`・`pageOverrides`・`pageOverride`(値) | R14(値は写し) | メイン | なし | 1 冊ぶん(本の設定は 17 属性を写す ―― 全冊を回る所では使わない) |
| `coverCropAnchor`・`excludedPageKeys`・`bookLevelLayout`・`pageOrderOverride`・`layoutUpdatedAt`・`hasSettingsRow`・`hasPageOverrides` | R9 | メイン | なし | 以前と同じ属性の数だけ読む(1〜3。除外は除外の行の鍵だけ) |
| 表紙の抽出の控え・ファイルブラウザの絵の鍵・札とスマートライブラリのセル・編集ウインドウの左ペイン・掃除のウインドウ | R9 | メイン | なし | 目的に絞った口へ替えた(以前と同じ回数) |
| ビューアの表示モード・読み方向の切り替え | R1(見え方を変えない)・監査 V-13(差し替えの確認中は書かない ―― R5c-1) | メイン | なし | 切り替え 1 回に 1 冊ぶんの値を 1 回 |
| コレクションの中・一覧の札、インスペクタの札 | R14(描き直しの契機) | メイン | なし | 本体で数を読むだけ |

### 3.4 結果

- 窓口の外へ `BookLayoutSettings`・`PageLayoutOverride` の行を出さなくなった(直のアクセスの検査: 許可の残り 287 → 286 行。ビューア・書き出し・テストの
  型名が消え、移行を確かめるテストが保存先の行を直に書き換える 1 か所が増えた ―― 仕様 M7 の許した形)。
- 計算の属性は行と値が同じ約束(`BookLayoutFields`)と手順(`BookLayoutCoding`)を使う(2 か所に書かない)。
- 描き直し: コレクションの中・一覧の札は本体で `layoutRevision` を読む形に、インスペクタの札は知らせの購読と数を足した(どれも以前は行の観測)。
  画面の中なので、見た目の確かめは段 10 の実機の目視へ回す。
- ビューアの切り替えは、上書きがあるかを使う時に窓口から読む。入口のテスト `LayoutValueEntryTests.togglesSeeOverridesWrittenElsewhereBeforeTheReload`
  (持っている値で判定する以前の形に戻すと落ちることを確かめた。上書きはビューアの今の値にしてから切り替える ―― R5c-10)、
  `togglesDuringAPendingReplacementLeaveTheRowAlone`(差し替えの確認中は書かない ―― R5c-1)と `valuesAreSnapshots`(値は写し・目的に絞った口はすべて値と同じ答え)。
- 既存のテスト: 付け替えの前に取った値を付け替えの後に見ていた 1 か所(`StoreHintMigrationTests` の外部のカバー画像)を取り直す形にした。
- **§8.2 の 5 行が済である理由は構造**(レビュー R5c-9): 窓口の関数の署名が値(`BookLayoutValue`・`PageLayoutValue`・`BookmarkValue`)を返すので、
  窓口の外のコードは行を受け取れない(コンパイラが決める)。台帳の根拠の `check-persistence-access.sh` は型名が窓口の外に残っていないことを、
  `LayoutValueEntryTests.valuesAreSnapshots` は値が写しであることを確かめる。ブックマークも使う 3 ファイルだけ `BookmarkEntryTests` の名前の変更のテストを添える。
- §8.2 の行のうち、ブックマークとレイアウトだけが対象だった 5 ファイル(`CoverOverrideController`・`ShelfCoverImportViewModel`・`BookLayoutEditorViewModel`・
  `BookmarkListView`・`BulkRenameBookmarksSheet`)を済にした。
- 全体のテストの 1 回目で、5c と関係の無い `StackNestReadingSyncTests`(閉じてから 2 秒以内に位置を送ったかを時計で確かめる)が 1 回だけ外れた(3.9 秒)。
  単独・2 回目の全体では通る。時計の上限で確かめる形が重いときに外れるもので、既存の形(CLAUDE.md の「時間ではなく条件で待つ」に合っていない)。
  利用者へ報告する。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,683・失敗 0・既知の問題 1(レビューの直しの後)。`check-all.sh` が通る。

## 4. 5d メタデータ

### 4.1 洗い出し(2026-12-08)

窓口の外へ `@Model BookMetadata` を出す関数は 4 つ:
`metadata(forBookID:)`(アプリ 22 か所・テスト約 60 か所)、`allMetadata()`(書き出し 1 か所・テスト 1 か所)、
2 つの `upsert`(戻り値。使う所は無い ―― テストが `_ =` で捨てるだけ)。
受け渡しの値の型 `BookMetadataRecord`(`record(forBookID:)`・`allRecords()`)は前からある。

- 属性を読むだけ: すべて。窓口の外で行を書き換えるのはテスト 1 か所だけ
  (`StorePersistenceTests` ―― 取り込みの印を立てて保存し、開き直す)。
- 名前の一致の拾い過ぎ: `MetadataRulesStore`・`QooMetaLocalization`・`MetadataWorkspace`・`BookMetadataRecord` の
  `QooMetaKit.BookMetadata`(qooMeta の型)。CLAUDE.md の約束どおり別名 `QMBookMetadata` で書く
  (別名を決める 1 行だけが残る)。
- 型の名前の静的な口: `currentFieldsVersion`・`numericVolume`・`exportableVolumeText`(書き出し・保存データの JSON・テスト)。
  → 行と値が共有する読み方 `BookMetadataCoding` へ移す(行も値もそれを使う)。
- 描き直しの契機: メタデータの窓口は書くたびに `@Published` の `revision` を進める。ストアを観測する画面
  (インスペクタ・スマートライブラリ・編集ウインドウ)は値でも同じ契機で描き直される(5c の札とは違い、行の観測に頼っていない)。
- **メインの負担**(全冊・全行を回る所。値を丸ごと写すと 1 冊あたりの読み出しが 1〜4 回から 19 回に増える):
  - 書き出しの窓の対象の本(登録済みの全冊の `isParsedOnly`)と行ごとの「メタデータあり」、題と著者の種(行ごと)
  - 掃除のウインドウの「メタデータあり」(行ごと)
  - 保存データの読み込みの「上書きしない行か」(項目ごと)
  - 題の解決(`BookTitleResolver` ―― 書き込みのたびに控えを捨てて、棚の全冊を引き直す)
  - 鍵を外した後の直した欄の絞り込み(書いた本ごとに、待った後の確かめ ―― 1 冊を 1 回の読み直しは値のまま)
  → それらの所には、目的に絞った軽い口を置く(下の表)。

### 4.2 窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `metadata(forBookID:)` | `BookMetadata?` | `BookMetadataValue?`(行は窓口の中の `row(forBookID:)`) |
| `allMetadata()` | `[BookMetadata]` | `[BookMetadataValue]` |
| `upsert(…)` の 2 つ | `BookMetadata?` | `BookMetadataValue?` |
| (新)`hasUserMetadata(forBookID:)` | ― | 読みだけの行でない行があるか(4 属性。書き出し・掃除・読み込み) |
| (新)`title(forBookID:)` | ― | 題だけ(題の解決) |
| (新)`titleAndAuthor(forBookID:)` | ― | 題と先頭の著者(書き出しの種) |
| (新)`values(forBookID:)` | ― | 欄の値(題の解決の検索の文字列 ―― 以前と同じ読み出し) |
| (新)`rowState(forBookID:)` | ― | ロック・直した欄・ルールセット(鍵を外した後の絞り込み・インスペクタ) |
| (新)`isLocked(forBookID:)` | ― | ロックだけ(下書きの移行・インスペクタ) |
| (既存)`bookIDsWithUserMetadata` | ― | そのまま(書き出しの窓の対象 ―― 登録済みの全冊を値にして絞らない) |

値の型(Models/BookMetadata.swift): `BookMetadataValue`(保存する欄をすべて写す)。計算の属性
(`authors`・`values`・`edits`・`isParsedOnly`・`rowState`・`record`・`sortableVolume`・`isEmpty`・`numericSeriesIndex`・`exportableVolumeSort`)は、
行と値が同じ約束(`BookMetadataFields`)と手順(`BookMetadataCoding`)を使う(計算を 2 か所に書かない)。

### 4.3 変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `metadata(forBookID:)`・`allMetadata()`(値) | R14(値は写し) | メイン | なし | 1 冊ぶん 19 属性(全冊を回る所では使わない)。書き出しは全欄を読むので以前と同じ |
| 目的に絞った口(上の表の新) | R9 | メイン | なし | 以前と同じ属性の数(1〜4。`values` は以前と同じ欄) |
| 書き出しの窓・掃除・読み込み・題の解決・ビューアの題・鍵を外した後の確かめ(1496 行) | R9 | メイン | なし | 目的に絞った口へ替えた(以前と同じ回数。書き出しの窓の対象は既存の集合 1 回) |
| ビューアの取り込みの要否・インスペクタ・編集ウインドウ(675・1503 行)・デバッグの口 | R14 | メイン | なし | 1 冊ぶんの値を 1 回 |

### 4.4 見え方の違い

- 書き出しは、本を準備した時点のメタデータの値を書く(レビュー R5d-1)。以前は `PreparedBook` が生きた行を持ち、上書きの確認を待つ間に別の窓で直した値や、
  消した行を読みえた。題・著者の上書き(`titleOverrides`・`authorOverrides`)と同じ時点に揃い、消した行を読む危うさも無くなる。仕様 R14(値は写し)のとおり。

### 4.5 済にした行の対応表(マス / 何が保証するか / 入口 / 根拠)

段 5 の手順(2026-12-08、利用者の決定 ―― 5c・5d のレビューで同じ種類の指摘が 2 回出たため): 済にする行ごとにこの表を書いてから台帳へ写す。
「構造」は窓口の関数の型が値を返すことで決まる(コンパイラが確かめる。窓口の外のコードは行を受け取れない)。検査 `check-persistence-access.sh` は、
そのファイルに `@Model` の型の名前が残っていないことを確かめる。テストは、そのファイルの入口を通るものだけを挙げる。

| マス(D2) | 何が保証するか | 通る入口 | 根拠 |
|---|---|---|---|
| `LibraryJSONSchema` | 構造(書き出しの形は値から作る) | 保存データの書き出し → 読み込み | 検査、`LibraryImportTests.metadataLockRoundTrips` |
| `BookMetadataRecord` | 構造(受け渡しの形は約束の拡張で作る) | 窓口の `record(forBookID:)` | 検査、`MetadataValueEntryTests.narrowAccessorsAgreeWithTheValue` |
| `MetadataDraftStore` | 構造(`isLocked(forBookID:)`) | 下書きの移行 | 検査、`MetadataDraftStoreTests.draftsMoveIntoTheDatabase`(ロックした行を飛ばす道を通る) |
| `MetadataRulesStore` | 名前の一致の拾い過ぎ。許可の残りの 1 つは別名 `QMBookMetadata` を決める行(qooMeta の型) | ― | 検査 |
| `QooMetaLocalization` | 名前の一致の拾い過ぎ(qooMeta の型を別名で書いた) | ― | 検査 |
| `BookExportViewModel` | 構造(`PreparedBook.metadata` は値、行ごとの「メタデータあり」と種は絞った口) | 一覧の組み立て(`applyEligibleBookIDs`)・種 | 検査、`MetadataValueEntryTests.exportRowsAndTitlesGiveTheSameAnswers`、`BookExportViewModelTests.seededTitlesFollowTheMetadataUntilEdited` |
| `BookTitleResolver` | 構造(絞った口 `title`・`values`) | 題・検索の文字列 | 検査、`MetadataValueEntryTests.exportRowsAndTitlesGiveTheSameAnswers` |
| `CbzExportViewModel` | 構造(値と `BookMetadataCoding`) | CBZ の書き出し | 検査、`ExportFormatViewModelTests.theVolumeToggleReachesComicInfo` |
| `MetadataGenerator`・`SmartLibraryCatalog`・`LibraryImportWindow` | 名前の一致の拾い過ぎ(HEAD の時点で `metadata(` を呼んでいない。`allRecords`・`isRegistered`・JSON の欄) | ― | 検査 |
| `ViewerViewModel` | 構造(題は `titleAndAuthor`、取り込みの要否は値) | 開いているビューアの題 | 検査、`PersistenceViewerPinTests.metadataChangesRebuildTheOpenViewersTitle`、`MetadataValueEntryTests.viewerTitleGivesTheSameAnswer`(ブックマーク・レイアウトは 5b・5c の根拠) |
| `HomeInspectorMetadataSection` | 構造(`LoadedRow` は値から、鍵・行の形は絞った口) | 画面の中(テストの口が無い) | 検査(見た目は段 10 の実機) |

テストが以前の形を見分けるか(戻して落ちることを確かめた結果):

| テスト | 戻した形 | 結果 |
|---|---|---|
| `narrowAccessorsAgreeWithTheValue`・`exportRowsAndTitlesGiveTheSameAnswers` | `hasUserMetadata` を「行があれば真」に | 落ちた(`LibraryImportTests.metadataLockRoundTrips` も落ちた) |
| `narrowAccessorsAgreeWithTheValue`・`exportRowsAndTitlesGiveTheSameAnswers`・`viewerTitleGivesTheSameAnswer` | `titleAndAuthor` の題と著者を入れ替えて | 落ちた(`PersistenceViewerPinTests.metadataChangesRebuildTheOpenViewersTitle` は題を含むかだけ見るので落ちない ―― 足した `viewerTitleGivesTheSameAnswer` で見分ける) |
| `valuesAreSnapshots` | 生きた行を返す形 | 試していない(戻すと戻り値の型が変わり、テストがコンパイルできない)。レビューが読みで「書いた後に前の値を読む所で落ちる」と確かめた |

### 4.6 記述とコメントの突き合わせ(実装の後)

この差分で書いた作業表の記述(§4.1〜4.5)とコメント(`BookMetadata.swift`・`BookMetadataRecord.swift`・`BookMetadataStore.swift` の絞った口・
呼び出し側 7 ファイル)を、最終の差分と一つずつ突き合わせた(レビュー R5d-4 の後、2026-12-08)。直したもの: 約束の型コメントの `edits` の置き場所の理由、
`bookIDsWithUserMetadata` の読む属性の数、§4.1 の静的な口の移し先、§4.1・§4.3 の「鍵を外した後」(1496 行は絞った口、1503 行は 1 冊ぶんの値を 1 回)、
`ExportFormatViewModelTests` の取り込みの説明。

### 4.7 結果

- 窓口の外へ `BookMetadata` の行を出さなくなった(直のアクセスの検査: 許可の残り 286 → 276 行)。残るのは窓口・行の型のファイル(行の宣言と、窓口の中で使う
  直した欄の読み書き・外へ渡す値)・別名 `QMBookMetadata` を決める 1 行・組み立て・起動前の移行・許したテスト。
- 窓口の外で行を書き換えていたテスト 1 か所(`StorePersistenceTests`)は、窓口の口 `markSourceMetadataImported` に替えた。
- 台帳: §8.2 の 13 行を済にした(§4.5)。全体は済 325・該当しない 248・未 1,283。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,688・失敗 0・既知の問題 1 を 2 回続けて(レビューの直しの後)。
  `check-all.sh` が通る。
- 途中の全体のテストで、テストのホストが 1 回落ちた(SwiftData の insert で `EXC_BREAKPOINT`)。テストが作ったメタデータ生成の走りかけの回が、テストの後で
  手放したメモリ内の DB へ書いたもの(5d の変更ではない)。利用者の判断で 5d の前の別のコミットで直した: `MetadataGenerator.stop()` が番号を進め、回は待ちから戻る
  たびに比べて止めた後は書かない。テストの `InMemoryLibrary.close()` が自分の上に作った生成を止める。もう 1 回は 1 本だけ外れた(`ReadingStateEntryTests` ――
  0.4 秒のまとめの保存を、重いときにテストが待つ間に過ぎる。時間に頼る形の既存のテスト。単独では通る)。利用者へ別に報告する。

## 5. 5e コレクション

### 5.1 洗い出し(読むだけのエージェント、2026-12-08)

窓口(`CollectionStore`)の外へ `@Model`(`BookLibrary`・`BookCollection`・`CollectionItem`)を出す・受け取る口は、`@Published libraries` と約 55 の関数
(読む口 18、書く口 4、行を受け取って読む口 16、行を受け取って書く口 17)。アプリで使われていない口が 4 つ(`syncReviewItems`・`isSyncFolderMissing`・
`location(for:)`・`adoptRecord(for:)`)。窓口の外で行を受け取るアプリのファイルは約 30。

- **窓口の外で行を直に書き換える所: アプリ 0**。テスト 2 か所(`PersistenceReviewTableAETests` ―― `$libraries` だけで作り直すことを固めるため名前を直に書く)。
- **行の同一性に頼る所: 窓口の外に無い**(`ForEach` はすべて `id: \.id`、選択・ドラッグは UUID か URL。`ObjectIdentifier` は窓口の中だけ)。
- **描き直しの契機**: ほぼすべての画面は `CollectionStore` を観測していて、窓口が書くたびに `revision` などの publish で描き直す。**例外が 1 種類**:
  表紙の結果(`setCoverReady`・`setCoverStatus` の `isCoverResult`)では、並びの控え(`leadingItemsMemo`・`itemsMemo`・`collectionsMemo`・`itemCountMemo`)と
  `cachedItemsByID` を捨てない(2026-10-05 の監査 B8 ―― 抽出 1 冊ごとに全冊を並べ直さない)。今は控えが生きた行なので、表紙の状態・比の変化はそのまま見える。
  値の控えにすると、表紙ができても札(`CollectionTile`)と本のセル(`CollectionCoverThumbnail`)が「抽出中」のまま残る(R1 が壊れる)。**5e の設計の要**。
- **同じ写しを続けて渡す所**: `setAutoFolder` → `setAutoFolderSyncs`(コレクションの設定・読み込み・ホームの作成と本の追加)、`setCoverAppearance` の後に同じ
  ライブラリを読む(読み込み)、`createCollection` の戻りを続けて読む。値にすると 2 回目は古い写しになる → 書く口は渡された値の id 以外を読まない形にする。
- **待ちの間に行を持ち続ける所**: ホームの作成(`WelcomeView.finishCreation` ―― 待つ間にライブラリが消えたときの振る舞いが決まっていない)、デバッグの口。
  ほかの所は待った後に id で引き直している。
- **全件を回る所(R9)**: 表紙の抽出の積み直し(`itemsAwaitingCover` ―― 全冊 × 状態 1 属性)、サイドパネルの木(表紙の 1 冊ごとに開いたコレクションの全冊、
  コレクションごとに `items.count` で対多を丸ごと読む ―― 今からある負担)、コレクションの中の本体(`items.map(\.id)` を本体ごとに数回)、ホームメニューの写しの指紋、
  見つからない本の確認、自動登録の走査。値を作り直すと 1 冊あたりの読み出しが 1〜3 回から約 8 回に増える → 窓口の中に「id → 値」の索引を 1 つ持ち、
  全件を回る所には目的に絞った口を置く。
- 窓口の中には値の控えの型が既にある(`LibrarySnapshot`・`CollectionSnapshot`・`ItemSnapshot` ―― 取り消し用)。行の型の静的な口(`BookLibrary.defaultName` など)は
  窓口の外の `HomeMenuState` が使う。

### 5.2 小段の分け方(依存の順)

値の型はそれぞれ親の id を持つので、親を id で引く口が先に値を返している必要がある(画面の `collection.library`・`item.collection?.library` を置き換えるため)。

| 小段 | 中身 | 大きさ |
|---|---|---|
| 5e-0 | 値の型 3 つと、行と値が共有する約束(表示名・表紙の見た目・同期・自動登録・表紙の状態)・静的な口の置き場所 | 小 |
| 5e-L | ライブラリの口(`libraries`・引く・作る・名前・消す・表紙の見た目・固定) | アプリ約 18 ファイル |
| 5e-C | コレクションの口(引く・並べる・作る・名前・消す・移す・同期・自動登録・見つからない本の確認)。`collection.items`・`.library` を口へ | アプリ約 20 ファイル、テストの関連を辿る所 約 145 行 |
| 5e-I | 本の口(引く・並べる・先頭・本ごと・全件・追加・表紙・存在・ブックマーク・取り除く)と、控え・索引の作り直し | アプリ約 22 ファイル、生きた行に頼るテスト 約 38 |

各小段は、残りの型が行のままでもコンパイルが通る。小段ごとにコミットの許可をもらう。

### 5.3 決めてもらうこと(1 つずつ)

1. 表紙の結果の新しさ(上の「設計の要」)。→ **決まった(2026-12-08、利用者 ―― A)**: 控えは並んだ本の id の列だけを持ち、値は窓口の中の「id → 値」の索引から引く。
   表紙を書いたときは索引のその 1 冊だけを差し替える(並べ直さない ―― 監査 B8 のまま)。B(表紙の欄だけ別の辞書)・C(表紙のたびに控えを捨てる)は採らない。
2. 書く口の引数(値で受けて窓口が id で引き直すか、`…ID:` で受けるか)。→ **決まった(2026-12-08、利用者 ―― A)**: 書く口は id で受け、窓口が毎回その id から今の行を引く
   (5b の `delete(bookmarkID:)` と同じ形。古い写しの欄を読む余地を形の上で無くす)。
3. ホームの作成で、待つ間にライブラリが消えたとき(仕様の表のマスとして)。→ **決まった(2026-12-08、利用者 ―― A)**: 作らずに、ビューアのお知らせで
   「コレクショングループ“名前”が見つからないため、コレクションを作りませんでした」と知らせる(CLAUDE.md「断る入口は知らせる」)。テストを付ける。
   実装の文言(レビュー R5eL-5 で照合): 既存の「コレクションがもう無いため、何も登録しませんでした」に揃えて「コレクショングループ「名前」がもう無いため、
   コレクションを作りませんでした。」(英語 "The collection was not created because the collection group “%@” no longer exists.")。トーストなので日本語の
   括りは「」(docs/09)。意味は決定どおり(作らずに、どのグループかを添えて知らせる)で、言い回しだけ既存の文に合わせた。
4. 直の書き換えで `$libraries` だけを起こすテスト 2 つの固め直し。→ **決まった(2026-12-08、利用者 ―― A)**: テストが自分のメモリ内の DB からその行を id で直に
   取り出して名前を書き換え、`reload()` を呼ぶ(仕様 M7 の許した形。5c の `ShelfCoverSeparationTests` と同じ。許可の残りはテストのぶん増える)。
5. (レビュー R5eL-6 で見つかったマス)本を追加するパネルを開いている間に、作る先のグループが消えたとき。→ **決まった(2026-12-08、利用者 ―― A)**:
   決定 3 と同じく、作らずに「コレクショングループ「名前」がもう無いため、コレクションを作りませんでした。」と知らせる(以前は作れずに「N 冊は既に
   コレクションにありました」と事実と違う知らせが出た)。名前はパネルを開いたときの表示名(`AddBooksTarget.libraryName`)。テスト
   `CollectionValueEntryTests.theAddBooksPanelRefusesAVanishedGroupWithANotice`(判断の部分 `WelcomeDropHandling.createCollection`。パネルの中の配線は段 10 の実機)。

### 5.4 5e-0・5e-L の窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `libraries`(publish) | `[BookLibrary]` | `[BookLibraryValue]`(`reload()` が写し直す) |
| `library(withID:)` | `BookLibrary?` | `BookLibraryValue?`(行は窓口の中の `libraryRow(withID:)`) |
| `createLibrary(name:)` | `BookLibrary?` | `BookLibraryValue?` |
| `rename(_ library:to:)`・`setCoverAppearance(_ library:…)`・`delete(_ library:)`・`deleteRecording(_ library:)` | 行 | `…(libraryID:…)`(決定 2。行を受ける形は窓口の中だけ) |
| `setPinnedCollection(_:atStart:in:)` | 行 2 つ | `setPinnedCollection(collectionID:atStart:inLibraryID:)` |
| `collections(in:sort:applyingPins:)`・`collections(in:sort:matching:)`・`pinnedFirst/LastCollection(in:)`・`hasCollectionNamed(_:in:excluding:)` | グループの行 | `…inLibraryID:`(コレクションは 5e-C まで行のまま) |
| `createCollection(name:in:items:allowsEmpty:)`・`move(_:to:)`(1 つ・配列)・`canMove(_:to:)` | グループの行 | `…inLibraryID:`・`toLibraryID:`(引けなければ作らない・移さない) |
| `hasLibraryNamed(_:excluding:)` | 行 | `hasLibraryNamed(_:excludingID:)` |
| (新)`collections(inLibraryID:)`・`collectionCount(inLibraryID:)` | ― | 順不同の一覧・数(画面が行の対多 `collections` を辿らずに済むように) |
| `BookLibrary.defaultName`・`allDefaultNames`・`legacyDefaultNames` | 行の型の静的な口 | `BookLibraryNames`(ホームメニューの写しが使う) |
| (行)`BookCollection.libraryID` | ― | 行の関係 `library` を辿らずに id を読む(5e-C で値の欄になる) |

値の型(Models/BookLibrary.swift): `BookLibraryValue`。表示名・塞ぐ名前・合流させる名前・表紙の見た目は、行と値が同じ約束(`BookLibraryFields`)と手順
(`BookLibraryCoding`)を使う。

### 5.5 5e-0・5e-L の変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `libraries`・`library(withID:)`・`createLibrary`(値) | R14(値は写し) | メイン | なし | グループの数 × 11 属性(グループは数個〜数十。`reload()` のたび) |
| 書く口(id で受ける) | 決定 2(今の行を引く) | メイン | なし | グループの全件から 1 つ引く(以前と同じ) |
| `collections(inLibraryID:)`・`collectionCount(inLibraryID:)` | R9 | メイン | なし | 対多を 1 回読む(以前の画面の `library.collections` と同じ) |
| ホームメニューの写しの指紋・サイドパネルの木・コレクションの一覧のメニュー | R9 | メイン | なし | 以前と同じ回数(並べた一覧を 1 回だけ引くように直した所がある) |
| グループの設定の吹き出し | 決定 2・R14 | メイン | なし | 欄を組んで書くたびに今の値を 1 回引く(`current`) |
| ホームの作成(`WelcomeDropHandling.createCollection`) | 決定 3(作る先が消えていたら作らずに知らせる) | メイン | なし | 1 回 |

### 5.6 5e-L で済にした行の対応表

| マス(D2) | 何が保証するか | 通る入口 | 根拠 |
|---|---|---|---|
| `HomeMenuState` | 構造(既定名は `BookLibraryNames`)。`コ: library` はホームメニューの写しの自分の関数 `library(withID:)` との名前の一致 | ― | 検査 |

ほかの 5e-L で触ったファイルは、コレクション・本の行がまだ残るので 5e-C・5e-I で済にする。

テストが以前の形を見分けるか:

| テスト | 戻した形 | 結果 |
|---|---|---|
| `CollectionValueEntryTests.creatingIntoAVanishedGroupIsRefusedWithANotice` | 消えていても知らせない形 | 落ちた |
| `CollectionValueEntryTests.librariesAreSnapshots` | 生きた行を返す形 | 試していない(戻すと型が変わりコンパイルできない) |
| `CollectionValueEntryTests.writesTakeIDsAndActOnTheCurrentRow` | ― | 答えが同じことを見るテスト(名前もそう付けた) |

既存のテストのうち、書いた後に前に取ったグループの欄を読んでいた所(既定名・並び・表紙の見た目・固定の指定 ―― `CollectionStoreTests`・`DataUndoTests`)は
取り直す形にした。そのうち 2 か所(固定の指定が外れたことの確かめ)は、写しの古い値(もともと nil)で通ってしまうので、書いた直後に指定が入ったことを確かめる前提を
足した。窓口の書く口では作れない行の形を作るテスト 5 か所(`CollectionStoreTests` 3・`PersistenceReviewTableAETests` 2)は、決定 4 の形
(`ModelContext.libraryRowForTesting`)にした ―― 洗い出しが挙げたのは `PersistenceReviewTableAETests` の 2 か所で、`CollectionStoreTests` の 3 か所は
コンパイルで見つかった同じ種類のもの。

### 5.7 記述とコメントの突き合わせ(5e-L の実装の後)

§5.4〜5.6 と、この差分で書いたコメント(`BookLibrary.swift`・`CollectionStore.swift` の id で受ける口・`LibrarySettingsPopover.current`・
`WelcomeDropHandling.createCollection`・テストの口 `StoredRowsForTesting.swift`)を最終の差分と突き合わせた。
レビュー(R5eL-3・5・7)で、この突き合わせが漏らしたもの ―― 差し込んだ関数の上に前からの doc コメントが残った 2 か所、もう無い引数の説明、決定 3 の文言の
食い違い ―― が見つかった(古い関数名を grep しただけで、差し込んだ所の前後と決定の行を読み直していなかった)。手順を足し(計画 §9.1)、
`scripts/dev/check-moved-doc-comments.py` を通して 0 件、決定 1〜4 の行と実装を並べて照合した(決定 3 の言い回しを §5.3 に書き足した)。

- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,692・失敗 0・既知の問題 1(レビューの直しの後)。
  `check-all.sh` が通る。`scripts/dev/check-moved-doc-comments.py` は 0 件。直のアクセスの検査: 許可の残り 276 → 267 行(テストの口のぶん 3 行増えた)。

### 5.8 5e-C の窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `collection(withID:)`・`collections(inLibraryID:…)`(3 つ)・`pinnedFirst/LastCollection(inLibraryID:)`・`createCollection(…)` | `BookCollection` | `BookCollectionValue`(行は窓口の中の `collectionRow(withID:)`) |
| `rename(_:to:)`・`delete(_:)`(1 つ・配列)・`move(_:toLibraryID:)`(1 つ・配列)・`canMove(_:toLibraryID:)` | 行 | `…(collectionID:…)`・`…(collectionIDs:…)`(決定 2。まとめて移すのは、引けない id が 1 つでもあれば移さない ―― 移せるかの確かめと同じ全部か無しか) |
| `add(_:to:)`・`setAutoFolder(_:for:)`・`setAutoFolderSyncs(_:for:)`・`deleteRecording(_:)` | 行 | `…toCollectionID:`・`…forCollectionID:`・`deleteRecording(collectionIDs:)` |
| `items(in:sort:)`・`items(in:sort:matching:keeping:)`・`leadingItems(in:…)`・`itemCount(in:)`・`containsItem(in:…)`・`unregisteredURLs(_:in:)`・`syncReviewItems(in:)`・`needsSyncAttention(_:)`・`isSyncFolderMissing(_:)` | コレクションの行 | `…inCollectionID:`・`(collectionID:)`(本は 5e-I まで行のまま) |
| `hasCollectionNamed(_:inLibraryID:excluding:)` | 行 | `excludingID:` |
| `missingBookSweepPlan(…)` | `(items:, collections: [BookCollection])` | `(items:, collectionIDs: [UUID])` |
| (新)`items(inCollectionID:)` | ― | 順不同の本の一覧(画面・走査・読み込みが行の対多 `items` を辿らずに済むように) |
| `DataUndoStack.deleteCollections(_:…)` | 行 | `deleteCollections(collectionIDs:…)` |
| (行)`CollectionItem.collectionID` | ― | 行の関係 `collection` を辿らずに id を読む(5e-I で値の欄になる) |
| `CollectionTile.itemCount` | `Int?`(nil なら対多を数える) | `Int`(呼び出し側はどれも渡していた) |

値の型(Models/BookCollection.swift): `BookCollectionValue`(属するグループの id を持つ)。同期しているか・自動登録フォルダは、行と値が同じ約束
(`BookCollectionFields`)を使う。並べた一覧の控え(`collectionsMemo`)は行のまま持ち、外へ渡すときに値にする ―― コレクションの欄を変える書き込みは
どれも並びの番号を進めて控えを捨てる(表紙の結果だけが捨てないが、コレクションの欄は変えない)ので、古い値を返さない。

### 5.9 5e-C の変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| 値を返す口 | R14(値は写し) | メイン | なし | コレクションの数 × 7 属性(数十〜数百。本棚の本体で 7 回前後呼ばれるが、控えから写すだけ) |
| 書く口(id で受ける) | 決定 2 | メイン | なし | コレクションの全件から 1 つ引く(以前の画面の `collection(withID:)` と同じ) |
| id で受ける読み出しの口(`items`・`itemCount`・`leadingItems`・`containsItem`・`needsSyncAttention` など `inCollectionID:`) | R9 | メイン | なし | id から行を引くのは控え `cachedCollectionsByID` で 1 回(レビュー R5eC-1 ―― 初めは全件をたどっていて、サイドバー・札・サイドパネルの木が行ごとに呼ぶので本体を組むたびにコレクションの数の 2 乗になっていた)。数は控えから |
| 自動登録の走査・読み込み・サイドパネルの木・デバッグの口 | R9 | メイン | なし | 以前と同じ回数(サイドパネルの木のコレクションごとの数は、対多を丸ごと読む `items.count` から控えのある `itemCount` に替わって軽くなった) |

見え方の違い: まとめて移すときに、引けないコレクションが混ざると何も移さない(以前は行を渡していたので、消えた行を移そうとした ―― 呼び出し側はどれも
今の一覧から id を取るので、消えた id が混ざるのは別の窓で消した直後に移す場面だけ。仕様を増やさず、範囲外として書く)。

### 5.10 5e-C で済にした行の対応表

| マス(D2) | 何が保証するか | 通る入口 | 根拠 |
|---|---|---|---|
| `CollectionSettingsPopover` | 構造(コレクションは値、自動登録・同期の書き込みは id で) | 画面の中 | 検査(見た目は段 10) |
| `LibrarySettingsPopover` | 構造(グループ・コレクションとも値、固定の指定は id で) | 画面の中 | 検査 |
| `WelcomeLibraryPane` | 構造(グループ・コレクションとも値) | 画面の中 | 検査 |

ほかの 5e-C で触ったファイルは、本の行(`item`・`items`・`cachedFileExists`・`remove` など)がまだ残るので 5e-I で済にする。

テストが以前の形を見分けるか:

| テスト | 戻した形 | 結果 |
|---|---|---|
| `CollectionValueEntryTests.collectionWritesTakeIDs` | まとめて移すとき、引けない id を飛ばして残りを移す形 | 落ちた |
| `CollectionValueEntryTests.collectionsAreSnapshots` | 名前を変えても並べた一覧の控えを捨てない形 | 落ちた(並びが入れ替わる名前にした ―― レビュー R5eC-4。生きた行を返す形は戻すと型が変わりコンパイルできないので試していない) |

既存のテストのうち、書いた後に前に取ったコレクションの欄を読んでいた所(自動登録フォルダ・同期・属するグループ・更新日時)は取り直す形にした。そのうち
写しの古い値で必ず通ってしまう形だった 6 か所(`CollectionStoreTests` の移せなかったときのグループ 3・フォルダを外した後 1、`CollectionAutoFolderScanTests` の
同期を外した後 1、`DataUndoTests` の更新日時 1)は、取り直す形にし、同期を外す前には同期していることを確かめる前提を足した。テストが行を直に書き換えていた
1 か所(`DataUndoTests` の同期にする所)は、窓口の書く口(`setAutoFolder(.recorded(path:))`・`setAutoFolderSyncs`)に替えた。

### 5.11 記述とコメントの突き合わせ(5e-C の実装の後)

§5.8〜5.10 と、この差分で書いたコメントを最終の差分と突き合わせた。`scripts/dev/check-moved-doc-comments.py` は 1 件拾った(値の型を足した所で、
通知名の説明が約束に付いた ―― 差し込みの目印に通知名の宣言の行を使った。直して 0 件)。決定 1〜5 の行と実装を照合した(5e-C で触れる決定は 2 だけ)。

レビュー(R5eC-1〜4)の後に足した手順(計画 §9.1 の (d)〜(f))で見直した:

- id で受ける口の呼び出し側: サイドバーの行(`itemCount`・`needsSyncAttention`)、札(`leadingItems`・`itemCount`)、インスペクタの札、サイドパネルの木
  (`itemCount`・`leadingItems`)、本棚の検索(`containsItem`)が行ごとに呼ぶ。id から行を引くのを控え(`cachedCollectionsByID`、`cachedCollections` と同じ寿命)に
  して 1 回にした。グループの口(`libraryRow(withID:)`)は全件をたどるが、グループは数個〜数十。
- 名前を変えた口(旧 → 新): `collection(withID:)`(行 → 値)、`collections(in:…)` → `collections(inLibraryID:…)`、`items(in:sort:)` → `items(inCollectionID:sort:)`、
  `items(in:sort:matching:keeping:)` → `items(inCollectionID:…)`、`leadingItems(in:…)` → `leadingItems(inCollectionID:…)`、`itemCount(in:)` → `itemCount(inCollectionID:)`、
  `containsItem(in:…)` → `containsItem(inCollectionID:…)`、`add(_:to:)` → `add(_:toCollectionID:)`、`setAutoFolder(_:for:)`・`setAutoFolderSyncs(_:for:)` →
  `…forCollectionID:`、`unregisteredURLs(_:in:)` → `…inCollectionID:`、`syncReviewItems(in:)` → `…inCollectionID:`、`needsSyncAttention(_:)`・`isSyncFolderMissing(_:)` →
  `(collectionID:)`、`rename(_:to:)` → `rename(collectionID:to:)`、`delete(_:)` → `delete(collectionID:)`・`delete(collectionIDs:)`、`move(_:toLibraryID:)` →
  `move(collectionID:…)`・`move(collectionIDs:…)`、`canMove(_:toLibraryID:)` → `canMove(collectionID:toLibraryID:)`、`deleteRecording(_:)` → `deleteRecording(collectionIDs:)`、
  `hasCollectionNamed(…excluding:)` → `…excludingID:`、`missingBookSweepPlan` の戻り値、`DataUndoStack.deleteCollections(_:…)` → `(collectionIDs:…)`。それぞれをコード・
  docs/14 で grep し、外向きの名前を指すコメントを直した(過去の記録 ―― docs/plans の以前の点検・計画 ―― は当時の名前のまま)。
- テストの中のコメント: `collectionsAreSnapshots` の「作り直されること」は並びの入れ替わりで確かめる形にした(戻すと落ちることを確かめた)。
- 検査 `check-moved-doc-comments.py` を強めた(元からあった宣言が説明を失っていないか)。今回の R5eC-2 の形を戻すと拾い、直した今は 0 件。5e-L のコミット
  (HEAD~1・HEAD~2 との比較)でも 0 件(誤って拾わない)。

- 確かめ(5e-C、レビューの直しの後): 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,694・失敗 0・既知の問題 1。
  `check-all.sh` が通る。`check-moved-doc-comments.py` は 0 件。直のアクセスの検査: 許可の残り 267 → 248 行。

### 5.12 5e-I の窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `item(withID:)`・`items(forBookID:)`・`allItems()`・`items(inCollectionID:…)`(3 つ)・`leadingItems(inCollectionID:…)`・`itemsAwaitingCover()`・`markFailedCoversPending(…)`・`add(_:toCollectionID:)`・`syncReviewItems(inCollectionID:)` | `CollectionItem` | `CollectionItemValue`(行は窓口の中の `itemRow(withID:)`・`itemRows(forBookID:)`・`allItemRows()`) |
| `remove(_:)`(1 つ・配列)・`removeRecording(_:includesSynced:)`・`pendingItems(reusing:)` | 行 | `remove(itemIDs:)`・`removeRecording(itemIDs:includesSynced:)`・`pendingItems(reusingItemIDs:)`(引けない id は飛ばす) |
| `setCoverReady(aspect:for:)`・`setCoverStatus(_:aspect:for:)`・`coverRevision(for:)` | 行 | `…forItemID:` |
| `cachedFileExists(for:)`・`cachedLocation(for:)`・`location(for:)`・`bookmarkData(for:)`・`locatorMaterial(for:)`・`adoptRecord(for:)` | 行 | `…(forItemID:)`(`locatorMaterial`・`adoptRecord` は引けなければ nil) |
| `missingBookSweepPlan(…)` | `(items: [CollectionItem], …)` | `(itemIDs: [UUID], collectionIDs: [UUID])` |

値の型(Models/CollectionItem.swift): `CollectionItemValue`(属するコレクションの id を持つ)。表紙の状態は行と値が同じ約束(`CollectionItemFields`)と手順
(`CollectionItemCoding`)を使う。

**決定 1 の実装**: 並べた一覧の控え(`itemsMemo`・`leadingItemsMemo`)は**値の並び**を持つ(作るときに窓口の中の「id → 値」の索引 `itemValueIndex` から
引く。行から値を作るのは 1 冊につき 1 回)。表紙の結果(`setCoverReady`・`setCoverStatus`)は、索引と控えのその 1 冊を差し替える(`replaceInMemos`。控えは
捨てない ―― 監査 B8 のまま)。ほかの書き込みは並びの番号を進めるとき(`advanceItemOrderRevision`)に索引も控えも捨てる。初めは控えを行の並びのまま持ち、
返すたびに値へ写していた(本体が 1 回の評価で 3〜4 回引くので、そのたびに全冊の行の id を読んで値の配列を作っていた ―― レビュー R5eI-1)。

### 5.13 5e-I の変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| 並べた一覧を返す口(`items(inCollectionID:sort:matching:keeping:)`・`leadingItems`) | R14・決定 1・(g) | メイン | なし | 控えを返すだけ。**測った**(`CollectionValueScaleTests`、3000 冊): 表紙の結果の後に一覧を 4 回・札の先頭・サイドパネルの木の並びを引いて、本の値を作った回数は 0、0 ms。最初の 1 回は冊数ぶん作る(104 ms ―― 並べ替えを含む) |
| 本のパスだけを見る口(`bookIDs(inCollectionID:)` ―― 自動登録の走査・保存データの読み込み) | R9・(g) | メイン | なし | 値を作らない(測った: 作った回数 0、3000 冊で 42 ms ―― 1 属性ずつ) |
| 取り消しの積み場所の無い「外す」の絞り込み | R9・(g) | メイン | なし | コレクションごとに 1 回だけ値を引く(3000 冊を外して 164 ms ―― 外す仕事を含む) |
| そのほかの値を返す口(`items(inCollectionID:)`・`items(inCollectionID:sort:)`・`allItems` など) | R14 | メイン | なし | 返す本の数だけ索引を引く(索引に無い本だけ行の 8 属性を読む)。どれも利用者の操作か起動時の一度きり(移行)で、描き直しのたびには呼ばれない |
| id で受ける口(`…forItemID:`・`remove(itemIDs:)` など) | 決定 2 ・(d) | メイン | なし | id から行を引くのは既存の控え `cachedItemsByID` で 1 回。行ごとに呼ぶ所(札・セルの `cachedFileExists`・`coverRevision`)も O(1) |
| 表紙の結果 | 決定 1 | メイン | なし | 索引の 1 冊を差し替えるだけ(並べ直さない) |
| 索引の作り直し | R9 | メイン | なし | 並びの番号を進める書き込みの後、次に引いた本から 1 冊ずつ(全件を一度に作らない) |

見え方の違い: 無い(表紙の結果がその場で出ること・並びは以前と同じ。テスト `coverResultsRefreshOneValueInTheSameOrder`)。`remove(itemIDs:)` に id が 1 つ
だと 1 冊の経路を通る(知らせにその本の bookID が付く ―― 以前は取り消しの積み場所の無い「外す」が 1 冊でも配列の口を使った。bookID を読む受け手は今は無い。
レビュー R5eI-5)。

### 5.14 5e-I で済にした行の対応表

コレクションの窓口は、5e-I で `@Model` の行を外へ出す口・受け取る口が無くなった(関数の型で決まる ―― 構造)。台帳の D2 で、残っていた「コ: …」が
窓口の関数の名前(または名前の一致の拾い過ぎ ―― `FolderAccessStore.remove` などほかの型の同じ名前)だけで、ほかの窓口も済み、許可の残りにそのファイルの
`@Model` の名前が無い行を済にした。初めは 43 行を手でまとめて済にしたが、レビュー(R5eI-3・4)で 2 行の誤りが見つかった: `LibraryImportExportService` には
「記: register」(5f)が残っていた(判断に使った一覧を行末で切っていた)ので未に戻し、`LibraryDataPruner` はファイルが無い(段 2 で消えた)ので「該当しない」に
した。検査に「無いファイルの行を済にすると落ちる」を足したら、段 4 の `BookDataDeletion`(段 4 で消えた)も同じだったので「該当しない」にした。そのうえで
`scripts/dev/db-access-d2-rows.py --done ブ,レ,メ,コ` で全行を機械で読み直した(済にしてよい候補 0、済なのに残りがある行は `Models/BookLibrary`(行の型の
ファイル自身の型)と `MetadataRulesStore`(qooMeta の型の別名)の 2 つ ―― どちらも §4.5・この表の理由どおり)。

| マス(D2) | 何が保証するか | 通る入口 | 根拠 |
|---|---|---|---|
| `CollectionCoverExtractor` | 構造(本は値、表紙の結果は id で) | 表紙の抽出 | 検査、`CollectionCoverExtractorTests.aReadableBookGetsItsCoverExtracted`、`CollectionValueEntryTests.coverResultsRefreshOneValueInTheSameOrder` |
| `CollectionAutoFolderScanner` | 構造 | 自動登録の走査 | 検査、`CollectionAutoFolderScanTests.picksUpOnlyTheBooksDirectlyInTheShelf` |
| `DataUndoSteps` | 構造(取り消しの控えは前から値。外す・消すのは id で) | 外す・消すの取り消し | 検査、`DataUndoTests.undoingARemovalRestoresTheItems` |
| `SidePanelLibraryTreeModel` | 構造 | サイドパネルの木 | 検査、`SidePanelLibraryTreeModelTests.theTreeIsAValueCopyThatIgnoresCoverChanges` |
| `FileLocating` | 構造 | 「場所を指定…」 | 検査、`FileLocatingTests.locatingMovesTheRowAndTheRecord` |
| `BookSequence` | 構造(本の並びは値) | 隣の本 | 検査、`StackNestOpeningTests.reloadKeepsThisWindowsSequence` |
| ホームの画面・サイドパネル・ファイルブラウザの画面・設定の画面・`HomeMenuCommands`・`WelcomeLibraryState`・`HomeBookTransfer`・`CrossFeatureActions`・`MissingBooksCleanupSheet`・`SmartLibraryPane`・`LibraryCleanupViewModel`・`LibraryCleanupWindow` | 構造(または名前の一致の拾い過ぎ) | 画面の中 | 検査(見た目は段 10) |
| `FolderAccessStore`・`Models/BookLibrary` | 名前の一致の拾い過ぎ(自分の `remove`・自分の `library`)。許可の残りの `UserDefaults.standard`(段 7)・行の型のファイルの自分の型は D2 のマスの値に入らない | ― | 検査 |
| `BookRecordRelocator`・`KnownBooks`・`BookSavedDataEraser` | 構造(読書位置の窓口は 5a で値。`BookReadingState` の名前は許可の残りに無い) | ― | 検査 |

残したもの: 同定の記録(記: record・register)を使う `AppStores`・`DebugControlPort`・`AppState`・`ContentView`・`FileBrowserTreeView`・`MetadataEditorView`・
`MetadataWorkspace`・`LibraryImportExportService` は 5f で、モデルの組み立て(`QooViewerApp`)は段 9 で済にする。

テストが以前の形を見分けるか:

| テスト | 戻した形 | 結果 |
|---|---|---|
| `CollectionValueEntryTests.coverResultsRefreshOneValueInTheSameOrder` | 表紙の結果で索引の 1 冊を差し替えない形 | 落ちた |
| `CollectionValueEntryTests.itemWritesTakeIDs` | ― | 答えが同じことを見るテスト(消した本へ書いても描き直しの番号・表紙の差し替えの数が進まないことも見る ―― レビュー R5eI-7) |
| `CollectionValueScaleTests.redrawingAfterACoverResultBuildsNoValues` | 控えのその 1 冊を差し替えない形 | 落ちた(値が古い)。値を作った回数は、控えを値で持つ形にする前の形では本体の 1 回の評価ごとに冊数ぶんだった |

既存のテストのうち、待った後・書いた後に前に取った本の欄(表紙の状態・比・パス・題)を読んでいた所は取り直す形にした ―― 全体のテストで落ちた 30 か所と、
落ちなかったが写しの古い値で必ず通ってしまう形だった 7 か所(抽出待ちのまま・比が 0 のまま・比が 1 未満 ―― 初めの値と同じ答えを確かめていた)、念のための 3 か所
(開いた後のパスと題)。窓口の書く口では作れない
行の形(記録の無い以前の行)を作るテスト 1 か所(`RowHintTests`)は、保存先へ直に入れてから窓口の控えを捨て、窓口の id の口で引く形にした(決定 4 の形)。

### 5.15 記述とコメントの突き合わせ(5e-I の実装の後)

- 名前を変えた口(旧 → 新、上の §5.12 の表)を、コード・docs/14 で grep し、外向きの名前を指すコメントを直した(`cachedFileExists`・`pendingItems`・`remove`・
  `location`・`bookmarkData`・`coverRevision`)。以前の点検・計画の記録は当時の名前のまま。
- `check-moved-doc-comments.py` は 1 件拾った(本の値の口を足した所で、全件の説明が値の索引の関数に付いた ―― 差し込みの目印に既存の説明の下の行を使った。
  説明を行の口へ戻して 0 件)。
- テストの中のコメント: `coverResultsRefreshOneValueInTheSameOrder` の名前と説明を、確かめている中身(並びは同じで値が新しい)に合わせた(初めは「控えを捨てずに」と
  書いていたが、それはこのテストでは見ていない)。
- 決定 1〜5 の行と実装を照合した(5e-I で触れるのは 1 と 2)。移行の間に足した `BookCollection.libraryID`・`CollectionItem.collectionID` のコメント(「値の型の欄に
  なる」)を、約束の要件になった今の形に直した。
- レビュー(R5eI-1〜8)の後に足した手順(計画 §9.1 の (g)〜(i))で見直した: 重さは `CollectionValueScaleTests` で数えて測り(上の表)、台帳の D2 は
  `db-access-d2-rows.py` で機械で読み直し、一括の置き換えの道具 `swift_code_subst.py` を作った(今回の型の名前の置き換えがテストの名前の文字列に入った 1 か所を
  直した ―― 文字列の中に値の型の名前が残っていないことを grep で確かめた)。この差分で足したコメント・テストの名前を全部読み、古くなっていた 3 つ(索引の説明・
  値の型の説明・テストの説明 ―― 控えが値を持つ形に替えた後の言い回し)を直した。
- 直しの中でも `check-moved-doc-comments.py` が 1 件拾った(本のパスの口を、並べ替える口の宣言の行を目印に差し込んだ ―― (c) の目印の決まりに反していた。直して 0 件)。
- 確かめ(5e-I、レビューの直しの後): 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,698・失敗 0・既知の問題 1。
  `check-all.sh` が通る。`check-moved-doc-comments.py` は 0 件。直のアクセスの検査: 許可の残り 248 → 232 行。台帳は済 369・該当しない 250・未 1,237。
- 規模のテストは、利用者へは「時間に上限を付ける」と伝えたが、値を作った回数(行の属性を読む仕事)を数えて落とす形にした ―― 時間は CI の速さで揺れるので
  落とす基準にしない(`FileIdentityScaleTests` の決まり。時間は記録に残す)。

## 6. 5f 同定の記録

### 6.1 洗い出し(2026-12-08)

窓口(`FileRecordStore`)の外へ `@Model FileRecord` を出す口は 3 つ: `record(forPath:)`・`record(node:)`・`register(_:saving:)`(戻り値)。ほかの口(`probe`・
`node`・`path(forNode:)`・判定・付け替え)は前から値を返す。アプリの呼び出し: `AppState`(`record(node:)?.path`、`register` の戻りは使わない)・`AppStores`
(`record(forPath:) != nil`)・`DebugControlPort`(同じ)・`LayoutStore`・`CollectionStore`・`LibraryImportExportService`(`register` を書くためだけに)。
`CollectionStore.adoptRecord(forItemID:)` が行を外へ返す(5e-I のレビュー R5eI-9 ―― テストだけが使う)。窓口の外で行を書き換える所はアプリに無い。
テストは約 100 か所で記録を引く(欄を読むだけ。待った後・書いた後に前に取った値を読む所は取り直す ―― 5e と同じ確かめ)。

- 重さ: どれも 1 件を引くだけ(索引の辞書)。値は 7 欄。全件を回る所は無い(`AppStores` の外の移動の控えの絞り込みは、控えの件数ぶん引くが存在だけを見る ―― 存在の口にする)。
- 描き直しの契機: 記録を観測して描く画面は無い(判定の結果 `statusByPath` などは前から値)。

### 6.2 窓口の形(今 → 後)

| 窓口の関数 | 今 | 後 |
|---|---|---|
| `record(forPath:)`・`record(node:)` | `FileRecord?` | `FileRecordValue?`(行は窓口の中の `recordRow(forPath:)`) |
| `register(_:saving:)` | `FileRecord`(戻り値) | 値を返さない(行は窓口の中の `registerRow`。レビュー R5f-1) |
| (新)`hasRecord(forPath:)` | ― | 在るかだけ(`AppStores`・デバッグの口) |
| `CollectionStore.adoptRecord(forItemID:)` | `FileRecord?` | `FileRecordValue?` |

### 6.3 変えた関数(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `record(forPath:)`・`record(node:)`(値) | R14 | メイン | なし | 1 件を引いて 7 欄を写す。呼び出しは下の証拠の表のとおり、ループの中には無い |
| `register`(値を返さない) | R9・(g) | メイン | なし | 値を作らない。初めは値を返していて、何冊もまとめて登録するループで 1 冊ごとに 7 欄を読んでいた(レビュー R5f-1 ―― 「全件を回る呼び出しは無い」と呼び出し側を調べずに書いていた)。**測った**: 3000 冊のコレクションを作り実体を確かめて、記録の値を作った回数 0(`CollectionValueScaleTests.registeringManyBooksBuildsNoRecordValues`) |
| `hasRecord(forPath:)` | R9 | メイン | なし | 辞書を引くだけ(値を作らない)。外の移動の控えの絞り込み(控えの件数ぶん)とデバッグの口 |

見え方の違い: 無い。

### 6.4 済にした行の対応表

`scripts/dev/db-access-d2-rows.py --done ブ,レ,メ,コ,記` で全行を機械で読み、「済にしてよい候補」に出た 8 行を済にした(未のまま残るのはモデルの組み立て
`QooViewerApp` ―― 段 9)。

| マス(D2) | 何が保証するか | 通る入口 | 根拠 |
|---|---|---|---|
| `AppState` | 構造(記録は値。本を開いたときの付け替えは `record(node:)?.path` の値を読むだけ) | 本を開く | 検査、`PersistenceReviewTableBTests.openingACollectedBookBackfillsTheRecordNotTheRow`・`openingAReplacedBookRewritesTheRecord` |
| `LibraryImportExportService` | 構造(登録の戻りは使わない) | 保存データの読み込み | 検査、`LibraryImportTests.collectionsAreImportedWholesale` |
| `AppStores`・`DebugControlPort` | 構造(在るかの口) | ― | 検査 |
| `ContentView`・`FileBrowserTreeView`・`MetadataEditorView`・`MetadataWorkspace` | 名前の一致の拾い過ぎ(`DebugScrollProbes.register`・`BookMetadataStore.record` など)と、ほかの窓口が済んだこと | 画面の中 | 検査 |

テストが以前の形を見分けるか: `FileRecordValueEntryTests` の 2 本は値が写しであること・取り直すと新しい値を見る(生きた行を返す形は戻すと型が変わりコンパイルできないので
試していない)。既存のテストで行の同一性(`ObjectIdentifier`・`persistentModelID`)を比べていた所は、値の比べと、保存先から行を引いて比べる形
(`ModelContext.fileRecordRowIDForTesting` ―― 決定 4 の形)にした。書いた後に前に取った行の欄を読んでいた 1 か所(付け替えの後の `occupant.bookmarkData`)は
取り直す形にした。記録の値を待ち・書き込みをまたいで持つテストはほかに無い(取った直後に読むだけ ―― grep で確かめた)。

### 6.5 記述とコメントの突き合わせ(5f の実装の後)

名前を変えた口は無い(戻り値の型だけ)。この差分で足したコメント・テストの名前を全部読み、テストの口の説明 1 つを使い方に合わせて直した。
`check-moved-doc-comments.py` は 0 件。一括の置き換えは `swift_code_subst.py` で行った(窓口の中の行の口の名前)。

### 6.6 確かめた証拠(レビューへ出す前に埋める欄 ―― 2026-12-08、段 5f のレビュー R5f-1〜6 の後の利用者の決定)

**重さ ―― 変えた関数の呼び出し側(アプリ、grep の全件)**:

| 呼び出し | ループの中か | 手間 |
|---|---|---|
| `AppState.swift:1695` `path(forNode:)`(初めは `record(node:)?.path` ―― R5f-5 で目的の口へ) | いいえ(本を開くとき 1 回) | 辞書を引くだけ |
| `AppState.swift:1736` `register` | いいえ(本を開くとき 1 回) | 値を作らない |
| `CollectionStore.swift:1443` `register` | **はい**(本を足すループ ―― 1 万冊) | 値を作らない(測った: 0 回) |
| `CollectionStore.swift:1975` `record(forPath:)`(`adoptRecord(forItemID:)` ―― テストだけ) | いいえ | 1 件 |
| `CollectionStore.swift:1980-1981` `hasRecord`・`register`(`adoptRecord(for:)`) | **はい**(実体の確かめで記録の無い行ごと) | 値を作らない(測った: 0 回) |
| `LayoutStore.swift:670` `register` | いいえ(レイアウトを書くとき 1 冊) | 値を作らない |
| `LibraryImportExportService.swift:295` `register` | **はい**(読み込みで見つかった全冊) | 値を作らない(コレクションを作るときと同じ道 ―― 測った道と同じ口) |
| `AppStores.swift:765` `hasRecord` | **はい**(外の移動の控えの件数) | 辞書を引くだけ |
| `DebugControlPort.swift:607` `hasRecord` | はい(デバッグの口、1 コレクションの本) | 辞書を引くだけ |

**テスト ―― 新しく書いた・書き換えたテストの主張と確かめている所**:

| テスト | 名前・説明の主張 | 確かめている行 | 戻して落ちるか |
|---|---|---|---|
| `FileRecordValueEntryTests.recordsAreSnapshots` | 値は写し・取り直すと新しい・在るかの口は記録と同じ答え | 書き足した後の `registered` の欄が前のまま、`after` の欄が新しい、`hasRecord` と `record` の有無 | 写しの形は戻せない(型が変わる) |
| `FileRecordValueEntryTests.adoptingARecordReturnsAValue` | 記録が在ればそれを、無ければパスだけの記録を作って返す | 在る枝: `adoptRecord == existing`。無い枝: 前提「記録が無い」、返った値の `bookmarkData == nil`、引き直しと同じ | 作る枝の登録を外すと落ちることを確かめた(R5f-2 の直し ―― 初めは作る枝を通っていなかった) |
| `CollectionValueScaleTests.registeringManyBooksBuildsNoRecordValues` | 何千冊を作り確かめても記録の値を作らない | `recordValueBuildCount` が変わらない(作成の後・確かめの後) | 登録で値を作る形に戻すと 2 か所とも落ちた |
| `FileRecordStoreTests` の行の同一性の書き換え(4 本) | 同じ行・作り直さない・移った先の行 | 行の数、保存先の行の id(`#require` で nil を弾いてから比べる ―― R5f-3 の直し) | ― |
| `PersistenceOpenPinTests`・`PersistenceReviewTableBTests` | 記録は同じ行のまま | 保存先の行の id(前の id は `#require`) | ― |

必ず通ってしまう比べを grep で探した: `== nil` の両辺が同じ口の比べ・同じ値どうしの比べ(`first.path == second.path` を消した ―― R5f-4)、前後とも nil で通る id の比べ(`#require` にした)。

**説明コメント**: `check-moved-doc-comments.py` に (3)「前からの説明の下に新しい説明を書き足して新しい宣言に付けた形」を足した。今回の `record(node:)` と、5e-I で見逃していた
`items(forBookID:)` の重なりを拾い、直した後の流し直しでさらに 2 つ(`recordRow(node:)` の説明の重なりと、`register` の説明に残っていた「記録を返す」
―― 値を返さない形にした後で古くなっていた)を拾った(直して 0 件)。5e-C の R5eC-2 の形も同じ規則に当たる。型の宣言は対象にしない(適合を足して宣言の行が変わる形と見分けられない)。
比べる版を HEAD〜HEAD~6 に替えて流し、ほかに拾わないことを確かめた。
