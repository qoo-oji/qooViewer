# 行の手がかり(ブックマーク・識別子)を読み書きする所の一覧

2026-12-06(段 3 の途中、`20536e7` の時点)。同定の共通化(`file-identity-plan-2026-12-06.md`)で、4 つの表の行
(`CollectionItem`・`BookLayoutSettings`・`BookMetadata`・`Bookmark`)が持つ手がかり ―― `bookmarkData`・`inodeNumber`・
`volumeDeviceNumber`・`volumeUUID`・計算型の `fileNodeIdentifier` ―― を読み書きする所を、アプリのコード(`qooViewer/`)から洗い出した
もの(調査はエージェント。行番号はこの時点のもの)。段 3 の残り・段 8(書き出し・読み込み)・段 9(列を消す)は、この一覧を順に片付ける。

R = 読む、W = 書く。パスは `qooViewer/` からの相対。

## 状態(この一覧を作った時点)

- **済み**: (c) の本へ届く読みは、同定の記録のブックマークを先に使う(3c の 1。行の値は控え)。(a) の行へ書く所は、すべて
  `FileRecordStore.adoptIfMissing` / `register` で記録も作る(3b)。開いたときの追従(以前の `reconcileBookIDIfMoved`)は消した。
- **段 3 の残り**: (d) は 3d・3e で済んだ(残る 1・3 は本でないフォルダの確かめで、同定ではない)。(c) の場所の割り出しは 3e で `StoredBookLocator` 1 つにした(`CollectionStore.existingURL` も)。
- **段 8 で済み(2026-12-06 夜)**: (e) の書き出し・読み込みを記録から読む(8a)。(a)(b) の行への書き込みを止めた(8b。取り消しの写しは残した)。
- **段 9**: 列を消す。(f) の取り消しの写し・行の写しを読む補助を整理する。

## (a) 行を作る・埋めるときの書き込み

**BookMetadata**
1. `ViewModels/BookMetadataStore.swift` applyUpsert — W bookmarkData(空のときだけ)・識別子(needsBackfill)・新しい行 — メタデータの登録が手がかりを写す
2. `BookMetadataStore.swift` backfillIdentifiers — W — 本を開いたときに埋める(呼ぶのは `AppState.open`)
3. `BookMetadataStore.swift` fillLocators / makeBookmarkData / makeLocator — W — メタデータの編集の確定・インスペクタ・読み込みの後に埋める
4. `ViewModels/MetadataGenerator.swift` noteBookOpened / rememberSourceAnchors / write — 開いた本の手がかりを覚えて upsertAll へ渡す
5. `ViewModels/ViewerViewModel.swift` 開く経路の noteBookOpened・storeSourceMetadata(EPUB/PDF/ComicInfo の取り込み)
6. `Views/MetadataEditor/MetadataWorkspace.swift` needsLocator(R)・commit(makeLocator → fillLocators)
7. `Views/Welcome/Inspector/HomeInspectorMetadataSection.swift` fillLocatorIfNeeded(R → BookRowAnchors.probe → fillLocators)

**BookLayoutSettings**
8. `ViewModels/LayoutStore.swift` existingOrNewSettings(for:) — W(開いている本の新しい行。呼ぶ所 10 か所、読み込みの applyImportedLayout を含む)
9. `LayoutStore.swift` existingOrNewSettings(forBookID:anchors:) — W(開かずに作る行: 切り出し位置・カバーの指定・外部の表紙・コレクション表紙)
10. `LayoutStore.swift` backfillFileNodeIdentifier — W(開いたとき・書き出しのとき)
11. `ViewModels/CoverOverrideController.swift` setCover / setCoverFile / rowAnchorsFollowingRelocation — 行の手がかりを作って渡す
12. `ViewModels/ShelfCoverImportViewModel.swift` apply / anchorsForNewRow — コレクション表紙の一括読み込み

