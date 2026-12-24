# 同じ機能のばらばらな実装の洗い出し(2026-12-18)

依頼: 共通部品になっていないソースコード全体から、同じ機能を 2 か所以上に実装している箇所を洗い出して一覧にする。
A1〜A14 は .claude/plans/divergent-duplicates-2026-12-18.md で直した(bbde8e83)。B1〜B34・C1・D1 を置き換えた共通部品は §5。

## 調べ方と範囲

| 項目 | 内容 |
|---|---|
| 対象 | `qooViewer/` の Swift 466 ファイル・約 16 万行(App・Models・Services・ViewModels・Views) |
| 対象外 | テスト(`qooViewerTests/`)・スクリプト・`.xcstrings`。共通部品(`Services/FileSystem`・`Identity`・`Persistence`・`FileItems`・`Archives`)の**中だけ**で閉じた重複(§4 に部品どうしの重複だけ別に書いた) |
| 手段 1 | 字句の写しの検出(コメントを除いた連続 6 行の一致、識別子を伏せた連続 8・10 行の一致)。道具は scratchpad の `clones.py` |
| 手段 2 | 同じ名前の関数・違う名前の関数で中身が 6 割以上同じものの検出(`samefunc.py`) |
| 手段 3 | コメントの手がかり(「〜と同じ処理/判定/規則/作り」「〜を写した」「必ず揃えること」「片方だけ」) 487 行を全部読んだ |
| 手段 4 | 機能の種類ごとの検索(画像の縮小・PDF の描画・XML の書き出し・キャッシュ・名前の衝突回避・並べ替え・検索・書式・Finder で表示・許可のパネル・ドロップ・トースト・type-select・空き容量・存在の判定・書庫の大きさの上限 など) |
| 確かめ方 | 表に載せたものはすべて両方のコードを読んで確かめた。「食い違い」の欄は読んで分かった事実だけで、実機では確かめていない |
| 残り | 手段 1・2 は字句が似ていないと拾えない。手段 4 で種類を挙げなかった機能の、書き方の違う重複は残っている可能性がある(これで全部、とは言えない) |

## 1. 既に食い違っているもの(一方だけ直っている・規則が違う)

