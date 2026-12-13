# 保存済みのデータ ―― ファイル・フォルダを同定・指す値(ee5797ab 時点)

docs/development-flow.md §3「保存済みのデータ」の欄。対象はコミット `ee5797ab`(`git show ee5797ab:<path>` / `git grep … ee5797ab` で読んだ。作業ツリーは見ていない)。

- 証拠: **A1** = コードを読んだ(`ee5797ab` の file:line)、**C** = 文書の引用(file:line)。D(推測)の行は書いていない。分からなかったことは末尾に「確かめられなかったこと」としてまとめた。
- file:line はすべて `qooViewer/` からの相対(docs は `docs/`)。
- 「開いた URL の path」= `BookLoader.load(from:)` に渡された URL の `.path` を、正規化せずにそのまま使う、の意。

## 共通: bookID とページの鍵の作られ方(下の表が何度も参照する)

| 値 | 形 | 根拠 | 証拠 |
|---|---|---|---|
| bookID(`MangaBook.id`) | 開いた URL の `.path`。BookLoader では正規化しない(`standardizedFileURL`・`resolvingSymlinksInPath`・`realpath` を BookLoader.swift と AppState.swift の開く経路に grep して該当なし。AppState.swift:2371 は兄弟一覧の比較だけ)。画像の複数選択だけ `qooviewer-image-files:<UUID>` | Services/BookLoader.swift:194, 324, 420, 526, 750, 785, 865(`id: url.path`)、:846(複数選択) | A1 |
| bookID の `/private` | 外さない(シークレットフォルダの比較側が「本の bookID(`sourceURL.path`、外さない)」と注記して両側を揃えている) | ViewModels/SecretFolderStore.swift:93-99 | A1 |
| 開き方ごとの URL | コレクションの本 = ブックマークを解いた URL(Views/Welcome/CollectionItemOpening.swift:54)/スマートライブラリの本 = 走査パスを登録した綴りへ戻したもの(Services/SmartLibraryScanner.swift:52-63, 121, 130)/履歴・最後の本 = ブックマークを解いた URL(ViewModels/RecentFilesStore.swift:741-762、ViewModels/LastActiveBookStore.swift:88-90) | 左欄 | A1 |
| ページの鍵(`PageRef.sortKey`) フォルダの本 | ページ画像の**絶対パス**(`FileManager.enumerator(at: 本の URL)` が返した URL の `.path`) | Services/BookLoader.swift:440-453 | A1 |
| 同 フォルダの中の書庫/PDF/EPUB | その書庫の絶対パス + `/` + エントリパス(PDF/EPUB は `/` + `%06d`) | Services/BookLoader.swift:468, 594, 710-713 | A1 |
| 同 書庫の本(zip/rar/7z) | 書庫内のエントリパス(入れ子は `外の鍵/内のパス`) | Services/BookLoader.swift:190, 594 | A1 |
| 同 PDF/EPUB の本 | `%06d`(0 始まりの連番) | Services/BookLoader.swift:701, 710-713, 722 | A1 |
| 同 画像ファイル 1 枚/複数選択 | 画像の `.path` | Services/BookLoader.swift:841, 870 | A1 |
| 鍵の古い版 | 初版(886cd5ac, 2026-07-26)からフォルダ=絶対パス・書庫=エントリパス・PDF=`%06d`、bookID=`url.path`。PDF/EPUB を中に持つ形の鍵は 53a9943f(2026-09-06)から(最上位の PDF/EPUB は `%06d` のまま) | `git show 886cd5ac:qooViewer/Services/BookLoader.swift`(:56, 58, 70-71, 94-95)、`git show 53a9943f`(BookLoader の差分 :226, 243) | A1 |
| 鍵の付け替え | 本が動いたら `old + "/"` で始まる鍵の頭を `new` に替える(書庫・PDF・EPUB の鍵は `/` で始まらず変わらない)。2026-09-21 より前に移した本の行には古いパスを頭に持つ鍵が残りうる → 開いたときに `repairs` が候補 1 つのときだけ直す | Services/BookRelocation.swift:117-123, 126-160 | A1 |
| 同(文書) | 「フォルダの本の `PageRef.sortKey` は絶対パス …本が動くと bookID だけでなく鍵の頭も変わる」 | docs/06-persistence.md:250-253 | C |
| 付け替え先のパス | `FileSystemChange.relocatedPath` = 末尾 `/` だけ落とした文字列の頭の置き換え(`MountTable.normalized` は末尾の `/` を落とすだけ) | Services/FileOperations/FileSystemChange.swift:85-96, 229-231、Services/FileOperations/MountTable.swift:154-159 | A1 |
| ファイルノード識別子 | `inodeNumber` = `attributesOfItem(atPath:)[.systemFileNumber]`、`volumeDeviceNumber` = `[.systemNumber]`(st_dev)、`volumeUUID` = `.volumeUUIDStringKey` | Services/FileNodeIdentifier.swift:41-50, 61-74 | A1 |
| ボリュームの同定(別系統) | `MountTable.volumeIdentifier` = ローカルは `volumeUUIDString`、UUID の無いボリュームは `"mount:" + mountedFrom の安定ハッシュ(16 進)` | Services/FileOperations/MountTable.swift:126-139 | A1 |
| `standardizedFileURL` の `/private` | 「先頭の `/private` を『実在するときだけ』外す」 | docs/13-history-and-known-limitations.md:614-617 | C |
| `FileManager.enumerator` | 「macOS 27 の `FileManager.enumerator` は、起点の途中のシンボリックリンクを解決したパスを返す」 | docs/13-history-and-known-limitations.md:295-297 | C |

