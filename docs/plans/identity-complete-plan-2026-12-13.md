# 同定・追従の共通部品: 残りを一度に仕上げる計画(2026-12-13)

依頼(2026-12-13): メモリと CLAUDE.md を読んで引き継ぐ。**段に分けて合意を取り直すのはやめ、最後まで一気に実装する。**
前提の設計は `identity-minimal-design-2026-12-13.md`(段 A は済み、§3 の残り = A-2・B・C-1・C-2・C-3)と、合意済みの再設計
`file-identity-library-design-2026-12-08.md` §9、要件の正典 `file-identity-investigation-2026-12-09.md` の R1〜R12。

目的(1 文): ファイル・フォルダの同定・追従の処理を、機能を知らない 3 つの窓口(A 場所の鍵・B 実体の事実・C 記録と状態)へ吸収し、
各機能が自前で持つ綴りの揃え・リンクの解決・ブックマーク・inode・ボリュームの写しと判定をなくす。見える振る舞いは「見える振る舞い」の節の分だけ変わる。

進め方: 合意は 1 回。コミットは中の段(A-2 → B → C-1 → C-2 → C-3)ごとに分け、段ごとに全体のテストと `check-all.sh` を通す。
途中で止めて合意を取り直さない。点検は最後に 1 回(関門の push 前の点検)。PR は最後に 1 本、コミットは段ごとに読める形で積む。

## 要件

- R1: 場所を文字列だけで比べる所のうち段 A で回したもの(`MountTable.normalized` だけで比べる所、`FileSystemChange` の照合、`FileCutClipboard.spellings`、`FileBrowserTreePath`・`isHomeTreeRoot`・`MangaBook.isTemporaryCopy`・`TemporaryCopyRegistry.key`)を `PlaceKey` で比べる。記録・返す綴りは元の綴りのまま(鍵で比べ、綴りは書き換えない)。
- R2: 実体に触れる同定の素材(リンクの解決 4 系統、ボリュームとマウントの判定、ファイル番号を読む 4 か所、ディスク上の綴り)を窓口 B の 1 か所に集め、付録の B の 33 関数をその口に置き換える。止まる所(遠いボリュームの手前・読んでよいか)は呼び出し元が今の制約を渡す。
- R3: 1 つのファイル・フォルダにつき同定の記録を 1 つにし(窓口 C)、行ごと・設定ごとの写し(本の 4 つの行のブックマーク・inode・ボリューム、`BookCollection.autoFolderVolume`、`AutoRenameTarget` のボリューム・ブックマーク、`FolderSettingBookmarks`、履歴・最後の本・最後のフォルダのブックマーク)を記録へ移す。行の列は読み書きをやめるだけで残す(スキーマは変えない)。
- R4: 在るかの判定(付録の C の判定 21 種)を窓口 C の `status` 1 本にし、答えは 7 通り(在る・無い・ゴミ箱の中・ボリュームが繋がっていない・応答しない・権限が無い・場所を確定できない)+ 在る場所。各機能は今の自分の扱い(淡色・掃除・尋ねる・開く)へ写すだけにし、扱いは変えない。
- R5: アプリの外の移動の検出(コレクションの実在確認・`ExternalMoveSweeper`・Edit Metadata・`FolderSettingBookmarks.movedFolders`・自動リネームの移動の提案・同期フォルダの `relocateFoundLocations`)を窓口 C の 1 本の知らせへまとめる。受け手は今の付け替え(`BookRecordRelocator` と各設定の `relocate(using:)`)だけ。いつ確かめるか(契機・範囲)は今のまま。
- R6: シンボリックリンクを通して登録したものは、今と同じく、実体を移しても同じ本・同じフォルダに見える。記録した綴りを実体のパスへ書き換えない(合意済みの R5・R9)。
- R7: メインで I/O をしない・メインで全件を回さない・保存を件数ぶん走らせない(CLAUDE.md)。窓口の重い口は `FileIO` か記録の持ち主のアクターの上。
- R8: 各段で、前より型・入口・知っていないといけない決まりの数を増やさない。増えたら止めて形を見直す(M/commonization-rules)。数は段の終わりにこの文書へ書く。
- R9: 台帳(`scripts/ledger/tables/*`)を CI の資料から更新し、差 0 にする。

## 見える振る舞い

