# 2026-12-17 のコードレビューの指摘の修正

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 終了の時に書く所(インスペクタの書きかけのメタデータ)の書き込みも保存してから終わる: 窓口 `Records.finishWritesBeforeTermination` が `Records.willFinishWritesNotification` を出してから保存を待ち、インスペクタは `NSApplication.willTerminateNotification` ではなくこれを受ける |
| 2 | 終了で保存を待つ窓口(`AppDelegate.records`)を、主ウインドウの onAppear ではなく App の init で渡す |
| 3 | 元を消す移行(`BookListMigration` の 3 つ・下書きの移行・同定の記録の移行)は、表か旧列を読めなかった回と、移した行を保存できなかった回は元(UserDefaults の鍵・corpus.json・drafts.json・移行の印)を残し、次の起動でやり直す |
| 4 | 窓口 `Records.add` は、写しに在る id の行(自前の id を持つ表)をモデルにしない。親の表を読めなかった回は子の行を足さず、`update` で親を付け替えない |
| 5 | 記録の片付け `ItemRecords.keep` は、札の鍵を持つ表(`Owner.keyTables`)か記録の表を読めなかった回は何もしない |
| 6 | アプリのディスクキャッシュ 4 つ(ページのサムネイル・ファイルブラウザの絵・コレクションの札の絵・ページ一覧)の読み出しは、決まった 4 本の直列の実行先(`FileIO.performInCacheLanes`)で走る |
| 7 | 表紙の元画像の複製は、差し替え・既定へ戻すときに、行の書き換えを保存した後で消す(`Records.afterSaving`)。保存できなかったら消さず、起動時の掃除に任せる |
| 8 | 見える振る舞いは表 2 のほかは変えない |
| 9 | 文書: docs/06・docs/14・docs/15 と .claude/rules/persistence-and-saved-data.md の該当の行 |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(--count、HEAD 4617b6de から) | 行 +144 −53 = +91・型の宣言 ±0・func +13 −4 = +9(足す: 終了の知らせ・`isReadable`・`keyTables`・キャッシュの実行先・移行の保存待ち・保存の後に呼ぶ口 `afterSaving`) | 無し | 無し | 無し |
| 2 | ブランチ: ⌘Q の時にインスペクタで書きかけのメタデータは行の写しに書かれるが保存されずに終わる(main: その場で保存した) | 保存してから終わる(main と同じ) | 保存データ(メタデータ) | ホームのインスペクタ | docs/06-persistence.md:89-93 |
| 3 | ブランチ: 移行の表を読めなかった回・保存できなかった回も元を消す(履歴・OFF の間に変わった本・母体の記録・下書き・同定の記録の移行の印) | 元を残し、次の起動で移す。移す行がある起動は保存を待つ(母体の記録 2 万冊でメインが 0.07 s → 0.62 s、一度きり。保存の待ち 0.57 s が移行の中へ移った) | 保存データ(UserDefaults・corpus.json・drafts.json・記録) | 無し(起動) | docs/06-persistence.md:66-72 |
| 4 | 同じ id の行を 2 度足すと同じ id のモデルが 2 つ保存される・親の表を読めなかった回の子は親無しで保存され、親の付け替えは写しだけが変わる(どれも今の呼び出し元では起きない) | どれも書かない | 保存データ(SwiftData) | 無し | docs/06-persistence.md:66-72 |
| 5 | 札の鍵を持つ表を読めなかった起動は、その札を全部外し、ほかの札の無い記録を消す | 何もしない(次の起動で片付く) | 保存データ(記録のブックマーク) | 無し | docs/06-persistence.md:66-72 |
| 6 | ブランチ: キャッシュの読み出しは頼むごとに新しい実行先(一度に 400 件で 403 スレッド・36 ms) | 決まった 4 本(7 スレッド・55〜69 ms。いずれも小さな PNG 400 枚の実測、2026-12-17) | 作り直せるデータ(キャッシュ) | 一覧・グリッドのサムネイル | docs/15-file-browser.md:87 |
| 7 | 表紙の画像を差し替える・既定へ戻すと、前の複製を行の保存より前に消す | 行の保存の後で消す。保存できなかったら消さない(起動時の掃除が隔離する) | ファイル(CollectionCoverSources) | 無し | docs/14-library-collections.md:184-187 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| finishWritesBeforeTermination | `Records.finishWritesBeforeTermination(center: NotificationCenter = .default) -> Bool`(`@discardableResult`) |
| isReadable | `Records.isReadable(_ type: any StoredRow.Type) -> Bool` |
| legacyAnchors | `Records.legacyAnchors(of:) -> [LegacyAnchor]?`(読めなければ nil。以前は空) |
| keyTables | `ItemRecords.Owner.keyTables: [any StoredRow.Type]` |
| afterSaving | `Records.afterSaving(_ work: @escaping @Sendable (_ saved: Bool) -> Void)`(実行者のキューの上で呼ぶ) |
| performInCacheLanes | `FileIO.performInCacheLanes<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 元を消す移行の条件 | 読めたかを見ない・保存を待たない(BookListMigration 3 つ)/ 読めたかを見ない・保存を待つ(下書き)/ 読めたかを見ない・印を立てる(同定の記録)/ 読めたかを見て保存を待つ(表紙の分離) | 読めて保存できた後に元を消す・読めた後に元を消す(保存は待たない)・次の起動で表が空でなければ元を消す | 1・2・2 | 読めて保存できた後に元を消す | 3 |
| キャッシュの読み出しの実行先 | 頼むごとの実行先(4 つのキャッシュ)/ 専用の 1 本(欄の有無の確かめ `FolderExistenceProbe`) | 決まった 4 本・頼むごとの実行先・1 本 | 1・1・1 | 決まった 4 本 | 6 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/App/QooViewerApp.swift | applicationWillTerminate |
| qooViewer/App/QooViewerApp.swift | init |
| qooViewer/App/QooViewerApp.swift | body |
| qooViewer/Services/BookPageListCache.swift | pageList |
| qooViewer/Services/CollectionCoverSourceStore.swift | remove |
| qooViewer/Services/CollectionTileImageStore.swift | decode |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | contains |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift | data |
| qooViewer/Services/FileOperations/FileIO.swift | (ファイルの先頭) |
| qooViewer/Services/FileOperations/FileIO.swift | cacheLaneTurn |
| qooViewer/Services/FileOperations/FileIO.swift | cacheLanes |
| qooViewer/Services/FileOperations/FileIO.swift | nextCacheLane |
| qooViewer/Services/FileOperations/FileIO.swift | performInCacheLanes |
| qooViewer/Services/Identity/ItemRecords.swift | (ファイルの先頭) |
| qooViewer/Services/Identity/ItemRecords.swift | keep |
| qooViewer/Services/Identity/ItemRecords.swift | merge |
| qooViewer/Services/Identity/ItemRecords.swift | migrateIfNeeded |
| qooViewer/Services/Persistence/BookListMigration.swift | insertHistory |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateCorpus |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateCoverRedo |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateHistory |
| qooViewer/Services/Persistence/RecordExecutor.swift | legacyAnchors |
| qooViewer/Services/Persistence/RecordExecutor.swift | save |
| qooViewer/Services/Persistence/Records.swift | add |
| qooViewer/Services/Persistence/Records.swift | apply |
| qooViewer/Services/Persistence/Records.swift | afterSaving |
| qooViewer/Services/Persistence/Records.swift | allIfReadable |
| qooViewer/Services/Persistence/Records.swift | finishWritesBeforeTermination |
| qooViewer/Services/Persistence/Records.swift | isReadable |
| qooViewer/Services/Persistence/Records.swift | legacyAnchors |
| qooViewer/Services/Persistence/Records.swift | loadParents |
| qooViewer/Services/Persistence/Records.swift | loaded |
| qooViewer/Services/Persistence/Records.swift | table |
| qooViewer/Services/Persistence/Records.swift | willFinishWritesNotification |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | migrate |
| qooViewer/Services/ThumbnailDiskCache.swift | hasThumbnail |
| qooViewer/Services/ThumbnailDiskCache.swift | thumbnail |
| qooViewer/ViewModels/LayoutStore.swift | clearShelfCover |
| qooViewer/ViewModels/LayoutStore.swift | replaceShelfCoverImage |
| qooViewer/ViewModels/LayoutStore.swift | setShelfCoverPageKey |
| qooViewer/ViewModels/LayoutStore.swift | removeShelfCoverImageAfterSaving |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | body |
| qooViewerTests/FileOperations/FileIOTests.swift | cacheLaneWorkRunsAtMostFourAtATime を足す |
| qooViewerTests/LayoutStoreTests.swift | replacedShelfCoverImagesAreRemovedOnlyAfterTheRowIsSaved を足す |
| qooViewerTests/MetadataDraftStoreTests.swift | draftsStayWhileTheMetadataTableIsUnreadable を足す |
| qooViewerTests/RecordsFaultTests.swift | 表 6 の 6 つのテストを足す |
| qooViewerTests/RecordsTests.swift | legacyAnchors の戻り値が Optional になった所 |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2 | writesMadeOnTheTerminationNoticeAreSaved(知らせを受けて書いた行が保存される) | CI |
| finishWritesBeforeTermination | writesMadeOnTheTerminationNoticeAreSaved(同上) | CI |
| 3 | bookListMigrationKeepsItsSourcesUntilSaved(読めない回・保存できない回は元が残り、次で移る) | CI |
| 3 | draftsStayWhileTheMetadataTableIsUnreadable(下書きのファイルが残る) | CI |
| 3 | itemRecordMigrationWaitsForUnreadableLegacyColumns(印を立てず、読めれば移す) | CI |
| legacyAnchors | itemRecordMigrationWaitsForUnreadableLegacyColumns(同上) | CI |
| 元を消す移行の条件 | bookListMigrationKeepsItsSourcesUntilSaved(同上) | CI |
| isReadable | draftsStayWhileTheMetadataTableIsUnreadable(同上) | CI |
| 4 | duplicateIdentifiedRowIsNotSavedTwice(保存されるモデルは 1 つ) | CI |
| 4 | childIsNotAddedWhileTheParentTableIsUnreadable(子を保存しない) | CI |
| 4 | childIsNotMovedWhileTheParentTableIsUnreadable(親を付け替えず、ほかの欄は書く) | CI |
| 5 | keepLeavesRecordsWhileTheOwnerTableIsUnreadable(札と記録が残り、読めれば片付く) | CI |
| keyTables | keepLeavesRecordsWhileTheOwnerTableIsUnreadable(同上) | CI |
| 6 | cacheLaneWorkRunsAtMostFourAtATime(200 件で同時に 4 つまで) | CI |
| performInCacheLanes | cacheLaneWorkRunsAtMostFourAtATime(同上) | CI |
| キャッシュの読み出しの実行先 | cacheLaneWorkRunsAtMostFourAtATime(同上) | CI |
| 7 | replacedShelfCoverImagesAreRemovedOnlyAfterTheRowIsSaved(保存の後で消え、保存できなければ残る) | CI |
| afterSaving | replacedShelfCoverImagesAreRemovedOnlyAfterTheRowIsSaved(同上) | CI |
| 1 | replacedShelfCoverImagesAreRemovedOnlyAfterTheRowIsSaved(--count で数えた) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | ページ送りのたびの保存(レビューの 7) | 0.4 秒のまとめ書きを外したのは依頼者の判断(2026-12-16、docs/06-persistence.md:78-83)。保存はメインの外で、1,000 回のページ送りでメインの時間は変わらない |
| 見送り | 読めない表を使うたびにメインで読み直す(レビューの 8) | 取得の失敗はストアが壊れたときだけの稀な場面(設計の前提「レアケースで仕様を複雑にしない」)。書き込みは表 2 の 3〜5 で止まる |
| 見送り | 表が読めない回の既定のグループは画面にだけ出る(レビューの 9) | そこへ作るコレクションは表 2 の 4 で保存されなくなり、DB の不整合は無くなった |
| 根拠を求められた判断 | `ModelContext` を専用のキューで使うこと(レビューの 11) | `com.apple.CoreData.ConcurrencyDebug 1` を Debug の設定に入れて全体のテスト 2,571 本を流し、違反の停止は無かった(「multi-threading assertions enabled」の出力を確かめた。設定は終わった後に消した) |
| 根拠を求められた判断 | 表 2 の 2 の終了の順は自動のテストで AppDelegate を通さない | `applicationWillTerminate` は知らせを出してから待つだけ。受ける側の順は `writesMadeOnTheTerminationNoticeAreSaved` が確かめる。インスペクタの `.onReceive` が知らせを出した呼び出しの中で同期に動くことは、見えないウインドウの SwiftUI のビューで実測した(出した直後に 1 回) |
| 根拠を求められた判断 | 表 1 の 2 は自動のテストが無い | 公式の保証は見つからなかった(検索 2026-12-17)ので実測した: onAppear の代入を外したテストのホストで、SwiftUI の delegate の中の `AppDelegate` の `records` が入っていた。onAppear の代入は外した |
| 台帳の漏れ | 資源の台帳の表(新しい `DispatchQueue`・`Mutex`・`NotificationCenter.post`・外した `FileIO.submit`) | 台帳は CI の材料で作る決まり。CI の Resource ledger が出した差で表を直す |
