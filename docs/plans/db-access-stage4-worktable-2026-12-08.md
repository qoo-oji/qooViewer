# 段 4 の作業表: 本ごとの保存データの窓口 `BookSavedData` と約束 `PerBookStore`(2026-12-08)

計画 `db-access-plan-2026-12-07.md` §4 の段 4。仕様 `db-access-spec-2026-12-07.md` の M2・M3・R3・V4・V5(Q1 = A・Q3 = A・Q4 = A)、表 D の D-15・D-17〜D-22・
D-24・D-27、点検表 F10(B18 の K3・K4)、§5.3 の S2 の O8(補完の条件)。値の型にするのは段 5。この段は「本 1 冊ぶん全部に当てる操作を 1 か所で書く」にする。

**着手で見つけた仕様の穴(2 つ。どちらも利用者へ聞いて仕様 §9 の V5・§10 の Q3・Q4 に書いた)**:
- Q3: V5 の基(読みだけのメタデータの行を除く)をそのまま使うと、今は読みだけの行の本も数えている 4 か所(起動時の同定の記録の掃除で残すパス・コレクション表紙の zip の
  照合・シークレットフォルダの設定の削除・本でないフォルダの掃除)から本が外れる → **A: 集合を 2 つの名前で持つ**(4 か所は「行のある本すべて」)。
- Q4: メタデータ生成の母体と、読みだけの行の起動時の掃除で残す本に、補正などだけの本を入れるか → **A: 入れない**(今と同じ顔ぶれの絞り込み)。

## 1. 作るもの

### 1.1 `PerBookStore`(プロトコル、M3)

本の ID で行を持つ 5 つの窓口が満たす。M2 はこの 5 つを決まった順に回すだけ(窓口を足すときに足し忘れる所を 1 つにする)。

| 要件 | 中身 | `BookmarkStore` | `LayoutStore` | `BookMetadataStore` | `CollectionStore` | `ReadingStateStore` |
|---|---|---|---|---|---|---|
| `bookIDsWithRows` | 行のある本の ID | `knownBookIDs` | `knownBookIDs`(設定 ∪ ページ単位 ∪ 向き) | `knownBookIDs`(読みだけの行も) | `knownBookIDs` | `bookIDs` |
| `applyBookRelocation(_:)` | 付け替え | 今の関数 | 今の関数 | 今の関数 | 今の関数 | `relocate(plan.bookIDs)` |
| `deleteAllRows(forBookIDs:)` | 本ごとの全削除 | `deleteAllBookmarks` を本ごと(今と同じ保存の回数) | `deleteLayoutRow` を本ごと | `delete(forBookID:)` を本ごと | `removeItems(forBookIDs:)`(まとめて) | `delete(forBookIDs:)`(まとめて) |
| `backfillIdentity(forBookID:identifier:anchors:)` | 同定の記録への補完(行があるときだけ。今の条件) | 識別子があるとき `backfillFileNodeIdentifier` | 同左 | `backfillIdentifiers(anchors:)`(識別子の有無に関わらず ―― 今と同じ) | 識別子があるとき `backfillFileNodeIdentifier` | 何もしない(A53:S1:O8 ―― 今と同じ) |

### 1.2 `BookSavedData`(M2、アプリで 1 つ ―― `AppStores` が作る。テストは `InMemoryLibrary`)

5 つの窓口(強参照 ―― 持ち主は `AppStores`)・表紙の抽出(弱参照)・ページ一覧のキャッシュ(今の `BookSavedDataEraser.defaultPageListCache` と同じ既定。注入は段 7)。
当てる順は **ブックマーク → レイアウト → メタデータ → コレクション → 読書位置**(今の `BookRecordRelocator.apply` の順。開いて見つかった移動の順もこれに揃える ―― V4)。

