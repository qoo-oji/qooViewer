---
paths:
  - "qooViewer/ViewModels/AppState*.swift"
  - "qooViewer/ViewModels/BookOpening*.swift"
  - "qooViewer/App/**"
  - "qooViewer/Views/Welcome/HomeBookTransfer.swift"
  - "qooViewer/Views/Welcome/CrossFeatureActions.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/**"
  - "qooViewer/Views/Welcome/*Collection*.swift"
  - "qooViewer/Models/BookSequence.swift"
  - "qooViewer/Views/{ViewerView,SidePanelView,SidePanelLibraryTreeSection,BookmarkListView}.swift"
  - "qooViewer/ViewModels/LaunchCoordinator.swift"
  - "qooViewer/Services/BookWindowOpener.swift"
---

- Books opened from a collection or the smart library carry `BookSequence`; next/previous walks it (docs/04「隣の本」). Any other opening clears it.
- A failed load never closes the book on screen: keep it and toast the reason.
- Opens from an unfocused menu or tool window use `LaunchCoordinator.frontmostContentAppStateForUnfocusedOpen()`; books known only from saved data use `StoredBookLocator`.
- The page to land on travels in `BookOpenRequest.initialPagePath`. "Already open" compares with `PlaceKey`.
- Drags out of Home are copy only, started with `beginDraggingSession` (not `.onDrag`); a drop back on the source window is refused. Collection books keep their security scope open while writing or dragging.
- Items that operate another feature disappear when that feature is off and re-check the flag after every await.
- The viewer and side panel never observe `CollectionStore`: names come from `HomeMenuDirectoryStore`, adding goes through `\.collectionAdding`.

Why, history, measurements: `.claude/notes/opening-books-and-home-transfer.md` — open only when changing one of these rules or when one seems wrong.
