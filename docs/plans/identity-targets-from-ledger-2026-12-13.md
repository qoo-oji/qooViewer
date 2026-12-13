# 同定・追従の入れ替え対象(資源アクセス台帳から引いた生の一覧、2026-12-13)

材料: CI 実行 49065044122 の resource-ledger(コミット 9919334c)。引き方: 台帳の occ.tsv から同定の素材(URL ブックマーク・st_ino/st_dev・ボリュームの同定・リンクの解決と綴りの正規化・ゴミ箱・許可のスコープ)を参照する関数、calls.tsv からアプリの比べ方の関数を呼ぶ関数、tables/path-decls.tsv の区分「ボリュームの同定」「パスを含む鍵」。

```
# 素材を直に使う関数: 162(ファイル 76)
# 素材ごとの関数の数: {'リンク・綴り': 70, 'ボリュームの同定': 8, 'inode・デバイス': 5, '許可のスコープ': 58, 'ゴミ箱': 2, 'ブックマーク': 22}

B-fileops	qooViewer/Services/DirectoryBrowser.swift
	DirectoryBrowser.mountedVolumeURLs()	:294	ボリュームの同定
	DirectoryBrowser.isVolumeRoot(_:)	:308	リンク・綴り

B-fileops	qooViewer/Services/FileOperations/FileOperationPreflight.swift
	ProgressTracker.willBeCloned(items:destination:)	:139	ボリュームの同定
	ProgressTracker.walk(_:)	:171	リンク・綴り
	FileOperationPreflight.maxPathBytes(at:)	:205	ボリュームの同定
	FileOperationPreflight.nameBytesAtDestination(_:)	:255	リンク・綴り
	FileOperationPreflight.checkNotInsideSource(_:destination:)	:285	リンク・綴り
	MoveVerification.looksIdentical(source:destination:)	:347	リンク・綴り
	Stamp.init(_:)	:405	inode・デバイス

B-fileops	qooViewer/Services/FileOperations/FileOperationService.swift
	FileOperationService.makeAlias(of:localization:)	:133	ブックマーク
	FileOperationService.isOnSameVolume(_:_:mounts:)	:200	リンク・綴り
	FileOperationService.withLocksLifted(from:to:allowed:_:)	:220	リンク・綴り
	FileOperationService.preflight(items:destination:sink:isMove:allowsCloning:)	:639	リンク・綴り
	FileOperationService.checkConflict(_:_:decision:isMove:placed:protectedPaths:environment:)	:804	リンク・綴り
	FileOperationService.isMergeableFolder(_:)	:983	リンク・綴り
	FileOperationService.byteCount(of:)	:1094	リンク・綴り
	FileOperationService.comparisonForms(of:resolvedParents:)	:1610	リンク・綴り
	FileOperationService.containsMountPoint(_:mounts:)	:1652	リンク・綴り
	FileOperationService.refersToSameEntry(_:_:)	:1691	inode・デバイス

B-fileops	qooViewer/Services/FileOperations/FileOperationTypes.swift
	FileIdentity.of(_:)	:176	inode・デバイス

B-fileops	qooViewer/Services/FileOperations/TrashAvailability.swift
	TrashAvailability.hasTrash(for:mounts:)	:31	ゴミ箱
	FileOperationEnvironment.live	:76	ゴミ箱

B-fileops	qooViewer/Services/FileOperations/ZipCompressor.swift
	ZipCompressor.add(_:to:tracker:)	:274	リンク・綴り

B-fileops	qooViewer/Services/StorageUsageScanner.swift
	StorageUsageScanner.scan(_:)	:231	リンク・綴り
	StorageUsageScanner.splitTemporary(in:)	:293	リンク・綴り
	StorageUsageScanner.comparablePath(_:)	:309	リンク・綴り
	StorageUsageScanner.sizeKeys	:325	リンク・綴り
	StorageUsageScanner.directorySize(at:)	:341	リンク・綴り

B-identity	qooViewer/Services/BookLocationResolver.swift
	BookLocationResolver.mountedVolumeUUIDs()	:74	ボリュームの同定
	BookLocationResolver.resolve(_:mountedVolumeUUIDs:)	:97	許可のスコープ
	BookLocationResolver.saysNoSuchFile(_:scopedError:)	:156	ブックマーク
	BookLocationResolver.isVolumeAvailable(_:mountedVolumeUUIDs:)	:182	リンク・綴り

B-identity	qooViewer/Services/BookRelocation.swift
	BookRelocationPlan.make(knownBookIDs:change:mounts:)	:93	ブックマーク

B-identity	qooViewer/Services/BookSourceFacts.swift
	BookSourceFacts.makeBookmark(for:)	:68	ブックマーク
	BookRowAnchors.probe(_:)	:80	許可のスコープ

B-identity	qooViewer/Services/BookmarkResolution.swift
	BookmarkResolution.options(for:)	:32	ブックマーク
	BookmarkResolution.resolveOrThrow(_:purpose:)	:47	ブックマーク

B-identity	qooViewer/Services/FileNodeIdentifier.swift
	FileNodeIdentifier.current(for:)	:71	ボリュームの同定

B-identity	qooViewer/Services/FileOperations/MountTable.swift
	MountTable.current()	:43	ボリュームの同定
	MountTable.entry(containing:)	:81	リンク・綴り
	MountTable.isOnAnUnmountedVolume(_:)	:120	リンク・綴り
	MountTable.volumeIdentifier(_:)	:135	ボリュームの同定

B-identity	qooViewer/Services/LastBookPresence.swift
	LastBookPresence.probe(_:mounts:)	:41	許可のスコープ

B-identity	qooViewer/Services/SecurityScopedHandoff.swift
	SecurityScopedHandoff.begin(_:releaseAfter:)	:67	許可のスコープ

B-identity	qooViewer/Services/StoredBookLocator.swift
	StoredBookLocator.existsWithinScope(_:)	:66	許可のスコープ

B-identity	qooViewer/ViewModels/BookSavedDataEraser.swift
	BookExistenceProbe.evaluate()	:55	許可のスコープ
	BookExistenceProbe.locateAtRecordedPath()	:86	許可のスコープ
	BookExistenceProbe.movedDestination()	:111	許可のスコープ
	BookExistenceProbe.isNonBookFolderAtRecordedPath()	:128	許可のスコープ
	BookExistenceProbe.isSamePlace(recorded:resolved:)	:193	リンク・綴り
	BookExistenceProbe.comparablePath(_:)	:199	リンク・綴り

B-identity	qooViewer/ViewModels/FolderAccessStore.swift
	FolderAccessStore.close(paths:)	:182	許可のスコープ
	FolderAccessStore.deinit	:191	許可のスコープ
	FolderAccessStore.add(url:)	:209	ブックマーク
	FolderAccessStore.recordedPath(of:)	:268	ブックマーク
	FolderAccessStore.normalizedComponents(_:)	:337	リンク・綴り
	FolderAccessStore.reloadInBackground()	:374	許可のスコープ
	FolderAccessStore.adoptResolvedFolder(_:from:entry:announcesGain:)	:457	許可のスコープ

B-identity	qooViewer/ViewModels/FolderSettingBookmarks.swift
	FolderSettingBookmarks.sync(paths:)	:36	ブックマーク

B-identity	qooViewer/ViewModels/KnownBooks.swift
	KnownBooks.matchKey(_:)	:70	リンク・綴り

B-netread	qooViewer/Services/StagedFileSource.swift
	StagedFileSource.hasFreeSpaceForFill(_:)	:502	ボリュームの同定
	StagedFileRegistry.key(for:)	:551	inode・デバイス

F-app	qooViewer/Services/LastUsedFolderMemory.swift
	LastUsedFolderMemory.remember(_:panelDirectory:)	:66	ブックマーク

F-app	qooViewer/ViewModels/AppState.swift
	AppState.deinit	:1116	許可のスコープ
	AppState.open(request:reusesExistingWindow:initialEdge:startsSlideshow:isInitialRequest:step:intent:)	:1420	許可のスコープ
	AppState.closeBook()	:2342	許可のスコープ
	AppState.reloadSiblingBooks()	:2371	リンク・綴り
	AppState.restoreState(_:)	:2639	許可のスコープ
	AppState.adoptCandidateScope(_:replacing:token:)	:2654	許可のスコープ
	AppState.releaseScopes(of:)	:2665	許可のスコープ

F-app	qooViewer/Views/ContentView.swift
	ContentView.resolveLastActiveBookURLIfUnchanged(bookmarkData:)	:1546	許可のスコープ

F-autorename	qooViewer/Models/AutoRename.swift
	AutoRename.canonicalPath(of:)	:236	リンク・綴り

F-autorename	qooViewer/Services/AutoRename/AutoRenameService.swift
	AutoRenameService.volumeAndBookmark(for:)	:404	ブックマーク
	AutoRenameService.refreshMoveSuggestions(generation:)	:614	ブックマーク

F-backup	qooViewer/Services/LibraryImportExportService.swift
	LibraryImportExportService.locate(_:identifies:)	:254	許可のスコープ
	LibraryImportExportService.loadBook(bookID:fileNodeIdentifier:bookmarkStore:layoutStore:cachesPageList:makesBookmark:)	:354	許可のスコープ
	LibraryImportExportService.exportLayouts(layoutStore:)	:488	許可のスコープ
	LibraryImportExportService.exportCollections(collectionStore:)	:578	許可のスコープ
	LibraryImportExportService.makePendingItems(for:)	:1055	許可のスコープ

F-bookdata	qooViewer/ViewModels/BookLayoutEditorViewModel.swift
	BookLayoutEditorViewModel.deinit	:222	許可のスコープ
	BookLayoutEditorViewModel.load()	:288	許可のスコープ

F-bookdata	qooViewer/ViewModels/LayoutStore.swift
	LayoutStore.externalCoverBookmarkData(for:)	:743	ブックマーク
	LayoutStore.setShelfCoverImage(forBookID:anchors:fileURL:)	:831	許可のスコープ

F-bookdata	qooViewer/Views/BookmarkListView.swift
	BookmarkDetailPane.addBookmark(atPageIndex:pageKey:)	:2278	許可のスコープ

F-bookdata	qooViewer/Views/BulkRenameBookmarksSheet.swift
	BulkRenameBookmarksSheet.applyRenaming(bookID:bookmarks:)	:461	許可のスコープ

F-browser	qooViewer/Models/FileBrowserTreeWatchPlan.swift
	FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes(_:mountTable:)	:95	リンク・綴り

F-browser	qooViewer/Models/FileDropPlan.swift
	FileDropPlan.path(of:)	:72	リンク・綴り

F-browser	qooViewer/Models/FileNameValidation.swift
	FileNameValidation.validatedExactly(_:)	:50	リンク・綴り
	FileNameValidation.foldedForComparison(_:)	:113	リンク・綴り

F-browser	qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift
	FileBrowserLinkResolver.backgroundOutcome(of:currentFolder:mountTable:protectedPrefixes:categoryPrefixes:)	:90	ブックマーク
	FileBrowserLinkResolver.openingTarget(of:)	:141	ブックマーク
	FileBrowserLinkResolver.info(of:)	:153	リンク・綴り
	FileBrowserLinkResolver.target(of:bookmarkOptions:mayRead:)	:168	ブックマーク・リンク・綴り
	FileBrowserLinkResolver.targetOnce(of:bookmarkOptions:mayRead:)	:183	ブックマーク・リンク・綴り
	FileBrowserLinkResolver.walk(_:mayRead:maxHops:)	:230	リンク・綴り

F-browser	qooViewer/Services/FileBrowser/FileBrowserListing.swift
	FileBrowserListing.resourceKeys	:124	リンク・綴り
	FileBrowserListing.makeEntry(_:touchesFileSystem:kindCache:)	:217	リンク・綴り
	FileBrowserListing.volumeEntries(mountTable:)	:265	リンク・綴り

F-browser	qooViewer/Services/FileBrowser/OpenWithApplications.swift
	OpenWithApplications.arrange(_:default:excludingBundleIdentifier:)	:182	リンク・綴り

F-browser	qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift
	FileBrowserThumbnailKey.of(_:mountTable:)	:29	inode・デバイス

F-browser	qooViewer/Services/FileBrowserThumbnails/VideoDimensionReader.swift
	VideoDimensionReader.displaySize(natural:transform:description:)	:84	リンク・綴り

F-browser	qooViewer/Services/FinderReveal.swift
	FinderReveal.reveal(_:isDirectory:)	:46	許可のスコープ

F-browser	qooViewer/ViewModels/FavoriteLocationStore.swift
	FavoriteLocationStore.path(for:)	:104	リンク・綴り

F-browser	qooViewer/ViewModels/FileBrowserOperations.swift
	FileBrowserOperations.paths(of:)	:1050	リンク・綴り

F-browser	qooViewer/ViewModels/FileBrowserReveal.swift
	FileBrowserReveal.isDirectory(at:)	:55	許可のスコープ

F-browser	qooViewer/ViewModels/FileBrowserState.swift
	FileBrowserState.isCut(_:)	:1350	リンク・綴り
	FileBrowserState.watchedFolderSpellings(of:resolvingLinks:)	:1657	リンク・綴り

F-browser	qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift
	FileBrowserGoToFolderSheet.resolve(_:home:)	:276	リンク・綴り

F-browser	qooViewer/Views/FileBrowser/FileBrowserSecretFolderActions.swift
	FileBrowserActions.toggleSecretFolder(_:)	:33	リンク・綴り

F-browser	qooViewer/Views/FileBrowser/FileBrowserTreeView.swift
	Coordinator.update(from:)	:623	リンク・綴り
	Coordinator.reloadVolumes()	:974	リンク・綴り
	Coordinator.outlineView(_:viewFor:item:)	:1357	リンク・綴り
	Coordinator.isUnmounting(_:)	:1647	リンク・綴り
	Coordinator.volumeEntry(for:)	:1758	リンク・綴り

F-browser	qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift
	FileBrowserActions.canEject(_:)	:21	リンク・綴り
	FileBrowserActions.ejectVolume(_:)	:27	リンク・綴り

F-collections	qooViewer/Services/CollectionCoverExtractor.swift
	CollectionCoverExtractor.extract(itemID:)	:613	許可のスコープ

F-collections	qooViewer/Services/CollectionCoverSourceStore.swift
	CollectionCoverSourceStore.url(forFileName:)	:77	リンク・綴り

F-collections	qooViewer/Services/LibrarySearchQuery.swift
	LibrarySearchQuery.normalized(_:)	:35	リンク・綴り

F-collections	qooViewer/ViewModels/CollectionStore.swift
	CollectionStore.makePendingItem(for:)	:1028	ブックマーク・許可のスコープ
	CollectionStore.existingURL(fromBookmark:purpose:)	:1629	許可のスコープ
	CollectionStore.scheduleExistenceRefresh()	:1748	許可のスコープ

F-collections	qooViewer/ViewModels/CoverOverrideController.swift
	CoverOverrideController.deinit	:205	許可のスコープ
	CoverOverrideController.coverPreviewImage(forBookID:maxPixelSize:)	:349	許可のスコープ
	CoverOverrideController.loadBookForCoverPicker(bookID:)	:386	許可のスコープ
	CoverOverrideController.endCoverPicker(bookID:)	:406	許可のスコープ
	CoverOverrideController.loadBookForCoverName(bookID:)	:417	許可のスコープ

F-collections	qooViewer/ViewModels/ShelfCoverImportViewModel.swift
	ShelfCoverImportViewModel.load(zipAt:)	:155	許可のスコープ
	ShelfCoverImportViewModel.apply()	:263	許可のスコープ

F-collections	qooViewer/Views/Welcome/CollectionAutoFolderRow.swift
	CollectionAutoFolderRow.panelStartDirectory()	:210	リンク・綴り

F-debug	qooViewer/App/DebugControlPort.swift
	DebugControlPort.perform(_:arguments:)	:464	ブックマーク

F-export	qooViewer/Services/BookExportShared.swift
	(top).nfcNormalizedForExport(_:)	:55	リンク・綴り

F-export	qooViewer/ViewModels/BookExportViewModel.swift
	BookExportViewModel.resolveCoverOverride(settings:)	:703	許可のスコープ
	BookExportViewModel.totalSourceSize(of:)	:738	許可のスコープ
	BookExportViewModel.exportOne(row:destinationFolder:noticesApplied:)	:1060	許可のスコープ

F-export	qooViewer/Views/Export/ExportWindowContent.swift
	ExportWindowContent.startExport(to:isSecurityScoped:locale:)	:592	許可のスコープ

F-export	qooViewer/Views/Export/OpenBookExportSheet.swift
	OpenBookExportSheet.run(_:)	:248	許可のスコープ

F-history	qooViewer/ViewModels/LastActiveBookStore.swift
	LastActiveBookStore.record(url:defaults:)	:50	ブックマーク
	LastActiveBookStore.resolve(bookmarkData:)	:107	許可のスコープ

F-history	qooViewer/ViewModels/RecentFilesStore.swift
	RecentFilesStore.prepareRecord(url:)	:207	ブックマーク
	RecentFilesStore.respondsAsMissing(_:)	:331	許可のスコープ
	RecentFilesStore.fileExists(at:)	:467	許可のスコープ
	RecentFilesStore.revalidate(_:)	:746	許可のスコープ

F-home	qooViewer/Views/Welcome/CrossFeatureActions.swift
	HomeBookOpenWith.open(_:withApplicationAt:scoped:locale:)	:214	許可のスコープ

F-home	qooViewer/Views/Welcome/HomeBookTransfer.swift
	HomeBookPasteboard.copy(_:scopedURLs:fileBrowser:pasteboard:)	:37	許可のスコープ
	HomeBookDragSource.begin(books:scopedURLs:appState:)	:121	許可のスコープ
	HomeBookDragSource.draggingSession(_:endedAt:operation:)	:135	許可のスコープ

F-home	qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift
	HomeInspectorBookView.readCollectionItem(bookmark:recordedPath:)	:344	許可のスコープ

F-home	qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift
	HomeInspectorTagsModel.withAccess(_:_:)	:293	許可のスコープ

F-load	qooViewer/Services/SiblingFinder.swift
	SiblingFinder.identityPath(of:)	:131	リンク・綴り

F-metadata	qooViewer/ViewModels/BookMetadataStore.swift
	BookMetadataStore.makeBookmarkData(for:)	:646	ブックマーク

F-netserver	qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift
	VolumeUnmounting.unmountableMountPoints(of:mountTable:)	:19	リンク・綴り

F-secret	qooViewer/ViewModels/SecretFolderStore.swift
	SecretFolderStore.add(_:)	:124	リンク・綴り

F-secret	qooViewer/Views/SecretFolderSettingsView.swift
	SecretFolderSettingsView.addFolders()	:274	リンク・綴り

F-sidepanel	qooViewer/ViewModels/SidePanelBrowserState.swift
	SidePanelBrowserState.isSamePlace(_:_:)	:207	リンク・綴り

F-sidepanel	qooViewer/Views/SidePanelView.swift
	SidePanelView.secretFolderItem(for:)	:933	リンク・綴り

F-smart	qooViewer/Services/SmartLibraryScanner.swift
	SmartLibraryScanner.keys	:42	リンク・綴り
	SmartLibraryScanner.pathRespeller(root:)	:54	リンク・綴り
	SmartLibraryScanner.scan(root:skipping:mountTable:visited:seen:into:)	:141	リンク・綴り

F-smart	qooViewer/ViewModels/SmartLibraryStore.swift
	SmartLibraryStore.containsFolder(_:)	:177	リンク・綴り
	SmartLibraryStore.addFolder(_:)	:183	リンク・綴り

F-viewer	qooViewer/Views/ViewerView.swift
	ViewerView.cleanUpExportedBook(format:)	:1163	リンク・綴り

# 自前の前方一致の候補(hasPrefix と URL のパスを同じ関数で使い、素材は使わない): 22
	qooViewer/Models/FileBrowserPreferences.swift	FileBrowserImageFileOpening.target(for:action:mounts:isFolderAccessible:)
	qooViewer/Services/BookLoader.swift	BookLoader.structureCacheEntry(for:)
	qooViewer/Services/CollectionTileImageStore.swift	CollectionTileImageStore.invalidate(collectionIDs:)
	qooViewer/Services/CollectionTileImageStore.swift	CollectionTileImageStore.pruneOldSheets(in:collectionID:)
	qooViewer/Services/FileBrowser/DirectoryProbe.swift	DirectoryProbe.hasSubdirectory(at:includesHidden:protectedPrefixes:)
	qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift	FileBrowserLinkResolver.symbolicLinkTarget(_:linkAt:)
	qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift	BookThumbnailer.firstImageFile(inFolder:)
	qooViewer/Services/FileOperations/ArchiveExtractor.swift	ArchiveExtractor.makeDirectories(_:under:made:)
	qooViewer/Services/FileOperations/ArchiveExtractor.swift	ArchiveExtractor.place(_:archive:into:placement:)
	qooViewer/Services/FileOperations/FileOperationService.swift	FileOperationService.isSameItemOrInside(_:_:)
	qooViewer/Services/FileOperations/FileOperationService.swift	FileOperationService.removeTransferredSource(_:copiedTo:changeCheck:)
	qooViewer/Services/FileOperations/ReplaceBackupJournal.swift	ReplaceBackupJournal.removeHolderIfEmpty(_:)
	qooViewer/Services/FinderReveal.swift	PageFileAccess.isInTemporaryDirectory(_:)
	qooViewer/Services/QooMeta/MetadataRulesStore.swift	MetadataRulesStore.keepCopy(partly:)
	qooViewer/Services/TemporaryFileStore.swift	TemporaryFileStore.isStaleEntry(_:isDirectory:)
	qooViewer/ViewModels/BookExportViewModel.swift	BookExportViewModel.isTemporaryFileName(_:)
	qooViewer/ViewModels/BookSavedDataEraser.swift	BookExistenceProbe.isNonBookFolder(at:)
	qooViewer/ViewModels/FileBrowserOperations.swift	FileBrowserOperations.confirmedRenameName(for:typed:)
	qooViewer/ViewModels/FileBrowserState.swift	FileBrowserState.startupLocation()
	qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift	FileBrowserGoToFolderSheet.updateSuggestions()
	qooViewer/Views/SidePanelView.swift	BookContentsSectionView.withRevealTarget(for:_:)
	qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift	HomeInspectorFormat.abbreviated(_:)

# 宣言の区分「ボリュームの同定」: 36
	AutoRenameStore.relocate(targetIDs:to:volumeUUID:bookmark:)
	AutoRenameTarget.init(id:path:volumeUUID:bookmark:includesSubfolders:state:stateBeforeMissing:suppressesMoveSuggestion:confirmedSignature:)
	AutoRenameTarget.volumeUUID
	AutoRenameTargetProbe.Input.init(path:volumeUUID:isUnderFavorite:hasAccess:)
	AutoRenameTargetProbe.Input.volumeUUID
	BookCollection.autoFolderVolume
	BookLayoutSettings.volumeUUID
	BookLocationResolver.Probe.init(itemID:bookmark:recordedPath:volumeUUID:)
	BookLocationResolver.Probe.volumeUUID
	BookLocationResolver.isVolumeAvailable(_:mountedVolumeUUIDs:)
	BookLocationResolver.resolve(_:mountedVolumeUUIDs:)
	BookMetadata.volumeUUID
	Bookmark.Snapshot.init(id:bookID:pageIndex:pageKey:name:createdAt:updatedAt:bookmarkData:isEpubDerived:inodeNumber:volumeDeviceNumber:volumeUUID:)
	Bookmark.Snapshot.volumeUUID
	Bookmark.volumeUUID
	CollectionItem.volumeUUID
	CollectionItemOpenProbe.Material.volumeUUID
	CollectionStore.CollectionSnapshot.autoFolderVolume
	CollectionStore.SyncFolderProbe.init(path:recordedVolume:isAccessible:bookmark:)
	CollectionStore.SyncFolderProbe.recordedVolume
	CollectionStore.recordSyncFolderVolumes(_:)
	CollectionStore.syncFolderStatus(_:mounts:mountedVolumeUUIDs:)
	ExportedBookLayoutEntry.init(bookID:inodeNumber:volumeDeviceNumber:volumeUUID:layout:)
	ExportedBookLayoutEntry.volumeUUID
	ExportedBookMetadataEntry.init(bookID:inodeNumber:volumeDeviceNumber:volumeUUID:author:title:series:seriesIndex:authors:genre:event:source:info:volumeSort:fieldsVersion:locked:edits:ruleSet:importedSourceMetadata:moreValues:)
	ExportedBookMetadataEntry.volumeUUID
	ExportedBookReadingState.init(bookID:inodeNumber:volumeDeviceNumber:volumeUUID:lastPageIndex:lastPageKey:displayMode:readingDirection:scalingMode:updatedAt:recordedPageCount:recordedSourceModificationDate:recordedSourceFileSize:isAtLastPage:)
	ExportedBookReadingState.volumeUUID
	ExportedBookmarkEntry.init(bookID:inodeNumber:volumeDeviceNumber:volumeUUID:bookmarks:)
	ExportedBookmarkEntry.volumeUUID
	ExportedCollectionBook.init(bookID:inodeNumber:volumeDeviceNumber:volumeUUID:title:addedAt:)
	ExportedCollectionBook.volumeUUID
	FileBrowserThumbnailKey.init(volume:inode:modified:size:variant:)
	FileBrowserThumbnailKey.volume
	FileNodeIdentifier.init(inodeNumber:volumeDeviceNumber:volumeUUID:)
	FileNodeIdentifier.volumeUUID

# 宣言の区分「パスを含む鍵」: 46
	FileBrowserCoverArea.loadKey
	FileBrowserEntry.identityKey
	FileBrowserListSystemIcons.waiting
	FileBrowserPathBar.Coordinator.appliedKey
	FileBrowserThumbnailProvider.Job.baseKey
	FileBrowserThumbnailProvider.Job.init(baseKey:memoryKey:source:pixelSize:isRemote:)
	FileBrowserThumbnailProvider.Job.init(baseKey:memoryKey:source:pixelSize:isRemote:)
	FileBrowserThumbnailProvider.Job.memoryKey
	FileBrowserThumbnailProvider.cancelAliasWaiter(_:of:)
	FileBrowserThumbnailProvider.cancelWaiter(_:of:)
	FileBrowserThumbnailProvider.pendingAliasResolutionKeys
	FileBrowserThumbnailProvider.pixels(baseKey:source:itemURL:pixelSize:savesToDisk:knownKey:currentFolder:)
	FileBrowserThumbnailProvider.videoThumbnailJPEG(of:loader:)
	HomeInspectorItemPreview.loadKey
	HomeInspectorSubject.smart(selection:items:)
	MetadataEditorSheet.id
	PDFContainer.cacheKey
	PageLayoutOverride.compositeKey
	PageLoader.DecodeWaiter.init(key:continuation:)
	PageLoader.DecodeWaiter.key
	PageLoader.PrefetchEntry.inFlightKey
	PageLoader.PrefetchEntry.init(task:inFlightKey:token:)
	PageLoader.acquireDecodeSlot(isPrefetch:waiterKey:)
	PageLoader.awaitRemote(_:key:)
	PageLoader.decodedPixels(for:maxPixelSize:isPrefetch:waiterKey:asksAsDisplay:rotation:)
	PageLoader.promoteDecodeWaiter(forKey:)
	PageLoader.touchInMemoryPDF(_:)
	PagePixelCache.State.remove(_:)
	PagePixelCache.State.touch(_:)
	PagePixelCache.object(forKey:)
	PagePixelCache.peek(forKey:)
	PagePixelCache.store(_:forKey:)
	RemoteWaitBook.enter(key:token:)
	RemoteWaitBook.leave(key:token:)
	SidePanelContextMenuHighlight.highlightedRowID
	SidePanelContextMenuHighlight.hoveredRowID
	SmartGridItem.id
	SmartLibraryContent.reveal(_:placement:)
	SmartLibraryListView.Node.id
	SmartLibraryViewState.RevealRequest.id
	SmartLibraryViewState.RevealRequest.init(id:serial:restoringY:)
	SmartLibraryViewState.click(_:_:)
	SmartLibraryViewState.searchHaystacks
	SmartLibraryViewState.setSelection(_:cursor:)
	ThumbnailDiskCache.BookKey.fingerprint
	View.contextMenuHover(id:in:)

# アプリの比べ方の関数を呼ぶ関数(calls.tsv)
AutoRename.canonicalPath(_:)	<-	AutoRename.canonicalPath(of:)
AutoRename.canonicalPath(_:)	<-	AutoRenamePlan.ruleIndices(forFolder:)
AutoRename.canonicalPath(_:)	<-	AutoRenamePlan.shouldDescend(into:)
AutoRename.canonicalPath(_:)	<-	AutoRenameScanner.examine(folder:recursive:plan:inUsePaths:takesSnapshots:isRegistered:isProtected:)
AutoRename.canonicalPath(_:)	<-	AutoRenameService.handle(_:)
AutoRename.canonicalPath(_:)	<-	AutoRenameService.isUnderFavorite(_:)
AutoRename.canonicalPath(_:)	<-	AutoRenameService.refreshMoveSuggestions(generation:)
AutoRename.canonicalPath(_:)	<-	AutoRenameService.restore(entryIDs:)
AutoRename.canonicalPath(_:)	<-	AutoRenameService.runPendingWork(generation:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.exclude(path:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.relocate(targetIDs:to:volumeUUID:bookmark:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.relocateExcludedPaths(using:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.relocateTargets(using:mounts:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.removeTarget(path:fromRule:)
AutoRename.canonicalPath(_:)	<-	AutoRenameStore.ruleContains(path:ruleID:)
AutoRename.canonicalPath(_:)	<-	AutoRenameTarget.covers(folder:)
AutoRename.canonicalPath(_:)	<-	AutoRenameTarget.init(id:path:volumeUUID:bookmark:includesSubfolders:state:stateBeforeMissing:suppressesMoveSuggestion:confirmedSignature:)
AutoRename.canonicalPath(of:)	<-	AutoRenameRuleEditor.chooseFolder()
AutoRename.canonicalPath(of:)	<-	AutoRenameService.addTarget(folder:toRule:)
AutoRename.canonicalPath(of:)	<-	AutoRenameService.eligibility(ofFolder:)
AutoRename.canonicalPath(of:)	<-	FileBrowserActions.autoRenameMenuNodes(for:locale:)
AutoRename.canonicalPath(of:)	<-	FileBrowserActions.toggleAutoRename(folder:ruleID:)
BookExistenceProbe.comparablePath(_:)	<-	BookExistenceProbe.isSamePlace(recorded:resolved:)
BookExistenceProbe.comparablePath(_:)	<-	CollectionStore.reportBooksFoundAtNewPaths(_:recordedPaths:)
BookExistenceProbe.comparablePath(_:)	<-	DirectChildMatcher.key(_:)
BookExistenceProbe.comparablePath(_:)	<-	FolderSettingBookmarks.movedFolders()
BookExistenceProbe.comparablePath(_:)	<-	SecretFolderStore.comparable(_:)
BookExistenceProbe.isSamePlace(recorded:resolved:)	<-	BookExistenceProbe.isNonBookFolderAtRecordedPath()
BookExistenceProbe.isSamePlace(recorded:resolved:)	<-	BookExistenceProbe.locateAtRecordedPath()
BookExistenceProbe.isSamePlace(recorded:resolved:)	<-	BookExistenceProbe.movedDestination()
FileBrowserState.pathOutsideDataVolume(_:)	<-	AutoRename.canonicalPath(_:)
FileBrowserState.pathOutsideDataVolume(_:)	<-	Coordinator.handleExternalChange(_:)
FileBrowserState.pathOutsideDataVolume(_:)	<-	DirectoryProbe.comparablePath(_:)
FileBrowserState.pathOutsideDataVolume(_:)	<-	FileBrowserState.changedPaths(_:touchFolderSpelledAs:)
FileBrowserState.pathOutsideDataVolume(_:)	<-	FileBrowserState.eventsRequireReload(_:ofFolderSpelledAs:)
FileBrowserState.pathOutsideDataVolume(_:)	<-	FileOperationService.spelledOutsideDataVolume(_:)
FileOperationService.comparisonKey(_:)	<-	AutoRenameScanner.decideItems(in:plan:inUseKeys:takesSnapshots:isRegistered:isProtected:result:)
FileOperationService.comparisonKey(_:)	<-	AutoRenameScanner.examine(folder:recursive:plan:inUsePaths:takesSnapshots:isRegistered:isProtected:)
FileOperationService.comparisonKey(_:)	<-	ComparisonForm.init(_:)
FileOperationService.comparisonKey(_:)	<-	FileBrowserOperations.openBookConflict(among:openBookPaths:)
FileOperationService.comparisonKey(_:)	<-	FileOperationService.isProtectedLocation(path:)
FileOperationService.comparisonKey(_:)	<-	FileOperationService.isSameEntry(_:_:)
FileOperationService.comparisonKey(_:)	<-	FileOperationService.isSameItemOrInside(_:_:)
FileOperationService.comparisonKey(_:)	<-	FileOperationService.overlaps(_:anyOf:)
FileOperationService.comparisonKey(_:)	<-	FileOperationService.protectedLocationKeys
FileOperationService.isSameItemOrInside(_:_:)	<-	FileOperationService.checkConflict(_:_:decision:isMove:placed:protectedPaths:environment:)
FileOperationService.isSameItemOrInside(_:_:)	<-	FileOperationService.replacedItemOverlaps(_:anyOf:)
FileOperationService.spelledOutsideDataVolume(_:)	<-	ComparisonForm.init(_:)
FileOperationService.spelledOutsideDataVolume(_:)	<-	FileOperationService.comparisonKey(_:)
FileOperationService.spelledOutsideDataVolume(_:)	<-	FileOperationService.isSameEntry(_:_:)
FileOperationService.spelledOutsideDataVolume(_:)	<-	FileOperationService.isSameItemOrInside(_:_:)
FolderAccessStore.isAncestor(_:of:)	<-	FolderAccessStore.add(url:)
FolderAccessStore.isAncestor(_:of:)	<-	FolderAccessStore.waitForPendingResolutions(covering:)
FolderAccessStore.isPathCovered(_:)	<-	
FolderAccessStore.isPathCovered(_:)	<-	AppState.ensureAccess(toFolder:message:)
FolderAccessStore.isPathCovered(_:)	<-	AppStores.init(dependencies:)
FolderAccessStore.isPathCovered(_:)	<-	BookExistenceProbe.make(bookID:metadataStore:layoutStore:bookmarkStore:collectionStore:folderAccess:)
FolderAccessStore.isPathCovered(_:)	<-	CollectionAutoFolderScanner.recheckPendingFiles()
FolderAccessStore.isPathCovered(_:)	<-	CollectionAutoFolderScanner.scheduleScan()
FolderAccessStore.isPathCovered(_:)	<-	FileBrowserActions.imageFileTarget(for:)
FolderAccessStore.isPathCovered(_:)	<-	FolderAccessStore.add(url:)
FolderAccessStore.isPathCovered(_:)	<-	SmartLibrarySidebar.getter:foldersSection
FolderAccessStore.isPathCovered(_:)	<-	WelcomeView.finishCreation(_:name:autoFolder:in:)
KnownBooks.matchKey(_:)	<-	KnownBooks.index(of:)
KnownBooks.matchKey(_:)	<-	ShelfCoverImportViewModel.load(zipAt:)
LastUsedFolderMemory.comparable(_:)	<-	LastUsedFolderMemory.samePath(_:_:)
MountTable.normalized(_:)	<-	AppState.adoptTemporaryCopies(of:)
MountTable.normalized(_:)	<-	AppState.open(request:reusesExistingWindow:initialEdge:startsSlideshow:isInitialRequest:step:intent:)
MountTable.normalized(_:)	<-	AppState.refreshLastBookAvailability(after:)
MountTable.normalized(_:)	<-	AppState.releaseUnusedTemporaryCopies()
MountTable.normalized(_:)	<-	AppStores.folderSettingPaths()
MountTable.normalized(_:)	<-	AppStores.handleFileSystemChange(_:)
MountTable.normalized(_:)	<-	AutoRename.canonicalPath(_:)
MountTable.normalized(_:)	<-	BookLoader.endObservingReferenceRoutingForTesting(under:)
MountTable.normalized(_:)	<-	BookLoader.notifyReferenceRoutingProbe(for:)
MountTable.normalized(_:)	<-	BookLoader.observeReferenceRoutingForTesting(under:_:)
MountTable.normalized(_:)	<-	BookRecordRelocator.apply(_:)
MountTable.normalized(_:)	<-	BookRecordRelocator.eraseReplaced(_:)
MountTable.normalized(_:)	<-	CollectionStore.normalizedRegisteredBookPaths()
MountTable.normalized(_:)	<-	CollectionStore.relocateAutoFolders(using:)
MountTable.normalized(_:)	<-	CollectionStore.scheduleExistenceRefresh()
MountTable.normalized(_:)	<-	Coordinator.components(of:)
MountTable.normalized(_:)	<-	Coordinator.handleExternalChange(_:)
MountTable.normalized(_:)	<-	DebugControlPort.fileBrowserMenuContext(_:)
MountTable.normalized(_:)	<-	DirectChildMatcher.key(_:)
MountTable.normalized(_:)	<-	DirectoryBrowser.isVolumeRoot(_:)
MountTable.normalized(_:)	<-	DirectoryProbe.categoryProtectedPrefixes
MountTable.normalized(_:)	<-	DirectoryProbe.comparablePath(_:)
MountTable.normalized(_:)	<-	DirectoryProbe.protectedPrefixes
MountTable.normalized(_:)	<-	FavoriteLocationStore.path(for:)
MountTable.normalized(_:)	<-	FavoriteLocationStore.relocate(using:)
MountTable.normalized(_:)	<-	FileBrowserActions.isHomeTreeRoot(_:)
MountTable.normalized(_:)	<-	FileBrowserListing.entries(in:includesHidden:foldersOnly:)
MountTable.normalized(_:)	<-	FileBrowserOperations.paths(of:)
MountTable.normalized(_:)	<-	FileBrowserState.changedPaths(_:touchFolderSpelledAs:)
MountTable.normalized(_:)	<-	FileBrowserState.eventsRequireReload(_:ofFolderSpelledAs:)
MountTable.normalized(_:)	<-	FileBrowserState.isCut(_:)
MountTable.normalized(_:)	<-	FileBrowserState.parent(of:mountTable:)
MountTable.normalized(_:)	<-	FileBrowserState.watchedFolderSpellings(of:resolvingLinks:)
MountTable.normalized(_:)	<-	FileBrowserTreePath.index(of:in:)
MountTable.normalized(_:)	<-	FileBrowserTreePath.plan(to:roots:)
MountTable.normalized(_:)	<-	FileDropPlan.path(of:)
MountTable.normalized(_:)	<-	FileOperationService.comparisonForms(of:resolvedParents:)
MountTable.normalized(_:)	<-	FileOperationService.containsMountPoint(path:mounts:)
MountTable.normalized(_:)	<-	FileOperationService.isSameItemOrInside(_:_:)
MountTable.normalized(_:)	<-	FileOperationService.preflight(items:destination:sink:isMove:allowsCloning:)
MountTable.normalized(_:)	<-	FileOperationService.protectedLocationKeys
MountTable.normalized(_:)	<-	FileOperationService.spelledOutsideDataVolume(_:)
MountTable.normalized(_:)	<-	FileSystemChange.displaces(_:)
MountTable.normalized(_:)	<-	FileSystemChange.path(of:)
MountTable.normalized(_:)	<-	FileSystemChange.relocatedPath(for:)
MountTable.normalized(_:)	<-	FileSystemChange.requiresReload(ofFolderAt:)
MountTable.normalized(_:)	<-	FileSystemChange.simultaneouslyRelocatedPath(for:)
MountTable.normalized(_:)	<-	FinderTagStore.location(of:mounts:)
MountTable.normalized(_:)	<-	FolderSettingBookmarks.movedFolders()
MountTable.normalized(_:)	<-	FolderSettingBookmarks.relocate(using:)
MountTable.normalized(_:)	<-	LastUsedFolderMemory.comparable(_:)
MountTable.normalized(_:)	<-	MangaBook.isTemporaryCopy(_:)
MountTable.normalized(_:)	<-	MetadataEditorModel.handleFileSystemChange(_:)
MountTable.normalized(_:)	<-	MountTable.entry(containing:)
MountTable.normalized(_:)	<-	MountTable.isMounted(_:)
MountTable.normalized(_:)	<-	MountTable.path(_:isAtOrUnderAnyOf:)
MountTable.normalized(_:)	<-	NetworkVolumeReading.endTreatingAsRemoteForTesting(_:)
MountTable.normalized(_:)	<-	NetworkVolumeReading.isTreatedAsRemoteForTesting(_:)
MountTable.normalized(_:)	<-	NetworkVolumeReading.treatAsRemoteForTesting(_:)
MountTable.normalized(_:)	<-	OpenWithApplications.applications(for:isDirectory:isPackage:)
MountTable.normalized(_:)	<-	PageFileAccess.isInTemporaryDirectory(_:)
MountTable.normalized(_:)	<-	Relocator.relocatedPath(for:)
MountTable.normalized(_:)	<-	SecretFolderStore.add(paths:)
MountTable.normalized(_:)	<-	SecretFolderStore.comparable(_:)
MountTable.normalized(_:)	<-	SecretFolderStore.importBackup(paths:replacingExisting:)
MountTable.normalized(_:)	<-	SecretFolderStore.init(defaults:isAppWide:)
MountTable.normalized(_:)	<-	SecretFolderStore.relocate(using:)
MountTable.normalized(_:)	<-	SidePanelBrowserState.handleOpenEnded(currentBook:)
MountTable.normalized(_:)	<-	SidePanelBrowserState.handlePanelRevealed(currentBook:)
MountTable.normalized(_:)	<-	SmartLibraryScanner.pathRespeller(root:)
MountTable.normalized(_:)	<-	SmartLibraryScanner.scan(root:skipping:mountTable:visited:seen:into:)
MountTable.normalized(_:)	<-	SmartLibraryScanner.scan(roots:protectedPrefixes:)
MountTable.normalized(_:)	<-	SmartLibraryStore.addFolder(_:)
MountTable.normalized(_:)	<-	SmartLibraryStore.containsFolder(_:)
MountTable.normalized(_:)	<-	SmartLibraryStore.importBackup(shelves:folderPaths:pins:replacingExisting:)
MountTable.normalized(_:)	<-	SmartLibraryStore.relocate(using:)
MountTable.normalized(_:)	<-	StackNestSessions.book(for:at:)
MountTable.normalized(_:)	<-	StackNestSessions.endUsingConfigurationForTesting(under:)
MountTable.normalized(_:)	<-	StackNestSessions.useConfigurationForTesting(_:under:)
MountTable.normalized(_:)	<-	TemporaryCopyRegistry.key(_:)
MountTable.normalized(_:)	<-	VolumeUnmounting.unmount(_:stagedFiles:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRename.canonicalPath(_:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenamePlan.getter:roots
MountTable.path(_:isAtOrUnder:)	<-	AutoRenamePlan.ruleIndices(forFolder:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenamePlan.shouldDescend(into:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameScanner.decideItems(in:plan:inUseKeys:takesSnapshots:isRegistered:isProtected:result:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameService.handle(_:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameService.isUnderFavorite(_:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameService.process(_:plan:generation:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameService.refreshConfirmations(generation:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameService.runPendingWork(generation:)
MountTable.path(_:isAtOrUnder:)	<-	AutoRenameTarget.covers(folder:)
MountTable.path(_:isAtOrUnder:)	<-	BookLoader.notifyReferenceRoutingProbe(for:)
MountTable.path(_:isAtOrUnder:)	<-	BookMetadataStore.pruneParsedOnlyRows(keeping:keepingFolders:folderBooks:)
MountTable.path(_:isAtOrUnder:)	<-	BookRecordRelocator.eraseReplaced(_:)
MountTable.path(_:isAtOrUnder:)	<-	ComparisonForm.mayOverlap(_:)
MountTable.path(_:isAtOrUnder:)	<-	Coordinator.reloadExpandedRows(in:subtrees:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserActions.ejectVolume(_:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserState.eventsRequireReload(_:ofFolderSpelledAs:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserState.watchedFolderSpellings(of:resolvingLinks:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserTreePath.plan(to:roots:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserTreeWatchPlan.make(rows:roots:pendingRoots:mountTable:)
MountTable.path(_:isAtOrUnder:)	<-	FileBrowserTreeWatchPlan.rowPaths(forEventPath:)
MountTable.path(_:isAtOrUnder:)	<-	FileCutClipboard.spellings(of:)
MountTable.path(_:isAtOrUnder:)	<-	FileDropPlan.make(items:destination:modifiers:allowsMove:isOnSameVolume:)
MountTable.path(_:isAtOrUnder:)	<-	FileOperationService.containsMountPoint(path:mounts:)
MountTable.path(_:isAtOrUnder:)	<-	FileOperationService.isSameItemOrInside(_:_:)
MountTable.path(_:isAtOrUnder:)	<-	FileOperationService.overlaps(key:anyOfKeys:)
MountTable.path(_:isAtOrUnder:)	<-	FileSystemChange.displaces(_:)
MountTable.path(_:isAtOrUnder:)	<-	FileSystemChange.relocatedPath(for:)
MountTable.path(_:isAtOrUnder:)	<-	FileSystemChange.simultaneouslyRelocatedPath(for:)
MountTable.path(_:isAtOrUnder:)	<-	MangaBook.isTemporaryCopy(_:)
MountTable.path(_:isAtOrUnder:)	<-	MetadataCorpusStore.recordSmartLibraryScan(roots:bookIDs:isTruncated:)
MountTable.path(_:isAtOrUnder:)	<-	MountTable.entry(containing:)
MountTable.path(_:isAtOrUnder:)	<-	PageFileAccess.isInTemporaryDirectory(_:)
MountTable.path(_:isAtOrUnder:)	<-	RootSpellings.make(rowPath:mountTable:)
MountTable.path(_:isAtOrUnder:)	<-	SmartLibraryCatalog.handleFileSystemChange(_:)
MountTable.path(_:isAtOrUnder:)	<-	SmartLibraryScanner.pathRespeller(root:)
MountTable.path(_:isAtOrUnder:)	<-	SmartLibraryScanner.scan(root:skipping:mountTable:visited:seen:into:)
MountTable.path(_:isAtOrUnder:)	<-	SmartLibraryScanner.scan(roots:protectedPrefixes:)
MountTable.path(_:isAtOrUnder:)	<-	StackNestSessions.configurationLocked(forPath:)
MountTable.path(_:isAtOrUnder:)	<-	VolumeUnmounting.unmountableMountPoints(of:mountTable:)
SecretFolderStore.comparable(_:)	<-	Matcher.contains(path:)
SecretFolderStore.comparable(_:)	<-	Matcher.init(_:)
SecretFolderStore.comparable(_:)	<-	SecretFolderStore.add(paths:)
SecretFolderStore.comparable(_:)	<-	SecretFolderStore.importBackup(paths:replacingExisting:)
SecretFolderStore.comparable(_:)	<-	SecretFolderStore.isListed(_:)
SecretFolderStore.comparable(_:)	<-	SecretFolderStore.remove(_:)
```
