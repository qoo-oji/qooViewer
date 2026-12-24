# 構成の調査(リファクタリングの下調べ、2026-12-18)

依頼: 型や責務の分け方そのもの(ファイル・型の構成)を見直す。コードには触らず、今の構成の問題を一覧にする。何をどう直すかは依頼者が決める。

## 調べ方

| 項目 | 内容 |
|---|---|
| 対象 | `qooViewer/` の Swift 492 ファイル |
| 手段 1 | 型の宣言ごとの行数(波括弧の対応で数えた。scratchpad の `typespans.py`) |
| 手段 2 | 大きい型の関数・入れ子の型の一覧(行番号つき。`members.py`)から、責務のまとまりを読み取った |
| 手段 3 | 重複の検出(`duplicate-implementations-audit-2026-12-18.md` の手段 1・2)で出た組のうち、「分かれている意味が無い」もの |
| 確かめた範囲 | 下の表の「問題」は、関数の一覧と、名前を挙げた箇所のコードを読んで確かめた。型の全文は読んでいない |
| 直すときの決まり | 見える振る舞いを変えない。1 段に 1 つの型か責務だけを動かす。段ごとに前後のコードの量を数える |

## 1. いくつもの型にまたがる問題

| # | 問題 | 今の姿(確かめた所) | 直し方の案 |
|---|---|---|---|
| R1 | ウインドウの端に寄ると出る部品の仕組みが、2 つの View に 3 つ書かれている | ツールバーとプログレスバーの自動表示は `ViewerView`(`scheduleToolbarReveal`・`scheduleProgressBarReveal`・`revealToolbarNow`・`revealProgressBarNow`・`isAutoRevealBandStillActive`、3801〜4003)、サイドパネルの自動表示は `ContentView`(`scheduleSidePanelReveal`・`cancelPendingSidePanelReveal`・`isSidePanelRevealBandStillActive`、1840〜2077)。待つ・取り消す・待ち明けに帯を確かめ直す、の手順が 3 回書かれている。互いに譲り合うために `AppState` の `isChromeAutoRevealed`・`isSidePanelRevealed`・`hideAutoRevealedChrome`(閉包)を使っている | ウインドウごとに 1 つの「端の自動表示」の型を作り、3 つの部品をそこへ登録する。譲り合いはその型の中で決め、`AppState` の橋渡しの値と閉包を消す |
| R2 | 本を開く・窓を作る処理が 4 か所に分かれている | `AppState`(`open` 系・`openSibling`・`openInSequence`・`OpenIntent`・`OpenWait`・シークレットへの回し、1185〜2700 のおよそ 1,500 行)、`QooViewerApp`(`openNewWindow`・`openNewTab`・`openInNewWindow`・`openPickedURLInNewWindow`・`openURLPreferringFocusedWindow`・`openRecentAccordingToPreference`)、`AppDelegate`(`performExternalOpen`・`openInPrimaryWindow`・`openStackNestReferences`)、`BookWindowOpener`(`open`・`openSecretBookPrivately…`・`openFolder`)。窓を作る経路は `BookWindowOpener.open` と `QooViewerApp.openInNewWindow` の 2 本(CLAUDE.md の rules にも 2 本と書かれている) | 「本を開く」を 1 つの型にまとめる(どの窓で開くか・窓を作るか・待つ・後の依頼が勝つ)。`AppState` は窓の状態だけを持つ。窓を作る経路は 1 本にする |
| R3 | フォルダを見て回る状態が 3 つある | `FileBrowserState`(1,759 行)、`SidePanelBrowserState`(640 行、サイドパネルのフォルダ一覧)、`BookContentsBrowserState`(991 行、本の中身)。B13 で一覧の作り方・並べ替え・戻る/進むは共有したが、読み直しの契機・選択・名前の変更などはそれぞれが持つ | 調べた結果、直さない(3 節) |
| R4 | 分かれている意味の無い分割 | `KeyBindingStore` のキー用とマウス用の `resolvedAction`・`assignedAction`・`add…Binding`・`remove…Binding`(表は同じ形。保存は既に同じ関数)、`init` と `reloadFromDefaults` の同じ組み立て。`AppState` の `setMenuShownBook`・`setFileBrowserMenu`・`setHomeMenu`(違うのは書くプロパティだけ)。`SmartSort.sortedComparingBooks`(テストの比べ相手としてだけアプリにある 2 つ目の並べ方)。`ImageExporter.writeSinglePage`・`writeCombinedImage`(中身が同じ)。開いていない本の書き出しの依頼の型が `FileBrowserBookSheet` と `HomeBookExportRequest` の 2 つ。`LayoutStore` の `setReadingDirectionOverride`・`setForcedDisplayMode`・`setContrastCorrectionEnabled`・`setPageOrderOverride`(違うのは書く列だけ) | 片方を消す・1 つに統合する |
| R6 | 共通部品「記録から本の今の場所を割り出す」(`ItemStatus.judge`)の答えを自分の形へ直す所が 15 か所あり、ゴミ箱・判定できないときの扱いがそれぞれ違う | 下の「R6 の内訳」。同じ `LibraryImportExportService` の中だけで 3 通り(`locate`、`makePendingItems` は `locate` と同じループをもう 1 回書いたもの、レイアウトの書き出しは `LayoutStore.resolvedURL`、コレクションの書き出しは `CollectionStore.existingURL`)を使い、ゴミ箱の扱いが表ごとに違う。`LayoutStore.resolvedURL` は `BookURLResolver.resolvedURL` へ渡すだけの包み | 窓口 C に「開くための場所」「在るかの判定」など用途ごとの答えを足し、包みを消す。ゴミ箱の扱いは、理由が書かれている側(コレクションの一覧 H2・編集ウインドウ O-11・履歴の文言)に揃え、「以前どおり」としか書かれていない側(書き出し・読み込み)をどちらにするかは依頼者が決める |
| R7 | ファイル操作の取り消しで「作ったそのものか確かめ、違えば理由を出す」が 5 回書かれ、毎回 `FileSystem.run` を 2 回呼ぶ | `FileCommands.swift` の 143〜147・303〜307(コピーの取り消しと `TransferUndo.trashCreated`。コピーの取り消しは `trashCreated` に「置き換えた元を戻す」を足しただけの写し)、579〜582(名前の変更)、666〜670(一括の名前の変更)、852〜855(新しいフォルダ) | 「確かめて理由を出す」を 1 つの関数にして `FileSystem.run` 1 回で済ませる。コピーの取り消しは `trashCreated` を呼んでから元を戻す形にする |
| R8 | ファイル操作の「ロックされた項目を尋ねる」が 4 回書かれている | `FileBrowserOperations` の移動・コピー(315〜)、ゴミ箱・完全に削除(463〜)、名前の変更(545〜)、一括の名前の変更(656〜)。どれも「ロックされた項目を `FileSystem.run` で選ぶ → `confirmLockedItems` で尋ねる → 続ける / 飛ばす / 中止に振り分ける」。違うのは選び方(移動は `movingIsBlockedByLock`、ゴミ箱と名前の変更は `isLocked`、完全な削除は `containsLockedItem`)だけで、これは操作ごとに意味がある | 選び方を引数に取る 1 つの関数にする(振り分けの各分岐が本当に同じかは直す段で突き合わせる) |
| R9 | 「保存してある本を開く前の確かめ」が 4 通りあり、答えの型も 4 つ | コレクション(`CollectionItemOpenProbe`・`CollectionItemOpenTracker`、答えは `BookLocation`)、スマートライブラリ(`SmartBookOpenProbe`、答えは `Presence`)、履歴(`RecentFilesStore.resolveForOpening`、答えは `OpenFailure`)、編集ウインドウ(`StoredBookLocator`、答えは URL か失敗)。どれも「窓の待ち札を出す → 期限つきで `FileSystem` の上で確かめる → 待った後に機能の ON/OFF と後の依頼を確かめる → 在れば開く・無ければ理由・期限切れは知らせ」。期限は 3 つとも `CollectionItemOpenProbe.limit` を借りている。画面の側にも `SmartLibraryContent.withResolvedURL`・`withResolvedURLs` と `CollectionDetailView.withExistingURL` の同じ形の包みがある。スマートライブラリはブックマークを持たない(パスだけ)ので材料は違う | 確かめの流れ(待ち札・期限・待った後の確かめ・結果の振り分け)を 1 つにし、材料(ブックマークかパスか)と「無いときの文言」だけを呼ぶ側が渡す。答えの型は R6 の答えと 1 つにする |
| R10 | 同じ保存データの表を、ストアの外からも書き、変更の知らせを書いた側が自分で出している | ブックマークの行は `BookmarkStore` のほか `ViewerViewModel` が直接書き・消し(726・729・2476・2541)、そのたびに `.bookmarksDidChange` を自分で出す(596・735・2113・2479・2563)。コメントに「知らせ忘れで編集ウインドウの一覧が古いまま残った」不具合が 2 回(段 2 の PLN-19、2026-09-25 の監査)。読書位置の行は `ViewerViewModel`・`LibraryImportExportService`・`LibraryDataPruner` がそれぞれ直接書く(読書位置のストアは無い)。知らせの中身は `"bookID"` の文字列の鍵で、11 か所に書かれている | 表ごとに書く口を 1 つ(ストア)にし、知らせはその口だけが出す。知らせの中身は型にする |
| R11 | `FileSystem.run` の中で、渡されたファイルの窓(`access`)を使わない呼び出しが 27 か所 | `{ _ in … }` の形。中身は 2 種類: (a) 窓を通さずにファイルを読む(`ImageDecoder.headerInfo(ofFileAt:)`・`pixelSize(ofFileAt:)`、アイコンの描画、動画のサムネイル、StackNest の読み込み、ゴミ箱の有無、名前の長さの確かめ、見張りの作成など)、(b) ファイルに触らない計算(JPEG への変換・デコード。`FileBrowserThumbnailProvider` 737・835、`CollectionCoverStore`、`CollectionTileImageStore`) | (a) は窓に足りない入口(画像の寸法など)を足して窓を通す。(b) を `FileSystem` の枠で走らせてよいか(応答しない共有を待つための枠を計算が占める)は 1 件ずつ確かめて決める。**1 件ずつ確かめた結果(30 か所。多くは合意済みの口で読んでいて、変えない)は [file-operations-plan-2026-12-20.md](file-operations-plan-2026-12-20.md) の表 7** |
| R12 | サムネイルの「控えにあれば使う、無ければ作って JPEG にして控える」が 3 回書かれている | `FileBrowserThumbnailProvider.run` の本の表紙(706〜)、動画(759〜)、そのほかのファイル(778〜)。種類ごとに作り方が違うのは意味があり、前後の控えの手順は同じ | 控えの手順を 1 つの関数にし、作り方だけを渡す |
| R5 | 保存データの窓(ストア)が `ViewModels/` に置かれている | `BookmarkStore`・`LayoutStore`・`CollectionStore`・`RecentFilesStore`・`BookMetadataStore`・`SecretFolderStore`・`SmartLibraryStore` ほか。画面の状態(`FileBrowserState`・`WelcomeLibraryState` など)と同じフォルダにある | 置き場所だけの話。動かすかどうかは依頼者が決める(優先度は低い) |