## A. SwiftData(`QooViewerApp.modelTypes` = 9 モデル。App/QooViewerApp.swift:152-159)

| 種類 | 名前 | 値の形 | 作る所(file:line) | 読む所(file:line) | 古い版の形 | 証拠 |
|---|---|---|---|---|---|---|
| SwiftData | BookReadingState.bookID | String。bookID(上の共通) | ViewModels/ViewerViewModel.swift:623, 702, 750 / 取り込み Services/LibraryImportExportService.swift:905(見つけた URL の `.path`、無ければ JSON の bookID), 927 / 付け替え ViewModels/BookRecordRelocator.swift:141-157(:154) | ViewModels/ViewerViewModel.swift(既存行の取得, 706 付近)、Services/LibraryImportExportService.swift:887-889, 149-190(書き出し) | 初版から `url.path`(上の共通)。`@Attribute(.unique)` は外した(Models/BookReadingState.swift:13-17) | A1 |
| SwiftData | BookReadingState.lastPageKey | String?。ページの鍵 | ViewModels/ViewerViewModel.swift:2912 / 取り込み Services/LibraryImportExportService.swift:908-910, 917(PageKeyRelocation) / 付け替え ViewModels/BookRecordRelocator.swift:151-153 | ViewModels/ViewerViewModel.swift:796-797 | nil = 1.36 以前の行で、`lastPageIndex` は従来順(`.numeric`)の番号(Models/BookReadingState.swift:23-26)。追加は 72a8a31c(2026-08-31)。フォルダの本で 2026-09-21 より前に移した行は古い頭の鍵(共通の「鍵の付け替え」) | A1 |
| SwiftData | BookReadingState.recordedPageCount / recordedSourceModificationDate / recordedSourceFileSize | Int? / Date? / Int64?。指紋(ページ数・更新日時・大きさ。フォルダは大きさ nil) | ViewModels/ViewerViewModel.swift:769-771(`ContentFingerprint.current` = 開いたときの `sourceFacts`、Services/ContentFingerprint.swift:37-49) / 取り込みは JSON の値をそのまま Services/LibraryImportExportService.swift:917-923, 929-935 | Services/ContentFingerprint.swift:63-67(looksReplaced) | nil = 指紋の仕組みより前の行(Models/BookReadingState.swift:31-37)。列は初版(886cd5ac)からある | A1 |
| SwiftData | Bookmark.bookID | String。bookID | ViewModels/ViewerViewModel.swift:2537-2538(addBookmark)、2454, 2474(EPUB 目次/PDF アウトラインの自動取り込み) / ViewModels/BookmarkStore.swift:615, 662(取り込みでは `book.id`、Services/LibraryImportExportService.swift:1339) / 付け替え BookmarkStore.swift:348(本を開いたとき = 開いた book.id), 393 / 取り消しの復元 Models/Bookmark.swift:175 | BookmarkStore.swift:330-348, 425 ほか | 初版から bookID。`@Attribute(.unique)` を外した(Models/Bookmark.swift:4-14) | A1 |
| SwiftData | Bookmark.pageKey | String?。ページの鍵 | ViewModels/ViewerViewModel.swift:2541 / 取り込み Services/LibraryImportExportService.swift:1376 / 付け替え BookmarkStore.swift:346, 373(repairs), 395 / 鍵への変換 BookmarkStore.swift:477-497(resolveKeys) | BookmarkStore.swift:477- | nil = 1.36 以前の番号だけの行(番号は従来順 `.numeric`)(Models/Bookmark.swift:25-31)。追加は 72a8a31c(2026-08-31) | A1 |
| SwiftData | Bookmark.bookmarkData | Data?。本へのセキュリティスコープ付きブックマーク(`.withSecurityScope`、Services/BookSourceFacts.swift:67-69) | ViewModels/ViewerViewModel.swift:2536(`book.recordBookmarkData` = 開いたときに FileIO で作った値、Services/BookSourceFacts.swift:96-100)。**取り込み・`addBookmark(bookID:…)` の経路は付けない**(BookmarkStore.swift:615-618, 662-665 に引数が無い) | Services/LibraryImportExportService.swift:285-288(手がかり)、Services/StoredBookLocator.swift | nil = この列より前の行(Models/Bookmark.swift:41-45)。追加は bf54d451(2026-07-29) | A1 |
| SwiftData | Bookmark.inodeNumber / volumeDeviceNumber / volumeUUID | Int64? / Int64? / String?。ファイルノード識別子 | ViewModels/ViewerViewModel.swift:2545(`recordFileNodeIdentifier` = 開いたときの値)/ 取り込み BookmarkStore.swift:662-665(見つけた本の今の識別子)/ 書き足し BookmarkStore.swift:444 | BookmarkStore.swift:330-348(reconcileBookIDIfMoved)、425(bookmarkDataCandidates) | inode/dev は bd5d4c71(2026-08-03)で追加(それより前は nil)。volumeUUID は fc79e543(2026-09-10)で追加、それまでの行は nil で、開いたときに書き足す(Models/Bookmark.swift:89-94、Services/FileNodeIdentifier.swift:83-90) | A1 |
| SwiftData | BookLayoutSettings.bookID | String。bookID | ViewModels/LayoutStore.swift:481(開いた本の book.id), 514(本を開かずに作る経路。呼び出し側の bookID)/ 付け替え :221(開いた book.id), 345 / 取り込み Services/LibraryImportExportService.swift:1413(book.id) | LayoutStore.swift:206-216, 392 ほか | 初版の世代から bookID。`@Attribute(.unique)` を外した経緯は Models/PageLayoutOverride.swift:17-27 | A1 |
| SwiftData | BookLayoutSettings.pageOrderOverrideJSON | String?。ページの鍵の配列の JSON 文字列 | Models/BookLayoutSettings.swift:212-219(setter)← ViewModels/LayoutStore.swift:618 / 付け替え LayoutStore.swift:261-290(relocatePageKeys / rewritePageOrder) / 取り込み Services/LibraryImportExportService.swift:1447 | Models/BookLayoutSettings.swift:205-210 | 「並べ替えは 2026-09-21 の最初の版で漏れていた」(LayoutStore.swift:259-260)= それより前に移したフォルダの本の行は古い頭の鍵 | A1 |
| SwiftData | BookLayoutSettings.coverPageKey | String?。ページの鍵(書き出し用カバー) | ViewModels/LayoutStore.swift:722 / 付け替え :262-264, 317 | Services/CoverImageResolver.swift:165-189、ViewModels/CoverOverrideController.swift:338 | 2026-09-11(e8c9e2d2)までは棚の表紙もこの列で兼用(Models/BookLayoutSettings.swift:89-98)。JSON へは書かない(Models/BookLayoutSettings.swift:255-258) | A1 |
| SwiftData | BookLayoutSettings.shelfCoverPageKey | String?。ページの鍵(コレクション表紙) | ViewModels/LayoutStore.swift:819 / 付け替え :265-267, 318 | CollectionCoverExtractor ほか | e8c9e2d2(2026-09-11)で追加。それ以前の行は nil。JSON へは書かない | A1 |
| SwiftData | BookLayoutSettings.coverPageDisplayName / shelfCoverPageDisplayName | String?。そのページの**本の中の相対パス**(`PageLocation.fullPath`)の表示用の控え | ViewModels/LayoutStore.swift:723, 820 | 編集ウインドウの表示(Models/BookLayoutSettings.swift:104-108) | ― | A1 |
| SwiftData | BookLayoutSettings.externalCoverBookmarkData / externalCoverFileName | Data? / String?。本の外の画像ファイルへのセキュリティスコープ付きブックマーク、その `lastPathComponent` | ViewModels/LayoutStore.swift:742(作成), 751-752 / 消す :724-725, 764-765 | 書き出し(Models/BookLayoutSettings.swift:110-118) | 8d68d87b(2026-08-03)から | A1 |
| SwiftData | BookLayoutSettings.bookmarkData | Data?。本へのセキュリティスコープ付きブックマーク | ViewModels/LayoutStore.swift:490(開いた本), 515(`BookRowAnchors`、Services/BookSourceFacts.swift:72-87) | Services/LibraryImportExportService.swift:289-291、LayoutStore.swift:392 | nil = この列より前の行(Models/BookLayoutSettings.swift:76-82)。8d68d87b(2026-08-03)で追加 | A1 |
| SwiftData | BookLayoutSettings.inodeNumber / volumeDeviceNumber / volumeUUID | ファイルノード識別子 | ViewModels/LayoutStore.swift:481, 514 / 書き足し :407 / 書き出し時に求めて書き足す Services/LibraryImportExportService.swift:484-507 | LayoutStore.swift:206-216, 392 | inode/dev は bd5d4c71(2026-08-03)、volumeUUID は fc79e543(2026-09-10)。以前の行は nil で書き足し(Models/BookLayoutSettings.swift:170-177) | A1 |
| SwiftData | BookLayoutSettings.recordedPageCount / recordedSourceModificationDate / recordedSourceFileSize | 指紋 | ViewModels/LayoutStore.swift:482-485, 1305-1307。本を開かずに作る行は書かない(:503-509) | ContentFingerprint | ― | A1 |
| SwiftData | PageLayoutOverride.bookID / pageKey | String / String。bookID / ページの鍵 | ViewModels/LayoutStore.swift:670, 1072, 1110, 1177 / 付け替え :226-230, 307, 356-358 | LayoutStore.swift(overridesByBookID) | ― | A1 |
| SwiftData | PageLayoutOverride.compositeKey | String。`bookID + "\0" + pageKey`。**読み直すと NUL の手前(bookID だけ)が戻る** | Models/PageLayoutOverride.swift:45, 61-63 / 付け替え LayoutStore.swift:230, 308, 358 | 照合に使わない(Models/PageLayoutOverride.swift:31-34) | 8d68d87b(2026-08-03)から | A1 |
| SwiftData | PageRotationOverride.bookID / pageKey | String / String | ViewModels/LayoutStore.swift:1214, 1238 / 付け替え :233-235, 314, 361-362 | LayoutStore.swift(rotationsByBookID) | 2026-11-23 に追加(App/QooViewerApp.swift:156) | A1 |
| SwiftData | BookMetadata.bookID | String。bookID。行を作る bookID はメタデータ生成の母体(読書位置・ブックマーク・レイアウトなどの既知の本 + corpus.json のコレクション/スマートライブラリの本 + 既存の行 + 開いた本) | ViewModels/BookMetadataStore.swift:352 ← ViewModels/MetadataGenerator.swift:154(noteBookOpened), 285-290, 404 / 取り込み Services/LibraryImportExportService.swift:986 / 付け替え BookMetadataStore.swift:548(開いた book.id), 582 | BookMetadataStore.swift:529-548 ほか | 580226df(2026-08-20)でモデル追加 | A1 |
| SwiftData | BookMetadata.bookmarkData / inodeNumber / volumeDeviceNumber / volumeUUID | Data? と識別子 | ViewModels/BookMetadataStore.swift:337-344, 352-356(anchors), 586-588(付け替え), 623, 651-671(makeLocator / fillLocators) | Services/StoredBookLocator.swift:43、ViewModels/BookExportViewModel.swift:526 | bookmarkData・inode/dev はモデルと同時(580226df)、volumeUUID は fc79e543(2026-09-10)。以前の行は nil で書き足し(Models/BookMetadata.swift:109-116) | A1 |
| SwiftData | BookCollection.autoFolderPath | String?。**現行は「実体のパス」**: `AutoFolder.canonicalBlocking` = 記号リンクを途中の段も辿れるだけ辿り(ネットワークのボリュームに着いたらそこで止める)、ローカルならディスクの綴り(`FileBrowserListing.onDiskSpelling`) | ViewModels/CollectionStore.swift:1379-1384(setAutoFolder)← Views/Welcome/CollectionSettingsPopover.swift:126-128、Views/Welcome/WelcomeView.swift:259, 318、Views/Welcome/AddBooksPanel.swift:295、取り込み Services/LibraryImportExportService.swift:1131-1136, 1287 / 付け替え CollectionStore.swift:1418-1423(`relocatedPath` + `MountTable.normalized`。実体のパスに直し直さない) / 型 CollectionStore.swift:1338-1368 | CollectionStore.swift:1702(syncFolderStatus の材料)、Services/CollectionAutoFolderScanner.swift、App/AppStores.swift:516 | **b1000e25(2026-09-09)〜 ffa6d4b9(2026-12-06)の前は、選んだ URL の `.path` をそのまま**(`git show ffa6d4b9^:qooViewer/ViewModels/CollectionStore.swift`:1309-1312)。既存の行を実体のパスへ書き直す処理は ee5797ab に無い(`AutoFolder.canonical` / `canonicalBlocking` の呼び出しは左の 3 か所 + CollectionStore.swift:1366 だけ) | A1 |
| SwiftData | BookCollection.autoFolderVolume | String?。`MountTable.volumeIdentifier`(UUID か `mount:<hash>`) | ViewModels/CollectionStore.swift:1924-1929(在るのを初めて見たとき)/ nil に戻す :1384, 1423 / 取り消しの復元 :2491 | CollectionStore.swift:1702, 1905-1907 | ffa6d4b9(2026-12-06)で追加。JSON へは書かない(Models/BookCollection.swift:59-66) | A1 |
| SwiftData | CollectionItem.bookID | String。`PendingItem.url.path`。url は ドロップ・パネル・ファイルブラウザの URL そのまま(CollectionStore.swift:1068-1074)/自動登録フォルダの走査(`autoFolderPath` から作った URL の直下を ShelfFolderResolver で列挙、Services/CollectionAutoFolderScanner.swift:370-372, 510)/既存の登録の引き継ぎ `URL(filePath: item.bookID)`(CollectionStore.swift:1085)/取り込み = ブックマークを解いた URL か記録パス(Services/LibraryImportExportService.swift:1048-1066) | ViewModels/CollectionStore.swift:1129 / 付け替え :1541(開いた book.id), 1566 / 取り消しの復元 :2345 | CollectionItemOpening.swift:34、BookLocationResolver | 6d9f71d5(2026-09-09)でモデル追加 | A1 |
| SwiftData | CollectionItem.bookmarkData | Data(非 Optional)。`.withSecurityScope` | ViewModels/CollectionStore.swift:1037-1039 | Views/Welcome/CollectionItemOpening.swift:54、CollectionStore.swift:1605 | ― | A1 |
| SwiftData | CollectionItem.inodeNumber / volumeDeviceNumber / volumeUUID | ファイルノード識別子 | ViewModels/CollectionStore.swift:1043 / 書き足し :1587 | CollectionStore.swift:1532-1541, 1605、CollectionItemOpening.swift:68-71 | volumeUUID は fc79e543(2026-09-10)。モデル追加(2026-09-09)からその日までの行は nil で書き足し(Models/CollectionItem.swift:64-71) | A1 |
| SwiftData | CollectionItem.title | String。ファイル名(拡張子抜き)/フォルダ名 | ViewModels/CollectionStore.swift:1040, 1102-1104(itemTitle)/ 付け替え時に追従(Models/CollectionItem.swift:37-43) | 表示 | ― | A1 |
| SwiftData(削除済み) | FavoriteBook.bookID / bookmarkData / inodeNumber / volumeDeviceNumber / volumeUUID、FavoriteFolder | 2026-10-24 にモデルごと削除。古いストアには表が残っていて、軽量マイグレーションで落ちる | ― | ― | `git show 2dfb164a^:qooViewer/Models/FavoriteBook.swift`:21-62。App/QooViewerApp.swift:153-154、App/StoreSchemaGuard.swift:72-75 | A1 |

