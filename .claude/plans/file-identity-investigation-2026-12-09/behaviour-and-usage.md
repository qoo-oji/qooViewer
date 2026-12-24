# 今の振る舞いと今の使い方 ―― ファイル・フォルダの同定と追従(ee5797ab の時点)

docs/development-flow.md §3 の「今の振る舞い」「今の使い方」の欄と、CLAUDE.md の「既存の仕様を確かめる」に当たる「同じ状態の既存の扱い」を埋めたもの。

- 読んだもの: `git show ee5797ab:<path>` / `git grep … ee5797ab` だけ(作業ツリーは読んでいない)。行番号はすべて ee5797ab のもの。パスは特に断らなければ `qooViewer/` からの相対。
- 証拠の記号(§4): A1 = コードを読んだ(file:line)、C = 文書・コードのコメント・CLAUDE.md の引用(file:line)。推測(D)は書いていない。コードから決まらないものは「不明」と理由(多くは OS の振る舞いで、B = 測ることが要る)。
- .claude/plans/file-identity-*-2026-12-09.md は読んでいない(独立に調べるため)。
- 蔵書のフォルダ名・ファイル名は書いていない。

## 件数

| 部 | 中身 | 行の数 |
|---|---|---|
| Part 1a | 本の保存データ(4 ストア + 読書位置)24、履歴 10、前回の本 6、フォルダの許可 9、シークレットフォルダ 8 | 57 |
| Part 1b | 共通の土台 6、コレクションの本 16、自動登録/同期フォルダ 14、スマートライブラリ 13、よく使う項目 9、ファイルブラウザの状態 12、自動リネーム 10、キャッシュ 5(ほか §8 の補足 7 項) | 85 |
| Part 2 | リンク 7、外付け 5、ネットワーク 6、ゴミ箱 4、機能の OFF 4、シークレットウインドウ 3、シークレットフォルダ 4、取り消し 2、複数のウインドウ 4 | 39(U1〜U39) |
| Part 3 | 判定する関数 71(J1〜J71)、正規化・比較する関数 28(N1〜N28)、重複の組 12(D1〜D12) | 111 |

## 先に読んでほしい所(設計の前提に効くもの)

1. **リンクの綴りの本は、経路によって扱いが割れている。** 起動時の外の移動の検出(`BookExistenceProbe.isSamePlace`)は記録したパスのリンクを解いて比べるので付け替えない(Part 1a-1 (g)、Part 2 U1)。一方、コレクションの実在確認(`CollectionStore.reportBooksFoundAtNewPaths`)と `FolderSettingBookmarks.movedFolders` はリンクを解かずに比べる(Part 2 U2、Part 3 D6)。ブックマークがリンク先の実在のパスへ解ける、という前提はコメントの観察(C BookSavedDataEraser.swift:186-188)だけで、この調査では測っていない。
2. **「中身が替わったか」の判定が 2 通り**: 開いたときの指紋はフォルダの更新日時を比べない(ContentFingerprint.swift:19-24,70)が、起動時の前回の本の開き直しはフォルダも更新日時で比べる(ContentView.swift:1576-1577)(Part 3 D9)。
3. **起動中の Finder での移動は、本の保存データについては決まった契機が無い**: `ExternalMoveSweeper` は起動時だけ。起動中は「コレクションの本」「設定フォルダの配下」「メタデータの編集ウインドウを開いたとき」「本を開いたとき」の 4 経路だけ(Part 1a-1 (b2))。
4. **フォルダの許可はアクティブ化で解き直さない**(マウント/アンマウントとアプリの中の移動だけ)(Part 1a-4)。


## Part 1a — 本の保存データ・履歴・前回の本・フォルダの許可・シークレットフォルダ

出来事の記号は Part 1b と同じ: (a) アプリの中での移動・改名(ファイルブラウザの操作・取り消し/やり直し・自動リネーム → `FileSystemChange`)、(b1) アプリを閉じている間に Finder で移動・改名、(b2) 起動中に Finder で移動・改名、(c) 削除、(d) ゴミ箱、(e) ボリュームが繋がっていない・ネットワークに届かない、(f) 同じパスが別のファイルに置き換わった、(g) シンボリックリンク経由・リンク先の移動・リンクの張り替え。

### 1a-1. 本の保存データ(ブックマーク・レイアウト・メタデータ・コレクションの行・読書位置 `BookReadingState`)

記録の形: どのストアも行の鍵は `bookID` = 開いたときの `MangaBook.id` = `url.path`(BookLoader が渡された URL のパスをそのまま使う。リンクも解かない)(A1 qooViewer/Models/MangaBook.swift:99-101、qooViewer/Services/BookLoader.swift:194,324,420,526,750,785)。読書位置以外の行は inode + st_dev + ボリューム UUID(`FileNodeIdentifier`)とセキュリティスコープ付きブックマークを持ちうる。読書位置は識別子もブックマークも持たない(A1 qooViewer/Models/BookReadingState.swift:20-44 ―― 属性は bookID・位置・表示設定・指紋だけ。C qooViewer/ViewModels/AppState.swift:1651-1653「読書位置は識別子を持たず」、C qooViewer/ViewModels/ExternalMoveSweeper.swift:11-12「ブックマークを持たない記録(読書位置だけの本)は追えない」)。フォルダの本のページの鍵は絶対パス(C qooViewer/Services/BookRelocation.swift:117-125)。

| 出来事 | コードがすること(検出 → 書き換え/削除、いつ) | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) アプリの中の移動・改名・取り消し・やり直し・自動リネーム | `FileSystemChangeCenter` が 80ms まとめてメインで配る → `AppStores.handleFileSystemChange` → `BookRecordRelocator.apply`。4 ストアと読書位置の全 `bookID` を集め、FileIO の上で `BookRelocationPlan.make`(起きた順に当てる。別ボリュームへ移したものは新しい場所の inode とブックマークを取り直す)→ 各ストアの `applyBookRelocation` と `relocateReadingStates`(ページの鍵も `PageKeyRelocation` で)。移った先に行があるストアでは動かさない(付け替え後の姿で判定)。終わったら `.booksDidRelocate` で画面が握る bookID も付け替え | 本の保存データ(ブックマーク・レイアウト・メタデータ・読書位置)が新しい名前・場所の本に付いてくる。別ボリュームへの移動も付いてくる | A1 qooViewer/Services/FileOperations/FileSystemChange.swift:262-286、qooViewer/App/AppStores.swift:672-701、qooViewer/ViewModels/BookRecordRelocator.swift:35-88,141-158、qooViewer/Services/BookRelocation.swift:54-97,241-246 |
| (a) 開いている本 | アプリの中の操作は、どのビューアかで開いている本を動かすこと自体を断る | 操作が断られる | C CLAUDE.md:415(「Operations on a book open in any viewer are refused」) |
| (b1) 閉じている間の移動(同じボリューム) | 起動後に 1 度: フォルダの許可の解決を期限まで待つ → `followFolderSettingsMovedOutsideTheApp`(シークレット・スマートライブラリ・自動登録フォルダが動いていれば、その配下の本の保存データも同じ組で)→ `ExternalMoveSweeper.movedBooks`(各ストアのブックマークを FileIO の上で解き、`isSamePlace` でなければ移動先へ。ゴミ箱の中・本でない場所は除く)→ `relocateBooksMovedOutsideTheApp`(開いている本は見送り、同じ古いパスはこの起動中 1 回だけ)→ `BookRecordRelocator.apply`(同時の写し)。ライブラリ機能が ON ならコレクションの本はここでは見ず、コレクションの実在確認が同じことをする(Part 1b §1) | 次の起動の直後に、改名した本の保存データが新しい名前に付く | A1 qooViewer/App/AppStores.swift:326-354,532-545,577-588、qooViewer/ViewModels/ExternalMoveSweeper.swift:23-52、qooViewer/ViewModels/BookSavedDataEraser.swift:108-119 |
| (b1) 開いたときの追従 | `AppState.open` の完了時: 4 ストアの `reconcileBookIDIfMoved`(今のパスに行が無く、inode + ボリュームが一致する行があれば `bookID` を書き換える)→ どれかが元のパスを見つけたら、その元のパスで 4 ストアと読書位置をまとめて付け替え、`.booksDidRelocate` を出す。続けてページの鍵の修理と識別子の補完 | 開いた時点で付いてくる(読書位置も) | A1 qooViewer/ViewModels/AppState.swift:1640-1702、qooViewer/ViewModels/LayoutStore.swift:206-255、qooViewer/ViewModels/BookmarkStore.swift:330-363、qooViewer/ViewModels/BookMetadataStore.swift:529-558、qooViewer/ViewModels/CollectionStore.swift:1532-1548 |
| (b2) 起動中の移動 | `ExternalMoveSweeper` は起動時だけ(`runsLaunchSweeps`)。起動中に付け替える契機は: アクティブ化・マウントのたびのフォルダの設定の追従(動いたフォルダの配下の本だけ)、ライブラリ機能 ON のときのコレクションの実在確認(コレクションの本だけ)、メタデータの編集ウインドウを開いたとき(`relocateMovedBooks`、全冊の確かめのときだけ)、本を開いたとき(`reconcileBookIDIfMoved`) | どれにも当たらない本(コレクションに無く、設定フォルダの外)は、次の起動か開いたときまで古いパスのまま | A1 qooViewer/App/AppStores.swift:326,365-371,522-545、qooViewer/Views/MetadataEditor/MetadataEditorView.swift:256-269,331-336 |
| (b) 開いている本がアプリの外で動いた | 付け替えを見送る(試したことにもしない)。閉じた後の実在確認・次の起動・次に開いたときの追従で付け替わる | 読んでいる間は何も起きない | A1 qooViewer/ViewModels/ExternalMoveSweeper.swift:54-70、qooViewer/App/AppStores.swift:578-580 |
| (b) 別ボリュームへの移動(アプリの外) | inode もブックマークも変わるので、どの経路でも追えない(コードに経路なし) | 保存データは古いパスに残り、新しい場所の本は初めて開く本になる | C qooViewer/Services/BookRelocation.swift:8-9、C qooViewer/Services/FileNodeIdentifier.swift:3-6 |
| (c) 削除 | 自動では消さない。`removed` は `BookRecordRelocator` が読まない。見えるのは: 「本ごとの保存データを削除」ウインドウ・メタデータの編集ウインドウの「見つからない」表示(`evaluateAtRecordedPath`、許可の外・未接続は `.unknown`)、コレクションの起動時の掃除(設定 ON のとき、コレクションの行だけを外す。Part 1b §1)。メタデータのファイル名の読みだけの行は、知っている本の一覧(読書位置などを含む)の外なら起動時に刈る | 行は残る。掃除のウインドウで「見つからない」として出て、利用者が消す | A1 qooViewer/ViewModels/BookRecordRelocator.swift:50-56、qooViewer/ViewModels/LibraryCleanupViewModel.swift:319-334、qooViewer/ViewModels/BookSavedDataEraser.swift:83-101、qooViewer/ViewModels/CollectionStore.swift:2150-2154、qooViewer/App/AppStores.swift:595-606 |
| (d) ゴミ箱(アプリの中) | 保存データは元のパスに残す(取り消しで戻せば何も起きない) | 取り消しで元どおり | C qooViewer/Services/FileOperations/FileSystemChange.swift:48-51 |
| (d) ゴミ箱(アプリの外) | 移動の検出はゴミ箱の中へ解けたものを「動いた」にしない(`locateAtRecordedPath`・`movedDestination` は `isInTrash` で nil)。掃除のウインドウでは「無い」 | 保存データは元のパスに残る | A1 qooViewer/ViewModels/BookSavedDataEraser.swift:88-90,113-114 |
| (d) ゴミ箱の中の本を開いた | 開くことは止めない。付け替え・ページの鍵の修理・識別子の補完はしない。読書位置・履歴などはそのパス(ゴミ箱の中)で残る | 読める。元の保存データは元のパスのまま | A1 qooViewer/ViewModels/AppState.swift:1634-1640,1709 |
| (e) ボリュームが繋がっていない | `ExternalMoveSweeper`・`NonBookFolderSweeper` は未接続とネットワークのボリュームの本を調べもしない(`isLocallyReachable`、マウント表だけ)。裏の解決は繋ぎに行かない。掃除のウインドウでは `.unknown` | 保存データはそのまま。外付けを繋いで開けば付いてくる | A1 qooViewer/ViewModels/ExternalMoveSweeper.swift:47,74-78、qooViewer/ViewModels/NonBookFolderSweeper.swift:53、qooViewer/Services/BookmarkResolution.swift:32-37、qooViewer/ViewModels/BookSavedDataEraser.swift:63-68,97-100 |
| (e) 外付けの挿す順で st_dev が変わる | ボリュームは UUID で同定、UUID が片方に無いときだけ st_dev。開いたときの補完で UUID の無い行を昇格 | 挿す順を変えても追従は外れない(UUID のある行) | C qooViewer/Services/FileNodeIdentifier.swift:12-37、A1 qooViewer/Services/FileNodeIdentifier.swift:85-107、qooViewer/ViewModels/AppState.swift:1685-1702 |
| (e) ネットワークボリューム | UUID が取れないことが多く st_dev で照合。起動時の外の移動の検出の対象外 | 共有の上で外で動いた本は、開いたときの inode の照合だけが頼り | C qooViewer/Services/FileNodeIdentifier.swift:33-34、A1 qooViewer/ViewModels/ExternalMoveSweeper.swift:74-78。不明: SMB で inode が移動の前後で保たれるかはこのリポジトリに実測・記述が無い(B が要る) |
| (f) 置き換え(アプリの中の「置き換える」) | 置き換えられた項目がゴミ箱へ行ったら、その保存データ一式をゴミ箱の中のパスへ付け替え(取り消しの `returnedFromTrash` で戻す)。ゴミ箱へ行かなかったら `BookSavedDataEraser` で一式を消す。移してきた本の保存データはその後で付け替わる | 置いた本は前の本の読書位置・ブックマークを引き継がない。⌘Z で戻る | A1 qooViewer/ViewModels/BookRecordRelocator.swift:42-53,102-115 |
| (f) 書き出しの置き換え | `created` だけを知らせる(保存データを消さない)。中身の変化は次に開いたときの指紋で分かる | 同じ本として扱われる | C qooViewer/Services/FileOperations/FileOperationService.swift:50-52 |
| (f) 置き換え(アプリの外) | 開いたときの指紋(`ContentFingerprint`: ページ数(除外前)・ファイルなら更新日時と大きさ、フォルダはページ数だけ)が読書位置と合わなければ、読書位置を捨てて先頭から、読み方向・見開き・拡大縮小は引き継ぎ、今もある鍵のブックマークは残す。レイアウトの行の指紋が合わなければ確認のアラート。メタデータ・コレクションの行には指紋の照合が無い | 1 ページ目から始まる。「The contents of this book may have changed.」(Keep Settings / Discard Settings)が出る | A1 qooViewer/Services/ContentFingerprint.swift:19-24,66-73、qooViewer/ViewModels/ViewerViewModel.swift:655-683,714-735、qooViewer/ViewModels/LayoutStore.swift:1283-1295、qooViewer/ViewModels/ViewerViewModel.swift:602-606、qooViewer/Views/ViewerView.swift:1857-1882、C CLAUDE.md:273 |
| (f) 本のフォルダが本でないフォルダになった | 起動時の `NonBookFolderSweeper` が、その場所にあって中を読み切れて本でないと確かめられたフォルダ(ローカル、外付けは記録した UUID が一致するもの)の保存データ一式を消す | 保存データが消える(通知なし) | A1 qooViewer/ViewModels/NonBookFolderSweeper.swift:22-69、qooViewer/ViewModels/BookSavedDataEraser.swift:124-175 |
| (g) リンクを通った bookID | `bookID` は開いたパスのまま(BookLoader はリンクを解かない)。ファイルブラウザからリンクを開くと先を解いて実在のパスで開く。スマートライブラリの本の id は登録した綴り(リンクの下)のまま | 開いた経路で `bookID` の綴りが変わる | A1 qooViewer/Services/BookLoader.swift:194、qooViewer/Views/FileBrowser/FileBrowserActions.swift:576-620、qooViewer/Services/SmartLibraryScanner.swift:46-62 |
| (g) 起動時の外の移動の検出と、リンクを通った bookID | `isSamePlace` は記録したパスのリンクも解いて比べる。コメントは、解いたブックマークはリンクの先の実在のパスになること、比べないと「起動のたびに実在のパスへ付け替え、リンクから開くと戻す」を繰り返したことを書く | 付け替えが起きない(リンクの綴りのまま保存データが残る) | A1 qooViewer/ViewModels/BookSavedDataEraser.swift:190-194、C 同 :186-189 |
| (g) リンク先を動かしてリンクを張り替えた | 式の上では: ブックマークは同じボリュームの中の移動を追って新しい実在のパスへ解け、記録したリンクのパスも張り替えたリンクで同じ実在のパスへ解けるので `isSamePlace` が真 → 付け替えない。開いたとき `bookID`(リンクのパス)の行があるので `reconcileBookIDIfMoved` も何もしない | 保存データがリンクの綴りのまま付いてくる | A1 qooViewer/ViewModels/BookSavedDataEraser.swift:190-194、qooViewer/ViewModels/LayoutStore.swift:207。ブックマークがリンクの先の実在のパスへ解ける点は C(:186-188 のコメントの観察)で、この調査では測っていない(B が要る) |
| (g) コレクション・フォルダの設定の比べ方との食い違い | コレクションの実在確認(`reportBooksFoundAtNewPaths`)と `FolderSettingBookmarks.movedFolders` は `comparablePath` だけで比べ、記録したパスのリンクを解かない | 不明: ブックマークが実在のパスへ解ける(上の C)なら、リンクの綴りで登録したコレクションの本・シークレット/スマートライブラリの対象フォルダは「動いた」と判定され、保存データとフォルダの設定が実在のパスへ書き換わるはず。実測が無い(B が要る) | A1 qooViewer/ViewModels/CollectionStore.swift:1821-1826、qooViewer/ViewModels/FolderSettingBookmarks.swift:56-63、qooViewer/App/AppStores.swift:532-545 |
| (g) 本のファイル自体がリンク | `FileNodeIdentifier.current` は `attributesOfItem(atPath:)` | 不明: 最後の成分がリンクのときリンク自身とリンク先のどちらの inode かは、このリポジトリに実測・記述が無い(B が要る) | A1 qooViewer/Services/FileNodeIdentifier.swift:64-77 |
| シークレットウインドウ・記録しない本 | 開いたときの追従・識別子の補完をしない。読書位置は行に触らず写しを使う。履歴・前回の本も書かない | 保存データは変わらない | A1 qooViewer/ViewModels/AppState.swift:1620,1640,1709,1759、qooViewer/ViewModels/ViewerViewModel.swift:696-710 |

