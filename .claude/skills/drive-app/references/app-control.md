# 実物のアプリを外から操作する

始める前に「操作の決まり」を読む。頼みの表と「操作の癖」は、使うものだけを引く。

## 操作の決まり

- **相手は Debug ビルドだけ。** コンテナと `defaults` のドメインは `com.qooProject.qooViewer.debug`(docs/02)。
- **キー入力を送らない。** System Events の `keystroke`・`key code` は、その時の最前面のアプリへ届く(VS Code へ届いた)。欄は
  `set value of text field … of sheet 1 of window 1`、ボタンは `perform action "AXPress"`、メニューは `click menu item` と、プロセスを名指しする
  AX の操作で進める。どうしてもキーが要るときは、`focusWindow` で窓をキーにしてから `CGEvent.postToPid` で送る。
- **ファイル選択パネルと TCC の確認は自動で操作しない。** パネルは出たことだけ確かめて Esc で閉じる。
- **利用者が Mac を使っている間は、カーソルを動かす・撮る検証をしない**(Xcode から Debug を動かしている間も)。先に `pgrep` で確かめる。
- **クリックの前に毎回、qooViewer が最前面かを確かめる。** 違えば止める(別のアプリへ入ったことがある)。撮る範囲はウインドウの内側に限る。
- **起動の前に、保存データを控えて退避する。** Debug のコンテナにも実蔵書の名前が入っていることがある。アプリを終え、`Application Support/` の
  `default.store{,-shm,-wal}`・`com.qooProject.qooViewer.debug/`(表紙の保管庫)・`SmartLibrary/`・`MetadataCorpus/`・`qooMeta/`・`FileOperations/` と
  `Caches/com.qooProject.qooViewer.debug/` を `cp -Rp` で控え、同じ場所で改名して空の本棚で起動する。**ストアだけを退避しない**
  (起動時の掃除が、残した表紙を `.orphaned/` へ移す)。本は使い捨てボリュームに合成名で置く。
- **読み取りは制御口を先に使う。** `open -g -j <app>`(場所は `xcodebuild … -showBuildSettings` の `BUILT_PRODUCTS_DIR`)で隠して起動すれば、画面に何も出さずに状態を読める。
- **見た目は撮って自分の目で見る。** 色・縁取り・1 フレームの乱れは制御口では分からない。`screencapture -R` を使う。一瞬だけ出る窓は
  `CGWindowListCopyWindowInfo` で見る。
- **人の手に頼むもの**: ドラッグ・ホイール・トラックパッドの実物。`postToPid` のスクロールは窓へ届かない。
- **戻す**: 終えてから、控えた物を戻して `cmp` で一致を見る。`defaults import` は増えたキーを消さないので、`delete` してから突き合わせる。
  検証で残った `Caches/.../BookPageLists/*.json` も消す。
- シークレットの窓で開けば、履歴・読書位置は残らない。スマートライブラリの束だけは、シークレットの窓では集まらないので通常の窓で行う。

## 制御口の頼み

`scripts/dev/qoo-debug-control.py`(アプリの側は `App/DebugControlPort.swift`)。どれも既存の入口を通す。`wait-ready`・`state`・`menu`・
`open PATH [--via finder]` のほかは `send <頼み> '<JSON>'`。「窓」の列が ○ のものは `windowNumber` を取り、省くと前面の窓。必須は、省けないもの。
置き場所はコンテナの `tmp/qooViewer-debug-control/`(署名していない CI のビルドでは `$(getconf DARWIN_USER_TEMP_DIR)`。`QOO_DEBUG_CONTROL_DIR` で変える)。

**全体・窓**

| 頼み | 引数 | 窓 | すること・返すもの |
|---|---|---|---|
| `state` | | | 窓ごとの題・枠・タブの組・ホームのモード・本(id・ページ・表示)・`viewerNotice`、機能の ON/OFF、`openBookIDs`、`liveInstances` |
| `ping` / `nudge` / `quit` | | | pid / 空のイベントと描き直し(解放を数える前に送る)/ 終了 |
| `newWindow` | `private` | | 新しい窓 |
| `focusWindow` / `closeWindow` / `selectTab` | | 必須 | 前に出してキーにする / 閉じる / そのタブを選ぶ |
| `setMiniaturized` / `resizeWindow` | `value` / `width`・`height` | 必須 | しまう・戻す / 左上を保って大きさを変える |
| `mergeAllWindows` | | ○ | タブにまとめる。シークレットの窓どうしは名指しする |
| `contextClick` | `x`・`y`(内容の左上から) | 必須 | 右クリックメニューを開く |
| `setPreference` | `key`・`value` | | `libraryFeatureEnabled`・`fileBrowserFeatureEnabled`・`smartLibraryFeatureEnabled`・`fileBrowserReadOnly`・`fileBrowserShowsNetwork` |
| `menu` / `performMenuItem` | `path`(表示言語の題の列)・`occurrence`(同じ題の何番目か、0 から) | | メニューの木 / 項目を選ぶ(淡色なら断る) |

