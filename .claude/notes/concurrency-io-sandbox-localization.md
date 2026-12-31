# concurrency-io-sandbox-localization

`.claude/rules/concurrency-io-sandbox-localization.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Actor isolation gotcha
**Actor isolation gotcha**: this project targets Swift 6.2 with default actor isolation set to `MainActor`,
so any type/function not explicitly marked is implicitly main-actor-only. Code that must run off the main
actor (used from `PageLoader`, an actor, or from `BookLoader`'s detached tasks) is explicitly marked
`nonisolated` — see the top of Services/Archives/ArchiveReading.swift. Keep this in mind when adding new
free functions/types touched from those code paths. **Blocking file I/O goes through `FileSystem.run`, never `Task.detached`, and not on main** (Q41, 2026-12-17: even local volumes and the app container; the only exceptions are the steps that open the store at launch, wrapped in `FileSystem.onCurrentThread`): a hung
share (SMB 30 s, hard NFS forever) parks cooperative-pool threads until every async task in the app stalls (FileSystem's type comment;
the side panel listing, next/previous book and the book-contents root moved over 2026-09-27; `BookLoader.load`'s scan, the sibling list,
the viewer's TOC/metadata/ComicInfo imports, collection existence checks, drop classification, auto-folder scans and FSEvents stream
creation on 2026-10-06 — inside FileSystem `Task.isCancelled` is always false, so check `Cancellation.isRequestedInCurrentScope` /
`BookLoader.checkLoadCancellation()`) — **and never runs synchronously on
the main actor either** (decision 18 of the 2026-10-04 audit: e.g. `FolderAccessStore` matches grants by the path recorded in the
bookmark data and resolves only the one just added, instead of resolving every grant on main). **Saved-data rows get their
identifier, fingerprint and bookmark from `MangaBook.sourceFacts`** (`BookSourceFacts`, gathered on `FileSystem` when a book is opened or
loaded for editing/import, 2026-10-11) — code that rebuilds a `MangaBook` must carry `sourceFacts` (the viewer's `ViewerViewModel.init` once
dropped it and every layout/bookmark write queried the file on main), and book-less writes (cover choices, metadata) take
`BookRowAnchors` built on `FileSystem` (`anchors:`), never a URL to stat on main; the Debug build logs a fault when a write falls back to
querying the file (docs/06「行に添える手がかりはメインの外で」).

## Places that may not respond have one part, Services/FileSystem/StalledReads.swift
**Places that may not respond have one part, `Services/FileSystem/StalledReads.swift`** (2026-12-27; docs/03「応答しないかもしれない場所の読み取り」):
many items → `FileSystem.each(_:at:urgency:_:)`, one → `FileSystem.read(at:)`, never overlapping the same read → `ReadTurns` — no per-feature
time limits, "busy / once more" flags or generation counters. A `nil` answer means "did not respond", never "missing": keep the last known state
and erase nothing. Background work passes `urgency: .soon` (skips places with a stuck read); user actions read anyway.

## Work that must run one at a time, in the order asked, goes through SerialWork
**Work that must run one at a time, in the order asked, goes through `SerialWork`** (`Models/DelayedTask.swift`, 2026-12-30: `add` / `settle` / `isEmpty` /
`tasks` / `cancelAll`) — never a hand-kept "previous task" that the next one awaits (eleven places had their own).

## Sandboxing
**Sandboxing**: the app is (or is meant to be) sandboxed with user-selected read/write file access.
Directly opening a single archive/PDF file only grants access to that file, not sibling files in the same
folder — features like "open file in same folder" / "previous/next book" need the user to separately grant
folder access (`FolderAccessStore`, security-scoped bookmarks). Keep this constraint in mind for any
feature that reads files the user didn't explicitly pick. **Resolve bookmarks only through the window's `FileAccess.resolveBookmark`** (`BookmarkPurpose`; `BookmarkResolution` until 2026-12-17)
(2026-09-24): the default `.background` adds `.withoutMounting` + `.withoutUI`, because a plain `.withSecurityScope`
resolution mounts the volume — a powered-off NAS then shows macOS's "problem connecting to the server" dialog 30 s later,
and ejected disk images get re-attached. Only the user's explicit actions on a book (open, Show in Finder/File Browser, copy, add to a collection) pass `.userOpen`. An unmounted volume fails with the
same `NSFileNoSuchFileError` as a deleted file, so never read "missing" from a failed resolution alone — check the volume table (`FileSystem.volumes()`)
(docs/10「裏の解決は繋がっていないボリュームへ繋ぎに行かない」).

## Localization
**Localization**: `Resources/Localizable.xcstrings` is a String Catalog (English base + Japanese). The
in-app display language setting (`AppPreferences.displayLanguage`) is independent of the OS locale. SwiftUI
`Text` follows it via `.environment(\.locale, ...)`, applied to the *content view* of every window (a
scene-level `.environment` does not reach the window content). Strings built in code must use
`Locale.text(_:)` (Models/AppLanguage.swift) with `preferences.effectiveLocale`,
`@Environment(\.locale)`, or `AppLanguage.currentLocale` (for nonisolated services / pre-preferences code)
— Foundation's `String(localized:locale:)` only affects formatting and always picks the OS-language
translation. **Exception: menu-bar strings built in code use `AppLanguage.menuBarLocale`** (the launch language, like every
`LocalizedStringKey` item there) — the display language there mixed languages after a runtime switch (2026-10-04, audit M-7). Window titles must be passed as such Strings, never as `Text(key)` / `Window("key", id:)`.
The menu bar and system dialogs cannot be switched at runtime; the setting is also written to the app's
`AppleLanguages` so they follow from the next launch (`AppLanguage.applyAppleLanguagesOverride`).
