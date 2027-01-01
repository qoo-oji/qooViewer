---
paths:
  - "qooViewer/Services/*.swift"
  - "qooViewer/Services/Archives/**"
  - "qooViewer/Services/FileBrowserThumbnails/**"
  - "qooViewer/Views/Export/**"
  - "qooViewer/Models/*{Page,Book,Layout,Rotation,Export}*.swift"
  - "qooViewer/ViewModels/*{Viewer,Export,Layout}*.swift"
  - "qooViewer/Views/{Viewer,ActualSize,Loupe,Thumbnail}*.swift"
---

**Reading**
- Open archives with `makeArchiveReader(kind:url:stagesWholeFile:)` and PDFs with `openPDFDocument(at:)`, never `ZipArchiveReader(url:)` / `CGPDFDocument(url)`.
- Only page-turning screens pass `stagesWholeFile: true`; covers, thumbnails and exports must not. A fill runs only while a `StagedFillLease` is held.
- `CentralDirectoryZipReader` answers exactly as ZIPFoundation except for the differences documented on the type. Values read from an archive are untrusted: no plain `a + b` or `Int64(x)`.
- unrar treats a read failure as the end: record it in `ReadFailureLog`.
- A new skip in `BookLoader` sets `context.tally.hasUnreadablePart`. An incomplete book gets no page-list cache, fingerprint, export or saved page order; nothing else special-cases it.
- Judge the format by name only with `MangaBook.sourceFileName`.

**Pages** (docs/04, docs/05)
- In `PageLoader`, archive and PDF handles stay on the actor; decoding never blocks it.
- Draw and measure PDF pages only with `PDFPageGeometry`. Exported images carry no orientation tag: turn the pixels (`OrientationBaking`).
- Anything that shows, measures or exports a page goes through `PageLoader` or passes `pageRotations`. `PageRotationOverride` replaces the file's own orientation.
- Whatever deliberately holds memory registers with `MemoryUsageRegistry`; registered images are `PagePixelBuffer`, with `didReadPixels` after reading a displayed one. Disk sizes are allocated bytes (`DiskFootprint`).

**EPUB/PDF layout is a seed**
- The file's direction and spreads are imported once (`LayoutStore.importSourceLayoutIfNeeded`); afterwards the DB decides and the user can change everything.
- Without an open viewer: override > unimported file hint > last shown `BookReadingState` > the "New Books" defaults.
- `hasEpubLayoutLock` is unused: neither read nor write it.

Why, history, measurements: `.claude/notes/book-loading-and-pages.md` — open only when changing one of these rules or when one seems wrong.