| 関数 | 今どこにあるか(表 D) | 中身 |
|---|---|---|
| `relocate(_ plan:)` | `BookRecordRelocator.apply`(D-18)・`AppState` の開く流れ(D-20) | 5 つの窓口へ順に当て、表紙の抽出の控え(`relocateBooksChangedWhileDisabled`)も付け替える。**開いて見つかった移動も控えを付け替える(V4)** |
| `deleteAllData(forBookIDs:)` | `BookSavedDataEraser`(D-19・D-21) | 5 つの窓口の全削除 + ページ一覧のキャッシュ。返す Task は今と同じ(キャッシュを消す裏の仕事) |
| `deleteLayout(forBookID:)` / `deleteBookmarksAndLayout(forBookID:)` / `deleteAfterExport(forBookID:)` | `BookDataDeletion`(D-22)・`ViewerView.cleanUpExportedBook` | 名前の付いた消し方。**書き出し後の片付けは読書位置まで中で消す**(窓口の `delete` が `.bookReadingStatesDidDelete` を出し、開いているビューアは以後書かない ―― V2。今は呼び出し側が `discardReadingState` を別に呼ぶ) |
| `bookIDsWithRows` | `BookRecordRelocator.knownBookIDs`(D-17)・`KnownBooks.collect` の既定(D-15) | 5 つの窓口の `bookIDsWithRows` の和(Q3 の「行のある本すべて」)。付け替え・置き換え・起動時の同定の記録の掃除・コレクション表紙の zip の照合・シークレットフォルダの設定の削除・本でないフォルダの掃除 |
| `bookIDsWithSavedData` | 掃除のウインドウの `reload`(`collect(includingMetadata: false)` + 手を入れたメタデータ) | 読みだけのメタデータの行しか無い本を除いた和(V5 の基)。掃除のウインドウ |
| `bookIDsWithFeatureFreeData(includingCollections:)` | `KnownBooks.collectWithoutFeatures`・`collect(includingMetadata: false)`(`AppStores.pruneParsedOnlyMetadata`) | Q4 の絞り込み: 狭義のレイアウト・書き出し用のカバーの指定・コレクション表紙・ブックマーク・読書位置(+ コレクションの本)。メタデータ生成の母体(コレクション無し)と読みだけの行の掃除で残す本(コレクション有り) |
| `backfillIdentity(forBookID:identifier:anchors:)` | `AppState` が 4 回呼ぶ(D-20) | 5 つの窓口の補完の条件を順に |
| `repairStalePageKeys(forBookID:currentPageKeys:)` | `AppState` が 2 つのストアに呼ぶ(D-20) | レイアウト・ブックマーク |
| `fileRecords` | `StoredBookLocator` がどれかのストアから借りる(D-27) | 同定の記録の窓口を渡す(`StoredBookLocator.material(forBookID:savedData:)`) |

`KnownBooks` は名前の照合の純粋な関数(`matchKey`・`index`)だけを残す(ストアに触らない)。`BookSavedDataEraser` の型は消す(同じファイルの `BookExistenceProbe` は残す)。
`BookDataDeletion` は消す。

## 2. 移す所(今 → 後)

