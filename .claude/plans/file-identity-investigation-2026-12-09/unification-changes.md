# R9–R13 に従わせたとき、利用者に何が変わるか(ee5797ab の時点)

- 読んだもの: `git show ee5797ab:<path>` / `git grep … ee5797ab` だけ。行番号はすべて ee5797ab のもの。パスは特に断らなければ `qooViewer/` からの相対。
- 出発点は `.claude/plans/file-identity-investigation-2026-12-09/behaviour-and-usage.md` の Part 3(J1–J71、N1–N28、D1–D12)。使った行は ee5797ab のコードで行番号と中身を確かめ直した(J1・J4–J8・J9–J11・J14–J19・J20–J28・J46–J49・J52–J58・J65–J69・J71、N1・N5–N7・N16–N19 は本文を読み、その他は宣言の行を確かめた)。
- 証拠の記号: A1 = コードを読んだ(file:line)、C = コメント・文書の引用(file:line)。推測は書かない。コードから決まらないものは「不明」と理由(B = OS の振る舞いで、測ることが要る)。
- 蔵書の名前は書いていない。例のパスはすべて合成(`<VOL>/A/book.zip` など)。

## 0. 読み方と、表を作るときに置いた前提

1. **判定の付け方**: 「規則に従わせたとき、今と比べて利用者の目に見えるもの(文言・行が消える/残る・淡色・付け替わる/付け替わらない・シークレット扱いになる、など)が変わるか」。
   - 【変わる】= 見えるものが変わる。
   - 【変わらない】= 内部の答えが変わっても、見えるものは同じ(規則の「答えをどう見せるかは各機能が持つ」「R9–R13 で変わらないものは今のまま」に従い、機能の今の見せ方を保つ)。
   - 【不明】= 規則の文からは決まらない(要決定)か、OS の振る舞い次第(B)。
2. **R10 の 6 通りを OS の答えへ当てた形**(この表の前提。規則の文に書かれていないので、ずれていれば読み替えが要る):
   在る = stat/fileExists が成功(ブックマーク経由なら解いた先が在る)/ 無い = 繋がっているボリュームで ENOENT・ENOTDIR、またはブックマークが「そのファイルは無い」/ ゴミ箱の中 = 解いた先が `.Trash`・`.Trashes` の下 / 繋がっていない = マウント表に無い / 応答しない = 期限切れ・EIO・ETIMEDOUT / 権限が無い = EPERM・EACCES。
   **6 通りのどれにも当たらない今の答えが 2 つある**: (a) ブックマークのデータが使えない(スコープ付きで 259、解き直すと成功 —— `BookLocation.unreachable`、A1 Services/BookLocationResolver.swift:103-106, 147-148)、(b) ブックマークは届かないが記録したパスに何かある(`.unreachable`、A1 同 :111)。この 2 つは各行で【不明】にした。
3. **R11 の NFC はほとんどの比較で既に効いている**: Swift の `String` の `==`・`hasPrefix`・`Set`/`Dictionary` の鍵は正準等価で比べる(C ViewModels/SecretFolderStore.swift:61-63「`String` の `hasPrefix`(正準等価で比べるので遅い)」)。NFC/NFD の違いで今と答えが変わるのは、バイト列・`Data`・NSString で比べる所だけ。なので R11 で見えるものが変わるのは、ほぼ **大文字小文字を区別しなくなること**(と、まれな `/private`・`/System/Volumes/Data`・`..`)。
   - 既定の APFS は大小を区別しないので、同じフォルダが別の大小で綴られるのは「打ったパス」「アプリの外で大小だけ改名した後の古い記録」くらい。
   - **大小を区別するボリューム(大小区別の APFS・一部の NAS の SMB 共有)では、大小だけ違う別のフォルダが並びうる**。R11 はそれを 1 つと見なす —— 下の「消す・書き換える」の一覧の多くはここから来る(まれ。頻度は不明 B)。
4. **R9 の効き方の前提**: 「リンクを通った綴りで記録した本のブックマークは、リンク先の実在のパスへ解ける」はコメントの観察だけ(C ViewModels/BookSavedDataEraser.swift:186-188)で測っていない(不明 B)。R9 で「付け替えなくなる」と書いた行はすべてこの前提に乗っている。

## 1. 件数(規則ごとの判定。1 行に規則が 2 つあるものは規則ごとに数えた)

| 規則 | 【変わる】 | 【変わらない】 | 【不明】 | 計 |
|---|---|---|---|---|
| R9(同じ場所かの判定) | 5 | 14 | 5 | 24 |
| R10(在るかの 6 通り・消すのは無い/ゴミ箱だけ) | 5 | 34 | 12 | 51 |
| R11(パスの比べ方) | 12 | 17 | 3 | 32 |
| R12(外での移動の追従) | 10 | 6 | 4 | 20 |
| R13(差し替わったかの判定) | 1 | 9 | 4 | 14 |
| 規則の範囲外(同一性・ネットワークの判定など。R9–R13 のどれも当たらない) | 0 | 12 | 0 | 12 |
| 計 | 33 | 92 | 28 | 153 |

- R11 の【変わる】12 のうち 8 は「大小を区別するボリュームでだけ」起きる(R11-5・6・10・12・14・16・28・29)。R11-4・R11-13 は両方で起きる。既定の APFS だけで見えるのは R11-2(大小だけの改名を追わなくなる)・R11-18(履歴の重複)。
- 【変わらない】のうち R10 の多くは「内部の答えは 6 通りに変わるが、機能の今の見せ方を保つ」もの。

## 2. 規則ごとの表

### 2-1. R9 —— 同じ場所かの判定を `BookExistenceProbe.isSamePlace` 1 つに