変わるのは、本当に同じ項目を指す綴りの組で「違う」が「同じ」になる所と、記録が 1 つになったことで、ある機能で直った手がかりが他の機能にも効く所だけ。
- 別の綴り(`/private/var`・`/System/Volumes/Data` の頭など)で届いたアプリの中の移動・リネームにも、本の保存データ・設定が追従する(段 A の §4.5 の最後の行)。
- 本を開いて手がかり(ブックマーク)が新しくなると、その本のコレクションの行・履歴の行も同じ手がかりを使う。開いたことのある本が、コレクションで「見つからない」のまま残ることが減る。
- 上のほか、文言・ダイアログ・淡色の条件・掃除の対象・いつ何を確かめるか・性能は変えない。

## 窓口の公開の形(機能から見えるのはこれだけ)

| 窓口 | 型 | 口 | 触れるもの |
|---|---|---|---|
| A 場所の鍵(済み) | `PlaceKey`・`PlaceKey.Candidate` | `init`・`==`・`isAtOrUnder`・`isAtOrUnder(anyOf:)`・`spelling(of:)`・`respell` | 文字列だけ |
| B 実体の事実 | `ItemFacts`(ボリュームの UUID・マウント先・ローカルか・ファイル番号・デバイス・フォルダか・大きさ・変更日時・作成日時) | `ItemFacts.read(_:followsLink:)`・`ItemFacts.isSameEntry(_:_:)`・`ItemFacts.resolvingLinks(_:parentsOnly:mayRead:)`・`ItemFacts.onDiskSpelling(_:)`。ボリュームの一覧は今の共通部品 `MountTable` のまま | ファイルとボリューム。すべて `nonisolated` でブロッキング(呼び出し元が `FileIO` の上で呼ぶ。今と同じ) |
| C 記録と状態 | `ItemStatus`(7 通り + 在る場所)、`ItemAccess`(開く URL とスコープの終わり) | `ItemRecords.register(_:key:owner:)`・`keep(_:owner:)`・`status(of:)`・`open(_:purpose:)`・`relocate(using:)`・知らせ `ItemRecords.foundMoves`(1 本) | 記録(持ち主のアクターの上)、ブックマークの解決とファイルの確認(`FileIO` の上) |

- `key` は機能が今持っている鍵(本なら `bookID`、設定なら登録したパス)。記録は鍵の `PlaceKey` で引く。機能の鍵の決め方は変えない(合意済みの §10、L7 は範囲に入れない ―― 鍵の決め方を変える振る舞いの変更なので)。
- `owner` は機能が付ける札(文字列)。窓口は札の意味を知らない。`keep(_:owner:)` は「この札の鍵はこれで全部」を渡す口で、どの札にも残っていない記録を消す。今の `FolderSettingBookmarks.sync(paths:)` の決まりをそのまま全員へ広げたもの。
- 記録の置き場所(2026-12-13 見直し、利用者の合意): **共用のストアに記録の表(`ItemRecord`)を 1 つ足す**。当初は別ファイルのストアを `@ModelActor` が持つ案だったが、DB 操作は別の作業で作り直す前提で比べ直した ―― 機能の行が記録を指す形・記録と行の書き換えが 1 回の保存で済むこと・スキーマ/移行/世代/作り直しの道が 1 組で済むこと・作り直しで 2 つ目の DB を戻す手間が無いことで共用が勝つ。分離の利点に挙げた「メインの外から触れる」「古いビルドに消されない」は今の SwiftData の作りの事情で、記録だけを分ける理由にならない。守ること: 機能に `ItemRecord` を見せない(窓口の値の型と関数だけ)、口は async(中が今は mainContext でも、作り直しで呼び出し元が変わらない)、メインで全件をなめない、`StoreSchemaGuard` に世代を足し使い捨てストアで開き直しのテスト。保存データの書き出しには入れない(セキュリティスコープ付きのブックマークは書き出さない決まり)。`owner`/`keep` は、行が記録を参照する形(作り直しで入る)までのつなぎ: 札ごとに起動時の 1 か所だけが呼ぶので、作り直しでは呼び出しを消すだけで済む。
- 移行: 起動後に 1 回、4 つの行・設定・履歴の今の写しから記録を作る(値の写しだけでファイルに触れない)。行の取り出しは今の実在確認と同じく値へ写してからアクターへ渡す。テストのホストでは走らせない(`isRunningTests` かつ `UserDefaults.standard` のとき。M/launch-work-runs-in-test-host)。

