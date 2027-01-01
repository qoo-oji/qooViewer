---
paths:
  - "qooViewer/Views/**"
  - "qooViewer/ViewModels/**"
  - "qooViewer/App/**"
  - "qooViewer/Services/BookWindowOpener.swift"
  - "qooViewer/Services/ChoosingPanel.swift"
  - "qooViewer/Services/RunningWorkRegistry.swift"
  - "qooViewer/Services/StoredBookLocator.swift"
---

**Dialogs and panels** (docs/09「ダイアログとシートの作法」)
- Save/open panels and confirmations of a window go through `WindowSheet`; hand-built sheet windows through `WindowSheet.run(sheetWindow:for:)`. `runModal()` only for app-wide prompts.
- Dialogs Finder also has: `WindowSheet.runAsFinderDialog` with Finder's strings. File-operation questions and results: rows in `FileOperationPromptCenter`; only refusals before the start and "Delete Immediately" are alerts.
- Titles are one sentence naming the item in “…”. Cancel left/Esc. An irreversible action is red and the dialog has no default button. A SwiftUI `.alert` gives the safe choice `role: .cancel`; OK-only alerts get an explicit "OK". 4+ choices: `ChoiceListSheet`, never `.confirmationDialog`.
- Other windows keep working during a sheet: re-check feature flags, read-only mode and the open book afterwards. Present a sheet only while its target resolves.

**Waiting and failing**
- Anything awaited before opening a book goes through `BookOpening.waitToOpen` (tool windows: `PendingBookOpens` + `.pendingBookOpenIndicator`). Take a `BookOpening.Intent` when the wait starts, check `isStillWanted` after it, pass it to `open(…intent:)`; the later request wins. Opens nobody asked for use `openIntentWithoutClaiming()`; new tabs and windows never cancel each other.
- Every screen finds a recorded book with `BookOpening.locate` (`.revealing` for show-only actions); a history entry goes through `RecentFilesStore.resolveForOpening`. Work without a user waiting uses `StoredBookLocator.materials` + `check`. Report with `BookOpenFailure`. Never act on a recorded path directly.
- Indicator delays: `WaitIndicator` on `Task.after`, never `Task.sleep`. Loading lists: `DelayedProgressIndicator`.
- An entry point that refuses or fails says so (beep, `postViewerNotice` or alert). Dim an item with the action's own predicate; never let an enabled item do nothing.
- Long user-started work runs inside `RunningWorkRegistry.start(.operation)`, the only way to be counted at quit.

**Saved data the user made**
- Deleting it is undoable through `DataUndoStack`; list what could not be restored. Files that cannot be rebuilt (covers) are removed only when the step leaves the stack.
- Remove a history row only when `BookOpenFailure.removesEntry`, never while counted work or a relocation runs.
- Attach and detach SwiftData to-many children in bulk, never one by one.

Why, history, measurements: `.claude/notes/ui-and-privacy-conventions.md` — search it by name only when changing one of these rules or when one seems wrong.
