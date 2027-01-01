# SwiftUI・AppKit・Swift の実測

`.claude/skills/platform-facts/references/swiftui-appkit.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

## 目次
- swiftui-focusstate-new-field-next-pass
- swiftui-field-commit-alert-measured
- swiftui-lazy-container-retention
- swiftui-macos-list-row-update-pitfalls
- swiftui-scrollto-anchor-lazyvstack
- swiftui-ondrop-inside-inspector-scrollview
- swiftui-ongeometrychange-before-onappear
- swiftui-contextmenu-menu-disabled
- swiftui-scenebuilder-no-conditionals
- swiftui-external-event-window-creation
- appkit-hittest-skips-validate-after-swiftui-menu
- appkit-sheet-close-and-quicklook-measured
- nscollectionview-hittest-layout-pitfalls
- terminate-later-hangs-in-main-queue-job
- nonisolated-async-runs-on-caller-actor
- old-swift-self-nested-type-in-collection
- swiftui-probe-harness

## swiftui-focusstate-new-field-next-pass

2026-10-01、インスペクタの「＋」で入力欄を足した直後に `focusedField = .line(key, 新しい番号)` を入れても、焦点が入らなかった
(入力欄は増えるが、打った文字はどこにも入らない)。同じ更新の中ではその TextField がまだ画面に無いため。**次の周回で入れる**
(`DispatchQueue.main.async`、その間に欄が消えていないか確かめる)。たまたま同じ操作の中で DB からの読み直しが挟まると効いて見えるので、
1 回目の試行では再現しないことがある。単体テスト・ImageRenderer では見つからず、使い捨てボリュームでの実機検証で見つけた。

## swiftui-field-commit-alert-measured

2026-10-04、状態と画面の監査の実機測定(.claude/plans/ui-state-consistency-audit-2026-10-04.md §4)で、scratchpad の試験アプリ(`.app` に包むと前面になれる。
素の実行ファイルは System Events の frontmost にならずキーが送れない)と Debug の実物で確かめたこと。

- `TextField(value:format:)` は Return を押さなくても、**ボタンのクリックで確定してから**ボタンの動作が走る(onChange → action の順)。「確定前の値で保存」は起きない。
- `TextField.onSubmit` は **Return のときだけ**。Tab でもほかの欄のクリックでも走らない(焦点が外れたときに適用したいなら別に書く)。
- ボタン 1 つ(role なし)の `.alert` に SwiftUI は「キャンセル」を**足さない**。Esc でも閉じない(docs/09 の自動キャンセルは 2 ボタンの警告での話)。
- ウインドウがキーでなくなると、SwiftUI の欄の焦点が外れて commit される(インスペクタの欄で確認)。
- メニューバーの `Menu{}.disabled(true)`: 親は押せる見た目、中の項目は淡色(開いた状態の AX でも)。
- SwiftUI の `Slider` 以外でも、`.disabled` の NSViewRepresentable(TickMarkSlider)は AX で無効・ドラッグ不可になっていた。

実物を測る小技: 画面の左端に Dock があり x<90 は隠れる(ウインドウは x≥120 に置く)。AppleScript でウインドウの位置・大きさを変えると -10003 で断られるので
AXUIElement で `kAXPosition`/`kAXSize` を書く小さな道具を使った。Finder への AppleScript(エイリアス作成・ウインドウを閉じる)はタイムアウトしたので、
エイリアスはアプリ自身の「エイリアスを作成」、Finder の窓は AX の閉じるボタンで。

## swiftui-lazy-container-retention

SwiftUIのLazyコンテナのメモリ保持挙動(2026-08-25、AppKitブートストラップの最小再現で実測。macOS 26):

- LazyVStack/LazyVGridは、画面外へスクロールしたセルの**@State値と最後に描画したbody出力ツリー**を保持し続ける(300セル中、画面内10行に対し170〜267個が生存)
- `.onDisappear`で@Stateへnilを書いても**その場では解放されない**。書き込み自体は保存領域に効く(再訪時はnilから始まる)が、旧値はAttributeGraphのスナップショットが握っており、そのセルが**再描画されるまで**解放されない。画面外セルは親の入力(tick)を変えても再評価されない(画面付近の約90セルのみ再評価)
- @Stateを使わずbody出力にだけオブジェクトを埋めても出力ツリーごと保持される。`List`(NSTableView backed)でも約半分は残る
## 唯一確実なのはコンテナ自体への.id(epoch)による作り直し
- **唯一確実なのはコンテナ自体への`.id(epoch)`による作り直し**(アプリでは `LazyCellImageBudget` が保持量を数えて進める)。Lazyコンテナは外側のScrollViewが残るためスクロール位置は1ptもずれず、再生成されるのは画面内のセルだけ(生存170→10)。**Listだけは例外**で、作り直すとNSTableViewごと新しくなり先頭へ戻るため、直前に画像を読み込んだ行を控えておきScrollViewReader.scrollToで復元する(qooViewer BookmarkDetailPaneで実機確認済み)

## swiftui-macos-list-row-update-pitfalls

2026-09-24、カバーのページ選び(ExportCoverPickerPageRow)で実測。48 行の List をポップオーバーに出して末尾へスクロールすると:

- 行の `.task` が親の `@State` 辞書へ `@Binding` 経由で書き込んでも、**その行は描き直されない**(行の body のログが最後まで「絵なし」)。ホバーなど別の理由で描き直されたときに初めて出る。
- スクロール中、**見えたままの行の `.task` が取り消され**、`.task` はやり直されない。取り消しを見て nil を返す読み込み(PageLoader)だとスピナーのまま残る。

効いた手: 行が自分の `@State` に結果を入れる + 読み込みを `Task { … }.value` で包んで取り消しを中へ伝えない + 観測しない参照型の控えで再生成時の読み直しを省く。

確かめ方: テストホストで NSPopover + NSHostingController に実物のビューを載せ、`NSTableView.scrollRowToVisible` で動かし、行の body と task に os Logger を仕込んで `/usr/bin/log show --predicate 'subsystem == …'` で読む。合成データで再現しなければ、利用者の実物で計測だけする(名前は出さない)。

## swiftui-scrollto-anchor-lazyvstack

macOS 26 の実機(qooViewer サイドパネルのページモード、120行のLazyVStack)で実測した
`ScrollViewProxy.scrollTo(_:anchor:)` の挙動:

## anchor: .center
- **`anchor: .center`** … 目的の行が現在の描画範囲から遠いと、その行ではなく**コンテンツ全体の
  中央**へ飛ぶ(120行の末尾から0行目を狙って53行目付近で停止。何度呼んでも同じ位置に居座る)。
  行が既に見えている場合も毎回中央へ寄せ直すので、ページ送りのたびに一覧が動いて目障りになる。
## anchor: nil
- **`anchor: nil`**(最小限のスクロール) … 行が見えていれば動かない・見えていなければ最小限だけ
  動く、という期待どおりの挙動。ただし**一覧の中身ごと差し替わった直後は一切動かない**
  (本を切り替えると前の本の位置に留まる)。
## anchor: .top
- **`anchor: .top`** … 遠い行へも確実に届く。ただし毎回その行が最上段へ跳ね上がる。
## id() でScrollViewを作り直しても、スクロール量(pt)は引き継がれる
- **`.id()` でScrollViewを作り直しても、スクロール量(pt)は引き継がれる**(先頭には戻らない)。

## How to apply
**How to apply:** Lazyコンテナで「現在位置を追いかける一覧」を作るときは proxy.scrollTo に頼らず、
`.onScrollGeometryChange` で contentOffset / visibleRect / contentSize を実測し、行の高さを
`(contentSize.height - 上下padding + 行間) / 行数` で割り出して、`ScrollPosition.scrollTo(y:)` に
pt で渡す(macOS 15+)。「見えていれば動かさない」もこれで素直に書ける。実測値は毎フレーム届くので
@Stateではなく参照型の箱に控える(でないと一覧全体のbodyが再評価され続ける)。
先例: qooViewer/Views/SidePanelView.swift の `PanelListScrollTracker`(サイドパネルの3つの一覧 ―― 上段フォルダ・下段の本の中身・ページモード ―― で共有)。

## swiftui-ondrop-inside-inspector-scrollview

2026-09-30、ホームのインスペクタの表紙へ画像を落とすと、表紙の `.onDrop` ではなくウインドウ全体の「本を開く」受け口
(`ContentView` の `fileURLDropTarget`)が受けて画像が本として開いた。試したこと(どれも効かず): `.popover` を背景へ・`.id` を外す・
一番外側に付ける・`GeometryReader` を `onGeometryChange` へ・`DropDelegate` へ・ScrollView を外す(外した中身に付けても負けた)。
## インスペクタの列そのもの(スクロールの外)に付けた受け口は効いた。
**インスペクタの列そのもの(スクロールの外)に付けた受け口は効いた。** コレクションの札の入れ子の受け口は効く(スクロールの中身に
AppKit のマーキーの面がある)。原因は未解明。

対処: 列に `.onDrop(delegate:)` を 1 つ置き、表紙が自分の枠(列の座標空間)を登録、位置で表紙か `AppState.openDroppedFiles` へ
振り分け(`HomeInspectorCoverDrop`)。

## How to apply
**How to apply:** ホームで入れ子の SwiftUI ドロップ先を新しく作ったら、実機でドラッグ中に**その受け口の強調が点くか**を必ず撮って確かめる
(ウインドウの縁の強調だけなら負けている)。効かなければ試行を重ねる前にこの形(外側で位置振り分け)を使う。
Finder からのドラッグは Finder を前面にしてから(`tell application "Finder" to activate`)でないと、アプリ側のドラッグになる。
Debug 版は最後のウインドウを閉じる(ファイル ▸ 閉じる)とアプリごと終了する。

## swiftui-ongeometrychange-before-onappear

2026-10-01、インスペクタの表紙のドロップ(`CoverImageDropModifier`)を実機で確かめたとき、`onGeometryChange` の最初の action が `onAppear` より先に
呼ばれていた(コンテナの tmp へ書いたログで順番を確認)。onAppear で登録 → 登録済みの id からの枠だけ受け取る、という作りだと最初の枠が捨てられ、
枠が変わらない限り次の知らせは来ないので、枠が空(.null)のまま残る。対策は、測った枠を @State に控えておき、登録するときにも渡すこと。

同じ検証で、`DropDelegate.performDrop` の後にも `dropUpdated` が 1 回届き、強調を点け直していた。次の `dropEntered` まで位置の知らせを無視して直した。

## swiftui-contextmenu-menu-disabled

macOS 26.6 で実測(2026-09-14、最小の再現アプリで10通り)。`.contextMenu` の中の `Menu` は、`.disabled` を `Menu` / `Group` / `Section` に付けても、
`\.isEnabled` を入れても、`menuStyle(.button/.borderlessButton)`・`primaryAction` 付きでも、**親項目は押せる見た目のまま**(中の項目だけ淡色)。
効くのは `Button` の `.disabled` だけ。qooViewer では淡色のサブメニューを押せない `Button` で描いている(`DisabledSubmenu`、矢印は出ない)。
Web 検索では事例が見つからなかった。

## How to apply
**How to apply:** SwiftUI の右クリックメニューで場面により淡色になるサブメニューを足すときは最初からこの形にする。AppKit の NSMenu は
`autoenablesItems = false` + `isEnabled` で正しく淡色になる。

## swiftui-scenebuilder-no-conditionals

## Window/WindowGroup は宣言するだけで「ウインドウ」メニューに項目が並ぶ。
**`Window`/`WindowGroup` は宣言するだけで「ウインドウ」メニューに項目が並ぶ。** 機能をフラグで
無効化しても、この自動の項目は残り、そこから開けてしまう(2026-09-09、qooViewerのお気に入りで実測 ――
無効化したはずの機能が、ユーザーの登録内容ごと編集できる状態で開いた)。落とすには、その Scene に
`.commandsRemoved()` を掛ける。

## @SceneBuilder の条件分岐は if #available だけ。
**`@SceneBuilder` の条件分岐は `if #available` だけ。** SDKの `swiftinterface` を見ると
`buildOptional` は `_LimitedAvailabilitySceneMarker` を取る版と、**戻り値の無い**
`buildOptional<S>(_ scene: S?)` の2つしか無い。普通の `if FeatureFlag.isEnabled { Window(...) }` は
`error: failed to produce diagnostic for expression; please submit a bug report` になる
(型チェッカーの複雑さではない ―― bodyから小さな関数へ切り出しても同じ)。

