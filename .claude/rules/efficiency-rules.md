---
paths:
  - "qooViewer/Views/**"
  - "qooViewer/ViewModels/**"
  - "qooViewer/Services/*Loader*.swift"
  - "qooViewer/Services/Persistence/**"
  - "qooViewer/Services/BookPageListCache.swift"
  - "qooViewer/Services/{ImageDecoder,ImageExporter,PagePixelBuffer}.swift"
---

- Per-window work that mirrors something runs only while on screen: hidden views mark themselves stale and catch up when shown.
- Only the store that wrote the rows posts the notification, with a `SavedDataChange`.
- UI or undo snapshots that hold bookIDs subscribe to `BookRelocationNotice`. Move a write target only on that notice, never on `FileSystemChangeCenter`.
- "The file had nothing" goes in `BookPageListCache.Entry.sourceProbe`, never in `didImportSourceMetadata`.
- Stores a big view only hands on or uses in actions come from `\.unobservedStores`; one whose value the body, a helper or a memo key reads stays subscribed.
- Lazy image lists hold `LazyCellImageBudget.ViewState`.
- A memo patched per row is told every ID the write touched, old IDs included.
- Read rar in archive order for whole-book scans (`PageLoader.beginWholeBookScan`).
- Images on screen are `PagePixelBuffer`; images saved, exported or computed on are `ImageDecoder.decode`'s `CGImage`.

Why, history, measurements: `.claude/notes/efficiency-rules.md` — search it by name only when changing one of these rules or when one seems wrong.
