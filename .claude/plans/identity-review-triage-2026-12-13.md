# 同定と追従の共通部品(file-identity-library)のレビューの振り分け(2026-12-13)

対象: ブランチ `file-identity-library` の `main`(merge-base `ee5797ab`)からの差分のうち、ソースとテスト。レビューは 1 回(網羅、
利用者の指示「レビューは一度きりという前提で、隅々まで点検して」)。利用者の指示「全て修正して」を受けた振り分け。
合意した仕様 = `.claude/plans/identity-complete-plan-2026-12-13.md`(以下「計画」)。引く行は計画の行番号。

最初の振り分けでは、すべての指摘を**実装の問題**(計画の行に反する、または計画が「変えない」とした今の答えと違う)とし、H2・M3・L2・
L6c の一部・L6d を範囲外にした。その後の利用者の指示「修正を見送ったものを再検討して。元の実装がおかしい可能性も考慮して、適切な実装に
整えることが期待」を受けて見直し、元の実装(`main`)の答えそのものが誤っていたものは仕様の道(FIX-4・5)で直した ―― 下の「見送りの見直し」。

## 判定の一覧

| # | 指摘 | 切り分け・仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 回数 | 判定 |
|---|---|---|---|---|---|---|---|
| C1 | 起動時、`AutoRenameStore.init`(以前の JSON のボリューム)と `FolderSettingBookmarks.init`(以前の辞書)が `migrateIfNeeded` より前に記録を書くので、表が空でなくなり、4 つの表からの移行が**一度も**走らない | 実装。計画 161 行「先に書くと記録の表が空でなくなり、`migrateIfNeeded` が動かない」・43 行「起動後に 1 回、4 つの行…から記録を作る」 | 触れる(移行されない本はブックマークを失い、コレクションで見つからない・履歴の行が消える) | 起きる(自動リネームの対象かフォルダの設定を持つ利用者は全員。本を開くと `register` も先に書く) | 無い(移行の条件そのもの) | 1 | 直す |
| H1 | 履歴・最後の本の行のパスは移動に付いていくが、記録の付け替え(`BookRecordRelocator`)は 4 つのストアと読書位置の本だけ。履歴にしか無い本は、記録が古い鍵に残り、開くと `.missing` で行が消える | 実装。計画 164 行「記録が付け替わる移動に、履歴の行と最後の本のパスも同じ知らせで付いていく(見える結果は同じ)」 | 触れる(履歴の行が消える・最後の本が開き直せない) | 起きる(読書位置を残さない本 = シークレットでない普通の本でも、読書位置の行が作られる前に動かした本) | `RecentFilesStore.relocate` / `LastActiveBookStore.relocate` がある。そこで写す | 1 | 直す |
| H1b | 履歴を開くとき記録にブックマークが無ければ判定せず `.missing`(行を消す)。裏の確かめ(`revalidate`)は同じ行をパスで見て残す | 実装。計画 58〜65 行の写し方の表(答えは `ItemStatus.judge` の 1 本) | 触れる(行が消える) | H1 と同じ場面 | `ItemStatus.judge` がブックマーク無しをパスで見る | 1 | 直す |
| H2 | コレクションの材料はブックマークが無いとき `Data()`(空 = 使えない)を渡し、`nil`(パスで見る)と違う答えになる | 実装の問題ではない: `main` の `CollectionItem.bookmarkData` は非 Optional で、空の列は「使えない」= `unreachable`。空のデータを渡すのは今の答えを保つため(計画 30 行「掃除の対象…は変えない」)。記録が欠けるのは C1 のときだけで、C1 を直せば起きない | 触れない(消さない側の答え) | C1 を直せば起きない | ― | 1 | 仕様の道(FIX-4・5。下の「見送りの見直し」) |
| M3 | 本ごとの保存データの実在確認(`BookExistenceProbe`)・履歴・`StoredBookLocator` が、記録のボリューム UUID を渡さない | 実装の問題ではない: `main` のこれらは UUID を見ていなかった(コレクションだけが見ていた)。渡すと、UUID を持つネットワークボリュームの本(UUID の照合はローカルのボリュームだけ)の答えが変わる(計画 18 行 R4「扱いは変えない」) | 触れない(今と同じ答え) | ― | ― | 1 | 仕様の道(FIX-4・5。下の「見送りの見直し」) |
| M4 | `ItemStatus.Volumes.current()` が作るたびにローカルの全ボリュームの UUID を読む。1 件ごとに作る所(実在確認・書き出しの一覧・保存データの照合・タグ)で、`main` に無かった問い合わせが件数 × ボリューム数ぶん増えた | 実装。計画 30 行「性能は変えない」・21 行 R7 | 触れない | 起きる(1 万冊の実在確認) | ― | 1 | 直す(UUID は要るときに 1 度だけ読む) |
| M5 | 使えないブックマークのとき、ボリュームが繋がっているかを見る前に記録したパスを stat する(繋がっていないディスクイメージは触ると付き直る・落ちた共有は返らない) | 実装。`ItemStatus.isVolumeConnected` のコメント(「パスに触らない」)と、`main` の `BookLocationResolver`(使えないブックマークは stat しない) | 触れない | 起きる(別の Mac から移した記録・外したディスク) | 判定の 2(`isVolumeConnected`)がある | 1 | 直す(先にボリュームを見る) |
| M6 | 移行が、4 つの表の並び順で最初に見つかったブックマークを採る(新しいとは限らない) | 実装。計画 29 行「本を開いて手がかりが新しくなると…同じ手がかりを使う」 | 触れる(古いブックマークで本を見失う) | 起きる(行ごとに作った時点のブックマークが違う) | ― | 1 | 直す(行の日時がいちばん新しいもの) |
| L1 | `isNonBookFolderAtRecordedPath` が `.undetermined(url)` で記録したパスを読む。`main` は「ブックマークが別の場所へ解けたら false」 | 実装。計画 18 行 R4・`isNonBookFolderAtRecordedPath` の型コメント「確かめられないときは false」 | 触れる(保存データ一式を消す掃除の根拠) | まれ(ブックマークが別の場所へ解け、そこに無く、記録したパスに本でないフォルダ) | ― | 1 | 直す(安全側 FIX-18: `.undetermined` は false) |
| L2 | `syncFolderStatus` が、ブックマークが解けたのに先が無い・許可の無い場面を「削除された」にする(`main` は解ければ「何もしない」) | 計画 63 行の表「無い → 削除の候補」どおり。違いは、解けたブックマークの先が無い・スコープの中で許可が無い場面だけ | 触れない(削除するかを尋ねる一覧に載るだけ) | まれ | 見直しの一覧(尋ねる形) | 1 | 仕様の道(FIX-4・5。下の「見送りの見直し」) |
| L3 | `rekey` で、別々の古い鍵 2 つが記録の無い同じ新しい鍵へ移ると、同じ鍵の記録が 2 つできる | 実装。`ItemRecords` の型コメント「記録は鍵ごとに 1 つ」 | 触れない(どちらかの手がかりが読まれない) | まれ(大文字小文字だけ違う 2 つのパスの統合など) | ― | 1 | 直す |
| L4 | `FolderSettingBookmarks.init` が以前の辞書のブックマークで記録のブックマークを上書きする | 実装。計画 29 行(新しい手がかりを使う)・`RecentFilesStore.registerIfMissing` の決まり(記録が持てば記録を採る) | 触れる(同じフォルダが本でもあると、新しいブックマークを古いもので上書き) | まれ(1 回だけの移行) | `registerIfMissing` と同じ形 | 1 | 直す |
| L5 | インスペクタのタグが、コレクションの本のブックマークを読み終える前に(スコープ無しで)1 度読み、読み終えてから読み直す | 実装。`main` はブックマークを同期で持っていて 1 回だけ読んだ(計画 30 行「いつ何を確かめるか…は変えない」) | 触れない | 起きる(選ぶたび。許可の外の本は一瞬「読めません」) | 節の「読み込み中」 | 1 | 直す(読み終えるまで読まない) |
| L6a | `ViewerView` の履歴の照合が `standardizedFileURL`(`/private` の扱いが実在に依る)で比べている | 実装。計画 R1(パスの比較は窓口 A) | 触れない | まれ | `PlaceKey` | 1 | 直す |
| L6b | `FileBrowserState.pathOutsideDataVolume` は呼び出し元が無い(`PlaceKey` のコメントだけが指していた) | 実装(置き換えの残り) | 触れない | ― | `PlaceKey.spelling(of:)` | 1 | 直す(消す。テストは `PlaceKey.spelling(of:)` で同じ 3 件を見る) |
| L6c | ボリューム UUID の読み方が 4 通り | `BookLocationResolver.mountedVolumeUUIDs(in:)` だけが窓口 B と別に読む → 窓口 B へ。`MountTable.volumeIdentifier`(ネットワークに別の値を返す、同期・自動リネームの記録の値)と `FileOperationPreflight.willBeCloned`(クローンの可否と 1 回の問い合わせで読む、同定ではない)は意味が違うので残す | 触れない | ― | 窓口 B | 1 | 直す(下の「見送りの見直し」) |
| L6d | `isInTrash`・`mountedVolumeUUIDs` が窓口 C の外(`BookLocationResolver`)にある | 名前の置き場所だけ(19 か所と台帳の行が動く。振る舞いも口の数も変わらない ―― 計画 R8) | 触れない | ― | ― | 1 | 直す(下の「見送りの見直し」) |
| L7 | 起動時の `keep` の時間を測っていない(計画 101 行「1 万件で測ってこの文書に書く」) | 実装(計画の約束) | 触れない | ― | `manyKeysAtOnce` | 1 | 直す(測って計画に書く) |

