# DB 段 6: 同定の記録(ItemRecords)を行の窓口へ

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 同定の記録の表 `ItemRecord` の読み書きを、行の窓口 `Records` だけが行う(`ItemRecords` は `ModelContext` を持たない) |
| 2 | 記録を `#Predicate` で絞り込まない(I2。窓口の写しから引く) |
| 3 | 4 つの表の旧列から記録を作る移行の読みを、窓口の中へ移す(窓口の外でモデルを読む所を 0 にする) |
| 4 | メタデータの保存データの書き出しの識別子を、ほかの 3 つの書き出しと同じく記録から読む(値の型の `legacyFileNodeIdentifier` を外す) |
| 5 | 機能が呼ぶ `ItemRecords` の口(登録・付け替え・札の整理・読み)の決まりは変えない。変わるのは作り方(`init`)と、テストだけの口 |
| 6 | 鍵と iノードで引くのは、件数 × 件数にならない(1 万件の取り込みの照合で、1 冊ごとに表全体をなめない) |
| 7 | 4 つのストア(BookmarkStore・LayoutStore・BookMetadataStore・CollectionStore)が記録のためだけに持っていた `modelContext` と、記録だけを書いた回のコンテキストの直の保存(BookMetadataStore の `backfillIdentifiers`・`fillLocators`・`save(_:)`、CollectionStore.swift:1930)を外し、窓口の `flush()` にする。AppState の記録の読み(AppState.swift:1602・1683・1710)も窓口から作る |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 2-1 | 保存データの JSON のメタデータの項目の識別子(iノード・デバイス番号・ボリューム UUID)は、2026-12-13 から書かなくなった行の旧列の値 | 記録の今の識別子(ブックマーク・レイアウト・読書位置の項目と同じ出どころ)。記録に識別子が無い本は書かない | ファイル(書き出した JSON)。読み込み側は識別子で本を探すので、新しい識別子のほうが見つけやすい。アプリの保存データは変わらない | 環境設定の保存データの書き出し | docs/08-export-and-import.md(メタデータの項目の識別子の出どころ)、docs/06-persistence.md:88-90(`legacyFileNodeIdentifier`・「段 6 まで」)・:376-378(記録は `#Index` で引く) |
| 2-2 | ―― | コードの量: アプリのコードは行 +93(+285・−192)、型の宣言 +4、func +5(`--count`、コメント・空行を除く)。内訳: 記録の行の型 ItemRecordRow.swift +58(新)、窓口の欄の索引と旧列の口 Records.swift +44、旧列の約束 RecordRow.swift +9 と 4 つのモデル各 +5、ItemRecords.swift −3、4 つのストア・付け替え・ビューア・AppState の `modelContext` 外し −34、書き出し +1、そのほか −1 | なし(保守の量) | ―― | ―― |
| 2-3 | 記録の表を読めなかった回(SwiftData の取得の失敗)も、`register` と移行は新しい記録を足す(読めるようになった後に同じ鍵の記録が重なりうる) | その回は記録を足さない(ほかの表と同じ I17)。移行は済みの印を立てるが、次の起動で表が空なので移行し直す(移行の条件「印が無いか、表が空」は変えない) | アプリの保存データ(同定の記録。作り直せる手がかり ―― 次に本を開いたときに登録し直す) | なし(取得の失敗は画面に出ない) | docs/06-persistence.md(行の窓口の「表が読めなかった回」) |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| ItemRecordRow | `struct ItemRecordRow: StoredRow`(欄は `ItemRecord` と同じ: key・spelling・bookmarkData・inodeNumber・volumeDeviceNumber・volumeUUID・mountVolume・owners・updatedAt) |
| rows | `Records.rows<R: StoredRow, V: Hashable>(_ type: R.Type, where field: KeyPath<R, V>, equals value: V) -> [(id: RecordID, row: R)]`(欄ごとの索引は最初に引いたときに作り、足す・直す・消すで保つ) |
| legacyAnchors | `Records.legacyAnchors<R: RecordRow>(of type: R.Type) -> [LegacyAnchor] where R.Model: HoldsLegacyAnchors`(`LegacyAnchor`: bookID・bookmarkData・identifier・date。4 つの表のモデルが持つ旧列だけを値で返す。移行だけが使う) |
| init | `ItemRecords.init(records: Records)`(`init(modelContext:)` を置き換える) |
| init | `BookmarkStore.init(records:)`・`LayoutStore.init(rows:coverSourceStore:)`・`BookMetadataStore.init(rows:)`・`CollectionStore.init(rows:coverStore:…)`・`BookRecordRelocator.init(…records:…)`・`ViewerViewModel.init(book:records:…)`(`modelContext` の引数を外す) |
| save | `ItemRecords.save()` は `records.flush()` を呼ぶ(今と同じく、書く口は保存しない) |
| updateRecordForTesting | `ItemRecords.recordForTesting(_:) -> ItemRecordRow?`・`ItemRecords.updateRecordForTesting(_:_ change: (inout ItemRecordRow) -> Void)`(テストだけ) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 記録を鍵で引く | `#Predicate { $0.key == … }`・`wanted.contains($0.key)` の取得(2 か所) | 窓口の欄の索引で引く・行の bookID を鍵にした本ごとの表(`RecordRow`)にする・取得のまま | 0・1・2 | 窓口の欄の索引で引く | ―― |
| 記録を iノードで引く | `#Predicate { $0.inodeNumber == … }` の取得(1 か所) | 窓口の欄の索引で引く・呼ぶたびに全部の行をなめる・取得のまま | 0・1・2 | 窓口の欄の索引で引く | ―― |
| 札の付いた記録を集める(`keep`) | `#Predicate { $0.owners.contains(tag) }` の取得(1 か所) | 全部の行から札で選ぶ・取得のまま | 0・1 | 全部の行から札で選ぶ | ―― |
| 移行の旧列の読み | `ItemRecords.migrateIfNeeded` が 4 つのモデルを直に取得 | 窓口の旧列の口・4 つの行の型に旧列の欄を足す・直の取得のまま | 0・4・1 | 窓口の旧列の口 | ―― |
| 書き出しの識別子の出どころ | 読書位置・ブックマーク・レイアウトは記録、メタデータは行の旧列 | 4 つとも記録・今のまま分かれる | 0・1 | 4 つとも記録 | 2-1 |
| 記録の書き込みと保存 | 書く口はモデルを直し、呼んだ側の保存に乗る。`save()` はコンテキストの保存。記録の表を読めなかった回も記録を足す | 窓口の `deferred` の書き込みと `flush()`・書くたびに保存 | 1・2 | 窓口の `deferred` の書き込みと `flush()` | 2-3 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/Records.swift | `rows(_:where:equals:)`・`legacyAnchors(of:)`・`Table` の欄の索引(足す・直す・消すで保つ所) |
| qooViewer/Services/Persistence/RecordRow.swift | `LegacyAnchor`・旧列を持つモデルの約束(4 つのモデルが守る) |
| qooViewer/Services/Identity/ItemRecords.swift | `init(records:)`・`updateRecordForTesting(_:_:)`・`recordForTesting(_:)` の戻りの型 |
| qooViewer/Services/Persistence/BookMetadataRow.swift | `legacyFileNodeIdentifier` を外す |
| qooViewer/Services/LibraryJSONSchema.swift | `ExportedBookMetadataEntry.init(_:)`(識別子を引数で受ける) |
| qooViewer/Services/LibraryImportExportService.swift | メタデータの書き出しで記録から識別子を引く所 |
| qooViewer/App/AppStores.swift | 4 つのストアと `ItemRecords` の作り方 |
| qooViewer/ViewModels/AppState.swift | 記録の読み・付け替え・書き足しを窓口から作る(1602・1683・1710) |
| qooViewerTests/Identity/ItemRecordsTests.swift | 記録の数え方を窓口の行へ・lookupWithAVariableNamedLikeTheField(新) |
| qooViewerTests/CollectionStoreTests.swift | ボリューム UUID の書き換え(933)を `updateRecordForTesting` へ、`recordForTesting` の戻りの型(759・787) |
| qooViewerTests/RecentFilesAndAccessTests.swift | `recordForTesting` の戻りの型(110) |
| qooViewerTests/BookRecordRelocatorTests.swift | 付け替えの役の作り方 |
| qooViewerTests/CollectionStageFiveTimingTests.swift | ストアの作り方 |
| qooViewerTests/ExternalMoveTests.swift | 付け替えの役の作り方 |
| qooViewerTests/FeatureTogglePersistenceTests.swift | ビューアの作り方 |
| qooViewerTests/Identity/ItemRecordsStageSixTimingTests.swift | tenThousandRecords(新) |
| qooViewerTests/LibraryFeatureToggleTests.swift | 付け替えの役の作り方 |
| qooViewerTests/LibraryImportTests.swift | metadataExportTakesTheIdentifierFromTheRecord(新)・書き出しの形の作り方 |
| qooViewerTests/MetadataEditorModelTests.swift | 付け替えの役の作り方 |
| qooViewerTests/PageKeyRelocationTests.swift | 付け替えの役の作り方 |
| qooViewerTests/PageRotationTests.swift | ストアの作り方 |
| qooViewerTests/ReadingStateReplacementTests.swift | ビューアの作り方 |
| qooViewerTests/RecordsTests.swift | fieldIndexFollowsWrites(新)・legacyMetadataColumnsSurviveUpdates(旧列の口へ)・ストアの作り方 |
| qooViewerTests/StorePersistenceTests.swift | recordOnlyWritesAreSavedByTheStore(新)・ストアと記録の作り方 |
| qooViewerTests/Support/InMemoryLibrary.swift | ストアの作り方 |
| qooViewerTests/Support/TestItemRecords.swift | 記録の作り方 |
| qooViewerTests/Support/ViewerHarness.swift | ビューアの作り方 |
| qooViewer/Services/Identity/ItemRecords.swift | (ファイルの先頭) |
| qooViewer/Services/Identity/ItemRecords.swift | init |
| qooViewer/Services/Identity/ItemRecords.swift | merge |
| qooViewer/Services/Identity/ItemRecords.swift | recordForTesting |
| qooViewer/Services/Identity/ItemRecords.swift | save |
| qooViewer/Services/Identity/ItemRecords.swift | updateRecordForTesting |
| qooViewer/Services/LibraryImportExportService.swift | exportMetadata |
| qooViewer/Services/LibraryJSONSchema.swift | nonEmpty |
| qooViewer/Services/Persistence/BookMetadataRow.swift | init |
| qooViewer/Services/Persistence/BookMetadataRow.swift | updatedAt |
| qooViewer/Services/Persistence/RecordRow.swift | holdsManyRowsPerBook |
| qooViewer/Services/Persistence/RecordRow.swift | legacyAnchor |
| qooViewer/Services/Persistence/Records.swift | add |
| qooViewer/Services/Persistence/Records.swift | drop |
| qooViewer/Services/Persistence/Records.swift | fieldIndexes |
| qooViewer/Services/Persistence/Records.swift | ids |
| qooViewer/Services/Persistence/Records.swift | init |
| qooViewer/Services/Persistence/Records.swift | legacyAnchors |
| qooViewer/Services/Persistence/Records.swift | remove |
| qooViewer/Services/Persistence/Records.swift | replace |
| qooViewer/Services/Persistence/Records.swift | rows |
| qooViewer/ViewModels/BookMetadataStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookMetadataStore.swift | init |
| qooViewer/ViewModels/BookMetadataStore.swift | save |
| qooViewer/ViewModels/BookRecordRelocator.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookRecordRelocator.swift | init |
| qooViewer/ViewModels/BookmarkStore.swift | bookSortOption |
| qooViewer/ViewModels/BookmarkStore.swift | init |
| qooViewer/ViewModels/CollectionStore.swift | init |
| qooViewer/ViewModels/CollectionStore.swift | revision |
| qooViewer/ViewModels/LayoutStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/LayoutStore.swift | init |
| qooViewer/ViewModels/ViewerViewModel.swift | init |
| qooViewer/ViewModels/ViewerViewModel.swift | pendingLayoutReplacementStatus |
| qooViewer/Views/BookExportFormatSettingsView.swift | preferences |
| qooViewer/Services/Persistence/ItemRecordRow.swift | (ファイルの先頭) |
| qooViewer/Models/BookLayoutSettings.swift | legacyAnchor |
| qooViewer/Models/BookLayoutSettings.swift | legacyFileNodeIdentifier |
| qooViewer/Models/BookMetadata.swift | isEmpty |
| qooViewer/Models/BookMetadata.swift | legacyAnchor |
| qooViewer/Models/Bookmark.swift | legacyAnchor |
| qooViewer/Models/Bookmark.swift | legacyFileNodeIdentifier |
| qooViewer/Models/CollectionItem.swift | coverState |
| qooViewer/Models/CollectionItem.swift | legacyAnchor |
| qooViewer/Views/ContentView.swift | bookOrHome |
| qooViewer/Views/ContentView.swift | makeViewerModel |
| qooViewer/Views/ContentView.swift | secretFolderStore |
| qooViewer/Views/ViewerView.swift | init |
| qooViewer/Views/ViewerView.swift | recentFilesStore |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2-1 | metadataExportTakesTheIdentifierFromTheRecord(LibraryImportTests。記録の識別子を書き、記録の無い本は書かない)・legacyMetadataColumnsSurviveUpdates(RecordsTests。旧列の識別子は値の型の欄ではなく移行の口で読む) | CI |
| 2-2 | `make-plan.py --count` の値を表 2 に書き、合意を受ける | CI(数えるだけ) |
| 2-3 | `Records.insert` の I17 の分岐(表を読めなかった回は足さない)を `ItemRecords` の足す所がすべて通る(`register`・移行とも `records.insert`)。取得を失敗させる手段が無いので自動のテストは無い(表 7) | コードで確かめる |
| ItemRecordRow | itemRecordsSurviveReopening(StorePersistenceTests。保存 → 閉じる → 開き直し)、ItemRecordsTests の全部 | CI |
| rows | fieldIndexFollowsWrites(RecordsTests。足す・直す・消すの後に索引の答えが全部の行を選んだ答えと合う) | CI |
| legacyAnchors | migrationMergesTheFourTables(ItemRecordsTests。ほかに migrationRunsEvenWhenRecordsWereWrittenFirst・migrationTakesTheNewestBookmark)、legacyMetadataColumnsSurviveUpdates(RecordsTests) | CI |
| init(ItemRecords) | oneRecordPerItem(ほか既存の同定・付け替え・取り込みのテスト: ItemRecordsTests・BookRecordRelocatorTests・ExternalMoveTests・LibraryImportTests・RecentFilesAndAccessTests・CollectionStoreTests・AutoRenameServiceTests)。全体の件数 | CI |
| init(ストア・付け替え・ビューア) | recordOnlyWritesAreSavedByTheStore(StorePersistenceTests。記録だけを書いた回もストアの保存で残る)と、既存のストアのテスト全部 | CI |
| save | itemRecordsSurviveReopening(StorePersistenceTests) | CI |
| updateRecordForTesting | booksOnAnAbsentVolumeAreNeverSwept(ほか CollectionStoreTests のボリューム UUID・デバイス番号を書き換えるテスト) | CI |
| 記録を鍵で引く | lookupWithAVariableNamedLikeTheField(ItemRecordsTests。I2)・oneRecordPerItem(末尾の `/`) | CI |
| 記録を iノードで引く | keysSharingAnIdentifier(ItemRecordsTests)・tenThousandRecords(ItemRecordsStageSixTimingTests。1 万件の照合の時間を前後で測る、添付に出す。合否にしない) | CI |
| 札の付いた記録を集める(`keep`) | keepDropsUnownedRecords(ItemRecordsTests。ほかに manyKeysAtOnce) | CI |
| 移行の旧列の読み | migrationMergesTheFourTables(ItemRecordsTests) | CI |
| 書き出しの識別子の出どころ | metadataExportTakesTheIdentifierFromTheRecord(LibraryImportTests) | CI |
| 記録の書き込みと保存 | mountVolumeAndExternalCoverPathSurviveReopening(StorePersistenceTests。記録はほかの行の保存に乗る)・tenThousandRecords(1 万件の登録・付け替え・整理の時間を前後で測る) | CI |
| 表 1 の 1・3 | `scripts/ci/check-all.sh` の台帳で、`ItemRecord` と 4 つのモデルの旧列への参照が窓口のフォルダ・モデルのファイル・テストの外に 0(CI の材料で台帳を作り直して確かめる) | CI(台帳) |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 先送り | I14(保存の範囲: 共有のコンテキストの保存が他のストアの未保存の変更も保存する)は段 8 | 段の表の I14 の行は段 8 で取引に分けると決めてある(db-commonization-plan-2026-12-14.md:432)。段 6 は今と同じくメインのコンテキストの上 |
| 先送り | `QooViewerApp.modelTypes` の `ItemRecord.self` は段 8 | db-commonization-plan-2026-12-14.md:491(型の一覧は段 8 で窓口へ) |
| 根拠を求められた判断 | ItemRecordsTests の移行のテストは、旧列を持つ行をモデルで作り続ける(元の計画は「段 6 まで」モデルで作るとした) | 窓口の行の型は旧列を持たず、旧列へ書く口も無い(段 1〜5 の決まり。BookmarkRow.swift:11・BookLayoutRow.swift:11)。旧列を書くのは古いアプリだけなので、その状態はモデルで作るしかない。数えるのは窓口の行へ移す |
| 範囲外 | 4 つのモデルの旧列(ブックマーク・識別子)そのものは消さない | 列を消すとスキーマが変わり、古いアプリで開かれたときの戻り道(移行の条件「表が空」)が無くなる(ItemRecord.swift の型コメント、ItemRecords.migrateIfNeeded のコメント) |
| 根拠を求められた判断 | 表 2-3(記録の表を読めなかった回は足さない)に自動のテストが無い | 窓口の I17 そのものにもテストが無い(段 1〜5 の RecordsTests にも無い)。SwiftData の取得を失敗させる手段が無い(スキーマに無い型の取得は落ちうる)。`ItemRecords` が記録を足すのは `records.insert` の 2 か所だけで、コードで確かめた |
| 根拠を求められた判断 | 欄の索引(`FieldIndex`)をクラスにした | 値の型で書いた初版は、1 万行の足し込みで 1 行ごとに索引の辞書全体を写し、登録が 0.59 → 1.29 秒に遅くなった(段 6 の実測)。クラスにして 0.51 秒 |
| 根拠を求められた判断 | 計画の道具 scripts/dev/make-plan.py の `--consumed` を直した(表 5 の関数の欄に「(ファイルの先頭)」を書けるように) | 型の直下の `let` や `import` を消した行は囲む宣言が無く「(ファイルの先頭)」と出るが、表 5 にその名前を書いても照合できなかった(段 6 の実施で踏んだ)。アプリのコードではない |
| 根拠を求められた判断 | .claude/rules/persistence-and-saved-data.md の窓口へ移した表の一覧に `ItemRecordRow` を足した | 規則の一覧が段 6 の後の姿と合わなくなるため(docs/06 と同じ扱い) |
