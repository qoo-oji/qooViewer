# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

qooViewer is a macOS 15+ manga/comic viewer app (SwiftUI + AppKit + SwiftData), inspired by cooViewer.
It supports folders, zip/cbz, rar/cbr, 7z/cb7, PDF, and EPUB (fixed-layout, image-based comic EPUB only).


## Build & run

```bash
# Build (Debug / Release)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug build
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Release build
# Test (hosted in the app; run in the main repo with normal signing — an unsigned test host raises a macOS permission dialog)
# Two runs, one after the other: the timing suites block the main thread for seconds and time out unrelated tests when mixed in
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' $(scripts/test/timing-suites.sh skip) test
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO $(scripts/test/timing-suites.sh only) test-without-building
# Repository checks — the same script CI runs; run it before committing
scripts/ci/check-all.sh
```

- Debug builds use their own bundle id (`com.qooProject.qooViewer.debug`) and sandbox container; real data is only in the Release app.
- Distribution builds use Xcode 27; CI (`.github/workflows/`) builds with warnings as errors. No SwiftLint/SwiftFormat.
- Everything about the UI is verified by running the app; prefer the Debug control port (`scripts/dev/qoo-debug-control.py`) to AX.

## Architecture (overview)

MVVM: `App/`, `Models/`, `Services/`, `ViewModels/`, `Views/`, `Resources/`. Default actor isolation is `MainActor`; code used off
the main actor is `nonisolated`. Blocking file I/O goes through `FileSystem.run` (`Services/FileSystem/`), never `Task.detached` and never on main; places that may not respond are read with `FileSystem.each`/`read(at:)`/`ReadTurns` (`StalledReads.swift`), never with a feature's own time limit.
Saved-data rows go through the row window `Records` (`Services/Persistence/`); one shared `ModelContext`, owned by its executor off main.
Files the app keeps in its container (whole documents, caches, images) go through the document window `DocumentFolder` (same folder), called inside `FileSystem.run`.
Operations on the user's files and folders (copy, move, rename, trash, place, extract/compress) go through `actor FileItems` (`Services/FileItems/`), and
anything written into a user folder through its one placing procedure (`beginPlacing` / `finishPlacing`: real name, never a hidden temporary one);
archive formats — reading, extracting, compressing and every zip write (`ZipWriter`) — live only in `Services/Archives/` (check-api-bans Q42).

**Detailed rules live in `.claude/rules/`** (moved verbatim from this file on 2026-12-15, user decision, because the official
guidance keeps CLAUDE.md under 200 lines — a 1,015-line file buries its lines). Each file has `paths:` and is loaded when a matching
file is read or edited. When planning work before opening code, read the files for the areas the work touches:

| Rule file | Area |
|---|---|
| `tests-and-verification-ports.md` | test target, fixtures, waits, invisible test windows, ports for verifying without the GUI |
| `build-ci-dependencies-release.md` | Xcode 27 SDK quirks, CI, SwiftPM forks, qooMeta, credits, Sparkle, releases |
| `stacknest-books.md` | StackNest books and the connector XPC |
| `book-loading-and-pages.md` | `BookLoader`, network volumes, `PageLoader`, PDF geometry, rotation, resource monitor, EPUB/PDF layout seed |
| `network-servers-file-browser-tree.md` | network servers in the file browser tree |
| `concurrency-io-sandbox-localization.md` | actor isolation, `FileSystem`, bookmarks/sandbox, localization |
| `persistence-and-saved-data.md` | SwiftData, row window, schema guard, reading state, saved-data JSON |
| `efficiency-rules.md` | per-window work only while on screen, FSEvents, unobserved stores |
| `home-collections-file-browser.md` | Home, collections and sync, file browser, file operations |
| `auto-rename.md` | auto rename |
| `relocation-and-feature-switches.md` | page keys and moves, what counts as a book, feature on/off switches |
| `metadata.md` | qooMeta metadata |
| `smart-library-and-inspector.md` | smart library, scroll memory, Finder tags, Home inspector |
| `opening-books-and-home-transfer.md` | book sequences, failed loads, copying books out of Home |
| `windows-menus-appearance.md` | menu bar bridging, closures/leaks, windows and tabs, selections, appearance sets |
| `ui-and-privacy-conventions.md` | quitting, waits, refusals, undo, private windows, secret folders, tooltips, frosted-glass outlines |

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
  **Only the specification goes here** (`docs/README.md` and the numbered chapters; `check-docs-links.sh` fails on anything else).
- `.claude/plans/`, `.claude/requirements.md` — Claude's own working notes (plans, studies, audits, reviews) and the requirements its
  plans are checked against. Moved out of `docs/` on 2026-12-24 (user decision: `docs/` is for the user to read). Records of their day:
  a request to check or update the documentation does not cover them.
- `scripts/ledger/` — **the resource-access ledger** (2026-12-13; `docs/16-resource-ledger.md`): which code touches which
  resource (files, settings, DB, network, shared state…) with what operation, built from the compiler's index. **Built and checked
  locally only** (2026-12-17, user decision: no documentation or ledger checks in CI; the released app is a local build, so the local
  Xcode is the reference): run `scripts/ledger/local.sh` before committing a change to app code. It fails only on differences that need
  judgment (the two identity tables below, the layer of symbols that wrap persistence, a new external symbol with no layer candidate,
  duplicate keys); other new or vanished items are listed in `check.log` and filled from the candidates. When investigating anything
  that touches resources, list the targets from these tables, not by grep.
  Two tables guard the identity common parts (`Services/Identity/` and the FileSystem window `Services/FileSystem/`, which holds volumes and bookmark resolution since 2026-12-17): `identity-dispositions.tsv`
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
  詳細は `docs/02-project-and-build.md`「CI」と `.claude/plans/file-browser-study.md` §1。

