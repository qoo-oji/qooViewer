# DB 操作の共通部品化 ―― 洗い出し・台帳の漏れ・実装案(2026-12-13、案。合意前)

依頼者の依頼(2026-12-13 の会話)への最初の答え。**この文書は調べた結果の下書きと実装の案で、計画ではない。** 開発の流れ
(docs/development-flow.md)の段階 1(調べる)の途中にあり、漏れ探し・試作・計画の点検はまだ。台帳の表(`scripts/ledger/tables/`)は
コードの扱いなので、追記は合意した計画の段 L で行う(§4.4)。

## 読んだもの

- CLAUDE.md(Architecture の SwiftData persistence・Actor isolation gotcha・FileIO・Efficiency audit・Working conventions の 4 つの共通化の決まり)
- メモリ: MEMORY.md、commonization-rules、db-abstraction-scope-all-persistence、db-access-unification-project(捨てた前回)、restart-from-v190、
  goal-means-inversion、verify-existing-spec-before-implementing、main-thread-cost-check-per-function、analysis-frame-first、
  agents-mechanical-work-only、process-cost-proportional-to-work、qoo-flow-gates
- 規約: docs/development-flow.md、docs/conventions/investigation.md・plan.md
- docs/16-resource-ledger.md、docs/06-persistence.md「SwiftData の使い方」、docs/13-history-and-known-limitations.md の冒頭の表
- 台帳: CI の実行 49117525938(`fc8bbf1b`。main `fc5862f2` と木が同じ ―― `git diff --stat` が空)の資料から `build-ledger.sh` で作り直した(差 0)

この作業に当たる決まり(要約): 共通化は既存の扱いの吸収で、見える振る舞いを変えない(C: commonization-rules)/窓口の公開の形を先に書いて
合意する(C: CLAUDE.md「Commonizing parts always comes with an abstract window」)/保存先の種類で範囲を切らない(C: db-abstraction-scope-all-persistence)/
台帳・表を埋めることを目的にしない(C: goal-means-inversion)/メインで I/O・全件の走査をしない(C: CLAUDE.md decision 18、main-thread-cost-check-per-function)/
小さな段に分け、1 段 = 1 つの既存の扱いの吸収(C: PLN-9)。

## 要件

- R1: DB 操作(SwiftData・UserDefaults・アプリのコンテナのファイル)をしているコードを系統的・網羅的に抜き出し、台帳と突き合わせ、台帳に無かった所は漏れた原因を解析して対策し、台帳へ追記する。
- R2: DB 操作を共通部品(ライブラリ)にし、各機能は抽象化した共通の窓口だけを使う。機能ごとに固有の窓口は作らない。ただし、まとめると可読性・保守性が下がる所は窓口を分けてよい。
- R3: ファイル・フォルダの同定・追従の部品(`ItemRecords` など)の DB 操作も、新しい共通部品を使う。
- R4: DB アクセスを、ブロックするファイル I/O と同じくメインから外す。
- R5: 機能ごとにばらばらに実装され処理が食い違っている所は、互換性を保つ形で統一する。
- R6: DB の構成(SwiftData・UserDefaults・JSON などの混在)を見直す。本に関する情報は SwiftData の行にまとめる方向。無理な統廃合はせず、今後の可読性・保守性を優先する。
- R7: 機能境界を守り、要求に対してミニマルな実装にする。本来機能側に持つべき処理を共通部品へ取り込まない。
- R8: 複数のウインドウ・タブから同時に要求されても、安全で速い。
- R9: 利用者に直接見えず、機能の求めに従って実行される DB の共通の処理は窓口側に移す(行の選び方・題の書き換えなど)。UI への見せ方など機能が責任を持つ所は巻き込まない。
- R10: 窓口が DB を十分に隠し、将来 DB の形式を変えても影響が窓口の中に閉じる。

(出典: R1〜R8 は依頼者の 2026-12-13 の会話。R1〜R5 は最初の依頼、R6〜R8 は作業中に届いた追加。R9・R10 は 2026-12-14 の会話。)

## 1. 枠の点検

**目的(1 文)**: 各機能が保存の仕組み(SwiftData・UserDefaults・コンテナのファイル)を知らずに、値の型と共通の窓口だけで保存データを読み書きし、
保存の I/O はメインの外の 1 か所が順に行う形へ、見える振る舞いを変えずに移す。

**「DB 操作」の範囲**: 依頼者の以前の決定(C: db-abstraction-scope-all-persistence ―― 「今 JSON ファイルなどであっても、DB の形式を将来変更する
可能性を否定する理由はない」)と今回の依頼(R6 が UserDefaults・JSON を名指す)から、アプリが永続化するものすべて。ただしキャッシュ(作り直せる
もの)は「どこへ・どう書くか」だけが共通の仕事で、何を残すか(LRU・鍵)は機能の仕事(R7)。

**次元の点検**

| 次元 | 1 軸 1 概念か | 行の出どころ | 備考 |
|---|---|---|---|
| 保存先(SwiftData のモデル / UserDefaults の鍵 / コンテナのファイル) | ○ | 索引(@Model の型・UserDefaults の記号・コンテナのフォルダを引く記号) | |
| 操作(読む・書く・作る・消す・保存・構成) | ○ | 索引の役割(read 8・write 16・call 32) | 台帳の DB 層は操作がすべて `query` で、読み書きを区別しない(§4.2 の G5) |
| 触る場所(関数) | ○ | 索引の「含む関数」 | |
| データの持ち主(本ごと・コレクション・設定・アプリの記録・キャッシュ) | ○ | モデル・鍵・ファイルごとに人が読んだ | §5 |
| 呼ぶ側の機能 | ○ | 台帳の files.tsv | |

外した次元: 「誰が呼ぶか(ウインドウ・タブ)」は操作の場所ではなく実行時の並びなので、R8 の設計の条件として §6.4 で扱う。

## 2. 洗い出しの方法(台帳から独立に)

台帳の判定(symbols.tsv)を使わず、コンパイラの索引(台帳の材料の `main.tsv`、CI の Xcode 27.1)から機械的に抜き出した。
道具は `/private/tmp/claude-501/s/591595789925/scratchpad/dbx/extract_db.py`(セッション限り。計画の段 L で台帳の道具へ入れる)。

| 分類 | 拾い方 | 参照の数 |
|---|---|---|
| SD-API | USR が SwiftData・CoreData の記号(接頭辞と外部シンボルのモジュール名の両方) | 1,308 |
| SD-ATTR | `@Model` のクラス(マクロ `Model()` の直後に定義される型 ―― 台帳の db.tsv と同じ見つけ方)のメンバーへの参照。役割で 読み/書き/呼び | 7,285 |
| SD-TYPE | `@Model` の型そのものへの参照 | 670 |
| UD | `UserDefaults`・`AppStorage`・`SceneStorage`・`CFPreferences` の記号 | 1,643(アプリの中の `defaults` という名前の変数を含む。外部の記号だけで比べた結果は §4) |
| FILE | コンテナのフォルダを引く記号(`applicationSupportDirectory`・`cachesDirectory`・`temporaryDirectory`・`urls(for:in:)` ほか) | 41 |

`@Model` の型は 10(A1: `QooViewerApp.modelTypes` qooViewer/App/QooViewerApp.swift:152 と一致): BookReadingState・Bookmark・BookLayoutSettings・
PageLayoutOverride・PageRotationOverride・BookMetadata・BookLibrary・BookCollection・CollectionItem・ItemRecord。

範囲の外: テスト(`qooViewerTests/`)、パッケージ、Sparkle の中(台帳と同じ)。

## 3. 洗い出しの結果(今の使われ方)

### 3.1 SwiftData

- コンテキストは 1 つ(`modelContainer.mainContext`)で、すべてメインで同期に動く(A1: docs/06-persistence.md:46、qooViewer/App/QooViewerApp.swift:615)。
  `@Query`・`ModelActor`・`ModelContext(` の生成は無い(A1: `git grep` の結果 0 件)。
- モデルに触る関数は 1,273(Models 663・ViewModels 315・Views 223・Services 57・App 15)。SwiftData の API を呼ぶのはそのうち 700。
- **モデルの行を書く所**(SD-ATTR の書き・init の呼び、モデル自身のファイルの外):

