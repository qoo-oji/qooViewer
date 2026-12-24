---
paths:
  - "qooViewer/Views/MetadataEditor/**"
  - "qooViewer/**/*Metadata*.swift"
---

<!-- CLAUDE.md の 551〜578 行目(2026-12-15 版)から原文のまま移した。公式の勧め(CLAUDE.md は 200 行未満)に従い、触るファイルに合わせて読み込まれるようにした。 -->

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
`MetadataGenerator` (one app-wide) derives values from file names and writes them** (2026-09-22, .claude/plans/metadata-generator-plan.md —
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
