# efficiency-rules

`.claude/rules/efficiency-rules.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Efficiency audit (2026-09-25; .claude/plans/efficiency-audit-2026-09-25.md)
**Efficiency audit (2026-09-25; `.claude/plans/efficiency-audit-2026-09-25.md`)**: per-window work that mirrors something only runs
while it is on screen — the side panel's folder browser (`SidePanelBrowserState.setVisible`; in the app it reads even its first listing
only once shown, `waitsUntilShown`) and book-contents browser
(`ContentView.isBookContentsPaneOnScreen`) only mark themselves stale while hidden and catch up when shown, the export window's
VM likewise (`setPresented`), the smart-library catalog counts per-screen clients (`activate(client:)`). Cells ask for thumbnails
again only when their `FileBrowserThumbnailProvider.sourceKey` changes, never on the provider's global `revision` alone.
`FolderChangeWatcher` drops FSEvents' history replay and its `HistoryDone` sentinel (2026-09-29: `FullHistory` replays events older than
`sinceWhen`, so every swap of watched folders — each expand/collapse in the file browser tree — reloaded the other open rows), and a tree
row reload calls `reloadItem` only when what its child rows show has changed (`ShownChild`). The tree row of the folder shown on the right is filled from the right pane's listing
(`FileBrowserState.loadedFolderListing` → `FileBrowserTreeView.Coordinator.update`), and a tree read that disagrees asks the pane to reload (`reloadForTree`) —
two independent reads with different refresh triggers put "Sort Subfolders Like the List" out of step by date (2026-10-10); which side is newer is
decided by read-start order (`takeReadTicket`, `LoadedFolderListing.treeAction`), never by which read finished first. FSEvents reports
symlink-resolved paths, so the tree maps them back to rows under linked roots through `FileBrowserTreeWatchPlan` (and dedupes watched folders by
resolved path; each root's spellings are resolved once and cached, link by link, stopping before any path on a network volume —
`resolvingSymlinksInPath` there blocked a FileSystem thread on every watch update); Go to Folder moves to the on-disk spelling (`FileBrowserListing.onDiskSpelling`) so a typed `/volumes/x` matches the tree's rows. Store
notifications are posted only by the store that wrote the rows and carry a `SavedDataChange` (`concerns(_:)`; 2026-12-20 — bookmark rows are
written only by `BookmarkStore`, reading-state rows only by `ReadingStates`). **UI that holds bookIDs follows relocations through `BookRelocationNotice`**
(`.booksDidRelocate`, 2026-10-04): `BookRecordRelocator.apply` (in-app moves and moves found outside the app alike) and the open-time
reconcile post the `FileSystemChange` right after the stores are rewritten, and the holder rewrites its IDs with `newBookID(for:)` —
new windows/sheets/undo snapshots that keep bookIDs must subscribe (docs/06「移動・リネームへの追従」). Move a *write target* only on this
notice, never on `FileSystemChangeCenter` (it arrives before the stores are rewritten; writes before the notice go to the old row, which the
relocator carries — rows added while it plans included; review R4-1). "The file had nothing" facts (no ComicInfo/TOC/outline/metadata) are remembered in
`BookPageListCache.Entry.sourceProbe` — never by setting `didImportSourceMetadata`, which would change `isParsedOnly`.
## Second efficiency audit (2026-10-05; .claude/plans/efficiency-audit-2026-10-05.md, incl. the device measurements and the code review)
**Second efficiency audit (2026-10-05; `.claude/plans/efficiency-audit-2026-10-05.md`, incl. the device measurements and the code review)**:
stores a big view only hands on or uses inside actions come from `\.unobservedStores` (`UnobservedStores.required(…)`), not
`@EnvironmentObject` — but a store whose value the body, a helper it calls or a memo key reads stays subscribed (`LaunchCoordinator` in
ContentView drives the menu's open-book dimming; removing it was a regression caught in review; docs/09「その他の小さな約束」). Lazy image
lists hold `LazyCellImageBudget.ViewState` (only the epoch is `@State`). Memos patched per written row (`BookMetadataStore.advanceRevision(changing:)`)
must be told every ID a write touched, old IDs of a rekeyed row included. A rar book's whole-book scan reads each root rar once in archive
order (`PageLoader.beginWholeBookScan`); per-entry rar extraction is quadratic on solid archives. Every image shown on
screen is a `PagePixelBuffer`, which matches the screen's color space by itself (`ScreenColorSpace`; callers never pass a screen); images that
are saved, exported or computed on stay `ImageDecoder.decode`'s `CGImage` (2026-12-22, docs/05; it replaced "Zoom/Actual Size stay plain
`CGImage`s", measured before colors were matched).
