# 測り方

当たる節だけを読む。実物のアプリを動かすものは、先にスキル drive-app の「動かす前」を通す。

## 画面を撮って確かめる(テストホストの中で)
- `NSHostingView` をウインドウに載せ、`cacheDisplay(in:to:)` で撮る。`ImageRenderer` は `ScrollView` の中身を描かない。
- 表示言語と明暗は `.environment(\.locale, …)`・`.environment(\.colorScheme, …)` で振る。すりガラスの面は「ライト外観+黒 100%」「ダーク外観+白 100%」で見る。
- 出力はコンテナの `Caches` へ。撮影用のテストは、確認が済んだら消す。
- SwiftUI の部品だけを測るなら、`NSApplication` + `NSHostingView` の最小のプログラムを scratchpad に作り、書き方を並べて一度に測る。

## サンドボックスの許可
テストホストと Debug では測れない(Xcode が `/` の読み取りの例外を足す)。Release と同じ権限の使い捨てのアプリを作る。
1. `swiftc` で作り、`.app` に `LSUIElement` と `CFBundleDocumentTypes`(`public.item` / `public.folder`、`LSHandlerRank = None`、役割 `Viewer`)を書く。
   sandbox + `files.user-selected.read-write`・hardened runtime・Local.xcconfig の Team の開発用の証明書で署名する。bundle id は別にする。
2. `open -n -g -j -W --stdout 出力 -a App 対象 --args …` で渡すと、パネル無しで利用者の操作と同じ許可が付く。1 回に 1 種類だけ渡す。
3. 許可の中・外(隣のファイル)・ファイル 1 個の許可・bookmark の `startAccessing` の前と中と後を測る。対照はサンドボックスの外の同じ読み取り。
   調査用のフォルダの外のパスは、件数だけ出す。Finder のタグを真似るなら、xattr だけでなく `FinderInfo` の色も入れる。
4. 片付け: `tccutil reset`(登録を消す前に)→ `lsregister -u` → `Containers` と `Application Scripts`。触ったボリュームの直下の mtime は `touch -mt` で戻す。
   Finder の設定は `defaults export` の控えと比べ、一致するまで控えを消さない。

## ファイルの同定
結論は docs/06「移動・リネームへの追従」と docs/10。サンドボックスの中(テストホスト)で測る。
- `hdiutil create -size 10m -fs APFS -volname X -quiet X.dmg` → `attach -nobrowse` → `stat -f "st_dev=%d st_ino=%i"` → `detach`。`-quiet` の detach は
  失敗しても黙るので、`mount` で外れたことを確かめる。イメージの索引は無効(`mdutil -i on` は sudo 無しで通る)。
- `st_dev` と `volumeIdentifierKey` はマウント順で変わる。ボリュームの同定は `volumeUUIDString`。
- 未接続のボリュームの代わりにイメージは使えない(パスに触ると再マウントされる)。
- ブックマークの解決の失敗の理由は、オプション無しで解き直さないと分からない。

## メモリ
- `task_vm_info.phys_footprint` を測り、`vmmap` で内訳を見る。画面と共有されたページ画像は含まない(リソースモニタの「メモリ」は足した値)。
- malloc の大きなブロックは解放しても footprint が戻らない(mmap は戻る)。ImageIO のサムネイルは purgeable。
- リソースモニタで見るのは、「内訳の無いメモリ」が増えていないか、どのまとまりが膨らんでいるか、異常の欄が空か。

## 閉じたウインドウのリーク
直した分の経緯と、残る制限は docs/13「既知の制限」。
1. 先に制御口の `state` の `liveInstances` で数える。足りなければ `heap <pid>`(`AppState`・`ViewerViewModel`・`PageLoader`・`..NSKVONotifying_SwiftUI.AppKitWindow`)。
2. 「最後のウインドウを閉じたら終了」がオンなら、先にもう 1 枚出す。同じ本が開いていると `open -a` は既存の窓を前に出すだけなので、毎回消えたことを確かめる。
3. 本を開いた窓と、開かない窓を並べて測る。窓が本当に閉じたかは `CGWindowListCopyWindowInfo([.optionAll], …)` で見る(AX から消えても残ることがある)。
4. **閉じた直後に数えない。** `nudge` を送るか、カーソルを動かして 5 秒待つ。
5. 2 回ぶんの `heap` の差で、1 回ごとに増えるクラスを拾う。持ち主は `heap -q --noContent --addresses=<クラス> <pid>` → `leaks --traceTree=<addr> <pid>`。
   誤検出が多いので、名前の付いた近い持ち主(`__strong` 付き。`SwiftUIAppKitButton.configuration.action.context`・`AppKitDialogBridge.lastDialogValues` など)だけを読む。
6. 害の大きさは、開閉のたびの `footprint <pid>` で比べる。部品を外しても残り続けるなら、複数が独立に掴んでいることを疑う。

## メニューが落ちる・作り直される
`NSMenu` の変異(`setItemArray:`)と各 `@Published` の publish をログに出し、人工的な遅延でメニューを開いている最中に publish を届かせる。
AX の項目の名前は古いことがあるので、アプリ内で `NSApp.mainMenu` を書き出して読む。

## 7z のアクセス順
フォークの `sevenzip-bench`(`swift build -c release` → `.build/release/sevenzip-bench archive.7z シナリオ`)と、`7zz` で作った複製で測る。1 プロセス 1 シナリオ。
qooViewer 側は `Archive.folderStreamRestartCount` を数える。前後交互に読ませない。

## 書き出し
```sh
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
  -destination 'platform=macOS' -resultBundlePath /tmp/Tests.xcresult test
EPUBCHECK_JAR=~/epubcheck/epubcheck.jar scripts/ci/validate-exports.sh /tmp/Tests.xcresult
```
EPUB は Kindle Previewer 3 の CLI でも見る。中身は `unzip -l`・`xmllint`・`qpdf --check`。

## テスト中の虹色のカーソル
テストの間、Debug の窓は応答しない。統合ログの `spindump … qooViewer [<pid>]: spin` がテストと重なり、`sample` のメインスレッドが
`Runner._runTestCase` なら不具合ではない。

## 古い Swift・OS の癖
- **CI の Xcode だけで落ちる**: クラスの中の `[Self.X].self`・`[Self.X]()` は 6.2 で「ambiguous」(`X` と書く)。閉包の中で使う名前と同名の `let` が
  後ろにあると、6.3 までは「captures before it is declared」(改名する)。閉包の中の誤りは閉包全体の誤りとして出るので、行番号は当てにならない。
- **SwiftUI**: `List` では、見えたままの行の `.task` が取り消され、やり直されないことがある。ボタン 1 つの `.alert` は Esc で閉じない。
  `TextField.onSubmit` は Return のときだけ。
- **QuickLook**: 灰色一色の小さな動画はエラー 102 で失敗する。長辺が同じ要求には前の絵を返すので、測り直すときは写しを作る。
