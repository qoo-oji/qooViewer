# 食い違いのある重複の共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 洗い出しの表 1(.claude/plans/duplicate-implementations-audit-2026-12-18.md の A1〜A14)の各組を 1 つの実装へ置き換え、元の実装を消す |
| 2 | 揃える向きは、理由(コメント・監査の記録)が書かれた側。向きと残る差は表 4 |
| 3 | 見える振る舞いの差は表 2 の行だけ。ほかは変えない |
| 4 | 口は操作の種類で 1 つずつ(呼び出し元の機能ごとの口を作らない)。口は表 3 |
| 5 | ページを読む経路(PageLoader の書庫のエントリ)を遅くしない。前後を同じテストで測る |
| 6 | 範囲は A1〜A14 だけ。洗い出しの表 2〜4(今は同じ答えの写し)は含めない |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 2-1 | PDF の書き出しの XMP は、題・著者・ジャンル・シリーズに制御文字があるとそのまま書く(XML として不正になる) | XML に書けない制御文字を落とす(ComicInfo.xml・EPUB と同じ) | ファイル(書き出した PDF) | PDF として書き出す | docs/08-export-and-import.md:167 |
| 2-2 | サイドパネルのフォルダ一覧で、記号リンク・エイリアスと同じ拡張子の実体が並ぶと、先に出た方の種類が両方に付く(種類で並べたときの順だけに出る) | リンクと実体の種類を分けて引く(ファイルブラウザと同じ) | 画面 | サイドパネルのフォルダ一覧の並べ替え「種類」 | 無し(docs/15 の「種類」の段に 1 行足す) |
| 2-3 | 「新規ウインドウで開く…」(焦点の無い ⌘O)と、ファイルブラウザの ⌥ を押している間の「本として新しいタブ・ウインドウで開く」で開けないとき、トーストが “名前” の括り。ファイルブラウザで窓が閉じた後なら鳴らすだけ | トーストは「名前」の括り(履歴と同じ)。知らせる窓が無ければアラート(履歴・⌘O と同じ) | 画面 | トースト・アラート | docs/09-ui-and-windows.md:810 の近くの「括り」の段(行は実装時に確かめる) |
| 2-4 | 名前・追加日時・更新日時で並べると、同じ名前・同じ日時の項目の順が描き直しで入れ替わりうる(コレクション・コレクションの本・ブックマークの編集ウインドウの 2 つの一覧・ビューアのブックマーク一覧) | 日時が同じなら名前、名前が同じなら識別子で決める(本のタイトル・作成日・変更日の並べ方と同じ考え方) | 画面 | ホームのコレクション一覧と本の一覧、ブックマーク・レイアウトの編集ウインドウ、サイドパネルのブックマーク一覧(`BookmarkStore.bookmarks(forBookID:)`) | docs/14-library-collections.md:137 |
| 2-5 | サイドパネル(フォルダ・本の中身・履歴)、ブックマークの編集、履歴の削除、保存データの削除、表紙の書き出し・読み込み、メタデータの編集の検索欄は、打った文字列全体の部分一致(全角半角を区別、空白も文字)。名前とパスなど 2 つの欄を見る所は、どちらかの欄が文字列全体を含めば当たる | 空白で区切った語をすべて含むもの(AND)、大文字小文字・全角半角を区別しない、NFC へ揃える(ホーム・ファイルブラウザ・スマートライブラリと同じ)。2 つの欄を見る所は、語ごとにどちらかの欄が含めば当たる(欄をまたいで当たる。ホームの本の検索が名前とメタデータをまたいで当たるのと同じ) | 画面 | 左の 9 か所の検索欄 | MANUAL.md:875、docs/14-library-collections.md:153 |
| 2-6 | サイドパネル・ファイルブラウザ・コレクションの自動登録フォルダ・自動リネームの「アクセスを許可…」は、起動直後に許可の解決が済んでいなくても必ずパネルを出す | 覆う許可が解決中なら済むのを待ち、覆われたらパネルを出さず、許可した後と同じこと(一覧の読み直し・自動リネームの確かめ直し)をする(本の「同じフォルダ」と同じ) | 画面 | 4 か所の「アクセスを許可…」ボタン | docs/10-sandbox-and-security.md:26 |
| 2-7 | 自動リネームは、開いているフォルダの本の中の項目(ページの画像)の名前を変える | 変えない(開いている本そのもの・それを含む項目と同じく「使用中」として飛ばす。元の名前に戻す・ファイルブラウザと同じ規則) | ファイル(利用者のファイル) | 自動リネームの実行と確認の一覧 | 無し(docs の自動リネームの段に 1 行足す) |
| 2-8 | 書庫の中のエントリを、申告の大きさだけ比べてから全部読む所(PageLoader の rawData・rawPDFFileData・寸法の下調べ)と、全部読んでから大きさを比べる所(BookLoader の書庫の中の PDF)がある。申告を小さく偽ったエントリはメモリを使い切るまで伸長しうる | 伸長しながら数え、上限を超えたら読まない(サムネイル・表紙の読み込みと同じ)。そのページは「表示できません」、書き出しではそのページを読めないものとして扱う(今の読めないページと同じ) | 画面・ファイル(細工された書庫だけ) | ビューア、寸法の下調べ、書庫の中の PDF を開く、CBZ・EPUB・PDF・1 ページの書き出し | docs/13-history-and-known-limitations.md:84 の近く(行は実装時に確かめる) |
| 2-9 | 開いている本の書き出しのシートは、フォルダの本「作品名 vol.3」を「作品名 vol」と出す。本の名前の規則が 3 通り(本の拡張子だけ外す・フォルダはそのまま/ファイルは外す・いつも外す) | 1 通り: 本(書庫・PDF・EPUB)と画像の拡張子だけを外す。シートは「作品名 vol.3」。名前が本・画像の拡張子で終わるフォルダの本(「x.cbz」という名前のフォルダ)だけ、コレクションの本の題・ビューアの題が拡張子を外したものになる。画像 1 枚の本はメタデータの読みに渡す名前からも拡張子が外れる(題はもとから外れている) | 画面・保存データ(コレクションの本の題。そのようなフォルダの本だけ) | 開いている本の書き出しのシート、ファイルブラウザ・ホームから書き出すシート(CrossFeatureActions)、ビューアの題、コレクションの本の題 | MANUAL.md:1713 |
| 2-10 | メタデータの編集の「Finder で表示」は、フォルダの本 1 冊でも親フォルダで選ぶ | フォルダの本 1 冊ならそのフォルダを開く(ホーム・サイドパネル・スマートライブラリと同じ)。2 冊以上は今どおり親で選ぶ。見つからない本だけのときに残っている近いフォルダを開くのは今どおり | 画面(Finder) | メタデータの編集の右クリック | docs/07-page-order-layout-bookmarks.md:352 |
| 2-11 | ページ情報・ホームのインスペクタ・ファイルブラウザの大きさの列と進捗・操作と展開のエラー文の大きさは `ByteCountFormatter`(OS の言語。「2 KB」「999 bytes」「Zero KB」) | 表示言語の `.byteCount` 書式(環境設定のキャッシュ・リソースモニタと同じ)。実測(手元の swift): 「2 kB」「1 kB」(999 バイト)、日本語では「0 kB」「1バイト」、フランス語では「2,5 Mo」 | 画面 | 左の 6 か所 | 無し |
| 2-12 | CBZ の書き出しは heif・jxl を deflate で入れる。ファイルブラウザの圧縮は jp2 を deflate で入れる | どちらも同じ一覧(和集合)で格納にする | ファイル(書き出した CBZ・圧縮した zip の大きさが数 % 変わりうる) | CBZ として書き出す・圧縮 | 無し |
| 2-14 | コードの量: アプリのコード(コメントを除く)は main と比べて行 +413 −529(差 −116)、型の宣言 +2(`OpenFailureNotice`・`ItemSortKeys`。ほかに `FinderReveal.Plan`)、func +10(表 3 の新しい口と、それを組む小さな関数: `checkDeclaredSize`・`compresses`・`carryOut`・`isAllowedInXML`・`looksLikeFolderBook` など) | 同じ(2026-12-18 に合意) | 無し | 無し | 無し |
| 2-13 | コレクションの表紙・タイルの縮小した読み込みは、元の画素数の上限を見ず、ImageIO のキャッシュに載せる | 上限を見て、キャッシュに載せない(ページの読み込みと同じ)。絵は同じ(アプリが書いた 768px の絵) | 作り直せるデータ(メモリ) | 無し(見た目は変わらない) | 無し |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| escapedForXML | `nonisolated extension String { func escapedForXML() -> String }`(Services/XMLText.swift) |
| typeDescription | `FileBrowserListing.typeDescription(for: URL, isDirectory: Bool, isPackage: Bool, isLink: Bool, cache: inout [String: String], access: borrowing FileAccess) -> String?`(private を外す) |
| show | `enum OpenFailureNotice { static func show(_ message: String, locale: Locale, toast: ((String) -> Void)?) async }` |
| sortedItems | `extension ItemSortOption { func sortedItems<T>(_ items: [T], keys: (T) -> ItemSortKeys, bookTitle: ((T) -> String)? = nil, fileDates: ((T) -> BookFileDates?)? = nil) -> [T] }`、`struct ItemSortKeys { name, added, updated, id }`(本のタイトル・ファイルの日時はコレクションの本だけが渡す) |
| matchesAny | `LibrarySearchQuery.matchesAny(normalized fields: [String]) -> Bool`(語ごとに、どれかの文字列が含めばよい。文字列は一覧を組んだときに 1 度だけ `normalized` で畳んでおく ―― FileBrowserListing.swift:255 の理由。ただし描くたびに行を組み直す一覧(ブックマークの編集)と、件数に上限のある一覧(履歴 200 件・表紙の zip 5000 件)は呼ぶときに畳む) |
| requestAccess | `FolderAccessStore.requestAccess(toFolder: URL?, message: String, locale: Locale, window: NSWindow?) async -> Bool` |
| data | `ArchiveReading.data(at: String, limit: Int64) throws -> Data`(各 reader が今の `data(at:)` の読みの中で数える。`data(at:)` は `limit: .max`) |
| displayName | `BookFileName.displayName(forBookID: String) -> String`(本と画像の拡張子だけを外す。`CollectionStore.itemTitle`・`BookRelocation.derivedTitle`・`MetadataRulesStore.baseName`・BookLoader の題はこれを呼ぶ) |
| reveal | `FinderReveal.reveal(_ urls: [URL], isDirectory: Bool? = nil)`(1 つなら今の規則、2 つ以上は親で選ぶ。メタデータの編集は種別を名前から渡す ―― スコープの無い URL を stat しない)。決め方は `FinderReveal.plan(for urls: [URL], isDirectory: Bool?) -> Plan`(`.open` / `.select([URL])`。テストの口) |
| byteCountText | `nonisolated extension Int64 { func byteCountText(locale: Locale, style: ByteCountFormatStyle.Style = .file) -> String }` |
| compressionMethod | `ZipWriter.compressionMethod(for entryPath: String) -> CompressionMethod`(`ZipCompressor` から移す) |
| compresses | `ZipWriter.compresses(_ entryPath: String) -> Bool`(同じ決め方の Bool。書庫の外の `CbzExporter` は ZIPFoundation の型を見ない ―― check-api-bans Q42) |
| decode | `ImageDecoder.decode(source: CGImageSource, maxPixelSize: CGFloat) -> CGImage?` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 4-A1 | XML のエスケープ: 制御文字を落とす(ComicInfo・EPUB)/ 5 文字だけ(XMP) | 落とす・落とさない | 1・1 | 落とす | 2-1 |
| 4-A2 | 種類の控え: リンク・パッケージ・フォルダで鍵を分ける(ファイルブラウザ)/ フォルダかどうかだけ(サイドパネル) | 分ける・分けない | 1・1 | 分ける | 2-2 |
| 4-A3 | 開けない知らせ: 「」へ直す(履歴)/ そのまま(⌘O の新規ウインドウ・ファイルブラウザ)。窓が無ければアラート(履歴・⌘O)/ 鳴らす(ファイルブラウザ) | 直してアラート・直さず鳴らす | 1・1 | 直してアラート | 2-3 |
| 4-A4 | 並べ替え: 決め手を最後まで持つ(本のタイトル・作成日・変更日)/ 持たない(残り 5 か所) | 持つ・持たない | 1・1 | 持つ | 2-4 |
| 4-A5 | 検索の照合: LibrarySearchQuery(5 画面)/ 部分一致(9 か所) | LibrarySearchQuery・部分一致 | 1・1 | LibrarySearchQuery | 2-5 |
| 4-A6 | 許可のパネル: 解決を待ち、覆うかを確かめる(AppState)/ 選んだものを足すだけ(5 か所) | 待つ・待たない | 1・1 | 待つ | 2-6 |
| 4-A7 | 開いている本との照合: FileItems.overlaps(戻す・ファイルブラウザ)/ 含む向きだけ(走査) | overlaps・含む向きだけ | 1・1 | overlaps | 2-7 |
| 4-A8 | エントリの上限: 伸長しながら数える(サムネイル・表紙の読み込み)/ 申告だけ比べて全部読む(PageLoader の 3 か所)/ 全部読んでから比べる(書庫の中の PDF) | 数える・申告だけ・読んでから | 1・1・1 | 数える | 2-8 |
| 4-A10 | 本の名前: 本の拡張子だけ外す(BookFileName・メタデータ)/ フォルダはそのまま・ファイルは外す(BookLoader・コレクション・追従)/ いつも外す(書き出しのシート) | 本と画像の拡張子だけ外す 1 つ・本の拡張子だけ外す 1 つ・フォルダかで分ける 1 つ | 1・2・2 | 本と画像の拡張子だけ外す 1 つ | 2-9 |
| 4-A11 | Finder で表示: フォルダは開く・ファイルは選ぶ(FinderReveal)/ いつも親で選ぶ(メタデータの編集・スマートライブラリの 2 冊以上) | FinderReveal・いつも親で選ぶ | 1・1 | FinderReveal | 2-10 |
| 4-A12 | バイト数: 表示言語の .byteCount(キャッシュ・リソースモニタ)/ OS の言語の ByteCountFormatter(6 か所) | 表示言語の .byteCount・ByteCountFormatter | 1・1 | 表示言語の .byteCount | 2-11 |
| 4-A13 | 格納の拡張子: CBZ の一覧 / 圧縮の一覧 | 和集合・CBZ の一覧・圧縮の一覧 | 1・1・1 | 和集合 | 2-12 |
| 4-A14 | 縮小の読み込み: ImageDecoder(上限・キャッシュなし)/ 素の ImageIO(表紙・タイル) | ImageDecoder・素の ImageIO | 1・1 | ImageDecoder | 2-13 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/XMLText.swift | escapedForXML |
| qooViewer/Services/ComicInfoXML.swift | escape |
| qooViewer/Services/EpubExporter.swift | xmlEscape |
| qooViewer/Services/PDFXMPMetadata.swift | escape |
| qooViewer/Services/DirectoryBrowser.swift | typeDescription |
| qooViewer/Services/DirectoryBrowser.swift | makeEntry |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | typeDescription |
| qooViewer/Services/OpenFailureNotice.swift | show |
| qooViewer/ViewModels/RecentFilesStore.swift | resolveForOpening |
| qooViewer/App/QooViewerApp.swift | openPickedURLInNewWindow |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | openAsBook |
| qooViewer/Models/ItemSortOption.swift | sortedItems |
| qooViewer/ViewModels/CollectionStore.swift | sorted |
| qooViewer/ViewModels/CollectionStore.swift | sortedByFileDate |
| qooViewer/ViewModels/CollectionStore.swift | sortedByTitle |
| qooViewer/ViewModels/BookmarkStore.swift | sortedGroups |
| qooViewer/ViewModels/BookmarkStore.swift | bookmarks |
| qooViewer/Views/BookmarkListView.swift | filteredSortedRows |
| qooViewer/Services/LibrarySearchQuery.swift | matchesAny |
| qooViewer/Views/SidePanelView.swift | filteredFolderEntries |
| qooViewer/Views/SidePanelView.swift | filteredEntries |
| qooViewer/Views/HistoryCleanupWindow.swift | shownEntries |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | rebuildRows |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | shownRows |
| qooViewer/ViewModels/ShelfCoverImportViewModel.swift | shownRows |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | matches |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | applyFilters |
| qooViewer/ViewModels/FolderAccessStore.swift | requestAccess |
| qooViewer/ViewModels/AppState.swift | ensureAccess |
| qooViewer/ViewModels/SidePanelBrowserState.swift | requestFolderAccess |
| qooViewer/Views/AccessPermissionsSettingsView.swift | addFolder |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | grantAccess |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | grantAccess |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | requestAccessToCurrentFolder |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | decideItems |
| qooViewer/Services/Archives/ArchiveReading.swift | data |
| qooViewer/Services/Archives/ZipArchiveReader.swift | data |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | data |
| qooViewer/Services/Archives/RarArchiveReader.swift | data |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | data |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | data |
| qooViewer/Services/BookLoader.swift | pdfDocument |
| qooViewer/Services/PageLoader.swift | rawPDFFileData |
| qooViewer/Services/PageLoader.swift | rawData |
| qooViewer/Services/PageLoader.swift | fileScanPage |
| qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift | boundedEntryData |
| qooViewer/Services/ShelfCoverArchive.swift | boundedData |
| qooViewer/Models/BookFileName.swift | displayName |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | baseName |
| qooViewer/Views/Export/OpenBookExportSheet.swift | displayName |
| qooViewer/ViewModels/CollectionStore.swift | itemTitle |
| qooViewer/Services/BookRelocation.swift | derivedTitle |
| qooViewer/Services/BookLoader.swift | restoredFromStructureCache |
| qooViewer/Services/BookLoader.swift | loadArchive |
| qooViewer/Services/BookLoader.swift | loadPDF |
| qooViewer/Services/BookLoader.swift | loadEpub |
| qooViewer/Services/BookLoader.swift | loadImageFilesSync |
| qooViewer/Services/BookLoader.swift | loadSingleImage |
| qooViewer/Services/FinderReveal.swift | reveal |
| qooViewer/Services/FinderReveal.swift | plan |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | showInFinder |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | showInFinder |
| qooViewer/Models/ByteCountText.swift | byteCountText |
| qooViewer/Views/PageInfoPanelView.swift | body |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | size |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | sizeFormatter |
| qooViewer/Views/FileBrowser/FileBrowserOperationViews.swift | detail |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | errorDescription |
| qooViewer/Services/Archives/ArchiveExtractor.swift | errorDescription |
| qooViewer/Views/CacheSettingsView.swift | sizeDescription |
| qooViewer/Views/CacheSettingsView.swift | usedBytesDescription |
| qooViewer/Views/ResourceMonitorView.swift | memoryText |
| qooViewer/Views/ResourceMonitorView.swift | fileSizeText |
| qooViewer/Services/Archives/ZipWriter.swift | compressionMethod |
| qooViewer/Services/Archives/ZipCompressor.swift | compressionMethod |
| qooViewer/Services/CbzExporter.swift | shouldCompress |
| qooViewer/Services/ImageDecoder.swift | decode |
| qooViewer/Services/CollectionCoverStore.swift | image |
| qooViewer/Services/CollectionTileImageStore.swift | decode |
| qooViewer/Models/CollectionItem.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/CollectionRows.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/RecordRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/Records.swift | (ファイルの先頭) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift | (ファイルの先頭) |
| qooViewerTests/BookListRowsTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/BookMetadataStoreTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/CollectionStageSevenTimingTests.swift | reconcileBookIDIfMoved の isDirectory 引数を外す |
| qooViewerTests/DirectoryBrowserTests.swift | Entry の searchKey を渡す |
| qooViewerTests/DivergentDuplicatesTests.swift | 表 6 のテスト(新) |
| qooViewerTests/ExternalMoveTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift | entryLimitIsCountedWhileInflating が data(at:limit:) を呼ぶ(期待値は同じ) |
| qooViewerTests/LayoutStoreTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/MetadataWorkspaceTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/PageRotationTests.swift | BookRelocationPlan の directoryBookIDs 引数を外す |
| qooViewerTests/RecordsTests.swift | rekeyBooksRelocatesDerivedTitles の directoryBookIDs 引数を外す(期待値は同じ) |
| qooViewerTests/Support/ItemRecordsTesting.swift | reconcileBookIDIfMoved の isDirectory 引数を外す |
| qooViewer/Models/ItemSortOption.swift | (ファイルの先頭) |
| qooViewer/Models/ItemSortOption.swift | added |
| qooViewer/Models/ItemSortOption.swift | byDate |
| qooViewer/Models/ItemSortOption.swift | byName |
| qooViewer/Models/ItemSortOption.swift | id |
| qooViewer/Models/ItemSortOption.swift | lastResort |
| qooViewer/Models/ItemSortOption.swift | name |
| qooViewer/Models/ItemSortOption.swift | systemImage |
| qooViewer/Models/ItemSortOption.swift | updated |
| qooViewer/Services/Archives/ArchiveReading.swift | checkDeclaredSize |
| qooViewer/Services/Archives/ZipCompressor.swift | add |
| qooViewer/Services/Archives/ZipCompressor.swift | storedExtensions |
| qooViewer/Services/Archives/ZipWriter.swift | compresses |
| qooViewer/Services/Archives/ZipWriter.swift | storedExtensions |
| qooViewer/Services/BookLoader.swift | loadFolder |
| qooViewer/Services/BookRelocation.swift | directoryBookIDs |
| qooViewer/Services/BookRelocation.swift | make |
| qooViewer/Services/BookRelocation.swift | merging |
| qooViewer/Services/CbzExporter.swift | alreadyCompressedExtensions |
| qooViewer/Services/ComicInfoXML.swift | appendPages |
| qooViewer/Services/ComicInfoXML.swift | appendText |
| qooViewer/Services/ComicInfoXML.swift | isAllowedInXML |
| qooViewer/Services/DirectoryBrowser.swift | (ファイルの先頭) |
| qooViewer/Services/DirectoryBrowser.swift | entryFields |
| qooViewer/Services/EpubExporter.swift | isAllowedInXML |
| qooViewer/Services/EpubExporter.swift | makeNavDocument |
| qooViewer/Services/EpubExporter.swift | makePackageDocument |
| qooViewer/Services/EpubExporter.swift | makePageDocument |
| qooViewer/Services/FinderReveal.swift | carryOut |
| qooViewer/Services/FinderReveal.swift | performReveal |
| qooViewer/Services/PDFXMPMetadata.swift | packet |
| qooViewer/Services/ShelfCoverArchive.swift | read |
| qooViewer/Services/ShelfCoverArchive.swift | readEntries |
| qooViewer/ViewModels/AppState.swift | open |
| qooViewer/ViewModels/CollectionStore.swift | applyBookRelocation |
| qooViewer/ViewModels/CollectionStore.swift | makePendingItem |
| qooViewer/ViewModels/CollectionStore.swift | reconcileBookIDIfMoved |
| qooViewer/ViewModels/CollectionStore.swift | rekeyItems |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | (ファイルの先頭) |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | applyExistence |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | reload |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | (ファイルの先頭) |
| qooViewer/Views/CacheSettingsView.swift | pageListBytesDescription |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | dismantleNSView |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | tableView |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | update |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | init |
| qooViewer/Views/PageInfoPanelView.swift | thumbnail |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | make |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | body |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | sizeText |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | subtitle |
| qooViewer/Services/Persistence/CollectionRows.swift | relocateTitle |
| qooViewer/Services/Persistence/RecordRow.swift | relocateTitle |
| qooViewer/Services/Persistence/Records.swift | rekey |
| qooViewer/Services/Persistence/Records.swift | rekeyBooks |
| qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift | allowsEditing |
| qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift | body |
| qooViewer/Models/BookFileName.swift | looksLikeFolderBook |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2-1・4-A1・escapedForXML | xmlEscapeDropsControlCharacters(3 つの書き手が同じ答え。XMP を XMLDocument で読み直せる) | CI |
| 2-2・4-A2・typeDescription | sidePanelKindSeparatesLinks(リンク「a.cbz」の後の「b.cbz」の種類) | CI |
| 2-3・4-A3・show | openFailureNoticeQuotesToast(日本語で「」、英語はそのまま、toast が nil ならアラートの答えを SheetScripting で受ける) | CI |
| 2-4・4-A4・sortedItems | sortTieBreaksAreStable(同じ名前・同じ日時を入力の順を変えて並べても同じ順) | CI |
| 2-5・4-A5・matchesAny | searchMatchesAnyOfFields(AND・全角半角・NFD の名前。2 つの欄にまたがる語) | CI |
| 4-A5 | searchFilterTimingBeforeAfter(1 万行の一覧で 1 打鍵ぶんの絞り込みのメインの時間。前後を同じテストで測り、添付と標準出力へ。合否にしない) | CI(数は手元で前後を測ってコミットメッセージへ) |
| 2-6・4-A6・requestAccess | requestAccessSkipsPanelWhenCovered(覆う許可があればパネルを出さず true。無ければ SheetScripting の答えを足す) | CI |
| 2-7・4-A7 | scanSkipsItemsInsideOpenBook(開いているフォルダの本の中の画像を候補にしない) | CI |
| 2-8・4-A8・data | boundedDataStopsAtLimit(申告を偽った zip・rar で、上限で止まり読まない。7z は申告より多く返らない。上限以下は今と同じバイト列) | CI |
| 2-8 | pageLoaderRefusesUnderdeclaredEntry(書庫の中の PDF は上限つきの口で上限 `maxInMemoryPDFBytes` を渡し、断られたら開かない。申告を偽った本のページは上限以下なら今どおり読める。512MB を超える伸長は CI で確保しないので、上限での止まり方は boundedDataStopsAtLimit) | CI |
| 4-A8 | pageReadTimingBeforeAfter(1 万回のエントリの読み。前後を同じテストで測り、時間は添付と標準出力へ。合否にしない) | CI(数は手元で前後を測ってコミットメッセージへ) |
| 2-9・4-A10・displayName | bookFileNameRules(フォルダ「x vol.3」・書庫・画像の本・「x.cbz」という名前のフォルダで、displayName とコレクションの題と書き出しのシートの名前) | CI |
| 2-9・4-A10 | collectionTitlesFollowBookFileName(フォルダ「Sample vol.3」「folder.cbz」と書庫の本で、コレクションの本の題) | CI |
| 2-10・4-A11・reveal | revealPlanForBooks(plan: 1 つのフォルダ → 開く、1 つのファイル → 選ぶ、2 つ以上 → 親で選ぶ。メタデータの編集の見つからない本の分かれ道は今のまま) | CI |
| 2-11・4-A12・byteCountText | byteCountTextFollowsLocale(ja・fr・en で表示言語の書式。0・999・1536 バイトの書き方を固定する) | CI |
| 2-12・4-A13・compressionMethod・compresses | cbzStoresSameExtensionsAsCompressor(heif・jxl・jp2 が格納で書かれる) | CI |
| 2-13・4-A14・decode | decodeSourceRejectsHugePixelCount(寸法の大きいヘッダーの絵を読まない。768px の絵は今と同じ寸法) | CI |
| 2-14 | searchFilterTimingBeforeAfter(量は --count で数える。増えた口が使われていることは表 6 の各テスト) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | 洗い出しの表 2〜4(B1〜B34・C1・D1。今は同じ答えの写し) | 依頼は「食い違いが起きているもの」を最優先 |
| 範囲外 | ファイルブラウザの「Finder で表示」は今どおり親で選ぶ(FinderReveal へ寄せない) | 扱うのは本ではなくファイル・フォルダの項目で、Finder の「囲んでいるフォルダで表示」と同じ選び方がこの画面の決まり(docs/15「右クリック」) |
| 根拠を求められた判断 | 実機は 2-5 のサイドパネルの 2 つの検索欄だけ確かめた(2026-12-18、使い捨てボリューム・シークレットの窓。「ＱＤＤ　ＶＯＬ」で 4 行 → 2 行、「ＰＡＧＥ　０２」で 3 行 → 1 行。main の決まりでは全角の語は 0 行) | 2-2 は画面が `DirectoryBrowser.listingAsync` の結果を出すだけで、その関数を sidePanelKindSeparatesLinks が通す。2-6 は Debug の保存データの許可が使い捨てボリュームを覆い、ボタンが出ない。2-9 のシートは保存先のパネル(ファイル選択ダイアログ)と書き出しの書き込みが要る。2-10 はメタデータの編集が記録のある本しか並べず、記録を書かない限り合成の本を出せない。いずれも決め方は表 6 のテストが確かめる |
| 根拠を求められた判断 | 2-5・2-9 の MANUAL.md の行は直していない | CLAUDE.md: MANUAL.md は明示の指示があるときだけ直す。docs/ は直した |
| 根拠を求められた判断 | StackNest の本の題の予備(BookLoader.swift:192 の `url.deletingPathExtension()`)は本の名前の決まりへ寄せない | 外しているのは参照ファイルの拡張子で、`BookFileName.displayName` は知らない(寄せると題に拡張子が付く)。本の名前の写しではない |
| 根拠を求められた判断 | 申告を偽った rar の自動のテストは無い(正直な見本で上限の前後だけ) | rar の見出しは CRC で守られていて、申告の大きさだけを書き換えた見本を作れない。数え方は zip と同じ形(RarArchiveReader の読みの中で数える) |
| 根拠を求められた判断 | メタデータの編集の「見つからない本は近いフォルダを開く」は自動のテストが無い | 分かれ道のコードは変えていない(表 2 の 2-10)。在るかの確かめは FileSystem の上で利用者のフォルダを辿る |
| 根拠を求められた判断 | 7z の reader の `data(at:limit:)` は申告の比べだけで足りる(伸長しながら数え直さない) | フォークの `readData(entry:)` は取り出す量を索引の大きさ(`entry.uncompressedSize`)で打ち切る(SevenZip.swift の Sources/SevenZip/ArchiveStreaming.swift:110-118)。申告を偽っても申告より多くは返らない |

## 引き継ぎ

- 表 1・2 は 2026-12-18 に合意済み(2-14「コードの量」は実装後に足した行で、2026-12-18 に合意)。A1〜A14 は実装済み、全体のテスト 2705 件が通った
- 残り: MANUAL.md の 2 行(指示があれば)、コミット(指示があれば)