## How to apply
**How to apply:** 機能フラグでウインドウごと消したくなったら、Sceneの宣言は残したまま
`.commandsRemoved()` でメニュー項目を落とし、開く入り口(メニュー項目・アクション)側をフラグで塞ぐ。
なお、bodyが巨大なAppでSceneに修飾子を1つ足すだけでも型チェックが重くなるので、
その Scene だけ `private func xxxScene(locale:) -> some Scene` へ切り出しておくと安全。

## swiftui-external-event-window-creation

2026-08-23 に qooViewer で実測した、SwiftUI(macOS 15)の外部イベント → ウインドウ自動生成の事実。

- 配送順は公式ドキュメントどおり: 開いているシーン → `handlesExternalEvents(preferring:)` を持つ開いているシーン →
  `handlesExternalEvents(matching:)` が一致するシーン宣言 → **修飾子の無い最初のシーン宣言を新規作成**。
  空集合は何にも一致しない。`Window` シーンにも効く(WindowGroup だけに付けると次は最初の `Window` が開く)。
## 全シーンを [] にするとコールド起動+ファイルでウインドウが1つも出ない
- **全シーンを `[]` にするとコールド起動+ファイルでウインドウが1つも出ない**(`.defaultLaunchBehavior(.presented)` でも救えない)。
  起動時は "main" を `["*"]` にしておき、main の onAppear で `[]` に切り替える(`@State` で動的に変えて効いた)。