### 1a-2. 最近開いた本の履歴(`RecentFilesStore`、UserDefaults `recentBookEntries` + 旧形式 `recentBookBookmarks`)

記録: 1 件 = セキュリティスコープ付きブックマーク + 最後に確かめたパス + フォルダか(A1 qooViewer/ViewModels/RecentFilesStore.swift:57-63)。記録は開き終えたとき、シークレットウインドウ・記録しない本以外(A1 qooViewer/ViewModels/AppState.swift:1759-1760)。重複は記録したパスの一致で外す(A1 RecentFilesStore.swift:219-221)。確かめ直し(`revalidate`、FileIO の上)の契機: 起動・アクティブ化・マウント/アンマウント(A1 RecentFilesStore.swift:113-151,662-688)、アプリの中の変更のうち履歴のパスに関わるもの(A1 qooViewer/App/AppStores.swift:697-699)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) アプリの中の移動・改名 | パスの付け替えはしない。関わる変更なら `scheduleRefresh` → `revalidate` がブックマークを解いた先のパスで書き直す | 履歴の名前が新しい名前になる | A1 qooViewer/App/AppStores.swift:697-699、RecentFilesStore.swift:758-761 |
| (a) 別ボリュームへの移動(アプリの中) | `revalidate` はブックマークが解けなければ行を落とす(マウント済みのボリュームのとき) | 不明: 別ボリュームへのコピー + 削除の後に元のブックマークが解けるかは OS の振る舞いで、測っていない。解けなければ行が消える | A1 RecentFilesStore.swift:740-757 |
| (b1)(b2) アプリの外の移動・改名 | 起動・アクティブ化の `revalidate` で、解いた先のパスへ書き直す | 戻ったときに新しい名前になる | A1 RecentFilesStore.swift:137-143,758-761 |
| (c) 削除 | `revalidate`: 解けない・実体が無い → 行を落とす(黙って)。開くとき(`resolveForOpening`): 解けない・無い → `.missing`(stat で ENOENT/ENOTDIR/EPERM/EACCES、または stat が成功)なら行を外して知らせる、それ以外の errno は `.timedOut` で行を残す | 行が一覧から消える。押したときは「“名前” can’t be found.」のトースト(窓が無ければアラート) | A1 RecentFilesStore.swift:745-757,312-339,342-383,396-424 |
| (d) ゴミ箱 | `revalidate` は `isInTrash` なら落とす。開くときは `.inTrash` で行を外して知らせる | 行が消える。押したときは「can’t be opened because it’s in the Trash.」 | A1 RecentFilesStore.swift:745,320,369-372 |
| (e) ボリュームが繋がっていない | `revalidate` はマウント表で未接続なら確かめずに残す。開くときは `.volumeNotConnected`(行は残す) | 行は残る。押すと「The volume for “名前” can’t be found.」 | A1 RecentFilesStore.swift:741-744,271-273,343-344,365-368 |
| (e) 応答しない共有 | 開くときの確かめは FileIO の上で期限つき(`CollectionItemOpenProbe.limit`)。過ぎたら `.timedOut`(行を残す)。裏の `revalidate` は FileIO の上で期限なし | 「The location of “名前” isn’t responding.」 | A1 RecentFilesStore.swift:258-261,277-283,377-379,683-684 |
| (f) 置き換え | 記録のたびに同じパスの行を外して先頭に新しいブックマークで入れ直す。外での置き換えの後にブックマークがどこへ解けるかは OS の振る舞い | 不明: 置き換え後に古いブックマークが新しいファイルへ解けるか(B が要る) | A1 RecentFilesStore.swift:219-228 |
| (g) リンク | 記録するパスは開いた URL のパス。`revalidate` は解いたブックマークのパスで書き直す | 不明: リンクで開いた本の行が、確かめ直しの後に実在のパスの表示へ変わるか(ブックマークが実在のパスへ解けるかは C の観察のみ、qooViewer/ViewModels/BookSavedDataEraser.swift:186-188) | A1 RecentFilesStore.swift:225,760-761 |
| 取り消し | 履歴の削除は控えを取り、⌘Z で元の位置へ戻す(同じ本を開き直していれば戻さない) | 消した履歴が戻る | A1 RecentFilesStore.swift:536-597 |

### 1a-3. 前回開いていた本(`LastActiveBookStore`、UserDefaults `qooViewer.lastActiveBookBookmark`)

記録: キーウインドウの本のブックマーク 1 つ。同じパスでも `FileNodeIdentifier` が変わっていれば作り直す。シークレットウインドウ・記録しない本では記録もクリアもしない(A1 qooViewer/ViewModels/LastActiveBookStore.swift:38-61、qooViewer/Views/ContentView.swift:1505-1520)。使うのは設定「起動時に前回の本を開く」が ON の起動時だけ(A1 ContentView.swift:1075-1094)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a)(b) 移動・改名 | 記録はブックマークなので付け替えない。起動時に解いた先(FileIO、期限 2 秒)を開き、開いたときの追従(1a-1)が保存データを付ける | 移した先の本が開く | A1 LastActiveBookStore.swift:100-115、ContentView.swift:1533-1584 |
| (c) 削除 | 解けない・実体が無い → nil | ホームのまま(知らせなし) | A1 LastActiveBookStore.swift:103,113、C ContentView.swift:1531-1532 |
| (d) ゴミ箱 | `isInTrash` なら nil | ホームのまま | A1 LastActiveBookStore.swift:104-105 |
| (e) 未接続・応答しない | 繋ぎに行かずに解決(失敗 → nil)。期限 2 秒を過ぎたら諦める | ホームのまま | A1 LastActiveBookStore.swift:101-103、ContentView.swift:1543-1562,1584 |
| (f) 置き換え | 記録時: 同じパスでも inode が違えばブックマークを作り直す。起動時: 読書位置に記録した更新日時・大きさと違えば開き直さない(フォルダも更新日時で比べる ―― 1a-1 の指紋と違う) | ホームのまま | A1 LastActiveBookStore.swift:32-48、ContentView.swift:1565-1580 |
| (g) リンク | 記録は `currentBook.sourceURL` のブックマーク | 不明: 解いた先がリンクの綴りか実在のパスか(B が要る) | A1 ContentView.swift:1516-1517 |

### 1a-4. フォルダのアクセスの許可(`FolderAccessStore`、UserDefaults `qooViewer.grantedFolderBookmarks`)

記録: セキュリティスコープ付きブックマークの配列だけ。書き直さない(古くなったブックマークも作ったときのまま)。メモリに「ブックマーク → 開いたパス」と開いた URL を持つ(A1 qooViewer/ViewModels/FolderAccessStore.swift:107-128,113、C 同 :218-221)。解決の契機: 起動(裏で)、マウント/アンマウント、アプリの中の移動(A1 同 :135-150,172-177)。**アクティブ化では解き直さない**(同 init に `didBecomeActive` の購読が無い。A1 :135-150)。配下かの判定は `isPathCovered`(`standardizedFileURL` + 先頭の `private` を外した構成要素の前方一致。リンクは解かない)(A1 :296-342)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) 許可したフォルダ(か祖先)をアプリの中で移動・改名 | `handleFileSystemChange`: 動いた許可だけ閉じて `reloadInBackground` で解き直す(ブックマークが移動を追う)→ 新しいパスで開く | 許可が新しい場所で効き続ける | A1 FolderAccessStore.swift:168-177,364-425 |
| (b1) 閉じている間の移動 | 起動時の解決で、ブックマークの解けた先のパスで開く | 許可が付いてくる | A1 FolderAccessStore.swift:381-398,451-460 |
| (b2) 起動中の移動 | 次のマウント/アンマウント・アプリの中の移動まで解き直さない。その間 `isPathCovered` は古いパスで答える | 不明: 移った先の本が「許可なし」扱いになる期間に、開いたままのスコープでどこまで読めるかはこのリポジトリに実測・記述が無い | A1 FolderAccessStore.swift:135-150,296-308 |
| (c) 削除 | 次の解決で解けなければ一覧(`entries`)に入らず、環境設定の行の状態は `.unresolvable` | 環境設定「アクセス権」で「解決できない」状態の行(取り消せる) | A1 FolderAccessStore.swift:64-79,272-291 |
| (d) ゴミ箱 | ゴミ箱の判定は無い(`isInTrash` を呼ばない)。ブックマークがゴミ箱の中へ解ければそのパスで開く | 不明: 環境設定でどう見えるか(パスがゴミ箱の中として出るはずだが画面は確かめていない) | A1 FolderAccessStore.swift 全体(`isInTrash` の呼び出し無し、`git grep` で確認)、:451-460 |
| (e) ボリュームが繋がっていない | 外れたボリュームの上の許可を閉じて一覧から外し、状態は `.notConnected`。付けたら解き直す | 「繋がっていない」状態の行。繋げば自動で効く | A1 FolderAccessStore.swift:142-149,370-385,280-282 |
| (e) ネットワーク | ネットワーク上の許可は 1 件ずつ FileIO で裏で解く(状態 `.resolving`)。解けるまで `isPathCovered` は false(先に「ある」と答えない) | 起動直後、共有の上の許可が効くまで少し遅れる | A1 FolderAccessStore.swift:391-425、C 同 :356-359 |
| (f) 同じパスに別のフォルダ | 照合はブックマークの解決結果だけ | 不明: 作り直したフォルダへ古いブックマークが解けるか(B が要る) | A1 FolderAccessStore.swift:439 |
| (g) リンク | 許可の追加はパネルで選んだ URL でブックマークを作り、解いた先で開く。`isPathCovered` は文字列の構成要素で比べ、リンクを解かない | 不明: リンクの綴りの本のパスが、実在のパスで開いた許可の「配下」と判定されない場合があるはずだが、実測が無い(B が要る) | A1 FolderAccessStore.swift:202-245,336-342 |

### 1a-5. シークレットフォルダ(`SecretFolderStore`、UserDefaults `qooViewer.secretFolders`)

記録: パスだけ(`MountTable.normalized`)。比べる形は `/private` を外し NFC・末尾の `/` を揃えたもの(`comparable`)。リンクは解かない(A1 qooViewer/ViewModels/SecretFolderStore.swift:16-18,48,93-99)。本が中にあるかは開いたときに `sourceURL.path` で 1 度だけ判定(A1 qooViewer/ViewModels/AppState.swift:1571)。控えのブックマークは `FolderSettingBookmarks`(A1 qooViewer/App/AppStores.swift:512-518)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) フォルダ(か祖先)をアプリの中で移動・改名 | `relocate(using:)` がパスを付け替え(重なれば 1 つに) | シークレットのまま付いてくる | A1 SecretFolderStore.swift:142-151、qooViewer/App/AppStores.swift:676 |
| (b1)(b2) アプリの外の移動 | 起動時・アクティブ化・マウントで `FolderSettingBookmarks.movedFolders`(ローカルのみ、ゴミ箱の中は除く)→ `relocate` | 戻ったときに付いてくる | A1 qooViewer/ViewModels/FolderSettingBookmarks.swift:52-66,80-83、AppStores.swift:343,365-371,532-545 |
| (b) ネットワーク・未接続のボリュームの上 | 控えを作らず解かない → 外での移動に付いていかない | 移した先の本は記録される(シークレットではなくなる) | A1 FolderSettingBookmarks.swift:34,57,80-83 |
| (c)(d) 削除・ゴミ箱 | パスは消さない(ゴミ箱は「動いた」にしない)。保存データの読み込みでも無いフォルダを落とさない | 一覧に残る。同じパスに作ったフォルダもシークレット | A1 SecretFolderStore.swift:153-167、FolderSettingBookmarks.swift:59 |
| (e) ボリュームが繋がっていない | パスの比較だけなので影響なし | — | A1 SecretFolderStore.swift:64-88 |
| (f) 同じパスに別のフォルダ | パスで判定 | 新しいフォルダの本も記録されない | A1 SecretFolderStore.swift:75-79 |
| (g) リンク | 本の判定は開いた `sourceURL.path` の文字列で、リンクを解かない。ファイルブラウザはリンクを解いて実在のパスで開く(1a-1 (g)) | 不明: リンクの綴りで開いた本と、実在のパスで登録したシークレットフォルダが一致しない場合(またはその逆)があるはずだが実測は無い。リンクの綴りで登録した場合は 1a-1 (g) の `movedFolders` の食い違いで実在のパスへ書き換わりうる(B が要る) | A1 qooViewer/ViewModels/AppState.swift:1571、SecretFolderStore.swift:97-99、FolderSettingBookmarks.swift:60 |
| 機能の OFF との関係 | 付け替えはどの機能の ON/OFF にもよらない(`handleFileSystemChange` と追従は無条件) | — | A1 qooViewer/App/AppStores.swift:672-683,532-545 |

## Part 1b — コレクション側の機能・ファイルブラウザ・自動リネーム・キャッシュ

対象のコミット: ee5797ab。参照は `qooViewer/` からの相対パス:行(CLAUDE.md・docs は明記)。証拠の記号は docs/development-flow.md §4(A1 = コードを読んだ、C = 文書の引用)。
出来事の記号: (a) アプリの中での移動・改名(ファイルブラウザの操作・取り消し/やり直し・自動リネーム → `FileSystemChange`)、(b) アプリの外(Finder)での移動・改名(b1 アプリを閉じている間 / b2 起動中)、(c) 削除、(d) ゴミ箱へ移動、(e) ボリュームが繋がっていない・ネットワークに届かない、(f) 同じパスが別のファイルに置き換わった、(g) シンボリックリンク経由で届く項目と、リンク先の移動・リンクの張り替え。

### 0. 共通の土台(以下の表が参照する)

| 項目 | 内容 | 証拠 |
|---|---|---|
| アプリの中の変更の配り方 | `FileSystemChangeCenter.report` が 80ms まとめてメインで配る。`AppStores.handleFileSystemChange` が、コーパス → よく使う項目 → スマートライブラリの対象フォルダ → シークレットフォルダ → 自動リネームの除外パス → フォルダの許可 → `FolderSettingBookmarks` → 自動リネームの対象 → 自動登録フォルダ(`relocateAutoFolders`、書き換えたら走査を予約)→ カタログ → `BookRecordRelocator.apply` の順に当て、付け替えが済んだ後で、コレクションの本のパスに関わる変更のときだけ実在確認をやり直す | A1 Services/FileOperations/FileSystemChange.swift:262-286、App/AppStores.swift:672-701 |
| ウインドウごとの受け手 | `FileBrowserState` と `SidePanelBrowserState` はそれぞれ自分で `changeCenter.changes` を購読する | A1 ViewModels/FileBrowserState.swift:774-776、ViewModels/SidePanelBrowserState.swift:246-248 |
| 付け替えの規則 | 起きた順につなぐ(`relocatedPath`)。アプリの外で見つけた移動は同じ時点の写し(`foundOutsideTheApp`、いちばん深く当たる組を 1 つだけ) | A1 FileSystemChange.swift:23-33,58-64,85-110 |
| 保存データの付け替え | `BookRecordRelocator.apply`: 置き換えでゴミ箱へ行かなかった項目の保存データは消す(`eraseReplaced` → `BookSavedDataEraser.deleteAllData`)、ゴミ箱へ行ったものはゴミ箱の中のパスへ付け替え、取り消しで戻す(`returnedFromTrash`)。計画は FileIO の上(`BookRelocationPlan.make`、別ボリュームなら inode とブックマークを取り直す)。4 ストア + 読書位置 + 表紙の控えへ当てる | A1 ViewModels/BookRecordRelocator.swift:35-88,102-115、Services/BookRelocation.swift:74-97 |
| 移った先に行があるとき | そのストアでは付け替えない(付け替えの後の姿で判定) | A1 Services/BookRelocation.swift:47-70 |
| アプリの外での移動の見つけ方(コレクションの本) | ライブラリ機能 ON なら、コレクションの実在確認(`reportBooksFoundAtNewPaths`)が見つけて `AppStores.relocateBooksMovedOutsideTheApp` へ渡す。開いている本は見送り、同じ古いパスはこの起動中 1 回だけ試す | A1 ViewModels/CollectionStore.swift:1811-1833、App/AppStores.swift:315-318,577-588、ViewModels/ExternalMoveSweeper.swift:61-70 |
| アプリの外での移動の見つけ方(パスで持つフォルダの設定) | `FolderSettingBookmarks`(パス → ブックマークの控え、UserDefaults `qooViewer.folderSettingBookmarks`)。対象 = シークレットフォルダ・スマートライブラリの対象フォルダ・コレクションの自動登録フォルダ(`folderSettingPaths`)。**よく使う項目・自動リネームの対象は入っていない**。起動時・アクティブ化・マウントのたびに `movedFolders`(繋がっていない・ネットワークのボリュームのものは解かない。ゴミ箱の中へ解けたものは「動いた」にしない)→ 各ストアの `relocate` と本の保存データの付け替え | A1 ViewModels/FolderSettingBookmarks.swift:3-13,27-49,52-66,80-83、App/AppStores.swift:342-343,355-380,513-545 |

