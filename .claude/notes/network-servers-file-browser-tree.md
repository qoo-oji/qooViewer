# network-servers-file-browser-tree

`.claude/rules/network-servers-file-browser-tree.md` の理由・経緯・実測・実装の説明(2027-01-01 に分けた時点の全文)。守る決まりは rules が正。

## Network servers in the file browser tree (2026-10-25; docs/10「ネットワークのサーバとボリュームの接続」, docs/15)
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
