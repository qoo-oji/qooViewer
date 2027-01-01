# build-ci-dependencies-release

`.claude/rules/build-ci-dependencies-release.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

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

## Distribution builds are made with Xcode 27 (macOS 27 SDK)
**Distribution builds are made with Xcode 27 (macOS 27 SDK)** — moved from Xcode 26.6 on 2026-09-16 because an app
linked against the macOS 26 SDK stops showing the current value on the Settings pop-ups when run on macOS 27 (an OS-side
problem in the old-SDK path, not this app's code; details in `docs/09-ui-and-windows.md`「環境設定」). Xcode 27 runs on
macOS 26.6+, and the macOS 15.0 deployment target is unchanged. **A `Menu`'s `label:` must hold exactly one `Text`** —
that old path extracts the first `Text` as the title instead of drawing the label, so the hidden `Text`s that reserved
the widest option's width made every Settings pop-up read "the first option"; the width measurement now sits outside the
`Menu` (`SettingsPicker.widthProbe`) and is applied on macOS 15 only — built with the macOS 27 SDK and run on macOS 27,
the label is drawn as-is, so the reserved width left short options stuck at the left of a wide button (2026-09-18). Linking against the macOS 27 SDK also hides menu item images by default
(ordinary images too, not just SF Symbols): the Open With app icons are forced visible (`NSMenu.add` in `MenuNode.swift`, wrapped in
`#if compiler(>=6.4)` because CI's Xcode 26.6 lacks the API — the macOS 26 SDK also leaves some SwiftUI types non-Sendable, e.g.
`WindowPlacement`, so never return one out of `MainActor.assumeIsolated`: a local Xcode 27 build passes and CI fails, 2026-09-27; `.labelStyle(.titleAndIcon)` in SwiftUI), and a two-axis `ScrollView`
now puts smaller content top-leading (the Actual Size window centers it itself). Swift 6.4 added `#ImplicitStrongCapture`, which flags a
`[weak x]` capture whose outer closure captures the same thing implicitly and strongly; silence it by making the outer
capture explicit and **weak** (`[weak x]` on the outer closure), never by dropping the inner `weak` — an explicit strong `[x]` on the
outer closure keeps `x` alive wherever that outer closure is stored (a menu's `ForEach` content kept a closed window's AppState,
2026-10-25).

## A clean-build warning before Xcode 27.3
**Clean builds with Xcode 27.2 or earlier give one warning that is left alone** (2026-10-24, user decision; gone in Xcode 27.3, checked with an empty DerivedData on 2027-01-01): `'StackNestViewerKit' is missing a dependency on
'StackNestViewerKitCore'` is a swift-build false positive for the package's dynamic variant (swiftlang/swift-build #1801). Do not "fix" it by
adding the kit's product to the test target — that puts a second copy of the kit in the test bundle and the StackNest tests fail on
mismatched `StackNestViewerError` types.