### 1. コレクションとコレクションの本(`BookCollection` / `CollectionItem`)

記録: 本ごとの行に `bookID`(登録時のパス)・セキュリティスコープ付きブックマーク・inode/デバイス番号/ボリューム UUID・`title`(A1 Models/CollectionItem.swift:27-71)。実在確認の結果 `locationByItemID`(メモリのみ)。判定は `BookLocationResolver.resolve` → `.found` / `.missing` / `.volumeUnavailable` / `.unreachable`(A1 Services/BookLocationResolver.swift:12-36,80-115)。
実在確認の契機: ストアの init(起動)・アプリのアクティブ化・マウント/アンマウント(A1 ViewModels/CollectionStore.swift:111-126)、アプリの中の変更のうち本のパスに関わるもの(A1 App/AppStores.swift:693-696)、自動登録フォルダの FSEvents の後(同期しているコレクションがあるときだけ。A1 Services/CollectionAutoFolderScanner.swift:285-288,387-392)、同期の設定の変更(A1 CollectionStore.swift:1389,1401)。確かめは FileIO の上(A1 CollectionStore.swift:1714-1768)。ライブラリ機能 OFF の間は走らない(A1 CollectionStore.swift:1678-1680)。

| 出来事 | コードがすること(検出 → 書き換え/削除、いつ) | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) アプリの中の移動・改名 | `BookRecordRelocator.apply` → `CollectionStore.applyBookRelocation` が `bookID` を新しいパスへ、題がファイル名由来なら `title` も、別ボリュームなら識別子とブックマークを取り直した値へ。覚えている場所(`locationByItemID`)も `relocateFoundLocations` で同時に付け替え。後で実在確認をやり直す | 棚の本はそのまま並び、キャプション(ファイル名表示)が新しい名前になる | A1 ViewModels/CollectionStore.swift:1558-1583,1413-1446、App/AppStores.swift:682-696 |
| (a) 取り消し・やり直し | 取り消しも `FileOperationService` を通り同じ付け替え | 同上(元のパスへ戻る) | C Services/BookRelocation.swift:19(コードのコメント) |
| (b1) アプリを閉じている間の Finder での移動 | 起動時の実在確認で、ブックマークが別の場所へ解ける(`.found(url)` で `comparablePath(url) != comparablePath(bookID)`)本を `onBooksFoundAtNewPaths` で知らせ、`BookRecordRelocator` が同時の写しとして付け替える。ライブラリ機能 OFF なら起動後の `ExternalMoveSweeper` がコレクションの本も含めて同じことをする(`skipsCollectionBooks` = 機能の値) | 次の起動で、棚の本が新しい名前・新しいパスで並ぶ(開いている本は見送り) | A1 CollectionStore.swift:1817-1833、App/AppStores.swift:344-349,577-588 |
| (b2) 起動中の Finder での移動 | Finder から戻ったアクティブ化で実在確認 → 同上。ブックマークが同じボリュームの中の移動を追う前提。別ボリュームへの移動は inode もブックマークも追えず `.missing` | 戻ったときに付いていく。別ボリュームへ移したものは淡く「見つからない」 | A1 CollectionStore.swift:116-120、C Services/BookLocationResolver.swift:15-17、C Services/BookRelocation.swift:8-9 |
| (b) 本を開いたときの追従 | `reconcileBookIDIfMoved`: 開いた本のパスに行が無く、`FileNodeIdentifier`(inode + ボリューム)が一致する行があれば、`bookID` と `title` を書き換える(ライブラリ機能 OFF でも動く) | 開いた本の棚の行が付いてくる | A1 CollectionStore.swift:1532-1548、C App/AppStores.swift:431-433 |
| (c) 削除(アプリの中) | `FileSystemChange.removed` は付け替えも削除もしない(`BookRecordRelocator` が読むのは relocations / replaced / replacedIntoTrash / returnedFromTrash)。実在確認で `.missing` | 淡く表示、開くと「見つからない」の題のアラート(削除の提案は同期していないコレクションで、書けるウインドウのときだけ) | A1 BookRecordRelocator.swift:50-56、Views/Welcome/CollectionDetailView.swift:122-146 |
| (c) 削除(アプリの外) | 同じ判定(`.missing` は「ボリュームは付いているのにどの手がかりでも届かない」)。起動時の掃除(設定 `offersRemovingMissingCollectionBooks`、既定 OFF)だけが `.missing` の本を外すか尋ねる(同期しているコレクションの本は除く)。シークレットウインドウでは尋ねない | 次のアクティブ化から淡く表示。設定が ON なら起動時に外すか尋ねるシート | A1 BookLocationResolver.swift:15-18,111-114、Views/ContentView.swift:1119-1138、CollectionStore.swift:2051-2085 |
| (d) ゴミ箱(アプリの中・外とも) | ブックマークはゴミ箱の中まで追うが、`isInTrash`(パスの成分に `.Trash` / `.Trashes`)なら「ある」に数えず、記録したパスにも無ければ `.missing`。開く入口(`existingURL`)もゴミ箱の中なら開かない。保存データは元のパスのまま残る | 淡く「見つからない」。ゴミ箱から戻せば(取り消しでも)また見つかる | A1 BookLocationResolver.swift:99-102,119-121、CollectionStore.swift:1624-1633、C FileSystemChange.swift:48-51 |
| (d) 同期しているコレクションでのゴミ箱 | `.missing` かつブックマークがゴミ箱の中へ解ける本は `inTrashItemIDs` に入り、同期の確認の一覧に出さない | 確認の一覧には出ず、淡く出るだけ | A1 CollectionStore.swift:1740-1744,1974-1976 |
| (e) ボリュームが繋がっていない | 裏の解決は繋ぎに行かない(`.withoutMounting`)。記録した UUID がマウント中のローカルのボリュームに無ければ `.volumeUnavailable`。UUID の無い行は `/Volumes/<名前>` のマウントの有無で判定(パスに触らない)。起動時の掃除・同期の一覧の対象外 | 淡く、開くと「ボリュームが繋がっていない」旨の題(削除は勧めない) | A1 BookLocationResolver.swift:19-20,71-76,172-186、Services/BookmarkResolution.swift:32-37、CollectionDetailView.swift:123-130 |
| (e) 開く操作 | `CollectionItemOpenProbe` は `.userOpen`(繋ぎに行く)で解決、FileIO の上、期限 45 秒。過ぎたら鳴らして待つのをやめる | 眠った共有は開くときに繋がる。返らなければ待つのをやめる | A1 Views/Welcome/CollectionItemOpening.swift:14-18,48-63 |
| (e) 応答しない共有 | 実在確認は FileIO の上(協調スレッドを塞がない)。マウント一覧は `getmntinfo_r_np(MNT_NOWAIT)` | 棚の他の本の確認は止まらない(その共有の本の確認は返るまで待つ) | C BookLocationResolver.swift:56-70、A1 CollectionStore.swift:1714-1728 |
| (f) 同じパスが別のファイルに(アプリの中の「置き換える」) | 置き換えられた項目がゴミ箱へ行ったなら保存データ一式をゴミ箱の中のパスへ付け替え、行かなかったなら `BookSavedDataEraser` で一式を消す(コレクションの行を含む) | 置いた本は前の本の所属を引き継がない。⌘Z で戻すと行も戻る | A1 BookRecordRelocator.swift:42-51,102-115、C FileSystemChange.swift:38-51 |
| (f) 同じパスが別のファイルに(アプリの外) | 中身の指紋による照合はコレクションの行には無い(`BookLocationResolver` はブックマークの解決結果と `fileExists` だけを見る)。ブックマークが解けなければ記録したパスに何かある時点で `.unreachable`。ブックマークが置き換えた先へ解けるかどうかは OS の振る舞い | 不明: 置き換え後にブックマークがどこへ解けるかは OS の振る舞いで、コードからは決まらない(B が要る)。解けなければ淡く「読めない」 | A1 BookLocationResolver.swift:96-111 |
| (g) リンク経由で登録した本 | 登録時の `bookID` は渡された URL のパス(リンクのパスのまま。`insertItems` は `pending.url.path`)。ブックマークは `url.bookmarkData` で作る。実在確認で別の場所へ解けたかの比較は `BookExistenceProbe.comparablePath`(NFC・`/private`・末尾の `/` だけ揃え、リンクは解かない)。一方 `isSamePlace` のコメントは「記録したパスがリンクを通っているとき、解いた場所はリンクの先の実在のパスになる」と書き、`ExternalMoveSweeper` 側はリンクも解いて比べる | 不明: ブックマークがリンクの先の実在のパスへ解ける場合(isSamePlace のコメントの観察)、コレクションの実在確認は `comparablePath` だけで比べるので、リンクのパス → 実在のパスへの「移動」として保存データ一式を付け替えるはずだが、実測は無い(B が要る)。リンクの張り替え・リンク先の移動に付いていく仕組みはコレクションの行には無い(読んだ範囲で該当コードなし) | A1 CollectionStore.swift:1025-1046,1128-1131,1821-1826、ViewModels/BookSavedDataEraser.swift:186-203 |
| (g) 識別子 | `FileNodeIdentifier.current` は `FileManager.attributesOfItem(atPath:)` で inode を取る | 不明: リンクのパスで取ったときにリンク自身とリンク先のどちらの inode になるかは OS の振る舞い(B が要る) | A1 Services/FileNodeIdentifier.swift:64-77 |

### 2. 自動登録フォルダと同期フォルダ(`BookCollection.autoFolderPath` / `autoFolderSyncs` / `autoFolderVolume`)

記録: パスの文字列(実体のパス。`AutoFolder.canonical` が FileIO の上でリンクを解き、ローカルならディスクの綴りに。ネットワークの段で止まる)・同期の有無・ボリュームの同定(同期フォルダが在るのを初めて見たときに記録)。控えのブックマークは `FolderSettingBookmarks` にある(A1 Models/BookCollection.swift:48-68、ViewModels/CollectionStore.swift:1339-1368、C CLAUDE.md:346-348)。
走査(`CollectionAutoFolderScanner`): 契機はアクティブ化・マウント・画面の表示・FSEvents。許可(`FolderAccessStore.isPathCovered`)の無いフォルダは黙って見送る。**足すだけ**(A1 Services/CollectionAutoFolderScanner.swift:5-13,45-48,116-129,165-198、C CLAUDE.md:337-338)。
同期フォルダの様子(`syncFolderStatus`): 記録したボリュームがその位置に無い → `.unknown`、許可が無い → `.unknown`、在る → `.present`、ブックマークが解ける(動いた・ゴミ箱の中)→ `.unknown`、ブックマークが「そのファイルは無い」→ `.missing`。記録・ブックマークが無ければ在るときだけ `.present`(A1 CollectionStore.swift:1881-1919)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) フォルダ自身・祖先の移動・改名(アプリの中) | `relocateAutoFolders` がパスを付け替え、`autoFolderVolume` を nil に(次に在るのを見たときに取り直す)、覚えている本の場所も同時に付け替え、走査を予約。`FolderSettingBookmarks.relocate` も鍵を移す。ライブラリ機能 OFF でも付け替える | 自動登録・同期が新しい場所で続く。同期の確認の一覧に余計な本は出ない | A1 CollectionStore.swift:1404-1446、App/AppStores.swift:679-682、FolderSettingBookmarks.swift:69-78 |
| (b1)(b2) アプリの外での移動・改名 | `FolderSettingBookmarks.movedFolders` が控えのブックマークを解き、記録と違えば同時の写しで `relocateAutoFolders` へ。契機は起動時(フォルダの許可の解決を期限まで待ってから)・アクティブ化・マウント。控えはアプリを離れるとき・設定の直後に作る | 起動時・戻ったときに付いていく | A1 App/AppStores.swift:332-343,355-380,532-545 |
| (b) ネットワーク上・繋がっていないボリュームのフォルダ | 控えのブックマークを作らず、解きもしない(`isReachable`)→ アプリの外での移動には付いていかない | 不明: 付いていかない場合に画面に何が出るかは、同期なら `.unknown`(何もしない)、足すだけなら走査が本を見つけないだけ。古いコメントは「移動・リネームすると自動登録は静かに止まる」と書く(FolderSettingBookmarks より前のコメントで、ローカルについては今のコードと食い違う) | A1 FolderSettingBookmarks.swift:34,57,80-83、C Models/BookCollection.swift:43-44 |
| (c) フォルダの削除 | 同期: `.missing` → `missingSyncFolderCollectionIDs` → 確認の一覧の「同期フォルダが見つからないコレクション」(チェックしたものを削除、取り消せる)。足すだけ: 走査が本を見つけないだけ(何も消さない) | 同期: 帯と左ペインの印 →「確認…」のシート。足すだけ: 何も起きない | A1 CollectionStore.swift:1912-1918,1933-1957,2090-2111,2138-2144、C CLAUDE.md:340-345 |
| (c) フォルダの中の本の削除 | 同期: 本が `.missing`(ゴミ箱の外)なら確認の一覧へ(`syncReviewItems`、同期フォルダが在るときだけ)。足すだけ: §1 と同じ | 同期: 「見つからない」理由で一覧に出る | A1 CollectionStore.swift:1959-1980 |
| (d) フォルダをゴミ箱へ | アプリの中: `removed` だけで `relocateAutoFolders` は動かない(relocations が空)→ パスは元のまま。様子は、ブックマークがゴミ箱の中へ解けるので `.unknown`。アプリの外: `movedFolders` はゴミ箱の中へ解けたものを「動いた」にしない → 同じ | 何も尋ねない(同期フォルダの削除候補にもならない) | A1 CollectionStore.swift:1413-1414,1912-1913、FolderSettingBookmarks.swift:58-59、C CLAUDE.md:342-343 |
| (d) フォルダの中の本をゴミ箱へ | 同期: 尋ねない(§1 の (d))。足すだけ: §1 と同じ | 淡く出るだけ | A1 CollectionStore.swift:1974-1976 |
| (d) 同期フォルダの外へ本を移す | `.found` で見つかった場所がフォルダの直下でない(`DirectChildMatcher`: NFC と `/private` だけ揃えた親のパスの比較)→ `.outsideFolder` として確認の一覧へ | 「フォルダの外」の理由で一覧に出る | A1 CollectionStore.swift:1466-1492,1972-1973 |
| (e) ボリュームが繋がっていない | 同期: 記録したボリュームがその位置に無い(`isOnAnUnmountedVolume` / `volumeIdentifier` 不一致)→ `.unknown`。走査は 1 フォルダ 30 秒の期限で次へ、FSEvents の生成は待たない | 何も尋ねない。本は増えない | A1 CollectionStore.swift:1904-1907、CollectionAutoFolderScanner.swift:67-68,179-185,212-259 |
| (e) ネットワーク | FSEvents は飛ばないので、アクティブ化・画面の表示の契機の走査だけ | 共有の上のフォルダへの追加は戻ったとき・見に来たときに反映 | C CollectionAutoFolderScanner.swift:20-22、C Services/FolderChangeWatcher.swift:33-36 |
| (f) 同じパスに別のフォルダ | 様子はパスとボリュームの同定だけで決まる(同じボリュームで同じパスなら `.present`)。同じ位置に別のボリュームが繋がっていれば `.unknown` | 同じパスに作り直したフォルダはそのまま同期の相手になる(移動後に元のパスへ作り直した場合は範囲外と明記) | A1 CollectionStore.swift:1906-1911、C Models/BookCollection.swift:63-64、C CLAUDE.md:349-350 |
| (g) リンクで指定したフォルダ | 設定する入口はすべて `AutoFolder.canonical` を通り、リンクを解いた実体のパスで持つ(ネットワークの段の手前まで)。以後リンクは参照しない | リンクを張り替えても、登録は解いた時点の実体のフォルダのまま | A1 CollectionStore.swift:1339-1368、C CLAUDE.md:346-348 |
| (g) フォルダの中のリンクの本 | 同期の確認の範囲外と明記 | 一覧に出る・出ないがずれるだけ | C CLAUDE.md:349 |