- Dock アイコンクリックの再オープンは外部イベントとは別経路(`applicationShouldHandleReopen`)で、`[]` でも main が開く。
- 全ウインドウを閉じても `NSApp.windows` には不可視の `TUINSWindow`(テキスト入力UI)が残る。`isEmpty` 判定は永久に false。
- 検証手段: `open -a App file` は Finder の「開く」と同じ odoc。**`open -a App`(ファイル無し)は再オープン(rapp)を起こさない** —
  Dock クリックは `tell process "Dock" to click UI element "qooViewer" of list 1` で本物が送れる。
  一瞬だけ出るウインドウは AX では取りこぼすので、`CGWindowListCopyWindowInfo` を 50ms で回す使い捨てツールで番号とサイズを記録する。
- コールド起動+ファイルで出る空の main は、透明のまま book が見えた時点で閉じる(2027-01-01、CGWindowList を 20ms おきに見て、一度も見えないことを実測)。
- `WindowGroup` を `.contentSize` にすると、本を替えるたびに SwiftUI がフレームを作り直す。`.automatic` + `.defaultSize` なら替えても動かない(同日の実測)。

## appkit-hittest-skips-validate-after-swiftui-menu

2026-09-14、qooViewer のファイルブラウザ(段階 8.5 の実機)。SwiftUI の `.contextMenu` でサブメニューを開いて Esc で閉じた後、同じウインドウの
NSTableView の `hitTest` が `validateProposedFirstResponder` を尋ねずに行の NSTextField を返すようになり、表の `mouseDown`/`rightMouseDown`/`menu(for:)` が
呼ばれず(右クリックのメニューが開かない)、選ばれていない行のクリックで名前の編集が始まった。タイトルバーのクリックで戻る。原因の内部状態は不明。
対策は表の `hitTest` を上書きして同じ判定で確かめ直すこと(`FileBrowserTableView.resolvedHit`)。