| # | 関数(file:line) | 今の振る舞い(根拠) | R9 に従うと | 利用者に見える違い | 判定 |
|---|---|---|---|---|---|
| R9-1 | J46 `BookExistenceProbe.isSamePlace` ViewModels/BookSavedDataEraser.swift:190 | 記録したパスと解いた先を `comparablePath` で比べ、違えば記録側のリンクを解いて比べ直す(A1 :191-193) | 統一先そのもの | なし(ただし中の比べ方が R11 になると大小だけの改名を「同じ場所」と見る → R11-2) | 【変わらない】 |
| R9-2 | J5 `locateAtRecordedPath` :83(`evaluateAtRecordedPath` :77) | J46 を使う(A1 :92) | 同じ | なし | 【変わらない】 |
| R9-3 | J6 `movedDestination` :108(ExternalMoveSweeper) | J46 を使う(A1 :115) | 同じ | なし | 【変わらない】 |
| R9-4 | J7 `isNonBookFolderAtRecordedPath` :124 | J46 を使う(A1 :127) | 同じ | なし | 【変わらない】 |
| R9-5 | J48 `FolderSettingBookmarks.movedFolders` ViewModels/FolderSettingBookmarks.swift:52 | `comparablePath` だけで比べ、記録側のリンクを解かない(A1 :58-63)。違えば「動いた」として、シークレットフォルダ・スマートライブラリの対象フォルダ・自動登録フォルダの設定のパスと、**その中の本の保存データ一式**を解いた先(実在のパス)へ付け替える(A1 App/AppStores.swift:532-543)。契機は起動・アクティブ化・ボリュームを付けたとき(A1 AppStores.swift:343, 366-371) | リンクの綴りで足したフォルダは「同じ場所」→ 付け替えない | 環境設定のシークレットフォルダ・対象フォルダの一覧が、選んだときの綴り(リンク)のまま残る。その中の本の保存データの bookID もリンクの綴りのまま(今は実在のパスへ書き換わり、リンクから開くと開いたときの追従で戻る)。自動登録フォルダは登録のときに実在のパスにしてある(N22)ので、この行では動かない | 【変わる】(前提 0-4、不明 B) |
| R9-6 | J49 `CollectionStore.reportBooksFoundAtNewPaths` ViewModels/CollectionStore.swift:1817 | `comparablePath` だけで比べる(A1 :1824)。リンクの綴りで登録した本は、実在確認(起動・アクティブ化・ボリュームの着脱、A1 CollectionStore.swift:115-126)のたびに「別の場所に見つかった」として保存データ一式を実在のパスへ付け替える(起動の間に同じ本は 1 回、A1 AppStores.swift:580) | 「同じ場所」→ 付け替えない | コレクションの本の bookID(題名の元・並べ替え・メタデータの編集の一覧)がリンクの綴りのまま。リンクから開くたびに付け替えが戻る往復(C BookSavedDataEraser.swift:186-188 が起動時の掃き出しで直した形)がコレクションの本でも止まる | 【変わる】(前提 0-4) |
| R9-7 | J18 `RecentFilesStore.revalidate` ViewModels/RecentFilesStore.swift:737 | 残す行のパスを毎回、解いた先へ書き換える(A1 :760-761)。リンクの綴りで開いた本は実在のパスへ | 同じ場所なら書き換えない(本当に動いたときだけ書き換える = R12) | 履歴の行のパス(ツールチップ等)がリンクの綴りのまま。本そのものがリンクなら表示名(最後の成分)も今と変わる | 【変わる】(前提 0-4。履歴のブックマークがどちらへ解けるかは survey の不明 1a-2 (g)) |
| R9-8 | `RecentFilesStore.insert` の重複の判定 RecentFilesStore.swift:221(N19) | 素の `path ==` で古い行を外す(A1 :221)。同じ本をリンクの綴りと実在のパスで開くと履歴に 2 行 | R9 で同じ場所 → 1 行にまとまる | 履歴の重複が消える。ただし R9 はリンクを解く(ファイルに触る)ので、メインで同期に呼ぶ今の insert のままでは書けない —— 形は要決定 | 【変わる】 |
| R9-9 | J52–J55 `reconcileBookIDIfMoved`(BookmarkStore.swift:330 / LayoutStore.swift:206 / BookMetadataStore.swift:529 / CollectionStore.swift:1532) | 開いた本の bookID に行が無く、iノードが一致する行があれば、その行を**開いた綴り**へ書き換える(A1 BookmarkStore.swift:331-342 ほか、呼び出し AppState.swift:1640-1667)。リンクの綴りの行を実在のパスで開くと実在のパスへ、その逆も | R9 は「リンクの綴りを実体のパスへ書き換えない」。ところがビューアは開いた bookID の文字列で行を引く(A1 ViewerViewModel.swift:655-660) | 書き換えを止めるだけだと、実在のパスで開いたときに行が見つからず新しい行ができ、保存データが 2 か所に割れて見える(ブックマーク・レイアウトが消えたように見える)。止めるなら行の引き方も R9 に揃える必要がある | 【不明】(要決定) |
| R9-10 | J57 自動リネームの移動の候補 Services/AutoRename/AutoRenameService.swift:591 | 対象が `.disabledMissing` のときだけ、ブックマークを直に解いて `AutoRename.canonicalPath` の綴りを候補に出す(A1 :609-641) | 同じ場所かの比べ方を J46 にすると、リンクの綴りで登録した対象の扱いが変わりうる | 自動リネームの対象にリンクのパスを登録できるか自体が分からない(survey の不明 1b §6 (g)) | 【不明】 |
| R9-11 | J58 `FileSystemChange.relocatedPath` Services/FileOperations/FileSystemChange.swift:85 | アプリの中の移動の元パスの下にあるかを文字列の前方一致だけで見る(A1 :87-95, 100-110)。リンクの綴りで記録したものは当たらず、付け替わらない | 「記録した綴りのリンクを解いた先」で当てると、当たった記録は**新しい実在のパス**(移動先)へ書き換わる —— R9 の「リンクの綴りを実体のパスへ書き換えない」と両立しない | 今はリンクの綴りの記録は付いてこない(リンク先を改名すればリンク自体が切れる)。どちらに倒すか要決定 | 【不明】(要決定) |
| R9-12 | J67 `LastActiveBookStore.record` の重複判定 ViewModels/LastActiveBookStore.swift:45-47 | パス文字列が同じ かつ iノードが同じなら書き直さない | 同じ場所なら書き直さない | 書き直すかどうかだけ(次の起動で開く本は同じ)。見えるものは無い | 【変わらない】 |
| R9-13 | J22 `LastBookPresence.probe` Services/LastBookPresence.swift:22 | ブックマークをたどらず、開いたときのパスだけを見る(C :10-12) | 同じ場所の判定を使わない設計 | なし | 【変わらない】 |
| R9-14 | N6(= J46) | — | — | — | 【変わらない】 |
| R9-15 | N11 `FileOperationService.overlaps`/`isSameEntry`/`isSameItemOrInside`/`comparisonForms` FileOperationService.swift:1525-1642 | 親のリンクを解いた綴りも足して「同じ項目か・中か」を見る(A1 :1603) | R9 は記録側のリンクだけを解く。ファイル操作の安全の判定(自分の中へのコピー・同じ項目の上書き)へ当てると片側しか解かなくなる | 当てるとリンク経由の「自分の中へ貼る」を見逃しうる。ファイル操作の判定は R9 の対象外とするのが今と同じ | 【不明】(対象か要決定) |
| R9-16 | N12 `isOnSameVolume`/`containsMountPoint`/`withLocksLifted` FileOperationService.swift:199/1651/219 | 親をリンクを解いてから比べる | 同上 | 同上 | 【変わらない】(ファイル操作の内部。R9-15 で決める) |
| R9-17 | N13 `FileOperationPreflight.checkNotInsideSource` FileOperationPreflight.swift:284 | 両側を `resolvingSymlinksInPath` で揃えて素の前方一致 | 同上 | 同上 | 【変わらない】(同上) |
| R9-18 | N20 `FileBrowserState.watchedFolderSpellings` ViewModels/FileBrowserState.swift:1654 | FSEvents の綴り合わせ(保存しない) | 対象外 | なし | 【変わらない】 |
| R9-19 | N22 `CollectionStore.AutoFolder.canonicalBlocking/canonical` CollectionStore.swift:1356/1365 | 自動登録フォルダを登録するときにリンクを辿って実在のパス・ディスク上の綴りへ**書き換えて**保存する(A1 :1357-1361、CLAUDE.md の自動登録フォルダの項 C) | 書き換えない(選んだ綴りで保存)。同期の確認(J50 の `DirectChildMatcher`)は R9 の判定で比べる必要がある | 新しく登録する自動登録/同期フォルダが、コレクションの設定で選んだ綴り(リンク)のまま表示される。既に保存してある実在のパスは書き換えない(R9 は書き換えない側)ので今のまま | 【変わる】(新しい登録だけ) |
| R9-20 | N23 `FileBrowserLinkResolver.followSymbolicLinks` FileBrowserLinkResolver.swift:204 | 開く・移動のためにリンクを辿る(保存しない) | 対象外 | なし | 【変わらない】 |
| R9-21 | N24 `FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes` Models/FileBrowserTreeWatchPlan.swift:68 | FSEvents の実在のパスをツリーの行へ戻す(保存しない) | 対象外 | なし | 【変わらない】 |
| R9-22 | N25 `SmartLibraryScanner.pathRespeller` Services/SmartLibraryScanner.swift:52 | `realpath` した根の下のパスを利用者の綴りへ書き戻す(実体 → 綴り) | 既に「リンクの綴りを保つ」側 | なし | 【変わらない】 |
| R9-23 | `FolderAccessStore` の一覧のパス(`adoptResolvedFolder` ViewModels/FolderAccessStore.swift:452-460) | 許可のブックマークを解いた先(実在のパス)を一覧のパスにする(A1 :453, :460)。リンクの綴りの本のパスは `isPathCovered` で覆われない(survey の不明 1a-4 (g)) | R9 は「同じ場所か」。`isPathCovered` は「配下か」なので、R9 をそのまま当てる形が決まらない | — | 【不明】 |
| R9-24 | `AppStores.followFolderSettingsMovedOutsideTheApp` AppStores.swift:532 | J48 の結果をそのまま配る | J48 に従う | R9-5 と同じ(数えは R9-5) | 【変わらない】(R9-5 へまとめた) |

### 2-2. R10 —— 在るかの答えを 6 通りに、消す・外すのは「無い」「ゴミ箱の中」だけ(一覧で尋ねてから)

