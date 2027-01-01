---
paths:
  - "qooViewer.xcodeproj/**"
  - "Configurations/**"
  - ".github/**"
  - "scripts/**"
  - "qooViewer/Info.plist"
  - "qooViewer/Resources/Credits.rtf"
  - "qooViewer/Services/AppUpdater.swift"
  - "**/*.entitlements"
  - "CHANGELOG.md"
---

**Build and CI** (docs/02)
- Distribution builds use Xcode 27; the deployment target stays macOS 15.0. CI also builds with Xcode 26.6 and 26.3.
- Leave the `StackNestViewerKit … missing a dependency` warning; do not add the kit to the test target.
- CI carries no documentation or ledger checks. Run `scripts/ci/check-all.sh` before committing.

**Dependencies** (docs/11)
- Fork update: push the fork, edit `revision` in `Package.resolved`, then `xcodebuild -resolvePackageDependencies`.
- qooMeta is used as shipped; only the user's diff lives here (`MetadataRulesStore`). Use `typealias QMBookMetadata`.
- When a dependency is added or moved, check its sources for bundled third-party code, update `PACKAGES` and regenerate `Credits.rtf` with `scripts/dev/build-credits.py`.

**Sparkle** (docs/10「自動アップデート」)
- Keep the Info.plist keys, `UpdaterConfigurationTests` and `scripts/release/check-release-app.sh` in step; never loosen the signature or HTTPS requirements.
- The app has no network entitlement. Debug and tests never start the updater. The private key never enters the repo.
- After changing the version, the plist or `AppUpdater`, run `.claude/skills/drive-app/references/app-update.md`.

**Release**: follow docs/02「リリース」 exactly. Stop and show the version, notes, SHA-256 and check results; publish only after the go-ahead. Never re-upload the zip alone or edit `appcast.xml`.

Why, history, measurements: `.claude/notes/build-ci-dependencies-release.md` — open only when changing one of these rules or when one seems wrong.
