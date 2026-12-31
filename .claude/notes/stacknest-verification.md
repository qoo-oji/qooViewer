# StackNest との通しの確認

`.claude/skills/drive-app/references/stacknest.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

## 目次
- stacknest-e2e-with-own-build

## stacknest-e2e-with-own-build

StackNest との通しの確認は、clone を別の bundle id(`app.shelfsmith.stacknest.qootest`)でビルドして自分で行う。

## How to apply
**How to apply:**
- 写しに当てる変更: bundle id、`Application Support/StackNest` を書く 4 か所(BookReference・OfflineStore・RemotePageCache・RemoteLibraryWindowContainer)を別名に、`CFBundleDocumentTypes` を外す、`SUEnableAutomaticChecks: false`、分散通知で `openInExternalViewerSyncing` を呼ぶ口と使い捨てライブラリの作成(`LibraryBundleCreator.createEmpty` + `insertBookReturningID`)。
- `xcodebuild` には **`-packageAuthorizationProvider netrc`** を付ける(無いとキーチェーンのダイアログが出る)。
- 開き直しの券は StackNest の設定「外部ビューアからの開き直しを許可する」が**既定オフ**。値だけ書いても秘密が無く券が付かない → `ViewerReopenSetting.setAllowed(true)` を呼ぶ。
- 部品の起動の相手は bundle id 固定なので、終了中からの起動は qooViewer 側の `launcher` を一時的に差し替える。
- 制御口の `menu`・`performMenuItem` は履歴の項目が古いまま。履歴の項目は AXUIElement で読んで押し、**題名で選ぶ**(先頭を押すと利用者の本に当たる)。
- 始める前に Debug の default.store*・MetadataCorpus などと設定を控え、終わったら戻す。