| # | 関数(file:line) | 今の振る舞い(根拠) | R10 に従うと | 利用者に見える違い | 判定 |
|---|---|---|---|---|---|
| R10-1 | J1 `BookLocationResolver.resolve` Services/BookLocationResolver.swift:80 —— ゴミ箱 | 解いた先がゴミ箱の中なら「在る」に数えず(:102)、記録パスが空でボリュームが付いていれば `.missing`(:111-114)。コレクションで淡色、起動時の「見つからない本を外す」一覧(A1 CollectionStore.swift:2051-2067、ContentView.swift:1126-1137)に載る | ゴミ箱の中。消してよい答えなので一覧に載るのは同じ | なし(文言「見つかりません」も同じ) | 【変わらない】 |
| R10-2 | J1 —— 応答しない共有 | 期限なし。ブックマークが解けて `fileExists` が偽(応答しない)なら、記録パスの `fileExists` も偽 → UUID を持たないネットワークの本は `/Volumes/<名前>` がマウント表にあるので `.missing`(A1 :102 → :111 → :113, :182-185) | 応答しない。消さない | 眠った NAS の本が起動時の「見つからない本を外す」一覧に載らなくなる(今は載りうる)。ただしブックマークの解決自体が応答しない共有で成功するかは不明 B | 【変わる】(起こる頻度は不明 B) |
| R10-3 | J1 —— ブックマークのデータが使えない / 記録パスに何かある | どちらも `.unreachable`(:106, :111)。淡色、開こうとすると「場所を読めないため開けません」(A1 CollectionDetailView.swift:122-130、CrossFeatureActions.swift:366-374)。一覧には載らない | 6 通りのどれに当たるか決まらない(0-2) | 「無い」に当てれば一覧に載る(消す側へ動く)、「在る」なら淡色が消えて開ける側へ | 【不明】(要決定) |
| R10-4 | J1 —— 繋がっていない | `.volumeUnavailable`(:113-114)。淡色、「ボリュームが見つかりません」 | 繋がっていない | なし | 【変わらない】 |
| R10-5 | J2 `isVolumeAvailable` :172 / J3 `saysNoSuchFile` :149 | 「繋がっていない」「無い」を決める部品 | 同じ答え | なし(ただし D3 の「繋がっていない」の判定を 1 つに揃える形次第 → R10-30) | 【変わらない】 |
| R10-6 | J4 `BookExistenceProbe.evaluate()` BookSavedDataEraser.swift:52 | アプリから呼ぶ所が無い(`git grep '\.evaluate()'` の当たりはテストだけ) | — | なし | 【変わらない】 |
| R10-7 | J5 `locateAtRecordedPath` —— ゴミ箱 | `(.missing, nil)`(A1 :90)。保存データの削除ウインドウの「見つからないものだけ」に出る(A1 LibraryCleanupViewModel.swift:322-331)、メタデータの編集で灰色(A1 MetadataEditorView.swift:310-336) | ゴミ箱の中(消してよい) | なし | 【変わらない】 |
| R10-8 | J5 —— 応答しない共有 | 解いた先の `fileExists` が偽なら `.missing`(A1 :180)。ブックマークが解けなければ記録パスの `fileExists` が偽で、許可済みの配下かつ未マウントでなければ `.missing`(A1 :97-100)。削除ウインドウとメタデータの編集はネットワークの本も確かめる(フィルタ無し、A1 LibraryCleanupViewModel.swift:322-331) | 応答しない(消す答えではない) | 削除ウインドウの「見つからないものだけ」と、メタデータの編集の灰色・「見つからない本」から、眠った共有の本が外れる(今は「見つからない」として削除を選べる) | 【変わる】 |
| R10-9 | J5 —— 繋がっていない / 権限が無い(ブックマーク無し) | どちらも `.unknown`(A1 :100) | 繋がっていない / 権限が無い | 削除ウインドウでは同じ「不明」の見せ方のまま | 【変わらない】 |
| R10-10 | J8 `StoredBookLocator.resolveNow/resolve` Services/StoredBookLocator.swift:49/82 | 解いてスコープを開いて在る・ゴミ箱の外(:50-55)→ 記録パス(:57-59)。答えは `.found/.notFound/.timedOut`(:26-31) | 6 通りに分かれるが、機能の見せ方(見つからない/応答しない)は今のまま | なし | 【変わらない】 |
| R10-11 | J9 `BookURLResolver.resolvedURL` Services/BookURLResolver.swift:32 | ゴミ箱を見ない・スコープを開かない(A1 :45-48)。書き出しウインドウはゴミ箱の中の本も「在る」として扱う(呼び出し BookExportViewModel.swift:554) | ゴミ箱の中は「在る」ではなくなる。書き出しがそれをどう扱うかは機能が今まで持っていない分岐 | 「ゴミ箱の中 → 見つからない」に倒せば、ゴミ箱の本を書き出せなくなる(ほかの入口と揃う、D1)。「在る扱い」なら今のまま | 【不明】(要決定) |
| R10-12 | J10 `LayoutStore.resolvedURL(bookmarkData:bookID:)` ViewModels/LayoutStore.swift:180 | 同上(ゴミ箱・スコープなし、A1 :183-191)。呼び出し: 保存データの読み込み・ブックマーク一覧・ブックマークの一括改名(LibraryImportExportService.swift:482-484、BookmarkListView.swift:2273-2275、BulkRenameBookmarksSheet.swift:459-460) | 同上 | 同上 | 【不明】(要決定) |
| R10-13 | J11 `CollectionStore.existingURL` CollectionStore.swift:1624 | ゴミ箱・無い → nil(A1 :1628-1631) | 6 通り。見せ方は今のまま | なし | 【変わらない】 |
| R10-14 | J12 `CollectionStore.resolvedURL(for:)` :1617 | アプリ内の呼び出しなし | — | なし | 【変わらない】 |
| R10-15 | J13 `CollectionStore.location(for:)` :1651 | アプリ内の呼び出しなし(テストのみ) | — | なし | 【変わらない】 |
| R10-16 | J14 `CollectionItemOpenProbe.resolve/location(of:)` Views/Welcome/CollectionItemOpening.swift:50/67 | `existingURL` → 駄目なら J1 の理由で書き分け、45 秒で `.timedOut`(A1 :48-75) | J1 に従う | J1 の (a)(b) の当て方次第(R10-3)。ほかは今のまま | 【変わらない】(R10-3 へまとめた) |
| R10-17 | J15 `LastActiveBookStore.resolve(bookmarkData:)` ViewModels/LastActiveBookStore.swift:100 | 解決失敗・ゴミ箱・無いで nil → ホームのまま、記録は消さない(A1 :103-114) | 6 通り。ホームのままは同じ | なし | 【変わらない】 |
| R10-18 | J16 `BookSequence.Probe.resolve` Models/BookSequence.swift:63 | 見つからない本は飛ばす(A1 :66-67) | 同じ | なし | 【変わらない】 |
| R10-19 | J17 `RecentFilesStore.probeForOpening` —— 権限が無い | 解決に失敗したか在るかの確かめに失敗した後、stat が EPERM/EACCES なら「無い」→ **行を取り除き**「“…”が見つかりません。」(A1 RecentFilesStore.swift:317-337, 296-299, 354-358, 373-376)。コメントは、許可の無さを「応答しません」にすると消した本の行が残り続けるので「無い」にした、と書く(C :327-329) | 権限が無い → 消さない | 履歴から開こうとして許可の無い場所の本だった場合、行が残る。文言は履歴に「権限が無い」用の文が無い(今ある 4 つは volumeNotConnected / inTrash / missing / timedOut、A1 :342-382)ので、どれを出すか要決定。前に退けた設計(C :328-329)と逆になる | 【変わる】(行が残る。文言は不明) |
| R10-20 | J17 —— 記録パスに何かある | ブックマークの解決に失敗し、記録パスの stat が**成功**しても「無い」→ 行を取り除く(A1 :317-318, :334) | 0-2 (b) と同じく、6 通りのどれかが決まらない(「在る」なら行は残る) | — | 【不明】 |
| R10-21 | J17 —— 取り除き方 | 押した 1 行をその場で取り除き、知らせる(一覧で尋ねない)(A1 :262-266, :402-404) | R10 は「今と同じく一覧で尋ねてから」。履歴が「保存データ」に入るかで決まる(CLAUDE.md は履歴を取り消せる保存データの削除に数える —— C CLAUDE.md「Deleting saved data the user made is undoable」) | 入るなら尋ねる一覧が新しく要る(「新しい機能を足さない」と衝突)。入らないなら今のまま | 【不明】(要決定) |
| R10-22 | J18 `RecentFilesStore.revalidate` —— 落とす条件 | 起動・アクティブ化・着脱のたびに、繋がっていないボリュームの行は残し(:741-743)、**ブックマークの解決失敗(理由を見ない)・ゴミ箱・スコープを開いた `fileExists` の偽**で黙って落とす(A1 :745, :755-757) | 落とすのは「無い」「ゴミ箱の中」だけ。応答しない・権限が無い・ブックマークのデータが使えない、は残す | 眠った NAS の上の本の履歴が、アクティブ化のたびに黙って消えなくなる | 【変わる】 |
| R10-23 | J18 —— 黙って落とすこと自体 | 尋ねずに落とす(A1 :718-721) | R10-21 と同じ問い | 同上 | 【不明】(R10-21 で決める。数えは R10-21) |
| R10-24 | J19 `HomeInspectorBookView.readCollectionItem` Views/Welcome/Inspector/HomeInspectorBookView.swift:338 | ゴミ箱なら記録パスで読み、無ければ空(A1 :342-347) | 6 通り。見せ方(空)は同じ | なし | 【変わらない】 |
| R10-25 | J20 `LayoutStore.resolvedExternalCoverURL` LayoutStore.swift:1002 | 書き出し用のカバー画像。ゴミ箱を見ない(A1 :1005) | ゴミ箱の中は「在る」でなくなる。カバーの扱いは機能に分岐が無い | 「ゴミ箱の中 → 使わない」なら、ゴミ箱へ入れた画像が書き出しのカバーに使われなくなる | 【不明】(要決定) |
| R10-26 | J21 `HomeInspectorTagsSection.withAccess` Views/Welcome/Inspector/HomeInspectorTagsSection.swift:287 | ゴミ箱なら対象のパスのまま読み書き(A1 :288-295) | 同じ見せ方 | なし | 【変わらない】 |
| R10-27 | J22 `LastBookPresence.probe` Services/LastBookPresence.swift:35 | 繋がっていない → `.absent`(ボタン淡色・「“…”が見つかりません」)(A1 :38、HomeLastBookButton.swift:89-93)。EPERM など → `.unknown`(状態を変えない)(A1 :46-48) | 繋がっていない / 権限が無い。ボタンの見せ方は今のまま(淡色・状態を変えない) | なし | 【変わらない】 |
| R10-28 | J23 `SmartBookOpenProbe.presence` Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:28 | 繋がっていない / 無い / それ以外は `.unreadable`(EPERM も EIO も)(A1 :29-35)。文言は BookNotFoundText(SmartLibraryPane.swift:1063-1070) | 権限が無い と 応答しない に分かれるが、どちらも今の「場所を読めないため開けません」のまま | なし | 【変わらない】 |
| R10-29 | J24 `ReplaceBackupJournal.presence` Services/FileOperations/ReplaceBackupJournal.swift:163 | 無い(繋がっていて ENOENT)のときだけ記録を捨てる。繋がっていない・EPERM は残す(A1 :164-168, :115-127) | アプリ内の記録(利用者の保存データではない)。答えの当て方は今と同じ | なし | 【変わらない】 |
| R10-30 | J25 `AutoRenameTargetProbe.availability` Services/AutoRename/AutoRenameScanning.swift:30 | 同じ `/Volumes/<名前>` に別のボリューム(UUID 違い)→ `.volumeNotConnected`(A1 :35-37)。EPERM と EIO などはどちらも `.noAccess`(A1 :40-45) | 6 通り。見せ方は今のまま | なし。ただし「繋がっていない」の判定を 1 つにするとき、J32 のような文字列だけの判定へ揃えると、別のディスクが同じ名前で付いているときに `.missing` → 自動で OFF(R10-31)へ進む | 【変わらない】(D3 の揃え方次第で消す側へ動く —— 一覧 §4-6) |
| R10-31 | J26 自動リネームの「無いと確定」 AutoRenameService.swift:525-543 → `AutoRenameStore.markMissing` ViewModels/AutoRenameStore.swift:246 | `.missing` が続いたら対象を自動で OFF(`.disabledMissing`)にし、移動の候補を出す(A1)。尋ねない | R10 の「外すのは一覧で尋ねてから」に、対象を OFF にすることが入るか | 入るなら尋ねる手順が新しく要る。入らないなら今のまま | 【不明】(要決定) |
| R10-32 | J27 `CollectionStore.syncFolderStatus` CollectionStore.swift:1896 | 削除の候補(`.missing`)は「繋がっていて、許可があり、パスに無く、ブックマークが『無い』」だけ。ゴミ箱の中・動いた・繋がっていない・許可なしは `.unknown`(何もしない)(A1 :1906-1918) | ゴミ箱の中は R10 では消してよい答えだが、同期の見せ方は「何もしない」(2026-12-06 の利用者の決定、C CollectionStore.swift:1959-1963) | なし | 【変わらない】 |
| R10-33 | J28 `FolderExistenceProbe.isDirectory` Views/Welcome/CollectionAutoFolderRow.swift:269 | `fileExists` の偽なら「そのフォルダは見つかりませんでした。」、在って許可が無ければ「…読む許可が必要です」(A1 CollectionAutoFolderRow.swift:58-70)。stat を断られた(EPERM)場所・繋がっていないボリュームも `fileExists` が偽 → 「見つかりませんでした」 | 権限が無い → 今ある「許可が必要です」の文へ。繋がっていない → この行に文が無い | 許可の無い場所を打ったとき、文言が「見つかりませんでした」から「許可が必要です」へ変わる(サンドボックスがその stat を断るかは不明 B —— C RecentFilesStore.swift:328「断ることがある」)。繋がっていないときの文は要決定 | 【変わる】(繋がっていない場合は不明) |
| R10-34 | J29 `FileOperationService.itemExists` FileOperationService.swift:1664 | `lstat` が 0 か(ファイル操作の衝突の判定) | ファイル操作の内部。R10 の対象とすると衝突の扱いが変わりうる | 今のまま扱うなら無し | 【不明】(対象か要決定) |
| R10-35 | J30 `ShelfFolderResolver.isSingleBookFolder` Services/ShelfFolderResolver.swift:125 | 在るかではなく本か | 対象外 | なし | 【変わらない】 |
| R10-36 | J32 `MountTable.isOnAnUnmountedVolume` MountTable.swift:119 | 「繋がっていない」の文字列だけの判定 | 統一先の部品 | なし | 【変わらない】 |
| R10-37 | J36 `mountedVolumeUUIDs` BookLocationResolver.swift:71 | ローカルだけの UUID 集合 | 部品 | なし | 【変わらない】 |
| R10-38 | D3(J2 / J32 / J27 / J25 / NonBookFolderSweeper の照合)の揃え方 | 「繋がっていない」を UUID で見るもの(J2、J25、J27、NonBookFolderSweeper.swift:54-59)と、`/Volumes/<名前>` の文字列だけで見るもの(J32 → J17・J18・J22・J23・J24)が並ぶ | 1 つにする | UUID 側へ揃えると: 同じ名前の別のディスクが付いているとき、履歴の行が残り(今は解決の結果で落ちうる)・直前の本のボタンは「在る/無い」を見に行かなくなる。文字列側へ揃えると: 自動リネームが別のディスクの上で「無い」→ OFF、NonBookFolderSweeper が別のディスクの同じパスのフォルダを見て保存データを消しうる | 【不明】(要決定。§4-6) |
| R10-39 | J41 `DirectoryProbe.mayReadUnentered` 他 DirectoryProbe.swift:97 | TCC の保護下を読まない判定 | 対象外 | なし | 【変わらない】 |
| R10-40 | J42 `BookLocationResolver.isInTrash` :119 | パス成分に `.Trash`/`.Trashes` | 「ゴミ箱の中」の統一先 | なし | 【変わらない】 |
| R10-41 | J43 自動リネームのゴミ箱判定 AutoRenameService.swift:628 | 部分文字列(`/.Trash/`・`/.Trashes/`・末尾 `/.Trash`) | J42 に揃う | 違うのは解いた先が `/.Trashes` そのもののときだけ(対象フォルダがそこへ解けることは事実上無い) | 【変わらない】 |
| R10-42 | J44 `TrashAvailability.hasTrash` TrashAvailability.swift:29 | ゴミ箱を使えるボリュームか | 対象外 | なし | 【変わらない】 |
| R10-43 | J45 `VolumeUnmounting`/`isVolumeOrMountPoint`/`isVolumeRoot` | ボリュームか | 対象外 | なし | 【変わらない】 |
| R10-44 | J50 `CollectionStore.syncReviewItems` CollectionStore.swift:1964 | found でフォルダの外 → 尋ねる、missing でゴミ箱の外 → 尋ねる、ゴミ箱の中は尋ねない(A1 :1971-1977) | ゴミ箱の中を尋ねないのは同期の見せ方(利用者の決定) | なし | 【変わらない】 |
| R10-45 | J51 同期の「ゴミ箱の中」 CollectionStore.swift:1741-1744 | missing の同期の本だけ解き直して判定 | R10 のゴミ箱の中がそのまま使える | なし | 【変わらない】 |
| R10-46 | J69 `FolderAccessStore.rebuildGrants` ViewModels/FolderAccessStore.swift:272 | 環境設定の許可の状態は active / notConnected / resolving / unresolvable(A1 :277-288)。許可を自動で消すことは無い | 6 通りに分けるか、今の 4 つのまま見せるか | 今のまま見せるなら無し | 【変わらない】 |
| R10-47 | `AppStores.probeExistence`(メタデータ生成) App/AppStores.swift:553 | 期限 5 秒で確かめられなかった本は「無い」側(行の無い本を並べない、この起動の間だけ)(A1 :561-568、C :547-550) | 応答しない。並べない見せ方は同じ | なし | 【変わらない】 |
| R10-48 | `NonBookFolderSweeper.sweep` ViewModels/NonBookFolderSweeper.swift:22 | 「その場所に在って中を読めて本ではない」フォルダの保存データ一式を、起動時に**尋ねずに**消す(A1 :61-69) | R10 の「消すのは無い・ゴミ箱の中だけ、一覧で尋ねてから」をそのまま読むと、在るものを消すこの掃除は止まる | 止まれば、棚を 1 冊として開いていた頃の記録がメタデータの編集などに残り続ける(C :6-8)。R10 の対象か要決定 | 【不明】(要決定) |
| R10-49 | `FileBrowserListing` の一覧の失敗 Services/FileBrowser/FileBrowserListing.swift:98,110 | 表示中のフォルダが無い → 繋がっていなければ volumeUnavailable、それ以外 notFound | 保存データではない。見せ方は今のまま | なし | 【変わらない】 |
| R10-50 | `CollectionStore.missingBookSweep` CollectionStore.swift:2051 | J1 の `.missing` だけを一覧に載せる(A1 :2055) | J1 に従う | R10-2 の分だけ(数えは R10-2) | 【変わらない】 |
| R10-51 | J1 —— 期限 | 実在確認に期限が無い(応答しない共有で終わらない —— 確認の結果が出ないだけ、C BookLocationResolver.swift:56-61) | 「応答しない」を答えとして出すには期限が要る。コレクションの一覧には「応答しない」の見せ方が無い | 新しい見せ方を足さないなら、答えが出ないまま(今と同じ)になる | 【不明】 |