| # | 機能 | 実装の場所 | 食い違い(コードから読める事実) |
|---|---|---|---|
| A1 | XML の文字のエスケープ | `Services/ComicInfoXML.swift:136` `escape`、`Services/EpubExporter.swift:589` `xmlEscape`、`Services/PDFXMPMetadata.swift:159` `escape` | 前 2 つは XML で許されない制御文字を落とす(`isAllowedInXML`、2 つとも同じ写し)。PDF の XMP だけは 5 文字の置き換えだけで、制御文字が残る |
| A2 | フォルダ一覧の「種類」 | `Services/DirectoryBrowser.swift:177`(サイドパネル)、`Services/FileBrowser/FileBrowserListing.swift:298`(ファイルブラウザ) | ファイルブラウザは記号リンク・パッケージ・フォルダで控えの鍵を分ける(2026-09-29 のレビューの修正: リンク「a.cbz」の後の「book.cbz」に「エイリアス」が付いた)。サイドパネルは拡張子だけで控えるので、同じ並びで同じことが起きうる |
| A3 | 「本として開けない」知らせのトースト | `ViewModels/RecentFilesStore.swift:377`、`App/QooViewerApp.swift:2185`、`Views/FileBrowser/FileBrowserActions.swift:259` | 履歴は「“…”」の文をトーストへ出す前に「」へ直す(`quotedForToast`、docs/09 の括りの決まり)。新規ウインドウで開く・ファイルブラウザの 2 か所は `ExternalOpenPreparation.prepareForNewWindow` の「“%@” can’t be opened as a book.」をそのままトーストに出す |
| A4 | 並べ替え(`ItemSortOption`)の適用 | `ViewModels/CollectionStore.swift:717`・`:768`、`ViewModels/BookmarkStore.swift:282`・`:469`、`Views/BookmarkListView.swift:446` | `sorted` は安定でないので決め手を最後まで用意する、という直しがコレクションの本の「タイトル」「作成日/変更日」にだけある。名前・追加日時・更新日時と、ブックマークの 3 か所には無い(同じ名前・同じ日時の項目は描き直すたびに入れ替わりうる) |
| A5 | 一覧の検索欄の照合 | 規則 1: `Services/LibrarySearchQuery.swift:19`(ホームの 3 画面・ファイルブラウザ・スマートライブラリ)。規則 2: `localizedCaseInsensitiveContains` ―― `Views/SidePanelView.swift:805`・`:1181`・`:1847`、`Views/BookmarkListView.swift:443`、`Views/HistoryCleanupWindow.swift:68`、`ViewModels/LibraryCleanupViewModel.swift:228`、`ViewModels/ShelfCoverExportViewModel.swift:90`、`ViewModels/ShelfCoverImportViewModel.swift:94`、`Views/MetadataEditor/MetadataWorkspace.swift:110` | 規則 1 は空白で区切った語の AND・全角半角を区別しない・NFC へ揃える。規則 2 は打った文字列全体の部分一致で、全角半角を区別する。同じフォルダの一覧でも、ファイルブラウザとサイドパネルで当たる名前が違う |
| A6 | フォルダの許可を頼むパネル | `ViewModels/AppState.swift:2474` `ensureAccess`、`ViewModels/SidePanelBrowserState.swift:636`、`Views/AccessPermissionsSettingsView.swift:87`、`Views/Welcome/CollectionAutoFolderRow.swift:238`、`Views/AutoRename/AutoRenameSettingsWindow.swift:610`、`Views/FileBrowser/FileBrowserActions.swift:483` | パネルの組み立て(フォルダだけ・1 つ・「Grant Access」)は 6 か所の写し。選ばれたフォルダが頼んだフォルダを覆うかを確かめるのは AppState だけで、ほかの 5 か所は選ばれたものを足して終わる |
| A7 | 自動リネームの「開いている本」の判定 | `Services/AutoRename/AutoRenameScanning.swift:273`(走査)、`Services/AutoRename/AutoRenameService.swift:365`(元の名前に戻す)、`ViewModels/FileBrowserOperations.swift:155` `openBookConflict` | 戻す側とファイルブラウザは `FileItems.overlaps`(本そのもの・祖先・中身)。走査だけは「項目が開いている本を中に持つ」向きしか見ず、開いているフォルダの本の中の項目は飛ばさない |
| A8 | 書庫の中の PDF を開くときの大きさの上限 | `Services/BookLoader.swift:675` `pdfDocument(atEntry:in:)`、`Services/PageLoader.swift:773` `rawPDFFileData`(PDF の書き出しが `Services/PDFExporter.swift:221` で使う) | BookLoader は申告の大きさと、読んだ後の実際の大きさの両方を上限と比べる。PageLoader は申告の大きさだけ |
| A9 | 書庫のエントリを上限つきで読む | `Services/FileBrowserThumbnails/BookThumbnailer.swift:211` `boundedEntryData`、`Services/ShelfCoverArchive.swift:235` `boundedData`(この 2 つは同じ写し)、`Services/PageLoader.swift:1306`・`:2280` | 前 2 つは伸長しながら数えて打ち切る(2026-09-14 の監査 7: 申告を小さく偽った伸長爆弾)。PageLoader は申告の大きさだけを見て `data(at:)` で全部読む(コメントは「reader 側が事前確保を抑えている」) |
| A10 | 本の表示名をパスから作る | 規則 1(書庫・PDF・EPUB の拡張子だけを外す。2026-09-22 の監査の直し): `Models/BookFileName.swift:17`、`Services/QooMeta/MetadataRulesStore.swift:247`。規則 2(フォルダはそのまま・ファイルは拡張子を外す): `Services/BookLoader.swift`(192・322・528・752・787・868)、`ViewModels/CollectionStore.swift:1173` `itemTitle`、`Services/BookRelocation.swift:102` `derivedTitle`。規則なし: `Views/Export/OpenBookExportSheet.swift:232` | 開いている本の書き出しのシートは、フォルダの本でも `deletingPathExtension` するので「作品名 vol.3」が「作品名 vol」と出る(実際に書くファイル名は規則 1 の `BookExportViewModel.Row.displayName`)。規則 1 と 2 は本のファイルでは同じ答えで、同じことを 2 通りに書いている |
| A11 | Finder で表示 | `Services/FinderReveal.swift:36`(フォルダは中を開く・ファイルは選ぶ)、`Views/Welcome/SmartLibrary/SmartLibraryPane.swift:2001`、`Views/MetadataEditor/MetadataEditorView.swift:1186`、`Views/FileBrowser/FileBrowserActions.swift:267` | スマートライブラリは 1 冊なら FinderReveal、2 冊以上なら親で選ぶ。メタデータの編集とファイルブラウザは常に親で選ぶ。同じ「Finder で表示」でもフォルダの本の見せ方が画面と冊数で違う |
| A12 | バイト数の書式 | OS の言語: `ByteCountFormatter` ―― `Views/Welcome/Inspector/HomeInspectorInfo.swift:150`、`Views/PageInfoPanelView.swift:40`、`Views/FileBrowser/FileBrowserListView.swift:275`、`Views/FileBrowser/FileBrowserOperationViews.swift:530`、`Services/FileOperations/FileOperationErrorText.swift:22`、`Services/Archives/ArchiveExtractor.swift:274`。表示言語: `.byteCount(...).locale(locale)` ―― `Views/CacheSettingsView.swift:239`、`Views/ResourceMonitorView.swift:450` ほか | 表示言語の設定と OS の言語が違うと、画面によって数の書き方が変わる |
| A13 | 無圧縮で zip へ入れる拡張子 | `Services/CbzExporter.swift:111` `alreadyCompressedExtensions`、`Services/Archives/ZipCompressor.swift:127` `storedExtensions` | 一覧が違う(CBZ は heif・jxl が無く jp2 がある。書庫の部品は逆)。CBZ も書庫の部品(`ZipWriter`)で書いている |
| A14 | 画像を縮小して復号 | 部品: `Services/ImageDecoder.swift:49`。部品の外: `Services/CollectionCoverStore.swift:93`、`Services/CollectionTileImageStore.swift:277` | 部品は元の画素数の上限(`maxSourcePixelCount`)を先に確かめ、`ShouldCache: false` を付ける。外の 2 つはどちらも無く、向きの反映も片方(タイル)は指定しない。読むのはアプリが書いた 768px の絵なので、実害は小さい |

