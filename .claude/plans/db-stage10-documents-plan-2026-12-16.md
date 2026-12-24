# DB 段 10: 文書の窓口

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | コンテナの中に永続化するファイル(丸ごとの文書・キャッシュ・画像)の読み書きを、文書の窓口 `DocumentFolder`(Services/Persistence/Documents.swift)に集める。機能が持つのは置き場(`DocumentFolder` の値)と文書の名前・`DocumentRef` だけで、コンテナの URL・`FileManager` の呼び出しを持たない。範囲は依頼者が 2026-12-16 に決めた①〜③(丸ごとの文書・置き場の求め方・キャッシュと画像)で、④の一時の作業ファイルは永続化ではないので外す(表 7) |
| 2 | 置き場は窓口が決める: Application Support・Caches の下の今の場所(名前・`<bundle id>` の段の有無・求められなかったときの倒し方)を変えずに、種類ごとの `static` で持つ。丸ごとの文書 5 つ(規則・下書き・コーパス・一覧・置き換えの記録)は名前も窓口が `DocumentRef` の `static` で宣言する。テストは `DocumentFolder(testRoot:)` で使い捨てのフォルダを渡す |
| 3 | 口は操作ごとに 1 つ(表 3)。機能ごとの口は作らない |
| 4 | コンテナの読み書きは FileIO の上で行う(主計画の段 10「FileIO に揃える」・R4・.claude/rules/concurrency-io-sandbox-localization.md:13-19)。今メインで同期に行う所(表紙の元画像を消す LayoutStore の 3 か所・環境設定のリセットの削除・下書きの移行の後の削除)と、協調スレッドプールで行う所(サムネイル・ページ一覧・表紙・タイルの読み書き)は FileIO の中へ移す。例外は起動時のメインの同期の読み込み(規則・下書き・コーパス。段 8 で依頼者が残すと決めた)と、起動の組み立てのストアの削除(ストアを開く前に終える必要がある) |
| 5 | メインの仕事・読み書きのスレッドが変わる所は、前後を同じテストで測り、結果をコミットメッセージに書く(CLAUDE.md): 表紙の元画像の削除と規則の保存(メインから外れる)、サムネイルの読み書き(協調スレッドプールから FileIO へ) |
| 6 | SwiftData のストアのファイル(消す・孤児の -wal/-shm を消す・書けるかの確かめ・世代の読み出し `StoreSchemaGuard`)と、コンテナ全体の使用量(`StorageUsageScanner` と、その置き場を組む `ResourceMonitorView.storageLocations`)と、全削除で消す置き場の一覧(`QooViewerApp.performPendingStoreResetIfNeeded` の既定値・`ResetDataSettingsView` の削除)は Services/Persistence/ へ移すか、窓口の口を使う |
| 7 | 見える振る舞い・保存データ(ファイルの場所と名前と中身)は変えない。変わる所は表 2 だけ |
| 8 | CI の台帳の材料で、fs-owners の「アプリ:」の行の持ち主が Services/Persistence/ のファイルと表 7 の範囲外だけであることを確かめる |
| 9 | コミットは段の中で 3 つに分ける: 窓口と丸ごとの文書 / キャッシュと画像と置き場を渡していた所 / ストアのファイル・使用量・全削除。表 2 の 2・3 は窓口と丸ごとの文書のコミットから分けて、その後の別のコミットにする |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(6fecf869 ―― 段 10 の前の main の取り込み ―― から --count で数える) | 実測(2026-12-16): 行 +773 −778(差 −5)・型の宣言 +10 −3(差 +7)・func +54 −43(差 +11)。型は窓口の 4 つ(`DocumentFolder`・`DocumentRef`・`DocumentEntry`・`DocumentSave`)と `RecordStoreFiles`(表 3)のほかに、`saveLatest` の頼み `SaveJob`・表紙の参照 `CoverImageResolver.OverrideSnapshot.ChosenImage`(保存した画像 `DocumentRef` と利用者の外の画像 URL の 2 つ)・FileIO の閉包から絵を返す箱 `DecodedImage`(3 か所で共通)、減ったのは `DiskCacheAccessStamp`。func は窓口の口 17 と `RecordStoreFiles` の 3 が増え、刈り込み 3・大きさの走査・置き場の求め方・最新だけを保存する繰り返し 3・読めない文書の控えが減った | 無し | 無し | 無し |
| 2 | 読めないメタデータの下書き(drafts.json、移行のときだけ読む)は `drafts.unreadable-<日時>.json` へ移し、元のファイルは無くなる | 同じ名前の写しを残し、元のファイルも残す(同じ中身の写しが既にあれば足さない ―― 規則の settings.json と同じ形)。ログは今と同じ | 保存データ(コンテナの qooMeta フォルダのファイル) | 無し(画面には出ない) | docs/06-persistence.md:27 |
| 3 | 読めない「置き換える」の退避の記録は `replace-backups.json.corrupt-<UUID>` へ移す | `replace-backups.unreadable-<日時>.json` の写しを残す(同じ中身なら足さない)。元のファイルは次の記録の書き込みで今と同じく上書き・空なら削除される | 保存データ(コンテナの FileOperations フォルダのファイル) | 無し(画面には出ない) | docs/06-persistence.md:21、docs/15-file-browser.md:2076 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| DocumentFolder | `nonisolated struct DocumentFolder: Hashable, Sendable`。置き場の種類ごとの `static`(求められなければ nil の型は `DocumentFolder?` ―― 今と同じ): `metadataRules`(Application Support/qooMeta。一時フォルダへ倒す)・`metadataCorpus`(Application Support/MetadataCorpus。nil)・`smartLibrary`(Application Support/SmartLibrary。nil)・`smartLibraryLegacyCache`(Caches/SmartLibrary。nil。消すだけ)・`fileOperations`(Application Support/FileOperations。一時フォルダへ倒す。テストのホストではプロセスごとの一時フォルダ)・`collectionCovers`・`collectionCoverSources`(Application Support/<bundle id>/…。`NSTemporaryDirectory()` へ倒す)・`collectionTiles`・`pageThumbnails`・`browserThumbnails`・`pageLists`(Caches/<bundle id>/…。nil)・`resetTargets`(全削除で消す置き場の一覧 ―― 今の `performPendingStoreResetIfNeeded` の既定値と同じ並び)。`init(testRoot: URL)` はテストの使い捨て |
| DocumentRef | `nonisolated struct DocumentRef: Hashable, Sendable { let folder: DocumentFolder; let name: String }`。丸ごとの文書の `static`: `metadataRules`(settings.json)・`metadataDrafts`(drafts.json)・`metadataCorpus`(corpus.json)・`smartLibraryCatalog`(catalog.json)・`replaceBackups`(replace-backups.json)。表紙の画像を置き場の外の機能へ渡す値にも使う(今の URL の代わり) |
| DocumentEntry | `nonisolated struct DocumentEntry: Sendable { let name: String; let bytes: Int; let modified: Date?; let isFolder: Bool }`(`bytes` はディスクの上で確保されている量 ―― 今の `DiskFootprint`) |
| DocumentSave | `nonisolated enum DocumentSave: Sendable { case write(Data), remove, keep }`(`saveLatest` の中身。`keep` は書かない) |
| read | `func read(_ name: String, mapped: Bool = false) -> Data?` |
| write | `func write(_ data: Data, as name: String, creatingFolders: Bool = true) throws`(原子的。`creatingFolders` が真なら書く前に親のフォルダを作る ―― 今の書き方。ページ一覧だけが偽) |
| remove | `func remove(_ name: String)` |
| removeAll | `func removeAll()`(置き場のフォルダごと消す) |
| create | `func create() throws`(置き場のフォルダを作る。ページのサムネイルとページ一覧が起動時と全部消した後に作る ―― 今と同じ) |
| exists | `func exists(_ name: String) -> Bool` |
| entries | `func entries(recursive: Bool = false) -> [DocumentEntry]` |
| move | `func move(_ name: String, to newName: String) throws`(表紙の元画像の孤児の隔離) |
| keepAside | `func keepAside(_ name: String) -> String?`(読めない文書の写しを隣に `<名前>.unreadable-<日時>.<拡張子>` で残し、その名前を返す。同じ中身の写しがあればその名前。写せなければ nil ―― 今の規則の `keepCopy` の形) |
| setModified | `func setModified(_ name: String, to date: Date) throws` |
| touchIfStale | `func touchIfStale(_ name: String, now: Date = Date())`(今の `DiskCacheAccessStamp.touchIfStale` を移す) |
| totalBytes | `func totalBytes(recursive: Bool = true) -> Int` |
| trim | `func trim(toFit maxTotalBytes: Int, recursive: Bool = true)`(超えていたら、日時の古いものから上限の 8 割まで消す ―― 今の 3 つの `trimIfNeeded` と同じ決まり) |
| imageSource | `func imageSource(_ name: String) -> CGImageSource?`(今の `CGImageSourceCreateWithURL` の 3 か所) |
| saveLatest | `func saveLatest(_ name: String, make: @escaping @Sendable () -> DocumentSave, done: (@Sendable (Error?) -> Void)? = nil)`(同じ文書の保存は走っている間に頼まれた最後の 1 つにまとめ、FileIO の上で 1 つずつ `make` を呼んで書く) |
| subfolder | `func subfolder(_ name: String) -> DocumentFolder`(`BookDiskCaches(directory:)` の 2 つの置き場) |
| deleteStoreFiles | `static func deleteStoreFiles(at storeURL: URL)`(`nonisolated enum RecordStoreFiles`、Services/Persistence/。`QooViewerApp` から移す) |
| removeOrphanedAuxiliaryStoreFiles | `static func removeOrphanedAuxiliaryStoreFiles(at storeURL: URL)`(同じ `RecordStoreFiles` へ移す) |
| storeFolderCannotBeWritten | `static func storeFolderCannotBeWritten(storeURL: URL) -> Bool`(同じ `RecordStoreFiles` へ移す) |
| StorageUsageScanner | Services/Persistence/ へ移す。`static var appLocations: Locations`(今の `ResourceMonitorView.storageLocations()` を移す) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 置き場の求め方 | 11 か所が各自で `FileManager.urls(for:)` を引く(下書きは規則の場所から作る)。求められないとき一時フォルダへ倒す(規則・置き換えの記録の 2)・`NSTemporaryDirectory()` へ倒す(表紙・表紙の元画像の 2)・nil で使わない(コーパス・一覧の Application Support の 2 と、Caches の 5) | 窓口が種類ごとに今の倒し方を持つ・一律に一時フォルダへ倒す | 0・7 | 窓口が種類ごとに今の倒し方を持つ | 無し |
| 丸ごとの文書の保存 | 規則(メインで中身を持ち、走っている間の頼みを 1 回にまとめ、書く直前にメインで符号化して FileIO で書く・失敗を知らせる)・コーパス(同じまとめ方で符号化も FileIO)・スマートライブラリの一覧(`Task.detached` の上で番号の最新だけを、前の中身と比べてから FileIO で書く・対象が空なら消す)。`saveLatest` では、規則は頼みのたびに値の写しを渡して符号化を FileIO で行い、一覧の比べる・消すは閉包が `DocumentSave` で返す | 窓口の `saveLatest`・機能ごとのまま | 0・0 | 窓口の `saveLatest` | 無し |
| 読めない文書の控え | 規則(隣へ `settings.unreadable-<日時>.json` を写し、同じ中身の写しがあれば足さない・写せなければ保存を止めて知らせる)・下書き(`drafts.unreadable-<日時>.json` へ移す・ログ)・置き換えの記録(`replace-backups.json.corrupt-<UUID>` へ移す) | 窓口の `keepAside` で規則の形に揃える・窓口の `keepAside` で下書きの形(移す)に揃える | 2・2 | 窓口の `keepAside` で規則の形に揃える | 2・3 |
| 刈り込み | ページのサムネイル(下の階層まで)・ページ一覧(直下だけ)・タイル(下の階層まで)。どれも日時の古いものから上限の 8 割まで。直下だけかは `trim` の引数 | 窓口の `trim`・機能ごとのまま | 0・0 | 窓口の `trim` | 無し |
| 使用量の走査 | ページのサムネイル・ファイルブラウザのサムネイル(下の階層まで)・ページ一覧・表紙の元画像(直下だけ)。どれも `DiskFootprint` で数える。直下だけかは `totalBytes` の引数 | 窓口の `totalBytes`・機能ごとのまま | 0・0 | 窓口の `totalBytes` | 無し |
| 全部消す | フォルダごと消す(5)・消してから空のフォルダを作り直す(ページ一覧 ―― 作り直さないとリソースモニタのページ一覧の行が「0」ではなく「—」になる。StorageUsageScanner.swift:178・ResourceMonitorView.swift:1325) | 窓口の `removeAll` とページ一覧だけ `create`・窓口の `removeAll` だけ | 0・1 | 窓口の `removeAll` とページ一覧だけ `create` | 無し |
| 書き込みの前のフォルダ作り | 毎回作ってから書く(サムネイル 2・表紙・元画像・タイル・規則・コーパス・一覧・記録)・作らない(ページ一覧 ―― 外から消されると起動し直すまで書けない) | 窓口の `write` の `creatingFolders`・いつも作る | 0・1 | 窓口の `write` の `creatingFolders` | 無し |
| 画像の読み出し | `CGImageSourceCreateWithURL`(ページのサムネイル・表紙・タイル)・`Data(contentsOf:)` から復号(ファイルブラウザのサムネイル・表紙の元画像) | 窓口の `imageSource` と `read`・全部 `read` から復号する | 0・3 | 窓口の `imageSource` と `read` | 無し |
| 置き場の外へ表紙の画像を渡す | URL を渡す: `coverStore.url(for:)`(ファイルブラウザのサムネイル・表紙の分離の移行)・`coverSourceStore.url(forFileName:)`(`OverrideSnapshot.imageFileURL`・書き出しの zip・同じ画像かの比べ)。書き出し用の外部の画像は利用者のファイルなので URL のまま | `DocumentRef` を渡す・URL を渡すまま | 0・0 | `DocumentRef` を渡す | 無し |
| 読み書きのスレッド | FileIO(コーパス・一覧・規則の保存・元画像の取り込み・ファイルブラウザのサムネイルの全部消す)・協調スレッドプール(サムネイル 2・ページ一覧・表紙・タイルの読み書き)・メインの同期(元画像の削除 3・リセットの削除・下書きの移行の後の削除・起動の読み込み) | FileIO の上(起動の読み込みとストアの削除は今のまま)・呼んだスレッドのまま | 0・0 | FileIO の上(起動の読み込みとストアの削除は今のまま) | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/Documents.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/Documents.swift | DocumentFolder |
| qooViewer/Services/Persistence/Documents.swift | DocumentRef |
| qooViewer/Services/Persistence/Documents.swift | DocumentEntry |
| qooViewer/Services/Persistence/Documents.swift | DocumentSave |
| qooViewer/Services/Persistence/Documents.swift | init |
| qooViewer/Services/Persistence/Documents.swift | metadataRules |
| qooViewer/Services/Persistence/Documents.swift | metadataDrafts |
| qooViewer/Services/Persistence/Documents.swift | metadataCorpus |
| qooViewer/Services/Persistence/Documents.swift | smartLibrary |
| qooViewer/Services/Persistence/Documents.swift | smartLibraryCatalog |
| qooViewer/Services/Persistence/Documents.swift | smartLibraryLegacyCache |
| qooViewer/Services/Persistence/Documents.swift | fileOperations |
| qooViewer/Services/Persistence/Documents.swift | replaceBackups |
| qooViewer/Services/Persistence/Documents.swift | collectionCovers |
| qooViewer/Services/Persistence/Documents.swift | collectionCoverSources |
| qooViewer/Services/Persistence/Documents.swift | collectionTiles |
| qooViewer/Services/Persistence/Documents.swift | pageThumbnails |
| qooViewer/Services/Persistence/Documents.swift | browserThumbnails |
| qooViewer/Services/Persistence/Documents.swift | pageLists |
| qooViewer/Services/Persistence/Documents.swift | resetTargets |
| qooViewer/Services/Persistence/Documents.swift | read |
| qooViewer/Services/Persistence/Documents.swift | write |
| qooViewer/Services/Persistence/Documents.swift | remove |
| qooViewer/Services/Persistence/Documents.swift | removeAll |
| qooViewer/Services/Persistence/Documents.swift | create |
| qooViewer/Services/Persistence/Documents.swift | exists |
| qooViewer/Services/Persistence/Documents.swift | entries |
| qooViewer/Services/Persistence/Documents.swift | move |
| qooViewer/Services/Persistence/Documents.swift | keepAside |
| qooViewer/Services/Persistence/Documents.swift | setModified |
| qooViewer/Services/Persistence/Documents.swift | touchIfStale |
| qooViewer/Services/Persistence/Documents.swift | totalBytes |
| qooViewer/Services/Persistence/Documents.swift | trim |
| qooViewer/Services/Persistence/Documents.swift | imageSource |
| qooViewer/Services/Persistence/Documents.swift | saveLatest |
| qooViewer/Services/Persistence/Documents.swift | subfolder |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | deleteStoreFiles |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | removeOrphanedAuxiliaryStoreFiles |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | storeFolderCannotBeWritten |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | appLocations |
| qooViewer/Services/CoverImageResolver.swift | (ファイルの先頭) |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | (ファイルの先頭) |
| qooViewer/Services/ShelfCoverArchive.swift | (ファイルの先頭) |
| qooViewer/App/AppStoresDependencies.swift | (ファイルの先頭) |
| qooViewer/Services/CollectionCoverStore.swift | document |
| qooViewer/Services/CollectionCoverSourceStore.swift | document |
| qooViewerTests/DocumentsTests.swift | 窓口のテストを足す(新) |
| qooViewerTests/DocumentsTimingTests.swift | 前後の計測を足す(新) |
| .github/workflows/build.yml | (ファイルの先頭) |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | (ファイルの先頭) |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | export |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | reload |
| qooViewer/Services/Persistence/Documents.swift | DecodedImage |
| qooViewer/Services/Persistence/Documents.swift | image |
| qooViewerTests/AppStoresWiringTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/CollectionCoverSourceStoreTests.swift | 置き場の渡し方の書き換えと、async になった保存を待つ |
| qooViewerTests/CollectionCoverStoreTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/CollectionStageFiveTimingTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/CollectionStoreTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/CollectionTileImageStoreTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/CoverImageResolverTests.swift | `OverrideSnapshot.imageFileURL` を `chosenImage` に書き換え |
| qooViewerTests/DataUndoTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/DiskCacheInjectionTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/DiskCacheTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/FileBrowser/FileBrowserNameEditingTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/FileOperations/ReplaceBackupJournalTests.swift | 読めない記録の写しの期待値(表 2 の 3)と、記録の場所を `.testFile` で渡す |
| qooViewerTests/ImageOrientationExportTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/LayoutStoreTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/LibraryFeatureToggleTests.swift | `MetadataCorpusStore(url:)` を `(document:)` に書き換え |
| qooViewerTests/MetadataDraftStoreTests.swift | 読めない下書きの写しの期待値(表 2 の 2)と、移行の後の削除を eventually で待つ |
| qooViewerTests/MetadataGeneratorTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/MetadataRulesStoreTests.swift | 置き場の渡し方の書き換えと、FileIO へ移した保存を eventually で待つ |
| qooViewerTests/MetadataWorkspaceTests.swift | 置き場の渡し方の書き換えと、FileIO へ移した保存を eventually で待つ |
| qooViewerTests/PageRotationTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/PortDrivenFlowTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/SecretFolderTests.swift | `MetadataCorpusStore(url:)` を `(document:)` に書き換え |
| qooViewerTests/ShelfCoverArchiveTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/ShelfCoverImportTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/ShelfCoverSeparationTests.swift | 置き場の渡し方の書き換えと、FileIO へ移した削除を eventually で待つ |
| qooViewerTests/SmartLibraryTagsTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/SmartLibraryTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/StackNestPageLoaderTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/StorePersistenceTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/StoreRecoveryTests.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/Support/AppStoresHarness.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/Support/DocumentTesting.swift | テストの口 `DocumentRef.testFile`・`fileURLForTesting`(新) |
| qooViewerTests/Support/InMemoryLibrary.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewerTests/Support/MetadataGeneratorSupport.swift | `MetadataCorpusStore(url:)` を `(document:)` に書き換え |
| qooViewerTests/Support/ViewerHarness.swift | 置き場を `DocumentFolder(testRoot:)`・`DocumentRef` で渡す形へ書き換え(期待値は変えない) |
| qooViewer/App/QooViewerApp.swift | metadataAndSmartLibraryFolders |
| qooViewer/App/QooViewerApp.swift | modelContainer |
| qooViewer/Services/BookPageListCache.swift | directory |
| qooViewer/Services/BookPageListCache.swift | directoryURL |
| qooViewer/Services/BookPageListCache.swift | entryName |
| qooViewer/Services/BookPageListCache.swift | folder |
| qooViewer/Services/BookPageListCache.swift | init |
| qooViewer/Services/BookPageListCache.swift | makeDefaultFolder |
| qooViewer/Services/BookPageListCache.swift | read |
| qooViewer/Services/BookPageListCache.swift | write |
| qooViewer/Services/CollectionCoverSourceStore.swift | directory |
| qooViewer/Services/CollectionCoverSourceStore.swift | folder |
| qooViewer/Services/CollectionCoverSourceStore.swift | init |
| qooViewer/Services/CollectionCoverSourceStore.swift | inspectAndStore |
| qooViewer/Services/CollectionCoverSourceStore.swift | quarantined |
| qooViewer/Services/CollectionCoverStore.swift | directory |
| qooViewer/Services/CollectionCoverStore.swift | folder |
| qooViewer/Services/CollectionCoverStore.swift | init |
| qooViewer/Services/CollectionTileImageStore.swift | composeAndWrite |
| qooViewer/Services/CollectionTileImageStore.swift | directory |
| qooViewer/Services/CollectionTileImageStore.swift | entryName |
| qooViewer/Services/CollectionTileImageStore.swift | folder |
| qooViewer/Services/CollectionTileImageStore.swift | image |
| qooViewer/Services/CollectionTileImageStore.swift | jpegData |
| qooViewer/Services/CollectionTileImageStore.swift | pruneAndTrim |
| qooViewer/Services/CollectionTileImageStore.swift | removeAll |
| qooViewer/Services/CoverImageResolver.swift | init |
| qooViewer/Services/CoverImageResolver.swift | resolved |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | bytesAvailableForWarming |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | directory |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | entryName |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | folder |
| qooViewer/Services/FileOperations/ReplaceBackupJournal.swift | document |
| qooViewer/Services/FileOperations/ReplaceBackupJournal.swift | init |
| qooViewer/Services/FileOperations/ReplaceBackupJournal.swift | storageURL |
| qooViewer/Services/FileOperations/TrashAvailability.swift | moveIntoTrash |
| qooViewer/Services/Persistence/Documents.swift | accessStampRefreshInterval |
| qooViewer/Services/Persistence/Documents.swift | add |
| qooViewer/Services/Persistence/Documents.swift | applicationSupport |
| qooViewer/Services/Persistence/Documents.swift | applicationSupportWithBundle |
| qooViewer/Services/Persistence/Documents.swift | bundleID |
| qooViewer/Services/Persistence/Documents.swift | bytes |
| qooViewer/Services/Persistence/Documents.swift | caches |
| qooViewer/Services/Persistence/Documents.swift | cachesWithBundle |
| qooViewer/Services/Persistence/Documents.swift | entryKeys |
| qooViewer/Services/Persistence/Documents.swift | fileExtension |
| qooViewer/Services/Persistence/Documents.swift | folder |
| qooViewer/Services/Persistence/Documents.swift | hash |
| qooViewer/Services/Persistence/Documents.swift | isFolder |
| qooViewer/Services/Persistence/Documents.swift | location |
| qooViewer/Services/Persistence/Documents.swift | modified |
| qooViewer/Services/Persistence/Documents.swift | name |
| qooViewer/Services/Persistence/Documents.swift | relative |
| qooViewer/Services/Persistence/Documents.swift | run |
| qooViewer/Services/Persistence/Documents.swift | saving |
| qooViewer/Services/Persistence/Documents.swift | url |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | bucket |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | bytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | collectionCoverBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | collectionCoverSourceBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | collectionTileBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | comparablePath |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | containerBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | databaseBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | databaseSize |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | directory |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | directorySize |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | fileBrowserThumbnailCacheBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | isExistingDirectory |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | metadataCorpusBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | metadataRulesBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | namedBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | nestedTemporaryBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | nestedTemporaryFileCount |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | otherBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | pageListCacheBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | preferencesBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | resourceKeys |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | scan |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | scannedAt |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | sessionTemporaryBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | sessionTemporaryFileCount |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | size |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | sizeKeys |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | smartLibraryCatalogBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | splitTemporary |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | stagedFileExtension |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | stagedTemporaryBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | stagedTemporaryFileCount |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | staleTemporaryBytes |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | staleTemporaryEntries |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | staleTemporaryEntryCount |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | thumbnailCacheBytes |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | currentGeneration |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | currentHashes |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | defaultsKey |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | fingerprint |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | generations |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | recordOpened |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | recordedGeneration |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | retiredEntityNames |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | storeHashes |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | verdict |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | document |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | url |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | document |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | init |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | legacyPreset |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | needsSave |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | saving |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | takeDataToSave |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | url |
| qooViewer/Services/ThumbnailDiskCache.swift | configure |
| qooViewer/Services/ThumbnailDiskCache.swift | directory |
| qooViewer/Services/ThumbnailDiskCache.swift | entryName |
| qooViewer/Services/ThumbnailDiskCache.swift | folder |
| qooViewer/Services/ThumbnailDiskCache.swift | makeDefaultFolder |
| qooViewer/Services/ThumbnailDiskCache.swift | refreshInterval |
| qooViewer/Services/ThumbnailDiskCache.swift | removeAll |
| qooViewer/ViewModels/CoverOverrideController.swift | coverPreviewImage |
| qooViewer/ViewModels/MetadataCorpusStore.swift | document |
| qooViewer/ViewModels/MetadataCorpusStore.swift | init |
| qooViewer/ViewModels/MetadataCorpusStore.swift | needsSave |
| qooViewer/ViewModels/MetadataCorpusStore.swift | saving |
| qooViewer/ViewModels/MetadataCorpusStore.swift | takeRecordToSave |
| qooViewer/ViewModels/MetadataCorpusStore.swift | url |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | cacheURL |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | catalogDocument |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | pendingSaves |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | saveFinished |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | saveSequence |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | saveWaiters |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | saving |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | waitForPendingSaves |
| qooViewer/Views/ResourceMonitorView.swift | storageScanLoop |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| DocumentFolder | placesKeepTheirPaths(種類ごとの置き場の場所と倒し方が main の求め方と同じ ―― Application Support・Caches・`<bundle id>` の段・テストのホストの置き換えの記録・`resetTargets` の並び) | CI |
| DocumentRef | coverReferenceReadsTheStoredImage(表紙の元画像を保存して `DocumentRef` で読むと同じ中身。丸ごとの文書の `static` の名前が main と同じ) | CI |
| DocumentEntry | entriesListNamesSizesAndDates(直下と下の階層の一覧に名前・大きさ・日時・フォルダかが出る) | CI |
| DocumentSave | saveLatestKeepsOnlyTheLastAndCanSkipOrRemove(`write`・`keep`・`remove` の 3 つ) | CI |
| read | roundTripsAndRemoves(書いた中身が読め、`mapped` でも同じ) | CI |
| write | roundTripsAndRemoves(`creatingFolders` が真なら無い親を作って書き、偽なら書けずに投げる) | CI |
| remove | roundTripsAndRemoves(消した文書は nil) | CI |
| removeAll | roundTripsAndRemoves(置き場ごと消える)と既存の removeAllClearsTheDirectory・removingEverythingClearsTheDirectory | CI |
| create | roundTripsAndRemoves(空の置き場ができる) | CI |
| exists | roundTripsAndRemoves | CI |
| entries | entriesListNamesSizesAndDates | CI |
| move | orphansAreQuarantinedNotDeleted(既存、CollectionCoverSourceStoreTests) | CI |
| keepAside | keepAsideKeepsOneCopyPerContent(写しの名前の形・同じ中身で 2 回呼んでも 1 つ・写せないと nil)と既存の unreadableFileIsKeptAside・corruptRecordIsPreserved | CI |
| setModified | quarantineIsPurgedAfterTheRetention(既存、CollectionCoverSourceStoreTests) | CI |
| touchIfStale | touchRefreshesOnlyStaleStamps(1 時間より新しい日時は動かさず、古い日時は今にする) | CI |
| totalBytes | entriesListNamesSizesAndDates(合計が一覧の和)と既存の aMissingDirectoryIsNilAndAnEmptyOneIsZero・theBreakdownAddsUpToTheContainer | CI |
| trim | trimKeepsTheNewestWithinEightTenths(直下だけ・下の階層まで)と既存の trimmingDropsTheOldestFilesFirst | CI |
| imageSource | aStoredThumbnailComesBack(既存、DiskCacheTests)と aCoverCanBeWrittenReadBackAndRemoved(既存、CollectionCoverStoreTests) | CI |
| saveLatest | saveLatestKeepsOnlyTheLastAndCanSkipOrRemove(走っている間の 10 回の頼みで書くのは最初と最後だけ、`make` は FileIO の上で呼ばれ、`done` に失敗が届く)と既存の rulesSaveOffTheMainThread・anUnchangedListIsNotRewritten・cachedCatalogRoundTrips | CI |
| subfolder | thumbnailsRoundTripThroughInjectedDiskCache(既存、DiskCacheInjectionTests) | CI |
| deleteStoreFiles | deletingTheStoreRemovesAllThreeFiles(既存) | CI |
| removeOrphanedAuxiliaryStoreFiles | orphanedAuxiliaryFilesAreRemovedOnlyWithoutTheStore(既存) | CI |
| storeFolderCannotBeWritten | storeFolderWritabilityIsChecked(既存) | CI |
| StorageUsageScanner | theBreakdownAddsUpToTheContainer(既存)と appLocationsMatchTheFolders(`appLocations` の各置き場が `DocumentFolder` の場所と同じ) | CI |
| 置き場の求め方 | placesKeepTheirPaths | CI |
| 丸ごとの文書の保存 | saveLatestKeepsOnlyTheLastAndCanSkipOrRemove(既存の anUnmountedRootDoesNotOverwriteTheSavedList・smartLibraryRoundTrip・relocatesAndPersists) | CI |
| 読めない文書の控え | keepAsideKeepsOneCopyPerContent(と既存の unreadableFileIsKeptAside・corruptRecordIsPreserved。どちらも写しの名前と元のファイルが残る形に期待値を直す ―― 表 2 の 2・3) | CI |
| 刈り込み | trimKeepsTheNewestWithinEightTenths(既存の trimmingDropsTheOldestFilesFirst・onlyTheNewestSheetsPerCollectionSurvive) | CI |
| 使用量の走査 | entriesListNamesSizesAndDates(既存の theBreakdownAddsUpToTheContainer) | CI |
| 全部消す | pageListsComeBackEmptyAfterRemovingAll(ページ一覧を全部消した後も置き場があり、使用量が 0 で、書いて読める) | CI |
| 書き込みの前のフォルダ作り | roundTripsAndRemoves(`creatingFolders` の真偽) | CI |
| 画像の読み出し | aStoredThumbnailComesBack(aCoverCanBeWrittenReadBackAndRemoved(既存)) | CI |
| 置き場の外へ表紙の画像を渡す | coverReferenceReadsTheStoredImage(既存の providerUsesShelfCoverOverrideForUnregisteredBooks・onlyChosenImagesAreExportedVerbatim・upgradeFrom1_54KeepsTheMigratedCovers) | CI |
| 読み書きのスレッド | documentWorkLeavesTheMainActorFree(DocumentsTimingTests。表紙の元画像 1,000 枚の削除と規則の 1,000 回の保存の間のメインの最大の隙間、時間は合否にせず添付と標準出力へ)と cacheReadsThroughFileIO(DocumentsTimingTests。サムネイル 5,000 枚の書き込みと読み出しの時間、同じく添付へ) | CI |
| 1 | roundTripsAndRemoves(数は --count。振る舞いはテストで確かめない) | CI |
| 2 | unreadableFileIsKeptAside(既存、MetadataDraftStoreTests。写しが残り元のファイルも残る形に期待値を直す) | CI |
| 3 | corruptRecordIsPreserved(既存、ReplaceBackupJournalTests。写しの名前の形を直す) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | ④ 一時の作業ファイル(書庫を読むための一時ファイル `ArchiveReading`・`ZipArchiveReader`・`RarArchiveReader`・`SevenZipArchiveReader`・`CentralDirectoryZipReader`、入れ子の書庫 `NestedArchiveResolver`、ネットワークの写し `StagedFileSource`・`TemporaryFileStore`、一時の写し `TemporaryCopyRegistry`、表紙の zip を組む作業 `ShelfCoverArchive.write` の一時ファイル) | 依頼者 2026-12-16「つまり、dbではないんだよね。であれば、推奨でよい」。使い終わるかアプリを終えると消え、書庫のライブラリがパスでしか受け取らない(fs-owners の「(一時)」の行) |
| 範囲外 | Debug の制御口のファイル(`DebugControlPort`。一時フォルダの受け渡し) | Debug だけの検証の口で、保存データではない(DebugControlPort.swift:14・43) |
| 範囲外 | qooMeta の同梱の規則(`BuiltIn.swift` など、バンドルの中) | 読むだけのアプリの同梱物で、コンテナの保存ではない |
| 範囲外 | ページ一覧の指紋 `Fingerprint.current(for:)`・置き換えの記録の `presence`・`removeHolderIfEmpty` | どれも利用者のファイル(本・退避した項目)を見るもので、コンテナの中ではない(BookPageListCache.swift:146、ReplaceBackupJournal.swift:160-176) |
| 台帳の漏れ | fs-owners の `DiffPane`(規則の書き出し・読み込み)の行が「アプリ:qooMeta の規則」と判定されていた。2026-12-16 に「選択」へ直し、CI 49735897129 の材料で差 0 を確かめた | `DiffPane` が読み書きするのは利用者がパネルで選んだファイルだけ(RulesEditorView.swift:1427-1460)。同じファイルの `MetadataRulesStore` の行の判定を写した誤り |
| 根拠を求められた判断 | 起動時のメインの同期の読み込み(規則・下書き・コーパス)と、全削除の予約の実行(`performPendingStoreResetIfNeeded`。起動の組み立てと `applicationWillTerminate` の 2 か所。置き場 9 つの `removeAll`・置き換えの記録の `remove`・`RecordStoreFiles`)は FileIO へ移さない | 段 8 の表 7 の 1 行目を依頼者が見送り、corpus.json・settings.json の起動の読み込みも残すと決めた(主計画「## 引き継ぎ」段 8 の項)。ストアの削除はストアを開く前に終える必要があり、起動の組み立ての中で順に行う。終了時は終了より先に消し終える必要がある(QooViewerApp.swift の `applicationWillTerminate` のコメント「Task.detachedへ逃がすと、終了のほうが先に進んで走らないことがある」)。どちらも main でメインの同期 |
| 根拠を求められた判断 | 保存の形式(JSON のファイル 5 つ・画像のファイル・キャッシュ)は変えない | 主計画「### 3. DB の構成」の表で、settings.json・catalog.json は形を変えず文書の窓口へ、corpus.json は段 11(S3)で行へ移すと決めてある(主計画:122-124)。キャッシュと画像は作り直せる写しか、利用者の画像の複製で、行へ移す理由が無い |
| 根拠を求められた判断 | 提案 §6.5 の「文書の名前(`DocumentID`)ごと」を、置き場と名前の組(`DocumentRef`)にする | 丸ごとの文書 5 つは `DocumentRef` の `static` で宣言する。キャッシュと画像の名前は中身から計算する(ハッシュ・UUID)ので、前もって宣言できない |
| 根拠を求められた判断 | 窓口の口が 20 になる | 置き換えるのは機能が直に呼ぶ `FileManager`・`Data(contentsOf:)`・`write(to:)`・`CGImageSourceCreateWithURL` の呼び出し(台帳の FS の層、範囲の 20 ファイルで約 630)。口は操作の種類ごとに 1 つで、機能ごとの口は無い |
| 見送り | SwiftData のストアの場所(`QooViewerApp.modelConfiguration.url`)を `DocumentFolder` へ入れない | SwiftData が自分で決める場所で、ストアを作るのは行の窓口の組み立て(QooViewerApp)。この段はストアのファイルを触る関数を Services/Persistence/ へ移すだけ(表 1 の 6) |
| 見送り | 表紙の分離の一度きりの移行(`CollectionCoverExtractor.migrateShelfCoverSeparationIfNeeded`、2026-09-11)の写し(`CollectionCoverSourceStore.storeCopy`)は、今と同じく起動時のメインで同期に読み書きする | 済み印(`qooViewer.collections.shelfCoverSeparation`)の立った利用者では走らない。移行は `LayoutStore.migrateCoverSeparation` の同期の閉包の中で写しの名前を返す形で、FileIO へ移すには移行の形を変える必要がある(この段は置き場の渡し方だけを書き換えた: CollectionCoverExtractor.swift:948-955) |
| 根拠を求められた判断 | 規則の保存 `MetadataRulesStore.save()` の 1 回あたりのメインの時間が増えた(1,000 回で 0.00018 秒 → 0.020 秒) | 以前の `save()` は印を立てるだけで、符号化は後の Task の中でメインで行っていた(計測のテストはその分を数えない)。今は値の写しを作って `saveLatest` へ渡し(1 回 約 20 マイクロ秒)、符号化は FileIO の上。保存は利用者の 1 回の編集で 1 回 |
