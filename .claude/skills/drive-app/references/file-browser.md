# ファイルブラウザ

先に [app-control.md](app-control.md) の「操作の決まり」。ここは、当たる節だけを読む。約束は docs/15。

## 用意と後始末(ファイルブラウザ)

- 使い捨てボリュームは `hdiutil create -size 50m -fs APFS -volname <名前> <scratchpad>/x.dmg` で作り、**`-nobrowse` を付けずに** `hdiutil attach` する(付けると「コンピュータ」とツリーに出ない)。中は合成名のフォルダ・画像フォルダ・cbz・テキスト。
- 起動時のフォルダを defaults で向ける: `qooViewer.welcome.mode = browser`、`qooViewer.pref.fileBrowser.startupLocation = lastFolder`、
  `qooViewer.fileBrowser.lastFolderPath = /Volumes/<ボリューム>`。ホームフォルダや蔵書のボリュームへ移動しない。
- 読めないフォルダは `chmod 000`、ロックは `chflags uchg` で作る。
- よく使う項目は、defaults の `qooViewer.fileBrowser.favoriteLocations` に JSON(`[{"id","path"}]`)を `-data` で書く。スマートライブラリの対象
  フォルダは `qooViewer.smartLibrary.store` の `folders`。コレクションは制御口の `createCollection`。
- 検証で作られた `Caches` の `FileBrowserThumbnails/` は消す。`CollectionTiles/` は空の本棚で起動すると空になるが、作り直される。
- ボリュームが外れないときは `lsof +D` で持ち主を見る(ほかのアプリのサムネイルの拡張が書庫を開いたままのことがある)。

## 撮る・見た目

- **撮らないもの**: 左ペイン(コレクションとよく使う項目の名前)、「フォルダのアクセス権」、ファイル選択パネル、Finder のサイドバー。アイコン表示は一覧の内側だけを撮る。
- 後ろのウインドウの見た目は、`screencapture -x -o -l<ウインドウ番号>` で、前面のときと Finder を前に出した後を撮り比べる。範囲ごとに
  「地からいちばん離れた画素」の輝度差で比べる。
- 右クリックメニューの淡色は `fileBrowserContextMenu` で読む。撮るなら等倍で(縮めると見分けられない)。
- すりガラスは、defaults の `qooViewer.pref.surface.welcome.{tintColor,tintOpacity,contentShadowLevel}` と `qooViewer.pref.appAppearance` を書いて起動し直す。
- 環境設定は前回の画面で開く。アプリを終えた状態で `qooViewer.settings.selectedPane` を書いてから開き、スイッチを押す前に画面の名前を確かめる
  (同じ座標に、許可したフォルダの削除ボタンがある)。
- 撮った画像から座標を出すときの縮小率は「縮めた画像の幅 ÷ 撮った範囲の幅(pt)」。`sips -Z N` は長いほうの辺を N にする。

## クリック・編集・ドラッグ

- 選ばれている行を左クリックしてから右クリックしない(名前の編集が始まる)。選ばれていない行は、右クリックだけで選ばれる。
- 名前の編集は、名前の文字の上をクリックすると始まる。行の左端(アイコン)では始まらない。「始まらない」を確かめるときは、始まる条件の対照を先に取る。
- type-select は一覧に焦点があるときだけ。打つ前に一覧の余白を 1 回クリックする。
- 日本語入力が入ると、続く文字が全角になり、Return は変換の確定に使われる。打つ名前に空白を入れない。英数キーは `key code 102` 相当。
- アイコン表示の ⌘⌫ は、項目を選んだ後と、検索欄に文字を入れた状態(文字だけが消え、項目は残る)の両方を見る。
- ドラッグは CGEvent(`leftMouseDown` → `leftMouseDragged` を 20ms 刻みで 30 回 → `leftMouseUp`)を `cghidEventTap` へ送る。修飾キーは
  マウスのイベントの flags に載せ、⌥ / ⌘ の押し下げも送る。Finder はドロップを受けると前面に出るので、続ける前に `activate` し直す。
- メニューバーの淡色は、選択を変えてから 1.5 秒ほど待って読む(0.6 秒では 1 つ前の値が返ることがあった)。
- 右クリックのメニューが開いたかは、`CGWindowListCopyWindowInfo` で窓が 1 枚増えたかを見る。System Events の `focused of windows` は、キーの窓でも
  false を返すことがある。
- クリックの届いた先は、`NSEvent.addLocalMonitorForEvents` の中で `event.window?.contentView?.hitTest(event.locationInWindow)` をログに出す。
- 閉包を載せたメニュー項目を足したら、実機で 1 回は押す(組み立てと淡色のテストでは、押して届くかが分からない)。結果が画面に出ない操作は、
  ストアを `sqlite3 -readonly` で読む(`ZCOLLECTIONITEM` の `ZBOOKID`、`ZBOOKMETADATA`)。

## 書く操作とゴミ箱