補足(A): `StoreSchemaGuard.generations` は世代番号 → スキーマ指紋(SHA-256)だけで、何を変えた世代かは書いていない(App/StoreSchemaGuard.swift:62-70)。古い版の形は `git log -S` で各属性の追加コミットを引いて埋めた。

## B. UserDefaults

| 種類 | 名前 | 値の形 | 作る所(file:line) | 読む所(file:line) | 古い版の形 | 証拠 |
|---|---|---|---|---|---|---|
| UserDefaults | `recentBookEntries` | Data = JSON `[{bookmark: Data, path: String, isDirectory: Bool}]`。bookmark は `.withSecurityScope`。path は記録時 = 開いた本の `sourceURL.path`、再検証後 = ブックマークを解いた URL の `.path`(繋がっていないボリュームの項目は確かめずに残す) | ViewModels/AppState.swift:1760 → ViewModels/RecentFilesStore.swift:205-232, 612-615 / 再検証 :737-765 | RecentFilesStore.swift:603-606, 620-631 | 旧形式 `recentBookBookmarks` から移した直後は path が `""`(:607-609) | A1 |
| UserDefaults | `recentBookBookmarks` | `[Data]`(ブックマークだけ)。**今も保存のたびに書く**(古い版へ戻したとき用) | ViewModels/RecentFilesStore.swift:617 | :608-609(新形式が無いときだけ) | これが旧形式 | A1 |
| UserDefaults | `qooViewer.lastActiveBookBookmark` | Data(セキュリティスコープ付きブックマーク) | Views/ContentView.swift:1517 → ViewModels/LastActiveBookStore.swift:38-58 | LastActiveBookStore.swift:88-100、Views/ContentView.swift:1076 | d5c0e92b(2026-07-27)から | A1 |
| UserDefaults | `qooViewer.grantedFolderBookmarks` | `[Data]`(フォルダのセキュリティスコープ付きブックマーク)。記録したパスはブックマークの `.pathKey` から読む | ViewModels/FolderAccessStore.swift:202-229, 257 | FolderAccessStore.swift:267-268, 345 | 初版(886cd5ac)から `[Data]`(`git show 886cd5ac:qooViewer/ViewModels/FolderAccessStore.swift`:75, 85, 106) | A1 |
| UserDefaults | `qooViewer.folderSettingBookmarks` | `[String: Data]` = パス → ブックマーク(`.withSecurityScope`)。鍵のパスはシークレットフォルダ・スマートライブラリの対象フォルダ・自動登録フォルダ(`App/AppStores.swift:513-518`)。動いた先は `MountTable.normalized(解いた URL の path)` | ViewModels/FolderSettingBookmarks.swift:27-49, 69-78 | FolderSettingBookmarks.swift:22-24, 51-63、App/AppStores.swift:360(同期フォルダの判定) | deec86e5(2026-09-22)から | A1 |
| UserDefaults | `qooViewer.secretFolders` | `[String]`。末尾 `/` 抜き。画面から足すと `standardizedFileURL.path`(:123-125)、`add(paths:)`・取り込みは末尾 `/` を落とすだけ(:127-134, 157-167)。比べるときは `/private` 抜き・NFC(:97-99) | ViewModels/SecretFolderStore.swift:175 | SecretFolderStore.swift:48 | 2026-10-03(a34fb451)に、メタデータの除外フォルダ(qooMeta settings.json の `excludedFolders`)から 1 度だけ移す(:184-195)。その除外フォルダは `MountTable.normalized(url.standardizedFileURL.path)`(`git show a2ddd1b5` の MetadataRulesStore.addExcludedFolder) | A1 |
| UserDefaults | `qooViewer.secretFolders.didMigrateLegacy` / `.migrationNoticePending` | Bool(移行済みの印) | ViewModels/SecretFolderStore.swift:190-191 | :185 | ― | A1 |
| UserDefaults | `qooViewer.smartLibrary.store` | Data = JSON `{shelves, folders: [{id, path}], pins}`。path = `MountTable.normalized(url.standardizedFileURL.path)`(画面から)、取り込みは `MountTable.normalized(path)` だけ | ViewModels/SmartLibraryStore.swift:182-188, 215-221 / 取り込み :103-110 / 付け替え :198-212 | SmartLibraryStore.swift:66-69 | a2ddd1b5(2026-09-21)から | A1 |
| UserDefaults | `qooViewer.fileBrowser.favoriteLocations` | Data = JSON `[{id: UUID, path: String}]`。path = `MountTable.normalized(standardizedFileURL.path)`(足す・取り込みとも) | ViewModels/FavoriteLocationStore.swift:48-56, 103-105, 158 / 取り込み :65-79 / 付け替え :135-145 | FavoriteLocationStore.swift:37-39 | 784fbd0b(2026-09-13)から同じ式 | A1 |
| UserDefaults | `qooViewer.fileBrowser.lastFolderPath` | String = 表示中のフォルダの `.path`、`""` = コンピュータ。シークレットウインドウは書かない | ViewModels/FileBrowserState.swift:1535-1539 | FileBrowserState.swift:1506-1512 | `/` で始まらない値(2026-12-05 まであった「最近の項目」の記録)はホームへ読み替え(:1510-1511) | A1 |
| UserDefaults | `qooViewer.pref.lastLibraryIOFolderBookmark` / `lastEpubExportFolderBookmark` / `lastPdfExportFolderBookmark` / `lastCbzExportFolderBookmark` / `fixedExportFolderBookmark.<形式>`、それぞれ `+ ".path"`・`+ ".panelDirectory"` | Data(フォルダのセキュリティスコープ付きブックマーク)+ String(選んだフォルダの `.path`、表示専用)+ String(パネルを閉じたときの場所の `.path`) | Services/LastUsedFolderMemory.swift:64-77 | :41-46, 56-58, 91-99, 125-127。鍵 :143-162 | 環境設定の書き出しから除く(Services/SettingsBackup.swift:52-58。鍵に `FolderBookmark` を含む) | A1 |
| UserDefaults | `qooViewer.fileBrowser.autoRename.rules` | Data = JSON `[AutoRenameRule]`。各 target: `path` = `AutoRename.canonicalPath`(`/System/Volumes/Data` 抜き・`/private/var|tmp|etc` の `/private` 抜き・末尾 `/` 抜き。URL からは `standardizedFileURL` を通してから)、`volumeUUID` = `MountTable.volumeIdentifier`、`bookmark` = **セキュリティスコープ無し**のブックマーク | Services/AutoRename/AutoRenameService.swift:399-405, 415-424 → ViewModels/AutoRenameStore.swift:194-203, 329-332 / 付け替え :80-92, 281-293 / 取り込み :123-141 | AutoRenameStore.swift:34-38 | 272dde6e(2026-09-15)から | A1 |
| UserDefaults | `qooViewer.fileBrowser.autoRename.excludedPaths` | `[String]`。`AutoRename.canonicalPath` | ViewModels/AutoRenameStore.swift:43-48 / 付け替え :55-70 | AutoRenameStore.swift:40 | 2bdbe01d(2026-09-16)から | A1 |
| UserDefaults | `qooViewer.fileBrowser.autoRename.activityLog` | Data = JSON `[Entry{folderPath: String, originalName, outcome, ruleNames, identity: FileIdentity?}]`。`FileIdentity` = lstat の `st_dev`・`st_ino`・作成日時(秒・ナノ秒) | ViewModels/AutoRenameStore.swift:391-413 ← Services/AutoRename/AutoRenameService.swift:893, 932, 950, 958 | AutoRenameStore.swift:381-388 | e0740cfd(2026-09-15)から。`FileIdentity` の定義 Services/FileOperations/FileOperationTypes.swift:165-179 | A1 |
| UserDefaults | `qooViewer.collections.booksChangedWhileLibraryDisabled` | `[String]` = bookID の一覧 | Services/CollectionCoverExtractor.swift:352-360 / 付け替え :377-381 | :287, 331-337 | 9ba4e90a(2026-09-21)から | A1 |