- **No feature manages file or folder paths on its own** (2026-12-06, user decision). A path, its symlink-resolved form, a
  bookmark, an inode, a device number or a volume UUID, and deciding whether an item is there or what happened to it (moved,
  renamed, deleted, in the Trash, volume not connected), following those changes, and normalizing or comparing paths all go
  through one common procedure. **One identity record per file or folder** that every feature refers to — sharing the code but
  keeping a copy of the record per feature or per row is not commonization. Where the common procedure lacks something a feature
  needs, propose extending it; never add per-feature handling. (A first attempt, PR #5, was discarded on 2026-12-08 and main
  was rebuilt from v1.90 + the Home UI and collection sync commits; on 2026-12-17 the sync's own path handling was absorbed — the
  `autoFolderVolume` column removed (the volume is the folder's item record), `AutoFolder.canonical` → `ItemFacts.realPath`,
  `syncFolderStatus`'s presence and volume checks → `ItemStatus.judgeFolder`; `CollectionStore.relocateAutoFolders` stays because it already uses the
  shared `FileSystemChange.relocator`.)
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
  form. (The flow gate that enforced this, `~/.claude/hooks/qoo_flow.py`, was removed on 2026-12-15 by user decision.)
  **One exception (2026-12-15, user decision, following the official guidance on fresh reviewers)**: checking a plan or a diff
  against the plan, `.claude/requirements.md` and the rules goes to the read-only subagent `.claude/agents/spec-conformance-reviewer.md`
  (tools Read/Grep/Glob only) before the result is reported. Claude still triages what it returns (accept, or reject with the reason).
- **Never build something whose review cannot converge** (2026-12-07/08, user decision; PR #5's review went past ten rounds). The
  causes were the implementation, not the lack of a table: new behaviour invented inside a refactor, rare-case branches added per
  finding, several entry points that invited bypasses, and one 39-commit PR. Keep such work in small stages, add no behaviour,
  states or rare-case branches the existing app did not have, and when a finding comes from something you invented, remove the
  invention instead of patching it. A "user × event" table is one tool for a mechanism other features use — not mandatory; if
  used, it covers only what the change touches.
- **Plans are generated, always with the same method and structure** (2026-12-15, user decision; replaced `docs/conventions/`,
  `docs/development-flow.md` and the flow gate, which had grown plans past what could be checked):
  - Generate the skeleton with `scripts/dev/make-plan.py` (the 7 tables are defined there and nowhere else); fill the cells. **The step
    order and the cell formats the checks require are in the script's top docstring — read it before starting a plan.** Tables and
    bullets only — no prose. **Every column names its reader** (code, a test, the user's decision, or a record the user asked for) in the
    script's `TABLES`; a column with no reader is not added — requirements are met by a column or by checking the result, never by more columns.
  - The user's standing requirements live in `.claude/requirements.md` (Q/P rows, each naming the column or result check that satisfies it);
    they are not copied into plans. A new requirement from the user gets a row there in the same reply; if nothing can hold it, change the
    script's tables first, and when the tables change, re-map every row of that file.
  - The touched-places list is generated into `<plan>.touch.tsv` from the resource ledger (built locally by `scripts/ledger/local.sh`) plus, for tests, compiler
    warnings from temporarily deprecated members — it is not part of the plan and is not filled by hand; table 5 lists only what the
    ledger cannot (new files, new functions, declarations whose type alone changes). Table 4 groups rows doing the same processing and
    picks the unified form that leaves the fewest differences, sending those to table 2 — unifying is the job, so a difference from main
    is not undone by default.
  - Checks: `--check` (structure, no blank "after", every row of tables 2–4 has a test, table 4 lists ≥2 candidates and picks the one
    leaving the fewest differences); before reporting an implementation, `--consumed` (changed files not in table 5 = unplanned change;
    an existing test whose expected values disappeared must belong to a table 2 row; app code that grew needs a table 2 "コードの量" row the
    user agreed to; table 3's entry points and table 6's tests exist) and `--count` (app code only, comments excluded, new files included).
  - Before any proposal, plan or report, answer the six questions in memory `before-proposing` (goal, the real thing from its source, each
    past mistake checked against the proposal, what it replaces, no promises — do it now or write it under the plan's「## 引き継ぎ」, and show
    the "past mistakes × proposal" table). The Stop hook `~/.claude/hooks/qooviewer_reply_language.py` blocks a reply with promise
    phrases or a proposal heading without that table.
  - The user agrees to tables 1 and 2 only.
  - **A diff that changes how often or how saved data is read or written, or how much runs on main, is measured before and after with
    the same test (thousands to tens of thousands of items) and the result goes in the commit message.**

- **Do not update README.md/MANUAL.md/CHANGELOG.md, and do not run `git commit`, unless explicitly
  instructed for that specific change.** Likewise, do not create release tags (e.g. `vX.YY`) unless
  explicitly instructed. **A request to "update the documentation" (ドキュメントを更新) is such an
  instruction and covers the whole set** — CHANGELOG.md (`[Unreleased]`), MANUAL.md, README.md, docs/, and
  this file as needed — not just docs/. It does not cover bumping `MARKETING_VERSION` or cutting a release.
- **CHANGELOG.md entries**: Keep a Changelog format, written in Japanese, and limited strictly to
  user-visible impact (what changed for someone using the app) — not implementation detail. Match the
  tone/granularity already in the file (short bullet per change, nested bullets for multi-part changes).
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