### 2-3. R11 —— パスの比べ方を 1 つに(`..` を解く・先頭の `/private` と `/System/Volumes/Data` を外す・NFC・大小を区別しない)

例のパス: (i) 大小 `<VOL>/A/book.zip` と `<VOL>/a/book.zip`、(ii) `/private/tmp/x` と `/tmp/x`、(iii) `/System<データ側のボリューム><HOME>/x` と `<HOME>/x`、(iv) `<VOL>/A/../B` と `<VOL>/B`。NFC/NFD は 0-3 のとおり今も `String` 同士では等しい。

| # | 関数(file:line) | 今の比べ方 → 今と R11 で答えが変わる例 | 利用者に見える違い | 判定 |
|---|---|---|---|---|
| R11-1 | N5 `BookExistenceProbe.comparablePath` BookSavedDataEraser.swift:198 | NFC・先頭 `/private` 外し・末尾 `/`(A1 :199-202)。(i)(iii)(iv) が今は違い、R11 で等しい | 使う所(J46・J48・J49・N7・N8)ごとに下で | 【変わらない】(下の行で数える) |
| R11-2 | J46/J48/J49 の比較(N5 経由) | (i) アプリの外で大小だけ改名した本・フォルダ(`/V/A` → `/V/a`)は、今は「動いた」→ 保存データ・設定のパスを新しい大小へ付け替える(A1 BookSavedDataEraser.swift:192、FolderSettingBookmarks.swift:60、CollectionStore.swift:1824)。R11 では「同じ場所」→ 付け替えない | 大小だけの改名が追従されなくなる: コレクションの題名・メタデータの編集の一覧・環境設定のフォルダのパスが古い大小のまま。本を開けば開いたときの追従(iノード)で新しい大小へ書き換わる(R9-9 の決め方次第)。大小を区別するボリュームでは、`/V/A` の本が消えて `/V/a` に別の本がある場面を「同じ場所」と見る | 【変わる】 |
| R11-3 | N1 `MountTable.normalized` MountTable.swift:154 / N2 `path(_:isAtOrUnder:)` :163 | 末尾 `/` だけ。(i)(ii)(iii)(iv) すべて今は違う | 使う所(N4・N17・N19)ごとに下で | 【変わらない】(下の行で数える) |
| R11-4 | N4 `FileSystemChange.path(of:)` / J58 `relocatedPath` FileSystemChange.swift:85, 229 | (i) アプリの中で `/V/A` を改名したとき、今は `/V/a/…` の記録は当たらない。R11 では当たる | 既定の APFS では同じフォルダの別の大小の記録(打ったパスで足した設定など)も付いてくる。**大小を区別するボリュームでは、別のフォルダ `/V/a` の保存データ・よく使う項目・シークレット/対象フォルダ・許可まで付け替わる**(§4-1)。ネットワークのボリュームではこれが唯一の知らせ(C CLAUDE.md「the only signal on network volumes」)なので NAS で起こりうる | 【変わる】 |
| R11-5 | N7 `SecretFolderStore.comparable` + `Matcher` ViewModels/SecretFolderStore.swift:97, 64-87 | NFC・`/private`、**バイト列で大小を区別**(A1 :69, :77-86)。(i)(iii) が今は「シークレットではない」、R11 で「シークレット」 | 大小を区別するボリュームで、シークレットフォルダ `/V/a` と大小だけ違う `/V/A` の本が**新しくシークレット扱い**になる(記録が止まる・タイトルにシークレットの印・メタデータ生成の母体から外れる)。`/System<データ側のボリューム>/…` と綴られた本も同様(その綴りが本のパスに来るかは不明) | 【変わる】(§4-2) |
| R11-6 | N8 `CollectionStore.DirectChildMatcher.key` CollectionStore.swift:1481 | N5(N1)で親フォルダの一致。(i) 大小違いの親は今は「フォルダの外」 | 大小を区別するボリュームで、同期フォルダ `/V/Sync` と大小だけ違う `/V/sync` の本が「フォルダの外」として尋ねられなくなる(尋ねない = 消さない側) | 【変わる】 |
| R11-7 | N9 `FileOperationService.comparisonKey` FileOperationService.swift:1542 | `/System/Volumes/Data` 外し・末尾 `/`・大小を畳む(A1)。R11 との違いは `/private` と `..` だけ((ii)(iv)) | ホーム・標準フォルダ・開いている本の照合で、`/private/tmp` と `/tmp` が揃う程度。蔵書が `/tmp` に在ることは事実上無い | 【変わらない】 |
| R11-8 | N10 `spelledOutsideDataVolume` / `pathOutsideDataVolume` FileOperationService.swift:1547 / FileBrowserState.swift:1645 | `/System/Volumes/Data` を外す | 既に R11 の一部 | 【変わらない】 |
| R11-9 | N11 `overlaps`/`isSameEntry`/`isSameItemOrInside` FileOperationService.swift:1525-1642 | N9 の鍵 + 大小違いは実体で確かめる | 既に大小を畳み、実体で確かめ直す | 【変わらない】 |
| R11-10 | N14 `AutoRename.canonicalPath` Models/AutoRename.swift:225 | `/System/Volumes/Data`・`/private/{var,tmp,etc}` 外し。大小を区別((i)) | 大小を区別するボリュームで、自動リネームの対象・除外の照合が大小違いを同じと見る(別のフォルダの項目を自動リネームの対象に含めうる)。既定の APFS では大小違いの綴りが記録に入る経路が無ければ同じ | 【変わる】(大小区別のボリュームだけ) |
| R11-11 | N15 `DirectoryProbe.comparablePath` DirectoryProbe.swift:119 | `/System/Volumes/Data`・末尾 `/`。保護下の判定は素の前方一致(大小を区別) | 大小違いの綴り(`~/desktop` など)が届けば保護下と判定するようになる。ただし「フォルダへ移動」で打ったパスはディスク上の大小へ直される(N21、FileBrowserListing.swift:310)ので、大小違いの綴りがここへ届く経路を確かめていない | 【不明】 |
| R11-12 | N16 `FolderAccessStore.normalizedComponents` / J68 `isPathCovered` FolderAccessStore.swift:336, 296 | 成分の一致、2 番目の `private` を外す、大小を区別((i)(iii)) | 大小を区別するボリュームで、許可していない `/V/A` を許可済みの `/V/a` の配下と見る → 保存データの削除ウインドウ・メタデータの編集が、読めないだけの本を「不明」でなく「見つからない」と出す(A1 BookSavedDataEraser.swift:60, 100)→ 削除を選べる(§4-3)。同期フォルダの「許可がある」もそう見る | 【変わる】 |
| R11-13 | N17 よく使う項目・対象フォルダ・ドロップ・ファイル操作・カット・`isVolumeRoot`(FavoriteLocationStore.swift:103、SmartLibraryStore.swift:177/183、FileDropPlan.swift:71、FileBrowserOperations.swift:1050、FileBrowserState.swift:1350、DirectoryBrowser.swift:308) | `normalized(standardizedFileURL.path)` の完全一致((i)(iii)) | 既定の APFS: 大小違いで同じフォルダを足すと今は 2 件、R11 では「登録済み」。大小区別のボリューム: 別の 2 つのフォルダを 1 つと見て、片方を足せない・ドロップで「同じフォルダ」と見て動かさない・カットの淡色が両方に付く | 【変わる】 |
| R11-14 | N18 `standardizedFileURL.path` の完全一致(SiblingFinder.swift:130、SidePanelBrowserState.swift:206、ViewerView.swift:1163-1167、AppState.swift:2371-2372、CollectionCoverSourceStore.swift:77-78、CollectionAutoFolderRow.swift:210、マウント先の照合) | 大小・`/System/Volumes/Data` を区別((i)(iii)) | 大小区別のボリュームで、隣の本の一覧から大小だけ違う別の本も「今の本」として外れる(AppState.swift:2372)・書き出し後の履歴の削除が別の本の行も消す(ViewerView.swift:1164-1169 —— 設定が「削除」のとき)。既定の APFS では同じ親を列挙した綴りどうしなので変わらない(C SiblingFinder.swift:127-129)。マウント先は `/Volumes` が大小を区別しないので変わらない | 【変わる】(大小区別のボリュームだけ。§4-4) |
| R11-15 | N19 素の `path ==`(RecentFilesStore.swift:221、LastActiveBookStore.swift:45、FileBrowserState.swift:1759 `id(for:)`、CollectionStore.swift:1510-1511、:604) | 揃えない(i)(ii)(iii)(iv) | `FileBrowserState.id(for:)` は一覧の行の id(A1 :1759-1761)—— **R11 の比べ方を行の id に当てると、大小区別のボリュームで大小だけ違う 2 つの項目が同じ行になる**。行の id は「比べ方」ではなく同定なので対象外にするのが今と同じ。`unregisteredURLs` は大小違いの本を登録済みと見て足さない(消さない側)。履歴の重複は R9-8 | 【不明】(id(for:) を対象に含めるか要決定) |
| R11-16 | N19 のうち `CollectionStore.unregisteredURLs` :1510 | 自動登録の走査で、登録済みかを `bookID` の完全一致で見る | 大小区別のボリュームで、大小だけ違う別の本が自動で足されなくなる | 【変わる】(大小区別のボリュームだけ) |
| R11-17 | N19 のうち `LastActiveBookStore.record` :45 | R9-12 と同じ | なし | 【変わらない】 |
| R11-18 | N19 のうち `RecentFilesStore.insert` :221 | 大小違い・`/private` 違いの同じ本が 2 行 | 1 行にまとまる | 【変わる】 |
| R11-19 | N21 `FileBrowserListing.onDiskSpelling` FileBrowserListing.swift:310 | 打ったパスをディスク上の大小へ直す(比べる関数ではない) | 対象外 | 【変わらない】 |
| R11-20 | N22 `AutoFolder.canonical` CollectionStore.swift:1356 | ディスク上の大小に直して保存 | 比べ方は R11、保存の綴りは R9-19 | 【変わらない】(R9-19 で数える) |
| R11-21 | N23/N24/N25 リンクを辿る関数 | 比べる関数ではない | 対象外 | 【変わらない】 |
| R11-22 | N26 `PageRef.normalizedPath` Models/PageRef.swift:251 / `PageKeyRelocation.relocated` Services/BookRelocation.swift:128 | 末尾 `/`、`old + "/"` の素の前方一致 | 付け替える本の行の鍵だけを見るので、別の本の鍵へ広がらない。大小違いの鍵が同じ本の中に入る経路は無い | 【変わらない】 |
| R11-23 | N27 `KnownBooks.matchKey` / `FileNameValidation`(名前を畳む) | パスではない | 対象外 | 【変わらない】 |
| R11-24 | N28 `FileBrowserGoMenu.resolve` FileBrowserGoMenu.swift:272 | 入力の展開 | 対象外 | 【変わらない】 |
| R11-25 | N3 `MountTable.entry(containing:)` / `isOnAnUnmountedVolume`(URL 版は `standardizedFileURL`) | マウント先の最長一致 | `/Volumes` は大小を区別しないので変わらない | 【変わらない】 |
| R11-26 | N12 / N13(ファイル操作の中のリンク解き) | リンクを解いて比べる | ファイル操作の内部(R9-15 と同じく対象外と見るのが今と同じ) | 【変わらない】 |
| R11-27 | N20 `watchedFolderSpellings` | FSEvents の綴りを足す | 比べ方ではない | 【変わらない】 |
| R11-28 | `FavoriteLocationStore.relocate` / `SmartLibraryStore.relocate` / `SecretFolderStore.relocate` の重複落とし(FavoriteLocationStore.swift:135-150、SmartLibraryStore.swift:198-213、SecretFolderStore.swift:143-151) | 付け替えた先が既にあれば重なった方を外す(素の文字列で重なりを見る) | R11 で重なりを大小なしで見ると、大小区別のボリュームの 2 件のうち 1 件が消える | 【変わる】(§4-1) |
| R11-29 | `SecretFolderStore.add/remove/isListed` :116-140 | `comparable` 同士の一致(大小を区別) | 大小違いの綴りを同じ設定と見る(足せない・外すと両方外れる) | 【変わる】(大小区別のボリュームだけ) |
| R11-30 | `AppStores.handleFileSystemChange` の `touchesAny` AppStores.swift:694, 697 | N1 で照合 | R11 で大小違いも当たる → 確かめ直しが余分に走るだけ | 【変わらない】 |
| R11-31 | `ExternalMoveSweeper.excludingOpenBooks` ExternalMoveSweeper.swift:61 | `openBookConflict`(FileOperationService.comparisonKey 系)で照合 | 既に大小を畳む | 【変わらない】 |
| R11-32 | J70 `FileOperationService.isProtectedLocation` FileOperationService.swift:1464 | N9(大小を畳む)。ホーム・標準フォルダは ASCII の名前 | (ii)(iv) だけ | 【不明】(`..` を含むパスを渡す経路があるかを追っていない) |

