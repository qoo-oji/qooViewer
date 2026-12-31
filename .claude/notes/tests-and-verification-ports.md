# tests-and-verification-ports

`.claude/rules/tests-and-verification-ports.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Build & run

This is a GUI app, verified by building and running it in Xcode. There is a unit test target
(`qooViewerTests`, Swift Testing) covering the UI-free pipeline: page ordering and filename
classification, the archive-reader → `BookLoader` → `PageRef` path, EPUB/PDF structure resolution, the
export round-trip (`CbzExporter`/`EpubExporter`/`PDFExporter` → read back), and the saved-data import
path (`LibraryImportExportService.apply` / `LayoutStore.importSourceLayoutIfNeeded`) on an
in-memory SwiftData container the test builds itself (`qooViewerTests/Support/InMemoryLibrary.swift`),
driven by small book fixtures in `qooViewerTests/Fixtures/` (ledger: `manifest.json`; golden = the
`PageRef.sortKey` sequence, i.e. the DB page keys) plus in-test builders in `qooViewerTests/Support/`.
The file-operation engine for the file browser (`Services/FileOperations/`, `ViewModels/FileCommands/`) is also
covered, partly on disposable disk-image volumes that the scheme's Test pre-/post-action attaches with
`scripts/test/test-volumes.sh` — the sandboxed test host cannot run `hdiutil` itself (tests fail, not skip, when the
volumes are missing; run the script by hand if you test outside the scheme). Tests never touch the real Trash
(`FileOperationEnvironment.pseudoTrash`) — one exception (2026-12-18, user decision): `DisposableVolumeTrashTests` sends items
that live on a disposable volume to that volume's own `.Trashes`, through a `live` environment confined to the volume (it refuses
anything outside), and removes what it sent; nothing reaches `~/.Trash`. Tests run inside the real app (TEST_HOST) — its window and startup code really run, so anything the app would do on
its own that touches shared state or makes noise is switched off under `RuntimeEnvironment.isRunningTests` (the welcome
screen starts on the bookshelf instead of listing the real home folder, file-operation sounds are silent); the window
still shows a spinning cursor while main-actor tests run, which is expected. Tests must never touch shared state — open books through
`FixtureBook.load` (`cachesPageList: false`), build stores on `InMemoryLibrary`'s own container, never
`UserDefaults.standard` / `*.shared` caches / `QooViewerApp.modelContainer.mainContext`. **Tests wait for conditions, not time**
(2026-10-25 CI audit; docs/02「テストの待ち方」): use `eventually` / `eventuallyHere` / `OneShotSignal.wait` with the shared deadline
`TestPatience.condition` (never a shorter one — CI's 3-vCPU VMs ran 8 tests at a time and short deadlines failed correct tests), places that do not
respond and the clock that gives up on them with `StallTesting` (`FileSystem.$stalling`), and every
`Task.sleep`/`Task.yield` in a test carries a `// 待ち: …` reason (`scripts/ci/check-test-waits.sh`). **Test windows, sheets and alerts
are created invisible with `TestWindows`** (`qooViewerTests/Support/TestWindows.swift`: alpha 0, no mouse events; 2026-10-25, docs/02
「テストのウインドウ」) — a window a test orders front shows on the user's screen for as long as the parallel run keeps it, and the local
dialog watcher mistook one for a real dialog; `scripts/ci/check-test-windows.sh` refuses `NSWindow(`/`NSPanel(`/`NSAlert(`/`orderFront`
elsewhere in tests. **What a screen shows is tested on the real screen** (2026-12-28; docs/02「画面を組み立てる試験」): `WindowHarness`
builds the real `ContentView` or a tool window's content in an invisible window and reads its accessibility tree
(`screen()`, `waitForTexts`, `press`; on main only). A part's own tests never see how a screen uses it (a condition in `ContentView` hid the side panel's
lower half for StackNest books while every part test passed): when a change touches a screen's condition, a new kind of book or a new
surface, add the case to `BookWindowSurfaceTests` / `BookWindowBehaviorTests` / `HomeSurfaceTests` / `ToolSurfaceTests` / `ViewerActionSurfaceTests`. Before calling a CI failure "slow", look
for a product race or a deterministic environment difference first; reruns that passed are listed by `scripts/dev/ci-flaky-runs.py`. Run tests locally with normal signing (no `CODE_SIGNING_ALLOWED=NO`: an unsigned test
host triggers a macOS removable-volume permission dialog on every launch). Fixture regeneration is
`scripts/fixtures/build-fixtures.sh` (local only; needs `7zz` and `rar`); details in
`docs/02-project-and-build.md`. Everything about the UI is still verified by running the app.
## Ports for verifying without the GUI (2026-10-11; docs/02「テストの口」, .claude/skills/drive-app/references/app-control.md)
**Ports for verifying without the GUI (2026-10-11; docs/02「テストの口」, `.claude/skills/drive-app/references/app-control.md`)** — keep new code reachable through them:
disk caches are injected as `BookDiskCaches` (`BookLoader.load(caches:)`, `PageLoader(diskCaches:)`, `ViewerViewModel(diskCaches:)` …; the
`cachesPageList`/`usesThumbnailDiskCache` flags keep their privacy meaning), never read `BookPageListCache.shared`/`ThumbnailDiskCache.shared`
directly in new loading code; `AppStores(dependencies:)` builds the composition root (`Dependencies.live()` in the app, `AppStoresHarness` in
tests) — new wiring goes through `Dependencies`, not `isRunningTests`. Two accepted exceptions (2026-10-18, PR #1 review): a table that
must be one per process because windows share it (`StackNestSessions`, `NetworkVolumeReading`) may stay static if tests isolate themselves by
registering only their own temporary folder (`useConfigurationForTesting(under:)`, `treatAsRemoteForTesting`) — never by swapping the whole
object; and a process-wide registry that tests must not join may expose `forCurrentProcess` (nil under tests: `MemoryUsageRegistry`,
the kit's `StackNestProgressRegistry` is passed instead — `ViewerViewModel(stackNestProgressRegistry:)`, `ViewerHarness` gives its own). Anything else new still goes through `Dependencies` or an injected parameter; **beep only through `UserFeedback.beep()`** (tests count it with
`UserFeedback.$recorder`); sheets/panels go through `WindowSheet` and **chosen URLs are read from `beginChoosing`/`chooseURLs`**, never
`panel.url(s)` (tests answer with `SheetScripting.$responder`); viewer input decisions live in `ViewerInputRouter`/`ViewerWheelInput`/
`ViewerScrollPlanner` (the view only executes). Debug builds carry `DebugControlPort` (`scripts/dev/qoo-debug-control.py`: state, menu tree,
open, perform, feature toggles, live instance counts) — prefer it to AX/screenshots for state checks; CI drives it in
`scripts/ci/smoke-control-port.py`.