### R6 の内訳(`ItemStatus.judge` を呼んで自分の答えへ直す所)

| 包み | 使う所 | ゴミ箱の中まで追ったもの | 判定できないとき | 違いの理由がコメントにあるか |
|---|---|---|---|---|
| `BookURLResolver.resolvedURL` | 書き出しの一覧、`BookExportViewModel` | 在る | 記録したパスを返す | 「以前どおり」のみ |
| `LayoutStore.resolvedURL` | レイアウトの書き出し、`BookmarkListView`、`BulkRenameBookmarksSheet` | 在る(上へ渡すだけ) | 同上 | 無い(渡すだけの包み) |
| `LibraryImportExportService.locate` と `makePendingItems` | 読み込み・書き出し、コレクションへの登録待ち | 在る | 次のブックマークへ。最後に記録したパス | 「以前どおり」のみ |
| `CollectionStore.existingURL` | コレクションの書き出し、`BookSequence`、`CollectionCoverExtractor` | 無い | 無い | あり(コレクションの一覧と同じ扱い) |
| `BookLocationResolver` | コレクションの実在の確かめ | 無い(見つからない) | 場所を確定できない | あり(2026-09-19 監査 H2、ユーザー決定) |
| `StoredBookLocator.resolveNow` | 編集ウインドウの「開く」 | 無い | ゴミ箱の外なら記録したパス | あり(監査 O-11) |
| `RecentFilesStore.probeForOpening` | 履歴から開く | 「ゴミ箱の中」と出す | 見つからない | あり(文言を分ける) |
| `RecentFilesStore` の掃除(700〜) | 履歴の掃除 | 落とす | 落とす | 「以前どおり」のみ |
| `BookExistenceProbe`(`BookSavedDataEraser.swift`) | 保存データの掃除 | 追った先を使う | 消さない側 | あり |

