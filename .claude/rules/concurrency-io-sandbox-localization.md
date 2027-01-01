---
paths:
  - "qooViewer/**/*.swift"
  - "qooViewer/Resources/Localizable.xcstrings"
---

**Concurrency and file I/O**
- Default isolation is `MainActor`; mark code used off main `nonisolated`.
- CI also builds with Xcode 26.6 and 26.3: wrap newer API in `#if compiler(…)`; never return SwiftUI types such as `WindowPlacement` out of `MainActor.assumeIsolated`.
- Silence `#ImplicitStrongCapture` by capturing `[weak x]` on the outer closure too, never by dropping the inner `weak`.
- Blocking file I/O goes through `FileSystem.run`, never `Task.detached`, never on main, local volumes and the container included. Inside it `Task.isCancelled` is always false: check `Cancellation.isRequestedInCurrentScope`. A TaskLocal does not reach into it.
- Places that may not respond: `FileSystem.each` / `read(at:)` / `ReadTurns` (docs/03). `nil` means "did not respond", never "missing": keep the last state, erase nothing. Background work passes `urgency: .soon`. No per-feature time limits.
- One-at-a-time ordered work goes through `SerialWork`; `counting: .save` when it writes a change the user confirmed.
- Code that rebuilds a `MangaBook` carries `sourceFacts`; book-less writes take `BookRowAnchors` built on `FileSystem`.
- Build URLs with `URL(filePath:)`; `URL(fileURLWithPath:)` without `isDirectory:` stats the path.

**Sandbox** (docs/10)
- Opening one file grants only that file; siblings need `FolderAccessStore`.
- Resolve bookmarks only with `FileAccess.resolveBookmark`; only explicit user actions on a book pass `.userOpen`. A failed resolution is not "missing": check `FileSystem.volumes()`.

**Localization**
- Strings built in code: `Locale.text(_:)` with `preferences.effectiveLocale`, `@Environment(\.locale)` or `AppLanguage.currentLocale`; menu-bar strings `AppLanguage.menuBarLocale`. Never `String(localized:locale:)`.
- Apply `.environment(\.locale, …)` to each window's content view. Window titles are such `String`s, never `Text(key)`.

**Ports the tests rely on** (docs/02)
- New wiring goes through `AppStores.Dependencies`, not `isRunningTests`; disk caches are injected as `BookDiskCaches`, never read from `.shared` in loading code.
- Beep with `UserFeedback.beep()`. Read chosen URLs from `beginChoosing` / `chooseURLs`, never `panel.url(s)`.
- Viewer input decisions live in `ViewerInputRouter` / `ViewerWheelInput` / `ViewerScrollPlanner`.

Why, history, measurements: `.claude/notes/concurrency-io-sandbox-localization.md` — open only when changing one of these rules or when one seems wrong.
