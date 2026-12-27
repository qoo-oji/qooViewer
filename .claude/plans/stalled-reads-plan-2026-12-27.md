# 応答しないかもしれない読み取りの共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 応答しない場所(共有・ディスク)が 1 つあっても、ほかの場所の項目の確かめ・自動の処理は進む(監査 5・29・30) |
| R2 | 応答しない場所への読み取りを、頼むたびに積み重ねない(監査 14・30) |
| R3 | 「応答しない」を「無い」と扱わない。前に分かっていた状態を残し、保存データ・履歴・一覧の行を消さない |
| R4 | 利用者が押した操作は、待つ間に印を出し、応答しなければ理由を言う。黙って止まらない(監査 6・25・31) |
| R5 | 期限・重ねない・途中までの答えの扱いは共通部品 1 か所に置き、呼ぶ側に旗・番号・期限の値を残さない(Q50) |
| R6 | 速さを落とさない(前後の計測で 1% 程度まで。Q51)。遅いが応答している場所は、時間で打ち切らない |
| R7 | アプリのコードの量を増やさない(P27)。段は 1 つ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| V1 | 履歴の裏の確かめ: 応答しない場所の本が 1 冊あると、全部の本の確かめが止まり、以後も走らない。共有が「応答しない」と失敗を返したときは、履歴の行を消す | ほかの場所の本は確かめ終わる。応答しない本は、戻らない場合も失敗が返った場合も行を残す | 画面・保存データ | サイドパネルの履歴、ホームの履歴、ファイル ▸ 最近使った項目 | docs/06-persistence.md:494・500 |
| V2 | コレクションの本の確かめ: 同じ形で止まり、淡色と同期の確認が全コレクションで古いまま | ほかの場所の本は更新する。応答しない本と同期フォルダは前の状態のまま(初めてなら「在る」と同じ見え方) | 画面 | コレクションの一覧、同期の帯と確認の一覧 | docs/14-library-collections.md:1224(「そこで待つ」と書いた範囲外の行を改める) |
| V3 | 自動登録: 走査は 30 秒で飛ばす。書き込み中のファイルの見直しとブックマーク作りで止まると、以後どのコレクションも自動登録されない | どの段で止まっても、ほかのフォルダの登録は進む。止まったフォルダは、応答が戻った後の契機で走査し直して拾う | 画面・保存データ | コレクション | docs/14-library-collections.md:1043 |
| V4 | 自動リネーム: 対象の 1 つが応答しないと、全部の対象の確かめ・下見・名前の変更が止まる | ほかの対象は動く。応答しない対象は前の状態のままで、OFF・移動の提案・「確認済み」のどれにもしない | ファイル・画面・保存データ | 自動リネームの設定と確認のシート、対象のフォルダ | docs/15-file-browser.md:1624 |
| V5 | スマートライブラリ: 対象フォルダの 1 つが応答しないと、一覧が集め終わらない。探し直すたびに読み取りが 1 本増える。「期限は設けない」と決めて書いてある | 応答したフォルダの本を並べる。応答しないフォルダの本は前の一覧のものを残し、記録も消さない。読み取りは増えない。「期限は設けない」の決定は取り下げる | 画面・作り直せるデータ | スマートライブラリの一覧・絞り込み | docs/14-library-collections.md:1494 |
| V6 | 「タグを更新」: 応答しない場所があると終わらず、探し直すまでボタンが押せない | 応答した本のタグを更新して終わる。応答しない本のタグは前のまま | 画面 | スマートライブラリの左ペイン | MANUAL.md:1370 |
| V7 | 「保存データの削除」: 応答しない場所の本があると、全部の本が「確認中」のまま | ほかの本は判定が出る。応答しない本は「不明」で、「見つからない」の数にも絞り込みにも入れない | 画面 | 保存データの削除のウインドウ | docs/08-export-and-import.md:415 |
| V8 | メタデータの編集の全冊の確かめ: 応答しない場所の本が 1 冊あると、どの本の灰色も更新されない | ほかの本は更新する。応答しない本は前の色のまま | 画面 | メタデータの編集 | docs/07-page-order-layout-bookmarks.md:529 |
| V9 | ファイルブラウザの一覧とツリー: 応答しないフォルダでは回転表示が出続ける。サイドパネルは、アプリを前に出すたびに読み取りが 1 本ずつ増える | 3 つとも同じ動き: 同じフォルダの読み取りは重ねない。30 秒進まなければ「応答しません」と出す。応答が戻れば、その一覧を出す | 画面 | ファイルブラウザの右ペインとツリー、サイドパネルのフォルダ | docs/15-file-browser.md:1478・2074 |
| V10 | 表紙の抽出: 読めなかった本の 2 回目の確かめで止まると、以後どの本の表紙も作られない | 1 回目と同じく見送り、次の本へ進む。その本は「失敗」にしない | 画面・作り直せるデータ | コレクションの表紙 | docs/14-library-collections.md:274 |
| V11 | ブックマークの編集でブックマークを足す: 応答しない場所の本では、戻るまで足されない | 30 秒進まなければ手がかり無しで足す(名前の一括変更と同じ) | 画面・保存データ | ブックマークとレイアウトの編集 | docs/06-persistence.md:574 |
| V12 | コレクションに足す・作る: 左ペインへのドロップと作成のシートには札と中止がある。「本を追加」のパネル、右クリックの「コレクションに登録」「コレクションを作成」、スマートライブラリの対象に足すには無い。どれも期限が無い | どの入口も「本を追加しています…」の札と中止を出し、応答しない場所の本は足さずに「応答しません」と知らせる | 画面・保存データ | ホーム、本を追加のパネル、ファイルブラウザ・サイドパネルの右クリック | MANUAL.md:897 |
| V13 | コレクションの「コピー」、メタデータの編集の「ファイルブラウザで表示」とまとめて登録、ツリーの Return、「フォルダへ移動」、落としたフォルダの下調べ: 応答しないと何も起きないまま待つ | どれも待っている印を出し、応答しなければ知らせる。コピーは応答した本を載せ、載らなかった本があれば知らせる | 画面・ペーストボード | コレクション、メタデータの編集、ファイルブラウザ、本のウインドウへのドロップ | MANUAL.md:137・924 |
| V14 | 保存データの書き出し・読み込み: 応答しない場所の本があると終わらない | 書き出しは手がかり無しで書いて終わる。読み込みは応答しない本だけを飛ばし、数を知らせる(見つからない本と同じ形)。コレクションの「上書き」だけは、応答しない本が 1 冊でもあれば、今のコレクションを消す前にやめて理由を出す(全部を消してから入れるので、飛ばすと登録が失われる) | ファイル・保存データ | 保存データの書き出し・読み込みのウインドウ | docs/08-export-and-import.md:251・310 |
| V15 | 待っている印が出るまでの時間が、すぐ・0.25 秒・0.3 秒・0.4 秒と画面ごとに違う | どれも 0.4 秒(理由が書いてあるのは「反応が無いと感じ始める手前」の 0.4 秒だけ)。1 つの部品の 1 つの値にする | 画面 | 本を開く札、道具のウインドウの帯、ページの待ち、ファイル操作の帯、ファイルブラウザの一覧とツリー、サイドパネル、スマートライブラリ、インスペクタ、書き出し・読み込み・削除の各ウインドウ、メタデータの編集と解析の設定、自動リネームの確認、ブックマークとレイアウトの編集、ページの拡大表示、表紙 | docs/04-book-loading.md:90、docs/05-page-display-and-memory.md:109、docs/09-ui-and-windows.md:355、docs/15-file-browser.md:1469・1479・1480 |
| V16 | タグの変更はインスペクタごとに 1 本の列。1 つが止まると、同じウインドウで別の本のタグも変えられない | 本ごとの列にする。同じ本への変更は今と同じく順に全部書く | ファイル | インスペクタのタグ | docs/14-library-collections.md:914 |
| V17 | 「応答しない」と見切るまでの時間が 2・4・5・10・15・20・30・45・60 秒と所ごとに違い、多くは合計の時間で切る | どれも 30 秒。「1 件も進まない時間」で数え、遅くても進んでいる間は切らない | 画面 | V1〜V14 の画面、書き出しの一覧と空き容量の確かめ、インスペクタ、表紙の読み込み、自動登録フォルダの欄、サイドパネル、動画の縦横の読み取り | docs/04-book-loading.md:102・481、docs/06-persistence.md:566、docs/07-page-order-layout-bookmarks.md:529、docs/09-ui-and-windows.md:360、docs/14-library-collections.md:866・914・1043・1062 |
| V18 | 「次の本へ」: 同じフォルダの中は 45 秒、コレクションなどの並びは 5 秒。応答しないときの文は並びだけ別で、本の名前を言わない | どちらも 30 秒。文はほかの入口と同じ「“…”のある場所が応答しません。」 | 画面 | 本のウインドウ | docs/04-book-loading.md:472・481、MANUAL.md:1985 |
| V19 | 押した操作の前の確かめが 2〜5 秒で切れ、眠っていた NAS だと、起動時に前回の本が開かない・決めてある保存先があるのに選択パネルが出る・許可してあるのに許可を求める | 30 秒まで待つ(0.4 秒を過ぎたら印を出し、中止できる) | 画面 | 起動時、書き出し、「アクセスを許可…」、アンマウント | docs/06-persistence.md:566、MANUAL.md:137 |
| V20 | Finder で移した・名前を変えた本やフォルダの保存データの追従: コレクションの本はネットワーク上でも追うが、ほかの本とフォルダの設定は「秒単位で止まる」という理由でネットワーク上を追わない | どれもネットワーク上でも追う(止まる場所は飛ばせるようになるので、分ける理由が無くなる)。直した本の手がかりも、ネットワーク上でも作る | 保存データ | ブックマーク・レイアウト・メタデータ・読書位置、対象フォルダ・自動登録フォルダ・シークレットフォルダの設定、自動リネームの対象 | docs/06-persistence.md:574 |
| V21 | インスペクタの情報: コレクションの本はネットワーク上でも読み直すが、スマートライブラリの本は読まず、消えた・変わったことが分からない | どちらも読み直す。読み方はタグと同じ(選んで 0.2 秒待ってから、1 度に 1 本) | 画面 | ホームのインスペクタ | MANUAL.md:1080、docs/14-library-collections.md:914 |
| V22 | メタデータの生成: 応答しなかった本を「無い」として、起動している間ずっと外す | 外さず、次の契機でもう一度確かめる | 保存データ | メタデータの編集 | docs/14-library-collections.md:1494 |
| V23 | コードの量: 行 0・型 0・func 0 | 行 −31・型 +11・func +35(共通部品 `StalledReads.swift` の型 9 と、アクセスを許可するボタンを 1 つにした `GrantAccessButton` ほか。呼ぶ側の閉包を名前のある関数に分けた分が func に数えられる) | 作り直せるデータ | アプリのコード | なし |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| each | `FileSystem.each(_ items: [Item], at: (Item) -> String, urgency:, _ body: (Item, borrowing FileAccess) -> Answer) async -> [Answer?]`。並びは items と同じ。nil は「応答しなかった」(戻らないとき・共有が `EIO`・`ETIMEDOUT` などの失敗を返したとき)。窓口の中の決まり: 場所(リンクを解いたボリューム)ごとに分けて同時に走らせる。止まったら、共有ならその場所の残り、ローカルならその 1 件だけを nil にする。前に止まった読み取りがまだ残っている場所には、裏の頼みでは新しく始めず nil を返す(付け外しの知らせで忘れる) | `AppStores.probeExistence`(574 行)と `BookExportViewModel.reload`(468〜528 行)の 1 冊ずつの期限と、止まった場所を飛ばす決まりを移す。`StoredBookLocator.check`(55 行)は残し、中を each に載せる |
| limit | `FileSystem.stallLimit: Duration`(30 秒)。最後に 1 件進んでからの時間で数える。進んだ印は、取っ手 `FileAccess` の読み取り(情報・在るか・一覧の 1 項目・ブックマークの解決・拡張属性)が返るたびに窓口が付ける。`withDeadline` の既定の値もこれ | `StoredBookLocator.limit`(20 行)・`CollectionCoverExtractor.resolutionLimit`(134 行)・`BookOpening.sequenceProbeLimit`(1336 行)ほか、所ごとの値を消す |
| read | `@MainActor final class ReadTurns<Key>`。`start(_ key, whenBusy:, _ work)`(頼むだけ)・`read(…) async -> Value?`(答えを待つ)・`isReading`・`isAskedAgain`・`cancelAll`・`settle`。同じ鍵の読み取りは 1 本だけ。`.latestWins`(既定)は走っているものが返った後、いちばん新しい頼みだけを 1 回読み、間の頼みは nil。`.join` は走っているものの答えを待つ | `RecentFilesStore.scheduleRefresh`・`CollectionStore.scheduleExistenceRefresh`・`BookExportViewModel.reload`・`CollectionAutoFolderScanner.scheduleScan`・`AutoRenameService.refreshAvailability`・`FileBrowserState.reload`・`FileBrowserTreeView.loadChildren` の旗と「もう一度」の旗、`SidePanelBrowserState.reload`、`SmartLibraryCatalog.scan`・`FolderAccessStore.backgroundResolution` の走っているものの控え、`HomeInspectorRemoteTagReads.perform` を移す |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 何冊もの確かめ | 全部を 1 回で読み期限なし 12(履歴・コレクション・掃除・メタデータの編集・自動リネーム・見直し・ブックマーク作り・タグを更新・保存データの書き出しと読み込み・三角の調べ直し・スマートライブラリの対象)、全部を 1 回で合計に期限 1(`StoredBookLocator.check`)、1 冊ずつ期限で止まった場所を飛ばす 2(書き出し・メタデータ生成) | 全部を 1 回で合計に期限・1 冊ずつ期限・場所ごとに分けて進まない時間で切る | 14・13・0 | 場所ごとに分けて進まない時間で切る | V1・V2・V3・V4・V6・V7・V8・V10・V11・V12・V13・V14・V17・V18・V19・V20・V22 |
| 同じ読み取りの重なり | 旗と「もう一度」の旗 7、前を取り消して始める 2、走っているものを待つ 3、順番を待ち最新だけ読む 1 | 前を取り消して始める・旗を呼ぶ側に残す・鍵ごとに 1 本 | 11・6・0 | 鍵ごとに 1 本 | V5・V9・V21 |
| 長い走査(フォルダ・探索) | 合計 30 秒で切り次に待ち直す 1、期限なし 2 | 合計の時間で切る・進まない時間で切る | 2・0 | 進まない時間で切る | V3・V5・V17 |
| 待つ間の印 | 本のウインドウの札(`BookOpening.waitToOpen`)、道具のウインドウの帯(`PendingBookOpens`)、遅れて出る印(`DelayedProgressIndicator`)、すぐ出る印、印なし。出るまでの時間は 4 通り | 今のまま・本のウインドウは waitToOpen で道具のウインドウは PendingBookOpens で一覧は DelayedProgressIndicator | 20・0 | 本のウインドウは waitToOpen で道具のウインドウは PendingBookOpens で一覧は DelayedProgressIndicator | V12・V13・V15 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/FileSystem/StalledReads.swift | each | 移す元 `AppStores.probeExistence`・`BookExportViewModel.reload` |
| qooViewer/Services/FileSystem/StalledReads.swift | limit | 移す元 `StoredBookLocator.limit`・`CollectionCoverExtractor.resolutionLimit` |
| qooViewer/Services/FileSystem/StalledReads.swift | read | 移す元 `FileBrowserState.reload`・`HomeInspectorRemoteTagReads.perform`・`SmartLibraryCatalog.scan`・`FolderAccessStore.backgroundResolution` |
| qooViewer/Services/FileSystem/FileSystem.swift | noteProgress | 無し(Services/FileSystem・Identity・Persistence を見た。スレッドごとの `Cancellation` に、最後に進んだ時刻を足す) |
| qooViewer/Services/FileSystem/ItemInfo.swift | info | 使う共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/ItemInfo.swift | exists | 同上 |
| qooViewer/Services/FileSystem/Listing.swift | forEachItem | 同上 |
| qooViewer/Services/FileSystem/Access.swift | resolveBookmark | 同上 |
| qooViewer/Services/FileSystem/FileAccess.swift | extendedAttribute | 同上 |
| qooViewerTests/FileOperations/StalledReadsTests.swift | 新しいテスト | テスト |
| qooViewerTests/StalledReadTimingTests.swift | 前後の計測 | テスト |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | (ファイルの先頭) | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/DroppedBooks.swift | (ファイルの先頭) | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | (ファイルの先頭) | 使う `FileSystem.each`(V14) |
| qooViewer/ViewModels/BookOpenFailure.swift | (ファイルの先頭) | 使う既存の「応答しません」の文。複数のときの文を 1 か所に置く(V12・V13) |
| qooViewer/ViewModels/ViewerExport.swift | (ファイルの先頭) | 使う `BookExportRequest.make` の待ちの札(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | (ファイルの先頭) | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | (ファイルの先頭) | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSheets.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`(V4・V15) |
| qooViewer/Views/BookLoadingOverlay.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | (ファイルの先頭) | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/Export/BookExportRequest.swift | (ファイルの先頭) | 使う `BookOpening.waitToOpen`(V19) |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | (ファイルの先頭) | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/LibraryCleanupWindow.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/LibraryExportWindow.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/LibraryImportWindow.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/MetadataRules/NameCheckView.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PageHoverPreview.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PendingBookOpens.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ShelfCoverExportWindow.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ShelfCoverImportWindow.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ViewerView.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | (ファイルの先頭) | 使う `BookLoadingOverlay`・`CollectionStore.makePendingItems`(V12) |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | (ファイルの先頭) | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewerTests/AppStateOpenTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/AppStoresWiringTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/BookOpeningCheckTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/CollectionAutoFolderScanTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/CollectionDropClassifierTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/ExternalMoveTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/FileBrowser/AutoRenameServiceTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/FileBrowser/FinderTagStoreTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/FileOperations/PlacingTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/HomeBookTransferTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/HomeInteractionTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/MetadataEditorModelTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/MetadataGeneratorTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/ReadSideTimingTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/SecretFolderTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/SidePanelBrowserStateTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/SmartLibraryTagsTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/SmartLibraryTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/StackNestOpeningTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/StackNestRecordsTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/StalledPlacesTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/Support/FileAccessOnTestThread.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/Support/MetadataGeneratorSupport.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/Support/StallTesting.swift | 変えた期待値・呼び方 | テスト |
| qooViewerTests/ViewerExportTests.swift | 変えた期待値・呼び方 | テスト |
| qooViewer/App/AppStores.swift | existenceProbeLimit | 使う `FileSystem.each`(V2・V7・V19)。所ごとの期限を消す |
| qooViewer/App/AppStores.swift | launchFolderAccessWaitLimit | 使う `FileSystem.each`(V2・V7・V19)。所ごとの期限を消す |
| qooViewer/App/QooViewerApp.swift | openStackNestReferences | 使う `ExternalOpenPreparation`・`DroppedBooks`(V13・V19) |
| qooViewer/App/QooViewerApp.swift | runExternalOpen | 使う `ExternalOpenPreparation`・`DroppedBooks`(V13・V19) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | previewForConfirmation | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | refreshConfirmations | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/CollectionAutoFolderScanner.swift | folderScanLimit | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | releaseResources | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | runningFolderScans | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | settle | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionCoverExtractor.swift | resolutionLimit | 使う `FileSystem.stallLimit`(V10)。所ごとの期限を消す |
| qooViewer/Services/CollectionDropClassifier.swift | (ファイルの先頭) | 使う `FileSystem.each`(V12)。応答しないものを分ける |
| qooViewer/Services/CollectionDropClassifier.swift | booksToAdd | 使う `FileSystem.each`(V12)。応答しないものを分ける |
| qooViewer/Services/CollectionDropClassifier.swift | classify | 使う `FileSystem.each`(V12)。応答しないものを分ける |
| qooViewer/Services/CollectionDropClassifier.swift | classifyOne | 使う `FileSystem.each`(V12)。応答しないものを分ける |
| qooViewer/Services/CollectionDropClassifier.swift | notResponding | 使う `FileSystem.each`(V12)。応答しないものを分ける |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | isExtractableArchive | 使う `FileSystem.read(at:)`(V9)。右ペイン・ツリー・サイドパネルの読み方を 1 つにする |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | read | 使う `FileSystem.read(at:)`(V9)。右ペイン・ツリー・サイドパネルの読み方を 1 つにする |
| qooViewer/Services/FileBrowserThumbnails/VideoDimensionReader.swift | assetTimeoutSeconds | 使う `FileSystem.stallLimit`(V17) |
| qooViewer/Services/FileSystem/FileSystem.swift | currentProgress | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | init | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | perform | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | progress | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | race | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | ticksPerDeadline | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/FileSystem.swift | withDeadline | 共通部品そのもの。`withDeadline` の数え方を「進まない時間」に替える |
| qooViewer/Services/FileSystem/Listing.swift | checkCancellation | 共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/ReadableFile.swift | done | 共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/StalledReads.swift | (ファイルの先頭) | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | begin | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | count | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | current | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | finish | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | forgetStalledPlaces | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | forgetStuck | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | giveUp | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | init | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | isStuck | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | keep | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | newest | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | note | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | outer | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | readEach | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | readersPerPlace | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | root | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | running | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | serial | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | share | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | stallLimit | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | stalling | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | take | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | value | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | wait | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/Volumes.swift | noteResponding | 共通部品そのもの。止まった場所を忘れる・応答が戻った知らせを `VolumeNotices` に載せる |
| qooViewer/Services/FileSystem/Volumes.swift | subscript | 共通部品そのもの。止まった場所を忘れる・応答が戻った知らせを `VolumeNotices` に載せる |
| qooViewer/Services/FinderReveal.swift | isDirectory | 移す元 `FinderReveal.reveal` の中の確かめ。「ファイルブラウザで表示」も使う(V13) |
| qooViewer/Services/Identity/ItemFacts.swift | current | 共通部品そのもの。リンクを辿る既存の処理を `resolvingLinks` として each も使う |
| qooViewer/Services/Identity/ItemFacts.swift | refused | 共通部品そのもの。リンクを辿る既存の処理を `resolvingLinks` として each も使う |
| qooViewer/Services/LastUsedFolderMemory.swift | resolveLimit | 使う `FileSystem.read(at:)`(V19)。所ごとの期限を消す |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | locateAll | 使う `FileSystem.each`(V14) |
| qooViewer/Services/LibraryImportExport/CollectionsBackup.swift | makePendingItems | 使う `FileSystem.each`(V14) |
| qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift | releaseLimit | 使う `FileSystem.withDeadline` の既定(V19) |
| qooViewer/Services/SmartLibraryScanner.swift | (ファイルの先頭) | 使う `FileSystem.each`(V5・V6) |
| qooViewer/Services/SmartLibraryScanner.swift | readTags | 使う `FileSystem.each`(V5・V6) |
| qooViewer/Services/SmartLibraryScanner.swift | readingTags | 使う `FileSystem.each`(V5・V6) |
| qooViewer/Services/StoredBookLocator.swift | limit | 使う `FileSystem.each`(V17・V18)。1 冊の確かめの口を 1 つにする |
| qooViewer/Services/StoredBookLocator.swift | material | 使う `FileSystem.each`(V17・V18)。1 冊の確かめの口を 1 つにする |
| qooViewer/Services/StoredBookLocator.swift | status | 使う `FileSystem.each`(V17・V18)。1 冊の確かめの口を 1 つにする |
| qooViewer/ViewModels/AppState.swift | addCurrentBook | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`(V19) |
| qooViewer/ViewModels/AppState.swift | ensureAccess | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`(V19) |
| qooViewer/ViewModels/AppState.swift | lastBookProbeLimit | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`(V19) |
| qooViewer/ViewModels/BookExportViewModel.swift | diskSpaceCheckLimit | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | eligibilityCheckLimit | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookOpening.swift | isStillWanted | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/BookOpening.swift | openInSequence | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/BookOpening.swift | openWaitPurpose | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/BookOpening.swift | sequenceProbeLimit | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/BookOpening.swift | siblingProbeKey | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/BookOpening.swift | skippedNotice | 使う `StoredBookLocator`・`waitToOpen`(V13・V18) |
| qooViewer/ViewModels/CollectionFolderSync.swift | canonical | 使う `FileSystem.read(at:)`(V2) |
| qooViewer/ViewModels/CollectionStore.swift | refusal | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CoverOverrideController.swift | bookLoadLimit | 使う `FileSystem.withDeadline` の既定(V17) |
| qooViewer/ViewModels/ExternalMoveSweeper.swift | isLocallyReachable | 使う `FileSystem.each`(V20)。ネットワークを除く判定を消す |
| qooViewer/ViewModels/FileBrowserOperations.swift | activityRevealDelay | 使う `WaitIndicator`(V15) |
| qooViewer/ViewModels/FileBrowserOperations.swift | beginActivity | 使う `WaitIndicator`(V15) |
| qooViewer/ViewModels/FileBrowserReveal.swift | revealInFileBrowser | 使う `FinderReveal.isDirectory`・`waitToOpen`(V13) |
| qooViewer/ViewModels/FileBrowserReveal.swift | revealWithoutWindow | 使う `FinderReveal.isDirectory`・`waitToOpen`(V13) |
| qooViewer/ViewModels/FolderAccessStore.swift | inFlightResolutions | 使う `ReadTurns`・`waitToOpen`(V19) |
| qooViewer/ViewModels/FolderAccessStore.swift | resolutionReuseWindow | 使う `ReadTurns`・`waitToOpen`(V19) |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | evaluateAll | 使う `FileSystem.each`(V7) |
| qooViewer/ViewModels/MetadataGenerator.swift | init | 使う `FileSystem.each`(V22) |
| qooViewer/ViewModels/MetadataGenerator.swift | probe | 使う `FileSystem.each`(V22) |
| qooViewer/ViewModels/MetadataGenerator.swift | run | 使う `FileSystem.each`(V22) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | currentDirectory | 使う `ReadTurns`・`FileBrowserListing.read`(V9) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | isNotResponding | 使う `ReadTurns`・`FileBrowserListing.read`(V9) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | listingTurns | 使う `ReadTurns`・`FileBrowserListing.read`(V9) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | requestFolderAccess | 使う `ReadTurns`・`FileBrowserListing.read`(V9) |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | tagRefreshReader | 使う `SmartLibraryScanner`(V6)。別の読み手を消す |
| qooViewer/ViewModels/ViewerViewModel.swift | pageImageWaitDelay | 使う `WaitIndicator`(V15) |
| qooViewer/ViewModels/ViewerViewModel.swift | updatePageImageWait | 使う `WaitIndicator`(V15) |
| qooViewer/Views/BookmarkListView.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/BookmarkListView.swift | pageToolbarItems | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ContentView.swift | lastActiveBookProbeLimit | 使う `BookOpening.waitToOpen`(V13・V19) |
| qooViewer/Views/Export/ExportWindowContent.swift | body | 使う `DelayedProgressIndicator`(V15) |
| qooViewer/Views/Export/ExportWindowContent.swift | pageList | 使う `DelayedProgressIndicator`(V15) |
| qooViewer/Views/Export/OpenBookExportSheet.swift | body | 使う `DelayedProgressIndicator`(V15) |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | openTreeRow | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | reportNotResponding | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | requestAccessToCurrentFolder | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | addToSmartLibrary | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | bookFolderCannotBeSmartTarget | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | presentExport | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | reportRefused | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | addToCollection | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | body | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | items | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | previousExistenceCheckWait | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | showInFileBrowser | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | volumeChanges | 使う `FileSystem.each`・`PendingBookOpens`・`WaitIndicator`(V8・V13・V15)。着脱の知らせはほかの 2 つの型と同じく差し込めるようにする |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/SidePanelView.swift | addToSmartLibrary | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15) |
| qooViewer/Views/SidePanelView.swift | folderSection | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15) |
| qooViewer/Views/SidePanelView.swift | imageCheckDeadline | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15) |
| qooViewer/Views/SidePanelView.swift | linkedFeatureItems | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15) |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | body | 使う `GrantAccessButton`・`FileSystem.read(at:)`(V17・V19) |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | grantAccess | 使う `GrantAccessButton`・`FileSystem.read(at:)`(V17・V19) |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | limit | 使う `GrantAccessButton`・`FileSystem.read(at:)`(V17・V19) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | startExport | 使う `BookExportRequest.make` の待ちの札(V19) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | body | 使う `BookOpening.waitToOpen`・`FileSystem.each`(V12) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | books | 使う `BookOpening.waitToOpen`・`FileSystem.each`(V12) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | refusal | 使う `BookOpening.waitToOpen`・`FileSystem.each`(V12) |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | add | 使う `FileSystem.each`(V13) |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | cache | 使う `FileSystem.each`(V13) |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | message | 使う `FileSystem.each`(V13) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | timeLimit | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | init | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | isSameItem | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | lastApply | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | read | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | readLimit | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | reads | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | remoteReads | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | running | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | shared | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | turns | 使う `ReadTurns`(V16・V17・V21)。`HomeInspectorRemoteTagReads` を移す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addToCollection | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | header | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | isCancelled | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | isSpinnerDue | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | load | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | startExport | 使う `BookOpening.waitToOpen`・`DelayedProgressIndicator`(V12・V15・V19) |
| qooViewer/Views/Welcome/WelcomeView.swift | add | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Views/Welcome/WelcomeView.swift | addDropped | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Views/Welcome/WelcomeView.swift | addKnownBooks | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Views/Welcome/WelcomeView.swift | createCollections | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Views/Welcome/WelcomeView.swift | ignoredCount | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Views/Welcome/WelcomeView.swift | refusal | 使う `BookOpening.waitToOpen`・`PendingItems`(V12)。断りの文を 1 つにする |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | availability | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/DroppedBooks.swift | booksIn | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | kind | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | multiple | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | notice | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | prepare | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | prepareForNewWindow | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/DroppedBooks.swift | refusal | 使う `FileSystem.each`・`BookOpenFailure`(V13)。新しいタブ・窓とドロップで 2 か所にあった断りの文を 1 つにする |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | read | 使う `FileSystem.each`(V14) |
| qooViewer/ViewModels/BookOpenFailure.swift | init | 使う既存の「応答しません」の文。複数のときの文を 1 か所に置く(V12・V13) |
| qooViewer/ViewModels/BookOpenFailure.swift | notRespondingMessage | 使う既存の「応答しません」の文。複数のときの文を 1 か所に置く(V12・V13) |
| qooViewer/ViewModels/ViewerExport.swift | startBookExport | 使う `BookExportRequest.make` の待ちの札(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | addFolder | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | body | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | folder | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | folderAccess | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | message | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | onGranted | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | request | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | title | 3 か所(設定・自動登録の欄・自動リネームの窓)の「アクセスを許可…」を 1 つの `GrantAccessButton` にする(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | body | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | folderAccess | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | grantAccess | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | message | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | problem | 使う `GrantAccessButton`(V19) |
| qooViewer/Views/AutoRename/AutoRenameSheets.swift | body | 使う `DelayedProgressIndicator`(V4・V15) |
| qooViewer/Views/AutoRename/AutoRenameSheets.swift | isNotResponding | 使う `DelayedProgressIndicator`(V4・V15) |
| qooViewer/Views/BookLoadingOverlay.swift | appearanceDelay | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/BookLoadingOverlay.swift | scheduleVisibility | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/BookLoadingOverlay.swift | title | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | afterDelay | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | body | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | boxed | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | controlSize | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | delay | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/DelayedProgressIndicator.swift | shownAfterWaitDelay | 移す元 `BookLoadingOverlay.appearanceDelay` ほか所ごとの遅れ。`WaitIndicator` の 1 か所にする(V15) |
| qooViewer/Views/Export/BookExportRequest.swift | make | 使う `BookOpening.waitToOpen`(V19) |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | loadErrorMessage | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/LibraryCleanupWindow.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/LibraryExportWindow.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/LibraryImportWindow.swift | addSkipped | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/MetadataRules/NameCheckView.swift | header | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PageHoverPreview.swift | balloon | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PageHoverPreview.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PendingBookOpens.swift | begin | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/PendingBookOpens.swift | waitIndicatorDelay | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ShelfCoverExportWindow.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ShelfCoverImportWindow.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/ViewerView.swift | contextMenuContent | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | add | 使う `BookLoadingOverlay`・`CollectionStore.makePendingItems`(V12) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | addBooks | 使う `BookLoadingOverlay`・`CollectionStore.makePendingItems`(V12) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | addingTask | 使う `BookLoadingOverlay`・`CollectionStore.makePendingItems`(V12) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | body | 使う `BookLoadingOverlay`・`CollectionStore.makePendingItems`(V12) |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | body | 使う `DelayedProgressIndicator`・`WaitIndicator`(V15) |
| qooViewerTests/Support/Eventually.swift | 変えた期待値・呼び方 | テスト |
| qooViewer/Services/AutoRename/AutoRenameService.swift | availabilityTask | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | availabilityTurns | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | needsAnotherAvailabilityPass | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | refreshAvailability | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | subscript | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | waitUntilIdle | 使う `FileSystem.each`・`read(at:)`(V4) |
| qooViewer/Services/CollectionAutoFolderScanner.swift | isScanning | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | makeFolderWatch | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | needsAnotherScan | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | recheck | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | scan | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | scanTargets | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | scanTask | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | scanTurns | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | setLibraryFeatureEnabled | 使う `FileSystem.each`(V3)。所ごとの期限と待ち直しの控えを消す |
| qooViewer/Services/FileSystem/StalledReads.swift | cancelAll | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | isAskedAgain | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | isReading | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | settle | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | start | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | waiting | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/ViewModels/BookExportViewModel.swift | applyEligibleBookIDs | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | followRelocation | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | isReloading | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | loadRows | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | needsAnotherReload | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/BookExportViewModel.swift | reloadTurns | 移す元(表 3 の each)。使う `FileSystem.each`(V17) |
| qooViewer/ViewModels/CollectionStore.swift | endExistenceRefresh | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | existenceRefreshTask | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | existenceTurns | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | finishExistenceRefresh | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | isRefreshingExistence | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | needsAnotherExistenceRefresh | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | refreshExistence | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | releaseResources | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | setLibraryFeatureEnabled | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/CollectionStore.swift | settleExistenceRefresh | 使う `FileSystem.each`(V2・V12) |
| qooViewer/ViewModels/FileBrowserState.swift | apply | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | canGoUp | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | generation | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | handleChangedPaths | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | inFlightFolderID | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | isReadingFolder | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | load | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | loadTurns | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | needsReloadAfterLoad | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | releaseResources | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | settle | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FileBrowserState.swift | settleRenameRequest | 使う `ReadTurns`・`FileBrowserListing.read`(V9)。旗と番号を消す |
| qooViewer/ViewModels/FolderAccessStore.swift | finishBackgroundResolution | 使う `ReadTurns`・`waitToOpen`(V19) |
| qooViewer/ViewModels/FolderAccessStore.swift | resolutionTurns | 使う `ReadTurns`・`waitToOpen`(V19) |
| qooViewer/ViewModels/RecentFilesStore.swift | finishRefresh | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/RecentFilesStore.swift | isRefreshing | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/RecentFilesStore.swift | needsAnotherRefresh | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/RecentFilesStore.swift | refresh | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/RecentFilesStore.swift | refreshTurns | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/RecentFilesStore.swift | subscriptions | 使う `FileSystem.each`・`ReadTurns`(V1)。旗を消す |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | invalidateScan | 使う `SmartLibraryScanner`(V6)。別の読み手を消す |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | scanTurns | 使う `SmartLibraryScanner`(V6)。別の読み手を消す |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | scanning | 使う `SmartLibraryScanner`(V6)。別の読み手を消す |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | adoptPaneListing | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | dismantleNSView | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | expandedChildren | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | loadChildren | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | readChildren | 使う `BookOpening.waitToOpen`・`FileSystem.read(at:)`・`BookOpenFailure`(V12・V13・V15) |
| qooViewer/Services/FileSystem/ItemInfo.swift | init | 共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/Listing.swift | requireFolder | 共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/Listing.swift | walkWithEnumerator | 共通部品そのもの(進んだ印を付ける) |
| qooViewer/Services/FileSystem/StalledReads.swift | notePlaceFailure | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | placeFailed | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/Services/FileSystem/StalledReads.swift | takePlaceFailure | 新しい共通部品の中身(表 3 の each・limit・read)。移す元は表 3 の最後の列 |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | hasUnansweredRoots | 使う `SmartLibraryScanner`(V6)。別の読み手を消す |
| qooViewer/ViewModels/ViewerExport.swift | isFetchingImage | 使う `BookExportRequest.make` の待ちの札(V19) |
| qooViewer/ViewModels/ViewerExport.swift | writeImage | 使う `BookExportRequest.make` の待ちの札(V19) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| each・R1・V17・何冊もの確かめ | `aStalledPlaceLeavesTheOthersAnswered(…)`(片方の場所の読みを合図まで止め、もう片方の答えが全部そろい、止めた側が nil) | CI |
| each・R2 | `aStalledPlaceIsNotReadAgainInTheBackground(…)`(止めたまま 10 回頼み、始まるのは 1 本。戻した後の頼みは読む) | CI |
| limit・R6・V17・長い走査(フォルダ・探索) | `slowButMovingWorkIsNeverCutOff(…)`(時計を渡し、合計が期限を超えても 1 件ずつ進んでいれば切らない。小さな一覧を続ける棚の読みも) | CI |
| read・同じ読み取りの重なり・V9 | `oneReadPerKeyWhileItRuns(…)`(止めた読みに 10 回頼んで始まるのは 1 本。戻ると最新の頼みだけ読む。古い読みは待たない) | CI |
| V1・R3 | `historyKeepsRowsThatDoNotRespond(…)`(戻らない・失敗が返る、の両方) | CI |
| V2 | `existenceKeepsTheLastAnswerOnAStalledPlace(…)` | CI |
| V3 | `autoAddGoesOnPastAStalledFolder(…)`(走査・見直し・ブックマーク作りの 3 か所) | CI |
| V4 | `autoRenameNeverConfirmsAStalledTarget(…)`(ほかの対象は変わり、止まった対象は確認済みにならない) | CI |
| V5 | `smartLibraryKeepsBooksOfAStalledRoot(…)`(記録も消えない) | CI |
| V6 | `updatingTagsFinishesPastAStalledBook(…)` | CI |
| V7 | `cleanupNeverCallsAStalledBookMissing(…)` | CI |
| V8 | `metadataEditorUpdatesTheOtherBooks(…)` | CI |
| V10 | `coversGoOnPastAStalledBook(…)` | CI |
| V11 | `aBookmarkIsAddedWithoutAnIdentifierWhenStalled(…)` | CI |
| V12・V13・R4・待つ間の印 | `addingFromAStalledPlaceSaysSo(…)`(札・中止・知らせ) | CI。見た目は実機(札と知らせの位置。始める前に声をかける) |
| V14・R3 | `backupFinishesPastAStalledBook(…)`、`overwritingNeverErasesWhileABookIsStalled(…)`(今のコレクションが残る) | CI |
| V15 | `WaitIndicator`(遅れの値はここの `delay` の 1 つだけ。`git grep` で、待つ印の遅れをほかに書いた所が無いことを確かめる) | 手元の検索。見た目は実機(同じ回)。値は 1 か所の定数なので、テストは定数を写すだけになる |
| V16 | `tagWritesQueuePerItem(…)`(同じ本への 2 つの変更が両方書かれる) | CI |
| V18 | `theNextBookNamesTheStalledBook(…)` | CI |
| V19 | `aSlowPlaceStillAnswersBeforeAsking(…)`(合図で遅れて答える場所で、選択パネル・許可のパネルが出ない) | CI。起動時は実機(同じ回) |
| V20 | `savedDataFollowsMovesOnNetworkVolumes(…)`(共有とみなすテスト用のフォルダで) | CI |
| V21 | `theInspectorRereadsNetworkBooks(…)` | CI |
| V22 | `aStalledBookIsProbedAgain(…)` | CI |
| R6 | `readsAreNotSlower(…)`(1 万件の確かめ・1 万項目の一覧・フォルダ 20 個の自動登録の走査。前後を交互に繰り返して中央値で比べる) | 手元(時間は合否にせず添付) |
| V17・V18 | `theCheckAnswersEachBookAndTimesOut`(期限の引数が無くなった分を書き換えた) | CI |
| V17 | `theMaterialCarriesTheRecordedAnchors`(同じ) | CI |
| V20 | `unmountedVolumesAreSkipped` を `savedDataFollowsMovesOnNetworkVolumes` に置き換えた(ネットワーク上も追う) | CI |
| V6 | `invalidationReleasesTheRefreshButton`・`readTagsChecksCancellationPerBook` を `updatingTagsFinishesPastAStalledBook` に置き換えた(1 冊ずつの中止は `each` の役) | CI |
| V23 | `make-plan.py --count f48393d8` | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | ゴミ箱への移動 120 秒、動画の絵 8 秒、メモリの集計 1.5 秒、StackNest 15 秒、終了時の片付け 10 秒 | 待つ相手が「場所の応答」ではない。順に、`NSWorkspace.recycle` の完了の知らせ・QuickLook の拡張・アプリの中の答え・StackNest のアプリ・終了を待たせる長さ(各定数のコメント) |
| 範囲外 | ネットワーク上では調べないままにする所: ツリーの三角・サイドパネルの章フォルダの印・「フォルダへ移動…」の候補・フォルダの大きさ・見張り | 応答の有無ではなく、行や 1 文字ごとの往復で遅くなるのを避けるため(`DirectoryProbe` の型コメント・`probeChapterBooks`・docs/14:866)。見張りは共有では知らせが届かない(docs/15:402) |
| 根拠を求められた判断 | 残す違い: 止まったとき、共有は場所の残りを飛ばし、ローカルはその 1 件だけを飛ばす | ローカルのボリュームには、ほかのアプリが中身を出すクラウドのフォルダがある。1 件で全部を飛ばすと、この Mac の本が全部「応答しない」になる |
| 根拠を求められた判断 | 残す違い: 重なった読み取りは、返ってから読み直す(`.latestWins`)。スマートライブラリの探索だけは走っているものの答えを使う(`.join`) | 一覧・許可の解決は、読んでいる間の変化を拾う(docs/15:402。許可は、待つ間にボリュームが付いていれば答えが変わる)。探索は画面ごとの集め直しが同じ探索を頼むもので、変化は `invalidateScan` が捨てて知らせる |
| 範囲外 | `ReadTurns` に載せないもの: `PageLoader` の伸長の重なり、`CoverOverrideController` の書き込み中の控え、リソースモニタの集計 | 順に、自分の actor の中の伸長・書き込み・アプリのコンテナの中(走っている間の頼みは捨てるだけ) |
| 根拠を求められた判断 | 残す違い: タグの書き込みは畳まずに全部を順に書く | 畳むと、先に押した変更が失われる |
| 根拠を求められた判断 | 30 秒 | macOS の SMB が「サーバーから何の返事も無い」とみなす時間(`man nsmb.conf` の max_resp_timeout の既定。ソースの SMB_RESP_WAIT_TIMO) |
| 根拠を求められた判断 | 待つ印の 0.4 秒 | 理由が書いてある値はこれだけ(`BookLoadingOverlay.appearanceDelay`)。ふつうのページの伸長は 0.2 秒まで(`ViewerHandoff.maximumWait` のコメント)なので、ちらつかない |
| 根拠を求められた判断 | 自動登録の走査を、同じ共有でもフォルダごとに同時に読むか、ほかと同じく順に読むか | 先にほかと同じ形で作って計測し、今より 1% を超えて遅い場合だけ、同時に読む数を窓口の中で全部の呼び出しに対して上げる(自動登録だけの特別扱いにしない) |
| 根拠を求められた判断 | 自動登録の走査(20 フォルダ・1,000 冊)は 0.8 ms 遅い(15.9 → 16.7 ms)まま受け入れる。スマートライブラリの走査(1 万ファイル)は 368.7 → 369.7 ms で差なし | 旧版と新版を交互に 4 回ずつ走らせた平均(最適化ビルド)。2026-12-27、依頼者の合意 |
| 根拠を求められた判断 | 監査 29・30 はコードを読んで確かめた。止まった共有での再現はしていない | 表 6 のテストを先に書き、直す前の実装で落ちることを確かめてから直す |
| 先送り | 見つからない本を知らせる文の統一(監査 33)、履歴が「権限が無い」で行を消すこと(監査 3) | 次の部品「本を探して渡す」の番号 |
