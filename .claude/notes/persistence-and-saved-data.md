# persistence-and-saved-data

`.claude/rules/persistence-and-saved-data.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## SwiftData persistence
**SwiftData persistence**: `BookmarkStore`, `LayoutStore`, `BookMetadataStore`, and
`CollectionStore` (ViewModels/) all share a
single `ModelContext` owned by the row window's executor (`RecordExecutor`, a private serial queue; since stage 8, 2026-12-16 — before
that it was `QooViewerApp.modelContainer.mainContext`). The app uses no `mainContext`, `.modelContainer` or `.modelContext`; only the
container is created in App/QooViewerApp.swift and handed to `Records(container:)`. Do not create
additional/separate `ModelContext` instances for these models — a prior split-context design caused
silent update failures because SwiftData objects from one context don't affect another. **Saved-data rows go
through the row window `Records`** (`Services/Persistence/`, 2026-12-14, docs/06「行の窓口」; so far reading states,
bookmarks, the three layout tables, metadata and the three collection tables — `ReadingStateRow`, `BookmarkRow`, `BookLayoutRow`,
`PageLayoutRow`, `PageRotationRow`, `BookMetadataRow`, `LibraryRow`, `CollectionRow`, `CollectionItemRow`, since stage 6 the identity
records `ItemRecordRow`, used only by `ItemRecords`, which holds no `ModelContext`, and since stage 11 the three per-book lists `RecentBookRow`
(history), `CoverRedoRow` (books changed while the library feature is off) and `CorpusBookRow` (the metadata generator's corpus) — moved from
UserDefaults/corpus.json once at launch by `BookListMigration`, relocated by `BookRecordRelocator.apply`): features read and write value
rows by `RecordID`, never fetch or edit a moved table's `@Model` outside the window (its snapshot would go stale); rows are values, so a
row held across an operation does not see the change — re-read it by id (`collection(withID:)` …; tests `CollectionStore.current(_:)`); one per app (`AppStores.records`, views `\.records`, tests `InMemoryLibrary.records`). Saves run on the executor, never on main, and **writing and saving are paired inside the window**: every write entry point
queues one save for the end of the main-actor turn it ran in (10k writes in one turn = one save); features never call a save (`deferred:`,
`flush()`, stores' `save()`, `ItemRecords.save()`, the viewer's 0.4 s debounce and the executor's 15 s save were removed on 2026-12-16 —
user decision, because whether a write got saved could only be told by tracing every caller). A context off main never autosaves. **Rows of the four tables that own identity records (layout, bookmark, metadata, collection item — `OwnedRow`) are
created only with `Records.insert(_:anchors:)`**, which registers the book's record with the table's owner in the same call
(2026-12-16; per-site `register` calls had been missed by undo restores); the plain `insert(_:)` takes only `UnownedRow`. **Insert many rows of one book as one array** (`insert([…])`) — one call per page is quadratic in the book's pages (10,000 pages took 7–10 s until 2026-12-28). Only code that uses the result (the migrations that delete their source — drafts, `BookListMigration` — and the
cover-separation migration), app termination (`finishWritesBeforeTermination`; confirmed but still queued changes finish before it — `applicationShouldTerminate` waits for the `.save` work in `RunningWorkRegistry` with an alert that closes itself, no time limit. Until 2027-01-01 each feature wrote on a termination notice within 2 s, which had to be fixed feature by feature; half-typed values are not written, because AppKit closes the open windows after `applicationWillTerminate` and a write there may or may not reach the disk — measured 2027-01-01, user decision) and tests wait, with `waitForWrites()`; a migration
that deletes its source checks `allIfReadable`/`isReadable` first (2026-12-17 review). **Files the app keeps in its container** — settings.json, drafts.json, the smart-library catalog, the
replace-backup journal, the thumbnail/page-list/tile caches and the collection cover images — **go through the document window `DocumentFolder`**
(`Services/Persistence/Documents.swift`, stage 10, 2026-12-16; docs/06「文書の窓口」): features hold a folder (`DocumentFolder.<kind>`) and a
name or `DocumentRef`, never a container URL or `FileManager`; its operations are synchronous and run inside `FileSystem.run` (exceptions: only opening the store at launch — before it, the scheduled reset in
`performPendingStoreResetIfNeeded`, `RecordStoreFiles.removeOrphanedAuxiliaryStoreFiles` and the schema guard's `storeHashes` read; when it
fails, `storeFolderCannotBeWritten` and `deleteStoreFiles` — wrapped in `FileSystem.onCurrentThread`; an unwrapped call on main stops the Debug app outside tests, checked by CI's
control-port smoke. Since the file-system window's stage 1 (2026-12-17, Q41) the launch reads of rules/drafts, the corpus.json and
cover-separation migrations, the cache folders and the termination cleanup run off main, and their users wait for them:
`MetadataRulesStore.waitUntilLoaded`/`isLoaded`, `AppStores.launchPreparation`, `CollectionCoverExtractor.waitUntilPrepared`);
tests pass `DocumentFolder(testRoot:)`. Fetch and save failures can be injected with `Records(container:faults:)` / `InMemoryLibrary(faults:)`. Tests that build or read models directly go through
`InMemoryLibrary.storeContext` (`Records.withStoreContextForTesting`), never a context of their own on the library's container. Do not add
`@Attribute(.unique)` to these models — it previously caused data loss when inserting+saving in quick
succession on the same context (see comments in PageLoader-adjacent model files, e.g.
Models/PageLayoutOverride.swift / Models/BookLayoutSettings.swift, before touching uniqueness constraints).
`QooViewerApp.modelSchema`/`modelConfiguration` also has a user-facing recovery path if the store fails to
load (offers to delete and recreate) — keep new model types additive/lightweight-migration-friendly.
## Whenever a @Model changes (or QooViewerApp.modelTypes does), add a row to
**Whenever a `@Model` changes (or `QooViewerApp.modelTypes` does), add a row to
`StoreSchemaGuard.generations`** (`StoreSchemaGuardTests` fails otherwise) — and when a model is *removed*, also list its entity
name in `StoreSchemaGuard.retiredEntityNames`, or every upgraded store looks "written by a newer qooViewer" and the app warns at
launch (removing the favorites models did exactly that in a test run, 2026-10-24), and cover any new persisted
attribute with a save → close → reopen test on a disposable on-disk store (`DisposableStore` /
`StorePersistenceTests`) — in-memory stores never exercise reopening or migration. When the new attribute
lives on `BookLayoutSettings`, also decide whether the saved-data JSON exports it: a column that is
*not* exported must be listed in `BookLayoutSettings.holdsNonExportedData`, or an "overwrite" import
silently drops it (this is how collection covers were lost on overwrite imports until 2026-09-13). SwiftData silently
"migrates" a newer store down to an older model and drops the columns that model doesn't know; on
2026-09-11 launching the previous release did exactly that to 131 collection covers. Never run an older
build of the app (including a test host built from an old tag) against real data.
## Reading state
**Reading state** (`BookReadingState`, 2026-09-25): a book that "looks replaced" (`ContentFingerprint`: page count *before*
exclusions, plus mtime/size — folders are compared by page count only, their mtime moves with `.DS_Store`) restarts at the
first page but keeps its direction/display/scaling and every bookmark whose `pageKey` still exists; `persistState` writes the
display settings only when that viewer changed them (two viewers can hold the same row). These rules fixed 1.71's "reading
direction is not remembered"; `ReadingStateReplacementTests` / `FeatureTogglePersistenceTests` pin them.
## The saved-data JSON is a backup
**The saved-data JSON is a backup** (2026-09-23, the user's own workflow: that file plus the collection-cover
zip restores the environment, folder access permissions aside). So anything new the user creates that is
persisted — a SwiftData model, a `UserDefaults`-backed store, a settings file — must decide whether it joins
the export, and normally does (`QooLibraryExportFile`, `formatVersion` 7). Settings need no work: `SettingsBackup`
picks up every `qooViewer.pref.*` key by prefix, so a new preference is exported automatically; anything with
a different prefix must be added there. What is deliberately left out is security-scoped bookmarks (folder
permissions, the recent-books history, `*FolderBookmark*` keys — they mean nothing on another Mac) and whatever the app can rebuild by
itself (covers, thumbnails, the smart-library catalog). The import writes raw values, so **numeric preferences are clamped where they are
read** (`AppPreferences.storedDouble`; a `1e30` in a backup trapped `UInt64(…)` on every launch until 2026-09-23) and the import never lowers
the two retention limits. Details in `docs/06-persistence.md` and
`docs/08-export-and-import.md`.