## 2. 同じコードの写し(今は同じ答え)

| # | 機能 | 実装の場所 | 備考 |
|---|---|---|---|
| B1 | 書き出しの前半(除外の鍵・実効順・元の位置の索引・`PageLoader` の作成・ページ無しのエラー) | `Services/CbzExporter.swift:141`、`Services/EpubExporter.swift:184`、`Services/PDFExporter.swift:104`。エラーの型 `CbzExporter.swift:63`・`EpubExporter.swift:61`・`PDFExporter.swift:63` | 題・著者・2 人目以降の著者・ジャンルの空白落としと NFC も 3 か所(`EpubExporter.swift:261`・`:385`、`PDFExporter.swift:125`〜`:138`、`CbzExporter.swift:455`〜`:475`)で、書き方だけ違う |
| B2 | 書き出すページのファイル名(元の名前・衝突回避) | `Services/CbzExporter.swift:400`・`:419`、`Services/EpubExporter.swift:421`・`:437`(同じ写し)、`Services/ShelfCoverArchive.swift:114`(「 (2)」の形) | |
| B3 | ページの拡張子・拡張子から形式 | `Services/ImageExporter.swift:118`、`Services/PageLoader.swift:884`(同じ写し)、`Services/CbzExporter.swift:393`。形式の名前: `Services/EpubExporter.swift:479` `imageMediaType`、`Services/PageLoader.swift:1548` `imageFormatDescription`、`Services/ImageExporter.swift:113` `contentType` | |
| B4 | メモリの LRU キャッシュ(バイト数・件数・メモリ圧迫で半分) | `Services/PagePixelCache.swift:35`、`Services/CollectionTileImageCache.swift:25` | `touch`・`remove`・`evictToFit`・`trim`・`removeAll`・`memoryUsage` が同じ写し |
| B5 | ディスクキャッシュ(置き場の作成・書いた量で刈り込む・合計・全削除・SHA256 の名前) | `Services/ThumbnailDiskCache.swift`(91・173・271・325・353)、`Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift`(48・160・183・202)、`Services/BookPageListCache.swift`(209〜226・232・400・424)。名前の SHA256 は `Services/CollectionTileImageStore.swift:125` も | 刈り込みの間隔は ThumbnailDiskCache の `trimThreshold` を 2 つが使い、ページ一覧のキャッシュは自前の「上限の 1/10」。孤児の掃除 `Services/CollectionCoverStore.swift:179`・`Services/CollectionTileImageStore.swift:435` |
| B6 | パスで覚えたフォルダの設定を移動・改名へ付け替える | `ViewModels/FavoriteLocationStore.swift:140`、`ViewModels/SmartLibraryStore.swift:196`、`ViewModels/SecretFolderStore.swift:150` | 3 つとも「FavoriteLocationStore.relocate と同じ規則」の写し。機能ごとにパスを持って付け替えている(CLAUDE.md「No feature manages file or folder paths on its own」に当たる形)。アプリの外の移動は別に `FolderSettingBookmarks` |
| B7 | サムネイルのホバーのプレビュー(遅延・ポップオーバー・中身) | `Views/ThumbnailGridView.swift:746`〜`:891`、`Views/SidePanelView.swift:2626`〜`:2752`、`Views/BookmarkListView.swift:2738`〜`:2954`、`Views/Export/ExportWindowContent.swift:1203`〜`:1263` | |
| B8 | トースト(出す・文の長さで消す・重ねて出す) | `Views/ViewerView.swift:4408`、`ViewModels/FileBrowserState.swift:915`、`Views/Welcome/SmartLibrary/SmartLibraryPane.swift:1942`、`Views/MetadataEditor/MetadataEditorView.swift:904`、`Views/Welcome/WelcomeView.swift:200`、`Views/SidePanelView.swift:1298` | 出す場所の重ね方(`OverlayToast` を下に置く overlay)も画面ごとの写し |
| B9 | type-select(打った文字で選ぶ) | `Views/Welcome/HomeGridInteraction.swift:116` `HomeTypeSelect`、`ViewModels/FileBrowserState.swift:1180`、`ViewModels/SmartLibraryViewState.swift:499` | 3 つとも同じ規則の写し |
| B10 | 右クリックの相手(選んだもの全部か、その 1 つか) | `Views/Welcome/CollectionGridView.swift:540`・`:443`、`Views/Welcome/CollectionDetailView.swift:915`・`:1045`、`ViewModels/SmartLibraryViewState.swift:554`・`Views/Welcome/SmartLibrary/SmartLibraryPane.swift:1581` | |
| B11 | ホームのグリッドのクリック・キー・移動先メニュー・名前の変更シート | `Views/Welcome/CollectionGridView.swift`(139・375〜448・561)、`Views/Welcome/CollectionDetailView.swift`(973〜1050)、`Views/Welcome/CollectionSidebar.swift`(142・708) | |
| B12 | ファイルブラウザのアイコン表示とリスト表示の取りまとめ役 | `Views/FileBrowser/FileBrowserIconView.swift`(100〜120・317〜370・426・474〜493・802〜822・1144)、`Views/FileBrowser/FileBrowserListView.swift`(129〜141・282〜344・406・445〜509・1076) | スクロール位置の戻し・焦点・クイックルック・選択の同期・メニューの可否が「リスト表示と同じ」の写し |
| B13 | フォルダを見て回る画面が 2 つ | 一覧: `Services/DirectoryBrowser.swift`(サイドパネル)と `Services/FileBrowser/FileBrowserListing.swift`(`makeEntry` 132/178、ボリュームの一覧 259/217、表示名 78 ―― 表示名は `ViewModels/FolderAccessStore.swift:40` にも)。並べ替えメニュー: `Views/SidePanelView.swift:2849`、`Views/FileBrowser/FileBrowserPane.swift:435`。戻る・進む: `ViewModels/SidePanelBrowserState.swift`、`ViewModels/FileBrowserState.swift` | A2 はここから出た食い違い。比べ方(`FolderBrowserSort`)だけは共有済み |
| B14 | 祖先をたどって在るフォルダを探す | `Services/FileBrowser/FileBrowserListing.swift:276`、`Services/FileItems/FileOperationPreflight.swift:289` | |
| B15 | 本を開くパネル | `ViewModels/AppState.swift:1187`、`App/QooViewerApp.swift:2156` | |
| B16 | 本のウインドウを作って開く(同じ本の窓を前へ出す・シークレットへ回す) | `App/QooViewerApp.swift:2364` `openInNewWindow`、`Services/BookWindowOpener.swift:38` `open` | |
| B17 | 「画像を回転」の項目 | `App/QooViewerApp.swift:2644`(メニューバー)、`Views/ViewerView.swift:2663`(右クリック) | コメントで「並びと文言を揃えること」と手で揃えている |
| B18 | 見開きの起点の固定(`anchorPinStates`) | `ViewModels/ViewerViewModel.swift:4042`、`ViewModels/BookLayoutEditorViewModel.swift:751` | |
| B19 | ページの縦横比の見本取り | `Views/ProgressBarView.swift:143`、`Views/ThumbnailGridView.swift:102` | |
| B20 | シークレットウインドウの説明 | `Views/Welcome/ClassicWelcomeView.swift:75`、`Views/Welcome/CollectionGridView.swift:597` | |
| B21 | 表の右クリックメニューの項目(閉包の箱・列の表示切り替え) | `Views/MetadataEditor/MetadataBookTable.swift:978`〜`:1008`、`Views/Welcome/SmartLibrary/SmartLibraryListView.swift:643`〜`:671` | |
| B22 | ドロップ・ペーストボードからファイルの URL を取り出す | `Views/BookFileDropTarget.swift:80`(コメントに「ドロップから URL を取り出すのはここだけ」)、`Views/FileBrowser/FileBrowserDragAndDrop.swift:333`。ペーストボード: `ViewModels/FileBrowserOperations.swift:1009`、`Views/FileBrowser/FileBrowserDragAndDrop.swift:214` | |
| B23 | PDF のページを描く | `Services/FileBrowserThumbnails/BookThumbnailer.swift:228`、`Services/PageLoader.swift:2354` | 2026-11-23 まで片方だけ `/Rotate` を見ていた(今は 2 つとも `PDFPageGeometry`) |
| B24 | 画像を PNG にする | `Services/ImageDecoder.swift:321`、`Services/PDFImageExtractor.swift:576` | |
| B25 | 保存データの削除ウインドウの形(列幅の自動調整・見えている行を全部選ぶ) | `Views/HistoryCleanupWindow.swift:236`、`Views/LibraryCleanupWindow.swift:310`。`ViewModels/LibraryCleanupViewModel.swift:211`、`ViewModels/ShelfCoverExportViewModel.swift:100` | |
| B26 | 表紙の画像ファイルを選ぶ | `Views/Welcome/BookCoverEditAreas.swift:116`・`:354`、`Views/Export/ExportWindowContent.swift:997` | |
| B27 | 左ペインの幅のつまみ | `Views/Welcome/SmartLibrary/SmartLibraryPane.swift:77`、`Views/FileBrowser/FileBrowserPane.swift:361` | |
| B28 | 枠に収める大きさ | `Views/Welcome/SmartLibrary/SmartLibraryPane.swift:2520`、`Services/CoverImageResolver.swift:420` | |
| B29 | 履歴の 1 行 | `Views/SidePanelView.swift:1942`、`Views/Welcome/RecentBooksPopover.swift:88` | |
| B30 | ホームのホイール・ピンチの見張りの取り付け | `Views/Welcome/HomeWheelScroll.swift:214`、`Views/Welcome/WelcomeGridPinch.swift:54`、`App/HomeMenuCommands.swift:780` | |
| B31 | 日時の書式 | `Views/FileBrowser/FileBrowserListView.swift:618`、`Views/Welcome/SmartLibrary/SmartLibraryListView.swift:314`、`Views/Welcome/Inspector/HomeInspectorInfo.swift:140` | 相対表記の有無・長さが違う(わざとかは書かれていない) |
| B32 | ページの居場所の 1 行(フォルダ/名前) | `Models/PageRef.swift:176` `PageLocation.fullPath`、`ViewModels/BookLayoutEditorViewModel.swift:39` | |
| B33 | 同じファイルの中の写し | `Views/BookmarkListView.swift:339`/`:1680`(ダブルクリックの見張り)・`:379`/`:1717`(窓を閉じたとき)、`ViewModels/CollectionStore.swift:303`/`:2602`(「名前 2」)、`Services/PageLoader.swift:1716`(進行中の鍵の組み立てを手で揃える) | |
| B34 | 数を手で揃えている文言 | `Views/CacheSettingsView.swift:166`(「50 MB」と `BookPageListCache.maxTotalBytes`)、`Views/FormatBadgeView.swift:42`(幅の見積もりと本体の余白) | |

