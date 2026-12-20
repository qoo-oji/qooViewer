# 段 4: ファイルの操作・サムネイル・ファイルの窓の使い方

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | ファイル操作の取り消しで、「操作したそのものか確かめ、違えば理由を出す」を 1 つの関数にし、`FileSystem.run` 1 回で済ませる。今はコピー・作ったもの全般・名前の変更・一括の名前の変更・新規フォルダの 5 か所が確かめと理由で 2 回ずつ、移動が全件で 1 回と違った項目ごとに 1 回呼ぶ |
| 2 | コピーの取り消しを `TransferUndo.trashCreated` に 1 本化する。違いは「置き換えた元をゴミ箱から戻す」だけで、圧縮・展開・エイリアスの受領書は置き換えた元を持たない |
| 3 | ロックされた項目の確認を 1 つの関数にする(移動・ゴミ箱と完全な削除・名前の変更・一括の名前の変更の 4 か所)。ロックの見方は操作ごとに意味が違うので引数で渡す |
| 4 | サムネイルの「ディスクの控えにあれば使い、無ければ作って控える」を 1 つの関数にする(表紙に指定したページ・動画・そのほかの 3 か所)。作り方だけを渡す |
| 5 | `FileSystem.run` で渡された窓を使わない 30 か所を 1 件ずつ確かめた結果のとおりに直す: ファイルに触らない 5 か所のうち 4 か所は `FileSystem` の枠から出す、ゴミ箱の有無の 2 か所は 1 つにして窓を受け取る形にする、残り 24 か所は変えない(表 7) |
| 6 | 変えない: 確認の文言・順番・件数、取り消しの結果と試し直せるかの判定、ロックの見方、サムネイルの鍵・絵・控える条件(シークレットウインドウでは書かない)、同時に作る数 |
| 7 | 段は 1 つ。量の見込みはアプリのコードで 9 ファイル |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量: 同じ手順がファイル操作に 10 か所、サムネイルに 3 か所ある | アプリのコードの行は 74 減る(+143 / -217。コメントを除く)。関数は 2 つ増え(足す 3: `confirmingLocks`・`cachedOnDisk`・`encoded`、消す 1: `partitionByIdentity`)、型の宣言は 2 つ減る(`ImageBox` 2 つ) | 無し(画面・ファイル・保存データ・作り直せるデータのどれも変わらない) | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| changedReason | `nonisolated static TransferUndo.changedReason(for url: URL, since identity: FileIdentity?, access: borrowing FileAccess) -> String?`(操作したそのものなら nil、違えば理由) | 既存の `changedReason(for:access:)`(FileCommands.swift 337)に、どの呼び出しも直前に書いている `FileIdentity.matches` を入れる。`partitionByIdentity`(344)は `trashCreated` の中へ入れて消す |
| trashCreated | `static TransferUndo.trashCreated(_ receipts: [TransferReceipt], fileOps: FileItems) async -> FileUndoResult`(形は今のまま。送れた項目の、置き換えた元を戻す手順を足す) | 移す: `CopyFilesCommand.undo`(FileCommands.swift 138〜175)の後半。戻すのは既存の `FileItems.restoreFromTrash`(空なら何も知らせない) |
| confirmingLocks | `private func FileBrowserOperations.confirmingLocks(on urls: [URL], action: LockedItemAction, totalCount: Int, openBookCheck: [URL], isBlocked: @escaping @Sendable (URL, borrowing FileAccess) -> Bool) async -> (urls: [URL], unlocks: Bool)?`(続ける項目と、ロックを外すか。nil は中止。1 つも残らなければ空を返し、どうするかは呼ぶ側。移動のマウントの表は、今と同じく 1 回だけ読んで渡す) | 移す: FileBrowserOperations.swift の `transfer`(313〜335)・`remove`(463〜484)・`rename`(547〜553)・`bulkRename`(656〜673)。見方は既存の `FileItems.movingIsBlockedByLock`・`isLocked`・`containsLockedItem` を渡す |
| cachedOnDisk | `private func FileBrowserThumbnailProvider.cachedOnDisk(_ job: Job, key: FileBrowserThumbnailKey?, isDataless: Bool, make: () async -> MadeThumbnail) async -> PagePixelBuffer?`(控えを読む → 追い出されたファイルなら作らない → 数えて作る → 控える・失敗を覚える) | 移す: `run` の中の 3 か所(FileBrowserThumbnailProvider.swift 715〜746・763〜783・786〜818)。控えは既存の `FileBrowserThumbnailDiskCache`、結果は既存の `MadeThumbnail` |
| encoded | `nonisolated static func FileBrowserThumbnailProvider.encoded(_ image: CGImage, maxPixelSize: CGFloat) -> MadeThumbnail`(JPEG にし、頼まれた大きさの画素に復号する。失敗なら `.failed`。同期の関数で、どちらの呼び出しも `FileSystem.run` の中から呼ぶ ―― この型は `@MainActor` なので、外で呼ぶとメインに乗る) | 移す: `run` の 737〜742 と 797〜801 の同じ 3 行。中身は既存の `jpegData(from:)`・`ImageDecoder.decodePixels` |
| hasTrash | `TrashAvailability.hasTrash(for:mounts:access:)`・`hasTrash(forAll:access:using:)`・`FileOperationEnvironment.hasTrash: @Sendable (URL, borrowing FileAccess) -> Bool`(窓を受け取る。メインの上から呼ぶとコンパイラが止める) | 既存の同じ関数(TrashAvailability.swift 28・40、FileOperationEnvironment.swift 11)。fs-commonization の表 3「FileSystem」の決まり(同期に触る口は窓を受け取る。例外は `ReadableFile` だけ)に合わせる |
| canTrash | `FileItems.canTrash(_ items: [URL]) async -> Bool`(形は今のまま。`moveToTrash` も呼ぶ) | 既存の口(FileItems.swift 99)。`moveToTrash` の中の同じ 1 行(363)を置き換える |
| combine | `@concurrent nonisolated static func ImageExporter.combine(leftImage:rightImage:outputExtension:) async throws -> Data` | 既存の関数(ImageExporter.swift 139)。ファイルに触らない計算なので、`FileSystem.run` で包む代わりに関数がメインの外で走る。同じ形の前例は `FileBrowserThumbnailProvider.decode` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A 操作したそのものかの確かめ | 確かめと理由で `FileSystem.run` を 2 回(5 か所)、確かめは全件 1 回で理由は違った項目ごとに 1 回(移動)。見る中身と文は同じ。数は結果が変わる操作 | 理由を返す 1 つの関数・真偽と理由の 2 つの関数のまま | 0・0 | 理由を返す 1 つの関数 | 無し |
| B 作ったものをゴミ箱へ送る取り消し | 置き換えた元を戻す(コピー)、戻さない(圧縮・展開・エイリアス。受領書の `replacedItemInTrash` は必ず nil)。数は結果が変わる操作 | 送れた項目に置き換えた元があれば戻す・どれも戻さない | 0・1 | 送れた項目に置き換えた元があれば戻す | 無し |
| C ロックされた項目の確認の後 | 残りで続ける(移動。写すものが残りうる)、1 つも残らなければ終わる(ゴミ箱・一括の名前の変更)、「続ける」のほかは終わる(名前の変更。1 件なのでスキップは出ない)。数は結果が変わる操作 | 残った項目を返して呼ぶ側が決める・1 つも残らなければ関数が終わらせる | 0・1 | 残った項目を返して呼ぶ側が決める | 無し |
| D 確認の間に開かれた本の見張り | 変える項目を見る(移動・ゴミ箱・名前の変更)、選んだ項目の全部を見る(一括の名前の変更。名前が変わらない項目も)。数は結果が変わる操作 | 見る項目を引数で渡す・変える項目だけを見る | 0・1 | 見る項目を引数で渡す | 無し |
| E ディスクの控えの手順 | 3 か所とも同じ順。追い出されたファイルかを、作る前に見る(表紙のページ・動画)、作る手順の中で見る(そのほか)。数は結果が変わる種類 | 作る前に見るかを引数で渡す・3 種とも作る前に見る | 0・0 | 作る前に見るかを引数で渡す | 無し |
| F ファイルに触らない計算を走らせる所 | `FileSystem` の枠(5 か所。うち表紙のページの JPEG 化は、読みの続きで呼ぶ所と同じ関数にするので枠のまま)、`@concurrent` の関数(`decode`)。どちらもメインの外。数は見える違い | メインの外の普通の関数・`FileSystem` の枠のまま | 0・0 | メインの外の普通の関数 | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/ViewModels/FileCommands/FileCommands.swift | undo() | `TransferUndo.changedReason`・`trashCreated`(コピー・名前の変更・一括の名前の変更・新規フォルダの 4 つの `undo`) |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | undo(_:fileOps:cancellation:progress:putBack:) | `TransferUndo.changedReason` |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | trashCreated(_:fileOps:) | `CopyFilesCommand.undo` から移す。`FileItems.restoreFromTrash` |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | changedReason(for:since:access:) | `FileIdentity.matches`(Services/FileItems/FileOperationTypes.swift)と `access.exists` |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | changedReason(for:access:) | 消す(上の関数になる) |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | partitionByIdentity(_:access:) | 消す(`trashCreated` の中へ) |
| qooViewer/ViewModels/FileBrowserOperations.swift | confirmingLocks(on:action:totalCount:openBookCheck:isBlocked:) | 移す元は表 3。`asking`・`FileItems` のロックの見方を使う |
| qooViewer/ViewModels/FileBrowserOperations.swift | transfer(moving:copying:to:releasingCut:) | `confirmingLocks` |
| qooViewer/ViewModels/FileBrowserOperations.swift | remove(_:immediately:) | `confirmingLocks` |
| qooViewer/ViewModels/FileBrowserOperations.swift | rename(_:to:) | `confirmingLocks` |
| qooViewer/ViewModels/FileBrowserOperations.swift | bulkRename(_:) | `confirmingLocks` |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | run(_:) | `cachedOnDisk`・`encoded` |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | cachedOnDisk(_:key:isDataless:make:) | 移す元は表 3。`FileBrowserThumbnailDiskCache` |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | encoded(_:maxPixelSize:) | 移す元は表 3。`ImageDecoder` |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | videoThumbnailJPEG(of:loader:) | 既に `@concurrent` なので `FileSystem.run` を外すだけ |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | ImageBox | 消す(`CGImage` は箱無しで渡せる。表 7) |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | makeThumbnail(for:maxPixelSize:) | 既に `@concurrent` なので `FileSystem.run` を外すだけ |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | ImageBox | 消す(使う所が無くなる) |
| qooViewer/Services/FileItems/FileItems.swift | canTrash(_:) | `TrashAvailability.hasTrash` |
| qooViewer/Services/FileItems/FileItems.swift | moveToTrash(_:unlockingLocked:) | `canTrash` |
| qooViewer/Services/FileItems/FileItems.swift | transfer(_:to:options:isMove:perform:) | `FileOperationPreflight.itemsWithNamesTooLong`(マウントの表と文字列だけで決まる)を直に呼ぶ |
| qooViewer/Services/FileSystem/TrashAvailability.swift | hasTrash(for:mounts:access:) | 既存の関数に窓の引数を足す |
| qooViewer/Services/FileSystem/TrashAvailability.swift | hasTrash(forAll:access:using:) | 既存の関数に窓の引数を足す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | FileOperationEnvironment | `hasTrash` の型に窓の引数を足す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | live | `TrashAvailability.hasTrash` |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | pseudoTrash(at:hasTrash:replaceJournal:) | `hasTrash` の型だけが変わる |
| qooViewer/Services/FileItems/FileItems.swift | keepingBoth | `hasTrash` に窓を渡すだけ(「置き換える」の退避と片付けの 2 か所) |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | hasTrash | 型に窓の引数を足す(上の `FileOperationEnvironment` の行と同じ) |
| qooViewer/Services/ImageExporter.swift | combine(leftImage:rightImage:outputExtension:) | 既存の関数を `@concurrent` の async にする |
| qooViewer/Views/ViewerView.swift | exportImage(_:) | `ImageExporter.combine` |
| qooViewerTests/FileOperations/FileCommandTests.swift | 取り消しの理由・置き換えを含むコピーの取り消しのテストを足す、`hasTrash` の閉包の引数 | テスト |
| qooViewerTests/FileOperations/FileOperationServiceTests.swift | `hasTrash` の引数 | テスト |
| qooViewerTests/FileOperations/FileOperationVolumeTests.swift | `hasTrash` の引数 | テスト |
| qooViewerTests/FileOperations/WriteSideTests.swift | `hasTrash` の閉包の引数 | テスト |
| qooViewerTests/FileOperations/DisposableVolumeTrashTests.swift | `hasTrash` の閉包の引数 | テスト |
| qooViewerTests/FileBrowser/FileBrowserOperationsTests.swift | `hasTrash` の閉包の引数、確認の間に開かれた本のテスト | テスト |
| qooViewerTests/FileBrowser/FileBrowserThumbnailTests.swift | 表紙のページをディスクの控えから読むテストを足す | テスト |
| qooViewerTests/ImageExporterTests.swift | `combine` を await で呼ぶ | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1 | (自動のテストなし: make-plan.py --count で数える) | 手元の数え |
| changedReason | changedReasonTellsReplacedFromMissing(新。そのもの・別の項目・無い、の 3 つ) | CI |
| A 操作したそのものかの確かめ | bulkRenameStopsAndUndoChecksIdentity(既存) | CI |
| A 操作したそのものかの確かめ | createFolderUndoLeavesAnotherFolder(新。同じ名前の空の別のフォルダに触らない) | CI |
| A 操作したそのものかの確かめ | moveUndoPutsBackPerFolderInOneBatch(既存。消えた項目があっても残りは戻る) | CI |
| trashCreated | copyUndoTrashesTheCopies(既存) | CI |
| B 作ったものをゴミ箱へ送る取り消し | copyUndoRestoresOnlyWhatItCouldSend(新。2 件を置き換えて写し、1 件が別の項目に変わったら、送れた方の元だけが戻り、一部だけ済んだと返る) | CI |
| B 作ったものをゴミ箱へ送る取り消し | undoWhereThereIsNoTrashIsNotRetryable(既存) | CI |
| B 作ったものをゴミ箱へ送る取り消し | conflictReplaceAndUndo(既存) | CI |
| confirmingLocks | movingLockedItemsAsksAndKeepsTheLock(既存) | CI |
| C ロックされた項目の確認の後 | movingSkipsLockedItems(既存) | CI |
| C ロックされた項目の確認の後 | trashingSkipsLockedItems(既存) | CI |
| C ロックされた項目の確認の後 | deletingFoldersWithLockedItemsAsks(既存) | CI |
| C ロックされた項目の確認の後 | renamingLockedItemAsks(既存) | CI |
| C ロックされた項目の確認の後 | bulkRenameAsksAboutLockedItems(既存) | CI |
| C ロックされた項目の確認の後 | droppingOnlyLockedMovesStillCopiesTheRest(新。移動が全部ロックされていてスキップしても、写すほうは運ぶ) | CI |
| D 確認の間に開かれた本の見張り | bulkRenameIsRefusedWhenAnyChosenItemOpensDuringTheLockPrompt(新。名前の変わらない項目が開かれても断る) | CI |
| cachedOnDisk | providerCachesInMemoryAndOnDisk(既存) | CI |
| E ディスクの控えの手順 | providerMakesVideoThumbnails(既存) | CI |
| E ディスクの控えの手順 | shelfCoverPageFollowsTheRecordedRotation(既存) | CI |
| E ディスクの控えの手順 | shelfPageIsReadBackFromDisk(新。別の提供役は作り直さない) | CI |
| E ディスクの控えの手順 | providerDoesNotWriteToDiskForPrivateWindows(既存) | CI |
| E ディスクの控えの手順 | providerRemembersFailures(既存) | CI |
| encoded | shelfPageIsReadBackFromDisk(新。最初の提供役の絵が `encoded` を通る) | CI |
| hasTrash | freshLocalVolumeHasATrash(既存。本物の判定を、使い捨てボリュームで) | CI |
| canTrash | canTrashMatchesOperation(既存) | CI |
| combine | theCombinedDataIsEncodedInTheRequestedFormat(既存。await で呼ぶ) | CI |
| F ファイルに触らない計算を走らせる所 | theCombinedDataIsEncodedInTheRequestedFormat(既存) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | 窓を使わない 30 か所のうち 18 か所は変えない。合意済みの例外の口で読んでいる: 読み手 `openForReading`・`makeArchiveReader`・`openPDFDocument`(StackNest の参照ファイル、本の中身の一覧 2、表紙の取り込み 2、`PageLoader` 4、`ViewerViewModel` の目次・書誌 2)、文書の窓口の `imageSource`(コレクションの表紙・タイル)、OS の枠組みに渡す `frameworkURL`(アプリのアイコン 3、動画の読み出し 1、PDF のしおり 1 と書誌の PDF のぶん) | 調査 R11 は「窓を通さずに読む」「ファイルに触らない計算」と書いたが、実物を読むと違った。fs-commonization の表 3「FileSystem」: 例外は `ReadableFile` だけ(パッケージ・CoreGraphics・ImageIO が途中で同期に呼ぶので窓を受け取れない)。`frameworkURL` は OS の枠組みに許可の付いた場所を渡す口で、ファイルには触らない |
| 根拠を求められた判断 | 表紙に指定したページの JPEG 化は、ファイルに触らない計算だが `FileSystem` の枠のまま | 出すにはメインの外で走る関数がもう 1 つ要る(`encoded` は読みの続きでも呼ぶので同期)。照合役の指摘で見つけた |
| 範囲外 | 同じく 5 か所は変えない: 一時ファイルの片付け 2 と見張りの作成(`Services/FileSystem/` の中)、読み込み層の記述子を閉じる(`VolumeUnmounting`)、英単語の辞書を先に読む(`MetadataRulesStore`) | どれもブロックしうる仕事で、`FileSystem` の上で走らせる理由がある(各所のコメント) |
| 根拠を求められた判断 | 調査は 27 か所と数えたが 30 か所 | `(_: borrowing FileAccess)` と書いたもの・`submit` を含めて 2026-12-20 に数えた |
| 根拠を求められた判断 | `CGImage` を渡す箱(`ImageBox`)は 2 つとも要らない | `CGImage` を `@concurrent` の関数へ渡す形を Swift 6・警告を誤りにして組み、通ることを確かめた(2026-12-20)。`ViewerView` は今も箱無しで渡している |
| 根拠を求められた判断 | `confirmingLocks`・`cachedOnDisk`・`encoded` は共通部品にせず、それぞれの型の中の関数にする | 使うのはその型だけ(要求 Q44) |
| 見送り | 衝突の「置き換える」でのロックの確認(`transferOptions`)は `confirmingLocks` にまとめない | 運んでいる途中の確認なので `asking` を通さない決まり(`asking` のコメント)。答えの扱いも違い、スキップも残り全部を止める |
| 見送り | 移動の取り消しの「置き換えた元を戻す」(`didRestore`)は 1 件ずつのまま | 戻した直後に、その場所へ元を戻す順番に意味がある |
| 根拠を求められた判断 | 前後の計測はしない | 保存データの読み書きの回数も、メインの上の仕事の量も変わらない(要求 Q18 の計測の条件に当たらない) |
| 根拠を求められた判断 | 追い出されたファイル(iCloud など)で作らないことの自動のテストは無い | テストで追い出されたファイルを作れない(docs/15「サムネイル」)。順番は今のまま移す |

## 引き継ぎ

- docs/15-file-browser.md 1215〜1219(取り消しは実行したときの実体にだけ触る)と docs/15 のサムネイルの節は、振る舞いが変わらないので直さない。関数の名前が出る所が増えたら実装と同じ変更で直す
- 済み: `scripts/ledger/tables/identity-dispositions.tsv` の `hasTrash(for:mounts:)` の行の鍵を書き直した(`changedReason` に新しい行は要らなかった)。調査の R11 に表 7 への参照を足した
- 原因不明: `ExternalMoveTests.collectionRefreshReportsRenamedBooks` が全テスト 1 回目(2026-12-20)で落ちた(移した本が知らせに載らない)。単独と全テスト 2 回目は通った。段 4 の差分はこのテストが通る処理に触れていない。再び落ちたら、負荷の高いときのブックマークの解決から調べる