### 2-4. R12 —— アプリの外での移動の追従(契機は今のまま、見つけた移動を使う全部の機能へ。ゴミ箱・繋がっていない・ネットワークは追わない)

#### 2-4-a. 今の契機ごとの、移動を見つける所と配る先(A1)

| 契機 | 見つける所 | 今の配り先 | 配られない機能 |
|---|---|---|---|
| 起動 | `ExternalMoveSweeper.movedBooks`(本、ローカルだけ、ライブラリ ON ならコレクションの本は除く)AppStores.swift:344、ExternalMoveSweeper.swift:23-51 | `relocateBooksMovedOutsideTheApp` → 4 ストア + 読書位置 + ページの鍵 + メタデータ生成 + 表紙の控え + BookRelocationNotice(BookRecordRelocator.swift:35-84)、スマートライブラリのカタログ、メタデータの母体(AppStores.swift:577-588) | 履歴(自分のブックマークで別に追う)、前回の本(同)、直前の本のボタン、よく使う項目、フォルダの許可、自動リネームの対象・除外、ファイルブラウザ/サイドパネルの状態、カットの記憶、開いている一覧の並び(BookSequence)、キャッシュ |
| 起動・アクティブ化・ボリュームを付けた | `FolderSettingBookmarks.movedFolders`(シークレット/対象/自動登録フォルダ)AppStores.swift:343, 366-371, 532-543 | シークレットフォルダ・対象フォルダ・カタログ・自動登録フォルダ・控え、中の本は上と同じ配り先 | よく使う項目、フォルダの許可、自動リネームの対象・除外、ファイルブラウザ/サイドパネル、カットの記憶、直前の本のボタン |
| 起動・アクティブ化・着脱 | コレクションの実在確認 → `reportBooksFoundAtNewPaths`(CollectionStore.swift:115-126, 1817-1832)。**ネットワークのボリュームの本も含む**(probes に除外なし :1688-1693) | 上の本の配り先と同じ(AppStores.swift:316-318) | 同上 |
| 起動・アクティブ化・着脱 | 履歴 `RecentFilesStore.revalidate`(RecentFilesStore.swift:116, 137-151, 737-765)。**ネットワークの本も含む**(除くのは未マウントだけ :741) | 履歴の行のパスだけ | 4 ストア・読書位置ほか全部 |
| 起動・着脱(アクティブ化では無い) | フォルダの許可 `FolderAccessStore.reloadInBackground`(FolderAccessStore.swift:141-149, 364-425)。**ネットワークの許可も裏で解く**(:396-423) | 許可の一覧のパスだけ(解いた先を採る) | 全部 |
| 本を開いた | `reconcileBookIDIfMoved`(iノード)AppState.swift:1640-1679。ゴミ箱の中・記録しない窓は除く(:1620, :1639)。**ネットワークの除外は無い** | 4 ストア + 読書位置 + ページの鍵 + メタデータ生成 + BookRelocationNotice | メタデータの母体、スマートライブラリのカタログ、表紙の控え(`relocateBooksChangedWhileDisabled` は BookRecordRelocator の中だけ)、ほか全部 |
| メタデータの編集ウインドウを開いた | `MetadataEditorView` の確かめ → `relocateMovedBooks`(MetadataEditorView.swift:310-336) | 4 ストアほか(C CLAUDE.md「the Edit Metadata window feed … into BookRecordRelocator」) | 同上 |
| 自動リネームの見直し | `refreshMoveSuggestions`(AutoRenameService.swift:591-647) | 付け替えはせず「移動の候補」を出して利用者が選ぶ | 全部 |

