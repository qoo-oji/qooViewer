---
paths:
  - "qooViewer/**/*StackNest*"
  - "StackNestConnector/**"
  - "qooViewerTests/**/*StackNest*"
  - "qooViewer/Models/{ItemRecord,MangaBook}.swift"
  - "qooViewer/Services/Identity/ItemRecords.swift"
  - "qooViewer/Services/Persistence/ItemRecordRow.swift"
  - "qooViewer/Services/{PageLoader,BookSourceFacts,StoredBookLocator,LibraryJSONSchema}.swift"
  - "qooViewer/Services/LibraryImportExport/**"
  - "qooViewer/ViewModels/{AppState,BookOpening,SidePanelBrowserState,ViewerViewModel}.swift"
  - "qooViewer/Views/{ViewerView,SidePanelView}.swift"
  - "qooViewer/App/MenuBar/{FileMenu,GoMenu}Commands.swift"
---

(docs/10「StackNest の本と通信」)
- The app never opens a socket: requests go through `StackNestConnectorURLProtocol` to `StackNestConnector.xpc`, and both sides accept only the shapes in `StackNestConnectorPolicy`.
- `StackNestViewerKit` is pinned with `exactVersion`; read the new version before moving it.
- Every waiter of a remote page goes through `PageLoader.awaitRemote`; never block `FileSystem` threads. Never add `?maxw=` to page requests.
- Features never branch on StackNest. They ask the book: `canBeReopened`, `hasRecordKey`, `fetchesPagesOnDemand`, `leavesPageImagesOffDisk`, `pageNamesShowFormat`, `handedOverBy`, `startPageKey`, `hasBrowsableLocation`, `canBeExported`, `entersHistory`.
- Records use the key `stacknest:<identity>` through the regular windows; it is not a file (`PlaceKey.pointsToFile`). A book without an identity records nothing.
- Metadata is not registered for keys that are not files.
- History keeps only books with a `reopenTicket`. The ticket is a secret: never export or log it. Reopening is for user actions only; a request from a private window stays private.
- The position is written back to StackNest except from private windows. The book opens at the reference's `startPage`.
- New folder-based UI checks `hasBrowsableLocation`. Each handed-over reference opens at once, never merged into a sequence.
- After a change, check every place a book appears: `.claude/skills/drive-app/references/stacknest.md`.

Why, history, measurements: `.claude/notes/stacknest-books.md` — open only when changing one of these rules or when one seems wrong.
