# 03. アーキテクチャ

## 全体像

```
QooViewerApp (@main)
 ├─ AppStores ……………… アプリ全体で1つのストア群を束ねる箱(publish しない)
 ├─ Scenes
 │   ├─ WindowGroup "main" / "book" / "private" / "normal" …… 本を表示するウインドウ(ContentView)
 │   ├─ Settings ……………………………………………… 環境設定(SettingsView)
 │   └─ Window × 15 ………………………………………… 補助ウインドウ(単一インスタンス)
 └─ .commands ……………………………………………… メニューバー(FocusedValue 経由でウインドウと結ぶ)

ContentView(ウインドウ/タブごと)
 ├─ AppState(このウインドウの状態。橋渡しクロージャ、メニュー用の値)
 │   └─ BookOpening(`opening`。本を開く/閉じる)
 ├─ SidePanelBrowserState(フォルダブラウザ。本の切替をまたいで生きる)
 ├─ BookContentsBrowserState(本の中身ブラウザ。本ごとに作り直す)
 ├─ WelcomeLibraryState(ホームの表示の状態。選択中のコレクショングループ・モード・並び順・3 画面で共通の左ペインの幅)
 ├─ SidePanelView
 └─ ViewerView(本ごとに `.id(book.id)` で作り直す) / WelcomeView(Views/Welcome/ → [14](14-library-collections.md))
      └─ ViewerViewModel(表示状態・ページ送り・レイアウト・ブックマーク)
           └─ PageLoader(actor。書庫のハンドル・デコード・キャッシュ・先読み)
                ├─ ArchiveReading(Zip / Rar / SevenZip の各 reader)
                ├─ NestedArchiveResolver(入れ子書庫)
                └─ PagePixelCache × 3(ページ画像・進捗バー用サムネイル・グリッド用サムネイル)
```

「アプリ全体で1つ」「ウインドウごと」「本ごと」の3つの寿命を意識してください。不具合の多くは、
この寿命の取り違え(ウインドウごとの値をアプリ全体で持つ、本ごとの資源をウインドウの寿命に
任せる、など)から生まれています。

## アプリ全体で1つのもの

`App/AppStores.swift` が `QooViewerApp.init()` で組み立て、`.environmentObject` で各シーンへ
配ります。**`AppStores` 自身は `ObservableObject` ではありません。** App 直下の `@StateObject` が
publish すると、その1回の発火で **body 全体(全 Scene + `.commands`)が再評価され、メニューバーが
丸ごと作り直される**ことが実測で分かったためです(→ MenuBarMenuGate)。メニューの内容に効く
ストアの変化だけを `MenuBarMenuRefresher` が選んで伝えます。