### 3. スマートライブラリの対象フォルダとカタログ

記録: 対象フォルダはパスだけ(`MountTable.normalized(url.standardizedFileURL.path)`、UserDefaults)。許可は `FolderAccessStore`。カタログは走査の結果(本ごとの id = パス)を Application Support/SmartLibrary/catalog.json に保存し、次の表示で先に出す。本ごとの識別子の記録は無い(A1 ViewModels/SmartLibraryStore.swift:176-189、ViewModels/SmartLibraryCatalog.swift:183-188、C CLAUDE.md:580-582)。
走査し直す契機: ペインが出たとき(探した結果があれば使い回す)・「読み直す」・マウント/アンマウント・フォルダの許可が開いた・アプリの中の変更が対象フォルダの中・対象フォルダの一覧の変更。**アプリの外の変化では探し直さない**(A1 SmartLibraryCatalog.swift:154-181,223-238,270-274,316-343、C SmartLibraryCatalog.swift:278-279)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) 対象フォルダの移動・改名(アプリの中) | `SmartLibraryStore.relocate` がパスを付け替え(重なれば 1 つに)。カタログは前の走査結果を捨てて探し直す。機能 OFF でも `relocate` は動く | 対象フォルダが付いていく | A1 SmartLibraryStore.swift:196-213、App/AppStores.swift:675,683、C CLAUDE.md:585(「only `SmartLibraryStore.relocate` keeps running」) |
| (a) 対象フォルダの中の本の移動・改名(アプリの中) | カタログは探し直す(対象フォルダの中なら)。本の保存データは `BookRecordRelocator`(§0)。コーパスの記録も `MetadataCorpusStore.relocate` で付け替え | 一覧が新しい名前で出る | A1 SmartLibraryCatalog.swift:316-326、ViewModels/MetadataCorpusStore.swift:103-121 |
| (b1) 閉じている間の Finder での移動(対象フォルダ) | 起動時に `FolderSettingBookmarks` が付いていかせる(ローカルのみ) | 起動時に付いていく | A1 App/AppStores.swift:532-545 |
| (b1) 閉じている間の Finder での移動(中の本) | 起動後最初の表示で catalog.json の古い一覧を先に出し、走査の結果で置き換える | 一瞬古い一覧、その後新しい一覧 | A1 SmartLibraryCatalog.swift:236-237,464-480 |
| (b2) 起動中の Finder での移動(中の本) | 探し直さない(前の結果を使い回す)。開く直前に `SmartBookOpenProbe.presence`(パスの `stat`)で確かめる | 一覧は古いまま。開くと「見つからない」(ボリュームが繋がっていない・無い・読めないを書き分け)。「読み直す」で直る | A1 SmartLibraryCatalog.swift:227-237,378、Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:5-11,28-36、C SmartLibraryCatalog.swift:278-279 |
| (b2) 起動中の Finder での移動(対象フォルダ) | アクティブ化で `FolderSettingBookmarks` が付け替え → `store.$folders` の変化で探し直す | 戻ったときに付いていく | A1 App/AppStores.swift:366-368,537-539、SmartLibraryCatalog.swift:333 |
| (c) 対象フォルダ・中の本の削除 | 対象フォルダの登録は消さない(列挙が何も返さない)。アプリの中の削除はコーパスの記録から外れる(`relocate` で付け替わらない消えた項目は落とす)。中の本は探し直したときに一覧から消える | 対象フォルダの本が無くなる | A1 Services/SmartLibraryScanner.swift:108-114、MetadataCorpusStore.swift:108-115 |
| (d) ゴミ箱 | アプリの中: 削除と同じ(`removed`)。アプリの外の対象フォルダ: `movedFolders` がゴミ箱の中を「動いた」にしない → パスはそのまま | 同上 | A1 FolderSettingBookmarks.swift:58-59 |
| (e) ボリュームが繋がっていない | マウント/アンマウントで前の結果を捨てて探し直す。走査は対象フォルダを列挙できなければ何も返さない。開く直前は `isOnAnUnmountedVolume` で「繋がっていない」 | 繋がっていない対象フォルダの本は並ばない。開こうとすると「ボリュームが繋がっていない」 | A1 SmartLibraryCatalog.swift:154-173、SmartBookOpenProbe.swift:28-29 |
| (e) ネットワーク | 走査・タグの読み取りに期限は無く、止めるのは「読み直す」・ボリュームの着脱・機能 OFF | 応答しない共有では読み込み中のまま | C SmartLibraryScanner.swift:86-90 |
| (f) 同じパスが別のファイルに | 本はパスで並ぶだけで同一性の照合は無い。表紙のキャッシュの鍵は inode・更新日時・大きさを含むので別の絵になる | 新しいファイルが同じ本として並ぶ(保存データはパスで引くので前の本のものが付く) | A1 SmartLibraryScanner.swift:17-30、Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:11-48 |
| (g) 対象フォルダの中のリンク | 列挙で記号リンクの項目は飛ばす | リンクの本は並ばない | A1 SmartLibraryScanner.swift:141 |
| (g) リンクで指定した対象フォルダ | 対象フォルダは登録した綴りで持ち、列挙が実在のパスを返しても `pathRespeller` で登録した綴りへ戻すので、本の id はリンクの綴りの下になる | リンクを張り替えると、次に探したとき新しい先の本が同じ綴りの id で並ぶ | A1 SmartLibraryScanner.swift:46-62,121、SmartLibraryStore.swift:182-189 |

### 4. よく使う項目(`FavoriteLocationStore`)

記録: パスだけ(`MountTable.normalized(standardizedFileURL.path)`、UserDefaults)。許可は `FolderAccessStore`(A1 ViewModels/FavoriteLocationStore.swift:7-11,103-105)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) 移動・改名(アプリの中) | `relocate` が自身・配下の登録を付け替え、移った先が登録済みなら重なったほうを外す | ツリーの行が新しい名前で残る | A1 FavoriteLocationStore.swift:130-150、App/AppStores.swift:674 |
| (b1)(b2) アプリの外での移動 | 付け替えない(`folderSettingPaths` に入っていない)。行を押すと読み込みが `notFound` になり、残っている祖先のフォルダへ退避する | 行は古い名前のまま。押すと祖先が出る | A1 App/AppStores.swift:513-518、ViewModels/FileBrowserState.swift:1101-1107、C FavoriteLocationStore.swift:131-132 |
| (c) 削除 | 何もしない(登録は残る)。押すと祖先へ退避 | 同上 | A1 FileBrowserState.swift:1101-1107 |
| (d) ゴミ箱(アプリの中) | 登録を残す(取り消しで戻る) | 行は残り、押すと祖先へ | C FavoriteLocationStore.swift:131-132 |
| (e) ボリュームが繋がっていない | 読み込みが `volumeUnavailable` なら祖先へ退避 | 押すと祖先(ボリュームの外)が出る | A1 FileBrowserState.swift:1101-1107 |
| (e) ネットワーク | 自動リネームの対象にできない理由として使われる(§6) | — | A1 Services/AutoRename/AutoRenameService.swift:429-433 |
| (f) 同じパスに別のフォルダ | 照合は無い(パスだけ) | 新しいフォルダが同じ行で出る | A1 FavoriteLocationStore.swift:7-11 |
| (g) リンクを登録 | 登録はリンクの綴り(`standardizedFileURL` はリンクを解かない)。ツリーは FSEvents の実在のパスを `FileBrowserTreeWatchPlan` で行のパスへ読み替える。リンクの先がネットワーク上なら見張らない | リンクの行の下の変化も反映される。張り替えれば新しい先の中身が出る | A1 Models/FileBrowserTreeWatchPlan.swift:3-36 |
| 不明 | ツリーで、消えた・繋がっていないよく使う項目の行がどう描かれるか(淡色など)は読んでいない | — | 該当コード未確認(Views/FileBrowser/FileBrowserTreeView.swift の根の行の描画) |

### 5. ファイルブラウザの状態(表示中のフォルダ・戻る/進むの履歴・選択・ツリー・サイドパネル・カットの記憶)

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) 表示中のフォルダ・履歴・選択(アプリの中) | `FileBrowserState.handleFileSystemChange`: 戻る/進むの各件の場所と選択、今の選択、名前の編集中の項目、表示中のフォルダ(自身か祖先が移ったら付いていく)を付け替え、中身が変わっていれば読み直し、ツリーにも知らせる。ネットワーク上ではこれが唯一の知らせ | 名前を変えたフォルダに居続ける・戻る/進むも新しいパスへ | A1 FileBrowserState.swift:1543-1588 |
| (a) サイドパネルのフォルダブラウザ | `SidePanelBrowserState.handleFileSystemChange`: 履歴の各件・強調する行・表示中のフォルダを付け替え、関わるなら読み直す(見えていない間は先送り) | 同上 | A1 SidePanelBrowserState.swift:291-313,276-289 |
| (a) カットの記憶 | 一部でも動いた・消えたら記憶ごと下ろす(`/private` を付けた形でも比べる) | カットの淡色が消え、⌘V はコピー扱いで古いパスを断る | A1 ViewModels/FileCutClipboard.swift:53-79 |
| (b2) 起動中のアプリの外での変化 | 表示中のフォルダ: FSEvents(直下の変化のときだけ)・アクティブ化・ボリュームの着脱/改名で読み直し。祖先の改名は FSEvents が知らせないので、読み直しで `notFound` → 残っている祖先へ退避。サイドパネルも同じ(アクティブ化・着脱で読み直し、`notFound` / `volumeUnavailable` で祖先へ) | 消えた・移ったフォルダを見ていたら祖先へ移る(付いてはいかない) | A1 FileBrowserState.swift:1590-1617,1698-1718,1101-1107、SidePanelBrowserState.swift:249-260,544-562、C FileBrowserState.swift:1545-1546 |
| (b) 戻る/進むの履歴(アプリの外) | 付け替えない。古いパスへ戻ると読み込み失敗 → 祖先へ退避 | 戻ると祖先が出る | A1 FileBrowserState.swift:1101-1107 |
| (b1) 「最後に表示したフォルダ」 | パスを UserDefaults に保存(シークレットウインドウは書かない)。起動時はそのパスへ。無ければ読み込み失敗 → 祖先へ退避 | 祖先から始まる | A1 FileBrowserState.swift:1494-1513,1535-1539,1101-1107 |
| (c)(d) 削除・ゴミ箱 | 表示中のフォルダが消えたら祖先へ(アプリの中なら `requiresReload` / `displaces` で読み直し → 失敗 → 祖先) | 祖先へ移る | A1 FileSystemChange.swift:213-227、FileBrowserState.swift:1582-1584,1101-1107 |
| (e) ボリュームが繋がっていない | `volumeUnavailable` → 祖先へ。アンマウントで読み直す | 同上 | A1 FileBrowserState.swift:1101-1107,1710-1717 |
| (e) ネットワーク | FSEvents は張らない・飛ばない。アプリの中の変更の知らせとアクティブ化だけ | 外での変化は戻ったときに反映 | C FileBrowserState.swift:1547、C Models/FileBrowserTreeWatchPlan.swift:18-24 |
| (f) 同じパスに別のフォルダ | パスで持つだけ | そのまま新しい中身が出る | A1 FileBrowserState.swift:1549-1588 |
| (g) リンク(一覧の項目) | 開くときは毎回リンクを解き直し(控えは使わない)、先の項目を開いたのと同じことをする。先がフォルダならその実在のパスへ移り、先が本なら実在のパスで開く。先が無ければリンク自身を LaunchServices へ | リンクの本は実在のパスの本として開く | A1 Views/FileBrowser/FileBrowserActions.swift:576-620 |
| (g) リンクを含む根の行(ツリー) | FSEvents は実在のパスで知らせるので、根ごとの書き方の表で行のパスへ読み替える | リンク越しの行にも外の変化が届く | A1 Models/FileBrowserTreeWatchPlan.swift:3-36 |

### 6. 自動リネームの対象フォルダ

記録: 対象ごとにパス(`AutoRename.canonicalPath`: normalized・データボリュームの外の綴り・`/private` を外す)、ボリューム UUID、**セキュリティスコープの無い**ブックマーク(A1 Models/AutoRename.swift:159,181-187,225-237、Services/AutoRename/AutoRenameService.swift:400-406)。使えるかは `AutoRenameTargetProbe.availability`(よく使う項目の外 → 繋がっていない → ネットワーク → UUID 不一致 → 許可 → lstat)(A1 Services/AutoRename/AutoRenameScanning.swift:3-49)。

| 出来事 | コードがすること | 利用者に見えること | 証拠 |
|---|---|---|---|
| (a) 対象フォルダの移動・改名(アプリの中) | `relocateTargets`: 同じボリュームの中の移動だけ付け替え、確認済みの印も新しいパスで付け直す。除外パスは名前がそのままのものだけ付け替え(`relocateExcludedPaths`) | 自動リネームが新しい場所で続く | A1 ViewModels/AutoRenameStore.swift:50-102、App/AppStores.swift:677,680 |
| (a) 別ボリュームへの移動(アプリの中) | 付け替えない(UUID が合わなくなるので移動の提案に任せる) | 対象が OFF になり、移動の提案が出る | A1 AutoRenameStore.swift:74-77,88-90 |
| (a) 自動リネーム自身の改名 | `FileOperationService.rename` を通り、`FileSystemChange` として他の機能へ配られる | — | C AutoRenameService.swift:24-25 |
| (b) アプリの外での移動 | `folderSettingPaths` に入っていない。availability が `.missing` → 1 秒ほど置いて確かめ直し、2 回目で `markMissing`(OFF)→ 保存したブックマークを `.withoutUI` / `.withoutMounting` で解き、移動の提案(更新できる / ゴミ箱 / よく使う項目の外 / ネットワーク / 許可なし / 見つからない)。「更新」でパス・UUID・ブックマークを書き換える | 対象が OFF になり、設定ウインドウに移動の提案。押せば付いていく | A1 AutoRenameService.swift:20-22,316-324,524-543,604-646 |
| (c) 削除 | ボリュームが繋がっていて(UUID 一致)フォルダが無い → `.missing` → OFF(これだけが自動で OFF にする理由)。提案は「見つからない」 | 対象が OFF | A1 AutoRenameScanning.swift:14-15,39-46、C CLAUDE.md:454 |
| (d) ゴミ箱 | ブックマークがゴミ箱の中へ解けたら提案の状態を `.inTrash`(パスに `/.Trash/` などを含むかの文字列判定) | 「ゴミ箱の中」の提案 | A1 AutoRenameService.swift:627-629 |
| (e) ボリュームが繋がっていない・別のボリューム | `.volumeNotConnected`(削除扱いにしない) | 止まるだけ。繋げば再開 | A1 AutoRenameScanning.swift:8-9,33-37 |
| (e) ネットワーク | 対象にできない(`.networkVolume`)。後から同じパスに共有がマウントされても止まる | 追加できない・止まる | A1 AutoRenameScanning.swift:10-11,34、AutoRenameService.swift:429-433 |
| (f) 同じパスに別のフォルダ | lstat がフォルダなら `.available`(同じボリュームなら同一性は見ない) | そのフォルダの中身に規則が掛かる(確認の印は規則の中身に対するもの) | A1 AutoRenameScanning.swift:39-48 |
| (g) リンク | 判定は `lstat`: 対象のパスそのものがリンクならフォルダではないので `.missing` | 不明: 対象の登録の入口(`eligibility`)はパスの字面とよく使う項目の配下かだけを見るので、リンクのパスを登録できるか・登録後に OFF になるかは実測が無い(B が要る) | A1 AutoRenameScanning.swift:39-46、AutoRenameService.swift:416-434 |

### 7. ページ一覧・サムネイル・表紙のキャッシュ

