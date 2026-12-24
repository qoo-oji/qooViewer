# 2026-12-18 のブランチ全体のレビューの指摘の修正

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 直すのは振り分けの表(.claude/plans/branch-review-triage-2026-12-18.md)で「直す」にした 1a・1b・3・4b・5・6c・6d だけ。範囲外の 2・6a・A は、その箇所に範囲外と理由のコメントを書き、動きは変えない。.claude/rules/windows-menus-appearance.md の「local ones stay synchronous」を今の形(ローカルも裏で解決)に直す |
| 2 | ホームのインスペクタのメタデータの欄は、規則の設定ファイルを読み終えてから読み込む(`MetadataRulesStore.isLoaded`)。読み込むまで欄は淡色(押せない)、焦点の頼みは読み込んだ後に受ける。書かないのは今の `didLoad` の止め |
| 3 | 規則のストアは、読み終える前の規則の変更を断って理由を返す(規則の変更はすべて `setRulesDiff` を通る。`applyLoaded` は読み込みを効かせる前に `isLoaded` を立てる)。読み終える前の `save` は書かない(`clearLegacyExcludedFolders` は読む前は一覧が空で書かない)。状態 `savesAfterLoading` と Debug だけの assert は外す。`stamps` は外から書けなくする(書く所が無い) |
| 4 | 木を降りる一覧(`readdir`・`contentsOfDirectory` の読み方)は再帰せず、A3-3 と同じ明示の積み上げで辿る(フォルダの名前を読み終えて閉じてから項目を出す。開いているフォルダは読む間の 1 つだけ)。出す項目の顔ぶれと順・中止の確かめ・根と子の失敗の扱いは今と同じ。降りない一覧は今と同じく読みながら出す(`.stop` で残りを読まない) |
| 5 | corpus.json の移し替えは、表が空でなくても表に無い本の行だけを足す(先に書かれた行は変えない) |
| 6 | 置くための一時の項目の残りの片付けは、名前の頭と UUID が合えば拡張子を問わない |
| 7 | `FileCopyEngine` の CLONE 無しのやり直しは戻り値で表し、`copy` の中の届かない `catch`(`.ioError` へまとめる)を無くす。動きは変えない |
| 8 | `ItemInfo.fill` の字下げを直す |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(--count、HEAD f1b54f8d から) | 行 +136 −95 = +41・型の宣言 +2 −1 = +1(やり直しの合図の型 → `Attempt`、足す: 積み上げの 1 段 `Frame`)・func +6(`forEachDirectoryEntry`・`offer`・`entries`・`children`・`descends`・`Frame.next`)。増えるのは再帰を明示の積み上げにした所(降りない一覧は読みながら出す道を残した)とインスペクタの待ち。依頼者が同意(2026-12-18「よい」) | 無し | 無し | 無し |
| 2 | 規則は組み立ての中で同期に読んだので、インスペクタはいつも読んだ規則で提案を作る(ブランチ: 読み終える前に開くと同梱の規則で提案・巻の読み直しを作り、確定でその値を書く) | 読み終えてから欄を読み込む(main と同じ値) | 保存データ(メタデータ) | ホームのインスペクタ | docs/06-persistence.md:145 |
| 3 | 読み終える前の変更は起きない(同期に読んだ)(ブランチ: Debug は assert で止まり、Release は読んだ中身で黙って上書きする。今の呼び出し元からは届かない) | 断って理由を返す(「メタデータの規則をまだ読み込んでいます」) | 保存データ(規則の設定ファイル) | 無し(今の画面からは届かない) | docs/06-persistence.md:145 |
| 4 | corpus.json は組み立ての中で同期に移した(ブランチ: 移す前に母体の行が 1 行でも書かれると、移さずにファイルを消す) | 表に無い本の行を足してからファイルを消す | 作り直せるデータ(メタデータ生成の母体) | 無し | docs/06-persistence.md:32 |
| 5 | 片付けるのは書き出し 3 形式の拡張子だけ(ブランチ: zip も) | 拡張子を問わない(画像・JSON の保存の残りも) | ファイル(出力先の隠しの一時ファイル) | 無し | docs/08-export-and-import.md:53 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 木を降りる一覧 | 再帰(`walkWithReaddir`・`walkWithContents`)/ Foundation の列挙器(`walkWithEnumerator`)/ main の自前のスタック(`DatalessFiles`・自動リネームの控え) | 自前のスタック・再帰 | 0・2 | 自前のスタック | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyRetryingWithoutCloning |
| qooViewer/Services/FileSystem/Listing.swift | children |
| qooViewer/Services/FileSystem/Listing.swift | descends |
| qooViewer/Services/FileSystem/Listing.swift | forEachDirectoryEntry |
| qooViewer/Services/FileSystem/Listing.swift | offer |
| qooViewer/Services/FileSystem/Listing.swift | entries |
| qooViewer/Services/FileSystem/Listing.swift | forEachItem |
| qooViewer/Services/FileSystem/Listing.swift | next |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | savesAfterLoading |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | stamps |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | takeFocusRequest |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | applyLoaded |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | save |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | setRulesDiff |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | body |
| qooViewer/Services/FileSystem/ItemInfo.swift | fill |
| qooViewer/ViewModels/FolderAccessStore.swift | reloadInBackground |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateCorpus |
| qooViewer/Services/FileSystem/Volumes.swift | readVolumeNames |
| qooViewer/Services/CollectionCoverExtractor.swift | migrateShelfCoverSeparation |
| qooViewer/Resources/Localizable.xcstrings | (ファイルの先頭) |
| qooViewerTests/FileOperations/LaunchAndTerminationFileWorkTests.swift | rulesAreNotChangedBeforeTheFileIsRead を足す |
| qooViewerTests/ItemInfoTests.swift | deepTreesAreWalkedOneFolderAtATime を足す |
| qooViewerTests/BookExportViewModelTests.swift | staleTemporaryFilesAreSweptFromTheDestination に画像の残りを足す |
| qooViewerTests/BookListRowsTests.swift | corpusMovesIntoRowsOnce を corpusMigrationAddsOnlyMissingBooks に変え、2 回目の期待を表 2 の 4 に合わせる |
| qooViewerTests/LibraryImportTests.swift | metadataRulesRoundTrip が規則を変える前に読み終えるのを待つ |
| .claude/rules/windows-menus-appearance.md | (ファイルの先頭) |
| scripts/ledger/tables/identity-dispositions.tsv | `isPlacingLeftover` の行を外す(拡張子を読まなくなった) |
| docs/06-persistence.md | (ファイルの先頭) |
| docs/08-export-and-import.md | (ファイルの先頭) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1 | deepTreesAreWalkedOneFolderAtATime(--count で数えた) | CI |
| 2 | (自動のテスト無し。表 7) | 無し(表 7) |
| 3 | rulesAreNotChangedBeforeTheFileIsRead(読み終える前の変更は理由を返して何も変えず、読み終えた後の中身はファイルのまま) | CI |
| 4 | corpusMigrationAddsOnlyMissingBooks(先に行がある本はそのまま、無い本は足し、ファイルは消える。既存の corpusMovesIntoRowsOnce の名前を変え、2 回目の「移さない」の期待をこれに変えた) | CI |
| 5 | staleTemporaryFilesAreSweptFromTheDestination(既存に画像の残りを足す) | CI |
| 木を降りる一覧 | deepTreesAreWalkedOneFolderAtATime(深さ 300 の木を、readdir と contentsOfDirectory の両方で全部、再帰のときと同じ順で出し、開いている記述子の数が深さで増えない) | CI |
| 木を降りる一覧 | listMatchesEachExistingReading(既存。顔ぶれが今と同じ) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 表 2 の 2 は自動のテストも実機の確かめも置かない | インスペクタは View の中の状態で、確かめのテストの口が無い。起きるのは起動から規則を読み終えるまで(ファイル 1 つの読み込み)の間だけで、手で開いて再現できる長さではない。変えるのは `onAppear` の条件・`onChange(of: rulesStore.isLoaded)`・欄の淡色の条件・焦点の頼みを受ける条件で、書く所(`commit`)は今も `didLoad` で止まる |
| 範囲外 | 振り分けの表の 2・6a・A | .claude/plans/branch-review-triage-2026-12-18.md |
