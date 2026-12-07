# 保存データを書く前に待つ所の点検表(2026-12-07)

機能仕様 `db-access-spec-2026-12-07.md` の表 C の「C3 書く前に待つ間の変化」の列は、調査の要約から埋めただけで、関数ごとに確かめていなかった。
仕様の最初の版の §9.2 に挙げた 5 件も、調査の途中で目に入ったものだった(利用者の指摘 2026-12-07:「本当に見送って大丈夫なの?今回で DB まわりをきちんと整備しておきたい」)。
この表で、**永続化するデータを書く前に待つ所をすべて**洗い出し、待った後に今の状況で決め直しているかを 1 か所ずつ確かめる。欠けは、直すか、
**客観的な事実**(コードの構造・既存の決まり・測った値)を根拠に見送る(利用者の指示 2026-12-07:「表の穴を見送る場合は必ず客観的な事実を論拠として」)。
「まれ」だけを見送りの根拠にしない。

## 1. 目的

保存データ(仕様の表 A のすべての種類 ―― SwiftData・UserDefaults・コンテナのファイル)を書く前に待つ所それぞれで、待つ間に状況が変わったときに、
誤った場所・誤った値・書いてはいけない文脈で書かないことを確かめ、欠けを直す対象と見送るもの(事実の根拠つき)に分ける。

## 2. 次元の点検

### 2.1 行(待ってから書く所)

**洗い出し方**(コードから。文書や前回の表から借りない):
1. 関数の中で、待ち(`await`・`Task.sleep`・`asyncAfter`・`debounce`・パネルやシートの完了)の後に書き込みがあるもの。書き込みは、窓口の書き込みの関数
   (`set*`・`add*`・`delete*`・`remove*`・`rename*`・`create*`・`apply*`・`import*`・`upsert*`・`register*`・`relocate*`・`commit*` など)、
   `modelContext.insert/delete/save`、`defaults.set`・`removeObject`、`.write(to:`、`readingState` の属性への代入、`persistState`・`scheduleSave`、
   削除役・間引き役の呼び出し。道具: scratchpad の `tools/wait_writes.py`(88 か所)。
2. 利用者に尋ねてから書く流れ(確認のダイアログ・シート・ポップオーバーの入力・`onCommit`)で、提示から 14 行以内に書き込みがあるもの。
   道具: `tools/confirm_writes.py`(59 か所)。ファイル操作の問い合わせ(`FileBrowserOperation*`)は、書くのが利用者のファイルなので除いた。
3. 1 と 2 を合わせて重複を除いた 144 か所を、点検する人が開いて、**待ってから書くのでないもの(拾い違い)**は「非該当」と理由を書き、同じファイルで
   **拾い漏れ**を見つけたら行を足す。

**外したもの**: 待たずに書く所(待つ間の変化が起きない)。書くのが利用者のファイルである所(仕様の範囲外 ―― §2)。

### 2.2 列(待った後に確かめること)

| 列 | 確かめること | 出典 |
|---|---|---|
| 待ち | W1 `await`(関数・Task の中)/ W2 時間を置く(`Task.sleep`・`asyncAfter`・`debounce`)/ W3 利用者に尋ねる(確認・パネル・シート・入力) | 1 つの概念: 何を待つか(待つ長さの根拠になる) |
| K1 機能の旗 | 待つ間にその機能(コレクション・スマートライブラリ・ファイルブラウザ)が OFF になったら、機能だけの書き込みをしない | CLAUDE.md「re-checks it after every await before writing or prompting」 |
| K2 入口の書いてよいかの判定 | 入口で書いてよいかを判定している所(シークレットフォルダの本を断るなど)は、待った後に同じ判定をもう一度する。判定の中身は機能ごとの既存の決まりのまま(§4 の P0) | CLAUDE.md「Secret folders」「Private windows record nothing」 |
| K3 対象がまだあるか | 待つ間に対象の行・項目が消された(削除・掃除・上書きの読み込み)なら、作り直さない・消えた行へ書かない | docs/06 の規約 9、CLAUDE.md「a sheet is presented only while its target resolves」「re-intersected after a confirmation」 |
| K4 付け替え | 待つ間に対象の本・フォルダが動いたら、新しい ID へ書く(`BookRelocationNotice`)か書かない。古い ID へ書かない | CLAUDE.md「UI that holds bookIDs follows relocations through `BookRelocationNotice`」 |
| K5 持ち主が生きているか | 待つ間に窓・ビューア・シートが閉じた・手放されたら書かない(読めなくなった材料で書かない) | CLAUDE.md「`close()` on a window with a sheet never calls the sheet's completion handler」の周り、ViewerViewModel の `hasReleasedResources` |
| K6 後の操作が勝つ | 待つ間に同じ対象へ別の書き込み(同じ利用者の後の操作・ほかの窓・ほかの仕事)があったら、待つ前の材料で上書きしない。誰の書き込みかは値の違いで、概念は 1 つ(待つ間の同じ対象への別の書き込み) | CLAUDE.md「the later request wins」(`OpenIntent`) |

マスの値: **済**(確かめている。根拠 file:line)/ **欠け**(確かめていない)/ **該当しない**(その変化が起きない・関係ない。根拠を書く)。

**外した列**: ファイルブラウザの読み取り専用(止めるのは利用者のファイルへの操作で、保存データの書き込みではない)。表示言語の変化(書く値に関わらない)。

### 2.3 枠のセルフレビュー

- 足りない行: 待ちの種類を `await` だけで拾うと、確認のダイアログ・入力の後に書く流れ(W3)が漏れる → 2 の道具を足した。`Task { … }` の中の待ちも関数の
  本文に含めて拾った。SwiftUI の `body` の中の閉包(確認のボタン)は関数ではないので 2 で拾った。
- 混ざった軸: 「書いてよい文脈」(K2)と「対象がまだあるか」(K3)を分けた(前者は書いてよいかの判定が変わる、後者は書く先が無くなる)。「付け替え」(K4)と
  「後の操作が勝つ」(K6)を分けた(前者は書く先の ID、後者は書く値)。
- 同じことを 2 か所で決めていないか: 見送りの判定は §4 の振り分けの表だけで行い、§3 のマスには事実だけを書く。
- 軸の点検(2026-12-07): K3(消えた)と K4(動いた)は「待つ間に対象に何が起きたか」の 2 つの値で、本が動くと古い ID から見て行が消えるので重なる。動いたと分かる所は K4、分からず行が無くなる所は K3 に書く。K2 は最初「書いてよい文脈」(シークレット)だったが、§4 の P0 を決めたときに「入口の判定のやり直し」へ広げたので見出しを直した。§4.1 の「データ」の列は、失うものの重さ(ユ・ア)と秘密の約束を 1 つの列に混ぜていたので、秘密は「ア(秘密の約束)」と書き分けた(仕様 §3.2 の重さと秘密の約束の分け方と同じ)。

## 3. 点検の結果(マス)

144 か所の候補を 4 組に分けて点検した(組の割り振りはファイルの場所で機械的に)。各マスの根拠は、点検した者がコードを読んで付けた file:line(qooViewer/ からの
相対)。「推測」と書いたものはコードで確かめていない(§5)。同じ流れを 2 行で拾っていたものは 1 行にまとめ、拾い違いは各組の表の最後に理由と一緒に並べた。拾い漏れは
「(拾い漏れ)」と書いて足した。表の行は 91(まとめた後)、**欠けのマスは 79**(欠けのある行は 49)。直すもの 76 マス(§4.1)、範囲外 3 マス(§4.2)。

### 3.1 G1: ビューア・本を開く手順・ブックマークとレイアウトの編集・表紙の指定・書き出しの窓

VVM = ViewerViewModel.swift、VV = ViewerView.swift、COC = CoverOverrideController.swift、LS = LayoutStore.swift、BLV = BookmarkListView.swift。

