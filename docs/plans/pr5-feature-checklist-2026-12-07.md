# PR #5: 同定の外の部分の点検表(2026-12-07)

網羅表(`file-identity-coverage-matrix-2026-12-07.md`)が保証するのは同定と追従の振る舞いだけ。PR #5 のそれ以外の変更(ホームの左ペイン・
コレクションの画面と同期・見つからない項目の一覧・取り消しの一覧・ホームのメニュー・環境設定・自動リネームの画面・ファイルブラウザ・
インスペクタ・メタデータの編集・読み込みと書き出しなど)は、1〜10 回目の拾い読みのレビューで見ただけだった。**機能のまとまり × CLAUDE.md の
決まり**の表を埋めて点検する(利用者の指示 2026-12-07。メモリ `review-loop-root-causes`・`analysis-frame-first`)。

## 1. 目的

PR #5 の同定の外の変更が、CLAUDE.md の決まり(コードの決まりと画面の決まり)を破っていないかを、まとまりごとに漏れなく確かめる。

## 2. 次元の点検

### 行(機能のまとまり)

`git diff --stat main...HEAD -- qooViewer` の 145 ファイルから、網羅表・差分の点検表で見たもの(同定の部品・付け替えの受け手)を除き、
画面と機能のまとまりで分けた。1 つのファイルが 2 つのまとまりに入るとき(`CollectionStore` など)は、そのまとまりに関わる部分だけを見る。

| 行 | まとまり | 主なファイル |
|---|---|---|
| G1 | ホームの左ペインの上の列・直前の本・履歴 | HomeLeftPaneHeader, WelcomeView, WelcomeLibraryPane, ClassicWelcomeView, HomeLastBookButton, RecentBooksPopover, ContentView, WelcomeTopBar(消したもの) |
| G2 | コレクションの左ペイン・グリッド・詳細 | CollectionSidebar, CollectionGridView, CollectionTile, CollectionDetailView, SelectionCheckmarkBadge, CollectionNameSheet, CollectionItemOpening, LibrarySettingsPopover, AddBooksPanel |
| G3 | コレクションの同期・自動登録フォルダ | CollectionSettingsPopover, CollectionAutoFolderRow, CollectionAutoFolderScanner, CollectionStore の同期の部分 |
| G4 | 見つからない項目の一覧・同期の確認 | MissingBooksCleanupSheet, MissingItemsDialog, MissingFolderMark, MissingFolderSettings の画面側, LocateOtherBooksSheet |
| G5 | 取り消しと、戻せなかったものの一覧 | DataUndoStack, DataUndoSteps(付け替え以外), DataUndoShortfallSheet, HostedSheet, WindowSheet |
| G6 | ホームのメニュー・メニューバー | HomeMenuCommands, HomeMenuState, HomeMenuDirectoryStore, QooViewerApp |
| G7 | 環境設定 | AccessPermissionsSettingsView, SecretFolderSettingsView, GeneralSettingsView, FileBrowserSettingsView, PanelSurfaceSettingsView, ResetDataSettingsView, LayoutSettingsView, BookExportFormatSettingsView, LibrarySettingsView, SettingsPane |
| G8 | 自動リネームの画面 | AutoRenameSettingsWindow, AutoRenameSheets, FileBrowserAutoRenameActions |
| G9 | ファイルブラウザ | FileBrowserPane, FileBrowserPathBar, FileBrowserTreeView, FileBrowserActions, FileBrowserLibraryActions, FileBrowserSecretFolderActions, FileBrowserAppKitParts, FileBrowserState |
| G10 | インスペクタ・スマートライブラリ | HomeInspector*, SmartLibraryPane, SmartLibraryViewState |
| G11 | メタデータの編集・本ごとの保存データの掃除 | MetadataEditorView, MetadataWorkspace, LibraryCleanupWindow, LibraryCleanupViewModel |
| G12 | 保存データの読み込み・書き出し・ストアの世代 | LibraryImportExportService, LibraryImportWindow, LibraryJSONSchema, SettingsBackup, StoreSchemaGuard, StoreHintMigration |
| G13 | ビューア・サイドパネルに触れた所 | ViewerView, SidePanelView, SidePanelLibraryTreeSection, ViewerViewModel, AppState, BookExportViewModel, BulkRenameBookmarksSheet, BookmarkListView |

### 列(決まり)