| 表 D | 今 | 後 |
|---|---|---|
| D-15 | `KnownBooks.collect` / `collectWithoutFeatures` と `Sources` | M2 の 3 つの集合。使う所: `AppStores`(記録の掃除・読みだけの行の掃除・メタデータ生成の母体)・`LibraryCleanupViewModel`・`SecretFolderSettingsView`・`NonBookFolderSweeper`・`ShelfCoverImportViewModel`(+ Window)・`InMemoryLibrary.knownBookSources` |
| D-17 | `BookRecordRelocator.knownBookIDs`・`relocateReadingStates` | `bookSavedData.bookIDsWithRows`・`relocate` |
| D-18 | `BookRecordRelocator.apply` の名指しの 6 行 | `bookSavedData.relocate(plan)`。`BookRecordRelocator` は計画を作る・知らせを順に片付ける・置き換えを振り分ける役として残す(init は M2 を受け取る) |
| D-19 | `BookRecordRelocator.eraseReplaced` が削除役を組み立てる | `bookSavedData.deleteAllData` |
| D-20 | `AppState` の開く流れ: 4 つのストア + 読書位置を名指しで付け替え・2 つの鍵の直し・4 つの補完 | `bookSavedData.relocate`・`repairStalePageKeys`・`backfillIdentity`。`AppState.bookSavedData`(弱参照、`ContentView` が入れる)。同定の記録・メタデータ生成・付け替えの知らせは今どおり `AppState` が流す(M2 は保存データだけ) |
| D-21 | `BookSavedDataEraser` を組み立てる 5 か所(`LibraryCleanupViewModel`・`SecretFolderSettingsView`・`NonBookFolderSweeper`・`BookRecordRelocator`・`DebugControlPort`) | `bookSavedData.deleteAllData` |
| D-22 | `BookDataDeletion` と `ViewerView.cleanUpExportedBook`(読書位置は呼び出し側が `discardReadingState`) | `bookSavedData.deleteLayout`・`deleteBookmarksAndLayout`・`deleteAfterExport`(読書位置まで) |
| D-24 | 画面の `@Environment(\.modelContext)` | 段 3 で `ViewerView`・`ContentView` が受け取らなくなり、今はアプリの画面に 1 つも無い(2026-12-08 に grep で確かめた。直のアクセスの検査の許可の残りにも画面の行が無い)。シーンの `.modelContext`・`.modelContainer` は D-25(段 6) |
| D-27 | `KnownBooks.Sources`・`MetadataEditorModel.Stores`・`LibraryCleanupViewModel` の init・`NonBookFolderSweeper` の引数・`StoredBookLocator` | M2 を 1 つ受け取る(`MetadataEditorModel.Stores` は削除に使っていた窓口を M2 に替える。`StoredBookLocator` の呼び出し 10 か所は M2 か同定の記録を渡す) |

**画面の中だけにある処理**(計画 §9.3「触る段で先にビューモデル・ストア側へ取り出して固めてから変える」): `SecretFolderSettingsView` の数え直し(`recount`)と削除
(`deleteData`)を、テストできる型(`SecretFolderSavedData`)へ取り出す(表 C の U11 の入口のテストのため)。

**点検表 F10(B18 の K3・K4)**: ブックマーク・レイアウトの編集の行の「＋」(`BookmarkListView.addBookmark`)の、本の識別子を求める `FileIO` の待ちを消す。段 8b から行は
識別子を持たず、識別子は本を開いたときに同定の記録へ登録・補完される(M2 の `backfillIdentity` の 1 か所)。名前を付けて足す処理は `BookmarkStore.addPageBookmark` へ取り出した。台帳: K1・K2・K5 は「該当しない」(表の値のとおり)、待ち・K3・K4・K6 は §5.1 のとおり済。
見える違い: 「＋」で足したブックマークの本に記録が無いとき、その場では記録に識別子を足さない(本を開いたときに足す ―― 既存の補完の決まりと同じ)。

## 3. 変える関数・型(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `PerBookStore` の 5 つの適合 | ― | メイン | なし | 今の関数をそのまま呼ぶ(回数は変わらない) |
| `BookSavedData.relocate` | R3・R4(知らせは各窓口が今どおり出す)・R7(開いている本は呼ぶ側が除く ―― 今のまま) | メイン | なし | 窓口ごとに今と同じ。開いて見つかった移動で表紙の抽出の控え(UserDefaults の集合 1 つ)を引くのが 1 回増える |
| `BookSavedData.deleteAllData` | R4・R6(機能の OFF の間も動く ―― 今のまま) | メイン(キャッシュは裏の Task) | キャッシュの削除だけ(今のまま裏) | 今の `BookSavedDataEraser` と同じ |
| `BookSavedData.deleteAfterExport` | V2(読書位置の削除で知らせ)・Q2 = B(片付けの時点にあるものをすべて) | メイン | なし | 1 冊ぶん。読書位置は写しを引いて消し保存 1 回(今の `discard` と同じ) |
| `bookIDsWithRows` / `bookIDsWithSavedData` / `bookIDsWithFeatureFreeData` | Q3・Q4・V5 | メイン | なし | 窓口の写しの集合の和。メタデータの「読みだけか」は写しの値の 1 属性(今の `hasUserMetadata` と同じ回数) |
| `backfillIdentity` / `repairStalePageKeys` | 記録しない文脈では呼ばない(R5 ―― `AppState` の `skipsPersistence`・ゴミ箱の中の判定はそのまま) | メイン | なし(手がかりはメインの外で作ったもの ―― R9) | 今と同じ |
| `BookRecordRelocator` | 付け替えの知らせの順(`BookRelocationNotice`)・待つ間に古い ID へ書かれた行(R4-1)は今のまま | メイン(計画は FileIO) | 今のまま | 今のまま |
| `AppState` の開く流れ | await の後の確かめは今のまま(同じメニューの番の中) | メイン | なし | 今と同じ |
| `SecretFolderSavedData`(取り出し) | 開いている本を除く(今のまま)・250 ms のまとめの数え直しは画面に残す | メイン | なし | 今と同じ |
| `BookmarkListView.addBookmark` | F10(待ちを消す) | メイン | **無くなる**(以前は FileIO で本の場所を解いていた) | 1 冊ぶん |

