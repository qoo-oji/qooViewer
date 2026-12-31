---
paths:
  - "qooViewer/**/AutoRename*"
  - "qooViewer/**/AutoRename*/**"
---

<!-- CLAUDE.md の 456〜485 行目(2026-12-15 版)から原文のまま移した。公式の勧め(CLAUDE.md は 200 行未満)に従い、触るファイルに合わせて読み込まれるようにした。 -->

**Auto rename** (2026-09-15; `Models/AutoRename.swift`, `AutoRenameStore`, `Services/AutoRename/`, `Views/AutoRename/`; design and measurements in
`.claude/plans/auto-rename-study.md`) renames items under Favorite Locations by rules while the app runs, outside `FileBrowserOperations`: it is not
started under tests, pauses in read-only mode, never touches a target until its current contents are confirmed, waits for writes to settle
(this app's own unfinished-item date, Finder's `brok`/`MACS` marker; whole-tree snapshots for folders — renaming a folder mid-copy breaks Finder's copy), applies name rules to the
name without its registered extensions, and turns off only targets whose folder is gone on a volume with the same UUID. The context menu's links to existing features (create/add
to collection, Edit Metadata on a book outside any collection, Export Book without loading it first, Open With) are in
`FileBrowserLibraryActions.swift`; submenus whose contents vary are a `MenuNode` tree drawn by both the AppKit and
SwiftUI menus. "Show in File Browser" (next to every "Show in Finder") goes through `AppState.revealInFileBrowser` and, from
views, the `\.revealInFileBrowser` environment value, which holds `AppState` weakly; `OpenWindowAction` is passed per call and
never stored on `AppState`; its AppKit menu items carry closures in a box whose action must not be named
`perform(_:)` (it silently resolved to NSObject's `performSelector:`). Windows and tabs without a book are titled by
what they show (`WindowTitle`: current folder / library / collection). Back/forward also comes from trackpad flicks and
mouse side buttons (2026-09-21; `FileBrowserNavigationGestureMonitor`, a window-scoped local event monitor that consumes
nothing but the momentum of a flick that navigated; rules in `FileBrowserNavigationGesture`, docs/15). Drag and drop
decides move/copy in one place (`FileDropPlan` + `FileBrowserDropDecision`); the right pane is covered by a drop target that refuses
*as a target*, because a refused inner SwiftUI drop falls through to the window-wide "open book" drop target. Inside SwiftUI
`.contextMenu`, `.disabled` has no effect on a `Menu` (submenu), so a disabled submenu is drawn as a disabled `Button`; and the list/tree
override `hitTest` so a name field the table would refuse never becomes the hit view (AppKit skipped that check after a SwiftUI
context submenu closed). The icon view shows
book/image thumbnails via `FileBrowserThumbnailProvider` (one app-wide, in `AppStores`; `BookThumbnailer` reads only the first image,
never `BookLoader.load`; disk cache `FileBrowserThumbnailDiskCache`, on by default) and video thumbnails made directly with AVFoundation
(`AssetVideoThumbnailLoader`: registers Media Extensions such as QLVideo, which `QLThumbnailGenerator` cannot use), then through QuickLook (QLMedia),
then by `hev1` retagging (`VideoThumbnailLoading`; `FileBrowserVideoThumbnailWarmer` pre-makes the ones under favorite
locations, and is not connected under tests). QLMedia stretches every video format to the requested size, and QuickLook's own cache
answers a request with an earlier picture of the same long side, so the display aspect is read first (`VideoDimensionReader`) and a
returned picture of another aspect is resampled (2026-09-29); a change in how video pictures are made bumps
`VideoThumbnailer.cacheVariant`, never `FileBrowserThumbnailKey.generation`. Anything in the file browser that reads a folder the user has not entered
(tree triangles, thumbnails, the video warmer) must skip TCC-protected locations by path string alone
(`DirectoryProbe.protectedPrefixes`) and network volumes by `VolumeTable` (`FileSystem.volumes()`) — checking by touching them is itself what
raises the TCC dialog or blocks for 30 s (docs/15 「サンドボックスと TCC の約束」). Design in `docs/15-file-browser.md`,
remaining stages and the handoff in `.claude/plans/file-browser-plan.md`.