**本**

| 頼み | 引数 | 窓 | すること・返すもの |
|---|---|---|---|
| `open` | `path`・`via`(`finder` / `windowNumber`) | `via` で | `finder` は Finder から渡したのと同じ入口。窓を名指しするなら `send open` で送る |
| `closeBook` | | ○ | 本を閉じる |
| `perform` / `jumpToPage` | `action`(`ViewerAction` の rawValue)/ `index` | ○ | 操作 / ページへ移る |
| `setPageLayout` | `index`・`state`(`clear` で消す) | ○ | 今のページを動かさずに保存データへ書く。記録する本だけ |
| `secretFolder` | `path`・`add` | | シークレットフォルダの出し入れ。答えは `listed` |
| `metadataReveal` | `bookID` | | 「メタデータの編集…」の頼み |

**ホーム・サイドパネル**

| 頼み | 引数 | 窓 | すること・返すもの |
|---|---|---|---|
| `selectHomeMode` | `mode` | ○ | ホームのモード |
| `setSidePanel` | `mode`・`hidden` | ○ | サイドパネルのモードと「隠す」。本を開いた窓でだけ出る |
| `sidePanelFolder` | `action`(`back` / `forward` / `up` / `into`+`path` / `reload`)・`scrollToY` | ○ | 上段 |
| `bookContents` | `action`(`back` / `forward` / `up` / `into`+`index`)・`scrollToY` | ○ | 下段 |
| `smartLibraryGrid` | `grouping`・`openGroup`・`exitGroup`・`viewMode`・`shelf`(-1 は「すべての本」)・`click`・`scrollToY` | ○ | 束・一覧。`itemIDs` も返す |
| `scrollProbe` | `name` | | 一覧の見え方。`pageListPanel`・`sidePanelPages`・`smartLibraryList`・`fileBrowserTree`・`metadataTable`・`log`。出ていなければ null |
| `probeAction` | `name`・`value` | | `sidePanelPages.click` / `sidePanelPages.scrollTo` / `bookContents.click`(行)、`sidePanelFolder.openFromList`(パス) |

**ファイルブラウザ**

| 頼み | 引数 | 窓 | すること・返すもの |
|---|---|---|---|
| `fileBrowserNavigate` / `fileBrowserGo` | `path` / `direction`(`back` / `forward` / `up`) | ○ | 移る |
| `fileBrowserSelect` / `fileBrowserOpen` | `paths` | ○ | 選ぶ / ダブルクリックと同じ |
| `fileBrowserViewMode` | `mode`(`list` / `icons`) | ○ | 表示形式 |
| `fileBrowserArrangement` | `sortKey`・`sortDirection`・`showsHiddenFiles`・`iconSize` | ○ | 並び。省いたものは変えず、今の値を返す |
| `fileBrowserListGeometry` | `scrollToY` | ○ | スクロール位置・見えている範囲・選んだ項目の行番号(`selected`)と縦位置(0 が上端、1 が下端)。パスは返さない |
| `fileBrowserFocus` | `pane`(`tree`、ほかは一覧) | ○ | 焦点の移動 |
| `fileBrowserContextMenu` | `path`・`kind`(`folder` / `file` / `tree`)・`isVolume` | ○ | 右クリックメニューの題・淡色(`isEnabled`)・⌥ の項目 |
| `fileBrowserMenuCommand` | `command`・`path`・`kind` | ○ | その項目を選ぶ。開く系だけ |
| `setFileBrowserOpenActions` | `imageFolder`・`imageFile` | | 環境設定「画像フォルダを開くとき」「画像ファイルを開くとき」 |
| `fileBrowserTransfer` | `paths`・`to`・`move` | 前面だけ | コピー・移動。**先に `setPreference` で `fileBrowserReadOnly` を false に**(既定はオンで、書く操作は何もしない) |
| `fileBrowserRename` / `fileBrowserDelete` | `path`・`name` / `paths`・`immediately` | 前面だけ | 改名 / 削除。同じく先にオフにする |
| `showGoToFolder` / `promptRows` | | 前面だけ / なし | 「フォルダへ移動」を出す / 出ている問い合わせの行の数 |

