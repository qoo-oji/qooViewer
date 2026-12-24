# 段 2: 本を開く

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 本を開く前の確かめを 1 つにする。材料は `ItemStatus.Material`、答えは `ItemStatus`、期限切れは nil。`CollectionItemOpenProbe`・`CollectionItemOpenTracker`・`SmartBookOpenProbe`・`BookSequence.Probe`・`StoredBookLocator` の `Material`・`Outcome`・`resolve`・`resolveNow`・`resolveAll`・`RecentFilesStore.probeForOpening` の確かめの部分を、`StoredBookLocator.check` へ吸収する |
| 2 | 「待つ印を出す → 確かめる → 待った後に機能の ON/OFF・中止・後の依頼を見る」の流れを 1 つの関数にする。本のウインドウの待つ入口(コレクション・サイドパネルのツリー・スマートライブラリ・履歴・「本として開く」・「新規ウインドウで開く…」)が使う |
| 3 | 開けなかった理由の型・写し方・文を 1 つにする(`BookOpenFailure`)。今言い分けている理由は減らさない。履歴の行を取り除く場合(ゴミ箱・無い・場所を読めない)と残す場合(ボリュームが無い・応答しない)は変えない |
| 4 | ウインドウを作る手順を `BookWindowOpener` の 1 本にする(`QooViewerApp` の `openInNewWindow`・`openNewWindow`・`openNewTab` の写しを消す)。主ウインドウの代わりに開くときの枠の復元と追従も移す |
| 5 | 開く先の選び方(今の本を置き換える・新しいタブ・新しいウインドウ)を 1 つの関数にする。履歴(`openFromHistory`)と Finder からの「開く」(`openInPrimaryWindow`)が使う |
| 6 | `AppState` の「本を開く」(読み込み・次の本/前の本・開く意図・待つ印・シークレットへの回し・アクセスのスコープ)を、ウインドウごとの新しい型 `BookOpening` へ移す。`AppState` は窓の状態だけを持つ。中身は移すだけで変えない |
| 7 | 呼び出し元が「本を開く」だけの部品は、その中へ戻す(Q44): `BookOpenPanel`・`OpenFailureNotice`。今も呼び出し元が無い `QooViewerApp.openURLPreferringFocusedWindow` は消す |
| 8 | 変えない: 確かめの期限(45 秒、次の本は 1 冊 5 秒)・共有へ繋ぎに行くかどうか・「後から頼んだ方が勝つ」・頼んだ窓が閉じても新しいタブ・ウインドウへの頼みは捨てないこと・シークレットフォルダの決まり・Finder から分かれて届いた回のまとめ直し・StackNest からの続けて開く動き |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コレクションの本・サイドパネルのライブラリの行を開く(Finder に表示・ファイルブラウザに表示・新規タブ等を含む)とき、確かめが 0.25 秒を超えると、表紙・行に小さな回転表示が出る。取りやめる手段は無い | 0.4 秒を超えると、ウインドウに読み込み中の札(「本を開いています…」「本を探しています…」)が出て、「キャンセル」で取りやめられる。スマートライブラリ・履歴と同じ。札が出ている間、その後ろの一覧は押せない(今は押せる。サイドパネルは今と同じく押せる) | 画面 | ホームのコレクションの中(右クリック・ダブルクリック・ホームメニューの「Finder に表示」「ファイルブラウザに表示」)、サイドパネルのライブラリ | MANUAL.md 137・165、docs/14-library-collections.md 1757〜1759、docs/04-book-loading.md 99 |
| 2 | コレクション・サイドパネルのライブラリで、確かめを待つ間に続けて別の本を「新規タブで開く」「新規ウインドウで開く」「Finder に表示」などとすると、先に頼んだ方は黙って捨てられる | 両方とも行う(コレクションの中では札が出る前の 0.4 秒の間に続けて頼んだとき。サイドパネルではいつでも)。スマートライブラリ・履歴・編集ウインドウと同じ。このウインドウの本を置き換える「開く」同士は、今と同じく後から頼んだ方だけが開く | 画面 | ホームのコレクションの中、サイドパネルのライブラリ | docs/04-book-loading.md 62〜66・73、MANUAL.md 165 |
| 3 | 本が見つからないとき、サイドパネルのライブラリ・メタデータの編集・ブックマーク・レイアウトの編集では「見つかりません」とだけ言う(ドライブを外しているだけでも、ゴミ箱の中でも同じ)。待っても返事が無いときだけ「応答しません」と言う | 理由を言う: ボリュームが見つからない・ゴミ箱の中・場所を読めない・応答しない・見つからない。出し方(画面の下の知らせ・アラート)は今のまま | 画面 | サイドパネルのライブラリ、メタデータの編集、ブックマーク・レイアウトの編集(左の一覧・右のページ) | docs/04-book-loading.md 110、MANUAL.md 769 |
| 4 | 「新規ウインドウで開く…」で選んだものを調べる間、何も出ない | 手前の本のウインドウに読み込み中の札が出て、「キャンセル」で取りやめられる(本のウインドウが 1 枚も無ければ何も出ない)。ファイルブラウザの「本として新規タブで開く」と同じ | 画面 | ファイルメニューの「新規ウインドウで開く…」、本のウインドウが手前に無いときの「開く…」 | MANUAL.md 137・2046、docs/04-book-loading.md 20 |
| 5 | 同じ場面を、画面によって別の理由で言う。コレクション・スマートライブラリは、ゴミ箱の中の本を「元の項目が見つからない」、応答しない場所の本を「場所を読めない」と言う。履歴は、場所を読めない本を「見つかりません」と言う | どの画面も表 2-3 の 5 つの理由で言う。ゴミ箱の中なら「ゴミ箱の中にあるため開けません」、応答しないなら「応答しません」、読めないなら「場所を読めないため開けません」。「コレクションから削除」のボタンと、履歴の行が消える・残る場合は今のまま | 画面 | コレクションの中・スマートライブラリの「開けません」のダイアログ、履歴の知らせ | docs/14-library-collections.md 1757〜1764、docs/04-book-loading.md 110、MANUAL.md 923 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| materials | `StoredBookLocator.materials(forBookIDs: [String], records: ItemRecords) async -> [ItemStatus.Material]`(1 冊は `material(forBookID:records:)`) | 既存の口。返す型を既存の `ItemStatus.Material` へ替える。吸収する: `CollectionItemOpenProbe.Material.withAnchors`(CollectionItemOpening.swift)・`AppState.sequenceProbe`・`CollectionDetailView.copy` の材料作り |
| check | `StoredBookLocator.check(_ materials: [ItemStatus.Material], purpose: BookmarkPurpose, within: Duration?, after: (@Sendable () async -> Void)?) async -> [ItemStatus]?`(答えが nil なのは期限切れ。within が nil なら期限なし) | 移す: `SmartBookOpenProbe.check`(期限・先に待つもの・何冊か)。中身は既存の `FileSystem.withDeadline`・`FileSystem.run`・`ItemStatus.judge` を呼ぶだけ。`CollectionItemOpenProbe.resolve`・`StoredBookLocator.resolve`・`resolveAll`(期限なし)・`RecentFilesStore.probeForOpening` の確かめ・`nextReachable` の 1 冊の確かめを吸収する。既に `FileSystem` の中にいる書き出しの 2 か所(`resolveNow`)は `ItemStatus.judge(…).usableURL` を直に呼ぶ。`.userOpen` で見つからないときだけ理由を裏の解決で割り出し直すのは `CollectionItemOpenProbe.resolve` のまま |
| BookOpenFailure | `enum BookOpenFailure`(`volumeNotConnected`・`inTrash`・`missing`・`unreadable`・`timedOut`)。`init?(_ status: ItemStatus?)`(開けるなら nil。`.inTrash`→ゴミ箱、`.absent`→無い、`.volumeNotConnected`→ボリューム、`.notResponding` と期限切れ→応答しない、`.noPermission`・`.undetermined`→読めない)、`message(name:locale:)`、`dialogTitle(name:locale:)`(無いときだけダイアログの文、ほかは message と同じ)、`removesEntry`、`show(_:locale:toast:)` | 移す: `RecentFilesStore.OpenFailure` と `message`、`BookNotFoundText.title`(CrossFeatureActions.swift)、`OpenFailureNotice.show`。`unreadable` は `BookNotFoundText.Reason` にある |
| waitToOpen | `static BookOpening.waitToOpen<T>(in opening: BookOpening?, _ purpose: Wait.Purpose, intent: Intent?, isEnabled: () -> Bool, _ check: () async -> T) async -> T?`(nil はもう要らない。`opening` が nil ―― 窓が 1 枚も無い ―― なら札は無く、確かめだけ行う。窓が閉じたら、置き換えるものだけ捨てる) | 名前を変えて広げる: `AppState.waitingToOpen`(残さない。呼ぶ 2 か所 ―― 起動時に前回の本を開く・StackNest の開き直し ―― も移す)。同じ流れを書いていた `SmartLibraryContent.withResolvedURL`・`withResolvedURLs`・`RecentFilesStore.resolveForOpening(_:reportingTo:)`・`SidePanelView.resolve`・`FileBrowserActions.openAsBook` が使う。`beginOpenWait`・`endOpenWait` は「本を開く」の中と、ホームへのドロップ(コレクションへ足す)だけが呼ぶ |
| BookOpening | `@MainActor final class BookOpening: ObservableObject`。ウインドウごとに 1 つ、`AppState.opening` が持つ。`open(request:…)`・`open(urls:)`・`openSibling`・`cancelOpen`・`closeBook` ほか | 移す: `AppState`(ViewModels/AppState.swift の 1078〜2365 行・2526〜2695 行の、表 5 の一覧) |
| open | `BookWindowOpener.open(_ request, to:, from:, …, actsAsPrimaryWindow: Bool = false, onOpened:)` | 既存の口に `actsAsPrimaryWindow` を足す。移す: `QooViewerApp.openInNewWindow`(2177〜2402 行)の主ウインドウの代わりの枠(シークレットへ回すときも同じ枠を渡す)。`AppDelegate` の橋(`openInNewWindowOrTab`)もこれを呼ぶ |
| openHome | `BookWindowOpener.openHome(to: BookOpenDestination, from: AppState?, openWindow: OpenWindowAction)` | 移す: `QooViewerApp.openNewWindow`・`openNewTab`。手順は既存の `presentNewWindow`。Dock のメニューの橋(`AppDelegate.openNewWindowFromDock`)もこれを呼ぶ |
| openFollowing | `BookWindowOpener.openFollowing(_ behavior: FinderOpenBehavior, _ request, in: AppState, intent:, openNew: (BookOpenDestination) -> Void) -> Bool`(この窓で開いたら true)と `destination(following:hasOpenBook:) -> BookOpenDestination?`(nil は置き換える)。`AppDelegate` は openWindow を持てないので、新しい窓を開く手だけ渡す | 移す: `AppState.openFromHistory`・`historyOpenDestination`・`historyOpenReplacesCurrentBook`(AppState+HistoryOpen.swift)、`AppDelegate.openInPrimaryWindow` の選び方。しまってある窓を戻すのは `openInPrimaryWindow` に残す |
| openPrepared | `BookWindowOpener.openPrepared(_ urls: [URL], to:, from: AppState?, …)` | 移す: `QooViewerApp.openPickedURLInNewWindow` と `FileBrowserActions.openAsBook` の後半。下調べは既存の `ExternalOpenPreparation.prepareForNewWindow` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A 待つ間の表示(本のウインドウ) | 読み込み中の札(履歴・スマートライブラリ・「本として開く」)、小さな回転表示(コレクション・サイドパネルのライブラリ)、無し(「新規ウインドウで開く…」)。数は変わる画面 | 読み込み中の札・小さな回転表示 | 3・4 | 読み込み中の札 | 1・4 |
| B 待つ間の次の頼み(本を置き換えないもの) | 両方行う(履歴・スマートライブラリ・編集ウインドウ 2 つ)、先を捨てる(コレクション・サイドパネルのライブラリ) | 両方行う・先を捨てる | 2・4 | 両方行う | 2 |
| C 見つからない理由 | 履歴の 4 つ(ボリューム・ゴミ箱・無い・応答しない)、コレクション・スマートライブラリの 3 つ(ボリューム・読めない・無い)、言わない(3 か所)。数は、今言い分けている理由が言えなくなる画面の数 | 5 つ(両方を合わせる)・履歴の 4 つ・コレクションの 3 つ | 0・2・1 | 5 つ(両方を合わせる) | 3・5 |
| D 窓を作る手順 | `BookWindowOpener.presentNewWindow`、`QooViewerApp` の 3 つの写し | BookWindowOpener の 1 本・QooViewerApp の 1 本 | 0・0 | BookWindowOpener の 1 本 | 無し |
| E 置き換える・タブ・窓の選び方 | `openFromHistory`、`openInPrimaryWindow` | BookWindowOpener の 1 関数・BookOpening の 1 関数 | 0・0 | BookWindowOpener の 1 関数 | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/ViewModels/BookOpening.swift | pendingInitialPage | 移す: `AppState.pendingInitialPage`(AppState.swift 296 行) |
| qooViewer/ViewModels/BookOpening.swift | PendingInitialPage | 移す: `AppState.PendingInitialPage`(AppState.swift 298 行) |
| qooViewer/ViewModels/BookOpening.swift | pendingInitialEdge | 移す: `AppState.pendingInitialEdge`(AppState.swift 310 行) |
| qooViewer/ViewModels/BookOpening.swift | pendingStartsSlideshow | 移す: `AppState.pendingStartsSlideshow`(AppState.swift 317 行) |
| qooViewer/ViewModels/BookOpening.swift | clearPendingInitialPage | 移す: `AppState.clearPendingInitialPage`(AppState.swift 321 行) |
| qooViewer/ViewModels/BookOpening.swift | bookSequence | 移す: `AppState.bookSequence`(AppState.swift 340 行) |
| qooViewer/ViewModels/BookOpening.swift | openTask | 移す: `AppState.openTask`(AppState.swift 1083 行) |
| qooViewer/ViewModels/BookOpening.swift | loadingProgress | 移す: `AppState.loadingProgress`(AppState.swift 1091 行) |
| qooViewer/ViewModels/BookOpening.swift | openToken | 移す: `AppState.openToken`(AppState.swift 1097 行) |
| qooViewer/ViewModels/BookOpening.swift | loadRestorePoint | 移す: `AppState.loadRestorePoint`(AppState.swift 1100 行) |
| qooViewer/ViewModels/BookOpening.swift | initialOpenToken | 移す: `AppState.initialOpenToken`(AppState.swift 1103 行) |
| qooViewer/ViewModels/BookOpening.swift | securityScopedBookURLs | 移す: `AppState.securityScopedBookURLs`(AppState.swift 1123 行) |
| qooViewer/ViewModels/BookOpening.swift | ownedTemporaryCopies | 移す: `AppState.ownedTemporaryCopies`(AppState.swift 1136 行) |
| qooViewer/ViewModels/BookOpening.swift | openingTemporaryCopies | 移す: `AppState.openingTemporaryCopies`(AppState.swift 1138 行) |
| qooViewer/ViewModels/BookOpening.swift | temporaryCopies | 移す: `AppState.temporaryCopies`(AppState.swift 1140 行) |
| qooViewer/ViewModels/BookOpening.swift | adoptTemporaryCopies | 移す: `AppState.adoptTemporaryCopies`(AppState.swift 1158 行) |
| qooViewer/ViewModels/BookOpening.swift | releaseUnusedTemporaryCopies | 移す: `AppState.releaseUnusedTemporaryCopies`(AppState.swift 1168 行) |
| qooViewer/ViewModels/BookOpening.swift | temporaryCopyPathsForTesting | 移す: `AppState.temporaryCopyPathsForTesting`(AppState.swift 1182 行) |
| qooViewer/ViewModels/BookOpening.swift | openWithPanel | 移す: `AppState.openWithPanel`(AppState.swift 1185 行) |
| qooViewer/ViewModels/BookOpening.swift | open | 移す: `AppState.open`(AppState.swift 1197 行) |
| qooViewer/ViewModels/BookOpening.swift | skippedNotice | 移す: `AppState.skippedNotice`(AppState.swift 1274 行) |
| qooViewer/ViewModels/BookOpening.swift | cancelOpen | 移す: `AppState.cancelOpen`(AppState.swift 1832 行) |
| qooViewer/ViewModels/BookOpening.swift | abandonLoad | 移す: `AppState.abandonLoad`(AppState.swift 1852 行) |
| qooViewer/ViewModels/BookOpening.swift | siblingBookOrder | 移す: `AppState.siblingBookOrder`(AppState.swift 1864 行) |
| qooViewer/ViewModels/BookOpening.swift | openSibling | 移す: `AppState.openSibling`(AppState.swift 1876 行) |
| qooViewer/ViewModels/BookOpening.swift | stepToSibling | 移す: `AppState.stepToSibling`(AppState.swift 1939 行) |
| qooViewer/ViewModels/BookOpening.swift | siblingProbeLimit | 移す: `AppState.siblingProbeLimit`(AppState.swift 1999 行) |
| qooViewer/ViewModels/BookOpening.swift | SiblingProbeKey | 移す: `AppState.SiblingProbeKey`(AppState.swift 2000 行) |
| qooViewer/ViewModels/BookOpening.swift | siblingProbeKey | 移す: `AppState.siblingProbeKey`(AppState.swift 2005 行) |
| qooViewer/ViewModels/BookOpening.swift | BookStep | 移す: `AppState.BookStep`(AppState.swift 2008 行) |
| qooViewer/ViewModels/BookOpening.swift | SequenceSteps | 移す: `AppState.SequenceSteps`(AppState.swift 2015 行) |
| qooViewer/ViewModels/BookOpening.swift | SequenceProbeResult | 移す: `AppState.SequenceProbeResult`(AppState.swift 2020 行) |
| qooViewer/ViewModels/BookOpening.swift | nextReachable | 移す: `AppState.nextReachable`(AppState.swift 2033 行) |
| qooViewer/ViewModels/BookOpening.swift | PassedOverBook | 移す: `AppState.PassedOverBook`(AppState.swift 2060 行) |
| qooViewer/ViewModels/BookOpening.swift | passedOverBook | 移す: `AppState.passedOverBook`(AppState.swift 2066 行) |
| qooViewer/ViewModels/BookOpening.swift | openInSequence | 移す: `AppState.openInSequence`(AppState.swift 2083 行) |
| qooViewer/ViewModels/BookOpening.swift | sequenceTask | 移す: `AppState.sequenceTask`(AppState.swift 2137 行) |
| qooViewer/ViewModels/BookOpening.swift | OpenIntent | 移す: `AppState.OpenIntent`(AppState.swift 2169 行) |
| qooViewer/ViewModels/BookOpening.swift | openIntentClock | 移す: `AppState.openIntentClock`(AppState.swift 2176 行) |
| qooViewer/ViewModels/BookOpening.swift | latestOpenIntentSerial | 移す: `AppState.latestOpenIntentSerial`(AppState.swift 2178 行) |
| qooViewer/ViewModels/BookOpening.swift | openRequestCount | 移す: `AppState.openRequestCount`(AppState.swift 2180 行) |
| qooViewer/ViewModels/BookOpening.swift | windowCreatingIntentSerials | 移す: `AppState.windowCreatingIntentSerials`(AppState.swift 2188 行) |
| qooViewer/ViewModels/BookOpening.swift | windowCreatingIntentLifetime | 移す: `AppState.windowCreatingIntentLifetime`(AppState.swift 2189 行) |
| qooViewer/ViewModels/BookOpening.swift | beginOpenIntent | 移す: `AppState.beginOpenIntent`(AppState.swift 2192 行) |
| qooViewer/ViewModels/BookOpening.swift | beginOpenIntentForAnyWindow | 移す: `AppState.beginOpenIntentForAnyWindow`(AppState.swift 2200 行) |
| qooViewer/ViewModels/BookOpening.swift | noteWindowCreatingRequest | 移す: `AppState.noteWindowCreatingRequest`(AppState.swift 2207 行) |
| qooViewer/ViewModels/BookOpening.swift | noteInitialRequest | 移す: `AppState.noteInitialRequest`(AppState.swift 2216 行) |
| qooViewer/ViewModels/BookOpening.swift | openIntentWithoutClaiming | 移す: `AppState.openIntentWithoutClaiming`(AppState.swift 2228 行) |
| qooViewer/ViewModels/BookOpening.swift | isStillWanted | 移す: `AppState.isStillWanted`(AppState.swift 2233 行) |
| qooViewer/ViewModels/BookOpening.swift | OpenWait | 移す: `AppState.OpenWait`(AppState.swift 2248 行) |
| qooViewer/ViewModels/BookOpening.swift | activeOpenWaits | 移す: `AppState.activeOpenWaits`(AppState.swift 2265 行) |
| qooViewer/ViewModels/BookOpening.swift | openWaitCounter | 移す: `AppState.openWaitCounter`(AppState.swift 2266 行) |
| qooViewer/ViewModels/BookOpening.swift | openWaitsCancelledThrough | 移す: `AppState.openWaitsCancelledThrough`(AppState.swift 2269 行) |
| qooViewer/ViewModels/BookOpening.swift | isWaitingToOpen | 移す: `AppState.isWaitingToOpen`(AppState.swift 2271 行) |
| qooViewer/ViewModels/BookOpening.swift | openWaitPurpose | 移す: `AppState.openWaitPurpose`(AppState.swift 2273 行) |
| qooViewer/ViewModels/BookOpening.swift | beginOpenWait | 移す: `AppState.beginOpenWait`(AppState.swift 2280 行) |
| qooViewer/ViewModels/BookOpening.swift | endOpenWait | 移す: `AppState.endOpenWait`(AppState.swift 2289 行) |
| qooViewer/ViewModels/BookOpening.swift | isOpenWaitCancelled | 移す: `AppState.isOpenWaitCancelled`(AppState.swift 2296 行) |
| qooViewer/ViewModels/BookOpening.swift | dropSupersededOpenWaits | 移す: `AppState.dropSupersededOpenWaits`(AppState.swift 2309 行) |
| qooViewer/ViewModels/BookOpening.swift | noteOpenRequest | 移す: `AppState.noteOpenRequest`(AppState.swift 2317 行) |
| qooViewer/ViewModels/BookOpening.swift | openProbeTask | 移す: `AppState.openProbeTask`(AppState.swift 2330 行) |
| qooViewer/ViewModels/BookOpening.swift | sequenceProbeLimit | 移す: `AppState.sequenceProbeLimit`(AppState.swift 2334 行) |
| qooViewer/ViewModels/BookOpening.swift | sequenceProbe | 移す: `AppState.sequenceProbe`(AppState.swift 2337 行) |
| qooViewer/ViewModels/BookOpening.swift | closeBook | 移す: `AppState.closeBook`(AppState.swift 2344 行) |
| qooViewer/ViewModels/BookOpening.swift | privateRedirect | 移す: `AppState.privateRedirect`(AppState.swift 2530 行) |
| qooViewer/ViewModels/BookOpening.swift | PrivateRedirect | 移す: `AppState.PrivateRedirect`(AppState.swift 2532 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivateTargetState | 移す: `AppState.passThroughPrivateTargetState`(AppState.swift 2548 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivateURL | 移す: `AppState.passThroughPrivateURL`(AppState.swift 2549 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivateIntent | 移す: `AppState.passThroughPrivateIntent`(AppState.swift 2552 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivatePendingSince | 移す: `AppState.passThroughPrivatePendingSince`(AppState.swift 2555 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivatePendingRequest | 移す: `AppState.passThroughPrivatePendingRequest`(AppState.swift 2556 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPendingLimit | 移す: `AppState.passThroughPendingLimit`(AppState.swift 2559 行) |
| qooViewer/ViewModels/BookOpening.swift | notePassThroughPrivateTarget | 移す: `AppState.notePassThroughPrivateTarget`(AppState.swift 2562 行) |
| qooViewer/ViewModels/BookOpening.swift | notePassThroughPrivateTargetPending | 移す: `AppState.notePassThroughPrivateTargetPending`(AppState.swift 2570 行) |
| qooViewer/ViewModels/BookOpening.swift | deferPassThroughWhileTargetIsPending | 移す: `AppState.deferPassThroughWhileTargetIsPending`(AppState.swift 2579 行) |
| qooViewer/ViewModels/BookOpening.swift | takeExpiredPassThroughPending | 移す: `AppState.takeExpiredPassThroughPending`(AppState.swift 2593 行) |
| qooViewer/ViewModels/BookOpening.swift | takePassThroughPending | 移す: `AppState.takePassThroughPending`(AppState.swift 2600 行) |
| qooViewer/ViewModels/BookOpening.swift | passThroughPrivateTarget | 移す: `AppState.passThroughPrivateTarget`(AppState.swift 2612 行) |
| qooViewer/ViewModels/BookOpening.swift | StateBeforeOpen | 移す: `AppState.StateBeforeOpen`(AppState.swift 2623 行) |
| qooViewer/ViewModels/BookOpening.swift | restoreState | 移す: `AppState.restoreState`(AppState.swift 2632 行) |
| qooViewer/ViewModels/BookOpening.swift | adoptCandidateScope | 移す: `AppState.adoptCandidateScope`(AppState.swift 2645 行) |
| qooViewer/ViewModels/BookOpening.swift | releaseScopes | 移す: `AppState.releaseScopes`(AppState.swift 2656 行) |
| qooViewer/ViewModels/BookOpening.swift | beginAccess | 移す: `AppState.beginAccess`(AppState.swift 2665 行) |
| qooViewer/ViewModels/BookOpening.swift | redirectShelfBookIfNeeded | 移す: `AppState.redirectShelfBookIfNeeded`(AppState.swift 2674 行) |
| qooViewer/ViewModels/BookOpening.swift | BookOpening | 表 3 の BookOpening(状態の入れ物。働きはすべて移したもの) |
| qooViewer/ViewModels/BookOpening.swift | init | `AppState` を弱く持つだけ |
| qooViewer/ViewModels/BookOpening.swift | waitToOpen | 表 3 の waitToOpen |
| qooViewer/ViewModels/BookOpening.swift | panel | 移す: `BookOpenPanel.make` |
| qooViewer/ViewModels/AppState.swift | opening | `BookOpening` を持つ。変わったことは既存の形(objectWillChange)で `AppState` の購読者へ渡す |
| qooViewer/ViewModels/AppState.swift | (ファイルの先頭) | 上の行を移した跡(消す) |
| qooViewer/ViewModels/AppState+HistoryOpen.swift | (ファイルの先頭) | 消す(openFollowing へ) |
| qooViewer/ViewModels/AppState+StackNestReopen.swift | reloadIfStackNestReferenceChanged | 呼び先が `opening` になるだけ |
| qooViewer/ViewModels/BookOpenFailure.swift | BookOpenFailure | 表 3 の BookOpenFailure |
| qooViewer/ViewModels/BookOpenFailure.swift | init | 移す: `RecentFilesStore.probeForOpening`・`SmartBookOpenProbe.presence`・`BookLocationResolver.location` の理由の写し方(3 つ) |
| qooViewer/ViewModels/BookOpenFailure.swift | message | 移す: `RecentFilesStore.OpenFailure.message` |
| qooViewer/ViewModels/BookOpenFailure.swift | removesEntry | 移す: `RecentFilesStore.OpenFailure.removesEntry` |
| qooViewer/ViewModels/BookOpenFailure.swift | dialogTitle | 移す: `BookNotFoundText.title` |
| qooViewer/ViewModels/BookOpenFailure.swift | show | 移す: `OpenFailureNotice.show` |
| qooViewer/Services/StoredBookLocator.swift | check | 表 3 の check |
| qooViewer/Services/StoredBookLocator.swift | Material | 消す(`ItemStatus.Material` へ) |
| qooViewer/Services/StoredBookLocator.swift | resolve | 消す(check へ。呼ぶ側は `usableURL` を読む) |
| qooViewer/Models/BookSequence.swift | Probe | 消す(`ItemStatus.Material` と check へ) |
| qooViewer/Services/BookOpenPanel.swift | (ファイルの先頭) | 消す(BookOpening の中へ) |
| qooViewer/Services/OpenFailureNotice.swift | (ファイルの先頭) | 消す(BookOpenFailure の中へ) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | (ファイルの先頭) | 消す(check・waitToOpen へ) |
| qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift | (ファイルの先頭) | 消す(check へ) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | BookNotFoundText | 消す(BookOpenFailure.dialogTitle へ) |
| qooViewer/Services/BookWindowOpener.swift | openHome | 表 3 の openHome |
| qooViewer/Services/BookWindowOpener.swift | openFollowing | 表 3 の openFollowing |
| qooViewer/Services/BookWindowOpener.swift | openPrepared | 表 3 の openPrepared |
| qooViewer/Services/BookWindowOpener.swift | presentNewWindow | 既存。値の無いホームと、主ウインドウの代わりの枠を受ける |
| qooViewer/Services/BookWindowOpener.swift | adoptAsPrimaryWindow | 移す: `QooViewerApp.openInNewWindow` の主ウインドウの役割の引き継ぎ |
| qooViewer/Services/BookWindowOpener.swift | PrimaryWindowFrameKeeper | 移す: `QooViewerApp.swift` の同じ型 |
| qooViewer/App/QooViewerApp.swift | openInNewWindow | 消す(BookWindowOpener.open へ) |
| qooViewer/App/QooViewerApp.swift | openNewWindow | 消す(openHome へ) |
| qooViewer/App/QooViewerApp.swift | openNewTab | 消す(openHome へ) |
| qooViewer/App/QooViewerApp.swift | openPickedURLInNewWindow | openPrepared を呼ぶ |
| qooViewer/App/QooViewerApp.swift | openURLPreferringFocusedWindow | 消す(呼び出し元が無い) |
| qooViewer/App/QooViewerApp.swift | openInPrimaryWindow | openFollowing を呼ぶ |
| qooViewerTests/BookOpeningCheckTests.swift | (新しいテスト)check・waitToOpen・BookOpenFailure | テスト |
| qooViewerTests/AppStateOpenTests.swift | 呼び先を `opening` へ(期待値は変えない) | テスト |
| qooViewerTests/SmartLibraryTests.swift | SmartBookOpenProbe の 2 つのテストを check へ(期待値は同じ場面のまま) | テスト |
| qooViewerTests/BookLocationTests.swift | StoredBookLocator.resolve のテストを check へ | テスト |
| qooViewerTests/RecentFilesAndAccessTests.swift | 理由の型の名前だけ | テスト |
| qooViewerTests/BookExportViewModelTests.swift | 材料の型の名前だけ | テスト |
| qooViewerTests/DivergentDuplicatesTests.swift | OpenFailureNotice を BookOpenFailure.show へ | テスト |
| qooViewerTests/Support/FileAccessOnTestThread.swift | 消した型の包みを消す | テスト |
| qooViewer/ViewModels/BookOpening.swift | deinit | 移す: `AppState.deinit` のスコープと一時コピーの後始末 |
| qooViewer/ViewModels/AppState.swift | deinit | 上の行を移した跡 |
| qooViewer/ViewModels/AppState.swift | openDroppedFiles | 呼び先が `opening` になるだけ |
| qooViewer/ViewModels/AppState.swift | openAllImagesInCurrentFolder | 呼び先が `opening` になるだけ |
| qooViewer/ViewModels/AppState.swift | reloadSiblingBooks | 呼び先が `opening` になるだけ |
| qooViewer/ViewModels/AppState.swift | reopenLastBook | 呼び先が `opening` になるだけ |
| qooViewer/Services/BookWindowOpener.swift | destination | 移す: `AppState.historyOpenDestination` |
| qooViewer/App/QooViewerApp.swift | openRecentAccordingToPreference | openFollowing を呼ぶ |
| qooViewer/App/QooViewerApp.swift | body | `AppDelegate` の 2 つの橋の中身が `BookWindowOpener.open`・`openHome` を呼ぶ |
| qooViewer/App/QooViewerApp.swift | openInNewWindowOrTab | 橋の引数を `BookOpenDestination` と `AppState` に |
| qooViewer/App/QooViewerApp.swift | openStackNestReferenceInNewTab | 橋の引数だけ。動きは同じ |
| qooViewer/App/QooViewerApp.swift | performExternalOpen | 橋の引数だけ。動きは同じ |
| qooViewer/Services/StoredBookLocator.swift | Outcome | 消す(`ItemStatus` へ) |
| qooViewer/Services/StoredBookLocator.swift | resolveNow | 消す(`ItemStatus.judge` を直に呼ぶ) |
| qooViewer/Services/StoredBookLocator.swift | resolveAll | 消す(check へ) |
| qooViewer/Services/StoredBookLocator.swift | limit | 移す: `CollectionItemOpenProbe.limit` |
| qooViewer/Views/BookmarkListView.swift | EditorBookOpenFailure | 理由を `BookOpenFailure` で持つ |
| qooViewer/Views/BookmarkListView.swift | locate | check を呼ぶ |
| qooViewer/Views/BookmarkListView.swift | editorBookOpenFailureAlert | 文は `BookOpenFailure.message` |
| qooViewer/Views/Welcome/CollectionDetailView.swift | MissingBook | 理由を `BookOpenFailure` で持つ |
| qooViewer/Views/Welcome/CollectionDetailView.swift | missingBookTitle | `BookOpenFailure.dialogTitle` を呼ぶ |
| qooViewer/Views/Welcome/CollectionDetailView.swift | openTracker | 消す(waitToOpen へ) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | openTracker | 消す(waitToOpen へ) |
| qooViewer/Views/Welcome/WelcomeView.swift | beginOpenWait を呼ぶ所 | 呼び先が `opening` になるだけ |
| qooViewerTests/PendingBookOpensTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/StackNestOpeningTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/SecretFolderTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/PortDrivenFlowTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/FixtureBookTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/SheetAndFeedbackPortTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/FeatureTogglePersistenceTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/ExternalMoveTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/LaunchCoordinatorTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/LibraryFeatureToggleTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/BookWindowTabPlacementTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 呼び先の名前だけ(期待値は変えない) | テスト |
| qooViewer/Models/AppLanguage.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Models/BookExportPreferences.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Models/MangaBook.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Models/PageBoundaryBehavior.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/BookLoader.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/BookSourceFacts.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/FileSystem/Access.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/Identity/ItemStatus.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/ShelfFolderResolver.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Services/StackNest/StackNestText.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/AppPreferences.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/BookMetadataStore.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/BookRecordRelocator.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/BookmarkStore.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/CollectionStore.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/LayoutStore.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/ViewModels/ViewerViewModel.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewer/Views/BookLoadingOverlay.swift | (ファイルの先頭) | コメント・型の名前だけ(移した型の新しい名前) |
| qooViewerTests/BookListRowsTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/CollectionStoreTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/StackNestPageFailureTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/Fixtures.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/ItemRecordsTesting.swift | (ファイルの先頭) | テスト |
| qooViewer/App/DebugControlPort.swift | content | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/App/QooViewerApp.swift | currentSavedMainWindowFrame | 移す: `BookWindowOpener.savedMainWindowFrame` へ |
| qooViewer/App/QooViewerApp.swift | desiredFrame | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/App/QooViewerApp.swift | forwardingTarget | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/App/QooViewerApp.swift | frontmostBookWindow | 移す: `BookWindowOpener.frontmostBookAppState` へ |
| qooViewer/App/QooViewerApp.swift | init | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/App/QooViewerApp.swift | isSettling | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/App/QooViewerApp.swift | settlingTask | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/App/QooViewerApp.swift | tearDown | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/App/QooViewerApp.swift | tokens | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Models/BookSequence.swift | candidatePositions | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Models/BookSequence.swift | resolve | 消す(`StoredBookLocator.check` へ吸収した) |
| qooViewer/Services/BookOpenPanel.swift | make | 消す(`BookOpening.panel` へ移した) |
| qooViewer/Services/BookWindowOpener.swift | (ファイルの先頭) | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/BookWindowOpener.swift | desiredFrame | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/BookWindowOpener.swift | frontmostBookAppState | 移す: `QooViewerApp.frontmostBookWindow`(窓ではなく `AppState` を返す) |
| qooViewer/Services/BookWindowOpener.swift | init | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/BookWindowOpener.swift | isSettling | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/BookWindowOpener.swift | open | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/BookWindowOpener.swift | openFolder | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/BookWindowOpener.swift | revealIfHiddenUntilTabbed | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/BookWindowOpener.swift | savedMainWindowFrame | 移す: `QooViewerApp.currentSavedMainWindowFrame` |
| qooViewer/Services/BookWindowOpener.swift | settlingTask | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/BookWindowOpener.swift | tearDown | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/BookWindowOpener.swift | tokens | 移す: `PrimaryWindowFrameKeeper` の中身(`QooViewerApp.swift` から `BookWindowOpener.swift` へ) |
| qooViewer/Services/OpenFailureNotice.swift | show | 消す(`BookOpenFailure.show` へ移した) |
| qooViewer/Services/StoredBookLocator.swift | (ファイルの先頭) | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/StoredBookLocator.swift | material | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Services/StoredBookLocator.swift | materials | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/ViewModels/AppState+HistoryOpen.swift | historyOpenDestination | 消す(`BookWindowOpener.openFollowing`・`destination` へ移した) |
| qooViewer/ViewModels/AppState+HistoryOpen.swift | historyOpenReplacesCurrentBook | 消す(`BookWindowOpener.openFollowing`・`destination` へ移した) |
| qooViewer/ViewModels/AppState.swift | abandonLoad | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | activeOpenWaits | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | adoptCandidateScope | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | adoptTemporaryCopies | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | beginAccess | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | beginOpenIntent | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | beginOpenIntentForAnyWindow | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | beginOpenWait | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | cancelOpen | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | clearPendingInitialPage | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | clearSiblingBooks | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | closeBook | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | deferPassThroughWhileTargetIsPending | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | dropSupersededOpenWaits | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | endOpenWait | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | init | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | initialOpenToken | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | isOpenWaitCancelled | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | isStillWanted | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | isWaitingToOpen | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | lastBookAvailability | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | lastOpenedBook | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | latestOpenIntentSerial | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | loadRestorePoint | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | loadingProgress | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | markWindowFrameSettled | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | menuGateKey | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | noteInitialRequest | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | noteOpenRequest | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | notePassThroughPrivateTarget | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | notePassThroughPrivateTargetPending | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | noteWindowCreatingRequest | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openIntentClock | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openIntentWithoutClaiming | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openRequestCount | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openSibling | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openToken | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openWaitCounter | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openWaitPurpose | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openWaitsCancelledThrough | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openingChanges | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | openingTemporaryCopies | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | ownedTemporaryCopies | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPendingLimit | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPrivateIntent | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPrivatePendingRequest | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPrivatePendingSince | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPrivateTarget | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | passThroughPrivateURL | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | pendingInitialEdge | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | pendingInitialPage | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | privateRedirect | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | releaseScopes | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | releaseUnusedTemporaryCopies | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | restoreState | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | securityScopedBookURLs | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | sequenceProbeLimit | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | siblingBookOrder | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | siblingBooksRevision | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | siblingProbeKey | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | skippedNotice | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | stepToSibling | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | takeExpiredPassThroughPending | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | takePassThroughPending | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | temporaryCopies | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | temporaryCopyPathsForTesting | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | usesPageListCache | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | waitingToOpen | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | windowCreatingIntentLifetime | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/AppState.swift | windowCreatingIntentSerials | 移す: `BookOpening` の同じ名前へ(窓の状態だけが `AppState` に残る) |
| qooViewer/ViewModels/BookOpenFailure.swift | (ファイルの先頭) | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/ViewModels/BookOpening.swift | (ファイルの先頭) | 移す: `AppState` の同じ値 |
| qooViewer/ViewModels/BookOpening.swift | isPrivateWindow | 移す: `AppState` の同じ値 |
| qooViewer/ViewModels/BookOpening.swift | isWanted | `waitToOpen` の中の照合。使う共通部品は `isStillWanted` |
| qooViewer/ViewModels/BookOpening.swift | sequenceMaterial | 移す: `AppState.sequenceProbe` |
| qooViewer/ViewModels/BookOpening.swift | usesPageListCache | 移す: `AppState` の同じ値 |
| qooViewer/ViewModels/RecentFilesStore.swift | message | 消す(`BookOpenFailure.message` へ移した) |
| qooViewer/ViewModels/RecentFilesStore.swift | removeIfGone | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/BookmarkListView.swift | kind | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/BookmarkListView.swift | reason | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/BookmarkListView.swift | stop | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/ContentView.swift | makeViewerModel | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/ContentView.swift | perform | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/ContentView.swift | redirect | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/ContentView.swift | windowValueState | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | onOpen | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | intent | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onBrowseToFolder | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onHistoryOpenFailure | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onOpen | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onOpenFailure | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onOpenFromHistory | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | onOpenRequest | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/SidePanelView.swift | open | 履歴の行を開く。移す元は `SidePanelHistorySectionView.resolve`、使う共通部品は `RecentFilesStore.resolveForOpening`・`BookWindowOpener.destination` |
| qooViewer/Views/SidePanelView.swift | panelSections | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | presentMissingBook | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | typeSelect | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | currentToken | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | indicatorDelay | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | init | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | limit | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | location | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | withAnchors | 消す(`StoredBookLocator.check`・`BookOpening.waitToOpen` へ吸収した) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | menuNodes | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | title | 消す(`BookOpenFailure.dialogTitle` へ移した) |
| qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift | presence | 消す(`StoredBookLocator.check` へ吸収した) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | missingBook | 移した・吸収した共通部品の呼び方に替えるだけ(新しい処理は無い) |
| qooViewer/Views/BookLoadingOverlay.swift | purpose | 型の名前だけ(`BookOpening.Wait.Purpose`) |
| qooViewer/ViewModels/LaunchCoordinator.swift | openAppStates | コメントの参照先の名前だけ |
| qooViewerTests/ViewerViewModelTests.swift | (スライドショーのテスト) | コメントの参照先の名前だけ |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| materials | theMaterialCarriesTheRecordedAnchors(BookOpeningCheckTests。ブックマーク・ボリュームの UUID) | CI |
| check | theCheckAnswersEachBookAndTimesOut(BookOpeningCheckTests。在る・無い・繋がっていないボリューム・期限切れは nil) | CI |
| BookOpenFailure | everyStatusHasOneReason(BookOpeningCheckTests。7 つの答えと期限切れの写し先。履歴の行を残すのは volumeNotConnected と timedOut だけ) | CI |
| C 見つからない理由 | everyStatusHasOneReason(同上) | CI |
| 3 | everyStatusHasOneReason(同上。文は履歴と同じ) | CI |
| waitToOpen | aWaitShowsTheCardAndCanBeCancelled(BookOpeningCheckTests。札が立つ・中止で nil・機能が OFF で nil) | CI |
| A 待つ間の表示(本のウインドウ) | aWaitShowsTheCardAndCanBeCancelled(同上) | CI |
| 1 | aWaitShowsTheCardAndCanBeCancelled(同上) | CI |
| 1 | 手で確かめる(コレクション・サイドパネルの行で札が出る、キャンセルで開かない) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| 4 | aWaitShowsTheCardAndCanBeCancelled(同上) | CI |
| 4 | 手で確かめる(同じ openPrepared を通るファイルブラウザの「本として新規タブで開く」で札を見る。ファイル選択のパネルは自動操作しない) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| B 待つ間の次の頼み(本を置き換えないもの) | twoNewTabRequestsBothSurvive(BookOpeningCheckTests。置き換える同士は後だけ) | CI |
| 2 | twoNewTabRequestsBothSurvive(同上) | CI |
| BookOpening | 既存の AppStateOpenTests・HomeInteractionTests・SecretFolderTests(期待値を変えずに通る) | CI |
| openFollowing | historyOpenDestinationFollowsThePreferenceOnlyWithAnOpenBook(AppStateOpenTests。既存の期待値のまま)・openFollowingUsesThisWindowOrHandsOver(口そのもの) | CI |
| E 置き換える・タブ・窓の選び方 | historyOpenDestinationFollowsThePreferenceOnlyWithAnOpenBook(同上) | CI |
| openPrepared | 手で確かめる(ファイルブラウザの「本として新規タブで開く」。本でないフォルダは断る) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| open | 手で確かめる(新規タブ・ウインドウ・シークレット・Finder から(起動中・未起動)・主ウインドウの枠の復元) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| openHome | 手で確かめる(Cmd+N・シークレット・Cmd+T、窓が 1 枚も無いとき) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| D 窓を作る手順 | 手で確かめる(上の 2 行) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| waitToOpen | aNewTabRequestSurvivesItsWindowClosing(BookOpeningCheckTests。窓が無い・閉じたとき。置き換えるものは捨てる) | CI |
| 5 | everyStatusHasOneReason(同上) | CI |
| 3 | 手で確かめる(3 か所でボリュームを外した本・使い捨てボリュームのゴミ箱の本を開く) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| 5 | 手で確かめる(コレクション・スマートライブラリ・履歴で、同じ 2 冊) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| open | 手で確かめる(Finder からの「開く」の 3 つの設定、しまってある窓、「最近使った項目を開く」で窓が在る・無い) | 実機(窓・タブの生成と配置は CI で作れない。使い捨てボリュームの合成名の本と Debug の制御口で。始める前に声をかける) |
| 5 | aSmartBookInTheTrashIsNotOpened(SmartLibraryTests。旧 aSmartBookInTheTrashIsMissing ―― ゴミ箱の本は「ゴミ箱にある」と言う) | CI |
| 5 | resolvingForOpeningReportsWhyItFailed(RecentFilesAndAccessTests。知らせの受け口が窓の `viewerNotice` に変わっただけ) | CI |
| waitToOpen | aDroppedResolutionKeepsTheRowOfAMissingBook(RecentFilesAndAccessTests。捨てる条件を、渡した閉包ではなく本物の開く意図で作る) | CI |
| 5 | aDroppedResolutionKeepsTheRowOfAMissingBook(同上。知らせずに行を取り除かない) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 構成図は段 2 の見え方の変化を「無い」としたが、表 2 に 5 つ出した | 5 通りの流れを 1 つにすると、表示(0.25 秒の回転表示と 0.4 秒の札)・次の頼み・理由のどれかを揃えるしかない。回転表示は 2026-09-27、札は 2026-10-06 に後からできた(.claude/plans/responsiveness-audit-2026-10-06.md の R2)。「新しいタブで開く」を別の「開く」で取り消さないのは既存の決まり(docs/04-book-loading.md 62〜66) |
| 根拠を求められた判断 | 型を 1 つではなく、`BookOpening`(ウインドウごと)と `BookWindowOpener`(アプリ全体で窓を作る)の 2 つにする | 開く意図・待つ印・スコープは窓ごとの状態で、窓を作る側は窓が無くても動く(Finder・編集ウインドウ)。`BookWindowOpener` は既に 17 か所から呼ばれている(構成図 2 節) |
| 根拠を求められた判断 | `StoredBookLocator` は消さずに土台にする(構成図 2 節では消す) | 開く以外でも使う: BookExportViewModel・BookLayoutEditorViewModel・ShelfCoverImportViewModel・MetadataEditorView |
| 根拠を求められた判断 | `BookLocation` は残す | コレクションの表示と掃除の型で、「無いと言い切れる」(`missing`)だけを掃除の候補にする。開く前の確かめは `ItemStatus` を直に読む |
| 根拠を求められた判断 | 編集ウインドウ 2 つの待つ表示(`PendingBookOpens`)は残す | 本のウインドウではないので、読み込み中の札を出す場所が無い |
| 見送り | 履歴は共有へ繋ぎに行かない(コレクション・編集ウインドウは繋ぎに行く)のを揃えない | `RecentFilesStore.probeForOpening` は裏の解決で、繋がっていなければすぐ「ボリュームが見つかりません」と言う。揃えると macOS の接続のダイアログが新しく出る |
| 見送り | 画像フォルダか・リンクの先を調べるだけの待ち(ファイルブラウザの `openFolder`・`openLink`・`openTreeRow`、サイドパネルの `moveAndShowImages`)には札を出さない | 調べた結果がフォルダの移動で終わることがあり、「開いています」が当たらない。開く意図の照合は今のまま |
| 範囲外 | Finder から分かれて届いた回のまとめ直しと、起動の透明なウインドウ(`AppDelegate`)は動かさない | Apple Event と起動の決まりで、開く先を決めた後は `BookWindowOpener` を呼ぶだけになる |
| 範囲外 | `AppState` のメニューへの橋渡しの値・同じフォルダの本の一覧(`siblingBooks`)・直前の本 | 構成図の段 5(メニュー)。直前の本はホームのボタンの状態 |
| 見送り | ブックマーク・レイアウトの編集の「手前の窓で開く・無ければ新しい窓」(`openBook(bookID:)` と `openBookAndJump`)は 1 つにしない | ページへ飛ぶ方は、開く前に相手の窓を見て飛び先の候補(`JumpCandidates`)を決めるので、間に割り込む口が要る。使うのも BookmarkListView.swift の中だけ |
| 根拠を求められた判断 | `openHome` は呼び出し元が QooViewerApp.swift だけでも `BookWindowOpener` に置く | 窓を作る手順(`presentNewWindow`)を 1 か所に保つため。離すと手順の写しがまた要る |
| 根拠を求められた判断 | `BookWindowOpener`(窓を作る手順)は CI のテストを持たず、実機で確かめる | 今も同じ。窓の生成は SwiftUI の openWindow が要る |

## 引き継ぎ

- docs/03・04・06・09・14、MANUAL.md 137・165・769・923・2046、.claude/rules/ui-and-privacy-conventions.md・windows-menus-appearance.md・opening-books-and-home-transfer.md の、移した型の名前と表 2 の 4 行は実装と一緒に直す(MANUAL.md は依頼者の指示の後)
- 順: 確かめと理由(表 1 の 1〜3)→ 窓を作る手順と開く先(4・5)→ `BookOpening` への移動(6・7)。1 つの段の中で続けて行い、移動だけの差分と振る舞いの変わる差分を分けて見られるようにする
