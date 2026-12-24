# ファイル・フォルダの同定と追従の共通化 ―― 調べた結果(2026-12-09、段階 1)

この文書は docs/development-flow.md の段階 1(調べる)の結果を書く。仕様と計画はこの後に別の文書で書き、この文書を参照する。
調べる対象の土台は、今のアプリ(main の `ee5797ab` = v1.90 + ホームの UI + コレクションの同期 + CLAUDE.md の追記)。
ブランチ `file-identity-library` の L0(`c099d19e`)は点検で違反が見つかっており(`file-identity-audit-2026-12-09.md`)、調べる対象には含めない。
前の棚卸し `file-identity-inventory-2026-12-06.md` は出発点として使うが、その行をそのまま事実としては採らない(印の無い行・推測の行があるため)。

## 読んだもの

作業を始める前に読んだもの(INV-1)。

| 読んだもの | この作業に当たる決まり |
|---|---|
| CLAUDE.md(全体) | 「No feature manages file or folder paths on its own」「Commonizing parts always comes with an abstract window」「Never build something whose review cannot converge」/ Blocking file I/O goes through `FileIO`, never on main / bookmarks only through `BookmarkResolution` / 新しく本を開く入口・移動の追従(`BookRecordRelocator`・`FileSystemChange`・`BookRelocationNotice`)/ 機能の ON/OFF / シークレットウインドウ・シークレットフォルダ / 保存データの JSON / `StoreSchemaGuard` |
| MEMORY.md と、次のメモ: commonization-rules・no-per-feature-path-management・restart-from-v190・qooviewer-file-identity-scheme・bookmark-resolution-error-codes・st-dev-changes-with-mount-order・foundation-standardizedfileurl-private-prefix・design-for-realistic-use-not-rare-cases・main-thread-cost-check-per-function・feature-off-stops-feature-specific-work・file-identity-unification-project・goal-means-inversion・verify-existing-spec-before-implementing・qoo-flow-gates | 記録はファイル・フォルダごとに 1 つ / 窓口は操作ごとに 1 本、値の型だけを見せる / 見える振る舞いを変えない、新しい振る舞い・状態を足さない / 機能境界を広げすぎない(UI への反映は機能側)/ 同定できない ≠ 移動・削除 / ボリュームは volumeUUID で同定(st_dev はマウント順で変わる)/ `/private` の扱い / まれな場面で仕様を複雑にしない / メインで重い処理をしない |
| docs/conventions/ の 8 つの規約と docs/development-flow.md | 調べる対象の 8 欄、証拠の種類、漏れ探し、試作、合意の流れ |
| .claude/plans/file-identity-inventory-2026-12-06.md・file-identity-library-design-2026-12-08.md・file-identity-audit-2026-12-09.md | 前の棚卸し・設計案(§9 は点検で違反あり)・点検の結果 |

## 要件

- R1: ファイル・フォルダの同定と追従(在るか・どうなったかの判定、移動・名前の変更・削除・ゴミ箱・ボリュームの未接続への追従、登録したパス情報の更新と削除、パスの正規化と比較)を、機能のことを知らないライブラリにする。判定の結果を UI にどう出すかは各機能が持つ(会話 2026-12-08T13:40)。
- R2: 1 つのファイル・フォルダにつき同定の記録は 1 つにし、各機能はそれを参照するだけにする。各機能が個別にパス・実体のパス・ブックマーク・inode・ボリュームを持たない(会話 2026-12-08T12:52、CLAUDE.md)。
- R3: 共通部品は窓口の抽象化とセットにする。機能から見えるのは操作ごとに 1 本の入口と値の型だけで、記録の置き場所と保存の仕組みは窓口の中に閉じる(会話 2026-12-08T12:55)。
- R4: 統一するのはライブラリの中の動作(同定の記録・在るかの答え・パスの比べ方・移動の検出と記録の更新)だけにする。答えを受けて何をするか(見せ方・消すか・尋ねるか・いつ確かめるか)と、本の中身についての判断は機能側に残し、機能側の振る舞いは変えない。新しい機能・状態を足さない(会話 2026-12-08T21:48「同一アプリなのだから振る舞いは統一されるべき」・2026-12-08T22:19「統一したいのは機能境界の内側(ライブラリ内の動作)だけ」、CLAUDE.md、M/commonization-rules)。
- R5: シンボリックリンクを通して登録したものは、今と同じく、リンクの先の実体を移しても同じ本・同じフォルダとして見え、保存データを引き継ぐ。リンクを張り替えて実体とリンクの結びつきが変わる場合も扱う(会話 2026-12-08T14:33・14:37・14:42)。
- R6: コレクションの同期フォルダが持っている自前のパスの扱い(`autoFolderVolume`・`AutoFolder.canonical`・`syncFolderStatus`・`relocateFoundLocations`)を、最初に共通の手順へ吸収する(会話 2026-12-08T13:40、CLAUDE.md)。
- R7: 特定の場面(シークレットフォルダなど)専用ではなく、汎用の仕組みにする(会話 2026-12-08T13:47)。
- R8: 共通化の結果は、前の実装より可読性・保守性・拡張性・速度・堅牢性・単純性で悪くせず、要件に対して最小にする(会話 2026-12-08T12:18・12:30・13:41・15:22)。
- R9: 同じ場所か(とフォルダの下にあるか)の判定は 1 つ: 記録した綴り、またはその綴りのリンクを解いた先が、今の場所に一致すれば同じ場所とする。リンクの綴りを実体のパスへ書き換えない(統一先は今の起動時の掃き出し `BookExistenceProbe.isSamePlace`)。
- R10: 在るかの答えは 7 通り(在る・無い・ゴミ箱の中・ボリュームが繋がっていない・応答しない・権限が無い・場所を確定できない)に統一する。答えをどう扱うか(見せ方・消すか・尋ねるか)は各機能が持つ。
- R11: パスの比べ方は 1 つ: `..` を解き、先頭の `/private` と `/System/Volumes/Data` を外し、NFC に揃え、そのボリュームが大文字小文字を区別しないときだけ大文字小文字を区別せずに比べる。
- R12: 記録の更新は 1 か所で行う: (a) 移動を見つけたら 1 つの記録を更新する。ネットワークの共有も、繋がっていて応答するなら期限付きで追う。ゴミ箱の中と繋がっていないボリュームは追わない。(b) 開いたファイルが記録と同じだと確かめられたら、記録のブックマークを作り直す(使えなくなったものも上書きする)。(c) 確定できない記録を、渡された分だけまとめて確かめ直す入口を 1 本置く。今アプリが持っている読む許可(記録したパスを含むフォルダの許可など)の中で、記録したパスにファイルがあればブックマークを作り直す。いつ呼ぶか・利用者にどう尋ねるかは機能側が持つ(会話 2026-12-08T22:16「推奨でよい」・22:24・22:29)。

## 枠の点検

目的(1 文): 共通化で変える物と、それに頼っている所・保存済みのデータ・今の振る舞いと使い方・OS の振る舞いを、設計の前に漏れなく事実として集める。

| 点検 | 結果 |
|---|---|
| 1 軸 1 概念か | 行は「同定に関わる物」(記録する値・判定する関数・追従する関数・比べる関数)、列は 8 欄。行と列を混ぜない。機能(コレクション・履歴など)は行の属性として書き、軸にしない |
| 行はコードから網羅したか | 行の一覧は、変える物の名前を試作の作業ツリーで変えてビルドしたエラーの一覧(A2)と、名前で参照されない鍵の文字列の検索から作る(INV-6)。前の棚卸しの一覧は照合にだけ使う |
| 爆発するなら層で分けたか | 層を 4 つに分ける: 記録(何をどこに持つか)/ 判定(在るか・どうなったか)/ 追従(付け替え・削除)/ 比べ方(正規化・比較)。各層の中で行を並べる |
| 外した次元とその理由 | 「使う側 × 出来事」の全マスは作らない(必須ではない ―― CLAUDE.md、会話 2026-12-08T12:52)。DB アクセスの共通化は次の作業なので、保存の仕組みの比較はここでは扱わない(保存されている値の形は「保存済みのデータ」の欄で扱う) |

未解決の問題: なし。

## 1. 変える物

共通化で 1 か所へ吸収する候補(同定に関わる物の全部)。層ごとに並べる。宣言の場所は付録 [uses-a2.md](file-identity-investigation-2026-12-09/uses-a2.md) の「まとめ」(A2 で確かめた)。
どれを実際に変えるかは計画で決める(要件 R1〜R8 に結びつくものだけ)。

