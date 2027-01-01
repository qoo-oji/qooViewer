# windows-menus-appearance

`.claude/rules/windows-menus-appearance.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Menu bar ↔ viewer bridging
**Menu bar ↔ viewer bridging**: `AppState` (ViewModels/AppState.swift) is one-per-window and is exposed to
the menu bar via `FocusedValue` (see the `qooViewerAppStateReference`/`qooViewerMenuCheckmarkState` extension in
AppState.swift). **The menu bar holds window objects only weakly** (2026-10-25, measured with `leaks --traceTree`): the focused value is a
`FocusedAppStateReference` box, not the AppState, because menu closures capture the whole App struct and kept a closed window's AppState
until the next focus change; menu helper views keep per-window objects (`AppState`, `FileBrowserState`) in `weak var` and capture them
`[weak …]` — never a strong `let`, an `if let` local, or a `[x]` capture list in a menu closure. The active `ViewerView` registers its closures on `AppState.viewer` as one `ViewerBridge` (`performViewerAction`,
`jumpToBookmark`, `performLayoutStateChange`, etc.) on appear and clears them on disappear, using a
disposable UUID token (`activeViewerToken`) to resolve ordering races when switching books in the same
window. Menu checkmark/enabled state is pushed into `AppState` as plain `Equatable` value fields (not read
off the `ViewerViewModel` class reference) because `FocusedValue` change detection needs a value type.
## Everything a menu-bar item reads goes into that value copy (MenuCheckmarkState), built from the post-MenuBarMenuGate
**Everything a menu-bar item reads goes into that value copy (`MenuCheckmarkState`), built from the post-`MenuBarMenuGate`
values** — a list read off `focusedAppState` needs at least a revision in the copy (and on its submenu's `.id`), or the
menu never rebuilds (2026-10-04, audit M-1); **a memo/copy key holds every input the predicate reads** (X-2); book-derived
values come from the shown book (`MenuCheckmarkState.shownBook` ← `ViewerHandoff.shown`, M-6), and the action branches on the same copy, not `currentBook` (R5-3); disabled submenus are drawn with
`MenuBarSubmenu` (`Menu` + `.disabled` leaves the parent looking clickable, X-1); a stale enabled item that the entrance
refuses beeps (FBA-5). **The one way to write that copy is `AppState.updateMenu { … }`** (2026-12-20; nested values, no per-item `@Published`),
and each menu is a `MenuBarCommands` type in `App/MenuBar/` that gets focused values through `MenuBarContext` — never read `@FocusedValue` inside a
`Commands` type. **What appears at a window edge (hidden toolbar / progress bar / side panel) goes through `EdgeReveal`**: views only register a
rule answering "is this point in the band"; waiting, yielding and hiding live there (docs/09「帯とパネルの自動表示」). docs/09「メニューバーの写しの決まり」.
## Closures in the viewer's toolbar buttons, context menu items, Toggle bindings and confirmation dialogs
**Closures in the viewer's toolbar buttons, context menu items, Toggle bindings and confirmation dialogs
must go through `ViewerActionRelay` (`relay.send { $0.perform(.x) }`), never capture `ViewerView`
directly.** SwiftUI hands those closures to AppKit objects that outlive the window, so a direct capture
kept each closed book window's AppState/ViewerViewModel/PageLoader/NSWindow alive (about 118 MB per close,
fixed 2026-09-13). Same rule for `NSViewRepresentable` callbacks (clear them in `dismantleNSView`) and
`NSTrackingArea(owner: self)`, and for `.gesture` / `.onContinuousHover` closures under `ViewerView` (SwiftUI's focus cache keeps the
removed view's responders; `ProgressBarView.pointerTracker`, 2026-12-20). Leaks here are silent — verify with `heap`/`footprint` as in
`.claude/skills/investigate/references/measuring.md`. Details in `docs/09-ui-and-windows.md`.
## A click that brings a book window forward only brings it forward
**A click that brings a book window forward only brings it forward** (2026-10-07, `WindowActivationClickFilter`; docs/09「ウインドウを
前に出すクリック」): a full-content shield overlay in ContentView takes that one press (judged by *main* window + app activation times,
never a dropped or rebuilt event — both were measured to leave the window non-key or the app inactive). New local monitors that act on
clicks in book windows must skip `WindowActivationClickFilter.shared.isActivationClick(event)` — the press still reaches every monitor.
## Windows and tabs (2026-09-27)
**Windows and tabs (2026-09-27)**: book windows' `tabbingIdentifier` is set by privacy, not by WindowGroup
(`ContentView.applyWindowLifecycle`), so main/normal/book windows merge and private ones never do. New windows get their
final frame *before* they appear: the one opener (`BookWindowOpener.presentNewWindow`; books, folders, Home via `openHome`, and the stand-in for
the primary window via `actsAsPrimaryWindow` — `QooViewerApp` had three copies until 2026-12-20) calls `BookWindowOpener.expectNewWindow` right before `openWindow`, and the
`didMove` (before it shows; the key notification comes too late while the app is in the background) and key-window notifications apply it (never `.defaultWindowPlacement`: such windows grow 32 pt on every full screen exit, 2026-12-20) — **new code that opens a
book window must go through it**, or it shows at 900×640 for ~70 ms first (the same notification also drops `.fullSizeContentView` — value-carrying opens were created 32 pt short — and a tab is revealed *before* `addTabbedWindow`, or the desktop shows through for a frame; the hide paths skip a window already tabbed with others — `BookWindowOpener.applyPlacement` — because the opener of that time could find and tab the window before SwiftUI showed it, and a later hide made the whole window vanish for the 1.5 s fallback, 2026-10-25; since 2027-01-01 the window announces itself with its request's id — `windowDidArrive` — and nothing polls or times out). A window made for a book draws the viewer ground, not Home, until that book loads (`ContentView.awaitsInitialBook`), and every launch hides SwiftUI's main window until it is known not to be a launch-by-open (`AppDelegate.applicationWillFinishLaunching`; the launch window therefore appears without the zoom animation). Transition glitches were measured frame by frame in `.claude/plans/transition-glitch-audit-2026-09-27.md`: `ContentView` builds the next book's `ViewerViewModel` *before* its `ViewerView` (`ViewerHandoff`) and keeps the old content up until the first spread decodes (≤300 ms), so a book is shown only through `AppState.currentBook` — never construct a `ViewerView` elsewhere; opening a collection book resolves its bookmark off-main (`BookOpening.waitToOpen` + `StoredBookLocator.check`, also the side panel) — new entry points must too; folder grants resolve in the background at launch, local ones too since 2026-12-17 (`FolderAccessStore.reloadInBackground`; until resolved a folder reads as *not granted*, never as granted — work that depends on it waits with `waitForPendingResolutions` or retries on `accessGained`), and `RecentFilesStore.recordInBackground` / `LastActiveBookStore.record` write asynchronously (tests await `waitForPendingRecords` / the returned task). The File menu's close items are AppKit's own (with
tabs it shows "Close Tab" ⌘W and "Close Window" ⇧⌘W itself; SwiftUI's `.saveItem` placement never reached them), and
`TabbedWindowCloseMenuRouter` only re-targets AppKit's "Close Window" so the multi-tab confirmation applies. Dock/Finder opens
arrive split by document type in several `application(_:open:)` calls, so `AppDelegate` merges calls within 1 s before opening,
and never opens a book into the main window SwiftUI created for a launch-by-open (its title stops updating; measured 2026-09-27). AX reports stale
names for these rebuilt items — read `NSApp.mainMenu` in-process instead.
## Auxiliary Window scenes keep their view @State and ViewModel after closing
**Auxiliary `Window` scenes keep their view `@State` and ViewModel after closing**, so each one re-reads its list and caches
when it reappears and drops temporary state (loaded file, results, selection, undo stack) when it closes, through
`.auxiliaryWindowPresence` → `setPresented(_:)` (2026-10-04; stale reopened windows let the user delete a book's data on an old
"missing" verdict) — a new auxiliary window must do the same (docs/03「補助ウインドウは開き直したら読み直す」).
## Selections follow what is shown
**Selections follow what is shown** (2026-10-04): every list prunes its selection whenever its order of ids changes
(`GridSelection.prune(to:)` — the shelf via `WelcomeLibraryState.showCollections`/`showItems`, the smart library via `pruneSelection`,
the Edit Metadata window on each filter; the one exception is the book whose Home inspector field has focus, kept listed and never hidden in a
group — `bookKeptWhileEditing` on both `WelcomeLibraryState` and `SmartLibraryViewState`), and delete/move/menu/inspector targets are built as **shown ∩ selected**
(`targetCollectionIDs`, `contextTargets`), re-intersected after a confirmation; a sheet is presented only while its target resolves,
and a fallback shown in place of a vanished target is written back to the state (before this, the trash and the Home menu deleted or
moved collections the window no longer showed). **Pages are matched by key** (`PageRef.sortKey` ↔ `Bookmark.pageKey`), never by
index: after anything that reorders/excludes pages, renumber with `BookmarkStore.resolveKeys(recording:)` (`renumberBookmarks`
when no viewer has the book), re-resolve an index from the key after a panel or confirmation, and key page-image caches by page id +
correction — a bookmark on an excluded page keeps its old index and otherwise shows on its neighbour (docs/14「選択の決まり」,
docs/07「ページの鍵」).

## Appearance settings come in two sets
**Appearance settings come in two sets** (2026-09-22): everything on Settings ▸ Appearance lives in
`AppearanceSettings` (ViewModels/AppearanceSettings.swift), not `AppPreferences` — `preferences.appearance` (normal
windows, the original keys) and `preferences.privateAppearance` (private windows, same keys + `.privateWindow`), switched by
`privateWindowsUseOwnAppearance` (default OFF). Views read `@EnvironmentObject var appearance: AppearanceSettings`: every
scene injects the normal set next to `preferences`, and `ContentView.body` overrides it with the window's own set, so a new
scene that injects `preferences` must inject `preferences.appearance` too (a missing environment object crashes). A new
setting is one `@Setting` declaration (key, default, range, the pane whose reset covers it) in `AppearanceSettings` or `AppPreferences` —
there is no other list to extend; add it to the tests' `mutateEvery…` (they name what you missed). Per-window light/dark and the title-bar color go through SwiftUI (`.preferredColorScheme`,
`.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)` in Views/WindowChrome.swift): setting `NSWindow.appearance` or
`titlebarAppearsTransparent` from AppKit is written back by SwiftUI on the next update (measured with KVO).
