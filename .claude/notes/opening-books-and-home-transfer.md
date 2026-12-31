# opening-books-and-home-transfer

`.claude/rules/opening-books-and-home-transfer.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Books opened from a collection or the smart library carry the list they came from
**Books opened from a collection or the smart library carry the list they came from** (`BookSequence` on
`BookOpenRequest.sequence` → `BookOpening.bookSequence`, 2026-09-22): next/previous book walks that snapshot (skipping missing
books, stopping at the ends; every check runs on `FileSystem` and a place that does not respond — `FileSystem.stallLimit` — stops the walk) instead of the folder siblings; opening a book any other way clears it (docs/04「隣の本」).
## A failed load never closes the book on screen
**A failed load never closes the book on screen** (2026-10-04 audit O-1, decision 2): `open(request:)` keeps it (`restoreState`) and toasts
the reason; next/previous book (siblings and sequences) skip non-picture EPUBs and try the next one (`BookStep`). Opens from an unfocused
menu or a tool window go to `LaunchCoordinator.frontmostContentAppStateForUnfocusedOpen()` (same privacy as a new window), never the
privacy-blind `frontmostContentAppState()`; tool windows resolve books known only from saved data with `StoredBookLocator` (off-main; places that do not respond answer `.notResponding`).
A page to land on travels in the request (`BookOpenRequest.initialPagePath`, a page key), never by waiting for the book and jumping (2026-12-27); "is this book already
open" compares places with `PlaceKey`, never path strings.
## Books leave Home by copy and drag
**Books leave Home by copy and drag** (collections and the smart library, 2026-09-23; `Views/Welcome/HomeBookTransfer.swift`):
the pasteboard gets the real file URLs; drags allow **copy only** (unlike the file browser, dropping on the same volume in Finder
must not move a shelved book). SwiftUI grids start an AppKit `beginDraggingSession` from a cell's `DragGesture` (`.onDrag`
carries one provider and cannot set the operation mask); collection books keep their bookmark's security scope open while
writing/dragging. A drop back onto the source window is refused (`HomeBookDragTracker`, asked by the
`fileURLDropTarget` in `ContentView.windowBody` at drop time — the URLs load asynchronously, after the source has ended). Items in one
feature that operate another (collections from the smart library/file browser, "Add to Smart Library Targets", "Show in File
Browser", Add to Collection from the viewer/side panel/menu bar/Edit Metadata window) disappear when the target feature is off
and re-check the flag after every await (.claude/plans/feature-toggle-audit.md, 2026-09-23 table; shared parts in
`Views/Welcome/CrossFeatureActions.swift`). Outside Home, collection names come from `HomeMenuDirectoryStore` and adding goes
through the `\.collectionAdding` environment value — never observe `CollectionStore` from the viewer or side panel (the side panel's
library tree draws from its own value copy, `SidePanelLibraryTreeModel`, which publishes only when the visible rows change; 2026-10-04).
