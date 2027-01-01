---
paths:
  - "qooViewer/Views/Welcome/Inspector/**"
  - "qooViewer/**/FinderTag*.swift"
  - "qooViewer/ViewModels/CoverOverrideController.swift"
  - "qooViewer/Services/SmartLibraryScanner.swift"
---

**Finder tags** (docs/14「インスペクタ」)
- Read with `getxattr`, not `URL.tagNames` or Spotlight. `EPERM` means denied, not "no tags".
- Write through `FinderTagStore`: re-read, set the array and `FinderInfo`'s colour, read back. Clear with `NSURL`'s `[]`, never `removexattr`.
- Network volumes are view-only, judged after following links step by step. Read-only mode and private windows dim editing.
- Do not read a protected place the user has not entered (`DirectoryProbe.isOffLimitsUnentered`). Remote reads go through `HomeInspectorReads`.
- A queued edit or half-typed name belongs to the item it was typed for. Tag names use Finder's language. No exFAT test.

**Inspector**: fields are written on focus loss and when the pane goes away. Private windows only look. Previews never read unentered or remote places. Image drops go through `HomeInspectorCoverDrop`; `.onDrop` inside its ScrollView never fires.

Why, history, measurements: `.claude/notes/smart-library-and-inspector.md` — search it by name only when changing one of these rules or when one seems wrong.
