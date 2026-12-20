# 段6: 大きい型の切り分けと残りの重複 計画(2026-12-20)

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | ビューアから、書き出しの流れ(画像・本)を型 `ViewerExport` へ、AppKit の部品(クリックの受け口・位置と大きさの知らせ)を別のファイルへ移す。ズームの位置の計算は既にある計算の型 `PageAreaLayout` へ移す。`ViewerView` は画面の組み立てと操作の受け付けを持つ |
| R2 | ページの読み込み(`PageLoader`)から、ページの大きさの表・rar の書庫を頭から読んで大きさを調べる処理・開いた PDF の控えを、それぞれ 1 つの型へ移す。書庫と PDF は今までどおり `PageLoader` の中だけで触り、ページの復号はその外で行う |
| R3 | ファイルブラウザのツリーから、開いているフォルダの見張りと、ネットワークサーバの探索・接続を、それぞれ 1 つの型へ移す |
| R4 | ファイルブラウザの状態にある「画面への依頼」(見える位置へ動かす・位置を戻す・焦点・クイックルック・名前の変更・検索欄・ツリーの読み直し)を 1 つの値 `FileBrowserRequests` にまとめ、通し番号の付け方を 1 か所にする |
| R5 | コレクションのストアから、同期フォルダの判定の型と関数、本と同期フォルダが在るかの確かめ(メインの外で走る部分)、取り消しのための記録の型を別のファイルへ移す。行を書く関数はストアに残す |
| R6 | 保存データの書き出しと読み込みを、種類(ブックマーク・レイアウト・メタデータ・コレクション・読書位置とスマートライブラリ)ごとのファイルに分け、書き出しと読み込みを隣に並べる。7 つの引数で渡していたストアは 1 つの値で渡す |
| R7 | 残りの重複を 1 つにする: 環境設定から 2 つのキャッシュへ上限を渡す関数、キーとマウスの割り当ての関数の組、レイアウトの 1 項目を書く 4 つの関数、本の書き出しのシートを出す 3 つの値と 2 つのシート、画像を書く 2 つの同じ関数。テストだけが使う並べ替えはテストへ移す |
| R8 | 見え方・保存データ・読み書きの回数・メインで行う仕事の量は変えない。移すだけの変更と中身を変える変更はコミットを分け、移すだけのほうは行が同じことを機械で確かめる |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| V1 | コードの量(コメント・空行を除くアプリの Swift) | 150〜250 行減の見込み。型の宣言は 4〜8 個増、関数は 10〜20 個減の見込み。実装の後に `--count` の値へ書き直す | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| `exportImage` | `ViewerExport` の `func exportImage(_ request: ImageExportRequest, from viewModel: ViewerViewModel, preferences: AppPreferences, window: NSWindow?)`。1 ページ・見開きを、形式を決める → 保存先を尋ねる → 鍵から番号を引き直す → 書く、の 1 つの流れにする。StackNest の 1 ページだけは今までどおり先に取り寄せ、保存先を選んだ後は番号を引き直さずに取り寄せた中身を書く | `ViewerView.exportImage`(866 行)・`exportStackNestPage`(837 行)・`presentImageExportSavePanel`(1135 行)。共通部品 `ImageExporter`・`ChoosingPanel`・`WindowSheet` を使う |
| `startBookExport` | `ViewerExport` の `func startBookExport(format: BookExportFormat, of viewModel: ViewerViewModel, preferences: AppPreferences, stores: UnobservedStores, window: NSWindow?)`。`ViewerExport` はどの値も持ち続けない | `ViewerView.startOpenBookExport`(994 行)・`cancelOpenBookExportIfNeeded`(1042 行)。保存先の決め方は下の `make` を使う |
| `make` | `BookExportRequest` の `static func make(book: MangaBook, format:preferences:bookmarkStore:layoutStore:metadataStore:collectionStore:usesPageListCache:window:) async -> BookExportRequest?` | `FileBrowserBookSheet.Export.make`(`CrossFeatureActions.swift` 265 行)と `ViewerView.startOpenBookExport` の後半。`FileBrowserBookSheet`・`HomeBookExportRequest`・`ViewerView.OpenBookExportRequest` の 3 つの値を `BookExportRequest` 1 つにする。書き出しを止める `cancel()` も持つ(元は `FileBrowserBookSheet.cancelExport`。`FileBrowserState.releaseResources` が呼ぶ) |
| `bookExportSheet` | `func bookExportSheet(_ request: Binding<BookExportRequest?>, allowsCoverSelection: Bool) -> some View` | `homeBookExportSheet`(`CrossFeatureActions.swift` 296 行)と `FileBrowserPane.bookSheet`(161 行)。消えたら書き出しを止め、値が同じ id のときだけ下ろす(ファイルブラウザの今の形。ホームの値は消えると同時に無くなるので、下ろしても変わらない)。ファイルブラウザの値は状態を弱く持つ `Binding` で渡す |
| `contentPoint` | `PageAreaLayout` の `static func contentPoint(atViewportPoint: CGPoint, scrollPosition: CGPoint, contentSize: CGSize, scale: CGFloat, scrollContentSize: CGSize) -> CGPoint` | `ViewerView.contentPoint`(3160 行)・`contentOrigin`(3141 行)の式 |
| `scrollTarget` | `PageAreaLayout` の `static func scrollTarget(showing contentPoint: CGPoint, atViewportPoint: CGPoint, contentSize: CGSize, scale: CGFloat, scrollContentSize: CGSize) -> CGPoint` | `ViewerView.scrollTarget`(3186 行)の式 |
| `reportingFrame` | `func reportingFrame(in space: FrameSpace, _ onChange: @escaping (CGRect) -> Void) -> some View`。`FrameSpace` は `.window`(ウインドウの中)・`.screen`(画面の上)。座標の直しは部品が 1 か所で行う。外れるときに閉包を外す | `WindowYPositionAccessor`・`PageAreaFrameAccessor`・`PanelScreenFrameAccessor` とその `NSView` 3 つ(`ViewerView.swift` 4621〜4785 行)。違うのは知らせる値の座標だけ |
| `note` | `PageSizeTable`(値の型。`PageLoader` の中に持つ)の `mutating func note(_ size:forPageID: String, isArchive: Bool, replacing: Bool = true)`。rar の読み通しは `replacing: false`(既にある値を上書きしない)で、ページの一覧を探さず ID で渡す | `PageLoader.notePageSize`(1026 行)と、`noteRarScanSizes`(1132 行)の同じ書き込み |
| `adoptSaved` | `PageSizeTable` の `mutating func adoptSaved(_ sizes: [String: [Int]], pages: [PageRef])` | `PageLoader.loadPersistedPageSizes`(1354 行)の表に入れる部分。読むのは今までどおり `BookPageListCache`。保存済みが 1 つでも戻ったかを `hadSaved` で答える(`fileScanPage` 1270 行が読む) |
| `takeUnsaved` | `PageSizeTable` の `mutating func takeUnsaved(pages: [PageRef]) -> [String: [Int]]` と、見るだけの `hasUnsaved`。順は今のまま: `hasUnsaved` と記録してよいか → 指紋を取る → 取れたら `takeUnsaved` で印を下ろす | `PageLoader.persistPageSizesIfNeeded`(1369 行)の値を作る部分。書くのは今までどおり `BookPageListCache` |
| `readRarPageSizes` | `nonisolated static func readRarPageSizes(url:wanted:report:) throws -> [String: RarPageSize]`(形は変えず、ファイルだけ分ける) | `PageLoader.readRarPageSizes`(1166〜1226 行。後ろの `scanPage` の説明は残す) |
| `document` | `PDFDocumentCache`(値の型。`PageLoader` の中に持つ)の `mutating func document(for container: PDFContainer, open: () -> CGPDFDocument?) -> CGPDFDocument?` | `PageLoader.pdfDocument`(2224 行)・`touchInMemoryPDF`(2251 行)・`evictInMemoryPDFsIfNeeded`(2261 行)。開くのは今までどおり `openPDFDocument` と `BookLoader.pdfDocument` |
| `setNeedsUpdate` | `FileBrowserTreeWatch` の `func setNeedsUpdate()`。作るときに、開いている行を答える閉包と、変わった行を受け取る閉包を渡す。`start`・`stop` を持つ | `Coordinator.scheduleWatchUpdate`(442 行付近)・`resolveRootSpellings`・`handleExternalChange`。共通部品 `FileSystem.makeFolderWatch` と `FileBrowserTreeWatchPlan` を使う |
| `connect` | `FileBrowserTreeServers` の `func connect(to server: String)`。`weak var state` と `locale` を持ち、繋がるのを待った後に読む。ツリーが外れたら `Coordinator` が `state` を nil にするので、外れた後は移動も知らせもしない(今と同じ)。`start`・`stop`・`explainLocalNetworkAccess` を持つ | `Coordinator.connect`・`startNetworkServers`・`stopNetworkServers`・`explainLocalNetworkAccess`・`showProblem`・`message`(`FileBrowserTreeView.swift` 1548〜1739 行)。探索と接続は今までどおり `NetworkServerDirectory` |
| `scroll` | `FileBrowserRequests`(値の型。`FileBrowserState` が `@Published` で 1 つ持つ)の `mutating func scroll(to id: String, placement: ScrollPlacement = .minimal)`。ほかに `restoreScroll`・`focus`・`quickLook`・`rename`・`cancelRename`(出した依頼の取り下げ。今は 4 か所が nil にする)・`focusSearch`・`endNameEditing`・`reloadTree` | `FileBrowserState` の `scrollRequest`・`scrollRestoreRequest`・`focusRequest`・`quickLookRequest`・`renameRequest`・`searchFocusRequest`・`nameEditingCancelSerial`・`fileSystemChange` と、番号 8 つ(89〜430・715・716・726・1143〜1373・1684 行) |
| `check` | `CollectionExistenceCheck` の `nonisolated static func check(_ probes: [BookLocationResolver.Probe], syncFolders: [UUID: CollectionStore.SyncFolderProbe], access: borrowing FileAccess) -> Outcome?` | `CollectionStore.scheduleExistenceRefresh` の `FileSystem.run` の中身(1616〜1650 行)。判定は今までどおり `BookLocationResolver`・`ItemStatus` |
| `buildExportFile` | `static func buildExportFile(selection: ExportSelection, from stores: Stores, cachesPageList: Bool = true) async -> (QooLibraryExportFile, ExportResult)` | `LibraryImportExportService.buildExportFile`(81 行)。`Stores` は 5 つのストアと `BackupStores?` を持つ値 |
| `apply` | `static func apply(_ file: QooLibraryExportFile, policies: ImportPolicies, to stores: Stores, cachesPageList: Bool = true) async -> ImportSummary` | `LibraryImportExportService.apply`(718 行) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 本の書き出しのシートを出す値 | 同じ材料の値が 3 つ(ビューア・ファイルブラウザ・ホーム)、保存先を決める手順が 2 つ、シートを出す所が 3 つ | 値も手順も 1 つ、本を開いていない 2 画面のシートも 1 つ・値だけ 1 つ | 0・2 | 値も手順も 1 つ、本を開いていない 2 画面のシートも 1 つ | 無し(ビューアのシートは、今の向き・見開きと書き出した後の動作を渡すので別に残す) |
| 画像の書き出しの手順 | 1 ページ・StackNest の 1 ページ・見開きで、同じ失敗の知らせと保存先の尋ね方が 3 回 | `ViewerExport` の 1 つの流れ・3 つのまま移す | 0・2 | `ViewerExport` の 1 つの流れ | 無し(StackNest の 1 ページが先に取り寄せた中身を書く所は残す。形式が分からないときの知らせの違いは、番号が並びの外のときだけで、操作では出ない) |
| 画像を書く関数 | `writeSinglePage` と `writeCombinedImage` の中身が同じ | 1 つ(`writeSinglePage` を `write` と呼ぶ)・今のまま | 0・1 | 1 つ(`writeSinglePage` を `write` と呼ぶ) | 無し |
| 位置と大きさの知らせ | 同じ作りの部品が 3 組 | 1 組・今のまま 3 組 | 0・2 | 1 組 | 無し |
| 画面への依頼の番号 | 種類ごとの番号 8 つと、それぞれの場所での「1 足して値を作る」 | `FileBrowserRequests` の 1 つの番号・種類ごとの番号のまま関数だけにする | 0・7 | `FileBrowserRequests` の 1 つの番号 | 無し |
| キャッシュの上限を渡す | ページのサムネイルとファイルブラウザの絵で同じ関数と番号が 2 組 | 1 つの関数と 1 つの番号・今のまま 2 組 | 0・1 | 1 つの関数と 1 つの番号 | 無し |
| キーとマウスの割り当て | 引く・今の割り当て・足す・消すがキー用とマウス用で 2 つずつ。既定の値を入れる 6 行が `init` と `reloadFromDefaults` に 2 回 | 中身を 1 つにし、呼ぶ側の名前は残す・今のまま | 0・5 | 中身を 1 つにし、呼ぶ側の名前は残す | 無し |
| レイアウトの 1 項目を書く | 向き・見開き・コントラスト補正・並びの 4 つの関数が、書く列だけ違う | 書いて知らせる手順を 1 つにし、4 つの名前は残す・今のまま | 0・3 | 書いて知らせる手順を 1 つにし、4 つの名前は残す | 無し |
| ストアの渡し方 | 書き出しと読み込みの 2 つの入口と、中の 9 つの関数が、同じストアを別々の引数で受け取る | `Stores` 1 つ・今のまま | 0・1 | `Stores` 1 つ | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/ViewModels/ViewerExport.swift | (ファイルの先頭) | 型の宣言。元は `ViewerView` 115・119・215・218・220 行の `@State` |
| qooViewer/ViewModels/ViewerExport.swift | exportImage | 表 3 |
| qooViewer/ViewModels/ViewerExport.swift | startBookExport | 表 3 |
| qooViewer/ViewModels/ViewerExport.swift | cancelBookExport | 移す: `ViewerView.cancelOpenBookExportIfNeeded`(1042 行) |
| qooViewer/ViewModels/ViewerExport.swift | cleanUpExportedBook | 移す: `ViewerView.cleanUpExportedBook`(1065 行)。共通部品 `BookDataDeletion`・`PlaceKey` を使う |
| qooViewer/ViewModels/ViewerExport.swift | chooseDestination | 移す: `ViewerView.presentImageExportSavePanel`(1135 行)。共通部品 `ChoosingPanel`・`WindowSheet` を使う |
| qooViewer/Views/Export/BookExportRequest.swift | (ファイルの先頭) | 移す: `CrossFeatureActions.swift` 247〜325 行と `FileBrowserState.swift` 1736〜1759 行 |
| qooViewer/Views/Export/BookExportRequest.swift | make | 移す: `CrossFeatureActions.swift` 247〜325 行と `FileBrowserState.swift` 1736〜1759 行 |
| qooViewer/Views/Export/BookExportRequest.swift | bookExportSheet | 移す: `CrossFeatureActions.swift` 247〜325 行と `FileBrowserState.swift` 1736〜1759 行 |
| qooViewer/Views/ClickZoneArea.swift | (ファイルの先頭) | 移す(中身は変えない): `ViewerView.swift` 4310〜4618 行の `ClickZoneArea`・`ClickZoneView`・`ThumbnailGridGesturePressBox` |
| qooViewer/Views/ViewFrameReporter.swift | (ファイルの先頭) | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | reportingFrame | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | makeNSView | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | updateNSView | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | dismantleNSView | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | layout | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | viewDidMoveToWindow | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewFrameReporter.swift | report | 移す: `ViewerView.swift` 4621〜4785 行の 3 組 |
| qooViewer/Views/ViewerView.swift | handleOnDisappear | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | setUpWindowObservers | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | exportImage | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | exportStackNestPage | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | startOpenBookExport | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | cancelOpenBookExportIfNeeded | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | finishOpenBookExport | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | cleanUpExportedBook | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | presentImageExportSavePanel | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | contentOrigin | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | contentPoint | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | scrollTarget | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | applyZoomAnchor | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | applyPinchZoom | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | applySheets | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | applyLayoutAlerts | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | pageImageStatusOverlay | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | pageArea | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | toolbarBottomReader | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ViewerView.swift | contextMenuContent | 移した先(`ViewerExport`・`PageAreaLayout`・`ViewFrameReporter`)を呼ぶ。移した関数は消す |
| qooViewer/Views/ContentView.swift | body | 共通部品 `reportingFrame` を使う(303・1690 行) |
| qooViewer/Views/ThumbnailGridView.swift | body | 共通部品 `reportingFrame` を使う(324 行) |
| qooViewer/Models/PageAreaLayout.swift | contentOrigin | 移す: `ViewerView` 3141・3160・3186 行 |
| qooViewer/Models/PageAreaLayout.swift | contentPoint | 移す: `ViewerView` 3141・3160・3186 行 |
| qooViewer/Models/PageAreaLayout.swift | scrollTarget | 移す: `ViewerView` 3141・3160・3186 行 |
| qooViewer/Services/PageSizeTable.swift | (ファイルの先頭) | 移す: `PageLoader` 121〜124・152 行の値と 1026・1132・1354・1369 行 |
| qooViewer/Services/PageSizeTable.swift | note | 移す: `PageLoader` 121〜124・152 行の値と 1026・1132・1354・1369 行 |
| qooViewer/Services/PageSizeTable.swift | adoptSaved | 移す: `PageLoader` 121〜124・152 行の値と 1026・1132・1354・1369 行 |
| qooViewer/Services/PageSizeTable.swift | takeUnsaved | 移す: `PageLoader` 121〜124・152 行の値と 1026・1132・1354・1369 行 |
| qooViewer/Services/RarPageSizes.swift | (ファイルの先頭) | 移す(中身は変えない): `PageLoader` 1159〜1226 行 |
| qooViewer/Services/RarPageSizes.swift | readRarPageSizes | 移す(中身は変えない): `PageLoader` 1159〜1226 行 |
| qooViewer/Services/RarPageSizes.swift | record | 移す(中身は変えない): `PageLoader` 1159〜1226 行 |
| qooViewer/Services/RarPageSizes.swift | finishPending | 移す(中身は変えない): `PageLoader` 1159〜1226 行 |
| qooViewer/Services/PDFDocumentCache.swift | (ファイルの先頭) | 移す: `PageLoader` 61〜69・2224〜2270 行 |
| qooViewer/Services/PDFDocumentCache.swift | document | 移す: `PageLoader` 61〜69・2224〜2270 行 |
| qooViewer/Services/PDFDocumentCache.swift | removeAll | 移す: `PageLoader` 61〜69・2224〜2270 行 |
| qooViewer/Services/PageLoader.swift | pageSize | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | filePageSize | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | notePageSize | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | noteRarScanSizes | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | startRarScanIfNeeded | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | waitForRarScan | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | fileScanPage | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | loadPersistedPageSizes | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | persistPageSizesIfNeeded | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | pdfDocument | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | touchInMemoryPDF | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | evictInMemoryPDFsIfNeeded | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Services/PageLoader.swift | releaseAllResources | `PageSizeTable`・`PDFDocumentCache` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | (ファイルの先頭) | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | init | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | start | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | stop | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | setNeedsUpdate | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | resolveRootSpellings | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | handleEvents | 移す: `FileBrowserTreeView.swift` の `Coordinator` 363〜366・434〜540 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | (ファイルの先頭) | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | init | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | deinit | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | start | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | stop | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | connect | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | explainLocalNetworkAccess | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | message | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeServers.swift | showProblem | 移す: `FileBrowserTreeView.swift` の `Coordinator` 1548〜1739 行 |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | makeNSView | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | dismantleNSView | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | applyNetworkServers | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | refreshNetworkServerRows | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | start | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | stop | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | update | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | scheduleWatchUpdate | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | resolveRootSpellings | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | handleExternalChange | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | expandedLocalRows | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | startNetworkServers | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | stopNetworkServers | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | connect | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | rowClicked | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | connectFromMenu | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | explainLocalNetworkAccess | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | message | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | showProblem | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | isBusyServer | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | deinit | `FileBrowserTreeWatch`・`FileBrowserTreeServers` を使う。移した関数は消す |
| qooViewer/ViewModels/FileBrowserRequests.swift | (ファイルの先頭) | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | scroll | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | restoreScroll | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | focus | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | quickLook | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | rename | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | cancelRename | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | focusSearch | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | endNameEditing | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | reloadTree | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserRequests.swift | nextSerial | 移す: `FileBrowserState` 89〜430・716・726・1143〜1373 行の依頼の値と番号 |
| qooViewer/ViewModels/FileBrowserState.swift | requests | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | requestFocus | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | requestQuickLook | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | requestSearchFocus | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | requestRename | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | settleRenameRequest | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | finishRenameRequest | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | saveScrollOrigin | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | moveSelection | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | typeSelect | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | apply | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | move | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | handleFileSystemChange | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | releaseResources | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | bookSheet | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | init | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | noteFileSystemChange | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | noteFileSystemChangeInUnknownScope | `FileBrowserRequests` を使う |
| qooViewer/ViewModels/FileBrowserState.swift | takeSavedScrollRestoration | `FileBrowserRequests` を使う |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | takeRenameRequest | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | adoptWhenCreated | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | applyFocusAndQuickLook | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | applyScroll | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | body | `state.requests` と `bookExportSheet` を使う |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | bookSheet | `state.requests` と `bookExportSheet` を使う |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | update | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | update | `state.requests` を読む |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | (ファイルの先頭) | 依頼の型の置き場所に合わせる(686 行) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | presentExport | `BookExportRequest.make` を使う |
| qooViewer/Views/Welcome/CollectionDetailView.swift | body | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/Views/Welcome/CollectionDetailView.swift | startExport | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/Views/Welcome/CollectionDetailView.swift | exportRequest | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | startExport | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | exportRequest | `BookExportRequest` と `bookExportSheet` を使う |
| qooViewer/ViewModels/CollectionFolderSync.swift | (ファイルの先頭) | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | canonicalBlocking | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | canonical | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | syncedAddRefusal | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | syncedRemoveRefusal | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | contains | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionFolderSync.swift | syncFolderStatus | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 1307〜1480・1747〜1876 行の、行に触らない型と関数 |
| qooViewer/ViewModels/CollectionExistenceCheck.swift | (ファイルの先頭) | 表 3 |
| qooViewer/ViewModels/CollectionExistenceCheck.swift | check | 表 3 |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | (ファイルの先頭) | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 2098〜2200 行の記録の型 |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | init | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 2098〜2200 行の記録の型 |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | shortfall | 移す(中身も名前も変えない。`CollectionStore` の拡張に置く): `CollectionStore` 2098〜2200 行の記録の型 |
| qooViewer/ViewModels/CollectionStore.swift | scheduleExistenceRefresh | `CollectionExistenceCheck.check` を呼ぶ |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | (ファイルの先頭) | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | buildExportFile | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | apply | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | write | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | read | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | removingStackNestBooks | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | yieldPeriodically | 移す: `Services/LibraryImportExportService.swift` の入口と、選択・方針・結果の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | (ファイルの先頭) | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | locate | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | firstLocated | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | locateAll | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | bookLocatorHints | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | gatherHints | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | loadBook | 移す(中身は変えない): 同 226〜346 行と 1020 行の型 |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | (ファイルの先頭) | 移す: 同 348・880・1301 行 |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | exportBookmarks | 移す: 同 348・880・1301 行 |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | applyBookmarks | 移す: 同 348・880・1301 行 |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | clampedPageIndex | 移す: 同 348・880・1301 行 |
| qooViewer/Services/LibraryImportExport/LayoutsBackup.swift | (ファイルの先頭) | 移す: 同 429・1374 行 |
| qooViewer/Services/LibraryImportExport/LayoutsBackup.swift | exportLayouts | 移す: 同 429・1374 行 |
| qooViewer/Services/LibraryImportExport/LayoutsBackup.swift | applyLayouts | 移す: 同 429・1374 行 |
| qooViewer/Services/LibraryImportExport/MetadataBackup.swift | (ファイルの先頭) | 移す: 同 215・950 行 |
| qooViewer/Services/LibraryImportExport/MetadataBackup.swift | exportMetadata | 移す: 同 215・950 行 |
| qooViewer/Services/LibraryImportExport/MetadataBackup.swift | applyMetadata | 移す: 同 215・950 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | (ファイルの先頭) | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | exportCollections | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | makePendingItems | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | applyCollections | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | applyAutoFolder | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | applyPinnedCollections | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | resolve | 移す: 同 515・1039・1078・1261・1280 行 |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | (ファイルの先頭) | 移す: 同 150・198・868・891 行 |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | exportReadingStates | 移す: 同 150・198・868・891 行 |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | applyReadingStates | 移す: 同 150・198・868・891 行 |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | exportSmartLibrary | 移す: 同 150・198・868・891 行 |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | decodePins | 移す: 同 150・198・868・891 行 |
| qooViewer/ViewModels/AppPreferences.swift | applyDiskCacheSettings | 移す: 同じファイルの 822・862 行の 2 つを 1 つにする。受け手は共通部品 `DiskCacheBudget` の番号の判定のまま |
| qooViewer/ViewModels/AppPreferences.swift | applyThumbnailDiskCacheSettings | 移す: 同じファイルの 822・862 行の 2 つを 1 つにする。受け手は共通部品 `DiskCacheBudget` の番号の判定のまま |
| qooViewer/ViewModels/AppPreferences.swift | applyFileBrowserThumbnailCacheSettings | 移す: 同じファイルの 822・862 行の 2 つを 1 つにする。受け手は共通部品 `DiskCacheBudget` の番号の判定のまま |
| qooViewer/ViewModels/AppPreferences.swift | init | 移す: 同じファイルの 822・862 行の 2 つを 1 つにする。受け手は共通部品 `DiskCacheBudget` の番号の判定のまま |
| qooViewer/ViewModels/KeyBindingStore.swift | init | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | reloadFromDefaults | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | applyDefaults | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | binding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | setBinding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | resolvedAction | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | assignedAction | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | addKeyBinding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | removeKeyBinding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | addMouseBinding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/KeyBindingStore.swift | removeMouseBinding | 移す: 同じファイルの 230〜440 行の組を 1 つの中身にする |
| qooViewer/ViewModels/LayoutStore.swift | changeSettings | 移す: 同じファイルの 325〜390 行の 4 つに共通の手順 |
| qooViewer/ViewModels/LayoutStore.swift | setReadingDirectionOverride | 移す: 同じファイルの 325〜390 行の 4 つに共通の手順 |
| qooViewer/ViewModels/LayoutStore.swift | setForcedDisplayMode | 移す: 同じファイルの 325〜390 行の 4 つに共通の手順 |
| qooViewer/ViewModels/LayoutStore.swift | setContrastCorrectionEnabled | 移す: 同じファイルの 325〜390 行の 4 つに共通の手順 |
| qooViewer/ViewModels/LayoutStore.swift | setPageOrderOverride | 移す: 同じファイルの 325〜390 行の 4 つに共通の手順 |
| qooViewer/Services/ImageExporter.swift | write | 移す: 同じファイルの 205・216 行の 2 つを 1 つにする。共通部品 `FileItems.place` を使う |
| qooViewer/Services/ImageExporter.swift | writeSinglePage | 移す: 同じファイルの 205・216 行の 2 つを 1 つにする。共通部品 `FileItems.place` を使う |
| qooViewer/Services/ImageExporter.swift | writeCombinedImage | 移す: 同じファイルの 205・216 行の 2 つを 1 つにする。共通部品 `FileItems.place` を使う |
| qooViewer/Models/SmartLibrary.swift | sortedComparingBooks | 消す(テストの見本へ移す) |
| qooViewerTests/SmartLibraryTests.swift | sortedComparingBooks を見本として置く | テスト |
| qooViewerTests/ViewerExportTests.swift | 新しいテスト 4 つ | テスト |
| qooViewerTests/PageLoaderPartsTests.swift | 新しいテスト 2 つ | テスト |
| qooViewerTests/FileBrowser/FileBrowserRequestsTests.swift | 新しいテスト 1 つ | テスト |
| qooViewerTests/FileBrowser/FileBrowserTreeServersTests.swift | 新しいテスト 1 つ | テスト |
| qooViewerTests/PageAreaLayoutTests.swift | ズームの位置の計算のテストを足す | テスト |
| qooViewerTests/FileBrowser/FileBrowserStateTests.swift | 依頼の読み先を `state.requests` にする(期待する値は変えない) | テスト |
| qooViewerTests/Support/InMemoryLibrary.swift | ストアを `Stores` で渡す | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 依頼の読み先を `state.requests` にする(期待する値は変えない) | テスト |
| qooViewerTests/FileBrowser/FileBrowserNameEditingTests.swift | 依頼の読み先を `state.requests` にする(期待する値は変えない) | テスト |
| qooViewerTests/FileBrowser/FileBrowserOperationsTests.swift | 依頼の読み先を `state.requests` にする(期待する値は変えない) | テスト |
| qooViewerTests/ImageExporterTests.swift | `write` を呼ぶ | テスト |
| qooViewerTests/FileOperations/WriteSideTests.swift | `write` を呼ぶ | テスト |
| qooViewerTests/FileOperations/LaunchAndTerminationFileWorkTests.swift | ストアを `Stores` で渡す | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| `exportImage`・画像の書き出しの手順 | exportedPageFollowsItsKeyWhenTheOrderChanges(新規。保存先を選ぶ間に並びが変わっても同じページを書く。消えていれば書かずに知らせる) | CI |
| `exportImage` | mergedSpreadIsWrittenInReadingOrder(新規。名前と形式は前のページに従う) | CI |
| `exportImage`(StackNest の本) | stackNestPageIsFetchedBeforeAskingWhereToSave(新規。保存先を尋ねる前に取り寄せ、尋ねる間に並びから消えても取り寄せた中身を書く) | CI |
| `startBookExport`・`make`・本の書き出しのシートを出す値 | bookExportRequestUsesTheFixedFolderOrAsks(新規。決めたフォルダがあれば尋ねない、解決できなければ尋ねる、取り消したら出さない) | CI |
| `bookExportSheet` | 自動テスト無し: SwiftUI のシートは起動したアプリでしか出ない。ビューア・ファイルブラウザ・コレクション・スマートライブラリの 4 か所でシートを出し、書き出して閉じる。ファイルブラウザとコレクションでは、出したまま本を開く・ウインドウを閉じるもして、書き出しが止まり、戻ってもシートが出直さないことを見る | 実機(前もって声をかける。合成名の本と使い捨てボリュームを使う) |
| `contentPoint`・`scrollTarget` | zoomKeepsThePointUnderTheCursor(新規。拡大の前後で同じ点が同じ位置に来る。中央寄せの余白があるときも) | CI |
| `reportingFrame`・位置と大きさの知らせ | 自動テスト無し: 実際のウインドウの位置が要る。右クリックの左右の判定・サムネイル一覧の外のクリック・ツールバーの自動表示・サイドパネルの枠を、ウインドウの大きさを変えた後に操作して見る | 実機(前もって声をかける) |
| `note`・`adoptSaved`・`takeUnsaved` | pageSizeTableSavesOnlyNewArchiveSizes(新規。書庫のページだけが保存の対象で、渡すまで印は残り、渡すと下りる。保存済みが戻ったかを答え、読み通しの値は既にある値を上書きしない) | CI |
| `adoptSaved`・`takeUnsaved` | pageSizesPersistAcrossLoaders(既存) | CI |
| `readRarPageSizes` | rarScanCoversEveryArchiveInAFolderBook(既存) | CI |
| `document` | pdfCacheDropsTheOldestInMemoryDocument(新規。書庫の中の PDF は 3 つまで、ディスクの PDF は数えない) | CI |
| `setNeedsUpdate` | eventPathsAreTranslatedToRowsUnderLinkedRoots(既存。読み替えの計算は変えない) | CI |
| `setNeedsUpdate`・`connect` | 自動テスト無し: ツリーの行は起動したアプリでしか組まれない。使い捨てボリュームのフォルダを開き、外でフォルダを足す・消す・名前を変えると行が追うこと、設定でネットワークを切り替えるとサーバの組が出て消えることを見る。サーバへの接続は試さない | 実機(前もって声をかける) |
| `connect` | connectResultReachesOnlyAShownTree(新規。偽の接続先で、繋がる・もう繋がっている・断られた・使えないの 4 つの答えの先と、待つ間にツリーが外れたら何もしないこと) | CI |
| `connect` | doesNotOverlapConnects(既存。探索と接続の本体は変えない) | CI |
| `scroll`・画面への依頼の番号 | everyRequestGetsItsOwnSerial(新規。同じ項目への 2 回目の依頼が別物になる。ほかの種類の依頼は変わらない。取り下げた名前の変更は残らない) | CI |
| `check` | aMissingSyncFolderIsAskedAboutWhenGoneOrTrashed(既存) | CI |
| `check` | booksStayWhileTheSyncFolderIsAbsent(既存) | CI |
| 取り消しの記録(R5) | undoingACollectionDeletionRestoresItExactly(既存) | CI |
| `buildExportFile`・`apply`・ストアの渡し方 | collectionsRoundTripThroughTheFile(既存。ほかに `LibraryImportTests`・`LibraryBackupTests` の全件) | CI |
| 画像を書く関数 | writingASinglePageCopiesTheRawBytes(既存) | CI |
| キャッシュの上限を渡す | 自動テスト無し: テスト用の設定は実物のキャッシュへ渡さない決まり。Debug 版で片方ずつ OFF にし、消えるのがそのキャッシュだけであることを使用量で見る(どちらも作り直せる絵) | 実機(前もって声をかける) |
| キャッシュの上限を渡す | anOlderConfigurationIsIgnored(既存。古い番号の設定は捨てる) | CI |
| キーとマウスの割り当て | bindingsSurviveReopening(既存。ほかに `KeyBindingStoreTests` の全件) | CI |
| レイアウトの 1 項目を書く | thePinnedOrderIsStoredAsKeys(既存。ほかに `LayoutStoreTests` の全件) | CI |
| R7 のテストへ移す並べ替え | sortedIndicesMatchComparingBooks(既存。見本の置き場だけ変わる) | CI |
| R8(移すだけの変更) | 自動テスト無し: 移すだけのコミットで、消えた行と足した行を並べ替えて比べ、違いが `private` の有無・`import`・型の囲みだけであることを確かめる | 手元 |
| R8(閉じたウインドウの解放) | 自動テスト無し: 本を開いて画像と本を書き出し、ウインドウを閉じた後、`AppState`・ビューア・`PageLoader` が残らないことを制御口の数で見る | 実機(前もって声をかける) |
| V1 | 自動テスト無し: `make-plan.py --count` で数える | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | ビューアの状態から、メタデータ・目次の取り込みを型に分けない | 取り込みの 12 個の関数が、残りと同じ値を 20 個読み書きし、残りの関数を 10 個呼ぶ。分けると値の受け渡しが増える。台帳の呼び出しの表で数えた(2026-12-20。新しいビルドから作り、行番号は `items/functions.tsv` を使った) |
| 見送り | ビューアの状態から、見開き・レイアウトの反映を型に分けない | 13 個の関数が、残りと同じ値を 25 個読み書きし、残りの関数を 12 個呼ぶ。見開きの並びの計算は既に `EffectivePageOrder`・`PageLanding` に出ている |
| 見送り | スライドショーを型に分けない | コード 52 行・4 個の関数。分けると、ページ送り・終わりの動作・出ている尋ねごとを渡す口が要り、行が増える |
| 見送り | コレクションの取り消せる削除の関数を型に分けない(記録の型だけ分ける) | ストアの中だけの関数を 26 個呼ぶ。分けると、その 26 個をストアの外から呼べるようにすることになる |
| 見送り | コレクションの存在の確かめ・同期・掃除を 1 つの型にまとめない(メインの外で走る部分と判定だけ分ける) | 結果を入れる `locationByItemID` などは一覧の画面が直接見ている値で、ストアに残す必要がある。残りと共有する値は 12 個 |
| 見送り | ツリーの中身(行・読み込み・開く)を型に分けない | 36 個の関数が、AppKit の一覧(`outline`)を直接動かしながら行を変える。残りの関数を 21 個呼び、11 個から呼ばれる |
| 見送り | 環境設定のキャッシュの設定を `AppStores` へ移さない(1 つの関数にするだけ) | 設定を変えた時に渡す処理で、`AppPreferences` の値と同時に走る必要がある。移すと `AppStores` に購読が 4 つ増える |
| 範囲外 | `BookmarkListView`・`SidePanelView`・`SmartLibraryPane`・`ContentView`(2,060〜2,876 行) | 構成図の段 6 の 7 つに入っていない |
| 台帳の漏れ | 触る所の一覧の行番号 | 台帳の `ledger/functions.tsv` の場所は判定した時点のもので、今のコードと 5,090 件ずれ、無くなったファイルが 35 ある。今の場所は `items/functions.tsv` にある。この計画の一覧は今の場所から作った。道具(`make-plan.py`・`ledger.py`)は直していない |
| 根拠を求められた判断 | 依頼の種類ごとの番号を 1 つの番号にする | 番号は「前の依頼と違うか」を比べるためだけに使われ、種類をまたいで比べる所も、1 つずつ増えることに頼る所も無い。大小を比べるのはテスト 1 か所(`FileBrowserOperationsTests` 1506 行)で、1 つの番号でも増える向きは同じ。右ペインの一覧の番号(`loadedFolderListing`)は依頼ではないので別のまま(`FileBrowserPaneRequests`・ツリー・ペイン・テストの読み手を全部見た) |
| 根拠を求められた判断 | 書き出しと読み込みの前後の計測をしない | 読み書きの回数も、メインで走る部分も変えない。移すのは関数の置き場所とストアの渡し方だけ |