計画で決めた形なので変えないもの(理由は計画の該当の行): async の口と同期の `*Now` の口(計画 42 行・218 行)、札の CSV 文字列
(42 行「つなぎ」)、`BookRowAnchors` の名前(多くのファイルと台帳が動く)、記録の中の 2 種類のボリューム(181 行「意味が違うので写さない」)。

## 直し方と影響範囲(FIX-14)

- **C1**: `migrateIfNeeded(defaults:)` は「移行済みの印が無い、または表が空」のとき動き、**既にある記録へは欠けた所だけを足す**
  (ブックマーク・識別子が無ければ埋め、札を足す。無ければ作る)。印は `qooViewer.itemRecords.migratedFromBookRows`(`qooViewer.pref.` の外 ――
  設定の初期化・書き出しの対象にしない)。表が空の条件は以前のまま残す(古いアプリが表を落とした後の作り直し)。
  呼び出し側: `AppStores.prepareItemRecords`(起動の後、テストのホストでは走らない)・テスト。触れる決まり: メインの負担(1 回の問い合わせ × 5 と
  1 回の保存。今と同じ)、テストのホストで走らせない(`runsLaunchSweeps` の中のまま)。
- **H1**: `RecentFilesStore.relocate` と `LastActiveBookStore.relocate(using:records:defaults:)` で、古い鍵の記録の手がかり(ブックマーク・識別子)を
  新しい鍵へ**写す**(`anchorsNow` + `register`。窓口の口は増やさない)。後で `BookRecordRelocator` が同じ移動で付け替えると、写した記録へ
  まとまる(`rekey` の「新しい鍵に記録があれば空欄を埋めて古いものを消す」)。古い鍵に残った記録は次の起動の `keep` で片付く。載っている
  ボリューム(`mountVolume`)は写さない(別のボリュームへの移動で値が違う)。呼び出し側: `AppStores.handleFileSystemChange`・`receiveFoundMoves`
  (開いている本・この起動で試した本は除いた後の変更)・テスト。触れる決まり: 移動への追従(同じ知らせで)、記録しない文脈(履歴・最後の本の
  行が無ければ何もしない ―― シークレットの本は行を作らない)、メインの負担(移動した行の数だけ・1 回の問い合わせ)。
