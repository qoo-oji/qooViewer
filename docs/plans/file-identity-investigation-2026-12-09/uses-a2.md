# A2: 同定まわりの記号の使う所(コンパイラで洗い出し)

証拠の種類: **A2**(docs/development-flow.md §4)。基準のコミット ee5797ab、試作の作業ツリー `.claude/worktrees/identity-a2`(detached)。パスはリポジトリのルートからの相対。

## 方法

- ビルドのコマンド(作業ツリーで、全回・全反復で同じ): `xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' -derivedDataPath <scratchpad>/dd-a2 build-for-testing`。改名する前の基準のビルドは成功した(`scratchpad/build-baseline.log`)。
- 1 回ごとに、宣言だけを `<名前>_A2X`(同じ名前が複数の型にあるものは `<名前>_A2X_<型>`)に改名 → ビルド → エラーを記号に割り当て、その位置の字句を新しい名前に書き換え → 再ビルド、を **ビルドが通るまで**(`** TEST BUILD SUCCEEDED **`、rc=0)繰り返した。回と回の間は `git -C <作業ツリー> checkout -- .` で戻した。
- xcodebuild は最初のエラーでほかのファイルのコンパイルを打ち切る。だから 1 回のビルドのエラーは全部ではなく、反復が要る。アプリが通るまでテストのターゲット(qooViewerTests)はコンパイルされない。**通るまで続けたので、各記号を名前で参照している所はアプリ・テストとも全部**(残っていればビルドが通らない)。
- 「too many errors」の打ち切り: 全回・全反復で 0(下の各回の表)。
- 「反復 N 回」はビルドの回数。手で直してから続きを走らせると反復の番号(build-N.log の N)が飛ぶが、番号が抜けているだけでビルドは抜けていない。
- 照合: 各回の最後に、作業ツリーの差分の `_A2X` の字句の数が「宣言 + 記録した使う所(手で直した所を含む)」と、記号ごとに一致することを確かめた(全 7 回で一致)。
- 割り当て: エラー文の引用符の中の名前で記号を決めた。同じ名前の記号が複数あるときは、エラー文の型名(`value of type 'X' has no member …`)で、型名の出ない `cannot find '…' in scope` は宣言のあるファイルで決めた。名前を引用しない連鎖のエラー(型を失った式の推論失敗など)は割り当てず、元の参照を直した次の反復で消えた。メンバーごとの初期化子の引数ラベル(`incorrect argument label … expected '…_A2X…'`)は、呼び出しの中のラベルを書き換えて数えた(結果の iterations に `argument label fixed` と残る)。
- 数え方: 使う所の数 = 行の数。同じ行に 2 回以上あるものは行の後ろに ×N。宣言の行そのものは数えない。
- 限界: 名前を書いている所だけが出る。型名を書かずに値として受け渡すだけの所は型の回には出ない(メンバーの回で、そのメンバーに触る所として出る)。文字列リテラル・コメントの中の名前はコンパイラの対象外。プロトコルの要件を満たすメンバーがあれば、プロトコル経由の呼び出しは出ない(今回、改名したメンバーで適合のエラーは出なかった)。

## まとめ

| 記号 | 宣言 | アプリ | テスト |
|---|---|---|---|
| BookLocation | qooViewer/Services/BookLocationResolver.swift:12 | 18 | 0 |
| BookLocationResolver | qooViewer/Services/BookLocationResolver.swift:42 | 23 | 23 |
| BookRelocationPlan | qooViewer/Services/BookRelocation.swift:20 | 19 | 7 |
| PageKeyRelocation | qooViewer/Services/BookRelocation.swift:126 | 18 | 12 |
| BookRelocationNotice | qooViewer/Services/BookRelocation.swift:187 | 16 | 9 |
| BookSourceFacts | qooViewer/Services/BookSourceFacts.swift:20 | 13 | 1 |
| BookRowAnchors | qooViewer/Services/BookSourceFacts.swift:74 | 29 | 1 |
| BookmarkResolution | qooViewer/Services/BookmarkResolution.swift:24 | 29 | 2 |
| ContentFingerprint | qooViewer/Services/ContentFingerprint.swift:13 | 11 | 29 |
| DirectoryProbe | qooViewer/Services/FileBrowser/DirectoryProbe.swift:14 | 39 | 19 |
| FileNodeIdentifier | qooViewer/Services/FileNodeIdentifier.swift:41 | 85 | 46 |
| FileIdentity | qooViewer/Services/FileOperations/FileOperationTypes.swift:165 | 40 | 5 |
| FileSystemChange | qooViewer/Services/FileOperations/FileSystemChange.swift:16 | 79 | 80 |
| FileSystemChangeCenter | qooViewer/Services/FileOperations/FileSystemChange.swift:241 | 11 | 11 |
| MountTable | qooViewer/Services/FileOperations/MountTable.swift:20 | 276 | 61 |
| LastBookPresence | qooViewer/Services/LastBookPresence.swift:15 | 4 | 7 |
| NetworkVolumeReading | qooViewer/Services/NetworkVolumeReading.swift:18 | 6 | 28 |
| StoredBookLocator | qooViewer/Services/StoredBookLocator.swift:18 | 23 | 7 |
| BookRecordRelocator | qooViewer/ViewModels/BookRecordRelocator.swift:10 | 6 | 8 |
| BookExistenceProbe | qooViewer/ViewModels/BookSavedDataEraser.swift:8 | 15 | 11 |
| CollectionStore.AutoFolder | qooViewer/ViewModels/CollectionStore.swift:1350 | 13 | 8 |
| CollectionStore.SyncFolderStatus | qooViewer/ViewModels/CollectionStore.swift:1882 | 4 | 0 |
| ExternalMoveSweeper | qooViewer/ViewModels/ExternalMoveSweeper.swift:21 | 4 | 5 |
| FolderSettingBookmarks | qooViewer/ViewModels/FolderSettingBookmarks.swift:15 | 2 | 3 |
| NonBookFolderSweeper | qooViewer/ViewModels/NonBookFolderSweeper.swift:19 | 1 | 4 |
| AutoRenameTargetProbe | qooViewer/Services/AutoRename/AutoRenameScanning.swift:18 | 2 | 0 |
| CollectionItemOpenProbe | qooViewer/Views/Welcome/CollectionItemOpening.swift:19 | 10 | 0 |
| BookLocationResolver.isInTrash | qooViewer/Services/BookLocationResolver.swift:119 | 13 | 3 |
| BookLocationResolver.outsideTrash | qooViewer/Services/BookLocationResolver.swift:126 | 2 | 2 |
| FileOperationService.comparisonKey | qooViewer/Services/FileOperations/FileOperationService.swift:1542 | 10 | 1 |
| AutoRename.canonicalPath (both overloads) | qooViewer/Models/AutoRename.swift:225 | 25 | 22 |
| FolderAccessStore.isAncestor | qooViewer/ViewModels/FolderAccessStore.swift:316 | 2 | 0 |
| CollectionStore.syncFolderStatus | qooViewer/ViewModels/CollectionStore.swift:1896 | 1 | 2 |
| CollectionStore.relocateFoundLocations | qooViewer/ViewModels/CollectionStore.swift:1433 | 1 | 0 |
| BookCollection.autoFolderVolume | qooViewer/Models/BookCollection.swift:68 | 7 | 6 |
| CollectionStore.AutoFolder.canonical | qooViewer/ViewModels/CollectionStore.swift:1365 | 2 | 8 |
| MangaBook.sourceFacts | qooViewer/Models/MangaBook.swift:177 | 11 | 2 |
| CollectionStore.location(for:) | qooViewer/ViewModels/CollectionStore.swift:1651 | 0 | 1 |
| BookMetadataStore.reconcileBookIDIfMoved | qooViewer/ViewModels/BookMetadataStore.swift:529 | 1 | 3 |
| BookmarkStore.reconcileBookIDIfMoved | qooViewer/ViewModels/BookmarkStore.swift:330 | 1 | 1 |
| CollectionStore.reconcileBookIDIfMoved | qooViewer/ViewModels/CollectionStore.swift:1532 | 1 | 6 |
| LayoutStore.reconcileBookIDIfMoved | qooViewer/ViewModels/LayoutStore.swift:206 | 1 | 2 |
| BookmarkStore.backfillFileNodeIdentifier | qooViewer/ViewModels/BookmarkStore.swift:444 | 3 | 0 |
| CollectionStore.backfillFileNodeIdentifier | qooViewer/ViewModels/CollectionStore.swift:1587 | 2 | 1 |
| LayoutStore.backfillFileNodeIdentifier | qooViewer/ViewModels/LayoutStore.swift:407 | 2 | 0 |
| BookMetadataStore.applyBookRelocation | qooViewer/ViewModels/BookMetadataStore.swift:566 | 2 | 4 |
| BookmarkStore.applyBookRelocation | qooViewer/ViewModels/BookmarkStore.swift:385 | 2 | 0 |
| CollectionStore.applyBookRelocation | qooViewer/ViewModels/CollectionStore.swift:1558 | 2 | 0 |
| LayoutStore.applyBookRelocation | qooViewer/ViewModels/LayoutStore.swift:333 | 2 | 1 |
| BookLayoutSettings.bookID | qooViewer/Models/BookLayoutSettings.swift:24 | 16 | 3 |
| BookMetadata.bookID | qooViewer/Models/BookMetadata.swift:30 | 14 | 1 |
| BookReadingState.bookID | qooViewer/Models/BookReadingState.swift:20 | 23 | 15 |
| Bookmark.bookID | qooViewer/Models/Bookmark.swift:18 | 18 | 2 |
| CollectionItem.bookID | qooViewer/Models/CollectionItem.swift:34 | 71 | 57 |
| PageLayoutOverride.bookID | qooViewer/Models/PageLayoutOverride.swift:36 | 5 | 1 |
| PageRotationOverride.bookID | qooViewer/Models/PageRotationOverride.swift:21 | 4 | 0 |
| BookLayoutSettings.bookmarkData | qooViewer/Models/BookLayoutSettings.swift:82 | 11 | 2 |
| BookMetadata.bookmarkData | qooViewer/Models/BookMetadata.swift:101 | 13 | 2 |
| Bookmark.bookmarkData | qooViewer/Models/Bookmark.swift:45 | 9 | 1 |
| CollectionItem.bookmarkData | qooViewer/Models/CollectionItem.swift:36 | 17 | 0 |
| BookLayoutSettings.fileNodeIdentifier (computed) | qooViewer/Models/BookLayoutSettings.swift:188 | 7 | 2 |
| BookMetadata.fileNodeIdentifier (computed) | qooViewer/Models/BookMetadata.swift:182 | 7 | 2 |
| Bookmark.fileNodeIdentifier (computed) | qooViewer/Models/Bookmark.swift:117 | 6 | 2 |
| CollectionItem.fileNodeIdentifier (computed) | qooViewer/Models/CollectionItem.swift:96 | 10 | 1 |
| BookLayoutSettings.inodeNumber | qooViewer/Models/BookLayoutSettings.swift:170 | 5 | 0 |
| BookLayoutSettings.volumeDeviceNumber | qooViewer/Models/BookLayoutSettings.swift:171 | 5 | 0 |
| BookLayoutSettings.volumeUUID | qooViewer/Models/BookLayoutSettings.swift:177 | 4 | 0 |
| BookMetadata.inodeNumber | qooViewer/Models/BookMetadata.swift:109 | 8 | 0 |
| BookMetadata.volumeDeviceNumber | qooViewer/Models/BookMetadata.swift:110 | 8 | 0 |
| BookMetadata.volumeUUID | qooViewer/Models/BookMetadata.swift:116 | 7 | 0 |
| Bookmark.inodeNumber | qooViewer/Models/Bookmark.swift:87 | 7 | 0 |
| Bookmark.volumeDeviceNumber | qooViewer/Models/Bookmark.swift:88 | 7 | 0 |
| Bookmark.volumeUUID | qooViewer/Models/Bookmark.swift:94 | 6 | 0 |
| CollectionItem.inodeNumber | qooViewer/Models/CollectionItem.swift:64 | 5 | 0 |
| CollectionItem.volumeDeviceNumber | qooViewer/Models/CollectionItem.swift:65 | 5 | 5 |
| CollectionItem.volumeUUID | qooViewer/Models/CollectionItem.swift:71 | 7 | 4 |
| Bookmark.Snapshot.bookmarkData | qooViewer/Models/Bookmark.swift:156 | 3 | 0 |
| BookRelocationPlan.Locator.bookmarkData | qooViewer/Services/BookRelocation.swift:24 | 5 | 0 |
| BookSourceFacts.bookmarkData | qooViewer/Services/BookSourceFacts.swift:30 | 2 | 1 |
| BookRowAnchors.bookmarkData | qooViewer/Services/BookSourceFacts.swift:76 | 7 | 1 |
| CollectionStore.PendingItem.bookmarkData | qooViewer/ViewModels/CollectionStore.swift:1011 | 3 | 1 |
| CollectionStore.ItemSnapshot.bookmarkData | qooViewer/ViewModels/CollectionStore.swift:2310 | 2 | 0 |
| FolderAccessStore.Grant.bookmarkData | qooViewer/ViewModels/FolderAccessStore.swift:81 | 5 | 0 |
| BookSourceFacts.fileNodeIdentifier | qooViewer/Services/BookSourceFacts.swift:22 | 6 | 2 |
| BookRowAnchors.fileNodeIdentifier | qooViewer/Services/BookSourceFacts.swift:75 | 7 | 1 |
| CollectionStore.ItemSnapshot.fileNodeIdentifier | qooViewer/ViewModels/CollectionStore.swift:2319 | 4 | 0 |

## 第 1 回: 型