切り分けは `NSEvent.addLocalMonitorForEvents` 内で `contentView.hitTest(locationInWindow)` をログに出して 1 回で決着した。
途中、System Events の `focused of windows` が false だったので「ウインドウがキーでない」と誤診した ―― **この属性はキーのウインドウでも false を返す**。

## appkit-sheet-close-and-quicklook-measured

2026-09-27、単体の AppKit プログラムで実測(macOS 27):

## シートを出したまま NSWindow.close() を呼ぶと、NSOpenPanel.beginSheetModal / NSAlert.beginSheetModal の完了ハンドラは呼ばれない
- **シートを出したまま `NSWindow.close()` を呼ぶと、`NSOpenPanel.beginSheetModal` / `NSAlert.beginSheetModal` の完了ハンドラは呼ばれない**(2 秒待っても来ない)。`withCheckedContinuation` で待つ `WindowSheet.run` はそのまま止まる。閉じる経路では先に `endSheet(_:returnCode:)` するか断ること。
- `NSWindow.didEndSheetNotification` が届いた時点で `attachedSheet` はもう nil で、次のメインの番で `close()` できる。`beginSheet` の完了ハンドラの時点ではまだ付いている(2027-01-01、単体の AppKit プログラムで 1 回測った)。
## QLPreviewPanel は currentController(引き受けたビュー)を保持する
- **`QLPreviewPanel` は `currentController`(引き受けたビュー)を保持する**。表示中にビューを外して手放しても解放されず、パネルを閉じたときに `endPreviewPanelControl` が来てから解放される。`dataSource`/`delegate` は `assign` だが、持ち主がビューなら宙に浮かない。ただし外れたビューへパネルのキー転送が届き続ける。
- 参考: `Data` を `read(...) + tail` で前へ足し続けると、254MB で最大フットプリント約 15GB(CentralDirectoryZipReader の EOCD 探索で実測)。