- **H1b**: `RecentFilesStore.probeForOpening` は記録にブックマークが無ければパスだけで判定する(`revalidate` と同じ材料)。
- **M4**: `ItemStatus.Volumes.current()` はマウントの一覧だけを読み、UUID は記録の UUID を照合するときに初めて 1 度だけ読む
  (同じ `Volumes` を使い回す所は 1 回)。呼び出し側: 判定の全員(UUID を渡すのはコレクションと `BookLocationResolver.resolve` のテストだけ)。
  触れる決まり: メインの負担(`current()` をメインで作る所は無い ―― どれも `FileIO` の上)。
- **M5**: 使えないブックマークは、判定の 2(`isVolumeConnected`)が「繋がっていない」なら記録したパスに触らず `undetermined(nil)`。
- **M6**: 移行は、同じ鍵の行のうち日時(レイアウト・ブックマーク・メタデータは `updatedAt`、コレクションは `addedAt`)がいちばん新しい行の
  ブックマークを採る。識別子の決まり(UUID を持つものを先に)は今のまま。
- **L1**: `.undetermined` は false(確かめられない)。
- **L3**: `rekey` は付け替えた先を `landed` で引き、同じ新しい鍵へ 2 つ目が来たら 1 つ目へまとめる。
- **L4**: 以前の辞書は、記録がブックマークを持たない鍵にだけ書く(札は全部に付ける)。
- **L5**: タグの節は相手が決まるまで読まない(`target` が nil の間は「読み込み中」)。コレクションの本の相手は記録を読み終えてから決まる。
  呼び出し側: `HomeInspectorBookView`・`HomeInspectorPane`(相手は今と同じく決まっている)。
