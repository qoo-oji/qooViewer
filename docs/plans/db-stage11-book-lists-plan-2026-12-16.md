# DB 段 11: 履歴・OFF の間に変わった本・母体の記録を行へ

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 本ごとの 3 つの一覧(履歴 `recentBookEntries`・ライブラリ機能が OFF の間に表紙の指定が変わった本 `qooViewer.collections.booksChangedWhileLibraryDisabled`・メタデータ生成の母体の記録 corpus.json)を、行の窓口 `Records` の表(値の型 3 つ・`@Model` 3 つ)へ移す(主計画の段 11、提案 §7 の S1〜S3。R6「本ごとの情報は SwiftData の行へ」) |
| 2 | 3 つの自前の付け替え(`RecentFilesStore.relocate`・`CollectionCoverExtractor.relocateBooksChangedWhileDisabled`・`MetadataCorpusStore.relocate`)と、履歴の手がかりの写し(`RecentFilesStore.copyAnchors` の履歴の分)を消し、`BookRecordRelocator.apply` の付け替え(知っている本に 3 つの表を足し、`Records.rekeyBooks` を表ごとに呼ぶ)へ通す。手がかりの記録は今の `ItemRecords.rekey` が同じ計画で動かす |
| 3 | 窓口(`Records`)に口を足さない。使うのは今の `insert`・`insert(_:anchors:)`・`rows`・`all`・`update`・`delete`・`rekeyBooks`・`eraseBooks`。足すのは行の型とモデルだけ(表 3) |
| 4 | 保存データの移し替えは窓口の中(Services/Persistence/ の `BookListMigration`)で閉じ、外に出るのはきっかけの呼び出し 1 つ(要求 Q37)。きっかけは `AppStores` の組み立てで、3 つのストアを作る前、`ItemRecords.migrateIfNeeded` の直後(履歴のブックマークは 4 つの表の記録の移行の後に、記録にブックマークが無い鍵にだけ移す ―― 今と同じ順と決まり。`migrateIfNeeded` の呼び出しは `prepareItemRecords` からここへ移す)。表が空で元があるときだけ移し、移したら元を消す(表 2 の 3)。「全冊を作り直す」の印 `changedTooManyWhileLibraryDisabled` は本ごとの情報ではないので設定の窓口のまま。テストのホストではアプリの保存データへ移さない(今の `prepareItemRecords` と同じ) |
| 5 | モデルを 3 つ足すので `StoreSchemaGuard.generations` に世代 10 を足し、3 つの表を保存 → 閉じる → 開き直すテストを使い捨てのストア(`DisposableStore`)で書く(.claude/rules/persistence-and-saved-data.md) |
| 6 | 保存データの書き出し(JSON)には入れない(今と同じ ―― 履歴はブックマークを持つ、母体と OFF の間の本は作り直せる写し)。「すべてのデータを削除」で消える(今と同じ)。知っている本の一覧(`KnownBooks`)・本の保存データの削除(`BookSavedDataEraser`)・件数の上限の掃除(`LibraryDataPruner`)には足さない(今と同じ) |
| 7 | 見える振る舞いは変えない。変わるのは表 2 だけ |
| 8 | 保存データの読み書きの回数・メインの仕事が変わるので、前後を同じテストで測り、結果をコミットメッセージに書く(CLAUDE.md): 履歴の記録 200 回(UserDefaults の JSON → 行)、母体の 1 万冊の記録と起動の読み(メインの JSON の読み → 行の最初の読み)、OFF の間の 500 冊の記録 |
| 9 | CI の台帳の材料で、UserDefaults の 2 つの鍵と corpus.json の読み書きが Services/Persistence/ の外に無いこと、3 つの `@Model` への参照が Services/Persistence/ と Models/ の外に 0 であることを確かめる |
| 10 | OFF の間の変更を覚えるのは、今と同じくアプリの抽出役だけ(`RuntimeEnvironment.isRunningTests && defaults.isApp` で止める ―― 印の設定の窓口を持ち続けるので判定はそのまま。テストの通知をテストのホストの保存データへ書かない) |
| 11 | コミットは段の中で 3 つ(履歴 / OFF の間に変わった本 / 母体の記録)と台帳。表 2 の変化は、それを生む表のコミットに入る |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(80e851be から --count で数える) | 実測: 行 +175(+463・−288)・型の宣言 +8(+11・−3)・func +10(+26・−16)。見込み(行 +150 前後・型 +6・func ±0 前後)より行が 25・型が 2・func が 10 多い(行の 14 は照合の 2 回目の指摘 1・2 ―― 取り消しの位置と外された登録の控え)(履歴の行の並べ直し `stored`・切り詰め `trimToLimit`、母体の控え `rowsByBook`・`invalidate`・`write`・`isInCurrentRoots`、ゴミ箱へ送った本を外す `removeDisplacedBooksFromCorpus`、移し替えの 3 つの関数と、関数の中の型 2 つ) | 無し | 無し | 無し |
| 2 | 履歴が v1.20 より前の形式(ブックマークの配列 `recentBookBookmarks` だけで、パスが無い)なら、起動直後の確かめでブックマークを解いてパスを埋める | 移し替えでパスの無い行は移さない(v1.20 より前のアプリから直に上げた利用者だけ、その履歴が無くなる) | 保存データ(履歴) | 履歴の一覧(ファイル ▸ 最近使った項目・サイドパネルの履歴・ホームの履歴の吹き出し・旧ウェルカム画面) | docs/06-persistence.md:23 |
| 3 | 履歴は UserDefaults の `recentBookEntries`、OFF の間に変わった本は `qooViewer.collections.booksChangedWhileLibraryDisabled`、母体の記録は Application Support/MetadataCorpus/corpus.json に置き、消えるのは利用者の削除と「すべてのデータを削除」のときだけ(主計画の段 11 の確かめと提案 §7 は、移した後も元を古いアプリへの戻り道として残す案) | 移したら元を消す(残すと、表を空にした後の起動で移し替えをやり直さないための済み印が要る。古いアプリはストアの新しい表を知らずに落とし、起動の確かめも警告するので戻り道にならない ―― RecentFilesStore.swift:86-88 の 2026-12-13 の判断と同じ)。主計画の段 11 の「古い鍵を残す」はこの行の合意で置き換える | 保存データ(UserDefaults・コンテナのファイル) | 無し(画面には出ない) | docs/06-persistence.md:23・32 |
| 4 | 「置き換える」で、履歴・母体の記録・OFF の間の本の行のある本を置き換え(置き換えた本はゴミ箱へ)、移してきた本がそのパスに入ると、履歴と母体の記録はそのパスに残って移してきた本のものになり、移してきた本の行もそのパスへ移る(履歴は 2 つの行が同じパスになり、一覧には新しいほうの位置に 1 つ出る)。取り消しでは動かない | 置き換えられた本の行は、ほかの保存データと同じくゴミ箱の中のパスへ移り(`replacedIntoTrash`)、取り消しで戻る(`returnedFromTrash`)。履歴ではゴミ箱の中の行が付け替えの直後の確かめで消え、そのパスには移してきた本の行だけが残る(位置は移してきた本を開いた時刻)。母体ではゴミ箱の中のパスも、次に写し直す・探し直すまで母体に数える | 画面(履歴の一覧の位置)・作り直せるデータ(メタデータ生成の母体) | 履歴の一覧(2 と同じ 4 か所) | docs/06-persistence.md:534-537、docs/07-page-order-layout-bookmarks.md:421 |
| 5 | スマートライブラリの対象フォルダを外すと、その対象フォルダの母体の記録を外し、同じ起動の間に付け直すと、探し直すまで「まだ探していない対象フォルダ」として扱う | 外した対象フォルダの本は読むときに除き、行は次の起動の片付け(`pruneParsedOnlyMetadata`、今と同じ時点)で消す。同じ起動の間に付け直すと、探し直すまで前の記録を使う | 作り直せるデータ(メタデータ生成の母体・起動時のファイル名の読みだけのメタデータの片付け) | 無し(画面には出ない) | docs/07-page-order-layout-bookmarks.md:449 |
| 6 | 「置き換える」で置き換えた本をゴミ箱へ送らなかった(ゴミ箱の無い場所ですぐに消した・隠し項目として残した)とき、移してきた本の母体の記録はそのパスの記録と 1 つにまとまる | そのパスの記録を残し、移してきた本の元のパスの記録は残る(次にコレクションの本を写し直す・スマートライブラリが探し直すまで、メタデータ生成が古いパスも母体に数える)。履歴は 4 と同じく直後の確かめで古いパスの行が消える | 作り直せるデータ(メタデータ生成の母体) | 無し(画面には出ない) | docs/07-page-order-layout-bookmarks.md:421 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| RecentBookRow | `nonisolated struct RecentBookRow: RecordRow, OwnedRow { var bookID: String; var openedAt: Date; var isDirectory: Bool }`。`owner` は `.history`、`rowsPerBook` は `.one`。モデル `RecentBook`(同じ 3 つの列)。一覧の並びは `openedAt` の新しい順(移し替えでは今の並びの順に、今から 1 秒ずつ前の時刻を振る) |
| CoverRedoRow | `nonisolated struct CoverRedoRow: RecordRow, UnownedRow { var bookID: String }`。`rowsPerBook` は `.one`。モデル `CoverRedoBook` |
| CorpusBookRow | `nonisolated struct CorpusBookRow: RecordRow, UnownedRow { var bookID: String; var inCollection: Bool; var inSmartLibrary: Bool; var isScannedSmartLibraryRoot: Bool }`。`rowsPerBook` は `.one`(1 冊 1 行。どの印も無くなった行は消す)。対象フォルダは `isScannedSmartLibraryRoot` の行(探した対象フォルダの印。本の行と同じく付け替わる)。モデル `CorpusBook` |
| scannedSmartLibraryRoots | `func scannedSmartLibraryRoots() -> Set<String>`(`MetadataCorpusStore`。今の `record.smartLibrary.keys` を読む `AppStores.pruneParsedOnlyMetadata` の代わり。今の対象フォルダの中の印だけ) |
| keepSmartLibraryRoots | `func keepSmartLibraryRoots(_ roots: [String])`(`MetadataCorpusStore`。今の対象フォルダを覚え、外れた対象フォルダの本を読みから除いて知らせる。行は消さない ―― 本の付け替えはこの知らせより後に届くので、移した対象フォルダの本を消さないため) |
| dropSmartLibraryBooks | `func dropSmartLibraryBooks(outside roots: [String])`(`MetadataCorpusStore`。外れた対象フォルダの本と印の行を消す。起動の片付け `AppStores.pruneParsedOnlyMetadata` だけが、今の対象フォルダで呼ぶ) |
| BookListMigration | `nonisolated enum BookListMigration { @MainActor static func migrateIfNeeded(records: Records, settings: SavedSettings, corpus: DocumentRef?) }`(Services/Persistence/。きっかけの口 1 つ。表ごとに、表が空で元があるときだけ移して元を消す) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 本ごとの一覧の付け替え | 履歴(すべての行のパスを `FileSystemChange.relocatedPath` で写し、移った先と重なっても写す)・母体(移った元の下で付け替わらなかった本 ―― 消えた・ゴミ箱へ送った ―― を外し、対象フォルダの鍵も写し、重なれば 1 つにまとめる)・OFF の間の本(付け替えの計画の組で写し、重なれば 1 つにまとめる)。窓口の `rekeyBooks` は移った先に行があれば動かさない | `BookRecordRelocator.apply` で表ごとに `rekeyBooks`、母体のゴミ箱へ送ったか消した本は `apply` の前に同期で今の `removeBooks(where:)` で外す・`BookRecordRelocator.relocate`(開いたときに見つけた移動 `AppState.open` も通る所)で表ごとに `rekeyBooks` | 2・3 | `BookRecordRelocator.apply` で表ごとに `rekeyBooks`、母体のゴミ箱へ送ったか消した本は `apply` の前に同期で今の `removeBooks(where:)` で外す | 4・6 |
| 対象フォルダの記録 | 母体は対象フォルダごとの本の一覧を持ち、付け替えで対象フォルダの鍵も写し、対象フォルダを外したらその一覧を外す(付け替えはスマートライブラリの設定の付け替えより先に、同じメインの番で行う ―― AppStores.swift:629・718) | 探した対象フォルダの印の行を持ち、外れた対象フォルダは読みから除いて行は起動の片付けで消す・対象フォルダを外すたびに外れた本の行を消す | 1・2 | 探した対象フォルダの印の行を持ち、外れた対象フォルダは読みから除いて行は起動の片付けで消す | 5 |
| 移し替え | 履歴のブックマークは 4 つの表の記録の移行の後に記録へ(`adoptLegacyBookmarks`、記録にブックマークがあればそちらを残す)。v1.20 より前の形式はパスが分かるまで行に残す | 窓口の `BookListMigration` で `ItemRecords.migrateIfNeeded` の直後でストアを作る前に、行とブックマークを移し、パスの無い行は移さない・`BookListMigration` が一覧を移す前に起動の後の確かめを待つ(パスの無い行を確かめで埋めてから移す。それまで履歴の一覧は空) | 1・1 | 窓口の `BookListMigration` で `ItemRecords.migrateIfNeeded` の直後でストアを作る前に、行とブックマークを移し、パスの無い行は移さない | 2 |
| 移し替えの元 | 履歴の鍵は 2026-12-13 から古い形式を書かない(RecentFilesStore.swift:84-89)。ほかの 2 つは今の形式だけ | 移したら消す・残して移し替えの済み印を足す | 1・1 | 移したら消す | 3 |
| OFF の間の作り直しの残り | 抽出の残りを本ごとに数え(`redoRemainingByBookID`)、本が移ったら数の鍵も写す(`relocateBooksChangedWhileDisabled` の前半) | 残りを登録(item の id)で持ち、終わった登録の今の本を窓口から引いて同じ本の残りが無ければ行を消す・本ごとの数と鍵の写しを残す | 0・0 | 残りを登録(item の id)で持ち、終わった登録の今の本を窓口から引いて同じ本の残りが無ければ行を消す | 無し |
| 一覧の知らせ | 履歴は書いたら一覧を作り直す。母体は書いたら `changes` を送る。どちらも付け替えはメインで同期 | 付け替えの知らせ `BookRelocationNotice` を受けて一覧を作り直し `changes` を送る・付け替えの役から各ストアを呼ぶ | 0・0 | 付け替えの知らせ `BookRelocationNotice` を受けて一覧を作り直し `changes` を送る | 無し |
| 「全冊を作り直す」の印 | 500 冊を超えたら本の一覧を消して印を立てる(設定の窓口) | 行の数で 500 冊を数え、印は設定の窓口のまま・上限を外す | 0・1 | 行の数で 500 冊を数え、印は設定の窓口のまま | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Models/RecentBook.swift | (ファイルの先頭) |
| qooViewer/Models/CoverRedoBook.swift | (ファイルの先頭) |
| qooViewer/Models/CorpusBook.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookListRows.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateIfNeeded |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | generations |
| qooViewer/App/QooViewerApp.swift | modelTypes |
| qooViewer/ViewModels/RecentFilesStore.swift | init |
| qooViewer/ViewModels/RecentFilesStore.swift | insert |
| qooViewer/ViewModels/RecentFilesStore.swift | removeAll |
| qooViewer/ViewModels/RecentFilesStore.swift | remove |
| qooViewer/ViewModels/RecentFilesStore.swift | RemovalRecord |
| qooViewer/ViewModels/RecentFilesStore.swift | removeRecording |
| qooViewer/ViewModels/RecentFilesStore.swift | removeAllRecording |
| qooViewer/ViewModels/RecentFilesStore.swift | restore |
| qooViewer/ViewModels/RecentFilesStore.swift | reapply |
| qooViewer/ViewModels/RecentFilesStore.swift | loadStored |
| qooViewer/ViewModels/RecentFilesStore.swift | save |
| qooViewer/ViewModels/RecentFilesStore.swift | relocate |
| qooViewer/ViewModels/RecentFilesStore.swift | copyAnchors |
| qooViewer/ViewModels/RecentFilesStore.swift | adoptLegacyBookmarks |
| qooViewer/ViewModels/RecentFilesStore.swift | recordedPaths |
| qooViewer/ViewModels/RecentFilesStore.swift | registerIfMissing |
| qooViewer/ViewModels/RecentFilesStore.swift | publish |
| qooViewer/ViewModels/RecentFilesStore.swift | applyLimit |
| qooViewer/ViewModels/RecentFilesStore.swift | scheduleRefresh |
| qooViewer/ViewModels/RecentFilesStore.swift | finishRefresh |
| qooViewer/ViewModels/RecentFilesStore.swift | revalidate |
| qooViewer/ViewModels/LastActiveBookStore.swift | relocate |
| qooViewer/ViewModels/MetadataCorpusStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/MetadataCorpusStore.swift | init |
| qooViewer/ViewModels/MetadataCorpusStore.swift | collectionBookIDs |
| qooViewer/ViewModels/MetadataCorpusStore.swift | recordsCollectionBook |
| qooViewer/ViewModels/MetadataCorpusStore.swift | smartLibraryBookIDs |
| qooViewer/ViewModels/MetadataCorpusStore.swift | scannedSmartLibraryRoots |
| qooViewer/ViewModels/MetadataCorpusStore.swift | recordCollectionBooks |
| qooViewer/ViewModels/MetadataCorpusStore.swift | recordSmartLibraryScan |
| qooViewer/ViewModels/MetadataCorpusStore.swift | removeBooks |
| qooViewer/ViewModels/MetadataCorpusStore.swift | keepSmartLibraryRoots |
| qooViewer/ViewModels/MetadataCorpusStore.swift | dropSmartLibraryBooks |
| qooViewer/ViewModels/MetadataCorpusStore.swift | relocate |
| qooViewer/ViewModels/MetadataCorpusStore.swift | didChange |
| qooViewer/ViewModels/MetadataCorpusStore.swift | save |
| qooViewer/ViewModels/MetadataCorpusStore.swift | load |
| qooViewer/Services/CollectionCoverExtractor.swift | init |
| qooViewer/Services/CollectionCoverExtractor.swift | redoCoversChangedWhileDisabled |
| qooViewer/Services/CollectionCoverExtractor.swift | noteRedoExtractionFinished |
| qooViewer/Services/CollectionCoverExtractor.swift | removeFromChangedWhileDisabled |
| qooViewer/Services/CollectionCoverExtractor.swift | rememberChangeWhileDisabled |
| qooViewer/Services/CollectionCoverExtractor.swift | relocateBooksChangedWhileDisabled |
| qooViewer/ViewModels/BookRecordRelocator.swift | apply |
| qooViewer/ViewModels/BookRecordRelocator.swift | knownBookIDs |
| qooViewer/App/AppStores.swift | init |
| qooViewer/App/AppStores.swift | prepareItemRecords |
| qooViewer/App/AppStores.swift | receiveFoundMoves |
| qooViewer/App/AppStores.swift | pruneParsedOnlyMetadata |
| qooViewer/App/AppStores.swift | handleFileSystemChange |
| qooViewer/App/AppStoresDependencies.swift | live |
| qooViewer/ViewModels/RecentFilesStore.swift | (ファイルの先頭) |
| qooViewer/ViewModels/RecentFilesStore.swift | defaultsKey |
| qooViewer/ViewModels/RecentFilesStore.swift | legacyDefaultsKey |
| qooViewer/ViewModels/RecentFilesStore.swift | relocationObserver |
| qooViewer/ViewModels/RecentFilesStore.swift | rows |
| qooViewer/ViewModels/RecentFilesStore.swift | stored |
| qooViewer/ViewModels/RecentFilesStore.swift | trimToLimit |
| qooViewer/ViewModels/MetadataCorpusStore.swift | cachedRows |
| qooViewer/ViewModels/MetadataCorpusStore.swift | changes |
| qooViewer/ViewModels/MetadataCorpusStore.swift | document |
| qooViewer/ViewModels/MetadataCorpusStore.swift | edit |
| qooViewer/ViewModels/MetadataCorpusStore.swift | invalidate |
| qooViewer/ViewModels/MetadataCorpusStore.swift | isInCurrentRoots |
| qooViewer/ViewModels/MetadataCorpusStore.swift | moved |
| qooViewer/ViewModels/MetadataCorpusStore.swift | recordedCollectionBookIDs |
| qooViewer/ViewModels/MetadataCorpusStore.swift | records |
| qooViewer/ViewModels/MetadataCorpusStore.swift | relocationObserver |
| qooViewer/ViewModels/MetadataCorpusStore.swift | rowsByBook |
| qooViewer/ViewModels/MetadataCorpusStore.swift | smartLibraryRoots |
| qooViewer/ViewModels/MetadataCorpusStore.swift | write |
| qooViewer/Services/CollectionCoverExtractor.swift | booksChangedWhileDisabledKey |
| qooViewer/Services/CollectionCoverExtractor.swift | cancelAll |
| qooViewer/Services/CollectionCoverExtractor.swift | redoBookIDByItemID |
| qooViewer/Services/CollectionCoverExtractor.swift | redoItemIDs |
| qooViewer/Services/CollectionCoverExtractor.swift | redoRemainingByBookID |
| qooViewer/Services/CollectionCoverExtractor.swift | rows |
| qooViewer/ViewModels/BookRecordRelocator.swift | (ファイルの先頭) |
| qooViewer/ViewModels/BookRecordRelocator.swift | bookListKinds |
| qooViewer/ViewModels/BookRecordRelocator.swift | init |
| qooViewer/App/AppStores.swift | removeDisplacedBooksFromCorpus |
| qooViewerTests/BookListRowsTests.swift | 3 つの表の移し替え・付け替え・開き直し・表 2 の 2〜6 のテスト(新) |
| qooViewerTests/BookListsTimingTests.swift | 前後の計測(新) |
| qooViewerTests/RecentFilesAndAccessTests.swift | UserDefaults を読んでいた所を窓口の行へ |
| qooViewerTests/LibraryFeatureToggleTests.swift | `booksChangedWhileDisabledKey` を読んでいた所を窓口の行へ |
| qooViewerTests/MetadataGeneratorTests.swift | 母体のストアを窓口で作る |
| qooViewerTests/SmartLibraryTests.swift | 母体のストアを窓口で作る |
| qooViewerTests/Support/MetadataGeneratorSupport.swift | 母体のストアを窓口で作る |
| qooViewerTests/SecretFolderTests.swift | 母体のストアを窓口で作る |
| qooViewerTests/Support/TestItemRecords.swift | 履歴の表と付け替えの役が読む表のためにアプリと同じスキーマにする |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1 | bookListRowsSurviveReopen(数は --count で表 2 の 1 に書いた。振る舞いはテストで確かめない ―― 表 7) | CI |
| 2 | historyMovesIntoRowsOnce(期待値を変えた既存のテスト: 以前の legacyBookmarksAreAdoptedIntoTheItemRecords をこれに書き換え、旧形式だけの状態を前提にした removeAllClearsStoredDataEvenWhenTheListLooksEmpty は removeAllClearsStoredRows に替えた。今の形式の行は並びとフォルダかを保って行になり、ブックマークは 4 つの表の記録の移行の後に記録の無い鍵にだけ移り、パスの無い旧形式の行は移らない) | CI |
| 3 | historyMovesIntoRowsOnce(鍵が消え、表に行があれば移さない。ほかに coverRedoListMovesIntoRowsOnce と corpusMovesIntoRowsOnce で鍵・corpus.json が消える) | CI |
| 3 | recordingKeepsTheBookmarkInTheItemRecord(期待値を変えた既存のテスト: UserDefaults には書かず履歴の表に書く) | CI |
| 3 | redoInterruptedByTurningOffKeepsTheRest(期待値を変えた既存のテスト: 控えを UserDefaults の鍵ではなく表の行で見る。同じファイルの makeExtractor を使うテストも同じ) | CI |
| 3 | makeExtractor(LibraryFeatureToggleTests の OFF の間の変更を覚えるテストの中の関数。控えを表の行で見る) | CI |
| 3 | bookListRowsSurviveReopen(消した既存のテスト relocatesAndPersists の代わり: corpus.json への保存と自前の付け替えを試していた。保存はこのテスト、付け替えは bookListsFollowInAppMoves と corpusMovedRootKeepsItsBooks へ) | CI |
| 4 | replacingMovesTheReplacedRowsIntoTheTrash(置き換えで、置き換えられた本の 3 つの表の行がゴミ箱の中のパスへ移り、取り消しで戻る) | CI |
| 4 | replacingLeavesOnlyTheIncomingBookInTheHistoryList(置き換えの後の確かめ直しで、履歴の一覧には移してきた本の行だけが残る) | CI |
| 5 | corpusReaddedRootUsesPreviousScanUntilNextLaunch(外した対象フォルダの本は読みから消え、同じ起動で付け直すと前の記録が戻り、`dropSmartLibraryBooks` で行が消える) | CI |
| 6 | corpusKeepsDestinationRowWhenMovedOntoIt(移った先に記録があると元のパスの記録が残る) | CI |
| BookListMigration | historyMovesIntoRowsOnce(ほかに coverRedoListMovesIntoRowsOnce と corpusMovesIntoRowsOnce) | CI |
| dropSmartLibraryBooks | corpusReaddedRootUsesPreviousScanUntilNextLaunch | CI |
| RecentBookRow | bookListRowsSurviveReopen(3 つの表を使い捨てのストアに保存 → 閉じる → 開き直して同じ値) | CI |
| CoverRedoRow | bookListRowsSurviveReopen | CI |
| CorpusBookRow | bookListRowsSurviveReopen | CI |
| scannedSmartLibraryRoots | corpusReaddedRootUsesPreviousScanUntilNextLaunch(印の行のある今の対象フォルダだけを返す)と既存の aPrivateWindowAloneLeavesNoRecord(シークレットウインドウだけでは記録しない) | CI |
| keepSmartLibraryRoots | corpusMovedRootKeepsItsBooks(対象フォルダの設定を付け替えてから本の付け替えが届いても、本の記録は消えない) | CI |
| 本ごとの一覧の付け替え | bookListsFollowInAppMoves(アプリの中の移動・アプリの外で見つけた移動で、3 つの表の行と履歴の手がかりの記録が新しいパスへ移り、母体はゴミ箱へ送るだけの知らせでもその本を外す。開いたときに見つけた移動では動かない)と既存の RecentFilesAndAccessTests の付け替えのテスト | CI |
| 対象フォルダの記録 | corpusMovedRootKeepsItsBooks(ほかに corpusReaddedRootUsesPreviousScanUntilNextLaunch) | CI |
| 移し替え | historyMovesIntoRowsOnce(ほかに coverRedoListMovesIntoRowsOnce と corpusMovesIntoRowsOnce) | CI |
| 移し替えの元 | historyMovesIntoRowsOnce | CI |
| OFF の間の作り直しの残り | coverRedoFinishesABookMovedDuringTheRedo(作り直しの途中で本が移っても、その本の登録の抽出が終われば行が消える)と既存の LibraryFeatureToggleTests の途中で OFF にするテスト(:376) | CI |
| 一覧の知らせ | bookListsFollowInAppMoves(付け替えの後に履歴の一覧が新しいパスになり、母体の `changes` が届く) | CI |
| 「全冊を作り直す」の印 | coverRedoOverTheLimitRedoesEveryBook(501 冊目で行を消して印を立て、ON へ戻すと全冊を作り直し、終わると印が下りる) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 表 2 の 1(コードの量)は自動のテストではなく、実装の後の --count の実測で確かめる | コードの量はテストの結果ではない(make-plan.py の --count) |
| 範囲外 | 最後に開いていた本(UserDefaults の 1 つのパス)は行へ移さない。手がかりの写し `copyAnchors` は最後の本だけが使うので `LastActiveBookStore` へ移す | 主計画「## 総点検を受けた見直し」3 の表の「最後の本」(S4、1 つの値で表にする益が無い) |
| 範囲外 | メタデータ生成の覚えている本の付け替え(`MetadataGenerator.relocate`)は残す | 保存しない索引(メモリの中)で、保存データの付け替えではない(MetadataGenerator.swift:176) |
| 範囲外 | パスを持つフォルダの設定(シークレットフォルダ・スマートライブラリの対象フォルダ・よく使う項目・自動リネーム)の自前の `relocate` は残す | 利用者が作った設定で本の情報ではなく、パスは同定の計画 C-2 で `ItemRef` へ移す(主計画「## 総点検を受けた見直し」3 の表) |
| 根拠を求められた判断 | 母体の行の最初の読みは、今の corpus.json と同じく起動の組み立ての中のメインで同期(窓口の表の最初の読み) | 段 8 で依頼者が起動の読み込みをメインに残すと決めた(主計画「## 引き継ぎ」段 8 の項、段 10 の表 7)。前後の時間は表 1 の 8 で測る |
