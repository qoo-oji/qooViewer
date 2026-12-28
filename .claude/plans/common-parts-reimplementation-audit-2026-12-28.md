# 共通部品にある処理を独自に書いている所の監査(2026-12-28)

利用者の指示: 全ソースを対象に、作業範囲を限定せず、共通部品で用意されている処理を独自のコードで実装している所を無くす(requirements.md Q53)。

- 母数: アプリの Swift 518 ファイル・コメントと空行を除き 92,295 行・本体のある宣言 7,528。除外は無い(`private`・`body`・`init`・1 か所からしか呼ばれないものも入れる)。
- 読み方: 共通部品の側(Services)から順に、全ファイルを頭から終わりまで読む。読んだファイルは下の表に入れる。表に無いファイルが 0 になるまで終わりにしない(2026-12-28 に全 128 片を読み終えた)。
- 補助: 全宣言の字句の総当たり(`clones.py`)と、共通部品が包むシステム API を部品の外で使う所の一覧(台帳)。読む範囲を絞るためには使わない。

## 読み終えた範囲

全ファイルのコードを 128 片に分けて順に読んだ(片の番号は作業用。1 片は約 29KB)。未読は 0。

| 片 | 範囲 |
|---|---|
| 000〜016 | `Services/FileSystem/Access.swift` 〜 `Services/AutoRename/AutoRenameService.swift` |
| 017〜026 | `Services/AutoRename/AutoRenameService.swift` 〜 `Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift` |
| 027〜032 | `Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift` 〜 `Services/PageLoader.swift` |
| 033〜038 | `Services/PageLoader.swift` 〜 `Models/AutoRename.swift` |
| 039〜046 | `Models/AutoRename.swift` 〜 `ViewModels/AppearanceSettings.swift` |
| 047〜058 | `ViewModels/AppearanceSettings.swift` 〜 `ViewModels/FileCommands/FileCommandStack.swift` |
| 059〜070 | `ViewModels/FileCommands/FileCommandStack.swift` 〜 `App/DebugControlPort.swift` |
| 071〜076 | `App/DebugControlPort.swift` 〜 `Views/BookmarkListView.swift` |
| 077〜088 | `Views/BookmarkListView.swift` 〜 `Views/FileBrowser/FileBrowserOperationViews.swift` |
| 089〜094 | `Views/FileBrowser/FileBrowserOperationViews.swift` 〜 `Views/ListWindow.swift` |
| 095〜104 | `Views/ListWindow.swift` 〜 `Views/ProgressBarView.swift` |
| 105〜111 | `Views/ProgressBarView.swift` 〜 `Views/ViewerView.swift` |
| 112〜120 | `Views/ViewerView.swift` 〜 `Views/Welcome/Inspector/HomeInspectorPane.swift` |
| 121〜127 | `Views/Welcome/Inspector/HomeInspectorPane.swift` 〜 `Views/WindowTabGroupObserver.swift` |

## 見つけた所(判定と処置)

1〜71 は片 000〜032、72 からは片 033〜127 で見つけたもの(同じ部品に寄せるものは 1 行にまとめた)。最後の 5 行は、表の全行を `839f8fc8` のコードと突き合わせて見つけた残り。処置の「済み」は、今のコードに独自の書き方が無いことを確かめたもの。

