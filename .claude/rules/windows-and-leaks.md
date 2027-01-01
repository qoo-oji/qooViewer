---
paths:
  - "qooViewer/Views/*.swift"
  - "qooViewer/Views/FileBrowser/*{View,Monitor,Parts,Watch}*.swift"
  - "qooViewer/Views/MetadataEditor/*{Table,View}*.swift"
  - "qooViewer/Views/AutoRename/*Window*.swift"
  - "qooViewer/Views/Export/*Window*.swift"
  - "qooViewer/Views/Welcome/{WelcomeView,HomeWheelScroll,CollectionManagerWindow,HomeBookTransfer}.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/SmartLibraryListView.swift"
  - "qooViewer/App/**"
  - "qooViewer/Services/BookWindowOpener.swift"
  - "qooViewer/Services/TabbedWindowCloseMenuRouter.swift"
  - "qooViewer/ViewModels/{AppState,EdgeReveal,FolderAccessStore,LaunchCoordinator,BookOpening}*.swift"
  - "qooViewer/Views/FileBrowser/**"
  - "qooViewer/Views/Welcome/SmartLibrary/**"
  - "qooViewer/Views/Settings/SettingsWindowResizabilityAccessor.swift"
---

**Leaks**
- Closures in viewer toolbar buttons, context menus, Toggles and dialogs go through `ViewerActionRelay`, never capture `ViewerView`. The same for `NSViewRepresentable` callbacks (clear in `dismantleNSView`), `NSTrackingArea` and gesture/hover closures.
- Verify with `.claude/skills/investigate/references/measuring.md`.

**Windows**
- Open book windows only with `BookWindowOpener.presentNewWindow`; never `.defaultWindowPlacement`. Tabs merge by privacy (`tabbingIdentifier`).
- Every window request carries its own id (`WindowContentRequest`); the window announces itself with it (`BookWindowOpener.windowDidArrive`). Never look for a new window by polling or with a time limit. A launch-by-open never uses the main window SwiftUI made.
- Show a book only through `AppState.currentBook`; never construct a `ViewerView` elsewhere.
- Edge bars and panels go through `EdgeReveal`: views only register a rule.
- New local monitors for clicks in book windows skip `WindowActivationClickFilter.shared.isActivationClick(event)`.
- A new auxiliary `Window` uses `.auxiliaryWindowPresence` → `setPresented(_:)`: re-read on reopen, drop temporary state on close.
- Until resolved, a folder grant reads as not granted: wait with `waitForPendingResolutions` or retry on `accessGained`.

Why, history, measurements: `.claude/notes/windows-menus-appearance.md` — search it by name only when changing one of these rules or when one seems wrong.