| 層 | 物 | 証拠 |
|---|---|---|
| 記録 | 本の行 4 種(Bookmark・BookLayoutSettings・BookMetadata・CollectionItem)の bookID・bookmarkData・inodeNumber・volumeDeviceNumber・volumeUUID(と計算プロパティ fileNodeIdentifier)。BookLayoutSettings の externalCoverBookmarkData | A2 付録 第 4〜6 回、A1 漏れ探しの L2 |
| 記録 | bookID とページの鍵だけを持つ行: BookReadingState・PageLayoutOverride・PageRotationOverride | A2 付録 第 4 回 |
| 記録 | BookCollection.autoFolderPath・autoFolderVolume(同期) | A2 付録 第 2 回、A1 付録 saved-data |
| 記録 | パス・ブックマークで覚えるフォルダの設定と一覧(UserDefaults): フォルダの許可(FolderAccessStore.Grant)・フォルダの設定のブックマーク(FolderSettingBookmarks)・シークレットフォルダ・スマートライブラリ・よく使う項目・履歴・前回の本・自動リネームの対象と除外・最後のフォルダ | A1 付録 saved-data B、A2 付録 第 1・7 回 |
| 記録 | 値の写し: BookSourceFacts・BookRowAnchors・Bookmark.Snapshot・BookRelocationPlan.Locator・CollectionStore.PendingItem・ItemSnapshot | A2 付録 第 7 回 |
| 判定 | BookLocation / BookLocationResolver(isInTrash・outsideTrash を含む)・BookExistenceProbe・StoredBookLocator・LastBookPresence・CollectionItemOpenProbe・CollectionStore.SyncFolderStatus と syncFolderStatus・AutoRenameTargetProbe・DirectoryProbe・NetworkVolumeReading・MountTable・ContentFingerprint、ほかに付録 behaviour-and-usage の Part 3 の判定 71 | A2 付録 第 1・2 回、A1 付録 Part 3 |
| 追従 | FileSystemChange / FileSystemChangeCenter・BookRelocationPlan・PageKeyRelocation・BookRelocationNotice・BookRecordRelocator・ExternalMoveSweeper・NonBookFolderSweeper・FolderSettingBookmarks・各ストアの reconcileBookIDIfMoved・applyBookRelocation・backfillFileNodeIdentifier・CollectionStore.relocateFoundLocations・各フォルダの設定の relocate | A2 付録 第 1〜3 回、A1 漏れ探しの L6 |
| 比べ方 | FileNodeIdentifier・FileIdentity・FileOperationService.comparisonKey・AutoRename.canonicalPath・FolderAccessStore.isAncestor・CollectionStore.AutoFolder(canonical)、ほかに付録 Part 3 の正規化と比較 28 | A2 付録 第 1・2 回、A1 付録 Part 3 |

## 2. 使う所の全部

試作の作業ツリー `.claude/worktrees/identity-a2`(`ee5797ab`)で、上の記号を宣言だけ改名し、**ビルドが通るまで**エラーの位置を直し続けて数えた(A2。7 回、エラーの打ち切りは全回 0。
改名した字句の数が「宣言 + 記録した使う所」と全回で一致)。全部の file:line は付録 uses-a2.md。行の数(アプリ / テスト)の主なもの:

| 記号 | アプリ | テスト |
|---|---|---|
| MountTable | 276 | 61 |
| FileNodeIdentifier | 85 | 46 |
| FileSystemChange | 79 | 80 |
| CollectionItem.bookID | 71 | 57 |
| FileIdentity | 40 | 5 |
| DirectoryProbe | 39 | 19 |
| BookmarkResolution | 29 | 2 |
| BookRowAnchors | 29 | 1 |
| AutoRename.canonicalPath(2 つ) | 25 | 22 |
| BookLocationResolver | 23 | 23 |
| BookReadingState.bookID | 23 | 15 |
| StoredBookLocator | 23 | 7 |
| BookRelocationPlan | 19 | 7 |
| BookLocation | 18 | 0 |
| PageKeyRelocation | 18 | 12 |
| Bookmark.bookID | 18 | 2 |
| CollectionItem.bookmarkData | 17 | 0 |
| BookLayoutSettings.bookID | 16 | 3 |
| BookRelocationNotice | 16 | 9 |
| BookExistenceProbe | 15 | 11 |
| BookMetadata.bookID | 14 | 1 |
| BookLocationResolver.isInTrash | 13 | 3 |
| CollectionStore.AutoFolder | 13 | 8 |

- `CollectionStore.location(for:)` はアプリから使われていない(テストだけ 1)。(A2)
- 名前で参照されない鍵(UserDefaults の鍵・JSON の鍵・列の名前・ファイル名)は、付録 saved-data の「作る所 / 読む所」(文字列の検索と、その鍵を読み書きする型 ―― A1)と、
  それを読み書きする型の A2(第 1・7 回: FolderSettingBookmarks・FolderAccessStore.Grant など)を合わせて使う(INV-6)。

## 3. 保存済みのデータ

全行の表(60 行。種類 / 名前 / 値の形 / 作る所 / 読む所 / 古い版の形 / 証拠)は付録 [saved-data.md](file-identity-investigation-2026-12-09/saved-data.md)。
調べたのは `ee5797ab` の中身だけ(別のエージェントが `git show` / `git grep` で読んだ。どの行も A1 か C。引用の 4 か所を私が読み直して合っていることを確かめた)。

| 種類 | 行数 | 要点 | 証拠 |
|---|---|---|---|
| SwiftData | 27 | 本の行 4 種(Bookmark・BookLayoutSettings・BookMetadata・CollectionItem)が、それぞれ bookID(パス)・bookmarkData・inodeNumber・volumeDeviceNumber・volumeUUID を持つ。BookReadingState・PageLayoutOverride・PageRotationOverride は bookID とページの鍵だけ。BookCollection は autoFolderPath・autoFolderVolume | A1(付録の各行) |
| UserDefaults | 15 | 履歴(新旧 2 形式)・前回の本・フォルダの許可・フォルダの設定のブックマーク(パス → Data)・シークレットフォルダ・スマートライブラリ・よく使う項目・最後のフォルダ・書き出し先・自動リネームの規則と除外と実行の記録 など | A1 |
| ファイル | 8 | 本のページ一覧のキャッシュ・ページの絵・ファイルブラウザの絵・catalog.json・corpus.json・replace-backups.json・qooMeta の settings.json と drafts.json | A1 |
| 保存データの JSON | 10 | 本ごとに bookID と inode・デバイス番号・UUID。ブックマークは入れない。取り込みは見つけた場所のパスで入れる | A1 |

互換性に効く事実:
- **本の bookID は、開いた URL の `.path` のまま**で、リンクを解かず `/private` も外さない(A1 付録、BookLoader の `id: url.path`)。同じ本でも、コレクションから開けばブックマークを解いた URL、スマートライブラリから開けば対象フォルダの綴りへ戻したパスになる(A1)。
- **フォルダの本のページの鍵は、ページの絶対パス**。bookID と一緒に変わる(C: CLAUDE.md、A1 付録)。
- **登録するフォルダのパスの作り方が機能ごとに違う**: よく使う項目・スマートライブラリ・シークレットフォルダ(画面から足したもの)は `MountTable.normalized(standardizedFileURL.path)`、自動リネームは `AutoRename.canonicalPath`、コレクションの自動登録フォルダは `AutoFolder.canonicalBlocking`(リンクを辿り、ディスクの綴り)、スマートライブラリとシークレットフォルダの取り込みは末尾の `/` を落とすだけ(A1)。
- **`BookCollection.autoFolderPath` の v1.90 以前の行**は、選んだ URL の `.path` のまま(書き直す処理は無い)(A1)。
- **ボリュームの同定が 2 系統**: `FileNodeIdentifier.volumeUUID`(UUID が無ければ nil)と `MountTable.volumeIdentifier`(UUID が無いボリュームは `mount:<ハッシュ>`。autoFolderVolume・自動リネームの対象・ファイルブラウザの絵の鍵が使う)(A1)。
- inode・st_dev の列は 2026-08-03、volumeUUID は 2026-09-10 に足された。それより前の行は nil で、本を開いたときに書き足す(A1、`git log -S`)。
- **`autoFolderVolume` とコレクションの同期はまだリリースしていない**(CHANGELOG の [Unreleased]。`StoreSchemaGuard` の世代 7 は「リリースするまで書き換えてよい」)(A1・C、漏れ探しの L42)。

## 4. 今の振る舞い

