# 照合役の指摘の振り分け(fs-commonization-plan-2026-12-17)

## 1 回目(2026-12-17)

| 指摘 | 仕様か・ユーザーデータか・現実的か・既存か | 採否 | 直し |
|---|---|---|---|
| A1 `BlockingReason`・`ReadPurpose.pageTurning` が呼び出し元の名前 | 窓口の形(Q39) | 採る | 例外の包みは今の `DocumentFolder.onMainThread` を吸収した `onCurrentThread`(理由の列挙を持たない)。読む口は意味の引数 `fetchesRestInBackground` |
| A2 `Lane`・`TemporaryKind` が今の実装の分かれ方 | 窓口の形(Q39) | 採る | `Reach`(何に触るか: `.anyVolume`・`.appContainerOnly`)、`TemporaryKind` は寿命の意味(`.untilNextLaunch`・`.untilReleased`・`.besideDestination`) |
| A3 表 4 に「今のまま」を候補にした | 表の書き方(Q39 の満たす所) | 採る | 別の設計の候補に替えた(区別しない resolve・タグも拡張属性で・知らせを持たない・見張りを持たない・口ごとに async) |
| B 実行の場の差の数が表 2 の 2 と合わない | 表の書き方 | 採る | 両候補とも 1(メインから外すのはどちらの形でも起きる) |
| C1 `ItemProblem` の `missing`・`volumeNotConnected` が同定の判定 | 境界(CLAUDE.md の同定の決まり) | 採る | 操作の失敗の事実だけ(`notFound` など)にし、判定は `ItemStatus` のまま |
| C2 同定の材料を汎用の口で見せる | 境界(CLAUDE.md の同定の決まり) | 採る | 窓口の口を読む関数も `identity-dispositions.tsv` の処置の対象にする(表 1 の 8)。窓口は同定の部品の土台なので材料は読む |
| D1 画面の文言がネットワークボリュームを名指す | 既存の振る舞い(見える文言) | 採る | 利用者に見せる区分 `VolumeLocation` を `VolumeInfo` に置き、表 7 に Q40 の例外として理由を残した。振る舞いの分岐は `VolumeTraits` |
| D2 smbfs のホストの行き先が無い | 窓口の形(Q40) | 採る | `VolumeInfo.server` |
| E 例外の一覧が今の規則と合わない | 既存の規則 | 採る | 表 1 の 6 を規則の 5 つの例外に合わせ、`DocumentFolder.onMainThread` を吸収する部品に足した |
| F1 テストが範囲外なのに表 6 で移す | 計画の作り方(CLAUDE.md) | 採る | 吸収する型に一時的に deprecated を付けて組み、テストの 44 ファイル 202 か所を触る所の一覧へ入れた。表 1 の 11 を直した |
| F2 表 5 に新しい型が無い・`handOff` が表 3 に無い | 計画の作り方 | 採る | 足した |
| F3 表 2 の 2 が未確定 | 計画の作り方(依頼者が合意する中身) | 採る | 4 関数を洗い出して読み、main・後・出る場所・仕様の行を書いた |

## 依頼者の求めによる自分の点検(2026-12-17、過剰と漏れ)

| 見つけたこと | 種類 | 直し |
|---|---|---|
| マウントの表・スコープの開閉まで取っ手を要るとしていた(止まらない口。今メインで 388 呼び出し・37 関数) | 過剰 | 取っ手を要らない `FileSystem` の static にした(表 1 の 6、表 3) |
| サムネイルの同時数の上限を `VolumeTraits` に入れていた(機能の加減の数) | 過剰 | 性質から外し、機能が持つ。性質は `mayStall` など 4 つ |
| `TrashAvailability.pseudoTrash` を吸収に入れていた(テストの口) | 過剰 | 外した |
| `FileCopyEngine` の一時名・写す間の確かめ・置き方まで吸収に入れていた(ファイル操作の手順) | 過剰と見た | 依頼者の決定(2026-12-17)で元の案に戻し、全体を吸収する |
| 向き無しの `URL(fileURLWithPath:)`(項目ごとに lstat)22 関数・`resolvingSymlinksInPath`・`url(for:appropriateFor:create:)` | 漏れ | 表 4 に組を足し、`fileURL` を足した |
| 枠組みに書かせる所(ZIPFoundation `.create` 3・CGPDFContext 1) | 漏れ | `frameworkURL(writing:)` |
| ファイルに触る NSWorkspace の 3 つ(`icon(forFile:)` は応答しない共有で 30 秒止まる) | 漏れ | 範囲に入れ、`frameworkURL` を通す。検査でも落とす |
| Debug の制御口の `makeFileSystemObjectSource` | 漏れ | 見張りの組に入れた |
| `DatalessFiles.withoutDownloading` の行き先が無かった | 漏れ | `withoutDownloading` を足した |
| ローカルだけメインで確かめる今の 3 か所(名前の変更の開始・パスのバー・設定の読み込み)を表 2 の変化にしていた / 例外に入っていなかった | 漏れ(既存の形) | `onCurrentThreadUnlessStalling` で今の形のまま吸収。表 2 の 2 は 2 関数に減った |
| 表 2 の 2 の洗い出しは台帳の行の上だけで、ほかの関数から呼ぶ同期の補助を拾えない | 漏れ(洗い出しの限界) | 表 1 の 9 の②に「①のコンパイラの一覧と照らし、無いものは止めて伺う」を書いた |
| `standardizedFileURL` は同定(揃える)の処置の対象 | 境界の確認 | 窓口に入れない(表 7) |

## 依頼者の指摘(2026-12-17)「リネームやフォルダの作成なども ―― ファイルシステムに関する操作全般を」

