---
paths:
  - "qooViewer/App/**"
  - "qooViewer/Models/*Menu*.swift"
  - "qooViewer/App/AppStores.swift"
  - "qooViewer/App/HomeMenuCommands.swift"
  - "qooViewer/App/MenuBar/EditMenuCommands.swift"
  - "qooViewer/App/MenuBar/FileMenuCommands.swift"
  - "qooViewer/App/MenuBar/GoMenuCommands.swift"
  - "qooViewer/App/MenuBar/MenuBarContext.swift"
  - "qooViewer/App/MenuBar/ViewMenuCommands.swift"
  - "qooViewer/App/QooViewerApp.swift"
  - "qooViewer/Models/HomeMenuState.swift"
  - "qooViewer/ViewModels/AppState.swift"
  - "qooViewer/ViewModels/BookOpening.swift"
  - "qooViewer/ViewModels/FileBrowserReveal.swift"
  - "qooViewer/ViewModels/FileBrowserState.swift"
  - "qooViewer/Views/ContentView.swift"
  - "qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift"
  - "qooViewer/Views/MenuNode.swift"
  - "qooViewer/Views/SidePanelView.swift"
  - "qooViewer/Views/ViewerView.swift"
---

**Menu bar** (docs/09「メニューバーの写しの決まり」)
- Everything an item reads is in `MenuCheckmarkState`, written only with `AppState.updateMenu { … }`; the action branches on the same copy. A memo key holds every input the predicate reads.
- Menus hold window objects only weakly: `weak var` and `[weak …]`, never a strong `let` or `[x]`.
- Get focused values through `MenuBarContext`, never `@FocusedValue` in a `Commands` type. Disabled submenus: `MenuBarSubmenu`.

Why, history, measurements: `.claude/notes/windows-menus-appearance.md` — search it by name only when changing one of these rules or when one seems wrong.