全行の表(機能 × 出来事、142 行)と、判定・正規化の関数の一覧(判定 71・正規化と比較 28・重複 12 組)は付録 [behaviour-and-usage.md](file-identity-investigation-2026-12-09/behaviour-and-usage.md)。
調べたのは `ee5797ab` の中身だけ(別のエージェント。どの行も A1 か C、分からない所は「不明」。引用の 4 か所 ―― `BookSavedDataEraser.swift:186-194`・`ContentFingerprint.swift:19-24`・
`ContentView.swift:1574-1578`・`CollectionStore.swift:1819-1827` ―― を私が読み直して合っていることを確かめた)。

要点:
- **アプリの中の移動・名前の変更**は `FileOperationService` の `FileSystemChange` 1 本から、`AppStores.handleFileSystemChange` が 12 か所へ配る(A1、漏れ探しの L10 と一致)。
- **アプリの外の移動**は、本の保存データについては起動後に 1 度の `ExternalMoveSweeper`、コレクションの実在確認、フォルダの設定の配下、メタデータの編集ウインドウ、本を開いたときの `reconcileBookIDIfMoved` だけが拾う。**起動中の Finder での移動に、本の保存データを付け替える決まった契機は無い**(A1 `AppStores.swift:326,365-371,522-545`)。
- **リンクの綴りの本の扱いが経路で割れている**:
  - `BookExistenceProbe.isSamePlace` は記録したパスのリンクも解いて比べ、同じ場所なら付け替えない(A1 `BookSavedDataEraser.swift:190-194`。2026-09-23 の監査で、付け替えと戻しを繰り返していたのを止めた ―― C 同 :186-189)。
  - `CollectionStore.reportBooksFoundAtNewPaths` と `FolderSettingBookmarks.movedFolders` はリンクを解かずに比べ、解いたブックマークの場所がパスと違えば付け替える(A1 `CollectionStore.swift:1821-1826`)。
- **「中身が替わったか」が 2 通り**: 開いたときの指紋はフォルダの更新日時を比べない(A1 `ContentFingerprint.swift:19-24`)。前回の本の開き直しはフォルダも更新日時と大きさで比べる(A1 `ContentView.swift:1576-1577`)。
- **判定の答えが入口ごとに違う**(漏れ探しの L20 と一致): 履歴は EPERM/EACCES を「無い」として行を消し、前回の本とスマートライブラリは「分からない」、コレクションは解けなければ消さない側(A1 付録 Part 3)。
- **フォルダの許可はアクティブ化で解き直さない**(マウント・アンマウントとアプリの中の移動のときだけ)(A1 `FolderAccessStore.swift:135-150,172-177`)。
- 重複する判定・正規化(名前の一覧は付録 Part 3 の D1〜D12): ブックマークから場所を割り出すもの 12、そのパスに在るか 8、ボリュームが繋がっているか 4、ネットワーク上か 5、ゴミ箱の中か 2、移ったか 5、開いた本が古い行と同じ本か 4(候補が複数のときの選び方が 2 通り)、同じファイルか 6(ボリュームの見分け方が 3 通り)、中身が替わったか 2、同じ場所か・その下か 9 群、リンクを解いたパス 4。

## 5. 今の使い方

全行は付録 behaviour-and-usage.md の Part 2(U1〜U39)。要点:

| 使い方 | 今のアプリが支えていること | 証拠 |
|---|---|---|
| リンク | リンクの綴りで開いた本は、bookID がリンクのパス。実体を同じボリュームの中で移してリンクを張り替えると、パスで同じ行に当たり、起動時の掃き出しも `isSamePlace` で付け替えない ―― **保存データがリンクの綴りのまま付いてくる**(R5 の使い方)。ただしコレクションの実在確認は、解いたブックマーク(実体)の場所へ付け替える | A1 付録 U1・U2、B §6-6(ブックマークは実体を指す) |
| 外付け | 繋がっていないボリュームの本は消さず、見つからない扱い。ボリュームは UUID で見分ける | A1 付録 U8〜U12 |
| ネットワーク | 掃き出し・フォルダの設定の追従・本でないフォルダの掃除はネットワークのボリュームを見ない。自動リネームはネットワークを断る | A1 付録 U13〜U18 |
| ゴミ箱 | ゴミ箱の中は「在る」に数えず、付け替え先にもしない。置き換えでゴミ箱へ行った本の行は、取り消しで戻る | A1 付録 U19〜U22 |
| 機能の OFF | コレクションの実在確認は止まる。移動への追従(共通の手順)は続く | A1 付録 U23〜U26、C M/feature-off-stops-feature-specific-work |
| シークレットウインドウ・記録しない本 | 付け替え・識別子の補完・ページの鍵の修理をしない | A1 付録 U27〜U29 |
| シークレットフォルダ | 文字列(NFC・`/private`・末尾の `/`)だけで比べ、リンクは解かない | A1 付録 U30〜U33 |
| 取り消し | ファイル操作の取り消しも `FileOperationService` を通り、同じ付け替えで戻る。保存データの削除は `DataUndoStack` で戻る。コレクションの削除の取り消しは autoFolderVolume も戻す | A1 付録 U34・U35、A1 漏れ探しの L37(`CollectionStore.swift:2290-2302,2491`) |
| 複数のウインドウ | ビューアで開いている本(とその中・上のフォルダ)は付け替えを見送る | A1 付録 U36〜U39 |

## 6. OS・サンドボックスの振る舞い

測り方(B): 試作の作業ツリー `.claude/worktrees/identity-probe`(`ee5797ab`、本体と同じ Local.xcconfig を写した。テストホストの署名が Team 付きで ad-hoc でないことは、**走らせた後に** `codesign -dv` で確かめた ―― 走らせる前に確かめなかったのは VER-4 の違反で、`.claude/plans/incidents/2026-12-09-identity-investigation.md` に記録した)に探査のテスト `IdentityProbeTests`
(コミットしない)を置き、サンドボックスの中のテストホストで 1 回走らせた(2026-12-09、macOS 27.2・Xcode 27.2)。結果は添付ファイルを `xcresulttool` で取り出した。
起動ボリュームはコンテナの一時フォルダ(APFS 暗号化)、ほかはテスト用のディスクイメージ(`scripts/test/test-volumes.sh` の apfs / exfat / fat32)。
下のパスは `<TMP>`(一時フォルダの作業場所)・`<VOL>`(イメージの作業場所)に置き換えて書く。
注意: テストホストには Xcode が `/` の読み取りの例外を足すので、**許可の外を読めるか**はここでは測れない(docs/12「サンドボックスの許可を測る探査アプリ」)。その行は下の 6-6 に分けた。

### 6-1. リンクの綴りの解き方(関数ごとに違う)

| 渡したパス | realpath | canonicalPathKey | resolvingSymlinksInPath | standardizedFileURL | 証拠 |
|---|---|---|---|---|---|
| 実体 `<TMP>/d1/Book.cbz` | 同じ | 同じ | 同じ | 同じ | B |
| ファイルへのリンク `<TMP>/link.cbz` | 実体 `d1/Book.cbz` | **リンクのまま** `link.cbz` | 実体 | リンクのまま | B |
| フォルダへのリンクの下 `<TMP>/dlink/Book.cbz` | 実体 | **実体**(途中のリンクは解く) | 実体 | リンクのまま | B |
| `..` を含む | 実体 | 実体 | 実体 | 実体 | B |
| 実在しないパス | 失敗(errno 2) | nil | そのまま | そのまま | B |
| 切れたリンク | 失敗(errno 2) | リンクのまま | リンクのまま | リンクのまま | B |
| 大文字小文字の違う綴り `<VOL>/d.CBZ`(実物は `D.cbz`) | **ディスクの綴り** `D.cbz` | ディスクの綴り | ディスクの綴り | 渡した綴り | B(apfs・exfat・fat32 とも) |

- `canonicalPathKey` は最後の部分のリンク(ファイルへのリンク)を解かず、途中のフォルダのリンクは解く。`realpath` と `resolvingSymlinksInPath` は全部を解く。(B)
- 大文字小文字の違う綴りでも同じ inode に届き、`realpath` と `canonicalPathKey` はディスクの綴りを返す。`standardizedFileURL` は渡した綴りのまま。(B)
- NFD の名前で作ったファイルに NFC の綴りで届く(同じ inode)。フォルダの一覧は作ったときの NFD を返す。(B、apfs・exfat・fat32)

### 6-2. 実体を移してリンクを張り替えたときのブックマーク

