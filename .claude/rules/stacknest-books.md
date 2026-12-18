---
paths:
  - "qooViewer/**/*StackNest*"
  - "StackNestConnector/**"
  - "qooViewerTests/**/*StackNest*"
---

<!-- CLAUDE.md の 133〜152 行目(2026-12-15 版)から原文のまま移した。公式の勧め(CLAUDE.md は 200 行未満)に従い、触るファイルに合わせて読み込まれるようにした。 -->

**StackNest books** (`.stacknestbook` reference files, PR #1 + the 2026-10-18 review; docs/10「StackNest の本と通信」): pages come from
StackNest's book API on 127.0.0.1 through **StackNestViewerKit** (`exactVersion` 0.2.0 — a one-author package running inside the app;
move it only after reading the new version). **The app process never opens a socket**: the kit's sessions get `StackNestConnectorURLProtocol`
(`StackNestSessions.productionConfiguration`), which hands each request to the embedded XPC service `StackNestConnector.xpc` — the only
part with `network.client` (sandbox + client only, ATS `NSAllowsLocalNetworking` only) — and both sides accept only the fixed request
shapes in `StackNestConnectorPolicy`. Pages are awaited on the kit's async API behind the per-origin `StackNestRequestGate`, never by
blocking `FileSystem` threads; every waiter of a remote page (display included) goes through `PageLoader.awaitRemote`, so a fetch nobody
waits for any more is cancelled, and a page turn through a StackNest book shows only pages already downloaded while flipping and fetches the
landing spread first (both pages at display priority) — measured against a 300 ms-per-page fake StackNest, docs/10「ページ送りの待ち」; never
add `?maxw=` to page requests (StackNest's relay serves remote pages from its own disk cache only for the default width, so a smaller
thumbnail width goes to the remote library every time);
`check-release-app.sh` checks the service's entitlements and ATS. **A StackNest book records nothing**
(`MangaBook.leavesNoRecord`, same treatment as secret-folder books — the reference is rewritten on every open and qooViewer cannot tell
it is the same book): it always opens at the reference's `startPage`, looks like a private window, is titled "(StackNest) …", and still
writes the position back to StackNest except in private windows (`ViewerViewModel.recordingRule` → `writesBackToStackNest`). It has no
folder (`MangaBook.hasBrowsableLocation` = false): previous/next book, same-folder files, Show in Finder/File Browser, folder access and
"Return to Last Book" are dimmed, and the side panel's folder browser keeps its layout but shows the reason in its list area — new
folder-based UI must check it. StackNest hands over a multi-selection one `NSWorkspace.open` per book and checks 15 s later that each token
was used, so reference files are never merged into a "next book" sequence: each opens at once, the 2nd and later as tabs
(`AppDelegate.openStackNestReferences`). Saved-data import drops StackNest books in every category (`removingStackNestBooks`).