| 指摘 | 計画の前の形 | 直した形 |
|---|---|---|
| 名前の変更・フォルダの作成が入っていない | 表 1 の 4 で `FileOperationService` の手順を窓口の外に残していた(窓口には一歩の move・createFolder だけ) | `FileOperationService`・`FileOperationPreflight`・`MoveVerification`・`ProgressTracker`・`ReplaceBackupJournal`・`ReplaceBackupRecovery`・`FinderAliasName` を窓口の `FileItems` へ吸収。機能側に残すのは尋ねる・取り消しの登録・表示と音・名前の決め方・書庫の形式だけ(表 1 の 4) |
| 同じ操作の別実装 | 表 4 に無かった | 表 4 に「名前の変更と 1 つの移動」(4 通り)・「フォルダの作成」・「書き上げたファイルを置く」(`ShelfCoverArchive.write` を含む)・「消す」・「ロック」の組を足した |
| 触る所の一覧 | 吸収する型の呼び出し元を含めていなかった | 型を一時的に非推奨にしてビルドし、アプリ 16 ファイル・テストの呼び出し 415 か所(56 ファイル)を touch.tsv に足した(1,769 行) |

### 照合のレビュー(改訂後)の振り分け

| # | 指摘 | 採否 | 処置 |
|---|---|---|---|
| 1 | 書庫の作成・取り出しの口が無い | 採る(吸収の範囲の書き漏れ) | 表 3 に compress・extract(`FileOperationService+Archives` をそのまま移す。形式の読み書きは機能側) |
| 2 | 始める前の問い合わせ(static)の口が無い | 採る | 表 3 に「始める前の問い合わせ」。名前と答えは今のまま |
| 3 | isProtectedLocation の行が食い違う | 採る | 判定は窓口、隠すかは機能 |
| 4 | 起動時の戻しの口が無い | 採る | recoverAtLaunch を表 3・5・6 に |
| 5 | タグ・拡張属性・日時は FileItems を通らない | 採る(事実の誤り) | FileItems を操作の種類(作る・移す・写す・名前・消す・ゴミ箱・エイリアス・置く)で定義し直し、その場で属性を変える操作は FileAccess。表 7 の事実を直した |
| 6 | createFolder の引数 | 採る | failsIfExists を足した(既定は今と同じ) |
| 7 | 表 4 の二重の数え | 採る | 上の組を「写す・ゴミ箱」だけに |
| 8 | 消すの差 0 が違う | 採る(振る舞いを足していた) | 吸収は FileItems の中だけ(今と同じ)を選んだ |
| 9 | move がいつもロックを外す | 採る(振る舞いを足していた) | liftingLock 引数(既定 false)。外すのは写しを置く一歩と、利用者が答えた操作だけ |
| 付記 | FileSystemChange の扱いが無い | 採る | 表 1 の 4 に残す理由(ファイルシステムへ触らない知らせの中継・同定の追従)を書いた |

### 計画の作り方の自己点検(2026-12-17、依頼者「計画書の作り方はきちんとメモリおよびCLAUDE.mdをみて引き継いだ？」)

| 決まり(出典) | 守れたか | 処置 |
|---|---|---|
| 手順 1〜5(make-plan.py 冒頭): 台帳 → 雛形 → 埋める → --check → 照合役 → 振り分け → 表 1・2 を 1 問で伺う | 守れた | 無し |
| 書き方: 表 3 の「口」はコードの名前(make-plan.py 冒頭) | 守れていない(「始める前の問い合わせ」「compress・extract」) | removalRefusal・compress・extract の行に直した |
| 書き方: 表 6 の「テスト」はテスト関数名で始める。自動のテストが無い行は理由を書き表 7 へ | 守れていない(表 2 の 1・2、FileItems、compress・extract、問い合わせ、recoverAtLaunch) | 関数名で始めた。表 2 の 1・2 は「(自動のテストなし: …)」にして表 7 に行を足した |
| 出す前の問い 2・3(before-proposing): 過去の誤りは元の資料(db-instructions-audit-2026-12-15.md、incidents/)から 1 件ずつ当てる | 守れていない(メモの索引から書いた表だった) | 元の資料で当て直した(下の表) |
| 照合役の前に自分で規約に照らす(db-instructions-audit X9) | 守れていない(改訂の後、--check だけで照合役へ出した) | 上の 2 行を自分で直した |

| 過去の誤り(元の資料) | この計画で |
|---|---|
| X1 互換を最大にする案を調べずに差を残す | 表 4 の選んだ形は差 0 だが、多くは読んで見積もった数。info・list の差は表 6 のテスト(今の読み方と答えを突き合わせる)で実装の中で確かめ、違えば表 1 の 7 のとおり止めて伺う |
| X2・I11 合意なしに扱いを変える | 表 1 の 7。照合役の指摘 8・9(消すときの吸収、ロックを外す)は差を足していたので今の振る舞いに戻した |
| X3 まれな場面のためのコード | 足した引数(failsIfExists・liftingLock)は今あるコードの振る舞いを 1 つの口へ写すだけ。新しい状態・分岐は無い |
| X5・X6 メインの I/O を残す・後回し | 表 1 の 6、表 2 の 2 をコミット ① に入れた |
| X8 機能が個別にパスを持つ | 同定の窓口は変えない(表 1 の 4)。この計画の範囲外 |
| X9・X10 自分で照らす前にレビューへ出す、振り分けを書かない | 上の表のとおり 1 回破った。振り分けはすべて review.md にある |
| X11 指示済みの作業を「進めてよいか」と聞く | 表 1・2 の合意(手順 5)のほかは聞かない |
| X12 段を刻みすぎる | 段なし、コミット 3 つ |
| P6 台帳から引かない | 触る所の一覧は台帳とコンパイラの一覧から |
| VER-4 別の DerivedData・作業ツリーでテストホストを起動 | 型を非推奨にして組んだのは build-for-testing だけで、テストホストは起動していない。テストは本体のリポジトリの通常の署名で流す |
| AUD-38・AUD-42 実測の前に目的・ダイアログ・押し方を書かない | 表 2 の 2 の実機の目視と前後の計測の前に、案内だけの返答で止める |
| AUD-60・AUD-47 論点をまとめて聞く・具体例が無い | 伺うのは表 1・2 の 1 問だけ |
| INV-29 見当が外れた後に検索せず測り直す | 前後の計測(表 1 の 10)は回ごとに見当を計画の「## 引き継ぎ」ではなく計測の記録へ先に書く |

