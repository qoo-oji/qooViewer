# ui-and-privacy-conventions

`.claude/rules/ui-and-privacy-conventions.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## User-started work that quitting would cut short is counted in RunningWorkRegistry
- **User-started work that quitting would cut short is counted in `RunningWorkRegistry`** (2026-09-26): `applicationShouldTerminate`
  asks before quitting while anything is counted (file-browser operations incl. queued ones, book / cover / saved-data export, saved-data
  import); the default button and Esc keep the app running. The only entry is `RunningWorkRegistry.start` (2027-01-01; until then four entries counted
  separately — a `SerialWork` flag, `saveLatest`, hand-written `begin()`/`end()` pairs and a StackNest-only list — and about 30 writes used none of them,
  so a fix in one place did not reach the others, requirement Q54). `current` is nil under tests. Destructive choices are never the default button, and a SwiftUI `.alert`
  without a `role: .cancel` button gets an automatic no-op "Cancel" — give the safe choice that role (docs/09「その他の小さな約束」).
## File-browser operation questions and reports are the exception
  **File-browser operation questions and reports are the exception** (2026-10-24, user decision "match Finder"): conflicts, locked
  items, too-long names, irreversible moves and run results are rows in one Finder-shaped window (`FileOperationPromptCenter`,
  `Views/FileBrowser/FileOperationPromptWindow.swift` — pixel-matched against Finder on macOS 27, no default button, Finder's own
  strings; a row is answered "Stop" when its owner window closes); only pre-start refusals and "Delete Immediately" stay `NSAlert`
  sheets (docs/15「操作の問い合わせ」).
## Every dialog follows docs/09「ダイアログとシートの作法」
  **Every dialog follows docs/09「ダイアログとシートの作法」** (2026-10-24, user decision): one-sentence titles that name the item in
  “…” (Japanese too — Finder's quotes; menus/toasts keep 「」), at most one explanatory sentence, Finder's own strings where Finder has the
  same dialog, Cancel left/Esc, irreversible actions red with **no default button**, OK-only alerts get an explicit display-language "OK",
  4+ choices use `ChoiceListSheet` (never `.confirmationDialog`, which drops the 4th button). Dialogs Finder also has (delete
  immediately, the three rename checks, paste into itself, protected folder, Home book not found, …) are Finder-style free dialogs
  via `WindowSheet.runAsFinderDialog` (`.critical` icon, app-modal like Finder) — pixel-matched against Finder except the badge.
## Save/open panels and confirmation alerts that belong to a window go through WindowSheet
  **Save/open panels and confirmation alerts that belong to a window go through `WindowSheet`** (2026-09-27): a sheet on that window
  (stacked on a SwiftUI sheet if one is up; a second panel on the same window beeps), app-modal only with no window or inside a popover.
  Never call `runModal()` directly except for app-wide prompts (startup store warnings, the quit confirmation, launch recovery, Open in
  New Window…), and never `beginSheet` a hand-built sheet window — use `WindowSheet.run(sheetWindow:for:)` (2026-10-04, the bulk rename
  sheet stalled the operation queue when its window was closed). Anything that awaits before opening a book takes an
  `BookOpening.Intent` **when it starts waiting** (`beginOpenIntent()`; `beginOpenIntentForAnyWindow()` when the window is chosen only
  after the wait; `openIntentWithoutClaiming()` for opens nobody asked for — side-panel pass-through, launch reopen, slideshow/export next book), checks
  `isStillWanted(_:)` after the wait and passes it to `open(…intent:)`: **the later request wins**, dropped results stay silent
  (2026-10-04 review R6-1 — the old `openRequestToken` let whichever wait finished first win). A book window's own first request takes
  the serial noted when the window was asked for (`BookWindowOpener.ExpectedWindow.intent`; RC-2), and opens into new tabs/windows are never cancelled by other opens (`PendingBookOpens`, RC-3). Other windows keep working during the sheet, so whatever runs after it re-checks feature flags, read-only mode and the open book.
  `close()` on a window with a sheet never calls the sheet's completion handler (measured), so `WindowSheet` ends its sheet with Cancel from
  `willClose` of every window under it (`CloseWatch`) — several close paths (single-tab red button, Close Window over background tabs, the
  slideshow's Close Tab) call `close()` without checking for sheets.
  Departures from macOS conventions found so far and whether each is deliberate: `.claude/plans/macos-conventions-audit-2026-09-26.md`.
## A wait the user can feel shows something
- **A wait the user can feel shows something** (2026-10-06 responsiveness audit, `.claude/plans/responsiveness-audit-2026-10-06.md`):
  anything that awaits before opening a book (probes, sibling search, drop pre-scan, collection/history/smart-library/editor-window checks, "Open in
  New Window…", launch reopen) shows the window's `BookLoadingOverlay` through `BookOpening.waitToOpen(in:_:intent:isEnabled:_:)` (2026-12-20; the one
  flow: card, check, then drop the answer if cancelled, superseded or the feature went off — pass the `Intent` only when it replaces this
  window's book; new-tab/window requests never drop each other and survive the asking window closing). The check itself is
  `StoredBookLocator.check` (off-main; gives up on a place only after 30 s without progress, `FileSystem.stallLimit`) and the reason it failed is `BookOpenFailure` (six reasons since 2026-12-21's `opensFromItsApp`, same words everywhere) — new entry points must too; tool windows use `PendingBookOpens` + `.pendingBookOpenIndicator`,
  lists that load use `DelayedProgressIndicator` (boxed on a paintable surface), the viewer shows its own page-wait spinner
  (`ViewerViewModel.isWaitingForPageImage`) and "This page can't be displayed." File-browser work queued per window shows its preparing
  stage and the queued count in the bar (`FileBrowserOperations.enqueue(title:)`). **Indicator delays are one value and one part, `WaitIndicator` (0.4 s), on `Task.after`
  (`DispatchQueue.main.asyncAfter` inside), never `Task.sleep`** (it does not fire while the cooperative pool is saturated — exactly when the wait is long). **SwiftData to-many
  relationships are attached/detached in bulk** (the row window does it per parent for `ChildRow` tables since 2026-12-15;
  `collection.items.append(contentsOf:)` / `removeAll(where:)` before deleting): setting
  `item.collection` or deleting one by one rewrote the inverse array each time (10k items: 7.9 s vs 0.8 s; ⌘Z of 1000/10k removals took
  110 s with the old per-item cache invalidation). Never build a book's URL with `URL(fileURLWithPath:)` without `isDirectory:` on the main
  actor — it lstat()s the path (swift-foundation); use `URL(filePath:)`.
## An entry point that refuses or fails says so
- **An entry point that refuses or fails says so** (2026-10-04 audit, group 1-6): at least a beep, normally a toast
  (`AppState.postViewerNotice`) or an alert with the reason; an enabled-looking item that silently returns is a bug (dim it with the
  action's own predicate instead). History entries are opened only through
  `RecentFilesStore.resolveForOpening(_:reportingTo:replacesBook:purpose:then:)`, which names why (`BookOpenFailure`) the same way at every entrance.
  Every other book known from a record (collections, smart library, side-panel tree, the open book's "Show in …") is found through
  `BookOpening.locate` (2026-12-27): it follows moves, connects unmounted shares, hands over the books found and names the first missing one —
  never act on a recorded path directly. A history row is removed only when the book is known to be gone (`BookOpenFailure.removesEntry`), never
  while counted work or a relocation is running (`RecentFilesStore.pendingMoves`).
## Deleting saved data the user made is undoable
- **Deleting saved data the user made is undoable** (2026-09-27): bookmarks, history, collections/libraries and removal from a
  collection go through `DataUndoStack` (per book window, `\.dataUndoStack`; tool windows use `ownsDataUndoStack()`), which snapshots
  the values before deleting and re-creates identical rows on ⌘Z — restoring what it can and listing what it could not, with the reason,
  in a sheet (`DataUndoOutcome.shortfalls` → `DataUndoShortfallSheet`; 2026-12-06), and follows books moved while it waits (`DataUndoStep.follow`; 2026-12-27). New user-facing deletions of saved data should do the same; files
  that cannot be rebuilt (collection covers) are removed only when the step leaves the stack (docs/09「その他の小さな約束」).
## Private windows record nothing; their write items are dimmed, never removed
- **Private windows record nothing; their write items are dimmed, never removed** (user decision 2026-09-23 — an item
  disappears only when the feature it uses is switched off). What a private window must not write is listed on
  `AppState.isPrivateWindow` (canonical; docs/06「シークレットウインドウとその場限りの本」). **Every write entry point of the windows
  (`Records.insert`/`update`, `ItemRecords.register`/`backfill`, `DocumentFolder.write`/`saveLatest`) takes a required `Recording`**
  (`.kept`/`.discarded`; 2026-12-16, requirement Q38) and writes nothing for `.discarded`; book traces pass `Recording.of(bookID:leavesNoRecord:)`
  (`leavesNoRecord` = the open-time `skipsPersistence`, plus the secret-folder list **at write time**) — windows `AppState.recording(forBookID:)`,
  the viewer `ViewerViewModel.recording` — and non-trace writes (collection rows, rules, folder settings) pass `.kept`; undo restores pass
  `.kept`. Do not add a "skip the write" guard in front; refusals, dimming and skipped work read the same `Recording`, and the menu bar
  dims with it. Tests pass their own secret folders with `Recording.$secretFoldersForTesting`. Windows that belong to no
  window (Edit Bookmarks & Layout, the Window menu can open it) take "the book being read" from
  `LaunchCoordinator.activeRecordableBookAppState`, never `activeBookAppState`; anything that loads a book on a private
  window's behalf (export, cover column) passes `cachesPageList: false`. A new persistence path joins that list and passes a `Recording` to the write entry point.
## Secret folders
- **Secret folders** (2026-10-03, `SecretFolderStore`; replaced the metadata-only "excluded folders", migrated once at launch):
  books at or under one leave no record in any window. Opened books get `MangaBook.isInSecretFolder` (snapshot at open) and so
  `leavesNoRecord` — the window itself keeps its original mode (history display, side panel, other books), only the shown book's
  writes stop; the appearance set and the title mark switch with the shown book (`ContentView.showsAsPrivate`). **Writes follow the
  list at write time** (`Recording.of`, decision A of 2026-12-16): a folder made secret while its book is shown stops recording at once and the
  write items dim (`AppState`, `BookLayoutEditorViewModel`, `SmartLibraryCatalog`, `MetadataGenerator` and the metadata editor observe the store's own
center `SecretFolderStore.changes` — `.default` for the app-wide list, a private one for test stores — passed in, never a global filter; 2026-12-17); no exceptions — Edit Bookmarks & Layout dims additions and edits
  (`BookLayoutEditorViewModel.canEdit`, deletions stay) and the saved-data import skips those books' bookmarks, layouts, metadata and
  reading states (`ImportSummary.secretFolderSkippedBookIDs`). Paths that write a book's path or contents **without opening it** pass
  `Recording.of` to the write entry point (`BookLoader.load`'s page-list cache — callers do not check again —, `PageLoader`'s disk caches,
  file-browser thumbnails, cover overrides) or, where the row is a collection's (always `.kept`) or a batch document, refuse by location with
  `SecretFolderStore.isSecretAppWide` (collection adds via `CollectionStore.makePendingItems`, cover extraction, smart library catalog,
  metadata generator corpus) — a new such path must do one of the two; both read `SecretFolderStore.currentAppWideMatcher` (the test's
`Recording.$secretFoldersForTesting` if set), and **a TaskLocal does not reach into `FileSystem`**, so code that judges inside `FileSystem` captures that
matcher before entering (video thumbnail warmer, scanner registration, `makePendingItems`; 2026-12-17); code that checks many books in a row builds
  one `SecretFolderStore.Matcher` and reuses it (per-call matching normalised every folder again: ~0.4 s per 50k books × 5 folders on the
  main actor, 2026-10-04 audit). The list lives in `qooViewer.secretFolders`
  (not `qooViewer.pref.*`: a settings reset must not silently restart recording) and joins the saved-data JSON with "Settings",
  import only adds. With "Always Open in a Private Window" on, secret books opened from a normal window are routed to a private
  one (tab / replace / new window): window-creating paths (`BookWindowOpener.open`) route
## before
  **before** creating a window (`BookWindowOpener.openSecretBookPrivatelyIfNeeded`), in-window opens post
  `BookOpening.privateRedirect` for `ContentView` — new entry points that open books must go through these. Until 2027-01-01 each book
  window's WindowGroup value was kept equal to the shown book because `openWindow(id:value:)` fronts any window with an equal value; now every
  request has its own id, so a request always makes a window, and `BookWindowOpener.open` alone prevents opening a book twice (loading ones included). docs/06「シークレットフォルダ」, .claude/plans/secret-folder-plan.md.
## Tooltips use .toolTip(_:) (Views/ToolTip.swift), never .help
- **Tooltips use `.toolTip(_:)` (`Views/ToolTip.swift`), never `.help`** (2026-12-23; check-api-bans COD-266): `.help` can stop appearing
  for the whole window (AppKit bug). Literals and `String.LocalizationValue` are translated, `String` values are shown as is; pass
  tooltip text between views as `String.LocalizationValue`, not `LocalizedStringKey`.
## A name that can be truncated shows its full text on hover
- **A name that can be truncated shows its full text on hover** (2026-10-12, after the side panel's folder browser left long
  file names unreadable): SwiftUI → `.toolTip(fullText)` (no expansion tooltips there, so always on); AppKit lists → the text field's
  `allowsExpansionToolTips = true` (`FileBrowserCellView` sets it for the file browser list/tree and the smart library list). Verified on
  device for the side panel and the file browser; exceptions (hit-testing-off overlays, pop-up menu labels) in docs/09「その他の小さな約束」.
## Anything drawn on a frosted-glass surface must handle the text outline
- **Anything drawn on a frosted-glass surface must handle the text outline.** The five surfaces
  (`PanelSurface`) let the user fill them with an arbitrary colour, so text and icons can end up the
  same colour as the panel and vanish. When you **add or change any UI on one of those surfaces**,
  decide what the new element does about the outline and do it in the same change:
  - bare text / bare icons → add `.panelOutlinedContent()` (or apply it to a container that holds
    nothing but text and icons)
  - a part with its own opaque background (search field, filled badge, selected mode button), or an
    image/thumbnail → leave it alone; an outline there looks wrong. **Check that the background is
    actually opaque before deciding this** — a faint ground such as `Color.secondary.opacity(0.15)`
    is not one, and the part vanishes with its contents (measured on the collection cover's format
    badge, 2026-09-10)
  - a region that has only a faint ground and no text of its own (a cover cell with no artwork yet) →
    `.panelOutlinedFrame(in:)`, which draws the same reversed-colour border as
    `.panelOutlinedAccent(in:)` but for a different reason: not "the state is lost", but "you cannot
    tell anything is there at all"
  - a native control whose silhouette smears (the page list's slider) → `.panelControlWell()` instead
  - something tinted with the accent colour whose *state* would be lost against a matching panel
    colour → `.panelOutlinedAccent(in:)`
  A selection or "current item" highlight takes its colour from `SelectionEmphasis` (accent only while the window is
  key — and, for AppKit lists, while that list is first responder — grey otherwise, as in macOS; 2026-09-19), never
  `Color.accentColor` directly; drop-target highlights and state colours stay accent (docs/15「選択の強調」).
## In a window that is not key, Home's bars and left panes are dimmed to 50% and its content is not
  **In a window that is not key, Home's bars and left panes are dimmed to 50% and its content is not** (Finder's split, user
  decision 2026-09-30): a new control row or left pane on Home gets `.dimsInInactiveWindow()` on its container
  (`unless:` while a drop target inside it is hovered); covers, captions, list rows and the path bar get nothing. Measured on
  macOS 27: only a `.sourceList` outline dims by itself (cells at 50%) — SwiftUI buttons, menus and text never do
  (docs/15「後ろのウインドウで薄くするもの」).
  Content inside a context menu, sheet, alert or popover needs nothing — macOS draws those opaquely
  and they are unaffected. Forgetting the call only means no outline appears (it never leaks onto the
  wrong part), so the failure is quiet: check it against a panel filled 100% with the text colour
  (light appearance + black, dark appearance + white) before calling the change done.