#### 2-4-b. 行

| # | 機能・関数(file:line) | 今(A1) | R12 に従うと | 利用者に見える違い | 判定 |
|---|---|---|---|---|---|
| R12-1 | 4 ストア + 読書位置(本の保存データ)—— アクティブ化 | アクティブ化で付け替わるのはコレクションの本と、設定フォルダの中の本だけ(上の表)。履歴が見つけた移動(本が Finder で改名された)は履歴のパスにしか効かない(RecentFilesStore.swift:760-761) | 履歴が見つけた移動も 4 ストア・読書位置・カタログ・母体へ配る | コレクションに入れていない本を起動中に Finder で改名すると、アプリへ戻った時点で、ブックマーク・レイアウトの編集、メタデータの編集、保存データの削除ウインドウの名前が新しくなる(今は次の起動か、その本を開くまで古い名前) | 【変わる】 |
| R12-2 | メタデータの母体・スマートライブラリのカタログ —— 本を開いた | 開いたときの追従は母体・カタログへ配らない(AppState.swift:1656-1679) | 配る | スマートライブラリで、開いて追従した本が次の集め直しまで古いパスで残ることが無くなる(集め直しは画面に出ている間に走る —— C CLAUDE.md の smart library の項。違いが見える時間は短い) | 【変わる】 |
| R12-3 | 表紙の控え(`relocateBooksChangedWhileDisabled`)—— 本を開いた | 開いたときの追従では呼ばれない(BookRecordRelocator.swift:84 の経路だけ) | 呼ぶ | ライブラリ機能を OFF にしている間に開いて追従した本の表紙が、ON に戻したとき作り直される(今は漏れうる) | 【変わる】 |
| R12-4 | 履歴 —— 他の機能が見つけた移動 | 履歴は自分のブックマークで追う | 配られても同じ結果 | なし | 【変わらない】 |
| R12-5 | 前回の本(`LastActiveBookStore`) | 自分のブックマークで追う(LastActiveBookStore.swift:100-115) | 同じ | なし | 【変わらない】 |
| R12-6 | 直前の本のボタン(`AppState.lastOpenedBook`、LastBookPresence) | 移った本は追わない設計(「ボタンが開くのは控えてある URL そのもの…移った先を見つけて『在る』と答えてはいけない」C LastBookPresence.swift:10-12)。アプリの中の移動でも付け替えず、在るかを確かめ直すだけ(A1 AppState.swift:252-257) | 見つけた移動を配ると、ボタンが移った先を開く(淡色にならない) | ボタンの振る舞いが変わる。アプリの中の移動でも今は追わないので、R12 で外の移動だけ追うのは新しい振る舞い | 【不明】(要決定) |
| R12-7 | よく使う項目(`FavoriteLocationStore`) | ブックマークを持たず、アプリの中の移動だけで付け替え(FavoriteLocationStore.swift:135-150、AppStores.swift:674) | 設定フォルダ・許可・自動リネームが見つけたフォルダの移動を配る | よく使う項目に入れたフォルダがシークレット/対象/自動登録フォルダでもあり、Finder で改名したとき、よく使う項目も付いてくる(今は古いパスのまま、押すと祖先へ退避 —— C :131-132)。付け替えた先が既に登録済みなら片方が外れる(§4-5) | 【変わる】 |
| R12-8 | フォルダの許可(`FolderAccessStore`)—— 他が見つけた移動 | アプリの中の移動では閉じて解き直す(FolderAccessStore.swift:172-177)。外の移動はアクティブ化では解き直さない | 設定フォルダの追従(アクティブ化)が見つけた移動を配る → 閉じて解き直す | 許可したフォルダを起動中に Finder で改名し、アプリへ戻ったとき、その中のフォルダの設定・本の確かめが「許可なし」にならない(今は次の着脱か起動まで、`isPathCovered` が新しいパスを覆わない) | 【変わる】 |
| R12-9 | フォルダの許可が見つけた移動 → 他の機能 | 許可は解いた先を採るだけで、移動として配らない(FolderAccessStore.swift:452-460) | 許可を解き直して記録したパスと違えば、移動として配る | 起動・着脱のとき、許可したフォルダの改名がよく使う項目・自動リネーム・中の本の保存データへも付いていく | 【変わる】 |
| R12-10 | 自動リネームの対象 —— 自分が見つけた移動 | 対象が「無い」と確定 → OFF → 「移動の候補」を出し、利用者が「更新」を選ぶ(AutoRenameService.swift:525-543, 591-647) | 「見つけた移動を全部の機能へ反映」をそのまま読むと、自動で付け替わる | 確認なしで移った先のフォルダの名前を変え始める。利用者の確認を挟む今の設計(.claude/plans/auto-rename-study.md §6.3 —— 読んでいない)を外すかは要決定 | 【不明】(要決定。§4-7) |
| R12-11 | 自動リネームの対象・除外 —— 他が見つけた移動 | アプリの中の移動だけで付け替え(AppStores.swift:677, 680) | 設定フォルダ・許可が見つけた移動を配る | 対象フォルダがシークレット/対象フォルダでもある場合などに、自動リネームの対象が「見つからない」にならずに付いていく | 【変わる】 |
| R12-12 | ファイルブラウザ・サイドパネルの状態(表示中のフォルダ・履歴・選択・ツリー) | アプリの中の知らせ(`FileSystemChangeCenter`)だけで付け替え。外の移動は FSEvents/アクティブ化で読み直すだけ(FileBrowserState.swift:1700) | 見つけた移動(設定フォルダ・許可など)を配る | 表示中のフォルダが、見つかった移動の中にあれば新しいパスへ移る(今は「見つかりません」の表示)。ただし見つけるのは登録されたフォルダ・本だけなので、当たる場面は限られる | 【変わる】 |
| R12-13 | カットの記憶(`FileCutClipboard`) | アプリの中の知らせだけ | 配る | 起動中に Finder でカットした項目を改名しても、見つかった移動に当たれば貼り付けが効く | 【変わる】 |
| R12-14 | 開いている一覧の並び(`BookSequence`) | 写しのまま。コレクションの本はブックマークで開く(BookSequence.swift:63-68) | 配る | スマートライブラリから開いた本の並びで、外で改名された本が飛ばされなくなる(当たる場面はまれ) | 【変わる】 |
| R12-15 | キャッシュ(ページ一覧・サムネイル。本のパスが鍵) | 付け替えない(作り直せるので) | 「全部の機能」に入れるか | 入れても入れなくても、作り直されるだけ。初回の表示が速くなるかどうか | 【変わらない】 |
| R12-16 | **ネットワークのボリュームを「今と同じく追わない」** | 追わないのは `ExternalMoveSweeper` と `FolderSettingBookmarks` だけ(`isLocallyReachable`/`isReachable` ExternalMoveSweeper.swift:74-78、FolderSettingBookmarks.swift:80-83)。**コレクションの実在確認・履歴・フォルダの許可・本を開いたときの追従は、ネットワークの上でも今追っている**(上の表) | 規則の文どおり「追わない」に揃えると、この 4 つが止まる。「今と同じく」に合わせると、ネットワークの扱いは経路で割れたまま | 揃えるなら: NAS の本を Finder で改名したとき、コレクションの題名・保存データが古い名前のまま(ブックマークで開けるので淡色にはならない —— J1 は found)、履歴のパスも古いまま。規則の文と今の実際が食い違っている | 【不明】(要決定) |
| R12-17 | ゴミ箱を追わない | どの経路もゴミ箱の中へは付け替えない(J1 :102、J5 :90、J6 :114、J48 :59、AppState.swift:1639-1640、RecentFilesStore.swift:745) | 同じ | なし | 【変わらない】 |
| R12-18 | 繋がっていないボリュームを追わない | どの経路も先に弾く(J39、J40、RecentFilesStore.swift:741、FolderAccessStore.swift:385) | 同じ | なし | 【変わらない】 |
| R12-19 | 開いている本の付け替えを見送る(`excludingOpenBooks` ExternalMoveSweeper.swift:61) | 外で見つけた移動のうち、開いている本に当たるものは見送る | 配り先が増えても同じ規則で見送るか | 見送らないとビューアの書き込みが古いパスに行を作る(C :56-60) | 【不明】(配り先を増やすときに、この見送りを全部の配り先へ当てるか要決定) |
| R12-20 | 読書位置だけの本(ブックマークを持たない記録) | 追えない(C ExternalMoveSweeper.swift:11-12) | 手がかりが無いのは同じ | なし | 【変わらない】 |