- 反復 54 回、最後: `iter 54: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 0。引数ラベルを直した所: 0。
- 型 27 個は名前がすべて別なので、1 回にまとめた。
- 各反復の記録とログ: `scratchpad/a2rounds/r1-types/`(result.json の iterations、build-N.log、final.diff)

### BookLocation

宣言: `qooViewer/Services/BookLocationResolver.swift:12`。使う所: **アプリ 18 行、テスト 0 行**。

アプリ:

- qooViewer/Services/BookLocationResolver.swift:80
- qooViewer/Services/CollectionCoverExtractor.swift:468
- qooViewer/ViewModels/CollectionStore.swift:37
- qooViewer/ViewModels/CollectionStore.swift:1644
- qooViewer/ViewModels/CollectionStore.swift:1651
- qooViewer/ViewModels/CollectionStore.swift:1719
- qooViewer/ViewModels/CollectionStore.swift:1732
- qooViewer/ViewModels/CollectionStore.swift:1817
- qooViewer/ViewModels/CollectionStore.swift:1836
- qooViewer/ViewModels/CollectionStore.swift:2240
- qooViewer/ViewModels/CollectionStore.swift:2363
- qooViewer/ViewModels/CollectionStore.swift:2372
- qooViewer/ViewModels/CollectionStore.swift:2373
- qooViewer/ViewModels/CollectionStore.swift:2383
- qooViewer/Views/Welcome/CollectionDetailView.swift:117
- qooViewer/Views/Welcome/CollectionItemOpening.swift:43
- qooViewer/Views/Welcome/CollectionItemOpening.swift:67
- qooViewer/Views/Welcome/CollectionItemOpening.swift:106

テスト:

- (なし)

### BookLocationResolver

宣言: `qooViewer/Services/BookLocationResolver.swift:42`。使う所: **アプリ 23 行、テスト 23 行**。

アプリ:

- qooViewer/Services/StoredBookLocator.swift:53
- qooViewer/Services/StoredBookLocator.swift:59
- qooViewer/ViewModels/AppState.swift:1639
- qooViewer/ViewModels/BookSavedDataEraser.swift:90
- qooViewer/ViewModels/BookSavedDataEraser.swift:114
- qooViewer/ViewModels/CollectionStore.swift:1628
- qooViewer/ViewModels/CollectionStore.swift:1652
- qooViewer/ViewModels/CollectionStore.swift:1653
- qooViewer/ViewModels/CollectionStore.swift:1657
- qooViewer/ViewModels/CollectionStore.swift:1689
- qooViewer/ViewModels/CollectionStore.swift:1731
- qooViewer/ViewModels/CollectionStore.swift:1738
- qooViewer/ViewModels/CollectionStore.swift:1742
- qooViewer/ViewModels/CollectionStore.swift:1915
- qooViewer/ViewModels/FolderSettingBookmarks.swift:59
- qooViewer/ViewModels/LastActiveBookStore.swift:105
- qooViewer/ViewModels/RecentFilesStore.swift:320
- qooViewer/ViewModels/RecentFilesStore.swift:745
- qooViewer/Views/Welcome/CollectionItemOpening.swift:68
- qooViewer/Views/Welcome/CollectionItemOpening.swift:69
- qooViewer/Views/Welcome/CollectionItemOpening.swift:73
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:342
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:290

テスト:

- qooViewerTests/AppStateOpenTests.swift:366
- qooViewerTests/AppStateOpenTests.swift:367
- qooViewerTests/BookLocationTests.swift:13
- qooViewerTests/BookLocationTests.swift:18
- qooViewerTests/BookLocationTests.swift:24
- qooViewerTests/BookLocationTests.swift:32
- qooViewerTests/BookLocationTests.swift:47
- qooViewerTests/BookLocationTests.swift:59
- qooViewerTests/BookLocationTests.swift:73
- qooViewerTests/BookLocationTests.swift:74
- qooViewerTests/BookLocationTests.swift:75
- qooViewerTests/BookLocationTests.swift:76
- qooViewerTests/BookLocationTests.swift:79
- qooViewerTests/BookLocationTests.swift:92
- qooViewerTests/BookLocationTests.swift:100
- qooViewerTests/BookLocationTests.swift:104
- qooViewerTests/BookLocationTests.swift:113
- qooViewerTests/BookLocationTests.swift:117
- qooViewerTests/BookLocationTests.swift:131
- qooViewerTests/BookLocationTests.swift:134
- qooViewerTests/BookLocationTests.swift:137
- qooViewerTests/BookLocationTests.swift:142
- qooViewerTests/BookLocationTests.swift:155

### BookRelocationPlan

宣言: `qooViewer/Services/BookRelocation.swift:20`。使う所: **アプリ 19 行、テスト 7 行**。

アプリ:

- qooViewer/Services/BookRelocation.swift:74
- qooViewer/Services/BookRelocation.swift:96
- qooViewer/Services/BookRelocation.swift:101 ×2
- qooViewer/Services/BookRelocation.swift:102
- qooViewer/ViewModels/AppState.swift:1660
- qooViewer/ViewModels/BookMetadataStore.swift:566
- qooViewer/ViewModels/BookRecordRelocator.swift:91
- qooViewer/ViewModels/BookRecordRelocator.swift:94
- qooViewer/ViewModels/BookRecordRelocator.swift:133
- qooViewer/ViewModels/BookRecordRelocator.swift:145
- qooViewer/ViewModels/BookmarkStore.swift:385
- qooViewer/ViewModels/BookmarkStore.swift:412 ×2
- qooViewer/ViewModels/CollectionStore.swift:1558
- qooViewer/ViewModels/CollectionStore.swift:1567
- qooViewer/ViewModels/CollectionStore.swift:1568
- qooViewer/ViewModels/CoverOverrideController.swift:185
- qooViewer/ViewModels/LayoutStore.swift:333
- qooViewer/ViewModels/LayoutStore.swift:380 ×2
- qooViewer/ViewModels/ViewerViewModel.swift:2076

テスト:

- qooViewerTests/ExternalMoveTests.swift:99
- qooViewerTests/ExternalMoveTests.swift:120
- qooViewerTests/ExternalMoveTests.swift:207
- qooViewerTests/ExternalMoveTests.swift:208
- qooViewerTests/MetadataWorkspaceTests.swift:518
- qooViewerTests/MetadataWorkspaceTests.swift:547
- qooViewerTests/PageRotationTests.swift:54

### PageKeyRelocation

宣言: `qooViewer/Services/BookRelocation.swift:126`。使う所: **アプリ 18 行、テスト 12 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:167
- qooViewer/Services/LibraryImportExportService.swift:909
- qooViewer/Services/LibraryImportExportService.swift:1376
- qooViewer/Services/LibraryImportExportService.swift:1447
- qooViewer/ViewModels/BookRecordRelocator.swift:151
- qooViewer/ViewModels/BookmarkStore.swift:345
- qooViewer/ViewModels/BookmarkStore.swift:368
- qooViewer/ViewModels/BookmarkStore.swift:395
- qooViewer/ViewModels/LayoutStore.swift:227
- qooViewer/ViewModels/LayoutStore.swift:234
- qooViewer/ViewModels/LayoutStore.swift:262
- qooViewer/ViewModels/LayoutStore.swift:265
- qooViewer/ViewModels/LayoutStore.swift:268
- qooViewer/ViewModels/LayoutStore.swift:300
- qooViewer/ViewModels/LayoutStore.swift:357
- qooViewer/ViewModels/LayoutStore.swift:362
- qooViewer/Views/BulkRenameBookmarksSheet.swift:111
- qooViewer/Views/BulkRenameBookmarksSheet.swift:473

テスト:

- qooViewerTests/LibraryImportTests.swift:102
- qooViewerTests/LibraryImportTests.swift:104
- qooViewerTests/PageKeyRelocationTests.swift:17
- qooViewerTests/PageKeyRelocationTests.swift:18
- qooViewerTests/PageKeyRelocationTests.swift:19
- qooViewerTests/PageKeyRelocationTests.swift:20
- qooViewerTests/PageKeyRelocationTests.swift:21
- qooViewerTests/PageKeyRelocationTests.swift:22
- qooViewerTests/PageKeyRelocationTests.swift:30
- qooViewerTests/PageKeyRelocationTests.swift:37
- qooViewerTests/PageKeyRelocationTests.swift:41
- qooViewerTests/PageKeyRelocationTests.swift:45

### BookRelocationNotice

宣言: `qooViewer/Services/BookRelocation.swift:187`。使う所: **アプリ 16 行、テスト 9 行**。

アプリ:

- qooViewer/Services/BookRelocation.swift:203
- qooViewer/Services/BookRelocation.swift:244
- qooViewer/Services/BookRelocation.swift:262
- qooViewer/ViewModels/AppState.swift:1678
- qooViewer/ViewModels/BookExportViewModel.swift:350
- qooViewer/ViewModels/BookExportViewModel.swift:366
- qooViewer/ViewModels/BookExportViewModel.swift:396
- qooViewer/ViewModels/BookRecordRelocator.swift:60
- qooViewer/ViewModels/CoverOverrideController.swift:195
- qooViewer/ViewModels/DataUndo/DataUndoSteps.swift:23
- qooViewer/ViewModels/DataUndo/DataUndoSteps.swift:32
- qooViewer/Views/BookmarkListView.swift:1008
- qooViewer/Views/BulkRenameBookmarksSheet.swift:108
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:383
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:629
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:192

テスト:

- qooViewerTests/BookExportViewModelTests.swift:501
- qooViewerTests/BookRecordRelocatorTests.swift:180
- qooViewerTests/BookRecordRelocatorTests.swift:183
- qooViewerTests/BookRecordRelocatorTests.swift:185
- qooViewerTests/BookRecordRelocatorTests.swift:232
- qooViewerTests/BookRecordRelocatorTests.swift:240
- qooViewerTests/DataUndoTests.swift:434
- qooViewerTests/MetadataWorkspaceTests.swift:520
- qooViewerTests/MetadataWorkspaceTests.swift:549

### BookSourceFacts

宣言: `qooViewer/Services/BookSourceFacts.swift:20`。使う所: **アプリ 13 行、テスト 1 行**。

アプリ:

- qooViewer/Models/MangaBook.swift:177
- qooViewer/Services/BookSourceFacts.swift:36
- qooViewer/Services/BookSourceFacts.swift:38
- qooViewer/Services/BookSourceFacts.swift:48
- qooViewer/Services/BookSourceFacts.swift:83
- qooViewer/Services/BookSourceFacts.swift:98
- qooViewer/Services/BookSourceFacts.swift:99
- qooViewer/Services/BookSourceFacts.swift:105
- qooViewer/Services/ContentFingerprint.swift:49
- qooViewer/Services/LibraryImportExportService.swift:358
- qooViewer/ViewModels/AppState.swift:1586
- qooViewer/ViewModels/BookLayoutEditorViewModel.swift:300
- qooViewer/ViewModels/CoverOverrideController.swift:393

テスト:

- qooViewerTests/BookSourceFactsTests.swift:18

### BookRowAnchors

宣言: `qooViewer/Services/BookSourceFacts.swift:74`。使う所: **アプリ 29 行、テスト 1 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:79
- qooViewer/Services/BookSourceFacts.swift:82
- qooViewer/Services/BookSourceFacts.swift:87
- qooViewer/Services/BookSourceFacts.swift:110
- qooViewer/Services/BookSourceFacts.swift:111
- qooViewer/ViewModels/BookMetadataStore.swift:119
- qooViewer/ViewModels/BookMetadataStore.swift:148
- qooViewer/ViewModels/BookMetadataStore.swift:279
- qooViewer/ViewModels/BookMetadataStore.swift:289
- qooViewer/ViewModels/BookMetadataStore.swift:310
- qooViewer/ViewModels/BookMetadataStore.swift:375
- qooViewer/ViewModels/BookMetadataStore.swift:613
- qooViewer/ViewModels/CoverOverrideController.swift:630
- qooViewer/ViewModels/CoverOverrideController.swift:640
- qooViewer/ViewModels/CoverOverrideController.swift:642
- qooViewer/ViewModels/LayoutStore.swift:510
- qooViewer/ViewModels/LayoutStore.swift:529
- qooViewer/ViewModels/LayoutStore.swift:711
- qooViewer/ViewModels/LayoutStore.swift:734
- qooViewer/ViewModels/LayoutStore.swift:812
- qooViewer/ViewModels/LayoutStore.swift:830
- qooViewer/ViewModels/LayoutStore.swift:853
- qooViewer/ViewModels/MetadataGenerator.swift:154
- qooViewer/ViewModels/MetadataGenerator.swift:194
- qooViewer/ViewModels/MetadataGenerator.swift:203
- qooViewer/ViewModels/MetadataGenerator.swift:211
- qooViewer/ViewModels/ShelfCoverImportViewModel.swift:331
- qooViewer/ViewModels/ShelfCoverImportViewModel.swift:338
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:669

テスト:

- qooViewerTests/BookSourceFactsTests.swift:74

### BookmarkResolution

宣言: `qooViewer/Services/BookmarkResolution.swift:24`。使う所: **アプリ 29 行、テスト 2 行**。

アプリ:

- qooViewer/Services/BookLocationResolver.swift:88
- qooViewer/Services/BookURLResolver.swift:46
- qooViewer/Services/LastUsedFolderMemory.swift:43
- qooViewer/Services/LibraryImportExportService.swift:253
- qooViewer/Services/LibraryImportExportService.swift:1054
- qooViewer/Services/StoredBookLocator.swift:49
- qooViewer/Services/StoredBookLocator.swift:51
- qooViewer/Services/StoredBookLocator.swift:74
- qooViewer/Services/StoredBookLocator.swift:82
- qooViewer/ViewModels/BookSavedDataEraser.swift:54
- qooViewer/ViewModels/BookSavedDataEraser.swift:85
- qooViewer/ViewModels/BookSavedDataEraser.swift:110
- qooViewer/ViewModels/BookSavedDataEraser.swift:126
- qooViewer/ViewModels/CollectionStore.swift:1618
- qooViewer/ViewModels/CollectionStore.swift:1625
- qooViewer/ViewModels/CollectionStore.swift:1628
- qooViewer/ViewModels/CollectionStore.swift:1742
- qooViewer/ViewModels/CollectionStore.swift:1913
- qooViewer/ViewModels/FolderAccessStore.swift:241
- qooViewer/ViewModels/FolderAccessStore.swift:397
- qooViewer/ViewModels/FolderAccessStore.swift:439
- qooViewer/ViewModels/FolderSettingBookmarks.swift:58
- qooViewer/ViewModels/LastActiveBookStore.swift:103
- qooViewer/ViewModels/LayoutStore.swift:181
- qooViewer/ViewModels/LayoutStore.swift:184
- qooViewer/ViewModels/LayoutStore.swift:1005
- qooViewer/ViewModels/RecentFilesStore.swift:770
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:342
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:289

テスト:

- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:88
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:92

### ContentFingerprint

宣言: `qooViewer/Services/ContentFingerprint.swift:13`。使う所: **アプリ 11 行、テスト 29 行**。

アプリ:

- qooViewer/ViewModels/LayoutStore.swift:482
- qooViewer/ViewModels/LayoutStore.swift:1284
- qooViewer/ViewModels/LayoutStore.swift:1287
- qooViewer/ViewModels/LayoutStore.swift:1288
- qooViewer/ViewModels/LayoutStore.swift:1293
- qooViewer/ViewModels/LayoutStore.swift:1302
- qooViewer/ViewModels/LayoutStore.swift:1304
- qooViewer/ViewModels/ViewerViewModel.swift:210
- qooViewer/ViewModels/ViewerViewModel.swift:503
- qooViewer/ViewModels/ViewerViewModel.swift:665
- qooViewer/ViewModels/ViewerViewModel.swift:677

テスト:

- qooViewerTests/BookSourceFactsTests.swift:63
- qooViewerTests/ContentFingerprintTests.swift:17
- qooViewerTests/ContentFingerprintTests.swift:19
- qooViewerTests/ContentFingerprintTests.swift:23
- qooViewerTests/ContentFingerprintTests.swift:25
- qooViewerTests/ContentFingerprintTests.swift:32
- qooViewerTests/ContentFingerprintTests.swift:37
- qooViewerTests/ContentFingerprintTests.swift:38
- qooViewerTests/ContentFingerprintTests.swift:40
- qooViewerTests/ContentFingerprintTests.swift:45
- qooViewerTests/ContentFingerprintTests.swift:47
- qooViewerTests/ContentFingerprintTests.swift:55
- qooViewerTests/ContentFingerprintTests.swift:56
- qooViewerTests/ContentFingerprintTests.swift:58
- qooViewerTests/ContentFingerprintTests.swift:60
- qooViewerTests/ContentFingerprintTests.swift:67
- qooViewerTests/ContentFingerprintTests.swift:69
- qooViewerTests/ContentFingerprintTests.swift:83
- qooViewerTests/ContentFingerprintTests.swift:96
- qooViewerTests/ContentFingerprintTests.swift:99
- qooViewerTests/ContentFingerprintTests.swift:102
- qooViewerTests/ContentFingerprintTests.swift:105
- qooViewerTests/ContentFingerprintTests.swift:113
- qooViewerTests/ContentFingerprintTests.swift:126
- qooViewerTests/ContentFingerprintTests.swift:127
- qooViewerTests/ContentFingerprintTests.swift:129
- qooViewerTests/ContentFingerprintTests.swift:132
- qooViewerTests/ReadingStateReplacementTests.swift:220
- qooViewerTests/ReadingStateReplacementTests.swift:233

### DirectoryProbe

宣言: `qooViewer/Services/FileBrowser/DirectoryProbe.swift:14`。使う所: **アプリ 39 行、テスト 19 行**。

アプリ:

- qooViewer/Services/DirectoryBrowser.swift:157
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:75
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:76
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:87
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:88
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:94
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:104
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:105
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:124
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:125
- qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift:62
- qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift:63
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:192
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:193
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:282
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:283
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:295
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:60
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:228
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:236
- qooViewer/Services/ShelfFolderResolver.swift:125
- qooViewer/Services/ShelfFolderResolver.swift:144
- qooViewer/Services/SmartLibraryScanner.swift:65
- qooViewer/ViewModels/BookSavedDataEraser.swift:169
- qooViewer/ViewModels/FileBrowserState.swift:600
- qooViewer/ViewModels/FileBrowserState.swift:601
- qooViewer/ViewModels/SidePanelBrowserState.swift:592
- qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift:224
- qooViewer/Views/FileBrowser/FileBrowserQuickLook.swift:50
- qooViewer/Views/FileBrowser/FileBrowserQuickLook.swift:51
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1042
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1111
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:353
- qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift:198
- qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift:403
- qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift:315
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:115
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:116
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:266

テスト:

- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:18
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:20
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:32
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:41
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:42
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:48
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:49
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:56
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:57
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:59
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:60
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:67
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:69
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:77
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:78
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:79
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:82
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:86
- qooViewerTests/FileBrowser/DirectoryProbeTests.swift:87

### FileNodeIdentifier

宣言: `qooViewer/Services/FileNodeIdentifier.swift:41`。使う所: **アプリ 85 行、テスト 46 行**。

アプリ:

- qooViewer/Models/BookLayoutSettings.swift:179
- qooViewer/Models/BookLayoutSettings.swift:188
- qooViewer/Models/BookLayoutSettings.swift:190
- qooViewer/Models/BookMetadata.swift:125
- qooViewer/Models/BookMetadata.swift:182
- qooViewer/Models/BookMetadata.swift:184
- qooViewer/Models/Bookmark.swift:99
- qooViewer/Models/Bookmark.swift:117
- qooViewer/Models/Bookmark.swift:119
- qooViewer/Models/CollectionItem.swift:79
- qooViewer/Models/CollectionItem.swift:96
- qooViewer/Models/CollectionItem.swift:98
- qooViewer/Services/BookRelocation.swift:23
- qooViewer/Services/BookRelocation.swift:92
- qooViewer/Services/BookSourceFacts.swift:22
- qooViewer/Services/BookSourceFacts.swift:39
- qooViewer/Services/BookSourceFacts.swift:75
- qooViewer/Services/BookSourceFacts.swift:82
- qooViewer/Services/BookSourceFacts.swift:103
- qooViewer/Services/BookSourceFacts.swift:106
- qooViewer/Services/FileNodeIdentifier.swift:64
- qooViewer/Services/FileNodeIdentifier.swift:72
- qooViewer/Services/FileNodeIdentifier.swift:85
- qooViewer/Services/FileNodeIdentifier.swift:101 ×2
- qooViewer/Services/FileNodeIdentifier.swift:131
- qooViewer/Services/LibraryImportExportService.swift:245
- qooViewer/Services/LibraryImportExportService.swift:257
- qooViewer/Services/LibraryImportExportService.swift:262
- qooViewer/Services/LibraryImportExportService.swift:276
- qooViewer/Services/LibraryImportExportService.swift:298
- qooViewer/Services/LibraryImportExportService.swift:342
- qooViewer/Services/LibraryImportExportService.swift:482
- qooViewer/Services/LibraryImportExportService.swift:490
- qooViewer/Services/LibraryImportExportService.swift:575
- qooViewer/Services/LibraryImportExportService.swift:580
- qooViewer/Services/LibraryJSONSchema.swift:155
- qooViewer/Services/LibraryJSONSchema.swift:157
- qooViewer/Services/LibraryJSONSchema.swift:222
- qooViewer/Services/LibraryJSONSchema.swift:224
- qooViewer/Services/LibraryJSONSchema.swift:319
- qooViewer/Services/LibraryJSONSchema.swift:321
- qooViewer/Services/LibraryJSONSchema.swift:361
- qooViewer/Services/LibraryJSONSchema.swift:363
- qooViewer/Services/LibraryJSONSchema.swift:445
- qooViewer/Services/LibraryJSONSchema.swift:447
- qooViewer/ViewModels/AppState.swift:1592
- qooViewer/ViewModels/BookMetadataStore.swift:341
- qooViewer/ViewModels/BookMetadataStore.swift:529
- qooViewer/ViewModels/BookMetadataStore.swift:532
- qooViewer/ViewModels/BookMetadataStore.swift:616
- qooViewer/ViewModels/BookMetadataStore.swift:651
- qooViewer/ViewModels/BookMetadataStore.swift:652
- qooViewer/ViewModels/BookMetadataStore.swift:657
- qooViewer/ViewModels/BookMetadataStore.swift:666
- qooViewer/ViewModels/BookmarkStore.swift:330
- qooViewer/ViewModels/BookmarkStore.swift:332
- qooViewer/ViewModels/BookmarkStore.swift:425
- qooViewer/ViewModels/BookmarkStore.swift:444
- qooViewer/ViewModels/BookmarkStore.swift:446
- qooViewer/ViewModels/BookmarkStore.swift:605
- qooViewer/ViewModels/BookmarkStore.swift:655
- qooViewer/ViewModels/CollectionStore.swift:1013
- qooViewer/ViewModels/CollectionStore.swift:1043
- qooViewer/ViewModels/CollectionStore.swift:1532
- qooViewer/ViewModels/CollectionStore.swift:1534
- qooViewer/ViewModels/CollectionStore.swift:1587
- qooViewer/ViewModels/CollectionStore.swift:1589
- qooViewer/ViewModels/CollectionStore.swift:1605
- qooViewer/ViewModels/CollectionStore.swift:2319
- qooViewer/ViewModels/CollectionStore.swift:2566
- qooViewer/ViewModels/LastActiveBookStore.swift:46
- qooViewer/ViewModels/LastActiveBookStore.swift:49
- qooViewer/ViewModels/LastActiveBookStore.swift:55
- qooViewer/ViewModels/LastActiveBookStore.swift:64
- qooViewer/ViewModels/LayoutStore.swift:206
- qooViewer/ViewModels/LayoutStore.swift:208
- qooViewer/ViewModels/LayoutStore.swift:392
- qooViewer/ViewModels/LayoutStore.swift:407
- qooViewer/ViewModels/LayoutStore.swift:409
- qooViewer/Views/BookmarkListView.swift:2274
- qooViewer/Views/BookmarkListView.swift:2280
- qooViewer/Views/BulkRenameBookmarksSheet.swift:459
- qooViewer/Views/BulkRenameBookmarksSheet.swift:463
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:514
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:665

テスト:

- qooViewerTests/AppStoresWiringTests.swift:48
- qooViewerTests/AppStoresWiringTests.swift:97
- qooViewerTests/BookLocationTests.swift:17
- qooViewerTests/BookLocationTests.swift:151
- qooViewerTests/BookRecordRelocatorTests.swift:28
- qooViewerTests/BookRecordRelocatorTests.swift:159
- qooViewerTests/BookRecordRelocatorTests.swift:170
- qooViewerTests/BookSourceFactsTests.swift:12
- qooViewerTests/CollectionStoreTests.swift:413
- qooViewerTests/CollectionStoreTests.swift:771
- qooViewerTests/DirectoryBrowserTests.swift:285
- qooViewerTests/DirectoryBrowserTests.swift:286
- qooViewerTests/DirectoryBrowserTests.swift:287
- qooViewerTests/DirectoryBrowserTests.swift:289
- qooViewerTests/DirectoryBrowserTests.swift:297
- qooViewerTests/DirectoryBrowserTests.swift:301
- qooViewerTests/DirectoryBrowserTests.swift:309
- qooViewerTests/DirectoryBrowserTests.swift:311
- qooViewerTests/DirectoryBrowserTests.swift:317
- qooViewerTests/DirectoryBrowserTests.swift:318
- qooViewerTests/DirectoryBrowserTests.swift:323
- qooViewerTests/DirectoryBrowserTests.swift:327
- qooViewerTests/DirectoryBrowserTests.swift:335
- qooViewerTests/DirectoryBrowserTests.swift:343
- qooViewerTests/DirectoryBrowserTests.swift:350
- qooViewerTests/DirectoryBrowserTests.swift:351
- qooViewerTests/DirectoryBrowserTests.swift:359
- qooViewerTests/DirectoryBrowserTests.swift:360
- qooViewerTests/DirectoryBrowserTests.swift:366
- qooViewerTests/DirectoryBrowserTests.swift:367
- qooViewerTests/DirectoryBrowserTests.swift:368
- qooViewerTests/DirectoryBrowserTests.swift:372
- qooViewerTests/DirectoryBrowserTests.swift:377
- qooViewerTests/DirectoryBrowserTests.swift:378
- qooViewerTests/DirectoryBrowserTests.swift:379
- qooViewerTests/DirectoryBrowserTests.swift:381
- qooViewerTests/DirectoryBrowserTests.swift:382
- qooViewerTests/LibraryImportTests.swift:84
- qooViewerTests/LibraryImportTests.swift:1011
- qooViewerTests/LibraryJSONSchemaTests.swift:120
- qooViewerTests/LibraryJSONSchemaTests.swift:131
- qooViewerTests/LibraryJSONSchemaTests.swift:212
- qooViewerTests/LibraryJSONSchemaTests.swift:226
- qooViewerTests/LibraryJSONSchemaTests.swift:227
- qooViewerTests/MetadataWorkspaceTests.swift:59
- qooViewerTests/PageKeyRelocationTests.swift:65

### FileIdentity

宣言: `qooViewer/Services/FileOperations/FileOperationTypes.swift:165`。使う所: **アプリ 40 行、テスト 5 行**。

アプリ:

- qooViewer/Services/AutoRename/AutoRenameService.swift:355
- qooViewer/Services/FileOperations/ArchiveExtractor.swift:231
- qooViewer/Services/FileOperations/ArchiveExtractor.swift:241
- qooViewer/Services/FileOperations/FileOperationService+Archives.swift:33
- qooViewer/Services/FileOperations/FileOperationService.swift:109
- qooViewer/Services/FileOperations/FileOperationService.swift:280
- qooViewer/Services/FileOperations/FileOperationService.swift:350
- qooViewer/Services/FileOperations/FileOperationService.swift:448
- qooViewer/Services/FileOperations/FileOperationService.swift:533
- qooViewer/Services/FileOperations/FileOperationService.swift:723
- qooViewer/Services/FileOperations/FileOperationService.swift:791
- qooViewer/Services/FileOperations/FileOperationService.swift:817
- qooViewer/Services/FileOperations/FileOperationService.swift:907
- qooViewer/Services/FileOperations/FileOperationService.swift:916
- qooViewer/Services/FileOperations/FileOperationService.swift:971
- qooViewer/Services/FileOperations/FileOperationService.swift:972
- qooViewer/Services/FileOperations/FileOperationService.swift:1634
- qooViewer/Services/FileOperations/FileOperationService.swift:1635
- qooViewer/Services/FileOperations/FileOperationTypes.swift:113
- qooViewer/Services/FileOperations/FileOperationTypes.swift:136
- qooViewer/Services/FileOperations/FileOperationTypes.swift:172
- qooViewer/Services/FileOperations/FileOperationTypes.swift:175
- qooViewer/Services/FileOperations/FileOperationTypes.swift:183
- qooViewer/Services/FileOperations/FileOperationTypes.swift:197
- qooViewer/Services/FileOperations/FileOperationTypes.swift:199
- qooViewer/Services/FileOperations/FileOperationTypes.swift:205
- qooViewer/Services/FileOperations/FileOperationTypes.swift:206
- qooViewer/Services/FileOperations/FileOperationTypes.swift:257
- qooViewer/Services/FileOperations/FileOperationTypes.swift:259
- qooViewer/Services/FileOperations/FileOperationTypes.swift:273
- qooViewer/Services/FileOperations/FileOperationTypes.swift:275
- qooViewer/ViewModels/AutoRenameStore.swift:358
- qooViewer/ViewModels/AutoRenameStore.swift:362
- qooViewer/ViewModels/FileCommands/FileCommands.swift:348
- qooViewer/ViewModels/FileCommands/FileCommands.swift:389
- qooViewer/ViewModels/FileCommands/FileCommands.swift:579
- qooViewer/ViewModels/FileCommands/FileCommands.swift:666
- qooViewer/ViewModels/FileCommands/FileCommands.swift:822
- qooViewer/ViewModels/FileCommands/FileCommands.swift:839
- qooViewer/ViewModels/FileCommands/FileCommands.swift:847

テスト:

- qooViewerTests/FileOperations/FileCommandTests.swift:588
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:115
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:116
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:140
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:183

### FileSystemChange

宣言: `qooViewer/Services/FileOperations/FileSystemChange.swift:16`。使う所: **アプリ 79 行、テスト 80 行**。

アプリ:

- qooViewer/App/AppStores.swift:536
- qooViewer/App/AppStores.swift:577
- qooViewer/App/AppStores.swift:582
- qooViewer/App/AppStores.swift:672
- qooViewer/Services/BookRelocation.swift:74
- qooViewer/Services/BookRelocation.swift:84
- qooViewer/Services/BookRelocation.swift:192
- qooViewer/Services/BookRelocation.swift:194
- qooViewer/Services/BookRelocation.swift:196
- qooViewer/Services/BookRelocation.swift:241
- qooViewer/Services/FileOperations/FileOperationService+Archives.swift:34
- qooViewer/Services/FileOperations/FileOperationService+Archives.swift:112
- qooViewer/Services/FileOperations/FileOperationService.swift:27
- qooViewer/Services/FileOperations/FileOperationService.swift:31
- qooViewer/Services/FileOperations/FileOperationService.swift:61
- qooViewer/Services/FileOperations/FileOperationService.swift:89
- qooViewer/Services/FileOperations/FileOperationService.swift:118
- qooViewer/Services/FileOperations/FileOperationService.swift:168
- qooViewer/Services/FileOperations/FileOperationService.swift:183
- qooViewer/Services/FileOperations/FileOperationService.swift:282
- qooViewer/Services/FileOperations/FileOperationService.swift:363
- qooViewer/Services/FileOperations/FileOperationService.swift:368
- qooViewer/Services/FileOperations/FileOperationService.swift:370
- qooViewer/Services/FileOperations/FileOperationService.swift:430
- qooViewer/Services/FileOperations/FileOperationService.swift:437
- qooViewer/Services/FileOperations/FileOperationService.swift:477
- qooViewer/Services/FileOperations/FileSystemChange.swift:60
- qooViewer/Services/FileOperations/FileSystemChange.swift:61
- qooViewer/Services/FileOperations/FileSystemChange.swift:66
- qooViewer/Services/FileOperations/FileSystemChange.swift:125
- qooViewer/Services/FileOperations/FileSystemChange.swift:126
- qooViewer/Services/FileOperations/FileSystemChange.swift:127
- qooViewer/Services/FileOperations/FileSystemChange.swift:248
- qooViewer/Services/FileOperations/FileSystemChange.swift:250
- qooViewer/Services/FileOperations/FileSystemChange.swift:255
- qooViewer/Services/FileOperations/FileSystemChange.swift:262
- qooViewer/Services/FileOperations/FileSystemChange.swift:281
- qooViewer/ViewModels/AppState.swift:252
- qooViewer/ViewModels/AppState.swift:1669
- qooViewer/ViewModels/AutoRenameStore.swift:55
- qooViewer/ViewModels/AutoRenameStore.swift:80
- qooViewer/ViewModels/BookRecordRelocator.swift:35
- qooViewer/ViewModels/BookRecordRelocator.swift:55
- qooViewer/ViewModels/BookRecordRelocator.swift:91
- qooViewer/ViewModels/CollectionStore.swift:1413
- qooViewer/ViewModels/CollectionStore.swift:1433
- qooViewer/ViewModels/CollectionStore.swift:1811
- qooViewer/ViewModels/CollectionStore.swift:1819
- qooViewer/ViewModels/ExternalMoveSweeper.swift:27
- qooViewer/ViewModels/ExternalMoveSweeper.swift:45
- qooViewer/ViewModels/ExternalMoveSweeper.swift:62
- qooViewer/ViewModels/ExternalMoveSweeper.swift:63
- qooViewer/ViewModels/FavoriteLocationStore.swift:135
- qooViewer/ViewModels/FileBrowserState.swift:1549
- qooViewer/ViewModels/FileBrowserState.swift:1562
- qooViewer/ViewModels/FileCutClipboard.swift:64
- qooViewer/ViewModels/FileCutClipboard.swift:70
- qooViewer/ViewModels/FolderAccessStore.swift:172
- qooViewer/ViewModels/FolderSettingBookmarks.swift:52
- qooViewer/ViewModels/FolderSettingBookmarks.swift:56
- qooViewer/ViewModels/FolderSettingBookmarks.swift:69
- qooViewer/ViewModels/MetadataCorpusStore.swift:103
- qooViewer/ViewModels/MetadataCorpusStore.swift:112
- qooViewer/ViewModels/MetadataCorpusStore.swift:120
- qooViewer/ViewModels/MetadataGenerator.swift:176
- qooViewer/ViewModels/MetadataGenerator.swift:183
- qooViewer/ViewModels/SecretFolderStore.swift:143
- qooViewer/ViewModels/SidePanelBrowserState.swift:293
- qooViewer/ViewModels/SmartLibraryCatalog.swift:317
- qooViewer/ViewModels/SmartLibraryStore.swift:198
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:258
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:261
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:267
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:288
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:325
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:366
- qooViewer/Views/Welcome/HomeLastBookButton.swift:38
- qooViewer/Views/Welcome/HomeLastBookButton.swift:45
- qooViewer/Views/Welcome/HomeLastBookButton.swift:48

テスト:

- qooViewerTests/AppStateOpenTests.swift:206
- qooViewerTests/AppStateOpenTests.swift:211
- qooViewerTests/AppStoresWiringTests.swift:59
- qooViewerTests/AppStoresWiringTests.swift:82
- qooViewerTests/AppStoresWiringTests.swift:83
- qooViewerTests/BookExportViewModelTests.swift:501
- qooViewerTests/BookRecordRelocatorTests.swift:49
- qooViewerTests/BookRecordRelocatorTests.swift:72
- qooViewerTests/BookRecordRelocatorTests.swift:77
- qooViewerTests/BookRecordRelocatorTests.swift:94
- qooViewerTests/BookRecordRelocatorTests.swift:112
- qooViewerTests/BookRecordRelocatorTests.swift:134
- qooViewerTests/BookRecordRelocatorTests.swift:142
- qooViewerTests/BookRecordRelocatorTests.swift:143
- qooViewerTests/BookRecordRelocatorTests.swift:164
- qooViewerTests/BookRecordRelocatorTests.swift:220
- qooViewerTests/BookRecordRelocatorTests.swift:232
- qooViewerTests/BookRecordRelocatorTests.swift:240
- qooViewerTests/BookRecordRelocatorTests.swift:282
- qooViewerTests/CollectionAutoFolderScanTests.swift:344
- qooViewerTests/CollectionStoreTests.swift:517
- qooViewerTests/DataUndoTests.swift:434
- qooViewerTests/ExternalMoveTests.swift:37
- qooViewerTests/ExternalMoveTests.swift:148
- qooViewerTests/ExternalMoveTests.swift:175
- qooViewerTests/ExternalMoveTests.swift:177
- qooViewerTests/ExternalMoveTests.swift:191
- qooViewerTests/ExternalMoveTests.swift:196
- qooViewerTests/ExternalMoveTests.swift:282
- qooViewerTests/ExternalMoveTests.swift:322
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:787
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:816
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:20
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:46
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:48
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:58
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:64
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:79
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:82
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:86
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:88
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:90
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:91
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:97
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:98
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:99
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:102
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:108
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:112
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:113
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:114
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:132
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:155
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:160
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:161
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:162
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:163
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:164
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:165
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:166
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:178
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:338
- qooViewerTests/LibraryFeatureToggleTests.swift:470
- qooViewerTests/MetadataEditorModelTests.swift:62
- qooViewerTests/MetadataEditorModelTests.swift:74
- qooViewerTests/MetadataEditorModelTests.swift:96
- qooViewerTests/MetadataGeneratorTests.swift:227
- qooViewerTests/MetadataWorkspaceTests.swift:513
- qooViewerTests/MetadataWorkspaceTests.swift:544
- qooViewerTests/PageKeyRelocationTests.swift:107
- qooViewerTests/PageKeyRelocationTests.swift:113
- qooViewerTests/RecentFilesAndAccessTests.swift:218
- qooViewerTests/RecentFilesAndAccessTests.swift:298
- qooViewerTests/SecretFolderTests.swift:80
- qooViewerTests/SidePanelBrowserStateTests.swift:701
- qooViewerTests/SidePanelBrowserStateTests.swift:708
- qooViewerTests/SidePanelBrowserStateTests.swift:716
- qooViewerTests/SidePanelBrowserStateTests.swift:727
- qooViewerTests/SmartLibraryTests.swift:828
- qooViewerTests/Support/AppStoresHarness.swift:66

### FileSystemChangeCenter

宣言: `qooViewer/Services/FileOperations/FileSystemChange.swift:241`。使う所: **アプリ 11 行、テスト 11 行**。

アプリ:

- qooViewer/App/AppStoresDependencies.swift:39
- qooViewer/Services/FileOperations/FileSystemChange.swift:242
- qooViewer/Services/FileOperations/FileSystemChange.swift:258
- qooViewer/Services/FileOperations/FileSystemChange.swift:259
- qooViewer/ViewModels/FileBrowserState.swift:754
- qooViewer/ViewModels/FileBrowserState.swift:759
- qooViewer/ViewModels/FileCommands/FileCommands.swift:11
- qooViewer/ViewModels/SidePanelBrowserState.swift:238
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:135
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:180
- qooViewer/Views/Welcome/HomeLastBookButton.swift:48

テスト:

- qooViewerTests/AppStoresWiringTests.swift:72
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:107
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:131
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:177
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:353
- qooViewerTests/MetadataEditorModelTests.swift:13
- qooViewerTests/MetadataEditorModelTests.swift:51
- qooViewerTests/MetadataEditorModelTests.swift:91
- qooViewerTests/SidePanelBrowserStateTests.swift:676
- qooViewerTests/SidePanelBrowserStateTests.swift:692
- qooViewerTests/Support/AppStoresHarness.swift:19

### MountTable

宣言: `qooViewer/Services/FileOperations/MountTable.swift:20`。使う所: **アプリ 276 行、テスト 61 行**。

アプリ:

- qooViewer/App/AppStores.swift:276
- qooViewer/App/AppStores.swift:514
- qooViewer/App/AppStores.swift:516
- qooViewer/App/AppStores.swift:553
- qooViewer/App/AppStores.swift:697
- qooViewer/App/DebugControlPort.swift:680 ×2
- qooViewer/Models/AutoRename.swift:210
- qooViewer/Models/AutoRename.swift:226
- qooViewer/Models/AutoRename.swift:227
- qooViewer/Models/FileBrowserPreferences.swift:131
- qooViewer/Models/FileBrowserTreePath.swift:20
- qooViewer/Models/FileBrowserTreePath.swift:23
- qooViewer/Models/FileBrowserTreePath.swift:24
- qooViewer/Models/FileBrowserTreePath.swift:30
- qooViewer/Models/FileBrowserTreePath.swift:41
- qooViewer/Models/FileBrowserTreePath.swift:42
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:39
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:49
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:54
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:68
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:121
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:129
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:136
- qooViewer/Models/FileBrowserTreeWatchPlan.swift:155
- qooViewer/Models/FileDropPlan.swift:55
- qooViewer/Models/FileDropPlan.swift:72
- qooViewer/Models/MangaBook.swift:164 ×2
- qooViewer/Models/MangaBook.swift:165
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:30
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:86
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:95
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:96
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:109
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:267
- qooViewer/Services/AutoRename/AutoRenameService.swift:402
- qooViewer/Services/AutoRename/AutoRenameService.swift:432
- qooViewer/Services/AutoRename/AutoRenameService.swift:438
- qooViewer/Services/AutoRename/AutoRenameService.swift:504
- qooViewer/Services/AutoRename/AutoRenameService.swift:571
- qooViewer/Services/AutoRename/AutoRenameService.swift:622
- qooViewer/Services/AutoRename/AutoRenameService.swift:724
- qooViewer/Services/AutoRename/AutoRenameService.swift:799
- qooViewer/Services/AutoRename/AutoRenameService.swift:801
- qooViewer/Services/AutoRename/AutoRenameService.swift:813
- qooViewer/Services/AutoRename/AutoRenameService.swift:910
- qooViewer/Services/BookLoader.swift:113
- qooViewer/Services/BookLoader.swift:117
- qooViewer/Services/BookLoader.swift:123
- qooViewer/Services/BookLoader.swift:124
- qooViewer/Services/BookLocationResolver.swift:72
- qooViewer/Services/BookLocationResolver.swift:185
- qooViewer/Services/BookRelocation.swift:74
- qooViewer/Services/DirectoryBrowser.swift:308
- qooViewer/Services/DirectoryBrowser.swift:310 ×2
- qooViewer/Services/FileBrowser/DirectoryProbe.swift:98
- qooViewer/Services/FileBrowser/DirectoryProbe.swift:120
- qooViewer/Services/FileBrowser/DirectoryProbe.swift:127
- qooViewer/Services/FileBrowser/DirectoryProbe.swift:139
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:74
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:86
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:103
- qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:123
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:90
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:153
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:162
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:238
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:242
- qooViewer/Services/FileBrowser/FileBrowserListing.swift:330
- qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift:61
- qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift:184
- qooViewer/Services/FileBrowser/FinderTagStore.swift:98
- qooViewer/Services/FileBrowser/FinderTagStore.swift:103
- qooViewer/Services/FileBrowser/FinderTagStore.swift:108
- qooViewer/Services/FileBrowser/FinderTagStore.swift:116
- qooViewer/Services/FileBrowser/OpenWithApplications.swift:63
- qooViewer/Services/FileBrowser/OpenWithApplications.swift:85 ×2
- qooViewer/Services/FileBrowser/OpenWithApplications.swift:96
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:25
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:38
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:281
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:350
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:494
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:547
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:715
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:769
- qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:793
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:69
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:72
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:76
- qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift:179
- qooViewer/Services/FileOperations/FileCopyEngine.swift:83
- qooViewer/Services/FileOperations/FileOperationPreflight.swift:244
- qooViewer/Services/FileOperations/FileOperationPreflight.swift:259
- qooViewer/Services/FileOperations/FileOperationPreflight.swift:265
- qooViewer/Services/FileOperations/FileOperationService.swift:191
- qooViewer/Services/FileOperations/FileOperationService.swift:199
- qooViewer/Services/FileOperations/FileOperationService.swift:633
- qooViewer/Services/FileOperations/FileOperationService.swift:639
- qooViewer/Services/FileOperations/FileOperationService.swift:1308
- qooViewer/Services/FileOperations/FileOperationService.swift:1475
- qooViewer/Services/FileOperations/FileOperationService.swift:1532 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1548 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1598 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1614 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1624
- qooViewer/Services/FileOperations/FileOperationService.swift:1625
- qooViewer/Services/FileOperations/FileOperationService.swift:1631
- qooViewer/Services/FileOperations/FileOperationService.swift:1651
- qooViewer/Services/FileOperations/FileOperationService.swift:1658
- qooViewer/Services/FileOperations/FileOperationService.swift:1659
- qooViewer/Services/FileOperations/FileOperationService.swift:1660
- qooViewer/Services/FileOperations/FileSystemChange.swift:87
- qooViewer/Services/FileOperations/FileSystemChange.swift:91
- qooViewer/Services/FileOperations/FileSystemChange.swift:101
- qooViewer/Services/FileOperations/FileSystemChange.swift:105
- qooViewer/Services/FileOperations/FileSystemChange.swift:137
- qooViewer/Services/FileOperations/FileSystemChange.swift:181
- qooViewer/Services/FileOperations/FileSystemChange.swift:208
- qooViewer/Services/FileOperations/FileSystemChange.swift:210
- qooViewer/Services/FileOperations/FileSystemChange.swift:215
- qooViewer/Services/FileOperations/FileSystemChange.swift:216
- qooViewer/Services/FileOperations/FileSystemChange.swift:222
- qooViewer/Services/FileOperations/FileSystemChange.swift:230
- qooViewer/Services/FileOperations/MountTable.swift:42
- qooViewer/Services/FileOperations/MountTable.swift:45
- qooViewer/Services/FileOperations/MountTable.swift:59
- qooViewer/Services/FileOperations/ReplaceBackupJournal.swift:100
- qooViewer/Services/FileOperations/ReplaceBackupJournal.swift:163
- qooViewer/Services/FileOperations/TrashAvailability.swift:29
- qooViewer/Services/FileOperations/TrashAvailability.swift:40
- qooViewer/Services/FinderReveal.swift:151
- qooViewer/Services/FinderReveal.swift:154
- qooViewer/Services/LastBookPresence.swift:22
- qooViewer/Services/LastBookPresence.swift:35
- qooViewer/Services/LastUsedFolderMemory.swift:110
- qooViewer/Services/LibraryImportExportService.swift:1129
- qooViewer/Services/NetworkVolumeReading.swift:28
- qooViewer/Services/NetworkVolumeReading.swift:33
- qooViewer/Services/NetworkVolumeReading.swift:70
- qooViewer/Services/NetworkVolumeReading.swift:76
- qooViewer/Services/NetworkVolumeReading.swift:84
- qooViewer/Services/NetworkVolumeReading.swift:85
- qooViewer/Services/NetworkVolumes/NetworkVolumeConnectorClient.swift:171
- qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift:16
- qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift:20
- qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift:47
- qooViewer/Services/SettingsBackup.swift:106
- qooViewer/Services/SmartLibraryScanner.swift:53
- qooViewer/Services/SmartLibraryScanner.swift:55
- qooViewer/Services/SmartLibraryScanner.swift:59
- qooViewer/Services/SmartLibraryScanner.swift:69
- qooViewer/Services/SmartLibraryScanner.swift:71
- qooViewer/Services/SmartLibraryScanner.swift:73
- qooViewer/Services/SmartLibraryScanner.swift:78
- qooViewer/Services/SmartLibraryScanner.swift:108
- qooViewer/Services/SmartLibraryScanner.swift:130
- qooViewer/Services/SmartLibraryScanner.swift:132
- qooViewer/Services/SmartLibraryScanner.swift:159
- qooViewer/Services/SmartLibraryScanner.swift:162
- qooViewer/Services/SmartLibraryScanner.swift:163
- qooViewer/Services/SmartLibraryScanner.swift:172
- qooViewer/Services/SmartLibraryScanner.swift:175
- qooViewer/Services/SmartLibraryScanner.swift:186
- qooViewer/Services/StackNest/StackNestSessions.swift:137
- qooViewer/Services/StackNest/StackNestSessions.swift:171
- qooViewer/Services/StackNest/StackNestSessions.swift:175
- qooViewer/Services/StackNest/StackNestSessions.swift:181
- qooViewer/Services/TemporaryCopyRegistry.swift:29
- qooViewer/ViewModels/AppState.swift:254
- qooViewer/ViewModels/AppState.swift:1128
- qooViewer/ViewModels/AppState.swift:1141
- qooViewer/ViewModels/AppState.swift:1481 ×2
- qooViewer/ViewModels/AppState.swift:1489 ×2
- qooViewer/ViewModels/AppState.swift:2019
- qooViewer/ViewModels/AutoRenameStore.swift:80
- qooViewer/ViewModels/AutoRenameStore.swift:126
- qooViewer/ViewModels/BookExportViewModel.swift:543
- qooViewer/ViewModels/BookMetadataStore.swift:427
- qooViewer/ViewModels/BookRecordRelocator.swift:50
- qooViewer/ViewModels/BookRecordRelocator.swift:51
- qooViewer/ViewModels/BookRecordRelocator.swift:105
- qooViewer/ViewModels/BookRecordRelocator.swift:107
- qooViewer/ViewModels/BookRecordRelocator.swift:108
- qooViewer/ViewModels/BookSavedDataEraser.swift:67
- qooViewer/ViewModels/CollectionStore.swift:607
- qooViewer/ViewModels/CollectionStore.swift:1356
- qooViewer/ViewModels/CollectionStore.swift:1419
- qooViewer/ViewModels/CollectionStore.swift:1482
- qooViewer/ViewModels/CollectionStore.swift:1700
- qooViewer/ViewModels/CollectionStore.swift:1755
- qooViewer/ViewModels/CollectionStore.swift:1897
- qooViewer/ViewModels/ExternalMoveSweeper.swift:44
- qooViewer/ViewModels/ExternalMoveSweeper.swift:74
- qooViewer/ViewModels/FavoriteLocationStore.swift:69
- qooViewer/ViewModels/FavoriteLocationStore.swift:104
- qooViewer/ViewModels/FavoriteLocationStore.swift:141
- qooViewer/ViewModels/FileBrowserOperations.swift:322
- qooViewer/ViewModels/FileBrowserOperations.swift:432
- qooViewer/ViewModels/FileBrowserOperations.swift:1050
- qooViewer/ViewModels/FileBrowserState.swift:603 ×2
- qooViewer/ViewModels/FileBrowserState.swift:1350
- qooViewer/ViewModels/FileBrowserState.swift:1623
- qooViewer/ViewModels/FileBrowserState.swift:1628 ×2
- qooViewer/ViewModels/FileBrowserState.swift:1636
- qooViewer/ViewModels/FileBrowserState.swift:1655
- qooViewer/ViewModels/FileBrowserState.swift:1657
- qooViewer/ViewModels/FileBrowserState.swift:1661
- qooViewer/ViewModels/FileBrowserState.swift:1674
- qooViewer/ViewModels/FileBrowserState.swift:1773
- qooViewer/ViewModels/FileBrowserState.swift:1774
- qooViewer/ViewModels/FileCutClipboard.swift:77
- qooViewer/ViewModels/FolderAccessStore.swift:35
- qooViewer/ViewModels/FolderAccessStore.swift:40
- qooViewer/ViewModels/FolderAccessStore.swift:273
- qooViewer/ViewModels/FolderAccessStore.swift:368
- qooViewer/ViewModels/FolderSettingBookmarks.swift:32
- qooViewer/ViewModels/FolderSettingBookmarks.swift:55
- qooViewer/ViewModels/FolderSettingBookmarks.swift:63
- qooViewer/ViewModels/FolderSettingBookmarks.swift:73
- qooViewer/ViewModels/FolderSettingBookmarks.swift:80
- qooViewer/ViewModels/MetadataCorpusStore.swift:75
- qooViewer/ViewModels/NonBookFolderSweeper.swift:40
- qooViewer/ViewModels/NonBookFolderSweeper.swift:50
- qooViewer/ViewModels/NonBookFolderSweeper.swift:54
- qooViewer/ViewModels/RecentFilesStore.swift:271
- qooViewer/ViewModels/RecentFilesStore.swift:739
- qooViewer/ViewModels/SecretFolderStore.swift:48
- qooViewer/ViewModels/SecretFolderStore.swift:98
- qooViewer/ViewModels/SecretFolderStore.swift:129
- qooViewer/ViewModels/SecretFolderStore.swift:147
- qooViewer/ViewModels/SecretFolderStore.swift:160
- qooViewer/ViewModels/SidePanelBrowserState.swift:353 ×2
- qooViewer/ViewModels/SidePanelBrowserState.swift:357 ×2
- qooViewer/ViewModels/SidePanelBrowserState.swift:415 ×2
- qooViewer/ViewModels/SidePanelBrowserState.swift:420 ×2
- qooViewer/ViewModels/SidePanelBrowserState.swift:593
- qooViewer/ViewModels/SmartLibraryCatalog.swift:321
- qooViewer/ViewModels/SmartLibraryCatalog.swift:431
- qooViewer/ViewModels/SmartLibraryStore.swift:103
- qooViewer/ViewModels/SmartLibraryStore.swift:105
- qooViewer/ViewModels/SmartLibraryStore.swift:177
- qooViewer/ViewModels/SmartLibraryStore.swift:183
- qooViewer/ViewModels/SmartLibraryStore.swift:204
- qooViewer/ViewModels/ViewerViewModel.swift:1756
- qooViewer/Views/FileBrowser/FileBrowserActions.swift:225
- qooViewer/Views/FileBrowser/FileBrowserActions.swift:325
- qooViewer/Views/FileBrowser/FileBrowserActions.swift:840
- qooViewer/Views/FileBrowser/FileBrowserActions.swift:841
- qooViewer/Views/FileBrowser/FileBrowserDragAndDrop.swift:134
- qooViewer/Views/FileBrowser/FileBrowserDragAndDrop.swift:164
- qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift:224
- qooViewer/Views/FileBrowser/FileBrowserIconView.swift:290
- qooViewer/Views/FileBrowser/FileBrowserNameEditing.swift:37
- qooViewer/Views/FileBrowser/FileBrowserPathBar.swift:113
- qooViewer/Views/FileBrowser/FileBrowserPathBar.swift:114
- qooViewer/Views/FileBrowser/FileBrowserPathBar.swift:115
- qooViewer/Views/FileBrowser/FileBrowserQuickLook.swift:49
- qooViewer/Views/FileBrowser/FileBrowserQuickLook.swift:139
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:456
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:480
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:508
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:535
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:553
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:569
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1017
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1108
- qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1214
- qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift:60
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:371 ×2
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:520
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:541
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:293
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:318
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:666
- qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:28
- qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:49

テスト:

- qooViewerTests/AppStateOpenTests.swift:232
- qooViewerTests/AppStateOpenTests.swift:389
- qooViewerTests/AppStoresWiringTests.swift:66 ×2
- qooViewerTests/AppStoresWiringTests.swift:187
- qooViewerTests/CollectionAutoFolderScanTests.swift:370
- qooViewerTests/ExternalMoveTests.swift:135
- qooViewerTests/ExternalMoveTests.swift:334
- qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift:311
- qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift:1313
- qooViewerTests/FileBrowser/FileBrowserListingTests.swift:121
- qooViewerTests/FileBrowser/FileBrowserListingTests.swift:160
- qooViewerTests/FileBrowser/FileBrowserQuickLookTests.swift:9
- qooViewerTests/FileBrowser/FileBrowserQuickLookTests.swift:27
- qooViewerTests/FileBrowser/FileBrowserStateTests.swift:871
- qooViewerTests/FileBrowser/FileBrowserStateTests.swift:885
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:56 ×2
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:71
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:94
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:110
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:134
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:141
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:190
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:286
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:298
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:321
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:601
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:675
- qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift:749
- qooViewerTests/FileBrowser/FileBrowserTreeWatchPlanTests.swift:55
- qooViewerTests/FileBrowser/FileBrowserTreeWatchPlanTests.swift:56
- qooViewerTests/FileBrowser/FileBrowserTreeWatchPlanTests.swift:65
- qooViewerTests/FileBrowser/FileBrowserTreeWatchPlanTests.swift:101
- qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift:255
- qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift:345
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:193
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:541
- qooViewerTests/FileBrowser/VideoDimensionReaderTests.swift:221
- qooViewerTests/FileOperations/FileOperationMergeTests.swift:186
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:262
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:722
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:723
- qooViewerTests/FileOperations/FileOperationServiceTests.swift:725
- qooViewerTests/FileOperations/FileOperationVolumeTests.swift:190
- qooViewerTests/FileOperations/MountTableTests.swift:13
- qooViewerTests/FileOperations/MountTableTests.swift:21
- qooViewerTests/FileOperations/MountTableTests.swift:34
- qooViewerTests/FileOperations/MountTableTests.swift:35
- qooViewerTests/FileOperations/MountTableTests.swift:37
- qooViewerTests/FileOperations/MountTableTests.swift:49
- qooViewerTests/FileOperations/MountTableTests.swift:59
- qooViewerTests/FileOperations/MountTableTests.swift:60
- qooViewerTests/FileOperations/MountTableTests.swift:61
- qooViewerTests/FileOperations/MountTableTests.swift:62
- qooViewerTests/FileOperations/MountTableTests.swift:63
- qooViewerTests/FileOperations/MountTableTests.swift:64
- qooViewerTests/FileOperations/MountTableTests.swift:65
- qooViewerTests/HomeInteractionTests.swift:263
- qooViewerTests/NetworkVolumeConnectorTests.swift:190
- qooViewerTests/NetworkVolumeConnectorTests.swift:208
- qooViewerTests/SmartLibraryTests.swift:858
- qooViewerTests/Support/DisposableVolume.swift:48

### LastBookPresence

宣言: `qooViewer/Services/LastBookPresence.swift:15`。使う所: **アプリ 4 行、テスト 7 行**。

アプリ:

- qooViewer/Services/LastBookPresence.swift:22
- qooViewer/Services/LastBookPresence.swift:35
- qooViewer/Services/LastBookPresence.swift:55
- qooViewer/ViewModels/AppState.swift:235

テスト:

- qooViewerTests/AppStateOpenTests.swift:223
- qooViewerTests/AppStateOpenTests.swift:224
- qooViewerTests/AppStateOpenTests.swift:226
- qooViewerTests/AppStateOpenTests.swift:227
- qooViewerTests/AppStateOpenTests.swift:228
- qooViewerTests/AppStateOpenTests.swift:229
- qooViewerTests/AppStateOpenTests.swift:232

### NetworkVolumeReading

宣言: `qooViewer/Services/NetworkVolumeReading.swift:18`。使う所: **アプリ 6 行、テスト 28 行**。

アプリ:

- qooViewer/Services/ArchiveReading.swift:339
- qooViewer/Services/ArchiveReading.swift:344
- qooViewer/Services/ArchiveReading.swift:349
- qooViewer/Services/FileBrowser/FinderTagStore.swift:99
- qooViewer/Services/NetworkVolumeReading.swift:99
- qooViewer/ViewModels/CollectionStore.swift:1357

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:354
- qooViewerTests/CollectionAutoFolderScanTests.swift:355
- qooViewerTests/FeatureTogglePersistenceTests.swift:60
- qooViewerTests/FeatureTogglePersistenceTests.swift:61
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:256
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:257
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:275
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:276
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:288
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:410
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:411
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:502
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:503
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:613
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:614
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:649
- qooViewerTests/FileBrowser/FinderTagStoreTests.swift:650
- qooViewerTests/NetworkVolumeReadingTests.swift:442
- qooViewerTests/NetworkVolumeReadingTests.swift:444
- qooViewerTests/NetworkVolumeReadingTests.swift:445
- qooViewerTests/NetworkVolumeReadingTests.swift:446
- qooViewerTests/NetworkVolumeReadingTests.swift:458
- qooViewerTests/NetworkVolumeReadingTests.swift:464
- qooViewerTests/NetworkVolumeReadingTests.swift:488
- qooViewerTests/NetworkVolumeReadingTests.swift:489
- qooViewerTests/NetworkVolumeReadingTests.swift:503
- qooViewerTests/SmartLibraryTagsTests.swift:106
- qooViewerTests/SmartLibraryTagsTests.swift:107

### StoredBookLocator

宣言: `qooViewer/Services/StoredBookLocator.swift:18`。使う所: **アプリ 23 行、テスト 7 行**。

アプリ:

- qooViewer/ViewModels/BookExportViewModel.swift:720
- qooViewer/ViewModels/BookExportViewModel.swift:722
- qooViewer/ViewModels/BookExportViewModel.swift:731
- qooViewer/ViewModels/BookExportViewModel.swift:737
- qooViewer/ViewModels/BookExportViewModel.swift:846
- qooViewer/ViewModels/BookExportViewModel.swift:850
- qooViewer/ViewModels/BookLayoutEditorViewModel.swift:278
- qooViewer/ViewModels/BookLayoutEditorViewModel.swift:279
- qooViewer/ViewModels/ShelfCoverImportViewModel.swift:333
- qooViewer/ViewModels/ShelfCoverImportViewModel.swift:337
- qooViewer/Views/BookmarkListView.swift:1115
- qooViewer/Views/BookmarkListView.swift:1120
- qooViewer/Views/BookmarkListView.swift:1163
- qooViewer/Views/BookmarkListView.swift:1168
- qooViewer/Views/BookmarkListView.swift:2312
- qooViewer/Views/BookmarkListView.swift:2316
- qooViewer/Views/BulkRenameBookmarksSheet.swift:458
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:156
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:162
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:168
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:172
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:173
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:1141

テスト:

- qooViewerTests/BookExportViewModelTests.swift:105
- qooViewerTests/BookExportViewModelTests.swift:106
- qooViewerTests/BookExportViewModelTests.swift:107
- qooViewerTests/BookExportViewModelTests.swift:108
- qooViewerTests/BookLocationTests.swift:174
- qooViewerTests/BookLocationTests.swift:184
- qooViewerTests/BookLocationTests.swift:191

### BookRecordRelocator

宣言: `qooViewer/ViewModels/BookRecordRelocator.swift:10`。使う所: **アプリ 6 行、テスト 8 行**。

アプリ:

- qooViewer/App/AppStores.swift:114
- qooViewer/App/AppStores.swift:307
- qooViewer/ViewModels/AppState.swift:1667
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:98
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:140
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:180

テスト:

- qooViewerTests/BookRecordRelocatorTests.swift:15
- qooViewerTests/BookRecordRelocatorTests.swift:16
- qooViewerTests/ExternalMoveTests.swift:12
- qooViewerTests/ExternalMoveTests.swift:13
- qooViewerTests/ExternalMoveTests.swift:264
- qooViewerTests/LibraryFeatureToggleTests.swift:465
- qooViewerTests/MetadataEditorModelTests.swift:17
- qooViewerTests/PageKeyRelocationTests.swift:101

### BookExistenceProbe

宣言: `qooViewer/ViewModels/BookSavedDataEraser.swift:8`。使う所: **アプリ 15 行、テスト 11 行**。

アプリ:

- qooViewer/App/AppStores.swift:278
- qooViewer/App/AppStores.swift:553
- qooViewer/ViewModels/BookSavedDataEraser.swift:27
- qooViewer/ViewModels/BookSavedDataEraser.swift:28
- qooViewer/ViewModels/CollectionStore.swift:1482
- qooViewer/ViewModels/CollectionStore.swift:1824 ×2
- qooViewer/ViewModels/ExternalMoveSweeper.swift:37
- qooViewer/ViewModels/FolderSettingBookmarks.swift:60 ×2
- qooViewer/ViewModels/LibraryCleanupViewModel.swift:243
- qooViewer/ViewModels/LibraryCleanupViewModel.swift:271
- qooViewer/ViewModels/NonBookFolderSweeper.swift:32
- qooViewer/ViewModels/SecretFolderStore.swift:98
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:256
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:271
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:273

テスト:

- qooViewerTests/AppStoresWiringTests.swift:181
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:11
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:15
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:71
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:73
- qooViewerTests/BookExistenceProbeRecordedPathTests.swift:81
- qooViewerTests/ExternalMoveTests.swift:146 ×2
- qooViewerTests/ExternalMoveTests.swift:291 ×2
- qooViewerTests/ExternalMoveTests.swift:317 ×2
- qooViewerTests/ExternalMoveTests.swift:350
- qooViewerTests/FileBrowser/FileSystemChangeTests.swift:193 ×2

### CollectionStore.AutoFolder

宣言: `qooViewer/ViewModels/CollectionStore.swift:1350`。使う所: **アプリ 13 行、テスト 8 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:1132
- qooViewer/Services/LibraryImportExportService.swift:1134
- qooViewer/Services/LibraryImportExportService.swift:1283
- qooViewer/ViewModels/CollectionStore.swift:1356
- qooViewer/ViewModels/CollectionStore.swift:1359
- qooViewer/ViewModels/CollectionStore.swift:1361
- qooViewer/ViewModels/CollectionStore.swift:1365
- qooViewer/ViewModels/CollectionStore.swift:1379
- qooViewer/ViewModels/WelcomeLibraryState.swift:562
- qooViewer/Views/Welcome/CollectionSettingsPopover.swift:125
- qooViewer/Views/Welcome/CollectionSettingsPopover.swift:126
- qooViewer/Views/Welcome/WelcomeView.swift:258
- qooViewer/Views/Welcome/WelcomeView.swift:259

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:203
- qooViewerTests/CollectionAutoFolderScanTests.swift:241
- qooViewerTests/CollectionAutoFolderScanTests.swift:285
- qooViewerTests/CollectionAutoFolderScanTests.swift:359
- qooViewerTests/CollectionAutoFolderScanTests.swift:542
- qooViewerTests/CollectionStoreTests.swift:507
- qooViewerTests/CollectionStoreTests.swift:841
- qooViewerTests/LibraryImportTests.swift:831

### CollectionStore.SyncFolderStatus

宣言: `qooViewer/ViewModels/CollectionStore.swift:1882`。使う所: **アプリ 4 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:1722
- qooViewer/ViewModels/CollectionStore.swift:1753
- qooViewer/ViewModels/CollectionStore.swift:1898
- qooViewer/ViewModels/CollectionStore.swift:1949

テスト:

- (なし)

### ExternalMoveSweeper

宣言: `qooViewer/ViewModels/ExternalMoveSweeper.swift:21`。使う所: **アプリ 4 行、テスト 5 行**。

アプリ:

- qooViewer/App/AppStores.swift:344
- qooViewer/App/AppStores.swift:579
- qooViewer/ViewModels/NonBookFolderSweeper.swift:53
- qooViewer/Views/MetadataEditor/MetadataEditorView.swift:264

テスト:

- qooViewerTests/ExternalMoveTests.swift:310
- qooViewerTests/ExternalMoveTests.swift:327
- qooViewerTests/ExternalMoveTests.swift:329
- qooViewerTests/ExternalMoveTests.swift:335
- qooViewerTests/ExternalMoveTests.swift:336

### FolderSettingBookmarks

宣言: `qooViewer/ViewModels/FolderSettingBookmarks.swift:15`。使う所: **アプリ 2 行、テスト 3 行**。

アプリ:

- qooViewer/App/AppStores.swift:118
- qooViewer/App/AppStores.swift:357

テスト:

- qooViewerTests/ExternalMoveTests.swift:136
- qooViewerTests/ExternalMoveTests.swift:151
- qooViewerTests/LibraryBackupTests.swift:268

### NonBookFolderSweeper

宣言: `qooViewer/ViewModels/NonBookFolderSweeper.swift:19`。使う所: **アプリ 1 行、テスト 4 行**。

アプリ:

- qooViewer/App/AppStores.swift:350

テスト:

- qooViewerTests/NonBookFolderSweeperTests.swift:59
- qooViewerTests/NonBookFolderSweeperTests.swift:89
- qooViewerTests/NonBookFolderSweeperTests.swift:102
- qooViewerTests/StackNestOpeningTests.swift:653

### AutoRenameTargetProbe

宣言: `qooViewer/Services/AutoRename/AutoRenameScanning.swift:18`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/Services/AutoRename/AutoRenameService.swift:498
- qooViewer/Services/AutoRename/AutoRenameService.swift:513

テスト:

- (なし)

### CollectionItemOpenProbe

宣言: `qooViewer/Views/Welcome/CollectionItemOpening.swift:19`。使う所: **アプリ 10 行、テスト 0 行**。

アプリ:

- qooViewer/Services/StoredBookLocator.swift:34
- qooViewer/ViewModels/AppState.swift:1984
- qooViewer/ViewModels/RecentFilesStore.swift:278
- qooViewer/Views/SidePanelLibraryTreeSection.swift:267
- qooViewer/Views/Welcome/CollectionDetailView.swift:279
- qooViewer/Views/Welcome/CollectionDetailView.swift:823
- qooViewer/Views/Welcome/CollectionDetailView.swift:824
- qooViewer/Views/Welcome/CollectionItemOpening.swift:104
- qooViewer/Views/Welcome/CollectionItemOpening.swift:117
- qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:46

テスト:

- (なし)

## 第 2 回: 1 つずつの名前のメンバー・関数

- 反復 22 回、最後: `iter 22: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 0。引数ラベルを直した所: 1。
- 手で直した所: qooViewer/Services/LibraryImportExportService.swift:1346(MangaBook.sourceFacts)― compiler said: failed to produce diagnostic for expression (no name in message); fixed by hand
- 反復 1(build-1.log)は、xcodebuild に `-IDEBuildingContinueBuildingAfterErrors YES` を足して試したもの。xcodebuild が不正なオプションとして断り(rc=64、エラー 0 件、コンパイルせず)、外して反復 2 からやり直した。数には影響しない。
- AutoRename.canonicalPath は 2 つのオーバーロード(AutoRename.swift:225 `canonicalPath(_ path: String)` と :235 `canonicalPath(of url: URL)`)を同じ新しい名前に変えた。出現 47 個のうち `of:` を付けた呼び出し(URL 版)が 6 個、残り 41 個が String 版(関数として渡す `.map(AutoRename.canonicalPath)` の 3 個を含む ― これは String を受ける形でしか型が合わない)。
- MangaBook.sourceFacts: BookSourceFacts.swift:97 と :104 の `if let sourceFacts { return sourceFacts.… }` は 1 行に 2 回(×2)と数えた。省略形の束縛なので、2 回目は束縛した値を読んでいる(プロパティを読むのは実質 1 回)。
- MangaBook.sourceFacts は MangaBook のメンバーごとの初期化子の引数ラベルとしても使われている(ViewerViewModel.swift:3648、自動で直した)。
- CollectionStore.location(for:) はアプリでは呼ばれていない(テスト 1 か所だけ)。git grep でも同じ(HomeInspectorTagsSection の location(for:) は別の型の別物)。
- BookCollection.autoFolderVolume だけを改名した。CollectionStore.swift:2290 の同じ名前は取り消し用の写し(CollectionSnapshot)の列で別物。
- 各反復の記録とログ: `scratchpad/a2rounds/r2-members/`(result.json の iterations、build-N.log、final.diff)

