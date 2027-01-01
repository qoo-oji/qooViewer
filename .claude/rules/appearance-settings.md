---
paths:
  - "qooViewer/Views/Settings/**"
  - "qooViewer/Views/*Settings*.swift"
  - "qooViewer/Views/WindowChrome.swift"
  - "qooViewer/ViewModels/AppPreferences.swift"
  - "qooViewer/ViewModels/AppearanceSettings.swift"
  - "qooViewer/ViewModels/Setting.swift"
  - "qooViewer/App/QooViewerApp.swift"
  - "qooViewer/Views/ContentView.swift"
---

**Appearance**
- A new setting is one `@Setting` in `AppearanceSettings` or `AppPreferences`, plus the tests' `mutateEvery…`.
- A scene that injects `preferences` also injects `preferences.appearance`.
- Light/dark and the title bar go through SwiftUI, never `NSWindow.appearance` or `titlebarAppearsTransparent`.

Why, history, measurements: `.claude/notes/windows-menus-appearance.md` — search it by name only when changing one of these rules or when one seems wrong.