## 引き継ぎ

- コミットは 2 つに分ける: 先に移すだけの変更(`ClickZoneArea`・`RarPageSizes`・`CollectionFolderSync`・`CollectionDeletionRecords`・保存データの種類ごとのファイル)、次に中身を変える変更。段は分けない。
- `ViewerExport` を `ViewerView` に `@StateObject` で持たせる。閉包は今までどおり `ViewerActionRelay` を通す(`.claude/rules/windows-menus-appearance.md`)。
- `PageSizeTable`・`PDFDocumentCache` は値の型にし、`PageLoader` の外へ渡さない(`.claude/rules/book-loading-and-pages.md`)。
- コードと同じ回に直す文書: docs/08 の 211 行(ファイルの場所)、docs/09 の 28 行(`ViewerView.swift` の行数)、docs/14 の 1607 行(`FileBrowserBookSheet.Export.make`・`homeBookExportSheet`)、`.claude/rules/persistence-and-saved-data.md` の 7 行(パス)、台帳の表にある移した関数の場所。
- 消す名前を挙げているコメント(`FileBrowserBookSheet`・`OpenBookExportRequest`・`PageAreaFrameAccessor`・`WindowYPositionAccessor`・`PanelScreenFrameAccessor`)を同じ回に直す(要求 Q30)。