### 2-5. R13 —— 中身が差し替わったかの判定を `ContentFingerprint` 1 つに

| # | 関数(file:line) | 今の判定(A1) | R13 に従うと | 利用者に見える違い | 判定 |
|---|---|---|---|---|---|
| R13-1 | J65 `ContentFingerprint.looksReplaced` Services/ContentFingerprint.swift:66 | ページ数が違えば差し替え、フォルダはページ数だけ、ファイルは更新日時か大きさ(:67-72) | 統一先 | なし | 【変わらない】 |
| R13-2 | 読書位置の照合 ViewerViewModel.swift:677 | J65(1.71 の除外後の枚数の読み替え付き :671-676) | 同じ | なし | 【変わらない】 |
| R13-3 | `LayoutStore.checkContentReplacement` LayoutStore.swift:1283 | J65 | 同じ | なし | 【変わらない】 |
| R13-4 | J66 `ContentView.resolveLastActiveBookURLIfUnchanged` Views/ContentView.swift:1533 | 起動時の前回の本の開き直しで、更新日時と大きさを読書位置の記録と比べ、違えば開き直さない。**フォルダも更新日時で比べる**(A1 :1569-1579)。ページ数は読み込む前なので見ない | フォルダは更新日時を比べない(ページ数は開いた後に J65 が見る) | Finder でフォルダを表示しただけ(`.DS_Store`)で更新日時が動いたフォルダの本が、起動時に開き直されるようになる(今は黙ってホームのまま)。ファイルの本は今と同じ(どちらでも更新日時・大きさの違いで差し替え) | 【変わる】 |
| R13-5 | `BookPageListCache` の構造キャッシュの指紋 Services/BookLoader.swift:302-305 | 入れ子の書庫を持つ単一の書庫ファイルだけ、更新日時+大きさで照合(:291-305) | ファイルなので R13 と同じ組(ページ数は読み込む前なので見ない) | なし | 【変わらない】 |
| R13-6 | `BookPageListCache` のページ寸法・下調べの指紋 Services/BookPageListCache.swift:307, 324, 351-365(`Fingerprint.current` :145) | 本(フォルダも)の `attributesOfItem` の更新日時+大きさ。フォルダは中が変わると更新日時が動くので捨てて読み直す | キャッシュの照合を R13 にすると、フォルダは更新日時を見なくなる | 中の画像を差し替えたフォルダで、古いページ寸法が使われうる(見開きの組み方がずれる)。キャッシュを R13 の対象に入れるか要決定 | 【不明】(要決定) |
| R13-7 | `ThumbnailDiskCache.BookKey` Services/ThumbnailDiskCache.swift:133-160(PageLoader.swift:351, 364-374) | 本の更新日時+大きさを鍵に含める(フォルダも) | 同上 | フォルダの本のページ一覧のサムネイルが、画像を差し替えても古いまま出うる | 【不明】(要決定) |
| R13-8 | J62 `FileBrowserThumbnailKey.of` Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:25 | ボリューム + iノード + 更新日時 + 大きさ | 同上 | ファイルブラウザ・スマートライブラリの表紙が古いまま出うる | 【不明】(要決定) |
| R13-9 | J67 `LastActiveBookStore.record` の重複判定 LastActiveBookStore.swift:45-47 | 同じパスでも iノードが違えば記録し直す(Finder の「置き換える」で古いファイルを指したままになるのを避ける、C :34-36) | R13(指紋)で判定すると、同じページ数・同じ大きさで置き換えた本を見逃す | 置き換えた本が次の起動で開き直せなくなる(コメントの直した不具合が戻る)。ここは「差し替わったか」ではなく「同じファイルか」なので対象外と見るのが今と同じ | 【不明】(対象か要決定) |
| R13-10 | J59 `FileNodeIdentifier` Services/FileNodeIdentifier.swift:64(開いたときの追従) | 同じファイルか(iノード) | 「差し替わったか」ではない | なし | 【変わらない】 |
| R13-11 | J60 `FileIdentity` FileOperationTypes.swift:172 / J61 `refersToSameEntry` FileOperationService.swift:1687 / J64 `MoveVerification.Stamp` FileOperationPreflight.swift:403 | ファイル操作の中の同一性・変化の確かめ | 対象外 | なし | 【変わらない】 |
| R13-12 | J63 `StagedFileRegistry.key` Services/StagedFileSource.swift:548 | 段階読みのコピーの鍵(メモリの中) | 対象外 | なし | 【変わらない】 |
| R13-13 | 自動登録の走査の書き込みの落ち着き CollectionAutoFolderScanner.swift:522 | 更新日時(コピーの途中か) | 差し替えの判定ではない | なし | 【変わらない】 |
| R13-14 | 保存データの読み込みで指紋を写す LibraryImportExportService.swift:913-936 | 記録した指紋をそのまま写す | 判定ではない | なし | 【変わらない】 |

### 2-6. どの規則も当たらない行(J31・J33–J35・J37–J40・J45 ほか)