- **L6a**: `PlaceKey` で比べる。**L6b**: `pathOutsideDataVolume` を消し、そのテストは `PlaceKey.spelling(of:)` で見る(頭の定数
  `FileBrowserState.dataVolumePrefix` はテストが組み立てに使うので残す。`PlaceKey` はコードでは使っていない)。**L6c**: `mountedVolumeUUIDs(in:)` は
  `ItemFacts.volumeUUID(of:)` で読む。

## 見送りの見直し(仕様の道、FIX-4・FIX-5)

依頼者の決定(会話 2026-12-13):「修正を見送ったものを再検討して。元の実装がおかしい可能性も考慮して、適切な実装に整えることが期待」。
見送った理由はどれも「`main` の答えを変えない」だった。`main` の答えが誤っていたかを 1 件ずつ見た。

| # | `main` の答え | 誤りか | 直し方(仕様の行) |
|---|---|---|---|
| H2 | ブックマークの無いコレクションの本は `Data()` を渡して「使えない」= `unreachable`。開く・表紙・隣の本も開けない(隣の本だけは `fileExists` で自前に見た)。許可の外で見えない本(`noPermission`)は `missing`(掃除の候補) | 誤り。在る本を「届かない」と出し、見えないだけの本を消す候補にしていた。計画の写し方の表(55〜66 行)も「権限が無い → `unreachable`」 | ブックマークが無ければ記録したパスで判定する(`ItemStatus.judge` が元からそうする ―― `Data()` を渡さず `nil`)。`noPermission` は `unreachable`。開く・表紙・隣の本・インスペクタ・保存データの読み込みも同じ口(`CollectionStore.existingURL(fromBookmark:recordedPath:volumeUUID:)`) |
| M3 | 本ごとの保存データの実在確認・履歴・編集ウインドウ・書き出しは記録のボリューム UUID を見ない。繋がっていない外付けの本は、同じパスに今ある別のものを確かめる | 誤り。同じ名前の別のディスクを付けていると、別の物で「在る」「本ではないフォルダ」と答えうる(後者は保存データを消す根拠) | 記録の UUID を渡す(`BookExistenceProbe.volumeUUID`・`StoredBookLocator.Material`・`BookURLResolver.Candidates`・`LayoutStore.resolvedURL`・履歴の確かめ)。繋がっていなければ「分からない」/「繋がっていません」。続けて確かめる所は `ItemStatus.Volumes` を 1 つ作って渡す |
| M3 の根 | UUID の照合はローカルのボリュームだけなので、UUID を持つネットワークの本は繋がっていても「繋がっていない」(`main` のコレクションも同じ) | 誤り | 記録したパスがネットワークのボリュームの上なら、マウントの一覧で繋がりを見る(`ItemStatus.isVolumeConnected`) |
| L2 | 同期フォルダのブックマークが解けたが先が許可の外で見えず、記録したパスにも無いとき「削除の候補」 | 誤り。動いた先を見られないだけ | その場面は `noPermission`(同期では「何もしない」)。`ItemStatus.judge` の 3 で、ブックマークが見えない場所を指したなら `absent` にしない |
| L6c | `MountTable.volumeIdentifier`・`FileOperationPreflight.willBeCloned` が UUID を自前で読む | 読み方だけの重複 | 窓口 B(`ItemFacts.volumeUUID`)で読む。値は同じ |
| L6d | `isInTrash`・`outsideTrash`・`mountedVolumeUUIDs` が窓口 C の外 | 置き場所 | `ItemStatus.isInTrash`・`outsideTrash`・`ItemStatus.Volumes.readLocalVolumeUUIDs(in:)` へ移し、`BookLocationResolver` の写しは消した(口の数は減る) |