## 4. テスト(台帳)

**どれもマスの言う入口から**(計画 §9.3「台帳の済の基準」)。
- V4・表 B の E5 の続き(S1〜S10)・表 C の U2 の E5: 本を開く(`AppState.open`)で見つかった移動が、5 つの窓口と表紙の抽出の控えを付け替える。アプリの中の移動(付け替え役)と同じ結果。
- V5・Q3・Q4: 掃除のウインドウの一覧(補正などだけの本が出る・読みだけの行の本は出ない)、シークレットフォルダの設定(取り出した型 ―― 補正などだけの本・読みだけの行の本も数えて消す)、
  本でないフォルダの掃除(補正などだけの本も消す)、起動時の同定の記録の掃除で残すパス(補正などだけの本・読みだけの行の本を残す)、コレクション表紙の zip の照合
  (補正などだけの本・読みだけの行の本に当たる)、メタデータ生成の母体と読みだけの行の掃除(補正などだけの本は入らない ―― 今と同じ)。
- 表 B の E4・E6: 削除の入口(掃除のウインドウ・シークレットフォルダの設定・本でないフォルダの掃除・置き換え)が 5 つの窓口とページ一覧のキャッシュを消す。
- D-22: 名前の付いた消し方(編集ウインドウの 2 つの確認・書き出し後の片付け ―― 読書位置も消え、開いているビューアは以後書かない)。
- §5.3 の S2 の O8・補完: 本を開くと、行のある窓口の条件どおりに同定の記録へ補完される。
- 表 C の U10 の E5: 掃除のウインドウの「場所を指定…」の後、付け替えを待って一覧を読み直す。
- 点検表 W:B18: 「＋」が待たずにその場で足す(すべて削除の後に遅れて 1 件できない・本が動いても古い ID に作らない)。
- D-15・D-17〜D-21・D-24・D-27: 上の入口のテストと、直のアクセスの検査(画面に `modelContext` が無いこと)。`KnownBooks.Sources`・`BookSavedDataEraser`・`BookDataDeletion` は型ごと消したので、戻すとコンパイルで落ちる。

## 5. 結果

- `PerBookStore`(5 つの窓口が適合。要件の名前は `relocateRows`・`deleteAllRows`・`backfillIdentity`・`bookIDsWithRows` ―― 窓口の今の `applyBookRelocation`
  は戻り値の違いだけの重ね定義になって呼び出し側があいまいになるので、別の名前にした)と `BookSavedData`(`AppStores.bookSavedData`、テストは
  `InMemoryLibrary.savedData`)を作った。画面へは `.environmentObject`(読書位置の窓口を配る 12 のシーンすべて)と `UnobservedStores` で配る。
- 付け替えの道は 1 本(`BookSavedData.relocate`)。`BookRecordRelocator` は計画を作る・知らせを順に片付ける・置き換えを振り分ける役として残り、窓口を 1 つ受け取る
  (強参照 ―― 輪にならない)。本を開いて見つかった移動も表紙の抽出の控えを付け替える(V4)。順はブックマーク → レイアウト → メタデータ → コレクション → 読書位置。
