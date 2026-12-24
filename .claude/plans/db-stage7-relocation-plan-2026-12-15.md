# DB 段 7: 表をまとめて付け替える手順を 1 つに、コレクションの本の付け替えを窓口の rekeyBooks へ

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 本の付け替えで表をまとめて動かす手順(4 つのストアの `applyBookRelocation`・読書位置の `rekeyBooks`・同定の記録の `rekey`)を 1 つの関数 `BookRecordRelocator.relocate` にし、アプリの中の移動(`BookRecordRelocator.apply`)と開いたときに見つけた移動(`AppState.open`、AppState.swift:1675-1682)の両方がそれを呼ぶ(R2・R9) |
| 2 | コレクションの本の付け替え(`CollectionStore.applyBookRelocation`・`reconcileBookIDIfMoved`)も窓口の `rekeyBooks` で行い、`CollectionStore` が行の `bookID` を自分で書き換える所を 0 にする(段の一覧の 7「4 つのストアの自前の付け替えの関数が無い」。R2) |
| 3 | 題の書き換え(ファイル名から作った題のときだけ新しいファイル名へ)は、窓口の付け替えの中で行の型が行う(`CollectionItemRow`。R9「題の書き換え」) |
| 4 | 付け替える組・題・更新日・保存の回・知らせは main と同じ(R5) |
| 5 | 段の一覧の 7 に挙がっていた消去(`BookSavedDataEraser`)・`KnownBooks`・`LibraryDataPruner`・取り込みは変えない(表 7 の事実) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 2-1 | ―― | コードの量: アプリのコードは行 −3(+51・−54)、型の宣言 ±0、func +4(`--count`、コメント・空行を除く)。内訳: CollectionStore.swift −21(2 つの書き換えのループ)、AppState.swift ±0(写しの 7 行を `relocate` の呼び出しへ。reconcile の引数で行が増えた)、BookRecordRelocator.swift +7(`relocate`)、窓口の題の決まり RecordRow.swift +2・CollectionRows.swift +5、Records.swift +4(題の受け渡しと、組に出てくる本の行だけを見る `hasRows`)。func の +4 は `relocate`・`relocateTitle` 3 つ(約束・既定・コレクション)・`hasRows` と、消えた `bookIDs(in:)` | なし(保守の量) | ―― | 名前の直しだけ: docs/06-persistence.md:69-77(`rekeyBooks` が題も書き換える)・:283(`relocateReadingStates` は無い。`BookRecordRelocator.relocate`)・:295、docs/14-library-collections.md:66-68(題の決まりの置き場所) |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| relocate | `static func BookRecordRelocator.relocate(_ plan: BookRelocationPlan, bookmarkStore: BookmarkStore?, layoutStore: LayoutStore?, metadataStore: BookMetadataStore?, collectionStore: CollectionStore?, records: Records?)`(窓口が nil なら読書位置と記録は動かさず、4 つのストアは動かす ―― 以前の `AppState.open` の写しはストアを動かし、読書位置は飛ばし、記録はメタデータのストアの窓口で動かした。アプリでは窓口は必ずある ―― ContentView.swift:1164-1168)(4 つのストアの `applyBookRelocation`・`records.rekeyBooks(plan.bookIDs, in: [ReadingStateRow.self])`・`ItemRecords(records:).rekey(plan.bookIDs, locators: plan.locators)` をこの順に。保存は呼ぶ関数の中のもの(`rekeyBooks` の `save`・ストアの `saveAndNotify`)だけで、自分では足さない ―― 記録の `rekey` は deferred のまま) |
| rekeyBooks | `Records.rekeyBooks(_ moves: [String: String], in kinds: [any RecordRow.Type], directoryBookIDs: Set<String> = []) -> [String: String]`(`directoryBookIDs` は新しい `bookID` のうちフォルダの本。行の題の決まりへ渡す) |
| relocateTitle | `RecordRow.relocateTitle(fromBookID: String, toBookID: String, isDirectory: Bool)`(mutating。既定は何もしない ―― `yieldsToRelocatedRow` と同じく拡張に。`CollectionItemRow` は題が元の `bookID` から作った題(`BookRelocationPlan.derivedTitle`、向きはどちらでも)なら新しい `bookID` と `isDirectory` で作り直す) |
| reconcileBookIDIfMoved | `CollectionStore.reconcileBookIDIfMoved(book: MangaBook, candidates: [String], isDirectory: Bool) -> String?`(`isDirectory` は AppState が開く前にメインの外で求めた `probedLocation.isDirectory`)。`applyBookRelocation(_:)` は `plan.moves(present:)` で絞った組を `rekeyBooks` へ渡す(`.many` の表なので、`plan.bookIDs` をそのまま渡すと同じ行き先へ全部が動く ―― BookmarkStore.swift:355-357 と同じ形)。どちらも閉じた後(`didRelease`)は今どおり何もしない |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 表をまとめて付け替える手順 | アプリの中の移動: ブックマーク → レイアウト → メタデータ → コレクション → 読書位置 → 記録(手がかりつき)→ 記録の保存 → 表紙の控え(BookRecordRelocator.swift:79-90)。開いたとき: レイアウト → ブックマーク → メタデータ → コレクション → 読書位置 → 記録(手がかり無し・保存しない)(AppState.swift:1675-1682) | 1 つの関数(保存と表紙の控えは呼ぶ側に残す)・1 つの関数(保存も中で)・2 か所のまま | 0・1・2 | 1 つの関数(保存と表紙の控えは呼ぶ側に残す) | ―― |
| コレクションの本の付け替え | アプリの中の移動: `plan.moves` で組を決め、行ごとに `updateItem` で `bookID` を書く(CollectionStore.swift:1588-1608)。開いたとき: 候補の全部を `updateItem` で今のパスへ(:1559-1576、題は :1568-1572)。ほかの 6 つの表: 窓口の `rekeyBooks` | 窓口の `rekeyBooks`(`plan.moves` で絞った組を渡し、閉じた後は何もしない)・窓口の `rekeyBooks`(`plan.bookIDs` をそのまま渡す)・ストアの `updateItem` のまま | 0・2・2 | 窓口の `rekeyBooks`(`plan.moves` で絞った組を渡し、閉じた後は何もしない) | ―― |
| 題の書き換え | アプリの中の移動: 題がファイル名から作った題なら `derivedTitle(新, 計画の向き)`(:1597-1601)。開いたとき: 同じ比べ方で `book.title`(:1568-1572) | 行の型の決まり(窓口の付け替えの中)・`rekeyBooks` の後にストアが直す | 0・1 | 行の型の決まり(窓口の付け替えの中) | ―― |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/ViewModels/BookRecordRelocator.swift | relocate |
| qooViewer/ViewModels/BookRecordRelocator.swift | apply |
| qooViewer/ViewModels/AppState.swift | open |
| qooViewer/ViewModels/CollectionStore.swift | applyBookRelocation |
| qooViewer/ViewModels/BookmarkStore.swift | reconcileBookIDIfMoved(戻り値の説明だけ) |
| qooViewer/ViewModels/LayoutStore.swift | reconcileBookIDIfMoved(戻り値の説明だけ) |
| qooViewer/ViewModels/BookMetadataStore.swift | reconcileBookIDIfMoved(戻り値の説明だけ) |
| qooViewer/ViewModels/CollectionStore.swift | reconcileBookIDIfMoved |
| qooViewer/Services/Persistence/Records.swift | rekeyBooks |
| qooViewer/Services/Persistence/Records.swift | rekey |
| qooViewer/Services/Persistence/Records.swift | bookIDs(消す) |
| qooViewer/Services/Persistence/Records.swift | hasRows(新) |
| qooViewer/Services/Persistence/RecordRow.swift | relocateTitle |
| qooViewer/Services/Persistence/CollectionRows.swift | relocateTitle |
| qooViewerTests/Support/ItemRecordsTesting.swift | reconcileBookIDIfMoved(向きを渡す) |
| qooViewerTests/AppStateOpenTests.swift | openingAMovedBookCarriesEveryTable(新) |
| qooViewerTests/RecordsTests.swift | rekeyBooksRelocatesDerivedTitles(新) |
| qooViewerTests/BookRecordRelocatorTests.swift | aFolderCaptionKeepsItsDot(新) |
| qooViewerTests/CollectionStageSevenTimingTests.swift | relocatingAmongTenThousandItems(新) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2-1 | `make-plan.py --count` の値を表 2 に書き、合意を受ける | CI(数えるだけ) |
| relocate | openingAMovedBookCarriesEveryTable(AppStateOpenTests。新: 識別子つきのメタデータと、識別子を持たない読書位置・コレクションの本を持つフォルダの本を、名前に点を含む別の名前へ移して開くと、3 つとも新しいパスへ動き、題はフォルダの名前のまま)・BookRecordRelocatorTests と ExternalMoveTests の全部 | CI |
| rekeyBooks | rekeyBooksRelocatesDerivedTitles(RecordsTests。新: ファイル名から作った題は新しい名前に、フォルダの本は名前の点の後ろも残し、取り込みで入れた題は残す。ほかの表の付け替えのテストは今のまま) | CI |
| relocateTitle | rekeyBooksRelocatesDerivedTitles(RecordsTests) | CI |
| reconcileBookIDIfMoved | aRenamedArchiveKeepsTheRegistrationTitleRule(CollectionStoreTests。ほかに reconcilingKeepsATitleThatIsNotTheFileName・aMovedBookKeepsItsCollectionEntry・anUnrelatedBookLeavesTheEntryAlone) | CI |
| 表をまとめて付け替える手順 | openingAMovedBookCarriesEveryTable(AppStateOpenTests)・recordsFollowARenamedParentFolder(BookRecordRelocatorTests。ほかに rowsWrittenWhilePlanningAreCarried・recordsFollowAMoveToAnotherVolume) | CI |
| コレクションの本の付け替え | theShelfCaptionFollowsTheBooksOwnRename(BookRecordRelocatorTests)・aFolderCaptionKeepsItsDot(BookRecordRelocatorTests。新: 名前に点を含むフォルダの本を移すと、題は拡張子を落とさない)・anOccupiedDestinationIsLeftAlone | CI |
| 題の書き換え | rekeyBooksRelocatesDerivedTitles(RecordsTests)・reconcilingKeepsATitleThatIsNotTheFileName(CollectionStoreTests) | CI |
| 表 1 の 4(メインの仕事) | relocatingAmongTenThousandItems(CollectionStageSevenTimingTests。新: コレクションの本 1 万件で、開いたときの付け替え 1 冊とアプリの中の移動 100 冊の時間を、前(main の `updateItem`)と後(`rekeyBooks`)で同じテストで測り、添付と標準出力へ。合否にしない。結果はコミットメッセージ) | CI |
| 表 1 の 2 | `scripts/ci/check-all.sh` の台帳で、`CollectionItemRow.bookID` の書き込み(`calls.tsv` の `…bookIDSSvs`)を呼ぶ関数が Services/Persistence/ の外に 0(CI の材料で台帳を作り直して確かめる) | CI(台帳) |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 台帳の漏れ | qooViewer/ViewModels/AppState.swift(コンパイラに出て台帳に無い) | 漏れではない: 台帳の calls.tsv に `AppState.open(request:…)` → `CollectionStore.reconcileBookIDIfMoved(book:candidates:)` がある。雛形の `--callees` に `CollectionStore` を渡していない(渡すと CollectionStore を呼ぶ全部が一覧に出る)ので、ファイルの照合で漏れと出た。呼ぶ所は使わなくした宣言の警告(AppState.swift:1663・ItemRecordsTesting.swift:43)で取った |
| 範囲外 | 消去 `BookSavedDataEraser.deleteAllData` を窓口の `eraseBooks` 1 回にまとめない | 消す表の決まりはすでにこの 1 か所(BookSavedDataEraser.swift:251-268)で、各ストアの消す口は窓口の `delete`・`eraseBooks` を通る(段 2〜5)。1 回にまとめると知らせが本ごと(`saveAndNotify(bookID:)`、LayoutStore.swift:1150-1163)からストアごとの 1 回へ変わり、受け手(ViewerViewModel の `notificationConcerns`・LibraryCleanupViewModel)が読み直す範囲が変わる |
| 範囲外 | `KnownBooks` を窓口の本の集合に替えない | 「保存データを持つ本」の定義で、空のレイアウトの行を数えない(`layoutBookIDs`、KnownBooks.swift:26-37)。使う 6 か所(AppStores・ExternalMoveSweeper・NonBookFolderSweeper・LibraryCleanupViewModel・SecretFolderSettingsView・ShelfCoverImportViewModel)は既にこの 1 つを呼ぶ。表の行の集合にすると掃除のウインドウに出る本が増える |
| 範囲外 | `LibraryDataPruner` | 読書位置の表だけを読み消す(LibraryDataPruner.swift:27-42)。段 1 で窓口へ移した。表をまたがない |
| 範囲外 | 取り込み(LibraryImportExportService) | 表をまたぐ付け替え・消去を持たない(`applyBookRelocation`・`rekeyBooks`・`eraseBooks` を呼ばない ―― git grep) |
| 範囲外 | 4 つのストアの `knownBookIDs` を窓口の本の集合に替えない | `CollectionStore.allItems` は閉じた後(`releaseResources`)に空を返すが窓口は読む(CollectionStore.swift:131-149・203-206)ので、付け替えの母体の決まりが変わる。ブックマークとレイアウトは知らせに載せる組を自分で求める(BookmarkStore.swift:355、LayoutStore.swift:213)が、窓口の決まりと同じ組になる(段 2〜3 のテスト) |
| 先送り | SwiftData の外の本ごとの一覧の付け替え(I6: RecentFilesStore・LastActiveBookStore・MetadataCorpusStore・CollectionCoverExtractor) | 段の一覧の 11(S1〜S3、db-commonization-plan-2026-12-14.md:205)と同定の計画の C-2(identity-minimal-design-2026-12-13.md:49) |
| 根拠を求められた判断 | 開いたときのコレクションの題を `book.title` から `derivedTitle(book.id, isDirectory)` にする | 記録を残す本の題は BookLoader がファイル名から作る(BookLoader.swift:325・421・527・751・786・867)。ファイル名以外の題の本(StackNest の参照 :195・画像ファイルの組 :849)は記録を残さず(`skipsPersistence`)、reconcile を通らない。向きは AppState が reconcile の前に求めた `probedLocation`(AppState.swift:1597-1598)で、reconcile が動くのは識別子があるとき(:1602)だけ ―― そのとき `probedLocation` は nil でない |
| 根拠を求められた判断 | `relocate` は保存しない(アプリの中の移動は呼ぶ側が `records.flush()`、開いたときは今どおり次の保存に任せる) | 今の 2 か所の保存の違い(BookRecordRelocator.swift:86-88 は記録を保存、AppState.swift:1682 は保存しない)を変えないため |
| 根拠を求められた判断 | 開いたときの付け替えの順(レイアウト → ブックマーク)をアプリの中の移動の順(ブックマーク → レイアウト)に揃える | 各ストアの `applyBookRelocation` は自分の表だけを書き、知らせを受けた画面は窓口の今の行を読み直す。順は最後の姿を変えない |
| 根拠を求められた判断 | `rekeyBooks` の `directoryBookIDs` に既定値(空)を置く | 題を持つ表はコレクションの本だけで、ほかの表を付け替える 8 か所(読書位置 2・ブックマーク 2・レイアウト 2・メタデータ 2)は向きを使わない。コレクションの 2 か所は必ず渡す(表 3) |
| 根拠を求められた判断 | 段の一覧の 7 の確かめ「4 つのストアの自前の付け替えの関数が無い」を「ストアが行の `bookID` を自分で書き換えない」と読む(ストアの `applyBookRelocation`・`reconcileBookIDIfMoved` は残る) | ブックマーク・レイアウト・メタデータの 2 つの口は段 2〜4 で既に窓口の `rekeyBooks` を呼ぶだけ(BookmarkStore.swift:355-357、LayoutStore.swift:213-215、BookMetadataStore.swift:474・498)で、残っているのは知らせ・写しの直し・開いたときの候補の選び方(機能側 ―― R7)。行を書き換えるのはコレクションの 2 つだけ |
| 根拠を求められた判断 | 窓口の `rekeyBooks` が見る行を、組に出てくる本の行だけにした(`hasRows`、`rekey` は本の索引から)。答えは同じ | 前後の計測(CollectionStageSevenTimingTests、コレクションの本 1 万件): 前(main の `updateItem`)は開いたときの付け替え 10 回 0.044・0.046 秒、アプリの中の移動 100 冊 0.024・0.023 秒。`rekeyBooks` へ移しただけの版は 10 回 0.078 秒(表の全部の本の集合と全行を回る)。組の本だけにした後は 0.046・0.044・0.046 秒、100 冊 0.022・0.023・0.022 秒(全体のテストの中の回を含む)。組を決める所(`BookRelocationPlan.moves`・`mergingMoves`・行き先の譲り)が問うのは組の古い・新しい本だけ(BookRelocation.swift:48-66、Records.swift の `mergingMoves`) |
| 根拠を求められた判断 | `--consumed` の「relocatingAmongTenThousandItems がコードに無い」は道具の限り(新しいファイルは未追跡で `git grep` に入らない) | テストは qooViewerTests/CollectionStageSevenTimingTests.swift にあり、全体のテスト 2,491 件の中で通った |
