---
paths:
  - "qooViewer/Models/**"
  - "qooViewer/Services/Persistence/**"
  - "qooViewer/ViewModels/*Store*.swift"
  - "qooViewer/App/QooViewerApp.swift"
  - "qooViewer/App/AppStores*.swift"
  - "qooViewer/Services/LibraryImportExport/**"
  - "qooViewerTests/**/*{Store,Record,Persist,Import,Export,Schema}*.swift"
  - "qooViewer/ViewModels/{AppPreferences,AppearanceSettings,Setting,ViewerViewModel,ReadingStates}.swift"
  - "qooViewer/Services/Identity/ItemRecords.swift"
  - "qooViewer/Services/QooMeta/**"
---

**Rows** (docs/06「行の窓口」)
- One shared `ModelContext`, owned by `RecordExecutor`. No `mainContext`, `.modelContainer`, `.modelContext` or second context.
- Read and write value rows by `RecordID` through `Records`; never touch a table's `@Model` outside. A held row does not see later changes: re-read it.
- Features never call a save; each write queues its own. Wait with `waitForWrites()` only in code that uses the result, at termination and in tests. At quit, half-typed values and open drafts are dropped (`commitsBeforeClosing`); confirmed changes are waited for, never cut off by a time limit: a function that waits before it writes does both inside `RunningWorkRegistry.start(.save)`, never in a bare `Task` (`SerialWork(counting: .save)` and `saveLatest` do so themselves). Features never write on a termination notice; quit from code with `NSApp.terminateAfterCurrentWork()`.
- `OwnedRow` tables are created only with `Records.insert(_:anchors:)`. Insert many rows of one book as one array.
- Bookmark rows are written only by `BookmarkStore`, reading-state rows only by `ReadingStates`.
- Users of data loaded at launch wait for it (`MetadataRulesStore.waitUntilLoaded`, `CollectionCoverExtractor.waitUntilPrepared`).
- A migration that deletes its source checks `allIfReadable` / `isReadable` first.

**Files in the container** go through `DocumentFolder` inside `FileSystem.run` (docs/06「文書の窓口」); tests pass `DocumentFolder(testRoot:)`. Only opening the store at launch may use `FileSystem.onCurrentThread`.

**Models**
- No `@Attribute(.unique)`. Keep changes additive.
- Any change to a `@Model` or `QooViewerApp.modelTypes` adds a row to `StoreSchemaGuard.generations`; a removed model also goes in `retiredEntityNames`.
- Cover a new attribute with a save → close → reopen test on `DisposableStore`.
- A `BookLayoutSettings` column that is not exported is listed in `holdsNonExportedData`.
- Never run an older build against real data: it drops columns.

**Reading state**: a book that looks replaced restarts at page one but keeps its display settings and the bookmarks whose `pageKey` still exists. `persistState` writes display settings only when that viewer changed them.

**The saved-data JSON is a backup** (docs/08)
- Anything new the user creates joins the export; `qooViewer.pref.*` keys do so by themselves. Left out: security-scoped bookmarks and whatever can be rebuilt.
- Clamp numeric preferences where they are read (`AppPreferences.storedDouble`); a bad value crashes every launch.
- Import never lowers the two retention limits, and only adds secret folders.

Why, history, measurements: `.claude/notes/persistence-and-saved-data.md` — open only when changing one of these rules or when one seems wrong.