### 計画の中身を CLAUDE.md・メモに当てた点検(2026-12-17、依頼者「メモリとCLAUDE.mdに記載されている内容に違反しないことは確認した？」)

| # | 決まり(出典) | 計画の当たる所 | 判定 | 処置 |
|---|---|---|---|---|
| M1 | 操作ごとに入口は 1 本・迂回を招く複数の入口を作らない(CLAUDE.md「Never build something whose review cannot converge」、メモ commonization-rules の 3) | 利用者の項目を変える入口が `FileItems` と `FileAccess` の作る・移す・写す・消すの 2 つ、ゴミ箱は moveToTrash・`FileSystem.trash`・`trashNow` の 3 つ。分け方を守らせるのは実装の後の手の読み直しだけだった | 違反(自分で作った形) | `FileAccess` の変える口を呼べる所を `Services/FileSystem/` と `Documents.swift` の 2 か所に決め、台帳の検査で落とす(表 1 の 8)。trash・trashNow は窓口の外へ見せない。機能が一時ファイルを消す所(書き出し・読み込み層・書庫・一時の写し)は `TemporaryFile.discard()` と `sweepStaleTemporaryFiles` で窓口へ |
| M2 | 表 7 の事実「利用者の項目を変える所はすべて FileOperationService を通る」 | 書き出し 3 形式と表紙の書き出しは、出力先のフォルダの一時ファイルを機能が直に作って消している | 事実の誤り | 表 7 の行を直した |
| M3 | 共通化に「メインの fileExists の直し」のような規約の直しを入れない(メモ commonization-rules の 5)⇔ メインで同期にブロックする I/O をしない(CLAUDE.md・メモ main-thread-cost-check-per-function「古いコードを根拠にしない」) | 表 2 の 2(FolderAccessStore.add・ContentFingerprint の取り直しをメインの外へ) | 決まり同士が食い違う。合意の時に食い違いを示していなかった | 依頼者に伺う(1 問) |
| M4 | レビューが収束しない大きさにしない・小さな段(CLAUDE.md、メモ commonization-rules の 7)⇔ 段をこれ以上分けない(メモ no-more-stage-splitting、依頼者「ステージを切り刻みすぎない」) | 1 計画・コミット 3 つで、アプリ約 135 ファイル・テスト 56 ファイル(PR #5 の 39 コミット・+5,000 行と同じかそれ以上) | 決まり同士が食い違う | M3 の返事の後に伺う |
| M5 | 前より増えたら止める(メモ commonization-rules の 4、CLAUDE.md) | 表 2 の 1 は窓口が増える見込みで、`fs` の取っ手を補助の関数へ渡す引数も増える | 止める条件は計画にある(行・型・func のどれかが増えたら止めて伺う) | 無し(実装の中で数える) |
| — | パスの比べ方は同定の窓口の 1 つ(CLAUDE.md) | 移す問い合わせ(overlaps・isSameEntry・isProtectedLocation・containsMountPoint) | 守れている(PlaceKey・ItemFacts を使っている ―― FileOperationService.swift:1469・1526・1629・1638) | 無し |
| — | 新しい振る舞い・まれな場面の分岐を足さない(CLAUDE.md、メモ design-for-realistic-use-not-rare-cases) | 照合役の指摘 8・9 の後の形 | 守れている | 無し |
| — | テストホスト・署名(メモ run-tests-signed-locally)、エージェントは機械的な作業だけ、コミットは指示で、蔵書名を書かない | 進め方 | 守れている | 無し |

### 依頼者の決定(2026-12-17)と計画の直し

- M3: 依頼者「メインスレッドでは原則としてファイルシステムへのアクセスを行ってほしくない」「起動直後で、そのアクセスをしないとそもそも UI 表示すらできない、とかなら仕方ないが、そうでないならメインからのファイルシステムアクセスはしないにこしたことはない」 → 要求 Q41。表 2 の 2 はそのまま。ローカルだけメインで確かめていた 3 か所(表 2 の 3〜5)、`DocumentFolder.onMainThread` のうち画面を出すのに要らない場面(表 2 の 6)、終了の時の片付け(表 2 の 7)もメインの外へ。例外はストアを開く前の 3 つの手順だけ(表 1 の 6)。`onCurrentThreadUnlessStalling` は口ごと外した。
- M4: 依頼者「段なしでコミット３つとあるけれど、その程度で有無コード量の見積もりなの？一切段を切るなと言っているわけではない」。量を数えずに決めていた。数えた結果(差分 1 万行前後)で操作の種類ごとの 6 段にし、依頼者が「よい」(2026-12-17)。表 1 の 9 を書き換えた。

### 互換性の再点検(2026-12-17、依頼者「本当に互換性を最大限実現可能な処理内容に統一しているのかは再度点検して」)

自分の点検で直したもの(表 1 の 7 を「入口と引数の言葉を揃え、中で使う API は今の所ごとのものを引数で選ぶ」に改めた):

| 組 | 前の計画の誤り | 直した形 |
|---|---|---|
| 実行の場 | withDeadline を run の引数にまとめた。41 か所のうちファイルに触らない async の仕事を待つ所がある | withDeadline は今の形のまま別の口 |
| 項目の情報 | 欄の読み方を決めていなかった(隠し項目は resourceValues では UF_HIDDEN も、パッケージは登録された種類まで) | 欄ごとに今と同じ API |
| 一覧 | 子の失敗の扱い(飛ばす・投げる)が無かった | `childFailure`。API の選び方を一意に |
| 読む | 写像を窓口がボリュームで決める ―― 今写像しない 12 か所が変わる | `mapping` を所ごとに |
| フォルダの作成 | mkdir の権限(0o700・0o755)が無かった | `permissions` |
| 移す | 置き換え方(Darwin.rename は置き換える)・moveItem の別のボリュームへの扱いが無かった | `Replacing` 3 通り、moveItem だった所はそのまま |
| 写す | copyItem(文書の控え)まで FileCopyEngine に寄せていた | `CopyMethod` |
| ロック | lchflags は辿らず chmod は辿る | `followingLinks` |
| リンクとエイリアス・許可 | 解決のオプションが今の 2〜3 通りより少なかった | 目的 3 通り |
| ボリューム | 名前 2 種・空き容量 2 種を 1 つずつにしていた | 今読んでいるキーそのまま |
| 見張り | vnode の見張りを FSEvents に寄せていた | 2 通り |

照合役の 13 件(すべて採る。実物で 1・3・4・5・13 を確かめた ―― ItemStatus.swift:255-261・330-344、FolderChangeWatcher.swift:128-140、MountTable.swift:28-32・144-151、DirectoryBrowser.swift:290-297、Documents.swift:364・CollectionCoverSourceStore.swift:183):

| # | 指摘 | 処置 |
|---|---|---|
| 1 | ブックマークの解決が失敗の理由を返さない | `resolveBookmark` は NSError をそのまま投げる |
| 2 | エイリアスの記録されたパスを解かずに読む口が無い | `aliasRecordedPath`。辿る手順は機能の FileBrowserLinkResolver のまま |
| 3 | 見張りの作り・入れ替え・起点・世代 | `makeFolderWatch` と `FolderWatch.watch(_:startingAt:) async`(今の口のまま)、ファイルは `watchFile` |
| 4 | MNT_DONTBROWSE とボリュームの識別子が無い | `VolumeInfo.isHiddenFromBrowsing`、`volumeIdentifier` |
| 5 | mountedVolumeURLs の顔ぶれ | `browsableVolumes` |
| 6 | 素の FileHandle で読む 4 か所が読み込み層へ変わる | `openForReading(staging:)` |
| 7 | CGPDFDocument は提供役、PDFDocument は URL のまま | `frameworkURL` は写しを作らない。CGPDFDocument は `openForReading` の提供役 |
| 8 | 一時の項目の名前の頭・ファイルかフォルダか・置き場 | `TemporaryKind` の `.beside(URL, WorkingItem)`・`.replacementArea` |
| 9 | 表紙の書き出しが知らせを出すようになる | 統一による差として表 2 の 8 |
| 10 | タグは getxattr と errno の区別と色 | タグの口を外し、errno を返す拡張属性の口と setInfo のタグの名前。タグの決まりは FinderTagStore のまま |
| 11 | 一覧の API の選び方が一意でない | 表 3 の ListOptions に順を書いた |
| 12 | allowsCloning が無い | copy と transfer に |
| 13 | 待たずに投げる submit が無い | `submit` |

## 依頼者の指摘「機能側が相手が何者かを知らないと成立しないのでは」(2026-12-17)

| 項目 | 前の版 | 振り分け | 直した形 |
|---|---|---|---|
| openForReading の staging | 機能がボリュームの種類で読み込み層を選ぶ | 採る(Q40 に反する) | 窓口が決める。素の FileHandle の 4 か所は表 2 の 9 |
| read の mapping | 所ごとに写像を選ぶ | 採る(API の選択) | 写像しない。表紙の元画像の置き場だけ文書の窓口が写像(3 か所はどれもそこ) |
| CGPDFDocument | 機能が提供役か URL かを選ぶ | 採る | openPDF |
| copy の method | 機能が確かめ方を選ぶ | 採る | 1 通り。keepAside も揃える(コンテナの中で画面の差なし) |
| createFolder の permissions | 機能が権限を選ぶ | 採る | 一時の場所の口の中 |
| browsableVolumes と volumes | 絞り方が 2 通り | 採る | 1 つ。表 2 の 10、違えば止めて伺う |
| 名前のキー 2 つ・空き容量のキー 2 つ | 所ごとに残す | 採る | 1 つずつ。表 2 の 11・12 |
| temporaryFile の作業の種類・replacementArea | 機能が置き場と名前の頭を選ぶ | 採る | 寿命の意味 3 通りだけ。表紙の書き出しは表 2 の 13 |
| resolveBookmark の NSError | 機能が domain と code を読む | 採る | BookmarkProblem |
| extendedAttribute の errno | 機能が errno を読む | 採る | ItemProblem(notSupported を足す) |
| move の Replacing・liftingLock | 窓口の中だけが呼ぶ | 残す(表 1 の 8 で機能から呼べない) | そのまま |
| 表 4 の候補「所ごとに残す」 | 残る差 0 として数えていた | 採る(表 1 の 7 に反する候補は候補にしない) | ボリュームは別の 1 つに揃える候補へ差し替え、一時の場所は候補から外した |

## 要求の一覧による点検と照合役の指摘(2026-12-17、依頼者「１つダメだしすると他の要求を忘れちゃっているように見える」)

- 自分の点検で直したもの F1〜F11 と、照合役の 23 件の振り分け・直し F12〜F23 は fs-commonization-plan-2026-12-17.requirements.md の「5. 直したこと」。

| 照合役 | 振り分け | 理由 |
|---|---|---|
| 1 | 採る | 表 1 の 8 の検査が表 3 の使い方を落とす(F12) |
| 2・4 | 採る | ArchiveExtractor.swift:67・ZipCompressor.swift:162・RecordStoreFiles.swift:39 を読んで確かめた(F14) |
| 3・23 | 採る | ReplaceBackupRecovery.swift:27–32 の NSAlert を確かめた(F13) |
| 5・8・9 | 採る | onMainThread は 8 か所(grep)。うち QooViewerApp.swift:525・535 は全削除の例外(F15) |
| 6 | 採る | 検査の対象に trash・trashNow を足した(F14 と同じ行) |
| 7 | 採る | F16 |
| 10 | 採る | FileOperationService.swift:1637–1639 で確かめた(F17) |
| 11・12・13 | 採る | 書庫の読み手は ArchiveReading.swift:339〜349 で作って持ち、読むのは PageLoader.swift:1326 の FileIO の中。パッケージが呼ぶ読み手はコンパイラで止められないので Debug で止める(F18・F19) |
| 14 | 採る | allowsCloning を渡すのはテストだけ(grep)(F20) |
| 15・16・17 | 採る | F20 |
| 18・19・20・21・22 | 採る | 判定の書き方の誤り。F21〜F23 と一覧の判定を直した |

## 照合役 2 回目(関数ごとの割り当てと G1〜G20 の直し、2026-12-17)の振り分け

| 指摘 | 採否 | 理由(確かめたこと) |
|---|---|---|
| a 保存パネルの許可で宛先の隣に書けない | 採る | ShelfCoverArchive.swift:66–71 のコメントが置き換え用のフォルダを「サンドボックスでも使える」ので選んだと書く。ENABLE_USER_SELECTED_FILES = readwrite(選んだもの 1 つの許可)。断るかは未確かめ → 段 5 で確かめる(F24) |
| b Debug の制御口の場所 | 採る | DebugControlPort.swift:38–44(F25) |
| c ItemProblem の不足 | 採る | FileOperationTypes.swift の PosixFailure.reason(F26) |
| d 書いてよい場所の食い違い | 採る | 表 3 の FileItems の行と表 1 の 8 を読み比べた(F27) |
| e 保存データの窓口の書く口 | 採る | F28 |
| f frameworkURL の書き先 | 採る | F29 |
| g watchFile の名前 | 採る | DebugControlPort の見張りは inbox フォルダ(F30) |
| h 失敗の型 | 採る | F31 |
| i nameOnDisk | 採る | F32 |
| j 表示名の出どころ | 採る | F33 |
| k 自動登録フォルダの見張り | 採る(ファイルブラウザ側を揃える) | CollectionAutoFolderScanner.swift:176–184 は種類を問わず見張り、作るのを待たない。「張らない」へ揃えると自動登録の取り込みが遅れる(見える後退)ので、張る側へ揃えた(F34・表 2 の 13) |


## 照合役 3 回目(段 1 の実装、2026-12-17)の振り分け

| 指摘 | 採否 | 理由(確かめたこと) |
|---|---|---|
| 1 規則を読み終える前に使う所 | 一部採る | 保存データへ書く所(ビューアの書誌情報の取り込み ViewerViewModel.swift の importSourceMetadataIfNeeded・importComicInfoIfNeeded)は、起動の直後に開き直した本で自動で走るので、アプリの規則の読み込みを待つ(`MetadataRulesStore.waitUntilAppWideRulesLoaded`)。表示だけの所(BookTitleResolver の題 ―― 規則の中身の印で控えを捨て、読み終えると描き直す)と、利用者の操作で走る所(インスペクタの巻の提案・書き出しの初期値 ―― 起動から規則を読み終えるまでの数十 ms に押せない。段 1 の計測で 1 万件でも 0.037 秒)は採らない(メモ design-for-realistic-use-not-rare-cases) |
| 2 corpus.json の移し替えと母体へ書く所の順 | 採らない | 移し替えの前に表へ書きうるのは、ライブラリ機能が ON の間だけ動く所(スマートライブラリの探索 SmartLibraryCatalog.swift:396、設定の切り替え AppStores.swift:490 は `dropFirst` で起動では走らない)。ON の間は corpus.json の中身(コレクションの本・探した対象フォルダの本)を機能が記録し直す(startMetadataGeneration の recordCollectionBooks、次の探索)。OFF の間の一覧が落ちる場面は、OFF では探索も記録も走らないので起きない |
| 3 onCurrentThread の呼ぶ所を照らしていない | 採る | scripts/ci/check-api-bans.py に Q41 の行を足した(呼ぶ所は QooViewerApp.swift の 5 か所。増えたら落ちる)。表 6 の onCurrentThread の行に書いた |
| 4 起動の読み込みのテストが「使う所が待つ」を見ていない | 一部採る | launchDocumentsLoadOffMain に、読む前のストアから保存データを書き出すと規則がファイルの中身になる確かめを足した。表紙の分離の移行を待つ所は ShelfCoverSeparationTests(waitUntilPrepared の後で確かめる)、置き場は下の 5 |
| 5 キャッシュの置き場を書くまで作らない | 採る | StorageUsageScanner.swift の directorySize は無いフォルダに nil(「—」)。BookPageListCache.removeAll のコメントも 0 と出すために作り直すと書く。置き場は `shared` を作るときにメインの外で作る(`FileSystem.submit`)に直し、書き込みの中で作る形を外した |
| 6 BookDiskCaches.swift:32 のコメント | 採る | 直した |
| 7 docs/12:384 の手順 | 採る | 今のファイルの名前へ直した |
| 8 Task.detached の確定が記録に無い | 採る | 挙がった 9 か所を読んだ。どれもブロッキング I/O は `FileSystem.run` の中(BookLoader.swift:92・BookPageListCache の storeSourceProbe・ThumbnailDiskCache の store・pageList)か、計算だけ(PageLoader の絵の作成、SmartLibraryCatalog.assemble、MetadataGenerator.inputs)。表 7 に書いた |
| 9 ストアを開けなかったときの道筋 | 採る | 書けるかの確かめ(出すダイアログを決める)と消して作り直す前の削除は、ストアを開く所の一部で、しないと画面を出せない。`onCurrentThread` で包み、例外の書き方を「ストアを開く所」に直した(FileSystem.swift の型コメント・docs/06・.claude/rules) |


## 照合役 4 回目(段 2 の実装、2026-12-17)の振り分け

| 指摘 | 採否 | 理由(確かめたこと) |
|---|---|---|
| 1 Finder に出さないローカルのボリュームの名前を読まない | 採る | `readVolumeNames` が `browsable` だけを読んでいた。以前のパスバーはローカルなら MNT_DONTBROWSE でも問い合わせていた(f5f89db2 の FileBrowserPathBar.swift)。読む対象を入口(`/` と `/Volumes/<名前>`)すべてにし、pathBarUsesVolumeNameReadOffMain に使い捨てボリューム(-nobrowse)の確かめを足した |
| 2 テストが共有の表示名を書く | 採る | テストは `readVolumeNames` を呼ばず、テストのホストの起動の読み込みが済むのを待つ形にした(.claude/rules/tests-and-verification-ports.md「共有の状態に触らない」) |
| 3 VolumeLocation の型コメントの使う所 | 採る | タグは `NetworkVolumeReading.isOnNetworkVolume`(段 4)、`VolumeLocation` を使うのはゴミ箱の有無。コメントを直した |
| 4 ItemStatus.swift の古い理由のコメント | 採る | `isRemote(_ url:)` はもう無い。いきさつとして書き直した |


## 段 3 の照合(2026-12-17)

| 指摘 | 仕様か・ユーザーデータか・現実的か・既存か | 採否 | 直し |
|---|---|---|---|
| 1 段 3 のコードの量の実測と了承が表 2 の 1 に無い | 計画の手順(表 2 の 1) | 採る | --count 554e91e0 の値(行 +60・型 +2・func +4)を依頼者に伺い、了承の後に表 2 の 1 へ書く |
| 2 WelcomeView で許可を預ける待ちの後に機能の切り替えを見直さず行へ書く | 規則(待った後の見直し)。既存: 同じ流れの前の待ち(表紙の候補作り・行の材料作り)の後も見直していない | 一部採る | 見直しは足さない(この流れの既存の待ちと同じ)。段 3 で足した待ちを、コレクションの行を作る**前**へ移し、作った行と自動登録フォルダの書き込みの間に待ちを挟まないようにした |
| 3 同期フォルダの様子(`syncFolderIsAccessible`)が表 2 の 15 の待つ・やり直す口の外 | 仕様(表 2 の 15)。現実的: 起動時の実在確認は CollectionStore を作るときに走り、許可の解決より先 ―― 同期の確認の一覧が次の確認まで空になる | 採る | `accessGained` の受け手(AppStores)で、同期しているコレクションがあれば実在確認をやり直す。表 2 の 15 の「後」に書き足した |
| 4 `recordFileNodeIdentifier` がまだメインで問い合わせる | 既存(段 3 の前から)。表 2 の 16 はブックマークだけ | 先送り | 段 4(識別子の問い合わせを取っ手へ移す段)で伺う。表 7 に書いた。fault の文言「querying the file synchronously」は外した |
| 5 表 5 の bookmarkRecordedPath の場所が Volumes.swift | 表の書き方 | 採る | Access.swift に直した |
| 6 外した型・ローカルの同期の解決を書く文書が段 6 の一覧の外に残る | 文書(段 6) | 採る | 表 7 に「段 6 で一緒に直す」として挙げた(CLAUDE.md・docs/02・.claude/rules/windows-menus-appearance.md。docs/13 は経過の記録なので残す) |
| (確かめられなかった点)失敗の理由を見分ける解き直しのオプション | 既存 | 問題なし | 554e91e0 の ItemStatus も `[.withoutUI, .withoutMounting]` で解き直していた(同じ組) |


## 段 4b の表の改訂の照合(2026-12-17)

| 指摘 | 仕様か・ユーザーデータか・現実的か・既存か | 採否 | 直し |
|---|---|---|---|
| 1 `ReadableFile` を呼んだ側のスレッド(PageLoader の actor ―― 協調スレッドプール)で読むのが表 1 の 6・Q41 の満たす所と食い違う | 規則(表 1 の 6)。既存: ビューアは今も actor の上で読む。メインの上ではないので Q41 の本文には反しない | 採る | 表 1 の 6 に、協調スレッドプールの例外は `ReadableFile` だけ・理由(動き方を変えない)・外へ出すのは別の計画、を書いた。表 1 の変更なので依頼者に伺う |
| 2 表 2 の 17 の影響先が速さだけ | 仕様(表 2 の列)・ユーザーデータ(読書位置・ブックマーク) | 採る | 影響先に保存データ・作り直せるデータを足し、「後」に docs/04:271 の消え方が手元でも起きなくなることを書いた |
| 3 ネットワーク上の画像の寸法・サムネイルも読み込み層を通るのが書かれていない | 仕様(表 2 の列)。現実的: フォルダの本はネットワーク上にもある | 採る | 「後」・影響先・出る場所に書いた(expectsToReadAll なしでは裏の取り寄せをしない ―― NetworkVolumeReading.swift:98 の startsBackgroundFill) |
| 4 引き継ぎの「計画の誤り」の箇条が古い状態と決定を混ぜる | 計画の書き方 | 採る | 改訂の済んだ状態の箇条に書き直した |
| 5 引き継ぎの「残る論点」「未確認」が表 7 で決まった事と並ぶ | 計画の書き方 | 採る | 検討の経過の箇条を外し(依頼者の判断は表 7 に引用つきで残る)、残る所だけを書いた |
| 6 引き継ぎに消した口 `openPDF` が残る | 計画の書き方 | 採る | 外した(今の名前は `openPDFDocument`) |

## 段 4 の実装の照合(2026-12-18)

| 指摘 | 仕様か・ユーザーデータか・現実的か・既存か | 採否 | 直し |
|---|---|---|---|
| 1 読み込み層の空き容量の確かめ(`hasRoomForStaging`・`hasFreeSpaceForFill`)が 2 つの値の大きい方を読んでいない | 表 2 の 12(依頼者が了承した行に「取り寄せをやめる時期」がある) | 伺った(2026-12-18、依頼者「A」) | 本を開くときの確かめは大きい方、裏の取り寄せの確かめは statfs のまま(2 MB ごとに錠の中で走り、大きい方の問い合わせは 1 回 約 15 ms)。表 2 の 12 に書いた |
| 2 タグの編集の「書けるか」が `access(2)` を直に呼ぶ | 表 4 の項目の情報(access の 6 か所を含む) | 採る | `info(.accessibility)` へ。項目が無ければ書けない側(今の `access` の -1 と同じ) |
| 3 ファイルブラウザの圧縮の書き終えの確かめが表 2 の 17 の出る場所に無い | 表の書き方(見える振る舞いは同じ ―― 数える項目の数は ZIPFoundation と同じ) | 採る | 表 2 の 17 の出る場所に足した |
| 4 表紙の最初の画像の探しで、lstat に失敗した名前も数える | レアケース(readdir と lstat の間に消えた項目だけ)。一覧の読み方を 1 つに揃えた結果(ツリーの三角の確かめと同じ決まり) | 採らない | 消えた画像を表紙に選んでも描けないだけで、次の読み直しで直る。分岐を足さない(CLAUDE.md の rare-case branches) |
| 5 自動リネームの写しが取り消しで途中までになる | 現実性: 取り消されるのは止めたときだけで、止めると世代が変わり、走査の結果は名前の変更に使われない(`AutoRenameService` の `guard isCurrent(generation)`) | 採らない | なし |
| (自分の点検)`volumeDetails` が読み取り専用か・上限だけを見る所でも毎回 ForImportantUsage を問い合わせていた(1 回 約 15 ms、段 4 で 1 つの口にまとめたときに入った) | 速さ(要求 Q02 の速度) | 直した | 空き容量を別の口 `availableCapacity(of:)` に分けた(表 3)。答えは同じ |

## 段 5 の実装の照合(2026-12-18)

| 指摘 | 仕様か・ユーザーデータか・現実的か・既存か | 採否 | 直し |
|---|---|---|---|
| 1 Finder のタグの書き込みの失敗の文が、伺う前に変わっている(名前の無い errno だけでなく EPERM→EACCES・ENOTEMPTY→EBUSY・ENOTDIR→ENOENT・EDQUOT→ENOSPC の文にもなる) | 仕様(見える文言。表 7 で「段 5 で伺う」と決めてあった) | 伺った(2026-12-18、依頼者「A」) | 今のまま(窓口の失敗の意味の代表の errno の文)。表 2 の 20 に書いた |
| 2 表紙の書き出しだけが一時の項目の URL をそのまま ZIPFoundation の `.create` へ渡している | 仕様(表 3 の frameworkURL の行・表 1 の 8) | 採る | `FileSystem.frameworkURL(writingTo:)` を通す(本の書き出しの `ExportArchiveWriter.create` と同じ形) |
| 3 `recoverAtLaunch` の口が無く、アラートと文言が窓口のフォルダへ入っている | 仕様(表 1 の 2・表 3 の recoverAtLaunch) | 採る | `FileItems.recoverAtLaunch(journal:)` を足し、知らせの `ReplaceBackupRecovery` は `Services/FileOperations/` へ戻した。テスト `putsBackAnItemLeftBehind` は口で戻す |
| 4 失敗の文言を値の型と一緒に窓口へ移している | 仕様(表 1 の 2) | 採る | `FileOperationError.errorDescription`・`PosixFailure`・`protectedLocationName` を機能の側の `Services/FileOperations/FileOperationErrorText.swift` へ分けた(中身は同じ) |
| 5 出力先に残った一時ファイルの片付けが `forPlacing` の中ではなく本の書き出しだけで走り、`zip` も対象 | 既存(片付けは以前も本の書き出しだけ)。`temporaryFile` の中へ入れると、片付けを待つ期限(`temporarySweepLimit`、2026-10-25 の監査 #13)が掛からず応答しない出力先で止まる | 採らない(表 3 の注記を直す) | 表 3 の temporaryFile の行に、今の形とその理由・`zip` を足した理由(表紙の書き出しも同じ名前の頭で宛先の隣に作るようになった)を書いた |
| 6 圧縮の作業フォルダを空か確かめずに rmdir している | 仕様(`.claude/rules/home-collections-file-browser.md` の exFAT で固まった件)。段 5 で入った形 | 採る | 作業フォルダの `removeIfEmpty`(`._` を消してから、readdir で空のときだけ rmdir)を足し、展開と圧縮の両方の終わりで使う |
| 7 展開した項目の日時が `setInfo` を通らず、`WorkFolder.setModificationDate` という別の口がある | 仕様(表 3 の setInfo・CLAUDE.md の one entry point per operation) | 採る | `access.setInfo(_, ItemInfoChange(modified:))` へ替え、`setModificationDate` を外した |
| 8 照合に渡した差分の後に `RemoveScope`・ロック・アクセス権の欄を外したが、表 3・表 6 が直っていない | 表の書き方 | 一部採る | 表 3 の remove・setInfo の行は段 5 の実装の注記で済んでいた。表 6 の「ロック(変更不可の印)」の行に残っていた `setInfoDatesAndFlags` を `setInfoDateAndTags` へ直した |


## 段 6 の見直しの計画の照合(2026-12-18)

| # | 指摘 | 振り分け | 理由・直したこと |
|---|---|---|---|
| 1 | 表 2 の 21 の「ENOTDIR だけ」は Foundation の文を出す経路を見落としている | 採る | FileItems.swift の 408・474・1090・1115・1128・1153、FileItems+Archives.swift の 91・117 を読んで確かめた。21 を (a) errno の経路と (b) Foundation の経路に分けて書き直し、表 6 の 21 も広げた。採るかは依頼者に伺う |
| 2 | FileCopyEngine を窓口に残すのに、使う MoveVerification・FileOperationError を外へ出している | 採る | FileCopyEngine.swift の 75・84・88・94・174 で確かめた。MoveVerification は窓口に残し、copyItem は ItemProblem を投げる(`.changedWhileCopying` を足す) |
| 3 | readsOnlySpots は読み込み層を選ばせる引数で、表 7 の判断と食い違う | 採る | 2 の直しで要らなくなったので外した |
| 4 | 圧縮の元を窓口の読み手で読むと、ネットワークで読み込み層を通るようになる | 採る | 表 2 の 9 と同じ遅くなり方になる。使い方の意味の引数 `readsOnce` を足し、窓口はどのボリュームでも素の読みにする(今と同じ読み方) |
| 5 | synchronize の形が今の型・書き手と合わない | 採る | ZipCompressor.swift:184 は ZIPFoundation が書いたファイルを開き直して fsync する。URL を受け取る取っ手のメソッドに書き直した |
| 6 | 表 7 の古い 3 行が改訂と逆のまま | 採る | 印と置き換え先を書いた。差し替えの口は FileOperationEnvironment に残ると表 3 の trash に書いた |
| 7 | volumeDetails・hasTrash・trash の文言が古い配置のまま | 採る | volumeDetails に `supportsCloning` を足し(FileOperationPreflight.swift:142 の直の読みの置き換え先)、hasTrash・trash を書き直した |
| 8 | 許すフォルダ Services/FileOperations/ に部品でないファイルがある | 採る | 部品の置き場を新しいフォルダ Services/FileItems/ に分け、Services/FileOperations/ には機能側の文言・音・知らせ・アラートを残す |
| 9 | 新しい口・引数の確かめが表 6 に無い | 採る | move・remove・openForReading・setInfo・ItemProblem・copy の行にテストを足した |
| 補 | 引き継ぎに段 6 の見直しが無い | 採る | 1 行足した |

## 段 6 の実装の照合(2026-12-18)

| # | 指摘 | 振り分け | 理由・直したこと |
|---|---|---|---|
| 1 | 表 1 の 9 の文書(.claude/rules の 4 ファイル・docs/02・03・06・08・10)に、移した型(`FileOperationService`・`MountTable`・`BookmarkResolution`・`SecurityScopedHandoff`)が今の入口として残っている | 採る | 当たる行を読んで確かめた。今の名前(`FileItems`・`VolumeTable`・`FileAccess.resolveBookmark`・`AccessScope.handOff`・`AccessTests`・`VolumeTests`)へ直した。段 5 で改名した `FileOperationOptions` → `TransferOptions`・`placeExportedFile` → `FileItems.place` も一緒に。「〜までは」の履歴の書き方と docs/13(履歴)は残した |
| 2 | 表 1 の 8 の最後の文(窓口の同定の材料を読む関数も処置の表の対象)が台帳に入っていない | 採る | identity.py に `material_readers` を足した。上がった 12 件のうち 9 件は本体を読んで決まった区分を付けた。残る 3 件(同期フォルダ・自動リネームの対象フォルダの記録のボリューム、本でないフォルダの片付けの照合)は窓口の仕事なので伺い、依頼者が案 A(窓口へ口を足す)を選んだ(2026-12-18「A」): `ItemFacts.mountVolume`・`ItemStatus.isOnRecordedVolume`(表 3)。答えは前と同じ |
| 3 | 書き上げた zip の末尾の確かめに `readsOnce` を使うのが表 3 に無く、引数の意味(始めから終わりまで)とも合わない | 採る(表とコメントを直す。コードはそのまま) | 段 6 の前も `open(O_NOFOLLOW)` の直の読みで一時の写しを作っていなかった(HEAD の ZipCompressor.swift:184)ので、振る舞いは同じ。引数の意味を「同じ所を 1 回だけ読む」に直し、表 3 に使い所を書き足した |
