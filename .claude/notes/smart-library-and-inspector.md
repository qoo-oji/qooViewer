# smart-library-and-inspector

`.claude/rules/smart-library-and-inspector.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Smart library (2026-09-21/22)
**Smart library (2026-09-21/22)**: the Home's third mode (`WelcomeMode.smart`, `Views/Welcome/SmartLibrary/`). It shows **only
books under its own target folders** (`SmartLibraryStore.folders`, path only; permission stays with `FolderAccessStore`) —
never library or Favorite Locations books, since those features can be switched off independently. `SmartLibraryCatalog`
(one app-wide) gathers only while a pane is on screen (`activate`/`deactivate`): scan on `FileSystem` (`SmartLibraryScanner`) →
record the found books in `MetadataCorpusStore` → assemble from DB values (it never writes metadata; rowless books borrow
`MetadataGenerator`'s proposal until the row exists); rebuilds run one at a time (the next waits for the previous; requests made meanwhile are merged into one), but the folder scan is a separate task they share
(`SmartLibraryCatalog.scanTurns`): cancelling a rebuild never reaches the scan, and only a finished scan is remembered — a scan cancelled
through `FileSystem.run` returns a partial list, which was once remembered as complete (2026-10-25). The last list is saved to Application
Support/SmartLibrary/catalog.json and shown first (the restore checks `restoreEpoch` + the current roots, **never the rebuild's
`generation`** — the rebuild scheduled at the same time bumps it first, which silently dropped every restore from 2026-09-22 until
2026-09-26), **with each book's thumbnail cache key** so covers come from the disk
cache without touching the (possibly network) file (`FileBrowserThumbnailProvider.thumbnail(…knownKey:)`). Switching the
feature off (`setFeatureEnabled(false)`) cancels an in-flight rebuild, releases the list/scan and makes every entry
point a no-op; only `SmartLibraryStore.relocate` keeps running. `SmartLibraryViewState` (per window — held by `ContentView` like `FileBrowserState`, so returning Home after opening a book lands
in the same group/filters/selection; it was the pane's `@StateObject` until 2026-09-24 and reset on every book open) holds smart collections
(`SmartShelf` in code), facet buttons with multi-select and pins, filters, sort and grouping by author/series
(`SmartGrouping`). Appearance: `AppearanceSettings.smartLibrary*`; behaviour settings have their own Settings pane
(`SettingsPane.smartLibrary`, 2026-09-23) — "Use Only the First Author" (`AppPreferences.smartLibraryUsesFirstAuthorOnly`)
is applied by `SmartLibraryViewState.update(books:shelves:)` making first-author-only copies, so facets, conditions, search,
sort and the list column all agree; the DB and `catalog.json` are never touched. "Cover Shape"
(`AppPreferences.smartLibraryCoverShape` / `SmartLibraryCoverShape`: match the image — the default, uncropped in a 2:3 frame —
or 2:3 / 1:1 / 3:2 cropped when drawn) is one app-wide value; every cell keeps `SmartLibraryCoverShape.heightRatio`. "Fit to Shape"
(`AppPreferences.smartLibraryCoverFit` / `CoverFit`, 2026-09-24) is the same crop / add-margins / by-orientation choice libraries have per
library (`BookLibrary.coverFit`; by orientation crops covers facing the frame's way and pads the rest, decided per cover by
`CoverFit.resolved`, and is unavailable — hidden and reset to crop — for a square frame): margins keep the frame size, centre the uncropped cover and fill the frame with the margin colour
(`AppearanceSettings.collectionCoverMarginColor` / `smartLibraryCoverMarginColor`, default white — transparent margins did not read
as the chosen shape); a padded library tile bakes each cover stretched to its cell and the tile un-stretches it with `coverAspect`,
so margins are never baked. "Keep When Cropping"
(`AppPreferences.smartLibraryCoverCropAnchor`) is only the default, as the library's is: a book's own
`BookLayoutSettings.coverCropAnchor` wins. That per-book value is shared by the library and the smart library: every place
that sets it offers the same four choices, "No Setting" (nil — follow whichever view's own setting) / Top-Left / Center /
Bottom-Right, always enabled (`coverCropAnchorMenuItems` in BookCoverEditAreas.swift — the Home inspector's cover —, the Edit Metadata window's cover picker). The cover grid has Finder-style selection and keys
(2026-09-22; click selects, double-click / Return opens, rules in `SmartGridSelection`, keys taken on the grid's outer frame
outside the per-scene `.id` of the `ScrollView`); scrolling a selection into view computes the row from measured geometry (`PanelListScrollTracker`), so
## every cell must keep the same height
**every cell must keep the same height** — captions always reserve two lines (`SmartCaptionLines`). The list view
(`SmartLibraryListView`) is an AppKit `NSOutlineView` built from the file browser's parts, with groups as folder-like
expandable rows; it shares the grid's selection/sort state. Design in docs/14「スマートライブラリ」.
## Home is torn down while a book is open
**Home is torn down while a book is open** (`ContentView` swaps `WelcomeView` for `ViewerView`), so every Home list is rebuilt on
return: state that must survive lives on the per-window states, including scroll positions (2026-09-27) — `HomeScrollMemory` keyed by
scene (`WelcomeLibraryState` / `SmartLibraryViewState.scrollMemory`, `HomeShelfGrid` for the SwiftUI grids (one grid for collections, books in a collection and the smart library, 2026-12-28; a scene change rebuilds the `ScrollView` and passes the starting offset to its first `ScrollPosition` (`startingY`) — never scroll after the fact or hide the grid, both showed 1–4 wrong frames; the smart library therefore replaces `gridItems` in the same update as the scene (`recompute()` in the didSet); and `mayTakeFocus` ignores the empty search field macOS focuses when the window opens — both regressed once, found only on the real app), save on
`dismantleNSView` + `HomeWheelScrollView.restoreScrollOrigin` for AppKit lists; the file browser keeps its own in `FileBrowserState`,
tree expansion included). **File browser back/forward restore the list's scroll position** (2026-11-29, user request): each history entry
carries the position the list reported when the place was left (`listScrollReporter` → `HistoryEntry`), used only if view mode, sort, hidden
files and (icons) icon size/width still match; forward and back to a non-parent reselect what was selected when the place was left
(`HistoryEntry.selection`; side panel: `highlighted`) — shown at the restored offset if fully visible in the *current* viewport, else centered; navigation reveals (up/back/reveal) use `ScrollPlacement.centeredIfHidden`, never the edge —
new navigation entry points push `currentHistoryEntry()`, not a bare location (docs/15「移動の規則」). The side panel's folder browser and
book contents browser and the smart library grid's group exit follow the same rules (SwiftUI lists: history entries carry the
`PanelListScrollTracker` offset, the arrival offset is placed once the new list is measured — `takeArrivalOffsetIfMeasured`, `GridRevealRequest.restoringY`;
docs/09, docs/14). **Any list or grid that appears, switches content or is jumped to with a marked item (current page, book row,
selection) shows it centered if it is not fully visible** (page list panel, side panel modes, smart library, file browser tree,
Edit Metadata — 2026-11-29); lists that follow the reader (page list panel, side panel pages mode and book contents, the side panel folder browser's book row) keep the
current page / book row centered on every page turn and next/previous book — clamped (`offsetToReveal(mode: .keepCentered)`), so nothing scrolls
until the row reaches the middle (user decision; an earlier report against "scrolls from the first page turn" was about `anchor: .center`);
exceptions: a click in the list itself (until another row is revealed, `PanelListScrollTracker.noteClick` / `noteBookOpenedFromList`), a change of the list's content only
(`pages` / `entries`) and, for the folder browser's book row, once the user scrolls (`onScrollPhaseChange` `.interacting` → `userDidScroll`) use
"center if hidden"; arrow keys in other lists keep the minimal scroll. New lists follow this; the Debug port's
`scrollProbe` reads where the marked item ends up. A new Home list must do the same, and a SwiftUI one must be given its starting offset when it is
built (the first geometry report arrives before `onAppear` and is saved, so a list that starts at 0 and scrolls later loses the saved offset).
## Finder tags in the Home inspector (2026-11-03; HomeInspectorTagsSection, Services/FileBrowser/FinderTagStore.swift, Models/FinderTag.swift; measurements in docs/14「インスペクタ」)
**Finder tags in the Home inspector (2026-11-03; `HomeInspectorTagsSection`, `Services/FileBrowser/FinderTagStore.swift`, `Models/FinderTag.swift`; measurements in docs/14「インスペクタ」)**:
read with `getxattr`, never by trusting `URL.tagNames` — outside the granted scope it returns one colour from `FinderInfo` or nil **without an error**, and Spotlight
returns an empty success (only `getxattr`'s `EPERM` tells "denied" from "no tags"; Debug and the test host cannot measure this because Xcode adds a `/` read exception, `.claude/skills/investigate/references/measuring.md`
「サンドボックスの許可」). Writes re-read first, then `setxattr` the array and set `FinderInfo`'s colour to the last coloured tag's; clearing all tags goes through
`NSURL`'s `[]` (what Finder leaves: an empty array and colour 0) — **never `removexattr`** (a measured SMB NAS returns success and keeps it) and never an empty array alone (the colour stays and
`tagNames` keeps answering) — and every write is read back. Network volumes are view-only (`FinderTagStore.apply` refuses too; user decision), judged **after following links step by step** (`~/nas → /Volumes/NAS` looks local as a string; the walk stops before touching the share), and read-only mode
(`AppPreferences.refusesFileChanges`, shared with `FileBrowserOperations.isReadOnly`; the file browser being off gets its own message) and private windows dim editing — the × included, never removed. File-browser items (`HomeInspectorTagTarget.browsed`) in a TCC-protected location the user has not entered are not read at all (checked by path string before any `lstat`, `DirectoryProbe.isOffLimitsUnentered`); smart library and collection books are places the user chose. Remote reads run one at a time app-wide (`HomeInspectorReads`: a deadline only stops waiting, so each reselection on a hung NAS parked another `FileSystem` thread); only the latest request reads next, local items never wait. A queued edit is judged with the location of the item it was accepted for, and a half-typed name is committed to the item it was typed for when another is selected. Tag names are written in **Finder's** language (`FinderTagColor.names`), not the
display language. A write from the sandbox makes macOS add `com.apple.quarantine`, which the app cannot remove (`EPERM`). No exFAT test: tags live in `._name`, and removing such a work folder
risks the rmdir hang.
## Smart library tags (2026-11-03, user decisions; docs/14「スマートライブラリ」)
**Smart library tags (2026-11-03, user decisions; docs/14「スマートライブラリ」)**: the scan reads Finder tags with the same `FinderTagStore`, network target folders included (read-only there too), into
`SmartBook.tags` (nil = could not read, which matches no condition and is never "no tags"). **Tags are never refreshed live**: the scan and the fixed "Update Tags" button (`SmartLibraryCatalog.refreshTags`, no rescan) are the only
readers, so a tag changed in Finder or the inspector reaches the filter only then. The tag facet lives in its own "Tags" sidebar group and is not arrangeable (`SmartFacetField.arrangeable`); the button is a fixed teal because the accent colour reads as "selected" here.
## A private window alone writes neither the corpus rows (CorpusBookRow; corpus.json before stage 11) nor catalog.json
**A private window alone writes neither the corpus rows (`CorpusBookRow`; corpus.json before stage 11) nor `catalog.json`** (`SmartLibraryCatalog.persistingCount`; a normal window arriving later triggers the rebuild that records and saves). Home's mode is deliberately still saved from private windows
(user decision), so the next normal window can open on the smart library and record — when verifying on the real app, set `qooViewer.welcome.mode` before each launch and read which window wrote.
## Home inspector (2026-09-30; Views/Welcome/Inspector/, docs/14「インスペクタ」)
**Home inspector (2026-09-30; `Views/Welcome/Inspector/`, docs/14「インスペクタ」)**: a Finder-preview-like right pane next to the
file browser / smart library / library, one per-window flag shared by all three (`WelcomeLibraryState.isInspectorShown`, View ▸ Show/Hide
Inspector ⇧⌘P, a button at the right end of each screen's control row), absent in `.classic`.
It shows the selection (`HomeInspectorSubject`): a book's collection cover with the old metadata sheet's cover editing
(`BookCoverEditAreas.swift`), name, the metadata fields (written when a field loses focus or the pane goes away), and Finder's info rows;
non-books get Finder-like previews (thumbnail provider → QuickLook → system icon, never reading unentered/remote locations). Private
windows only look. **A SwiftUI `.onDrop` inside the inspector's ScrollView never fires** — the window-wide "open book" target wins
(measured 2026-09-30; cause unknown) — so the cover's image drop is routed by one drop target on the inspector column
(`HomeInspectorCoverDrop`: the cover registers its frame; outside it the drop goes to `AppState.openDroppedFiles`, the window's own path, and
the column lights the window's drop border through `AppState.isInnerFileDropTargeted`). `onGeometryChange` reports the cover's frame *before*
`onAppear` registers it, so the frame is passed again on registration, and `dropUpdated` arriving after `performDrop` is ignored (both
measured on device 2026-10-01: drops on the cover opened the image as a book, and highlights stayed on).