| 場面 | 結果 | 証拠 |
|---|---|---|
| 実体を同じボリュームの別のフォルダへ移した | inode は変わらない | B |
| リンクのパスで作ったブックマーク(移す前に作成)を、張り替える前に解く | **移した実体**(`d2/Book.cbz`)へ解ける。stale | B |
| 同じブックマークを、リンクを移した実体へ張り替えた後に解く | 移した実体へ解ける。stale | B |
| リンクを**別のファイル**(同じ名前の新しいファイル)へ張り替えた後に解く | **新しい実体ではなく、元の実体**(`d2/Book.cbz`)へ解ける | B |

- リンクのパスで作ったブックマークは、リンクではなく、作った時点の実体を追う。リンクを張り替えても、ブックマークはリンクについて来ない。(B)

### 6-3. inode が保たれる場面

| 場面 | APFS(起動) | APFS(イメージ) | exFAT | FAT32 | 証拠 |
|---|---|---|---|---|---|
| 名前の変更 | 保たれる | 保たれる | 保たれる | 保たれる | B |
| 同じボリュームの別のフォルダへ移動 | ―(測っていない) | 保たれる | 保たれる | 保たれる | B |
| `Data.write(options: .atomic)` の書き直し(置き換え) | **変わる** | ― | ― | ― | B |
| その場の追記 | 保たれる | ― | ― | ― | B |
| 別のボリュームへの移動 | ― | 変わる | 変わる | 変わる | B |

- exFAT・FAT32 でも、この測り方(作成 → 名前の変更 → 移動)では inode は保たれた。同じ場所へ置いた別のファイルが同じ番号になるか(コードのコメントにある性質)は、
  この測り方では確かめていない(消してから作り直す手順は exFAT で固まる恐れがあるため行わなかった ―― M/fskit-exfat-probe-can-hang-system)。

### 6-4. ボリュームの性質

| ボリューム | f_fstypename | volumeUUID | volumeSupportsPersistentIDs | local | 大文字小文字の区別 | 証拠 |
|---|---|---|---|---|---|---|
| 起動(APFS 暗号化) | apfs | あり | true | true | false | B |
| APFS のイメージ | apfs | あり | true | true | false | B |
| exFAT のイメージ | exfat | **あり** | **false** | true | false | B |
| FAT32 のイメージ | msdos | **あり** | **false** | true | false | B |

- exFAT・FAT32 にもボリューム UUID がある(前の棚卸しの「記録が無いもの」の 1 つ)。永続 ID は持たない。(B)
- **大文字小文字を区別するボリュームを、テストホストの中から見分けられる**(探査の 4 回目、P13): Case-sensitive APFS のイメージを `/Volumes/qooViewerTest-cs` に付けて測ると、
  `volumeSupportsCaseSensitiveNames` は true、`pathconf(_PC_CASE_SENSITIVE)` は 1(起動ボリュームは 0)。その上では `D.cbz` と `d.cbz` が別の inode の別のファイルとして並び、
  `D.CBZ` は無い(realpath 失敗)。R11 の「ボリュームが区別しないときだけ区別せずに比べる」は、この問い合わせで決められる。(B)SMB の共有の答えは測っていない。
- `st_dev` はマウント順で変わり、ボリュームの同定は volumeUUID(C: M/st-dev-changes-with-mount-order、docs/12「ファイルの同定の測り方」)。
- SMB にボリューム UUID が無い(C: 前の棚卸し §7、docs/06)。この探査では SMB は測っていない(手元に使える共有が無い)。

### 6-5. ブックマークの解決(記録済みの実測)

- 解決の失敗の理由は、オプションを変えて解き直さないと分からない。名前の変更・移動・ゴミ箱への移動は追い(stale)、ゴミ箱を空にすると解けない(C: M/bookmark-resolution-error-codes、docs/10)。
- 既定の解決は繋がっていないボリュームへ繋ぎに行く。`.withoutMounting` なら繋ぎに行かない(C: CLAUDE.md の BookmarkResolution の段落、docs/10)。

### 6-6. 今のアプリの識別子とブックマークの作り方を、リンクに当てた結果

同じ探査の 2 回目(2026-12-09、P12)。今のアプリの `FileNodeIdentifier.current(for:)` をそのまま呼んだ。

| 渡した URL | 結果 | 証拠 |
|---|---|---|
| 実体 | 実体の inode(lstat と同じ)・volumeUUID | B |
| ファイルへのリンク | **リンク自身の inode**(lstat と同じ。`attributesOfItem` は最後のリンクを辿らない) | B |
| フォルダへのリンクの下のファイル | 実体の inode(途中のリンクは辿る) | B |
| リンクのパスでオプション無しで作ったブックマーク | **リンク自身**へ解ける(stale=false) | B |
| リンクのパスで `.withSecurityScope` 付きで作ったブックマーク(アプリが作る形) | **実体**へ解ける(作った直後でも stale=true) | B |
| フォルダへのリンクの URL(`isDirectory: true`)で `.withSecurityScope` 付きのブックマークを作る | **作れなかった**(bookmarkData が失敗)。理由は調べていない | B |

- 今のアプリは、ファイルへのリンクのパスで開いた本について、リンクの inode と、実体を指すブックマークを持つことになる(上の 2 行と、本を開いたときの識別子・ブックマークの作り方 ―― §3 で確かめる)。(B)

### 6-7. 許可したフォルダの中のブックマークの作り直しと、許可の外(Release と同じ権限の探査アプリ)

測り方(B、2026-12-09): docs/12「サンドボックスの許可を測る探査アプリ」の手順で、sandbox + `files.user-selected.read-write`・hardened runtime・Team の開発用の証明書で
署名した使い捨てのアプリ(bundle id は qooViewer と別、窓を出さない)を作った。試験用のフォルダ F(中に `book.cbz`・`sub/deep.cbz`・F の外の `G/outside.cbz` を指すリンク)を
`open -n -g -j -W -a <アプリ> F` で渡し(利用者が開いたのと同じ許可が付く)、1 回目に F のスコープ付きのブックマークをコンテナに置き、2 回目はそれを解いて測った。
場所は scratchpad(`/private/tmp` の下)と、ホームの `Library/Caches` の下の 2 か所で、結果は同じ。後で登録とコンテナを消した。

| 場面 | F の中のファイル(深い所も) | F の外のファイル | F の中のリンク(先は F の外) | 証拠 |
|---|---|---|---|---|
| open で渡された直後: スコープ付きのブックマークを作る | **作れた** | 作れない(NSCocoaErrorDomain 256) | 作れない(256) | B |
| 次の起動、置いたフォルダのブックマークを解いた後・startAccessing の前 | 作れない(256) | 作れない | 作れない | B |
| startAccessing の中 | **作れた** | 作れない | 作れない | B |
| stopAccessing の後 | 作れない | 作れない | 作れない | B |
| lstat・stat・realpath(どの場面でも) | 読める | **読める** | 読め、realpath は F の外の実体を返す | B |

- **R12(c) の「今ある許可の中で記録したパスのブックマークを作り直す」は成り立つ**: フォルダのブックマークを解いて startAccessing している間なら、その下のどの深さのファイルにも
  スコープ付きのブックマークを作れた。許可の外のファイル、許可の中にあっても先が外のリンクには作れない。(B)作れない理由は確かめていない(§6-6 でリンクのブックマークが先を指したことからの見立て ―― D)。
- 試した 2 か所(`/private/tmp`・ホームの `Library/Caches`)では、許可の外でもファイルの属性(lstat・stat)と realpath は読めた。TCC で守られた場所(書類・デスクトップなど)と、
  外付けのボリュームでは測っていない(探査アプリが TCC の問い合わせを出すため)。今のアプリは許可の外の stat が EPERM で断られうる前提で作られている(C 漏れ探しの L65)。
- 測っていない: ファイルを開くパネル・ドロップが渡す URL の綴り(利用者の操作が要る)。今の要件と §9 の設計の論点は、これに頼らない(どの綴りで渡されても 1 つの記録に当てる ―― R9)。

測っていない: 許可の外にあるリンクの先を、許可の中のリンクから `realpath` で解けるか、ファイルを開くパネル・ドロップ・Finder からの「開く」が渡す URL の綴り
(リンクを解くか、`/private` が付くか)。テストホストでは測れない(Xcode が `/` の読み取りの例外を足す)。パネルとドロップは利用者の操作が要る(docs/12)。
設計がこれらに頼るなら、計画の前に Release と同じ権限の探査アプリで測る(INV-5)。今の §4・§5 の事実だけでは、設計がこれらに頼るかは決まらない。

## 7. 規模と速さ