補足(B): `qooViewer.pref.*` のうちパス・ブックマークを持つのは上の `*FolderBookmark*` 系だけ(`"qooViewer.pref.[…]"` の文字列を grep して Folder/Path/Bookmark/URL/Book/File/Location/Recent/Last を含む鍵を確かめた)。`qooViewer.pref.fileBrowser.startupFavoriteID` は項目の UUID で、パスではない。テーブルの autosave 名・`qooViewer.welcome.selectedLibraryID` などは UUID か列の状態。

## C. アプリが書くファイル

| 種類 | 名前 | 値の形 | 作る所(file:line) | 読む所(file:line) | 古い版の形 | 証拠 |
|---|---|---|---|---|---|---|
| ファイル | `~/Library/Caches/<bundle id>/BookPageLists/<SHA256(bookID)>.json` | ファイル名 = bookID の SHA-256。中身 `Entry{rootPath (= url.path), fingerprint{modificationDate, fileSize}, pages[{sortKey, displayName, folderPath(本の直下からの相対), idSuffix, nestedPath, entryPath, …}], pageSizes{sortKey: [w,h]}, sourceProbe, schemaVersion}`。シークレットフォルダの本・`cachesPageList: false` では書かない | Services/BookLoader.swift:36, 88-94 → Services/BookPageListCache.swift:221-240, 267-300 | Services/BookPageListCache.swift:254-258、BookLoader.swift:294-297(`rootPath == url.path` を確かめて復元)、313 | 構造キャッシュの欄は Optional で古い JSON も読む(BookPageListCache.swift:44-47)。`currentSchemaVersion = 5`(:129) | A1 |
| ファイル | `~/Library/Caches/<bundle id>/PageThumbnails/<先頭2>/<SHA256(本の指紋 \0 PageRef.id)>.png` | 本の指紋 = `"bookID|更新日時|大きさ|コントラスト補正|最大辺[|pdf<世代>]"`。PageRef.id = `"<本のパス>#<エントリ>"` かフォルダの本ならページの絶対パス(BookLoader.swift:190, 453, 593, 700, 721) | Services/ThumbnailDiskCache.swift:104-108, 155-191 | 同 | ― | A1 |
| ファイル | `~/Library/Caches/<bundle id>/FileBrowserThumbnails/<先頭2>/<SHA256("世代|volume|inode|更新日時ns|大きさ[|variant]")>.jpg` | volume = `MountTable.volumeIdentifier`、inode・日時・大きさは **lstat**(リンクを辿らない)。variant はコレクション表紙のページなら `"shelfPage:<ページの鍵>"`、動画なら作り方の世代 | Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:10-50, 85-88 | 同 | `generation = 1`(:21) | A1 |
| ファイル | `~/Library/Application Support/<bundle id>/SmartLibrary/catalog.json` | `CachedCatalog{version: 2, roots: [String](= SmartLibraryStore の folders の path), books: [SmartBook{id = bookID(走査のパスを登録した綴りへ戻したもの), fileName, thumbnailKey: FileBrowserThumbnailKey, tags, …}], isTruncated}` | ViewModels/SmartLibraryCatalog.swift:359-361, 513-549 | :467-480(`version` と `roots` が今と同じときだけ使う) | version 1 は読まない(:458-459, 474)。2026-09-22 の 1 日だけ Caches/SmartLibrary にあり、起動時に消す(:192-197) | A1 |
| ファイル | `~/Library/Application Support/<bundle id>/MetadataCorpus/corpus.json` | `Record{version: 1, collectionBookIDs: [String](CollectionItem.bookID の写し), smartLibrary: {対象フォルダのパス: [bookID]}}` | ViewModels/MetadataCorpusStore.swift:62-82, 129-160 ← App/AppStores.swift:661、ViewModels/SmartLibraryCatalog.swift:403 / 付け替え MetadataCorpusStore.swift:103-127 | MetadataCorpusStore.swift:38-41, 167-170 | ― | A1 |
| ファイル | `~/Library/Application Support/<bundle id>/FileOperations/replace-backups.json` | `[{backupPath, targetPath}]` = それぞれ URL の `.path`(退避先 `.qooViewer-replace-<UUID>/<名前>` と戻す場所) | Services/FileOperations/ReplaceBackupJournal.swift:71-77, 199-215 | :182-190, recoverAll | ― | A1 |
| ファイル | `~/Library/Application Support/<bundle id>/qooMeta/settings.json` | `Stored{rulesDiff, stamps, excludedFolders: [String]}`。excludedFolders は**読むだけ**(シークレットフォルダへの移行用)。読めないときは隣に `settings.unreadable-<日時>.json` の写し | Services/QooMeta/MetadataRulesStore.swift:494-499 | :456-462 | excludedFolders は a2ddd1b5(2026-09-21)〜 a34fb451(2026-10-03)に書いた(形は B の `qooViewer.secretFolders` の行) | A1 |
| ファイル | `~/Library/Application Support/<bundle id>/qooMeta/drafts.json` | `[bookID: Draft]`。今は引き継ぐだけ(起動時に DB へ移して消す) | (書く経路は今は無く、2026-09-21〜22 の版が書いた) | Services/QooMeta/MetadataDraftStore.swift:24-39, migrate | 2026-09-21〜22 の版の形(MetadataDraftStore.swift:4-8) | A1 |

