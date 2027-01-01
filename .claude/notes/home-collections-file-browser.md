# home-collections-file-browser

`.claude/rules/home-collections-file-browser.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Welcome screen (UI name: 「ホーム」 / "Home" since 2026-09-15; code keeps Welcome, and the file browser's home directory is "Home Folder" / 「ホームフォルダ」) = the bookshelf (collection groups / collections)
**Welcome screen (UI name: 「ホーム」 / "Home" since 2026-09-15; code keeps `Welcome*`, and the file browser's home directory is "Home Folder" / 「ホームフォルダ」) = the bookshelf (collection groups / collections)**: `Views/Welcome/` plus `CollectionStore`,
`CollectionCoverStore` (covers on disk under Application Support — not a cache, never evicted),
`CollectionCoverExtractor` (one app-wide queue) and `CollectionAutoFolderScanner` + `FolderChangeWatcher`
(FSEvents). **UI names since 2026-12-05 (user decision): the feature is 「コレクション」 / "Collections" and a library is a
「コレクショングループ」 / "Collection Group"** — only the UI strings changed; code names (`BookLibrary`, `WelcomeLibraryState`,
`libraryFeatureEnabled`, the "library" wording in this file), preference keys and saved-data JSON keys keep "library", and the
smart library is not renamed. The default group's name follows the display language; the old default names 「ライブラリ」/"Library"
only make an old backup merge into the default group on import (`LibraryRow.importMergeNames`); they are not blocked when
creating or renaming a group, because the user may choose that name. A group is the default group only by its `usesDefaultName`
flag — no row is ever "adopted" as the default by its name (`adoptDefaultLibraryName` was removed 2026-12-06: it turned a user's own
group named like the new default into the default group). Covers are stored uncropped; aspect ratio / crop anchor
are per-library and applied at draw time. The auto-add folder holds a *path only* — folder permission stays with `FolderAccessStore`.
## A collection can sync with its auto-add folder (2026-12-05, user decision; BookCollection.autoFolderSyncs, default OFF = add
**A collection can sync with its auto-add folder (2026-12-05, user decision; `BookCollection.autoFolderSyncs`, default OFF = add
only, as before; the Collection Settings toggle "Sync with This Folder"; docs/14)**: a synced collection (`isSynced`) mirrors the
folder (details below; registration only, never the book's saved data; an empty folder keeps an empty collection) and takes no
manual adds/removes (dim with `isSynced`, or refuse with
`CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal`; a new entry point that adds to or removes from a collection must check
it, saved-data import included). The scanner only adds. **Sync has no existence logic of its own** and **follows the existing spec (docs/14「同期」, agreed
2026-12-06): it only ever adds automatically; everything it would remove goes through a review list.** After each existence refresh,
while the sync folder exists at its path, books whose `BookLocation` is `.found` outside the folder or `.missing` (in the Trash included — 2026-12-18, user decision: to the user, trashed = deleted) are
flagged (`syncReviewItems`), and the sync folder's situation comes from window C's `ItemStatus.judgeFolder` (2026-12-17; the same function
decides auto rename's `AutoRenameService.refreshAvailability` and the settings field's `FolderExistenceProbe` — `syncFolderStatus` only maps its
answer): the recorded volume (the folder's item record `mountVolume` — `ItemRecords`; the old column `BookCollection.autoFolderVolume` was
removed in store generation 11, unreleased) not connected there → nothing; no access
→ nothing; present → review books; absent with its bookmark resolving elsewhere (renamed/moved — the existing `FolderSettingBookmarks`
follow will rewrite the path) → nothing; bookmark resolving into the Trash or saying no such file → flagged as a deletion candidate. A bar inside
the collection ("Review…") and a sidebar mark open the **same sheet as the launch missing-book sweep** (`MissingBooksCleanupSheet`, one
list for all synced collections — `syncReviewSweep`; per-row checkboxes; `DataUndoStack.applyMissingBookSweep`, one undo step). Folders without a recorded volume or a bookmark flag nothing unless present.
## Auto-add folders (both modes) are registered as real paths
**Auto-add folders (both modes) are registered as real paths** (`CollectionStore.AutoFolder`, only made by `AutoFolder.canonical` on `FileSystem`, which calls window B's `ItemFacts.realPath`:
symlinks resolved, on-disk spelling, stopping before network volumes) — every entry point that sets one goes through it, so the sync
review compares the folder and the books' resolved paths directly (no link resolving or case folding at refresh time).
Out of scope for sync reviews (docs/14「範囲外」; misjudgments only add or omit a row in the review list): symlinked book files inside
the folder, a share path typed in another case, a folder recreated at the old path after a move (the bookmark resolves to the path), a changed
volume identifier for the same share (stays "not connected", as auto rename does); hung shares keep their last known state. No automatic removals, no grace periods, no notices;
misjudgments of the existing resolvers only add or omit a row in the list. The sync choice is exported (`autoFolderSyncs` in the JSON) and
imported only into newly created collections. **Clicks,
selection and keys are the same on every Home grid** (2026-09-27, `.claude/plans/home-interaction-design.md`): click selects,
double-click/Return/⌘↓ opens, ⌘↑/Esc leaves a collection or group, ⌘/⇧ click, marquee, arrows, type-select
(`GridSelection`, `HomeGridInteraction`; the setting `homeOpensWithSingleClick` makes a plain click open on the shelf and the
smart library's grid, never in the file browser or the smart library's list, which share the file browser's parts). **There is no
edit mode (removed 2026-12-05, user decision; it had survived 2026-09-27 only because, with no other drop target, people who drop to
open would have lost drop-to-create)**: what a drop means is decided by where it lands — the centre always opens (collection tiles
and the inside of a collection included), a collection row in the left pane adds to that collection (books dragged from the centre
too; add only, never move), the left pane's Collections header / list background creates collections
(`WelcomeDropHandling.createCollections(fromDropped:)`, dropped if Home was left meanwhile — `WelcomeLibraryState.creationEpoch`);
Delete… / Remove from Collection are always in the context menus (dimmed in private windows), the Delete key does the same in both
grids, ⌘A selects all. Do not reintroduce a mode for these.
## The Home has no top bar (removed 2026-12-05, user decision)
**The Home has no top bar (removed 2026-12-05, user decision)**: every non-classic Home screen has a left pane whose top is the same
button row (`HomeLeftPaneHeader` in `HomeLeftPane`: last book, history, Open Book… only while the file browser is off, then one
mode button per *enabled* feature — a lone enabled feature still gets its button; no special case for file-browser-only Home), the
left pane width is one per-window value shared by the three screens (`WelcomeLibraryState.leftPaneWidth`), and the inspector toggle
sits at the right end of each screen's control row. The control rows keep the same order on the three screens (size slider, view
mode, sort, a screen-specific button, inspector) and put the search field in the middle (the file browser shows no folder name there —
the window title has it). **The Collections screen's left pane (`CollectionSidebar`)** holds the collection-group buttons (click
again = back to the collection list; gear on hover and in the context menu = `LibrarySettingsPopover`; "+" in the section header)
and a text-only list of the selected group's collections ("All Collections" first; one click opens; same context menu as the tile;
↑↓ move, Tab switches with the grid; "+" in the header creates a collection — the centre's "+" exists only inside a collection, for
adding books); group create/rename/delete sheets live in `CollectionGroupDialogs` on `WelcomeView`'s background so the Home menu
reaches them from any screen (handling such a request first switches to the Collections screen, the only place groups are visible). **「直前の本へ戻る」** (2026-09-28): the leftmost button of that row (and the top-left of the classic screen) reopens the book this
tab last opened, and a `clock.arrow.circlepath` button right next to it drops down the history (`RecentBooksPopover`; the only history button on Home since 2026-09-28), from `AppState.lastOpenedBook` — a per-window, in-memory record (never written to disk, so private windows have it too; the button is
also dimmed while the book cannot be reopened, 2026-09-29 — `AppState.lastBookAvailability`: a failed reopen, or not at the path it was
opened from, rechecked on `FileSystem` only while the button is on screen; `LastBookPresence` answers "absent" only for ENOENT/ENOTDIR, an
unmounted volume or a path in the Trash, and a book that came back is enabled again). The welcome screen has a second mode, the **file browser** (`WelcomeLibraryState.mode`, `Views/FileBrowser/`,
`FileBrowserState` one-per-window — its place is a `FileBrowserLocation` (computer / folder; `currentFolder` is nil for the computer,
which is what "no real folder" write refusals key on; the tree's optional 「最近の項目」 row and its `recents` location, 2026-09-28,
were removed on 2026-12-05 once every Home got the history button — do not add another non-folder location without that weight) —
its sort key/direction are the side panel's `AppPreferences.folderBrowserSortKey`/`…Direction`, shared on purpose, while "folders first" stays separate — `FavoriteLocationStore`): list, tree and icons are AppKit (`NSTableView`/`NSOutlineView`/`NSCollectionView` — the icon view was moved off SwiftUI on 2026-09-15 so all three share the same drop, menu, key and rename paths), listing runs on `FileSystem` (never `Task.detached`), and new tabs/windows receive a folder through
`WindowContentRequest.browse` (the value type of the book `WindowGroup`s). Every write operation (copy/cut/paste, trash, compress/extract,
new folder, rename, bulk rename, undo/redo) goes through `FileBrowserOperations` (one per `FileBrowserState`, serial, confirmations via
`FileBrowserOperationPresenting`), which is also the one place that refuses them while read-only mode is on — or the file browser feature is off —
(`isReadOnly`; checked at each entrance, when a queued operation's turn comes (`enqueue` — queued ones are dropped, only a running one
finishes), and by `asking` before and after a confirmation or sheet, so a sheet left up across the switch does nothing; an inline rename
being typed is cancelled at the switch via `FileBrowserState.requests.nameEditingCancelSerial` — user decisions 2026-09-23)
(`AppPreferences.fileBrowserReadOnly`, **default ON**; the UI only dims items via `FileBrowserActions.allowsFileChanges`, and drags out
become copy-only); tests inject a pseudo trash, a uniquely named pasteboard and a scripted presenter. An item is
greyed out by the same predicate the action uses to refuse (`FileBrowserActions.canOpen` / `canChange` — which also
excludes books open in a viewer — / `canWriteInto`), shared by the context menu, the menu bar (`FileBrowserMenuSelection`)
and the lists' keys (`canPerform`); never enable something that then silently does nothing (docs/15「淡色の条件」, 2026-09-19). Holding Option while the
context menu is open swaps Copy → Copy as Pathname, Open With → Always Open With and Move to Trash → Delete Immediately… (always confirmed; 2026-09-23 — also ⌥⌘⌫ in the File menu, an `.modifierKeyAlternate(.option)` of Move to Trash since 2026-09-27; it refuses mount points and folders containing one — `removeItem` descends into a mount and empties the volume — and open books are rechecked after every confirmation, `asking(changing:)`), as in Finder (2026-09-21;
`FileBrowserMenuCommand.optionAlternate`, built as AppKit alternate items right after their primary, never listed in
`groups(for:)`; Always Open With writes a per-file xattr, so it is refused in read-only mode). **Everything the app puts in a user's folder goes
through one procedure, `FileItems.beginPlacing` → `finishPlacing` with a `PendingItem`** (2026-12-26, user decision; `place(at:)` for exports and
saves, `carry` for copy/move): written directly under its real name — never a hidden or made-up name, because after a crash the user is the one
who has to recover, and SMB keeps the hidden flag of an item created under a dot name — deleting on failure only what it created itself,
marked while unfinished by its creation date (`ItemTimestamp.unfinished`; auto rename, shelves, sync and the smart library skip marked items, a merge
rewrites them), fsynced (zips re-read), checked beforehand by the one `FileOperationPreflight.checkBeforePlacing(PlaceLoad)`. "Replace" writes
beside the original as a visible `<name>.part` and touches the original only when that is complete (Trash, then rename; put back if the rename
fails; not replaced at all if it cannot be trashed). A move across volumes erases its sources last, after `settleBeforeErasing`. Do not add a
second way to write, name, check or clean up — extend this one. `ReplaceBackupJournal` / `ReplaceBackupRecovery` only restore what versions up to 1.94
left behind (skipped under tests); nothing writes new records. SMB, measured on a NAS: write with `F_NOCACHE` (not `COPYFILE_NOCACHE`: macOS 26.4+ only) or modification dates
turn into "now", and open read-write before `F_FULLFSYNC` (a read-only handle gets EACCES); disposable volumes do not show either (`.claude/skills/drive-app/references/network-and-volumes.md`). Anything that deletes a tree item by item lists names with `readdir`
(`FileAccess.allNames`, `Services/FileSystem/Listing.swift`; it throws when `readdir` fails partway — never treat that as an empty or shorter folder): `FileManager.contentsOfDirectory` silently omits `._*` names even on APFS, and a
`rmdir` on an exFAT folder left with only `._` files hung the kernel (and Finder) during the 2026-09-15 audit — do not run such
experiments on FAT/exFAT disk images from parallel agents. A recursive delete refuses *before* deleting anything it could not finish
(`FileItems.changeRefusal` / `firstUnremovableFolder`: `removeItem` empties a folder whose parent is not writable and only then
fails, measured 2026-10-04), and the home folder and its standard folders are refused by path (`isProtectedLocation`). On FAT/exFAT `st_ctime` is just the modification date (measured
2026-09-15), so "has the source changed" checks there compare size and mtime with the copy (`FileItems.SourceChangeCheck`),
never ctime against the clock. **The app mutates the file system while it stays active** (file browser operations, undo/redo,
auto rename), so "refresh on app activation" is not enough any more: every such change is reported from one place, `FileItems`'
`changeObserver` (only `FileItems.shared` is wired, to `FileSystemChangeCenter.shared`; both file-browser commands and
`AutoRenameService` use `.shared`), as a `FileSystemChange` carrying old → new paths. Consumers: every `FileBrowserState` and
`SidePanelBrowserState` (rewrite path-held state, follow a renamed current folder, reload — the only signal on network volumes),
`FileCutClipboard` (the cut memory is app-wide), and `AppStores.fileSystemChangeSubscription` (folder settings via `relocateSettings`;
`BookRecordRelocator` rekeys the four stores + `BookReadingState` by path, across volumes too, then existence refreshes). New code that
moves/renames/deletes user files must go through `FileItems` (which touches files only through the FileSystem window's ports), and new UI that mirrors the file system must subscribe. Under tests
each state gets a private center/clipboard and `AppStores` does not subscribe. Operations on a book open in any viewer are refused
by the one predicate `FileItems.changeRefusal(for:_:)` (`ItemChange`; also protected folders, volumes and folders containing a mount, and a parent
that cannot be written for a permanent delete), read right before every change in the engine — undo, redo, restore from the Trash and auto rename included — and by
`FileBrowserOperations.refuses` before a confirmation; the open books come from `FileOperationEnvironment.openBookPaths`. A conflict's "Replace" skips and
reports the item, an undo/redo is refused as a whole and stays in the history (`FileCommand.itemsToChange`); matching folds case through `PlaceKey.Candidate` (`FileOperationService.comparisonKey` until 2026-12-13) — a replace target arrives in the
source's spelling — and the engine confirms by `FileIdentity`, never raw path strings, 2026-10-04 review R3-1), and a book whose bookmark resolves into the Trash counts as missing
(`ItemStatus.isInTrash`; everything the user uses — opening, lists, export, covers, info — reads `ItemStatus.usableURL` (Trash excluded); only code that identifies the same book for saved data — identifiers, saved-data export/import — reads `trackedURL` (Trash followed); never map the 7 answers by hand for these two, and `BookOpening.open` never
relocates saved data to a path in the Trash). Audit and rationale: `.claude/plans/fs-ui-consistency-audit.md`, docs/15「アプリ自身の変更の知らせ」.
Tab / ⇧Tab moves keyboard focus between the tree and the list/icon view through `FileBrowserState.requestFocus`
(the AppKit lists never reached each other through the key view loop; a Tab from the right pane reveals the current folder's row through
the same `reveal` as "expand to current folder"), and Return in the tree toggles the selected row — an image folder (rule 1 only,
`directlyContainsImageFile`, never `isSingleBookFolder`: a shelf folder holding one image subfolder would open as a book) follows
`fileBrowserImageFolderOpenAction` (2026-09-30, verified on a disposable volume). **The right pane's double-click/Return uses the same
rule 1, and volumes/mount points never open as a book** (`FileBrowserActions.isVolumeOrMountPoint`); the right-click "Open" / "Open in New
Tab/Window" items always open a folder in the file browser, and only with Option held turn into "Open as Book…" (folders only,
`optionAlternate(for:actions:)`, opened like a drop — `BookOpening.open(urls:)` / `ExternalOpenPreparation.prepareForNewWindow`) — 2026-10-24,
after a volume opened as one book from "Open in New Tab". Opening one image file follows `fileBrowserImageFileOpenAction` (default: the whole
folder as a book, landing on that image via `BookOpenRequest.initialPagePath`, which `lastOpenedBook` drops; docs/15「移動の規則」). Inline rename (list and icon view) is started only by the app, never by AppKit: name
fields are not editable at rest (NSTableView's own click-to-edit ran from a private delayed perform that ignored drags and
started editing a file that had just been moved, 2026-09-19); every start goes through `FileBrowserNameEditing.canBegin`
(item still listed and on disk), clicks wait in `FileBrowserNameClickRename`, and an edit whose item vanishes is cancelled.
Bulk rename copies
Finder's measured rules (`Models/BulkRename.swift`; registered extensions, collisions avoided rather than refused, so no two-pass rename) — change them only against the real Finder.
So does **Make Alias** (2026-10-01; `Models/FinderAliasName.swift`, `CreateItemsCommand`): Finder's shown name + Finder's wording in the *OS* language
(read from the global `AppleLanguages`, never the app's own, which the display-language setting rewrites), ` 2`… at the very end, 255 UTF-16 units;
it creates its own file first (`PendingItem.createFile`, next number if taken) because `URL.writeBookmarkData` overwrites. Quick Look from the context menu and ⌘Y
is a `FileBrowserState.requestQuickLook` that the list/icon coordinator picks up — the panel's controller is the AppKit list view.
## Context-menu and File-menu order
**Context-menu and File-menu order** (2026-10-01, user decision): Finder-derived items first in Finder's group order, app-specific items
(collections, metadata/export, smart library, auto rename) in groups at the end, never mixed in one group — not slavishly Finder's exact order,
just sensible groups (`FileBrowserMenuCommand.groups(for:)`, pinned by `appSpecificItemsComeAfterFinderItems`; docs/15「右クリック」). New items
are placed by this rule.
## A tree row gets the same menu as that folder in the right pane
**A tree row gets the same menu as that folder in the right pane** (2026-10-04, user decision; `groups(for: .tree) == groups(for: .folder)`):
root rows (volumes, Home, Favorite Locations — `FileBrowserMenuContext.isTreeRoot`) dim cut/trash/rename/Quick Look/Edit Metadata, and the three items
that work on the list's selection (rename, Quick Look, Edit Metadata) first reveal the row in the right pane (`FileBrowserActions.performOnTreeRowInList`;
dimmed on rows with no parent folder, e.g. mount points under /Volumes — `canRevealTreeRowInList`).
With the tree focused, ⌘C/⌘X/⌘V, ⌥⌘V and ⌘⌫/⌥⌘⌫ act on the selected row (`FileBrowserTreeOutlineView`, `canPerformInTree`); ⌘I/⌃⌘A/⌘Y stay on the list.