- 別ボリュームへのコピーと衝突は、使い捨ての APFS ボリュームを 2 本付ける。900MB は 1 秒未満で終わり、進捗は撮れない。
- **ゴミ箱に触るプローブを一時フォルダで走らせない**(`NSWorkspace.recycle` は起動ボリュームなら本物の `~/.Trash` へ入れる)。使い捨てボリュームの
  `.Trashes` はシェルから読めないので、⌘Z の結果で確かめる。
- 「置き換える」の起動時の復旧(1.94 までの版が残した記録が相手): `Application Support/FileOperations/replace-backups.json` に
  `[{"backupPath": …, "targetPath": …}]` を書き、使い捨てボリュームに `.qooViewer-replace-<任意>/<名前>` を作って起動する。終わったら記録のフォルダごと消す。
- 書庫の日時は `stat` と `unzip -l` で突き合わせる(同じライブラリで読み戻すテストでは、9 時間のずれが見えなかった)。

## 許可と TCC

- **許可の有無を測る前に、Debug に残っている許可を外す。** ① テストで作られた Debug の app には、Xcode が `/` の読み取りの例外を足している
  (`codesign -d --entitlements -`)。`-derivedDataPath` を scratchpad にした素の `build` なら付かない。② defaults の
  `qooViewer.grantedFolderBookmarks` に `/` が入っていることがある。控えてから消し、終わったら戻す。測る前に `sandbox_check(pid, "file-read-data", SANDBOX_FILTER_PATH, path)`
  で確かめ、拒否されるはずの対照も取る。
- TCC の確認の出方(手順として書いたもので、通したことはまだ無い。約束は docs/15「サンドボックスと TCC の約束」):
  - 見るもの: ① ホームフォルダ(許可済み)を表示しただけでは出ない(アイコン表示、ツリー、よく使う項目の動画の先回りでも)。② 「デスクトップ」に
    入ったときに 1 回だけ出る。③ 断ったら右ペインが「アクセスを許可…」になる。④ 許可の後は、中のフォルダの絵が出る。書類・ダウンロードも同じ。
  - 初めての状態に戻すのは `tccutil reset SystemPolicyDesktopFolder com.qooProject.qooViewer.debug`(`SystemPolicyDocumentsFolder`・`SystemPolicyDownloadsFolder`・
    `SystemPolicyRemovableVolumes`・`SystemPolicyNetworkVolumes`)。アプリを終えてから行う。**bundle id を省かない**(すべてのアプリの許可が消える)、
    **Release の id に使わない**。
  - 中身は実名なので撮らない。確認が出たかは、AX のウインドウの数と題か、利用者の目で見る。
  - 入っていないのに出たら、`DirectoryProbe.protectedPrefixes` に足りない場所が無いかを先に疑い、`DirectoryProbe`・絵の提供役・先回りの役にログを仕込む。

## リーク(ファイルブラウザ)

- 「新規ノーマルウインドウ」→ 閉じるを繰り返し、`heap <pid>` で `FileBrowserState` / `FileBrowserOperations` / `AppState` / `FileBrowserTableView` /
  `FileBrowserOutlineView` / `FileBrowserCollectionView` / `FileBrowserIconItem` が増えないことを見る(閉じた直後の 1 つぶんは遅れて減る)。
  閉じる前に、リスト・アイコン表示・ツリーで空きスペースと項目を右クリックし、名前の編集とドラッグも 1 回ずつ通す。

## 動画の絵を CLI で測る

- `Services/FileBrowserThumbnails/` の `VideoThumbnailer.swift`・`AssetVideoThumbnailLoader.swift`・`RetaggedHEVCThumbnailLoader.swift`・
  `MediaContainerSniffer.swift`・`MatroskaDimensionReader.swift` と `Services/FileSystem/` の `FileSystem.swift`・`Execution.swift`・`FileAccess.swift` を、
  `FileOperationError` だけを作り物にした `@main` のファイルと `swiftc -swift-version 6 -enable-upcoming-feature NonisolatedNonsendingByDefault -parse-as-library` で
  まとめると、経路ごとの結果と時間が出る。
- 合成の動画は `AVAssetWriter`(斜めの縞にすると、縦横比の潰れと上下の反転が見える)。`hev1` は、HEVC の mp4 の `hvc1` の 4 バイトを書き換えて作る。
  Matroska は、mp4 のサンプルを `AVAssetReaderTrackOutput(outputSettings: nil)` で読み、EBML(Info・Tracks(`V_MPEG4/ISO/AVC` + `avcC`)・Cluster の
  SimpleBlock)を手で組む。qlmanage は応答しないことがあるので使わない。

## Finder・SwiftUI の挙動を写す

- 実物の Finder を同じ手順で操作して測る。始める前に `com.apple.finder` の関係するキーを控え、終わったら書き戻す。結果は `ls` と中身で対応を取る。
  文言と書式は Finder の `Resources/<言語>.lproj/*.strings`・`LocalizableMerged.strings` を `plutil -p` で読む。APFS は大文字小文字を区別しない。
- SwiftUI の部品の振る舞いは、最小の再現アプリに書き方を並べて一度に測る。