| モデル | 書く所 | 触る(読む)ファイル |
|---|---|---|
| BookReadingState | **ストアが無い**。ViewerViewModel・LibraryImportExportService・BookRecordRelocator(書く)、ほかに BookSavedDataEraser・LibraryDataPruner・KnownBooks・SmartLibraryCatalog・ContentView・LayoutStore が直に fetch/delete | 10 |
| Bookmark | BookmarkStore と **ViewerViewModel**(insert・save・delete を直に。ViewerViewModel.swift:2092〜2545) | 15 |
| BookLayoutSettings・PageLayoutOverride・PageRotationOverride | LayoutStore だけ | 16・9・2 |
| BookMetadata | BookMetadataStore と BookMetadataRecord | 16 |
| BookLibrary・BookCollection・CollectionItem | CollectionStore だけ | 21・23・24 |
| ItemRecord | ItemRecords だけ | 2 |

- **ビューが `@Model` のオブジェクトを持って属性を読む**: CollectionDetailView・CollectionSidebar・CollectionGridView・CollectionTile・BookmarkListView・
  SidePanelView・HomeInspector* など(A1: 例 qooViewer/Views/Welcome/CollectionDetailView.swift:51 `let collection: BookCollection`、
  qooViewer/Views/SidePanelView.swift:129 `var bookmarks: [Bookmark]`)。ビューの中の関数 223。
- `@Environment(\.modelContext)` を持つビュー 9(ContentView・ViewerView・LibraryExportWindow・LibraryImportWindow・LibraryCleanupWindow・
  BookExportFormatSettingsView・SecretFolderSettingsView・ShelfCoverImportWindow・MetadataEditorView)と、シーンの `.modelContainer`/`.modelContext` 10 か所
  (qooViewer/App/QooViewerApp.swift:839〜2116)。

### 3.2 UserDefaults

台帳の pref.tsv(684 参照・30 ファイル)。持ち主ごとの用途:

| 用途 | 持ち主 |
|---|---|
| 設定(バックアップは `qooViewer.pref.*` の接頭辞で全部) | AppPreferences(約 90 の鍵)・AppearanceSettings(2 組)・KeyBindingStore・AppLanguage・BookmarkStore の並び順・NetworkVolumeReading |
| 画面の状態 | WelcomeLibraryState・FileBrowserState・SmartLibraryViewState・SettingsNavigator(`@AppStorage`)・ResourceMonitorView(`@AppStorage`)・ContentView/QooViewerApp のウインドウの枠・LastUsedFolderMemory |
| 利用者が作ったフォルダの一覧 | FavoriteLocationStore・SmartLibraryStore・SecretFolderStore・AutoRenameStore(規則・除外パス)・FolderAccessStore・FolderSettingBookmarks |
| **本ごとの情報** | RecentFilesStore(履歴 `recentBookEntries`)・LastActiveBookStore(最後の本)・CollectionCoverExtractor(機能 OFF の間に変わった本 `booksChangedWhileLibraryDisabled`) |
| アプリの記録 | StoreSchemaGuard の世代・ItemRecords の移行済みの印・保存データのリセットの予約・各種の移行済みの印・AutoRenameActivityLog |

### 3.3 コンテナのファイル

| ファイル | 持ち主 | I/O の場所 |
|---|---|---|
| SwiftData のストア(sqlite・-wal・-shm) | QooViewerApp・StoreSchemaGuard・ResetDataSettingsView | 起動時・リセット |
| qooMeta の規則 settings.json | MetadataRulesStore | |
| **本の一覧** corpus.json | MetadataCorpusStore | 保存は FileIO、**読み込みは init の中でメインに同期**(A1: qooViewer/ViewModels/MetadataCorpusStore.swift:40) |
| スマートライブラリの catalog.json(写し) | SmartLibraryCatalog | FileIO |
| 置き換えの控えの記録 | ReplaceBackupJournal | FileIO の中 |
| コレクションの表紙・表紙の元画像 | CollectionCoverStore・CollectionCoverSourceStore | |
| キャッシュ: ページ一覧・ページのサムネイル・ファイルブラウザのサムネイル・タイル画像 | BookPageListCache・ThumbnailDiskCache・FileBrowserThumbnailDiskCache・CollectionTileImageStore | |
| 一時: ネットワークの写し・入れ子の書庫・表紙の zip | TemporaryFileStore ほか | |

## 4. 台帳との突き合わせ

### 4.1 結果

関数単位で、台帳の occ.tsv の層 DB・PREF と、§2 の抜き出しを比べた。

| 比べたもの | 抜き出し | 台帳 | 差 |
|---|---|---|---|
| SwiftData の API を呼ぶ関数 | 700 | 層 DB の関数 691 | 抜き出しだけ 9、台帳だけ 0 |
| `@Model` の属性・型に触るが SwiftData の API を呼ばない関数 | 573 | 0(層 DB に入らない) | **573** |
| UserDefaults 系の記号を参照する関数 | 311 | 層 PREF 277 | 抜き出しだけ 34(うち外部の記号は 3 件 ―― 残りはアプリの中の `defaults` 変数で、操作ではない) |
| コンテナのファイル | 持ち主 17 | fs-owners の「アプリ:」の種類で全部ある | 0 |

### 4.2 漏れの一覧と原因

| # | 漏れ | 件数 | 原因 |
|---|---|---|---|
| G1 | `@Model` の属性を読む・書く(行を作る init を含む)関数が DB 操作として数えられていない | 573 関数・66 ファイル(書く関数は CollectionStore 25・LayoutStore 17・ViewerViewModel 2 ほか。ビュー 223 関数は読み) | **台帳は「資源への操作は外部の記号の参照で起きる」という前提で作られている**(A1: scripts/ledger/occurrences.py:31-58 ―― 層を付けるのは symbols.tsv の外部シンボルだけ)。FS・UserDefaults・通信ではこの前提が成り立つが、SwiftData はマクロが作るアクセサ(`getValue(forKey:)`/`setValue(forKey:to:)`)の中で永続化が起き、それはモデル自身のファイルの中にしか現れない。呼ぶ側はアプリの中の宣言(属性)を参照するだけなので、層が付かない。db.tsv はモデル名を付け足すだけで、層 DB の行にしか働かない(A1: scripts/ledger/ledger.py:42-71) |
| G2 | SwiftUI の `@AppStorage`(SettingsView.swift:37 `selectedPane`・ResourceMonitorView.swift:71 `collapsedGroupsRaw`) | 2 宣言 | 記号の判定がモジュール単位の候補(SwiftUI → UI)のまま入った。**別のフレームワークが包んだ永続化**(SwiftUI の中で UserDefaults を読み書きする)を考えていなかった |
| G3 | SwiftUI の `EnvironmentValues.modelContext`・`Scene/View.modelContainer(_:)`・`View.modelContext(_:)` | 28 参照 | G2 と同じ(UI と判定) |
| G4 | Sparkle の `clearFeedURLFromUserDefaults()`(AppUpdater.swift:89) | 1 | Sparkle を「通信の箱」として 1 つの層(NET)で判定した。中で UserDefaults も書く |
| G5 | DB 層の操作がすべて `query` | 全 60 記号 | 漏れではないが、読む・書く・消す・保存の区別が無く、書く所の一覧を台帳から引けない |
| G6 | AppKit の `NSTableView.autosaveName`・`autosaveTableColumns`(列の並び・幅を UserDefaults へ。FileBrowserListView.swift:85・MetadataBookTable.swift:223・SmartLibraryListView の 3 表) | A2: 4 記号(symbols.tsv:1437,1489 ほか。UI draw) | G2 と同じ(包んだ永続化)。**漏れ探し(2026-12-14、L13)で見つけた**。C3 の名前の一覧に「autosave」が無く、C3 だけでは拾えなかった |

### 4.3 対策(再発防止)