- 削除: `BookSavedDataEraser`・`BookDataDeletion` を消して `BookSavedData` へ。本ごとの全削除の順は、以前の削除役(コレクション → 本ごとに 3 つ → 読書位置)から
  上の順に変わった(どの窓口も自分の行だけを消し、知らせは各窓口が出すので、結果は同じ)。書き出し後の片付けは読書位置まで中で消し、`ViewerViewModel.discardReadingState`
  と `ReadingStateStore.discard` は使う所が無くなったので消した(開いているビューアは削除の知らせで止まる ―― V2、以前の削除役と同じ経路)。
- 集合: `bookIDsWithRows`(Q3)・`bookIDsWithSavedData`(V5 の基)・`bookIDsWithFeatureFreeData(includingCollections:)`(Q4)。メタデータの「手を入れた行のある本」は
  `BookMetadataStore.bookIDsWithUserMetadata`(写しの 1 属性)。`KnownBooks` は名前の照合だけを残した。
- 補完・鍵の直しは `AppState` から `BookSavedData` の 1 か所。補完の順は「ブックマーク・レイアウト・コレクション → (別の if で)メタデータ」から窓口の順になったが、
  どれも記録が無いときだけ足し、直後の登録(`register`)が今の値で書き直すので、結果の記録は同じ。
- `StoredBookLocator` は記録の窓口を受け取る(`material(forBookID:savedData:)`。ビューモデル・読み込みの 4 か所は今どおりストアの `fileRecords` を
  `material(forRecordedPath:records:)` へ渡す ―― ストアの組を受け取るビューモデルは段 5 で値の型へ移す)。`MetadataEditorModel.Stores` は窓口・許可・生成の 3 つ。
- 取り出した型: `SecretFolderSavedData`(シークレットフォルダの設定の数え・削除)、`BookmarkStore.addPageBookmark`(編集ウインドウの行の「＋」―― 点検表 F10 で待ちを消した)。
- 直のアクセスの検査: 許可の残りは 297 行のまま。読書位置の窓口の `modelContext` の数が 12 → 11(`discard` を消した分)。
- 入口のテスト `BookSavedDataEntryTests`(10 本): 開いて見つかった移動(5 つの窓口・同定の記録・表紙の抽出の控え ―― 控えを付け替えない形に戻すと落ちることを確かめた)、
  シークレットウインドウでは付け替えない、掃除のウインドウ・シークレットフォルダの設定・本でないフォルダの掃除・記録の掃除・表紙の zip の照合(V5・Q1・Q3)、
  機能に属さない集合(Q4)、「＋」がその場で足す(F10)、補完の条件。既存のテストは新しい組み立て方へ直した(`BookDataDeletion` のテストは窓口の名前の付いた消し方から、
  書き出し後の片付けのテストは書き出した窓も止まることまで)。
- **見つけた既存の不具合と直し(利用者の決定 2026-12-08)**: 掃除のウインドウの「場所を指定…」の後の読み直しの待ち(以前の `FileLocating.waitForRelocation`)は、
  アプリ全体の付け替えの知らせのどれか、または根拠の無い 2 秒で目を覚ました(ほかの本の知らせで先に読み直し、移した本が古いパスのまま残る ―― 並んで走るテストで実際に落ちた。
  遅いボリュームで計画作りが 2 秒を超えても同じ)。`FileLocating.RelocationWatch` に替えた: `locate` の前から知らせを集め、自分が付け替えた元のパスを含む `.booksDidRelocate`
  (付け替え役がストアを書き換え終えた直後に必ず出す完了の合図)だけで起きる。期限は置かず、閉じたら取り消す(`LibraryCleanupViewModel.setPresented(false)`)。入口のテスト 2 本
  (付け替えを止めている間にほかの本の知らせが来ても読み直さず、止めを外すと読み直す ―― どの知らせでも起きる形に戻すと落ちることを確かめた。見張りの単体: 先に届いた知らせ・
  ほかの本の知らせ・取り消し)。
