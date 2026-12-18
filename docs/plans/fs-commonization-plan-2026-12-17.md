# ファイルシステム操作の共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | アプリ(qooViewer ターゲット)からのファイルシステムに関する操作の全般(読む・書く・情報と一覧・作る・名前の変更・移す・写す・消す・ゴミ箱と戻す・エイリアス・ロックや日時などの変更・拡張属性とタグ・許可・ボリューム・見張り。利用者のファイル・フォルダへの操作も、アプリ自身の作業ファイルへの操作も)を、新しい窓口 `qooViewer/Services/FileSystem/` に集める(依頼者 2026-12-17「ファイル操作ではなく、ファイルシステムに関する操作全般」)。対象は、台帳(247da6e3 を手元で組んだもの)の層 FS・VOL・TRASH の外部シンボルを参照するアプリの関数 440(135 ファイル)と、本や画像を読む枠組み(ImageIO・PDFKit・CoreGraphics の PDF・AVFoundation・QuickLook のサムネイル・書庫のパッケージ・NSWorkspace のファイルのアイコンとファイルを開けるアプリの問い合わせ)へファイルの URL を渡して読ませる・書かせる所と、URL を作るときに暗黙にファイルへ触る所(`URL(fileURLWithPath:)` の向き無し 22 関数・`resolvingSymlinksInPath` 1・`url(for:in:appropriateFor:create:)` 2)。機能と既存の共通部品(同定 `Services/Identity/`、文書 `DocumentFolder`、利用者の項目の操作 `FileItems`(表 1 の 12)、書庫 `makeArchiveReader` ほか(表 1 の 13)、`BookLoader` など)は窓口の口だけを使い、`FileManager`・POSIX・FSEvents・ブックマーク・セキュリティスコープ・マウントの知らせを直に持たない |
| 2 | 既存の部品は窓口へ吸収する(別の口として残さない): `FileIO`・`Cancellation`(実行の場)、`MountTable`(ボリュームの表)、`BookmarkResolution`(ブックマークの解決)、`SecurityScopedHandoff`(許可の受け渡し)、`FolderChangeWatcher` の FSEvents の流れ(見張り)、`StagedFileSource`・`NetworkVolumeReading`(ネットワーク上のファイルの読み込み層)、`TemporaryFileStore`・`TemporaryCopyRegistry`(一時の場所)、`TrashAvailability.hasTrash`(ゴミ箱の有無 ―― SMB の共有にはゴミ箱が無い、まだ `.Trashes` の無いローカルのボリュームにはある、の決まり)と `FileOperationEnvironment.live` のゴミ箱へ送る 2 つ(`NSWorkspace.recycle` と `FileManager.trashItem`)(テスト用の差し替え口 `FileOperationEnvironment` と代わりのゴミ箱 `pseudoTrash` はファイル操作のテストの口のまま、本物は窓口を呼ぶ)、`FileCopyEngine` の全体(copyfile とクローンできないときのやり直し・一時名で写す・写す間に元が変わったかの確かめ・RENAME_EXCL で置く・書きかけを消す。依頼者の決定 2026-12-17)、`DatalessFiles`(中身の無いファイルの印・ダウンロードさせずに読む)、`DocumentFolder.onMainThread`(メインで同期に行ってよい例外の包み)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: `FileOperationService` を始めとする利用者の項目の操作の部品一式は窓口へ吸収せず、別の共通部品にする(表 1 の 12。段 5 で窓口のフォルダへ移したものを戻す) |
| 3 | 窓口は操作の種類で分ける(要求 Q39): 実行の場・項目の情報・一覧・読む・書く・作る/移す/写す/消す/ゴミ箱・リンクとエイリアス・拡張属性とタグ・一時の場所・許可(ブックマークとスコープ)・ボリューム・見張り。口の名前と引数は操作の意味で付け、呼び出し元の機能の名前・既存の実装の分かれ方(API ごと・機能ごと)を口にしない |
| 4 | 窓口に入れないもの(機能・既存の部品が持つ): 利用者に尋ねて決めること(衝突のときの扱い・ゴミ箱が無いときにすぐ消すか・ロックを外すか ―― 窓口は尋ねる材料を返し、決まった扱いを受け取って適用する)、取り消し・やり直しの登録とメニュー(`FileCommands`・`TransferUndo`)、進み具合の表示と完了の音(`SystemSoundPlayer`)、新しい項目の名前の決め方(「名称未設定フォルダ」・一括リネーム・自動リネームの規則)、書庫の形式の読み書き(書庫の共通部品 ―― 表 1 の 13)、本・画像・動画などの種類の判定(拡張子)、一覧の絞り込み(シークレットフォルダ。保護された場所かの判定は窓口の `isProtectedLocation`、それで隠すかは機能)と並び、書庫・PDF・画像・動画の中身の解釈、同定の判定と記録(`Services/Identity/` のまま)、コンテナの文書の置き場と名前(`DocumentFolder` のまま)、変化の知らせの中継 `FileSystemChange`・`FileSystemChangeCenter`(ファイルシステムへ触らず、置き場所の鍵 `PlaceKey` で同定の追従 `relocator` と画面へ配る共通部品のまま。利用者の項目の操作の `FileItems` が知らせを出す側 ―― 表 1 の 12)、見つからない時・失敗した時の見せ方 |
| 5 | ボリュームの種類とファイルシステムの違いは窓口の中で抽象化する(要求 Q40)。ネットワークボリュームは主に SMB で繋いだボリュームのこと(依頼者 2026-12-17)。判定は今のまま(マウントの表で MNT_LOCAL でないもの ―― SMB を含む)。機能が見るのは意味で名付けた性質 `VolumeTraits`(触ると応答が止まりうるか・名前の長さの上限・変更日時を信じてよいか・状態変更日時を持つか)と、利用者に見せる区分(このMac・ネットワーク ―― 画面の文言と、その文言で説明している決まりだけ)にする。同時に読む数などの機能の加減の数は機能が持つ。写像して読んでよいか・FSEvents が届くかは窓口の中だけで使い、機能には見せない。今の `isRemote`・`isLocal`・`fileSystemType`(smbfs・msdos・exfat)・`NetworkVolumeReading` による分岐(機能側 30 関数)は窓口の中の 1 か所の表へ移す。種類(ボリューム・ファイルシステム)を足す・外すのはその表だけ |
| 6 | メインスレッドではファイルシステムへアクセスしない(要求 Q41。ローカルのボリューム・アプリのコンテナでも)。ブロックする I/O は協調スレッドプールでも走らせない。ファイルシステムへ触る同期の口は、`FileSystem.run` の閉包に借用で渡す取っ手 `FileAccess`(`~Copyable`)のメソッドにする。取っ手は閉包の外へ持ち出せない(写す・逃がす閉包で捕まえるとコンパイルが通らない ―― 表 7 の実測)。**ボリュームへ読み書きしない口は取っ手を要らない `FileSystem` の static にする**: マウントの表(カーネルの表を待たずに読む `getmntinfo(MNT_NOWAIT)`)とそこから決まるボリュームの性質、セキュリティスコープの開閉(今メインで行う 37 関数)、パスの組み立て(表 7)。今「止まりうるボリュームなら触らず、そうでなければメインで確かめる」3 か所(FileBrowserNameEditing.swift:37・FileBrowserPathBar.swift:119・SettingsBackup.swift:108)もメインの外へ移す(表 2 の 3〜5)。メインで同期に行う例外は、それをしないと画面を出せない起動の手順だけ(依頼者 2026-12-17「起動直後で、そのアクセスをしないとそもそも UI 表示すらできない、とかなら仕方ない」): ストアを開く前に済ませる、予約した全削除の実行(`performPendingStoreResetIfNeeded`)・本体の無い -wal/-shm の片付け(`RecordStoreFiles`)・ストアの世代の確かめ(`StoreSchemaGuard`)。これだけを `FileSystem.onCurrentThread` で包む。今 `DocumentFolder.onMainThread` で包んでいるほかの場面(規則・下書きの読み込み、一度きりの移行 2 つ、キャッシュの置き場の作成)と終了の時の片付けはメインの外へ移す(表 2 の 6・7)。ほかにメインで触る所は段 2〜5 のコンパイラの一覧で揃え、画面を出すのに要らないものはメインの外へ移す。**協調スレッドプールの例外は読み手 `ReadableFile` だけ**(表 3): 今ビューア(`PageLoader`)は自分の actor の上で書庫・PDF を開いて読み、この計画は動き方を変えないので、読み手は呼んだ側のスレッドで開いて読む(メインの上なら Debug で止める)。actor の外へ出すのは別の計画(表 7 の先送り「開いた本」) |
| 7 | 見える振る舞い・保存データ(ファイルの場所・名前・中身)は、統一で揃う所のほかは変えない。**機能に見せる引数は、機能が何を求めるか(意味)だけにする ―― 項目そのものか・リンクの先か、隠し項目も要るか、途中の失敗を飛ばしてよいか、置き換えてよいか、裏の仕事か・利用者が開くのか、など。どの API で読むか・写像するか・どのボリュームなら読み込み層を通すか・どの一時の場所か、は機能に選ばせず窓口が決める(要求 Q40)。**今の所ごとの違いのうち、意味の違いは引数に残し、使った API の違いから来ただけのものは窓口の中で 1 つの振る舞いに揃える。揃えて変わる所は、今の多くの所と同じ振る舞いを選び、表 2 に出す(依頼者 2026-12-17「バラバラだった処理を統一することで振る舞いが変わること自体は仕方がない」)。窓口の中と保存データの窓口だけが呼ぶ一歩の口(`FileAccess` の任意の場所を作る・移す・写す・消す ―― 表 1 の 8 で機能からは呼べない)の引数は、中の手順に合わせてよい。実装の中で表 2 に無い差が見つかったら、その場で止めて表 2 に行を足して伺う |
| 8 | 漏れを止める: 台帳の検査(scripts/ledger/check.py)に「層 FS・VOL・TRASH の外部シンボル、またはファイル操作を持つパッケージの関数を、`qooViewer/Services/FileSystem/` の外のアプリのコードが参照したら落とす(暗黙にファイルへ触る URL の口も同じ)。ただし窓口の読み手を受け取れず URL でしか開けない枠組み(PDFKit の `PDFDocument`・AVFoundation・QuickLook のサムネイルとプレビュー・NSWorkspace のファイルの口 3 つ `icon(forFile:)`・`urlForApplication(toOpen: URL)`・`urlsForApplications(toOpen: URL)`、書かせる ZIPFoundation の `.create` と CGPDFContext)は、同じ関数の中で `frameworkURL` を呼んでいれば通す(書庫のパッケージ・CGPDF・ImageIO は読み手を受け取れるので URL で開かせない ―― 表 2 の 17)」と「`FileAccess` の任意の場所を作る・移す・写す・消す・書く口と、ゴミ箱へ送る `trash`・`trashNow` を、窓口の中(`Services/FileSystem/`)と保存データの窓口(`Services/Persistence/` ―― 文書の置き場とストアのファイル `RecordStoreFiles`)と利用者の項目の操作(`Services/FileItems/` ―― 表 1 の 12)の外から呼んだら落とす」(calls.tsv。許す場所は 3 つの共通部品のフォルダで決まっていて、機能ごとの一覧は持たない。ほかの所 ―― 書庫の共通部品・Debug の制御口 ―― が作る・消すのは、`WorkFolder`・`TemporaryFile` の中に閉じた口だけ)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: 数えるのは呼べる記号(関数・初期化子)の参照だけで、値の操作(パスの文字列の扱い ―― `lastPathComponent` など、操作 path)と型・定数・構造体の欄の参照は数えない(ファイルに触らない)。ファイルに触らない記号の層の誤り(データから開く `CGPDFDocument`・構造体 `stat` の空の初期化・匿名の `mmap`・StackNest の通信の流れ)は台帳の判定の表を直すを足す。同定の表の窓口のファイルの一覧(docs/16「同定の処置と記録の書き手」・scripts/ledger/identity.py)は、移した `MountTable`・`BookmarkResolution` の新しい場所に合わせ、窓口が返す同定の材料(`ItemInfo.node`・`ItemInfo.nameOnDisk`・`volumeIdentifier`・`bookmark`・`resolveBookmark`・`bookmarkRecordedPath`)を読む関数も、今の外部シンボルと同じく `identity-dispositions.tsv` の処置(窓口 `Services/Identity/` か `除外:<区分>`)の対象にする |
| 9 | 計画は 1 つで、段は操作の種類ごとの 6 つ(依頼者 2026-12-17。差分は合わせて 1 万行前後の見込み ―― 移す部品 5,854 行・書き換える呼び出し約 1,180 か所(アプリ 213 ファイル)・テスト 415 か所(56 ファイル))。どの段も、窓口の口とその呼び出し元を同じ段で移し(口だけを先に入れない)、段の終わりに全体のテストを通す。メインの外へ移す表 2 の行は、その操作を移す段に入れる。合意は計画全体で 1 回で、段の中で表 2 に無い変化が見つかったら止めて伺う: 段 1 実行の場(`FileIO`・`Cancellation`・`DocumentFolder.onMainThread` → `FileSystem.run`・取っ手・`onCurrentThread`。`FileIO` の 349 か所。表 2 の 6・7)、段 2 ボリューム(`MountTable`・種類の分岐 30 関数・マウントの知らせ 15 か所・取り外し。226 か所。表 2 の 4・10・11。ボリュームへ問い合わせる `volumeDetails` と取っ手のメソッドにする `volumeIdentifier` は、呼ぶ所が項目の情報と同じ関数の中なので段 4 ―― 表 7)、段 3 許可(ブックマークの作成と解決・セキュリティスコープ 51 関数・`SecurityScopedHandoff`。表 2 の 2 の `FolderAccessStore.add`)、段 4 読む側(項目の情報・一覧・読む・枠組みに渡す URL・リンク・拡張属性とタグ・見張り・`DirectoryBrowser`・読み込み層。表 2 の 2 の `ContentFingerprint`・3・5、表 1 の 10 の計測)、段 5 変える側(`FileItems`・書く・作る・移す・写す・消す・ゴミ箱・一時の場所・書き出しの置き方)、段 6 漏れを止める(利用者の項目の操作と書庫の共通部品の切り出し ―― 表 1 の 12・13 ―― と、窓口の外に残った直の触り方 ―― 文書の窓口の中 `DocumentFolder`・ストアのファイル `RecordStoreFiles`・`StoreSchemaGuard`・容量の集計 `StorageUsageScanner`・自動リネームの確かめ・StackNest の参照ファイル ―― の付け替え、台帳の検査 ―― 移し終えるまで落ち続けるので最後 ―― と、表 2 の「仕様の行」に出る文書の全部と FileIO・MountTable・onMainThread を書いている文書: docs/03・docs/04・docs/06・docs/08・docs/10・docs/15・docs/16、.claude/rules/ の concurrency-io-sandbox-localization.md・book-loading-and-pages.md・persistence-and-saved-data.md・home-collections-file-browser.md、CLAUDE.md の FileIO の 1 行。表 2 に行を足したらここも足す)。段 2〜5 で口を取っ手へ移したときにコンパイラが出す「閉包の外からの止まりうる口の呼び出し」は、表 2 の行と照らし、無いものは止めて表 2 に足して伺う |
| 10 | 前後を同じテスト(1 万項目)で測り、結果をその段のコミットメッセージに書く(CLAUDE.md「メインで走る量・保存データの読み書きの回数や仕方を変える差分は測る」): 段 1 の実行の場(1 万回の投入の時間とスレッドの数)・メインから外す所(表 2 の 2〜7 ―― メインで費やす時間の前後)・起動の読み込み(表 2 の 6 ―― 起動から最初の窓までの時間と、規則・下書きが読めるまでの時間)・一覧と項目の情報の読み方(表 4 の 一覧・項目の情報)・読み込み層を通す読み(表 2 の 9) |
| 11 | 範囲の外(表 7): パッケージの中の実装、XPC サービス(NetworkVolumeConnector のマウント)、ファイルに触らない NSWorkspace の口(開く・Finder で表示・種類のアイコン `icon(for: UTType)`・既定のアプリの設定)と QuickLook のパネル。テストは範囲の中: 吸収する部品を使う既存のテスト 44 ファイル 202 か所(一時的に deprecated を付けて組んだコンパイラの警告から、触る所の一覧へ入れた)は窓口の口へ移す。テストの準備(フィクスチャを作る)の FileManager は今のまま |
| 12 | **段 6 の見直し(2026-12-18、依頼者「よい」)**: **利用者の項目の操作は、ファイルシステムの窓口とは別の共通部品にする**(新しいフォルダ `qooViewer/Services/FileItems/` ―― `Services/FileOperations/` には部品でない機能側のファイル(失敗の文言 `FileOperationErrorText`・音 `SystemSoundPlayer`・変化の知らせ `FileSystemChange`・起動時の戻しのアラート `ReplaceBackupRecovery`)が残るので、表 1 の 8 の許すフォルダを部品のファイルだけにするため分ける。依頼者 2026-12-18「なんでもかんでもこの窓口に入れなければいけないものではない」)。入口は `actor FileItems` の 1 本(複製・移動・名前の変更・フォルダの作成・エイリアスの作成・ゴミ箱へ・ゴミ箱から戻す・完全に削除・書き出した一時ファイルを置く・展開と圧縮して置く・起動時の戻し)。中身は衝突の検出と決めた扱いの適用・フォルダの併合・ロックの扱い・macOS が守る場所・一時的な失敗の吸収・変化の知らせ・下調べ(`FileOperationPreflight`)・進み具合(`ProgressTracker`)・置き換えの控えと戻す手順(`ReplaceBackupJournal`)・値の型(`FileOperationTypes`)・テスト用の差し替え口(`FileOperationEnvironment`・`pseudoTrash`)。ファイルへはファイルシステムの窓口の口だけで触る(今の約 130 か所の直の触り方を口へ付け替える)。そのために窓口の口を戻す・足す(どれもファイルシステムの操作): 置き換えずに名前を変える・大文字小文字だけ変える・差し替える(`move` の `Replacing`)、ファイルだけ・空のフォルダだけ消す(`remove` の `RemoveScope`)、ロックとアクセス権(`setInfo` の欄)、ゴミ箱へ送る(`trash`・`trashNow`)、写す(`copy` ―― `FileCopyEngine` と写した後の確かめ `MoveVerification` の全体。どちらもファイルシステムの操作なので窓口に残す)、元のファイルが運ぶ間に変わったことの失敗(`ItemProblem.changedWhileCopying`)、別のボリュームへの名前の変更の失敗(`ItemProblem.crossesVolumes`)。始める前の問い合わせ(`removalRefusal` ほか)は取っ手のメソッドから `FileItems` の static(取っ手を受け取る)へ戻す。ゴミ箱の有無の決まり `hasTrash` はボリュームの事実なので窓口に残す。見える振る舞いは変えない |
| 13 | **段 6 の見直し(2026-12-18、依頼者「よい」)**: **書庫の形式の処理は、書庫の共通部品にする**(`qooViewer/Services/Archives/`。依頼者 2026-12-18「makeArchiveReader のような別の共通部品を作って、そこに処理させるほうが良くないか」)。読む(`makeArchiveReader` と書庫ごとの読み手・入れ子の書庫)・展開(`ArchiveExtractor`・`ArchiveExtractionPlan`)・圧縮(`ZipCompressor`)を置き、ファイルへはファイルシステムの窓口の口だけで触る。圧縮の元のファイルはリンクを辿らずに、1 回だけ読む読み手で読み(`openForReading` の `followingLinks: false`・`readsOnce: true` ―― 今と同じく読み込み層を通らない)、運ぶ間に変わっていないかは前後の `info`(実体・大きさ・更新日時 ―― 今の `MoveVerification.Stamp` と同じ欄)で比べ、書いた zip は窓口の `synchronize`(fsync)と読み手で末尾を確かめる。ZIPFoundation に書かせる所は `frameworkURL` のまま。展開・圧縮の書きかけは `FileItems` が作って渡す作業フォルダ `WorkFolder` の中でだけ作る・消す・権限を変え、宛先へ置く・衝突・進み具合は `FileItems`。PDF を開く `openPDFDocument` は書庫ではないので今の場所のまま。見える振る舞いは変えない |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(247da6e3 から --count で数える) | 見込み: 窓口は増える(口 40 前後と型 10 前後)。減るのは機能側の重複 ―― 一覧の組み立て 24 ファイル・項目の情報の取り出し 70 ファイル・スコープの開閉の組 37 関数・マウントの知らせの購読 15 か所・ネットワークかの分岐 30 関数。差は実装の後に --count で実測してここへ書き、行・型・func のどれかが増えたら止めて伺う。**段 1 の実測(247da6e3 から、アプリのコード、コメントを除く): 行 +627 −479 = +148・型の宣言 +11 −3 = +8・func +25 −18 = +7** ―― 増えたのは、窓口の型(`Urgency`・`Reach`・`FileAccess`・`Grant`)と、表 2 の 6・7 でメインの外へ移した読み込みを待つ所(規則の読み終わり・アプリの規則を待つ口・起動の仕事の順・表紙の下ごしらえ・終了の片付けの上限)。依頼者が了承(2026-12-17「よい」)。**段 2 の実測(f5f89db2 から): 行 +599 −579 = +20・型の宣言 +7 −2 = +5・func +72 −67 = +5** ―― 増えたのは窓口の型(`VolumeTable`・`VolumeInfo`・`VolumeTraits`・`VolumeLocation`・`VolumeChange`・`VolumeNotices`)と、表示名をメインの外で読んで持つ所(`readVolumeNames`・`noteNamesChanged`・`prepareAtLaunch`)。減ったのは購読 15 か所の NSWorkspace の組み立てと外し方。依頼者が了承(2026-12-17「了承する」)。**段 3 の実測(554e91e0 から): 行 +515 −423 = +92・型の宣言 +5 −3 = +2・func +44 −40 = +4**(実機の確かめのために Debug の制御口へ足した `folderAccess`・`collectionSync`・`createCollection` の `syncFolder` の 29 行を含む。了承の後に足したので改めて伺い、残すと決まった ―― 2026-12-17「A」) ―― 増えたのは窓口の値の型(`BookmarkUse`・`BookmarkPurpose`・`BookmarkProblem`・`ResolvedBookmark`・`AccessScope`)・いくつかの URL を 1 つの値で開く `beginAccess([URL])`・失敗の理由の見分けの置き場。減ったのは `BookmarkResolution`・`SecurityScopedHandoff`・ローカルの許可だけをメインで解決する分岐・名前をメインで作る予備・自動登録フォルダの行の自前の直列キュー・スコープの開閉の組。依頼者が了承(2026-12-17「了承する」)。**段 4 の実測(afb452d5 から、未コミットの全体): 行 +2239 −1569 = +670・型の宣言 +19 −7 = +12・func +208 −163 = +45** ―― 窓口(Services/FileSystem/)が +719 行・func +43(新しい ItemInfo.swift +256 ―― 情報の口と値の型 `ItemInfo`・`ItemKind`・`ItemFlags`・`ItemTimestamp`・`ItemFields`・`ItemProblem`、Listing.swift +212 ―― 一覧と走査の口、今の 3 つの読み方 readdir・contentsOfDirectory・enumerator を選ぶ所と `ListOptions`・`ListedItem`・`ListVisit`、ReadableFile.swift +130 ―― 手元のファイルの読み手、FileAccess.swift +58 ―― read・中身が手元に無いかの判定)。機能側は −49 行・func +2(項目ごとの resourceValues・enumerator・attributesOfItem・lstat の組み立てが窓口の呼び出しに置き換わった分。`NetworkVolumeReading.swift` −85・`BookThumbnailer` −45 ほか)。依頼者が了承(2026-12-17「了承する」)。**了承の後の点検で +32 行・型 +1・func +3(計 行 +702・型 +13・func +48)**: 計測で見つけた遅さの直し(一覧が種類と欄を 1 回の問い合わせで読む `PrefetchedReading`・`resourceValues` の欄を写す `fill` を `info` から分けた)と、空き容量を重い問い合わせとして `volumeDetails` から分けた `availableCapacity`(取っ手の口と、読み込み層が使う static の口)、タグの編集の書けるかを `info` で。依頼者が了承(2026-12-18「了承する」) **段 5 の実測(f9507860 から): 行 +1,283 −1,064 = +219・型 +10・func +37(書く口 `Writing.swift`・作業フォルダと書き手 `WorkFolder.swift`・`TemporaryFile`・置く手順。減ったのは書庫の `extract` 4 種・展開の部品・容量の数え方・書き出しの置き方。依頼者 2026-12-18「よい」。照合役の指摘を直した後(使われない口を外し、`recoverAtLaunch`・`removeIfEmpty` を足し、`setModificationDate` を外した): 行 +1,383 −1,205 = +178・型 +8・func +38)** **段 6 の実測(4706ad0c から): 行 +983 −805 = +178・型 +2・func +10(窓口の変える側の口 `ItemChanges.swift` ―― 置き換え方つきの移動・範囲つきの削除と試し直し・ゴミ箱・エイリアス・書き出しの確定 ―― が機能の直の FileManager の呼び出しと errno の扱いを引き受けた分、`OpenWithApplications` の名前をメインの外で読む分(表 2 の 22)、StackNest の参照ファイルを読み手で読む分。機能の側は FileItems −104・FileOperationPreflight −106(確かめは `MoveVerification.swift` へ)・TrashAvailability −74・Documents −24。依頼者が同意(2026-12-18「同意する」)。同意の後に照合の指摘 2 の案 A(依頼者「A」、20 行前後の見込みを伝えて選ばれた)で同定の窓口に口を 2 つ足し、計 行 +1,004 −815 = +189・型 +2・func +12)** | 無し | 無し | 無し |
| 2 | メインアクターの上で、ボリュームを問わず同期にファイルシステムへ触る 2 関数(2026-12-17、台帳の行の外側の閉包・宣言を辿って洗い出し、読んで確かめた。ローカルだけで触る 3 か所は表 2 の 3〜5): `FolderAccessStore.add(url:)` のブックマークの作成(フォルダを選ぶ・落とす 13 か所から)・`ContentFingerprint.current(for:)` の手がかりの無い本の取り直し(Debug で fault を出す落ち方)。この洗い出しは台帳の行の上だけなので、ほかの関数から呼ぶ同期の補助(`FileBrowserNameEditing` の `itemExists(at:)` のような形)は段 2〜5 のコンパイラの一覧で揃う | `add(url:)` は `FileSystem.run` の上で行い、結果を待ってから続ける(表 1 の 6。async になり、呼ぶ所は待ってから次へ進む)。`ContentFingerprint.current(for:)` は表 2 の 16・19 と同じ形に改めた(2026-12-17、依頼者「よい」 ―― 待つ形では同期のレイアウトの書き込み 15 か所とビューアの開く処理が async になり、書く順番が変わりうるため): 事実の無い本では指紋を作らず(nil。fault の記録は残す)、記録しない・照合は差し替えなし(指紋の仕組みを入れる前の行と同じ扱い。日時の無い指紋を記録すると、次に事実を持って開いたときに差し替えと誤って判定する) | 画面(フォルダの許可を足した直後の一覧の出方) | ファイルブラウザ・サイドパネル・ホームの自動登録フォルダ・スマートライブラリ・自動リネームの設定・アクセス権の設定でフォルダを選んだ・落とした直後 | docs/10-sandbox-and-security.md:18、docs/10-sandbox-and-security.md:78 |
| 3 | ファイルブラウザで名前の編集を始める直前に、項目がまだディスクにあるかを、ローカルのボリュームではメインで lstat して確かめる(ネットワークでは確かめない) | 確かめを `FileSystem.run` で行い、答えが来てから編集を始める(来る前に一覧が変わった・ほかの操作が入ったら始めない ―― 今の `canBegin` の残りの条件を答えの後にもう一度見る)。ネットワークのボリュームでも同じく確かめる(待つのはメインではないので、応答しない共有では編集が始まらないだけ) | 画面(名前の欄が開くまでの間) | ファイルブラウザのリスト・アイコン表示の名前の変更(クリック・Return・メニュー) | docs/15-file-browser.md:1392、docs/15-file-browser.md:1515 |
| 4 | パスバーの根の表示名(「Macintosh HD」など)を、ローカルのボリュームではメインで問い合わせる(ネットワークでは綴りの名前) | 窓口がボリュームの表示名をメインの外で読んで持ち(マウント・取り外し・改名の知らせのたびに読み直す)、パスバーはそれを使う。読み終える前(起動の直後・繋いだ直後)は今のネットワークと同じく綴りの名前。ネットワークのボリュームも読めた名前を出す | 画面(パスバーの最初の成分・ウインドウのタイトルの起動ボリュームの名前・ファイルブラウザの「コンピュータ」の一覧のボリュームの名前 ―― 一覧もネットワークのボリュームは今は綴りの名前で、読めた表示名に変わる。2026-12-17 の段 2 で、一覧が同じ出どころを使うので足した。依頼者が了承 ―― 同日「了承する」) | ファイルブラウザのパスバー・ウインドウのタイトル(`WindowTitle.startupVolumeName`)・「コンピュータ」の一覧(`FileBrowserListing.volumeEntries`) | docs/15-file-browser.md:19 |
| 5 | 保存データの読み込みで、パスだけのフォルダの設定(よく使う項目・スマートライブラリの対象・自動リネームの対象)を、繋がっているローカルのボリュームではメインで有無を確かめ、無いものを落とす | 有無の確かめを `FileSystem.run` で行う(落とす決まりは今のまま。ネットワークのボリュームは今と同じく確かめずに入れる) | 保存データ(落とす設定は今と同じ) | 保存データの読み込み | docs/08-export-and-import.md:319 |
| 6 | 起動の組み立ての中で、メタデータの規則(settings.json)と下書き(drafts.json)をメインで同期に読み、一度きりの移行 2 つ(corpus.json を行の窓口へ・表紙の分離)をメインで行い、ページのキャッシュの置き場をメインで作る(`DocumentFolder.onMainThread`) | メインの外(`FileSystem.run`)で行う。規則・下書き・移した先を使う所は、読み終える・移し終えるのを待ってから使う(起動の直後に規則の設定・メタデータの画面を開いたときは、読み終えてから中身を出す) | 画面(起動の直後に開いた規則の設定・メタデータの画面の出方) | 規則の設定・メタデータの編集と生成・ホームの表紙 | docs/06-persistence.md:145 |
| 7 | 終了の時に、セッションの一時フォルダの削除(`TemporaryFileStore.removeSessionDirectory`)と予約した全削除をメインで同期に行う | メインの外で行い、メインは上限付きで待つ(メインの外の仕事を待つだけで、メインはファイルに触らない) | 無し(終了の時) | 終了 | docs/04-book-loading.md:327、docs/06-persistence.md:185 |
| 8 | 表紙の書き出し(`ShelfCoverArchive.write`)は、書き出した zip を置いたことをアプリの変更の知らせ(`FileSystemChange`)で出さない(本の書き出しは出す) | `FileItems.place` で置くので、本の書き出しと同じく知らせを出す。開いているファイルブラウザ・サイドパネルの一覧に、書き出した zip がすぐ出る(ネットワークのボリュームでは今は次に読み直すまで出なかった) | 画面(一覧の出方) | ファイルブラウザ・サイドパネル | docs/15-file-browser.md:404 |
| 9 | 動画の寸法・種類の嗅ぎ分けの 3 か所は、ネットワークのボリュームでも素の `FileHandle` で読む | ほかの読み込み(書庫・PDF)と同じく、止まりうるボリュームでは読み込み層を通す(読んだ範囲が一時の写しに入り、同じ範囲の読み直しは手元から)。**写した後の確かめは外した(依頼者 2026-12-18「よい」): 窓口の中の素の読み `LocalFileSource` で読む ―― 各範囲を 1 回読むだけで読み込み層の得が無く、開くたびの空きの確かめ(約 15 ms)で、ネットワーク扱いのコピー 200 ファイルが 1.9 s → 20 s(1 ファイル 1 回だけ開いても 7.6 s)になった** | 作り直せるデータ(一時の写し。終わったら消える) | ファイルブラウザのネットワークのボリュームの動画のアイコン | .claude/rules/book-loading-and-pages.md の Network volumes の段落(書庫・PDF だけを挙げている) |
| 10 | サイドパネルのボリュームの一覧の顔ぶれは `mountedVolumeURLs(options: .skipHiddenVolumes)`、ファイルブラウザのツリーは MNT_DONTBROWSE で絞る | どちらも MNT_DONTBROWSE で絞る。2 つの答えが違うボリュームがあるかは実装の中のテスト(使い捨てボリューム・今の機械の一覧)で比べ、違えば止めて伺う。**段 2 の結果: 今の機械の一覧(3 件)と使い捨てボリューム(-nobrowse で付けるので両方とも出さない)で同じ ―― 見た目は変わらない** | 画面(サイドパネルのボリュームの一覧) | サイドパネル | docs/15-file-browser.md:19 |
| 11 | サイドパネルのボリュームの名前は `volumeName`、ほかの所(パスバー・ウインドウのタイトル・ファイルブラウザの一覧)は表示名 `volumeLocalizedName` | どれも表示名。**段 2 で読んで分かったこと: サイドパネルは `volumeName` を先読みの鍵に渡すだけで、出す名前は項目ごとの `localizedName`(`DirectoryBrowser.makeEntry`)なので、今も表示名。見た目は変わらない**(先読みの鍵は顔ぶれを `browsable` にしたので無くなった) | 無し(上の「後」) | サイドパネル | docs/15-file-browser.md:19 |
| 12 | 空き容量の読み方が所ごとに違う: 読み込み層(1 GB 残す確かめ)は `volumeAvailableCapacity`(と statfs)、書き出しは素の値を先に(ForImportantUsage が数十 MB を返し 2.52 TB 空いているのに誤警告した利用者の報告)、ファイル操作の下調べは ForImportantUsage が 0 より大きければそれ(小さなボリュームで 0 を返す実測)、ストアの判定は ForImportantUsage だけ | どこも 2 つの値の大きい方(2026-12-17 段 4 で依頼者が了承 ―― 計画の「ForImportantUsage に揃える」は書き出しの誤警告を戻すので改めた)。**ただし読み込み層の裏の取り寄せを止める確かめは statfs のまま**(2026-12-18、依頼者「A」: 大きい方の問い合わせは 1 回 約 15 ms で、2 MB ごとに錠の中で呼ぶと前景の読みを待たせる。本を開くときの確かめ ―― 1 冊に 1 回 ―― は大きい方)。今より断りやすくなる所は無い | 作り直せるデータ(取り寄せをやめる時期)と画面(空き容量不足の確認が出る境目 ―― ForImportantUsage が素の値より小さいボリュームでだけ、今より遅くまで続ける) | ネットワークのボリュームの本を開いている間・書き出し・ファイル操作・起動時のストアの判定 | .claude/rules/book-loading-and-pages.md の Network volumes の段落 |
| 13 | ファイルブラウザは、ネットワークのボリューム上のフォルダを見張らない(自動登録フォルダは見張る) | ファイルブラウザも見張る(作るのは待たない)。FileBrowserState.swift:1658 のコメントは「FSEvents はネットワークでは飛ばない」とするので、その通りなら見た目は変わらない(今と同じくアクティブにしたときとボリュームの着脱で読み直す)。この Mac からの変更で知らせが届くなら、その分だけ一覧が早く変わる。どちらかは段 4 で使い捨ての共有で確かめ、ここへ書く | 画面(一覧の出方) | ファイルブラウザ | docs/15-file-browser.md:19 |
| 14 | ビューアの画像の保存(1 ページ・見開き)、保存データの書き出し、メタデータの規則の書き出しは、保存パネルで選んだ場所へ `Data.write(.atomic)` で直に書く。置いたことを変化の知らせで出さない | 窓口の一時の場所(保存パネルで選んだファイル 1 つの許可で書ける、置き換え用のフォルダ ―― 今の表紙の書き出しと同じ場所)で書き上げてから `FileItems.place` で置き、変化の知らせを出す(開いているファイルブラウザ・サイドパネルの一覧にすぐ出る)。同じ名前があるときは保存パネルで「置き換える」を選んだ後なので、今と同じく置き換える | 画面(一覧の出方) | ビューアの画像の保存・設定の保存データの書き出し・規則の編集の書き出し | docs/08-export-and-import.md:335 |
| 15 | 許可したフォルダ(設定 ▸ アクセス権)のブックマークを、起動時・ボリュームの着脱の知らせ・アプリの中での許可したフォルダの名前の変更のたびに開き直すとき、ローカルのボリュームの上のものはメインでその場で解決する(ネットワークの上のものは `FileSystem.run`)。2026-12-17 の段 3 で見つけた(表 2 の 2 の洗い出しの外) | ローカルのものも `FileSystem.run` で 1 件ずつ解決し、開けたら `accessGained` を送る。解決の済む前に許可を読む所は、ネットワークの許可について以前から使っていた口で待つ・やり直す(起動時の掃除と「同じフォルダの本」は `waitForPendingResolutions`、自動登録フォルダの走査とスマートライブラリは `accessGained`、自動リネームは `objectWillChange`、ファイルブラウザの案内は `accessChanged`)。同期フォルダの様子(`syncFolderIsAccessible`)はこの口の外だったので、`accessGained` で同期しているコレクションの実在確認をやり直す(照合で見つけた。ネットワークの許可でも同じく直る)。依頼者が案 A を選んだ(2026-12-17「A」) | 画面(起動の直後・名前の変更の直後の数 ms、許可のフォルダが「解決中」) | 設定 ▸ アクセス権の一覧・ファイルブラウザの「アクセスを許可…」の案内・自動登録フォルダ・スマートライブラリ・自動リネーム | docs/10-sandbox-and-security.md:18 |
| 16 | 保存データの行に添えるブックマーク(`MangaBook.recordBookmarkData`)は、本を開いたときの事実(`sourceFacts`)を持たない本(テストが直接組んだ本・事実を落とした不具合。Debug で fault を出す)ではメインでその場で作る。2026-12-17 の段 3 で見つけた(表 2 の 2 の洗い出しの外) | 作らない(nil。fault の記録は残す)。行の記録は手がかりが足りないと判定され(`BookRowAnchors.isIncomplete`)、本を開いたときなどに後から足される。依頼者が案 A を選んだ(2026-12-17「A」) | 保存データ(不具合のときだけ、行の記録にブックマークが付くのが後になる。普段の使い方では変わらない) | しおり・レイアウト・メタデータの行を作るとき | .claude/rules/concurrency-io-sandbox-localization.md の「Saved-data rows get their identifier, fingerprint and bookmark from `MangaBook.sourceFacts`」 |
| 17 | 手元のボリュームの 7z・rar はパッケージに、PDF は CoreGraphics に、画像の寸法とサムネイルは ImageIO に、場所(URL)を渡して直接読ませる(ネットワーク上の書庫・PDF だけ読み込み層の読み手を渡す。zip は手元でも自前の読み手)。手元の rar は読みの失敗を書庫の終わりとみなされても気づかない(`ReadFailureLog` はネットワーク上だけ) | ボリュームを問わず、窓口の読み手(`ReadableFile`)を渡して読ませる(手元は pread、ネットワークは読み込み層 ―― 窓口が選ぶ)。手元の rar の読みの失敗も、短い一覧ではなくエラーになる(ページの少ない本として開いて「中身が差し替わった本」と判断し、読書位置・ブックマークを消し、短い一覧を構造キャッシュに残すことが、手元でも起きなくなる ―― docs/04-book-loading.md:271)。ネットワーク上の画像(フォルダの本のページ・画像ファイル)の寸法とサムネイルも、書庫・PDF と同じ読み込み層(64KB の区切りで一時の写しへ読む。残りを裏で取り寄せない)を通る。読み手を受け取れない PDFKit(PDF の目次と Info)・QuickLook・AVFoundation・NSWorkspace のアイコンと開けるアプリだけは、今のまま場所を渡す(`frameworkURL`)。読むスレッドは今のまま(呼んだ側。ビューアは PageLoader の actor ―― 変えるのは別の計画) | 画面(速さ: 手元の 7z・rar・PDF は 120 ページ・約 360MB の合成の本で差 1% 未満・1 ページあたり 0.6 ms 以下 ―― 2026-12-17 の計測。画像は依頼者の判断で測らない)、保存データ(手元の rar の読書位置・ブックマークが読みの失敗で消えなくなる)、作り直せるデータ(手元の rar の構造キャッシュに短い一覧が残らなくなる。ネットワーク上の画像の寸法・サムネイルを読むとき一時の写しができる) | 手元の 7z・rar・PDF・フォルダの本・画像を開く所すべてと、ネットワーク上のフォルダの本・画像の寸法とサムネイル(ビューア・本の読み込み・サムネイル・表紙・展開・ComicInfo・本の中身のブラウザ・PDF の書き出しと確かめ・zip の書き終えの確かめ ―― 書き出しとファイルブラウザの圧縮。数える項目の数は ZIPFoundation と同じ、zipVerificationCountsWithOwnReader) | .claude/rules/book-loading-and-pages.md:32、docs/04-book-loading.md:240、docs/04-book-loading.md:271、docs/04-book-loading.md:277 |
| 18 | 「このアプリで開く」のアプリの絵(このMac のアプリ)と、リンク・エイリアスに重ねる矢印のバッジ(システムの絵のファイル)を、メインの上で読む(アプリの絵はメニューを作るたびに未読なら、バッジは最初に使うときに 1 回) | どちらもメインの外(FileSystem の上)で読み、読み終えるまでは代わりを出す: アプリの絵は種類の絵(アプリが前面へ来て読み直す間は前の絵)、バッジは無し(バッジの無い種類の絵は覚えず、読み終えた後に引き直すとバッジ付き)。依頼者 2026-12-17「A」 | 画面(起動の直後に初めて開いた「このアプリで開く」で、アプリの絵が種類の絵のことがある。リンク・エイリアスのバッジが最初の一瞬付かないことがある) | ファイルブラウザ・ホームの右クリックの「このアプリで開く」、ファイルブラウザのリンク・エイリアスのアイコン | docs/13-history-and-known-limitations.md:59、docs/15-file-browser.md:1789 |
| 19 | 保存データの行に添えるファイル識別子(`MangaBook.recordFileNodeIdentifier`)は、本を開いたときの事実(`sourceFacts`)を持たない本(テストが直接組んだ本・事実を落とした不具合。Debug で fault を出す)ではメインでその場で stat する。表 7 の先送り(段 3 の照合で見つけた)を段 4 で伺った | 作らない(nil。fault の記録は残す)。表 2 の 16 と同じ形。行の記録は手がかりが足りないと判定され(`BookRowAnchors.isIncomplete` は識別子の欠けも見る)、本を開いたときなどに後から足される。依頼者が案 A を選んだ(2026-12-17「よい」) | 保存データ(不具合のときだけ、行の記録に識別子が付くのが後になる。普段の使い方では変わらない) | しおり(EPUB の目次から作るもの)・レイアウト・メタデータの行を作るとき | .claude/rules/concurrency-io-sandbox-localization.md の「Saved-data rows get their identifier, fingerprint and bookmark from `MangaBook.sourceFacts`」 |
| 20 | ホームのインスペクタで Finder のタグの書き込みに失敗すると、要約の後ろに OS が返した errno の英語の理由(`strerror`)をそのまま添える | 窓口の失敗の意味(`ItemProblem`)の代表の errno の理由を添える(`representativeErrno`)。EPERM は EACCES の文(「Operation not permitted」→「Permission denied」)、ENOTEMPTY は EBUSY、ENOTDIR は ENOENT、EDQUOT は ENOSPC の文、どれにも入らない errno は EIO の文になる。段 5 の照合で見つけ、表 7 の先送りのとおり伺った。依頼者が案 A を選んだ(2026-12-18「A」。窓口の型に元の errno を覚えさせる案 B は採らない) | 画面(失敗の文の理由の部分。失敗したときだけ) | ホームのインスペクタのタグの欄(`HomeInspectorTagsSection.applyErrorText`) | MANUAL.md には失敗の文の記述なし |
| 21 | ファイルブラウザの操作(複製・移動・名前の変更・完全に削除・ゴミ箱・圧縮・展開)の失敗の文の理由は、経路ごとに作り方が違う: (a) errno が分かる所は `PosixFailure.reason`(分けている errno は表示言語の短い文、ほかは OS の説明)、(b) Foundation の API が投げた所(完全に削除の `removeItem`・ゴミ箱の recycle・複製と移動のフォルダの読み取り・圧縮と展開の失敗)は Foundation の文そのもの(OS の言語で項目を名指す文。例「“X” couldn’t be removed because you don’t have permission to access it.」) | どれも窓口の失敗の意味(`ItemProblem`)から作る: 名前の付いた場合は代表の errno の `PosixFailure.reason`(表示言語の短い文。例「権限がありません。」)、`other` は今と同じ OS の説明。(a) で文が変わるのは ENOTDIR(パスの途中がフォルダでない)だけで、OS の説明が「項目が見つかりませんでした。」になる(EPERM と EACCES、ENOTEMPTY と EBUSY、EDQUOT と ENOSPC は今も同じ文)。(b) は、OS の言語の長い文が表示言語の短い文に変わる(項目の名前は今も結果の窓の行に出る)。利用者の項目の操作を窓口の外の共通部品にした(表 1 の 12)ので、その部品は errno・Foundation のエラーではなく窓口の答えを読む。依頼者が表 1・表 2 の段 6 の改訂とともに同意(2026-12-18「同意する」) | 画面(ファイル操作の結果の窓・アラートの理由の文) | ファイルブラウザ・ホームのファイル操作 | docs/15-file-browser.md:1441 |
| 22 | 「このアプリで開く」の手元のアプリの名前(`FileManager.displayName(atPath:)`)と bundle id(`Bundle(url:)`)を、種類ごとに初めてメニューを作るときと失敗の題でメインの上で読む(ネットワーク上・繋がっていないボリュームのアプリだけはファイル名から) | 表 2 の 18 のアイコンと同じく、メインの外(FileSystem の上、名前は窓口の `info [.localizedName]`)で読み、読み終えたら覚えて種類ごとの控えを捨てる。読み終えるまではネットワーク上のアプリと同じくファイル名から名前を作る(bundle id は無し。自分自身はファイル名で除く)。失敗の題は覚えた名前、無ければファイル名。段 6 の台帳の漏れ(leaks.py)で見つけた。依頼者が案 A を選んだ(2026-12-18「A」。leaks.py に例外として認める案 B は採らない) | 画面(種類ごとに初めて開いた「このアプリで開く」で、日本語の名前のアプリがファイル名の英語で出ることがあり、同じアプリの複製が 2 つ並ぶことがある。次に開いたときから今と同じ) | ファイルブラウザ・ホームの右クリックの「このアプリで開く」、開けなかったときの題 | docs/15-file-browser.md「このアプリケーションで開く」 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| FileSystem | `nonisolated enum FileSystem`。実行の場の口(`run`・`submit`・`withDeadline`・`onCurrentThread`)と、ボリュームへ読み書きしない static の口(表 1 の 6: `volume`・`volumes`・`volumeChanges`・`beginAccess`・`fileURL`)を持つ(`FileIO`・`MountTable` を吸収)。**ファイルへ同期に触るメソッドは、どの型のものも `borrowing FileAccess` を受け取る ―― 取っ手から返る値(`WritableFile`・`TemporaryFile`・`WorkFolder`)も同じで、閉包の外では呼べない**(要求 Q41)。**例外は読み手 `ReadableFile` だけ**: パッケージ・CoreGraphics・ImageIO が解凍・描画の途中で同期に呼ぶので取っ手を受け取れず、開くのも読むのも呼んだ側のスレッドで行う(`FileSystem.openForReading`。メインの上なら Debug で止める) |
| run | `static func run<T: Sendable>(cancellation: Cancellation? = nil, urgency: Urgency = .userIsWaiting, touching: Reach = .anyVolume, _ body: @escaping @Sendable (borrowing FileAccess) throws -> T) async throws -> T` と、失敗しない `body` の版(今の `perform` の 3 つと `performInCacheLanes` を 1 つに。`Urgency` は待っている人がいるかの意味: `.userIsWaiting`・`.soon`(今使っているのは `.userInitiated` と `.utility` の 2 つだけ ―― 2026-12-17 の grep。窓口の中で写し、機能は GCD の型を持たない)。`Reach` は何に触るかの意味: `.anyVolume`(今の `perform` ―― 投入ごとに新しい直列の実行先)・`.appContainerOnly`(今の `performInCacheLanes` ―― 決まった 4 本の実行先)。どちらにするかは閉包が何に触るかで決める(今の選び方を写すのではない。触る先と今の選び方が食い違う所は段 1 で数えて表 7 に残す ―― 違いは同時に走る数だけで画面には出ない)) |
| withDeadline | `static func withDeadline<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T`(今の `FileIO.withDeadline` をそのまま移す。今 41 か所のうち、ファイルに触らない async の仕事 ―― ページの絵の取り出し・ほかのタスクの終わり・メインアクターの仕事・ゴミ箱へ送る ―― を待つ所があるので、`run` の引数にはしない) |
| submit | `static func submit(urgency: Urgency = .userIsWaiting, _ body: @escaping @Sendable (borrowing FileAccess) -> Void)`(結果を待たずに投げるだけ。今の `FileIO.submit` を直に使う 2 か所 ―― 文書の `saveLatest`・表紙の元画像の削除 ―― は待たないことを前提にしている) |
| onCurrentThread | `static func onCurrentThread<T>(_ body: (borrowing FileAccess) throws -> T) rethrows -> T`(今の `DocumentFolder.onMainThread` を吸収。いまのスレッドで同期に行う。使ってよいのは表 1 の 6 の例外(依頼者が決めたもの)だけ ―― 呼ぶ所は台帳の calls.tsv で数えて表 6 のテストで照らす) |
| FileAccess | `nonisolated struct FileAccess: ~Copyable`。同期の口はすべてこの型のメソッド。作れるのは `run`・`onCurrentThread` だけ |
| Cancellation | 今の `Cancellation` をそのまま窓口へ移す(`isRequestedInCurrentScope` を含む) |
| FileItems | `actor FileItems`(窓口の中。今の `FileOperationService` を移す)。**利用者のファイル・フォルダを作る・移す・写す・名前を変える・消す・ゴミ箱へ入れる・エイリアスを作る・置く操作はこれを通す**(変化の知らせ・受領書・衝突・置き換えの控え・進み具合・取り消しの材料が要る操作)。その場で属性を変える操作(タグ・拡張属性・日時・ロック)は、持ち主に関わらず `FileAccess` の口。`FileAccess` の作る・移す・写す・消す(createFolder・move・copy・remove・makeLink)を呼んでよいのは、窓口の中(`Services/FileSystem/`)と保存データの窓口(`Services/Persistence/` ―― 文書の置き場とストアのファイル `RecordStoreFiles`)の 2 つのフォルダだけ(アプリ自身の作業ファイルは一時の場所・作業フォルダか `DocumentFolder` を通るので)。それ以外から呼ぶと台帳の検査が落とす(表 1 の 8)。利用者の項目を変える入口は `FileItems` の 1 本になる**段 6 の見直し(2026-12-18、依頼者「よい」)**: 置き場は窓口の外の利用者の項目の操作の共通部品(`Services/FileItems/` ―― 表 1 の 12)。段 5 で窓口のフォルダへ移した `FileItems`・`FileItems+Archives`・`FileOperationPreflight`(`MoveVerification` を除く)・`FileOperationTypes`・`ReplaceBackupJournal` と、`ProgressTracker`・`FileOperationEnvironment` をそこへ置き、中の直の触り方(rename・renamex_np・rmdir・unlink・lchflags・chmod・replaceItemAt・moveItem・removeItem・trashItem・recycle・opendir/readdir・enumerator・resourceValues・lstat)は窓口の口へ付け替える。`FileAccess` の作る・移す・写す・消す・書く口と `trash`・`trashNow` を呼んでよいフォルダは、窓口・保存データの窓口・この部品の 3 つ(表 1 の 8)。上の「窓口の中」はこの置き場に読み替える |
| transfer | `func transfer(_ items: [URL], to folder: URL, _ mode: TransferMode, options: TransferOptions) async throws -> TransferReceipt`(`TransferMode`: `.copy`・`.move`。今の `copy`・`move` の 2 つを 1 つに ―― 中の手順は同じ。`TransferOptions` は今の `FileOperationOptions`: 衝突の扱いを尋ねる閉包・ロックを外すか・進み具合の受け口・中止。クローンを許すかは機能の引数にしない ―― 今それを使うのはテストだけなので、`FileItems` を作るときのテストの口(今の `FileOperationEnvironment` と同じ場所)へ移す)**段 5 の実装(2026-12-18)**: 戻り値は今の `TransferOutcome` のまま(`TransferReceipt` の一覧と失敗・飛ばした項目。新しい型を足さない)。 |
| rename | `func rename(_ item: URL, to name: String, unlockingLocked: Bool = false, keepsNameExactly: Bool = false) async throws -> RenameReceipt`(大文字小文字・正規化だけの変更、RENAME_EXCL が使えないファイルシステム、ロックの扱いは今の決まり) |
| createFolder(項目) | `func createFolder(at url: URL) async throws -> URL`(`FileItems` のメソッド。今の `createDirectory(at:)`。変化を知らせる) |
| makeAliases | `func makeAliases(of items: [URL], naming: @escaping @Sendable (URL, _ isTaken: (String) -> Bool) -> String) async -> AliasOutcome`(名前の決め方は機能の `FinderAliasName` が渡す ―― 表 1 の 4)**段 5 の実装(2026-12-18)**: 戻り値は `transfer` と同じ `TransferOutcome`。 |
| moveToTrash | `func moveToTrash(_ items: [URL], unlockingLocked: Bool = false) async throws -> TrashOutcome`(今の `trash`。ゴミ箱が無ければ `trashUnavailable` を投げ、どうするかは機能が尋ねる) |
| restoreFromTrash | `func restoreFromTrash(_ receipts: [TrashReceipt]) async -> RestoreOutcome` |
| deletePermanently | `func deletePermanently(_ items: [URL], unlockingLocked: Bool = false) async -> DeletionOutcome` |
| compress | `func compress(...)`(今の `FileOperationService+Archives` の compress をそのまま移す。下調べ・衝突・進み具合・置くは `FileItems`、書庫の形式の書き込みは機能側の `ZipCompressor`)**段 6 の見直し(2026-12-18、依頼者「よい」)**: 置き場は利用者の項目の操作の共通部品のまま。書庫の形式の書き込みは書庫の共通部品の `ZipCompressor`(表 1 の 13) |
| extract | `func extract(...)`(今の extract をそのまま移す。書庫の形式の読み出しは機能側の `ArchiveExtractor`)**段 6 の見直し(2026-12-18、依頼者「よい」)**: 置き場は利用者の項目の操作の共通部品のまま。書庫の形式の読み出しは書庫の共通部品の `ArchiveExtractor`(表 1 の 13) |
| removalRefusal | 始める前の問い合わせ(機能が断る・淡色にするを決める材料。名前と答えは今のまま)。**項目へ触るもの**(`removalRefusal`・`movingIsBlockedByLock`・`replacingIsBlockedByLock`・`isLocked`・`containsLockedItem`・`isMergeableFolder`・`isSameEntry`・`itemExists`・`isNewer`・`directoryEntryNames`・`canWrite(into:)` ―― 今の `FileOperationPreflight.checkWritable`、ファイルブラウザが貼り付けを淡色にする材料・`containsMountPoint(_ item:)` ―― 親のリンクを readlink で解く)は `FileAccess` のメソッドにする ―― 表 1 の 6 のとおり閉包の外からは呼べない(今の呼び出しはどれも `FileIO.perform` の中なので、見える差は無い)。**パスとマウントの表だけで決まるもの**(`isProtectedLocation`・`overlaps`・`containsMountPoint(path:)`)は `static` のまま**段 6 の見直し(2026-12-18、依頼者「よい」)**: 取っ手のメソッドをやめ、`FileItems` の static(取っ手を受け取る `static func removalRefusal(_ item: URL, using access: borrowing FileAccess)` の形)へ戻す ―― 窓口の型に利用者の項目の操作の決まりを持たせない。閉包の外から呼べないのは取っ手を受け取るので同じ。名前と答えは今のまま |
| recoverAtLaunch | `static func recoverAtLaunch() async -> [RecoveryOutcome]`(今の `ReplaceBackupRecovery.runAtLaunch()` の戻す手順。今と同じくメインの外で行い、戻した結果を返す。アラートと文言は QooViewerApp の側に残し、今と同じ時に出す)**段 5 の実装(2026-12-18)**: `FileItems.recoverAtLaunch(journal:) async -> [ReplaceBackupJournal.Outcome]`。知らせ(アラートと文言)は機能の側の `Services/FileOperations/ReplaceBackupRecovery.swift` に残し、QooViewerApp から今と同じ時に呼ぶ。 |
| place | `func place(_ finished: URL, at destination: URL) async throws`(書き上げた一時ファイルを宛先へ置く。今の `placeExportedFile` と、`ShelfCoverArchive.write` の同じ形の自前の置き方)**段 5 の実装(2026-12-18)**: `place(_ finished: TemporaryFile, at:)`(一時の項目は窓口のもの)と、表 2 の 14 の書き出しのための `place(_ data: Data, at:)`(`.forPlacing` で書き上げてから置く)。 |
| info | `func info(_ url: URL, followingLinks: Bool, _ fields: ItemFields) -> Result<ItemInfo, ItemProblem>`(欄ごとに今と同じ API で読む: 種類・パッケージ・エイリアス・隠し項目(`isHidden` ―― 点で始まる名前と UF_HIDDEN)・表示名・大きさ・日時は渡された `url` の `resourceValues`(URL の持つ値の写しの扱いも今と同じ)、`followingLinks: false` の有無・番号・フラグは `lstat`、`true` は `stat`、読めるか・書けるかは `access`。stat・lstat・resourceValues・fileExists・attributesOfItem・access を 1 つの入口に) |
| ItemInfo | `struct ItemInfo: Sendable, Equatable { kind: ItemKind(file・folder・package・symbolicLink・alias・other); size; totalSize; allocatedSize; created; modified; added; statusChanged; flags: ItemFlags(hidden・immutable・dataless・appendOnly); node: FileNodeIdentifier?; isReadable; isWritable; isTraversable; permissionsAllowWriting; localizedName; nameOnDisk; typeDescription }`。`ItemFields` で読む欄を選ぶ(読まない欄は nil)。**実装した形(段 4)**: 種類は `ItemKind`(file・folder・symbolicLink・other ―― パッケージ・エイリアスは `isPackage`・`isAlias` の欄)、番号は `inode`・`device`(識別子への組み立ては同定の層 `FileNodeIdentifier`)、stat の日時は `modifiedStamp`・`createdStamp`・`statusChangedStamp`(`ItemTimestamp` ―― 秒とナノ秒。`date` は `attributesOfItem` とビットまで同じ式)、resourceValues の日時は `created`・`modified`・`added`、`fileSize`、ボリュームの UUID `volumeUUID`(欄 `.volume` ―― 同定の層が読む)。`totalSize` は Finder と同じ大きさ(今の `totalFileSize` ―― 一覧・インスペクタ・自動登録フォルダが使う)、`allocatedSize` はディスクの使用量(今の `totalFileAllocatedSize`、取れなければ `fileAllocatedSize`)、`added` は追加日(スマートライブラリ)、`isTraversable` は中へ入れるか(今の access の X_OK)、`permissionsAllowWriting` は権限の設定(所有者・グループ・その他のビット)だけで見て書けるか ―― サンドボックスが断っているのかを `isWritable` と比べて知る(今の `posixModeAllowsWrite`、ゴミ箱から戻すときに尋ねるかの判定)、`nameOnDisk` はディスクに書かれた綴り(同定の `onDiskSpelling`)、`typeDescription` は種類の説明(一覧の「種類」の列) |
| ItemProblem | `enum ItemProblem: Error, Sendable { case notFound, notPermitted, exists, noSpace, readOnlyVolume, nameTooLong, tooLarge, inUse, notSupported, tooManyLinks, invalid, ioError, timedOut(seconds: Double), other(message: String) }`(呼んだ操作の失敗の事実だけ。**取っ手の口(`FileAccess` と取っ手から返る値)は失敗をこの型で投げる**(`throws(ItemProblem)`)。利用者の項目の操作(`FileItems`)は今と同じく項目の URL を持つ `FileOperationError` を投げ、その中の失敗の理由がこの型(今の `posixFailure(item:errnoCode:)` の errno の代わり)。ブックマークの解決は `BookmarkProblem`。今 機能が errno・NSError の番号で分けている所(ENOENT・ENOTDIR → notFound、EACCES・EPERM → notPermitted、EEXIST → exists、ENOSPC・EDQUOT → noSpace、EROFS → readOnlyVolume、ENAMETOOLONG → nameTooLong、EFBIG → tooLarge、ENOTEMPTY・EBUSY → inUse、ENOTSUP → notSupported、ELOOP → tooManyLinks、EINVAL → invalid、EIO → ioError、ETIMEDOUT → timedOut ―― 機能が分けている番号。失敗の文言 `PosixFailure.reason` の分け方も含めて 2026-12-17 に grep と読みで確かめた)を窓口が 1 か所で写す。`other` は利用者に見せる・記録に残す文だけ。項目が消えたのか・ボリュームが繋がっていないのか・移ったのかの判定は同定の窓口 `ItemStatus` のまま)**段 6 の見直し(2026-12-18、依頼者「よい」)**: `crossesVolumes`(EXDEV ―― 別のボリュームへの名前の変更の失敗。`FileItems` が写して消すへ切り替える材料。今は errno で分けている)と `changedWhileCopying`(写す口が、元が運ぶ間に変わったので置かずに止めた ―― 今の `FileOperationError.sourceChangedDuringOperation`。`FileItems` がその場合へ写し戻し、文は今のまま)を足す。利用者の項目の操作は失敗の文を `ItemProblem` から作る(`other` は今と同じ OS の説明、ほかは代表の errno の文 ―― 表 2 の 21) |
| setInfo | `func setInfo(_ url: URL, _ change: ItemInfoChange, followingLinks: Bool) throws`(日時・ロック(変更不可の印)・アクセス権・タグの名前(今の `FinderTagStore` が空のタグを `NSURL` の `tagNames` で書く 1 か所)。setAttributes・chmod・lchflags・setResourceValues を 1 つに ―― 今の `setLocked`・`liftWriteProtection`・`ArchiveExtractor` の chmod と日時。`followingLinks` は「項目そのものか、リンクの先か」の意味で機能が選ぶ ―― 今の所の意味はどれも、ロックは項目そのもの(lchflags)、アクセス権・日時はリンクの先(chmod・setAttributes)。どの API になるかは窓口が決める)**段 5 の実装(2026-12-18)**: `setInfo(_ url: URL, _ change: ItemInfoChange) throws` ―― 欄は使う所のある更新日時(文書の窓口)と Finder のタグの名前(`finderTagNames`。`FinderTagStore` の全部外す)だけで、どちらもリンクの先へ書く。ロック・アクセス権は窓口の中の手順(`FileItems.setLocked`・`liftWriteProtection`・`WorkFolder.setPermissions`)のままで、この口から呼ぶ所が無いので欄を作らない(`followingLinks` も同じ理由で無い)。失敗は OS のエラーのまま投げる(見せる文面を変えない)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: ロック(`locked`、項目そのもの ―― lchflags)とアクセス権(`permissions`、リンクの先 ―― chmod)の欄を戻す。使うのは `FileItems` のロックを外す・戻す手順と、作業フォルダの権限を直す `WorkFolder`。どちらを辿るかは欄で決まり、引数 `followingLinks` は作らない(今の所の意味がどれも欄ごとに 1 通りなので) |
| list | `func list(_ folder: URL, _ options: ListOptions, _ fields: ItemFields) throws -> [ListedItem]` |
| forEachItem | `func forEachItem(in folder: URL, _ options: ListOptions, _ fields: ItemFields, _ visit: (ListedItem) -> ListVisit) throws`(下の階層までの走査。`ListVisit`: `.continue`・`.skipDescendants`・`.stop`。区切りごとに `Cancellation` を見る) |
| ListOptions | `struct ListOptions { var descends: Bool; var includesHidden: Bool; var descendsIntoPackages: Bool; var includesSystemCompanions: Bool; var childFailure: ChildFailure }`(`ChildFailure`: `.skip`(今の enumerator ―― 子の失敗は飛ばし、根の失敗だけ投げる)・`.fail`(今の contentsOfDirectory ―― 1 つでも失敗なら投げる))。**実装した形(段 4)**: 種類で絞る `kinds: Set<ItemKind>?` を足した(今の一覧のうちフォルダだけを読む所)。一覧の項目は `ListedItem { url; info; name }`。一覧の失敗の文は今のまま(`listingProblem(from:)` ―― 「無い」「許可が無い」だけを名前で分け、ほかは Foundation の文 `.other(message:)`)。中身が手元に無いかは取っ手の `isDataless(_:)`・`treeContainsDataless(_:)`。`includesSystemCompanions` は「システムが他のボリュームで作る付属の項目(名前が `._` で始まるもの)も、ディスクにあるとおりに数える」の意味(フォルダが空かの確かめ・併合が使う。どのファイルシステムで出るかは機能は知らない)。窓口の中の API は次の順で一意に決まる: `includesSystemCompanions` なら `readdir`(今の 4 か所)、そうでなく `childFailure` が `.fail` なら `contentsOfDirectory`(1 階層のみ。今の 11 か所)、それ以外は `enumerator`(1 階層でも `.skipsSubdirectoryDescendants` ―― 今のファイルブラウザ・ボリュームの中・本の判定が、速さ・途中で打ち切れること・根の失敗を拾うことのために選んでいる) |
| read | `func read(_ url: URL, range: Range<UInt64>? = nil) throws -> Data`(写像しない ―― 今の 12 か所と同じ。写像して読むのは文書の窓口が置き場の種類で決める: 表紙の元画像の置き場だけ ―― 今 `mapped: true` で読む 3 か所はどれもそこ。機能は写像を選ばない) |
| openForReading | `static func openForReading(_ url: URL, expectsToReadAll: Bool = false) throws(ItemProblem) -> ReadableFile`(`FileSystem` の口。取っ手を受け取らない ―― 表 3 の FileSystem の行の例外。`ReadableFile`: `size` と `read(at: Int64, into: UnsafeMutableRawBufferPointer) -> Int`(読めた数、失敗は -1 ―― SevenZip・Unrar の位置を指定して読む口と CoreGraphics・ImageIO の直接読み出しの提供役がこの 1 つの関数を受け取る)と、読みに失敗したことがあるか `hasReadFailure`(今の rar だけの `ReadFailureLog` を読み手へ)。メモリ上のデータ(入れ子の書庫)は `ReadableFile(data:)`。止まりうるボリュームなら読み込み層、手元なら pread を窓口が選ぶ ―― 機能はボリュームの種類を知らない。今ネットワーク上でも素の `FileHandle` で読む 4 か所もこれに揃う(表 2 の 9)。`expectsToReadAll` は「始めから終わりまで読み進める見込みがある」の意味の引数(今の `stagesWholeFile`)。今の `RandomAccessSource`・`LocalFileSource`・`MemoryDataSource`・`StagedFileSource`・`StagedFillLease`・`NetworkVolumeReading` を吸収。これを受け取って開くのは書庫を開く関数 `makeArchiveReader` と PDF を開く関数 `openPDFDocument`(形式の層。窓口の外)と画像の寸法・サムネイル(`ImageDecoder`)だけで、場所を渡して開く入口(`SevenZipArchiveReader(url:)`・`RarArchiveReader(url:)`・`CGPDFDocument(url)`・`CGImageSourceCreateWithURL`)は無くす(表 2 の 17))**段 6 の見直し(2026-12-18、依頼者「よい」)**: 引数を 2 つ足す: `followingLinks: Bool = true`(false はリンクなら開かない ―― O_NOFOLLOW)と `readsOnce: Bool = false`(同じ所を 1 回だけ読む見込み ―― `expectsToReadAll` と同じく使い方の意味の引数で、読み込み層を通すかは窓口が決める。1 回だけ読むなら一時の写しの得が無く、開くたびの空きの確かめ(約 15 ms)だけが乗る ―― 表 2 の 9 の実測。窓口はどのボリュームでも素の読みにする)。どちらも使うのは圧縮の元のファイルを読む `ZipCompressor`(今の lstat・open(O_NOFOLLOW)・FileHandle と同じ読み方)と、書き上げた zip の末尾(最大 65,557 バイト)を 1 回だけ読む確かめ `verifyWrittenArchive`(今の open(O_NOFOLLOW) の直の読みと同じく、一時の写しを作らない ―― 照合役の指摘 2026-12-18 を受けて書き足した。`readsOnce` の意味は「1 回だけ読む」で、範囲は問わない)。写した後の確かめ `looksIdentical` は窓口の中の `MoveVerification` のまま `LocalFileSource` で読む(表 7 の判断のとおり、口は通さない) |
| frameworkURL | `static func frameworkURL(for url: URL) -> FrameworkFileURL`(`FileSystem` の口。ファイルに触らないので取っ手を要らない ―― 表 1 の 6 の static の口。確かめを足さないので投げない。2026-12-17 の実装で決めた)と `func frameworkURL(writingTo target: WriteTarget) throws(ItemProblem) -> FrameworkFileURL`(段 5)(窓口の読み手を受け取れず URL でしか読み書きできない枠組み ―― PDFKit の PDFDocument(PDF の目次と Info)・AVURLAsset・QLThumbnailGenerator・QuickLook のプレビュー・NSWorkspace のファイルのアイコンと開けるアプリ・CGPDFContext ―― へ渡す URL。書庫のパッケージ・CGPDF・ImageIO は読み手を受け取れるので使わない(表 2 の 17)。返すのは元の URL のままで、許可のスコープを寿命まで握るだけ(手元の写しは作らない ―― 今どの所も写しを渡していない)。枠組みに開かせる所は今のまま(PDFKit・アイコンは FileSystem の上、AVFoundation・QuickLook は期限付きの仕事 `withDeadline` か `@concurrent` の中 ―― どれもメインの外。「このアプリで開く」のアプリの絵とバッジはメインから外した ―― 表 2 の 18)。開いた後に枠組みが自分のスレッドで読むもの(AVFoundation の `AVURLAsset` の読み込み、QuickLook のサムネイル)はそのまま任せる ―― メインで読まないことは守られ、止まりうる共有で枠組みのスレッドが待つのは今と同じ。メインの上で枠組みに読ませる使い方は作らない。書かせる 4 か所(ZIPFoundation の `.create` 3・CGPDFContext 1 ―― どれも書き出しの書きかけ)は `frameworkURL(writingTo: WriteTarget)` で、書き先は `write` と同じく一時の場所と作業フォルダだけ。`CGPDFDocument` は `openPDFDocument` が読み手から開く)**段 5 の実装(2026-12-18)**: 書く版も `static func frameworkURL(writingTo target: WriteTarget) -> FrameworkFileURL`(`FileSystem` の口。ファイルに触らず投げない ―― 読む版と同じ)。 |
| write | `func write(_ data: Data, to target: WriteTarget, atomically: Bool = true) throws(ItemProblem)`(`WriteTarget`: `TemporaryFile`・`WorkFolder` の中の相対パス・`.anyPlace(URL)`(任意の場所 ―― 窓口の中と保存データの窓口だけが使える。表 1 の 8 の検査で止める)。**機能が書けるのは窓口の一時の場所と作業フォルダの中だけ**で、利用者の場所に残すものは書き上げてから `FileItems.place` で置く(表 2 の 14)。任意の URL へ書く口は窓口の中と保存データの窓口だけ(表 1 の 8))**段 5 の実装(2026-12-18)**: 失敗は OS のエラーのまま投げる。作業フォルダの中へは `WorkFolder.write(_:to:using:)`(相対パス)。 |
| openForWriting | `func openForWriting(_ target: WriteTarget, _ mode: WriteMode) throws(ItemProblem) -> WritableFile`(`WriteMode`: `.createNew`・`.replace`・`.update`。書き先は `write` と同じく一時の場所と作業フォルダの中だけ。`WritableFile`: `write(_:using:)`・`write(_:at:using:)`・`truncate(at:using:)`・`synchronize(using:)`。閉じるのは解放のときで、解放も閉包の中で起きるよう `~Copyable` にする)**段 5 の実装(2026-12-18)**: `WritableFile` は `final class` で、メソッドは取っ手を受け取らない(`ReadableFile` と同じ例外 ―― 書庫の書き手・PDF の追記が持ち回す)。開けなければ errno の `POSIXError`。 |
| createFolder | `func createFolder(_ url: URL, intermediate: Bool = true, failsIfExists: Bool = false) throws`(既定は今の createDirectory(withIntermediateDirectories: true) と同じ。作業の隠しフォルダを所有者だけが読める権限(0o700)で作るのは、一時の場所の口の中で窓口が行う ―― 機能は権限を選ばない) |
| move | `func move(_ source: URL, to destination: URL, replacing: Replacing = .never, liftingLock: Bool = false) throws`(`Replacing`: `.never`(今の `moveItem`・`exclusiveRename` ―― RENAME_EXCL、使えないファイルシステムでは先に確かめてから。今 `moveItem` を使う所は、別のボリュームへのときの写して消すも今と同じ)・`.overwriting`(今の `Darwin.rename` ―― 大文字小文字・正規化だけの名前の変更)・`.replaceItem`(今の `replaceItemAt`)。`liftingLock` は今それをする 2 か所(写しを置く一歩と、利用者がロックを外すと答えた `FileItems` の操作)だけ。今の `exclusiveRename`・`renameCheckingDestinationFirst`・`renameLiftingProtection`・`moveItem` を 1 つに)**段 5 の実装(2026-12-18)**: 口は `move(_:to:)`(在れば断る `moveItem`)だけで、使うのは文書の窓口。`Replacing` と `liftingLock` は呼ぶ所が無いので作らない。窓口の中の利用者の項目の手順(写す・移す・置き換えの退避・展開・圧縮・エイリアス)は、今の errno を返す `exclusiveRename`・`renameLiftingProtection`・`moveItem` のまま ―― EXDEV(写して消す)・EEXIST(衝突)・ENOTSUP(縮退)で分かれる手順を投げる口へ書き換えると、振る舞いを変えずに書き換える量だけが増える(表 7)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: `Replacing` を戻す: `.never`(今の `exclusiveRename` ―― RENAME_EXCL、使えないファイルシステムでは先に確かめてから)・`.overwriting`(今の `Darwin.rename` ―― 大文字小文字・正規化だけの名前の変更)・`.replaceItem`(今の `replaceItemAt` ―― 置く `place`)。別のボリュームなら `ItemProblem.crossesVolumes` を投げ、写して消すかは `FileItems` が決める(窓口は写さない ―― 今の `moveItem` の写して消すは `FileItems` の写す手順と別の答えになるので)。`liftingLock` は作らない(ロックを外すのは `FileItems` が `setInfo` で行う) |
| copy | `func copy(_ source: URL, to destination: URL, progress: CopyProgress? = nil) throws`(今の `FileCopyEngine.copy` の全体: 一時名へ copyfile で写し、クローンできなければやり直し、写す間に元が変わっていないか確かめ、RENAME_EXCL で置き、失敗・中止なら書きかけを消す。文書の窓口の控え `keepAside`(今の `copyItem`)もこれに揃える ―― コンテナの中の控えで、画面に出る差は無い。クローンを許すかは `FileItems` のテストの口から渡る(窓口の中だけ))**段 5 の実装(2026-12-18)**: 口は文書の窓口の控え(`keepAside`)の `copyItem`。利用者の項目を写すのは `FileItems.transfer`(`FileCopyEngine`)だけで、口からは呼ばない(表 7)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: 口は文書の窓口の控えのまま。利用者の項目を写す `FileCopyEngine` と写した後の確かめ `MoveVerification` は窓口に残し(一時名・クローン・変化の確かめ・RENAME_EXCL・後始末 ―― ファイルシステムの操作)、取っ手のメソッド `copyItem(_:to:progress:) throws(ItemProblem)` として `FileItems.transfer` から呼ぶ(在れば `.exists`、元が変わったら `.changedWhileCopying`)。クローンを許すかのテストの口は `FileItems` から引数で渡す |
| synchronize | **段 6 の見直し(2026-12-18、依頼者「よい」)**: `func synchronize(_ url: URL) throws(ItemProblem)`(取っ手のメソッド。リンクを辿らずに開いて fsync し閉じる。fsync を持たないファイルシステム(EINVAL・ENOTSUP)は失敗にしない ―― 今の `ZipCompressor.verifyWrittenArchive` の 1 か所。書くのは ZIPFoundation(`frameworkURL`)なので、窓口の書き手 `WritableFile.synchronize(using:)` は使えない) |
| remove | `func remove(_ url: URL, _ scope: RemoveScope = .recursively) throws`(`.emptyFolderOnly` は rmdir、`.fileOnly` は unlink)**段 5 の実装(2026-12-18)**: `remove(_ url: URL) throws`(中身ごと)だけ。`RemoveScope` は呼ぶ所が無いので作らない(rmdir・unlink は作業フォルダの `WorkFolder.remove` と窓口の中の手順)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: `RemoveScope` を戻す: `.recursively`(今の口)・`.fileOnly`(unlink)・`.emptyFolderOnly`(rmdir)。使うのは `FileItems` の中の手順(置き換えの控え・取り消しの後始末・併合の空のフォルダ)と `WorkFolder`。一過性の失敗の吸収(SMB の EPERM・EBUSY を 3 回まで 0.1 秒おきに試し直し、ENOTEMPTY・EACCES は試し直さない ―― 今の `removeEntryAbsorbingTransientFailure`・`isTransientRemovalFailure`)は口の中へ移す。`ItemProblem` は EPERM と EACCES、ENOTEMPTY と EBUSY を 1 つにするので、この区別の要る所を窓口の中に置けば `FileItems` は errno を見ずに済む。RENAME_EXCL が使えないファイルシステムの確かめ(ENOTSUP・EOPNOTSUPP)も `move` の `.never` の中 |
| trash | (段 6 の見直しの前の文: 窓口の外へは見せない ―― `FileItems` の中だけ)利用者の入口は moveToTrash の 1 本: `static func trash(_ urls: [URL]) async -> TrashResult`(`NSWorkspace.recycle` ―― Finder の「戻す」と互換。完了の知らせが来ないことがあるので期限を付けて待つ。`TrashResult`: 元 → ゴミ箱の中の対応と失敗。今の `FileOperationEnvironment.live.recycle`)と `func trashNow(_ url: URL) -> URL?`(取っ手のメソッド。`FileManager.trashItem` で 1 つを同期に送る ―― 「置き換える」で退避した元を送る今の `trashItemSynchronously`)。ゴミ箱が無いときにどうするか(すぐに消すかを尋ねる・完全削除へ落とす)、ロックを外して送る、期限の長さは、ファイル操作の手順のまま。有無は `hasTrash`。ゴミ箱の中かどうかの判定(`ItemStatus.isInTrash`・`outsideTrash`)は同定の窓口のまま**段 5 の実装(2026-12-18)**: `trashNow` は作らず、今の `FileOperationEnvironment.trashItemSynchronously` のまま(テストが代わりのゴミ箱へ差し替える口。表 7)。**段 6 の見直し(2026-12-18、依頼者「よい」)**: `trash`(recycle)と `trashNow`(trashItem)を窓口の口にする。呼んでよいのは表 1 の 8 の 3 つのフォルダ(使うのは利用者の項目の操作だけ)。テストの代わりのゴミ箱 `FileOperationEnvironment.pseudoTrash` は利用者の項目の操作の側に置く: `FileOperationEnvironment` の `recycle`・`trashItemSynchronously` は本物では窓口の `trash`・`trashNow` を呼び、テストでは代わりのゴミ箱を呼ぶ(差し替えの口は今のまま `FileItems` の側に残るので、表 7 の「`trashNow` を取っ手のメソッドにすると差し替えられなくなる」は起きない) |
| withoutDownloading | `func withoutDownloading<T>(_ body: () throws -> T) rethrows -> T`(中身の無いファイルを読んでもダウンロードさせない ―― 今の `DatalessFiles.withoutDownloading`。中身が無いかは `ItemInfo.flags.dataless`) |
| fileURL | `static func fileURL(path: String, isFolder: Bool) -> URL`(ファイルに触らずに URL を作る)と、取っ手の `func fileURL(path: String) -> URL`(向きの分からないパス用。今の向き無しの `URL(fileURLWithPath:)` と同じ形 ―― 末尾が `/` ならフォルダ、ほかは `info(followingLinks: false, [.kind])` でフォルダなら末尾に `/`。リンクは辿らない、実測)。今の向き無しの 22 か所は、向きの分かる所(作れなかったフォルダの段・lstat で確かめたフォルダ・設定のフォルダ・icns のファイル・変わった元のファイル)は前者、URL のまま比べる・返す所は後者(段 4 の実装、2026-12-17。後者を別の口にしたのは、22 か所それぞれで `info` を読んで向きを決める 2 行を繰り返さないため)。COD-35 の許可は 0 件になった |
| linkTarget | `func linkTarget(of url: URL) throws -> URL`(destinationOfSymbolicLink・readlink)**段 5 の実装(2026-12-18)**: 戻り値は字面の `String`(段 4 で決めた。書庫へ入れるリンクは字面のまま要る)。 |
| resolveAlias | `func resolveAlias(_ url: URL, purpose: BookmarkPurpose) throws -> URL` と `func aliasRecordedPath(_ url: URL) -> String?`(解かずに、エイリアスに記録されたパスだけを読む ―― 今の `resourceValues(forKeys:fromBookmarkData:)`)。今の 2 通りのオプション ―― 利用者が開くときは `.withoutUI` だけ、裏では `.withoutUI`・`.withoutMounting` ―― を `purpose` で選ぶ。記録されたパスを先に見る・段ごとに読んでよいかを確かめる・8 段まで追う・断ったか解けなかったかを分ける手順は、機能の `FileBrowserLinkResolver` のまま(この 2 つの口を使う) |
| extendedAttribute | `func extendedAttribute(_ name: String, of url: URL, followingLinks: Bool = true) -> Result<Data?, ItemProblem>`(属性が無いときは `.success(nil)`。失敗は意味の `ItemProblem` ―― `.notPermitted`(今の EPERM・EACCES)・`.notSupported`(ENOTSUP)・`.other`。`FinderTagStore` が分けている区別が届く) |
| setExtendedAttribute | `func setExtendedAttribute(_ name: String, _ value: Data?, of url: URL) throws(ItemProblem)`(nil で消す)**段 5 の実装(2026-12-18)**: 値は `Data`(nil で消す形は作らない ―― `removexattr` は SMB の NAS で成功を返すのに消えず、COD-279 で止めている。タグを外すのは `setInfo` の空の一覧)。 |
| temporaryFile | `func temporaryFile(_ kind: TemporaryKind, extension: String) throws -> TemporaryFile`(`TemporaryFile`: `final class`。`url` と `discard(using:)`、持ち主が誰もいなくなったら窓口が `submit` で消す ―― 窓どうしで分け合う一時の写し(今の `TemporaryCopyRegistry`)は同じ値を持ち合い、`temporaryFile(at: URL) -> TemporaryFile?` で受け取る。片付けも窓口の中で行い、機能は remove を呼ばない。`TemporaryKind` は寿命の意味だけ: `.untilNextLaunch`(終わり損ねても次の起動で片付く ―― 今の TemporaryFileStore)・`.untilReleased`(使い終わったら捨てる ―― 今 `temporaryDirectory` を直に使う所)・`.forPlacing(at: URL)`(書き上げてから `FileItems.place` で置く ―― 今の書き出し 3 形式・表紙の書き出し・表 2 の 14。置き場は窓口が許可の形で決める: 宛先のフォルダの許可があれば今の本の書き出しと同じく宛先の隣の隠し名、保存パネルで選んだファイル 1 つの許可なら今の表紙の書き出しと同じく置き換え用のフォルダ `itemReplacementDirectory` ―― サンドボックスで宛先の隣には作れないため(ShelfCoverArchive.swift:66–71 のコメント))。置き場・名前の頭(`.qooViewer-copy-` など 6 通り)・ファイルかフォルダか・権限は窓口が決め、写す・圧縮・取り出し・エイリアス・置き換えの作業の項目は `FileItems` の中だけで作る。圧縮・取り出しでは、`FileItems` が作った作業フォルダを `WorkFolder` として書庫の形式の部品へ渡し、書庫の部品はその中にだけ書く。出来たものを利用者のフォルダへ置く(重ならない名前で、RENAME_EXCL で、一時的な失敗を吸収して片付ける)のは `FileItems` で、重ならない名前の決め方(「名前 2」など)は機能が閉包で渡す(エイリアスと同じ形。今 `ArchiveExtractor`・`ZipCompressor` が `exclusiveRename` と `itemExists` で自分で置いていること)(`WorkFolder`: `url`・`createFolder(_ relative:using:)`・`create(_ relative:using:) -> WritableFile`・`remove(_ relative:using:)`・`setPermissions(_ relative:_:using:)`。相対パスは中から外へ出られない ―― 今 `ArchiveExtractor` が mkdir・unlink・chmod、`ZipCompressor` が removeItem で行っていること)。名前の頭に頼る決まり(一覧で隠す・写しの名前の長さの確かめ)は今のまま。出力先のフォルダに残った前の回の一時ファイルの片付け(今の `BookExportViewModel.sweepStaleTemporaryFiles`)は窓口が `forPlacing` で作る前に行う**段 5 の実装(2026-12-18)**: `TemporaryKind` は `.untilNextLaunch` と `.forPlacing(at:)` の 2 つ。`.untilReleased` は使う所が無かったので作らない(`temporaryDirectory` を直に読む所はパスの比較と置き場所の決め方だけ)。窓どうしで分け合う写しは `TemporaryCopyRegistry` が `TemporaryFile` を持ち合う(`temporaryFile(at:)` は作らない)。出力先に残った前の回の一時ファイルの片付けは `forPlacing` の中ではなく `FileSystem.sweepPlacingLeftovers(in:)` を本の書き出しが始める前に呼ぶ ―― 片付けを待つのは `temporarySweepLimit` まで(2026-10-25 の監査 #13。応答しない出力先で止まらない)で、`temporaryFile` の中に入れるとこの期限が掛からない。片付けの対象の名前に表紙の書き出しの `zip` を足した(表紙の書き出しも同じ名前の頭で宛先の隣に作るようになったため)。 |
| bookmark | `func bookmark(for url: URL, use: BookmarkUse) throws -> Data`(`BookmarkUse`: `.reopenLater`(後の起動でも同じ許可で開き直すための記録 ―― 今の `.withSecurityScope` の 3 か所)・`.aliasFileContents`(エイリアスのファイルに書く中身 ―― 今の `.suitableForBookmarkFile`)。どのオプションになるかは窓口が決める) |
| resolveBookmark | `func resolveBookmark(_ data: Data, purpose: BookmarkPurpose) throws(BookmarkProblem) -> ResolvedBookmark`(`BookmarkProblem`: `.noSuchFile`・`.unreadable`(壊れた・読めない)・`.other` ―― 今 `ItemStatus` が NSError の domain と code(4・259)で分けている意味を、窓口が 1 か所で写す。`BookmarkPurpose`: `.background`(裏の仕事 ―― 繋ぎに行かない・何も出さない)・`.userOpen`(利用者が開く)・`.diagnosis`(許可を取らずに、失敗の理由だけを知る)。どのオプションの組になるかは窓口が決める。`ResolvedBookmark`: `url`・`isStale`) |
| bookmarkRecordedPath | `static func bookmarkRecordedPath(_ data: Data) -> String?`(ブックマークを解かずに、記録されたパスだけを読む ―― 今の `URL.resourceValues(forKeys: [.pathKey], fromBookmarkData:)`。ファイルに触らない) |
| beginAccess | `static func beginAccess(_ url: URL) -> AccessScope` と `static func beginAccess(_ urls: [URL]) -> AccessScope`(いくつかを 1 つの値で開く ―― 今の `SecurityScopedHandoff.begin([URL])` の形。段 3 で足した)(取っ手を要らない ―― 止まらない)(`AccessScope`: final class。解放か `end()` でスコープを閉じる。長く握る持ち主 5 つ(AppState・FolderAccessStore・CoverOverrideController・BookLayoutEditorViewModel・HomeBookTransfer)はこの値を持つ。受け渡しの間だけ握る `SecurityScopedHandoff` は `AccessScope.handOff(releaseAfter:)`) |
| volume | `static func volume(of url: URL) -> VolumeInfo?`(`volumes().volume(containing:)` の短縮。1 回だけ聞く所用。空き容量などは `volumeDetails`)。`VolumeTable` のメソッド `volume(containing:)`(URL とパスの文字列の 2 つ)と `traits(of:)`・`traits(ofPath:)`(表に無ければ `VolumeTraits.unknown` ―― 以前の `isRemote`・`isLocal` の「分からないとき」の答え。分岐 38 か所が `?.traits.mayStall ?? false` を書かないように) |
| volumeDetails | `func volumeDetails(of url: URL) -> VolumeDetails?`(取っ手のメソッド ―― ボリュームへ問い合わせる。表示名はここに持たず `VolumeInfo.name` だけ(窓口がメインの外で `volumeLocalizedName` を読んで持つ。サイドパネルが読む `volumeName` もこれに揃える ―― 表 2 の 4・11。パスバー・ウインドウのタイトル・一覧はメインの上でこれを読む): 全体の容量・読み取り専用・取り外せるか・取り出せるか・内蔵か・ファイルの大きさの上限。クローンで複製できるかは下調べ(`FileItems` の中)だけが使うので見せない)。空き容量は別の口 `func availableCapacity(of url: URL) -> Int64?`(`volumeAvailableCapacity` と `volumeAvailableCapacityForImportantUsage` の大きい方 ―― 表 2 の 12。書き出しの誤警告とファイル操作の 0 の実測の両方を避ける)。分けたのは段 4 の点検(2026-12-18): ForImportantUsage の問い合わせは 1 回 約 15 ms(素の値は 0.04 ms、サンドボックスの外の実測)で、1 つの口にまとめると読み取り専用か・上限・取り外しだけを見る所(タグの編集・戻す・下調べの 3 か所・取り外し)まで毎回払っていた**段 6 の見直し(2026-12-18、依頼者「よい」)**: クローンで複製できるか(`supportsCloning` ―― `volumeSupportsFileCloning`)を `VolumeDetails` の欄に足す。読むのは、窓口の外へ出る下調べ `FileOperationPreflight.willBeCloned`(今は resourceValues を直に読む) |
| volumeIdentifier | `func volumeIdentifier(of url: URL) -> String?`(**段 2 では `VolumeTable` のメソッド**。今の `MountTable.volumeIdentifier` と同じ値 ―― 止まりえないボリュームは UUID、そうでないボリュームは「mount:」とマウント元のハッシュ。同定の記録 `mountVolume` と照らす値。UUID を読むのでブロックする ―― 取っ手のメソッドにするのは、項目の情報の読み方を取っ手へ移す段 4(表 7)) |
| makeArchiveReader | **段 6 の見直し(2026-12-18、依頼者「よい」)**: 書庫の共通部品(`Services/Archives/` ―― 表 1 の 13)の入口。`makeArchiveReader(kind:url:stagesWholeFile:)`(今のまま)・`ArchiveExtractor`・`ZipCompressor` をそこへ置く。中身は今の書庫ごとの読み手(zip の `CentralDirectoryZipReader`・rar・7z・入れ子)・展開の計画 `ArchiveExtractionPlan`・圧縮。ファイルへは窓口の `openForReading`・`frameworkURL`・`synchronize`・作業フォルダ `WorkFolder` だけで触る |
| hasTrash | (段 6 の見直しの前の文: 窓口の外へは見せない)今の `TrashAvailability.hasTrash` と同じ決まり**段 6 の見直し(2026-12-18、依頼者「よい」)**: 窓口に残す(ボリュームの事実)。読むのは利用者の項目の操作の `FileItems` と `canTrash` だけ(窓口の外の部品からの口になる) |
| canTrash | `func canTrash(_ items: [URL]) async -> Bool`(`FileItems` のメソッド。ゴミ箱へ送れるか ―― 「ゴミ箱に入れる」で、ゴミ箱が無いので完全に削除すると尋ねるか、衝突の確認で「置き換えると元はすぐ消える」と書くかを機能が決める材料。今 `FileBrowserOperations.hasTrash` と `FileOperationEnvironment.hasTrash` の 2 つに分かれた差し替え口を、`FileItems` のテストの口 1 つにする ―― テストでゴミ箱を無しにすると、確認の文と実際の動きが同じ答えになる) |
| volumes | `static func volumes() -> VolumeTable`(取っ手を要らない ―― マウントの表 `getmntinfo(MNT_NOWAIT)` だけで決まる。今の `MountTable.current()` の値)。`VolumeTable`: `Sendable, Equatable` の値で、1 回の走査・判定の間は同じ値を使い回す(今の `mounts:` の引数と同じ ―― 項目ごとに読み直さない)。メソッド: `volume(containing:) -> VolumeInfo?`・`areOnSameVolume(_:_:)`(ドラッグ&ドロップで移すか写すか)・`isOnDisconnectedVolume(_:)`(今の `isOnAnUnmountedVolume`)・`isMountPoint(_:)`(今の `isMounted`)・`containsMountPoint(atOrUnder:)`・`browsable`(一覧に並べる顔ぶれ ―― `isHiddenFromBrowsing` で絞る。今のサイドパネルの `mountedVolumeURLs(options: .skipHiddenVolumes)` もこれに揃える(表 2 の 10))。パスの揃え方と包み(今 `MountTable` にある `normalized`・`path(_:isAtOrUnder:)`・`path(_:isAtOrUnderAnyOf:)`・`volumeRoot(of:)` ―― 78 か所、マウントの表を使わない文字列だけの処理)は、パスを揃えて比べる共通の手順として同定の窓口 `Services/Identity/` の `PlaceKey` の文字列の関数へ移す(答えは今と同じ。大文字小文字・正規化を畳む `PlaceKey` の比べ方には変えない) |
| VolumeInfo | `struct VolumeInfo: Sendable, Equatable { rootPath: String; root: URL; name: String?; isHiddenFromBrowsing: Bool; location: VolumeLocation; server: String?; traits: VolumeTraits }`(マウントの表だけで決まる欄 ―― `isHiddenFromBrowsing` は今の MNT_DONTBROWSE ―― と、窓口がメインの外で読んで持つ表示名 `name` ―― 読む前は nil。表 2 の 4)。`rootPath` は今 `mountPoint` を文字列で比べている所のため。`isConnected` は段 2 で読む所が無かったので置かない(繋がっていないかは `isOnDisconnectedVolume`)。`VolumeLocation` は利用者に見せる区分 `.thisMac`・`.network` だけ(画面の文言「ネットワークボリューム」で説明している決まり ―― 自動リネームの対象の 3 か所 ―― とゴミ箱の有無が使う。タグの編集は読み込み層の `isOnNetworkVolume` のまま、段 4)。`server` は共有のホスト(今 smbfs のマウント元から取っているもの。取れない種類では nil)。ファイルシステムの種類の名前は見せない。作り物の表は `VolumeTable(mounts: [VolumeTable.Mount], names:)`(テスト) |
| VolumeTraits | `struct VolumeTraits: Sendable { var mayStall: Bool; var maxNameLength: Int?; var trustsModificationDate: Bool; var tracksStatusChange: Bool }`(種類との対応は窓口の中の 1 つの表。分からないときの答えは今と同じ ―― `mayStall` は false(今の `isRemote`)、`trustsModificationDate` は false(今の `isLocal`)) |
| handOff | `@discardableResult func handOff(releaseAfter delay: Duration = AccessScope.handOffDelay) -> Task<Void, Never>?`(`AccessScope` のメソッド。今の `SecurityScopedHandoff.begin`。何も開けていなければ nil ―― 今の `begin` と同じく、閉じる Task を作らない) |
| unmount | `static func unmount(_ root: URL) async throws`(今の `VolumeUnmounting.unmount` の `FileManager.unmountVolume` の 1 行を移した。呼ぶ所が持つのは一覧の項目の URL。読み込み層の記述子を手放させるのは読み込み層の吸収と一緒に段 4) |
| volumeChanges | `static func volumeChanges(_ kinds: Set<VolumeChange> = [.mounted, .unmounted]) -> AnyPublisher<VolumeChange, Never>`(マウント・取り外し・改名。**メインで届く**。購読は窓口に 1 つ ―― `VolumeNotices`、テストは知らせの中心を差し替えた自分のものを作る ―― で、知らせのたびに表示名をメインの外で読み直し、読んだ名前が変わったら `.renamed` を流す。**流す前には待たない**: 表示名を読むのは応答しない共有で 30 秒止まりうるので、待つと全部の購読が遅れる ―― 計画の時点の「流す前に読み直す」は段 2 で取りやめた。AsyncStream ではなく Combine にしたのは、今の購読 15 か所が Combine の組み合わせと addObserver で、どれも知らせの中身を読まず、`sink` へ写すだけで済むため。種類で絞るのは、改名まで聞くのが今 2 か所(ファイルブラウザ・ツリー)、付けただけを聞くのが今 3 か所だから) |
| prepareAtLaunch | `static func prepareAtLaunch() async`(**段 2 ではボリュームの表示名の読み込みと知らせの購読の開始だけ**。一時の場所の片付けは一時の場所を移す段 5)(起動の後にメインの外で 1 回: 前の起動の一時の場所の片付け ―― 今の `TemporaryFileStore.removeStaleSessionDirectories` ―― と、ボリュームの表示名の読み込み)。`static func isTemporaryItem(_ url: URL) -> Bool`(パスだけで、窓口の一時の場所の中か ―― 今の `MangaBook.isTemporaryCopy` が `TemporaryFileStore.sessionDirectory` で見ていること)。`func temporaryUsage() -> TemporaryUsage`(取っ手のメソッド。この起動の一時の場所の大きさと、前の起動の残り ―― 今 `StorageUsageScanner` が一時の場所の中を自分で数え、`isStaleEntry` で判定していること) |
| watch | `static func makeFolderWatch(onEvents: @escaping @Sendable ([FolderEvent]) -> Void) -> FolderWatch` と `FolderWatch` の `func watch(_ paths: Set<String>, startingAt: WatchPosition? = nil) async` と `static func currentWatchPosition() -> WatchPosition`(`WatchPosition`: 中身を見せない値。今 `AutoRenameService` が `FSEventsGetCurrentEventId()` を直に呼び `FSEventStreamEventId` を持つ 2 か所はこれに替える ―― 機能は FSEvents の型を持たない)(今の `FolderChangeWatcher` の口をそのまま: 作るのは async ―― `FSEventStreamCreate` は 30 秒止まりうる ―― 、見張るパスを入れ替えるときは止めた時点の ID を次の起点にする、初回の起点を受ける、世代で古い作りかけを捨てる、FSEvents のフラグと間隔は今の 1 通り)。1 つの項目への書き込みの見張り(今の Debug の制御口がフォルダ inbox を O_EVTONLY の vnode で見張っているもの)は `func watchForWrites(_ url: URL, onWrite: @escaping @Sendable () -> Void) -> FolderWatch`(取っ手のメソッド ―― 項目を開くので)。`FolderWatch` は解放で止まる。**見張りはボリュームの種類を問わず張る**(作るのは今と同じく async で、応答しない共有で 30 秒止まっても待たない)。今ファイルブラウザだけがネットワーク上のフォルダを見張らず(FileBrowserState.swift:1663)、自動登録フォルダは見張っている(CollectionAutoFolderScanner.swift:176–184)のを、自動登録フォルダの形に揃える(表 2 の 13)。置き場をほかのプログラムと取り決めたフォルダは `FileSystem.agreedFolder(at: URL) -> WorkFolder` で受け取り、その中だけで作る・読む・書く・消す(今使うのは Debug の制御口だけ ―― `QOO_DEBUG_CONTROL_DIR` か一時フォルダの `qooViewer-debug-control`。表 7)) |
| ItemFacts.mountVolume | `static func mountVolume(of url: URL, access: borrowing FileAccess) -> String?`(同定の窓口 B `Services/Identity/ItemFacts.swift`。項目の記録の `mountVolume` に置くボリュームの同定 ―― `VolumeTable.volumeIdentifier`。**段 6 の照合(2026-12-18、依頼者「A」)**: 同期フォルダ(`CollectionStore.scheduleExistenceRefresh`)と自動リネームの対象フォルダ(`AutoRenameService.anchors`)が、それぞれファイルシステムの窓口から直に読んでいたのを寄せた。台帳の処置の表の対象(表 1 の 8 の最後の文)を広げて見つけた) |
| ItemStatus.isOnRecordedVolume | `static func isOnRecordedVolume(_ path: String, recordedVolumeUUIDs: Set<String>, mounts: VolumeTable, seen: inout [String: String?], access: borrowing FileAccess) -> Bool`(同定の窓口 C。外付けのボリュームの根の下のパスが、いま記録したボリュームの上か。**段 6 の照合(2026-12-18、依頼者「A」)**: 本でないフォルダの保存データを消す前の照合 `NonBookFolderSweeper.sweep` から移した。答えは前と同じ) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 実行の場 | `FileIO.perform` 312 か所(3 つの版)・`performInCacheLanes` 11・`withDeadline` 41・`DocumentFolder.onMainThread` 8(例外の全削除 2・表 2 の 6 の 6)・ローカルだけメインで確かめる 3(表 2 の 3〜5)・ボリュームを問わずメインで触る 2(表 2 の 2)・協調スレッドプールの `Task.detached` で I/O をするもの(段 1 で確定)。withDeadline は 41 か所のうちファイルに触らない async の仕事(ページの絵・ほかのタスク・メインアクター・ゴミ箱)を待つ所がある | 取っ手を借用で渡す run(実行先は触る先の意味 Reach で決める)と onCurrentThread、待つ期限は今の withDeadline のまま・同期の口を持たず口ごとに async で実行の場へ載せる・withDeadline を run の引数にまとめる | 1・1・2 | 取っ手を借用で渡す run(実行先は触る先の意味 Reach で決める)と onCurrentThread、待つ期限は今の withDeadline のまま | 2・3・4・5・6・7 |
| 項目の情報 | resourceValues 72 関数・lstat 31・stat 6・fileExists 49(リンクを辿る)・attributesOfItem 3・access 6・fstat 3。失敗の写し方は errno・NSError・Bool の 3 通り。隠し項目は resourceValues では点で始まる名前と UF_HIDDEN、パッケージは登録された種類まで見る ―― lstat だけでは同じ答えにならない | 窓口の info(欄ごとに今と同じ API、リンクを辿るかを引数で)・いつも lstat で読む・いつも resourceValues で読む | 0・55・31 | 窓口の info(欄ごとに今と同じ API、リンクを辿るかを引数で) | 無し |
| 一覧 | enumerator 20 関数・contentsOfDirectory(at:) 11・contentsOfDirectory(atPath:) 7・opendir/readdir 4(`._*` を落とさないため)。隠し項目・下の階層・パッケージの中の扱いは 3 つのオプションで 26・10・10 関数。子の失敗の扱いが 2 通り(enumerator は飛ばして根だけ投げる、contentsOfDirectory は投げる) | 窓口の list と forEachItem(意味の 5 つのオプションで今の API を選ぶ)・1 つの決まった読み方(enumerator と同じ)・1 つの読み方を readdir で作り直す | 0・22・42 | 窓口の list と forEachItem(意味の 5 つのオプションで今の API を選ぶ) | 無し |
| 読む | Data(contentsOf:) 12 関数(写像あり 4)・FileHandle 6・pread 2・mmap 1・InputStream 1・ネットワーク上は読み込み層(`StagedFileSource`)・CGPDFDocument はネットワーク上だけ提供役経由 | 窓口の read(写像しない)と openForReading(読み込み層を窓口が選ぶ)、写像は文書の窓口が置き場の種類で決める・写像を所ごとに引数で選ぶ・写像を窓口がボリュームで決める | 1・1・13 | 窓口の read(写像しない)と openForReading(読み込み層を窓口が選ぶ)、写像は文書の窓口が置き場の種類で決める | 9・17 |
| 枠組みに URL で読ませる・書かせる | 読む: CGImageSourceCreateWithURL 3・PDFDocument(url:) 2・CGPDFDocument(url) 2・AVURLAsset 2・QLThumbnailGenerator の要求 2 ファイル・NSWorkspace の icon(forFile:) 3 と開けるアプリ 2・書庫のパッケージ 4(ZIPFoundation `.read`・SevenZip・Unrar・入れ子)。書かせる: ZIPFoundation `.create` 3・CGPDFContext 1。ネットワークかを機能が見て避ける所あり(アイコン・開けるアプリ)。ネットワーク上の CGPDFDocument は読み込み層の上の提供役で開き、PDFDocument はそのまま URL で開く | 読み手を受け取れる枠組み(書庫のパッケージ、CGPDF、ImageIO)には openForReading の読み手、受け取れないもの(PDFKit、AVFoundation、QuickLook、NSWorkspace)だけ frameworkURL(元の URL のまま許可を握る)・すべて frameworkURL・止まりうるボリュームでは手元の写しの URL を渡す | 1・1・2 | 読み手を受け取れる枠組み(書庫のパッケージ、CGPDF、ImageIO)には openForReading の読み手、受け取れないもの(PDFKit、AVFoundation、QuickLook、NSWorkspace)だけ frameworkURL(元の URL のまま許可を握る) | 17 |
| 暗黙にファイルへ触る URL の作り方 | 向き無しの URL(fileURLWithPath:) 22 関数(項目ごとに lstat)・resolvingSymlinksInPath 1・url(for:in:appropriateFor:create:) 2(作業のフォルダを作る) | 窓口の fileURL と info、作業のフォルダは temporaryFile の forPlacing・今の API のまま取っ手の中だけで呼ぶ | 0・0 | 窓口の fileURL と info、作業のフォルダは temporaryFile の forPlacing | 無し |
| 書く | Data.write 7 関数(atomic あり・なし)・FileHandle 7・createFile 4・pwrite/ftruncate/fsync 1・CGPDFContext の URL 1 | 窓口の write と openForWriting(書き先は一時の場所と作業フォルダ、利用者の場所へは place)・すべて Data.write で選んだ場所へ直に | 1・13 | 窓口の write と openForWriting(書き先は一時の場所と作業フォルダ、利用者の場所へは place) | 14 |
| 写す・ゴミ箱(作る・移す・消すは下の組で数える) | copyItem 1・copyfile 1、trashItem 1(置き換えの退避を同期に)・NSWorkspace.recycle 1(利用者の「ゴミ箱に入れる」。非同期・期限つき)・ゴミ箱の有無 1(`hasTrash` を 4 か所から) | 窓口の copy(写し方は 1 通り)、trash、trashNow・写し方を引数で選ぶ・FileManager の 1 つずつの API に揃える | 0・0・5 | 窓口の copy(写し方は 1 通り)、trash、trashNow | 無し |
| 名前の変更と 1 つの移動 | `FileOperationService.rename`(rename(2)・大文字小文字と正規化だけの変更・ロックを外す)・`exclusiveRename`(renamex_np の RENAME_EXCL)・`renameCheckingDestinationFirst`(RENAME_EXCL が使えない exFAT など)・`FileCopyEngine.renameLiftingProtection`・moveItem 3(Documents.move・ゴミ箱から戻す・代わりのゴミ箱)。Darwin.rename は置き換える(大文字小文字だけの変更に使う)、RENAME_EXCL は置き換えない、moveItem は別のボリュームなら写して消す | 窓口の move(置き換え方を 3 通りの引数で、moveItem だった所の別のボリュームへの扱いも今のまま、ロックは引数で求めたときだけ)と、利用者の項目の rename・すべて RENAME_EXCL に揃える・すべて moveItem に揃える | 0・3・4 | 窓口の move(置き換え方を 3 通りの引数で、moveItem だった所の別のボリュームへの扱いも今のまま、ロックは引数で求めたときだけ)と、利用者の項目の rename | 無し |
| フォルダの作成 | `FileOperationService.createDirectory`(中間を作らない・あれば失敗・変化を知らせる)・createDirectory(withIntermediateDirectories) 5(コンテナ・一時の場所・読み込み層・Debug の制御口)・mkdir 3(書庫の取り出し 2・フォルダの併合 1)。mkdir の権限は 0o700(作業の隠しフォルダ 2)と 0o755(書庫の取り出し) | 窓口の createFolder(中間を作るか、あれば失敗かを引数で。作業の隠しフォルダの権限は窓口の中)と、利用者の項目の createFolder・権限も機能が引数で選ぶ・いつも中間も作り、あっても成功し、権限は既定 | 0・0・6 | 窓口の createFolder(中間を作るか、あれば失敗かを引数で。作業の隠しフォルダの権限は窓口の中)と、利用者の項目の createFolder | 無し |
| 書き上げたファイルを置く | `placeExportedFile`(moveItem か replaceItemAt)・`ShelfCoverArchive.write`(同じ形を自前で)・書庫の取り出しの一時ファイル 4(createFile)。表紙の書き出しは置いたことを知らせない(表 2 の 8) | 窓口の place と write・すべて Data.write の原子的な書き込みに揃える(中身を全部メモリへ載せる) | 1・2 | 窓口の place と write | 8 |
| 消す | 一時的な失敗を吸収する消し方 2(`removeAbsorbingTransientFailure`・`removeEntryAbsorbingTransientFailure` ―― SMB の .DS_Store などの追い越し)・書きかけを消す `removePartialWrite`・素の removeItem 約 25 関数(作業ファイル・コンテナ)・unlink 3・rmdir 6 | 窓口の remove、吸収は利用者の項目の FileItems の中だけ(今と同じ)・窓口の remove がどの呼び出しでも一時的な失敗を吸収する | 0・1 | 窓口の remove、吸収は利用者の項目の FileItems の中だけ(今と同じ) | 無し |
| ロック(変更不可の印) | `FileOperationService` の isLocked・setLocked・liftWriteProtection・lockedItems・`FileCopyEngine` の置くときに外して戻す・書庫の取り出しの chmod。lchflags は辿らない、chmod と setAttributes は辿る | 窓口の setInfo(項目そのものかリンクの先かを意味の引数で)と info の flags、利用者の項目の操作の unlockingLocked・setInfo はいつもリンクを辿らない・ロックされた項目はいつも断る | 0・1・3 | 窓口の setInfo(項目そのものかリンクの先かを意味の引数で)と info の flags、利用者の項目の操作の unlockingLocked | 無し |
| リンクとエイリアス | destinationOfSymbolicLink 3・readlink(同定の `resolvingLinks`)・isAliasFile と解決 3。エイリアスの解決のオプションが 2 通り(利用者が開くときは .withoutUI だけ、裏では .withoutMounting も) | 窓口の linkTarget、makeLink、resolveAlias(解決のオプションを目的の引数で)・resolveAlias のオプションを 1 つにする・リンクとエイリアスを区別しない 1 つの resolve | 0・1・3 | 窓口の linkTarget、makeLink、resolveAlias(解決のオプションを目的の引数で) | 無し |
| 拡張属性とタグ | getxattr 2・setxattr 1・tagNames(FinderTagStore)・ページの画素の xattr 4・自動リネームの xattr 3・写しの xattr(copyfile の中)。FinderTagStore は getxattr で読み、拒否・未対応・壊れた・そのほかを分け、FinderInfo から色を取る | 窓口の extendedAttribute、setExtendedAttribute(意味の ItemProblem を返す)と setInfo のタグの名前、タグの決まり(色と書いた後の読み直し)は機能の FinderTagStore のまま・タグの口を窓口に置いて名前の配列だけを返す・タグも拡張属性の口で読み書きする(com.apple.metadata:_kMDItemUserTags を窓口が解く) | 0・3・1 | 窓口の extendedAttribute、setExtendedAttribute(意味の ItemProblem を返す)と setInfo のタグの名前、タグの決まり(色と書いた後の読み直し)は機能の FinderTagStore のまま | 無し |
| 許可 | start/stop を同じ関数で組にする 37 関数・別の関数で開いて閉じる持ち主 5(14 関数)・`SecurityScopedHandoff`・ブックマークの作成 4 と解決 4(`BookmarkResolution` を通らない解決を含む)。BookmarkResolution を通らない解決は、ItemStatus の失敗の理由を知るための解決(スコープ無し)と自動リネームの古い記録の移し替え | 窓口の beginAccess(解放で閉じる値)と bookmark(作り方 2 通り)、resolveBookmark(目的 3 通り、失敗は意味の 3 通り)・失敗の NSError をそのまま返す・解決の目的を今の BookmarkResolution の 2 通りだけにする | 0・0・2 | 窓口の beginAccess(解放で閉じる値)と bookmark(作り方 2 通り)、resolveBookmark(目的 3 通り、失敗は意味の 3 通り) | 無し |
| ボリューム | `MountTable` 388 呼び出し・volume の resourceValues 13 関数・statfs 2・mountedVolumeURLs 1・didMount/didUnmount/didRenameVolume の購読 15 か所・unmountVolume 1。名前は volumeName と volumeLocalizedName、空き容量は volumeAvailableCapacity と volumeAvailableCapacityForImportantUsage を所ごとに使い分けている | 窓口の volume、volumes(一覧の顔ぶれは isHiddenFromBrowsing)、volumeChanges、unmount と、表示名と空き容量を 1 つずつにした volumeDetails・表示名を volumeName、空き容量を volumeAvailableCapacity、一覧を skipHiddenVolumes に揃える・知らせを持たず、画面が前に出たときに volumes を読み直す | 3・7・15 | 窓口の volume、volumes(一覧の顔ぶれは isHiddenFromBrowsing)、volumeChanges、unmount と、表示名と空き容量を 1 つずつにした volumeDetails | 10・11・12 |
| ボリュームの種類の分岐 | `isRemote`・`isLocal`・`isOnAnUnmountedVolume` と組み合わせ 30 関数(読んだ意味: 触ると止まりうるので裏・メインで触らない 24、通過コマの絵を短く取る 1、サムネイルの同時数 1、見張りを張らない 2、利用者への文言と決まり 3、変更日時を信じる 1、ゴミ箱 1)・`fileSystemType` の名前 3(smbfs の名前の長さ・msdos/exfat の状態変更日時・smbfs のホスト)・`NetworkVolumeReading.isOnNetworkVolume` と `leadsToNetworkVolume`(リンクを辿ってから) | 窓口の VolumeTraits と利用者に見せる区分・ネットワークかの Bool を見せる | 0・0 | 窓口の VolumeTraits と利用者に見せる区分 | 無し |
| 見張り | `FolderChangeWatcher` 1 つ(3 つの init)を 4 ファイルが使う・Debug の制御口だけ `makeFileSystemObjectSource` で 1 ファイルを見張る | 窓口の watch(フォルダの FSEvents と 1 つの項目の vnode の 2 通り。ボリュームを問わず張る)・ネットワークでは張らない(ファイルブラウザの形)・見張りを持たず、一覧の読み直しの間隔で変化を拾う | 1・1・4 | 窓口の watch(フォルダの FSEvents と 1 つの項目の vnode の 2 通り。ボリュームを問わず張る) | 13 |
| 一時の場所 | `TemporaryFileStore`(セッションのフォルダ)・`FileManager.temporaryDirectory` を直に使う 6 ファイル・itemReplacementDirectory 1・読み込み層の写し・書庫の一時ファイル 4。出力先の隣の作業の項目は名前の頭が 6 通りで、ファイルとフォルダ(0o700)がある | 窓口の temporaryFile(寿命の意味だけを機能が選び、置き場と名前は窓口が許可の形で決める)・すべてセッションのフォルダへ | 0・4 | 窓口の temporaryFile(寿命の意味だけを機能が選び、置き場と名前は窓口が許可の形で決める) | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/FileSystem/FileSystem.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileSystem.swift | run |
| qooViewer/Services/FileSystem/FileSystem.swift | onCurrentThread |
| qooViewer/Services/FileSystem/FileSystem.swift | fileURL |
| qooViewer/Services/FileSystem/FileAccess.swift | withoutDownloading |
| qooViewer/Services/FileSystem/Volumes.swift | volumeDetails |
| qooViewer/Services/FileSystem/Volumes.swift | hasTrash |
| qooViewer/Services/FileSystem/FileAccess.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileAccess.swift | info |
| qooViewer/Services/FileSystem/FileAccess.swift | setInfo |
| qooViewer/Services/FileSystem/FileAccess.swift | list |
| qooViewer/Services/FileSystem/FileAccess.swift | forEachItem |
| qooViewer/Services/FileSystem/ReadableFile.swift | read |
| qooViewer/Services/FileSystem/ReadableFile.swift | openForReading |
| qooViewer/Services/FileSystem/ReadableFile.swift | ReadableFile |
| qooViewer/Services/ArchiveReading.swift | makeArchiveReader |
| qooViewer/Services/PDFDocumentOpening.swift | openPDFDocument |
| qooViewer/Services/ImageDecoder.swift | headerInfo |
| qooViewer/Services/ImageDecoder.swift | decode |
| qooViewer/Services/SevenZipArchiveReader.swift | init |
| qooViewer/Services/RarArchiveReader.swift | init |
| qooViewer/Services/FileOperations/ZipCompressor.swift | verifyWrittenArchive |
| qooViewer/Services/PDFCatalogAugmenter.swift | verify |
| qooViewer/Services/FileSystem/Access.swift | frameworkURL |
| qooViewer/Services/FileSystem/FileAccess.swift | write |
| qooViewer/Services/FileSystem/FileAccess.swift | openForWriting |
| qooViewer/Services/FileSystem/FileAccess.swift | createFolder |
| qooViewer/Services/FileSystem/FileAccess.swift | move |
| qooViewer/Services/FileSystem/FileAccess.swift | copy |
| qooViewer/Services/FileSystem/FileAccess.swift | remove |
| qooViewer/Services/FileSystem/FileSystem.swift | trash |
| qooViewer/Services/FileSystem/FileSystem.swift | TrashResult |
| qooViewer/Services/FileSystem/FileAccess.swift | linkTarget |
| qooViewer/Services/FileSystem/Access.swift | resolveAlias |
| qooViewer/Services/FileSystem/FileAccess.swift | extendedAttribute |
| qooViewer/Services/FileSystem/FileAccess.swift | setExtendedAttribute |
| qooViewer/Services/FileSystem/Volumes.swift | volumeIdentifier |
| qooViewer/Services/FileSystem/FileSystem.swift | submit |
| qooViewer/Services/FileSystem/FileSystem.swift | withDeadline |
| qooViewer/Services/FileSystem/Access.swift | aliasRecordedPath |
| qooViewer/Services/FileSystem/Watch.swift | makeFolderWatch |
| qooViewer/Services/FileSystem/Watch.swift | watchForWrites |
| qooViewer/Services/FileSystem/Watch.swift | currentWatchPosition |
| qooViewer/Services/FileSystem/FileAccess.swift | temporaryFile |
| qooViewer/Services/FileSystem/ItemInfo.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileItems.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileItems.swift | transfer |
| qooViewer/Services/FileSystem/FileItems.swift | rename |
| qooViewer/Services/FileSystem/FileItems.swift | createFolder |
| qooViewer/Services/FileSystem/FileItems.swift | makeAliases |
| qooViewer/Services/FileSystem/FileItems.swift | moveToTrash |
| qooViewer/Services/FileSystem/FileItems.swift | restoreFromTrash |
| qooViewer/Services/FileSystem/FileItems.swift | deletePermanently |
| qooViewer/Services/FileSystem/FileItems.swift | place |
| qooViewer/Services/FileSystem/FileItems.swift | compress |
| qooViewer/Services/FileSystem/FileItems.swift | extract |
| qooViewer/Services/FileSystem/FileItems.swift | recoverAtLaunch |
| qooViewer/Services/FileSystem/Listing.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/ReadableFile.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/WritableFile.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/Access.swift | bookmark |
| qooViewer/Services/FileSystem/Access.swift | resolveBookmark |
| qooViewer/Services/FileSystem/Access.swift | beginAccess |
| qooViewer/Services/FileSystem/Access.swift | AccessScope |
| qooViewer/Services/FileSystem/Access.swift | handOff |
| qooViewer/Services/FileSystem/Access.swift | ResolvedBookmark |
| qooViewer/Services/FileSystem/Volumes.swift | VolumeInfo |
| qooViewer/Services/FileSystem/Volumes.swift | VolumeChange |
| qooViewer/Services/FileSystem/Volumes.swift | volume |
| qooViewer/Services/FileSystem/Volumes.swift | volumes |
| qooViewer/Services/FileSystem/Volumes.swift | unmount |
| qooViewer/Services/FileSystem/Volumes.swift | volumeChanges |
| qooViewer/Services/FileSystem/VolumeTraits.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/Watch.swift | watch |
| qooViewer/Services/FileSystem/Watch.swift | FolderWatch |
| qooViewer/Services/FileSystem/WorkFolder.swift | WorkFolder |
| qooViewer/Services/FileSystem/WorkFolder.swift | agreedFolder |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/WorkFolder.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/WorkFolder.swift | close |
| qooViewer/Services/FileSystem/WorkFolder.swift | create |
| qooViewer/Services/FileSystem/WorkFolder.swift | createFolder |
| qooViewer/Services/FileSystem/WorkFolder.swift | entryNames |
| qooViewer/Services/FileSystem/WorkFolder.swift | frameworkURL |
| qooViewer/Services/FileSystem/WorkFolder.swift | handle |
| qooViewer/Services/FileSystem/WorkFolder.swift | init |
| qooViewer/Services/FileSystem/WorkFolder.swift | length |
| qooViewer/Services/FileSystem/WorkFolder.swift | location |
| qooViewer/Services/FileSystem/WorkFolder.swift | makeWorkFolder |
| qooViewer/Services/FileSystem/WorkFolder.swift | openForWriting |
| qooViewer/Services/FileSystem/WorkFolder.swift | prefix |
| qooViewer/Services/FileSystem/WorkFolder.swift | read |
| qooViewer/Services/FileSystem/WorkFolder.swift | remove |
| qooViewer/Services/FileSystem/WorkFolder.swift | removeIfEmpty |
| qooViewer/Services/FileSystem/WorkFolder.swift | setPermissions |
| qooViewer/Services/FileSystem/WorkFolder.swift | truncate |
| qooViewer/Services/FileSystem/WorkFolder.swift | url |
| qooViewer/Services/FileSystem/WorkFolder.swift | write |
| qooViewer/Services/FileSystem/Writing.swift | copy |
| qooViewer/Services/FileSystem/Writing.swift | createFolder |
| qooViewer/Services/FileSystem/Writing.swift | finderTagNames |
| qooViewer/Services/FileSystem/Writing.swift | init |
| qooViewer/Services/FileSystem/Writing.swift | modified |
| qooViewer/Services/FileSystem/Writing.swift | move |
| qooViewer/Services/FileSystem/Writing.swift | remove |
| qooViewer/Services/FileSystem/Writing.swift | setInfo |
| qooViewer/Services/FileSystem/Writing.swift | url |
| qooViewer/Services/FileSystem/Writing.swift | write |
| qooViewer/Services/FileSystem/FileAccess.swift | frameworkURL(writingTo:) |
| qooViewer/Services/FileSystem/Execution.swift | Urgency |
| qooViewer/Services/FileSystem/Volumes.swift | VolumeTable |
| qooViewer/Services/FileSystem/Volumes.swift | prepareAtLaunch |
| qooViewer/Services/FileSystem/Access.swift | bookmarkRecordedPath |
| qooViewer/Services/FileSystem/FileItems.swift | canTrash |
| qooViewer/Services/FileSystem/FileAccess.swift | WriteTarget |
| qooViewer/Services/Identity/PlaceKey.swift | path(_:isAtOrUnder:) |
| qooViewer/Services/FileSystem/Watch.swift | FolderEvent |
| scripts/ledger/check.py | (ファイルの先頭) |
| scripts/ledger/identity.py | (ファイルの先頭) |
| qooViewerTests/FileSystem/FileAccessTests.swift | 新しいテスト |
| qooViewerTests/FileSystem/VolumeTraitsTests.swift | 新しいテスト |
| qooViewer/Models/BookSequence.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateCorpus |
| qooViewer/Services/Persistence/BookListMigration.swift | migrateIfNeeded |
| qooViewer/Services/Persistence/BookListMigration.swift | coverRedoKey |
| qooViewer/Services/Persistence/Recording.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Services/Persistence/Records.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Services/StackNest/StackNestRequestGate.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Views/BookLoadingOverlay.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Views/DelayedProgressIndicator.swift | (コメントの FileIO を FileSystem へ) |
| qooViewer/Views/PendingBookOpens.swift | (コメントの FileIO を FileSystem へ) |
| qooViewerTests/BookListRowsTests.swift | corpus の移行を migrateCorpus で待つ(async に) |
| qooViewerTests/CollectionCoverExtractorTests.swift | 分離の移行を waitUntilPrepared で待つ |
| qooViewerTests/CollectionStageFiveTimingTests.swift | 規則のストアを MetadataRulesStore.loaded で作る |
| qooViewerTests/DocumentsTimingTests.swift | (コメントの FileIO を FileSystem へ) |
| qooViewerTests/FileOperations/FileSystemRunTests.swift | FileIOTests を移し、submitRunsWithoutWaiting・onCurrentThreadCallers を足す |
| qooViewerTests/FileOperations/LaunchAndTerminationFileWorkTests.swift | launchDocumentsLoadOffMain・terminationCleanupOffMain(表 6 の 6・7) |
| qooViewerTests/FileSystemTimingTests.swift | 段 1 の前後の計測(表 1 の 10。-only-testing で流す) |
| qooViewerTests/MetadataDraftStoreTests.swift | 移行を async の migrate で待つ |
| qooViewerTests/MetadataRulesStoreTests.swift | 読み終えてから確かめる(MetadataRulesStore.loaded・eventuallyHereAwaiting) |
| qooViewerTests/MetadataWorkspaceTests.swift | 規則のストアを MetadataRulesStore.loaded で作る |
| qooViewerTests/PageLoaderTests.swift | (コメントの FileIO を FileSystem へ) |
| qooViewerTests/RecentFilesAndAccessTests.swift | corpus の移行を migrateCorpus で待つ(async に) |
| qooViewerTests/RecordsFaultTests.swift | corpus の移行を migrateCorpus で待つ(async に) |
| qooViewerTests/ShelfCoverSeparationTests.swift | 分離の移行を waitUntilPrepared で待つ |
| qooViewerTests/Support/Eventually.swift | eventuallyHereAwaiting |
| qooViewerTests/Support/InMemoryLibrary.swift | MetadataRulesStore.loaded |
| qooViewer/App/AppStores.swift | didSweepLibraryOrphans |
| qooViewer/App/AppStores.swift | sweepLibraryOrphansIfNeeded |
| qooViewer/App/QooViewerApp.swift | cleanUpAtTermination |
| qooViewer/App/QooViewerApp.swift | confirmOpeningNewerStoreIfNeeded |
| qooViewer/App/QooViewerApp.swift | finish |
| qooViewer/App/QooViewerApp.swift | init |
| qooViewer/App/QooViewerApp.swift | modelContainer |
| qooViewer/App/QooViewerApp.swift | performPendingStoreResetIfNeeded |
| qooViewer/App/QooViewerApp.swift | removeFiles |
| qooViewer/App/QooViewerApp.swift | terminationCleanupLimit |
| qooViewer/Services/BookPageListCache.swift | makeDefaultFolder |
| qooViewer/Services/BookPageListCache.swift | write |
| qooViewer/Services/CollectionCoverExtractor.swift | cancelAll |
| qooViewer/Services/CollectionCoverExtractor.swift | cancellationCount |
| qooViewer/Services/CollectionCoverExtractor.swift | finishPreparing |
| qooViewer/Services/CollectionCoverExtractor.swift | handleLayoutChange |
| qooViewer/Services/CollectionCoverExtractor.swift | migrateShelfCoverSeparation |
| qooViewer/Services/CollectionCoverExtractor.swift | migrateShelfCoverSeparationIfNeeded |
| qooViewer/Services/CollectionCoverExtractor.swift | preparation |
| qooViewer/Services/CollectionCoverExtractor.swift | prepareIfNeeded |
| qooViewer/Services/CollectionCoverExtractor.swift | refill |
| qooViewer/Services/CollectionCoverExtractor.swift | shelfCoverSeparationKey |
| qooViewer/Services/CollectionCoverExtractor.swift | waitUntilIdle |
| qooViewer/Services/CollectionCoverExtractor.swift | waitUntilPrepared |
| qooViewer/Services/FileOperations/FileOperationService.swift | protectedPaths |
| qooViewer/Services/FileSystem/FileSystem.swift | arm |
| qooViewer/Services/FileSystem/FileSystem.swift | attach |
| qooViewer/Services/FileSystem/FileSystem.swift | cancel |
| qooViewer/Services/FileSystem/FileSystem.swift | containerLaneTurn |
| qooViewer/Services/FileSystem/FileSystem.swift | containerLanes |
| qooViewer/Services/FileSystem/FileSystem.swift | enqueue |
| qooViewer/Services/FileSystem/FileSystem.swift | fileIOSeconds |
| qooViewer/Services/FileSystem/FileSystem.swift | init |
| qooViewer/Services/FileSystem/FileSystem.swift | isInsideOnCurrentThreadOnMain |
| qooViewer/Services/FileSystem/FileSystem.swift | isRequested |
| qooViewer/Services/FileSystem/FileSystem.swift | isRequestedInCurrentScope |
| qooViewer/Services/FileSystem/FileSystem.swift | key |
| qooViewer/Services/FileSystem/FileSystem.swift | lock |
| qooViewer/Services/FileSystem/FileSystem.swift | mainThreadAllowance |
| qooViewer/Services/FileSystem/FileSystem.swift | nextContainerLane |
| qooViewer/Services/FileSystem/FileSystem.swift | parent |
| qooViewer/Services/FileSystem/FileSystem.swift | request |
| qooViewer/Services/FileSystem/FileSystem.swift | requested |
| qooViewer/Services/FileSystem/FileSystem.swift | resume |
| qooViewer/Services/FileSystem/FileSystem.swift | timerQueue |
| qooViewer/Services/FileSystem/FileSystem.swift | withScope |
| qooViewer/Services/Identity/ItemFacts.swift | current |
| qooViewer/Services/LibraryImportExportService.swift | apply |
| qooViewer/Services/LibraryImportExportService.swift | buildExportFile |
| qooViewer/Services/NestedArchiveResolver.swift | init |
| qooViewer/Services/Persistence/Documents.swift | mainThreadAllowance |
| qooViewer/Services/Persistence/Documents.swift | onMainThread |
| qooViewer/Services/Persistence/Documents.swift | requireOffMain |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | (ファイルの先頭) |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | init |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | keepUnreadableCopy |
| qooViewer/Services/QooMeta/MetadataDraftStore.swift | readFile |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | applyLoaded |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | dismissStorageIssue |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | init |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | isAppWide |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | load |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | loadOnMain |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | loading |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | readFile |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | recordCopy |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | save |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | savesAfterLoading |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | waitUntilLoaded |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | appWideLoading |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | waitUntilAppWideRulesLoaded |
| qooViewer/Services/BookDiskCaches.swift | (コメント: 既定の置き場を作る所) |
| qooViewer/Services/ThumbnailDiskCache.swift | makeDefaultFolder |
| qooViewer/ViewModels/BookContentsBrowserState.swift | finishReaderWork |
| qooViewer/ViewModels/FileBrowserOperations.swift | backToEditing |
| qooViewer/ViewModels/LayoutStore.swift | booksAwaitingShelfCoverSeparation |
| qooViewer/ViewModels/MetadataCorpusStore.swift | invalidate |
| qooViewer/ViewModels/ViewerViewModel.swift | transitImage |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | body |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | body |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | content |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | store |
| qooViewer/App/AppStores.swift | folderSettingVolumeObservation |
| qooViewer/App/AppStores.swift | releaseResources |
| qooViewer/Models/FileBrowserTreeWatchPlan.swift | resolved |
| qooViewer/Services/AutoRename/AutoRenameService.swift | start |
| qooViewer/Services/CollectionAutoFolderScanner.swift | init |
| qooViewer/Services/CollectionAutoFolderScanner.swift | volumeObservation |
| qooViewer/Services/CollectionAutoFolderScanner.swift | volumeObservers |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | init |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | candidate |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | init |
| qooViewer/Services/FileOperations/FileOperationService.swift | fileSystemsWithoutChangeTime |
| qooViewer/Services/FileOperations/MountTable.swift | (ファイルの先頭) |
| qooViewer/Services/FileOperations/MountTable.swift | areOnSameVolume |
| qooViewer/Services/FileOperations/MountTable.swift | containsMountPoint |
| qooViewer/Services/FileOperations/MountTable.swift | entries |
| qooViewer/Services/FileOperations/MountTable.swift | entry |
| qooViewer/Services/FileOperations/MountTable.swift | hashValueStable |
| qooViewer/Services/FileOperations/MountTable.swift | init |
| qooViewer/Services/FileOperations/MountTable.swift | isLocal |
| qooViewer/Services/FileOperations/MountTable.swift | isMounted |
| qooViewer/Services/FileOperations/MountTable.swift | isOnAnUnmountedVolume |
| qooViewer/Services/FileOperations/MountTable.swift | isRemote |
| qooViewer/Services/FileOperations/MountTable.swift | mountKeys |
| qooViewer/Services/FileOperations/MountTable.swift | normalized |
| qooViewer/Services/FileOperations/MountTable.swift | path |
| qooViewer/Services/FileOperations/MountTable.swift | string |
| qooViewer/Services/FileOperations/MountTable.swift | volumeRoot |
| qooViewer/Services/Identity/PlaceKey.swift | trimmingTrailingSlashes |
| qooViewer/Services/Identity/PlaceKey.swift | volumeRoot |
| qooViewer/Services/NetworkVolumes/NetworkVolumeConnectorClient.swift | host |
| qooViewer/ViewModels/CollectionStore.swift | init |
| qooViewer/ViewModels/CollectionStore.swift | releaseResources |
| qooViewer/ViewModels/CollectionStore.swift | volumeObservation |
| qooViewer/ViewModels/CollectionStore.swift | volumeObservers |
| qooViewer/ViewModels/FileBrowserState.swift | observeSystem |
| qooViewer/ViewModels/FolderAccessStore.swift | volumeObservation |
| qooViewer/ViewModels/FolderAccessStore.swift | volumeObservers |
| qooViewer/ViewModels/MetadataCorpusStore.swift | edit |
| qooViewer/ViewModels/RecentFilesStore.swift | init |
| qooViewer/ViewModels/RecentFilesStore.swift | volumeObservation |
| qooViewer/ViewModels/RecentFilesStore.swift | volumeObservers |
| qooViewer/ViewModels/SidePanelBrowserState.swift | init |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | init |
| qooViewer/Views/FileBrowser/FileBrowserDragAndDrop.swift | mounts |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | nameAttributes |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | init |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | close |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | observeStoreChanges |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | volumeObservation |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | workspaceObservers |
| qooViewer/Services/FileSystem/Volumes.swift | readVolumeNames |
| qooViewer/Services/FileSystem/Volumes.swift | noteNamesChanged |
| qooViewer/Services/FileSystem/Volumes.swift | traits |
| qooViewer/App/QooViewerApp.swift | applicationWillFinishLaunching |
| qooViewer/Models/ItemRecord.swift | mountVolume |
| qooViewer/ViewModels/MetadataGenerator.swift | start |
| qooViewer/ViewModels/MetadataGenerator.swift | stop |
| qooViewer/Views/Welcome/HomeLastBookButton.swift | recheckTriggers |
| qooViewerTests/FileOperations/VolumeTests.swift | 以前の MountTableTests を移して名前を変えた(期待値は同じ)・段 2 の表 6 のテストを足した |
| qooViewerTests/VolumeTimingTests.swift | 段 2 の前後の計測(表 1 の 10。-only-testing で流す) |
| qooViewerTests/NetworkVolumeConnectorTests.swift | マウント元のホストの取り出しを窓口の `VolumeTable.host` で確かめる |
| qooViewerTests/Identity/ItemRecordsTests.swift | 作り物の表の 2 つ目のマウント先を `all[1].rootPath` で読む |
| qooViewer/Views/AccessPermissionsSettingsView.swift | (ファイルの先頭) |
| qooViewer/Views/AccessPermissionsSettingsView.swift | addFolder |
| qooViewer/Models/BookSequence.swift | resolve |
| qooViewer/Services/BookLocationResolver.swift | status |
| qooViewer/Services/BookSourceFacts.swift | recordBookmarkData |
| qooViewer/Services/BookSourceFacts.swift | noteMissingFacts |
| qooViewer/Services/BookmarkResolution.swift | (ファイルの先頭) |
| qooViewer/Services/BookmarkResolution.swift | resolve |
| qooViewer/Services/SecurityScopedHandoff.swift | (ファイルの先頭) |
| qooViewer/Services/SecurityScopedHandoff.swift | releaseDelay |
| qooViewer/ViewModels/AppState.swift | beginAccess |
| qooViewer/ViewModels/AppState.swift | securityScopedBookURLs |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | init |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | securityScope |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | securityScopedURL |
| qooViewer/ViewModels/BookMetadataStore.swift | makeLocator |
| qooViewer/ViewModels/BookSavedDataEraser.swift | evaluate |
| qooViewer/ViewModels/BookSavedDataEraser.swift | evaluateAtRecordedPath |
| qooViewer/ViewModels/BookSavedDataEraser.swift | status |
| qooViewer/ViewModels/CollectionStore.swift | syncFolderStatus |
| qooViewer/ViewModels/CoverOverrideController.swift | init |
| qooViewer/ViewModels/CoverOverrideController.swift | pickerScopedURLByBookID |
| qooViewer/ViewModels/FolderAccessStore.swift | accessedURLsByPath |
| qooViewer/ViewModels/LastActiveBookStore.swift | resolve |
| qooViewer/ViewModels/LibraryCleanupViewModel.swift | evaluateAll |
| qooViewer/ViewModels/SidePanelBrowserState.swift | requestFolderAccess |
| qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift | grantAccess |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | requestAccessToCurrentFolder |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | grantAccess |
| qooViewer/Views/Welcome/CollectionAutoFolderRow.swift | queue |
| qooViewer/Views/Welcome/CollectionItemOpening.swift | location |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | init |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | scope |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | scopedURLs |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | read |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | write |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addFolder |
| qooViewerTests/BookSourceFactsTests.swift | (ファイルの先頭) |
| qooViewerTests/FileOperations/AccessTests.swift | (ファイルの先頭) |
| qooViewerTests/LibraryCleanupTests.swift | (ファイルの先頭) |
| qooViewerTests/LibraryImportTests.swift | (ファイルの先頭) |
| qooViewerTests/MetadataEditorModelTests.swift | (ファイルの先頭) |
| qooViewerTests/Support/FileAccessOnTestThread.swift | (ファイルの先頭) |
| qooViewer/App/DebugControlPort.swift | inboxWatch |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | enter |
| qooViewer/Services/AutoRename/AutoRenameService.swift | watcher |
| qooViewer/Services/CentralDirectoryZipReader.swift | file |
| qooViewer/Services/CentralDirectoryZipReader.swift | fileSize |
| qooViewer/Services/CentralDirectoryZipReader.swift | init |
| qooViewer/Services/CentralDirectoryZipReader.swift | read |
| qooViewer/Services/CentralDirectoryZipReader.swift | source |
| qooViewer/Services/CollectionAutoFolderScanner.swift | watcher |
| qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift | followSymbolicLinks |
| qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift | openingTargetInfo |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | waiting |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | finderInfoAttribute |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | read |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | reading |
| qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift | thumbnail |
| qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift | withoutDownloading |
| qooViewer/Services/FileOperations/FileOperationService.swift | keepingBoth |
| qooViewer/Services/FileOperations/FileOperationService.swift | move |
| qooViewer/Services/FileOperations/FileOperationService.swift | replaceRefusal |
| qooViewer/Services/FileOperations/FileOperationService.swift | resolved |
| qooViewer/Services/FileSystem/Access.swift | handOffDelay |
| qooViewer/Services/FileSystem/FileAccess.swift | init |
| qooViewer/Services/FileSystem/ReadableFile.swift | backgroundChunk |
| qooViewer/Services/FileSystem/ReadableFile.swift | backgroundRunning |
| qooViewer/Services/FileSystem/ReadableFile.swift | backgroundStep |
| qooViewer/Services/FileSystem/ReadableFile.swift | beginBackgroundFill |
| qooViewer/Services/FileSystem/ReadableFile.swift | block |
| qooViewer/Services/FileSystem/ReadableFile.swift | blockSize |
| qooViewer/Services/FileSystem/ReadableFile.swift | cacheDescriptor |
| qooViewer/Services/FileSystem/ReadableFile.swift | cacheFD |
| qooViewer/Services/FileSystem/ReadableFile.swift | cacheURL |
| qooViewer/Services/FileSystem/ReadableFile.swift | closeRemoteIfComplete |
| qooViewer/Services/FileSystem/ReadableFile.swift | data |
| qooViewer/Services/FileSystem/ReadableFile.swift | done |
| qooViewer/Services/FileSystem/ReadableFile.swift | endBackgroundFill |
| qooViewer/Services/FileSystem/ReadableFile.swift | endTreatingAsRemoteForTesting |
| qooViewer/Services/FileSystem/ReadableFile.swift | ensure |
| qooViewer/Services/FileSystem/ReadableFile.swift | errnoCode |
| qooViewer/Services/FileSystem/ReadableFile.swift | expireAllHolds |
| qooViewer/Services/FileSystem/ReadableFile.swift | fd |
| qooViewer/Services/FileSystem/ReadableFile.swift | fetch |
| qooViewer/Services/FileSystem/ReadableFile.swift | fetching |
| qooViewer/Services/FileSystem/ReadableFile.swift | fillRequests |
| qooViewer/Services/FileSystem/ReadableFile.swift | foregroundFetching |
| qooViewer/Services/FileSystem/ReadableFile.swift | foregroundWaiting |
| qooViewer/Services/FileSystem/ReadableFile.swift | fractionComplete |
| qooViewer/Services/FileSystem/ReadableFile.swift | gracePeriod |
| qooViewer/Services/FileSystem/ReadableFile.swift | hasForegroundRead |
| qooViewer/Services/FileSystem/ReadableFile.swift | hasFreeSpaceForFill |
| qooViewer/Services/FileSystem/ReadableFile.swift | hasRoomForStaging |
| qooViewer/Services/FileSystem/ReadableFile.swift | holds |
| qooViewer/Services/FileSystem/ReadableFile.swift | idleGap |
| qooViewer/Services/FileSystem/ReadableFile.swift | init |
| qooViewer/Services/FileSystem/ReadableFile.swift | isComplete |
| qooViewer/Services/FileSystem/ReadableFile.swift | isOnNetworkVolume |
| qooViewer/Services/FileSystem/ReadableFile.swift | isTreatedAsRemoteForTesting |
| qooViewer/Services/FileSystem/ReadableFile.swift | key |
| qooViewer/Services/FileSystem/ReadableFile.swift | lastForegroundEnd |
| qooViewer/Services/FileSystem/ReadableFile.swift | lastForegroundFetchEnd |
| qooViewer/Services/FileSystem/ReadableFile.swift | length |
| qooViewer/Services/FileSystem/ReadableFile.swift | live |
| qooViewer/Services/FileSystem/ReadableFile.swift | liveCount |
| qooViewer/Services/FileSystem/ReadableFile.swift | lock |
| qooViewer/Services/FileSystem/ReadableFile.swift | maxForegroundRun |
| qooViewer/Services/FileSystem/ReadableFile.swift | maxHeld |
| qooViewer/Services/FileSystem/ReadableFile.swift | minimumFreeBytesForFill |
| qooViewer/Services/FileSystem/ReadableFile.swift | preadFully |
| qooViewer/Services/FileSystem/ReadableFile.swift | preferenceKey |
| qooViewer/Services/FileSystem/ReadableFile.swift | present |
| qooViewer/Services/FileSystem/ReadableFile.swift | presentCount |
| qooViewer/Services/FileSystem/ReadableFile.swift | queue |
| qooViewer/Services/FileSystem/ReadableFile.swift | read |
| qooViewer/Services/FileSystem/ReadableFile.swift | readAhead |
| qooViewer/Services/FileSystem/ReadableFile.swift | readRemoteDirectly |
| qooViewer/Services/FileSystem/ReadableFile.swift | releaseHolds |
| qooViewer/Services/FileSystem/ReadableFile.swift | remoteFD |
| qooViewer/Services/FileSystem/ReadableFile.swift | scheduleSweepIfNeeded |
| qooViewer/Services/FileSystem/ReadableFile.swift | sequentialRunBytes |
| qooViewer/Services/FileSystem/ReadableFile.swift | sequentialWindow |
| qooViewer/Services/FileSystem/ReadableFile.swift | shared |
| qooViewer/Services/FileSystem/ReadableFile.swift | size |
| qooViewer/Services/FileSystem/ReadableFile.swift | source |
| qooViewer/Services/FileSystem/ReadableFile.swift | stagedSource |
| qooViewer/Services/FileSystem/ReadableFile.swift | startBackgroundFill |
| qooViewer/Services/FileSystem/ReadableFile.swift | stop |
| qooViewer/Services/FileSystem/ReadableFile.swift | stopped |
| qooViewer/Services/FileSystem/ReadableFile.swift | sweep |
| qooViewer/Services/FileSystem/ReadableFile.swift | sweepTimer |
| qooViewer/Services/FileSystem/ReadableFile.swift | testLock |
| qooViewer/Services/FileSystem/ReadableFile.swift | treatAsRemoteForTesting |
| qooViewer/Services/FileSystem/ReadableFile.swift | usesStagedReading |
| qooViewer/Services/FileSystem/Volumes.swift | availableCapacity |
| qooViewer/Services/FileSystem/Volumes.swift | isEjectable |
| qooViewer/Services/FileSystem/Volumes.swift | isInternal |
| qooViewer/Services/FileSystem/Volumes.swift | isReadOnly |
| qooViewer/Services/FileSystem/Volumes.swift | isRemovable |
| qooViewer/Services/FileSystem/Volumes.swift | maximumFileSize |
| qooViewer/Services/FileSystem/Volumes.swift | root |
| qooViewer/Services/FileSystem/Volumes.swift | totalCapacity |
| qooViewer/Services/FileSystem/Watch.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/Watch.swift | admitted |
| qooViewer/Services/FileSystem/Watch.swift | admittedIndices |
| qooViewer/Services/FileSystem/Watch.swift | arrivalFlags |
| qooViewer/Services/FileSystem/Watch.swift | box |
| qooViewer/Services/FileSystem/Watch.swift | context |
| qooViewer/Services/FileSystem/Watch.swift | deliveryQueue |
| qooViewer/Services/FileSystem/Watch.swift | directoryFlag |
| qooViewer/Services/FileSystem/Watch.swift | eventID |
| qooViewer/Services/FileSystem/Watch.swift | fileFlag |
| qooViewer/Services/FileSystem/Watch.swift | flags |
| qooViewer/Services/FileSystem/Watch.swift | folderChangeCallback |
| qooViewer/Services/FileSystem/Watch.swift | folderChangeRelease |
| qooViewer/Services/FileSystem/Watch.swift | folderChangeRetain |
| qooViewer/Services/FileSystem/Watch.swift | forgetLastEventID |
| qooViewer/Services/FileSystem/Watch.swift | generation |
| qooViewer/Services/FileSystem/Watch.swift | handle |
| qooViewer/Services/FileSystem/Watch.swift | init |
| qooViewer/Services/FileSystem/Watch.swift | isDirectoryCreatedOrRenamed |
| qooViewer/Services/FileSystem/Watch.swift | isFileModificationOnly |
| qooViewer/Services/FileSystem/Watch.swift | isStructuralChange |
| qooViewer/Services/FileSystem/Watch.swift | latency |
| qooViewer/Services/FileSystem/Watch.swift | makeFolderChangeStream |
| qooViewer/Services/FileSystem/Watch.swift | mustScanSubdirectories |
| qooViewer/Services/FileSystem/Watch.swift | notOnlyFileModification |
| qooViewer/Services/FileSystem/Watch.swift | onChange |
| qooViewer/Services/FileSystem/Watch.swift | path |
| qooViewer/Services/FileSystem/Watch.swift | pendingDeliveryWindow |
| qooViewer/Services/FileSystem/Watch.swift | pointers |
| qooViewer/Services/FileSystem/Watch.swift | progress |
| qooViewer/Services/FileSystem/Watch.swift | ref |
| qooViewer/Services/FileSystem/Watch.swift | rescanFlags |
| qooViewer/Services/FileSystem/Watch.swift | source |
| qooViewer/Services/FileSystem/Watch.swift | startedAfter |
| qooViewer/Services/FileSystem/Watch.swift | state |
| qooViewer/Services/FileSystem/Watch.swift | stopStream |
| qooViewer/Services/FileSystem/Watch.swift | streamProgress |
| qooViewer/Services/FileSystem/Watch.swift | structuralFlags |
| qooViewer/Services/FileSystem/Watch.swift | tearDown |
| qooViewer/Services/FileSystem/Watch.swift | tearDownWithoutWaiting |
| qooViewer/Services/FileSystem/Watch.swift | wasCalledBack |
| qooViewer/Services/FileSystem/Watch.swift | watchedPaths |
| qooViewer/Services/ImageDecoder.swift | fileSource |
| qooViewer/Services/NetworkVolumeReading.swift | (ファイルの先頭) |
| qooViewer/Services/NetworkVolumeReading.swift | callbacks |
| qooViewer/Services/NetworkVolumeReading.swift | endTreatingAsRemoteForTesting |
| qooViewer/Services/NetworkVolumeReading.swift | info |
| qooViewer/Services/NetworkVolumeReading.swift | init |
| qooViewer/Services/NetworkVolumeReading.swift | isTreatedAsRemoteForTesting |
| qooViewer/Services/NetworkVolumeReading.swift | preferenceKey |
| qooViewer/Services/NetworkVolumeReading.swift | source |
| qooViewer/Services/NetworkVolumeReading.swift | stagedDataProvider |
| qooViewer/Services/NetworkVolumeReading.swift | testLock |
| qooViewer/Services/NetworkVolumeReading.swift | treatAsRemoteForTesting |
| qooViewer/Services/PDFDocumentOpening.swift | (ファイルの先頭) |
| qooViewer/Services/PDFDocumentOpening.swift | callbacks |
| qooViewer/Services/PDFDocumentOpening.swift | info |
| qooViewer/Services/PDFDocumentOpening.swift | readableFileDataProvider |
| qooViewer/Services/RarArchiveReader.swift | positionalRead |
| qooViewer/Services/RarArchiveReader.swift | positionalReader |
| qooViewer/ViewModels/FileBrowserState.swift | watchedFolderIDs |
| qooViewer/ViewModels/FileBrowserState.swift | watchedFolderSpellings |
| qooViewer/ViewModels/FileBrowserState.swift | watcher |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | tagRefreshReader |
| qooViewerTests/FileOperations/ReadSideTests.swift | 段 4 の読みの口(リンク・エイリアス・拡張属性・タグ・容量)の確かめを足した |
| qooViewerTests/FileOperations/WatchTests.swift | FolderChangeWatcher のテストを窓口の Watch へ移した |
| qooViewerTests/ReadableFileTests.swift | localReadsGoThroughReader・localImageHeaderGoesThroughReader・zipVerificationCountsWithOwnReader を足した |
| qooViewerTests/Support/Fixtures.swift | ネットワーク扱いの reader を ReadableFile(source:) から作る |
| qooViewer/Services/ComicInfoResolver.swift | resolve |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | (ファイルの先頭) |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | aliasBadge |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | aliasBadgeDataStore |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | loadedAliasBadgeData |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | iconsLoading |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | init |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | loadIcon |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | sized |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | staleIcons |
| qooViewer/Services/FileSystem/Access.swift | holdsAccess |
| qooViewer/Services/FileSystem/Access.swift | init |
| qooViewer/Services/FileSystem/Access.swift | scope |
| qooViewer/Services/FileSystem/Access.swift | url |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | aliasBadge |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | aliasBadgeImage |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | aliasBadgeRequested |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | aliasIcon |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | image |
| qooViewerTests/FileBrowser/MainThreadIconReadTests.swift | openWithIconsLoadOffMain・aliasBadgeLoadsOffMain を足した(表 2 の 18) |
| qooViewer/Services/FileNodeIdentifier.swift | current |
| qooViewerTests/BackupFolderPathsTests.swift | (新)backupFolderPathsCheckedOffMain(表 2 の 5) |
| qooViewerTests/BookContentsBrowserStateTests.swift | 状態を取っ手で作る(FileSystem.onCurrentThread) |
| qooViewerTests/ContentFingerprintTests.swift | measure で事実を添える・aBookWithoutFactsHasNoFingerprint(表 2 の 2) |
| qooViewerTests/EmbeddedDocumentBookTests.swift | 取っ手を受け取る口を FileSystem.onCurrentThread で呼ぶ |
| qooViewerTests/HomeInspectorTests.swift | sum を FileSystem.onCurrentThread で呼ぶ |
| qooViewerTests/ItemInfoTests.swift | listingFailuresKeepFoundationText・fileURLDoesNotTouchFileSystem |
| qooViewerTests/ReadingStateReplacementTests.swift | 前提の確かめを事実から(表 2 の 2) |
| qooViewer/App/DebugControlPort.swift | fileBrowserEntries |
| qooViewer/Services/BookInternalBrowsing.swift | entries |
| qooViewer/Services/BookInternalBrowsing.swift | walk |
| qooViewer/Services/BookLoader.swift | collectPage |
| qooViewer/Services/BookLoader.swift | isNotExistingDirectory |
| qooViewer/Services/BookPageListCache.swift | shared |
| qooViewer/Services/BookSourceFacts.swift | recordFileNodeIdentifier |
| qooViewer/Services/CollectionAutoFolderScanner.swift | books |
| qooViewer/Services/CollectionDropClassifier.swift | classify |
| qooViewer/Services/ContentFingerprint.swift | looksReplaced |
| qooViewer/Services/DirectoryBrowser.swift | entries |
| qooViewer/Services/DirectoryBrowser.swift | entryFields |
| qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift | symbolicLinkTarget |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | listedFields |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | resourceKeySet |
| qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift | render |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift | restartDebounce |
| qooViewer/Services/FileOperations/FileOperationService.swift | relock |
| qooViewer/Services/FileOperations/FileOperationTypes.swift | matches |
| qooViewer/Services/FileOperations/FileOperationTypes.swift | of |
| qooViewer/Services/FileSystem/FileAccess.swift | isDataless |
| qooViewer/Services/FileSystem/FileAccess.swift | treeContainsDataless |
| qooViewer/Services/Identity/ItemFacts.swift | isSameEntry |
| qooViewer/Services/Identity/ItemFacts.swift | kind |
| qooViewer/Services/Identity/ItemStatus.swift | isDirectory |
| qooViewer/Services/Identity/ItemStatus.swift | mountedVolumeUUIDs |
| qooViewer/Services/Identity/ItemStatus.swift | presence |
| qooViewer/Services/Persistence/SettingsBackup.swift | apply |
| qooViewer/Services/Persistence/SettingsBackup.swift | importable |
| qooViewer/Services/ShelfFolderResolver.swift | directBooks |
| qooViewer/Services/SmartLibraryScanner.swift | fields |
| qooViewer/ViewModels/BookContentsBrowserState.swift | init |
| qooViewer/ViewModels/BookContentsBrowserState.swift | resolveLevel |
| qooViewer/ViewModels/BookContentsBrowserState.swift | rootWithoutFiles |
| qooViewer/ViewModels/BookSavedDataEraser.swift | names |
| qooViewer/ViewModels/FavoriteLocationStore.swift | importPath |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | partitionByIdentity |
| qooViewer/ViewModels/LayoutStore.swift | acceptCurrentContent |
| qooViewer/ViewModels/LayoutStore.swift | checkContentReplacement |
| qooViewer/ViewModels/LayoutStore.swift | existingOrNewSettings |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys |
| qooViewer/ViewModels/ViewerViewModel.swift | openedFingerprint |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | entryAllowedToEdit |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | startEditing |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | entryAllowedToEdit |
| qooViewer/Views/FileBrowser/FileBrowserListView.swift | startEditingName |
| qooViewer/Views/FileBrowser/FileBrowserNameEditing.swift | (ファイルの先頭) |
| qooViewerTests/ReadSideTimingTests.swift | 段 4 の前後の計測(表 1 の 10。-only-testing で流す) |
| qooViewer/Models/FileNameValidation.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/ReplaceBackupRecovery.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/TrashAvailability.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/Writing.swift | (ファイルの先頭) |
| qooViewer/ViewModels/CbzExportViewModel.swift | (ファイルの先頭) |
| qooViewer/ViewModels/EpubExportViewModel.swift | (ファイルの先頭) |
| qooViewer/ViewModels/FileCommands/FileCommand.swift | (ファイルの先頭) |
| qooViewer/ViewModels/PDFExportViewModel.swift | (ファイルの先頭) |
| qooViewerTests/ArchiveReaderTests.swift | (ファイルの先頭) |
| qooViewerTests/CbzExportTests.swift | (ファイルの先頭) |
| qooViewerTests/EpubExportTests.swift | (ファイルの先頭) |
| qooViewerTests/FileOperations/WriteSideTests.swift | (ファイルの先頭) |
| qooViewerTests/ImageExporterTests.swift | (ファイルの先頭) |
| qooViewerTests/ImageOrientationExportTests.swift | (ファイルの先頭) |
| qooViewerTests/PDFExportTests.swift | (ファイルの先頭) |
| qooViewerTests/PDFPageOrientationTests.swift | (ファイルの先頭) |
| qooViewerTests/PageRotationTests.swift | (ファイルの先頭) |
| qooViewerTests/ShelfCoverArchiveTests.swift | (ファイルの先頭) |
| qooViewerTests/ShelfCoverImportTests.swift | (ファイルの先頭) |
| qooViewerTests/StackNestOpeningTests.swift | (ファイルの先頭) |
| qooViewerTests/StorageUsageScannerTests.swift | (ファイルの先頭) |
| qooViewerTests/Support/RecordsKeptForTesting.swift | (ファイルの先頭) |
| qooViewerTests/WriteSideTimingTests.swift | (ファイルの先頭) |
| qooViewer/App/AppStoresDependencies.swift | (ファイルの先頭) |
| qooViewer/App/DebugControlPort.swift | folder |
| qooViewer/Services/AutoRename/AutoRenameService.swift | fileOps |
| qooViewer/Services/CbzExporter.swift | export |
| qooViewer/Services/CollectionCoverSourceStore.swift | quarantined |
| qooViewer/Services/CollectionCoverSourceStore.swift | storeCopy |
| qooViewer/Services/CollectionCoverSourceStore.swift | sweepOrphans |
| qooViewer/Services/CollectionCoverSourceStore.swift | write |
| qooViewer/Services/CollectionTileImageStore.swift | pruneOldSheets |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | syncFinderInfo |
| qooViewer/Services/FileOperations/ArchiveExtractor.swift | openReader |
| qooViewer/Services/FileOperations/ArchiveExtractor.swift | temporaryFolderPrefix |
| qooViewer/Services/FileOperations/FileOperationService+Archives.swift | (ファイルの先頭) |
| qooViewer/Services/FileOperations/FileOperationService+Archives.swift | failures |
| qooViewer/Services/FileOperations/FileOperationService+Archives.swift | receipts |
| qooViewer/Services/FileOperations/FileOperationService+Archives.swift | rejections |
| qooViewer/Services/FileOperations/FileOperationService+Archives.swift | wasCancelled |
| qooViewer/Services/FileOperations/ZipCompressor.swift | temporaryFilePrefix |
| qooViewer/Services/FileOperations/ZipCompressor.swift | workArchiveName |
| qooViewer/Services/FileSystem/FileItems.swift | aliasTemporaryFilePrefix |
| qooViewer/Services/FileSystem/FileItems.swift | allowsCloning |
| qooViewer/Services/FileSystem/FileItems.swift | byteCount |
| qooViewer/Services/FileSystem/FileItems.swift | carry |
| qooViewer/Services/FileSystem/FileItems.swift | changeObserver |
| qooViewer/Services/FileSystem/FileItems.swift | checkConflict |
| qooViewer/Services/FileSystem/FileItems.swift | checkPathFits |
| qooViewer/Services/FileSystem/FileItems.swift | comparisonForms |
| qooViewer/Services/FileSystem/FileItems.swift | containsLockedItem |
| qooViewer/Services/FileSystem/FileItems.swift | containsMountPoint |
| qooViewer/Services/FileSystem/FileItems.swift | currentRealTime |
| qooViewer/Services/FileSystem/FileItems.swift | directoryEntries |
| qooViewer/Services/FileSystem/FileItems.swift | directoryEntryNames |
| qooViewer/Services/FileSystem/FileItems.swift | environment |
| qooViewer/Services/FileSystem/FileItems.swift | exclusiveRename |
| qooViewer/Services/FileSystem/FileItems.swift | firstUnremovableFolder |
| qooViewer/Services/FileSystem/FileItems.swift | init |
| qooViewer/Services/FileSystem/FileItems.swift | isLater |
| qooViewer/Services/FileSystem/FileItems.swift | isLocked |
| qooViewer/Services/FileSystem/FileItems.swift | isMergeableFolder |
| qooViewer/Services/FileSystem/FileItems.swift | isNewer |
| qooViewer/Services/FileSystem/FileItems.swift | isOnSameVolume |
| qooViewer/Services/FileSystem/FileItems.swift | isProtectedLocation |
| qooViewer/Services/FileSystem/FileItems.swift | isSameEntry |
| qooViewer/Services/FileSystem/FileItems.swift | isSameItemOrInside |
| qooViewer/Services/FileSystem/FileItems.swift | isTransientRemovalFailure |
| qooViewer/Services/FileSystem/FileItems.swift | itemExists |
| qooViewer/Services/FileSystem/FileItems.swift | keepingBoth |
| qooViewer/Services/FileSystem/FileItems.swift | liftWriteProtection |
| qooViewer/Services/FileSystem/FileItems.swift | lockedItems |
| qooViewer/Services/FileSystem/FileItems.swift | makeAlias |
| qooViewer/Services/FileSystem/FileItems.swift | mayOverlap |
| qooViewer/Services/FileSystem/FileItems.swift | merge |
| qooViewer/Services/FileSystem/FileItems.swift | modificationDateToleranceNanoseconds |
| qooViewer/Services/FileSystem/FileItems.swift | moveItem |
| qooViewer/Services/FileSystem/FileItems.swift | movingIsBlockedByLock |
| qooViewer/Services/FileSystem/FileItems.swift | namesDifferOnlyInCaseOrNormalization |
| qooViewer/Services/FileSystem/FileItems.swift | nanoseconds |
| qooViewer/Services/FileSystem/FileItems.swift | overlaps |
| qooViewer/Services/FileSystem/FileItems.swift | preflight |
| qooViewer/Services/FileSystem/FileItems.swift | protectedLocationKeys |
| qooViewer/Services/FileSystem/FileItems.swift | protectedPaths |
| qooViewer/Services/FileSystem/FileItems.swift | relock |
| qooViewer/Services/FileSystem/FileItems.swift | removalFailureReason |
| qooViewer/Services/FileSystem/FileItems.swift | removalRefusal |
| qooViewer/Services/FileSystem/FileItems.swift | removeAbsorbingTransientFailure |
| qooViewer/Services/FileSystem/FileItems.swift | removeEntryAbsorbingTransientFailure |
| qooViewer/Services/FileSystem/FileItems.swift | removePartialWrite |
| qooViewer/Services/FileSystem/FileItems.swift | removeTransferredSource |
| qooViewer/Services/FileSystem/FileItems.swift | renameCheckingDestinationFirst |
| qooViewer/Services/FileSystem/FileItems.swift | replaceHolderPrefix |
| qooViewer/Services/FileSystem/FileItems.swift | replaceRefusal |
| qooViewer/Services/FileSystem/FileItems.swift | replacedIntoTrash |
| qooViewer/Services/FileSystem/FileItems.swift | replacedItemOverlaps |
| qooViewer/Services/FileSystem/FileItems.swift | replacingIsBlockedByLock |
| qooViewer/Services/FileSystem/FileItems.swift | resolveDestination |
| qooViewer/Services/FileSystem/FileItems.swift | resolved |
| qooViewer/Services/FileSystem/FileItems.swift | restoreReplacedItem |
| qooViewer/Services/FileSystem/FileItems.swift | setLocked |
| qooViewer/Services/FileSystem/FileItems.swift | sourceChangeCheck |
| qooViewer/Services/FileSystem/FileItems.swift | sourceChanged |
| qooViewer/Services/FileSystem/FileItems.swift | trashTimeout |
| qooViewer/Services/FileSystem/FileItems.swift | withLocksLifted |
| qooViewer/Services/FileSystem/ItemInfo.swift | errorDescription |
| qooViewer/Services/FileSystem/ItemInfo.swift | representativeErrno |
| qooViewer/Services/NestedArchiveResolver.swift | spill |
| qooViewer/Services/NestedArchiveResolver.swift | temporaryFile |
| qooViewer/Services/NestedArchiveResolver.swift | url |
| qooViewer/Services/Persistence/Documents.swift | add |
| qooViewer/Services/Persistence/Documents.swift | relative |
| qooViewer/Services/Persistence/Documents.swift | run |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | bucket |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | directory |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | stagedFileExtension |
| qooViewer/Services/ShelfCoverArchive.swift | writeArchive |
| qooViewer/Services/TemporaryCopyRegistry.swift | adopt |
| qooViewer/Services/TemporaryCopyRegistry.swift | adopted |
| qooViewer/Services/TemporaryCopyRegistry.swift | handedOff |
| qooViewer/Services/TemporaryCopyRegistry.swift | release |
| qooViewer/Services/TemporaryFileStore.swift | (ファイルの先頭) |
| qooViewer/Services/TemporaryFileStore.swift | isProcessAlive |
| qooViewer/Services/TemporaryFileStore.swift | sessionDirectoryPrefix |
| qooViewer/ViewModels/BookContentsBrowserState.swift | temporaryFileURLs |
| qooViewer/ViewModels/BookContentsBrowserState.swift | temporaryFiles |
| qooViewer/ViewModels/BookExportViewModel.swift | export |
| qooViewer/ViewModels/BookExportViewModel.swift | staleTemporaryFileAge |
| qooViewer/ViewModels/BookExportViewModel.swift | temporaryFilePrefix |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | (ファイルの先頭) |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | fileOps |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | options |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | shared |
| qooViewer/Views/FileBrowser/FileBrowserOperationViews.swift | note |
| qooViewer/Views/FileBrowser/FileBrowserOperationViews.swift | walk |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | blocks |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | containsDirectoryBlockingClone |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copy |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyOnce |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyRetryingWithoutCloning |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | init |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | note |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | renameLiftingProtection |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | stagingNameBytes |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | stagingPrefix |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | statusCallback |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | compress |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | compressPlacing |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | extract |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | failures |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | placeExclusively |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | placeExtracted |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | receipts |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | rejections |
| qooViewer/Services/FileSystem/FileItems+Archives.swift | wasCancelled |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | addBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | availableCapacity |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | begin |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | checkNameFits |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | checkNotInsideSource |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | checkWritable |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | countsBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | deepestRelativePath |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | excludeBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | existingAncestor |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | fileSize |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | finishEntry |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | finishItem |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | freeSpaceMargin |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | init |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | itemsWithNamesTooLong |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | largestFile |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | lastReportedAt |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | lock |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | longestName |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | looksIdentical |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | maxPathBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | maximumFileSize |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | mutate |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | nameByteLimit |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | nameBytesAtDestination |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | note |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | progress |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | requiredBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | resultingPathBytes |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | sentFirstBytesOfItem |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | sink |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | sourceWasModified |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | stamp |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | startEntry |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | startItem |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | treeSummary |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | updateInterval |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | walk |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | willBeCloned |
| qooViewer/Services/FileSystem/FileOperationPreflight.swift | windowSize |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | applyToRemaining |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | birthNanoseconds |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | birthSeconds |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | cancellation |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | completedBytes |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | completedItems |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | conflictPolicy |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | conflictResolver |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | currentItemName |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | deleted |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | destination |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | device |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | didReplace |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | errorDescription |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | expectedIdentities |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | failures |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | fraction |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | handler |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | hasMoreItems |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | identity |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | init |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | inode |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | isCompleteSuccess |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | isMove |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | isSingleItem |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | longNameResolver |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | matches |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | name |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | of |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | original |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | originalURL |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | policy |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | progress |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | protectedFromReplacing |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | protectedLocationName |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | reason |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | receipts |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | renamed |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | replacedItemIdentity |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | replacedItemInTrash |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | report |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | restored |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | skipped |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | source |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | totalBytes |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | totalItems |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | trashURL |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | unlockingLocked |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | unprocessed |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | url |
| qooViewer/Services/FileSystem/FileOperationTypes.swift | wasCancelled |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | document |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | forget |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | init |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | load |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | loadLocked |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | lock |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | mutate |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | pendingBackupCount |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | presence |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | record |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | recoverAll |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | removeHolderIfEmpty |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | saveLocked |
| qooViewer/Services/FileSystem/ReplaceBackupJournal.swift | shared |
| qooViewer/Services/FileSystem/ReplaceBackupRecovery.swift | listing |
| qooViewer/Services/FileSystem/ReplaceBackupRecovery.swift | notices |
| qooViewer/Services/FileSystem/ReplaceBackupRecovery.swift | runAtLaunch |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | container |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | didPlace |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | discard |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | finish |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | finished |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | flush |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | init |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isLegacyTemporaryArchive |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isPlacingLeftover |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isProcessAlive |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isStaleEntry |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isTemporaryItem |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | makeFileURL |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | named |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | nestedBytes |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | nestedFileCount |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | placingLeftoverAge |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | placingPrefix |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | remove |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | removeSessionDirectory |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | removeStaleSessionDirectories |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | removeTemporaryItemsOfThisLaunch |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | sessionDirectory |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | sessionDirectoryPrefix |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | spillToTemporaryFile |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | stagedBytes |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | stagedFileCount |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | stagedFileExtension |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | staleBytes |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | staleEntryCount |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | sweepPlacingLeftovers |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | temporaryFile |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | temporaryUsage |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | totalBytes |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | url |
| qooViewer/Services/FileSystem/TrashAvailability.swift | hasTrash |
| qooViewer/Services/FileSystem/TrashAvailability.swift | live |
| qooViewer/Services/FileSystem/TrashAvailability.swift | moveIntoTrash |
| qooViewer/Services/FileSystem/TrashAvailability.swift | pseudoTrash |
| qooViewer/Services/FileSystem/TrashAvailability.swift | recycle |
| qooViewer/Services/FileSystem/TrashAvailability.swift | replaceJournal |
| qooViewer/Services/FileSystem/TrashAvailability.swift | trashItemSynchronously |
| qooViewer/ViewModels/CbzExportViewModel.swift | export |
| qooViewer/ViewModels/EpubExportViewModel.swift | export |
| qooViewer/ViewModels/FileCommands/FileCommand.swift | applied |
| qooViewer/ViewModels/PDFExportViewModel.swift | export |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/ArchiveExtractor.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/ArchiveReading.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/RarArchiveReader.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/ZipArchiveReader.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/ZipCompressor.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/FileItems+Archives.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/FileItems.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/FileOperationTypes.swift | (ファイルの先頭) |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/ItemChanges.swift | (ファイルの先頭) |
| qooViewer/Services/FileSystem/MoveVerification.swift | (ファイルの先頭) |
| qooViewerTests/FileOperations/ItemChangesTests.swift | (ファイルの先頭) |
| qooViewerTests/RecordingTests.swift | (ファイルの先頭) |
| qooViewer/Services/BookPageListCache.swift | read |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | errorDescription |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | reason |
| qooViewer/Services/FileSystem/ItemInfo.swift | info |
| qooViewer/Services/FileSystem/ItemInfo.swift | init |
| qooViewer/Services/FileSystem/ItemInfo.swift | mode |
| qooViewer/Services/FileSystem/Volumes.swift | supportsCloning |
| qooViewer/Services/FileSystem/Writing.swift | locked |
| qooViewer/Services/Persistence/Documents.swift | listing |
| qooViewer/Services/Persistence/Documents.swift | saving |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | cannotWrite |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | fields |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | size |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | sizeFields |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | walkOptions |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | loadThroughFileSystem |
| qooViewer/ViewModels/SmartLibraryCatalog.swift | saveCache |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | availableName |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | checkLimits |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | checksFreeSpace |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | components |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | directories |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | directory |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | exceedsCompressionRatio |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | existingName |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | file |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | hasDrivePrefix |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | init |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | isTaken |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | maxCompressionRatio |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | maxEntries |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | maxPathBytes |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | maxTotalBytes |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | message |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | names |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | nextNumbers |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | ratioFloorBytes |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | skip |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | standard |
| qooViewer/Services/Archives/ArchiveExtractionPlan.swift | taken |
| qooViewer/Services/Archives/ArchiveExtractor.swift | abandon |
| qooViewer/Services/Archives/ArchiveExtractor.swift | archiveSize |
| qooViewer/Services/Archives/ArchiveExtractor.swift | classify |
| qooViewer/Services/Archives/ArchiveExtractor.swift | classifyWhileReading |
| qooViewer/Services/Archives/ArchiveExtractor.swift | errorDescription |
| qooViewer/Services/Archives/ArchiveExtractor.swift | extract |
| qooViewer/Services/Archives/ArchiveExtractor.swift | finish |
| qooViewer/Services/Archives/ArchiveExtractor.swift | folderName |
| qooViewer/Services/Archives/ArchiveExtractor.swift | init |
| qooViewer/Services/Archives/ArchiveExtractor.swift | makeDirectories |
| qooViewer/Services/Archives/ArchiveExtractor.swift | openReader |
| qooViewer/Services/Archives/ArchiveExtractor.swift | posixFailure |
| qooViewer/Services/Archives/ArchiveExtractor.swift | prepare |
| qooViewer/Services/Archives/ArchiveExtractor.swift | write |
| qooViewer/Services/Archives/ArchiveReading.swift | archiveExtensions |
| qooViewer/Services/Archives/ArchiveReading.swift | archiveKind |
| qooViewer/Services/Archives/ArchiveReading.swift | data |
| qooViewer/Services/Archives/ArchiveReading.swift | dataPrefix |
| qooViewer/Services/Archives/ArchiveReading.swift | entriesInArchiveOrder |
| qooViewer/Services/Archives/ArchiveReading.swift | entryDates |
| qooViewer/Services/Archives/ArchiveReading.swift | entryUncompressedSize |
| qooViewer/Services/Archives/ArchiveReading.swift | imageExtensions |
| qooViewer/Services/Archives/ArchiveReading.swift | init |
| qooViewer/Services/Archives/ArchiveReading.swift | isAppleDoubleEntry |
| qooViewer/Services/Archives/ArchiveReading.swift | isArchiveFile |
| qooViewer/Services/Archives/ArchiveReading.swift | isEncrypted |
| qooViewer/Services/Archives/ArchiveReading.swift | isEpubFile |
| qooViewer/Services/Archives/ArchiveReading.swift | isExcludedArchiveEntry |
| qooViewer/Services/Archives/ArchiveReading.swift | isHiddenArchiveEntry |
| qooViewer/Services/Archives/ArchiveReading.swift | isImageFile |
| qooViewer/Services/Archives/ArchiveReading.swift | isPDFFile |
| qooViewer/Services/Archives/ArchiveReading.swift | kind |
| qooViewer/Services/Archives/ArchiveReading.swift | listFilePaths |
| qooViewer/Services/Archives/ArchiveReading.swift | makeArchiveReader |
| qooViewer/Services/Archives/ArchiveReading.swift | modified |
| qooViewer/Services/Archives/ArchiveReading.swift | opensFromMemory |
| qooViewer/Services/Archives/ArchiveReading.swift | pageData |
| qooViewer/Services/Archives/ArchiveReading.swift | pageDataHoldingPermit |
| qooViewer/Services/Archives/ArchiveReading.swift | path |
| qooViewer/Services/Archives/ArchiveReading.swift | readEntriesInArchiveOrder |
| qooViewer/Services/Archives/ArchiveReading.swift | readEntry |
| qooViewer/Services/Archives/ArchiveReading.swift | requestGate |
| qooViewer/Services/Archives/ArchiveReading.swift | residentDecompressionBufferBytes |
| qooViewer/Services/Archives/ArchiveReading.swift | uncompressedSize |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | bytes |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | codepage437 |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | data |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | dataPrefix |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | descriptors |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | entriesInArchiveOrder |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | entryDates |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | entryUncompressedSize |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | file |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | fileSize |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | init |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | kind |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | le16 |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | le32 |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | le64 |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | listFilePaths |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | maxCentralDirectoryBytes |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | maxEOCDDistance |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | nameDecoder |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | openEntry |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | path |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | provide |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | read |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | readCentralDirectory |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | readChunk |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | readEntry |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | record |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | recordIndexByCorrectedPath |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | records |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | stream |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | tailWindow |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | unicodePath |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | zip64Values |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | zipFoundationDate |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | byteCount |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | entries |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | evictIfNeeded |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | init |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | isOverBudget |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | limits |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | materialize |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | materializeToIndependentFile |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | materialized |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | open |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | openRoot |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | openRootArchive |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | openTransient |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | purgeAll |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | reader |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | resolutionDepth |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | setLimits |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | spill |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | stagesWholeFile |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | standard |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | statistics |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | storage |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | temporaryFile |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | touch |
| qooViewer/Services/Archives/NestedArchiveResolver.swift | usageOrder |
| qooViewer/Services/Archives/RarArchiveReader.swift | archive |
| qooViewer/Services/Archives/RarArchiveReader.swift | checkingReads |
| qooViewer/Services/Archives/RarArchiveReader.swift | data |
| qooViewer/Services/Archives/RarArchiveReader.swift | dataPrefix |
| qooViewer/Services/Archives/RarArchiveReader.swift | entries |
| qooViewer/Services/Archives/RarArchiveReader.swift | entriesInArchiveOrder |
| qooViewer/Services/Archives/RarArchiveReader.swift | entryByFileName |
| qooViewer/Services/Archives/RarArchiveReader.swift | entryDates |
| qooViewer/Services/Archives/RarArchiveReader.swift | entryUncompressedSize |
| qooViewer/Services/Archives/RarArchiveReader.swift | extractableEntry |
| qooViewer/Services/Archives/RarArchiveReader.swift | init |
| qooViewer/Services/Archives/RarArchiveReader.swift | listFilePaths |
| qooViewer/Services/Archives/RarArchiveReader.swift | readEntriesInArchiveOrder |
| qooViewer/Services/Archives/RarArchiveReader.swift | readEntry |
| qooViewer/Services/Archives/RarArchiveReader.swift | readFailures |
| qooViewer/Services/Archives/RarArchiveReader.swift | record |
| qooViewer/Services/Archives/RarArchiveReader.swift | reserveCapByteCount |
| qooViewer/Services/Archives/RarArchiveReader.swift | reset |
| qooViewer/Services/Archives/RarArchiveReader.swift | throwIfFailed |
| qooViewer/Services/Archives/RarArchiveReader.swift | unknownUncompressedSize |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | archive |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | data |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | dataPrefix |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | entries |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | entriesInArchiveOrder |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | entryByPath |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | entryDates |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | entryUncompressedSize |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | folderStreamRestartCount |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | init |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | listFilePaths |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | maxWholeBlockBytes |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | readEntry |
| qooViewer/Services/Archives/SevenZipArchiveReader.swift | residentDecompressionBufferBytes |
| qooViewer/Services/Archives/ZipArchiveReader.swift | allEntries |
| qooViewer/Services/Archives/ZipArchiveReader.swift | archive |
| qooViewer/Services/Archives/ZipArchiveReader.swift | archiveEncoding |
| qooViewer/Services/Archives/ZipArchiveReader.swift | codepage437 |
| qooViewer/Services/Archives/ZipArchiveReader.swift | codepage936 |
| qooViewer/Services/Archives/ZipArchiveReader.swift | codepage949 |
| qooViewer/Services/Archives/ZipArchiveReader.swift | codepage950 |
| qooViewer/Services/Archives/ZipArchiveReader.swift | correctedPath |
| qooViewer/Services/Archives/ZipArchiveReader.swift | data |
| qooViewer/Services/Archives/ZipArchiveReader.swift | dataPrefix |
| qooViewer/Services/Archives/ZipArchiveReader.swift | decode |
| qooViewer/Services/Archives/ZipArchiveReader.swift | decodedAsUTF8 |
| qooViewer/Services/Archives/ZipArchiveReader.swift | decodesAll |
| qooViewer/Services/Archives/ZipArchiveReader.swift | descriptors |
| qooViewer/Services/Archives/ZipArchiveReader.swift | detect |
| qooViewer/Services/Archives/ZipArchiveReader.swift | encoding |
| qooViewer/Services/Archives/ZipArchiveReader.swift | entriesInArchiveOrder |
| qooViewer/Services/Archives/ZipArchiveReader.swift | entryByCorrectedPath |
| qooViewer/Services/Archives/ZipArchiveReader.swift | entryDates |
| qooViewer/Services/Archives/ZipArchiveReader.swift | entryUncompressedSize |
| qooViewer/Services/Archives/ZipArchiveReader.swift | fallbackCandidates |
| qooViewer/Services/Archives/ZipArchiveReader.swift | fromCFStringEncoding |
| qooViewer/Services/Archives/ZipArchiveReader.swift | hasReadableEndOfCentralDirectory |
| qooViewer/Services/Archives/ZipArchiveReader.swift | indexEntries |
| qooViewer/Services/Archives/ZipArchiveReader.swift | init |
| qooViewer/Services/Archives/ZipArchiveReader.swift | listFilePaths |
| qooViewer/Services/Archives/ZipArchiveReader.swift | localDate |
| qooViewer/Services/Archives/ZipArchiveReader.swift | location |
| qooViewer/Services/Archives/ZipArchiveReader.swift | maximumReadChunk |
| qooViewer/Services/Archives/ZipArchiveReader.swift | minimumReadChunk |
| qooViewer/Services/Archives/ZipArchiveReader.swift | nameDecoder |
| qooViewer/Services/Archives/ZipArchiveReader.swift | rawBytes |
| qooViewer/Services/Archives/ZipArchiveReader.swift | readChunkSize |
| qooViewer/Services/Archives/ZipArchiveReader.swift | readEntry |
| qooViewer/Services/Archives/ZipArchiveReader.swift | reserveCapByteCount |
| qooViewer/Services/Archives/ZipArchiveReader.swift | zipFoundationDate |
| qooViewer/Services/Archives/ZipCompressor.swift | add |
| qooViewer/Services/Archives/ZipCompressor.swift | archiveBaseName |
| qooViewer/Services/Archives/ZipCompressor.swift | collect |
| qooViewer/Services/Archives/ZipCompressor.swift | compress |
| qooViewer/Services/Archives/ZipCompressor.swift | compressionMethod |
| qooViewer/Services/Archives/ZipCompressor.swift | endOfCentralDirectoryIsPresent |
| qooViewer/Services/Archives/ZipCompressor.swift | isExcluded |
| qooViewer/Services/Archives/ZipCompressor.swift | kindAndSize |
| qooViewer/Services/Archives/ZipCompressor.swift | sourceKind |
| qooViewer/Services/Archives/ZipCompressor.swift | stampFields |
| qooViewer/Services/Archives/ZipCompressor.swift | storedExtensions |
| qooViewer/Services/Archives/ZipCompressor.swift | verifyWrittenArchive |
| qooViewer/Services/Archives/ZipCompressor.swift | workArchiveName |
| qooViewer/Services/FileItems/FileItems+Archives.swift | compress |
| qooViewer/Services/FileItems/FileItems+Archives.swift | compressPlacing |
| qooViewer/Services/FileItems/FileItems+Archives.swift | extract |
| qooViewer/Services/FileItems/FileItems+Archives.swift | failures |
| qooViewer/Services/FileItems/FileItems+Archives.swift | makeWorkFolder |
| qooViewer/Services/FileItems/FileItems+Archives.swift | placeExclusively |
| qooViewer/Services/FileItems/FileItems+Archives.swift | placeExtracted |
| qooViewer/Services/FileItems/FileItems+Archives.swift | receipts |
| qooViewer/Services/FileItems/FileItems+Archives.swift | rejections |
| qooViewer/Services/FileItems/FileItems+Archives.swift | wasCancelled |
| qooViewer/Services/FileItems/FileItems.swift | aliasTemporaryFilePrefix |
| qooViewer/Services/FileItems/FileItems.swift | allowsCloning |
| qooViewer/Services/FileItems/FileItems.swift | byteCount |
| qooViewer/Services/FileItems/FileItems.swift | canTrash |
| qooViewer/Services/FileItems/FileItems.swift | carry |
| qooViewer/Services/FileItems/FileItems.swift | changeObserver |
| qooViewer/Services/FileItems/FileItems.swift | checkConflict |
| qooViewer/Services/FileItems/FileItems.swift | checkPathFits |
| qooViewer/Services/FileItems/FileItems.swift | comparisonForms |
| qooViewer/Services/FileItems/FileItems.swift | containsLockedItem |
| qooViewer/Services/FileItems/FileItems.swift | containsMountPoint |
| qooViewer/Services/FileItems/FileItems.swift | copyItem |
| qooViewer/Services/FileItems/FileItems.swift | createFolder |
| qooViewer/Services/FileItems/FileItems.swift | currentRealTime |
| qooViewer/Services/FileItems/FileItems.swift | deletePermanently |
| qooViewer/Services/FileItems/FileItems.swift | directoryEntryNames |
| qooViewer/Services/FileItems/FileItems.swift | environment |
| qooViewer/Services/FileItems/FileItems.swift | failure |
| qooViewer/Services/FileItems/FileItems.swift | failureReason |
| qooViewer/Services/FileItems/FileItems.swift | firstUnremovableFolder |
| qooViewer/Services/FileItems/FileItems.swift | init |
| qooViewer/Services/FileItems/FileItems.swift | isLater |
| qooViewer/Services/FileItems/FileItems.swift | isLocked |
| qooViewer/Services/FileItems/FileItems.swift | isMergeableFolder |
| qooViewer/Services/FileItems/FileItems.swift | isNewer |
| qooViewer/Services/FileItems/FileItems.swift | isOnSameVolume |
| qooViewer/Services/FileItems/FileItems.swift | isProtectedLocation |
| qooViewer/Services/FileItems/FileItems.swift | isSameEntry |
| qooViewer/Services/FileItems/FileItems.swift | isSameItemOrInside |
| qooViewer/Services/FileItems/FileItems.swift | itemExists |
| qooViewer/Services/FileItems/FileItems.swift | keepingBoth |
| qooViewer/Services/FileItems/FileItems.swift | lockedItems |
| qooViewer/Services/FileItems/FileItems.swift | makeAlias |
| qooViewer/Services/FileItems/FileItems.swift | makeAliases |
| qooViewer/Services/FileItems/FileItems.swift | mayOverlap |
| qooViewer/Services/FileItems/FileItems.swift | merge |
| qooViewer/Services/FileItems/FileItems.swift | modificationDateToleranceNanoseconds |
| qooViewer/Services/FileItems/FileItems.swift | moveItem |
| qooViewer/Services/FileItems/FileItems.swift | moveToTrash |
| qooViewer/Services/FileItems/FileItems.swift | movingIsBlockedByLock |
| qooViewer/Services/FileItems/FileItems.swift | namesDifferOnlyInCaseOrNormalization |
| qooViewer/Services/FileItems/FileItems.swift | nanoseconds |
| qooViewer/Services/FileItems/FileItems.swift | overlaps |
| qooViewer/Services/FileItems/FileItems.swift | place |
| qooViewer/Services/FileItems/FileItems.swift | preflight |
| qooViewer/Services/FileItems/FileItems.swift | protectedLocationKeys |
| qooViewer/Services/FileItems/FileItems.swift | protectedPaths |
| qooViewer/Services/FileItems/FileItems.swift | recoverAtLaunch |
| qooViewer/Services/FileItems/FileItems.swift | relock |
| qooViewer/Services/FileItems/FileItems.swift | removalRefusal |
| qooViewer/Services/FileItems/FileItems.swift | removeTransferredSource |
| qooViewer/Services/FileItems/FileItems.swift | rename |
| qooViewer/Services/FileItems/FileItems.swift | replaceHolderPrefix |
| qooViewer/Services/FileItems/FileItems.swift | replaceRefusal |
| qooViewer/Services/FileItems/FileItems.swift | replacedIntoTrash |
| qooViewer/Services/FileItems/FileItems.swift | replacedItemOverlaps |
| qooViewer/Services/FileItems/FileItems.swift | replacingIsBlockedByLock |
| qooViewer/Services/FileItems/FileItems.swift | resolveDestination |
| qooViewer/Services/FileItems/FileItems.swift | resolved |
| qooViewer/Services/FileItems/FileItems.swift | restoreFromTrash |
| qooViewer/Services/FileItems/FileItems.swift | restoreReplacedItem |
| qooViewer/Services/FileItems/FileItems.swift | setLocked |
| qooViewer/Services/FileItems/FileItems.swift | sourceChangeCheck |
| qooViewer/Services/FileItems/FileItems.swift | sourceChanged |
| qooViewer/Services/FileItems/FileItems.swift | transfer |
| qooViewer/Services/FileItems/FileItems.swift | trashTimeout |
| qooViewer/Services/FileItems/FileItems.swift | withLocksLifted |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | addBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | availableCapacity |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | begin |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | checkNameFits |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | checkNotInsideSource |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | checkWritable |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | countsBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | deepestRelativePath |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | excludeBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | existingAncestor |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | finishEntry |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | finishItem |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | freeSpaceMargin |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | init |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | itemsWithNamesTooLong |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | largestFile |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | lastReportedAt |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | lock |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | longestName |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | maxPathBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | maximumFileSize |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | mutate |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | nameByteLimit |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | nameBytesAtDestination |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | note |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | progress |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | requiredBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | resultingPathBytes |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | sentFirstBytesOfItem |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | sink |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | startEntry |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | startItem |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | updateInterval |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | walk |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | willBeCloned |
| qooViewer/Services/FileItems/FileOperationTypes.swift | applyToRemaining |
| qooViewer/Services/FileItems/FileOperationTypes.swift | birthNanoseconds |
| qooViewer/Services/FileItems/FileOperationTypes.swift | birthSeconds |
| qooViewer/Services/FileItems/FileOperationTypes.swift | cancellation |
| qooViewer/Services/FileItems/FileOperationTypes.swift | completedBytes |
| qooViewer/Services/FileItems/FileOperationTypes.swift | completedItems |
| qooViewer/Services/FileItems/FileOperationTypes.swift | conflictPolicy |
| qooViewer/Services/FileItems/FileOperationTypes.swift | conflictResolver |
| qooViewer/Services/FileItems/FileOperationTypes.swift | currentItemName |
| qooViewer/Services/FileItems/FileOperationTypes.swift | deleted |
| qooViewer/Services/FileItems/FileOperationTypes.swift | destination |
| qooViewer/Services/FileItems/FileOperationTypes.swift | device |
| qooViewer/Services/FileItems/FileOperationTypes.swift | didReplace |
| qooViewer/Services/FileItems/FileOperationTypes.swift | expectedIdentities |
| qooViewer/Services/FileItems/FileOperationTypes.swift | failures |
| qooViewer/Services/FileItems/FileOperationTypes.swift | fraction |
| qooViewer/Services/FileItems/FileOperationTypes.swift | handler |
| qooViewer/Services/FileItems/FileOperationTypes.swift | hasMoreItems |
| qooViewer/Services/FileItems/FileOperationTypes.swift | identity |
| qooViewer/Services/FileItems/FileOperationTypes.swift | init |
| qooViewer/Services/FileItems/FileOperationTypes.swift | inode |
| qooViewer/Services/FileItems/FileOperationTypes.swift | isCompleteSuccess |
| qooViewer/Services/FileItems/FileOperationTypes.swift | isMove |
| qooViewer/Services/FileItems/FileOperationTypes.swift | isSingleItem |
| qooViewer/Services/FileItems/FileOperationTypes.swift | longNameResolver |
| qooViewer/Services/FileItems/FileOperationTypes.swift | matches |
| qooViewer/Services/FileItems/FileOperationTypes.swift | name |
| qooViewer/Services/FileItems/FileOperationTypes.swift | of |
| qooViewer/Services/FileItems/FileOperationTypes.swift | original |
| qooViewer/Services/FileItems/FileOperationTypes.swift | originalURL |
| qooViewer/Services/FileItems/FileOperationTypes.swift | policy |
| qooViewer/Services/FileItems/FileOperationTypes.swift | progress |
| qooViewer/Services/FileItems/FileOperationTypes.swift | protectedFromReplacing |
| qooViewer/Services/FileItems/FileOperationTypes.swift | reason |
| qooViewer/Services/FileItems/FileOperationTypes.swift | receipts |
| qooViewer/Services/FileItems/FileOperationTypes.swift | renamed |
| qooViewer/Services/FileItems/FileOperationTypes.swift | replacedItemIdentity |
| qooViewer/Services/FileItems/FileOperationTypes.swift | replacedItemInTrash |
| qooViewer/Services/FileItems/FileOperationTypes.swift | report |
| qooViewer/Services/FileItems/FileOperationTypes.swift | restored |
| qooViewer/Services/FileItems/FileOperationTypes.swift | skipped |
| qooViewer/Services/FileItems/FileOperationTypes.swift | source |
| qooViewer/Services/FileItems/FileOperationTypes.swift | totalBytes |
| qooViewer/Services/FileItems/FileOperationTypes.swift | totalItems |
| qooViewer/Services/FileItems/FileOperationTypes.swift | trashURL |
| qooViewer/Services/FileItems/FileOperationTypes.swift | unlockingLocked |
| qooViewer/Services/FileItems/FileOperationTypes.swift | unprocessed |
| qooViewer/Services/FileItems/FileOperationTypes.swift | url |
| qooViewer/Services/FileItems/FileOperationTypes.swift | wasCancelled |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | document |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | forget |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | init |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | load |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | loadLocked |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | lock |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | mutate |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | pendingBackupCount |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | presence |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | record |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | recoverAll |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | removeHolderIfEmpty |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | saveLocked |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | shared |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | details |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | detailsLoading |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | loadDetails |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | nameFromFileName |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | readsDetails |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | failureTitle |
| qooViewer/Services/FileBrowser/OpenWithApplications.swift | applications |
| qooViewer/Models/ComicInfo.swift | (ファイルの先頭) |
| qooViewer/Services/BookExportShared.swift | (ファイルの先頭) |
| qooViewer/Services/ComicInfoXML.swift | (ファイルの先頭) |
| qooViewer/Services/EffectivePageOrder.swift | (ファイルの先頭) |
| qooViewerTests/ArchiveClassificationTests.swift | (ファイルの先頭) |
| qooViewerTests/ItemChangesTimingTests.swift | (ファイルの先頭) |
| qooViewerTests/FileBrowser/MainThreadIconReadTests.swift | openWithNamesLoadOffMain を足した(表 2 の 22) |
| qooViewer/Services/Identity/ItemFacts.swift | mountVolume |
| qooViewer/Services/Identity/ItemStatus.swift | isOnRecordedVolume |
| qooViewer/Services/AutoRename/AutoRenameService.swift | anchors |
| qooViewer/ViewModels/CollectionStore.swift | scheduleExistenceRefresh |
| qooViewer/ViewModels/NonBookFolderSweeper.swift | sweep |
| qooViewerTests/Identity/ItemStatusTests.swift | onRecordedVolume を足した |
| scripts/ledger/identity.py | material_readers(表 1 の 8 の最後の文 ―― 窓口の同定の材料を読む窓口の外の関数を処置の表の項目に) |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | hasTrash |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | live |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | moveIntoTrash |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | pseudoTrash |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | recycle |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | replaceJournal |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | trashItemSynchronously |
| qooViewer/Services/FileSystem/ItemChanges.swift | copyItem |
| qooViewer/Services/FileSystem/ItemChanges.swift | entryNames |
| qooViewer/Services/FileSystem/ItemChanges.swift | exclusiveRename |
| qooViewer/Services/FileSystem/ItemChanges.swift | isTransientRemovalFailure |
| qooViewer/Services/FileSystem/ItemChanges.swift | itemExists |
| qooViewer/Services/FileSystem/ItemChanges.swift | liftWriteProtection |
| qooViewer/Services/FileSystem/ItemChanges.swift | move |
| qooViewer/Services/FileSystem/ItemChanges.swift | pathLimit |
| qooViewer/Services/FileSystem/ItemChanges.swift | remove |
| qooViewer/Services/FileSystem/ItemChanges.swift | removePartialWrite |
| qooViewer/Services/FileSystem/ItemChanges.swift | renameCheckingDestinationFirst |
| qooViewer/Services/FileSystem/ItemChanges.swift | retryingTransientRemoval |
| qooViewer/Services/FileSystem/ItemChanges.swift | synchronize |
| qooViewer/Services/FileSystem/ItemChanges.swift | trash |
| qooViewer/Services/FileSystem/ItemChanges.swift | trashNow |
| qooViewer/Services/FileSystem/ItemChanges.swift | writeAlias |
| qooViewer/Services/FileSystem/MoveVerification.swift | fileSize |
| qooViewer/Services/FileSystem/MoveVerification.swift | init |
| qooViewer/Services/FileSystem/MoveVerification.swift | looksIdentical |
| qooViewer/Services/FileSystem/MoveVerification.swift | sourceWasModified |
| qooViewer/Services/FileSystem/MoveVerification.swift | stamp |
| qooViewer/Services/FileSystem/MoveVerification.swift | treeSummary |
| qooViewer/Services/FileSystem/MoveVerification.swift | windowSize |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1 | (自動のテストなし: make-plan.py --count 247da6e3 で数える。表 7) | 手元の数え |
| 2 | (自動のテストなし: 全体のテストと、段 2〜5 で数えた関数の画面の実機の目視。表 7) | 実機(メインから外した確かめの表示の順は画面でしか見えない。使い捨てボリュームの合成名の本で、GUI の操作が要るので事前に声かけ) |
| 2 | aBookWithoutFactsHasNoFingerprint(事実の無い本には指紋が無く、記録した指紋と比べても差し替えなし)。テストの本(`FixtureBook.load`)は開く経路と同じく事実を添える | CI |
| 3 | renameBeginsOnlyAfterOffMainCheck(確かめの答えの前に一覧が変わったら始めない。メインで lstat しない) | CI |
| 4 | pathBarUsesVolumeNameReadOffMain(読む前は綴りの名前、読んだ後は表示名) | CI |
| 5 | backupFolderPathsCheckedOffMain(落とす決まりが今と同じ ―― 繋がっていないボリューム・ネットワークは入れ、ローカルで無いものだけ落とす) | CI |
| 6 | launchDocumentsLoadOffMain(作る所では読まない。読む前のストアから書き出した規則がファイルの中身 ―― 使う所が待つ。メインの外で読んだ中身が今と同じ) | CI |
| 7 | terminationCleanupOffMain(終了の片付けがメインの外で済み、上限で待つのをやめる) | CI |
| 8 | placeAnnouncesChange(本の書き出しと表紙の書き出しのどちらも、置いた後に FileSystemChange の created を出す) | CI |
| 9 | headerReadsUseStagingOnNetworkVolume(動画の形式の見分けと寸法の 3 か所の読みがネットワーク扱いのボリュームで読み込み層を通り、答えが今と同じ。写した後の確かめは読み込み層を通さない ―― 表 2 の 9、速さは WriteSideTimingTests の copiesWithVerification) | CI |
| 17 | localReadsGoThroughReader(手元の 7z・rar・PDF を窓口の読み手で開き、全部の 7z・rar・PDF のフィクスチャでページの一覧・中身・描画が読み手を通らない読み方 ―― パッケージのメモリの口・CGPDFDocument(url) ―― と同じ) | CI |
| 17 | localImageHeaderGoesThroughReader(画像ファイルの寸法・サムネイルが窓口の読み手で読まれ、ファイルを丸ごと読んだときと同じ) | CI |
| 17 | rarReadFailureIsAnErrorNotAShorterList(手元の rar ―― pread の読み手 ―― の読みの失敗が短い一覧でなくエラーになる) | CI |
| 17 | zipVerificationCountsWithOwnReader(圧縮した zip の確かめが自前の読み手で ZIPFoundation と同じ数を数える) | CI |
| 18 | openWithIconsLoadOffMain(最初は 16pt の種類の絵で、読み終えるとアプリの絵 ―― 描き終えた画素 ―― になる) | CI |
| 18 | aliasBadgeLoadsOffMain(バッジはメインの外で読み終えると出る) | CI |
| 22 | openWithNamesLoadOffMain(最初は名前がファイル名からで bundle id が無く、読み終えると bundle id が付き、名前は以前メインで読んでいた `displayName(atPath:)` と同じ) | CI |
| 19 | aBookWithoutFactsRecordsNoIdentifier(実在するフォルダの本でも、事実が無ければ識別子は nil、記録は手がかり不足) | CI |
| 20 | tagWriteFailureReasonUsesRepresentativeErrno(書き込みの失敗の理由は窓口の失敗の意味の代表の errno) | CI |
| 21 | failureReasonComesFromItemProblem(errno ごとの失敗の文が今と同じで ENOTDIR だけ「項目が見つかりませんでした。」になること、完全に削除・ゴミ箱・複製のフォルダの読み取り・展開の失敗の理由が表示言語の短い文になること) | CI |
| 10 | volumeListMatchesBetweenSkipHiddenAndDontBrowse(2 つの絞り方の顔ぶれを比べる) | CI |
| 11 | volumeNameIsLocalizedEverywhere | CI |
| 12 | availableCapacityIsTheLargerOfTheTwo(2 つの値の大きい方。書き出し・下調べ・ストアが同じ口を読む。読み込み層の開くときの確かめは同じ窓口の static の口 `FileAccess.availableCapacity(of:)` を読む ―― 非公開の関数なのでテストは口の答えまで。裏の取り寄せは statfs のまま) | CI |
| 13 | watchOnNetworkVolumeDoesNotBlock(ネットワーク扱いのボリュームのフォルダを見張っても、作るのを待たずに返る ―― 今の FolderChangeWatcherTests の模擬) | CI |
| FileSystem | runStartsWhilePoolIsBlocked | CI |
| FileAccess | infoMatchesLstatAndStat(取っ手のメソッドの代表。取っ手を閉包の外へ持ち出せないことはコンパイラが止める ―― 表 7 の実測で、自動のテストは置かない) | CI |
| Cancellation | cancellationReachesBody(今の FileIO のテストを移す) | CI |
| ItemInfo | infoMatchesLstatAndStat(上と同じ)と infoMatchesResourceValues(totalSize・allocatedSize・added・typeDescription・nameOnDisk が今の resourceValues と同じ)と permissionsAllowWritingMatchesModeBits | CI |
| ItemProblem | itemProblemFromErrnoAndNSError(機能が今分けている番号 ENOENT・ENOTDIR・EACCES・EPERM・EEXIST・ENOSPC・ENOTSUP・ELOOP・EINVAL・EIO・ETIMEDOUT と NSFileNoSuchFileError・NSFileReadNoPermissionError・NSFileReadCorruptFileError の写し方) | CI |
| ItemProblem | itemProblemFromErrnoAndNSError(段 6 の見直し(2026-12-18、依頼者「よい」): EXDEV は `.crossesVolumes`) | CI |
| setInfo | setInfoDateAndTags | CI |
| setInfo | setInfoLockAndPermissions(段 6 の見直し(2026-12-18、依頼者「よい」): ロックは項目そのもの、アクセス権はリンクの先へ ―― 今の setLocked・liftWriteProtection のテストを口へ) | CI |
| ListOptions | listMatchesEachExistingReading(上と同じ) | CI |
| 一覧の失敗の文 | listingFailuresKeepFoundationText(「無い」「許可が無い」は名前で、ほかは Foundation の文のまま) | CI |
| 自動リネームの走査 | listMatchesEachExistingReading(走査そのものの既存のテストは無い。今の `directoryEntryNames`(readdir)+ 項目ごとの lstat を、`list(includesHidden, includesSystemCompanions)`(窓口の中は readdir)+ `[.kind, .flags]`(lstat)に置き換えただけで、飛ばす項目(記号リンク・UF_HIDDEN・lstat できないもの)の判定は同じ。同じ項目・同じ種類とフラグになることは ItemInfoTests の listMatchesEachExistingReading(readdir と同じ項目)と欄の比較(lstat と同じ種類・フラグ)で確かめる) | CI |
| VolumeInfo | volumeOfDisposableVolume(上と同じ) | CI |
| VolumeTraits | volumeTraitsTable(下と同じ) | CI |
| run | runStartsWhilePoolIsBlocked(今の FileIOTests の「プールが塞がっていても走り出す」を run へ移す) | CI |
| withDeadline | deadlineStopsWaiting(今の FileIOTests の期限の 3 つ ―― deadlineStopsWaiting・deadlineForwardsCallerCancellation・deadlineReturnsTheResultWhenFastEnough ―― を移す) | CI |
| withDeadline | deadlineStopsWaiting(段 6 の実装: 期限の失敗は窓口の答え `ItemProblem.timedOut` ―― 期待する型を変えた。利用者の項目の操作の文は `FileItems.failure` が `FileOperationError.timedOut` へ写すので同じ) | CI |
| onCurrentThread | onCurrentThreadCallers(いまのスレッドで走る ―― 今の DocumentFolder の onMainThread のテストを移す。呼ぶ所がストアを開く所の 5 か所だけかは scripts/ci/check-api-bans.py の Q41 の行) | CI |
| fileURL | fileURLDoesNotTouchFileSystem(実在しないパスで向きのとおりの URL。取っ手の fileURL はフォルダ・ファイル・フォルダへのリンク・無いパス・末尾の `/` で今の `URL(fileURLWithPath:)` と同じ) | CI |
| withoutDownloading | datalessPolicyIsScopedToTheRead(取っ手の withoutDownloading の中だけ方針が変わり、抜けたら戻る) | CI |
| volumeDetails | volumeOfDisposableVolume(上と同じ) | CI |
| hasTrash | trashFallsBackWithoutTrash(上と同じ) | CI |
| 枠組みに URL で読ませる・書かせる | frameworkURLHoldsAccessScope(上と同じ) | CI |
| 暗黙にファイルへ触る URL の作り方 | fileURLDoesNotTouchFileSystem(上と同じ) | CI |
| handOff | accessScopeEndsOnRelease(上と同じ。受け渡しの後に閉じる) | CI |
| FileItems | transferCopyAndMoveMatchExisting(今の FileOperations のテスト一式 ―― FileOperationServiceTests・FileOperationMergeTests・FileOperationVolumeTests・ArchiveOperationTests ―― を窓口の口へ移し、期待値は変えない) | CI |
| transfer | transferCopyAndMoveMatchExisting(今の copy・move のテストを 1 つの口へ移す) | CI |
| rename | renameCaseOnlyAndExclusive(大文字小文字だけ・正規化だけ・exFAT の使い捨てボリューム) | CI |
| createFolder(項目) | createFolderNotifiesChange | CI |
| makeAliases | makeAliasesFinderName | CI |
| moveToTrash | trashFallsBackWithoutTrash(下と同じ) | CI |
| restoreFromTrash | trashFallsBackWithoutTrash(同じテストで戻す) | CI |
| deletePermanently | deletePermanentlyAbsorbsTransientFailure | CI |
| place | placeReplacesExisting(今の placeExportedFile と ShelfCoverArchive の置き方) | CI |
| compress | avoidsCollisions(今の ArchiveOperationTests を口へ移す) | CI |
| extract | skipsAppleDoubleAndSymbolicLinks(今の ArchiveOperationTests を口へ移す) | CI |
| removalRefusal | preflightQueriesMatchExisting(removalRefusal・isMergeableFolder はテストが無いので足す。ほかの問い合わせは FileOperationServiceTests・FileOperationVolumeTests の部分を口へ移し、期待値は変えない) | CI |
| recoverAtLaunch | putsBackAnItemLeftBehind(ReplaceBackupJournalTests を口へ移す) | CI |
| 名前の変更と 1 つの移動 | renameCaseOnlyAndExclusive(上と同じ) | CI |
| フォルダの作成 | createFolderNotifiesChange(上と同じ)と createFolderIntermediate | CI |
| 書き上げたファイルを置く | placeReplacesExisting(上と同じ) | CI |
| 消す | deletePermanentlyAbsorbsTransientFailure(上と同じ)と removeRecursively | CI |
| ロック(変更不可の印) | setInfoDateAndTags(上と同じ)と既存の FileOperations のロックのテスト | CI |
| info | infoMatchesLstatAndStat(リンク・フォルダ・パッケージ・エイリアス・消えた項目で、辿る・辿らないの答えが今の lstat/stat/fileExists/resourceValues と同じ) | CI |
| list | listMatchesEachExistingReading(4 つのオプションの組み合わせごとに、今の enumerator・contentsOfDirectory・readdir と同じ項目) | CI |
| forEachItem | forEachItemStopsOnCancellation(区切りごとの中止) | CI |
| read | readReturnsWholeAndRange(写像しない。表紙の元画像の置き場の読みだけ文書の窓口が写像する ―― documentReadMapsCoverSources) | CI |
| openForReading | remoteBookMatchesLocal(ネットワーク扱いのボリュームの書庫を `makeArchiveReader` → `FileSystem.openForReading` で読み、ローカルと同じページ一覧・バイト列。段 4b の実装では移さずに NetworkVolumeReadingTests のまま使った ―― 移す名前の新しいテストは作らない) | CI |
| openForReading | remotePDFMatchesLocal(PDF も同じく `openPDFDocument` → `openForReading`) | CI |
| openForReading | localReadsGoThroughReader(手元の書庫と PDF も読み手で読み、読み手を通らない読み方と同じ ―― ReadableFileTests) | CI |
| openForReading | readsOnceWithoutFollowingLinks(段 6 の見直し(2026-12-18、依頼者「よい」): `followingLinks: false` はリンクを開かず、`readsOnce` はネットワーク扱いのボリュームでも一時の写しを作らない) | CI |
| frameworkURL | frameworkURLHoldsAccessScope | CI |
| write | writeAtomicallyLeavesNoPartialFile | CI |
| openForWriting | openForWritingModes | CI |
| createFolder | createFolderIntermediate | CI |
| move | moveNeverReplacesOnEveryFileSystem(使い捨てボリュームの APFS・HFS+・exFAT。exFAT は RENAME_EXCL が使えない ―― スキームの Pre-action の scripts/test/test-volumes.sh) | CI |
| move | moveReplacingModes(段 6 の見直し(2026-12-18、依頼者「よい」): `.overwriting` は大文字小文字だけの名前の変更、`.replaceItem` は置き換え、別のボリュームへは `.crossesVolumes` を投げる ―― 今の FileOperationVolumeTests の部分を口へ) | CI |
| copy | copyMatchesFileCopyEngine(今の FileOperations のテストを移す) | CI |
| copy | copyItemReportsChangedWhileCopying(段 6 の見直し(2026-12-18、依頼者「よい」): 元が運ぶ間に変わると `.changedWhileCopying` を投げ、`FileItems` の結果の文が今と同じ) | CI |
| copy | copyEngineRefusesToOverwrite(段 6 の実装: 写す手順 `FileCopyEngine.copy` の失敗は窓口の答え ―― 期待する型を `FileOperationError` から `ItemProblem.exists` へ。見える文は `FileItems.failure` が写すので同じ) | CI |
| synchronize | synchronizeFlushesWrittenZip(圧縮した zip が今と同じバイト列で、末尾の確かめが通る ―― 今の ArchiveOperationTests を口へ) | CI |
| makeArchiveReader | archivePartReadsThroughWindow(今の書庫の読み取り・展開・圧縮のテスト一式 ―― ArchiveReaderTests・ArchiveOperationTests ―― を移した置き場で、期待値は変えない) | CI |
| remove | removeRecursively | CI |
| remove | removeScopes(段 6 の見直し(2026-12-18、依頼者「よい」): `.fileOnly`・`.emptyFolderOnly` が空でないフォルダを消さない) | CI |
| remove | removeRetriesTransientFailures(段 6 の見直し: EPERM・EBUSY は試し直し、ENOTEMPTY・EACCES は試し直さない ―― 試し直しを切り出した `FileSystem.retryingTransientRemoval` へ失敗を差し込んで) | CI |
| trash | trashFallsBackWithoutTrash(今の TrashAvailability と FileOperationService のゴミ箱のテストを移す。本物のゴミ箱には触れず、差し替え口 FileOperationEnvironment の代わりのゴミ箱で) | CI |
| trash(置き換えの退避) | trashFallsBackWithoutTrash(同じテスト。置き換えの退避を送る経路) | CI |
| linkTarget | linkTargetRelativeAndAbsolute | CI |
| resolveAlias | resolveAliasToFile | CI |
| extendedAttribute | extendedAttributeRoundTrip | CI |
| setExtendedAttribute | extendedAttributeRoundTrip(同じテスト) | CI |
| volumeIdentifier | volumeIdentifierMatchesMountTable(今の MountTable.volumeIdentifier と同じ値) | CI |
| submit | submitRunsWithoutWaiting | CI |
| temporaryFile | temporaryFileKinds(置き場が今と同じ) | CI |
| bookmark | bookmarkThenResolve | CI |
| resolveBookmark | resolveBookmarkBackgroundDoesNotMount(今の BookmarkResolution の取り決め `.withoutMounting`・`.withoutUI`) | CI |
| beginAccess | accessScopeEndsOnRelease(今の SecurityScopedHandoffTests を移す) | CI |
| volume | volumeOfDisposableVolume | CI |
| volumes | volumesMatchesMountTable(今の MountTable の答えと同じ。areOnSameVolume・isOnDisconnectedVolume・isMountPoint・containsMountPoint も)と pathHelpersMatchMountTable(PlaceKey へ移した文字列の関数が今の MountTable と同じ答え) | CI |
| unmount | (自動のテストなし: テストのホストはボリュームを付けられず、スキームの前処理で付けた使い捨てボリュームを外せるかも確かめていない。今も自動のテストは無い。口は今の `VolumeUnmounting` の 1 行をそのまま移す) | 実機(ファイルブラウザのツリーの取り出しボタン。使い捨てボリュームで、GUI の操作が要るので事前に声かけ) |
| volumeChanges | volumeChangesFollowWorkspaceNotices(知らせの中心を差し替えるテストの口で、マウント・取り外し・改名の知らせを流して届くことを確かめる) | CI |
| canTrash | canTrashMatchesOperation(テストの口でゴミ箱を無しにすると、確認に使う答えと moveToTrash の動きが同じになる) | CI |
| prepareAtLaunch | prepareAtLaunchSweepsStaleSessions(今の TemporaryFileStoreTests の部分を移す)と temporaryUsageCountsSessionAndStale | CI |
| bookmarkRecordedPath | bookmarkRecordedPathWithoutResolving | CI |
| 14 | placedSaveAnnouncesChange(画像の保存・保存データと規則の書き出しが、置き換え用のフォルダで書き上げて置き、知らせを出す) | CI |
| 15 | localGrantsResolveOffMainAtLaunch(作った直後は開いていない・状態は「解決中」、待った後は覆い、accessGained を 1 回送る) | CI |
| 16 | aBookWithoutFactsRecordsNoBookmark(実在するフォルダの本でも、事実が無ければブックマークは nil、記録は手がかり不足) | CI |
| watch | watchReportsCreateRenameRemove(今の FolderChangeWatcherTests を移す)と watchResumesFromPosition(currentWatchPosition で控えた位置から張り直して、その間の変化が届く) | CI |
| 実行の場 | runStartsWhilePoolIsBlocked(上と同じ)と、前後の計測 FileSystemTimingTests(1 万項目の一覧・項目の情報) | CI |
| 項目の情報 | infoMatchesLstatAndStat(上と同じ) | CI |
| 一覧 | listMatchesEachExistingReading(上と同じ)と FileSystemTimingTests | CI |
| 読む | readReturnsWholeAndRange(上と同じ)と headerReadsUseStagingOnNetworkVolume | CI |
| 書く | writeAtomicallyLeavesNoPartialFile(上と同じ) | CI |
| 写す・ゴミ箱(作る・移す・消すは下の組で数える) | moveNeverReplacesOnEveryFileSystem(上と同じ)と既存の FileOperations のテスト一式 | CI |
| リンクとエイリアス | linkTargetRelativeAndAbsolute(上と同じ) | CI |
| 拡張属性とタグ | extendedAttributeRoundTrip(上と同じ) | CI |
| 許可 | accessScopeEndsOnRelease(上と同じ) | CI |
| ボリューム | volumesMatchesMountTable(上と同じ) | CI |
| ボリュームの種類の分岐 | volumeTraitsTable(種類ごとの性質が、今の分岐の答えと同じ ―― smbfs・nfs・webdav・afpfs・apfs・hfs・msdos・exfat) | CI |
| 見張り | watchReportsCreateRenameRemove(上と同じ) | CI |
| 一時の場所 | temporaryFileKinds(上と同じ) | CI |
| ItemFacts.mountVolume | onRecordedVolume(使い捨てボリュームの上の項目と根で同じ同定を返す) | CI |
| ItemStatus.isOnRecordedVolume | onRecordedVolume(記録の UUID と同じときだけ true、根ごとに 1 回だけ読む、外付けの根の下でなければ true、繋がっていない名前の下は false) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | パッケージの中のファイル操作(ZIPFoundation 75 handle・73 attr、Unrar.swift 83 handle・48 attr、SevenZip.swift 17 handle、StackNestViewerKit 4、qooMeta 4)。アプリから渡す所(URL か位置を指定して読む取っ手)だけを窓口の `frameworkURL`・`openForReading` にする | 台帳 occ.tsv の pkg/ の行(247da6e3)。パッケージは外のリポジトリ・フォーク(docs/11)で、中を変えるには上流への変更が要る |
| 先送り | ビューアの書庫・PDF の読みを actor の外へ出すこと(応答しない共有で協調スレッドを塞ぐ)。`makeArchiveReader` と `openPDFDocument`(と `NestedArchiveResolver`)を「開いた本」へ育て、本ごとの順番の場所・優先度(StackNest の 4 段階)・`run(優先度) { 部品 in … }` で頼む形にし、ビューア・PDF の書き出し・8 つの機能を移す。動き方が変わるので、この計画(動き方を変えない共通化)とは別の計画にする(依頼者 2026-12-17) | 2026-12-17 の検討(この計画の「## 引き継ぎ」)。`RemoteArchiveReading.pageData(at:priority:)`・`StackNestRequestGate` |
| 根拠を求められた判断 | 写した後の確かめ(`MoveVerification.looksIdentical`)は読み込み層を通さず、窓口の中の素の読み `LocalFileSource` で読む(表 2 の 9 から外した。取っ手は通さない ―― 確かめは `FileCopyEngine` の中の手順で、読み方は窓口の中で決まる) | 依頼者 2026-12-18「よい」。WriteSideTimingTests の copiesWithVerification(256 KB × 200、-O、5 回の中央値): 段 4 は手元 1.98〜2.01 s・ネットワーク扱い 1.91〜1.98 s、読み込み層で窓ごとに開くと 2.93 s・20.2 s、1 ファイル 1 回だけ開いても 2.38 s・7.63 s、素の読みで 1.90 s・1.92 s。原因は読み込み層が開くたびに空きを確かめること(`hasRoomForStaging`、約 15 ms)で、確かめは各範囲を 1 回読むだけなので読み直しの得が無い |
| 根拠を求められた判断 | PDFKit(PDF の目次と Info)・QuickLook・AVFoundation・NSWorkspace のアイコンは、窓口の読み手を受け取れないので今のまま場所を渡す(ネットワーク上の PDFKit は今と同じく読み込み層を通らない) | 依頼者 2026-12-17(「PDFKit が読み手を受け取れない機能についてのみ、共通部品の読み込みを使わずに直接開かせる」「できないものはできないのだから、PDFKit に揃えるしかない」)。PDFKit は場所か全体のデータしか受け取らない(GB の PDF をメモリに載せられない) |
| 根拠を求められた判断 | 表 2 の 17 の速さ: 書庫・PDF は計測した(差 1% 未満)。画像の寸法・サムネイルは測らない。ネットワークで往復が減ることも改めて測らない | 依頼者 2026-12-17(「画像単体なんてたかが知れているから、わざわざ実測するまでもない」「ネットワークで往復云々は過去に実測したから今の実装になっている」)。計測: scratchpad の bench(120 ページ・約 360MB、5 回交互) |
| 範囲外 | 分割された rar(新しくサポートしない。窓口の読み手では unrar が次の巻を自分で開けない) | 依頼者 2026-12-17「元から非サポート」。RarArchiveReader.swift の `entriesInArchiveOrder` のコメント「分割された書庫は扱わない」 |
| 範囲外 | XPC サービス NetworkVolumeConnector の `NetFSMountURLAsync`(マウント 6 参照) | 別のプロセス・別のターゲット。アプリのモジュールの型を使えない |
| 範囲外 | ファイルに触らない NSWorkspace の口(開く・Finder で表示・種類のアイコン・既定のアプリの設定)と QLPreviewPanel(QL 層 open 53)。ファイルの中身・情報を読まず、ほかのアプリ・システムの画面へ渡す。ファイルに触る 3 つ(`icon(forFile:)`・`urlForApplication(toOpen: URL)`・`urlsForApplications(toOpen: URL)`)は範囲の中(表 4 の 枠組みに URL で読ませる・書かせる) | 台帳の層 WS・QL の判定(symbols.tsv)と、FileBrowserSystemIcon.swift:23・FileBrowserLinkResolver.swift:20 の記録(icon(forFile:) は応答しない共有で 30 秒止まる) |
| 台帳の漏れ | 書庫のパッケージを URL で開く所(`Archive(url:accessMode:)`・`SevenZip.Archive(fileURL:)`・`Unrar.Archive(fileURL:)`)は外部シンボルではなく、範囲の中のパッケージの関数の呼び出しなので、層 FS の行に出ない。表 1 の 8 の検査は calls.tsv でパッケージのファイル操作の関数を呼ぶアプリの関数も拾う | grep と台帳の突き合わせ(2026-12-17): grep にだけ出たファイルはコメントと名前の一致だけで、漏れはこの形だけ |
| 根拠を求められた判断 | 取っ手を `~Copyable` の借用で渡すと、逃がす閉包(DispatchQueue.async・Task)で捕まえたときコンパイラが診断ではなく異常終了(signal 6「Found ownership error」)で止まる。止まることは保証されるが、直す人には何が悪いか分からない | 2026-12-17 の実測(Swift 6.4.4、scratchpad の probe/a.swift)。写して持ち出すと「implicit conversion to 'Access?' is consuming」の診断。逃がさない閉包の中で捕まえるのは通る |
| 根拠を求められた判断 | 一覧の読み方の統一(表 4 の 一覧)で、contentsOfDirectory が `._*` を落とすという今のコードの記述(FileCommands.swift:853)は窓口のテスト listMatchesEachExistingReading で実測して確かめる。違えば表 4 の残る差を直して伺う | FileCommands.swift:853 のコメント |
| 根拠を求められた判断 | 利用者に見せる区分 `VolumeLocation`(`.thisMac`・`.network`)は機能へ見せる。これはボリュームの種類・ファイルシステムではなく画面の文言が利用者に見せている区分なので、Q40(種類を足し外ししても機能が変わらない)に反しない ―― 新しい種類は窓口の表でどちらかに入る。画面の文言がネットワークボリュームを名指しているため(AutoRenameSettingsWindow.swift:530・552、HomeInspectorTagsSection.swift:517)。振る舞いの分岐は `VolumeTraits` で行い、ファイルシステムの種類(smbfs・nfs・webdav・afpfs・apfs・hfs・msdos・exfat)を足し・外しても機能は変わらない | 照合役の指摘 D(fs-commonization-plan-2026-12-17.review.md) |
| 根拠を求められた判断 | 要求 Q41 の「ファイルシステムへのアクセス」に、マウントの表の読み出し(`getmntinfo(MNT_NOWAIT)` ―― カーネルの表の写しを読み、どのボリュームにも問い合わせない)、セキュリティスコープの開閉(サンドボックスの許可の出し入れで、ファイルを読まない)、パスの組み立て(`URL(filePath:)`・向きを渡した `URL(fileURLWithPath:isDirectory:)`)を数えない。これらはメインで行う(今と同じ) | getmntinfo(3) の MNT_NOWAIT、CLAUDE.md の「`URL(fileURLWithPath:)` を向き無しで使わない」(向き無しだけが lstat する) |
| 根拠を求められた判断 | メインで行う例外を、ストアを開く前の 3 つの手順だけにした。段 8・段 10 で依頼者が残すと決めた起動の読み込み(規則・下書き)・移行・キャッシュの置き場は、画面を出すのに要らないので Q41 で外へ移す | 依頼者 2026-12-17「起動直後で、そのアクセスをしないとそもそも UI 表示すらできない、とかなら仕方ないが、そうでないならメインからのファイルシステムアクセスはしないにこしたことはない」。ストアはこの 3 つの後でないと開けない(QooViewerApp.swift:204 の `modelContainer` の組み立て) |
| 根拠を求められた判断 | メインで同期に触る所は、ボリュームを問わず触る 2 関数(表 2 の 2)とローカルだけで触る 3 か所(表 2 の 3〜5)と判断した(この洗い出しは漏れがある ―― 後で終了の時の `TemporaryFileStore.removeSessionDirectory` と、起動の `DocumentFolder.onMainThread` 8 か所のうち例外の全削除の 2 か所を除く 6 か所を表 2 の 6・7 に足した。揃えるのは段 2〜5 のコンパイラの一覧)。台帳の層 FS・VOL の参照のうち、外側に FileIO・onMainThread・nonisolated・actor・Task.detached などの閉包・宣言の無い 95 か所(38 ファイル)を機械で出し、セキュリティスコープの開閉(メインで行ってよい ―― 今と同じ)・知らせの購読・同じ行に FileIO のあるものを除いて読んだ | 2026-12-17 の洗い出し(scratchpad の main-candidates.txt) |
| 範囲外 | `standardizedFileURL`(15 関数。`/private` で始まるパスでは実在を見に行く)はパスを揃える処理で、同定の窓口(`PlaceKey.spelling`)と `identity-dispositions.tsv` の処置の対象のまま。この計画では窓口へ入れない | docs/16「同定の処置と記録の書き手」、メモ foundation-standardizedfileurl-private-prefix |
| 根拠を求められた判断 | 2026-12-17 の点検(依頼者「過剰に取り込んでいないか、漏れていないか」)で直した所: 過剰 ―― 止まらない口(マウントの表・スコープの開閉)まで取っ手を要るとしていた(今メインで行う 388 呼び出し・37 関数を async にすることになる)、機能の加減の数(サムネイルの同時数)を性質にしていた、テストの口の代わりのゴミ箱を吸収に入れていた(写す手順 FileCopyEngine は依頼者の決定で全体を吸収)。漏れ ―― 暗黙にファイルへ触る URL の作り方、枠組みに書かせる所、ファイルに触る NSWorkspace の 3 つ、Debug の制御口の見張り、`DatalessFiles` のダウンロードさせない読み方、ローカルだけメインで確かめる今の 3 か所 | 各行の根拠のファイルと行(表 1・表 4) |
| 根拠を求められた判断 | **段 6 の見直し(2026-12-18、依頼者「よい」)**: `FileItems` は窓口の外の共通部品へ出した(表 1 の 12)。操作の種類で分ける考え方は残り、次の文の「窓口の中」は「利用者の項目の操作の部品の中」と読む。以前の文: 窓口の中で、利用者のファイル・フォルダを作る・移す・写す・名前を変える・消す操作は `FileItems`、それ以外(読む・属性・作業ファイル)は `FileAccess` の口、と操作の種類で分けた(要求 Q39 は用途で分けることを許す)。分けるのは、利用者の項目の操作だけが変化の知らせ・受領書・置き換えの控え・取り消しの材料を要るため。機能が利用者の項目を `FileAccess` の作る・移す・写す・消すで直に変えていないことは、実装の後に台帳の calls.tsv で `FileAccess` の変える口を呼ぶ関数を引いて読んで確かめる | 2026-12-17 の依頼者の指摘「ファイル操作ではなく、ファイルシステムに関する操作全般」。`FileOperationService` を呼ぶ機能はファイルブラウザ・自動リネーム・書き出し(コンパイラの一覧)。利用者の項目を作る・移す・写す・名前を変える・消す所は、置く所まではすべて `FileOperationService` を通っている(台帳の変える操作 60 関数を読んだ)。通っていないのは出力先のフォルダに作る一時ファイルの作成と片付け(書き出し 3 形式の `BookExportViewModel`・`ExportArchiveWriter`・`PDFExporter`、表紙の書き出し `ShelfCoverArchive`)で、計画では窓口の temporaryFile と place へ移す。その場で属性を変える所(Finder タグ・自動リネームの拡張属性・書庫の取り出しの日時とアクセス権)は通っておらず、計画でも `FileAccess` の口へ移す(操作の種類で分ける) |
| 根拠を求められた判断 | 表 2 の 1(コードの量)と 2(メインから外す確かめの表示の順)は自動のテストを置かない。1 はテストではなく数え(make-plan.py --count)。2 は表示の順が画面でしか見えないので実機の目視(使い捨てボリュームの合成名の本、GUI の操作が要るので事前に声かけ) | make-plan.py の冒頭の説明「自動のテストが無い行は、その理由を書いて表 7 に残す」 |
| 先送り | 段 2〜5 で口を取っ手へ移したときにコンパイラが出す「閉包の外からの同期の口の呼び出し」で、メインで触る所の洗い出しを揃える(表 1 の 6・9)。計画の時点の洗い出しは台帳の行の上だけで、呼び出しの外側を辿り切れていない | 目処: 同期の口はすべて `borrowing FileAccess` を受け取るので、閉包の外の呼び出しはコンパイルが通らず、一覧は機械で全部出る(取っ手を逃がすと止まることは 2026-12-17 に実測、上の行)。出たものは表 2 と照らし、無いものは止めて伺う |
| 先送り | `run` の `Reach` で、触る先と今の選び方が食い違う所を段 1 で数えた: 段 1 は今の選び方をそのまま写した(`performInCacheLanes` → `.appContainerOnly`、`perform` → `.anyVolume`)。閉包が文書の窓口・キャッシュだけに触るのに `.anyVolume` の所は、正規表現の粗い数で 35 か所(キャッシュ 4 ファイル・表紙 3・下書き・corpus など)。選び直しは文書の窓口を取っ手の口へ移す段(段 5 書く)で、コンパイラの一覧から行う | 違いは同時に走る数だけで画面に出ない。段 5 で文書の窓口の口が `borrowing FileAccess` を受け取ると、閉包が何に触るかがコンパイラの一覧で機械で出る(正規表現より確か) |
| 見送り | `Reach` の選び直し(文書の窓口・キャッシュだけに触る閉包を `.appContainerOnly` へ)は段 5 でもしない。決まった 4 本の実行先は、キャッシュの**読み出し**(一覧のサムネイル)が互いを待たずに速く返るための場所で(review-fixes-2026-12-17 の表 2 の 6)、書き込み・刈り込み(キャッシュ全体を歩く)・消す仕事をそこへ載せると、読み出しがその後ろで待ち、`.soon` の仕事が `.userInitiated` で走る。今の選び方(読みは 4 本、書く側は投入ごと)を変える理由が無い | FileSystem.swift の `containerLanes` のコメント(400 枚の実測)。閉包の一覧は、段 5 で文書の窓口の書く口が取っ手を受け取った後に機械で出した(書く側 約 40 か所) |
| 見送り | `makeLink`(記号リンクを作る口)は作らない。アプリのコードに記号リンクを作る所が無い(テストは FileManager で作る) | `grep -rn "createSymbolicLink\|symlink(" qooViewer`(2026-12-18、0 件) |
| 見送り | **段 6 の見直し(2026-12-18、依頼者「よい」)**: 取り消し ―― 利用者の項目の手順を窓口の外へ出すので、`move`(`Replacing`・`crossesVolumes`)・`remove`(`RemoveScope`)・`copyItem` の口へ書き換える(表 3)。以前の文: 窓口の中の利用者の項目の手順を `move`・`copy` の口へ書き換えること。今の手順は errno を返す改名(`exclusiveRename` ―― RENAME_EXCL と ENOTSUP の縮退)と `FileCopyEngine`(一時名・クローンのやり直し・元の変化の確かめ)で、EXDEV・EEXIST で分かれる。どれも窓口の中にあり、窓口の外からは呼べない(表 1 の 8)。書き換えても振る舞いは変わらず、書き換える量だけが増える | FileItems.swift・FileCopyEngine.swift・FileItems+Archives.swift・ReplaceBackupJournal.swift の呼び出し(2026-12-18 に読んだ) |
| 見送り | **段 6 の見直し(2026-12-18、依頼者「よい」)**: 取り消し ―― `trash`・`trashNow` を窓口の口にし、差し替えの口 `FileOperationEnvironment` は利用者の項目の操作の側に残す(表 3 の trash)。以前の文: `trashNow` を取っ手のメソッドにすること。「置き換える」の退避をゴミ箱へ送る今の `FileOperationEnvironment.trashItemSynchronously` は、テストが代わりのゴミ箱(`pseudoTrash`)へ差し替える口なので、取っ手のメソッドにすると差し替えられなくなる。本物は窓口の中の `FileOperationEnvironment.live` | TrashAvailability.swift の `FileOperationEnvironment` |
| 先送り | 表 2 の 10(ボリュームの一覧の 2 つの絞り方の顔ぶれ)を実装の中のテストで比べる | 目処: どちらも同じ時点で読めるので、テストで両方の一覧を並べて比べられる。違えば止めて伺う |
| 根拠を求められた判断 | 終了の片付けを待つ上限を 10 秒にした(`QooViewerApp.terminationCleanupLimit`)。過ぎたら予約を残し(次の起動の `performPendingStoreResetIfNeeded` がやり直す)、メインはファイルに触らない | 段 1 の計測: 1 万 + 1 万ファイルで 1.17 秒。macOS は終了の遅いアプリを待つが、応答しない共有の上には一時の場所を置かない(セッションの一時フォルダはコンテナの中) |
| 根拠を求められた判断 | 表紙の下ごしらえ(分離の移行)を待つ間に、抽出の司会役が受けた積み直し(`refill(locations:)`)と止め方(`cancelAll`)の扱いを足した: 待つ間の積み直しは見送り、下ごしらえの後に 1 回積み直す。待つ間に止められたら下ごしらえが積んだ抽出も止める(`cancellationCount`) | 以前は下ごしらえがメインで同期に済み、その間に知らせは届かなかった。移行の前の控えで変わったと見なして抽出し直す(ShelfCoverSeparationTests の全体の実行で 4 回中 3 回落ちた)・止めた後に抽出が走る(SecretFolderTests で落ちた)の 2 つを、全体のテスト 3 回続けて通るまで確かめた。新しい状態ではなく、以前と同じ順に揃えるため |
| 根拠を求められた判断 | 終了の片付けのテスト(terminationCleanupOffMain)のため、`cleanUpAtTermination` と `TemporaryFileStore.removeSessionDirectory` に消すセッションのフォルダを渡す引数を足した(既定は自分のセッション) | 並行に走るほかのテストがテストのホストのセッションのフォルダを使うので、テストは自分の一時フォルダを渡す(.claude/rules/tests-and-verification-ports.md「共有の状態に触らない」) |
| 根拠を求められた判断 | 表 4 の実行の場「協調スレッドプールの `Task.detached` で I/O をするもの(段 1 で確定)」: アプリに残る `Task.detached` のうち照合役が挙げた 9 か所は、どれもブロッキング I/O を自分では行わない(`FileSystem.run` を呼ぶキャッシュの口か、計算だけ)。移すものは無い | BookLoader.swift:92、PageLoader.swift:656・728、ViewerViewModel.swift:939・2198、CollectionCoverExtractor.swift:814・881、SmartLibraryCatalog.swift:401、MetadataGenerator.swift:320 を読んだ(2026-12-17) |
| 根拠を求められた判断 | メインで同期に触ってよい例外を「ストアを開く所」とした: 開く前の 3 つに、開けなかったときの書けるかの確かめ(出すダイアログを決める)と消して作り直す前の削除を足した(5 か所、check-api-bans の Q41) | QooViewerApp.swift の modelContainer。ストアを開けないと画面を出せない(依頼者 2026-12-17 の基準) |
| 根拠を求められた判断 | 起動の直後に規則を読み終える前に使う所のうち、待つのは保存データへ自動で書くビューアの書誌情報の取り込みだけにした。表示(本の題)は読み終えると描き直し、利用者の操作で走る所は読み終えるまでの間(1 万件で 0.037 秒)に押せない | 計画の review.md の照合役 3 回目の 1 |
| 根拠を求められた判断 | `unmount` は自動のテストを置かない(表 6) | メモ sandboxed-test-host-cannot-run-hdiutil(テストのホストから hdiutil を起動できない)。テストのフォルダに取り外しのテストは今も無い(grep 2026-12-17) |
| 根拠を求められた判断 | 読み手 `ReadableFile` は取っ手を受け取らず、呼んだ側のスレッドで開いて読む(表 3 の FileSystem の行の例外)。今の動き方に合わせた: ビューア(`PageLoader`)はどの形式でも自分の actor の上で書庫・PDF を開いて読み、ほかの 8 つの機能は `FileSystem.run` の中で読む。メインの上の読みは Debug で止める。以前この行は「今の呼び出しはどれも FileIO.perform の中」としていたが、PageLoader.swift:1326 だけを読んだ誤り(2026-12-17 に依頼者と確かめた) | PageLoader.swift:2264〜2267 のコメント(書庫のエントリは reader がスレッド安全でないので actor の上)、`reader(for:)` を呼ぶ 8 か所・`pdfDocument(for:)` を呼ぶ 6 か所・`renderPDFPage`、PDFExporter.swift:218 |
| 根拠を求められた判断 | Debug ビルドの制御口は、外のスクリプト(scripts/dev/qoo-debug-control.py・CI の確かめ)と取り決めた決まった場所に inbox・outbox を作って読み書きする。置き場を窓口が決める一時の場所では指せないので、「ほかのプログラムと取り決めたフォルダ」という意味の口 `agreedFolder(at:)` を置く(要求 Q39: 呼ぶ機能の名前を口にしない。呼ぶのは今 `#if DEBUG` の制御口だけ) | DebugControlPort.swift:1(`#if DEBUG`)・38–44(場所の決まり) |
| 先送り | `volumeDetails`(ボリュームの resourceValues 13 関数・statfs 2・表 2 の 12)と、`volumeIdentifier` を取っ手のメソッドにすること(UUID を読む)を段 4 へ。段 2 では `volumeIdentifier` を `VolumeTable` のメソッドに置いた(答えは同じ) | 呼ぶ所(ファイル操作の下調べの空き容量・書き出し・ストア・取り外しの印・同期フォルダと自動リネームの判定 `ItemStatus.judgeFolder` ほか)は、どれも同じ関数の中で項目の情報(stat・resourceValues・UUID)も読んでいて、取っ手を渡すのは段 4 の項目の情報と同じ所(2026-12-17 に呼び出し 5 か所と 13 関数を読んだ)。段 2 だけ取っ手を通すと、同じ関数の中で取っ手を通す読みと通さない読みが混ざる |
| 根拠を求められた判断 | 段 2 で以前の MountTableTests を VolumeTests へ移し、5 つのテストを新しい表 6 のテストへまとめた(bootVolumePathsResolveToRoot・disposableVolumeWinsTheLongestMatch → volumesMatchesMountTable、prefixSharingSiblingIsNotUnderAncestor → pathHelpersMatchMountTable、containsMountPointMatchesWholeComponents・absentVolumeIsReportedAsUnmounted は同じ名前)。期待値はどれも残した(`entry.isLocal`・`fileSystemType == "apfs"` は volumeTraitsTable と volumeOfDisposableVolume の性質で見る) | --consumed はファイルを移すと「消えた」と出す |
| 根拠を求められた判断 | 表示名の読み込みは、ボリュームごとに別の `FileSystem.run` で読み、読み終えたものから持つ(同じボリュームを読んでいる最中は読み直さない)。続けて読み終えた分は 0.1 秒の間をまとめて 1 回の `.renamed` にする | 応答しない共有が 1 つあると、全部を待つ形では起動ボリュームの名前まで 30 秒出ない。読み直しのたびに止まるスレッドを増やさないのは、FolderAccessStore の同じ問題の直し(2026-10-25 のリークの点検)と同じ |
| 根拠を求められた判断 | 段 2 の前後の計測(VolumeTimingTests、1 万回): パスバーの成分(メイン)4.90 s → 4.77 s(根)・4.86 → 4.72(フォルダ)・4.94 → 4.76(一時フォルダ)、マウントの表の読み出し 4.73 s → 5.13 s。どれも `getmntinfo_r_np` の 0.47 ms(この機のマウント 110 件)が大半で、メインで根の表示名を問い合わせていた分は 1 回あたり 0.01 ms 未満だった | 2026-12-17 の実測(f5f89db2 と段 2 の作業ツリー、同じテスト) |
| 先送り | 段 2 の残り(2026-12-17 時点。コードの量と表 2 の 4 の足しは依頼者が了承済み): コミット(指示を受けて) | 全体のテスト 2,588 件・check-all・台帳(判定の要る差 0)は段 2 の作業ツリーで通した。実機(2026-12-17、依頼者の「先に実機検証して」、Debug・制御口と AXPress、合成名の使い捨てイメージ): 「/」のウインドウのタイトルが起動ボリュームの表示名(①)、起動し直して制御口が応じた 0.1 秒後には表示名(②。名前の読み取りは制御口が応じる前に済み、「/」の表示は観測されず)、ツリーの取り出しボタンでイメージが外れ、ダイアログ・シートなし(③) |
| 根拠を求められた判断 | 表 2 の 14 と表紙の書き出しの書きかけを、保存パネルで選んだファイル 1 つの許可の所では置き換え用のフォルダに置く。宛先の隣に作るとサンドボックスが断る見込みのため(照合役の指摘、推測)。今の表紙の書き出しがこの場所を選んだ理由のコメントに従う。実際に断るかは確かめていないので、段 5 で使い捨てボリュームに選んだ 1 つのファイルで確かめる | ShelfCoverArchive.swift:66–71、project.pbxproj の ENABLE_USER_SELECTED_FILES = readwrite**実機で確かめた(2026-12-18、Debug 版・使い捨てボリュームの合成名の本、ビューアの「このページを書き出す…」、「/」の許可を一時的に外して保存パネルの許可だけにした): 宛先の隣への作成はサンドボックスが断り(`deny(1) file-write-create …/.qooViewer-export-<UUID>.png`)、置き換え用のフォルダ(ボリュームの `.TemporaryItems`、保存と同じ時刻に作られた)へ回って、元と同じバイト列のファイルが宛先に置かれた。見込みどおり。** |
| 根拠を求められた判断 | 段 3 で以前の SecurityScopedHandoffTests を AccessTests(qooViewerTests/FileOperations/)へ移した。5 つのテストは同じ名前で残し(anEmptyHandoffDoesNothing・plainURLsNeverStartATask・everyOpenedURLIsReleasedByASingleTask・theSingleURLFormTakesTheSamePath・theDefaultDelayOutlastsTheWindowPolling)、期待値は口の形に合わせて書き換えた(`begin(…) == nil` → `beginAccess(…).handOff(…) == nil`、解放された URL の一覧 → 閉じた後の `isOpen`・`urls`)。BookExistenceProbeRecordedPathTests の backgroundResolutionNeverMounts は、同じ期待値を resolveBookmarkBackgroundDoesNotMount へ移した(診断の組の期待値を足した) | --consumed はファイルを移すと「消えた」と出す |
| 根拠を求められた判断 | 段 3 で、テストが取っ手無しで呼んでいた同期の関数(BookRowAnchors.probe・CollectionStore.makePendingItem など 15)に、テストの中だけの取っ手無しの形を qooViewerTests/Support/FileAccessOnTestThread.swift に置いた(中身は `FileSystem.onCurrentThread`)。テストは Q41 の見張りの外(scripts/ci/check-api-bans.py はアプリのファイルだけを見る) | 取っ手を受け取る形にしたのはアプリの関数で、テストは今の書き方のまま同じ関数を通す |
| 根拠を求められた判断 | 段 3 で、自動登録フォルダの行の有無の確かめ(CollectionAutoFolderRow の FolderExistenceProbe)が持っていた自前の直列キューを `FileSystem.run` に替えた(FileSystem.swift の型コメントにあった、この例外の段落を外した) | 表 1 の 2: 実行の場は窓口の 1 つだけ |
| 先送り | ファイルブラウザのエイリアスの読み取り(FileBrowserLinkResolver の `URL.bookmarkData(withContentsOf:)`・`resourceValues(forKeys:fromBookmarkData:)`・`resolvingBookmarkData`)は段 3 では替えず、表 3 の resolveAlias・aliasRecordedPath で段 4 に替える | 表 3 の resolveAlias の行 |
| 計測 | 段 3 の前後(FileSystemTimingTests の folderAccessLaunch。ローカルの許可 1,000 件): 起動の時にストアを作るメインの時間 46.2 秒 → 0.14 秒(全部が開くまでは 50.9 秒。開いた 1 件ごとに `entries` を差し替えて一覧の状態を作り直す ―― 1,000 件では 1,000 × 1,000 回のブックマークのパスの読み ―― のは前からで、前は同じ仕事を 1 回のメインの塊でしていた)。許可を足す 1,000 回: 33.7 秒 → 34.0 秒(前はメインで、後はメインの外のブックマークの作成を待つ) | 実際の許可は数件なので、作り直しの 2 乗はこの段では直さない(新しい振る舞いを足さない) |
| 先送り | 外した型(`BookmarkResolution`・`SecurityScopedHandoff`)と、ローカルの許可をその場で解決すると書いている文書のうち、表 1 の 9 の段 6 の一覧に無いもの: CLAUDE.md の Identity の段落(`BookmarkResolution`)・docs/02-project-and-build.md(`SecurityScopedHandoffTests`)・.claude/rules/windows-menus-appearance.md(「local ones stay synchronous」)。段 6 で一緒に直す(docs/13 は経過の記録なので残す) | 段 3 の照合で見つけた |
| 根拠を求められた判断 | 段 3 の実機(2026-12-17。Debug を隠して起動し、合成名の使い捨てボリューム `qooS3Check` で、制御口に足した `folderAccess`・`collectionSync` と `createCollection` の `syncFolder` を使った): (1) 起動し直して制御口が答えた最初の時点(起動から 1.44 秒)で、許可はもう開いていて(状態「使える」)、使い捨てボリュームのフォルダは覆われていた。「解決中」の間は制御口が答える前に済んでいて見えない。(2) 起動前に同期フォルダの本を 1 冊消しておくと、その最初の時点で同期の確認の一覧に 1 冊出ていた。(3) シート・アラートは 0。ファイルブラウザの「アクセスを許可…」のボタンは、起動前(同期フォルダを出した状態)で 0。起動し直した後はブラウザが同期フォルダを出していなかったので、起動直後にそのボタンが出るかは確かめられていない。後片付け: 合成名のライブラリを消し、ホームのモードとフォルダを戻し、ボリュームを外した。Debug の許可の数は前と同じ 2 | 実機の出力(比べた結果だけ。パス・名前は出していない) |
| 先送り | 段 4 のファイルブラウザの**ツリー**は、ネットワーク上の根の下を今までどおり見張らない(表 2 の 13 は右の一覧だけ)。ツリーの見張りは根のリンクを解いたパスで重なりを除くので、共有の中までリンクを解かないと見張る場所が決まらない(`FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes`)。見た目は今と同じ | FileBrowserTreeWatchPlan.swift の `RootSpellings.make`(`isWatchable` が mayStall で false) |
| 先送り | `FinderTagStore` の書いた後の `FinderInfo` の読み(`syncFinderInfo`)と書き込みの失敗 `WriteError.failed(errno)` は、書く口(`setExtendedAttribute`・`setInfo` のタグの名前)を移す段 5 まで自前の getxattr のまま。インスペクタは書き込みの失敗に `strerror(errno)` を添える(`applyErrorText`)ので、`ItemProblem` へ替えると文言が変わる ―― 段 5 で `PosixFailure.reason` と一緒に伺う。読む側(`read`)は段 4 で窓口の `extendedAttribute` へ移した(`Reading.failed` は `ItemProblem` を持つ。画面は理由を出さないので見た目は同じ)**段 5 で窓口へ移し、文言の変化を伺った(表 2 の 20、依頼者 2026-12-18「A」)。** | HomeInspectorTagsSection.swift の `applyErrorText`、FileOperationTypes.swift の `PosixFailure.reason` |
| 根拠を求められた判断 | 表 3 の `linkTarget` は URL ではなく**リンクに書かれた字面(String)**を返す: zip に入れるリンク(`ZipCompressor`)は相対の字面のまま要り、絶対パスにするのは同定の `ItemFacts.symbolicLinkTarget`(字面で `..` を畳む)。`ItemProblem(errno:)` は `ETIMEDOUT` を `other` にする(機能が分けている所が 0 件。`timedOut` は窓口の期限が使う) | ZipCompressor.swift の `.symbolicLink`、grep ETIMEDOUT 0 件(2026-12-17) |
| 先送り | Debug の制御口の受け箱(`DebugControlPort.inbox`)を作る・並べる・消すのは段 4 でも `FileManager` のまま(書く側。見張りは段 4 で `watchForWrites` へ)。`agreedFolder` へ移すのは段 5 | DebugControlPort.swift の `start()`・`scanInbox()` |
| 先送り | 書き込みと対になっている在るかの確かめ・大きさの読み(`ExportArchiveWriter.create`・`PDFExporter` の書き出し先・`ShelfCoverArchive.write` の置き換え・`NestedArchiveResolver` の一時ファイルの大きさ)と、`ConflictFacts`(FileBrowserOperationViews)・`Services/FileOperations/` の残り・`TemporaryFileStore`・文書の窓口の中は、書く操作を移す段 5 で一緒に移す(段 4 では同一性の読み ―― `FileIdentity`・`isSameEntry`・`willBeCloned` ―― だけ取っ手を通した) | 段 4 の残りの洗い出し(2026-12-17、grep `fileExists`・`enumerator`・`contentsOfDirectory`・`attributesOfItem`・`resourceValues`・`stat` を Services/FileOperations・Services/FileSystem・Services/Persistence・TemporaryFileStore を除いて) |
| 計測 | 段 4 の前後(ReadSideTimingTests、5 回の中央値。前は afb452d5、前後 2 回ずつ。`SWIFT_OPTIMIZATION_LEVEL=-O` で組んだ Debug ―― 最適化しない組み方では窓口の関数の呼び出しの重さが 1 回 1 µs ほど上乗せされ、配る組み方と違う): ファイルブラウザの一覧 1 万 0.350 → 0.360 秒、サイドパネルの一覧 1 万 0.320 → 0.342、フォルダの本の読み込み 1 万 0.203 → 0.211、スマートライブラリの走査 100 × 100 0.368 → 0.348(前の 2 回が 0.336・0.400 で揺れの中)、インスペクタの大きさの合計 100 × 100 0.029 → 0.035、同定の識別子 1 万 0.046 → 0.053、ページ一覧の控えの指紋 1 万 0.302 → 0.037(attributesOfItem → lstat)。途中で直した 2 つ: 一覧が種類と欄を別々に `resourceValues` で問い合わせ、キーの組を項目ごとに作り直していた(インスペクタ 0.074・一覧 +13〜20%)のを 1 回に、`info` が要らないパスを組み立てていた(一覧が返した URL では lstat より重い。識別子 0.076)のを要るときだけに | 2026-12-17〜18 の計測。標準出力の S4TIMING 行(scratchpad の before-O*.log・after-O*.log) |

## 引き継ぎ

- 状態(2026-12-18): 段 1〜4 をブランチ `filesystem-commonization` にコミット済み(段 1 `f5f89db2`・段 2 `554e91e0`・段 3 `afb452d5`・段 4 `f9507860`)。どれも push していない。コミット・push は毎回依頼者に伺う。次は段 5(書く側)
- 段 4 で決まったこと: コードの量 行 +702・型 +13・func +48 は依頼者が了承(2026-12-17「了承する」、了承の後の +32 行も 2026-12-18「了承する」)。表 2 の 2・19 は事実の無い本で指紋・識別子を作らない(依頼者「よい」)。表 2 の 12 は読み込み層の裏の取り寄せの確かめだけ statfs のまま(2026-12-18、依頼者「A」)。空き容量は重い問い合わせ(ForImportantUsage が 1 回 約 15 ms)なので `volumeDetails` と分けて `availableCapacity`。台帳の同定の窓口は `Services/FileSystem/` 全体(`scripts/ledger/identity.py` の `WINDOW`)。照合役の指摘の振り分けは `.review.md` の「段 4 の実装の照合」
- 表 7 の「先送り」のうち段 4 で済んだ行: `volumeDetails`・`volumeIdentifier` を取っ手へ(表 2 の 12 は上のとおり)、ファイルブラウザのエイリアスの読み取り(`aliasRecordedPath`・`resolveAlias`)、段 2 のコミット。表 2 の 10 の比べは段 2 のテスト `volumeListMatchesBetweenSkipHiddenAndDontBrowse` で済み
- 段 5 でやること(表 7 の「先送り」の行が正): 書き込みと対の在るかの確かめ 4 か所(`ExportArchiveWriter.create`・`PDFExporter` の書き出し先・`ShelfCoverArchive.write`・`NestedArchiveResolver` の一時ファイルの大きさ)、`ConflictFacts`、`Services/FileOperations/` の残り(写した後の確かめ `MoveVerification.looksIdentical` を含む)、`TemporaryFileStore`、文書の窓口の中、`FinderTagStore` の `syncFinderInfo` と `WriteError`(文言が変わるなら `PosixFailure.reason` と一緒に伺う)、Debug の制御口の受け箱(`agreedFolder` へ)、`Reach` の選び直し(コンパイラの一覧から)。表 6 の段 5 のテスト 23 本はまだ無い(`--consumed` が「コードに無い」と出すのはこれだけ)
- 段 5 の進み具合(2026-12-18、未コミット): 5a 済み ―― ファイル操作の部品一式を `Services/FileSystem/` へ移し(`FileOperationService` → `FileItems`、`FileOperationOptions` → `TransferOptions`、FileCopyEngine・FileOperationPreflight・TrashAvailability・ReplaceBackupJournal・ReplaceBackupRecovery・FileOperationTypes・`FileItems+Archives`)、口を表 3 の形に(`transfer(_:to:_:options:)`・`moveToTrash`・`createFolder(at:)`・`place`・`canTrash`・`makeAliases(of:naming:)` ―― 名前の決め方は機能の閉包、閉包が受け取るのは URL でなく Finder に見えている名前(見える名前を読むのはファイルへの問い合わせなので窓口の中))。項目へ触る問い合わせは取っ手のメソッド(`isLocked`・`containsLockedItem`・`movingIsBlockedByLock`・`replacingIsBlockedByLock`・`removalRefusal`・`containsMountPoint`・`isSameEntry`・`isMergeableFolder`・`isNewer`・`directoryEntryNames`)、`itemExists` は段 4 の `exists(_:followingLinks: false)`。`FileBrowserOperations.hasTrash` の差し替え口は外して `FileItems.canTrash` に一本化。`ConflictFacts` は取っ手を受け取る。ファイル操作のテスト 13 スイート 247 件が通った。表 3 の transfer・makeAliases の戻り値は今の `TransferOutcome` のまま(表 3 を直す)。5b の前半済み ―― 一時の場所: `TemporaryKind`(`.untilNextLaunch`・`.forPlacing(at:)` ―― 宛先の隣に作れるかは作ってみて決め、だめなら置き換え用のフォルダ、それもだめならこの起動の場所)、`TemporaryFile`(持ち主が居なくなったら窓口が消す。`discard(using:)`・`didPlace()`)、`FileAccess.temporaryFile`・`removeTemporaryItemsOfThisLaunch`・`temporaryUsage`(`TemporaryUsage`)、`FileSystem.isTemporaryItem`・`sweepPlacingLeftovers(in:)`・`spillToTemporaryFile`(読み手の例外の側 ―― PageLoader の actor から)。起動の片付けは `prepareAtLaunch` へ(待たずに投げる)。書庫 4 種の `extract(at:to:maxByteCount:)` は外し、入れ子の書庫は `readEntry` + `spillToTemporaryFile`(`NestedArchiveResolver.spill`、上限は書きながら数える)。`TemporaryArchiveFile` は `TemporaryFile` に、`materializeToIndependentFile` は `TemporaryFile?`(入れ子でなければ nil)、本の中身ブラウザ・`TemporaryCopyRegistry` は `TemporaryFile` を持つだけ(`AppState.removeTemporaryCopies` は外した)、`MangaBook.isTemporaryCopy` は `FileSystem.isTemporaryItem`、`StorageUsageScanner` は一時フォルダを窓口の `temporaryUsage` に任せてその下へ降りない。書き出しは `.forPlacing` + `FileItems.place`(失敗・中止では結果を出す前に `discard` ―― 以前の順)。関係する 14 スイート(書庫・入れ子・開く・中身ブラウザ・容量・書き出し・ファイル操作ほか)が通った。5b の後半済み(全体のテスト 2620 件が通った)―― 表紙の書庫・画像・保存データ・規則の書き出しは `.forPlacing` + `place`(`place(_ data:at:)` も足した)、書き出し 3 種と `ExportArchiveWriter` は `WriteTarget`(在るかの問い合わせと先の削除は外した)、`PDFCatalogAugmenter` は `openForWriting(_, .update)` の `WritableFile`、展開・圧縮は作業フォルダ `WorkFolder`(`makeWorkFolder(in:_:)`、置くのは `FileItems.placeExtracted`/`compressPlacing` で名前は FileNameValidation)、書く口 `Writing.swift`(`write`・`createFolder`・`move`・`copy`・`remove`・`setInfo`)と `setExtendedAttribute`、FinderTagStore は窓口の口(名前の無い errno だけ文面が EIO のものになる ―― 伺う)、Debug の受け箱は `FileSystem.agreedFolder`、文書の窓口 `DocumentFolder` の書く口は取っ手を受け取る(テストは FileAccessOnTestThread の口)。段 5 の確かめ(2026-12-18): 表 6 の段 5 のテストは `WriteSideTests`(22 件)、全体のテスト 2,642 件が通った。写した後の確かめは読み込み層を通さない(表 2 の 9 を直した、依頼者「よい」)。前後の計測は `WriteSideTimingTests`(-O、5 回の中央値): 文書の窓口の書き込み 1 万件 5.48〜5.93 s → 5.46〜5.78 s、写して確かめる 256 KB × 200 は手元 1.98〜2.01 s → 1.90 s・ネットワーク扱い 1.91〜1.98 s → 1.92 s。makeLink・trashNow・窓口の中の手順の書き換え・`Reach` の選び直しは見送り(表 7)。コード増は了承済み(表 2 の 1)。照合役の 8 件は振り分けて直した(.review.md「段 5 の実装の照合」)。全テスト 2,641 件・check-all・台帳(同定の処置 9 行を移した)・警告ゼロのビルドは通った。Finder のタグの失敗の文は伺って案 A(表 2 の 20)。F24 は実機で確かめた(見込みどおり、表 7)。残り: コミットを伺う。`TemporaryFileStore.makeFileURL` は StagedFileSource だけが使う(書く口と一緒に片付ける)
- 段 6 の見直し(2026-12-18、依頼者「よい」): 窓口へ何でも入れない。利用者の項目の操作を `Services/FileItems/`、書庫の処理を `Services/Archives/` の別の共通部品にし、どちらもファイルへは窓口の口だけで触る(表 1 の 12・13)。そのための口は表 3 の「段 6 の見直し」の印の所。表 1・2 は依頼者が同意(2026-12-18「同意する」、表 2 の 21 の文言の変化を含む)
- 段 6 の進み具合(2026-12-18、未コミット): 実装・前後の計測(ItemChangesTimingTests)・照合(.review.md の「段 6 の実装の照合」)・全体のテスト 2,653 件・check-all・台帳(判定の要る差 0・漏れ 0)・警告をエラーとするビルドまで済み。残りはコミット(指示を受けて)。CLAUDE.md の台帳の段落の `MountTable`・`BookmarkResolution` は、ドキュメントの更新の指示を受けてから直す
- 段の終わりの手順(make-plan.py の冒頭が正): 全体のテスト(`-skip-testing:qooViewerTests/FileSystemTimingTests`)→ 前後の計測(最適化して組む: `SWIFT_OPTIMIZATION_LEVEL=-O` を xcodebuild に渡す。最適化しないと窓口の関数の呼び出しが 1 回 1 µs ほど重く出る。前の数は計測のテストだけ残して `git stash push --include-untracked -- . ':!<計測のテスト>'`、戻した後は `git status` で rename が崩れていないか見る ―― 崩れたら消えた側を `git rm --cached`)→ `--consumed`・`--count`(増えたら止めて伺う)→ 表 3・5・6・7 と表 2 の 1 → 照合役 → 振り分け → check-all・`scripts/ledger/local.sh`・`QOO_CI_WARNINGS_AS_ERRORS=YES build-for-testing`
- 文書: CLAUDE.md の台帳の段落と Identity の段落(`MountTable`・`BookmarkResolution` と書いてある)、docs/02(`SecurityScopedHandoffTests`)、.claude/rules/windows-menus-appearance.md は段 2〜4 から古いまま。表 1 の 9 の段 6(文書の更新)で直す ―― CLAUDE.md は文書の更新の指示を受けてから
- 段 4b の表の改訂(2026-12-17、依頼者と検討して「よい」・「同意する」): 書庫・PDF・画像の中身は、PDFKit(目次と Info)・QuickLook・AVFoundation・NSWorkspace のアイコンと開けるアプリを除き、ボリュームを問わず窓口の読み手 `ReadableFile` で読む。ビューアの読みを actor の外へ出す「開いた本」は別の計画(表 7 の先送り)