| 記録 | 鍵 | 移動・改名 (a)(b) | 削除・ゴミ箱 (c)(d) | ボリューム (e) | 置き換え (f) | リンク (g) | 証拠 |
|---|---|---|---|---|---|---|---|
| `BookPageListCache`(ページ一覧・寸法・「ファイルに無かった」記録) | `bookID`(パス)の SHA256。中に本体の指紋(更新日時・大きさ、`attributesOfItem`) | 付け替えない。新しいパスでは当たらず読み直し、古い項目は容量の刈り込みで消える | 保存データの削除(`BookSavedDataEraser`、置き換えで消す場合を含む)のときだけ消す | 鍵を引くのに本体に触らない(設計の理由) | 指紋が合わなければ使わない。読み込み後にページ一覧そのものも突き合わせる | 鍵は開いた本の `bookID` の綴りのまま(リンクを解かない) | A1 Services/BookPageListCache.swift:16-29,54-55,133-153,236-238,434-443、ViewModels/BookSavedDataEraser.swift:218-242 |
| `ThumbnailDiskCache`(ページのサムネイル、既定 OFF) | `bookID` + 更新日時 + 大きさ + 設定 + ページ id の SHA256 | 新しいパスでは当たらない。古いものは刈り込み | 同上(刈り込み) | — | 更新日時・大きさが変われば別物 | 鍵は `bookID` の綴り | A1 Services/ThumbnailDiskCache.swift:21-24,122-180 |
| `FileBrowserThumbnailDiskCache`(アイコン・スマートライブラリの表紙) | ボリューム同定 + inode + 更新日時(ns)+ 大きさ(**lstat**、リンクを辿らない)の SHA256 | 同じボリュームの中の改名は inode が変わらないので当たり続ける(更新日時が変わらない限り) | 刈り込み | ボリューム同定が鍵に入る | 中身が変われば別物 | リンク自身の inode で鍵を作る | A1 Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:11-48 |
| `CollectionCoverStore`(コレクションの表紙の JPEG) | `CollectionItem.id` | 行の付け替えに付いていく(id は変わらない) | 行が消えたら起動時の掃除で消す | — | — | — | A1 Models/CollectionItem.swift:29-32、App/AppStores.swift:500-510 |
| スマートライブラリの catalog.json | 対象フォルダの一覧 + 本ごとの表紙の鍵 | 探し直しで作り直す。復元は今の対象フォルダと一致するときだけ | 同上 | — | — | — | C CLAUDE.md:580-582 |

### 8. 機能ごとの補足(Part 2 の材料)

- ライブラリ機能 OFF: 実在確認・走査・FSEvents は止まる(A1 CollectionStore.swift:1664-1680、CollectionAutoFolderScanner.swift:169-174)。保存データの付け替え(`BookRecordRelocator`)・開いたときの追従・自動登録フォルダの付け替えは続く(C App/AppStores.swift:428-439、C CollectionStore.swift:1406)。起動後の `ExternalMoveSweeper` は OFF のときコレクションの本も対象にする(A1 App/AppStores.swift:348)。
- スマートライブラリ OFF: カタログは一覧と走査を捨てて何もしない。`SmartLibraryStore.relocate` は続く(A1 SmartLibraryCatalog.swift:200-218、App/AppStores.swift:675)。
- ファイルブラウザ OFF: 自動リネームは止まる。`FileSystemChangeCenter` とよく使う項目の付け替えは続く(C App/AppStores.swift:466-480)。
- シークレットウインドウ: 起動時の「見つからない本を外す」は尋ねない(A1 Views/ContentView.swift:1128)。ファイルブラウザは「最後に表示したフォルダ」を書かない(A1 FileBrowserState.swift:1536)。カタログはシークレットウインドウだけでは catalog.json / corpus.json を書かない(C CLAUDE.md:642)。
- シークレットフォルダ: 自動登録の走査・画面の入口はシークレットフォルダの本をコレクションへ入れない(A1 CollectionAutoFolderScanner.swift:370-372、CollectionStore.swift:1068-1074)。カタログ・コーパスから外す(A1 SmartLibraryCatalog.swift:393-399、App/AppStores.swift:633-650)。
- 取り消し: アプリの中の移動・ゴミ箱・置き換えの取り消しは同じ `FileSystemChange` で付け替え(置き換えでゴミ箱へ行った本の保存データは `returnedFromTrash` で戻る)(A1 BookRecordRelocator.swift:42-53)。同期の確認の一覧で外した本は 1 回の取り消しで戻る(C CLAUDE.md:345)。
- 複数のウインドウ: `CollectionStore`・カット・付け替えはアプリで 1 つ、ファイルブラウザとサイドパネルの状態はウインドウごとに自分で知らせを受ける(A1 FileBrowserState.swift:759-776、FileCutClipboard.swift:4-8)。

## Part 2 — 今の使い方(アプリの利用者が頼っていそうな使い方と、それを支えるコード)

各行は「今のコードで成り立つ使い方」。成り立つ根拠が式の読みだけで、OS の振る舞いに頼る所は「B が要る」と書いた。

### 2-1. シンボリックリンク

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U1 | **リンクの綴りで本を登録しておけば、リンク先を動かしてリンクを張り替えても、ブックマーク・レイアウト・メタデータ・読書位置がリンクの綴りのまま付いてくる**(依頼の例の使い方) | `bookID` は開いたパスのまま(BookLoader はリンクを解かない)。起動時の外の移動の検出は記録したパスのリンクも解いて比べる(`isSamePlace`)ので、張り替えたリンクが新しい実在のパスを指していれば「動いていない」。開いたときは `bookID` の行があるので inode の追従も走らない | A1 qooViewer/Services/BookLoader.swift:194、qooViewer/ViewModels/BookSavedDataEraser.swift:190-194、qooViewer/ViewModels/LayoutStore.swift:207、C BookSavedDataEraser.swift:186-189。ブックマークがリンク先の実在のパスへ解ける前提は C(コメントの観察)だけで B が要る |
| U2 | 同上の使い方が崩れうる経路 | (i) その本がコレクションにも入っていると、コレクションの実在確認はリンクを解かずに比べる(`reportBooksFoundAtNewPaths`)→ 実在のパスへの移動として保存データ一式を付け替えうる。(ii) リンクの綴りで登録したシークレット/スマートライブラリの対象フォルダは `FolderSettingBookmarks.movedFolders` がリンクを解かずに比べる → 設定と配下の本の保存データを実在のパスへ書き換えうる。どちらも上の前提(ブックマークが実在のパスへ解ける)次第 | A1 qooViewer/ViewModels/CollectionStore.swift:1821-1826、qooViewer/ViewModels/FolderSettingBookmarks.swift:56-63、qooViewer/App/AppStores.swift:532-545。不明(B が要る) |
| U3 | スマートライブラリの対象フォルダをリンクの綴りで登録すると、本の id はリンクの綴りの下で並ぶ(リンクを張り替えれば新しい先の本が同じ綴りの id で並び、パスで引く保存データがそのまま付く) | 列挙が返す実在のパスを `pathRespeller` で登録した綴りへ戻す | A1 qooViewer/Services/SmartLibraryScanner.swift:46-62,130、C 同 :48-51。U2 (ii) と食い違いうる(不明) |
| U4 | ファイルブラウザでリンク(やエイリアス)を開くと、先の項目を開いたのと同じになる(本は実在のパスで開く、フォルダは先のフォルダへ移る)。先が動いた後も毎回解き直す | `openLink` → `FileBrowserLinkResolver.openingTargetInfo` | A1 qooViewer/Views/FileBrowser/FileBrowserActions.swift:576-620 |
| U5 | よく使う項目・ファイルブラウザのツリーの根をリンクで登録すると、リンクの綴りの行のまま、リンク越しのフォルダの変化も反映される | `FileBrowserTreeWatchPlan` が FSEvents の実在のパスを行のパスへ読み替える | A1 qooViewer/Models/FileBrowserTreeWatchPlan.swift:3-36(Part 1b §4・§5) |
| U6 | コレクションの自動登録フォルダ(同期も)はリンクを解いた実在のパスで登録される(後でリンクを張り替えても付いていかない) | `AutoFolder.canonical` | A1 qooViewer/ViewModels/CollectionStore.swift:1339-1368、C CLAUDE.md:346-348 |
| U7 | スマートライブラリの対象フォルダの中のリンクは本として並ばない | 列挙で `isSymbolicLink` を飛ばす | A1 qooViewer/Services/SmartLibraryScanner.swift:141 |

### 2-2. 外付けディスク

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U8 | 外付けを外したままでも、その上の本の保存データ・コレクションの登録・履歴・フォルダの許可は消えない(繋げば戻る) | コレクション: `.volumeUnavailable` は掃除の対象外。履歴: 未接続は確かめずに残す。許可: `.notConnected` で残し、マウントで解き直す。起動時の外の移動の検出・本でないフォルダの掃除は未接続のボリュームを調べない | A1 qooViewer/Services/BookLocationResolver.swift:19-20,113-114、qooViewer/ViewModels/RecentFilesStore.swift:734-744、qooViewer/ViewModels/FolderAccessStore.swift:142-149,280-282、qooViewer/ViewModels/ExternalMoveSweeper.swift:74-78 |
| U9 | 複数の外付けを挿す順を変えても、本の同定(移動の追従)は外れない | ボリュームは UUID で同定(st_dev はマウント順で変わる) | C qooViewer/Services/FileNodeIdentifier.swift:12-30、A1 同 :101-107 |
| U10 | 外したディスクイメージ・眠った外付けを、裏の確かめが勝手に付け直さない | 裏の解決は `.withoutMounting`。利用者が開く操作だけ繋ぎに行く | A1 qooViewer/Services/BookmarkResolution.swift:24-37、C 同 :11-13 |
| U11 | ファイルブラウザで本を別ボリュームへ移しても保存データが付いてくる | `BookRelocationPlan.make` が新しい場所の inode とブックマークを取り直す | A1 qooViewer/Services/BookRelocation.swift:87-94 |
| U12 | (成り立たない使い方)Finder で別ボリュームへ移した本は追えない | inode もブックマークも変わる | C qooViewer/Services/BookRelocation.swift:8-9 |

### 2-3. ネットワークボリューム

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U13 | NAS の電源が落ちていても、起動・アクティブ化・裏の確かめで「サーバへの接続で問題」のダイアログが出ない | 裏の解決は繋ぎに行かない。マウント表は `MNT_NOWAIT` | A1 qooViewer/Services/BookmarkResolution.swift:32-37、C qooViewer/Services/BookLocationResolver.swift:56-70 |
| U14 | 眠った共有の本を履歴・コレクションから開くと、自動で繋がる | 開く操作は `.userOpen` | A1 qooViewer/Services/BookmarkResolution.swift:28-29,35、Part 1b §1 (e) |
| U15 | 応答しない共有の本を履歴から開いても行は消えない(「応答しません」) | `.timedOut` は行を残す | A1 qooViewer/ViewModels/RecentFilesStore.swift:277-283,350-358 |
| U16 | 共有の上の許可は起動を止めない(裏で解決) | `reloadInBackground` | A1 qooViewer/ViewModels/FolderAccessStore.swift:391-425 |
| U17 | 共有の上でアプリの中で動かしたものは付いてくる(FSEvents は届かないがアプリの中の変更の知らせで付け替え・読み直し) | `FileSystemChange` | C qooViewer/Services/FileOperations/FileSystemChange.swift:7-15、C CLAUDE.md:409-413 |
| U18 | (成り立たない使い方)共有の上で Finder で動かした本・設定フォルダは、起動時・アクティブ化では追わない。本は開いたときの inode の照合だけ | `isLocallyReachable` / `isReachable` がネットワークを除く | A1 qooViewer/ViewModels/ExternalMoveSweeper.swift:74-78、qooViewer/ViewModels/FolderSettingBookmarks.swift:80-83。共有で inode が保たれるかは不明(B が要る) |

### 2-4. ゴミ箱

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U19 | ファイルブラウザで本をゴミ箱へ送って ⌘Z で戻すと、保存データはそのまま(元のパスに残してある) | `removed` は保存データを動かさない | C qooViewer/Services/FileOperations/FileSystemChange.swift:48-51 |
| U20 | 「置き換える」で置き換えた本も ⌘Z で保存データごと戻る | `replacedIntoTrash` → `returnedFromTrash` | A1 qooViewer/ViewModels/BookRecordRelocator.swift:42-53 |
| U21 | ゴミ箱の中の本は棚・履歴・前回の本で「無い」として扱われ、ゴミ箱から戻せば(Finder でも)また見つかる | `isInTrash` | A1 qooViewer/Services/BookLocationResolver.swift:99-102,119-121、C CLAUDE.md:419-420 |
| U22 | ゴミ箱の中の本も Finder などから名指しすれば開いて読める(保存データは元のパスのまま動かない) | `AppState.open` は付け替えだけを止める | A1 qooViewer/ViewModels/AppState.swift:1634-1640 |

### 2-5. 機能の OFF(コレクション / ファイルブラウザ / スマートライブラリ)

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U23 | コレクションを OFF にしている間に本を動かしても、ON に戻せば棚は付いてきている(保存データの付け替え・開いたときの追従・自動登録フォルダの付け替えは止まらない。OFF の間は起動時の外の移動の検出がコレクションの本も見る) | `applyLibraryFeature` の「止めないもの」 | C qooViewer/App/AppStores.swift:428-439、A1 同 :348、qooViewer/ViewModels/AppState.swift:1645-1650 |
| U24 | ファイルブラウザを OFF にしても、よく使う項目の付け替えとアプリの中の変更の知らせは続く(サイドパネルのフォルダブラウザも使う) | `applyFileBrowserFeature` | C qooViewer/App/AppStores.swift:477-480 |
| U25 | スマートライブラリを OFF にしても、対象フォルダの付け替えは続く | `SmartLibraryStore.relocate` | A1 qooViewer/App/AppStores.swift:675、C CLAUDE.md:585 |
| U26 | どの機能を OFF にしても保存データは消えない | 「データは消さない」 | C qooViewer/App/AppStores.swift:441-443、C qooViewer/App/AppStores.swift:480 |

### 2-6. シークレットウインドウ

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U27 | シークレットウインドウで本を開いても、保存データの付け替え・識別子の補完・読書位置・履歴・前回の本は書かれない(読書位置は写しで読む) | `skipsPersistence` | A1 qooViewer/ViewModels/AppState.swift:1620,1640,1709,1759、qooViewer/ViewModels/ViewerViewModel.swift:696-710、qooViewer/Views/ContentView.swift:1506-1508 |
| U28 | シークレットウインドウでは起動時の「見つからない本を外す」を尋ねない・ファイルブラウザの最後のフォルダを書かない | — | A1 qooViewer/Views/ContentView.swift:1128、qooViewer/ViewModels/FileBrowserState.swift:1536(Part 1b §8) |
| U29 | (注意)アプリの中の移動の付け替え(`BookRecordRelocator`)はウインドウを問わずアプリで 1 つ。シークレットウインドウのファイルブラウザで本を動かしても保存データは付け替わる | `AppStores.handleFileSystemChange` はウインドウを見ない | A1 qooViewer/App/AppStores.swift:672-701。シークレットのファイルブラウザが `FileOperationService.shared` を使うかは CLAUDE.md:409 の「both file-browser commands … use `.shared`」(C) |

### 2-7. シークレットフォルダ

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U30 | シークレットフォルダを動かしても(アプリの中でも、ローカルなら Finder でも)シークレットのまま | `relocate`、`FolderSettingBookmarks` | A1 qooViewer/ViewModels/SecretFolderStore.swift:142-151、qooViewer/App/AppStores.swift:532-545 |
| U31 | 外付けを外している間・フォルダを消した後もシークレットの登録は残る(同じパスに戻せば記録されない) | パスだけで持ち、落とさない | A1 qooViewer/ViewModels/SecretFolderStore.swift:153-167 |
| U32 | シークレットフォルダの本はコレクションへ入らない・コーパス/カタログに残らない | Part 1b §8 | A1 qooViewer/Services/CollectionAutoFolderScanner.swift:370-372、qooViewer/ViewModels/CollectionStore.swift:1068-1074、qooViewer/App/AppStores.swift:633-650 |
| U33 | (成り立たない使い方)リンクの綴りで開いた本・ネットワーク上で Finder で動かしたシークレットフォルダ | 文字列の比較・ネットワークは追わない(Part 1a-5 (b)(g)) | A1 qooViewer/ViewModels/AppState.swift:1571、qooViewer/ViewModels/FolderSettingBookmarks.swift:80-83 |

### 2-8. 取り消し

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U34 | ファイルブラウザの移動・改名・ゴミ箱・置き換えを ⌘Z / やり直しすると、保存データ・よく使う項目・シークレット/スマートライブラリ/自動登録のフォルダ・ウインドウの表示も同じ仕組みで戻る | 取り消しも `FileOperationService` を通り `FileSystemChange` を出す | C qooViewer/Services/BookRelocation.swift:19、C qooViewer/Services/FileOperations/FileSystemChange.swift:8-14、A1 qooViewer/App/AppStores.swift:672-684 |
| U35 | 保存データの削除(ブックマーク・履歴・コレクション・コレクションから外す・見つからない本の掃除)は ⌘Z で戻る | `DataUndoStack` | C CLAUDE.md:886「Deleting saved data the user made is undoable」、A1 qooViewer/ViewModels/RecentFilesStore.swift:536-597、qooViewer/ViewModels/DataUndo/DataUndoSteps.swift:198 |

### 2-9. 複数のウインドウ

