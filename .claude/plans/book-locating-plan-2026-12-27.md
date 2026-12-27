# 本を探して渡す所の共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 記録している本を開く・示す・写すとき、どの画面から頼んでも同じ探し方をする: 記録のブックマークで今の場所を探し、繋がっていない共有へは繋ぎに行く(監査 37・52) |
| R2 | 見つからなかった本は、何冊のうちの何冊でも、必ず理由を言う(監査 33) |
| R3 | 「無い」と「分からない(許可が無い・ブックマークが使えない・応答しない)」を分ける。分からない本を「見つかりません」と書かず、履歴の行も消さない(監査 3・4) |
| R4 | 確かめている最中に動いた本を「無い」としない(監査 7) |
| R5 | 同じ本かは綴りの違いを除いて比べる(監査 38) |
| R6 | ページを指定して開く頼みは、開く要求にページを載せる 1 つの形だけにする。時間で見切らない(監査 45) |
| R7 | コードを増やさない(P27)。機能と速さを落とさない(Q51)。段は 1 つ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| B1 | 履歴の行: 許可が無くて読めない本・ブックマークが使えず元の場所にも無い本の行を、裏の確かめでも、開こうとしたときにも消す | どちらでも残す。開こうとすると、場所を読めないので開けないと知らせる(文は今と同じ)。消した本・ゴミ箱の本の行は、今までどおり消える。例外: ブックマークが使えず(別の Mac へ移した後など)、許可したフォルダの外にあった本は、消したのかどうか分からないので、行が残る(右クリックの「履歴から削除」で消せる) | 画面・保存データ | サイドパネルの履歴、ホームの履歴、ファイル ▸ 最近使った項目 | docs/06-persistence.md:501、docs/06-persistence.md:494。MANUAL.md:678 |
| B2 | 確かめている最中に、同じボリュームの中で名前を変えた・移した本を「無い」と見る。履歴では行が消える(並列のテストで 8,031 回中 27 回) | ブックマークが指した所に無ければ、その場でもう 1 度だけ解き直す。動いた先が見つかる | 画面・保存データ | 履歴。コレクションの淡色、保存データの削除の「見つからない」など、同じ判定を使う所すべて | docs/06-persistence.md:494 |
| B3 | インスペクタ: コレクションの本は、許可が無い・応答しない・分からないときも「見つかりません」と出す。スマートライブラリの本は分ける | どちらも、無い・ゴミ箱の中・ボリュームが繋がっていないときだけ「見つかりません」。分からないとき、コレクションの本は情報の節を出さず(応答しないときと同じ)、スマートライブラリの本は前に調べた値のまま(今と同じ)。Finder で動かしたスマートライブラリの本は、記録のブックマークがあれば動いた先の情報を出す(今は「見つかりません」) | 画面 | ホームのインスペクタの情報 | docs/14-library-collections.md:827・866 |
| B4 | インスペクタの名前の下の 1 行(種類と大きさ): フォルダの本の大きさは、コレクションの本では出る。スマートライブラリの本では、読み直すと消える(下の情報の節の大きさはどちらも出る) | どちらも出す。ネットワーク上とプライバシー保護の場所では、今と同じく数えない | 画面 | ホームのインスペクタ | docs/14-library-collections.md:827・866 |
| B5 | スマートライブラリで何冊かを選んで、コピー・コレクションに登録・Finder で表示・情報を見る: 1 冊でも見つかれば、見つからない本を黙って落とす(応答しない本だけは知らせる) | コレクションのコピーと同じ: 見つかった本で進み、最初の 1 冊の理由をウインドウの下に知らせる。1 冊も無いときのダイアログは今のまま。ただしコレクションのコピーで、1 冊も見つからない理由が「応答しない」のときは、ダイアログではなく下の知らせにする(ほかの操作と同じ) | 画面 | スマートライブラリ、コレクション | MANUAL.md:1936、docs/14-library-collections.md:1600 |
| B6 | メタデータの編集の「Finder で表示」: 見つからない本が混ざっていると、黙って落とす | 見つかった本を示し、最初の 1 冊の理由を一覧の下に知らせる。見つからない本だけを選んだときに、残っているいちばん近いフォルダを開くのは今のまま(利用者の要望 2026-09-22) | 画面 | メタデータの編集 | MANUAL.md:1577、docs/07-page-order-layout-bookmarks.md:358 |
| B7 | 繋がっていない共有の上の本を開く: コレクション・ブックマークの編集・メタデータの編集からは繋ぎに行く。履歴からは行かず「ボリュームが見つかりません」とだけ言う | 履歴からも繋ぎに行く。繋がらなければ、今と同じ「ボリュームが見つかりません」を出す(行は残す)。電源の切れた NAS では、macOS の「サーバへの接続で問題が起きました」が約 30 秒後に出ることがある(コレクションから開いたときと同じ) | 画面 | サイドパネルの履歴、ホームの履歴、旧ウェルカム画面、ファイル ▸ 最近使った項目 | docs/10-sandbox-and-security.md:121、docs/06-persistence.md:505、MANUAL.md:677 |
| B8 | スマートライブラリの本は、パスだけで探す。繋がっていない共有へは繋ぎに行けず、Finder で動かした直後の本は見つからない | ほかの画面と同じく、記録のブックマークがあればそれで探す(動いた先で開き、共有へは繋ぎに行く)。記録の無い本は今のままパスで探す | 画面 | スマートライブラリの開く・右クリックの各項目、開いた後の「次の本へ」「前の本へ」 | docs/04-book-loading.md:471、docs/14-library-collections.md:1595 |
| B9 | 「Finder で表示」「ファイルブラウザで表示」: 履歴と、開いている本は、記録したパス(開いたときのパス)のまま示す。Finder で動かした本では、何も起きないか、警告音だけ | どちらも今の場所を探して示す。場所を読めない本(許可の外で、ブックマークも使えない)は、今と同じく記録したパスで示す。見つからなければ理由を知らせる(消した本なら、開こうとしたときと同じく履歴の行も消える)。待つ間は「本を探しています…」と中止を出す。ホームの履歴の吹き出しは、どちらの項目でも閉じる(今は「ファイルブラウザで表示」だけ閉じる) | 画面・保存データ | サイドパネルの履歴、ホームの履歴、ファイルメニュー、ビューアの右クリック | MANUAL.md:137・1936、docs/10-sandbox-and-security.md:123・178、docs/15-file-browser.md:1170 |
| B10 | メタデータの編集: 「Finder で表示」は記録したパスのまま示す。「ファイルブラウザで表示」「コレクションに登録」は動いた先を探すが、繋がっていない共有へは繋ぎに行かない(「開く」は行く) | 3 つとも「開く」と同じ: 動いた先を探し、繋がっていない共有へは繋ぎに行く。探せない本は、今と同じく記録したパスを使う | 画面 | メタデータの編集 | MANUAL.md:1577、docs/10-sandbox-and-security.md:123 |
| B11 | 同じ本を開いているウインドウを、パスの文字の完全な一致で探す。濁点の持ち方や /private の有無だけが違うパスで開くと、同じ本が 2 つのウインドウで開く | 綴りの違いを除いて比べ、開いているウインドウを前に出す | 画面 | 本を開くすべての入口、サイドパネルの「今の本」の強調、ブックマークの編集の「読書中」 | docs/03-architecture.md:210 |
| B12 | ブックマークの編集でページをダブルクリック: 開いた後、25 ミリ秒ごとに 5 秒だけ見張って飛ぶ。5 秒で開かない本は、指定のページへ飛ばない | 開く要求にページを載せる(ファイルブラウザで画像を開くときと同じ)。何秒かかっても、最初からそのページで開く。その本をもう開いているウインドウがあれば、今と同じくそこで飛ぶ(シークレットウインドウへ回る本・動いた本も) | 画面 | ブックマーク・レイアウトの編集 | MANUAL.md:782、docs/07-page-order-layout-bookmarks.md:293 |
| B13 | 同じ操作で、編集のウインドウは飛んだ後に閉じる。本を開けなかったときは開いたまま残る | 開き始めたら閉じる(左の一覧で本をダブルクリックしたときと同じ)。開けなかった理由は、本のウインドウに出る。場所が見つからないときは、今と同じく編集のウインドウにアラートを出して閉じない | 画面 | ブックマーク・レイアウトの編集 | docs/07-page-order-layout-bookmarks.md:293 |
| B14 | 繋がっていないボリュームのフォルダ: ファイルブラウザのコードには「見つかりません」と出す分岐があるが、先に「コンピュータ」へ移るので画面には出ない(監査 57) | 見え方は変わらない。使われない分岐を消す | なし | なし(ファイルブラウザ・サイドパネル) | なし |
| B15 | コードの量: 行 0・型 0・func 0 | どれも増やさない(見込みは、行が約 70 減、型が 3 減、func が 3 減。実装の後に数え直す) | なし | アプリのコード | なし |
| B16 | 別のボリュームへ本を移している間(元を消してから、保存データの付け替えが済むまで)に、裏の確かめが重なるか、履歴からその本を開こうとすると、履歴の行が消えうる(コードを読んで見つけた。再現はしていない) | ファイル操作などの作業が走っている間と、付け替えの間は、どちらでも行を消さない。終わった時点で必ず確かめ直す(移した本は新しい場所の行になり、消した本の行はそこで消える)。副作用: 消した本の行が消えるのが、書き出し・読み込みも含め、走っている作業が終わるまで延びる | 画面・保存データ | サイドパネルの履歴、ホームの履歴、ファイル ▸ 最近使った項目 | docs/06-persistence.md:494、MANUAL.md:678 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| locate | `BookOpening.locate(_ books: [(bookID: String, name: String)], records:, for: AppState?, purpose:, intent:, isEnabled:, missing: ((Int, BookOpenFailure) -> Void)?, perform: ([URL]) -> Void)`。記録のブックマークで探す → 見つかった URL を渡す(スコープを開くのは受け取った側)→ 見つからない本があれば最初の 1 冊の理由を知らせる。1 冊も無く `missing` があれば(応答しないとき以外)そちらへ。ブックマークの無い本があれば、フォルダの許可の裏の解決を待ってから確かめる | 今の `BookOpening.locate`(BookOpening.swift:1265、コレクションの 1 冊用)を何冊でも・どの画面でも使える形へ広げる。移す元: `CollectionDetailView.copy`(612)の確かめ、`SmartLibraryPane.withResolvedURLs`(1802)の確かめと許可の待ち |
| waitUntilIdle | `RunningWorkRegistry.waitUntilIdle() async`(走っている作業が無くなるまで待つ) | 移す元: `ResetDataSettingsView.quitAfterReset`(218)の待ち。履歴(B16)と 2 か所で使う |
| pendingMoves | `RecentFilesStore.pendingMoves: () -> Task<Void, Never>?`(本の場所が変わりうる作業・付け替えが走っていれば、その終わり。無ければ nil)。`AppStores` が渡す。行を消す直前に訊き、あれば消さずに、終わってから `scheduleRefresh` | 無し(`Services/RunningWorkRegistry.swift`・`ReadTurns`・`FileSystemChangeCenter` を見た。どれも「付け替えまで済んだか」を答えない)。中身は `waitUntilIdle` と `BookRecordRelocator` の今ある `tail` |
| resolveForOpening | `RecentFilesStore.resolveForOpening(_:reportingTo:replacesBook:purpose:then:)`。`purpose`(札の文。既定は「開いています」)だけを足す | 今の同名の関数(RecentFilesStore.swift:248)。Finder で表示も同じ口を通す |
| isGone | `ItemStatus.isGone: Bool`(無い・ゴミ箱の中・ボリュームが繋がっていない) | 移す元: `LastBookPresence.probe`(LastBookPresence.swift:35)と `HomeInspectorBookView.readSmartBook`(333)の同じ分け方の写し 2 つ |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 記録している本の探し方 | 記録のブックマーク+繋ぎに行く 5(コレクションの 1 冊・コレクションのコピー・サイドパネルのコレクション・ブックマークの編集・メタデータの編集の「開く」)、記録のブックマーク+繋ぎに行かない 4(履歴・並びの次の本のうちコレクションの本・メタデータの編集の「ファイルブラウザで表示」「コレクションに登録」)、パスだけ 5(スマートライブラリ・並びの次の本のうちスマートライブラリの本・履歴の Finder で表示・開いている本の Finder で表示・メタデータの編集の Finder で表示) | 記録のブックマーク+繋ぎに行く・記録のブックマーク+繋ぎに行かない・パスだけ | 1・10・9 | 記録のブックマーク+繋ぎに行く | B7・B8・B9・B10(残る 1 は、並びの次の本が繋ぎに行かないこと。表 7) |
| 何冊かのうち見つからない本 | 見つかった分で進み、最初の理由を知らせる 1(コレクションのコピー)、応答しない本だけ知らせる 1(スマートライブラリ)、黙って落とす 1(メタデータの編集の Finder で表示) | 最初の理由を知らせる・応答しない本だけ知らせる・黙って落とす | 0・2・2 | 最初の理由を知らせる | B5・B6 |
| 無いのか分からないのか | 無い・ゴミ箱・未接続だけを「無い」 2(スマートライブラリの情報・直前の本へ戻る)、使えない本をすべて「無い」 1(コレクションの情報)、許可が無い・分からないも消す 2(履歴の裏の確かめ・開くとき) | 無い/ゴミ箱/未接続だけを「無い」・使えない本をすべて「無い」 | 0・2 | 無い/ゴミ箱/未接続だけを「無い」 | B1・B3・B4(履歴は、未接続の本の行も今までどおり残す) |
| 同じ本を開いているか | 文字の完全な一致 7(`openAppState` 2 つ・StackNest の開き直し・サイドパネルの履歴/コレクション/フォルダの今の本の行/フォルダの見出し)、場所の鍵 `PlaceKey`(ほかの同定すべて) | 文字の完全な一致・場所の鍵 | 7・0 | 場所の鍵 | B11 |
| ページを指定して開く | 開く要求にページを載せる 3(ファイルブラウザで画像を開く・フォルダの画像をすべて開く・フォルダの中の画像を開く)、開いた後に見張って飛ぶ 1(ブックマークの編集) | 開く要求にページを載せる・開いた後に見張って飛ぶ | 0・3 | 開く要求にページを載せる | B12・B13 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/ViewModels/BookOpening.swift | locate | 広げる(表 3 の locate)。使う `StoredBookLocator.materials`・`check`・`waitToOpen` |
| qooViewer/ViewModels/BookOpening.swift | sequenceMaterial | 消す(コレクションの本を id で引き直すところは `nextReachable` へ残す ―― 開いた後に移した本を追うため)。使う `StoredBookLocator.status(forBookID:)`(B8) |
| qooViewer/ViewModels/BookOpening.swift | nextReachable | 使う `StoredBookLocator.status(forBookID:)`(B8) |
| qooViewer/ViewModels/BookOpening.swift | pendingInitialPage | コメントだけ(見張る形が無くなる) |
| qooViewer/ViewModels/FileBrowserReveal.swift | revealCurrentBookInFileBrowser | 使う `BookOpening.locate`(B9) |
| qooViewer/ViewModels/AppState+StackNestReopen.swift | reloadIfStackNestReferenceChanged | 使う `PlaceKey`(B11) |
| qooViewer/ViewModels/ViewerViewModel.swift | init | ページを鍵(`PageRef.sortKey`)で探す(B12) |
| qooViewer/Models/MangaBook.swift | startPageID | `PageRef.id` ではなくページの鍵を返す(名前も `startPageKey` に。渡された本の開く位置を保つ。B12) |
| qooViewer/Services/BookOpenRequest.swift | initialPagePath | コメントだけ(フォルダの本のパス = ページの鍵。書庫の本はページの鍵を載せる) |
| qooViewer/Services/Identity/ItemStatus.swift | isGone | 表 3 の isGone |
| qooViewer/Services/Identity/ItemStatus.swift | judge | ブックマークの指す所に無ければ 1 度だけ解き直す(B2)。使う同じファイルの `resolve`・`statWithinScope` |
| qooViewer/Services/LastBookPresence.swift | probe | 使う `ItemStatus.isGone` |
| qooViewer/ViewModels/RecentFilesStore.swift | finishRefresh | 作業中・付け替え中は行を消さず、終わってから確かめ直す(B16)。使う `pendingMoves` |
| qooViewer/ViewModels/BookRecordRelocator.swift | tail | 残っている付け替えの終わりを外から読めるようにする(B16) |
| qooViewer/ViewModels/BookRecordRelocator.swift | apply | どの終わり方でも(`defer`)、自分が最後の付け替えのときだけ `tail` を空にする(B16) |
| qooViewer/App/AppStores.swift | init | 付け替え役を作った後で、履歴へ `pendingMoves` を渡す(B16) |
| qooViewer/Views/BookmarkListView.swift | JumpCandidates | 消す。使う `LaunchCoordinator.openAppState(forBookAt:isPrivate:)`(B12) |
| qooViewer/Views/BookmarkListView.swift | waitAndJump | 消す。使う `BookOpenRequest.initialPagePath`(B12) |
| qooViewer/Views/BookmarkListView.swift | open | 開く直前に、その本を出しているウインドウ(シークレットへ回る本ならシークレットの)を探し、あればそこで飛ぶ。使う `LaunchCoordinator.openAppState(forBookAt:isPrivate:)`・`BookWindowOpener.shouldOpenSecretBookPrivately`・`BookOpenRequest.initialPagePath`・`PageKeyRelocation.relocated`(B12・B13) |
| qooViewer/Views/BookmarkListView.swift | openBookAndJump | ページの番号と鍵を渡す(B12) |
| qooViewer/Views/HistoryEntryRow.swift | HistoryEntryMenuItems | 使う `RevealMenuItems`・`RecentFilesStore.resolveForOpening`(B9) |
| qooViewer/Views/Welcome/RecentBooksPopover.swift | row | 使う `RecentFilesStore.resolveForOpening`(B9) |
| qooViewer/Views/SidePanelView.swift | isCurrent | 使う `PlaceKey`(B11) |
| qooViewer/Views/SidePanelView.swift | isCurrentBookRow | 使う `PlaceKey`(B11) |
| qooViewer/Views/SidePanelView.swift | isCurrentBookFolder | 使う `PlaceKey`(B11) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | bookRow | 使う `PlaceKey`(B11) |
| qooViewer/ViewModels/LaunchCoordinator.swift | openAppState | 使う `PlaceKey`(B11) |
| qooViewer/ViewModels/BookOpenFailure.swift | removesEntry | `.unreadable` を残す側へ(B1) |
| qooViewer/ViewModels/RecentFilesStore.swift | revalidate | 消すかは `BookOpenFailure.removesEntry` で決める。在ると分かった後の種別の読みが失敗しても消さない(B1・B2) |
| qooViewer/ViewModels/RecentFilesStore.swift | probeForOpening | 繋ぎに行く。失敗して未接続なら「ボリュームが見つかりません」(B7) |
| qooViewer/ViewModels/RecentFilesStore.swift | removeIfGone | 使う `pendingMoves`(B16) |
| qooViewer/ViewModels/RecentFilesStore.swift | pendingMoves | 表 3 の pendingMoves |
| qooViewer/Services/RunningWorkRegistry.swift | waitUntilIdle | 表 3 の waitUntilIdle |
| qooViewer/Views/ResetDataSettingsView.swift | quitAfterReset | 使う `RunningWorkRegistry.waitUntilIdle` |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | copy | スコープを開けたまま写す(B8)。使う `HomeBookPasteboard.copy` の `scopedURLs` |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | contextMenu | 「このアプリケーションで開く」をスコープを開けたまま渡す(B8) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | withResolvedURL | 使う `BookOpening.locate` |
| qooViewer/Views/Welcome/CollectionDetailView.swift | withExistingURL | 使う `BookOpening.locate` |
| qooViewer/Views/Welcome/CollectionDetailView.swift | copy | 使う `BookOpening.locate`。確かめと知らせは移す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | withResolvedURLs | 使う `BookOpening.locate`。確かめと許可の待ちは移す(B5・B8) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | loadCollectionItemFacts | `loadSmartBookFacts` と 1 つにする(B3・B4)。使う `ItemStatus.judge`・`isGone` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | loadSmartBookFacts | `loadCollectionItemFacts` と 1 つにする(B3・B4) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | readSmartBook | 消す(`readCollectionItem` と 1 つにする) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | readCollectionItem | `readSmartBook` と 1 つにする(B3・B4)。使う `ItemStatus.judge`・`isGone` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | SmartBookReading | 消す |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | showInFinder | 使う `locateBooks`・`BookOpenFailure`(B6・B10) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | locateBooks | 繋ぎに行く(B10)。使う `StoredBookLocator.check`。1 冊の `locateBook` は消し、`bookURL` もこれを使う |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | volumeUnavailable | 消す(B14) |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | classify | `.volumeUnavailable` の枝を消す(B14) |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | loadErrorMessage | `.volumeUnavailable` の枝を消す(B14) |
| qooViewer/ViewModels/FileBrowserState.swift | reload | `.volumeUnavailable` の枝を消す(B14) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | reload | `.volumeUnavailable` の枝を消す(B14) |
| qooViewerTests/BookLocatingTests.swift | 新しいテスト(表 6) | テスト |
| qooViewerTests/BookOpeningCheckTests.swift | 履歴の行を残す理由の期待値(B1) | テスト |
| qooViewerTests/RecentFilesAndAccessTests.swift | 使えないブックマークの行の期待値(B1)と、確かめ直しを待つ行を外す(B2) | テスト |
| qooViewerTests/BookListRowsTests.swift | 確かめ直しを待つ行を外す(B2) | テスト |
| qooViewerTests/ViewerViewModelTests.swift | ページを鍵で指定する(B12) | テスト |
| qooViewerTests/StackNestOpeningTests.swift | 渡された本の開く位置を鍵で確かめる(B12) | テスト |
| qooViewerTests/LaunchCoordinatorTests.swift | 綴りの違うパスの場合を足す(B11) | テスト |
| qooViewer/ViewModels/CoverOverrideController.swift | (ファイルの先頭) | コメントだけ(`locateBook` の名前が無くなる) |
| qooViewer/Models/MangaBook.swift | startPageKey | `startPageID` の改名(B12) |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | isExtractableArchive | 隣の宣言(`classify` の説明の行だけ。B14) |
| qooViewer/Services/RunningWorkRegistry.swift | end | 作業が無くなったら待ち手を起こす(waitUntilIdle の片方) |
| qooViewer/Services/RunningWorkRegistry.swift | idleWaiters | waitUntilIdle の待ち手 |
| qooViewer/ViewModels/AppState.swift | locateCurrentBook | 移す元: `revealCurrentBookInFinder` と `revealCurrentBookInFileBrowser` の場所の決め方。使う `BookOpening.locate`(B9) |
| qooViewer/ViewModels/BookRecordRelocator.swift | applyCount | `apply` が最後の付け替えかを見分ける(B16) |
| qooViewer/ViewModels/BookRecordRelocator.swift | records | 隣の宣言(`tail` の位置。B16) |
| qooViewer/ViewModels/CollectionStore.swift | anyBookmarkData | 消す(使い手の sequenceMaterial が無くなる) |
| qooViewer/ViewModels/RecentFilesStore.swift | waitsForMoves | 移す元: 無し。`removeIfGone` と `finishRefresh` の 2 か所で使う(B16) |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys | 隣の宣言(`initialPageKey` の改名。B12) |
| qooViewer/Views/BookmarkListView.swift | accepts | 隣の宣言(`JumpCandidates` を消した所) |
| qooViewer/Views/BookmarkListView.swift | installDoubleClickMonitor | `openBook(at:)` を呼ぶ(B12) |
| qooViewer/Views/BookmarkListView.swift | pageList | `openBook(at:)` を呼ぶ(B12) |
| qooViewer/Views/BookmarkListView.swift | show | `open` の中の関数(飛んで閉じる。B12・B13) |
| qooViewer/Views/ContentView.swift | makeViewerModel | `initialPageKey` を渡す(B12) |
| qooViewer/Views/HistoryEntryRow.swift | appState | 札と知らせを出す窓(B9) |
| qooViewer/Views/HistoryEntryRow.swift | recentFiles | 隣の宣言(`HistoryEntryMenuItems` の値。B9) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | addToCollection | 使う `locateBooks`(B10) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | bookURL | 消す(`locateBooks` を使う。B10) |
| qooViewer/Views/SidePanelView.swift | folderRow | 使う `PlaceKey`(B11) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | locate | `withExistingURL` と `copy` の同じ呼び方をまとめる。使う `BookOpening.locate` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | body | `loadFacts` を呼ぶ(B3・B4) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | collectionItemAnchors | 消す(`material` にする) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | loadFacts | `loadCollectionItemFacts` と `loadSmartBookFacts` を 1 つにしたもの(B3・B4) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | material | `collectionItemAnchors` の代わり。使う `StoredBookLocator.materials` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | read | `readCollectionItem` と `readSmartBook` を 1 つにしたもの。使う `ItemStatus.judge`(B3・B4) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | tagTarget | `material` を読む |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | folderSizePolicy | スマートライブラリの本も節に数えさせない(`read` が数える。B4。コードレビュー 2026-12-27) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | bookmark | コメントだけ(スマートライブラリの本も渡す。B3) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addToCollection | 結果を `postViewerNotice` で、見つからない本の知らせとつなげて出す(B5) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | folderAccess | 消す(許可の待ちは `BookOpening.locate` が行う) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | title | 隣の宣言(`toast` を消した所) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | toast | 消す(`postViewerNotice` を使う。B5) |
| qooViewerTests/AppStateOpenTests.swift | 並びの次の本が記録を引くための `records`(B8) | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 引数の名前(B12) | テスト |
| qooViewerTests/FileBrowser/FileBrowserListingTests.swift | `classify` の引数(B14) | テスト |
| qooViewerTests/Identity/ItemStatusTests.swift | 解き直しの分だけ尋ねる回数が増える(B2) | テスト |
| qooViewerTests/Support/ViewerHarness.swift | 引数の名前(B12) | テスト |
| qooViewer/ViewModels/RecentFilesStore.swift | scheduleRefresh | 呼び出し元が 1 つだけの `revalidate`・`finishRefresh` を中へ戻した(2026-12-27、依頼者の指示) |
| qooViewer/ViewModels/RecentFilesStore.swift | resolveForOpening | アプリに呼び手の無い `resolveForOpening(_:)` を消し、`probeForOpening`・`removeIfGone` を中へ戻した(同) |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | content | `loadErrorMessage` を中へ戻した(同) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | contextMenu | `showInFinder`・`showInFileBrowser`・`addToCollection` を中へ戻した(同) |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | rowView | `bookRow` を中へ戻した(同) |
| qooViewer/Views/SidePanelView.swift | folderSection | `folderRow` を中へ戻した(同) |
| qooViewer/Views/SidePanelView.swift | body | 履歴の行の `row(for:)` を中へ戻した(同) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | extraRows | 隣の宣言(`loadFacts` を `body` の `.task` へ戻した所。同) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | contextMenu | `collectionMenuNodes`・`addToCollection` を中へ戻した(同) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | collectionMenuNodes | 消す(同) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | createCollection | 隣の宣言(同) |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | (ファイルの先頭) | コメントだけ(`folderRow` の名前) |
| qooViewerTests/Support/RecentFilesOpening.swift | resolveForOpening | アプリから消した `resolveForOpening(_:)` の代わり。使う `resolveForOpening(_:reportingTo:…)` |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| B1・R3・無いのか分からないのか | `historyKeepsRowsItCannotJudge(…)`(使えないブックマーク。裏の確かめと開くときの両方。許可が無い本は `aPathOutsideThePermissionIsNoPermission` と `everyStatusHasOneReason` が、同じ「場所を読めない」になることを見る) | CI |
| B1 | `everyStatusHasOneReason`(期待値を「読めない本の行も残す」へ書き換える) | CI |
| B1 | `aBookWithAnUnusableBookmarkOpensFromItsPath`(行が残る期待値へ書き換える。確かめ直しの終わりは、別の消えた本の行が落ちたことで待つ) | CI |
| B2・R4 | `aBookMovedDuringTheCheckIsFound(…)`(解いた後・見る前に動かす。直す前の実装で落ちることを先に確かめる) | CI |
| B2 | `bookListsFollowInAppMoves`(確かめ直しを待つ行を外す。手元で、約 3 ミリ秒ごとに改名し続けながら判定を繰り返した: 直す前 1,949 / 46,290 回、直した後 136 / 45,361 回が「無い」。残りは解き直しにも改名が重なった分) | CI・手元 |
| B16・R4・pendingMoves・waitUntilIdle | `aRowIsKeptWhileItemsAreBeingMoved(…)`(元が消えた時点で、裏の確かめを終わらせる・履歴から開く、の両方で行が残る。付け替えの後は新しい場所の行になる。別の作業の間に消した本の行は、作業が終わった時点で消える。直す前の実装で落ちることを先に確かめる) | CI |
| B16 | `relocationsStayInOrderAndSettle(…)`(続けて 2 つの付け替え・消しただけの変更の後に、残りが無しへ戻り、順番も保つ) | CI |
| B3・B4・isGone | `theInspectorTellsMissingFromUnknown(…)`(両方が使う読みで、動いた・無い・分からない とフォルダの大きさ。答えの全部は `onlyGoneItemsAreMissing`) | CI |
| B5・B6・R2・locate・何冊かのうち見つからない本 | `theFirstMissingBookIsNamed(…)`(全部ある・一部だけ・1 冊も無い・応答しない) | CI(B5)。B6 の知らせと見た目は実機(部品が画面の中にある。始める前に声をかける) |
| B7・R1・resolveForOpening・記録している本の探し方 | 手元の確かめ(使い捨てのディスクイメージを外してから履歴で開くと、付き直って開く) | 実機(テストのホストは hdiutil を使えない。始める前に声をかける) |
| B7 | `resolvingForOpeningReportsWhyItFailed`(期待値は変えない。使えないブックマークで未接続の本も今と同じ理由) | CI |
| B8・B10・locate | `everyScreenFollowsAMovedBook(…)`(記録のある本を Finder の代わりに動かし、スマートライブラリ・並びの次の本・メタデータの編集・履歴・開いている本の口が、どれも動いた先を返す) | CI |
| B8 | `theListFollowsABookMovedAfterOpening(…)`(コレクションから開いた後にアプリの中で移した本へ「次の本へ」で進める) | CI。動いた先の本のコピーと「このアプリケーションで開く」は実機(同じ回) |
| B9 | `everyScreenFollowsAMovedBook(…)`(同じテスト。見つからない本の理由と履歴の行も) | CI。Finder に出るところは実機(同じ回) |
| B11・R5・同じ本を開いているか | `anOpenBookIsFoundWhateverTheSpelling(…)`(濁点の持ち方・/private・末尾のスラッシュ) | CI |
| B12・B13・R6・ページを指定して開く | `thePageKeyDecidesWhereABookOpens(…)`(フォルダ・書庫・動いたフォルダの本) | CI。既に出しているウインドウで飛ぶこと・シークレットへ回る本・編集のウインドウが閉じる時点は実機(部品が画面の中にある。同じ回) |
| B12 | `startPageKey`(以前の名前は `startPageID`。渡された本の開く位置。期待値を `PageRef.id` からページの鍵へ書き換える) | CI |
| B14 | `nearestExistingAncestor`(期待値は変えない。繋がっていないボリュームでは nil = コンピュータ) | CI |
| R7 | `locatingManyBooks(…)`(1 万冊の材料作りと確かめ。前後を交互に繰り返して比べる) | 手元(時間は合否にせず添付) |
| B15・R7 | `make-plan.py --count main` | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 残す違い: 並びの「次の本へ」「前の本へ」は、繋がっていない共有へ繋ぎに行かず、その本を飛ばす | 頼まれた本ではなく候補を順に試す所なので、繋ぎに行くと 1 冊ごとに待つ(docs/04-book-loading.md:473) |
| 根拠を求められた判断 | 残す違い: メタデータの編集で見つからない本だけを選んだときは、理由ではなく、残っているいちばん近いフォルダを開く | 利用者の要望(2026-09-22、MANUAL.md:1577) |
| 根拠を求められた判断 | 残す違い: コレクションの 1 冊が見つからないときはダイアログ(「コレクションから削除」を選べる)、サイドパネルでは短い知らせ | docs/14-library-collections.md:956 と MANUAL.md:665 に書いた仕様 |
| 根拠を求められた判断 | B8 で、本の名前を Finder で変え、すぐに同じ名前の別の本を元の場所へ置いたときは、一覧に出ている場所の(新しく置いた)本が開く | ブックマークは元の場所に何かあればそちらへ解ける(2026-12-27 に APFS で実測。docs/14-library-collections.md:1227 の実測と同じ。以前ここに「元の本に付いていく」と書いたのは誤り) |
| 根拠を求められた判断 | B2 の原因は、ブックマークを解いてから見るまでの隙間 | 使い捨ての項目で 20,000 回試し、解いた先に無かったのは 2 回。どちらも解き直すと動いた先が見つかった(2026-12-27)。消した項目は解くこと自体が失敗するので(200 回中 200 回)、解き直しは増えない |
| 根拠を求められた判断 | B7 の「付き直る」は自動のテストにしない | サンドボックスの付いたテストのホストからディスクイメージを扱えない(`.claude/rules/tests-and-verification-ports.md`)。繋がらないときの理由は `resolvingForOpeningReportsWhyItFailed` が確かめる |
