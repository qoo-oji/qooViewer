# 段5: 端の自動表示とアプリの外枠 計画(2026-12-20)

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 端に近づけて出すツールバー・プログレスバー・サイドパネルの「待つ・やめる・出す・隠す・譲り合う・ウインドウの外へ出たら閉じる」を、ウインドウごとに 1 つの型 `EdgeReveal` に置く。`ViewerView` と `ContentView` は「今この位置は帯の中か」を答えるだけにする |
| R2 | `AppState` にある端の自動表示の値 2 つと閉包 1 つ(`isSidePanelRevealed`・`isChromeAutoRevealed`・`hideAutoRevealedChrome`)を無くす |
| R3 | メニューバーが読む値を、値の型 `MenuCheckmarkState` 1 つに入れ子でまとめ、書く口を 1 つ(`updateMenu`)にする。項目ごとの写し(15 個の `@Published`、15 個の引数、`ContentView` での詰め替え)を無くす |
| R4 | メニューバーの中身を `QooViewerApp.body` から、ファイル・編集・表示・移動の 4 つの `Commands` の型へ移す。数行だけのアプリ・ヘルプと、中身がもう別の型になっているホームは本体に残す |
| R5 | メニューの項目の並び・題・ショートカット・淡色、メニューを開いている間は値を変えない仕組み、閉じたウインドウを掴まない仕組み(弱い箱)は変えない。変わるのは表 2 だけ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| V1 | 表示メニュー「コントラスト補正」は、ON の本でもチェックマークが付かない(2026-08-13 に機能を足した時から、値がメニューの写しに渡っていない) | ON の本ではチェックマークが付く | 画面だけ | メニューバー「表示」 | MANUAL 470 行(「ON の間はメニューにチェックマークが付きます」を足す) |
| V2 | 「表示までの時間」を 0 より長くしているとき、カーソルを端に置いたまま待ち時間の間にメニュー(右クリックなど)を開くと、メニューを開いたままツールバー・プログレスバーが出る(サイドパネルは出ない) | どれも出ない。メニューを閉じてマウスを動かすと、また待ってから出る | 画面だけ | 本を開いていて、ツールバーかプログレスバーを隠す設定のウインドウ(フルスクリーンを含む) | docs/09 の 304 行(「隠さない」に「出さない」を足す)。MANUAL 2433 行は変えない |
| V3 | 「プログレスバーを隠す」だけを ON にした(ツールバーは常に出している)ウインドウでは、ツールバーの位置を測っていないので、マウスをウインドウのどこで動かしてもプログレスバーが出て、ウインドウの外へ出るまで隠れない。ツールバーを隠す設定でも、本を開いた直後の測れるまでの一瞬は同じ | カーソルを上端(ツールバーの帯)か下端に近づけたときだけ出て、離れると隠れる。測れるまでの一瞬は下端だけで出る | 画面だけ | 本を開いていて「プログレスバーを隠す」だけが ON のウインドウ。一瞬のほうは隠す設定のウインドウすべて | MANUAL 220・2436 行(書いてあるとおりになるので変えない)、docs/09 の 305・310 行 |
| V4 | 待ち時間の間にカーソルをウインドウの外へ出し、待ちが明ける前に端へ戻すと、ツールバー・プログレスバーは最初に端へ入った時から数えて出る(サイドパネルは数え直す) | どれも戻った時から数え直す | 画面だけ | V2 と同じ | MANUAL 2433 行(「外へ抜けた場合は、表示されないまま終わります」のとおりになるので変えない) |
| V6 | (実装の照合で見つかり、2026-12-20 に依頼者が合意)ツールバー・プログレスバーを端で出している間に「隠す」を OFF にし、マウスを動かしてからまた ON にすると、次にマウスを動かすまで出たまま残る(OFF の間に「出ている」の値を戻していない) | ON にするとすぐ隠れる | 画面だけ | V2 と同じ | 無し(MANUAL・docs に書いていない) |
| V5 | コードの量(`--count HEAD` で数えた) | 行は 188 行減(足した 939・消した 1127)、関数は 8 個減、型の宣言は 11 個増(`EdgeReveal` と中の 3 つ、`ViewerMenuState`、`MenuBarContext`、`MenuBarCommands` とその 4 つの型)。見込みは 100 行減・10 個減・10 個増だった | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| `setRule` | `func setRule(_ rule: ((CGPoint, NSWindow) -> Answer)?, for edge: Edge)`。`Edge` は `.chrome`(ツールバーとプログレスバー)・`.sidePanel`。`Answer` は `.hold`(今は出しも閉じもしない。名前の変更のダイアログの間は、隠す設定かを見る前にこれを返す)・`.outside`・`.inside([Part: UInt64])`(出す部品と待つナノ秒)。登録しても外しても(nil)隠した所から始まる(今のカーソルに合わせるのはツールバー側だけで、呼ぶ側が続けて `settle` を呼ぶ。サイドパネルも合わせると、本を開いただけで出うる)。ビューアは、自分がまだ持ち主かの確かめ(`activeViewerToken`)の中でだけ外す | `ViewerView.handleOnAppear`(392 行)の閉包の登録と `clearAppStateBridgesIfStillOwner`(831・849 行) |
| `follow` | `func follow(_ edge: Edge, at location: CGPoint)`。`start` が付けた 1 つの見張りが、ツールバー側・サイドパネルの順に呼ぶ | `ViewerView.updateAutoHiddenChromeVisibility`(3775 行)・`ContentView.updateSidePanelReveal`(1844 行付近) |
| `settle` | `func settle(_ edge: Edge)`。今のカーソルの位置に待たずに合わせる | `ViewerView.settleAutoRevealedChromeToCursor`(3831 行) |
| `hide` | `func hide(_ edge: Edge? = nil)`。待ちも取り消す。nil は全部 | `ViewerView.hideAutoRevealedChromeNow`(3853 行)と、`isSidePanelRevealed` を下ろす 12 か所(`ContentView` 10・`AppState` 667 行・`ViewerView` 1532 行) |
| `start` | `func start(window: @escaping () -> NSWindow?)`。マウスとメニューの見張りを付ける | `ContentView.installSidePanelHoverMonitorIfNeeded`(1806 行)・`installMenuTrackingObserversIfNeeded`(2045 行)。共通部品 `EventMonitor`(マウス)と `NotificationObserverTokens`(メニューの知らせ)を使う |
| `stop` | `func stop()`。見張り・登録・待ちをすべて外す。`onDisappear` とウインドウの `willClose` の 2 か所が呼ぶ | `ContentView.removeSidePanelHoverMonitor`・`removeOutsideWindowMonitor`・`removeMenuTrackingObservers`(2067〜2081 行) |
| `closeIfCursorLeft` | `@discardableResult func closeIfCursorLeft() -> Bool` | `ContentView.dismissAutoRevealedChromeIfCursorLeftWindow`(1978 行) |
| `updateMenu` | `func updateMenu(_ change: (inout MenuCheckmarkState) -> Void)`。最新の値へすぐ書き、メニューが開いていなければ公開する値へ写す。値が同じなら知らせない | `AppState.setMenuShownBook`・`setFileBrowserMenu`・`setHomeMenu`(591〜616 行)・`updateMenuCheckmarkState`(769 行)・`resetMenuCheckmarkState`(866 行付近)。保留は共通部品 `MenuBarMenuGate.run` を使う |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 端の待ち・取り消し・出す | ツールバー・プログレスバー・サイドパネルで同じ手順が 3 回 | 3 つとも `EdgeReveal` の 1 つの手順・ツールバーとプログレスバーだけまとめる | 0・1 | 3 つとも `EdgeReveal` の 1 つの手順 | 無し |
| 帯の中かの判定 | ビューアに 3 回(動いたとき・本を開いたとき・待ちが明けたとき)、サイドパネルに 2 回。本を開いたときだけ、測れていないツールバーの位置を除く。常に出しているツールバーは測っていない | 端ごとに 1 つの関数で、常に出しているツールバーも測る・今のまま分ける | 0・1 | 端ごとに 1 つの関数で、常に出しているツールバーも測る | 無し(main との差は V3) |
| メニューを開いている間の扱い | サイドパネルは出しも隠しもしない。ツールバー・プログレスバーは待ちが明けると出る | どちらも出しも隠しもしない・今のまま分ける | 0・1 | どちらも出しも隠しもしない | 無し(main との差は V2) |
| メニューの値を書く口 | 同じ保留の手順が 5 つ(出ている本・ファイルブラウザ・ホーム・ビューアの値・ビューアの値の初期化) | `updateMenu` 1 つ・先の 3 つだけまとめる | 0・1 | `updateMenu` 1 つ | 無し |
| メニューの値の持ち方 | 同じ値を `AppState` の `@Published`・引数・`MenuCheckmarkState` の 3 か所に並べて書く(1 つ渡し忘れて V1) | `MenuCheckmarkState` 1 つに入れ子・項目ごとの写しを残す | 0・1 | `MenuCheckmarkState` 1 つに入れ子 | 無し(main との差は V1) |
| メニューの型への値の渡し方 | すべて `QooViewerApp` の本体が読む | 本体が読んだ値を `MenuBarContext` で渡す・型ごとに焦点の値を読む | 0・1 | 本体が読んだ値を `MenuBarContext` で渡す | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/ViewModels/EdgeReveal.swift | (ファイルの先頭) | 型の宣言。元は `ViewerView` 152〜163 行・`ContentView` 107〜135 行の `@State` と `AppState` の 366・411・422 行 |
| qooViewer/ViewModels/EdgeReveal.swift | init | テストがカーソルの位置とキーウインドウかを差し込む口。無し(`Services/`・`Views/` の `EventMonitor`・`MenuBarMenuGate`・`DelayedProgressIndicator`・`DelayedHover` を見た。`DelayedHover` は呼ぶたびに数え直すので使えない) |
| qooViewer/ViewModels/EdgeReveal.swift | shown | 移す: `isToolbarAutoRevealed`・`isProgressBarAutoRevealed`・`isSidePanelRevealed`・`isChromeAutoRevealed`。変わったら外の見張りを付け外しする(`ContentView.updateOutsideWindowMonitor`) |
| qooViewer/ViewModels/EdgeReveal.swift | isShown | 移す: 上の 4 つの読み手 |
| qooViewer/ViewModels/EdgeReveal.swift | setRule | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | follow | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | settle | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | hide | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | start | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | stop | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | closeIfCursorLeft | 表 3 |
| qooViewer/ViewModels/EdgeReveal.swift | reveal | 移す: `scheduleToolbarReveal`・`scheduleProgressBarReveal`・`revealToolbarNow`・`revealProgressBarNow`・`scheduleSidePanelReveal` |
| qooViewer/ViewModels/EdgeReveal.swift | cancelWaits | 移す: `cancelPendingChromeReveal`・`cancelToolbarRevealTask`・`cancelProgressBarRevealTask`・`cancelPendingSidePanelReveal` |
| qooViewer/ViewModels/EdgeReveal.swift | answerAtCursor | 移す: `isAutoRevealBandStillActive`・`isSidePanelRevealBandStillActive` の前半(キーウインドウで、カーソルが枠の中か) |
| qooViewer/ViewModels/EdgeReveal.swift | menuTrackingChanged | 移す: `installMenuTrackingObserversIfNeeded` の閉包 2 つ。テストが呼ぶ口 |
| qooViewer/ViewModels/EdgeReveal.swift | cursorMoved | 移す: `installSidePanelHoverMonitorIfNeeded` の閉包 |
| qooViewer/ViewModels/EdgeReveal.swift | isFree | 移す: 譲り合いの判定(`isChromeAutoRevealed`・`isSidePanelRevealed` を見ていた 5 か所) |
| qooViewer/ViewModels/EdgeReveal.swift | updateOutsideMonitor | 移す: `ContentView.updateOutsideWindowMonitor`。共通部品 `EventMonitor` を使う |
| qooViewer/Views/ViewerView.swift | isInChromeBand | 帯の判定の式だけをテストから呼べるように分けた(`chromeAnswer` の中身) |
| qooViewer/Views/ViewerView.swift | toolbarBottomReader | 移す: `mainZStack` の位置の測り。2 か所に付ける |
| qooViewer/Views/ContentView.swift | startEdgeReveal | 移す: `onAppear` の 3 つの呼び出し |
| qooViewer/App/MenuBar/MenuBarContext.swift | stores | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | revision | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | focusedReference | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | state | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | openWindow | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | preferences | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | launchCoordinator | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | locale | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | recentFiles | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | collectionStore | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | menuCheckmarkState | 移す: `QooViewerApp` が本体で読んでいた同じ値 |
| qooViewer/App/MenuBar/MenuBarContext.swift | context | 4 つの型が受け取る `MenuBarContext`(`MenuBarCommands` の要件) |
| qooViewer/App/MenuBar/FileMenuCommands.swift | context | 同上 |
| qooViewer/App/MenuBar/EditMenuCommands.swift | context | 同上 |
| qooViewer/App/MenuBar/ViewMenuCommands.swift | context | 同上 |
| qooViewer/App/MenuBar/GoMenuCommands.swift | context | 同上 |
| qooViewer/App/QooViewerApp.swift | recentFiles | 消す(使う所が `FileMenuCommands` へ移った) |
| qooViewer/ViewModels/AppState.swift | shownBook | `MenuCheckmarkState` の入れ子の値 |
| qooViewer/ViewModels/AppState.swift | viewer | `MenuCheckmarkState` の入れ子の値 |
| qooViewer/ViewModels/AppState.swift | fileBrowser | `MenuCheckmarkState` の入れ子の値 |
| qooViewer/ViewModels/AppState.swift | home | `MenuCheckmarkState` の入れ子の値 |
| qooViewer/ViewModels/AppState.swift | hasBook | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | isCurrentBookStackNestReference | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | isTransientBook | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | currentBookLeavesNoRecord | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | canCreateFolderInFileBrowser | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserNavigation | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserSelection | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserUndoTitle | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserRedoTitle | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserUndoRecency | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | fileBrowserRedoRecency | 消す(平らな項目。入れ子の `shownBook`・`fileBrowser` から読む) |
| qooViewer/ViewModels/AppState.swift | lacksBrowsableLocation | `menu.shownBook` を読む |
| qooViewer/ViewModels/AppState.swift | siblingBooks | 説明のコメントだけ |
| qooViewer/ViewModels/AppState.swift | edgeRevealChanges | `EdgeReveal` の変化を届ける購読(`openingChanges` と同じ形) |
| qooViewer/ViewModels/EdgeReveal.swift | cursor | `init` の口の値 |
| qooViewer/ViewModels/EdgeReveal.swift | isKeyWindow | `init` の口の値 |
| qooViewer/ViewModels/EdgeReveal.swift | window | `start` が受け取るウインドウ |
| qooViewer/ViewModels/EdgeReveal.swift | rules | `setRule` の登録 |
| qooViewer/ViewModels/EdgeReveal.swift | waits | 移す: 待ちの `Task` 3 つ |
| qooViewer/ViewModels/EdgeReveal.swift | isMenuTracking | 移す: `ContentView.isMenuTracking` |
| qooViewer/ViewModels/EdgeReveal.swift | mouseMonitor | 移す: `sidePanelHoverMonitor`。共通部品 `EventMonitor` |
| qooViewer/ViewModels/EdgeReveal.swift | outsideMonitor | 移す: `outsideWindowMonitor`。共通部品 `EventMonitor` |
| qooViewer/ViewModels/EdgeReveal.swift | menuObservers | 移す: `menuTrackingObservers`。共通部品 `NotificationObserverTokens` |
| qooViewer/Models/HomeMenuState.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Models/ImageExportKind.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Models/ViewerAction.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Models/ViewerInputRouting.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Views/BookOpenContextMenuItems.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/ViewModels/AppPreferences.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/ViewModels/AppearanceSettings.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Views/WindowMouseExitAccessor.swift | (ファイルの先頭) | コメントの古い名前だけ直す |
| qooViewer/Views/ViewerView.swift | chromeAnswer | 移す: `updateAutoHiddenChromeVisibility`・`settleAutoRevealedChromeToCursor`・`isAutoRevealBandStillActive` の帯の判定 |
| qooViewer/Views/ViewerView.swift | updateAutoHiddenChromeVisibility | 消す |
| qooViewer/Views/ViewerView.swift | settleAutoRevealedChromeToCursor | 消す |
| qooViewer/Views/ViewerView.swift | cancelPendingChromeReveal | 消す |
| qooViewer/Views/ViewerView.swift | cancelToolbarRevealTask | 消す |
| qooViewer/Views/ViewerView.swift | cancelProgressBarRevealTask | 消す |
| qooViewer/Views/ViewerView.swift | scheduleToolbarReveal | 消す |
| qooViewer/Views/ViewerView.swift | scheduleProgressBarReveal | 消す |
| qooViewer/Views/ViewerView.swift | revealToolbarNow | 消す |
| qooViewer/Views/ViewerView.swift | revealProgressBarNow | 消す |
| qooViewer/Views/ViewerView.swift | isToolbarAutoRevealed | 消す |
| qooViewer/Views/ViewerView.swift | isProgressBarAutoRevealed | 消す |
| qooViewer/Views/ViewerView.swift | toolbarRevealTask | 消す |
| qooViewer/Views/ViewerView.swift | progressBarRevealTask | 消す |
| qooViewer/Views/ViewerView.swift | syncMenuCheckmarkState | `updateMenu` を使う |
| qooViewer/Views/ViewerView.swift | setUpWindowObservers | `settle` を使う |
| qooViewer/Views/ViewerView.swift | handleOnDisappear | 待ちの取り消し(782 行)を消す。片付けは `clearAppStateBridgesIfStillOwner` の中の `setRule(nil)` だけにする(古い本の片付けが新しい本の表示を消さないように) |
| qooViewer/Views/ViewerView.swift | installScrollMonitor | 517 行の呼び出しを消す(見張りは `EdgeReveal` の 1 つ) |
| qooViewer/Views/ViewerView.swift | mainZStack | 位置の測り(`WindowYPositionAccessor`、1283 行)を、常に出しているツールバーにも付ける |
| qooViewer/Views/ContentView.swift | sidePanelAnswer | 移す: `updateSidePanelReveal`・`isSidePanelRevealBandStillActive` の帯の判定 |
| qooViewer/Views/ContentView.swift | cancelPendingSidePanelReveal | 消す |
| qooViewer/Views/ContentView.swift | removeMenuTrackingObservers | 消す |
| qooViewer/Views/ContentView.swift | removeSidePanelHoverMonitor | 消す |
| qooViewer/Views/ContentView.swift | removeOutsideWindowMonitor | 消す |
| qooViewer/Views/ContentView.swift | hasAutoRevealedChrome | 消す |
| qooViewer/Views/ContentView.swift | sidePanelHoverMonitor | 消す |
| qooViewer/Views/ContentView.swift | outsideWindowMonitor | 消す |
| qooViewer/Views/ContentView.swift | isMenuTracking | 消す |
| qooViewer/Views/ContentView.swift | sidePanelRevealTask | 消す |
| qooViewer/Views/ContentView.swift | menuTrackingObservers | 消す |
| qooViewer/ViewModels/AppState.swift | (ファイルの先頭) | `ViewerMenuState`(ビューアが一度に書く 15 個だけ。`isCurrentSpreadBookmarked` と一覧の番号 2 つは書く所が違うので `MenuCheckmarkState` の直下)と入れ子の宣言。移す: `MenuCheckmarkState` の平らな項目(1293 行〜) |
| qooViewer/ViewModels/AppState.swift | edgeReveal | `EdgeReveal` を持つ |
| qooViewer/ViewModels/AppState.swift | init | `EdgeReveal` の変化を自分の変化として届ける(`opening` と同じ形、148 行) |
| qooViewer/ViewModels/AppState.swift | menu | 公開する値。移す: 675〜721 行の 15 個の `@Published` と `menuShownBook`・`fileBrowserMenu`・`homeMenu` |
| qooViewer/ViewModels/AppState.swift | liveMenu | 保留する前の最新の値。移す: 各設定関数が閉包に掴んでいた新しい値 |
| qooViewer/ViewModels/AppState.swift | menuCheckmarkState | 移す: `ContentView.menuCheckmarkState`(1012 行)。隠す設定 3 つとシークレットかを足して渡す |
| qooViewer/ViewModels/AppState.swift | updateMenu | 表 3 |
| qooViewer/ViewModels/AppState.swift | isSidePanelRevealed | 消す |
| qooViewer/ViewModels/AppState.swift | isChromeAutoRevealed | 消す |
| qooViewer/ViewModels/AppState.swift | hideAutoRevealedChrome | 消す |
| qooViewer/ViewModels/AppState.swift | isSidePanelFloatingOverlay | `isShown` を読む |
| qooViewer/ViewModels/AppState.swift | hideSidePanel | `hide` を使う |
| qooViewer/ViewModels/AppState.swift | setMenuShownBook | 消す |
| qooViewer/ViewModels/AppState.swift | setFileBrowserMenu | 消す |
| qooViewer/ViewModels/AppState.swift | setHomeMenu | 消す |
| qooViewer/ViewModels/AppState.swift | menuShownBook | 消す |
| qooViewer/ViewModels/AppState.swift | fileBrowserMenu | 消す |
| qooViewer/ViewModels/AppState.swift | homeMenu | 消す |
| qooViewer/ViewModels/AppState.swift | updateMenuCheckmarkState | 消す |
| qooViewer/ViewModels/AppState.swift | resetMenuCheckmarkState | 消す |
| qooViewer/ViewModels/AppState.swift | setIfChanged | 消す |
| qooViewer/ViewModels/AppState.swift | refreshIsCurrentPageBookmarked | `updateMenu` を使う |
| qooViewer/ViewModels/AppState.swift | updateCurrentBookmarks | 一覧の番号を、保留の閉包の中(一覧を書き換えた後)で `updateMenu` から進める(docs/09 の 669 行) |
| qooViewer/ViewModels/AppState.swift | setSiblingBooks | 同上 |
| qooViewer/ViewModels/AppState.swift | isSlideshowActive | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isLoupeActive | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isPinchZoomed | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isPinchZoomedToMax | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isSpreadMode | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isRightToLeft | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | currentScalingMode | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isContrastCorrectionEnabled | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isPageShiftLocked | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | hasPartnerPageDisplayed | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | hasCurrentPageLayoutOverride | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | hasPartnerPageLayoutOverride | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | hasCurrentPageRotationOverride | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | hasPartnerPageRotationOverride | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | canRotatePages | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | isCurrentSpreadBookmarked | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | siblingBooksRevision | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/ViewModels/AppState.swift | currentBookmarksRevision | 消す(`MenuCheckmarkState` へ移す) |
| qooViewer/App/MenuBar/MenuBarContext.swift | (ファイルの先頭) | 型の宣言。`QooViewerApp` の本体が読んでいる値(ストア・作り直しの番号・焦点の弱い箱・メニューの値・`openWindow`・表示言語)の組 |
| qooViewer/App/MenuBar/MenuBarContext.swift | focusedAppState | 移す: `QooViewerApp.focusedAppState`(弱い箱から読む) |
| qooViewer/App/MenuBar/MenuBarContext.swift | openPickedURLInNewWindow | 移す: `QooViewerApp`(1988 行) |
| qooViewer/App/MenuBar/MenuBarContext.swift | openNewWindow | 移す: `QooViewerApp`(2025 行)。Dock のメニュー(735 行)も使う |
| qooViewer/App/MenuBar/FileMenuCommands.swift | (ファイルの先頭) | 型の宣言 |
| qooViewer/App/MenuBar/FileMenuCommands.swift | body | 移す: `QooViewerApp.body` の 802〜1141 行 |
| qooViewer/App/MenuBar/FileMenuCommands.swift | openRecentAccordingToPreference | 移す: `QooViewerApp`(2005 行) |
| qooViewer/App/MenuBar/FileMenuCommands.swift | openNewTab | 移す: `QooViewerApp`(2038 行) |
| qooViewer/App/MenuBar/FileMenuCommands.swift | exportFromMenu | 移す: `QooViewerApp`(364 行) |
| qooViewer/App/MenuBar/FileMenuCommands.swift | clearMenuUndoTarget | 移す: `QooViewerApp`(418 行) |
| qooViewer/App/MenuBar/EditMenuCommands.swift | (ファイルの先頭) | 型の宣言 |
| qooViewer/App/MenuBar/EditMenuCommands.swift | body | 移す: `QooViewerApp.body` の 1389〜1667 行 |
| qooViewer/App/MenuBar/EditMenuCommands.swift | metadataRevealTarget | 移す: `QooViewerApp`(381 行) |
| qooViewer/App/MenuBar/EditMenuCommands.swift | dataUndoTarget | 移す: `QooViewerApp`(400 行) |
| qooViewer/App/MenuBar/EditMenuCommands.swift | isDataUndoTargetOnFileBrowser | 移す: `QooViewerApp`(408 行) |
| qooViewer/App/MenuBar/EditMenuCommands.swift | layoutMenuItems | 移す: `QooViewerApp`(2053 行) |
| qooViewer/App/MenuBar/EditMenuCommands.swift | rotationMenuItems | 移す: `QooViewerApp`(2075 行)。`PageRotationMenuItems` を使う |
| qooViewer/App/MenuBar/ViewMenuCommands.swift | (ファイルの先頭) | 型の宣言 |
| qooViewer/App/MenuBar/ViewMenuCommands.swift | body | 移す: `QooViewerApp.body` の 1155〜1335 行 |
| qooViewer/App/MenuBar/ViewMenuCommands.swift | sidePanelVisibilityButton | 移す: `QooViewerApp`(284 行) |
| qooViewer/App/MenuBar/GoMenuCommands.swift | (ファイルの先頭) | 型の宣言 |
| qooViewer/App/MenuBar/GoMenuCommands.swift | body | 移す: `QooViewerApp.body` の 1338〜1348 行 |
| qooViewer/App/MenuBar/GoMenuCommands.swift | viewerMoveMenuItems | 移す: `QooViewerApp`(294 行) |
| qooViewer/App/QooViewerApp.swift | body | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | sidePanelVisibilityButton | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | viewerMoveMenuItems | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | exportFromMenu | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | metadataRevealTarget | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | dataUndoTarget | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | isDataUndoTargetOnFileBrowser | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | clearMenuUndoTarget | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | openPickedURLInNewWindow | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | openRecentAccordingToPreference | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | openNewWindow | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | openNewTab | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | layoutMenuItems | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | rotationMenuItems | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | focusedAppState | 中身を `App/MenuBar/` へ移す |
| qooViewer/App/QooViewerApp.swift | menuBarContext | `MenuBarContext` を組む。無し(`Services/`・`Views/` の `EventMonitor`・`MenuBarMenuGate`・`DelayedProgressIndicator`・`DelayedHover` を見た。`DelayedHover` は呼ぶたびに数え直すので使えない) |
| qooViewerTests/EdgeRevealTests.swift | 新しいテスト | テスト |
| qooViewerTests/MenuBarStateTests.swift | 呼び方の書き換えと新しいテスト | テスト |
| qooViewerTests/StackNestUIRulesTests.swift | 呼び方の書き換え | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| `setRule`・端の待ち・取り消し・出す | waitsOnceThenShowsTheParts(待ち時間の違う 2 つが別々に出る。待つ間に動かしても数え直さない。登録し直すと隠した所から始まる) | CI |
| `follow`・帯の中かの判定 | leavingTheBandCancelsTheWait(帯の外・ウインドウの外なら出ない) | CI |
| `follow`(譲り合い) | theEdgeShownFirstKeepsTheOtherAway(両方向) | CI |
| `settle` | settlingShowsWithoutWaitingOnlyInsideTheBand(キーウインドウでなければ出さない) | CI |
| `hide` | hidingOneEdgeLeavesTheOther(nil は全部。変わらなければ知らせない) | CI |
| `start`・`stop` | stoppingDropsRulesAndWaits(解放されることも確かめる) | CI |
| `closeIfCursorLeft`・V4 | leavingTheWindowClosesEverythingUnlessHeld(メニュー・サイドパネルの名前の変更の間は閉じない。待ちも取り消す) | CI |
| V2・メニューを開いている間の扱い | nothingAppearsWhileAMenuIsOpen(見張りの知らせを差し込む) | CI |
| V3 | topBandFollowsTheMeasuredToolbar(位置 0 なら下端だけ。測れていれば上下とも、間では隠れる)。常に出しているツールバーを測ることは実機で見る | CI と実機(前もって声をかける) |
| V1・`updateMenu`・メニューの値を書く口・メニューの値の持ち方 | viewerValuesReachTheMenuAsOneValue(コントラスト補正を含む。複数の値が変わっても知らせは 1 回、変わらなければ 0 回) | CI |
| V1・メニューの型への値の渡し方 | 自動テスト無し: SwiftUI のメニューは起動したアプリでしか組まれない。実装の前後で、Debug 版の制御口から同じ 4 場面(コレクション・ファイルブラウザ・本の単ページ・本の見開き)のメニューの木を取り、題・並び・キー・隠しを機械で比べる | 実機(前もって声をかける。合成名の本と使い捨てボリュームを使う) |
| R5(端の動き・閉じたウインドウの解放) | 自動テスト無し: 実際のカーソルとウインドウが要る。上下左右の端・角・フルスクリーン・拡大鏡・メニューを開いたまま外へ、を操作して見る。本を開いて閉じたウインドウの `AppState` が残らないことを制御口の数で見る | 実機(前もって声をかける) |
| V6(実装の照合で見つかり、2026-12-20 に依頼者が合意) | ツールバー・プログレスバーを端で出している間に「隠す」を OFF にし、マウスを動かしてからまた ON にすると、次にマウスを動かすまで出たまま残る(OFF の間に「出ている」の値を戻していない) | ON にするとすぐ隠れる | 画面だけ | V2 と同じ | 無し(MANUAL・docs に書いていない) |
| V6 | leavingTheBandCancelsTheWait・theEdgeShownFirstKeepsTheOtherAway(規則が「帯の外」と答えたら隠れる。隠す設定が OFF のとき、ビューアの規則は「帯の外」と答える) | CI |
| V5 | 自動テスト無し: `make-plan.py --count HEAD` で数える | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | メニューの型の中で焦点の値を読まず、本体が読んで渡す | Apple の開発者フォーラムに、`Commands` の中で読んだ焦点の値が空のまま・古いままになる報告がある(thread 693580・682503・667768)。今の本体で読む形は実機で動いている。作り直しの番号も一緒に渡すので、ストアだけが変わったときも中身が組み直される |
| 根拠を求められた判断 | 上端と横の端に同時に入ったときは、ツールバー側を先に見る | 今は別々の見張りが 1 つずつ判定していて、どちらが先かはコードで決まっていない。1 つの見張りにまとめると順を決める必要がある |
| 根拠を求められた判断 | ホーム・アプリ・ヘルプのメニューは型にしない | ホームの中身は `HomeMenuItems`(`HomeMenuCommands.swift`)に出ていて、残りは値を渡す数行だけ。包む型を足すと読む場所が増える(要求 Q44) |
| 範囲外 | `QooViewerApp.swift` に同居する `AppDelegate`(およそ 760 行)と `BookClosingWindowDelegate`(およそ 290 行) | 別の責務で、メニューと端の自動表示に関わらない。大きい型の切り分けは段 6 |
| 先送り(済み) | MANUAL の直し(V1 と、V2 の 1 か所)・CHANGELOG | 2026-12-20 に依頼者の指示で直した |
| 先送り | 全体のテストの 1 回目で `StackNestUIRulesTests.quitFlushCoversJustClosedBooks` が 1 件失敗した(単独では通った) | 読み進めた位置の送信は 3 秒後に自動で始まり(部品 `StackNestProgressReporter` の `debounce`)、最初に落ちた確かめは「まだ送っていない」。全体の実行では、ページ送りが落ち着くのを待つ間に 3 秒を超えうる。この経路のコードは今回変えていない |
| 範囲外(直した) | 高さを変えた本のウインドウをフルスクリーンにして戻すと、高さが 32pt 伸びる(850 → 882) | 同じ日に `.defaultWindowPlacement` を外して直した(docs/09)。2026-12-20 の実機確認で見つけた。変更前のアプリでも同じ操作で同じ値。大きさは制御口の `resizeWindow` で変えた。手で変えたときも起きるかは見ていない |
| 根拠を求められた判断 | 実機確認の結果(2026-12-20、合成名の本、シークレットウインドウ) | 5 場面のメニュー(題・並び・キー・淡色・チェックマーク)を前後で比べ、違いは「コントラスト補正」の印 1 つ(V1)。端の出し入れは V2・V3・V6・角・ウインドウの外・メニューを開いたまま・拡大鏡・フルスクリーンとも期待どおり。V4 は自動テストだけ。閉じた後、閉じた窓の `AppState`・ビューア・読み込み役は残らない |

## 引き継ぎ

- コードと同じ回に直す文書: docs/03 の 92・100〜118・216 行、docs/09 の 297〜312・660〜690 行、`.claude/rules/windows-menus-appearance.md`、構成図の段 5 の「見え方の変化: 無い」(V1〜V4 を書く)。
- 消す関数・値の名前を挙げているコメント(`ViewerView` 1527 行、`AppState` 663 行、`AppPreferences` 658 行、`AppearanceSettings` 143・160 行、`WindowMouseExitAccessor` など)を同じ回に直す(要求 Q30)。
- `AppState.init` の `recordsOnFileBrowserScreen` は、保留した後の `menu` を読む(`liveMenu` ではない)。