| `AutoRenameService`(609〜) | 自動リネームの対象フォルダの移動を追う | 追った先を使い、ゴミ箱の中かを添える | 使わない | あり |
| `LastUsedFolderMemory` | 最後に使ったフォルダ(パネルの最初の場所) | 無い | 無い | あり |
| `FolderSettingBookmarks` | パスで覚えた設定のフォルダの移動 | 無い(動いたにしない) | 無い | あり |
| `LastActiveBookStore` | 起動時に開き直す本 | 無い | 無い | あり |
| `HomeInspectorBookView`(356〜) | ホームのインスペクタ(コレクションの本) | 無い | 記録したパス(ゴミ箱の中かは見ない) | 「以前どおり」のみ。`StoredBookLocator` は同じ材料でゴミ箱の外に限る |
| `HomeInspectorTagsSection`(294〜) | Finder タグの読み書き | 無い | 素の URL で続ける | 無い |

判定のあとに「スコープを開いて中身を読む」までが同じ形の所も多い(`locate`・`makePendingItems`・レイアウトとコレクションの書き出し・履歴の掃除・インスペクタ 2 つ)。窓口 C に「割り出してスコープの中で読む」入口が無いため、それぞれが書いている。

## 2. 大きすぎる型

行数は型の宣言の中だけ(同じファイルの他の型は含まない)。

