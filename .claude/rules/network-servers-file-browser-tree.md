---
paths:
  - "qooViewer/**/Network*"
  - "qooViewer/**/Volume*"
  - "qooViewer/Views/FileBrowser/*Tree*"
  - "NetworkVolumeConnector/**"
  - "qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift"
  - "qooViewer/Services/FileSystem/ReadableFile.swift"
---

(docs/10「ネットワークのサーバとボリュームの接続」, docs/15)
- `fileBrowserShowsNetwork` stays OFF by default.
- Browsing and mounting live only in `NetworkVolumeConnector.xpc`; the app has no network entitlement. Its Info.plist keeps `JoinExistingSession`. It mounts only names it currently sees.
- macOS's own dialogs handle sign-in, share choice and mount failures: never add a second alert.
- `NetworkServerDirectory` browses again on app activation and keeps the last list.
- Unmount through `VolumeUnmounting` / `FileBrowserActions.ejectVolume`: release `StagedFileRegistry` holds first; refuse while a viewer has a book there or `RunningWorkRegistry` has work.
- The eject button stays inside the name cell (accessibility).

Why, history, measurements: `.claude/notes/network-servers-file-browser-tree.md` — open only when changing one of these rules or when one seems wrong.