### BookLocationResolver.isInTrash

宣言: `qooViewer/Services/BookLocationResolver.swift:119`。使う所: **アプリ 13 行、テスト 3 行**。

アプリ:

- qooViewer/Services/BookLocationResolver.swift:102
- qooViewer/Services/BookLocationResolver.swift:127
- qooViewer/ViewModels/AppState.swift:1639
- qooViewer/ViewModels/BookSavedDataEraser.swift:90
- qooViewer/ViewModels/BookSavedDataEraser.swift:114
- qooViewer/ViewModels/CollectionStore.swift:1628
- qooViewer/ViewModels/CollectionStore.swift:1742
- qooViewer/ViewModels/FolderSettingBookmarks.swift:59
- qooViewer/ViewModels/LastActiveBookStore.swift:105
- qooViewer/ViewModels/RecentFilesStore.swift:320
- qooViewer/ViewModels/RecentFilesStore.swift:745
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:342
- qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift:290

テスト:

- qooViewerTests/BookLocationTests.swift:73
- qooViewerTests/BookLocationTests.swift:74
- qooViewerTests/BookLocationTests.swift:75

### BookLocationResolver.outsideTrash

宣言: `qooViewer/Services/BookLocationResolver.swift:126`。使う所: **アプリ 2 行、テスト 2 行**。