| 型 | 行数 | 今持っている責務(関数の一覧から) | 問題 | 直し方の案 |
|---|---|---|---|---|
| `ViewerView` | 4,450 | イベントの見張り(スクロール・右クリック・ページ一覧を閉じる)、画像の書き出しと本の書き出しの流れ(875〜1220)、ツールバーと右クリックメニュー(1964〜2640)、ページの描画の寸法・スクロール・拡大(2649〜3460)、入力の振り分け(3403〜3615)、窓の見張りと端の自動表示(3628〜4003)、メニューの操作の実行(`perform`、4031〜4177)、ブックマーク・トースト・原寸の窓 | View が描画のほかに、書き出しの流れ・拡大の計算・入力の振り分け・窓の見張りを持つ | 書き出しの流れを 1 つの型へ、拡大とスクロールの計算を描画から切り離した型へ、端の自動表示は R1 へ |
| `ViewerViewModel` | 4,248 | ページ送りと送りの列、絵の読み込み・横長の判定の控え、ブックマーク、本の中の書誌・目次の取り込み(ComicInfo・EPUB の目次・PDF のしおり、2206〜2490)、スライドショー、拡大・ルーペ、最初/最後のページの扱い、読書位置の保存、レイアウトの解決と操作、画像の回転 | 1 冊を読む状態に、取り込み・スライドショー・レイアウトの解決が同居している | 本の中の書誌・目次の取り込みを 1 つの型へ、スライドショーを 1 つの型へ、見開きの組み立て(レイアウトの解決)を 1 つの型へ |
| `AppState` | 2,717 | 本を開く(R2)、メニューバーへの橋渡しの値(476〜905)、最後に開いた本、ドロップ、シークレットへの回し、アクセス権のスコープ | 窓の状態のはずが、開く処理の大半とメニューの橋渡しを持つ | R2 で開く処理を外す。メニューの橋渡しの値を 1 つの型へ |
| `CollectionStore` | 2,534 | 引き方と控え、作る・消す・動かす、登録待ちの項目、表紙の状態、自動フォルダの同期(1321〜1500)、実在の確かめ(1583〜1785)、同期フォルダの状態、見つからない本の掃除(1915〜2073)、取り消しの控えと復元(2134〜2510) | 行の窓のほかに、同期・実在の確かめ・掃除・取り消しを持つ | 同期と実在の確かめと掃除を 1 つの型へ、取り消しの控えと復元を 1 つの型へ |
| `QooViewerApp` | 2,422 | シーンとメニューバー(`body`、707〜1988 のおよそ 1,280 行)、本を開く・窓を作る(R2)、保存先の初期化と終了時の後始末 | メニューバーの全部が `body` の中 | メニューごとに `Commands` の型へ。開く処理は R2 |
| `AppDelegate`(同じファイル) | 759 | 起動・終了、外からの「開く」、Dock のメニュー | 外からの「開く」が R2 の 1 つ | R2 |
| `PageLoader` | 2,341 | 絵の控え、回転、サムネイル、ページの寸法の下調べ(rar の走査を含む)と保存、先読み、デコードの枠、PDF の描画と控え、ComicInfo の読み取り、ネットワークの読み取り | 1 つのアクタに寸法の下調べと保存、PDF の控えまで入っている | ページの寸法の下調べと保存を 1 つの型へ、PDF の文書の控えを 1 つの型へ(アクタの境界は保つ) |
| `ContentView` | 2,157 | 窓の環境・見張り・一生、起動時の動作、窓の位置の復元(1197〜1330)、サイドパネル(1650〜2077、自動表示を含む)、本の中身の一覧の同期 | 窓の位置の復元とサイドパネルの自動表示を View が持つ | 窓の位置の復元を 1 つの型へ、自動表示は R1 へ |
| `FileBrowserTreeView.Coordinator` | 1,476 | FSEvents の見張り(398〜574)、焦点と展開状態の保存・復元(719〜842)、場所を見せる(874〜943)、ボリューム・子の読み込みと右の一覧との突き合わせ(962〜1245)、`NSOutlineView` のデータ元と代理、よく使う項目のドラッグ、ネットワークのサーバーの発見と接続(1551〜1743)、右クリックメニュー | 表示の代理が、ツリーの中身(行の木・読み込み・見張り)とサーバーの発見まで持つ | ツリーの中身を 1 つの型へ、サーバーの発見と接続を 1 つの型へ。代理は表示だけにする |
| `FileBrowserState` | 1,697 | 移動と履歴、スクロール・焦点・クイックルックの依頼、一覧の読み直し、リンク先、選択・頭文字、名前の変更の依頼、ファイルの変化の見張り | 一覧の状態と「表示への依頼」が同じ型にある | 表示への依頼(スクロール・焦点・クイックルック・名前の変更)を 1 つの型へ |
| `AppPreferences` | 1,549 | 設定の鍵と値、移行、キャッシュの設定をキャッシュへ当てる(`applyThumbnailDiskCacheSettings` ほか)、機能の ON/OFF、書き出しの形式ごとの設定 | 設定の値の型が、キャッシュへ当てる処理まで持つ | キャッシュへ当てる処理を、キャッシュの側(または `AppStores`)へ |
| `SmartLibraryContent` | 1,102 | 格子の表示、キー・クリック、右クリックメニュー、開く前の確かめ(2044〜2110)、書き出し・コピー・ドラッグ | 開く前の確かめを View が持つ。`CollectionDetailView` と同じ並びの関数(見つからない本・切り抜きの基準・開く・書き出し・コピー・ドラッグ)を持つが、本の型が違う(パスだけの本とコレクションの行) | 確かめは R9 へ。残りは画面ごとの違いがあり、まとめない |
| `CollectionDetailView` | 1,000 | 格子の表示、右クリックメニュー、開く前の確かめ(250〜290)、書き出し・コピー・ドラッグ | 同上 | 確かめは R9 へ |
| `SidePanelView` | 1,094 | 上段のフォルダ一覧・下段・つまみ、行のクリックで移って画像を開く(`moveAndShowImages`。待ち・後の依頼の確かめを含む) | 開く前の確かめと待ちを View が持つ | R2・R9 と一緒に考える |
| `BookmarkEditorView`・`BookmarkDetailPane` | 926・963 | 左の本の一覧と右のページの一覧。ダブルクリックの見張り・窓が閉じるときの後始末・窓を閉じる、が両方にある | 両方とも共有の部品を呼ぶ数行で、中身(開くもの・手放すもの)は違う | 直さない |
| `LibraryImportExportService` | 1,504 | 書き出し(表ごと)と読み込み(表ごと)、本の場所の手がかり | 1 つの表の書き出しと読み込みが離れた所にある。4 つの関数が同じストアの組を引数で受ける | 表ごとに書き出しと読み込みを並べる。ストアの組を 1 つの値にする |