測り方(B): §6 と同じ探査。起動ボリュームのコンテナの一時フォルダに 1 万個のファイルを作り、1 本のスレッド(テストのスレッド)で順に呼んだ。探査は 4 回走らせ、
1 回目と 4 回目の値を並べる(付録 probe-output.txt は 4 回目の出力。1 回目の出力は付録に残していない ―― 1 回目の値は、その回の出力をこの表へ写したもの)。

| 操作 | 件数 | 1 回目の合計 | 4 回目の合計 | 1 件(大きい方) | 証拠 |
|---|---|---|---|---|---|
| lstat | 10,000 | 20.0 ms | 15.0 ms | 0.002 ms | B |
| realpath | 10,000 | 133.6 ms | 91.0 ms | 0.013 ms | B |
| canonicalPathKey | 10,000 | 76.3 ms | 57.6 ms | 0.008 ms | B |
| volumeUUID(ファイルごとに問う) | 10,000 | 53.3 ms | 45.2 ms | 0.005 ms | B |
| bookmarkData(withSecurityScope) | 1,000 | 1,337.9 ms | 1,262.7 ms | 1.338 ms | B |
| ブックマークの解決(withoutMounting) | 1,000 | 701.7 ms | 476.6 ms | 0.702 ms | B |

- ブックマーク 1 件は約 1 KB(1,076 バイト)。(B)
- 1 万件なら、lstat・realpath・canonicalPathKey・volumeUUID はどれも 0.2 秒以内、ブックマークの作成は約 13 秒、解決は約 7 秒(1,000 件の結果から比例で。B から計算)。
  ブックマークの作成と解決は件数ぶんの重さがあり、メインでは走らせられない(CLAUDE.md の FileIO の決まり)。
- 起動ボリュームのキャッシュが温まった状態の値。ネットワークのボリュームは測っていない。

今のアプリが量に合わせて持っている作り(A1、漏れ探しの L39〜L41。付録 behaviour-and-usage にも同じ):
- コレクションの実在確認は、全登録のブックマークの解決と stat を FileIO の上で、起動・アクティブ化・ボリュームの着脱・関わるファイル操作・同期の設定の変更・走査のたびに行う(1 万件ならブックマークの解決だけで約 7 秒 ―― 上の表から)。
- `BookRelocationPlan.make` は 2 万冊 × 2000 件の一括リネームで数十秒かかったので先に外す(`mayAffect`)。`SecretFolderStore.Matcher` は 5 万冊・5 フォルダで 0.4 秒から 0.07 秒。`FileNodeIndex` は inode の索引。`MountTable.current` は 1 回 0.13 ms。
- 本を開くときは、識別子・指紋・ブックマークを FileIO の上で 1 回だけ求める(以前は最大 7 回)。メタデータ生成の在るかの確かめは 1 冊 5 秒の期限。

## 8. 互換性

上の各欄について、同定を 1 つの記録へ寄せたときに壊れる・変わりうる所(どれも、その欄の証拠に基づく。設計を前提にしない)。

| 欄 | 壊れる・変わりうる所 | 証拠 |
|---|---|---|
| 保存済みのデータ | 本の行 4 種とコレクションの登録 1 件ごとに同定の値がある。1 つの記録へ寄せるなら、行の列を外すか使わなくすることになり、`StoreSchemaGuard.generations` の行・外したエンティティの `retiredEntityNames`・古い版で開いたときの列の消失(古いアプリを実データで開かない)に当たる | A1 §3、C CLAUDE.md・M/swiftdata-downgrade-drops-columns |
| 保存済みのデータ | 保存データの JSON(formatVersion 1〜7)は本ごとに bookID と inode・デバイス番号・UUID を持つ。取り込みはそれで既存の行のブックマークを探す。書き出し・取り込みの形を保たないと、古いバックアップが戻らない | A1 漏れ探しの L17・L43、付録 saved-data D |
| 保存済みのデータ | UserDefaults の鍵の形(パス → ブックマークの辞書など)を変えるなら移行が要る。ブックマーク・許可・履歴は保存データの JSON に入らないので、バックアップからは戻らない | A1 漏れ探しの L50、C CLAUDE.md |
| 保存済みのデータ | `autoFolderVolume` と同期はまだリリースしていないので、形を変えても配った版との互換の負担は無い(世代 7 は「リリースするまで書き換えてよい」) | A1・C 漏れ探しの L42 |
| 保存済みのデータ | UUID の無い行・デバイス番号だけの行が残っている(本を開いたときに書き足すのが唯一の道) | A1 §3、漏れ探しの L18 |
| 今の振る舞い・今の使い方 | **鍵(bookID)の綴りを変えると**(例: 実体のパスに揃える)、リンクの綴りで開いた本の行・フォルダの本のページの鍵・パスを鍵にしたキャッシュ(ページ一覧・corpus.json・catalog.json)・スマートライブラリの本の id・シークレットフォルダの文字列の比較が、今の行と合わなくなる。R5 の使い方(リンクの綴りのまま保存データが付いてくる)が崩れうる | A1 §3・§4・§5、漏れ探しの L44〜L48、設計案 §8 で一度取り消した経緯(C `file-identity-library-design-2026-12-08.md` §8・§9) |
| 今の振る舞い | 判定の答えが入口ごとに違う(EPERM を「無い」とするか「分からない」とするか、リンクを解いて比べるか)。1 つの判定へ寄せると、どれかの入口の見える振る舞い(行が消える・淡色・付け替わる)が変わる。R10 でライブラリの答えを 7 通りに統一し、答えをどう扱うか(消す・尋ねる・見せ方)は R4 で機能側に残した。ライブラリの答えが今と変わる所は §9、機能側の扱いは今のまま | A1 §4、付録 Part 3 の D1〜D12 |
| 今の使い方 | リンクで開いた本の記録は、鍵 = リンクのパス、inode = リンク自身、ブックマーク = 実体、と指す先が値ごとに違う。どれか 1 つに揃えると、張り替えたリンクの扱いが変わる | B §6-6、A1 §5 |
| OS の振る舞い | exFAT・FAT32 は永続 ID を持たない(UUID はある)。SMB は UUID を持たない。inode に頼る追従は、これらで今と同じ範囲にとどまる | B §6-4、C 前の棚卸し §7 |
| OS の振る舞い | フォルダへのリンクの URL では、スコープ付きのブックマークを作れなかった | B §6-6 |
| 規模と速さ | ブックマークの作成・解決は 1 件 0.7〜1.3 ms。1 つの記録へ寄せても、確かめる件数が今より増えれば重くなる(今の契機・範囲を保つ ―― M/commonization-rules の「契機・範囲は既存のまま」) | B §7、C M/commonization-rules |
| テスト | 記号リンクを使うテストが、同定・追従の側にほとんど無い(`isSamePlace` のリンクの分岐と、コレクションの実在確認の付け替えを固定するテストが無い)。R5 を保つ確かめは新しく要る | A1 漏れ探しの L49 |

## 9. 統一の決まりで、ライブラリの答えが今と変わる所(要件を前提にした確かめ ―― INV-14)

全行の表(153 行)は付録 [unification-changes.md](file-identity-investigation-2026-12-09/unification-changes.md)。別のエージェントが、付録 behaviour-and-usage の Part 3 の
判定・比べ方の関数を出発点に、`ee5797ab` のコードで 1 つずつ確かめた(A1。不明は不明と書いた)。**この表は要件を直す前の版(R10 に「消すのは無い・ゴミ箱だけ」、R11 は一律に
大文字小文字を区別しない、R13 あり)に対して作った**ので、今の要件で読み替えた結果を下に書く。

