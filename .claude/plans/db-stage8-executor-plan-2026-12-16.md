# DB 段 8: 行の窓口の実行者をメインの外へ、メインのコンテキストを消す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 窓口(`Records`)の中の `ModelContext` を 1 つにし、専用の直列のキュー(実行者)の上で作って使う。モデルの読み込み・書き込み・保存はすべて実行者の上で行い、メインは値の写し(`Table`)だけを持つ。書き込みは写しを直してから、順に実行者へ送る(主計画の段 8、R4・R8) |
| 2 | アプリから `mainContext`・`@Environment(\.modelContext)`・`.modelContainer`・`.modelContext` を消し、`ModelContext` への参照を窓口(qooViewer/Services/Persistence/)の外で 0 にする(台帳の occ.tsv で確かめる) |
| 3 | 書き込みと保存は窓口の中で組にする(依頼者の判断 2026-12-16): 書く口は、書いたメインの処理の 1 回が終わったところで保存を 1 回、実行者へ送り(待たない)、機能は保存を呼ばない。`deferred`・`flush`・各ストアの `save`・`ItemRecords.save`・ビューアの 0.4 秒の予約・実行者の 15 秒後の保存は外す(はじめは「なるべく v1.90 と同じ」に従い 15 秒後の保存を入れたが、呼び出し元までたどると拾う書き込みが無かった ―― 表 7) |
| 4 | 保存を待つのは、結果を使う所(下書きの移行・表紙の分離の移行)と終了とテストだけ(`waitForWrites`)。ほかの所でメインは保存を待たない |
| 5 | 表を最初に読むとき(起動の窓の前・ライブラリ機能を ON にした後のコレクション・`release` の後)は、読むのは実行者で、メインは読み終えるまで待つ(今と同じ時期)。主計画の「読み終えるまで窓を隠し、メインを止めない」をこの段で入れるかは依頼者が決める(表 7 の 1 行目。推奨は入れない) |
| 6 | settings.json(qooMeta の規則の差分)の保存を、corpus.json と同じ形で FileIO の上へ移す(主計画「## 総点検を受けた見直し」の 2) |
| 7 | 見える振る舞い・保存データの中身は変えない(R5) |
| 8 | 保存でメインがする仕事を、前後で同じテスト(1 万行)で測り、コミットメッセージに書く |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 2-1 | ―― | コードの量(`make-plan.py --count f0251ac2` の値。段 8 の前から): アプリのコードは行 +445・-409(差 +36)、型の宣言 差 +1(実行者)、func 差 +12。増えるのは実行者(キュー・モデルの対応表・送る仕事・待つ口)と settings.json の保存の 1 つずつの書き込み、窓口の保存の予約(`saveAtEndOfTurn`・`sendQueuedSave`)。減るのは QooViewerApp の `.modelContainer`・`.modelContext` の 10 か所、AppStores・Dependencies・MetadataEditorView の `modelContext`、BookMetadataStore の `lastSaveErrorMessage`、書き込みの口の `deferred`(84 か所)・`flush` と各ストア・`ItemRecords` の保存の呼び出し(約 40 か所)・ビューアのデバウンス | なし(保守の量) | ―― | ―― |
| 2-2 | 保存はメインで行う(主計画の G5・規則 .claude/rules/persistence-and-saved-data.md:24-25・docs/06-persistence.md:67 は「deferred は呼ぶ側の `flush` まで保存しない、窓口は保存を予約しない」と書くが、`flush` されなかった分はメインのコンテキストの自動保存が約 15 秒後に書いている ―― 表 7)。書き込みのたびに `modelContext.save()`(Records.swift:382-397)、deferred の書き込みは呼ぶ側の `flush` か、自動保存(保存していない最初の変更から約 14.5 秒後。画面の出来事でも保存されうる ―― 表 7 の実測) | 保存は実行者で行う。書く口が、書いたメインの処理の 1 回の終わりに保存を 1 回送る(同じ処理の中の書き込みは 1 回の保存、`await` をまたぐ処理は前と後で分かれる)。機能は保存を呼ばない。`flush` されなかった分の約 15 秒後の保存と、自動保存の画面の出来事による保存は無くなる。ページ送りは送った回ごとに保存する(以前は止まって 0.4 秒後)。メインは保存を待たない | 保存データ(中身は同じ。書く所がメインの外へ) | なし(画面は窓口の写しを読み、保存を待たない) | docs/06-persistence.md:72-78(書き込みと保存は窓口の中で組)・:80-82(待つのは `waitForWrites`)・:91-92(レイアウト)・:104-105(同定の記録)・:151-153(規約 10)・:567、.claude/rules/persistence-and-saved-data.md:14-18・25-28、CLAUDE.md:31 |
| 2-3 | 終了のときに保存していない変更は無い(書いたメインの仕事の終わりに自動保存される) | 終了のとき(`applicationWillTerminate`)に実行者に残った仕事を待って保存してから終わる | 保存データ(終了の直前の書き込みが残る ―― 今と同じ) | 終了 | docs/06-persistence.md:103-106 |
| 2-4 | 下書きの移行は、メタデータのストアが保存の失敗を残す `lastSaveErrorMessage` を見て、失敗ならファイルを消さない(MetadataDraftStore.swift:72) | 移行は呼ぶ所(AppStores.swift:335)から窓口を受け取り、`waitForWrites` の結果が失敗ならファイルを消さない。`lastSaveErrorMessage` は消す(読む所は移行だけ) | ファイル(drafts.json を消すかの判定 ―― 同じ) | なし(起動の移行) | docs/06-persistence.md:79 |
| 2-5 | settings.json の保存はメインで同期に書く(MetadataRulesStore.swift:492-500) | FileIO の上で書く(corpus.json の保存 MetadataCorpusStore.swift:142-160 と同じ形。順は保つ) | ファイル(中身は同じ) | なし | docs/06-persistence.md の qooMeta の規則の節(実装で行番号を書く) |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| init | `Records.init(container: ModelContainer)`(`init(modelContext:)` を置き換える。コンテキストは実行者の上で作る) |
| waitForWrites | `Records.waitForWrites() -> Bool`(新。実行者に送った仕事が済むのを待ち、残った変更を保存し、保存できたかを返す。呼ぶのは下書きの移行・表紙の分離の移行・終了・テストだけ) |
| withStoreContextForTesting | `Records.withStoreContextForTesting<T>(_ body: (ModelContext) throws -> T) rethrows -> T`(新。テストだけが使う口: 実行者の上でコンテキストを渡す。テストが SwiftData を直に組み・読む 24 ファイルの `library.context` の置き換え。アプリのコードからの呼び出しは台帳で 0) |
| rows | 変えない(写しから。最初に使う表は実行者で読み、メインは待つ) |
| insert | `deferred:` を外す(写しを直してから実行者へ送り、書いた回の終わりに窓口が保存を 1 回送る) |
| update | `deferred:` を外す(同じ) |
| delete | `deferred:` を外す(同じ。親を消したときに写しから外した子の id も実行者へ渡す) |
| rekeyBooks | 変えない(組は写しで決め、書き換えを実行者へ送る) |
| legacyAnchors | 変えない(実行者で読み、メインは待つ。起動の窓の前に 1 度 ―― AppStores.swift:580) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| モデルを扱う場所 | 全部の表がメインのコンテキスト(QooViewerApp.swift:2046・2070・2106、AppStoresDependencies.swift:61)。窓口の写しとモデルを Records が一緒に持つ(Records.swift:407-423) | 自前の直列のキューの実行者(メインは写しだけ)・`@ModelActor`・メインのまま | 0・1・1 | 自前の直列のキューの実行者(メインは写しだけ) | ―― |
| 保存の時期 | deferred でない書き込みはその場で保存、`flush` はその場で保存、`flush` されなかった分はメインのコンテキストの自動保存が約 15 秒後(Records.swift:240-243・382-385、表 7 の実測)。ビューアは 0.4 秒止まってから `flush` | 窓口が書いた回の終わりに保存を送り、呼ぶ側は保存を呼ばない・実行者へ送る: その場の保存と `flush` は今と同じ所で、残った分は実行者が 15 秒後に保存・呼ぶ側の `flush` だけで保存・実行者のコンテキストの `autosaveEnabled` に任せる(実測で保存しない) | 1・1・1・1 | 窓口が書いた回の終わりに保存を送り、呼ぶ側は保存を呼ばない | 2-2 |
| 保存の結果を待つ所 | 下書きの移行(`lastSaveErrorMessage`)・表紙の分離の移行(`flush` の戻り値)・テスト。終了は待つ物が無い | 結果を使う所と終了とテストだけが `waitForWrites` で待つ・`flush` が毎回待つ | 0・1 | 結果を使う所と終了とテストだけが `waitForWrites` で待つ | 2-4 |
| 起動の表の読み込み | 最初の窓の前に、AppStores.init の中でメインが読む(BookmarkStore の `reload`、メタデータの init、`prepareItemRecords` の 4 つの `knownBookIDs` ―― AppStores.swift:333・576-593) | 実行者で読み、メインは待つ(窓の前)・読み終えるまで窓を隠し、メインを止めない | 0・2 | 実行者で読み、メインは待つ(窓の前) | ―― |
| ファイルの保存(qooMeta の 2 つ) | corpus.json は FileIO の上(MetadataCorpusStore.swift:142-160)、settings.json はメインで同期(MetadataRulesStore.swift:492-500) | 両方 FileIO の上(corpus.json の形)・両方メインのまま | 0・1 | 両方 FileIO の上(corpus.json の形) | 2-5 |
| 容れ物を作る所 | QooViewerApp.modelContainer が作り、開けないときの問い合わせ(NSAlert)と作り直しも同じ所(QooViewerApp.swift:196-270) | App に残し、窓口へは容れ物を渡す・窓口へ移す(問い合わせは App に残す) | 0・0 | App に残し、窓口へは容れ物を渡す | ―― |
| テストが保存先を直に見る所 | テストのライブラリのメインのコンテキスト `library.context`・`container.mainContext` を窓口と共有(InMemoryLibrary.swift:80-82) | 実行者の上でコンテキストを渡す口・テストのメインのコンテキストで、待ってから読む | 0・1 | 実行者の上でコンテキストを渡す口 | ―― |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/RecordExecutor.swift | (新: 直列のキュー・コンテキスト・表ごとの id → モデル・読み込み・送られた仕事・保存) |
| qooViewer/Services/Persistence/Records.swift | init |
| qooViewer/Services/Persistence/Records.swift | flush |
| qooViewer/Services/Persistence/Records.swift | waitForWrites |
| qooViewer/Services/Persistence/Records.swift | withStoreContextForTesting |
| qooViewer/Services/Persistence/Records.swift | legacyAnchors |
| qooViewer/Services/Persistence/Records.swift | insert |
| qooViewer/Services/Persistence/Records.swift | update |
| qooViewer/Services/Persistence/Records.swift | delete |
| qooViewer/Services/Persistence/Records.swift | rekeyBooks |
| qooViewer/Services/Persistence/Records.swift | table |
| qooViewer/Services/Persistence/Records.swift | link |
| qooViewer/Services/Persistence/Records.swift | unlink |
| qooViewer/Services/Persistence/Records.swift | relink |
| qooViewer/Services/Persistence/Records.swift | dropChildren |
| qooViewer/Services/Persistence/Records.swift | rekey |
| qooViewer/Services/Persistence/Records.swift | save |
| qooViewer/Services/Persistence/Records.swift | saveNow |
| qooViewer/Services/Persistence/Records.swift | add |
| qooViewer/Services/Persistence/Records.swift | remove |
| qooViewer/Services/Persistence/Records.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/RecordRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/CollectionRows.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookLayoutRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookMetadataRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookmarkRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/ItemRecordRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/PageLayoutRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/PageRotationRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/ReadingStateRow.swift | (ファイルの先頭) |
| qooViewer/Models/BookReadingState.swift | (ファイルの先頭) |
| qooViewer/Models/Bookmark.swift | (ファイルの先頭) |
| qooViewer/Models/BookLayoutSettings.swift | (ファイルの先頭) |
| qooViewer/Models/PageLayoutOverride.swift | (ファイルの先頭) |
| qooViewer/Models/PageRotationOverride.swift | (ファイルの先頭) |
| qooViewer/Models/BookMetadata.swift | (ファイルの先頭) |
| qooViewer/Models/BookLibrary.swift | (ファイルの先頭) |
| qooViewer/Models/BookCollection.swift | (ファイルの先頭) |
| qooViewer/Models/CollectionItem.swift | (ファイルの先頭) |
| qooViewer/Models/ItemRecord.swift | (ファイルの先頭) |
| qooViewer/App/AppStores.swift | init |
| qooViewer/App/AppStores.swift | (ファイルの先頭) |
| qooViewer/App/AppStoresDependencies.swift | live |
| qooViewer/App/AppStoresDependencies.swift | (ファイルの先頭) |
| qooViewer/App/QooViewerApp.swift | body |
| qooViewer/App/QooViewerApp.swift | applicationWillTerminate |
| qooViewer/App/QooViewerApp.swift | (ファイルの先頭) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | body |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookMetadataStore.swift | save |
| qooViewer/ViewModels/BookMetadataStore.swift | logSaveFailure |
| qooViewer/ViewModels/BookMetadataStore.swift | (ファイルの先頭) |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | migrate |
| qooViewer/App/AppStores.swift | prepareItemRecords |
| qooViewer/Services/Persistence/Records.swift | release |
| qooViewer/ViewModels/LayoutStore.swift | migrateCoverSeparation |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | save |
| qooViewerTests/Support/InMemoryLibrary.swift | `context` を `storeContext`(窓口の `withStoreContextForTesting`)へ |
| qooViewerTests/Support/AppStoresHarness.swift | 容れ物を渡す |
| qooViewerTests/Support/TestItemRecords.swift | 容れ物を渡す |
| qooViewerTests/Support/ViewerHarness.swift | 容れ物を渡す |
| qooViewerTests/RecordsTests.swift | `Records(container:)`・保存先を直に見る所を `withStoreContextForTesting` へ・保存を数える所は待ってから |
| qooViewerTests/RecordsParentChildTests.swift | 同 |
| qooViewerTests/StorePersistenceTests.swift | 同・閉じる前に `waitForWrites` |
| qooViewerTests/BookRecordRelocatorTests.swift | 保存先を直に見る所 |
| qooViewerTests/StoreSchemaGuardTests.swift | 保存先を直に見る所 |
| qooViewerTests/LibraryBackupTests.swift | 保存先を直に見る所 |
| qooViewerTests/NonBookFolderSweeperTests.swift | 保存先を直に見る所 |
| qooViewerTests/LibraryCleanupTests.swift | 保存先を直に見る所 |
| qooViewerTests/Identity/ItemRecordsTests.swift | 保存先を直に見る所 |
| qooViewerTests/ExternalMoveTests.swift | 保存先を直に見る所 |
| qooViewerTests/StackNestOpeningTests.swift | 保存先を直に見る所 |
| qooViewerTests/PageRotationTests.swift | `Records(container:)` |
| qooViewerTests/PageKeyRelocationTests.swift | 保存先を直に見る所 |
| qooViewerTests/LibraryDataPrunerTests.swift | 保存先を直に見る所 |
| qooViewerTests/CollectionStageFiveTimingTests.swift | `Records(container:)` |
| qooViewerTests/ViewerViewModelTests.swift | 保存先を直に見る所 |
| qooViewerTests/ReadingStateReplacementTests.swift | 保存先を直に見る所 |
| qooViewerTests/MetadataEditorModelTests.swift | `Stores.modelContext` を外す |
| qooViewerTests/LayoutStoreTests.swift | 保存先を直に見る所 |
| qooViewerTests/BookMetadataStoreTests.swift | 保存先を直に見る所 |
| qooViewerTests/RecordExecutorTests.swift | (新: 表 6 の新しいテスト) |
| qooViewerTests/RecordExecutorTimingTests.swift | mainTimeForTenThousandSavedWrites(新: 表 1 の 8 の前後の計測) |
| qooViewerTests/MetadataRulesStoreTests.swift | rulesSaveOffTheMainThread(新) |
| qooViewer/App/AppStores.swift | didSweepLibraryOrphans |
| qooViewer/App/QooViewerApp.swift | rotationMenuItems |
| qooViewer/Services/Persistence/BookLayoutRow.swift | rewritePageOrder |
| qooViewer/Services/Persistence/BookMetadataRow.swift | apply |
| qooViewer/Services/Persistence/BookmarkRow.swift | relocated |
| qooViewer/Services/Persistence/CollectionRows.swift | autoFolderURL |
| qooViewer/Services/Persistence/CollectionRows.swift | importMergeNames |
| qooViewer/Services/Persistence/ItemRecordRow.swift | fileNodeIdentifier |
| qooViewer/Services/Persistence/PageLayoutRow.swift | state |
| qooViewer/Services/Persistence/ReadingStateRow.swift | scalingMode |
| qooViewer/Services/Persistence/RecordRow.swift | children |
| qooViewer/Services/Persistence/RecordRow.swift | holdsManyRowsPerBook |
| qooViewer/Services/Persistence/RecordRow.swift | id |
| qooViewer/Services/Persistence/RecordRow.swift | parentRowType |
| qooViewer/Services/Persistence/RecordRow.swift | write |
| qooViewer/Services/Persistence/RecordRow.swift | yieldsToRelocatedRow |
| qooViewer/Services/Persistence/Records.swift | loadParents |
| qooViewer/Services/Persistence/Records.swift | models |
| qooViewer/Services/Persistence/Records.swift | send |
| qooViewer/Services/Persistence/Records.swift | sendDelete |
| qooViewer/Services/Persistence/Records.swift | tables |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | needsSave |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | saving |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | takeDataToSave |
| qooViewer/ViewModels/BookMetadataStore.swift | backfillIdentifiers |
| qooViewer/ViewModels/BookMetadataStore.swift | fillLocators |
| qooViewer/ViewModels/BookMetadataStore.swift | fillMissingFields |
| qooViewer/ViewModels/BookMetadataStore.swift | markSourceMetadataImported |
| qooViewer/ViewModels/BookMetadataStore.swift | pruneParsedOnlyRows |
| qooViewer/ViewModels/BookMetadataStore.swift | saveAndNotify |
| qooViewer/ViewModels/BookMetadataStore.swift | upsertAll |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | metadataGenerator |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | rulesStore |
| qooViewerTests/MetadataDraftStoreTests.swift | 下書きの移行へ窓口を渡す |
| qooViewerTests/MetadataWorkspaceTests.swift | 規則の保存を条件で待ってから読み直す |
| qooViewerTests/ViewerViewModelTests.swift | 保存を数える所を `countSaves` へ |
| qooViewer/Views/ViewerView.swift | (コメントだけ: 共有の `mainContext`・同期の保存の記述を窓口の形へ) |
| qooViewer/Views/LibraryExportWindow.swift | (コメントだけ: `ModelContext` の記述を窓口へ) |
| qooViewer/Services/Identity/ItemRecords.swift | (ファイルの先頭) |
| qooViewer/Services/LastUsedFolderMemory.swift | (ファイルの先頭) |
| qooViewer/Services/LibraryImportExportService.swift | (ファイルの先頭) |
| qooViewer/ViewModels/AutoRenameStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookRecordRelocator.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookmarkStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/CollectionStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | (ファイルの先頭) |
| qooViewer/ViewModels/HomeMenuDirectoryStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/LastActiveBookStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/RecentFilesStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/ViewerViewModel.swift | (ファイルの先頭) |
| qooViewer/Views/ContentView.swift | (ファイルの先頭) |
| qooViewerTests/BookmarkKeyResolutionTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/FeatureTogglePersistenceTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/Identity/ItemRecordsStageSixTimingTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/LibraryImportTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/MetadataGeneratorTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/RecentFilesAndAccessTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/StackNestPageFailureTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewerTests/StackNestReadingSyncTests.swift | 書き込みの口の `deferred`・`flush`・`ItemRecords.save` の呼び出しを外す・`closeReadingSync` への改名 |
| qooViewer/Services/Persistence/RecordExecutor.swift | saveIfChanged |
| qooViewer/Services/Persistence/RecordExecutor.swift | saveLater |
| qooViewer/Services/Persistence/RecordExecutor.swift | savingLater |
| qooViewer/Services/Persistence/Records.swift | saveAtEndOfTurn |
| qooViewer/Services/Persistence/Records.swift | saveIsQueued |
| qooViewer/Services/Persistence/Records.swift | sendQueuedSave |
| qooViewer/ViewModels/BookMetadataStore.swift | applyUpsert |
| qooViewer/ViewModels/BookMetadataStore.swift | delete |
| qooViewer/ViewModels/BookMetadataStore.swift | importSourceMetadata |
| qooViewer/ViewModels/BookMetadataStore.swift | notifyChanged |
| qooViewer/ViewModels/BookMetadataStore.swift | reconcileBookIDIfMoved |
| qooViewer/ViewModels/BookMetadataStore.swift | upsert |
| qooViewer/ViewModels/LayoutStore.swift | acceptCurrentContent |
| qooViewer/ViewModels/LayoutStore.swift | applyCoverPageKey |
| qooViewer/ViewModels/LayoutStore.swift | applyExternalCover |
| qooViewer/ViewModels/LayoutStore.swift | applyImportedLayout |
| qooViewer/ViewModels/LayoutStore.swift | clearCoverOverride |
| qooViewer/ViewModels/LayoutStore.swift | clearPageLayoutStates |
| qooViewer/ViewModels/LayoutStore.swift | clearShelfCover |
| qooViewer/ViewModels/LayoutStore.swift | deleteLayoutRow |
| qooViewer/ViewModels/LayoutStore.swift | discardPageLayout |
| qooViewer/ViewModels/LayoutStore.swift | existingOrNewSettings |
| qooViewer/ViewModels/LayoutStore.swift | importSourceLayoutIfNeeded |
| qooViewer/ViewModels/LayoutStore.swift | notifyChanged |
| qooViewer/ViewModels/LayoutStore.swift | reconcileBookIDIfMoved |
| qooViewer/ViewModels/LayoutStore.swift | repairStalePageKeys |
| qooViewer/ViewModels/LayoutStore.swift | replaceShelfCoverImage |
| qooViewer/ViewModels/LayoutStore.swift | saveAndNotify |
| qooViewer/ViewModels/LayoutStore.swift | setContrastCorrectionEnabled |
| qooViewer/ViewModels/LayoutStore.swift | setCoverCropAnchor |
| qooViewer/ViewModels/LayoutStore.swift | setForcedDisplayMode |
| qooViewer/ViewModels/LayoutStore.swift | setPageLayoutState |
| qooViewer/ViewModels/LayoutStore.swift | setPageLayoutStates |
| qooViewer/ViewModels/LayoutStore.swift | setPageOrderOverride |
| qooViewer/ViewModels/LayoutStore.swift | setPageRotation |
| qooViewer/ViewModels/LayoutStore.swift | setReadingDirectionOverride |
| qooViewer/ViewModels/LayoutStore.swift | setShelfCoverPageKey |
| qooViewer/ViewModels/LayoutStore.swift | updateSettings |
| qooViewer/ViewModels/LayoutStore.swift | writePageStates |
| qooViewer/ViewModels/LayoutStore.swift | writeRotations |
| qooViewer/Views/ViewerView.swift | handleOnDisappear |
| qooViewer/Views/ViewerView.swift | returnToWelcome |
| qooViewer/Services/Identity/ItemRecords.swift | backfill |
| qooViewer/Services/Identity/ItemRecords.swift | keep |
| qooViewer/Services/Identity/ItemRecords.swift | merge |
| qooViewer/Services/Identity/ItemRecords.swift | register |
| qooViewer/Services/Identity/ItemRecords.swift | rekey |
| qooViewer/Services/Identity/ItemRecords.swift | save |
| qooViewer/Services/LastUsedFolderMemory.swift | adoptLegacyBookmark |
| qooViewer/Services/LastUsedFolderMemory.swift | remember |
| qooViewer/Services/LibraryImportExportService.swift | applyReadingStates |
| qooViewer/Services/LibraryImportExportService.swift | exportBookmarks |
| qooViewer/Services/LibraryImportExportService.swift | exportCollections |
| qooViewer/Services/LibraryImportExportService.swift | exportLayouts |
| qooViewer/ViewModels/AutoRenameStore.swift | add |
| qooViewer/ViewModels/AutoRenameStore.swift | adoptLegacyBookmarks |
| qooViewer/ViewModels/AutoRenameStore.swift | adoptLegacyVolumes |
| qooViewer/ViewModels/AutoRenameStore.swift | relocate |
| qooViewer/ViewModels/AutoRenameStore.swift | relocateTargets |
| qooViewer/ViewModels/BookRecordRelocator.swift | apply |
| qooViewer/ViewModels/BookmarkStore.swift | addBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | renameBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | renumberBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | repairStalePageKeys |
| qooViewer/ViewModels/BookmarkStore.swift | resolveKeys |
| qooViewer/ViewModels/BookmarkStore.swift | restore |
| qooViewer/ViewModels/CollectionStore.swift | add |
| qooViewer/ViewModels/CollectionStore.swift | adoptLegacyAutoFolderVolumes |
| qooViewer/ViewModels/CollectionStore.swift | applyBookRelocation |
| qooViewer/ViewModels/CollectionStore.swift | createCollection |
| qooViewer/ViewModels/CollectionStore.swift | createLibrary |
| qooViewer/ViewModels/CollectionStore.swift | delete |
| qooViewer/ViewModels/CollectionStore.swift | deleteAll |
| qooViewer/ViewModels/CollectionStore.swift | deleteItems |
| qooViewer/ViewModels/CollectionStore.swift | deleteRecording |
| qooViewer/ViewModels/CollectionStore.swift | ensureDefaultLibrary |
| qooViewer/ViewModels/CollectionStore.swift | insertPlannedItems |
| qooViewer/ViewModels/CollectionStore.swift | markAllCoversPending |
| qooViewer/ViewModels/CollectionStore.swift | markCoversPending |
| qooViewer/ViewModels/CollectionStore.swift | markFailedCoversPending |
| qooViewer/ViewModels/CollectionStore.swift | move |
| qooViewer/ViewModels/CollectionStore.swift | notifyChanged |
| qooViewer/ViewModels/CollectionStore.swift | performDeletion |
| qooViewer/ViewModels/CollectionStore.swift | performRemoval |
| qooViewer/ViewModels/CollectionStore.swift | reapply |
| qooViewer/ViewModels/CollectionStore.swift | reconcileBookIDIfMoved |
| qooViewer/ViewModels/CollectionStore.swift | recordSyncFolderVolumes |
| qooViewer/ViewModels/CollectionStore.swift | relocateAutoFolders |
| qooViewer/ViewModels/CollectionStore.swift | remove |
| qooViewer/ViewModels/CollectionStore.swift | removeItems |
| qooViewer/ViewModels/CollectionStore.swift | rename |
| qooViewer/ViewModels/CollectionStore.swift | renameGroupsClashingWithDefaultName |
| qooViewer/ViewModels/CollectionStore.swift | reorderLibraries |
| qooViewer/ViewModels/CollectionStore.swift | restore |
| qooViewer/ViewModels/CollectionStore.swift | restoreItems |
| qooViewer/ViewModels/CollectionStore.swift | saveAndNotify |
| qooViewer/ViewModels/CollectionStore.swift | setAutoFolder |
| qooViewer/ViewModels/CollectionStore.swift | setAutoFolderSyncs |
| qooViewer/ViewModels/CollectionStore.swift | setCoverAppearance |
| qooViewer/ViewModels/CollectionStore.swift | setCoverReady |
| qooViewer/ViewModels/CollectionStore.swift | setCoverStatus |
| qooViewer/ViewModels/CollectionStore.swift | setPinnedCollection |
| qooViewer/ViewModels/CollectionStore.swift | updateCollection |
| qooViewer/ViewModels/CollectionStore.swift | updateItem |
| qooViewer/ViewModels/CollectionStore.swift | updateLibrary |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | init |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | relocate |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | sync |
| qooViewer/ViewModels/LastActiveBookStore.swift | record |
| qooViewer/ViewModels/RecentFilesStore.swift | copyAnchors |
| qooViewer/ViewModels/RecentFilesStore.swift | insert |
| qooViewer/ViewModels/RecentFilesStore.swift | registerIfMissing |
| qooViewer/ViewModels/ViewerViewModel.swift | closeReadingSync |
| qooViewer/ViewModels/ViewerViewModel.swift | discardReadingState |
| qooViewer/ViewModels/ViewerViewModel.swift | flushPendingSave |
| qooViewer/ViewModels/ViewerViewModel.swift | importAutoTOCEntries |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys |
| qooViewer/ViewModels/ViewerViewModel.swift | loadCurrentSpread |
| qooViewer/ViewModels/ViewerViewModel.swift | persistState |
| qooViewer/ViewModels/ViewerViewModel.swift | releaseResources |
| qooViewer/ViewModels/ViewerViewModel.swift | reloadBookmarks |
| qooViewer/ViewModels/ViewerViewModel.swift | saveDebounceTask |
| qooViewer/ViewModels/ViewerViewModel.swift | scheduleSave |
| scripts/ci/check-api-bans.py | (ファイルの先頭) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2-1 | `make-plan.py --count` の値を表 2 に書き、合意を受ける | CI(数えるだけ) |
| 2-2 | writesAreSavedWithoutAnyCall(RecordExecutorTests。既存 deferredWritesAreSavedLater を置き換える: 使い捨てのストアで insert・update・delete をし、保存を呼ばずに保存の知らせを数え、その回の中では 0 回、条件を待つ(`eventually`)と 1 回になり、別の容れ物で開き直すと全部が書かれている) | CI |
| 2-2 | writesAreSavedAtTheEndOfTheTurn(RecordsTests。既存 deferredWritesWaitForFlush を置き換える: 同じ回の足す・直す・消すは、その回の中では保存されず、回が終わると 1 回保存される) | CI |
| 2-2 | insertsInOneTurnSaveOnce(RecordsTests。既存 deferredBookmarkInsertsSaveOnce を置き換える: 同じ回の 20 行の追加は 1 回の保存、保存するものが無ければもう保存しない) | CI |
| 2-2 | readingPositionSavesWhileOthersKeepWriting(ViewerViewModelTests。既存 readingPositionSavesWhileOthersKeepWritingDeferred を直す: ほかの書き手が書き続けても、読書位置はページを送った回の終わりに保存される) | CI |
| 2-2 | sendingASaveDoesNotWait(RecordExecutorTests。既存 flushDoesNotWait の名前を変える: 実行者を止めた間に保存の送りがメインで返り、止めを外すと保存される) | CI |
| 2-2 | savesDoNotRunOnTheMainThread(RecordExecutorTests。新: 保存の知らせ `ModelContext.didSave` を受けたスレッドがメインでない。書き込みの口はメインで返る) | CI |
| 2-3 | waitForWritesSavesEverything(RecordExecutorTests。新: 1 万行を足して `waitForWrites` が true を返し、閉じて開き直すと全部ある ―― 終了の口が呼ぶもの) | CI |
| 2-4 | draftsMoveIntoTheDatabase(MetadataDraftStoreTests。窓口を渡すだけで期待は今のまま) | CI |
| 2-4 | metadataUpsertAllSavesOnce(RecordsTests。`lastSaveErrorMessage` の期待を消し、待ってから保存の回を数える) | CI |
| 2-5 | rulesSaveOffTheMainThread(MetadataRulesStoreTests。新しいファイル。新: 続けて 2 回変え、読み直すまで条件を待つと後の中身が残る) | CI |
| 2-5 | legacyFormatsAreMigratedOnce(MetadataRulesStoreTests。既存を直す: 読み直しを条件で待つ) | CI |
| init | writesSurviveReopening(RecordsTests。`Records(container:)` で作り、待ってから開き直す) | CI |
| waitForWrites | waitForWritesSavesEverything(RecordExecutorTests) | CI |
| withStoreContextForTesting | migrationMergesTheFourTables(Identity/ItemRecordsTests。モデルを実行者の上で直に組む) | CI |
| rows | rowsReturnsEveryRowOfAMultiRowTable(RecordsTests) | CI |
| insert | insertKeepsOneRowPerBook(RecordsTests) | CI |
| insert | writesKeepTheirOrder(RecordExecutorTests。新: 同じ行の別々の欄を交互に 1,000 回書き、待って開き直すと、それぞれの最後の値) | CI |
| update | writesKeepTheirOrder(RecordExecutorTests) | CI |
| delete | deletingAParentRemovesChildrenAndGrandchildren(RecordsParentChildTests) | CI |
| release | releaseDropsTheExecutorModels(RecordExecutorTests。新: 表を手放して読み直した後の update が、読み直したモデルへ書かれる) | CI |
| release | releasedTablesAreReadAgain(RecordsParentChildTests) | CI |
| rekeyBooks | rekeyFollowsPlanRules(RecordsTests) | CI |
| legacyAnchors | legacyMetadataColumnsSurviveUpdates(RecordsTests) | CI |
| モデルを扱う場所 | savesDoNotRunOnTheMainThread(RecordExecutorTests。台帳で `ModelContext` への参照が qooViewer/Services/Persistence/ の外に 0 も見る) | CI(台帳) |
| 保存の時期 | writesAreSavedWithoutAnyCall(RecordExecutorTests) | CI |
| 保存の時期 | writesAreSavedAtTheEndOfTheTurn(RecordsTests) | CI |
| 保存の結果を待つ所 | waitForWritesSavesEverything(RecordExecutorTests) | CI |
| 保存の結果を待つ所 | upgradeFrom1_54KeepsTheMigratedCovers(StorePersistenceTests。表紙の分離の移行が待ってから済みを返す) | CI |
| 起動の表の読み込み | itemRecordsSurviveReopening(StorePersistenceTests) | CI |
| ファイルの保存(qooMeta の 2 つ) | rulesSaveOffTheMainThread(MetadataRulesStoreTests) | CI |
| 容れ物を作る所 | currentSchemaIsTheLatestRecordedGeneration(StoreSchemaGuardTests。今のまま) | CI |
| テストが保存先を直に見る所 | migrationMergesTheFourTables(Identity/ItemRecordsTests) | CI |
| 表 1 の 8(メインの仕事) | mainTimeForTenThousandSavedWrites(RecordExecutorTimingTests。新: 1 万行の表で、ビューアと同じページ送り(1 回の処理に update 1 回)を 1,000 回してメインで使った時間と保存の回数、1 回の処理の中の update 1,000 回、メタデータの一括登録 1 万件を、前と後で同じテストで測り、添付と標準出力へ。合否にしない。結果はコミットメッセージ) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り(依頼者の判断) | 表を最初に読むときにメインが待つ形を、窓を隠してメインを止めない形にする(主計画「## 総点検を受けた見直し」の 2)。採らないと、総点検の X5(最初の読みでメインが待つ)は残る: 起動の窓の前の読み込み、ライブラリ機能を ON にした後に初めて使うコレクションの表(AppStores.swift:592-594 の条件の内側)、`release` の後の読み直し(Records.swift:166-168)。段 4 の起動の +0.2 秒(docs/06-persistence.md:98-99)も残る | 窓を隠す形には、ストアを作ってから読み終えるまでを扱う状態が要る: 読み終える前に作られるメニュー(ブックマーク・ホーム)、その間に届いた「開く」(LaunchCoordinator)、`\.records` から直に読む画面、ライブラリ機能を ON にした直後の一覧。今の起動は最初の窓の前に AppStores.init の中で全部の表を読む(AppStores.swift:333・576-594)。今の利用者のストアは約 3,500 行(Release のストアを WAL を除いて数えた: メタデータ 2,504・ブックマーク 504・ページのレイアウト 274・読書位置 264)。5 万行でストアの init が約 0.8 秒長くなる(docs/06-persistence.md:98-99)ので、今の量なら約 0.06 秒(比例の見積もり)。主計画の段 8 の確かめ「5 万行の読み込み中のメインの最大の隙間」(db-commonization-plan-2026-12-14.md:199)は、この形を採るときのテストで、採らないなら測るものが無い(メインは読み終えるまで待つ) |
| 根拠を求められた判断 | 書き込みと保存を窓口の中で組にする: 書く口が書いたメインの処理の終わりに保存を送り、`deferred`・`flush`・各ストアと `ItemRecords` の保存の呼び出し・ビューアの 0.4 秒の予約・実行者の 15 秒後の保存を外す(依頼者の判断 2026-12-16。先に「なるべく v1.90 と同じ」に従い、`flush` されなかった分を 15 秒後に保存する形を入れた) | 呼び出し元までたどると、保存を呼ばずに終わる書き込みは見た範囲で無かった(メタデータ・ブックマーク・コレクションの書き込みはどれも関数の終わりに `save()`・`flush()`・`saveAndNotify()` を呼び、`ItemRecords` の書き込みは呼び出し元が `records.save()` かストアの保存を続けていた)ので、15 秒後の保存は拾うものが無かった。その実測(先の形の根拠): 今のメインのコンテキストは自動保存が有効。2026-12-16 の実測(スクラッチパッド、macOS 27): 起動の前に作った容れ物では最初の 1 回だけすぐ保存し、以後は保存していない最初の変更から 14.5 秒後に保存した。メインの外の直列のキューで持つコンテキストは、`autosaveEnabled` が `true` でも 65 秒のあいだ一度も保存しなかった。ページ送り 1,000 回(RecordExecutorTimingTests): 前はメイン 0.0037 秒・保存 1 回(止まってから)、後は 0.0032 秒・999 回(保存は実行者) |
| 根拠を求められた判断 | `@ModelActor` を使わない | 試作で、`@ModelActor` はメインで作っても `Task.detached` の中で作ってもメインで走り、自前のキューを実行者にした型はメインの外で走った(提案 .claude/plans/db-commonization-proposal-2026-12-13.md §6.3・§6.6) |
| 根拠を求められた判断 | 容れ物の作成・開けないときの問い合わせ・作り直し・スキーマの世代(QooViewerApp.modelContainer・StoreSchemaGuard)は App に残す。台帳の確かめは「`ModelContext` への参照が窓口の外に 0」にする(段の一覧の「SwiftData の記号への参照が窓口の外に 0」から狭める) | 問い合わせ(NSAlert)は UI で機能の側(提案 §6.3「利用者に尋ねる画面は機能側」)。`ModelContainer` はスレッドをまたいで使える型で、メインが持ってもモデルに触れない。モデルに触れるのはコンテキストだけ |
| 根拠を求められた判断 | テストの口 `withStoreContextForTesting` を窓口に置く | テスト 24 ファイルが SwiftData を直に組み・読む(InMemoryLibrary の `context`、`container.mainContext`)。実行者のコンテキストと別のコンテキストで読むと、そのコンテキストが前に読んだモデルの古い値を返しうる。同じコンテキストを実行者の上で使えば今のテストの意味が変わらない |
| 根拠を求められた判断 | corpus.json の起動の読み込み(MetadataCorpusStore.swift:38-40)と settings.json の読み込み(MetadataRulesStore.swift:456-480)は、表 7 の 1 行目の判断に従う: 採るならこの段で同じ形(窓の前に実行者・FileIO で読む)に入れる。採らないなら、DB の表と同じく窓の前にメインが読む形のまま残し、段 10・11 へも回さない(主計画が段 8 へ前倒しした理由は窓を隠す形に乗せるためで、それが無ければ移す先の形が無い ―― 総点検 X6 は残る) | 主計画「## 総点検を受けた見直し」の 2(db-commonization-plan-2026-12-14.md:102-103)。保存の側(settings.json の保存を FileIO へ)は判断に依らずこの段で入れる(表 1 の 6) |
| 範囲外 | 本の表の旧列(ブックマーク・識別子)を読む `legacyAnchors` を非同期にする | 起動の窓の前に 1 度だけ(`prepareItemRecords` の中の `ItemRecords.migrateIfNeeded` ―― AppStores.swift:580)。上の見送りと同じく窓の前の読み込みの扱いに従う |
| 範囲外 | 保存先を GRDB などへ載せ替える(保存の時期の問題は無くなる: 書き込みはその場で確定する) | 依頼者の判断 2026-12-16: 段 8 は SwiftData のまま。載せ替えるなら別の作業として計画を作り、保存データの移し替えも窓口(Services/Persistence/)の中で閉じる(.claude/requirements.md Q37) |
| 根拠を求められた判断 | settings.json の保存を FileIO へ移した後、規則を変えた直後(ミリ秒の間)に終了すると、その変更が残らないことがある。終了の口では待たない | 書き込みは `.atomic` でファイルは前か新しい中身のどちらか。規則を変えて同じ瞬間に終了する場面は現実的でない(Q09)。照合役の指摘(.review.md)を振り分けた |