## 3. 調べて、直さなくてよいと判断したもの

| 対象 | 分かれている理由 |
|---|---|
| R3 サイドパネルのフォルダ一覧(`SidePanelBrowserState`)と `FileBrowserState` | 読み直しの契機が意図して違う(見えていない間は読まない・FSEvents で見張らない。型コメントの 2026-09-19・09-25・10-25 の監査)。一覧の 1 件(`FileBrowserEntry` を土台にした `DirectoryBrowser.Entry`)と戻る/進む(`NavigationHistory`)は既に共有している |
| R3 本の中身の一覧(`BookContentsBrowserState`)の戻る/進む | `NavigationHistory` を使わず自分の 2 本の積み場所を持つが、戻る先の積み場所が「ルートからの道筋」を兼ねる(1 つ上へ = 戻る、ルートにいるか = 戻る先が空、場所を見せるときは道筋で丸ごと置き換える)。深さの上限があると道筋が切れるので、`NavigationHistory` と決まりが違う |
| 一覧の「移った後に見せ始める位置」(`takeArrivalOffsetIfMeasured`、サイドパネルと本の中身) | 6 行ずつ。サイドパネルだけ「並べ替えが変わったら先頭から」の決まりがある |
| `PageLoader` の `FileSystem.run` 11 回 | 読むものがそれぞれ違う(属性・画像の頭・ファイル全体・ComicInfo・寸法の走査)。`{ _ in }` の 4 回は R11 に入れた |
| `LibraryImportExportService` の `FileSystem` の直接呼び出し 13 回 | 大半は R6 の「割り出してスコープの中で読む」の `beginAccess`。R6 に含めた |
| `BookMetadataStore` の変更の知らせ 7 回 | すべてストア自身が書いた後に出している(R10 の「外から書いて知らせる」ではない) |

