# ファイル・ボリューム・サンドボックスの実測

`.claude/skills/platform-facts/references/files.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

## 目次
- bookmark-resolution-error-codes
- foundation-standardizedfileurl-private-prefix
- st-dev-changes-with-mount-order
- copyfile-and-removeitem-measured-facts
- macos-trash-and-rename-on-fresh-volumes
- fskit-exfat-probe-can-hang-system
- fsevents-measured-findings-qoolibrary
- finder-tags-in-sandbox-measured
- sandboxed-cli-probe-on-nas
- nsworkspace-icon-alias-badge

## bookmark-resolution-error-codes

セキュリティスコープ付きブックマークの解決が失敗した理由（実体が無い／データが壊れている）は、
## 解決オプションを変えて2回試さないと区別できない
**解決オプションを変えて2回試さないと区別できない**。エラーコードはブックマークの種類ではなく
## 解決時のオプション
**解決時のオプション**で決まる（アプリ本体＝サンドボックス内で実測、2026-09-10）。

```
                        .withSecurityScope   オプション無し
実体を消したブックマーク   259（形式違い）      4（ファイルが存在しません）
壊れた/切れたデータ        259                259
生きているファイル         成功                成功
```

- `NSCocoaErrorDomain` の 4 = `NSFileNoSuchFileError`、259 = `NSFileReadCorruptFileError`。
- リネーム・移動は**成功する**（`bookmarkDataIsStale` が立つだけ）。ゴミ箱へ移動しても
  inode が保たれるので解決でき `fileExists` も true。空にして初めて失敗する。
- 解き直しは権限を得ないが、失敗理由を知るだけなら十分。

## ボリュームの有無をブックマークの解決結果から判断してはいけない。
**ボリュームの有無をブックマークの解決結果から判断してはいけない。** ディスクイメージは
パスに触ると自動で再マウントされる（実測）。マウント一覧の UUID と照合すること
（「st-dev-changes-with-mount-order」）。

qooViewer では `Services/BookLocationResolver.swift` がこの判定を持つ
（docs/06）。

## foundation-standardizedfileurl-private-prefix

`URL.standardizedFileURL`(= `NSString.standardizingPath`)は、先頭の `/private` を
## そのパスが実在するときにだけ
**そのパスが実在するときにだけ**取り除く。実測(2026-09-06):

```
/private/var/tmp                    → ["/", "var", "tmp"]            # 実在するので外れる
/private/var/tmp/no-such-file.cbz   → ["/", "private", "var", "tmp", …]  # 実在しないので残る
```

`resolvingSymlinksInPath()` は逆に必ず `/private` を外す。

## How to apply
**How to apply:** パスの比較は自分で書かず、共通の `PlaceKey`(`Services/Identity/PlaceKey.swift`)を使う。綴りの違いで落ちるのは CI だけのことが
あるので、パスを受け取るコードのテストは、`/private` を含む書き方と含まない書き方の両方、**実在しないファイル**でも確かめる。

## st-dev-changes-with-mount-order

`stat` の `st_dev`（`FileManager` の `.systemNumber`）は**ボリュームの恒久的な識別子ではない**。
下位バイトが attach 時に割り当てられるスロット番号なので、**他のボリュームを先にマウントしただけで
変わる**。ディスクイメージで実測（2026-09-10）:

```
A を単独でマウント:           st_dev=16777249  st_ino=17
B を先にマウントしてから A:   st_dev=16777253  st_ino=17   ← 同一ファイル・無変更
```

単純な detach→attach の繰り返し（3回）では変わらなかったので、普段は露出しない。

## マウントを跨いで安定するのは URLResourceKey.volumeUUIDStringKey
- **マウントを跨いで安定するのは `URLResourceKey.volumeUUIDStringKey`**。上と同じ条件で一致した。
- `.volumeIdentifierKey` は st_dev と同様に変わる（ドキュメントどおり「マウント中のみ有効」）。
- inode だけで同定してはいけない（別ボリュームで衝突する）ので、`inode + volumeUUID` の組で持つ。
- サンドボックス下（アプリ本体＝TEST_HOST の中）でも `volumeUUIDString` は取れる。

測り方: `hdiutil create -size 10m -fs APFS -volname X -quiet X.dmg` → `hdiutil attach -nobrowse`
→ `stat -f "st_dev=%d st_ino=%i"` → `hdiutil detach`。順番を変えて2回目を測る。

qooViewer では docs/06 のとおり対応済み（2026-09-10、commit fc79e54）。

## copyfile-and-removeitem-measured-facts

2026-09-14 のファイルブラウザ監査で実測した事実(macOS 26.6、この機):

- `copyfile(COPYFILE_ALL|EXCL|NOFOLLOW|RECURSIVE|CLONE)` は、木の中に **0555 のサブフォルダ(中身あり)** があると
  EACCES で失敗する(CLONE 無しなら成功する)。同じボリュームでも別ボリュームでも同じ。途中まで作った宛先の木は残る。
- `FileManager.removeItem` は木の削除が途中で失敗しても**消した分は戻らない**(0555 のサブフォルダ・`uappnd` のファイルで確認)。
  「コピー成功 → 元の削除失敗 → 宛先を消す」の順に書くと、元と宛先の両方から兄弟が消える(実測で 6 ファイル消失)。
- `FileManager.trashItem` は作ったばかりの exFAT / FAT32 / APFS ボリュームでも `.Trashes/501/` を作って成功する。
  ロックされた子を含むフォルダは送れる。項目自身が `uchg` だと -5000(afpAccessDenied)。
- `NSWorkspace.recycle` の対応表の鍵は**渡した URL のまま**(末尾 `/` の有無も保たれる)ので `mapping[url]` で引ける。

## How to apply
**How to apply:** エンジンの挙動を確かめるときは、`qooViewerTests/FileOperations/` に一時テスト(`Issue.record` で結果を出す)を置き、
`xcodebuild … -only-testing:qooViewerTests/<Suite> test` で回す(スキームの Pre-action が使い捨てボリュームを付ける。1 回 2〜3 分)。
終わったらテストファイルを消す。テストホストが hdiutil を使えない件は docs/02。

## macos-trash-and-rename-on-fresh-volumes

2026-09-13 実測(macOS 26.6、サンドボックスのテストホストから、hdiutil で作ったばかりのボリューム):

| 形式 | `url(for:.trashDirectory, create:false)` | `create:true` | `NSWorkspace.recycle` | `renamex_np(RENAME_EXCL)` 宛先なし | 備考 |
|---|---|---|---|---|---|
| APFS | 3328 | ―― | `.Trashes/501/` へ入る | 成功 | clone 可 |
| exFAT(fskit) | 3328 | 3328(ENOTDIR) | 入る | **ENOTSUP(45)** | clone 不可 |
| FAT32(fskit) | 3328 | 3328(ENOTDIR) | 入る | 成功 | 最大 4294967295 バイト |

- recycle のあとは create:false も通る(`.Trashes` ができるため)。
- だから「ゴミ箱があるか」を問い合わせだけで決めると、新品の USB メモリで「すぐに削除されます」になる。
  qooViewer の `TrashAvailability` は「問い合わせが通る か マウント表でローカル」にした。
- qooLibrary の実測では SMB が RENAME_EXCL で ENOTSUP。exFAT も同じ縮退経路(lstat + rename)を通る。

## fskit-exfat-probe-can-hang-system

2026-09-15 の 3 回目のコード監査で、背景エージェントが exFAT の使い捨て hdiutil イメージの上で「`._` だけが残るフォルダの rmdir」を試したところ、
プロセスが U 状態のまま戻らず、fseventsd・mds・diskarbitrationd・Finder・SystemUIServer・Defender まで巻き込んで固まった
(detach -force も効かず、再起動が必要)。再起動後にユーザー指示で自分で再現確認し、**素の操作だけで再現した**: exFAT のフォルダに孤立した `._x`(本体の無い AppleDouble)だけを残して `rmdir` → UN のまま戻らない(Defender の関与は切り分けていない)。私が監査中に成功したときとの違いは未確定(直前に作ったかどうか等)。

## How to apply
**How to apply:** FAT / exFAT のイメージで削除の試験をしない(スキル drive-app)。ほかの実測も、並列エージェントに任せず、断ってから自分で 1 つずつ。
エージェントへの指示には「APFS / HFS+ 以外のイメージは使わない」と書く。固まったらテスト(スキームの Pre-action が exFAT を付ける)も走らせず再起動を待つ。

## fsevents-measured-findings-qoolibrary

FSEvents をこの作者のアプリで使うときは、まず
`github.com/qoo-oji/qooLibrary` の
`Sources/QooInfrastructure/Watch/FileSystemEventStream.swift`
を読む。サンドボックス下で実測した結果が型コメントの表にまとまっている。
`Watch/` 配下の `DirectoryChangeHub.swift` / `LibraryWatcher.swift` /
`FSEventsHistory.swift` も同じ設計の続き。

実測で確かめられている要点（推測で書き直さない）:

- App Sandbox で動く。追加の entitlement は不要。
## 読み取り権限の無いパスのイベントも届く
- **読み取り権限の無いパスのイベントも届く**。監視のために事前の許可は要らない。
- 存在しないパスを含めて生成しても成功し、パスが現れた時点で配送が始まる。
## FSEventStreamCreate はブロックしうる
- **`FSEventStreamCreate` はブロックしうる**。到達できない共有上のパスを含めると
  30 秒返らない（最後は成功する）。メインアクターから同期で呼ぶとアプリが固まる。
  破棄（Stop/Invalidate/Release）も待たされうるので投げっぱなしにする。
- コールバックは**専用のシリアルキュー**で受ける。`.main` を指定すると
  メインキューが回っている場面でしか配送されない（`swift test` 下では 1 件も届かない）。
## C へ渡すコールバックを @MainActor の型の内側に置くと SIGTRAP で落ちる
- **C へ渡すコールバックを `@MainActor` の型の内側に置くと `SIGTRAP` で落ちる**。
  メインアクター隔離とみなされ実行アクターの表明が入り、FSEvents 自身のキューから
  呼ばれた時点で破れる。ファイル直下に置く。
- `context.info` には `self` ではなく専用の箱を渡し、retain/release を CF に任せる
  （`self` だと self → stream → self の循環で `deinit` が呼ばれない）。箱は
  `passUnretained` で渡す（`retain` 指定の context は CF が自分で +1 するため、
  `passRetained` にすると作り直すたびに漏れる）。
- ルート集合を差し替えるときは `FSEventStreamGetLatestEventId` を `sinceWhen` に
  渡すと空白期間のイベントも再生される。**空集合でも世代番号は進める**
  （進めないと古いルートを見張る幽霊ストリームが残る）。
## kFSEventStreamCreateFlagWatchRoot はルート1本につきパスの各構成要素ぶんの
- **`kFSEventStreamCreateFlagWatchRoot` はルート1本につきパスの各構成要素ぶんの
  ディレクトリ fd を開いたままにする**(`/Volumes/X/A/B/C` なら5個。qooViewer で実測
  2026-09-09: 自動登録フォルダ49個 × 5 = 245 fd で GUI アプリの soft limit 256 に到達し、
  以後の open が EMFILE ―― カバー画像が全部空になり、ブックマーク作成も黙って失敗した)。
  WatchRoot 無しなら fd は0個。ルートを多数渡す設計では付けてはいけない。
- `kqueue`/`DispatchSource` は不採用。ディレクトリごとに fd を開くため、その
  ボリュームのアンマウントが `EBUSY` で失敗する。

qooViewer 側の適用は `Services/FileSystem/Watch.swift` の `FolderWatch`（変わったパスと少しのフラグだけを渡す）。

## finder-tags-in-sandbox-measured

2026-11-03、macOS 27.2 のローカル APFS で実測(Release と同じ entitlement の探査アプリ。合成名のみ)。

- 許可の中(open で渡したフォルダ・ファイル、bookmark の startAccessing 中): getxattr `com.apple.metadata:_kMDItemUserTags` / `URL.tagNames` /
  MDItem / NSMetadataItem / MDQuery / NSMetadataQuery / 子プロセスの mdfind・mdls が全部読める。複数タグの欠け(Apple Forums 693066)は再現せず。
- 許可の外: getxattr は EPERM、tagNames は**エラー無しで nil**、Spotlight は正常終了で 0 件(親やコンピュータ全体を指定しても許可の中だけ返る)。
  listxattr と lstat は通る(タグの有無だけは見える)。「読めない」を判別できるのは getxattr の errno だけ。
- 色は xattr か MDItem の `_kMDItemUserTags`(`名前\n色番号`)だけ。tagNames は名前だけ。FinderInfo の古いラベルだけのファイルは tagNames にしか出ない。
- タグ変更: mtime・親フォルダは動かず ctime だけ。FSEvents は XattrMod|IsFile がサンドボックス内でも届く。mdfind への反映は約 1.5 秒。
- 3,000 ファイル: getxattr+plist 約 23 ms、tagNames 約 42 ms。
- 使い捨てボリューム(2026-11-03): APFS の DMG・exFAT の DMG でも許可の中は getxattr / tagNames で読める。ダイアログは出なかった。hdiutil で付けた DMG は `-nobrowse` の有無によらず初めは「Indexing disabled」で、Spotlight・MDItem は空(エラー無し)。`mdutil -i on` は sudo 無しで通り、索引が有効なら Spotlight は許可の範囲だけ返す。
- exFAT: タグは `._名前` に入る。ファイル 1 個の許可でも本体の getxattr は読め、`._名前` を直接開くのは EPERM。タグ変更で本体の mtime・ctime は動かず `._` だけ動く(ctime で検知できない)。FSEvents は本体の XattrMod|InodeMetaMod と `._` の Modified。
## 訂正(NAS の実測で判明)
- **訂正(NAS の実測で判明)**: 許可の外の tagNames は常に nil ではない。Finder で色付きタグを付けると FinderInfo に最後の色が入り、許可の外では `['Blue']` のように色 1 つだけ(アプリの言語の色名)をエラー無しで返す。色無しの名前だけのタグは nil。ローカル APFS でも同じ。Forums 693066「先頭 1 個だけ」の正体の有力候補。
- SMB 3.1.1 の NAS(2026-11-03): Finder でファイル・フォルダともタグを付けられ、複数タグ・色も残る。`._` は共有に現れない。索引は無効で Spotlight 系は空。許可の中は getxattr / tagNames で読める。このMacからの変更は FSEvents に XattrMod、mtime・ctime は不動。1,000 ファイルで getxattr 約 780 ms、tagNames 約 860 ms(1 件 0.8 ms 程度、stat はキャッシュで 8 ms)。別の Mac や NAS 側からの変更は未測定。他社の NAS や設定には一般化できない。
- 書き込み(ローカル APFS、Release と同じ entitlement、CFBundleTypeRole = Viewer で open で渡す): 許可の中はフォルダ・ファイル 1 個とも setxattr / NSURL の tagNames / removexattr が通る。許可の外は EPERM、NSURL は NSOSStatusErrorDomain -5000(こちらはエラーが出る)。NSURL は全置き換えで色が `\n0` になる。色を保つなら xattr で読んで書き戻す(StackNest の apply)。Swift の URLResourceValues.tagNames は読み取り専用で `(url as NSURL).setResourceValue` が要る(Forums 703028)。
- NAS への書き込み(サンドボックス内、フォルダ・ファイル 1 個の許可): setxattr と NSURL は通り、許可の外は拒否。**removexattr は成功を返すのにタグが残る**(`_kMDItemUserTags` だけ。同じ接頭辞の別名は消える。シェルの xattr -d でも同じなのでサンドボックスと無関係)。消すには空の配列を xattr で書くか NSURL に [] を渡す(tagNames が nil になる。属性自体は残る)。StackNest の write は空のとき removexattr なので、この NAS では黙って消えない。クライアント側か NAS 側かは未切り分け。再マウント後の確認もしていない。
## 訂正(Finder と同じ形 = FinderInfo に色ありで実測)
- **訂正(Finder と同じ形 = FinderInfo に色ありで実測)**: 空の配列を xattr で書くだけでは FinderInfo の色が残り tagNames が `['Blue']` を返す。`NSURL` の `[]` なら色も消えて nil(属性は空で残る)。Finder の画面での削除も NAS で同じ状態(空の配列・label 0)。setxattr は FinderInfo を更新しない(tagNames と label がずれる)。APFS の DMG・PRO-G40・exFAT・NAS で同じ。removexattr が効かないのは NAS だけで、再マウント後も残る。
- 許可の経路は open・bookmark・ファイル選択パネル・ドロップのどれでも書ける(ドロップは startAccessing が false でも書ける)。再マウント後も書いた値は残る。
## サンドボックスの中から書くと com.apple.quarantine が付く
- **サンドボックスの中から書くと `com.apple.quarantine` が付く**(setxattr だけでも。ローカル APFS・NAS・フォルダも。読むだけでは付かない)。サンドボックスの中からは消せない(EPERM、ローカル APFS で確認)。開くときの影響は未測定。
- T7 は直下が root 所有(Owners 有効)で未測定。未測定: 別の Mac からの見え方、他の NAS、macOS 15/26。
- 片付けの罠: Private を取り出すと Finder の FXRecentFolders から項目が減る(9→6、控えから戻せた)。比較が一致するまで控えを消さない(1 度消して 1 件戻せなくした)。
- 道具の罠: シェルは zsh なので `set -- $spec` は分割されない。open に複数の種類を渡すと分かれて届く。後片付けは Containers と Application Scripts の両方、Finder の FXRecentFolders・FXDesktopVolumePositions(`-nobrowse` なしで付けると残る)、触った共有の直下の mtime。

## sandboxed-cli-probe-on-nas

2026-12-26、NAS へ写した項目が「隠し」のまま残る不具合の再現で使った。素の Python・C では 30 通り近く試しても再現せず、
## サンドボックスの権限を付けた CLI にした途端に再現した
**サンドボックスの権限を付けた CLI にした途端に再現した**(属性の分布で `com.apple.quarantine` 付きだけが隠れていたのが手がかり)。

- 作り方: `clang p.c -Wl,-sectcreate,__TEXT,__info_plist,Info.plist`(CFBundleIdentifier 必須)→ `codesign -s - --entitlements`
  に `app-sandbox` と `temporary-exception.files.absolute-path.read-write` = `/`。ダイアログは出なかった。
- `sandbox-exec -p '(allow default)'` や `xattr` で quarantine を書くだけでは再現しない。
- 起動すると `~/Library/Containers/<bundle id>` が残る。
- 直したアプリの確かめは Debug の制御口 `fileBrowserTransfer`(隠して起動したままで通る。展開はメニューが淡色で不可)。

## nsworkspace-icon-alias-badge

2026-09-29 の実測(qooViewer ファイルブラウザの記号リンク・エイリアスのアイコン、docs/15「記号リンクとエイリアスのアイコン」)。

- `NSWorkspace.shared.icon(forFile:)` に**記号リンク**のパスを渡すと、先のアイコン(zip・フォルダ・アプリ)に矢印バッジを重ねて返す(0.1〜0.3ms)。
  ただし先が PDF だと白紙+バッジになった。**解いた先のパス**を渡せば PDF の種類のアイコンが返る(同日確認。リンクのパスを渡す経路だけの癖)。壊れたリンクは白紙+バッジ。
## Finder が作ったエイリアス
- **Finder が作ったエイリアス**(`com.apple.alias-file`)は、先がフォルダ・アプリのときだけ解かれ、先がファイルなら**白紙+バッジ**(エイリアス自身の
  名前で種類を引いている)。`bookmarkData(options: .suitableForBookmarkFile)` で自作したものは `.aliasFile` の種類アイコン(黒い「>_」)にすらなる。
  → 先のパスは自分で決める: 記号リンクは `readlink`、エイリアスは `URL.resourceValues(forKeys: [.pathKey], fromBookmarkData:)`(先に触らない)。
- 矢印バッジは公開 API に無い。`/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/AliasBadgeIcon.icns`(10 rep、アイコンと同じ枠に
  左下の矢印だけの透明な絵)を読んで同じ rect に重ねれば Finder と同じ見た目。Icon Services の `kAliasBadgeIcon`('abdg')を
  `icon(forFileType: NSFileTypeForHFSTypeCode(_:))` で引くと**矢印だけの大きな絵**が返り、バッジとしては使えない。
- `NSWorkspace.icon(for: .aliasFile)` / `.symbolicLink` はどちらも黒い「>_」の絵(白紙+矢印ではない)。
- `URLResourceValues.isAliasFile` は記号リンクにも true。`isDirectory` は記号リンクを追わない(フォルダへのリンクも false)。