アプリ:

- qooViewer/Services/StoredBookLocator.swift:53
- qooViewer/Services/StoredBookLocator.swift:59

テスト:

- qooViewerTests/AppStateOpenTests.swift:366
- qooViewerTests/AppStateOpenTests.swift:367

### FileOperationService.comparisonKey

宣言: `qooViewer/Services/FileOperations/FileOperationService.swift:1542`。使う所: **アプリ 10 行、テスト 1 行**。

アプリ:

- qooViewer/Services/AutoRename/AutoRenameScanning.swift:164
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:266
- qooViewer/Services/FileOperations/FileOperationService.swift:1470
- qooViewer/Services/FileOperations/FileOperationService.swift:1477
- qooViewer/Services/FileOperations/FileOperationService.swift:1527 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1593
- qooViewer/Services/FileOperations/FileOperationService.swift:1625 ×2
- qooViewer/Services/FileOperations/FileOperationService.swift:1644 ×2
- qooViewer/ViewModels/FileBrowserOperations.swift:159
- qooViewer/ViewModels/FileBrowserOperations.swift:160

テスト:

- qooViewerTests/FileOperations/FileOperationServiceTests.swift:952 ×2

### AutoRename.canonicalPath (both overloads)

宣言: `qooViewer/Models/AutoRename.swift:225`。使う所: **アプリ 25 行、テスト 22 行**。