| 今の要件 | 付録の行の読み替え | 証拠 |
|---|---|---|
| R4(統一はライブラリの中だけ) | 付録の「R10: 履歴が権限の無い本の行を消さなくなる」「R10: 履歴の裏の確かめが応答しない行を落とさなくなる」「自動リネームの対象の自動 OFF」「NonBookFolderSweeper の自動の削除」「R13 の全行」は機能側の扱いなので、今回は変わらない | A1 付録 §2-2・§2-5・§3 |
| R9 | 変わる: リンクの綴りで足したシークレット・対象フォルダ(`FolderSettingBookmarks.swift:58-63`)、コレクションの本(`CollectionStore.swift:1824`)、履歴のパス(`RecentFilesStore.swift:760-761`)が実体のパスへ付け替わらなくなる。自動登録フォルダは選んだ綴りのまま残る(今は登録時に実体のパスへ直す `CollectionStore.swift:1356-1361`) | A1 付録 §2-1 |
| R10 | ライブラリの答えが細かくなる(権限が無い・応答しない・場所を確定できない を「無い」と分ける)。機能側がそれぞれの答えを今と同じ見せ方に当てれば、見える違いは無い。付録が挙げた「6 通りに当たらない答え 2 つ」(ブックマークのデータが使えない・記録したパスに何かあるのに届かない ―― `BookLocationResolver.swift:106,111`)は 7 通り目「場所を確定できない」に当たる | A1 付録 §2-2・§3 の 3 |
| R11 | 変わる(既定の APFS): アプリの外で大文字小文字だけ変えた改名を、別の場所への移動と数えなくなる。付録の §4 の 1〜4(大文字小文字を区別するボリュームで別のフォルダの記録まで書き換える・消す)は、R11 を「ボリュームが区別しないときだけ」にしたので起きない | A1 付録 §2-3・§4 |
| R12(a) | 変わる: 外で見つけた移動が、今は届いていない機能にも届く(履歴が見つけた本の移動 → 4 ストアと読書位置、本を開いたときの追従 → メタデータの母体・カタログ・表紙の控え、フォルダの設定や許可が見つけたフォルダの移動 → よく使う項目・フォルダの許可・自動リネームの対象と除外など)。ネットワークの共有も応答すれば追う(今もコレクション・履歴・フォルダの許可・本を開いたときの追従は追っている ―― 付録 §3 の 1) | A1 付録 §2-4・§3 |
| R12(a)と自動リネーム | 自動リネームの対象は、今は外で動くと OFF にして利用者の「更新」を待つ。記録(パス)は R12(a) で 1 か所で更新するが、対象を有効に戻すかは自動リネームの機能が今のまま決める(付録 §4 の 7 を避ける) | A1 付録 §4 の 7、`AutoRenameStore.swift:246` |
| R12(a)と重複の落とし | よく使う項目・対象フォルダ・シークレットフォルダは、付け替えた先が既にある項目と重なると片方を外す(`FavoriteLocationStore.swift:140-145` など)。外で見つけた移動を届けると、この落としが尋ねずに起きうる(付録 §4 の 5)。1 つの記録へ寄せれば、同じファイル・フォルダは 1 つの記録なので重なりは記録の側では起きないが、機能側の一覧の扱いは計画で確かめる | A1 付録 §4 の 5 |
| R9 と本を開いたときの追従 | 本を開いたときは開いた綴りで行を引く(`ViewerViewModel.swift:655-660`)。書き換えを止めるだけだと、実体のパスで開いたときに別の行ができ、保存データが見えなくなる(付録 §3 の 4・§4 の 9)。1 つの記録が複数の綴りを持ち、どの綴りで開いても同じ記録に当たる形が要る(設計で扱う) | A1 付録 §3 の 4・§4 の 9 |
| R12(b)(c) | 新しい: ブックマークの作り直しと、まとめての確かめ直し。今のアプリには無い(ブックマークは無いときだけ入れる ―― `BookMetadataStore.swift:333-334` ほか)。許可したフォルダの中のファイルには、そのフォルダのブックマークを解いて startAccessing している間ならスコープ付きのブックマークを作り直せる(B §6-7)。許可の外と、先が外のリンクには作れない | A1、B §6-7 |

## 漏れ探しとの差

漏れ探しは要件を変えるたびにやり直した(1 回目 51 項目・2 回目 78 項目・**今の要件での 3 回目 71 項目**)。下は 3 回目(関門が受け取ったもの)の扱い。
1・2 回目の項目は 3 回目に含まれるか、§3〜§9 に取り込み済み。漏れ探しの点検者は作業ツリー(ブランチ `file-identity-library`、L0 の `c099d19e` を含む)を読んでいた。
L0 が変えたアプリのファイルは 5 つ(`FileIdentityKitImport.swift`・`BookLocationResolver.swift`・`BookmarkResolution.swift`・`FileBrowserLinkResolver.swift`・`MountTable.swift`
―― `git diff --stat ee5797ab c099d19e`)で、それ以外のファイルの行番号は `ee5797ab` と同じ。

| 項目 | 扱い |
|---|---|
| L1 | 取り込まない(基準の外): L0 のパッケージ `FileIdentityKit` は調べる対象の外(冒頭)。ただし下の注 1 に、作り直しで同じ形を繰り返さないための事実として書く |
| L2 | 注 1 へ(L0 の答えは 6 通りで、応答しない・権限が無い・場所を確定できないを 1 つにまとめる ―― R10 と違う) |
| L3 | 注 1 へ(L0 の比べ方は末尾の `/` だけ ―― R11 と違う) |
| L4 | 注 1 へ(L0 の記録の鍵は実体のパス ―― R9 と逆) |
| L5 | 取り込んだ(§4 の重複 D1・D2。判定の順がブックマーク先とパス先で割れている。FileJudge は L0) |
| L6 | 取り込んだ(§4、§9 の R10) |
| L7 | 取り込んだ(§1 の比べ方、付録 Part 3) |
| L8 | 取り込んだ(§1 の記録・判定・比べ方。取り消しの写しが autoFolderVolume を持つことは §5 の取り消し) |
| L9 | 取り込んだ(§1 の追従) |
| L10 | 取り込んだ(§1 の記録、付録 saved-data B) |
| L11 | 置き換えた: §2 の A2(作業ツリーで改名してビルドが通るまで直した数) |
| L12 | 置き換えた: §2 の A2 |
| L13 | 取り込んだ(注 2: スコープ付きのブックマークを作る所の一覧。自動リネームだけスコープ無し) |
| L14 | 取り込んだ(§2 の A2 の BookExistenceProbe の使う所、付録 uses-a2) |
| L15 | 取り込んだ(§4 の 1 つ目) |
| L16 | 取り込んだ(注 3: シークレットフォルダの場所の判定は約 30 か所から呼ばれる。R9 の「フォルダの下にあるか」に当たる) |
| L17 | 取り込んだ(§3) |
| L18 | 取り込んだ(§3) |
| L19 | 取り込んだ(§3、付録 saved-data B。旧形式の `recentBookBookmarks` を今も書き続けていることは注 2) |
| L20 | 取り込んだ(§3) |
| L21 | 取り込んだ(§3) |
| L22 | 取り込んだ(§3、§8) |
| L23 | 取り込まない(基準の外): L0 のストアは作られていない |
| L24 | 取り込んだ(§4 のリンクの割れ、§9 の R9) |
| L25 | 取り込んだ(§4) |
| L26 | 取り込んだ(注 4: リンクから開き直すと、開いたときの追従が行をリンクの綴りへ戻す ―― 付け替えと戻しの繰り返しの元。1 つの記録が複数の綴りを持つ形が要る理由 ―― §9) |
| L27 | 取り込んだ(§4、§9。履歴の行のパスの書き換えはライブラリの記録の更新、行を落とすかは機能側 ―― R4) |
| L28 | 取り込んだ(§4、§9 の R10) |
| L29 | 取り込んだ(§9 の R12(a)。今も期限なしで追う経路と、追わない経路がある) |
| L30 | 取り込んだ(§9 の R12(b)(c)) |
| L31 | 取り込んだ(注 5: BookExistenceProbe の答えに「本でないフォルダ」の判断が混ざる。本の判断は機能側に残す ―― R4) |
| L32 | 取り込んだ(§5 のゴミ箱の行) |
| L33 | 取り込んだ(注 6: 開いている本を見送る・1 回の起動で 1 度・同じ時点の写しとして当てる。どれも追従の決まりで、記録の更新に吸収するときに保つ) |
| L34 | 取り込んだ(§9 の R12(a)) |
| L35 | 取り込んだ(注 7: 「繋がっていない」の判定が UUID だけ(ローカル)と `MountTable.volumeIdentifier`(ネットワークも)で割れている。R10 で 1 つにする) |
| L36 | 取り込んだ(§5 のシークレットフォルダ、§9 の R9) |
| L37 | 取り込んだ(§9 の R11。`FileSystemChange` の前方一致も R11 の比べ方に寄せる) |
| L38 | 取り込んだ(§9 の R9 の同期) |
| L39 | 取り込んだ(§5 のリンク) |
| L40 | 取り込んだ(§5 の機能の OFF) |
| L41 | 取り込んだ(§5 のシークレットウインドウ) |
| L42 | 取り込んだ(§5 の取り消し) |
| L43 | 取り込んだ(§4・§5 の複数のウインドウ) |
| L44 | 取り込んだ(注 6 の追従の決まりに含める: StackNest の参照ファイルは追従・掃除・登録から外す) |
| L45 | 取り込んだ(§6-5) |
| L46 | 取り込んだ(§6-5) |
| L47 | 取り込んだ(§6-5) |
| L48 | 取り込んだ(§6-4) |
| L49 | 取り込んだ(注 8、C) |
| L50 | 取り込んだ(§6-1、注 8) |
| L51 | 取り込んだ(注 8、C) |
| L52 | 測った: §6-6(B。スコープ付きは実体へ解ける) |
| L53 | 取り込んだ(注 8、C) |
| L54 | 取り込んだ(注 8、C) |
| L55 | 測った: §6-7(B。試した 2 か所では許可の外でも stat が読めた。TCC で守られた場所と外付けは測っていない。今のアプリは EPERM を前提に作られている ―― C) |
| L56 | 取り込んだ(注 8、C) |
| L57 | 測った: §6-4(B。大文字小文字を区別するボリュームを `volumeSupportsCaseSensitiveNames` と `pathconf` で見分けられる) |
| L58 | 測った: §6-7(B。許可したフォルダの中でブックマークを作り直せる) |
| L59 | 取り込んだ(注 8、C) |
| L60 | 取り込んだ(§7) |
| L61 | 取り込んだ(§7) |
| L62 | 取り込んだ(§7) |
| L63 | 注 1 へ(L0 は全件を 1 つの期限で判定し、期限が来ると未判定を全部「確かめられない」にする) |
| L64 | 注 1 へ(L0 は @MainActor で、登録のたびにメインで保存する ―― CLAUDE.md の決まりに反する) |
| L65 | 取り込んだ(§7) |
| L66 | 取り込んだ(§7。材料をメインで作っていることは注 9) |
| L67 | 取り込んだ(§8 の鍵の綴りの行) |
| L68 | 取り込んだ(§8) |
| L69 | 取り込んだ(§8) |
| L70 | 取り込んだ(§8、§9。機能側の扱いは R4 で今のまま) |
| L71 | 取り込んだ(注 10: 「すべてのデータを削除」はフォルダの許可だけを書き戻す。1 つの記録をどこに置くかを決めるときに、この扱いと揃える) |