補足(C): 場所で鍵を作らないことを確かめたもの ―― `CollectionCovers/<itemID>.jpg`(Services/CollectionCoverStore.swift:5-6)、`CollectionCoverSources/<uuid>.jpg`(Services/CollectionCoverSourceStore.swift:5-6)、`CollectionTiles`(item の UUID から作る署名、Services/CollectionTileImageStore.swift:113-128)。

## D. 保存データの JSON(`QooLibraryExportFile`、formatVersion 7。Services/LibraryJSONSchema.swift:11-76)

| 種類 | 名前 | 値の形 | 作る所(file:line) | 読む所(file:line) | 古い版の形 | 証拠 |
|---|---|---|---|---|---|---|
| JSON | `bookmarks[]` | `{bookID, inodeNumber, volumeDeviceNumber, volumeUUID, bookmarks: [{page: ページの鍵, name}]}`。鍵の無い古い行は従来順で鍵へ直して書く | Services/LibraryImportExportService.swift:362-445(:416, 420) | :1321-1393。本を探す(識別子の一致するレイアウト→ブックマークのブックマーク、bookID のブックマーク→レイアウト、最後に記録したパス :275-292, 251-263)→ 読み込んだ `book.id` を bookID に(:1339)、page は PageKeyRelocation(:1376)。取り込んだ行はブックマーク(bookmarkData)を持たない | formatVersion 1 は bookID を鍵にした辞書で、読まない(LibraryJSONSchema.swift:12-15) | A1 |
| JSON | `layouts[]` | `{bookID, inode…, layout{readingDirection, forcedDisplayMode, pageOrder: [鍵], pages: {鍵: state}, rotations: {鍵: 0/90/180/270}}}`。カバーの指定・表紙・外部カバー・切る位置・コントラストは書かない | :446-510(識別子の無い行は今の識別子を求めて書き、DB にも書き足す :484-507) | :1397-(`book.id` :1413、鍵は PageKeyRelocation :1447) | rotations は 2026-11-23 から(LibraryJSONSchema.swift:339-341) | A1 |
| JSON | `metadata[]` | `{bookID, inode…, 値…}` | :205-218 | :963-1018。bookID = 見つけた URL の `.path`、無ければ JSON の bookID(:986)。本は読み込まない | ― | A1 |
| JSON | `readingStates[]` | `{bookID, inode…(BookLayoutSettings の行から), lastPageIndex, lastPageKey, recorded*, …}` | :149-190 | :882-944(:905, 908-910) | formatVersion 6(2026-09-23)から | A1 |
| JSON | `libraries[].collections[]` | `{autoFolderPath, autoFolderSyncs, books: [{bookID, inode…, volumeUUID, title, addedAt}]}`。ブックマーク・autoFolderVolume は書かない | :527-592(:554 は `autoFolderPath` をそのまま) | :1095-1280。本 = ブックマーク候補を解いた URL か記録パスで `makePendingItem`(:1048-1066)→ CollectionItem.bookID = その URL の `.path`。autoFolderPath は入れるものだけ `AutoFolder.canonicalBlocking`(:1128-1136)、同期は新しく作ったコレクションだけ(:1281-1292) | formatVersion 4 から。autoFolderPath は 2026-09-09、autoFolderSyncs は 2026-12-05 から(Optional) | A1 |
| JSON | `smartLibrary.folderPaths` | `[String]` | :195-203(:201) | :798 → ViewModels/SmartLibraryStore.swift:103-110(`MountTable.normalized` だけ。繋がっているローカルのボリュームで無いものは落とす) | formatVersion 6 | A1 |
| JSON | `fileBrowser.favoriteLocationPaths` / `startupFavoritePath` / `autoRenameRules` | `[String]` / String? / 規則(targets から bookmark・volumeUUID・confirmedSignature を落とす LibraryJSONSchema.swift:495-519) | :129-131 | :807-811, 837-838 → ViewModels/FavoriteLocationStore.swift:65-79, 90-95、ViewModels/AutoRenameStore.swift:123-141 | formatVersion 6。startupFavoritePath は 2026-10-04 から | A1 |
| JSON | `secretFolders` | `[String]` | :137 | :815-816 → ViewModels/SecretFolderStore.swift:157-167(足すだけ・末尾 `/` を落とすだけ) | formatVersion 7 | A1 |
| JSON | `settings.values` | `qooViewer.pref.*` とキー割り当て。`FolderBookmark` を含む鍵は除く | :136 → Services/SettingsBackup.swift:64-72 | :818 → SettingsBackup.swift:83-95 | formatVersion 6 | A1 |
| JSON | `favorites`(削除済み) | 2026-10-24 までの版が書いた。今は知らない鍵として読み飛ばす | ― | ― | LibraryJSONSchema.swift:37-40 | A1 |

