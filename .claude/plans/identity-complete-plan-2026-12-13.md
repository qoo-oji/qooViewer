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
- レビューの見送りの見直し(2026-12-13、依頼者の決定「修正を見送ったものを再検討して。元の実装がおかしい可能性も考慮して、適切な実装に整えることが期待」。
  `.claude/plans/identity-review-triage-2026-12-13.md`「見送りの見直し」)で、`main` の誤った答えを直す:
  - ブックマークを持たないコレクションの本は記録したパスで判定する(在れば開け、表紙も作る。無ければ「見つかりません」)。
  - 許可の外で見えないコレクションの本は `unreachable`(上の写し方の表どおり。`main` は `missing` で掃除の候補にしていた)。
  - 同期フォルダのブックマークが許可の外の場所を指すときは、削除の候補にしない(`noPermission`)。
  - UUID を記録したネットワークのボリュームの本を「繋がっていない」と言わない(繋がりはマウントの一覧で見る)。
  - 記録したボリュームが繋がっていない本は、保存データの実在確認・編集ウインドウ・書き出し・履歴でも、記録したパスに触らない
    (「分からない」/「繋がっていません」。同じパスに付いた別のディスクを確かめない)。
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

- `.claude/plans/identity-minimal-design-2026-12-13.md`(付録の 131 関数と引き取り先、段 A の結果と分かったこと)
- `.claude/plans/file-identity-investigation-2026-12-09.md`(要件 R1〜R12)
- `.claude/plans/file-identity-library-design-2026-12-08.md` §9・§10(合意済みの再設計)

## 合意する段