注(上で取り込んだ事実のうち、本文の欄に書いていなかったもの。証拠は漏れ探しの項目のとおりで、どれも A1 か C):
1. L0 の `FileIdentityKit` は、答えが 6 通り(応答しない・権限が無い・場所を確定できないを 1 つにまとめる)、記録の鍵は実体のパス、比べ方は末尾の `/` だけ、全件を 1 つの期限で判定、
   `@MainActor` で登録のたびにメインで保存する。R9〜R11 と CLAUDE.md の決まりに合わないので、作り直しでこの形を引き継がない(`file-identity-audit-2026-12-09.md` の点検とも一致)。
2. スコープ付きのブックマークを作る所は 12(`RecentFilesStore`・`BookMetadataStore`・`FolderAccessStore`・`CollectionStore`・`LayoutStore`・`FolderSettingBookmarks`・`LastActiveBookStore`・
   `DebugControlPort`・`LastUsedFolderMemory`・`BookSourceFacts`・`BookRelocation`・`FileOperationService`)、スコープ無しは自動リネームの 1 つ。履歴は旧形式の `recentBookBookmarks` も書き続けている。
3. シークレットフォルダの場所の判定(`isSecretAppWide` など)は約 30 か所から呼ばれる。判定(フォルダの下にあるか)は R9 でライブラリに入り、記録しないかどうかは機能側。
4. 本をリンクから開き直すと、開いたときの追従が inode の一致で行をリンクの綴りへ戻す(A1 漏れ探しの L26)。`isSamePlace` のコメント(`BookSavedDataEraser.swift:186-189`)は、**起動時の掃き出し**が実体のパスへ付け替え、リンクから開くと戻す、を繰り返していたと書く(C)。**コレクションの実在確認でも同じ繰り返しが起きるかは確かめていない**(付録 behaviour-and-usage は「不明: 実測は無い」とする)。どちらにしても、1 つの記録が複数の綴りを持つ形が要る理由になる(§9)。
5. `BookExistenceProbe` の答えには、在るかのほかに「本でないフォルダ」(本の判断)が混ざっている。ライブラリは在るかだけを答え、本の判断は機能側に残す(R1・R4)。
6. 追従の決まり(ビューアで開いている本とその上・中のフォルダは見送る、同じ古いパスは 1 回の起動で 1 度だけ試す、外で見つけた移動は同じ時点の写しとして当ててつなげない、StackNest の参照ファイルは外す)は、
   記録の更新(R12)に吸収するときに保つ。
7. 「ボリュームが繋がっていない」の判定が、記録した UUID をローカルのボリュームとだけ照合するもの(`BookLocationResolver`・`NonBookFolderSweeper`)と、`MountTable.volumeIdentifier`(UUID の無い
   ボリュームはマウント元のハッシュ)まで見るもの(同期・自動リネーム)で割れている。R10 で 1 つにする。
8. 記録済みの実測(C): 落ちた SMB/WebDAV で `getattrlist` は戻らず `getmntinfo_r_np(MNT_NOWAIT)` は触らない。FSEvents は `/System/Volumes/Data` 付きや `/private/var` の綴りで知らせる。
   macOS 27 の列挙は起点の途中のリンクを解く。フォルダを動かした後に元の場所へ同じ名前のフォルダを作ると、そのフォルダのブックマークは元の場所へ解ける。付けたばかりのボリュームでは
   ゴミ箱の関係の問い合わせが失敗する(だから綴りで判定する)。向きを渡さない `URL(fileURLWithPath:)` はパスを lstat する。Swift の `String` の `==` と `hasPrefix` は正準等価で比べる(NFC と NFD を同じと見る)。
9. 起動時の `ExternalMoveSweeper` は、本ごとの材料(4 つのストアの引きと `isPathCovered`)をメインで作る(CLAUDE.md の決まり 18 に照らして、記録の更新に吸収するときにメインの外へ出す)。
10. 「すべてのデータを削除」は UserDefaults のドメインを消した後、`qooViewer.grantedFolderBookmarks` だけを書き戻す。1 つの記録の置き場所を決めるときに、この扱いと揃える。

## 試作で分かったこと(2026-12-13、INV-18)

試作は作業ツリー `.claude/worktrees/identity-proto`(ブランチ `proto/identity-2026-12-13`、コミットしない)。`FolderSettingBookmarks` を同定の記録
(`FileIdentityLibrary`: 1 つのファイル・フォルダに 1 つの記録。綴りの集合・ボリューム・大小文字の区別・ブックマーク)へ置き換え、同期フォルダの
`AutoFolder.canonical`・`autoFolderVolume`・`syncFolderStatus` を吸収し、コレクションの実在確認の「動いた」を `isSamePlace` に揃えた(R9)。
全体のテスト 2360 件が通った(既存のテストの書き換えは、同期フォルダをリンクの綴りのまま持つ(R9)ことと、消した型・列の参照だけ)。

- 前提は崩れなかった: リンクの綴りと実体のパスを 1 つの記録に持ち、どちらで引いても同じ記録に当たる形は、今の入口(設定の欄・作成・本を追加・
  保存データの読み込み)を `register` へ置き換えるだけで通った。
- R6 の 4 つのうち `relocateFoundLocations` は残る: 同期フォルダではなく本の場所(`locationByItemID`)の付け替えなので、本の記録を移す段(L2)で消える。
- 起動時の移行で記録を書くと、テストホストの起動でも Debug の保存データへ書く(1 回目の実行で起きた。書いた鍵は消して戻した)。移行では書かず、
  記録が変わったときに初めて書くようにした。
- 「応答しない」の答えは作っていない(期限付きの確かめを段の中で入れる)。

## 試作の後の壊し方の点検で分かったこと(2026-12-13)

計画 `file-identity-stage1-plan-2026-12-13.md` の壊し方の点検(別のエージェント、A1 で読んで確かめたもの)。**調べ漏らしたこと**: 綴りを書き換えない(R9)・大文字小文字を
畳む(R11)と決めたとき、その綴りを**文字列で**比べている今の仕組み ―― `SecretFolderStore.Matcher`(`SecretFolderStore.swift:64-99`)・`FolderAccessStore.isPathCovered`
(許可は解いた先で持つ `:240-241`、綴りで比べる `:336-341`)・`MountTable.volumeIdentifier`(リンクを解かない `MountTable.swift:131-139`)・`BookLocationResolver`
(`/Volumes` の外は付いていると見なす `:172-186`)・自動登録の走査役(`CollectionAutoFolderScanner.swift:177,427`)―― を「使う所」として調べなかった。v1.90 では、
フォルダの設定の控えの追従がリンクの綴りを実体へ書き換え(`FolderSettingBookmarks.swift:60`)、大文字小文字を区別して比べることで、これらの綴りが揃っていた。
したがって、R9・R11 の振る舞いは、これらの比べ方を同じ記録・同じ比べ方へ寄せるのと同時でなければ入れられない。

