# 同定の記録の部品を入れ、同期フォルダとフォルダの設定の控えを吸収する ―― 仕様と計画(2026-12-13、段階 3。壊し方の点検の後に作り直した版)

目的: ファイル・フォルダごとに 1 つの同定の記録を持つ部品(`FileIdentityLibrary`)をアプリに入れ、最初の吸収先として、フォルダの設定の控え(`FolderSettingBookmarks`)と
コレクションの同期フォルダが自前で持つパスの扱い(`AutoFolder.canonical`・`autoFolderVolume`・`syncFolderStatus`)をそこへ移す。答えと比べ方はこの段では変えない。

## 要件

- R1: ファイル・フォルダの同定と追従(在るか・どうなったかの判定、移動・名前の変更・削除・ゴミ箱・ボリュームの未接続への追従、登録したパス情報の更新と削除、パスの正規化と比較)を、機能のことを知らないライブラリにする。判定の結果を UI にどう出すかは各機能が持つ(会話 2026-12-08T13:40)。
- R2: 1 つのファイル・フォルダにつき同定の記録は 1 つにし、各機能はそれを参照するだけにする。各機能が個別にパス・実体のパス・ブックマーク・inode・ボリュームを持たない(会話 2026-12-08T12:52、CLAUDE.md)。
- R3: 共通部品は窓口の抽象化とセットにする。機能から見えるのは操作ごとに 1 本の入口と値の型だけで、記録の置き場所と保存の仕組みは窓口の中に閉じる(会話 2026-12-08T12:55)。
- R4: 統一するのはライブラリの中の動作(同定の記録・在るかの答え・パスの比べ方・移動の検出と記録の更新)だけにする。答えを受けて何をするか(見せ方・消すか・尋ねるか・いつ確かめるか)と、本の中身についての判断は機能側に残し、機能側の振る舞いは変えない。新しい機能・状態を足さない(会話 2026-12-08T21:48「同一アプリなのだから振る舞いは統一されるべき」・2026-12-08T22:19「統一したいのは機能境界の内側(ライブラリ内の動作)だけ」、CLAUDE.md、M/commonization-rules)。
- R5: シンボリックリンクを通して登録したものは、今と同じく、リンクの先の実体を移しても同じ本・同じフォルダとして見え、保存データを引き継ぐ。リンクを張り替えて実体とリンクの結びつきが変わる場合も扱う(会話 2026-12-08T14:33・14:37・14:42)。
- R6: コレクションの同期フォルダが持っている自前のパスの扱い(`autoFolderVolume`・`AutoFolder.canonical`・`syncFolderStatus`・`relocateFoundLocations`)を、最初に共通の手順へ吸収する(会話 2026-12-08T13:40、CLAUDE.md)。
- R7: 特定の場面(シークレットフォルダなど)専用ではなく、汎用の仕組みにする(会話 2026-12-08T13:47)。
- R8: 共通化の結果は、前の実装より可読性・保守性・拡張性・速度・堅牢性・単純性で悪くせず、要件に対して最小にする(会話 2026-12-08T12:18・12:30・13:41・15:22)。
- R9: 同じ場所か(とフォルダの下にあるか)の判定は 1 つ: 記録した綴り、またはその綴りのリンクを解いた先が、今の場所に一致すれば同じ場所とする。リンクの綴りを実体のパスへ書き換えない(統一先は今の起動時の掃き出し `BookExistenceProbe.isSamePlace`)。
- R10: 在るかの答えは 7 通り(在る・無い・ゴミ箱の中・ボリュームが繋がっていない・応答しない・権限が無い・場所を確定できない)に統一する。答えをどう扱うか(見せ方・消すか・尋ねるか)は各機能が持つ。
- R11: パスの比べ方は 1 つ: `..` を解き、先頭の `/private` と `/System/Volumes/Data` を外し、NFC に揃え、そのボリュームが大文字小文字を区別しないときだけ大文字小文字を区別せずに比べる。
- R12: 記録の更新は 1 か所で行う: (a) 移動を見つけたら 1 つの記録を更新する。ネットワークの共有も、繋がっていて応答するなら期限付きで追う。ゴミ箱の中と繋がっていないボリュームは追わない。(b) 開いたファイルが記録と同じだと確かめられたら、記録のブックマークを作り直す(使えなくなったものも上書きする)。(c) 確定できない記録を、渡された分だけまとめて確かめ直す入口を 1 本置く。今アプリが持っている読む許可(記録したパスを含むフォルダの許可など)の中で、記録したパスにファイルがあればブックマークを作り直す。いつ呼ぶか・利用者にどう尋ねるかは機能側が持つ(会話 2026-12-08T22:16「推奨でよい」・22:24・22:29)。

