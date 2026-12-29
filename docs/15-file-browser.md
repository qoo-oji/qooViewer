# 15. ファイルブラウザ ―― ホームのもう1つのモード

改善要望7(2026-09-13〜)。ホームの左ペインの最上部のボタン(2026-12-05 までは画面いちばん上の帯の左端のボタン)で、
本棚([14](14-library-collections.md))・スマートライブラリと**Finder の代わりに使えるファイルブラウザ**を切り替えます。検討の経緯と決定事項は
[.claude/plans/file-browser-study.md](../.claude/plans/file-browser-study.md)、段階ごとの計画と引き継ぎは
[.claude/plans/file-browser-plan.md](../.claude/plans/file-browser-plan.md) にあります。この章は**いま入っているもの**の説明です。

> **呼び名と形の変更(2026-12-05、利用者の決定)**: UI の「ライブラリ」は、機能としては「コレクション」、個々のものは
> 「コレクショングループ」に改めた(コードの型名・設定キーはそのまま。「スマートライブラリ」は変えていない。→ [14](14-library-collections.md))。
> 同じ日に、画面いちばん上の帯(トップバー。`WelcomeTopBar`)を無くして並んでいたものを各画面の左ペインの最上部
> (`HomeLeftPaneHeader`)へ移し、コレクションの画面の編集モードを無くした。この章の日付つきの記述に出てくる「帯」「チップ」
> 「編集モード」「ライブラリ」は、その日までの形と名前の記録(進捗の帯・選択の帯・パスバーの帯は別のもので、今もある)。

| 段階 | 内容 | 状態 |
|---|---|---|
| 0 | 蔵書の名前を出さない仕組み(→ [02](02-project-and-build.md)) | 済 |
| 1 | 環境設定の整理・帯の 2 ボタンの撤去 | 済 |
| 2 | ファイル操作エンジン(UI なし) | 済 |
| 3 | 画面(読むだけ): モード切替・ツリー・リスト・アイコン・操作列・パスバー・開く・新規タブ/ウインドウ・環境設定 | **済(2026-09-13)** |
| 4 | 書く操作の UI | **済(2026-09-14)**。4a: コピー/カット/ペースト・ゴミ箱・新規フォルダ・名前の変更・取り消し・進捗の帯。4b: D&D・アイコン表示の名前の変更と type-select・置き換えと退避の復旧・ロックされた項目の確認・ツリーの自動展開・取り消せない移動の確認・見つかった問題 11 件の修正(計画 §4.15) |
| 5 | 一括リネーム | **済(2026-09-14)** |
| 6 | 圧縮・展開 | **済(2026-09-14)**。実装・自動テスト・実機確認(計画 §6.1) |
| 7 | サムネイル | **済(2026-09-14)**。7a(本・画像・画像フォルダの絵とキャッシュ)・7b(動画・よく使う項目の配下の事前生成)。実装・自動テスト・実機確認(計画 §7.1・§7.2) |
| 8 | 既存機能との接続 | **済(2026-09-14)**。実装・自動テスト・実機確認(計画 §8.1・§8.2) |
| 8.5 | 読み取り専用モード | **済(2026-09-14)**。実装・自動テスト・実機確認、実機で見つけた問題 2 件の修正(計画 §8.5.1)。そのあとブランチ全体のコード監査と修正(計画 §8.5.4) |
| 9 | 検証と文書 | **文書は済(2026-09-14)**。実機の検証が残り(計画 §9.1 の一覧) |

## 構成

```
WelcomeView(PanelSurface.welcome)                    ← いちばん上の帯(WelcomeTopBar)は 2026-12-05 に廃止
 └─ mode == .shelf   → WelcomeLibraryPane(コレクションの画面。→ 14)
    mode == .smart   → SmartLibraryPane(→ 14)
    mode == .browser → FileBrowserPane
        ├─ HomeLeftPane(幅は 3 つの画面で共通の WelcomeLibraryState.leftPaneWidth。幅のドラッグも持つ ―― resizablePane)
        │    ├─ HomeLeftPaneHeader: [◀ 直前の本へ戻る][履歴から開く] | [ファイルブラウザ][スマートライブラリ][コレクション]
        │    ├─ WelcomeSeparator(横)
        │    └─ FileBrowserTreeView(NSOutlineView): ボリューム / ホームフォルダ / よく使う項目 ＋
        ├─ WelcomeSeparator(縦)
        └─ 右: 操作列 [‹ › ↑] | 検索欄(中央) | [大きさ(アイコン表示のみ)][アイコン][リスト][並べ替え][インスペクタ]
               FileBrowserListView(NSTableView) / FileBrowserIconView(NSCollectionView)
               FileBrowserPathBar(NSPathControl)
```

左ペインの最上部のボタン列(`HomeLeftPaneHeader`)は 3 つの画面で共通で、並び・OFF の機能のボタンを出さない決まり・共通の幅は
[14](14-library-collections.md)「ホームの構成」。ファイルブラウザに関わる点だけ:

- **左ペインの幅**は `WelcomeLibraryState.leftPaneWidth`(`qooViewer.welcome.leftPaneWidth`。200〜480pt、既定 220pt)。2026-12-05 までは
  `FileBrowserState.treeWidth`(`qooViewer.fileBrowser.treeWidth`)で、この画面だけの値だった。共通の値の最初の値として 1 度だけ
  読まれる以外、古い鍵はもう使わない。
- **ファイルブラウザだけ ON のホームにも、ボタン列は出る**(「直前の本へ戻る」・「履歴から開く」・「ファイルブラウザ」の 1 つ)。
  2026-12-05 までは帯が無く、本を閉じて戻るとファイルブラウザが直前の本を選んで見せていた(下の「ファイルブラウザ機能の ON/OFF」)。

| 型 | 置き場所 | 寿命 |
|---|---|---|
| `WelcomeLibraryState.mode`(`WelcomeMode`) | ViewModels | ウインドウごと。`qooViewer.welcome.mode` に保存し、次のウインドウは前回のモードで始まる |
| `FileBrowserState` | ViewModels | ウインドウごと(`ContentView` の `@StateObject`)。現在のフォルダ・一覧・選択・戻る/進む・表示形式・並べ替え・`FileCommandStack` |
| `FavoriteLocationStore` | ViewModels | アプリ全体(`AppStores`)。よく使う項目(パスだけ) |
| `FileBrowserListing` / `FileBrowserEntry` / `FileBrowserLoadError` | Services/FileBrowser | 一覧の読み取り(nonisolated、`FileSystem` の上で呼ぶ) |
| `FileBrowserActions` | Views/FileBrowser | ペインの `@State`。3 つの一覧が共有する「開く」などの口(相手は全部 weak。値の `OpenWindowAction` だけはペインが消えたら外す) |
| `WindowContentRequest` | Models | 本のウインドウの提示値(`book` / `browse`) |
| `FileBrowserOperations` | ViewModels | ウインドウごと(`FileBrowserState.operations`)。書く操作の窓口(→「書く操作」「操作エンジン」) |
| `FileBrowserThumbnailProvider` / `FileBrowserVideoThumbnailWarmer` | Services/FileBrowserThumbnails | アプリ全体(`AppStores`)。アイコン表示の絵と、よく使う項目の中の動画の絵の先回り(→「サムネイル」) |
| `AutoRenameStore` / `AutoRenameActivityLog` / `AutoRenameService` | ViewModels / Services/AutoRename | アプリ全体(`AppStores`)。自動リネームの規則・実行ログ・実行役(→「自動リネーム」) |
| `ReplaceBackupRecovery` | Services/FileOperations | 起動時に 1 回(`QooViewerApp`。テスト中は動かさない)。1.94 までの版が「置き換える」の途中で落ちて隠しフォルダに残した元の項目の復旧(今の版は新しい記録を作らない) |

## 操作エンジン(段階 2)

画面を持たない層。qooLibrary の同名の型を写し、計画 §2 に合わせて変えた。書く操作はすべて上から順にこの経路を通る。

```
FileBrowserOperations(ウインドウごと。1 本ずつ直列・確認の受け渡し・読み取り専用の入り口)
 └─ FileCommandStack(ウインドウごと。深さ 50・完了の音)
     └─ FileCommand: MoveFiles / CopyFiles / RenameFile / BulkRenameFile / TrashFiles /
                     DeleteFilesImmediately / CreateFolder / CompressFiles / ExtractArchives / Composite
         └─ FileItems(Services/FileItems/。状態を持たない actor。段取りだけ。ファイルへは窓口の口だけで触る)
             ├─ FileSystem.run …… ブロッキングする I/O はすべてこの上(投入ごとの serial queue)
             ├─ beginPlacing / finishPlacing + PendingItem …… 利用者の場所に項目を置く唯一の手順(→「項目を置く手順」)
             ├─ FileCopyEngine …… 木は copyfile(3)、ファイルは 1 つずつ clonefile か fcopyfile。進捗・中止
             ├─ FileOperationPreflight / ProgressTracker / MoveVerification …… 総量・空き容量・パス長・運ぶ間に元が変わったか
             ├─ VolumeTable / TrashAvailability / FileOperationEnvironment …… マウント表・ゴミ箱の有無・本物のゴミ箱か pseudoTrash か
             ├─ ReplaceBackupJournal …… 1.94 までの版が残した「置き換える」の退避の記録(読んで片付けるだけ)
             └─ ZipCompressor / ArchiveExtractor / ArchiveExtractionPlan …… 圧縮・展開(段階 6)
```

| 決めごと | 中身と理由 |
|---|---|
| ブロッキングは `FileSystem` の上 | `Task.detached` は協調プールの上で、応答しない共有(SMB 30 秒・NFS hard は無限)がプールごと止める。決まった本数のキューを使い回すとデッドロックする(qooLibrary)。例外はアプリのディスクキャッシュの読み出し(`FileSystem.run(touching: .appContainerOnly)`、決まった 4 本): 互いを待たず、コンテナの中だけを読むので待ち合わない。投入ごとの実行先では一覧の一度の頼みの数だけスレッドが立った(400 件で 403 本、2026-12-17 の実測)。借りたスレッドでは `Task.isCancelled` が常に false なので、取り消しは `Cancellation.isRequestedInCurrentScope` で読む。`withDeadline` は**待つのをやめるだけ**(I/O は止まらない) |
| actor は状態を持たない | I/O の間 actor を手放しても正しさが崩れず、1 件のハングが他の操作を巻き添えにしない。同時に走る操作の交錯は、`RENAME_EXCL` / `COPYFILE_EXCL` / `O_EXCL \| O_NOFOLLOW` が「取りこぼした衝突で書き潰す」ことを防ぐ(最悪 EEXIST)。exFAT は `RENAME_EXCL` に ENOTSUP を返すので、上書きしない別の手順へ落ちる。`static` メンバは「ブロッキング側」、素のメソッドは「段取り側」と読める |
| 「どこか」はマウント表で答える | `resourceValues` / `statfs(path)` は相手のファイルシステムへ問い合わせる。`VolumeTable`(`getmntinfo_r_np(MNT_NOWAIT)`)はカーネルの控えを写すだけ。ボリュームの同定は `volumeIdentifier`(`st_dev` はマウント順で変わる) |
| 結果は受領書 + 失敗 | 一括の移動・コピーは投げ切らず、動いた分の受領書(`TransferReceipt`)と失敗(`FailedItem`)を 1 つの結果(`TransferOutcome`)で返す。1 件も動かなかったときだけ投げる。衝突の「すべてに適用」は 1 回の操作の中でエンジンが覚える(`ConflictDecision`) |
| 取り消しは自前のスタック | `NSUndoManager` を使わない ―― 取り消しが非同期で、部分的にしか戻らないことがあり、「戻らなかった」を必ず見せ、進捗と中止も要る。投げた操作は積まない、部分的に済んだ操作は積む(動いた分を戻せるように)、部分的な取り消しは redo に積まない。取り消しの直前に `FileIdentity`(デバイス + inode + 作成日時)を突き合わせる(→「書く操作」) |
| 進捗は 100ms に間引く | 項目の切り替わり・完了・項目の最初のバイトは間引かない。1 バイトも書かないと分かっている操作(同じボリュームの移動)とクローンで済むコピーでは総量を数えない |
| ゴミ箱 | `NSWorkspace.recycle`(サンドボックスでも実際のホームフォルダの `~/.Trash`)。完了が来ない環境があるので 120 秒で待つのをやめる。ゴミ箱の有無は `TrashAvailability`(→ [10](10-sandbox-and-security.md#ゴミ箱と使い捨てボリューム改善要望7-段階-22026-09-13-実測)) |
| テスト | `FileOperationEnvironment.pseudoTrash(at:)` で本物のゴミ箱に触れない。例外は 1 つ(2026-12-18、利用者の判断): `DisposableVolumeTrashTests` は使い捨てボリュームの中の項目だけを、そのボリュームの `.Trashes` へ本物の口(`live` をボリュームの中に限ったもの)で送り、送ったものを消す(`~/.Trash` には入らない)。置き換えの記録もテストごとの使い捨て。別ボリュームの経路は使い捨てボリュームの上(→ [02](02-project-and-build.md#テストターゲットqooviewertests)) |

## 帯と操作列の見た目(2026-09-13、ユーザー指示)

- **切り替えのボタン**は、2026-12-05 から左ペインの最上部のアイコンのボタン(`folder`。名前はツールチップ。サイドパネルのモード切替と
  同じ形 ―― `PanelModeIconButton`)。2026-09-13 からその日までは、帯の**「ファイルブラウザ」と文字で出す**ボタン(先頭に小さな
  フォルダのアイコン)で、ライブラリのチップと同じ形・地、**幅は文字に合わせて**いた(当時の判断: アイコンだけのボタンは、何に
  切り替わるのか読めなかった)。帯を無くして左ペインの幅(200pt〜)に収めるために、サイドパネルと同じアイコンの列にした(利用者の指示)。
- ボタン列の中の区切り、ボタン列の下、ツリーと右ペインの間は **`WelcomeSeparator`**(文字色 28% の 1pt の線 +
  `.panelOutlinedContent()`)。標準の `Divider`(`separatorColor`)はすりガラスの上で薄く、境目が読み取りにくかった
  (帯の頃は、切り替えボタンとライブラリの並びの間・帯の下)。右ペインの中(操作列の下・パスバーの上)は標準の `Divider` のまま。
- アイコンの大きさのスライダーは**アイコン表示のときだけ出し、列の左端(表示切替のボタンの左)に置く**。列は右端に揃えてあるので、
  出し入れしても表示切替・並べ替えのボタンが動かない。検索欄は `WelcomePaneHeaderLayout` が行の中央に置くので動かない。
- **本を開いてホームへ戻っても、一覧とツリーは離れたときの姿**(2026-09-27、利用者の報告と指示)。ホームの画面は本を開いている
  間は捨てられ、戻ると作り直される。右の一覧(リスト・アイコン)は捨てるときにスクロール位置を `FileBrowserState` に控え、同じ
  フォルダのまま作り直されたらそこから見せる(`saveScrollOrigin` / `HomeWheelScrollView.restoreScrollOrigin`。戻すときは残っている
  「見せて」の依頼を済んだことにする)。控えにはその時点のスクロールの依頼の印と選択の版も入れ、**控えた後にもう一方の表示で
  依頼が出ていれば控えを使わずに依頼を拾い、選択だけが変わっていれば選んだ項目を見せる**(`takeSavedScrollRestoration`。2026-10-04 の
  監査 FBU-8 ―― 表示形式を切り替えて選択を動かしてから戻すと、古い位置へ戻って選んだ項目が見えなかった)。左のツリーは開いている行(根 + パス)と位置を控え、上から 1 段ずつ開き直してから位置を戻す
  (`FileBrowserTreeView` の型コメント「作り直しても開き具合と位置は残す」)。どちらもウインドウごとで、アプリを終えれば消える。
  ボリュームの行は前に読んだ一覧から始め、読み直した結果で差し替える(`FileBrowserState.treeVolumes`。2026-12-28 ―― 以前は読み終えるまで無く、出てから下の
  行がずれた)。
  戻す間は一覧を透明にし、戻し終えてから見せる(2026-09-27、表示の切り替えの監査の 10。`HomeWheelScrollView` はレイアウトの中 ――
  描く前 ―― で戻せればその場で戻す。ツリーは開き直しが終わるまで、長くて 0.5 秒)。アイコン表示のサムネイルは、メモリに
  あればセルを作るときに入れる(`FileBrowserThumbnailProvider.cachedThumbnail`)。
- **後ろのウインドウのリストをダブルクリック**したときは、その行を選んでから開く(2026-09-27。1 回目のクリックはウインドウを前に
  出すのに使われ、表は選択を変えずにダブルクリックを送るので、前に選んでいた行が開いていた)。
- 右端の列の並びは **(アイコン表示のときだけ)大きさのスライダー → 表示切替(アイコン → リスト)→ 並べ替え → インスペクタ**
  (2026-12-05。それまでは最後が検索のボタンで、インスペクタのボタンは帯の右端 ―― 帯の無いファイルブラウザだけのホームでだけ
  検索の右に置いていた)。スマートライブラリも同じ順(並べ替えのあとに束ねる)で、
  表示メニュー・空きスペースの右クリック「表示」もアイコン → リスト(Finder と同じ。2026-09-27、利用者の指摘 ―― それまでは
  ファイルブラウザがリスト → アイコン、スマートライブラリは表示切替と並べ替えの間に束ねるが挟まっていた)。

## 操作列の中央と検索(2026-09-13、ユーザー要望。2026-12-05 に改めた)

- **行の中央は検索欄**(`WelcomeSearchField`。「このフォルダを検索」。**いつも出ている**)。2026-12-05、利用者の指示 ――
  スマートライブラリ・コレクションの画面と同じ置き方。欄は不透明な地を持つので輪郭は掛けない。
- **⌘F は中央の欄へ焦点を入れる。Esc は文字を消して焦点を外す**。Esc は `WelcomeSearchField(onEscape:)` で**欄そのものに**付ける
  (外側の `.onExitCommand` には欄が Esc を受けて届かなかった。実測)。
- **2026-12-05 までの形**(記録): 行の中央は**いまのフォルダの名前**(パスの綴りのまま。`/` だけは起動ディスクの名前、コンピュータは
  「コンピュータ」。`.panelOutlinedContent()`)で、検索は右端の虫眼鏡のボタンだった。押すと幅 200 の欄に広がって焦点が入り、欄が空のまま
  焦点が外れたらボタンへ戻った(文字が入っている間は欄のまま ―― 絞り込み中だと分かるように。ユーザー決定 2026-09-13)。
  フォルダの名前はタイトルバー(タブを出していればタブ)にも出ていて、同じ情報のために場所を使っていたので、名前はタイトルバーに
  任せた(`WindowTitle`。body でファイルシステムに問い合わせない決まりはそちらに残る)。

## 「移動」メニュー(2026-09-13、ユーザー要望)

ファイルブラウザが出ている間(`MenuCheckmarkState.fileBrowser.navigation` が nil でない間)、「移動」メニューの中身が
`FileBrowserGoMenuItems` に入れ替わる。**この機の Finder の「移動」メニューを AX で読んだ並びとキー**:
戻る ⌘[ / 進む ⌘] / 内包しているフォルダ ⌘↑ / 起動ディスクを選択 ⇧⌘↑ ― 書類 ⇧⌘O / デスクトップ ⇧⌘D / ダウンロード ⌥⌘L /
ホームフォルダ ⇧⌘H(⌥ でライブラリ)/ コンピュータ ⇧⌘C / アプリケーション ⇧⌘A / ユーティリティ ⇧⌘U ― フォルダへ移動… ⇧⌘G。

- 置かないもの(qooViewer に無い機能。ユーザー指示): 最近の項目・最近使ったフォルダ・AirDrop・ネットワーク・iCloud Drive・共有・
  サーバへ接続、「内包しているフォルダ」の ⌥ / ⌃ の代替。
- 標準の場所は**実際のホームフォルダ**の下(`FileBrowserStandardLocation`)。開く前に触って確かめない(TCC の引き金になる)。読めなければ
  右ペインの「アクセスを許可…」、書類・デスクトップは TCC の確認も出る。
- 「フォルダへ移動…」(`FileBrowserGoToFolderSheet`): `/` か `~` で始まるパスだけ。候補は、打った名前とフォルダの名前を
  `FileNameValidation.foldedForComparison`(ボリュームと同じ比べ方)で比べる。`~` は実際のホームフォルダに読み替える。移る先は
  ディスク上の名前の書き方(大小文字・正規化)に直す(`FileBrowserListing.onDiskSpelling`、2026-10-10 ―― 下の「ツリーのサブフォルダの並び」)。
  フォルダが無ければシートを閉じずに知らせる。読む権限は確かめない。確かめている最中の「キャンセル」・シートが消えたら、確かめ終わっても
  移動しない(`checkTask` を取り消す)。確かめている間の Return の 2 度押しも 2 本目を走らせない(2026-10-04 の監査 FBU-6)。
- 項目の数が変わるのは本を開く・閉じる・本棚と切り替えるときだけ(メニューを開いている最中には起きない)。
- ほかのメニューのファイルブラウザの項目(2026-09-15): ファイルメニューに開く ⌘↓・このアプリケーションで開く・名前を変更・ゴミ箱に入れる ⌘⌫・
  圧縮・展開・よく使う項目に登録、編集メニューにここに項目を移動 ⌥⌘V・検索 ⌘F、表示メニューに表示形式・並べ替え・拡大/縮小・表示する列、
  「ホーム」メニューにコレクションを作成・コレクションに登録。可否は右クリックと同じ判定。割り振りとキーの振り分けは
  [09](09-ui-and-windows.md#メニューバーのホーム画面の項目)。

## フリックとサイドボタンでの戻る / 進む(2026-09-21、ユーザー要望)

トラックパッドの左右フリックとマウスのサイドボタンで、履歴の前後のフォルダへ移る。判定は `FileBrowserNavigationGesture` /
`FileBrowserSwipeTracker`(画面に依らない。テストあり)、イベントを受けるのは `FileBrowserNavigationGestureMonitor`
(`FileBrowserPane` に `.modifier(FileBrowserNavigationGestures(…))` で 1 つ)。操作は一覧のキー(⌘[ / ⌘])と同じ口
(`FileBrowserEditResponding.perform`)へ渡すので、戻り先が無ければ何も起きない。

- **向きはブラウザ(Safari・Chromium)と同じ: 中身が右へ動く向き = 戻る。**
  - 2 本指: 「ページ間をスワイプ」が 2 本指のとき、その操作は `.swipe` ではなく `.scrollWheel` の並びで届く(ビューアの調査。
    [09](09-ui-and-windows.md))。指が触れてから離れるまでの `scrollingDeltaX` / `Y` を積算し、**離れたときに 1 回だけ**判定する
    (正 → 戻る、負 → 進む)。`scrollingDeltaX` には「ナチュラルなスクロール」が織り込まれているので反転しない。
  - 3 本指 / 4 本指: `.swipe` の `deltaX` が正 → 戻る、負 → 進む(Chromium の `swipeWithEvent:` と同じ)。
  - マウス: ボタン 3 → 戻る、ボタン 4 → 進む(ドライバ無しのマウスが送る番号)。押し下げを同じウインドウで見たボタンを離したとき。
    ドライバがボタンを ⌘[ / ⌘] などのキーへ割り当てている場合は、そちらのキーとして届く。
- しきい値は横 20pt 以上かつ横 > 縦 × 2。ビューアのページ送り(横 10pt、横 > 縦)より厳しいのは、誤って移動すると一覧ごと変わるため。
- **横にスクロールできる一覧の上では、端にいるときだけ。** リスト表示は列が収まらないと横にスクロールする。フリックを始めた時点で
  ポインタの下の `NSScrollView` がその向きにまだスクロールできるなら移動しない(AppKit のスワイプ追跡と同じ約束)。
- システム設定の「ページ間をスワイプ」がオフでも 2 本指は効く(ビューアのフリックと同じ扱い)。ビューアの環境設定
  「トラックパッドのフリックでページを送る」(`treatTrackpadFlickAsWheel`)とは連動しない。設定項目は無い。
- 受け取る範囲は**そのウインドウ全体**(ツリーや操作列の上でも。Finder と同じ)。ペインが出ている間だけモニタを付けるので、
  本を開いている間・本棚の間は働かない。シートが出ている間(`attachedSheet`)も働かない。
- イベントは消費しない(一覧のスクロールや `FileBrowserNameClickRename` の押し下げの監視をそのまま働かせる)。例外は、移動を起こした
  フリックの**慣性のぶん**だけ ―― 通すと、移った先の一覧が勢いで横へ流れる。
- 実機で確かめたこと(2026-09-21): マウスのサイドボタンでの戻る / 進む(ユーザー確認)。フリックの向きとしきい値は実機の報告待ち
  (合成イベントでは送れない。判定の規則はテストで固定してある)。

## ホイールのスクロール量(2026-09-23、ユーザー要望)

**物理マウスホイール 1 ノッチで動く量**を、リスト表示は「行数」、アイコン表示は「グリッドの行数」で決める
(環境設定「外観」▸「ホーム」▸「スクロール」。設定そのものは
[14](14-library-collections.md#環境設定json削除) と `AppearanceSettings.homeListWheelScrollRows` /
`homeGridWheelScrollRows`)。実装は `Views/Welcome/HomeWheelScroll.swift` で、ホーム画面の一覧すべてが共有する。

- **なぜ要るか**: 高解像度スクロールに対応したマウス(いまどきのものはたいていそう)は、物理ホイールでも
  `hasPreciseScrollingDeltas == true`・`scrollingDeltaY = ±13.0` で届く。AppKit はその 13pt をそのまま動かすので、
  **行の高さやセルの大きさに関わらず 1 ノッチ 13pt** にしかならず、アイコンを大きくしても手応えが変わらなかった。
- **対象は物理ホイールだけ**。判定はアプリの他の箇所と同じ `phase` / `momentumPhase` が空か
  (`HomeWheelScroll.isWheelOriginated`。実測値と、以前 `hasPreciseScrollingDeltas` で見ていた誤りの経緯は
  そのコメント)。トラックパッドは 1 回の操作が細かいイベントの連なりで届くので
  「1 回ぶん」に意味が無く、素通しする。**`deltaX` が載っているイベント(⇧+ホイール・チルト)も素通し**(横を取りこぼさないため)。
- **ノッチ数は `deltaY`**(機器によらず 1 ノッチ = ±1 に正規化されている)。速く回したときに AppKit がまとめてくる
  複数ノッチぶん(実測 -3〜-6)はそのまま掛けて加速を活かす。アニメーションは付けない。
- **受け方は 2 通り**。
  - AppKit の一覧(リスト・ツリー・アイコン表示、スマートライブラリのリスト)は `HomeWheelScrollView`
    ―― `scrollWheel` を上書きした `NSScrollView`。1 ノッチぶんの距離は**値**で持ち、`updateNSView` が毎回入れ直す
    (閉包にしないので、`dismantleNSView` で切り忘れてリークする口が無い)。
  - SwiftUI のグリッド(コレクションの一覧・コレクションの中・スマートライブラリのグリッド・ビューアのページ一覧)は `.homeGridWheelScroll`
    ―― `NSEvent` のローカルモニタ(`welcomeGridPinch` と同じ作り)。ポインタの下にあるのがそのグリッドかは
    **矩形ではなくヒットテスト**で見る(重なっているものを横取りしないため)。自前で動かしたイベントは流さない
    (流すと AppKit の標準の処理と二重になり、設定した量の何倍も動く)。距離は**値**で渡し、モディファイアの `body` が
    小さな箱へ入れ直す ―― 閉包で渡すと、取り付けが 1 回きりなので大きさを変えても古い値のままになり、
    閉包が `View`(とその先の SwiftData のモデル)を捕まえる危険もある。
- 行の高さは、AppKit 側は実寸(`rowHeight + intercellSpacing.height`、アイコンは `cellSize(iconSize:).height + spacing`)、
  SwiftUI のグリッド側は**見積もり**(`ThumbnailGridView.gridRowHeight` と同じ理由 ―― 行の高さは `LazyVGrid` が決めた
  あとでしか分からず、そのときにはイベントを処理し終えている。用途が「感覚で決める量」なので数 pt の誤差は埋もれる)。
- `FileBrowserNavigationGestureMonitor`(左右フリック)とは衝突しない ―― あちらが受けるのは `phase` のあるイベントだけで、
  ホイールのイベントはそのまま通す。

## 保存データの JSON に入るもの(2026-09-23)

「よく使う項目」と**自動リネームの規則**は保存データの書き出しに入る(利用者の運用: JSON とコレクション表紙の組を
バックアップとして持つ → [08](08-export-and-import.md#2026-09-23-に足した-4-カテゴリ))。どちらもパスだけを書き、
取り込み側は、繋がっているローカルのボリュームに無いフォルダだけを落とす(`BackupFolderPaths.shouldImport`。ネットワークと
未接続のボリュームの上のものは確かめずに入れる。読む権限は `FolderAccessStore` が別に持つ)。

規則の対象からは `bookmark`・`volumeUUID`・**`confirmedSignature`** を落とす。**確認の印を別の端末から持ち込んでは
いけない** ―― 持ち込むと、取り込んだ直後から中身を見ずに名前を変え始める(§8 の 2)。印が無ければ利用者が確認し直すまで
何もしないので、取り込みウインドウはそのことを文章で出す。表示の状態(表示形式・アイコンの大きさ・左ペインの幅・最後に見ていた
フォルダ)は「そのときの状態」なので入れない。

## ファイルブラウザ機能の ON/OFF(2026-09-21、ユーザー要望)

環境設定「一般」▸「ホーム」の **「ファイルブラウザを有効にする」**(`AppPreferences.fileBrowserFeatureEnabled`、既定 ON)。
「コレクションを有効にする」(2026-12-05 までは「ライブラリを有効にする」。[14](14-library-collections.md#コレクション機能の-onoff2026-09-21ユーザー要望))と対の設定で、作りも同じ
(実行時に切り替わる・保存したものは消さない・起動時の値は init へ、実行中の切り替えは `AppStores` が購読して伝える)。

### ホームの形は 2 つの設定の組で決まる(`WelcomeLibraryState.constrained`)

スマートライブラリが OFF のときの 4 通り(スマートライブラリを含めた 8 通りは [.claude/plans/feature-toggle-audit.md](../.claude/plans/feature-toggle-audit.md)。
どの組でも、ON の機能の切り替えボタンだけが左ペインの最上部に並ぶ):

| コレクション | ファイルブラウザ | ホーム | `mode` |
|---|---|---|---|
| ON | ON | 左ペインの最上部に切り替えのボタン 2 つ。中身はコレクションの画面かファイルブラウザ | 選んだほう(保存する) |
| ON | OFF | ボタン列は「直前の本へ戻る」「履歴から開く」**「本を開く…」**(`HomeLeftPaneHeader.openButton`。アイコンのボタン)、区切り、「コレクション」。中身はコレクションの画面 | `.shelf` に固定 |
| OFF | ON | ボタン列は「直前の本へ戻る」「履歴から開く」、区切り、「ファイルブラウザ」。中身はファイルブラウザ | `.browser` に固定 |
| OFF | OFF | **本棚を足す前のウェルカム画面**(`ClassicWelcomeView`: 「開く…」・ドロップの案内・最近開いた本 10 件。2026-09-09 までの `WelcomeView` を git から戻したもの。左上に「直前の本へ戻る」`HomeLastBookButton`、2026-09-28。左ペインは無い) | `.classic` |

**2026-12-05 までの形**(記録。帯があった頃): ON/ON は帯(切り替え + ライブラリのチップ)と本棚かファイルブラウザ。ON/OFF は
**ファイルブラウザを足す前の形(v1.50〜v1.56)に近く**、帯に「直前の本へ戻る」と「履歴から開く」、区切り、切り替えのボタンの代わりに
文字のボタンの「本を開く…」(`WelcomeTopBar.openButton`。「履歴から開く」の文字ボタンは 2026-09-28 に左端の記号のボタンへ集約)、区切り、
ライブラリのチップ、「＋」。**OFF/ON はファイルブラウザだけで帯が無く**、「直前の本へ戻る」のボタンの置き場が無いので、本を閉じて
ホームへ戻った時点でファイルブラウザが直前の本を選んで見せていた(`WelcomeLibraryState.revealsLastBookInFileBrowser`、2026-09-28)。
**この特例は 2026-12-05 に無くした**(利用者の決定: ファイルブラウザだけ ON のホームだけ形を変える、という例外を作らない。今は
ボタン列の「直前の本へ戻る」で戻る。`showsTopBar`・`revealsLastBookInFileBrowser`・`AppState.takeLastBookForHomeSelection`・
`lastBookAwaitsHomeSelection`・`FileBrowserState.show(selecting:)` を削除。[09](09-ui-and-windows.md))。

- `.classic` は選べるモードではない。`mode == .shelf` / `.browser` を見ている場所(メニューの値・ウインドウのタイトル・`ContentView.isFileBrowserShown`)が、
  どちらも出ていないときに自然に偽になるよう独立した値にした。押し込まれたモードは保存しないので、両方 ON へ戻すと前に見ていたほうへ戻る。
- 「本を開く…」(2026-09-28 までは「履歴から開く」との 2 つ)は 2026-09-13 のコミット `00e1e89`(v1.60 に入った)で、帯の左端をファイルブラウザへの切り替えに譲るために撤去したもの。
  最初はこれを戻し忘れていた ―― 「ファイルブラウザを入れた直前のコミット」だけを見て、同じ日の準備のコミットを見落とした(ユーザー指摘
  2026-09-21)。当時のままの実装を git から戻してある: ラベルに同じ幅を与える(ボタンではなく)、`.panelControlWell()` の溝 +
  ラベルの `.panelOutlinedContent()`、シークレットウインドウでは「履歴から開く」が淡色、ポップオーバーは履歴の全件で行の右クリックは
  サイドパネルの「履歴」と同じ。違いは、出すかどうかの設定(`showRecentFilesOnWelcome`)が無いので常に出すことと、⌘O を付けないこと。
  2026-12-05 に帯ごと無くなり、「本を開く…」は左ペインの最上部のアイコンのボタン(`plus.rectangle.on.folder`。ほかのボタンと同じ
  `.panelOutlinedContent()`)になった ―― ファイルブラウザが OFF の間だけ出す、⌘O を付けない、は変わらない。
- `ClassicWelcomeView` の当時との違い: 「最近開いた本」の列を出すかの設定は 2026-09-13 に撤去済みなので常に出す(シークレットウインドウでは出さない)。
  「開く…」のボタンに ⌘O を付けない(ファイルメニューが持つ)。背景とすりガラス面は `WelcomeView` が敷く。列幅の計算
  (`WelcomeQuickOpenWidth`)とそのテストも一緒に戻した。
- `.classic` の間は、本を開いていなくてもサイドパネルを出す(v1.42 までと同じ。2026-09-22、ユーザー要望)。ほかのモードでは出さない
  (`ContentView.isSidePanelSuppressedForWelcome`、[09](09-ui-and-windows.md))。

### OFF の間に消える項目

- ホームの左ペインの最上部の「ファイルブラウザ」ボタン、「ホーム」メニューの「ファイルブラウザ」・「コレクションを作成」「コレクションに登録 ▸」
  (ファイルブラウザの選択が相手)・「自動リネームの設定…」。**両方 OFF なら「ホーム」メニューごと出さない**(条件付きの `CommandMenu`)。
- ファイルメニューの「新規フォルダ」と選んだ項目の群(`FileBrowserFileMenuItems`)・「ファイルブラウザで表示」、編集メニューの「ここに項目を移動」、
  表示メニューの表示形式と列(`HomeViewMenuItems`。両方 OFF なら中身なし)。「検索」は本棚にも効くので、両方 OFF のときだけ消える。
  「移動」メニューはファイルブラウザが出ている間しか入れ替わらないので、何もしなくても本のほうのまま。
- **「ファイルブラウザで表示」の 9 箇所**(ビューア・ページ一覧・サイドパネルの 4 つ・サイドパネルのコレクションのツリー・コレクションの中): 環境値
  `RevealInFileBrowserAction.isFeatureEnabled` を見て項目ごと出さない。入り口(`AppState.showInFileBrowser`)でも断る。
- 環境設定の「ファイルブラウザ」のタブはそのまま(設定は残っているので、OFF の間も変えられる)。**「自動リネームの設定…」のボタンだけは淡色**
  (自動リネームは止まっている。ここは項目を消せるメニューではなく設定の並びなので、消さずに押せなくする)。
- **「自動リネームの設定」ウインドウ**: 「ウインドウ」メニューに自動で並ぶ項目を `.commandsRemoved()` で落とし(`Window` シーンは宣言するだけで
  並ぶ。`SceneBuilder` は条件分岐できないので ON の間も並べない ―― 入り口は「ホーム」メニュー・右クリック・環境設定にある)、OFF にした時点で
  開いていたウインドウは自分で閉じる(`AutoRenameSettingsWindow` の `onChange(of: fileBrowserFeatureEnabled, initial: true)` →
  `AutoRenameSettingsWindow.body`)。**シートが付いている間の `dismissWindow` は何も起こさない**(`.sheet` の `onDismiss` から呼んでもまだ早い。どちらも
  2026-09-21 の実機)ので、先にシートを下ろし、`NSWindow.attachedSheet` が nil になるのを待ってから閉じる。`.commandsRemoved()` は開いている間のメニュー下端のウインドウの一覧からも外してしまうので、ウインドウの側で
  `isExcludedFromWindowsMenu = false` に戻す(載るのは開いている間だけ。2026-09-21 の実機)。最初の版はこの 3 つが抜けていて、OFF の間もウインドウへ届き、そこの「アクセスを許可」や移動の提案の「更新」から
  自動リネームが動き出した(2026-09-21 の監査の F1)。
- 淡色ではなく消すのは、コレクションの機能と同じ理由 ―― 機能そのものが無く、設定は環境設定ウインドウでしか変わらない(メニューを開いている最中に項目の数は変わらない)。

### OFF の間に止まる仕事・止めない仕事(`AppStores.init`)

| 止まる | どこで |
|---|---|
| **自動リネーム**(よく使う項目の下の FSEvents の監視・走査・名前の変更) | `AutoRenameService.stop()` / OFF で起動したら `start()` しない。規則を作る・止める入り口は OFF の間どれも消える・押せなくなる(上の節)ので、画面が無い間に裏で名前を変え続けない。ON へ戻すと `start()` が全部を走査し直す |
| よく使う項目の中の動画のサムネイルの先回り | `FileBrowserVideoThumbnailWarmer.connect` が設定を購読している |
| ウインドウごとの一覧の読み込み・FSEvents・サムネイル作り | ペインが画面に出ないので始まらない(`FileBrowserState.activate` はペインの onAppear、`FileBrowserThumbnailProvider` は頼まれたぶんだけ) |

**止めないもの**: 1.94 までの版が残した置き換えの退避の復旧(`ReplaceBackupRecovery`。利用者のファイルを元へ戻す)、アプリ自身が
ファイルを動かした知らせとよく使う項目の付け替え(サイドパネルのフォルダブラウザも使う)。よく使う項目・規則・ログ・サムネイルのディスクキャッシュは消さない。

**`AutoRenameService.stop()` は「実行中に止めて、また動かせる」こと**(2026-09-21 の監査の F1・F2)。この設定ができるまで `stop()` はテストと
終了時にしか呼ばれず、次の 3 つが抜けていた:
- **止まっている間に外から呼ばれる口が `isStarted` を見ていなかった。** `refreshAvailability()` は設定ウインドウからも直に呼ばれ、パスの末尾が
  監視を張り直して走査を予約した。いまは `refreshAvailability` / `refreshAvailabilitySoon` / `updateWatcher` / `handle` / `scheduleRun` /
  `AutoRenameService.scheduleRun` / `scheduleRecheck` / `AutoRenameService.start` の入口がどれも `isStarted` を見る。
- **取り消した Task の変数を nil に戻していなかった。** 取り消された Task は自分の後始末(`self.runScheduled = nil`)を通らずに抜けるので、
  走査の予約から 0.3 秒のあいだに OFF にすると、`scheduleRun` の `guard runScheduled == nil` が弾き続け、ON へ戻してもアプリを終えるまで走査しなかった。
- **走っている最中の Task が止まらなかった。** `FileSystem.run` や名前の変更の await から戻ってきた側が、下ろした監視を張り直し、見直しを予約し直した。
  `stop()` のたびに進む世代番号(`generation`)を Task が作られたときに控え、await から戻るたびに `isCurrent(generation)` で確かめて、古ければ何も
  触らずに抜ける(`CollectionCoverExtractor.runGeneration` と同じ形)。取り消しを見るだけでは足りない ―― 古い Task の後始末が、`stop()` → `start()` の
  後に作られた新しい Task の変数を消してしまう。進行中の名前の変更 1 件は止められない(その 1 件の実行ログは書く)。

`stop()` は覚えている状態も捨てる(待ち行列・書き終わりの観測・`missingSince` ―― 残すと、再開の最初のパスで「1 秒置いて確かめ直す」を飛ばして対象を
OFF にしうる)。公開している値(`availability`・`targetsAwaitingConfirmation`・`moveSuggestions`・`isPausedForReadOnly`)も空にする。規則と実行ログには触らない。

**OFF にした瞬間に進行中だったもの**(監査の §4): コピー・移動の最中に OFF にすると、操作は最後まで続く(`FileBrowserOperations` は
`FileBrowserState` の持ち物で、ペインが消えても生きている)。**進捗の帯と中止ボタンは、ペインが出ていない間はホームの下端へ引き継ぐ**
(`WelcomeView` が `mode != .browser` の間だけ `FileBrowserProgressBar` を置く。動いていなければ何も描かない)。最初の版は帯がペインごと消え、進み具合も
中止の手段も無くなった ―― 設定を OFF にしたときだけでなく、操作の最中に本棚へ切り替えたときも同じだった。実機(2026-09-21): ボリュームをまたぐ
コピーの最中に OFF にすると本棚の下に帯が出続け、帯の中止で作りかけの項目が片付く。名前の編集中に OFF にすると、
編集は捨てられて名前は変わらない(実機)。**ウインドウに出した確認・一括リネームのシートは残るが、押しても実行しない**: `FileBrowserOperations.isReadOnly` は
「ファイルブラウザ機能が OFF」も断る理由に数え、操作を始める前の確認・シートは `asking` を通して、出している間に断る状態(機能 OFF・読み取り専用)へ
切り替わっていたら「キャンセル」扱いにする(最初の版は OFF の後に押すと実行された。実機で確認して直した)。切り替えの**前に**受け付けて並んでいた操作と、
コピー・移動の途中の衝突の確認は、これまでどおり最後までやる(半分だけ済んだ状態で止めない)。ウインドウごとの `FileBrowserState` とその購読
(アクティブ化・キーウインドウ・ボリューム・`FileSystemChangeCenter`・カット)は OFF でも残るが、そのたびの仕事はカットの検証とペーストボードの
`changeCount` の比較だけ。サムネイルのディスクキャッシュの起動時 1 回の刈り込みは設定に関わらず走る(キャッシュは消さない約束なので、上限も守る)。

**抜け漏れの監査(2026-09-21、修正済み)**: 調べた範囲・指摘・直した内容は [.claude/plans/feature-toggle-audit.md](../.claude/plans/feature-toggle-audit.md)(§7 が修正の記録)。

## 効果音(2026-09-13、ユーザー要望。qooLibrary と同じ)

`SystemSoundPlayer`(Services/FileOperations)が macOS 同梱のシステムサウンドを鳴らす。**鳴らすのは `FileCommandStack` の 1 箇所**
(`FileCommand.completionSound`)。

| 操作 | 音 |
|---|---|
| コピー・移動(ペースト) | `system/Volume Mount.aif` |
| ゴミ箱に入れる | `dock/drag to trash.aif`(`finder/move to trash.aif` は Finder が使っていない) |
| 完全削除 | `finder/empty trash.aif` |
| 名前の変更・新規フォルダ | 鳴らさない |

完全に済んだときとやり直しで鳴らし、**取り消し・部分的な成功・中止では鳴らさない**。まとめた操作は最初に音を持つ子の 1 回だけ。
システム設定「ユーザインターフェイスのサウンドエフェクトを再生」に従い、アプリに設定は持たない。テストホストの中では鳴らさない。

## テストホスト

テストは実物のアプリの中で走り、ウインドウも出る。`ContentView` は `WelcomeLibraryState(restoresMode: !RuntimeEnvironment.isRunningTests)`
で、**テスト中は保存したモードを読まずに本棚で始める**(保存値は書き換えない)。以前は Debug の設定がファイルブラウザだと、テストの
たびにウインドウが実際のホームフォルダを読みに行っていた(共有の状態に触れる。TCC の確認の引き金にもなりうる)。→ [12](12-verification-and-debugging.md#テスト中に出る虹色のカーソル)

## 一覧の読み込み

- **`FileSystem.run` の上で `FileManager.enumerator(… [.skipsSubdirectoryDescendants, .skipsHiddenFiles, .skipsPackageDescendants])`**
  (「隠しファイルを表示」の間は `.skipsHiddenFiles` を外す。下の「隠しファイル」)。
  作った当時は `DirectoryBrowser.listingAsync` が `Task.detached` だったので流用しなかった ―― 応答しない共有で協調プールが塞がる
  (2026-09-27 にあちらも `FileSystem.run` へ移した。→ [03](03-architecture.md#並行処理の規約))。
  列挙の入口の失敗はエラーハンドラで拾って投げ直し、空のときだけ実在と読み取り権限を確かめる(読めないフォルダを空と取り違えない)。
- **全ファイルを出す**(サイドパネルは本だけ)。**子フォルダの中を見ない**(三角も件数も出さない)。
  1 フォルダを開くたびに子の数だけ列挙が増えるうえ、`~/Library` の保護領域に降りた瞬間に TCC のダイアログが出るため。
  画像フォルダかどうかは、本として開く側の操作(下の「移動の規則」)を選んだときに 1 回だけ、直下の名前の列挙で調べる
  (`DirectoryBrowser.directlyContainsImageFile`)。
- パッケージ(`.app` など)は 1 項目。「フォルダを上に」ではファイルの側に並ぶ(Finder と同じ)。
- 並べ替えの比較はサイドパネルと**同じ実装**(`FolderBrowserSort.sorted`、`FolderBrowserSortable`)。
  「フォルダを上に」だけは環境設定「ファイルブラウザ」の独立した設定(サイドパネルの「並び順」とは別)。
- **並べ替えの基準と向きはサイドパネルのフォルダブラウザと同じ 1 つの設定**(`AppPreferences.folderBrowserSortKey` / `folderBrowserSortDirection`。
  2026-09-14、ユーザー要望)。`FileBrowserState.sortKey` / `sortDirection` はそれを読み書きする計算プロパティで、`FileBrowserState.preferences` が
  変更を購読して並べ直す(サイドパネル・他のウインドウで変えたとき)。`resort` は並びが変わらなければ一覧を差し替えない(自分で書いた変更を
  購読からもう一度受けるため)。以前の `qooViewer.fileBrowser.sortKey` / `sortDirection` は読まない(サイドパネルの値にそろう)。
- 左のツリーのサブフォルダも、設定でこの並びに合わせられる(下の「ツリーのサブフォルダの並び」)。
  「本の移動をブラウザの並び順に合わせる」が ON なら、ファイルブラウザで変えた並べ替えも前後の本の順に効く。
- 絞り込み(検索欄)は現フォルダの中だけ。照合はホームの検索と同じ `LibrarySearchQuery`。
  変わったら見えなくなった項目を選択から外す。フォルダを移ったら空にする。
- **世代番号で古い結果を捨てる**(速く移動したとき)。選択は残っている項目のぶんだけ保つ。
- **並べ替えは `FileSystem` の上で**、読み直した結果が前と同じなら一覧を差し替えない(`FileBrowserState.reload`、2026-09-25 の監査。
  以前はメインで並べ替え、FSEvents・アクティブ化のたびに中身が同じでも `entriesRevision` を進めて表を作り直した ―― 数千項目のフォルダで
  書き込みが続くと、そのたびに `reloadData`)。絞り込みの照合に使う名前の畳み(`LibrarySearchQuery` の正規化)は項目ごとに 1 度だけ
  (`normalizedNamesCache`、`FileBrowserListing.filtered`)。
- 失敗の分類: 読めない → `needsAccess`(中央に「アクセスを許可…」)、無い・ボリュームが外れた → **残っているいちばん近い祖先へ移る**
  (外れたボリュームならコンピュータへ)。
- **フォルダの許可が変わったら読み直す**(2026-10-04 の監査 FBU-5)。`FileBrowserState.folderAccess`(ContentView がつなぐ)の
  `accessChanged` を受け、案内(`needsAccess`)を出しているなら読み直し、ツリーは開いているのに子が空の行を読み直して、三角の有無が
  分からなかった閉じた行を調べ直す(`folderAccessRevision` → `FileBrowserTreeView.Coordinator.update`)。以前はどの状態も許可の一覧を購読せず、
  ほかの窓・環境設定・よく使う項目の「＋」で許可を付けても、フォルダを移り直すまで案内が残り、ツリーの行はたたんで開き直すまで空だった
  (アプリは前面のままなので、アクティブ化の読み直しも起きない)。
- 「コンピュータ」(`currentFolder == nil`)は `VolumeTable` から作る。`/` と `/Volumes/` 直下のうち `MNT_DONTBROWSE` でないものだけ
  (`-nobrowse` で付けたディスクイメージは出ない)。ネットワーク越しのボリュームには名前も問い合わせない。
- **「最近の項目」は無くした**(2026-12-05、利用者の判断)。2026-09-28 から、環境設定「ツリーの先頭に「最近の項目」を表示」
  (`fileBrowserShowsRecents`、既定 OFF)が ON の間、ツリーの先頭に Finder のサイドバーと同じ時計の行が出て、選ぶと右ペインに
  `RecentFilesStore.entries` が新しい順に並んだ(`FileBrowserLocation.recents`。実フォルダでない 3 つ目の場所)。入れた当時、帯の無い
  ファイルブラウザだけのホームには履歴のボタンが無く、ホームから履歴を見る手段を兼ねていた。左ペインの最上部のボタン列がどの
  組み合わせでも「履歴から開く」を出すようになったので、同じ用途の入口(履歴のボタン・ファイルメニューの「最近使った項目を開く」・
  サイドパネルの「履歴」モード)に任せた。一緒に消えたもの: 並べ替えない分岐(`resort`)、ネットワーク越しの項目に触らない読み方
  (`FileBrowserListing.recentEntries`)、履歴の購読、設定を OFF にしたときに戻る/進むの履歴から外す処理、パスバーの 1 成分の表示、
  ウインドウのタイトルの「最近の項目」。**「最後に表示したフォルダ」に `<recents>` と書かれていた場合はホームフォルダへ読み替える**
  (`startupLocation`。パスは必ず `/` で始まる)。設定のキー(`qooViewer.pref.fileBrowser.showsRecents`)は読まなくなっただけで、消さない。
  場所は `FileBrowserLocation`(コンピュータ・フォルダ)で持つ。
- 表示中のフォルダは `FolderWatch`(FSEvents。`FileSystem.makeFolderWatch(onEvents:)` で作る。以前の名前は `FolderChangeWatcher`)で見張り、**見えている間だけ**。アプリのアクティブ化とボリュームの着脱でも読み直す。
  読み直すのは**フォルダ自身か直下の項目が変わったときだけ**(`FileBrowserState.eventsRequireReload(_:ofFolderSpelledAs:)`。FSEvents はリンクを
  解いたパスで知らせるので `/private/var` の書き方も持つ)。FSEvents は階層全体のイベントを返すので、以前はホームフォルダを表示している間
  `~/Library` の下の書き込みで 0.3 秒ごとに読み直し、前の列挙を取り消すため、列挙の遅いフォルダの配下で書き込みが続くと一覧が出なかった
  (2026-09-14 の監査)。読み込み中に届いた変更は取り消さずに、読み終えてから 1 回だけ読み直す。ネットワーク上のフォルダは見張らない
  (FSEvents が飛ばず、応答しない共有では生成が 30 秒塞ぐ。ツリーも同じ)。見張る場所を入れ替えるときの `sinceWhen` は、止めた時点の
  システム全体のイベント ID(以前は古いストリームが最後に受けた ID で、`FullHistory` のため移った先の古い履歴が再生された)。
- 種類(「種類」列)は拡張子ごとに 1 回 LaunchServices へ問い合わせる。**文字列は OS の言語**(アプリの表示言語には従わない。LaunchServices の説明文を他の言語で引く手段が無い)。
  引き方は 1 つ(`FileBrowserListing.typeDescription`。記号リンク・エイリアスは実体と別に引く)で、サイドパネルのフォルダ一覧も同じものを使う
  (2026-12-18 まではサイドパネルだけ自分の写しで、リンクと実体が同じ拡張子だと先に出た方の種類が両方に付いた)。

## アプリ自身の変更の知らせ(`FileSystemChange`、2026-09-19)

監査([.claude/plans/fs-ui-consistency-audit.md](../.claude/plans/fs-ui-consistency-audit.md))で見つけた食い違いの大半は、**アプリ自身がアクティブなまま
ファイルを動かすようになったのに、それをアプリのほかの部分へ知らせる口が無い**ことから出ていた(棚・履歴・サイドパネルの契機は
「アクティブ化」だけ、別のウインドウの一覧は FSEvents 頼みでネットワーク上では届かない、祖先の名前の変更は FSEvents でも分からない)。

- **出す場所は `FileItems` の入り口 1 か所**(`changeObserver`)。実行・取り消し・やり直し・自動リネームは必ずここを通るので、
  経路ごとに出し忘れない。中身は「移った・名前が変わった項目の新旧のパス(起きた順)」「無くなった項目」「できた項目」。アプリの
  `FileItems.shared` だけが `FileSystemChangeCenter.shared` へ繋ぎ、テストの作るインスタンスは繋がない。
- **`FileSystemChangeCenter`** は続けて届いた知らせを起きた順のまま 1 つにまとめ(80ms。一括リネームは 1 件ごとに届く)、メインアクターで配る。
  操作を終えた `FileBrowserOperations` は `flush()` で待たずに配らせる。テストの中では状態ごとに別の箱(並んで走るテストの操作で読み直されない)。
- 受ける側:
  - すべての `FileBrowserState`(`handleFileSystemChange`): 戻る/進む・選択・表示中のフォルダを新しいパスへ付け替え、**表示中のフォルダ自身か
    祖先の名前が変わった・移ったなら、退避せずに付いていく**。中身が変わっていたら読み直し、ツリーにも知らせる(ネットワーク上ではこれが唯一の知らせ)。
    自分の操作が走っている間は読み直さない(済んだ時点で `didChangeFileSystem` が読み直す)。
  - `SidePanelBrowserState`(→ [09](09-ui-and-windows.md))、`FileCutClipboard.forget`。
  - `AppStores.fileSystemChangeSubscription`: フォルダの設定(よく使う項目など。`relocateSettings`)と、保存データの付け替え(→ [06](06-persistence.md#移動リネームへの追従))が済んでから、棚・履歴の実体確認。
- アプリの**外**での変更は今までどおり FSEvents とアクティブ化。右ペインの見張りは 2026-09-19 に 3 つ直した: 直下のフォルダの中で項目が
  増減したら読み直す(そのフォルダの変更日と変更日順の並びが古いままだった。書き換えだけでは読み直さない)、イベントがあふれた知らせは
  表示中のフォルダの上でも下でも読み直す、初めて張るストリームは一覧を読み始める前のイベント ID から(`FolderWatch.watch(_:startingAt:)`)。

## クイックルック(2026-09-27、監査 27)

リスト・アイコン表示でスペースを押すと、選んでいる項目をクイックルックで見せる(もう一度スペース・Esc で閉じる)。
`QLPreviewPanel` はアプリで 1 枚の共有のパネルで、中身を渡す役は responder chain で決まる: 一覧の NSView
(`FileBrowserTableView` / `FileBrowserCollectionView`)が `acceptsPreviewPanelControl` に答え、受け渡しは一覧ごとの
`FileBrowserQuickLook` が受け持つ。見せるのはいまの選択(`FileBrowserState.selection`)で、パネルを出している間に選択が
変われば取り直す。パネルが受けたキーは一覧へ回すので、矢印で次の項目へ移る。書庫の本・PDF・フォルダの見え方は macOS の
クイックルックに任せる(zip は中身の一覧など。利用者の判断)。スペースは頭文字での選択より先に受ける。読み取り専用モードでも使える。
スペースでは左のツリーでは出さない(Finder のサイドバーと同じ)。右クリックの「クイックルック」はツリーの行にもある(右ペインへ出してから。
「右クリック」の表の後)。

**右クリック・メニューバーの「クイックルック」**(2026-10-01、利用者の要望)。右クリックはリスト・アイコン表示のファイル・フォルダの
メニューの「エイリアスを作成」の下(空きスペースには出さない。ツリーの行は 2026-10-04 から ―― 右ペインへ出してから)、メニューバーはファイルメニューの ⌘Y(Finder と同じ)。題は
「クイックルック」だけ(macOS 27 の Finder の右クリック・ファイルメニューと同じ。名前入りの「「名前」をクイックルック」は以前の macOS の
Finder で、最初はそれを手本にしていたが、2026-10-01 に実物を見て改めた)。パネルの受け手は一覧の NSView なので、項目は
`FileBrowserState.requestQuickLook` で頼むだけで、一覧の Coordinator が `update` で拾って出す(Tab の `requests.focus` と同じ形。作った時点の
頼みは済んだことにする)。パネルは選択を見せるので、**選択の外の項目を右クリックしたときはその項目を選んでから**頼む
(`FileBrowserActions.quickLook`。ダブルクリックと同じ考え)。右クリックは後ろのウインドウ・前面でないアプリでも開き、⌘Y はツリーに焦点が
あっても届くので、`FileBrowserQuickLook.show(toggles:)` はアプリを前に出し、その一覧のウインドウをキーにして一覧を焦点にしてから出す。
出ているパネルは、右クリックなら閉じずに `updateController()` で受け手を探し直させ、⌘Y なら閉じる(Finder と同じ)。パネルがキーの間に
メニューの項目が受けなかった ⌘Y は、パネルから一覧へ回ってスペースと同じく開け閉めする(`isToggleKey`)。

**記号リンク・エイリアスは先を見せる**(2026-09-29)。`QLPreviewPanel` にリンクの URL をそのまま渡すと、Finder と違ってリンクの
ファイル自体(「エイリアス、14 バイト」)が出た(実測)。Finder は先をプレビューし、題を「名前 (エイリアス)」にする。そこでまず選択の
項目そのもので見せ、記号リンク・エイリアスがあれば先をアイコンと同じ規則(`FileBrowserLinkResolver`: ネットワーク越し・
繋がっていないボリューム・保護下は断る)で **FileSystem の上で**解き、解けたものを `FileBrowserQuickLook.Item`(先の URL と
「名前 (種類の説明)」の題)に差し替えて `reloadData`(`previewItems(for:currentFolder:mountTable:)`。解いている間に選択が変われば捨てる)。
断られた先はリンク自身のまま(Finder と違ってリンクのファイルが出る)。`FileBrowserQuickLookTests`。

**一覧を捨てるときは、パネルがその一覧から中身を受け取っていれば閉じる**(`FileBrowserQuickLook.closePanel(ifControlledBy:)`、
2026-09-27 の監査)。パネルは今の受け手(`currentController`)を保持し続け、受け手が変わるのはキーウインドウが変わったときだけ
(単体の AppKit で実測: 受け手のビューを外して手放しても、パネルを閉じるまで解放されず、閉じたときに `endPreviewPanelControl` が
来る)。パネルを出したまま本を開く(パネルの Return は一覧へ回る)・表示を切り替えると、外れた一覧がパネルに残り、パネルで押した
⌘⌫ などが見えない一覧の選択へ届いた。アイコン表示の片付けでは `editResponder` も外す(リスト表示は外していた)。

## 隠しファイル(2026-09-27、利用者の指示)

表示メニュー「隠しファイルを表示」**⇧⌘.**(Finder と同じキー。Finder はメニューに項目を出さずキーだけだが、ここではキーの在りかが
分かるように項目にした。環境設定には置かない ―― 利用者の判断)で、名前が `.` で始まる項目と `UF_HIDDEN` の項目も出す。

- 値は `FileBrowserState.showsHiddenFiles`。表示形式と同じく**ウインドウごと**で、最後に選んだ値を `qooViewer.fileBrowser.showsHiddenFiles`
  に書き、次に作る状態が引き継ぐ(Finder の ⇧⌘. はアプリ全体に効くが、このアプリの表示の状態はウインドウごとに揃えた)。変えたら今の
  フォルダを読み直す。メニューは `HomeMenuState.showsHiddenFiles` の写しでチェックを付け、キーはファイルブラウザの間だけ付ける
  (`homeMenuShortcut`)。
- 一覧は `FileBrowserListing.entries(in:includesHidden:)`。出すときも **`.DS_Store` は出さない**(Finder も隠しファイルを表示している
  ときに出さない、Finder 自身の控え)。**`.qooViewer-` で始まる項目は、ほかの隠しファイルと同じく
  出す**(2026-12-26): 今の版は隠しの作業項目を作らないので、あるのは 1.94 までの版が残したものだけで、隠すと利用者が見つけて片付けられない。
  2026-09-27 からその日までは、作業中の項目を動かされないように出していなかった。ツリーの三角の判定(`DirectoryProbe`)も同じ名前だけを除く。行には `FileBrowserEntry.isHidden`(`.isHiddenKey`)を持たせ、リスト・アイコン・ツリーで
  **カットした項目と同じく淡く**描く(Finder と同じ)。
- ツリーは `Coordinator.includesHidden` に写し、切り替えたら `reloadExpandedRows(in: nil)` で開いている行の子を読み直し、閉じている行の
  三角を調べ直す(`DirectoryProbe.hasSubdirectory(at:includesHidden:)`)。
- サイドパネルのフォルダブラウザ(`DirectoryBrowser`)は対象外(本を探す一覧で、隠しファイルを出す意味が無い)。本として開いたときの
  ページの読み飛ばし(→ [04](04-book-loading.md))も変わらない。

## 選択・スクロール先は「パス」で持つ

列挙はフォルダの URL を末尾 `/` 付きで返し、外から渡される URL には付いていないことが多いので、URL の `==` では
同じ項目が別物になる。`FileBrowserEntry.id` = `url.path` で持ち、フォルダは `FileBrowserState.folderURL(_:)` で揃える。

## 移動の規則

- ダブルクリック / Return(リストは ⌘↓ も)= フォルダなら中へ移動、本と画像は qooViewer で開く
  (`BookOpening.open(urls:)`。複数選択は `BookOpenRequest` の規則。画像 1 つは下の「画像ファイルを開くとき」)、それ以外は既定のアプリ。
  記号リンク・エイリアスは**先の項目を開いたのと同じ**(`FileBrowserActions.openLink`: 先がフォルダなら中へ ―― 画像フォルダの
  開き方の設定に従う、本なら qooViewer、アプリなら起動。→「記号リンクとエイリアスの先」)。
  メニューバーの「開く」をクリックしたときは右クリックの「開く」と同じ(下)。⌘↓ はダブルクリックと同じ。
- 画像フォルダ(**直下に画像があるフォルダ**。規則 1、`DirectoryBrowser.directlyContainsImageFile`)だけは、環境設定「ファイルブラウザ」の
  「画像フォルダを開くとき ▸ ダブルクリック / リターンキー」(`fileBrowserImageFolderOpenAction`、**既定「フォルダを開く」** = 段階 3 からの
  決まりのまま。2026-09-14、ユーザー要望)で「ビューアで開く」を選ぶと本として開く。
  - 中へ移動する側は中を調べずにすぐ移動する(既定のダブルクリックに待ちを足さない)。本として開く側は `FileSystem` で調べ、本でなければ中へ移動する。
    調べている間に別のフォルダへ移っていたら、後から引き戻さない。
  - **ボリューム・マウントポイントは設定に関わらず中へ移動する**(`FileBrowserActions.isVolumeOrMountPoint`。マウント表とパスの文字列だけ)。
  - 判定は 2026-10-24 まで `ShelfFolderResolver.isSingleBookFolder`(規則 1・2 ―― 章ごとに画像フォルダを分けた本も本)だった。規則 2 は
    「直下に書庫・PDF・EPUB が無く、画像を直接持つ子フォルダが 1 つでもある」で、根に画像入りのフォルダを 1 つ持つだけのボリュームまで本になる
    (下の「右クリックの開く」のユーザー報告)。ツリーの Return(2026-09-30)・サイドパネルと同じ規則 1 だけにそろえた。章のフォルダの本は
    ⌥ の「本として開く」で開く。
  - 左のツリーの行の Return もこの設定に従う(→「ツリーの Return」)。
- **右クリックの「開く」「新規タブ/ノーマル/シークレットウインドウで開く」はフォルダを常にファイルブラウザで開き、⌥ を押している間だけ
  「本として開く」「本として新規タブ/ノーマル/シークレットウインドウで開く」に入れ替わる**(2026-10-24、ユーザー決定。
  `FileBrowserMenuCommand.optionAlternate(for:actions:)`、`FileBrowserActions.openAsBook`)。
  - きっかけはユーザー報告: 左のツリーのボリュームを右クリック ▸「新規タブで開く」で、ボリュームがビューアで本として開こうとした。新規タブ/ウインドウは
    画像フォルダかを規則 1・2 で調べてから本として開いていて、規則 2 にボリュームの根が当てはまった。右クリックの「開く」も既定の設定で
    同じ判定を使っていた(以前は「ダブルクリックの反対」をした)。
  - 入れ替わるのは**フォルダ(リンクの先がフォルダでも)を 1 つ選んでいるときだけ**(`isSingleFolder`)。ファイルには入れ替わる項目が無い。
    メニューバーの「開く」も ⌥ で「本として開く」(⌥⌘↓。`.modifierKeyAlternate`。インスペクタの欄の ⌥⌘↓ は欄のボタンが先に受け、届いても
    一覧に焦点が無ければ何もしない ―― `HomeMenuKeyRouting`)。
  - 「本として〜」は**ボリュームそのもの・マウントポイントでは淡色**(`canOpenAsBook`)。それ以外のフォルダでは前もって調べず、
    **ウインドウへ落としたのと同じ決まり**で開く: この窓なら `BookOpening.open(urls:)`(下調べ・待ちの札・本が無ければ知らせる)、新しいタブ・
    ウインドウなら「新規ウインドウで開く…」と同じ下調べ(`ExternalOpenPreparation.prepareForNewWindow`)を待ちの札を出して待ち、本が無ければ
    窓を作らずにこの窓に知らせる。直下に画像がある・章ごとに分けたフォルダはそれ全体で 1 冊、棚は先頭の本。
- **画像ファイルを開くとき**(環境設定「ファイルブラウザ ▸ 画像ファイルを開くとき ▸ 開くもの」、`fileBrowserImageFileOpenAction`、
  **既定「フォルダ全体を本として」**。2026-10-24、ユーザー決定): 画像を 1 つだけ開いたとき(ダブルクリック・Return・⌘↓・右クリックの
  「開く」「新規タブ/ウインドウで開く」・メニューバーの「開く」・リンクの先が画像)、その画像が入っているフォルダを、その画像のページから
  本として開く(メニューの「このフォルダの画像をすべて開く」と同じ本。`FileBrowserImageFileOpening`、`BookOpening.open(folder:landingOn:)`)。
  - 既定をこちらにしたのは、右クリックの「開く」がフォルダを常に中へ移すようになって、既定の設定では画像フォルダを本として開く手段が ⌥ の裏に
    隠れたため(フォルダに入って画像を開けば本として読める)。「その画像だけ」を選べば従来どおり 1 枚だけの本(何も記録しない)。
  - 複数の画像を選んで開いたときは設定に関係なく、それらだけを 1 冊にまとめる(`BookOpenRequest(openingCandidates:)`)。
  - **画像だけで開く場合**: 画像がマウントポイントの直下にある(ボリュームを 1 冊にしない)、ホーム・その標準のフォルダ・`/Users` などの直下にある
    (`FileItems.isProtectedLocation`。フォルダの本はサブフォルダまで集めるので、ホームなら `~/Library` まで、デスクトップ・書類なら
    中の TCC の保護下の場所まで降りる ―― 2026-10-24 のコードレビュー)、隠しファイル(フォルダの本は隠しファイルを読まないので着地できない)、
    そのフォルダを読む許可が `FolderAccessStore` に無い(開いても 1 枚も見つからない。許可のパネルは出さない)。どれもファイルに触らずに決める。
  - フォルダの本は直下の画像だけでなく、サブフォルダの画像とフォルダの中の書庫・PDF・EPUB のページも含む(フォルダそのものを開いたときと同じ)。
    書庫が並んだ棚の中の画像では大きな本になるが、そのまま開く(ユーザー決定。読み込みは中止できる)。
  - 着地のページは `BookOpenRequest.initialPagePath` に載せる(ブックマーク・レイアウトの編集も同じ。2026-12-27。新しいタブ・ウインドウへも `WindowGroup` の値として運ぶ)。`BookOpening.open(request:)`
    が読み込みを始めるところで `pendingInitialPage` に積み(別のウインドウを前へ出して終えたときは積まない)、開けた本の控え
    (`lastOpenedBook` ―― 「直前の本へ戻る」・ウインドウの値)からは外す(戻るたびにこのページへ戻らないように)。同じフォルダの本を
    別のウインドウで開いていれば、そちらを前に出す(ページはそのまま。同じ本を二重に開かない決まり)。
- 上へ = 元いたフォルダを選んで見える位置へ。ボリュームのルートの上はコンピュータ。
- 戻る = **戻り先が直前のフォルダの親なら、そのフォルダを選ぶ**(上へと同じ見え方)。
- **戻る・進むは、その場所を離れたときの一覧のスクロール位置へ戻す**(2026-11-29、利用者の要望: 多数のサブフォルダがあるフォルダで
  スクロールしてサブフォルダへ入り、戻ると、元いたフォルダが一覧の一番下に来ていた)。場所を離れるとき(移動・上へ・戻る・進む・reveal)に
  いま出ている一覧(`FileBrowserState.listScrollReporter`、リスト・アイコンの Coordinator が弱参照で答える)へ位置を聞き、履歴の 1 件
  (`HistoryEntry`)に添える。着いた一覧を読み終えた時点で `requests.scrollRestore` を出し、一覧は位置を戻して(`restoreScrollOrigin(_:then:)`)
  から、選んだフォルダがそこで見えていなければ縦の中央へ寄せる(`FileBrowserRequests.ScrollPlacement.centeredIfHidden`)。上へも、戻るの直前が上の場所なら
  同じ位置へ戻す。位置を添えないのは、一覧が今の場所を描いていない・絞り込み中(戻ると絞り込みは解ける)・一覧が出ていないとき。
  着いたときに**位置を測ったときと表示形式・並べ替え・隠しファイルの表示・アイコンの大きさ(アイコン表示)・一覧の幅(アイコン表示)の
  どれかが違えば位置は使わない**(同じ座標が別の項目を指す。`ListArrangement`、レビュー 2026-11-29)―― そのときは選んだフォルダを
  中央へ寄せるだけ(進むは何も寄せず先頭から)。戻している途中に次のフォルダへ移ったら戻しを取りやめ(`HomeWheelScrollView.cancelRestore`)、
  中央寄せは戻し終えた次の周回で行う(戻し終えるのがレイアウトの最中のことがあるため。済むまで一覧は透明)。**移動の後に元いたフォルダを見せる
  依頼(上へ・戻る・reveal)は、位置を戻さないときも「見えていれば動かさず、見えていなければ中央」**(以前は `scrollRowToVisible` で端に来た)。
  矢印キー・type-select などは今までどおり最小限に動かす(`.minimal`)。
  **進む・親でない場所への戻るは、離れたときに選んでいた項目を選び直す**(2026-11-29、利用者の指示。`HistoryEntry.selection` →
  `pendingHistorySelection`。親への戻るは今までどおり元いたフォルダを選ぶ)。決まりは**ハイライト対象の有無と、それが今の表示領域に
  見えるかで分ける**: 対象が無い(何も選んでいなかった・もう無い)→ 位置を戻すだけ。対象がある → 位置を戻し、**今の**表示領域で
  見えきっていればそのまま、見えていなければ(端で一部だけも)縦の中央へ(端の項目は届く所まで)。判定は戻した後の表示領域で行うので、
  離れた後にウインドウを縮めて見えなくなった項目も中央へ寄る(実機: 150 件の一覧で、縮めて見えなくなった項目が 0.5、縮めても見えて
  いる項目は位置のまま)。履歴の選択はパスなので、移動・名前の変更で付け替える。サイドパネルの上段・下段とスマートライブラリのグリッド(束から
  出たとき)も同じ決まり(docs/09「フォルダブラウザ」「本の中身ブラウザ」、docs/14「本を開いて戻ったとき」)。
  **左のツリーが今のフォルダの行を見せるとき**(Tab でツリーへ移る・「現在のフォルダまで展開」。`FileBrowserTreeView.Coordinator.startPendingRevealIfReady`)も、
  見えていなければ中央へ(2026-11-29。修正前は `scrollRowToVisible` で端 ―― 実機で 0.98)。作り直した一覧が選択を見せるとき
  (`takeSavedScrollRestoration` の `.reveal`。表示形式の切り替え・ホームへ戻る)も中央へ寄せるが、作った直後の一覧は大きさがまだ決まって
  いない(見える高さ 0、その後も途中の大きさ)ので、`HomeWheelScrollView.centerWhenLaidOut` が 0.5 秒の間、レイアウトと 30ms ごとの
  見回りで寄せ直す(最初に測ったとき見えていれば何もしない。ホイールで動かしたらやめる。実機: その場で寄せると何も動かなかった)。メタデータの編集ウインドウが編集メニューから
  指された本の行を見せるとき(`MetadataBookTable`)も同じ。
- ツリーの行を選ぶと右ペインがそこへ移る。右ペインで移動したら、その行が見えていれば選ぶ(見えていなければ選択を外す)。
- パスバーの成分をクリックすると、そのフォルダ(先頭はコンピュータ)へ。
- **今いる場所へ移動し直したときは読み直すだけ**(パスバーの末尾・移動メニューの今の場所・ツリーの今の行・「ファイルブラウザで表示」。
  選択・戻る/進むの履歴は残す。2026-10-04 の監査 FBU-7 ―― 以前は選択が消えた)。読み直しは再読み込みとして残す。

## 新しいタブ・ウインドウで開く(`WindowContentRequest`)

本のウインドウの提示値を `BookOpenRequest` から `WindowContentRequest`(`.book(BookOpenRequest)` / `.browse(folder:selecting:nonce:)`)に広げた。
`BookWindowOpener.openFolder(_:selecting:to:from:openWindow:)` が開き、受け取った `ContentView` は `welcomeLibrary.mode = .browser` +
`fileBrowser.prepare(showing:selecting:)`。`selecting` は「ファイルブラウザで表示」でファイルを示すときだけ入る(段階 8)。

- **`browse` は開くたびに `nonce` を変える。** `openWindow(id:value:)` は等値の値のウインドウを前面に出すだけなので、
  同じフォルダを 2 枚で見られなくなる(本はそれを二重に開かない砦として使っている)。状態復元は無効なので値は残らない。
- 通常ウインドウは `"book"` ではなく `"normal"` で開く(`BookWindowGroup.id(forBrowsing:inheritingFrom:)`)。
  `"book"` は `.contentSize` で、ホームから始まったウインドウで本を開いた瞬間にフレームが作り直される。
- 重複の判定はしない。セキュリティスコープは本と同じ 10 秒の受け渡し(`AccessScope.handOff`)。
- 右クリックの「新規タブ/ノーマル/シークレットで開く」は、**フォルダなら常にファイルブラウザとして**開く(2026-10-24。それまでは画像フォルダを
  本として開いていた。本として開くのは ⌥ の「本として新規タブで開く」など ―― 上の「移動の規則」)。本と画像はそのタブ・ウインドウのビューアで。

## AppKit とすりガラス面

リストとツリーは AppKit(決定事項 Q3。SwiftUI の `Table` の退行を避け、type-select・列幅の保存・段階 4 のレスポンダチェーンを標準で得る)。
面は `PanelSurface.welcome` なので、SwiftUI の輪郭修飾子が届かない部品を自前で描く(`FileBrowserAppKitParts.swift`):

| 部品 | 扱い |
|---|---|
| 行の文字・グループの見出し | `FileBrowserOutlinedTextFieldCell`(反対色の文字を上下左右にずらして後ろへ。選択中は掛けない) |
| 選択の地 | `FileBrowserRowView`(角丸 + 反対色の縁)。**強調中(キーウインドウで一覧が操作先)はアクセント色に白い文字、それ以外は灰色の地にふつうの文字**(macOS 標準。`SelectionEmphasis`、下の「選択の強調」) |
| ドロップ先の行 | `FileBrowserRowView.drawDraggingDestinationFeedback`(アクセント色の薄い地 + 反対色の縁。アイコン表示のセルと同じ。AppKit 標準の強調は縁が無く面の色に溶ける) |
| 開閉の三角 | `FileBrowserOutlineView` がボタンの絵を輪郭入りに焼き直す(**無いと、ダーク+白100%で三角が消えた**。実測) |
| 「＋」 | `FileBrowserOutlinedIconButton` |
| 列の見出し | `FileBrowserTableHeaderView` が不透明な地を敷く(**既定の見出しは半透明で、ダーク+白100%で文字ごと消えた**。実測) |
| アイコン | 種類のアイコン(色付きの絵)・本の絵なので掛けない |
| 「アクセスを許可…」 | `.borderedProminent`(不透明なアクセント色)。`.panelControlWell()` ではライト+黒100%で文字が読めなかった(実測) |
| パスバー | `controlBackgroundColor` の帯(不透明) |

アイコン表示は `NSCollectionView`(2026-09-15 に SwiftUI の `LazyVGrid` から置き換えた。下の「アイコン表示を AppKit にした理由」)。セルの
`FileBrowserIconCellView` が同じ輪郭を描く: 名前は未選択なら `FileBrowserOutlinedTextFieldCell`、選択中はアクセント地(強調中でなければ灰色の地)+ 反対色の縁、選択中の
アイコンの薄い地とドロップの受け口のアクセント地は反対色の縁で囲む(SwiftUI の `.panelOutlinedFrame(in:)` / `.panelOutlinedAccent(in:)` 相当)。

### 選択の強調(2026-09-19)

選択・「いまここ」の強調は **macOS 標準に合わせ、ウインドウが前(キー)で、その一覧が操作先のときだけアクセント色、それ以外は灰色**
(`Views/SelectionEmphasis.swift`)。それまでは面の色に選択が溶けるのを嫌って常にアクセント色にしていたが、左のツリーだけは `.sourceList`
形式で AppKit が後ろのウインドウで文字を淡くするので、**左ペインの文字だけが灰色になり、右ペインと選択の色はそのまま**という食い違いが出た
(ユーザー報告)。標準の側へ揃え、灰色の選択にもアクセント色のときと同じ反対色の縁を掛けて、面の色に溶ける件を防ぐ。

- リスト・ツリーの行: `NSTableRowView.isEmphasized`(AppKit が「キーウインドウかつ表がファーストレスポンダ」で立てる)。文字の白/ふつうは
  `interiorBackgroundStyle` の既定に任せる。**ツリーとリストの両方が選択を持つので、操作先でない側は灰色になり、キー入力の行き先が見える。**
- アイコン表示: `NSCollectionView` には同じ仕組みが無いので、`FileBrowserCollectionView.isSelectionEmphasized` をウインドウのキーの出入りと
  ファーストレスポンダの出入りで計り直す(名前の編集中も操作先に数える)。
- SwiftUI(ホームの左ペインの最上部の切り替えのボタン・コレクショングループのボタンとコレクションの行・表示切替・タイルとカバーの選択の枠、サイドパネルの
  モード切り替え・現在の行): `@Environment(\.appearsActive)`。グリッドのように大きな `body` では読まず、枠・重ねだけの小さなビュー
  (`SelectionEmphasisBorder` / `SelectionEmphasisHighlight` / `SelectionEmphasisReader` / `.selectionEmphasisForeground`)が自分で読む。
- **変えないもの**: ドロップの受け口(ドラッグを受けるウインドウは後ろにあるのがふつうで、Finder も後ろのウインドウでアクセント色の強調を出す)、
  状態の色(残っているページ・登録済みのメタデータ・開いている本の印など ―― 選択ではない)、ページ一覧の現在のページの枠(色を環境設定で選べる)。
- カットしたフォルダはツリーの行も淡くする(リスト・アイコン表示と揃える)。

### 後ろのウインドウで薄くするもの(2026-09-30)

ウインドウが後ろ(キーでない)のとき、**ホームの操作の帯と左ペインは薄く、中身は濃いまま**(Finder のツールバー・サイドバーと中身の分け方。
利用者の指摘「薄くなるものとならないものが混在している」と判断「Finder 基準で揃える」。`Views/InactiveWindowDimming.swift`)。

それまでは決めている所が無く、部品の種類で結果が分かれていた。macOS 27 で部品だけの検証アプリを作って測った結果:

| 部品 | 後ろのウインドウで |
|---|---|
| `.sourceList` の `NSOutlineView`(左のツリー) | AppKit がセルごと 50% にする(文字もアイコンも。テンプレートのアイコンはアクセント色も失う) |
| SwiftUI の文字、`.plain` / `.borderless` / `.link` / 標準ベゼルのボタン、`.borderlessButton` の `Menu`、テキスト欄 | 変わらない |
| スライダー・チェックボックス・`.borderedProminent` | アクセント色が灰色になるだけ |
| `.plain` の `NSTableView` / `NSOutlineView`(リスト表示)と列の見出し | 変わらない |

つまり薄くなっていたのはファイルブラウザの左のツリーだけで、同じ役割のスマートライブラリの左ペインも、上の帯も、各画面の操作列も濃いままだった。

| | 何が当たるか | 仕組み |
|---|---|---|
| 薄くする | 左ペインの最上部のボタン列(2026-12-05 まではホームのいちばん上の帯) / 本棚・コレクションの中・ファイルブラウザ・スマートライブラリの操作列(戻る・検索欄・並べ替え・表示切替・大きさのスライダー・インスペクタのボタンなど) / スマートライブラリの左ペイン / コレクションの画面の左ペイン(2026-12-05) / 旧ウェルカム画面の「直前の本へ戻る」 | `.dimsInInactiveWindow()` |
| 薄くする | ファイルブラウザの左のツリー | AppKit(`.sourceList`)まかせ。ただし AppKit が薄くするのはセルの `textField` / `imageView` だけで、セルに足したボタンには手を出さない ―― 見出しの「＋」は `GroupCellView` がキーウインドウの出入りで自分で 50% にする |
| 薄くしない | タイル・カバーとその題名、リストの行と列の見出し、空のときの案内、パスバー、進捗の帯、旧ウェルカム画面の中央の塊 | 何もしない |

- 濃さはツリーと同じ 50%(`InactiveWindowDimming.opacity`)。契機は `appearsActive` で、ツリーが薄くなる契機と一致する(実測: 別のウインドウが
  キー・アプリが後ろ・**このウインドウにシートが出ている間**はどちらも薄く、ポップオーバーを出しただけでは薄くならない)。
- 選択の色は上の「選択の強調」のまま。薄くする区画の中では、灰色になった選択がさらに 50% になる。
- **ドロップの受け口は薄くしない**(上の「変えないもの」と同じ理由)。薄くする区画の中に受け口があるときは、ドラッグが乗っている間だけ
  `unless:` でその区画を濃く戻す(スマートライブラリの「対象フォルダ」の節、コレクションの画面の左ペインのグループの並べ替えと
  コレクションの行・一覧へのドロップ ―― 2026-12-05 までは上の帯のチップの並べ替え)。
- ホームに新しいボタン列・操作列・左ペインを足したら、その入れ物に `.dimsInInactiveWindow()` を付ける。付け忘れても濃いまま残るだけ。
  2026-12-05 に足した `HomeLeftPaneHeader` と `CollectionSidebar` もこの決まりに従っている。
- ビューアのツールバー・サイドパネル・プログレスバーは対象にしていない(本の上に浮かぶ面で、ホームの話とは別)。
- 実機で確かめた(2026-09-30、使い捨てボリュームと空の本棚。ダーク + すりガラス ON、ライトはファイルブラウザだけ): ファイルブラウザ(リスト・アイコン)、
  スマートライブラリ、本棚、コレクションの中、旧ウェルカム画面の左上。地との輝度差で、ツリーの行の名前 185 → 94、操作列の名前 157 → 81、
  (当時の)帯のチップ 148 → 76、ツリーの「＋」103 → 53、リストの行 157 → 157、列の見出し・パスバーは変化なし。ドラッグ中の受け口の戻り方は画面では見ていない。
- **残っていること**(今回は変えていない): 選択中のチップ(今は左ペインのグループのボタン)・表示切替・スマートコレクションの行は、後ろでは地が「強調されていない選択」の灰色になるが、
  ホームの面の色がそれとほぼ同じ明るさなので、地が見えず「地の無い項目」に見える(選ばれていない側のほうが薄い地を持つぶん目立つ)。薄くする前からの件。

**アイコンは種類だけで引く**(`FileBrowserIconProvider`)。`NSWorkspace.icon(forFile:)` は到達できない共有で 30 秒ブロックし、
フォルダのカスタムアイコンを読みにデスクトップ・書類へ触れると TCC のダイアログが出る。本と画像の絵はアイコン表示だけに出す(→「サムネイル」)。

`NSPathControl.url` は設定しない(メインスレッドで各成分の `realpath` とアイコン取得が走る。FB22294400)。`NSPathControlItem` を自分で組む。

## ツリーの三角(2026-09-13、ユーザー要望)

子を読むとき(行を開いたとき)に、それぞれの子に**直下のサブフォルダがあるか**を `DirectoryProbe.hasSubdirectory` で 1 回だけ調べ、
無い行には三角を出さない(qooLibrary の同名の関数を写したもの)。段階 3 では TCC と往復を理由に調べていなかったが、次のように避けられる。

- `readdir` を最初のサブフォルダで打ち切る。数える規則は一覧と揃える(`.` で始まる名前・`UF_HIDDEN`・パッケージ・記号リンクは数えない。
  「隠しファイルを表示」の間は隠しフォルダも数える ―― `includesHidden`)。
- **TCC の保護下の場所はパスの文字列だけで除外**(`protectedPrefixes`。`~/Library` の他アプリのデータ・File Provider の置き場に、
  **デスクトップ・書類・ダウンロードを足した** ―― ホームフォルダの読み取りを許可した状態でホームフォルダを開くと、入ってもいない 3 つの中を読んで
  ダイアログが出るため)。**ネットワーク越しの場所はマウント表で除外**(子の数だけ往復しない)。
- 調べていない・調べられない行(ボリューム・ホームフォルダ・よく使う項目の根、除外した場所、読めない場所)は `nil` で、三角を出す
  (誤って消すと行き止まり、誤って出しても開いたら空、の非対称)。
- 自分の操作のあと(`requests.treeReload`)は、開いている行を読み直し、閉じている行の三角を調べ直す。**取り消し・やり直しは
  どのフォルダが変わったか分からない**ので `isUnknownScope` で全体を見直す(以前は何も知らせず、取り消しで戻ったフォルダがツリーに
  出てこなかった)。閉じている行の調べ直しは**まとめて 1 本の `FileSystem` で順に**行う(1 行ずつ投げると、取り消しのたびに閉じた行の数だけ
  スレッドが同時に立った。2026-09-14 の監査)。
- **Finder など外での変更**(2026-09-14): 開いている行のうちいちばん上のものを FSEvents で見張り(`FolderWatch`。
  ファイル単位のイベントのパスを受け取る)、**変わった項目の親の行とその項目の行だけ**を上と同じ手当てで読み直す。見張る顔ぶれは
  開閉・ボリュームの着脱・よく使う項目の変更・子の読み直しのたびに次のランループでまとめて入れ替える。`/` を見張ると FSEvents が
  `/System/Volumes/Data` を頭に付けて知らせることがあるので外して揃える。FSEvents はネットワークの共有では当てにならないので、
  アプリがアクティブになったときに**共有の上の開いている行だけ**を読み直す。使い捨てボリュームで、シェルからのフォルダの作成・削除・
  別の行への移動が 2 秒以内に出ること、閉じた行に三角が付くことを実機で確認(ホームフォルダの配下と共有では未確認)。
- **行を開閉しても、ほかの開いている行は描き直さない**(2026-09-29、ユーザー報告「ほかの行を開閉すると、開いている行が開き直すように
  描き直される」)。原因は 2 段。(1) 開閉のたびに見張る顔ぶれを入れ替えるので FSEvents のストリームを張り直すが、起点を渡して張った
  ストリームにはまず履歴が再生され、`FullHistory` は起点を含むかたまりの変更を**起点より前のものまで**再生し、最後に見張っている根の
  パスを持つ番兵(`HistoryDone`)が届く(FSEvents.h に明記。実測: フォルダ 2 つで 4 件 + 番兵、ホームと `/` で約 4,000 件)。それが
  そのまま「外での変更」として届き、開いている行が読み直されていた。番兵と、番兵より前に届く起点以前の変更は `FolderWatch` が
  捨てる(`FolderChangeStreamProgress`。自動登録フォルダ・自動リネーム・右ペインの見張りにも効く)。変更が続いている最中の入れ替えで
  まだ渡されていない変更を落とさないよう、直前 1 秒のうちにコールバックが呼ばれていたストリームだけは、受け取った最後の ID を次の起点に
  する。(2) 行の読み直しは、子の顔ぶれ・並び・三角・淡さのどれも変わっていなければ `reloadItem` を呼ばない(`ShownChild`)――
  FSEvents はファイル単位なので、開いているフォルダの直下でファイルが書き換わるだけでも読み直しは頼まれ、`reloadItem(_:reloadChildren:)` は
  配下の行を全部作り直す。`WatchTests` が入れ替えで何も再生されないことを見張る。ユーザーの手元で直ったことを確認。
- **グループの見出し(ボリューム・ホームフォルダ・よく使う項目)には開閉の印を出さない**(`shouldShowOutlineCellForItem`、2026-09-14、ユーザー報告)。
  `.sourceList` のグループ行はカーソルを乗せると右端に開閉の印(下向きの矢印)を出してセルを縮めるので、よく使う項目の「＋」に合わせると
  矢印が出て「＋」が左へずれた。グループは常に開いておく(`expandItem(group)`)ので、たたむ手段は無くした。ユーザーの手元で直ったことを確認。

## ツリーのネットワークとアンマウント(2026-10-25、ユーザー要望)

- **ネットワーク**: 環境設定 ▸ ファイルブラウザ ▸ ツリー「ツリーに「ネットワーク」を表示」(`fileBrowserShowsNetwork`、**既定 OFF** ――
  既定 ON だと、更新しただけの利用者全員にローカルネットワークの許可の確認が出る)が ON なら、LAN で SMB のサーバが見つかっている間だけ、ボリュームとホームの間に「ネットワーク」のグループを出し、サーバを
  1 行ずつ並べる(見つかっていなければグループごと出さない)。サーバの行は選べず子も無い ―― **クリック**(または右クリックの「接続」)で
  繋ぐ。macOS が認証(要れば)とマウントする共有の選択のダイアログを出し、マウントされたら右ペインがそのボリュームへ移る。繋いでいる間は
  行に回転表示。取り消したら何もしない。接続・マウントの失敗は macOS(NetAuthAgent)が自分のダイアログで知らせるので重ねて出さず、
  qooViewer にしか分からない失敗(接続サービスが動かない・断った)だけを出す(2026-10-25 の実機で二重に出た)。もうマウントしてある共有だけを選んだ(NetFS が EEXIST)ときは、
  そのボリュームへ移る(`NetworkMountLookup`)。ダブルクリックの 2 回目は無視する。ローカルネットワークの許可が無ければ、サーバの代わりに
  「ローカルネットワークへのアクセスが許可されていません」の行を出し、クリックで戻し方を案内する(docs/10)。ツリーを作り直しても前回の
  一覧から出す(本を開いて戻るたびに「ネットワーク」が後から差し込まれ、下の行が跳ねないように)。選べないのは、矢印キーで通りかかっただけで認証のダイアログが出ないように。
  Finder を通さない仕組みと実測は docs/10「ネットワークのサーバとボリュームの接続」。
- **アンマウント**: ネットワーク越し・外付け(取り外せる・取り出せる・内蔵でない)のボリュームの行の右端に取り出しの印を出す
  (`VolumeUnmounting.unmountableMountPoints`。起動ボリューム・内蔵のディスクのほかのボリュームには出さない)。押すとそのボリュームだけを
  アンマウントする(同じディスクのほかのボリュームは外さず、ディスクも取り出さない)。ビューアで開いている本がそのボリュームにあるとき、
  qooViewer の作業(コピー・書き出しなど。`RunningWorkRegistry`)が走っているときは断り、
  使用中で失敗したら理由を出す。右ペインがそのボリュームの中を見ていたら、外したあとはコンピュータへ移る。読み取り専用モードでも使える
  (ファイルを変えない)。同じことを右クリックの「「名前」を取り出す」からもできる(2026-10-27、利用者の要望。ツリーの行と右ペインの
  「コンピュータ」に並ぶボリュームの両方、印の付くボリューム 1 つを右クリックしたときだけ ―― `FileBrowserMenuCommand.eject`、
  `FileBrowserActions.ejectTarget`)。アンマウントできるかはボリュームの一覧を読むときに決めて項目に載せる
  (`FileBrowserEntry.isUnmountable`。ツリーと右ペインが同じ値を使う)。Finder がボリュームで「ゴミ箱に入れる」の代わりに出す位置なので、
  その群(ボリュームでは淡色の「ゴミ箱に入れる」と ⌥ の「すぐに削除…」)の後ろに置く。項目の数を選択で変えない決まりの例外で、Finder も
  ボリュームにしか出さない。印のボタンと右クリックは同じ入り口(`FileBrowserActions.ejectVolume`)を通り、外している最中のボリュームは
  ウインドウごとに `FileBrowserState.unmountingVolumePaths` が持つ(どちらから始めても、印と項目が淡色になりツリーの行が回転表示)。印のボタンは見出しの「＋」と同じく、輪郭は自分で描き、後ろのウインドウでは自分で薄くする。
  ボタンは名前のセルの右端(行の右端から 16pt。`FileBrowserCellView.accessoryTrailingInset`)に置く: `.sourceList` の選択の帯は
  AppKit が行の左右 10pt 内側に描くので、その内側に収まる(利用者の指摘: 行の右端から 4pt では帯からはみ出た)。行(`NSTableRowView`)に
  付けるとアクセシビリティの木に出ず VoiceOver から押せなかったので、セルの中に置く(2026-10-25 実測)。見出しの「＋」も同じ列へ移した。

## 現在のフォルダまでツリーを開く(2026-09-14、ユーザー要望)

環境設定「ファイルブラウザ」の「現在のフォルダまでツリーを自動で展開」(`fileBrowserExpandsTreeToCurrentFolder`、**既定 OFF**)。
ON なら右ペインで移動するたびに、現在のフォルダを含む根(ボリューム・ホームフォルダ・よく使う項目)のうち**いちばん深いもの**から親までの行を
1 段ずつ開き、現在のフォルダの行を選んで `scrollRowToVisible` する。道筋は `FileBrowserTreePath`(純粋関数。深さが同じ根は先に並ぶほう、
道筋の 1 段は完全一致を優先して無ければ大小文字を無視)、行を開いて待つのは `FileBrowserTreeView.Coordinator.reveal`。

- **右ペインがそのフォルダを読み終えてから始める**(`isLoading` が下りて `loadError` が無いとき)。読めなかったら開かない。道筋の階層は
  どれも現在のフォルダの祖先なので、右ペインが読めた以上ここで TCC の確認を新しく出さない。
- 子の読み込みは非同期なので、読み終えるのを待って(`childTurns.settle`)から次の段を開く。**途中で別のフォルダへ移った・ツリーの行をクリックした・
  設定を OFF にしたら**世代番号(`revealGeneration`)で残りをやめる。起動直後はボリュームの一覧を読み終えるまで待つ。
- ツリーの行をクリックして移ったときは何もしない。開いていたほかの行はたたまない。三角を消した行(`hasSubfolders == false`)が道筋に
  あれば、三角を戻して開く(右ペインが配下を読めた以上、サブフォルダはある)。
- 隠しフォルダ・パッケージ・記号リンクの先など、ツリーに出ない階層で道筋が切れたら、**その展開で開いた行をたたみ直す**(前から開いていた行は
  そのまま)。選択は外れたまま。以前は途中まで開いたまま残り、現在のフォルダが見えないのに途中の行だけが開いていた(2026-09-14 に変更)。

## Tab でのペインの行き来(2026-09-30、ユーザー要望)

左のツリーと右のリスト・アイコン表示は、それぞれの中では矢印キーで動けたが、ペインの間は Tab でも移れなかった(AppKit の一覧は Tab を
「次のキービューへ」に使うが、SwiftUI に載せた `NSViewRepresentable` の間ではどこへも移らない)。Tab / ⇧Tab(修飾キーは ⇧ だけ。
`isFileBrowserPaneSwitchKey`)で、焦点のあるペインからもう一方へ移す。

- 仕組み: 一覧の `keyDown` が `FileBrowserState.requestFocus(_:)` を呼び(ツリー = `FileBrowserOutlineView.onTabKey`、リスト =
  `FileBrowserTableView.onTabKey`、アイコン = `FileBrowserCollectionViewHandling.focusTree`)、`requests.focus`(頼むたびに別の値)の変化を
  相手の一覧が `update` で拾って `makeFirstResponder` する(SwiftUI の更新の外で)。作った時点の頼みは済んだことにする
  (表示の切り替えでリストとアイコン表示が入れ替わっても、古い Tab が効かない)。
- **右ペインへ**: 何も選ばれていなければ先頭の項目を選ぶ(焦点が移ったことが見えるように。選ばれていれば触らない)。
- **ツリーへ**: 現在のフォルダの行が見えていればそれを選んで焦点を受ける。**見えていなければ、「現在のフォルダまでツリーを開く」と同じ道筋
  (`reveal`)で開いて選んでから受ける**(設定が OFF でも。ユーザーの期待 2026-09-30)。開き終える前に別の行をクリックした・別のフォルダへ
  移ったら受けない(`focusRevealGeneration`、世代は上の節と同じ)。道筋が切れた(隠しフォルダの下など)・右ペインが読めていないときも、
  焦点だけは受ける。「コンピュータ」の行は無いので、選択なしで受ける。
- スマートライブラリのリスト表示(`SmartLibraryOutlineView`)は `onTabKey` を持たないので、今までどおり。
- `FileBrowserStateTests.focusingTheContentPaneSelectsTheFirstItemWhenNothingIsSelected` が頼みの形を見る。焦点の移動そのものは実機で確認する。

### 作り直した一覧への焦点の引き継ぎ(2026-10-07、ユーザー要望)

ホームは本を開いている間は畳まれる(ContentView が WelcomeView をビューアと差し替える)ので、本を閉じて戻った一覧はどれも焦点を持たず、
開くときにアクセント色だった選択が灰色(上の「選択の強調」)で戻り、矢印キーも届かなかった。一覧の AppKit のビュー(リスト・アイコン・
ツリー)が `FileBrowserPaneFocusKeeper` を持ち、**ウインドウから外れる時点で焦点を持っていたか**を `FileBrowserState.notePaneLeavingWindow`
へ控え、作り直した同じペインの一覧がウインドウへ入ったとき(SwiftUI の更新が済んだ後)に 1 度だけ取り戻す(`takeFocusToRestore`)。
焦点を持たずに外れたペインは、自分の古い控えを捨てる。文字の入力中(検索欄など)からは奪わない。表示形式の切り替え(リスト ↔ アイコン)・
ホームのモードの行き来でも同じように引き継ぐ。スマートライブラリのリスト表示は対象外。
`FileBrowserStateTests.focusIsRestoredOnlyToThePaneThatHeldIt` が控えの形を見る。

## ツリーの Return(2026-09-30、ユーザー要望)

ツリーの選ばれている行で Return / Enter を押すと、行を開閉する(開いていればたたみ、閉じていれば開く。三角の無い行では何もしない)。
それまで Return は何もしなかった(`NSOutlineView` の標準)。`FileBrowserOutlineView.onReturnKey` → `FileBrowserTreeView.makeNSView`。
グループの見出しでは何もしない。⌘↓ は含めない(右ペインでは「開く」だが、ツリーの Return は開閉なので)。

- **画像フォルダ**(それまで未定義)は、右ペインの Return と同じ設定「画像フォルダを開くとき」に従う(`FileBrowserActions.openTreeRow`):
  「本として開く」側なら画像フォルダかを調べて(`FileSystem` の上で 1 回)、本なら開き、本でなければ開閉。「中へ移動」側(既定)なら調べずに
  開閉 ―― ツリーの行はもう現在のフォルダなので、「中へ移動」に当たるものは無く、その代わりが開閉。調べている間に別の行へ移っていたら、
  元の行は触らない。
- **本とみなすのは直下に画像があるフォルダだけ**(規則 1、`DirectoryBrowser.directlyContainsImageFile`。利用者の指示 2026-09-30)。当時の右ペインの
  「開く」は `isSingleBookFolder`(規則 2 = 章ごとに画像フォルダを分けた本も含む)で判定していたが、ツリーでそれを使うと、画像入りのサブフォルダを
  持つだけの棚のフォルダ(使い捨てボリュームの根に画像フォルダが 1 つ並んでいた)が Return で本として開き、展開できなかった(実機検証)。
  2026-10-24 に右ペインもこの規則 1 にそろえ、ボリューム(根の行)・マウントポイントは設定に関わらず開閉にした(→「移動の規則」)。
- スマートライブラリのリスト表示(`SmartLibraryOutlineView`)は `onReturnKey` を持たないので、今までどおり。
- 使い捨てボリュームで実機確認(2026-09-30): 三角の無い行で何も起きない・開閉・設定「ビューアで開く」で画像フォルダが本として開く・
  同じ設定で章フォルダを持つだけの根は開閉する。

## ツリーのサブフォルダの並び(2026-09-14、ユーザー要望)

環境設定「ファイルブラウザ」の「サブフォルダを右と同じ順に並べる」(`fileBrowserTreeFollowsListSort`、**既定 OFF** = 従来どおり名前の昇順)。
ON なら、ツリーで開いた行の子を右ペインと同じ `FileBrowserState.sort`(基準・向き)で並べる。

- **根(ボリューム・ホームフォルダ・よく使う項目)の並びは変えない**。ボリュームは起動ボリュームが先頭、よく使う項目はユーザーが並べ替えた順のまま。
- 比較は右ペインと同じ `FolderBrowserSort.sorted` を使うので、右ペインに並ぶフォルダ同士の前後とツリーの並びは必ず一致する。子はフォルダだけなので
  「フォルダを上に」は効かない。フォルダはサイズを持たず種類も同じなので、サイズ・種類で並べたときは名前で決まる(向きは効く)。
- 並べ替えに要る値は子を読むときの `FileBrowserEntry` を `Node.listing` に持たせる。基準・向き・設定が変わったら**読み直さずに**読み込み済みの子を
  並べ直し、並びが変わった行だけ `reloadItem(_:reloadChildren:)` する。同じ `Node` を使い回すので、開いている孫の行は閉じない。
- 並べるのは読み込みの結果を受け取った時点の並び(読んでいる間に基準が変わっても古い順では入らない)。`FileBrowserTreePath` はパスで子を探すので、
  「現在のフォルダまで開く」は並びに関係なく動く。
- **変更日で並べているときは、中身が変わったフォルダの親の行も読み直す**(2026-09-17、ユーザー報告。`reloadExpandedRows`)。中身が変わった
  フォルダは自分の変更日も変わり、親の行の子の並びが変わる。以前は変わったフォルダとその中身の行しか読み直さなかったので、右ペインのフォルダ
  から親の違うサブフォルダ(兄弟など)へファイルをドロップしても、運び先の親の行が並び替わらず、たたんで開き直すまで古い順のままだった
  (操作の `affected` は運び先と運び元のフォルダだけで、FSEvents も運んだファイルのパスしか知らせない)。親は開いている行だけ読み直す
  (閉じた行の三角の有無は変わらない)。作成日は変わらず、フォルダはサイズを持たないので、ほかの基準では足さない。
  実機検証(Debug、使い捨てボリュームの合成名): 修正前のビルドで再現(8 秒待っても並ばない)、修正後はドロップから 1 秒以内に並び替わり、
  シェルでの移動(FSEvents)でも並び替わることを確認。
- **右ペインに出ているフォルダの行は、右ペインが読んだ値で並べる**(2026-10-10、ユーザー報告「ON にして変更日順で並べていると、左右の並びが
  ずれることがある」)。比較は同じでも、**並べる値**(変更日)を左右が別々に読んでいた。読み直すきっかけが左右で違うので、片方だけが新しい値を持つ
  場面が残っていた:

  | きっかけ | 右ペイン | ツリーの行 |
  | --- | --- | --- |
  | そのフォルダへ移る・戻る・上へ | 読み直す | 読み込み済みなら読まない |
  | アプリがアクティブになる | 読み直す | ネットワーク上の行だけ |
  | FSEvents(ローカル) | 直下とその 1 段下の構造の変化・あふれ | 変わった項目・親・(変更日順なら)祖父母の行。あふれは根の行だけ・リンクを含む根の下は当たらない(→ 下で修正) |
  | ネットワーク上の外での変更 | 移る・アクティブ化 | アクティブ化だけ |
  | アプリ自身の操作 | 影響したフォルダと親 | 影響したフォルダ・親(変更日順) |
  | 読み直している最中の変更・SMB の属性キャッシュ | 読み終えてから 1 回 | 読み終えてから 1 回(別々の時刻) |

  1 つずつ直しても、きっかけを足すたびにまた片寄る。そこで**同じフォルダは 1 か所で読む**: 右ペインが読み終えるたびに、ツリーへ出る子
  (`isNavigableFolder`)を `FileBrowserState.loadedFolderListing` に出し(中身が同じでも通し番号を進める)、ツリーは同じフォルダの開いている行を
  自分で読まずにその値で組み直す(`FileBrowserTreeView.Coordinator.update`。いる子は三角をそのまま、新しい子だけ調べ直す)。ツリーが自分で読んだ子(行を開いた・
  FSEvents で読み直した)が右ペインの値と違えば、右ペインに読み直してもらい(`reloadForTree`、読んでいる最中なら読み終えてからもう 1 回)、その
  結果でまた揃える。揃えるのは「右ペイン → ツリー」の一方向だけで、揃えるときツリーは読まないので、行き来が止まらなくなることは無い。
  隠しファイルの扱いが違う一覧(切り替えの直後)は揃えない。右ペインに出ていないフォルダの行は今までどおり自分で読む(比べる相手が無い)。
  **どちらが新しいかは読み始めた順で決める**(2026-10-10 の監査の 4)。左右とも読み始めるときに `FileBrowserState.takeReadTicket()` の番号を
  取り(右ペインは `LoadedFolderListing.readTicket`、ツリーの行は `Node.childrenReadTicket`)、`LoadedFolderListing.treeAction` が決める:
  ツリーの子が右ペインの一覧より前に読み始めたもの(または読めなかった)なら一覧を取る、後に読み始めたもので中身が同じなら何もしない、
  後で中身が違えば右ペインに読み直してもらう。ツリーが読み終えたとき右ペインが同じフォルダを読んでいる最中なら比べずに待つ
  (`isReadingFolder`。読み終えた一覧が来たところで比べる)。以前は先に読み終えた側の古い値と比べていたので、同じ FSEvents の知らせで
  左右がほぼ同時に読み直すたびに、右ペインに余分な読み直し(数万件のフォルダでは一覧を読んで並べる分の CPU)を 1 回させていた。
  頼んだ読み直しはツリーより後に読み始めるので、次は必ずツリーが取る側になる(行き来しない)。
  実機検証(Debug、使い捨てボリュームの合成名、2026-10-10): ツリーだけが FSEvents を取りこぼす状態は、**記号リンクを途中に含むパスを
  よく使う項目に登録**すると作れる(FSEvents はリンクを解いたパスで知らせ、ツリーの行の id と合わない。右ペインは
  `watchedFolderSpellings` で両方の書き方を持つので拾う)。修正前のビルドでは、シェルでサブフォルダにファイルを足すと右ペインだけが
  並び替わった。修正後は左右が同じ順に並び、フォルダの追加・削除、開いている孫の行(開いたまま)、記号リンクを含まない普通のパスでの
  連続した変更でも一致した。
- **ツリー自身の取りこぼしと、書き方の違いも塞いだ**(2026-10-10、上の修正の後に残っていた穴。ユーザー指示):
  - **記号リンクを含む根の下の行へも FSEvents を当てる**(`FileBrowserTreeWatchPlan`)。FSEvents はリンクを解いたパスで知らせるので、
    リンクを途中に含むパスの根(よく使う項目など)の下の行は、右ペインに出ていない間ずっと外での変更を受け取れなかった。開いている根の行ごとに
    書き方(`FileBrowserState.watchedFolderSpellings`: リンクを解いたパス・`/private` 付き)を FileSystem の上で調べ、知らせのパスを行のパスへ
    読み替えて当てる(同じ実体を別の根の下にも出していれば両方)。子の行はリンクを出さない(`isNavigableFolder`)ので、根ごとの表で配下すべてに
    当たる。見張るフォルダの重なりも**リンクを解いたパス**で判定する(文字列の包含で除くと、あるボリュームの根の行と、その中の、リンクで別の
    ボリュームを指すパスの行を開いているとき、後者が前者の配下として外れた)。
  - **根の書き方は根ごとに 1 回だけ調べ、ネットワーク上のボリュームには触れない**(2026-10-10 の監査の 1)。最初の作りは見張りを入れ替えるたび
    (行の子を読み終えるたび・右ペインの一覧を取り込むたび)にすべての根を `resolvingSymlinksInPath` で解き直していた。何も変わらない回にも
    FileSystem のスレッドを起こし、リンクの先が応答しない共有(よく使う項目の `~/NAS` が共有の上のフォルダを指すなど ―― 根のパスはローカルなので
    「ネットワーク上の行は見張らない」の判定を通る)なら 1 回 30 秒(NFS の hard マウントなら無限)塞がったスレッドが積もり、最後はアプリの FileSystem
    全体が止まりえた。今は書き方を根の行のパスごとに覚え(根をたたむ・マウント表が変わると捨てて調べ直す)、リンクは
    `FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes` が 1 階層ずつ解く: 次に `lstat` するパスがマウント表(文字列で引く)で
    ネットワーク上のボリュームに入るなら、その手前でやめる。そういう根(とリンクが循環している根)は `isWatchable == false` で、配下の行は見張らない
    (FSEvents はネットワーク上では飛ばず、ストリームの生成も塞がる)。調べている最中の根の配下の行も、調べ終えるまで見張らない。
    既知の制限: リンクの先がネットワーク上の根の配下の行は、アクティブ化の読み直し(`FileBrowserTreeView.Coordinator.start`、行のパスで判定)にも入らない
    (この修正の前から同じ。入れると、子を読むたびの三角の問い合わせ ―― これも行のパスで判定 ―― が共有へ飛ぶ)。
  - **あふれた知らせ**(`mustScanSubdirectories`)は、そのパスの配下の開いている行を全部読み直す(右ペインの `eventsRequireReload` と同じ扱い。
    以前はそのパスと親の行だけだった)。
  - **「フォルダへ移動…」で打ったパスは、ディスク上の名前の書き方に直してから移る**(`FileBrowserListing.onDiskSpelling`)。大小文字を区別しない
    ボリュームでは `/volumes/x` と打っても開けるが、表示中のフォルダのパスが実際の名前と違う書き方のままだと、同じフォルダのツリーの行(子の名前は
    列挙で得た実際の名前)と別物になり、行が選ばれず、右ペインの一覧で行を揃える仕組みも働かなかった(ウインドウの題・最後に表示したフォルダも
    打った書き方のままだった)。各階層の名前は `nameKey`(ディスクに書かれた名前。記号リンクは辿らずリンク自身の名前、NFD もそのまま ―― 実測)で、
    打った名前と**大小文字・正規化の違いしかないときだけ**置き換える(マウントポイントでは `nameKey` がボリューム名を返しうる。同じ名前の
    ボリュームが 2 つあると `/Volumes/X 1` の名前が `X`)。Swift の `String` の `==` は正規化の違いを同じとみなすので、違いはスカラーで見る。`standardizedFileURL` は通さない(実在するパスの頭の
    `/private` を外すので、`/private/var/…` が `/var/…` になった。CI で発覚 ―― 手元のテストはサンドボックスの中で走り、作業フォルダが
    `/private` を含まないので素通りした)。
  - 実機検証(Debug、使い捨てボリュームの合成名、2026-10-10): 直前のビルド(70e1970)で、リンク越しのよく使う項目の行がシェルでの変更に
    追従しないこと、`/volumes/qvsorttest/real/shelf` と打つと題・最後に表示したフォルダが小文字のままでツリーの行が選ばれないことを再現し、
    修正後のビルドで、題が `Shelf`・行が選ばれ・リンク越しの行も右ペインと同じ順に並び替わることを確かめた。シートの欄は AX で値を入れ、
    ボタンは `AXPress` で押した(→ [12](12-verification-and-debugging.md)「キー入力を送らない」)。

## アイコン表示を AppKit にした理由(2026-09-15、ユーザー判断)

アイコン表示だけが SwiftUI(`LazyVGrid`)で、リスト・ツリー(AppKit)と同じ機能を別の仕組みで作り直していたので挙動がずれた。ドロップでは
`DropInfo` にドラッグ元が許す操作が無く、他のアプリからの移動を「Finder が最前面のときだけ」と推し量っていた。右クリックは SwiftUI の
`.contextMenu` と AppKit の `NSMenu` の 2 系統で、淡色のサブメニューを押せないボタンで描く回避策が SwiftUI 側だけにあった。選択・帯で選ぶ・
矢印キー・名前の編集・ドラッグの開始が自前で、`LazyVGrid` が画面外のセルの絵を手放さないので帳簿(`LazyCellImageBudget`)で数えて作り直していた。

`NSCollectionView` にしてリストと同じ口に揃えた:

| 役目 | アイコン表示 | リストと共有するもの |
|---|---|---|
| 選択・⌘ / ⇧ クリック・余白からの帯 | `NSCollectionView` の標準(⇧ クリックは範囲ではなく追加。Finder のアイコン表示と同じ) | ―(リストは `NSTableView` の標準) |
| 矢印キー | `FileBrowserState.moveSelection`(`GridKeyboardNavigation`)。起点はクリックで選んだ項目(`setSelectionAnchor`)。**⇧ で起点からの範囲**(2026-09-27。それまでは ⇧ を付けても 1 件を選び直していた。スマートライブラリ・本棚と同じ) | ―(標準の矢印キーは独自のレイアウトで右矢印が真下へ移り、下矢印で動かなかった。実機 2026-09-15) |
| type-select | `FileBrowserCollectionView.keyDown` → `FileBrowserState.typeSelect`(`NSCollectionView` には無い) | ― |
| Return / ⌘↓ で開く、⌘⌫ / ⌥⌘V / ⌘[ / ⌘] / ⌘↑、コピー・カット・ペースト | `FileBrowserCollectionView.keyDown` / `copy:` など | `FileBrowserEditCommand.forKey`、`FileBrowserEditResponding` |
| 右クリック | `menu(for:)` で押したセルを控え、`menuNeedsUpdate` で組む | `FileBrowserMenuBuilder`(対象の規則も同じ) |
| 出し口 | `pasteboardWriterForItemAt`、読み取り専用ならコピーだけ | `FileBrowserActions.pasteboardWriter`、`fileBrowserDragSourceMask` |
| 受け口 | `draggingEntered` などを自前で(フォルダのセルならそのフォルダ、ほかは表示中のフォルダ。全体のときはペインの枠) | `FileBrowserActions.dropDecision(for:into:)`(ドラッグ元のマスクを見る) |
| 名前の編集 | セルの名前の欄をそのまま編集できる形に切り替える | `FileBrowserNameField`(実名に差し替えて拡張子の前を選ぶ) |
| 当たり先 | **セル**(`FileBrowserIconCellView.hitTest`)が中の部品を当たり先にしない(編集中の欄だけ通す)。一覧の `hitTest` は上書きしない | `FileBrowserTableView.hitTest` と同じ考え |

- 標準の受け口(`validateDrop` / `acceptDrop`)は使わない。「セルの間へ差し込む」表示を前提にしていて、表示中のフォルダ全体を受け口にする形が無い。
  `draggingEnded` / `concludeDragOperation` は上書きしない(ドラッグ元の終わりの通知が止まる。ツリーの件)。ドラッグ中の端のスクロールも自分で行う。
- 並べ方は `FileBrowserIconLayout`(`NSCollectionViewLayout` の子。同じ大きさのセルを間隔を固定して左上から詰める。本棚の `FixedGridColumns` と同じ見え方)。
  中身が少なくても見えている範囲いっぱいまで一覧にする(余白のどこからでも帯・右クリック・ドロップが一覧に届く)。
- 名前は 2 行まで、長い名前は中ほどを「…」で詰める(`FileBrowserIconView.twoLineName`。Finder と同じく両端を残す)。名前は**セルの `draw` で描く**
  (編集欄は編集のときだけ出す)。本文・後ろに敷く反対色の輪郭・2 行に詰める計算がすべて同じ `NSString` の描画と属性なので食い違わない。
  詰める計算は、残す文字の 1 行の幅の合計が 2 行ぶんを明らかに超える長さを測らずに飛ばす(字の幅は 1 字ずつ覚える。3 回目の監査。
  以前は 1 文字ずつ全部を `boundingRect` で測り、ピンチのたびに見えているセルの数だけメインを止めた。結果は変わらないことを 400 通りで確かめた)。
- 名前の編集中は一覧を取り込まないので、**余白へのドロップ・背景のメニューは最後に取り込んだフォルダ(`displayedFolder`)を使い**、編集中に
  表示するフォルダが変わったら打った名前で確定してから取り込む(リストも同じ。3 回目の監査)。セルの絵の依頼は、画面から外れたとき・ビューを
  捨てるときにも取り消す(`prepareForReuse` を通らずに捨てられるアイテムの Task が残っていた)。画面の外に用意されたアイテムは `deinit` で取り消し、
  `didEndDisplaying` は既に別の位置で使い回されたアイテムの依頼を取り消さない(4 回目の監査)。ペーストした項目を選ぶ依頼は、同じフォルダの
  reveal でも捨てる(後の読み直しで利用者の選択を上書きしない)。
- 名前のクリックからの編集は、`mouseDown` で「押す前にその 1 件だけが選ばれていた」「名前の文字の上」「修飾キーなし」「ドラッグが始まらなかった」を
  見て、ダブルクリックの間隔だけ待ってから始める(その間の次のクリック・キー・ドラッグで取りやめ)。
- 絵はセル(`FileBrowserIconItem`)が頼み、使い回されるときに取り消して捨てる。ピンチは `magnify(with:)`。
- ドラッグ中、`NSCollectionView` は運んでいるセルを隠すので、始まった直後に戻す(Finder・リストと同じく元の場所に残す)。
- **実機の検証で見つけて直したもの**(2026-09-15。使い捨てボリュームの合成名の項目で、クリック・⌘ / ⇧ クリック・余白のクリックと帯・矢印キー・
  type-select・右クリック(セル / 余白)・名前のクリックからの変更と Return / Esc / ⌘Z・ダブルクリックでの移動と ⌘[・一覧の中のドラッグ・
  Finder との往復のドラッグ・大きさの変更・読み取り専用モード・ウインドウの開閉 3 回 × 2 巡の `heap`・ダーク + 白 100% の面を確認):
  1. **一覧の `hitTest` で一覧自身を返すと、セルをクリックしても選択されない。** `NSCollectionView` は当たり先のビューからセルを見分ける
     (`indexPathForItem(at:)` が nil を返した)。部品を当たり先にしない処理はセルの側へ移した。
  2. **流し込み(`NSCollectionViewFlowLayout`)の結果の x だけを書き換えると、見えている位置と当たり判定が食い違う**(当たり判定は書き換える前の
     位置で引かれた)。位置を最初から決める独自のレイアウトにした。
  3. **独自のレイアウトでは標準の矢印キーが崩れる**(右矢印で真下へ、下矢印で動かない)。矢印キーは `FileBrowserState.moveSelection`
     (`GridKeyboardNavigation`。一度消したが戻した)で自分で動かし、クリックで選んだ項目を起点にする(`setSelectionAnchor`)。
  4. 名前を `NSTextField` に描かせると、測った 2 行と欄の折り返しが食い違って 3 行目が欠け、輪郭と本文の折り返しもずれて白 100% の面で文字が潰れた →
     セルの `draw` で描く。中略は二分探索だと単語の折り返しのせいで短く詰めすぎたので、長い方から 1 文字ずつ試す(結果は名前と幅ごとに覚える)。
  5. ドラッグ中に元のセルが消えた → 戻す(上)。
  ⇧ クリックは範囲ではなく追加(`NSCollectionView` の標準。Finder のアイコン表示と同じ。SwiftUI 版は範囲だった)。
- ペイン全体の SwiftUI の受け口(`FileBrowserDropDelegate`)は、一覧の外(操作列・トースト)を覆うためだけに残した(覆わないと、断ったドロップを
  ウインドウ全体の「本を開く」受け口が拾う)。

## リストの列(2026-09-14、ユーザー要望)

- **見出しの右クリックで列を出す・隠す**(Finder と同じ)。見出し(`NSTableHeaderView.menu`)に行とは別の `NSMenu` を付け、
  `menuNeedsUpdate` で行のメニューと見分ける。列は今の並び順に、表示中はチェック付き。**名前の列は淡色で隠せない**。
  隠している列は `FileBrowserState.hiddenListColumns`(`Column.rawValue` の集合)。**保存が無いときは作成日だけを隠す**
  (`defaultHiddenListColumns`、ユーザーの判断)。空の配列も保存するので「全部出した」を「保存なし」と取り違えない。
  `autosaveName` も Hidden を保存するが、表示は状態の側に合わせる(`applyHiddenColumns`)。
- **名前の列は見えている幅に合わせ直す**(2026-09-27、利用者の報告。`TableFlexibleColumnFitter`)。`autosaveName` は幅も戻すが、戻した
  合計が今の一覧より広いと AppKit は合わせ直さない(`.firstColumnOnlyAutoresizingStyle` が伸び縮みさせるのは幅が変わったときの差だけ)。
  広いウインドウで保存された名前の列(実測 1935pt)がそのまま戻り、名前の列に余りがあるのに「種類」が見切れて横のスクロールバーが出ていた。
  見えている幅が変わったとき・ほかの列の幅を変えたとき・列を出し入れしたとき・作った直後に、名前の列を「見えている幅 − ほかの列」にする
  (最小幅より狭くはしない。名前の列そのものを広げたときは合わせ直さない)。スマートライブラリのリストの題の列も同じ。
- **見出しのドラッグで列を入れ替える**のは `allowsColumnReordering` の標準のまま(段階 3 から効いていた。実機で確認)。
  **名前の列は先頭から動かさず、ほかの列も名前の前へは入れない**(`tableView(_:shouldReorderColumn:toColumn:)`。Finder と同じ)。
  以前の保存で名前の列が先頭でなければ、作るときに先頭へ戻す。
- 見出しの右クリックのメニューには、AX で見ると題の無い淡色の項目が 1 つ末尾に付く(画面には出ない。システムが足すもの)。

- type-select(段階 4b、2026-09-14): `FileBrowserState.typeSelect(_:now:)`。文字のキーで表示名の先頭が一致する項目を 1 件選んでスクロールする。
  1 秒空くと打ち直し、**1 文字(同じ文字の連打を含む)は選択の次から一巡、2 文字以上は先頭から**。大小文字・濁点・全角半角は区別しない。
  ⌘ / ⌃ / ⌥ 付きと制御文字・機能キー(U+F700〜)は受けない。
- **編集欄を出している間は、一覧の `.onKeyPress` をすべて素通しにする。** SwiftUI の焦点が一覧に残っていると、AppKit のファーストレスポンダが
  編集欄でも `.onKeyPress` が先にキーを取り、打った文字が type-select に、Return が「開く」になった(実機)。編集を始めるときに一覧の焦点も外す。

## 右クリック

`FileBrowserMenuCommand.groups(for:)` が種類(`FileBrowserMenuKind`: フォルダ / ファイル / 空きスペース / ツリー)ごとの並びを持ち、
3 つの一覧で共有する(要望の一覧どおり)。種類は右クリックした 1 件で決める。
対象は「選択に含まれていればその全部、外ならその 1 件」。できない項目は淡色(**項目の数は選択の状態で変えない**)。
コレクション・このアプリケーションで開く・メタデータ・書き出しの項目は段階 8 でつないだ(→「既存機能との接続」)。
「圧縮」「展開」はサブメニュー(→「圧縮・展開」)。サブメニューの親も子と同じ条件で淡色にする(項目の数は変えない)。
空きスペースには「表示」「並べ替え」のサブメニューが付く。

**並びの方針(2026-10-01、利用者の決定)**: 上は Finder 由来の項目を Finder の群の並びで、**アプリ固有の項目は下にまとめる**
(Finder がクイックアクション・サービスを下に置くのと同じ)。ただし Finder にそろえ切ることはせず、群として適切に並んでいればよい。
`FileBrowserMenuCommand.groups(for:)` のコメントが正で、`FileBrowserIntegrationTests.appSpecificItemsComeAfterFinderItems` が
「1 つの群に両方を混ぜない・アプリ固有の群は最後に続く」を確かめる。

| 群 | ファイル | フォルダ | ツリー |
|---|---|---|---|
| 開く | 開く・新規タブ/ノーマル/シークレットウインドウで開く・このアプリケーションで開く | 同じ | 同じ |
| ゴミ箱 | ゴミ箱に入れる(⌥ ですぐに削除) | 同じ | フォルダと同じ |
| 情報 | 情報を見る・名前を変更・圧縮・展開・エイリアスを作成・クイックルック | 展開なし | フォルダと同じ |
| コピー | コピー(⌥ でパス名)・カット・ペースト | + 新規フォルダ | フォルダと同じ |
| 場所 | Finder で表示 | + よく使う項目に登録 | フォルダと同じ |
| アプリ | コレクションを作成・登録 ─ メタデータの編集・本の書き出し | 同じ ─ スマートライブラリの対象に追加・自動リネーム ─ シークレットフォルダ | フォルダと同じ |

**ツリーの行は右ペインのフォルダと同じメニュー**(2026-10-04、ユーザー要望「同じフォルダなら極力同じメニューに、右ペインに合わせる」。
それまでは開く・情報を見る・ペースト・新規フォルダ・場所・スマートライブラリ・自動リネーム・シークレットフォルダだけだった)。
`groups(for: .tree) == groups(for: .folder)` をテストが確かめる。違いは 2 つ:
- **根の行**(ボリューム・ホーム・よく使う項目。`FileBrowserMenuContext.isTreeRoot`)では、カット・ゴミ箱に入れる・すぐに削除・名前を変更・
  クイックルック・メタデータの編集が淡色(ユーザー決定。根を移す・消すとツリーの根そのものが動き、ホームをゴミ箱に入れる項目を押せる状態に
  しない。右ペインへ出す 3 つは、根の親フォルダを読む許可が無いことがある)。コピー・ペースト・圧縮・エイリアスは元を変えないので根でもよい。
  ただし**ホームの行の「ここに圧縮」「エイリアスを作成」は淡色**(行き先の親 /Users へ書けず、押すと必ず失敗を報告した。2026-10-04 の監査
  FBA-10。`FileBrowserActions.isHomeTreeRoot` ―― パスの文字列だけ)。「保存先を選んで圧縮…」は動く。よく使う項目の根は親へ書ける許可が
  あれば成功するので淡色にしない(書けるかを確かめに行くと、ネットワーク上の根でメインを止めうる)。
- **名前を変更・クイックルック・メタデータの編集**は右ペインの一覧の選択を相手にする仕組み(名前の欄は一覧の行・パネルの受け手は一覧・
  インスペクタは一覧の選択)なので、**右ペインを行の親フォルダへ移してその行を選んでから**行う(`FileBrowserActions.performOnTreeRowInList`、
  ユーザー決定 B。「戻る」で元のフォルダへ戻れる)。ツリーの中で完結させる案(行に名前の欄・パネルの受け手)は、名前の編集の安全策を
  作り直すことになるので採らなかった。読み終える前に別のフォルダへ移った・一覧に無いときは鳴らす。
  **親フォルダの無い行**(隠しファイルを表示しているときに Macintosh HD ▸ Volumes の下に並ぶボリュームの行 ―― 根ではないふつうの
  フォルダの行だが、右ペインではボリュームとして「コンピュータ」に並ぶ)も、この 3 つは淡色(`FileBrowserActions.canRevealTreeRowInList`。
  2026-10-04 の監査: 押せるのに何も起きなかった)。

圧縮・エイリアスでできたものは行のフォルダの親に置かれる(右ペインが行のフォルダ自身を見せているときは見えない)。表示中のフォルダを
ツリーからゴミ箱に入れると、右ペインは残っている祖先へ移る(読み込みの notFound)。実機で確かめたこと(Debug・使い捨てボリュームに合成名):
メニューの並びと根の行の淡色、ツリーの ⌘⌫ でゴミ箱へ入り右ペインが親へ移る・根の行の ⌘⌫ は何もしない、右ペインが行のフォルダ自身のときの
名前を変更(親へ移って名前の欄が開き、確定できる)・クイックルック(パネルが開く)・メタデータの編集(インスペクタのタイトル欄に焦点)。

**シークレットフォルダ**(2026-10-03。`FileBrowserMenuCommand.secretFolder`、`FileBrowserSecretFolderActions.swift`): フォルダ 1 つ(リンクは先)が
相手。一覧にそのまま載っていれば題が「シークレットフォルダから外す」に替わる(項目の数は変わらない)。別のシークレットフォルダの中のフォルダ・
元からシークレットウインドウでは淡色(パスを保存する設定なので、よく使う項目と同じ扱い)。シークレットフォルダの本を表示しているノーマルの窓では
普段どおり(窓の性質は元のモード。docs/06「シークレットフォルダ」)。シークレットフォルダの中の項目だけを選んでいるときは「コレクションを作成/
に登録」が淡色(`canAddToCollections`。`CollectionStore.makePendingItems` が断るので)。サイドパネルのフォルダブラウザの右クリックにも同じ項目がある。

Finder の実物(macOS 27、使い捨てボリュームのファイルの右クリック)は「開く・このアプリケーションで開く ─ ゴミ箱に入れる ─ 情報を見る・
名称変更・圧縮・複製・エイリアスを作成・クイックルック・コピー ─ 共有 ─ タグ ─ クイックアクション・サービス」。そろえていない点:
新規タブ・ウインドウで開く(アプリの項目だが開くの群)、展開(Finder の右クリックには無い。圧縮の隣)、コピーを独立した群にして
カット・ペーストと並べる、よく使う項目に登録(Finder の「サイドバーに追加」。Finder ではファイルメニューにだけある)を Finder で表示の隣。
ファイルメニューも同じ方針で、Finder のファイルメニューの群の順(開く ─ 情報を見る・名前・圧縮・展開・エイリアス・クイックルック ─
よく使う項目に登録 ─ ゴミ箱)。
ツリーのよく使う項目の行だけ「よく使う項目から削除」が付く。
よく使う項目の並びは、ツリーでその行をドラッグして入れ替える(→「ドラッグ&ドロップ」)。
フォルダ(一覧)とツリーの行には「よく使う項目に登録」(`addToFavoriteLocations`、2026-09-14、ユーザー要望)。選んだものが全部フォルダで、
まだ登録していないものがあるときだけ押せる(全部登録済みなら淡色。シークレットウインドウでも淡色。読み取り専用モードでは押せる)。
**登録するのはパスだけで、アクセス権は足さない**(一覧に見えている時点で読めている。読めなくなれば行は残って「アクセスを許可…」に落ちる)。
登録済みかは `FavoriteLocationStore.items.folder(at:)`(`add` と同じ規則でパスをそろえる)。
その隣に「スマートライブラリの対象に追加」(`addToSmartLibrary`、2026-09-23、ユーザー要望)。フォルダだけで、まだ対象フォルダでない
ものがあるときだけ押せる(`SmartLibraryStore.containsFolder`。シークレットウインドウでは淡色、読み取り専用モードでは押せる)。
環境設定「スマートライブラリを有効にする」が OFF なら項目ごと出さず(`groups(for:includesSmartLibrary:)`)、入り口でも断る。
**1 冊の本になるフォルダ(画像フォルダ・章のフォルダ)は足さない** ―― 一覧はフォルダの中を読まないので、押したときに `FileSystem` の上で
`ShelfFolderResolver.isSingleBookFolder` に訊き、本だったものは除く。足したことも、足さなかった理由(本・シークレットフォルダなど、理由ごとに 1 行)も、
ペインの下の知らせで伝える(`SmartLibraryTargetAdding.Result.message`。2026-12-27 までは全部が本のときだけダイアログを出し、一部だけなら黙っていた)。
読む権限はスマートライブラリの「フォルダを追加…」と同じく `FolderAccessStore.add` に一本化する。

### ⌥ で入れ替わる項目(2026-09-21、ユーザー要望。Finder と同じ)

右クリックメニューを開いたまま ⌥ を押している間、「コピー」が「パス名をコピー」に、「このアプリケーションで開く ▸」が
「常にこのアプリケーションで開く ▸」に、「ゴミ箱に入れる」が「すぐに削除…」(2026-09-23)に入れ替わる
(`FileBrowserMenuCommand.optionAlternate`)。

- 組み方は AppKit の「代わりの項目」: 元の項目の**すぐ後ろ**に `isAlternate = true`・`keyEquivalentModifierMask = [.option]` の項目を
  `FileBrowserMenuBuilder` が足す(キーはどちらも無し)。押す・離すでその場で入れ替わり、**見えている項目の数は変わらない**。
  `groups(for:)` には載せない。3 つの一覧(リスト・アイコン・ツリー)は同じ組み手なので同じに効く。コレクションの中の右クリックは
  SwiftUI の `.contextMenu` で、代わりの項目を作れないので付けていない。
- **パス名をコピー**(`FileBrowserActions.copyPathnames`): パスを文字列で載せる(複数なら 1 行に 1 つ、フォルダの末尾の `/` は無し)。
  ファイルに触らないので読み取り専用でもボリュームでも使える。ファイルの参照は載せないのでペーストは淡色になり、カットの覚えも捨てる。
  一覧のキーは Finder と同じ ⌥⌘C(`FileBrowserEditCommand.copyPathname`)。メニューバーには置いていない。
- **すぐに削除…**(`FileBrowserOperations.deleteImmediately`): ゴミ箱があっても使わずに完全に削除する。取り消せないので
  **必ず確認する**(Finder と同じ文面「この項目はすぐに削除されます。この操作は取り消せません。」、既定のボタンは無く、Esc が「キャンセル」。
  `confirmImmediateDeletion(of:reason: .requested)`)。その先はゴミ箱の無い場所での ⌘⌫ と同じ道(中にロックされた項目があれば
  確認・`DeleteFilesImmediatelyCommand`・取り消しには積まない)。淡色の条件は「ゴミ箱に入れる」と同じ `canChange`(読み取り専用・
  ビューアで開いている本は断る)。一覧のキーは Finder と同じ ⌥⌘⌫(`FileBrowserEditCommand.deleteImmediately`)。メニューバーの
  ファイルメニューでも、Finder と同じく ⌥ を押している間だけ「ゴミ箱に入れる」と入れ替わる ―― SwiftUI の `.modifierKeyAlternate(.option)`
  (macOS 15+)が AppKit の代わりの項目を作る。2026-09-27 までは「SwiftUI の `Commands` では代わりの項目を作れない」として、すぐ下に
  常に見せていた(監査 16。移動メニューの「ライブラリ」は既にこれで作れていた)。ホームの外ではどちらもキーが無く、SwiftUI は代わりの項目の
  キーを `"\0"`(元の項目は `""`)にするが、AppKit はこれも 1 行に畳む(AppKit 単体でメニューを開いて実測)。
  `HomeMenuTests.deleteImmediatelyIsTheOptionAlternateOfMoveToTrash` が組まれたメニューバーを読んで確かめる。
- **常にこのアプリケーションで開く**(`FileBrowserActions.alwaysOpen`): Finder と同じく**そのファイルだけ**の既定のアプリにして、
  そのアプリで開く。`NSWorkspace.setDefaultApplication(at:toOpenFileAt:)` がファイルに拡張属性 `com.apple.LaunchServices.OpenWith` を
  書く ―― **サンドボックスの中から通る**(テストホストで実測 2026-09-21: 書いた後 `urlForApplication(toOpen:)` がそのアプリを返し、
  拡張属性が付いた)。ファイルを変えるので**読み取り専用モードでは淡色**(`canAlwaysOpenWith`)。書けなかった項目は開かずに知らせる。
  候補は種類で引くまま(`OpenWithApplications`)なので、設定した結果は「(既定)」の印には出ない(→「既知の制限」)。
  ファイルの「開く」(本と画像以外)は `NSWorkspace.open` なので、設定したアプリで開く。
- 実機で確かめたこと(2026-09-21、ユーザー確認): メニューを開いたまま ⌥ を押す・離すと、2 つの項目がその場で入れ替わる。
- 「すぐに削除…」の実機確認(2026-09-23、Debug・使い捨てボリューム): ⌥ で 3 つとも入れ替わる。確認の文面・既定のボタン
  (キャンセル)、ファイルメニューの項目(⌥⌘⌫)、リスト・アイコン表示の ⌥⌘⌫、ゴミ箱を経ずに消えること(ボリュームに `.Trashes` が
  できない)、進捗の題「「名前」を削除しています…」、読み取り専用で右クリック・メニューバーとも淡色・キーも効かないこと。
  **見つけて直したもの**(同じ日に修正し、実機で確かめ直した):
  - 確認が **Esc で閉じなかった**(Finder の同じ確認は Esc で閉じる。実測)。「キャンセル」を既定にするためにそのボタンの
    `keyEquivalent` を `"\r"` にしたので、NSAlert が「Cancel」の題のボタンに付ける Esc が消えていた。見えない大きさ 0 の
    ボタンに Esc を持たせ、既定のボタンを押させる(`NSAlert.makeEscapePress`。ロックされた項目の確認の「中止」も同じ)。
    付属ビュー(`accessoryView`)に置くと本文とボタンの間に約 28pt の余白が空いたので、組み上げた後のウインドウに足す。
    AX に名前の無いボタンとして出ないよう、ボタンとセルの両方の `accessibilityElement` を切る。(この確認は 2026-10-24 に Finder と同じ形のダイアログ ―― 既定のボタンが
    無く Esc がキャンセル ―― へ替え、この仕掛けは外した。→ [09](09-ui-and-windows.md)「ダイアログとシートの作法」)
  - 確認を出している間もメニューバーの「すぐに削除…」は押せ、2 回目の操作が列に並ぶ。1 回目で消した後に、もう無い項目の確認が
    出て、「削除」を押すと「項目が見つかりませんでした」になっていた(メニューから 2 回再現)。列の順番が来た時点で在る項目だけを
    相手にし、1 つも無ければ黙って終える(`remove`。「ゴミ箱に入れる」も同じ道)。
  - 進捗の題の日本語訳だけが “” を使っていた(ほかの 208 件は「」)。「」に揃えた。
- **ボリュームそのもの・ボリュームがマウントされているフォルダは消さない**(2026-09-23 の 3 回目の監査の高 1)。「コンピュータ」の行でなく
  `/Volumes` をフォルダとして開いたときのボリュームの行は `isVolume` が false で、「すぐに削除…」がそのまま `removeItem` へ渡していた。
  `removeItem` はマウントの境界を越えて降りるので、**ボリュームの中身を全部消してから** rmdir だけが EBUSY で失敗し、「削除できませんでした」と
  報告する(使い捨てのディスクイメージで実測)。ゴミ箱の無い共有のマウントポイントを「ゴミ箱に入れる」も同じ道だった(以前から)。
  3 か所で断る: 淡色(`FileBrowserActions.canChange` ―― マウント表とパスの文字列だけ。カット・名前の変更も淡色になる)、入口
  (`remove` が確認の前に「ボリューム…なので削除できません」)、消すエンジン(`FileItems.deletePermanently` ―― 親だけ
  シンボリックリンクを解いてマウント表と比べる。`containsMountPoint`)。移動は以前から事前検査で断っている。
- **消しきれないものは 1 つも消さずに断る**(2026-10-04 の監査 FBA-11、実測)。`removeItem` は子から消し進めるので、親に書けない項目
  (`chmod 555` の親の中のフォルダ。`/` や `/Users` を許可して右ペインに出したホームフォルダも同じ)の「すぐに削除…」は、**中身を全部消して
  から**最後に親から外すところで「アクセス権がないため削除できませんでした」になり、フォルダだけが空で残った。直し方はボリュームと同じ 3 か所:
  淡色(`canChange` ―― 表示中のフォルダを読んだときに一緒に求める `FileBrowserState.isCurrentFolderWritable` と、パスの文字列だけの
  `FileItems.isProtectedLocation`)、入口(`remove` が完全削除の確認の前に `refuses` で断る)、消すエンジン(`deletePermanently` が
  消す前に親への `access(W_OK)`、ロックを外した後で中のフォルダの読み・書き・実行を確かめる ―― `firstUnremovableFolder`。積むのはフォルダだけで、
  ファイルは `readdir` の `d_type` で見分けて積まない ―― 2026-10-05 の監査 A1-4、以前は 100 万項目の平らなフォルダで全部のパスを抱えた)。
  **ゴミ箱へ送るほうは親への許可を見ない**: 送るのは改名なので、許可が無ければ何も動かずに失敗するだけ(中身が消えることは無い)。表示中の
  フォルダの項目なら同じ淡色で押せない。
- **macOS が要るフォルダ**(ホームとその標準のフォルダ ―― アプリケーション・デスクトップ・書類・ダウンロード・ライブラリ・ムービー・ミュージック・
  ピクチャ・パブリック ―― と `/Users` `/Applications` `/Library` `/System`。`FileItems.isProtectedLocation`)は、カット・ゴミ箱・すぐに削除・
  名前の変更が淡色で、移動・名前の変更・一括リネーム・ゴミ箱・削除の入口で断る(ゴミ箱と完全削除のエンジンも断る)。ツリーでは根の行(ホーム)を
  もともと淡色にしていたが、右ペインのふつうの行として出たときは効いていた(2026-10-04 の監査 FBA-11。Finder もこれらをゴミ箱へ入れない)。
  **衝突の「置き換える」の相手になったときもエンジンが断り**(下の「動かしてよいか」。以前は素通しで、`movies` という名前のフォルダをホームへ写して置き換えると
  `~/Movies` が退避のうえゴミ箱へ送られた)、**自動リネームも名前を変えない**(走査が候補にしない。2026-10-04 のレビュー R3-2)。判定は
  **大文字小文字を畳んで**比べる(`PlaceKey.Candidate`。2026-12-13 までは `FileOperationService.comparisonKey`)―― 「置き換える」の宛先は運ぶ元の綴りのまま届き、「フォルダへ移動」で打ち込んだ綴りで開いた一覧も
  その綴りで並ぶので、綴りどおりに比べると大文字小文字を区別しないボリュームの同じ項目を見逃す。
- **確認の後にも「ビューアで開いている本」を確かめ直す**(2026-09-23 の 3 回目の監査の中 7)。確認のシートはそのウインドウだけを塞ぐので、
  出している間に別のウインドウでその本を開けた。以前は列の順番が来たときにしか見ておらず、「すぐに削除…」では開いている本を完全に
  消していた。`asking(changing:)` が答えの後に見て断る(ゴミ箱・移動のロックと取り消せない移動の確認・名前の変更・一括リネームも同じ)。
- **動かしてよいかの判定は `FileItems.changeRefusal(for:_:…)` 1 つ**(2026-12-26)。断るのは、macOS が要るフォルダ・ボリュームと、中にボリュームが
  マウントされているフォルダ・ビューアで開いている本・(完全に削除するとき)親に書けない項目(ボリュームは、名前の変更では見ない)。変え方は `ItemChange`(移す・名前を変える・ゴミ箱・
  削除・置き換え・書き出しの上書き)で渡す。エンジンが**変える直前に**毎回見て、画面の入口(`FileBrowserOperations.refuses`)も
  確認を出す前に同じものを見る。それまでは操作ごとに別の関数(`removalRefusal`・`replaceRefusal`・`TransferOptions` の一覧・画面側の 2 つ)で、
  取り消し・やり直し・自動リネーム・ゴミ箱から戻す操作のどれかが抜けていた。開いている本の一覧は環境 `FileOperationEnvironment.openBookPaths` 1 つ。
  書き出し・保存の上書きだけは開いている本でも通す(同じ本を同じ場所へ書き出し直す使い方がある)。

### 淡色の条件は「押して何かが起きるか」(2026-09-19 の総点検)

淡色の判定は、押したときに呼ぶ操作の場合分け・断る条件と**同じもの**を読む。右クリック・メニューバー(`FileBrowserMenuSelection`)・
一覧のキー(`canPerform`)の 3 つの入り口で同じ判定を使う。総点検で直した食い違い:

- 「開く」 = `FileBrowserActions.canOpen`(`open(_:)` と同じ場合分け)。1 件なら何でも(フォルダ・リンクは中へ、本と画像は qooViewer、
  それ以外は既定のアプリ ―― 段階 4a の「ファイルは本と画像だけ」は、Return では開けたのでユーザー判断でやめた)。複数ならフォルダ・リンクを
  含まないときだけ(以前はフォルダ 2 つで押せて何も起きなかった)。Return・ダブルクリックでも何も起きない組み合わせなら鳴らす。
- 名前の変更・カット・ゴミ箱 = `canChange`。**ビューアで開いている本(とそれを含むフォルダ)は淡色**(ボリューム・macOS が要るフォルダ・
  中身を変えられない表示中のフォルダの項目も ―― 上の「すぐに削除…」の項)、名前の編集も始めない
  (`FileBrowserOperations.refuses` が断るので、以前は名前を打ち終えてから断られた)。圧縮・展開・コピーは元を変えないので押せる。
  メニューバーの値の覚え書きは開いている本のパスも鍵に入れるが、ほかのウインドウで本を開いてもこのウインドウの本体が評価されるまで古いことがある。
  **古い有効表示のまま押されたら、入口と同じ判定(`canChange` / `canCompress` / `canExtract` / `canMakeAlias`)で確かめ直して鳴らす**
  (`FileBrowserFileMenuItems.perform`。ツリーの ⌘⌫ と同じ。2026-10-04 の監査 FBA-5 ―― それまでこの行は「押せば断ってダイアログで知らせる」と
  書いていたが、実際は入口の guard で黙って抜けていた)。覚え書きの鍵には、コレクション機能・シークレットフォルダの一覧・リンクの先
  (`FileBrowserState.linkTargetsRevision`)・表示中のフォルダに書けるかも入れる(監査 X-2。Finder エイリアスを選ぶと、先が解ける前に作った
  覚え書きが残ってメニューバーの「展開」が淡色のままだった)。ドラッグでの移動と取り消し・やり直しは、落とした・押した時点で断る。
- ペースト・新規フォルダ・ここに項目を移動 = `canWriteInto`。**表示中のフォルダが読めていない(`loadError`)間は淡色**。
- メニューバーの「ここに項目を移動」(⌥⌘V)は、ペーストボードの写し `FileBrowserState.pasteboardHasFiles` で淡色を決める。変化は購読できないので、
  アプリ・ウインドウが前に来たときと、このアプリがファイルを書いたときに `changeCount` で確かめ直す。写しが古くて押せたときは鳴らす。
- 「自動リネーム」のサブメニューの親は、フォルダ 1 つ・保存できるウインドウなら開ける(`canShowAutoRenameMenu`)。よく使う項目の外・ネットワーク上の
  フォルダでは「入れる」側(未チェックの規則・このフォルダの規則を作成)だけ淡色にし、チェックを外す・設定を開くは残す。
- 「移動」メニューの ⌘↑・⇧⌘↑ は、テキストの欄を編集中なら欄へ返す(`HomeMenuKeyRouting.shouldPerformNavigation`。欄の中では「先頭へ」)。
- 編集メニューの「取り消す」「やり直す」は、テキストの欄を編集中なら淡色にしない(`TextEditingMenuState`。以前は読み取り専用モード・本の表示中・
  補助ウインドウで欄の ⌘Z が効かなかった)。

## 既存機能との接続(段階 8、2026-09-14)

### 右クリックの 5 項目(`FileBrowserLibraryActions.swift`)

| 項目 | 押せる条件 | 選んだとき |
|---|---|---|
| コレクションを作成 | 書庫・PDF・EPUB のファイルかフォルダだけ(画像ファイル・ボリュームが混ざると淡色)。シークレットウインドウでは淡色 | コレクションの画面の左ペインの一覧へのドロップ(2026-12-05 まではホームの編集モードでのドロップ)と同じ振り分け(`CollectionDropClassifier` → `WelcomeDropHandling.queueCreations`): ばらの本はまとめて 1 つ、棚はフォルダ名で 1 つずつ、名前を訊くシートを積む。**コレクショングループが複数あるときはサブメニューで作る先のグループを選ぶ**(2026-09-21、ユーザー要望 ―― ファイルブラウザの間は本棚のグループの選択が見えず、選び直せなかった。`PendingCollectionCreation.libraryID` に載せ、シートがそのグループで重複の確認と作成をする。名前を訊いている間に消されていれば選んでいるグループへ)。グループが 1 つならサブメニューにせず、そのグループへ(「コレクションに登録」と同じ省き方)。名前は左ペインのグループのボタンと同じ `displayName`(既定のグループは表示言語の訳 ―― 「コレクションに登録」も 2026-09-21 までは生の `name` を出していた)。メニューバーの「ホーム」▸「コレクションを作成」も同じ形。シートは `WelcomeView` が持つのでファイルブラウザのまま出る。`fromDrop` なので「本を追加」パネルは出ない |
| コレクションに登録 ▸ | 同上 | サブメニューにコレクショングループ(1 つなら省く)→ コレクション(本棚の並び順)。棚は中の本へ展開して足す(`booksToAdd`)。同じ本は `CollectionStore.add` が弾く。**フォルダと同期しているコレクション**(2026-12-05。docs/14「自動登録フォルダ」の「同期」)へは足さずに、理由を知らせる(`CollectionBookAdding.Result.refusedAsSynced` → `CollectionStore.syncedAddRefusal`)。足し終えたら右ペインの下に知らせ(文の長さに応じた時間 ―― `ToastDuration`。`FileBrowserState.showToast` → `OverlayToast`。1 冊なら名前・複数なら冊数・入っていた本があればその旨。本棚ではないので画面に変化が無いため、2026-09-14 ユーザー要望) |
| このアプリケーションで開く ▸ | ボリューム以外 | `OpenWithApplications`: `urlsForApplications(toOpen:)`(**種類 `UTType` で引く**。ファイルに触らない)の候補を bundle id で畳み、既定のアプリを先頭(「(既定)」)、残りは名前順、qooViewer 自身は除く。末尾に「その他…」(`/Applications` の `NSOpenPanel`)。失敗は `showProblem` で報告。手元のアプリの名前(Finder に見えている名前)・bundle id・アイコンはアプリの中を読むので**メインの外**(FileSystem の上)で読んで覚え、読み終えるまではファイル名から作った名前(bundle id 無し。自分自身はファイル名で除く)と種類の絵を出す(2026-12-17 アイコン、2026-12-18 名前。依頼者の判断)。そのため種類ごとに初めて開いたときだけ、日本語の名前が英語のファイル名で出たり同じアプリの複製が並んだりする |
| メタデータの編集… | 1 件・上と同じ種類。シークレットウインドウでは淡色 | その項目を選んでホームのインスペクタ(右ペイン)を出し、題の欄へ焦点を入れる(2026-09-30。それまでは `BookMetadataSheet(fileBrowserEntry:)` のシート。docs/14「インスペクタ」)。画像フォルダかは押したときに調べ、棚のフォルダなら「本ではありません」。DB の行はパスで引く。表紙の面はシートと同じ: コレクションに入っている本はその行とライブラリで、入っていない本は**切らずに**出し、絵はアイコン表示と同じ提供役から引く |
| 本の書き出し ▸ EPUB/PDF/CBZ | 1 件・上と同じ種類。書き出しのシートを出している間は淡色 | ビューアの右クリックと同じ `OpenBookExportSheet`。保存先の決め方も同じ(環境設定で固定なら尋ねない)。**本は読まずに渡す**(`MangaBook` の `pages` は空。書き出しは `BookLoader.load` で読み直すので、先に読むと大きな書庫を 2 回読む)。画面の状態(読み方向・見開き)は無いので `displayState: nil` = 書き出しウインドウと同じく DB > 既定値。「書き出したあとの動作」「保存データ・履歴の削除」はしない(読んでいる本の続きを決める設定なので)。シークレットウインドウではカバーを選ばせない |

- **フォルダは淡色にせず、選んだときに調べる**(一覧の読み込みで子フォルダの中を見ない方針。右クリックの「開く」と同じ)。
  メタデータ・書き出しは `ShelfFolderResolver` が画像フォルダ(`.book`)と答えたときだけ進み、そうでなければ「「…」は本ではありません。」を出す。
  コレクションも、本が 1 冊も無ければ同じ報告。
- 中身が場面で変わるサブメニュー(このアプリケーションで開く・コレクションに登録・本の書き出し)は `MenuNode` の木にして、
  AppKit(`FileBrowserMenuBuilder`)と SwiftUI(`MenuNodeItems`)が同じものを描く。閉包は `FileBrowserActions` を weak で持つ。
  AppKit の項目は閉包を `MenuNodeBox`(`Views/MenuNode.swift`。target。項目の `representedObject` で生かす)に入れる。**その action を `perform(_:)` と名付けない** ――
  NSObject の `performSelector:` と名前がぶつかって `#selector` がそちらを指し、押しても何も起きなかった(実機で発見。テストはメニューを通らず通っていた。
  いまは `FileBrowserIntegrationTests` がメニューを組んで action が NSObject のメソッドでないことを確かめる)。
- **`MenuNode.item` の画像(このアプリケーションで開くのアプリアイコン)は表示を指定してある**(2026-09-18)。macOS 27 SDK で
  リンクすると、AppKit・SwiftUI どちらのメニューでも項目の画像は既定で隠れ、普通の画像(アプリアイコン)まで消えていた(実機で確認)。
  Finder は 27 でもアイコンを出すので、AppKit は `MenuNode.swift` の `NSMenu.add`(`preferredImageVisibility = .visible`。
  26 SDK には無い API なので `#if compiler(>=6.4)` で包む)、SwiftUI は `.labelStyle(.titleAndIcon)` で揃えた。SF Symbols の項目は OS の既定に任せる。
- **「情報を見る」(2026-09-18、ユーザー要望)** は「Finder で表示」の下。ファイル・フォルダ・ツリーの行で、1 件以上選んでいれば押せる
  (読み取り専用モード・シークレットウインドウでも押せる)。情報ウインドウは Finder の一部で公開 API が無いので、Finder が公開している
  サービス **`Finder/Show Info`** に URL を載せたペーストボードを渡す(`FileBrowserActions.showInfo` → `FinderReveal.showInfo`、`NSPerformService`。スマートライブラリの右クリックも同じ)。Apple Events では
  ないので Finder を操作する許可のダイアログもエンタイトルメントの例外も要らず、**サンドボックスの中から、読む権限の無いファイルでも開く**
  (ファイルを読むのは Finder。同じエンタイトルメントの検証アプリと実物の Debug ビルドで実測)。複数選べば Finder の ⌘I と同じく 1 件ずつ開く。
- 「「…」は本ではありません。」の説明は、コレクションの操作だけ「本が並んだフォルダを選ぶと、その中の本が入ります。」を添える(メタデータ・書き出しに出すと、棚のフォルダでも編集できるように読める)。
- **アイコン表示の `.contextMenu` はセルの本体評価のたびに組み立てられる**ので、アプリの候補は種類の決まる単位(拡張子とフォルダ/パッケージ/ファイルの別)
  ごとに覚え(qooViewer が前面に戻ったら捨てる)、コレクションの一覧は `CollectionStore.revision` と並び順が変わるまで覚える。
- **アプリの候補はファイルの URL ではなく種類で引く**(2026-09-14 の監査): これはメインアクターの上で走り、URL を渡すと LaunchServices が項目を調べに行くので、
  応答しない共有の上ではメインが待たされえた。種類は名前だけで決める(中へ入れるフォルダは `.folder`、パッケージとファイルは拡張子の種類、拡張子の無い
  ファイルは `.data`)。失うのは、1 つのファイルだけに付けた既定のアプリが「(既定)」に出ないことと、拡張子の無いファイルを中身で見分けないこと。
- 非同期の操作(作成・登録・メタデータ)は Task を返す(テストの待ち合わせ口)。

### 「ファイルブラウザで表示」(`FileBrowserReveal.swift`)

既存の「Finder で表示」の隣 9 箇所に置いた: ファイルメニュー、ビューアの右クリック、サイドパネル(フォルダブラウザの行・本の中身ブラウザの行・
履歴・コレクションのツリー)、ページのサムネイル(`PageContextMenuItems` = サイドパネルのページモード・本の中身・ページ一覧)、
本棚のコレクションの中。実体は `AppState.revealInFileBrowser(_:isDirectory:)`。

- **何を見せるか**は `FinderReveal` と同じ: フォルダはその中、ファイルは入っているフォルダでその項目を選ぶ(`FileBrowserState.show`)。
  フォルダかどうかは、分かっていれば渡してもらい(履歴のスコープの付かない URL・一覧を読み済みの行)、分からなければ `FileSystem` で調べる。
  見つからなければ警告音だけ(「Finder で表示」と同じ)。本(履歴・開いている本・コレクション・スマートライブラリ)は先に今の場所を探し、
  見つからなければ理由を知らせる(`BookOpening.locate`・`RecentFilesStore.resolveForOpening`。2026-12-27)。
- **どこに出すか**(決定事項 Q6): 本を開いていないウインドウ(本棚のコレクションの中)は、そのウインドウをファイルブラウザに切り替える
  (出しかけのシートは畳む ―― `endEditing`)。本を開いているウインドウは、環境設定「ファイルブラウザ」の「本を表示しているとき」
  (`fileBrowserRevealDestination`: 新規タブ(既定)/ 新規ノーマルウインドウ / 新規シークレットウインドウ)へ `BookWindowOpener.openFolder` で開く。
- ビューの右クリックからは環境値 `\.revealInFileBrowser`(`RevealInFileBrowserAction`、ContentView が入れる)で呼ぶ。**AppState を weak で持つ** ――
  メニュー項目の閉包は AppKit 側に渡ってウインドウより長生きしうる(ViewerActionRelay の件)。ビューアの右クリックは従来どおり relay 経由。
  `OpenWindowAction` は呼ぶたびに引数で渡し、AppState には持たせない(SwiftUI の中身を抱えうる値を `@StateObject` が持つと循環になりうる)。
- 読めるのは `FolderAccessStore` に許可のあるフォルダだけ。本を 1 冊開いた許可では隣は読めないので、許可が無ければファイルブラウザ側に「アクセスを許可…」が出る。
- サイドパネルのフォルダブラウザの見出しのボタン(「Finder で表示」のアイコン)には足していない(細い見出しにアイコンを増やさない。右クリックにはある)。

## ウインドウ・タブのタイトル(2026-09-14、ユーザー要望)

本を開いていないウインドウは一律「qooViewer」だったので、「ファイルブラウザで表示」で新規タブを重ねるとどれがどれか分からなかった。
いま画面の上の段に出ている名前をタイトルにする(`Models/WindowTitle.swift`、`ContentView.windowTitle`):

| 表示 | タイトル |
|---|---|
| 本 | 本の名前(従来どおり) |
| ファイルブラウザ | いまのフォルダの名前。コンピュータなら「コンピュータ」、起動ディスクの `/` はボリューム名(上の段の名前と同じ関数 `WindowTitle.folderName`) |
| 本棚(コレクションの一覧) | コレクショングループの名前(既定のグループは表示言語の名前 ―― 左ペインのボタン・ホームメニューと同じ `LibraryRow.displayName(language:)`。2026-10-04 の監査 M-5 まで DB の文字列のままだった) |
| コレクションの中 | コレクションの名前(別のウインドウで消されていればコレクショングループの名前)。2026-12-05 からコレクションの中の操作列には名前を出さないので、名前が読めるのはここと左ペインの選択 |

シークレットウインドウの「(シークレット)」は従来どおり頭に付く。名前はパスの綴りのまま(ファイルシステムに問い合わせない)。

## 書く操作(段階4)

- **窓口は `FileBrowserOperations` 1 つ**(`FileBrowserState.operations`、ウインドウごと)。リスト・アイコン・ツリー・編集メニューが
  ここを呼び、中で `FileCommandStack` にコマンドを積む。**操作は 1 本ずつ直列**(次は前が終わるのを待つ)。
- 確認・衝突・問題の報告は `FileBrowserOperationPresenting` へ渡す(本番は `FileBrowserSheetPresenter`。テストは偽物)。
  出し方は Finder に揃えてある(2026-10-24。下の「操作の問い合わせ」)。**問題は進捗の帯を片付けてから見せる。**
- コピー/カット: ペーストボードへ `NSURL` を書く。カットは**アプリで 1 つの** `FileCutClipboard`(標準化したパス + 書いた直後の
  `changeCount`)に覚え、各ウインドウの `FileBrowserState.cutPaths` はその写しで淡く描く(2026-09-19。以前はウインドウごとで、A でカットして
  B でペーストするとコピーになり、A は淡色のまま残った)。ペーストボードがほかで書き換えられたら、アクティブ化・ペーストの前と、
  ペーストボードの写しを確かめ直すとき(ウインドウがキーになった・`refreshPasteboardState`。2026-10-04 の監査 FBA-8 ―― アプリの中で
  文字をコピーしても淡色が残った)に記憶ごと下ろす。
  カットした項目の**一部でも**アプリの中で動かした・消したら(`FileSystemChange`)、記憶ごと下ろす(`FileCutClipboard.forget`。2026-10-04 の監査 FBA-4 ――
  以前は外れた項目だけを除いて残りを淡色のままにしたが、ペーストボードには古いパスが残るので ⌘V はコピーと判定され、古いパスで全体が断られた)。
  ペーストは**ペーストボードの集合がカットの集合とそのまま一致したときだけ移動**、⌥⌘V は常に移動。同じフォルダへのコピーは尋ねずに `name 2` の複製。
  カットの記憶を下ろすのは**移動を実際に始めるとき**(確認をすべて通った後。`FileCutClipboard.clear(ifHolding:)` ―― 待つ間に別の項目をカットし直して
  いたら、その記憶は残す)。2026-09-21 まではペーストの入口で下ろしていたので、確認で止めた・確認の最中に読み取り専用やファイルブラウザ OFF へ
  切り替えて捨てられた・開いている本で断られた、どの場合も覚えだけが消え、もう一度 ⌘V するとコピーになった(同日の監査の L2)。
- **Finder など他のアプリでコピーした項目**(2026-09-14、許可を 1 つも持たない Debug で実測): 許可の無い場所の項目でも ⌘V・⌥⌘V で貼れる。
  ペーストボードから読んだ URL には**その項目自身**(フォルダなら中身ごと)への読み書きの許可が付き、親フォルダには付かない。
  拡張を添えずに `public.file-url` のバイト列だけを置いた URL でも同じだったので、付けているのはペーストボードの側。
  そのため**外から来た項目の ⌥⌘V は取り消せない**(元のフォルダへ書けず「「…」に書き込むアクセス権がありません」と報告され、項目は宛先に残る)。
  ペーストを外部由来の URL で無効にする案(計画 §4)は要らなくなった。
- **取り消せない移動は先に尋ねる**(2026-09-14、ユーザー決定): 移動(⌥⌘V・カットのペースト・D&D)の前に、各項目の元のフォルダへ
  `access(W_OK)` で書けるかを見る(サンドボックスの判定も返し、実測で許可の有無と一致した。`FileBrowserOperations.canPutBack`)。
  書けない項目があれば「〜の移動は取り消せません」と「コピー / 中止 / 移動」で尋ねる(既定のボタンは無い)。「移動」は取り消しに積まない
  (`MoveFilesCommand(isUndoable: false)`。混ざった 1 回の操作ごと積まない ―― ⌘Z は前の操作を戻す)、「コピー」は**戻せない項目だけ**をコピーに
  変え、戻せる項目は移動のまま 1 回で取り消せる。読み取り専用のボリュームと、**POSIX の権限で書けない元のフォルダは尋ねない**
  (どちらも移動そのものが断られる。`posixModeAllowsWrite` がモードビットで見て、POSIX では書けるのに `access` が断る = サンドボックスのときだけ尋ねる)。
  中止した混ざった操作の巻き戻しは、積まない移動を戻そうとせず、宛先に残ったことを問題として見せる(`CompositeRollbackError`)。
- **取り消しは、実行したときの実体にだけ触る**(2026-09-14): 受領書はパスで持つので、操作のあとで同じパスへ別の項目が来ると(積まない移動・
  Finder での置き換え)、⌘Z がそれを自分のものと取り違えてゴミ箱へ送りえた。移動・コピー・名前の変更・新規フォルダは、置いた直後の
  `FileIdentity`(デバイス番号 + inode + 作成日時)を受領書に持ち、取り消しの直前に一致を確かめる。違えば触らず「置き換わっていた」と伝える。
  移動の取り消しは元のフォルダごとにまとめて運ぶので、**エンジンが運ぶ直前にも 1 件ずつ確かめる**(`TransferOptions.expectedIdentities` →
  `itemReplacedSinceOperation`。4 回目の監査 ―― 始める前の 1 回だけでは、長い取り消しの間に置き換わった項目を運んだ)。
- **取り消せなかった操作の行き先**: 何も戻らず、原因を取り除けば戻せるもの(権限・元の名前が埋まっている・ゴミ箱の中に残っている)は
  `FileUndoResult.impossible(canRetry: true)` で**履歴に残し**、「もう一度取り消せます」と書き添える。相手が無い・別の項目に変わったなど
  試し直しても戻らないものは外す(残すと、その下の古い操作まで ⌘Z が届かない)。まとめた操作は、どの子も戻らずどれも試し直せるときだけ残す。
  最後の項目の衝突で「中止」を選んだときも中止として返す(以前は「スキップ」と同じになり、まとめた操作が済んだ子を巻き戻さなかった)。
  既定を「移動」にしたのは、利用者が移動を選んだうえ、何も失わない(Finder でなら戻せる)から。
- **取り消し・やり直しの流れ**(2 回目の監査 10〜14、2026-09-14):
  - まとめた操作(`CompositeFileCommand`)は、中止以外の失敗で子が投げたとき、**済んだ子に効果があれば投げずに `.partial` で返す**
    (投げた子・手を付けなかった子を失敗の列に並べる)。以前は投げたので積まれず、済んだ移動を ⌘Z で戻せず報告にも出なかった。
    取り消すのは実行して効果のあった子だけ(`executed`)。最初の子が投げたなら今までどおり投げる。
  - ⌘Z / ⇧⌘Z は**押した時点の一番上**(`FileCommandStack.nextUndo` / `nextRedo`)を控え、列の順番が来たときに一番上がそれでなければ
    何もしない(`undo(in:expecting:)`)。以前は走っている操作の後ろに並んだ ⌘Z が、その操作が終わった直後にその操作を戻した。
  - 取り消し・やり直しも `run` と同じ帯(「〜を取り消しています…」)と中止ボタンを出す。`FileCommand.undo(in:)` / `redo(in:)` が
    `FileCommandContext`(進捗・中止の旗・やり直しの衝突を尋ねる口)を受け取る。移動の取り消しは受領書の境目で中止を見て、何も戻って
    いなければ試し直せる扱いで履歴に残す。**やり直しは実行時の中止の旗を使い回さない**(以前は中止した操作のやり直しが立ったままの旗で
    何もせずに終わった。圧縮・展開・一括リネームも同じ)。中止で何も変わらなかったときは失敗を見せない。
  - **中止で止めても、止める前に起きた本当の失敗は見せる**(`FileBrowserProblem.afterRun`。手を付けなかった項目 ―― `notProcessedReason` ――
    だけを外す。やり直しの中止と同じ絞り込み)。2026-10-04 の監査 FBA-6: 以前は操作の中止で失敗を全部捨て、一括リネームの途中の失敗・
    展開で捨てた危険なエントリも報告しなかった。
  - ウインドウを閉じる(`FileBrowserState.releaseResources`)と、`presenter` を nil にせず `DetachedFileBrowserOperationPresenter` に
    差し替える: 確認は断る側(中止・キャンセル)、衝突は残りを止め、問題の報告だけ元の相手へ渡す(本番のシートの相手は、出す
    ウインドウが無ければアプリのモーダルで出す)。以前は閉じた後に終わった操作の報告(「元の項目を削除できなかった」などを
    含む)が捨てられ、残りの衝突は黙ってスキップされた。
  - ゴミ箱へ送る取り消し(コピー・圧縮・展開・新規フォルダ)が `trashUnavailable` で失敗したら、試し直せる扱いにしない
    (`TransferUndo.canRetryTrashing`)。何度試しても送れないのに履歴の一番上に居座り、下の操作へ ⌘Z が届かなかった。完全削除の代わりにはしない。
    新規フォルダの取り消しは、読めないフォルダを空とみなさない。
  - 取り消しの題・新規フォルダ・「移動」メニューの中身(ファイルブラウザ用 ↔ 通常で項目の数が変わる)は、`ContentView` が
    `FileBrowserMenuSnapshot` にまとめて `AppState.updateMenu` へ渡し、**`MenuBarMenuGate` で保留してから** `MenuCheckmarkState` へ出す
    (以前は直に詰めていたので、メニューを開いている間に操作が終わる・モードが変わると、macOS 26 のメニューの再構築のクラッシュ条件に当たりえた)。
- 衝突の確認は「両方とも残す / 中止 / 置き換える」(+「すべてに適用」。フォルダ同士は「操作の問い合わせ」の表)。既定のボタンは無い。
  2026-10-24 に Finder の形へ揃えるまでは「両方を残す(既定のボタン)/ 置き換える / スキップ / 中止」で、宛先にゴミ箱が無ければ
  「置き換えると元の項目はすぐに削除されます」と書き足していた。
- **項目を置く手順**(2026-12-26、利用者の決定。`FileItems.beginPlacing` / `finishPlacing` と `PendingItem`): コピー・別ボリュームへの移動・結合・圧縮・
  展開・エイリアス・本の書き出し・画像と保存データの保存・コレクション表紙の zip は、全部ここを通る。操作ごとに書き方が分かれていたので、
  SMB で隠れる不具合(1.94 で修正)のような 1 つの問題を 4 か所で直すことになった。置き方は `Placing`(`.new` / `.numbered` / `.replacing` / `.overwriting`)。
  - **本来の名前へ直に書く。隠しの名前・仮の名前を使わない。** 途中で落ちたとき、復旧するのは利用者なので、書きかけは利用者が見つけられる名前で
    残す。1.94 までは隠しの一時名(`.qooViewer-copy-…` など)へ書いてから改名していて、SMB では隠しの印が残り、落ちると見えないままディスクを占めた。
  - **片付けるのは自分が作ったものだけ**: 作った項目を 1 つずつ実体(デバイス + inode)で控え(`PendingItem.didCreate`)、失敗・中止なら控えと同じ
    ものだけを下から消す。写している途中のフォルダへ他人が入れた項目があれば、その項目とフォルダを残す。どれも「在れば失敗する」作り方で作るので、
    既にある項目に書き込むことは無い。
  - **書きかけの印**: 作ってすぐ、作成日を「作業中」の日付にする(`ItemTimestamp.unfinished` = 1946 年の値。macOS がコピーの途中に付けるものと同じ。
    FAT32・exFAT はその日付を持てないので 1980-01-01)。書き終えると元の日時にする。落ちて残った書きかけを完成品と見分けられ、
    **結合は印のある項目を古い方とみなして書き直し**(中身が揃ったらフォルダの印も外す)、自動リネーム・コレクションの自動登録と同期・
    スマートライブラリは**印のある項目を対象にしない**。
  - **番号付きの名前**(両方残す・圧縮・展開・エイリアス)は、名前を決めてから作るまでの間に塞がれたら次の番号で書き直す。番号を付けない置き方は
    「同じ名前の項目があります」で止める。塞いだ項目には触らない。
  - **ディスクへ落としてから終える**: ファイルは 1 つずつ `fsync`(失敗と閉じるときの失敗も拾う)。zip は読み直してエントリの数を確かめる。
  - **書く前の検査も 1 つ**(`FileOperationPreflight.checkBeforePlacing(PlaceLoad)`): 書けるか・パスと名前の長さ・1 ファイルの上限・空き容量
    (余裕は 64MB と全体の 5% の小さいほう)。断る文も同じ。保存パネルで選んだファイル 1 つの許可ではフォルダに書けるかを尋ねられないので、
    `place(at:)` は「書けるか」だけを省き、実際に作って決める。
  - 同じ失敗は、どの操作でも同じ文になる(`FileItems.failure`)。
- **置き換え**(2026-12-26 に作り直した): 新しいものを隣の**見える名前「元の名前.part」**(塞がっていれば番号付き)へ書き、書き終えて確かめるまで
  **元の項目には触らない**。それから元をゴミ箱へ入れ、すぐに改名する(`FileItems.finishPlacing`。直後の ⌘Z で元の項目も戻る)。改名できなければゴミ箱から戻して失敗にし、
  戻せもしなければ両方を残して、元(ゴミ箱の中の名前)と新しいもの(`.part`)の場所を伝える(`replaceInterrupted`)。同じボリュームの移動での置き換えは
  何も書かないので `.part` を作らない。入れ替える直前に、相手が確認のときと同じ項目か・動かしてよいかをもう一度見る。
  - **元をゴミ箱へ送れなかったら、置き換えない**(`replacedItemKept`。元はそのまま、新しいものは片付ける)。2026-09-14 までは確認なしに完全削除へ
    落ち、1.94 までは置き換えたうえで元を隠し項目として残した。
  - ゴミ箱の無い場所と、書き出し・保存の上書きは `FileManager.replaceItemAt`。ボリュームへ書いたものが落ちるのを待ってから差し替える
    (`settleBeforeErasing`)。NAS・FAT32・exFAT では、macOS がこの間だけ元の項目を「元の名前.sb-…」という見える名前にする。
  - 保存パネルの許可(ファイル 1 つ分)では隣に作れない(サンドボックスが EPERM)ので、そのときだけ macOS から受け取った置き換え用フォルダ
    (`itemReplacementDirectory`)に書く。
  - 置き換えられる項目がロックされていれば(ゴミ箱の無い場所では中の項目も)、書く前に「“名前”はロックされています。置き換えてもよろしいですか?」と
    尋ね、続けるならロックを外して入れ替え、ゴミ箱の中で掛け直す。確認を経ずに(「すべてに適用」の後など)ロックに当たったら、
    触る前に「ロックされています」で断る。
  - **1.94 までの版が残した記録の復旧**(`ReplaceBackupJournal` / `ReplaceBackupRecovery`): それまでは元の項目を同じフォルダの
    `.qooViewer-replace-<UUID>/` へ退避してから書き、場所を Application Support/FileOperations/replace-backups.json に記録していた。今の版は新しい記録を
    作らず、残っている記録があれば起動時に戻して知らせる(元の場所に何かあれば上書きせず、隠し項目のまま残っていると警告し、記録も残して
    次の起動でもう一度試す)。サンドボックスでは、戻すフォルダの許可(`FolderAccessStore`)が起動時に開いている必要がある。
- **別ボリュームへの移動は、全部を写し終え、ボリュームへ落ちるのを待ってから、最後にまとめて元を消す**(`eraseSources`、2026-12-26)。待つのは
  `settleBeforeErasing` 1 か所(`FileAccess.synchronizeVolume`)で、待ちが失敗したら元を 1 つも消さない。1.94 までは 1 件ごとに、待たずに消していた。
  中止したら、写し終えた分だけ元を消し、残りは元のまま。**消し始めたあとは写しを消さない**: `FileManager.removeItem` は木の削除が途中で失敗しても
  消した分を戻さないので、2026-09-14 までの「元を消せなければ写しを片付ける」は元と写しの両方から兄弟を消した(`uappnd` の子を含むフォルダで
  6 ファイル消失を実測)。写しを残して受領書(`sourceRemains`)を返し、「コピーしましたが元の項目を削除できなかったため、両方を残しました」と報告する
  (`sourceRemainsAfterMove`)。保存データは元の側に残し、取り消しは写しをゴミ箱へ入れる(元の場所へ戻すと 2 つになる)。残った元を利用者が後で消していれば、
  普通の移動と同じく写しを元の場所へ戻す(2026-12-27)。
  元からもう一部を消してあったとき(`sourceIsIncomplete`)は、完全なのが写しだけなので、取り消しは写しに触らず理由を示す(2026-12-27)。
- **写し方**(`FileCopyEngine`、2026-12-26 に書き直した): 木をたどるのとフォルダの権限・属性は `copyfile(3)` に任せ、ファイルは知らせの中で 1 つずつ作る。
  まず `clonefile`、できなければ自分で作った口へ `fcopyfile` → `fsync` → 日時(`copyfile(3)` は作成日を写さない)。`COPYFILE_CLONE` を木に付けないのは、
  中身のある 0555 のフォルダとロックされたフォルダを含む木が必ず EACCES / EPERM で失敗するため(2026-09-14 実測。それまでは CLONE 無しで木ごと
  やり直していた)。`clonefile` は `CLONE_ACL` を付けないと ACL を写さない。
  フォルダは自分で作るので、`copyfile(3)` は拡張属性と ACL を写さない。中を写し終えた後に自分で写す(2026-12-27)。`COPYFILE_EXCL | COPYFILE_RECURSIVE` は同名の**フォルダ**があると失敗せずその中へ合流して書く(実測)ので、いちばん上のフォルダは
  自分で `mkdir` する。片付けは、写ったロック・追記のみの印・削除を拒む ACL・持ち主の権限の無いフォルダを外してから行う(外さないと途中までしか消せない)。
  自分が作ったものかは番号(inode)で見分ける。FAT・exFAT では最初に中身を書いた時に番号が変わるので、書きかけの印でも見分け、書き上げた時に
  番号を取り直す(2026-12-27 実測。番号だけで見ていて、中止した書きかけが残った)。書き上げて日時を戻すとき、属性の書き込みを拒む ACL が写っていたら、その間だけ
  外す(外さないと印が残り、写し終えた項目が書きかけとして扱われた)。
- **SMB で分かったこと**(2026-12-26、実機の NAS): ① 点で始まる名前で作った項目は、改名しても隠しの印が残る(1.94 の不具合。今は点で始まる名前で
  書かないので、印を外す処理も無くした。利用者が隠した項目の写しは隠したまま)。② `F_NOCACHE` を付けずに書くと(`COPYFILE_NOCACHE` は macOS 26.4 からなので使わない)、閉じた後に
  付けた更新日が、遅れて届く書き込みで「今」に戻る。③ 読むだけで開いた口への `F_FULLFSYNC` は EACCES で断られる(MS-SMB2 3.3.5.11)ので、
  読み書きで開いて待ち、開けないときだけ読み取り、フォルダの順に落とす(`FileAccess.synchronizeVolume`)。 ④ 消したファイルをまだ誰かが
  開いていると、閉じられるまで名前が残る(「.smbdelete…」。NFS の silly rename と同じ。書いている途中だったファイルは元の名前のまま。Apple の smbfs の
  ソースと、別のプロセスで開いたままにした実測)。その間は親のフォルダを消せず、コピーの中止で空のフォルダが残った(2026-12-27。普段の中止で誰が開いて
  いるかは特定できていない)。いつ閉じられるかは相手次第なので、空のフォルダを消す共通の口(`FileAccess.remove` の `.emptyFolderOnly`)が、空でなければ
  0.1 秒おきに 3 回まで試し直し、だめなら諦める(中止の片付けでは空のフォルダが残る)。残る名前が 2 通りあるので、名前では見分けない。回数は実用上の
  上限で、保証ではない。`FileManager.removeItem` は ENOTEMPTY を EPERM に置き換えて返す(手元で 60/60)ので、木ごとの削除で「SMB では 5 回に 1 回 EPERM」と
  記録していたものも、同じ現象の可能性が高い。
- **SMB の名前の長さは NFC に直して数える**(2026-10-24): 宛先が `smbfs` のときだけ名前を UTF-8 255 バイトで事前検査する(`FileOperationPreflight.checkNameFits`。
  コピー・移動の走査と名前の変更で共通)。macOS の SMB クライアントは名前を NFC に直して送るので、サーバーの上限はその形に効く(実機の NAS で
  NFC 248 / NFD 263 バイトの名前は書け、NFC 256 バイトは `ENAMETOOLONG`)。元の名前が NFD(HFS+ 由来・書庫の展開物。SMB の一覧も NFD で返る)の
  ままバイト数を数えていたので、濁点付きのカナが 1 文字 6 バイトに膨らみ、Finder ではコピーできる名前を断っていた。Apple の合成と厳密な NFC が
  ずれる範囲(CJK 互換漢字など)では少なく数える側にしか倒れず、そのときは書き込みの errno が理由付きで捕まる。
- **元が運ぶ間に変わったか**(2 回目の監査 7): 大きさ・実体が同じなら先頭・中央・末尾の 64KB × 3 窓の抜き取りで決めていたので、領域を先に確保して
  書き続けるもの(ダウンロード・ディスクイメージ)の窓の外の書き込みを見逃し、移動では元を消して失っていた。**元がローカルのボリュームなら更新日時(ns)の
  違いも変化に数える**(日時を書き込み直後に差し替えるのは SMB のサーバなので、ネットワークの元だけ抜き取りに任せる)。
  別ボリュームへの移動で**元のフォルダを消すときは、写した先にもある項目だけを下から 1 つずつ消す**(`removeTransferredSource`。unlink / rmdir、
  リンクは辿らない)。**写しが無い・読めない・種類が違うものも消さない**(2026-12-26)。写し終えてから消し終えるまでに元へ作られた項目は、フォルダが空にならないので元に残り、「元の項目を削除できなかった」
  として伝わる(以前は `removeItem` が木ごと消し、どこにも残らなかった)。
  **名前は `readdir` で取り(`FileManager.contentsOfDirectory` は APFS の上でも `._*` を返さない)、フォルダは空と確かめてから rmdir する**
  (3 回目の監査。以前は `._` が消す対象に入らず、孤立した `._` だけのフォルダへ rmdir を呼んだ。exFAT の使い捨てボリュームでその rmdir が
  戻らずシステムごと固まった。再起動後に qooViewer を介さない素の操作で再現を確かめた ―― 孤立した `._` だけのフォルダへの rmdir が UN のまま戻らない)。**写した後に変わった元のファイル・リンクは消さない**(置く前の検証の後の保存・
  ダウンロードの完了を消していた。`SourceChangeCheck`)。確かめ方はボリュームで分ける: APFS・HFS+ などのローカルは**写し始める前の時刻より後に ctime が
  変わったもの**(更新日時を保つ上書きも ctime は今になる。同じ木のハードリンクの兄弟は、片方を消すと残りの ctime が変わるので残る側に倒れる)、
  **FAT・exFAT は大きさと更新日時を写しと比べる**(2 秒までのずれは許す ―― FAT32 の粒度)、ネットワークは大きさと中身の 3 か所を写しと比べる
  (2026-12-26。それまでは見ていなかった)。FAT・exFAT の ctime は更新日時そのもの
  (4 回目の監査で実測: `touch -t` で更新日時を過去・未来へ動かすと ctime も同じだけ動く。msdosfs のソースも `va_change_time = va_modify_time`)なので、
  時刻と比べると未来の日時のファイル(カメラの時計のずれ、ローカル時刻で書く FAT32)で移動が 1 件目で止まり、過去の日時を保つ上書きは見逃して新しい中身ごと消していた。
- **移動の取り消しは元のフォルダごとにまとめて 1 回で運ぶ**(`TransferUndo.undo`。2026-09-15 の実機検証)。1 件ずつ移動を呼んでいたときは、4000 件の
  別ボリュームの移動(24 秒)の取り消しに 89 秒掛かり、帯は「全 1 件の何バイト」を 1 件ごとに出し直した。エンジンは最初の失敗で止まるので、失敗した項目を外して
  残りを続けて運び、まとめた呼び出しが 1 件も動かずに投げたら**そのまとまりを半分ずつに割って**確かめる(4 回目の監査。先頭 1 件を試してから残り全体で
  呼び直していたときは、空き容量の不足のようにまとまり全体で決まる断りで、1 件ごとに残り全部の事前検査をやり直して項目数の 2 乗になった。64 件のテストで
  呼び出しに渡した件数の合計 2108 → 256)。戻す先の組は辞書で引く(多くのフォルダから集めた移動で、組の線形探索がメインで項目数 × 組の数になっていた)。元のフォルダが複数あるときは、帯には全体の件数だけを出す。途中で止めた取り消しは、残りの件数で名乗る(`MoveFilesCommand.remainingToUndo`)。
- **帯への進捗は `ProgressRelay` で最新の 1 件だけを 50ms 空けて渡す**(2026-09-15 の実機検証)。報告ごとに `Task { @MainActor }` を作っていたときは、小さなファイルが
  多い移動でメインが追いつかず、バーが件数 20% のとき 7% まで遅れた(Task どうしの順番も保証されない)。中継は最初に届けた帯の操作に結び付き
  (`ProgressRelay.activityID`)、終わった操作の遅れた報告を次の操作の帯へ入れない(4 回目の監査)。
- **3 回目の監査で直した取り消し**: 移動の取り消しを中止で途中で止めると、戻した受領書を外して履歴へ戻す(`FileUndoResult.stopped` →
  `FileUndoOutcome.cancelled`。続きを ⌘Z で戻せる)。戻し終えた直後に立った中止を「戻せなかった」と数えない。やり直しは効果があったときだけ
  取り消しの履歴へ積み、何も起きずに中止したらやり直しの履歴へ戻す。中止ボタンを押していても `.failed` は見せる。メニューから押した取り消しは、
  メニューに出ていた名前と一番上の操作が違えば何もしない(メニューを開いている間は表示の更新が保留される)。並んでいる操作はウインドウを閉じても
  終わるまで操作と状態を持つ。
- **2 回目の監査の「低」で直したもの**: ゴミ箱から戻すときは送った直後の実体(`TrashReceipt.identity`・`TransferReceipt.replacedItemIdentity`)と
  一致するときだけ戻す(ゴミ箱を空にした後で同じ名前を捨てると別の項目が戻った)。取り消せない操作でも効果があればやり直し先を捨てる。
  同じボリュームかはリンクを解いてから決める(`FileItems.isOnSameVolume`。別のボリュームを指すリンクの下で空き容量とロックの確認を飛ばした)。
  SwiftUI の受け口は、他のアプリからのドラッグは Finder のときだけ移動を許す(`DropInfo` に元の操作のマスクが無い。最前面のアプリで見分ける)。
  2026-09-15 にアイコン表示を AppKit にしたので、この判定が効くのは一覧の外(操作列など)へ落としたときだけ。
- **ボリュームそのものは移動しない**(2 回目の監査 9): Finder でボリュームを ⌘C して ⌥⌘V、⌘ を押してドロップすると、全部写してから元を空にしていた
  (マウントポイントの `removeItem` は中身を全部消してから EBUSY)。画面の側はボリュームの行を外しているが、ペーストボードや他のアプリからのドロップは
  外せないので、移動の事前検査でマウント表(`VolumeTable.isMountPoint`)に載っている項目を「ボリュームなので移動できません」で断る。コピーは今までどおりできる。
- **1 回の転送の中の同じ名前**(2 回目の監査、2026-09-14): 衝突の相手が**この操作で置いたばかりの項目**(受領書の `FileIdentity`)なら、方針や
  確認の答え(「すべてに適用」の置き換えを含む)によらず、尋ねずに「両方残す」で `name 2` に置く。以前は別々のフォルダの同じ名前の項目を
  1 回で運ぶと 2 件目が 1 件目を置き換え、ゴミ箱の無い宛先では移動してきた唯一の実体を消していた。実体で比べるので、名前の畳み方には左右されない。
  同じボリュームの移動のロックの確認は項目自身だけを見る(中を歩かない。邪魔をするのは rename(2) が断る項目自身のロックだけ)。
  名前の変更で宛先が「自分自身」(同じ inode)とみなすのは、名前の違いが大文字小文字と正規化だけのとき(`namesDifferOnlyInCaseOrNormalization`)。
  同じフォルダのハードリンクの兄弟への変更は rename(2) が何もせずに成功を返すので、以前は「変えた」と報告して取り消しも積んでいた。
  置き換えの記録の復旧は、退避が「確かに無い」(載っているボリュームが繋がっていて ENOENT)ときだけ記録を捨て、ボリュームが外れている・読めない
  ときは黙って記録を残す(`ReplaceBackupJournal.Outcome.unreachable`。以前は外付けを繋がずに起動しただけで記録が消え、隠れた元の項目が二度と
  知らされなかった)。
- **ロックされた項目**(Finder の「ロック」= `uchg`): `NSWorkspace.recycle` も `trashItem` も項目自身がロックされていると「アクセス権が
  ありません」で断る(中にロックされた項目があるだけのフォルダは送れる。2026-09-14 実測)。そこでゴミ箱へ送る前に、ロックされた項目があれば
  「“名前”はロックされています。ゴミ箱に入れてもよろしいですか?」(中止 / 続ける。既定のボタンは無い)と尋ね、続けるならロックを外して送り、
  **ゴミ箱の中でロックを掛け直す**(戻すと元の場所でもロックされている)。ゴミ箱の無い場所の完全削除は中の項目まで見て尋ね、
  外してから消し、消せなければ外したロックを戻す。一部だけがロックされているときは「ロックされた項目をスキップ」も出す(残りだけを送る)。
  コピーの取り消しは自分が作ったものなので尋ねずに外して送る(ロックはコピーにも写る)。
  **移動と名前の変更**も同じ確認を出す(2026-09-14。以前は OS の EPERM が「権限がありません」と出るだけだった)。移動で邪魔をするのは、同じボリュームなら
  項目自身のロック(rename)、別のボリュームなら中の項目のロックも(コピーしてから元を消すため。`movingIsBlockedByLock`)。続けるなら邪魔をするロックだけを
  外して運び、**運んだ先の同じ場所で掛け直す**(失敗・中止なら元の場所で)。自分が運んだもの・名前を変えたものの取り消しは尋ねずに外して戻す。
  Finder の動作は検索しても情報が割れていて、突き合わせていない。
- ゴミ箱: `TrashAvailability` で見て、無い場所が混ざれば「すぐに削除されます」の確認(既定のボタンは無い)→ 完全削除(積まない)。
- 新規フォルダ: ファイルメニュー(⇧⌘N。Finder と同じ。「新規シークレットウインドウ」は ⌥⌘N へ移した)・右クリック。
  「名称未設定フォルダ」(ぶつかれば 2 から数えて最初に空いた番号。この機の Finder と 6 通りで突き合わせて同じ、2026-09-14)で作り、表示中のフォルダなら選んで名前の編集を始める(`requests.rename`)。
- 名前の変更(リスト): 名前の欄は `FileBrowserNameField`。**選ばれた 1 行の名前の文字をもう一度クリックしてダブルクリックの間隔だけ待つ**
  (アイコン表示と同じ仕組み。下の「名前の編集を始める・続ける決まり」)、または右クリックの「名前を変更」で始まり、
  編集中は表示名ではなく実際の名前を出して拡張子の前までを選ぶ。Esc で取りやめ。**編集中は一覧の読み直しを待たせる**(消えるため)。
  待たせるのは描き直しだけでなく**一覧・選択・スクロールの取り込みごと**(2026-09-14 の監査。以前は `entries` だけ差し替えていたので、
  編集中に一覧が変わると確定が古い行番号で新しい一覧を引き、別のファイルの名前を変えた。`FileBrowserListEditingTests`)。後始末の最中に
  届く 2 度目の「編集が終わった」は無視する。**一覧が作り直されるとき(表示形式の切り替え・ホームが畳まれる)は、打った名前で確定する**
  (`Coordinator.commitEditingForDismantle`、2026-10-04 の監査 FBU-4。アイコン表示と同じ。以前は表と状態を手放してから届く「編集が
  終わった」が何もできず、打った名前が黙って捨てられた ―― 実測)。
- 名前の変更(アイコン): セルの名前の `FileBrowserNameField` を、不透明な地の折り返す欄に切り替えて編集する(打つと下へ伸びる。輪郭なし)。
  始まり方は 3 つ ―― **選ばれた 1 件の名前の文字の上をもう一度クリックしてダブルクリックの間隔だけ待つ**(範囲は `FileBrowserIconView.nameRect`。
  以前は「アイコンより下」全部で、名前の横の余白でも始まった)、新規フォルダの直後、右クリックの「名前を変更」。Return で確定、Esc で取りやめ、
  ほかをクリックして焦点が外れても・表示形式を切り替えても・編集中のセルが画面から外れて使い回されても確定。**編集中は一覧の取り込みを待たせる**(リストと同じ)。
  名前の変更が済んだあとに変えた項目を選び直すのは、**その項目がまだ選ばれているときだけ**(余白をクリックして確定したら選択は外れたまま)。
- 名前の編集の依頼(`requests.rename`)は、一覧が編集を始めたら `finishRenameRequest` で下ろし、フォルダを移ったら捨てる。
  残しておくと、表示形式を切り替えて作り直された一覧が古い依頼を拾い直して、頼んでいない編集を始める。**読み終えた一覧に相手が無ければ捨て、
  絞り込みで隠れているなら絞り込みを解く**(`FileBrowserState.reload`。2026-09-19 ―― 絞り込み中に新規フォルダを作ると依頼が残り、後で絞り込みを
  解いた時点で編集が始まった)。ペースト・展開などで置いた項目が絞り込みで 1 つも見えないときも絞り込みを解く(reveal と同じ)。
- **ビューアで開いている本は、名前の変更・移動・ゴミ箱を断る**(`FileItems.changeRefusal`。2026-09-19、ユーザー決定。自動リネームが
  開いている本を避けるのと同じ)。当たるのは、開いている本そのもの・その祖先(フォルダごと)・その中身(フォルダの本の中の画像)。
  コピー・圧縮・展開は断らない。**取り消し・やり直しも確かめる**(2026-12-26): これから変える項目(`FileCommand.itemsToChange(isRedo:)`)のどれかが
  当たれば、始める前に全体を断り、履歴に残す(本を閉じればもう一度試せる)。ゴミ箱から戻す項目も見る。それまでは受領書を一律に覗く口が無く、確かめて
  いなかった。開いている本の一覧は全ウインドウ・全タブの `MangaBook.pathsInUse`(`ViewerViewModel.openBookPaths` → 環境の `openBookPaths`)。
  **衝突の「置き換える」で、置き換えられる側(宛先の同じ名前の項目)が開いている本なら、その項目だけ置き換えずに飛ばして報告し、残りは続ける**
  (2026-10-04 の監査 FBA-1・決定 17(a)。「コピー」を断らないのはコピー元の話で、宛先をゴミ箱へ送る ―― ゴミ箱の無い場所では完全に消す ――
  場合は以前は書かれておらず、開いている本が置き換わっていた)。照合はエンジン(`changeRefusal`)が、置き換えると決まった答えで調べるときと、
  書き終えて入れ替える直前に毎回行う ―― 衝突の確認だけで照合すると、「すべてに適用」で決まった 2 件目以降と
  やり直しが素通りする。断った項目は `TransferOutcome.failures` に「“…”はqooViewerで開いています。」と入り、
  操作の終わりに「一部の項目を処理できませんでした」でまとめて見せる。
  **開いている本との照合は綴りの違いを畳む**(2026-10-04 のレビュー R3-1)。宛先は運ぶ元の綴りのまま(`BOOK.zip`)で、衝突は lstat で見るので、
  大文字小文字を区別しないボリューム(APFS の既定)では開いている `Book.zip` との衝突になる ―― 綴りどおりの文字列の比べでは別の項目に見え、
  開いている本を退避してゴミ箱へ送った。鍵は `PlaceKey.Candidate`(2026-12-13 までは `FileOperationService.comparisonKey`。場所の鍵 `PlaceKey` の揃え方 ―― 末尾のスラッシュ・
  `/System/Volumes/Data` の頭・`/private` の var・tmp・etc を外し、NFC にそろえる ―― に足して、
  `folding(.caseInsensitive)` ―― APFS は `ß` と `ss` も同じ名前と見る(実測)ので `lowercased()` では足りない。NFC/NFD は Swift の `String` が
  正準等価で比べるが、鍵が辞書・DB に入っても同じ答えになるよう NFC にそろえる)。エンジン(FileSystem の上)は畳んで当たったら実体(`FileIdentity`)で確かめる(`replacedItemOverlaps`。
  区別するボリュームの別の項目は断らない)。**親のシンボリックリンクを解いた綴りでも比べる**(2026-10-05 の監査 A1-2。本を実在のパスで開き、
  ファイルブラウザはリンクを経たフォルダに居ると、同じ項目が別の綴りで届いた。解くのは親だけ ―― 項目そのものがリンクなら、消えるのはリンク)。
  綴りと畳んだ鍵は 1 度だけ作り、鍵で当たった組だけ実体を確かめる(A1-1。画像を直接開いた本は最大 1000 枚を守るので、組ごとに正規化し直すと
  衝突 1 件あたり数 ms かかった)。メインで呼ばれる入口の照合(`openBookConflict` ―― 名前の変更・移動・ゴミ箱・淡色)はファイルに触れない
  ので、畳んで当たれば断る側へ倒す。運ぶ元と宛先が綴りだけ違う同じ項目なら「同じ場所」として何もしない(`isSameEntry`。以前は運ぶ元そのものを
  退避した)。
- **名前の編集を始める・続ける決まり**(2026-09-19、`FileBrowserNameEditing.swift`。リスト・アイコン共通。ツリーは名前を編集しない)。
  報告: リストで選ばれているファイルをフォルダへドラッグして移動したら、**移動したファイルの名前の編集が始まり**、編集中は一覧を取り込まないので
  もう無いファイルが編集を終えるまで残った。調べた結果と直し方:
  - リストの再クリックでの編集は `NSTableView` の標準に任せていた。編集を始めるのは AppKit の内側の遅延実行(`-[NSTableRowData _delayMakeFirstResponder:]`、
    実機のスタックで確認)で、アプリの状態を見ない。押し直しがダブルクリック扱いになるとこの予約は取り消されず、操作の途中で編集が始まった
    (使い捨てボリュームに合成イベントで再現。報告の操作そのものは 9 通り試して再現できていない)。→ **名前の欄はふだん編集できない欄**にし
    (編集できる欄にするのは `startNameEditing` だけ。AppKit の予約が走っても焦点を受けない)、クリックの判定は `FileBrowserTableView.mouseDown`、
    待つのは `FileBrowserNameClickRename`。予約は**アプリのどこかでの押し下げ・キー**(イベントモニタ)・ドラッグの開始・編集の開始で取りやめ、
    待ち終わってもボタンが押されたまま・ウインドウがキーでない・その 1 件だけを選んでいないなら始めない。以前のアイコン表示は一覧の中の押し下げだけを
    数えていたので、ツリーで押した操作を見落としえた。`FileBrowserTableView.hitTest` は編集中でない名前の欄を当たり先にしない(判定を単純にした)。
  - 始める直前に `canBegin`: 書ける状態・画面が状態に追いついている(`displayedFolder` と今の一覧)・**ディスクにある**(`lstat`)。依頼
    (右クリック・新規フォルダ)もクリックも同じ関門を通る。
  - 編集中に届いた一覧から編集中の項目が消えたら(同じフォルダのまま。ドラッグでの移動・Finder・自動リネーム・他のウインドウ)、`FileBrowserPaneDisplay.holdsSyncWhileEditing` で
    **編集を取りやめて取り込む**(打った名前は捨てる ―― 元が無いので変えられない)。表示するフォルダが変わったときは今までどおり打った名前で確定する。
  - 実機で確かめたこと(Debug・使い捨てボリュームに合成名): リスト・アイコンとも再クリックで編集が始まる、名前の右の余白では始まらない、クリック直後に
    押し直してドラッグすると移動だけで編集は始まらない、ダブルクリック扱いの押し直しでも始まらない、編集中にシェルから移すと編集が消えて一覧から外れる。
- キー: リストは `FileBrowserTableView` が `copy:`/`cut:`/`paste:` を受け(標準の編集メニューが効く)、⌘⌫ / ⌥⌘V / ⌘[ / ⌘] / ⌘↑ を
  `FileBrowserEditCommand` へ。アイコン表示の `FileBrowserCollectionView` も同じ形で受ける(2026-09-15 まではコピー・カット・ペーストを `.onCommand`、
  ⌘⌫ / ⌥⌘V / ⌘[ / ⌘] を表示中だけのキー監視で受けていた ―― SwiftUI の `.onKeyPress` では届かなかったため)。
  2026-09-15 から ⌘⌫ / ⌥⌘V / ⌘↓ はメニューバーの項目のキーでもあり、一覧の `keyDown` より先にメニューが受ける
  (`HomeMenuKeyRouting` が一覧に焦点があるときだけ選択へ効かせ、テキストの欄を編集中なら欄へ返す)。キーの ⌘↓ はダブルクリックと同じ
  `open`、メニューの項目を選んだときは右クリックと同じ `openFromMenu`(4 回目の監査。メニューが先に受けるようになって、⌘↓ が画像フォルダで
  ダブルクリックと反対の開き方になっていた)。
  左のツリーは `FileBrowserTreeOutlineView` が `copy:`/`cut:`/`paste:` を受け、**選ばれている行**へ効かせる(2026-10-04、ユーザー報告 ――
  それまではツリーに焦点があると受け手が無く、⌘V が鳴るだけだった)。根の行(ボリューム・ホーム・よく使う項目)はカットしない(ユーザー決定。
  ドラッグで掴ませないのと同じ)、コピーとペーストはする(ボリュームの行のコピーは右ペインと同じく淡色)。判定は `canPerformInTree`、右クリックも同じ。
  ⌘⌫ / ⌥⌘⌫(ゴミ箱に入れる・すぐに削除)もツリーに焦点があれば選ばれている行へ効く(2026-10-04、ユーザー要望。根の行は除き、鳴らす)。
  2 つはファイルメニューの項目のキーで、項目は焦点がツリーのキーでは何もしない(`HomeMenuKeyRouting`)ので、メニューより先に届く
  `performKeyEquivalent` で焦点がツリーのときだけ引き受ける。⌥⌘V(ここに項目を移動)も同じ形で、選ばれている行のフォルダへ移す(⌘V がその行へ
  貼るのと揃える。2026-10-04 の監査 FBA-7 ―― 以前は編集メニューの項目が有効の見た目のまま、キーが黙って捨てられた)。
  ⌘I・⌃⌘A・⌘Y はツリーに焦点があっても右ペインの選択に効くまま(ユーザー判断: ツリーに焦点を置いて使うことは少ない)。
  ⌘X は Finder に無いアプリ独自の操作(カットの記憶。上の「コピー/カット」)で、右ペインと揃えてツリーにも置いた。
  受け口を基底の `FileBrowserOutlineView` に置かないのは、受け継ぐスマートライブラリのリスト表示の編集メニューの問い合わせを止めないため。
  実機で確かめたこと(Debug・使い捨てボリューム 2 つに合成名): 右ペインで ⌘X → ツリーで別ボリュームのフォルダの行を選んで ⌘V で移動する
  (報告の手順)、ツリーの行の ⌘C → 別の行で ⌘V でコピー、ツリーの行の ⌘X で行が淡くなり別ボリュームの行へ ⌘V で移動、編集メニューの淡色
  (ボリュームの根: カット・コピー淡色、よく使う項目とホームの根: カットだけ淡色)、右クリックの「コピー」「カット」の淡色が同じこと。
- 空のフォルダでも一覧は置き、「このフォルダは空です」はその上に重ねる(案内だけにすると ⌘V と空きスペースの右クリックが効かない)。
- AppKit の右クリックメニューは `autoenablesItems = false`(既定のままだと淡色の指定が無視される)。
- 報告の題に操作の名前(`displayName`。「「x」の移動」「3 項目のコピー」)を入れるときは、題の側でかぎ括弧を付けない(名前が自分で括弧を持つので重なる。2026-09-14)。
  空き容量が足りないときに見せる「必要な量」は、比べた値と同じ「書く量 + 余裕」。
- 取り消す/やり直す: 編集メニュー(`CommandGroup(replacing: .undoRedo)`)。題はフォーカス中のウインドウの
  `MenuCheckmarkState.fileBrowser.undoTitle`(ファイルブラウザが出ているときだけ)。テキストを編集中ならその欄の `undo:` へ流す。
  その画面で積んだ保存データの削除(帯・履歴の吹き出し・メニュー)が新しければ、そちらを先に出す(`DataUndoMenuRoute`。
  2026-10-04 の監査 M-2 ―― [09](09-ui-and-windows.md)「その他の小さな約束」の振り分け)。
- 進捗の帯(`FileBrowserProgressBar`): パスバーの上。0.4 秒以内に終わる操作では出さない。「N 件中 M 件目 — バイト — 残り約」+ 中止。
  残り時間はバイトが動き始めて 1 秒経ってから。地は不透明なので輪郭は掛けない。
  **前段と列も見せる**(2026-10-06 の応答性の点検 R6-1・R6-2): 順番が来た操作は、実行(`run`)が自分の帯を出すまでの前段 ―― 確かめ・
  数え上げ・ロックの確認(別ボリュームへの移動では木を全部歩く)・ネットワーク上のゴミ箱の有無・一括リネームの前の列挙 ―― にも帯を出す
  (`enqueue(title:)`。既定は「準備しています…」、新規フォルダ・エイリアス・名前の変更は自分の題で、実行の間も出る ―― 以前は題が nil で
  帯が出ず、名前の変更は Return の後に欄が元の名前へ戻ったまま待った)。尋ねている間(`asking`)は前段の帯を下げ、答えをもらったら
  出し直す。実行の帯へ替わるときは、帯が出ていれば猶予を置かずに差し替える。前段の帯は進み具合を受けない(前の操作の最後の報告が
  入らないように)。後ろに並んでいる操作の数を「ほかに n 件の操作が待機中」と出す(`queuedOperationCount`)。走っている操作の後ろに
  並んだ ⌘Z が、順番が来たときには取り消す相手でなくなっていた(`.nothingToDo`)ら鳴らす(テストの間は鳴らさない)。
- 読み込み中の表示(2026-10-06 の応答性の点検 R5-1・R5-2): フォルダを移ると一覧を空にしてから読むので、読み終えるまで右ペインの中央に
  `DelayedProgressIndicator`(0.4 秒後、不透明な地の上)を出す(以前は「空のフォルダ」と見分けがつかなかった)。ツリーで三角を開いたときは、
  子を読み終えるまで行のアイコンを回転表示に替える(`FileBrowserCellView.setBusy`・`Node.showsBusy`。0.4 秒後)。応答しなければ、右ペインは「フォルダが応答しません。」、ツリーは出ている子を残す(まだ無ければ閉じて知らせる)。
- 操作のあと: 表示中のフォルダを読み直して運んだものを選ぶ(ネットワークでは FSEvents が飛ばない)。ツリーは
  `requests.treeReload` を受けて、**開いていて子を読み終えている行だけ**読み直す(同じパスの行は同じ Node を使い回し、孫の開閉を保つ)。

## 操作の問い合わせ(2026-10-24、ユーザー要望「Finder 準拠に」)

以前は同じ名前の項目・パスが長すぎる・空き不足などをウインドウのシートの NSAlert で出していて、4 つのボタンが縦に積まれた
衝突の確認や、題の下に理由を置いた失敗の報告が読みにくかった。Finder の実物を `/Volumes/Private`(SMB)の使い捨てフォルダで撮り
(合成名のファイルだけ。Finder を AX で操作し、ダイアログのウインドウだけを `screencapture -l` で撮った)、それに揃えた。

**Finder の出し方(macOS 27 の実測)**

- 操作の途中の問い合わせと結果の報告は、アラートではなく**操作のウインドウ(「コピー」「ゴミ箱」)の中の行**。幅 404pt、題は出さず
  (題の帯 32pt)、閉じるボタンは押せない。行は新しいものが上に積まれ、行の間に 1pt の線。内容が 485pt を超えるとスクロール。
- 1 行: 34pt の枠に項目のアイコン(絵は 32pt)、その右下に注意のバッジ(枠 18pt・絵 16pt)、本文は x=61pt・幅 332pt・11pt の
  システムフォント・行の高さ 14pt、本文の下 10pt にボタン(枠 88×22pt を 6pt 間隔で右寄せ、地は 1pt 内側の 86pt、小さいコントロール)。
  「すべてに適用」は左下(x=12pt)で、あるとボタンが 1pt 下がる。**既定のボタンも Esc も無い**(AXDefaultButton・AXCancelButton とも空)。
- 本文の折り返しは、漢字かカタカナを含む語の中では割らない(「…あります。/現在コピー中の…」「…使用す/るには…」)。
  NSTextField・TextKit 2・SwiftUI の Text は `lineBreakStrategy` や言語の指定によらず「現/在」で割った。語を CFStringTokenizer で
  区切って、漢字かカタカナを含む語の字の間に WORD JOINER を挟むと、撮った 9 通りの文がすべて Finder と同じ所で折り返った
  (`PromptRowView.keepingWordsTogether`。Finder の仕組みがこれだという確証は無い ―― 結果が一致するだけ)。
- ボタンと文(文は DesktopServicesPriv の Localizable の文そのまま):
  - ファイルの衝突: 「両方とも残す / 中止 / 置き換える」。宛先の項目が新しい・古いで文が変わる(変更日で比べる)のは **1 項目だけを運ぶ
    操作のときだけ**で、複数のときは同じ日付の差でも「という項目がすでに…」と書く(ローカルで日付を変えた組で実測。`FileConflict.isSingleItem`)。
    ゴミ箱の無い SMB でも文は足さない(以前の「置き換えると元の項目はすぐに削除されます」は外した)。
  - フォルダ同士のコピー: 「中止 / 置き換える / 結合」(両方とも残すは出ない)。文に「2個のフォルダを1個に結合します。…」が続く。
  - フォルダ同士の移動: 「中止 / 置き換える」だけ。文はファイルと同じ。
  - 「すべてに適用」は後に項目が残っているときだけ(`FileConflict.hasMoreItems`)。
  - ゴミ箱へ入れるロックされた項目: 「中止 / 続ける」、アイコンはゴミ箱。名前が長すぎる: 「中止 / スキップ」。空き不足: 「OK」。
- 始める前の断り(それ自身へのペースト)と「すぐに削除」の確認は NSAlert(幅 260pt)。すぐに削除は左「キャンセル」・右の赤い「削除」で、
  どちらも青くない(Return では何も起きず、Esc がキャンセル)。ゴミ箱の無い SMB でも文は同じ(「この項目はすぐに削除されます。…」)。

**qooViewer の形**(`Views/FileBrowser/FileOperationPromptWindow.swift`、`FileBrowserSheetPresenter`)

- 行は `FileOperationPromptCenter`(アプリに 1 つ)が 1 つのウインドウに積む。持ち主のウインドウ(行を出した本のウインドウ)が閉じたら、
  問い合わせは「中止」で答えて消える(以前のシートを閉じたときに「キャンセル」で答えていたのと同じ。見ていないところで何も決めない)。
  OK だけの報告は残る。問い合わせの間もブラウザのウインドウは使える(Finder と同じ)。
- 寸法は Finder の画像と画素で突き合わせた。Debug 版の実物で同じ条件(SMB の使い捨てフォルダ・同じ名前)の行を撮ると、ファイルの衝突・
  「すべてに適用」付きの衝突は信号ボタンまで含めて**違う画素 0**、空き不足は 1 画素(差 11/255)だった(2026-10-24)。項目のアイコンは
  型から引くので、独自のアイコンを付けた項目だけが違う。`FileOperationPromptTests` が寸法を固定している。
- 出し分け: 走らせた操作の結果(`FileBrowserProblem.Presentation.row`)は行、始める前の断りはアラート。1 件も運べずに失敗したときは理由の文
  だけを出す(題の「…を完了できませんでした。」は付けない)。Finder と同じ働きの断りは Finder の文: 空き不足(運ぶ項目が 1 つのとき)、
  それ自身へのペースト、FAT32 へ大きすぎるファイル。
- Finder に無い問い合わせ(取り消せない移動、ロックされた項目の移動・名前の変更・すぐに削除・置き換え、「ロックされた項目をスキップ」)も
  同じ行の形にした。並びは右端がその操作を進める答え(Finder の行の並び)。

**結合**(`ConflictPolicy.merge`、`FileItems.merge`): コピーのフォルダ同士だけ。中身を 1 件ずつ、宛先に無ければ置き、両方にある
フォルダはさらにまとめ、両方にあるファイル・型の違う項目は**新しい方を残す**(運ぶ側が新しければ「置き換える」と同じ手順で、
置き換えた元はゴミ箱へ。途中で止まった書きかけは、更新日に関わらず古い方とみなして書き直す)。受領書は置いたもの・置き換えたものだけなので、取り消しはコピーの取り消しのまま(それらをゴミ箱へ送り、
置き換えた元を戻す)。「すべてに適用」で覚えた結合がファイルの衝突に当たったら尋ね直す。結合する相手が運ぶ項目を中に含むとき
(`x/a/a` を `x` へ運んで `x/a` と結合)は、運んでいる最中の元のフォルダへ書き込むことになるので、置き換えと同じく断る。進み具合は、
宛先の方が新しくて残した項目の大きさを総量から外す(`ProgressTracker.exclude`。外さないと帯が途中で止まって見え、最後に一気に
終わった。2026-10-24 のレビュー)。

**名前が長すぎる項目**(`TransferOptions.longNameResolver`): 運ぶ項目そのものの名前が宛先(SMB)の上限を超えるなら、事前検査の前に
「中止 / スキップ」を尋ね、スキップならその項目を飛ばして残りを運ぶ。フォルダの中の項目の名前は、中だけを飛ばしては写せないので
以前どおり断る(行で報告)。

実機での突き合わせは Debug の制御口の `fileBrowserTransfer`(前面の窓のファイルブラウザでコピー・移動)と `promptRows`(出ている行の数)で
問い合わせを出して撮る(docs/12)。名前の変更の確認(`fileBrowserRename`)・すぐに削除(`fileBrowserDelete`)・「フォルダへ移動」
(`showGoToFolder`)も同じ口で出せる。これらの形と文は docs/09「ダイアログとシートの作法」。

## 読み取り専用モード(段階 8.5、2026-09-14。決定事項 Q12)

環境設定「ファイルブラウザ」の先頭の「読み取り専用」(`AppPreferences.fileBrowserReadOnly`、キー `qooViewer.pref.fileBrowser.readOnly`、
**既定 ON**、「初期設定に戻す」の対象)。ノーマル/シークレットの両方に効く。ON の間はファイルそのものを変える操作をできなくし、
利用者が OFF にしたときだけファイルマネージャーとして使える。

- **断るのは `FileBrowserOperations` の入り口 1 か所**(`isReadOnly`。環境設定が届いていなければ断る側)。ペースト・⌥⌘V・カット・移動/コピー・
  ドロップ・ゴミ箱/完全削除・新規フォルダ・名前の変更・一括リネーム・圧縮・展開・エイリアスの作成・取り消し/やり直しが、呼ばれた時点で何もしない
  (確認のシートも出さない)。**走っている操作は止めない**が、**順番を待っている操作は始めない**(2026-09-23、利用者の決定。以前は並んでいた
  「すぐに削除…」が ON の後に確認を出し、承諾すれば消した)。確認・シートは出す前にも見て、ON なら出さずに断る(どれもファイルに触る前)。取り消しの履歴は消さない。
- 画面の側は**淡色にするだけ**(項目の数を変えない): `FileBrowserActions.allowsFileChanges` / `canChange` / `canPaste` / `canCreateFolder` を
  右クリック(リスト・アイコン・ツリー)と `canPerform`(キー・編集メニューのコピー/カット/ペースト)が読む。ファイルメニューの「新規フォルダ」と
  編集メニューの取り消し/やり直しは `MenuCheckmarkState` の値で淡色(`ContentView`)。
- **できるまま**: 閲覧・開く・新規タブ/ウインドウで開く・Finder で表示・クイックルック・このアプリケーションで開く・よく使う項目の登録/解除・
  コレクションの作成/登録・メタデータの編集・本の書き出し(保存データや書き出し先であって、表示中のファイルを変えない)・⌘C・パス名をコピー・
  外からのドロップの「ビューアで開く」。
- 名前の編集: リスト・アイコン表示とも `FileBrowserNameEditing.canBegin` で断る(2026-09-19 まではリストが
  `FileBrowserTableView.validateProposedFirstResponder` で名前の欄に焦点を渡さなかった)。アイコン表示も 2026-09-15 から AppKit
  (`NSCollectionView`)で、右クリックのメニューは開くたびに組み直す(SwiftUI だった頃は `isReadOnly` を値で受け取らないと淡色が古いまま残った)。
  **編集中に読み取り専用を ON にした(機能を OFF にした)ら、その場で打った名前を捨てて編集を終える**(`FileBrowserState.requests.nameEditingCancelSerial`。
  2026-09-23、利用者の決定。以前は欄が残り、Return で確定すると入口が黙って断って元の名前に戻った)。
- ドロップ: `FileBrowserDropDecision.make(allowsFileChanges:)` が運ぶ判定を `.refuse` にする(受け口としては断る ―― 型コメントの
  「ウインドウ全体のドロップ先との関係」)。他のアプリからの「ビューアで開く」はそのまま。
- **出し口はコピーだけを許す**(`fileBrowserDragSourceMask`。計画は「アプリ外への D&D は元を変えない」としてそのままだったが、移動を許すと
  Finder へ落としたときに Finder が元を動かす)。リスト・ツリーは `draggingSession(_:sourceOperationMaskFor:)` を上書きしてドラッグのたびに引く
  (`setDraggingSourceOperationMask` は作ったときの 1 回で、あとから切り替えた設定が効かない)。アイコン表示も同じくドラッグのたびに引く。
  右ペインの SwiftUI の受け口は、中身が読めない他のアプリからのドラッグでも読み取り専用の間は「+」を出さない(2026-09-23 の監査まで出していた)。

### 実機で見つけて直したもの(段階 8.5、2026-09-14)

- **SwiftUI の `.contextMenu` の中の `Menu` には `.disabled` が効かない**(macOS 26.6、最小の再現アプリで実測。`Menu` / `Group` / `Section` への
  `.disabled`、`\.isEnabled`、`menuStyle`、`primaryAction` のどれでも親項目は押せる見た目のまま、中の項目だけ淡色)。アイコン表示の右クリックで
  「圧縮」「展開」が押せるように見えた。淡色のサブメニューは押せない `Button` で描く(`DisabledSubmenu`。矢印は出ないが項目の数は同じ)。
  AppKit のメニュー(リスト・ツリー)は `autoenablesItems = false` + `isEnabled` で正しく淡色になる。
- **名前の欄が当たり先になる状態**: アイコン表示の右クリックでサブメニューを開いて Esc で閉じたあと、リストの `hitTest` が
  `validateProposedFirstResponder` を尋ねずに名前の欄を返すようになった(ログで実測。ウインドウはキーのまま)。右クリックが表に届かずメニューが開かない、
  選ばれていない行のクリックで(読み取り専用でも)名前の編集が始まる、ツリーの右クリックが開かない、が起きた。タイトルバーをクリックすると戻る。
  AppKit の内側の状態は見えないので、`FileBrowserTableView.hitTest` が確かめ直して表を返し(2026-09-19 からは「編集中でない名前の欄は当たり先にしない」)、`FileBrowserOutlineView.hitTest` は行の文字の欄を
  当たり先にしない(判定は `resolvedHit` に切り出してテストする)。名前の変更そのものは、この状態でも `FileBrowserOperations` の入り口が断っていた。

## 一括リネーム(段階 5、2026-09-14)

複数を選んで右クリックすると「名前を変更」が「N 項目の名前を変更…」になり、Finder の「名称変更…」と同じシートが出る。
**複数なら同じフォルダの項目だけ**(`FileBrowserActions.canRename`。右クリック・メニューバー・キーが同じ判定で淡色。2026-10-04 の監査 FBA-3 ――
以前は、2026-12-05 まであった「最近の項目」で別々のフォルダの項目を選ぶと、押せるのに何も起きなかった)。
コードは `Models/BulkRename.swift`(名前の決め方。純粋関数)、`BulkRenameFileCommand`(FileCommands.swift)、
`FileBrowserOperations.bulkRename`、`Views/FileBrowser/BulkRenamePanel.swift`(AppKit のシート。出し方は `WindowSheet.run(sheetWindow:for:)` ――
シートを出したままウインドウが閉じられても Cancel で終わり、操作の列が止まらない。2026-10-04 の監査 FBA-2、docs/09)。

**規則は計画(検討メモ §8)の推測ではなく、この機の macOS 26.6 の Finder で実際に名前を変えた結果に合わせた**(使い捨てボリュームに合成名のファイル。
詳細と例は `BulkRename` の型コメント、期待値は `BulkRenameTests`)。推測と違っていた点:

- **拡張子は後ろから続く「登録済みの拡張子」全部**(`c.zip.cbz` → `ファイル 1.zip.cbz`、`p.q.txt` → `….txt`、`1.2.3` → 拡張子なし)。
  登録済み = `UTType(filenameExtension:)` が動的な型でない。フォルダも同じ。
- **テキストを置き換える**は大文字小文字を区別せず全部を置き換え、最後の拡張子が登録済みでなくなったら元の最後の拡張子を付け直す(`c.txt` の txt→qq は `c.qq.txt`)。
- **フォーマット**: カスタムフォーマットが空でなければ間に何も挟まない(「ファイル 1」「1ファイル 」)。空なら元の名前と空白 1 つ。日付の書式は
  Finder の文言表の `DATE_FORMATTER1`(日本語 `yyyy-MM-dd h.mm.ss a`、英語 `… 'at' …`)。
- **衝突は止めずに避ける**(計画の「名称変更を無効にして赤字」ではなかった)。相手はフォルダの元の名前全部(この操作で空く名前も含む)と、先に決めた名前。
  インデックス・カウンタは番号を進め、ほかは `name 2.ext`。新しい名前は元の名前と重ならないので、**計画にあった一時名の 2 パスは要らない**。
- 番号は表示順(`state.entries` の並び。フォルダを上にしていればフォルダから)。例の行は表示順の先頭。

Finder と変えたところ: 使えない名前(先頭のドット・`/`・空)ができる入力では、Finder は押した後にアラートを出して何もしないが、ここでは
例の行に赤字で理由を出して「名前を変更」を押せなくする(押した時点の中身で決め直してもう一度見る)。見出しは「Finder項目の」を付けず、
ボタンは qooViewer のほかの場所と同じ「名前を変更」。ポップアップの幅は Finder の寸法を下限にした(macOS 26 の標準のポップアップは余白が広く、
Finder と同じ 143pt では「テキストを置き換える」が切れた)。シートの高さは実機で 102 / 133 / 162pt(Finder 103 / 132 / 161pt)。

実行は 1 件ずつ `RENAME_EXCL` で、失敗した項目があっても残りを続ける(済んだ分は取り消せ、失敗は報告に並ぶ)。**全体で 1 回の取り消し**。
名前の前後の空白を落とさない(`FileNameValidation.validatedExactly`、`rename(…, keepsNameExactly: true)`)。ロックされた項目は
「続ける / ロックされた項目をスキップ / 中止」で尋ねる。ファイルメニューの項目とキーは付けていない(Finder も名称変更にショートカットは無い)。

## 自動リネーム(2026-09-15、ユーザー要望)

よく使う項目(またはその配下)のフォルダの中の項目の名前を、アプリの起動中に規則で自動で変える。検討の経緯・決定事項・実測は
[.claude/plans/auto-rename-study.md](../.claude/plans/auto-rename-study.md)。コードは `Models/AutoRename.swift`(規則と名前の決め方・書き終わりの判定。純粋関数)、
`ViewModels/AutoRenameStore.swift`(規則・除外・実行ログ)、`Services/AutoRename/`(対象の状態・走査・実行役)、`Views/AutoRename/`(設定ウインドウとシート)、
`Views/FileBrowser/FileBrowserAutoRenameActions.swift`(右クリック)。

- **1 つの規則 = 名前の変え方 1 つ + 対象フォルダの列**。規則は一覧の上から順にかけ、一覧のチェックボックスで ON/OFF する。上限は規則 20・規則ごとの対象 20。
- 変え方: テキストを置き換える(ファイル名 / 拡張子)、テキストを追加(名前の前 / 後)。**ファイル名の置き換えは拡張子に掛けない**(一括リネームと違う。
  拡張子の中に検索文字列が現れる規則が拡張子を壊し続けるため)。拡張子の置き換えは最後の拡張子が丸ごと一致したときだけ(`zip` → `cbz`)で、フォルダには掛けない。
  テキストの追加は、既に付いていれば付けない。大文字小文字の区別は規則ごと(既定は区別しない)。**フォルダの名前も変えるかは規則ごとで既定 OFF**
  (コピー中のフォルダの名前を変えると Finder のコピーそのものが失敗する。検討メモ §9.2)。
- **変えない場面**: 読み取り専用モードの間 / 対象が使えない(よく使う項目の外・ボリュームの未接続や別のディスク・ネットワーク・権限なし・応答しない・見つからない)/
  今ある項目に掛けることをまだ確認していない対象(中身を変えた・ON にした・足した対象。変わる項目が無ければ黙って確認済みにする)/
  書き込みが終わっていない(このアプリの書きかけの印 ―― 書き終わりは変更の知らせで届くので見直しを予約しない ―― 、Finder のコピー中の印 `brok`/`MACS`、ファイルは 2 回の観測、フォルダは配下全部の 2 回の観測)/ ビューアで開いている本とそれを含むフォルダ、開いている本の中の項目(場所の重なりは `FileItems.overlaps` 1 つ。2026-12-18 までは中の項目を見ていなかった) /
  もう一度かけると変わる・使えない名前になる(実行ログに 1 回だけ残す)/ 実行ログから元に戻した項目(`AutoRenameStore.excludedPaths`)。
- 衝突は一括リネームと同じ `name 2` で避け、避けた名前にもう一度規則をかけて変わらないことを確かめる。名前の比べ方は
  `FileNameValidation.foldedForComparison`(NFC + Unicode の大文字小文字の畳み込み。2026-10-25 までは `lowercased()` で、大文字小文字を
  区別しない APFS が同じ名前と見る `straße` / `STRASSE` を別の名前と見て、塞がった名前を選び、`EEXIST` → 1 秒後の見直しを止まらずに
  繰り返した ―― ハング・クラッシュの監査 #8)。それでも「塞がっていた」「消えていた」で失敗したら決め直すが、続けて 3 回まで
  (`maxCollisionAttempts`。60 秒より前の失敗は数え直す)で、超えたら見直さずに失敗として実行ログに 1 度書く。
- 書き終わりを待つ見直しは 10 回までは 1 秒、その後は倍々に最大 60 秒(`unsettledRecheckDelay`。中断したコピーの印が残った項目で、配下の写しを
  取り直す見直しが 1 秒ごとに止まらなかった。同じ監査の A3-2)。見直しの予約はフォルダごとに 1 つで、**早い方の頼みが勝つ**
  (`scheduleRecheck`。長い待ちの予約が、同じフォルダの新しい項目の 1 秒後の見直しを締め出さないように)。
- 配下を辿る走査(`AutoRenameScanner.examine`)とフォルダの結合(`FileItems.merge`)は再帰しない(明示の積み上げ。辿る順は
  再帰のときと同じ。深い木で FileSystem のスレッドのスタックを使い切らないように。同じ監査の A3-3)。
- 契機: 起動時の走査、規則の変更(変わった対象だけ)、FSEvents(`FolderWatch`。フォルダが作られた・移ってきたら配下を読む ―― 同じボリュームの中の移動は
  中身のイベントが来ない。`MustScanSubDirs` なら配下を全部読む)、ボリュームのマウント、よく使う項目・フォルダの許可・読み取り専用モードの変更、見送った項目の見直し。
  自分が変えた名前のイベントは 5 秒読み飛ばす。**テストの中で走る実物のアプリでは動かさない**(`AppStores` が `start()` を呼ばない)。
- **見つからない対象**: ボリュームの UUID が登録時と一致しているのにフォルダが無いときだけ、1 秒置いて確かめ直してから**その対象だけを OFF**(`disabledMissing`)にする。
  戻ってきても自動では ON に戻さない。対象の記録のブックマークを**スコープを開かずに**解いて移動先を提案し(ゴミ箱の中・よく使う項目の外などは淡色)、
  「更新」するとパスを書き直して元の ON/OFF に戻す(確認はし直す)。よく使う項目から外された対象は OFF にせず止め、戻されたら再開する。
  **よく使う項目などのフォルダの設定が外の移動に付いていったとき**(`AppStores.receiveFoundMoves`)は、その対象も一緒に付いていく
  (`relocateTargets(using:foundOutside:)`。2026-12-27)。「更新」と同じく確認の印を外し、見つからなくなっていた対象は前の ON/OFF に戻す。
  移動の提案が出るのは、よく使う項目の中の対象フォルダだけが動いたときなど、フォルダの設定や本の控えからは移った先が分からないとき。
  調べている間に規則・対象が変わったら(付け替え・OFF)、その答えを使わずに調べ直し、名前を変えている途中なら残りを新しい計画で読み直す(`isOutdated`)。
- **確認のシートは、開いた時点の確認待ちの対象と、見せた一覧を作った計画を持つ**(2026-10-04 の監査 TW-11)。「名前を変更」は見せた対象だけを、
  今の計画(`makePlan(including:)` ―― 規則の中身・並び・対象・使えるかどうか・元に戻した項目)が見せたときと同じときだけ確認済みにする
  (`AutoRenameService.confirm(_:)`)。違えば何も確認せず、一覧を作り直して見せ直す。以前は描き直しのたびに今の確認待ちでシートが作られ、
  開いた後で足された対象の既存の項目まで、プレビューに出ないまま改名した(実測)。**確認済みにするのは、見せた計画に入っていた対象だけ**
  (開いた時点の写しのうち、使えない・OFF で計画に入らず一覧にも出なかった対象は確認待ちのまま。2026-10-04 のレビュー R1-1 ―― 以前は写し全部に
  印を付け、シートを開いた後で取り出したボリュームの対象が、繋ぎ直したときに見せないまま改名された)。
- 名前の変更は `FileItems.rename`(`RENAME_EXCL`・名前を正確に保つ・ロックされた項目は断る)。ウインドウの ⌘Z には積まず、実行ログの「元の名前に戻す」で戻す
  (名前を変えた直後の `FileIdentity` と一致するときだけ。**ビューアで開いている本・それを含むフォルダ・その中の項目は戻さず、そう伝える** ――
  自動の改名が飛ばすのと同じ決まり(`FileItems.changeRefusal`)で、照合は戻す直前に項目ごと ―― 実体の確かめ(FileSystem を待つ)の後、名前を変える直前。
  2026-10-04 の監査 TW-16・レビュー R3-3。ボタンは淡色にしない)。走査の `inUsePaths` の照合も、ファイルブラウザ・「元の名前に戻す」と同じ
  大文字小文字を畳む鍵(`PlaceKey.Candidate`)で比べる(レビュー R3-4。以前は綴りどおりで、よく使う項目を別の綴りで登録すると
  開いている本を候補にしえた)。
  **読み取り専用の間は「元の名前に戻す」も淡色で、戻す側でも断る**(戻している途中で切り替えたら
  残りは戻さずにそう伝える)。名前を変える走査も、各項目の前に読み取り専用の設定そのものを見る ―― 停止の印(`isPausedForReadOnly`)は切り替えの
  1 ランループ後に追いつくので、その間に 1 件だけ変わりえた(2026-09-21 の監査の L4)。
- 画面: 「自動リネームの設定」ウインドウ(左に規則、右に中身と対象フォルダ。帯で読み取り専用の停止・確認待ち・移動の提案、ツールバーに実行ログ)。
  入口は右クリックの「自動リネーム」(フォルダとツリー。規則ごとのチェックで対象に入れる・外す、このフォルダの規則を作成、設定を開く。よく使う項目の外・ネットワーク・
  シークレットウインドウでは淡色)、環境設定「ファイルブラウザ」のボタン、「ホーム」メニュー。
  「フォルダを追加…」のパネルは、よく使う項目の「＋」と同じく**直前に足した対象のときに閉じたパネルの `directoryURL` から始める**(規則の最後の対象がそれである間。
  覚えるのはアプリを終了するまで。設定ウインドウは閉じてもビューの状態が残るので、開き直しても消えない ―― 2026-09-17 の実機)。それ以外は最後の対象の親、対象が無ければ最初のよく使う項目(2026-09-17、ユーザー指摘。以前は最後の対象そのものから始め、中に入った状態で開いていた)。
- 実機で確かめたこと(2026-09-16、Debug・使い捨てボリュームに合成名): 右クリックとホームメニューから開く・確認シートを通した名前の変更・`cp` で置いた項目の変更・
  **Finder の 3GB のコピーの間は名前を変えず、終わってから変える**・**Finder のフォルダごとのコピーは中身を変えてからフォルダを変え、Finder のコピーは失敗しない**・
  別のディスクに差し替えたときの「ボリュームが接続されていません」・対象を移したときの OFF と移動の提案と更新・実行ログからの復元と、別の項目になっていたときの断り・
  読み取り専用モードの帯・環境設定のボタン。実機で見つけて直したもの: ステータスバーが左の一覧の「+ −」に重なる、検索・置換の欄に枠も例も無くどこに打つか分からない、
  **帯が 2 本出るとウインドウの中身がはみ出して左の一覧まで見えなくなる**(帯の文の高さの固定をやめ、フォームの上に差し込む形にした)。
- 移動の提案のシートは、「更新できる」でなくなった行のチェックを外し、更新できる行が 1 つも選ばれていなければ「更新」を淡色にする
  (2026-10-04 の監査 TW-17。以前は消えた行だけを外していて、押せるのに何もしないことがあった)。
- 実行ログの行のフォルダは、フォルダの移動・名前の変更に付いていく(アプリの中・外とも。2026-12-28 ―― 以前は古い場所のままで、フォルダを移すと「元の名前に戻す」が断った)。項目だけを別の場所へ動かした行は、今までどおり戻せないと言う。
- 既知の制限: 実行ログから戻した項目の除外はパスで持つので、対象フォルダを移動の提案で更新すると外れ、確認の一覧にまた出る。戻した行は日時が変わるが並びは元の位置のまま。

## 圧縮・展開(段階 6、2026-09-14)

右クリックの「圧縮」「展開」のサブメニュー。コードは `Services/Archives/{ZipCompressor, ArchiveExtractor, ArchiveExtractionPlan}.swift`(書庫の共通部品)と
`Services/FileItems/FileItems+Archives.swift`、コマンドは `CreateItemsCommand`(FileCommands.swift。コピー・エイリアスと共通)、窓口は
`FileBrowserOperations.compress` / `extract`。

| 項目 | すること |
|---|---|
| 圧縮 ▸ ここに圧縮 | 選んだ項目(同じフォルダのもの)を同じフォルダの zip 1 つに。名前は 1 件ならその名前(ファイルは拡張子ごと `a.jpg.zip`。Finder と同じ)、複数ならフォルダの名前。拡張子は環境設定「圧縮ファイルの形式」(zip / cbz) |
| 圧縮 ▸ 保存先を選んで圧縮… | 同じものをフォルダ選択(NSOpenPanel)で選んだフォルダへ |
| 展開 ▸ ここに展開 | 書庫の中身を書庫と同じフォルダの直下に並べる |
| 展開 ▸ 「〈名前〉」に展開 | 書庫の名前(拡張子を 1 つ外す)のフォルダを作ってその中へ。複数なら「それぞれの名前のフォルダに展開」 |
| 展開 ▸ 展開先を選んで展開… | 選んだフォルダの直下に並べる |

- **圧縮**(`ZipCompressor`): ZIPFoundation。フォルダはフォルダごと入れる(`Book/001.jpg`)。先頭がドットの名前(`.DS_Store`・`._*`)と `Icon\r` は入れない
  (選んだ項目そのものは入れる)。エントリ名は NFC。**最上位の名前がぶつかったら書く前に断る**(`FileOperationError.duplicateArchiveEntryName`。
  Unicode の畳みで大文字小文字を同一視。2026-09-29 の監査: エイリアスを先の実体に置き換えて入れるようになり、別のフォルダの同じ名前の実体が
  並びうる。ZIPFoundation の `addEntry` は同じパスを黙って 2 つ書き、書いた後の検証はエントリの数しか見ないので、展開すると後の 1 つしか
  残らない zip が成功として置かれた)。画像・書庫・PDF・EPUB・動画は無圧縮、ほかは deflate。本来の名前へ
  直に書く(塞がっていれば `name 2.zip`。→「項目を置く手順」)。書く前に、書けるか・空き容量
  (入れるファイルの合計)を見る。読んでいる間に元が縮んだ・書き換わったら「コピー中に変更された」で止める(ZIPFoundation は短いチャンクに気づかず壊れた zip を作る)。
  中は自分で歩き、**どの深さでも読めないフォルダ・`lstat` できない項目は失敗にする**(途中で消えた項目だけ飛ばす。2 回目の監査、2026-09-14。
  `FileManager.enumerator(atPath:)` は読めないサブフォルダを黙って飛ばすので、中身の欠けた zip が成功として出来ていた)。
  **書き終えたら `fsync` し、読み取りで開き直してエントリの数を確かめる**(合わなければ消して失敗にする)(同。ZIPFoundation は `fflush` / `fclose` の結果を捨てるので、
  末尾のセントラルディレクトリ / EOCD でディスクが溢れても成功になり、壊れた zip が成功として残っていた)。
- **展開**(`ArchiveExtractor`): 読むのは既存の `ArchiveReading`(本として開くときと名前が食い違わない)。書庫の中の順番で読む(7z のソリッドを
  やり直さない)ために、`entriesInArchiveOrder()` と `readEntry(at:_:)` を足した。全部を先に開いて一覧・限度・合計の空き容量を確かめてから、
  いちばん上の名前ごとに本来の名前を取り(塞がっていれば `name 2`)、その中へ直に書く。中止・失敗なら、作ったものを全部消す。
  ファイルは `open(O_CREAT | O_EXCL | O_NOFOLLOW)` + `FileHandle.write(contentsOf:)`(投げる版。ディスクフルで落ちない ―― テストあり)。
  読むのは `readEntriesInArchiveOrder`(書庫を 1 回だけ読み通す)。rar はフォークの `forEachEntry`(→ [11](11-forked-dependencies.md))で、
  1 件ずつの `extract` だとソリッドの rar が 2 乗で遅かった(180MB・60 ファイルで 62 秒 → 2.2 秒。非ソリッドは 1.3 秒)。
  書庫の更新日時をファイル・フォルダに写す。実行権などの属性は写さない。
- **zip の日時は現地時刻**(`ZipDOSTime`、2026-09-14 の実機検証で発見): MS-DOS 形式の日時はタイムゾーンを持たない現地時刻で、Finder も Info-ZIP も
  現地時刻で書くが、ZIPFoundation 0.9.20 は読み書きとも UTC として扱う。そのままだと展開したファイルが 9 時間未来になり、作った zip は他のツールで
  9 時間前に見えた。読むとき(展開・「情報を見る」)も書くとき(圧縮)もずらす。本の書き出し(CbzExporter / EpubExporter)とコレクション表紙の zip(ShelfCoverArchive)も、書き出す時刻をずらして渡す(2026-09-14、→ [08](08-export-and-import.md))。
- 圧縮の中の並びは、要素ごとの名前順(列挙はディスク上の順なので、毎回同じにする)。
- **捨てるエントリ**(`ArchiveExtractionPlan`。純粋関数): 絶対パス(`/`・`\`・`C:`)、要素に `..`(`/` と `\` の両方で区切って見る)、NUL・制御文字、
  255 バイトを超える要素・PATH_MAX を超えるパス(= 入れ子の段数の上限。2 回目の監査で、3000 段のエントリ 1 つの zip が名前決めの再帰で
  スタックを溢れさせアプリごと落ちた。名前決めもループにした)、記号リンク(見分けられるのは zip だけ)。これらは報告に「書庫: パス: 理由」で並ぶ(展開そのものは済む)。
  `__MACOSX/` と `._*` は黙って外す。暗号化された rar は「パスワードで保護されています」、分割された rar は「分割されています」で断る
  (zip・7z の暗号化は見分けられず、「読めませんでした」になる)。
- **書庫の中の名前の衝突**: ファイルどうし・ファイルとフォルダは後のほうを `name 2`、大文字小文字だけ違うフォルダはまとめる、まったく同じパス
  (Swift の文字列として等しい = 正規化違いも含む)の 2 つ目は捨てる。reader も同じパスでは先のエントリを読む(zip だけ後のもので上書きしていて、
  1 つ目の名前に 2 つ目の中身が書かれていた。2026-09-14 の監査)。**展開先の既存の項目との衝突は尋ねずに `name 2`**(Finder と同じ)。
- **限度**(伸長爆弾よけ、`ArchiveExtractionLimits`): ファイル 10 万個・合計 20GB・圧縮比 1,000 倍(合計 100MB 以下なら問わない)。
  始める前に索引の宣言で、書いている最中に実際に書いた量で見る。宣言サイズの合計は飽和加算。
- **取り消し**: 作った zip / 置いた項目(「〈名前〉に展開」は作ったフォルダ 1 つ)をゴミ箱へ。`FileIdentity` が変わっていたら触らない。
  複数の書庫は全体で 1 回の取り消し。1 冊が開けなくても残りは続け、失敗は報告に並ぶ。
- **「保存先を選んで…」を NSSavePanel にしなかった理由**: 保存パネルで選んだ場所にはそのファイル 1 つぶんの許可しか付かず、名前が
  塞がっていたときに `name 2` で作れない。フォルダを選べば中へ書く許可が付く。
- **既知の制限**: rar・7z の記号リンクは
  中身の短いファイルとして展開される。進捗の件数はファイルの数(書庫が複数でも通しで数える)。

## エイリアスを作成(2026-10-01、利用者の要望「Finder に合わせて」)

右クリック(一覧のファイル・フォルダ、2026-10-04 からツリーの行も。空きスペースには出さない)とファイルメニューの ⌃⌘A。選んだ項目のそれぞれの**隣に**
Finder のエイリアスを作り、作ったものを選ぶ(Finder と同じく名前の編集は始めない)。取り消しは作ったエイリアスをゴミ箱へ
(`CreateItemsCommand`。圧縮の取り消しと同じく、作ったそのものでなくなった項目には触らない)。淡色の条件は `canMakeAlias`: 圧縮と同じく
同じフォルダの項目だけ・ボリュームそのものは除く・読み取り専用モードと読めていない表示中のフォルダでは淡色。**元の項目は変えないので、
ビューアで開いている本でも作れる。**

- **中身**は `URL.writeBookmarkData`(`bookmarkData(options: .suitableForBookmarkFile)`)。Finder が作るものと種類・作成者・フラグが同じになる
  (`alis` / フォルダ `fdrp` / アプリ `fapa`、作成者 `MACS`。使い捨てのボリュームで `GetFileInfo` を並べて比べた)。サンドボックスの
  テストホストから書けることも確かめてある(`FileBrowserOperationsTests`)。
- **名前は Finder の付け方を写したもの**(`FinderAliasName`。規則と実測は型コメント、期待値は `FinderAliasNameTests`)。使い捨ての APFS
  ボリュームに合成名の項目を置き、AppleScript の `make new alias file` で Finder に作らせて読んだ(macOS 27・日本語)。要点: 基は見えている名前
  (`photo.jpg` → `photo.jpgのエイリアス`、拡張子を隠した項目・アプリは拡張子無し)、番号は末尾に 2 から最初の空き、UTF-16 で 255 を超えれば
  基を削って言葉は残す。`FileNameValidation.nextAvailableName` は `.` の後ろを拡張子とみなして `photo 2.jpgのエイリアス` にするので使わない。
- **言葉は Finder の言語**(OS の言語の並びから Finder の持つ言語を `Bundle.preferredLocalizations` で選ぶ。全体の `AppleLanguages` を
  `CFPreferencesCopyValue(kCFPreferencesAnyApplication)` で読む ―― アプリ自身の `AppleLanguages` は表示言語の設定で書き換わるので見ない)。
  言葉の表は Finder.app の `LocalizableMerged.strings` の `N3_V1`(macOS 27)を写したもので、実行時に Finder の資源は読まない。
- **上書きしない**: `writeBookmarkData` は宛先のファイルを黙って置き換えるので、先に「在れば失敗する」作り方で
  自分のファイルを作って名前を取り、そこへ書く。塞がっていれば次の番号で試す(圧縮と同じ)。2026-12-26 までは隠した一時ファイルへ書いてから改名していた。
- 実測で分かったこと: AppleScript で作らせた直後に端末から消した名前は、Finder の側では塞がったままとして数えられた(`… 5` になった)。
  Finder の一覧の写しが古かったためとみて、新しいフォルダで測り直した結果を規則にした。
- 実機(Debug ビルド、使い捨てボリューム、2026-10-01): 右クリックのファイル・フォルダの両方に出ること、⌃⌘A で `photo-a.pngのエイリアス` が
  でき選ばれること(種類「エイリアス」、アイコン表示で矢印のバッジ)、編集メニューが「エイリアスを作成を取り消す」になり ⌘Z で消えること、
  同じ項目の 2 回目が ` 2` になること、フォルダのエイリアスが `fdrp` になることを確かめた。クイックルックは、選択の外の項目の右クリックで
  その項目が選ばれて出ること(リスト・アイコンとも)、出ている間の右クリックで閉じずに切り替わること、⌘Y がパネルがキーのときも閉じ、
  ツリーに焦点があっても開くことを確かめた。
- 測っていないこと: Finder のメニューの「エイリアスを作成」そのもの(画面を動かさないよう AppleScript で作らせた。言葉は同じ `N3_V1`)、
  英語など日本語以外の Finder での番号の付き方、Finder の言語をアプリごとに変えている場合、名前の付いたシステムのフォルダ(`localizedName` は
  このアプリの言語で返る)。

## サムネイル(段階 7a・7b、2026-09-14)

アイコン表示のセルに、本・画像・画像を直接持つフォルダ・動画の**中の絵**を出す(リストとツリーは種類のアイコンのまま。ユーザーの判断。
アプリケーションのアイコンだけはリストにも出す ―― 下の「アプリケーションのアイコン」)。
コードは `Services/FileBrowserThumbnails/{BookThumbnailer, FileBrowserThumbnailDiskCache, FileBrowserThumbnailProvider}.swift` と
`Views/FileBrowser/FileBrowserIconView.swift` の `FileBrowserIconItem` / `FileBrowserIconCellView`。動画(7b)は同じフォルダの `VideoThumbnailer` / `RetaggedHEVCThumbnailLoader` /
`MediaContainerSniffer` / `MatroskaDimensionReader` / `FileBrowserVideoThumbnailWarmer`(下の「動画」)。

- **どこから持ってくるか**(決定事項 Q5): コレクションに登録済みで表紙ができている本は**その表紙**(`CollectionCoverStore` の JPEG。本は読まない)。
  次に、**コレクション表紙を指定してある本**(メタデータの編集で。登録していない本でも指定できる。2026-09-14、ユーザー要望 ―― 同じ本の表紙の絵が
  アプリの中に 2 種類あるのを避ける): 画像の指定は保管庫(`CollectionCoverSourceStore`)の画像をそのまま(本は読まない。ディスクキャッシュにも
  入れない)、本の中のページの指定は `CoverImageResolver` でそのページを作り、鍵に `variant = "shelfPage:<ページのキー>"` を足してディスクキャッシュへ
  (本を丸ごと読むので重いが、指定した本だけ。**登録済みの本では作らない** ―― 抽出役がすぐ同じ絵を作るので、それまでは先頭の絵で待つ)。
  どれも無ければディスクキャッシュ、それも無ければ作ってキャッシュへ。表紙の有無は `CollectionStore.items(forBookID: entry.id)`(bookID = パス)、
  指定は `LayoutStore` の `shelfCover*` の列で引き、`CollectionStore.revision` が進んだとき・絵にしたことのある本の指定が `.layoutDataDidChange` で
  変わったとき(`shelfSignatures` と比べる)に提供役の `revision` を進めてセルに頼み直させる(メモリにあれば即座に返る)。
- **作り方**(`BookThumbnailer`。本を丸ごと開かない ―― `BookLoader.load` はアイコン表示には重すぎる):

  | 種類 | 読むもの |
  |---|---|
  | 画像 | そのファイルを ImageIO で縮小(`ImageDecoder.decode(fileAt:)`。画素数の上限は本と同じ。**間引いて読めない形式**(`subsamplingTypeIdentifiers` = JPEG・PNG・TIFF・HEIC・HEIF 以外。無圧縮の BMP など)は 3200 万画素まで ―― 16000² の BMP の縮小は約 2GB を確保した。2 回目の監査 24) |
  | zip / cbz / rar / cbr / 7z / cb7 | 索引(`listFilePaths`)から `isExcludedArchiveEntry` を外した画像のうち**正準順の先頭** 1 件。64MB まで(宣言サイズと、`readEntry` で伸長しながら数えた量の両方)。rar / 7z は**書庫の順でその前にあるファイルの宣言サイズの合計が 256MB を超えたら作らない**(ソリッドでは前を全部伸長する。`readsTooMuchBefore`。非ソリッドかは見分けない)。7z は**ストリーミングできないブロック(BCJ2 など)を丸ごと伸長してよい上限を 64MB に**する(フォークの `Archive.maxWholeBlockBytes`。800MB のブロックを持つ 143KB の cb7 で 845MB を確保した。2 回目の監査 20・21) |
  | EPUB | `EpubStructureResolver` の spine の先頭(`maxPages: 1` で残りの XHTML を読まない) |
  | PDF | 1 ページ目を白地に描く(/Rotate を反映) |
  | フォルダ | **直下の**画像のうち正準順の先頭(`readdir`。`.` で始まる名前・`UF_HIDDEN`・記号リンクは数えない) |

  並べ方と除外が本を開くときと同じなので、並べ替えていない本なら 1 ページ目と同じ絵になる(`FileBrowserThumbnailTests` が台帳の全書庫で
  確かめる)。**違いうるのは**、書庫の中の書庫・PDF・EPUB が先頭に来る本(入れ子は開かない。直下に画像が無ければ絵を出さない)と、
  サブフォルダの中の画像が先に並ぶ・サブフォルダにだけ画像を持つフォルダの本。パッケージ・記号リンク・ボリュームは作らない。
- **フォルダの中を読まない場所**: ネットワーク越しのボリューム(セルの数だけ往復する)と TCC の保護下の場所(`DirectoryProbe.protectedPrefixes`。
  ホームフォルダを開いただけで「デスクトップ」の中を読むと確認が出る)。ただしデスクトップ・書類・ダウンロードの**中を見ている**ときの、同じ場所の中の
  フォルダは読む(許可は場所ごとに済んでいる。`categoryProtectedPrefixes`)。`~/Library` の他のアプリのデータは中を見ていても読まない。
  ファイル(本・画像)はいま読めているフォルダの直下なので、場所を問わず作る。
- **実体が手元に無いファイルは作らない**(2026-09-14 の監査。以前は動画だけが見ていた): 項目そのもの・フォルダの中の先頭の画像が `SF_DATALESS` なら
  作らず、「作れなかった」とも覚えない(`BookThumbnailer.Outcome.notDownloaded`)。さらに読み取り全体を
  窓口の `FileAccess.withoutDownloading`(`setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, …_OFF)`、終われば元の方針へ戻す)で包むので、
  確かめた後に追い出された・EPUB の中から辿った、などの取りこぼしも読み取りの失敗になるだけでダウンロードは起きない。
  **本物の追い出されたファイルでは確かめていない**(テストで作れない。方針がサンドボックスの中で掛かり、戻ることだけをテストで見ている)。
- **PDF の箱**は `CGRect.hasUsablePDFPageSize`(有限・正・1 辺 1,000 万 pt 未満)を通ったものだけ使う(巨大な箱で `Int(_:)` がトラップした。本の表示の `PageLoader` も同じ)。
- **見せ方**: 本・画像は枠(アイコンの大きさの正方形)に収め、薄い影を付ける(白いページが明るい面に溶けないように。絵なので輪郭は掛けない)。
  フォルダは**フォルダのアイコンの上に絵を小さく重ねる**(絵だけだと画像ファイルと見分けがつかない)。絵ができるまでは種類のアイコン。
  持っている絵は新しい絵が届くまで手放さない(大きさを変えて点滅しない)。
- **ディスクキャッシュ**(`FileBrowserThumbnailDiskCache`): `Caches/<bundle id>/FileBrowserThumbnails/`、長辺 512px の JPEG(品質 0.8、
  透明な地は白で塗る)。鍵は **ボリューム(`VolumeTable.volumeIdentifier`)+ inode + 更新日時(ns)+ サイズ + 作り方の世代**の SHA-256
  (名前を変えた・移した項目は作り直さない。差し替えた・inode が使い回された項目に古い絵を出さない)。**既定 ON、上限 200MB**
  (ページサムネイルと既定が逆なのはユーザーの判断。代わりに環境設定「キャッシュ」に ON/OFF・上限・使用量・削除を並べ、リソースモニタの
  「ディスク」にも出す)。刈り込みと OFF での削除は `ThumbnailDiskCache` と同じ規則・同じ関数。「すべてのデータを削除」でも消える。
- **メモリ**(`FileBrowserThumbnailProvider`、アプリで 1 つ): 復号した絵は `PagePixelCache`(96MB)に**大きさの段ごと**(長辺 128 / 256 / 512px。
  表示の大きさの 2 倍を超えるいちばん小さい段)。アイコンの大きさは 48〜450pt(上限はコレクションの中のカバーの最大 300×450pt と同じ見た目。
  2026-09-16)で、256pt を超えると 512px を引き伸ばす ―― カバーの側も最大付近では 768px を引き伸ばしているので、アイコンのためだけに大きい段は足さない(ユーザーの判断)。セルは使い捨ての CGImage を持ち、`LazyCellImageBudget`(64MB)で数えてグリッドを作り直す
  (**名前を編集している間は作り直さない** ―― 欄が作り直されると焦点が外れて確定してしまう。終わってから作り直す)。
- **並べ方**: 作る仕事は同時 4 件、待っている仕事は**後から頼まれたものから**(スクロールで画面に入ったセルが先)。同じ絵は 1 件にまとめ、
  頼んだセルが全部いなくなった仕事は始まる前なら捨てる。読み取りは `FileSystem` の上(応答しない共有で協調プールを塞がない)。
  作れなかった絵(画像の無い書庫・壊れたファイル)はこの起動の間は覚えて作り直さない(鍵に更新日時とサイズを含むので、中身が変われば試し直す)。
- **頼み直すのは出どころが変わったセルだけ**(2026-09-25 の監査)。提供役の `revision` は「どれかの表紙が変わった」という全体の合図なので、
  それだけで見えている全セル(全ウインドウ)が頼み直し・CGImage を作り直し・描き直していた(表紙の抽出中は 1 冊ごと)。今はセルが
  `sourceKey(for:kind:)`(どこから持ってくるか ―― 表紙の JPEG・指定した画像・ページ・ディスクキャッシュの鍵 ―― と、メモリを捨てた世代)を
  鍵に持ち、`revision` が進んだときは見えているセルの鍵だけ比べる(`FileBrowserIconView` の `syncWithState(refreshingThumbnails:)`)。スマートライブラリの
  表紙のセルも同じ鍵を使う。ファイルブラウザとスマートライブラリの両方を OFF にすると、提供役のメモリ(最大 96MB)を手放す。

### アプリケーションのアイコン(2026-09-14、ユーザー要望)

アプリケーションフォルダを開いてもアプリがすべて同じ汎用のアイコンで、見分けがつかなかった。`.app`(パッケージで記号リンクでないもの。名前だけで決める。
`BookThumbnailer.Kind.application`)は、そのアプリのアイコンを `NSWorkspace.icon(forFile:)` で取り、**FileSystem の上で**決まった画素数へ描き写してから
(`FileBrowserSystemIcon.render`。`NSImage` は描くときに遅れて中を読むので、画素にしてから持ち帰る)出す。

- アイコン表示: 提供役の段(128 / 256 / 512px)で作り、メモリの LRU に入れる。ディスクキャッシュには入れない(LaunchServices が覚えていて速く、
  アプリを入れ替えたときに古い絵を残さない)。ページ用の影は付けない。
- リスト表示: 行の 16pt(32px)を `FileBrowserListSystemIcons` が覚え、まず種類のアイコンを出して、読み終わったら見えている行だけ差し替える。
- 読む場所: バンドルの中を読むので、フォルダの絵と同じくネットワーク越しと TCC の保護下の場所では読まない(`FileBrowserThumbnailProvider.kind(for:...)` →
  `DirectoryProbe.mayReadUnentered`)。ツリーはフォルダだけなので関係しない。

### 記号リンクとエイリアスのアイコン(2026-09-29、ユーザー要望)

記号リンクと Finder のエイリアスは自分の名前に拡張子が無いことが多く、種類だけで引くアイコンでは**白紙の書類**だった。Finder の「情報を見る」と
同じく、**先の項目のアイコンに矢印のバッジを重ねたもの**を出す(`BookThumbnailer.Kind.alias`。一覧は `isAliasFileKey` も先読みして
`FileBrowserEntry.isAliasFile` に持つ。OS は記号リンクにも true を返す)。リストは `FileBrowserListSystemIcons`(先のアイコン+バッジを
32px に焼く。直接置かれた本もリストでは種類のアイコンなので、先が本でも同じ)。**アイコン表示は先の項目そのものと同じ絵**(ユーザーの要望
2026-09-29: 登録済みの本なら本棚と同じ表紙、未登録なら 1 ページ目、画像・画像フォルダ・動画も直接置かれたときと同じ。アプリ・その他の
ファイル・無い先は先のアイコン)。

- **提供役の流れ**(`FileBrowserThumbnailProvider.thumbnail`): 先を決める(`FileBrowserLinkResolver.backgroundTargetInfo`。下の規則。
  仕事の枠の**外**で ―― 枠の中で先の仕事を待つと、枠がリンクの仕事で埋まったとき先の仕事が始まれず止まる)→ 先の種類を、先が直接並んで
  いるときと同じ規則で決める(`kind(for:)`)→ 中の絵になる種類なら**先の項目として** `thumbnail(for:)` を頼む。出どころ(コレクションの
  表紙・表紙の指定・1 ページ目)、メモリとディスクのキャッシュ、失敗の記憶、同じ絵の束ねが先の項目と共有され、同じ本が直接並ぶ場所と
  作り直さない。それ以外と、中の絵が作れなかった先(画像の無いフォルダ・壊れた本 ―― 直接置かれたフォルダは自分の種類のアイコンで済むが、
  リンクの自分の種類は白紙)は、リンク自身の鍵で先のアイコン(`.item(先, .application)`。`AliasTarget.drawsIcon`)。
- 解いた先は `aliasTargets`(リンクの項目の鍵 → 先の行と種類)に控え、`cachedThumbnail`(ホームへ戻った最初のフレーム)と `sourceKey`
  (先の表紙ができた・変わったら頼み直す。`alias|` + 先の鍵)が読む。頼むたびに解き直して上書きするので、先が入れ替わっても次の頼みで直る。
  ただしリンク自身の更新日時は先が変わっても動かないので、**セルは一覧を読み直すたびにリンクの絵を頼み直す**(`contentKey` に
  一覧の `revision`。変わっていなければ提供役がメモリの絵を返すだけ。レビュー 2026-09-29)。セルのメモリの近道(`cachedThumbnail`)は
  リンクでは「描くだけ」で、頼みは続ける(2026-10-04 の監査 FBU-3 ―― 近道で return して解き直しに届かず、消えた・入れ替わった先の
  絵が残った)。`releaseMemory` で忘れる。
- 先がさらにエイリアスのファイルなら追う(`FileBrowserLinkResolver` が `maxAliasHops` = 8 段まで。輪は諦める)。記号リンクの鎖は `followSymbolicLinks`。
- **矢印のバッジはセルが重ねる**(`FileBrowserIconCellView`。絵に焼き込むと先と共有できない)。絵の描き方は `thumbnailKind` = 先の種類
  (`aliasTargetKind`): 本・画像ならページの影、画像フォルダなら**フォルダのアイコン**の上(リンク自身の種類のアイコンは白紙なので使わない)、
  アプリ・その他は影無し。読み終わるまで・断られたときは種類のアイコン(バッジ込み、下記)。

- **先の決め方**(`FileBrowserLinkResolver`。FileSystem の上)。2026-09-29 の実測: `NSWorkspace.icon(forFile:)` に記号リンクのパスを渡すと
  先のアイコン+バッジになるが、Finder が作ったエイリアスは先がフォルダ・アプリのときしか解かれず、先がファイルなら白紙+バッジのまま
  (エイリアス自身の名前で種類を引く)。そこでどちらも先のパスを**自分で、先に触らずに**決める ―― 記号リンクは `readlink` の値を字面で
  絶対パスにする(`symbolicLinkTarget`。`standardizingPath` は `..` を実体で解こうとして先に触る)、エイリアスはブックマークデータに
  記録されたパスを読む(`URL.resourceValues(forKeys:fromBookmarkData:)`)。記録されたパスに何も無いときだけブックマークを解く
  (`.withoutUI` + `.withoutMounting`。同じボリュームの中をファイル ID で追う)。
- **先を読んでよいか**は、フォルダの絵・アプリのアイコンと同じ規則 `DirectoryProbe.mayReadUnentered`(ネットワーク越し・TCC の保護下は
  読まない。デスクトップ・書類・ダウンロードの中は、同じ場所の中を見ているときだけ)に、**繋がっていないボリューム**(`/Volumes/<名前>` が
  マウント表に無い。触ると自動マウントや 30 秒の待ちになりうる)を足したもの。「見ているフォルダ」はセルが `kind(for:)` に渡したのと同じ
  `displayedFolder`(提供役へ `currentFolder:` で渡す。「コンピュータ」では nil なので保護下の先は読まない)。リンク自身が
  ネットワーク越しなら `readlink` もしない(`kind(for:)` が nil)。
- **途中の記号リンクも追う**(`followSymbolicLinks`。レビュー 2026-09-29): 先のパスを段ごとに、上の規則で確かめてから lstat し、
  記号リンクなら先(字面)に差し替えて先頭からやり直す(32 段まで。ループは諦める)。字面だけで見ると `~/nas → /Volumes/NAS` のような
  ローカルのリンクを経由する先を「ローカル」と読み違え、`icon(forFile:)` が応答しない共有で待った。確かめる前に触る段は無い。
  無い段に着いたら残りは字面のまま(先が無いだけ。`icon(forFile:)` は白紙を返す)。
- **断ったものは失敗として覚えない**(`AliasIconOutcome.refused` / `.unresolved` と `.unavailable` の区別): 提供役の `failedKeys` にも
  リストの `failed` にも入れない。後で共有が繋がる・利用者がその場所に入ることがある。ただし**場所の規則で断った**ものは、リストの
  アイコンも提供役も、見ているフォルダごとに覚えてボリュームの着脱で忘れる(`FileBrowserListSystemIcons.refused` /
  `FileBrowserThumbnailProvider.refusedAliasKeys`。2026-09-29 の監査: 覚えないと共有を指すリンクの行・セルが作り直されるたびにリンクを
  読み直した)。**先が決められない**もの(壊れたエイリアス・記号リンクの輪。`FileBrowserLinkResolver.Outcome.unresolvable`)は覚えない
  ―― 先が戻れば決まる(レビュー 2026-09-29)。
- **セルの絵の先の解決は束ねる**(`FileBrowserThumbnailProvider.thumbnail`。2026-09-29 の監査): 同じリンクを待つセルは 1 つの
  頼みにまとめ、溜まった頼みを新しいものから 8 件ずつ 1 本の FileSystem で解く(以前はセルごとに FileSystem のスレッドが立った)。取り消された
  セルは待たずに nil で戻り、誰も待たない頼みは渡さない。仕事の枠(`Job`)の外に置く理由は `FileBrowserThumbnailProvider.thumbnail` のコメント。バッジの icns は
  1 度だけ読む(`aliasBadgeData`)。
- **バッジ**は公開 API に無いので CoreTypes の `AliasBadgeIcon.icns`(システムのバンドルの中の 1 ファイル)を読む
  (`FileBrowserSystemIcon.aliasBadge`。Icon Services の `kAliasBadgeIcon` を `icon(forFileType:)` で引くと、バッジではなく矢印だけの
  大きな絵が返った)。無ければ先のアイコンだけ。
- **読み終わるまで・先を読まない場所**では、種類のアイコン(リンク自身の名前の拡張子。無ければ白紙)にバッジを重ねたものを出す
  (`FileBrowserIconProvider.aliasIcon`。バッジは起動中 1 回だけ読む)。「種類だけで引く」約束の唯一の例外で、触るのはシステムの絵 1 枚。
- 先が無い(壊れたリンク)ときは LaunchServices が返す白紙+バッジ(Finder と同じ)。記号リンクの `.app` も `.alias`(先のアプリのアイコン+バッジ)。
- **サンドボックスの許可が無い先**(許可したフォルダの外の実体)は中を読めず、先の絵は作れない(先の項目の失敗として覚える)。種類のアイコン
  +バッジのまま。これは避けられない制限として CHANGELOG に書いた(ユーザー了解 2026-09-29)。

### 記号リンクとエイリアスの先(開く・判定・ドロップ。2026-09-29)

2026-09-29 の洗い出しで、記号リンクは開くときだけ `resolvingSymlinksInPath` で解き、エイリアスはどこでも解かれていなかった(Finder が
作った「x.cbz」というエイリアスを本として読もうとして失敗する、先がアプリのリンクを開くとバンドルの中へ移動する、フォルダへのリンクは
「新規タブで開く」もドロップ先も淡色、「このアプリケーションで開く」はリンク自身の名前の種類、種類の列は同じ拡張子の実体とリンクで
先に出た方の種類が付く)。**Finder と同じく、リンクは先の項目として扱う**:

- **先の解決は 1 か所** `FileBrowserLinkResolver`(アイコン・クイックルックの `background…` = 触ってよい場所だけ、利用者の操作の
  `opening…` = どこへでも。決め方は型コメントと上の「記号リンクとエイリアスのアイコン」)。
- **一覧の先の控え** `FileBrowserState.linkTargets`: 読み直すたび(`apply`。**一覧が同じでも**)、リンクの項目の先を FileSystem で解いて
  (`background…`、2000 件まで。解き終わるまでは前の控えを使い、解けなければ前の控えも捨てる)控える。控えの鍵はリンク自身のパスと
  更新日時で、先が動いても消えても変わらないので、以前の「解けている鍵は残す」では、同じフォルダに居続ける間 Finder で先を動かしても
  古い先が残り、消えた先へ移ろうとして無関係な祖先のフォルダが出た・古い先へ落とそうとした(2026-10-04、監査 FBU-2)。**リンク自身がネットワーク越しのボリュームにあれば解かない**(2026-09-29 の監査: 先の場所は
  段ごとに確かめるが、リンク自身の readlink とエイリアスファイルの読み取りはその前で、共有上のフォルダではリンクの数だけ往復していた。
  絵・アイコンと同じ規則)。`target(of:)` / `effective(_:)` が返す**先の項目の行**(`Target.entry`: 先の URL・フォルダか・
  パッケージか・大きさ・更新日時)を、淡色の判定と操作の相手に使う。メニューの判定は同期なので、その場で解かずに控えを読む。
  解けていない(断られた・まだ)リンクは自分自身として扱われる。
- **開く**(`FileBrowserActions.openLink`): **控えは使わず**、いつも場所を選ばずに `openingTargetInfo` で解いてから(解いた先は控えにも
  入れる。監査 FBU-2)。先がフォルダなら `openFolder`(画像フォルダの開き方の設定・右クリックの反対の動作もそのまま)、本なら
  `BookOpening.open`、それ以外(アプリを含む)は `NSWorkspace.open`。先が無い・stat できないときはリンク自身を `NSWorkspace.open` へ
  渡す(先が本当に無ければ LaunchServices が Finder と同じ「元の項目が見つかりません」を出す。2026-09-29 のレビューまでは鳴らすだけ
  だった)。複数の「開く」はリンクを含むと淡色(フォルダと同じ)。
- **先で見る判定**: 新規タブ/ウインドウ(`canOpenInNewWindow` / `open(_:in:)`)、コレクション・メタデータ・書き出し・スマート
  コレクションの対象(`canUseAsBooks` / `resolveBook` / URL は先)、展開(`canExtract`。書庫は先、**展開先はリンクのあるフォルダ** ――
  `FileBrowserOperations.extract(_:archives:)`)、「このアプリケーションで開く」(候補は先の種類、渡すのも先。「常に…」の拡張属性も先に書く
  ―― 開くとき先を渡すので、先に無いと効かない)、ドロップ先(リスト・アイコン表示とも `dropFolder(at:)`: フォルダへの
  リンクの上に落とすと先のフォルダへ)。
- **先で見ない**もの(Finder と同じ): コピー・カット・ペースト・ドラッグ(リンクを運ぶ)、ゴミ箱・すぐに削除・名前の変更・一括リネーム・
  パス名をコピー・Finder で表示・情報を見る、一覧の日付・サイズ・隠し属性、「フォルダを上に」(ファイルの側)。記号リンクの圧縮も同じ
  (下記)。
- **圧縮**(2026-09-29 の実測と決定): Finder の「ファイル ▸ 圧縮」を AX で押して `zipinfo` で見ると、Finder は記号リンクを(ファイルへの
  ものもフォルダへのものも)**記号リンクのまま**入れる ―― `ZipCompressor` と同じで差異なし。エイリアスは Finder ではエイリアスのファイル自体+
  `__MACOSX/._名前`(AppleDouble: FinderInfo)で入り、展開で戻す。エイリアスであることは FinderInfo の旗(`kIsAlias`)で決まり、`._` を
  捨てて展開すると `isAliasFile` が false になって「ComicBook Zip」に見える壊れたファイルになる(実測)。`ZipCompressor` は拡張属性を入れず
  `ArchiveExtractor` は `__MACOSX` を捨てる(展開側は意図した設計、圧縮側は未対応)ので、Finder と同じにしても展開後は壊れる。
  **そこでこのアプリは、選んだ Finder のエイリアスを圧縮するとき先の実体を入れる**(ユーザーの判断: Finder と違うことは許容)。
  `FileBrowserActions.compress` が `isFinderAlias` の項目を `effective` の先に置き換え(同じ実体を指す複数のエイリアスは 1 つに)、
  `FileBrowserOperations.compress(_:items:)` へ渡す。zip の置き場所と「同じフォルダ」の検査は選んだ項目で、zip の名前は 1 つなら入れる
  ものの名前(= 先の名前)、複数なら選んだ項目のフォルダの名前。解けていないエイリアス(読まない場所の先・無い先)はファイル自体。
  フォルダの中のエイリアス(選んだフォルダを圧縮したときの中身)はファイルのまま(拡張属性を運ばない性質はそのまま)。
- **種類の列**は「エイリアス」(`FileBrowserListing.typeDescription` の鍵にリンクかどうかを含める)。
- `FileBrowserIntegrationTests.linksActAsTheirTargets` / `FileBrowserListingTests.kindOfLinksIsNotSharedWithRealFiles`。

### 動画(段階 7b、2026-09-14)

qooLibrary の実装(`VideoThumbnailLoading` ほか)を写した。実測の経緯はそちらと検討メモ §6.2。

- **対象**: 名前の型が `UTType.movie` に準拠するファイル(`VideoThumbnailer.isVideoFile`)。**入っているアプリに左右される**(mkv は
  mkv を扱うアプリがあるときだけ動画になる ―― 無ければどのみち絵は作れない)。環境設定「ファイルブラウザ」の**「動画のサムネイルを生成」**
  (`fileBrowserVideoThumbnailsEnabled`、既定 ON)で、アイコン表示の絵と下の先に作る役の**両方**を切り替える(1 行にまとめたのはユーザーの判断)。
  提供役がこの値を `includesVideo` として写して配る ―― アイコン表示に `AppPreferences` を観測させると、どの設定が変わってもグリッド全体の
  body が作り直されるため。
- **作り方**(`CompositeVideoThumbnailLoader`、上から順に、できたところで止まる):
  1. `QuickLookVideoThumbnailLoader`: `QLThumbnailGenerator`(`.thumbnail`、長辺 512)。頼む手順はホームのインスペクタと共通の `QuickLookThumbnail.generate`:
     完了・8 秒の期限(`FileSystem.withDeadline`)・取り消しのうち最初の 1 つで戻り、残った頼みは `cancel` する。
     先頭 16 バイトで実体を見て(`MediaContainerSniffer`)、**拡張子と食い違うときだけ** `Request.contentType` にシステムの具体的な型を渡す
     (`.mp4` を名乗る mkv、`.mkv` を名乗る mp4。`UTType(filenameExtension:)` は未知の拡張子にも `dyn.` の型を返すので `.movie` 準拠で弾く)。
     要求の大きさは**表示の縦横比**に合わせる(下の「縦横比」)。
  2. `RetaggedHEVCThumbnailLoader`: **`hev1` の HEVC**(AVFoundation が入口で断り、QuickLook も Finder も作れない。ffmpeg の libx265 の
     既定)。素通しの `AVAssetReaderTrackOutput` でキーフレームを取り出し、format description の subtype だけ `hvc1` にして
     `VTDecompressionSession` で復号する。対象外のファイルはトラックの情報を読むだけで nil。これも 8 秒の期限(`FileSystem.withDeadline`)。
- **縦横比**(2026-09-29、ユーザー要望): QLMedia は絵を**要求した大きさへそのまま引き伸ばして**返す。QLMedia の入った機では mp4 / mov を
  含む**すべての動画**の絵を QLMedia が作る(実測: 640×360 の動画 37 本 ―― mp4・mov・m4v・3gp・mkv・webm・avi・wmv・flv・ts・mpg・vob・
  ogv・rm・dv ―― に正方形を頼むと、どれも中の円が 0.56 倍の楕円になった)。以前は実体が Matroska のときだけ縦横比を合わせていたので、
  ほかの形式は正方形に伸びていた。
  - **表示の縦横**(画素の縦横比と回転を掛けた後)を `VideoDimensionReader.probe` が形式ごとに読む。先頭 16 バイトの判定
    (`MediaContainerSniffer`。Ogg と RealMedia を足した)で読み方を選ぶ:

    | 実体 | 読み方 |
    |---|---|
    | Matroska / WebM | `MatroskaDimensionReader`(先頭 8MB の EBML)。`DisplayWidth` / `DisplayHeight` があればそれ(単位が「不明」なら画素数) |
    | AVI | `avih`(無ければ映像の `strf`)+ `vprp` の縦横比 |
    | ASF(wmv) | 映像の Stream Properties Object + Metadata Object の `AspectRatioX` / `Y` |
    | FLV | 先頭のスクリプトタグ `onMetaData` の `width` / `height` |
    | Ogg | Theora の識別ヘッダ(`PICW` / `PICH` と `PARN` / `PARD`) |
    | RealMedia | 映像の `MDPR` の型ごとのデータ(`VIDO`) |
    | mp4 / mov / m4v / 3gp と、署名で見分けないもの(ts / mpg / vob / dv など) | AVFoundation(format description の表示の寸法 → `preferredTransform`)。応答しなければ 30 秒(`FileSystem.withDeadline`) |

    AVI〜RealMedia は `VideoContainerDimensionReader`(先頭 1MB のヘッダだけ。値は信用せず、範囲を確かめてから読む)。AVFoundation は形式を
    拡張子から決めるので、実体が mp4 で別の拡張子を名乗るファイルには MIME 型を渡す。MPEG-2 の ts は `naturalSize` に画素の縦横比が
    入らない(720×480。表示は 872×480)ので format description の側を先に使う。回転の指定は QLMedia も絵に掛ける(mp4。mkv のものは掛けない)。
  - **頼む大きさ**は長辺 512、比は表示の縦横(`VideoThumbnailAspect.requestSize`)。縦横が読めない・短い辺が 32 を割る(QLMedia の
    `QLThumbnailMinimumDimension`)なら今までどおり正方形。
  - **返ってきた絵の比が表示の比と 3% 以上違えば、表示の比へ縮め直す**(`VideoThumbnailAspect.corrected`)。QuickLook は作った絵を覚えていて、
    **同じ長辺の要求には前の絵を返す**(実測: 512×512 で作った後に 512×288 を頼むと前の伸びた 512×512 が返り、511×288 なら作り直された)。
    以前のこのアプリが正方形で頼んだ動画がどれもこれに当たる。QLMedia の絵は動画の全体を伸ばしたものなので、縮め直せば元の見た目に戻る。
  - **ディスクキャッシュの鍵に作り方の世代を足した**(`FileBrowserThumbnailKey.ofVideo` / `VideoThumbnailer.cacheVariant`)。以前の伸びた絵は
    当たらなくなり、刈り込みで消える。本・画像の絵まで作り直させないよう、鍵全体の世代は上げていない。
  - **読めないもの**(正方形で頼む): MXF、HEVC の ts、`onMetaData` の無い FLV、Theora 以外の Ogg、画素の縦横比を映像のビットストリームの
    中にだけ持つもの(MPEG-4 Part 2 の AVI で `vprp` の無いものなど。画素数の比になる)。このうち MXF と H.264 / HEVC の ts は、この機では
    QLMedia が絵を作れなかった(102)。
- **mkv**: OS の標準では作れず、**動く QuickLook 拡張があれば出る**(qooLibrary の比較で採用できたのは QLMedia。QLVideo 3.x は拡張点が無く、
  QLCodec-mkv は同時に頼むと絵が入れ替わり上下も逆)。拡張が無ければ種類のアイコンのまま。
- **提供役での扱い**: 本と同じディスクキャッシュ・同じ鍵・同じ同時 4 件。コレクションの表紙は探さない。**実体が手元に無いファイル**
  (`SF_DATALESS`。iCloud などに追い出されたもの)は作らない ―― QuickLook が読むと頼まれていないダウンロードが始まる。こちらは
  「作れなかった」とは覚えない。作れなかった動画(拡張が無い・壊れている・8 秒を超えた)は本と同じくこの起動の間は覚える。
- **よく使う項目の中を先に作る**(`FileBrowserVideoThumbnailWarmer`、アプリで 1 つ): よく使う項目の中(**サブフォルダも全部**。ユーザーの判断)
  の動画を、起動している間に裏で 1 本ずつ作ってディスクキャッシュへ入れる。起動時・よく使う項目が変わったとき・「動画のサムネイルを生成」
  かディスクキャッシュを ON にしたときに、2 秒待ってから回る(どちらかが OFF なら止まり、回らない)。`.background` の Task、借りるスレッドは
  `.utility`(`FileSystem.run(urgency:)`)、アイコン表示の 4 件とは別に最大 1 本。作り済みは JPEG を読まずに飛ばす(`diskCache.contains`)。
  **同じ拡張子が 1 度も成功しないまま 3 回失敗したら、その掃引ではその拡張子を諦める**(覚えない ―― 次の起動でまた試すので、拡張を入れたら出る)。
  辿らないところ: ネットワーク越し(よく使う項目そのもの・途中のマウント)、TCC の保護下の場所(**よく使う項目そのものが同じ保護下の場所の
  中にあるときだけ辿る** ―― ホームフォルダを登録していても「デスクトップ」の中は読まない)、隠しファイル・隠しフォルダ(`~/Library` を含む)・
  パッケージの中・記号リンクの先、実体が手元に無いファイル・フォルダ(失敗とも数えない。フォルダは中を列挙すると一覧を落としてくる)。入れ子のよく使う項目でも 1 本は 1 回。
  ディスクキャッシュを OFF にした瞬間に書いていた絵は、書いた後で OFF を見て消す。リストのアプリのアイコンは同時に 4 件まで読む。
  QuickLook の動画の絵は、期限(8 秒)が来たら QuickLook の完了を待たずに戻る(取り消しに応えないと枠が塞がったままになった)。
  ツリーのボリュームとよく使う項目の行は、着脱・並べ替えのたびに作り直さず同じ Node を使い回す(開いていた行が閉じた)。
  **1 回の掃引で書くのはディスクキャッシュの上限の半分から使用量を引いた残りまで**(`bytesAvailableForWarming`。2 回目の監査 22。以前は上限を知らずに
  書き続け、上限を超える量の動画があると刈り込みと作り直しを起動のたびに繰り返した)。マウント表は 1 秒に 1 回だけ写し直す(`RecentMountTable`)。
  **テストの中の実物のアプリでは繋がない**(`AppStores` が `RuntimeEnvironment.isRunningTests` で外す)。回っている間に増えた動画は、
  次に回るまで(またはアイコン表示に出るまで)作らない。

## ドラッグ&ドロップ(段階4b)

コードは `Views/FileBrowser/FileBrowserDragAndDrop.swift`(判定・受け口・アイコン表示の出し口)と `Models/FileDropPlan.swift`(純粋な判定)。

- **移動かコピーか**(`FileDropPlan`): Finder と同じ。同じボリューム(`VolumeTable.areOnSameVolume`)なら移動、別ならコピー、
  **⌥ は常にコピー・⌘ は常に移動**(計画は「⌥ で反転」だったが Finder の実際に合わせた)。自分自身・自分の中へは断る、
  自分のフォルダへの移動は外す(全部そうなら断る)、⌥ で同じフォルダへ落とせば複製。移動とコピーが混ざった 1 回のドロップは
  `CompositeFileCommand` で **1 回の取り消し**。その取り消しと進捗の題は「N 項目の移動とコピー」(`FileBrowserOperations.TransferKind`。
  2026-10-04 の監査 FBA-12 ―― 以前は 1 つでも写すものがあれば「コピー」だった)。
- **何をするか**(`FileBrowserDropDecision`): アプリの中からのドラッグ(`FileBrowserDragTracker` が出し口の始まりから終わりまで覚える)は
  常に移動・コピー。**他のアプリからは環境設定「他のアプリからドロップしたとき」**(`fileBrowserExternalDropAction`、既定「ビューアで開く」
  = ウインドウのほかの場所へ落としたときと同じく本を開く /「コピー・移動」)。コンピュータ(行き先なし)へは運ばない。
  **「ビューアで開く」のときは、フォルダの行・セル・ツリーの行・パスバーの成分を強調しない**(2026-09-27、ホームの操作の統一。
  そのフォルダへは入れず開くので。以前は行が強調されるのに、落とすと開いていた)。代わりに一覧全体を受け口として強調する。
  ツリーは行を探す前にこの判定をして、行・行の間・空き領域・グループの見出しのどこでもツリー全体を受け口にし、`acceptDrop` は受け口が
  無い(item が nil)ときもこの判定で開く(2026-10-04 の監査 FBU-1、実測: SDK の約束どおり acceptDrop には validateDrop で置いた nil が
  来るので、それまでは受け入れの表示を出したのに落としても何も起きず、空き領域ではそもそも断っていた ―― ツリーは登録済みの受け口なので、
  ウインドウ全体の「本を開く」受け口へも落ちない)。
- **修飾キーはドロップの瞬間のマウスのイベントから読む**(`FileDropPlan.Modifiers.current`)。`NSEvent.modifierFlags` はいまのキーの状態で、
  ボタンと ⌥ をほぼ同時に離すと、離した瞬間のイベントの処理中にもう ⌥ なしを返した(同じフォルダへの複製が「何もしない」に化けた。実機)。
- **よく使う項目の並べ替え**(2026-09-14、ユーザー要望): ツリーのよく使う項目の行は、並べ替えのためだけに掴める。ペーストボードには項目の id だけを
  アプリの独自の型(`fileBrowserFavoriteLocationPasteboardType`)で書き、**ファイルの URL は書かない**(書くとフォルダの行・リスト・Finder へ落としたときに
  登録したフォルダそのものが運ばれる)。出し口のマスクはアプリの中なら `.move`、外は無し(読み取り専用モードとは無関係)。落とせるのはよく使う項目の行の間だけで、
  行の上へ落とそうとしたら上半分なら前・下半分なら後ろへ直す。並べ替えは `FavoriteLocationStore.move(id:to:)`(動かす前の並びでの挿入位置)。
  並びは保存されるので、シークレットウインドウでは掴めない。項目が 1 つなら掴まない。
- 出し口: リストの行・ツリーの**ふつうのフォルダの行だけ**(ボリューム・ホームフォルダ・よく使う項目の根はファイルとしては動かさない)・アイコン表示のセル。
  ペーストボードは実際のファイルの `NSURL`。**アプリの外へも移動を許す**(copy / move / generic)。Finder へ落とすと Finder 自身が
  Finder の規則で移動・コピーする(同じボリュームは移動、別はコピー、⌥ でコピー、⌘ で移動を実機で確認 2026-09-14。移動は Finder が
  行うのでサンドボックスに掛からず、取り消しは Finder 側)。当初はコピーだけにしていたが、Finder のウインドウ同士と挙動が違うのは
  期待に反する(ユーザー指摘)。こちらは元を消さないので、移動を受けても自分で元を消さない相手ではコピーで済む。
  Dock のゴミ箱(`.delete`)は許していない(合成したドラッグでは Finder からでもゴミ箱が受け付けず、確かめられなかった)。
  ウインドウをまたいだドラッグはアプリの中として扱い、同じボリュームなら移動(実機で確認)。取り消しは落とした側のウインドウの履歴に積まれる。アイコン表示の出し口は `NSCollectionView` の標準
  (2026-09-15 まで SwiftUI だったときは、`.onDrag` が 1 件しか運べないので自前でドラッグセッションを始めていた)。
- 受け口: リストはフォルダの行の上ならそのフォルダ、それ以外は表全体(表示中のフォルダ)。表全体のときは、アイコン表示の余白と同じ
  **右ペインのアクセント色の枠**を出す(`FileBrowserTableView.isWholeTableDropTarget` → ペイン。AppKit 標準の表全体の強調は細い線で、
  すりガラス 2 条件では薄かった。2026-09-14、実機でフォルダの行の上では出ないこと・落とした後に消えることを確認)。ツリーはどの行の上でも(`NSOutlineView` が「行の間」と判定する境目の数ポイントでは、カーソルの真下の行。2026-09-28 までは親の行にしていたので、サブフォルダの境目を通るたびに強調が親へ飛んだ ―― ユーザー報告)。
  パスバーは成分ごと(`FileBrowserPathControl`。`NSPathCell` で成分の矩形を引き、アクセント色の枠で囲む。「コンピュータ」は断る)。
  アイコン表示はフォルダのセルならそのフォルダ、それ以外(ファイルのセル・余白)は表示中のフォルダで、全体のときはリストと同じペインの枠
  (`FileBrowserCollectionView` の受け口。2026-09-15)。**一覧の外(操作列など)は `FileBrowserPane` の受け口**が表示中のフォルダへ。
- **右ペインを全部受け口で覆い、断るときも受け口として断る**: SwiftUI の内側の受け口が断ると、ウインドウ全体の「本を開く」受け口
  (`ContentView.windowBody`)が拾う(フォルダを自分の上に落とすと本として開く、になる)。
- SwiftUI の受け口は **`performDrop` の直後にもう 1 回 `dropUpdated` が届き**、消した強調が付き直って残った(ログで確認)。
  落とした後 0.5 秒は強調を付け直さない。
- **ツリーはドラッグ中に行を開かない**(`shouldExpandItem`)。`NSOutlineView` の標準では静止した行が開くが、開いた直後はその行が
  受け口から外れ、マウスを動かさずに離したドロップが黙って断られた(静止 1.2〜1.7 秒で 5 回とも失敗。子の入れ方を `insertItems` に変えても同じ)。
  「ドラッグを受けているか」は `FileBrowserOutlineView` が `draggingEntered` / `draggingExited` と受け取りで持つ。**`draggingEnded` /
  `concludeDragOperation` を上書きしてはいけない** ―― 上書きすると、そこへ落としたときにドラッグ元のリストの
  `draggingSession(_:endedAt:operation:)` が呼ばれず、`FileBrowserDragTracker` が残って次の他のアプリからのドラッグを
  アプリの中のものと取り違える。念のため AppKit の受け口(リスト・ツリー・パスバー)は、ドラッグ元が見えない(= 他のアプリからの)ドラッグなら
  残っている記録を捨てる(`dropDecision(for:into:)`。SwiftUI の `DropInfo` には元が無いので、そちらはこの受け口を一度通るまで古いまま)。
- 他のアプリからのドロップの中身は SwiftUI では `NSItemProvider` から読む(サンドボックスの読み取りの許可が付く経路)。カーソルの判定だけは
  ドラッグのペーストボード(`NSPasteboard(name: .drag)`)から読む。

## サンドボックスと TCC の約束

ファイルブラウザは Finder の代わりなので、利用者が**入ってもいない場所**に自分から触る部品(三角・絵・先回り)を抱えている。
触ると、(1) デスクトップ・書類・`~/Library` の他のアプリのデータなどで **TCC の確認ダイアログが出る**、(2) 応答しない共有でメインや
協調プールが**塞がる**、(3) iCloud などに追い出されたファイルの**ダウンロードが始まる**。約束は「**確認のダイアログは、利用者がその場所に
入ったときに 1 回だけ出る**」(段階 3)。部品を足すときは次の表のどの行に当たるかを決めること。

| 約束 | どこで守っているか |
|---|---|
| 読めるのは `FolderAccessStore` の許可の下だけ。読めなければ `needsAccess` で中央に「アクセスを許可…」(`NSOpenPanel` → `FolderAccessStore.add` → 読み直し) | `FileBrowserListing` / `FileBrowserPane.content`。よく使う項目の「＋」も同じ経路で許可を足す。右クリックの「よく使う項目に登録」は足さない |
| ホームフォルダは実際のホームフォルダ(`getpwuid`)。`homeDirectoryForCurrentUser` はサンドボックスではコンテナを返す | `FileBrowserListing.realHomeDirectory` |
| **開く前に触って確かめない**(触ること自体が確認の引き金) | 「移動」メニューの標準の場所・「フォルダへ移動…」(`FileBrowserStandardLocation` / `FileBrowserGoToFolderSheet`) |
| 一覧は子フォルダの中を見ない。パッケージの中へは降りない(写真ライブラリの確認も出ない) | `FileBrowserListing`(→「一覧の読み込み」) |
| 自分から中を読む部品は、TCC の保護下の場所を**パスの文字列だけで**除外し、ネットワーク越しの場所を**マウント表で**除外する | 三角 `DirectoryProbe.protectedPrefixes`、絵 `FileBrowserThumbnailProvider`(同じ保護下の場所の中を見ているときだけ `categoryProtectedPrefixes` を読む)、動画の先回り `FileBrowserVideoThumbnailWarmer`(よく使う項目そのものがその中にあるときだけ辿る) |
| インスペクタのタグは、ファイルブラウザの項目なら保護下の場所を読まない(行そのもの・リンクの先・途中の段のリンクも、パスの文字列で確かめてから lstat する。ネットワーク越しは読むが、アプリ全体で 1 度に 1 本) | `HomeInspectorTagsModel`(`DirectoryProbe.isOffLimitsUnentered`・`FileBrowserLinkResolver.followSymbolicLinks`・`HomeInspectorReads`。docs/14「インスペクタ」の「タグ」) |
| 1 冊の本になるフォルダかどうか(メタデータの編集・書き出し・コレクション・インスペクタ。ダブルクリックで開くのは 2026-10-24 から直下の名前だけ ―― 「移動の規則」)は、直下と子フォルダの直下の名前だけを見て、保護下の子フォルダは同じ保護下の場所の中から見ているときだけ読む。`DirectoryBrowser` の一覧(コレクションの作成・本棚へのドロップ・サイドパネル)も同じ規則で子フォルダの中を読む。比べるパスは `/System/Volumes/Data` の頭を外して揃える(2 回目の監査 15・23。以前は `ShelfFolderResolver.role` がホームで「書類」などの中まで読んだ) | `ShelfFolderResolver.isSingleBookFolder` / `DirectoryProbe.mayReadChild` |
| アイコンは種類だけで引く。`NSWorkspace.icon(forFile:)` と `NSPathControl.url` を使わない。例外はアプリと記号リンク・エイリアスの先で、FileSystem の上で、読んでよい場所だけ(→「アプリケーションのアイコン」「記号リンクとエイリアスのアイコン」) | `FileBrowserIconProvider` / `FileBrowserPathBar`(→「AppKit とすりガラス面」)/ `FileBrowserSystemIcon` |
| 追い出されたファイル(`SF_DATALESS`)は絵を作らず、読み取りはスレッド単位で実体化を切る | `FileAccess.withoutDownloading`(→「サムネイル」) |
| 「このアプリケーションで開く」の候補はファイルに触らず種類(`UTType`)で引く | `OpenWithApplications` |
| FSEvents は許可なしで届くが、ネットワーク上の場所は見張らない | `FileBrowserState` / `FileBrowserTreeView`(→「一覧の読み込み」「ツリーの三角」) |
| 塞がる読み込みを積まない: 一覧は同じフォルダを読んでいる最中の読み直しを重ねず読み終えてから 1 回、ツリーの行も同じ、FSEvents のパスは URL を作らず文字列で親を求める(stat しない)、ネットワークの項目の絵は別の枠(2 件)、見張るものが無くなったら FSEvents の続きの位置を忘れる(2 回目の監査 17〜19) | `FileBrowserState.reload`(`ReadTurns`)/ `FileBrowserTreeView.loadChildren`(同じ)/ `FileBrowserThumbnailProvider.maxConcurrentRemoteJobs` / `FolderWatch.watch(_:startingAt:)`(空を渡すと忘れる) |

書く操作に関わるサンドボックスの事実(どれも 2026-09-14 に実測。詳細は「書く操作」「ドラッグ&ドロップ」):

- **ペーストボードから読んだ URL には、その項目自身への読み書きの許可が付く**(親フォルダには付かない)。そのため許可の無い場所の項目も
  貼れるが、移動すると元のフォルダへ書けず取り消せない。移動の前に元のフォルダを `access(W_OK)` で見て、書けなければ尋ねる。
- **Finder へのドラッグの移動は Finder が行う**(サンドボックスに掛からない。取り消しは Finder 側)。読み取り専用の間は出し口をコピーだけにする。
- **「置き換える」の起動時の復旧(1.94 までの版が残した記録)は、戻すフォルダの許可が開いてから走る**(`AppStores` の生成で `FolderAccessStore` が開いた後に
  `ReplaceBackupRecovery.runAtLaunch()`)。許可の無い場所の記録は戻せず、記録を残して次の起動でもう一度試す。
- 使い捨てボリュームとゴミ箱、テストホストから `hdiutil` を起動できない件は [10](10-sandbox-and-security.md#ゴミ箱と使い捨てボリューム改善要望7-段階-22026-09-13-実測)。

実機で確かめる手順(`tccutil reset` で初めての状態へ戻す、ダイアログは自動操作しない)は [12](12-verification-and-debugging.md#ファイルブラウザ)。

## シークレットウインドウ

決定事項 Q8: **ファイル操作は許し、保存だけしない**。シークレットウインドウで書かないもの: よく使う項目の登録・削除(「＋」「よく使う項目に登録」は淡色)、
最後に表示したフォルダ、一括リネームの前回の入力(そのウインドウの間は覚える)、コレクションの作成・登録、メタデータの編集、書き出しのカバーの選択。
表示の状態(表示形式・アイコンの大きさ・左ペインの幅・隠したリストの列)は書く(痕跡にならない見た目の設定なので)。

**ファイルブラウザの絵はディスクキャッシュへ書かない**(2026-09-14、ユーザー判断。本のページのサムネイルを書かないのと揃える)。
アイコン表示のセルが `savesToDisk: !state.isPrivate` で頼み、提供役は同じ仕事を待つセルのどれか 1 つでも通常ウインドウなら書く
(`Job.recording`。2026-12-16 からはシークレットフォルダの項目も `Recording.of` で書かない)。**読むのは許す**(何も残らない)。メモリの絵はアプリで共有するので、シークレットウインドウで作った絵を通常ウインドウが
メモリから受け取ったときも書かない(次の起動で作り直すだけ)。以前は提供役がウインドウを知らず、シークレットウインドウでも書いていた
(段階 9 の文書化で気づいた)。よく使う項目の中の動画の先回り(`FileBrowserVideoThumbnailWarmer`)はウインドウに関係なく書く
(シークレットウインドウではよく使う項目を足せない)。

**シークレットフォルダ**(2026-10-03)の中の項目の絵は、どの窓のセルから頼まれても書かない(提供役が `itemURL` で見る ―― 本を開かずに残る
痕跡なので、窓ではなく場所で決める。ページ一覧のキャッシュも同じ値で決まる)。動画の先回りもシークレットフォルダの中には入らない。

## 保存するもの

| 値 | キー | 備考 |
|---|---|---|
| モード | `qooViewer.welcome.mode` | |
| 表示形式・アイコンの大きさ・隠したリストの列・隠しファイルを表示 | `qooViewer.fileBrowser.*` | 環境設定の画面に並ばないので `qooViewer.pref.*` にしない(「初期設定に戻す」の対象外) |
| 左ペインの幅 | `qooViewer.welcome.leftPaneWidth`(`WelcomeLibraryState.leftPaneWidth`) | 2026-12-05 から、ファイルブラウザ・スマートライブラリ・コレクションで共通の 1 つの値(200〜480pt、既定 220pt)。それまでは `qooViewer.fileBrowser.treeWidth`(`FileBrowserState.treeWidth`)で、今はこの鍵を共通の値の最初の値として 1 度読むだけ |
| 最後に表示したフォルダ | `qooViewer.fileBrowser.lastFolderPath` | **パスだけ**(空文字はコンピュータ。2026-12-05 までの `<recents>` = 最近の項目は、ホームフォルダへ読み替える)。読む権限は `FolderAccessStore` だけが持つ。フォルダの移動・名前の変更に付いていく(`AppStores.relocateSettings`。2026-12-28)。**シークレットウインドウでは書かない** |
| 一括リネームの前回の入力 | `qooViewer.fileBrowser.bulkRename`(JSON) | 方式ごとの欄を別々に覚える(Finder の `BulkRename*` と同じ)。**シークレットウインドウでは書かない**(そのウインドウの間は覚える) |
| よく使う項目 | `qooViewer.fileBrowser.favoriteLocations`(JSON) | パスだけ。「＋」は `NSOpenPanel` → `FolderAccessStore.add` → 登録。「＋」のパネルは一覧のいまのフォルダから始めるが、**直前の「＋」で足したフォルダにいる間は、そのとき閉じたパネルの `directoryURL` から始める**(`FileBrowserState.lastAddedFavoriteLocation`、2026-09-15、ユーザー要望。足すと一覧がその中へ移動し、次のパネルが中に入った状態で開いていた)。覚えるのはウインドウの間だけ。「足したフォルダの親」から始める案もあり、要望次第で戻す可能性がある(`FileBrowserTreeView.Coordinator.addFavorite` のコメント)。右クリックの「よく使う項目に登録」は権限を足さない。シークレットウインドウでは登録・削除させない |
| 並べ替えの基準と向き | `qooViewer.pref.folderBrowserSortKey` / `…Direction` | サイドパネルのフォルダブラウザと共通(`AppPreferences`) |
| リストの列幅・並び | `NSTableView Columns v3 qooViewer.fileBrowser.list` など | `autosaveName` |
| 読み取り専用・起動時のフォルダ・フォルダを上に・現在のフォルダまでツリーを展開・ツリーのサブフォルダを右と同じ順に並べる・動画のサムネイルを生成・他のアプリからドロップしたとき・圧縮ファイルの形式・「ファイルブラウザで表示」の行き先・画像フォルダを開くとき・画像ファイルを開くとき | `qooViewer.pref.fileBrowser.*` | 環境設定「ファイルブラウザ」(`SettingsPane.fileBrowser`) |
| 絵のディスクキャッシュの ON/OFF・上限 | `qooViewer.pref.fileBrowserThumbnailCacheEnabled` / `…LimitMB` | 環境設定「キャッシュ」(ページサムネイルの設定と並べる。ユーザーの判断 2026-09-14) |
| 絵のディスクキャッシュ | `Caches/<bundle id>/FileBrowserThumbnails/` | 「サムネイル」。「すべてのデータを削除」で消える |
| 自動リネームの規則・除外・実行ログ | `qooViewer.fileBrowser.autoRename.rules` / `.excludedPaths` / `.activityLog`(JSON / 配列) | 「自動リネーム」。「すべてのデータを削除」で消え(ドメインごと)、「初期設定に戻す」の対象ではない。保存データの書き出しには規則だけを含める(2026-09-23 から。確認の印とブックマークは除く)。除外と実行ログは含めない。実行ログは 500 件まで |
| 「置き換える」の退避の記録 | コンテナの `Application Support/FileOperations/replace-backups.json` | `ReplaceBackupJournal`。**1.94 までの版が残したものだけ**(今の版は書かない)。空になればファイルごと消す。読めなかった記録は隣に `replace-backups.unreadable-<日時>.json` の写しを残す(2026-12-16)。**「すべてのデータを削除」で消える**(2026-09-14、ユーザー判断。それまでは対象から漏れていた)。消すのは終了時(と次の起動の最初)で、
予約した時点では消さない。隠しフォルダに残っていた元の項目は、記録が消えると戻されず知らされもしない。テスト中はプロセスごとの一時フォルダ |

環境設定「ファイルブラウザ」には**いま効く行だけ**を置いた。並びは、より根本的なものほど上(2026-09-27、環境設定の点検で利用者が決めた。→ [09](09-ui-and-windows.md)): 読み取り専用・自動リネーム → 他のアプリからドロップしたとき → 画像フォルダを開くとき → 画像ファイルを開くとき(2026-10-24。開くときの決まり同士で並べた) → 起動時のフォルダ → フォルダを上に → 動画のサムネイルを生成 → 現在のフォルダまでツリーを展開・ツリーのサブフォルダを右と同じ順に並べる → 圧縮ファイルの形式 → 「ファイルブラウザで表示」の行き先。
絵のキャッシュの行は環境設定「キャッシュ」に置いた。

## リーク

`NSViewRepresentable` の delegate・メニュー・対象は `dismantleNSView` で切る。`FileBrowserActions` は相手を weak で持つ(`OpenWindowAction` は値なので
ペインの `onDisappear` で外す)。アイコン表示の空きスペースの右クリックの「表示」「表示順序」は `FileBrowserState` を weak で捕まえる Binding で作る
(`$state.viewMode` を渡すと `.contextMenu` を通じて閉じたウインドウの状態を残しえた。2026-09-14 の監査。`heap` ではまだ確かめていない)。
ウインドウを閉じるときは `FileBrowserState.releaseResources()`(FSEvents と購読)を `willClose` から呼ぶ。
2026-09-13 に新規ウインドウの開閉を 6 回繰り返し、`FileBrowserState` / `AppState` / `FileBrowserTableView` の生存数が増えないことを `heap` で確認した。

## テスト

| suite | 見るもの |
|---|---|
| `FileBrowserListingTests` | 全ファイル・隠しファイル(「隠しファイルを表示」では出して印、`.DS_Store` は出さない)・パッケージ、`notFound` / `needsAccess` の分類、コンピュータの行の選び方、絞り込み、退避先、種類の列でリンクと実体を混ぜないこと |
| `FileBrowserListEditingTests` | リスト表示の名前の編集中に一覧が変わっても、編集していた項目の名前を変えること(表は自分で組み、Coordinator を本物で動かす) |
| `FileSystemChangeTests` | 知らせの中身(起きた順の付け替え・読み直しの要るフォルダ)、箱のまとめ方、エンジンが種類ごとに知らせること、別のウインドウの操作で読み直すこと、祖先の名前の変更に付いていくこと、カットの記憶がアプリで 1 つであること・ペーストボードが替わったら下ろすこと・一部を動かしたら記憶ごと下ろすこと |
| `FileBrowserOpenBookGuardTests` | 開いている本(そのもの・祖先・中身)の名前の変更・移動・ゴミ箱と、取り消し・やり直しを断り(履歴に残る)、コピーは通すこと(衝突の「置き換える」の相手が開いている本なら、「すべてに適用」の 2 件目もやり直しも置き換えないことは `FileBrowserOperationsTests`) |
| `BookRecordRelocatorTests`(FileBrowser の外) | アプリ自身が動かした本の保存データの付け替え(フォルダごと・キャプション・取り消し・先客のあるパス・**別ボリューム**) |
| `FileBrowserNameEditingTests` | 名前の編集を始めてよい条件、クリックの予約の取りやめ、リストの名前の欄がふだん編集できないこと、リスト・アイコン表示とも無い項目では始めず、編集中に項目が消えたら名前を変えずに取りやめること |
| `FileBrowserStateTests` | 外での変更で読み直す範囲(フォルダ自身と直下だけ、`/private` の書き方)、一覧と並べ替え(読み直さない)、保存、絞り込みと選択、上へ/戻る/進む、世代番号、消えたフォルダの退避、reveal、選択の維持、クリックと矢印、起動時のフォルダ、シークレットで書かない、type-select、名前の編集の依頼を下ろす・捨てる、ネットワーク越しのリンクの先を控えないこと、ツリーへ出す一覧(`loadedFolderListing`)と読み直しの頼み(`reloadForTree`)、どちらの値を使うかを読み始めた順で決めること(`treeAction`) |
| `DirectoryProbeTests` | 三角の判定(ファイルだけ/フォルダあり、隠し・`UF_HIDDEN`・パッケージ・記号リンクを数えず一覧と一致、「隠しファイルを表示」では隠しフォルダを数える、保護下と読めない場所は nil、既定の保護下の一覧) |
| `BulkRenameTests` | 一括リネームの名前の決め方を Finder の実測結果で固定(登録済みの拡張子・3 方式・日付の書式・番号を進める衝突・`name 2`・大文字小文字と正規化・使えない名前・押せる条件・例の行・開始番号の欄) |
| `ArchiveExtractionPlanTests` / `ArchiveExtractorTests` / `ZipCompressorTests`(FileOperations) | 捨てるパスの各種(`..` を `/` と `\` で、絶対パス、ドライブ名、制御文字、長い名前)・深い入れ子(PATH_MAX とスタック)・`__MACOSX` と記号リンク・書庫の中の名前の衝突・飽和加算・限度、Zip Slip の書庫を展開して外に何も書かないこと、zip(CP932 を含む)・7z・rar のフィクスチャを展開して reader の中身と一致すること、展開先での `name 2`、暗号化された rar、始める前の限度、中止で何も残らないこと、開けない書庫を越えて続けること、圧縮の中身(フォルダごと・隠しファイルを入れない・無圧縮と deflate)と展開しての往復、最上位の名前の衝突(別フォルダの同じ名前・大文字小文字だけの違い)を書く前に断ること、読めないサブフォルダで失敗すること、末尾の欠けた zip を置かないこと、NFC と bit 11、出力の名前と `name 2.zip`、圧縮の中止。ディスクフルは `FileOperationVolumeTests`(tiny ボリューム) |
| `FileDropPlanTests` | ドロップの移動/コピーの規則(ボリューム・⌥・⌘・元が移動を許さない)、自分の中へ・自分のフォルダへの移動を断る、他のアプリからのドロップと環境設定、カーソルの操作、読み取り専用モードで運ばないことと出し口のコピーだけのマスク |
| `FileBrowserOperationsTests` | ドロップの移動とコピーの混在が 1 回で戻る、⌥ で同じフォルダへの複製、コピー/カット/⌥⌘V の移動とコピーの判定、確認で止めたペーストのあともカットの記憶が残ること、同じフォルダの複製、衝突(スキップ・両方残す・置き換えと取り消し、ゴミ箱の無い場所で伝えること、ロックされた項目を含むフォルダの置き換え)、取り消せない移動の確認(尋ねない条件・中止・積まない移動・戻せない項目だけのコピー・中止した混ざった操作の報告)、同じ名前の別の項目に ⌘Z が触らないこと、ゴミ箱と完全削除の確認、ロックされた項目の確認とスキップ・移動・名前の変更、新規フォルダの名前と編集の依頼、名前の変更と取り消し・選択が外れていたら選び直さない、一括リネーム(表示順・1 回の取り消し・入力の保存とシークレット・キャンセル・使えない名前・ロック)、圧縮・展開(環境設定の拡張子・選択・取り消し、書庫でない項目を外す、保存先の選択とキャンセル、捨てたエントリの報告、メニューの判定)、直列、ツリーへの通知、残り時間、名前の選択範囲、読み取り専用モード(既定 ON・書く操作が全部何もせず尋ねもしない・取り消しの履歴を残す・走っている操作は止めない)、名前の変更の淡色(複数なら同じフォルダ)、中止した操作でも本当の失敗は報告すること |
| `FileCommandStackTests` / `FileCommandsTests`(FileOperations) | 積み方(深さ・部分的な取り消し・試し直せる取り消し・積まない操作)、まとめた操作の巻き戻しと取り消せない子の報告、各コマンドの取り消し(置き換わっていたら触らない・元の名前が埋まっていたら試し直せる)、一括リネームの失敗を越えて続けることと中止 |
| `LibraryFeatureToggleTests` / `WelcomeQuickOpenWidthTests` | ホームの形が設定の組で決まること(`constrained` の表・切り替えの順・押し込まれたモードを保存しない・次のウインドウの最初の形・タイトル)、左ペインの幅が 3 つの画面で共通の 1 つの値で、最初の値がファイルブラウザの頃の保存値を引き継ぐこと(2026-12-05)。本棚を足す前のウェルカム画面の列幅の計算。「ファイルブラウザで表示」を入り口で断ることは `FileBrowserIntegrationTests` |
| `FileBrowserGoMenuTests` | 「フォルダへ移動…」のパスの解釈(`~`・相対パスを断る)、標準の場所が実際のホームフォルダの下 |
| `FileBrowserNavigationGestureTests` | サイドボタンの番号と `.swipe` の向き、2 本指のフリックが離したときに 1 回だけ返ること、縦スクロール・斜め・触れただけを数えない、横にスクロールできる一覧では端だけ、`.began` の無い並び・慣性・取り消し |
| `ReplaceBackupJournalTests`(FileOperations) | 1.94 までの版が残した記録の起動時の復旧(戻す・上書きしない・再試行・片付いていた・壊れた記録)、知らせる内容 |
| `PlacingTests`(FileOperations、2026-12-26) | 「項目を置く手順」。書いている途中にフォルダに本来の名前だけがあり印が付くこと、失敗・中止で自分の作ったものだけを消すこと、番号の取り直し、置き換えの間は元が残ること・戻せないときに両方を残すこと、書けない・空きの不足をどの置く操作でも同じ失敗で断ること、動かす直前に開いている本を断ること、別ボリュームの移動は待ってから元を消すこと、印が APFS・exFAT・FAT32 で読めること、書きかけを結合で完成させること、自動リネーム・本棚・スマートライブラリが書きかけを避けること |
| `FileCommandSoundTests`(FileOperations) | 音源の実在と登録、音の割り当て、成功とやり直しだけで鳴ること |
| `FileBrowserTreePathTests` | ツリーを現在のフォルダまで開く道筋(いちばん深い根、`/` の直下、根そのもの、名前の途中までの一致を祖先にしない、同じ深さの根、1 段の探し方)。同じファイルの `FileBrowserTreeAndIconHitTests` は FSEvents のパスの頭の揃え方とアイコン表示の名前のクリックの範囲、リスト・ツリーの当たり先の確かめ直し(`resolvedHit`) |
| `FileBrowserTreeWatchPlanTests` | ツリーの見張りの表(リンクを含む根の下の行への知らせの読み替え・同じ実体を 2 つの根で出したとき・頭が文字列として重なるだけのフォルダ・解いたパスでの重なりの判定・ディスクでの根の書き方・リンクの先がネットワーク上の根には触れず見張らない・循環するリンク・調べている最中の根)、「フォルダへ移動…」のディスク上の書き方(大小文字・NFD・記号リンクは解かない・無い階層) |
| `FileBrowserThumbnailTests` | 絵の種類の判定(パッケージ・記号リンクとエイリアスは先のアイコン・保護下の場所・ネットワーク越しのフォルダ)、記号リンクの先の字面の解決、利用者の操作の解決(場所を選ばない・無い先)、先を読んでよい場所の規則(ネットワーク越し・繋がっていないボリューム・保護下・同じ保護下の中)、エイリアスの記録されたパスと動いた先の追跡、一覧のエイリアスの印、先のアイコン+バッジの描画と提供役の段、先が本なら先と同じ絵を同じキャッシュで出すこと・表紙の指定に追従すること、台帳の全書庫で選ぶエントリが 1 ページ目と一致、zip の除外と正準順、画像の無い・壊れた書庫、フォルダの直下だけ・隠しファイル、EPUB の spine の先頭と PDF の 1 ページ目、画像の縮小、透明な地の白、鍵(名前を変えても同じ・中身が変われば別)、ディスクキャッシュの往復と OFF で消えること、提供役のメモリ・ディスクの当たり・シークレットウインドウの頼みはディスクへ書かず読むだけ・作れなかった絵を覚える・同時の要求をまとめる・取り消し、段、同じリンクを待つセルの束ねと断られたリンクの記憶(ボリュームの着脱まで)、決められないだけのリンクは覚えないこと、取り消されたセル |
| `VideoDimensionReaderTests` | 動画の表示の縦横(2026-09-29): ffmpeg で作った実物 13 本(`Fixtures/video/`: mp4・mkv・avi・wmv・flv・ogv・rm、画素の縦横比つき・回転つき)から読めること、別の拡張子を名乗る mp4、動画でないファイル、途中で切れた・大きさの欄を細工したヘッダで落ちないこと、Matroska の `DisplayWidth` と単位、頼む大きさ、比の違う絵の縮め直し、動画の絵の鍵の世代 |
| `FileBrowserVideoThumbnailTests` | 動画(段階 7b): コンテナの見分け方(qooLibrary の実機の先頭バイト列)・宣言し直す型と `dyn.` の型を弾くこと、Matroska の寸法と壊れた・巨大な大きさの細工で落ちないこと、作り方の並び(QuickLook → 再タグ付け)、動画の種類と環境設定、提供役(作ってディスクへ・別の提供役はディスクから・作れなければ覚える・環境設定を写す)、先に作る役(サブフォルダまで・作り済みを飛ばす・3 回失敗した拡張子を諦める/1 度でも成功したら諦めない・ネットワーク越しと途中のマウント・実体の無いファイル・隠しフォルダ・保護下の場所・入れ子の重複・OFF・止めたら残りへ進まない)。QuickLook と VideoToolbox の実物は使わない(入っている拡張と実物の動画しだい) |
| `FileBrowserIntegrationTests` | ⌥ で入れ替わる項目(元の項目のすぐ後ろ・並びの定義に載せない)、パス名をコピー、常にこのアプリケーションで開く(書けた項目だけ開く・知らせる・読み取り専用)。段階 8: ウインドウのタイトルの決め方、画像フォルダをダブルクリックで開くときの設定との対応と、右クリックの「開く」が常に中へ移動すること・章のフォルダとボリュームを本にしないこと、右クリックの開く 4 項目が ⌥ で「本として〜」に入れ替わる条件と淡色、画像ファイルを開くときの設定(フォルダ全体をその画像から・画像だけに戻る条件・控える要求に着地を残さない)、AppKit のメニューに組んだ項目の action が NSObject のメソッドを指さないこと、「本ではありません」の説明の出し分け、「ファイルブラウザで表示」の出す場所と見せるもの、新しいウインドウへ選ぶ項目を渡す往復、出ていないときの予約と出たときの選択、本を開いていないウインドウのモード切替、右クリック 5 項目の淡色(シークレット・画像ファイル・複数選択)、サブメニューの中身、コレクションの作成(振り分けと本が無いときの報告)・登録(棚の展開と重複)、シークレットで書かないこと、メタデータの画像フォルダの判定、「このアプリケーションで開く」の候補の並べ方と覚え方の鍵、読み取り専用モードで淡色になる右クリックの項目とキーの操作 |
| `AutoRenameTests` | 自動リネームの名前の決め方(置き換えの大文字小文字・拡張子に掛けない・拡張子の丸ごとの置き換え・テキストの追加と既に付いているとき・順番・変え続ける規則・衝突と避けた名前・使えない名前)、対象の範囲、確認の印、JSON の往復、書き終わりの判定と Finder のコピー中の印 |
| `AutoRenameServiceTests` | 実行役を一時フォルダと本物の FSEvents で: 確認済みの対象の今ある項目、確認待ちと黙って確認済みにする場合、新しい項目と移ってきたフォルダの中身、フォルダの規則とサブフォルダの範囲、衝突、変え続ける規則を 1 回だけ記録、実行ログからの復元と除外、読み取り専用の間は復元しないこと、読み取り専用モード、よく使う項目の外、開いている本、Finder のコピー中、見つからない対象を OFF にして移動を提案・更新、ゴミ箱、別のボリューム、権限なし、保存 |
| `FileBrowserAutoRenameMenuTests` | 右クリックの「自動リネーム」の淡色、規則ごとのチェックで対象に入れる・外す、このフォルダの規則を作成、足せないフォルダ |
| `FileBrowserModelTests` | `GridKeyboardNavigation`、`WindowContentRequest` の往復と `nonce`、`FavoriteLocationStore`、`WelcomeLibraryState.mode` |

画面そのものは実機で確認する(→ [12](12-verification-and-debugging.md#ファイルブラウザ))。

## 既知の制限

2026-09-14(段階 9 の文書化)時点。各節に散っていたものを集めた。実機で確かめていないものは計画 §9.1。

表示と操作:
- ボリューム・フォルダのアイコンは種類の汎用アイコン(カスタムアイコン・ボリュームごとのアイコンは出ない)。アプリケーション以外のパッケージも汎用アイコン。パスバーの成分はパスの綴りのまま
  (Finder の「ユーザ」のような表示名にしない)。「種類」列は OS の言語。
- 検索は現フォルダの絞り込みだけ(再帰検索は無い。決定事項 Q9)。
- スプリングローデッドフォルダ(ドラッグで静止して開く)は無い(ツリーの行もドラッグ中は開かない)。Dock のゴミ箱へのドラッグは受け付けない。
- ~~アイコン表示の淡色のサブメニューには矢印が出ない~~(2026-09-15、アイコン表示を AppKit のメニューにした)。コレクションの中の右クリックは SwiftUI のままなので残る。
- ネットワーク上の共有では FSEvents が飛ばないので、**アプリの外での**変更はアプリがアクティブになるまで一覧・ツリーに出ない
  (アプリ自身の変更は `FileSystemChange` で届く)。
- 表示中のフォルダの祖先を**アプリの外で**名前変更・移動されても、アクティブ化まで気づかない(FSEvents に `WatchRoot` を付けていない)。
- 「同じフォルダのファイルを開く」の一覧は本を開いた時点のもの。右クリックから出したメタデータ・書き出しのシートは出した時点のパスを持つ。
- 無くなったよく使う項目の行には印が出ない(押すと祖先へ退避する)。Finder での移動・改名には、控えのブックマークで追えるときだけ付いていく(docs/06)。履歴は別ボリュームへ移した本を追わない(ブックマークが追えない)。
- ~~ツリーは開いた時点の子を覚えたまま~~(2026-09-14、FSEvents で見張るようにした。「ツリーの三角」)。

書く操作:
- 取り消しの受領書はパスで持つ。外で名前を変えられた・移された項目の取り消しは「見つかりません」になる(別の項目に触らないことだけは `FileIdentity` で守る)。
- 許可の無い場所から来た項目(他のアプリでコピーしたもの)の移動は取り消せない(確認で「移動」を選んだ場合)。
- 別ボリュームへの移動は、事前の総量・ロック・コピー・確認の各段で木を最大 6 回歩く(2026-09-14 の監査で残した)。
- SwiftUI の受け口(右ペインの一覧の外 ―― 操作列など)では、他のアプリからのドラッグを「アプリの中のドラッグ」と取り違えうる古い記録を捨てられない
  (`DropInfo` にドラッグ元が無い。AppKit の受け口を一度通れば捨てる)。アイコン表示は 2026-09-15 から AppKit の受け口。
- 「すべてに適用」で「置き換える」を選んだあとの衝突の相手がロックされていると、尋ねずに「ロックされています」で止まる。
- 展開: rar・7z の記号リンクは中身の短いファイルになる、実行権などの属性は写さない、zip・7z の暗号化は見分けられず「読めませんでした」になる。
- 書いている途中でアプリが落ちると、書きかけが**本来の名前**で(置き換えなら「元の名前.part」で)残る。作成日が 1946 年(FAT32・exFAT では 1980 年)なので
  見分けられる(中のサブフォルダそのものには付けない)。自動では片付けない ―― 利用者が消すか、もう一度コピーする。NAS・FAT32・exFAT の置き換えの差し替えの最中に落ちると、macOS の付けた
  「元の名前.sb-…」が元の項目として残りうる。1.94 までの版が残した `.qooViewer-` で始まる隠し項目も自動では片付けない(「隠しファイルを表示」で出る)。
- 展開・一覧の絵で、ソリッドの書庫の読み飛ばしの最中は中止が届かない(7z は C の中、rar はライブラリの中)。量は宣言サイズの限度で抑える。
- ウインドウを閉じたときにシートで答えを待っていた確認(衝突・ロック)の続きがどうなるかは実測していない(2 回目の監査の「低」)。
- 一覧の id はパスの `String` なので、正規化(NFC / NFD)だけが違う同じ名前の 2 項目(NFS など、正規化を区別するファイルシステム)は 1 つに見える。
- 1.94 までの版が残した「置き換える」の退避の記録はパスだけで持つ。退避を置いたフォルダの名前を変える・同じ名前の別のディスクを繋ぐと、記録を捨てるか戻せない。

絵とアプリの候補:
- 書庫の中の書庫にしかページが無い本、サブフォルダにだけ画像を持つフォルダの本は絵が出ない(本を丸ごと開かないため)。
- mkv などの動画は、それを読める QuickLook 拡張があるときだけ絵が出る。
- 表紙に指定したページが追い出されている(iCloud)未登録の本の絵は、この起動の間は「作れなかった」と覚える(落としてきた後は次の起動で出る)。
- rar / 7z は、書庫の順で先頭の画像の前に 256MB を超えるファイルがあると絵が出ない(非ソリッドでも)。無圧縮の BMP などは 3200 万画素まで。
- 「このアプリケーションで開く」は種類で引くので、1 つのファイルだけに付けた既定のアプリは「(既定)」に出ず、拡張子の無いファイルは中身で見分けない。