| # | 使い方 | 支えるコード・文書 | 証拠 |
|---|---|---|---|
| U36 | あるウインドウのファイルブラウザで動かすと、ほかのウインドウのファイルブラウザ・サイドパネル・棚・保存データも付いてくる | `FileSystemChangeCenter.shared` をウインドウごとの状態と `AppStores` が購読 | A1 qooViewer/ViewModels/FileBrowserState.swift:774-776、qooViewer/ViewModels/SidePanelBrowserState.swift:246-248、qooViewer/App/AppStores.swift:319-321 |
| U37 | どれかのウインドウで開いている本は、ほかのウインドウからも動かせない。アプリの外で動いても読んでいる間は付け替えない | `refusesBecauseOpenInViewer`、`excludingOpenBooks(openBookIDs:)`(全ビューアの集合) | C CLAUDE.md:415、A1 qooViewer/ViewModels/ExternalMoveSweeper.swift:61-70、qooViewer/App/AppStores.swift:579 |
| U38 | 書き出し・編集・メタデータの編集ウインドウ・インスペクタが握っている bookID も付け替えに付いてくる | `.booksDidRelocate`(`BookRelocationNotice`) | A1 qooViewer/Services/BookRelocation.swift:164-247、C CLAUDE.md:293「UI that holds bookIDs follows relocations through `BookRelocationNotice`」 |
| U39 | カットの記憶はアプリで 1 つ(ほかのウインドウで動かせば下りる) | `FileCutClipboard` | A1 qooViewer/ViewModels/FileCutClipboard.swift:4-8,53-79 |

## Part 3 — 同じ状態の既存の扱い(ee5797ab)

読んだもの: `git show ee5797ab:<path>` / `git grep … ee5797ab` のみ(作業ツリーは見ていない)。行番号はすべて ee5797ab のもの。
証拠の記号: A1 = コードを読んだ(file:line)、C = 文書・コメントの引用(file:line)。推測(D)は書かない。分からないものは「不明」と理由。
パスはすべて `qooViewer/` からの相対。

---

### 3-1. 「あるか / 何が起きたか」を判定する関数

#### (a) 保存データのブックマーク → 本の場所(ブックマークを解いて実在を見る系)

| # | 名前(file:line) | 入力 | 答え | スレッド(呼び出し元の根拠) | 証拠 |
|---|---|---|---|---|---|
| J1 | `BookLocationResolver.resolve(_:mountedVolumeUUIDs:)` Services/BookLocationResolver.swift:80 | ブックマーク・記録パス・記録ボリューム UUID(`Probe` :45)、マウント中のローカル UUID 集合 | `.found(URL)` / `.missing` / `.volumeUnavailable` / `.unreachable`(:12-24)。ゴミ箱の中まで追ったら「found ではない」(:102)。解決失敗で理由が「無い」でなければ `.unreachable`(:103-106)。記録パスに何かあれば `.unreachable`(:111)。最後にボリュームの有無で missing / volumeUnavailable(:113-114) | FileIO(CollectionStore.swift:1728 の `FileIO.perform` 内 :1738、CollectionItemOpening.swift:53/57、syncFolderStatus 経由 CollectionStore.swift:1915) | A1 |
| J2 | `BookLocationResolver.isVolumeAvailable` Services/BookLocationResolver.swift:172(private) | Probe、UUID 集合 | Bool。UUID があれば集合に含まれるか(:173)、無ければ記録パスを `standardizedFileURL` して `/Volumes/<名前>` がマウントされているか(:182-185)、`/Volumes` の外なら常に true(:183) | J1 と同じ | A1 |
| J3 | `BookLocationResolver.saysNoSuchFile` Services/BookLocationResolver.swift:149(private) | ブックマーク、スコープ付き解決のエラー | Bool。4 なら true、259 ならオプション無しで解き直して 4 なら true(:150-163) | J1 と同じ | A1 |
| J4 | `BookExistenceProbe.evaluate()` ViewModels/BookSavedDataEraser.swift:52 | bookID・ブックマーク候補(:16-20)・許可済みフォルダ配下か | `.exists` / `.missing` / `.unknown`(:9-14)。ブックマークが解ければそこの `fileExists`(:53-58、**ゴミ箱の判定なし・記録パスとの比較なし**)、解けなければ記録パスの `fileExists`、許可済み配下かつ未マウントでなければ missing(:59-60) | **アプリ本体から呼ぶ所が無い**(`git grep 'evaluate()'` の当たりはテスト qooViewerTests/BookExistenceProbeRecordedPathTests.swift:37,82 とコメントだけ) | A1 |
| J5 | `BookExistenceProbe.locateAtRecordedPath()` ViewModels/BookSavedDataEraser.swift:83(`evaluateAtRecordedPath` :77 はその `.result`) | 同上 | `(result, movedTo)`。ゴミ箱 → `(.missing, nil)`(:90)。解いた場所が記録パスと違う(`isSamePlace`)→ `.missing` + 本があれば移った先(:92-94)。フォルダは本でなければ missing、単一の本のフォルダでなければ unknown(`bookResult` :178-184) | FileIO(App/AppStores.swift:562、Views/MetadataEditor/MetadataEditorView.swift:310-311、ViewModels/LibraryCleanupViewModel.swift:284 → :327) | A1 |
| J6 | `BookExistenceProbe.movedDestination()` ViewModels/BookSavedDataEraser.swift:108 | 同上 | 移った先のパス or nil。ゴミ箱 → nil(:114)、同じ場所 → nil(:115)、本でなければ nil(:116) | FileIO(ViewModels/ExternalMoveSweeper.swift:43-48) | A1 |
| J7 | `BookExistenceProbe.isNonBookFolderAtRecordedPath()` :124 / `isNonBookFolder(at:)` :145 | 同上 / パス | Bool(本ではないと読み切れたときだけ true。:121-144 のコメント) | FileIO(ViewModels/NonBookFolderSweeper.swift:49 → :61) | A1, C(:135-144) |
| J8 | `StoredBookLocator.resolveNow(_:purpose:)` Services/StoredBookLocator.swift:49(`resolve` :82 は期限付き、`resolveAll` :74) | bookID・ブックマーク列(ブックマーク → レイアウト → メタデータ → コレクション :37-46)・purpose | URL or nil。解いてスコープを開いて `fileExists`、ゴミ箱の外(:50-55)。どれも駄目なら記録パスの `fileExists` + ゴミ箱の外(:57-59)。`resolve` は `.found` / `.notFound` / `.timedOut`(:26-31) | FileIO(:76-77、:84-85)。ただし `BookExportViewModel.totalSourceSize`(ViewModels/BookExportViewModel.swift:737)は nonisolated static から直に呼ぶ ―― その関数を呼ぶスレッドは不明(呼び出し元をここでは追っていない) | A1 |
| J9 | `BookURLResolver.resolvedURL(_:)` Services/BookURLResolver.swift:32 | bookID・ブックマーク(ブックマークストア複数・レイアウト・メタデータ) | URL or nil。解いて `fileExists`(:45-48、**スコープを開かない・ゴミ箱を見ない**)、レイアウト / メタデータの段では記録パスへ落ちる(:50-55) | FileIO(ViewModels/BookExportViewModel.swift:554) | A1 |
| J10 | `LayoutStore.resolvedURL(bookmarkData:bookID:purpose:)` ViewModels/LayoutStore.swift:180 | ブックマーク 1 つ・bookID | URL or nil。解いて `fileExists`(**スコープなし・ゴミ箱なし**)→ 記録パスへ落ちる(:183-191) | FileIO(Services/LibraryImportExportService.swift:482-484、Views/BookmarkListView.swift:2273-2275、Views/BulkRenameBookmarksSheet.swift:459-460) | A1 |
| J11 | `CollectionStore.existingURL(fromBookmark:purpose:)` ViewModels/CollectionStore.swift:1624 | ブックマーク 1 つ | URL or nil。ゴミ箱なら nil(:1628)、スコープを開いて `fileExists`(:1629-1631)。記録パスへは落ちない | FileIO(Views/Welcome/CollectionItemOpening.swift:53-54、Services/CollectionCoverExtractor.swift:585,634、Services/LibraryImportExportService.swift:575-577、Models/BookSequence.swift:66 経由 AppState.swift:2029) | A1 |
| J12 | `CollectionStore.resolvedURL(for:)` ViewModels/CollectionStore.swift:1617 | CollectionItem | 解いた URL(存在もゴミ箱も見ない) | 不明(呼ぶ所を `git grep 'resolvedURL(for:'` で探したがアプリ内に当たりなし) | A1 |
| J13 | `CollectionStore.location(for:)` ViewModels/CollectionStore.swift:1651 | CollectionItem | J1 の答え(その場で UUID 集合も数える) | メイン(`CollectionStore` はメインアクターのクラス、同期呼び出し)。**アプリ内の呼び出しなし**、テスト qooViewerTests/BookRecordRelocatorTests.swift:171 のみ | A1 |
| J14 | `CollectionItemOpenProbe.resolve(_:)` Views/Welcome/CollectionItemOpening.swift:50 / `location(of:)` :67 | 行の値(ブックマーク・記録パス・UUID) | `.found` / `.notFound(BookLocation)` / `.timedOut`(期限 45 秒 :48) | FileIO(:52-53) | A1 |
| J15 | `LastActiveBookStore.resolve(bookmarkData:)` ViewModels/LastActiveBookStore.swift:100 | ブックマーク | URL or nil(解決失敗・ゴミ箱・スコープ付き `fileExists` 失敗で nil :103-114) | FileIO(Views/ContentView.swift:1543-1545) | A1 |
| J16 | `BookSequence.Probe.resolve()` Models/BookSequence.swift:63 | パス・ブックマーク(任意) | URL or nil。ブックマークがあれば J11、無ければ記録パスの `fileExists`(:66-67) | FileIO(ViewModels/AppState.swift:2028-2029)。その前にメインで未マウントのボリュームを飛ばす(AppState.swift:2024) | A1 |
| J17 | `RecentFilesStore.probeForOpening(_:recordedPath:)` ViewModels/RecentFilesStore.swift:312 + `respondsAsMissing` :330 | ブックマーク・記録パス | `.found` / `.inTrash` / `.missing` / `.unreachable`(:302-309)。解決失敗 → 記録パスを stat:成功 **または** ENOENT/ENOTDIR/EPERM/EACCES なら missing、それ以外 unreachable(:317-318, :333-337)。ゴミ箱 → inTrash(:320)。スコープ付き `fileExists` 失敗 → 同じ stat 判定(:321-323) | FileIO(:278-279)。その前段 `probeForOpening(_ entry:)` :270 はメインで `MountTable.current().isOnAnUnmountedVolume` → `.volumeNotConnected`(:271-272) | A1, C(:313-316, :327-329) |
| J18 | `RecentFilesStore.revalidate(_:)` ViewModels/RecentFilesStore.swift:737 | 保存済みの履歴 | 残す行の列。未マウントのボリュームの行は確かめずに残す(:741-743)、解決失敗・ゴミ箱は落とす(:745)、スコープ付き `fileExists` 失敗も落とす(:755-757)。残す行はパスを解いた先に書き換える(:760-761) | FileIO(:684) | A1, C(:724-736) |
| J19 | `HomeInspectorBookView.readCollectionItem` Views/Welcome/Inspector/HomeInspectorBookView.swift:338 | ブックマーク・記録パス | 読めた値 or 空。解けてゴミ箱でなければその URL、それ以外は記録パス(:340-345)、`fileExists` で無ければ空(:347) | FileIO(:261) | A1 |
| J20 | `LayoutStore.resolvedExternalCoverURL(forBookID:)` ViewModels/LayoutStore.swift:1002 | 外部表紙のブックマーク | URL or nil(解決 + `fileExists`、スコープなし・ゴミ箱なし :1005) | FileIO(:1004) | A1 |
| J21 | `HomeInspectorTagsSection.withAccess` Views/Welcome/Inspector/HomeInspectorTagsSection.swift:287 | タグ対象のブックマーク | 解けてゴミ箱でなければ解いた URL、それ以外は対象の URL(:288-295) | 呼び出し元 `read` :260 は nonisolated static。呼ぶスレッドは不明(呼び出し元を追っていない) | A1 |

#### (b) パスだけを見る判定(ブックマークを使わない)

| # | 名前(file:line) | 入力 | 答え | スレッド | 証拠 |
|---|---|---|---|---|---|
| J22 | `LastBookPresence.probe(_:mounts:)` Services/LastBookPresence.swift:22 / :35 | URL 列 | `.present` / `.absent` / `.unknown`。未マウントのボリューム → **absent**(:38)。スコープを開いて `stat`(リンクを辿る)、ENOENT/ENOTDIR → absent、他 → unknown(:41-49) | FileIO(ViewModels/AppState.swift:235) | A1, C(:5-12) |
| J23 | `SmartBookOpenProbe.presence(atPath:mounts:)` Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:28 | パス | `.present` / `.volumeNotConnected` / `.missing` / `.unreadable`(:17-25)。未マウント → volumeNotConnected(:29)、`stat` の ENOENT/ENOTDIR → missing、他 → unreadable(:30-35)。スコープは開かない | FileIO(:48-50) | A1 |
| J24 | `ReplaceBackupJournal.presence(of:mounts:)` Services/FileOperations/ReplaceBackupJournal.swift:163 | 退避先 URL | `.present` / `.absent` / `.unreachable`。`lstat`(リンクを辿らない)、ENOENT/ENOTDIR 以外 → unreachable、ENOENT でも未マウント → **unreachable**(:164-168) | FileIO(ReplaceBackupRecovery.swift:20 → ReplaceBackupJournal.swift:115) | A1, C(:108-114) |
| J25 | `AutoRenameTargetProbe.availability(_:mounts:)` Services/AutoRename/AutoRenameScanning.swift:30 | パス・記録ボリューム ID・よく使う項目の配下か・許可があるか | `.available` / `.outsideFavorites` / `.volumeNotConnected` / `.networkVolume` / `.noAccess` / `.missing`(:4-16)。未マウント → volumeNotConnected(:33)、ネットワーク → networkVolume(:34)、`volumeIdentifier` が記録と違う → **volumeNotConnected**(:35-37)、`lstat` の ENOENT/ENOTDIR → missing、他 → noAccess(:40-45)、フォルダでなければ missing(:46)、`access(R|W|X)` 失敗 → noAccess(:47) | FileIO(Services/AutoRename/AutoRenameService.swift:503-513) | A1 |
| J26 | 自動リネームの「無いと確定」 AutoRenameService.performAvailabilityPass Services/AutoRename/AutoRenameService.swift:525-543 | J25 の答えの履歴 | `.missing` が `missingConfirmationDelay` 続いたら `markMissing`(ViewModels/AutoRenameStore.swift:246-258 で `.disabledMissing`) | メイン(J25 の結果を受けた後) — `AutoRenameService` の隔離は宣言を確かめていないので不明 | A1 |
| J27 | `CollectionStore.syncFolderStatus(_:mounts:mountedVolumeUUIDs:)` ViewModels/CollectionStore.swift:1896 | 同期フォルダのパス・記録ボリューム ID・許可・ブックマーク | `.present` / `.missing` / `.unknown`(:1882-1890)。記録ボリュームが無ければ「許可 && フォルダがある」で present、他 unknown(:1906)。未マウント or `volumeIdentifier` が違う → **unknown**(:1907)。許可なし → unknown(:1909)。`fileExists` + ディレクトリ → present(:1911)。ブックマークが無い/解ける → unknown(:1913)、解けなければ J1 で missing のときだけ missing(:1915-1918) | FileIO(:1755-1758) | A1 |
| J28 | `FolderExistenceProbe.isDirectory(atPath:)` Views/Welcome/CollectionAutoFolderRow.swift:269 | パス | Bool?(`fileExists` + ディレクトリ、期限 10 秒で nil) | **専用の DispatchQueue**(:265, :272。FileIO ではない。待つのは `FileIO.withDeadline` :270) | A1 |
| J29 | `FileOperationService.itemExists(at:)` Services/FileOperations/FileOperationService.swift:1664 | URL | Bool(`lstat` が 0 か) | FileOperationService(actor。宣言は確かめていない → 不明)/ nonisolated static | A1 |
| J30 | `ShelfFolderResolver.isSingleBookFolder` Services/ShelfFolderResolver.swift:125 / `role(of:)` :98 / `isBookEntry` :153 | フォルダ | 本か(列挙の失敗は false :126-128) | 呼び出し元ごと(J5 経由では FileIO) | A1, C(BookSavedDataEraser.swift:141-144 が「列挙の失敗を画像が無いと答える」と記す) |

#### (c) ボリュームの有無・ネットワークか・ゴミ箱か