- 段のレビュー(2026-12-08): 振り分けは `db-access-review-triage-2026-12-07.md` の「段 4 のレビュー」(R4-1〜R4-7)。直したもの: コレクションの行のある本を控えから読む(R4-1)、
  一括リネームのシートへ窓口を明示して渡す(R4-2)、`addBookmark` のコメント(R4-3)、テストの名前と中身(R4-4 ―― 補完の条件を窓口ごとに、シークレットフォルダの履歴)、
  テストが共有のシークレットフォルダの一覧を読まない(R4-5)。止まって報告: R4-6(台帳の済の根拠不足の 4 回目 ―― 10 マスを「未(一部)」へ戻した)。
- **R4-6 の後の入口のテスト(利用者の判断「段 4 の中で足してからコミット」)**: 画面の中の処理を取り出した
  (`ExportedBookCleanup` ―― 書き出し後の片付け、`addPageBookmark` は番号の無い行の判定まで)。
  起動時の読みだけの行の掃除(`AppStores.pruneParsedOnlyMetadata`)はテストから呼べるようにした(アプリの動きは同じ)。
  `BookSavedDataEntryTests` は 17 本。戻した 10 マスと A53:S2:O8 を、§5.1 のとおり部分ごとに入口へ当てて埋め直した。
- 台帳: 済 301・該当しない 244・未 1,306。段 4 の範囲で未のまま残したのは、C:U10:E3・C:U11:E3(確認の文言は画面だけ)、
  B:E13:S10(起動時の呼び出しの入口 ―― 段 7)。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く)通過 2,676・失敗 0・既知の問題 1。`check-all.sh` が通る。

### 5.1 済にしたマスの部分ごとの当てはめ(R4-6 の再発防止)

済を書いたその場で、マスの文を部分に分けて入口に当てた。テストはどれも `BookSavedDataEntryTests`(ほかのファイルは名前を添えた)。

- **W:B18(待ち・K3・K4・K6)** ―― 入口: 編集ウインドウの「＋」(画面はボタンの値をそのまま `addPageBookmark` へ渡す)。
  - 待ち(本の場所を FileIO で解く)が無い: `theEditorPlusAddsAtOnce`(呼んだ直後に行がある)。
  - K3(待つ間の「すべて削除」の後に 1 件できる)が起きない: 同上(足した直後の「すべて削除」で残らない)。
  - K4(古い ID に作り、古いパスの記録に今の識別子を足す)が起きない: 同上(記録に識別子を足さない。足した行は付け替えで付いていく)。
  - K6(後の操作が勝つ): 同上(足した後の名前の変更が残る・同じページには足さない)。
- **D-20** ―― 入口: `AppState.open`。
  - 5 つの窓口と表紙の抽出の控えの付け替え・読書位置: `openingAMovedBookRelocatesEveryWindowAndTheCoverList`。
  - 2 つの鍵の直し: `openingRepairsStalePageKeysAndFillsTheRecord`。
  - シークレットでは付け替えない: `aPrivateWindowDoesNotRelocateOnOpen`。
  - 補完: 開く入口では続く登録(`register`)と同じ記録を書くので見分けられない。入口では結果(記録に識別子と手がかり)を
    `openingRepairsStalePageKeysAndFillsTheRecord` で見て、窓口ごとの条件は `backfillFollowsEachWindowsCondition` で見た(A53:S2:O8 も同じ)。
- **D-22** ―― 入口: 編集ウインドウの 2 つの確認(ボタンは窓口の関数を呼ぶだけ)と書き出しの片付け(`ExportedBookCleanup`)。
  - 3 つの消し方: `LayoutStoreTests.discardingTheLayoutKeepsCoversAndCorrection`。
  - 書き出し後は読書位置まで中で消し、書き出したビューアは以後書かない・コレクション表紙は残す・「残す」と記録しない本では何もしない・履歴:
    `exportCleanupFollowsThePreferences`。