## 3. 共通部品を通らずに同じことをしている所(参考)

| # | 機能 | 部品 | 部品の外 |
|---|---|---|---|
| C1 | 保存データの読み書き | `Services/Persistence/SavedSettings.swift` | `Views/Settings/SettingsNavigator.swift:97`・`:105` が `UserDefaults.standard` を直接書く。同じ鍵を `Views/SettingsView.swift:37` の `@AppStorage` が読む。`Views/ResourceMonitorView.swift:71` の `@AppStorage`(設定の読み書きを窓口と別の手段で実装した 2 つ目)。段 9(.claude/plans/db-stage9-settings-plan-2026-12-16.md 表 7)で「窓口の外に残す」としたのは、窓口に変化の知らせの口が無いことを理由にしていた ―― 窓口が持たないことは外に置く理由にならないので、共通化の対象に入れる(2026-12-18 依頼者の指摘) |

## 4. 共通部品どうしの重複(参考)

| # | 機能 | 実装の場所 |
|---|---|---|
| D1 | 読めなかった保存データの写しを日時付きで残す(同じ中身なら足さない) | `Services/Persistence/SavedSettings.swift:66` `keepUnreadable`、`Services/Persistence/Documents.swift:207` `keepAside` |

## 5. 置き換えた共通部品(2026-12-18、依頼「すべて共通部品化して」)

