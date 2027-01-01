---
paths:
  - "qooViewer/**/*SmartLibrary*.swift"
  - "qooViewer/Views/Welcome/SmartLibrary/**"
  - "qooViewer/Views/Welcome/*Cover*.swift"
  - "qooViewer/Models/SmartGridSelection.swift"
---

**Smart library** (docs/14「スマートライブラリ」)
- Shows only books under its own target folders, never those of other features.
- `SmartLibraryCatalog` works only while a pane is on screen, never writes metadata, and remembers only a finished scan. The restore checks `restoreEpoch` and the roots, never `generation`.
- When the feature is off, only `SmartLibraryStore.relocate` runs.
- A private window alone writes neither corpus rows nor `catalog.json`.
- Every grid cell keeps the same height. A book's own `coverCropAnchor` wins over the view's setting; every place that sets it offers the same four choices. Margins are never baked into covers.
- Tags are read only by the scan and by "Update Tags"; nil means "could not read" and matches no condition.

Why, history, measurements: `.claude/notes/smart-library-and-inspector.md` — search it by name only when changing one of these rules or when one seems wrong.
