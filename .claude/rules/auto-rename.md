---
paths:
  - "qooViewer/**/AutoRename*"
  - "qooViewer/**/AutoRename*/**"
---

- Auto rename runs outside `FileBrowserOperations`, is not started under tests and pauses in read-only mode.
- Never touch a target until its current contents are confirmed. Wait for writes to settle: this app's unfinished-item date, Finder's `brok`/`MACS` marker, whole-tree snapshots for folders.
- Name rules apply to the name without its registered extensions.
- Turn off only targets whose folder is gone on a volume with the same UUID.

Why, history, measurements: `.claude/notes/auto-rename.md` — open only when changing one of these rules or when one seems wrong.