| # | 共通部品(1 つだけの実装) | 元の写しの扱い |
|---|---|---|
| B1 | `Services/BookExportSource.swift`(`BookExportSource`・`ExportText`・`BookExportError`) | CBZ・EPUB・PDF の前半と 3 つのエラー型を外した |
| B2・B3 | `Services/PageFileName.swift`(`PageFileName`・`ImageFileFormat`) | 書き出し 3 つ・`ShelfCoverArchive`・`PageLoader`・`ImageExporter` の名前と形式の写しを外した |
| B4 | `Services/MemoryLRUCache.swift`(`PagePixelCache`・`CollectionTileImageCache` は型の別名) | `CollectionTileImageCache.swift` を消した |
| B5 | `Services/DiskCacheBudget.swift`、`DocumentFolder.removeOrphans`、`Models/SHA256Hex.swift` | 3 つのディスクキャッシュの刈り込みの勘定・名前・孤児の掃除の写しを外した。SHA256 の 16 進は札の署名・スキーマの指紋も同じ部品 |
| B6 | `FileSystemChange.relocating` | 3 つのストアの付け替えの写しを外した |
| B7 | `Views/PageHoverPreview.swift`(`DelayedHover`・`PagePreviewImage`・`PageHoverPreviewContent`) | ページ一覧・サイドパネル・ブックマーク・書き出しの 4 か所 |
| B8 | `Views/ToastState.swift`(`ToastState`・`.toastOverlay`・`ToastLayer`) | ビューア・ファイルブラウザ・スマートライブラリ |
| B9 | `Models/TypeSelect.swift` | `HomeTypeSelect` ほかを外した |
| B10 | `Views/ContextMenuTargets.swift` | ホームのグリッド 2 つ・スマートライブラリ |
| B11 | `HomeGridKeys`(`Views/Welcome/HomeGridInteraction.swift`)、`Views/Welcome/CollectionMenuParts.swift` | グリッド 2 つのクリック・キー、移動先メニューと名前の変更シートの 3 つの写し |
| B12 | `Views/FileBrowser/FileBrowserPaneRequests.swift`、`Views/FileBrowser/FileBrowserPaneKeys.swift` | アイコン表示とリスト表示の取りまとめ役の写し |
| B13 | `FolderSortMenu`、`FileBrowserListing.displayName`・`makeEntry`・`volumeEntries`・`listedFields`、`Models/NavigationHistory.swift` | `SidePanelSortMenu`・`FileBrowserSortMenu`・`DirectoryBrowser.displayName`・サイドパネル側の一覧の組み立てと戻る/進むの写し |
| B14 | `FileOperationPreflight.nearestExistingFolder` | ファイルブラウザの写し |
| B15 | `Services/BookOpenPanel.swift` | AppState・QooViewerApp |
| B16 | `BookWindowOpener.frontExistingWindowOrHandOff` | `openInNewWindow` の写し |
| B17 | `Views/PageRotationMenuItems.swift` | メニューバーと右クリック |
| B18 | `LayoutAutoCalculator.pinStates` | ビューアと編集ウインドウ |
| B19 | `Views/PageAspectSampler.swift` | 進捗バーとページ一覧 |
| B20 | (外した) | 見た目だけの数行で、食い違っても不具合にならない(2026-12-18 の見直し。下の「外したもの」) |
| B21 | (外した) | 同上 |
| B22 | `Views/FileURLTransfer.swift` | ドロップとペーストボードの写し |
| B23 | `PDFPageGeometry.draw` | サムネイルと PageLoader |
| B24 | `ImageDecoder.pngData` | `PDFImageExtractor` の写し |
| B25 | `Models/ShownSelection.swift`、`ExportColumnWidthEstimator` のパスの列 | 削除ウインドウ 2 つ・書き出し・表紙 |
| B26 | `CoverOverrideController.chooseCoverFile` | 3 か所 |
| B27 | (外した) | 同上 |
| B28 | `CoverImageResolver.fittedSize(aspect:in:)` | スマートライブラリの写し(画像から縦横比を取るだけ残る) |
| B29 | `Views/HistoryEntryRow.swift`(`HistoryEntryLabel`・`HistoryEntryMenuItems`) | サイドパネルとホームの履歴 |
| B30 | `Views/EventMonitor.swift` | `NSEvent` の見張りの付け外し 14 か所 |
| B31 | `Views/DisplayDateFormat.swift` | 3 か所の書式 |
| B32 | `PageLocation.fullPath` | 編集ウインドウの写し |
| B33 | `PageLoader.inFlightKey`、`CollectionStore` の名前の重なりの回避、`BookmarkListView` の `isDoubleClickOnRow`・`WindowCloseWatch` | 同じファイルの中の写し |
| B34 | `CacheSettingsView` の文言は `BookPageListCache.maxTotalBytes` から | 手で揃えていた数。`FormatBadgeView` の余白の数は外した(同上) |
| C1 | `Services/Persistence/SavedSettingBinding.swift` | `@AppStorage` と `UserDefaults.standard` の直書き |
| D1 | `UnreadableCopy`(`Services/Persistence/SavedSettings.swift`) | `keepUnreadable` と `DocumentFolder.keepAside` が名前の付け方・同じ中身の判定をこれで共有 |

