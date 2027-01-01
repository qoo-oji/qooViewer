# book-loading-and-pages

`.claude/rules/book-loading-and-pages.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Architecture

Standard MVVM layout: `App/`, `Models/`, `Services/`, `ViewModels/`, `Views/`, `Resources/`.

## Book loading pipeline
**Book loading pipeline**: `BookLoader.load(from:)` (Services/BookLoader.swift) dispatches on file type —
folder (recursive scan), archive (zip/rar/7z via the `ArchiveReading` protocol in
Services/Archives/ArchiveReading.swift), PDF (`CGPDFDocument`), or EPUB (`EpubStructureResolver` resolves the
package document's spine — EPUB is the only format where page order/spread hints come from the file
itself rather than filename sort). All of this runs off the main actor via `Task.detached`, since
scanning/extracting can be slow. The result is a `MangaBook` (Models/MangaBook.swift), whose `pages: [PageRef]`
array is mutable so the viewer can reorder/exclude pages live without reopening the book.

## A part that can't be read is skipped but not silent
**A part that can't be read is skipped but not silent** (2026-12-29): when a nested archive, PDF, EPUB or subfolder can't be read, the book
opens with the pages it has, `MangaBook.isIncomplete` is set and the viewer says so. Such a book is never a whole one: no page-list cache, no
fingerprint (so not "replaced"), no export, no saved
page order (`LayoutStore.setPageOrderOverride`), and saved-data import treats it as unreadable. Nothing else special-cases it (user decision: warn and
stay safe, no per-feature handling of rare cases) — a new skip in `BookLoader` sets `context.tally.hasUnreadablePart`. Decide a book's format by
name only through `MangaBook.sourceFileName` (nil for folders; a folder may be called `x.pdf`).

## Network volumes (2026-09-24/25)
**Network volumes (2026-09-24/25)**: archives and PDFs on a volume without `MNT_LOCAL` (`NetworkVolumeReading`, via
`VolumeTable`) are read through `StagedFileSource` — 64 KB blocks copied into a temp file (`TemporaryFileStore`), one large read
per missing run, read-ahead scaled by bytes actually read sequentially, and (for books opened in a page-turning screen — the viewer
and Edit Bookmarks & Layout pass `PageLoader(stagesWholeFile: true)`; covers, thumbnails and exports must not) the rest fetched in
the background **only while a `StagedFillLease` is held** — the reader/PDF provider holds it, so releasing the book stops the fill
(2026-09-27 audit: before that every cover extraction fetched whole books and nothing ever stopped a fill). The fill also stops below 1 GB
free, and a failed cache write falls back to the bytes read from the network. The switch is in one place: `makeArchiveReader(kind:url:stagesWholeFile:)` and
`openPDFDocument(at:)` — **new code that opens an archive or a PDF file must go through them**, never `ZipArchiveReader(url:)` /
`CGPDFDocument(url)` directly. zip uses `CentralDirectoryZipReader` — **local and nested zips too since 2026-10-25** (ZIPFoundation's
`Archive` scanned a file without an EOCD backwards byte by byte — ~100 s per 100 MB, uncancellable, reached by icon-view thumbnails — and
trapped on crafted ZIP64 values; `ZipArchiveReader` is now only the reference the tests diff against) (listing from the central directory only; kept answer-for-answer
identical to ZIPFoundation — `NetworkVolumeReadingTests` diffs every zip fixture; the three intended differences are documented on the
type — the EOCD search stops 22+65535 bytes from the end, because an unbounded search pulled a whole non-zip file over the network and
into memory, and an Info-ZIP Unicode Path extra field (0x7075, CRC-checked) wins over the guessed legacy encoding — a CP932 book whose only
Japanese was one katakana folder name was guessed as Windows-1254 for every page, 2026-11-13; values read from an archive are untrusted, never `a + b` / `Int64(x)` on them), rar/7z use the forks' positional-reader
entry points. unrar (built as a DLL) treats a read failure as the end of the archive, so `RarArchiveReader` records failures itself
(`ReadFailureLog`) — a silently shorter page list made the book "look replaced" and dropped bookmarks. Page keys are unchanged. Copies are not kept after use (user decision);
`StagedFileRegistry` shares one source per file and holds at most 4 unused ones for 30 s (each holds 2 fds). Hidden escape hatch
`qooViewer.pref.networkVolumeStagedReading = false`; tests mark their own folder with `NetworkVolumeReading.treatAsRemoteForTesting`.
unrar's error state is per thread in the fork (`ErrHandler` was process-wide: one thread's failure became another's result).
Study, measurements and decisions: `.claude/plans/network-volume-study.md`.

## Page image loading
**Page image loading**: `PageLoader` (Services/PageLoader.swift) is an `actor` per opened book. It owns
per-archive `ArchiveReading` readers and `CGPDFDocument`s, decodes images off-actor in background tasks,
dedups in-flight requests for the same page, limits concurrent full-size decodes (display requests
jump ahead of prefetches), and prefetches pages around the current index into three `PagePixelCache`s
(strict LRU with byte/count limits; full image / progress-bar thumbnail / grid thumbnail). When editing this file, preserve the actor-isolation
boundary: archive/PDF handles must stay actor-confined, but decoding must not block the actor.
## A PDF page is drawn and measured only through PDFPageGeometry
**A PDF page is drawn and measured only through `PDFPageGeometry`** (2026-11-23, after "some PDFs show upside down in qooViewer
but not in Finder": the viewer ignored `/Rotate` and drew the MediaBox): CropBox ∩ MediaBox, `/Rotate` normalized like PDFKit, sizes
after rotation — display, thumbnails, `pageSize`, the file browser icon and PDF export all agree with Finder. Exported page images
(EPUB/CBZ/single page) carry no orientation tag: pages with `/Rotate` and JPEGs with an EXIF orientation are re-encoded with the
pixels as the PDF shows them (user decision: never rely on the reader honouring EXIF; docs/04「PDF と EPUB」, docs/08).
The same goes for image files: CBZ/EPUB re-encode an image that carries an orientation tag with the pixels turned (same format,
no tag) and PDF export applies it with the CTM while resetting the JPEG's tag losslessly — `OrientationBaking`; page sizes
(`ImageDecoder.HeaderInfo`) are after orientation, and stored page sizes carry `pageSizesVersion`.
## The viewer's "Rotate Image" (2026-11-23) records PageRotationOverride
**The viewer's "Rotate Image" (2026-11-23) records `PageRotationOverride`** — the clockwise rotation of the raw pixels, which
*replaces* the file's EXIF orientation / `/Rotate` (user decision: the app's record is newer); it is applied only inside `PageLoader`
(`rotationOverrides`, cache keys via `cacheID(for:)`, sizes via `applyingRotationOverride`), so new code that shows, measures or exports a
page must go through `PageLoader` (or pass `pageRotations` like the exporters and `OverrideSnapshot`). It follows `PageLayoutOverride`'s
paths (relocation, discard/delete, JSON `rotations`); books that record nothing rotate in memory only, so the items are not dimmed there.
## Resource monitor
**Resource monitor** (`ResourceMonitorView`: the side panel's Resources mode, and on Home the inspector's Info / Resources switch,
2026-10-11) breaks memory and disk down by feature in foldable groups: **anything new that deliberately holds memory registers with
`MemoryUsageRegistry`** (`MemoryUsageRegistration`; every `PageLoader` takes a `memoryUsageRole`, lazy lists pass one to
`LazyCellImageBudget.ViewState`) or it lands in "Not broken down"; make registered images
with `PagePixelBuffer` and call `didReadPixels` after the app reads a displayed one (2026-12-24: pages shared with the display leave the
footprint, and a fresh `CGContext.makeImage()` is not in it either, so the subtraction went wrong); disk sizes — the monitor, the disk caches' trimming and Settings ▸ Cache
alike — are allocated bytes (`DiskFootprint`; network-volume copies are sparse). docs/05「リソースモニタと異常検出」.

## EPUB/PDF layout is a seed, not an authority
**EPUB/PDF layout is a seed, not an authority**: when a book carries `MangaBook.sourceLayoutHint` (page
progression direction / forced spread) or per-page spread hints, those are imported into the database
## once
**once**, the first time the book is opened (`LayoutStore.importSourceLayoutIfNeeded(for:)`, guarded by
`BookLayoutSettings.didImportSourceLayout`), and everything afterwards follows the DB. The user can freely
change reading direction / spread / per-page layout for EPUB and PDF just like any other format.
Priority is DB (`BookLayoutSettings` / `PageLayoutOverride`) > `BookReadingState`, with the file's own hint
used only as a fallback for pages the import didn't cover (see `ViewerViewModel.layoutHint(at:)`).
Places that decide a book's direction/spread without an open viewer (the export windows, the Edit Bookmarks & Layout window)
use the viewer's chain: override > file hint not yet imported (`didImportSourceLayout`) > the last shown `BookReadingState`
(`ReadingStates.lastShownDisplaySettings` — the viewer's toggles write only there when the book has no override) > the "New Books"
defaults in Settings ▸ Opening (2026-09-26; before that they skipped straight to the preference default).

This replaced an earlier design in which the file's declaration always won and the corresponding
toggles were locked and grayed out. `isReadingDirectionLocked`/`isDisplayModeLocked`/
`hasAuthoritativeSourceLayout` are gone; only `ViewerViewModel.isPageShiftLocked` remains, and it is
unrelated to EPUB — it grays out "shift by one page" while a spread with explicit per-page layout is on
screen. `BookLayoutSettings.hasEpubLayoutLock` is a leftover attribute, kept only to avoid a schema
migration; it is neither read nor written.
