---
paths:
  - "qooViewer/Views/MetadataEditor/**"
  - "qooViewer/**/*Metadata*.swift"
---

(docs/07「書誌メタデータ」)
- Only authors, source and info hold several values (`holdsSeveralInQooViewer`). Read stored edits through `Confirmation.restrictedToQooViewerFields`.
- Only `MetadataGenerator` derives values from file names and writes them; it never writes locks, edits or rule sets. Everything else writes row state (`BookMetadataRowState`) or records books in `MetadataCorpusStore`.
- `isLocked` freezes a row; unlocked rows keep `editsData` and the rule set. Delete Metadata removes the row and does not remember it.
- The corpus keeps books of a feature that is off. `pruneParsedOnlyRows` collects `KnownBooks` without metadata rows.
- Books under a secret folder are never registered.
- Titles elsewhere come from `BookTitleResolver`.
- "Edit Metadata…" in the Edit menu always opens the window (`MetadataEditorReveal.shared`); in context menus it opens the Home inspector.

Why, history, measurements: `.claude/notes/metadata.md` — open only when changing one of these rules or when one seems wrong.
