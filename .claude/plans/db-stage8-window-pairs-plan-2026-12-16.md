# DB 段 8: 同定の記録の登録を行の作成と組に・コレクションの並びの控えを書き込みの口で

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 同定の記録の札を持つ表(BookLayoutRow・BookmarkRow・BookMetadataRow・CollectionItemRow)の行を作る窓口の口は手がかり(無ければ nil)を受け取り、窓口がその表の札で記録を付ける。札を持つ表は手がかりを受け取らない insert を選べない。行を作る所が別に register を呼ぶのを無くす |
| 2 | CollectionStore の並びの控え(itemOrderRevision と 4 つの memo・registeredBookIDsMemo・syncAttentionCache)を書き込みで捨てるのは、ストアの書き込みの口(updateItem・updateCollection・updateLibrary・deleteItems・行を足す所)だけ。行を足す・消す・コレクションとライブラリを書くときは捨て、本の行の書き換えは本・題・追加日時・並び順・コレクションの欄が変わったときだけ捨てる。各操作の invalidateLookupCaches と notifyChanged の中の捨て方を無くす |
| 3 | コレクションの知らせの isCoverResult は、呼ぶ側が渡さず、書き込みの口がその操作の書き込みから付ける(書いたのが本の行の表紙の状態・比だけで、表紙待ちにした行が無いとき)。付く場面は今と同じ |
| 4 | 窓口の書く口・変更の知らせ・LayoutStore と BookMetadataStore の控えは今のまま(表 7) |
| 5 | 見える振る舞いは変えない。変わる所は表 2 だけ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コレクションの並びの控えは、表紙の結果を除く操作のたびに捨てる(表紙を待ちに戻すだけの操作・表紙の比を直すだけの操作でも) | 表紙の状態・比だけの書き込みでは捨てない | 画面: 変化なし(並びの答えは同じ。作り直しが減る) | ホーム(本棚・コレクション) | docs/14-library-collections.md:79 |
| 2 | 消したブックマーク・コレクションの本を取り消しで戻すとき(BookmarkStore.restore・CollectionStore.restoreItems)は記録に札を付けない | 戻した行の記録にも表の札が付く(既に付いていれば変わらない。手がかりは無いので札だけ) | 保存データ: 同定の記録の札(ItemRecordRow)。画面: 変化なし | 無し(保存データだけ) | docs/06-persistence.md:91-106 |
| 3 | コードの量(2bcdd7a2 から --count で数える) | 行 +118 −81(差 +37)・型 +2・func +10 −3(差 +7)。2026-12-16 依頼者が受け入れた | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| OwnedRow | `protocol OwnedRow: StoredRow { static var owner: ItemRecords.Owner { get } }`(BookLayoutRow .layout・BookmarkRow .bookmark・BookMetadataRow .metadata・CollectionItemRow .collection。記録の鍵は行の bookID) |
| UnownedRow | `protocol UnownedRow: StoredRow {}`(札を持たない表。手がかりを受け取らない insert はこの表だけが選べる) |
| insert | `func insert<R: OwnedRow>(_ row: R, anchors: BookRowAnchors?) -> RecordID` と `func insert<R: OwnedRow>(_ rows: [R], anchors: [String: BookRowAnchors?]) -> [RecordID]`。今の 2 つは `R: UnownedRow` に縛る |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 並びの控えの捨て方 | 操作ごとに invalidateLookupCaches を呼ぶ(約 20 か所)・notifyChanged が呼ぶ側の印を見て捨てる | 書き込みの口が前と後の値で捨てる・notifyChanged が印を見ずに必ず捨てる | 1・2 | 書き込みの口が前と後の値で捨てる | 1 |
| 表紙の結果の印 | 呼ぶ側が isCoverResult を渡す(setCoverReady・setCoverStatus) | 書き込みの口がその操作の書き込みから付ける・印をやめ受け手がどの知らせでも動く | 0・2 | 書き込みの口がその操作の書き込みから付ける | 知らせを出さない書き込み(既定のグループの作成・旧列の移し替え。どちらも起動の後に高々 1 回)の後の最初の表紙の結果には印が付かず、抽出役が 1 回積み直す(見える差・保存データの差は無い) |
| 同定の記録の登録 | 行を作る所が register を呼ぶ(LayoutStore 2・BookMetadataStore 1・CollectionStore 1・BookmarkStore 2・ViewerViewModel 2)・呼ばない(取り消しの戻し 2) | 札を持つ表の insert が手がかりを受け取る・行を作る所が register を呼ぶまま取り消しの戻しにも足す | 1・1 | 札を持つ表の insert が手がかりを受け取る | 2 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/Records.swift | insert |
| qooViewer/Services/Persistence/RecordRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookLayoutRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookmarkRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/BookMetadataRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/CollectionRows.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/PageLayoutRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/PageRotationRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/ReadingStateRow.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/ItemRecordRow.swift | (ファイルの先頭) |
| qooViewerTests/RecordsTests.swift | ownedRowsGetTheirOwnerOnInsert を足す |
| qooViewerTests/CollectionStoreTests.swift | orderMemoFollowsOnlyOrderFields・coverResultMarkComesFromTheWrites を足す |
| qooViewerTests/DataUndoTests.swift | undoRestoredRowsKeepTheirOwner を足す |
| qooViewerTests/BookmarkKeyResolutionTests.swift | テストが直に足す行に anchors を足す |
| qooViewerTests/LayoutStoreTests.swift | テストが直に足す行に anchors を足す |
| qooViewerTests/RecordExecutorTests.swift | テストが直に足す行に anchors を足す |
| qooViewerTests/RecordsParentChildTests.swift | テストが直に足す行に anchors を足す |
| qooViewerTests/ViewerViewModelTests.swift | テストが直に足す行に anchors を足す |
| qooViewer/Services/Persistence/BookLayoutRow.swift | owner( |
| qooViewer/Services/Persistence/BookLayoutRow.swift | rewritePageOrder( |
| qooViewer/Services/Persistence/BookMetadataRow.swift | apply( |
| qooViewer/Services/Persistence/BookMetadataRow.swift | owner( |
| qooViewer/Services/Persistence/BookmarkRow.swift | owner( |
| qooViewer/Services/Persistence/BookmarkRow.swift | relocated( |
| qooViewer/Services/Persistence/CollectionRows.swift | autoFolderURL( |
| qooViewer/Services/Persistence/CollectionRows.swift | importMergeNames( |
| qooViewer/Services/Persistence/CollectionRows.swift | owner( |
| qooViewer/Services/Persistence/ItemRecordRow.swift | fileNodeIdentifier( |
| qooViewer/Services/Persistence/PageLayoutRow.swift | state( |
| qooViewer/Services/Persistence/ReadingStateRow.swift | scalingMode( |
| qooViewer/Services/Persistence/RecordRow.swift | owner( |
| qooViewer/Services/Persistence/RecordRow.swift | yieldsToRelocatedRow( |
| qooViewer/Services/Persistence/Records.swift | add( |
| qooViewer/ViewModels/CollectionStore.swift | add( |
| qooViewer/ViewModels/CollectionStore.swift | deleteRows( |
| qooViewer/ViewModels/CollectionStore.swift | didWriteMembership( |
| qooViewer/ViewModels/CollectionStore.swift | insertRow( |
| qooViewer/ViewModels/CollectionStore.swift | move( |
| qooViewer/ViewModels/CollectionStore.swift | notifyChanged( |
| qooViewer/ViewModels/CollectionStore.swift | performRemoval( |
| qooViewer/ViewModels/CollectionStore.swift | rekeyItems( |
| qooViewer/ViewModels/CollectionStore.swift | remove( |
| qooViewer/ViewModels/CollectionStore.swift | removeItems( |
| qooViewer/ViewModels/CollectionStore.swift | setCoverReady( |
| qooViewer/ViewModels/CollectionStore.swift | setCoverStatus( |
| qooViewer/ViewModels/CollectionStore.swift | writesSinceNotice( |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| OwnedRow | ownedRowsGetTheirOwnerOnInsert(札を持つ 4 表の insert で記録に札と手がかりが付く) | CI |
| UnownedRow | ownedRowsGetTheirOwnerOnInsert(札を持たない表の insert は記録を作らない) | CI |
| insert | ownedRowsGetTheirOwnerOnInsert(まとめて作る口も本ごとの手がかりを記録へ) | CI |
| 並びの控えの捨て方 | orderMemoFollowsOnlyOrderFields(本の追加・削除・コレクションとグループの名前・グループの作成と並び順・コレクションの移動のあとは並びが窓口の行から並べ直したものと一致し、表紙の状態・比だけの書き込みでは itemMembershipRevision が進まない) | CI |
| 表紙の結果の印 | coverResultMarkComesFromTheWrites(setCoverReady・失敗・見送りでは印が付き、表紙待ちに戻す・本の削除では付かない ―― 今と同じ場面。本の追加の知らせは本の id を持たず、並んで走るほかのテストの知らせと見分けられないので数えない) | CI |
| 同定の記録の登録 | ownedRowsGetTheirOwnerOnInsert(行を作った所によらず記録に札が付く) | CI |
| 1 | orderMemoFollowsOnlyOrderFields(表紙を待ちに戻す書き込みのあとも並びの答えは同じ) | CI |
| 2 | undoRestoredRowsKeepTheirOwner(ブックマーク・コレクションの本を消して取り消しで戻した行の記録に札がある) | CI |
| 3 | orderMemoFollowsOnlyOrderFields(数は --count。テストは並びの一致で代える) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | 控えの直しを窓口の書く口から受け手へ渡す形(受け口)にしない | 控えを持つ表を書くのはそれぞれ 1 つのストアだけ(CollectionItemRow・CollectionRow・LibraryRow は CollectionStore、BookMetadataRow は BookMetadataStore、レイアウトの 3 表は LayoutStore)で、ストアは書く前と後の値を持つ。窓口に受け口を足す要が無い(2026-12-16 依頼者の決定) |
| 見送り | LayoutStore の layoutBookIDs・BookMetadataStore の registeredBookIDs と allRecords の控えは今のまま | どちらも操作の最後の notifyChanged 1 か所で直していて、経路ごとに散らばっていない(LayoutStore.swift:1228-1233、BookMetadataStore.swift:538-547) |
| 見送り | 変更の知らせを窓口から出さない(ビューアが自分の書き込みのあとに出す知らせも今のまま) | 知らせは操作ごとに 1 回へまとめてある(利用者の報告で入れた: LayoutStore.swift:943-954、BookmarkStore.swift:532-545、BookMetadataStore.swift:165-169)。振り直しの印 renumberedOnly は書き合いを止めるためで、同じ欄を書く BookmarkStore.renumberBookmarks は付けないので値からは決まらない(docs/06-persistence.md:98-100) |
| 見送り | 行の外の状態で捨てる控え(CollectionStore の locationByItemID の didSet・同期の確認・reload・releaseResources・機能 OFF のときの invalidateLookupCaches) | 依るのが行ではなく本の様子・確認の結果・ストアの寿命なので、その状態が変わる所で捨てるのが正しい(CollectionStore.swift:42・146・157・1473・1632-1635・1935・1944) |
| 先送り | 表紙の状態と比(coverState・coverAspect)をコレクションの本の行から別の表へ分ける | 抽出役が作る作り直せるデータが、利用者の並び・登録と同じ行にあるため、書き込みの口で並びの欄を比べる要がある(CollectionStore.swift:370-380)。分けるとモデルの変更になり、スキーマの世代・移し替え・開き直しのテストが要る(.claude/rules/persistence-and-saved-data.md)。この段はモデルを変えない(2026-12-16 依頼者の決定) |
| 見送り | 保存しない窓の判定(skipsPersistence・SecretFolderStore.isSecretAppWide)を窓口に入れない | 判定に要るのは窓(AppState.isPrivateWindow)・本(MangaBook.leavesNoRecord)・場所で、窓口の書く口は行しか受け取らない。入れると窓口が機能の状態を受け取る口が要る(.claude/requirements.md Q04「機能ごとの固有の口は禁止」) |
| 範囲外 | 設定・コンテナのファイル・履歴の窓口 | 段 9〜11 の範囲(主計画の「## 引き継ぎ」) |
| 見送り | 行を作らない register(BookMetadataStore.backfillIdentifiers・手がかりの補い・fillLocators、LayoutStore:566・856 の本に含まれないカバーのファイル、CollectionStore:1905・1922 ほかのフォルダの設定) | 書く行が無いので組にする書き込みが無い。登録の口は既に ItemRecords.register の 1 つ |
| 見送り | ViewerViewModel.importAutoTOCEntries が 1 行も足さなかったときの札 | 今は足さなくても .bookmark の札を付ける(ViewerViewModel.swift:2441-2458)。差を出さないよう、足さなかったときだけ今の register を残す |
| 見送り | 読書位置の表(ReadingStateRow)に札を足さない | 今の札(ItemRecords.Owner、ItemRecords.swift:25-39)に読書位置は無く、足すと新しい札と後始末の決まりが要る(CLAUDE.md「add no behaviour, states」) |
| 根拠を求められた判断 | 表 2 の 3(コードの量)に専用のテストを置かない | 数は make-plan.py --count が出す。テストで確かめる振る舞いが無い |
