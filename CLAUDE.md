# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

qooViewer is a macOS 15+ manga/comic viewer app (SwiftUI + AppKit + SwiftData), inspired by cooViewer.
It supports folders, zip/cbz, rar/cbr, 7z/cb7, PDF, and EPUB (fixed-layout, image-based comic EPUB only).

## Build & run

This is a GUI app, verified by building and running it in Xcode. There is a unit test target
(`qooViewerTests`, Swift Testing) covering the UI-free pipeline: page ordering and filename
classification, the archive-reader → `BookLoader` → `PageRef` path, EPUB/PDF structure resolution, the
export round-trip (`CbzExporter`/`EpubExporter`/`PDFExporter` → read back), and the saved-data import
path (`LibraryImportExportService.apply` / `LayoutStore.importSourceLayoutIfNeeded`) on an
in-memory SwiftData container the test builds itself (`qooViewerTests/Support/InMemoryLibrary.swift`),
driven by small book fixtures in `qooViewerTests/Fixtures/` (ledger: `manifest.json`; golden = the
`PageRef.sortKey` sequence, i.e. the DB page keys) plus in-test builders in `qooViewerTests/Support/`.
The file-operation engine for the file browser (`Services/FileOperations/`, `ViewModels/FileCommands/`) is also
covered, partly on disposable disk-image volumes that the scheme's Test pre-/post-action attaches with
`scripts/test/test-volumes.sh` — the sandboxed test host cannot run `hdiutil` itself (tests fail, not skip, when the
volumes are missing; run the script by hand if you test outside the scheme). Tests never touch the real Trash
(`FileOperationEnvironment.pseudoTrash`). Tests run inside the real app (TEST_HOST) — its window and startup code really run, so anything the app would do on
its own that touches shared state or makes noise is switched off under `RuntimeEnvironment.isRunningTests` (the welcome
screen starts on the bookshelf instead of listing the real home folder, file-operation sounds are silent); the window
still shows a spinning cursor while main-actor tests run, which is expected. Tests must never touch shared state — open books through
`FixtureBook.load` (`cachesPageList: false`), build stores on `InMemoryLibrary`'s own container, never
`UserDefaults.standard` / `*.shared` caches / `QooViewerApp.modelContainer.mainContext`. **Tests wait for conditions, not time**
(2026-10-25 CI audit; docs/02「テストの待ち方」): use `eventually` / `eventuallyHere` / `OneShotSignal.wait` with the shared deadline
`TestPatience.condition` (never a shorter one — CI's 3-vCPU VMs ran 8 tests at a time and short deadlines failed correct tests), and every
`Task.sleep`/`Task.yield` in a test carries a `// 待ち: …` reason (`scripts/ci/check-test-waits.sh`). **Test windows, sheets and alerts
are created invisible with `TestWindows`** (`qooViewerTests/Support/TestWindows.swift`: alpha 0, no mouse events; 2026-10-25, docs/02
「テストのウインドウ」) — a window a test orders front shows on the user's screen for as long as the parallel run keeps it, and the local
dialog watcher mistook one for a real dialog; `scripts/ci/check-test-windows.sh` refuses `NSWindow(`/`NSPanel(`/`NSAlert(`/`orderFront`
elsewhere in tests. Before calling a CI failure "slow", look
for a product race or a deterministic environment difference first; reruns that passed are listed by `scripts/dev/ci-flaky-runs.py`. Run tests locally with normal signing (no `CODE_SIGNING_ALLOWED=NO`: an unsigned test
host triggers a macOS removable-volume permission dialog on every launch). Fixture regeneration is
`scripts/fixtures/build-fixtures.sh` (local only; needs `7zz` and `rar`); details in
`docs/02-project-and-build.md`. Everything about the UI is still verified by running the app.
**Ports for verifying without the GUI (2026-10-11; docs/02「テストの口」, docs/12)** — keep new code reachable through them:
disk caches are injected as `BookDiskCaches` (`BookLoader.load(caches:)`, `PageLoader(diskCaches:)`, `ViewerViewModel(diskCaches:)` …; the
`cachesPageList`/`usesThumbnailDiskCache` flags keep their privacy meaning), never read `BookPageListCache.shared`/`ThumbnailDiskCache.shared`
directly in new loading code; `AppStores(dependencies:)` builds the composition root (`Dependencies.live()` in the app, `AppStoresHarness` in
tests) — new wiring goes through `Dependencies`, not `isRunningTests`. Two accepted exceptions (2026-10-18, PR #1 review): a table that
must be one per process because windows share it (`StackNestSessions`, `NetworkVolumeReading`) may stay static if tests isolate themselves by
registering only their own temporary folder (`useConfigurationForTesting(under:)`, `treatAsRemoteForTesting`) — never by swapping the whole
object; and a process-wide registry that tests must not join may expose `forCurrentProcess` (nil under tests: `MemoryUsageRegistry`,
the kit's `StackNestProgressRegistry` is passed instead — `ViewerViewModel(stackNestProgressRegistry:)`, `ViewerHarness` gives its own). Anything else new still goes through `Dependencies` or an injected parameter; **beep only through `UserFeedback.beep()`** (tests count it with
`UserFeedback.$recorder`); sheets/panels go through `WindowSheet` and **chosen URLs are read from `beginChoosing`/`chooseURLs`**, never
`panel.url(s)` (tests answer with `SheetScripting.$responder`); viewer input decisions live in `ViewerInputRouter`/`ViewerWheelInput`/
`ViewerScrollPlanner` (the view only executes). Debug builds carry `DebugControlPort` (`scripts/dev/qoo-debug-control.py`: state, menu tree,
open, perform, feature toggles, live instance counts) — prefer it to AX/screenshots for state checks; CI drives it in
`scripts/ci/smoke-control-port.py`.

```bash
# Build (Debug)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug build

# Build (Release)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Release build

# Test (Debug; the tests are hosted in the app, so this builds the app too)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
  -destination 'platform=macOS' test
```

Normal development is done in Xcode (`Cmd+R`). **The Debug configuration uses its own bundle identifier
(`com.qooProject.qooViewer.debug`, shown as "qooViewer Debug")**, so a Debug build — and the test host —
has a separate sandbox container and never touches the everyday app's saved data; checks that need real
data go through the installed Release app. There is no SwiftLint/SwiftFormat config in this project —
do not assume one exists.

**Distribution builds are made with Xcode 27 (macOS 27 SDK)** — moved from Xcode 26.6 on 2026-09-16 because an app
linked against the macOS 26 SDK stops showing the current value on the Settings pop-ups when run on macOS 27 (an OS-side
problem in the old-SDK path, not this app's code; details in `docs/09-ui-and-windows.md`「環境設定」). Xcode 27 runs on
macOS 26.6+, and the macOS 15.0 deployment target is unchanged. **A `Menu`'s `label:` must hold exactly one `Text`** —
that old path extracts the first `Text` as the title instead of drawing the label, so the hidden `Text`s that reserved
the widest option's width made every Settings pop-up read "the first option"; the width measurement now sits outside the
`Menu` (`SettingsPicker.widthProbe`) and is applied on macOS 15 only — built with the macOS 27 SDK and run on macOS 27,
the label is drawn as-is, so the reserved width left short options stuck at the left of a wide button (2026-09-18). Linking against the macOS 27 SDK also hides menu item images by default
(ordinary images too, not just SF Symbols): the Open With app icons are forced visible (`NSMenuItem.showsImageOnMacOS27()`, wrapped in
`#if compiler(>=6.4)` because CI's Xcode 26.6 lacks the API — the macOS 26 SDK also leaves some SwiftUI types non-Sendable, e.g.
`WindowPlacement`, so never return one out of `MainActor.assumeIsolated`: a local Xcode 27 build passes and CI fails, 2026-09-27; `.labelStyle(.titleAndIcon)` in SwiftUI), and a two-axis `ScrollView`
now puts smaller content top-leading (the Actual Size window centers it itself). Swift 6.4 added `#ImplicitStrongCapture`, which flags a
`[weak x]` capture whose outer closure captures the same thing implicitly and strongly; silence it by making the outer
capture explicit and **weak** (`[weak x]` on the outer closure), never by dropping the inner `weak` — an explicit strong `[x]` on the
outer closure keeps `x` alive wherever that outer closure is stored (a menu's `ForEach` content kept a closed window's AppState,
2026-10-25).

**One known clean-build warning is left alone** (2026-10-24, user decision): `'StackNestViewerKit' is missing a dependency on
'StackNestViewerKitCore'` is a swift-build false positive for the package's dynamic variant (swiftlang/swift-build #1801). Do not "fix" it by
adding the kit's product to the test target — that puts a second copy of the kit in the test bundle and the StackNest tests fail on
mismatched `StackNestViewerError` types (docs/02「既知のビルド警告」).

CI is GitHub Actions (`.github/workflows/`): `build.yml` builds Debug and Release on `macos-26` with warnings
treated as errors (passed as `QOO_CI_WARNINGS_AS_ERRORS=YES`, routed through `Configurations/Shared.xcconfig`
so it reaches only the app target, not the SwiftPM dependencies), runs `qooViewerTests` in the Debug job
and validates what its export tests wrote (EPUBCheck + the ComicInfo v2.0 XSD, via
`scripts/ci/validate-exports.sh`) and drives the built Debug app through the control port (`scripts/ci/smoke-control-port.py`); a third job builds Debug, runs the tests and smoke-launches (and control-port-drives) the app on the
`xcode-27` runner (macOS 27 + Xcode 27; public preview, arm64 only — there is no `macos-27` runner and `macos-26`
carries no Xcode 27). `check.yml` runs
`scripts/ci/check-all.sh` — repository consistency checks (Team ID leak, Info.plist ↔ `imageExtensions`,
`MARKETING_VERSION` ↔ CHANGELOG ↔ tag, fork pins, line endings, docs links). **Run `scripts/ci/check-all.sh`
before committing**; it is the same script CI runs. The CI signing is ad-hoc and for verification only —
release zips are still built and signed locally. Details in `docs/02-project-and-build.md`.

Dependencies are Swift Package Manager (resolved automatically by Xcode/xcodebuild): ZIPFoundation (0.9.20),
and two forks maintained by the app's author, each pinned by branch **and** revision in `Package.resolved`:
`qoo-oji/SevenZip.swift` (`streaming-extract`) and `qoo-oji/Unrar.swift` (`memory-archive`). To move a fork
forward, push the fork, hand-edit the `revision` in `Package.resolved`, then run
`xcodebuild -resolvePackageDependencies`. What the forks change and why is in `docs/11-forked-dependencies.md`.
`UniversalCharsetDetection` was removed on 2026-09-01 (commit `5eaca7f`); zip filename encoding is now
detected archive-wide with Foundation (`EntryNameDecoder` in Services/ZipArchiveReader.swift).
**qooMeta** (`qoo-oji/qooMeta`, the author's own library, `upToNextMajorVersion` from 0.3.0; products QooMetaKit and
QooMetaRules) reads metadata from file names. Its core and bundled preset JSON are used **as shipped** so a qooMeta release
can be taken in unchanged — qooViewer keeps only the user's diff (`MetadataRulesStore`). Its `BookMetadata` clashes with the
app's `@Model BookMetadata`: use `typealias QMBookMetadata = QooMetaKit.BookMetadata`. `scripts/ci/check-package-pins.sh`
checks the pin (docs/11). **Third-party license texts ship inside the app** as `qooViewer/Resources/Credits.rtf` (shown by the standard
About panel; generated from the checkouts by `scripts/dev/build-credits.py`) — regenerate it whenever a dependency is added or its pin
moves, and add new packages (after checking their sources for bundled third-party code) to the script's `PACKAGES`;
`scripts/ci/check-credits.sh` fails otherwise (docs/11「ライセンス表記」).
**Sparkle** (`sparkle-project/Sparkle`, **`exactVersion` 2.10.1**, 2026-10-10) is the auto-updater (`Services/AppUpdater.swift`).
Security rests on one Ed25519 key (the app is not Developer ID signed, so there is no Apple-signing fallback): the Info.plist
requires `SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`, `SUSignedFeedFailureExpirationInterval = 0`, an HTTPS
`SUFeedURL` (pinned by the delegate; defaults' `SUFeedURL` is cleared) and a 32-byte `SUPublicEDKey`, and `UpdaterConfiguration`
refuses to start Sparkle if any of that is loosened — keep the plist, `UpdaterConfigurationTests` and
`scripts/release/check-release-app.sh` in step. The app itself still has **no network entitlement**: Sparkle's Downloader.xpc
fetches, Installer.xpc installs (Release-only `Configurations/qooViewer.entitlements` holds just the two mach-lookup names). Debug
never starts it (`QOO_UPDATER_ENABLED = NO`), nor do tests. `CURRENT_PROJECT_VERSION = $(MARKETING_VERSION)` because Sparkle compares
`CFBundleVersion`. The private key never enters the repo (login keychain, account `qooProject`); the trust model and the 2026-10-10 on-device
results are in docs/10「自動アップデート」, the on-device test procedure in docs/12.
**StackNest books** (`.stacknestbook` reference files, PR #1 + the 2026-10-18 review; docs/10「StackNest の本と通信」): pages come from
StackNest's book API on 127.0.0.1 through **StackNestViewerKit** (`exactVersion` 0.2.0 — a one-author package running inside the app;
move it only after reading the new version). **The app process never opens a socket**: the kit's sessions get `StackNestConnectorURLProtocol`
(`StackNestSessions.productionConfiguration`), which hands each request to the embedded XPC service `StackNestConnector.xpc` — the only
part with `network.client` (sandbox + client only, ATS `NSAllowsLocalNetworking` only) — and both sides accept only the fixed request
shapes in `StackNestConnectorPolicy`. Pages are awaited on the kit's async API behind the per-origin `StackNestRequestGate`, never by
blocking `FileIO` threads; every waiter of a remote page (display included) goes through `PageLoader.awaitRemote`, so a fetch nobody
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
**Releases may be delegated to Claude Code** ("vX.YY をリリースして"): follow docs/02「リリース」steps 1–6 exactly — `xcodebuild archive`
(= the author's Xcode Archive + Finder compress), `scripts/release/make-appcast.sh`, then **stop and show the author the version, notes,
zip SHA-256 and check results, and publish only after their go-ahead** (an update reaches users automatically), `gh release create … --latest`
with `qooViewer.zip` + `appcast.xml`, and finally `scripts/release/verify-published.sh`. Never re-upload the zip alone or edit appcast.xml.

## Architecture

Standard MVVM layout: `App/`, `Models/`, `Services/`, `ViewModels/`, `Views/`, `Resources/`.

**Book loading pipeline**: `BookLoader.load(from:)` (Services/BookLoader.swift) dispatches on file type —
folder (recursive scan), archive (zip/rar/7z via the `ArchiveReading` protocol in
Services/ArchiveReading.swift), PDF (`CGPDFDocument`), or EPUB (`EpubStructureResolver` resolves the
package document's spine — EPUB is the only format where page order/spread hints come from the file
itself rather than filename sort). All of this runs off the main actor via `Task.detached`, since
scanning/extracting can be slow. The result is a `MangaBook` (Models/MangaBook.swift), whose `pages: [PageRef]`
array is mutable so the viewer can reorder/exclude pages live without reopening the book.

**Network servers in the file browser tree (2026-10-25; docs/10「ネットワークのサーバとボリュームの接続」, docs/15)**: the tree's
"Network" group (setting `fileBrowserShowsNetwork`, default OFF — default ON would show the Local Network prompt to every updating user)
lists Bonjour `_smb._tcp` servers and mounts by NetFS **without Finder**. Browsing and the NetFS request live in the XPC service
`NetworkVolumeConnector.xpc` (sandbox + `network.client` only; the app process still has no network entitlement — a sandboxed process without it
gets `ServiceNotRunning` from mDNSResponder and EPERM from NetFS, measured). The service **must keep `JoinExistingSession`** in its Info.plist: in
its own audit session NetAuthSysAgent could neither read nor save keychain passwords (asked every time, `-25308`). It mounts only names it
currently sees (`NetworkVolumeConnectorPolicy`); auth and share choice are macOS's NetAuthAgent dialogs, which also report mount failures — never
add a second alert for those. Local Network denial arrives as `PolicyDenied` only when a browse starts, and a running browse never recovers when
access is turned back on, so `NetworkServerDirectory` re-browses on every app activation (at most every 3 s) and keeps the last list across tree
rebuilds. Unmount (eject on network/external volume rows) is `VolumeUnmounting` in the app (`FileManager.unmountVolume(.withoutUI)` works in the
sandbox) after releasing `StagedFileRegistry` holds; it refuses while a viewer has a book on the volume or `RunningWorkRegistry` has work. The eject
button sits inside the name cell: a button added to the `NSTableRowView` was invisible to accessibility. The context menu's "Eject “name”"
(tree rows and the right pane's Computer volumes, 2026-10-27) goes through the same `FileBrowserActions.ejectVolume`; whether a volume can be
unmounted is read with the volume list (`FileBrowserEntry.isUnmountable`).
**Network volumes (2026-09-24/25)**: archives and PDFs on a volume without `MNT_LOCAL` (`NetworkVolumeReading`, via
`MountTable`) are read through `StagedFileSource` — 64 KB blocks copied into a temp file (`TemporaryFileStore`), one large read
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
Study, measurements and decisions: `docs/plans/network-volume-study.md`.

**Page image loading**: `PageLoader` (Services/PageLoader.swift) is an `actor` per opened book. It owns
per-archive `ArchiveReading` readers and `CGPDFDocument`s, decodes images off-actor in background tasks,
dedups in-flight requests for the same page, limits concurrent full-size decodes (display requests
jump ahead of prefetches), and prefetches pages around the current index into three `PagePixelCache`s
(strict LRU with byte/count limits; full image / progress-bar thumbnail / grid thumbnail). When editing this file, preserve the actor-isolation
boundary: archive/PDF handles must stay actor-confined, but decoding must not block the actor.
**A PDF page is drawn and measured only through `PDFPageGeometry`** (2026-11-23, after "some PDFs show upside down in qooViewer
but not in Finder": the viewer ignored `/Rotate` and drew the MediaBox): CropBox ∩ MediaBox, `/Rotate` normalized like PDFKit, sizes
after rotation — display, thumbnails, `pageSize`, the file browser icon and PDF export all agree with Finder. Exported page images
(EPUB/CBZ/single page) carry no orientation tag: pages with `/Rotate` and JPEGs with an EXIF orientation are re-encoded with the
pixels as the PDF shows them (user decision: never rely on the reader honouring EXIF; docs/04「PDF と EPUB」, docs/08).
The same goes for image files: CBZ/EPUB re-encode an image that carries an orientation tag with the pixels turned (same format,
no tag) and PDF export applies it with the CTM while resetting the JPEG's tag losslessly — `OrientationBaking`; page sizes
(`ImageDecoder.HeaderInfo`) are after orientation, and stored page sizes carry `pageSizesVersion`.
**The viewer's "Rotate Image" (2026-11-23) records `PageRotationOverride`** — the clockwise rotation of the raw pixels, which
*replaces* the file's EXIF orientation / `/Rotate` (user decision: the app's record is newer); it is applied only inside `PageLoader`
(`rotationOverrides`, cache keys via `cacheID(for:)`, sizes via `applyingRotationOverride`), so new code that shows, measures or exports a
page must go through `PageLoader` (or pass `pageRotations` like the exporters and `OverrideSnapshot`). It follows `PageLayoutOverride`'s
paths (relocation, discard/delete, JSON `rotations`); books that record nothing rotate in memory only, so the items are not dimmed there.
**Resource monitor** (`ResourceMonitorView`: the side panel's Resources mode, and on Home the inspector's Info / Resources switch,
2026-10-11) breaks memory and disk down by feature in foldable groups: **anything new that deliberately holds memory registers with
`MemoryUsageRegistry`** (`MemoryUsageRegistration`; every `PageLoader` takes a `memoryUsageRole`, lazy lists pass one to
`LazyCellImageBudget.ViewState`) or it lands in "Not broken down"; disk sizes — the monitor, the disk caches' trimming and Settings ▸ Cache
alike — are allocated bytes (`DiskFootprint`; network-volume copies are sparse). docs/05「リソースモニタと異常検出」.

**Actor isolation gotcha**: this project targets Swift 6.2 with default actor isolation set to `MainActor`,
so any type/function not explicitly marked is implicitly main-actor-only. Code that must run off the main
actor (used from `PageLoader`, an actor, or from `BookLoader`'s detached tasks) is explicitly marked
`nonisolated` — see the top of Services/ArchiveReading.swift. Keep this in mind when adding new
free functions/types touched from those code paths. **Blocking file I/O goes through `FileIO`, never `Task.detached`**: a hung
share (SMB 30 s, hard NFS forever) parks cooperative-pool threads until every async task in the app stalls (FileIO's type comment;
the side panel listing, next/previous book and the book-contents root moved over 2026-09-27; `BookLoader.load`'s scan, the sibling list,
the viewer's TOC/metadata/ComicInfo imports, collection existence checks, drop classification, auto-folder scans and FSEvents stream
creation on 2026-10-06 — inside FileIO `Task.isCancelled` is always false, so check `Cancellation.isRequestedInCurrentScope` /
`BookLoader.checkLoadCancellation()`) — **and never runs synchronously on
the main actor either** (decision 18 of the 2026-10-04 audit: e.g. `FolderAccessStore` matches grants by the path recorded in the
bookmark data and resolves only the one just added, instead of resolving every grant on main). **Saved-data rows get their
identifier, fingerprint and bookmark from `MangaBook.sourceFacts`** (`BookSourceFacts`, gathered on `FileIO` when a book is opened or
loaded for editing/import, 2026-10-11) — code that rebuilds a `MangaBook` must carry `sourceFacts` (the viewer's `prepareBook` once
dropped it and every layout/bookmark write queried the file on main), and book-less writes (cover choices, metadata) take
`BookRowAnchors` built on `FileIO` (`anchors:`), never a URL to stat on main; the Debug build logs a fault when a write falls back to
querying the file (docs/06「行に添える手がかりはメインの外で」).

**SwiftData persistence**: `BookmarkStore`, `LayoutStore`, `BookMetadataStore`, and
`CollectionStore` (ViewModels/) all share a
single `ModelContext` (`QooViewerApp.modelContainer.mainContext`), constructed once in
App/QooViewerApp.swift and injected via `.environmentObject`/`.modelContext` everywhere. Do not create
additional/separate `ModelContext` instances for these models — a prior split-context design caused
silent update failures because SwiftData objects from one context don't affect another. **Saved-data rows go
through the row window `Records`** (`Services/Persistence/`, 2026-12-14, docs/06「行の窓口」; so far reading states,
bookmarks, the three layout tables and metadata — `ReadingStateRow`, `BookmarkRow`, `BookLayoutRow`, `PageLayoutRow`, `PageRotationRow`,
`BookMetadataRow`): features read and write value rows by `RecordID`, never fetch or edit a moved table's `@Model` outside the
window (its snapshot would go stale); one per app (`AppStores.records`, views `\.records`, tests `InMemoryLibrary.records`). A `deferred:`
write is not saved until the caller calls `flush()` (the window schedules no save; the viewer keeps its own 0.4 s one). Do not add
`@Attribute(.unique)` to these models — it previously caused data loss when inserting+saving in quick
succession on the same context (see comments in PageLoader-adjacent model files, e.g.
Models/PageLayoutOverride.swift / Models/BookLayoutSettings.swift, before touching uniqueness constraints).
`QooViewerApp.modelSchema`/`modelConfiguration` also has a user-facing recovery path if the store fails to
load (offers to delete and recreate) — keep new model types additive/lightweight-migration-friendly.
**Whenever a `@Model` changes (or `QooViewerApp.modelTypes` does), add a row to
`StoreSchemaGuard.generations`** (`StoreSchemaGuardTests` fails otherwise) — and when a model is *removed*, also list its entity
name in `StoreSchemaGuard.retiredEntityNames`, or every upgraded store looks "written by a newer qooViewer" and the app warns at
launch (removing the favorites models did exactly that in a test run, 2026-10-24), and cover any new persisted
attribute with a save → close → reopen test on a disposable on-disk store (`DisposableStore` /
`StorePersistenceTests`) — in-memory stores never exercise reopening or migration. When the new attribute
lives on `BookLayoutSettings`, also decide whether the saved-data JSON exports it: a column that is
*not* exported must be listed in `BookLayoutSettings.holdsNonExportedData`, or an "overwrite" import
silently drops it (this is how collection covers were lost on overwrite imports until 2026-09-13). SwiftData silently
"migrates" a newer store down to an older model and drops the columns that model doesn't know; on
2026-09-11 launching the previous release did exactly that to 131 collection covers. Never run an older
build of the app (including a test host built from an old tag) against real data.
**Reading state** (`BookReadingState`, 2026-09-25): a book that "looks replaced" (`ContentFingerprint`: page count *before*
exclusions, plus mtime/size — folders are compared by page count only, their mtime moves with `.DS_Store`) restarts at the
first page but keeps its direction/display/scaling and every bookmark whose `pageKey` still exists; `persistState` writes the
display settings only when that viewer changed them (two viewers can hold the same row). These rules fixed 1.71's "reading
direction is not remembered"; `ReadingStateReplacementTests` / `FeatureTogglePersistenceTests` pin them.
**Efficiency audit (2026-09-25; `docs/plans/efficiency-audit-2026-09-25.md`)**: per-window work that mirrors something only runs
while it is on screen — the side panel's folder browser (`SidePanelBrowserState.setVisible`; in the app it reads even its first listing
only once shown, `waitsUntilShown`) and book-contents browser
(`ContentView.isBookContentsPaneOnScreen`) only mark themselves stale while hidden and catch up when shown, the export window's
VM likewise (`setPresented`), the smart-library catalog counts per-screen clients (`activate(client:)`). Cells ask for thumbnails
again only when their `FileBrowserThumbnailProvider.sourceKey` changes, never on the provider's global `revision` alone.
`FolderChangeWatcher` drops FSEvents' history replay and its `HistoryDone` sentinel (2026-09-29: `FullHistory` replays events older than
`sinceWhen`, so every swap of watched folders — each expand/collapse in the file browser tree — reloaded the other open rows), and a tree
row reload calls `reloadItem` only when what its child rows show has changed (`ShownChild`). The tree row of the folder shown on the right is filled from the right pane's listing
(`FileBrowserState.loadedFolderListing` → `adoptPaneListing`), and a tree read that disagrees asks the pane to reload (`reloadForTree`) —
two independent reads with different refresh triggers put "Sort Subfolders Like the List" out of step by date (2026-10-10); which side is newer is
decided by read-start order (`takeReadTicket`, `LoadedFolderListing.treeAction`), never by which read finished first. FSEvents reports
symlink-resolved paths, so the tree maps them back to rows under linked roots through `FileBrowserTreeWatchPlan` (and dedupes watched folders by
resolved path; each root's spellings are resolved once and cached, link by link, stopping before any path on a network volume —
`resolvingSymlinksInPath` there blocked a FileIO thread on every watch update); Go to Folder moves to the on-disk spelling (`FileBrowserListing.onDiskSpelling`) so a typed `/volumes/x` matches the tree's rows. Store
notifications that concern particular books carry their IDs (`BookRelocationPlan.relocatedBookIDsUserInfoKey`,
`ViewerViewModel.notificationConcerns`). **UI that holds bookIDs follows relocations through `BookRelocationNotice`**
(`.booksDidRelocate`, 2026-10-04): `BookRecordRelocator.apply` (in-app moves and moves found outside the app alike) and the open-time
reconcile post the `FileSystemChange` right after the stores are rewritten, and the holder rewrites its IDs with `newBookID(for:)` —
new windows/sheets/undo snapshots that keep bookIDs must subscribe (docs/06「移動・リネームへの追従」). Move a *write target* only on this
notice, never on `FileSystemChangeCenter` (it arrives before the stores are rewritten; writes before the notice go to the old row, which the
relocator carries — rows added while it plans included; review R4-1). "The file had nothing" facts (no ComicInfo/TOC/outline/metadata) are remembered in
`BookPageListCache.Entry.sourceProbe` — never by setting `didImportSourceMetadata`, which would change `isParsedOnly`.
**Second efficiency audit (2026-10-05; `docs/plans/efficiency-audit-2026-10-05.md`, incl. the device measurements and the code review)**:
stores a big view only hands on or uses inside actions come from `\.unobservedStores` (`UnobservedStores.required(…)`), not
`@EnvironmentObject` — but a store whose value the body, a helper it calls or a memo key reads stays subscribed (`LaunchCoordinator` in
ContentView drives the menu's open-book dimming; removing it was a regression caught in review; docs/09「その他の小さな約束」). Lazy image
lists hold `LazyCellImageBudget.ViewState` (only the epoch is `@State`). Memos patched per written row (`BookMetadataStore.advanceRevision(changing:)`)
must be told every ID a write touched, old IDs of a rekeyed row included. A rar book's whole-book scan reads each root rar once in archive
order (`PageLoader.startRarScanIfNeeded`); per-entry rar extraction is quadratic on solid archives. Zoom/Actual Size images stay plain
ImageIO `CGImage`s: routing them through `PagePixelBuffer` measured no difference on macOS 27 and was reverted.
**The saved-data JSON is a backup** (2026-09-23, the user's own workflow: that file plus the collection-cover
zip restores the environment, folder access permissions aside). So anything new the user creates that is
persisted — a SwiftData model, a `UserDefaults`-backed store, a settings file — must decide whether it joins
the export, and normally does (`QooLibraryExportFile`, `formatVersion` 7). Settings need no work: `SettingsBackup`
picks up every `qooViewer.pref.*` key by prefix, so a new preference is exported automatically; anything with
a different prefix must be added there. What is deliberately left out is security-scoped bookmarks (folder
permissions, the recent-books history, `*FolderBookmark*` keys — they mean nothing on another Mac) and whatever the app can rebuild by
itself (covers, thumbnails, the smart-library catalog). The import writes raw values, so **numeric preferences are clamped where they are
read** (`AppPreferences.storedDouble`; a `1e30` in a backup trapped `UInt64(…)` on every launch until 2026-09-23) and the import never lowers
the two retention limits. Details in `docs/06-persistence.md` and
`docs/08-export-and-import.md`.

**Welcome screen (UI name: 「ホーム」 / "Home" since 2026-09-15; code keeps `Welcome*`, and the file browser's home directory is "Home Folder" / 「ホームフォルダ」) = the bookshelf (collection groups / collections)**: `Views/Welcome/` plus `CollectionStore`,
`CollectionCoverStore` (covers on disk under Application Support — not a cache, never evicted),
`CollectionCoverExtractor` (one app-wide queue) and `CollectionAutoFolderScanner` + `FolderChangeWatcher`
(FSEvents). **UI names since 2026-12-05 (user decision): the feature is 「コレクション」 / "Collections" and a library is a
「コレクショングループ」 / "Collection Group"** — only the UI strings changed; code names (`BookLibrary`, `WelcomeLibraryState`,
`libraryFeatureEnabled`, the "library" wording in this file), preference keys and saved-data JSON keys keep "library", and the
smart library is not renamed. The default group's name follows the display language; the old default names 「ライブラリ」/"Library"
only make an old backup merge into the default group on import (`BookLibrary.importMergeNames`); they are not blocked when
creating or renaming a group, because the user may choose that name. A group is the default group only by its `usesDefaultName`
flag — no row is ever "adopted" as the default by its name (`adoptDefaultLibraryName` was removed 2026-12-06: it turned a user's own
group named like the new default into the default group). Covers are stored uncropped; aspect ratio / crop anchor
are per-library and applied at draw time. The auto-add folder holds a *path only* — folder permission stays with `FolderAccessStore`.
**A collection can sync with its auto-add folder (2026-12-05, user decision; `BookCollection.autoFolderSyncs`, default OFF = add
only, as before; the Collection Settings toggle "Sync with This Folder"; docs/14)**: a synced collection (`isSynced`) mirrors the
folder (details below; registration only, never the book's saved data; an empty folder keeps an empty collection) and takes no
manual adds/removes (dim with `isSynced`, or refuse with
`CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal`; a new entry point that adds to or removes from a collection must check
it, saved-data import included). The scanner only adds. **Sync has no existence logic of its own** and **follows the existing spec (docs/14「同期」, agreed
2026-12-06): it only ever adds automatically; everything it would remove goes through a review list.** After each existence refresh,
while the sync folder exists at its path, books whose `BookLocation` is `.found` outside the folder or `.missing` (not in the Trash) are
flagged (`syncReviewItems`), and the sync folder's situation is decided in the order of auto rename's target probe (`syncFolderStatus`, precedent
`AutoRenameTargetProbe.availability`): the recorded volume (the folder's item record `mountVolume` — `ItemRecords`; `BookCollection.autoFolderVolume` is only a migration source since 2026-12-13) not connected there → nothing; no access
→ nothing; present → review books; absent with its bookmark resolving elsewhere (renamed/moved — the existing `FolderSettingBookmarks`
follow will rewrite the path) or into the Trash → nothing; bookmark says no such file → flagged as a deletion candidate. A bar inside
the collection ("Review…") and a sidebar mark open the **same sheet as the launch missing-book sweep** (`MissingBooksCleanupSheet`, one
list for all synced collections — `syncReviewSweep`; per-row checkboxes; `DataUndoStack.applyMissingBookSweep`, one undo step). Folders without a recorded volume or a bookmark flag nothing unless present.
**Auto-add folders (both modes) are registered as real paths** (`CollectionStore.AutoFolder`, only made by `AutoFolder.canonical` on `FileIO`:
symlinks resolved, on-disk spelling, stopping before network volumes) — every entry point that sets one goes through it, so the sync
review compares the folder and the books' resolved paths directly (no link resolving or case folding at refresh time).
Out of scope for sync reviews (docs/14「範囲外」; misjudgments only add or omit a row in the review list): symlinked book files inside
the folder, a share path typed in another case, a folder recreated at the old path after a move (the bookmark resolves to the path), a changed
volume identifier for the same share (stays "not connected", as auto rename does), hung shares (the existing checks wait there too). No automatic removals, no grace periods, no notices;
misjudgments of the existing resolvers only add or omit a row in the list. The sync choice is exported (`autoFolderSyncs` in the JSON) and
imported only into newly created collections. **Clicks,
selection and keys are the same on every Home grid** (2026-09-27, `docs/plans/home-interaction-design.md`): click selects,
double-click/Return/⌘↓ opens, ⌘↑/Esc leaves a collection or group, ⌘/⇧ click, marquee, arrows, type-select
(`GridSelection`, `HomeGridInteraction`; the setting `homeOpensWithSingleClick` makes a plain click open on the shelf and the
smart library's grid, never in the file browser or the smart library's list, which share the file browser's parts). **There is no
edit mode (removed 2026-12-05, user decision; it had survived 2026-09-27 only because, with no other drop target, people who drop to
open would have lost drop-to-create)**: what a drop means is decided by where it lands — the centre always opens (collection tiles
and the inside of a collection included), a collection row in the left pane adds to that collection (books dragged from the centre
too; add only, never move), the left pane's Collections header / list background creates collections
(`WelcomeDropHandling.createCollections(fromDropped:)`, dropped if Home was left meanwhile — `WelcomeLibraryState.creationEpoch`);
Delete… / Remove from Collection are always in the context menus (dimmed in private windows), the Delete key does the same in both
grids, ⌘A selects all. Do not reintroduce a mode for these.
**The Home has no top bar (removed 2026-12-05, user decision)**: every non-classic Home screen has a left pane whose top is the same
button row (`HomeLeftPaneHeader` in `HomeLeftPane`: last book, history, Open Book… only while the file browser is off, then one
mode button per *enabled* feature — a lone enabled feature still gets its button; no special case for file-browser-only Home), the
left pane width is one per-window value shared by the three screens (`WelcomeLibraryState.leftPaneWidth`), and the inspector toggle
sits at the right end of each screen's control row. The control rows keep the same order on the three screens (size slider, view
mode, sort, a screen-specific button, inspector) and put the search field in the middle (the file browser shows no folder name there —
the window title has it). **The Collections screen's left pane (`CollectionSidebar`)** holds the collection-group buttons (click
again = back to the collection list; gear on hover and in the context menu = `LibrarySettingsPopover`; "+" in the section header)
and a text-only list of the selected group's collections ("All Collections" first; one click opens; same context menu as the tile;
↑↓ move, Tab switches with the grid; "+" in the header creates a collection — the centre's "+" exists only inside a collection, for
adding books); group create/rename/delete sheets live in `CollectionGroupDialogs` on `WelcomeView`'s background so the Home menu
reaches them from any screen (handling such a request first switches to the Collections screen, the only place groups are visible). **「直前の本へ戻る」** (2026-09-28): the leftmost button of that row (and the top-left of the classic screen) reopens the book this
tab last opened, and a `clock.arrow.circlepath` button right next to it drops down the history (`RecentBooksPopover`; the only history button on Home since 2026-09-28), from `AppState.lastOpenedBook` — a per-window, in-memory record (never written to disk, so private windows have it too; the button is
also dimmed while the book cannot be reopened, 2026-09-29 — `AppState.lastBookAvailability`: a failed reopen, or not at the path it was
opened from, rechecked on `FileIO` only while the button is on screen; `LastBookPresence` answers "absent" only for ENOENT/ENOTDIR or an
unmounted volume, and a book that came back is enabled again). The welcome screen has a second mode, the **file browser** (`WelcomeLibraryState.mode`, `Views/FileBrowser/`,
`FileBrowserState` one-per-window — its place is a `FileBrowserLocation` (computer / folder; `currentFolder` is nil for the computer,
which is what "no real folder" write refusals key on; the tree's optional 「最近の項目」 row and its `recents` location, 2026-09-28,
were removed on 2026-12-05 once every Home got the history button — do not add another non-folder location without that weight) —
its sort key/direction are the side panel's `AppPreferences.folderBrowserSortKey`/`…Direction`, shared on purpose, while "folders first" stays separate — `FavoriteLocationStore`): list, tree and icons are AppKit (`NSTableView`/`NSOutlineView`/`NSCollectionView` — the icon view was moved off SwiftUI on 2026-09-15 so all three share the same drop, menu, key and rename paths), listing runs on `FileIO` (never `Task.detached`), and new tabs/windows receive a folder through
`WindowContentRequest.browse` (the value type of the book `WindowGroup`s). Every write operation (copy/cut/paste, trash, compress/extract,
new folder, rename, bulk rename, undo/redo) goes through `FileBrowserOperations` (one per `FileBrowserState`, serial, confirmations via
`FileBrowserOperationPresenting`), which is also the one place that refuses them while read-only mode is on — or the file browser feature is off —
(`isReadOnly`; checked at each entrance, when a queued operation's turn comes (`enqueue` — queued ones are dropped, only a running one
finishes), and by `asking` before and after a confirmation or sheet, so a sheet left up across the switch does nothing; an inline rename
being typed is cancelled at the switch via `FileBrowserState.nameEditingCancelSerial` — user decisions 2026-09-23)
(`AppPreferences.fileBrowserReadOnly`, **default ON**; the UI only dims items via `FileBrowserActions.allowsFileChanges`, and drags out
become copy-only); tests inject a pseudo trash, a uniquely named pasteboard and a scripted presenter. An item is
greyed out by the same predicate the action uses to refuse (`FileBrowserActions.canOpen` / `canChange` — which also
excludes books open in a viewer — / `canWriteInto`), shared by the context menu, the menu bar (`FileBrowserMenuSelection`)
and the lists' keys (`canPerform`); never enable something that then silently does nothing (docs/15「淡色の条件」, 2026-09-19). Holding Option while the
context menu is open swaps Copy → Copy as Pathname, Open With → Always Open With and Move to Trash → Delete Immediately… (always confirmed; 2026-09-23 — also ⌥⌘⌫ in the File menu, an `.modifierKeyAlternate(.option)` of Move to Trash since 2026-09-27; it refuses mount points and folders containing one — `removeItem` descends into a mount and empties the volume — and open books are rechecked after every confirmation, `asking(openBookCheck:)`), as in Finder (2026-09-21;
`FileBrowserMenuCommand.optionAlternate`, built as AppKit alternate items right after their primary, never listed in
`groups(for:)`; Always Open With writes a per-file xattr, so it is refused in read-only mode). "Replace" moves the existing item into a hidden
`.qooViewer-replace-<UUID>/` folder only after recording it in `ReplaceBackupJournal`, and `ReplaceBackupRecovery` puts it back at launch
(skipped under tests) — keep that record-before-backup order. Anything that deletes a tree item by item lists names with `readdir`
(`FileOperationService.directoryEntryNames`): `FileManager.contentsOfDirectory` silently omits `._*` names even on APFS, and a
`rmdir` on an exFAT folder left with only `._` files hung the kernel (and Finder) during the 2026-09-15 audit — do not run such
experiments on FAT/exFAT disk images from parallel agents. A recursive delete refuses *before* deleting anything it could not finish
(`FileOperationService.removalRefusal` / `firstUnremovableFolder`: `removeItem` empties a folder whose parent is not writable and only then
fails, measured 2026-10-04), and the home folder and its standard folders are refused by path (`isProtectedLocation`). On FAT/exFAT `st_ctime` is just the modification date (measured
2026-09-15), so "has the source changed" checks there compare size and mtime with the copy (`FileOperationService.SourceChangeCheck`),
never ctime against the clock. **The app mutates the file system while it stays active** (file browser operations, undo/redo,
auto rename), so "refresh on app activation" is not enough any more: every such change is reported from one place, `FileOperationService`'s
`changeObserver` (only `FileOperationService.shared` is wired, to `FileSystemChangeCenter.shared`; both file-browser commands and
`AutoRenameService` use `.shared`), as a `FileSystemChange` carrying old → new paths. Consumers: every `FileBrowserState` and
`SidePanelBrowserState` (rewrite path-held state, follow a renamed current folder, reload — the only signal on network volumes),
`FavoriteLocationStore.relocate`, `FileCutClipboard` (the cut memory is app-wide), and `AppStores.handleFileSystemChange`
(`BookRecordRelocator` rekeys the four stores + `BookReadingState` by path, across volumes too, then existence refreshes). New code that
moves/renames/deletes user files must go through `FileOperationService`, and new UI that mirrors the file system must subscribe. Under tests
each state gets a private center/clipboard and `AppStores` does not subscribe. Operations on a book open in any viewer are refused
(`FileBrowserOperations.refusesBecauseOpenInViewer`; a conflict's "Replace" skips and reports an open book in the engine,
`FileOperationOptions.protectedFromReplacing`, so "apply to all" and redo are covered — new transfer paths pass it; auto rename's
"restore" checks `inUsePaths` too; matching folds case through `PlaceKey.Candidate` (`FileOperationService.comparisonKey` until 2026-12-13) — a replace target arrives in the
source's spelling — and the engine confirms by `FileIdentity`, never raw path strings, 2026-10-04 review R3-1), and a book whose bookmark resolves into the Trash counts as missing
(`ItemStatus.isInTrash`; entry points that open a book from saved data filter with `ItemStatus.outsideTrash`, and `AppState.open` never
relocates saved data to a path in the Trash). Audit and rationale: `docs/plans/fs-ui-consistency-audit.md`, docs/15「アプリ自身の変更の知らせ」.
Tab / ⇧Tab moves keyboard focus between the tree and the list/icon view through `FileBrowserState.requestFocus`
(the AppKit lists never reached each other through the key view loop; a Tab from the right pane reveals the current folder's row through
the same `reveal` as "expand to current folder"), and Return in the tree toggles the selected row — an image folder (rule 1 only,
`directlyContainsImageFile`, never `isSingleBookFolder`: a shelf folder holding one image subfolder would open as a book) follows
`fileBrowserImageFolderOpenAction` (2026-09-30, verified on a disposable volume). **The right pane's double-click/Return uses the same
rule 1, and volumes/mount points never open as a book** (`FileBrowserActions.isVolumeOrMountPoint`); the right-click "Open" / "Open in New
Tab/Window" items always open a folder in the file browser, and only with Option held turn into "Open as Book…" (folders only,
`optionAlternate(for:actions:)`, opened like a drop — `AppState.open(urls:)` / `ExternalOpenPreparation.prepareForNewWindow`) — 2026-10-24,
after a volume opened as one book from "Open in New Tab". Opening one image file follows `fileBrowserImageFileOpenAction` (default: the whole
folder as a book, landing on that image via `BookOpenRequest.initialPagePath`, which `lastOpenedBook` drops; docs/15「移動の規則」). Inline rename (list and icon view) is started only by the app, never by AppKit: name
fields are not editable at rest (NSTableView's own click-to-edit ran from a private delayed perform that ignored drags and
started editing a file that had just been moved, 2026-09-19); every start goes through `FileBrowserNameEditing.canBegin`
(item still listed and on disk), clicks wait in `FileBrowserNameClickRename`, and an edit whose item vanishes is cancelled.
Bulk rename copies
Finder's measured rules (`Models/BulkRename.swift`; registered extensions, collisions avoided rather than refused, so no two-pass rename) — change them only against the real Finder.
So does **Make Alias** (2026-10-01; `Models/FinderAliasName.swift`, `MakeAliasesCommand`): Finder's shown name + Finder's wording in the *OS* language
(read from the global `AppleLanguages`, never the app's own, which the display-language setting rewrites), ` 2`… at the very end, 255 UTF-16 units;
it writes a hidden temp file and places it with `exclusiveRename` because `URL.writeBookmarkData` overwrites. Quick Look from the context menu and ⌘Y
is a `FileBrowserState.requestQuickLook` that the list/icon coordinator picks up — the panel's controller is the AppKit list view.
**Context-menu and File-menu order** (2026-10-01, user decision): Finder-derived items first in Finder's group order, app-specific items
(collections, metadata/export, smart library, auto rename) in groups at the end, never mixed in one group — not slavishly Finder's exact order,
just sensible groups (`FileBrowserMenuCommand.groups(for:)`, pinned by `appSpecificItemsComeAfterFinderItems`; docs/15「右クリック」). New items
are placed by this rule.
**A tree row gets the same menu as that folder in the right pane** (2026-10-04, user decision; `groups(for: .tree) == groups(for: .folder)`):
root rows (volumes, Home, Favorite Locations — `FileBrowserMenuContext.isTreeRoot`) dim cut/trash/rename/Quick Look/Edit Metadata, and the three items
that work on the list's selection (rename, Quick Look, Edit Metadata) first reveal the row in the right pane (`FileBrowserActions.performOnTreeRowInList`;
dimmed on rows with no parent folder, e.g. mount points under /Volumes — `canRevealTreeRowInList`).
With the tree focused, ⌘C/⌘X/⌘V, ⌥⌘V and ⌘⌫/⌥⌘⌫ act on the selected row (`FileBrowserTreeOutlineView`, `canPerformInTree`); ⌘I/⌃⌘A/⌘Y stay on the list.
**Auto rename** (2026-09-15; `Models/AutoRename.swift`, `AutoRenameStore`, `Services/AutoRename/`, `Views/AutoRename/`; design and measurements in
`docs/plans/auto-rename-study.md`) renames items under Favorite Locations by rules while the app runs, outside `FileBrowserOperations`: it is not
started under tests, pauses in read-only mode, never touches a target until its current contents are confirmed, waits for writes to settle
(Finder's `brok`/`MACS` marker; whole-tree snapshots for folders — renaming a folder mid-copy breaks Finder's copy), applies name rules to the
name without its registered extensions, and turns off only targets whose folder is gone on a volume with the same UUID. The context menu's links to existing features (create/add
to collection, Edit Metadata on a book outside any collection, Export Book without loading it first, Open With) are in
`FileBrowserLibraryActions.swift`; submenus whose contents vary are a `FileBrowserMenuNode` tree drawn by both the AppKit and
SwiftUI menus. "Show in File Browser" (next to every "Show in Finder") goes through `AppState.revealInFileBrowser` and, from
views, the `\.revealInFileBrowser` environment value, which holds `AppState` weakly; `OpenWindowAction` is passed per call and
never stored on `AppState`; its AppKit menu items carry closures in a box whose action must not be named
`perform(_:)` (it silently resolved to NSObject's `performSelector:`). Windows and tabs without a book are titled by
what they show (`WindowTitle`: current folder / library / collection). Back/forward also comes from trackpad flicks and
mouse side buttons (2026-09-21; `FileBrowserNavigationGestureMonitor`, a window-scoped local event monitor that consumes
nothing but the momentum of a flick that navigated; rules in `FileBrowserNavigationGesture`, docs/15). Drag and drop
decides move/copy in one place (`FileDropPlan` + `FileBrowserDropDecision`); the right pane is covered by a drop target that refuses
*as a target*, because a refused inner SwiftUI drop falls through to the window-wide "open book" drop target. Inside SwiftUI
`.contextMenu`, `.disabled` has no effect on a `Menu` (submenu), so a disabled submenu is drawn as a disabled `Button`; and the list/tree
override `hitTest` so a name field the table would refuse never becomes the hit view (AppKit skipped that check after a SwiftUI
context submenu closed). The icon view shows
book/image thumbnails via `FileBrowserThumbnailProvider` (one app-wide, in `AppStores`; `BookThumbnailer` reads only the first image,
never `BookLoader.load`; disk cache `FileBrowserThumbnailDiskCache`, on by default) and video thumbnails through QuickLook
(`VideoThumbnailLoading`, with a `hev1` retagging fallback; `FileBrowserVideoThumbnailWarmer` pre-makes the ones under favorite
locations, and is not connected under tests). QLMedia stretches every video format to the requested size, and QuickLook's own cache
answers a request with an earlier picture of the same long side, so the display aspect is read first (`VideoDimensionReader`) and a
returned picture of another aspect is resampled (2026-09-29); a change in how video pictures are made bumps
`VideoThumbnailer.cacheVariant`, never `FileBrowserThumbnailKey.generation`. Anything in the file browser that reads a folder the user has not entered
(tree triangles, thumbnails, the video warmer) must skip TCC-protected locations by path string alone
(`DirectoryProbe.protectedPrefixes`) and network volumes by `MountTable` — checking by touching them is itself what
raises the TCC dialog or blocks for 30 s (docs/15 「サンドボックスと TCC の約束」). Design in `docs/15-file-browser.md`,
remaining stages and the handoff in `docs/plans/file-browser-plan.md`.
**A folder book's page keys (`PageRef.sortKey`) are absolute paths**, so everything that rekeys a moved book
(`reconcileBookIDIfMoved`, `applyBookRelocation`, `BookRecordRelocator`) must also rewrite the page keys stored with it —
`PageLayoutOverride.pageKey`, `coverPageKey` / `shelfCoverPageKey`, `Bookmark.pageKey`, `BookReadingState.lastPageKey` — through
`PageKeyRelocation` (2026-09-21; before that only `bookID` moved and per-page layout and cover choices silently fell off). New
page-keyed persisted data must join that list (docs/06「移動・リネームへの追従」). **Moves made outside the app are followed too**
(2026-09-22): the collection existence check (`CollectionStore.foundMoves`), a post-launch `ExternalMoveSweeper` and the Edit
Metadata window report books whose bookmark resolves elsewhere through one notice, `FoundMoves` → `AppStores.receiveFoundMoves`, which moves folder
settings and `BookRecordRelocator` together (skipping books open in a viewer, books already tried this session, and the Trash; 2026-12-13);
opening a moved book relocates all four stores *and* the reading position from whatever old path any store found; path-only folder settings
(secret folders, smart library folders, auto-add folders) follow through `FolderSettingBookmarks`. Such found moves are a snapshot and go
through `FileSystemChange.foundOutsideTheApp` (applied simultaneously, never chained — chaining `[1→2, 2→3]` gave volume 1's data to volume 3);
in-app changes stay chained. Which rows move is decided after the
move (`BookRelocationPlan.moves`), a "Replace" destination's old rows move to the replaced item's Trash path (`replacedIntoTrash`) and back
on undo (`returnedFromTrash`) — only rows of an item not trashed are erased (`FileSystemChange.replaced`), and "is it there *at this
path*" is `BookExistenceProbe.locateAtRecordedPath` — plain `evaluate()` follows the bookmark and says "exists" for an old path. **What
counts as a book** is one rule (`ShelfFolderResolver.isBookEntry`: rule 1 images inside, rule 2 chapter folders; packages never) shared by
shelves, siblings and `SmartLibraryScanner`; non-book folders' saved data is erased at launch (`NonBookFolderSweeper`), but only for folders
confirmed by reading every child (`BookExistenceProbe.isNonBookFolder` — "could not read" is never "not a book"). When a feature
consumes another's data, check that the provider actually guarantees what the consumer assumes (identity across renames, only real books,
freshness) — the 2026-09-22 audit found ~40 such gaps. File-operation progress is shown by
`FileBrowserProgressBar` in the pane, and by `WelcomeView` while the pane is not on screen (shelf mode, or the feature turned off mid-copy).
`CollectionStore` is deliberately *not* in `AppStores.allObjectWillChangePublishers` (it publishes on every
cover extraction/existence check); the menu bar's **Home** menu (2026-09-15) reads library/collection names from
`HomeMenuDirectoryStore`, a value copy that publishes only when names, order or membership change. Home-screen menu
items (Home menu; file-browser items in File/Edit; View menu swapped while Home is shown) read per-window values from
`MenuCheckmarkState.homeMenu` / `.fileBrowserSelection`, and anything that needs a sheet/alert owned by a view goes
through `WelcomeLibraryState.menuRequest` (docs/09「メニューバーのホーム画面の項目」). **The whole library feature can be
switched off at run time** (Settings ▸ General ▸ "Enable Collections" — "Enable Libraries" until 2026-12-05 —,
`AppPreferences.libraryFeatureEnabled`, default ON; 2026-09-21): Home shows only the other enabled features (with only the file
browser left, `WelcomeLibraryState.mode` is pinned to `.browser`), the library
items leave the Home menu, the file browser context menu and the side panel, and the library-only background work stops —
existence refresh, cover extraction and its launch preparation, auto-folder scanning and FSEvents, launch sweeps, the Home
menu directory, collection reconciliation on book open. What stops and what deliberately does not (`BookRecordRelocator`,
saved-data import/export/cleanup, following a moved book on open — `reconcileBookIDIfMoved` on all four stores together —
and the "books this app knows" lookups behind Edit Metadata / Export / cleanup) is listed on `AppStores.applyLibraryFeature`;
**new library-only work must check the flag there too**, and must not fetch `CollectionItem`s while it is off — what stays on
is only work that keeps saved data correct or a user action from failing. Work already running when a flag goes off re-checks it after
every await before writing or prompting (`CollectionAutoFolderScanner.finishScan`, the launch "remove missing books" offer), and per-window
copies a feature holds are released when it goes off (`SmartLibraryViewState.releaseBooks`) — 2026-10-25 audit of dependent work, with
on-device checks, in docs/plans/feature-toggle-audit.md. **Anything that can now be stopped at run time**
(`AutoRenameService.stop()`, `CollectionCoverExtractor.cancelAll()`) must let itself be restarted: the stopped side checks
cancellation *and a generation number* after every await, `stop` nils the Task variables it cancels, and every entry point
callable from outside checks "am I stopped" (2026-09-21 audit, `docs/plans/feature-toggle-audit.md`). Data is never deleted; books whose layout changed
while off are remembered in UserDefaults and get their covers redone when it is turned back on (docs/14
「ライブラリ機能の ON/OFF」). **The file browser has the same kind of switch** ("Enable File Browser",
`AppPreferences.fileBrowserFeatureEnabled`): its items leave Home, the menu bar and every context menu — including all
"Show in File Browser" items, which read `RevealInFileBrowserAction.isFeatureEnabled` — and `AutoRenameService` and the
video thumbnail warmer stop (`AppStores.applyFileBrowserFeature`). **The smart library is the third switch** ("Enable
Smart Library", `AppPreferences.smartLibraryFeatureEnabled`, 2026-09-22; see the smart library paragraph below). The three flags
together pick the Home layout in one place, `WelcomeLibraryState.constrained(_:library:fileBrowser:smart:)`: a disabled
feature's mode is never shown (fallback order shelf → browser → smart), all three off = `WelcomeMode.classic`, the
pre-bookshelf welcome screen restored as `ClassicWelcomeView` (and no Home menu; the side panel is shown there without a
book, as in v1.42 — `ContentView.isSidePanelSuppressedForWelcome`). The left pane's button row shows a mode button only for an
enabled feature; with the file browser off, an Open Book… button joins the last-book and history buttons (the v1.50–v1.56 Open from
History button was folded into the history button on 2026-09-28). The mode buttons and Home-menu toggles go through `selectMode` (pressing the current mode's
button keeps it — until 2026-09-23 it went to another enabled mode, which the user found wrong; the Collections button returns to
the group and collection that were shown when the screen was left). `.classic` is never a user choice; a mode forced by a flag change is not saved, one
the user picks is (even while some feature is off). The 8 combinations are tabled in docs/plans/feature-toggle-audit.md and
run by `LibraryFeatureToggleTests.everyCombinationOfTheThreeFlags`. New file
browser entry points must check the flag (docs/15「ファイルブラウザ機能の ON/OFF」) — including `Window` scenes, which add
themselves to the Window menu unless `.commandsRemoved()` (the Auto Rename Settings window also closes itself when the
flag goes off). The favorites feature (hidden since improvement request 5) was **removed entirely on 2026-10-24** (user decision):
models, store, windows, settings, key bindings and the JSON section are gone; old stores lose the tables by lightweight
migration and old backup files' `favorites` is skipped. Design and the reasons are in `docs/14-library-collections.md`.

**Metadata (qooMeta, 2026-09-21)**: `BookMetadata` holds title, authors (`author` = first, `additionalAuthorsRaw` = the
rest), genre, event, source, info, series, volume (as written) and `volumeSort`, plus `fieldsVersion` (0 = registered before
these fields existed; the Edit Metadata window offers to fill the empty fields). Values travel as `BookMetadataValues`.
**Only authors, source and info hold several values** (qooMeta 0.3.0 allows every field but series/volume and adds "alternate
series"; user decision 2026-10-01: title, genre, event, series and volume stay single, alternate series are not kept —
`QMBookMetadata.Field.holdsSeveralInQooViewer`, second-and-later source/info values in `BookMetadata.extraValuesData`; stored edits are
read through `Confirmation.restrictedToQooViewerFields`). Both the table and the Home inspector show them one line/field per value.
Rules live in `MetadataRulesStore` (Application Support/qooMeta/settings.json, a diff against the bundled rules; its old
`excludedFolders` is read only to migrate into secret folders). The Edit Metadata window (`Views/MetadataEditor/`, `MetadataWorkspace` + AppKit `MetadataBookTable`) is qooMeta's
page 3. The Edit menu's "Edit Metadata…" **always opens that window** (2026-09-23; the context menus' "Edit Metadata…"
selects the book and opens the Home inspector with the title field focused — the one-book sheet was removed 2026-09-30): the book selected on Home travels through `MetadataEditorReveal.shared` (value + token, taken once) to
`MetadataWorkspace.reveal`, which selects the row, clears the filters that hide it and asks the table to scroll to it —
a book with no row is left alone. In the window, **every parsed book is registered** (2026-09-22; the user found "shown but not saved" meaningless). **Only
`MetadataGenerator` (one app-wide) derives values from file names and writes them** (2026-09-22, docs/plans/metadata-generator-plan.md —
five writers with different anchor sets had disagreed and reverted edits): one `ProposalIndex` over the corpus = known books
(reading states, bookmarks, layouts, favorites) + metadata rows + the book lists features *record* in `MetadataCorpusStore`
(collection books, smart-library target-folder books — kept while a feature is off, so metadata never depends on a feature
flag) + books opened this session; rowless books are listed only once probed at their recorded path. It creates unlocked rows
and rewrites unlocked values; it never writes locks, edits or rule sets. The window, the inspector's metadata fields, source-metadata import
and saved-data import write only the row state (`BookMetadataRowState`) and let it re-derive; the smart library only records
its scan and reads the DB; opening a book only calls `noteBookOpened`. `isLocked` freezes a row, unlocked rows keep the user's
edited fields (`editsData`) and rule set; Delete Metadata removes the row and does not remember it (re-registered when the
book or the window is opened again). Parsed-only rows (`BookMetadata.isParsedOnly`) outside the corpus are pruned at launch
(`pruneParsedOnlyRows` — `KnownBooks` must be collected without metadata rows there, or the rows keep themselves alive). The
old drafts file (`MetadataDraftStore`) is migrated into the DB once at launch; undo covers unlocked edits only. Books under a secret
folder are never registered (window, inspector, or EPUB/PDF/ComicInfo import). Titles elsewhere (`BookTitleResolver`, export
defaults, the inspector) read through the same rules. Details in docs/07「書誌メタデータ」.

**Smart library (2026-09-21/22)**: the Home's third mode (`WelcomeMode.smart`, `Views/Welcome/SmartLibrary/`). It shows **only
books under its own target folders** (`SmartLibraryStore.folders`, path only; permission stays with `FolderAccessStore`) —
never library or Favorite Locations books, since those features can be switched off independently. `SmartLibraryCatalog`
(one app-wide) gathers only while a pane is on screen (`activate`/`deactivate`): scan on `FileIO` (`SmartLibraryScanner`) →
record the found books in `MetadataCorpusStore` → assemble from DB values (it never writes metadata; rowless books borrow
`MetadataGenerator`'s proposal until the row exists); rebuilds run one at a time (the next cancels and awaits the previous), but the folder scan is a separate task they share
(`SmartLibraryCatalog.scanning`): cancelling a rebuild never reaches the scan, and only a finished scan is remembered — a scan cancelled
through `FileIO.perform` returns a partial list, which was once remembered as complete (2026-10-25). The last list is saved to Application
Support/SmartLibrary/catalog.json and shown first (the restore checks `restoreEpoch` + the current roots, **never the rebuild's
`generation`** — the rebuild scheduled at the same time bumps it first, which silently dropped every restore from 2026-09-22 until
2026-09-26), **with each book's thumbnail cache key** so covers come from the disk
cache without touching the (possibly network) file (`FileBrowserThumbnailProvider.thumbnail(…knownKey:)`). Switching the
feature off (`setFeatureEnabled(false)`) cancels an in-flight rebuild, releases the list/scan and makes every entry
point a no-op; only `SmartLibraryStore.relocate` keeps running. `SmartLibraryViewState` (per window — held by `ContentView` like `FileBrowserState`, so returning Home after opening a book lands
in the same group/filters/selection; it was the pane's `@StateObject` until 2026-09-24 and reset on every book open) holds smart collections
(`SmartShelf` in code), facet buttons with multi-select and pins, filters, sort and grouping by author/series
(`SmartGrouping`). Appearance: `AppearanceSettings.smartLibrary*`; behaviour settings have their own Settings pane
(`SettingsPane.smartLibrary`, 2026-09-23) — "Use Only the First Author" (`AppPreferences.smartLibraryUsesFirstAuthorOnly`)
is applied by `SmartLibraryViewState.update(books:shelves:)` making first-author-only copies, so facets, conditions, search,
sort and the list column all agree; the DB and `catalog.json` are never touched. "Cover Shape"
(`AppPreferences.smartLibraryCoverShape` / `SmartLibraryCoverShape`: match the image — the default, uncropped in a 2:3 frame —
or 2:3 / 1:1 / 3:2 cropped when drawn) is one app-wide value; every cell keeps `coverShape.heightRatio`. "Fit to Shape"
(`AppPreferences.smartLibraryCoverFit` / `CoverFit`, 2026-09-24) is the same crop / add-margins / by-orientation choice libraries have per
library (`BookLibrary.coverFit`; by orientation crops covers facing the frame's way and pads the rest, decided per cover by
`CoverFit.resolved`, and is unavailable — hidden and reset to crop — for a square frame): margins keep the frame size, centre the uncropped cover and fill the frame with the margin colour
(`AppearanceSettings.collectionCoverMarginColor` / `smartLibraryCoverMarginColor`, default white — transparent margins did not read
as the chosen shape); a padded library tile bakes each cover stretched to its cell and the tile un-stretches it with `coverAspect`,
so margins are never baked. "Keep When Cropping"
(`AppPreferences.smartLibraryCoverCropAnchor`) is only the default, as the library's is: a book's own
`BookLayoutSettings.coverCropAnchor` wins. That per-book value is shared by the library and the smart library: every place
that sets it offers the same four choices, "No Setting" (nil — follow whichever view's own setting) / Top-Left / Center /
Bottom-Right, always enabled (`coverCropAnchorMenuItems` in BookCoverEditAreas.swift — the Home inspector's cover —, the Edit Metadata window's cover picker). The cover grid has Finder-style selection and keys
(2026-09-22; click selects, double-click / Return opens, rules in `SmartGridSelection`, keys taken on the grid's outer frame
outside `.id(gridID)`); scrolling a selection into view computes the row from measured geometry (`PanelListScrollTracker`), so
**every cell must keep the same height** — captions always reserve two lines (`SmartCaptionLines`). The list view
(`SmartLibraryListView`) is an AppKit `NSOutlineView` built from the file browser's parts, with groups as folder-like
expandable rows; it shares the grid's selection/sort state. Design in docs/14「スマートライブラリ」.
**Home is torn down while a book is open** (`ContentView` swaps `WelcomeView` for `ViewerView`), so every Home list is rebuilt on
return: state that must survive lives on the per-window states, including scroll positions (2026-09-27) — `HomeScrollMemory` keyed by
scene (`WelcomeLibraryState` / `SmartLibraryViewState.scrollMemory`, `.homeScrollRestoration` for SwiftUI grids, save on
`dismantleNSView` + `HomeWheelScrollView.restoreScrollOrigin` for AppKit lists; the file browser keeps its own in `FileBrowserState`,
tree expansion included). **File browser back/forward restore the list's scroll position** (2026-11-29, user request): each history entry
carries the position the list reported when the place was left (`listScrollReporter` → `HistoryEntry`), used only if view mode, sort, hidden
files and (icons) icon size/width still match; forward and back to a non-parent reselect what was selected when the place was left
(`HistoryEntry.selection`; side panel: `highlighted`) — shown at the restored offset if fully visible in the *current* viewport, else centered; navigation reveals (up/back/reveal) use `ScrollPlacement.centeredIfHidden`, never the edge —
new navigation entry points push `currentHistoryEntry()`, not a bare location (docs/15「移動の規則」). The side panel's folder browser and
book contents browser and the smart library grid's group exit follow the same rules (SwiftUI lists: history entries carry the
`PanelListScrollTracker` offset, the arrival offset is placed once the new list is measured — `takeArrivalOffsetIfMeasured`, `RevealRequest.restoringY`;
docs/09, docs/14). **Any list or grid that appears, switches content or is jumped to with a marked item (current page, book row,
selection) shows it centered if it is not fully visible** (page list panel, side panel modes, smart library, file browser tree,
Edit Metadata — 2026-11-29); lists that follow the reader (page list panel, side panel pages mode and book contents, the side panel folder browser's book row) keep the
current page / book row centered on every page turn and next/previous book — clamped (`offsetToReveal(keepsCentered:)`), so nothing scrolls
until the row reaches the middle (user decision; an earlier report against "scrolls from the first page turn" was about `anchor: .center`);
exceptions: a click in the list itself (0.5 s, `clickRevealUntil` / `noteBookOpenedFromList`), a change of the list's content only
(`pages` / `entries`) and, for the folder browser's book row, once the user scrolls (`consumeUserScroll` → `userDidScroll`) use
"center if hidden"; arrow keys in other lists keep the minimal scroll. New lists follow this; the Debug port's
`scrollProbe` reads where the marked item ends up. A new Home list must do the same, and a SwiftUI one must not save before restoring starts (the first
geometry report, offset 0, can arrive before `onAppear`).
**Finder tags in the Home inspector (2026-11-03; `HomeInspectorTagsSection`, `Services/FileBrowser/FinderTagStore.swift`, `Models/FinderTag.swift`; measurements in docs/14「インスペクタ」)**:
read with `getxattr`, never by trusting `URL.tagNames` — outside the granted scope it returns one colour from `FinderInfo` or nil **without an error**, and Spotlight
returns an empty success (only `getxattr`'s `EPERM` tells "denied" from "no tags"; Debug and the test host cannot measure this because Xcode adds a `/` read exception, docs/12
「サンドボックスの許可を測る探査アプリ」). Writes re-read first, then `setxattr` the array and set `FinderInfo`'s colour to the last coloured tag's; clearing all tags goes through
`NSURL`'s `[]` (what Finder leaves: an empty array and colour 0) — **never `removexattr`** (a measured SMB NAS returns success and keeps it) and never an empty array alone (the colour stays and
`tagNames` keeps answering) — and every write is read back. Network volumes are view-only (`FinderTagStore.apply` refuses too; user decision), judged **after following links step by step** (`~/nas → /Volumes/NAS` looks local as a string; the walk stops before touching the share), and read-only mode
(`AppPreferences.refusesFileChanges`, shared with `FileBrowserOperations.isReadOnly`; the file browser being off gets its own message) and private windows dim editing — the × included, never removed. File-browser items (`HomeInspectorTagTarget.browsed`) in a TCC-protected location the user has not entered are not read at all (checked by path string before any `lstat`, `DirectoryProbe.isOffLimitsUnentered`); smart library and collection books are places the user chose. Remote reads run one at a time app-wide (`HomeInspectorRemoteTagReads`: a deadline only stops waiting, so each reselection on a hung NAS parked another `FileIO` thread); only the latest request reads next, local items never wait. A queued edit is judged with the location of the item it was accepted for, and a half-typed name is committed to the item it was typed for when another is selected. Tag names are written in **Finder's** language (`FinderTagColor.names`), not the
display language. A write from the sandbox makes macOS add `com.apple.quarantine`, which the app cannot remove (`EPERM`). No exFAT test: tags live in `._name`, and removing such a work folder
risks the rmdir hang.
**Smart library tags (2026-11-03, user decisions; docs/14「スマートライブラリ」)**: the scan reads Finder tags with the same `FinderTagStore`, network target folders included (read-only there too), into
`SmartBook.tags` (nil = could not read, which matches no condition and is never "no tags"). **Tags are never refreshed live**: the scan and the fixed "Update Tags" button (`SmartLibraryCatalog.refreshTags`, no rescan) are the only
readers, so a tag changed in Finder or the inspector reaches the filter only then. The tag facet lives in its own "Tags" sidebar group and is not arrangeable (`SmartFacetField.arrangeable`); the button is a fixed teal because the accent colour reads as "selected" here.
**A private window alone writes neither `corpus.json` nor `catalog.json`** (`SmartLibraryCatalog.persistingCount`; a normal window arriving later triggers the rebuild that records and saves). Home's mode is deliberately still saved from private windows
(user decision), so the next normal window can open on the smart library and record — when verifying on the real app, set `qooViewer.welcome.mode` before each launch and read which window wrote.
**Home inspector (2026-09-30; `Views/Welcome/Inspector/`, docs/14「インスペクタ」)**: a Finder-preview-like right pane next to the
file browser / smart library / library, one per-window flag shared by all three (`WelcomeLibraryState.isInspectorShown`, View ▸ Show/Hide
Inspector ⇧⌘P, a button at the right end of each screen's control row), absent in `.classic`.
It shows the selection (`HomeInspectorSubject`): a book's collection cover with the old metadata sheet's cover editing
(`BookCoverEditAreas.swift`), name, the metadata fields (written when a field loses focus or the pane goes away), and Finder's info rows;
non-books get Finder-like previews (thumbnail provider → QuickLook → system icon, never reading unentered/remote locations). Private
windows only look. **A SwiftUI `.onDrop` inside the inspector's ScrollView never fires** — the window-wide "open book" target wins
(measured 2026-09-30; cause unknown) — so the cover's image drop is routed by one drop target on the inspector column
(`HomeInspectorCoverDrop`: the cover registers its frame; outside it the drop goes to `AppState.openDroppedFiles`, the window's own path, and
the column lights the window's drop border through `AppState.isInnerFileDropTargeted`). `onGeometryChange` reports the cover's frame *before*
`onAppear` registers it, so the frame is passed again on registration, and `dropUpdated` arriving after `performDrop` is ignored (both
measured on device 2026-10-01: drops on the cover opened the image as a book, and highlights stayed on).
**Books opened from a collection or the smart library carry the list they came from** (`BookSequence` on
`BookOpenRequest.sequence` → `AppState.bookSequence`, 2026-09-22): next/previous book walks that snapshot (skipping missing
books, stopping at the ends; every check runs on `FileIO` with a per-book deadline and a timeout stops the walk) instead of the folder siblings; opening a book any other way clears it (docs/04「隣の本」).
**A failed load never closes the book on screen** (2026-10-04 audit O-1, decision 2): `open(request:)` keeps it (`restoreState`) and toasts
the reason; next/previous book (siblings and sequences) skip non-picture EPUBs and try the next one (`BookStep`). Opens from an unfocused
menu or a tool window go to `LaunchCoordinator.frontmostContentAppStateForUnfocusedOpen()` (same privacy as a new window), never the
privacy-blind `frontmostContentAppState()`; tool windows resolve books known only from saved data with `StoredBookLocator` (off-main, deadline).
**Books leave Home by copy and drag** (collections and the smart library, 2026-09-23; `Views/Welcome/HomeBookTransfer.swift`):
the pasteboard gets the real file URLs; drags allow **copy only** (unlike the file browser, dropping on the same volume in Finder
must not move a shelved book). SwiftUI grids start an AppKit `beginDraggingSession` from a cell's `DragGesture` (`.onDrag`
carries one provider and cannot set the operation mask); collection books keep their bookmark's security scope open while
writing/dragging. A drop back onto the source window is refused (`HomeBookDragTracker`, asked through
`bookFileDropTarget(refusesDrop:)` at drop time — the URLs load asynchronously, after the source has ended). Items in one
feature that operate another (collections from the smart library/file browser, "Add to Smart Library Targets", "Show in File
Browser", Add to Collection from the viewer/side panel/menu bar/Edit Metadata window) disappear when the target feature is off
and re-check the flag after every await (docs/plans/feature-toggle-audit.md, 2026-09-23 table; shared parts in
`Views/Welcome/CrossFeatureActions.swift`). Outside Home, collection names come from `HomeMenuDirectoryStore` and adding goes
through the `\.collectionAdding` environment value — never observe `CollectionStore` from the viewer or side panel (the side panel's
library tree draws from its own value copy, `SidePanelLibraryTreeModel`, which publishes only when the visible rows change; 2026-10-04).

**Menu bar ↔ viewer bridging**: `AppState` (ViewModels/AppState.swift) is one-per-window and is exposed to
the menu bar via `FocusedValue` (see the `qooViewerAppStateReference`/`qooViewerMenuCheckmarkState` extension in
AppState.swift). **The menu bar holds window objects only weakly** (2026-10-25, measured with `leaks --traceTree`): the focused value is a
`FocusedAppStateReference` box, not the AppState, because menu closures capture the whole App struct and kept a closed window's AppState
until the next focus change; menu helper views keep per-window objects (`AppState`, `FileBrowserState`) in `weak var` and capture them
`[weak …]` — never a strong `let`, an `if let` local, or a `[x]` capture list in a menu closure. The active `ViewerView` registers closures on `AppState` (`performViewerAction`,
`jumpToBookmark`, `performLayoutStateChange`, etc.) on appear and clears them on disappear, using a
disposable UUID token (`activeViewerToken`) to resolve ordering races when switching books in the same
window. Menu checkmark/enabled state is pushed into `AppState` as plain `Equatable` value fields (not read
off the `ViewerViewModel` class reference) because `FocusedValue` change detection needs a value type.
**Everything a menu-bar item reads goes into that value copy (`MenuCheckmarkState`), built from the post-`MenuBarMenuGate`
values** — a list read off `focusedAppState` needs at least a revision in the copy (and on its submenu's `.id`), or the
menu never rebuilds (2026-10-04, audit M-1); **a memo/copy key holds every input the predicate reads** (X-2); book-derived
values come from the shown book (`AppState.menuShownBook` ← `ViewerHandoff.shown`, M-6), and the action branches on the same copy, not `currentBook` (R5-3); disabled submenus are drawn with
`MenuBarSubmenu` (`Menu` + `.disabled` leaves the parent looking clickable, X-1); a stale enabled item that the entrance
refuses beeps (FBA-5). docs/09「メニューバーの写しの決まり」.
**Closures in the viewer's toolbar buttons, context menu items, Toggle bindings and confirmation dialogs
must go through `ViewerActionRelay` (`relay.send { $0.perform(.x) }`), never capture `ViewerView`
directly.** SwiftUI hands those closures to AppKit objects that outlive the window, so a direct capture
kept each closed book window's AppState/ViewerViewModel/PageLoader/NSWindow alive (about 118 MB per close,
fixed 2026-09-13). Same rule for `NSViewRepresentable` callbacks (clear them in `dismantleNSView`) and
`NSTrackingArea(owner: self)`. Leaks here are silent — verify with `heap`/`footprint` as in
`docs/12-verification-and-debugging.md`. Details in `docs/09-ui-and-windows.md`.
**A click that brings a book window forward only brings it forward** (2026-10-07, `WindowActivationClickFilter`; docs/09「ウインドウを
前に出すクリック」): a full-content shield overlay in ContentView takes that one press (judged by *main* window + app activation times,
never a dropped or rebuilt event — both were measured to leave the window non-key or the app inactive). New local monitors that act on
clicks in book windows must skip `WindowActivationClickFilter.shared.isActivationClick(event)` — the press still reaches every monitor.
**Windows and tabs (2026-09-27)**: book windows' `tabbingIdentifier` is set by privacy, not by WindowGroup
(`BookWindowGroup.tabbingIdentifier`), so main/normal/book windows merge and private ones never do. New windows get their
final frame *before* they appear: the opener calls `BookWindowOpener.expectNewWindow` right before `openWindow`, and the
book WindowGroups' `.defaultWindowPlacement` hands it to SwiftUI (content rect, top-left origin) — **new code that opens a
book window must do the same**, or it shows at 900×640 for ~70 ms first (the same key-window notification also re-applies the frame and drops `.fullSizeContentView` — value-carrying opens were created 32 pt short — and a tab is revealed *before* `addTabbedWindow`, or the desktop shows through for a frame; the hide paths skip a window already tabbed with others — `BookWindowOpener.applyPlacement` — because the opener can find and tab the window before SwiftUI shows it, and a later hide made the whole window vanish for the 1.5 s fallback, 2026-10-25). A window made for a book draws the viewer ground, not Home, until that book loads (`ContentView.awaitsInitialBook`), and every launch hides SwiftUI's main window until it is known not to be a launch-by-open (`AppDelegate.hideLaunchWindowWhenShown`; the launch window therefore appears without the zoom animation). Transition glitches were measured frame by frame in `docs/plans/transition-glitch-audit-2026-09-27.md`: `ContentView` builds the next book's `ViewerViewModel` *before* its `ViewerView` (`ViewerHandoff`) and keeps the old content up until the first spread decodes (≤300 ms), so a book is shown only through `AppState.currentBook` — never construct a `ViewerView` elsewhere; opening a collection book resolves its bookmark off-main (`CollectionItemOpenProbe` / `CollectionItemOpenTracker`, also the side panel) — new entry points must too; network-volume folder grants resolve in the background at launch (`FolderAccessStore.reloadInBackground`, local ones stay synchronous; until resolved a folder reads as *not granted*, never as granted), and `RecentFilesStore.recordInBackground` / `LastActiveBookStore.record` write asynchronously (tests await `waitForPendingRecords` / the returned task). The File menu's close items are AppKit's own (with
tabs it shows "Close Tab" ⌘W and "Close Window" ⇧⌘W itself; SwiftUI's `.saveItem` placement never reached them), and
`TabbedWindowCloseMenuRouter` only re-targets AppKit's "Close Window" so the multi-tab confirmation applies. Dock/Finder opens
arrive split by document type in several `application(_:open:)` calls, so `AppDelegate` merges calls within 1 s before opening,
and never opens a book into the main window SwiftUI created for a launch-by-open (its title stops updating; measured 2026-09-27). AX reports stale
names for these rebuilt items — read `NSApp.mainMenu` in-process instead.
**Auxiliary `Window` scenes keep their view `@State` and ViewModel after closing**, so each one re-reads its list and caches
when it reappears and drops temporary state (loaded file, results, selection, undo stack) when it closes, through
`.auxiliaryWindowPresence` → `setPresented(_:)` (2026-10-04; stale reopened windows let the user delete a book's data on an old
"missing" verdict) — a new auxiliary window must do the same (docs/03「補助ウインドウは開き直したら読み直す」).
**Selections follow what is shown** (2026-10-04): every list prunes its selection whenever its order of ids changes
(`GridSelection.prune(to:)` — the shelf via `WelcomeLibraryState.showCollections`/`showItems`, the smart library via `pruneSelection`,
the Edit Metadata window on each filter; the one exception is the book whose Home inspector field has focus, kept listed and never hidden in a
group — `bookKeptWhileEditing` on both `WelcomeLibraryState` and `SmartLibraryViewState`), and delete/move/menu/inspector targets are built as **shown ∩ selected**
(`targetCollectionIDs`, `contextTargets`), re-intersected after a confirmation; a sheet is presented only while its target resolves,
and a fallback shown in place of a vanished target is written back to the state (before this, the trash and the Home menu deleted or
moved collections the window no longer showed). **Pages are matched by key** (`PageRef.sortKey` ↔ `Bookmark.pageKey`), never by
index: after anything that reorders/excludes pages, renumber with `BookmarkStore.resolveKeys(persists: true)` (`renumberBookmarks`
when no viewer has the book), re-resolve an index from the key after a panel or confirmation, and key page-image caches by page id +
correction — a bookmark on an excluded page keeps its old index and otherwise shows on its neighbour (docs/14「選択の決まり」,
docs/07「ページの鍵」).

**Appearance settings come in two sets** (2026-09-22): everything on Settings ▸ Appearance lives in
`AppearanceSettings` (ViewModels/AppearanceSettings.swift), not `AppPreferences` — `preferences.appearance` (normal
windows, the original keys) and `preferences.privateAppearance` (private windows, same keys + `.privateWindow`), switched by
`privateWindowsUseOwnAppearance` (default OFF). Views read `@EnvironmentObject var appearance: AppearanceSettings`: every
scene injects the normal set next to `preferences`, and `ContentView.body` overrides it with the window's own set, so a new
scene that injects `preferences` must inject `preferences.appearance` too (a missing environment object crashes). A new
appearance setting goes into `AppearanceSettings` (`allKeys` + `copyValues`; `AppearanceSettingsTests` names what you
missed). Per-window light/dark and the title-bar color go through SwiftUI (`.preferredColorScheme`,
`.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)` in Views/WindowChrome.swift): setting `NSWindow.appearance` or
`titlebarAppearsTransparent` from AppKit is written back by SwiftUI on the next update (measured with KVO).

**EPUB/PDF layout is a seed, not an authority**: when a book carries `MangaBook.sourceLayoutHint` (page
progression direction / forced spread) or per-page spread hints, those are imported into the database
**once**, the first time the book is opened (`LayoutStore.importSourceLayoutIfNeeded(for:)`, guarded by
`BookLayoutSettings.didImportSourceLayout`), and everything afterwards follows the DB. The user can freely
change reading direction / spread / per-page layout for EPUB and PDF just like any other format.
Priority is DB (`BookLayoutSettings` / `PageLayoutOverride`) > `BookReadingState`, with the file's own hint
used only as a fallback for pages the import didn't cover (see `ViewerViewModel.layoutHint(at:)`).
Places that decide a book's direction/spread without an open viewer (the export windows, the Edit Bookmarks & Layout window)
use the viewer's chain: override > file hint not yet imported (`didImportSourceLayout`) > the last shown `BookReadingState`
(`LayoutStore.lastShownDisplaySettings` — the viewer's toggles write only there when the book has no override) > the "New Books"
defaults in Settings ▸ Opening (2026-09-26; before that they skipped straight to the preference default).

This replaced an earlier design in which the file's declaration always won and the corresponding
toggles were locked and grayed out. `isReadingDirectionLocked`/`isDisplayModeLocked`/
`hasAuthoritativeSourceLayout` are gone; only `ViewerViewModel.isPageShiftLocked` remains, and it is
unrelated to EPUB — it grays out "shift by one page" while a spread with explicit per-page layout is on
screen. `BookLayoutSettings.hasEpubLayoutLock` is a leftover attribute, kept only to avoid a schema
migration; it is neither read nor written.

**Sandboxing**: the app is (or is meant to be) sandboxed with user-selected read/write file access.
Directly opening a single archive/PDF file only grants access to that file, not sibling files in the same
folder — features like "open file in same folder" / "previous/next book" need the user to separately grant
folder access (`FolderAccessStore`, security-scoped bookmarks). Keep this constraint in mind for any
feature that reads files the user didn't explicitly pick. **Resolve bookmarks only through `BookmarkResolution`**
(2026-09-24): the default `.background` adds `.withoutMounting` + `.withoutUI`, because a plain `.withSecurityScope`
resolution mounts the volume — a powered-off NAS then shows macOS's "problem connecting to the server" dialog 30 s later,
and ejected disk images get re-attached. Only explicit open actions pass `.userOpen`. An unmounted volume fails with the
same `NSFileNoSuchFileError` as a deleted file, so never read "missing" from a failed resolution alone — check `MountTable`
(docs/10「裏の解決は繋がっていないボリュームへ繋ぎに行かない」).

**Localization**: `Resources/Localizable.xcstrings` is a String Catalog (English base + Japanese). The
in-app display language setting (`AppPreferences.displayLanguage`) is independent of the OS locale. SwiftUI
`Text` follows it via `.environment(\.locale, ...)`, applied to the *content view* of every window (a
scene-level `.environment` does not reach the window content). Strings built in code must use
`String(localized:language:)` (Models/AppLanguage.swift) with `preferences.effectiveLocale`,
`@Environment(\.locale)`, or `AppLanguage.currentLocale` (for nonisolated services / pre-preferences code)
— Foundation's `String(localized:locale:)` only affects formatting and always picks the OS-language
translation. **Exception: menu-bar strings built in code use `AppLanguage.menuBarLocale`** (the launch language, like every
`LocalizedStringKey` item there) — the display language there mixed languages after a runtime switch (2026-10-04, audit M-7). Window titles must be passed as such Strings, never as `Text(key)` / `Window("key", id:)`.
The menu bar and system dialogs cannot be switched at runtime; the setting is also written to the app's
`AppleLanguages` so they follow from the next launch (`AppLanguage.applyAppleLanguagesOverride`).

## Docs in this repo

- `README.md` — user-facing overview and build instructions. The repository is clone-and-build: the
  `.xcodeproj` (with a shared scheme), `Info.plist`, app icon and String Catalog are all committed, and
  `DEVELOPMENT_TEAM` is deliberately absent — a developer's own Team ID goes in the gitignored
  `Configurations/Local.xcconfig`, which `Configurations/Shared.xcconfig` pulls in via `#include?`.
- `MANUAL.md` — end-user manual for the app's features.
- `CHANGELOG.md` — Keep a Changelog format, Japanese, `[Unreleased]` section at top.
- `docs/` — maintainer-facing specification (Japanese): architecture, the reasoning behind design
  decisions, and the forked dependencies. Start at `docs/README.md`. Keep it in step with the code
  when a design decision changes; it is not covered by the "do not update" rule below.
- `scripts/ledger/` — **the resource-access ledger** (2026-12-13; `docs/16-resource-ledger.md`): which code touches which
  resource (files, settings, DB, network, shared state…) with what operation, built from the compiler's index. Every in-scope
  source file, external symbol, file-system owner and String/URL declaration must have a row in `scripts/ledger/tables/`; the
  CI step fails otherwise. When it fails, take the run's `resource-ledger` artifact, run `build-ledger.sh` on it and add or
  remove rows — **make table rows from CI's materials, not a local build** (Xcode 27.1 and 27.2 resolved two operators
  differently). When investigating anything that touches resources, list the targets from these tables, not by grep.
  Two tables guard the identity common parts (`Services/Identity/`, `MountTable`, `BookmarkResolution`): `identity-dispositions.tsv`
  (every function that normalizes paths or reads identity material outside the window needs `除外:<区分>` from a fixed list —
  anything that stores or compares the user's paths itself is moved to the window instead) and `record-owners.tsv` (every caller of
  `ItemRecords`' write entry points, with owner/operation/phase; each owner must write, relocate — or declare why not — and clean up).
  Details in docs/16「同定の処置と記録の書き手」.

## Working conventions for this repository

- **個人情報の流出防止(改善要望7、2026-09-13)。蔵書のフォルダ名・ファイル名(ボリューム名は除く)を、コード・
  コメント・docs・テスト・フィクスチャ・コミットメッセージ・ブランチ/タグ名・スクリーンショットのどこにも書かない。**
  「一般的な語だから」は理由にならない(実在する名前は語の意味に関わらず流出)。書いてよいのは集計と形だけ。
  検査は `scripts/ci/check-private-terms.sh`(`check-all.sh` の一部。手元の禁止語リスト
  `~/Library/Application Support/qooViewer-dev/private-terms.txt` は `scripts/dev/build-private-terms.py` で自分の
  蔵書から作る ―― **リポジトリの外に置き、絶対にコミットしない**)と git hook(`scripts/dev/install-git-hooks.sh` を
  一度実行。リストが無いとコミットは拒否される)。検査の出力に語そのものは出ない(`--reveal` は手元だけ)。
  一般語として見逃す語は `private-terms-allow.txt` へ ―― 実在の固有名は絶対に足さない。実機検証は使い捨て
  ボリューム(`hdiutil`)に合成名の本を置いて行い、実蔵書を表示したウインドウのスクリーンショットは撮らない。
  既存の 1 件(ルートのフォルダ名、`8adb1d9` 以降の履歴)はユーザー判断で履歴に残してある。
  詳細は `docs/02-project-and-build.md`「CI」と `docs/plans/file-browser-study.md` §1。

- **No feature manages file or folder paths on its own** (2026-12-06, user decision). A path, its symlink-resolved form, a
  bookmark, an inode, a device number or a volume UUID, and deciding whether an item is there or what happened to it (moved,
  renamed, deleted, in the Trash, volume not connected), following those changes, and normalizing or comparing paths all go
  through one common procedure. **One identity record per file or folder** that every feature refers to — sharing the code but
  keeping a copy of the record per feature or per row is not commonization. Where the common procedure lacks something a feature
  needs, propose extending it; never add per-feature handling. (A first attempt, PR #5, was discarded on 2026-12-08 and main
  was rebuilt from v1.90 + the Home UI and collection sync commits; the sync still carries part of its own path handling —
  `autoFolderVolume` (moved into the item records 2026-12-13), `AutoFolder.canonical`, `syncFolderStatus`'s own presence and volume
  checks (its deletion verdict goes through `ItemStatus.judge` since 2026-12-13), `relocateFoundLocations` — and is the first thing the redo absorbs.)
- **Commonizing parts always comes with an abstract window** (2026-12-08, user decision). Design the window — one entry point per
  operation and the value types features see — together with the shared parts, and agree on it before implementing. Where things
  are stored and how (SwiftData, GRDB, JSON, UserDefaults, files; internal caches) stays inside the window. An implementation in
  which features reach through different, per-feature entry points is not a shared part. The purpose of commonization is lower
  implementation and maintenance cost: it absorbs the existing handling into one place without changing what the user sees and
  without inventing new behaviour, states or features; if the result needs more entry points, states or rules a next feature must
  know than before, stop and rethink the shape.
- **Hand subagents mechanical work only** (2026-12-13, user decision). Extraction, counting and format checks whose results can be
  checked mechanically may go to an agent; anything that needs judgment (classifying, judging rows, design, accepting or rejecting
  review findings, guessing causes) Claude investigates and confirms itself. The request states `機械的な作業:` and `確かめ方:` (how
  Claude will check what comes back), and the result is checked before it is used; a failed hand-off is never re-sent in the same
  form. The flow gate (`~/.claude/hooks/qoo_flow.py`, `guard_agent`) refuses Agent calls without those two lines.
- **Never build something whose review cannot converge** (2026-12-07/08, user decision; PR #5's review went past ten rounds). The
  causes were the implementation, not the lack of a table: new behaviour invented inside a refactor, rare-case branches added per
  finding, several entry points that invited bypasses, and one 39-commit PR. Keep such work in small stages, add no behaviour,
  states or rare-case branches the existing app did not have, and when a finding comes from something you invented, remove the
  invention instead of patching it. A "user × event" table is one tool for a mechanism other features use — not mandatory; if
  used, it covers only what the change touches.

- **Do not update README.md/MANUAL.md/CHANGELOG.md, and do not run `git commit`, unless explicitly
  instructed for that specific change.** Likewise, do not create release tags (e.g. `vX.YY`) unless
  explicitly instructed. **A request to "update the documentation" (ドキュメントを更新) is such an
  instruction and covers the whole set** — CHANGELOG.md (`[Unreleased]`), MANUAL.md, README.md, docs/, and
  this file as needed — not just docs/. It does not cover bumping `MARKETING_VERSION` or cutting a release.
- **CHANGELOG.md entries**: Keep a Changelog format, written in Japanese, and limited strictly to
  user-visible impact (what changed for someone using the app) — not implementation detail. Match the
  tone/granularity already in the file (short bullet per change, nested bullets for multi-part changes).
- **User-started work that quitting would cut short is counted in `RunningWorkRegistry`** (2026-09-26): `applicationShouldTerminate`
  asks before quitting while anything is counted (file-browser operations incl. queued ones, book / cover / saved-data export, saved-data
  import); the default button and Esc keep the app running. New long user-started work calls `begin()`/`end(_:)`; tests never touch the
  shared registry (`forCurrentProcess` is nil under tests). Destructive choices are never the default button, and a SwiftUI `.alert`
  without a `role: .cancel` button gets an automatic no-op "Cancel" — give the safe choice that role (docs/09「その他の小さな約束」).
  **File-browser operation questions and reports are the exception** (2026-10-24, user decision "match Finder"): conflicts, locked
  items, too-long names, irreversible moves and run results are rows in one Finder-shaped window (`FileOperationPromptCenter`,
  `Views/FileBrowser/FileOperationPromptWindow.swift` — pixel-matched against Finder on macOS 27, no default button, Finder's own
  strings; a row is answered "Stop" when its owner window closes); only pre-start refusals and "Delete Immediately" stay `NSAlert`
  sheets (docs/15「操作の問い合わせ」).
  **Every dialog follows docs/09「ダイアログとシートの作法」** (2026-10-24, user decision): one-sentence titles that name the item in
  “…” (Japanese too — Finder's quotes; menus/toasts keep 「」), at most one explanatory sentence, Finder's own strings where Finder has the
  same dialog, Cancel left/Esc, irreversible actions red with **no default button**, OK-only alerts get an explicit display-language "OK",
  4+ choices use `ChoiceListSheet` (never `.confirmationDialog`, which drops the 4th button). Dialogs Finder also has (delete
  immediately, the three rename checks, paste into itself, protected folder, Home book not found, …) are Finder-style free dialogs
  via `WindowSheet.runAsFinderDialog` (`.critical` icon, app-modal like Finder) — pixel-matched against Finder except the badge.
  **Save/open panels and confirmation alerts that belong to a window go through `WindowSheet`** (2026-09-27): a sheet on that window
  (stacked on a SwiftUI sheet if one is up; a second panel on the same window beeps), app-modal only with no window or inside a popover.
  Never call `runModal()` directly except for app-wide prompts (startup store warnings, the quit confirmation, launch recovery, Open in
  New Window…), and never `beginSheet` a hand-built sheet window — use `WindowSheet.run(sheetWindow:for:)` (2026-10-04, the bulk rename
  sheet stalled the operation queue when its window was closed). Anything that awaits before opening a book takes an
  `AppState.OpenIntent` **when it starts waiting** (`beginOpenIntent()`; `beginOpenIntentForAnyWindow()` when the window is chosen only
  after the wait; `openIntentWithoutClaiming()` for opens nobody asked for — side-panel pass-through, launch reopen, slideshow/export next book), checks
  `isStillWanted(_:)` after the wait and passes it to `open(…intent:)`: **the later request wins**, dropped results stay silent
  (2026-10-04 review R6-1 — the old `openRequestToken` let whichever wait finished first win). A book window's own first request takes
  the serial noted when the window was asked for (`AppState.noteWindowCreatingRequest`, called right before `openWindow` by the two
  window-creating sites; RC-2), and opens into new tabs/windows are never cancelled by other opens (`PendingBookOpens`, RC-3). Other windows keep working during the sheet, so whatever runs after it re-checks feature flags, read-only mode and the open book.
  `close()` on a window with a sheet never calls the sheet's completion handler (measured), so `WindowSheet` ends its sheet with Cancel from
  `willClose` of every window under it (`CloseWatch`) — several close paths (single-tab red button, Close Window over background tabs, the
  slideshow's Close Tab) call `close()` without checking for sheets.
  Departures from macOS conventions found so far and whether each is deliberate: `docs/plans/macos-conventions-audit-2026-09-26.md`.
- **A wait the user can feel shows something** (2026-10-06 responsiveness audit, `docs/plans/responsiveness-audit-2026-10-06.md`):
  anything that awaits before opening a book (probes, sibling search, drop pre-scan, history/smart-library/editor-window checks, launch
  reopen) shows the window's `BookLoadingOverlay` through `AppState.beginOpenWait(_:intent:)` / `endOpenWait` / `waitingToOpen` (pass
  the `OpenIntent` when it replaces this window's book, so a later request drops the stale card; the card's Cancel sets
  `isOpenWaitCancelled` for new-tab opens) — new entry points must too; tool windows use `PendingBookOpens` + `.pendingBookOpenIndicator`,
  lists that load use `DelayedProgressIndicator` (boxed on a paintable surface), the viewer shows its own page-wait spinner
  (`ViewerViewModel.isWaitingForPageImage`) and "This page can't be displayed." File-browser work queued per window shows its preparing
  stage and the queued count in the bar (`FileBrowserOperations.enqueue(title:)`). **Indicator delays use `DispatchQueue.main.asyncAfter`,
  never `Task.sleep`** (it does not fire while the cooperative pool is saturated — exactly when the wait is long). **SwiftData to-many
  relationships are attached/detached in bulk** (`collection.items.append(contentsOf:)` / `removeAll(where:)` before deleting): setting
  `item.collection` or deleting one by one rewrote the inverse array each time (10k items: 7.9 s vs 0.8 s; ⌘Z of 1000/10k removals took
  110 s with the old per-item cache invalidation). Never build a book's URL with `URL(fileURLWithPath:)` without `isDirectory:` on the main
  actor — it lstat()s the path (swift-foundation); use `URL(filePath:)`.
- **An entry point that refuses or fails says so** (2026-10-04 audit, group 1-6): at least a beep, normally a toast
  (`AppState.postViewerNotice`) or an alert with the reason; an enabled-looking item that silently returns is a bug (dim it with the
  action's own predicate instead). History entries are opened only through `RecentFilesStore.resolveForOpening(_:reportingTo:)` /
  `(_:locale:report:)`, which names why (volume not connected / in the Trash / missing) the same way at every entrance.
- **Deleting saved data the user made is undoable** (2026-09-27): bookmarks, history, collections/libraries and removal from a
  collection go through `DataUndoStack` (per book window, `\.dataUndoStack`; tool windows use `ownsDataUndoStack()`), which snapshots
  the values before deleting and re-creates identical rows on ⌘Z — restoring what it can and listing what it could not, with the reason,
  in a sheet (`DataUndoOutcome.shortfalls` → `DataUndoShortfallSheet`; 2026-12-06). New user-facing deletions of saved data should do the same; files
  that cannot be rebuilt (collection covers) are removed only when the step leaves the stack (docs/09「その他の小さな約束」).
- **Private windows record nothing; their write items are dimmed, never removed** (user decision 2026-09-23 — an item
  disappears only when the feature it uses is switched off). What a private window must not write is listed on
  `AppState.isPrivateWindow` (canonical; docs/06「シークレットウインドウとその場限りの本」); the guard is `skipsPersistence`
  (`isPrivateWindow || book.leavesNoRecord`) and the menu bar dims with the same condition. Windows that belong to no
  window (Edit Bookmarks & Layout, the Window menu can open it) take "the book being read" from
  `LaunchCoordinator.activeRecordableBookAppState`, never `activeBookAppState`; anything that loads a book on a private
  window's behalf (export, cover column) passes `cachesPageList: false`. A new persistence path joins that list and its guard.
- **Secret folders** (2026-10-03, `SecretFolderStore`; replaced the metadata-only "excluded folders", migrated once at launch):
  books at or under one leave no record in any window. Opened books get `MangaBook.isInSecretFolder` (snapshot at open) and so
  `leavesNoRecord` — the window itself keeps its original mode (history display, side panel, other books), only the shown book's
  writes stop; the appearance set and the title mark switch with the shown book (`ContentView.showsAsPrivate`). Paths that write
  a book's path or contents **without opening it** decide by location with `SecretFolderStore.isSecretAppWide` (`BookLoader.load`'s
  page-list cache, file-browser thumbnails, collection adds via `CollectionStore.makePendingItems`, cover extraction/overrides,
  smart library catalog, metadata generator corpus) — a new such path must check it too; code that checks many books in a row builds
  one `SecretFolderStore.Matcher` and reuses it (per-call matching normalised every folder again: ~0.4 s per 50k books × 5 folders on the
  main actor, 2026-10-04 audit). The list lives in `qooViewer.secretFolders`
  (not `qooViewer.pref.*`: a settings reset must not silently restart recording) and joins the saved-data JSON with "Settings",
  import only adds. With "Always Open in a Private Window" on, secret books opened from a normal window are routed to a private
  one (tab / replace / new window): window-creating paths (`BookWindowOpener.open`, `QooViewerApp.openInNewWindow`) route
  **before** creating a window (`BookWindowOpener.openSecretBookPrivatelyIfNeeded`), in-window opens post
  `AppState.privateRedirect` for `ContentView` — new entry points that open books must go through these. Each book window's
  WindowGroup value is kept equal to the shown book (`ContentView.windowValue`): `openWindow(id:value:)` fronts any window with
  an equal value instead of creating one. docs/06「シークレットフォルダ」, docs/plans/secret-folder-plan.md.
- **A name that can be truncated shows its full text on hover** (2026-10-12, after the side panel's folder browser left long
  file names unreadable): SwiftUI → `.help(fullText)` (no expansion tooltips there, so always on); AppKit lists → the text field's
  `allowsExpansionToolTips = true` (`FileBrowserCellView` sets it for the file browser list/tree and the smart library list). Verified on
  device for the side panel and the file browser; exceptions (hit-testing-off overlays, pop-up menu labels) in docs/09「その他の小さな約束」.
- **Anything drawn on a frosted-glass surface must handle the text outline.** The five surfaces
  (`PanelSurface`) let the user fill them with an arbitrary colour, so text and icons can end up the
  same colour as the panel and vanish. When you **add or change any UI on one of those surfaces**,
  decide what the new element does about the outline and do it in the same change:
  - bare text / bare icons → add `.panelOutlinedContent()` (or apply it to a container that holds
    nothing but text and icons)
  - a part with its own opaque background (search field, filled badge, selected mode button), or an
    image/thumbnail → leave it alone; an outline there looks wrong. **Check that the background is
    actually opaque before deciding this** — a faint ground such as `Color.secondary.opacity(0.15)`
    is not one, and the part vanishes with its contents (measured on the collection cover's format
    badge, 2026-09-10)
  - a region that has only a faint ground and no text of its own (a cover cell with no artwork yet) →
    `.panelOutlinedFrame(in:)`, which draws the same reversed-colour border as
    `.panelOutlinedAccent(in:)` but for a different reason: not "the state is lost", but "you cannot
    tell anything is there at all"
  - a native control whose silhouette smears (the page list's slider) → `.panelControlWell()` instead
  - something tinted with the accent colour whose *state* would be lost against a matching panel
    colour → `.panelOutlinedAccent(in:)`
  A selection or "current item" highlight takes its colour from `SelectionEmphasis` (accent only while the window is
  key — and, for AppKit lists, while that list is first responder — grey otherwise, as in macOS; 2026-09-19), never
  `Color.accentColor` directly; drop-target highlights and state colours stay accent (docs/15「選択の強調」).
  **In a window that is not key, Home's bars and left panes are dimmed to 50% and its content is not** (Finder's split, user
  decision 2026-09-30): a new control row or left pane on Home gets `.dimsInInactiveWindow()` on its container
  (`unless:` while a drop target inside it is hovered); covers, captions, list rows and the path bar get nothing. Measured on
  macOS 27: only a `.sourceList` outline dims by itself (cells at 50%) — SwiftUI buttons, menus and text never do
  (docs/15「後ろのウインドウで薄くするもの」).
  Content inside a context menu, sheet, alert or popover needs nothing — macOS draws those opaquely
  and they are unaffected. Forgetting the call only means no outline appears (it never leaks onto the
  wrong part), so the failure is quiet: check it against a panel filled 100% with the text colour
  (light appearance + black, dark appearance + white) before calling the change done.
- **git commit messages**: written in English and concise. **The first line is a one-line summary**, then a blank
  line, then a bullet-point list of the changes — never a message that starts directly with the bullets (several
  commits in 2026-09 did, and the user pointed it out). When proposing a message in chat, show it inside a code block.
- The app version lives in `MARKETING_VERSION` in `qooViewer.xcodeproj/project.pbxproj` (both Debug and
  Release configurations) and is versioned independently from `CHANGELOG.md`'s `[Unreleased]` heading —
  don't assume they're always in sync when reading history. Git release tags follow `vX.YY` (e.g. `v1.02`),
  matching the un-prefixed `[X.YY]` heading in CHANGELOG.md.
- Existing Swift code is heavily commented in Japanese, and the comments frequently explain *why* (a past
  bug, a rejected alternative, a platform quirk) rather than *what*. When editing near such comments,
  preserve/update them rather than deleting — they encode real debugging history (e.g. the SwiftData
  context-splitting bug, the `@Attribute(.unique)` data-loss bug, the `FocusedValue` value-type requirement).
- **When a bug turns out to almost certainly be in AppKit/SwiftUI itself** (not this app's code) — e.g. a
  window-lifecycle/state-restoration quirk, a delegate method that silently never fires, layout/rendering
  glitches tied to a specific Scene/View combination — search the web for existing reports before spending
  more time on trial-and-error reproduction. Other developers have very likely hit the same platform bug,
  and there may be a known workaround, a filed Apple Feedback report confirming it's not app-specific, or a
  purpose-built API that sidesteps it. Precedent: the "external app opens qooViewer while it has zero
  windows" bug (window flashes and closes, or renders blank) turned out to be caused by macOS's standard
  window state restoration reusing a stale `NSWindow` on reactivation — found via web search once AppKit/
  SwiftUI was suspected, and fixed with `.restorationBehavior(.disabled)` on the affected `WindowGroup`
  (macOS 15+) rather than by continuing to patch around the symptom in app code.