### 外したもの(2026-12-18、依頼者の指示で 878fdb05 から外した)

共通部品化の基準は「別々の手段で書かれ、食い違うと不具合になる処理・決まり事を 1 つにする」こと。見た目だけの数行・食い違っても困らないものは、部品にすると型が増えるだけで保守のコストが下がらないので外した。

| # | 外した部品 | 理由 |
|---|---|---|
| B20 | `PrivateWindowNotice` | 説明文を出すだけの数行 |
| B21 | `ClosureMenuItem`・`NSMenu.addItems`・`FileBrowserMenuBuilder.attach` | 閉包を持たせる箱の数行。どちらとも言える側で、依頼者が外すと決めた |
| B27 | `PaneWidthDragHandle.homeLeftPane` | 設定値を渡すだけ。どちらとも言える側で、依頼者が外すと決めた |
| B34 の後半 | `FormatBadgeView.label`・`horizontalPadding` | 同じファイルの中の余白の数。どちらとも言える側で、依頼者が外すと決めた |

### 置き換えで変わったこと(2026-12-18 に依頼者が合意)

| 番号 | 前 | 後 |
|---|---|---|
| 1 | CBZ・EPUB の書き出しで、大文字小文字だけ違うページ名を別の名前として扱う | 同じ名前とみなし、片方を「-2」付きにする |
| 2 | PDF のシリーズ名・巻数はそのまま、EPUB は前後の空白を落とすだけ | 空白を落とし NFC にする |
| 3 | ページ一覧のキャッシュは 5 MB 書くごとに合計を点検 | ほかのキャッシュと同じ 2.5 MB ごと(メインの外。計測なし) |
| 4 | 操作の前の点検は在る項目なら何でも足場にする | 在る一番近いフォルダを探す |
| 5 | スマートライブラリのリストの日付は絶対表記 | 「今日」「昨日」の相対表記(ファイルブラウザと同じ) |
| 6 | ホームの履歴の吹き出しの右クリックに「ファイルブラウザで表示」が無い | ある(サイドパネルの履歴と同じ) |
| 7 | サイドパネルのボリュームの一覧は独自の作り | ファイルブラウザの「コンピュータ」と同じ顔ぶれ・名前・種類 |
| 8 | ネットワークボリュームにも名前を問い合わせる | 問い合わせない。外せるかの問い合わせが増える(メインの外。計測なし) |
| 9 | サイドパネルの見出しの名前はどのボリュームでも問い合わせる | ネットワーク上・繋がっていないボリュームでは綴りのまま |
| 10 | サイドパネルのフォルダ一覧のエイリアスの「種類」は独自の決め方 | ファイルブラウザと同じ決め方 |
| 11 | キャッシュ設定の吹き出しは「合計50MB」 | 「合計50 MB」(定数から表示言語の書式で作る) |
| 12 | コードの量 | アプリのコード(コメントを除く)は行 +1665 −2242(差 −577)、型の宣言 +29、func +40(B20・B21・B27・B34 の後半を外した後) |

