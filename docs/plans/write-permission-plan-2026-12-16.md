# 書き込みの可否を窓口の引数で受ける(要求 Q38)

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 窓口の書く口は「記録するか」(`Recording`、`.kept` / `.discarded`)を**必須の引数**で受け、`.discarded` なら何も書かない: 行の窓口 `Records` の `insert`(4 つ)・`update`、同定の記録 `ItemRecords` の `register`(2 つ)・`backfill`、文書の窓口 `DocumentFolder` の `write`・`saveLatest`。書かなかった `insert` は写しに無い id を返す(表が読めなかった回の I17 と同じ ―― 続く `update` は何もしない)。消す・付け替える・まとめて消す・`keep`・移し替えの口は引数を持たず今どおり(依頼者の指示 2026-12-16「共通機能側は引数で受け取り、シークレットなら一律で書き込みを無視」) |
| 2 | 判定は全体で 1 つの関数 `Recording.of(bookID:leavesNoRecord:)`: `leavesNoRecord`(シークレットウインドウ・記録を残さない本。開いた時点の値で今の `skipsPersistence`)か、**書く瞬間に**シークレットフォルダの中(`SecretFolderStore.isSecretAppWide`)なら `.discarded`(決定 A)。値を決めるのは機能: 本の痕跡でない書き込み(コレクションの行・規則と下書きの文書・自動リネーム・フォルダの設定・最後に使ったフォルダ・置き換えの退避・移し替え)は常に `.kept`(依頼者「コレクションは常にシークレットではないと渡す」) |
| 3 | 機能の側で、書かないためだけに置いた判定(書く前の guard と同じ式の書き直し)は消して引数へ置き換える(表 4)。断って知らせる・淡色にする・数を知らせる・無駄な仕事を避けるための判定は残し、同じ判定(`Recording.of` か今の `recordingRule`)を見る。コレクションへの追加を断る判定と、コレクション表紙を作らない判定は残す(表 4「コレクションへの追加と表紙」) |
| 4 | ビューアがメモリの上で切り替える処理(見開き・表示モード・読み方向・補正・回転)は今どおり開いた時点の `skipsPersistence` で動く。書き込みを伴う項目の淡色と「記録されません」の知らせは、表示中の本について `Recording.of` で決め、シークレットフォルダの一覧が変わったら決め直す(表 2 の 2。押せる見た目で黙って何もしない項目を作らない ―― .claude/rules/ui-and-privacy-conventions.md) |
| 5 | 例外なし(依頼者の決定 2026-12-16): 「ブックマーク・レイアウトの編集」ウインドウと保存データの読み込みも、シークレットフォルダの本へは書かない(表 2 の 3・4)。**取り消しの戻し**(ブックマークの削除・履歴の削除の取り消し)は、利用者が消したものを戻す操作として `.kept` を渡し今どおり戻す ―― 例外なしの決定に対する唯一の例外なので、表 1 の合意で決めてもらう |
| 6 | テストはテストのターゲットだけに `.kept` を既定にした口を置き(アプリのコードからは見えない)、既存のテストの呼び出しは書き換えない |
| 7 | 見える振る舞いは表 2 のほかは変えない |
| 8 | 書くたびに判定(シークレットフォルダの照合)がメインで 1 回増えるので、母体の 1 万冊の記録(`BookListsTimingTests` の `corpusRecordingAndLaunchRead`)を前後で測り、コミットメッセージに書く |
| 9 | 永続化の経路を足すときの決まり(.claude/rules/ui-and-privacy-conventions.md の `skipsPersistence` の段落、docs/06-persistence.md:624-626)を「書く口に `Recording` を渡す」へ書き換える。docs/06 の「シークレットフォルダ」の節と MANUAL の「シークレットフォルダ」の節も表 2 に合わせる |
| 10 | コミットは 3 つ(2026-12-16 に依頼者が 4 つから変更。窓口の引数と書く瞬間の判定を分けると、出荷しない仮の `Recording.of` が要るため): 窓口の引数と書く瞬間の判定(表 2 の 1・2)/ 編集ウインドウ(表 2 の 3)/ 読み込み(表 2 の 4)。台帳は CI の材料で作り直す |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(9606911b から --count で数える) | 実績(--count): 行 +203(+596 / −393。2026-12-16 に依頼者が合意)・型の宣言 +1・func +4。見込み(行 +45)を超えた: 実装中の決定(ストアはどの窓から呼ばれたかを知らないので、ストアの書く関数 約 40 にも必須の引数 `recording` を足し、呼ぶ所が `AppState.recording(forBookID:)`・`ViewerViewModel.recording`・`Recording.of` の値を渡す ―― 依頼者の指摘で案 B を退けた)で、ストアの宣言と呼ぶ所の行が増えた(複数行への折り返しを含む)。テストだけの `.kept` を既定にした口はテストのターゲット(数に入らない) | 無し | 無し | 無し |
| 2 | 本を表示している間にそのフォルダをシークレットフォルダに足しても、閉じるまで読書位置・ブックマーク・レイアウト・メタデータ・履歴・最後に開いていた本・キャッシュを記録し、書き込みを伴う項目も押せる(開いた時点の値) | 足した瞬間から記録せず、書き込みを伴う項目(ブックマークの追加・レイアウトの操作・コレクションに登録など)はその時から淡色になり、キー割り当てからは「記録されません」と知らせる(書く瞬間の一覧 ―― 決定 A)。題の「(シークレット)」・外観・メモリの上の切り替えは開いた時点のまま。外した場合は今どおり次に開いたときから記録する | 画面(淡色・知らせ)・保存データ(読書位置・ブックマーク・レイアウト・メタデータ・履歴・最後に開いていた本)・作り直せるデータ(キャッシュ) | ビューアのメニュー・ツールバー・右クリック・サイドパネル、履歴の一覧、起動時の再開 | docs/06-persistence.md:633-635、MANUAL.md:2172-2173 |
| 3 | 「ブックマーク・レイアウトの編集」ウインドウで、シークレットフォルダの本の既存の保存データを編集して保存できる(止めるのはキャッシュだけ) | シークレットフォルダの本(本のパスか解決した場所のどちらかが中にある ―― 今の判定と同じ 2 つ)では追加・変更の操作を淡色にし、「シークレットフォルダの本のため、保存しません。」を出す(インスペクタのメタデータの注意書きと同じ形)。削除の操作は今どおり使える | 画面・保存データ(ブックマーク・レイアウト) | ブックマーク・レイアウトの編集ウインドウ | docs/06-persistence.md:657-659、MANUAL.md:2163-2175 |
| 4 | 保存データの読み込みで、シークレットフォルダの本のブックマーク・レイアウト・メタデータ・読書位置も取り込む(特別扱いしない)。ファイルのシークレットフォルダは、ほかのカテゴリを取り込んだ後で手元の一覧へ足す | ファイルのシークレットフォルダを先に手元の一覧へ足し、その一覧の中の本のブックマーク・レイアウト・メタデータ・読書位置は取り込まず、取り込まなかった冊数を結果に出す(StackNest の本の `stackNestSkippedBooks` と同じ形)。コレクションは今どおり取り込む | 保存データ・画面(読み込みの結果) | 保存データの読み込みの結果のシート | docs/06-persistence.md:659、docs/08-export-and-import.md:372-380、MANUAL.md:1634 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| of | `nonisolated enum Recording: Sendable { case kept, discarded; static func of(bookID: String, leavesNoRecord: Bool) -> Recording }`(Services/Persistence/Recording.swift。`leavesNoRecord` が真か、`SecretFolderStore.isSecretAppWide(path: bookID)` なら `.discarded`) |
| insert | `Records.insert(_ row: R, recording: Recording)`・`insert(_ rows: [R], recording: Recording)`(`UnownedRow`)・`insert(_ row: R, anchors: BookRowAnchors?, recording: Recording)`・`insert(_ rows: [R], anchors: [String: BookRowAnchors?], recording: Recording)`(`OwnedRow`)。`.discarded` は足さず札も付けず、写しに無い id を返す。まとめての口は 1 つの値で全部の行を決める |
| update | `Records.update(_ type: R.Type, id: RecordID, recording: Recording, _ change: (inout R) -> Void)`。`.discarded` は何もしない |
| register | `ItemRecords.register(_ key:anchors:owner:recording:replacesIdentifier:)`・`register(_ entries:owner:recording:replacesIdentifier:)`。`.discarded` は何もせず false |
| backfill | `ItemRecords.backfill(_ key: String, identifier: FileNodeIdentifier, recording: Recording)` |
| write | `DocumentFolder.write(_ data: Data, as name: String, recording: Recording, creatingFolders: Bool = true) throws`(`.discarded` は書かずに戻る) |
| saveLatest | `DocumentFolder.saveLatest(_ name:recording:make:done:)` |
| recording | `AppState.recording(forBookID: String) -> Recording`(窓の値: シークレットウインドウ・表示中の本の `leavesNoRecord`・書く瞬間のシークレットフォルダ。ビューアは `ViewerViewModel.recording`、編集ウインドウは `BookLayoutEditorViewModel.recording` と `canEdit`) |
| setPageLayoutState | `LayoutStore` の書く関数は最後の引数(`acceptCurrentContent` は `book:` の次)に `recording: Recording` を受ける: setCoverCropAnchor・setReadingDirectionOverride・setForcedDisplayMode・setContrastCorrectionEnabled・pinPageOrderIfNeeded・setPageOrderOverride・importSourceLayoutIfNeeded・setCoverPageKey(2 つ)・setExternalCover・setShelfCoverPageKey・setShelfCoverImage(2 つ)・setPageLayoutState・setPageLayoutStates・applyImportedLayout・setPageRotation・acceptCurrentContent。消す・付け替える・直す関数は受けない |
| addBookmark | `BookmarkStore` の addBookmark・addBookmarks・rename(2 つ)・renameBookmarks・resolveKeys(`persists:` を置き換え)が `recording: Recording` を受ける |
| upsert | `BookMetadataStore` の upsert(2 つ)・importSourceMetadata・backfillIdentifiers と `BatchEntry.init` が `recording: Recording` を受ける(`BatchEntry` は本ごとの値) |
| recordInBackground | `RecentFilesStore.recordInBackground(url:recording:)`・`LastActiveBookStore.record(url:records:recording:defaults:)` |
| store | キャッシュの書く関数: `BookPageListCache.store(_:forBookID:recording:)`・`storePageSizes(_:forBookID:fingerprint:recording:)`・`storeSourceProbe(_:forBookID:sourceURL:recording:)`、`ThumbnailDiskCache.store(_:bookKey:pageID:recording:)`、`FileBrowserThumbnailDiskCache.store(_:for:recording:)` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 窓口での止め方 | 窓口は止めない。書く所ごとに guard(シークレットフォルダ 28 か所、`skipsPersistence` の書く前の guard、`isPrivateWindow \|\| leavesNoRecord` の式 8 か所)。窓口で止めない形は要求 Q38 を満たさないので候補にしない。表ごとの宣言では、フォルダを後からシークレットにした本のコレクションの行(並べ替え・移動・取り消し)まで止まる | 書く口が必須の引数で受ける・行の型ごとに痕跡の表を宣言する | 3・4 | 書く口が必須の引数で受ける | 2・3・4 |
| 判定の時点 | ビューア・履歴・最後の本は開いた時点の値(`isInSecretFolder`)、表紙の抽出・カバーの指定・レイアウトの編集・書き出し・キャッシュ・母体は書く瞬間 | 書く瞬間・開いた時点 | 1・1 | 書く瞬間 | 2 |
| 記録を残さない本の式 | `ViewerViewModel.recordingRule` のほかに 8 か所(AppState.swift:1589 と 1633 と 2707、ContentView.swift:1510 と 1515 と 1746、LaunchCoordinator.swift:106、DebugControlPort.swift:370)が `isPrivateWindow \|\| leavesNoRecord` を別々に書く | recordingRule を使う・AppState に性質を足す | 0・0 | recordingRule を使う | 無し |
| コレクションへの追加と表紙 | シークレットフォルダの本はコレクションへ入れず冊数を知らせる(CollectionStore.swift:1146、CollectionAutoFolderScanner.swift:371、AddBooksPanel.swift:264、WelcomeView.swift:285 と 533、HomeBookTransfer.swift:263)。コレクション表紙を作らない・変えさせない(CollectionCoverExtractor.swift:533、CoverOverrideController.swift:478、ShelfCoverImportViewModel)。コレクションの行は常に `.kept` なので、これらは書く口では止まらない | 今の断りと知らせを残す・窓口に任せて判定を消す | 0・2 | 今の断りと知らせを残す | 無し |
| ページ一覧のキャッシュ | `BookLoader.load` が中でシークレットフォルダを判定するのに、呼ぶ側 5 か所(AppState.swift:1526、CoverOverrideController.swift:366 と 429、BookExportViewModel.swift:1061、BookLayoutEditorViewModel.swift:292)も重ねて判定する | BookLoader が判定する・呼ぶ側が判定する | 0・0 | BookLoader が判定する | 無し |
| ページのサムネイルのディスクキャッシュ | `PageLoader` の `usesThumbnailDiskCache` を呼ぶ側が計算する(ビューアは `!skipsPersistence`、書き出しと編集は `!isSecret`) | PageLoader が判定する・呼ぶ側が計算する | 0・0 | PageLoader が判定する | 無し |
| ファイルブラウザの絵のディスクキャッシュ | `FileBrowserThumbnailProvider` が中でシークレットフォルダを、呼ぶ側がシークレットウインドウ(`savesToDisk`)を判定する | 書く口へ判定を渡す・今の 2 段の判定を残す | 0・0 | 書く口へ判定を渡す | 無し |
| 母体のシークレットフォルダの本 | 記録する前に `AppStores.recordCollectionBooks` とスマートライブラリの集め直しが絞り、一覧が変わったら `removeBooks(where:)` で消す。母体はまとめて書くので、書く口の 1 つの値では本ごとに止められない | 今の絞り込みを残して記録するを渡す・行を分けて判定を渡す | 0・0 | 今の絞り込みを残して記録するを渡す | 無し |
| 取り消しの戻し | ブックマークの削除・履歴の削除・コレクションの削除の取り消しは、シークレットフォルダの本でも行を戻す(利用者が消したものを戻す操作で、新しい痕跡ではない) | 記録するを渡す・判定を渡す | 0・1 | 記録するを渡す | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/Recording.swift | of |
| qooViewer/Services/Persistence/Recording.swift | secretFoldersForTesting |
| qooViewer/ViewModels/AppState.swift | recording |
| qooViewer/ViewModels/AppState.swift | init |
| qooViewer/ViewModels/AppState.swift | secretFoldersObserver |
| qooViewer/ViewModels/AppState.swift | temporaryCopies |
| qooViewer/ViewModels/AppState.swift | canAddCurrentBookToCollection |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | canEdit |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | recording |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | secretFoldersObserver |
| qooViewer/ViewModels/ViewerViewModel.swift | recording |
| qooViewer/ViewModels/ViewerViewModel.swift | canRotatePages |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys |
| qooViewer/ViewModels/CoverOverrideController.swift | recording |
| qooViewer/ViewModels/CoverOverrideController.swift | loadBookForCoverName |
| qooViewer/ViewModels/CoverOverrideController.swift | loadBookForCoverPicker |
| qooViewer/ViewModels/LaunchCoordinator.swift | activeRecordableBookAppState |
| qooViewer/Services/LibraryImportExportService.swift | keeps |
| qooViewer/Services/LibraryImportExportService.swift | secretFolderSkippedBookIDs |
| qooViewer/Views/Export/OpenBookExportSheet.swift | canSelectCover |
| qooViewer/Services/PageLoader.swift | diskCacheRecording |
| qooViewer/Services/BookPageListCache.swift | storeSourceProbe |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | failedKeysLimit |
| qooViewer/Services/Identity/ItemRecords.swift | merge |
| qooViewer/Services/Persistence/Documents.swift | run |
| qooViewer/Services/Persistence/Documents.swift | saveLatest |
| qooViewer/Services/Persistence/Documents.swift | write |
| qooViewer/Services/Persistence/Records.swift | add |
| qooViewer/Services/Persistence/Records.swift | apply |
| qooViewer/Services/Persistence/Records.swift | update |
| qooViewer/ViewModels/BookMetadataStore.swift | upsert |
| qooViewer/ViewModels/BookMetadataStore.swift | upsertAllInBatches |
| qooViewer/ViewModels/BookmarkStore.swift | renumberBookmarks |
| qooViewer/ViewModels/LayoutStore.swift | applyImportedLayout |
| qooViewer/ViewModels/LayoutStore.swift | notifyChanged |
| qooViewer/ViewModels/LayoutStore.swift | pinPageOrderIfNeeded |
| qooViewer/ViewModels/LayoutStore.swift | setContrastCorrectionEnabled |
| qooViewer/ViewModels/LayoutStore.swift | setCoverPageKey |
| qooViewer/ViewModels/LayoutStore.swift | setExternalCover |
| qooViewer/ViewModels/LayoutStore.swift | setForcedDisplayMode |
| qooViewer/ViewModels/LayoutStore.swift | setPageLayoutStates |
| qooViewer/ViewModels/LayoutStore.swift | setPageOrderOverride |
| qooViewer/ViewModels/LayoutStore.swift | setReadingDirectionOverride |
| qooViewer/ViewModels/LayoutStore.swift | setShelfCoverImage |
| qooViewer/ViewModels/RecentFilesStore.swift | recordInBackground |
| qooViewer/Views/BookmarkListView.swift | canMoveSelectedPage |
| qooViewer/Views/BookmarkListView.swift | selectableContent |
| qooViewer/Views/ContentView.swift | applyWindowLifecycle |
| qooViewer/Views/ContentView.swift | recordingFor |
| qooViewer/Views/ContentView.swift | sidePanelEditingDialogs |
| qooViewer/Views/ContentView.swift | sidePanelView |
| qooViewer/Views/LibraryImportWindow.swift | importSummaryView |
| qooViewer/Views/ViewerView.swift | applyMenuSyncHandlers |
| qooViewer/Views/ViewerView.swift | applySheets |
| qooViewer/Views/ViewerView.swift | contextMenuContent |
| qooViewer/Views/ViewerView.swift | nothingIsRecordedNotice |
| qooViewer/Views/ViewerView.swift | perform |
| qooViewer/Views/ViewerView.swift | toolbarContent |
| qooViewerTests/Support/RecordsKeptForTesting.swift | テストだけの `.kept` を既定にした口(窓口とストア・キャッシュの書く関数) |
| qooViewerTests/RecordingTests.swift | 判定と窓口の書く口のテスト |
| qooViewerTests/SecretFolderTests.swift | 書く瞬間の判定のテスト 8 つ |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| of・判定の時点 | judgesSecretFolderAtWriteTime(RecordingTests: 記録を残さない本・シークレットフォルダの中・外し・足しの直後) | CI |
| insert・update | discardedRowsAreNotWritten(RecordingTests: `.discarded` の insert で行も札も増えず、返した id の update が何もしない・`.discarded` の update が値を変えない・保存して開き直しても無い) | CI |
| register・backfill | discardedRecordsAreNotWritten(RecordingTests) | CI |
| write・saveLatest | discardedDocumentsAreNotWritten(RecordingTests) | CI |
| recording | noRecordBooksSkipHistoryLastBookAndCollections(AppState の値がシークレットウインドウ・書く瞬間のシークレットフォルダで `.discarded`) | CI |
| setPageLayoutState | folderMadeSecretWhileOpenStopsRecording(ビューアが渡す値で LayoutStore・読書位置が書かれない) | CI |
| addBookmark | layoutEditorRefusesSecretFolderBook(編集ウインドウの値で BookmarkStore が足さない) | CI |
| upsert | importSkipsSecretFolderBooks(メタデータを取り込まない) | CI |
| recordInBackground | noRecordBooksSkipHistoryLastBookAndCollections(履歴・最後に開いていた本の行も記録も無い) | CI |
| store | pageThumbnailsSkipSecretFolderBooks(サムネイルのキャッシュ。ページ一覧は secretFolderBookWritesNothing、ファイルブラウザは browserThumbnailsSkipSecretFolderBooks) | CI |
| 窓口での止め方 | secretFolderBookWritesNothing(SecretFolderTests: ViewerHarness でシークレットフォルダの本を開き、読書位置・ブックマークの追加・ページのレイアウトの設定・メタデータ・項目の記録・ページ一覧のキャッシュのどれも残らない。履歴と最後に開いていた本は noRecordBooksSkipHistoryLastBookAndCollections、サムネイルのキャッシュは pageThumbnailsSkipSecretFolderBooks) | CI |
| 記録を残さない本の式 | noRecordBooksSkipHistoryLastBookAndCollections(SecretFolderTests: シークレットウインドウとシークレットフォルダの本で、AppState の履歴・最後に開いていた本・コレクションに登録の可否が `recordingRule` と一致) | CI |
| コレクションへの追加と表紙 | metadataGenerationRecordsCollectionBooks(既存。断りは今のまま) | CI |
| ページ一覧のキャッシュ | secretFolderBookWritesNothing(BookLoader.load が `cachesPageList: true` でもシークレットフォルダの本のページ一覧を書かない。呼ぶ側は重ねて判定しない) | CI |
| ページのサムネイルのディスクキャッシュ | pageThumbnailsSkipSecretFolderBooks | CI |
| ファイルブラウザの絵のディスクキャッシュ | browserThumbnailsSkipSecretFolderBooks | CI |
| 母体のシークレットフォルダの本 | corpusDropsSecretBooks(既存。絞り込みは今のまま) | CI |
| 取り消しの戻し | undoRestoresSecretFolderData(シークレットフォルダの本のブックマークと履歴を消して取り消すと戻る) | CI |
| 1 | corpusRecordingAndLaunchRead(既存の計時。数は --count) | CI |
| 2 | folderMadeSecretWhileOpenStopsRecording(ViewerHarness で開いた後にフォルダを足し、ビューアの値が `.discarded` に変わって読書位置・ブックマーク・ページのレイアウトが書かれず、回転の可否が偽になる。AppState の値と淡色(コレクションに登録の可否)は noRecordBooksSkipHistoryLastBookAndCollections が書く瞬間の一覧で確かめる)。淡色の見た目は実機(使い捨てボリュームの合成名の本で 1 回撮る。GUI の表示のため。ロック解除が要るときだけ声をかける) | CI・実機 |
| 3 | layoutEditorRefusesSecretFolderBook(編集のビューモデルが、本のパスか解決した場所がシークレットフォルダの中なら書かず、編集の可否が偽で削除は使える)。淡色と注意書きの見た目は実機(2 と同じ回) | CI・実機 |
| 4 | importSkipsSecretFolderBooks(ファイルのシークレットフォルダを先に足し、その中の本の 4 つのカテゴリを取り込まず冊数を返し、コレクションは取り込む) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | スマートライブラリの一覧の文書(`catalog.json`)からシークレットフォルダの本を除く絞り込み | 1 つの文書に多数の本が入り、書く口の引数は文書ごと。本ごとの絞り込みは一覧の中身の話で窓口では止められない(SmartLibraryCatalog.swift:385-389) |
| 範囲外 | テストのホストで実際の保存データへ書かないためのガード(`CollectionCoverExtractor` の 2 つ・`Documents.fileOperations` など) | 記録を残さない本とは別の条件(テストの隔離)。`AppStoresDependencies` の差し替えで届かない通知の経路だけを塞いでいる(CollectionCoverExtractor.swift:338・819) |
| 根拠を求められた判断 | 表示中にシークレットフォルダから外した本は、次に開くまで記録しない(開いた時点の `skipsPersistence` が書く前に止める) | 表 1 の 4 でメモリの上の切り替えを開いた時点の値のままにするため。外す向きは何も残さない側で、利用者の保存データを失わない |
| 根拠を求められた判断 | `Recording.of` は本のパス(bookID)だけを見る。開く経路(`request.urls` も見る ―― AppState.swift:1576-1577)と編集ウインドウ(解決した場所も見る ―― BookLayoutEditorViewModel.swift:292)は、今の 2 つの材料をそれぞれ `Recording.of` に通して判定する | 窓口の行の鍵は bookID なので、窓口へ渡す値は bookID で決まる。2 つの材料を見る所は今と同じ範囲を断る |
| 根拠を求められた判断 | `registersMetadata` の `!isStackNestReference` は、ビューアが渡す `skipsPersistence` と重なるが残す | 既存のテスト(StackNestOpeningTests の `libraryActionsAreDisabled`)が `skipsPersistence: false` で StackNest の本を断ることを確かめており、消すと既存の期待値が変わる |
| 根拠を求められた判断 | コレクションへの追加の断り(`CollectionStore.makePendingItems` ほか)に新しいテストを足さない | 断りは今のまま(表 4)。アプリの一覧(共有の状態)を直に読むのでテストから一覧を渡せず、`Recording.$secretFoldersForTesting` も通らない。書く口は常に `.kept` |
| 根拠を求められた判断 | 編集ウインドウの行のレイアウトのメニューは、「レイアウトなし」(その行の削除)も含めて淡色にする | メニュー 1 つの中で項目ごとに淡色にする作りが無い(PageLayoutStateMenuButton)。消すことは「一括操作…」の削除 3 つとブックマークのゴミ箱で今どおりできる |
| 根拠を求められた判断 | リソースモニタで題を出さない判定(編集ウインドウ・書き出しのカバー列)は、`Recording` ではなくシークレットフォルダの一覧を直に見る | 書き込みではない(画面の表示)。今の 2 つの材料のまま |
| 根拠を求められた判断 | 窓口とストアのテストは、シークレットフォルダの一覧を `Recording.$secretFoldersForTesting`(タスクの値)で渡す | アプリの一覧は共有の状態で、テストは触れない(`UserFeedback.$recorder`・`SheetScripting.$responder` と同じ形)。一覧の変化の知らせで淡色を決め直す経路(`AppState` の購読)はアプリの一覧の知らせだけを聞くので、実機で確かめる(表 6 の 2) |
| 根拠を求められた判断 | 前後の計測は `corpusRecordingAndLaunchRead`(合意した計測)に加えて `coverRedoRemembering` と `historyRecording` も測った | 母体の記録は常に `.kept` を渡すので、書くたびの判定(`Recording.of`)を通らない。1 冊ごとに `Recording.of` を通るのは OFF の間に変わった本の記録と履歴 |