アプリ:

- qooViewer/Models/AutoRename.swift:186
- qooViewer/Models/AutoRename.swift:209
- qooViewer/Models/AutoRename.swift:236
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:84
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:93
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:163
- qooViewer/Services/AutoRename/AutoRenameScanning.swift:164
- qooViewer/Services/AutoRename/AutoRenameService.swift:368
- qooViewer/Services/AutoRename/AutoRenameService.swift:369
- qooViewer/Services/AutoRename/AutoRenameService.swift:419
- qooViewer/Services/AutoRename/AutoRenameService.swift:430
- qooViewer/Services/AutoRename/AutoRenameService.swift:437
- qooViewer/Services/AutoRename/AutoRenameService.swift:438
- qooViewer/Services/AutoRename/AutoRenameService.swift:616
- qooViewer/Services/AutoRename/AutoRenameService.swift:723
- qooViewer/Services/AutoRename/AutoRenameService.swift:810
- qooViewer/ViewModels/AutoRenameStore.swift:44
- qooViewer/ViewModels/AutoRenameStore.swift:60
- qooViewer/ViewModels/AutoRenameStore.swift:88
- qooViewer/ViewModels/AutoRenameStore.swift:215
- qooViewer/ViewModels/AutoRenameStore.swift:282
- qooViewer/ViewModels/AutoRenameStore.swift:325
- qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift:504
- qooViewer/Views/FileBrowser/FileBrowserAutoRenameActions.swift:34
- qooViewer/Views/FileBrowser/FileBrowserAutoRenameActions.swift:66