| # | 場所 | 待ち | K1 | K2 | K3 | K4 | K5 | K6 |
|---|---|---|---|---|---|---|---|---|
| B1 | Services/BookPageListCache.swift:359 `storeSourceProbe` | W1(FileIO で stat 361) | 該当しない(キャッシュ) | 該当しない(呼ぶ側 VVM:2210 が `skipsPersistence` を見る。書くのは既にある項目だけ 362-366) | 済 362-364(読み直し、消えていれば書かない) | 済 361・366(古いパスの指紋が合わなければ書かない) | 該当しない | 済 367-369 |
| B2 | Services/ThumbnailDiskCache.swift:230 `store` | W1(アクターの乗り換え 231) | 該当しない | 該当しない(開いた時点の `usesThumbnailDiskCache` ―― PageLoader.swift:282・630) | **欠け** | 該当しない(キャッシュの鍵) | 該当しない | 該当しない |
| B3 | ViewModels/AppState.swift:1324 `open` | W1(1623 FileIO)+ メニューを閉じるまで(1650) | 該当しない(旗が OFF でも付け替えるのは意図 1683) | 済 1608 | 済(書く時点で行を引く ―― BookmarkStore.swift:342-347。ゴミ箱は 1678) | 済 1686 | 済 1463・1633・1651(weak) | 済 1651 |
| B4 | AppState.swift:2472 `ensureAccess`(2492 とまとめた) | W1 + W3(パネル) | 該当しない | 該当しない(許可) | 該当しない(今選んだフォルダ) | 該当しない(FolderAccessStore.swift:312-318 で実体のパス) | 済(窓を閉じると WindowSheet が Cancel) | 該当しない(FolderAccessStore.swift:305-309・327) |
| B5 | ViewModels/BookLayoutEditorViewModel.swift:771 `setPageLayout`(BLV:1648-1669 の範囲のシートから) | W1(804 → 757 ページごとの `pageSize`。範囲が「このページだけ」でないとき) | 該当しない | 該当しない(編集ウインドウはシークレットフォルダの本も編集する設計 290-291) | **欠け** | **欠け** | **欠け** | **欠け** |
| B6 | ViewModels/BookRecordRelocator.swift:54 `apply` | W1(60・82・96-101) | 該当しない(OFF でも動かす ―― CLAUDE.md) | 該当しない(シークレットフォルダへ入った本の記録も付いていく ―― 網羅表 181・242) | 済(書く時点で行を引く) | 該当しない(付け替えそのもの。tail でつなぐ 59-60) | 該当しない(アプリで 1 つ) | 済 82-89(計画中に古い ID へ書かれた行も運ぶ) |
| B7 | COC:518 `setCoverFile` → LS:631 `setExternalCover`・LS:753 `setShelfCoverImage(fileURL:)` | W1(529・652-662 手がかり、633 FileIO、765 復号と再符号化) | 該当しない(本ごとの値) | **欠け**(519 だけ) | **欠け**(`existingOrNewSettings` が作り直す LS:397-403) | 手がかりの待ちは済 652-654・196 / 中の待ちは **欠け** | 該当しない(確定した選択) | **欠け** |
| B8 | COC:618 `setCropAnchor` | W1(632。行が無い本だけ) | 該当しない | 済 638 | 該当しない(待つのは行が無いとき 621-623) | 済 632・652-654(1 周回ぶんの幅は範囲外と決めてある 633-636) | 該当しない | 済 637 |
| B9 | LS:730 `setShelfCoverImage(data:)`(呼ぶのは ShelfCoverImportViewModel.swift:278 だけ) | W1(735・740) | 該当しない | **欠け** | **欠け** | **欠け** | 該当しない(取り込みは最後まで走る設計 ―― ShelfCoverImportViewModel.swift:228) | 済 732-737 |
| B10 | VVM:1606 `drainPageFlipQueue` | W1 | 該当しない | 済(init で決まる値) | 済 2898 | 該当しない(開いている本はアプリの中で動かせず ―― FileBrowserOperations.swift:130、外の移動も付け替えない ―― AppStores.swift:389・664) | 済 1641・1275-1278 | 済 1641 |
| B11 | VVM:2292 `importComicInfoIfNeeded`、2178 目次・2230 書誌・2422 アウトラインの取り込み | W1(FileIO) | 該当しない | 済(書く関数が `skipsPersistence` でメモリへ) | 該当しない(メタデータ・レイアウトの行を作り直すのは設計 ―― CLAUDE.md の Metadata、VVM:3690-3692) | 該当しない(開いている本) | 済 2309・2334・2194・2246・2431 | 済 2348-2349・2363・2367-2371、目次は書く時点に 0 件か |
| B12 | VVM:2938 `scheduleSave` | W2(0.4 秒) | 該当しない | 済 2940 | 該当しない | 該当しない | 済 2940・2947・1249 | 該当しない(今の値を書く) |
| B13 | VVM:2980 `loadCurrentSpread` | W1 | 該当しない | 済 2918-2920・2940 | 済 3062 | 該当しない | 済 3041・1270-1281 | 済 3041 |
| B14 | VVM:4099 `setPageLayout`(VV:1812-1830 の範囲のシートから) | W1(4132 → 4015。キャッシュに無いページだけ `pageSize`) | 該当しない | 済 4100 | **欠け** | 該当しない(開いている本) | **欠け** | **欠け** |
| B15 | VVM:4228 `rotatePage` | W1(4234) | 該当しない | 済 4240 | 該当しない(推測: 表示中のページ、ヘッダー 1 つの読み) | 該当しない | 済 4235・4206 | 済 4235-4236 |
| B16 | VVM:4259 `autoLayoutFromCurrentView`(VV:1885-1896 の確認から) | W1(4265) | 該当しない | 済 4260 | **欠け** | 該当しない | **欠け** | **欠け** |
| B17 | VVM:4293 `autoLayoutForBookWithoutLayoutData` | W1(4311) | 該当しない | 済 4302 | 該当しない(空のときだけ書き、4315 で見直す) | 該当しない | 済 4315 | 済 4315 |
| B18 | BLV:2272 行の「＋」`addBookmark` | W1(2289 FileIO で本の場所を解く。期限なし) | 該当しない | 該当しない(待つ間に変わる判定が無い) | **欠け** | **欠け** | 該当しない | 済 BookmarkStore.swift:514-518 |
| B19 | BLV:865・ContentView.swift:2228 ブックマークの名前の変更 | W3 | 該当しない | 該当しない | 済 878・2240(id で引き直し、消えていれば知らせる) | 済(id) | 該当しない(窓を閉じても・ビューが消えても、シートのボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 該当しない |
| B20 | BLV:894・918・944 すべて削除の 3 つの確認 | W3 | 該当しない | 該当しない | 済 903・929・954(`stillListed`) | 済 1014-1017 | 該当しない(窓を閉じても・ビューが消えても、アラートのボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 該当しない(押した時点の行) |
| B21 | Views/BulkRenameBookmarksSheet.swift:434 `applyRenaming` | W1(期限つき 460-467) | 該当しない | 該当しない | 該当しない(書く時点に読み直す 476) | 済 461・469(`BookIDFollower`) | 該当しない(閉じた後に走る設計 435) | 済 476 |
| B22 | ContentView.swift:2317 シークレットフォルダの移行の知らせ | W2(1 秒)+ W3 | 該当しない | 該当しない(アプリ全体の印) | 済 2323 | 該当しない | 済 2334・2324 | 済 2323・2325 |
| B23 | Views/Export/ExportWindowContent.swift:996 書き出し用のカバーの画像を選ぶ | W3(ポップオーバーの中のパネル = アプリモーダル) | 該当しない | 済(`setCoverFile` 519) | 該当しない(アプリモーダル) | **欠け** | 該当しない(アプリモーダル) | 該当しない |
| B24 | VV:1857-1880 差し替えの確認 → VVM:3681 `resolveLayoutReplacement`(拾い漏れ) | W3 | 該当しない | 済 3693 | 該当しない | 該当しない | 済(relay) | **欠け** |
| B25 | VV:1729-1746 書き出しの後 → 1146 `cleanUpExportedBook`(拾い漏れ) | W1 + メニューを閉じるまで | 該当しない | 済 1146 | 該当しない | 該当しない | 済 1121-1125 | **欠け** |
| B26 | VV:1779-1795 再開の確認 → `persistState`(拾い漏れ) | W3 | 該当しない | 済 | 済 2898 | 該当しない | 済(relay) | 該当しない |
| B27 | ContentView.swift:964-990 起動時の見つからない本の一覧(拾い漏れ) | W3 | 済 413 | 該当しない | 済 CS:2155-2158 | 済(UUID) | 該当しない(窓を閉じても・ビューが消えても、シートのボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 一部済 CS:2152-2173 / **欠け** |
| ― | 非該当(拾い違い): COC:570(OK だけのアラート)、VVM:102(メモリの上のフラグ)、BLV:887(OK だけ)、ContentView.swift:1684(読み取りの閉包)、ExportWindowContent.swift:733(表示を下ろすだけ。856・992・923 は待たずに書く ―― 923 は K2 済 482)、VV:299(クリックの受け付けまでの時間)、BLV:1310(B5 の入口) |||||||

欠けの事実(点検の報告から。§4 で振り分け):
- B2 K3: アクターの外で PNG を符号化して書く間(233-252)に、キャッシュを OFF(292-299)・「今すぐ削除」(414-418)にすると、フォルダを作り直して 1 枚書く。OFF なら次の起動の最初の
  configure が消す(286-299)。「今すぐ削除」の後に残った 1 枚は刈り込みまで残る。アプリ内(キャッシュ)。
- B5 K3・K4・K5・K6: 本全体などの範囲を選ぶと、ページ 1 枚ずつ `pageSize`(キャッシュに無いページは書庫のヘッダーを読む ―― PageLoader.swift:912-934)を待つ。その間に、同じ窓の
  「レイアウトをすべて削除」で消した行を作り直す(K3。削除は取り消せない ―― BLV:934)/ 本が動くと控えた `book` の古い ID へ書く(K4。編集ウインドウの本はビューアの本ではないので
  アプリの中でも動かせる ―― FileBrowserOperations.swift:130)/ 別の本を選ぶか窓を閉じると PageLoader が手放され `pageSize` が nil になり(PageLoader.swift:913)、残りを「横長で
  ない」とした配置を書く(K5)/ 待つ間にビューアで付けた除外を、計算した状態で上書きして消す(K6。LS:1032)。どれもユーザーデータ(レイアウト)。
- B7 K2・K3・K4・K6: 画像の登録の確かめ(633)・復号と再符号化(765)を待つ間に、シークレットフォルダにされても書く / 保存データを消されても表紙だけの行を作り直す / 本が動くと
  古い ID に行を作る(`inFlightWriteTargets` は手がかりの待ちの間だけ ―― 652-654)/ 2 回続けて選ぶと先の選択が後から上書きする(`setCropAnchor` の 637 のような控えが無い)。
  書かれるのはアプリ内(表紙の選択 ―― 網羅表 B9)。
- B9 K2・K3・K4: zip の取り込みは「知っている本か・シークレットか」をループの前に 1 回だけ判定し(ShelfCoverImportViewModel.swift:242-245)、その後 1 冊ずつ FileIO を待つ。
  アプリ内(コレクション表紙)。
- B14・B16 K3・K5・K6: B5 と同じ形(ビューア)。B14 の待ちは下調べ(wideImageCache)が済む前だけ(ソリッドの cb7 で 10 秒 ―― VVM:3349-3351 のコメントの実測)。B16 は本全体を
  上書きする。どちらも `hasReleasedResources` を見ない(同じ形の B17 は 4315 で見る)。ユーザーデータ(レイアウト)。
- B18 K3・K4: 期限なしで本の場所を解く間に、同じ窓で「ブックマークをすべて削除」すると後から 1 件できる / 本が動くと古い ID に作り、古いパスの記録に今の node を足す
  (BookmarkStore.swift:520-523)。待ち自体は、行に識別子を持たなくなった段 8b より前の名残(本を開いたときに記録へ登録される)。ユーザーデータ(ブックマーク)。
- B23 K4: パネルの間(上限なし、アプリモーダル)に、自動リネーム・判定から付け替えが届くと、古い ID で `setCoverFile` を呼び、古いパスに表紙だけの行を作る。アプリ内。
- B24 K6: 差し替えた本を 2 つの窓で開くと両方に確認が出る(「次の本へ」は別の窓で開いていても自分の窓で開く ―― VVM:2905-2908)。窓 A で「残す」を選んで直した後に、窓 B で
  「破棄」を選ぶと A の直した分も消える。ユーザーデータ(レイアウト)。
- B25 K6: 「保存データ: 削除」が ON で、書き出しの間にほかの窓で足したブックマーク・レイアウトも、書き出し後の片付けが消す(1151-1157。取り消せない)。ユーザーデータ。
- B27 K6: 一覧を出している間にボリュームが繋がり本が見つかっても、チェックした本を外す(`missingBookSweepPlan` CS:2149-2174 は「今も見つからないか」を見直さない)。⌘Z で戻る。アプリ内。

### 3.2 G2a: ホームの画面(コレクション・インスペクタ・スマートライブラリ)

CS = CollectionStore.swift、COC = CoverOverrideController.swift、LS = LayoutStore.swift。「画面ごと消える」= 機能を OFF にするとホームのモードが切り替わり
(WelcomeLibraryState.swift:131、WelcomeView.swift:184-187)、シート・アラートを出していたビューが消えるので確定のボタンが押せない(SwiftUI が親と一緒に
シートを下ろすことは実測していない ―― §5)。

| # | 場所 | 待ち | K1 | K2 | K3 | K4 | K5 | K6 |
|---|---|---|---|---|---|---|---|---|
| A1 | Welcome/AddBooksPanel.swift:250 `addBooks`(232 `add`・218 `finishAdding` も) | W1(254・262 FileIO)、パネル経由は W3 も | **欠け** | 済 CS:1105 | 済 274・287-291(id で引き直す) | 該当しない(書く先はコレクションの id) | 該当しない(パネルが閉じても落とした先へ足すのは意図 228-231) | 済 275・CS:1180・234-237 |
| A2 | Welcome/BookCoverEditAreas.swift:116+126 コレクション表紙の画像を選ぶ → `COC.setCoverFile`(ドロップ 89 も) | W3 + W1(COC:529・LS:733) | 該当しない(表紙の指定は本ごとの行で機能に属さない ―― BookCoverEditAreas.swift:8-12) | **欠け**(COC:519 で入口に 1 回) | **欠け**(パネルの後で `item.bookID` を読む 128。ドロップ 89 は待つ前に読むので該当しない) | 一部済 COC:650-656(手がかりを待つ間)/ **欠け**(画像を待つ間) | 該当しない | **欠け** |
| A3 | BookCoverEditAreas.swift:354+362 ファイルブラウザの本の表紙(ドロップ 301 も) | W3 + W1 | 該当しない | **欠け** | 該当しない(行が無ければ作るのが仕様 ―― COC:512-514) | 一部済 / **欠け**(A2 と同じ) | 該当しない | **欠け** |
| A4 | Welcome/CollectionAutoFolderRow.swift:229+240 `choose`・273 `adoptDroppedFolder`・305+316 `grantAccess` | W3・W1 | 該当しない(許可・下書き) | 該当しない | 該当しない | 該当しない | 該当しない | 該当しない(同じ許可を足しても同じ) |
| A5 | Welcome/CollectionDetailView.swift:133 見つからない本の問い合わせ | W3(`runAsFinderDialog` = アプリモーダル ―― WindowSheet.swift:257) | 該当しない(アプリモーダルの間は環境設定を操作できない) | 該当しない | 済 167・172 | 該当しない(id) | 該当しない(モーダル) | 済 176 |
| A6 | CollectionDetailView.swift:219・CollectionGridView.swift:139・CollectionSidebar.swift:145 コレクションの名前の変更 | W3 | 済(画面ごと消える) | 該当しない | 済 WelcomeLibraryPane.swift:59・77 / CollectionGridView.swift:217-221 / CollectionSidebar.swift:240-244 | 該当しない | 済 | 済 CS:911 |
| A7 | CollectionDetailView.swift:382・CollectionSidebar.swift:166・CollectionGridView.swift:164 コレクションの削除の確認 | W3 | 済(画面ごと消える) | 該当しない | 済 390 / 177 / 228 | 該当しない | 済 | 該当しない(取り消せる) |
| A8 | CollectionDetailView.swift:578 同期の確認シートの「外す」・Welcome/MissingItemsDialog.swift:24 見つからない項目の「外す」 | W3(シート、上限なし) | 済(画面ごと消える / MissingItemsDialog は 31・50-52) | 該当しない | 済 CS:2156 | **欠け** | 済(weak 586) | 済 CS:2156・2173 |
| A9 | Welcome/CollectionSettingsPopover.swift:110 `commitDraft` | W1(125・131 FileIO) | 済 134・143 | 該当しない | 済 143 | 該当しない(答えと書き込みの間に待ちが無い) | 該当しない(閉じたときに書くのが仕様 105) | 同じ窓は済 124-128 / 他の窓は **欠け** |
| A10 | CollectionSidebar.swift:837 グループの削除・917 作成・933 名前の変更 | W3 | 済 829-832・918・935 | 該当しない | 済 848・876-881 | 該当しない | 済 | 済 CS:2438・779・791 |
| A11 | Welcome/CrossFeatureActions.swift:183 スマートライブラリの対象に追加 | W1(188・192・204) | 済 197・208 | **欠け** | 該当しない(足す) | **欠け** | 該当しない(static。窓が閉じると旗の閉包が false ―― SmartLibraryPane.swift:305) | 済 SmartLibraryStore.swift:204 |
| A12 | Welcome/HomeBookTransfer.swift:253 コレクションに登録(ドラッグ) | W1(263) | 済 264 | 済 CS:1105 | 済 267 | 該当しない | 該当しない(static) | 済 269・CS:1180 |
| A13 | Welcome/Inspector/HomeInspectorMetadataSection.swift:663 `fillLocatorIfNeeded` | W1(668 FileIO) | 該当しない(メタデータは機能で止まらない) | **欠け** | 済 BookMetadataStore.swift:591 | 済 同 591 | 該当しない | 済 同 592 |
| A14 | Welcome/SmartLibrary/SmartLibraryPane.swift:123 条件のシートの保存 | W3 | 済(画面ごと消える) | 該当しない | **欠け** | 該当しない(UUID) | 済 | 済(後の保存が丸ごと置き換える ―― 後の操作が勝つ決まりどおり。SmartLibraryStore.swift:143-146) |
| A15 | SmartLibraryPane.swift:134 スマートコレクションの削除の確認 | W3 | 済(画面ごと消える) | 該当しない | 済 SmartLibraryStore.swift:149-151 | 該当しない | 済 | 該当しない |
| A16 | Welcome/WelcomeView.swift:249 `finishCreation`(名前のシートの後に作る) | W3 + W1(265・280・285・347) | **欠け**(シートを出すとき 223 だけ) | 済 CS:1105・1135-1138 | **欠け**(グループを `BookLibrary` のオブジェクトで掴む) | **欠け**(自動登録フォルダのパス) | 済 310(weak) | 済 CS:890 |
| A17 | WelcomeView.swift:531 `add`(466 `addDropped` も) | W1(480・551) | **欠け** | 済 CS:1105 | 済 555-559 | 該当しない | 該当しない(書くのは URL と id) | 済 561・CS:1180 |
| ― | 非該当(拾い違い): BookCoverEditAreas.swift:244(`.task` は @State に絵を入れるだけ)、CollectionDetailView.swift:744・RecentBooksPopover.swift:132(右クリックで待たずに書く)、CollectionSidebar.swift:416(頼みを積むだけ。書くのは 837) |||||||

欠けの事実(点検の報告から。§4 で振り分け):
- A1・A16・A17 K1: NAS の大きなフォルダの振り分け・走査を FileIO で待つ間(AddBooksPanel.swift:39-40 のコメント「NAS 上の大きなフォルダ」)に、別の窓の環境設定で
  コレクションを OFF にできる。`CS.add`・`createCollection`(886-906)は旗を見ない。表紙の抽出だけは止まる(CollectionCoverExtractor.swift:410)。同じ型の
  `createCollections` は待った後に旗を見ている(WelcomeView.swift:439)。書かれるのはアプリ内の情報(コレクションの行)。
- A2・A3 K2: 画像を FileIO で読んで再符号化する間(CollectionCoverSourceStore.swift:115-116。NAS の画像なら秒単位)に、その本のフォルダをシークレット
  フォルダにできる。同じクラスの `setCropAnchor` は待った後に確かめ直している(COC:639)。シークレットフォルダを足しても既存の行は消さない。
- A2 K3: パネルを出している間(上限なし)に別の窓でその本をコレクションから外すと、消えた `CollectionItem` の `bookID` を読む(128)。消えた行の読み出しで
  落ちうることは AddBooksPanel.swift:56-59・CollectionSettingsPopover.swift:26-30 のコメントにある(実際に落ちるかは未確認)。
- A2・A3 K4: 画像を待つ間に本の名前を変えると、付け替えの後に古い bookID へ書き、`existingOrNewSettings` が古いパスに新しい行を作る(LS:734・642)。
  `inFlightWriteTargets` は手がかりを待つ間しか追わない(COC:650-656)。付け替え役の while ループが拾うのは知らせを出す前に書かれた行だけ
  (BookRecordRelocator.swift:78・89-95)。書かれるのは表紙の指定。
- A2・A3 K6: NAS の画像 A を選んで待つ間に「デフォルトに戻す」か画像 B を選ぶと、最後に終わった A が上書きする。`setCropAnchor` には最後の値の控えがある
  (COC:626-640)が、`setCoverFile`・`resetCover` には無い。
- A8 K4: シートを出したまま Finder で本を移してアプリへ戻ると、判定(FileRecordStore.swift:420・422)が見つけて付け替えるが、シートの行はチェックされたまま
  残り、「外す」で見つかった本を外す(CS:2155-2158 は id と同期だけを見る)。⌘Z で戻せる(DataUndoSteps.swift:242-250)。「場所を指定…」で付け替えた本は
  行から消す(MissingBooksCleanupSheet.swift:34-36・189)が、自動で見つかった移動は扱っていない。アプリ内の情報。
- A9 K6: 窓 A と窓 B で同じコレクションの自動登録フォルダを確定し、FileIO の待ちの順で後から終わった方が上書きする(順番待ちは窓ごとの @State 124)。アプリ内。
- A11 K2・K4: フォルダが本かを FileIO で調べる間(194)に、シークレットフォルダにされる・移される。K2 はカタログがシークレットフォルダの本を記録しない
  (161-162)ので、足しても 1 冊も並ばないだけ。K4 は `SmartLibraryStore.relocate` がまだ一覧に無いので素通りし、古いパスが入る。アプリ内。
- A13 K2: 確定の後の probe(668)の間にシークレットフォルダにされると、その本の同定の記録が足される。メタデータの行は待つ前に書かれている。アプリ内。
- A14 K3: 編集中に別の窓でそのスマートコレクションを削除すると、保存で作り直す(124-128 が `target.isNew` を見ない)。アプリ内。
- A16 K3・K4: 走査を待つ間にグループを削除されると、掴んだ `BookLibrary` のオブジェクトへ作る(AddBooksPanel は `library(withID:)` で引き直す 287)。
  自動登録フォルダを移されると古いパスを書く(まだコレクションが無いので付け替えの相手が無い)。アプリ内。

### 3.3 G2b: コレクションの裏の仕事・スマートライブラリの一覧・メタデータの編集・規則・表紙の zip

| # | 場所 | 待ち | K1 | K2 | K3 | K4 | K5 | K6 |
|---|---|---|---|---|---|---|---|---|
| C1 | Services/CollectionAutoFolderScanner.swift:312 `finishScan`(249 の待ちと 409 `recheckPendingFiles` も) | W1(列挙は 1 回最大 30 秒で打ち切る 68・249、FileIO 373) | 済 343・371 | 済 375 | 済 349・382 | 済(動いた本は登録の確かめで落とす ―― CollectionStore.swift:1023-1024・1044) | 済 343・371 | **欠け**(待つ間の自動登録フォルダの付け替え・解除) |
| C2 | Services/CollectionCoverExtractor.swift:562 `extract` | W1(解決 最大 15 秒 136・586、読み込み 616、JPEG 653、札 664) | 済 595・626・639 / **欠け**(653・664 の後) | **欠け** | 済 629・640・665 | 該当しない(書く先は item の UUID) | 済 595・626・393 | 済 543-547・734-736 |
| C3 | CollectionCoverExtractor.swift:765 並べ方の設定の廃止による作り直し・840 PDF の向きの直しによる作り直し(一度きり) | W1(Task.detached 796-818・860-881) | 済 507-510・819・882 | 該当しない(書くのは済み印と待ち行列) | 済 897 | **欠け** | 済 818・881・393 | 該当しない(積むだけ) |
| C4 | ViewModels/MetadataCorpusStore.swift:142 `save` | W1(FileIO 150) | 該当しない(OFF でも記録は残す設計 6-8) | 済 172-176(書くのは最新の記録。シークレットの本は先に外す 84-91) | 該当しない(アプリで 1 つのファイル) | 済 95-117・172-176 | 済 153 | 済 145-147・172-176 |
| C5 | ViewModels/ShelfCoverImportViewModel.swift:223 `apply`(コレクション表紙の zip の読み込み ―― B9 と同じ流れ) | W1(zip の読み 266 期限なし、行ごとの解決 最大 45 秒) | 該当しない(OFF でも動かす側 ―― DataTransferSettingsView.swift:57。OFF の間の変化は抽出役が覚える CollectionCoverExtractor.swift:717-719) | **欠け** | **欠け** | **欠け** | 該当しない(最後まで続ける設計 120-121・228) | **欠け** |
| C6 | ViewModels/SmartLibraryCatalog.swift:367 `rebuild` → 記録 403 | W1(375・384) | 済 387 | 済 395-398 | **欠け** | 済(99-104・126・384) | 済 402 | 済 387 |
| C7 | SmartLibraryCatalog.swift:367 `rebuild` → `saveCache` 439 | W1(408) | 済 410 | **欠け** | 済 472・480 | 済 326・529-537 | 済 437 | 済 410・537 |
| C8 | SmartLibraryCatalog.swift:513 `saveCache` | W1(533・536) | **欠け** | 済 537 | 該当しない(アプリで 1 つのファイル) | 該当しない | 該当しない | 済 529-537 |
| C9 | Views/MetadataEditor/MetadataEditorView.swift:844+979+990 シリーズ名の一括の付け替え | W3 → W1 → W3 | 該当しない(メタデータは機能に依らない) | **欠け** | 済 MetadataWorkspace.swift:1406 | 済 1405・525 | 済 WindowSheet.swift:229 | 済 731-732・1407-1408 |
| C10 | MetadataEditorView.swift:850+855 「メタデータを削除」の確認 | W3 | 該当しない | 該当しない(消すだけ) | 済 MetadataWorkspace.swift:1173 | 済 1176 | 該当しない(窓ごと消え、アラートのボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 該当しない |
| C11 | MetadataEditorView.swift:859・528-530 作り直しの確認 | W3 | 該当しない | 済(推測: 窓を作り直すと表ごと外れる 51・438、無い本は 1406 で落ちる) | 済 1406 | 済 1405 | 該当しない | 済 864・530・1408 |
| C12 | MetadataWorkspace.swift:1049 `setLocked`・1121 `unlock`(拾い漏れ)・1490 `narrowEditsAfterUnlock` | W1(メタデータ生成の 1 回分) | 該当しない | **欠け** | 済 1088・1140・1150・1496・1504 | 済 1087・1136・1496・1504 | 該当しない | 済 1088-1091・1140・1150・1496・1504 |
| C13 | MetadataWorkspace.swift:515 `commit` の手がかり(552-559) | W1(FileIO 554) | 該当しない | **欠け** | 済 BookMetadataStore.swift:590 | 済 590 | 該当しない | 該当しない(無いときだけ書く 586-593) |
| C14 | MetadataEditorView.swift:520-527 古い欄の本の確かめ(拾い漏れ) | W3 | 該当しない | 済 202 | 済 BookMetadataStore.swift:451 | 済 451 | 該当しない | 済 451-453 |
| C15 | MetadataEditorView.swift:1149 コレクションに登録(拾い漏れ) | W1(期限なし ―― StoredBookLocator.swift:158-166) | 済 CrossFeatureActions.swift:63・HomeBookTransfer.swift:265 | 済 HomeBookTransfer.swift:263-266 | 済 268・270 | 済(今の URL から登録) | 該当しない | 済 CollectionStore.swift:1186-1188 |
| C16 | Views/MetadataRules/PresetEditorView.swift:119・126・RulesEditorView.swift:150・355(拾い漏れ)の確認 → 規則の差分 | W3 | 該当しない | 該当しない(規則) | 該当しない(消えていれば何もしない) | 該当しない | 該当しない | 済 MetadataRulesStore.swift:161・170 |
| C17 | PresetEditorView.swift:142 「名前をつけて保存」(拾い漏れ) | W3 | 該当しない | 該当しない | 該当しない | 該当しない | 該当しない | **確かめられず**(確定のときに名前の重なりを確かめ直さない ―― 148。§5) |
| C18 | Views/ShelfCoverImportWindow.swift:246 zip を選んだフォルダを覚える | W3 | 該当しない | 該当しない(本ではない) | 該当しない | 該当しない | 済 WindowSheet.swift:135 | 該当しない |
| ― | 非該当(拾い違い): MetadataEditorView.swift:249(灰色の印はメモリだけ)、MetadataWorkspace.swift:317・565・680(メモリだけ・テストの口)、RulesEditorView.swift:1446(利用者のファイル)・953(待たずに書く) |||||||

欠けの事実(点検の報告から。§4 で振り分け):
- C1 K6: フォルダ A の列挙中(1 回最大 30 秒で打ち切るが列挙そのものは走り続ける ―― 68・249、NAS の数千冊の棚では長い ―― 216-218)に自動登録フォルダを B に替えると、
  終わった走査が A の本を足す(348 はコレクションを id で引くだけ、380-383)。同期していれば見直しの一覧に出るが自動では外れない。アプリ内。
- C2 K1: JPEG を書く・札を捨てる間(actor の 1 回)に OFF にすると `.ready` を書く。状態は書いた JPEG と一致し、OFF の間の変化は覚えて ON で作り直す(717-719)。アプリ内。
- C2 K2: 判定(567)の後、解決(最大 15 秒)と本の読み込みの間にシークレットフォルダにされても、表紙の JPEG を書く。抽出役は `SecretFolderStore.didChange` を受けず、シークレットに
  する前に作った表紙も消さない。アプリ内。
- C3 K4: 起動時の判定中に本が動くと、古い bookID で引いて空になり積まれないまま済み印が立ち、二度と判定しない(767-769・843)。表紙が古い並び・天地逆の PDF のまま残る。アプリ内。
- C5: B9 と同じ流れ。K6 は、取り込み中にインスペクタで選び直した表紙を後から zip の絵で上書きし、選んだ元画像も消す(LayoutStore.swift:774-780)。
- C6 K3: 前の回を待つ間に対象フォルダ X を外し、400 ms(317-319)以内に探索が終わると、X を含む roots で記録し直す(403)。次にフォルダの設定が変わるか次の起動まで残る。アプリ内。
- C7 K2: 組み立て(408)を待つ間にシークレットフォルダを足すと、catalog.json にその本のパスを書く(393-394 の約束に反する)。ペインが出ていれば 400 ms 後に集め直して
  上書きする(338-341)。閉じていれば次に出すまで残る(表示では 486-489 で除く)。アプリ内(秘密の約束)。
- C8 K1: 保存の待ちの間に OFF にしても書く。書くのは OFF の前に集め終えた一覧で、OFF は catalog.json を消さない(200-218)。
- C9・C12・C13 K2: メタデータ生成の 1 回分・ダイアログの答え(上限なし)を待つ間にシークレットフォルダにされても、既にある行のロック・直した欄・同定の記録のブックマークを書く。
  `BookMetadataStore` にはシークレットの判定が無い。シークレットフォルダが変わると窓は作り直すが、古い作業場の Task・閉包は書き続ける(MetadataEditorView.swift:536-538・428-438)。
  シークレットにする前の行は消さない(MetadataGenerator.swift:292 は母体から外すだけ)。ユーザーデータ(メタデータ)・アプリ内(記録)。

### 3.4 G3: 起動時の仕事・設定・許可・読み込み・ファイルブラウザ・自動リネーム・同定の記録

| # | 場所 | 待ち | K1 | K2 | K3 | K4 | K5 | K6 |
|---|---|---|---|---|---|---|---|---|
| D1 | App/AppStores.swift:695 `startMetadataGeneration`(1 秒の debounce → 738-743) | W2 | 済 739 | 済 740-742 | 済 741-742 | 済(書く時点のパス) | 済 701 | 済 702-703・740 |
| D2 | App/QooViewerApp.swift:2384 `openInNewWindow`(メインウインドウの枠 2533-2541・2613) | W1 + W2 | 該当しない(アプリ全体の値) | 該当しない(窓の位置) | 該当しない(キー 1 つ) | 該当しない | 済 2578・2597-2602・2609-2610・2561-2567 | 済 2609-2610 |
| D3 | Services/AutoRename/AutoRenameService.swift:398 `addTarget` | W1(FileRecordStore.swift:315 の FileIO 1 回。ネットワークは先に断る 400・413-418) | **欠け** | 該当しない | 済 AutoRenameStore.swift:224 | **欠け**(D11 と同じ根) | 該当しない | 済 AutoRenameStore.swift:225-226 |
| D4 | AutoRenameService.swift:480 `performAvailabilityPass` | W1 | 済 509 | 該当しない | 済 AutoRenameStore.swift:277 | 該当しない(OFF にするのは 2 回続けて見つからない対象だけ 518-524) | 済 509 | 済 AutoRenameStore.swift:278-279 |
| D5 | AutoRenameService.swift:579 `refreshConfirmations`(拾い漏れ) | W1(preview の FileIO 586・265) | 済 590 | 該当しない | 済 AutoRenameStore.swift:293 | **欠け** | 済 590 | **欠け** |
| D6 | Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:124 `store` | W1 | 済 125・135-138 | 該当しない(判定は仕事を作るとき ―― FileBrowserThumbnailProvider.swift:358。§5) | **欠け** | 該当しない(鍵) | 該当しない | 該当しない |
| D7 | Services/LibraryImportExportService.swift:628 `apply` の設定・規則・スマートライブラリ・よく使う項目・自動リネーム・シークレットフォルダ | W1 | 該当しない(読み込みは旗で止めない ―― AppStores.swift:508) | 該当しない(読み込みは特別扱いしない ―― docs/06:586-590) | 該当しない(アプリ全体の一覧へ書く) | 該当しない(JSON に書いてあるパス) | 該当しない(最後まで続ける設計 ―― LibraryImportWindow.swift:530-531) | 該当しない(上書きは書き出したときの値へ戻す操作。足すは書く時点で突き合わせる) |
| D8 | LibraryImportExportService.swift:797 `applyReadingStates`(801 `fetchByBookID` で拾った) | W1(808)+ W2(200 件ごと 757-761) | 該当しない | 該当しない | 済 813・815-817 | **欠け** | 該当しない | 済(足す 827-828) |
| D9 | LibraryImportExportService.swift:880 `applyMetadata` | W1 + W2 | 該当しない | 該当しない | 済(bookID で upsert) | **欠け** | 該当しない | **欠け**(足すの区切りの間) |
| D10 | LibraryImportExportService.swift:978 `applyCollections`・1207 `applyBookmarks`・1283 `applyLayouts`・311 `loadBook`(拾い漏れ) | W1(本の読み込み 324 など) | 該当しない | 該当しない | 済 1035-1050・1231-1236・1295 | **欠け** | 該当しない | 済 973-977・1231-1240・1342-1356 |
| D11 | ViewModels/FileIdentity/FileRecordStore.swift:314 `prepareFolderSettings`(同じ根: D3・D15・D16・D17・D10 の `loadBook`) | W1(FileIO 315) | 該当しない(共通の記録) | 該当しない | 該当しない(新しく登録) | **欠け** | 済 319 | 該当しない |
| D12 | FileRecordStore.swift:349 `registerFolderSettings`・1001 `refreshBookmarks`(拾い漏れ) | W1 | 該当しない | 該当しない | 済 1023 | 349 は **欠け**(軽い)/ 1001 は済 1022-1023 | 済 371・1020 | 済 373・1023 |
| D13 | ViewModels/NonBookFolderSweeper.swift:23 `sweep` | W1(許可の解決 最大 10 秒 ―― AppStores.swift:132・436 + FileIO 49) | 該当しない(OFF でも走る設計 19) | 該当しない(消す側) | 該当しない | **欠け** | 該当しない | **欠け** |
| D14 | 許可を足す 4 か所: SidePanelBrowserState.swift:641・AccessPermissionsSettingsView.swift:104・AutoRenameSettingsWindow.swift:605・FileBrowserActions.swift:483 | W3 + W1 | 該当しない(許可は共通) | 該当しない | 該当しない | 該当しない(FolderAccessStore.swift:310-327 が FileIO で確かめ直す) | 済 WindowSheet.swift:135・168-170 | 済 FolderAccessStore.swift:305・326 |
| D15 | Views/FileBrowser/FileBrowserActions.swift:511 `addFavoriteLocation`・576 `addToFavoriteLocations`(拾い漏れ) | W3 + W1 | **欠け**(524・538 で見るが、`addFolders` の中の待ちの後は見ない ―― FavoriteLocationStore.swift:51-52) | 該当しない | 該当しない | **欠け**(D11) | 済 533 | 済 FavoriteLocationStore.swift:58 |
| D16 | Views/SecretFolderSettingsView.swift:267 `addFolders`・SidePanelView.swift:938「シークレットフォルダに追加」(拾い漏れ) | W3 + W1 | 該当しない | 該当しない | 該当しない | **欠け**(D11。影響は秘密) | 済 WindowSheet.swift:135・168 | 済 SecretFolderStore.swift:154-156 |
| D17 | SidePanelView.swift:951 スマートライブラリの対象に追加(拾い漏れ ―― A11 と同じ関数) | W1 | 済 CrossFeatureActions.swift:195・206 | 該当しない | 該当しない | **欠け**(D11) | 該当しない | 確かめられず(§5) |
| D18 | Views/AppearanceSettingsView.swift:159・PanelSurfaceSettingsView.swift:92 色のシート | W3 | 該当しない(アプリ全体の値) | 該当しない | 該当しない | 該当しない | 該当しない(窓を閉じれば `.sheet(item:)` のボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 該当しない(シートが窓を塞ぐ)/ 済 622 |
| D19 | Views/AutoRename/AutoRenameSheets.swift:193 実行ログの削除の確認 | W3 | 済 AutoRenameSettingsWindow.swift:110-111 | 該当しない | 該当しない | 該当しない | 該当しない(窓を閉じても・ビューが消えても、確認のボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | **欠け** |
| D20 | Views/FileBrowser/FileBrowserAutoRenameActions.swift:84 `createAutoRenameRule`(対象が断られたら規則を消す) | W1 | 該当しない | 該当しない | 済 AutoRenameStore.swift:191 | 該当しない | 該当しない | **欠け** |
| D21 | Views/HistoryCleanupWindow.swift:119 履歴の削除の確認 | W3 | 該当しない | 該当しない | 済 129-131 | 済(id = パス) | **欠け**(閉じても確認の相手が残る ―― `.auxiliaryWindowPresence` が無い) | 済 129-131 |
| D22 | Views/LibraryCleanupWindow.swift:134 保存データの削除の確認 | W3 | 該当しない | 該当しない | 該当しない(消えた行を消しても何も起きない) | **欠け** | 済 130-133 | 該当しない(求めは「その本の保存データをすべて」) |
| D23 | Views/ResetDataSettingsView.swift:180・260 すべてのデータを削除 | W3 | 該当しない | 該当しない | 該当しない | 該当しない | 該当しない(窓を閉じても・ビューが消えても、アラートのボタンの閉包は呼ばれない ―― SheetDisappearanceTests、§5) | 該当しない(待つ間の書き込みも終了時に消える 279) |
| D24 | Views/SecretFolderSettingsView.swift:127 フォルダの保存データの削除の確認 | W3 | 該当しない | 該当しない | 該当しない | 済(消す相手はフォルダの中のパス。押した時点にも数え直す 185) | 確かめられず(§5) | 済 257-258 |
| D25 | AppPreferences.swift:822・863 キャッシュの設定 → `configure` | W1 | 該当しない | 該当しない | 該当しない | 該当しない | 該当しない | 済 ThumbnailDiskCache.swift:283・FileBrowserThumbnailDiskCache.swift:160 |
| D26 | FileIdentity/FileLocating.swift:75 `locate`・261 `offerRemoving` | W1 + W3 | 済 162・184・284 | 該当しない | 済 FileRecordStore.swift:823-827・DataUndoSteps.swift:229-235 | 済 153・826-827 | 済 WindowSheet.swift:135・282-283 | 済 826-827・DataUndoSteps.swift:229-235 |
| D27 | App/DebugControlPort.swift:554・527-538 | W1 | 該当しない(Debug 版だけ ―― `#if DEBUG`) ||||||
| ― | 非該当(拾い違い): DebugControlPort.swift:166・545、AutoRenameSettingsWindow.swift:72、CacheSettingsView.swift:156・174・187(確認なしで押すとすぐ消す)、SidePanelView.swift:2022(右クリックで待たずに消す) |||||||

欠けの事実(点検の報告から。§4 で振り分け):
- D3・D15 K1: 対象・よく使う項目を足す登録の FileIO(ローカルのフォルダ 1 つの inspect とブックマーク作り)の間に、ファイルブラウザ機能を OFF にできる。書くのは設定(アプリ内)。
  OFF の間は自動リネームの実行役が止まっているので名前の変更は起きない。ON に戻すと出てくる。
- D5 K6・K4: 対象の確かめ(preview。対象フォルダを下まで走査 265-268)の間に、設定ウインドウで同じ規則の置換の文字を変えても(`update(rule:)` は世代を進めない ――
  AutoRenameStore.swift:207-216、590 で止まらない)、`confirm` が書く時点の規則の署名で「確認済み」を付ける(298-300)。新しい規則の結果を利用者が見ないまま、利用者のファイルの
  自動の名前の変更が始まる。K4 は、待つ間に外で動いて立った「確かめ待ち」の印(100-102)を、待つ前の写しの判断で消す(294-295)。
- D6 K3: actor の外で 1 枚書く間に「削除」を押すと 1 枚残る。刈り込みの対象。アプリ内(キャッシュ)。
- D8・D9・D10 K4: 読み込みが本の場所を先に求め(locateAll 808・895、loadBook 319)、待つ間(本 1 冊の読み込み・件数 / 200 回の眠り)に、別の窓でアプリの中の移動が終わると、
  付け替えの後に古いパスへ書く(付け替え役の while ループは計画中の書き込みだけ運ぶ)。読書位置・ブックマーク・レイアウト・メタデータはユーザーデータ。読み込みの窓は独立した
  Window でモーダルではない(LibraryImportWindow.swift:534-551)。コレクションは項目がブックマークを持つので次の判定が見つける見込み(推測)。
- D9 K6: 「足す」で、見直し(921-925)の後に 500 件ずつ書いて眠る間(BookMetadataStore.swift:264-271)にインスペクタで直したメタデータを、後の区切りが上書きする
  (足すは既存を変えない約束 ―― 905-908)。ユーザーデータ。
- D11・D12・D15・D16・D17 K4: フォルダの設定を足す inspect の FileIO の間に、そのフォルダがアプリの中で動くと、移動の知らせの後で古いパスの記録と設定を書く。記録は動く前の
  ブックマークを持つので、次の判定(起動・アプリの切り替え・着脱 ―― AppStores.swift:422-426)が「動いた」と見つけて設定も付け替える。アプリが前にある間は次の切り替えまで救われない。
  シークレットフォルダ(D16)では、その間に開いた本が記録される。
- D13 K4・K6: 起動時の掃除が本でないフォルダ P を調べる間(許可の解決 最大 10 秒 + 候補すべての子の読み)に、P の名前へ本 B を「置き換える」・改名すると、B の行が P へ運ばれた後に
  P の保存データとして消す(BookSavedDataEraser.swift:114-124 はパスで消し、確かめ直さない)/ P へ画像を入れて本にして開いても消す。ユーザーデータ、取り消せない。
- D19 K6: 「実行ログを削除しますか?」を出している間も自動リネームは名前を変え続け、ログに足す(AutoRenameService.swift:923)。「削除」で確認の後に足された行も消え、その名前は
  「元の名前に戻す」が使えなくなる。
- D20 K6: 規則を作ってから対象を足す待ちの間に、設定ウインドウで新しい規則を直しても、対象が断られると規則ごと消す(AutoRenameStore.swift:190-193)。アプリ内。
- D21 K5: 補助窓は閉じても @State が残り(CLAUDE.md)、`pendingDeletion`(52)が残って開き直すと古い相手の確認がまた出る(推測。実機で未確認)。書く時点に今の一覧と突き合わせる。
- D22 K4: 確認を出している間に別の窓で本 A を移し、本 B を A の元のパスへ移す(置き換える)と、「削除」で B の保存データが消える。A を移しただけなら何も消えず、知らせも無い。
  `LibraryCleanupViewModel` は `.booksDidRelocate` を受けない。ユーザーデータ、取り消せない。

### 3.5 4 組の点検の外で、点検の報告が指した所を私が確かめた行

| # | 場所 | 待ち | K1 | K2 | K3 | K4 | K5 | K6 |
|---|---|---|---|---|---|---|---|---|
| E1 | Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift:358 → 752・785・815 絵を作ってディスクキャッシュへ書く | W1(絵を作る間) | 該当しない(キャッシュ) | **欠け**(シークレットの判定は仕事を作るとき 358 だけで、書く前に見直さない) | 該当しない | 該当しない(鍵) | 該当しない | 該当しない |
| E2 | Views/MetadataRules/PresetEditorView.swift:142 「名前をつけて保存」(C17) | W3(ポップオーバー) | 該当しない | 該当しない | 該当しない | 該当しない | 該当しない | **欠け**(名前の重なりを確定のときに確かめ直さず、`setPreset(original: nil)` は同じ名前のルールセットを丸ごと書く ―― qooMeta の PresetCatalog.swift:111-) |

**読んでいない範囲**: `FileRecordStore` の判定の回(FileRecordStore.swift:450-640)は、4 組の行に入っておらず、点検していない(G3 の報告 §4)。同定の層は PR #5 の網羅表で
「待つ間の変化」を R13 として点検済み(`file-identity-coverage-matrix-2026-12-07.md` §4・§5.2)なので、この表の範囲外とする。

## 4. 欠けの振り分け

**振り分けの決まり**(メモリ `review-findings-triage-gate` の基準 ―― 仕様に反する (a)・現実でユーザーデータに触れる (b)・CLAUDE.md の決まりに反する (c) ―― を、
この表の列に当てたもの。仕様 §5.5 の R0 と同じ決まり):
- **P0 待った後は、待つ前に行った判定をすべて今の状態でやり直す。** K1〜K6 はその場合分け: 機能の旗(K1)、入口で書いてよいかを判定している所はその判定(K2 ―― 判定の
  中身は機能ごとの既存の決まりのまま: 表紙の指定とインスペクタのメタデータはシークレットフォルダの本を断る、ブックマーク・レイアウトの編集は断らない)、対象の行・項目が
  あるか(K3 ―― 無ければ作り直さず、書かなかったことを知らせる。前例はブックマークの名前の変更 BookmarkListView.swift:878)、書く先の ID(K4)、持ち主が生きているか
  (K5)、後の操作が勝つか(K6 ―― CLAUDE.md の「the later request wins」は本を開く要求の決まりで、それを書き込みに広げたもの。前例のコード: `setCropAnchor` の
  `pendingCropAnchors`・`loadGeneration`・`openToken`)。
- **P1 書いてある決まり(CLAUDE.md・合意した仕様・網羅表)に反する欠け → 直す。** P0 は CLAUDE.md「re-checks it after every await before writing」・網羅表 R8・R13・
  CLAUDE.md「`BookRelocationNotice` で書き込み先を動かす」「補助ウインドウは閉じたら一時の状態を捨てる」から導いたので、P0 に反する欠けはここに入る ((a)(c))。
- **P2 ユーザーデータ(ファイル・本ごとの保存データ)を誤った先・誤った値で書く・消す欠け → 直す** ((b))。
- **P3 範囲外にしてよいのは、P1・P2 に当たらず、次の事実のどれかがあるときだけ**(「まれ」は根拠にしない。書いてある決まりより優先しない): (i) 待つ間にその出来事を
  起こせない(コードで)、(ii) 書いた結果が、書いてある既存の決まりで許された状態と同じ(決まりを引く)、(iii) 利用者の決定。範囲外にしたものは、該当するソースの箇所に
  「範囲外」と理由のコメントを書く。

### 4.1 直すもの(直し方の組ごと。1 つの組は 1 か所の直しで済むようにまとめた)

| 組 | 欠け(§3 の行とマス) | 根拠 | データ | 直し方(案) | 影響範囲 |
|---|---|---|---|---|---|
| F1 ページのレイアウトを広げて書く | B5 K3・K4・K5・K6、B14 K3・K5・K6、B16 K3・K5・K6 | P1(K4・K5・K6)・P2 | ユ(レイアウト) | 待った後に、手放されていないか(`hasReleasedResources`)・本の ID が付け替わっていないか・待つ前に控えたレイアウト(`overridesByKey`・`pageLayoutStates`)が今と同じかを確かめ、違えば書かずに知らせる(同じ形の B17 `autoLayoutForBookWithoutLayoutData` は 4315 で確かめている) | `ViewerViewModel.setPageLayout`・`autoLayoutFromCurrentView`・`BookLayoutEditorViewModel.setPageLayout` の呼び出し元(範囲のシート・確認・メニュー)。決まり: await の後の旗・断ったら知らせる・メインの負担 |
| F2 表紙の画像を選ぶ・読み込む | A2 K2・K3・K4・K6、A3 K2・K4・K6、B7 K2・K3・K4・K6、B23 K4、B9/C5 K2・K3・K4・K6 | P1・P2(B9/C5 の K3 は消した保存データの行を作り直す) | ア(表紙の指定)。ただし K3 は利用者の削除を打ち消す | 書く直前に、付け替えに付いていった今の本の ID で(待つ間ずっと `inFlightWriteTargets` で追う)、シークレットフォルダか・行が消されていないか(消されていれば作り直さない)・同じ本へ後から選んだものが無いか(本ごとの通し番号 ―― `setCropAnchor` の `pendingCropAnchors` と同じ形)を確かめる。A2 はパネルを出す前に本の ID を控える(ドロップの 89 と同じ)。zip の取り込み(B9/C5)は 1 行ごとに今の照合とシークレットを見直す | `CoverOverrideController.setCoverFile`、`LayoutStore.setExternalCover`・`setShelfCoverImage`、`ShelfCoverImportViewModel.apply`、書き出しのカバー列・インスペクタの表紙。決まり: 断ったら知らせる(書かなかった数を結果に出す) |
| F3 フォルダの設定を足す(共通の手順) | D11 K4・D12(349)K4・D3 K4・D15 K4・D16 K4・D17 K4・A11 K4・A16 K4・D10(`loadBook`)K4 | P1(K4) | ア(設定)。D16 は秘密の約束にも関わる | `FileRecordStore.prepareFolderSettings` が、待つ間に届いた付け替えの知らせ(`FileSystemChange`)を自分の結果にも当ててから返す(1 か所の直しで 9 か所が直る)。`registerFolderSettings` も同じ | `prepareFolderSettings` の呼び出し元すべて(自動リネーム・よく使う項目・シークレットフォルダ・スマートライブラリ・自動登録フォルダ・読み込み)。決まり: 各機能が個別にパスを管理しない |
| F4 機能の旗 | A1・A16・A17・C2・C8・D3・D15 の K1 | P1 | ア | 待った後に、その機能の旗を確かめ直してから書く(同じ型の `createCollections` は WelcomeView.swift:439 で確かめている) | 各関数の呼び出し元。決まり: await の後の旗・断ったら知らせる(利用者の操作なら知らせる) |
| F5 書く先の取り直し(本の ID・項目) | A8・B27 K4・K6(見つからない本の一覧で、見つかった本を外す)、C1 K6(自動登録フォルダを替えた後に前のフォルダの本を足す)、C3 K4(一度きりの表紙の作り直しが動いた本を漏らして済み印を立てる)、C6 K3(外した対象フォルダを母体の記録へ戻す)、D5 K4・K6(自動リネームの確認の印)、D13 K4・K6(起動時の掃除)、D22 K4(保存データの削除の確認)、A9 K6(自動登録フォルダの確定が待ちの終わる順で決まる)、A16 K3(コレクションの作成が、待つ間に消されたグループのオブジェクトへ作る) | P1・P2(D5 は利用者のファイルの名前の変更の関所、D13・D22 は本ごとの保存データを取り消せずに消す) | ユ(D5・D13・D22)/ ア(ほか) | 書く・消す直前に、今の状態で対象を引き直す: 一覧は「今も見つからないか」を見る(`missingBookSweepPlan`)、走査は自動登録フォルダが待つ前と同じかを見る、作り直しは項目の id で引く、記録は今の対象フォルダで絞る、自動リネームは確かめた規則の署名と書く時点の署名が同じときだけ確認の印を付け、待つ間に立った「確かめ待ち」を消さない、掃除は消す直前にそのパスを見直し付け替えで来た本・開いた本を外す、削除の確認は `BookRelocationNotice` で相手を付け替える、自動登録フォルダの確定はコレクションごとの通し番号で最後に確定したものだけを書く、作成はグループを id で引き直し、無ければ作らずに知らせる(AddBooksPanel.swift:287 と同じ) | `CollectionStore.missingBookSweepPlan`・`CollectionAutoFolderScanner.finishScan`・`CollectionCoverExtractor.refreshCovers*`・`SmartLibraryCatalog.rebuild`・`AutoRenameStore.confirm`・`NonBookFolderSweeper.sweep`・`LibraryCleanupViewModel`。決まり: 移動への追従・断ったら知らせる |
| F6 シークレットフォルダ(入口の判定のやり直し) | A13 K2・C13 K2(同定の記録への補完)、C2 K2(表紙の抽出)、C7 K2(スマートライブラリの一覧のファイル)、E1 K2(ファイルブラウザの絵)、A11 K2(スマートライブラリの対象に追加 ―― 入口で断っている CrossFeatureActions.swift:190-191)、C9・C12 K2(メタデータの編集 ―― シークレットフォルダの本は一覧に出さない・インスペクタは書かない HomeInspectorMetadataSection.swift:131-151・592) | P1(P0。CLAUDE.md が名指しする経路と、入口の判定) | ア(秘密の約束) | 入口と同じ判定(`SecretFolderStore.isSecretAppWide`)を、書く直前にもう一度する | 各関数。決まり: シークレットフォルダ |
| F7 保存データの読み込み | D8・D9・D10 K4、D9 K6 | P1・P2 | ユ(読書位置・ブックマーク・レイアウト・メタデータ) | 読み込みの間に届いた `BookRelocationNotice` で、書く先の本の ID を付け替える。「足す」のメタデータは区切りごとに「まだ行が無い・読みだけの行か」を見直す | `LibraryImportExportService.apply*`。決まり: 移動への追従 |
| F8 確認・入力の後の書き方 | D19 K6(実行ログ)、D20 K6(規則)、B24 K6(差し替えの確認)、A14 K3(スマートコレクションの条件のシートの保存が、別の窓で消したものを作り直す)、E2(ルールセットの「名前をつけて保存」が、確定のときに名前の重なりを確かめ直さない ―― 入口ではポップオーバーが重なりを断る) | P1(K6)・P2(D19 は利用者のファイルの名前を戻す手がかり、B24 はレイアウト) | ユ(B24)/ ア | 確認を出した時点の相手だけを消す(ログは行の id、規則は作った直後のままのときだけ)。差し替えの確認は、ほかの窓が先に答えて指紋を記録し直していれば何もしない。保存は、対象が消えていれば作り直さずに知らせる。名前の重なりは確定のときにもう一度断る | `AutoRenameStore`・`FileBrowserAutoRenameActions`・`ViewerViewModel.resolveLayoutReplacement` |
| F9 窓を閉じたら捨てる | D21 K5 | P1(CLAUDE.md「Auxiliary Window scenes … drop temporary state when it closes」) | ア | 履歴の削除の窓に `.auxiliaryWindowPresence` を付け、閉じたら確認の相手を捨てる(保存データの削除の窓 130-133 と同じ) | `HistoryCleanupWindow` |
| F10 待ちそのものを無くす | B18 K3・K4 | P1・P2 | ユ(ブックマーク) | 行の「＋」の、本の識別子を求める待ちを消す(段 8b から行は識別子を持たず、本を開いたときに記録へ登録される。補完は M2 の 1 か所) | `BookmarkListView.addBookmark`、M2 |

### 4.2 範囲外にするもの(事実の根拠つき)

| 欠け | 事実 | 種類 |
|---|---|---|
| B2 K3・D6 K3(キャッシュを消した直後に 1 枚書く) | キャッシュは作り直せるもので(docs/06 の一覧)、消した後もふつうに表示すれば同じ絵を書き足す。大きさの上限の刈り込みの対象(ThumbnailDiskCache.swift:328-375・FileBrowserThumbnailDiskCache.swift:145-180) | (ii) |
| B25 K6(書き出し後の片付けが、書き出しの間にほかの窓で足したブックマーク・レイアウトも消す) | 利用者の決定(2026-12-07、仕様 §10 の Q2 で B): この設定は使う人が限られ、「保存データ: 削除」で書き出す人は DB に情報が残ること自体を望んでいない。片付けの時点にあるものをすべて消すのが仕様 | (ii) |
| D27(Debug の制御口) | `#if DEBUG` の開発者の口で、利用者のアプリに入らない(DebugControlPort.swift:1) | (i) |

A9 K6(2 つの窓で同じコレクションの自動登録フォルダを確定し、FileIO の待ちが終わる順で決まる)は、後に押したほうが負けうるので (iii) に当たらず、4.1 の F5 で直す。

## 5. 確かめられなかったこと(点検の報告から)

- ~~SwiftUI の `.sheet`・`.alert`・`.confirmationDialog` を出しているビューが消えたとき、ボタンの閉包が呼ばれないか~~ → **確かめた(2026-12-07、段 0)**:
  `qooViewerTests/Persistence/SheetDisappearanceTests.swift`(`.alert`・`.confirmationDialog`・`.sheet(isPresented:)`・`.sheet(item:)` × 窓を閉じる
  (`NSWindow.close()`)・`.id` で作り直す・条件で外れる)。**どの組でもボタンの閉包は呼ばれない**。作り直す・条件で外れるではシートが外れ、窓を閉じたときは
  シートが付いたまま窓ごと見えなくなる。違いは 1 つ: **`.sheet` の `onDismiss` は、作り直す・条件で外れるときに呼ばれる**(窓を閉じたときは呼ばれない)。
  アプリのコードに SwiftUI の `.sheet(onDismiss:)` は無い(2026-12-07 に grep。`onDismiss` はルーペの自前の閉包だけ)ので、どのマスも変わらない。シートの中身の
  `.onDisappear` は、0.5 秒の間には呼ばれなかった。§3 の「推測」の 7 マス(B19・B20・B27・C10・D18・D19・D23 の K5)は、この結果で「該当しない」と書き直した
  (欠けにしたマスは無い)。B15 の K3 と C11 の K2 の「推測」は別の前提(ヘッダーの読み・窓の作り直し)で、この確かめの外。
- 削除済みの SwiftData の行の属性を読むと落ちるか(A2 K3、A16 K3)。F2・F4 の直しで読まなくなるので、結果は変わらない。
- 待ちの実際の長さ(ネットワークの上の本の `pageSize`、メタデータ生成の 1 回)。振り分けは長さに頼らない決まり(P1・P2)で行ったので、結果は変わらない。
- `FileRecordStore` の判定の回(§3.5)。