| # | 関数(file:line) | 理由 | 判定 |
|---|---|---|---|
| X-1 | J31 `MountTable.current()` MountTable.swift:42 | マウント表を読むだけ | 【変わらない】 |
| X-2 | J33 `MountTable.isMounted/entry(containing:)/volumeRoot` :109/:69/:142 | 部品 | 【変わらない】 |
| X-3 | J34 `MountTable.isRemote/isLocal` :85/:91/:98 | ネットワークかの判定(R12 は「今と同じく」) | 【変わらない】 |
| X-4 | J35 `MountTable.volumeIdentifier` :131 | ボリュームの同定 | 【変わらない】 |
| X-5 | J37 `NetworkVolumeReading.isOnNetworkVolume` NetworkVolumeReading.swift:33 | 同上 | 【変わらない】 |
| X-6 | J38 `FinderTagStore.leadsToNetworkVolume` FinderTagStore.swift:103 | リンクを 1 段ずつ辿るネットワークの判定(タグの書き込みの可否) | 【変わらない】 |
| X-7 | J39 `ExternalMoveSweeper.isLocallyReachable` ExternalMoveSweeper.swift:74 | R12 の「今と同じく」(R12-16 で扱う) | 【変わらない】 |
| X-8 | J40 `FolderSettingBookmarks.isReachable` FolderSettingBookmarks.swift:80 | 同上 | 【変わらない】 |
| X-9 | J53/J54 の複数一致の選び方(D7) LayoutStore.swift:213-216、BookMetadataStore.swift:535-538 | 全部移す/最新の 1 行、の違いは R9–R13 の外 | 【変わらない】 |
| X-10 | J56 開いたときの付け替えの門 AppState.swift:1620, 1639-1640 | 記録しない窓・ゴミ箱の本を飛ばす(R12-17 と同じ規則) | 【変わらない】 |
| X-11 | J47 `ExternalMoveSweeper.movedBooks` ExternalMoveSweeper.swift:23 | 判定は J6(R9-3)、配り先は R12-1 の表 | 【変わらない】 |
| X-12 | J30 と J7 の列挙の失敗の扱い(D10) | 意図した差(C BookSavedDataEraser.swift:141-144) | 【変わらない】 |

## 3. 規則の文と今の実際が食い違っている所(要決定の元)

1. **R12「ネットワークのボリュームは今と同じく追わない」**: 今追わないのは起動時の掃き出しと設定フォルダの追従だけで、コレクションの実在確認・履歴・フォルダの許可・本を開いたときの追従はネットワークの上でも追っている(A1 CollectionStore.swift:1688-1693, 1817-1832 / RecentFilesStore.swift:741-761 / FolderAccessStore.swift:396-423 / AppState.swift:1640)。→ R12-16。
2. **R10「今と同じく一覧で尋ねてから」**: 履歴は尋ねずに取り除く(押した行・アクティブ化の確かめ)。自動リネームは尋ねずに対象を OFF にする。NonBookFolderSweeper は尋ねずに消す(在るものを)。→ R10-21・R10-31・R10-48。
3. **R10 の 6 通りに当たらない答え**: ブックマークのデータが使えない、記録パスに何かあるのにブックマークが届かない。→ R10-3・R10-20。
4. **R9「リンクの綴りを実体のパスへ書き換えない」と、本を開いたときの追従・アプリの中の移動の付け替え**: 前者は開いた綴りで行を引くので、書き換えを止めるなら引き方も変える必要がある。後者はリンクの綴りで当てると新しい実在のパスへ書き換えることになる。→ R9-9・R9-11。

## 4. 規則に従わせると、今は残している保存データを消す・書き換える場面(別掲)

「書き換えない側・消さない側」の選択と逆へ動くもの。どれも頻度は測っていない(不明 B)。

1. **R11 + アプリの中の移動の付け替え(J58/N4、R11-4)**: 大小を区別するボリューム(NAS の SMB 共有を含む)で `/V/A` を改名・移動すると、大小だけ違う別のフォルダ `/V/a` の下の本の保存データ一式(4 ストア・読書位置・ページの鍵)・よく使う項目・シークレット/対象/自動登録フォルダ・自動リネームの対象と除外・許可の一覧のパスまで新しいパスへ**書き換わる**(配り先 A1 AppStores.swift:672-684)。さらに よく使う項目・対象フォルダ・シークレットフォルダの付け替えは重なった方を外すので、2 件のうち 1 件が**消える**(A1 FavoriteLocationStore.swift:140-145、SmartLibraryStore.swift:203-207、SecretFolderStore.swift:145-149、R11-28)。
2. **R11 + シークレットフォルダの照合(J71/N7、R11-5)**: 大小区別のボリュームで、大小だけ違う隣のフォルダの本が新しくシークレット扱いになり、メタデータの母体(corpus.json)から**外される**(A1 AppStores.swift:638-649)。次の起動で、母体に無いファイル名の読みだけのメタデータの行が**消える**(A1 AppStores.swift:595-605 `pruneParsedOnlyRows`)。
3. **R11 + 許可の配下の判定(J68/N16、R11-12)**: 大小区別のボリュームで、許可していないフォルダの本を「許可済みの配下」と見て、読めないだけの本が「見つからない」と出る(A1 BookSavedDataEraser.swift:60, 100)。保存データの削除ウインドウ・メタデータの編集の「見つからない本の削除」で、**利用者が選べば消える**(尋ねる一覧は通る)。
4. **R11 + 隣の本・書き出し後の履歴の削除(N18、R11-14)**: 大小区別のボリュームで、書き出し後の「履歴から削除」の設定のとき、大小だけ違う別の本の履歴の行も**消える**(A1 ViewerView.swift:1160-1169)。
5. **R12 + よく使う項目・対象フォルダ・シークレットフォルダへ外の移動を配る(R12-7・R12-9・R12-11)**: 付け替えた先が既に登録済みなら重なった方を**外す**(上の 1 と同じ関数)。外の移動では尋ねないので、今は起きない削除が起きうる。
6. **R10 の「繋がっていない」の判定を 1 つにするとき(D3、R10-30・R10-38)**: 文字列だけの判定(J32)へ揃えると、(a) 同じ `/Volumes/<名前>` に別のディスクが付いているとき、自動リネームの対象を「無い」と見て**自動で OFF にする**(A1 AutoRenameScanning.swift:35-37 の UUID の確かめが無くなる)、(b) NonBookFolderSweeper の UUID の照合(A1 NonBookFolderSweeper.swift:37-60)が無くなれば、別のディスクの同じパスのフォルダを見て保存データ一式を**尋ねずに消しうる**。UUID 側へ揃えれば起きない。
7. **R12 + 自動リネームの対象を自動で付け替える(R12-10)**: 今は利用者が「更新」を選ぶ対象のパスが、確認なしで**書き換わり**、移った先の項目の名前を自動リネームが変え始める。
8. **R10 の当て方次第(R10-3)**: 「ブックマークのデータが使えない」(別の Mac へ移した・Time Machine から戻した、C BookLocationResolver.swift:21-24)を「無い」に当てると、今は残しているコレクションの本が起動時の「見つからない本を外す」一覧に載り、**選べば消える**。
9. **R9 + 本を開いたときの追従(R9-9)**: 書き換えだけを止めて行の引き方を変えないと、実在のパスで開いたときに新しい行ができ、ブックマーク・レイアウト・読書位置が**見えなくなる**(消えはしないが、利用者には消えたのと同じ)。

逆に、規則に従うと**今より消さなくなる**もの(参考): 履歴の権限が無い・応答しない行(R10-19・R10-22)、眠った共有の本の起動時の一覧・削除ウインドウの「見つからない」(R10-2・R10-8)、NonBookFolderSweeper(R10-48 を R10 の対象とした場合)。

## 5. 不明の一覧

| # | 何が | 理由 |
|---|---|---|
| U-1 | リンクの綴りの本・フォルダのブックマークが実在のパスへ解けるか(R9-5〜R9-8 の前提) | 測っていない(B)。C BookSavedDataEraser.swift:186-188 の観察だけ |
| U-2 | 応答しない共有の上で、ブックマークの解決が成功して `fileExists` だけが偽になるか(R10-2・R10-8 の起こり方) | OS の振る舞い(B) |
| U-3 | サンドボックスが、スコープの無いパスの stat を EPERM で断る場面(R10-19・R10-33) | C RecentFilesStore.swift:328「断ることがある」だけ(B) |
| U-4 | 大小を区別するボリュームを使う利用者がいるか(§4-1〜4-4 の頻度) | 測っていない |
| U-5 | 履歴・自動リネームの OFF・NonBookFolderSweeper が R10 の「消す・外す」に入るか | 規則の文から決まらない(要決定) |
| U-6 | 6 通りに当たらない答えの扱い | 同上 |
| U-7 | R12 のネットワークの扱いを規則の文と今の実際のどちらに合わせるか | 同上 |
| U-8 | キャッシュ・ファイル操作・行の id を R11・R13 の対象に含めるか | 同上 |
| U-9 | 自動リネームの対象にリンクのパスを登録できるか(R9-10) | survey の不明 1b §6 (g) のまま |
| U-10 | J70 に `..` を含むパスを渡す経路があるか(R11-32) | 呼び出し元を追っていない |
| U-11 | 大小違いの綴りが DirectoryProbe の保護下の判定へ届く経路(R11-11) | 呼び出し元を追っていない |