## E. 登録の仕方ごとの「パスの作り方」(リンクで登録されたものとの互換を決める)

| 保存先 | 作り方 | 根拠 | 証拠 |
|---|---|---|---|
| bookID・CollectionItem.bookID・ページの鍵 | 開いた/渡された URL の `.path` のまま(リンクも `/private` もそのまま) | 共通の表 | A1 |
| スマートライブラリが見つけた本の bookID | 列挙のパスを、登録した対象フォルダの綴りへ戻す(`realpath` で起点を解き、列挙が解いた形で返したら起点の綴りに置き換え) | Services/SmartLibraryScanner.swift:52-63, 121, 130 | A1 |
| よく使う項目・スマートライブラリの対象フォルダ(画面から)・シークレットフォルダ(画面から)・旧メタデータ除外フォルダ | `MountTable.normalized(url.standardizedFileURL.path)` | FavoriteLocationStore.swift:103-105、SmartLibraryStore.swift:182-183、SecretFolderStore.swift:123-125 | A1 |
| スマートライブラリ・シークレットフォルダの取り込み/`add(paths:)` | `MountTable.normalized(path)` だけ | SmartLibraryStore.swift:105、SecretFolderStore.swift:127-134, 160 | A1 |
| 自動リネームの対象・除外 | `AutoRename.canonicalPath`(文字列処理だけ。`/System/Volumes/Data` と `/private` を外す) | Models/AutoRename.swift:225-237 | A1 |
| コレクションの自動登録フォルダ(現行) | `AutoFolder.canonicalBlocking`(リンクを辿る・ディスクの綴り。ネットワークの段で止める) | ViewModels/CollectionStore.swift:1338-1368 | A1 |
| 同(v1.90 以前に保存された行) | 選んだ URL の `.path` のまま | `git show ffa6d4b9^:qooViewer/ViewModels/CollectionStore.swift`:1309-1312 | A1 |
| ファイルブラウザの最後のフォルダ・書き出し先の `.path` | URL の `.path` のまま | FileBrowserState.swift:1538、LastUsedFolderMemory.swift:70 | A1 |
| 付け替え(アプリの中・外での移動) | 古い頭を新しい頭へ置き換え、末尾 `/` だけ落とす(作り方は登録時のまま直さない) | FileSystemChange.swift:85-96, 229-231 | A1 |
| フォルダの設定のブックマークの控え | 解いた URL の `.path` を `MountTable.normalized` | FolderSettingBookmarks.swift:61-62 | A1 |

