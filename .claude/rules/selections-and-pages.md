---
paths:
  - "qooViewer/Views/BookmarkListView.swift"
  - "qooViewer/Views/{Viewer,Page,Thumbnail,SidePanel,BulkRenameBookmarks}*.swift"
  - "qooViewer/Views/MetadataEditor/**"
  - "qooViewer/Views/Welcome/*{Grid,Sidebar,Detail,Selection,Scroll}*.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/**"
  - "qooViewer/Views/FileBrowser/*{List,Icon,Tree}*.swift"
  - "qooViewer/ViewModels/{Viewer,Bookmark,BookLayoutEditor,Layout,WelcomeLibrary,SmartLibraryView,BookContents,SidePanelBrowser}*.swift"
  - "qooViewer/Models/{Bookmark,Page,Spread,ShownSelection,SmartGridSelection}*.swift"
  - "qooViewer/Services/{Page,EffectivePage}*.swift"
  - "qooViewer/Services/LibraryImportExport/**"
---

**Selections and pages** (docs/14「選択の決まり」, docs/07「ページの鍵」)
- Prune the selection whenever the shown ids change, except the book whose inspector field has focus (`bookKeptWhileEditing`). Targets are shown ∩ selected, re-intersected after a confirmation.
- Match pages by key, never by index. After reordering or excluding, renumber with `BookmarkStore.resolveKeys(recording:)`.

Why, history, measurements: `.claude/notes/windows-menus-appearance.md` — search it by name only when changing one of these rules or when one seems wrong.