利用者に見える振る舞いの変わり方(計画「見える振る舞い」へ書いた):
- ブックマークを持たないコレクションの本は、記録したパスに在れば開け、表紙も作られる。無ければ「見つかりません」(掃除で尋ねる一覧に載る)。
- 許可の外で見えないコレクションの本は「見つかりません」(掃除の候補)ではなく「アクセスできません」。
- 同期フォルダのブックマークが見えない場所を指すときは、削除の候補に載らない。
- UUID を記録したネットワークのボリュームの本が「ボリュームが繋がっていません」と出なくなる。
- 記録したボリュームが繋がっていない本は、保存データの実在確認・メタデータの編集・掃除で「分からない」、履歴では「繋がっていません」(行は残る)。
  同じパスに別のディスクが付いていても、その上を確かめない。

確かめ(FIX-13、2026-12-13 21:20): 直しの中身だけを `main` の形へ戻すと、足したテスト 5 件がすべて落ちる(戻した形 6 件の失敗 → 直した形で通る)。
`ItemStatusTests.aDeniedBookmarkTargetWithNothingAtThePathIsNoPermission`(L2)・`aRemoteVolumeWithAUUIDIsJudgedByTheMountTable`(M3 の根)・
`BookLocationTests.aBookOutsideThePermissionIsUnreachable`・`anItemWithoutABookmarkIsFoundAtItsRecordedPath`(H2)・
`BookExistenceProbeRecordedPathTests.aBookWhoseRecordedVolumeIsGoneIsUnknown`(M3)。全体 2430 件が通り、`check-all.sh` も通った。

## 同じ種類の欠陥の横探し(FIX-21)

- 記録を移行より前に書く所(C1): `register` を呼ぶ所を `grep` した ―― 起動の準備より前に動くのは `AutoRenameStore.init`・
  `FolderSettingBookmarks.init`・本を開いたとき(`sourceFacts`)・履歴と最後の本の記録・コレクションへ足す。印にしたので、どれが先でも移行は走る。
- 記録の付け替えの外にある鍵(H1): `register` の札ごとに「その鍵が `BookRecordRelocator` の付け替えに入るか」を見た。`.history`・`.lastBook` だけが
  入らない(`.folderSetting` は `FolderSettingBookmarks.relocate`、`.autoRenameTarget` は `relocateTargets`、`.externalCover` は画像のパスで
  動かないもの、`.exportFolder` は計画 164 行で付いていかないと決めたもの)。
- 1 件ごとの `Volumes.current()`(M4): 上の一覧の `grep` で 13 か所。遅延にしたのでどれも UUID を読まない。
- 判定の前の stat(M5): `ItemStatus.judge` / `judgePath` の中で、ボリュームを見る前にパスへ触る所は M5 の 1 か所だけ(`judgePath` は先に見ている)。
- `.undetermined(url)` を「在る」に読む所(L1): `BookExistenceProbe.evaluate`(以前も使えないブックマークは記録したパスで見ていた ―― 消す判定ではない)、
  `StoredBookLocator`・`BookURLResolver`(開く・一覧に出すだけ)、`HomeInspectorBookView.readCollectionItem`(表示だけ)。消す判定に使うのは L1 だけ。
- 鍵の重複(L3): `register`(1 回の問い合わせで引いた辞書に足していく ―― 重ならない)、`migrateIfNeeded`(鍵の辞書でまとめる)を見た。
- 以前の値で記録を上書きする移行(L4): `AutoRenameStore.adoptLegacyVolumes`・`adoptLegacyBookmarks`、`CollectionStore.adoptLegacyAutoFolderVolumes`、
  `RecentFilesStore.adoptLegacyBookmarks`、`LastUsedFolderMemory.adoptLegacyBookmark`、`LayoutStore.resolvedExternalCoverURL` はどれも「記録が持てば記録」。
  `FolderSettingBookmarks.init` だけが違った。
- 非同期に読む手がかりで先に 1 度読む所(L5): `anchors(for:)` を待ってから使う所を見た(開く・コピー・表紙・インスペクタの情報)。どれも読み終えてから使う。
  タグの節だけが、読み終える前の相手で読んでいた。

## 確かめ(FIX-13・FIX-12)