## nscollectionview-hittest-layout-pitfalls

2026-09-15、ファイルブラウザのアイコン表示を NSCollectionView にした実機検証で踏んだ AppKit の挙動(macOS 26.6):

## NSCollectionView 自身の hitTest を上書きして自分を返すと、セルをクリックしても選択されない。
- **NSCollectionView 自身の `hitTest` を上書きして自分を返すと、セルをクリックしても選択されない。** `indexPathForItem(at:)` が
  点がセルの枠内でも nil を返した ―― 当たり先のビューからセルを見分けている。部品を当たり先にしたくないなら**セルのビュー側**で
  `hitTest` を上書きしてセル自身を返す(クリックはセル → item → 一覧の `mouseDown` / `menu(for:)` へ上がる)。
## NSCollectionViewFlowLayout の layoutAttributesForElements / layoutAttributesForItem で x だけ書き換えても、当たり判定は書き換え前の位置。
- **`NSCollectionViewFlowLayout` の `layoutAttributesForElements` / `layoutAttributesForItem` で x だけ書き換えても、当たり判定は書き換え前の位置。**
  左詰めにしたいなら `NSCollectionViewLayout` の子で位置を最初から決める。
## 独自の NSCollectionViewLayout では標準の矢印キーが崩れる
- **独自の `NSCollectionViewLayout` では標準の矢印キーが崩れる**(右矢印で真下、下矢印で動かない)。`keyDown` で自分で動かす。
- `NSCollectionView.mouseDown` は選択をマウスを離したときに反映する(super から戻った直後はまだ前の選択)。
- 内側のドラッグでは運んでいるセルを隠す(`willBeginAt` の後の次のランループで `isHidden = false` にすれば残る)。
- 標準の受け口は「セルの間へ差し込む」前提。フォルダ全体を受け口にするなら `draggingEntered` などを自前で(`draggingEnded` / `concludeDragOperation`
  は上書きしない ―― 「appkit-hittest-skips-validate-after-swiftui-menu」 と同じ docs/15 の件)。
- 名前を `NSTextField` に描かせつつ `NSString.boundingRect` で測ると折り返しが食い違う。描くのも測るのも同じ `NSString` の描画にする。

## How to apply
**How to apply:** AppKit のコレクション・一覧を組むときの最初の設計に使う。自動操作の `keystroke` で空白を打つと日本語入力に切り替わる
(`keystroke` は使わない ―― スキル drive-app)。

## terminate-later-hangs-in-main-queue-job

