# relocation-and-feature-switches

`.claude/rules/relocation-and-feature-switches.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## A folder book's page keys (PageRef.sortKey) are absolute paths
**A folder book's page keys (`PageRef.sortKey`) are absolute paths**, so everything that rekeys a moved book
(`reconcileBookIDIfMoved`, `applyBookRelocation`, `BookRecordRelocator`) must also rewrite the page keys stored with it —
`PageLayoutOverride.pageKey`, `coverPageKey` / `shelfCoverPageKey`, `Bookmark.pageKey`, `BookReadingState.lastPageKey` — through
`PageKeyRelocation` (2026-09-21; before that only `bookID` moved and per-page layout and cover choices silently fell off). New
page-keyed persisted data must join that list (docs/06「移動・リネームへの追従」). **Moves made outside the app are followed too**
(2026-09-22): the collection existence check (`CollectionStore.foundMoves`), a post-launch `ExternalMoveSweeper` and the Edit
Metadata window report books whose bookmark resolves elsewhere through one notice, `FoundMoves` → `AppStores.receiveFoundMoves`, which moves folder
settings and `BookRecordRelocator` together (skipping books open in a viewer, books already tried this session, and the Trash; 2026-12-13);
opening a moved book relocates all four stores *and* the reading position from whatever old path any store found; path-only folder settings
(secret folders, smart library folders, auto-add folders, favorites, fixed export folders) follow through `FolderSettingBookmarks`; both in-app and found moves rewrite settings through the one list `AppStores.relocateSettings(using:)` — add a new folder setting there (2026-12-27; a setting that only holds a path is one `SavedSettings.relocatePath` line); a move found by opening a book is reported there too (`BookOpening`, 2026-12-28); it moves every setting's item record in one `ItemRecords.rekey` and hands the moved ids to `BookRecordRelocator.apply(_:settled:)`, so stores never call `rekey` themselves (2026-12-28), and keep path lists as `[SavedFolder]`, compared by `PlaceKey`. Such found moves are a snapshot and go
through `FileSystemChange.foundOutsideTheApp` (applied simultaneously, never chained — chaining `[1→2, 2→3]` gave volume 1's data to volume 3);
in-app changes stay chained. Which rows move is decided after the
move (`BookRelocationPlan.moves`), a "Replace" destination's old rows move to the replaced item's Trash path (`replacedIntoTrash`) and back
on undo (`returnedFromTrash`) — only rows of an item not trashed are erased (`FileSystemChange.replaced`), and "is it there *at this
path*" is `BookExistenceProbe.locateAtRecordedPath` — a plain `ItemStatus.judge` follows the bookmark and says "present" for an old path. **What
counts as a book** is one rule (`ShelfFolderResolver.isBookEntry`: rule 1 images inside, rule 2 chapter folders; packages never) shared by
shelves, siblings and `SmartLibraryScanner`; non-book folders' saved data is erased at launch (`NonBookFolderSweeper`), but only for folders
confirmed by reading every child (`BookExistenceProbe.isNonBookFolder` — "could not read" is never "not a book"). When a feature
consumes another's data, check that the provider actually guarantees what the consumer assumes (identity across renames, only real books,
freshness) — the 2026-09-22 audit found ~40 such gaps. File-operation progress is shown by
`FileBrowserProgressBar` in the pane, and by `WelcomeView` while the pane is not on screen (shelf mode, or the feature turned off mid-copy).
`CollectionStore` is deliberately *not* in `AppStores.allObjectWillChangePublishers` (it publishes on every
cover extraction/existence check); the menu bar's **Home** menu (2026-09-15) reads library/collection names from
`HomeMenuDirectoryStore`, a value copy that publishes only when names, order or membership change. Home-screen menu
items (Home menu; file-browser items in File/Edit; View menu swapped while Home is shown) read per-window values from
`MenuCheckmarkState.home` / `.fileBrowser.selection`, and anything that needs a sheet/alert owned by a view goes
through `WelcomeLibraryState.menuRequest` (docs/09「メニューバーのホーム画面の項目」). **The whole library feature can be
switched off at run time** (Settings ▸ General ▸ "Enable Collections" — "Enable Libraries" until 2026-12-05 —,
`AppPreferences.libraryFeatureEnabled`, default ON; 2026-09-21): Home shows only the other enabled features (with only the file
browser left, `WelcomeLibraryState.mode` is pinned to `.browser`), the library
items leave the Home menu, the file browser context menu and the side panel, and the library-only background work stops —
existence refresh, cover extraction and its launch preparation, auto-folder scanning and FSEvents, launch sweeps, the Home
menu directory, collection reconciliation on book open. What stops and what deliberately does not (`BookRecordRelocator`,
saved-data import/export/cleanup, following a moved book on open — `reconcileBookIDIfMoved` on all four stores together —
and the "books this app knows" lookups behind Edit Metadata / Export / cleanup) is listed on `AppStores.init`;
## new library-only work must check the flag there too
**new library-only work must check the flag there too**, and must not fetch `CollectionItem`s while it is off — what stays on
is only work that keeps saved data correct or a user action from failing. Work already running when a flag goes off re-checks it after
every await before writing or prompting (`CollectionAutoFolderScanner.finishScan`, the launch "remove missing books" offer), and per-window
copies a feature holds are released when it goes off (`SmartLibraryViewState.releaseBooks`) — 2026-10-25 audit of dependent work, with
on-device checks, in .claude/plans/feature-toggle-audit.md. **Anything that can now be stopped at run time**
(`AutoRenameService.stop()`, `CollectionCoverExtractor.cancelAll()`) must let itself be restarted: the stopped side checks
cancellation *and a generation number* after every await, `stop` nils the Task variables it cancels, and every entry point
callable from outside checks "am I stopped" (2026-09-21 audit, `.claude/plans/feature-toggle-audit.md`). Data is never deleted; books whose layout changed
while off are remembered in the row window (`CoverRedoRow`, stage 11) and get their covers redone when it is turned back on (docs/14
「ライブラリ機能の ON/OFF」). **The file browser has the same kind of switch** ("Enable File Browser",
`AppPreferences.fileBrowserFeatureEnabled`): its items leave Home, the menu bar and every context menu — including all
"Show in File Browser" items, which read `RevealInFileBrowserAction.isFeatureEnabled` — and `AutoRenameService` and the
video thumbnail warmer stop (`AppStores.init`). **The smart library is the third switch** ("Enable
Smart Library", `AppPreferences.smartLibraryFeatureEnabled`, 2026-09-22; see the smart library paragraph below). The three flags
together pick the Home layout in one place, `WelcomeLibraryState.constrained(_:library:fileBrowser:smart:)`: a disabled
feature's mode is never shown (fallback order shelf → browser → smart), all three off = `WelcomeMode.classic`, the
pre-bookshelf welcome screen restored as `ClassicWelcomeView` (and no Home menu; the side panel is shown there without a
book, as in v1.42 — `ContentView.isSidePanelSuppressedForWelcome`). The left pane's button row shows a mode button only for an
enabled feature; with the file browser off, an Open Book… button joins the last-book and history buttons (the v1.50–v1.56 Open from
History button was folded into the history button on 2026-09-28). The mode buttons and Home-menu toggles go through `selectMode` (pressing the current mode's
button keeps it — until 2026-09-23 it went to another enabled mode, which the user found wrong; the Collections button returns to
the group and collection that were shown when the screen was left). `.classic` is never a user choice; a mode forced by a flag change is not saved, one
the user picks is (even while some feature is off). The 8 combinations are tabled in .claude/plans/feature-toggle-audit.md and
run by `LibraryFeatureToggleTests.everyCombinationOfTheThreeFlags`. New file
browser entry points must check the flag (docs/15「ファイルブラウザ機能の ON/OFF」) — including `Window` scenes, which add
themselves to the Window menu unless `.commandsRemoved()` (the Auto Rename Settings window also closes itself when the
flag goes off). The favorites feature (hidden since improvement request 5) was **removed entirely on 2026-10-24** (user decision):
models, store, windows, settings, key bindings and the JSON section are gone; old stores lose the tables by lightweight
migration and old backup files' `favorites` is skipped. Design and the reasons are in `docs/14-library-collections.md`.
