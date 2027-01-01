# 記録した本を調べる口と、失敗の知らせを1つにする

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 記録した本が今どこにあるかを調べる処理を1つにする。材料を集める口と確かめる口を1つずつにし、全機能がそれを呼ぶ(Q50・Q54) |
| R2 | 本を探し、待つ間を見せ、失敗を知らせ、見つかった場所を返す処理を1つにする。画面ごとの違いは渡す値だけにする |
| R3 | 判定の直しは1か所で全機能に効く。呼び出し元に判定の言い直しを残さない |
| R4 | 機能を落とさない(Q51)。メインでファイルに触らない。1冊ごとの期限、マウント一覧の使い回し、インスペクタの「ネットワーク越しは1度に1本」は今のまま |
| R5 | 行・型・関数を増やさない(P27)。段は1つ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| C1 | ブックマークが使えず、ボリュームも外してある本: 履歴では「ボリュームが見つかりません」、ほかの画面では「場所を読めないため開けません」 | どの画面でも「ボリュームが見つかりません」。ホームのインスペクタの情報は「見つかりません」になる(今は、コレクションの本では何も出さず、スマートライブラリの本では前の情報を出す)。別の Mac から移した内蔵ディスクの本は、ボリュームが外れているわけではないので今のまま | 画面 | コレクション、スマートライブラリ、サイドパネルのコレクションのツリー、ブックマークの編集、メタデータの編集、ホームのインスペクタ | docs/14-library-collections.md:1324・1325・842、docs/10-sandbox-and-security.md:131 |
| C2 | 起動の直後、フォルダの許可の準備が終わる前に開くと、ブックマークの記録が無い本は「読めない」と言われることがある。準備を待つのはコレクション・スマートライブラリ・開いている本だけ。そこでも、応答しない許可が1つあると、選んだ本が全部「応答しません」になる | どの画面でも待つ。待つのはブックマークの記録が無い本だけで、その本を覆う許可だけ。応答しなければその本だけが「応答しません」になる | 画面 | 本を開く・示す・写す全部の画面(ファイルブラウザを除く) | docs/10-sandbox-and-security.md:88、docs/04-book-loading.md:102 |
| C3 | メタデータの編集の「ファイルブラウザで表示」「コレクションに登録」: 見つからない本も記録したパスのまま進むので、ゴミ箱の本や外したボリュームの本で、正しい理由が出ない(以前の計画の B10 で「探せない本は記録したパス」と決めた) | 見つかった本だけで進み、見つからない最初の1冊の理由を一覧の下に出す(「Finder で表示」と同じ)。場所を読めない本を「ファイルブラウザで表示」するときは C4 | 画面 | メタデータの編集 | MANUAL.md:1604・1605、docs/07-page-order-layout-bookmarks.md:363 |
| C4 | 場所を読めない本の「Finder で表示」「ファイルブラウザで表示」「情報を見る」: 履歴・開いている本・メタデータの編集の「Finder で表示」は記録したパスで示す。ほかは示さず理由を出す | どの画面でも記録したパスで示す(Finder に頼むのに読む許可は要らない)。そこにも無ければ、Finder は警告音、ファイルブラウザは「見つかりません」。「開く」「コピー」「コレクションに登録」「別のアプリで開く」「書き出し」では、今と同じく理由を出す | 画面 | コレクション、スマートライブラリ、サイドパネルのコレクションのツリー、メタデータの編集 | MANUAL.md:1964、docs/15-file-browser.md:1173、docs/06-persistence.md:529 |
| C5 | ボリュームの名前を変えた後、その上の本: 履歴の裏の確かめと「次の本へ」「前の本へ」は、古い名前のボリュームが無いので確かめずに飛ばす(2026-09-22 の判断) | ブックマークで今の場所を探す。見つかれば履歴の行は新しい場所になり、「次の本へ」で開く。ボリュームは繋がっていて本だけが消えていれば、履歴の行は消える(ほかの消した本と同じ)。外してあるボリュームの本の行は、今と同じく残る | 画面・保存データ(履歴の行) | サイドパネルの履歴、ホームの履歴、ファイル ▸ 最近使った項目、次の本へ・前の本へ | docs/04-book-loading.md:494、docs/06-persistence.md:515、MANUAL.md:685 |
| C6 | コードの量: 行 0・型 0・func 0 | どれも増やさない(実装の後の数: 行が 71 減、型が 2 減、func が 4 減) | なし | アプリのコード | なし |
| C7 | ボリュームの名前を変えると、起動時の付け替え(コレクション機能が OFF のときはコレクションの本も)がその上の本を飛ばし、保存データは開くまで古い場所のまま残る | ほかの移動と同じく、起動時に新しい場所へ付け替える。外してあるボリュームの本は今のまま | 保存データ | なし(ブックマーク・レイアウトの編集の並びが新しい場所になる) | docs/06-persistence.md:332 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| materials | `StoredBookLocator.materials(forBookIDs:, sharing: [FileNodeIdentifier?] = [], records:) async -> [Material]`。`Material` は鍵・ブックマークの候補の並び・ボリュームの UUID・渡し直しの券。`sharing` があれば、同じ識別子の記録のブックマークを先の候補にし、UUID は入れない(記録でなく保存データから作った材料なので、この Mac のボリュームを照らさない ―― 今と同じ)。200 件ごとにメインを譲る | 移す元: StoredBookLocator.materials(19)、BookLocating.bookLocatorHints(79)・gatherHints(93)、BookExistenceProbe.make(29)の材料、CollectionStore 1379 と RecentFilesStore 448 の材料 |
| answer | `StoredBookLocator.answer(_ material:, purpose:, volumes:, access:, reading:) -> Answer`。1冊を `FileSystem` の上で確かめる。候補は順に、記録したパスは全部の候補が外れた後に見る。在って `reading` が値を返した所で止まり、nil なら次の候補へ(今の読み込みと同じ)。スコープは `trackedURL` で開き、`reading` は `status` を見て分ける(ゴミ箱の本の識別子は書き出しに要る。大きさ・情報は読まない) | 移す元: BookLocating.firstLocated(43)、StoredBookLocator.check の中身(92〜94)、BookLocationResolver.status(57)、BookExistenceProbe.status(45)、RecentFilesStore 465、BookExportViewModel 594、HomeInspectorBookView 304(`HomeInspectorReads` の中から呼び、順番の決まりを保つ) |
| check | `StoredBookLocator.check(_ materials:, purpose: = .background, urgency:, grants: FolderAccessStore? = nil, asksItsApp:, opensPrivately:, reading: = なし) async -> [Answer]`。何冊でも。`answer` を `FileSystem.each` に載せ、応答しない本は `.notResponding` | 移す元: StoredBookLocator.check(81)・status(66)・fileNodeIdentifier(27)、BookLocating.locateAll(64)。使い手は `status` の 10 か所(CollectionCoverExtractor 597・659、BookExportViewModel 663、BookLayoutEditorViewModel 267、BookOpening 1045、ShelfCoverImportViewModel 308、MetadataEditorView 205 ほか)、BookmarkStore 406、CollectionStore 1408、BookExportViewModel 476・610 |
| locate | `BookOpening.locate(_ books: [(bookID, name)], records:, grants:, in: @autoclosure () -> BookOpening?, purpose:, intent:, isEnabled:, asksItsApp:, opensPrivately:, notify: (Int, BookOpenFailure, _ noneFound: Bool) -> Void) async -> [URL]`。見つかった場所を返す。`purpose` に「示す」を足し、そのときだけ読めない本を記録したパスで返す。取り消された・要らなくなったら空を返し、知らせない。Task で包むのは呼ぶ側(本のウインドウは Task、道具のウインドウは PendingBookOpens) | 移す元: BookOpening.locate(1261)、RecentFilesStore.resolveForOpening(229)の確かめと言い直し(履歴の行を消す決まりだけを残す)、EditorBookOpening.locate(147)、MetadataEditorView.locateBooks(187)と4項目の確かめ(829・848・872・888)、AppState.locateCurrentBook(937) |
| judge | `ItemStatus.judge`。記録したパスのボリューム名が今のマウントに無く、ブックマークも答えを出せないなら `.volumeNotConnected`。シグネチャは同じ | ItemStatus.judge(201・214)。言い直している RecentFilesStore 250 と BookSavedDataEraser 115 の条件を消す |
| atRecordedPath | 「記録したパスに今、本があるか」(locateAtRecordedPath・movedDestination・isNonBookFolderAtRecordedPath)は別の問いなので残す。判定は自分でせず `answer` の答えを受け取る。許可済みのフォルダの中かは、今と同じくメインで先に求めて渡す | BookExistenceProbe(BookSavedDataEraser.swift 8〜)。使い手は AppStores 284、ExternalMoveSweeper 31、LibraryCleanupViewModel 173、NonBookFolderSweeper 31、MetadataEditorView 352 |
| isDirectory | `FinderReveal.isDirectory(at:)`。許可が無くて種別を読めないときは、名前から決める。シグネチャは同じ | FinderReveal.isDirectory(54)と BookFileName.looksLikeFolderBook。種別を手で渡している MetadataEditorView の 1 か所を消す |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 材料の型 | BookLocationResolver.Probe、RecentFilesStore.Probe、BookLocatorHints、ItemStatus.Material、BookExistenceProbe の欄 | StoredBookLocator.Material だけ・Material と BookLocatorHints の2つ | 0・1 | StoredBookLocator.Material だけ | なし |
| 場所を読めない本を示すとき | 記録したパスで示す3つの入口と、理由を出す残り | どの画面も記録したパス・どの画面も理由・今のまま | 1・2・3 | どの画面も記録したパス | C4 |
| 未接続のボリューム | 先に飛ばす4か所(履歴・次の本・自動登録・起動時の付け替え)、判定に任せる残り | 判定に任せる・先に飛ばす | 1・2 | 判定に任せる | C5・C7 |
| 許可の準備を待つ | 待つ画面と待たない画面、全部を待つか1冊ぶんを待つか | その本を覆う分だけ待つ・今のまま | 1・2 | その本を覆う分だけ待つ | C2 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/StoredBookLocator.swift | Material・Answer | BookLocationResolver.Probe・RecentFilesStore.Probe・BookLocatorHints・LocatedBook を消して置き換える |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | identify(識別子の無い記録だけ今の識別子を求め、記録へ `.kept` で補う。3か所が使う)・apply(510〜520) | StoredBookLocator.identify(38)を移し、中身は check の呼び出しにする |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | loadBook(115) | materials・check を使う |
| qooViewer/Services/LibraryImportExport/MetadataBackup.swift・ReadingStatesBackup.swift | 取り込みの場所探し(32・17) | materials・check を使う |
| qooViewer/Views/Welcome/CollectionDetailView.swift | locate(212)と、示す 186・188・535 | BookOpening.locate を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | withResolvedURLs(1465)と、示す 1325・1414・1418 | BookOpening.locate を使う |
| qooViewer/Views/SidePanelLibraryTreeSection.swift | withResolvedURL(199)と、示す 126 | BookOpening.locate を使う |
| qooViewer/Services/Identity/ItemStatus.swift | judge | 無し(表 3 の judge) |
| qooViewer/ViewModels/FolderAccessStore.swift | isResolving・pendingResolution・waitForPendingResolutions(covering:) | 待ちと「まだ済んでいないか」が同じ条件を使う。StoredBookLocator.check が使う |
| qooViewer/ViewModels/BookOpenFailure.swift | notice | 本のウインドウの知らせ方(BookOpening.locate の中にあったもの)。コレクション・スマートライブラリ・サイドパネル・開いている本が使う |
| qooViewer/ViewModels/BookSavedDataEraser.swift | BookExistenceProbe.check・make・material | StoredBookLocator.check を使う(evaluateAtRecordedPaths と status を消す) |
| qooViewer/ViewModels/BookOpening.swift・qooViewer/Views/BookLoadingOverlay.swift・qooViewer/Views/HistoryEntryRow.swift | openWaitPurpose と札の文(示す場合は「探す」と同じ) | 無し(Wait.Purpose に「示す」を足した) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | locate | BookOpening.locate を使う |
| qooViewer/ViewModels/CoverOverrideController.swift | コメントだけ | 無し |
| qooViewerTests の 15 ファイル | 口の名前の変わった呼び出し・足した試験 | テスト。BookLocatingTests.aStalledBookIsAnnouncedInTheWindow は本の名前の渡し方だけが変わり、確かめは同じ |
| .claude/rules/dialogs-and-failures.md ほか docs(08:328-332、04:102-103、06:524-534、10:523、07:367) | 名前の変わる口の記述 | 文書の直し |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| materials・answer・材料の型 | LibraryImportExport の既存の組、BookLocationTests。足す: 1つ目の候補が使えず元のパスに別の本があるとき2つ目の候補で見つける、登録の材料を作れない候補の次へ進む、ゴミ箱の本の識別子 | CI |
| check・atRecordedPath | BookOpeningCheckTests、BookExistenceProbeRecordedPathTests、StalledPlacesTests、StalledReadTimingTests、StackNestReopenTests、StackNestRecordsTests | CI |
| judge・C1 | ItemStatusTests.anUnusableBookmarkOnAnUnconnectedVolumeDoesNotTouchThePath: ボリューム名の無い場合だけ volumeNotConnected へ。UUID だけが違う場合(別の Mac から移した本)は undetermined のまま。保存データの削除の「見つからない」が今と同じことを足す | CI |
| locate・C2・許可の準備を待つ | BookLocatingTests に足す: 履歴と編集の入口が待つ。応答しない許可があっても、ブックマークのある本はすぐ見つかる | CI |
| C3 | BookLocatingTests に足す: 見つからない本が混ざると、見つかった本と最初の1冊の理由が返る | CI |
| C4・isDirectory・場所を読めない本を示すとき | BookLocatingTests に足す: 示すなら記録したパス、コピー・登録・開くなら理由。許可が無いときの種別は名前から | CI |
| C5・C7・未接続のボリューム | RecentFilesAndAccessTests・BookLocatingTests に足す: 名前を変えた後の状態(記録したパスのボリューム名は今のマウントに無く、ブックマークは今の場所に解ける)を作り、履歴と次の本と起動時の付け替えを確かめる(ボリュームはテストで共有しているので、実物の名前は変えない)。外したボリュームの行が残る既存の試験はそのまま | CI |
| C6 | make-plan.py の --count | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | フォルダの判定(judgeFolder)、ブックマークだけの控え(最後の本・表紙・タグ・AutoRenameService 563・FolderSettingBookmarks 87) | 本の記録を引かない別の機能 |
| 根拠を求められた判断 | C5: 名前を変えたボリュームの本は、裏の解決で今の場所に見つかる。消した本は「無い」、外したボリュームは付き直さない | 2027-01-01、使い捨ての APFS イメージで実測(macOS 27.3) |