2026-10-18 に実機で確認(macOS 27、Debug の制御口の quit = `DispatchQueue.main.asyncAfter { NSApp.terminate(nil) }`)。
`-[NSApplication _shouldTerminate]` はその仕事の中のまま入れ子の run loop を回すが、メインキューは入れ子では回らないので、
`DispatchQueue.main.async`・`Task { @MainActor }` で返事(`reply(toApplicationShouldTerminate:)`)や時間切れを届ける作りは進まない。
sample でメインが `_shouldTerminate` → `nextEventMatchingMask` にいて、その下に呼び出し側の閉包が見える。

## How to apply
**How to apply:** 終了の前に待つものは、`applicationShouldTerminate` の中のアラート(`runModal`)で待ち、終わったら
`NSApp.stopModal(withCode:)` で閉じる(2027-01-01 に小さなプログラムで実測: メニュー・タイマー・`RunLoop.main.perform` から頼めばメインの Task が進んで
自分で閉じる。メインの Task・`DispatchQueue.main.async` の中から頼むと自分では閉じないが、ボタンは効く)。アプリの中からは
`NSApp.terminateAfterCurrentWork()` で頼む。

## nonisolated-async-runs-on-caller-actor

qooViewer は `SWIFT_APPROACHABLE_CONCURRENCY = YES` で、ビルドログに
`-enable-upcoming-feature NonisolatedNonsendingByDefault` が渡っている(2026-09-09 に実測)。
この機能下では **`nonisolated async` 関数は呼び出し側のアクタを引き継いで走る**。
「`nonisolated` にしたから actor の外」というコメントは、それだけでは成り立たない。

## How to apply
**How to apply:** 「actor の外で走らせる」意図の `nonisolated async` には `@concurrent nonisolated`
を付ける(引数と戻り値は Sendable が要る)。監査で `nonisolated .* func .* async` を grep して
`@concurrent` の有無を見る。中で `Task.detached` している関数(PageLoader.renderBuffer)は付けなくてよい。

## old-swift-self-nested-type-in-collection

- クラスの中の `[Self.X].self` / `[String: Self.X].self` / `[Self.X]()` は Swift 6.2(Xcode 26.3)で「type of expression is ambiguous without a type annotation」。`Self.X` を型へ畳めない不具合で、6.3 で修正(swiftlang/swift a84843e259ef、PR #86190)。`Self.` を付けず `X` と書く。`Self.X.self` 単体は通る。
- 閉包の中で使う名前と同名の `let` が後ろにあると、6.3(Xcode 26.6)まで「closure captures 'x' before it is declared」、6.4 からは self の側を指して通る(PR #85535)。後ろの `let` を消すか改名する。
- 閉包の中の 1 か所の誤りは閉包全体の誤りとして出るので、エラーの行番号は本当の場所ではない。

## How to apply
**How to apply:** 関数を呼び出し元へ戻すとき `Self.` を機械的に足さない。CI の古い Xcode だけの失敗は、推測で push を重ねず(2026-12-29 に 2 回外した)、main で通っていたコードとの差と `lib/Sema` のタグ間の差・blame を先に見る。

## swiftui-probe-harness

scratchpad に `swiftc -O repro.swift -o repro` で作る SwiftUI の最小再現アプリは、
## NSApplication.shared + NSWindow + NSHostingView を自前で立てて、Bash から直接 ./repro で実行
**`NSApplication.shared` + `NSWindow` + `NSHostingView` を自前で立てて、Bash から直接 `./repro` で実行**すると
ウインドウもポップオーバーも出て、`NSApp.windows` の frame を print で実測できる(2026-08-20 確認)。
`@main struct App: SwiftUI.App` + `WindowGroup`/`Settings` シーンは、直接実行でも `.app` に包んで `open` しても
メニューバーだけ出てウインドウが一切作られない(原因不明)。`Settings` シーン固有の挙動はこの方法では再現できない。
zsh では `./repro $combo` が単語分割されないので `${=combo}` を使う。`print` は終了前に flush されないことがあるので
`freopen` でファイルへ逃がす。`-derivedDataPath` を scratchpad に向けた `xcodebuild` は SPM の submodule 更新で失敗するので、
既定の DerivedData でビルドする。