## 6. 次の候補(2026-12-18、878fdb05 の後に洗い直し)

手段 1・2 を今のコードで流し直し、出た組を読んで確かめた(E12・E15 は一部だけ読んだ)。

| # | 機能 | 実装の場所 | 備考 |
|---|---|---|---|
| E1 | 画像を JPEG・PNG などのバイト列へ書く | `ImageDecoder.pngData`、`OrientationBaking`(94・121)、`CollectionCoverSourceStore:116`、`CollectionCoverStore:132`、`CollectionTileImageStore:368`、`ThumbnailDiskCache:186`、`ImageExporter:193`、`FileBrowserThumbnailProvider:865` | 9 か所。画質の指定の仕方もばらばら |
| E2 | ファイル・フォルダを選ぶパネル | `NSOpenPanel()` が 17 か所(フォルダを選ぶものは 13)、`NSSavePanel()` が 4 か所 | A6・B15・B26 は一部だけをまとめた |
| E3 | 同時に走らせる数の枠(待ち行列つき) | `PageLoader` のデコード(1963)とサムネイル(2042)、`CollectionTileImageStore.acquireComposeSlot` | コメントで「同じ規約」と手で揃えている |
| E4 | ディスクキャッシュの設定・合計・全削除の外回り | `ThumbnailDiskCache`(221〜261)、`FileBrowserThumbnailDiskCache`(150〜177)、`BookPageListCache`(397・413) | B5 の残り(勘定だけまとめ、外回りは写しのまま) |
| E5 | 書き出しの入力(題・著者・シリーズ・巻数・ジャンル…)と、それを埋める画面側 | `CbzExportInput`・`EpubExportInput`・`PDFExportInput`、`PDFExportViewModel.export`・`EpubExportViewModel.export`・CBZ の同じ関数 | |
| E6 | ウインドウに渡す環境(ストアの注入の連なり) | `App/QooViewerApp.swift`(1971〜2100 の 4 つのシーン) | |
| E7 | ブックマーク編集ウインドウの 2 つのペインの「本を開く」 | `Views/BookmarkListView.swift`(982/1605 の失敗のアラート、1110/2293 の開く流れ、`observeWindowClose`・`installDoubleClickMonitor` の 2 つずつ) | B33 の残り |
| E8 | ファイルブラウザのアイコン表示とリスト表示の残り | `syncWithState`(IconView:385・ListView:361、38 行の 6 割)、名前の編集の始め方(IconView:737・ListView:413)、クイックルックの転送(IconView:1021・ListView:937) | B12 の残り |
| E9 | ビューアの枠の位置を知らせる NSView | `ViewerView.swift` の `PageAreaFrameReportingView`(4956)・`PanelScreenFrameReportingView`(5008) | |
| E10 | ページの居場所の 2 段の表示(フォルダ/名前) | `Views/Export/ExportWindowContent.swift:1098`、`Views/SidePanelView.swift:2561` | B32 の残り(文字列はまとめたが表示は写し) |
| E11 | 並べ替えのメニューボタンの見た目 | `FolderSortMenu`(`SidePanelView.swift:2753`)、`WelcomeLibraryPane.swift:193` | B13 の残り |
| E12 | 本のページを正準順に並べて `MangaBook` を作る末尾 | `Services/BookLoader.swift`(409・519・748・783) | |
| E13 | 削除ウインドウの削除ボタンの列幅・列幅の自動調整 | `HistoryCleanupWindow`(214〜238)、`LibraryCleanupWindow`(293〜352) | B25 の残り |
| E14 | 書き出しの形式ごとの設定の読み書き | `AppPreferences`(1043・1054・1065・1111・1122)の `bookExport*Binding` と同じ形の読み書き | |
| E15 | 表紙の書き出し・読み込みウインドウの結果の表示 | `ShelfCoverExportWindow:201`、`ShelfCoverImportWindow:227` | |
| E16 | ファイルブラウザの右クリックの項目の並び | `FileBrowserActions.swift:942`(フォルダ)・`:966`(ツリーの行) | 同じ並びを 2 回書いている |