**合成データ**

| 頼み | 引数 | すること・返すもの |
|---|---|---|
| `createCollection` | `library`・`name`・`paths`・`syncFolder` | コレクショングループとコレクションを作る |
| `collectionSync` | `library`・`deleteLibrary` | 同期の確認の一覧の数。`deleteLibrary` でグループごと消す |
| `folderAccess` | `add`・`remove`・`path` | フォルダの許可の様子 |
| `makeGrantBookmark` | `path` | 許可のブックマークをアプリに作らせ、base64 で返す(外で作ったものは解けない) |
| `rememberExportFolder` | `format`・`path` | 本の書き出しの「決まったフォルダ」を覚えさせる |

## 操作の癖

- **スリープとロック**: `caffeinate -d -i -t 1800` だけではロックされた。`caffeinate -u -t 2` を 20 秒おきに足す。
- **制御口**: `--timeout` は頼みの名前の前に置く。返事の中身は `result` の下。隠して起動すると、窓が `windows` に出ないことがある
  (`contentWindowCount` は数える)。自作の Python から使うときは、コマンド行に `# qoo-debug-control` を添える。
- **一覧の寸法**は次の実測で更新されるので、落ち着くまで読み直す。端の項目は中央まで寄らないので、「中央付近」は一覧の中ほどの項目で見る。
- **メニューの淡色**: アプリが前面にいないと全部淡色に見え、`menu` は今の状態を映さないことがある。`osascript … to activate` と `focusWindow` の後で
  AX で読む。AX でその項目を一度読むと SwiftUI がメニューを組み直し、その後の `menu`・`performMenuItem` は今の形になる。
- **右クリックメニュー**は、開いている間アプリが応答しない(制御口の頼みも待たされる)。閉じる手順(`AXCancel`)を先に用意する。System Events の
  `menu 1` で見えなければ、AXUIElement でアプリの直下の AXMenu を辿る。プロセスを名指しした CGEvent の右クリックは窓に届かない。
- **AX**: System Events が SwiftUI の窓の子を 0 と答えることがある(macOS 27)。AXUIElement を直に使えば読める。窓は一番大きいものを選ぶ
  (先頭はツールチップのことがある)。欄は `AXFocused` → `AXValue` の順(焦点なしでは値が届かない)。`click at` は AXPress なので NSEvent の
  モニタに届かない。環境設定のスイッチは AX で動かないので、`defaults write` を使う。`runModal` を出すボタンの AXPress は、ハングに見える。
  AppleScript の `quit` は、シートが付いていると -128 で断られる。`set frontmost` は窓が無いと効かないので、`frontmost` を読んで確かめる。
  Dock からの再オープンは、Dock タイルを AX でクリックする。
- **クリックの合成**: CGEvent は `mouseEventClickState` を 1 に、`flags` を毎回明示する。`cliclick` の `c:` / `du:` は「離す」が 1 割ほど消える。
  ホイールは、ページ送りなら `units: .pixel`(±30)、物理マウスだけの処理なら `.line`。Finder からのドラッグは、Finder を前面にして、
  リスト表示の行から 1 回の cliclick の中で `dd` → `dm` 数回 → `du`。
- **長い操作が要るとき**は、12 GB ほどのファイルをボリューム間でコピーする(同じ APFS の中は一瞬)。
- **戻すとき**: 窓の枠は終了時に上書きされるので、終えてから戻す。シークレットの窓で選んだホームのモードも次の起動へ持ち越されるので、起動のたびに
  `qooViewer.welcome.mode` を書き直す。左ペインの幅は、起動前に `qooViewer.welcome.leftPaneWidth` を書く。
- **閉じた後のリーク**は `state` の `liveInstances` で数える(`AppState`・`ViewerViewModel`・`PageLoader`・`BookLayoutEditorViewModel`)。後ろのタブを
  閉じたときだけ、その窓の `AppState` が残りのタブを閉じるまで 1 つ残る。
- アプリを終わらせた相手は、統合ログの `process == "launchd" AND eventMessage CONTAINS "exited due to"` の「sent by」で分かる。