| # | 独自に書いている所 | 使うべき共通部品 | 処置 |
|---|---|---|---|
| 1 | `FileAccess.info` の種類の `switch st_mode` | `FileAccess.kind(of:)`(Listing) | 済み。`FileAccess.kind(of:)`。ただし `st_mode & S_IFMT` を自分で比べる所が窓口の中と zip の読み手に 9 か所残っていた → 132 で済み |
| 2 | `FileSystem.entryNames` の `readdir` のループ | `forEachDirectoryEntry`(Listing) | 済み。`readdir` は `DirectoryEntries` だけ |
| 3 | `TemporaryFileStore.makeFileURL`・`FileAccess.temporaryFile`・`spillToTemporaryFile` が一時の名前をそれぞれ作る | 1 つの作り方 | 済み。`TemporaryFileStore.makeFileURL` |
| 4 | `StagedFileRegistry.releaseHolds(onVolume:)` の前方一致 | `PlaceKey.path(_:isAtOrUnder:)` | 済み。`PlaceKey` |
| 5 | `FileAccess.temporaryUsage` の前方一致 3 か所 | `PlaceKey.isAtOrUnder` | 済み。`PlaceKey` |
| 6 | 一時フォルダの残りを列挙して判定する手順が 2 か所(`removeStaleSessionDirectories`・`temporaryUsage`) | 1 つの列挙 | 判定(`staleEntries`)は 1 つになったが、一覧と走査は `FileManager` を直に呼んでいた → 133 で済み |
| 7 | `MoveVerification` の `resourceValues`・`enumerator` 直呼び(大きさ・種類・木の合計) | `FileAccess.info`・`forEachItem` | 一覧・大きさは窓口に替えた。`lstat` から姿を作る口が 2 つ残っていた → 134 で済み |
| 8 | `StagedFileSource.hasFreeSpaceForFill` の `statfs` | `FileAccess.availableCapacity` | そのまま。2 MB ごとに錠の中で呼ぶ所で、共通の問い合わせは 1 回約 15 ms、`statfs` は 0.0025 ms(2026-12-18 の実測と利用者の判断「A」がコメントにある) |
| 9 | `StagedFileSource.fetch` と `spillToTemporaryFile` の書き切りのループ | `WritableFile` の書き込み | 済み。`pwriteFully` |
| 10 | `FileItems.deletePermanently` のロックを戻すループが 2 か所、`moveToTrash` にもう 1 つ | 1 つにする | 済み。`FileItems.relock` |
| 11 | `FileItems.merge` の `Frame` と、`Listing` の `Frame` | 1 つにする | 済み(併合の 1 件ごとの判定は `MergeStep`)。たどりの控えは持つ欄が別(名前・組・規則の番号)で、共通の処理は無い |
| 12 | `renameCheckingDestinationFirst` の `lstat` | `FileSystem.itemExists` | 済み。`FileSystem.itemExists` |
| 13 | 時間切れの文が 2 か所(`ItemProblem.errorDescription`・`FileOperationError.errorDescription`) | `ItemProblem.timedOut` の文 | 済み。`ItemProblem.timedOut` の文だけ |
| 14 | `FileSystemChange.depth(of:)` と `PlaceKey.respell` の深さの数え方 | `PlaceKey` に 1 つ | 済み。`PlaceKey.depth` |
| 15 | `FileSystemChange.relocatedPath` の 1 件ずつのたどりと `Relocator` | `relocator()` | 済み。`relocator()` |
| 16 | `PlaceKey.path(_:isAtOrUnderAnyOf:)` の親をたどるループと `selfAndAncestors` | 1 つにする | 済み。`PlaceKey.anyAncestor` |
| 17 | `ItemFacts.lexicalComponents` と `PlaceKey.spelling` の `.`・`..` の畳み込み | 1 つにする | 済み。`PlaceKey.components(of:)` |
| 18 | 木の合計 `FileItems.byteCount` と `ProgressTracker.walk` | 1 つにする | 済み。容量は `DiskFootprint.total`、事前検査は `PlaceLoad`(パスの長さも同じ走査で見る) |
| 19 | `FileAccess.move(_:to:)`・`remove(_:)`(Writing)と `move(replacing:)`・`remove(_:_:)`(ItemChanges) | 後者 | 済み。`move(_:to:replacing:)`・`remove(_:_:)` だけ |
| 20 | `ReplaceBackupRecovery.listing` の「あと N 件」 | `FileBrowserProblem` の列挙 | 済み。`FileBrowserProblem.listing` |
| 21 | `RecordStoreFiles` の 2 関数と `StorageUsageScanner.databaseSize` が `-wal`・`-shm` をそれぞれ並べる | 1 つの一覧 | 済み。`RecordStoreFiles.files(ofStoreAt:)` |
| 22 | `StorageUsageScanner` の前方一致 3 か所・`isExistingDirectory`・`directorySize` | `PlaceKey.isAtOrUnder`・`FileAccess`・木の合計(18 と同じ) | 済み。`PlaceKey`・`FileAccess.kind(of:)`・`DiskFootprint.total` |
| 23 | `RecordStoreFiles.cannotWrite` と `FileOperationPreflight.checkWritable` | 1 つにする | 済み。`FileAccess.isKnownUnwritable` |
| 24 | `DocumentFolder.touchIfStale`・`ZipCompressor.add` の日時の計算 | `ItemTimestamp.date` | 済み。`ItemTimestamp` |
| 25 | `DocumentFolder` の置き場の作り方の繰り返し、`entries`・`trim`・`totalBytes` の列挙 | 1 つにする | 済み。`DocumentFolder.folder(_:in:)`・`listing` |
| 26 | `Records.mergingMoves` と `BookRelocationPlan.moves` の「止まる組が無くなるまで」 | 1 つにする | 済み。`BookRelocationPlan.withoutBlocked` |
| 27 | `ArchiveExtractionPlan.Namer.availableName`、あふれを止める足し算(`BookThumbnailer.readsTooMuchBefore` も) | `FileNameValidation.nextAvailableName`・1 つの足し算 | 済み。`FileNameValidation.firstAvailable`・`addingClamped` |
| 28 | zip の終端の記録を探す処理 3 つ、codepage437 の定義 2 つ、拡張欄をたどるループ 2 つ | 1 つにする | 済み。`EntryNameDecoder`・`extraField` |
| 29 | `ZipArchiveReader` がアプリから使われていない疑い | 呼び出し元を数える | 済み。テスト側へ移した |
| 30 | `CentralDirectoryZipReader.read` と `FileAccess.read(range:)`、`data(at:limit:)` の溜め方、`RarArchiveReader.dataPrefix` | 1 つにする | 済み。`collectPrefix` |
| 31 | `NestedArchiveResolver.materialized` の根の開き方、最近使った順の捨て方 | `openRootArchive` | 済み。`openRootArchive`・`RecencyOrdered` |
| 32 | `ZipCompressor.collect` の名前の重なり判定、`Source.Kind` | `FileNameValidation.foldedForComparison`・`ArchiveEntryDescriptor.Kind` | 済み。`foldedForComparison` |
| 33 | `CollectionsBackup`・`LayoutsBackup` の書き出しの「judge → trackedURL → beginAccess → 識別子」、`locate`・`firstLocated`、`ItemStatus` を通した後の `backfill` | `StoredBookLocator` に 1 つ | 済み。`StoredBookLocator.identify` |
| 34 | 名前の空白を落とした比較(CollectionsBackup に多数)、inode・device・volumeUUID を 1 つずつ写す所 | 1 つにする | 済み。`isSameName`・`HoldsFileNode` |
| 35 | `BackupFolderPaths.shouldImport`、一度だけ答える箱 2 つ、`AppUpdater.onMain` | `ItemStatus`・1 つの箱 | 済み。`SingleResume`。`BackupFolderPaths` は `VolumeTable.mayStall`・`FileAccess.kind` を使う |
| 36 | `AutoRenameScanner` の `VisitFrame`・`isPackage`・`AutoRenamePlan.roots`、`AutoRenameService.runPendingWork` の「上のフォルダだけ残す」 | 11 と同じ・1 つにする | 済み。`PlaceKey.outermost`(控えは 11 と同じ) |
| 37 | `AutoRename.isSettled` と `CollectionAutoFolderScan.isSettled`(`Snapshot`・`Observation` も二重) | 1 つにする | 済み。`SettlingObservation` |
| 38 | `CollectionAutoFolderScanner` の「存在の確かめ直しを頼む」3 か所 | 1 つにする | 済み。`requestExistenceRefreshIfWanted` |
| 39 | 本の形式の判定 `isArchiveFile \|\| isPDFFile \|\| isEpubFile`(BookInternalBrowsing 2・CollectionDropClassifier・DirectoryBrowser・DroppedBooks・FileBrowserEntry) | 1 つの判定 | 済み。`isBookFileName`・`isDocumentFileName` |
| 40 | 種類だけを読む `(try? access.info(url, …, [.kind]).get())?.kind`(BookLoader・CollectionDropClassifier・DroppedBooks・ComicInfoResolver・CoverImageResolver ほか) | `FileAccess` に 1 つ | 済み。`FileAccess.kind(of:followingLinks:)` |
| 41 | パスでの重なりを落とす `seen.insert($0.path).inserted`(BookLoader・BookOpenRequest・DroppedBooks 2) | 1 つにする | 済み。`uniqued(by:)` |
| 42 | 本の並び `BookSequence(entries: … .file(path:) …, position: 0)`(ExternalOpenPreparation 2) | 1 つにする | 済み。`BookSequence(files:)` |
| 43 | 空白を落として空なら nil(ComicInfo.bookmarks・EpubStructureResolver 2) | `ExportText.trimmed`(全体の道具へ) | 済み。`trimmed`・`nonBlank` |
| 44 | `PageKeyRelocation`・`BookInternalBrowsing.matchKey` の前方一致 | `PlaceKey`(フォルダの本のキーだけ) | 済み。`PlaceKey`・`BookInternalBrowsing.prefix(ofContainer:)` |
| 45 | `CollectionTileImageStore.claimTrim` | `DiskCacheBudget.claimTrim`・`DiskCache` | 済み。`DiskCacheBudget` |
| 46 | `FileBrowserListSystemIcons` と `FileBrowserThumbnailProvider` の `runningCount`・待ち行列 | `ConcurrencySlots`(続きを読んで確かめる) | 済み。`ConcurrencySlots` |
| 47 | sRGB の描き場所を作る `CGContext(…)`(CollectionTileImageStore・BookThumbnailer・ContrastCorrector) | `PagePixelBuffer` か 1 つの作り方 | 済み。`ImageDecoder.opaqueContext`(`OrientationBaking` は元の画像の色空間を保つ別の描き先) |
| 48 | フォルダの直下を見る `directContents`・`directlyContainsImageFile`・`DirectoryProbe.hasSubdirectory`・`BookThumbnailer.firstImageFile` | 1 つにする | そのまま。答えと打ち切りの条件が別で、一覧の読みはどれも `forEachItem` |
| 49 | 大きさ `(info.totalSize ?? info.fileSize).map(Int64.init)`(FileBrowserListing・FileBrowserLinkResolver・CollectionAutoFolderScan) | `ItemInfo` に 1 つ | 済み。`ItemInfo.displaySize` |
| 50 | 別名の判定 `isAlias == true && kind != .symbolicLink`(FileBrowserLinkResolver 2・FileBrowserEntry) | `ItemInfo` に 1 つ | 済み。`isAliasFile` |
| 51 | 待たされうる場所の判定 `traits(of:).mayStall` と `isOnDisconnectedVolume` の組(FileBrowserListing・OpenWithApplications 2・FileBrowserLinkResolver) | `VolumeTable` に 1 つ | 済み。`VolumeTable.mayStall(at:)` |
| 52 | `FileBrowserThumbnailDiskCache.entryName` の 2 文字の枝分け | `DiskCacheBudget.entryName(sharded: true)` | 済み。`DiskCacheBudget` |
| 53 | レイアウトの変更を署名で見分ける `handleLayoutChange`(CollectionCoverExtractor・FileBrowserThumbnailProvider) | 1 つにする | そのまま。待ち行列と控えを持つ側・版を進めるだけの側で、共通なのは「署名が違うか」の比較だけ |
| 54 | `BookWindowOpener` の `DispatchQueue.main.asyncAfter` 2 か所、`CollectionCoverExtractor.scheduleRefill` の「次に 1 回」 | `Task.after`・1 つの間引き | 済み。`Task.after`・`CoalescedWork` |
| 55 | `CollectionCoverSourceStore.isValidFileName` | `FileNameValidation` | 済み。`FileNameValidation` |
| 56 | コレクションへの追加(`makePendingItems`・`CollectionAutoFolderScanner` ほか)と保存データの読み込みの最中に移った本 | `BookIDFollower`(まとめて追う形) | 済み。`BookIDFollower` |
| 57 | `FileBrowserThumbnailProvider` の待つ人の束(サムネイルと別名の解決で 2 組: waiters・途中でやめる・まとめて答える) | 1 つにする | 済み。`ResultWaiters` |
| 58 | 「上限に達したら全部捨てる」表と集合(FileBrowserThumbnailProvider 4・FileBrowserListSystemIcons 3・AutoRenameService 3) | 上限つきの入れ物 1 つ | 済み。`remember(_:forKey:limit:)`(`CappedMemo.swift`) |
| 59 | バイト列の読み取り(`MatroskaDimensionReader`・`VideoContainerDimensionReader`・`MediaContainerSniffer`・`PDFCatalogAugmenter.matches`・zip の LE 読み取り)と `validated`・`advance` | バイトの読み手 1 つ | 済み。`ByteReading` |
| 60 | 縦横比を保って収める寸法(`VideoThumbnailAspect.fitted`・`CoverImageResolver.fittedSize`・`RetaggedHEVCThumbnailLoader.downscale`・`ContrastCorrector`) | `CoverImageResolver.fittedSize`(全体の道具へ) | 済み。`CoverImageResolver.fittedSize`・`ImageDecoder.pixelSize` |
| 61 | `RetaggedHEVCThumbnailLoader.ImageBox`・`ImageSink` | `DecodedImage`・一度だけ答える箱(35 と同じ) | 済み。`DecodedImage`。`ImageSink` は同期に受け取る最初の 1 枚の箱で、待つ箱(`SingleResume`)とは働きが別 |
| 62 | 画像の寸法と向きの読み取り(`ImageDecoder` 3・`ImageIntegrityCheck`・`OrientationBaking.orientation`)と `sourceOptions` 2 つ | `ImageDecoder` に 1 つ | 済み。`ImageDecoder` |
| 63 | PDF の辞書から名前・辞書を取り出す並び(`PDFCatalogAugmenter.name`・`PDFStructureResolver` 2・`PDFImageExtractor` 5) | 1 つの読み手 | 済み。`PDFDictionary` |
| 64 | `PDFImageExtractor.largestEmbeddedImagePixelSize` と `primaryImageStream` の集め方 | 1 つにする | 済み。`largestImage(of:)` |
| 65 | `PDFPageGeometry.applyClockwiseRotation` と `ImageDecoder.orientedDrawing` の 90・180・270 度 | 1 つにする | 済み。`ImageDecoder.orientedDrawing` |
| 66 | `ExportedBookMetadataEntry.init` ほか書き出しの項目の識別子の写し | `HoldsFileNode.fileNodeIdentifier` | 済み。`identified(by:)` |
| 67 | `PDFXMPMetadata`・`ComicInfoXML`・`PDFStructureResolver` の空白を落とす処理 | 43 と同じ | 済み。`trimmed`・`nonBlank` |
| 68 | ISO 8601 の時刻の書式(EpubExporter・PDFXMPMetadata) | 1 つにする | 済み。`Date.formatted(.iso8601)` |
| 69 | `PageFileName.unique` と 27 の名前 | 27 と同じ | 済み。`FileNameValidation.firstAvailable` |
| 70 | `PDFDocumentCache` の最近使った順 | 31 と同じ | 済み。`RecencyOrdered` |
| 71 | `MenuBarMenuGate` の鍵と順番の表 2 組 | 1 つにする | 済み。`KeyedWork` |
| 72 | `PageLoader` の画像の表を空にする 2 か所・作業を止める 2 か所(片 033〜038) | 1 つの片付け | 済み。`removeCachedImages()`(`deinit` は actor の外から呼べない別の道) |
| 73 | ファイルの大きさと更新日の読み取り(`sourceFileAttributes`・`Fingerprint`・`BookSourceFacts.probe`)(片 033〜038) | `FileAccess.info` | そのまま。どれも窓口の `info` を呼ぶ。鍵に入れる欄が別 |
| 74 | 時間ごとに見に行く待ち(`PageLoader`・`ViewerViewModel`・`QooViewerApp`・`ContentView`・`BookWindowOpener` ほか)(片 033〜038) | `Task.poll` | 済み |
| 75 | デコードの空き待ち 3 つ(片 033〜038) | `ConcurrencySlots` | 済み |
| 76 | PDF の倍率・`PagePixelBuffer.downscaled`(片 033〜038) | `PDFPageGeometry.scale`・`ImageDecoder.pixelSize` | 済み |
| 77 | 上限つきのファイル読み(`readPageFile`・`ComicInfoResolver.parseFile`・`loadThroughFileSystem`)(片 033〜038) | `FileAccess.read(_:limit:)`・`FileSystem.read(range:)` | 済み。どれも窓口の読み |
| 78 | `MetadataRulesStore` の規則の差し替え・読み取り(片 033〜038) | 1 つの道 | 済み |
| 79 | 一度だけ答える箱(`QuickLookThumbnail.FirstResult`)、最後の部品の写し(`lastComponent`)(片 033〜038) | `SingleResume`・`lastPathComponent` | 済み |
| 80 | 「次に 1 回だけ」の間引き(`WindowsMenuGrouper`・`MenuBarMenuGate`・`HomeMenuDirectoryStore`・`SmartLibraryViewState`・`FileBrowserTreeWatch` ほか)(片 033〜038) | `CoalescedWork` | 済み |
| 81 | `JSONEncoder` の作り方、XPC の client 2 つ、`TemporaryCopyRegistry.key`、`FinderReveal`(片 033〜038) | なし | そのまま。書式・つなぐ相手・鍵の中身が別で、共通の処理は無い |
| 82 | 空いている名前探し(`BulkRename`・`FinderAliasName`・`CollectionStore.uniqueName`)(片 039〜046) | `FileNameValidation.firstAvailable` | 済み |
| 83 | Finder の言葉の読み取り 2 つ、値の無い日付の比べ方、形式と拡張子の対応、「何日以内」(片 039〜046) | `finderLocalization` ほか 1 つずつ | 済み |
| 84 | 範囲に収める計算(約 40 か所)(片 039〜046) | `ClosedRange.clamping` | 済み |
| 85 | `legacyAnchor` 4 つ、ディスクキャッシュの設定 2 組、書き出し形式別の設定(片 039〜046) | なし | そのまま。モデルごとの欄の対応表で、処理が無い |
| 86 | 枠の色の決め方 2 つ、`PageLayoutState` の題名(片 039〜046) | `PageBorderColorOption.color(custom:)`・`title(locale:)` | 済み |
| 87 | 本の中の移動の履歴(片 047〜058) | `NavigationHistory` | 済み |
| 88 | 待つ間に移った本を自分で追う所(書き出し・表紙・コレクションへの追加・保存データの読み込み)(片 047〜058) | `BookIDFollower` | 済み |
| 89 | `BookRecordRelocator.knownBookIDs` と `KnownBooks`、`collectWithoutFeatures`(片 047〜058) | `KnownBooks` | 済み。`knownBookIDs` は起動の付け替えで、残る欄だけを読む |
| 90 | 表紙の名前読みの順番待ち(片 047〜058) | `ConcurrencySlots` | 済み |
| 91 | 取り消しの山 `DataUndoStack`・`FileCommandStack` と、まとめた取り消し 2 つ(片 047〜058) | `UndoHistory`・`FileUndoResult.of` | 済み |
| 92 | `FileBrowserState` の自前の選択(片 047〜058) | `GridSelection` | 済み |
| 93 | コレクションの削除と、消す前の控え(片 047〜058) | `performDeletion`・`PresentBooks` | 済み |
| 94 | コレクションを作る入口 3 つ、`BookExistenceProbe.isNonBookFolder`、並びの前後へ移る処理(片 047〜058) | `CollectionBookAdding.create`・`ShelfFolderResolver` | 済み(残る差は行き先と断る理由) |
| 95 | 名前の一括変更・元へ戻す・部分的な失敗の組み立て(片 059〜070) | `FileCommandResult.of`・`FileUndoResult.of`・`notProcessedReason` | 済み |
| 96 | `LaunchCoordinator` の開き方と掃除、走っている作業の始めと終わり(片 059〜070) | `openAppState(showing:as:where:)`・`RunningWorkRegistry.Work` | 済み |
| 97 | 最後の本・外の表紙・フォルダの設定のブックマークの解き方(片 059〜070) | `ItemStatus.usableURL(ofBookmark:access:)` | 済み |
| 98 | 履歴の並べ替え 3 か所、`SecretFolderStore` のバイト比較(片 059〜070) | `newestFirst`・`PlaceKey` | 済み |
| 99 | 除外ページのキー 4 か所、ページごとの状態、ページ順の固定(片 059〜070) | `LayoutStore.excludedPageKeys`・`pageStates`・`pinPageOrderIfNeeded` | 済み |
| 100 | 実在の判定(`AppStores.probeExistence`・`LibraryCleanupViewModel`)(片 059〜070) | `BookExistenceProbe.evaluateAtRecordedPaths` | 済み |
| 101 | 題名の決め方、`bookKeptWhileEditing`、`setPageLayout` 2 つ(片 059〜070) | なし | そのまま。題名はビューアが開いている本の値・一覧が保存した行を見る。ほかは持つ状態が別で、書く所は `LayoutStore` に 1 つ |
| 102 | `DebugControlPort` の窓探し・メニューの書き出し(片 071〜076) | `window(_:)`・`DebugStateDump.menuTree` | 済み |
| 103 | 左右のページの対応 4 か所、ページの右クリックの項目(片 071〜076) | `ViewerAction`・`PageMenuItems.swift` | 済み |
| 104 | 百分率の文、弱い参照の箱 2 つ、文字の形(片 071〜076) | `percentText`・`WeakWindowBox`・`secondaryNote` | 済み |
| 105 | `AuxiliaryWindowPresence` と `WindowCloseWatch`、あいまいな窓の決め方 2 つ(片 071〜076) | なし | そのまま。窓が残る種類・残らない種類で、受ける知らせと後始末が別 |
| 106 | 格子の矢印キー、キー番号から方向、列の数え方(片 077〜088) | `GridKeyboardNavigation`・`FixedGridColumns` | 済み |
| 107 | 文字の幅の測り方、中央で省略する文字(18 ファイル)(片 077〜088) | `TextWidth.swift`・`TruncatedText` | 済み |
| 108 | 検索欄、閉じるだけの行、枠の強調、書き出し先のパネル(片 077〜088) | `SearchFieldContent`・`SheetCloseButton`・`TargetBorder`・`beginChoosing`・`ExportDestinationPanel` | 済み |
| 109 | 一覧の選択の反映・ダブルクリックした行・列のメニュー(片 077〜088) | `setSelectedRows`・`doubleClickedRow`・`columnMenuNodes` | 済み |
| 110 | コピー・カット・ペーストと Quick Look の override、右クリックの各操作(片 077〜088) | `FileBrowserActions`・`FileBrowserQuickLook` | そのまま。AppKit が型ごとに求める入口だけが残り、中身は共通 |
| 111 | 併合で残る項目の数え方(片 089〜094) | `FileItems.mergeStep` | 済み |
| 112 | 一覧ウインドウの結果の行・消すボタン・パスの列・一致なし・書き出しと読み込みの器(片 089〜094) | `ResultLabel`・`DeleteSelectedButton`・`BookPathCell`・`ListWindowNoMatches`・`SavedDataTransferForm` | 済み |
| 113 | 取り出せないときの知らせ 2 つ、Return の判定(片 089〜094) | `showProblem`・`isReturnKey` | 済み |
| 114 | `GroupCellView` と `FileBrowserCellView`、`FormatBadgeView`、`indicator` と `ExportIndicatorIcon`(片 089〜094) | なし | そのまま。見出しの行・項目の行、形式の名前・有無の印で、描くものが別 |
| 115 | `MetadataEditorView` の件数・すべて選択・保存先のフォルダ(片 095〜104) | `ListWindowSelectedCount`・`SelectAllToggle`・`nearestExistingFolder` | 済み |
| 116 | `MetadataWorkspace` の取り消しの山、規則の選び直し、語の並び(片 095〜104) | `UndoHistory`・`RuleChanges.choose`・`ChipList` | 済み |
| 117 | マウスを追う領域、すりガラスの包み 2 つ、パネルの部品を隠す切り替え 3 つ(片 095〜104) | `NSView.trackMouse`・`VisualEffectView`・`hideBinding` | 済み |
| 118 | 上へ・下へのボタン(`PriorityMoveButtons`・`MetadataLineMoveButtons`)(片 095〜104) | `IconOnlyButton` | `PriorityMoveButtons` はアイコンだけのボタンを自分で書いていた → 136 で済み。`MetadataLineMoveButtons` はショートカットの付いた組で別 |
| 119 | 設定のフォルダの行・選ぶ行、アイコンだけのボタン(設定と検索欄)(片 105〜111) | `SettingsFolderRow`・`SettingsPickerRow`・`IconOnlyButton` | 設定と検索欄は済み。設定の外に残っていた → 136 で済み |
| 120 | 戻る・進む・上への組、一覧をその行まで動かす計算(片 105〜111) | `PanelNavigationButtons`・`offsetToReveal` | 済み |
| 121 | フィルムストリップとページ一覧の比率、パスの行、ホイール(片 105〜111) | `MangaBook.location(ofPageAt:)`・`folderPathLine`・`homeGridWheelScroll` | 済み |
| 122 | `ResourceMonitorView` の行、`IdleTimer`、ホイールの間引き 3 つ(片 105〜111) | なし | そのまま。測るもの・送る単位が別で、共通の処理は無い |
| 123 | `ViewerView` の重ねた帯と据え置きの帯、向きの決め方(片 112〜120) | `panelBand`・`isRightToLeft` | 済み |
| 124 | 表紙の切り出し位置、レイアウトの変更で描き直す 3 か所(片 112〜120) | `coverCropAnchor(forBookID:)`・`LayoutChangeRedraw` | 済み |
| 125 | 本の場所を確かめて開く入口(コレクション・スマートライブラリ・サイドパネル)(片 112〜120) | `BookOpening.locate` | 済み。残る関数は、画面ごとの「見つからない」の出し方だけを渡す |
| 126 | コレクションの右クリックメニュー、冊数のバッジ、空の画面の文 4 つ(片 112〜120) | `CollectionMenuItems`・`BookCountBadge`・`PaneMessage` | 済み |
| 127 | スクロール位置の戻し 3 つ、`HomeLastBookButton`、`CollectionMenuLibrary.libraries` 2 つ、`IdleTimer`(片 112〜120) | なし | そのまま。AppKit の帯・SwiftUI の格子・左の列で、位置の表し方が別 |
| 128 | スマートライブラリの一覧と格子の、選択・見出しメニュー・開く(片 121〜127) | `setSelectedRows`・`columnMenuNodes`・`GridKeyboardNavigation` | 済み |
| 129 | `WindowSheet` のシートの見張り 3 か所、選んだ URL の取り出し 2 か所(片 121〜127) | `handler(for:from:_:)`・`chosenURLs(of:)` | 済み。ただし閉じる知らせの購読だけ `addObserver` を直に書いていた → 135 で済み |
| 130 | 枠の色の変換、`standardizedFileURL` の重ねがけ 5 か所、`FileSystemChange.path(of:)`(片 121〜127) | `RGBColorValue`・`PlaceKey` | 済み |
| 131 | 値の札 3 種、`SmartFacetSearchField`、`handleKey` 2 つ(片 121〜127) | なし | そのまま。札は消せる・絞り込む・タグの色を持つで中身が別。中の「外す」ボタンは直す(136) |
| 132 | 窓口の中の `st_mode & S_IFMT` の比較(`PendingItem` 4・`FileCopyEngine` 3・`Listing` 1)と、zip の読み手の `S_IFMT` の switch | `FileAccess.kind(of:)` | 済み。`FileAccess.kind(of:)` |
| 133 | `TemporaryFileStore` の `contentsOfDirectory`・`enumerator`・`resourceValues` と、`DiskFootprint` の `URLResourceValues` 版 | `FileAccess.list`・`forEachItem`・`DiskFootprint.bytes(_ info:)` | 済み。窓口の `list`・`forEachItem` と `DiskFootprint.bytes(_ info:)`。`URLResourceValues` 版は消した |
| 134 | `MoveVerification` の `lstat` から姿を作る口 2 つ | `FileAccess.info` と `stamp(_ info:)` | 済み。`info` と `stamp(_ info:)`(要る項目は `stampFields`。`ZipCompressor` も使う) |
| 135 | `WindowSheet` の `addObserver(forName:)` | `NotificationCenter.onMain` | 済み。`onMain`(メインで出た知らせはその場で呼ばれることを確かめた) |
| 136 | アイコンだけのボタンと説明(`BookmarkListView`・`BindingRow`・`PresetEditorView`・`RulesEditorView`・`NameCheckView`・`SmartShelfEditorSheet`・`SmartLibraryPane`・`AutoRenameSettingsWindow`・`FileBrowserOperationViews`・タグの札) | `IconOnlyButton` | 済み。初めは絵の枠や状態の色を理由に残したが、照合で同じ形がまだあったので(137)、絵に掛けるものを `icon` で渡せるようにして全部寄せた |
| 137 | 136 の残り: 自動リネームの設定の「+」「−」、値のピン、並べ替えの警告の ×、コレクショングループの歯車、メタデータの鍵と欄のボタン、コレクションから戻る、束から戻る、リソースの記録、設定の ⓘ、`PanelIconButton`・`PanelModeIconButton`・`PanelViewModeButton` の中身 | `IconOnlyButton` | 済み。絵だけの `Button` は、部品の中と、絵ではない 2 つ(色の見本のマス・設定のページへ進む行)だけになった(アプリ全体を機械で数えた)。メニュー(`Menu`)とツールバーの `Button(_:systemImage:)` は名前を自分で持つので別のもの |
| 138 | 知らせの購読をセレクタ形式で書く所(`FileBrowserOutlinedIconButton`・`WindowActivationClickShieldView` の 4 件) | `NotificationCenter.onMain` | 済み。`addObserver` は `onMain` の中だけになった |
