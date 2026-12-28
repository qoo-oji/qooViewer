# 残りの部品と画面の共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 表紙のグリッド(コレクションの一覧・コレクションの中・スマートライブラリ)を 1 つにする。列の割り付け・帯・焦点・クリックとキー・ピンチとホイール・位置の復元・画面外の表紙の片付けの直しが、3 つの画面へ同時に届く |
| R2 | 表紙を描く・読み込む処理(コレクションの札、スマートライブラリとインスペクタの表紙)を 1 つにする |
| R3 | ページの頭を読んで寸法・向きを得る処理、書き出す拡張子の決め方、並びの先頭のページの求め方を、それぞれ 1 つにする |
| R4 | ホームとファイルブラウザに別々にある手順(本の書き出しを始める・コレクションへ入れる前の分類・コレクションのメニューの中身・フォルダの許可を頼んで読み直す・名前の確定・パネルを始める場所)を、それぞれ 1 つにする |
| R5 | ペインの幅の掴みどころ・待ちの回転表示・ウインドウを開くボタンの節を、それぞれ 1 つの部品にする |
| R6 | 同じ形の繰り返し(ページごとの行の書き込み、mkv の要素の走査、名前の変更の取り消し、欄の題、形式の印の文字と幅)を、それぞれ 1 つにする |
| R7 | 「一方を変えたらもう一方も」と注意書きだけで守っている所のうち、今も残る 3 つ(メニューが見るストアの一覧・書き出さない列・形式の印の幅)を、コードかテストで守る |
| R8 | コードを増やさない(P27)。機能と速さを落とさない(Q51)。保存データの形式と読み書きの回数は変えない。段は 1 つ(量の見込み: 表 5 の関数。消す行 約 550、足す行 約 250) |
| R9 | 1 冊にページごとの行を 1 万件まとめて足すと 9.7 秒かかるのを直す(2026-12-28 の追加の合意)。1 行ずつ足す場合と更新は遅くしない |
| R10 | 同じ形の遅い所 5 つ(本の配置の取り込み・付け替え・鍵の直し・中身の一覧・スマートライブラリの右クリックの相手)を直す(2026-12-28 の追加の合意)。1 万ページで 1.5〜6.8 秒、全選択の 1 万冊で 0.21 秒かかっている。ふつうの大きさ(500 ページ)でも遅くしない |
| R11 | 実機で見つけた前からの不具合 3 つ(少ない束の中が空に見える・狭いウインドウでサイドパネルの端が欠ける・帯の後の矢印の起点が不定)を直す(2026-12-28 の追加の指示) |
| R12 | ホームのグリッドを切り替える瞬間に、前後どちらでもない表示が出るのを直す(2026-12-28 の利用者の報告) |
| R13 | 直した不具合と同じ形を、アプリ全体で探して直す(2026-12-28 の指示) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| B1 | スマートライブラリで矢印キーなどで画面の外の表紙を選ぶと、表紙の端が一覧の端にぴったり付いて止まる。先頭の行へ戻っても、上の余白のぶん(16pt)だけ下にずれたまま | コレクションと同じく、外側の余白ごと見せる(先頭の行なら一番上まで戻る) | 画面 | スマートライブラリのグリッド | docs/14-library-collections.md:1578。MANUAL.md:1405 |
| B2 | スマートライブラリは、グリッドが出た直後と、余白からドラッグして選んだ後は、一度クリックするまで矢印キー・Return・Cmd+A が効かない | コレクションと同じく、すぐ効く | 画面 | スマートライブラリのグリッド | docs/14-library-collections.md:650・1573-1577 |
| B3 | コレクションで、検索の語に合うものが 0 件になった後、語を直して一覧が出直すと、入力の途中でキーの行き先が検索欄から一覧へ移る | 検索欄などに入力している間は移さない。B2 でスマートライブラリにも同じことが起きないように、部品の中で直す | 画面 | コレクションの一覧・中、スマートライブラリ | docs/14-library-collections.md:650 |
| B4 | コレクションの一覧・中は、覚えている位置が無いまま出たとき(左の一覧からコレクションを開いて戻ったときなど)、選んでいるものが画面の外でも先頭から見せる | スマートライブラリと同じく、選んでいるものが見えていなければ中央へ寄せる | 画面 | コレクションの一覧・中 | docs/14-library-collections.md:1756-1760 |
| B5 | インスペクタの表紙は、切らずに出すとき角が四角い | 一覧の表紙と同じく角を丸める | 画面 | ホームのインスペクタ(ファイルブラウザ・スマートライブラリの本) | docs/14-library-collections.md:809 |
| B6 | サイドパネルの幅を変える掴みどころは幅 6pt | ほかのペインと同じ 8pt(1pt 動かしてから幅が変わり始める) | 画面 | サイドパネル | docs/09-ui-and-windows.md(掴みどころの記述は無い) |
| B12 | 下へ送った所から本の少ない束を開くと、中が空に見える。束から出ると、ときどき先頭が出る | 先頭から見える。出たときは元の位置 | 画面 | スマートライブラリのグリッド | docs/14 |
| B13 | 幅 900 のウインドウでサイドパネルを 480 にすると、両端がはみ出す | 入る幅までパネルが縮む(選んだ幅は保存したまま) | 画面 | サイドパネルの常時表示 | docs/09 |
| B9 | 帯で選んだ後の矢印・頭文字・⇧ の起点が、選んだもののどれか 1 つ | 前の位置が残っていればそこ、無ければ並びで最初に選ばれたもの | 画面 | ホームのグリッド | 記述は無い |
| B10 | 棚・束・コレクション・一覧を切り替えると、空か、前の一覧・先頭のコマが 1〜4 つ見える | 前の一覧から、目当ての位置の新しい一覧へ 1 回で替わる | 画面 | ホームのグリッド | docs/14 |
| B11 | コレクションを開き直すと、ときどき前に見ていた位置から出る | いつも先頭から(決まりどおり) | 画面 | コレクション | docs/14 |
| B14 | 幅 900 のウインドウでホームの左ペインとインスペクタを広げると、両端がはみ出し、中央が潰れて隣に重なる | 入る幅まで左右が縮む(選んだ幅は保存したまま) | 画面 | ホームの 3 画面 | docs/14 |
| B15 | サイドパネルを出したまま本を開いて戻ると、ホームのグリッドが別の位置で出る。本を開く瞬間、ホームの横にパネルが 1 コマ割り込む | 離れた位置へ戻る。パネルはビューアと一緒に出る | 画面 | ホームから本を開くとき | docs/09 |
| B16 | 本を替えるたびに、サイドパネルの下段が数コマ消えて上段が全高へ広がる | 上下の分かれ目は動かず、下段は次の本の最上位の一覧ができた時に替わる(今のページが章の中なら、今までどおり続けて章の一覧へ。遅い本では前の一覧の上に回転表示) | 画面 | サイドパネルのブラウザモード | docs/09 |
| B17 | ファイルブラウザへ替えるたびに、ツリーの「ボリューム」が遅れて出て下の行がずれる | 前に読んだボリュームが最初から並ぶ | 画面 | ファイルブラウザのツリー(2 回目以降) | docs/15 |
| B18 | スマートライブラリを下へ送り、0 件になる検索・絞り込み・棚を挟んで戻すと、一覧が前に送った位置で出る | 先頭から出る | 画面 | スマートライブラリのグリッド・リスト | docs/14 |
| B7 | コレクションで、最後に触った表紙が選択から外れているとき(Cmd+クリックで外した後など)に文字を打つと、外した表紙の次から探す | スマートライブラリ・ファイルブラウザと同じく、選んでいる最初の表紙の次から探す | 画面 | コレクションの一覧・中 | docs/14-library-collections.md:1579-1581 |
| B8 | 名前の前後に空白がある項目の名前を 1 件だけ変えて Cmd+Z で戻すと、前後の空白が落ちた名前になる | まとめて変えたときと同じく、元の名前のとおりに戻る | ユーザーのファイルの名前 | ファイルブラウザ | docs/15-file-browser.md(記述は無い) |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| reveal | `HomeShelfGrid<Owner, Row, Cell>`(大きさの持ち主と、並ぶものの識別子を型の引数にする)。足す引数: 外側の余白、位置の控え `HomeScrollMemory`、`revealRequest`、`scrollResetSerial`、並びの識別子を返す `order`(スマートライブラリは控え `gridItemIDs` を渡す)、Tab で左の一覧へ移すか `tabMovesToSidebar`。Delete・出るは渡さなければ受けない。焦点を取ってよいかは中の `mayTakeFocus`(本棚と同じ条件) | `SmartLibraryPane` の `grid`(1249-1405)・`clicked`(1412)・`openSelection`・`handleKey`(1448)・`pageStep`・`reveal`・`gridID`・`measuredColumns`・`noteRetained`・`minimumCellCount` と、`HomeShelfGrid.reveal`・`measuredRows`・`rowsPerPage`、`HomeScrollRestoration`(HomeScrollMemory.swift 53-81) |
| init | `CollectionTile.init(_ collection:, in:, sort:, size:, …, context: HomeShelfCellContext?)`(ストアから組み立てる。context が無ければ絵だけ) | `CollectionGridView.tile`(192)と `HomeInspectorCollectionView.body`(379)の同じ 13 個の引数 |
| loadThumbnail | `HeldCover.loadThumbnail(_ key:, of: FileBrowserEntry, kind:, tier:, from: FileBrowserThumbnailProvider, savesToDisk:, knownKey:, onRetained:) async -> Bool?`(取り消しは nil) | `SmartBookThumbnail.load`(SmartLibraryPane 2104)・`FileBrowserCoverArea.load`(BookCoverEditAreas 304) |
| artwork | `HeldCover.artwork(_ image:, in frameAspect:, fit:, anchor:, margin: Color) -> some View`(切る・余白を付ける・そのまま) | `SmartBookThumbnail.body`・`FileBrowserCoverArea.body` の 3 枝・`CollectionCoverThumbnail.body` の `.ready` |
| localHeader | `PageLoader.localHeader(of: PageSource, urgency:) async -> ImageDecoder.HeaderInfo?` private(手元のページだけ。PDF・網越しは今の分岐) | `PageLoader.fileRotation`(528)と `filePageSize`(850)の出どころ別の分岐 |
| exportFormat | `PageLoader.exportFormat(of: PageRef, contents: Data?) -> (fileExtension: String, asPNG: Bool)` private | `exportableImage`(742)と `exportableImageFileExtension`(806)の拡張子の決め方 |
| firstPage | `CoverImageResolver.firstPage(of:pageOrderSource:snapshot:)`(今の口。変えない)と `LayoutStore.pageOrderSnapshot(forBookID:) -> CoverImageResolver.OverrideSnapshot`(並べ替えと除外を、待つ前に写し取る) | 口は `CoverImageResolver.firstPage`(291)。写し取りは `CoverOverrideController.resolveDefaultCoverName`(250-252)・`BulkRenameBookmarksSheet.resolveCoverPageKey`(120-121)・`LayoutStore` の表紙の写し(317) |
| present | `BookExportRequest.present(_ shown: Binding<BookExportRequest?>, …)`(`presentFromHome` の名前を変え、ファイルブラウザも呼ぶ) | `BookExportRequest.presentFromHome`(74)・`FileBrowserLibraryActions.presentExport`(300) |
| classify | `FileBrowserActions.classify(_:then:) -> Task<Void, Never>?` private(分類が済んだら渡した処理を呼ぶ) | `createCollection`(52)と `addToCollection`(84)の前半 |
| makeDirectory | `HomeMenuDirectoryStore.makeDirectory(from:sort:)`(並び順を引数に) | `CollectionMenuLibrary.libraries(in:)`(HomeBookTransfer 172)の組み立てと `makeDirectory`(114) |
| requestAccess | `FolderAccessStore.requestAccess(toShow: URL, locale:, in:, reload:)` | `SidePanelBrowserState.requestFolderAccess`(633)・`FileBrowserActions.requestAccessToCurrentFolder`(449) |
| startDirectory | `PanelPlace(chosen: URL, seen: URL?)` と `startDirectory(for current: URL) -> URL?`(同じ場所なら前に見ていた所。比べ方は `PlaceKey`) | `CollectionAutoFolderRow.panelStartDirectory`(205)・`AutoRenameRuleEditor.panelStartDirectory`(478)と `AddedTarget`・`FileBrowserActions.favoriteLocationPanelStartDirectory`(495)・`LastUsedFolderMemory.folderPanelStartDirectory`(108)と `samePath` |
| writePageRows | `LayoutStore.writePageRows(_ changes:, forBookID:, recording:, make:, update:) -> Bool` private | `writePageStates`(875)・`writeRotations`(980) |
| forEachElement | `MatroskaDimensionReader.forEachElement(in:from:to:_ body: (id, 範囲) -> 続けるか) -> Bool` private(読めない要素に当たったら false。映像の所だけは、そこまでの値で答える今の動きを保つ) | 同じファイルのループ 4 つ(62-150) |
| renameBack | `TransferUndo.renameBack(_ receipts: [RenameReceipt], fileOps: FileItems) async -> FileUndoResult`(名前の空白を落とさない側に揃える) | `FileCommands.swift` の `undo` 2 つ(502・575) |
| resizablePane | `View.resizablePane(width:liveWidth:range:growth:)`(幅・掴みどころ・狭いウインドウでの縮み) | `SidePanelView` の `widthDragHitArea`・`effectiveWidth`、`FileBrowserPane`・`SmartLibraryPane`・`WelcomeLibraryPane`・`WelcomeView` の `widthDragHandle` と幅の固定。掴みどころは今の `PaneWidthDragHandle` を使う |
| body | `SettingsWindowButtons`(`body`。ボタンの並び。幅は渡した相手の長い文に揃える) | `DataTransferSettingsView.body` の 2 節と `buttonWidth`、`ResetDataSettingsView.body` の「Clean Up」の節と `cleanUpButtonWidth` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 表紙のグリッド | 2(本棚・スマートライブラリ) | `HomeShelfGrid` へ 1 つにする・キーの扱いだけ 1 つにする | 0・6 | `HomeShelfGrid` へ 1 つにする | 無し(B1〜B4 で揃う) |
| 選んだ枠を見せる位置 | 2(裏のスクロールを直に動かす・実測から割り出す) | 実測から割り出す側に揃え、外側の余白を含める・裏のスクロールを直に動かす側に揃える | 0・2 | 実測から割り出す側に揃え、外側の余白を含める | 無し(B1 で揃う。直に動かす側は、束から出たときの位置と、測る前の頼みを扱えない) |
| 表紙の絵 | 3(コレクション・スマートライブラリ・インスペクタ) | 描く所と読む所を `HeldCover` に置く・読む所だけ置く | 0・2 | 描く所と読む所を `HeldCover` に置く | 無し(B5 で揃う) |
| ページの頭の読み | 2(寸法・向き) | 頭の情報を 1 つの関数で得て、両方がそこから取る・書庫の読みだけ 1 つにする | 0・2 | 頭の情報を 1 つの関数で得て、両方がそこから取る | 無し(網越しの本の向きは、今のとおり自分からは取りに行かない) |
| 先頭のページ | 3(表紙の抽出・表紙の名前・しおりの一括変更) | 表紙の抽出が使う今の関数を呼ぶ・画面ごとに並べる | 0・3 | 表紙の抽出が使う今の関数を呼ぶ | 無し |
| 本の書き出しを始める | 2(ホーム・ファイルブラウザ) | 1 つの関数を両方が呼ぶ・作る所だけ共有する | 0・2 | 1 つの関数を両方が呼ぶ | 無し(ファイルブラウザの書き出しも、ウインドウを閉じたときの取り消しの相手に加わる。今も別の所で取り消している) |
| コレクションのメニューの中身 | 2 | 写しを作る関数 1 つから組む・それぞれで組む | 0・2 | 写しを作る関数 1 つから組む | 無し(右クリックは本棚と同じ並び、メニューバーは名前順のまま) |
| 幅の掴みどころ | 2(サイドパネル・ほかの 5 か所) | `PaneWidthDragHandle` に揃え、座標はウインドウ全体で読む・サイドパネルだけ別に持つ | 0・3 | `PaneWidthDragHandle` に揃え、座標はウインドウ全体で読む | 無し(B6 で揃う) |
| パネルを始める場所 | 4 | 前の場所の控えを 1 つの型にする・比べ方だけ揃える | 0・2 | 前の場所の控えを 1 つの型にする | 無し(控えが無いときの場所は、画面ごとに今のまま) |
| 名前の変更の取り消し | 2(1 件・まとめて) | 1 つの関数に受け取りの並びを渡す・それぞれで戻す | 0・2 | 1 つの関数に受け取りの並びを渡す | 無し(B8 で揃う) |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Views/Welcome/HomeShelfGrid.swift | (ファイルの先頭) | 型の引数と欄を足す。表 3 の reveal |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | padding | 引数にする |
| qooViewer/ViewModels/WelcomeLibraryState.swift | hasFocusedShelfGrid | グリッドが一度でも焦点を持ったか(起動直後の検索欄の焦点を「入力中」と見なさないため) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | gridID | 消す(作り直しの鍵は `scrollKey`) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | itemWidth | 大きさの持ち主を型の引数にする |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | columns | 今のもの |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | body | `SmartLibraryPane.grid` から位置の復元・見せる頼み・先頭へ戻すを移す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | context | 識別子の型 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | clicked | 今のもの |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | handleKey | `TypeSelect.match`・`GridSelection.currentIndex` を使う |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | measuredRows | 消す(`PanelListScrollTracker` を使う) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | reveal | 表 3 |
| qooViewer/Views/SidePanelView.swift | rowsPerPage | 使う所が無くなるので消す(`Metrics.rowsPerPage` は残す) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | rowsPerPage | 関数をやめ、キーの処理の中で今の寸法から `Metrics.rowsPerPage` を呼ぶ |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | cell | 型だけ |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | leave | 型だけ |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | delete | 渡さなければ受けない |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | scrollMemory | `HomeScrollMemory`(引数) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | revealRequest | `SmartLibraryViewState.RevealRequest` を移した型 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | scrollResetSerial | `SmartLibraryViewState` のものを渡す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | scrollPosition | `SmartLibraryPane` から移す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | scrollTracker | `SmartLibraryPane` から移す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | scrollRestorer | `SmartLibraryPane` から移す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | pendingReveal | `SmartLibraryPane` から移す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | order | 並びの識別子(操作のたびに作り直さない) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | mayTakeFocus | 焦点を取ってよいか(インスペクタ・左の一覧・文字の入力中は取らない) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | tabMovesToSidebar | 今の `requestCollectionSidebarFocus` の呼び出しを引数に |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | (ファイルの先頭) | `HomeScrollRestoration` を消す(`HomeShelfGrid` へ) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | homeScrollRestoration | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | body | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | position | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | restorer | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | memory | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | key | 消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | debugGridTracker | `SmartLibraryViewState.debugGridScrollTracker` を移す(DEBUG) |
| qooViewer/Views/SidePanelView.swift | offsetToReveal | 最小限に動かす見せ方のときだけ、外側の余白を含める(中央へ寄せる見せ方の「見えているか」は変えない。B1) |
| qooViewer/Views/SidePanelView.swift | widthDragHitArea | 消す(`PaneWidthDragHandle`) |
| qooViewer/Views/SidePanelView.swift | widthDelta | 消す |
| qooViewer/Views/SidePanelView.swift | widthDragIndicator | `PaneWidthDragHandle` の幅を使う |
| qooViewer/Views/SidePanelView.swift | widthDragOffset | 消す |
| qooViewer/Views/SidePanelView.swift | liveWidth | ほかのペインと同じ持ち方 |
| qooViewer/Views/SidePanelView.swift | effectiveWidth | 同上 |
| qooViewer/Views/SidePanelView.swift | clampWidth | 消す |
| qooViewer/Views/SidePanelView.swift | body | 呼ぶ部品だけ |
| qooViewer/Views/SidePanelView.swift | widthRange | 今のもの |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | (ファイルの先頭) | `Reveal` を消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | grid | `HomeShelfGrid` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | clicked | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | openSelection | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | handleKey | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | pageStep | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | reveal | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | gridID | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | measuredColumns | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | columns | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | noteRetained | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | minimumCellCount | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | gridRowPitch | `HomeShelfGrid.itemHeight` へ渡す値 |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | isContextTarget | `HomeShelfCellContext` を受け取る |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | isGridFocused | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | marquee | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | contextHighlight | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | scrollPosition | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | scrollTracker | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | pendingReveal | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | scrollRestorer | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | cellImageBudget | 渡すだけ |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | gridSize | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | scrollBox | 消す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | collectionMenuCache | 今のもの |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | spacing | 今のもの |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | gridPadding | 今のもの |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | widthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | 表紙を描く所(表 3 の artwork) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | load | 表 3 の loadThumbnail |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | startExport | `BookExportRequest.present` |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | coordinateSpace | 消す |
| qooViewer/ViewModels/SmartLibraryViewState.swift | RevealRequest | 型を `GridRevealRequest` として共有する |
| qooViewer/ViewModels/SmartLibraryViewState.swift | (ファイルの先頭) | 欄の型だけ |
| qooViewer/ViewModels/SmartLibraryViewState.swift | revealRequest | 型だけ |
| qooViewer/ViewModels/SmartLibraryViewState.swift | recompute | 型だけ |
| qooViewer/ViewModels/SmartLibraryViewState.swift | typeSelect | 消す(表 3) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | typeSelector | 消す |
| qooViewer/ViewModels/SmartLibraryViewState.swift | moveSelection | 消す(グリッドが `GridSelection` を直に使う) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | jumpSelection | 消す |
| qooViewer/ViewModels/SmartLibraryViewState.swift | selectAll | 消す |
| qooViewer/ViewModels/SmartLibraryViewState.swift | clearSelection | アプリから呼ばれなくなるので消す(試験は `selection.clear()`) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | click | 今のもの(制御口と試験が使う) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | selection | グリッドが書けるようにする |
| qooViewer/ViewModels/SmartLibraryViewState.swift | setSelection | 今のもの |
| qooViewer/ViewModels/SmartLibraryViewState.swift | displayName | グリッドへ渡す |
| qooViewer/ViewModels/SmartLibraryViewState.swift | debugGridScrollTracker | 消す |
| qooViewer/Models/SmartGridSelection.swift | typeSelect | 表 3 |
| qooViewer/Models/SmartGridSelection.swift | (ファイルの先頭) | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest`・`MetadataWorkspace.RevealRequest` を移す) |
| qooViewer/ViewModels/FileBrowserState.swift | typeSelect | 表 3 を使う |
| qooViewer/ViewModels/FileBrowserState.swift | lastAddedFavoriteLocation | 型を `PanelPlace` に |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | (ファイルの先頭) | `RevealRequest` を消す |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | revealRequest | 型だけ |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | reveal | 型だけ |
| qooViewer/Views/MetadataEditor/MetadataBookTable.swift | revealRequest | 型だけ |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryListView.swift | revealRequest | 型だけ |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryListView.swift | titleKey | `SmartField.titleKey` を使う |
| qooViewer/Models/SmartLibrary.swift | titleKey | `SmartFacetField` は `SmartField` のものを使う |
| qooViewer/App/DebugControlPort.swift | smartLibrary | 制御口が選択と位置を読む所 |
| qooViewer/Views/Welcome/CollectionGridView.swift | grid | `HomeShelfGrid` の引数 |
| qooViewer/Views/Welcome/CollectionGridView.swift | tile | 表 3 の init |
| qooViewer/Views/Welcome/CollectionDetailView.swift | grid | `HomeShelfGrid` の引数 |
| qooViewer/Views/Welcome/CollectionDetailView.swift | startExport | `BookExportRequest.present` |
| qooViewer/Views/Welcome/CollectionTile.swift | init | 表 3 |
| qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift | body | 表 3 の init |
| qooViewer/Views/Welcome/HeldCover.swift | loadThumbnail | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | artwork | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | (ファイルの先頭) | import |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | body | 表 3 の artwork |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | load | 表 3 の loadThumbnail |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | body | 表 3 の artwork |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | displayedImage | 切る所は artwork へ |
| qooViewer/Services/PageLoader.swift | localHeader | 表 3 |
| qooViewer/Services/PageLoader.swift | fileRotation | 表 3 |
| qooViewer/Services/PageLoader.swift | filePageSize | 表 3 |
| qooViewer/Services/PageLoader.swift | exportFormat | 表 3 |
| qooViewer/Services/PageLoader.swift | exportableImage | 表 3 |
| qooViewer/Services/PageLoader.swift | exportableImageFileExtension | 表 3 |
| qooViewer/Services/PageLoader.swift | inFlightPageSizeTasks | 頭の情報の読みに使う(同じ読みを 2 度しない。今のもの) |
| qooViewer/ViewModels/LayoutStore.swift | pageOrderSnapshot | 表 3 の firstPage |
| qooViewer/ViewModels/LayoutStore.swift | writePageRows | 表 3 |
| qooViewer/ViewModels/AppPreferences.swift | sidePanelWidth | コメントの参照先の名前だけ |
| qooViewer/Services/Persistence/Records.swift | add | まとめて足すとき、本ごとのページの鍵 → id を 1 回だけ作って引く |
| qooViewer/Services/Persistence/Records.swift | id | 同じ鍵かを `uniquePageKey` で比べる(1 行だけ足すとき) |
| qooViewer/Services/Persistence/RecordRow.swift | sharesPage | 消す(`uniquePageKey` に置き換える) |
| qooViewer/Services/Persistence/RecordRow.swift | uniquePageKey | ページごとに 1 行の表のページの鍵。ほかの表は nil |
| qooViewer/ViewModels/LayoutStore.swift | writePageStates | 表 3 |
| qooViewer/ViewModels/LayoutStore.swift | writeRotations | 表 3 |
| qooViewer/ViewModels/CoverOverrideController.swift | resolveDefaultCoverName | 表 3 の firstPage |
| qooViewer/Views/BulkRenameBookmarksSheet.swift | resolveCoverPageKey | 表 3 の firstPage |
| qooViewer/Views/Export/BookExportRequest.swift | present | 表 3 |
| qooViewer/Views/Export/BookExportRequest.swift | presentFromHome | 名前を変える |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | exportBook | 表 3 の present |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | presentExport | 消す |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | classify | 表 3 |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | createCollection | 表 3 の classify |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | addToCollection | 表 3 の classify |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | libraries | 表 3 の makeDirectory |
| qooViewer/ViewModels/HomeMenuDirectoryStore.swift | makeDirectory | 表 3 |
| qooViewer/ViewModels/FolderAccessStore.swift | requestAccess | 表 3 |
| qooViewer/ViewModels/SidePanelBrowserState.swift | requestFolderAccess | 表 3 の requestAccess |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | requestAccessToCurrentFolder | 表 3 の requestAccess |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | addFavoriteLocation | `PanelPlace` |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | favoriteLocationPanelStartDirectory | `PanelPlace` |
| qooViewer/Services/LastUsedFolderMemory.swift | (ファイルの先頭) | `PanelPlace` を置く |
| qooViewer/Services/LastUsedFolderMemory.swift | startDirectory | 表 3 |
| qooViewer/Services/LastUsedFolderMemory.swift | folderPanelStartDirectory | 表 3 の startDirectory を使う |
| qooViewer/Services/LastUsedFolderMemory.swift | chosen | 表 3 |
| qooViewer/Services/LastUsedFolderMemory.swift | seen | 表 3 |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | lastChoice | `PanelPlace` |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | choose | `PanelPlace` |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | panelStartDirectory | `PanelPlace` |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | lastAddedTarget | `PanelPlace` |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | (ファイルの先頭) | `AddedTarget` を消す |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | panelDirectory | 消す |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | path | 消す |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | chooseFolder | `PanelPlace` |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | panelStartDirectory | `PanelPlace` |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | commitEditingForDismantle | 確定の処理を `controlTextDidEndEditing` と共有する |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | controlTextDidEndEditing | 同上 |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | commitName | 2 つの確定の共通の部分(同じ名前なら変えない判定は `FileBrowserOperations.rename` にある) |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | finishEditing | 同じ名前の判定を `FileBrowserOperations.rename` に任せる |
| qooViewer/ViewModels/FileBrowserOperations.swift | rename | 同じ名前なら列に並べる前に終わる |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | (ファイルの先頭) | `coordinateSpace` を消す |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | coordinateSpace | 消す |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | body | 座標はウインドウ全体で読む |
| qooViewer/Views/BookmarkListView.swift | body | 座標の引数が無くなる |
| qooViewer/Views/BookmarkListView.swift | coordinateSpace | 消す |
| qooViewer/Views/BookmarkListView.swift | widthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/BookmarkListView.swift | inspectorWidthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/BookmarkListView.swift | inspectorCoordinateSpace | 消す |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | body | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | coordinateSpace | 消す |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | widthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | inspectorWidthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | inspectorCoordinateSpace | 消す |
| qooViewer/Views/Welcome/WelcomeView.swift | body | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeView.swift | coordinateSpace | 消す |
| qooViewer/Views/Welcome/WelcomeView.swift | widthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeView.swift | inspectorWidthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/Welcome/WelcomeView.swift | inspectorCoordinateSpace | 消す |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | body | 座標の引数が無くなる |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | coordinateSpace | 消す |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | widthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | inspectorWidthDragHandle | 座標の引数が無くなる |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | inspectorCoordinateSpace | 消す |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | forEachElement | 表 3 |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | undo | 表 3 の renameBack |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | renameBack | 表 3 |
| qooViewer/Views/Settings/SettingsControls.swift | (ファイルの先頭) | `SettingsWindowButtons` を置く |
| qooViewer/Views/Settings/SettingsControls.swift | body | 表 3 |
| qooViewer/Views/DataTransferSettingsView.swift | body | 表 3 |
| qooViewer/Views/DataTransferSettingsView.swift | buttonWidth | 消す |
| qooViewer/Views/DataTransferSettingsView.swift | labelIconChrome | 消す |
| qooViewer/Views/ResetDataSettingsView.swift | body | 表 3 |
| qooViewer/Views/ResetDataSettingsView.swift | cleanUpButtonWidth | 消す |
| qooViewer/Views/ResetDataSettingsView.swift | labelIconChrome | 消す |
| qooViewer/Views/FormatBadgeView.swift | badge | 文字と余白を `estimatedWidth` と共有する |
| qooViewer/Views/FormatBadgeView.swift | estimatedWidth | 同上 |
| qooViewer/Views/FormatBadgeView.swift | capsuleChrome | 余白の値から出す |
| qooViewer/Views/FormatBadgeView.swift | label | 2 か所の文字の決め方を移す |
| qooViewerTests/HomeInteractionTests.swift | 外側の余白ごと見せる・頭文字の試験 | テスト |
| qooViewerTests/SmartLibraryTests.swift | 頭文字の試験の呼び方 | テスト |
| qooViewerTests/HomeScrollMemoryTests.swift | 今の試験のまま通す | テスト |
| qooViewerTests/PageLoaderPartsTests.swift | 寸法と向きが同じ読みから出る試験 | テスト |
| qooViewerTests/LayoutStoreTests.swift | 書き出さない列の試験、先頭のページの試験 | テスト |
| qooViewerTests/RecordsTests.swift | まとめて足しても同じページを 1 行に保つ試験 | テスト |
| qooViewerTests/AppStoresWiringTests.swift | メニューが見るストアの一覧の試験 | テスト |
| qooViewerTests/FolderMemoryTests.swift | 前に選んだフォルダの試験 | テスト |
| qooViewerTests/HomeMenuTests.swift | 並び順の引数の試験 | テスト |
| qooViewerTests/BookListsTimingTests.swift | 前後の計測 | テスト |
| qooViewer/Services/ImageDecoder.swift | pixelSize | ファイルから読む版を消す(使う所が無くなった。寸法は `headerInfo(ofFileAt:)`) |
| qooViewer/Models/SmartGridSelection.swift | centersIfHidden | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest` と `MetadataWorkspace.RevealRequest` を移した型) |
| qooViewer/Models/SmartGridSelection.swift | id | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest` と `MetadataWorkspace.RevealRequest` を移した型) |
| qooViewer/Models/SmartGridSelection.swift | moveCursor | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest` と `MetadataWorkspace.RevealRequest` を移した型) |
| qooViewer/Models/SmartGridSelection.swift | restoringY | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest` と `MetadataWorkspace.RevealRequest` を移した型) |
| qooViewer/Models/SmartGridSelection.swift | serial | `GridRevealRequest`(`SmartLibraryViewState.RevealRequest` と `MetadataWorkspace.RevealRequest` を移した型) |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | dimensions | 表 3 の forEachElement を使う |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | dimensionsInSegment | 表 3 の forEachElement を使う |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | dimensionsInTrackEntry | 表 3 の forEachElement を使う |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | dimensionsInTracks | 表 3 の forEachElement を使う |
| qooViewer/Services/FileBrowserThumbnails/MatroskaDimensionReader.swift | dimensionsInVideo | 表 3 の forEachElement を使う |
| qooViewer/Services/LastUsedFolderMemory.swift | fixedExportFolder | `PanelPlace`(`samePath` は消す) |
| qooViewer/Services/LastUsedFolderMemory.swift | init | `PanelPlace`(`samePath` は消す) |
| qooViewer/Services/LastUsedFolderMemory.swift | samePath | `PanelPlace`(`samePath` は消す) |
| qooViewer/ViewModels/LayoutStore.swift | applyImportedLayout | 空の確かめは writePageRows の中 |
| qooViewer/ViewModels/SmartLibraryViewState.swift | isLeavingGroupForShelfChange | `debugGridScrollTracker`・頭文字の控えを消す、著者名だけを出す判定をここへ |
| qooViewer/ViewModels/SmartLibraryViewState.swift | showsAuthorOnly | `debugGridScrollTracker`・頭文字の控えを消す、著者名だけを出す判定をここへ |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | addProblem | `AddedTarget` を消す |
| qooViewer/Views/BookmarkListView.swift | columnHeaderRow | 座標の引数が無くなる |
| qooViewer/Views/DataTransferSettingsView.swift | (ファイルの先頭) | `SettingsWindowButtons` に渡す並び |
| qooViewer/Views/DataTransferSettingsView.swift | items | `SettingsWindowButtons` に渡す並び |
| qooViewer/Views/FormatBadgeView.swift | bookID | 文字と余白の決め方を共有する |
| qooViewer/Views/FormatBadgeView.swift | horizontalPadding | 文字と余白の決め方を共有する |
| qooViewer/Views/FormatBadgeView.swift | pathExtension | 文字と余白の決め方を共有する |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | commitEditingCellIfNeeded | `GridRevealRequest` を使う |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | current | `GridRevealRequest` を使う |
| qooViewer/Views/ResetDataSettingsView.swift | (ファイルの先頭) | 幅の計算が要らなくなった環境の値を消す |
| qooViewer/Views/Settings/SettingsControls.swift | items | `SettingsWindowButtons` の欄 |
| qooViewer/Views/Settings/SettingsControls.swift | widthOf | `SettingsWindowButtons` の欄 |
| qooViewer/Views/SidePanelView.swift | rowSpacing | グリッドが余白と間隔を同じ控えから読む(公開) |
| qooViewer/Views/SidePanelView.swift | verticalPadding | グリッドが余白と間隔を同じ控えから読む(公開) |
| qooViewer/Views/Welcome/CollectionTile.swift | backgroundColor | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | badgeSize | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | coverRevision | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | fit | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | isContextTarget | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | isFocused | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | isSelected | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | itemCount | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | nameFontSize | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | onImageRetained | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/CollectionTile.swift | showsName | init が必ず埋めるので既定値を外す |
| qooViewer/Views/Welcome/HeldCover.swift | discard | 表 3 の artwork の隣 |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | forget | `homeScrollRestoration` と、使わなくなった口を消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | isRestoring | `homeScrollRestoration` と、使わなくなった口を消す |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | origins | `homeScrollRestoration` と、使わなくなった口を消す |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | home | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | onImageRetained | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | rowID | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | selection | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | size | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | spacing | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | state | 型の引数・渡す欄 |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | cell | `HomeShelfGrid` に渡すセルと高さ。帳簿の定数は呼び出しへ |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | coverByteBudget | `HomeShelfGrid` に渡すセルと高さ。帳簿の定数は呼び出しへ |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | itemHeight | `HomeShelfGrid` に渡すセルと高さ。帳簿の定数は呼び出しへ |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 書き出し・名前の確定・メニューの試験 | テスト |
| qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift | 読めない要素の試験 | テスト |
| qooViewerTests/FileOperations/FileCommandTests.swift | 名前の空白を戻す試験 | テスト |
| qooViewerTests/HomeGridTimingTests.swift | グリッドの前後の計測 | テスト |
| qooViewerTests/ImageDecoderTests.swift | 消した口の呼び出しを外す | テスト |
| qooViewerTests/PageRotationTests.swift | 寸法と向き・PNG の試験 | テスト |
| qooViewerTests/SavedDataWritersTimingTests.swift | ページの行の前後の計測 | テスト |
| qooViewer/ViewModels/LayoutStore.swift | importSourceLayoutIfNeeded | 行を集めて `Records.insert` 1 回(R10) |
| qooViewer/Services/Persistence/Records.swift | rekey | 動かす本の id を先に索引から取り出す(R10) |
| qooViewer/Services/BookInternalBrowsing.swift | ranksByEntryID | 容器を接頭辞で引く(R10) |
| qooViewer/Services/BookInternalBrowsing.swift | sortedEntries | 順位を先に 1 度だけ引く(R10) |
| qooViewer/Services/BookInternalBrowsing.swift | isBefore | `sortedEntries` の中へ戻す(R10) |
| qooViewer/Services/BookRelocation.swift | repairs | 鍵の区切りごとに集合を引く(R10) |
| qooViewer/Models/SmartGridSelection.swift | isSingleContextTarget | `CollectionDetailView.isSingleContextTarget` を移し、両画面で使う(R10) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | isSingleContextTarget | 消す(上へ移す) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | contextMenu | 相手を押した時に求める(R10) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | title | `contextMenu` の中の関数。中身は今のもの |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | list | `contextMenu` の新しい形に合わせて渡す(R10) |
| qooViewerTests/PagesPerBookTimingTests.swift | R10 の前後の計測 | テスト |
| qooViewer/Models/SmartGridSelection.swift | members | 消す。帯は `set` を使う(R11・B9) |
| qooViewer/Models/SmartGridSelection.swift | set | 並びを受け、起点を決める(R11・B9) |
| qooViewer/ViewModels/FileBrowserState.swift | apply | `set` の新しい形に合わせる(R11) |
| qooViewer/ViewModels/FileBrowserState.swift | gridSelection | 自前の起点の決め方を `set` に任せる(R11) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | selectedShelfID・grouping・openedGroup | その場で `recompute()` する(R12・B10) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | recompute | 先頭へ戻すとき、前の「この枠を見せて」を消す(R12) |
| qooViewer/ViewModels/WelcomeLibraryState.swift | openedCollectionID | 控えを、入るときに捨てる(B11) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | init | 消す(`HomeScrollRestorer.Metrics`。`PanelListScrollTracker.Metrics` で足りる) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | begin | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | hasBegun | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | isPlaced | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | land | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | landingY | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | lastReachableY | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | pendingY | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeScrollMemory.swift | serial | 消す。最初の位置を渡してすぐ動かし直すので、待つ仕組みは要らない(R12) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | placedKey | 最初の位置を渡し終えた場面(R12) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | startingY | 最初の位置を決める(R12) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | grouping | その場で `recompute()` する(R12) |
| qooViewerTests/HomeScrollMemoryTests.swift | 隠して待つ仕組みの試験を消す(R12。`HomeShelfGridTests` が実物のグリッドで見る) | テスト |
| qooViewerTests/HomeShelfGridTests.swift | グリッドの最初の位置の試験 | テスト |
| qooViewer/ViewModels/SmartLibraryViewState.swift | pruneSelection | `set` の新しい形に合わせる(R11) |
| qooViewer/Views/ContentView.swift | isSidePanelSuppressedForWelcome | ビューアに替わるまで抑える(B15) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | isReleased | 手放した後も一覧は残す(B16) |
| qooViewer/Views/SidePanelView.swift | isPreparingBookContents | 下段を用意している間も上下の分かれ目を保ち、前の一覧は押せなくする(B16) |
| qooViewer/Views/SidePanelView.swift | browserModeBody | 同上(B16) |
| qooViewer/Views/ContentView.swift | updateBookContentsBrowserForCurrentBook | 前の一覧を残し、次の一覧ができてから替える(B16) |
| qooViewer/Views/ContentView.swift | isSidePanelBrowserModeOnScreen | 本が決まった時点から読み始める(B16) |
| qooViewer/Views/ContentView.swift | installBookContentsBrowser | 設定は用意の前に入れる(B16) |
| qooViewer/Views/ContentView.swift | sidePanelView | 用意中かを渡す(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | releaseResources | 一覧を残す(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | reload | 手放した後は動かない(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | revealCurrentPage | 手放した後は動かない(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | isExcludedPage | 手放した後は淡くしない(B16) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | applyVolumes | 新。読んであるボリュームを根に並べる。呼ぶのは start と reloadVolumes(B17) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | start | 前に読んだボリュームから始める(B17) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | reloadVolumes | 並べる所を applyVolumes へ(B17) |
| qooViewerTests/BookContentsBrowserStateTests.swift | aReleasedListingStaysVisible | 新。B16 |
| qooViewer/ViewModels/FileBrowserState.swift | treeVolumes | ツリーが最後に読んだボリューム(B17) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | currentLocationName | 手放した後は、その時点の名前(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | releasedLocationName | 新。手放した時点の見出し(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | hasContents | 新。下段を出す本か。呼ぶのは make と ContentView(B16) |
| qooViewer/ViewModels/BookContentsBrowserState.swift | make | 同上(B16) |
| qooViewer/ViewModels/SmartLibraryViewState.swift | recompute | 先頭から見せるときは、控えの位置も捨てる(B18) |
| qooViewerTests/SmartLibraryTests.swift | switchingShelvesInsideAGroupIsNotAGroupExit | 控えは残さず捨てる(B18) |
| qooViewerTests/StackNestOpeningTests.swift | bookContentsListsThePages | 画面の判定も見る(B16) |
| qooViewerTests/SmartLibraryTests.swift | narrowingForgetsTheSavedPosition | 新。B18 |
| qooViewer/Views/ContentView.swift | init | ホームの状態の保存先を渡せるようにする(変えるのは画面を組み立てる試験だけ) |
| qooViewer/Views/ContentView.swift | smartLibrary | init で作る |
| qooViewer/Views/ContentView.swift | welcomeLibrary | init で作る |
| qooViewer/Views/ContentView.swift | applyPreferenceChangeHandlers | 判定を isTestHostWindow へ |
| qooViewer/Views/ContentView.swift | isTestHostWindow | 新。テストホスト自身のウインドウか(4 か所で同じ判定をしていたもの) |
| qooViewerTests/Support/WindowHarness.swift | WindowHarness | 新。本物の画面を透明なウインドウに組み立てて読む |
| qooViewerTests/BookWindowSurfaceTests.swift | 本の種類ごとの下段・ほかのモード・ツールバー・ページ一覧・題 | テスト |
| qooViewerTests/BookWindowBehaviorTests.swift | 章の追従・本を替える間・パネルの隠し方・開けないファイル・シークレット | テスト |
| qooViewerTests/HomeSurfaceTests.swift | ホームの 3 画面・インスペクタ・機能の ON/OFF・小さい窓・戻った位置 | テスト |
| qooViewerTests/ToolSurfaceTests.swift | 設定の全画面・道具のウインドウ・シートと吹き出し・1 冊の書き出し | テスト |
| qooViewerTests/ViewerActionSurfaceTests.swift | 割り当てられる操作の結果 | テスト |
| qooViewerTests/CoverOverrideControllerTests.swift | 表紙の指定・既定へ戻す・切り取るときに残す位置 | テスト |
| qooViewerTests/SmallDecisionTableTests.swift | 新しいウインドウの種類・自動リネームの並べ替え・規則の JSON | テスト |
| qooViewerTests/LibraryJSONSchemaTests.swift | theCurrentShapeRoundTrips | どの種類が入っているかの判定も見る |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | resizablePane | 幅・掴みどころ・縮み方を 1 つにする(呼ぶのはサイドパネル・ホームの左ペイン・インスペクタ。R13・B14) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | ResizablePane | 上の中身(R13) |
| qooViewer/Views/Welcome/HomeLeftPaneHeader.swift | body | 3 画面が別々に付けていた幅と掴みどころを持つ(R13) |
| qooViewer/Views/Welcome/HomeLeftPaneHeader.swift | liveWidth | 3 画面が別々に付けていた幅と掴みどころを持つ(R13) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | width | `ResizablePane` の値(R13) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | liveWidth | `ResizablePane` の値(R13) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | range | `ResizablePane` の値(R13) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | growth | `ResizablePane` の値(R13) |
| qooViewer/Views/Welcome/PaneWidthDragHandle.swift | restingWidth | `ResizablePane` の値(R13) |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | liveTreeWidth | `HomeLeftPane` へ移す(R13) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | liveSidebarWidth | 同上 |
| qooViewer/Views/Welcome/WelcomeLibraryPane.swift | liveSidebarWidth | 同上 |
| qooViewer/Views/Welcome/WelcomeSearchField.swift | sizeThatFits | 要る幅を答える(R13・B14) |
| qooViewerTests/ResizablePaneTests.swift | 縮み方の試験 | テスト |
| qooViewerTests/LibrarySearchTests.swift | `members` を使わない形へ(R11) | テスト |
| qooViewerTests/WelcomeLibraryStateTests.swift | `members` を使わない形へ(R11) | テスト |
| qooViewerTests/BookInternalBrowsingTests.swift | 一覧の並びの試験 | テスト |
| qooViewerTests/SmartLibraryTests.swift | 右クリックの相手が 1 つかの試験 | テスト |
| qooViewerTests/SettingsAndBadgeWidthTests.swift | 幅の試験 | テスト |
| qooViewerTests/SidePanelBrowserStateTests.swift | 余白ごと見せる試験 | テスト |
| qooViewerTests/Support/TestWindows.swift | show | 中身を載せてから出すウインドウを前へ出す |
| qooViewerTests/ViewerViewModelTests.swift | returningBeforeTheNextSpreadShowsKeepsThePair | テスト(振り分け 38) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| B1・reveal・選んだ枠を見せる位置 | revealsTheOuterMargin(新。先頭の行は 0、下の行は余白ごと) | CI |
| B2・B3・B4・表紙のグリッド | aNewSceneStartsAtItsSavedPosition(新。位置の復元の側だけ) | 実機(焦点とグリッドの描画は CI の試験に無い。Debug の制御口で操作し、始める前に声をかける) |
| B7・表紙のグリッド | typeSelectStartsAtTheFirstSelection(新)・typeSelectFindsByDisplayName(今の試験。期待値はそのまま、呼び方だけ変える) | CI |
| B5・init・loadThumbnail・artwork・表紙の絵 | awiderImageIsCroppedHorizontally(今の試験。切り方だけ) | 実機(角の丸みと札の見た目、表紙の読み込み。同じ回でまとめて見る) |
| B6・幅の掴みどころ | 無し(ドラッグは CI で動かせない) | 実機(左右どちらの置き方でも、震えずに付いてくるか。同じ回でまとめて見る) |
| localHeader・ページの頭の読み | sizeAndRotationComeFromOneHeader(新。フォルダ・zip・頭だけで足りない画像) | CI |
| exportFormat | theExportableExtensionFollowsTheSource(今の試験)・exportableImageFollowsTheOverride(今の試験)・unwritableFormatsBecomePNG(新。書けない形式を回すと png)・exportedPageKeepsItsRealFormat(今の試験。網越しは中身から) | CI |
| firstPage・先頭のページ | firstPageFollowsOrderAndExclusions(新) | CI |
| present・本の書き出しを始める | exportsFromTheFileBrowser(新) | CI |
| classify | addToCollectionExpandsShelves(今の試験) | CI |
| makeDirectory・コレクションのメニューの中身 | contextMenuFollowsTheShelfOrder(新) | CI |
| requestAccess | requestAccessSkipsPanelWhenCovered(今の試験。同じ判定の口を通る) | CI |
| startDirectory・パネルを始める場所 | panelStartsWhereTheLastOneClosed(新。同じ場所・別の場所・控え無し・`/private` の書き方) | CI |
| writePageRows | writesOnlyChangedPages(新。向き・ページの状態の差し込みと更新)と、前後の計測(1 万ページ) | CI |
| R9 | batchInsertKeepsOneRowPerPage(新)・insertKeepsOneRowPerBook(今の試験)と、前後の計測(まとめて 1 万ページ・1 ページずつ 20 冊 × 300・更新) | CI |
| R10 | rekeyBooksSwapsPageRows(新)・containersFollowTheirFirstPage(新)・containersAreRankedForAnySpelling(新)・existingPageStatesWin(今の試験)・右クリックの相手の試験(今の試験に足す)・PageKeyRelocationTests(今の試験)と、前後の計測(PagesPerBookTimingTests。500 ページと 1 万ページ) | CI |
| R11・B12・R12・B10 | changingTheSceneReplacesTheListAtOnce(新)・aNewSceneStartsAtItsSavedPosition(新)・aNewSceneStartsAtTheSelection(新)・aSavedPositionBeyondTheEndIsBroughtBack(新)・aShelfStartsAtTheTopUnlessLeavingAGroup(新)・aRevealWaitingForGeometryIsDroppedWithTheSelection(新)・aRestoredListThatShrinksIsBroughtBack(新)・anOverestimatedRowHeightDoesNotRebuildForever(新) | CI。見え方は実機の録画 |
| B11 | 無し(閉じる途中の実測は実機でしか届かない) | 実機の録画 |
| R13・B14・resizablePane | panesYieldToTheCenter(新) | CI。見え方とドラッグは実機 |
| B15 | scrollPositionOfTheSmartLibrary(新。戻った位置) | CI。本を開く瞬間のコマは実機(録画。main と今を同じ手順で比べた) |
| B16・isReleased | aReleasedListingStaysVisible(新)・releasingWhileOpeningDiscardsTheResult(空ではなく、手放した時点の一覧のまま) | CI。コマの並びは実機(録画) |
| B17・treeVolumes | fileBrowser(新。作り直したツリーに最初に並んだ行) | CI。コマの並びは実機(録画) |
| B16・hasContents | documentBooksHaveNoContents(新)・bookContentsListsThePages | CI |
| B18 | narrowingForgetsTheSavedPosition(新)・switchingShelvesInsideAGroupIsNotAGroupExit(控えは残さず捨てる) | CI |
| B13 | smallWindowKeepsPanesInside(新) | CI。ドラッグと置き方は実機(幅 900・1300、左右の置き方、ドラッグ、隠す設定) |
| B9 | replacingTheSelectionKeepsOrPicksTheStart(新) | CI |
| forEachElement | readsMatroskaDimensions(今の試験)・rejectsBrokenMatroska(今の試験)・keepsValuesReadBeforeABrokenElement(新) | CI |
| B8・renameBack・名前の変更の取り消し | undoRestoresSurroundingSpaces(新)・renameAndTrashUndo(今の試験)・renameUndoIsRetryableWhenTheNameIsTaken(今の試験)・bulkRenameStopsAndUndoChecksIdentity(今の試験) | CI |
| body | settingsWindowButtonsShareTheWidth(新) | CI |
| R4(名前の確定) | renameTargetsTheEditedItemEvenIfTheListChangesMeanwhile(今の試験)・unchangedNameStartsNothing(新) | CI |
| R7 | everyStoreIsListedOrExcluded(新)・nonExportedColumnsAreClassified(新)・badgeWidthCoversItsText(新) | CI |
| R8 | tenThousandCoversAreScrolledAndSelected(新。表紙 1 万件の並びで、スクロールと選択の時間とセルの組み立ての回数の前後)・tenThousandPageRowsAreInsertedAndUpdated(新。ページの行)。合否にしない | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | 保存データの行の写し(行の型ごとに、読む・書くで同じ欄を並べる)を欄の対応表 1 つにする | 測った(17 列・1 万行、最適化あり、3 回): 読み 125 → 135 ms、書き 4.2 → 15.7 ms。Q51(後退は 1% まで)に反する |
| 見送り | スマートライブラリの値の選択の検索欄を、ほかの検索欄と同じ部品にする | 2026-10-24 の依頼者の決定で、この欄は標準の `NSSearchField` にした(SmartLibraryPane.swift のコメント) |
| 根拠を求められた判断 | `reconcileBookIDIfMoved` 4 つ・`FileCommandStack` の undo と redo・`CollectionRemovalUndo` の init 2 つ・`setPageLayout` 2 つは変えない | 中身を並べた。共通の行は 2〜4 行で、残りは店ごとの行の種類と知らせ。取り出すと行が増える(P27)。計算は `LayoutAutoCalculator`・`UndoHistory`・`rekeyBooks` に共通化済み |
| 根拠を求められた判断 | 設定の画面の題と絵、メモリの種類の題と説明など、値ごとの言葉の表は変えない | どれも表は 1 つずつで、同じ言葉を 2 か所に持っていない。2 か所にあったのは欄の題だけ(R6) |
| 根拠を求められた判断 | アクセス権の画面・本を探している札・ビューアのページ待ちの回転表示は変えない | 待ってから出す部分は `shownAfterWaitDelay` か、持ち主の状態で済み。前の 1 つは「キャンセル」と一緒に遅らせて出す |
| 根拠を求められた判断 | 壊れた文書を読むところ 3 つ(メタデータの規則・下書き、置き換えの記録)は変えない | 写しを残す処理は `DocumentFolder.keepAside` で共通化済み。残る差は「在るのに読めない」の扱い(規則だけは保存を止める)で、店ごとに意味が違う。取り出すと行が増える |
| 根拠を求められた判断 | 監査が挙げた、注意書きで守る 8 か所のうち 5 つは対象にしない | 今のコードを検索した。残っている注意書きは 3 つ(R7)と、設定の宣言(`AppPreferences`。画面の名前は宣言 1 か所だけで、二重ではない) |
| 根拠を求められた判断 | `--consumed` が「期待値が消えた」と出す 2 つの試験 | `samePathComparesStringsOnly` の 3 つの期待値は、口の名前を変えて panelStartsWhereTheLastOneClosed に全部ある。`aMissingFileGivesNil` は、消した口(`pixelSize(ofFileAt:)`)の 1 行だけ外した。同じ試験の `headerInfo(ofFileAt:)` の期待値は残る |
| 根拠を求められた判断 | 消した `HomeScrollMemoryTests` の 4 つの試験(waitsUntilTheContentReachesThePosition・savesAfterRestoring・ignoresGeometryBeforeBegin・ignoresEmptyGeometry) | 「隠して待つ」仕組みの試験。仕組みを無くした(R12)。位置へ戻ることは `HomeShelfGridTests` の 3 つが実物のグリッドで見る |
| 範囲外 | `CollectionGridView.tile` の右クリックの相手は、セルを組むときに求めるまま | 絞る相手は本ではなくコレクションの数だけ |
| 範囲外 | 2 冊の場所を入れ替える付け替えは、ページ数の 2 乗のまま(main も同じ) | 行き先の本に行が残っている間だけ起きる。1 冊を空いた場所へ動かすときは起きない |

## 引き継ぎ

- 実機で見るもの(B1〜B6)は 2026-12-28 に確かめた(結果は `.review.md`)
- MANUAL・CHANGELOG・docs は 2026-12-28 の指示で更新した
