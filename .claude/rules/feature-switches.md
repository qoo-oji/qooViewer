---
paths:
  - "qooViewer/App/**"
  - "qooViewer/Views/Welcome/CrossFeatureActions.swift"
  - "qooViewer/Services/AutoRename/**"
  - "qooViewer/App/AppStores.swift"
  - "qooViewer/App/DebugControlPort.swift"
  - "qooViewer/App/MenuBar/EditMenuCommands.swift"
  - "qooViewer/App/MenuBar/FileMenuCommands.swift"
  - "qooViewer/App/MenuBar/ViewMenuCommands.swift"
  - "qooViewer/App/QooViewerApp.swift"
  - "qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift"
  - "qooViewer/ViewModels/AppPreferences.swift"
  - "qooViewer/ViewModels/AppState.swift"
  - "qooViewer/ViewModels/FileBrowserReveal.swift"
  - "qooViewer/ViewModels/FileBrowserState.swift"
  - "qooViewer/ViewModels/SmartLibraryCatalog.swift"
  - "qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift"
  - "qooViewer/Views/ContentView.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserActions.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserTreeView.swift"
  - "qooViewer/Views/FileBrowserSettingsView.swift"
  - "qooViewer/Views/GeneralSettingsView.swift"
  - "qooViewer/Views/LibrarySettingsView.swift"
  - "qooViewer/Views/MetadataEditor/MetadataEditorView.swift"
  - "qooViewer/Views/SidePanelLibraryTreeSection.swift"
  - "qooViewer/Views/SidePanelView.swift"
  - "qooViewer/Views/ViewerView.swift"
  - "qooViewer/Views/Welcome/AddBooksPanel.swift"
  - "qooViewer/Views/Welcome/CollectionDetailView.swift"
  - "qooViewer/Views/Welcome/CollectionManagerWindow.swift"
  - "qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift"
  - "qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift"
  - "qooViewer/ViewModels/{WelcomeLibraryState,CollectionStore,HomeMenuDirectoryStore,SmartLibraryCatalog}.swift"
  - "qooViewer/Services/Collection{CoverExtractor,AutoFolderScanner}.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift"
---

**Feature switches** (docs/14「コレクション機能の ON/OFF」, docs/15「ファイルブラウザ機能の ON/OFF」)
- Flags: `libraryFeatureEnabled`, `fileBrowserFeatureEnabled`, `smartLibraryFeatureEnabled`. Home's layout is decided only in `WelcomeLibraryState.constrained`.
- New feature-only work checks its flag and is listed on `AppStores.init`; no `CollectionItem` fetch while the library is off. Following moves and saved-data import/export/cleanup keep running.
- Work in flight re-checks the flag after every await before writing or prompting; per-window copies are released when it goes off. Data is never deleted.
- Anything stoppable can restart: check cancellation and a generation number after every await, nil the cancelled `Task`s, and check "am I stopped" at every outside entry.
- New file browser entry points check the flag, `Window` scenes included (`.commandsRemoved()`).
- A mode forced by a flag is not saved; `.classic` is never a user choice. Mode changes go through `selectMode`.

**Home menu**
- `CollectionStore` stays out of `AppStores.allObjectWillChangePublishers`; the menu reads `HomeMenuDirectoryStore`. Sheets owned by a view go through `WelcomeLibraryState.menuRequest`.

Why, history, measurements: `.claude/notes/relocation-and-feature-switches.md` — search it by name only when changing one of these rules or when one seems wrong.