| # | 名前(file:line) | 入力 | 答え | スレッド | 証拠 |
|---|---|---|---|---|---|
| J31 | `MountTable.current()` Services/FileOperations/MountTable.swift:42 | なし | マウント表(`getmntinfo_r_np(MNT_NOWAIT)` :44、`isLocal` = MNT_LOCAL :55) | どこからでも(ファイルシステムへ問い合わせない、C :8) | A1, C |
| J32 | `MountTable.isOnAnUnmountedVolume(_:)` MountTable.swift:119 | URL | Bool。`standardizedFileURL` → 最長一致が `/` 以外なら false、`/Volumes/<名前>` がマウント表に無ければ true(:120-123) | 呼び出し元ごと(メインからも呼ばれる: RecentFilesStore.swift:271、AppState.swift:2024) | A1 |
| J33 | `MountTable.isMounted(_:)` :109 / `entry(containing:)` :69 / `volumeRoot(of:)` :142 | パス | Bool / 最長一致のマウント / `/Volumes/<名前>` | 同上 | A1 |
| J34 | `MountTable.isRemote(_:)` :85 / `isRemote(path:)` :91 / `isLocal(_:)` :98 | URL / パス | 判定できなければ isRemote=false、isLocal=false(:84, :96)。**リンクは辿らない**(文字列の最長一致) | 同上 | A1 |
| J35 | `MountTable.volumeIdentifier(_:)` :131 | URL | ローカルは `volumeUUIDString`、他は `"mount:" + マウント元のハッシュ`(:133-138) | FileIO を求める(C :129-130) | A1, C |
| J36 | `BookLocationResolver.mountedVolumeUUIDs()` BookLocationResolver.swift:71 | なし | マウント中の**ローカルだけ**の UUID 集合(:72-75) | FileIO(CollectionStore.swift:1731) | A1 |
| J37 | `NetworkVolumeReading.isOnNetworkVolume(_:mounts:)` Services/NetworkVolumeReading.swift:33 | URL | テスト用の印 or `isRemote`(:34) | 呼び出し元ごと | A1 |
| J38 | `FinderTagStore.leadsToNetworkVolume` Services/FileBrowser/FinderTagStore.swift:103 / `location(of:)` :108 | URL | **リンクを 1 段ずつ辿り**、ネットワークに入る所で止まったら true(:98-105) | FileIO(Views/Welcome/Inspector/HomeInspectorTagsSection.swift:139) | A1 |
| J39 | `ExternalMoveSweeper.isLocallyReachable(_:mounts:)` ViewModels/ExternalMoveSweeper.swift:74 | パス | `!isOnAnUnmountedVolume && !isRemote`(:76-77) | FileIO(:43-47、NonBookFolderSweeper.swift:53) | A1 |
| J40 | `FolderSettingBookmarks.isReachable(_:mounts:)` ViewModels/FolderSettingBookmarks.swift:80(private) | パス | J39 と同じ式(:81-82) | FileIO(:31-34, :54-57) | A1 |
| J41 | `DirectoryProbe.mayReadUnentered` Services/FileBrowser/DirectoryProbe.swift:97 / `isOffLimitsUnentered` :107 / `mayReadChild` :84 / `isPrivacyProtected` :70 | URL・今のフォルダ | 読んでよいか(ネットワーク → false :101、TCC の保護下で入っていない → off-limits :111-113) | 呼び出し元ごと | A1 |
| J42 | `BookLocationResolver.isInTrash(_:)` :119 / `outsideTrash(_:)` :126 | URL | パス成分に `.Trash` / `.Trashes` があるか(:120) | どこからでも(文字列のみ) | A1 |
| J43 | 自動リネームの移動先のゴミ箱判定 AutoRenameService.refreshMoveSuggestions Services/AutoRename/AutoRenameService.swift:628 | 解いたパス | 文字列に `/.Trash/` か `/.Trashes/` を含む、または `/.Trash` で終わる → `.inTrash` | メイン(FileIO の結果 :609 を受けた後) — 隔離は不明(J26 と同じ) | A1 |
| J44 | `TrashAvailability.hasTrash(for:mounts:)` Services/FileOperations/TrashAvailability.swift:29 / `hasTrash(forAll:)` :39 | URL | ゴミ箱を問い合わせて取れれば true、取れなければ `isLocal`(:31-34) | FileIO(FileOperationService.swift:301、FileBrowserOperations.swift:449) | A1 |
| J45 | `VolumeUnmounting.unmountableMountPoints` Services/NetworkVolumes/VolumeUnmounting.swift:16 / `FileBrowserActions.isVolumeOrMountPoint` Views/FileBrowser/FileBrowserActions.swift:225 / `DirectoryBrowser.isVolumeRoot` Services/DirectoryBrowser.swift:307 | URL | 取り出せるマウント先か / ボリュームかマウント先か / ボリュームの根か | 呼び出し元ごと | A1 |

#### (d) 「移った・名前が変わった」を見つける判定

| # | 名前(file:line) | 入力 | 答え | スレッド | 証拠 |
|---|---|---|---|---|---|
| J46 | `BookExistenceProbe.isSamePlace(recorded:resolved:)` BookSavedDataEraser.swift:190 | 記録パス・解いた URL | 同じ場所か(`comparablePath` で比べ、違えば記録パスを `resolvingSymlinksInPath` して比べ直す :191-193) | J5/J6 と同じ(ファイルに触る、C :189) | A1, C(:186-189) |
| J47 | `ExternalMoveSweeper.movedBooks(...)` ViewModels/ExternalMoveSweeper.swift:23 | 4 ストア + 読書位置から集めた bookID(:28-30)、ブックマーク候補 | 移動の組の列(J39 で届く本だけ、J6) | 材料はメイン、判定は FileIO(:43)。起動後に 1 回(App/AppStores.swift:344) | A1 |
| J48 | `FolderSettingBookmarks.movedFolders()` ViewModels/FolderSettingBookmarks.swift:52 | パス → ブックマークの表 | 移動の組。解けて、ゴミ箱でなく、`comparablePath` が違えば移ったとする(:58-63)。**解いた先の実在を見ない・記録パスのリンクを解かない** | FileIO(:54) | A1 |
| J49 | `CollectionStore.reportBooksFoundAtNewPaths` ViewModels/CollectionStore.swift:1817 | 実在確認の結果(J1 の `.found(url)`)と記録パス | `comparablePath(url.path) != comparablePath(item.bookID)` なら移った(:1824)。**記録パスのリンクを解かない** | メイン(`finishExistenceRefresh` :1846、FileIO の後) | A1 |
| J50 | 同期のレビュー対象 `CollectionStore.syncReviewItems(in:)` :1964 / `DirectChildMatcher.contains` :1485 | コレクション、実在確認の結果、ゴミ箱の中の行 | `.outsideFolder`(found で同期フォルダの直下でない)/ `.missing`(missing でゴミ箱の中ではない)(:1971-1977)。同期フォルダが present のときだけ(:1966) | メイン(CollectionStore はメインアクター) | A1 |
| J51 | 同期の「ゴミ箱の中」 CollectionStore.scheduleExistenceRefresh :1741-1744 | missing と判定された同期コレクションの行 | ブックマークを解き直して `isInTrash` なら `inTrash` に入れる | FileIO(:1728) | A1 |
| J52 | `BookmarkStore.reconcileBookIDIfMoved` ViewModels/BookmarkStore.swift:330 | 開いた本、ファイルノード識別子 | 移った元の bookID or nil。この bookID に行が無いときだけ(:331)、識別子が一致する**全部の行**を移し、元の bookID は**辞書順で最初**(:333-342) | メイン(ViewModels/AppState.swift:1611 の `MenuBarMenuGate.shared.run` 内 :1643。識別子は FileIO :1585-1593) | A1 |
| J53 | `LayoutStore.reconcileBookIDIfMoved` ViewModels/LayoutStore.swift:206 | 同上 | 行が無いときだけ(:207)、一致する行のうち **updatedAt が最も新しい 1 行**(:213-216) | 同上(AppState.swift:1642) | A1 |
| J54 | `BookMetadataStore.reconcileBookIDIfMoved` ViewModels/BookMetadataStore.swift:529 | 同上 | 今の行が無いか parsed-only のときだけ(:530-531)、一致し(今の行があれば parsed-only でない)行のうち updatedAt 最新(:535-538)、今の行は消す(:540-543) | 同上(AppState.swift:1644) | A1 |
| J55 | `CollectionStore.reconcileBookIDIfMoved` ViewModels/CollectionStore.swift:1532 | 同上 | 行が無いときだけ(:1533)、一致する**全部の行**を移し、元の bookID は辞書順で最初(:1535-1539) | 同上(AppState.swift:1650) | A1 |
| J56 | 開いた本の付け替えの門 AppState ViewModels/AppState.swift:1620, 1639-1640 | 本・ウインドウ | 記録しない窓/本、またはゴミ箱の中の本なら J52-J55 を呼ばない | メイン | A1 |
| J57 | 自動リネームの移動の候補 AutoRenameService.refreshMoveSuggestions Services/AutoRename/AutoRenameService.swift:591 | `.disabledMissing` の対象のブックマーク | `URL(resolvingBookmarkData:[.withoutUI, .withoutMounting])` を**直に**(BookmarkResolution を通さず、スコープなし)解いて `AutoRename.canonicalPath`(:613-616)、状態は inTrash / networkVolume / outsideFavorites / noAccess / updatable / notFound(:627-641) | FileIO(:609)→ メイン | A1 |
| J58 | `FileSystemChange.relocatedPath(for:)` Services/FileOperations/FileSystemChange.swift:85 / `Relocator` :118 / `displaces` :214 / `touchesAny` :203 / `requiresReload` :221 | パス | アプリの中の知らせ(または外で見つけた写し)で、そのパス(か祖先)がどこへ移ったか。比較は `MountTable.normalized` + `isAtOrUnder` だけ(:87-91, :229-231) | 呼び出し元ごと(配るのはメイン :277-285) | A1 |

#### (e) 同じファイルか(同一性)・中身が替わったか

| # | 名前(file:line) | 入力 | 答え | スレッド | 証拠 |
|---|---|---|---|---|---|
| J59 | `FileNodeIdentifier.current(for:)` Services/FileNodeIdentifier.swift:64 / `==` :101 | URL | iノード + デバイス番号 + ボリューム UUID(`attributesOfItem` と `volumeUUIDStringKey` :65-71)。比較は iノードが同じで、両方に UUID があれば UUID、無ければデバイス番号(:101-107) | 呼び出し元ごと(本を開くときは FileIO: AppState.swift:1585 → BookSourceFacts.swift:39) | A1, C(:12-40) |
| J60 | `FileIdentity.of(_:)` / `matches(_:_:)` Services/FileOperations/FileOperationTypes.swift:172 / :183 | URL | `lstat` の dev + ino + 作成日時(:173-178)。期待値 nil なら「ある」だけで true(:185) | FileIO(AutoRenameService.swift:355)、FileOperationService 内 | A1 |
| J61 | `FileOperationService.refersToSameEntry` Services/FileOperations/FileOperationService.swift:1687 | 2 URL | `lstat` の ino + dev が同じか(:1688-1691) | FileOperationService 内(隔離は不明) | A1 |
| J62 | `FileBrowserThumbnailKey.of` Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:25 | URL | `volumeIdentifier` + `lstat` の ino + mtime + size(:26-34) | FileIO(C :24) | A1, C |
| J63 | `StagedFileRegistry.key(for:)` Services/StagedFileSource.swift:548 | URL | パス + dev + ino + size + mtime(`stat`、リンクを辿る)(:549-551) | 呼び出し元ごと | A1 |
| J64 | `MoveVerification.Stamp.init(_ info: stat)` Services/FileOperations/FileOperationPreflight.swift:403 | lstat の結果 | ino + dev + size + mtime(:404-407) | ファイル操作の中 | A1 |
| J65 | `ContentFingerprint.looksReplaced(recorded:current:)` Services/ContentFingerprint.swift:66 | 記録した ページ数・mtime・size、今の値 | ページ数が違えば true、フォルダはページ数だけ、ファイルは mtime か size が違えば true(:67-72)。記録が無ければ false(:67) | メイン(既定の隔離。ViewModels/ViewerViewModel.swift:677、ViewModels/LayoutStore.swift:1293) | A1 |
| J66 | `ContentView.resolveLastActiveBookURLIfUnchanged` Views/ContentView.swift:1533 | 前回の本のブックマーク | URL or nil。J15 + mtime / size を読書位置の記録と比べ、違えば nil(:1569-1579)。**ページ数は見ない・フォルダも mtime/size で比べる** | 取り出しは FileIO(:1543-1544)、比較はメイン(ContentView) | A1 |
| J67 | `LastActiveBookStore.record` の重複判定 ViewModels/LastActiveBookStore.swift:45-47 | URL | 同じパス文字列 && 同じ FileNodeIdentifier なら書かない | パスの比較はメイン、識別子は FileIO(:46) | A1 |

#### (f) 許可・保護

| # | 名前(file:line) | 入力 | 答え | スレッド | 証拠 |
|---|---|---|---|---|---|
| J68 | `FolderAccessStore.isPathCovered(_:)` ViewModels/FolderAccessStore.swift:296 / `isAncestor` :316 | URL | 許可済みフォルダの配下か(`normalizedComponents` の前方一致 :299-307) | メイン(`@MainActor` クラス :18-19) | A1 |
| J69 | `FolderAccessStore.rebuildGrants` :272 | 保存済みブックマーク | 許可の状態 `.active` / `.notConnected`(未マウント)/ `.resolving` / `.unresolvable`(:277-288) | メイン | A1 |
| J70 | `FileOperationService.isProtectedLocation` FileOperationService.swift:1464/1469 | パス | `comparisonKey` がホーム・標準フォルダ等の集合に入るか(:1470-1478) | nonisolated | A1 |
| J71 | `SecretFolderStore.Matcher.contains(path:)` ViewModels/SecretFolderStore.swift:75 / `isSecretAppWide` :107 | パス | シークレットフォルダの配下か(`comparable` のバイト列前方一致 :77-87) | どこからでも(nonisolated、:107 はロック付き) | A1 |

計 71 行(J1〜J71)。

---

### 3-2. パスを正規化・比較する関数