## 台帳による再点検(2026-12-13)

資源アクセス台帳(docs/16、コミット 9919334c、材料は CI の実行 49061891504)から、同定・追従の素材(ブックマーク・inode・ボリュームの同定・リンクの解決と綴りの正規化・ゴミ箱・許可のスコープ)を
直に使う所と、パスの「同じ場所か・下にあるか」を自前で判定する関数を引き、この調べた結果・設計(file-identity-library-design-2026-12-08.md §4・§10)・段 I1 の計画に名前があるかを突き合わせた。
これまでの洗い出し(§2 の A2)は**先に知っていた記号**の使う所を数えたもので、知らなかった実装は拾えていなかった。

数(B 台帳の occ.tsv・path-decls.tsv を引いた。アプリと XPC のコードだけ):
- 素材を直に使う(持ち主の型 × ファイル)は 84 組、機能の区分で 20(F-browser 18・B-identity 14・B-fileops 11・F-collections 7 ほか)。素材ごとに、ブックマーク 16 組・ボリュームの同定 6 組・inode 5 組・リンクと綴り 44 組・ゴミ箱 3 組・許可のスコープ 34 組(B)
- パスの同じ場所・下にあるかを自前で判定する関数(名前に comparable・isSamePlace・canonical・spelling・matchKey・identityPath・covers・isAncestor・containsFolder などを持つもの)は約 30、型は約 22(B)

段への割り当て(設計 §10 の L1〜L7 と I1・I2 の計画に名前があるか。名前が無いものは「無し」):

| 所 | 何をしているか(台帳の参照から) | 段 |
|---|---|---|
| `FolderSettingBookmarks`・`CollectionStore` の同期(`AutoFolder.canonical`・`autoFolderVolume`・`syncFolderStatus`) | 控えのブックマーク・リンクの解決・ボリュームの記録 | I1(B 計画の段の中身) |
| `SecretFolderStore.Matcher`/`comparable`・`FolderAccessStore.isAncestor`/`isPathCovered`・`MountTable.path`/`volumeIdentifier`・`BookLocationResolver`・自動登録の走査 | 綴りを文字列で比べる | I2(B 計画の要件の表の R9) |
| `BookExistenceProbe.isSamePlace`/`comparablePath` | 起動時の掃き出しの同じ場所の判定 | I2・L4(B 計画の「別の課題」) |
| 本の行 4 種の bookID・ブックマーク・inode・ボリューム、`BookSourceFacts`・`BookRowAnchors`・`BookRelocationPlan`・`StoredBookLocator`・`LayoutStore`・`BookMetadataStore` | 本の記録と判定 | L4・L6(B 設計 §4・§10) |
| `AutoRename.canonicalPath`・`AutoRenameService` のブックマーク、`AutoRenameTarget.volumeUUID` | 自動リネームの対象の記録と正規化 | L3(B 設計 §4)。ただし `AutoRenameTarget.covers`・`AutoRenameService.isUnderFavorite`(下にあるかの判定)は名前が無い |
| `RecentFilesStore`・`LastActiveBookStore`・`LastUsedFolderMemory`(`comparable`)・`FolderAccessStore` のブックマーク | 履歴・最後の本・最後のフォルダ・許可の記録 | L5(B 設計 §4) |
| `SmartLibraryStore.containsFolder`・`SmartLibraryScanner.pathRespeller`(`realpath`) | 対象フォルダの下にあるか・綴りの揃え | 無し(L3 は記録だけ)(B) |
| `KnownBooks.matchKey`(NFC)・`SiblingFinder.identityPath`・`SidePanelBrowserState.isSamePlace`・`DirectoryProbe.comparablePath`・`StorageUsageScanner.comparablePath` | 本・フォルダの同じ場所の判定 | 無し(B) |
| `SecretFolderSettingsView.addFolders`・`SidePanelView.secretFolderItem`・`FileBrowserActions.toggleSecretFolder`(`standardizedFileURL`) | シークレットフォルダの綴りを画面の側で揃える | 無し。I2 で Matcher と一緒に変えないと A6 と同じずれが起きる(B) |
| `FileBrowserListing.onDiskSpelling`・`FileBrowserState.watchedFolderSpellings`/`isCut`・`FileBrowserTreeWatchPlan.RootSpellings`・`FileBrowserTreeView.Coordinator.rootSpellings`・`FileCutClipboard.spellings`・`FileDropPlan.path(of:)`・`FavoriteLocationStore.path(for:)` | ファイルブラウザが綴り・リンク・ボリュームを自前で扱う | 無し(B) |
| `FileOperationService.comparisonKey`/`comparisonForms`/`isOnSameVolume`/`containsMountPoint`/`refersToSameEntry`(`st_ino`)・`FileOperationPreflight.checkNotInsideSource`・`MoveVerification`・`ProgressTracker.willBeCloned`(ボリュームの UUID)・`FileIdentity`/`Stamp` | ファイル操作の同じ項目・同じボリュームの判定 | 無し。設計 §4 は `FileIdentity` を「記録ではないので今のまま」とした(B) |
| `DirectoryBrowser.isVolumeRoot`・`VolumeUnmounting`・`FileBrowserActions.canEject`/`ejectVolume` | マウントポイントか・同じボリュームか | 無し(B) |
| `FileBrowserThumbnailKey`(ボリューム+inode)・`StagedFileRegistry.key`(`st_ino`) | キャッシュの鍵に同定の値を使う | 無し(B) |
| 許可のスコープを開く所 約 25 型(書き出しの窓・ホームの持ち出し・インスペクタのタグ・しおりの詳細・表紙の差し替えなど) | ブックマークで解いた URL の許可を開閉する | 無し(L5 は `FolderAccessStore` だけ)(B) |

分かったこと:
- 段 I1 の範囲そのもの(控えと同期フォルダ)は台帳と食い違わない。I1 が吸収する 2 つの外に、同じ素材を使う所は無かった(B)
- I2 の「綴りを文字列で比べる側」は 5 つと書いたが、同じ種類の判定は台帳で約 30 ある。R9・R11 で比べ方を統一するなら、残った判定と統一した判定がずれる(壊し方の点検の A1〜A6 と同じ形)ので、I2 の範囲は台帳から引き直す必要がある(B)
- 設計 §4 の「パスの変換 約 35 種 → `comparisonKey`・`isAtOrUnder`」は数だけで、どれをどの段で吸収するかが無い。上の表の「無し」の行がそれに当たる(B)
- 範囲は、ファイル・フォルダの同定・追従の処理をもれなく共通部品にし、抽象化した共通の窓口から使える形にすること(依頼者 2026-12-13「書き換えて良い。求めているのは、ファイル・フォルダの同定・追従の処理がもれなく共通部品化され、抽象化された共通の窓口から利用可能になること。」 ―― C)。ファイル操作・ファイルブラウザの中の判定(同じ項目か・同じボリュームか・綴りの揃え・リンクの解決)も、機能の振る舞いを変えずに窓口を呼ぶ形へ書き換える(C 同日)。先の「作業範囲を逸脱している」は、機能そのものへ手を広げる問いと読める書き方をしたことへの答えだった(C 同日)。アプリ全体の構造の適正化は別に指示される(C 同日)
- 窓口は 1 つでなくてよい。呼び出し元に合わせて個別の口を設けるのは禁止。1 つにまとめるとかえって可読性・保守性が下がる所は分けてよい(依頼者 2026-12-13「窓口が１つである必要性はない。１つにすることが不合理なケースがあるかもしれない。ただ、呼び出しもとにあわせて個別の口を設けることは禁止。１つの窓口に統合することが逆にコードの可読性および保守性にマイナスの影響となる場合は分けても良い。」 ―― C)
- 範囲の中で計画に名前が無いのは、機能が持つ記録(フォルダの設定・本の保存データ)を書く・引くときの比べ方: シークレットフォルダの綴りを画面の側で揃える 3 か所(`SecretFolderSettingsView.addFolders`・`SidePanelView.secretFolderItem`・`FileBrowserActions.toggleSecretFolder`)、`SmartLibraryStore.containsFolder`・`SmartLibraryScanner.pathRespeller`、`FavoriteLocationStore.path(for:)`、`AutoRenameTarget.covers`・`AutoRenameService.isUnderFavorite`、`KnownBooks.matchKey`。どれも記録を載せる段(I2・L3・L4)で一緒に扱う(B 上の表)