直す前の形に戻すと落ちること(FIX-13): 直しの中身だけを直す前の形へ戻す差し替え(移行の条件・日時の比較・`rekey` の引き先・記録を写す 2 行・
ブックマーク無しの `.missing`・M5 の確かめ・L1 の `case`・L4 の条件)を当て、足したテストだけを走らせた(2026-12-13 20:55)。

| テスト | 直した形 | 直す前の形 |
|---|---|---|
| `ItemRecordsTests.migrationRunsEvenWhenRecordsWereWrittenFirst`(C1) | 通る | 落ちる(5 件) |
| `RecentFilesAndAccessTests.historyFollowsMovesWithoutARekey`(H1) | 通る | 落ちる(1 件) |
| `FolderMemoryTests.theLastBookFollowsMovesWithoutARekey`(H1) | 通る | 落ちる(2 件) |
| `RecentFilesAndAccessTests.historyWithoutABookmarkOpensByPath`(H1b) | 通る | 落ちる(1 件) |
| `ItemStatusTests.anUnusableBookmarkOnAnUnconnectedVolumeDoesNotTouchThePath`(M5) | 通る | 落ちる(3 件) |
| `ItemRecordsTests.migrationTakesTheNewestBookmark`(M6) | 通る | 落ちる(1 件) |
| `BookExistenceProbeRecordedPathTests.anUnusableBookmarkNeverMakesANonBookFolder`(L1) | 通る | 落ちる(1 件) |
| `ItemRecordsTests.twoOldKeysLandingOnOneNewKeyMerge`(L3) | 通る | 落ちる(2 件) |
| `ExternalMoveTests.folderSettingMigrationKeepsANewerBookmark`(L4) | 通る | 落ちる(2 件) |

テストで固定しないもの: M4(型の形の変更なので戻せない。下の量で確かめた。`ItemStatusTests.volumeUUIDsAreReadOnceWhenNeeded` は写しが値を
共有することだけを見る)、L5(画面の読み込みの順。節は相手が nil の間 `.task` で読まない ―― コードで確かめた)、L6a・L6b・L6c(答えが変わらない
置き換え。`PlaceKeyTests`・`FileBrowserTreePathTests`・`BookLocationTests.mountedVolumeUUIDsAreAvailable` がそのまま通る)。

失敗していた量(FIX-12、M4): 1 万件の判定を 1 件ごとに `Volumes.current()` で(UUID を照合しない材料。この Mac のマウント 109 件)。
直す前の形(作るたびに UUID を読む)12.79 秒 → 直した形 4.43 秒(残りはマウントの一覧と stat ―― `main` の実在確認も 1 件ごとにマウントの一覧を
読んでいた)。どれも `FileIO` の上。

L7(計画 101 行): 1 万件の `keep` は 0.08 秒、1 万行の移行(既に記録がある表へ)は 0.65 秒(メイン。起動の後に 1 回)。

# 2 回目のレビュー(2026-12-13、台帳の対策の後)

対象は 1 回目と同じ(ソースとテスト、分岐 `ffa6d4b9` からの 145 ファイル)。台帳の処置の表(`identity-dispositions.tsv`)が窓口の外でパスを揃える
関数を 7 件落とし、残りはレビューで見つけた。利用者の指示「進めて」(F1〜F5 の直しの問いへの答え)。