## 見える振る舞い

この段では変わらない(比べる相手は v1.90 と、今のブランチのコレクションの同期)。答え・比べ方・綴りの扱いは前身のまま移す。

R9・R11 の統一(リンクの綴りを書き換えない・大文字小文字を区別しないボリュームで畳む)は、依頼者の指示による意図した差分で、要件のまま残る。
入れるのは、同じ綴りを文字列で比べる側(シークレットフォルダの一致・フォルダの許可・ボリュームの同定・`BookLocationResolver`・自動登録の走査)を記録へ寄せる段 I2 で、
それらと同時に入れる。I1 で先に入れると、統一した側と残った側がずれる(下の壊し方の点検の A1〜A6。例: リンクで指定したシークレットフォルダが、実体のパスで開いた本を守らなくなる)。

## 調べた結果

.claude/plans/file-identity-investigation-2026-12-09.md(要件・§1〜§9・漏れ探しとの差・試作で分かったこと・試作の後の壊し方の点検で分かったこと・台帳による再点検)。
設計の経緯は設計の文書の §9・§10(下の「別の課題」)。試作は作業ツリー `.claude/worktrees/identity-proto`(ブランチ `proto/identity-2026-12-13`、コミットしない)。
作り直した形で、全体のテスト 2359 件と `check-all.sh` が通った(2026-12-13、B)。

## 合意する段

