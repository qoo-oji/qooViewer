# 段 3: 保存データの書き手

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | ブックマークの行を足す・直す・消すのは `BookmarkStore` だけにする。ビューアが直接書いている 3 か所(差し替わった本の後始末・目次の取り込み・ページへの追加)と、ビューアが呼ぶ番号の振り直しを、ストアの口へ移す |
| 2 | 読書位置の行を足す・直す・消す口を 1 つの型 `ReadingStates` にまとめる。今はビューア・保存データの読み込み・古い本の整理(`LibraryDataPruner`)がそれぞれ直接書く |
| 3 | 変更の知らせは、行を書いた口だけが出す。ビューアが代わりに出しているブックマークの知らせ 5 か所・読書位置の知らせ 1 か所・レイアウトの「操作したページ」の知らせ 2 か所(ビューア・編集ウインドウ)を、持ち主のストアへ移す |
| 4 | 知らせの中身を文字列の鍵ではなく 1 つの型 `SavedDataChange` にする。対象はブックマーク・レイアウト・メタデータ・コレクション・読書位置の表示の向きの 5 つの知らせ |
| 5 | 「同じページのブックマークか」の決まりを 1 つにする。ストアへの追加・読み込み・取り消しの書き戻しで 3 通りある |
| 6 | 変えない: 保存の回数とスレッド・記録しない本では書かないこと(`Recording`)・開く途中で出す知らせは次の回に出すこと・並びの違う 2 つのビューアが番号を書き合わないこと・差し替わった本で残すもの(読み方向・今もあるページのブックマーク)・開いている本の読書位置を整理で消さないこと |
| 7 | 段は 1 つ。量の見込みはアプリのコードで 20 ファイル前後 |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | 目次(EPUB の目次・PDF のしおり・ComicInfo)に同じページを指す見出しが 2 つ以上あると、ふつうのウインドウでは見出しの数だけブックマークが付く。シークレットウインドウでは最初の 1 つだけ付く | どちらも最初の 1 つだけ付く(手で足すときの「同じページには 2 つ付けない」と同じ)。同じページを指す 2 つ目からの見出しは取り込まれない。すでに取り込んだものは変えない | 画面・保存データ(ブックマーク) | 本を初めて開いたときのブックマークの一覧(サイドパネル・メニュー・ブックマーク・レイアウトの編集) | MANUAL.md 739、docs/07-page-order-layout-bookmarks.md 35・300 |
| 2 | 保存データの読み込み(マージ)で、除外したページなどに付いたブックマークの古い番号が、読み込むブックマークのページ番号と重なると、別のページなのに「もうある」とみなして読み込まない。逆に、手元の番号が古いと、同じページなのに 2 つ目を足す | ページそのもので比べ、別のページなら読み込み、同じページなら足さない(読み込んだ件数の表示も変わる) | 画面・保存データ(ブックマーク) | 保存データの読み込み | docs/07-page-order-layout-bookmarks.md 35、docs/08-export-and-import.md 237 |
| 3 | ブックマークをまとめて消して取り消したとき、別のページなのに番号が同じもの(除外したページとその隣など)は、片方しか戻らない。また、消した後に同じ番号の古い形式の行(ページの手がかりが無い 1.36 以前のもの)があっても、重ねて戻す | 別のページなら両方戻る。同じ番号の古い形式の行があるときは戻さない(手で足すときと同じ) | 画面・保存データ(ブックマーク) | 「ブックマークを全削除」などの後の Cmd+Z | MANUAL.md 973、docs/07-page-order-layout-bookmarks.md 35・315 |
| 4 | 目次の見出しがどれも本の中のページに当たらず、ブックマークが 1 件も付かないときも、その本の場所の手がかり(記録)を「ブックマークの持ち主」として書く | 書かない(行の無い本の記録は、今も次の起動で片付く) | 保存データ(場所の記録) | 無し(見えない) | 無し |
| 5 | コードの量: 保存データを書く口がビューア・読み込み・整理に散らばっている | アプリのコードは 120 行減る。型の宣言は 2 つ、関数は 6 つ増える(知らせの中身の型・読書位置の書き手・同じページかの型と、その口) | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| addBookmarks | `BookmarkStore.addBookmarks(_ rows: [BookmarkRow], forBookID: String, anchors: BookRowAnchors?, recording: Recording) -> Int`(同じページのものは足さない。足したら組み直して知らせる) | 既存の口(BookmarkStore.swift 535)を広げる。移す: `ViewerViewModel.importAutoTOCEntries` の行の追加(2453〜2479)。`ItemRecords.register` は `Records.insert(_:anchors:recording:)` が行う |
| addBookmark | `BookmarkStore.addBookmark(bookID:pageIndex:pageKey:name:anchors:recording:) -> Bool`(中身は `addBookmarks` に 1 行を渡すだけ) | 既存の口(BookmarkStore.swift 485)。手がかりの引数を識別子から既存の `BookRowAnchors` へ替える。移す: `ViewerViewModel.addBookmark(atIndex:)` の行の追加(2541〜2543) |
| insert | `struct BookmarkedPages { init(_ rows: [BookmarkRow])、mutating insert(_ row: BookmarkRow) -> Bool }`(両方に鍵があれば鍵、片方でも無ければ番号。同じページがもうあれば入れずに false。集合で持つので件数に比例) | 移す: `BookmarkStore.addBookmark` の中の `isSamePage`(492〜495)の決まり。`addBookmarks` の番号の集合、`restore` の総当たり(同じ id の行があるかは今と同じく別に見る)、シークレットの目次の番号の比べ方(ViewerViewModel.swift 2441〜2442)を置き換える。`ViewerViewModel.addBookmark(atIndex:)` の前置きの番号の比べ(2522)は消し、ストアの答えを返す |
| resolveKeys | `BookmarkStore.resolveKeys(for: [BookmarkRow], currentOrderedKeys: [String], recording: Recording, legacyOrderedKeys: () -> [String]) -> (resolved: [UUID: Int], didChange: Bool)`(戻り値の形は今のまま)(書いたら、次の回に組み直して「番号だけ」の知らせを出す。`legacyOrderedKeys` は鍵の無い行があるときだけ呼ぶ) | 既存の `static resolveKeys`(BookmarkStore.swift 373)をストアの口にする。移す: 呼んだ側が出していた知らせ(ViewerViewModel.swift 591〜601・2108〜2117) |
| renumberBookmarks | `BookmarkStore.renumberBookmarks(forBookID:currentOrderedKeys:recording:legacyOrderedKeys:)`(その本の行で `resolveKeys` を呼ぶだけ) | 既存の口(BookmarkStore.swift 433)。移す: ビューアが開くときの同じ流れ(ViewerViewModel.swift 582〜590) |
| deleteBookmarks | `BookmarkStore.deleteBookmarks(forBookID: String, notOnPages: Set<String>)`(今あるページの鍵を渡す。鍵の無い行も消す。知らせは次の回) | 移す: `ViewerViewModel.init` の差し替わった本の後始末(720〜738)。消すのは既存の `deleteEntries` |
| ReadingStates | `struct ReadingStates { let records: Records }`(`ItemRecords` と同じく、行の窓口の上の薄い値。どこでも作れるのでストアを配らない) | 無し(Services/Persistence/・Services/Identity/・ViewModels/ のストアを調べた。読書位置の持ち主は無い) |
| entry | `ReadingStates.entry(forBookID: String) -> (id: RecordID, row: ReadingStateRow)?` | `Records.rows(ReadingStateRow.self, bookID:).first` を書いている 4 か所(ViewerViewModel.swift 651・LayoutStore.swift 236・ContentView.swift 1565・LibraryImportExportService.swift 933)をまとめる |
| open | `ReadingStates.open(_ row: ReadingStateRow, id: RecordID?, recording: Recording) -> RecordID?`(id があれば指紋だけ直し、無ければ足す。記録しない本は nil) | 移す: ViewerViewModel.swift 768〜780 |
| recordPosition | `ReadingStates.recordPosition(id: RecordID, recording: Recording, displayChanged: Bool, _ change: (inout ReadingStateRow) -> Void)`(向き・見開きが変わったときだけ知らせる) | 移す: `ViewerViewModel.persistState` の書き込みと知らせ(2916〜2931)、`loadCurrentSpread` の最後のページの印(3036〜3041) |
| remove | `ReadingStates.remove(_ id: RecordID)` | 移す: ViewerViewModel.swift 729・`discardReadingState`(4277) |
| restore | `ReadingStates.restore(_ row: ReadingStateRow, overwrites: Bool, recording: Recording) -> Bool`(もうある本は `overwrites` のときだけ書き替える) | 移す: `LibraryImportExportService.applyReadingStates` の書き込み(921〜940) |
| prune | `ReadingStates.prune(keeping maxBooks: Int, excluding: Set<String>)` | 移す: `LibraryDataPruner.pruneIfNeeded`(Services/LibraryDataPruner.swift 31〜41)。`LibraryDataPruner` は消す |
| lastShownDisplaySettings | `ReadingStates.lastShownDisplaySettings(forBookID:) -> (readingDirection: ReadingDirection, displayMode: DisplayMode)?` と知らせの名前 `Notification.Name.lastShownDisplaySettingsDidChange` | 移す: `LayoutStore.lastShownDisplaySettings`(233)・`LayoutStore.lastShownDisplaySettingsDidChange`(246) |
| noteEditedPage | `LayoutStore.noteEditedPage(_ pageKey: String, ofBookID: String)` | 移す: `ViewerViewModel.postLayoutFocusChange`(3936)・`BookLayoutEditorViewModel.postLayoutFocusChange`(920)。同じ中身が 2 つある |
| concerns | `struct SavedDataChange { bookIDs: Set<String>?(nil は全部)、focusPageKey: String?、renumberedOnly: Bool、isCoverResult: Bool }`。`init?(_ notification: Notification)`、`post(_ name: Notification.Name, from: AnyObject?)`、`concerns(_ bookID: String) -> Bool`、`onlyBookID: String?`(ちょうど 1 冊のとき) | 移す: `ViewerViewModel.notificationConcerns`(2063)、`BookRelocationPlan.relocatedBookIDsUserInfoKey`、`BookmarkStore.renumberedOnlyUserInfoKey`、`collectionsDidChangeIsCoverResultKey`、文字列 `"bookID"`・`"focusPageKey"`。形は既存の `BookRelocationNotice`(Services/BookRelocation.swift 166)と同じ。あちらは古い → 新しいの対応を運ぶので 1 つにしない |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A 同じページか | 鍵で比べ、鍵の無い行は番号(ストアの追加。2026-10-04 の監査 BE-1 で番号だけから直した)、番号だけ(読み込み・ビューアの追加・目次)、今ある行とは鍵、戻した行どうしは番号(取り消し)。数は結果が変わる操作(番号だけなら、ビューア・一覧・一括リネームからの追加が、別のページの古い番号と重なって足せなくなる) | 鍵で比べ、鍵の無い行は番号・番号だけ | 2・3 | 鍵で比べ、鍵の無い行は番号 | 2・3 |
| B 目次の同じページの見出し | すべて付ける(ふつうのウインドウ)、最初だけ(シークレット・保存データの読み込み・取り消し)。数は結果が変わる操作 | 最初だけ・すべて付ける | 1・3 | 最初だけ | 1 |
| C 番号を振り直した知らせ | 「番号だけ」の印を付ける(ビューアの 2 か所)、付けない(編集ウインドウ・読み込み)。印を付けないと、並びの違う 2 つのビューアが書き合って止まらない(ViewerViewModel.swift 1052〜1055) | 印を付ける・付けない | 0・1 | 印を付ける | 無し |
| D 1 件も付かない目次の記録 | 書く(目次の取り込み)、書かない(読み込み・追加) | 書かない・書く | 1・2 | 書かない | 4 |
| E 操作したページの知らせ | 同じ関数が 2 つ(ビューア・編集ウインドウ) | LayoutStore の 1 つ・今のまま 2 つ | 0・0 | LayoutStore の 1 つ | 無し |
| F 知らせの中身 | 文字列の鍵 5 種類を送る側・受ける側がそれぞれ書く | 1 つの型・文字列の鍵を定数にまとめる | 0・0 | 1 つの型 | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/SavedDataChange.swift | (ファイルの先頭) | 新しい型 |
| qooViewer/Services/SavedDataChange.swift | bookIDs | 移す: 文字列の鍵 `"bookID"` と `BookRelocationPlan.relocatedBookIDsUserInfoKey` |
| qooViewer/Services/SavedDataChange.swift | focusPageKey | 移す: 文字列の鍵 `"focusPageKey"` |
| qooViewer/Services/SavedDataChange.swift | renumberedOnly | 移す: `BookmarkStore.renumberedOnlyUserInfoKey` |
| qooViewer/Services/SavedDataChange.swift | isCoverResult | 移す: `collectionsDidChangeIsCoverResultKey` |
| qooViewer/Services/SavedDataChange.swift | userInfoKey | 形は `BookRelocationNotice.userInfoKey` |
| qooViewer/Services/SavedDataChange.swift | init | 形は `BookRelocationNotice.init?(_:)` |
| qooViewer/Services/SavedDataChange.swift | onlyBookID | 移す: 受け手の `userInfo?["bookID"] as? String` |
| qooViewer/Services/SavedDataChange.swift | concerns | 移す: `ViewerViewModel.notificationConcerns` |
| qooViewer/Services/SavedDataChange.swift | post | 移す: 各所の `NotificationCenter.default.post` |
| qooViewer/ViewModels/ReadingStates.swift | (ファイルの先頭) | 新しい型 |
| qooViewer/ViewModels/ReadingStates.swift | records | 使う: `Records` |
| qooViewer/ViewModels/ReadingStates.swift | entry | 表 3 の entry |
| qooViewer/ViewModels/ReadingStates.swift | open | 表 3 の open |
| qooViewer/ViewModels/ReadingStates.swift | recordPosition | 表 3 の recordPosition |
| qooViewer/ViewModels/ReadingStates.swift | remove | 表 3 の remove |
| qooViewer/ViewModels/ReadingStates.swift | restore | 表 3 の restore |
| qooViewer/ViewModels/ReadingStates.swift | prune | 移す: `LibraryDataPruner.pruneIfNeeded` |
| qooViewer/ViewModels/ReadingStates.swift | lastShownDisplaySettings | 移す: `LayoutStore.lastShownDisplaySettings` |
| qooViewer/ViewModels/ReadingStates.swift | lastShownDisplaySettingsDidChange | 移す: `LayoutStore.lastShownDisplaySettingsDidChange` |
| qooViewer/Services/LibraryDataPruner.swift | (ファイルの先頭) | 消す |
| qooViewer/Services/LibraryDataPruner.swift | pruneIfNeeded | 消す(`ReadingStates.prune` へ) |
| qooViewer/ViewModels/BookmarkStore.swift | keys | `BookmarkedPages` の中。移す: `BookmarkStore.addBookmark` の中の閉包 `isSamePage` |
| qooViewer/ViewModels/BookmarkStore.swift | indices | `BookmarkedPages` の中。移す: `BookmarkStore.addBookmark` の中の閉包 `isSamePage` |
| qooViewer/ViewModels/BookmarkStore.swift | indicesWithoutKey | `BookmarkedPages` の中。移す: `BookmarkStore.addBookmark` の中の閉包 `isSamePage` |
| qooViewer/ViewModels/BookmarkStore.swift | insert | `BookmarkedPages` の中。移す: `BookmarkStore.addBookmark` の中の閉包 `isSamePage` |
| qooViewer/ViewModels/BookmarkStore.swift | note | `BookmarkedPages` の中。移す: `BookmarkStore.addBookmark` の中の閉包 `isSamePage` |
| qooViewer/ViewModels/BookmarkStore.swift | postChangeNextTurn | 移す: `ViewerViewModel.init` の 2 か所の次の回の知らせ(594〜601・733〜738) |
| qooViewer/ViewModels/BookmarkStore.swift | deleteAllBookmarks | 変えない(続く `deleteEntries` の行がずれただけで、`deleteBookmarks` は別の所) |
| qooViewer/Services/BookRelocation.swift | relocatedBookIDsUserInfoKey | 消す(`SavedDataChange.bookIDs`) |
| qooViewer/Models/BookCollection.swift | collectionsDidChangeIsCoverResultKey | 消す(`SavedDataChange.isCoverResult`) |
| qooViewer/ViewModels/BookmarkStore.swift | init | 自分の知らせを受ける購読を外す(書くのがストアだけになる) |
| qooViewer/ViewModels/BookmarkStore.swift | changeObserver | 消す |
| qooViewer/ViewModels/BookmarkStore.swift | deinit | 消す(外す購読が無い) |
| qooViewer/ViewModels/BookmarkStore.swift | releaseResources | 消す(外す購読が無い) |
| qooViewer/ViewModels/BookmarkStore.swift | renumberedOnlyUserInfoKey | 消す |
| qooViewer/ViewModels/BookmarkStore.swift | postChange | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/BookmarkStore.swift | reconcileBookIDIfMoved | 読む所の無い鍵 `"oldBookID"` を外す |
| qooViewer/ViewModels/BookmarkStore.swift | applyBookRelocation | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/BookmarkStore.swift | resolveKeys | 表 3 の resolveKeys |
| qooViewer/ViewModels/BookmarkStore.swift | renumberBookmarks | 表 3 の renumberBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | addBookmark | 表 3 の addBookmark |
| qooViewer/ViewModels/BookmarkStore.swift | addBookmarks | 表 3 の addBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | deleteBookmarks | 表 3 の deleteBookmarks |
| qooViewer/ViewModels/BookmarkStore.swift | deleteEntries | 開く途中から呼ぶときは知らせを次の回に出す |
| qooViewer/ViewModels/BookmarkStore.swift | restore | 使う: `BookmarkedPages` |
| qooViewer/ViewModels/LayoutStore.swift | applyBookRelocation | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/LayoutStore.swift | lastShownDisplaySettings | 消す(`ReadingStates` へ) |
| qooViewer/ViewModels/LayoutStore.swift | lastShownDisplaySettingsDidChange | 消す(`ReadingStates` へ) |
| qooViewer/ViewModels/LayoutStore.swift | migrateCoverSeparation | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/LayoutStore.swift | notifyChanged | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/LayoutStore.swift | noteEditedPage | 表 3 の noteEditedPage |
| qooViewer/ViewModels/BookMetadataStore.swift | upsertAll | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/BookMetadataStore.swift | pruneParsedOnlyRows | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/BookMetadataStore.swift | fillMissingFields | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/BookMetadataStore.swift | applyBookRelocation | 使う: `SavedDataChange.post`(全部が変わった、のまま) |
| qooViewer/ViewModels/BookMetadataStore.swift | notifyChanged | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/CollectionStore.swift | notifyChanged | 使う: `SavedDataChange.post` |
| qooViewer/ViewModels/ViewerViewModel.swift | bookmarkStore | 使う: `BookmarkStore`(今は持っていない。`ContentView` が渡す) |
| qooViewer/ViewModels/ViewerViewModel.swift | persistState | 使う: `ReadingStates.recordPosition` |
| qooViewer/ViewModels/ViewerViewModel.swift | loadCurrentSpread | 使う: `ReadingStates.recordPosition` |
| qooViewer/ViewModels/ViewerViewModel.swift | discardReadingState | 使う: `ReadingStates.remove` |
| qooViewer/ViewModels/ViewerViewModel.swift | notificationConcerns | 消す(`SavedDataChange.concerns`) |
| qooViewer/ViewModels/ViewerViewModel.swift | importAutoTOCEntries | 使う: `BookmarkStore.addBookmarks`。シークレットでは `BookmarkedPages` |
| qooViewer/ViewModels/ViewerViewModel.swift | addBookmark | 使う: `BookmarkStore.addBookmark` |
| qooViewer/ViewModels/ViewerViewModel.swift | postBookmarksDidChange | 消す |
| qooViewer/ViewModels/ViewerViewModel.swift | postLayoutFocusChange | 消す(`LayoutStore.noteEditedPage`) |
| qooViewer/ViewModels/ViewerViewModel.swift | setPageLayout | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/ViewerViewModel.swift | clearPageLayout | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/ViewerViewModel.swift | rotatePage | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys | 変えない(前後の行だけが変わった。読書位置の鍵変換も呼ぶので控えは残す) |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | reloadLastShownReadingDirection | 使う: `ReadingStates.lastShownDisplaySettings` |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | postLayoutFocusChange | 消す(`LayoutStore.noteEditedPage`) |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | applyNewOrder | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | setPageLayout | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | clearPageLayout | 使う: `LayoutStore.noteEditedPage` |
| qooViewer/ViewModels/CoverOverrideController.swift | init | 受け手: 使う `SavedDataChange` |
| qooViewer/Services/CollectionCoverExtractor.swift | init | 受け手: 使う `SavedDataChange`(1 冊の知らせはその本、ほかは今と同じく控えのある本を全部比べる) |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | init | 同上 |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | observeStoreChanges | 受け手: 使う `SavedDataChange` |
| qooViewer/Views/SecretFolderSettingsView.swift | body | 受け手: 使う `SavedDataChange` |
| qooViewer/Views/ContentView.swift | makeViewerModel | `BookmarkStore` を渡す |
| qooViewer/Views/ContentView.swift | resolveLastActiveBookURLIfUnchanged | 使う: `ReadingStates.entry` |
| qooViewer/Views/ContentView.swift | bookOrHome | `ViewerView` へ渡す引数が減る |
| qooViewer/Views/ViewerView.swift | init | 唯一の呼び出し元がいつもビューモデルを渡すので、使われない予備の作り手と引数を消す(残すと `BookmarkStore` も足すことになる) |
| qooViewer/Services/LibraryImportExportService.swift | apply | 使われていない引数(`applyReadingStates` の `bookmarkStore`)を外す |
| qooViewerTests/Support/ViewerHarness.swift | makeViewer | テスト |
| qooViewer/Models/BookLayoutSettings.swift | コメント(12・211 行) | 消す名前 `LibraryDataPruner`・`relocatedBookIDsUserInfoKey` を直す |
| qooViewer/Models/BookMetadata.swift | コメント(16 行) | 消す名前を直す |
| qooViewer/Models/MangaBook.swift | コメント(51 行) | 消す名前を直す |
| qooViewer/ViewModels/AppPreferences.swift | コメント(411・1605 行) | 消す名前を直す |
| qooViewer/ViewModels/KnownBooks.swift | コメント(34 行) | 消す名前を直す |
| qooViewer/ViewModels/BookExportViewModel.swift | (`lastShownDisplaySettings` を呼ぶ所。1104 行) | 使う: `ReadingStates.lastShownDisplaySettings` |
| qooViewerTests/Support/RecordsKeptForTesting.swift | resolveKeys・addBookmark・addBookmarks | テスト(引数の変化はこの包みの中で吸収し、呼ぶテストは変えない) |
| qooViewerTests/Support/InMemoryLibrary.swift | close | テスト |
| qooViewerTests/BookmarkKeyResolutionTests.swift | 呼び方(ストアの口) | テスト |
| qooViewerTests/LibraryDataPrunerTests.swift | 呼び方(`ReadingStates.prune`) | テスト |
| qooViewerTests/RecordsTests.swift | `NotificationLog` の中身の読み方 | テスト |
| qooViewerTests/LayoutStoreTests.swift | 知らせの中身の読み方 | テスト |
| qooViewerTests/CollectionStoreTests.swift | 知らせの中身の読み方 | テスト |
| qooViewerTests/ViewerReleaseTests.swift | 知らせの作り方 | テスト |
| qooViewerTests/BookListRowsTests.swift | 知らせの作り方 | テスト |
| qooViewerTests/BookListsTimingTests.swift | 知らせの作り方 | テスト |
| qooViewerTests/ReadingStateReplacementTests.swift | ビューアの作り方 | テスト |
| qooViewerTests/FeatureTogglePersistenceTests.swift | ビューアの作り方 | テスト |
| qooViewerTests/SavedDataWritersTests.swift | 新しいテスト(表 6) | テスト |
| qooViewerTests/SavedDataWritersTimingTests.swift | 前後の計測(表 6) | テスト |
| qooViewerTests/BookLayoutEditorTests.swift | anEditedPageIsShownInTheViewer | テスト |
| qooViewerTests/SecretFolderTests.swift | 呼び方(`anchors` の引数) | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1・B 目次の同じページの見出し・addBookmarks | aTableOfContentsGivesOneBookmarkPerPage(新規。同じページの見出しが 2 つある本を、ふつうとシークレットで開く) | CI |
| 2・A 同じページか・insert | importingKeepsBookmarksOfDifferentPages(新規。除外したページの古い番号と重なるものは足され、番号だけ古い同じページのものは 2 つにならない) | CI |
| 3・restore | undoingRestoresBookmarksWhoseNumbersCollide(新規。番号が同じ 2 ページのブックマークを全部消して戻す) | CI |
| 4・D 1 件も付かない目次の記録 | aTableOfContentsWithoutPagesRecordsNothing(新規) | CI |
| addBookmark | addingABookmarkTwiceOnTheSamePageDoesNothing(既存。足した直後にビューアの一覧へ出ることも足す) | CI |
| resolveKeys・renumberBookmarks・C 番号を振り直した知らせ | previouslySilentBookmarkWritesNotify(既存) | CI |
| C 番号を振り直した知らせ | viewersWithDifferentOrdersDoNotRewriteEachOther(新規。並びの違う 2 つのビューアで、書き込みが止まる) | CI |
| deleteBookmarks | replacedContentDropsTheStaleRows(既存。編集ウインドウの一覧から消えることも足す) | CI |
| ReadingStates・entry・open・remove | nothingChanged(既存 ReadingStateReplacementTests の全部) | CI |
| recordPosition・lastShownDisplaySettings | anOpenEditorFollowsTheViewersReadingDirection(既存) | CI |
| recordPosition | recordsWhetherTheLastPageWasOnScreen(既存) | CI |
| restore | readingStatePolicies(既存) | CI |
| prune | theOldestBooksAreRemovedDownToTheLimit(既存 LibraryDataPrunerTests の全部) | CI |
| noteEditedPage・E 操作したページの知らせ | anEditedPageIsShownInTheViewer(新規。編集ウインドウで操作したページへ、開いているビューアが移る) | CI |
| concerns・F 知らせの中身 | aChangeReachesOnlyItsBooks(新規。1 冊・付け替えの 2 冊・全部、印の 2 つが届いた先で読める) | CI |
| addBookmarks・restore・resolveKeys・insert | tenThousandBookmarksAreAddedRestoredAndRenumbered(新規。同じ計測を今のコードと直したコードで走らせ、メインの時間を比べる) | CI(時間は手元で測り、コミットメッセージに書く) |
| 5 | aChangeReachesOnlyItsBooks(新しい型の 1 つの働き。量は `make-plan.py --count HEAD`) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | 付け替え・まとめての削除(`Records.rekeyBooks`・`eraseBooks`)は、読書位置だけのための口を `ReadingStates` に作らない | BookRecordRelocator.swift 102・BookSavedDataEraser.swift 242。複数の表へ同じ決まりを当てる窓口の操作で、知らせも出さない。包むと呼び出し元 1 つの関数が 2 つ増える(Q44) |
| 見送り | 読むだけの所(書き出し・スマートライブラリの進み具合・知っている本の一覧)は、行の窓口から直接読むまま | ほかの表も同じ(KnownBooks.swift 36・SmartLibraryCatalog.swift 557)。調査 R10 は書き手と知らせの問題 |
| 見送り | `ViewModels/` のストアの置き場所(調査 R5)。`ReadingStates` もほかのストアと同じ場所に置く | 動かすかは依頼者が決めると調査で分けてある |
| 範囲外 | 付け替えの知らせ `BookRelocationNotice`・フォルダの変化 `FileSystemChangeCenter`・設定の知らせ | すでに型を運ぶか、中身が無い |
| 根拠を求められた判断 | 書き込み・保存の回数と走るスレッドは同じと見込む。まとめての追加・取り消し・開くときの振り直しを 1 万件で前後に測る(表 6。直す前 → 後: 追加 77 → 70 ms、取り消しの書き戻し 844 → 34 ms、番号の振り直し 109 → 35 ms ―― 振り直しの後の一覧の組み直しは次の回に移ったので、この 35 ms には入らない) | 書くのは同じ `Records` の口で、保存は窓口がその回の終わりに 1 回。今の `restore` は 1 件ごとに総当たり、目次の取り込みも 1 件ごとに総当たりで、どちらも件数の 2 乗 |
| 台帳の漏れ | 知らせの送り手・受け手は一覧(touch.tsv)に出ない | 一覧は型の呼び出しから作り、知らせは名前と文字列でつながる。`post(`・`userInfo`・`forName:`・`publisher(for:` を `qooViewer/` と `qooViewerTests/` の全部で引いて表 5 に書いた |
| 根拠を求められた判断 | 再構成の地図は段 3 の見え方の変化を「無い」としたが、表 2 に 3 件ある | 同じページの決まりが 3 通りあることは、段の計画のための調べで分かった。書く口を 1 つにすると決まりも 1 つになり、今の結果をすべて残すには口ごとの例外が要る(表 4 の A・B) |
| 根拠を求められた判断 | `ReadingStates.open`・`restore`・`prune`、`BookmarkStore.deleteBookmarks(forBookID:notOnPages:)` は、呼び出し元が 1 つでも持ち主に置く | 地図の段 3 と R10 の「表ごとに書く口を 1 つ」。Q44 で機能側へ戻すと、書き手がまた散らばる。付け替え・まとめての削除は行の窓口の口が表をまたいで行うので、散らばらない |

## 引き継ぎ

- MANUAL.md の「8. ブックマーク」と CHANGELOG.md の [Unreleased] は、合意した文で直した(2026-12-20)
- 実機(Debug を隠して起動、シークレットウインドウ、合成の本): 開く・ページの移動・閉じるは動く。閉じた後に ViewerViewModel と PageLoader が 1 つずつ残るが、6 回開閉しても増えず、この段の前のビルド(7338ade9)でも同じ数
- 実装と同じ変更で直した文書: docs/01-overview.md 96、docs/02-project-and-build.md 201、docs/03-architecture.md 249〜254(無くなった `bookReadingStatesDidDelete` の行も外す)、docs/06-persistence.md 110〜113・191・354・425〜431、docs/07-page-order-layout-bookmarks.md 30〜40・283・300、docs/08-export-and-import.md 87、docs/13-history-and-known-limitations.md 467、docs/14-library-collections.md 280、`.claude/rules/book-loading-and-pages.md` 81、`.claude/rules/efficiency-rules.md` 23〜24
- `scripts/ledger/tables/record-owners.tsv` の `importAutoTOCEntries` の行は、書く口がストアへ移るので直す
