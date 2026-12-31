---
paths:
  - "qooViewer/Views/FileBrowser/**"
  - "qooViewer/Services/FileBrowser/**"
  - "qooViewer/Services/FileBrowserThumbnails/**"
  - "qooViewer/ViewModels/FileBrowser*.swift"
  - "qooViewer/Models/BulkRename.swift"
  - "qooViewer/Models/FinderAliasName.swift"
  - "qooViewer/Models/FileDropPlan.swift"
  - "qooViewer/Models/FileBrowser*.swift"
  - "qooViewer/Services/SmartLibraryScanner.swift"
  - "qooViewer/Services/ShelfFolderResolver.swift"
---

**File browser**
- Read-only mode is ON by default, and refuses in `FileBrowserOperations`; the UI dims with the same predicate (`canOpen`, `canChange`, `canWriteInto`, `canPerform`).
- Never touch a folder the user has not entered in a TCC-protected place (`DirectoryProbe.protectedPrefixes`) or on a network volume; judge by path string and `FileSystem.volumes()`.
- Inline rename starts only through `FileBrowserNameEditing.canBegin`.
- Bulk rename and Make Alias copy Finder's measured rules: change them only against the real Finder. `URL.writeBookmarkData` overwrites: Make Alias creates its own file first (`PendingItem.createFile`).
- Context and File menus: Finder's items first, app items in groups at the end. A tree row has the same menu as that folder on the right; root rows dim cut, trash, rename, Quick Look and Edit Metadata. Option variants use `optionAlternate`.
- `BookThumbnailer` reads only the first image, never `BookLoader.load`.
- Volumes and mount points never open as a book. Opening a folder as a book asks `directlyContainsImageFile`, never `isSingleBookFolder`. Folders open in the browser; "Open as Book…" needs Option.
- Move or copy is decided only in `FileDropPlan` / `FileBrowserDropDecision`.
- `OpenWindowAction` is passed per call, never stored on `AppState`; a menu closure box's action is not named `perform(_:)`. Inside `.contextMenu` draw a disabled submenu as a disabled `Button`.
- When the way video pictures are made changes, bump `VideoThumbnailer.cacheVariant`, not `FileBrowserThumbnailKey.generation`.
- Cells ask for thumbnails again only when `FileBrowserThumbnailProvider.sourceKey` changes, never on the global `revision`.
- `FolderChangeWatcher` drops FSEvents' history replay. A tree row reloads only when what its children show changed (`ShownChild`).
- The tree row of the shown folder is filled from the right pane's listing; which side is newer is decided by read-start order (`takeReadTicket`).
- FSEvents reports resolved paths: map them with `FileBrowserTreeWatchPlan`, and never resolve links on a network volume.

Why, history, measurements: `.claude/notes/home-collections-file-browser.md`, `.claude/notes/efficiency-rules.md` — search it by name only when changing one of these rules or when one seems wrong.