- 段: I1 同定の記録の部品を入れ、フォルダの設定の控えと同期フォルダの自前のパスの扱いを吸収する(答えと比べ方は変えない)
- 範囲: qooViewer/Services/FileIdentity/*, qooViewer/App/AppStores.swift, qooViewer/App/StoreSchemaGuard.swift, qooViewer/Models/BookCollection.swift, qooViewer/Services/LibraryImportExportService.swift, qooViewer/ViewModels/CollectionStore.swift, qooViewer/ViewModels/FolderSettingBookmarks.swift, qooViewer/ViewModels/WelcomeLibraryState.swift, qooViewer/Views/Welcome/CollectionSettingsPopover.swift, qooViewer/Views/Welcome/WelcomeView.swift, qooViewerTests/FileIdentityLibraryTests.swift, qooViewerTests/CollectionAutoFolderScanTests.swift, qooViewerTests/CollectionStoreTests.swift, qooViewerTests/ExternalMoveTests.swift, qooViewerTests/LibraryBackupTests.swift, qooViewerTests/LibraryImportTests.swift, qooViewerTests/StorePersistenceTests.swift, scripts/ci/api-bans-allow.txt, qooViewer/Resources/Localizable.xcstrings
- Bash: 許す

(`Localizable.xcstrings` は Xcode のビルドが書き戻す差分だけ。文言は足さない。)

## 窓口の形(SPC-28)

機能が見るのは次の入口と値の型だけ。記録の置き場所(UserDefaults の `qooViewer.fileIdentityRecords`、JSON)は窓口の中に閉じる(R3)。

| 入口 | 操作 | 吸収する既存の扱い(そのままの決まりで) |
|---|---|---|
| `canonical(_:)` | フォルダを実体のパスにする(リンクを解き、ディスクの綴りに揃え、共有の段の手前で止める)。返す `Canonical` は、作れるのがここだけの証 | `CollectionStore.AutoFolder.canonical`(`CollectionStore.swift:1350-1368`) |
| `keepRecords(for:)` | 記録を渡されたパスに合わせる(ブックマークを作り、要らない記録を忘れる。待つ間に付け替わった記録は忘れない) | `FolderSettingBookmarks.sync`(`FolderSettingBookmarks.swift:27-50`) |
| `presence(of:)` | 在るかの答え(`FilePresence`)。記録したパスに在るのを初めて見たらボリュームを覚える | `CollectionStore.syncFolderStatus`(`CollectionStore.swift:1896-1920`)・`recordSyncFolderVolumes`(`:1923-1933`) |
| `movedItems()` | アプリの外で動いた記録(古いパス → 新しいパス)。繋がっていない・ネットワークの上・ゴミ箱の中は返さない | `FolderSettingBookmarks.movedFolders`(`:52-66`) |
| `relocate(using:)` | アプリの中・外の移動を記録へ当てる(ボリュームは取り直す) | `FolderSettingBookmarks.relocate`(`:69-78`)・`relocateAutoFolders` の `autoFolderVolume = nil` |
| `isAccessible`(外から渡す関数) | 許可の有無を聞く(許可の持ち主は `FolderAccessStore` のまま ―― 許可の吸収は L5) | `CollectionStore.syncFolderIsAccessible` |

値の型: `FilePresence`(在る(URL)・無い・ゴミ箱の中(URL)・ボリュームが繋がっていない・権限が無い・場所を確定できない)、`FileIdentityRecord`(パス・ボリューム・ブックマーク)、
`FileIdentityLibrary.Canonical`(`AutoFolder` の置き換え)。ライブラリはコレクション・シークレットフォルダなどの機能を知らない(R1・R7)。

## 状態の表(SPC-8・SPC-9): 同期フォルダの状況は今の 6 行のまま

| 状況(docs/14「同期」) | 今の判定(前例) | ライブラリの答え(判定は同じ順・同じ式) | 機能側の処置(変えない) |
|---|---|---|---|
| 1 ボリュームが繋がっていない | `CollectionStore.swift:1907-1909` | `.volumeNotConnected` | 何もしない |
| 2 許可が無い | `:1910-1911` | `.notPermitted` | 何もしない |
| 3 在る | `:1912-1913` | `.present(URL)` で URL が記録したパス | 確認の一覧 |
| 4 動いた | `:1914-1915` | `.present(URL)` で URL が別の場所 | 何もしない |
| 5 ゴミ箱の中 | 同上 | `.inTrash` | 何もしない |
| 6 削除された | `:1916-1919` | `.missing` | 削除の候補として尋ねる |
| 見分けられない | `:1907` | `.undetermined` | 在るとき以外は何もしない |

順番は前例の `AutoRenameTargetProbe.availability`(`AutoRenameScanning.swift:30`)と同じ。契機と範囲(実在確認の回に、同期しているコレクションのフォルダだけ)は今のまま(SPC-27)。

## 段の中身

| 変更 | 要件 | 目的への寄与 | 確かめる項目 |
|---|---|---|---|
| `qooViewer/Services/FileIdentity/FileIdentityLibrary.swift` を足す(窓口の表の入口と値の型) | R1・R2・R3・R7・R10 | 同定の記録を 1 か所に置く | `FileIdentityLibraryTests` の全件 |
| `FolderSettingBookmarks` を消し、`AppStores` の控えの作成・外の移動の追従・中の移動の当て先をライブラリへ | R2・R6・R12(a) | 控えをライブラリの記録 1 つにする | `ExternalMoveTests` の「同定の記録: 作る・名前の変更を見つける・付け替える・捨てる」 |
| 前身の控え `qooViewer.folderSettingBookmarks` を初回に読み移す(書かない。記録が変わったときに初めて新しい鍵へ書く。古い鍵は消さない) | R2・R4 | 今の追従を途切れさせない | `FileIdentityLibraryTests.legacyBookmarksAreReadWithoutWriting` |
| テストの中で走る実物のアプリでは記録を保存しない(COD-191 と同じ判定) | R4 | 開発機の本物の保存データを書かない | 全体のテストの後に Debug の `qooViewer.fileIdentityRecords` が無いこと |
| `AutoFolder` を消し、自動登録フォルダを書く 4 つの入口(設定の欄・作成・本を追加・保存データの読み込み)を `canonical` へ | R6 | 自前のリンクの辿り方をやめる | `CollectionAutoFolderScanTests` のリンク越しの 2 件・`FileIdentityLibraryTests.canonicalResolvesLinks` |
| `BookCollection.autoFolderVolume` を消す(世代 7 の指紋を書き換える ―― 世代 7 は未リリース)。取り消しの写しからも外す | R2・R6 | ボリュームの記録を同定の記録 1 つにする | `StoreSchemaGuardTests`・`StorePersistenceTests` |
| `syncFolderStatus` を `FilePresence` から状況の表へ当てる関数にし、`SyncFolderProbe`・`syncFolderBookmark`・`syncFolderIsAccessible`・`recordSyncFolderVolumes` を消す。`presence` は実在確認の結果を公開する判定(取り消し・機能 OFF での中断)の後で呼ぶ | R4・R6・R10 | 判定をライブラリに 1 つにする | `CollectionAutoFolderScanTests` の同期の状況の 3 件(状況 1・2・6、控えが無い・ゴミ箱の中) |
| `scripts/ci/api-bans-allow.txt` から消したファイルの行を外す | R8 | 検査を今のコードに合わせる | `check-all.sh` |
| 文書: docs/14「同期」の状況の表と自動登録フォルダの節・docs/06(世代 7・フォルダの設定の追従)・docs/08(書き出さないもの)・CLAUDE.md の同期の段落と「Auto-add folders … real paths」と最後の決まりの括弧書き | R6 | 文書をコードに合わせる | 差分の規約の点検 |

触る所の全部(PLN-5): 上の「範囲」のファイル。洗い出しは、試作で `FolderSettingBookmarks`・`AutoFolder`・`autoFolderVolume`・`SyncFolderProbe`・`syncFolderBookmark`・
`syncFolderIsAccessible` を消してビルドが通るまで直した一覧(A2 ―― 試作の差分の 16 ファイルと新しい 2 ファイル)。`relocateFoundLocations` は同期フォルダではなく本の場所
(`locationByItemID`)の付け替えなので、本の記録を吸収する段(L2)で消す(試作で分かったこと ―― B)。コレクションの実在確認の比べ方(`CollectionStore.swift:1824`)と
同期の直下の判定(`DirectChildMatcher`)は変えない(R9・R11 の統一と一緒に I2 で)。

数(PLN-6、試作の実測): Swift の行 アプリ +320 −253 = +67(増えた分のほとんどは、前身の判定の理由を書いたコメントを部品へ移したもの)、テスト +111 −36 = +75。
型 3(`FolderSettingBookmarks`・`AutoFolder`・`SyncFolderProbe`)→ 4(`FileIdentityLibrary`・`FileIdentityRecord`・`Canonical`・`FilePresence`)。
保存する状態 2(UserDefaults の控え・`autoFolderVolume` の列)→ 1(記録)。enum の case: +6(`FilePresence`)、`SyncFolderStatus` の 3 は残る。
公開の口: 消える 8(`sync`・`movedFolders`・`relocate`・`bookmarks`・`canonical`・`canonicalBlocking`・`syncFolderBookmark`・`syncFolderIsAccessible`)→ 足す 7
(窓口の表の 6 と `records`)。決まり: CLAUDE.md の「Auto-add folders are registered as real paths (`CollectionStore.AutoFolder` …)」の参照先を `FileIdentityLibrary.canonical` に
書き換えるだけ(増えない)。
**型と case が増える理由**: `FilePresence` は R10 の答えの型で、同期の様子(3 通り)へ当てる前の答えを、次の段で吸収する判定(調べた結果 §4 の D1〜D12: ブックマークから
場所を割り出すもの 12・そのパスに在るか 8 など ―― A1)と共有するために置く。各段で前例を消した数を前後の数に書く。
形の見直し: 試作の 1 版目にあった綴りの集合・大文字小文字の索引・`isSamePlace`・`comparable`・`register`・`spellings`・事実の型 `Facts` は、この段の吸収先が使わないので外した
(R9・R11 とともに I2 で足す)。「応答しない」の答えもこの段では作らない(吸収する前例 `syncFolderStatus` に期限が無い ―― A1。期限付きの判定を持つ前例
`StoredBookLocator`・メタデータ生成の `probe` を吸収する L4 で足す)。

6 つの軸(PLN-12): 単純性・保守性(控えと同期フォルダの判定とボリュームが 1 か所・1 つの記録。次の機能は窓口の入口だけを知ればよい)・拡張性(次の段の吸収先がある)はよくなる。
可読性・速度・堅牢性は変わらない(判定と比べ方は前身と同じ式、I/O の回数とスレッドも同じ)。悪くなる軸は無い。

メインでの重さ(COD-23・COD-39): 書き込みは記録が変わったときに 1 回の `UserDefaults.set`(ブロックするファイル I/O ではない)。記録の件数はフォルダの設定の数で、
`commit` の比較と符号化はその件数ぶん。ファイルを調べる所(`canonical`・`keepRecords` のブックマークの作成・`evaluate`・`movedItems`)はすべて `FileIO` の上。
`@Model` の属性の読み出しは今と同じ(同期のコレクションごとに `autoFolderPath` を 1 回)。

## 互換性(SPC-3)

| もの | 結果 |
|---|---|
| 保存済みのデータ: `qooViewer.folderSettingBookmarks` | 変わらない(読み移すだけ。消さない・書かない) |
| 保存済みのデータ: `BookCollection.autoFolderVolume` | 変わらない(v1.90 には無い列で、世代 7 はまだリリースしていない ―― 調べた結果 §3、`StoreSchemaGuard` の世代 7 の注記) |
| 保存済みのデータ: `autoFolderPath`・フォルダの設定・コレクションの本のパス | 変わらない(書き方・付け替え方は前身のまま) |
| 今の使い方: リンクでフォルダの場所を固定する | 変わらない(前身どおり。R5・R9 の扱いは I2) |
| 古い版(v1.90)へ戻す | 変わらない(前身の控えを消さないので、古い版はその控えで動く。この段の後に足した設定の控えは古い版には無く、パスだけになる ―― 前身で控えを作れなかった設定と同じ扱い) |
| 保存データの JSON(バックアップ) | 変わらない(記録はブックマーク・ボリュームの同定で、その Mac でしか意味が無い ―― 前身の控えと同じく書き出さない。キーは `qooViewer.pref.*` の外) |
| 「すべてのデータを削除」 | 変わらない(前身と同じく UserDefaults のドメインと一緒に消える ―― 調べた結果の注 10) |
| 機能の OFF・シークレットウインドウ・テストホスト | 変わらない(追従の契機は今と同じ `AppStores` が張り、テストの中では張らない。起動時に書かない ―― COD-191) |

## 必ず動く場面と範囲外(SPC-10・SPC-12)

必ず動く場面(どれも前身と同じ結果。1 つの記録と窓口の入口で扱う ―― SPC-11):
1. Finder でシークレットフォルダ・スマートライブラリの対象フォルダ・自動登録フォルダの名前を変えた・移した → アプリへ戻ると設定が付いていく。
2. 同期フォルダを外付けに置き、外した → 何もしない(状況 1)。付け直す → 確認が今どおり走る。
3. 同期フォルダをゴミ箱へ → 何もしない。ゴミ箱を空にした → 削除の候補として尋ねる(状況 5・6)。
4. 保存データの読み込みで自動登録フォルダを持つコレクションを作る → 実体のパスで書かれる(今の入れる・入れないの決まり `BackupFolderPaths.shouldImport` のまま)。

範囲外(どれもユーザーデータに触れない。前身でも同じ):
- ネットワークの共有の上のフォルダの設定の、アプリの外での移動(今も追わない。追うのは R12(a) の期限付きの確かめを入れる L4)。
- 応答しない共有の上の同期フォルダ(今と同じく実在確認の回が待つ)。

## 要件 → 段 → 確かめる項目(PLN-4)

| 要件 | この段で | 確かめる項目 | 残りを満たす段(根拠) |
|---|---|---|---|
| R1 | 部品を入れる | `FileIdentityLibraryTests` | ―― |
| R2 | 控えと `autoFolderVolume` を記録 1 つへ | `ExternalMoveTests`・`StorePersistenceTests` | 本の行の同定の列は L4・L6(設計 §10、調べた結果 §1 ―― A2) |
| R3 | 窓口の入口と値の型 | `FileIdentityLibraryTests`(`presenceAnswers`・`legacyBookmarksAreReadWithoutWriting`・`canonicalResolvesLinks`)・`ExternalMoveTests` | ―― |
| R4 | 同期の状況の処置は今のまま | `CollectionAutoFolderScanTests`(既存、期待を変えない) | ―― |
| R5 | 前身のまま | 既存のテスト | I2(下の R9 と同じ) |
| R6 | 4 つのうち 3 つ | `CollectionAutoFolderScanTests` | `relocateFoundLocations` は L2(試作で分かったこと ―― B) |
| R7 | 機能を知らない部品 | 部品のファイルに機能の型の参照が無い(差分の点検) | ―― |
| R8 | 数と 6 つの軸 | 全体のテスト・`check-all.sh` | ―― |
| R9 | なし(今のまま) | ―― | I2: シークレットフォルダの一致(約 30 か所から呼ばれる ―― 調べた結果の注 3、A1)・`FolderAccessStore.isPathCovered`・ボリュームの同定・`BookLocationResolver`・自動登録の走査を記録の綴りで比べるのと同時に入れる。複数の綴りを持つ記録は試作の 1 版目で、登録の入口を置き換えるだけで全体のテストが通った(B) |
| R10 | 6 通り | `FileIdentityLibraryTests.presenceAnswers` | 「応答しない」は L4 |
| R11 | なし(今のまま) | ―― | I2(R9 と同じ。比べ方の関数は試作の 1 版目にあり、テストが通った ―― B) |
| R12 | (a) フォルダの設定の分 | `ExternalMoveTests` | (b) は本を開くときの記録の段 L4、(c) は L5(設計 §10)。どちらも記録にブックマークを持つ今の形で足せる(許可したフォルダの中で作り直せた ―― 調べた結果 §6-7、B) |

## 確かめる場所(PLN-16)

CI(テストの口で): 上の表のテストと全体のテスト、`check-all.sh`。実機は使わない ―― 画面・文言・操作・答えは変わらない。

## 別の課題

- 起動時の掃き出しの `BookExistenceProbe.isSamePlace`/`comparablePath` と、シークレットフォルダの `comparablePath` の利用は、この段では残る(吸収は I2・L4)。
- 設計の経緯: .claude/plans/file-identity-library-design-2026-12-08.md §9・§10。
- I2 以降の段の範囲は、台帳から引き直す(調べた結果「台帳による再点検」。I2 は 5 つでなく、シークレットフォルダの綴りを画面の側で揃える 3 か所なども含む)。

## 壊し方の点検(2026-12-13、別のエージェントに計画の 1 版目と試作の 1 版目を渡し、読み取りで確かめさせた)

**1 版目の前提が崩れた**: 「リンク・大文字小文字違いの綴りを実体へ書き換えない」(1 版目の見える振る舞い)は、綴りを**文字列で**比べる今の仕組み
(`SecretFolderStore.Matcher`・`FolderAccessStore.isPathCovered`・`MountTable.volumeIdentifier`・`BookLocationResolver`・自動登録の走査役)と組み合わさると壊れる。
v1.90 では書き換えがこれらの綴りを揃えていた。調べた結果はこの組み合わせを調べていなかった(調べた結果「試作の後の壊し方の点検で分かったこと」)。

| # | 場面 | 1 版目で起きること | 失うもの | 作り直した計画での扱い |
|---|---|---|---|---|
| A1 | Finder で大文字小文字だけ名前を変える | 設定・本を付け替えない。シークレットフォルダが新しい綴りの本を守らない・走査が止まる | 記録しない約束 | 起きない(前身どおり大文字小文字を区別して比べ、付け替える)。R11 は I2 |
| A2 | リンクの綴りで自動登録フォルダを指定 | 許可に覆われず走査が止まり注意が出続ける | 作り直せる | 起きない(前身どおり実体のパスで書く ―― `canonical`) |
| A3 | 外付けを指すリンクの同期フォルダで外付けを外す | 「繋がっていない」にならず削除の候補に出る | コレクション(確認・取り消し可) | 起きない(実体のパスでボリュームを覚える) |
| A4 | 実体を移しリンクを張り替える | 同期の確認が全部の本を「外」と並べる | 本の登録(確認付き) | 起きない(綴りの集合を持たない。前身と同じ振る舞い) |
| A5 | アプリの中で実体を移す/Finder でリンクそのものを移す | 設定が切れたリンクのまま残り追わない | 走査・記録しない約束 | 起きない(前身どおり、設定は実体のパスへ付け替わる) |
| A6 | リンクの綴りのシークレットフォルダ | 実体のパスで開いた本を守らない | 記録しない約束 | 起きない(前身どおり)。R9 は I2 で一致の判定と同時に |
| A7 | 共有を指すリンク | 登録・外の追従が共有に触る | なし(固まる) | 起きない(前身どおり共有の段の手前で止めた実体のパス。控えは繋がっていない・ネットワークの上を作らない・追わない) |
| A8 | 記録の先頭が別の綴り | 同期フォルダが「在る」にならない | なし | 起きない(記録は 1 つのパス) |
| B1 | 大文字違いを打った同期フォルダ | 同期の確認が全部の本を「外」と並べる | 本の登録(確認付き) | 起きない(ディスクの綴りに揃える ―― 前身どおり) |
| B2 | 共有・許可の外の鍵がある | 離れるたびに書く | なし | 直した: 記録が変わったときだけ書く |
| B3 | 許可の外の本 | 同じ場所の判定が揺れる | なし | 起きない(実在確認の比べ方は今のまま) |
| B4 | 機能 OFF の直後 | 記録へボリュームを書く | なし | 直した: `presence` は実在確認の結果を公開する判定の後で呼び、await の後にも取り消しを確かめる |
| B5・B7 | 取り消しで戻した同期コレクション・設定の欄と離脱が重なる | 次の `keepRecords` まで確定できない | なし | 前身と同じ(安全側) |
| B6・B8 | 同じ記録にまとまる綴り・付け替え後に残る古い綴り | 一時的に確定できない・古い綴りで在ると答える | なし | 起きない(綴りの集合を持たない) |
| B9 | 開発中のストア | 世代 7 の指紋の書き換えで `autoFolderVolume` の列が消える | なし | 変わらない(世代 7 は未リリース) |

## 未決

なし
