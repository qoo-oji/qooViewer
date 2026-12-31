# 06. 永続化 ―― 何をどこに保存するか

## 一覧

| 何 | どこ | 担当 | 寿命・上限 |
|---|---|---|---|
| 読書位置(最後のページ・見開き/単ページ・読み方向・表示モード)+指紋 | SwiftData `BookReadingState` | 行の窓口 `Records`(値は `ReadingStateRow`。2026-12-14 の段 1、下の「行の窓口」) | 環境設定「データを保持する本の数」(既定 500 冊)を超えたら古い順に自動削除。保存データの書き出しに入る(2026-09-23 → [08](08-export-and-import.md#2026-09-23-に足した-4-カテゴリ)) |
| ブックマーク | SwiftData `Bookmark` | 行の窓口 `Records`(値は `BookmarkRow`。2026-12-14 の段 2)を `BookmarkStore` / `ViewerViewModel` が使う | 無制限(自動削除しない) |
| レイアウト(本全体) | SwiftData `BookLayoutSettings` | 行の窓口 `Records`(値は `BookLayoutRow`。2026-12-14 の段 3)を `LayoutStore` が使う | 無制限 |
| レイアウト(ページ単位) | SwiftData `PageLayoutOverride` | 行の窓口 `Records`(値は `PageLayoutRow`。段 3)を `LayoutStore` が使う | 無制限 |
| ページごとの画像の向き | SwiftData `PageRotationOverride`(2026-11-23、`StoreSchemaGuard` の世代 6) | 行の窓口 `Records`(値は `PageRotationRow`。段 3)を `LayoutStore` が使う | 無制限 |
| (お気に入り) | **2026-10-24 に機能ごと削除** | ―― | 改善要望5で入り口を閉じたまま使わなくなったので、利用者の判断でモデル(`FavoriteBook` / `FavoriteFolder`)・ストア・ウインドウ・JSON の節をすべて消した。既存のストアからは SwiftData の軽量マイグレーションが表ごと落とす(`StoreSchemaGuard` の世代 5。削除したエンティティの名前は `retiredEntityNames` に並べ、「知らない表 = 新しいアプリのストア」の判定から外す)。設定の 4 つのキーは起動時に消し、保存データの JSON にも入れない(`AppPreferences.retiredFavoritesKeys` の 1 か所に書き、`SettingsBackup.excludedKeys` もそれを読む ―― 2 か所に書くと片方だけ直して控えから書き戻しうる) |
| 書誌メタデータ | SwiftData `BookMetadata` | 行の窓口 `Records`(値は `BookMetadataRow`。2026-12-14 の段 4)を `BookMetadataStore` が使う | 無制限 |
| コレクショングループ / コレクション / その中の本(2026-12-05 までの UI 名は「ライブラリ / コレクション」。型名はそのまま) | SwiftData `BookLibrary` / `BookCollection` / `CollectionItem` | 行の窓口 `Records`(値は `LibraryRow` / `CollectionRow` / `CollectionItemRow`。2026-12-15 の段 5)を `CollectionStore` が使う | 無制限。コレクショングループは必ず1つ以上(既定のグループは名前を持たず表示言語で組み立てる。以前の既定名「ライブラリ」「Library」のままの行も既定として拾い直す)。`BookCollection.autoFolderSyncs`(自動登録フォルダと同期するか。2026-12-05、既定 false、`StoreSchemaGuard` の世代 7。開き直しても残ることは `StorePersistenceTests`)。→ [14](14-library-collections.md) |
| コレクション表紙(表示用) | `~/Library/Application Support/<bundle id>/CollectionCovers/<itemID>.jpg` | `CollectionCoverStore` | **キャッシュではない**(消えると登録した本を全冊読み直す)。長辺768px。上限も自動削除も無し。行と一緒に消す。起動時に孤児を掃除 |
| コレクション表紙(元画像) | `~/Library/Application Support/<bundle id>/CollectionCoverSources/<uuid>.jpg` | `CollectionCoverSourceStore` | 利用者が「ファイルを選ぶ…」で指定した画像の複製(長辺1536px)。**作り直せない**(元ファイルは捨てられているかもしれない)。`BookLayoutSettings.shelfCoverImageFileName` から参照し、起動時に孤児を掃除 |
| ホームの表示の状態 | UserDefaults(`qooViewer.welcome.*`) | `WelcomeLibraryState` | 選択中のコレクショングループ・並び順2つ・大きさ2つ・ホームのモード(本棚 / ファイルブラウザ / スマートライブラリ)・インスペクタの出し入れと幅・**左ペインの幅**(`qooViewer.welcome.leftPaneWidth`。2026-12-05 から、ファイルブラウザ・スマートライブラリ・コレクションの 3 つの画面で共通の 1 つの値。200〜480pt、既定 220pt。最初の値は以前のファイルブラウザの幅 `qooViewer.fileBrowser.treeWidth` を 1 度だけ引き継ぐ)。`qooViewer.pref.*` ではないので「初期設定に戻す」の対象外で保存データ JSON にも入らない、全削除では消える |
| ファイルブラウザの表示の状態 | UserDefaults(`qooViewer.fileBrowser.*`、リストの列の幅と並びは `NSTableView … qooViewer.fileBrowser.list`) | `FileBrowserState` | 表示形式・アイコンの大きさ・隠したリストの列・最後に表示したフォルダ(パスだけ)・一括リネームの前回の入力(JSON)。左ペインの幅は 2026-12-05 に上の行(`qooViewer.welcome.leftPaneWidth`)へ移った(`FileBrowserState.treeWidth` と `SmartLibraryViewState.sidebarWidth` は削除)。後ろの 2 つはシークレットウインドウでは書かない。「初期設定に戻す」の対象外。並べ替えの基準と向きはサイドパネルのフォルダブラウザと共通の `qooViewer.pref.folderBrowserSortKey` / `…Direction`。→ [15](15-file-browser.md#保存するもの) |
| よく使う項目 | UserDefaults(`qooViewer.fileBrowser.favoriteLocations`、JSON) | `FavoriteLocationStore` | パスだけ(読む権限は `FolderAccessStore`)。上限なし。保存データの書き出しに入る(2026-09-23 → [08](08-export-and-import.md#2026-09-23-に足した-4-カテゴリ))。読めなかった JSON は鍵の名前に `.unreadable-<日時>` を付けた鍵へ写してから空で始める(2026-12-16、段 9 の I13 → 「UserDefaults のストア」) |
| 自動リネームの規則・除外・実行ログ | UserDefaults(`qooViewer.fileBrowser.autoRename.rules` JSON / `.excludedPaths` 配列 / `.activityLog` JSON) | `AutoRenameStore` / `AutoRenameActivityLog` | 規則 20・規則ごとの対象 20・除外 2000・ログ 500。対象はパス・ボリュームの UUID・**セキュリティスコープの無い**ブックマーク(移動の提案用)を持ち、読む権限は `FolderAccessStore`。SwiftData ではないので世代は増えない。「初期設定に戻す」の対象外、全削除では消える。**保存データの書き出しには規則と対象が入る**(2026-09-23。ボリュームの UUID・ブックマーク・確認の印は落とす → [08](08-export-and-import.md#2026-09-23-に足した-4-カテゴリ))。→ [15](15-file-browser.md#自動リネーム2026-09-15ユーザー要望)。規則の読めなかった JSON は鍵の名前に `.unreadable-<日時>` を付けた鍵へ写してから空で始める(2026-12-16、段 9 の I13 → 「UserDefaults のストア」) |
| 「置き換える」の退避の記録 | コンテナの `Application Support/FileOperations/replace-backups.json` | `ReplaceBackupJournal` | **1.94 までの版が、置き換えの途中で落ちて残した記録だけ**(2026-12-26 から新しい記録は作らない)。次の起動で `ReplaceBackupRecovery` が戻し、片付いたら消す(空ならファイルごと)。読めなかった記録は隣に `replace-backups.unreadable-<日時>.json` の写しを残す(同じ中身なら足さない。2026-12-16、段 10 ―― 以前は `.corrupt-<UUID>` へ移していた)。「すべてのデータを削除」で消える(終了時。→ [15](15-file-browser.md#保存するもの)) |
| 環境設定 | UserDefaults(`qooViewer.pref.*`) | `AppPreferences` | 保存データの書き出しに入る(2026-09-23。キーは接頭辞で拾う → [08](08-export-and-import.md#2026-09-23-に足した-4-カテゴリ)) |
| 履歴 | SwiftData `RecentBook`(行の窓口 `Records`、値は `RecentBookRow`。開いた時刻・パス・フォルダかどうか。2026-12-16 の段 11、`StoreSchemaGuard` の世代 10 ―― 以前は UserDefaults の `recentBookEntries`。起動の移し替え `BookListMigration` が表が空のときだけ移して元の鍵と旧 `recentBookBookmarks` を消す。パスの無い v1.20 より前の形の行は移さない)+ ブックマークは項目の記録(`ItemRecords` の札 `.history`。2026-12-13 から) | `RecentFilesStore` | 環境設定「履歴の保存件数」(既定 30)。行のパスはアプリの中・外で見つけた移動に付いていく(`BookRecordRelocator.apply` が窓口の `rekeyBooks` で。履歴の手がかりの記録も同じ計画で `ItemRecords.rekey` が動かす。一覧は付け替えの知らせ `BookRelocationNotice` で作り直す)。**保存データの書き出しには入らない**(アクセス権と同じ理由)。件数を下げると取り消せない形で切り詰めるので、スライダーは離したときの値だけを当て(`SettingsSlider(commitsOnRelease:)`)、吹き出しで「すぐ消えて戻せない」と言う(2026-10-04 の監査 ST-6、決定 15(a)。以前はドラッグの途中で通り過ぎた値で切り詰めた) |
| フォルダのアクセス権 | UserDefaults(`qooViewer.grantedFolderBookmarks`) | `FolderAccessStore` | 全削除でも残す。**保存データの書き出しには入らない**(書き出した端末でしか意味を持たないブックマーク) |
| 最後に開いていた本 | UserDefaults(`qooViewer.lastActiveBookPath`)+ ブックマークは項目の記録(札 `.lastBook`。2026-12-13 まではブックマークだけを `qooViewer.lastActiveBookBookmark` に持っていた ―― 次に記録するまで読む) | `LastActiveBookStore` | 1件。パスは移動に付いていく(`relocate(using:)`) |
| キー・マウスの割り当て | UserDefaults(JSON、`*.v1` キー) | `KeyBindingStore` | 保存データの書き出しに入る(2026-09-23。環境設定と同じカテゴリ) |
| メタデータの規則 | Application Support/qooMeta/settings.json | `MetadataRulesStore` | 以前の除外フォルダ(`excludedFolders`)は読むだけで、起動時に 1 度だけシークレットフォルダへ移して空にする。保存は FileSystem の上で 1 つずつ、そのときの最新の中身だけ(段 11 までの corpus.json と同じ形。段 8 ―― 以前はメインで同期に書いていた)。終了では書き終わりを最長 2 秒待つ(`waitForSavesAtTermination`。規則の窓の打ちかけの数は終了の知らせで当たる。2027-01-01) |
| シークレットフォルダ | UserDefaults(`qooViewer.secretFolders`、パスの配列。移行の印 `qooViewer.secretFolders.didMigrateLegacy` / 知らせの印 `…migrationNoticePending`) | `SecretFolderStore` | **`qooViewer.pref.*` には置かない**(「初期設定に戻す」で黙って消えると記録が再開する)。保存データの書き出しには「環境設定」のカテゴリと一緒に入る(取り込みは足すだけ。→ [08](08-export-and-import.md#シークレットフォルダformatversion-7)) |
| メタデータの下書き(ロックしていない値) | Application Support/qooMeta/drafts.json | `MetadataDraftStore` | 移行のときだけ読む。読めなかったファイルは隣に `drafts.unreadable-<日時>.json` の写しを残し(同じ中身の写しがあれば足さない)、元のファイルも残す(2026-12-16、段 10 ―― 規則の settings.json と同じ形。以前は写しへ移して元を無くしていた) |
| スマートライブラリ(対象フォルダ・スマートコレクション・ピン留め) | UserDefaults(JSON、`qooViewer.smartLibrary.store`) | `SmartLibraryStore` | 保存データの書き出しに入る(2026-09-23。対象フォルダはパスだけ)。読めなかった JSON は鍵の名前に `.unreadable-<日時>` を付けた鍵へ写してから空で始める(2026-12-16、段 9 の I13 → 「UserDefaults のストア」) |
| スマートライブラリの前回の一覧(写し。消えても集め直せる) | Application Support/SmartLibrary/catalog.json | `SmartLibraryCatalog` | ― |
| メタデータ生成の母体の記録(コレクション・スマートライブラリの本のパス。写し) | SwiftData `CorpusBook`(行の窓口 `Records`、値は `CorpusBookRow`。本ごとに 1 行で、コレクションの本・スマートライブラリの本・探した対象フォルダの印を持つ。2026-12-16 の段 11 ―― 以前は Application Support/MetadataCorpus/corpus.json。起動の移し替えが表に無い本の行だけを足してファイルを消す ―― 2026-12-18 まで表が空のときだけ移していた) | `MetadataCorpusStore` | 「すべてのデータを削除」で消える(2026-09-23 の 3 回目の監査の中 11 まで残っていた)。付け替えは `BookRecordRelocator.apply`、ゴミ箱へ送った・消した本を外すのは `AppStores.fileSystemChangeSubscription`、外した対象フォルダの本は読みから除き、行は起動の片付け(`dropSmartLibraryBooks`)で消す |
| フォルダ選択パネルの前回位置・固定の保存先 | UserDefaults(パス)+ 固定の保存先のブックマークだけ項目の記録(札 `.exportFolder`) | `LastUsedFolderMemory` | パネルの前回位置はパスだけ(以前はブックマークも書いていたが、読む所が無かった。起動時に消す) |
| 環境設定で最後に開いていた画面 | UserDefaults | `SettingsNavigator.selectedPaneDefaultsKey` | ― |
| コレクションのタイル | `~/Library/Caches/<bundle id>/CollectionTiles/<collectionID>-<署名>.jpg` | `CollectionTileImageStore` | **カバーから作り直せるキャッシュ**。上限 128MB、超えたら古いものから(調べる間隔は書き足した量で決める。`DiskCacheBudget` ―― ほかのディスクのキャッシュと同じ。2026-12-28 までは枚数)。1コレクションにつき新しい2枚まで。起動時に孤児を掃除 |
| サムネイル | `~/Library/Caches/...` | `ThumbnailDiskCache` | 既定 OFF、上限 200MB |
| ファイルブラウザの絵 | `~/Library/Caches/<bundle id>/FileBrowserThumbnails/<2 文字>/<鍵のハッシュ>.jpg` | `FileBrowserThumbnailDiskCache` | **既定 ON**、上限 200MB(環境設定「キャッシュ」)。鍵はボリューム + inode + 更新日時 + サイズ(→ [15](15-file-browser.md#サムネイル段階-7a7b2026-09-14)) |
| 本の構造とページ寸法 | `~/Library/Caches/...` | `BookPageListCache` | 環境設定「キャッシュ」で削除 |
| 入れ子書庫の一時ファイル | コンテナの `tmp/<pid>/` | `TemporaryFileStore` | 本を閉じる/起動時の掃除で消える |

すべての本ごとのデータの鍵は **bookID = パス文字列**です。パスが変わっても追従できるように、
項目ごとの記録(`ItemRecord`)が inode 番号とボリュームの識別(`FileNodeIdentifier`)とブックマークを持ちます(下記)。

## 行の窓口(`Records`、2026-12-14)

保存データの行を読み書きする共通の口(`Services/Persistence/`。計画は .claude/plans/db-commonization-plan-2026-12-14.md)。
段 1 で読書位置(`BookReadingState`)、段 2 でブックマーク(`Bookmark`)、段 3 でレイアウトの 3 つの表(`BookLayoutSettings`・
`PageLayoutOverride`・`PageRotationOverride`)、段 4 で書誌メタデータ(`BookMetadata`)、段 5 でコレクションの 3 つの表(`BookLibrary`・
`BookCollection`・`CollectionItem`)、段 6 で同定の記録(`ItemRecord`。読み書きするのは `ItemRecords` だけ)を移し、段 11 で本ごとの 3 つの一覧
(履歴 `RecentBook`・ライブラリ機能が OFF の間に表紙の指定が変わった本 `CoverRedoBook`・メタデータ生成の母体の記録 `CorpusBook`。どれも
以前は UserDefaults か corpus.json)を表として足した(移し替えは窓口の中の `BookListMigration`、きっかけは `AppStores` の組み立ての 1 か所)。

- 機能が見るのは値の型(`ReadingStateRow` / `BookmarkRow` / `BookLayoutRow` / `PageLayoutRow` / `PageRotationRow` / `BookMetadataRow` /
  `LibraryRow` / `CollectionRow` / `CollectionItemRow` / `RecentBookRow` / `CoverRedoRow` / `CorpusBookRow`)と `Records` の口(`rows` / `all` / `allIfReadable` / `row` / `insert` / `update` /
  `delete` / `release` / `eraseBooks` / `rekeyBooks` / `waitForWrites`)だけ。移した表の `@Model` を窓口の外で読み書きしない(写しが古くなる)。
- アプリに 1 つ(`AppStores.records`。画面は `\.records`、テストは `InMemoryLibrary.records`)。
- **実行者**(段 8、2026-12-16): モデルと `ModelContext` は窓口の実行者(`RecordExecutor`)だけが持ち、専用の直列のキューの上で作って使う。
  窓口は値の写しを直してから、書き込みを実行者へ順に送る(どのウインドウの書き込みも 1 本の列に並び、書いた順にモデルへ書かれる)。
  保存はメインの外で走り、メインは待たない。メインが待つのは、表を最初に読むとき(読むのは実行者)・`legacyAnchors`・`waitForWrites`
  だけ(最初に読むときは、実行者に先に送った仕事が済むのも待つ)。`@ModelActor` は使わない(試作でメインで走った)。
  テストがモデルを直に組み・読むときは `withStoreContextForTesting`(実行者の上で同じコンテキストを渡す。テストは
  `InMemoryLibrary.storeContext`)。
- 写し: 表ごとに最初に使うときに全行を 1 度だけ読み、以後の読みは写しから。`#Predicate` は使わない(規約 3)。
- 本ごと・ページごとに 1 行の表は、`insert` が同じ鍵の行を書き換えて 1 行に保つ(2026-12-15、段 R。呼ぶ側が足す前に引き忘れても
  行は増えない)。
- どの表も、読めなかった回(SwiftData の取得の失敗)は行を足さない(足すと、読めるようになった後に同じ鍵の行が重なる ―― 計画の I17)。
  親を持つ表の行は、親の表を読めなかった回は足さず、親も付け替えない(親につながらない子が保存される・写しと保存の親が食い違う)。自前の id を持つ表に写しに在る id の行を足しても、
  モデルは作らない(同じ id のモデルが 2 つ保存され、次の起動でどちらが残るかが読む順で決まる)。
  「読めない」と「行が無い」を分けたい所(孤児の表紙・札の掃除・移行)は `allIfReadable` / `isReadable` で確かめる(読めなければ何も消さない)。
  元を消す移行(`BookListMigration`・下書きの移行・同定の記録の移行)は、表か旧列を読めなかった回と、移した行を保存できなかった回は元を残し、
  次の起動でやり直す。記録の片付け(`ItemRecords.keep`)は、札の鍵を持つ表(`Owner.keyTables`)か記録の表を読めなかった回は何もしない
  (2026-12-17 のレビュー、計画 .claude/plans/review-fixes-2026-12-17.md。以前は読めなかった表を「行が 0」として元を消し、札を外していた)。
- 保存に失敗した回は、変更を文脈に残したまま false を返し、次の保存がもう一度書く(写しは書いた値のまま)。読めない回と保存の失敗は
  テストで起こせる: `Records(container:faults:)` に `RecordFaults`(表の名前ごとの取得の失敗・保存の失敗)を渡す(テストは
  `InMemoryLibrary(faults:)`。`RecordsFaultTests`、2026-12-17)。アプリは `.none` で、判定の閉包を呼ぶだけ。
- 行は値なので、**操作の後に手元の写しを読んでも書き換えは見えない**。操作の結果を読むときは id で引き直す(ストアの
  `library(withID:)` / `collection(withID:)` / `item(withID:)`、テストは `CollectionStore.current(_:)`)。ストアの操作は渡された行を
  id でしか使わず、今の行を引き直してから書く(2026-12-15、段 5。最初の書き換えではテストの 59 か所が操作の後の写しを読んでいた)。
- 親を持つ表(`ChildRow`: コレクション ← グループ、本 ← コレクション)は、窓口が親ごとにまとめて親の子の並びへつなぎ・外す
  (1 行ずつだと逆向きの配列を毎回書き直す)。親の子は `rows(_:parent:)` で引く。親を消すと子と孫は削除の連鎖で消え、写しからも外す。
  `release(_:)` は表の写しを手放す(コレクション機能を OFF にしたとき)。
- 書くのは変わった欄だけ(同じ行を 2 つのウインドウが別々の欄で直しても、互いの欄を書き戻さない)。**書き込みと保存は窓口の中で組**:
  書く口は、書いたメインの処理の 1 回が終わったところで保存を 1 回、実行者へ送る(メインのキューへの予約。同じ処理の中で 1 万行書いても
  保存は 1 回)。機能は保存を呼ばない ―― 以前は `deferred` の書き込みと呼ぶ側の `flush()`・各ストアの `save()`・`ItemRecords.save()`・
  ビューアの読書位置の 0.4 秒の予約・実行者の 15 秒後の保存に分かれ、書いたら保存されるかを呼び出し元までたどらないと言えなかった
  (2026-12-16、依頼者の判断。計画 .claude/plans/db-stage8-executor-plan-2026-12-16.md の表 7)。保存を送るだけで待たない。`await` を
  またぐ処理は、`await` の前と後で保存が分かれる。ページ送りは 1 回ごとに保存する(デバウンスはメインで保存していた頃に画像の更新を
  遅らせないためのもので、保存はもうメインの外 ―― 1,000 回のページ送りでメインが書き込みの口に使う時間 0.0037 秒 → 0.0032 秒)。
- 保存を待つのは、保存できたかを使う所(元を消す移行は失敗なら元を残す・表紙の分離の移行の済み印)と、終了
  (`applicationWillTerminate` が `finishWritesBeforeTermination` で、終了の時に書く所(画面は `onFinishingWrites`。書きかけのメタデータ・タグ、コレクションの設定など)に
  `Records.willFinishWritesNotification` で書かせてから、残った仕事と保存を待つ。終了の時に書く所は `NSApplication.willTerminateNotification`
  を受けない ―― 保存を待つ AppDelegate より後に呼ばれ、書いた行の保存の予約が回らないまま終わる。2026-12-17 のレビュー)とテストだけ
  (`waitForWrites()`。保存できたか、保存するものが無ければ true)。
- `rekeyBooks` は移った先に渡した表のどれかで行があれば、どの表も動かさない(一緒に動く表のまとまりで決める。段 3 で表ごとから替えた
  ―― 以前の `LayoutStore` の 3 つの表の和と同じ)。フォルダの本のページの鍵も書き換え(行が自分の鍵の欄を書き換える ――
  `RecordRow.relocatePageKeys`。本の設定は並び `pageOrderOverride` の鍵も)、ファイル名から作った題を持つ行は題も新しいファイル名にする
  (`RecordRow.relocateTitle`。コレクションの本だけ。題の作り方は本の名前の決まり 1 つ `BookFileName.displayName` ―― 2026-12-18 まではフォルダの本だけ向き `directoryBookIDs` で作り方が変わった)、更新日は進めない(以前のアプリの中の移動と同じ。開いたときの
  付け替えで更新日を今にするのはストアの側 ―― 下の「移動・リネームへの追従」)。見るのは組に出てくる本の行だけ(表の全行を回らない ―― 段 7。動かす行の id は先に本の索引から取り出す ―― 残したまま 1 行ずつ動かすと、1 冊のページ数の 2 乗になる。2026-12-28)。いくつもの元が同じ行き先へ向かうとき、本ごとに何行も持つ表
  だけのまとまり(ブックマーク)は全部を動かし(以前の開いたときのブックマークの付け替えと同じ)、1 行の表を含むまとまりは名前の順で最初の 1 つだけ。
- 本ごとに何行かは表が宣言する(`RecordRow.rowsPerBook`: 本ごとに 1 行 ―― 読書位置・本のレイアウトの設定・メタデータ、ページごとに 1 行 ――
  ページ単位のレイアウト・画像の向き、何行も ―― ブックマーク)。`rows(bookID:)` はその本の行を全部、読み込み・作った順に返す。
  **1 冊に多くの行を足すときは、配列にまとめて `insert` を 1 回呼ぶ**(ページごとに 1 行の重なりは、まとめて足すときは鍵の表を 1 回だけ作って
  確かめ、1 行ずつなら足すたびにその本の行を見比べる。1 万ページで 9.7 秒 → 0.09 秒。2026-12-28)。
- 付け替えの行き先の行が譲ってよい行(`RecordRow.yieldsToRelocatedRow`。今はメタデータのファイル名の読みだけの行)で、元の行が
  譲らない行なら、行き先の行を消してから付け替える(段 4。以前のメタデータのストアが自分でしていた置き換えと同じ決まり)。`rekeyBooks` は実際に動かした組を返す。
- レイアウト: `LayoutStore` は写しを持たず窓口を通す。操作の中の書き込みは窓口がその回の終わりに 1 回保存する
  (以前と同じく操作 1 回に 1 回)。保存の失敗は窓口が記録する(以前の `lastSaveErrorMessage` は読む所が無かったので外した)。
  ビューアは本の設定を持たず、読むたびに `LayoutStore` から引く(以前は生きたモデルを持っていたので書いた直後の値が見えていた。
  値を持つと知らせで読み直すまで古い値が残る)。
- ブックマーク: 画面・取り消しの控えはブックマーク自身の id(`BookmarkRow.id`。窓口の `RecordID` とは別)で指し、書く・消す・控える前に
  窓口の今の行を引き直す(シートやサイドパネルが持つ値は古いことがある)。行は値なので、以前 `@Model` の観察で届いていた書き込み
  (鍵の付け替え漏れの直し・番号の振り直し)も `.bookmarksDidChange` を出す。振り直しの知らせには
  `SavedDataChange.renumberedOnly` を付け、ビューアは読み飛ばす(番号は各ビューアが自分の並びと鍵から求めるので
  読み直す要が無く、並びの違う 2 つのビューアが知らせ合うと振り直しを書き合って止まらない)。
- メタデータ: `BookMetadataStore` は全件の写しを持たず窓口を通す。書かなくなった旧列(ブックマーク・識別子)は値の型が書かないので残る。
  保存データの JSON の書き出しの識別子は、ほかの項目と同じく同定の記録から読む(段 6。段 4〜5 は旧列の識別子を値の型の読みだけの欄で
  持っていた)。
- 同定の記録(段 6、2026-12-15): `ItemRecords` は窓口の表 `ItemRecordRow` の上で動き、`ModelContext` を持たない。鍵と iノードは窓口の
  欄の索引(`Records.rows(_:where:equals:)`。最初に引いたときに作り、足す・直す・消すで保つ)で引く。記録だけが変わった回も、
  ほかの書き込みと同じく窓口がその回の終わりに保存する(段 5 までは記録が窓口の外で、ストアがコンテキストを直に保存していた)。
  記録の表を読めなかった回は記録を足さない(ほかの表と同じ I17)。4 つの表の旧列からの移行は、窓口の `legacyAnchors(of:)` が旧列の値だけを
  返す(移行のほかに旧列を読む所は無い)。4 つのストア・`BookRecordRelocator`・`ViewerViewModel` は記録のためだけに持っていた
  `modelContext` を外した。
  **記録の札を持つ 4 つの表(レイアウト・ブックマーク・メタデータ・コレクションの本)の行は、窓口の `insert(_:anchors:)` で作る**(段 8、
  2026-12-16): 窓口が行を足すのと同じ所でその本の記録へ表の札(`OwnedRow.owner`)を付け、手がかり(メインの外で求めた
  `BookRowAnchors`。無ければ nil で札だけ)を入れる。手がかりの無い `insert(_:)` は札を持たない表(`UnownedRow`)にしか使えない ――
  以前は行を作る所がそれぞれ `register` を呼び、取り消し(⌘Z)で戻した行は呼んでいなかった。行を作らずに記録だけを書く所
  (本の行の無い設定の札)は今も `ItemRecords` を直に呼ぶ。
  窓口の写しは全行の全部の列を値の型へ写すので、5 万行ではストアの init が約 0.8 秒長くなる(以前は起動の 2 秒後のメタデータ生成が
  同じだけ読んでいた。起動の流れ全体の差は約 +0.2 秒。利用者の判断で受け入れた ―― 計画の「段 4 の中身」。段 8 で読むのは実行者に
  なったが、最初の窓の前にメインが読み終えるまで待つ形は残した ―― 窓を隠してメインを止めない形は依頼者の判断で見送り、段 8 の計画の表 7)。

## 文書の窓口(`DocumentFolder`、2026-12-16)

コンテナの中に永続化するファイル ―― 丸ごとの文書(規則・下書き・コーパス・スマートライブラリの一覧・置き換えの記録)、キャッシュ
(ページと絵のサムネイル・ページ一覧・タイル)、画像(コレクション表紙・その元画像)―― は `Services/Persistence/Documents.swift` の
文書の窓口を通して読み書きする(DB 段 10。計画 `.claude/plans/db-stage10-documents-plan-2026-12-16.md`)。

- 機能が持つのは置き場(`DocumentFolder` の `static`)と名前・`DocumentRef` だけで、コンテナの URL も `FileManager` も持たない。
  置き場の場所(Application Support・Caches・`<bundle id>` の段・求められなかったときの倒し方)は窓口が種類ごとに決め、以前と同じ。
  テストは `DocumentFolder(testRoot:)` で使い捨てのフォルダを渡す。
- 口は操作ごとに 1 つ: `read`・`write`(原子的。`creatingFolders`)・`remove`・`removeAll`・`create`・`exists`・`entries`・`move`・
  `keepAside`(読めない文書の写し `<名前>.unreadable-<日時>.<拡張子>`、同じ中身なら足さない)・`setModified`・`touchIfStale`(1 時間より
  古いときだけ日時を今に)・`totalBytes`・`trim`(上限を超えたら古いものから 8 割まで)・`imageSource`・`saveLatest`(同じ文書の保存は
  走っている間の最後の頼みにまとめて FileSystem の上で書く)・`subfolder`。
- 口は同期で、**`FileSystem.run` の中から呼ぶ**。例外は、ストアを開く所だけ: 開く前の 3 つ ―― 起動の全削除の予約の実行(`QooViewerApp.performPendingStoreResetIfNeeded`)、`RecordStoreFiles.removeOrphanedAuxiliaryStoreFiles`、新しい版のストアかの確かめの `StoreSchemaGuard.storeHashes` ―― と、開けなかったときの 2 つ ―― 書けるかの確かめ `RecordStoreFiles.storeFolderCannotBeWritten`(出すダイアログを決める)と、消して作り直す前の `deleteStoreFiles`(ストアはこの後でないと開けず、開けないと画面を出せない ―― 要求 Q41、2026-12-17)。
  それまでの例外(起動時の規則・下書き・コーパスの読み込み、表紙の分離の移行、本のキャッシュの置き場を作る所、終了の片付け)は、ファイルシステムの窓口の段 1(2026-12-17)でメインの外へ移した。使う所は読み終える・移し終えるのを待つ(規則 `MetadataRulesStore.waitUntilLoaded`・`isLoaded` ―― 規則の設定の窓は読み終えるまで待ちの表示、ホームのインスペクタのメタデータの欄は読み終えてから読み込み(それまで淡色)、読み終える前の規則の変更はストアが断る、下書き・コーパス `AppStores.launchPreparation`、表紙 `CollectionCoverExtractor.waitUntilPrepared`、キャッシュの置き場は最初に書くときに作る)。終了の片付けはメインの外で行い、メインは 10 秒まで待つ(過ぎたら予約を残して次の起動でやり直す ―― `QooViewerApp.cleanUpAtTermination`)。
  例外は `FileSystem.onCurrentThread` で包み、包まずにメインで呼ぶと Debug のアプリ(テストのホストの外)が止まる(`assert`。
  2026-12-17 ―― CI の起動の確かめ `scripts/ci/smoke-control-port.py` が Debug のアプリを動かすので、決まりの外れが CI で分かる。テストは
  窓口を直にメインから呼ぶので、テストのホストでは確かめない)。
- 置き場の外の機能へ表紙の画像を渡すときは URL ではなく `DocumentRef`(`CoverImageResolver.OverrideSnapshot.chosenImage`・書き出しの
  zip・ファイルブラウザのサムネイル)。利用者が選んだ外の画像だけは URL のまま(`.external`)。
- 範囲外: 書庫を読むための一時ファイル・ネットワークの写し・一時の写し(使い終わると消え、ライブラリがパスでしか受け取らない)。

## SwiftData の使い方 ―― 踏んだ落とし穴と規約

`QooViewerApp.modelContainer` が1つの `ModelContainer` を作り、**行の窓口の実行者が持つ 1 つのコンテキストを全ストアが共有**します
(段 8、2026-12-16。それまでは `mainContext` を全ストアと `@Environment(\.modelContext)` が共有していた。アプリは `mainContext` も
`.modelContainer`・`.modelContext` も使わない)。

1. **`ModelContext` を増やさない。** 以前、ストアごとにコンテキストを分けていたところ、一方の
   コンテキストのオブジェクトへの更新・削除がもう一方に反映されず、静かに失敗していた。
2. **`@Attribute(.unique)` を付けない。** 同じコンテキストへ短時間に複数回 `insert()+save()`
   すると、一意制約を持つエンティティの upsert 処理が原因と思われる形で**既存の無関係な行が
   消える**不具合があった(1ページ目を設定した直後に2ページ目を設定すると1ページ目の設定が
   消える、と再現)。一意性はストア側が insert 前に既存行を確認して保証している。
   `Bookmark.id` / `CollectionItem.id` のように毎回 `UUID()` を新規生成するだけのものも同様。
3. **`#Predicate` で絞り込まない。** `#Predicate<BookReadingState> { $0.bookID == bookID }` の
   ような絞り込みが、レイアウト変更直後などに**0件を誤って返す**ことが実機で確認された
   (キャプチャしたローカル変数名がモデルのプロパティ名と同名なのが関係している可能性が高い)。
   全件を読んで Swift 側で引く(写しは行の窓口が持つ ―― 上の「行の窓口」)。
4. **後から属性を追加するときは、宣言時のデフォルト値を必ず付ける**(`var updatedAt: Date = Date()`)。
   無いと、その属性が無かった頃のデータを開く際に「Validation error missing attribute values
   on mandatory destination attribute」で起動できなくなる(当時のお気に入りの `updatedAt` で実際に踏んだ)。
   スキーマの変更はライトウェイトマイグレーションで済む範囲に留める。
5. **永続化属性の名前を変えない・消さない。** `BookLayoutSettings.hasEpubLayoutLock`(未使用)、
   `Bookmark.isEpubDerived`(PDF のアウトライン由来にも使う)は、意味が変わったが名前を変えると
   マイグレーションになるためそのまま。例外は**まだリリースしていない列**だけ(誰のストアにも値が無い):
   同期フォルダのボリュームの以前の列 `BookCollection.autoFolderVolume` は 2026-12-17 に外した(世代 11。同期フォルダは未リリースで
   互換を持たない ―― 依頼者 2026-12-16)。
6. `@Model` の型(`BookLibrary` / `CollectionItem` など)に `Identifiable` を付けない(付けると MainActor 自動分離の
   影響で `PersistentModel` に適合しないというビルドエラー)。`ForEach(..., id: \.id)` で使う。
7. 保存の失敗は、行の窓口が統合ログ(カテゴリ `Records`)に残す(Console.app で追える)。
8. **ストアが開けないときの復旧**: `modelContainer` の生成に失敗すると、起動時に「保存データを
   削除して作り直すか」を尋ねる `NSAlert` を出す。削除は `pendingStoreResetDefaultsKey` を立てて
   **終了時/次回起動時に**、SwiftData の実ファイル(sqlite + -wal/-shm)を `FileManager` で消す
   (開いている接続が無い時点で行うため)。
9. **削除済みオブジェクトへ書かない。** 窓口(`Records`)へ移した表は、窓口が行を値で渡し、書き込みを行の id で受ける。
   消えた id への書き込みは何もしないので、ほかの所が行を消しても書き手へ知らせなくてよい(2026-12-14。以前の読書位置は
   `ViewerViewModel` が行を握ったまま書くので、消す側が `bookReadingStatesDidDelete` を投げて書かせなかった)。
   `ReadingStates.prune` は今開いている本(`ViewerViewModel.openBookIDs`)を消さないまま(消すとそのウインドウはもう書けない)。
10. 保存はまとめて行う。窓口が書いた回の終わりに 1 回(段 8。以前はページ送りのたびの保存を 400ms デバウンスし、本を閉じるときに
    確定させていた)。一括登録(`upsertAll`、`setPageLayoutStates`、`clearPageLayoutStates`)は 1 回の処理の中で書き、通知を1回にする
    (JSON 読み込みが1行ごとに SQLite へ書いて非常に遅かった)。
11. **モデルを変えたら、スキーマの世代を1つ足す**(`StoreSchemaGuard.generations`)。足し忘れは
    `StoreSchemaGuardTests` が落とす。理由は次の節。いまの世代は 13(7: 2026-12-05、`BookCollection.autoFolderSyncs` と
    `autoFolderVolume`。8: 2026-12-13、項目ごとの記録 `ItemRecord`。9: 2026-12-13、記録の `mountVolume` と
    `BookLayoutSettings.externalCoverPath`。10: 2026-12-16、本ごとの 3 つの一覧の表。11: 2026-12-17、`autoFolderVolume` を外した。
    12: 2026-12-21、`ItemRecord.name`。ここまでは 1.91 までにリリース済みなので、指紋はもう書き換えない。
    13: 2026-12-30、`ItemRecord.reopenTicket`)。
12. **足した列は、ディスク上の使い捨てストアで「書く → 閉じる → 開き直す」を通す**
    (`StorePersistenceTests` / `DisposableStore`)。メモリ内のストア(`InMemoryLibrary`)は
    開き直しも移行も通らない。

### 古いアプリで新しいストアを開くと、列が黙って消える(2026-09-11 の事故と対策)

**何が起きたか。** 1.55 で足したコレクション表紙の3列(`BookLayoutSettings.shelfCover*`)が、
131冊ぶん丸ごと空になった。1.55 で分離の移行を済ませた数時間後、`/Applications` に残っていた
**1つ前の qooViewer を起動した**(統一ログでアプリのパスを確認)。SwiftData は、ストアとモデルが
食い違うと**向きを問わず**軽量マイグレーションをかける ―― 新しい列を知らない古いモデルへの
「移行」は、その列を中身ごと削除する。エラーも警告も出ない。その後 1.55 を入れ直して列は戻ったが
中身は空で、起動時の孤児掃除が、参照を失った表紙の元画像(`CollectionCoverSources`)まで消した。
棚の表示は別に焼いた JPEG(`CollectionCovers`)なので何も変わらず、書き出しの一覧から消えたことで
初めて気づいた(改善要望6)。

同じ種類の事故は以前にもあった(同じバンドルIDの古いビルドが同じストアを開いてリレーションが
壊れた。`RecordStoreFiles.deleteStoreFiles` のコメント)。

**切り分けで分かったこと。**

- 使い捨てのストアで再現する: 新しいモデルで書く → 古いモデルで開く(**成功する**) → 新しいモデルで
  開き直すと、古いモデルが知らない列だけが空(`StoreSchemaGuardTests.olderModelSilentlyDropsNewerColumns`)
- 1.55 のコード自体は正しく保存していた。1.54 時代のストアの写しに分離の移行(アプリと同じ
  `CollectionCoverExtractor` の初期化)と zip の読み込みを通し、開き直して全件残ることを確認した
- **SQLite の持続履歴(`ACHANGE.ZCOLUMNS`)で「どの列が書かれたか」を読むのは当てにならない。**
  事故の後で見ると、移行も読み込みも `updatedAt` しか書いていないように見え、「保存されなかった」と
  一度誤診した。移行でエンティティの列の並びが変わると、古い履歴の列番号は意味を失う。
  当時の作業ログに残っていた「移行直後・読み込み直後の DB の件数」(131件入っていた)で覆った

**対策。**

| 対策 | どこ | 何を防ぐか |
|---|---|---|
| 開く前の番人 | `StoreSchemaGuard` / `QooViewerApp.init` | 新しいアプリが使ったストアを古いアプリが開こうとしたら、開かずに尋ねる(既定は終了) |
| スキーマの世代の表 | `StoreSchemaGuard.generations` + `StoreSchemaGuardTests` | 世代の上げ忘れ(番人の判定材料が古くなる) |
| 使い捨てストアのテスト | `DisposableStore` / `StorePersistenceTests` | 足した列が開き直しで残らない・前のバージョンのストアから移行できない |
| 前のバージョンのスキーマの写し | `SchemaSnapshot_1_54`(指紋を 1.54 時代の実物と照合) | 古いアプリを実際に走らせずに「前のバージョンのストア」を作る(テストホストはアプリそのもので、起動した瞬間に本物のストアを開くため、古いビルドを走らせること自体が事故になる) |
| 表紙の元画像の隔離 | `CollectionCoverSourceStore.sweepOrphans` | 参照が間違って消えたときに、作り直せない画像まで即座に消える(隔離した時刻を刻めなかったファイルは隔離から戻す ―― 元の更新時刻で期限を判定されてその場で消えるため) |

**番人の判定**(`StoreSchemaGuard.verdict`、純粋関数):

1. ストアが無い・いまのモデルと同じ版の指紋 → 開く(移行が起きない)
2. UserDefaults `qooViewer.store.schemaGeneration`(開けたときに記録する、**大きいほうを残す**)が
   自分の世代より大きい → **止める**
3. ストアのメタデータに、いまのモデルが知らないエンティティがある → **止める**(記録が消えていても分かる)
4. それ以外 → 古いストアからの移行なので開く

版の指紋は `NSManagedObjectModel.makeManagedObjectModel(for:)` の `entityVersionHashesByName` と、
ストアのメタデータの `NSStoreModelVersionHashes`。**両者が一致すること**(SwiftData がストアへ書く
ものと、番人がモデルから計算するものが同じであること)もテストで押さえてある。

**限界。** 番人を持たないバージョン(1.55 以前)へ戻したときは止められない。

## 指紋と差し替え検知

bookID(パス)が同じでも中身が別物になっていることがあります(同じ名前で別の本を落とし直した、
フォルダの中身を入れ替えた)。`ContentFingerprint` = ページ数・更新日時・ファイルサイズ
(フォルダは nil)を軽量な指紋として使います。

- `BookReadingState` は開くたびに指紋を記録し、1つでも違えば「差し替えられた」とみなして
  古い読書位置を捨て、先頭から始める(記録が無い古い行は差し替えなし扱い)。**読み方向・見開き/単ページ・拡大縮小は
  引き継ぎ、ブックマークは `pageKey` が今の本にもあるものを残す**(2026-09-25。以前はどちらもすべて捨てていたが、判定は
  ページ数・更新日時・大きさを見るだけで、表紙を 1 枚足した・メタデータを書き足したといった同じ本のままの変化でも起きる)。
- **一部を読めなかった本(`MangaBook.isIncomplete`)は指紋を作らない**(2026-12-29): 比べず、記録もしない。ページ数が減って見えるのは
  読めなかっただけで、差し替えではない。
- **ページ数は除外・並べ替えを当てる前の本で数える**(2026-09-25)。1.71 までは読書位置の側だけ除外を当てた後の本で
  数えていて、記録は開いたときにしか書かないので、読んでいる途中でページを除外すると次に開いたとき「差し替え」と判断され、
  読書位置・読み方向・ブックマークが消えていた(「右開き/左開きが記憶されない」の報告の原因の 1 つ)。1.71 までの行は
  除外後の枚数を持つので、その枚数とも一致すれば同じ本とみなし、除外前の枚数に記録し直す。
- **フォルダの本は更新日時を比べない**(ページ数だけ。`ContentFingerprint.Snapshot.isDirectory`、2026-09-25)。フォルダの
  更新日時は中の項目の増減・改名で変わり、Finder が書く `.DS_Store` やネットワーク・FAT の `._` ファイルでも変わる。一方、
  中の画像を上書きしただけでは変わらない ―― 中身の目印にならない。比べていたため、Finder でフォルダを表示しただけで
  読書位置とブックマークが消えていた(同じ報告のもう 1 つの原因)。同じ枚数の別の本へ丸ごと入れ替えたフォルダは検知できない
  (受け入れた死角)。レイアウトの確認ダイアログも同じ規則になる。書庫・PDF・EPUB は従来どおり 3 点で比べる。
- **指紋の更新日時・大きさは、本を開いたときにメインの外で求めた値**(`MangaBook.sourceFacts`。2026-10-11 の規約監査。下の
  「行に添える手がかりはメインの外で」)。以前はビューアの初期化でメインから stat していた。
- `BookLayoutSettings` も指紋を持ち、差し替えの疑いがあれば確認ダイアログ
  (`ViewerViewModel.pendingLayoutReplacementStatus`)を出す。解決(そのまま使う=指紋を更新/
  破棄=狭義のレイアウトを消して指紋を今の中身で記録し直す)まで DB のレイアウトには一切触れない(取り込みも自動レイアウトも見送る)。
  破棄は 2026-10-04 の監査 BE-2 まで行ごと消していて、確認文が言わないコレクション表紙・切り出し位置・書き出し用のカバー・補正まで
  失わせていた(`LayoutStore.discardPageLayout`。行が残るので、指紋を記録し直さないと次に開くたびにまた尋ねる)。記録し直す指紋は
  開いたときに取ったもの(`ViewerViewModel.openedFingerprint`。答えるときにメインで stat し直さない ―― 同日のレビュー R1-2)。
  ページ数が一致するときだけ「そのまま使う」が選べる。シークレットウインドウでは検知しない
  (解決がどちらも DB 書き込みで、答えようがないため)。Esc は「そのまま使う」(何も失わない側。2026-09-26、docs/09「その他の
  小さな約束」)。

## 読書位置の行への書き込み(`ViewerViewModel.persistState`)

- 読み方向・見開き/単ページ・拡大縮小は、**そのビューアで変わった項目だけ**を書く(`persistedDisplaySettings` と比べる。
  2026-09-25)。「次の本へ」などは、その本が別のウインドウで開いていても自分のウインドウで開くので、同じ本を 2 つのビューアが
  開き、同じ行を握ることがある。以前は毎回すべての項目を書いていて、片方で変えた向きを、もう片方がページを送るたびに書き
  戻していた。読書位置(`lastPageIndex` / `lastPageKey`)は最後に読んだビューアのものを残す(従来どおり)。
- 環境設定「開始ページ」の「読み終えた本のみ最初から」は、**最後に表示していた画面に最後のページが写っていたか**
  (`BookReadingState.isAtLastPage`)で判定する(2026-09-27、環境設定の点検で見つけた)。以前は読書位置の番号だけを見ていて
  (`>= ページ数 - 1`)、見開きの最後の画面で閉じた本(記録されるのは見開きの先のページ = ページ数 - 2)が当たらず、見開き表示では
  この設定が働かなかった。番号での判定も残す(`isAtLastPage` を足す前の行は false のまま)。
- ComicInfo.xml の読み方向の取り込み(`importComicInfoIfNeeded`)は非同期で、読み終える前に利用者が向きを変えていたら
  (`hasUserChangedReadingDirection`)、ファイルの向きではなく利用者の向きを上書きとして記録して取り込み済みにする(見送ると
  次に開いたときにまた取り込んでしまう)。

## 移動・リネームへの追従

本ごとの行(`Bookmark` / `BookLayoutSettings` / `BookMetadata` /
`CollectionItem`)の手がかりは項目ごとの記録(`ItemRecord` の `FileNodeIdentifier`)にあり、本を開くたびに各ストアの
`reconcileBookIDIfMoved(book:candidates:)` が「現在のパスに行が無く、同じファイルの記録の行がある」なら bookID を
書き換えます(同一ボリューム内の移動・リネームだけ。ボリュームをまたぐ移動は諦める)。
JSON 読み込みの重複判定も同じ識別子を使います。開いたときの付け替えは、レイアウト(本の設定の行)とメタデータの行の更新日を今にします
(「ブックマーク・レイアウトの編集」の一覧の日付が開いた時刻になる)。アプリ自身が移した本の付け替え(下)は更新日を進めません。

**アプリ自身が移した・名前を変えた本は、開くのを待たずに付け替える**(2026-09-19。`BookRecordRelocator` / `BookRelocationPlan`)。
ファイルブラウザの操作・取り消し・自動リネームは `FileItems` を通り、新旧のパスが `FileSystemChange.relocations` で届くので、
4 つのストアの行と読書位置(`BookReadingState`)の `bookID` を新しいパスへ書き換える。フォルダごと動かした中の本もまとめて、
**別ボリュームへの移動でも**(inode とブックマークは新しい場所で取り直す ―― それまでは追えず、棚で「見つからない」本になって次の起動の
掃除の候補に挙がった。移った先が応答しなければ、手がかり無しで付け替える ―― 待ち続けると、以後の付け替えがすべて止まる。2026-12-29)。移った先のパスにすでに行があるストアでは付け替えない(上の追従と同じ規則)。
ただし**「置き換える」で移した・写した行き先**(`FileSystemChange.replaced`)は、そこにあった本の保存データを新しい本に
引き継がせない(2026-09-22 の監査。残すと、新しい本が古い本の読書位置・ブックマーク・メタデータを引き継ぎ、移してきた本の保存データは
「移った先に行がある」で取り残された)。置き換えられた本が**ゴミ箱へ行った**なら、保存データもゴミ箱の中のパスへ付け替える
(`replacedIntoTrash`。ゴミ箱の中の本は「無い」扱い)。⌘Z で項目をゴミ箱から戻すと、`returnedFromTrash` で保存データも元へ戻る。
2026-09-23 の 3 回目の監査(中 1)までは一式を消していて、フォルダを置き換えると配下の全冊のコレクションの所属・ブックマーク・ロックが
取り消しでも戻らなかった。ゴミ箱へ行かなかった(ゴミ箱の無い場所ですぐに消した)ものだけ、付け替えの前に消す。
どちらの知らせも読むのは `BookRecordRelocator` だけ(よく使う項目などを「ゴミ箱へ移った」と付いていかせないため `relocations` と分けた)。
棚のキャプションは、付いていたのがファイル名から決まる題のときだけ新しい名前にする。テストの中で走るアプリでは繋がない。
**アプリの外(Finder)で動かした本も、開くのを待たずに付け替える**(2026-09-22、利用者の指示)。それまでは開いたときの追従だけで、
その間に次のことが起きていた: 読書位置が消えて 1 ページ目から始まる(開いたときの追従は 5 つのストアだけで、読書位置は付け替えず古い行が
残り続けた)、直したメタデータとロックが新しい名前に付いてこない(解析した本はすべて登録するので新しいパスに読みだけの行が先にでき、
「移った先に行がある」で追従をやめた)、コレクションの画面のキャプション・タイトル・並べ替え・検索が古いまま、ブックマーク・レイアウトの編集や
掃除のウインドウに古い名前で並ぶ、自動で追加するフォルダの走査が毎回その本を足そうとする。いまの経路:
- コレクションの実在確認(`CollectionStore.scheduleExistenceRefresh`)が記録と別のパスに本を見つけたら、窓口 C の知らせ
  `FoundMoves`(`CollectionStore.foundMoves`)→ `AppStores.receiveFoundMoves` → `BookRecordRelocator`。起動後の掃き出し・フォルダの設定の
  控え・メタデータの編集ウインドウも同じ `receiveFoundMoves` へ渡す(2026-12-13、C-3。フォルダの設定と本の保存データを同じ組で付け替え、
  開いている本・この起動ですでに試した本を見送る決まりも 1 か所)。
- それ以外の本(コレクション機能が OFF ならコレクションの本も)は、起動後に `ExternalMoveSweeper` が各ストアのブックマークを解決して探す
  (`BookExistenceProbe.locateAtRecordedPath` の `movedTo`。繋がっていないボリュームの本は見ない。ネットワーク上の本も見る ―― 2026-12-27 までは
  「秒単位で止まる」ので除いていたが、`FileSystem.each` が応答しない場所だけを飛ばすので分ける理由が無くなった)。
- メタデータの編集ウインドウも開いたときに同じことをする(取りこぼしの受け皿)。
- 同じ本はこの起動の間に 1 度だけ試す(移った先に行があって付け替わらないストアがあると、実在確認のたびに繰り返すため)。
- 見つけた一覧は「記録したパス → 今のパス」を同じ時点で並べた写しなので、**互いにつながない**
  (`FileSystemChange.foundOutsideTheApp` / `relocationsAreSimultaneous`: パスごとにいちばん深く当たる組を 1 つだけ当てる)。
  アプリの中の操作は起きた順に届くので、これまでどおりつなぐ。2026-09-23 の 3 回目の監査まで写しもつないでいて、Finder で
  2 巻 → 3 巻、1 巻 → 2 巻と振り直すと 1 巻の保存データが今の 3 巻に付き、入れ替えでは互いのデータが残っていた。
- 開いたときの追従でも、4 つのストアの `reconcileBookIDIfMoved` が返す元のパスで、4 つのストア・読書位置・記録をまとめて付け替える。
  手順はアプリの中の移動と同じ 1 つの関数(`BookRecordRelocator.relocate`。段 7 ―― 以前は `BookOpening.open` に同じ並びの写しがあった)。
- **ゴミ箱の中の本では付け替えない**(2026-10-04 の監査 O-11。`ItemStatus.isInTrash`)。ブックマークも iノードもゴミ箱へ送った本に
  付いていくので、Finder・ドロップ・編集ウインドウからゴミ箱の中の本を開くと、開いたときの追従(と識別子の補完・ページの鍵の修理)が 5 つの
  ストアと読書位置をゴミ箱の中のパスへ移し、元へ戻しても次に開くまで付いてこず、ゴミ箱を空にすると取り残された。開くこと自体は止めない
  (利用者がゴミ箱の中を名指しした)が、`BookOpening.open` は追従・補完を飛ばす。保存データから本の場所を引いて開く入口(ブックマークとレイアウトの
  編集・メタデータの編集)は、ゴミ箱の中まで追った解決を「見つからない」にする(`ItemStatus.usableURL`。棚・履歴・前回の本・書き出しの一覧と同じ)。
- **メタデータだけは「移った先に行がある」の例外**: 移った先の行が読みだけ(`isParsedOnly`)で、元の行がそうでなければ、元の行で置き換える
  (`reconcileBookIDIfMoved` と `applyBookRelocation` の両方)。
- ブックマークを持たない記録(読書位置だけの本)は追えない。
- **画面の側が握っている bookID も付いていく**(2026-10-04 の監査 §1-7。`BookRelocationNotice` / `.booksDidRelocate`)。付け替えは
  ストアの行を書き換えるだけで、書き出しウインドウのチェックと題の編集、ブックマークとレイアウトの編集ウインドウの選択・出している確認・
  一括リネームのシート・取り消しの控え、メタデータの編集ウインドウの一覧、インスペクタの打ちかけは古いパスのまま残り、チェックが外れる・
  古いパスに行を作る・窓の中身ごと作り直す、が起きていた。いまは付け替えを終えた 2 か所 ―― `BookRecordRelocator.apply`(アプリの中の操作も、
  外での移動を見つけた経路もここを通る)と `BookOpening.open` の開いたときの追従 ―― が、ストアと読書位置を書き換え終えた直後に、付け替えに使った
  `FileSystemChange` を知らせる。受け手は握っている bookID を `newBookID(for:)` で引き直す(どのストアにも行の無い本にも答える)。
  ストアの知らせ(`SavedDataChange`)に旧 → 新を載せる案は採らなかった: ストアごとに「そのストアで動いた行」しか言えず、
  メタデータのストアは本を問わない知らせを出すので、画面が 5 つを継ぎ合わせることになる。`FileSystemChangeCenter` を購読する案は、
  アプリの外での移動を受けられない。**画面の書き込み先は、この知らせで初めて移す**(2026-10-04 のレビューの R4-1。インスペクタは最初
  `FileSystemChangeCenter` でも移していたが、あの知らせはストアの付け替えより先に届くので、その間に欄が消えると行の無い新しいパスへ書き、
  続く付け替えが「移った先に行がある」で古い行を取り残した)。知らせより前の書き込みは古い bookID の行へ行き、付け替えがその行ごと運ぶ ――
  `BookRecordRelocator.apply` は計画をメインの外で作る間に増えた行も拾う(当てる直前に行を数え直し、足りなければ計画を足す)。
  **新しく bookID を握る画面を作るときは、この知らせを受ける。** ストアの知らせで裏の読み直しを始めた受け手は、この知らせで世代を進めて
  付け替えの前に集めた結果を捨てる(書き出しウインドウ)。
- **待ってから書く所も付いていく**(2026-12-28)。場所の解決や画像の保存を待ってから bookID で書く所は `BookIDFollower` を待つ前に作り、
  書くときに `current` を使う(カバーの指定・表紙の読み込み・開いていない本へのブックマークの追加・コレクションへの追加と、保存データの読み込み ―― この 2 つは移った先のファイルで読み直す)。待つ前に求めた手がかりは、移っていたら
  捨てる(`unlessMoved`)。多くの本をまとめて書くメタデータの自動の登録は、移った回数を見て、変わっていたら書かずに読み直す。以前は、
  待っている間に本を移すと、もう無い元のパスに行を作った。
- **パスだけで覚えているフォルダの設定**(シークレットフォルダ ―― 2026-10-03 より前はメタデータの除外フォルダ ―― ・スマートライブラリの対象フォルダ・コレクションの自動登録フォルダ・よく使う項目(2026-12-27 から。それまでは Finder で動かすと古い行が残った)。この控えは、同期しているコレクションのフォルダが「無くなった」のか「アプリの外で動いただけ」なのかを走査役が見分けるのにも使う ―― 2026-12-05、docs/14「同期」)も
  付いていく(2026-09-22、利用者の指示)。設定の保存形式は変えず、パス → ブックマークの控え(`FolderSettingBookmarks`。2026-12-13 から
  項目ごとの記録 `ItemRecords` の札 `.folderSetting` に置く ―― 以前は UserDefaults の辞書で、最初の起動で記録へ移して消す)を別に持ち、起動時・アプリに戻ったとき・ボリュームを付けたときに解決して、動いていればアプリの中での移動と同じ `relocate(using:)` に通す
  (その中の本の保存データも同じ組で付け替える)。登録したパスが記号リンクを通って今も同じ場所に着くなら、動いたとみなさない(2026-12-27)。付け替えた控えはすぐ後の `sync` で作り直し、作り直せるまでは、その起動の間、元の場所を指しても動いたとみなさない(ブックマークはまず作ったときのパスで解けるので、元の場所に同じ名前のフォルダができると、そちらを指す)。付け替える相手の並びは `AppStores.relocateSettings(using:)` 1 つで、アプリの中の移動
  (`fileSystemChangeSubscription`)と外で見つけた移動(`receiveFoundMoves`)の両方が呼ぶ(2026-12-27。以前は 2 か所が別々に並べ、外の移動では
  よく使う項目・自動リネームの除外・フォルダのアクセス権の一覧が抜けていた)。**新しいフォルダの設定はこの並びに足す。** 自動リネームの対象も
  両方で付いていき、外の移動では確認の印を外す(docs/15「見つからない対象」)。前回開いていた本は、外の移動では開いている本を除いて付け替える。
  書き出しの固定の保存先と、自動リネームの実行ログのフォルダ、ファイルブラウザの「最後に表示したフォルダ」も付いていく(2026-12-28)。本を開いて
  移動が見つかったとき(`BookOpening`)も、同じ知らせ(`FoundMoves`)で設定へ伝える ―― 記録は項目に 1 つなので、本の側だけを動かすと設定が手がかりを失う。**手がかりの記録(`ItemRecords`)は、どの設定のものもここで
  1 度に付け替え、動かした記録の id を本の付け替え(`BookRecordRelocator.apply(_:settled:)`)へ渡して、2 度動かさない**(2026-12-28。以前は
  設定ごと・本の順に同じ組を続けて当てたので、番号の振り直し(1 → 2、2 → 3)が 1 回の知らせで届くと、2 へ来たばかりの記録を次が 3 へ運び、
  別のフォルダのブックマークと混ざった。各ストアの `relocate…` は自分の行だけを書き換える)。控えはアプリから離れるときと確かめた後に作る(ファイル選択のパネルで選んだ場所は
  その起動の間は読めるので、足した直後に Finder で名前を変えても間に合う)。以前の版で足した、読めない場所の設定は控えを作れず、パスだけのまま。
  登録する綴りは窓口 A の `PlaceKey.spelling`(末尾の `/`・`.`・`..`・`/private/var|tmp|etc`・データ側の頭を揃えたもの。シークレットフォルダ・スマート
  ライブラリの対象フォルダ・よく使う項目。2026-12-13 まで各ストアが `standardizedFileURL` で揃えていて、`/private` を外すかが実在で変わった)。
  この 3 つの一覧は、足す・調べる・読み込む・付け替えるを `[SavedFolder]`(Models/SavedFolder.swift)の口だけで行い、同じ場所かは `PlaceKey` で
  決める(2026-12-27。保存の形は変えていない ―― シークレットフォルダはパスの配列のまま)。自動リネームの対象も `PlaceKey` で比べる。

**フォルダの本は、ページの鍵も付け替える**(2026-09-21。`PageKeyRelocation`、Services/BookRelocation.swift)。フォルダの本の `PageRef.sortKey` は
**絶対パス**(中の書庫・PDF のページも、その書庫の絶対パスが頭に付く)なので、本が動くと `bookID` だけでなく鍵の頭も変わる。鍵で持っている保存データ ――
`PageLayoutOverride.pageKey`・`PageRotationOverride.pageKey`(画像の向き)・`BookLayoutSettings.coverPageKey` / `shelfCoverPageKey` / `pageOrderOverride`(ページの並べ替え)・`Bookmark.pageKey`・
`BookReadingState.lastPageKey` ―― は、
上の 2 つの経路(`reconcileBookIDIfMoved` と `applyBookRelocation`)で `bookID` と一緒に書き換える。それまでは `bookID` しか付け替えておらず、フォルダの本を
移す・名前を変えると、ページ単位のレイアウトと「本の中のページ」で選んだ表紙が黙って外れ、ブックマークは番号へ落ちていた(鍵が合わないので、並びが
変わると別のページを指す)。書庫・PDF・EPUB の本の鍵は本の中で閉じている(`/` で始まらない)ので無関係。
並べ替えは最初の版で漏れていた(同日の監査の M1): 鍵が合わないと `EffectivePageOrder` が黙って正準順へ戻し、付いてきたページ単位の見開きの指定が
別の並びに当たって組み合わせが崩れた(`pinPageOrderIfNeeded` が自動で固定した本も同じ)。並べ替えを書き換えた結果が既にある鍵と重なったら、先に出てきたほうを残す。
- **それ以前に移した本の行は、開いたときに直す**(`PageKeyRelocation.repairs` → `LayoutStore` / `BookmarkStore` の `repairStalePageKeys`。
  `BookOpening.open` が追従の直後に呼ぶ)。漏れた鍵は「昔の本のパス + 相対パス」で、昔のパスは分からないので、いまの本のページの相対パスで終わる鍵から
  候補を出し、漏れた鍵の全部に共通する候補が**ちょうど 1 つ**のときだけ直す。2 通りに読めるとき(昔のフォルダ名と同じ名前のサブフォルダに同じ名前の
  画像がある等)は推測せず何もしない。読書位置の鍵は直さない ―― 合わなければ番号で開き、ページを送った時点でいまの鍵に書き直される。
- `PageLayoutOverride.compositeKey`(`bookID` + NUL + `pageKey`)は、**保存して読み直すと NUL の手前で切れて戻ってくる**(2026-09-21 の実測)。
  もともとデバッグ表示用でどこからも読まれないので害は無いが、照合や検査に使ってはいけない。

識別子は **inode + ボリューム**の組で、ボリュームの同定は `volumeUUID`
(`.volumeUUIDStringKey`)を主、デバイス番号(`st_dev`)を控えとします。**デバイス番号は
マウント順で変わります** ―― 他のボリュームを先に挿しただけで変わることをディスクイメージで
実測しました(2026-09-10。同一ファイル・無変更で `st_dev` が 16777249 → 16777253)。
これに気づく前は外付けの本で5つのストアの追従がすべて黙って失敗しえたので、UUID を主に変えて
あります。`==` は「両方が UUID を持つときだけ UUID で、片方でも欠けていればデバイス番号で」
比べるため**推移的ではありません**(だから `hash(into:)` は inode だけを混ぜる。
この型を `Set` に入れてよいのは重複判定の用途だけ)。経緯と実測値は
`FileNodeIdentifier` の型コメントが正典です。

識別子を持たない古い行と、**UUID を持たない行**(UUID を記録する前に保存されたもの)は、本を
開けた(=アクセス権がある)タイミングで書き足します(対象の判定は `FileNodeIdentifier.needsBackfill`)。
2026-12-13 から識別子とブックマークは**項目ごとに 1 つの記録**(`ItemRecord`、窓口 `ItemRecords`)が持ち、4 つの表の
識別子・ブックマークの列は移行の元として残してあるだけで読み書きしません。`BookOpening.open` は記録に 1 回 `backfill` し、
同じノードを指す記録の鍵(`keys(sharing:)`)を 4 つのストアの `reconcileBookIDIfMoved(book:candidates:)` へ同じ候補として
渡します ―― 以前は各ストアが自分の行の識別子で探したので、識別子を持たない表だけ追従し損ねることがありました。

記録は本の行のほかに、同じ項目を指す設定の手がかりも持ちます(札ごと。docs/10「セキュリティスコープ付きブックマークを持つ場所」)。
**載っているボリューム**(`ItemRecord.mountVolume`、`VolumeTable.volumeIdentifier` の値 ―― ローカルはボリューム UUID、共有はマウント元の
要約)は、同期フォルダ(以前は `BookCollection.autoFolderVolume`)と自動リネームの対象フォルダ(以前は `AutoRenameTarget.volumeUUID`)が
機能ごとに写しで持っていたものを 1 つにしたもの(2026-12-13)。「記録したボリュームがその位置に繋がっていなければ、フォルダが無くても
削除扱いにしない」の判定だけに使います。`rekey` は別のボリュームへ付け替えた記録の値を消し(次に在るのを見た所が記録し直す ―― 同期
フォルダ)、同じボリュームの中では残します。自動リネームの以前の JSON の値は起動時に記録へ移して空にします(`AutoRenameStore.init`。
同期フォルダの以前の列 `autoFolderVolume` からの移行は、未リリースなので 2026-12-17 に列ごと外した)。自動リネームの対象の以前のブックマークはスコープの無いものだったので、そのまま入れずに作り直します
(`AutoRenameStore.adoptLegacyBookmarks` ―― 権限の無い場所では作れず、その対象の移動の提案は「見つからない」になる)。
書き出し用のカバーの専用ファイルは、行が画像のパス(`BookLayoutSettings.externalCoverPath`)を持ち、ブックマークは画像の記録(札
`.externalCover`)に置きます。以前の行は、最初に解いたときに記録へ移ります(`LayoutStore.resolvedExternalCoverURL`)。

`CollectionItem` だけは bookID と一緒に `title` も、元のファイル名から作った題のときだけ新しいファイル名へ書き換えます
(`MangaBook.title` を入れる。保存データの読み込みが入れた題は残す ―― 2026-12-15。棚のカバー下キャプションを「ファイル名」にしていると、
古い名前が残ったままになるため。当時のお気に入りは表示名を自分で付け替える操作があったので触らなかったが、
コレクションの本にその操作はありません)。`BookCollection.updatedAt`(棚の並び「更新順」の基準)も進めません。

## 通知と自己エコー

各ストアは変更後に通知を投げ、購読側が読み直します(→ [03](03-architecture.md#通知notificationcenter))。
`ViewerViewModel` は通知を出さず、自分の操作の分もストアの通知で受けて読み直します。`reloadLayoutData` は
「マネージドオブジェクトは既に新しい値になっていて変更前が読めない」ため、自分の現在値
(`isContrastCorrectionEnabled` / `readingDirection` / `displayMode`)との比較で差分を取ります。

通知は**どの本のものかを付ける**(2026-09-25 の監査)。本を問わない通知は開いている全冊のビューアに全件のフェッチと組み直しをさせる
(付け替えは移動・リネームのたびに起きる)ので、`LayoutStore` / `BookmarkStore` の付け替え(`applyBookRelocation`)は付け替えた本の ID を
`SavedDataChange.bookIDs` に入れ、ビューアは `concerns(_:)` で自分の本(新旧どちらか)の
ものだけ受ける。本を開くときのファイルの識別子(`FileNodeIdentifier`)は 1 回だけ求め、4 つのストアの
`reconcileBookIDIfMoved(book:candidates:)` へ同じ候補を渡す(以前は全件フェッチが 2〜3 回、識別子が最大 7 回)。差し替えと判断して
ブックマークを消したときも `.bookmarksDidChange` を出す(以前は出さず、編集ウインドウの一覧が消えた行を持ち続けた)。
`BookMetadataStore.allRecords()` は `revision` が同じ間は控えを返す。1 冊ずつの書き込み(`notifyChanged`)・まとめての書き込みは、
控えが今の `revision` のものなら**書いた本の項目だけを差し替えて**次の `revision` の控えにする(`advanceRevision(changing:)`、
2026-10-05 の効率の監査 B12)。行の `bookID` を書き換える書き込みは、元の ID も差し替えの相手に渡すこと(`reconcileBookIDIfMoved` は
渡し忘れて、控えに元のパスの項目が残った ―― 同日のコードレビュー)。`bookID` をまとめて書き換える口(`applyBookRelocation` など)は
`revision` を進めて控えを捨てる。

保存データの読み込みで、ファイルの識別子(iノード)から本を引くときは、項目ごとの記録(`ItemRecords.bookmarksNow(sharing:)`)を引く。
記録は鍵と iノードを窓口の欄の索引で引く(段 6。2026-12-13〜段 5 はモデルの `#Index` と `#Predicate` の取得。`#Index` はスキーマを
変えないために残す)ので、以前の各ストアの行の索引(`fileNodeIndex()` → `FileNodeIndex`、2026-10-05 の効率の監査 A5)は 2026-12-13 に外した。

## UserDefaults のストア

**設定の窓口 `SavedSettings`**(`Services/Persistence/`、2026-12-16、DB 段 9): UserDefaults の読み書きはすべてこれを通る。
アプリの保存先は `SavedSettings.app`、テストは使い捨ての `SavedSettings(suiteName:)`(`TestDefaultsPool` / `PreferencesSuite`)。
口は `value(forKey:)`(`SettingValue` の型 ―― Bool・Int・Double・String・Data と、その配列・`[String: …]` の辞書 ―― で読む)・
`set`・`remove`・JSON の `decoded` / `encode`・全削除の `removeAll(keeping:)`・アプリの保存先かを答える `isApp`。
鍵の名前・保存の形は段 9 の前と同じ。全部の鍵を読む `SettingsBackup`(保存データの書き出しの「設定」)は窓口のフォルダにある。

- **真偽値は真偽値だけを読む**(段 9、主計画の I18): 前は `bool(forKey:)` で読む 6 つの鍵(`privateAppearanceInitialized`・
  `launchInPrivateMode`・`secretFolder.opensInPrivateWindow`・`hideToolbar`・`hideProgressBar`・`hideSidePanel`)だけが文字列 "YES" や
  数 2 を真と読み、同じ鍵を `AppPreferences` の init は既定値と読んでいた。整数も整数だけを読む。
- **利用者が作ったデータの JSON が読めないとき**(I13): スマートライブラリ・よく使う項目・自動リネームの規則は、読めなかった元の値を
  `<鍵>.unreadable-<日時>` へ写してから空で始める(同じ中身の写しが既にあれば足さない。知らせは無い)。写しは全削除で消え、
  `qooViewer.pref.*` の外なので書き出しには入らない。それ以外の JSON(履歴・キー割り当て・ログなど)は今まで通り黙って既定で始める。
- **画面が設定の値を束縛で持つときは `SavedSettingBinding`**(窓口の中の束縛。2026-12-18 ―― 以前は画面が `@AppStorage` を直に使っていた)。
  環境設定の画面の選んだ区画と、リソースモニタの畳んだ組が使う。
- **窓口の外に残すもの**: `NSTableView` の列の自動保存、Sparkle の `clearFeedURLFromUserDefaults`、Finder の別名の読み
  (`CFPreferencesCopyValue`)、起動時の `register(defaults:)`(ツールチップの待ち時間)。テストが保存の生の姿を確かめる所は
  UserDefaults の領域(`PreferencesSuite.storedDomain`、`AppleLanguages`)か `SavedSettings.store` を直に読む。新しい設定の読み書きは窓口を通し、ここへ足さない。

### AppPreferences

- 設定 1 つは宣言 1 か所(`@Setting`、`ViewModels/Setting.swift`。2026-12-20): 保存の鍵(`qooViewer.pref.*`)・既定値・範囲・
  「初期設定に戻す」で戻す画面をそこに書く。読み込み・保存・戻す・取り込みは宣言を Mirror で数えて行うので、ほかに足す一覧は無い
  (以前は鍵の一覧・`@Published`・`didSet`・init・`keys(for:)`・`apply(_:for:)` の 6 か所。足し忘れて「文字の影」だけ戻らない、という
  報告があった)。見え方は `@Published` と同じ(`$x`・`objectWillChange` の順)。ホーム・ファイルブラウザ・スマートライブラリの
  ウインドウごとの値も同じ宣言を使う。
- 保存したあとに働くことは `onChange` に書く。**読み込みでは走らない**ので、`applyThumbnailDiskCacheSettings()` と外観の適用は
  init の最後で明示的に呼ぶ。
- 「初期設定に戻す」は、その画面の設定の鍵を消して読み直す(`resetToDefaults(_:)`)。画面の置き場所と宣言の画面は必ず揃える。
- **値を下げるとデータが消える設定(保持件数2つ)は「初期設定に戻す」の対象外**。
- 外観タブの設定は `AppearanceSettings` が持つ(2026-09-22。ノーマルウインドウ用とシークレットウインドウ用の 2 揃い)。
  ノーマルの揃いは従来のキーのまま、シークレットの揃いは同じキーの末尾に `.privateWindow`。「初期設定に戻す」は揃いごと
  (`AppearanceSettings.resetToDefaults()` )。
  シークレットの揃いを初めて使うときにノーマルから写したかは `qooViewer.pref.privateAppearanceInitialized` に記録する
  (→ [09](09-ui-and-windows.md)「その他の小さな約束」)。
- 旧キー(`loopBehavior` → `firstPageBehavior` / `lastPageBehavior`、`interpolationQuality` の
  `"low"`)は init で読み替え、**旧キーはその場で削除**する(残すと「初期設定に戻す」のたびに
  復活する)。読み替えた値は UserDefaults へ直接書く(init 内の代入では保存されない)。
- nonisolated なコードから読む設定(履歴件数・シークレットモード既定・入れ子書庫の
  予算)は、`static let` のキー/既定値を公開し、そちらが UserDefaults を直接読む
  (`RecentFilesStore.maxCount`、`AppPreferences.isPrivateModeDefault`)。
  `AppPreferences` のプロパティ自身を読んでよいのは環境設定画面のトグルだけ。
- **撤去した設定のキーは UserDefaults から消さない**(古い版を起動した人の設定を壊さないため。
  プロパティは外すので「初期設定に戻す」でも消えない)。2026-09-13 に撤去したもの:
  `qooViewer.pref.usesFinderSortOrder`(並び順を Finder に揃える。`PageOrder.retiredSettingKey` として
  表紙の一度きりの作り直しだけが読む)、`qooViewer.pref.showSidePanelOnWelcome`(ウェルカム画面でも
  表示する)、`qooViewer.pref.showRecentFilesOnWelcome`(最近開いた本を表示する)。どれも読まれていない。

### RecentFilesStore

- 行は行の窓口の表 `RecentBookRow`(開いた時刻・パス・フォルダかどうか。2026-12-16 の段 11)、ブックマークは項目の記録(札 `.history`)。
  以前の UserDefaults の `recentBookEntries`(と v1.20 より前の `recentBookBookmarks`)は起動の移し替え(`BookListMigration`)が表へ移して消す
  (古いアプリはストアの新しい表を知らないので、元を残しても戻り道にならない)。
- **一覧の表示ではブックマークを一切解決しない。** 解決は選ばれて開くとき(`resolveForOpening`)
  だけ。再検証はアプリのアクティブ化とボリュームのマウント/アンマウントで非同期に行う。応答しない場所の本の行は残し、ほかの場所の本の
  確かめは進む(2026-12-27。以前は 1 冊で全部が止まり、共有が失敗を返すと行を消した)。
  **行を取り除くのは、無い・ゴミ箱の中と分かった本だけ**(`BookOpenFailure.removesEntry`。2026-12-27): 許可が無い・ブックマークが使えない本は
  消したのかどうか分からないので残す。ブックマークを解いてから見るまでの間に同じボリュームの中で動いた項目は、1 度だけ解き直して動いた先で
  見つける(`ItemStatus.judge`)。**ファイル操作などの作業と付け替えの間も消さず**(`RecentFilesStore.pendingMoves`)、終わってから確かめ直す ――
  別のボリュームへ移している途中は、元が消えてから行が付け替わるまで「無い」と見えるため。
  本を開いたときの記録も同じで、ブックマークを作れない・場所が応答しないだけでは前からの行を消さない(2026-12-29)。
  以前はメニューを開く直前に全件を同期解決していて、AppKit のメニュー更新に間に合わず
  「ウインドウ」メニューの標準項目が丸ごと欠ける不具合があった。
- 重複判定・削除の照合はパス同士(本ごとに 1 行。ブックマークは記録の側に 1 つ)。削除の取り消しは消す前の一覧の位置へ戻す
  (並びは開いた時刻なので、その位置の前後の行の間の時刻にする。段 11)。
- **開けなかったら理由を知らせる**(2026-10-04 の監査 SP-7 = M-4・H-6)。`resolveForOpening` は `Result<URL, BookOpenFailure>`
  (繋がっていないボリューム・応答しない・場所を読めない ―― 行は残す / ゴミ箱 / 見つからない ―― 行を削除 / StackNest の本を渡し直してもらえない ―― 部品の理由の文、行は残す)を返し、4 つの入口(サイドパネルの履歴・
  ホームの履歴の吹き出し・旧ウェルカム画面・ファイル ▸ 最近使った項目)は `resolveForOpening(_:reportingTo:replacesBook:purpose:then:)` を
  通して同じ文を出す(窓のトースト。メニューバーで本の窓が無ければアラート)。以前はどの入口も黙って何もせず、
  外したボリュームの本は何度押しても何も起きず、消えた本は行が黙って消えた。新しい入口もこれを通すこと。履歴からも、繋がっていない共有へ
  繋ぎに行く(`.userOpen`。2026-12-27 にほかの入口と揃えた)。「Finder で表示」「ファイルブラウザで表示」も同じ口で今の場所を探す(`purpose:
  .locating`。場所を読めない本は記録したパスで示す)。
- **開く前の解決はメインの外**(2026-10-04 の監査 §2-4・決定 18)。解決と存在の確かめは `FileSystem` の上で期限つき
  (`StoredBookLocator.check`、30 秒進まなければ)。入口は開けたら呼ぶ閉包を渡し(`resolveForOpening(_:reportingTo:replacesBook:purpose:then:)`)、その窓の本を
  置き換えるなら待ち始めるときに開く意図を進め、待つ間にその窓で別の本が頼まれていたら開かない(`BookOpening.Intent`。後から頼んだ方が
  勝つ。docs/04)。新しいタブ・ウインドウへ開くときは照合しない。期限切れは `.timedOut` で、行は残す(無いとは言い切れない)。
  StackNest の本は渡し直しを頼むので、StackNest の起動を待つ分だけ長い(部品の上限で最長 50 秒ほど。「中止」できる)。
  **消えた本の行を取り除くのは、待った後で開くと決まってから**(2026-10-04 のレビューの R8a-3)。照合に落ちたときは取り除かない ――
  取り除くなら知らせる約束なので、次に押したときに取り除いて知らせる。

### FolderAccessStore

セキュリティスコープ付きブックマークの一覧を持ち、起動中ずっと `startAccessing` を維持。
差分だけを開閉する(以前は init で1回開くだけで、追加直後のフォルダを
開かず、呼び出し側が自前で `startAccessing` して漏らしていた)。祖先が許可済みなら追加しない、
子孫の許可は冗長として取り除く。全削除でもこのキーだけは書き戻す。

**メインで全部の許可を解決し直さない**(2026-10-04 の監査 ST-16。§3 の決定 18)。追加・取り消しの照合はブックマークに記録したパス
(`URL.resourceValues(forKeys: [.pathKey], fromBookmarkData:)`。データを読むだけ)とブックマークのデータそのもので行い(開いている許可は
**開いた今の場所**で比べる ―― 記録したパスは作ったときのままなので、許可したフォルダを動かした後で元の親を許可すると、動いた先の許可が
「配下で不要」として消えた。2026-10-04 のレビューの R8a-FA)、解決するのは
足した 1 件だけ(利用者がパネルで選んだばかり)。アプリの中で許可したフォルダの名前を変えたときは、そのフォルダだけ閉じて
`reloadInBackground`(ローカルはその場、ネットワークの上は `FileSystem`)で解決し直す。一覧の名前(`Entry.displayName`)は作るときに 1 度だけ
求め、ネットワークの上では問い合わせない。以前は追加・取り消し・名前の変更のたびに全部のブックマークをメインで解決し(応答しない共有で約 30 秒)、
環境設定の一覧は描くたびに `resourceValues` を引いていた。追加で取り除いた許可は、裏の解決(`pendingResolutions`)も捨て、裏の解決が返ったときにも
そのブックマークがまだ保存されているかを確かめてから開く(2026-10-05 の監査 A4-F1。以前は遅れて返った古い許可の解決が採られ、新しい許可を
取り消しても「ほかの許可が同じフォルダを開いている」として閉じず、一覧には無いのにフォルダが終了まで開いていた)。

開いているフォルダ(`entries`。`isPathCovered` はこれだけを見る)とは別に、**保存してある許可のすべて**を `grants` に状態つきで持つ
(開いている / ボリュームが繋がっていない / 確認中 / 解決できない。ST-3)。環境設定「フォルダのアクセス権」はこちらを並べ、どれでも取り消せる
(以前は開いているものしか出ず、外したボリュームの許可は見えず取り消せなかった)。`entries` が変わったら(付与でも取り消しでも)`accessChanged` を
送り、ファイルブラウザ(`FileBrowserState.folderAccess`)が「アクセスを許可…」の案内を読み直す(FBU-5 → [15](15-file-browser.md))。

### KeyBindingStore

- 基本(`fitToScreen`)と表示モード別の上書き(`fitWidth` / `fitWidthSplit` / `noScale`)を
  別の辞書で持つ。キーは `RemappableKey.id` / `MouseTrigger.id`(読める文字列)。
- 保存キーは `*.v1`。マウスの形式を変えたときは新しいキーに書き、旧キーは**読むだけで書き換えない**
  (取り下げても元に戻る)。
- 値は1件ずつ解決する(`resolveActions`)。辞書ごと `[String: ViewerAction]` にデコードすると
  知らない操作名1つで丸ごと既定値に戻ってしまう。改名した操作は `renamedActions` で読み替える。
- ホイールの振る舞い・スクロール量の設定(`setWheelBehavior` / `setScrollStep`)は、値が変わらなければ何もせず、変わった 1 つの
  塊だけを書く(2026-09-25。以前は全部の辞書を毎回書き直した)。
- `fillingMissingDefaults`: 保存データに無い既定(後から足した操作)を、「そのキーが未使用で、
  その操作に割り当てが1つも無い」ときだけ補う。表示モード別の上書きには適用しない
  (項目が無いこと自体が「基本へフォールバック」の意味)。

### LastActiveBookStore / LastUsedFolderMemory

最後に開いていた本は、起動時に中身が変わっていないと確かめてから開き直す。確かめ方は本を開くとき(読書位置)と同じ部品で、フォルダの本は
更新日時を比べない(2026-12-28。Finder で見ただけで更新日時が変わり、次の起動で開かなかった)。

応答しない場所の本は記録しない(前の記録のまま。2026-12-29)。

いずれもパスと、セキュリティスコープ付きブックマークを使う小さな仕組みで、
`AppPreferences` の「単純な値を1キーに」というパターンに合わないため分離してあります。
**ブックマークは 2026-12-13 から項目の記録(`ItemRecords`)に置く**(同じ本・フォルダの手がかりを機能ごとに持たない ―― 履歴も同じ)。
UserDefaults に残すのは鍵になるパス。古い形のブックマークは、起動の準備(`AppStores.init`)で記録へ移す(固定の保存先。
履歴は段 11 から行ごと表へ移すので、ストアを作る前の `BookListMigration` が、本の表からの記録の移行の後に記録へ移す。最後に開いていた本は
パスを持っていなかったので、次に記録するまで古いブックマークを読む)。
記録の鍵はパスなので、記録が付け替わる移動(アプリの中の移動・`FoundMoves`)には履歴と最後に開いていた本のパスも付いていく(以前は
ブックマークだけで追えた。履歴は段 11 から `BookRecordRelocator.apply` の付け替え、最後に開いていた本は `AppStores.relocateSettings`)。**固定の保存先と、パネルの
前回位置も付いていく**(`LastUsedFolderMemory.relocate(using:)`、2026-12-28。固定の保存先はフォルダの設定の 1 つとして、アプリの外での移動も
控えから見つける。以前は付いていかず、同じフォルダがよく使う項目などでもあると記録だけが新しいパスへ移って、固定の保存先が効かなくなり、
書き出しのたびにパネルが出た。環境設定の表示も古いパスのままだった)。

フォルダを選ぶパネル(書き出し先・固定の保存先)の開始位置は、選んだフォルダではなく**前回パネルを閉じた時点で見ていた場所**
(`LastUsedFolderMemory.folderPanelStartDirectory(current:)`。キー `….panelDirectory` にパスで持つ ―― 開始位置に権限は要らず、
親フォルダにはブックマークを作る権限が無い)。選んだフォルダそのものから始めると、中に入った状態で開くため
(2026-09-17、ユーザー指摘。よく使う項目の「＋」・自動リネームの「フォルダを追加…」・自動登録フォルダの「選択…」も同じ動き)。

**ブックマークの解決と作成はメインの外で**(2026-10-11 の規約監査): `lastFolder(records:)` は `FileSystem.read(at:)` で解き
(応答しなければ nil ―― 呼び出し側はパネルへ落とす。以前は 5 秒で諦め、眠っていた NAS だと決めてある保存先があるのにパネルが出た。
待つ間は、1 冊の書き出しは中止の付いた札を出し、書き出しウインドウは窓を閉じれば続けない)、固定の保存先の `remember(_:panelDirectory:records:)` も `FileSystem` の上でブックマークを作る
(どちらも async。パネルの前回位置の `remember(_:panelDirectory:)` はパスを書くだけ)。続けて選び直したときに遅い方が後から
上書きしないよう、環境設定は選んだ順に 1 つずつ覚える(`BookExportFormatSettingsView.folderSaves`)。パネルの
開始位置は解かずに記録したパスから作る(`panelStartFolder()`)。書き出しウインドウの「書き出す」ボタンの題は記憶があるかだけを見る
(`hasRememberedFolder`。以前は描くたびにメインで解いていた)。

### 行に添える手がかりはメインの外で(BookSourceFacts / BookRowAnchors、2026-10-11)

レイアウト・ブックマーク・メタデータの行は、移動に付いていくための**手がかり**(ファイルノード識別子と
セキュリティスコープ付きブックマーク)を持ちます。以前は行を作るその場(メイン)で元ファイルへ問い合わせていて、
応答しない共有の上の本では 1 回ごとに最長約 30 秒止まりました(EPUB/PDF を初めて開くときは、レイアウトの取り込みで最初の
見開きの前に 3 回)。いまは:

- **本を開いた側が `FileSystem` の上で 1 度だけ求め、`MangaBook.sourceFacts`(`BookSourceFacts`)で運ぶ**: 識別子・更新日時・大きさ・
  フォルダか・ブックマーク(記録する本だけ)。入れるのは `BookOpening.open`(反映の前)、レイアウトの編集ウインドウ、カバーを選ぶ画面、
  保存データの取り込みの読み込み。書き込み側(`LayoutStore.existingOrNewSettings(for:)`・`ViewerViewModel.addBookmark`・
  `BookMetadataStore.backfillIdentifiers`・`ContentFingerprint`)はこの値だけを使う(`MangaBook.recordBookmarkData` ほか)。
  **本を組み直す所は `sourceFacts` を引き継ぐ**(ビューアの `ViewerViewModel.init` が落として、行を作るたびにメインで問い合わせていた ――
  2026-10-11 のレビュー)。事実の無い本で書き込みが走ると Debug ビルドが `BookSourceFacts` の fault ログを出す(テストは数えない)。
- **本を開かずに作る行**(カバーの指定・メタデータの登録・表紙の zip の読み込み)は、呼び出し側が `BookRowAnchors.gather` で
  `FileSystem` の上で作ってから `anchors:` で渡す(以前の `sourceURL:` 引数は外した)。メタデータの編集ウインドウとインスペクタは、
  行を書いた後に手がかりを外で作って `fillLocators` で入れる。
- 手がかりは**開いた時点の値**になる(以前はレイアウト・ブックマークの行は書く時点で問い合わせていた)。待っている間に本が別の
  ボリュームへ移ったら手がかりは捨てる(古い場所の識別子・消えたファイルへのブックマークになるため。次に開いたときの補完が埋める)。

## シークレットウインドウとその場限りの本

正典は `AppState.isPrivateWindow` のコメントです。要約:

- **ウインドウ単位の `let`**(Chrome のシークレットウインドウに倣った)。通常ウインドウと並行して使える。
- true のとき書かないもの: 履歴・最後に開いていた本・読書状態・ブックマーク/
  レイアウト/メタデータの登録と編集・コレクションへの登録と編集(作成・追加・削除・名前の変更・並べ替え・設定・左ペインへの
  ドロップが淡色か無効。カバーの指定も変えられない。2026-12-05 までは「ホームの編集モードに入れない」という形だった ――
  編集モードはその日に無くした)・EPUB/PDF/ComicInfo からの自動取り込み・サムネイルの
  ディスクキャッシュ・**構造キャッシュ(読みもしない**。同じ本でも開き方で挙動が変わるのを
  避けるため)・bookID の追従と識別子の補完。
- 既存データの**読み取り**(ブックマークへのジャンプ、保存済みレイアウトでの表示)は行う。
  書き込みを伴う UI は消さずにグレーアウトする(これがアプリ全体の約束)。**項目ごと消すのは、相手の機能(コレクション・スマートライブラリ・
  ファイルブラウザ)が OFF のときだけ**(2026-09-23、利用者の決定。それまでビューア・サイドパネルの「コレクションに登録」「スマートライブラリの
  対象に追加」、コレクションとスマートライブラリの「メタデータの編集…」「コレクションを作成/登録」はシークレットウインドウで消していた)。
  アラートの中の削除ボタン(「コレクションから削除」)は淡色にできないので出さないまま。
- **どのウインドウにも属さない編集ウインドウ**(「ブックマーク・レイアウトの編集」)は、「今読んでいる本」を
  `LaunchCoordinator.activeRecordableBookAppState`(シークレットウインドウと記録を残さない本を除く)から取る。これらは「ウインドウ」
  メニューからも開けるので、編集メニューを淡色にしても入り口は塞がらない ―― 2026-09-23 の監査まではシークレットウインドウの本を一覧に
  足して選び、ブックマーク・レイアウトを DB へ書けた(ページ一覧・サムネイルのキャッシュも)。通常のウインドウで作った保存データのある本は
  元から一覧に載り、それを編集するのは保存データの編集なので止めない。
- **本の書き出し**はシークレットウインドウでもできる(保存データを書かない)が、ページ一覧のディスクキャッシュは読み書きしない
  (`BookExportViewModel.usesPageListCache`。書き出し本体とカバー欄の両方。2026-09-23 まではどちらも既定のまま使っていた)。
- メニューバーのグレーアウトは `isPrivateWindow || shownBook.leavesNoRecord`(`MenuCheckmarkState`)。実際に断る側
  (`skipsPersistence`)と同じ条件 ―― 2026-09-23 まではメニューだけ `isTransient` を見ていて、一時フォルダに書き出した入れ子の書庫では
  押せるのに何も起きなかった。淡色にできないキー・マウスの割り当て(ブックマーク・自動レイアウト)は、断ったときに理由
  (シークレットウインドウ / シークレットフォルダの本 / この本)をトーストで出す(`ViewerView.noteNothingIsRecorded`。2026-10-04 の監査 X-10)。
- **その場限りの本**(`MangaBook.isTransient`)は通常ウインドウでも同じものを書かない
  (`skipsPersistence` は `isPrivateWindow || book.leavesNoRecord` で決まる ―― `ViewerViewModel.recordingRule`)。sourceURL が先頭1枚の画像で
  しかなく、本の識別子として使えないため。
- **フォルダのアクセス権だけは例外**(本の記録ではなく権限そのものなので、どちらでも保存してよい)。
- シークレットウインドウ固有: 履歴の**表示**も隠す、タイトルの「(シークレット)」表記。
  その場限りの本には適用しない。
- 実装: `ViewerViewModel` は読書位置の行の id を持たず(`readingStateID` が nil。保存済みの値を写した `ReadingStateRow` だけ)、
  `persistState` は何も書かない。ファイル由来のブックマーク・メタデータは
  `ephemeralBookmarks` / `ephemeralMetadata`(メモリ上)に置いて合成する。`resolveKeys` は
  `recording: .discarded` で「あるべき番号」を返すだけにし、表示用の独立コピーへ反映する
  (共有コンテキストのモデルは save せずに書き換えても保存される ―― 段 8 からは窓口がその回の終わりに保存する)。
- ファイルブラウザ(改善要望7)は、ファイル操作そのものは許し、よく使う項目・最後に表示したフォルダ・一括リネームの前回の入力を書かない。
  `FileBrowserState.isPrivate` は ContentView が `@StateObject` を作る時点で渡す(タブバーの「＋」のタブは、つなぐのが正当なタブと
  分かった後なので、2026-09-23 までは「シークレットモードで起動」のときに「＋」のタブが記録を書いていた。`ContentView.connectWindowState`)。
  自動リネームの規則も、シークレットウインドウの右クリック・ホームメニューからは作らせない(設定ウインドウ自体はアプリに 1 つで、どのウインドウにも属さない)
  (決定事項 Q8)。絵のディスクキャッシュ(`FileBrowserThumbnailDiskCache`)も書かない(読むのは許す。2026-09-14 まではシークレット
  ウインドウでも書いていた。→ [15](15-file-browser.md#シークレットウインドウ))。
- スマートライブラリは、シークレットウインドウだけで出している間は本の記録(`MetadataCorpusStore`)も前回の一覧(`catalog.json`)も書かない
  (`SmartLibraryCatalog.persistingCount`。読むのは許す。一覧は 2026-11-03 まで書いていた)。**ホームのモード(`qooViewer.welcome.mode`)は
  表示の設定なのでシークレットウインドウでも保存する**(インスペクタの表示などと同じ。利用者の判断 2026-11-03)ので、そこでスマートライブラリを選ぶと次の起動で
  通常の窓がスマートライブラリで開き、その窓が記録する ―― シークレットウインドウが書いたわけではない。
- **書く口が「記録するか」を受ける**(2026-12-16、要求 Q38。計画 [.claude/plans/write-permission-plan-2026-12-16.md](../.claude/plans/write-permission-plan-2026-12-16.md))。
  窓口の書く口(`Records.insert`・`update`、`ItemRecords.register`・`backfill`、`DocumentFolder.write`・`saveLatest`)は `Recording`
  (`.kept` / `.discarded`)を必須の引数で受け、`.discarded` なら何も書かない(書かなかった `insert` は写しに無い id を返し、続く `update` は
  何もしない)。消す・付け替える・移し替えの口は引数を持たない。値を決めるのは機能で、本の痕跡(読書位置・ブックマーク・レイアウト・メタデータ・
  履歴・最後に開いていた本・キャッシュ)は `Recording.of(bookID:leavesNoRecord:)` ―― `leavesNoRecord`(シークレットウインドウ・記録を残さない本。
  開いた時点の `skipsPersistence`)か、**書く瞬間に**シークレットフォルダの中なら `.discarded` ――、本の痕跡でない書き込み(コレクションの行・
  規則・自動リネーム・フォルダの設定など)は常に `.kept`。窓は `AppState.recording(forBookID:)`、ビューアは `ViewerViewModel.recording` を渡す。
  削除の取り消しの戻しは、利用者が消したものを戻す操作なので `.kept`(唯一の例外)。
- 新しい永続化経路を足すときは、`isPrivateWindow` のコメントに列挙したうえで、書く口に `Recording` を渡す(本の痕跡なら `Recording.of`)。
  書く前に同じ判定の guard を重ねない(断って知らせる・淡色にする・無駄な仕事を避けるための判定は、同じ `Recording` を見る)。

### シークレットフォルダ(2026-10-03)

利用者の要望で、メタデータの編集ウインドウの「除外フォルダ設定」(メタデータの登録だけを止めていた)を作り直した。調査・決定事項の
全体は [.claude/plans/secret-folder-plan.md](../.claude/plans/secret-folder-plan.md)。

- **指定したフォルダの中(サブフォルダを含む)の本は、どの窓で開いても保存データに何も残さない。** 判定は窓ではなく本の場所で、
  開いた時点の値を本に持たせる(`MangaBook.isInSecretFolder`。`BookOpening.open` が読み込んだ直後に入れる)。**書き込みは書く瞬間の一覧で
  決める**(2026-12-16、要求 Q38・決定 A ―― `Recording.of`): 表示している間にフォルダを足すと、その時から何も書かず、書き込みを伴う項目は
  淡色になる(`AppState` が一覧の変化の知らせで画面に決め直させる)。題の「(シークレット)」・外観・メモリの上の切り替えは開いた時点のまま。
  外した場合は、シークレットフォルダの中で開いた本は今どおり次に開いたときから記録し(開いた時点の `skipsPersistence` が止める)、
  表示している間に足した本はその時から記録に戻る(開いた時点の値は止めていないので、書く瞬間の一覧だけで決まる。2026-12-16 の実機で確認)。
- 開いた本への書き込みは **`MangaBook.leavesNoRecord` に入れるだけ**で止まる。既存のコードは「窓がシークレット」(`isPrivateWindow`
  ―― 履歴の表示・ほかの本やフォルダへの操作)と「表示中の本が何も残さない」(`leavesNoRecord` ―― その本への書き込み)を既に分けて
  いた(その場限りの本のため)ので、窓の性質は**元のモードのまま**になる(利用者の決定: サイドパネルの履歴も隠さない)。
  `isPrivateWindow` を可変にする案は、約 180 か所の仕分けが要り、この振る舞いにも合わないので採らなかった。
- 見た目だけは実効の値で切り替える: 外観の揃い(`ContentView.showsAsPrivate` ―― **ビューアに出ている本**で決める。次の本の最初の
  見開きが揃うまで前の本を出しておくので、`currentBook` で替えると前の本が一瞬新しい外観になる)、タイトルの「(シークレット)」
  (こちらは題の本の名前と揃えて `currentBook` で決める)、ノーマルの窓で切り替わったときの知らせ。
- 同じ本の開き直しでシークレットかが変わったときは、ビューアを作り直す(`ViewerHandoff.viewIdentity` ―― ビューモデルの
  `skipsPersistence` は作るときに決まる)。
- 判定は `SecretFolderStore.Matcher`(フォルダを NFC・`/private` 抜き・末尾の `/` 抜きにそろえ、UTF-8 のバイト列で比べる)。
  **何冊も続けて確かめる所は 1 度作って使い回す**(2026-10-04 の監査: 以前は 1 冊ごとにフォルダの側も正規化し直し、正準等価で比べる
  `String.hasPrefix` で比べていたので、スマートライブラリの集め直し・メタデータ生成のたびにメインで 5 万冊・5 フォルダあたり約 0.4 秒。
  いまは約 0.07 秒)。ストアの `matcher` は `folders` より先に替える(`$folders` の知らせは値が替わる前に届くので、受け手が尋ねても
  新しい一覧で答える。受け手の `AppStores` の記録し直しも、届いた一覧で判定する)。
- 本を開かずに書く所も場所で断る(アプリの一覧の写しで、テストの作ったストアは書かない。テストは `Recording.$secretFoldersForTesting`
  で自分の一覧を渡す。読むのは `SecretFolderStore.currentAppWideMatcher` だけで、`isSecretAppWide`・`Recording.of` もそこを通る。**タスクの値は
  FileSystem の実行先へ届かない**ので、FileSystem の中で判定する所 ―― 動画の絵の先作りの `videoFiles`・走査役の登録・`makePendingItems` ―― は入る前に
  写しを取って渡す。2026-12-17): 書く口へ `Recording.of` を渡す所 ―― `BookLoader.load` のページ一覧キャッシュ(全経路が通る 1 か所。呼ぶ側は重ねて
  判定しない)、`PageLoader` のサムネイル・ページ寸法のディスクキャッシュ、ファイルブラウザの絵のディスクキャッシュ
  (`FileBrowserThumbnailProvider`)、動画の絵の先作り、表紙の指定(`CoverOverrideController.allowsCoverChanges`)、コレクション表紙の zip の
  読み込み(`ShelfCoverImportViewModel` ―― 候補から外し、書く口にも渡す。2026-10-04 の監査 TW-13)、メタデータの書き込み ――、
  断って冊数を知らせる所(`SecretFolderStore.isSecretAppWide`。コレクションの行は常に `.kept` なので書く口では止まらない) ―― コレクションへの
  追加(`CollectionStore.makePendingItems` と自動登録フォルダ)、表紙の抽出、スマートライブラリの一覧と `catalog.json`、メタデータ生成の母体と
  `MetadataCorpusStore`(まとめて書く文書なので、記録する前に絞る)。
- 既存の保存データは、開いた本としては**読むが書かない**(シークレットウインドウと同じ)。**例外は無い**(2026-12-16、利用者の決定):
  「ブックマーク・レイアウトの編集」ウインドウも追加・変更を淡色にして「シークレットフォルダの本のため、保存しません。」を出す
  (`BookLayoutEditorViewModel.canEdit`。本のパスか解決した場所のどちらかが中にあれば。削除は使える ―― 2026-10-04〜12-16 は既存の
  保存データの編集だけ書けた)。保存データの読み込みは、ファイルのシークレットフォルダを先に足し、その中の本のブックマーク・レイアウト・
  メタデータ・読書位置を取り込まず冊数を出す(`ImportSummary.secretFolderSkippedBookIDs`。コレクションは今どおり取り込む)。移動への追従は
  特別扱いしない(既にある行を付け替えるだけ)。
  環境設定のペイン(`SecretFolderSettingsView`)でフォルダごとの冊数を出し、`BookSavedDataEraser` と履歴の削除でまとめて消せる
  (「保存データの削除」ウインドウと同じく取り消せない。確認のアラートでそう伝える)。ビューアで開いている本は消さない(決めるのは
  `BookSavedDataEraser.deleteAllData` の中 1 か所。「保存データの削除」と自動の片付けも同じ ―― 2026-12-27)ので、確認の冊数から
  外し、外した冊数を「閉じてから」と添える(`openBooksNote`。2026-10-04 の監査 ST-8)。冊数はほかの窓での保存データの変化(ブックマーク・レイアウト・
  メタデータ・コレクションの知らせ)と、ゴミ箱を押した時点でも数え直す。知らせからの数え直しは止むまで待って 1 度にまとめる(2026-10-05 の
  監査 A4-F3。保存データの読み込みは本ごとに知らせを出すので、この画面を出したままだと本の数だけ全件を集め直した)。
- 移行: 以前の一覧(`MetadataRulesStore` の settings.json の `excludedFolders`)は起動時に 1 度だけ移し、最初に**見えている窓**へ
  知らせる。済んだ印は利用者が答えたときに付ける(Finder から開いた起動では最初の窓が隠れたまま閉じられるので)。
- **「常にシークレットウインドウで開く」**(環境設定、既定 OFF。`AppPreferences.secretFolderBooksOpenPrivately` と開き先
  `SecretFolderPrivatePlacement` ―― いちばん手前のシークレットウインドウのタブ / その窓の本と入れ替え / 毎回新しいシークレット
  ウインドウ。前の 2 つはシークレットウインドウが無ければ新しく作る)。ON なら、ノーマルの窓からシークレットフォルダの本を開こうと
  すると、その本をシークレットウインドウへ回し、ノーマルの窓は今の中身のまま。判定は `BookWindowOpener.shouldOpenPrivately`。
  - **新しい窓を作る所は、作る前に回す**(`BookWindowOpener.open`)。ノーマルの窓は一瞬も出ない。
    ブックマーク・レイアウトの編集ウインドウの「開く」(本の窓が 1 つも無いとき)も `BookWindowOpener.open` を通す(2026-10-04 の監査 O-3。
    以前は `openWindow` を直に呼んで、ノーマルの窓が一瞬できてから閉じ、ページへのジャンプは回した先を見つけられずに黙って消えた ――
    今は開いた先を性質を問わずに探して飛ぶ)。
    Finder から本を渡されての起動では、透明にしてある主ウインドウ(`AppDelegate.applicationWillFinishLaunching`)は回した先の窓が出た後の後始末で
    閉じる(CGWindowList で、透明のまま閉じることを実測)。新しいシークレットウインドウは**回さなければ出ていた位置**に出す
    (主ウインドウの代わりなら前回終了時の位置。ずらすと意味も無くずれたように見える ―― 利用者の指摘。今の画面に載らない位置なら
    使わない。`BookWindowOpener.openSecretBookPrivately`。タブで開くつもりだった要求は、元の窓に重ならないようずらした位置)。`onOpened` は回した先が開き
    終えてから呼ぶ(編集ウインドウが本も出ないまま閉じないように)。
  - 今の窓で開く所(`BookOpening.open`。次/前の本・サイドパネル・ホーム・ドロップ・履歴・Finder からの使い回し)は窓を作らないので、
    `BookOpening.privateRedirect` を出し、`ContentView` が受けて `BookWindowOpener.openSecretBookPrivately` を呼ぶ(`OpenWindowAction`
    は AppState に持たせない約束)。棚を読み替えた先がシークレットフォルダの本だったときもここで分かる(本を開くためだけに作られた
    窓で、まだ一度も本を出していなければ閉じる ―― **閉じるのは窓を作った要求の読み込みから回したときだけ**(`PrivateRedirect.
    closesUnusedWindow`。2026-10-04 の監査: 最初の本が開けずにホームへ戻った窓から後で開いた本を回したとき、使っていた窓が閉じた)。
    この形だけは窓が一瞬出る。棚の EPUB を飛ばして進んだ先も見る。棚のフォルダの
    アクセスは `AccessScope.handOff` で回した先へ渡す)。着地の指定(前の本の最後のページへ等)とスライドショーは、今ある
    シークレットウインドウで入れ替えるときだけ引き継ぐ(新しい窓・タブは自分で要求を開くので渡す口が無い)。
  - **Finder・Dock から渡された本は、シークレットフォルダの本だけを回し、残りはノーマルの窓で開く**。分かれて届いた回のうち先の回を
    回したら、回した本(と回した並びの本 ―― `ExternalOpenPreparation.routedPaths`)をまとめ直しから除き、残りをふつうの「開く」として
    開く(2026-10-04 の監査 O-9、レビューの R6-3)。1 つの回(まとめ直した回)の並びにシークレットの本とそれ以外が混ざっていたら、
    `ExternalOpenPreparation.splitBySecrecy` で 2 つの並びに分け、シークレットの本の並びだけを回して残りを開く(2026-10-05 の実機確認 ――
    先の回が取り消されて 1 つの回にまとまると、並びの先頭がシークレットの本なら並びごと回され、ふつうの本はシークレットウインドウの
    「次の本へ」の先にしか無かった)。残りの開く意図は**回し終えた後に**取る(回した側の `BookOpening.open` が今ある窓の意図を進めるので、
    頼まれた時点の意図では照合に落ちる)。詳しくは [04](04-book-loading.md) の「Dock・Finder からの「開く」」。
  - **次の本・前の本で回した本は「越えた」ことにする**(2026-10-04 の監査 O-10・決定 3。`BookOpening.passedOverBook`)。ノーマルの窓は
    今の本のままなので、以前は次にまた同じ本を探し当てて回し続け、その先へ進めなかった。同じ向きの次の一歩は回した本(一覧の並びなら
    その位置)から探し、逆向きは今の本から。この窓で次の読み込みを始めたら・本を閉じたら捨てる。
  - **サイドパネルのフォルダブラウザの通り抜けの移動**(画像のフォルダへ入るだけで本が映る。履歴に残さない要求)も回すが、**焦点を
    移さず、前回この窓から回したシークレットウインドウのタブを入れ替える**(2026-10-04 の監査 O-4・決定 4 の (b)。
    `BookWindowOpener.openSecretBookPrivatelyQuietly`)。同じ本を出しているシークレットウインドウがあれば何もしない。初回は開き先の
    設定どおりに開いてから元の窓へ焦点を戻す。以前は名指しの「開く」と同じ扱いで、入るたびにタブが増え、焦点が移った(実測)。入れ替える
    のは、回した後その窓で何も頼まれていない(開く意図が回した時点のまま。`BookOpening.openIntentWithoutClaiming` を控える)ときだけ ――
    利用者がそのタブで別の本を読み始めていたら入れ替えない(2026-10-04 のレビューの R7-5。以前は「何も出していないか、回した本を
    出している」で見たので、前の本を出したまま次を読み込んでいる最中・読み込みに失敗した後は見失い、タブを足していた)。初回のタブ・窓が
    できるまでに来た次の通り抜けは控えておき、窓が分かったらそこで開く(3 秒過ぎたら見失ったものとして次はまた新しく開く)。控えた
    通り抜けは捨てない: 3 秒過ぎても窓が分からなければその時点で同じ静かな経路で回し直し、開いた窓を見分けられなかったときもすぐ
    回し直す(レビューの RC-6。以前は次の通り抜けが来なければ黙って捨てていた。回し直すときに「常にシークレットウインドウで開く」が
    切れていたら鳴らすだけ)。回した先の控えは窓が開いた**後**に取る(窓を作った要求は、頼んだ時点の意図の番号をその窓が引き取るが ――
    docs/04、レビューの RC-2 ―― 引き取るのは控えより前なので、作った直後の窓を控えても最初の読み込みで外れない)。
  - 「直前の本へ戻る」は利用者の名指しの「開く」なので、通り抜けで開いた本でも履歴に残す要求で開き直す(レビューの R7-7。履歴に
    残さない要求のままだと、シークレットウインドウへ回すときに通り抜けの静かな回し方になり、押したのに裏で開いた)。
  - 設定は static(`AppPreferences.opensSecretFolderBooksPrivately` / `currentSecretFolderPrivatePlacement`)で読む。窓を作る所が
    インスタンスを持たないため。テストの中では常に OFF。
- **WindowGroup の値は表示中の本に揃える**(`ContentView.windowValue` / `ContentView.applyShownBookObservers`。同日、実機で判明): `openWindow(id:value:)` は
  同じ値の窓があれば新しく作らずにそれを前へ出すだけなので、値が作ったときの本のままだと、別の本へ移った窓が「その本の窓」として前に
  出て、本は開かなかった(「入れ替え」の後に入れ替えられた本を新しいシークレットウインドウで開けなかった。次の本へ移った窓でも同じ)。
  本を閉じてホームに戻ったら・最初の本が出ずに読み込みが終わったら値は nil(読み込み中は触らない)。

### StackNest の本(2026-10-18、2026-12-21)

StackNest が本の同一性(manifest の `bookIdentity`)を付けた本は、記録の鍵を `stacknest:<同一性>` にして、ブックマーク・レイアウト・回転・
読書状態をファイルの本と同じ窓口で残す(2026-12-21。Q46「正規の窓口そのものを拡張する」)。鍵はファイルを指さない(`PlaceKey.pointsToFile`):
同定の記録は「渡したアプリから開く」と答え(`ItemStatus.opensFromItsApp`)、一覧に出す名前を記録の列 `ItemRecord.name`(世代 12)に持つ。
差し替えの確かめは出さず、知っている本の母体(`KnownBooks`)にも入らない。保存データの JSON はブックマーク・レイアウトとも、本を読み込め
なくても記録の鍵のまま運ぶ(読書状態と同じ形。名前の欄 `name` はファイルを指さない鍵の本だけ)。前回の本・直前の本・コレクションは
使わない(`MangaBook.canBeReopened`)。**履歴には、参照ファイルに開き直しの券(`reopenTicket`)が付いた本だけを載せる**(2026-12-30。
`MangaBook.entersHistory`): 券は記録の列 `ItemRecord.reopenTicket`(世代 13)に持ち、本を開くたびに置き換え、券の付かない渡され方では前の券を
残す。期限の無い秘密なので、保存データの JSON・ログには出さない。行には題名を出し、鍵は見せない(`Entry.locationText`)。選ばれたら
StackNest に渡し直しを頼む(docs/10)。行を取り除くのは、StackNest が「本が無い」と答えたときだけ。メタデータにも登録しない(鍵がファイルを指さない本 ――
`ViewerViewModel.registersMetadata` の `PlaceKey.pointsToFile`。依頼者の決定 2026-12-21「メタデータは今回非対応」)。

同一性の付かない本(StackNest 0.17 以前)は今どおり**シークレットフォルダの本と同じく記録を残さない**(2026-10-18 の利用者の決定。
`MangaBook.hasRecordKey` → `leavesNoRecord`): 参照ファイルは開くたびに同じパスへ書き直され、前回と同じ本かを確かめられないため。窓の性質は
元のまま、外観はシークレットの揃い。タイトルはどちらも「(StackNest) 題名」。読書位置を StackNest へ返すのは保存データではないので普通の窓
では続ける(`ViewerViewModel.recordingRule`)。詳細と、置き場所の無い本としての淡色の一覧は
[10「StackNest の本と通信」](10-sandbox-and-security.md#stacknest-の本と通信)。

## 削除とリセット

| 操作 | 場所 | 範囲 |
|---|---|---|
| 本ごとの保存データの削除 | 環境設定「リセット」→「保存データの削除」ウインドウ | 選んだ本の読書位置・ブックマーク・レイアウト・メタデータ・コレクションの登録(コレクション表紙も)。実在判定は3値(exists/missing/unknown)で、アクセス権が無くて確認できない本を「消えた」と誤解させない |
| 履歴の削除 | 同「履歴の削除」ウインドウ | 選んだ履歴。ブックマークは解決しない |
| ブックマークの全削除など | 各編集ウインドウ | 「レイアウトを全削除…」は**狭義のレイアウト**(読み方向・見開き強制・ページ順・ページ単位の設定)だけ。コレクション表紙・切り出し位置・書き出し用のカバー・コントラスト補正は残す(`LayoutStore.discardPageLayout`。2026-10-04 の監査 BE-2 まで行ごと消していた。編集ウインドウの 2 つの確認と書き出し後の片付けは `BookDataDeletion` を通る ―― テストが呼び出し側の消し方を確かめる、レビュー R1-4) |
| すべてのデータを削除 | 環境設定「リセット」 | **フォルダのアクセス権を除く、このアプリがディスクに保存したすべて**(ストアの実ファイル・キャッシュ・コレクション表紙の2つの保管庫・ファイルブラウザの「置き換える」の退避の記録・UserDefaults)。予約(`pendingFullResetDefaultsKey`)して**終了時**に実行し、次回起動時にも再確認する(開いたまま消すと didSet やウインドウ位置の保存が書き戻す)。起動時の再確認は**どのストアよりも先**(`AppStores.init` の先頭。以前は環境設定などが読み終えた後の `modelContainer` の中だけで、書き戻されて環境設定が残っていた)、対象も予約時と同じ範囲(表紙の元画像・札のキャッシュを含む)。実行前の確認と、実行後の終了は必須 |
| 書き出し後の後始末 | 環境設定「レイアウト」形式ごとの「表示している本を書き出したとき」の保存データ・履歴の「削除」 | 書き出した本のぶんだけ。保存データはブックマーク・狭義のレイアウト・メタデータ・読書位置で、コレクションの登録・コレクション表紙・切り出し位置は残す(2026-10-04 の決定 7) |