CLAUDE.md の決まりのうち、この差分の種類(画面・メニュー・設定・保存)に当てはまるものを固定で並べた。網羅表の列(出来事)は使わない
(同定の振る舞いは網羅表で済み)。

| 列 | 決まり(CLAUDE.md) |
|---|---|
| K1 | メインで重い処理・同期のファイル I/O をしない(1 万件での回数)。ブロックするファイル I/O は `FileIO` |
| K2 | await の後で、機能の旗・対象の存在・読み取り専用を確かめ直してから書く・尋ねる |
| K3 | 断った・失敗した入口は知らせる(ビープ以上、ふつうはトースト・警告) |
| K4 | 淡色の条件と断る条件が同じ(押せるのに何もしない、が無い) |
| K5 | シークレットウインドウでは書き込みの項目を淡色にする(消さない)。シークレットフォルダの本は記録しない |
| K6 | 機能の ON/OFF: 機能が OFF ならその項目は消え、その機能だけの仕事は止まる。ほかの機能を操作する項目は相手が OFF なら消える |
| K7 | メニューバー: 読む値は `MenuCheckmarkState` の値の写し(鍵に入力をすべて)。窓の物は弱く持つ。サブメニューの淡色は `MenuBarSubmenu` |
| K8 | 閉じた窓・状態を掴み続けない(閉包の弱い参照、`ViewerActionRelay`、`dismantleNSView` で外す) |
| K9 | ダイアログの作法(`WindowSheet`、題は 1 文で “…”、取り消しは左・Esc、取り消せない操作は赤で既定のボタン無し、OK は表示言語、4 つ以上は `ChoiceListSheet`) |
| K10 | 表示言語: コードで作る文字列は `String(localized:language:)`、メニューバーは `AppLanguage.menuBarLocale` |
| K11 | すりガラスの面の文字・アイコンは縁取り(`panelOutlinedContent` ほか)、選択の強調は `SelectionEmphasis` |
| K12 | ホームの操作の列・左ペインは、後ろの窓で 50%(`dimsInInactiveWindow`) |
| K13 | 切れうる名前は、かざすと全文(`.help` / 展開のツールチップ) |
| K14 | リストに目印の行を出すときは、見えていなければ真ん中へ(新しい一覧の決まり) |
| K15 | 保存データ: `@Model` を変えたら世代、消す操作は取り消せる、書き出しに入れるかを決める |
| K16 | CI の Xcode 26.6 で通る(Sendable・メインアクターの参照)、警告ゼロ |

外した列: 網羅表の出来事(同定の振る舞い ―― 網羅表で済み)・StackNest の決まり(この PR は StackNest に触れていない)。

### 枠のセルフレビュー

- **足りない行**: `git diff --stat` の 145 ファイルを、網羅表・差分の点検表で見たもの(同定の部品 ―― FileRecordStore・FileJudgement・
  FileRegistration・FileLocating・StoredBookLocator・BookRecordRelocator・各ストアの relocate・PathSpellings・StoreHintMigration の写し取り)と、
  G1〜G13 に振り分け、どちらにも入らないファイルが無いことを確かめた(Localizable.xcstrings は文言の列 K10 で全行に関わる)。
- **混ざった軸**: 列は 1 つずつ別の決まり。K4(淡色)と K5(シークレットウインドウの淡色)は、前者が「断る条件と同じか」、後者が「記録しない窓で
  書き込みを止めるか」で別の決まり。K6 と K2 は、前者が「項目が出るか・仕事が止まるか」、後者が「待った後に確かめ直すか」で別。
- **既存の基準との突き合わせ**: 列の言葉は CLAUDE.md のまま。振り分けは `review-findings-triage-gate` の基準。

## 3. 埋め方

行を 4 つに分け(G1〜G3・G4〜G7・G8〜G10・G11〜G13)、変更のコードを読んで各マスに 問題なし / 問題あり / 該当しない と根拠の行を書いた
(2026-12-07)。問題ありは、決まりを破る具体的なコードと利用者の場面の両方を示せるものだけ。問題ありは 1 件ずつコードで確かめ直し、振り分けの
基準で判定した(`pr5-review-triage-2026-12-07.md`「同定の外の点検表から」)。

## 4. 結果

**208 マス(13 行 × 16 列)のうち、問題ありは 7 マス**。ほかはすべて 問題なし か 該当しない(根拠つき)。