CI is GitHub Actions (`.github/workflows/`): `build.yml` builds Debug and Release on the `xcode-27` runner (macOS 27, arm64 only — there is no
`macos-27` runner; same Xcode major as the released app, since 2026-12-24) with warnings
treated as errors (passed as `QOO_CI_WARNINGS_AS_ERRORS=YES`, routed through `Configurations/Shared.xcconfig`
so it reaches only the app target, not the SwiftPM dependencies), runs `qooViewerTests` in the Debug job
and validates what its export tests wrote (EPUBCheck + the ComicInfo v2.0 XSD, via
`scripts/ci/validate-exports.sh`) and drives the built Debug app through the control port (`scripts/ci/smoke-control-port.py`); a macOS 26 job builds Debug with Xcode 26.6 on
`macos-26`, runs the tests and smoke-launches (and control-port-drives) the app; it and the macOS 15 job do not treat warnings as errors; a macOS 15 job (2026-12-16; the job that smoke-launched the latest *released* zip on `macos-15` and `macos-15-intel` was
removed on 2026-12-17, user decision) builds Debug with Xcode 26.3 on `macos-15`, running the tests **one at a time** (`-parallel-testing-enabled NO` — that Xcode ignores the
scheme's parallelization width) plus the launch and control-port smoke tests. `check.yml` runs
`scripts/ci/check-all.sh` — repository consistency checks (Team ID leak, Info.plist ↔ `imageExtensions`,
`MARKETING_VERSION` ↔ CHANGELOG ↔ tag, fork pins, line endings; docs links only locally — **CI carries no documentation or ledger
checks**, 2026-12-17, user decision). **Run `scripts/ci/check-all.sh` before committing**; it is the same script CI runs. The CI signing is ad-hoc and for verification only —
release zips are still built and signed locally. Details in `docs/02-project-and-build.md`.

Dependencies are Swift Package Manager (resolved automatically by Xcode/xcodebuild): ZIPFoundation (0.9.21),
and two forks maintained by the app's author, each pinned by branch **and** revision in `Package.resolved`:
`qoo-oji/SevenZip.swift` (`streaming-extract`) and `qoo-oji/Unrar.swift` (`memory-archive`). To move a fork
forward, push the fork, hand-edit the `revision` in `Package.resolved`, then run
`xcodebuild -resolvePackageDependencies`. What the forks change and why is in `docs/11-forked-dependencies.md`.
`UniversalCharsetDetection` was removed on 2026-09-01 (commit `5eaca7f`); zip filename encoding is now
detected archive-wide with Foundation (`EntryNameDecoder` in Services/Archives/EntryNameDecoder.swift).
## qooMeta
**qooMeta** (`qoo-oji/qooMeta`, the author's own library, `upToNextMajorVersion` from 0.3.0; products QooMetaKit and
QooMetaRules) reads metadata from file names. Its core and bundled preset JSON are used **as shipped** so a qooMeta release
can be taken in unchanged — qooViewer keeps only the user's diff (`MetadataRulesStore`). Its `BookMetadata` clashes with the
app's `@Model BookMetadata`: use `typealias QMBookMetadata = QooMetaKit.BookMetadata`. `scripts/ci/check-package-pins.sh`
checks the pin (docs/11). **Third-party license texts ship inside the app** as `qooViewer/Resources/Credits.rtf` (shown by the standard
About panel; generated from the checkouts by `scripts/dev/build-credits.py`) — regenerate it whenever a dependency is added or its pin
moves, and add new packages (after checking their sources for bundled third-party code) to the script's `PACKAGES`;
`scripts/ci/check-credits.sh` fails otherwise (docs/11「ライセンス表記」).
## Sparkle
**Sparkle** (`sparkle-project/Sparkle`, **`exactVersion` 2.11.1**, 2026-10-10; 2.11.1 since 2026-12-30) is the auto-updater (`Services/AppUpdater.swift`).
Security rests on one Ed25519 key (the app is not Developer ID signed, so there is no Apple-signing fallback): the Info.plist
requires `SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`, `SURequireFeedBundleIdentifier` (since 2.11), `SUSignedFeedFailureExpirationInterval = 0`, an HTTPS
`SUFeedURL` (pinned by the delegate; defaults' `SUFeedURL` is cleared) and a 32-byte `SUPublicEDKey`, and `UpdaterConfiguration`
refuses to start Sparkle if any of that is loosened — keep the plist, `UpdaterConfigurationTests` and
`scripts/release/check-release-app.sh` in step. The app itself still has **no network entitlement**: Sparkle's Downloader.xpc
fetches, Installer.xpc installs (Release-only `Configurations/qooViewer.entitlements` holds just the two mach-lookup names). Debug
never starts it (`QOO_UPDATER_ENABLED = NO`), nor do tests. `CURRENT_PROJECT_VERSION = $(MARKETING_VERSION)` because Sparkle compares
`CFBundleVersion`. The private key never enters the repo (login keychain, account `qooProject`); the trust model and the 2026-10-10 on-device
results are in docs/10「自動アップデート」, the on-device test procedure in `.claude/skills/drive-app/references/app-update.md`.
## Releases may be delegated to Claude Code
**Releases may be delegated to Claude Code** ("vX.YY をリリースして"): follow docs/02「リリース」steps 1–6 exactly — `xcodebuild archive`
(= the author's Xcode Archive + Finder compress), `scripts/release/make-appcast.sh`, then **stop and show the author the version, notes,
zip SHA-256 and check results, and publish only after their go-ahead** (an update reaches users automatically), `gh release create … --latest`
with `qooViewer.zip` + `appcast.xml`, and finally `scripts/release/verify-published.sh`. Never re-upload the zip alone or edit appcast.xml.
