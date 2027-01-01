# 12. 検証とデバッグの方法

`docs/12-verification-and-debugging.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

このアプリの単体テスト(`qooViewerTests`)は、UI を伴わない `nonisolated` のパイプライン ――
拡張子の判定・並び順、書庫の読み取りから `BookLoader` → `PageRef` まで、EPUB / PDF の構造解決 ――
を、小さな本のフィクスチャで通すものです(→ [02](../../docs/02-project-and-build.md#テストターゲットqooviewertests))。
golden は `PageRef.sortKey` の列で、DB の pageKey がここに乗っています。画面まわりはテストで
押さえていません。そのぶん、次のような「実物を動かして測る」やり方を積み重ねてきました。
仕組みを変えるときは、同じやり方で前後を比べてください。

## 基本

- Xcode で `Cmd+R`。ビルドだけなら `xcodebuild -project qooViewer.xcodeproj -scheme qooViewer
  -configuration Debug build`、単体テストは同じ行の末尾を `-destination 'platform=macOS' test` に。
- SwiftLint / SwiftFormat の設定はありません。
- コミット前に `scripts/ci/check-all.sh` を走らせます(タグを打つ前は `scripts/ci/check-all.sh v1.42`
  のようにタグ名を渡すと、`MARKETING_VERSION` と CHANGELOG の見出しも照合します)。CI の `check.yml`
  が走らせるのと同じスクリプトです(→ [02](../../docs/02-project-and-build.md#ci))。
- ビルドすると `Localizable.xcstrings` に差分が出ます。戻さずコミットします。
- 統合ログは `/usr/bin/log`(zsh の `log` ビルトインに注意)。保存データの保存の失敗は行の窓口が
  カテゴリ `Records` で残すので、Console.app でも追えます。
- 「ハング」に見えるものは、Xcode から起動していると例外で止まっているだけのことがあります
  (`_crashOnException:`)。`sample` で確かめる。

## 再現を先に、仮説は後

報告時点の状態(どの本・どの設定・どの操作)を自分の記録から特定し、同じ条件で再現・一致を
確認してから修正を試します。発生しない条件での結果は判定に使いません。報告者の環境で再現しない
プラットフォーム起因の不具合は、堅牢な側の実装へ倒します(`RemappableKey.from(nsEvent:)` は
その例)。

## プラットフォーム API は実測より検索が先

AppKit / SwiftUI の挙動が不明なら、probe を書く前に既存の報告を検索します。「できない」と言う前に
選択肢を列挙して実測し、公式の手段が無いと分かったら非公式な回避策を自分の判断で試し始めず、
報告して止まります(`Settings` シーンのリサイズ、`.confirmationDialog` のボタン数、`ScrollGeometry`
の可動範囲は、この手順で結論が出たもの)。

## SwiftUI の最小再現ハーネス

AppKit のブートストラップ(`NSApplication` + `NSHostingView`)で SwiftUI のビューを直接実行する
小さなプログラムを、scratchpad に作って測ります。`LazyCellImageBudget` の設計(300 セルで
170 個生存、`onDisappear` で nil を書いても解放されない、`.id(epoch)` だけが効く)は、この
ハーネスでの実測から決まりました。

## SwiftUI の画面をテストホストの中で撮る

環境オブジェクトや実データが要る画面は、外から操作するより**テストの中で描かせて PNG にする**
ほうが速くて確実です。アプリ本体(TEST_HOST)の中で走るので、環境設定・ストア・表示言語を
その場で組み立てられます。

## NSHostingView をウインドウに載せ、cacheDisplay(in:to:) で撮る。
- **`NSHostingView` をウインドウに載せ、`cacheDisplay(in:to:)` で撮る。**
  `ImageRenderer` は手軽ですが、**`ScrollView` の中身が描かれません**(実測 2026-09-10。
  枠だけが出て一覧が空になり、実装の不具合と見分けがつかない)。AppKit に描かせれば実物と同じです。
- 表示言語と明暗は `.environment(\.locale, …)` / `.environment(\.colorScheme, …)` で振り、
  1回の実行で日本語・英語・ライト・ダークを撮ります。
- 出力はコンテナの `Caches` へ。確認が済んだら**撮影用のテストごと消します**(リポジトリに
  残すものではない)。

## 実物のアプリを外から操作する

## まず Debug の制御口を使う
- **まず Debug の制御口を使う**(2026-10-11、`App/DebugControlPort.swift`、Debug ビルドだけ)。起動中のアプリを画面を操作せずに動かし、
  状態を値で読める。相手は `scripts/dev/qoo-debug-control.py`:
  - `wait-ready` → `state`(窓ごとの題・frame・タブの組・シークレットか・ホームのモード・ファイルブラウザのフォルダ・出ている本の
    id/ページ数/いまのページ・見開き・読み方向・表示モード、機能の ON/OFF、`openBookIDs`、`RunningWorkRegistry`、生きている
    `AppState`/`ViewerViewModel`/`PageLoader` の数)、`menu`(`NSApp.mainMenu` を `update()` してから題・淡色・隠し・キー・入れ子)。
  - 動かす頼み: `open PATH [--via finder]`(`--via finder` は Finder から渡したのと同じ `application(_:open:)`。`send open` に
    `{"via":"windowNumber","windowNumber":N}` を渡せば窓を名指しで)、`focusWindow '{"windowNumber":N}'`(前に出してキーに)、
    `nudge`(空のイベントと描き直し。解放を数える前に)、`quit`、
    `fileBrowserTransfer '{"paths":[…],"to":"…","move":false}'`(前面の窓のファイルブラウザでコピー・移動。問い合わせの行を出すため)/
    `promptRows`(出ている問い合わせ・報告の行の数。docs/15「操作の問い合わせ」)、
    `fileBrowserRename '{"path":…,"name":…}'` / `fileBrowserDelete '{"paths":[…],"immediately":true}'` / `showGoToFolder`
    (Finder と同じ確認のダイアログ・「フォルダへ移動」を出す。docs/09「ダイアログとシートの作法」)、
    `send closeBook` / `perform '{"action":"moveNext"}'`(ViewerAction の rawValue)/ `jumpToPage '{"index":3}'` /
    `selectHomeMode '{"mode":"browser"}'` / `setPreference '{"key":"libraryFeatureEnabled","value":false}'`(機能の ON/OFF と
    読み取り専用だけ)/ `performMenuItem '{"path":["ファイル","…"]}'`(表示言語の題。淡色なら押さずに断る)/ `newWindow` /
    `closeWindow '{"windowNumber":N}'` / `setSidePanel '{"mode":"browser","hidden":false}'`(サイドパネルのモードと、前面の窓の
    「サイドパネルを隠す」)/ `contextClick '{"windowNumber":N,"x":…,"y":…}'`(窓の内容の左上からの pt を右クリックした形にして
    右クリックメニューを開く。中身は AX の `menu 1 of window …` などで読み、AX の `AXCancel` で閉じる。プロセスを名指しした CGEvent の
    右クリックは窓に届かなかった ―― 2026-10-19)。どれも既存の入口を通す。
  - ファイルブラウザの「開く」系(2026-10-24。どれも `windowNumber` で窓を名指しでき、無ければ前面の窓): `fileBrowserNavigate '{"path":…}'`
    (そのフォルダへ移る)/ `fileBrowserSelect '{"paths":[…]}'`(一覧の選択 ―― メニューバーの「ファイル」の項目の相手)/
    `fileBrowserOpen '{"paths":[…]}'`(ダブルクリック / Return と同じ `FileBrowserActions.open`)/
    `fileBrowserGo '{"direction":"back"}'`(戻る・進む・上へ ―― `back` / `forward` / `up`。ペインのボタン・移動メニューと同じ入口)/
    `fileBrowserViewMode '{"mode":"icons"}'`(表示形式。`list` / `icons`)/
    `fileBrowserListGeometry '{"scrollToY":1500}'`(右の一覧のスクロール位置 `originY`・透明度 `alpha`(位置を戻している途中は 0)・項目数・縦に
    見えきっている項目の範囲・選んでいる項目と、その縦位置(0 = 上端、1 = 下端)。`scrollToY` があれば先にそこへスクロールする。戻る/進むで一覧の
    位置が戻るかの検証に使った、2026-11-29)/ `fileBrowserArrangement '{"sortDirection":"descending","iconSize":160}'`(一覧の並び ――
    `sortKey` / `sortDirection` / `showsHiddenFiles` / `iconSize`。省いたものは変えず、今の値を返す。**`treeWidth` は 2026-12-05 に
    無くした** ―― 左ペインの幅が 3 つの画面で共通の `WelcomeLibraryState.leftPaneWidth` へ移ったため。渡しても無視され、返す値にも
    入らない。幅を変えて確かめるときは、起動前に `qooViewer.welcome.leftPaneWidth` を defaults に書く)/
    `sidePanelFolder '{"windowNumber":N,"action":"into","path":…}'`(サイドパネル上段。`action` は back / forward / up / into)・
    `bookContents '{"windowNumber":N,"action":"into","index":3}'`(下段。into は一覧の何行目へ踏み込むか)・
    `smartLibraryGrid '{"windowNumber":N,"grouping":"author","openGroup":…}'`(`exitGroup: true` で束から出る)。
    `resizeWindow '{"windowNumber":N,"height":500}'`(窓の大きさ。左上を保つ。離れた後に表示領域が変わってから戻る・進む検証に)。
    `probeAction '{"name":"sidePanelPages.click","value":40}'`(一覧の中の操作を、画面と同じ処理で行う ―― `sidePanelPages.click` /
    `sidePanelPages.scrollTo`(行・位置)、`bookContents.click`(行)、`sidePanelFolder.openFromList`(パス)。一覧が `DebugScrollProbes.registerAction`
    で名乗る。中身は一覧の `@State` の `DebugActionHolder` が持ち、登録先には弱く置くだけ ―― 強く持つと閉じた窓が解放されず、消えるときに外す形は
    出し直したサイドパネルで消える・現れるの知らせが対で届かず外れたままになった。PR #4 のレビュー)・`setPageLayout '{"windowNumber":N,"index":100,"state":"excluded"}'`(保存データへ直に書く ―― ビューアの経路はそのページへ移るので、
    今のページを動かさずに一覧の中身だけを変えるため。`clear` で消す。記録する本だけ)・`sidePanelFolder` の `action: "reload"`。
    `scrollProbe '{"name":"log"}'` は調べ物で `DebugScrollProbes.log` に書いた行を読む(2026-11-29)。
    `scrollProbe '{"name":"pageListPanel"}'`(一覧の見え方: 位置・見える高さ・中身の高さと、目印が見えきっているか・縦位置。名前は
    `pageListPanel`(ページ一覧パネルの今のページ)/ `sidePanelPages`(ページモード)/ `smartLibraryList` / `fileBrowserTree` /
    `metadataTable`(選んでいる行)。一覧が `DebugScrollProbes.register` で名乗る。出ていなければ null)・`fileBrowserFocus '{"pane":"tree"}'`
    (Tab と同じ焦点の移動)・`metadataReveal '{"bookID":…}'`(編集メニューの「メタデータの編集…」の頼み。開いている窓に届く)。
    `perform`・`jumpToPage` も `windowNumber` を取る。`smartLibraryGrid` は `viewMode`(grid / list)・`click`(枠の id を選ぶ)・`shelf`
    (スマートシェルフの何番目か。-1 は「すべての本」)も取り、`itemIDs` を返す(2026-11-29)。端の項目は中央まで寄せられない(届く所まで)ので、
    「中央付近」を確かめるときは一覧の中ほどの項目を選ぶこと(2026-11-29、150 件中 141 番目で測って取り違えた)。どれも `scrollToY` で先に
    一覧を動かし(一覧の `ScrollPosition` を通す ―― クリップビューを直に動かすと SwiftUI が次の更新で位置を戻すことがあった)、動かした後の
    状態と寸法(`geometry`: 位置・行数・縦に見えきっている行・目印の行の縦位置)を返す。寸法は次の実測で更新されるので、読む側は
    落ち着くまで読み直す。サイドパネルは本を開いた窓でしか出ないので、シークレットウインドウ(`newWindow '{"private":true}'` →
    `open '{"via":"windowNumber",…}'` → `setSidePanel '{"mode":"browser","hidden":false,"windowNumber":N}'`)で行う(2026-11-29)。
    スマートライブラリの束は書誌の値が要り、シークレットウインドウだけでは集めないので、ふつうの窓で行い、保存データ(ストア・
    `MetadataCorpus`・`SmartLibrary`)を前後で控えて戻す/
    `fileBrowserContextMenu '{"path":…,"kind":"tree","isVolume":true}'`(右クリックメニューを AppKit の一覧と同じ `FileBrowserMenuBuilder`
    で組んで、題・淡色・⌥ で入れ替わる項目を返す。`kind` は folder / file / tree、`isVolume` はボリュームの行)/
    `fileBrowserMenuCommand '{"command":"openAsBookInNewTab","path":…,"kind":"folder"}'`(その項目を選んだのと同じ。淡色なら断る。開く 8 項目だけ)/
    `setFileBrowserOpenActions '{"imageFolder":"openInViewer","imageFile":"onlyThatImage"}'`(環境設定「画像フォルダを開くとき」「画像ファイルを
    開くとき」)。`state` の窓ごとの中身には `viewerNotice`(画面の下の知らせ)も載る。`closeBook` も `windowNumber` を取る。
    メニューバーの淡色は、アプリが前面にいないと選択が届かず全部淡色に見える ―― `osascript … to activate` と `focusWindow` の後で AX で読む。
  - 合成データを用意する頼み(2026-10-24、実機で確認・報告を出すため): `rememberExportFolder '{"format":"cbz","path":…}'`(本の書き出しの
    「決まったフォルダ」をパネルを通さずに覚えさせる)/ `makeGrantBookmark '{"path":…}'`(フォルダの許可のブックマークをアプリ自身に作らせて
    base64 で返す。外で作ったセキュリティスコープ付きのブックマークはこのアプリでは解けないため。defaults へ書くのは頼む側)/
    `createCollection '{"library":…,"name":…,"paths":[…]}'`(合成名のコレクショングループ・コレクションを作る。引数の名前は `library` のまま)。
## menu の淡色は、メニューバーの今の状態を映さないことがある
  - **`menu` の淡色は、メニューバーの今の状態を映さないことがある**(2026-10-18 実測。本に依る項目が、普通の本でも淡色と返った)。
    淡色の確認は AX で読む(下の「StackNest の本の実機の確かめ方」)。
    2026-11-23 の実測(画像の回転): アプリを前面に出して窓をキーにしても、`menu` は「本なし」の形(レイアウトが左右に分かれない・
    「画像を回転」が淡色で中身なし)のままだった。**AX でその項目を一度読む**と SwiftUI がメニューを組み直し、その後の `menu`・
    `performMenuItem` は今の形になる(押す前に `osascript … get name of menu items of menu 1 of menu item "…" of …` を 1 回挟む)。
    見出し(`Section`)で分けた同じ題が並ぶメニュー(見開きの「左のページ」「右のページ」の「180°回転」など)は、
    `performMenuItem '{"path":[…],"occurrence":1}'` で何番目(0 始まり)を押すかを選ぶ。右クリックメニューは System Events の
    `menu 1` では見えなかったので、AXUIElement で アプリの直下の AXMenu を辿り、`AXPress`(押すと閉じる)・`AXCancel` で閉じる ――
    開いている間はアプリが応答しない(制御口の頼みもメニューが閉じるまで待たされ、閉じた後に続けて実行される)ので、必ず閉じる手順を先に用意する。
  - 置き場所はコンテナの `tmp/qooViewer-debug-control/`(署名していない CI のビルドでは `$(getconf DARWIN_USER_TEMP_DIR)`、
    環境変数 `QOO_DEBUG_CONTROL_DIR` で変えられる)。`inbox/` に置いた頼みに `outbox/` で答える。
  - アプリを隠して起動(`open -g -j <app>`)すれば、画面に何も出さずに状態を読める。終わりは
    `osascript -e 'tell application id "com.qooProject.qooViewer.debug" to quit'`。
## ウインドウを閉じた後のリーク
  - **ウインドウを閉じた後のリーク**は `state` の `liveInstances` で数えられる(下の「閉じたウインドウが解放されるかの測り方」の
    `heap` の代わりの最初の当たり)。CI の起動の確かめも同じ口を使う(`scripts/ci/smoke-control-port.py`)。
    シークレットフォルダの出し入れは `secretFolder '{"path":…,"add":true}'`(答えは `listed`。2026-12-17 ―― CI は表示中の本のフォルダを足して
    `state` の本の `isRecorded`(書き込みの項目の淡色と同じ値)が偽になるのを見て、外す ―― `menu` の淡色は今の状態を映さないことがあるので使わない)。
    数えるのは `AppState`・`ViewerViewModel`・`PageLoader`・`BookLayoutEditorViewModel`(ブックマーク・レイアウトの編集の右ペイン。
    2026-10-25 に足した)。シークレットの窓どうしをタブにまとめて後ろのタブを閉じる経路は `mergeAllWindows` に `windowNumber` を
    渡す(タブの組は tabbingIdentifier ごとなので、名指ししないと通常の窓の組へまとめようとする)。2026-10-25 の点検の実測:
    閉じるボタン・後ろのタブを閉じる、のどちらでも `ViewerViewModel`・`PageLoader` は 0 に戻る。後ろのタブを閉じたときだけ、その窓の
    `AppState` が残りのタブを閉じるまで 1 つ残る(閉じれば戻る)。
  - 見た目(色・縁取り・位置の 1 フレームの乱れ)と、ファイル選択パネル・ドラッグ・トラックパッドの実物は、この口では確かめられない。
## 入力を合成して送るとき
  - **入力を合成して送るとき**(2026-10-11 の実機検証): キーは `CGEvent.postToPid` でプロセスを名指しすれば、最前面のアプリへ漏れずに
    ビューアのイベントモニタまで届いた(矢印・⌘=・Esc。窓を `focusWindow` で前に出してキーにしてから)。**スクロール(ホイールも
    phase 付きのトラックパッドも)は `postToPid` では窓へ届かなかった**(ページが 1 つも動かない)。HID の段から流すにはポインタを
    動かすことになり、この環境の自動実行では許可されなかったので、ホイール・トラックパッドの実物の確かめは人の手で行う。
    結果は制御口の `state` で読む(画面は撮らない)。シークレットの窓で開けば履歴・読書位置は残らない(`open` の `via: "windowNumber"`)。
## Debug ビルドのコンテナは com.qooProject.qooViewer.debug
- **Debug ビルドのコンテナは `com.qooProject.qooViewer.debug`**(普段使いのアプリとは保存データが別。
  → [02](../../docs/02-project-and-build.md))。`defaults` のドメイン名もこちら。実データが要る確認は、
  普段使いのアプリで行うか、Debug 側に検証用のデータを作って行う。
- `open -a` でコンテナの `defaults` を書いてから起動し、シークレットモードで検証する。
## ファイル選択ダイアログは自動操作しない
  **ファイル選択ダイアログは自動操作しない**(サンドボックスの権限付与を伴うため)。
- System Events(アクセシビリティ)でメニューやボタンを叩き、`screencapture -R` で見た目を自分の
  目で確かめる。Dock からの再オープンは Dock タイルを AX でクリック、一瞬だけ出るウインドウは
  `CGWindowListCopyWindowInfo` で監視する。
- 検証を始める前にウインドウの位置・サイズと「隠す」系の設定のスナップショットを取り、
  終わったら元へ戻す。
## Debug のコンテナにも実蔵書の名前が入っていることがある
- **Debug のコンテナにも実蔵書の名前が入っていることがある**(ストアを写した開発機では、コレクション名が
  棚にそのまま出る)。画面を撮る検証では、アプリを終えた状態で `default.store{,-shm,-wal}` とコンテナ内の
  `com.qooProject.qooViewer.debug/`(表紙の保管庫)を `cp -Rp` で控えてから同じ場所で改名して退避し、空の
  本棚で起動する。終わったら新しくできたものを消して改名を戻し、`cmp` で一致を確かめる。`defaults export`
  → `import` は消えたキーを消さないので、増えたキーは `delete` してから export を突き合わせる。
  本は `hdiutil` の使い捨てボリュームに合成名で置き、検証で残ったページ一覧キャッシュ
  (`Caches/.../BookPageLists/*.json`)も消す。2026-09-13 の段階 1 の検証がこの手順。
## キー入力を送らない
- **キー入力を送らない**(2026-10-10)。System Events の `keystroke` / `key code` は**その時の最前面のアプリ**へ届く。起動直後でまだ
  ウインドウが無いと `set frontmost` は効かず、⇧⌘G・⌘A・パスの文字列・Return が VS Code へ届いた(ファイルは無事だったが、編集中の
  内容を消しうる)。シートの欄は `set value of text field … of sheet 1 of window 1`、ボタンは `perform action "AXPress"`、メニューは
  `click menu item` と、**プロセスを名指しする AX の操作だけ**で進める(SwiftUI の `TextField` は AX で入れた値でも確定する ――「フォルダへ
  移動…」で確認)。メニューの中身は最前面のときだけホームの項目になるので、`set frontmost` の後に `frontmost` を読んで確かめてから押す。
  どうしてもキーが要るときは、直前に最前面が qooViewer であることを確かめ、確かめと送信を 1 つの `osascript` の中で行う。
- GUI の挙動は、推測で2回外したらコンテナ内にログを仕込んで自分で読む。

## サンドボックスの許可を測る探査アプリ

許可の有無が結果を左右する API(2026-11-03 の Finder のタグ)は、**テストホストや Debug では測れない**(Xcode が `/` の読み取りの例外を足す。下の「ファイルブラウザ」)。
Release と同じ権限の使い捨てのアプリを作る:

- `swiftc` で作り、`.app` に `LSUIElement`(窓を出さない)と、`CFBundleDocumentTypes`(`public.item` / `public.folder`、`LSHandlerRank = None`、役割は qooViewer の多くと同じ `Viewer`)を書き、
  sandbox + `files.user-selected.read-write` の entitlement と hardened runtime で、Local.xcconfig と同じ Team の開発用の証明書で署名する。bundle id は qooViewer と別にする。
- `open -n -g -j -W --stdout 出力 -a App 対象 --args …` で渡すと、**ファイル選択のダイアログ無しで**利用者の操作と同じ許可が付く。種類の違う項目を一度に渡すと `application(_:open:)` が
  分かれて届くので、1 回に 1 種類だけ渡す。パネルとドロップの経路だけは利用者の操作が要る。
## 実蔵書の名前を出さない
- **実蔵書の名前を出さない**: 調査用のフォルダの外のパスは件数だけ出す(Spotlight のコンピュータ全体の問い合わせなど)。
- 測るのは許可の中・許可の外(隣のファイル)・ファイル 1 個の許可・bookmark の `startAccessing` の前と中と後。対照はサンドボックスの外の同じ読み取り。
  Finder の形を真似るときは、タグの xattr だけでなく `FinderInfo` の色も入れる(無いと `tagNames` の部分的な答えが出ず、一度説明を誤った)。
- `-nobrowse` や hdiutil で付けたイメージは索引が無効(`mdutil -i on` は sudo 無しで通る)。`-nobrowse` を外すと Finder の `FXDesktopVolumePositions` に残る。
## 後片付け
- **後片付け**: `Containers` と `Application Scripts` の両方、`lsregister -u`。`tccutil reset` は登録を消す**前**に。触った共有やボリュームの直下の mtime は `touch -mt` で戻す。
  共有を取り出すと Finder の `FXRecentFolders` から項目が減る。Finder の設定は `defaults export` の控えと比べ、**一致するまで控えを消さない**(一度消して 1 件戻せなくした)。

## 実データの窓を撮るときは、撮った直後に切り取り、切り取る前の画像は読まずに消す道具だけを使う
**実データの窓を撮るときは、撮った直後に切り取り、切り取る前の画像は読まずに消す道具だけを使う**(2026-11-03、開いたメニューを `screencapture -l<メニューの窓番号>` で撮ったら窓全体が
写り、実名が会話に入った)。ポップアップは撮らず AX で読む(項目名・淡色は読める)。AX の `AXFocused` や `AXPress` はアプリを前面に出す。

## ファイルの同定の測り方

「このファイルは同じものか」に関わる API は、**思い込みが当たらない**ところが多いので測ります
(結論は [06](../../docs/06-persistence.md#移動リネームへの追従) / [10](../../docs/10-sandbox-and-security.md) と
`FileNodeIdentifier` / `BookLocationResolver` の型コメントが正典)。

## ディスクイメージで測る。
- **ディスクイメージで測る。** `hdiutil create -size 10m -fs APFS -volname X -quiet X.dmg` →
  `hdiutil attach -nobrowse` → `stat -f "st_dev=%d st_ino=%i"` → `hdiutil detach`。
## -quiet を付けた detach は失敗しても黙っている
  **`-quiet` を付けた detach は失敗しても黙っている**ので、`mount | grep` で外れたことを
  必ず確かめること(付けっぱなしのまま「再マウントしても値が変わらない」という誤った結論を
  一度出した)。
## st_dev はマウント順で変わる
- **`st_dev` はマウント順で変わる**(他のボリュームを先に挿すだけで変わる)。ボリュームの同定は
  `volumeUUIDString`。`volumeIdentifierKey` は `st_dev` と同じく変わる。
## 未接続のボリュームの代用にディスクイメージは使えない。
- **未接続のボリュームの代用にディスクイメージは使えない。** パスに触ると自動で再マウントされる。
## ブックマークの解決エラーは、オプション無しで解き直さないと理由が分からない
- **ブックマークの解決エラーは、オプション無しで解き直さないと理由が分からない**
  (→ [10](../../docs/10-sandbox-and-security.md#解決の失敗の理由はオプションを変えて解き直さないと分からない))。
  この手の測定は**サンドボックスの中**(テストホスト)で行うこと ―― 素の CLI で測った値は
  アプリでの挙動と一致しないことがある(実際、CLI では区別できたエラーが、アプリでは
  同じコードに潰れていた)。

## メモリの測り方

- 数字は `task_vm_info.phys_footprint`(画面と共有されたページ画像は含まない。リソースモニタの「メモリ」は、それを足した値)。`vmmap` で内訳。
- 分かっていること: CGImage の表示は元の約3倍、malloc の大ブロックは解放しても footprint が
  戻らない(mmap は戻る)、ImageIO のサムネイルは purgeable。
- リソースモニタ(サイドパネル、ホームではインスペクタの「リソース」)は、このアプリに組み込まれた計測器です。
  「内訳の無いメモリ」(`ProcessResourceReading.memoryInUse` − `MemoryUsageRegistry` に届け出たものの合計)が増えていないか、どの機能のまとまりが
  膨らんでいるか、異常の欄が空か、を見ます。

## 閉じたウインドウが解放されるかの測り方

2026-09-13 に「本のウインドウを閉じても中身が残る」を測ったときの手順と、踏んだ罠
(結論は [13](../../docs/13-history-and-known-limitations.md#既知の制限))。

## 生存数は heap <pid> で数える。
- **生存数は `heap <pid>` で数える。** Swift のクラスも名前で出る(`AppState`・`ViewerViewModel`・
  `PageLoader`・`..NSKVONotifying_SwiftUI.AppKitWindow`)。コードに手を入れずに測れる。アドレスは
  `heap -q --noContent --addresses=AppState <pid>`、持ち主の経路は `leaks --traceTree=<addr> <pid>`
  (保守的なスキャンなので Swift Metadata・Dispatch continuations を根にした誤検出が大量に混ざる。
  名前の付いたオブジェクトの近いほうだけを読む)。2回ぶんの `heap` を差分にして「1回ごとに1個ずつ
  増えるクラス」を拾うと、残っている一式の範囲が分かる。
## ウインドウが本当に閉じたかは CGWindowList で見る
- **ウインドウが本当に閉じたかは CGWindowList で見る**(`CGWindowListCopyWindowInfo([.optionAll], …)`)。
  AX のウインドウ一覧から消えても、`onscreen=false` で残っていることがある。
## 最後のウインドウを閉じるとアプリが終了する
- **最後のウインドウを閉じるとアプリが終了する**ので、閉じる前に「新規ノーマルウインドウ」をもう1枚出す。
## 同じ本が既に開いていると open -a <app> <本> は既存のウインドウを前に出すだけ
- **同じ本が既に開いていると `open -a <app> <本>` は既存のウインドウを前に出すだけ**で、新しく開かない。
  繰り返しの計測では、前の回の本のウインドウが本当に消えているかを毎回確かめる。
## AX で読むメニュー項目の名前は古いことがある。
- **AX で読むメニュー項目の名前は古いことがある。** AppKit がメニューを開くたびに作り直す項目(タブがあるときの ⌘W の
  「タブを閉じる」など)は、AX の `name` が作り直す前の名前のまま返ってきた(2026-09-27)。項目の名前・action・隠れているかは、
  アプリ内で `NSApp.mainMenu` を書き出して確かめる。
## ウインドウが開く途中の大きさ・位置は CGWindowList を数 ms おきに読んで見る
- **ウインドウが開く途中の大きさ・位置は CGWindowList を数 ms おきに読んで見る**(開くアニメーションと、一瞬だけの大きさが取れる)。
## メニューの「ウインドウを閉じる」は NSApp.keyWindow に効く。
- **メニューの「ウインドウを閉じる」は `NSApp.keyWindow` に効く。** AX の `AXRaise` ではキーウインドウは
  変わらないので、狙ったウインドウを閉じるなら、そのウインドウの閉じるボタン
  (`first button of window "…" whose subrole is "AXCloseButton"`)を押す。
## Debug ビルドの NSLog は unified log(/usr/bin/log show)に出てこなかった。
- **Debug ビルドの `NSLog` は unified log(`/usr/bin/log show`)に出てこなかった。** ライフサイクルの
  確認は、コンテナの `tmp/` のファイルへ追記する一時的な関数で行った(コミットしない)。
- 本を表示したウインドウと、本を開かないウインドウを**必ず並べて**測る。後者が解放されるなら、
  原因は本の表示側に絞れる。
## 閉じた直後に数えない。
- **閉じた直後に数えない。** 解放は次のイベント(マウスの移動など)まで遅れることがある。閉じたら
  `cliclick m:` でカーソルを動かして5秒待ってから数える。これを知らずに同じ条件で「残る/消える」が
  ぶれ、切り分けを一度やり直した。
- 実害の大きさは `footprint <pid>`(phys_footprint、MB)を開閉のたびに取って比べる。この件では
  1回あたり +118MB という数字で優先度が決まった。
- 部品を1つずつ外す切り分けは、**外しても残る**が続くときは「複数の部品が独立に掴んでいる」ことを
  疑い、`leaks --traceTree` の `__strong` 付きの近い持ち主(この件では `SwiftUIAppKitButton
  .configuration.action.context` と `AppKitDialogBridge.lastDialogValues`)を先に読む。

## ファイルブラウザ

2026-09-13 の段階 3 から段階 8.5 までの実機検証で積み上げた手順(→ [15](../../docs/15-file-browser.md))。上の「実物のアプリを外から操作する」の手順
(Debug のストア・表紙・defaults を控えて退避し、空の本棚で起動)に次を足した。

## まず守ること
**まず守ること**(どの検証でも):

## 実蔵書を画面に出さない・撮らない。
- **実蔵書を画面に出さない・撮らない。** 検証は使い捨てボリューム(`hdiutil`)に合成名のフォルダ・本を置いて行い、起動時のフォルダもそこへ向ける。
  ホームフォルダ・蔵書のボリューム・Debug に残った実ストアのコレクショングループとコレクションの名前・「フォルダのアクセス権」の一覧・ファイル選択パネルは、どれも実名が写る。
  撮ってしまったらすぐ消し、名前を会話・コミット・docs に書かない(CLAUDE.md「個人情報の流出防止」)。
## 利用者が Mac を使っている最中(Xcode から Debug を動かしている最中を含む)は、カーソルを動かす・撮る検証をしない
- **利用者が Mac を使っている最中(Xcode から Debug を動かしている最中を含む)は、カーソルを動かす・撮る検証をしない**(下に経緯)。
- ファイル選択パネル・TCC の確認ダイアログは自動操作しない。押すのは利用者に頼む。
- 始める前に defaults・ストア・表紙の保管庫・ウインドウの位置を控え、終わったら戻して突き合わせる。

## TCC の確認の出方を確かめる
**TCC の確認の出方を確かめる**(段階 9 で手順として書いた。**この手順のまま通したことはまだ無い**。約束は [15「サンドボックスと TCC の約束」](../../docs/15-file-browser.md#サンドボックスと-tcc-の約束)):

- 見るもの: ① ホームフォルダ(許可済み)を表示しただけでは確認が出ない ―― リストでもアイコン表示でも、ツリーでホームフォルダを開いても、よく使う項目にホームフォルダを
  登録して動画の先回りが回っても。② 「デスクトップ」に入ったときに 1 回だけ出る。③ 断ったら右ペインが「アクセスを許可…」になる。
  ④ 許可したあとは、デスクトップの中のフォルダの絵が出る(同じ保護下の場所の中を見ているとき)。書類・ダウンロードも同じ。
- 初めての状態に戻すのは **Debug の bundle id に限って** `tccutil reset SystemPolicyDesktopFolder com.qooProject.qooViewer.debug`
  (書類は `SystemPolicyDocumentsFolder`、ダウンロードは `SystemPolicyDownloadsFolder`、外付けは `SystemPolicyRemovableVolumes`、
  ネットワークは `SystemPolicyNetworkVolumes`)。**bundle id を省かない**(省くとすべてのアプリの許可が消える)、**Release の id に使わない**
  (ふだん使いの qooViewer の許可が消える)。アプリを終えてから実行する。
- ホームフォルダを読む許可は Debug の `qooViewer.grantedFolderBookmarks` 次第(下の「Debug に残っている許可を先に疑う」)。控えてから入れ替え、終わったら戻す。
- デスクトップ・書類の中身は実名なので、この検証は**撮らない**。確認が出たか・右ペインが何を出したかは、AX のウインドウの数と題、または利用者の目で見る。
- 確認が「入っていないのに出た」ら、どの部品が読んだかを `DirectoryProbe` / 絵の提供役 / 先回りの役に一時的なログ(コンテナの `Library/Logs/`)を仕込んで見る。
  保護下の場所の一覧(`DirectoryProbe.protectedPrefixes`)に足りない場所がある、が最初の疑い。

## ストアだけを退避して表紙の保管庫を残したまま起動しない
- **ストアだけを退避して表紙の保管庫を残したまま起動しない**(2026-09-14)。起動時の掃除が、参照の無くなった表紙の元画像を
  保管庫の中の `.orphaned/` へ隔離する(docs/14。30 日は消えないが、戻すまで保管庫の中身が控えと食い違う)。退避するなら
  `Application Support/com.qooProject.qooViewer.debug/` ごと。やってしまったら、そのフォルダを控えから丸ごと戻して `diff -r` で確かめる。

- 使い捨てボリュームは **`-nobrowse` を付けずに**付ける(付けると「コンピュータ」とツリーに出ない ―― Finder と同じ規則)。
  中は合成名のフォルダ・画像フォルダ・zip で作った cbz・テキスト。起動時のフォルダは defaults で
  `qooViewer.welcome.mode = browser`、`qooViewer.pref.fileBrowser.startupLocation = lastFolder`、
  `qooViewer.fileBrowser.lastFolderPath = /Volumes/<ボリューム>` にして、**ホームフォルダや蔵書のボリュームへ移動しない**
  (画面に実在のフォルダ名が写る)。
- 読めないフォルダは `chmod 000` で作る(サンドボックスの `needsAccess` と同じ表示になる)。FSEvents の追従と
  「消えたフォルダの祖先への退避」は、表示中にシェルからファイルを足す/フォルダを消して確かめる。
## 画面がロックされていると、screencapture は真っ黒、System Events はウインドウ 0 枚を返す
- **画面がロックされていると、`screencapture` は真っ黒、System Events はウインドウ 0 枚を返す**(アプリは動いている)。
  `CGSessionCopyCurrentDictionary()` の `CGSSessionScreenIsLocked` を先に見る。
- すりガラス 2 条件は defaults で `qooViewer.pref.surface.welcome.{tintColor,tintOpacity,contentShadowLevel}` と
  `qooViewer.pref.appAppearance` を書いて起動し直す。AppKit の部品(三角・列の見出し・標準のボタン)が消えるのは
  ここでしか見つからなかった。
- リークは File ›「新規ノーマルウインドウ」→ ⌘W を繰り返し、`heap <pid>` で `FileBrowserState` / `FileBrowserOperations` / `AppState` /
  `FileBrowserTableView` / `FileBrowserOutlineView` / `FileBrowserCollectionView` / `FileBrowserIconItem` の数が増えないことを見る(閉じた直後の 1 つぶんは
  SwiftUI が遅れて手放すので、回数を増やして比べる)。**閉じる前に、リスト・アイコン表示・ツリーで空きスペースと項目を右クリックし、名前の編集と
  ドラッグも 1 回ずつ通しておく**(メニューの delegate・名前の欄の delegate・一覧の `handler` が `dismantleNSView` で切れているかを見るため。
  2026-09-15 にアイコン表示を `NSCollectionView` にした後は `heap` でまだ見ていない)。
- 終わったら `NSTableView … qooViewer.fileBrowser.list` など**検証で増えたキーを消してから** `defaults import`。
- ファイル選択ダイアログ(「アクセスを許可…」・よく使う項目の「＋」)とホームフォルダの初回の許可・TCC のダイアログは自動操作しない。
- 書く操作(段階 4、2026-09-13): 別ボリュームへのコピーと衝突は、使い捨ての APFS ボリュームを 2 本付けて行う。
## SSD 上のイメージ間では 900MB のコピーが 1 秒未満で終わり、進捗の帯は途中を撮れない
  **SSD 上のイメージ間では 900MB のコピーが 1 秒未満で終わり、進捗の帯は途中を撮れない**(衝突の確認を待つ間だけ見える)。
  取り消しでゴミ箱へ行ったものは、そのボリュームの `.Trashes/<uid>` に入る(ボリュームを外せば消える)。
- AppKit の右クリックメニューの淡色は、縮小した画像では見分けられない。メニューを上下 2 つの範囲に分けて等倍で撮る。
- メニューバーの項目の淡色は、AX で `enabled of menu item "…" of menu 1 of menu bar item "…"` を読むのが早い(撮らなくてよい)。**選択を変えてから
  1.5 秒ほど待って読む**(2026-09-19。0.6 秒では 1 つ前の選択の値が返ることがあった ―― メニューバーへの値は `AppState` の保留付きの値を通る)。
- 選択の強調(`SelectionEmphasis`)は、一覧をクリックして操作先を変える・`tell application "Finder" to activate` で後ろへ回す、の組み合わせで撮る。
## 左ペイン
  **左ペイン**にはコレクショングループとコレクションの名前(コレクションの画面)・よく使う項目の名前(ファイルブラウザ)が出るので、
  撮る範囲と AX の出力から外す(2026-12-05 までは、上の帯 ―― y がウインドウの上端 + 約 40pt まで ―― にライブラリの名前が出ていた。
  帯は無くなり、名前は左ペインへ移った)。
- 後ろのウインドウでの見た目(`InactiveWindowDimming`)は、**ウインドウだけを撮る** `screencapture -x -o -l<ウインドウ番号>`(番号は
  `CGWindowListCopyWindowInfo` で引く)で、前面のときと `tell application "Finder" to activate` の後とを撮り比べる(2026-09-30)。手前に来た Finder の
  ウインドウが写らない。薄さは、範囲ごとに「地からいちばん離れた画素」の輝度差を出して比べると、目で見比べるより確か。スマートライブラリの対象フォルダは
  `qooViewer.smartLibrary.store`(JSON の `folders`)を合成フォルダ 1 件に書き、`SmartLibrary/`・`MetadataCorpus/`・`qooMeta/`・キャッシュも退避する。
  コレクションは、ファイルブラウザで合成の本を選んで「ホーム」▸「コレクションを作成」で作れる(ファイル選択パネルを使わない)。旧ウェルカム画面は中央に
  履歴の名前が出るので、撮ったものを見る前に左上だけ切り出して元を消す。
- アイコン表示のキーは、項目を選んだあとの ⌘⌫・⌘[ と、**検索欄に文字を入れた状態の ⌘⌫(文字だけが消え、項目は残る)**を両方見る。
  2026-09-15 からアイコン表示はリストと同じく一覧の `keyDown` で受ける(焦点が一覧にあるときだけ届く)。**type-select は一覧に焦点があるときだけ**なので、
  打つ前に一覧の余白を 1 回クリックする。
## 名前の変更で打つ文字に空白を入れない
- **名前の変更で打つ文字に空白を入れない**(2026-09-15)。System Events の `keystroke` で空白を送ると日本語入力に切り替わり、続く文字が全角になり、
  Return は変換の確定に使われてアプリへ届かない(「Return で確定しない」とアプリの不具合に見えた)。空白の無い名前にし、Return の前にもう一度
  `key code 102`(英数)を送る。
## コンテナの Library/Logs/ は最初は無い
- **コンテナの `Library/Logs/` は最初は無い**(2026-09-15)。`#if DEBUG` の一時ログを `Data.write(to:)` で書くと黙って失敗するので、先に `mkdir -p` する。
## アイコン表示の確認で撮るのは一覧の内側だけ
- **アイコン表示の確認で撮るのは一覧の内側だけ**(ツリーのよく使う項目の名前を写さない。2026-12-05 までは帯のライブラリの名前も)。右ペインの左上から撮る範囲を
  固定した小さなスクリプトを作っておくと、座標の逆算(画像の px ÷ 縮小率 + 撮った範囲の左上)も毎回同じになる。
- ドラッグ&ドロップ(段階 4b): ドラッグは CGEvent(`leftMouseDown` → `leftMouseDragged` を 20ms 刻みで 30 回 → `leftMouseUp`)を
  `cghidEventTap` へ送る小さな Swift のプログラムで合成できる(qooViewer から他のアプリへのドラッグも Finder からのドラッグも同じ)。
## 修飾キーはマウスのイベントの flags に載せ、⌥ / ⌘ のキーの押し下げも送る
  **修飾キーはマウスのイベントの flags に載せ、⌥ / ⌘ のキーの押し下げも送る**。キーを離すイベントがボタンを離すイベントより先に処理されると
  `NSEvent.modifierFlags` は修飾なしを返す(アプリは離した瞬間のイベントから読むので通るが、判定のログを読むときに混乱する)。
  受け口の判定はコンテナの `tmp/` へのログで見た(SwiftUI の `dropUpdated` が `performDrop` の後にも届くのはこれで分かった)。
  Finder のウインドウは AppleScript で使い捨てボリュームを表示させ、アプリのウインドウと重ならない位置に置く。
## Finder はリスト表示にしてから掴む
  **Finder はリスト表示にしてから掴む**(2026-09-23)。`cliclick` の `dd:`/`dm:`/`du:` で Finder の**アイコン表示**の項目を掴んでも
  ドラッグが始まらず(Finder 側で選ばれるだけ、アイコンも動かない)、受け口の不具合に見えた。同じ手順でリスト表示の行からなら届いた。
  Finder の中身だけを撮る(サイドバーには実在の名前が並ぶ)。
## sips -Z N は長いほうの辺を N にする
- **`sips -Z N` は長いほうの辺を N にする**(2026-09-23)。縦長に撮った範囲を幅のつもりで縮めると縮小率を取り違え、座標を逆算した
  クリックが隣の項目(「すぐに削除…」のつもりで「名前を変更」)に当たった。縮小率は「縮めた画像の幅 ÷ 撮った範囲の幅(pt)」で毎回出す。
## クリックとキーを送る前に、毎回 qooViewer が最前面かを確かめる
- **クリックとキーを送る前に、毎回 qooViewer が最前面かを確かめる**(`System Events` の `bundle identifier of first process whose frontmost is true`。
  違えば打たずに止める)。2026-09-14、起動直後に送ったクリックが前にいた別のアプリのウインドウへ入った。
  `cliclick t:` は日本語のキー配列では文字を打てない。`keystroke` はかな入力になるので、編集欄に焦点があるうちに英数キー(`key code 102`)を送ってから打つ。
- 「置き換える」の起動時の復旧(段階 4b、2026-09-14。2026-12-26 からは 1.94 までの版が残した記録だけが相手): Debug のコンテナの `Application Support/FileOperations/replace-backups.json` に
  `[{"backupPath": …, "targetPath": …}]` を手で書き、使い捨てボリュームに `.qooViewer-replace-<任意>/<名前>` を作って起動する。
  終わったら**記録のフォルダごと消す**(残すと、外したボリュームを次の起動で探して警告が出る)。ロックは `chflags uchg` で掛ける。
  使い捨てボリュームの `.Trashes` はシェルから読めない(Permission denied)ので、ゴミ箱の中の状態は ⌘Z の結果で確かめる。
## ゴミ箱に触るプローブを一時フォルダで走らせない
  **ゴミ箱に触るプローブを一時フォルダで走らせない**(`NSWorkspace.recycle` は起動ボリュームなら本物の `~/.Trash` へ入れる)。
## サンドボックスの許可の有無を測るときは、Debug に残っている許可を先に疑う
- **サンドボックスの許可の有無を測るときは、Debug に残っている許可を先に疑う**(2026-09-14、Finder からのペーストの実測)。
  ① テストで作られた Debug の app(DerivedData)には Xcode が `com.apple.security.temporary-exception.files.absolute-path.read-only` = `/` を
  足している(`codesign -d --entitlements -` で見える)。`-derivedDataPath` を scratchpad にした素の `build` なら付かない。
  ② Debug の defaults の `qooViewer.grantedFolderBookmarks` に `/` の許可が入っていることがある(開発中に付けたもの)。控えてから `defaults delete`
  して起動し、終わったら `defaults import` で戻す。どちらも、プロセスへの判定を `sandbox_check(pid, "file-read-data", SANDBOX_FILTER_PATH, path)` を
  呼ぶ小さな C のプログラムで確かめてから測る(一度、両方が効いたまま「拡張の無い URL でも読める」と測ってしまった)。
  対照は「一度もペーストボードに載せていない同じボリュームのファイル」が拒否されること。
## 環境設定ウインドウを撮るときは、先に defaults で画面を選ぶ
- **環境設定ウインドウを撮るときは、先に defaults で画面を選ぶ**(2026-09-14、ツリーの自動展開の検証)。環境設定は前回の画面
  (`qooViewer.settings.selectedPane`)で開き、「フォルダのアクセス権」には許可したフォルダの実名が出る。アプリを終えた状態で
  `defaults write … qooViewer.settings.selectedPane fileBrowser` としてから起動して ⌘, で開く。キーは後始末の `defaults import` で戻る。
## Finder の挙動を写すときは、実物の Finder を同じ手順で操作して測る
- **Finder の挙動を写すときは、実物の Finder を同じ手順で操作して測る**(2026-09-14、一括リネーム)。使い捨てボリュームに合成名のファイルを置き、
  AppleScript で Finder のウインドウに表示・選択し、System Events でメニュー(1 件選択だと項目名が「“名前”を名称変更」に変わる)とシートを操作して、
  結果はシェルの `ls` と中身で対応を取る。**始める前に `com.apple.finder` の関係するキーを控え、終わったら書き戻す**(Finder は入力を覚える)。
  AX で欄に `set value` した値は例の行へ反映されないことがあるが、押した結果には使われる。文言と書式は Finder の
  `Resources/<言語>.lproj/*.strings`・`LocalizableMerged.strings` を `plutil -p` で読める(日付の書式 `DATE_FORMATTER1` はここにあった)。
  APFS は大文字小文字を区別しないので、`aA.txt` と `Aa.txt` を続けて作ると 1 つになる(測り間違えた)。

## 選ばれている行を左クリックしてから右クリックしない
- **選ばれている行を左クリックしてから右クリックしない**(2026-09-14、圧縮・展開の検証)。2 回目のクリックで名前の編集が始まり、右クリックのメニューが
  名前の欄の文字のメニュー(Google で検索・スペルと文法…)に変わる。選ばれていない行は右クリックだけで選ばれる。編集が始まってしまったら Esc を 2 回(メニュー・編集)。
## 書庫の日時は stat と unzip -l で突き合わせる
- **書庫の日時は `stat` と `unzip -l` で突き合わせる**(2026-09-14)。同じライブラリで書いて読み戻すテストは一致してしまい、ZIPFoundation が MS-DOS 形式の
  日時を UTC として扱う(9 時間ずれる)ことは実物の Finder の zip を展開して初めて見つかった。
## 空の本棚で起動すると Caches/<bundle id>/CollectionTiles/ が空になる
- **空の本棚で起動すると `Caches/<bundle id>/CollectionTiles/` が空になる**(2026-09-14、段階 7a の検証)。起動時の孤児の掃除が、ストアに無い
  コレクションのタイルを消す。表紙から作り直せるキャッシュなので戻さなくてよいが、控えと突き合わせるなら Caches も控えておく。
  ファイルブラウザの絵のキャッシュ(`FileBrowserThumbnails/`)は検証で作られるので、終わったら消す。
- 環境設定の右ペインを下まで送るには、AX で `scroll bar 1 of scroll area 1 of group 2 of splitter group 1 of group 1 of window "<画面名>"` の
  `value` を 1 にする。SwiftUI のボタンは AX の名前を持たないので、撮った画像から座標を出して `cliclick` で押す。
## 動画の絵(段階 7b、2026-09-14)は、実物のソースを CLI と一緒にコンパイルして先に測る
- **動画の絵(段階 7b、2026-09-14)は、実物のソースを CLI と一緒にコンパイルして先に測る**。`Services/FileBrowserThumbnails/` の
  `VideoThumbnailer.swift`・`AssetVideoThumbnailLoader.swift`・`RetaggedHEVCThumbnailLoader.swift`・`MediaContainerSniffer.swift`・`MatroskaDimensionReader.swift` と
  `Services/FileSystem/` の `FileSystem.swift`・`Execution.swift`・`FileAccess.swift`(2026-12-17 までは `Services/FileOperations/FileIO.swift`)を、`FileOperationError` だけを作り物にした `@main` のファイルと `swiftc -swift-version 6
  -enable-upcoming-feature NonisolatedNonsendingByDefault -parse-as-library` でまとめると、直接・QuickLook・再タグ付けの経路ごとの結果と時間が出る。
  合成の動画は `AVAssetWriter`(H.264 / HEVC、斜めの縞にすると縦横比の潰れと上下の反転が見える)。**`hev1` は HEVC の mp4 の `hvc1` の 4 バイトを
  書き換えるだけで再現する**。Matroska は ffmpeg が無くても、mp4 のサンプルを `AVAssetReaderTrackOutput(outputSettings: nil)` で読んで
  EBML(Info・Tracks(`V_MPEG4/ISO/AVC` + `avcC`)・Cluster の SimpleBlock)を手で組めば QLMedia が読む。qlmanage は応答しないことがあるので使わない。
  よく使う項目は defaults の `qooViewer.fileBrowser.favoriteLocations` に JSON(`[{"id","path"}]`)を `-data` で書けば、使い捨てボリュームのフォルダを
  「＋」のダイアログ無しで登録できる(読めるかは Debug に残っている許可しだい)。事前生成の進みは Caches の `FileBrowserThumbnails/` の枚数で見る。
## 場面で変わるメニュー項目(閉包を載せた NSMenuItem)は、実機で 1 回は押す
- **場面で変わるメニュー項目(閉包を載せた NSMenuItem)は、実機で 1 回は押す**(2026-09-14、段階 8)。組み立てと淡色の判定はテストで見られるが、
  押したときに閉包へ届くかはメニューを通らないと分からない。今回は action の名前が NSObject の `perform(_:)` とぶつかり、全部が無反応だった。
## 押した結果が画面に出ない操作(コレクションへの登録など)は、ストアを sqlite3 -readonly で読んで確かめる
  **押した結果が画面に出ない操作(コレクションへの登録など)は、ストアを `sqlite3 -readonly` で読んで確かめる**(`ZCOLLECTIONITEM` の `ZBOOKID`、`ZBOOKMETADATA`)。
  同じ仕組みの別の項目(「このアプリケーションで開く ▸ その他…」でパネルが出るか)と比べると、配線の問題か処理の問題かを 1 回で切り分けられる。
## 保存先を尋ねるパネル(NSOpenPanel)は、出たことだけ確かめて Esc で閉じる
- **保存先を尋ねるパネル(NSOpenPanel)は、出たことだけ確かめて Esc で閉じる**。撮った画像にはパネルに実在のフォルダ名が写りうるので、見ずに消す。
## ウインドウのタイトルは AX の name of windows で読める
- **ウインドウのタイトルは AX の `name of windows` で読める**(タブのうち前面のもの)。タブ全部の名前はタブバーを撮る。
## Debug のコンテナに実ストアの写しがあるまま起動しない
- **Debug のコンテナに実ストアの写しがあるまま起動しない**(2026-09-14、段階 8.5)。当時はホームの帯にライブラリの名前が出た ――
  今はコレクションの画面の左ペインにコレクショングループとコレクションの名前が並ぶので、なおさら。
  控えを取ったら `Application Support/` の `default.store*` と `com.qooProject.qooViewer.debug/` を退避してから起動する(上の「表紙の保管庫を残したまま起動しない」)。
## 環境設定の画面は、スイッチを押す前に撮って画面の名前を確かめる
- **環境設定の画面は、スイッチを押す前に撮って画面の名前を確かめる**(2026-09-14)。`defaults import` で `qooViewer.settings.selectedPane` が戻ると、
  次に開いたときは別の画面(「フォルダのアクセス権」)で開き、「ファイルブラウザ」の「読み取り専用」のスイッチの座標には、許可したフォルダの削除ボタンがある。
## 右クリックのメニューが開いたかは CGWindowListCopyWindowInfo で数える
- **右クリックのメニューが開いたかは `CGWindowListCopyWindowInfo` で数える**(qooViewer のウインドウが 1 枚増える)。撮った画像に何も写らないとき、
  メニューが出ていないのか撮る時機がずれたのかをこれで切り分けられる。System Events の `focused of windows` はキーのウインドウでも false を返すので、
  キーかどうかの判定には使えない(一度これで「キーでない」と誤診した)。
## クリックがどこに届いたかは、NSEvent.addLocalMonitorForEvents の中で event.window?.contentView?.hitTest(event.locationInWindow) をログに出す
- **クリックがどこに届いたかは、`NSEvent.addLocalMonitorForEvents` の中で `event.window?.contentView?.hitTest(event.locationInWindow)` をログに出す**
  (2026-09-14、段階 8.5。アイコン表示はこのとき SwiftUI だった)。アイコン表示の SwiftUI の右クリックでサブメニューを開いて閉じたあと、リストの右クリックが開かなくなった件は、これで
  「当たり先が表ではなく名前の欄になっていて、表の `rightMouseDown` / `menu(for:)` が呼ばれていない」と 1 回で分かった(docs/15「実機で見つけて直したもの」)。
  ログは `#if DEBUG` でコンテナの `Library/Logs/` へ書き、原因が分かったらコードもファイルも `Logs/` フォルダも消す。
## 利用者が Mac を使っている最中は、カーソルを動かす・画面を撮る検証をしない
- **利用者が Mac を使っている最中は、カーソルを動かす・画面を撮る検証をしない**(2026-09-14)。Debug を Xcode から動かしている最中に、
  検証用の再現アプリを開いてカーソルを動かし `screencapture -R` で撮ったところ、再現アプリのウインドウが利用者のウインドウの後ろに回っていて、
## 蔵書の実名が写った
  **蔵書の実名が写った**(すぐ削除)。その前にも、座標の範囲がウインドウの外へはみ出して別のアプリの文字が写った。先に `pgrep` で qooViewer と
  Xcode の実行を確かめ、動いていればコードの読みとビルドまでにして、画面での確認は利用者に頼む。撮るなら範囲をウインドウの内側に限り、
  撮る直前にそのウインドウが最前面か(`CGWindowListCopyWindowInfo` の並び順)を確かめる。
## SwiftUI の部品の振る舞いは、scratchpad の最小の再現アプリで一度に並べて測る
- **SwiftUI の部品の振る舞いは、scratchpad の最小の再現アプリで一度に並べて測る**。`.contextMenu` の中の `Menu` に `.disabled` が効かない件は、
  無効にする書き方を 10 通り並べたメニューを 2 回撮って決着した(`NSApplication` + `NSWindow` + `NSHostingView` を自前で立てて `./probe`)。
## 名前の編集の検証は、名前の文字の上をクリックする
- **名前の編集の検証は、名前の文字の上をクリックする**。行の左端(アイコン)をクリックしても編集は始まらないので、「始まらない」ことを確かめるときは
  必ず対照(始まるはずの条件で同じクリック)を先に取る(一度アイコンの上を押して「読み取り専用で始まらない」と誤って判定しかけた)。
## Finder は、ドロップを受けたり Finder のウインドウでマウスを押されたりすると前面に出る
- **Finder は、ドロップを受けたり Finder のウインドウでマウスを押されたりすると前面に出る**。続けて qooViewer へキーやクリックを送る前に `activate` し直す。
## 使い捨てボリュームが外れないときは lsof +D で持ち主を見る
- **使い捨てボリュームが外れないときは `lsof +D` で持ち主を見る**。ほかのアプリのサムネイルの拡張(書庫を読みに来る)が書庫を開いたままで、
  `hdiutil detach` が「リソースが使用中」になった。`-force` で外した。

## テスト中に出る虹色のカーソル

テストはこのアプリの中で走るので、テストの間は Debug 版のウインドウが出る。`@MainActor` のテストがメインスレッドを
次々に使うため、**そのウインドウはテストが終わるまで応答しない(虹色のカーソル)**。統合ログの
`spindump … qooViewer [<pid>]: spin` の時刻がテストの実行と重なり、`sample` のメインスレッドが `Runner._runTestCase`
なら、アプリの不具合ではない(2026-09-13 にユーザーの報告から確認)。

- そのウインドウが自分から共有の状態に触れないよう、`RuntimeEnvironment.isRunningTests` の間は止めてある
  (ホームは本棚で始める ―― 以前は Debug の設定がファイルブラウザだと実際のホームフォルダを読みに行っていた。音も鳴らさない)。
  アプリの起動時に何かを始める処理を足すときは、テスト中にも走ってよいかを決めること。
- テストの最中に `CGWindowListCopyWindowInfo` を回し続けたら、時間を測る `FileIOTests`(今の `FileSystemRunTests`)が 1 件落ちた(負荷で 22 秒)。
  テスト中のウインドウを観察するときは、測るテストと並べない。

## ネットワークの共有(SMB)へ書く操作の確かめ方(2026-12-26)

- 使い捨てボリュームでは出ない(隠しの印・更新日が「今」に戻る・`F_FULLFSYNC` が断られる)ので、**置く手順を変えたら実機の共有で確かめる**。
- 合成した名前のファイルだけを、共有の中に作った確認用のフォルダへ、コピー・移動(ファイルとフォルダ)・置き換え(ファイルとフォルダ)・名前の変更・
  圧縮・展開・書き出しの新規と上書きで置き、① 中身 ② 作成日と更新日 ③ 隠しの印(`ls -lO` の `hidden`)④ 残った仮の名前、を元と比べる。
- 素のスクリプト・サンドボックスの無い CLI では再現しない。Debug のアプリか、`app-sandbox` を付けた CLI で測る。

## テスト用の使い捨てボリューム

別ボリュームへの移動・exFAT の縮退経路・空き容量の検査は、起動ボリュームの一時フォルダでは確かめられない
(同一ボリュームの移動は rename、APFS のコピーはクローンで、バイトを運ぶ経路が通らない)。
`scripts/test/test-volumes.sh attach` が `/Volumes/qooViewerTest-{apfs,exfat,fat32,tiny}` を `-nobrowse` で付け、
`detach` が外してイメージを消す。スキーム qooViewer の Test の前後で自動で走るので、普段は意識しなくてよい。

- xcodebuild を途中で止める(kill)と Post-action が走らず残る。次の `attach` が最初に外すが、すぐ片付けるなら
  `scripts/test/test-volumes.sh detach`。
- テストを止めるときに `pkill -f` を使うなら、**Debug のテストホストだけに当たるパターンにする**
  (`qooViewer.app/Contents/MacOS/qooViewer` だけだと、`/Applications` の Release 版を開いていれば一緒に落とす)。
- 実機の検証(本を置いて開く)は従来どおり自分で作った使い捨てボリュームで行う(→「実物のアプリを外から操作する」)。
  テスト用の 4 本はテストが作業フォルダを作って消すので、手で物を置かない。

## 応答しないネットワークボリュームを作る

「到達できない共有でファイルに触るとスレッドが止まる」経路は、使い捨ての WebDAV で再現できる
(各機能が応答しない場所を飛ばすことは、テストの `StallTesting` で見ている → [02](../../docs/02-project-and-build.md)。ここは実物の OS の止まり方を見るとき。
`scripts/dev/webdav-server.py`。標準の `mount_webdav` だけで、管理者権限も追加のソフトも要らない)。

```bash
python3 scripts/dev/webdav-server.py <公開するフォルダ> 18089 &
/sbin/mount_webdav -S http://127.0.0.1:18089/ <マウント先>   # サンドボックスのアプリに触らせるなら、そのコンテナの tmp/ の中
kill -STOP <サーバのpid>    # ここから、まだ取得していないパスへの stat が 40〜90 秒止まる(alarm でも中断できない)
kill -CONT <サーバのpid>    # 解放。終わったら umount <マウント先>
```

## WebDAV は「無い」と分かった名前を覚える。
- **WebDAV は「無い」と分かった名前を覚える。** 一度サーバを再開して応答させたパスは、次に止めても
  すぐ返ってくる。比較するビルドごとに、まだ使っていない名前で打つこと(同じ名前で比べて「修正前も
  止まらない」という誤った結果を一度出した)。ボリュームの属性も数十秒は覚えているので、マウントの
  一覧の件は「止めてから40秒待って起動」で測った。
- 止まっているスレッドは `sample <pid> 2` の出力から `stat` / `getattrlist` を含むスタックを数え、
  キュー名(`com.apple.root.*.cooperative` = Swift Concurrency のプール、専用キューなら自分の名前)で
  どこが握っているかを見分ける。2026-09-13 の実測: 自動登録フォルダの欄に12文字打つと、修正前は
  プールの10本(このMacのコア数)すべてが止まり、修正後は専用キューの1本だけ。

## 描画経路の測り方

`NSHostingView` のレイヤーツリーを実測して、SwiftUI の補間設定が CALayer のどのフィルタに
対応するかを確かめました(`.medium` = `.low` = linear)。遅延デコードの直描きが最速でした。

## メニュー再構築の現行犯逮捕

macOS 26 でメニューが落ちる問題では、(1) `NSMenu` の変異(`setItemArray:`)をログに出す、
(2) 各 `@Published` の publish にプローブを仕込む、(3) 人工的な遅延を入れて「メニューを開いている
最中に publish が届く」状況を再現する、の3つで「App 直下の `@StateObject` の publish は全メニューを
作り直す」ことを突き止めました。`MenuBarMenuGate` と `AppStores`(publish しない箱)はその結果です。

## 7z のアクセス順を変えたとき

フォーク側の `sevenzip-bench`(`swift build -c release` → `.build/release/sevenzip-bench archive.7z
シナリオ`)と、`7zz` で作った scratchpad の複製で測ります。footprint は1プロセス1シナリオ。
qooViewer 側では**「ブロック先頭からのやり直し回数」**(`Archive.folderStreamRestartCount`)を
数えてください。前後交互のアクセスは禁物です(→ [11](../../docs/11-forked-dependencies.md))。

## 自動アップデートの実機の確かめ方

2026-10-10 に Sparkle の更新を実機で通したときの手順(結果は [10](../../docs/10-sandbox-and-security.md#実機での確認2026-10-10))。Sparkle の版を上げたとき・
Info.plist の Sparkle の設定や `AppUpdater` を変えたときは、これをもう一度通す。

1. **リポジトリの外で組む**: `git archive HEAD | tar -x -C <scratch>/src` に `Configurations/Local.xcconfig` を写し、そこでだけ次を変える。
   リポジトリのコードには試験用の抜け道を入れない。
   - Release のバンドル ID を `com.qooProject.qooViewer.sparkletest`(表示名「qooViewer SparkleTest」)へ。**普段使いのデータに触れないため**
     (Release のバンドル ID のままで作業中のビルドを動かさない。→ [06](../../docs/06-persistence.md))。
   - `SUFeedURL` を `http://127.0.0.1:<port>/appcast.xml`、`SUPublicEDKey` を使い捨ての鍵の公開鍵に。
   - `UpdaterConfiguration.validate` の HTTPS の判定に `|| (scheme == "http" && host == "127.0.0.1")` を足す(ATS は IP アドレスへの接続には
     効かないので、Sparkle の Downloader はそのまま取りに行ける)。
2. **使い捨ての鍵**: CryptoKit の `Curve25519.Signing.PrivateKey()` の `rawRepresentation` の base64 がそのまま Sparkle の鍵ファイルの形
   (`--ed-key-file` で使える)。**本物の鍵(キーチェーンの `qooProject`)では試験の物に署名しない。**
3. `xcodebuild archive … MARKETING_VERSION=1.82` と `1.83` の 2 つを組み、1.83 を `ditto -c -k --sequesterRsrc --keepParent` で zip に、
   `generate_appcast --ed-key-file … --download-url-prefix http://127.0.0.1:<port>/ --embed-release-notes` で appcast を作る。
   `python3 -I -m http.server <port> --bind 127.0.0.1` で配る。
4. 1.82 の .app を書ける場所に置いて `open` し、System Events の AX だけで操作する(**キー入力は送らない**)。アプリはバンドル ID で
   特定する(プロセス名は普段使いと同じ「qooViewer」)。メニューの「アップデートを確認…」は `menu bar item 2` のメニューの項目を名前で
   `click`、Sparkle のボタンは名前で `AXPress`(「アップデートをインストール」「インストールして再起動」「アップデートを中止」)。
   更新のウインドウだけを撮るなら、`CGWindowListCopyWindowInfo` で番号を引いて `screencapture -l <番号>`(メインのウインドウは撮らない)。
5. 確かめる: ディスクの .app の版、`codesign --verify --deep --strict`、`xattr -lr` に quarantine が無いこと、起動し直したかどうか、
   Sparkle のログ(`/usr/bin/log show --info --predicate 'subsystem == "org.sparkle-project.Sparkle"'`。展開前の署名の確かめは
   Autoupdate のプロセスに出る)。自動でインストールは、コンテナの defaults
   (`~/Library/Containers/<id>/Data/Library/Preferences/<id>`)に `qooViewer.pref.installsUpdatesAutomatically = YES` と古い `SULastCheckTime` を
   書いてから起動し、何も押さずに終了させる。
6. 片付け: アプリを終了 → サーバーを止める → `lsregister -u` で試験の .app の登録を外す → 試験の .app・鍵・コンテナ
   (`~/Library/Containers/<id>`)・`~/Library/Caches/<id>`・`~/Library/Application Scripts/<id>` を消す。

## StackNest の本の実機の確かめ方

StackNest の本(→ [10「StackNest の本と通信」](../../docs/10-sandbox-and-security.md#stacknest-の本と通信))の扱いを変えたら、**本が出る場所をすべて**目で
確かめる(2026-10-18: 記録を残さない扱いへ変えたとき、サイドパネルの下段の本の中身ブラウザが出ない状態を、テストも制御口の確認も
通ったまま見過ごし、利用者に実機を見せて初めて分かった。変えたつもりの所だけでなく、「そのまま動くはず」の所も見る)。
2026-12-28 に、同じ場所が `ContentView` の条件の書き換えでもう一度出なくなった(部品の試験は通っていた)。いまは 1〜3 の並ぶもの・題・
ツールバーの淡色を、本の種類ごとに `BookWindowSurfaceTests` が本物の画面で見る([02「画面を組み立てる試験」](../../docs/02-project-and-build.md#画面を組み立てる試験))。
見た目(外観・色・配置)、メニューバー、右クリック、通信は、いまも目で見る。

## 道具
- **道具**: `scripts/dev/fake-stacknest.py`(本の API の作り物。`serve` で待ち受け、`reference` で参照ファイルを書く。`--progress-status 401` で
  書き戻しの失敗、`--hang` で応答しない StackNest、`reference --expired` で期限切れ)。参照ファイルは Debug のコンテナの `tmp/` の下に置き
  (サンドボックスの外のファイルは開けない)、制御口の `open … --via finder`(Finder・Dock から渡されたのと同じ入口)で開く。普通の本を
  比べる相手として一緒に開く(`qooViewerTests/Fixtures/zip` の書庫を写す)。始める前に Debug の保存データと設定の写しを取り、終わったら戻す
  (「実物のアプリを外から操作する」)。
## 読み方
- **読み方**: 状態は制御口の `state`(題・ページ・`leavesNoRecord`)。**メニューバーの淡色は AX で読む** ―― 制御口の `menu` は、本を開いた
  ウインドウを前面・キーにしても本に依る項目を淡色と返した(2026-10-18 実測。普通の本でも同じだったので、比べる相手を必ず読む)。
  前面に出すのは `osascript -e 'tell application id "com.qooProject.qooViewer.debug" to activate'`(制御口の `focusWindow` だけでは、隠して
  起動したアプリは前面にならない)。見た目はそのウインドウだけを `screencapture -x -o -l<ウインドウ番号>` で撮って見る(ホームの窓は撮らない)。
## 見る所
- **見る所**(普通の本・StackNest の本・シークレットウインドウの StackNest の本で):
  1. ビューア: タイトル「(StackNest) 題名」/「(シークレット) (StackNest) 題名」、外観がシークレットの揃い、開いたときのトースト、開くページが
     `startPage`、ツールバーの前の本・次の本が淡色、右クリック(本の移動・Finder・ファイルブラウザ・コレクション・本の書き出し・ブックマーク・
     レイアウトの項目)、「情報を見る」の場所が「StackNest」、キーの「次の本へ」が理由のトースト
  2. メニューバー: ファイル(同じフォルダのファイルを開く・Finder で表示・ファイルブラウザで表示・コレクションに登録)、移動(前の本へ・次の本へ)、
     編集とブックマークの書き込みの項目
  3. サイドパネルの全モード: ブラウザ(上段は見た目どおりで一覧の場所に理由・ボタンと絞り込みが淡色、下段はページの一覧・今のページの強調・
     押すとそのページへ)、ブックマーク、履歴(StackNest の本は、開き直しの券の付いたものだけが題名で増える。右クリックの Finder が淡色)、ページ(右クリックの Finder が淡色)、リソース(StackNest のページ)
  4. ページ一覧(サムネイルグリッド)の右クリック、画像の書き出し(形式が中身どおり)
  5. 閉じた後のホーム: 「直前の本へ戻る」が淡色で理由のツールチップ、履歴の吹き出しには券の付いた本だけが出る。選ぶと、StackNest が
     起動中でも終了中でも開く(券は渡した先のアプリにだけ効くので、Debug 版で試すなら Debug 版へ渡し直しておく)
  6. 通信: 作り物のログで、普通の窓では読書位置の POST がある・シークレットウインドウでは無い、終了(⌘Q 相当の `quit`)で送り切る、
     失敗(401・期限切れ・応答しない)の知らせ
  7. 保存データ: DB(`ZBOOKREADINGSTATE`・`ZBOOKMARK`・`ZBOOKLAYOUTSETTINGS`・`ZBOOKMETADATA`)にその本の行が無い
## 速さ
- **速さ**(2026-10-19): 同じ本を直接開いた場合と、StackNest から渡された場合を比べる。StackNest は GitHub から clone した Debug ビルドを
  試験用の bundle id・使い捨てのライブラリで動かし(利用者の StackNest の設定とライブラリには触れない)、遠い StackNest の代わりに
  `fake-stacknest.py serve --page-delay-ms 300 --image <実物の大きさの JPEG>` を使う(ログの時刻で、要求が出た時刻と返し終えた時刻が分かる)。
  ビューアの側は、見開きを出した時刻・サムネイルの所要・門の待ちを `os_log` に出す一時的な計測を入れて `log stream --style ndjson` で読み、
  制御口の受け口(inbox)へ頼みを直接置いて 33〜100 ms おきに送る(1 回ずつ `qoo-debug-control.py` を起こすと Python の起動が混ざる)。
  計測は入れたままにしない。結果(200 ページ・1 枚 0.9 MB の本、見開き、温まった状態。単位 ms):

  | 操作 | 直接 | 手元の StackNest | 往復 300 ms |
  |---|---|---|---|
  | 開く(最初の見開きまで) | 49〜70 | 68〜137 | 370〜550 |
  | ふつうのページ送り(先読み済み) | 16 | 16〜18 | 15〜16 |
  | 先読みの外へ飛ぶ | 36〜42 | 46〜56(初めてのページは 100〜170) | 340〜360 |
  | キーを 30 回続けて押す(最後のキーから着地まで) | 8 | 8 前後 | 480〜580 |
  | 100 ms おきに 11 回飛ぶ(最後から表示まで) | 23〜27 | 29〜35 | 360〜370 |
  | ページ一覧の 20 枚目のサムネイル | 80〜94 | 111〜114 | 1700 |

  往復 300 ms の列の主な待ちは、直す前は「通過するページを 1 枚ずつ待つ」(30 回押して 12.6 秒)・「相方を 1 枚目の後に頼む」・「通り過ぎた
  ページが門の枠を握る」(11 回飛んで 1.3 秒)だった(→ 10「ページ送りの待ち」)。見開きで書き戻すのは左右に関わらず組の番号の小さい
  ほう(1 枚目。StackNest 自身のビューアと同じ)で、閉じて開き直すと同じ組で開く(1 ページずらした組も、ずらした位置で開く)。

## 書き出しの検証

## 往復そのものは qooViewerTests が見ています
- **往復そのものは `qooViewerTests` が見ています**(`CbzExportTests` / `EpubExportTests` /
  `PDFExportTests`。書き出す → 読み込み側で開き直す → 中身の番号で並びを追う。
  → [02](../../docs/02-project-and-build.md#テストターゲットqooviewertests))。書式が仕様に合っているかは
  CI が EPUBCheck と ComicInfo v2.0 の XSD で見ます(`scripts/ci/validate-exports.sh`)。
  手元で同じことをするなら、テストを結果バンドル付きで走らせてからスクリプトへ渡します:

  ```sh
  xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
    -destination 'platform=macOS' -resultBundlePath /tmp/Tests.xcresult test
  EPUBCHECK_JAR=~/epubcheck/epubcheck.jar scripts/ci/validate-exports.sh /tmp/Tests.xcresult
  ```

- 実物の Exporter(`EpubExporter` / `PDFExporter` / `CbzExporter` は nonisolated で UI に依存しない)
  を SwiftPM のコマンドラインツールへ取り込めば、CLI から動かして出力を検証できます。
- EPUB は Kindle Previewer 3 の CLI と、同梱の JRE + EPUBCheck で検査します(`dc:language` の
  `und` と `group-position` の非数値は、この検査で見つかった)。
- 生成物は `unzip -l`、`xmllint`、`qpdf --check` などで中身を確認します。

## 用語と形を揃える

UI の文言は用語表(→ [01](../../docs/01-overview.md#用語表))、一覧ウインドウは共通の形
(→ [09](../../docs/09-ui-and-windows.md#一覧ウインドウの共通の形))に照らして確認します。
すりガラスの面に文字を足したら「ライト外観+黒 100%」「ダーク外観+白 100%」で見ます。

## git の扱い

コミット・プッシュ・履歴の書き換えは、その変更について明示的に指示があるときだけ行います。
方法が複数あるときは選んでもらいます。

## スキルの決まりの理由(2027-01-01)
- **安全側の定義(triage-review 4)**: 終了時に、許可の無いフォルダを自動登録フォルダとして書いた。「本が消えないので安全」と答えたが、動いていた前のフォルダが、動かないフォルダに置き換わっていた(利用者の指摘)。
- **変える前と比べる(after-change 2)**: 上の動きは直しが生んだもので、作った時点で気付いていながら「許可し直しが要ることがある」と注意書きだけで報告し、次のレビューで指摘になった。
- **疑いを確かめる(investigate)**: 終了の直後に残らない疑い3件を「未確認」のまま何度も報告した。調べると数分の使い捨てのテストで決着し、1件(規則の保存)は60回中60回起きる不具合だった。
- **テストの書き方(run-tests)**: `WindowAccessor` は載っているウインドウをメインの次の順番で覚えるので、すぐ閉じると閉じた知らせを取りこぼす(3回中3回)。1回回しても、まだ載っていなければ nil のまま覚え損ね、10回中2回は取りこぼした(載ったときにも知らせる形に直した。2027-01-01)。打ってから順番を譲ると、並んで走るテストが別の窓の欄に焦点を入れたときに、こちらの編集も終わる(焦点の枠の部品がアプリに1つのため)。許可を尋ねる `syncFolderIsAccessible` は起動の仕事の中でつながるので、テストでは常に「許可あり」になり、直したコードが落ちた。
