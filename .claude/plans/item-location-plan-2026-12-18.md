# 段 1: 本の今の場所を 2 つの答えへ(ゴミ箱の扱いを揃える)

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 記録した本を利用者が使う所(開く・一覧・書き出す本の中身・表紙・情報の表示・履歴の掃除)は、窓口 C の答え `usableURL` だけを読む。ゴミ箱の中は使えない(.claude/requirements.md Q43) |
| 2 | 保存データのために同じ本を見分ける所(識別子を求めて行・記録・書き出す JSON に添える: 保存データの書き出しと読み込み、コレクションへの登録待ち、編集ウインドウのブックマークの追加、一括リネーム)は、窓口 C の答え `trackedURL` だけを読む。ゴミ箱の中も追う(Q43「内部で辿れるようにするのは構わない」・保存データの JSON はバックアップ) |
| 3 | 保存データを動かす・消す所(開いたときの追従を飛ばす `AppState.open`、移動の追従 `movedDestination`・`movedFolders`、保存データの掃除 `locateAtRecordedPath`・`isNonBookFolderAtRecordedPath`、自動リネームの提案、置き換えの付け替え)は今の写し方のまま変えない |
| 4 | 読み替えだけの包みを消す: `BookURLResolver`(ファイルごと)、`LayoutStore.resolvedURL`、`CollectionStore.existingURL`、`BookExistenceProbe.evaluate`(呼び出し元が無い)、`ItemStatus.presentURL`、`ItemStatus.outsideTrash`(呼び出し元が `StoredBookLocator` だけ)、`LibraryImportExportService.makePendingItems` の中の `locate` と同じループ |
| 5 | パスだけの判定(`judgePath`)も、ゴミ箱の中のパスは `judge` と同じく `inTrash` と答える |
| 6 | 同期しているコレクションで、ゴミ箱の中の本・同期フォルダを削除と同じに扱う(2026-12-18 依頼者の決定) |
| 7 | フォルダの判定(`syncFolderStatus`・`CollectionAutoFolderRow.isDirectory`)は「そのパスにフォルダが在る」(`.present`)だけを読む。`presentURL` を消した後も答えは今と同じ |
| 8 | パスだけの判定の答えを写す 3 か所(`LastBookPresence.probe`・`SmartBookOpenProbe.presence`・`HomeInspectorBookView.readSmartBook`)は `.inTrash` を「無い」へ写す |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | 書き出し(EPUB・PDF・CBZ)の本の一覧に、ゴミ箱へ入れた本も出る | 出ない | 画面 | 書き出しウインドウの本の一覧 | docs/08-export-and-import.md 14、docs/10-sandbox-and-security.md 107 |
| 2 | 保存データの書き出しで、コレクションの本だけはゴミ箱の中・場所を確定できない本の識別子を書かない(レイアウト・ブックマークは書く) | コレクションの本も書く(記録の識別子も補う) | ファイル(書き出した JSON)・保存データ(記録の識別子) | 設定 ▸ 保存データの書き出し | docs/08-export-and-import.md(書き出しの識別子の節) |
| 3 | 書き出しのカバーに選んだ画像ファイルをゴミ箱へ入れても、その画像を使う | 使わない(カバーの画像ファイルが無いときと同じ) | 画面・ファイル(書き出した本のカバー) | 書き出しウインドウのカバー | docs/08-export-and-import.md(カバーの節) |
| 4 | ブックマークが使えない(別の Mac へ移した・バックアップから戻した等)が記録したパスに本が在るとき: コレクションでは淡色「場所を確定できない」で開けない、履歴では「見つかりません」で開けず、履歴の掃除で行が消える。書き出しの一覧・ホームのインスペクタは、記録したパスがゴミ箱の中でも使う | ゴミ箱の外なら使える本として扱う(コレクションは普通に出て開ける ―― 同期しているコレクションでは、そのパスが同期フォルダの外なら「確認…」の一覧に「フォルダの外」と出る ――、履歴から開ける、履歴の行は残る)。ゴミ箱の中なら使わない | 画面・保存データ(履歴の行が消えなくなる) | コレクションの一覧・開く・表紙・コピー・続けて読む・「確認…」の一覧、履歴の一覧・開く、書き出しの一覧、ホームのインスペクタ | docs/14-library-collections.md 1294、MANUAL.md 663・664 |
| 5 | 同期しているコレクションで本をゴミ箱へ入れると、淡色のまま残り「確認…」の一覧に出ない | 削除と同じく「確認…」の一覧に「見つかりません」として出る | 画面 | ホームのコレクション(帯・左ペインの印・「確認…」の一覧) | docs/14-library-collections.md 1157・1205、MANUAL.md 1049 |
| 6 | 同期フォルダをゴミ箱へ入れると何も起きない | 削除と同じくコレクションが「確認…」の一覧に削除の候補として出る | 画面 | ホームのコレクション(帯・左ペインの印・「確認…」の一覧) | docs/14-library-collections.md 1172・1209 |
| 7 | パスだけで見る本(前回の本・スマートライブラリの本)のパスがゴミ箱の中のとき: `judgePath` が「在る」と答え、前回の本のボタンは使え、スマートライブラリは普通に開いてインスペクタにも情報を出す | どちらも「無い」(前回の本のボタンは淡色、スマートライブラリは「見つかりません」、インスペクタは情報を出さない) | 画面 | ホームの「直前の本へ戻る」、スマートライブラリの本を開く・インスペクタ | docs/06-persistence.md 344 |
| 8 | 呼び出し元の無い `BookExistenceProbe.evaluate` と、それを確かめていた既存のテストの 3 つの期待値 | 無い(関数と期待値を消す) | 無し(アプリから呼ばれていない) | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| usableURL | `ItemStatus` の `var usableURL: URL? { get }`。`present(url)` は url、`undetermined(somethingAtRecordedPath: url?)` はゴミ箱の外の url、ほかは nil | 移す: `StoredBookLocator.resolveNow` の振り分け(Services/StoredBookLocator.swift 66〜70)。中身は同じ。ゴミ箱の判定は既存の `ItemStatus.isInTrash` |
| trackedURL | `ItemStatus` の `var trackedURL: URL? { get }`。`present(url)`・`inTrash(url)`・`undetermined(somethingAtRecordedPath: url?)` の url、ほかは nil | 移す: `BookURLResolver.resolvedURL` の振り分け(Services/BookURLResolver.swift 36〜40)。中身は同じ |
| judgePath | シグネチャは変えない。ゴミ箱の中のパスで在れば `.inTrash(url)` | 既存の口(新しく書かない)。ゴミ箱の判定は既存の `ItemStatus.isInTrash` を使う |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A 使う所のゴミ箱 | ゴミ箱の中を使う(書き出しの一覧の `BookURLResolver`・`resolvedExternalCoverURL`)、使わない(`existingURL` の 5 か所・`BookLocationResolver.location`・`StoredBookLocator.resolveNow`・`probeForOpening`・`revalidate`・`LastActiveBookStore.resolve`・`LastUsedFolderMemory.lastFolder`・`HomeInspectorTagsSection.withAccess`・`readCollectionItem`)。差は出る場所(画面)で数える | 使わない・使う | 2・9 | 使わない | 1・3 |
| B 使う所の場所を確定できない本 | 記録したパスを使う(ゴミ箱かを見ない: 書き出しの一覧・`readCollectionItem`。ゴミ箱の外だけ: `StoredBookLocator` の編集ウインドウ・書き出しの本の中身・レイアウトの編集・表紙の読み込み)、使わない(コレクションの `existingURL`・`BookLocationResolver.location`、履歴の `probeForOpening`・`revalidate`)。差は出る場所(画面)で数える | ゴミ箱の外なら使う・使わない・ゴミ箱の中も使う | 4・5・6 | ゴミ箱の外なら使う | 4 |
| C パスだけの判定 | `judge` はゴミ箱の中のパスを `inTrash`、`judgePath` は `present` | `judgePath` も `inTrash`・`judge` も `present` | 3・9 | `judgePath` も `inTrash` | 7 |
| D 見分ける所のゴミ箱 | ゴミ箱の中・場所を確定できない本も追う(`locate`・`makePendingItems`・`exportLayouts`・ブックマークの追加・一括リネーム)、追わない(`exportCollections` の `existingURL`)。差は出る場所(画面)で数える | 追う・追わない | 1・4 | 追う | 2 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/Identity/ItemStatus.swift | usableURL | 移す元は `StoredBookLocator.resolveNow`(66〜70)。表 3 の usableURL |
| qooViewer/Services/Identity/ItemStatus.swift | trackedURL | 移す元は `BookURLResolver.resolvedURL`(36〜40)。表 3 の trackedURL |
| qooViewer/Services/Identity/ItemStatus.swift | presentURL | 消す(usableURL・trackedURL と `.present` の照合へ) |
| qooViewer/Services/Identity/ItemStatus.swift | outsideTrash(_:) | 消す(usableURL へ) |
| qooViewer/Services/Identity/ItemStatus.swift | judgePath(_:mounts:followsLink:scoped:files:access:) | 既存の口。ゴミ箱は既存の `isInTrash` |
| qooViewer/Services/BookURLResolver.swift | (ファイルの先頭) | 消す(trackedURL へ) |
| qooViewer/ViewModels/CollectionStore.swift | syncReviewItems(in:) | 新しく書かない。場所の判定は既存の `ItemStatus.judge` の答えを読む |
| qooViewer/ViewModels/CollectionStore.swift | publishSyncAttention(folderStatuses:inTrash:) | 新しく書かない。既存の関数の分岐だけ変える |
| qooViewer/ViewModels/CollectionStore.swift | (ファイルの先頭) | 消す(`existingURL` を usableURL へ) |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | isDirectory(atPath:) | 新しく書かない。既存の `ItemStatus.judgeFolder` の `.present` を読む |
| qooViewerTests/Identity/ItemStatusTests.swift | usableURL・trackedURL・judgePath のゴミ箱のテストを足す。`presentURL` の期待値を `.present` の照合へ | テスト |
| qooViewerTests/BookURLResolverTests.swift | 消す(確かめていた順番は ItemStatusTests の usableURL・trackedURL のテストへ) | テスト |
| qooViewerTests/BookLocationTests.swift | 場所を確定できない本の期待値を found へ | テスト |
| qooViewerTests/CollectionAutoFolderScanTests.swift | ゴミ箱の本・同期フォルダの期待値を「尋ねる」へ | テスト |
| qooViewerTests/BookExportViewModelTests.swift | ゴミ箱の本が一覧に出ない・ゴミ箱のカバー画像を使わないテストを足す | テスト |
| qooViewerTests/LibraryBackupTests.swift | コレクションのゴミ箱の本にも識別子を書くテストを足す | テスト |
| qooViewerTests/RecentFilesAndAccessTests.swift | ブックマークが使えず記録したパスに在る本が開ける・掃除で残るテストを足す | テスト |
| qooViewerTests/Support/FileAccessOnTestThread.swift | existingURL の呼び出しを usableURL へ、`extension BookURLResolver` を消す | テスト |
| qooViewerTests/BookExistenceProbeRecordedPathTests.swift | `evaluate()` の期待値 3 つを消す | テスト |
| qooViewerTests/AppStateOpenTests.swift | `outsideTrash` の期待値を `usableURL` へ。ゴミ箱の中の前回の本のテストを足す | テスト |
| qooViewerTests/SmartLibraryTests.swift | ゴミ箱の中のスマートライブラリの本のテストを足す | テスト |
| qooViewer/Services/LibraryImportExportService.swift | firstLocated(_:volumes:access:make:) | 移す元は同じファイルの `locate` と `makePendingItems` の中の同じループ(表 1 の 4)。場所の判定は既存の `ItemStatus.judge`。機能の側の private(共通部品には足さない) |
| qooViewer/Models/BookSequence.swift | resolve(access:) | 新しく書かない。`existingURL` の呼び出しを既存の `ItemStatus.judge` と usableURL へ |
| qooViewer/Services/CollectionCoverExtractor.swift | extract(itemID:) | 同上 |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | resolve(_:) | 同上 |
| qooViewer/Views/BookmarkListView.swift | addBookmark(atPageIndex:pageKey:) | 新しく書かない。`LayoutStore.resolvedURL` の呼び出しを既存の `ItemStatus.judge` と trackedURL へ |
| qooViewer/ViewModels/CollectionStore.swift | inTrashItemIDs | 消す(同期でもゴミ箱の本を尋ねるので、ゴミ箱の中かを覚えない) |
| qooViewer/ViewModels/CollectionStore.swift | syncFolderStatus(_:volumes:access:) | 新しく書かない。既存の `ItemStatus.judgeFolder` の `.present` を読む |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| usableURL | usableURLLeavesTheTrashOut(ItemStatusTests。present・undetermined(ゴミ箱の外 / 中)・inTrash・ほかの 4 通り) | CI |
| trackedURL | trackedURLFollowsIntoTheTrash(ItemStatusTests。present・inTrash・undetermined・ほかの 4 通り) | CI |
| judgePath | pathJudgementReportsTheTrash(ItemStatusTests。`.Trash` の下のパスは inTrash) | CI |
| A 使う所のゴミ箱 | aTrashedBookIsNotListed(BookExportViewModelTests) | CI |
| 1 | aTrashedBookIsNotListed(BookExportViewModelTests) | CI |
| 3 | aTrashedCoverImageIsNotUsed(BookExportViewModelTests。`resolvedExternalCoverURL` が nil) | CI |
| B 使う所の場所を確定できない本 | anExistingRecordedPathIsFound(BookLocationTests。旧 anExistingRecordedPathPreventsMissing の期待値を found へ) | CI |
| 4 | anExistingRecordedPathIsFound(BookLocationTests) | CI |
| 4 | aBookWithAnUnusableBookmarkOpensFromItsPath(RecentFilesAndAccessTests。開ける・掃除で行が残る) | CI |
| D 見分ける所のゴミ箱 | trashedCollectionBooksKeepTheirIdentifier(LibraryBackupTests) | CI |
| 2 | trashedCollectionBooksKeepTheirIdentifier(LibraryBackupTests) | CI |
| 5 | aTrashedBookIsAskedAbout(CollectionAutoFolderScanTests。旧 aTrashedBookIsKeptWithoutAsking) | CI |
| 6 | aMissingSyncFolderIsAskedAboutWhenGoneOrTrashed(CollectionAutoFolderScanTests。旧 aMissingSyncFolderIsAskedAboutOnlyWhenItIsGone) | CI |
| C パスだけの判定 | pathJudgementReportsTheTrash(ItemStatusTests) | CI |
| 7 | aSmartBookInTheTrashIsMissing(SmartLibraryTests。`SmartBookOpenProbe.presence` が missing) | CI |
| 7 | aLastBookInTheTrashIsAbsent(AppStateOpenTests。`LastBookPresence` が absent) | CI |
| 1 | aGoneBookmarkFallsBackToTheRecordedPath(ItemStatusTests。`BookURLResolver` と一緒に消した BookURLResolverTests の確かめ ―― aBareExistingPathIsEnough・nothingAtAllYieldsNil・aBookmarkWinsOverTheBarePath・abrokenBookmarkFallsThrough・aBookmarkToADeletedFileIsSkipped・everyCandidateFailingYieldsNil ―― は、これと ItemStatusTests の pathOnly・anUnusableBookmarkIsUndetermined が見る。theResolverRunsOffTheMainActor は、取っ手 `FileAccess` が `FileSystem.run` の中でしか得られないので型が保証する) | CI |
| 4 | anItemWithoutABookmarkIsFoundAtItsRecordedPath(BookLocationTests。期待値は同じで、消した `existingURL` の呼び出しを usableURL へ。anExistingRecordedPathPreventsMissing は anExistingRecordedPathIsFound へ名前と期待値を変えた) | CI |
| 8 | theOldPathOfARenamedFileIsMissing(BookExistenceProbeRecordedPathTests。`evaluate()` の期待値を消す。aBookOnAnUnmountedVolumeIsUnknown・aBookWhoseRecordedVolumeIsGoneIsUnknown も同じ) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 台帳の漏れ | qooViewer/Models/BookSequence.swift(コンパイラに出て台帳に無い) | 台帳の漏れではない。雛形の `--callees` に `CollectionStore` を渡していない(型全体の呼び出しが入るため)。`existingURL` の呼び出しは一時的な非推奨の警告で拾った |
| 台帳の漏れ | qooViewer/Services/CollectionCoverExtractor.swift(コンパイラに出て台帳に無い) | 同上 |
| 根拠を求められた判断 | 表 4 の差を、関数ではなく出る場所(画面)で数えた | 関数で数えると組 B は「使わない」が最小になるが、編集ウインドウ・書き出し・表紙の読み込みで今開ける本が開けなくなる(Q08「従来できたことができなくならない」)。表 2 は出る場所ごとの行なので、差も同じ単位で数えた |
| 根拠を求められた判断 | 表 2 の 5・6 は表 4 に置かない(統一の組ではなく、依頼者が決めた振る舞いの変更) | 2026-12-18 の会話で依頼者が了承。.claude/requirements.md Q43 |
| 根拠を求められた判断 | 保存データの書き出し・読み込みはゴミ箱の中の本も追う(表 1 の 2) | 保存データの JSON はバックアップ(.claude/rules/persistence-and-saved-data.md)。ゴミ箱の中を追わないと、その本のブックマーク・レイアウトが書き出しから落ち、読み込みでも取り込まれない(照合役の指摘)。Q43 は内部で辿ることを認めている |
| 範囲外 | 開く前の確かめ(待ち札・期限)の 4 通り、`StoredBookLocator`・`CollectionItemOpenProbe`・`SmartBookOpenProbe` の型そのもの | 構成図の段 2(本を開く)。この段では答えの写し方だけを揃える |
| 範囲外 | `BookLocation`(コレクションの表示の型)を窓口 C の答えと 1 つにするか | 構成図 2 節で「段の計画で決める」とした。段 2 で開く前の確かめと一緒に決める |

## 引き継ぎ

- docs/14・docs/08・docs/10・docs/06・docs/02(BookURLResolverTests の行)・docs/13・MANUAL の該当行と、.claude/rules/home-collections-file-browser.md(同期の「ゴミ箱の中は何もしない」・`ItemStatus.outsideTrash` の文)・.claude/rules/relocation-and-feature-switches.md(`evaluate()` の文)は、実装と同じ変更で直す。