## 段(1 回の合意の中で、この順にコミットする)

| 段 | 中身 | 吸収する既存の扱い(付録は `identity-minimal-design-2026-12-13.md`) | 要件 |
|---|---|---|---|
| A-2 | `MountTable.normalized` だけで比べる所(30 ファイル・90 か所)を `PlaceKey` で比べる。`FileSystemChange.relocatedPath` は鍵で比べ、新しい綴りは元の綴りから作る(`PlaceKey.respell`)。`FileCutClipboard.spellings`・`FileBrowserTreePath`・`isHomeTreeRoot`・`isTemporaryCopy`・`TemporaryCopyRegistry.key` | 段 A §4.6 で回した組 | R1・R9 |
| B | `ItemFacts` を作り、リンクの解決 4 系統(`FileBrowserLinkResolver.walk`・`resolvedWithoutTouchingRemoteVolumes`・`realpath`・`resolvingSymlinksInPath`)、ファイル番号を読む 4 か所(`FileNodeIdentifier.current`・`FileIdentity.of`・サムネイルの鍵・`StagedFileSource.key`)、ボリュームの判定(付録の B)を置き換える。`AutoFolder.canonical`・`pathRespeller`・`RootSpellings`・`checkNotInsideSource` もここ | 付録の B の 33 関数 | R2・R7・R9 |
| C-1 | `ItemRecords` を作り、行・設定・履歴の写しを記録へ移す(移行を含む)。書く所(`sourceFacts`・`BookRowAnchors`・各ストアの登録)は `register` を呼び、列へは書かない。消す所は `keep` で札の鍵を渡す | 付録の C のうちブックマークを作る所(`makeBookmark`・`prepareRecord`・`record(url:)`・`remember`・`volumeAndBookmark`・`externalCoverBookmarkData`・`makeBookmarkData`・`sync(paths:)`) | R3・R6・R7・R9 |
| C-2 | `status` と `open` で付録の C の判定を置き換える(`BookLocationResolver.resolve`・`BookExistenceProbe`・`LastBookPresence`・`RecentFilesStore.probeForOpening`・`StoredBookLocator`・`BookURLResolver`・`syncFolderStatus`・`AutoRenameTargetProbe.availability` ほか)。各機能の写し方は今の答えと 1 対 1 に対応させる(下の表) | 付録の C の判定 21 種 | R4・R6・R7・R9 |
| C-3 | 外の移動の検出を `status` の中の 1 か所にし、見つけた移動を `foundMoves` 1 本で `AppStores` へ渡す。受け手は `BookRecordRelocator` と各設定の `relocate(using:)`(今と同じ)。`onBooksFoundAtNewPaths`・`ExternalMoveSweeper` の判定・`movedFolders`・`relocateFoundLocations` を消す | 付録の C の検出 | R5・R6・R9 |

C-2 の答えの写し方(各機能の今の答えを変えない):

| `ItemStatus` | `BookLocation`(コレクション) | 履歴・最後の本 | 同期・自動リネームのフォルダ |
|---|---|---|---|
| 在る(記録した場所) | `found` | 開ける | 在る |
| 在る(別の場所 = 動いた) | `found`(+ C-3 の知らせ) | 開ける(今と同じく解けた先) | 在る(+ C-3 の知らせ) |
| ゴミ箱の中 | `missing`(今と同じ) | ゴミ箱の中 | 何もしない(今と同じ) |
| 無い | `missing` | 見つからない | 削除の候補 |
| ボリュームが繋がっていない | `volumeUnavailable` | 繋がっていない | 何もしない |
| 権限が無い・場所を確定できない | `unreachable` | 見つからない(今と同じ文言) | 何もしない |
| 応答しない | `unreachable` | 今の期限切れの扱い | 何もしない |

## 入れないもの

- 鍵の決め方の変更(別の綴りで開いても同じ鍵、合意済みの §10 の L7)。振る舞いの変更で、この計画の「見える振る舞い」に無い。
- 判定の契機・範囲を広げること(ネットワークの共有の期限付きの追跡、確定できない記録をまとめて確かめ直す入口 ―― 調べた結果の R12(a)・(c) のうち今のアプリに無い部分)。共通化の中で新しい振る舞いを作らない(M/commonization-rules の 1・5)。
- 許可のブックマーク(`FolderAccessStore`)。許可で、同定ではない(段 A の設計 §2 の 3)。
- 行の列を消すこと(スキーマの変更)。読み書きをやめるだけ。
- UI の直し、Debug の口、まれな場面の分岐。レビューの指摘が自分で作った振る舞いから来ていたら、その振る舞いを外す。