| # | 対策 | 効く所 |
|---|---|---|
| C1 | `@Model` の型のメンバーへの参照を、索引の役割(8 読み・16 書き・32 呼び)から層 DB の行(操作 read/write/create)として occ.tsv に出す。判定の表は増やさない(モデルの型は `@Model` から機械で決まり、人の判定が要らない)。db.tsv・functions.tsv の「触る資源」に入る | G1。以後「モデルを名指す関数 = DB 操作」が台帳から漏れない |
| C2 | symbols.tsv の記号の判定を直す(AppStorage → PREF read,write、SwiftUI の modelContext/modelContainer → DB、Sparkle の clearFeedURLFromUserDefaults → PREF write、NSTableView の autosave 4 記号 → PREF write) | G2〜G4・G6(A2: symbols.tsv の 13 行。計画「段 L の中身」の C2 で直した) |
| C3 | check.py に検査を 1 つ足す: 名前・型・モジュールに `UserDefaults`・`AppStorage`・`SceneStorage`・`ModelContext`・`ModelContainer`・`PersistentModel`・`CFPreferences`・`autosave`(大小を問わない) を含む外部シンボルの層が PREF・DB 以外なら落とす | 別のフレームワークが包んだ永続化を次から機械で拾う(B: C2 の前の表で走らせて 13 行で落ちた ―― 計画「段 L の中身」) |
| C4 | SwiftData の記号の操作を read/write/delete/save/schema に分ける(60 行の判定の書き直し) | G5。書く所の一覧が台帳から引ける |
| C5 | docs/16「範囲」に「暗黙の永続化(マクロが作るアクセサ・包む API)」の節を足す | 前提の明文化 |

**台帳へ追記する行**(段 L): C1 は表の行を増やさない(機械で出す)。C2・C4 は symbols.tsv の既存の行の書き換え(64 行)。CI の資料から作る
(docs/16「表に足す行は、CI の材料から作ります」)。

### 4.4 なぜ今すぐ追記しないか

`scripts/ledger/` はコードの扱いで、編集の関門は合意した計画の段の範囲の中だけを許す(C: docs/development-flow.md §7)。段 L として計画に入れ、
合意をもらってから書く。

## 5. 食い違っている処理(R5)

| # | 食い違い | 根拠 | 統一の案(互換) |
|---|---|---|---|
| I1 | `save()` の失敗の扱い: `try?` で黙る(BookmarkStore 13・ViewerViewModel 7・CollectionStore 4・LibraryImportExportService 2・LibraryDataPruner・BookSavedDataEraser・BookRecordRelocator・ItemRecords)と、`try` して記録・ログ(LayoutStore 4・BookMetadataStore 9) | A1: `git grep "\.save()"` | 窓口の 1 か所で必ずログと `lastSaveErrorMessage`(docs/06 の 7)。見える振る舞いは変わらない |
| I2 | docs/06 の規約 3「`#Predicate` で絞り込まない」に対し、ItemRecords は `#Predicate` で引く(key・inodeNumber・owners) | A1: docs/06-persistence.md:56-60、ItemRecords.swift:181,325,334,343 | 絞り込みの書き方を窓口の中の 1 か所にし、0 件を返す不具合の再現条件(捕まえた変数とプロパティが同名)をテストで固める |
| I3 | 読書位置は**ストアが無く**、10 ファイルが直に fetch・insert・delete。削除済みの行に書かない守り(docs/06 の 9)はビューアだけ | A1: §3.1 の表、docs/06-persistence.md:69-72 | 行の窓口の 1 か所で守る |
| I4 | 写しの直し方: 差分で直す(LayoutStore・BookMetadataStore・BookmarkStore の追加と削除)と、全部捨てて読み直す(CollectionStore、BookmarkStore の付け替え) | A1: LayoutStore.swift:127-146、BookmarkStore.swift:409-411、CollectionStore.swift:1550 | 窓口の写しの直し方を 1 つにする |
| I5 | 変化の知らせの名前と中身がストアごとに違う(`bookID`・`oldBookID`・`relocatedBookIDs` の鍵) | A1: BookmarkStore.swift:357-359,412-415 ほか | 窓口の変化の知らせを 1 つにし、ストアの UI 向けの知らせは機能側に残す(R7) |
| I6 | 本ごとの一覧を SwiftData の外に持つものは、それぞれ自分の `relocate` を持つ(RecentFilesStore・LastActiveBookStore・MetadataCorpusStore・CollectionCoverExtractor)。SwiftData の行は `BookRelocationPlan` で 5 か所が付け替える | A1: §3.2・`git grep "func relocate"` | §7 で行へ移し、付け替えを窓口の 1 つにする(結果が同じかを段ごとにテストで確かめる。FileSystemChange の前方一致と BookRelocationPlan.moves の違いは試作で確かめる ―― 今は D) |
| I7 | 同じ本の事実を 2 か所に持つ: 中身の指紋(ページ数・更新日・大きさ)を BookReadingState と BookLayoutSettings の両方に、同定の写しの列を 4 つのモデルに(後者は 2026-12-13 から読み書きしない) | A1: モデルの属性(§3.1)、ItemRecord.swift:9-11 | §7 |
| I8 | コンテナのファイルの読み書きが、FileIO の上(SmartLibraryCatalog の catalog.json、corpus.json の書き込み)とメインの同期(MetadataCorpusStore の init の読み込み、MetadataRulesStore の settings.json の読み込み・保存 ―― `@MainActor` の型の中で `Data(contentsOf:)`・`write(to:options: .atomic)`)に分かれる。**2026-12-13 の版は MetadataRulesStore を FileIO 側と書いていた。漏れ探し(L39)で誤りと分かり直した** | A1: MetadataRulesStore.swift:456-503、MetadataCorpusStore.swift:38-40、SmartLibraryCatalog.swift:470-476 | 文書の窓口の 1 か所で FileIO に揃える |
| I13 | 読めなかった保存の扱い: `MetadataRulesStore` は読めない settings.json の写しを残し、写しを残せなければ上書きを止めて知らせる。利用者が作ったデータを UserDefaults の JSON に持つストア(スマートコレクション `SmartLibraryStore`・よく使う場所 `FavoriteLocationStore`・自動リネーム `AutoRenameStore`)は decode に失敗すると黙って空で始め、次の保存で元の値を上書きする。作り直せる文書(corpus.json・catalog.json)は版が違えば捨てる(これは正しい) | A1: MetadataRulesStore.swift:456-503、SmartLibraryStore.swift:64-67、FavoriteLocationStore.swift:37-38、MetadataCorpusStore.swift:167-171(漏れ探し L27) | 保存する値・文書が「利用者が作ったもの / 作り直せるもの」を宣言し、窓口が利用者の作ったものの読めない元の値を写しとして残す(見せ方は足さない)。上書きを止めて知らせるかは見える振る舞いなので §10 で聞く |
| I14 | 1 つの取引の範囲: 今は保存が共有のコンテキスト全体なので、ビューアの読書位置の保存(0.4 秒後)が、ほかのストアの保存していない変更も一緒に保存する。同定の記録(`ItemRecords`)の書く口は保存せず、呼んだストアの保存に乗る | A1: ViewerViewModel.swift:2943-2969、ItemRecords.swift:18-22(漏れ探し L29・L30) | 窓口では取引ごとに保存する(§6.3)。同定の記録の書き込みは、それを起こした本の行の取引に入れる(§6.8 N4)。1 件ごとに保存すると 1 万件で 10 分を超えた記録(ItemRecords.swift:21)があるので、まとめ書き(500 件)の中に入れる |
| I10 | 同じ本に 1 行のはずの表(Layout・Metadata・読書位置)に行が重なっていたとき(`@Attribute(.unique)` を外した時期の名残。LayoutStore.swift:1036-1039 のコメントが「残っている環境がある」と書く)どれを採るか: **取得の順で最初**(順は決まっていない)と、**更新日の新しいもの**が混ざる | A1: 最初 ―― LayoutStore.swift:96 付近(`settingsByBookID`)・BookMetadataStore.swift:65・ViewerViewModel.swift:659-660・ContentView.swift:1570・LayoutStore.swift:410・LibraryImportExportService.swift:873・ItemRecords.swift:345(漏れ探し L22)。新しいもの ―― SmartLibraryCatalog.swift:578・ItemRecords の移行(:240 付近のコメント) | 表が「本ごとに 1 行」を宣言し(§6.2 の役割の「1 冊あたりの行の数」)、写しを組むときに窓口が 1 つの規則で選ぶ: 更新日の新しいもの(付け替えの選び方と同じ)。重なった行は消さない(新しい振る舞いを足さない)。今の「最初」は決まっていない順なので、同じ環境でも起動ごとに変わりうる ―― 規則を 1 つにするのは見える振る舞いの変更に当たりうるので、§10 で聞く |
| I11 | 付け替えで更新日を進めるか: 開いたときの付け替えは Layout・Metadata の更新日を進め(LayoutStore.swift:220・BookMetadataStore.swift:531)、アプリの中での移動(`applyBookRelocation`)とブックマーク・読書位置・コレクションの付け替えは進めない | A1: 同左、BookmarkStore.swift:332-363、BookRecordRelocator.swift:141-158、CollectionStore.swift:1538-1580 | `rekeyBooks` の 1 つの規則に揃える。案: 進めない(付け替えは利用者の編集ではない。更新日は付け替えの選び方の材料なので、付け替えが進めると次の付け替えの選び方まで変わる) |
| I12 | 読めなかったことを「0 件」に潰す: `(try? modelContext.fetch(…)) ?? []` が 32 か所。うち「無いこと」を根拠に消す所で、失敗を区別するのはコレクションの表紙・札の絵・表紙の元画像の掃除の 3 か所だけ(CollectionStore.swift:2189-2205・LayoutStore.swift:762-766)。ファイル名の読みだけのメタデータの刈り込み(`AppStores.pruneParsedOnlyMetadata` → `KnownBooks.collect`)は、読書位置が読めないと知っている本が減り、その本の行を消す(ファイル名から作り直せる行なので害は小さい) | A1: `git grep -c "(try? modelContext.fetch"` | 窓口は写しを 1 度だけ読み、読めたかどうかを持つ。読めていない表について「無い」を答えない(消す側は今の表紙の掃除と同じく何もしない)。機能ごとの分岐は足さない |
| I9 | コレクションの題(キャプション)の付け替え: アプリの中で移した本はファイル名から決まる題のときだけ新しい名前にする(`applyBookRelocation`)が、開いたときに見つけた移動(アプリの外で移した本)は題を**いつも**本の題で上書きする(取り込みで入れた別の題も消える) | A1: CollectionStore.swift:1543-1546(開いたとき)、1561-1575(アプリの中) | 窓口の `rekeyBooks` の 1 つの規則に揃える。どちらへ揃えるかはアプリの利用者に見える振る舞いなので「見える振る舞い」で依頼者に聞く(案: ファイル名から決まる題のときだけ ―― 取り込んだ題を消さない側) |