**Bookmark**
13. `ViewerViewModel.swift` importAutoTOCEntries・addBookmark(atIndex:) — W
14. `ViewModels/BookmarkStore.swift` addBookmark・addBookmarks(読み込み)・backfillFileNodeIdentifier — W
15. `Views/BookmarkListView.swift` addBookmark(atPageIndex:pageKey:) — R レイアウトのブックマーク → LayoutStore.resolvedURL → W
16. `Views/BulkRenameBookmarksSheet.swift` applyRenaming — 同上(表紙のブックマークを自動で足す)

**CollectionItem**
17. `ViewModels/CollectionStore.swift` inspectForRegistration・insertItems — W(登録。記録は register)
18. `CollectionStore.swift` pendingItems(reusing:) — R(別のコレクションへ足すときの引き継ぎ)・insertItems の重複の確かめ(R 識別子)
19. `CollectionStore.swift` backfillFileNodeIdentifier — W
20. `ViewModels/AppState.swift` open — レイアウト・ブックマーク・コレクションの backfillFileNodeIdentifier と backfillIdentifiers(W)

## (b) 付け替えのときの書き込み

1. 4 つのストアの applyBookRelocation — W `plan.locators` の識別子とブックマーク
2. `Services/BookRelocation.swift` BookRelocationPlan.make — 別のボリュームへ移したときだけ Locator(識別子・ブックマーク)を作る
3. `ViewModels/BookRecordRelocator.swift` apply / makePlan — 上の計画を 4 つのストアへ当てる(アプリの中の移動・外で見つけた移動)
4. `AppState.swift` open の追従 — `locators: [:]`(手がかりは書き直さない。記録の付け替えが取り直す)
5. `BookRecordRelocator.swift` relocateReadingStates — 読書位置だけ(手がかりなし)
6. `MetadataGenerator.swift` relocate(using:) — 覚えた手がかりを捨てる(行ではない)

## (c) 本へ届く・開く・解決する読み(3c の 1 で記録を先に使うようにした)

1. `Services/StoredBookLocator.swift` material — 記録 → ブックマーク → レイアウト → メタデータ → コレクション(呼ぶ所: BookmarkListView 3 か所・BookLayoutEditorViewModel・BookExportViewModel 2 か所・MetadataEditorView・ShelfCoverImportViewModel)
2. `Views/Welcome/CollectionItemOpening.swift` CollectionItemOpenProbe.Material(呼ぶ所: CollectionDetailView 2 か所・SidePanelLibraryTreeSection)
3. `Views/Welcome/CollectionDetailView.swift` copy — ペーストボードへ写す本
4. `AppState.swift` sequenceProbe — 一覧の並びの次の本(`Models/BookSequence.swift` の resolve が existingURL)
5. `Services/CollectionCoverExtractor.swift` extract — 表紙の抽出(2 か所)
6. `Views/Welcome/Inspector/HomeInspectorBookView.swift` tagTarget・loadCollectionItemFacts
7. ~~`ViewModels/BookExportViewModel.swift` reload の Candidates → `Services/BookURLResolver.swift`~~ — **済み(3e)**: `judgeForUse`
8. ~~`CollectionStore.swift` resolvedURL(for:)~~ — **消した(3e)**
9. ~~`LayoutStore.resolvedURL(bookmarkData:bookID:)`~~ — **消した(3e)**: `StoredBookLocator` へ

## (d) 実在の確かめ・見つからない判定(段 3 の残り = 3d)