## テスト

- 段ごと: 全体のテスト(`xcodebuild … test`)と `scripts/ci/check-all.sh`。警告ゼロ。
- A-2: 別の綴り(`/private/var`・データ側の頭・NFD)で届いた `FileSystemChange` が付け替わり、返る綴りが元のままであること。
- B: リンクの解決が 4 系統の今の答えと同じこと(止まる所・`/private`・段の上限)、ファイル番号の 4 か所の今の答えと同じこと。
- C-1: 移行の前後で、各機能が受け取るブックマーク・ボリュームが同じこと。`keep` で札の鍵から外れた記録が消え、他の札が持つ記録は残ること。1 万件の移行とメインの時間(M/main-thread-cost-check-per-function)。保存 → 閉じる → 開き直す(使い捨てのストア)。
- C-2: 上の写し方の表の各行(コレクション・履歴・最後の本・同期・自動リネーム)で、今の答えと同じであること。今の `BookLocationResolver` のテスト・同期の見直しのテストはそのまま通す。
- C-3: 外の移動を 1 か所で見つけ、本の 4 つのストア・各設定・記録が 1 回で付け替わること(今の `ExternalMoveTests` を通す)。

## 調べた結果

- `docs/plans/identity-minimal-design-2026-12-13.md`(付録の 131 関数と引き取り先、段 A の結果と分かったこと)
- `docs/plans/file-identity-investigation-2026-12-09.md`(要件 R1〜R12)
- `docs/plans/file-identity-library-design-2026-12-08.md` §9・§10(合意済みの再設計)

## 合意する段

- 段: 同定・追従の共通部品 残りを一度に(A-2・B・C-1・C-2・C-3)
- 範囲: qooViewer/App/*, qooViewer/Models/*, qooViewer/Services/*, qooViewer/ViewModels/*, qooViewer/Views/*, qooViewerTests/*, docs/plans/identity-complete-plan-2026-12-13.md, docs/plans/identity-minimal-design-2026-12-13.md, docs/06-persistence.md, docs/10-*.md, docs/14-library-collections.md, docs/15-file-browser.md, docs/16-resource-ledger.md, CLAUDE.md, scripts/ledger/tables/*, scripts/ci/api-bans-allow.txt
- Bash: 許す

## 自分での点検

- 漏れ探し: 対象は台帳の付録(131 関数)と段 A の §4.6 で回した組から引いた。写しを持つ所は台帳の path-decls のボリュームの同定とブックマークの列から引いた(段 A の設計 §1 の 4)。`grep` で数えた今の使用: `.bookmarkData` 33 ファイル・82 か所、`fileNodeIdentifier` 18・120、`volumeUUID` 22・89、`BookLocationResolver` 15・41、`MountTable.normalized` 30・90、`BookmarkResolution.` 14・29。
- 新しい振る舞いを作っていないか: 「見える振る舞い」の 2 行は、本当に同じ項目を指す綴りの組(段 A と同じ考え方)と、同じ本の手がかりが 1 つになった結果だけ。判定の契機・範囲は広げない(「入れないもの」)。
- 入口の数: 機能から見える口は A 7・B 4・C 5 + 知らせ 1。今の判定 21 種・検出 6 役・ブックマークを作る所 8 か所・リンクの解き方 4 系統・ファイル番号の読み方 4 か所を置き換えるので、前より減る。
- メインの負担: C の口はすべて async で、重い所はアクターか `FileIO` の上。移行と `keep` の鍵の取り出しは、今の実在確認と同じく値の写しをメインで 1 回作るだけ(1 万件で測ってこの文書に書く)。
- 札(`owner`)は、今の `FolderSettingBookmarks.sync(paths:)` と同じ「全部の鍵を渡す」形にした。「記録を引く所を足したら掃除の一覧にも足す」手で保つ一覧(PR #5 の失敗)にならないよう、札ごとに鍵の全部を渡すのはその札の持ち主 1 か所だけにする。

## 未決

なし