| 型 | 保存先 | 役割 |
|---|---|---|
| `AppPreferences` | UserDefaults | 環境設定。設定 1 つは宣言 1 か所(`@Setting`)、代入で即保存 |
| `RecentFilesStore` | UserDefaults | 履歴(セキュリティスコープ付きブックマーク+パスのキャッシュ) |
| `FolderAccessStore` | UserDefaults | 環境設定「フォルダのアクセス権」。起動中ずっとアクセスを開いたまま維持 |
| `CollectionStore` | SwiftData | コレクショングループ(`BookLibrary`。2026-12-05 までの UI 名は「ライブラリ」)/ コレクション / その中の本。**`allObjectWillChangePublishers` に入れない**(表紙の抽出・存在確認のたびに publish するので、つなぐと名前が変わっていなくてもメニューが作り直される) |
| `HomeMenuDirectoryStore` | メモリ | 「ホーム」メニューに出すコレクショングループとコレクションの名前の写し(2026-09-15)。`CollectionStore` の代わりに `allObjectWillChangePublishers` に入り、名前・並び・所属が変わったときだけ publish する(→ [09](09-ui-and-windows.md#メニューバーのホーム画面の項目)) |
| `CollectionCoverStore` | ディスク(Application Support) | コレクション表紙の表示用JPEG(actor) |
| `CollectionCoverSourceStore` | ディスク(Application Support) | コレクション表紙のうち、利用者が指定した画像の複製 |
| `CollectionTileImageStore` | ディスク(Caches)+メモリ | 焼いた札の絵(タイル1枚 = JPEG 1枚)と、その復号済み LRU(actor) |
| `CollectionCoverExtractor` | メモリ | カバー抽出の待ち行列(アプリ全体で1本、同時1件) |
| `CollectionAutoFolderScanner` | メモリ | 自動登録フォルダの走査と FSEvents の監視(`FileSystem.makeFolderWatch` の `FolderWatch`)。同期を選んだコレクション(2026-12-05)では、フォルダから無くなった本・無くなったフォルダを自動では外さず、確認の一覧(`CollectionStore.syncReviewSweep`)で尋ねる(→ [14](14-library-collections.md)) |
| `BookmarkStore` | SwiftData | すべての本を横断したブックマーク(「ブックマーク・レイアウトの編集」用) |
| `LayoutStore` | SwiftData | すべての本のレイアウト設定 |
| `BookMetadataStore` | SwiftData | 書誌メタデータ |
| `MetadataRulesStore` | Application Support/qooMeta/settings.json | ファイル名からメタデータを読む規則(qooMeta の同梱の規則との差分)。以前の除外フォルダは読むだけ(`SecretFolderStore` へ移す) |
| `SecretFolderStore` | UserDefaults(`qooViewer.secretFolders`) | シークレットフォルダ(その中の本は保存データに何も残さない。→ [06](06-persistence.md#シークレットフォルダ2026-10-03)) |
| `MetadataDraftStore` | Application Support/qooMeta/drafts.json | メタデータの編集ウインドウで直したがロックしていない値 |
| `SmartLibraryStore` | UserDefaults(JSON) | スマートライブラリの対象フォルダ(`SavedFolder` → [06](06-persistence.md#移動リネームへの追従))・スマートコレクション・ピン留め |
| `KeyBindingStore` | UserDefaults(JSON) | キー・マウスの割り当て(基本+表示モード別) |
| `LaunchCoordinator` | メモリ | 最初のウインドウ、開いている全 AppState の弱参照一覧、編集ウインドウへの値渡し |
| `ProcessResourceSampler` | メモリ | リソースモニタの CPU/メモリ/ディスクの計測 |
| `MemoryUsageRegistry` | メモリ | リソースモニタの「メモリの内訳」の帳簿(メモリを抱える持ち主の届け出。**テスト中は届け出ない**。→ [05](05-page-display-and-memory.md#リソースモニタと異常検出)) |
| `MenuBarMenuGate` / `MenuBarTracking` | メモリ | メニューが開いている間の更新の保留 |
| `ThumbnailDiskCache` / `BookPageListCache` / `TemporaryFileStore` / `FileBrowserThumbnailDiskCache` | ディスク | actor / enum のシングルトン |
| `FileBrowserThumbnailProvider` | メモリ(`PagePixelCache`) | ファイルブラウザのアイコン表示の絵の待ち行列とメモリの絵(改善要望7 段階 7a。`AppStores` が 1 つ持つ。→ [15](15-file-browser.md)) |
| `FileBrowserVideoThumbnailWarmer` | なし(作った絵は `FileBrowserThumbnailDiskCache` へ) | よく使う項目の中の動画の絵を、起動している間に裏で 1 本ずつ作る(段階 7b。**テスト中は繋がない**) |
| `ReplaceBackupJournal.shared` / `ReplaceBackupRecovery` | ディスク(Application Support の JSON) | 1.94 までの版が残した「置き換える」の退避の記録と、起動時の 1 回の復旧(今の版は記録を作らない。段階 4b。`FolderAccessStore` が許可を開いた後に走る。テスト中は動かさない) |
| `SettingsNavigator` / `AppAppearanceApplier` | メモリ | 環境設定の行き先、外観の適用 |
| `FileItems.shared`(`Services/FileItems/`) | なし(状態を持たない actor) | ファイルブラウザのコピー・移動・名前の変更・ゴミ箱・完全削除と、書き出し・保存の「1 ファイルを置く」(置く手順は全部で 1 つ ―― [15](15-file-browser.md)。改善要望7 段階 2。画面からは段階 4 の `FileBrowserOperations` が呼ぶ。ペースト・ドラッグ&ドロップも同じ窓口)。取り消し・やり直しの `FileCommandStack` は**ウインドウごと**(`FileBrowserState` が持つ) |
| `FavoriteLocationStore` | UserDefaults | ファイルブラウザの「よく使う項目」(パスだけ。改善要望7 段階 3。対象フォルダと同じ `SavedFolder`)。メニューバーに出ないので `allObjectWillChangePublishers` には足さない(→ [15](15-file-browser.md)) |

**SwiftData のストアは全部が同じ1つの行の窓口 `Records` を共有します。** `ModelContext` は窓口の実行者
(`RecordExecutor`、専用の直列キュー)だけが 1 つ持ち、ストアと画面は値の行だけを扱います。コンテキストをストアごとに分けた設計は過去に「一方のコンテキストの更新がもう一方に反映されず静かに失敗する」不具合を
起こしました(→ [06](06-persistence.md))。

## ウインドウごとのもの: AppState

`ContentView` が `@StateObject` として作り、ウインドウ/タブごとに独立しています。

- **本を開く・閉じるは `AppState.opening`(`BookOpening`、ウインドウごとに 1 つ。2026-12-20 に `AppState` から分けた)**:
  `open(request:)`、`closeBook()`、`openSibling`、開く意図(`Intent`)、開く前の確かめの札(`waitToOpen`)、セキュリティスコープ、
  一覧の並び(`bookSequence`)。読み込みは世代トークン(`openToken`)で古い結果を捨て、`loadingProgress` で進捗を出す。`AppState` は
  ウインドウの状態(`currentBook` など)を持ち、`opening` の変化を自分の `objectWillChange` へ中継する。
  新しいウインドウ・タブを作るのは `BookWindowOpener` だけ(→ [09](09-ui-and-windows.md))。
- `isPrivateWindow`(`let`。ウインドウの生涯変わらない)。`actsAsRegularWindow` は
  「シークレットモードで起動」のときの最初のウインドウの扱い。
- `hostWindow`(weak)、`currentBook`、`currentPageIndex`、`currentPartnerPageIndex`、
  `currentBookPages`(実効順のページ一覧。サイドパネルが追従するために公開)。
- **橋渡しクロージャ**: `AppState.viewer`(`ViewerBridge`。ビューアが 1 つにまとめて登録し、外すときは nil)の `performViewerAction`、`jumpToBookmark`、`jumpToPageIndex`、
  `addBookmarkAction`、`toggleBookmarkAtIndex`、
  `fetchResourceSnapshot`、`loadPageThumbnail`、`exportPageImage`、
  `performLayoutStateChange` など。`ViewerView` が `onAppear` で登録し `onDisappear` で外す。
  同じウインドウで本を切り替えると古い `ViewerView` の `onDisappear` が新しい登録を消して
  しまうため、`activeViewerToken`(UUID)で「自分が登録したものか」を確認してから外す。
- **同じウインドウのほかの状態**: `WelcomeLibraryState`(本棚の表示の状態と、本棚/ファイルブラウザのモード)、
  `FileBrowserState`(ファイルブラウザの現在のフォルダ・一覧・選択・戻る/進む、書く操作の窓口
  `FileBrowserOperations` と取り消しの `FileCommandStack`。`willClose` で `releaseResources()`)、`SidePanelBrowserState`。どれも `ContentView` の `@StateObject` で、本を開いている
  間もウインドウの中に残る(→ [15](15-file-browser.md))。
- **端に近づけて出すもの**: `EdgeReveal`(ウインドウごとに 1 つ。隠す設定のツールバー・プログレスバー・サイドパネル)。`ViewerView` と
  `ContentView` は「この位置は帯の中か」を答える規則を登録し、待つ・譲り合う・隠すはこの型が決める(→ [09](09-ui-and-windows.md)「帯とパネルの自動表示」)。
- **メニュー用の値**: `MenuCheckmarkState`(値型。ビューアの値 `ViewerMenuState` などの入れ子)にチェックマークや有効/無効の判定に必要な
  Bool をまとめ、`FocusedValue` でメニューバーへ渡す。**クラス参照ではなく値型**なのは、
  `FocusedValue` の変化検知が値の比較で行われるため(クラスを渡すと中身が変わっても
  メニューが更新されない)。ファイルブラウザの「取り消す/やり直す」の題と「新規フォルダ」の可否も
  ここに入れ、実行は `AppState.fileBrowser`(weak)を通す(→ [15](15-file-browser.md))。
  **書く口は `AppState.updateMenu` の 1 つ**(2026-12-20。それまでは項目ごとの `@Published`・引数・詰め替えの 3 か所に並べて書き、コントラスト補正を
  渡し忘れてチェックマークが付かなかった)。**メニューが読む値はすべてここへ入れる**(2026-10-04 の監査 §1-4、段 5 で決まりにした)。中身を `focusedAppState` の参照から
  読む一覧(同じフォルダのファイル・ブックマーク一覧)も、変わった印(`siblingBooksRevision` など)をここへ入れて作り直しの契機にする。
- **メニューバーはウインドウのオブジェクトを弱くしか持たない**(2026-10-25、`leaks --traceTree` で実測)。フォーカス中の `AppState`
  は、`AppState` そのものではなく、それを弱く持つ箱 `FocusedAppStateReference`(`AppState.focusReference`、ウインドウごとに 1 つ)
  として `FocusedValue` で渡す。メニューの項目の閉包は App の構造体ごと捕まえるので、`AppState` を直に渡していた間は、フォーカスを
  持っていたウインドウを閉じた後も、次にフォーカスが動くまでメニューと SwiftUI の focusedValues が閉じたウインドウの `AppState` を
  掴んでいた。メニューの部品(`HomeMenuItems`・`FileBrowserGoMenuItems` など)も、ウインドウのオブジェクトは `weak var` で持ち、
  閉包では `[weak …]` で捕まえる(強い `let`・`if let` の束縛・`[x]` の捕まえ方をメニューの閉包に持ち込まない)。
  値は `MenuBarMenuGate` で保留した**後**の値から作る(メニューを開いている間に中身が変わらないように)。本についての値は
  `ViewerHandoff.shown`(ビューアに出ている本)から作る(→ [09](09-ui-and-windows.md)「メニューバーの写しの決まり」)。

## 本ごとのもの: ViewerView / ViewerViewModel / PageLoader

`ContentView` は `ViewerView(...).id(book.id)` で、本が変わるたびにビューごと作り直します。
`ViewerViewModel` は `@StateObject`、`PageLoader` はその中の `let` です。

**ビューモデルはビューより先に作る**(`ViewerHandoff`、2026-09-27、表示の切り替えの監査)。`AppState.currentBook` が別の本に
なると、`ContentView` がその本の `ViewerViewModel` を先に作って最初の見開きを読ませ、揃うまで(長くて 300ms)前の中身
(前の本のビューア・ホーム)を出したままにし、揃ったらそのビューモデルを `ViewerView(viewModel:…)` に渡す。以前は新しい
`ViewerView` が空の `currentImages` から始まり、本を替えるたびにページ領域が 1〜3 フレーム地だけになっていた。ビューモデルは
ビューの大きさを知らなくても最初の見開きを読めるので、先に作ってよい。使われなかったもの(待つ間にさらに別の本・ホームへ
替わった)は `releaseResources()` で手放す。同じ本(同じ id)に替わったときは、今までどおり同じビューモデルのまま。

**資源の解放は `deinit` に任せません。** 同じウインドウで次の本を開くと、SwiftUI が古い
`ViewerView` のノード(=`@StateObject`)を1世代ぶん抱えたままにすることがあり、実測では前の本の
`PagePixelBuffer` が 27 枚(約 840MB)残っていました。`ViewerViewModel.releaseResources()` を
`onDisappear` とウインドウの `willClose` の両方から呼び、「もう表示していない」事実に紐づけて
中身を空けます(`PageLoader.releaseAllResources`、表示中の CGImage の破棄、走行中タスクの
キャンセル、開いている本の冊数の減算)。`BookLayoutEditorViewModel` / `BookContentsBrowserState`
も同じ形です。

## シーンとウインドウ

| シーン | id | 用途 |
|---|---|---|
| `WindowGroup` | `main` | 起動時に SwiftUI が自動で作る。環境設定「シークレットモードで起動」に従う。`.handlesExternalEvents(matching:)` は最初のウインドウが現れるまで `"*"`、以後は `[]` |
| `WindowGroup(for: WindowContentRequest.self)` | `book` | 常に通常ウインドウ。本を指定して開く。`.windowResizability(.contentSize)` |
| `WindowGroup(for: WindowContentRequest.self)` | `private` | 常にシークレットウインドウ |
| `WindowGroup(for: WindowContentRequest.self)` | `normal` | File ›「新規ノーマルウインドウ」(値なし、ホームから)と、フォルダをファイルブラウザで開く通常ウインドウ。`.automatic` |
| `Settings` | ― | 環境設定 |
| `Window` | `editBookmarks` / `editMetadata` / `filename-rules` / `series-rules` / `epubExport` / `pdfExport` / `cbzExport` / `libraryExport` / `libraryImport` / `shelfCoverExport` / `shelfCoverImport` / `libraryCleanup` / `historyCleanup` / `autoRenameSettings` / `collectionManager` | 単一インスタンスの補助ウインドウ。メニューに出さないもの(自動リネームの設定など)は `.commandsRemoved()` で「ウインドウ」メニューの自動の項目を落としてある(`Window` は宣言するだけでそこに並ぶ。`SceneBuilder` は `if #available` 以外の条件分岐を受け付けないので、フラグでシーンごと囲むことはできない) |

本のウインドウの提示値は `WindowContentRequest`(`.book(BookOpenRequest)` / `.browse(folder:selecting:nonce:)`)。2026-09-13 までは
`BookOpenRequest` で、フォルダを新しいタブ/ウインドウのファイルブラウザで開けなかった(改善要望7 段階 3)。
`browse` だけが開くたびに変わる `nonce` を持つ(同じフォルダを 2 枚で見るため。→ [15](15-file-browser.md))。

本のウインドウも補助ウインドウも `.restorationBehavior(.disabled)` です。macOS の標準の状態復元が、
ウインドウ0枚からの再アクティブ化で古い `NSWindow` を再利用し、「Finder から開くと一瞬出て消える/
真っ白」という不具合を起こしていたためです(検索で見つかった既知の問題)。

**起動時の位置・サイズは、`.defaultSize` / `.defaultPosition` にも前回終了時の値を渡します**
(`"main"` だけ。ユーザー報告 2026-09-09)。実際の復元は
`ContentView.applyWindowLifecycle` が行いますが、あれが走るのはウインドウが
**表示された後**なので、既定の 900x640 で一度出てから前回の大きさへ広がるのが見えていました。
しかも SwiftUI の中身は 900pt 幅で一度組まれてから広い幅で組み直されるため、ホームの
一覧の列数が変わって**中身のレイアウトまでガクッと入れ替わって**見えます(1930x1409 で終了して
いれば 6 列 → 14 列)。`.defaultPosition` は `UnitPoint` しか受けませんが、位置の決まり方は実測で
**原点 = `visibleFrame.origin` + (`visibleFrame.size` - ウインドウの大きさ) × UnitPoint**
(y は上下反転)と分かったので、そこから逆算した `UnitPoint` を渡します。見積もりが外れても
最終的な位置は復元側が合わせるので、外れたぶんだけ滑って見える従来の挙動に戻るだけです。

その上で、**ホームの札は最初のフレームには載せません**。`AppState.hasSettledWindowFrame`
(位置・サイズが決まって1ランループ置いたら立つ)を `CollectionGridView` が見て、それまでは
一覧の場所を空けておきます。札が100枚載る棚では最初のフレームの費用がそのまま起動の待ちに
乗るためで、札が数フレーム遅れて現れるほうが穏当だという利用者の判断です
(→ [14](14-library-collections.md))。

`Window` は `for:` による値のパラメータ化ができないため、「どの本を対象に開くか」は
`LaunchCoordinator.pendingEditorInitialFocus` のような共有オブジェクト経由で渡します。

**補助ウインドウは開き直したら読み直す**(2026-10-04 の監査 `.claude/plans/ui-state-consistency-audit-2026-10-04.md` §1-3)。
`Window` シーンは閉じても中身のビューの `@State` と、そこに入れた ViewModel をアプリ終了まで保ちます(init も `@State` の初期値も
二度と走らない)。何もしなければ、開き直した窓は前回閉じたときの一覧・判定・読み込んだファイル・結果をそのまま見せます ――
古い「見つかりません」を信じて実在する本の保存データを消させる、新しい表紙の欠けたバックアップを「書き出しました」と作る、
前回の「上書き」の方針と中身のまま読み込める、閉じた後も ⌘Z で以前の削除が戻る、という形で実際に出ていました。決まりは:

- 中身のビュー(ViewModel を持つビュー)に `.auxiliaryWindowPresence { presented in … }`(Views/AuxiliaryWindowPresence.swift)を付け、
  ViewModel の `setPresented(_:)` へ渡す。出た・閉じたは `onAppear` / `onDisappear` と窓の `didBecomeKeyNotification` /
  `willCloseNotification` の両方で受け、先に来たほうで 1 回だけ知らせる(ウインドウごと閉じると `onDisappear` が来ないことがあり、
  そのときは開き直しても `onAppear` が来ない恐れがある ―― キーになったら出たと見る受け口は 2026-10-04 のレビュー R1-5 で足した予防で、
  落ちる場面は実機で確かめていない)。最初に出たときも `true` が来るが、
  ViewModel は「出ている」から始めるので、作った直後の読み直しは起きない。
- **出たら**、一覧と控え(実在の判定のキャッシュなど)を作り直し、環境設定から取る「開いた直後の値」を入れ直す。
- **閉じたら**、一時的な状態 ―― 読み込んだファイル・方針・結果・初回のパネルの番人・選択・取り消しの積み場所・View の `@State` に
  持つ確認の相手(保存データの削除の `pendingDeletion`。レビュー R1-5) ―― を捨てる。
  読み込み・書き出しの途中で閉じたとき(処理は続く)は、その処理が使い終わるまで消さず、次に出たときに捨てる。**その回の結果だけはまだ
  見せていないので残し、次に出たときに見せる**(2026-12-28。以前は開いたときに結果も捨てていて、失敗・飛ばした本を一度も見せない窓が 4 つあった)。
- 開いている間の変化は、変更通知を購読して読み直す(`BookExportViewModel` / メタデータの編集の `MetadataEditorView`)。ただし**閉じている間は
  読み直さない**: 印だけ付け、次に出たときに 1 回読む(`BookExportViewModel.setPresented`、2026-09-25 の監査。以前は一度開くと、
  閉じた後も知らせのたびに対象全冊のブックマークを解決して実在を確かめていた)。

使っている窓: 書き出し 3 種(`BookExportViewModel.setPresented`。開いた直後の値は `resetOptionsToDefaults`、CBZ の Volume も)、
保存データの削除(`LibraryCleanupViewModel.setPresented` ―― 実在の判定も捨てて判定し直す)、保存データの読み込み
(`LibraryImportWindow.body`)、コレクション表紙の書き出し・読み込み(`ShelfCoverExportViewModel` /
`ShelfCoverImportViewModel.setPresented`)、履歴の削除(選択・検索・確認の相手)、保存データの書き出し(前回の結果。選んだ種類は残す。書き出しの途中で閉じた回の結果は、次に開いたときに見せる)
―― この 2 つは ViewModel を持たないので `.auxiliaryWindowPresence` の中で直に捨てる(2026-12-27) ――、ブックマーク・レイアウトの編集(選択・検索・確認の相手。2026-12-28)、コレクションの管理(検索・選択・出しているシートと設定の面・作っている途中の仕事。2026-12-30)、自分の取り消しの積み場所を持つ道具のウインドウ(`ownsDataUndoStack()` ―― 閉じたら
`DataUndoStack.removeAll()`)。**新しい補助ウインドウも同じ形にします。** 開くたびに中身を作り直すわけではない(列幅など、
残っていて困らないものはそのまま)ので、何を捨てるかは窓ごとに `setPresented` のコメントに書きます。

**新しいウインドウ/タブで本を開く**経路は `BookWindowOpener.open(_:to:from:)` の1本に集約されて
います(フォルダをファイルブラウザで開くのは `BookWindowOpener.openFolder`。ウインドウを見つけて置く後半は共有)。行き先は `BookOpenDestination`(引き継ぐ新ウインドウ/必ず通常/必ずシークレット/タブ)、
使う WindowGroup は `BookWindowGroup.id(for:inheritingFrom:)` が決めます。タブにだけ
「通常/シークレットを選ぶ」版が無いのは、1枚のウインドウに記録の残るタブと残らないタブが
混ざるとタイトルバーから区別できなくなるためです。既に開いている本は
`LaunchCoordinator.openAppState(forBookAt:isPrivate:)` で**同じ性質のウインドウ**を探して前面に
出します。同じ本かどうかは綴りの違い(濁点の持ち方・`/private`・末尾のスラッシュ)を除いて比べます(`PlaceKey`。2026-12-27。
以前は文字の完全な一致で、綴りだけ違うパスで開くと同じ本が 2 つのウインドウで開いた)。

Finder / Dock からの「開く」は `AppDelegate.application(_:open:)` が受け、
`FinderOpenBehavior`(置き換える/新しいタブ/新しいウインドウ)と、最前面の**同じ性質の**
コンテンツウインドウ(`frontmostContentAppState(matchingPrivacy:)`)で行き先を決めます。

## メニューバーと MenuBarMenuGate

メニューバーは `QooViewerApp` の `.commands` に並べ、ファイル・編集・表示・移動の中身は `App/MenuBar/` の 1 メニュー 1 型
(`MenuBarCommands`)にあります(2026-12-20)。フォーカス中のウインドウの値は `QooViewerApp` の本体が読んで `MenuBarContext` で渡します ――
`Commands` の型の中で `@FocusedValue` を読むと、届かない・古いまま残るという報告があります。File / Edit(
ブックマーク・レイアウト・メタデータの編集もここ)/ View(`CommandGroup(after: .toolbar)` で
標準の View メニューへ統合)/ Move(`CommandMenu`)/ Home(`CommandMenu`、2026-09-15)/ Window。
ホーム画面(本棚・ファイルブラウザ)向けの項目の割り振りは [09](09-ui-and-windows.md#メニューバーのホーム画面の項目)。

**macOS 26 では、メニューを開いている最中にメニュー項目が作り直されるとアプリが落ちます**
(`NSContextMenuImpl` の行高キャッシュの範囲外アクセスで `NSRangeException`)。SwiftUI の
`Commands` は `@FocusedValue` や `ObservableObject` の変化のたびに項目を作り直すため、
「ユーザーの操作と無関係に非同期で変わる値」(見開きのデコード完了、履歴の再検証、
コレクションの存在確認、スライドショーの境界到達 …)がそのまま流れると危険です。

対策は3段です。

1. `MenuBarMenuGate.shared.run(key) { ... }`: メニューが開いている間は更新を保留し、閉じて
   1ランループ後にまとめて適用する。同じ key の保留は最後の1つだけ残す。
2. `MenuBarMenuGate.onMenuBarMenuDidClose(key)`: 「閉じたら一覧を最新化する」処理の登録。
   `NSMenu.didEndTrackingNotification` を各所で自前購読するとゲートとの実行順が定まらないので、
   必ずゲート経由にする。
3. **メニュー項目の数を状態で変えない**: 条件で項目を出し分けるのではなく、常に同じ項目数で
   `.disabled` にする。項目数が変わる更新は再構築を引き起こす。

同じ理由で、`RecentFilesStore` の `@Published` は「値が同じなら代入しない」
(`@Published` は同値でも `objectWillChange` を発火する)。原因を突き止めた手順は
[12](12-verification-and-debugging.md#メニュー再構築の現行犯逮捕) にあります。

## 通知(NotificationCenter)

保存データの行の変更は SwiftUI の再描画を自動では起こしません。行を書いたストアが通知を投げ、購読側が読み直す
方式で統一しています。**表ごとに書く口は 1 つ(ストア)で、通知を出すのもその口だけ**です(2026-12-20。以前はビューアも
ブックマーク・読書位置を直接書いて通知していた)。中身は `SavedDataChange`(変わった本 ―― 1 冊・付け替えの新旧・全部 ―― と、
操作したページ・番号だけ・表紙の結果の印)で、受け手は `concerns(_:)` で自分の本かを見ます。

| 通知名 | 投げる側 | 中身 | 購読側 |
|---|---|---|---|
| `bookmarksDidChange` | `BookmarkStore` | 本。番号を振り直しただけなら `renumberedOnly` | `ViewerViewModel`(`renumberedOnly` は読み飛ばす)、書き出し VM、環境設定「シークレットフォルダ」の件数 |
| `layoutDataDidChange` | `LayoutStore` | 本、任意で `focusPageKey`(`noteEditedPage`) | `ViewerViewModel`(16ms のデバウンス)、編集 VM、書き出し VM、`CoverOverrideController`、`CollectionCoverExtractor`、`FileBrowserThumbnailProvider`、ホームの各ビュー、「シークレットフォルダ」の件数 |
| `bookMetadataDidChange` | `BookMetadataStore` | 本 | `ViewerViewModel`(ツールバーの表示名)、書き出し VM、メタデータの編集、`MetadataGenerator`、`SidePanelLibraryTreeModel`、「シークレットフォルダ」の件数 |
| `lastShownDisplaySettingsDidChange` | `ReadingStates`(読み方向・見開きが変わったときだけ) | 本 | 編集 VM |
| `recentFilesLimitDidChange` | `AppPreferences.recentFilesLimit` の変更 | ― | `RecentFilesStore` |
| `collectionsDidChange` | `CollectionStore`(`notifyChanged`) | 本に関わる変更のときだけ本(複数の本にまたがる一括削除では無し)。表紙の結果だけなら `isCoverResult` | `CollectionCoverExtractor`、「シークレットフォルダ」の件数 |
| `booksDidRelocate` | `BookRelocationNotice.post`(本を開いたとき・`BookRecordRelocator`) | 付け替えの新旧(`BookRelocationNotice`) | bookID を握っている画面・VM(書き出し VM、編集 VM、メタデータの編集 など) |

約束事:

- 購読は `NotificationCenter.onMain(_:object:_:)`(`Services/NotificationObserverTokens.swift`)で登録する。メインで届き、
  戻り値(`AnyCancellable`)を手放せば解ける。`Task { @MainActor in }` で受けると余分な非同期ホップが増える。
- 書いた側は、通知とは別に自分で読み直さない(ビューアの一覧も、自分の追加をストアの通知で読み直す)。
- 本を開く途中(ビューアの init)から書く口は、一覧の組み直しと通知をメインの次の番で行う(`BookmarkStore.postChangeNextTurn`)。
- `deinit` の中で `MainActor.assumeIsolated` は使わない(メインスレッド以外で解放された瞬間にトラップする)。購読は手放せば
  解けるので、`deinit` に後始末を書く必要は無い。

## 並行処理の規約

- 既定隔離が `MainActor` なので、**メインアクターの外で使うものには `nonisolated` を明示する**
  (型・関数・static プロパティ・enum の計算プロパティ)。対象は `PageLoader`(actor)、
  `BookLoader` の走査、各 Exporter、`DirectoryBrowser`、`SiblingFinder`、
  `MetadataRulesStore` の static な読み取り(qooMeta)、`SmartLibraryScanner`、`ItemStatus`、`StoredBookLocator` など。
  正典は `Services/Archives/ArchiveReading.swift` 冒頭のコメント。
- 書庫の reader(`ArchiveReading`)は `Sendable` ではなく、スレッドセーフでもない。
  **`PageLoader`(actor)の中でだけ触る。** デコード(CPU 負荷)は actor の外の `Task` で行い、
  actor をブロックしない。
- メインアクターの外へ渡す値は、SwiftData のモデルをそのまま渡さず、メインアクターにいるうちに
  `Sendable` な値(UUID・Data・String)へ写し取る(`CollectionStore.scheduleExistenceRefresh`、
  `LibraryCleanupViewModel.ExistenceProbe`)。
- `[weak self]` で受けた self は、`await` をまたぐ前に `guard let` で強参照へ変換する。
- 結果の反映は世代番号(`generation`)で「自分が最新か」を確かめてから行う。走行中に来た要求は
  捨てずに、完了後に1回だけやり直す(`ReadTurns`)。
- `@Published` の購読(`$prop.sink`)は**値が書き換わる前**(willSet)に届く。購読の中で
  同じプロパティを読むと1つ前の値になる。sink が受け取った新しい値を使う
  (`AppPreferences.pageImageCacheLimitBytes(forMB:)` のコメント)。
- **利用者のファイルに触るブロッキング I/O は `FileSystem.run` の中で行う**(`Services/FileSystem/FileSystem.swift`。ファイルブラウザの操作・一覧から
  始まり、2026-10-06 の応答性の点検で本の読み込みの走査・目次などの取り込み・兄弟の一覧・コレクションの実在確認・ドロップの振り分け・
  自動登録フォルダ・FSEvents のストリームの生成も移した)。
  `Task.detached` は協調スレッドプールの上なので、応答しない共有でブロックするとプールごと止まる。`FileSystem` は
  投入ごとに新しい serial queue を作って走らせる。その中では `Task.isCancelled` が常に false なので、
  取り消しは `Cancellation.isRequestedInCurrentScope` で読む。マウント表(ローカルか・同じボリュームか)は
  `VolumeTable`(`FileSystem.volumes()`)で、ファイルシステムに触れずに答える。
- セキュリティスコープ付きブックマークの解決は、未接続のボリュームで秒単位ブロックする。
  **表示のためにメインスレッドで解決しない**(→ [10](10-sandbox-and-security.md))。

### 応答しないかもしれない場所の読み取り

マウントされたまま応答しない共有への読み取りは、いつまでも戻らないことがあり、止める手段もありません。2026-12-27 までは期限・止まった場所を
飛ばすこと・重ねないことを所ごとに書いていて、待つ長さが 2〜60 秒の 9 通りあり、無い所では 1 冊のために全部の本の確かめが止まりました。いまは
`Services/FileSystem/StalledReads.swift` の 3 つだけを使います。呼ぶ側に期限の値・旗・番号を置きません。

| 口 | 使う所 |
|---|---|
| `FileSystem.each(_:at:urgency:_:)` | 何冊・何か所もの確かめ。`FileSystem.read(at:)` は 1 か所の形 |
| `FileSystem.stallLimit`(30 秒) | 「応答しない」と見切る、1 件も進まない時間。`withDeadline` の既定もこれ |
| `ReadTurns` | 同じものの読み取りを重ねない。走っているものが返ってから、最新の頼みだけを読む(`.latestWins`)。スマートライブラリの探索だけは走っているものの答えを使う(`.join`。変化は `invalidateScan` が捨てて知らせる) |

- **答えが nil なのは「応答しなかった」で、「無い」ではない。** 共有が戻らないときも、失敗(`EIO`・`ETIMEDOUT` など)を返したときも nil。呼ぶ側は前に分かっていた状態を残し、保存データ・履歴・一覧の行を消さない。
- **場所(ボリューム)ごとに分けて同時に読む。** 1 つの場所は 8 人まで(自動登録フォルダ 20 個の走査が 4 人で 31 ms、8 人で 23 ms、それより
  増やしても変わらない。2026-12-27 の実測)。
- **止まったら、共有はその場所の残りを読まず、ローカルは止まった 1 件だけを飛ばす。** この Mac のボリュームには、ほかのアプリが中身を出す
  クラウドのフォルダもある ―― 1 件で全部を飛ばすと、この Mac の本が全部「応答しない」になる。戻らない代わりに**接続が切れた失敗**
  (`ETIMEDOUT`・`ENOTCONN` など)が返ったときも、止まったのと同じに扱う(1 件ごとに失敗するまで待つと、冊数の分だけ延びる)。
  1 ファイルの破損でも返る `EIO` などは、その 1 件だけを nil にする。フォルダを頼んだときに、その中の
  1 つが失敗しただけなら(開けない子フォルダ、中にある別の共有のマウント先)、読めた答えをそのまま返す(`ReadProgress.note`)。
- **時間は「1 件も進まない間」で数える。** 進んだ印は `FileAccess` の読み取りが返るたびに付く。`FileSystem.run` の外で読む仕事
  (`PageLoader` は書庫のページを actor の上で読む)の印も同じに付く(2026-12-29)。待つ合計を決めている所(ページ送りの絵の待ち)は
  `countsProgress: false` で数えない。遅くても進んでいる間は切らない。30 秒は macOS の
  SMB が「サーバーから何の返事も無い」とみなす時間(`man nsmb.conf` の `max_resp_timeout` の既定)。
- **止まった読み取りが残っている場所を、裏の仕事(`urgency: .soon`)は読み直さない。** 応答が戻るか、ボリュームの着脱で忘れる。見切った
  読み取りが**失敗ではない答えで**初めて戻ったときに 1 回だけ、付いたのと同じ知らせ(`volumeChanges` の `.mounted`)が流れ、待っていた画面が
  読み直す(失敗で戻ったのまで知らせると、共有が落ちている間、読み直してはまた止まるのを繰り返す)。利用者が押した操作は、直っているかもしれないので読む。
- **本を 1 冊まるごと読む仕事(`BookLoader.load`・ページの読み出し)は、`each` ではなく `withDeadline` で包む**(2026-12-29。書き出し・表紙・
  保存データの読み込み・編集ウインドウなど。包まないと、読む途中で止まった 1 冊のために残りの本も中止も止まる)。ビューアで開くときは包まない ――
  札の「中止」で利用者が止める。途中で放せない reader を使う仕事も見切らない(サイドパネルの本の中身。→ [09](09-ui-and-windows.md))。
- **30 秒で見切らないもの**: 待つ相手が場所の応答ではないもの ―― ゴミ箱への移動の完了の知らせ(120 秒)・QuickLook の動画の絵(8 秒)・
  リソースモニタの集計(1.5 秒)・StackNest(15 秒)・終了の前の片付け(10 秒)・ページ送りの絵の待ち。
- **ネットワーク上では調べないままにするもの**: ツリーの三角・サイドパネルの章フォルダの印・「フォルダへ移動…」の候補・フォルダの大きさ・見張り
  (応答の有無ではなく、行や 1 文字ごとの往復で遅くなるのを避けるため)。
- テストは `FileSystem.$stalling` に `StallTesting`(qooViewerTests/Support)を差し込み、止まる場所と時計を作る。

**待っている印は、どれも 0.4 秒を過ぎてから出す**(`WaitIndicator.delay`。以前はすぐ・0.25・0.3・0.4 秒と所ごとに違った)。本のウインドウは札
(`BookOpening.waitToOpen`)、道具のウインドウは帯(`PendingBookOpens`)、一覧は `DelayedProgressIndicator`、ほかの見た目は `.shownAfterWaitDelay()`。

### 小さな共通部品

どの機能にも属さない処理は、次の部品にあります(2026-12-28 に全ソースを読み、独自に書いていた所を置き換えました)。**新しいコードを
書く前に、ここと各章の窓口を見て、同じ処理が無いことを確かめてください。**

| 部品 | 受け持つこと |
|---|---|
| `Models/Clamping.swift` | 範囲に収める(`ClosedRange.clamping`)・範囲の外なら nil の添字(`[safe:]`)・あふれない足し算(`addingClamped`) |
| `Models/NameSorting.swift` | Finder と同じ名前順(`sortedByName`)・値が無いことのある 2 つの前後(`Optional.compare` / `precedes`) |
| `Models/NonBlankText.swift` | 前後の空白と改行を落とす(`trimmed`)・空なら nil(`nonBlank`)・打たれたパス(`typedPath`。末尾の空白は残す)・名前の重複(`isSameName`) |
| `Models/UniquedSequence.swift` | 先のものを残して重複を除く(`uniqued(by:)`) |
| `Models/DelayedTask.swift` | 遅らせる(`Task.after`)・取り消しの伝わるメインの外の計算(`Task.offMain`)・見に行って待つ(`Task.poll`)・区切ってメインを譲る(`forEachBatch`)・まとめて 1 回(`CoalescedWork`)・頼まれた順に 1 つずつ(`SerialWork`。前の仕事の `Task` を控えて待つ書き方をしない) |
| `Services/ResultWaiters.swift`・`Services/ConcurrencySlots.swift` | 同じ結果を待つ人の束・同時に走らせる数の枠(待ちの取り消しは待ちごとの id で) |
| `Models/RecencyOrdered.swift`・`Models/CappedMemo.swift` | 使った順に手放す入れ物・上限で丸ごと忘れる控え |
| `Models/UndoHistory.swift`・`Models/NavigationHistory.swift` | 取り消し / やり直しの積み場所・戻る / 進む |
| `Models/ByteReading.swift`・`Services/PDFDictionary.swift`・`Models/RegisteredType.swift` | バイト列から整数を読む・PDF の辞書から値を取る・拡張子に登録された種類 |
| `Models/SavedFolder.swift` | パスで覚えるフォルダの一覧(→ [06](06-persistence.md#移動リネームへの追従)) |
| `Views/TextWidth.swift`・`Views/ListWindow.swift`・`Views/Settings/SettingsControls.swift` | 文字の幅の実測・一覧ウインドウの部品・環境設定の行 |
| `ViewModels/LayoutChangeRedraw.swift` | カバーの切り出し位置が変わったら描き直す(`@StateObject` で持つだけ) |

## データの流れ(本を1冊開くとき)

1. 入口(ホームのコレクション・ドロップ・Finder・履歴・サイドパネル・隣の本)が
   `BookOpenRequest` を作る。複数の画像なら1冊のその場限りの本、それ以外は先頭1件だけ。
2. `BookOpening.open(request:)` が前の本のセキュリティスコープを閉じ、新しい URL を開き、
   `BookLoader.load(from:progress:)` の走査を `FileSystem` の上で走らせる(→ [04](04-book-loading.md))。
3. 返ってきた `MangaBook` について、4つのストアで bookID の追従(inode による移動検知)、
   履歴の記録、`LastActiveBookStore` の更新、隣の本の一覧の再読み込みを行う。
4. `ContentView`(`ViewerHandoff`)が `ViewerViewModel` を作って最初の見開きを待ち、揃ったら `ViewerView(...).id(book.id)` を
   作り直す。`ViewerViewModel.init` が
   レイアウト設定の適用・鍵の解決・読書位置の復元・`PageLoader` の生成を行う
   (→ [07](07-page-order-layout-bookmarks.md))。
5. `loadCurrentSpread` → `PageLoader.pageImage(at:)` → デコード → `currentImages` →
   `ViewerView.pageArea` が描画(→ [05](05-page-display-and-memory.md))。
6. 同時に本全体の下調べ(寸法・サムネイル)、EPUB/PDF/ComicInfo からの初回取り込み、
   自動レイアウトが非同期に走る。