1. `ViewModels/BookSavedDataEraser.swift` — BookExistenceProbe.make の材料。**3d の 2 で、残る使い手は本でないフォルダの確かめ(3 の NonBookFolderSweeper)だけ**
2. ~~`ViewModels/ExternalMoveSweeper.swift` movedBooks~~ — **済み(3d の 1)**: 消して、全記録の判定(`FileRecordStore.startAutomaticJudgement`)が見つけて共通の知らせで流す
3. `ViewModels/NonBookFolderSweeper.swift` sweep — 本でないフォルダの掃除(同定ではないので残す。ただし材料の識別子の volumeUUID を読む所あり)
4. ~~`ViewModels/LibraryCleanupViewModel.swift` scheduleExistenceScan~~ — **済み(3d の 2)**: `judgeForUse`
5. ~~`App/AppStores.swift` MetadataGenerator の probe~~ — **済み(3d の 2)**: `judgeForUse`
6. ~~`Views/MetadataEditor/MetadataEditorView.swift` makeProbes / checkExistence~~ — **済み(3d の 2)**: `judgeForUse` / `judgeWithoutFollowing`、relocateMovedBooks は消した
7. ~~`BookExportViewModel.swift` reload~~ — **済み(3e)**: `judgeForUse`
8. ~~`CollectionCoverExtractor.swift` extract~~ — **済み(3e)**: `StoredBookLocator`
9. `CollectionItemOpening.swift` location(of:) — 見つからない理由(共通の判定へ移し済み)

## (e) 保存データの書き出し・読み込み(段 8。`Services/LibraryImportExportService.swift`)

- 書き出し: exportReadingStates(レイアウトの識別子、無ければ locateAll)・exportMetadata(`Services/LibraryJSONSchema.swift` の
  ExportedBookMetadataEntry)・exportBookmarks(識別子、backfill)・exportLayouts(識別子・ブックマーク、`LayoutStore.resolvedURL`、
  backfill)・exportCollections(識別子・ブックマーク、existingURL、backfill)
- 読み込み: bookLocatorHints / gatherHints / FileNodeIndexes(3 つのストアの bookmarkDataCandidates・fileNodeIndex)・loadBook・
  applyReadingStates・applyMetadata(makeLocator → fillLocators)・applyCollections・makePendingItems(CollectionStore.makePendingItem)・
  applyBookmarks(sourceFacts の識別子 → addBookmarks、backfill)・applyLayouts(loadBook → applyImportedLayout → existingOrNewSettings)

## (f) その他

1. `ViewModels/FileIdentity/FileRecordSeed.swift` bookClues — 4 つの表から記録を写す(移行)
2. `CollectionStore.swift` adoptRecord — 行から記録を写す(insertItems・location(for:)・scheduleExistenceRefresh)
3. `CollectionStore.swift` ItemSnapshot・restore — 取り消しの写しが手がかりを持つ(段 9 で記録の側へ)
4. `BookmarkStore.swift` deleteRecording / restore・`ViewModels/DataUndo/DataUndoSteps.swift` followRelocation — 同上
5. `ViewerViewModel.swift` reloadBookmarks — 表示用の写し(保存しない)
6. 行の手がかりを読む補助: CollectionStore の anyBookmarkData・bookmarkDataCandidates・fileNodeIndex、LayoutStore の
   bookmarkDataCandidates・fileNodeIndex、BookmarkStore の bookmarkDataCandidates・fileNodeIndex・bookmarkDataList・anyBookmarkData

## 補助の呼ぶ所

| 補助 | 呼ぶ所 |
|---|---|
| bookmarkDataCandidates | LibraryImportExportService の bookLocatorHints(3 つのストア) |
| fileNodeIndex | LibraryImportExportService の FileNodeIndexes |
| anyBookmarkData | BookSavedDataEraser(BookmarkStore・CollectionStore)、StoredBookLocator(CollectionStore) |
| ~~bookmarkDataList~~ | 消した(3e) |
| ~~CollectionStore.existingURL~~ | 消した(3e。すべて `StoredBookLocator.resolveNow`) |
| backfillFileNodeIdentifier | AppState.open(3 つのストア)、LibraryImportExportService(書き出し 2・読み込み 1) |
| backfillIdentifiers | AppState.open |
| fillLocators / makeLocator | MetadataWorkspace、HomeInspectorMetadataSection、LibraryImportExportService |
| BookExistenceProbe.make | NonBookFolderSweeper |

数: (a) 36・(b) 9・(c) 19・(d) 10・(e) 25・(f) 11 = 110(調査のときの細かい数え方による)。