| マス | 問題 | 判定 |
|---|---|---|
| G10 × K3 | スマートライブラリの「フォルダを追加…」が本のフォルダをビープだけで断る | 直した(名前つきで知らせる) |
| G8 × K3 | 「このフォルダの規則を作る…」が、断られても黙って空の規則を作る | 直した(規則を消して知らせる)。テスト `createRuleForATrashedFolderLeavesNoRule` |
| G3 × K2 | 自動登録フォルダの欄の確定が、待った後に機能の旗を見ない | 直した |
| G3 × K9(と G7 の注記) | 登録を断る警告の題が、トースト用の共通の文言(2 文・名前が無い) | 直した(項目の名前つきの 1 文 ―― `FileRegistration.refusalTitle`。許可・自動登録フォルダ・シークレットフォルダの警告) |
| G2 × K14 | グループの欄が、選んでいるグループを見える位置へ寄せない | 直した(コレクションの一覧と同じ形) |
| G11 × K15 | 「場所を指定…」で外したコレクションの本が取り消せない | 掃除のウインドウは直した(`ownsDataUndoStack`)。メタデータの編集のウインドウは範囲外(自分の取り消しとぶつかる・まれ。コードにコメント) |
| G12 × K3 | 読み込みで断った本のメタデータ・読書位置を数えずに落とす | 直した(結果に数を出す)。テスト `metadataOfATrashedBookIsCountedAsRefused` |

**注記のうち UI として不適切なものも直した**(2026-12-07、利用者の指示「UI として不適切な箇所は修正して」。決まりの文面には反しなくても、
画面として不適切なら直す):

| 注記 | 直し |
|---|---|
| 書き出しの固定の保存先を断るのはビープだけ | 断った理由を名前つきの 1 文の警告で出す(`refusalTitle`。ほかの設定の断りと同じ)。登録以外の失敗はビープのまま |
| 見つからない項目の一覧の区切りの文字が表示言語に従わない | 行の詳しい情報の区切りを表示言語の文言にした(英 " · "、日「・」 ―― `List Detail Separator`)。規則の名前の並びは `formatted(.list(type: .and))` を表示言語で |
| 「完了」だけのシートが Esc で閉じない | 見つからない本の一覧(完了だけの形)と、戻せなかったものの一覧(OK だけ)を Esc でも閉じるようにした |

残りの 2 件も直した(利用者の指示「どちらも修正して」。照らし直すと、どちらも CLAUDE.md の文面に当たっていた ―― 振り分けは
`pr5-review-triage-2026-12-07.md` の最後の節):

| 注記 | 直し |
|---|---|
| コレクション機能が OFF でも「場所を指定…」がコレクションの行を引き、「コレクションから外しますか」を尋ねる(G4・G11 × K6。OFF の間は `CollectionItem` を引かない決まり) | OFF なら引かず・尋ねない。尋ねている間に OFF になったら外さずに鳴らす。付け替えそのもの(保存データを正しく保つ側)は OFF でも流れ、外さなかった行は ON に戻すと起動時の確認に出る。テスト `blockedBooksAreNotOfferedWhileTheLibraryFeatureIsOff` |
| 保存データの読み込みで、自動登録フォルダの `shouldImport`(`fileExists`)をメインで呼ぶ(G12 × K1) | ほかのパスだけの設定と同じ `BackupFolderPaths.importable`(FileIO の上)にした。入れる・落とすの答えは変わらない(既存のテストのまま) |

**直した分の点検**(メモリ `review-loop-root-causes`: 直した行だけを同じ列で確かめる): 7 つの直しを K1〜K16 で見直した。
メインの負担(K1)は辞書の引きと文字列だけ、待った後(K2)は G3 で足した確かめのほか新しい待ちは無い、知らせ(K3)・ダイアログ(K9)は
表示言語の既存の文言を使う(`refusalTitle` は「場所を指定…」の断りと同じ訳済みの 2 文言)、閉包(K8)は弱く持つ既存の形のまま、
CI(K16)は手元のビルド・テストで警告ゼロ。掃除のウインドウに積み場所を持たせた件は、そのウインドウに自分の取り消しが無いことを確かめた
(編集メニューの取り消しが積み場所へ向いても、ほかの取り消しを奪わない)。新しい問題は無い。