**付け替えの行の選び方**(確かめた): 付け替え先に行が無いときだけ動かし、1 冊 1 行の表(Layout・Metadata)は更新日の新しい 1 行、1 冊に何行もある表
(Bookmark・CollectionItem)は全部動かす(A1: LayoutStore.swift:205-213、BookmarkStore.swift:332-344、BookMetadataStore.swift:511-520、
CollectionStore.swift:1538-1545)。違いは表の形だけで決まり、どの機能でも同じ答えになる。**同じ規則が 4 つのストアに別々に書かれているので、窓口の
`rekeyBooks` へ移して 1 つにする**(2026-12-13、依頼者の指摘「行の選択と題の変更はライブラリ側に移して窓口を統一した方が可読性と保守性がよくないか」を採った)。
例外は宣言で表す: メタデータの「ファイル名の読みだけの行」(`isParsedOnly`)は付け替え先にあっても置き換えてよい行(§6.2 の行の役割)。

## 6. 実装案

### 6.1 形の要点

1. **窓口は保存の形で 3 つに分ける。機能ごとには作らない。**
   - **行の窓口 `Records`**: SwiftData の 10 のモデル(と §7 で移すもの)。値の型で読み書きする。
   - **設定の窓口 `Settings`**: UserDefaults の鍵と値。
   - **文書の窓口 `Documents`**: コンテナの中のファイル(JSON・画像・キャッシュの置き場)。
   3 つにするのは、操作の形が違うから(行は鍵で引き・本ごとにまとめて付け替え・消す。設定は鍵 1 つの値と変化の知らせ。文書はファイル 1 つを丸ごと)。
   1 つにまとめると、どの操作がどの保存先で意味を持つかを使う側が覚えることになり、可読性が下がる(R2 の例外)。
2. **機能に見せるのは値の型と関数だけ。** `@Model`・`ModelContext`・`UserDefaults`・コンテナのパスは窓口の中に閉じる(C: db-abstraction-scope-all-persistence)。
3. **共通部品に入れるのは DB 操作だけ(R7)。** 読む・書く・消す・まとめて保存・本の鍵の付け替え・本ごとの消去・変化の知らせ・写しの持ち方・失敗の記録・
   スキーマの世代と移行。**付け替えの規則も全部入れる**: 行の選び方・ページの鍵の列の書き換え・ファイル名から決まる列(コレクションの題)の書き換え・
   置き換えてよい行(メタデータの読みだけの行)。どれも表の型が**列と行の役割を宣言**し(§6.2)、窓口はコレクションやメタデータのことを知らずに
   宣言どおりに動く。機能側に差し込む処理は残さない。**入れないもの**: メタデータの生成・並び順・UI への知らせ方・取り消しの束ね方・キャッシュの
   捨て方(LRU)。これらは今のストア(LayoutStore など)が機能側として持ち続け、`ModelContext` の代わりに窓口を呼ぶ。
4. **メインの外(R4)**: SwiftData のコンテキストは 1 つのまま(docs/06 の規約 1)、その持ち主をメインの外の専用の直列の実行者(actor)にする。
   メインには**値の写し**だけを置き、読むのは写しから(同期・速い)、書くのは写しを直してから実行者へ順に送る。

### 6.2 行の窓口の公開の形(案)

```swift
// 値の型(Sendable)。モデルごとに 1 つ。使われていない旧列(同定の写し・hasEpubLayoutLock)は出さない。
struct ReadingStateRow: RecordRow { var bookID: String; var lastPageKey: String?; … }
struct BookmarkRow: RecordRow { let id: UUID; var bookID: String; var pageKey: String?; … }
// LayoutRow・PageLayoutRow・PageRotationRow・MetadataRow・LibraryRow・CollectionRow・CollectionItemRow・ItemRecordRow

@MainActor final class Records {               // アプリに 1 つ(AppStores が持つ)。ウインドウ・タブはこれを共有する
    // 読む(写しから。同期)
    func rows<R: BookKeyedRow>(_: R.Type, bookID: String) -> [R]
    func all<R: RecordRow>(_: R.Type) -> [R]
    func knownBookIDs(in kinds: Set<RecordKind>) -> Set<String>
    // 写しに置かない表(ItemRecord・ブックマークのデータ)を引く(実行者の上で。非同期)
    func query<R: QueriedRow>(_: R.Type, _ filter: RecordFilter<R>) async -> [R]
    // 書く(写しをその場で直し、実行者へ 1 つの取引として送る。順は保たれる)
    func apply(_ changes: [RecordChange], coalescing: CoalesceKey? = nil)
    // 本ごと(表をまたぐ。1 つの取引)
    func rekeyBooks(_ moves: [String: String], in kinds: Set<RecordKind>)   // 選び方・列の書き換えは表の宣言どおり
    func eraseBooks(_ bookIDs: Set<String>, in kinds: Set<RecordKind>)
    // 変化(1 つの知らせ。どの表・どの本か)
    var changes: AnyPublisher<RecordChangeSummary, Never>
    // 書き終わりを待つ(終了・テスト・書き出しの前)
    func flush() async
}
enum RecordChange { case insert(any RecordRow), update(RecordID, RecordPatch), delete(RecordID) }
```

**表の型が宣言する役割**(付け替え・消去・知っている本を窓口が 1 か所で行うための材料。機能の処理ではなく列と行の性質):

