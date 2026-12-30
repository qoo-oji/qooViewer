# StackNest から渡された本を履歴から開き直す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | StackNestViewerKit を 0.4.0 にする(`exactVersion`。中身を読んでから。済み) |
| R2 | StackNest から渡された本を履歴に載せ、行を選ぶと StackNest に渡し直してもらって開く(部品の `StackNestReopener`。StackNest 0.19.0 以降) |
| R3 | 出どころごとの分岐を機能の側に足さない(Q46・Q47)。場所を確かめる共通の窓口 `StoredBookLocator` を広げて頼み、履歴の 4 つの入口の形は変えない。券は同定の記録 1 つに持つ |
| R4 | 券は秘密として扱う: 保存データの書き出し・設定の書き出し・ログに出さない |
| R5 | アプリ本体は通信しない(今どおり。`network.client` は足さない)。頼みは補助プロセス `StackNestConnector.xpc` が決まった形でだけ送る |
| R7 | ページを指定して開く処理が、渡された本では指定を捨てる不具合を直す(依頼者の指示 2026-12-30。開き直しとは別に先に実装) |
| R6 | 段は 1 つ。新しく書くのは共通部品に無いものだけ。呼び出し元が 1 つの関数は、共通の窓口の内側の状態を守るものだけにする |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | StackNest の本は履歴に載らない | 同一性と開き直しの券を付けて渡された本は、ほかの本と同じく載る。券の付かない渡され方(StackNest の「外部ビューアからの開き直しを許可する」がオフ・リモートの本・0.18 以前)では載らない(前に載った行は残る)。シークレットの決まりは今どおり | 画面・保存データ | サイドパネルの履歴、ホームの履歴、ホームの最近開いた本、ファイル ▸ 最近使った項目、履歴の項目を削除 | MANUAL.md:210、docs/10-sandbox-and-security.md「開き直す記録は残さない」、docs/06-persistence.md:791、docs/12-verification-and-debugging.md:551、.claude/rules/stacknest-books.md:28 |
| 2 | (載らない) | 行は題名で出す。形式のバッジは出さず、ツールチップ・パスの列・検索も題名を使う(内部の鍵を見せない) | 画面 | 番号 1 の 5 か所 | docs/09-ui-and-windows.md:895、MANUAL.md:2775 |
| 3 | (載らない) | 行を選ぶと StackNest が本を渡し直し、ほかの本と同じ行き先(環境設定「履歴から」、右クリックの新規タブ・新規ウインドウ)で開く。開くページは StackNest の読書位置。その本をほかの窓で開いていれば、StackNest から開いたときと同じく、その窓を前へ出して読み込み直す | 画面 | 番号 1 の「履歴の項目を削除」を除く 4 か所 | docs/09-ui-and-windows.md:183、docs/06-persistence.md:525 |
| 4 | (載らない) | StackNest が起動していなければ、前面に出さずに起動して待つ(部品の既定で最長 50 秒ほど)。起動した StackNest がその本のライブラリを開く設定(設定 ▸ 一般 ▸ 起動時)でなければ、またはロックされていれば、開けない理由を知らせる。待つ間は今の「開いています」の札を出す(ファイルの本と同じく、窓が 1 つも無いときは出ない)。待つ間に「中止」を押せば頼みも取り消す。StackNest がもう受け付けていた本は届くので、StackNest から開いたのと同じに開く(2026-12-30 のレビューで変更、合意済み) | 画面 | 本のウインドウ・ホーム | docs/06-persistence.md:532 |
| 5 | (載らない) | StackNest の用意が 10 秒を超えたら「StackNest がこの本を用意しています。用意が済むと開きます。」と知らせて待つのをやめる。用意が済むと、StackNest から開いたのと同じに開く | 画面 | ビューアとホームのトースト(窓が無ければアラート) | docs/06-persistence.md:525 |
| 6 | (載らない) | 開けなければ理由を知らせる(許可がオフ・ライブラリが開いていない・ロック・StackNest で開くビューアを別のアプリに変えた・回数が多すぎる(1 分に 30 回まで)・接続できない・StackNest が無い など。文は部品のもの)。StackNest に本が無いときは、ファイルの本と同じ「“題名”が見つかりません。」で、行を取り除く。ほかは残す | 画面・保存データ | 番号 5 と同じ | docs/06-persistence.md:515・525 |
| 7 | (載らない) | 「Finder で表示」「ファイルブラウザで表示」はグレーアウト | 画面 | 履歴の行の右クリック | MANUAL.md:217 |
| 8 | 同定の記録に券の欄は無い(世代 12) | 欄を 1 つ足す(世代 13)。新しい券で置き換え、券の無い渡し方では前の券を残す。書き出しには入れない。1 つ前の版の qooViewer で開くと、今ある「新しい qooViewer で使われています」の警告が出る | 保存データ | 起動時(版を戻したときだけ) | docs/06-persistence.md:204 |
| 9 | 補助プロセスが通す要求は 4 種類 | `POST /api/v1/viewer/reopen`(問い合わせなし)を足して 5 種類 | 通信 | 無し | docs/10-sandbox-and-security.md「決まった形の要求しか出しません」 |
| 10 | 「直前の本へ戻る」・起動時の前回の本・コレクションへの登録・編集ウインドウの「開く」は StackNest の本で使えない | 変えない | 画面 | 無し | MANUAL.md:210・211 |
| 11 | コードの量 | アプリ +81 行(+130/-49)・新しいファイル 0・新しい型 0・関数 +6(頼む・受け取る・部品の文・券を戻す・渡された 1 冊を開く(移しただけ)・着地の照合)(実績。見込みは +120 行・3。計画の最初の版は +200 行・新しいファイル 1・関数 5) | 無し | 無し | 無し |
| 12 | ページを指定して開くとき、記録の鍵を持つ渡された本では指定が捨てられ、StackNest の読書位置で開く(今そこを通る入口は無い) | 指定のページで開く。ほかの本は変わらない | 無し(今の画面からは通らない) | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| `status` | `StoredBookLocator.status(forBookID:records:purpose:urgency:asksItsApp: Bool = false) async -> ItemStatus`(答えが `opensFromItsApp` で券があれば頼み、届いた参照ファイルを `.present` で返す) | 今の `StoredBookLocator.status` に引数を 1 つ足す(StoredBookLocator.swift `status`) |
| `reopen` | `@MainActor StackNestSessions.reopen(_ ticket: StackNestReopenTicket) async -> ItemStatus`(本が無い = `.absent`。渡したと答えたのに `stallLimit` まで届かないときは、部品の `handoffFailed` の文を理由にした `.opensFromItsApp`) | 部品の `StackNestReopener`・`ResultWaiters`・`FileSystem.withDeadline` を使う。頼む処理は qooViewer に無し(Services/ を `reopen`・`viewer/reopen` で探して 0 件) |
| `receives` | `@MainActor StackNestSessions.receives(_ reference: StackNestBookReference, at url: URL) -> Bool`(待っている頼みの本なら渡して true) | `ResultWaiters.resumeAll` を使う。待ちの控えは `reopen` と同じ所に閉じる |
| `opensFromItsApp` | `ItemStatus.opensFromItsApp(reason: String?)`・`BookOpenFailure.opensFromItsApp(reason: String?)`(nil は今の「渡したアプリから開く」。理由の文は `StackNestSessions` が作るので、共通の型に StackNest の型は入らない) | 今の場合に理由を添える(場合も型も増やさない)。文の言語は `AppLanguage.currentLocale`(今の `StackNestOpenError` と同じ) |
| `BookRowAnchors.reopenTicket` | `var reopenTicket: StackNestReopenTicket?`(nil は「渡さない」= 記録の値を残す) | 今の `name` と同じ決まり(ItemRecords.swift `register`) |
| `recordInBackground` | `recordInBackground(book: MangaBook, recording: Recording)` | 今の `recordInBackground(url:recording:)` を本を受ける形に替える(口は増やさない) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A | 履歴の行から開くまで。ファイルの本: `StoredBookLocator.status` の答えの URL を開く。StackNest の本: 口が無い | 4 つの入口がそれぞれ StackNest に頼む・`resolveForOpening` で頼む・`StoredBookLocator.status` で頼む | 4・1・0 | `StoredBookLocator.status` で頼む | 無し |
| B | 届いた参照ファイルを開く窓。どれも「Finder から」の設定で開く | 頼んだ窓を問わず「Finder から」で開く・券が待っている頼みと同じなら頼んだ側へ返し、ほかは今どおり | 1・0 | 券が待っている頼みと同じなら頼んだ側へ返し、ほかは今どおり | 無し |
| C | 本へ戻る手がかりの置き場所。ブックマークは同定の記録に 1 つ | 履歴の行に券を持つ・同定の記録に券の欄を足す | 1・0 | 同定の記録に券の欄を足す | 8 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/StackNest/StackNestSessions.swift | reopen(_:) | 部品の `StackNestReopener`(設定は今の `productionConfiguration` と同じ通信の差し替え)・`ResultWaiters`・`FileSystem.withDeadline`(届かないときの見切りは今の `stallLimit`)。試験の設定は、券で引く口をテスト側(TestOnlyEntryPoints.swift)に足す |
| qooViewer/Services/StackNest/StackNestSessions.swift | receives(_:at:) | `ResultWaiters` |
| qooViewer/Services/StackNest/StackNestText.swift | message(for:locale:) | 今の `StackNestViewerError` の口と同じ形で `StackNestReopenError` を受ける(言語とアプリ名を渡す決まりの 1 か所) |
| qooViewer/Services/StoredBookLocator.swift | status(forBookID:records:purpose:urgency:asksItsApp:) | 今の口を広げる |
| qooViewer/Services/Identity/ItemStatus.swift | opensFromItsApp | 今の場合に理由を添える |
| qooViewer/ViewModels/BookOpenFailure.swift | opensFromItsApp | 同上。理由があればそれを `message` にする。`removesEntry` と `show` は変えない |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | load(bookID:) | `== .opensFromItsApp` を理由なしの場合に合わせる(振る舞いは同じ) |
| StackNestConnector/StackNestConnectorPolicy.swift | endpoint(ofPercentEncodedPath:) | 今の判定に要求の種類を 1 つ足す。返すヘッダの一覧に `Retry-After` を足す |
| StackNestConnector/StackNestConnectorWire.swift | StackNestConnectorFailure | 場合は増やさない。`unavailable` を「届いたか分からない(サービスが落ちた・途中で切れた)」に広げる |
| StackNestConnector/StackNestConnectorService.swift | urlSession(_:task:didCompleteWithError:) | `cannotConnect` は接続を拒まれたときだけにし、ほかの失敗は `unavailable`。途中で切れた(`networkConnectionLost`)ときは、ポートに待ち受けがあるかをその場で見て分ける(関数は作らない)。部品の `LoopbackPort` は公開されておらず、qooViewer に同じ処理は無い(`sockaddr` で探して 0 件) |
| qooViewer/Services/StackNest/StackNestConnectorTransport.swift | fail(_:) | `unavailable` を `networkConnectionLost` に写す。答えを読めないときの代わりの値も `.unavailable` に替える |
| qooViewer/Services/BookSourceFacts.swift | BookRowAnchors | 欄を 1 つ足す |
| qooViewer/Services/BookSourceFacts.swift | getter:recordAnchors | 今の名前に券を添える |
| qooViewer/Models/ItemRecord.swift | reopenTicket | 欄を 1 つ足す(`ItemRecordRow` の読み書きも) |
| qooViewer/Services/Identity/ItemRecords.swift | register(_:owner:recording:replacesIdentifier:) | 今の `name` と同じ決まりで券を書く |
| qooViewer/Services/Identity/ItemRecords.swift | anchorsNow(for:) | 券を添える |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | generations | 世代 13 |
| qooViewer/ViewModels/RecentFilesStore.swift | resolveForOpening(_:reportingTo:replacesBook:purpose:then:) | `StoredBookLocator.status` に `asksItsApp: purpose == .opening` を渡す |
| qooViewer/ViewModels/RecentFilesStore.swift | recordInBackground(book:recording:) | 今の `recordInBackground(url:recording:)` から。テストの呼び出し(RecordsKeptForTesting.swift・SecretFolderTests.swift・StalledPlacesTests.swift)も合わせる |
| qooViewer/ViewModels/RecentFilesStore.swift | Entry | 題名の欄を 1 つ足し、`displayName` とツールチップ・パスの列・検索の文をそこから出す |
| qooViewer/ViewModels/RecentFilesStore.swift | publish(_:) | 名前は `ItemRecords.names(for:)` |
| qooViewer/ViewModels/BookOpening.swift | open(request:) | 履歴へ渡す条件を `canBeReopened` から `entersHistory` に、渡すものを URL から本に替える |
| qooViewer/Models/MangaBook.swift | getter:entersHistory | 理由ごとの性質(Q46)。`canBeReopened` か、券があるか |
| qooViewer/App/QooViewerApp.swift | application(_:open:) | 待っている頼みがあるときだけ、参照ファイルを `StackNestBookReference.loadThroughFileSystem` で読んで `receives` に渡す |
| qooViewer/Views/HistoryEntryRow.swift | getter:body | 「Finder で表示」「ファイルブラウザで表示」を `PlaceKey.pointsToFile` で淡色に |
| qooViewer/Views/HistoryCleanupWindow.swift | getter:entryTable | パスの列に題名(検索の `shownEntries` と列幅の `body` も同じ文を使う) |
| qooViewer/Views/SidePanelView.swift | getter:body | 履歴の行のツールチップに題名(今は `entry.path`) |
| qooViewer/Views/Welcome/ClassicWelcomeView.swift | WelcomeQuickOpenList | ツールチップに題名(今は `bookID`) |
| qooViewer/Views/Welcome/RecentBooksPopover.swift | getter:body | ツールチップに題名(今は `entry.path`) |
| qooViewer/ViewModels/BookOpening.swift | PendingInitialPage | 本の id でなく場所を `PlaceKey` で持つ。照合 `isMeant(for:)` は 2 か所(`open` と ContentView)が使う |
| qooViewer/Views/ContentView.swift | viewerView | 照合を `isMeant(for:)` に |
| qooViewer/Resources/Localizable.xcstrings | (ファイルの先頭) | 表 2 の 5 の文 |
| qooViewerTests/BookLocatingTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/BookWindowSurfaceTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/StackNestConnectorTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/StackNestRecordsTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/StackNestReopenTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/StackNestViewerDeclarationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/RecentFilesOpening.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/RecordsKeptForTesting.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/StackNestTestBook.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/TestOnlyEntryPoints.swift | (ファイルの先頭) | テスト |
| qooViewerTests/WelcomeQuickOpenWidthTests.swift | (ファイルの先頭) | テスト |
| qooViewer/App/QooViewerApp.swift | openHandedOver | `application(_:open:)` の 1 冊を開く部分を移しただけ。待つ頼みの有無の 2 つの枝が呼ぶ |
| qooViewer/Services/BookSourceFacts.swift | (ファイルの先頭) | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/BookSourceFacts.swift | reopenTicket | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/Identity/ItemRecords.swift | (ファイルの先頭) | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/Identity/ItemRecords.swift | ticket | `register` と `anchorsNow` の 2 か所が、記録の JSON を部品の型に戻す |
| qooViewer/Services/Identity/ItemStatus.swift | (ファイルの先頭) | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/Identity/ItemStatus.swift | judge | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/Persistence/ItemRecordRow.swift | reopenTicket | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/StackNest/StackNestConnectorTransport.swift | send | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/StackNest/StackNestSessions.swift | asks | `ResultWaiters` を券で引く表 |
| qooViewer/Services/StackNest/StackNestSessions.swift | productionConfiguration | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Services/StackNest/StackNestSessions.swift | testReopenConfigurations | 今の `testConfigurations` と同じ形(テストの差し込み) |
| qooViewer/ViewModels/BookOpenFailure.swift | (ファイルの先頭) | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/ViewModels/BookOpenFailure.swift | init | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/ViewModels/BookOpenFailure.swift | message | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/ViewModels/BookOpening.swift | isMeant | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/ViewModels/BookOpening.swift | pendingInitialPage | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/ViewModels/RecentFilesStore.swift | (ファイルの先頭) | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Views/ContentView.swift | bookOrHome | 上の行の変更に伴う同じファイルの変更(新しい関数ではない) |
| qooViewer/Views/Welcome/ClassicWelcomeView.swift | locationText | `Entry.locationText` を行へ渡す |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1・C・`recordInBackground` | handedOverBookWithATicketEntersHistory(券のある本は載る・無い本は載らない・シークレットでは載らない) | CI |
| 2 | handedOverHistoryRowsShowTitles(行の名前・ツールチップ・削除の一覧と検索に鍵が出ない) | CI |
| 3・A・B・`status`・`reopen`・`receives` | historyReopensThroughTheHandingApp(部品の見立てで頼み → 参照ファイルが届く → 頼んだ窓で開く。応答より先に届く順も) | CI |
| 12 | initialPageAppliesToAnIdentifiedBook | CI |
| 3・B | unrelatedReferenceOpensAsBefore(待つ間に届いた別の本は今どおり) | CI |
| 4 | cancellingTheWaitCancelsTheRequest(中止で頼みを取り消し、その後に届いた本はふつうに開く)・latePrivateBookStaysPrivate・deliveryStopsTheResending | CI |
| 5・6・`opensFromItsApp` | refusalsAreReportedAndOnlyMissingBooksAreRemoved(理由ごと・用意中・渡したと答えたのに届かないとき) | CI |
| 7 | revealIsDisabledForHandedOverRows(淡色の条件。場所を示す頼みで StackNest に頼まない) | CI |
| 8・`BookRowAnchors.reopenTicket` | ticketIsKeptUntilReplacedAndNeverExported(nil で消えない・書き出した JSON に無い・`DisposableStore` で保存して閉じて開き直しても残る・文字列にしても券が出ない) | CI |
| 9 | reopenRequestShapeIsAccepted(形の外れた頼みは断る。`Retry-After` が返る) | CI |
| 9 | refusedAndLostConnectionsAreToldApart(拒まれたときと切れたとき) | CI |
| 10 | reopenTracesStayOffAndAutoLayoutRuns(今あるテスト。履歴の期待だけ変わる) | CI |
| 3・4 | 実機の通し(StackNest 0.19.0 で、起動中・終了中の両方。渡し先は Debug 版 ―― 券は渡した先のアプリにだけ効く) | 実機。別のアプリの起動と XPC の実物は CI に無い。声をかけてから |
| 11 | (テストなし。`make-plan.py --count` で数える) | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | 編集ウインドウの「開く」・「直前の本へ戻る」 | 依頼は履歴。編集ウインドウは待つ間の札が無い |
| 範囲外 | 起動時の前回の本 | 部品の約束「利用者の操作からだけ頼む」(BookReferenceFormat.md「ビューアが守ること」1) |
| 範囲外 | コレクション・書き出し・メタデータ | 部品の README 10「コレクション・書き出し・メタデータに入れない」。表紙の取り出しにも本を渡してもらう要がある |
| 根拠を求められた判断 | 届いた本と頼みの突き合わせを券で行う | StackNest 0.19.0 は同じ中身から同じ券を作る(ViewerReopenTicket.swift `ticket(for:)`)。頼みの途中で券が無効にされたら StackNest が断る(AppState+ViewerReopen.swift `checkReopen`)ので、届いた本の券が頼んだ券と違うことは無い。2 冊続けて頼むと届く順は決まらないので、順では合わせられない |
| 根拠を求められた判断 | 使えなくなった券でも行を残す | 部品の文書の例は `invalidTicket` で券を捨てるが、捨てても行は残り、選んだときに言えることが減るだけなので捨てない。StackNest から一度開けば新しい券に替わる(ReopeningBooks.md)。行を消すのは「無い」と分かったときだけ、という今の決まり(docs/06-persistence.md:515) |
| 根拠を求められた判断 | 通信の失敗の写し替えを直す | 今は途中で切れた接続も `cannotConnectToHost` にする(StackNestConnectorTransport.swift `fail`)。このまま開き直しに使うと、部品は「届いていない」とみなして同じ頼みを送り直す(StackNestReopener.swift `classify`)。本のセッションはどちらも `.cannotConnect` にするので、今の本の読み方は変わらない(SessionEngine.swift `transportError`) |
| 根拠を求められた判断 | 途中で切れた接続を部品へ `networkConnectionLost` で返す | 部品はこのときアプリの中でポートにつなごうとするが、アプリに `network.client` が無いのでサンドボックスが断り、`unreachable` で終わる(ReopeningBooks.md が、この権限の無いビューアの動きとして書いている)。ほかの符号にすると、StackNest の起動の途中の送り直しが効かない。`.claude/rules/stacknest-books.md:12` の文を実装と一緒に直す |
| 根拠を求められた判断 | 「中止」で頼みを取り消し、その後に届いた本はふつうに開く | はじめは「受け取るが開かない」にしたが、頼みが終わるまで、利用者が StackNest から同じ本を開いても何も起きなかった(ブランチのレビューの 2)。部品の文書どおり「いつもの「開く」」として扱う。取り消すのは履歴の確かめだけ(`BookOpening.cancellableChecks`)で、`waitToOpen` のほかの呼び出しは変えない(後で変えた: 今は `waitToOpen` が全部の確かめを取り消す。振り分け表の「共通部品との重なりの再点検」) |
| 根拠を求められた判断 | 本文の上限を要求の種類ごとに分けない | 今の上限(全 POST で 64 KiB)のまま。1 KiB を超える本文は StackNest が 413 で断る(ViewerReopenRoute.swift `maxBodyBytes`)。アプリが送る本文は部品の固定の 13 バイト |
