# 実機操作の癖と罠

`.claude/skills/drive-app/references/driving.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

手順と制御口の頼みの一覧は `.claude/skills/drive-app/references/app-control.md`。ここには、そこに無い癖だけを置く。

## スリープとロック
- `caffeinate` 1本では足りない(動いていたのにロックされた)。`caffeinate -d -i -t 1800 &` に加え、`while …; do caffeinate -u -t 2; sleep 20; done` を裏に置く。最初に張り、最後の実機作業の後に両方止める。
- 各段の前に `ioreg -n Root -d1 -a` の `CGSSessionScreenIsLocked` を見て、ロック中なら止まる。

## 制御口(scripts/dev/qoo-debug-control.py)
- `--timeout` は親の引数: `qoo-debug-control.py --timeout 60 wait-ready`
- 返事は `{"id","ok","result"}`。中身は `result` の下。
- メニューの淡色は `menu` でなく AX で読む。押す前に AX でその項目を1度読むと、中身が今の形になる。
- 隠して起動すると、窓が `windows` に出ないことがある(`contentWindowCount` は数える)。
- 自作の Python から使うときは、コマンド行に `# qoo-debug-control` を添える(見張りが起動をコマンドの文字列で見分けるため)。
- メニューが開いている間は返事が来ない。閉じる手順を先に用意する。

## AX
- System Events が SwiftUI の窓の子を0と答えることがある(macOS 27)。AXUIElement を直に使う小さな Swift の道具なら読める。窓は一番大きいものを選ぶ(先頭はツールチップのことがある)。
- 欄は `AXFocused` → `AXValue` の順。焦点なしで値を入れても、バインディングに届かない。
- 要素は序数でなく、役割と属性で特定する。押す前に期待の状態を読み返す。
- 部品の多い画面で `entire contents` を取ると数分かかる。遅いときは `sample` でメインが暇かを見る。
- `click at` は AXPress であって本物のクリックではない。NSEvent のモニタには届かない。
- 環境設定のスイッチは AX で動かない。画面内へスクロールし、座標が窓の中かを確かめてから HID のクリック。設定は `defaults write` のほうが早い。
- `runModal` を出すボタンを AXPress すると、ハングに見える。実クリックで押す。
- AppleScript の `quit` は、シートが付いていると -128 で断られる。

## 合成した入力
- クリックは自作の CGEvent(移動 → 押す → 待つ → 離す)を使う。`mouseEventClickState` を 1 に、`flags` を毎回明示する。無いと SwiftUI のボタンが反応しない、⌘ が残る。
- `cliclick` の `c:` / `du:` は、アプリを前に出すクリックで「離す」が1割ほど消え、一覧が止まって見える。離すを1つ投げると戻る。ホバー(`m:`)と右クリック(`rc:`)には使える。
- ホイールは、ページ送りの確認なら `units: .pixel`(±30)、物理マウスだけの処理なら `.line`。
- Finder からのドラッグは、リスト表示の行から、1回の cliclick の中で `dd` → `dm` 数回 → `du`。先に Finder を前面にする。
- 右クリックメニューは System Events から辿れない。制御口の `contextClick` か、AXUIElement でアプリ直下の AXMenu を読む。

## 撮る
- `screencapture -l<窓番号>` は、シートやメニューを指定しても親の窓ごと写る。必ずその枠で切り取り、切り取る前の画像は読まずに消す。
- 撮る前に、窓の題が合成名か、ホームの本の数が期待どおりかを AX か `state` で確かめる。DB を空にしても、スマートライブラリの対象フォルダは環境設定の側に残る。
- 切り替わった後に何が出るかまで考えて範囲を決める。ホームの帯にはライブラリの名前が並ぶ。

## ファイルブラウザ(使い捨てボリューム)
- Debug のコンテナに `/` の許可があれば、`hdiutil` のボリュームはダイアログ無しで読める。
- 終了中に `defaults` で `qooViewer.fileBrowser.favoriteLocations`(合成フォルダ1件)・`startupLocation`・`lastFolderPath`・`qooViewer.welcome.mode=browser` を書いて起動する。パスは `-string` で書く。
- 長い操作が要るなら、12 GB ほどのファイルをボリューム間でコピーする(同じ APFS の中は一瞬)。

## 保存データを戻す
- `defaults import` は増えたキーを消さない。控えに無いキーは `defaults delete` し、もう一度 export して差分ゼロを確かめる。
- 窓の枠は終了時に上書きされるので、終えてから戻す。
- シークレットの窓で選んだホームのモードも次の起動へ持ち越され、通常の窓がそのモードで開いて書き込む。起動し直すたびに `qooViewer.welcome.mode` を設定し直す。

## ログ
- 統合ログは `/usr/bin/log show --info --debug`。アプリを終わらせた相手は `process == "launchd" AND eventMessage CONTAINS "exited due to"` の「sent by」で分かる。
- `NSLog` は統合ログに出ない。コンテナの `Data/Library/Logs/` へ書く。
