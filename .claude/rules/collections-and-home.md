---
paths:
  - "qooViewer/Views/Welcome/*.swift"
  - "qooViewer/ViewModels/*Collection*.swift"
  - "qooViewer/ViewModels/WelcomeLibraryState.swift"
  - "qooViewer/ViewModels/HomeMenuDirectoryStore.swift"
  - "qooViewer/Models/Book{Collection,Library}*.swift"
  - "qooViewer/Models/CollectionItem.swift"
  - "qooViewer/Services/Collection*.swift"
  - "qooViewer/Services/LibraryImportExport/CollectionsBackup.swift"
---

**Collections** (docs/14)
- UI names are "Collections" / "Collection Group"; code, preference and JSON names keep "library". The default group is known only by `usesDefaultName`, never by its name.
- Covers are stored uncropped and are not a cache.
- A synced collection (`isSynced`) takes no manual adds or removes: `syncedAddRefusal` / `syncedRemoveRefusal`. Sync only adds; every removal goes through the review list and removes only the registration, never the book's saved data. Judge the folder with `ItemStatus.judgeFolder`; trashed counts as deleted.
- Set an auto-add folder only with `AutoFolder.canonical`.

**Home**
- Clicks, selection and keys are the same on every grid (`GridSelection`, `HomeGridInteraction`). No edit mode, no top bar, no non-folder location in the file browser.
- A drop's meaning is where it lands: the centre opens, a collection row adds (never moves), the header or list background creates.

Why, history, measurements: `.claude/notes/home-collections-file-browser.md` — search it by name only when changing one of these rules or when one seems wrong.
