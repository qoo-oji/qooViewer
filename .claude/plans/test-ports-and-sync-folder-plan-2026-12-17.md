# テストの口の補いと、同期フォルダを同定の共通部品へ載せ直す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 行の窓口 `Records` の読みと保存の失敗を、テストから起こせる口を設ける(`Records.init(container:faults:)`、`RecordFaults` は既定で失敗しない。アプリは既定だけを使う)。読めなかった回の決まり(I17: 写しにしない・足さない・`update` は何もしない)と、保存できなかった回の決まり(`waitForWrites` が偽・写しは書いた値のまま・次の保存でまた試す)を CI のテストで確かめる |
| 2 | 文書の窓口 `DocumentFolder` の口がメインで呼ばれたら、Debug のアプリ(テストのホストの外)で止める(`assertionFailure`)。例外の 3 つ(docs/06-persistence.md:134 ―― 起動時の同期の読み込みと `keepAside`、全削除の予約の実行、表紙の分離の移行)は `DocumentFolder.onMainThread` で包む。CI の起動の確かめで 4 つ目(`Dependencies.live()` が `BookDiskCaches.shared` に初めて触ってキャッシュの置き場を作る、段 10 の前からメインで同期だった所)が見つかり、同じく包んだ(155e3615、依頼者がコミットに合意 2026-12-17)。CI の起動の確かめ(`scripts/ci/smoke-control-port.py`)が Debug のアプリを動かすので、メインでの呼び出しが CI で落ちる |
| 3 | 記録の札のうちテストの無いものを足す: `exportFolder`・`externalCover` の書き手と付け替えない決まり、`lastBook`・`metadata`・`autoRenameTarget` の起動時の片付け(`keep`)で残るもの・消えるもの |
| 4 | 場所で断る判定の写し(`SecretFolderStore.currentAppWideMatcher`、`isSecretAppWide` はこれを通す)も、テストが渡すシークレットフォルダ(`Recording.$secretFoldersForTesting`)を読む。タスクの値は FileIO の実行先(呼ぶたびの `DispatchQueue`)へ届かないので、FileIO の中で判定する 2 か所(動画のサムネイルの先回りの `videoFiles`・走査役の `finishScan`)は、FileIO に入る前に作った `Matcher` を受ける(規則「続けて確かめるなら Matcher を 1 つ作って使い回す」と同じ形)。ファイルブラウザの絵・動画のサムネイルの先回り・カバーの指定・コレクション表紙の抽出のシークレットフォルダのテストを足す |
| 5 | 画面の型の中で書き込みの可否を決めている所のうち、テストから呼べるもの(`BulkRenameBookmarksSheet.rename`)にシークレットフォルダのテストを足す。ビューの閉包の中の 2 つ(ブックマークの一覧の名前の変更・インスペクタのメタデータの確定)と、実装の時に private と分かった 2 つ(`MetadataWorkspace`・`OpenBookExportSheet.canSelectCover`)は表 7 |
| 6 | シークレットフォルダの一覧の変わった知らせを、ストアが自分の知らせ先(アプリの一覧は `NotificationCenter.default`、テストのストアは自分専用)へ出し、受ける 5 か所(`AppState`・`BookLayoutEditorViewModel`・`MetadataEditorView`・`SmartLibraryCatalog` は `isAppWideStore` での絞り込みをやめ、`MetadataGenerator` は渡されたストアの知らせ先を聞く)は知らせ先を受ける(表 4)。淡色を決め直す経路を CI で確かめる |
| 7 | Debug の制御口の `secretFolder`(作業ツリーにある未コミットの変更)をコミットし、CI の起動の確かめに「表示中の本のフォルダを足すとその本へ書かなくなり(`state` の `isRecorded`。書き込みの項目の淡色と同じ値 ―― `menu` の淡色は今の状態を映さないことがある、docs/12)、外すと戻る」を足す |
| 8 | 同期フォルダの状況(`syncFolderStatus`)・自動リネームの対象フォルダの切り分け(`AutoRenameTargetProbe.availability`)・自動登録フォルダの欄の有無の確かめ(`FolderExistenceProbe`)を、窓口 C の 1 つの口 `ItemStatus.judgeFolder` に通す。順番(ボリュームの接続を同定まで → 許可 → そのパスに在るか → ブックマーク)は窓口が持ち、機能は答えを今の扱いへ写すだけ(自動リネームのよく使う項目・ネットワーク・読み書きの許可は自動リネームの決まりとして残す)。欄の有無は許可を問わない今の答えのまま(`hasAccess: true`・ブックマーク無しで呼び、`.present` だけを「在る」、ほかは「無い」へ写す)、専用の直列のキューと 10 秒の期限(docs/14-library-collections.md:1051-1056)も残す |
| 9 | 覚えている本の場所の付け替え(`CollectionStore.relocateFoundLocations`)は、共通の `FileSystemChange.relocator` で写す今の形のまま残す(ファイルブラウザ・サイドパネルの持つパスと同じ追従の形)。CLAUDE.md の括弧書きの「自分のパスの扱い」の一覧から外す |
| 10 | 自動登録フォルダの実体のパス(`CollectionStore.AutoFolder.canonicalBlocking`)を、窓口 B の口 `ItemFacts.realPath` に移す。`FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed`(呼ぶのはここだけ)は外す |
| 11 | 同期フォルダは未リリースなので互換を持たない(依頼者 2026-12-16): `BookCollection.autoFolderVolume`・`CollectionRow.legacyAutoFolderVolume`・起動の後の移行 `adoptLegacyAutoFolderVolumes` を外し、ストアの世代を 11 にする(10 は段 11 の 3 つの一覧の表が使っていた) |
| 12 | 見える振る舞いは表 2 のほかは変えない |
| 13 | 起動の後の移行(`adoptLegacyAutoFolderVolumes`、メインでコレクションの行を読む)が無くなるので、1 万冊の起動の流れ(`launchFlow`)を前後で測り、コミットメッセージに書く。同期フォルダ・欄の判定は FileIO の上のままで、メインの仕事は変わらない |
| 14 | 文書: docs/14(同期・自動登録フォルダ・実体の確認)、docs/06(世代・旧列を消す例外を決まり 5(docs/06-persistence.md:161)に書く ―― 未リリースの列だけ・文書の窓口の例外の包み方・I17 と保存の失敗の口)、docs/02・docs/12(テストの口・制御口)、.claude/rules の該当の段落、CLAUDE.md の「the sync still carries part of its own path handling …」の括弧書きを、表 1 の 8〜11 に合わせて直す |
| 15 | コミットは 2 つ: テストの口とテスト(1〜7)/ 同期フォルダ(8〜11)。台帳は CI の材料で作り直す |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(036dfa56 から --count で数える) | 見込み: 行 −20〜+40(足す: 失敗の口・`judgeFolder`・`realPath`・メインの確かめと例外の包み・知らせ先。外す: 移行と旧列・知らせの絞り込み 4 つ・同期フォルダと自動リネームと欄の有無の確かめの 3 つの手順・`followSymbolicLinksAsFarAsAllowed`)。前より増えたら実績で合意を伺う。実績(--count、036dfa56 から): 行 +158 −106 = +52・型の宣言 +2(`RecordFaults`・失敗の印)・func +2 ―― 見込みの上限を 12 行超えた。依頼者が実績で合意(2026-12-17)。CI の後の直し(4 つ目の例外の包み・制御口の `isRecorded`・同期の比べ方を窓口 A の鍵へ)で +53 | 無し | 無し | 無し |
| 2 | 同期フォルダのボリュームを以前置いていた列 `BookCollection.autoFolderVolume` があり、起動の後に 1 回フォルダの記録へ移して空にする(ストアの世代 10) | 列も移行も無い(世代 11)。開いたストアの列は軽い移行で消える。同期フォルダは未リリースで、移行は 2026-12-13 から起動のたびに済んでいるので、移っていない値は無い | 保存データ(SwiftData の列) | 無し | docs/14-library-collections.md:1261、docs/06-persistence.md:161、docs/06-persistence.md:181-185、docs/06-persistence.md:389 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| judgeFolder | `ItemStatus.judgeFolder(atPath path: String, recordedVolume: String?, hasAccess: Bool, bookmark: Data?, followsLink: Bool, volumes: Volumes, files: FileProbe = .live) -> ItemStatus`(**ブロッキング**、FileIO の上で)。順に: 繋がっていないボリューム・記録したボリューム(`MountTable.volumeIdentifier` の値)がその位置に無い → `.volumeNotConnected`/ 許可が無い → `.noPermission`/ そのパスにフォルダが在る → `.present(そのパス)`/ 無い・フォルダでない: ブックマークがあれば `judge` の答え(動いた先の `.present`・`.inTrash`・`.absent` ほか)、無ければ `.absent`・`.noPermission`・`.notResponding` |
| realPath | `ItemFacts.realPath(_ url: URL, mounts: MountTable) -> URL`(**ブロッキング**)。記号リンクを途中の段も解き、ネットワークのボリュームの段に着いたらそこまで解いたパス、ローカルなら綴りをディスクのものに揃える。辿れないリンクは渡したまま(今の `AutoFolder.canonicalBlocking` の中身) |
| init | `Records.init(container: ModelContainer, faults: RecordFaults = .none)`。`RecordFaults` は `failsFetch: @Sendable (_ table: String) -> Bool` と `failsSave: @Sendable () -> Bool` を持つ値(テストは `InMemoryLibrary(faults:)` で渡す) |
| onMainThread | `DocumentFolder.onMainThread<T>(_ body: () throws -> T) rethrows -> T`(例外の 4 つだけが包む。包まれていないメインでの呼び出しは Debug のアプリで `assertionFailure`、テストのホストでは止めない) |
| isSecretAppWide | `SecretFolderStore.isSecretAppWide(path:)` と `currentAppWideMatcher: Matcher`(形は今のまま。`Recording.$secretFoldersForTesting` があればそれを返す ―― `Recording.of` と同じ読み方。`isSecretAppWide(path:)`・`isSecretAppWide(_:)` はこれを通す。タスクの値は FileIO の中へ届かないので、FileIO の中で判定する所は入る前にこれを読んで渡す) |
| init | `SecretFolderStore.init(defaults:isAppWide:)`(形は今のまま。知らせ先 `changes` はアプリの一覧なら `.default`、ほかは自分専用) |
| init | `AppState.init(isPrivateWindow:usesPageListCache:hiddenChrome:secretFolderChanges: NotificationCenter = .default)`。`BookLayoutEditorViewModel`・`SmartLibraryCatalog` も同じ名前の引数で受け、`MetadataEditorView` は `.default` を聞き、`MetadataGenerator` は渡されたストアの `changes` を聞く |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| フォルダが在るかの判定 | 同期フォルダ: 記録したボリュームがあるときだけ位置で照らし、許可、`fileExists`(リンクを辿る)とフォルダか、無ければブックマークを `judge` に掛ける(CollectionStore.swift:1905-1930)。自動リネーム: よく使う項目・繋がっていない・ネットワーク・記録したボリュームを位置で照らし、許可、`judgePath`(リンクを辿らない)と `lstat` でフォルダか、`access` で読み書き(AutoRenameScanning.swift:30-52)。欄の有無: 専用の直列のキューで 10 秒の期限付きに `fileExists`(リンクを辿る)とフォルダか、許可は問わない(CollectionAutoFolderRow.swift:264-279) | 窓口 C に judgeFolder を足し 3 つが答えを写す・同期と欄が自動リネームの切り分けを呼ぶ | 0・3 | 窓口 C に judgeFolder を足し 3 つが答えを写す | 無し |
| 覚えている本の場所の付け替え | `relocateAutoFolders` がアプリの中の変更のたびに `locationByItemID` の `.found` を新しいパスへ書き換える(CollectionStore.swift:1501-1514)。本の行・フォルダの設定は付け替え役(`BookRecordRelocator`・`FolderSettingBookmarks.relocate`)が動かし、実体の確認は付け替えの後に `AppStores` が頼む(AppStores.swift:747-760) | 共通の FileSystemChange.relocator で今のまま写す・動いたパスの下の場所を忘れて確かめ直しを待つ | 0・2 | 共通の FileSystemChange.relocator で今のまま写す | 無し |
| 自動登録フォルダの実体のパス | `AutoFolder.canonicalBlocking` が窓口 B の部品(`ItemFacts.resolvingLinks` を包む `FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed`・`ItemFacts.onDiskSpelling`)と、ネットワークの段で止まる決まりを自分で組む(CollectionStore.swift:1421-1427)。保存データの読み込みも同じ口を呼ぶ(LibraryImportExportService.swift:1116) | 窓口 B に realPath を足し AutoFolder が呼ぶ・AutoFolder の中のまま | 0・0 | 窓口 B に realPath を足し AutoFolder が呼ぶ | 無し |
| シークレットフォルダの一覧の変更の受け方 | 4 か所が `NotificationCenter.default` の `SecretFolderStore.didChange` を聞き、`isAppWideStore` で同じ絞り込みを別々に書く(AppState.swift:153-157、BookLayoutEditorViewModel.swift:196-201、MetadataEditorView.swift:559-562、SmartLibraryCatalog.swift:329-333)。`MetadataGenerator` は注入された知らせ先で `object:` に渡されたストアを聞く(MetadataGenerator.swift:119-124)。テストのストアも `.default` へ出す | ストアが自分の知らせ先へ出し受け手は知らせ先を受ける・今の絞り込みにテストだけの知らせを足す | 0・0 | ストアが自分の知らせ先へ出し受け手は知らせ先を受ける | 無し |
| 場所で断る判定のテスト | `Recording.of` はテストのシークレットフォルダ(タスクの値)を読むが、`isSecretAppWide` を直に呼ぶ所(コレクション表紙の抽出・コレクションへの追加・動画の先回り・走査役)と `currentAppWideMatcher` を読む所(スマートライブラリの一覧 SmartLibraryCatalog.swift:388・476、コレクションへの追加 CollectionStore.swift:1158、棚の表紙の読み込み ShelfCoverImportViewModel.swift:69)はアプリの一覧だけを読む(SecretFolderStore.swift:58・104-108、Recording.swift:16-20)。動画の先回りと走査役は FileIO の中で読む(FileBrowserVideoThumbnailWarmer.swift:227・243、CollectionAutoFolderScanner.swift:371) | currentAppWideMatcher がタスクの値を読み FileIO の中の 2 か所は入る前に読んだ Matcher を受ける・直に呼ぶ所を Recording.of へ替える | 0・1 | currentAppWideMatcher がタスクの値を読み FileIO の中の 2 か所は入る前に読んだ Matcher を受ける | 無し |
| 文書の窓口のメインでの呼び出し | 口は FileIO の中から呼ぶ決まりで、例外の 3 つはメインで同期(docs/06-persistence.md:134)。決まりを確かめるものは無い | Debug のアプリで止め例外は onMainThread で包む・CI の検査で呼び出し元を台帳から照らす | 0・0 | Debug のアプリで止め例外は onMainThread で包む | 無し |
| 行の窓口の読み・保存の失敗 | 読めなければ `load` が nil を返して記録し(RecordExecutor.swift:38-46)、保存できなければ記録して偽を返す(RecordExecutor.swift:144-154)。テストから起こす口が無い | Records の init が失敗の口を受ける・実行者を差し替えられる型にする | 0・0 | Records の init が失敗の口を受ける | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Identity/ItemStatus.swift | judgeFolder |
| qooViewer/Services/Identity/ItemFacts.swift | realPath |
| qooViewer/ViewModels/CollectionStore.swift | canonicalBlocking |
| qooViewer/ViewModels/CollectionStore.swift | syncFolderStatus |
| qooViewer/ViewModels/CollectionStore.swift | adoptLegacyAutoFolderVolumes |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | availability |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | isDirectory |
| qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift | followSymbolicLinksAsFarAsAllowed |
| qooViewer/Services/Persistence/RecordExecutor.swift | init |
| qooViewer/Services/Persistence/RecordExecutor.swift | load |
| qooViewer/Services/Persistence/RecordExecutor.swift | saveIfChanged |
| qooViewer/Services/Persistence/Records.swift | init |
| qooViewer/Services/Persistence/Documents.swift | onMainThread |
| qooViewer/Services/Persistence/Documents.swift | location |
| qooViewer/Services/Persistence/Documents.swift | removeAll |
| qooViewer/Services/Persistence/Documents.swift | create |
| qooViewer/Services/Persistence/Documents.swift | entries |
| qooViewer/Services/Persistence/Documents.swift | totalBytes |
| qooViewer/Services/Persistence/Documents.swift | trim |
| qooViewer/ViewModels/SecretFolderStore.swift | init |
| qooViewer/ViewModels/SecretFolderStore.swift | isSecretAppWide |
| qooViewer/ViewModels/SecretFolderStore.swift | currentAppWideMatcher |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift | sweep |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift | videoFiles |
| qooViewer/Services/CollectionAutoFolderScanner.swift | finishScan |
| qooViewer/ViewModels/MetadataGenerator.swift | start |
| qooViewer/ViewModels/SecretFolderStore.swift | setFolders |
| qooViewer/ViewModels/AppState.swift | init |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | init |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | subscribe |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | body |
| qooViewer/App/AppStores.swift | prepareItemRecords |
| qooViewer/App/DebugControlPort.swift | perform |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | (ファイルの先頭) |
| qooViewer/Models/BookCollection.swift | (ファイルの先頭) |
| scripts/ci/smoke-control-port.py | check_secret_folder |
| qooViewerTests/Support/InMemoryLibrary.swift | init に faults を足す |
| qooViewerTests/RecordsFaultTests.swift | 新しいファイル(読み・保存の失敗) |
| qooViewerTests/Identity/ItemStatusTests.swift | judgeFolder のテストを足す |
| qooViewerTests/Identity/ItemRecordsTests.swift | 札のテストを足す |
| qooViewerTests/SecretFolderTests.swift | 場所で断る判定・画面の型の判定・知らせのテストを足す |
| qooViewerTests/CollectionAutoFolderScanTests.swift | テストの題を直す・judgeFolder への写しのテスト |
| qooViewerTests/StorePersistenceTests.swift | 旧列のテストを外す |
| qooViewerTests/RecordsParentChildTests.swift | 旧列の値を外す |
| qooViewerTests/CollectionStageFiveTimingTests.swift | launchFlow から adoptLegacyAutoFolderVolumes の計時を外す |
| qooViewerTests/Identity/ItemFactsTests.swift | realPath のテストを足す |
| qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift | videoFiles に Matcher を渡す |
| qooViewer/App/QooViewerApp.swift | performPendingStoreResetIfNeeded |
| qooViewer/Services/CollectionCoverExtractor.swift | migrateShelfCoverSeparationIfNeeded |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateCorpus |
| qooViewer/Services/Persistence/Recording.swift | of |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | init |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | load |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | loadOnMain |
| qooViewer/Views/BulkRenameBookmarksSheet.swift | rename |
| qooViewer/Models/BookCollection.swift | autoFolderVolume |
| qooViewer/Services/Identity/ItemStatus.swift | init |
| qooViewer/Services/Identity/ItemStatus.swift | readLocalVolumeUUIDs |
| qooViewer/Services/Persistence/CollectionRows.swift | legacyAutoFolderVolume |
| qooViewer/Services/Persistence/Documents.swift | checksMainThread |
| qooViewer/Services/Persistence/Documents.swift | imageSource |
| qooViewer/Services/Persistence/Documents.swift | mainThreadAllowance |
| qooViewer/Services/Persistence/Documents.swift | requireOffMain |
| qooViewer/Services/Persistence/RecordExecutor.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/RecordExecutor.swift | failsFetch |
| qooViewer/Services/Persistence/RecordExecutor.swift | failsSave |
| qooViewer/Services/Persistence/RecordExecutor.swift | faults |
| qooViewer/Services/Persistence/RecordExecutor.swift | none |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | generations |
| qooViewer/ViewModels/AppState.swift | secretFolderChanges |
| qooViewer/ViewModels/AppState.swift | temporaryCopies |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | secretFolderChanges |
| qooViewer/ViewModels/CollectionStore.swift | init |
| qooViewer/ViewModels/CollectionStore.swift | isPresent |
| qooViewer/ViewModels/CollectionStore.swift | makePendingItems |
| qooViewer/ViewModels/CollectionStore.swift | scheduleExistenceRefresh |
| qooViewer/ViewModels/MetadataGenerator.swift | stop |
| qooViewer/ViewModels/SecretFolderStore.swift | changes |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | init |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | secretFolderChanges |
| qooViewer/App/AppStoresDependencies.swift | live |
| qooViewer/App/DebugControlPort.swift | content |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| judgeFolder・フォルダが在るかの判定 | folderExistenceProbeAnswers(既存の HangCrashAuditTests。欄の写しが今の期待値のまま)・judgeFolderFollowsTheSharedOrder(ItemStatusTests: 使い捨てボリュームと一時フォルダで、繋がっていない・別のボリューム・許可が無い(FileProbe で EPERM)・在る・フォルダでない・ブックマークが動いた先・ゴミ箱・無い・応答しない(EIO)の答え。同期フォルダの写しは既存の aMissingFolderOnAnUnconnectedVolumeOrWithoutAccessIsNotACandidate・aMissingSyncFolderIsAskedAboutOnlyWhenItIsGone・aFolderWithoutAccessIsNeverPresent、自動リネームの写しは missingTargetIsTurnedOffAndMoveIsSuggested・otherVolumeIsNotConnectedRatherThanMissing が今の期待値のまま通る) | CI |
| realPath・自動登録フォルダの実体のパス | aFolderThroughALinkToAShareIsRegisteredByTheSharePath(既存。今の期待値のまま)・realPathResolvesLinksAndSpelling(ItemFacts: 途中の段のリンク・大小文字・辿れないリンク) | CI |
| init(Records)・行の窓口の読み・保存の失敗 | fetchFailureIsNotCachedAndAddsNothing(RecordsFaultTests: 読めない回は空で答え、insert が何も足さず、返した id の update が何もしない。読めるようになった次の回は保存した行を読む)・saveFailureKeepsTheCopyAndRetries(waitForWrites が偽、写しは書いた値、失敗を外した次の保存で開き直しても残る) | CI |
| onMainThread・文書の窓口のメインでの呼び出し | documentWorkLeavesTheMainActorFree(既存。ほかに CI の smoke-control-port.py が既存の起動・本・ページ送り・メニュー・機能の切り替え・シークレットの窓を Debug のアプリで通し、包まれていないメインでの呼び出しがあれば落ちる) | CI |
| isSecretAppWide・場所で断る判定のテスト | coverExtractionSkipsSecretFolderBooks(コレクション表紙の抽出)・browserThumbnailsFollowTheSecretFolderJudgement(提供役がアプリの判定で書かない)・videoWarmerSkipsSecretFolders(sweep がタスクの値を Matcher にして FileIO の中へ渡す)・coverOverrideRefusesSecretFolderBooks・collectionAddsRefuseSecretFolderBooks(SecretFolderTests)・warmerRespectsProtectedLocations(既存。Matcher を渡す形で今の期待値のまま) | CI |
| init(SecretFolderStore・AppState)・シークレットフォルダの一覧の変更の受け方 | secretFolderChangeRedrawsWriteItems(テストのストアと AppState・編集のビューモデル・スマートライブラリの一覧に同じ知らせ先を渡し、足すと描き直しが届き淡色の値が変わる。`.default` には届かない) | CI |
| 表 1 の 3 | exportFolderAndExternalCoverOwners(ItemRecordsTests: 書き手が札を付け、本の付け替えでは覚えたパスが動かず、空にすると外れる)・launchCleanupKeepsLiveOwners(lastBook・metadata・autoRenameTarget の生きた札は残り、使われない札は消える) | CI |
| 表 1 の 5 | bulkRenameRefusesSecretFolderBooks(SecretFolderTests) | CI |
| 表 1 の 7 | secretFolderChangeRedrawsWriteItems(SecretFolderTests。ほかに CI の smoke-control-port.py の check_secret_folder が、表示中の本のフォルダを制御口で足すと `state` の `isRecorded` が偽、外すと真に戻るのを見る) | CI |
| 覚えている本の場所の付け替え | renamingTheSyncFolderInTheAppAsksNothing(既存。今の期待値のまま) | CI |
| 1 | make-plan.py --count(036dfa56 から)・launchFlow(CollectionStageFiveTimingTests、前後の計時) | CI |
| 2 | collectionSyncChoiceSurvivesReopening(StorePersistenceTests: 旧列の値を書く・読む期待値を外す)・legacyAutoFolderVolumeMovesIntoRecords(移行のテストを外す)・StoreSchemaGuardTests(世代 11) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | `MetadataWorkspace` の確定・鍵を外したときの書き戻しと `OpenBookExportSheet.canSelectCover` は、どちらも private(画面の型の中)なので CI のテストを足さない(表 1 の 5 は合意の時に「テストから呼べる」と書いたが、実装の時に呼べないと分かった。絞ったことに依頼者が合意、2026-12-17) | `MetadataWorkspace.commit` は private で生成役も要り、`canSelectCover` はビューの private。呼べるようにするにはテストのためだけの公開が要る(要求 Q16)。判定は `Recording.of` の 1 行で、RecordingTests が確かめる |
| 見送り | ブックマークの一覧の名前の変更(BookmarkListView.swift:874-879)とインスペクタのメタデータの確定(HomeInspectorMetadataSection.swift:593)の書き込みの可否は、ビューの閉包・ビューの関数の中で決めるので CI のテストを足さない | どちらも書く本の bookID を `Recording.of` に渡す 1 行で、判定そのものは RecordingTests が確かめる。テストから呼べる形にするにはテストのためだけの関数が要る(要求 Q16)。同じ判定の画面は 2026-12-16 に実機で確かめた |
| 範囲外 | アプリ全体で `FileManager.fileExists` を直に呼ぶ所(37 ファイル)のうち、本・フォルダの同定に当たるものを窓口 C へ寄せる | この作業は同期フォルダの持つ扱い(CLAUDE.md の括弧書き)とテストの口。種類の判定(落とされたものがフォルダか)・書き出し先・走査の見直し・アプリの置き場は同定ではない(要求 Q33) |
| 範囲外 | 自動リネームの対象フォルダの以前の列(`AutoRenameTarget.volumeUUID`)からの移行(AutoRenameStore.swift:58) | 自動リネームはリリース済みの機能で、互換を外すと決めたのは未リリースの同期フォルダだけ(依頼者 2026-12-16) |
| 根拠を求められた判断 | 引き継いだ台帳の関数・宣言の判定に、明らかな誤りがある(`BookMetadataStore.upsert` の `author`・`title` が「パス」、`LayoutStore.setCoverPageKey` の `forBookID`・`displayName` が「ページの鍵」など) | 036dfa56 の作り直しでは名前の付け替えだけを引き継いだ。人の判定の誤りは検査で見つからない(docs/16「既知の限界」)。直すなら台帳の判定の見直しとして別に扱う |
| 根拠を求められた判断 | 同期フォルダの「見分けられない」(ボリュームをまだ記録していない)は、`judgeFolder` の答えが「無い」でも何もしない写しを同期の側に残す | 自動リネームは記録が無くても「無い」を OFF の理由にし、同期は在るとき以外は何もしない(docs/14-library-collections.md:1164)。窓口の答えは同じで、写しが機能ごとに違うだけ |
| 根拠を求められた判断 | `judgeFolder` に自動リネームのブックマークを渡さない | 渡すと、動いた対象フォルダを「無い」で OFF にしなくなり、自動リネームの今の振る舞い(.claude/plans/auto-rename-study.md §6.2)が変わる |
| 根拠を求められた判断 | 文書の窓口のメインでの呼び出しは、テストのホストでは止めない | テストは窓口を直にメインから呼ぶ(DocumentsTests など)。アプリの経路は CI の起動の確かめが Debug のアプリで通す |
| 根拠を求められた判断 | 覚えている本の場所の付け替え(`relocateFoundLocations`)を外さない | 写しは共通の `FileSystemChange.relocator` で、パスを自分で比べ・揃えていない。外すと確かめ直しが終わるまで同期の印・帯が消えたり外に見えたりする(照合役の指摘 6)。持つパスを知らせで写す形はファイルブラウザ(FileBrowserState.swift:1549)・サイドパネル(SidePanelBrowserState.swift:294)と同じ |
| 根拠を求められた判断 | 同期フォルダと自動リネームのボリュームの記録を 1 つの組にしない | どちらも共通の `MountTable.volumeIdentifier` で読み、窓口 C の `ItemRecords.register` で書く(CollectionStore.swift:1936-1944、AutoRenameService.swift:404)。違うのは取る時期だけで、それは機能の仕様(自動リネームは足すとき、同期は在るのを初めて見たとき ―― 指定したときに無いことがある、docs/14) |
| 根拠を求められた判断 | CI の起動の確かめ(smoke-control-port.py の check_secret_folder と、Debug のアプリでの文書の窓口のメインの確かめ)は手元で流していない | Debug のアプリを利用者の画面で起動し、決まりの外れがあれば落ちる(クラッシュの報告が出る)。CI の Build(Debug)の手順が同じものを流す。--consumed は Swift の func・@Test だけを読むので、Python の手順は表 6 の説明に置いた |
