# DB 操作の共通部品化 ―― 計画(2026-12-14)

目的: 各機能が保存の仕組み(SwiftData・UserDefaults・コンテナのファイル)を知らずに、値の型と共通の窓口だけで保存データを読み書きし、保存の I/O は
メインの外の 1 か所が順に行う形へ、見える振る舞いを変えずに移す。変えないもの: 画面の文言・ダイアログ・判定の基準・いつ何が走るか(下の
「## 見える振る舞い」の I9〜I15 を除く)。性能は悪くしない(「## 6 つの軸」)。

調べた結果と実装案は `docs/plans/db-commonization-proposal-2026-12-13.md`(以下「提案」)。この計画は提案の §8 の段を、合意して進める単位にしたもの。
合意は段ごとに取る。いま合意を求めるのは「## 合意する段」に書いた段だけで、次の段に進むときは、その段の触る所の全部と数をこの文書に書き足し、「## 合意する段」を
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

計画全体で利用者に見える変化は、依頼者が 2026-12-14 に決めた次の 4 つと、下の「まれな場面」の 1 つだけ(提案 §10)。

- I9(R5・R9): アプリの外で移した本を開いて移動が見つかったとき、コレクションの本の題は、ファイル名から作った題のときだけ新しい名前にする
  (今はいつも本の題で上書きし、利用者や読み込みが入れた題が消える)。
- I10(R5): 同じ本に 1 行のはずの表(読書位置・レイアウト・メタデータ)に行が重なっているとき、更新日の新しい行を採る
  (今は取得の順で最初の行で、起動ごとに変わりうる)。重なった行は消さない。レイアウトのページ単位の行(見開きの指定・画像の向き)で
  同じページに行が重なっているときも同じ(依頼者「よい」、会話 2026-12-14)。
- I11(R5・R9): どの経路の付け替えでも更新日を進めない。ブックマークとレイアウトの編集ウインドウの本の一覧で、開いたときに移動が見つかった本の
  日付が「今」に変わらなくなる。
- I13(R5・R10): 利用者が作ったデータ(スマートコレクション・よく使う場所・自動リネームの規則)の保存が読めなかったとき、読めなかった元の値の写しを
  残す。知らせ方は足さない。

I9〜I13 は提案 §10 で依頼者が「よい」と決めた(提案の §10 の各項)。

**まれな場面**(主な変化とは別):

- I15(R5・R9。まれな場面: 開かずに 2 つのパスでブックマークができたとき ―― 保存データの取り込みなど。依頼者「揃えて良い」(会話 2026-12-14)): 同じファイルのブックマークが過去の複数のパスに分かれて残っているとき、開いて移動が見つかったら、
  今は全部を今のパスへ集めるが、窓口の付け替えの規則(アプリの中で移した本と同じ)に揃え、1 つのパス(名前の順で最初)の分だけを動かす。
  残りは元のパスに残る(消えない)。

## 調べた結果

docs/plans/db-commonization-proposal-2026-12-13.md

## 合意する段

- 段: 4前 メタデータの I10・I11 だけを今の `BookMetadataStore` の上で入れる(「段 4前 の中身」。1 つのコミット)
- 範囲: qooViewer/ViewModels/BookMetadataStore.swift, qooViewerTests/*, docs/06-persistence.md, scripts/ledger/tables/*, docs/plans/db-commonization-plan-2026-12-14.md
- Bash: 許す

## 段の一覧

表ごとに、触る所を全部いっぺんに窓口へ移す。1 つの表を窓口と `mainContext` の両方から触る期間を作らない。全部の表を移し終えるまでは窓口の中も
メインの `mainContext` を使い、段 8 で実行者をメインの外へ移す(機能の側は変わらない)。移し終えたかは、段 L の台帳(C1)で「その表のモデルへの
参照が窓口のフォルダの外に 0」と機械で確かめる。

見える振る舞いの変化(「## 見える振る舞い」の I9〜I15)は共通化の段には入れず、変化ごとに別のコミット・PR にする(SPC-25)。
I10 の読書位置の分だけは、段 1 で共通化と同じコミットに入った(この決まりを作る前)。I9〜I13 は、その表を窓口へ移す段の**前**に、今のコード(ストア)の上で別のコミット・PR として入れる(下の「3 前」など)。
窓口は表ごとに 1 つの決まり(更新日の新しい行を採る・付け替えで更新日を進めない)を持つので、移す段の後に入れると、移す段の間だけ今の決まりを
窓口に足すことになる(暫定の実装 ―― PLN-7)。先に入れれば、移す段は見える振る舞いを変えない。I15 は逆に、2a が今の `BookmarkStore` の付け替えを
そのまま残せる(窓口の決まりを足さない)ので、2a の後の 2b で入れる。

| 段 | 吸収する既存の扱い | 要件 | 目的への寄与 | 確かめる項目 |
|---|---|---|---|---|
| L | 台帳の漏れ G1〜G6 の対策 C1〜C5 | R1 | 移す対象を台帳から引け、移し終えたことを機械で確かめられる | 下の「段 L の中身」の各行 |
| P | 「使う所の全部」を A2 にする。段 L の後の台帳(コンパイラの索引から作る occ.tsv。モデルの型・メンバー・SwiftData・設定の記号への参照を関数ごとに持つ)から、表ごと・段ごとの触る関数とファイルを数える。索引で足りるかは、使い捨ての作業ツリーで読書位置のモデル `BookReadingState` を外したビルドのエラーの位置と、台帳の一覧を 1 表だけ突き合わせて確かめる(全部の表を名前を変えてビルドする当初の手順は、同じ情報を索引が既に持つので、この 1 表の突き合わせに替える) | R1・R2 | 段 1〜11 の触る所の全部と数を推測でなく数えた値にする | 読書位置のビルドのエラーの位置の関数が、台帳の一覧にすべてある(台帳にだけあるものは理由を書く)。段 1〜11 の触る所と数がこの文書の「数」に入る |
| 1 | 行の窓口の骨組み(`Records`・値の型の約束・役割の宣言・取引・変化の知らせ)+ 読書位置(ストアが無く 10 ファイル・17 関数から直に ―― 段 P の A2。I3・I10・I12) | R2・R5・R7・R8・R9・R10 | 一番ばらばらな所から窓口を作り、骨組みを 1 つの表で端から端まで動かす | 読書位置の保存 → 閉じる → 開き直すテスト(`DisposableStore`)、2 つのビューアが同じ本の別の欄を書くテスト、重なった行で更新日の新しい行を採るテスト、台帳で `BookReadingState` への参照が窓口の外に 0 |
| 2a | ブックマーク(BookmarkStore とビューアの直の書き込み。I1・I4)。見える振る舞いは変えない | R2・R5 | 2 つ目の表で骨組みの形を確かめる | 既存の `BookmarkStore` のテスト、付け替えのテスト、台帳で `Bookmark` の参照が窓口の外に 0 |
| 2b | 開いたときのブックマークの付け替えを窓口の `rekeyBooks` に揃える(I15。別のコミット・PR) | R5・R9 | 付け替えの規則をブックマークでも窓口の 1 つにする | 付け替えのテスト(複数の元のパスで 1 つだけ動き、残りが消えない) |
| 3 前 | レイアウトの I10・I11 だけを今の `LayoutStore` の上で入れる(別のコミット・PR。I10 はページ単位の行の同じページの重なりにも当てる ―― 依頼者「よい」、会話 2026-12-14) | R5 | 3 の移す段で見える振る舞いを変えないため | 重なった行で更新日の新しい行を採るテスト、付け替えで更新日が進まないテスト |
| 3 | レイアウト(3 つの表)。見える振る舞いは変えない(3a 窓口の宣言の形、3b 移し替え ―― 「段 3 の中身」) | R2・R5・R9 | 本とページの組で 1 行の宣言・行がページの鍵を書き換える形・表のまとまりでの付け替えを入れる | 既存のレイアウトと読み込みのテスト、3 前のテスト、台帳 |
| 4 前 | メタデータの I10・I11 だけを今のストアの上で入れる(別のコミット・PR) | R5 | 4 の移す段で見える振る舞いを変えないため | 重なった行で更新日の新しい行を採るテスト、付け替えで更新日が進まないテスト |
| 4 | メタデータ(置き換えてよい行)。見える振る舞いは変えない | R2・R5・R9 | 置き換えてよい行の宣言を入れる | 既存の `MetadataGenerator` のテスト、読みだけの行の付け替えのテスト、4 前のテスト、台帳 |
| 5a | コレクションのビューが持つ `@Model` を、CollectionStore が出す値の型に替える(DB を触る所は変えない) | R10 | ビューが DB の型を知らない形にし、5b を店の中だけの変更にする | 既存のコレクションのテスト、台帳で `Views/` の下のコレクションのモデルへの参照が 0 |
| 5 前 | I9 だけを今の `CollectionStore` の上で入れる(別のコミット・PR) | R5・R9 | 5b で見える振る舞いを変えないため | 付け替えで題がファイル名由来のときだけ変わるテスト |
| 5b | コレクション(3 つの表、親子と連鎖の削除)。見える振る舞いは変えない | R2・R5・R9 | 親の id・ファイル名から決まる列の宣言を入れる | 既存のテスト(5 前のテストを含む)、台帳 |
| 6 | 同定の記録(ItemRecords。I2・I14) | R3 | 同定の記録も同じ窓口を通す | 既存の同定のテスト、`#Predicate` を使わない引き方で 0 件を返さないテスト、台帳 |
| 7 前 | 表をまたぐ付け替え(BookRecordRelocator)の I11 だけを今のコードの上で入れる(別のコミット・PR) | R5・R9 | 7 で見える振る舞いを変えないため | 付け替えで更新日が進まないテスト |
| 7 | 表をまたぐ処理を `rekeyBooks`・`eraseBooks` へ(BookRecordRelocator・BookSavedDataEraser・LibraryDataPruner・KnownBooks・取り込み。I1・I4・I5・I6) | R2・R5・R9 | 付け替え・消去の規則を 1 か所にする | 既存の付け替え・消去・取り込みのテスト、台帳で 4 つのストアの自前の付け替えの関数が無いこと |
| 8 | 実行者をメインの外へ(`mainContext`・`@Environment(\.modelContext)`・`.modelContainer` を消す) | R4・R8 | DB の I/O をメインから外す | 試作と同じ測り方(5 万行の読み込み中のメインの最大の隙間)をテストに、2 つの書き手の並行のテスト、台帳で SwiftData の記号への参照が窓口の外に 0 |
| 9 | 設定の窓口(30 ファイル。保存データの書き出しの `SettingsBackup` を含む) | R2・R10 | UserDefaults を窓口の中に閉じる | 既存の設定・書き出しのテスト、台帳で PREF の層の参照が窓口の外に 0(NSTableView の列の保存は受け入れた例外として表に書く) |
| 10 前 | I13 だけを今の文書の読み込みの上で入れる(別のコミット・PR) | R5 | 10 で見える振る舞いを変えないため | 読めない文書の写しが残るテスト |
| 10 | 文書の窓口(I8)。見える振る舞いは変えない | R2・R4・R5・R10 | コンテナのファイルを窓口の中に閉じ、FileIO に揃える | 10 前のテスト、台帳でコンテナの持ち主が窓口だけ |
| 11 | 構成の見直し S1〜S3(履歴・OFF の間に変わった本・corpus.json を行へ) | R6 | 自前の付け替えをさらに 3 つ消す | 起動時の移行のテスト(古い鍵を残す)、付け替えのテスト |

段 P は、作業ツリーでのビルドだけでアプリのコードを変えない。段 1 からはアプリのコードを変えるので、その段の合意の前に、提案 §6 の形・この計画の
壊し方の点検(PLN-19)・自分での点検を、その段について書いて点検する。

## 段 L の中身

開発者には、段 L で次が変わる: `@Model` の型の属性を読み書きする関数が台帳の DB の操作に出る。SwiftUI・AppKit・Sparkle が包む永続化
(`@AppStorage`・`modelContext`・`autosaveName` など)の記号を DB・設定以外の層に判定すると台帳の検査が落ちる。DB の記号の操作が読む・書く・
消す・保存・構成に分かれる(R1)。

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
| 同じ本の行が重なっている古い保存データ | 取得の順で最初の行 | 更新日の新しい行(I10。提案 §10 で依頼者「よい」)。行は消さない | テスト |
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

## 段 2 の中身(ブックマーク)

目的への寄与: 2 つ目の表(本ごとに何行も持つ表)で、段 1 の窓口の形が足りるかを確かめ、ブックマークの写しを 2 つ(BookmarkStore の
`cachedBookmarksByBookID` と、ビューアが本を開くたびに取る全件)から窓口の 1 つにする。

### 触る所(A2。CI 49188177742 の材料の索引から数えた。2026-12-14)

`Bookmark` の型とメンバーの記号(`s:9qooViewer8BookmarkC…`)を参照する所(モデルのファイル自身を除く):

- アプリ 15 ファイル・101 か所(関数 72・プロパティ 29): BookmarkStore 23、BookmarkListView 14、SidePanelView 12、ContentView 10、
  ViewerViewModel 10、BulkRenameBookmarksSheet 9、ViewerView 5、DataUndoSteps 5、AppState 5、LibraryImportExportService 2、QooViewerApp 2、
  ThumbnailGridView 1、BookLayoutEditorViewModel 1、BookExportViewModel 1、Identity/ItemRecords 1。
- テスト 12 ファイル(段 P の一覧と同じ): BookmarkKeyResolutionTests・ViewerViewModelTests・DataUndoTests・BookRecordRelocatorTests・
  MenuBarStateTests・BookLayoutEditorTests・Support/ViewerHarness・Support/InMemoryLibrary・StorePersistenceTests・StackNestOpeningTests・
  PageKeyRelocationTests・Identity/ItemRecordsTests。
- ファイルの一覧は段 P と同じ。段 P の「関数 89」は今の材料では出なかった(段 1 でビューアなどの関数が変わったためか、数え方の違いかは
  確かめていない)。段 2 は今の材料の 101 を使う(「前の段を終えた時点の台帳で数える」)。

### 窓口に足すもの(2 つだけ)

沿う原則: 共通化は既存の扱いの吸収で、口や決まりを増やさない(CLAUDE.md「Commonizing parts always comes with an abstract window」、メモリ
commonization-rules)/ 使う所の無い口を先に作らない(R7、goal-means-inversion)/ まれな場面のための分岐を足さない(design-for-realistic-use-not-rare-cases)。

1. **表の宣言「本ごとに 1 行か」**(`RecordRow` の `static var holdsOneRowPerBook: Bool`。読書位置は true、ブックマークは false)。
   `rows(bookID:)` は true の表では今どおり更新日の新しい 1 行を返し、false の表ではその本の行を全部(読み込み・作った順で)返す。
   付け替え(`rekeyBooks`)・消去(`eraseBooks`)は今の実装のまま両方に効く(移った先に行がある本は動かさない ―― `BookRelocationPlan.moves`。
   今の `BookmarkStore.applyBookRelocation` と同じ規則)。提案 §6.2 の役割の表の「1 冊あたりの行の数」。要件: R2・R9(行の選び方を窓口に)。
2. **値の型 `BookmarkRow`**(Services/Persistence/BookmarkRow.swift)。列: `id: UUID`(ブックマーク自身の id。取り消しで同じ値で作り直す ――
   今の `Bookmark.id`)・`bookID`・`pageIndex`・`pageKey`・`name`・`createdAt`・`updatedAt`・`isEpubDerived`。ページの鍵の列は `\.pageKey`。
   2026-12-13 から読み書きしない旧列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)は出さない(差分の書き込みは
   出さない列に触れないので、残っている値はそのまま)。`Identifiable`(id は `id`)。要件: R2・R10(機能に `@Model` を見せない)。

足さないもの: まとめ書きの口。何行も足す・直す所(取り込みの `addBookmarks`・一括リネーム・取り消しの書き戻し・開いたときの番号の振り直し)は、
段 1 の `deferred: true` で積んで最後に `flush()` を呼べば保存が 1 回になる(今の「本 1 冊につき保存 1 回」と同じ)。変化の知らせも足さない:
`.bookmarksDidChange` は UI のための機能側の知らせとして今のまま残す(I5・R7)。

### 使う所の置き換え

| 今 | 置き換え | 要件 |
|---|---|---|
| BookmarkStore が全件を取って `[bookID: [Bookmark]]` の写しを持ち、自分の書き込みは差分で、ほかの書き手(ビューア)の書き込みは知らせを受けて全件を取り直す | 写しを持たない。読みは `records.rows(BookmarkRow.self, bookID:)`・`all`。知らせを受けたときは左ペインの一覧(`groups`)を組み直すだけ | R2・R5(I4) |
| ビューアが本を開くたびに全件を取り、自分の本の行を選ぶ。番号の振り直し(`resolveKeys(persists:)`)は `@Model` の行を書き換えて保存 | `rows(bookID:)`。`BookmarkStore.resolveKeys` は名前と `persists:` をそのまま残し(CLAUDE.md・docs/07・規約 COD-57 が「`resolveKeys(persists: true)` で振り直す」と書いている)、窓口の行(id と値の組)を受け、`persists: true` なら書き換えた行を窓口の `update(deferred: true)` で書く。呼ぶ側は続けて `flush()`。計算はこれまでどおり 1 か所 | R2 |
| ビューアの「中身が差し替わった本」の後始末: 今の中身に鍵の無い行を `modelContext.delete` | `delete(ids, deferred: true)`(読書位置の差し替えと同じ取引) | R2 |
| ビューアの追加(`addBookmark(atIndex:)`)・目次/アウトライン/ComicInfo の取り込み(`importAutoTOCEntries`): `Bookmark` を作って insert・保存 | `insert(BookmarkRow)`(取り込みは `deferred: true` で積んで `flush()`) | R2 |
| シークレットウインドウの取り込み分(`ephemeralBookmarks: [Bookmark]`、どの容れ物にも入れない行)と、表示用に番号を直した写し(`Bookmark` を作り直して id・日付を写す) | `[BookmarkRow]` の値。番号を直した写しは値の書き換えだけになる | R2 |
| BookmarkStore の追加・まとめ追加・リネーム・まとめリネーム・削除・本ごとの全削除・取り消しの削除と書き戻し | `insert`・`update`・`delete`(すべての本の一括削除 `deleteAllBookmarks()` は呼び出し元が無いので消す。壊し方の点検)。リネームは今どおり保存の時点で id(UUID)から行を引き直す(BE-10) | R2 |
| `reconcileBookIDIfMoved`(開いたときに見つけた移動): 候補のパスの行を**全部**今のパスへ書き換え、ページの鍵も書き換え | 2a: 今の規則のまま、候補のパスの行を全部 `update(deferred: true)` で今のパスへ(ページの鍵の書き換えも今の `PageKeyRelocation` のまま)→ `flush()`。2b(別のコミット・PR): 行のある候補のパスを選び、`rekeyBooks([元: 今], in: [BookmarkRow.self])` に替え、店の中の書き換えを消す(I15) | R2・R5・R9 |
| `applyBookRelocation`(アプリの中の移動)・`repairStalePageKeys` | `rekeyBooks(plan.bookIDs, in: [BookmarkRow.self])`・`update` | R2・R9 |
| `Bookmark.Snapshot`(取り消しの控え。列は `BookmarkRow` と同じ)と `relocated(to:)` | `BookmarkRow` そのものを控えにする(`relocated(to:)` は `BookmarkRow` へ移す)。型が 1 つ減る | R2 |
| ビュー・AppState・書き出し・編集ウインドウが `Bookmark`(`@Model`)を受け渡す(`[Bookmark]`・`(Bookmark) -> Void`・`Binding<Bookmark?>`) | 型の名前を `BookmarkRow` に替える(メンバーの名前は同じ) | R10 |
| 機能が持つブックマークの id(`Bookmark.id` の UUID)から窓口の行を引く(名前の変更・削除・取り消しの控え) | 本の鍵が分かる所(`delete(ids:bookIDs:)`・本ごとの操作)は `rows(bookID:)` の中を UUID で探す。本の鍵の分からない `rename(bookmarkID:)` は `all` を UUID で探す(今もストアの全件から UUID で探す ―― シートが持つ値の本の鍵は、開いている間の移動で古くなりうるので本の鍵で絞らない)。メインで 1 万行を 1 回なめるだけで、利用者の操作 1 回に 1 度 | R2 |
| `knownBookIDs`(同定の記録の整理で、ブックマークのある本の集合 ―― AppStores.swift:589) | `all` の本の鍵の集合 | R2 |
| BookmarkStore の `records`(同定の記録 `ItemRecords` を返す) | `itemRecords` へ名前を替える(段 1 の窓口 `Records` と同じ名前で別の物を指さないため。使う所は LibraryImportExportService の 4 か所) | R10(窓口の名前を 1 つの物に) |
| BookmarkStore の作り方 `init(modelContext:)` | `init(records:modelContext:)`(`modelContext` は同定の記録のため段 6 まで残る)。作る所は AppStores と InMemoryLibrary | R2 |
| QooViewerApp.modelTypes・ItemRecords.migrateIfNeeded(旧列から記録を作る移行。読むだけ) | 変えない。前者は段 8、後者は同定の記録を移す段 6 で窓口へ。目処(A2: 索引で `Bookmark` を参照するのは `QooViewerApp.modelTypes` の型の一覧(QooViewerApp.swift:155)と `ItemRecords.migrateIfNeeded` の読み 1 か所(ItemRecords.swift:274)だけ。段 6 で `ItemRecords` を窓口へ移すと、この読みも窓口の中に入る。段 8 の実行者が 10 のモデルを扱う形は試作で確かめた(B: 提案 §6.6)) | R3・R4(その段で) |

**ビューの更新**: 今は行が `@Model` なので、ビューは行の欄の変化を SwiftUI の観察で受けていた。値にすると、一覧の元(`BookmarkStore.groups`・
`ViewerViewModel.bookmarks`・`AppState.currentBookmarks`)が出し直されたときだけ変わる。どの書き込みの後も出し直していることを、書く所ごとに
確かめる(「壊し方の点検」の 1 行目)。

### 触る所の全部(段 2)

- 新しいファイル: Services/Persistence/BookmarkRow.swift。テストは RecordsTests に足す。
- 窓口: Services/Persistence/RecordRow.swift(宣言)・Records.swift(`rows` の分岐)・ReadingStateRow.swift(宣言を true で足す)。
- `Bookmark` を参照する 15 ファイル(上の一覧)と Models/Bookmark.swift(`Snapshot` を消す)。
- 作り方・名前の変更で触る: App/AppStores(BookmarkStore を作る所)。
- 呼び出しの形だけが変わりうる所(ビルドで確かめる): ViewModels/ の LibraryCleanupViewModel・KnownBooks・BookDataDeletion・BookSavedDataEraser・
  LayoutStore・BookRecordRelocator(BookmarkStore の口を呼ぶ所。口の名前と引数は変えないので、変わらない見込み)。
- テスト: 上の 12 ファイルと、`BookmarkStore(` を作る Support/InMemoryLibrary(上に含む)。テストもすべて窓口を通す(段 1 と同じ)。
  ItemRecordsTests の移行のテストは、旧列を持つ行をモデルで作る(段 6 まで)。
- docs/06-persistence.md(行の窓口の節にブックマークと「本ごとに 1 行か」の宣言)、CLAUDE.md(SwiftData の段落の「so far reading states only」)。
- 台帳の表(scripts/ledger/tables/)。CI の材料から作る。

### 数(段 2、前 → 後の見込み)

| 数 | 前 → 後 |
|---|---|
| Swift の行 | 窓口 +約 80(値の型と準拠 約 70、宣言と分岐 約 10)、BookmarkStore −約 80(写しと差分の直し・取り直し)、ビューア −約 30(全件の取得・写しの作り直し)、Models/Bookmark −約 40(`Snapshot`)、テスト +約 80 |
| 型 | +1(`BookmarkRow`)、−1(`Bookmark.Snapshot`) |
| 状態 | BookmarkStore −1(`cachedBookmarksByBookID`)、ビューア 0(`ephemeralBookmarks` は値の配列に) |
| 公開の口 | 窓口 +0(宣言 1 つ)。BookmarkStore の口の名前は変えない(引数・戻り値の型が `BookmarkRow` に)、`records` → `itemRecords`、`reload()` は組み直しだけに |
| 決まり | 0(「行は `Records` を通す」に表が 1 つ加わるだけ) |

### 確かめる項目(段 2)

- CI のテスト(`RecordsTests` に足す。`DisposableStore` で): ブックマークの行を書く → 閉じる → 開き直す / 本ごとに何行もある表で `rows(bookID:)` が
  全部を返す / `rekeyBooks` でブックマークのページの鍵が書き換わり、移った先に行のある本は動かず、更新日が進まない / `deferred` で積んだ
  何行もの追加が `flush` で 1 回に保存される / 出さない旧列(`bookmarkData` など)が `update` の後も残る / 1 万行の写しの最初の読み込みの
  時間(メインで何 ms か)/ 知らせを出さなかった 3 つの書き込みの後に一覧が出し直される。
- 既存のテスト: BookmarkKeyResolutionTests・DataUndoTests(取り消しで同じ id の行が戻る)・BookRecordRelocatorTests・PageKeyRelocationTests・
  ViewerViewModelTests・BookLayoutEditorTests・LibraryImportTests・LibraryBackupTests・StackNestOpeningTests・MenuBarStateTests ほか上の 12 ファイル。
  シークレットウインドウで行が増えないこと(ViewerViewModelTests にあるものを使う。無ければ足す)。
- 台帳: `Bookmark` の参照が、窓口のフォルダ・Models/Bookmark.swift・`QooViewerApp.modelTypes`・`ItemRecords.migrateIfNeeded` の外に 0。
- 実機: 無し(見た目は変わらない。ビューの更新はテストで一覧の出し直しを確かめる)。

### 壊し方の点検(段 2、PLN-19)

| 場面 | 今 | 段 2 の後 | 対処 |
|---|---|---|---|
| 書いた後のビューの表示(名前・番号) | 行を観察して変わる | 一覧の出し直しで変わる。BookmarkStore の書き込みはどれも `groups` を出し直す(今の `rebuildGroups` は値が同じでも代入する)、ビューアは知らせで `bookmarks` を読み直す | 書く口ごとに出し直しを確かめるテスト |
| リネームのシートが開いている間に、別のウインドウでそのブックマークを消す・取り消しで戻す | id で引き直す(BE-10) | 同じ(値は控えで、id で引き直す) | 既存のテスト |
| 消した行を読んで落ちる(SwiftData の消した行) | 守りのコメントで避けている | 値なので起きない | ― |
| 同じ本を 2 つのウインドウで開く・編集ウインドウと並べる | 同じ `@Model` を共有し、知らせで読み直す | 同じ写しを読み、知らせで読み直す | 既存のテスト |
| シークレットウインドウ・StackNest・シークレットフォルダの本 | どの容れ物にも入れない行 | 窓口を呼ばない値 | テスト |
| `BookmarkStore.deleteAllBookmarks()`(全部の本の一括削除) | 呼び出し元が無い(`git grep` でアプリ・テストとも 0。A1。環境設定のリセットはストアのファイルを消す ―― ResetDataSettingsView) | 使われていないので消す。ビューアの知らせの受け口(ViewerViewModel.swift:1008-1013)のコメントがこれを「本を問わず読み直す知らせ」の例に挙げているので、例を付け替えの知らせ(`"bookID"` の無い知らせ。BookmarkStore.swift:405-408)に直す。受け口の振る舞いは変えない | ― |
| 取り込みで何百件も足す | 本 1 冊につき保存 1 回 | 同じ(`deferred` で積んで `flush`) | 既存の取り込みのテスト |
| 保存の失敗 | `try?` で黙る(BookmarkStore 13 か所・ビューア) | 窓口の 1 か所でログ(I1。見え方は同じ) | ― |
| 本がリンクの先・外付け・ネットワークのボリューム・ゴミ箱の中にある | ブックマークは本のパス(`bookID`)で引き、付け替えるかは `BookRelocationPlan`・同定の記録・ゴミ箱の判定(AppState の開いたときの追従)が決める | 同じ。窓口はファイルに触れず、付け替えの組は今と同じ所が作る | 既存の付け替えのテスト |
| 古い版のアプリで同じ保存データを開く | ― | スキーマを変えない(`Bookmark` の列はそのまま、旧列も残す)ので、古い版でもそのまま読める | `StoreSchemaGuardTests`(世代を足さない) |

**別のエージェントの壊し方の探し(PLN-19、2026-12-14)**: 計画の節とコードを渡し、6 つの観点(値にした後の画面の古さ・インスタンスの同一性・
窓口を通らない書き込み・保存の時期・保存済みのデータ・書かない文脈と複数のウインドウ)で探させた。壊れる場面は無く、変わる所と実装の条件が
次のとおり出た。どれも根拠を開いて確かめた(A1)。

| 見つかったこと | 根拠 | 対処(段 2a の実装の条件) |
|---|---|---|
| 知らせを出さない書き込みが 3 つある。今は `@Model` の観察で編集ウインドウや別のウインドウの表示が変わるが、値にすると次の描き直しまで古いまま | `BookmarkStore.repairStalePageKeys`(BookmarkStore.swift:367-378。「通知は出さない」のコメント)、ビューアの `resolveKeys(persists: true)` の後の保存 2 か所(本を開くとき ViewerViewModel.swift:580-586、読み直すとき `reloadBookmarks` の ViewerViewModel.swift:2090-2094 ―― 3 つ目は自分での点検で見つけた) | 書き換えた行があれば `.bookmarksDidChange` を出す(store は `rebuildGroups` も)。今の表示を保つための知らせで、見える振る舞いは変えない。ビューアの振り直しの知らせには `BookmarkStore.renumberedOnlyUserInfoKey` を付け、ほかのビューアは読み飛ばす(実装中に見つけた: 並びの違う 2 つのビューア ―― ページ順の設定を変える前と後に開いた同じ本 ―― が互いの知らせで読み直すと、振り直しを書き合って知らせが止まらない。ビューアの番号は自分の並びと鍵から求めるので、ほかのビューアの振り直しを読む要は無い。編集ウインドウの一覧は読み直す) |
| 名前の変更・一括リネーム・削除の控えが、渡された値(シート・サイドパネルが持つ古い値のことがある)をそのまま使うと、別のウインドウでの変更を古い値で書き戻す・控える | `rename(_:to:)`・`renameBookmarks`(BookmarkStore.swift:640-682)、サイドパネルの削除は `appState.currentBookmarks` の値を渡す(ContentView.swift:1771-1773。メニューを開いている間は保留されうる ―― AppState.swift:550-559) | 書く・消す・控える前に、id(UUID)から今の行を窓口で引き直す。消えた行は飛ばす(今の `rename(bookmarkID:)` と同じ形) |
| 取り消しで同じ id の行を作り直すには、作る行が id・作成日・更新日まで持つ必要がある | `Bookmark.Snapshot.makeBookmark`(Bookmark.swift:164-173)、`Bookmark.init` は id と日付を新しく作る | `BookmarkRow.write(to:changedFrom: nil)` が全部の列を書く(テストで ⌘Z の後の id を確かめる ―― DataUndoTests) |
| 同定の記録の登録を `flush()` の後に置くと、記録が次の保存まで残る | `ItemRecords.register` は保存せず呼んだ側の保存に乗る(BookmarkStore.swift:557-561) | 登録は今どおり行の追加の前(同じ保存に乗る) |
| `rekeyBooks` は戻り値が無いので、今の付け替えの知らせ(動いた本の集合)と左ペインの組み直しが無くなりうる | `applyBookRelocation` の知らせ(BookmarkStore.swift:403-408) | store が `plan.moves(present:)` で動く組を求めてから `rekeyBooks` を呼び、今と同じ知らせと `rebuildGroups` を出す |
| メニューバーのメニューを開いている間に名前が変わると、サイドパネルへ届くのが閉じた後になる(今は観察で即時) | `updateCurrentBookmarks` の保留(AppState.swift:550-559) | 起きない(見える振る舞いは変わらない): 名前を変えるのは利用者の操作だけ(呼び出し元は BookmarkListView.swift:874 と BulkRenameBookmarksSheet.swift:514。A1)。メニューを開いている間、アプリはメニューの事象しか処理せず、ほかのウインドウへの入力は届かない(C: Apple の cocoa-dev「Continue application processing with mouse down on a menu」2015-09、https://lists.apple.com/archives/cocoa-dev/2015/Sep/msg00494.html ・RunLoop.Mode.eventTracking の説明) |
| テストが `Bookmark` を直に作る・取る | BookmarkKeyResolutionTests.swift:19(`resolveKeys` に渡す行)、ViewerHarness.swift:138、StackNestOpeningTests.swift:219、ViewerViewModelTests.swift:225・460・465、MenuBarStateTests.swift:15・54 | 窓口を通すように直す(ItemRecordsTests の移行のテストは段 6 までモデルで作る) |

**まれな場面**(段 2b だけ):

| 場面 | 今 | 段 2b の後 | 判定の根拠(合わせた前例) | 見せ方 | 取り消し | 確かめ方 |
|---|---|---|---|---|---|---|
| 候補の複数の過去のパスに同じ本のブックマークが分かれている | 開いたときに全部を今のパスへ集める(BookmarkStore.swift の `reconcileBookIDIfMoved`) | 1 つのパス(名前の順で最初)の分だけ動き、残りは元のパスに残る(消えない)(I15、決定済み) | アプリの中の移動の付け替えの規則 `BookRelocationPlan.moves(present:)`(qooViewer/Services/BookRelocation.swift:48-54。同じ行き先へ 2 つ来たら古いパスの名前順で先のほうだけ) | 今と同じ(付け替えは何も表示しない) | 今と同じ(付け替えは取り消しの対象でない) | テスト |

**必ず動く場面**(段 2 の後も今と同じに動く): ビューアでの追加・ジャンプ・次/前のブックマーク / サイドパネル・サムネイルの一覧・メニューの
ブックマーク一覧 / 「ブックマーク・レイアウトの編集」ウインドウの一覧・追加・リネーム・削除・本ごとの全削除・一括リネーム / 削除の取り消しとやり直し /
EPUB の目次・PDF のアウトライン・ComicInfo の取り込み(シークレットウインドウではメモリの上だけ)/ 保存データの書き出し・取り込み / 本の移動・
名前の変更への追従(アプリの中・外)/ 中身が差し替わった本の後始末 / 環境設定の「すべて削除」。どれも既存のテストがある(確かめる項目)。

**範囲外**(ユーザーデータに触れるかで理由を付ける): I15 の場面で、集めずに元のパスに残る行 ―― ユーザーデータ(ブックマーク)に触れるが、
消さず元のパスに残すので失われない。まれ(開かずに 2 つのパスで作られたとき)で、依頼者が揃えると決めた。

**メインの重さ(main-thread-cost-check-per-function)**: 写しの最初の読み込みは今の BookmarkStore の起動時の全件の読み込みと同じ 1 回
(ビューアの本を開くたびの全件の取得は無くなる)。書き込みは今と同じ回数の保存。すべての本の一括削除は呼び出し元が無いので消す。

## 段 3前 の中身(レイアウトの I10・I11)

目的への寄与: 段 3 でレイアウトの 3 つの表を窓口へ移すとき、窓口の規則(重なった行は更新日の新しい行・付け替えで更新日を進めない)に
今の `LayoutStore` を先に揃えておき、段 3 を見える振る舞いを変えない移し替えにする(「段の一覧」の理由)。要件: R5。

### 今の扱い(A1。LayoutStore.swift と呼び出し元を開いて確かめた。2026-12-14)

| 所 | 今の選び方・書き方 | 根拠 |
|---|---|---|
| 本ごとの設定(`BookLayoutSettings`)の重なり | フェッチ順で最初の行。読み・書き・取り込み(`applyImportedLayout`)・付け替え・削除はすべて `settingsByBookID()` を通る | LayoutStore.swift:90-103、`bookLayoutSettings(forBookID:)` :399-401。ほかに行を取るのは `ItemRecords.migrateIfNeeded`(ItemRecords.swift:271。既に更新日の新しい方を採る)だけ |
| ページ単位の見開きの指定(`PageLayoutOverride`)の重なり | ストアの中の書き込みは「最初」(`pageOverride(forBookID:pageKey:)` の `first`、`overridesByPageKey`)。外の読み手は `pageOverrides(forBookID:)` の全部の行を辞書に入れるので「最後」(ビューア ViewerViewModel.swift:3578-3580・3778-3780、編集ウインドウ BookLayoutEditorViewModel.swift:428-434、本の書き出し BookExportViewModel.swift:1076-1080、保存データの書き出し LibraryImportExportService.swift:436-438)。除外ページの集合は「どれか 1 行が除外なら除外」(`filter { $0.state == .excluded }`。LayoutStore.swift:511、CoverOverrideController・CollectionCoverExtractor・BulkRenameBookmarksSheet・取り込み) | 同左。重なったページでは、書いた行と表示に効く行が違いうる(書いても表示が変わらない) |
| ページ単位の画像の向き(`PageRotationOverride`)の重なり | 「最初」(`pageRotations(forBookID:)` :1181-1188、`setPageRotation` の `existing.first` :1194-1200、`writeRotations` :1217-1233)。`setPageRotation` は書くときに残りの行を消す(今の振る舞い) | 同左 |
| 付け替えで更新日を進める所(I11) | `reconcileBookIDIfMoved`(開いたときの付け替え)の `matched.updatedAt = Date()` の 1 か所だけ。`applyBookRelocation`・ページ単位の行の付け替えは進めない | LayoutStore.swift:224、:335-380。ページ単位の行の更新日は `state` を書いたときだけ進む(PageLayoutOverride.swift の `state` の set) |
| 見える所(I11) | 「ブックマーク・レイアウトの編集」ウインドウの本の一覧は、ブックマークの無い本の日付にレイアウトの行の更新日を出す | BookmarkListView.swift:298 |

### 変えること(LayoutStore.swift の中だけ)

| 今 | 後 | 要件 |
|---|---|---|
| `settingsByBookID()` がフェッチ順で最初の行を採る | 更新日の新しい行を採る(同じ日時なら先に読んだ行 ―― 窓口 `Records.rows` と同じ)。重なった行は消さない | R5(I10) |
| `pageOverrides(forBookID:)`(外へ出す口)がその本の全部の行を返す | 同じページの行が重なっていれば、更新日の新しい 1 行だけを返す(同じ日時なら先の行)。`pageOverride(forBookID:pageKey:)`・`overridesByPageKey` も同じ規則で選ぶ。外の読み手は変えない(重なりが無ければ今と同じ行の集合) | R5(I10) |
| `pageRotations(forBookID:)`・`setPageRotation`・`writeRotations` が同じページの「最初」の行を採る | 更新日の新しい行を採る(`setPageRotation` は今どおり、残す 1 行のほかを消す) | R5(I10) |
| ストアの中の、本のページ単位の行を**全部**扱う所(`deleteLayoutRow`・`discardPageLayout`・`clearPageLayoutStates`・`repairStalePageKeys`・`reconcileBookIDIfMoved`・`applyBookRelocation`) | 今どおり全部の行を扱う(1 行に絞った口ではなく、ストアの中の写し `overridesByBookID()` を直に使う)。消す・付け替えるときに重なった行を取り残さない | R5(今の振る舞いを保つ) |
| `reconcileBookIDIfMoved` が付け替えた行の `updatedAt` を今にする | 進めない(1 行を消す)。どの元の行を採るか(候補の中で更新日の新しい行)は変えない | R5(I11) |

足さないもの: 重なった行を消す・まとめる処理、選び方の口、知らせ。窓口へ移すのは段 3。

### 触る所の全部(段 3前)

- qooViewer/ViewModels/LayoutStore.swift(上の表の 5 行。型コメントの「フェッチ順で最初」の説明も直す)。
- qooViewerTests/LayoutStoreTests.swift(下のテスト)。
- docs/06-persistence.md: 書くことがあれば「移動・リネームへの追従」に 1 行(付け替えでレイアウトの更新日を進めない)。
- 台帳の表(scripts/ledger/tables/)。CI の材料で差が出たら直す。
- CHANGELOG.md は触らない(指示が要る ―― CLAUDE.md)。

### 数(段 3前、前 → 後の見込み)

| 数 | 前 → 後 |
|---|---|
| Swift の行 | LayoutStore 約 +20・−10(選び方の小さな関数 1 つ、口の中の置き換え、`updatedAt` の 1 行)、テスト +約 100 |
| 型・状態・公開の口 | 0(口の名前と引数は変えない) |
| 決まり | 0(「重なった行は更新日の新しい行」は窓口の決まりと同じものを LayoutStore にも当てるだけ。「最初」と「最後」の 2 通りが 1 つになる) |

### 確かめる項目(段 3前)

- CI のテスト(LayoutStoreTests に足す。`InMemoryLibrary` のコンテキストへ重なった行を直に入れる。入れる順を逆にした 2 通りで):
  1. 本ごとの設定が 2 行あれば `bookLayoutSettings(forBookID:)` は更新日の新しい行を返し、書き込み(例: 読み方向)はその行へ入る。
  2. 同じページの見開きの指定が 2 行あれば、`pageOverrides(forBookID:)` はそのページを 1 行(新しい方)だけ返し、`pageOverride(forBookID:pageKey:)` も
     同じ行を返す。`setPageLayoutState` で書くと、読み直した状態が書いた値になる。
  3. 同じページの画像の向きが 2 行あれば、`pageRotations(forBookID:)` は新しい方の値を返す。
  4. 重なった行は読み・書きで消えない(コンテキストの行の数が変わらない)。`deleteLayoutRow` の後は、重なった行も含めて 0 行。
  5. `reconcileBookIDIfMoved` で付け替えた行の更新日が変わらない(I11)。
- 既存のテスト: LayoutStoreTests・PageRotationTests・BookLayoutEditorTests・SourceLayoutImportTests・PageKeyRelocationTests・BookRecordRelocatorTests・
  LibraryImportTests・LibraryBackupTests・ViewerViewModelTests ほか全体。
- `scripts/ci/check-all.sh`、Release(警告をエラー扱い)のビルド、CI の 3 つのジョブ(台帳を含む)。
- 実機: 無し(重なった行は今のアプリでは作られず、画面からは作れない。I11 の日付は上のテスト 5 のストアの値で確かめる)。

### 壊し方の点検(段 3前、PLN-19)

| 場面 | 今 | 段 3前 の後 | 対処 |
|---|---|---|---|
| 重なりの無い本(ふつうの本) | 1 行ずつ | 同じ行(選ぶ候補が 1 つ) | 既存のテスト |
| 重なったページを利用者が書き換える | ストアは「最初」の行を書き、表示は「最後」の行を読むので、書いても表示が変わらないことがある | 書く行と表示に効く行が同じ(新しい方)。書いた行はさらに新しくなるので、次も同じ行が選ばれる | テスト 2 |
| 重なったページの除外 | どれか 1 行が除外なら除外ページ(番号・カバー・書き出しで飛ばす)。表示の辞書は最後の行 | 新しい行が除外のときだけ除外。表示・番号・カバー・書き出しが同じ行で揃う(I10 の範囲) | テスト 2 |
| 重なったページの指定を「レイアウトなし」に戻す(`setPageLayoutState(state: nil)`) | 「最初」の 1 行を消し、残りの行がそのページに効き始める | 新しい 1 行を消し、残りの行が効き始める(消す行が選んだ行になるだけ。重なった行を消す処理は足さない) | ― |
| レイアウトの削除・破棄・並べ替えの片付け・鍵の直し・付け替え | 本のページ単位の行を全部扱う | 同じ(ストアの写しを直に使い、1 行に絞った口を通さない) | テスト 4 |
| 本ごとの設定が重なった本の削除(`deleteLayoutRow`) | 選んだ 1 行だけを消し、もう 1 行が次に選ばれる | 同じ(選ぶ行が新しい方になるだけ) | ― |
| 開いたときの付け替え | 付け替えた行の更新日が今になる。編集ウインドウの一覧のその本の日付が「今」になる(ブックマークの無い本) | 日付が変わらない(I11)。候補の選び方(更新日の新しい行)は変わらない | テスト 5 |
| アプリの中の移動(`applyBookRelocation`) | 更新日を進めない。元のパスの設定は辞書の 1 行が動く | 同じ。動くのが新しい方の行になる(重なりがあるときだけ) | 既存の BookRecordRelocatorTests |
| 保存データの書き出し・取り込み | 書き出しはページごとに辞書(最後の行)。取り込みの既存行は「最初」に書く | 書き出し・取り込みとも新しい行 | 既存の LibraryBackupTests・LibraryImportTests |
| 2 つのウインドウが同じ本を開いている | 知らせで読み直す | 同じ | 既存のテスト |
| 古い版のアプリで同じ保存データを開く | ― | スキーマを変えない。重なった行も消さないので、古い版は今までどおり「最初」で読む | `StoreSchemaGuardTests`(世代を足さない) |

**まれな場面**(I10 はこの場面だけの変化):

| 場面 | 今 | 段 3前 の後 | 判定の根拠(合わせた前例) | 見せ方 | 取り消し | 確かめ方 |
|---|---|---|---|---|---|---|
| 同じ本・同じページに行が重なっている(`@Attribute(.unique)` を外す前後の名残 ―― PageLayoutOverride.swift・LayoutStore.swift の `overridesByPageKey` のコメント) | 読む所ごとに「最初」か「最後」 | どこでも更新日の新しい行 | 窓口 `Records.rows` の選び方(I10、提案 §10 の 5)、`reconcileBookIDIfMoved` の候補の選び方(LayoutStore.swift:212-217) | 今と同じ(何も表示しない) | 今と同じ(選び方は取り消しの対象でない) | テスト 1〜3 |

**必ず動く場面**(段 3前 の後も今と同じに動く): ビューアの見開き・単ページ・除外・読み方向・ページ順・画像の向きの変更と表示 / 「ブックマーク・
レイアウトの編集」ウインドウの一覧・変更・削除 / EPUB・PDF のレイアウトの最初の取り込み / 差し替えの検知と「設定を破棄」 / カバー・コレクション
表紙の指定 / 本の書き出し / 保存データの書き出し・取り込み / 本の移動・名前の変更への追従(アプリの中・外)/ 環境設定の「すべて削除」。
どれも既存のテストがある。

**範囲外**: 重なった行の掃除(ユーザーデータに触れる。消さないと決まっている ―― I10)。メタデータの I10・I11(段 4前)、表をまたぐ付け替えの
I11(段 7前)。

**メインの重さ(main-thread-cost-check-per-function)**: 本ごとの設定の写しを組むときに更新日を比べる分だけ増える(今も全件を 1 度なめている)。
`pageOverrides(forBookID:)` は呼ぶたびにその本の行(数百行まで)をページの鍵で 1 度なめる。呼ばれるのは本を開く・読み直す・書き出す・
カバーを作るときに 1 冊 1 回で、ループの中から呼ぶ所は無い(呼び出し元の一覧は上の表)。`pageOverride(forBookID:pageKey:)` は今と同じく
1 ページの線形探索(利用者の操作 1 回に 1 度)。

## 段 3 の中身(レイアウト)

目的への寄与: レイアウトの 3 つの表(`BookLayoutSettings`・`PageLayoutOverride`・`PageRotationOverride`)を窓口へ移し、`LayoutStore` が持つ
写し 3 つ(`cachedSettingsByBookID`・`cachedOverridesByBookID`・`cachedRotationsByBookID`)とその直し方(挿入・削除・鍵の引っ越しの関数)を
窓口の 1 つにする。ページ単位の表(本とページの組で 1 行)と、本の設定の中のページの鍵の並び(`pageOrderOverride`)を窓口が扱えるかを確かめる。
見える振る舞いは変えない(段 3前 で選び方と更新日を先に揃えた)。要件: R2・R5・R9・R10。

### 触る所(A2。CI 49228418687 の材料の索引から数えた。2026-12-14)

3 つのモデルの型とメンバーの記号(`s:9qooViewer18BookLayoutSettingsC…`・`s:9qooViewer18PageLayoutOverrideC…`・`s:9qooViewer20PageRotationOverrideC…`)を
参照する所(モデルのファイル自身を除く):

- アプリ 16 ファイル・651 か所・関数 98: LayoutStore 450(61)、ViewerViewModel 46(9)、LibraryImportExportService 38(4)、CoverOverrideController 32(5)、
  BookExportViewModel 21(2)、BookLayoutEditorViewModel 18(5)、CollectionCoverExtractor 10(1)、ItemRecords 9(1)、BulkRenameBookmarksSheet 6(1)、
  BookmarkListView 6(3)、FileBrowserThumbnailProvider 4(1)、QooViewerApp 3(1)、HomeInspectorPane・CollectionGridView・SmartLibraryPane・CollectionDetailView 各 2(1)。
  括弧は関数の数。
- **LayoutStore の外は読むだけ**(台帳の occ.tsv で、層 DB の操作が `read` だけ。書くのは LayoutStore の中だけ)。外が持つのは
  `LayoutStore` の読みの口(`bookLayoutSettings`・`pageOverrides`・`pageRotations`)が返す行で、使うのは欄の名前だけ。
- テストは索引に入っていない。型の名前を書くテストは `git grep` で 14 ファイル(A1)。メンバーだけを使うテスト(`layouts.bookLayoutSettings(…)?.x`)は
  ビルドで洗う(型が替わっても欄の名前は同じなので、多くはそのまま通る)。
- 変えない所: `QooViewerApp.modelTypes`(段 8)、`ItemRecords.migrateIfNeeded` の読み(段 6。段 2 のブックマークと同じ扱い)。

### 3a: 窓口の宣言の形(既存の 2 つの表で確かめる。見える振る舞いは変えない)

沿う原則: 窓口の口を増やさず、宣言を表の性質に合わせて直す(CLAUDE.md「Commonizing parts always comes with an abstract window」)。

1. **「本ごとに何行か」の宣言を 3 通りにする**: `holdsOneRowPerBook: Bool` を `rowsPerBook`(1 行 / ページごとに 1 行 / 何行も)に替える。
   ページごとに 1 行の表では、`rows(bookID:)` が同じページの行から更新日の新しい 1 行を返す(同じなら先に読んだ行 ―― 1 行の表と同じ規則。段 3前 で
   LayoutStore に入れた選び方を窓口の規則にする)。読書位置は 1 行、ブックマークは何行も。ページの列はその表のページの鍵の列。
2. **ページの鍵の書き換えを行の側に任せる**: `pageKeyColumns`(任意の文字列の列の一覧)を、行がページの鍵を持つ欄を自分で書き換える関数
   `relocatePageKeys(_ relocate: (String) -> String?)` に替える。本の設定はページの鍵を任意の列 2 つ(カバー・コレクション表紙)と鍵の並び
   (`pageOrderOverride`、JSON の配列)に持ち、ページ単位の行は必須の列に持つので、任意の列の一覧では表せない。読書位置・ブックマークは
   今の列を書き換えるだけ。
3. **付け替えの「移った先に行があるか」を、渡した表のまとまりで決める**: `rekeyBooks(moves, in: kinds)` が `BookRelocationPlan.moves(present:)` に渡す集合を、
   表ごとではなく `kinds` の全部の表の本の鍵の和にする。今の `LayoutStore.applyBookRelocation` の規則(3 つの表の和 ―― LayoutStore.swift:343-348)と同じで、
   1 つの表だけを渡す今の呼び出し(読書位置・ブックマーク)は結果が変わらない。

3a のテスト(RecordsTests): ページごとに 1 行の選び方(入れる順 2 通り)・`relocatePageKeys` で鍵の並びが書き換わる・2 つの表を渡した付け替えで、片方の表に
行のある行き先へはどちらも動かない。既存の RecordsTests・BookmarkKeyResolutionTests は変えずに通る。

### 3b: 移し替え

窓口に足すもの: 値の型 3 つ(Services/Persistence/)。足さないもの: 口(`rows`・`all`・`row`・`insert`・`update`・`delete`・`eraseBooks`・`rekeyBooks`・`flush`
で足りる)、知らせ(`.layoutDataDidChange` は機能側の知らせとして今のまま ―― R7)。

| 値の型 | 列 | 宣言 |
|---|---|---|
| `BookLayoutRow` | `BookLayoutSettings` の保存する列のうち読み書きされている全部(読み方向・見開き・並び・取り込み済み・指紋 3・カバー 5・コレクション表紙 3・切り出し位置・補正・更新日)。2026-12-13 から読み書きしない旧列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)と `hasEpubLayoutLock` は出さない(段 2 と同じく、差分の書き込みは出さない列に触れない) | 1 行。ページの鍵はカバー・表紙・並び |
| `PageLayoutRow` | 本・ページの鍵・状態・更新日。`compositeKey` は出さず、`write(to:)` が本とページの鍵から書く(付け替え・鍵の直しで今と同じ値になる) | ページごとに 1 行 |
| `PageRotationRow` | 本・ページの鍵・向き・更新日 | ページごとに 1 行 |

モデルの計算した欄(`readingDirectionOverride`・`forcedDisplayMode`・`pageOrderOverride`・`coverCropAnchor`・`isBookLevelSettingEmpty`・`hasCoverOverride`・
`hasShelfCoverOverride`・`holdsNonExportedData`、`PageLayoutOverride.state`)は値の型へ移す(名前は同じ)。モデルには保存する列と、段 6 まで記録の移行が読む
`legacyFileNodeIdentifier` だけを残す。`PageLayoutOverride.state` の set が更新日を進める今の決まりは、値の型の set に移す。

| 今 | 置き換え | 要件 |
|---|---|---|
| LayoutStore が 3 つの表を全件取って写しを持ち、書くたびに写しを直す(挿入・削除・鍵の引っ越し・全件の捨て直し) | 写しを持たない。読みは `records.rows(…, bookID:)`(ページの表は 1 ページ 1 行に絞った行)。全部の行が要る所は下の「全部の行」 | R2・R9 |
| `existingOrNewSettings` が行を作って返し、呼ぶ側がモデルの欄を書き換え、最後に `saveAndNotify` で保存 | 無ければ `insert(…, deferred: true)`、あれば `update(…, deferred: true)` で欄を書き、最後に `flush()` と知らせ(保存は今と同じく操作 1 回に 1 回) | R2 |
| 読みの口(`bookLayoutSettings`・`pageOverrides`・`pageOverride`・`pageRotations`)が `@Model` を返す | 値の型を返す(名前と引数は同じ) | R10 |
| ビューアが `bookLayoutSettings: BookLayoutSettings?` を持つ(生きたモデルなので、書いた直後の値がいつも見えていた) | 持たずに、読むたびに `layoutStore.bookLayoutSettings(forBookID:)` から引く計算した欄にする(窓口の写しの辞書を引くだけ)。値を持つと、書いてから知らせで読み直すまで(デバウンス ―― ViewerViewModel.swift:419)古い値になる | R2(今の見え方を保つ) |
| 外の読み手(CoverOverrideController・書き出し・編集ウインドウ・取り込みと書き出し・カバー作り・サムネイル・ビュー 4)が `BookLayoutSettings?`・`[PageLayoutOverride]` を受ける | 型の名前を値の型に替える(欄の名前は同じ)。どれもその場で読むだけで持ち続けない(引数・ローカル変数だけ) | R10 |
| `deleteLayoutRow`(選んだ本の設定 1 行とページ単位の全部の行を消す) | 本の設定は選んだ 1 行の id を `delete`、ページ単位の 2 つの表は `eraseBooks([bookID], in: [PageLayoutRow, PageRotationRow])`(その本の行を全部)。重なった本の設定を全部消す処理は足さない(今と同じ) | R2 |
| `discardPageLayout`・`clearPageLayoutStates`・`repairStalePageKeys`(ページ単位の行を全部扱う) | `all(PageLayoutRow.self)` を本で絞った行(重なった行を含む)の id で `update`・`delete` | R2 |
| `applyBookRelocation`・`reconcileBookIDIfMoved`(3 つの表を一緒に動かす。本の設定の写しの鍵の引っ越し) | `rekeyBooks(moves, in: [BookLayoutRow, PageLayoutRow, PageRotationRow])`(行き先の判定は 3a の 3 で 3 つの表の和 ―― 今と同じ)。開いたときは候補のうち本の設定の更新日の新しい元を選ぶ今の決まりを残し、その 1 組を渡す | R2・R9 |
| `layoutBookIDs`(@Published、レイアウトのある本) | 機能側に残す。組み立ては窓口の `all` から(起動時と全件削除の後)と、書いた本ごと(今と同じ) | R7 |
| 環境設定の「すべて削除」(`deleteAllLayoutData`、3 つの表の全件を消す) | 3 つの表の `all` の id を `delete` | R2 |

**全部の行**: 窓口の `rows(bookID:)` はページの表を 1 ページ 1 行に絞るので、消す・付け替える・鍵を直す所は絞らない読みが要る。口を足さず、
`all` を本で絞って使う(上の表)。`all` は全部の本の行をなめるので、読むだけの所(書き出し・取り込み・表示)では使わず `rows` を使う。

### 触る所の全部(段 3)

- 窓口: Services/Persistence/ の RecordRow.swift(宣言 2 つを替える)・Records.swift(`rows` の分岐・`rekey` の和)・ReadingStateRow.swift・BookmarkRow.swift
  (宣言を新しい形に)、新しいファイル BookLayoutRow.swift・PageLayoutRow.swift・PageRotationRow.swift。
- Models/BookLayoutSettings.swift・PageLayoutOverride.swift・PageRotationOverride.swift(計算した欄を値の型へ。保存する列とスキーマは変えない)。
- ViewModels/LayoutStore.swift(写しと直し方を消し、窓口を通す。全部の関数)。作り方 `init(modelContext:rows:…)` は今のまま(`modelContext` は
  同定の記録のため段 6 まで残る)。App/AppStores.swift はビルドで要れば。
- 外の読み手 13 ファイル(上の一覧から LayoutStore・ItemRecords・QooViewerApp を除いたもの): 型の名前。ViewerViewModel は持つ欄を計算した欄に。
- テスト: 型の名前を書く 14 ファイルと、ビルドで出たもの。RecordsTests に 3a・3b のテスト。
- docs/06-persistence.md(行の窓口の節にレイアウトと宣言の 3 通り)、CLAUDE.md(SwiftData の段落の「so far reading states and bookmarks」)。
- 台帳の表(scripts/ledger/tables/)。CI の材料から作る。

### 数(段 3、前 → 後の見込み)

| 数 | 前 → 後 |
|---|---|
| Swift の行 | 窓口 +約 230(値の型 3 つ 約 200 ―― うちモデルから移す計算した欄 約 70、宣言と分岐 約 30)、モデル −約 70、LayoutStore −約 150(写し 3 つと直し方・鍵の引っ越し)、ビューア −約 5、テスト +約 120 |
| 型 | +3(値の型)、+1(「本ごとに何行か」の列挙) |
| 状態 | LayoutStore −3(写し)、ビューア −1(持つ設定) |
| 公開の口 | 窓口 +0(宣言の形を 2 つ替える)。LayoutStore の口の名前と引数は変えない(戻り値の型が値の型に) |
| 決まり | 0(「行は `Records` を通す」に表が 3 つ加わる。段 3前 で LayoutStore に入れた選び方は窓口の宣言になる) |

### 確かめる項目(段 3)

- CI のテスト(RecordsTests・`DisposableStore`): 3 つの表の行を書く → 閉じる → 開き直す / ページごとに 1 行の選び方 / 3 つの表を一緒に付け替えて
  ページの鍵(並びを含む)が書き換わり、`compositeKey` も新しい本とページの鍵になり、更新日が進まず、行き先に 1 つの表でも行があれば動かない /
  `deferred` の何行もの書き込みが `flush` で 1 回の保存 / 出さない旧列が `update` の後も残る / ビューアがレイアウトを書いた直後(知らせの前)に
  新しい値を読む(持つ欄を計算した欄にしたことの見張り)。
- 既存のテスト: LayoutStoreTests(段 3前 のテストを含む)・PageRotationTests・BookLayoutEditorTests・SourceLayoutImportTests・PageKeyRelocationTests・
  BookRecordRelocatorTests・ShelfCoverSeparationTests・ContentFingerprintTests・ReadingStateReplacementTests・LibraryImportTests・LibraryBackupTests・
  ViewerViewModelTests・StorePersistenceTests・StoreSchemaGuardTests ほか全体。
- 台帳: 3 つのモデルの参照が、窓口のフォルダ・モデルのファイル・`QooViewerApp.modelTypes`・`ItemRecords.migrateIfNeeded` の外に 0。
- `check-all.sh`、Release(警告をエラー扱い)、CI の 3 つのジョブ(Xcode 26.6 の Release で値の型・列挙を確かめる ―― e3e6b665 の前例)。
- 実機: 無し(見た目は変わらない。ビューアの読み直しはテストで確かめる)。

### 壊し方の点検(段 3、PLN-19)

| 場面 | 今 | 段 3 の後 | 対処 |
|---|---|---|---|
| ビューアが自分で書いた直後に設定を読む(見開き・読み方向の切り替え、ComicInfo の取り込み、補正) | 生きたモデルを持つので書いた値が見える | 計算した欄で毎回窓口から読むので、同じく見える | テスト(書いた直後の読み) |
| 別のウインドウ・編集ウインドウがレイアウトを書く | 知らせ → デバウンス → `reloadLayoutData` | 同じ(知らせは今のまま) | 既存のテスト |
| 差し替えの疑いを確かめている間(`pendingLayoutReplacementStatus`) | `reloadLayoutData` は読み直さないが、持つモデルは生きているので値は新しい | 計算した欄なので同じく新しい(画面へ当てない約束は今のまま `reloadLayoutData` の入口が守る) | 既存の ReadingStateReplacementTests |
| 外の読み手が値を持ち続ける | 持ち続ける所はビューアの `bookLayoutSettings` だけ(型の名前を書く所は ViewerViewModel.swift:275 の欄・:3568 の引数、BookExportViewModel.swift:693 の引数だけ ―― `git grep`。ほかは読みの口の戻り値をその場で使う) | ビューアは計算した欄に(上の表)。ほかは同じ | 実装のときに 13 ファイルを読み直して確かめる |
| 消した行を読んで落ちる | 守りのコメントで避けている | 値なので起きない | ― |
| 消す・付け替える・鍵を直す操作で、重なったページの行 | 写しを直に使い全部を扱う(段 3前) | `all` を本で絞った行・`eraseBooks`・`rekeyBooks`(どれも重なった行を含む) | 段 3前 のテスト(消す操作で重なった行も残らない) |
| アプリの中の移動で、行き先に本の設定は無いがページ単位の行だけある | 3 つの表の和で「ある」とみなし、どれも動かさない | 3a の 3 で同じ | 3a のテスト |
| `compositeKey`(デバッグ用。保存すると NUL の手前で切れる ―― PageLayoutOverride.swift) | 付け替え・鍵の直しで書き直す | `write(to:)` が本とページの鍵から書く | テスト(付け替えの後の値) |
| 保存の回数 | 操作 1 回に 1 回(`saveAndNotify`) | `deferred` で積んで `flush` 1 回 | 既存の通知の回数のテスト |
| 保存の失敗 | `lastSaveErrorMessage` に入れて黙る | 窓口の 1 か所でログ(I1。見え方は同じ)。LayoutStore の `lastSaveErrorMessage` を読む所はアプリ・テストとも無い(`git grep`。A1)ので、消して窓口のログに替える | ― |
| シークレットウインドウ・StackNest・シークレットフォルダの本 | LayoutStore を呼ばない(機能側で止めている) | 同じ | 既存のテスト |
| 起動の重さ | LayoutStore の init が 3 つの表を全件読む(`rebuildLayoutBookIDs`) | 窓口が 3 つの表を最初に使うときに 1 度読む(同じ回数) | ― |
| 古い版のアプリで同じ保存データを開く | ― | スキーマを変えない(列はそのまま、旧列も残す) | `StoreSchemaGuardTests`(世代を足さない) |

**まれな場面**: 無し(段 3前 で選び方と更新日を揃えたので、段 3 は見える振る舞いを変えない)。

**必ず動く場面**: 段 3前 の一覧と同じ(ビューアのレイアウトの操作と表示、編集ウインドウ、EPUB・PDF の取り込み、差し替えの検知と破棄、カバー・コレクション表紙、
書き出し、保存データの書き出し・取り込み、移動・名前の変更への追従、環境設定の「すべて削除」)。

**範囲外**: 重なった行の掃除(I10 で消さないと決まっている)。

**メインの重さ(main-thread-cost-check-per-function)**: 写しの最初の読み込みは今の LayoutStore の init の全件読みと同じ 1 回。読みは辞書を引くだけ
(ビューアの計算した欄は呼ぶたびに引くが、本の鍵での辞書の検索 1 回)。`all` を本で絞る所(消す・鍵を直す・破棄)は全部の行を 1 回なめる
(ページ単位の行は数千〜数万行になりうる。利用者の操作 1 回に 1 度で、今の写しの捨て直しと読み直しより軽い)。

## 段 4前 の中身(メタデータの I10・I11)

目的への寄与: 段 4 でメタデータの表を窓口へ移すとき、窓口の規則(重なった行は更新日の新しい行・付け替えで更新日を進めない)に今の
`BookMetadataStore` を先に揃えておき、段 4 を見える振る舞いを変えない移し替えにする(「段の一覧」の理由。段 3前 と同じ)。要件: R5。

### 今の扱い(A1。BookMetadataStore.swift を開き、`BookMetadata` を参照する所を CI 49249256039 の材料の索引で数えて確かめた。2026-12-14)

| 所 | 今の選び方・書き方 | 根拠 |
|---|---|---|
| 本ごとの行(`BookMetadata`)の重なり | フェッチ順で最初の行(`metadataByBookID()`)。読み(`metadata(forBookID:)`・`allMetadata()`・`allRecords()`)・書き(`upsert`・`upsertAll`・`importSourceMetadata`・`fillMissingFields`)・削除・刈り込み・付け替え(`reconcileBookIDIfMoved`・`applyBookRelocation`)はすべてこの辞書を通り、選んだ 1 行だけを扱う | BookMetadataStore.swift:58-70。ストアの外で `BookMetadata` を取るのは `ItemRecords.migrateIfNeeded`(ItemRecords.swift:277。全部の行を読み、ブックマークは日時の新しい行のものを採る ―― 段 6 で扱う)だけ(`FetchDescriptor<BookMetadata>` は 2 か所、`@Query` は無い)。ほかの 13 ファイル(書き出し・インスペクタ・題・保存データの書き出し・取り込み・掃除・メタデータの編集・下書きの移行・ビューア)はストアの口が返した行を読むだけ(索引の層 DB の操作が読みだけ) |
| 付け替えで更新日を進める所(I11) | `reconcileBookIDIfMoved`(開いたときの付け替え)の `matched.updatedAt = Date()` の 1 か所だけ。`applyBookRelocation` は進めない | BookMetadataStore.swift:531、:548-582 |
| 更新日を読む所 | ストアの付け替えの候補の選び方(:519、候補の中で更新日の新しい行)と `ItemRecords.migrateIfNeeded`(:278)だけ。画面にも保存データの JSON にも出ない(索引で `updatedAt` の参照を全部見た) | 同左 |

### 変えること(BookMetadataStore.swift の中だけ)

| 今 | 後 | 要件 |
|---|---|---|
| `metadataByBookID()` がフェッチ順で最初の行を採る | 更新日の新しい行を採る(同じ日時なら先に読んだ行 ―― 窓口 `Records.rows`、LayoutStore の `settingsByBookID()` と同じ)。重なった行は消さない | R5(I10) |
| `reconcileBookIDIfMoved` が付け替えた行の `updatedAt` を今にする | 進めない(1 行を消す)。候補の選び方(候補の中で更新日の新しい行)と、新しいパスの読みだけの行を置き換える決まりは変えない | R5(I11) |

足さないもの: 重なった行を消す・まとめる処理、選び方の口、知らせ。ストアの中で「選んだ 1 行だけを扱う」所(削除・刈り込み・付け替え)は今どおり
(レイアウトのページ単位の行と違い、メタデータには本の行を全部扱う所が今も無い)。窓口へ移すのは段 4。

### 触る所の全部(段 4前)

- qooViewer/ViewModels/BookMetadataStore.swift(上の表の 2 行。`metadataByBookID()` のコメントの「フェッチ順で最初」の説明と、`reconcileBookIDIfMoved` の
  コメントも直す)。
- qooViewerTests/BookMetadataStoreTests.swift(新しいファイル。下のテスト。メタデータのストアの単体のテストのファイルが今は無いため ―― 付け替えの
  テストは ExternalMoveTests にあるが、I10 は移動の話ではない)。
- docs/06-persistence.md「移動・リネームへの追従」の段 3前 で足した 2 文に、メタデータを足す(「レイアウトは 2026-12-14 から」→ レイアウトとメタデータ)。
- 台帳の表(scripts/ledger/tables/)。CI の材料で差が出たら直す。
- CHANGELOG.md は触らない(指示が要る ―― CLAUDE.md)。

### 数(段 4前、前 → 後の見込み)

| 数 | 前 → 後 |
|---|---|
| Swift の行 | BookMetadataStore 約 +3・−3(辞書を組むループの条件 1 行、`updatedAt` の 1 行、コメント)、テスト +約 80 |
| 型・状態・公開の口 | 0 |
| 決まり | 0(窓口と LayoutStore と同じ規則をメタデータにも当てるだけ) |

段 4 の数の数え直し(「## 数」の表の段 4 は段 P の材料で 14 ファイル・45 関数): CI 49249256039 の材料の索引で、`BookMetadata` の型とメンバーの記号を
参照するアプリのファイルはモデルのファイルを除いて 16・関数 57(BookMetadataStore 21、BookMetadataRecord 13、BookExportViewModel 5、
HomeInspectorMetadataSection 3、LibraryJSONSchema・ViewerViewModel・BookTitleResolver 各 2、ほか 9 ファイル各 1)、テストのファイル 11
(今度の材料はテストも索引に入っている)。段 4 の合意の前に、この数で段 4 の中身を書く。

### 確かめる項目(段 4前)

- CI のテスト(BookMetadataStoreTests。`InMemoryLibrary` のコンテキストへ重なった行を直に入れて保存し、新しく作ったストアで読む。入れる順を逆にした 2 通りで):
  1. 同じ本の行が 2 つあれば、`metadata(forBookID:)`・`allRecords()`・`allMetadata()` は更新日の新しい行(の値)を返し、`upsert` の書き込みはその行へ入る。
  2. 重なった行は読み・書きで消えない(コンテキストの行の数が変わらない)。
  3. `reconcileBookIDIfMoved` で付け替えた行の更新日が変わらない(I11)。
- 既存のテスト: ExternalMoveTests・StorePersistenceTests・MetadataGeneratorTests・MetadataWorkspaceTests・LibraryImportTests・BookRecordRelocatorTests・
  ItemRecordsTests ほか全体。
- `scripts/ci/check-all.sh`、Release(警告をエラー扱い)のビルド、CI の 3 つのジョブ(台帳を含む)。
- 実機: 無し(重なった行は今のアプリでは作られず、画面からは作れない。メタデータの更新日は画面に出ない)。

### 壊し方の点検(段 4前、PLN-19)

| 場面 | 今 | 段 4前 の後 | 対処 |
|---|---|---|---|
| 重なりの無い本(ふつうの本) | 1 行ずつ | 同じ行(選ぶ候補が 1 つ) | 既存のテスト |
| 重なった本の値を書く(編集ウインドウ・インスペクタ・メタデータ生成・ファイルの書誌情報の取り込み) | フェッチ順で最初の行を書く。順は決まっていないので、次の起動で別の行が読まれ、書いた値が見えなくなりうる | 新しい行を書き、書いた行はさらに新しくなるので、次も同じ行が選ばれる | テスト 1 |
| 重なった本のメタデータを削除・刈り込み | 選んだ 1 行だけを消す。もう 1 行は写しに出ず、次の起動で出てくる | 同じ(選ぶ行が新しい方になるだけ。重なった行を消す処理は足さない) | ― |
| 付け替え(開いたとき・アプリの中) | 選んだ 1 行だけが動き、もう 1 行は元のパスに残る | 同じ(動くのが新しい方の行になる) | 既存の ExternalMoveTests・BookRecordRelocatorTests |
| 開いたときの付け替えの更新日 | 今になる(画面には出ない。次の付け替えの候補の選び方と、同定の記録の移行の材料になる) | 変わらない(I11)。アプリの中の付け替えと同じ | テスト 3 |
| 保存データの書き出し・取り込み | 書き出しは選んだ 1 行。取り込みの既存の行は選んだ 1 行 | どちらも新しい行。JSON の形は変わらない(更新日は書き出さない) | 既存の LibraryImportTests・LibraryBackupTests |
| 同定の記録の移行(`ItemRecords.migrateIfNeeded`) | 全部の行を読む | 同じ(この段で触らない) | 既存の ItemRecordsTests |
| 2 つのウインドウが同じ本を開いている | ストアは 1 つ | 同じ | 既存のテスト |
| 古い版のアプリで同じ保存データを開く | ― | スキーマを変えない。重なった行も消さないので、古い版は今までどおり「最初」で読む | `StoreSchemaGuardTests`(世代を足さない) |

**まれな場面**(I10 はこの場面だけの変化):

| 場面 | 今 | 段 4前 の後 | 判定の根拠(合わせた前例) | 見せ方 | 取り消し | 確かめ方 |
|---|---|---|---|---|---|---|
| 同じ本にメタデータの行が重なっている(`@Attribute(.unique)` を外す前後の名残 ―― BookMetadataStore.swift:63-64 のコメント) | フェッチ順で最初(起動ごとに変わりうる) | 更新日の新しい行 | 窓口 `Records.rows` の選び方(I10、提案 §10 の 5)、LayoutStore の `settingsByBookID()`(段 3前)、このストアの付け替えの候補の選び方(:519) | 今と同じ(何も表示しない) | 今と同じ(選び方は取り消しの対象でない) | テスト 1・2 |

**必ず動く場面**(段 4前 の後も今と同じに動く): メタデータの編集ウインドウの一覧・編集・ロック・削除・再生成 / ホームのインスペクタのメタデータの欄 /
メタデータ生成(本を開く・スマートライブラリ・規則の変更)/ EPUB・PDF・ComicInfo の書誌情報の取り込み / 題の表示(`BookTitleResolver`)/ 本の書き出しの
既定値 / 保存データの書き出し・取り込み / 読みだけの行の刈り込み / 本の移動・名前の変更への追従(アプリの中・外)/ 環境設定の「すべて削除」。
どれも既存のテストがある。

**範囲外**: 重なった行の掃除(ユーザーデータに触れる。消さないと決まっている ―― I10)。表をまたぐ付け替えの I11(段 7前)。`ItemRecords.migrateIfNeeded` の
読み(段 6)。

**メインの重さ(main-thread-cost-check-per-function)**: 写しを組むとき(起動と、アプリの中の付け替え `applyBookRelocation` の後に 1 回)に、同じ本の行が既にあれば更新日を 1 回比べる
分だけ増える(今も全件を 1 度なめている。重なりの無い本では辞書の引き 1 回で今と同じ)。ほかの口は変わらない。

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
(提案 §6.2)ので、起動に乗るのはその時に使う表だけ。段 8 で起動の時間を測り、悪くなるなら写しを読む時期を見直す(段 8 の確かめる項目)。段 1 の確かめる項目には入れ忘れた(段 1 の写しは読書位置の
保持冊数の上限 2,000 行まで)。段 2 はブックマークの 1 万行の最初の読み込みの時間をテストで測る(段 2 の確かめる項目)。

## 確かめ方の分け方

- CI(テストの口で): 段 L は台帳の道具だけなので CI の `Resource ledger` の手順と `check-all.sh`。段 1〜11 は上の表のテスト(使い捨てのストア・
  `InMemoryLibrary`・`AppStoresHarness`)と台帳。メインの隙間の測定も、試作と同じくテストの中で測る。
- 実機(GUI の見た目と操作だけ): 段 L は無し。段 1〜11 は見た目が変わらないことの確認だけで、その段の合意の前に、出る場所の一覧と手順・道具・
  所要時間をこの文書に書く(PLN-17・PLN-18)。

## 別の課題

- 作業の流れの関門(`qoo_flow.py`)に、同定の R2-F の計画の古い合意が残っていて、文書の書き換えのいくつか(`perl -pi`)を止めた。この計画の段 L の
  合意で置き換わる。
- 提案 §11 の Web 検索の「5〜10 件を全文で読む」(INV-28)が残っている。段 1 の窓口の形を決める前、段 P の中で読む。

- 自動リネームの見張りが立つ前の移動を取りこぼす CI の失敗(2026-12-14)。段 1 の途中で直した(5ea8f47f)。DB の共通化の目的の変更では
  なく、計画の規則に反して段 1 の範囲に入れて実装した。記録は docs/plans/auto-rename-watch-start-fix-2026-12-14.md。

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
  表の写しを型を消して持つ形に替えた(窓口の口と振る舞いは同じ)。原因は確認済み(B: CI の Release のコンパイラの落ち方と、形を替えて
  通ったこと)。Web の裏付け: 総称のクラスの deinit で同じ落ち方の報告(swiftlang/swift #90150、Swift Forums「Release -Osize crash in
  EarlyPerfInliner on generic UIViewRepresentable.Coordinator deinit」 ―― Records.swift の `Table` の型コメント)。手元の Release ビルド(警告をエラー扱い)と全件のテスト 2440 件が通った。
  手元は Xcode 27 だけなので、26.6 で落ちないことは CI で確かめる。(CI 49178002941 の Release は通った。)
- push した分: 5ea8f47f(自動リネームの見張りの起点、「別の課題」の記録の文書)。差分は `AutoRenameService.swift` の起点の受け渡しと計画の記録だけで
  あることを読み直して確かめた。確かめた結果はその記録の文書に書いた。CI 49185636358 は Debug・Release とも通り、macOS 27 は台帳の手順だけが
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

段 2(2026-12-14。計画の点検は関門のとおり自分で行う ―― 別のエージェントの計画の点検を 3 回頼んだのは要らない手順だった。その結果は
自分で確かめ直してから採った):

- 合意した版からの差分: 段 1 で合意した版と今の文書を突き合わせ、変えた所を全部読み直した(冒頭の目的の文・見える振る舞い・合意する段・
  段の一覧・段 1 の表の出典 1 行・段 2 の中身・起動の時間の段・別の課題・この節・引き継ぎ、提案書の根拠の記号 6 行)。引き継ぎの
  「8cfbcad1 は push していない」は誤りだった(push 済み)ので直し、済んだ「次の手」を今の状態にした。
- 漏れ探し: `Bookmark` を使う所は CI 49188177742 の索引の A2(アプリ 15 ファイル・101 か所、テスト 12 ファイル)。壊し方の表と置き換えの表に
  引いたコードの行(BookmarkStore.swift:332-364・367-378・403-408・557-561・629-682・780、ViewerViewModel.swift:575-586、ContentView.swift:1771-1773、
  AppState.swift:550-559、Bookmark.swift:164-173、BookRelocation.swift:48-54、AppStores.swift:189、InMemoryLibrary.swift:83、
  LibraryImportExportService.swift:352・370・371・1329)を開いて記述と合うことを確かめた。テストで `Bookmark` を直に作る所に
  BookmarkKeyResolutionTests.swift:19 が漏れていたので足した。
- 新しい振る舞い・状態・まれな場面の分岐を足していないか: 窓口に足すのは表の宣言 1 つと値の型 1 つ。段 2a は見える振る舞いを変えない。
  確かめた所: ブックマークの付け替えは今も更新日を進めない(更新日を変えるのは名前の変更だけ ―― BookmarkStore.swift:645・674)ので、
  窓口の `rekeyBooks` に替えても日付は変わらない。メニューを開いている間の名前の変更は起きない(壊し方の探しの表)。見える変化は
  I15 だけで、2b の別のコミット・PR。I15 の後でも、AppState が読書位置を付け替える先(`reconcileBookIDIfMoved` が返す名前の順で最初の
  元のパス ―― BookmarkStore.swift:344)と、動くブックマークの元のパスが同じになる。
- 見える振る舞いの変化(I9〜I13)を入れる時期: 実装の順番なので自分で決めた(SPC-6)。移す段の前に今のコードの上で入れる(「段の一覧」の理由)。
- 機能の決まりを窓口へ入れていないか(R7): 重複の防止・名前の付け方・知らせ(`.bookmarksDidChange`)・左ペインの組み直しは機能側に残す。
- 先送り: `QooViewerApp.modelTypes` は段 8、`ItemRecords.migrateIfNeeded` の読みは段 6(目処は置き換えの表の最後の行に A2・B で書いた)。
- 残る違反: PLN-10(自動リネームの直しを段 1 の範囲に入れた)は済んだことで、文書では直せない。段 2 の計画には目的と関係のない変更は無い。
- 系統だてた点検(2 回目。依頼者「丁寧に、系統的に、構造的に、網羅的に」):
  1. 使う所: 索引の A2 の関数 72・プロパティ 29 を 1 つずつ置き換えの表の行へ当てた。`bookmarkStore.*` の呼び出し(18 種)と、`Bookmark` を
     fetch する所(4: BookmarkStore・ViewerViewModel 2・ItemRecords)・作る所(7: Bookmark.swift 1・BookmarkStore 2・ViewerViewModel 4)も `git grep` で全部当てた。行の無かった `knownBookIDs` と、
     機能が持つ UUID から窓口の行を引く方法を表に足した。
  2. 窓口の実装(Records.swift・RecordRow.swift を全部読んだ): 行の id は窓口が読み込みごとに振る `RecordID` で、`Bookmark.id` ではない
     (上の 1 の行)。`rekeyBooks` は本ごとに何行もある表でも全部の行を動かし、ページの鍵の列を書き換え、更新日を進めない。`update` は値が
     変わらなければ保存しない。`insert` は全部の列を書くので、取り消しで同じ UUID の行が戻る。
  3. 書き込みと知らせ: BookmarkStore の保存 13 か所とビューアの 5 か所を、保存・知らせ・組み直しの有無で並べた。知らせを出さない書き込みは
     2 つではなく 3 つだった(`reloadBookmarks` の振り直し ―― 壊し方の探しの表に足した)。
  4. 名前の変わる所が文書・規約に書かれていないか: `resolveKeys(persists: true)` は CLAUDE.md・docs/07・規約 COD-57 に出るので、名前と引数を
     残す形に直した(規約を書き換えない)。`deleteAllBookmarks()` を挙げるビューアのコメントを直すことを表に書いた。
  5. CLAUDE.md の決まり: シークレットウインドウ・その場限りの本(書かない)、シークレットフォルダ、取り消し(同じ UUID)、移動の知らせ
     (取り消しの控えの付け替え)、コレクション機能の OFF(ブックマークは関わらない)、保存データの書き出し・取り込み、スキーマ(変えない)、
     ページの鍵の付け替え、メニューの値の写し(`currentBookmarksRevision` は今のまま進める)、メインの重さ ―― どれも表の行か、変わらない理由がある。
- 段 2a の差分の点検(2026-12-14、自分で。コミットの前):
  1. 窓口の外の `Bookmark`: アプリでは `QooViewerApp.modelTypes`・`ItemRecords.migrateIfNeeded`(読むだけ)・`BookmarkRow.makeModel` の 3 か所だけ
     (`git grep` で確かめた)。テストでモデルに触れるのは、窓口自身のテスト(保存されたか・旧列が残るか・1 万行)と移行のテストだけ。
  2. 書く口ごとの保存・知らせ・組み直し: BookmarkStore の書く口(付け替え・鍵の直し・振り直し・追加 2・名前の変更 3・削除 4・書き戻し)は
     どれも保存(`flush` か即時の `insert`/`update`/`delete`)→ `rebuildGroups` → 知らせ。ビューアは開くとき(次のコマで知らせ)・読み直し・
     目次の取り込み(積んで `flush` 1 回)・追加(即時の保存。記録の登録も同じ保存に乗る)。
  3. 値になって変わる所: 古い値を持ったまま書く所は id で引き直す(名前の変更・一括リネーム・削除・書き戻しの比べ)。値で比べる所
     (`onChange(of: viewModel.bookmarks)`)は、同じ行の名前の変更でも発火するようになる ―― メニューの一覧の名前が以前は観察で変わっていたのと
     同じ結果。テストの値の読み直し 3 件(以前は参照で、書いた後の値が見えていた)を直した。
  4. 知らせの繰り返し: ビューアの振り直しの知らせを、並びの違うほかのビューアが読むと書き合って止まらないので、印を付けてほかの
     ビューアは読み飛ばす(壊し方の探しの表)。BookmarkStore は知らせで組み直すだけで書かない。
  5. メインの重さ: 本を開く・読み直すは本ごとの索引で引く(以前は全件のフェッチ)。表の最初の読み込みは 1 万行で約 150 ms(手元、テストの記録)で、
     以前もストアが起動時に全件を読んでいた。`currentEntries` の全件なめは利用者の操作 1 回に 1 度。
  6. シークレットウインドウ・その場限りの本: `resolveKeys(persists: false)` は書かず、表示は値の写しへ番号を入れる。目次の取り込みはメモリの上だけ。
     追加は `skipsPersistence` で止まる(既存のテスト)。
  7. 確かめた結果: 全テスト 2448 件、`check-all.sh`、Release(警告をエラー扱い)のビルドが手元で通った。
  コミットは 10e8630d(この点検の対象)。
  台帳の表のコミット e2c4a034: アプリのコードは変えていない。CI 49207172759 の材料から作った表で 7 つの表の差が 0、`check-all.sh` が通った。判定は移した 44 件(宣言)と、新しい口の本体を読んで決めたもの(上の段 2a の差分)。
- 段 2a の CI: run 49211945067(e2c4a034)が 3 つのジョブとも成功(49207172759 は台帳の表だけで落ちた)。
- 段 2b の差分の点検(2026-12-14、自分で。コミットの前):
  1. 変えたのは `BookmarkStore.reconcileBookIDIfMoved` だけ。行のある候補のパスを全部 `rekeyBooks([元: 今])` へ渡し、窓口の
     `BookRelocationPlan.moves(present:)` が名前の順で最初の 1 つだけを動かす。返す元のパスも名前の順で最初(以前と同じ選び方なので、
     AppState が読書位置を付け替える先と、動いたブックマークの元が同じ)。
  2. 今のパスに行があれば何もしない(以前と同じ入口の判定)。ページの鍵は窓口が書き換え、更新日は進めない(以前も進めなかった)。
  3. 知らせと組み直しは以前と同じ(`"bookID"` と `"oldBookID"`)。保存は `rekeyBooks` の 1 回(以前は `flush` の 1 回)。
  4. テスト: 名前の順で最初のパスだけ動き、残りは元のパスに残る・鍵が付け替わる・更新日が進まない・今のパスに行があれば何もしない
     (BookmarkKeyResolutionTests)。全テスト 2449 件が手元で通った。
  コミットは 5612d466(この点検の対象)。
  段 2b の CI 49215989955: Debug・Release は成功。macOS 27 は台帳の手順だけが落ちた(関数の表の差 2 = `BookmarkStore.reconcileBookIDIfMoved` の
  1 件の鍵の付け替え)。ページの鍵の書き換えが窓口へ移ったので、扱う物から「ページの鍵」が外れた。本体を読み直し、判定は前と同じ
  「比べる,鍵にする」(今のパスと候補を比べ、候補のパスを `rekeyBooks` に渡す辞書の鍵にする)。その材料(Xcode 27.1)で 7 つの表の差 0、
  `check-all.sh` 通過(2026-12-14、手元)。コミットは 473d8df3。
  push する分(5612d466 の後の 473d8df3・20bc0151、HEAD 20bc0151)の点検(自分で): 差分は台帳の関数の表の 1 行(鍵の「ページの鍵」を外し、
  位置の行番号を 332 → 314)と、この文書の記録・引き継ぎだけ。アプリ・テストのコードの変更は無い。表の行は CI の材料で差 0 を確かめた。
- 段 2 の CI: run 49219812703(20bc0151)が 3 つのジョブとも成功(台帳の手順を含む)。段 2 はここで終わり。

段 3前(2026-12-14。計画の点検、自分で):

- 漏れ探し: `BookLayoutSettings`・`PageLayoutOverride`・`PageRotationOverride` を取る所を `git grep` で全部当てた(fetch は LayoutStore の 3 つと
  `ItemRecords.migrateIfNeeded` だけ)。LayoutStore の読みの口 3 つ(`bookLayoutSettings`・`pageOverrides`・`pageRotations`)の呼び出し元を全部開き、
  選び方が「最初」か「最後」か「どれか 1 行」かを表に書いた。ストアの中で全部の行を扱う所(消す・付け替える・鍵を直す)を 6 つ挙げ、1 行に
  絞った口を通さないことを表に書いた(通すと重なった行を取り残し、消した後に古い行が効き始める ―― 新しい振る舞いになる)。
- 新しい振る舞い・状態・まれな場面の分岐を足していないか: 見える変化は決定済みの I10(ページ単位を含む ―― 依頼者「よい」)と I11 だけ。
  重なった行を消す・知らせる処理は足さない。型・状態・口は増えない。
- 機能の決まりを窓口へ入れていないか(R7): 窓口には触れない(段 3 で移す)。
- 計画の規約: 目的・要件・確かめる項目・触る所の全部・数・壊し方の点検・まれな場面・必ず動く場面・範囲外・メインの重さを書いた。UI の変更は無い(PLN-18 は該当しない)。
  実機の検証は無い(PLN-17 は該当しない ―― 重なった行は画面から作れない)。

段 3前 の差分の点検(2026-12-14、自分で。コミットの前):

1. 変えたのは LayoutStore.swift の中だけ(と、テスト・docs/06 の「移動・リネームへの追従」の 2 文)。本ごとの設定の選び方(`settingsByBookID`)、
   外へ出す読みの口(`pageOverrides` は同じページを 1 行に絞る。`pageOverride` はその結果から引く。`overridesByPageKey`・新しい
   `rotationsByPageKey` は更新日の新しい行)、向きの書き込み 2 つ(`setPageRotation` は残す行を読みと同じ行に、`writeRotations`)、
   `reconcileBookIDIfMoved` の `updatedAt = Date()` を外した。型・状態・公開の口は増えていない(`rotationsByPageKey` は private)。
2. 全部の行を扱う所: `repairStalePageKeys`・`clearPageLayoutStates`・`deleteLayoutRow`・`discardPageLayout` を写しの直の読み
   (`overridesByBookID()`)に替えた。`reconcileBookIDIfMoved`・`applyBookRelocation` は以前から写しを直に使う。`pageOverrides(forBookID:)` を
   使い続ける所(ストアの中の 5 か所 ―― 除外の集合・EPUB の取り込みの既存の鍵・`pageOverride`・書き込み 2 つの辞書 ―― と外の読み手)は、
   読む・書く行を選ぶ所で、絞ってよい(計画の表)。
3. テスト(LayoutStoreTests、入れる順 2 通り): 新しい行を読む・書いた値が読む所に効く・行が消えない・消す操作で重なった行も消える・
   付け替えで更新日が変わらない。変更前の LayoutStore で走らせると、ページ単位・向き・付け替えの 3 つが落ちることを確かめた(本ごとの設定の
   テストは変更前でも通った ―― フェッチの順がたまたま新しい行を先に返した。順は決まっていないので、通ったことは変更前が正しい根拠にならない)。
   消す操作のテストは変更前でも通る(絞った口を消す所に使わないことの見張り)。
4. 確かめた結果: 全テスト 2454 件、`check-all.sh`、Release(警告をエラー扱い)のビルドが手元で通った。台帳の表は CI の材料で確かめる。
   コミットは 035b3226(この点検の対象)。
- push する分(20bc0151 の後の 035b3226・5252cad8、HEAD 5252cad8)の点検(自分で): コードの差分(LayoutStore.swift)をコメントを除いて
  読み直し、上の段 3前 の差分の点検の 1・2 と同じ 9 か所だけであることを確かめた。テストの差分は 5 つの足したテストだけ、docs/06 は 2 文、
  5252cad8 は計画書の記録だけ。
- 段 3前 の CI 49228418687(5252cad8): Debug・Release は成功、macOS 27 は台帳の手順だけ失敗(宣言の表の差 1・関数の表の差 3)。その材料(Xcode 27.1)から
  表を直した(手元、未コミット): 足した `rotationsByPageKey` の戻り値の宣言は、対の `overridesByPageKey` の行と同じ「パス・名前と型の規則」。
  宣言を足して走らせ直すと関数の鍵が「パス,ページの鍵|鍵」に決まり、判定は対の行と同じ「鍵にする」(ページの鍵で辞書を作る)。
  `pageRotations(forBookID:)` は本体から「先の行が無ければ」の比べが消えて扱いが「鍵」だけになり、判定は前と同じ「鍵にする」(本の鍵で
  写しを引き、ページの鍵の辞書を返す)。7 つの表の差 0、`check-all.sh` 通過。コミットは ad3133c2。
- push する分(5252cad8 の後の ad3133c2・394349e0、HEAD 394349e0)の点検(自分で): 台帳の表の 3 行(上の行のとおり)と計画書の記録だけ。アプリ・テストのコードの変更は無い。
- 段 3前 の CI: run 49234325930(394349e0)が 3 つのジョブとも成功(台帳の手順を含む)。段 3前 はここで終わり。

段 3(2026-12-14。計画の点検、自分で):

- 漏れ探し: 3 つのモデルを参照する所は CI 49228418687 の材料の索引(main.tsv。型とメンバーの記号の参照、モデルのファイルを除く)で 16 ファイル・
  651 か所・関数 98 と数え、occ.tsv の層 DB の操作で LayoutStore の外が読むだけであることを確かめた(書きは LayoutStore の中だけ)。値を持ち続ける所は
  `git grep` で型の名前を書く所を全部開いて、ビューアの欄 1 つだけと確かめた。テストは索引に無いので `git grep`(14 ファイル)とビルド。
- 窓口の形: 口は足さず、宣言を 2 つ替え(本ごとに何行か・ページの鍵の書き換え)、付け替えの行き先の判定を渡した表の和にする。どれも今の
  LayoutStore の決まり(ページごとに新しい 1 行 ―― 段 3前、本の設定の並びの鍵の書き換え ―― LayoutStore.swift の `relocatePageKeys`、3 つの表の和での
  行き先の判定 ―― `applyBookRelocation`)を窓口へ移すもので、新しい決まりではない。今の 2 つの表(読書位置・ブックマーク)の結果は変わらない
  (3a のテストと既存のテストで確かめる)。
- 新しい振る舞い・状態・まれな場面の分岐: 見える振る舞いは変えない。ビューアの持つ欄を計算した欄にするのは、生きたモデルで見えていた値を
  保つため(持つ値にすると知らせまで古くなる ―― 新しい振る舞いになる)。
- 機能の決まりを窓口へ入れていないか(R7): `layoutBookIDs`・知らせ・差し替えの検知・EPUB の取り込みの決まり・カバーの決まりは LayoutStore に残る。
- 先送り: `QooViewerApp.modelTypes` は段 8、`ItemRecords.migrateIfNeeded` の読みは段 6(段 2 と同じ)。
- 計画の規約: 目的・要件・触る所の全部・数・確かめる項目・壊し方の点検・必ず動く場面・範囲外・メインの重さを書いた。UI の変更は無い
  (PLN-18 は該当しない)。実機の検証は無い(PLN-17 は該当しない)。

段 3 の実装(2026-12-14。差分の点検、自分で。コミット前):

1. 3a(窓口の宣言): `RecordRow` の `holdsOneRowPerBook` を `rowsPerBook: RowsPerBook<Self>`(`.one` / `.onePerPage(ページの鍵の列)` / `.many`、総称の列挙)に、
   `pageKeyColumns` を `relocatePageKeys(_:)` に替えた。`Records.rows` は 3 通りで分け(1 行・ページごとは `Table.newest(of:)` の同じ選び方)、
   `rekeyBooks` は渡した表の本の鍵の和で動かす組を 1 度決めて各表へ当てる。読書位置・ブックマークは宣言を書き替えただけ(書き換える列は同じ)。
   テストは「2 つの表を渡すと、行き先にどちらかの表で行があればどちらも動かない」を足した(表ごとに決めていた前の版ではブックマークだけ動く)。
   ページごとに 1 行の選び方と並びの鍵の書き換えのテストは、その表が窓口に入る 3b に回した(3a の時点ではその宣言を使う表が無い)。
   3a だけの差分は scratchpad の stage3a.patch に控えた(3b と別のコミットにするため)。
2. 3b(移し替え): 値の型 `BookLayoutRow`・`PageLayoutRow`・`PageRotationRow`。モデルの計算した欄はそのまま値の型へ移し、モデルには保存する列と
   `legacyFileNodeIdentifier` だけを残した(スキーマは変えない)。`PageLayoutRow.write` が本かページの鍵の変わったときに `compositeKey` を書く。
   `LayoutStore` は写し 3 つと直し方(挿入・削除・鍵の引っ越し・`relocatePageKeys`・`overridesByPageKey`・`rotationsByPageKey`・`lastSaveErrorMessage`)を外し、
   書き込みは `deferred` で積んで `saveAndNotify` の `rows.flush()` で 1 回保存。外の読み手で型の名前を書いていたのは BookExportViewModel の引数 1 つ
   だけで、ほかはビルドがそのまま通った(欄の名前は同じ)。ビューアの `bookLayoutSettings` は「差し替えを確かめている間は nil、それ以外は LayoutStore から
   引く」計算した欄にし、init の中の 3 か所の読みは `prepared.settings` に替えた(init の途中は計算した欄を読めない。値は同じ)。
3. 書いている途中で見つけた、今と違う所(まれな場面だけ。新しい分岐を足したのは 3 の 1 か所):
   - 開いたときの付け替え(`reconcileBookIDIfMoved`): 本の設定の行が無く、ページ単位の行だけがある所へは動かさず nil を返す(窓口の決まり ―― 3 つの表の和)。
     以前はそれでも動かし、2 冊の行が混ざった。ページ単位の行は本の設定の行と一緒に作られるので、そうなるのは古い不具合の名残だけ。
   - 表紙の元画像の掃除(`sweepOrphanedShelfCoverImages`): 参照が 1 つも無いときは掃除しない(足した分岐)。以前はフェッチの失敗を区別して掃除をやめて
     いたが、窓口は読めなかった表を空として答えるので区別できない。作り直せない絵を隔離しないほうへ倒した。参照の無い画像が残るのは場所だけ。
   - 表紙の分離の移行(`migrateCoverSeparation`): `completed` はいつも true。窓口は読めなかった表を空と答え、保存の失敗を呼ぶ側へ返さない(I1)。
     その回の行が移らないまま済み印が立つのは、読めない・保存できない回だけ。
   - 「すべて削除」(`deleteAllLayoutData`)は `delete(model:)` のまとめての削除から、窓口の行ごとの削除に(結果は同じ。行が多いと遅くなりうる緊急の操作)。
4. 全部の行をなめる所(メインの重さ): `setPageRotation`(向きの表だけ。小さい)、`clearPageLayoutStates` と `repairStalePageKeys`(絞った行で対象が
   あると分かったときだけ。鍵を直すのは開くたびに呼ばれるので、直すものの判定は絞った行 ―― 重なった行は同じページの鍵を持つので同じ集合)。
   本ごとに全部を消す所は窓口の `eraseBooks`(本の索引を引くだけ)。`knownBookIDs` は `layoutBookIDs`(書くたびに保つ)と本の設定の行の本の和にして、
   ページ単位の行をなめない。`allBookLayoutSettings` は本の設定の表(本の数)をなめる。
5. 範囲の外で古くなった記述: BookMetadataStore.swift の `lastSaveErrorMessage` のコメントが「LayoutStore.lastSaveErrorMessageと同じ目的」と書き、docs/12 の
   1 行が `lastSaveErrorMessage` を挙げる。どちらも合意した範囲の外なので触っていない(BookMetadataStore 自身の欄は残っている)。
6. テスト: 3 つの表の保存 → 開き直し、ページごとの選び方(入れる順 2 通り)、3 つの表の付け替え(並び・カバー・表紙の鍵、合成の鍵、更新日、
   1 つの表に行のある行き先へは動かない)、本の設定の旧列が書き換えの後も残る、ビューアが知らせの前にほかの書き手の値を読む(持つ値なら書かない)。
   段 3前 のテストの補助 `storeReading` は新しい窓口で読ませる形に(窓口は表を最初に使うときに 1 度だけ読むので、直に入れた行を見ない)。
   モデルの欄を直に書き換えていた 3 つのテスト(以前の版の行を作る所)は窓口の `update` で書く形に。
7. 確かめた結果: 全テスト 2460 件、`check-all.sh`、Release(警告をエラー扱い)のビルドが手元で通った。台帳の表は CI の材料で確かめる。
   数: LayoutStore 1,487 → 1,268 行、窓口の新しいファイル 318 行(見込み約 200 ―― 本の設定の差分の書き込みが列ごとで長い)、モデル −67 行。
8. 差分の読み直し(コメントを除く): モデル 2 つから消した計算した欄 9 つ(`readingDirectionOverride`・`forcedDisplayMode`・`pageOrderOverride`・
   `isBookLevelSettingEmpty`・`coverCropAnchor`・`hasCoverOverride`・`hasShelfCoverOverride`・`holdsNonExportedData`・`PageLayoutOverride.state`)は、
   `BookLayoutRow`・`PageLayoutRow` に本体を変えずに移っていることを 1 つずつ突き合わせた。読書位置・ブックマークの `relocatePageKeys` は以前の
   `pageKeyColumns` の 1 列の書き換え(nil の鍵は触らない・relocate が nil なら残す)と同じ。`RecordRow` は宣言 2 つの差し替えと列挙の追加だけ。
- push する分(394349e0 の後の 8c181c67・87556626・5a0e080a、HEAD 5a0e080a)の点検(自分で): 8c181c67 は文書だけ(計画書と自動リネームの記録)。
  87556626(3a)は保存しておいた 3a だけの差分をそのまま当てたもので、単独で RecordsTests・BookmarkKeyResolutionTests が通ることを確かめてから
  コミットした。5a0e080a(3b)は、上の 1〜8 で点検した作業ツリーを控えから戻したもの(控えとの差 0 を `git diff` で確かめた)。全体のテスト・
  `check-all.sh`・Release のビルドはこの 2 つを合わせた木で通っている。
- 段 3 の CI 49249256039(5a0e080a): Debug・Release(Xcode 26.6。列挙 `RowsPerBook` の総称も通った)は成功、macOS 27 は台帳の手順だけ失敗。
  その材料(Xcode 27.1)から表を直した(手元、未コミット。すべて自分で判定):
  - ファイルの表: 足した 3 つの行の型(`BookLayoutRow`・`PageLayoutRow`・`PageRotationRow`)を、ほかの窓口のファイルと同じ `B-records` に。
  - 宣言の表(54 足す・30 消す): モデルから移った欄・同じ名前で型だけ変わった宣言は前の行の判定を引き継ぎ、新しい宣言は名前と型の規則か個別に
    (ページの鍵を書き換える閉包 → ページの鍵、`onePerPage`・`stateRaw` → パスでない、`bookIDs(in:)` の戻り値・本の鍵の引数 → パス、
    `replaceShelfCoverImage` の `with:` → パスの部分)。
  - 関数の表(70 足す・51 消す): 移っただけで本体の同じもの(行の型の計算された欄、カバーの書き込み、`prepareBook` など)は前の判定のまま。
    本体の変わったものは読み直した: 写しの辞書を引かなくなり窓口へ渡すだけになったもの(`bookLayoutSettings(forBookID:)`・`pageOverrides`・
    `existingOrNewSettings(for:)`)は「組み立てる・表示する・渡すだけ」、辞書から `pageKey ==` の比べに替わったもの(`setPageLayoutState`・
    `setPageRotation`)は「比べる」、本の鍵の集合を作るもの(`rekeyBooks`・`bookIDs(in:)`・`knownBookIDs`・`allBookLayoutSettings`)と
    ページの鍵の辞書を作るもの(`pageEntriesByKey`・`writePageStates`)は「鍵にする」、`BookLayoutRow.rewritePageOrder` は「比べる,鍵にする」、
    行の型の `init`・`makeModel`・`relocatePageKeys` は「組み立てる・表示する・渡すだけ」、`write(to:changedFrom:)` は既存の行の型と同じ「比べる」。
  - 同定の処置の表(1)と記録の書き手の表(3): `resolveCoverOverride(settings:)`・`applyExternalCover`・`existingOrNewSettings` の 2 つは
    引数・戻り値の型が行の型・`RecordID` に変わっただけで、する事は同じ。鍵だけ新しくして処置・札・操作・時期はそのまま。
  7 つの表の差 0、`check-all.sh` 通過。
- push する分(5a0e080a の後の 4c7ef533、HEAD 4c7ef533)の点検(自分で): 台帳の表 5 つ(上の行のとおり)と計画書の記録だけ。アプリ・テストのコードの変更は無い。
- 4c7ef533 を push し、流した CI 49255674374 は取り消した(利用者の指摘、2026-12-14: コードの変わらないコミットでは CI の材料が前の run と
  同じで、その材料で差 0 を手元で確かめてあるので、流しても同じ比べのやり直しにしかならない)。段 3 はここで終わり。

段 4前(2026-12-14。計画の点検、自分で):

- 漏れ探し: `BookMetadata` の型とメンバーの記号の参照を CI 49249256039 の材料の索引(main.tsv)で全部数えた(アプリ 16 ファイル・関数 57、テスト 11 ファイル)。
  行を取るのは `FetchDescriptor<BookMetadata>` の 2 か所(ストアと `ItemRecords.migrateIfNeeded`)だけ、`@Query` は無い、ストアの外の 13 ファイルは
  ストアが返した行を読むだけ(層 DB の操作が読み)。`updatedAt` の参照はストアの 4 か所と移行の 1 か所だけで、画面・JSON には出ない。
- 新しい振る舞い・状態・まれな場面の分岐: 足さない。変えるのは I10・I11(提案 §10 の 5・6 で依頼者が決めたもの)をメタデータに当てる 2 行だけ。
  段 3前 と違い、メタデータには本の行を全部扱う所が無いので、「全部の行を扱う所は写しを直に使う」の直しは要らない。
- 機能の決まりを崩していないか: `MetadataGenerator` だけが値を作る決まり、読みだけの行の置き換え、消した行の控え(`deletedThisSession`)、
  `allRecords()` の控えの差し替えは触らない。
- 計画の規約: 目的・要件・触る所の全部・数・確かめる項目・壊し方の点検・まれな場面・必ず動く場面・範囲外・メインの重さを書いた。UI の変更は無い
  (PLN-18 は該当しない)。実機の検証は無い(PLN-17 は該当しない)。
- 合意した版(e1bed685)からのこの文書の差分: 「## 合意する段」の書き換え、「## 段 4前 の中身」の追加、この点検の追加、「## 引き継ぎ」の更新(未コミットだった分)。
- 差分の点検(自分で、実装の後): BookMetadataStore.swift は計画の 2 行だけ(`metadataByBookID()` のループの条件、`reconcileBookIDIfMoved` の
  `updatedAt` の 1 行を消してコメントに)。口・型・状態・通知は変わらない。メインの負担は写しを組むときの日時の比べ 1 回だけ(ループの回数は同じ)。
  テストは新しいファイル BookMetadataStoreTests(3 件、うち 1 件は入れる順 2 通り)。docs/06 は段 3前 の 2 文にメタデータを足しただけ。
  手元: 該当のテスト(BookMetadataStoreTests・ExternalMoveTests 22 件)、全体のテスト 2,462 件、`check-all.sh`、Release(警告をエラー扱い)が通った。

## 引き継ぎ(2026-12-14、セッションの切り替え)

**今の状態**(2026-12-14、段 3 の終わり)
- ブランチ `db-commonization`(main から。PR はまだ作っていない)。段 L・P・1・2・3前・3 が終わった。最後の push は 4c7ef533(台帳の表)。
  その上の e1bed685(計画書の記録)と、この引き継ぎの更新のコミットは push していない(次の段のコードと一緒に push する。push は伺う)。
  コードの最後の CI は 49249256039(5a0e080a): Debug・Release 成功、macOS 27 は台帳の手順だけ失敗し、その材料で表を直して差 0。
- 段 3前: 035b3226(コード)・ad3133c2(台帳の表)。レイアウトの重なった行は更新日の新しい行(ページ単位を含む)、付け替えで更新日を進めない。
- 段 3: 87556626(3a、本ごとの行の数とページの鍵の書き換えを行の型に宣言)・5a0e080a(3b、レイアウトの 3 つの表を窓口へ)・4c7ef533(台帳の表)。
- 自動リネームの記録 `docs/plans/auto-rename-watch-start-fix-2026-12-14.md` は 8c181c67 でコミットした(利用者「よい」、2026-12-14)。
- 窓口に入った表: 読書位置(`ReadingStateRow`)・ブックマーク(`BookmarkRow`)・レイアウトの 3 つ(`BookLayoutRow`・`PageLayoutRow`・
  `PageRotationRow`)。形と決まりは「段 1 の中身」「段 2 の中身」「段 3」、docs/06「行の窓口」。

**次の手**
- 次は「## 段の一覧」の段 4前(メタデータの I10・I11 だけを今のストアの上で入れる。別のコミット)、その後に段 4(メタデータを窓口へ)。
  どちらもまだ中身を書いていない。段 3前・段 3 と同じ順で進める:
  1. 今の扱いを開いて確かめる(A1。`BookMetadataStore` と、`BookMetadata` を直に触る所。段 4 の数は「## 数」の表で 14 ファイル・45 関数だが、
     段 P の材料から数えた値なので、最後の CI の材料(49249256039)の台帳で数え直す)。
  2. 計画に「段 4前 の中身」(今の扱い・変えること・触る所の全部・数・確かめる項目・壊し方の点検)を書き、「## 合意する段」の段・範囲を書き換え、
     「## 自分での点検」に計画の点検を書く。
  3. 利用者に合意を伺う(1 項目ずつ)→ 関門の `agree --plan` → 実装 → 手元の確かめ(該当のテスト・全テスト・`check-all.sh`・Release)
     → 差分の点検を「## 自分での点検」に → コミット(伺う)→ push 前の点検(HEAD のハッシュ)→ push と CI(伺う)→ 台帳の表を CI の材料から直す
     → 台帳の表のコミット(伺う。CI は流さない)。
- メタデータは「置き換えてよい行」(`MetadataGenerator` が作り直す行)を持つので、段 4 では宣言が 1 つ増える見込み(「## 段の一覧」の段 4)。
  `MetadataGenerator` 以外が書かない決まり(CLAUDE.md の Metadata の段落)を崩さない。

**作業の決まり(このブランチで踏んだもの)**
- 台帳の表・文書だけのコミットでは CI を流さない(利用者の指摘、2026-12-14)。コードが変わらなければ CI の材料は前の run と同じなので、
  その材料での `build-ledger.sh` の差 0 と `check-all.sh` で終わりにする。CI を流すのはコードを push するときだけ。
- 関門: コードの書き換えは「## 合意する段」の範囲の中だけ。`git add` と `git commit` は別の Bash で、未ステージのコードの変更があると
  commit を拒む。push は HEAD の短いハッシュを「## 自分での点検」に書いてから(作業ツリーの文書を読む)。
- このブランチへの push では CI が走らない。`gh workflow run build.yml --ref db-commonization` で走らせる。
- CI の Release は Xcode 26.6(-O)。総称のクラスの合成された deinit でコンパイラが落ちたことがある(e3e6b665)。手元は Xcode 27 だけなので、
  窓口に総称の型を足したら CI の Release で確かめる。
- 台帳の表は、CI の macOS 27 のジョブの artifact `resource-ledger` から作る:
  `gh run download <run> -n resource-ledger -D <scratchpad の空のフォルダ>` → `scripts/ledger/build-ledger.sh <そのフォルダ> <scratchpad の出力先>`。
  宣言(path-decls)を先に判定して走らせ直すと、関数の鍵(扱いの印が鍵に入る)が確定する。窓口のファイルの札は `B-records`。
  差分の全文は出力先の `check.log`(「表に無い」「今は無い」の組)。関数の鍵は `USR|扱いの印|操作` なので、本体の扱いが変わると同じ関数でも
  鍵が変わる ―― 名前で前の行と組にし、本体が同じなら前の判定を引き継ぎ、変わったものは読み直して判定する(判定の語は表の既存の 6 つ:
  「扱わない」「組み立てる・表示する・渡すだけ」「比べる」「揃える」「鍵にする」「同定の素材を使う」と、後ろの 4 つの組み合わせ)。同定の処置・記録の書き手の表は、
  型が変わっただけなら鍵だけ書き換える。表の行は並びを崩さず、消す行を消して足す行を鍵の順の位置へ入れる(全体を並べ直すと差分が膨らむ)。
  段 3 の判定の実例は「## 自分での点検」の「段 3 の CI 49249256039」。
- 負荷で出るテストの失敗の再現: `build-for-testing` の後、`yes > /dev/null` を 20 本走らせて `test-without-building -only-testing:'<対象>' -test-iterations 30
  -run-tests-until-failure`(全部を手前で走らせる。ダイアログの見張りは裏での実行を止める)。終わったら `pkill -x yes`。
- 使い捨ての作業ツリー `.claude/worktrees/db-a2`・`db-proto`(段 P と試作に使った)が残っている。消すのは利用者に伺ってから。

## 未決

なし
