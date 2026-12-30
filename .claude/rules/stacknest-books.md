---
paths:
  - "qooViewer/**/*StackNest*"
  - "StackNestConnector/**"
  - "qooViewerTests/**/*StackNest*"
---

<!-- CLAUDE.md の 133〜152 行目(2026-12-15 版)から原文のまま移した。公式の勧め(CLAUDE.md は 200 行未満)に従い、触るファイルに合わせて読み込まれるようにした。 -->

**StackNest books** (`.stacknestbook` reference files, PR #1 + the 2026-10-18 review; docs/10「StackNest の本と通信」): pages come from
StackNest's book API on 127.0.0.1 through **StackNestViewerKit** (`exactVersion` 0.4.0 — a one-author package running inside the app;
move it only after reading the new version). **The app process never opens a socket**: the kit's sessions get `StackNestConnectorURLProtocol`
(`StackNestSessions.productionConfiguration`), which hands each request to the embedded XPC service `StackNestConnector.xpc` — the only
part with `network.client` (sandbox + client only, ATS `NSAllowsLocalNetworking` only; it reports a refused connection as `.cannotConnect` and every other loss as
`.unavailable`, because the kit resends a refused reopen request but not one that may have arrived, except right after launching StackNest itself) — and both sides accept only the fixed request
shapes in `StackNestConnectorPolicy`. Pages are awaited on the kit's async API behind the per-origin `StackNestRequestGate`, never by
blocking `FileSystem` threads; every waiter of a remote page (display included) goes through `PageLoader.awaitRemote`, so a fetch nobody
waits for any more is cancelled, and a page turn through a StackNest book shows only pages already downloaded while flipping and fetches the
landing spread first (both pages at display priority) — measured against a 300 ms-per-page fake StackNest, docs/10「ページ送りの待ち」; never
add `?maxw=` to page requests (StackNest's relay serves remote pages from its own disk cache only for the default width, so a smaller
thumbnail width goes to the remote library every time);
`check-release-app.sh` checks the service's entitlements and ATS. **Records go through the regular windows, keyed by StackNest's book identity**
(2026-12-21, Q46/Q47): a book whose manifest carries `bookIdentity` gets the record key `stacknest:<identity>` and keeps bookmarks, layouts,
rotations and reading state through `Recording` and the identity records like any file book; the key does not point to a file
(`PlaceKey.pointsToFile`), so `ItemStatus.judge` answers `.opensFromItsApp` without touching files, the list name lives in `ItemRecord.name`
(`ItemRecords.names(for:)`), and `KnownBooks` and the sweepers only see file keys. Features never branch on StackNest: they ask the book's
properties by reason (`canBeReopened`, `hasRecordKey`, `fetchesPagesOnDemand`, `leavesPageImagesOffDisk`, `pageNamesShowFormat`,
`handedOverBy`, `startPageKey`, `hasBrowsableLocation`) — only the loader, the reader dispatch in `PageLoader`, the viewer's write-back session
and those properties name StackNest. **History keeps only books whose reference carries a `reopenTicket`**
(2026-12-30, `MangaBook.entersHistory`; the ticket is a secret without expiry, stored in `ItemRecord.reopenTicket`, never exported or logged). Choosing
the row asks StackNest to hand the book over again (`StoredBookLocator.status(asksItsApp:)` → `StackNestSessions.reopen`, user actions only), and
the reference file that arrives in `application(_:open:)` goes back to the asker through `StackNestSessions.receives`, matched by ticket. Cancelling the wait or receiving the book cancels the
request; a book that still arrives later opens like any handed-over one, except that a request made for a private window stays private (`privateTickets`).
Last book, Return to Last Book, collections and book export stay off (`canBeReopened` / `canBeExported`); metadata is not registered for keys that do not point to a file (`ViewerViewModel.registersMetadata`). Page names come from the manifest (`requestsPageNames`; the connector policy allows only `manifest?pageNames=1`), mapped back
to numbers by `StackNestSessions.Book.pageNumber(ofEntry:)`; the names travel with the book (`MangaBook.stackNestPageNames`) and reach the
session through `StackNestSessions.book(opening:reference:)`, because the session that read the manifest can be released before the viewer starts. **A book without an identity (older StackNest) records nothing**
(`hasRecordKey` false → `leavesNoRecord`, same treatment as secret-folder books): it looks like a private window. Every StackNest book always
opens at the reference's `startPage`, is titled "(StackNest) …", and still writes the position back to StackNest except in private windows
(`ViewerViewModel.recordingRule` → `writesBackToStackNest`). It has no
folder (`MangaBook.hasBrowsableLocation` = false): previous/next book, same-folder files, Show in Finder/File Browser, folder access and
"Return to Last Book" are dimmed, and the side panel's folder browser keeps its layout but shows the reason in its list area — new
folder-based UI must check it. StackNest hands over a multi-selection one `NSWorkspace.open` per book and checks 15 s later that each token
was used, so reference files are never merged into a "next book" sequence: each opens at once, the 2nd and later as tabs
(`AppDelegate.application(_:open:)`). The saved-data JSON carries bookmark and layout rows of books it cannot load under their
record key (with `name` for non-file keys only).