## 数

- A. SwiftData: 27 行(うち削除済みモデル 1 行)
- B. UserDefaults: 15 行
- C. ファイル: 8 行
- D. 保存データの JSON: 10 行
- 共通の表 16 行、E. 作り方の表 10 行(A〜D の行の根拠をまとめたもの)

## 確かめられなかったこと(推測は書いていない)

1. `FileManager.enumerator(at:)`・`NSOpenPanel`・ドロップ・ブックマーク解決が返す URL の綴り(リンクを解くか、`/private` が付くか)は OS の振る舞いで、コードからは決まらない。docs/13 に enumerator の実測の記録(C)はあるが、パネル・ドロップ・ブックマーク解決は今回は見つけていない(測る対象 = §4 の B)。
2. 自動リネームの実行ログの `folderPath` の形: 走査の起点は `AutoRename.canonicalPath`(Services/AutoRename/AutoRenameScanning.swift:163)だが、配下のフォルダのパスの組み立ては追っていない。
3. `FileNodeIdentifier.current` が使う `attributesOfItem(atPath:)` が最後の成分のリンクを辿るか(OS の振る舞い)。
4. ファイルブラウザの表示中のフォルダ(`qooViewer.fileBrowser.lastFolderPath` の元)の綴りがどこから来るか(一覧・ツリー・「フォルダへ移動」の `onDiskSpelling` など)は追っていない。
5. `CollectionItem.bookID` を作る経路のうち、ドロップ・「本を追加」パネル・ファイルブラウザの右クリックの各入口が渡す URL の出どころは追っていない(`makePendingItems` に渡った URL の `.path` を使う所までは A1)。
6. 1.36 という版番号と 72a8a31c(2026-08-31)の対応は、コードの注記とコミットの日付からの対応づけで、タグとの照合はしていない。