| 役割 | 宣言する所の例 | 窓口がすること |
|---|---|---|
| 本の鍵の列 | 全部の本の表の `bookID` | 付け替え・消去・知っている本 |
| 1 冊あたりの行の数(1 行 / 何行も) | Layout・Metadata・読書位置は 1 行、Bookmark・CollectionItem・PageLayoutOverride・PageRotationOverride は何行も | 付け替えの行の選び方(更新日の新しい 1 行 / 全部) |
| ページの鍵の列 | `Bookmark.pageKey`・`BookReadingState.lastPageKey`・`BookLayoutSettings.coverPageKey` ほか | `PageKeyRelocation` で書き換え(CLAUDE.md「A folder book's page keys…」の一覧が 1 か所になる) |
| ファイル名から決まる列 | `CollectionItem.title` | ファイル名から決まる値のときだけ新しい名前に(I9) |
| 置き換えてよい行 | `BookMetadata` の `isParsedOnly` | 付け替え先にあっても古い行で置き換える |
| 合成の鍵の列 | `PageLayoutOverride.compositeKey` | 付け替えのときに作り直す |
| 論理の鍵(§6.8 N1) | 本ごとに 1 行の表は `bookID`、ページの表は `bookID`+`pageKey` | 「あれば直す・無ければ作る」・重なった行からの選び方(I10) |
| 記録の札(§6.8 N4) | Layout は `.layout`、Bookmark は `.bookmark`、Metadata は `.metadata`、CollectionItem は `.collection` | 行を作る・消す・付け替えるときに `ItemRecords` の札を保つ |
| 親の id(§6.8 N5) | `CollectionItemRow.collectionID`・`CollectionRow.libraryID` | 関係の付け外しと連鎖の削除 |

- **`update` は欄ごとの差分(パッチ)。** 2 つのビューアが同じ本の読書位置を書くとき、今は「そのビューアが変えた欄だけ書く」(C: CLAUDE.md「persistState writes the
  display settings only when that viewer changed them」)。行ごと上書きにすると壊れるので、窓口も欄の差分で受ける。
- `coalescing` は今のデバウンス(読書位置の 400 ms、C: docs/06 の 10)を窓口の 1 か所に移すためのもの。同じ鍵の差分は実行者へ送る前に 1 つにまとめる。
- **写しは表ごとに、最初に使われたときに読む**(起動時に全部の表を読まない。A1: 段 1 の Records.swift の `table(_:)`)。ライブラリ機能が OFF の間は `CollectionItem` を読まない約束
  (CLAUDE.md「must not fetch CollectionItems while it is off」、漏れ探し L33)を、窓口の側で破らないため。OFF の間に機能がその表を読まないのは
  今どおり機能側の決まり。
- 写しに置く表は**今ストアが全件を写しに持っている表だけ**(Layout 系・Bookmark・Metadata・Collection 系・読書位置)。ItemRecord は今どおり鍵で引く(`query`)。
  ブックマークのデータ(`Data`)のような大きな列は写しに入れない。

### 6.3 実行者(窓口の中。機能からは見えない)

- `actor RecordStoreExecutor`: `ModelContainer` と唯一の `ModelContext` を持つ。**専用の直列のディスパッチキューを実行者にする**(`SerialExecutor`)。
  理由: `@ModelActor` はメインで作るとメインで走る報告が複数あり(C: Apple Developer Forums thread 736226・770416、mjtsai.com 2025-08-26)、
  このプロジェクトは既定の分離が MainActor で `@ModelActor` との組み合わせにも報告がある(C: thread 788262)。**試作で確かめた(B、§6.6)**:
  `@ModelActor` はメインで作っても `Task.detached` の中で作ってもメインで走り、自前のキューを実行者にした actor はメインで作ってもメインの外で走る。
  10 個のモデルの型は `nonisolated final class` にする(既定の分離が MainActor のため。試作で警告なしにビルドが通った)。
- コンテキストが 1 つなので、**別のコンテキストの変更がメインへ伝わらない問題(C: thread 767081・762183)は起きない**(メインのコンテキストを作らない)。
- 取引ごとに `save()` は 1 回。大きな書き込み(読み込み・掃除・1 万件の追加)は 500 件ずつ(今の `BookMetadataStore.registrationBatchSize` と同じ)に分け、
  間でほかの取引に譲る(R8)。
- スキーマの世代・移行・リセット・復旧(StoreSchemaGuard・`pendingStoreReset`)はここに集める。

### 6.4 複数のウインドウ・タブ(R8)

| 場面 | 安全 | 速さ |
|---|---|---|
| 同じ本を 2 つのタブで開き、両方が読書位置を書く | 書き込みは 1 つの実行者が受けた順に適用。欄の差分なので、互いの欄を消さない(今と同じ) | メインは写しを直すだけ。保存はまとめて |
| あるウインドウで保存データの読み込み(1 万件)中に、別のタブで本を開く | 取引は順に並ぶ。本を開くときの読みは写しからなので、読み込みの取引を待たない | 読み込みは 500 件ずつ譲る |
| 付け替え・削除の直後に別のウインドウが読む | 写しは `apply` の中で同期に直るので、すべてのウインドウが直後から新しい値を見る | 写しはアプリに 1 つ(ウインドウごとに引き直さない) |
| 書いている途中で終了 | `applicationShouldTerminate` が `flush()` を待つ(上限付き。C: メモリ terminate-later-hangs-in-main-queue-job ―― メイン外の Task とセマフォで待つ) | |

### 6.5 設定の窓口・文書の窓口

- `Settings`: 機能が鍵(`SettingKey<Value>`)を宣言し、読み・書き・消す・既定値・範囲で丸める(`AppPreferences.storedDouble` の今の決まり)・変化の知らせは窓口が行う。
  鍵の文字列と接頭辞(バックアップの `qooViewer.pref.*`)は変えない。`@AppStorage` の 2 か所は窓口の束縛に置き換える。
  **UserDefaults はメインで読み書きしてよい(B、§6.6)**: 読みは 1 万回 4 ms、書きは 1 回あたり約 64 µs。今の書き方(操作ごとに数件)ならメインを
  塞がない。1 回に数千件を書く所(保存データの読み込みで設定を戻す `SettingsBackup`)だけは束ねて書く数を測ってから決める。設定の窓口は写しを持たず、
  UserDefaults をそのまま使う(写しを足すと、外から書かれた値とのずれという新しい状態が生まれる)。
- `Documents`: 文書の名前(`DocumentID`)ごとに、読み込み・保存(原子的に・FileIO の上で・同じ文書は最後の 1 つにまとめる)・消す・大きさ。
  場所(Application Support / Caches / 一時)は窓口が決める。画像の符号化・キャッシュの上限は機能側。

### 6.6 試作の結果(B。2026-12-14、使い捨てのワークツリー。コミットしない)

Debug ビルド・署名あり(Apple Development)のテストホストで、使い捨てのディスク上のストア(`DisposableStore`)に対して測った。メインの止まりは
5 ms 周期のタイマーの最大の間隔で読む(5 ms 前後なら止まっていない)。

| 確かめたこと | 結果 |
|---|---|
| 自前の直列キューを実行者にした actor をメインで作る | 中身はメインの外で走る(`isMain=false`) |
| `@ModelActor` をメインで作る / `Task.detached` の中で作る | どちらもメインで走る(`isMain=true`)→ 採らない |
| 10 個のモデルを `nonisolated final class` に | 警告なしにビルドが通る |
| 1 万件の追加(500 件ごとに保存) | 764 ms。メインの最大の間隔 6.3 ms(止まらない) |
| 1 万件を全部読んで値へ(実行者) / 同じことをメインのコンテキストで | 163 ms(メインの間隔 6.2 ms) / 162 ms(その間メインは止まる) |
| 5 万件を全部読んで値へ(実行者) / メインのコンテキストで | 821 ms(メインの間隔 6.3 ms) / 823 ms(メインが止まる) |
| 値の辞書をメインで組む(1 万 / 5 万) | 2.1 ms / 10.3 ms |
| 2 つの書き手が同じ本の別の欄を 1000 回ずつ(取引ごとに保存) | 合計 902 ms(1 取引 約 0.45 ms)。共有の行は両方の欄が最後の値で残り、行は増えない |
| `#Predicate` の 0 件の取りこぼし(同じ名前の捕獲 / 別の名前の捕獲、各 300 回) | 0 回 / 0 回。再現しない。docs/06 の決まり 3 は元の条件が分からないので残す(窓口の中は今と同じく全件読み + 辞書) |
| UserDefaults: suite を開いて最初の読み / 1 万回の書き / 1 万回の読み | 0.5 ms / 641 ms / 4.1 ms |

読み方: 全件を読む速さは実行者でもメインでも同じで、違いはメインが止まるかどうかだけ。5 万件で 0.8 秒メインが止まるのが今の起動時の姿で、
実行者へ移すとそれが消える。写しの辞書をメインで組む費用(5 万件で 10 ms)は残る。

### 6.7 同定・追従(R3)

`ItemRecords` の DB 操作(`fetch`・`insert`・`delete`・`save`・`#Predicate`)を行の窓口の `query`・`apply` へ置き換える。`ItemRecords` の公開の口
(`register`・`backfill`・`rekey`・`keep`・`anchors(for:)`・`keys(sharing:)`)と札(Owner)・書き手の表(record-owners.tsv)はそのまま。
本の行の付け替え(`BookRecordRelocator`・4 つのストアの `applyBookRelocation`/`reconcileBookIDIfMoved` の DB の部分)は `rekeyBooks` の 1 つになる。
どの本を付け替えるか(`BookRelocationPlan`・`FoundMoves`)は同定の部品の仕事のまま。

### 6.8 再点検: ほかに窓口へ移す DB の共通の処理(2026-12-14)

対象は「利用者に直接見えず、機能の求めに従って実行される DB の処理」で、2 つ以上の機能に同じものがあるもの。見せ方・機能の決まり(何を消すか・
いつ書くか・名前のぶつかり)は対象にしない。§6.1 の 3 に既にあるもの(保存・失敗の記録・付け替え・消去・知らせ・写し・まとめ書き・スキーマ)は除く。

**移すもの**

| # | 処理 | 今どこに何回あるか(A1) | 窓口での形 |
|---|---|---|---|
| N1 | 論理の鍵(本ごとに 1 行の表の `bookID`、ページの表の `bookID`+`pageKey`、記録の `key`)での「あれば直す・無ければ作る」と、重なった行からの選び方 | 作る: `LayoutStore.existingOrNewSettings` ×2・ViewerViewModel の読書位置・`BookMetadataStore.applyUpsert`・`LayoutStore.setPageLayoutState`・保存データの読み込み(LibraryImportExportService.swift:872 付近)。選び方は I10 | 表が論理の鍵を宣言し、`apply` に「鍵で直す(無ければ作る)」を 1 つ置く。直列の実行者が受けるので、2 つのウインドウが同時に作っても行は 1 つ(今はメインの直列で守られている性質をそのまま保つ) |
| N2 | 消す前の行の値を控え、同じ id・日付の行を作り直す(取り消し) | `Bookmark.Snapshot`、コレクション・ライブラリの控え(CollectionStore.swift:2400-2470 で列を 1 つずつ写す)、読書位置の取り消し | 行の値の型そのものが控えになる(値の型で読み書きするので、控え用の型と「列を 1 つずつ写す」コードが要らない)。**列を足したときに写し忘れる穴**(`holdsNonExportedData` と同じ種類)が無くなる。戻すときにどれを足さないか(同じページ・名前のぶつかり・入れ先のグループが無い)は機能側のまま |
| N3 | 読めたかどうか(I12) | 表紙の掃除 3 か所だけが自前で区別 | 窓口が写しを読めたかを持ち、読めていない表は「無い」を答えない |
| N4 | 本の行がある ⇔ 記録(`ItemRecords`)にその機能の札がある、を保つこと | 札を付ける: Layout 2・Bookmark 4(ストア 2・ビューア 2)・Metadata 3・Collection 1(record-owners.tsv)、片付け: 起動時の `keep` 4 つ(AppStores.prepareItemRecords)、付け替え: `BookRecordRelocator` と `AppState.open` | 本の表が「どの札か」を宣言し、窓口が本の行を作る・消す・付け替えるときに `ItemRecords` の口(`register`・`keep`・`rekey`)を呼ぶ。手がかり(`BookRowAnchors`)は今どおり機能が FileIO で集めて `apply` に添える。同定の判断(どこにあるか・何が起きたか)は同定の部品のまま。札の決まり(record-owners.tsv)は、本の 4 表については窓口の宣言 1 行ずつになる |
| N5 | 親子の行(ライブラリ → コレクション → 本)の付け外しと連鎖の削除。1 万件をまとめて付け外す決まり(CLAUDE.md「SwiftData to-many relationships are attached/detached in bulk」) | CollectionStore・取り消しの作り直し・保存データの読み込み | 値の型は親の id を持ち(`CollectionItemRow.collectionID`)、関係(`@Relationship`)の付け外しと連鎖は窓口の中だけ。まとめて付け外す決まりも窓口の中の 1 か所になる |

**移さないもの(機能側の決まり)**

| 処理 | 理由 |
|---|---|
| 読書位置の件数の上限と刈り込み(`LibraryDataPruner`) | 上限は利用者の設定、開いている本を外すのはビューアの事情。使うのは 1 か所だけ。窓口は「更新日の古い順に読む」「消す」を出すだけ |
| どの表が「本を知っている」か(`KnownBooks`) | 呼び手ごとに入れる表が違う(メタデータを入れない・機能の表を入れない)。窓口は `knownBookIDs(in:)` で表を選ばせる |
| 更新日を進める出来事(コレクションの並び・最後に読んだ時) | 何を「変えた」と数えるかは機能の意味。窓口が勝手に進めない(付け替えだけは I11 で揃える) |
| 起動時の一度きりの移行 8 つ(表紙の分離・表紙の置き場・下書き・規則の旧形式・ループ・シークレットフォルダ・キー割り当て・記録) | 何を移すかが機能ごとに違い、済みの印も中身に合わせて違う(印・世代・元を消す)。どれも動いている。共通の仕組みを足すと新しい決まりが増える |
| 表紙のファイルの掃除の保ち方(元画像は 30 日隔離、札の絵はすぐ消す) | 作り直せるかどうかが違う。窓口は「参照されている名前」を、読めたかどうか付きで渡すだけ(N3) |
| 並びの番号の振り直し(ライブラリ・コレクション) | コレクションだけの決まり |
| ブックマークの同じページの重複を防ぐ・保存データの読み込みの上書き / 足すの選択・取り消しの束ね方 | 機能の決まり(§6.1 の 3) |

### 6.9 窓口は DB を十分に隠すか(形式を変えても窓口の中に閉じるか)

目標: SwiftData を別の形式(SQLite を直に・GRDB・ファイル)へ替えても、変わるのは窓口の中(`Services/Persistence/`)だけで、機能・同定の部品・
テストの書き方は変わらない(C: db-abstraction-scope-all-persistence)。§6.2 の案を点検すると、**今の案のままでは閉じない所が 6 つある**:

| # | 漏れ | 今の案・今のコード | 直し |
|---|---|---|---|
| L1 | 行の値の型が SwiftData の保存の都合の列をそのまま持つ | モデルの `…Raw`・`…Data` の列が 21(`grep "var \w+(Raw|Data)\b" Models/`)。例: `coverAspectRatioRaw`・`extraValuesData`・`editsData` | 値の型は機能の値(列挙・配列・構造体)で持ち、`Raw`・`Data` への符号化は窓口の中。保存の形を変えても値の型は変わらない |
| L2 | `RecordID` が何かを決めていない | §6.2 の `RecordChange` | 行の id は自前の値(`UUID` の列、または論理の鍵)。`PersistentIdentifier` は出さない(今コードに使う所は無い) |
| L3 | `RecordFilter` が `#Predicate` のように形式の言語を持ち込む恐れ | §6.2 の `query` | 絞り込みは窓口が持つ有限の型(鍵で・鍵の集まりで・ファイルノードで・更新日の古い順に n 件)。任意の述語は受けない |
| L4 | 設定のバックアップが UserDefaults を丸ごと読む | SettingsBackup.swift:66(`dictionaryRepresentation()` を接頭辞で拾う) | 設定の窓口に「バックアップする設定を全部読む / 書き戻す」を置き、接頭辞の決まりは窓口の中へ |
| L5 | 保存の場所を機能が知っている | ResourceMonitorView.swift:206(`QooViewerApp.modelConfiguration.url`)、StorageUsageScanner.swift:87(`default.store` + `-wal` + `-shm`) | 窓口が「保存データの大きさ」を答える(`DiskFootprint` で数える決まりは今のまま) |
| L6 | テストが SwiftData を直に組む | テストの 22 ファイルが `modelContext`・`ModelContainer` を使う(`InMemoryLibrary`・`DisposableStore` を含む) | テストは窓口の「メモリの上の組み立て」と「使い捨てのディスクの組み立て」から作り、行は窓口で読む。ディスクの組み立ては移行・開き直しを確かめるために残す(形式を替えるときは窓口のテストだけが変わる) |
| L7 | ビューと ViewModel がモデルのクラス(`@Model`)を直に持つ | 漏れ探し L45(Views/ の中で BookCollection 12 ファイル・BookLibrary 10・CollectionItem 9 ほか。コメントの言及を含む A1)、ViewerView.swift:276 | 行の値の型に置き換える(§3.1 の「ビューが @Model を持つ」と同じ所。段ごとに移す) |
| L8 | 同定の記録の札が `,layout,bookmark,` の区切り文字列で、`#Predicate` の `contains` で照らす | A1: ItemRecord.swift:38、ItemRecords.swift:180-184,356-365(漏れ探し L17) | 機能に見せるのは札の集合(`Set<Owner>`)だけ。文字列への符号化と照らし方は窓口の中(L1 と同じ) |

**窓口の外に残してよいもの**: AppKit の表が自分で保存する列の並び・幅(`NSTableView.autosaveName`、3 表)は、フレームワークが UserDefaults に直に
書く UI の状態で、アプリの DB ではない。窓口を通す口が無いので外に残し、台帳では PREF write として数える(G6)。DB の形式を替えても、これは
UserDefaults のまま残る(設定の窓口も UserDefaults なので食い違わない)。

ほかに窓口の中へ入れるもの(§6.3 と重なる): スキーマの世代(`StoreSchemaGuard`)・開けないときの作り直し(利用者に尋ねる画面は機能側。窓口は「開けなかった」と理由を返し、作り直しの求めを受ける)・
docs/06 の SwiftData の規約(コンテキストは 1 つ・`.unique` を付けない・`#Predicate` で絞らない)。これらは窓口の中の注意書きになり、機能を書く人が知る決まりから外れる。

**閉じていることを機械で確かめる**: 移し終えた段から、`import SwiftData`・`ModelContext`・`FetchDescriptor`・`UserDefaults`・`@AppStorage`・
コンテナのパスを窓口のファイルの外で使うと落ちる規則を `scripts/ci/check-api-bans.py` に足す(段ごとに許すファイルの一覧を縮める)。台帳では、
DB・設定の層の記号の出現が窓口のファイルだけになることを数で確かめる(段 L の後)。

## 7. DB の構成の見直し(R6)

**方針**: 本に関する情報は SwiftData の行に置く。表をまたいで 1 行に統合はしない(下の理由)。SwiftData の外にある本ごとの一覧は、行へ移すと
付け替え・消去・取り込みが窓口の共通の操作で済む所だけ移す。

| # | 今 | 案 | 理由 | 互換 |
|---|---|---|---|---|
| S1 | 履歴(UserDefaults `recentBookEntries`) | SwiftData の表 `RecentBook`(順・パス・フォルダか) | 自前の `relocate`・移行・件数の上限の掃除が窓口の操作になる(I6) | 起動時に 1 回移す。古い鍵は残す(古いアプリへの戻り道)。保存データの JSON に履歴は入らない(今と同じ) |
| S2 | 機能 OFF の間に変わった本(UserDefaults の文字列の配列) | 同上の理由で行(`BookLayoutSettings` の列か専用の表) | 自前の `relocateBooksChangedWhileDisabled` が消える | 同上 |
| S3 | 本の一覧 corpus.json | 行(本ごとに「どの機能が記録したか」) | 自前の `relocate` と、メインの同期の読み込み(I8)が消える | 同上。写しなので書き出しに入れない(今と同じ) |
| S4 | 最後の本(UserDefaults の 1 つのパス) | 変えない | 1 つの値で、表にする益が無い | — |
| S5 | スマートライブラリの catalog.json・各キャッシュ | 変えない(文書の窓口へ) | 作り直せる写し。本の情報の正本ではない | — |
| S6 | 中身の指紋が読書位置とレイアウトの 2 か所(I7) | **変えない(2026-12-14 に確かめた)**。同じ値の写しではなく、基準の時点が違う: 読書位置の指紋は本を開くたびに書き直す「最後に読んだときの中身」(A1: ViewerViewModel.swift:769)、レイアウトの指紋は行を作ったときと、差し替えの確認で「そのまま適用」を選んだときだけ書く「レイアウトを合わせた中身」(A1: LayoutStore.swift:442,1293)。1 つにすると、開いただけでレイアウトの差し替えの確認が出なくなる | 写しではないので、まとめる益が無い | — |
| S7 | 使われていない列(同定の写し 4 モデル・hasEpubLayoutLock) | 変えない。値の型に出さない | 名前を変える・消すと移行になり、古いアプリで開いたときに列が消える(C: docs/06 の 5、CLAUDE.md「SwiftData silently migrates…」) | — |

**1 冊 1 行への統合をしない理由**: 読書位置・レイアウト・メタデータは行ができる時期と消える時期が違う(読書位置は開いた本だけで件数の上限で消える、
メタデータは開いていない本にもある、レイアウトは変えた本だけ)。1 行にまとめると「空の行」と「消してよいか」の判定が増え、保存データの JSON の形と
`holdsNonExportedData` の決まりも変わる。本ごとの操作(付け替え・消去・知っている本)は窓口が表をまたいで 1 つの取引で行うので、統合しなくても
使う側からは 1 冊の単位で扱える。

## 8. 段の案(計画の前の見込み)

**表ごとに、触る所を全部いっぺんに窓口へ移す。** 移していない表は今のまま `mainContext` で動き、移した表は窓口が持つ。1 つの表を両方から触る期間を作らない
(写しと DB が食い違う)。全部移し終えるまでは窓口の中もメインの `mainContext` を使い、最後の段で実行者をメインの外へ移す(機能の側は変わらない)。
移し終えたかは、段 L の台帳(C1)で「その表のモデルへの参照が窓口の外に 0」と機械で確かめる。

| 段 | 吸収する既存の扱い | 目的への寄与 |
|---|---|---|
| L | 台帳の漏れ G1〜G6 の対策 C1〜C5 と表の行 | 移す対象を台帳から引け、移し終えたことを機械で確かめられる(R1。C: 計画「段 L の中身」の結果) |
| P | ~~試作~~ 済み(§6.6)。残りは「使う所の全部」の A2(作業ツリーで名前を変えてビルドし、使う所をコンパイラに数えさせる) | §6 の D の行を B にする |
| 1 | 行の窓口の骨組み + **読書位置**(ストアが無く 10 ファイルから直に。I3) | 一番ばらばらな所から |
| 2 | ブックマーク(BookmarkStore とビューアの直の書き込み) | |
| 3 | レイアウト(3 つの表) | |
| 4 | メタデータ | |
| 5 | コレクション(3 つの表。ビューが持つ `@Model` を値の型へ) | 一番大きい。読み(ビュー)と書きで分けるかは P の後に決める |
| 6 | 同定の記録(ItemRecords。I2) | R3 |
| 7 | 表をまたぐ処理を `rekeyBooks`・`eraseBooks` へ(BookRecordRelocator・BookSavedDataEraser・LibraryDataPruner・KnownBooks・取り込み) | I1・I4・I5・I6 |
| 8 | 実行者をメインの外へ(`mainContext`・`@Environment(\.modelContext)`・`.modelContainer` を消す) | R4・R8 |
| 9 | 設定の窓口(30 ファイル) | R2 |
| 10 | 文書の窓口 | R2・I8 |
| 11 | 構成の見直し S1〜S3(S6 は依頼者の答え次第) | R6 |

## 9. 6 つの軸(見込み。段ごとに数で確かめる)

| 軸 | 前 | 後 |
|---|---|---|
| 可読性 | DB の扱いが 1,273 関数・5 つのストア・ストアの無い表に散る | DB を知るのは窓口の中だけ。ストアは機能の決まりだけ |
| 保守性 | 付け替え・消去・保存の失敗・写しの直し方がストアごと | 1 か所 |
| 拡張性 | 新しい表は保存・付け替え・消去・知らせを自分で書く | 値の型と `RecordKind` を足すだけ |
| 速度 | メインで全件の fetch(例: 5 万行のメタデータで 0.5〜1.5 秒の見込み ―― .claude/plans/responsiveness-audit-2026-10-06.md の R4-8) | メインは写しだけ。**写しの読み込みが起動に乗る分は P で測る**(悪くなるなら起動の順を見直す) |
| 堅牢性 | 削除済みの行への書き込みの守り・保存の失敗の記録がまちまち | 1 か所 |
| 単純性 | — | **増える**: 値の型 10・窓口 3・実行者。減る: ストアの写しの持ち方 5・付け替え 9・保存の書き方 40 か所。差し引きは段ごとに数える(PLN-6) |

## 10. 未決(依頼者に 1 つずつ聞く)

1. ~~この方向で調べる作業へ進めてよいか~~ → 2026-12-13「進めて」。試作は §6.6、漏れ探しは下の記録(2026-12-14、関門の依頼文を直す許可「入れてよい」の後)。
2. ~~S6(中身の指紋の重複)~~ → 確かめた結果、写しではなかった(§7 の S6)。変えないので依頼者の判断は要らない。
3. コレクションの段を読みと書きで分けるか → 計画で決める(試作で 1 万件の写しを読むのに 0.16 秒・辞書 2 ms と分かったので、分ける理由は
   性能ではなく 1 段の差分の大きさだけ。計画の文書で段の差分の見込みを数えて決める)。
4. ~~I9(付け替えのときの題の書き換え)~~ → **決定(2026-12-14、依頼者「よい」)**: 開いたときの付け替えも「ファイル名から作った題のときだけ
   新しい名前にする」に揃える(利用者・読み込みが入れた題は消さない)。
5. ~~I10(重なった行からどれを採るか)~~ → **決定(2026-12-14、依頼者「よい」)**: 窓口の 1 つの規則で「更新日の新しい行」を採る。重なった行は消さない。
6. ~~I11(付け替えで更新日を進めるか)~~ → **決定(2026-12-14、依頼者「よい」)**: どの経路の付け替えでも更新日を進めない。見える所: ブックマークと
   レイアウトの編集ウインドウの本の一覧は、ブックマークの無い本の日付にレイアウトの行の更新日を出す(BookmarkListView.swift:297-304)ので、
   開いたときに移動を見つけた本の日付が「今」に変わらなくなる。
7. ~~I13(利用者が作ったデータが読めなかったとき)~~ → **決定(2026-12-14、依頼者「よい」)**: 窓口は読めなかった元の値の写しを残すだけ。
   知らせ方は足さない。MetadataRulesStore の「上書きを止めて知らせる」は機能側にそのまま残す。

**漏れ探しの記録(2026-12-14)**: 作業の流れの関門の依頼文(brief-id 8abac17c05f952aa)で、この文書を読まないエージェントが 45 項目を返した。
根拠を開いて確かめ、この文書に無かったものを取り込んだ: G6(L13)・I8 の誤りの訂正(L39)・I10 の箇所の追加(L22)・I13(L27)・
I14(L29・L30)・写しを使うときに読む決まり(L33)・§6.9 の L7(L45)・L8(L17)。ほかの 36 項目はこの文書に既にあるか、機能側の決まり
(L31 シークレットウインドウ・L32 開いている本の除外)だった。「使う所の全部」の欄(L9〜L12)はエージェントも A1 で、§4 が求める A2
(名前を変えてビルドする)は計画の段 P で取る。

## 11. Web 検索の記録(INV-28)

| 検索語 | 読んだもの | 結論 |
|---|---|---|
| SwiftData ModelActor runs on main thread when initialized on main thread | Apple Developer Forums 736226・770416・788262・801846、mjtsai.com 2025-08-26 | 裏付けあり(報告のみ、公式の説明は無い)。作った文脈の実行者を引き継ぐ。回避は外で作るか、自前の実行者 |
| SwiftData background ModelContext changes not reflected in mainContext views merge | 767081・762183・759364・763487 | 版により別のコンテキストの変更がメインへ伝わらない。**コンテキストを 1 つにすれば当たらない** |
| SwiftData ModelActor performance fetch off main thread Sendable PersistentIdentifier | 805409・792391・766973・775661・797050 | モデルを actor の境界の外へ出さず、Sendable な値か PersistentIdentifier で渡す。裏のコンテキストは自動保存しない(明示の save)。挿入直後の識別子は仮 |

1 行目の結論(`@ModelActor` がメインで走る)は試作で確かめた(§6.6)。全文を読んだのは検索の要約の範囲で、INV-28 の「5〜10 件を全文」はまだ。調べる作業(段階 1 の続き)で読む。

## 12. 段 4 の実装で崩れた前提と、調べ漏らしたこと(2026-12-14、INV-19)

段 4(メタデータの表を窓口へ)の実装と計画の点検の途中で、次の 4 つが計画の前提と食い違った。計画を継ぎ足す前に、何を調べ漏らしたかをここに書く。

| 崩れた前提 | 調べ漏らしたこと | 証拠 | 計画への反映 |
|---|---|---|---|
| 写しの最初の読み込みは、今の起動の読みと同じ量を早めるだけ(計画の段 4「メインの重さ」) | §6.6 の試作は「5 万件を全部読んで値へ」(0.82 秒)だけを測り、**今の起動が何をどの時期に読んでいるか**(init は本の鍵と更新日だけ、全部の欄はメタデータ生成が起動の 2 秒後に読む ―― AppStores.swift の `metadataGenerator.start(initialDelay: .seconds(2))`)と並べていなかった。そのため、init が約 0.8 秒長くなることを見落とした | B: `RecordsTests` の 5 万行の比べ(計画の段 4 の実測の表の 1 回目と 2 回目)。A1: AppStores.swift の起動の流れ | 計画の段 4「メインの重さ」の止める条件を、起動の流れ全体の比べに直した |
| 全部の削除は「すべて削除」・置き換えの取り込みで使われる(段 3 の `deleteAllLayoutData` を 1 行ずつにした・段 4 で一括の口を足そうとした) | 呼ぶ所を確かめず、名前とコメントから使われていると思い込んだ。実際は 2026-08-03 の f5eac56e からリセットが保存データのファイルを消す形で、2 つの関数は呼ばれていない(`deleteAllMetadata` は最初から) | A1: `git grep`・`git log -S`(段 4 の壊し方の探しで見つかった) | 計画の段 4 の 4a の 4(2 つを外す)。段 1〜3 の「必ず動く場面」の「すべて削除」も誤り |
| 段 4 は見える振る舞いを変えない(段 4前 で選び方と更新日を揃えたので) | 以前のストアの写しが、重なった行のある本で行を消した・付け替えた後に何を見せていたか(写しから外すだけで、起動し直すまで残りの行を見せない。付け替えは選んだ 1 行だけを動かし、残りは元のパスの行として編集ウインドウに残る)と、窓口の後で何が見えるかを並べていなかった。段 4前 は「どの行を選ぶか」だけを揃え、消す・動かす後の見え方を調べなかった | A1: HEAD の BookMetadataStore.swift:201・321・417・478・526(写しから外す)・532・565-569(選んだ行だけ動かす)、MetadataWorkspace.swift:389(編集ウインドウは `allRecords()` の本ごと)。計画の点検(2026-12-14)の SPC-25 の指摘で見つかった | 計画の「## 見える振る舞い」の I16 と、それを先に入れる段 4前2 |
| 触る所の一覧(索引の 16 ファイル)が全部 | 漏れは無かった。CbzExporter.swift の差分はコメントの中の型の名前(`BookMetadata.exportableVolumeText` → `BookMetadataRow.…`)を一括の置き換えで直したもので、索引はコメントを数えないので一覧に出なかった | A1: `git diff` は CbzExporter.swift:56 のコメント 1 行だけ。索引(CI 49249256039)の `exportableVolumeText` の参照は BookMetadata.swift と CbzExportViewModel.swift:62 だけ | 計画の段 4 の触る所に「コメントだけ」と書いた |

次の段(5 以降)で同じ漏れを出さないため、段の計画の「メインの重さ」には、§6.6 の試作の数ではなく**今の起動の流れの中でその表を誰がいつどれだけ読むか**
(A1)と、窓口の後の同じ流れ(B)を並べて書く。機能の働きを前提に書くときは(「〜で使われる」)、呼ぶ所を `git grep` で確かめてから書く。「見える振る舞いを変えない」と書くときは、以前の写し・控えが行を消す・動かす後に何を見せていたかと、
窓口の後に見えるものを並べて書く。