### 6 の結果(2026-12-18、878fdb05 の後の作業ツリー)

| # | 置き換えた先の共通部品 | 残したもの(理由) |
|---|---|---|
| E1 | `ImageDecoder.encodedData(_:type:lossyQuality:)` | `CopyImageSource` の向きだけ書き換える 1 か所(絵を描き直さない別の操作) |
| E2 | `ChoosingPanel.open`・`ChoosingPanel.save`(21 か所) | — |
| E3 | `ConcurrencySlots`(PageLoader のデコード・サムネイル、表紙の合成) | `StackNestRequestGate`(スレッドに安全な錠・上限 2 つ・取り消しで抜ける。決まり事が違う) |
| E4 | `DiskCacheFolder`(`DiskCacheBudget.swift`) | — |
| E5 | `BookExportInput`(`BookExportSource.swift`。3 形式の入力型を 1 つに) | — |
| E6 | `View.appEnvironment(_:locale:)`(`App/AppEnvironment.swift`) | — |
| E7 | `EditorBookOpening.locate`・`frontIfOpen`、`editorBookOpenFailureAlert`、`ListAnchorBox.watchRowDoubleClicks` | — |
| E8 | `FileBrowserPaneRequests.adoptListing`・`takeRenameRequest`、`FileBrowserNameEditCheck` | クイックルックの 3 つのオーバーライド(別々の AppKit の親クラス。中身は `FileBrowserPaneKeys` へ渡すだけ) |
| E9 | (外した) | 下の「6 から外したもの」 |
| E10 | (外した) | 同上 |
| E11 | (外した) | 同上 |
| E12 | `BookLoader.book(at:pages:…)`、`PageOrder.canonicallySorted` | `naturalOrderSortedByPath`(比べ方が違う) |
| E13 | (外した) | 同上 |
| E14 | `AppPreferences.formatBinding`・`saveFormatValues`・`loadFormatValues` | — |
| E15 | (外した) | 同上 |
| E16 | `FileBrowserActions.allGroups` の `.folder, .tree` を 1 つに | — |

- 確かめ: テスト 2706 件すべて通過、`scripts/ci/check-all.sh` 通過、台帳 `scripts/ledger/local.sh`(同定の処置・記録の書き手とも差 0)、読み取り専用の照合(spec-conformance-reviewer)。
- 照合の指摘 5 件はすべて受けた: 置き場の無いときにキャッシュの予算が更新されない(直した)、消した関数名を指すコメント 2 か所と docs/09 の 1 か所(直した)、下の表の記録が無い(足した)。
- ついでに直したもの: `FileBrowserPaneKeys.perform(_:)` が規約 COD-141 に当たっていた(878fdb05 で入れたもの)ので `performEdit(_:)` へ改名。

### 6 から外したもの(2026-12-18、依頼者の指示で 55e0fa31 から外した)

基準は §5「外したもの」と同じ。見た目だけの数行を部品にしていた。

| # | 外した部品 | 理由 |
|---|---|---|
| E9 | `FrameReporter` | 枠の位置を知らせる十数行が 3 つ。食い違いは起きていなかった。どちらとも言える側で、依頼者が外すと決めた |
| E10 | `PageFolderPathText` | フォルダの行を出す Text |
| E11 | `SortMenu`・`SortMenuItems` | 並べ替えメニューの見た目(B13 の `FolderSortMenu` は 2 つのフォルダ一覧の項目と規則を揃えたもので、残す) |
| E13 | `ColumnAutoSize`・`attemptsColumnAutoSize`・`RowDeleteButton` | 削除ボタンの見た目と列幅、列幅の自動調整を一度だけ走らせる数行 |
| E15 | `OperationResultLabel` | 結果を 1 行で出すラベル |

### 6 の置き換えで変わったこと(2026-12-18 に依頼者が合意)

| 番号 | 前 | 後 |
|---|---|---|
| 1 | EPUB の書き出しの入力は読み方向を「指定無し」にでき、そのとき page-progression-direction を書かない(画面からは常に値が渡るので、使っていたのはテスト 1 件だけ) | 読み方向は常に値を持つ(3 形式と同じ)。テスト `noLayoutHints` は「見開き強制の指定が無ければ rendition:spread を書かない・読み方向は書く」に変えた |
| 2 | ウインドウごとに注入するストアの組み合わせが違う(16 の連なり) | すべてのウインドウに同じ組み合わせを渡す(見た目・動きの変化は無い) |
| 3 | コードの量 | アプリのコード(コメントを除く)は行 +592 −803(差 −211)、型の宣言 +6、func +22(E9・E10・E11・E13・E15 を外した後) |
