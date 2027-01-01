---
paths:
  - "qooViewer/Views/Welcome/*Scroll*.swift"
  - "qooViewer/Views/Welcome/HomeShelfGrid.swift"
  - "qooViewer/App/DebugControlPort.swift"
  - "qooViewer/Models/SmartGridSelection.swift"
  - "qooViewer/ViewModels/BookContentsBrowserState.swift"
  - "qooViewer/ViewModels/FileBrowserRequests.swift"
  - "qooViewer/ViewModels/SidePanelBrowserState.swift"
  - "qooViewer/ViewModels/SmartLibraryViewState.swift"
  - "qooViewer/ViewModels/WelcomeLibraryState.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserTreeView.swift"
  - "qooViewer/Views/SidePanelView.swift"
  - "qooViewer/Views/ThumbnailGridView.swift"
  - "qooViewer/Views/Welcome/CollectionDetailView.swift"
  - "qooViewer/Views/Welcome/CollectionGridView.swift"
  - "qooViewer/Views/Welcome/CollectionSidebar.swift"
  - "qooViewer/Views/Welcome/HomeScrollMemory.swift"
  - "qooViewer/Views/Welcome/HomeWheelScroll.swift"
  - "qooViewer/Views/Welcome/MarqueeSelection.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/SmartLibraryListView.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift"
  - "qooViewer/ViewModels/FileBrowserState.swift"
---

**Lists and scroll positions** (docs/15「移動の規則」)
- Home is torn down while a book is open: state that must survive lives on the per-window states (`HomeScrollMemory`). A SwiftUI list gets its starting offset when it is built, never scrolled afterwards.
- A marked item that is not fully visible is shown centered. Lists that follow the reader use `.keepCentered`; after a click in the list or a user scroll, "center if hidden". Arrow keys scroll minimally.
- New navigation entry points push `currentHistoryEntry()`, not a bare location.

Why, history, measurements: `.claude/notes/smart-library-and-inspector.md` — search it by name only when changing one of these rules or when one seems wrong.
