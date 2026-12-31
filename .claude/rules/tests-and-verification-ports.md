---
paths:
  - "qooViewerTests/**"
  - "scripts/test/**"
  - "scripts/fixtures/**"
  - "scripts/dev/qoo-debug-control.py"
---

Tests run inside the real app (TEST_HOST) with normal signing. How to run them: skill `run-tests`.

- Never touch shared state: open books with `FixtureBook.load`, build stores on `InMemoryLibrary`; no `UserDefaults.standard`, `*.shared` caches or the app's container.
- Never touch the real Trash: `FileOperationEnvironment.pseudoTrash`. Only `DisposableVolumeTrashTests` uses a disposable volume's own `.Trashes`.
- Whatever the app does by itself at startup is switched off under `RuntimeEnvironment.isRunningTests`.
- Wait for conditions, not time: `eventually` / `eventuallyHere` / `OneShotSignal.wait` with `TestPatience.condition`. Places that do not respond: `StallTesting`. Every `Task.sleep`/`Task.yield` carries `// 待ち: …`.
- Windows, sheets and alerts only through `TestWindows` (invisible).
- What a screen shows is tested on the real screen with `WindowHarness`. A changed screen condition, a new kind of book or a new surface adds a case to `BookWindowSurfaceTests` / `BookWindowBehaviorTests` / `HomeSurfaceTests` / `ToolSurfaceTests` / `ViewerActionSurfaceTests`.
- Before calling a CI failure "slow", look for a product race or an environment difference (`scripts/dev/ci-flaky-runs.py`).
- Disposable volumes: `scripts/test/test-volumes.sh`. Fixtures: `scripts/fixtures/build-fixtures.sh` (ledger `manifest.json`; golden = the `PageRef.sortKey` sequence).
- A static table that must be one per process is isolated by registering the test's own temporary folder, never by swapping the object. A process-wide registry tests must not join exposes `forCurrentProcess` (nil under tests).
- State checks on the real app: `DebugControlPort` before AX or screenshots.

Why, history, measurements: `.claude/notes/tests-and-verification-ports.md` — open only when changing one of these rules or when one seems wrong.