- **V5・D-15** ―― 入口: それぞれの画面・仕事の関数。
  - (1) 掃除のウインドウ(補正・切り出し位置・指紋・印だけの本が出る、読みだけの行の本は出ない):
    `theCleanupWindowListsCorrectionOnlyBooksButNotParsedOnlyBooks`・`fingerprintAndMarkOnlyBooksAreKeptAndFollowed`。
  - (2) シークレットフォルダの設定: `secretFolderDeletionCountsEveryRowAndSkipsOpenBooks`。
  - (3) 本でないフォルダの掃除(読みだけの行の本も ―― Q3): `theNonBookFolderSweepAlsoRemovesCorrectionOnlyRows`。
  - (4) 記録の掃除で残り、Finder での移動に付いていく: `theRecordPruneKeepsCorrectionOnlyAndParsedOnlyBooks`・`fingerprintAndMarkOnlyBooksAreKeptAndFollowed`。
  - (5) 表紙の zip の照合: `theShelfCoverImportMatchesCorrectionOnlyAndParsedOnlyBooks`。
  - Q4 の 2 か所は以前の顔ぶれ: `theGeneratorAndTheParsedOnlyPruneUseTheFeatureFreeSet`(生成は `update` から、掃除は `pruneParsedOnlyMetadata` から)。
  - 行の種類(補正・切り出し・指紋・印)は、どれもレイアウトの行のある本として 1 つの集合に入るだけ。種類は掃除のウインドウと記録の掃除で、
    使う側は補正の行で確かめた。
- **B:E5(続き)S3〜S7** ―― 入口: `AppState.open` と付け替え役。
  - 開く道で狭義・表紙の指定(書き出し用・コレクション表紙)・補正・ページ単位・向き: `openingAMovedBookRelocatesEveryWindowAndTheCoverList`。
  - アプリの中の道: `BookRecordRelocatorTests.recordsFollowARenamedParentFolder`。
  - 開いている本は閉じるまで待つ・アプリの中の操作は断る: `CoverageMatrixTests.openBooksAreRelocatedAfterClosing`・
    `FileBrowserOpenBookGuardTests.operationsOnAnOpenBookAreRefused`。
  - シークレットでは付け替えない: `aPrivateWindowDoesNotRelocateOnOpen`。
  - 当てる順: どの窓口も自分の行だけを書き換え、知らせも窓口ごとに出すので、利用者に見える結果は順で変わらず、確かめる対象にならない。
- **V4** ―― 入口: `AppState.open` と機能の ON。開いて見つかった移動でも控えを付け替え、ON に戻すと移った先で作り直す:
  `openingAMovedBookRelocatesEveryWindowAndTheCoverList`(ON に戻して表紙が 2 ページ目になる)。
- **D-21** ―― 入口: 掃除のウインドウ・シークレットフォルダの設定・本でないフォルダの掃除・置き換え・制御口。
  `theCleanupWindowListsCorrectionOnlyBooksButNotParsedOnlyBooks`・`secretFolderDeletionCountsEveryRowAndSkipsOpenBooks`・
  `theNonBookFolderSweepAlsoRemovesCorrectionOnlyRows`・`PersistenceBookDataPinTests.aReplacedBookThatDidNotGoToTheTrashLosesEveryKind`・
  `theDebugPortErasesThroughTheWindow`。
- **B:C2:S1**(段 4 のコミットの後に扱い漏れに気づいて埋めた) ―― 入口: ビューアを開く・付け替えの判定。
  - 消す(E4): `PersistenceViewerPinTests.erasingSavedDataStopsTheOpenViewerWritingAndReloadsTheRest`。
  - 上限は開いている本を消さない(本を開いた窓から): `ReadingStateEntryTests.theRetentionLimitSkipsBooksOpenInAnyWindow`。
  - 上書き(E8): `PersistenceViewerPinTests.anOverwriteImportIsWrittenBackByTheOpenViewer`。
  - 別の窓の差し替え(E1c・V2): `ReadingStateStoreTests.aReplacementInAnotherWindowStopsTheFirstWindow`。
  - 付け替えは閉じるまで待つ(外の移動の判定から): `CoverageMatrixTests.openBooksAreRelocatedAfterClosing`(読書位置も見るように足した)。
