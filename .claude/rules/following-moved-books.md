---
paths:
  - "qooViewer/Services/Identity/**"
  - "qooViewer/Services/BookRelocation.swift"
  - "qooViewer/Services/LastUsedFolderMemory.swift"
  - "qooViewer/Services/ShelfFolderResolver.swift"
  - "qooViewer/Services/LibraryImportExport/**"
  - "qooViewer/Services/Persistence/{SavedSettings,Records,RecordRow}.swift"
  - "qooViewer/ViewModels/*{Store,Relocator,Sweeper,Bookmarks,Opening,Editor}*.swift"
  - "qooViewer/ViewModels/DataUndo/**"
  - "qooViewer/ViewModels/SmartLibraryCatalog.swift"
  - "qooViewer/ViewModels/CoverOverrideController.swift"
  - "qooViewer/ViewModels/BookExportViewModel.swift"
  - "qooViewer/App/AppStores.swift"
  - "qooViewer/Models/{SavedFolder,PageLayoutOverride,PageRotationOverride,Bookmark,BookReadingState,BookLayoutSettings}.swift"
  - "qooViewer/Views/MetadataEditor/MetadataWorkspace.swift"
  - "qooViewer/Services/SmartLibraryScanner.swift"
  - "qooViewer/Services/SiblingFinder.swift"
---

**Following moved books** (docs/06「移動・リネームへの追従」)
- A folder book's page keys are absolute paths. New page-keyed saved data joins `PageKeyRelocation`.
- A new folder setting joins `AppStores.relocateSettings(using:)` (a path-only one: `SavedSettings.relocatePath`), keeps `[SavedFolder]` and compares with `PlaceKey`. Stores never call `ItemRecords.rekey` themselves.
- Moves found outside the app go through `FoundMoves` → `AppStores.receiveFoundMoves` and `FileSystemChange.foundOutsideTheApp` (applied at once, never chained). In-app changes stay chained.
- "Replace" moves the old rows to the item's Trash path (`replacedIntoTrash`) and back on undo; only rows of an item not trashed are erased.
- "Is it there at this path" is `BookExistenceProbe.locateAtRecordedPath`; `ItemStatus.judge` follows the bookmark. Only `judge` decides whether a book's volume is disconnected; never skip by volume name first.
- What counts as a book is `ShelfFolderResolver.isBookEntry`. "Could not read" is never "not a book".
- Before using another feature's data, check that the provider guarantees identity, real books and freshness.

Why, history, measurements: `.claude/notes/relocation-and-feature-switches.md` — search it by name only when changing one of these rules or when one seems wrong.