| # | 指摘 | 切り分け・仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 回数 | 影響範囲(FIX-14) | 判定 |
|---|---|---|---|---|---|---|---|---|
| F1 | シークレットフォルダ・スマートライブラリの対象フォルダ・よく使う項目が、登録する綴りを自前で揃える(`MountTable.normalized(url.standardizedFileURL.path)`。`/private` を外すかが実在で変わり、データ側の頭を扱わない)。呼ぶ側 3 か所も `standardizedFileURL.path` を渡す | 実装。CLAUDE.md「No feature manages file or folder paths on its own」・計画 R1(揃えは窓口 A)・`PlaceKey` の型コメント「登録・表示する綴りが要る所は `spelling(of:)`」 | 触れる(設定に残る綴り。比べるのは `PlaceKey` なので答えは同じ) | 綴りの違いは `/System/Volumes/Data` の下・無い `/private/var` などのまれな場面だけ | `PlaceKey.spelling(of:)` | 1 | `SecretFolderStore.add(_:)`・`add(paths:)`(呼び出し: サイドパネル・ファイルブラウザの右クリック・設定のパネル・保存データの読み込み)、`SmartLibraryStore.addFolder`(呼び出し: 対象フォルダの追加・保存データの読み込み)、`FavoriteLocationStore.path(for:)`(`add`・読み込み・`contains`)。比べる所はどれも `PlaceKey` のまま。メインの負担は文字列だけ(ファイルに触れなくなる) | 直す |
| F2 | 「フォルダへ移動」が打ったパスを `standardizedFileURL` で揃える | 実装。同上 | 触れない | まれ | `PlaceKey.spelling(of:)` | 1 | `FileBrowserGoToFolderSheet.resolve`(呼び出し: 候補の表示・決定)。決定の後は `ItemFacts.onDiskSpelling` で綴りを合わせる(変えない) | 直す |
| F3 | `FileOperationService.refersToSameEntry` が窓口 B の `ItemFacts.isSameEntry` と同じ処理を自前で持つ(窓口の口は誰も呼ばない) | 実装。計画 R1(同定の素材は窓口 B) | 触れない | ― | `ItemFacts.isSameEntry` | 1 | `isSameEntry`(改名・衝突の判定)。答えは同じ(lstat 2 回で dev と ino) | 直す |
| F4 | `ItemRecords.bookmarks(sharing:)`(async)を誰も呼ばず、呼ぶ側は同期の `bookmarksNow` を使う(口が 2 つ) | 実装。CLAUDE.md「one entry point per operation」 | 触れない | ― | ― | 1 | テスト 1 か所だけが呼ぶ。`bookmarksNow` に寄せて消す | 直す |
| F4b | `ItemFacts.isDirectory`・`isSymbolicLink` をアプリが呼ばない | 規則に反しない(値の型の読み口。窓口の口を増やすものではない) | 触れない | ― | ― | 1 | ― | 範囲外(FIX-16・17) |
| F5 | 窓口の `MountTable.entry(containing: URL)`・`isOnAnUnmountedVolume` が `standardizedFileURL` を通す(`/private` で始まるパスでは実在を見に行く ―― メインから多く呼ばれる)。`isOnAnUnmountedVolume` はデータ側の頭の付いた `/Volumes/…` を「繋がっている」と答える | 実装。`MountTable.isOnAnUnmountedVolume` の型コメント「パスの実体は見ない」・`ItemStatus.isVolumeConnected` のコメント | 触れない | まれ(綴りの違う場面だけ答えが変わる) | `PlaceKey.spelling(of:)`(`entry(containing: String)` は既に鍵で比べる) | 1 | `entry(containing: URL)` を通る `isRemote(_:)`・`isLocal`・`areOnSameVolume`・`volumeIdentifier`、`isOnAnUnmountedVolume`(呼び出し 60 か所余り)。綴りの揃え方だけが変わり、`.`・`..`・`/private`・末尾の `/` の答えは同じ | 直す |

## 2 回目の確かめ(FIX-13・FIX-21)

直す前の形に戻すと落ちること(FIX-13、2026-12-13 22:17): F1・F2・F5 の直しの中身(5 ファイルの差分)だけを戻し、足したテスト 3 件を走らせた ――
`SecretFolderTests.folderSettingsRegisterTheSharedSpelling`(3 件の失敗)・`FileBrowserGoMenuTests.resolvesPaths`(1 件)・
`MountTableTests.absentVolumeIsReportedAsUnmounted`(1 件)がすべて落ち、直した形で通る。F3・F4 は答えの変わらない置き換えで、
`ItemFactsTests.isSameEntry`・ファイル操作のテスト・`ItemRecordsTests` がそのまま通る。全体 2431 件が通り(警告をエラーにして)、`check-all.sh` も通った。
tccd の問い合わせは事前確認 1 件だけ(画面は出ない)。

同じ種類の横探し(FIX-21): アプリの中の `standardizedFileURL.path` を全部見た(24 か所)。残るのはボリュームの一覧・取り外しの鍵(マウントの一覧の
パスで、`/Volumes/<名前>` は綴りの違いが無い)、ファイル操作の手順(`FileOperationPreflight.walk`・移動の前の確かめ)、アプリの保管庫の確かめ
(`CollectionCoverSourceStore`)、アプリの候補の重複除き(`OpenWithApplications`)で、台帳の処置の表の区分のとおり。利用者のフォルダの綴りを
保存する所は F1 の 3 つだけだった。