| # | 名前(file:line) | 何をするか | 証拠 |
|---|---|---|---|
| N1 | `MountTable.normalized(_:)` Services/FileOperations/MountTable.swift:154 | 末尾の `/` だけを落とす。`/private` は外さない(`standardizingPath` / `resolvingSymlinksInPath` を使わない理由をコメントで明記) | A1, C(:152-153) |
| N2 | `MountTable.path(_:isAtOrUnder:)` :163 / `path(_:isAtOrUnderAnyOf:)` :171 | 区切りまで見る前方一致。`/` は全部の祖先。正規化は呼び出し側(AnyOf は自分で N1) | A1 |
| N3 | `MountTable.entry(containing:)` :69/:80、`isOnAnUnmountedVolume` :119 | URL 版は `standardizedFileURL`(:81, :120)を通す。パス版は N1 だけ | A1 |
| N4 | `FileSystemChange.path(of:)` Services/FileOperations/FileSystemChange.swift:229 | `MountTable.normalized(url.path)`。大小・Unicode・`/private`・リンクは揃えない | A1 |
| N5 | `BookExistenceProbe.comparablePath(_:)` ViewModels/BookSavedDataEraser.swift:198 | NFC(`precomposedStringWithCanonicalMapping`)、先頭の `/private/` を外す、末尾の `/` を落とす。大小は畳まない | A1, C(:196-197) |
| N6 | `BookExistenceProbe.isSamePlace` :190 | N5 で比べ、違えば記録パスに `resolvingSymlinksInPath` をかけて比べ直す | A1 |
| N7 | `SecretFolderStore.comparable(_:)` ViewModels/SecretFolderStore.swift:97 + `Matcher` :64-87 | N1 → N5。バイト列の区切り付き前方一致 | A1 |
| N8 | `CollectionStore.DirectChildMatcher.key` ViewModels/CollectionStore.swift:1481 | N5(N1(path))。親フォルダの一致だけを見る(:1486-1490) | A1 |
| N9 | `FileOperationService.comparisonKey(_:)` Services/FileOperations/FileOperationService.swift:1542 | `/System/Volumes/Data` を外す・末尾 `/`(N10)→ `folding(.caseInsensitive)`。NFC 化はしない(コードに無い)。`/private` は外さない | A1 |
| N10 | `FileOperationService.spelledOutsideDataVolume` :1547 / `FileBrowserState.pathOutsideDataVolume` ViewModels/FileBrowserState.swift:1645 | `/System/Volumes/Data/` の接頭辞を外す(+ N1) | A1 |
| N11 | `FileOperationService.overlaps` :1525/:1531、`isSameEntry` :1642、`isSameItemOrInside` :1621、`comparisonForms` :1603 | N9 の鍵で前方一致 / 一致、大小違いは `FileIdentity` / `refersToSameEntry` で実体を確かめる。`comparisonForms` は親を `resolvingSymlinksInPath` した綴りも足す | A1 |
| N12 | `FileOperationService.isOnSameVolume` :199、`containsMountPoint` :1651、`withLocksLifted` 内 `resolved` :219 | 親を `resolvingSymlinksInPath` してから比べる | A1 |
| N13 | `FileOperationPreflight.checkNotInsideSource` Services/FileOperations/FileOperationPreflight.swift:284 | `standardizedFileURL.resolvingSymlinksInPath()` で両側を揃え、素の `hasPrefix(source + "/")` | A1 |
| N14 | `AutoRename.canonicalPath(_:)` Models/AutoRename.swift:225 / `canonicalPath(of:)` :235 | N10 → N1 → `/private/var` `/private/tmp` `/private/etc` の配下だけ `/private` を外す(:227-229)。URL 版は先に `standardizedFileURL` | A1 |
| N15 | `DirectoryProbe.comparablePath` Services/FileBrowser/DirectoryProbe.swift:119 | N10 → N1。保護下の判定は素の `hasPrefix($0 + "/")`(:72, :79) | A1 |
| N16 | `FolderAccessStore.normalizedComponents` ViewModels/FolderAccessStore.swift:336 | `standardizedFileURL.pathComponents`、2 番目の成分が `private` なら外す。成分の前方一致(:307, :320) | A1 |
| N17 | `FavoriteLocationStore.path(for:)` ViewModels/FavoriteLocationStore.swift:103、`SmartLibraryStore.containsFolder/addFolder` ViewModels/SmartLibraryStore.swift:177/183、`FileDropPlan.path(of:)` Models/FileDropPlan.swift:71、`FileBrowserOperations.paths(of:)` ViewModels/FileBrowserOperations.swift:1050、`FileBrowserState` の cut 判定 :1350、`DirectoryBrowser.isVolumeRoot` Services/DirectoryBrowser.swift:308 | `MountTable.normalized(url.standardizedFileURL.path)` で完全一致 | A1 |
| N18 | `SiblingFinder.identityPath` Services/SiblingFinder.swift:130、`SidePanelBrowserState.isSamePlace` ViewModels/SidePanelBrowserState.swift:206、ViewerView の履歴削除 Views/ViewerView.swift:1163-1167、AppState の隣の本の除外 ViewModels/AppState.swift:2371-2372、`CollectionCoverSourceStore` Services/CollectionCoverSourceStore.swift:77-78、`CollectionAutoFolderRow` Views/Welcome/CollectionAutoFolderRow.swift:210、マウント先の照合(VolumeUnmounting.swift:19、FileBrowserVolumeActions.swift:21/27/60、FileBrowserTreeView.swift:623/974/1357/1647/1758、FileBrowserListing.swift:265) | `standardizedFileURL.path` で完全一致(N1 なし) | A1 |
| N19 | 素の `path ==`:`RecentFilesStore.insert` ViewModels/RecentFilesStore.swift:221、`LastActiveBookStore.record` ViewModels/LastActiveBookStore.swift:45、`FileBrowserState.id(for:)` ViewModels/FileBrowserState.swift:1759、`CollectionStore.unregisteredURLs` ViewModels/CollectionStore.swift:1510-1511、`CollectionStore.normalizedRegisteredBookPaths` :604(N1 のみ) | 揃えずに(または N1 だけで)比べる | A1 |
| N20 | `FileBrowserState.watchedFolderSpellings` ViewModels/FileBrowserState.swift:1654 | 書いた綴り + `resolvingSymlinksInPath` の綴り + `/var` `/tmp` `/etc` 配下なら `/private` 付きの綴り | A1, C(:1659) |
| N21 | `FileBrowserListing.onDiskSpelling(of:)` Services/FileBrowser/FileBrowserListing.swift:310 | 成分ごとに `nameKey` を読み、大小だけ違えばディスク上の綴りへ(ファイルに触る) | A1 |
| N22 | `CollectionStore.AutoFolder.canonicalBlocking` ViewModels/CollectionStore.swift:1356 / `canonical` :1365 | N23 でリンクを辿れる所まで辿り(ネットワークの手前で止まる)、ローカルなら N21(:1357-1361) | A1 |
| N23 | `FileBrowserLinkResolver.followSymbolicLinks` Services/FileBrowser/FileBrowserLinkResolver.swift:204 / `followSymbolicLinksAsFarAsAllowed` :211 / `walk` :217 / `symbolicLinkTarget` :245 / `lexicalComponents` :253 | 成分ごとに `lstat` してリンクなら置き換える(32 段まで)、`.`/`..` は字面で畳む、`mayRead` が false の所で `.refused`。`/private` の特別扱いなし | A1 |
| N24 | `FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes` Models/FileBrowserTreeWatchPlan.swift:68 | `readlink` で 1 段ずつ解く(40 段まで)、ネットワークに入ると nil、無い成分からは残りを足して返す(:84-86) | A1, C(:64) |
| N25 | `SmartLibraryScanner.pathRespeller(root:)` Services/SmartLibraryScanner.swift:52 | `realpath` した根の下のパスを、利用者の綴りの根へ書き戻す(実体のパス → 綴り) | A1 |
| N26 | `PageRef.normalizedPath` Models/PageRef.swift:251、`PageKeyRelocation.relocated` Services/BookRelocation.swift:128 | 末尾 `/` 1 つを落とす / `old + "/"` の素の前方一致でページの鍵を付け替える | A1 |
| N27 | `KnownBooks.matchKey` ViewModels/KnownBooks.swift:69、`FileNameValidation` Models/FileNameValidation.swift:113 | 名前(パスではない)を NFC + 小文字 / NFC + `.caseInsensitive` に畳む | A1, C(KnownBooks.swift:56-68) |
| N28 | `FileBrowserGoMenu.resolve` Views/FileBrowser/FileBrowserGoMenu.swift:272 | `~` を展開して `standardizedFileURL` | A1 |

計 28 行(N1〜N28。N17・N18・N19 は同じ形の複数箇所をまとめた行)。

---

### 3-3. 重複(同じ問いに違う答え方をする組)

| 組 | 同じ問い | 違い(根拠) |
|---|---|---|
| D1: J1 / J4 / J5 / J8 / J9 / J10 / J11 / J15 / J16 / J17 / J18 / J19 | 保存データのブックマークから「その本は今どこにあるか / あるか」 | ゴミ箱を除くもの(J1 :102、J5 :90、J8 :53、J11 :1628、J15 :105、J17 :320、J18 :745、J19 :342)と除かないもの(J4 :53-58、J9 :45-48、J10 :184-186)。スコープを開くもの(J1、J5、J8 :65-69、J11、J15、J17、J18)と開かないもの(J9、J10)。記録パスへ落ちるもの(J4、J5、J8 :57、J9/J10 のレイアウト・メタデータ段、J16 :67、J19 :340)と落ちないもの(J1 は落ちずに unreachable、J11、J15)。答えの段数:4 値(J1)/ 3 値(J4・J5)/ 3 値 + 期限(J8)/ 有無だけ(J9〜J11、J15、J16)/ 4 値(J17)。J17 は EPERM/EACCES を「無い」に数える(:336)が、J22 は同じ errno を unknown にする(LastBookPresence.swift:47-48)。J18 は解決失敗を「無い」として行を捨てる(:745)が、J1 は解決失敗を `.unreachable` にする(:103-106)。J4 は記録パスとの比較をせず、J5 は比較する(C BookSavedDataEraser.swift:72-74) |
| D2: J22 / J23 / J24 / J17(respondsAsMissing) / J25 / J27(isPresent) / J28 / J29 | パスに「ある / 無い / 分からない」 | 未マウント:absent(J22 :38)/ volumeNotConnected(J23 :29)/ unreachable(J24 :168)/ volumeNotConnected(J25 :33)/ unknown(J27 :1907)。リンク:stat で辿る(J22 :45、J23 :31、J17 :334)/ lstat で辿らない(J24 :165、J25 :40、J29 :1666)/ fileExists(J27 :1902、J28 :274)。EPERM:unknown(J22)/ unreadable(J23)/ unreachable(J24)/ missing(J17 :336)/ noAccess(J25 :43)。スコープ:開く(J22 :41、J17 :331)/ 開かない(J23、J24、J25、J27、J28)。J17 は stat が**成功**しても missing を返す(:334) |
| D3: J2 / J32 / J27 / J25 / NonBookFolderSweeper の照合 | その場所のボリュームが今つながっているか | J2 は記録 UUID をローカルの UUID 集合(J36)と照合、無ければ `/Volumes/<名前>`(:173-185)。J32 は `/Volumes/<名前>` の文字列だけ(:119-123)。J27 と J25 は `volumeIdentifier`(J35、ネットワークは `mount:` ハッシュ)の不一致を見るが、J27 は unknown(:1907)、J25 は volumeNotConnected(:35-37)。NonBookFolderSweeper.swift:54-59 は `volumeIdentifier` を、記録した `FileNodeIdentifier.volumeUUID`(:44)と比べる ―― ネットワークでは `mount:` 形と UUID 形が並ぶので一致しない(この帰結は動かして確かめていない) |
| D4: J34 / J37 / J38 / J39 / J40 / J41 | ネットワーク上か | J34・J37・J39・J40・J41 は文字列の最長一致でリンクを辿らない。J38 はリンクを 1 段ずつ辿ってから判定(C CLAUDE.md の Finder タグの項「judged after following links step by step」)。J39 と J40 は同じ式の重複実装(ExternalMoveSweeper.swift:76-77 と FolderSettingBookmarks.swift:81-82) |
| D5: J42 / J43 | ゴミ箱の中か | J42 はパス成分の一致(:120)。J43 は部分文字列(AutoRenameService.swift:628)で、末尾が `/.Trashes` のパスは拾わない(式の上で)。J43 は `BookmarkResolution` も通さず直に解く(:614) |
| D6: J46 / J48 / J49 / J57 / J58 | 記録したパスと今の場所は同じか(移ったか) | J46 は N5 + 記録側のリンク解き。J48・J49 は N5 だけ(記録側のリンクを解かない)。J46 のコメントは、リンクを通った記録パスを解かないと「起動のたびに付け替え、リンクから開くと戻す」を繰り返したと書く(C BookSavedDataEraser.swift:186-188)―― J48・J49 はその形のまま。J57 は N14。J58 は N1 だけ(NFC・`/private`・大小を揃えない)。J48 は解いた先の実在を見ない(:58-61)が J46 を使う J6 は見る(:116) |
| D7: J52 / J53 / J54 / J55 | 開いた本は、iノードが同じ古い行の本か | 複数一致のときの選び方が違う:全部移して元は辞書順の先頭(J52 :342、J55 :1539)/ updatedAt 最新の 1 行(J53 :215、J54 :537)。J54 だけ parsed-only の行の扱いを持つ(:531, :536)。4 つが返す元の bookID が違うとき、AppState は最初の非 nil を採る(AppState.swift:1656) |
| D8: J59 / J60 / J61 / J62 / J63 / J64 | 同じファイルか | J59 = ino + (UUID または dev)、`attributesOfItem`。J60 = dev + ino + 作成日時、lstat。J61 = ino + dev、lstat。J62 = volumeIdentifier + ino + mtime + size、lstat。J63 = パス + dev + ino + size + mtime、stat。J64 = ino + dev + size + mtime。dev(st_dev)はマウント順で変わる(C FileNodeIdentifier.swift:12-21)が、J60・J61・J63・J64 は dev を使う。ボリュームの同定も J35(ローカル UUID / `mount:` ハッシュ)・J36(ローカル UUID のみ)・J59(`volumeUUIDStringKey`、取れなければ nil)の 3 通り |
| D9: J65 / J66 | 前回と中身が替わったか | J65 はページ数 + (ファイルなら)mtime・size、フォルダはページ数だけ(:67-72)。J66 は mtime・size だけで、フォルダも mtime で比べる(ContentView.swift:1576-1577)。CLAUDE.md は「folders are compared by page count only, their mtime moves with `.DS_Store`」と書く(C CLAUDE.md の Reading state の項) |
| D10: J30(isSingleBookFolder) / J7(isNonBookFolder) | そのフォルダは本か | 列挙の失敗を J30 は「本ではない」、J7 は「分からない」と答える(C BookSavedDataEraser.swift:141-144)。意図した差としてコメントに書かれている |
| D11: N5 / N9 / N14 / N15 / N16 / N17 / N18 / N19 / N1(N4) | 2 つのパスは同じ場所か / 配下か | NFC:N5 のみ。大小:N9 のみ畳む。`/private`:N5 は先頭なら常に外す、N14 は var/tmp/etc の配下だけ、N16 は 2 番目の成分が private なら外す、N1・N9・N15 は外さない、N17・N18 は `standardizedFileURL` 任せ(C MountTable.swift:152-153・BookSavedDataEraser.swift:196 が「実在に左右される」と書く)。`/System/Volumes/Data`:N9・N14・N15 のみ外す。リンク:N6・N12・N13・N20 は `resolvingSymlinksInPath`、N22 は N23 で辿る、N25 は `realpath` で逆向き(実体 → 綴り)、他は解かない。素の `path ==`:N19 |
| D12: `resolvingSymlinksInPath` / N23 / N24 / N25(`realpath`) | リンクを解いた実際のパス | `resolvingSymlinksInPath` は先頭の `/private` を外す(C MountTable.swift:152-153、FileBrowserState.swift:1659)。N24 は `/var/…` を `/private/var/…` にする(C FileBrowserTreeWatchPlan.swift:64)。N23 はネットワーク・保護下の手前で止まる(`mayRead`)、N24 はネットワークで nil。N25 は libc の `realpath` |

重複の組 12(D1〜D12)。

---

### 不明として残したもの

- J8:`BookExportViewModel.totalSourceSize`(BookExportViewModel.swift:730-737)を呼ぶスレッド ―― 呼び出し元を追っていない。
- J12:`CollectionStore.resolvedURL(for:)` の呼び出し元 ―― アプリ内に当たりが無く、使われているかどうか。
- J21:`HomeInspectorTagsSection.read` を呼ぶスレッド ―― 呼び出し元を追っていない。
- J26・J43・J57 の後半:`AutoRenameService` の隔離(クラス宣言を確かめていない)。
- J29・J61:`FileOperationService` の隔離(宣言を確かめていない。CLAUDE.md は「`FileOperationService` は actor」と書く —— FileSystemChange.swift:236 のコメントも同じ —— が、ここでは宣言の行を読んでいない)。
- D3 の帰結(ネットワーク上の本の NonBookFolderSweeper の照合が一致しないこと)と D6 の帰結(J49 がリンク経由で登録した本を毎回「移った」と報告するか)―― 式から読める違いだけを書き、動かしては確かめていない。
- J59 がシンボリックリンクを辿るか(`attributesOfItem` の振る舞い)―― このリポジトリの中に実測・記述が無い。

#### Part 3 の不明のうち、取りまとめの段で確かめたもの(A1)

- J8 `BookExportViewModel.totalSourceSize` のスレッド: FileIO(`FileIO.perform` の中で呼ぶ。ViewModels/BookExportViewModel.swift:802-805)。
- `AutoRenameService` の隔離: `@MainActor`(Services/AutoRename/AutoRenameService.swift:26-27)。ただし J43(ゴミ箱の部分文字列の判定)は `FileIO.perform` の閉包の中で走る(同 :609,628)。
- `FileOperationService` の隔離: `actor`(Services/FileOperations/FileOperationService.swift:19)。

## 不明の一覧(全部の部から)

| 部 | 項目 | 理由 |
|---|---|---|
| 1a-1 (e) | SMB などの共有で、移動の前後に inode が保たれるか | リポジトリに実測・記述が無い(B が要る) |
| 1a-1 (g) / 2 U1 | ブックマークがリンク先の実在のパスへ解けるか | コメントの観察(C BookSavedDataEraser.swift:186-188)だけ。この調査では測っていない |
| 1a-1 (g) / 1b §1 (g) / 2 U2・U3 | リンクの綴りで登録したコレクションの本・シークレット/スマートライブラリの対象フォルダが、実在のパスへ書き換わるか | 上の前提次第。式の上ではそうなる(CollectionStore.swift:1821-1826、FolderSettingBookmarks.swift:56-63) |
| 1a-1 (g) / 1b §1 (g) / 3 J59 | 本のファイル自体がリンクのとき `FileNodeIdentifier.current`(`attributesOfItem`)の inode はリンク自身か先か | OS の振る舞い。リポジトリに実測・記述が無い |
| 1a-2 (a) | 別ボリュームへコピー + 削除した後に履歴の古いブックマークが解けるか | OS の振る舞い |
| 1a-2 (f) / 1a-4 (f) / 1b §1 (f) | 同じパスに置き換えた後、古いブックマークが新しい項目へ解けるか | OS の振る舞い |
| 1a-2 (g) / 1a-3 (g) | リンクで開いた本の履歴・前回の本のブックマークが、どちらの綴りへ解けるか | OS の振る舞い |
| 1a-4 (b2) | 起動中に許可したフォルダが外で動いた後、開いたままのスコープで新しいパスをどこまで読めるか | リポジトリに実測・記述が無い |
| 1a-4 (d) | ゴミ箱へ解けた許可が環境設定でどう見えるか | 画面を確かめていない |
| 1a-4 (g) / 1a-5 (g) | リンクの綴りの本のパスと、実在のパスの許可・シークレットフォルダが一致しない場面 | 文字列の比較であることは A1、実際の場面は測っていない |
| 1b §2 (b) | ネットワーク上の自動登録フォルダが外で動いたときに見えるもの | 古いコメント(Models/BookCollection.swift:43-44)と今のコードが食い違う |
| 1b §4 | 消えた・繋がっていないよく使う項目のツリーの行の描き方 | 描画のコードを読んでいない |
| 1b §6 (g) | 自動リネームの対象にリンクのパスを登録できるか | 実測が無い |
| 3 | J12 `CollectionStore.resolvedURL(for:)` が使われているか、J21 `HomeInspectorTagsSection.read` のスレッド | 呼び出し元を追い切っていない |
| 3 | D3・D6 の式の違いが実際にどんな結果になるか | 動かして確かめていない |