- 段: 同定・追従の共通部品 残りを一度に(A-2・B・C-1・C-2・C-3)
- 範囲: qooViewer/App/*, qooViewer/Models/*, qooViewer/Services/*, qooViewer/ViewModels/*, qooViewer/Views/*, qooViewerTests/*, .claude/plans/identity-complete-plan-2026-12-13.md, .claude/plans/identity-minimal-design-2026-12-13.md, docs/06-persistence.md, docs/10-*.md, docs/14-library-collections.md, docs/15-file-browser.md, docs/16-resource-ledger.md, CLAUDE.md, scripts/ledger/tables/*, scripts/ci/api-bans-allow.txt
- Bash: 許す

## 自分での点検

- 漏れ探し: 対象は台帳の付録(131 関数)と段 A の §4.6 で回した組から引いた。写しを持つ所は台帳の path-decls のボリュームの同定とブックマークの列から引いた(段 A の設計 §1 の 4)。`grep` で数えた今の使用: `.bookmarkData` 33 ファイル・82 か所、`fileNodeIdentifier` 18・120、`volumeUUID` 22・89、`BookLocationResolver` 15・41、`MountTable.normalized` 30・90、`BookmarkResolution.` 14・29。
- 新しい振る舞いを作っていないか: 「見える振る舞い」の 2 行は、本当に同じ項目を指す綴りの組(段 A と同じ考え方)と、同じ本の手がかりが 1 つになった結果だけ。判定の契機・範囲は広げない(「入れないもの」)。
- 入口の数: 機能から見える口は A 7・B 4・C 5 + 知らせ 1。今の判定 21 種・検出 6 役・ブックマークを作る所 8 か所・リンクの解き方 4 系統・ファイル番号の読み方 4 か所を置き換えるので、前より減る。
- メインの負担: C の口はすべて async で、重い所はアクターか `FileIO` の上。移行と `keep` の鍵の取り出しは、今の実在確認と同じく値の写しをメインで 1 回作るだけ(1 万件で測ってこの文書に書く)。
- 札(`owner`)は、今の `FolderSettingBookmarks.sync(paths:)` と同じ「全部の鍵を渡す」形にした。「記録を引く所を足したら掃除の一覧にも足す」手で保つ一覧(PR #5 の失敗)にならないよう、札ごとに鍵の全部を渡すのはその札の持ち主 1 か所だけにする。
- push 前の点検(`a5a6edb8` まで、2026-12-13): `ffa6d4b9..a5a6edb8` の差分を自分で読み直した。メインで全件を読む所は
  `keysNow(owner:)` が 1 つあったので消した(`a5a6edb8`)。そのほかの同期の読みは鍵を指定した 1 回の問い合わせで、元の列の読みと同じ回数。
  書き込みは鍵の移動・登録とも 1 回の取り出しと 1 回の保存。新しい振る舞いは「引き継ぎ」のまれな場面 3 つだけで、どれも消さない側。
  全体のテスト 2384 件と `check-all.sh` が通り、警告をエラーにしたビルドも通った。
- 台帳の更新(`08f3a3cf`、2026-12-13): `a5a6edb8` の CI(run 49092469441)の資料から `build-ledger.sh` で差 0 まで表を直した。
  アプリのコードは変えていない(`scripts/ledger/tables/*` と、この文書だけ)。判定は前の判定が分かる行はそれに揃え(本体が変わった所は
  読み直した)、新しい窓口の行は本体を読んで決めた。
- push 前の点検(`1f686387`・`f4e187e6` まで、2026-12-13 夜): 履歴・最後の本・固定の保存先(`1f686387`)と、同期フォルダのボリューム・
  自動リネームの対象・外部のカバー画像(`f4e187e6`)の差分を読み直した。メインの読みは鍵を指定した 1 回の問い合わせ(同期フォルダの実在確認の
  材料・ボリュームの記録・起動時の移行 2 つ)と、自動リネームの async の読み 2 か所だけ。`rekey` が読むマウントの表は `getmntinfo` の写しで
  ファイルに触れない。ブックマークを作るのは `FileIO` の上だけ(`AutoRenameService.anchors(for:)`・`adoptLegacyBookmarks`)。新しい振る舞いは
  「残りの 3 つの統合」のまれな場面 2 つだけ。全体のテスト 2394 件・`check-all.sh`・警告をエラーにしたビルドが通った。
- push 前の点検(`a5e71901`・`c0cfe109` まで、2026-12-13 夜): 台帳の表(`a5e71901`、`f4e187e6` の CI の資料で差 0)と、残りの置き換え
  (`c0cfe109`)の差分を読み直した。ブックマークを作るのはどれも `FileIO` の上(`BookRowAnchors` の 2 つの口)、判定は `ItemStatus.judge` を
  `FileIO` の上で。メインに足した読みは無い。新しい振る舞いは「再点検と残りの置き換え」のまれな場面だけで、どれも消さない側。全体のテスト
  2415 件・`check-all.sh`・警告をエラーにしたビルドが通った。
- push 前の点検(`027cfce9`、2026-12-13 夜): 台帳の表だけの変更(`c0cfe109` の CI の資料で差 0)。アプリのコードは変えていない。
  新しい行の判定は、本体が変わった所を読み直して前の判定に揃えた(ブックマークを作る口は前の `makeBookmark` と同じ「同定の素材を使う」)。

## 未決

なし

## 引き継ぎ(2026-12-13 夕、C-1〜C-3 の実装の後)

コミット(ブランチ `file-identity-library`、未 push): `94feb24c` C-1(本の 4 つの表)・`765d6ddf` C-2・`eed75c87` C-3・`fffcde45` C-1(フォルダの設定)。
各コミットで全体のテスト(最後 2384 件)と `check-all.sh` が通っている。

### 済んだもの

- C-1: 共用のストアに `ItemRecord`(世代 8)と窓口 `ItemRecords`。本の 4 つの表の識別子・ブックマークの列は読み書きをやめ(列は残す)、
  起動後に 1 回だけ記録へ移す(`migrateIfNeeded`)。本を開いたときの追従は、記録から引いた候補の鍵(`keys(sharing:)`)を 4 つのストアへ同じく渡す。
  `FolderSettingBookmarks` の控えも記録(札 `.folderSetting`)へ移した(UserDefaults の辞書は最初の起動で移して消す)。
- C-2: `ItemStatus`(7 通り)と判定の本体 `ItemStatus.judge` / `judgePath`。コレクション・履歴(開く前と裏の確かめ)・最後の本(控えと「直前の本」)・
  `StoredBookLocator`・`BookURLResolver`・`LayoutStore.resolvedURL`・外部カバー画像・`BookExistenceProbe`(4 つの口)・インスペクタ(本と
  タグの書き込み)・スマートライブラリ・同期フォルダ・自動リネームの対象フォルダ・保存データの読み込みの本探しが、それぞれの扱いへ写すだけになった。
- C-3: 知らせ `FoundMoves` 1 本と受け手 `AppStores.receiveFoundMoves`。コレクションの実在確認・起動後の掃き出し・フォルダの設定の控え・
  メタデータの編集ウインドウがここへ渡し、開いている本・この起動で試した本の見送りも 1 か所になった。

### 決めたこと(利用者へ報告済みにすること)

- `owner`/`keep` はつなぎ: 札ごとに起動時の 1 か所(`AppStores.prepareItemRecords`、フォルダの設定も同じ所で `folderSettingPaths()` を渡す)だけが呼ぶ。
  `FolderSettingBookmarks` は今の設定のパスを閉包(`paths`)で受け、`sync()` は足すだけ、`relocate(using:)` はそのパスの中だけ鍵を移す
  (設定そのものより先に呼ぶ)。記録全体を札で走査する口(`keysNow(owner:)`)は、アプリが後ろへ回るたびにメインで全件を読むので作らなかった。
  DB の作り直しで行が記録を参照する形になったら、呼び出しを消すだけで済む。
- 同期の読み(`anchorsNow`・`keysNow`・`bookmarksNow`)はつなぎ。使う所: `CollectionStore`(`anyBookmarkData`・`pendingItems`・`insertItems`・
  実在確認の材料・取り消しの復元)、`LibraryImportExportService`(書き出しと読み込みの手がかり)、`BookExistenceProbe.make`、`NonBookFolderSweeper`、
  `FolderSettingBookmarks`(`movedFolders` の 1 回)。どれも元はメインで行の列を読んでいた所で、読む回数は増やしていない(1 回の問い合わせ)。
- C-2 で答えが変わりうるまれな場面(どれも消さない側か、すでにコレクションが出していた答えにそろう側):
  - コレクション: ブックマークの指す先が無く、記録したパスが**応答しない**とき、以前の「見つからない」が「確かめられない」になる(掃除に並ばない)。
  - 本ごとの保存データの削除・メタデータの編集: ブックマーク自体が「無い」と答え、許可の外のパスのとき、以前の「分からない」が「無い」になる
    (コレクションは以前からこの場面を「見つからない」としていた)。
  - ゴミ箱へ送った本のパスに、後から別のファイルが置かれた場面などは、どの機能も「ゴミ箱の中」側の答えになる。

### C-1 の残り(2026-12-13 夜、台帳の更新の後)

- 履歴(`RecentFilesStore`)・最後の本(`LastActiveBookStore`)・書き出しの固定の保存先(`LastUsedFolderMemory.fixedExportFolder`)の
  ブックマークを記録へ移した(札 `.history`・`.lastBook`・`.exportFolder`)。UserDefaults にはパスだけ。古い形は起動の準備
  (`prepareItemRecords`)で本の表の移行の**後**に記録へ移す。移行は「移行の印が無いか、表が空」で動き、先にある記録へは空いた所だけを足す
  (2026-12-13 のレビューの C1: 表が空のときだけ動く形では、自動リネーム・フォルダの設定の以前の値が先に書いて一度も動かなかった ――
  `.claude/plans/identity-review-triage-2026-12-13.md`)。
  最後の本はパスを持っていなかったので、次に記録するまで古いブックマークを読む。パネルの前回位置だけの記憶(`libraryIO`・各形式の
  `lastUsedFolder`)のブックマークは読む所が無かったので、作るのをやめ、起動時に消す。
- 記録の鍵はパスなので、記録が付け替わる移動(アプリの中の移動・`FoundMoves`)に、履歴の行と最後の本のパスも同じ知らせで付いていく
  (`relocate(using:)`。以前はブックマークだけで追えた。見える結果は同じ)。固定の保存先は付いていかない(記録が付け替わるのは本と
  フォルダの設定に重なるときだけ。そのときは書き出しでパネルが出て選び直せる)。
- 変えた決まり(利用者へ報告): 履歴は古いバージョンへ戻したときのために旧形式のブックマークを書き続けていたが、やめた(古いバージョンは
  記録の表を知らず SwiftData が落とすので、本の保存データのブックマークもその時点で失われる。CLAUDE.md の「古いビルドを実データで
  動かさない」)。履歴の削除の照合はパスだけになった(一覧はパスで重複を除いているので消える行は変わらない)。
- 履歴・最後の本の記録は、ほかの札と同じく次の起動の `keep` まで残る(取り消しが当てにできるように)。行のパスを付け替えるとき、記録の手がかりも
  新しい鍵へ写す(記録の付け替えは保存データを持つ本だけなので。レビューの H1)。
- メインの時間(計画 101 行、2026-12-13 の計測): 1 万件の `keep` 0.08 秒、1 万行の移行 0.65 秒。

### 残りの 3 つの統合(2026-12-13 夜、利用者の指示「残りも DB に列を追加してもよいので統合して」)

- 記録に列 `mountVolume`(`MountTable.volumeIdentifier` の値。識別子の `volumeUUID` とは別の列 ―― 意味が違うので写さない)、
  `BookRowAnchors` に同名の値、`BookLayoutSettings` に `externalCoverPath`(世代 9。列の後追加、Optional)。札 `.autoRenameTarget`・`.externalCover`。
- 同期フォルダのボリューム: 記録(札 `.folderSetting`)に書き、読む(`recordSyncFolderVolumes`・実在確認の材料)。`autoFolderVolume` は移行の元だけ
  (`adoptLegacyAutoFolderVolumes`、起動の準備)。取り消しの写しからも外した。フォルダの指定を変えたら「取り直し」だったのは、別のフォルダは別の
  記録を見る形に、移動での「取り直し」は `rekey` の「別のボリュームへ付け替えたら消す」に置き換わった(同じボリュームの中の改名では残る ――
  値は同じなので見える結果は変わらない)。
- 自動リネームの対象: ボリューム・ブックマークを記録(札 `.autoRenameTarget`)へ。足すとき・移動の提案で「更新」したときに書き、アプリの中での
  付け替え(`relocateTargets`、同じボリュームの中だけ)で `rekey`。**ブックマークはほかの記録と同じセキュリティスコープ付きにした**(以前はスコープ
  無し)。記録のブックマークは `BookmarkResolution` が `.withSecurityScope` で解くので、スコープの無いものを混ぜると、同じフォルダがフォルダの
  設定でもあるとき解けなくなるおそれがある(混ぜたときの振る舞いは調べても確かな答えが無かった)。移動の提案は以前どおりスコープを開かずに解く。
  以前の JSON の値: ボリュームは `AutoRenameStore.init` で写す(実行役が最初に確かめるより前)。ブックマークは作り直す(`adoptLegacyBookmarks`、
  起動の準備から `FileIO` で)。
- 外部のカバー画像: 行は画像のパス(`externalCoverPath`)、ブックマークは画像の記録。古い行は最初に解いたときに記録へ移す(起動時の I/O を足さない)。
- 変わりうるまれな場面(利用者へ報告):
  - 自動リネームの対象を、許可の無いフォルダ(よく使う項目の下でも権限が無い所)に足したとき、スコープ付きのブックマークは作れないので
    記録しない。その対象が後で動くと、移動の提案は「権限が無い」ではなく「見つからない」になる(どちらも「更新」はできない)。
    以前の版で足して、起動時にフォルダが無く、移った先にも権限が無い対象も同じ。
  - 自動リネームの対象でもフォルダの設定でもあるフォルダを、アプリの中で別のボリュームへ移したとき: フォルダの設定の控えが記録を新しいパスへ
    移すので、対象(以前どおり付いていかない)の記録は無くなり、移動の提案は「見つからない」になる(以前は対象自身のブックマークで「更新」できた)。

### 再点検と残りの置き換え(2026-12-13 夜、`f4e187e6` の台帳の更新の後)

- 台帳: `f4e187e6` の CI(run 49096324220)の資料で表を差 0 にし、下の置き換え(`c0cfe109`)の分も、その CI(run 49099439086)の資料で差 0 にした。
- 共通部品を通っていなかった所(台帳と `grep` で拾った): **ブックマークを作る所 8 か所**(履歴・最後の本・固定の保存先・外部のカバー画像・
  コレクションへ足す・メタデータの行・フォルダの設定・自動リネームの移行・アプリの中の付け替え)を `BookRowAnchors.probe` /
  `probeRequiringBookmark`(作れなければ投げる。記録を作らない入口が使う)の 1 つに、**場所の判定 3 か所**(固定の保存先の `lastFolder`・
  フォルダの設定の `movedFolders`・自動リネームの移動の提案)を `ItemStatus.judge` にした。`BookSourceFacts.makeBookmark` は外から呼べない。
  残すもの(「入れないもの」): フォルダの許可(`FolderAccessStore`)・Debug の許可の口・エイリアスファイルの作成と読み出し。
- 変わりうるまれな場面(どれも判定がほかの機能と揃っただけ):
  - 固定の保存先がゴミ箱の中へ移っていたら、そこへは書き出さず、パネルから始める(以前はゴミ箱の中のフォルダを使った)。
  - フォルダの設定の控えは、在る(ゴミ箱の外の)フォルダだけを「動いた」にする。以前は解けさえすれば実在を見ずに挙げた(付け替えた先が
    無くても、以前どおり設定の扱いは変わらない)。
  - 履歴・最後の本・固定の保存先・外部のカバー画像・コレクションの記録が、ブックマークと同時にファイル番号も持つ(外の移動を見つける手がかりが増える)。
- テストの口: `ItemStatus.FileProbe`(パスとリンクをたどるかを受け `errno` を返す。アプリは `live` だけ)を足した。許可の外(`EPERM`・`EACCES`)・
  応答しない(`EIO`・`ETIMEDOUT`)の答えを、共有や許可の外の場所なしに CI で通す(`ItemStatusTests`)。`ItemFacts` は使い捨てのフォルダと
  リンクで答えがすべて作れるので口は要らない(`ItemFactsTests`)。`ItemRecords` は `TestItemRecords` / `InMemoryLibrary`、`FoundMoves` は
  閉包で差し替えられる。実機でしか確かめられない部分は無い(判定のうちボリュームの未接続は記録した UUID で作れ、ネットワークの共有は
  `MountTable(entries:)` で作れる)。
- 足したテスト: `ItemStatusTests`(口を通した 7 件)・`ItemFactsTests`(8 件)・`BookRowAnchorsTests`(2 件)、固定の保存先の判定と
  ファイル番号(`FolderMemoryTests`)、フォルダの設定のゴミ箱・削除(`ExternalMoveTests`)、自動リネームの「見つからない」「よく使う項目の外」
  (`AutoRenameServiceTests`)、履歴のファイル番号(`RecentFilesAndAccessTests`)。全体 2415 件が通った。

### 残り(理由つき)
- `ItemRecords.status(of:)` の口は足していない: 各機能は記録の `anchors` から材料を作って `ItemStatus.judge` を呼ぶ(期限・まとめ方が機能ごとに違うため)。
- R8 の数: 機能から見える口は `ItemRecords` 14(書く 7 ― `register` の 2 形・`backfill`・`rekey`・`keep`・`save`・`migrateIfNeeded` ―・async の読み 4・つなぎの同期の読み 3)、`ItemStatus` 3、`FoundMoves` 1。消したもの:
  各ストアの `backfillFileNodeIdentifier`・`bookmarkDataCandidates`・`fileNodeIndex`(各 4)、`CollectionStore.location(for:)`・`resolvedURL(for:)`、
  `BookmarkStore.anyBookmarkData`・`bookmarkDataList`、`FileNodeIndexes`、判定 12 か所の中身、外の移動の渡し先 3 通り。計画の見積もり(C 5 + 知らせ 1)より
  多いのは、async の読みとつなぎの同期の読みを分けたため。
