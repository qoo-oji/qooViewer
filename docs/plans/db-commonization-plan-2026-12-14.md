# DB 操作の共通部品化 ―― 計画(2026-12-14)

目的: 各機能が保存の仕組み(SwiftData・UserDefaults・コンテナのファイル)を知らずに、値の型と共通の窓口だけで保存データを読み書きし、保存の I/O は
メインの外の 1 か所が順に行う形へ、見える振る舞いを変えずに移す。

調べた結果と実装案は `docs/plans/db-commonization-proposal-2026-12-13.md`(以下「提案」)。この計画は提案の §8 の段を、合意して進める単位にしたもの。
合意は段ごとに取る。いま合意を求めるのは段 L だけで、次の段に進むときは、その段の触る所の全部と数をこの文書に書き足し、「## 合意する段」を
書き換えて合意を取り直す。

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

(出典: 提案の「## 要件」と同じ。R1〜R8 は依頼者の 2026-12-13 の会話、R9・R10 は 2026-12-14 の会話。)

## 見える振る舞い

段 L・P はアプリのコードに触れなかった。段 1 で利用者に見える変化は、下の I10 のうち読書位置の表の分だけ(同じ本の読書位置の行が
重なっている古い保存データで、更新日の新しい行から開く)。

計画全体で利用者に見える変化は、依頼者が 2026-12-14 に決めた次の 4 つだけ(提案 §10)。どれもその表を窓口へ移す段で入る。

- I9(段 5b): アプリの外で移した本を開いて移動が見つかったとき、コレクションの本の題は、ファイル名から作った題のときだけ新しい名前にする
  (今はいつも本の題で上書きし、利用者や読み込みが入れた題が消える)。
- I10(段 1・3・4): 同じ本に 1 行のはずの表(読書位置・レイアウト・メタデータ)に行が重なっているとき、更新日の新しい行を採る
  (今は取得の順で最初の行で、起動ごとに変わりうる)。重なった行は消さない。
- I11(段 3・4・7): どの経路の付け替えでも更新日を進めない。ブックマークとレイアウトの編集ウインドウの本の一覧で、開いたときに移動が見つかった本の
  日付が「今」に変わらなくなる。
- I13(段 10): 利用者が作ったデータ(スマートコレクション・よく使う場所・自動リネームの規則)の保存が読めなかったとき、読めなかった元の値の写しを
  残す。知らせ方は足さない。

開発者には、段 L で次が変わる: `@Model` の型の属性を読み書きする関数が台帳の DB の操作に出る。SwiftUI・AppKit・Sparkle が包む永続化
(`@AppStorage`・`modelContext`・`autosaveName` など)の記号を DB・設定以外の層に判定すると台帳の検査が落ちる。DB の記号の操作が読む・書く・
消す・保存・構成に分かれる(R1)。

## 調べた結果

docs/plans/db-commonization-proposal-2026-12-13.md

## 合意する段

- 段: 1 行の窓口の骨組みを作り、読書位置を移す(と、CI の失敗の対策: 自動リネームの見張りの起点 ―― 「別の課題」)
- 範囲: qooViewer/Services/Persistence/*, qooViewer/Models/BookReadingState.swift, qooViewer/App/QooViewerApp.swift, qooViewer/App/AppStores.swift, qooViewer/Services/LibraryDataPruner.swift, qooViewer/Services/LibraryImportExportService.swift, qooViewer/ViewModels/AppState.swift, qooViewer/ViewModels/BookRecordRelocator.swift, qooViewer/ViewModels/BookSavedDataEraser.swift, qooViewer/ViewModels/ExternalMoveSweeper.swift, qooViewer/ViewModels/KnownBooks.swift, qooViewer/ViewModels/LayoutStore.swift, qooViewer/ViewModels/LibraryCleanupViewModel.swift, qooViewer/ViewModels/NonBookFolderSweeper.swift, qooViewer/ViewModels/SmartLibraryCatalog.swift, qooViewer/ViewModels/ViewerViewModel.swift, qooViewer/Views/ContentView.swift, qooViewer/Views/ViewerView.swift, qooViewer/Views/SecretFolderSettingsView.swift, qooViewer/Views/ShelfCoverImportWindow.swift, qooViewer/Views/LibraryImportWindow.swift, qooViewer/Views/LibraryExportWindow.swift, qooViewer/Views/LibraryCleanupWindow.swift, qooViewer/ViewModels/BookDataDeletion.swift, qooViewer/Services/AutoRename/AutoRenameService.swift, qooViewerTests/*, docs/06-persistence.md, CLAUDE.md, scripts/ledger/tables/*, docs/plans/db-commonization-plan-2026-12-14.md, docs/plans/db-commonization-proposal-2026-12-13.md
- Bash: 許す

## 段の一覧

表ごとに、触る所を全部いっぺんに窓口へ移す。1 つの表を窓口と `mainContext` の両方から触る期間を作らない。全部の表を移し終えるまでは窓口の中も
メインの `mainContext` を使い、段 8 で実行者をメインの外へ移す(機能の側は変わらない)。移し終えたかは、段 L の台帳(C1)で「その表のモデルへの
参照が窓口のフォルダの外に 0」と機械で確かめる。

| 段 | 吸収する既存の扱い | 要件 | 目的への寄与 | 確かめる項目 |
|---|---|---|---|---|
| L | 台帳の漏れ G1〜G6 の対策 C1〜C5 | R1 | 移す対象を台帳から引け、移し終えたことを機械で確かめられる | 下の「段 L の中身」の各行 |
| P | 「使う所の全部」を A2 にする。段 L の後の台帳(コンパイラの索引から作る occ.tsv。モデルの型・メンバー・SwiftData・設定の記号への参照を関数ごとに持つ)から、表ごと・段ごとの触る関数とファイルを数える。索引で足りるかは、使い捨ての作業ツリーで読書位置のモデル `BookReadingState` を外したビルドのエラーの位置と、台帳の一覧を 1 表だけ突き合わせて確かめる(全部の表を名前を変えてビルドする当初の手順は、同じ情報を索引が既に持つので、この 1 表の突き合わせに替える) | R1・R2 | 段 1〜11 の触る所の全部と数を推測でなく数えた値にする | 読書位置のビルドのエラーの位置の関数が、台帳の一覧にすべてある(台帳にだけあるものは理由を書く)。段 1〜11 の触る所と数がこの文書の「数」に入る |
| 1 | 行の窓口の骨組み(`Records`・値の型の約束・役割の宣言・取引・変化の知らせ)+ 読書位置(ストアが無く 10 ファイル・17 関数から直に ―― 段 P の A2。I3・I10・I12) | R2・R5・R7・R8・R9・R10 | 一番ばらばらな所から窓口を作り、骨組みを 1 つの表で端から端まで動かす | 読書位置の保存 → 閉じる → 開き直すテスト(`DisposableStore`)、2 つのビューアが同じ本の別の欄を書くテスト、重なった行で更新日の新しい行を採るテスト、台帳で `BookReadingState` への参照が窓口の外に 0 |
| 2 | ブックマーク(BookmarkStore とビューアの直の書き込み。I1・I4) | R2・R5 | 2 つ目の表で骨組みの形を確かめる | 既存の `BookmarkStore` のテスト、付け替えのテスト、台帳で `Bookmark` の参照が窓口の外に 0 |
| 3 | レイアウト(3 つの表。I10・I11) | R2・R5・R9 | ページの鍵の列・合成の鍵の宣言を入れる | 既存のレイアウトと読み込みのテスト、付け替えで更新日が進まないテスト、台帳 |
| 4 | メタデータ(I10・I11、置き換えてよい行) | R2・R5・R9 | 置き換えてよい行の宣言を入れる | 既存の `MetadataGenerator` のテスト、読みだけの行の付け替えのテスト、台帳 |
| 5a | コレクションのビューが持つ `@Model` を、CollectionStore が出す値の型に替える(DB を触る所は変えない) | R10 | ビューが DB の型を知らない形にし、5b を店の中だけの変更にする | 既存のコレクションのテスト、台帳で `Views/` の下のコレクションのモデルへの参照が 0 |
| 5b | コレクション(3 つの表、親子と連鎖の削除。I9) | R2・R5・R9 | 親の id・ファイル名から決まる列の宣言を入れる | 既存のテスト、付け替えで題がファイル名由来のときだけ変わるテスト、台帳 |
| 6 | 同定の記録(ItemRecords。I2・I14) | R3 | 同定の記録も同じ窓口を通す | 既存の同定のテスト、`#Predicate` を使わない引き方で 0 件を返さないテスト、台帳 |
| 7 | 表をまたぐ処理を `rekeyBooks`・`eraseBooks` へ(BookRecordRelocator・BookSavedDataEraser・LibraryDataPruner・KnownBooks・取り込み。I1・I4・I5・I6) | R2・R5・R9 | 付け替え・消去の規則を 1 か所にする | 既存の付け替え・消去・取り込みのテスト、台帳で 4 つのストアの自前の付け替えの関数が無いこと |
| 8 | 実行者をメインの外へ(`mainContext`・`@Environment(\.modelContext)`・`.modelContainer` を消す) | R4・R8 | DB の I/O をメインから外す | 試作と同じ測り方(5 万行の読み込み中のメインの最大の隙間)をテストに、2 つの書き手の並行のテスト、台帳で SwiftData の記号への参照が窓口の外に 0 |
| 9 | 設定の窓口(30 ファイル。保存データの書き出しの `SettingsBackup` を含む) | R2・R10 | UserDefaults を窓口の中に閉じる | 既存の設定・書き出しのテスト、台帳で PREF の層の参照が窓口の外に 0(NSTableView の列の保存は受け入れた例外として表に書く) |
| 10 | 文書の窓口(I8・I13) | R2・R4・R5・R10 | コンテナのファイルを窓口の中に閉じ、FileIO に揃える | 読めない文書の写しが残るテスト、台帳でコンテナの持ち主が窓口だけ |
| 11 | 構成の見直し S1〜S3(履歴・OFF の間に変わった本・corpus.json を行へ) | R6 | 自前の付け替えをさらに 3 つ消す | 起動時の移行のテスト(古い鍵を残す)、付け替えのテスト |

段 P は、作業ツリーでのビルドだけでアプリのコードを変えない。段 1 からはアプリのコードを変えるので、その段の合意の前に、提案 §6 の形・この計画の
壊し方の点検(PLN-19)・自分での点検を、その段について書いて点検する。

## 段 L の中身

| 変更 | 要件 | 目的への寄与 | 確かめる項目 |
|---|---|---|---|
| C1: `occurrences.py` で、`@Model` の型(今 `ledger.py` が db.tsv のために見つけている型と同じ見つけ方)のメンバーへの参照を、索引の役割から層 DB の行として occ.tsv に出す(読み 8 → read、書き 16 → write、init の呼び → create)。判定の表の行は増やさない | R1 | `@Model` の属性を読み書きする 573 関数(G1)が台帳の DB の操作に出る | CI の材料で、層 DB の関数が 691 → 約 1,264(691 + 573)になる。差は関数の一覧で説明する |
| C2: symbols.tsv の 13 行の判定を直す。`AppStorage` の 3 記号 → PREF write、SwiftUI の `modelContext`・`modelContainer` の 5 記号 → DB schema、Sparkle の `clearFeedURLFromUserDefaults` → PREF write、NSTableView の `autosaveName`・`autosaveTableColumns` の 4 記号 → PREF write | R1 | 包まれた永続化(G2〜G4・G6)が設定・DB の層に出る | `build-ledger.sh` が差 0 で 0 で終わる |
| C3: `check.py` に検査を足す: 外部シンボルの名前・型・モジュールに `UserDefaults`・`AppStorage`・`SceneStorage`・`ModelContext`・`ModelContainer`・`PersistentModel`・`CFPreferences`・`autosave`(大小を問わない)を含み、層が PREF・DB 以外なら落とす | R1 | 別のフレームワークが包んだ永続化を次から機械で拾う(G2 の原因の再発防止) | C2 の前の表で走らせると、ちょうど上の 13 行で落ちる。C2 の後は 0 |
| C4: 層 DB の 60 行の操作を `query` から read・write・delete・save・schema に分ける(コンテナ・構成・スキーマの記号は schema) | R1 | 書く所・消す所の一覧が台帳から引ける(G5) | 層 DB で操作が `query` の行が 0 |
| C5: docs/16「範囲」に「暗黙の永続化」(マクロが作るアクセサ・包む API)と C1・C3 の意味、落ちたときの直し方を書く | R1 | 前提を明文化し、次の人が判定の付け方を知る | docs のリンクの検査(`check-all.sh`)が通る |
| 表は CI の実行 49117525938 の材料から作る(このブランチはアプリのコードを変えていないので、main `fc5862f2` の材料がそのまま当たる)。判定は Claude が記号ごとに読んで付ける | R1 | 表を閉じる | `build-ledger.sh` が差 0 で 0 で終わる |
| アプリ・テストのコードに触れていないことを確かめる | R7 | 振る舞いを変えない | `git diff --name-only` に qooViewer/・qooViewerTests/ の下が無い |

触る所の全部: scripts/ledger/occurrences.py・ledger.py(db.tsv が C1 の行を数える所)・check.py、scripts/ledger/tables/symbols.tsv(73 行の書き換え。
行は増減しない)、docs/16-resource-ledger.md。

**段 L の結果(2026-12-14、CI の実行 49117525938 の材料。Xcode 27.1)**

| 確かめる項目 | 結果 |
|---|---|
| C1 層 DB の関数の数 | 682 → 1,084(+402)。見込みの「691 + 573」と違う理由: 提案の 573 は `@Model` の型か属性に触る関数を数えていた。うち 105 は型だけの参照(引数・変数の型。DB の操作ではない)、50 はモデルのファイルの中でマクロが作る暗黙の参照だけの関数(`_$backingData` など。数えない)、1 は関数の外の `#Index` の行(マクロ自体が層 DB の記号)。提案の 691 は数え方が違う(ここは関数の USR で数えた。ファイルと関数の名前の組で数えると 690。残る 1 の差は確かめていない)。`models.tsv` の型 10・メンバーを合わせて 380 記号 |
| C1 の操作の内訳 | read 1,373・write 347・create 28・call 27(モデルのメンバーの参照) |
| C2 | 13 行(PREF write 8・DB schema 5)を書き換えた |
| C3 | C2 の前の symbols.tsv で走らせると、ちょうど 13 行で落ちた。C2 の後は 0 |
| C4 | 60 行を schema 39・read 11・write 7・delete 2・save 1 に分けた。層 DB で操作が `query` の行は 0 |
| 閉じの検査 | `build-ledger.sh` が 7 つの表すべて差 0、包まれた永続化 差 0 で、0 で終わった |
| アプリ・テストのコード | `git diff --name-only` に qooViewer/・qooViewerTests/ の下は無い |

**段 P の結果(2026-12-14)**

索引で足りるかの突き合わせ: 使い捨ての作業ツリー(`.claude/worktrees/db-a2`、コミットしない)で `BookReadingState` の型の名前を変え、
アプリをビルドした。ふつうのビルドでは一部しか出なかった(1 回目 9 ファイル・23 行、続けた 2 回目 3 ファイル・6 行。出ない理由は確かめていない)。モジュール全体を 1 度に調べる設定(`SWIFT_COMPILATION_MODE=wholemodule`、診断を 1 行の形 `-diagnostic-style llvm`)で
全部が出た: 10 ファイル・35 行・15 関数。台帳の一覧は 10 ファイル・17 関数で、**エラーの関数はすべて台帳にあった**。台帳にだけある 2 関数
(`ViewerViewModel.persistState()`・`loadCurrentSpread(…)`)は、型を名指さず、エラーになったプロパティ(`readingState`)の属性を読む所で、
コンパイラはエラーの型の先を報告しない。索引はこれも属性の参照として持つので、台帳の方が広い。以上から、段 1〜11 の触る所は台帳(索引)から数える。

段ごとの触るファイルの全部(A2。テストのファイルは `qooViewerTests/` からのパス):

- 段 1(読書位置): App/QooViewerApp・Services/LibraryDataPruner・Services/LibraryImportExportService・ViewModels/BookRecordRelocator・
  ViewModels/BookSavedDataEraser・ViewModels/KnownBooks・ViewModels/LayoutStore・ViewModels/SmartLibraryCatalog・ViewModels/ViewerViewModel・
  Views/ContentView。テスト: BookExportViewModelTests・BookRecordRelocatorTests・ExternalMoveTests・FirstOpenDefaultsTests・LibraryBackupTests・
  LibraryCleanupTests・LibraryDataPrunerTests・NonBookFolderSweeperTests・PageKeyRelocationTests・ReadingStateReplacementTests・
  StackNestOpeningTests・StorePersistenceTests・Support/ViewerHarness・ViewerViewModelTests
- 段 2(ブックマーク): App/QooViewerApp・Services/Identity/ItemRecords・Services/LibraryImportExportService・ViewModels/AppState・
  ViewModels/BookExportViewModel・ViewModels/BookLayoutEditorViewModel・ViewModels/BookmarkStore・ViewModels/DataUndo/DataUndoSteps・
  ViewModels/ViewerViewModel・Views/BookmarkListView・Views/BulkRenameBookmarksSheet・Views/ContentView・Views/SidePanelView・
  Views/ThumbnailGridView・Views/ViewerView。テスト: BookLayoutEditorTests・BookRecordRelocatorTests・BookmarkKeyResolutionTests・
  DataUndoTests・Identity/ItemRecordsTests・MenuBarStateTests・PageKeyRelocationTests・StackNestOpeningTests・StorePersistenceTests・
  Support/InMemoryLibrary・Support/ViewerHarness・ViewerViewModelTests
- 段 3(レイアウト 3 表): App/QooViewerApp・Services/CollectionCoverExtractor・Services/FileBrowserThumbnails/FileBrowserThumbnailProvider・
  Services/Identity/ItemRecords・Services/LibraryImportExportService・ViewModels/BookExportViewModel・ViewModels/BookLayoutEditorViewModel・
  ViewModels/CoverOverrideController・ViewModels/LayoutStore・ViewModels/ViewerViewModel・Views/BookmarkListView・
  Views/BulkRenameBookmarksSheet・Views/Welcome/CollectionDetailView・Views/Welcome/CollectionGridView・
  Views/Welcome/Inspector/HomeInspectorPane・Views/Welcome/SmartLibrary/SmartLibraryPane。テスト: BookLayoutEditorTests・
  BookSourceFactsTests・Identity/ItemRecordsTests・LayoutStoreTests・LibraryImportTests・PageKeyRelocationTests・
  ReadingStateReplacementTests・ShelfCoverSeparationTests・SourceLayoutImportTests・StackNestOpeningTests・StorePersistenceTests・
  StoreSchemaGuardTests・Support/InMemoryLibrary・ViewerViewModelTests
- 段 4(メタデータ): App/QooViewerApp・Services/Identity/ItemRecords・Services/LibraryJSONSchema・Services/QooMeta/BookMetadataRecord・
  Services/QooMeta/MetadataDraftStore・ViewModels/BookExportViewModel・ViewModels/BookMetadataStore・ViewModels/BookTitleResolver・
  ViewModels/CbzExportViewModel・ViewModels/EpubExportViewModel・ViewModels/PDFExportViewModel・ViewModels/ViewerViewModel・
  Views/MetadataEditor/MetadataWorkspace・Views/Welcome/Inspector/HomeInspectorMetadataSection。テスト: AppStoresWiringTests・
  BookRecordRelocatorTests・ExportFormatViewModelTests・ExternalMoveTests・Identity/ItemRecordsTests・LibraryDataPrunerTests・
  LibraryImportTests・MetadataGeneratorTests・MetadataWorkspaceTests・StackNestOpeningTests・StorePersistenceTests
- 段 5a(コレクションのビュー 17): Views/ContentView・Views/SidePanelLibraryTreeSection・Views/Welcome/ の AddBooksPanel・BookCoverEditAreas・
  CollectionCoverThumbnail・CollectionDetailView・CollectionGridView・CollectionItemOpening・CollectionSettingsPopover・CollectionSidebar・
  CollectionTile・HomeBookTransfer・Inspector/HomeInspectorBookView・Inspector/HomeInspectorPane・LibrarySettingsPopover・WelcomeLibraryPane・WelcomeView
- 段 5b(コレクションのビュー以外 13): App/DebugControlPort・App/HomeMenuCommands・App/QooViewerApp・Services/CollectionAutoFolderScanner・
  Services/CollectionCoverExtractor・Services/FileBrowserThumbnails/FileBrowserThumbnailProvider・Services/Identity/ItemRecords・
  Services/LibraryImportExportService・ViewModels/AppState・ViewModels/CollectionStore・ViewModels/DataUndo/DataUndoSteps・
  ViewModels/HomeMenuDirectoryStore・ViewModels/SidePanelLibraryTreeModel。テスト(5a・5b 合わせて): BookRecordRelocatorTests・
  CollectionAutoFolderScanTests・CollectionCoverExtractorTests・CollectionStoreTests・DataUndoTests・FileBrowser/FileBrowserIntegrationTests・
  HangCrashAuditTests・HomeBookTransferTests・HomeMenuTests・Identity/ItemRecordsTests・LibraryFeatureToggleTests・LibraryImportTests・
  LibrarySearchTests・ShelfCoverSeparationTests・SidePanelLibraryTreeModelTests・StackNestOpeningTests・StorePersistenceTests・WelcomeDropHandlingTests
- 段 6(同定の記録): App/QooViewerApp・Services/Identity/ItemRecords。テスト: CollectionStoreTests・Identity/ItemRecordsTests・
  RecentFilesAndAccessTests・Support/TestItemRecords
- 段 8(SwiftData の記号、今の 29): App/AppStores・App/AppStoresDependencies・App/QooViewerApp・App/StoreSchemaGuard・Services/Identity/ItemRecords・
  Services/LibraryDataPruner・Services/LibraryImportExportService・ViewModels/ の BookMetadataStore・BookRecordRelocator・BookSavedDataEraser・
  BookmarkStore・CollectionStore・ExternalMoveSweeper・KnownBooks・LayoutStore・LibraryCleanupViewModel・NonBookFolderSweeper・
  SmartLibraryCatalog・ViewerViewModel、Views/ の BookExportFormatSettingsView・ContentView・LibraryCleanupWindow・LibraryExportWindow・
  LibraryImportWindow・MetadataEditor/MetadataEditorView・ResourceMonitorView・SecretFolderSettingsView・ShelfCoverImportWindow・ViewerView
- 段 9(設定の層、今の 34): App/ の AppStoresDependencies・QooViewerApp・StoreSchemaGuard、Models/ の AppLanguage・FinderAliasName、Services/ の
  AppUpdater・CollectionCoverExtractor・Identity/ItemRecords・LastUsedFolderMemory・LibraryImportExportService・NetworkVolumeReading・
  QooMeta/MetadataRulesStore・SettingsBackup、ViewModels/ の AppPreferences・AppearanceSettings・AutoRenameStore・BookmarkStore・
  FavoriteLocationStore・FileBrowserState・FolderAccessStore・FolderSettingBookmarks・KeyBindingStore・LastActiveBookStore・RecentFilesStore・
  SecretFolderStore・SmartLibraryStore・SmartLibraryViewState・WelcomeLibraryState、Views/ の ContentView・FileBrowser/FileBrowserListView・
  MetadataEditor/MetadataBookTable・ResourceMonitorView・Settings/SettingsNavigator・SettingsView・Welcome/SmartLibrary/SmartLibraryListView・WindowChrome
- 段 10(アプリの保存・キャッシュのファイルの持ち主 24): App/ の AppStores・DebugControlPort・QooViewerApp・StoreSchemaGuard、Services/ の
  ArchiveReading・BookDiskCaches・BookPageListCache・CollectionCoverSourceStore・CollectionCoverStore・CollectionTileImageStore・
  FileBrowserThumbnails/FileBrowserThumbnailDiskCache・FileOperations/ReplaceBackupJournal・QooMeta/MetadataDraftStore・QooMeta/MetadataRulesStore・
  ShelfCoverArchive・StagedFileSource・StorageUsageScanner・TemporaryCopyRegistry・TemporaryFileStore・ThumbnailDiskCache、ViewModels/ の
  MetadataCorpusStore・SmartLibraryCatalog、Views/ の MetadataRules/RulesEditorView・ResetDataSettingsView

## 段 1 の中身(行の窓口の骨組み + 読書位置)

### 窓口の公開の形(段 1 で作る分だけ)

段 1 で作るのは、読書位置が今使っている操作だけ。ほかの表が要る操作(変化の知らせ・合成の鍵・親子・札)は、その表の段で足す(使う所の無い口を
先に作らない ―― R7)。

```swift
// qooViewer/Services/Persistence/(窓口のフォルダ。ここの外は SwiftData の型を知らない)
struct RecordID: Hashable, Sendable          // 行の id。中身(SwiftData の PersistentIdentifier)は窓口の外に見せない
protocol RecordRow: Sendable                  // 値の型の約束。モデルとの写し替え(モデル → 値、値の差分 → モデル)は窓口の中の準拠で持つ
struct ReadingStateRow: RecordRow {           // BookReadingState の値の型。列はモデルと同じ
    var bookID: String; var lastPageIndex: Int; var lastPageKey: String?
    var displayModeRaw: String; var readingDirectionRaw: String; var scalingModeRaw: String   // 知らない値も落とさない(取り込みが生の値を写す)
    var updatedAt: Date; var recordedPageCount: Int?; var recordedSourceModificationDate: Date?
    var recordedSourceFileSize: Int64?; var isAtLastPage: Bool
    var displayMode: DisplayMode { get set }  // 今のモデルと同じ生の値の読み書き(知らない値は既定へ)
    var readingDirection: ReadingDirection { get set }; var scalingMode: ScalingMode { get set }
}

@MainActor final class Records {              // アプリに 1 つ(AppStores が作り、使う所へ渡す。テストは InMemoryLibrary の容れ物に 1 つ)
    init(modelContext: ModelContext)           // 段 1〜7 はメインのコンテキスト。段 8 で中を実行者に替える(外は変わらない)
    // 読む(写しから。同期)
    func rows<R: RecordRow>(_: R.Type, bookID: String) -> [(id: RecordID, row: R)]   // 本ごとに 1 行の表は 0〜1 行(重なりは更新日の新しい行 ―― I10)
    func all<R: RecordRow>(_: R.Type) -> [(id: RecordID, row: R)]                    // 重なった行も全部(書き出し・整理は今どおり全部を見る)
    func row<R: RecordRow>(_: R.Type, id: RecordID) -> R?                            // 消えた行は nil
    // 書く(写しとモデルをその場で直し、保存する。deferred は 0.4 秒まとめて ―― 今のページ送りの保存)
    @discardableResult func insert<R: RecordRow>(_ row: R, deferred: Bool = false) -> RecordID
    func update<R: RecordRow>(_: R.Type, id: RecordID, deferred: Bool = false, _ change: (inout R) -> Void)
                                               // 今の行に change を当て、変わった欄だけをモデルへ書く。消えた行には何もしない
    func delete(_ ids: [RecordID])
    func eraseBooks(_ bookIDs: Set<String>, in kinds: [any RecordRow.Type])
    func rekeyBooks(_ moves: [String: String], in kinds: [any RecordRow.Type])
                                               // 動かす組は BookRelocationPlan.moves(付け替えの後の姿)、本ごとに 1 行の表は移った先に
                                               // 行が無いときだけ、ページの鍵の列は PageKeyRelocation で書き換え、更新日は進めない(I11)
    func flush()                               // 0.4 秒待ちの保存を今すぐ(本を閉じるとき・テスト)
}
```

表ごとの性質(本の鍵の列・本ごとの行の数・ページの鍵の列)は、窓口の中の準拠(`ReadingStateRow` と `BookReadingState` を結ぶ所)で宣言する。
窓口の外のコードは `ReadingStateRow` と `Records` だけを見る。

**写し**: 表ごとに、最初に使われたときに全行を 1 度読む(読書位置は保持冊数の上限までの行数。今はビューアが本を開くたびに絞り込みか全行を
読み、スマートライブラリ・書き出し・知っている本も毎回全行を読んでいる)。以後の読みは写しから。書くと写しとモデルを一緒に直す。写しを
持つのは窓口だけなので、読書位置のモデルに窓口の外から触る所を 0 にすること(台帳で確かめる)が写しの正しさの条件。

**段 8 への目処(PLN-7)**: 窓口の外の形は変えない。写しの読み込みをメインの外へ移すと、最初の読みが読み込みの前に来うる。読書位置を最初に読む
のはビューアの初期化で、その前には必ず本の読み込み(`BookLoader.load` を FileIO の上で待つ)がある(A1: ContentView の本の受け渡し
`ViewerHandoff`)ので、その待ちの中で写しの用意を待てる。ほかの読み手(スマートライブラリ・書き出し・整理・知っている本)はどれも
もともと非同期の流れの中にある。試作で 1 万行を 0.16 秒で読めた(B: 提案 §6.6)。

### 使う所の置き換え(段 P の A2 の 10 ファイル・17 関数)

| 今 | 置き換え | 要件 |
|---|---|---|
| ViewerViewModel の初期化: 絞り込み → 無ければ全件 → 最初の行。差し替えなら行を消して作る。指紋を書く | `rows(bookID:)` の 1 行。差し替えは `delete` + `insert`。指紋は `update` | R2・R5(I10) |
| ViewerViewModel が `@Model` の行を握り、`persistState` で欄を書いて 0.4 秒後に保存。行が消されたら知らせ(`bookReadingStatesDidDelete`)を受けて書くのをやめる | 行の id を持ち、`update(id:deferred: true)` で変えた欄だけ書く。消えた行への `update` は何もしないので、知らせと `readingStateDiscarded` は要らなくなる | R2・R9(docs/06 の 9 を窓口が持つ) |
| `loadCurrentSpread` の「最後のページが写っているか」(保存した位置がこの画面のときだけ書く) | `update` の change の中で今の行の位置を見て書く(2 つのウインドウが同じ本を開いていても、今の行で判断する ―― 今と同じ) | R2 |
| `discardReadingState`(書き出し後の後始末)・`flushPendingSave` | `delete([id])`・`flush()` | R2 |
| シークレットウインドウ(どの容れ物にも入れない行) | 窓口を呼ばず、値の型を手元に持つだけ | R2 |
| LibraryDataPruner: 件数を数え、古い順に開いている本を飛ばして消す | `all` を更新日の順に並べて `delete`。決まり(上限・開いている本を外す)は今どおり機能側 | R2・R7 |
| BookRecordRelocator・AppState(開いたときの付け替え): 全件を読んで付け替え | `rekeyBooks(_:in: [ReadingStateRow.self])` | R2・R9 |
| BookSavedDataEraser: 全件から選んで消し、知らせを出す | `eraseBooks(_:in:)`。知らせは消す(上) | R2 |
| 保存データの書き出し・取り込み: 全件を読む・最初の行を書き替える・作る。途中で保存して取り直す | `all`・`rows(bookID:)`・`update`・`insert`。途中の取り直しは要らない(写しが今の値) | R2・R5(I10) |
| KnownBooks(2 関数)・BookRecordRelocator.knownBookIDs: 全件の bookID | `all` の bookID | R2 |
| LayoutStore.lastShownDisplaySettings・ContentView の「前の本の指紋」・SmartLibraryCatalog: 全件から最初の行(スマートライブラリは新しい行) | `rows(bookID:)`・`all`(スマートライブラリの選び方はそのまま。窓口と同じ規則) | R2・R5(I10) |
| QooViewerApp.modelTypes(スキーマの一覧) | 変えない(段 8 で窓口へ) | R2 |

**渡し方**: `Records` は `AppStores` が 1 つ作り、今 `modelContext` を受け取っている所のうち読書位置を使うものへ、引数を 1 つ足して渡す
(ViewerViewModel・LayoutStore・SmartLibraryCatalog・KnownBooks.Sources・BookSavedDataEraser・BookRecordRelocator・
LibraryImportExportService・AppState)。作る所: ContentView・ViewerView・AppStores・ExternalMoveSweeper・LibraryCleanupViewModel・
NonBookFolderSweeper・SecretFolderSettingsView・ShelfCoverImportWindow・LibraryImportWindow(A1: `git grep` の呼び出し元)。
段 8 で `modelContext` の引数が消えるので、段 1 で足す引数はそのまま残る(仮の渡し方ではない)。

### 触る所の全部(段 1)

- 新しいファイル: qooViewer/Services/Persistence/ の Records・RecordRow(RecordID を含む)・ReadingStateRow(準拠を含む)。
  テスト qooViewerTests/RecordsTests。
- 読書位置を使う 10 ファイル(段 P の一覧)と、Models/BookReadingState(知らせの名前と鍵の型を消す)。
- 渡すために触る 9 ファイル: App/AppStores・ViewModels/AppState・ViewModels/ExternalMoveSweeper・ViewModels/LibraryCleanupViewModel・
  ViewModels/NonBookFolderSweeper・Views/ViewerView・Views/SecretFolderSettingsView・Views/ShelfCoverImportWindow・Views/LibraryImportWindow
  (ContentView は上の 10 に含む)。
- 実装を始めてから見つけた 3 ファイル(2026-12-14 追加): Views/LibraryExportWindow(`BackupStores` を作る 2 か所目)・
  Views/LibraryCleanupWindow(`LibraryCleanupViewModel` を作る所。引数が 1 つ増えるので 1 段上の呼び出し元も変わる)・
  ViewModels/BookDataDeletion(「ここで消すと消した行へ書き込もうとする」の説明が窓口では成り立たなくなるのでコメントだけ)。
  漏れた理由: A1 の `git grep` は型を作る所を `BackupStores(` で引いたのに書き出し側を写し忘れた(手の漏れ)、
  引数の増える型の 1 段上の作る所を引かなかった(方法の漏れ)。残りは実装の後のビルドが数える。
- テスト: 段 P の 14 ファイルと、作る所を直す FeatureTogglePersistenceTests・StorePersistenceTests・MetadataGeneratorTests・
  SmartLibraryTagsTests・SmartLibraryTests・DiskCacheInjectionTests・LibraryFeatureToggleTests・MetadataEditorModelTests・
  Support/InMemoryLibrary・Support/AppStoresHarness(A1: `git grep` の呼び出し元。実装の後のビルドが残りを数える)。
- docs/06-persistence.md(規約 9 を「窓口が持つ」に、窓口の節を足す)、CLAUDE.md(「保存データの行は `Records` を通す」を 1 行)。
- 台帳の表(scripts/ledger/tables/)。新しい関数の行は CI の材料から作るので、ブランチを push して CI を走らせる(push はその時に伺う)。

### 数(段 1、前 → 後の見込み)

| 数 | 前 → 後 |
|---|---|
| Swift の行 | 窓口 +約 250、使う所 −約 100(全件の読み・絞り込みの回避の分岐・削除の知らせと守り)、テスト +約 200 |
| 型 | +4(Records・RecordID・RecordRow・ReadingStateRow)、−1(BookReadingStateDeletionNotification) |
| 状態 | +窓口の写し・保存待ち、ビューア −2(`readingStateDiscarded`・知らせの購読)+1(行の id) |
| 公開の口 | +窓口 8、−3(`BookRecordRelocator.relocateReadingStates`・削除の知らせの名前・`ViewerViewModel` の書くのをやめる口) |
| 決まり | +1(行は `Records` を通す)、−1(docs/06 の 9: 消した行に書かない守り) |

増えるのは窓口そのもので、段 2〜6 はこの骨組みに値の型を足すだけになる(段の一覧の数)。

### 確かめる項目(段 1)

- CI のテスト(新しい `RecordsTests`、ディスク上の使い捨てのストア `DisposableStore` で): 書く → 閉じる → 開き直す / 2 つの書き手が同じ行の
  別の欄を書く(両方残る)/ 重なった 2 行で更新日の新しい行が返る / 消した行への `update` は何もしない / `rekeyBooks` でページの鍵が
  書き換わり、移った先に行があれば動かさず、更新日が進まない / `eraseBooks` / 知らない生の値が読み書きで残る / `deferred` の書き込みが
  `flush` で保存される。公開の口 8 つはどれもこのテストから呼ぶ(PLN-15)。
- 既存のテスト: ReadingStateReplacementTests・ViewerViewModelTests・LibraryDataPrunerTests・LibraryBackupTests・BookRecordRelocatorTests・
  PageKeyRelocationTests・StorePersistenceTests・ExternalMoveTests・LibraryCleanupTests ほか段 P の 14 ファイル。シークレットウインドウで
  行が増えないこと(ViewerViewModelTests にあるものを使う。無ければ足す)。
- 台帳: `BookReadingState` への参照が窓口のフォルダ・モデルのファイル・`QooViewerApp.modelTypes` の外に 0。
- 実機: 無し(見た目は変わらない。読書位置の復元はテストで確かめる)。

### 壊し方の点検(段 1、PLN-19)

| 場面 | 今 | 段 1 の後 | 対処 |
|---|---|---|---|
| 同じ本の行が重なっている古い保存データ | 取得の順で最初の行 | 更新日の新しい行(I10、決定済み)。行は消さない | テスト |
| 新しい版や手で書いた JSON から取り込んだ、知らない生の値 | 生の値のまま残り、読むときに既定へ | 同じ(値の型が生の値を持つ) | テスト |
| 本を開いたまま、整理・削除・書き出し後の後始末が行を消す | 知らせを受けて書くのをやめる | 消えた行への `update` は何もしない。同じ本を別のウインドウで開き直して新しい行ができても、古いビューアの id は新しい行を指さない(今の「握っていた行」と同じ) | テスト |
| 同じ本を 2 つのウインドウで開く | 同じ行を共有し、変えた欄だけ書く | 同じ(欄の差分) | テスト |
| シークレットウインドウ・StackNest・シークレットフォルダの本 | 容れ物に入れない行 | 窓口を呼ばない | テスト |
| 0.4 秒の保存待ちのまま閉じる | `flushPendingSave` が保存 | 同じ経路で `flush` | テスト |
| 窓口の外から読書位置のモデルに触る所が残る(写しが古くなる) | ― | 台帳で 0 を確かめる(テストのコードは台帳の外なので、テストもすべて窓口を通す) | 台帳 |
| 取り込みの途中で譲る間にほかのウインドウが書く | 保存して取り直す | 写しが今の値なので取り直しは要らない | 既存の取り込みのテスト |
| 保存の失敗 | `try?` で黙る | 窓口の 1 か所でログに残す(I1。見える振る舞いは同じ) | ― |
| 読書位置の保存が、ほかのストアの保存していない変更も一緒に保存する(I14) | 共有のコンテキスト全体を保存 | 段 1〜7 は同じ(窓口の中もメインのコンテキスト)。段 8 で取引に分ける | 段 8 |

**メインの重さ(main-thread-cost-check-per-function)**: 段 1 の後のメインの仕事は、写しの最初の読み込み(全行 1 回。今は本を開くたびに読んで
いる)と、書くたびの欄の書き込み・保存(保存の回数は今と同じか少ない)。1 万件の表は段 1 には無い。

## 数(前 → 後)

段 L: Swift の行・型・状態・公開の口 0 → 0。スクリプト Python 約 1,100 行 → 約 1,150 行(C1 約 30、C3 約 20)。表 7 → 7(行の書き換えだけ)。
次に足す人が知る決まり 4 → 5(「永続化を包む記号は PREF か DB に判定する。C3 が落とす」)。

段 1〜11 の数(段 P、2026-12-14。A2 = コンパイラの索引。CI の実行 49117525938 の材料の occ.tsv・main.tsv から数えた。モデルのファイル自身は除く。
テストも索引に入っているので同じ数え方。行の数は書いてみるまで決まらないので、その段の合意の前に、その段の差分の見込みを足す):

| 段 | 触るアプリのファイル(A2) | 関数(A2) | テストのファイル(A2) | 型 | 公開の口 | 決まり |
|---|---|---|---|---|---|---|
| 1 | 10(うちビュー 1)+ 窓口の新しいファイル | 17 | 14 | +窓口の骨組み(`Records`・実行者・`RecordRow` などの約束・値の型 1・`RecordFilter`・`RecordChange`) | +窓口の口(提案 §6.2 の 8 つ)、−各所の直の fetch | +「保存データの行は `Records` を通す」、−docs/06 の規約 9(削除済みの行に書かない守り。窓口が持つ) |
| 2 | 15(ビュー 6) | 89 | 12 | +値の型 1 | BookmarkStore の公開の口は変えない | 0 |
| 3 | 16(ビュー 6) | 97 | 14 | +値の型 3 | LayoutStore の公開の口は変えない | 0 |
| 4 | 14(ビュー 2) | 45 | 11 | +値の型 1 | 変えない | 0 |
| 5a | 17(ビュー。5 の 30 のうち) | 5 の 284 のうちビューの分 | 5 の 18 のうち | +値の型 3(ストアが出す) | ビューへ渡す口を値の型に | 0 |
| 5b | 13(ビュー以外) | 5 の残り | 5 の残り | 0 | 変えない | 0 |
| 6 | 2(ItemRecords・QooViewerApp) | 18 | 4 | +値の型 1 | `ItemRecords` の口は変えない | −docs/06 の `#Predicate` の例外 |
| 7 | 段 1〜6 の後に残る表をまたぐ処理(BookRecordRelocator・BookSavedDataEraser・LibraryDataPruner・KnownBooks・LibraryImportExportService と 4 つのストアの付け替え) | 段 6 の後の台帳で数える(段 1〜6 で中身が窓口へ移り、残る関数が変わるため) | 同左 | −0 | −4 つのストアの付け替えの口 | −CLAUDE.md「A folder book's page keys…」の一覧(窓口の宣言になる) |
| 8 | SwiftData の記号を参照する 29(段 1〜7 の後は窓口と組み立ての所だけが残る見込み。残りを段 7 の後の台帳で数える) | 144 | 23 | 0 | 0 | −docs/06 の規約 1 の「mainContext」 |
| 9 | 設定の層の参照を持つ 34 | 279 | (段 9 の合意の前に数える) | +`Settings` | +鍵の型 | +「設定は `Settings` を通す」 |
| 10 | アプリの保存・キャッシュのファイルの持ち主 24(fs-owners の「アプリ:」の行) | (同左) | (同左) | +`Documents` | +文書の型 | +「コンテナのファイルは `Documents` を通す」 |
| 11 | RecentFilesStore・MetadataCorpusStore・機能 OFF の間に変わった本の一覧の持ち主の中と移行(使う側 RecentFilesStore 20・MetadataCorpusStore 6 は公開の口が変わらないので触らない) | — | 移行のテストを足す | +値の型 3、−3 つの自前の一覧 | −3 つの `relocate` | 0 |

段 7〜11 の「同左」「数える」は、前の段で中身が動くために今の数が当たらない所で、前の段を終えた時点の台帳(同じ手順)で数えて、その段の合意の前に書く。

増える型と決まり(窓口 3 つ・値の型 13 前後・「通す」の決まり 3)に対し、減るもの: ストアの写しの持ち方 5、付け替えの実装 9、保存の書き方 40 か所、
docs/06 の規約 3 つ、CLAUDE.md の一覧 1 つ。増える段(1・9・10)は窓口そのものを作る段で、提案 §6 の形に揃えたうえで、その段の合意の前に数で確かめる。

**コレクションの段を分ける(提案 §10 の 3 の答え)**: 分ける(5a・5b)。性能は理由にならない(試作で 1 万件の写しを読むのに 0.16 秒)。コレクションの
モデルを参照するファイルは 30・関数 284 で(A2)、ほかの表(ファイル 2〜16・関数 17〜97)より大きく、うち 17 ファイルがビュー。ビューが `@Model` を持つのをやめる変更(5a)は DB を触る所を
変えないので、5b と分けても「1 つの表を両方から触る期間」は生まれない。分ければ 1 段 = 1 つの既存の扱いの吸収(PLN-9)になり、それぞれを
A2 で洗い出しきれる大きさ(PLN-8)になる。

## 6 つの軸

提案 §9 のとおり。前より悪くなるのは単純性(型と窓口が増える)だけで、受け入れる理由は上の「数」のとおり、減る重複の方が多いこと。速度は
写しの読み込みが起動に乗る分が悪くなりうる。試作で 1 万件 0.16 秒・5 万件 0.82 秒(メインの外)と測った。写しは表ごとに最初に使われたときに読む
(提案 §6.2)ので、起動に乗るのはその時に使う表だけ。段 1 と段 8 で起動の時間を測り、悪くなるなら写しを読む時期を見直す(段 1・8 の確かめる項目)。

## 確かめ方の分け方

- CI(テストの口で): 段 L は台帳の道具だけなので CI の `Resource ledger` の手順と `check-all.sh`。段 1〜11 は上の表のテスト(使い捨てのストア・
  `InMemoryLibrary`・`AppStoresHarness`)と台帳。メインの隙間の測定も、試作と同じくテストの中で測る。
- 実機(GUI の見た目と操作だけ): 段 L は無し。段 1〜11 は見た目が変わらないことの確認だけで、その段の合意の前に、出る場所の一覧と手順・道具・
  所要時間をこの文書に書く(PLN-17・PLN-18)。

## 別の課題

- 作業の流れの関門(`qoo_flow.py`)に、同定の R2-F の計画の古い合意が残っていて、文書の書き換えのいくつか(`perl -pi`)を止めた。この計画の段 L の
  合意で置き換わる。
- 提案 §11 の Web 検索の「5〜10 件を全文で読む」(INV-28)が残っている。段 1 の窓口の形を決める前、段 P の中で読む。

### CI の失敗: 自動リネームの見張りが立つ前の移動を取りこぼす(2026-12-14、段 1 の外)

CI 49178002941(e3e6b665)の Debug で `AutoRenameServiceTests.missingTargetIsTurnedOffAndMoveIsSuggested` が 60 秒待って落ちた。
段 1 の変更とは関係しない(自動リネームは `Records` も読書位置も使わない。1 回目の CI・手元の全体テストでは通っていて、
`ci-flaky-runs.py --limit 300` にもこのテストの再実行の記録は無い)。

- 原因(コードから): `AutoRenameService.performAvailabilityPass` は、対象の状態(`availability`)を公開した**後**、最後の `updateWatcher()` で
  `Task { await watcher.watch(paths) }` を投げる。`FolderChangeWatcher.watch` はストリームを `FileIO`(qos .utility)の上で作り、
  起点を渡されないと `SinceNow` で張る。テストは `availability == .available` を見た直後にフォルダを移すので、ストリームが立つ前に
  移すと FSEvents の知らせは来ない。ほかに状態を読み直す契機(規則の変更・よく使う項目・マウント・権限)は起きないので、対象は
  永久に「使える」のままで、OFF にも提案にもならない。3 vCPU の CI で 8 テストが並ぶと `FileIO` の .utility が遅れ、この窓が開く。
- 製品の不具合でもある: 実際のアプリでも、状態を読んでから見張りが立つまでの間に対象フォルダを移すと、次の契機まで気付かない
  (応答しない共有が混ざると生成は約 30 秒かかる ―― `FolderChangeWatcher.watch` のコメント)。
- 既存の扱い: ファイルブラウザは同じ穴を 2026-09-19 の監査 L3 で塞いである ―― 読み始める**前**に `FSEventsGetCurrentEventId()` を控え、
  `watch(paths, startingAt:)` に渡す(`FileBrowserState` の監視)。`FolderChangeWatcher` は起点から後の履歴を再生し、それ以前は捨てる。
- 対策(新しい振る舞い・状態を足さず、既存の L3 の形をそのまま使う): `performAvailabilityPass` の最初(対象を読む前)に
  `FSEventsGetCurrentEventId()` を控え、`updateWatcher(startingAt:)` → `watcher.watch(paths, startingAt:)` へ渡す。2 本目以降の
  ストリーム(パスの入れ替え)は `FolderChangeWatcher` が止めた時点の ID を起点にするので変わらない。読み直しのパス以外から
  `updateWatcher()` を呼ぶ所(読み取り専用の切り替え)は起点無しのまま(その時点で状態を読んでいないので、取りこぼす窓が無い)。
- 触る所: `qooViewer/Services/AutoRename/AutoRenameService.swift` だけ。テストはこの失敗したテストがそのまま回帰テストになる。
- 確かめ方: 手元で負荷をかけてこのテストを繰り返し、直す前に落ちること・直した後に落ちないことを見る(落ちる再現が取れなければそう書く)。
  全体テスト・Release の警告ゼロ・`check-all.sh`、CI の Debug。
- 結果(2026-12-14、手元 Xcode 27): CPU に 20 本の負荷(`yes`)をかけて `-test-iterations 30 -run-tests-until-failure` で回すと、
  直す前は 1 回目で CI と同じ 3 件で落ち(60.6 秒)、直した後は 30 回とも通った。全体テスト 2440 件通過、Release(警告をエラー扱い)成功、
  `check-all.sh` 通過。CI の再実行(Debug)は直す前のコードのまま通っていて、負荷しだいで出る競合だったことと合う。
- 読み取り専用の切り替えで見張りを張る所(`readOnlyDidChange`)にも、その場で控えた ID を渡す。そこで予約した読み直しは控えた後に
  対象を読むので、同じく取りこぼさない。

## 自分での点検

- 新しい振る舞いを作っていないか: 段 L はアプリのコードに触れない。C1 は台帳の出力を増やすだけで判定の表の行を増やさない。C3 は今の閉じの検査の
  形(落とす・候補を出す)に 1 つ照らしを足すだけ。
- 段の一覧の各行に要件と確かめる項目がある(PLN-3・PLN-4)。見える振る舞いの 4 つは、どれも提案 §10 で依頼者が決めたもの。
- 費用: 段 L の判定は 73 行(C2 13・C4 60)。点検は作り終えて 1 回(補助の道具。process-cost-proportional-to-work)。

段 1(2026-12-14):

- 漏れ探し: 読書位置のモデルを使う所は、段 P の A2(索引。名前を変えたビルドとの突き合わせで、ビルドのエラーの関数がすべて入ることを確かめた)の
  10 ファイル・17 関数で、全部を「使う所の置き換え」の表の行にした。渡すために触る所は A1(呼び出し元の grep)なので、実装の後のビルドで
  漏れが無いことを確かめる(引数を足すので、漏れはビルドのエラーになる)。
- 新しい振る舞い・状態・まれな場面の分岐を足していないか: 窓口の口は読書位置が今使う操作だけ(8 つ)。見える変化は決定済みの I10 だけ。
  消えた行への書き込みを止める守りは、今の知らせと旗(2 か所)を、id で引いて無ければ何もしない 1 か所に替える(足すのではなく置き換え)。
- 機能の決まりを窓口へ入れていないか(R7): 保持冊数の整理の決まり(上限・開いている本を外す)、差し替えの判定、シークレットウインドウで書かない
  判断、表示の向きを変えたときの知らせ(`lastShownDisplaySettingsDidChange`)は機能側に残す。
- 前の段からの先送り: 段 8 での写しの読み込みの移し方は「段 8 への目処」に書いた。I14(保存の範囲)は段 8 で、段 1 では今と同じ。
- 計画の規約の照らし(PLN-1〜26): 目的(冒頭)・要件と確かめる項目の表・触る所の全部・数・壊し方の点検・CI と実機の分け方・6 つの軸(段 1 は
  速度が良くなり、単純性は窓口の分だけ増える ―― 「数」)を書いた。UI の変更は無い(PLN-18 は該当しない)。実機の検証は無い(PLN-17 は該当しない)。

段 1 の実装の点検(756529e2 と、その上の 1 コミット。2026-12-14):

- 漏れ: 引数を足した所はビルド(全体のコンパイル)で 0 件になるまで直した。範囲の外の 3 ファイルは見つけた時点で範囲へ足して合意を取り直した。
  アプリのコードで `BookReadingState` を fetch・作る・直すのは窓口のフォルダだけ(`git grep`)。テストは読みに fetch を使うものと、
  ストアの列そのものを確かめる 2 本(StorePersistenceTests・RecordsTests の「窓口が読む前にあった行」)だけが直に触る ―― 壊し方の表の
  「テストもすべて窓口を通す」はこの 2 本が例外。
- 計画からの違い: (1) `delete` に `deferred` を足した(本を開くときの差し替えの片付けを、以前と同じく続く保存にまとめるため。口の数は同じ)。
  (2) 行の型に `Equatable` を求め、変わらない `update` は保存しない(欄の差分を書く形のまま、無駄な保存を足さないため)。
  (3) 閉じた後のビューアの書き込みを一度止めたが、以前は行に残っていた(保存だけ断り、次の保存で書かれた)ので、以前どおり書く形に戻した
  (ViewerViewModelTests「端の指定で開くと…」が捕まえた。新しい振る舞いを足さない)。窓口は容れ物を生かしておくので、閉じた後の保存が
  解放された容れ物に当たることはない。
- 渡し忘れが黙って効かなくなる所: `AppState.records`(開いた本がアプリの外で移っていたときの付け替え)。以前もテストが無かったので、
  LibraryFeatureToggleTests の移った本を開くテストに読書位置を足し、渡さなければ落ちることを確かめた。画面の `\.records` は
  入れ忘れると落とす(`Records.required`)。
- メインの重さ: 本を開くたびの読書位置の取得(絞り込み、0 件なら全件)が、写しの最初の 1 回の全件読みに替わった。整理・数え上げ・
  書き出しは写しの全件(上限は保持冊数、最大 2,000)。取り込みは行ごとの保存をまとめた保存に替えた(以前は 200 件ごとの保存と取り直し)。
- テスト: 全件 2440 件が通った。`scripts/ci/check-all.sh` も通った。台帳の表は CI の材料から作る(push の後)。
- push した分: dafa2954(上の点検の記録と、移った本を開くテストの読書位置の確かめ)。この 2 コミットの差分を読み直し、上に書いたこと以外の
  変更が無いことを確かめた。
- push した分: e3e6b665。CI の Release(Xcode 26.6、-O)が総称の `Table` の合成された deinit でコンパイラごと落ちた(EarlyPerfInliner)ので、
  表の写しを型を消して持つ形に替えた(窓口の口と振る舞いは同じ)。手元の Release ビルド(警告をエラー扱い)と全件のテスト 2440 件が通った。
  手元は Xcode 27 だけなので、26.6 で落ちないことは CI で確かめる。(CI 49178002941 の Release は通った。)
- push した分: 5ea8f47f(自動リネームの見張りの起点、「別の課題」)。差分は `AutoRenameService.swift` の起点の受け渡しと計画の記録だけで
  あることを読み直して確かめた。確かめた結果は「別の課題」に書いた。CI 49185636358 は Debug・Release とも通り、macOS 27 は台帳の手順だけが
  (表が段 1 に追いついていないので)落ちた。
- 台帳の表: CI 49185636358 の材料(Xcode 27.1)から作った。足したのは、窓口の 4 ファイル(札 `B-records`、行の窓口の基盤)と、
  その宣言・関数、名前が変わった関数・宣言(引数の `modelContext` → `records`)。判定は前の行を引き継ぎ、本体が変わったものは読み直した:
  `lastShownDisplaySettings`(本の id での絞り込みが窓口へ移り、比べる → 渡すだけ)、`applyReadingStates`(自前の辞書が無くなり、
  鍵にする・同定の素材 → 同定の素材)、`exportReadingStates`(本の id で記録を引く。比べる・同定の素材 → 鍵にする・同定の素材)、
  `ViewerViewModel.init`(本の id の比較とページの鍵の集合。比べる → 比べる・鍵にする)。行の値の差分を取る比較は、パスの比較ではないので
  扱い方に数えない(`Records.update`)が、`ReadingStateRow.write` は本の id の文字列を比べるので「比べる」。差 0 になった。
  段 1 の確かめる項目「`BookReadingState` への参照が窓口のフォルダ・モデルのファイル・`QooViewerApp.modelTypes` の外に 0」は、
  台帳の occ.tsv で型の記号(`s:9qooViewer16BookReadingStateC`)の参照が `Models/BookReadingState.swift` の 181 件だけで、満たしている。
- push した分: f8d5b1e2(台帳の表)。手元の `build-ledger.sh` で差 0、`check-all.sh` 通過。CI 49188177742 は Debug・Release・macOS 27
  (台帳の手順を含む)の全部が通った。段 1 はここで終わり。
- push した分: 8cfbcad1・6b6af119。差分を読み直し、計画書の記録と引き継ぎだけでコードの変更が無いことを確かめた。

## 引き継ぎ(2026-12-14、セッションの切り替え)

**今の状態**
- ブランチ `db-commonization`(main から。PR はまだ作っていない)。段 L・P・1 が終わった。段 1 の最後のコード・台帳は f8d5b1e2 まで push
  済みで、CI 49188177742 が全部通った。その後の記録のコミット(8cfbcad1 とこの引き継ぎ)は push していない(push は利用者に伺う)。
- 段 1 で入ったもの: 行の窓口 `Records`(`qooViewer/Services/Persistence/`。`RecordRow`・`RecordID`・`ReadingStateRow`・`\.records`)。
  読書位置(`BookReadingState`)はすべて窓口を通る。形と決まりは「段 1 の中身」と docs/06「行の窓口」、CLAUDE.md の SwiftData の段落。
- 段 1 の外で直したもの: 自動リネームの見張りの起点(5ea8f47f。「別の課題」の CI の失敗)。

**次の手**
1. 段 2(ブックマーク。`BookmarkStore` とビューアの直の書き込み、I1・I4)。コードに触る前に、段 1 と同じく「段 2 の中身」(窓口に足す口・
   使う所の置き換え・触る所の全部・数・確かめる項目・壊し方の点検)をこの文書に書き、「## 合意する段」を段 2 に書き換えて利用者に示し、
   合意の言葉をもらってから `python3 ~/.claude/hooks/qoo_flow.py agree --plan docs/plans/db-commonization-plan-2026-12-14.md`。
   触る所は台帳(CI の材料から作った occ.tsv。`Bookmark` の型の記号の参照)から数える(段 P の手順)。
2. 段 2 では、段 1 で作った窓口の形(値の行・`rows`/`insert`/`update`/`delete`/`eraseBooks`/`rekeyBooks`/`flush`)が 2 つ目の表でも足りるかを
   確かめるのが目的。足りなければ口を足す前に形を見直す(CLAUDE.md「Commonizing parts always comes with an abstract window」)。

**作業の決まり(このブランチで踏んだもの)**
- 関門: コードの書き換えは「## 合意する段」の範囲の中だけ。`git add` と `git commit` は別の Bash で、未ステージのコードの変更があると
  commit を拒む。push は HEAD の短いハッシュを「## 自分での点検」に書いてから(作業ツリーの文書を読む)。
- このブランチへの push では CI が走らない。`gh workflow run build.yml --ref db-commonization` で走らせる。
- CI の Release は Xcode 26.6(-O)。総称のクラスの合成された deinit でコンパイラが落ちたことがある(e3e6b665)。手元は Xcode 27 だけなので、
  窓口に総称の型を足したら CI の Release で確かめる。
- 台帳の表は、CI の macOS 27 のジョブの artifact `resource-ledger` から作る:
  `gh run download <run> -n resource-ledger -D <scratchpad の空のフォルダ>` → `scripts/ledger/build-ledger.sh <そのフォルダ> <scratchpad の出力先>`。
  宣言(path-decls)を先に判定して走らせ直すと、関数の鍵(扱いの印が鍵に入る)が確定する。窓口のファイルの札は `B-records`。
- 負荷で出るテストの失敗の再現: `build-for-testing` の後、`yes > /dev/null` を 20 本走らせて `test-without-building -only-testing:'<対象>' -test-iterations 30
  -run-tests-until-failure`(全部を手前で走らせる。ダイアログの見張りは裏での実行を止める)。終わったら `pkill -x yes`。
- 使い捨ての作業ツリー `.claude/worktrees/db-a2`・`db-proto`(段 P と試作に使った)が残っている。消すのは利用者に伺ってから。

## 未決

なし