テスト:

- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:124
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:126
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:145
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:154
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:238
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:256
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:257
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:449
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:480
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:625
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:629
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:814
- qooViewerTests/FileBrowser/AutoRenameServiceTests.swift:819
- qooViewerTests/FileBrowser/AutoRenameTests.swift:174
- qooViewerTests/FileBrowser/AutoRenameTests.swift:175
- qooViewerTests/FileBrowser/AutoRenameTests.swift:176
- qooViewerTests/FileBrowser/AutoRenameTests.swift:177
- qooViewerTests/FileBrowser/AutoRenameTests.swift:178
- qooViewerTests/FileBrowser/AutoRenameTests.swift:179
- qooViewerTests/FileBrowser/FileBrowserAutoRenameMenuTests.swift:91
- qooViewerTests/FileBrowser/FileBrowserAutoRenameMenuTests.swift:145
- qooViewerTests/LibraryBackupTests.swift:145

### FolderAccessStore.isAncestor

宣言: `qooViewer/ViewModels/FolderAccessStore.swift:316`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/FolderAccessStore.swift:225
- qooViewer/ViewModels/FolderAccessStore.swift:472

テスト:

- (なし)

### CollectionStore.syncFolderStatus

宣言: `qooViewer/ViewModels/CollectionStore.swift:1896`。使う所: **アプリ 1 行、テスト 2 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:1758

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:371
- qooViewerTests/CollectionAutoFolderScanTests.swift:372

### CollectionStore.relocateFoundLocations

宣言: `qooViewer/ViewModels/CollectionStore.swift:1433`。使う所: **アプリ 1 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:1415

テスト:

- (なし)

### BookCollection.autoFolderVolume

宣言: `qooViewer/Models/BookCollection.swift:68`。使う所: **アプリ 7 行、テスト 6 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:1384
- qooViewer/ViewModels/CollectionStore.swift:1423
- qooViewer/ViewModels/CollectionStore.swift:1702
- qooViewer/ViewModels/CollectionStore.swift:1926
- qooViewer/ViewModels/CollectionStore.swift:1927
- qooViewer/ViewModels/CollectionStore.swift:2302
- qooViewer/ViewModels/CollectionStore.swift:2491

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:436
- qooViewerTests/CollectionAutoFolderScanTests.swift:440
- qooViewerTests/CollectionAutoFolderScanTests.swift:446
- qooViewerTests/StorePersistenceTests.swift:275
- qooViewerTests/StorePersistenceTests.swift:288
- qooViewerTests/StorePersistenceTests.swift:289

### CollectionStore.AutoFolder.canonical

宣言: `qooViewer/ViewModels/CollectionStore.swift:1365`。使う所: **アプリ 2 行、テスト 8 行**。

アプリ:

- qooViewer/Views/Welcome/CollectionSettingsPopover.swift:126
- qooViewer/Views/Welcome/WelcomeView.swift:259

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:203
- qooViewerTests/CollectionAutoFolderScanTests.swift:241
- qooViewerTests/CollectionAutoFolderScanTests.swift:285
- qooViewerTests/CollectionAutoFolderScanTests.swift:359
- qooViewerTests/CollectionAutoFolderScanTests.swift:542
- qooViewerTests/CollectionStoreTests.swift:507
- qooViewerTests/CollectionStoreTests.swift:841
- qooViewerTests/LibraryImportTests.swift:831

### MangaBook.sourceFacts

宣言: `qooViewer/Models/MangaBook.swift:177`。使う所: **アプリ 11 行、テスト 2 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:97 ×2
- qooViewer/Services/BookSourceFacts.swift:104 ×2
- qooViewer/Services/ContentFingerprint.swift:41
- qooViewer/Services/LibraryImportExportService.swift:358
- qooViewer/Services/LibraryImportExportService.swift:395
- qooViewer/Services/LibraryImportExportService.swift:1346
- qooViewer/ViewModels/AppState.swift:1590
- qooViewer/ViewModels/AppState.swift:2724
- qooViewer/ViewModels/BookLayoutEditorViewModel.swift:300
- qooViewer/ViewModels/CoverOverrideController.swift:393
- qooViewer/ViewModels/ViewerViewModel.swift:3648 ×2

テスト:

- qooViewerTests/BookSourceFactsTests.swift:18
- qooViewerTests/BookSourceFactsTests.swift:35

### CollectionStore.location(for:)

宣言: `qooViewer/ViewModels/CollectionStore.swift:1651`。使う所: **アプリ 0 行、テスト 1 行**。

アプリ:

- (なし)

テスト:

- qooViewerTests/BookRecordRelocatorTests.swift:171

## 第 3 回: ストアのメソッド(同じ名前が複数のストアに)