## 4. ゴミ箱の扱い(2026-12-18 の依頼者の決定。.claude/requirements.md Q43)

- 決まり: 利用者にとってゴミ箱に入れた = 削除した。① 使えるか(開く・一覧・書き出し・表紙・情報の表示)では「無い」。② 保存データを残す・追うかでは「まだ在る」(戻したときに辿れる)。
- 見え方の変更は構わない(依頼者)。

| 所 | 今 | 決まりに当てた結果 |
|---|---|---|
| 書き出しの一覧(`BookURLResolver`) | 在る | ①: 無い(一覧に出さない) |
| 保存データの読み込み(`locate`・`makePendingItems`) | 在る | ①: 無い(ゴミ箱の中の場所へ結び付けない) |
| ホームのインスペクタ(`HomeInspectorBookView` 356〜) | ゴミ箱かを見ずに記録したパスの情報を出す | ①: 無い |
| 書き出しのカバーに選んだ画像ファイル(`LayoutStore.resolvedExternalCoverURL` 862〜) | ゴミ箱の中の画像も使う | ①: 無い(使わない) |
| 同期しているコレクションのゴミ箱の本(docs/14 1157・1172・1205・1209) | 淡色で残し、「確認…」の一覧に出さない(「まだ戻せる」) | ①: 無い。削除と同じく「確認…」の一覧に「見つかりません」として出す(2026-12-18 依頼者の決定。docs/14 の表 1157・1172・1205・1209 を直す) |
| 履歴の掃除・履歴から開く・コレクションの一覧・編集ウインドウ・起動時に開き直す本・最後に使ったフォルダ・設定のフォルダの移動 | 無い | 変えない |
| 保存データの掃除・自動リネームの追従・置き換えた項目の行 | 追った先を在るとする | ②: 変えない |
| 自動リネームの提案(「ゴミ箱の中」と理由を出して更新しない) | 理由として出す | 変えない(在るものとして見せていない) |

- 同期しているコレクションのゴミ箱の本・フォルダも削除と同じに扱う(2026-12-18 依頼者の決定)。