- 反復 17 回、最後: `iter 17: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 0。引数ラベルを直した所: 0。
- 同じ名前のメソッドは型ごとに別の新しい名前(`…_A2X_<ストア>`)にして、エラー文の型名で割り当てた。直した字句の受け手(bookmarks. / layouts. / metadata. / collections. など)が型と合うことを final.diff で確かめた。
- 各反復の記録とログ: `scratchpad/a2rounds/r3-store-methods/`(result.json の iterations、build-N.log、final.diff)

### BookMetadataStore.reconcileBookIDIfMoved

宣言: `qooViewer/ViewModels/BookMetadataStore.swift:529`。使う所: **アプリ 1 行、テスト 3 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1644

テスト:

- qooViewerTests/ExternalMoveTests.swift:56
- qooViewerTests/ExternalMoveTests.swift:76
- qooViewerTests/ExternalMoveTests.swift:98

### BookmarkStore.reconcileBookIDIfMoved

宣言: `qooViewer/ViewModels/BookmarkStore.swift:330`。使う所: **アプリ 1 行、テスト 1 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1643

テスト:

- qooViewerTests/PageKeyRelocationTests.swift:130

### CollectionStore.reconcileBookIDIfMoved

宣言: `qooViewer/ViewModels/CollectionStore.swift:1532`。使う所: **アプリ 1 行、テスト 6 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1650

テスト:

- qooViewerTests/CollectionStoreTests.swift:688
- qooViewerTests/CollectionStoreTests.swift:713
- qooViewerTests/CollectionStoreTests.swift:739
- qooViewerTests/CollectionStoreTests.swift:764
- qooViewerTests/CollectionStoreTests.swift:776
- qooViewerTests/CollectionStoreTests.swift:793

### LayoutStore.reconcileBookIDIfMoved

宣言: `qooViewer/ViewModels/LayoutStore.swift:206`。使う所: **アプリ 1 行、テスト 2 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1642

テスト:

- qooViewerTests/ExternalMoveTests.swift:96
- qooViewerTests/PageKeyRelocationTests.swift:129

### BookmarkStore.backfillFileNodeIdentifier

宣言: `qooViewer/ViewModels/BookmarkStore.swift:444`。使う所: **アプリ 3 行、テスト 0 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:397
- qooViewer/Services/LibraryImportExportService.swift:1362
- qooViewer/ViewModels/AppState.swift:1696

テスト:

- (なし)

### CollectionStore.backfillFileNodeIdentifier

宣言: `qooViewer/ViewModels/CollectionStore.swift:1587`。使う所: **アプリ 2 行、テスト 1 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:589
- qooViewer/ViewModels/AppState.swift:1699

テスト:

- qooViewerTests/CollectionStoreTests.swift:772

### LayoutStore.backfillFileNodeIdentifier

宣言: `qooViewer/ViewModels/LayoutStore.swift:407`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:503
- qooViewer/ViewModels/AppState.swift:1693

テスト:

- (なし)

### BookMetadataStore.applyBookRelocation

宣言: `qooViewer/ViewModels/BookMetadataStore.swift:566`。使う所: **アプリ 2 行、テスト 4 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1664
- qooViewer/ViewModels/BookRecordRelocator.swift:80

テスト:

- qooViewerTests/ExternalMoveTests.swift:100
- qooViewerTests/ExternalMoveTests.swift:120
- qooViewerTests/MetadataWorkspaceTests.swift:518
- qooViewerTests/MetadataWorkspaceTests.swift:547

### BookmarkStore.applyBookRelocation

宣言: `qooViewer/ViewModels/BookmarkStore.swift:385`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1663
- qooViewer/ViewModels/BookRecordRelocator.swift:78

テスト:

- (なし)

### CollectionStore.applyBookRelocation

宣言: `qooViewer/ViewModels/CollectionStore.swift:1558`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1665
- qooViewer/ViewModels/BookRecordRelocator.swift:81

テスト:

- (なし)

### LayoutStore.applyBookRelocation

宣言: `qooViewer/ViewModels/LayoutStore.swift:333`。使う所: **アプリ 2 行、テスト 1 行**。

アプリ:

- qooViewer/ViewModels/AppState.swift:1662
- qooViewer/ViewModels/BookRecordRelocator.swift:79

テスト:

- qooViewerTests/PageRotationTests.swift:54

## 第 4 回: @Model の bookID

- 反復 43 回、最後: `iter 88: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 45。引数ラベルを直した所: 0。
- 手で直した所: qooViewer/Services/LibraryImportExportService.swift:158(BookReadingState.bookID)― compiler said: failed to produce diagnostic for expression (no name in message); `state` is a BookReadingState (fetched at line 153); fixed by hand
- 手で直した所: qooViewer/ViewModels/LayoutStore.swift:919(BookLayoutSettings.bookID)― compiler reported only closure inference errors for `.sorted { $0.bookID < $1.bookID }` (no name quoted); elements come from allBookLayoutSettings() = BookLayoutSettings; fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1085(CollectionItem.bookID)― compiler reported only "'nil' is not compatible with closure result type" at line 1083 (no name quoted); `item` is a CollectionItem (items: [CollectionItem]); fixed by hand
- 手で直した所: qooViewerTests/CollectionAutoFolderScanTests.swift:419(CollectionItem.bookID)― compiler reported only closure inference errors for `.contains { $0.bookID == … }` inside #expect (no name quoted); collection.items = [CollectionItem]; fixed by hand
- 手で直した所: qooViewerTests/CollectionAutoFolderScanTests.swift:524(CollectionItem.bookID)― compiler reported only closure inference errors for `.contains { $0.bookID == … }` inside #expect (no name quoted); collection.items = [CollectionItem]; fixed by hand
- 手で直した所: qooViewerTests/LibraryCleanupTests.swift:140(BookReadingState.bookID)― compiler reported only closure inference errors for `.contains { $0.bookID == … }` inside #expect (no name quoted); states = fetch(FetchDescriptor<BookReadingState>); fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:218(BookReadingState.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:219(Bookmark.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:220(BookLayoutSettings.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:221(PageLayoutOverride.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:222(BookMetadata.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- 手で直した所: qooViewerTests/StackNestOpeningTests.swift:614(BookReadingState.bookID)― compiler reported only closure inference / optional errors for `$0.bookID` in a closure (no name quoted); element type from FetchDescriptor<T> on the line; fixed by hand
- @Model 7 つの bookID を型ごとに別の新しい名前にした。`#Predicate` の中・キーパス(`\.bookID`)・`Dictionary(grouping:by:)` もエラーとして出た(キーパスは列が `\` を指すので行の中で探し直した ― 下の「探し直した所」)。
- 閉包の中の `$0.bookID` では、コンパイラが名前を出さずに推論の失敗(`cannot infer type of closure parameter`・`'nil' is not compatible with closure result type`・`failed to produce diagnostic` など)だけを出すことがあった。その行は、要素の型をコードから読んで(FetchDescriptor<T>、配列の宣言)手で直した。
- 各反復の記録とログ: `scratchpad/a2rounds/r4-model-bookID/`(result.json の iterations、build-N.log、final.diff)

### BookLayoutSettings.bookID

宣言: `qooViewer/Models/BookLayoutSettings.swift:24`。使う所: **アプリ 16 行、テスト 3 行**。

アプリ:

- qooViewer/Models/BookLayoutSettings.swift:180
- qooViewer/ViewModels/BookExportViewModel.swift:700
- qooViewer/ViewModels/LayoutStore.swift:90
- qooViewer/ViewModels/LayoutStore.swift:91
- qooViewer/ViewModels/LayoutStore.swift:125
- qooViewer/ViewModels/LayoutStore.swift:147
- qooViewer/ViewModels/LayoutStore.swift:214
- qooViewer/ViewModels/LayoutStore.swift:218
- qooViewer/ViewModels/LayoutStore.swift:221
- qooViewer/ViewModels/LayoutStore.swift:345
- qooViewer/ViewModels/LayoutStore.swift:690
- qooViewer/ViewModels/LayoutStore.swift:779
- qooViewer/ViewModels/LayoutStore.swift:919 ×2
- qooViewer/ViewModels/LayoutStore.swift:925
- qooViewer/ViewModels/LayoutStore.swift:931
- qooViewer/ViewModels/LayoutStore.swift:972

テスト:

- qooViewerTests/StackNestOpeningTests.swift:220
- qooViewerTests/StorePersistenceTests.swift:90
- qooViewerTests/StorePersistenceTests.swift:91

### BookMetadata.bookID

宣言: `qooViewer/Models/BookMetadata.swift:30`。使う所: **アプリ 14 行、テスト 1 行**。

アプリ:

- qooViewer/Models/BookMetadata.swift:127
- qooViewer/Services/LibraryJSONSchema.swift:256
- qooViewer/ViewModels/BookMetadataStore.swift:65
- qooViewer/ViewModels/BookMetadataStore.swift:66
- qooViewer/ViewModels/BookMetadataStore.swift:426
- qooViewer/ViewModels/BookMetadataStore.swift:427
- qooViewer/ViewModels/BookMetadataStore.swift:428
- qooViewer/ViewModels/BookMetadataStore.swift:432
- qooViewer/ViewModels/BookMetadataStore.swift:441
- qooViewer/ViewModels/BookMetadataStore.swift:449
- qooViewer/ViewModels/BookMetadataStore.swift:536
- qooViewer/ViewModels/BookMetadataStore.swift:544
- qooViewer/ViewModels/BookMetadataStore.swift:548
- qooViewer/ViewModels/BookMetadataStore.swift:582

テスト:

- qooViewerTests/StackNestOpeningTests.swift:222

### BookReadingState.bookID

宣言: `qooViewer/Models/BookReadingState.swift:20`。使う所: **アプリ 23 行、テスト 15 行**。

アプリ:

- qooViewer/Models/BookReadingState.swift:54
- qooViewer/Services/LibraryDataPruner.swift:49
- qooViewer/Services/LibraryImportExportService.swift:158
- qooViewer/Services/LibraryImportExportService.swift:161
- qooViewer/Services/LibraryImportExportService.swift:166
- qooViewer/Services/LibraryImportExportService.swift:889
- qooViewer/ViewModels/BookRecordRelocator.swift:123
- qooViewer/ViewModels/BookRecordRelocator.swift:146
- qooViewer/ViewModels/BookRecordRelocator.swift:149
- qooViewer/ViewModels/BookRecordRelocator.swift:151
- qooViewer/ViewModels/BookRecordRelocator.swift:154
- qooViewer/ViewModels/BookSavedDataEraser.swift:257
- qooViewer/ViewModels/BookSavedDataEraser.swift:268
- qooViewer/ViewModels/KnownBooks.swift:38
- qooViewer/ViewModels/KnownBooks.swift:52
- qooViewer/ViewModels/LayoutStore.swift:451
- qooViewer/ViewModels/SmartLibraryCatalog.swift:576
- qooViewer/ViewModels/SmartLibraryCatalog.swift:577
- qooViewer/ViewModels/ViewerViewModel.swift:657
- qooViewer/ViewModels/ViewerViewModel.swift:659
- qooViewer/ViewModels/ViewerViewModel.swift:660
- qooViewer/ViewModels/ViewerViewModel.swift:729
- qooViewer/Views/ContentView.swift:1570

テスト:

- qooViewerTests/BookRecordRelocatorTests.swift:57
- qooViewerTests/BookRecordRelocatorTests.swift:139
- qooViewerTests/BookRecordRelocatorTests.swift:146
- qooViewerTests/ExternalMoveTests.swift:267
- qooViewerTests/ExternalMoveTests.swift:268
- qooViewerTests/LibraryBackupTests.swift:45
- qooViewerTests/LibraryCleanupTests.swift:140
- qooViewerTests/LibraryDataPrunerTests.swift:31
- qooViewerTests/NonBookFolderSweeperTests.swift:19
- qooViewerTests/ReadingStateReplacementTests.swift:107
- qooViewerTests/ReadingStateReplacementTests.swift:114
- qooViewerTests/StackNestOpeningTests.swift:218
- qooViewerTests/StackNestOpeningTests.swift:614
- qooViewerTests/StorePersistenceTests.swift:155
- qooViewerTests/Support/ViewerHarness.swift:133

### Bookmark.bookID

宣言: `qooViewer/Models/Bookmark.swift:18`。使う所: **アプリ 18 行、テスト 2 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:102
- qooViewer/Models/Bookmark.swift:191
- qooViewer/ViewModels/BookmarkStore.swift:235
- qooViewer/ViewModels/BookmarkStore.swift:333
- qooViewer/ViewModels/BookmarkStore.swift:338
- qooViewer/ViewModels/BookmarkStore.swift:342
- qooViewer/ViewModels/BookmarkStore.swift:345
- qooViewer/ViewModels/BookmarkStore.swift:348
- qooViewer/ViewModels/BookmarkStore.swift:393
- qooViewer/ViewModels/BookmarkStore.swift:701
- qooViewer/ViewModels/BookmarkStore.swift:745
- qooViewer/ViewModels/BookmarkStore.swift:762
- qooViewer/ViewModels/ViewerViewModel.swift:587
- qooViewer/ViewModels/ViewerViewModel.swift:729
- qooViewer/ViewModels/ViewerViewModel.swift:732
- qooViewer/ViewModels/ViewerViewModel.swift:2093
- qooViewer/ViewModels/ViewerViewModel.swift:2139
- qooViewer/ViewModels/ViewerViewModel.swift:2577

テスト:

- qooViewerTests/StackNestOpeningTests.swift:219
- qooViewerTests/Support/ViewerHarness.swift:139

### CollectionItem.bookID

宣言: `qooViewer/Models/CollectionItem.swift:34`。使う所: **アプリ 71 行、テスト 57 行**。

アプリ:

- qooViewer/App/QooViewerApp.swift:397
- qooViewer/Models/BookSequence.swift:77
- qooViewer/Models/CollectionItem.swift:82
- qooViewer/Services/CollectionAutoFolderScanner.swift:207
- qooViewer/Services/CollectionCoverExtractor.swift:304
- qooViewer/Services/CollectionCoverExtractor.swift:305
- qooViewer/Services/CollectionCoverExtractor.swift:477
- qooViewer/Services/CollectionCoverExtractor.swift:564
- qooViewer/Services/CollectionCoverExtractor.swift:777
- qooViewer/Services/CollectionCoverExtractor.swift:778
- qooViewer/Services/CollectionCoverExtractor.swift:782
- qooViewer/Services/CollectionCoverExtractor.swift:783 ×2
- qooViewer/Services/CollectionCoverExtractor.swift:851
- qooViewer/Services/CollectionCoverExtractor.swift:852
- qooViewer/Services/CollectionCoverExtractor.swift:854
- qooViewer/Services/CollectionCoverExtractor.swift:855 ×2
- qooViewer/Services/LibraryImportExportService.swift:540
- qooViewer/Services/LibraryImportExportService.swift:543
- qooViewer/ViewModels/AppState.swift:2324
- qooViewer/ViewModels/CollectionStore.swift:236
- qooViewer/ViewModels/CollectionStore.swift:439
- qooViewer/ViewModels/CollectionStore.swift:555
- qooViewer/ViewModels/CollectionStore.swift:598
- qooViewer/ViewModels/CollectionStore.swift:767
- qooViewer/ViewModels/CollectionStore.swift:1083
- qooViewer/ViewModels/CollectionStore.swift:1085
- qooViewer/ViewModels/CollectionStore.swift:1123
- qooViewer/ViewModels/CollectionStore.swift:1178
- qooViewer/ViewModels/CollectionStore.swift:1277
- qooViewer/ViewModels/CollectionStore.swift:1287
- qooViewer/ViewModels/CollectionStore.swift:1510
- qooViewer/ViewModels/CollectionStore.swift:1536
- qooViewer/ViewModels/CollectionStore.swift:1539
- qooViewer/ViewModels/CollectionStore.swift:1541
- qooViewer/ViewModels/CollectionStore.swift:1551
- qooViewer/ViewModels/CollectionStore.swift:1561
- qooViewer/ViewModels/CollectionStore.swift:1564
- qooViewer/ViewModels/CollectionStore.swift:1565
- qooViewer/ViewModels/CollectionStore.swift:1566
- qooViewer/ViewModels/CollectionStore.swift:1654
- qooViewer/ViewModels/CollectionStore.swift:1690
- qooViewer/ViewModels/CollectionStore.swift:1822
- qooViewer/ViewModels/CollectionStore.swift:1824
- qooViewer/ViewModels/CollectionStore.swift:1825
- qooViewer/ViewModels/CollectionStore.swift:1829
- qooViewer/ViewModels/CollectionStore.swift:2062
- qooViewer/ViewModels/CollectionStore.swift:2106
- qooViewer/ViewModels/CollectionStore.swift:2323
- qooViewer/ViewModels/CollectionStore.swift:2583
- qooViewer/ViewModels/SidePanelLibraryTreeModel.swift:192
- qooViewer/ViewModels/SidePanelLibraryTreeModel.swift:193
- qooViewer/Views/Welcome/AddBooksPanel.swift:187
- qooViewer/Views/Welcome/AddBooksPanel.swift:191
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:61
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:72
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:89
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:103
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:111
- qooViewer/Views/Welcome/BookCoverEditAreas.swift:128
- qooViewer/Views/Welcome/CollectionCoverThumbnail.swift:155
- qooViewer/Views/Welcome/CollectionDetailView.swift:178
- qooViewer/Views/Welcome/CollectionDetailView.swift:704
- qooViewer/Views/Welcome/CollectionDetailView.swift:738
- qooViewer/Views/Welcome/CollectionDetailView.swift:776
- qooViewer/Views/Welcome/CollectionDetailView.swift:846
- qooViewer/Views/Welcome/CollectionDetailView.swift:882
- qooViewer/Views/Welcome/CollectionGridView.swift:590
- qooViewer/Views/Welcome/CollectionItemOpening.swift:34
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:259
- qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift:175
- qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift:389

テスト:

- qooViewerTests/CollectionAutoFolderScanTests.swift:216
- qooViewerTests/CollectionAutoFolderScanTests.swift:301
- qooViewerTests/CollectionAutoFolderScanTests.swift:419
- qooViewerTests/CollectionAutoFolderScanTests.swift:524
- qooViewerTests/CollectionAutoFolderScanTests.swift:596
- qooViewerTests/CollectionAutoFolderScanTests.swift:602
- qooViewerTests/CollectionAutoFolderScanTests.swift:603
- qooViewerTests/CollectionAutoFolderScanTests.swift:632
- qooViewerTests/CollectionCoverExtractorTests.swift:206
- qooViewerTests/CollectionCoverExtractorTests.swift:214
- qooViewerTests/CollectionCoverExtractorTests.swift:224
- qooViewerTests/CollectionCoverExtractorTests.swift:272
- qooViewerTests/CollectionCoverExtractorTests.swift:273
- qooViewerTests/CollectionCoverExtractorTests.swift:331
- qooViewerTests/CollectionCoverExtractorTests.swift:375
- qooViewerTests/CollectionStoreTests.swift:653
- qooViewerTests/CollectionStoreTests.swift:1015
- qooViewerTests/CollectionStoreTests.swift:1051
- qooViewerTests/DataUndoTests.swift:148
- qooViewerTests/DataUndoTests.swift:169
- qooViewerTests/DataUndoTests.swift:278
- qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift:1470
- qooViewerTests/HangCrashAuditTests.swift:207
- qooViewerTests/HangCrashAuditTests.swift:211
- qooViewerTests/LibraryFeatureToggleTests.swift:217
- qooViewerTests/LibraryFeatureToggleTests.swift:317
- qooViewerTests/LibraryFeatureToggleTests.swift:324
- qooViewerTests/LibraryFeatureToggleTests.swift:358
- qooViewerTests/LibraryFeatureToggleTests.swift:361
- qooViewerTests/LibraryFeatureToggleTests.swift:370
- qooViewerTests/LibraryFeatureToggleTests.swift:407 ×3
- qooViewerTests/LibraryFeatureToggleTests.swift:421
- qooViewerTests/LibraryFeatureToggleTests.swift:422
- qooViewerTests/LibraryFeatureToggleTests.swift:423
- qooViewerTests/LibraryFeatureToggleTests.swift:460
- qooViewerTests/LibraryFeatureToggleTests.swift:471
- qooViewerTests/LibraryFeatureToggleTests.swift:513
- qooViewerTests/LibraryImportTests.swift:647
- qooViewerTests/LibraryImportTests.swift:843
- qooViewerTests/LibrarySearchTests.swift:131
- qooViewerTests/LibrarySearchTests.swift:148
- qooViewerTests/ShelfCoverSeparationTests.swift:97
- qooViewerTests/ShelfCoverSeparationTests.swift:103
- qooViewerTests/ShelfCoverSeparationTests.swift:131
- qooViewerTests/ShelfCoverSeparationTests.swift:138
- qooViewerTests/ShelfCoverSeparationTests.swift:155
- qooViewerTests/ShelfCoverSeparationTests.swift:160
- qooViewerTests/ShelfCoverSeparationTests.swift:165
- qooViewerTests/ShelfCoverSeparationTests.swift:171
- qooViewerTests/ShelfCoverSeparationTests.swift:188
- qooViewerTests/ShelfCoverSeparationTests.swift:193
- qooViewerTests/ShelfCoverSeparationTests.swift:204
- qooViewerTests/ShelfCoverSeparationTests.swift:281
- qooViewerTests/StorePersistenceTests.swift:98
- qooViewerTests/WelcomeDropHandlingTests.swift:213
- qooViewerTests/WelcomeDropHandlingTests.swift:279
- qooViewerTests/WelcomeDropHandlingTests.swift:280

### PageLayoutOverride.bookID

宣言: `qooViewer/Models/PageLayoutOverride.swift:36`。使う所: **アプリ 5 行、テスト 1 行**。

アプリ:

- qooViewer/Models/PageLayoutOverride.swift:42
- qooViewer/ViewModels/LayoutStore.swift:101
- qooViewer/ViewModels/LayoutStore.swift:131
- qooViewer/ViewModels/LayoutStore.swift:226
- qooViewer/ViewModels/LayoutStore.swift:356

テスト:

- qooViewerTests/StackNestOpeningTests.swift:221

### PageRotationOverride.bookID

宣言: `qooViewer/Models/PageRotationOverride.swift:21`。使う所: **アプリ 4 行、テスト 0 行**。

アプリ:

- qooViewer/Models/PageRotationOverride.swift:28
- qooViewer/ViewModels/LayoutStore.swift:110
- qooViewer/ViewModels/LayoutStore.swift:233
- qooViewer/ViewModels/LayoutStore.swift:361

テスト:

- (なし)

## 第 5 回: @Model の bookmarkData と fileNodeIdentifier(計算プロパティ)

- 反復 14 回、最後: `iter 22: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 8。引数ラベルを直した所: 0。
- 手で直した所: qooViewer/ViewModels/BookmarkStore.swift:426(Bookmark.fileNodeIdentifier (computed))― compiler reported only inference errors for `.filter { $0.fileNodeIdentifier == … }.compactMap(\.bookmarkData)` (no name quoted); rows are [Bookmark] (FileNodeIndex<Bookmark> / allBookmarks()); fixed by hand
- 手で直した所: qooViewer/ViewModels/BookmarkStore.swift:426(Bookmark.bookmarkData)― compiler reported only inference errors for `.filter { $0.fileNodeIdentifier == … }.compactMap(\.bookmarkData)` (no name quoted); rows are [Bookmark]; fixed by hand
- 手で直した所: qooViewer/ViewModels/LayoutStore.swift:394(BookLayoutSettings.fileNodeIdentifier (computed))― compiler reported only inference errors for `.filter { $0.fileNodeIdentifier == … }.compactMap(\.bookmarkData)` (no name quoted); rows are [BookLayoutSettings]; fixed by hand
- 手で直した所: qooViewer/ViewModels/LayoutStore.swift:394(BookLayoutSettings.bookmarkData)― compiler reported only inference errors for `.filter { $0.fileNodeIdentifier == … }.compactMap(\.bookmarkData)` (no name quoted); rows are [BookLayoutSettings]; fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1606(CollectionItem.fileNodeIdentifier (computed))― compiler reported only inference errors (no name quoted); rows are [CollectionItem] (FileNodeIndex<CollectionItem> / allItems()); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1606(CollectionItem.bookmarkData)― compiler reported only inference errors (no name quoted); rows are [CollectionItem] (FileNodeIndex<CollectionItem> / allItems()); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1085(CollectionItem.bookmarkData)― compiler reported only "'nil' is not compatible with closure result type" at line 1083 (no name quoted); item is a CollectionItem (items: [CollectionItem]); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1086(CollectionItem.fileNodeIdentifier (computed))― compiler reported only "'nil' is not compatible with closure result type" at line 1083 (no name quoted); item is a CollectionItem (items: [CollectionItem]); fixed by hand
- @Model の fileNodeIdentifier は保存列ではなく計算プロパティ(inodeNumber/volumeDeviceNumber/volumeUUID から作る)。保存列は第 6 回。
- 各反復の記録とログ: `scratchpad/a2rounds/r5-model-bookmarkData-fni/`(result.json の iterations、build-N.log、final.diff)

### BookLayoutSettings.bookmarkData

宣言: `qooViewer/Models/BookLayoutSettings.swift:82`。使う所: **アプリ 11 行、テスト 2 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:286
- qooViewer/Services/LibraryImportExportService.swift:457
- qooViewer/Services/StoredBookLocator.swift:42
- qooViewer/ViewModels/BookExportViewModel.swift:525
- qooViewer/ViewModels/BookSavedDataEraser.swift:32
- qooViewer/ViewModels/LayoutStore.swift:352
- qooViewer/ViewModels/LayoutStore.swift:394
- qooViewer/ViewModels/LayoutStore.swift:490
- qooViewer/ViewModels/LayoutStore.swift:515
- qooViewer/Views/BookmarkListView.swift:2269
- qooViewer/Views/BulkRenameBookmarksSheet.swift:455

テスト:

- qooViewerTests/BookSourceFactsTests.swift:53
- qooViewerTests/BookSourceFactsTests.swift:80

### BookMetadata.bookmarkData

宣言: `qooViewer/Models/BookMetadata.swift:101`。使う所: **アプリ 13 行、テスト 2 行**。

アプリ:

- qooViewer/Models/BookMetadata.swift:132
- qooViewer/Services/StoredBookLocator.swift:43
- qooViewer/ViewModels/BookExportViewModel.swift:526
- qooViewer/ViewModels/BookMetadataStore.swift:337
- qooViewer/ViewModels/BookMetadataStore.swift:338
- qooViewer/ViewModels/BookMetadataStore.swift:588
- qooViewer/ViewModels/BookMetadataStore.swift:623
- qooViewer/ViewModels/BookMetadataStore.swift:624
- qooViewer/ViewModels/BookMetadataStore.swift:662
- qooViewer/ViewModels/BookMetadataStore.swift:663
- qooViewer/ViewModels/BookSavedDataEraser.swift:31
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:514
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:665

テスト:

- qooViewerTests/MetadataEditorModelTests.swift:35
- qooViewerTests/MetadataWorkspaceTests.swift:60

### Bookmark.bookmarkData

宣言: `qooViewer/Models/Bookmark.swift:45`。使う所: **アプリ 9 行、テスト 1 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:106
- qooViewer/Models/Bookmark.swift:192
- qooViewer/Services/LibraryImportExportService.swift:285
- qooViewer/Services/StoredBookLocator.swift:41
- qooViewer/ViewModels/BookmarkStore.swift:400
- qooViewer/ViewModels/BookmarkStore.swift:426
- qooViewer/ViewModels/BookmarkStore.swift:577
- qooViewer/ViewModels/BookmarkStore.swift:834
- qooViewer/ViewModels/ViewerViewModel.swift:2140

テスト:

- qooViewerTests/BookSourceFactsTests.swift:48

### CollectionItem.bookmarkData

宣言: `qooViewer/Models/CollectionItem.swift:36`。使う所: **アプリ 17 行、テスト 0 行**。

アプリ:

- qooViewer/Models/CollectionItem.swift:83
- qooViewer/Services/CollectionCoverExtractor.swift:574
- qooViewer/Services/CollectionCoverExtractor.swift:632
- qooViewer/Services/LibraryImportExportService.swift:540
- qooViewer/ViewModels/AppState.swift:2324
- qooViewer/ViewModels/CollectionStore.swift:629
- qooViewer/ViewModels/CollectionStore.swift:1085
- qooViewer/ViewModels/CollectionStore.swift:1575
- qooViewer/ViewModels/CollectionStore.swift:1606
- qooViewer/ViewModels/CollectionStore.swift:1618
- qooViewer/ViewModels/CollectionStore.swift:1654
- qooViewer/ViewModels/CollectionStore.swift:1690
- qooViewer/ViewModels/CollectionStore.swift:2324
- qooViewer/Views/Welcome/CollectionDetailView.swift:814
- qooViewer/Views/Welcome/CollectionItemOpening.swift:33
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:195
- qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:258

テスト:

- (なし)

### BookLayoutSettings.fileNodeIdentifier (computed)

宣言: `qooViewer/Models/BookLayoutSettings.swift:188`。使う所: **アプリ 7 行、テスト 2 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:158
- qooViewer/Services/LibraryImportExportService.swift:456
- qooViewer/ViewModels/LayoutStore.swift:214
- qooViewer/ViewModels/LayoutStore.swift:394
- qooViewer/ViewModels/LayoutStore.swift:399
- qooViewer/ViewModels/LayoutStore.swift:409
- qooViewer/ViewModels/NonBookFolderSweeper.swift:42

テスト:

- qooViewerTests/BookSourceFactsTests.swift:52
- qooViewerTests/BookSourceFactsTests.swift:79

### BookMetadata.fileNodeIdentifier (computed)

宣言: `qooViewer/Models/BookMetadata.swift:182`。使う所: **アプリ 7 行、テスト 2 行**。

アプリ:

- qooViewer/ViewModels/BookMetadataStore.swift:341
- qooViewer/ViewModels/BookMetadataStore.swift:536
- qooViewer/ViewModels/BookMetadataStore.swift:616
- qooViewer/ViewModels/BookMetadataStore.swift:666
- qooViewer/ViewModels/NonBookFolderSweeper.swift:41
- qooViewer/Views/MetadataEditor/MetadataWorkspace.swift:514
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:665

テスト:

- qooViewerTests/MetadataWorkspaceTests.swift:53
- qooViewerTests/MetadataWorkspaceTests.swift:59

### Bookmark.fileNodeIdentifier (computed)

宣言: `qooViewer/Models/Bookmark.swift:117`。使う所: **アプリ 6 行、テスト 2 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:379
- qooViewer/ViewModels/BookmarkStore.swift:333
- qooViewer/ViewModels/BookmarkStore.swift:426
- qooViewer/ViewModels/BookmarkStore.swift:431
- qooViewer/ViewModels/BookmarkStore.swift:446
- qooViewer/ViewModels/ViewerViewModel.swift:2141

テスト:

- qooViewerTests/BookRecordRelocatorTests.swift:172
- qooViewerTests/BookSourceFactsTests.swift:47

### CollectionItem.fileNodeIdentifier (computed)

宣言: `qooViewer/Models/CollectionItem.swift:96`。使う所: **アプリ 10 行、テスト 1 行**。

アプリ:

- qooViewer/Services/LibraryImportExportService.swift:538
- qooViewer/ViewModels/CollectionStore.swift:1086
- qooViewer/ViewModels/CollectionStore.swift:1124
- qooViewer/ViewModels/CollectionStore.swift:1536
- qooViewer/ViewModels/CollectionStore.swift:1589
- qooViewer/ViewModels/CollectionStore.swift:1606
- qooViewer/ViewModels/CollectionStore.swift:1611
- qooViewer/ViewModels/CollectionStore.swift:2332
- qooViewer/ViewModels/CollectionStore.swift:2583
- qooViewer/ViewModels/NonBookFolderSweeper.swift:43

テスト:

- qooViewerTests/BookRecordRelocatorTests.swift:168

## 第 6 回: @Model の保存列 inodeNumber / volumeDeviceNumber / volumeUUID

- 反復 8 回、最後: `iter 8: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 0。引数ラベルを直した所: 0。
- 依頼の「@Model の fileNodeIdentifier の保存列」にあたるのはこの 3 列(fileNodeIdentifier は計算プロパティのため)。Bookmark.Snapshot の同名の列と AutoRename.swift:159 の volumeUUID(自動リネームの対象の記録)は別物で、改名していない。
- 各反復の記録とログ: `scratchpad/a2rounds/r6-model-node-columns/`(result.json の iterations、build-N.log、final.diff)

### BookLayoutSettings.inodeNumber

宣言: `qooViewer/Models/BookLayoutSettings.swift:170`。使う所: **アプリ 5 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookLayoutSettings.swift:182
- qooViewer/Models/BookLayoutSettings.swift:189
- qooViewer/Models/BookLayoutSettings.swift:191
- qooViewer/ViewModels/LayoutStore.swift:349
- qooViewer/ViewModels/LayoutStore.swift:411

テスト:

- (なし)

### BookLayoutSettings.volumeDeviceNumber

宣言: `qooViewer/Models/BookLayoutSettings.swift:171`。使う所: **アプリ 5 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookLayoutSettings.swift:183
- qooViewer/Models/BookLayoutSettings.swift:189
- qooViewer/Models/BookLayoutSettings.swift:191
- qooViewer/ViewModels/LayoutStore.swift:350
- qooViewer/ViewModels/LayoutStore.swift:412

テスト:

- (なし)

### BookLayoutSettings.volumeUUID

宣言: `qooViewer/Models/BookLayoutSettings.swift:177`。使う所: **アプリ 4 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookLayoutSettings.swift:184
- qooViewer/Models/BookLayoutSettings.swift:191
- qooViewer/ViewModels/LayoutStore.swift:351
- qooViewer/ViewModels/LayoutStore.swift:413

テスト:

- (なし)

### BookMetadata.inodeNumber

宣言: `qooViewer/Models/BookMetadata.swift:109`。使う所: **アプリ 8 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookMetadata.swift:133
- qooViewer/Models/BookMetadata.swift:183
- qooViewer/Models/BookMetadata.swift:185
- qooViewer/Services/LibraryJSONSchema.swift:256
- qooViewer/ViewModels/BookMetadataStore.swift:343
- qooViewer/ViewModels/BookMetadataStore.swift:585
- qooViewer/ViewModels/BookMetadataStore.swift:618
- qooViewer/ViewModels/BookMetadataStore.swift:667

テスト:

- (なし)

### BookMetadata.volumeDeviceNumber

宣言: `qooViewer/Models/BookMetadata.swift:110`。使う所: **アプリ 8 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookMetadata.swift:134
- qooViewer/Models/BookMetadata.swift:183
- qooViewer/Models/BookMetadata.swift:185
- qooViewer/Services/LibraryJSONSchema.swift:257
- qooViewer/ViewModels/BookMetadataStore.swift:344
- qooViewer/ViewModels/BookMetadataStore.swift:586
- qooViewer/ViewModels/BookMetadataStore.swift:619
- qooViewer/ViewModels/BookMetadataStore.swift:668

テスト:

- (なし)

### BookMetadata.volumeUUID

宣言: `qooViewer/Models/BookMetadata.swift:116`。使う所: **アプリ 7 行、テスト 0 行**。

アプリ:

- qooViewer/Models/BookMetadata.swift:135
- qooViewer/Models/BookMetadata.swift:185
- qooViewer/Services/LibraryJSONSchema.swift:257
- qooViewer/ViewModels/BookMetadataStore.swift:345
- qooViewer/ViewModels/BookMetadataStore.swift:587
- qooViewer/ViewModels/BookMetadataStore.swift:620
- qooViewer/ViewModels/BookMetadataStore.swift:669

テスト:

- (なし)

### Bookmark.inodeNumber

宣言: `qooViewer/Models/Bookmark.swift:87`。使う所: **アプリ 7 行、テスト 0 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:108
- qooViewer/Models/Bookmark.swift:118
- qooViewer/Models/Bookmark.swift:120
- qooViewer/Models/Bookmark.swift:182
- qooViewer/Models/Bookmark.swift:193
- qooViewer/ViewModels/BookmarkStore.swift:397
- qooViewer/ViewModels/BookmarkStore.swift:449

テスト:

- (なし)

### Bookmark.volumeDeviceNumber

宣言: `qooViewer/Models/Bookmark.swift:88`。使う所: **アプリ 7 行、テスト 0 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:109
- qooViewer/Models/Bookmark.swift:118
- qooViewer/Models/Bookmark.swift:120
- qooViewer/Models/Bookmark.swift:183
- qooViewer/Models/Bookmark.swift:194
- qooViewer/ViewModels/BookmarkStore.swift:398
- qooViewer/ViewModels/BookmarkStore.swift:450

テスト:

- (なし)

### Bookmark.volumeUUID

宣言: `qooViewer/Models/Bookmark.swift:94`。使う所: **アプリ 6 行、テスト 0 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:110
- qooViewer/Models/Bookmark.swift:120
- qooViewer/Models/Bookmark.swift:184
- qooViewer/Models/Bookmark.swift:194
- qooViewer/ViewModels/BookmarkStore.swift:399
- qooViewer/ViewModels/BookmarkStore.swift:451

テスト:

- (なし)

### CollectionItem.inodeNumber

宣言: `qooViewer/Models/CollectionItem.swift:64`。使う所: **アプリ 5 行、テスト 0 行**。

アプリ:

- qooViewer/Models/CollectionItem.swift:90
- qooViewer/Models/CollectionItem.swift:97
- qooViewer/Models/CollectionItem.swift:99
- qooViewer/ViewModels/CollectionStore.swift:1572
- qooViewer/ViewModels/CollectionStore.swift:1592

テスト:

- (なし)

### CollectionItem.volumeDeviceNumber

宣言: `qooViewer/Models/CollectionItem.swift:65`。使う所: **アプリ 5 行、テスト 5 行**。

アプリ:

- qooViewer/Models/CollectionItem.swift:91
- qooViewer/Models/CollectionItem.swift:97
- qooViewer/Models/CollectionItem.swift:99
- qooViewer/ViewModels/CollectionStore.swift:1573
- qooViewer/ViewModels/CollectionStore.swift:1593

テスト:

- qooViewerTests/CollectionStoreTests.swift:733
- qooViewerTests/CollectionStoreTests.swift:734
- qooViewerTests/CollectionStoreTests.swift:757
- qooViewerTests/CollectionStoreTests.swift:759
- qooViewerTests/CollectionStoreTests.swift:774

### CollectionItem.volumeUUID

宣言: `qooViewer/Models/CollectionItem.swift:71`。使う所: **アプリ 7 行、テスト 4 行**。

アプリ:

- qooViewer/Models/CollectionItem.swift:92
- qooViewer/Models/CollectionItem.swift:99
- qooViewer/ViewModels/CollectionStore.swift:1574
- qooViewer/ViewModels/CollectionStore.swift:1594
- qooViewer/ViewModels/CollectionStore.swift:1655
- qooViewer/ViewModels/CollectionStore.swift:1691
- qooViewer/Views/Welcome/CollectionItemOpening.swift:35

テスト:

- qooViewerTests/CollectionStoreTests.swift:730
- qooViewerTests/CollectionStoreTests.swift:758
- qooViewerTests/CollectionStoreTests.swift:773
- qooViewerTests/CollectionStoreTests.swift:902

## 第 7 回: モデルでない記録の構造体の bookmarkData / fileNodeIdentifier

- 反復 11 回、最後: `iter 17: rc=0 errors=0 fixed=0 unattributed=0 too_many=0` → **通った(完全)**。too many errors の打ち切り: 0 回。最後まで割り当てられなかったエラー: 0。列がずれていて行の中で探し直した所: 0。引数ラベルを直した所: 6。
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:39(BookSourceFacts.fileNodeIdentifier)― BookSourceFacts(...) at line 38: memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:43(BookSourceFacts.bookmarkData)― BookSourceFacts(...) at line 38: memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:82(BookRowAnchors.fileNodeIdentifier)― BookRowAnchors(...): memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:83(BookRowAnchors.bookmarkData)― BookRowAnchors(...) at line 82: memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:111(BookRowAnchors.fileNodeIdentifier)― BookRowAnchors(...): memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/Services/BookSourceFacts.swift:111(BookRowAnchors.bookmarkData)― BookRowAnchors(...): memberwise initializer argument label; compiler said only "extra arguments at positions … in call" (no name quoted); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:2324(CollectionStore.ItemSnapshot.bookmarkData)― compiler: "cannot find 'bookmarkData' in scope" inside ItemSnapshot.init (ambiguous for the tool because PendingItem is in the same file); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:2346(CollectionStore.ItemSnapshot.bookmarkData)― compiler: "cannot find 'bookmarkData' in scope" inside ItemSnapshot.makeItem() (the value, not the CollectionItem init label); fixed by hand
- 手で直した所: qooViewer/ViewModels/CollectionStore.swift:1085(CollectionStore.PendingItem.bookmarkData)― PendingItem memberwise init label; compiler said only "'nil' is not compatible with closure result type" at line 1083; fixed by hand
- 手で直した所: qooViewerTests/BookSourceFactsTests.swift:19(BookSourceFacts.fileNodeIdentifier)― BookSourceFacts(...) at line 18: memberwise initializer argument label; compiler said only "extra arguments / argument passed to call that takes no arguments" (no name quoted); fixed by hand
- 手で直した所: qooViewerTests/BookSourceFactsTests.swift:20(BookSourceFacts.bookmarkData)― BookSourceFacts(...) at line 18: memberwise initializer argument label; compiler said only "extra arguments / argument passed to call that takes no arguments" (no name quoted); fixed by hand
- 手で直した所: qooViewerTests/BookSourceFactsTests.swift:74(BookRowAnchors.fileNodeIdentifier)― BookRowAnchors(...): memberwise initializer argument label; compiler said only "extra arguments / argument passed to call that takes no arguments" (no name quoted); fixed by hand
- 手で直した所: qooViewerTests/BookSourceFactsTests.swift:74(BookRowAnchors.bookmarkData)― BookRowAnchors(...): memberwise initializer argument label; compiler said only "extra arguments / argument passed to call that takes no arguments" (no name quoted); fixed by hand
- 手で直した所: qooViewerTests/CollectionStoreTests.swift:416(CollectionStore.PendingItem.bookmarkData)― CollectionStore.PendingItem(...) memberwise init label at line 415 (compiler: extra argument 'bookmarkData' / missing argument for the new label); fixed by hand
- メンバーごとの初期化子の引数ラベルも使う所として数えた。ラベルが 1 つだけ違うときは自動で、2 つ以上違うとき(`extra arguments at positions …`)は手で直した。
- BookSourceFacts と BookRowAnchors は同じファイル、PendingItem と ItemSnapshot も同じファイル(CollectionStore.swift)にあるので、そのファイルの中の `cannot find 'bookmarkData' in scope` は手で、囲んでいる型を読んで割り当てた。
- 各反復の記録とログ: `scratchpad/a2rounds/r7-record-structs/`(result.json の iterations、build-N.log、final.diff)

### Bookmark.Snapshot.bookmarkData

宣言: `qooViewer/Models/Bookmark.swift:156`。使う所: **アプリ 3 行、テスト 0 行**。

アプリ:

- qooViewer/Models/Bookmark.swift:168 ×2
- qooViewer/Models/Bookmark.swift:177
- qooViewer/Models/Bookmark.swift:192

テスト:

- (なし)

### BookRelocationPlan.Locator.bookmarkData

宣言: `qooViewer/Services/BookRelocation.swift:24`。使う所: **アプリ 5 行、テスト 0 行**。

アプリ:

- qooViewer/Services/BookRelocation.swift:93
- qooViewer/ViewModels/BookMetadataStore.swift:588
- qooViewer/ViewModels/BookmarkStore.swift:400
- qooViewer/ViewModels/CollectionStore.swift:1575
- qooViewer/ViewModels/LayoutStore.swift:352

テスト:

- (なし)

### BookSourceFacts.bookmarkData

宣言: `qooViewer/Services/BookSourceFacts.swift:30`。使う所: **アプリ 2 行、テスト 1 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:43
- qooViewer/Services/BookSourceFacts.swift:97

テスト:

- qooViewerTests/BookSourceFactsTests.swift:20

### BookRowAnchors.bookmarkData

宣言: `qooViewer/Services/BookSourceFacts.swift:76`。使う所: **アプリ 7 行、テスト 1 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:83
- qooViewer/Services/BookSourceFacts.swift:111
- qooViewer/ViewModels/BookMetadataStore.swift:337
- qooViewer/ViewModels/BookMetadataStore.swift:354
- qooViewer/ViewModels/BookMetadataStore.swift:623
- qooViewer/ViewModels/LayoutStore.swift:515
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:670

テスト:

- qooViewerTests/BookSourceFactsTests.swift:74

### CollectionStore.PendingItem.bookmarkData

宣言: `qooViewer/ViewModels/CollectionStore.swift:1011`。使う所: **アプリ 3 行、テスト 1 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:1042
- qooViewer/ViewModels/CollectionStore.swift:1085
- qooViewer/ViewModels/CollectionStore.swift:1135

テスト:

- qooViewerTests/CollectionStoreTests.swift:416

### CollectionStore.ItemSnapshot.bookmarkData

宣言: `qooViewer/ViewModels/CollectionStore.swift:2310`。使う所: **アプリ 2 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:2324
- qooViewer/ViewModels/CollectionStore.swift:2346

テスト:

- (なし)

### FolderAccessStore.Grant.bookmarkData

宣言: `qooViewer/ViewModels/FolderAccessStore.swift:81`。使う所: **アプリ 5 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/FolderAccessStore.swift:87
- qooViewer/ViewModels/FolderAccessStore.swift:256
- qooViewer/ViewModels/FolderAccessStore.swift:258
- qooViewer/ViewModels/FolderAccessStore.swift:278
- qooViewer/ViewModels/FolderAccessStore.swift:288

テスト:

- (なし)

### BookSourceFacts.fileNodeIdentifier

宣言: `qooViewer/Services/BookSourceFacts.swift:22`。使う所: **アプリ 6 行、テスト 2 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:39
- qooViewer/Services/BookSourceFacts.swift:104
- qooViewer/Services/LibraryImportExportService.swift:395
- qooViewer/Services/LibraryImportExportService.swift:1346
- qooViewer/ViewModels/AppState.swift:1587
- qooViewer/ViewModels/AppState.swift:1593

テスト:

- qooViewerTests/BookSourceFactsTests.swift:19
- qooViewerTests/BookSourceFactsTests.swift:35

### BookRowAnchors.fileNodeIdentifier

宣言: `qooViewer/Services/BookSourceFacts.swift:75`。使う所: **アプリ 7 行、テスト 1 行**。

アプリ:

- qooViewer/Services/BookSourceFacts.swift:82
- qooViewer/Services/BookSourceFacts.swift:111
- qooViewer/ViewModels/BookMetadataStore.swift:342
- qooViewer/ViewModels/BookMetadataStore.swift:355
- qooViewer/ViewModels/BookMetadataStore.swift:617
- qooViewer/ViewModels/LayoutStore.swift:514
- qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift:670

テスト:

- qooViewerTests/BookSourceFactsTests.swift:74

### CollectionStore.ItemSnapshot.fileNodeIdentifier

宣言: `qooViewer/ViewModels/CollectionStore.swift:2319`。使う所: **アプリ 4 行、テスト 0 行**。

アプリ:

- qooViewer/ViewModels/CollectionStore.swift:2332
- qooViewer/ViewModels/CollectionStore.swift:2347
- qooViewer/ViewModels/CollectionStore.swift:2586
- qooViewer/ViewModels/CollectionStore.swift:2590

テスト:

- (なし)

