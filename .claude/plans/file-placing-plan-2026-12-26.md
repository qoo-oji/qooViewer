# 不適切なファイル操作を直し、直した所を 1 か所にして全操作に通す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 第一(不適切なファイル操作を直す)。2〜8 がその中身で、9〜12 と食い違うときは 2〜8 を通す |
| 2 | 第一: 隠しの名前・隠しフォルダを使わない。仮の名前は、同じ名前の項目を写しや書き出しで置き換えるときの 1 つだけにし、隣に見える形で置く。ほかは初めから本来の名前で書く。macOS が隣に書かせない保存(保存パネルで選んだ 1 ファイル)だけは、macOS の置き換え用の場所を使う |
| 3 | 第一: 利用者の元の項目を失わない。アプリが落ちた・中止した・繋がりが切れた、のどの時点でも、元の項目か、書き終えた新しい項目のどちらかが必ず在る |
| 4 | 第一: 壊れたもの・書き終えていないものを、成功と伝えない。前のファイルと置き換えない。落ちて残った書きかけは「作業中」の印で見分けられ、アプリは完成品として扱わない。もう一度行えば、完全なものができる(結合なら同じ場所で直り、番号の付く操作なら別の番号でできる) |
| 5 | 第一: 利用者がすべきでない操作と、状況が許さない操作は、始める前に見つけて知らせる。ビューアで開いている本・macOS が要るフォルダ・ボリュームは、取り消し・やり直し・自動リネームでも動かさない |
| 6 | 第一: 1.94 までの版が残した隠しの項目も、利用者が見つけられる |
| 7 | 第一: 手順の 1 つずつを、広く使われている実装の同じ手順で裏付ける(表 7)。裏付けの無い手順は入れない |
| 8 | 第一: 2〜7 に要る確かめは、速度・コードの量・揃えやすさを理由に外さない |
| 9 | 第二(第一とあわせて行う): 第一の修正を 1 か所に置き、置く操作・動かす操作・消す操作の全部がそこを通る。次の修正は 1 か所で全操作に届く。例外は無い |
| 10 | 第二: 新しい操作を足す人が、確かめ・片付け・知らせを書き忘れられない形にする |
| 11 | 第二: 共通部品にしたことで、今できることを減らさず、遅くしない(計測の誤差の 1% 程度まで)。アプリのコードの量も増やさない |
| 12 | 監査の食い違い 1・2・8・10・11・27・47・48・49 をここで片付ける。監査の残りは、この次に同じ方法で全部行う |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | 新しく置くものは、操作ごとに違う隠しの名前(6 種類)で書き、終わったら本来の名前にする。落ちると隠しの書きかけが残り、利用者に見えない | コピー・別のボリュームへの移動・圧縮・展開・エイリアス・書き出し・保存のどれも、初めから本来の名前で書く。仮の名前も隠しも使わない。失敗・中止なら、自分が書いたものだけを消す。落ちると、書きかけが本来の名前で見えたまま残る(Finder・エクスプローラと同じ) | ファイル | ファイルブラウザ・Finder の一覧 | docs/15 1277〜1288・1657・1709、MANUAL 1168 |
| 2 | 「置き換える」(結合の中・移動も)は、元からある項目を先に隠しフォルダへ移してから書く。落ちると見えなくなり、次の起動でアプリが戻すのを待つ | 写し・書き出しで置き換えるときだけ、隣に見える名前 「元の名前.part」 で書く。元からある項目は、書き終えるまで元の名前のまま動かさない。書き終えたら元からある方をゴミ箱へ入れ、すぐに新しい方を本来の名前にする。できなければゴミ箱から戻し、失敗として知らせる。書き出し・保存の置き換えは、今と同じくゴミ箱に入れずに差し替える。同じボリュームの移動は書く物が無いので、仮の名前も使わない | ファイル | ファイルブラウザ・Finder の一覧 | docs/15 1240〜1264、MANUAL 1165・1166 |
| 3 | ゴミ箱の無い場所の「置き換える」は、隠しフォルダへ移した元を、書き終えてから消す | 書き終えた新しい方を、macOS の差し替えの機能(replaceItemAt)で元と入れ替える。書き出し・保存が今使っているものと同じ。作成日・タグは今と同じく写した側のもの。失敗すれば元が残る。NAS・FAT・exFAT のフォルダだけは、入れ替えの一瞬、macOS が元を見える名前「元の名前.sb-…」にする。そこで落ちると、元はその名前で、新しい方は .part で、どちらも完全な形で残る(macOS の標準の動き) | ファイル | ファイルブラウザ・Finder の一覧 | docs/15 1240〜1265、MANUAL 1165 |
| 4 | 置き換えた元をゴミ箱に入れられなかったとき、置き換えは済み、元は隠し項目として残る。次の起動でも知らせる | 置き換えをせず、元からある方をそのまま残し、理由を表示する。新しい方は消す(移動なら元の場所に残る) | ファイル・報告の文言 | 「コピー」ウインドウの報告 | docs/15 1263、MANUAL 1165 |
| 5 | 名前が `.qooViewer-` で始まる項目は「隠しファイルを表示」でも出さない | 出す(以前の版が残したものを利用者が見つけて直せる) | ファイルブラウザの一覧・ツリー | 「隠しファイルを表示」のとき | docs/15 473〜478、MANUAL 1119 |
| 6 | 起動時に、置き換えの途中で落ちた元の項目を戻して知らせる | 以前の版の記録が残っているときは今と同じに働く。新しい記録は作らない(元が隠れないので要らない) | 保存データ(replace-backups.json は増えない) | 起動時の知らせ | docs/15 1253〜1258・2084、MANUAL 1166 |
| 7 | 本の書き出し先に残った隠しの書きかけを、次の書き出しで 24 時間後に自動で消す | 自動では消さない。隠しの書きかけを作らなくなるので要らない | ファイル | 書き出し先のフォルダ | docs/15 1277〜1288、docs/08 52 |
| 8 | 落ちて残った書きかけは隠しなので、次の「結合」・自動リネーム・コレクションの同期・スマートライブラリに関わらない。結合は更新日の新しい方を残す | 書いている間は、大きさに関わらず、いちばん上の項目(ファイルもフォルダも .part も)と、中のファイルの作成日を、macOS の「作業中」の日付にする(FAT32・exFAT は持てないので、1980 年 1 月 1 日の決まった時刻)。書き終えると本来の作成日になる。この日付のものは、結合では古い方として書き直し、結合を終えたフォルダは印を外す。自動リネーム・同期・本棚・スマートライブラリは対象にせず、見直しの繰り返しもしない(書き終えた知らせ・フォルダの変化で見直す)。FAT32・exFAT では、作成日がたまたまこの時刻の完成品も書きかけと見なされる | ファイル(書いている間の作成日) | ファイルブラウザ・Finder の一覧(作成日の欄だけ。見た目は普通の項目と同じ) | docs/15 1591、docs/14 |
| 9 | SMB で隠しの印が残るのを、置いた後に 4 か所で外す | 隠しの名前を使わないので、外す処理を消す。元が隠した項目の写しと、隠した相手の置き換えは、隠したまま | ファイル | NAS の上の一覧 | docs/15 1284〜1288 |
| 10 | 書けたかを確かめるのは、コピーと圧縮だけ。CBZ・EPUB・表紙の zip は確かめずに置き換えるので、空きが足りないと壊れたファイルが成功になり、前のファイルが失われる | アプリが作るファイルは、どの操作でも、ディスクへ落ちるのを待ち、zip は末尾と項目の数を読み直してから置き換える。PDF は書き込みの失敗をその場で拾う。落ちたら前のファイルはそのままで、失敗として表示する | ファイル・報告の文言 | 書き出しの結果 | docs/08 39〜52、MANUAL 1731・1756・1773 |
| 11 | 始める前の確かめが操作ごとに違う。コピー・移動は書き込みの可否・空き・名前とパスの長さ・1 ファイルの上限。圧縮・展開は書き込みと空きだけ。新規フォルダとエイリアスは書き込みだけ。保存と 1 冊の書き出しは何も見ない。書き出しのウインドウは空きだけを別に見る | どの操作も同じ確かめを通り、足りなければ始める前に同じ文で断る。書き出しの大きさの見積もり(元の 1.2 倍)は今と同じ。分からない値では断らない。空きの余裕(64 MB か 5% の小さい方)は、書き出しにも掛かる | 報告の文言 | 「コピー」ウインドウの報告・書き出しのウインドウ・保存の知らせ | docs/15 1499、docs/08 39、MANUAL 1175・1731 |
| 12 | 「両方とも残す」の名前は 1 度決めて終わりで、書いている間に塞がると、全部写した後に失敗になる。エイリアス・圧縮・展開は次の番号を試す | 番号の付く操作は、どれも次の番号を試す。名前を変えない操作(同じ名前が無かったコピー・移動、新規フォルダ、名前の変更とその取り消し)は、今と同じく止めて知らせる | ファイル | ファイルブラウザ・Finder の一覧 | docs/15 1265〜1283 |
| 13 | ビューアで開いている本を動かさない決まりを、取り消しは確かめず、やり直しは置き換える相手だけを確かめる。自動リネームは走査の前に 1 度だけ見るので、その後に開いた本の名前を変えうる | どれも動かす直前に確かめて断る。取り消し・やり直しは、これから動かす・消す・置き換える項目に開いている本があれば(コピーの写す元は含めない)、始める前に全体を断って知らせ、履歴に残す(閉じてからもう一度できる) | ファイル・報告の文言 | 取り消しの知らせ・自動リネームの実行ログ | docs/15 1368〜1380・1591、MANUAL 1172・1179・1228 |
| 14 | macOS が要るフォルダとボリュームを断る所が、画面と部品に分かれている。中にボリュームが繋がったフォルダの移動・置き換えは、OS の失敗になる | どの操作も部品の同じ所で断り、画面の淡色も同じ判定を読む。中にボリュームが繋がったフォルダは、始める前に理由を示して断る。親フォルダへの許可は、今と同じく完全な削除のときだけ見る | 報告の文言 | 「コピー」ウインドウの報告 | docs/15 1101・1368、MANUAL 1153・1165・1179 |
| 15 | 同じ失敗でも文が違う。ファイル操作は自前の文、書き出し・保存・取り消しの一部は macOS の文のまま。拾う失敗の番号も 5 か所で違う | 同じ失敗は同じ文になる(ファイル操作の今の文に揃える) | 報告の文言 | 書き出し・保存・取り消し・タグ・ファイルブラウザの一覧の知らせ | docs/15 1425〜1475、docs/08 |
| 16 | 別のボリュームへの移動、ゴミ箱の無い場所の「置き換える」、書き出し・保存の差し替えは、写しがディスクへ落ちたかを待たずに元(前の中身)を消す。直後に電源や繋がりが切れると、両方を失いうる。コピーと展開も待たないので、遅れて返る書き込みの失敗(NAS など)に気付かず成功と伝えうる | どの操作も、書いたファイルを 1 つずつディスクへ落としてから閉じ、失敗が返れば成功と伝えない。元や前の中身を消す操作(移動・ゴミ箱の無い置き換え・差し替え)は、消す前にボリュームごと落ちるのも待つ(NAS にはこの待ちが無いので、ファイルごとの分だけ)。移動は、最後まで進んだ・中止した・途中で失敗した、のどれでも、写し終えた分をこの順で確かめてから元を消す。元が写した時から変わっていれば消さない(NAS の元は、日時が当てにならないので、大きさと中身の 3 か所を写しと比べる)。消さなかった・消せなかった項目は「写したが、元は残した」と知らせ、保存データは元の側に残す | ファイル・報告の文言 | ファイルブラウザ・Finder の一覧 | docs/15 1240〜1265、MANUAL 1167 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| beginPlacing | `static func beginPlacing(_ target: URL, _ placing: Placing, moving: URL?, access: borrowing FileAccess, write: (PendingItem) throws -> Void) throws -> PendingItem`(FileItems。断る理由・事前の確かめをして、書く場所を渡す。新しく置くなら本来の名前、置き換えなら隣の .part。名前を取るのは書き手が作る時で、どの書き手も、既にあれば失敗する作り方をする(コピー・展開・PDF・エイリアスは O_EXCL、フォルダは mkdir、zip は ZIPFoundation の作成、画像・JSON・規則の保存は Data.write の withoutOverwriting。エイリアスは、O_EXCL で作った自分のファイルへ writeBookmarkData で書く)。取れなければ、番号の付く操作は次の番号へ。request は、フォルダ・名前の決め方・同じ名前があるときの扱い(断る/番号/ゴミ箱へ入れて置き換える/差し替える)・大きさの見積もり・確かめ方) | checkConflict の退避と keepingBoth、makeWorkFolder、makeAlias の一時名、temporaryFile(.forPlacing)、FileCopyEngine.copy の一時名を移して消す |
| finishPlacing | `static func finishPlacing(_ item: PendingItem, _ placing: Placing, from source: URL, written: Written, environment: FileOperationEnvironment, access: borrowing FileAccess) throws -> TransferReceipt`(FileItems。新しく置いたなら、書けたかの確かめ → 印を外して本来の作成日・権限にする → 受領書 → 知らせ。置き換えなら、書けたかの確かめ → 断る理由の確かめ直し → .part の印を外す → 元からある方をゴミ箱へ → 改名 → 置けなければ戻す(ゴミ箱が無ければ settleBeforeErasing → replaceItemAt)→ 受領書 → 知らせ(changeObserver)。戻すことも失敗したら、書き終えた .part を消さずに、元はゴミ箱・新しい方は .part に在ると知らせる。受領書は、置いた場所と、元からあった場所を別に持つ。PendingItem は、作った項目の一覧(パスと実体)を持つ。同じ実体のものだけを消し、これを通らずに手放すと、この一覧のものだけを片付ける。フォルダは空のときだけ消し、他人の項目が入っていて残すフォルダは印を外す) | FileItems.place(2 つ)、carry の後半、restoreReplacedItem、placeExclusively、compressPlacing、placeExtracted の置く所、sweepPlacingLeftovers を移して消す |
| moveIntoPlace | `static func moveIntoPlace(_ source: URL, to target: URL, replacing: Replacing, unlocking: Bool, access: borrowing FileAccess) throws`(FileItems。改名を断る印は外して掛け直す。別のボリュームなら写して消す今の道へ進む) | 改名とロックの付け外しを別々に持つ所を移す: withLocksLifted、rename の中、restoreFromTrash の中(別のボリュームの道も)、moveToTrash の中、FileCopyEngine.renameLiftingProtection、ReplaceBackupJournal の復旧の改名 |
| changeRefusal | `static func changeRefusal(for item: URL, _ change: ItemChange, mounts: VolumeTable?, environment: FileOperationEnvironment, access: borrowing FileAccess) -> FileOperationError?`(FileItems。見る項目は change ごとの表 1 つで決まる。開いている本は、今の画面と同じ pathsInUse(直接開いた画像も入る)を、開閉のたびに書き換わる鍵つきの写しから部品が読むので、呼ぶ側は渡さず、メインへの往復も要らない) | openBookIDRegistry(元を pathsInUse に広げて使う)、replaceRefusal・removalRefusal・moveToTrash と deletePermanently の中の確かめ・preflight のボリューム、FileBrowserOperations.refusesBecauseOpenInViewer・refusesProtectedLocation・openBookConflict、AutoRenameService の inUsePaths の照合、TransferOptions.protectedFromReplacing を移して消す |
| checkBeforePlacing | `static func checkBeforePlacing(_ load: PlaceLoad, access: borrowing FileAccess) throws`(FileOperationPreflight。load は分かっている値だけを持つ: 書く量・いちばん長い名前・いちばん深いパス・いちばん大きいファイル) | FileItems.preflight の確かめ、compress・extract・createFolder・makeAlias・rename の中の確かめ、BookExportViewModel.hasSufficientDiskSpace の比較を移して消す |
| settleBeforeErasing | `static func settleBeforeErasing(inVolumeOf url: URL, environment: FileOperationEnvironment, access: borrowing FileAccess) throws`(FileItems。移動の元・ゴミ箱の無い置き換えの元・差し替える前の中身を消す前に、書いた先のボリュームごと落ちるのを待ち、失敗を返す。ファイルごとの分は、書き手が閉じる前に済ませる。元を消す所は、これの後にしか無い) | 圧縮だけが持つ verifyWrittenArchive の中の synchronize(ItemChanges)を使う。フォルダとまとめての待ちは無し(Services/FileSystem・Services/FileItems を見た) |
| failure | `static func failure(_ error: any Error, item: URL) -> any Error`(FileItems。OS と窓口の失敗は FileOperationError に揃える。中止と、書庫の失敗(暗号化・分割など)はそのまま通す) | FileItems.failure・failureReason、PosixFailure.reason(_ error:)、FileBrowserLoadError・FinderTagStore・ItemChanges・ArchiveExtractor の番号の取り出しを ItemProblem へ移して消す |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 新しく置くものの書き方 | 隠しの名前が 4 種類、隠しの作業フォルダが 2 種類 | 本来の名前へ直に書く・見える仮の名前で書いて改名する・隠しの名前のまま | 1・2・6 | 本来の名前へ直に書く | 1・8 |
| 既にある項目の置き換え方 | コピー・移動は元を隠しフォルダへ退避して書く、書き出し・保存は隠しの名前で書いて差し替える | 隣の .part に書き終えてから元を退けて改名する・元を先にゴミ箱へ入れてから書く | 0・3 | 隣の .part に書き終えてから元を退けて改名する | 2・3・4 |
| 塞がっていたときの名前 | 両方とも残すは 1 度だけ、エイリアス・圧縮・展開は繰り返す | 番号の付く操作は取れるまで次の番号を試す・1 度だけ決めて塞がれば断る | 0・2 | 番号の付く操作は取れるまで次の番号を試す | 12 |
| 始める前の確かめ | コピー・移動は 5 種、圧縮・展開は 2 種、新規フォルダ・エイリアス・名前の変更は 1〜2 種、書き出しは別の計算、保存は無し | 分かっている値を渡して 1 か所で全部を確かめる・操作ごとに要る確かめを選んで呼ぶ | 0・4 | 分かっている値を渡して 1 か所で全部を確かめる | 11 |
| 動かしてよいかの確かめ | 置き換え・削除・ゴミ箱は部品、名前の変更・移動は画面、自動リネームは走査の前、取り消しは無し | 部品の 1 か所が動かす直前に確かめる・画面の側の 1 か所が確かめる | 0・2 | 部品の 1 か所が動かす直前に確かめる | 13・14 |
| 書けたかの確かめ | コピーは元との比べ、圧縮は末尾と項目の数、PDF は書き足したときだけ、ほかは無し | 置く口が必ず通る 1 か所で、中身の種類に合わせて確かめる・書き手ごとに確かめる | 0・4 | 置く口が必ず通る 1 か所で、中身の種類に合わせて確かめる | 10 |
| 書きかけの見分け | 自動リネームだけが Finder の印を見る。結合・同期・本棚・スマートライブラリは見ない | 日付の読み取りと一緒に 1 か所で見分ける・機能ごとに見分ける | 0・4 | 日付の読み取りと一緒に 1 か所で見分ける | 8 |
| 改名とロックの付け外し | 移動・名前の変更・ゴミ箱から戻す・ゴミ箱へ送る・写しを置く・起動時の復旧 | 1 つの口で外して動かして掛け直す・今のまま | 0・6 | 1 つの口で外して動かして掛け直す | 無し |
| 書いたものの待ち | 圧縮だけが書いたものを待つ。コピー・移動・置き換え・展開・書き出しは待たない | どの書き手もファイルを閉じる前に待ち、元や前の中身を消す操作は消す前にボリュームも待つ・移動だけが待つ | 0・2 | どの書き手もファイルを閉じる前に待ち、元や前の中身を消す操作は消す前にボリュームも待つ | 16 |
| 失敗の文 | ファイル操作は自前の文、ほかは macOS の文。番号の取り出しは 5 か所 | 部品から出る失敗を揃える・画面で文を作り直す | 0・5 | 部品から出る失敗を揃える | 15 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/FileItems/FileItems.swift | beginPlacing | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | finishPlacing | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | moveIntoPlace | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | changeRefusal | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | failure | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | settleBeforeErasing | 表 3 |
| qooViewer/Services/FileItems/FileItems.swift | removeTransferredSource | 別のボリュームへの移動で、項目ごとでなく、待った後にまとめて呼ぶ。元のロックは、消す直前にその項目だけ外し、消せなければ掛け直す。日時が当てにならない元は looksIdentical(今ある部品)で写しと比べ直す |
| qooViewer/Services/FileItems/FileItems.swift | ResolvedDestination | backupOfReplaced を消し、PlaceRequest に置き換える |
| qooViewer/Services/FileItems/FileItems.swift | restoreFromTrash | moveIntoPlace を使う |
| qooViewer/Services/FileItems/FileItems.swift | (ファイルの先頭) | aliasTemporaryFilePrefix・replaceHolderPrefix。後者は復旧だけが使うので ReplaceBackupJournal へ移す |
| qooViewer/Services/FileItems/FileItems+Archives.swift | compress | compressPlacing を消し、beginPlacing・finishPlacing の間で書く |
| qooViewer/Services/FileItems/FileOperationTypes.swift | (ファイルの先頭) | PlaceRequest・PlaceNaming・ItemChange。replaceBackupOrphaned・replacedItemKept・protectedFromReplacing を消す。受領書に元からあった場所を足す |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | checkBeforePlacing | 表 3 |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | (ファイルの先頭) | 上の文言。既存の文言の口を使う |
| qooViewer/Resources/Localizable.xcstrings | 文言 | 文言 |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | (ファイルの先頭) | 隠しの頭 6 種類を消す。PendingItem が今の寿命の決まりを受け継ぐ |
| qooViewer/Services/FileSystem/ItemChanges.swift | clearHiddenFlagLeftByTemporaryName | 消す |
| qooViewer/Services/FileSystem/WorkFolder.swift | makeWorkFolder | 本来の名前のフォルダを作って中へ書く形にする。WorkPurpose を消す |
| qooViewer/Services/Archives/ArchiveExtractor.swift | extract | 「ここに展開」は、いちばん上の項目の名前を先に取り、そこへ直に書く。作業フォルダから運ぶ所を消す。同じ書庫の中の同じフォルダは、作った項目の一覧で見分ける。書いている間のフォルダは今と同じ 0700 で、書き終えたら 0755 にする |
| qooViewer/Services/FileItems/FileItems.swift | isNewer | 作業中の日付のものを古い方とする |
| qooViewer/Services/FileSystem/ItemInfo.swift | (ファイルの先頭) | 作成日から「書きかけか」を答える所を 1 つ。自動リネームの Finder の印の見分けもここへ移す |
| qooViewer/Services/CollectionAutoFolderScanner.swift | snapshot | 書きかけの見分けを読む |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | record | 消す。forget・pendingBackupCount・FileOperationEnvironment.replaceJournal も。復旧だけ残す |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copy | 渡された場所へ写すだけにする。木をたどるのは copyfile のまま、ファイルは知らせの中で 1 つずつ自分で作る(クローンを試し、できなければ、作る → 印 → 中身 → ディスクへ落とす → 閉じる)。作った項目を一覧に書く。CLONE 無しでのやり直し(copyRetryingWithoutCloning・containsDirectoryBlockingClone)は要らなくなるので消す |
| qooViewer/Services/FileSystem/MoveVerification.swift | sourceWasModified | 写しの側を数え直す代わりに、自分が書いた数と大きさで比べる(途中で他人が入れた項目で失敗にしない) |
| qooViewer/ViewModels/FileCommands/FileCommand.swift | (ファイルの先頭) | 取り消し・やり直しで、これから動かす・消す・置き換える項目を答える口を 1 つ足す(既定は置かない。写す元は入れない)。失敗の報告に使う primaryItems は変えない |
| qooViewer/Services/SmartLibraryScanner.swift | (ファイルの先頭) | 書きかけの見分けを読む |
| qooViewer/Services/FileSystem/ItemChanges.swift | move | replaceItem に、元の作成日・タグを引き継がない形を足す。中のロックは、今と同じく先に外してから入れ替える |
| qooViewer/Services/FileSystem/ItemChanges.swift | synchronize | ボリュームごと待つ形(synchronizeVolume。F_FULLFSYNC。非対応は失敗にしない) |
| qooViewer/Services/FileSystem/ItemChanges.swift | writeAlias | 自分が O_EXCL で作ったファイルへ書く |
| qooViewer/Services/FileSystem/Writing.swift | ItemInfoChange | 作成日(書きかけの印・本来の日付)の欄を足す |
| qooViewer/Services/ShelfFolderResolver.swift | role | 書きかけの見分けを読む |
| qooViewer/Services/Archives/ZipWriter.swift | close | 書いた項目の数を返す(確かめに渡す) |
| qooViewer/Services/Archives/ZipCompressor.swift | verifyWrittenArchive | どの zip も finishPlacing から呼ぶ。圧縮だけの呼び出しを消す |
| qooViewer/Services/PDFExporter.swift | export | 書き込みの失敗を拾える書き先(CGDataConsumer)にする |
| qooViewer/Services/BookExportSource.swift | export | 項目の数を返す |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | isHiddenEvenWhenShowingHidden | `.DS_Store` だけにする |
| qooViewer/Services/AutoRename/AutoRenameService.swift | process | 開いている本の照合は changeRefusal |
| qooViewer/ViewModels/BookExportViewModel.swift | write | beginPlacing・finishPlacing を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | hasSufficientDiskSpace | 大きさの見積もりだけを残し、比べるのは checkBeforePlacing |
| qooViewer/ViewModels/FileBrowserOperations.swift | refusesBecauseOpenInViewer | refusesProtectedLocation と 1 つにし、changeRefusal の答えを見せるだけにする |
| qooViewer/ViewModels/FileCommands/FileCommandStack.swift | undo | 取り消し・やり直しの前に、対象を changeRefusal に通す(コマンドごとに書かない) |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | canChange | changeRefusal と同じ判定(パスだけの形)を読む |
| qooViewer/ViewModels/ViewerViewModel.swift | openBookIDs | 今ある openBookIDRegistry を、pathsInUse(直接開いた画像も入る)を持つ形にし、changeRefusal がこれを読む |
| qooViewerTests | 表 6 のテストと、隠しの名前・退避を参照する既存のテスト | テスト |
| docs | 15・06・08・12・13・14(表 2 の行) | 文書(依頼者の指示の後) |
| .claude/rules/home-collections-file-browser.md | 98〜100・139 | 規則(退避の記録・エイリアスの隠しの一時ファイル・開いている本の照合の場所) |
| qooViewer/App/AppStores.swift | (ファイルの先頭) | 開いている本の照合を changeRefusal へ移したので、渡していた閉包を消す |
| qooViewer/Services/CbzExporter.swift | (ファイルの先頭) | 書く場所を PendingItem で受け取り、書いた数を返す(置くのは finishPlacing) |
| qooViewer/Services/EpubExporter.swift | (ファイルの先頭) | 同上 |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | (ファイルの先頭) | 番号の取り出し(posixCode)を消し、ItemProblem(foundationError:)を使う |
| qooViewer/Services/FileSystem/PendingItem.swift | (ファイルの先頭) | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/PDFCatalogAugmenter.swift | (ファイルの先頭) | コメントだけ |
| qooViewer/ViewModels/ExternalMoveSweeper.swift | (ファイルの先頭) | pathsInUse の写し(openBookPaths)を読む |
| qooViewer/Views/ContentView.swift | (ファイルの先頭) | 開いている本の登録の名前が変わった呼び出し |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | (ファイルの先頭) | 操作が自分で照合するので、渡していた値を消す |
| qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift | (ファイルの先頭) | openBookPaths を読む |
| qooViewerTests/AppStateOpenTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/BookExportViewModelTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/CbzExportTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/EpubExportTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/AutoRenameServiceTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/FileBrowserOpenBookGuardTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/FileBrowserOperationsTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileBrowser/FileSystemChangeTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/ArchiveOperationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/DisposableVolumeTrashTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/FileItemsFailurePathTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/FileOperationErrorTextTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/FileOperationServiceTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/FileOperationVolumeTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/ItemChangesTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/PlacingTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/ReadSideTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/ReplaceBackupJournalTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/WorkFolderTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/FileOperations/WriteSideTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/ImageOrientationExportTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/PDFExportTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/PDFPageOrientationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/PageRotationTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/ShelfCoverArchiveTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/FileAccessOnTestThread.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/OpenBookPaths.swift | (ファイルの先頭) | テスト |
| qooViewerTests/WriteSideTimingTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/ZipWriterTests.swift | (ファイルの先頭) | テスト |
| qooViewer/Services/Archives/ArchiveExtractor.swift | abandon | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | classifyWhileReading | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | destinationPath | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | finish | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | finishCurrent | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | makeFile | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | makeFolder | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | openReader | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | place | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | posixFailure | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | split | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | write | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ArchiveExtractor.swift | writing | 作業フォルダへ書いて運ぶ形から、PendingItem へ直に書く形へ。番号の取り出し(posixFailure)は ItemProblem |
| qooViewer/Services/Archives/ZipCompressor.swift | workArchiveName | 作業フォルダの書庫の名前を消す |
| qooViewer/Services/Archives/ZipWriter.swift | addEntry | 書く場所を PendingItem で受け取る。書いた数を持つ |
| qooViewer/Services/Archives/ZipWriter.swift | create | 書く場所を PendingItem で受け取る。書いた数を持つ |
| qooViewer/Services/Archives/ZipWriter.swift | init | 書く場所を PendingItem で受け取る。書いた数を持つ |
| qooViewer/Services/Archives/ZipWriter.swift | newArchive | 書く場所を PendingItem で受け取る。書いた数を持つ |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | enter | 書きかけの見分け(ItemInfo.isUnfinished)を読む |
| qooViewer/Services/AutoRename/AutoRenameService.swift | inUsePaths | 開いている本の照合を changeRefusal へ移した |
| qooViewer/Services/AutoRename/AutoRenameService.swift | runPendingWork | 開いている本の照合を changeRefusal へ移した |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | appWorkingItemPrefix | 番号の見分けを消し、ItemProblem(foundationError:)を使う。`.qooViewer-` を隠す所を消す |
| qooViewer/Services/FileBrowser/FileBrowserListing.swift | classify | 番号の見分けを消し、ItemProblem(foundationError:)を使う。`.qooViewer-` を隠す所を消す |
| qooViewer/Services/FileItems/FileItems+Archives.swift | placeExclusively | 置く所を beginPlacing・finishPlacing へ移して消す |
| qooViewer/Services/FileItems/FileItems.swift | aliasTemporaryFilePrefix | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | changed | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | directoryEntryNames | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | environment | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | eraseSources | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | exchange | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | keepingBoth | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | makeAliases | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | pendingReplacement | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | protectedPaths | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | reason | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | relock | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | replaceHolderPrefix | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | replaceRefusal | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | resolved | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | sourceChangeCheck | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | sourceChanged | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileItems.swift | unlock | transfer・置き換え・退避・片付けの手順を表 3 の口へ移した残り(消したもの・その中の部品) |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | live | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | moveIntoTrash | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | openBookPaths | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | replaceJournal | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | settle | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationEnvironment.swift | trashItemSynchronously | テストで差し替える口(開いている本・ボリュームの待ち・ゴミ箱)。退避の記録を消す |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | (ファイルの先頭) | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | bytes | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | checkFits | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | deepestPath | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | deepestRelativePath | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | folder | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | init | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | largestFile | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | load | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | longestName | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | note | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | requiredBytes | 操作ごとの確かめを checkBeforePlacing へ移した。PlaceLoad は ProgressTracker の持っていた値 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | failures | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | isAcrossVolumes | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | longNameResolver | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | numbered | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | protectedFromReplacing | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/FileOperationTypes.swift | sourceRemains | 操作へ渡す値(Placing・Written・ItemChange)と受領書 |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | forget | 記録する側を消す。復旧だけ残す |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | holderPrefix | 記録する側を消す。復旧だけ残す |
| qooViewer/Services/FileItems/ReplaceBackupJournal.swift | pendingBackupCount | 記録する側を消す。復旧だけ残す |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | errorDescription | 文言 |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | (ファイルの先頭) | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | blocks | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | containsDirectoryBlockingClone | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyFile | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyOnce | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copyRetryingWithoutCloning | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | init | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | note | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | observe | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | renameLiftingProtection | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | stagingNameBytes | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | stagingPrefix | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | statusCallback | 一時名とやり直しを消し、ファイルを 1 つずつ作る |
| qooViewer/Services/FileSystem/ItemChanges.swift | (ファイルの先頭) | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemChanges.swift | liftWriteProtection | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemChanges.swift | liftingProtection | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemChanges.swift | removePartialWrite | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemChanges.swift | synchronizeVolume | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemChanges.swift | trashNow | 改名とロックの付け外し(liftingProtection)・待ち(synchronizeVolume)を 1 つに。隠しの印を外す所と片付けを消す |
| qooViewer/Services/FileSystem/ItemInfo.swift | init | 書きかけの見分けと印の日付。Finder の印の見分けを AutoRenameScanning から移した |
| qooViewer/Services/FileSystem/ItemInfo.swift | isUnfinished | 書きかけの見分けと印の日付。Finder の印の見分けを AutoRenameScanning から移した |
| qooViewer/Services/FileSystem/ItemInfo.swift | marksUnfinished | 書きかけの見分けと印の日付。Finder の印の見分けを AutoRenameScanning から移した |
| qooViewer/Services/FileSystem/ItemInfo.swift | unfinished | 書きかけの見分けと印の日付。Finder の印の見分けを AutoRenameScanning から移した |
| qooViewer/Services/FileSystem/ItemInfo.swift | unfinishedOnFAT | 書きかけの見分けと印の日付。Finder の印の見分けを AutoRenameScanning から移した |
| qooViewer/Services/FileSystem/MoveVerification.swift | add | 写しの側を数え直さず、書いた数と比べる |
| qooViewer/Services/FileSystem/MoveVerification.swift | fileSize | 写しの側を数え直さず、書いた数と比べる |
| qooViewer/Services/FileSystem/MoveVerification.swift | looksIdentical | 写しの側を数え直さず、書いた数と比べる |
| qooViewer/Services/FileSystem/MoveVerification.swift | treeSummary | 写しの側を数え直さず、書いた数と比べる |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | container | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | finish | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | init | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isLegacyTemporaryArchive | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | isPlacingLeftover | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | named | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | placingLeftoverAge | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | placingPrefix | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | remove | 隠しの頭と 24 時間の片付けを消す |
| qooViewer/Services/FileSystem/Volumes.swift | last | マウントの表が同じなら前の表を返す(全部の操作が 1 件ごとに作り直していた。計測で見つけた) |
| qooViewer/Services/FileSystem/Volumes.swift | reading | マウントの表が同じなら前の表を返す(全部の操作が 1 件ごとに作り直していた。計測で見つけた) |
| qooViewer/Services/FileSystem/WorkFolder.swift | closeSynchronized | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | create | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | createFolder | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | frameworkURL | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | location | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | prefix | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | removeIfEmpty | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | setPermissions | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/WorkFolder.swift | write | 作業フォルダの作り方と置き方を消す(PendingItem へ) |
| qooViewer/Services/FileSystem/Writing.swift | (ファイルの先頭) | 書きかけの項目へ書く口 |
| qooViewer/Services/FileSystem/Writing.swift | createFolder | 書きかけの項目へ書く口 |
| qooViewer/Services/PDFExporter.swift | finish | 書けなかった理由を拾う受け口。溜めてから書く |
| qooViewer/Services/PDFExporter.swift | flush | 書けなかった理由を拾う受け口。溜めてから書く |
| qooViewer/Services/PDFExporter.swift | init | 書けなかった理由を拾う受け口。溜めてから書く |
| qooViewer/Services/PDFExporter.swift | makeConsumer | 書けなかった理由を拾う受け口。溜めてから書く |
| qooViewer/Services/ShelfCoverArchive.swift | writeArchive | finishPlacing を通す |
| qooViewer/Services/ShelfFolderResolver.swift | isBookEntry | 書きかけの見分けを読む |
| qooViewer/Services/SmartLibraryScanner.swift | scan | 書きかけの見分けを読む |
| qooViewer/ViewModels/BookExportViewModel.swift | availableCapacity | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | export | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | runExport | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | sourceSize | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | temporarySweepLimit | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/BookExportViewModel.swift | totalSourceSize | 自前の一時名・空きの比べ・片付けを消し、FileItems.place を使う |
| qooViewer/ViewModels/FileBrowserOperations.swift | acceptsAnswer | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileBrowserOperations.swift | asking | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileBrowserOperations.swift | confirmingLocks | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileBrowserOperations.swift | openBookPaths | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileBrowserOperations.swift | refuses | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileBrowserOperations.swift | runUndoOrRedo | 断る入口を refuses の 1 つにした(changeRefusal の答えを見せる) |
| qooViewer/ViewModels/FileCommands/FileCommand.swift | itemsToChange | 取り消し・やり直しで動かす項目を答える口 |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | itemsToChange | 同上の答え。元が残った移動の取り消し |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/ViewModels/ViewerViewModel.swift | openBookIDRegistry | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/ViewModels/ViewerViewModel.swift | openBookPaths | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/ViewModels/ViewerViewModel.swift | openBookRegistry | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/ViewModels/ViewerViewModel.swift | registerOpenBook | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/ViewModels/ViewerViewModel.swift | unregisterOpenBook | 開いている本の登録を pathsInUse の写しにした |
| qooViewer/Views/FileBrowser/FileBrowserActions.swift | isOpenInViewer | changeRefusal と同じ判定を読む |
| qooViewer/App/AppStores.swift | init | 開いている本の照合を changeRefusal へ移したので、渡していた閉包を消す |
| qooViewer/Services/CbzExporter.swift | export | 書く場所を PendingItem で受け取り、書いた数を返す(置くのは finishPlacing) |
| qooViewer/Services/EpubExporter.swift | export | 同上 |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | posixCode | 番号の取り出し(posixCode)を消し、ItemProblem(foundationError:)を使う |
| qooViewer/Services/FileBrowser/FinderTagStore.swift | write | 番号の取り出し(posixCode)を消し、ItemProblem(foundationError:)を使う |
| qooViewer/Services/FileSystem/PendingItem.swift | complete | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | container | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | createFile | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | createFolder | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | didCreate | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | didPlace | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | discard | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | hasCreatedItems | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | init | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | made | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | mark | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | replaced | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | setDates | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | target | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Services/FileSystem/PendingItem.swift | url | TemporaryFile・WorkFolder の寿命の決まり、FileCopyEngine の控え、removePartialWrite を移して 1 つにした(どれも元を消した) |
| qooViewer/Views/ContentView.swift | fileBrowserMenuSelection | 開いている本の登録の名前が変わった呼び出し |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | connectActions | 操作が自分で照合するので、渡していた値を消す |
| qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift | ejectVolume | openBookPaths を読む |
| qooViewer/Views/Export/ExportWindowContent.swift | startExport | 断る理由の文をそのまま出す |
| qooViewer/Views/Export/ExportWindowContent.swift | body | 断る理由を 1 文の題で出す |
| qooViewer/Views/Export/ExportWindowContent.swift | refusalMessage | 名前の変更 |
| qooViewer/Views/Export/OpenBookExportSheet.swift | run | 確かめない理由のコメントを消す(今は確かめる) |
| qooViewer/Services/Archives/ZipWriter.swift | namingWriteFailure | ZIPFoundation の理由の無い失敗に errno を補う |
| qooViewer/Services/BookExportSource.swift | errorDescription | 失敗の文をコピーと同じにする |
| qooViewer/Services/FileOperations/FileOperationErrorText.swift | reason | OS の失敗も窓口の答えに直してから文にする |
| qooViewer/Services/ImageExporter.swift | (ファイルの先頭) | 失敗の文をコピーと同じにする |
| qooViewer/Services/ImageExporter.swift | errorDescription | 失敗の文をコピーと同じにする |
| qooViewer/ViewModels/BookExportViewModel.swift | exportAfterCheckingDiskSpace | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | exportOpenBook | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | exportRefusal | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | selectedTargets | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | sourceSizeMaterials | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | startExport | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/BookExportViewModel.swift | runExport | 始める前の確かめをファイル操作と同じにし、1 冊の書き出しも通す |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | replacedItems | やり直しで置き換える相手 |
| qooViewerTests/FileOperations/FileCommandSoundTests.swift | itemsToChange | 既定を無くしたので、偽の操作も答える |
| qooViewerTests/FileOperations/FileCommandTests.swift | itemsToChange | 既定を無くしたので、偽の操作も答える |
| qooViewer/Views/Export/ExportWindowContent.swift | insufficientSpaceMessage | 名前を refusalMessage に変える |
| qooViewer/Services/FileSystem/WorkFolder.swift | openForWriting | 利用者の場所に作るファイルは、キャッシュに溜めずに書く(SMB で更新日を保つ) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1・2・10 | aFailedExportLeavesNothingBehind(既存。退避の記録が無くなる) | CI |
| 1・2・10 | theOriginalSurvivesWhenTheDestinationIsTheSameFile(既存。隠しの名前でなく .part で書く) | CI |
| 1・2・10 | replaceSendsTheReplacedItemToTheRealTrash(既存。退避の記録が無くなる) | CI |
| 1 | partialWriteCleanupLiftsCopiedProtection(既存。片付けは控えたものだけを消す形) | CI |
| 1 | modificationRules(既存。書いた数を渡す) | CI |
| 1 | changeOutsideTheSampledWindowsIsDetected(既存) | CI |
| 1 | sameVolumeCopyClones(既存。戻り値は写し終えたか) | CI |
| 1 | createFolderAnswers(既存。途中のフォルダは作る) | CI |
| 1 | extractionPlacingRollsBackIntoTheWorkFolder(消す。作業フォルダが無くなる。途中で失敗した展開が残らないことは extractionFailsCleanlyWhenTheDiskFills) | CI |
| 1 | workFolderLifecycle(消す。作業フォルダが無くなる。途中で失敗した展開が残らないことは extractionFailsCleanlyWhenTheDiskFills) | CI |
| 1・11 | archivePartReadsThroughWindow(既存。渡す値の形だけ) | CI |
| 1・11 | synchronizeFlushesWrittenZip(既存。渡す値の形だけ) | CI |
| 2・4 | replacingALockedItemIsRefused(既存。記録を見る所を除いて FileOperationServiceTests へ) | CI |
| 6 | forgettingLeavesNothingBehind(消す。記録を作らなくなる) | CI |
| 1 | placeAnnouncesChange(消す。置く口が 1 つになり、置いた知らせは placedSaveAnnouncesChangeで見る) | CI |
| 14 | replacingAProtectedLocationIsRefused(既存。口の名前だけ) | CI |
| 8 | copyKeepsTheCreationDates(実コピーでも作成日と更新日が元と同じ。中のフォルダ・ロックされた項目も) | CI |
| 2・10 | fullDiskNeverReplacesTheExistingFile(CBZ・EPUB・PDF・保存。小さいボリュームを埋める) | CI |
| 16 | cancellingAMoveKeepsWhatWasFinished | CI |
| 1・新しく置くものの書き方・beginPlacing | newItemsAreWrittenUnderTheirOwnName(置く操作の全部を 1 つの表で回し、途中のフォルダを見る。本来の名前だけが在り、隠し・仮の名前が 0 件) | CI |
| 1 | folderAppearingAtTheDestinationDuringACopyIsNeverMergedOrRemoved(既存。先に塞がれたら混ざらずに失敗する) | CI |
| 1 | cancellingRemovesOnlyWhatWasWritten(写している途中のフォルダへ、別の項目・同じ名前のサブフォルダを足して中止する。足した項目は残り、混ざらない) | CI |
| 1 | foldersWithReadOnlyChildrenAndLinksAreCopied(0555・ロックされたフォルダ・リンク・読めないファイルを含む木) | CI |
| 1 | anItemAddedWhileCopyingDoesNotFailTheCopy(`.DS_Store` と利用者の項目) | CI |
| 1 | anItemThatAppearsBeforeWritingIsNeverOverwritten(エイリアス・画像・JSON・規則の保存・zip・PDF。名前を決めた後、書く前に置く) | CI |
| 2・既にある項目の置き換え方・finishPlacing | originalStaysInPlaceWhileReplacing(書いている途中、元が元の名前・元の中身のまま在り、隣に .part だけが見える。置き換える操作の全部) | CI |
| 2 | replaceSendsTheReplacedItemToTheTrash(既存) | CI |
| 2 | cancellingAReplaceRestoresTheOriginal(既存) | CI |
| 2 | replaceNeverRemovesAnItemThatAppearedAtTheTarget(既存。入れ替える直前に別物なら止める形へ書き直す) | CI |
| 2 | failedPlacingPutsTheOriginalBack(改名だけを失敗させる。戻すことも失敗させると、書き終えた .part が残り、両方の場所を伝える。元からあった本の保存データも残る) | CI |
| 2 | aBookOpenedWhileWritingIsNotReplaced | CI |
| 2 | longNamesFitThePartName(上限いっぱいの名前。SMB の数え方は純関数で) | CI |
| 3 | replacesWhereThereIsNoTrash(ファイル・フォルダ・同じボリュームの移動。差し替えを失敗させても元が残る。作成日とタグは写した側) | CI |
| 4 | replaceKeepsTheReplacedItemWhenTheTrashFails(既存。元がそのまま残り、置き換えない形へ書き直す) | CI |
| 5 | oldHiddenLeftoversAreListed | CI |
| 6 | putsBackAnItemLeftBehind(既存) | CI |
| 6 | theBackupIsRecordedWhileTheCopyIsInFlight(消す。記録を作らなくなる) | CI |
| 6 | cancellingAReplaceForgetsTheRecord(消す。同じ) | CI |
| 7 | staleTemporaryFilesAreSweptFromTheDestination(消す。自動で消さなくなる) | CI |
| 8・書きかけの見分け | unfinishedCopyIsRepairedByMergingAgain(書きかけを残した状態から、大きいファイル・小さいファイル・空のまま止まったファイルのどれも、もう一度結合すると完全になり、フォルダの印も外れる。写し終えた作成日は元と同じ) | CI |
| 8 | unfinishedItemsAreNotRenamedOrRegistered(コピー・圧縮・展開・書き出し・.part の途中と、落ちた残り。自動リネーム・同期・本棚・スマートライブラリ。見直しの予約が残らず、書き終えると対象になる) | CI |
| 8 | theMarkHoldsOnEveryVolumeKind(APFS・exFAT・FAT32 の使い捨てボリューム。印が付いて読め、書き終えると消える) | CI |
| 9 | copyKeepsHiddenFlagOfSource(既存) | CI |
| 9 | placeClearsHiddenFlag(既存。隠した相手を置き換えても隠したまま、だけを残す) | CI |
| 9 | extractedFolderIsNotHidden(既存。隠しの印がもともと付かないことを見る形へ) | CI |
| 9 | dotNamedItemStaysHidden(消す。外す処理が無くなる) | CI |
| 9 | clearHiddenFlagKeepsLock(消す。同じ) | CI |
| 10・書けたかの確かめ | truncatedOutputNeverReplacesTheExistingFile(CBZ・EPUB・PDF・表紙の zip・圧縮・画像・JSON・規則の保存。途中で書けなくして、前のファイルが残り失敗になる) | CI |
| 11・始める前の確かめ・checkBeforePlacing | everyPlacingOperationRefusesBeforeWriting(置く操作の全部 × 書けない・空き不足・長すぎる名前とパス) | CI |
| 12・塞がっていたときの名前 | keepingBothTakesTheNextNumberWhenTaken(名前を取る直前に塞ぐ) | CI |
| 13・14・動かしてよいかの確かめ・changeRefusal | everyChangeIsRefusedForOpenBooks(動かす操作の全部と、その取り消し・やり直し) | CI |
| 13 | booksInUseWait(自動リネーム。照合は変える直前) | CI |
| 13 | restoringChecksOpenBooksRightBeforeRenaming(自動リネーム。照合は変える直前) | CI |
| 13 | undoWithAnOpenBookStaysInHistory(開いている本をコピーした後の取り消し・やり直しは断らない。複数のうち 1 つだけが開いている本。名前の変更・一括・ゴミ箱のやり直しも。直接開いた画像も) | CI |
| 16 | removingATransferredSourceNeedsTheCopy(写しが無い・欠けている・種類が違うなら元を消さない) | CI |
| 11 | exportingTheOpenBookRefusesBeforeWriting(1 冊の書き出しも始める前に同じ文で断る) | CI |
| 15 | writingFailuresReadTheSame(どの書き手の OS の失敗もコピーと同じ文) | CI |
| 8 | mergingAnUnfinishedFolderRestoresItsDatesAndPermissions(結合で書き終えたフォルダの作成日と権限は元のもの) | CI |
| 13 | anOpenBookInTheTrashIsNotReturned(ゴミ箱の中で開いた本は戻さない) | CI |
| 13 | redoNamesTheItemsItWillReplace(やり直しで置き換える相手とゴミ箱から戻す項目) | CI |
| 2 | conflictReplaceAndUndo(失敗の説明の言葉だけ) | CI |
| 2 | movingAnItemOntoItselfSpelledInAnotherCaseDoesNothing(失敗の説明の言葉だけ) | CI |
| 13 | replacingAnOpenBookIsSkippedAndReported(失敗の説明の言葉だけ) | CI |
| 13 | replacingAnOpenBookSpelledInAnotherCaseIsRefused(失敗の説明の言葉だけ) | CI |
| 2 | replacingFolderWithLockedItemsAsks(失敗の説明の言葉だけ) | CI |
| 14 | itemsWithoutParentPermissionCanStillBeMovedAndTrashed(親への許可が無い項目) | CI |
| 15・失敗の文・failure | everyCaseNamesItsSubject(既存) | CI |
| 15・失敗の文・failure | casesHaveTheirOwnText(既存) | CI |
| 16・書いたものの待ち・settleBeforeErasing | originalsAreErasedOnlyAfterTheCopiesAreOnDisk(移動・ゴミ箱の無い置き換え・差し替えの全部。待ちを失敗させると、元が全部残り、保存データも元の側に残る。写した後に元を書き換えると、その元は残る(日時が当てにならないボリュームの扱いも)。途中で失敗しても、写し終えた分は移っている。途中で中止すると、写し終えた分だけが移っている。コピー・展開も失敗として伝わる) | CI |
| 16 | settlingWorksForItemsThatCannotBeWritten(待ちは、書けない・読めない項目、リンク、フォルダでも通る) | CI |
| 1〜16・改名とロックの付け外し・moveIntoPlace | replacingWithALockedItemKeepsTheLock(ロック・追記のみの項目を、置く・動かす・戻す) | CI |
| 1〜16・表 1 の 11 | 操作ごとの時間を前と後で比べる(コピー(1 万個・大きい 1 個)・同じボリュームと別のボリュームの移動・置き換え・結合・名前の変更 1 万件・ゴミ箱・圧縮・展開・エイリアス・CBZ と EPUB と PDF の書き出し・取り消し。前と後を交互に繰り返した中央値。共通部品にした分の差が 1% を超えたら設計を直す。8・10・16 は第一なので 1% の条件に入れず、時間を分けて出す) | 手元(数を取る。合否は CI に置かない) |
| 1・3・8・9・表 1 の 11 | NAS へ Debug 版の制御口で合成のファイルを写す・置き換える・展開する・書き出す。隠しが 0 件、作業中の日付が付いて戻る、replaceItemAt が途中で隠しを残さない、共通部品にした分の時間の差が 1% の内(8・10・16 の確かめの時間は分ける) | 実機(SMB の印と速さは手元で起きない。画面の操作は無し。始める前に声をかける) |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 新しいものは本来の名前へ直に書き、失敗・中止なら消す(表 2 の 1) | 直に書く(ソースを読んだ): KDE KIO・GLib・GNU cp・Apple mv と copyfile・swift-foundation・Midnight Commander・7-Zip の新しい書庫・The Unarchiver。文書: Windows CopyFileEx。失敗・中止で消す: KIO・Apple mv と copyfile・CopyFileEx・Nautilus の展開。残す: GNU cp・GLib。Midnight Commander は尋ねる。Finder は手元の実測で最終の名前(auto-rename-study §9)。仮の名前を既定にするのは FreeFileSync と WinSCP(SFTP)。Thunar の .partial~ は既定で切 |
| 根拠を求められた判断 | 置き換えは隣の「元の名前.part」に書き終えてから入れ替える(表 2 の 2) | KIO は .part に書いて rename。GLib は隣の仮の名前、Foundation の atomic 書き込みも隣の仮の名前。書き終え → 元を退ける(ごみ箱も選べる)→ 改名、の順は FreeFileSync の copyFileTransactional。Finder の「置き換える」は元をゴミ箱に入れない(他社の説明による。公式の記述は見つからない)ので、入れるのは今の qooViewer の動きを保つため |
| 根拠を求められた判断 | ゴミ箱の無い場所は replaceItemAt(表 2 の 3) | Apple の API で、今の書き出しも使っている。APFS・NAS(SMB)・exFAT・FAT32 で、ファイルとフォルダの入れ替えを試した。隠しの印・残り物は無し。APFS 以外のフォルダでは、途中に「F.sb-…」という見える名前が現れた。元を先に消してから改名する形(FreeFileSync)なら現れないが、失敗した時に元が残らないので選ばない |
| 根拠を求められた判断 | 書いている間の作成日の印(表 2 の 8) | Apple のヘッダ Finder.h が kMagicBusyCreationDate を「ファイルやフォルダが一時的に使用中(ダウンロード中・インストール中など)だと示すために、作成日に使う」と定めている。落ちた書きかけを古い方として書き直す使い方は Robocopy の説明書にある: 写している間は 1980 年 1 月の日付を付け、写し終えてから元の日付にするので、中断してもう一度行うと古い方として正しく写される。rsync の説明書は、直に書いて印を付けないと、書きかけが新しい日付で残ると警告している |
| 根拠を求められた判断 | FAT32・exFAT では、印を 1980 年 1 月 1 日の決まった時刻にする | Robocopy の説明書と同じ日付。使い捨てのイメージで、付け直した後の値を見た: 1946 年の日付は、exFAT では 1980 年 1 月 1 日になり、FAT32 では 2082 年に化けた。1980 年 1 月 1 日を書くと、どちらでもそのまま読めた。この日付を印として読むのは FAT32・exFAT だけ。FAT を共有している SMB は、相手の形式を見分ける手段が無いので、印の無い書きかけになる(KDE・GNU cp と同じ残り方)。APFS・NAS では 1946 年の印がそのまま読めた(NAS は 75 秒後も) |
| 根拠を求められた判断 | 印の付いた項目を、Finder で普通に扱える | 手元の macOS 27.2 で、APFS・NAS・exFAT・FAT32 のどれでも、ファイルとフォルダの名前の変更・移動・メニューからの削除ができた。淡色にはならない。複製と「開く」は APFS と NAS で試し、できた。ディスクを付けた直後の名前の変更だけは失敗したが、印の無い項目でも同じで、6 秒後には両方できた |
| 根拠を求められた判断 | エイリアスと保存を、名前を取ってから書く | writeBookmarkData は、先に自分で作ったファイルへ同じ実体のまま書けた(手元の実測)。Data.write の withoutOverwriting は、既にあれば失敗する Foundation の指定 |
| 根拠を求められた判断 | ファイルを 1 つずつ作り、作ってすぐ印を付け、閉じる前にディスクへ落とす | 手元の実測(内蔵の SSD、16 KB × 3,000 個、7 回の中央値): クローン 0.259 秒(今 0.252 秒)、実コピー 0.889 秒(今 0.949 秒)、ディスクへ落とすのを足して 0.998 秒。中身を書く前に落とした空のファイルにも印が残った。0555 のフォルダとリンクを含む木が、やり直し無しで写った(今の CLONE の形は失敗してやり直す)。先に同じ名前のサブフォルダがあると、混ざらずに止まった。いちばん上のフォルダの更新日は戻らなかったので、最後に付け直す |
| 根拠を求められた判断 | 中止・失敗では、作った項目の一覧で消す | gnome-autoar は、展開の失敗で宛先を丸ごと消す処理を、利用者のファイルを消すとして取りやめ、書いたファイルを覚えて消す案を挙げた(2021)。KIO も、自分が書いた 1 つだけを消す |
| 根拠を求められた判断 | zip を読み直してから置き換え、ディスクへ落ちるのを待つ(表 2 の 10) | Info-ZIP は、前の書庫を置き換える前に試す(-T)。Foundation の atomic 書き込みと GLib の置き換えは fsync してから改名する。PDF は、ページの数を数える形をやめた(前例が無い)。書き込みを断つと、CGDataConsumer で失敗を拾えることを手元で確かめた |
| 根拠を求められた判断 | 書いたファイルを落としてから閉じ、移動は全部が落ちてから元を消す(表 2 の 16) | KIO のソースが同じ順: 外せる装置への移動は、元を残したまま写し(m_keptSources)、最後にまとめて落とし(syncfs)、元が変わっていないことを見て 1 つずつ消す。中止しても、落とし終えてから消す。待ちに失敗すれば消さない。ファイルごとの分は、rsync の --fsync、KIO の大きいファイル、Foundation と GLib の置き換えと同じ。Windows の MOVEFILE_WRITE_THROUGH も、写し終わりに落とす。Apple mv・GNU mv・GLib・FileManager は待たない |
| 根拠を求められた判断 | 共通部品にした分の速さ(表 1 の 11。Debug 版、内蔵の SSD、前と後を交互に、最小値で比べた。NAS の直しの後に測り直した) | 速くなった: 置き換え 200 件 2.75 → 1.12 秒、結合 0.64 → 0.21 秒、別のボリュームへの移動 300 件 2.16 → 1.49 秒、名前の変更 500 件 0.41 → 0.27 秒、クローン 300 件 0.53 → 0.31 秒、同じボリュームの移動 500 件 0.68 → 0.54 秒、PDF 60 ページ 0.027 → 0.020 秒、圧縮 0.144 → 0.137 秒。変わらない(1% 内): フォルダのクローン、256 MB の実コピー。遅くなったのは第一の分だけ: 1 つずつ fsync する実コピー +8%・展開 +14%、書いた zip を読み直す CBZ・EPUB は 1 冊 3〜6 ミリ秒、エイリアス 1 件 0.4 ミリ秒、ゴミ箱と戻し 1 往復 0.7 ミリ秒(戻しも、開いている本・ボリューム・置いたものを確かめる) |
| 根拠を求められた判断 | 写したファイルの更新日が NAS で「今」になる(実機で見つけた、この変更で入った不具合) | Apple の copyfile のソースは、パスを渡すと F_NOCACHE を付けて写す。ファイルを 1 つずつ開いて写す形では付かず、閉じた後に付けた更新日が、遅れて届く書き込みで上書きされた。copyfile(3) にある COPYFILE_NOCACHE と、書く口の F_NOCACHE を足した。NAS で、付けた 30 個は全部保ち、付けない形は失った。1.94 は保っていた |
| 根拠を求められた判断 | NAS での「置き換える」とファイルの移動が、待ちの所で必ず失敗する(実機で見つけた、この変更で入った不具合) | MS-SMB2 の 3.3.5.11 は、書けない開き方のファイルへの FLUSH を STATUS_ACCESS_DENIED で断ると定めている。読むだけで開いて F_FULLFSYNC を頼んでいた。NAS で測ると、読むだけは毎回 EACCES、読み書きは毎回成功。Linux の cifs も同じ直し方(書ける開き方を探し、無ければ省く。「smb3: do not error on fsync when readonly」) |
| 根拠を求められた判断 | NAS では、ボリュームの待ちだけに頼らない | Apple の SMB のソースでは、ボリュームの待ちは、最後の書き込みから 30 秒たたないファイルをサーバーへ送らない。ファイルごとの fsync は必ず送る。だから、どのファイルも閉じる前に fsync する。ドライブの中の書き残しまで落とすには、1 回の F_FULLFSYNC を足す(fcntl(2) が「同じ装置へ先に fsync したものも落ちる」と書き、Git の core.fsyncMethod=batch が同じ使い方)。sync_volume_np は、サンドボックスの中では断られる(1 = EPERM が返る。手元の実測)ので使わない |
| 根拠を求められた判断 | 次の番号を試す・始める前の確かめ(表 2 の 11・12) | Nautilus は、塞がっていれば次の番号でやり直し、始める前に書き込みの可否と空きを確かめる。FreeFileSync は長すぎる名前を先に失敗させる |
| 根拠を求められた判断 | .part が既にあれば、消さずに「名前 2」の番号を付ける | KIO は前の残りを消すが、見えているものをアプリの判断で消さない |
| 根拠を求められた判断 | 書き出しの置き換えは、元をゴミ箱に入れず、開いている本でも通す(今と同じ) | 開いている本を同じ場所へ書き出し直す使い方がある(FileItems.place のコメント)。手順は同じで、渡す値だけが違う |
| 根拠を求められた判断 | 保存パネルで選んだファイル 1 つだけに許可があるときは、今と同じくシステムの置き換え用の場所に書く | サンドボックスが隣に作らせない。WWDC 2019 の 723 が勧める itemReplacementDirectory。元からあるファイルは元の名前のまま |
| 見送り | ゴミ箱の取り消しを「名前 2」で戻す変更(前の計画の 15) | 裏付けになる前例が見つからず、第一にも要らない。今の動き(戻さずに知らせる)のまま、名前の決め方を渡す値にして同じ部品を通す |
| 先送り | 監査の残りの全部(食い違いの残り、「1 つにするもの」41 + 12、手で揃えている 8 か所、取り下げた例外 4) | 依頼者の順(ファイル操作が第一)。この計画の次に、応答しないかもしれない読み取り・本を探して渡す・書き出しの 1 ページ・一覧の増減と付け替え・残りの部品と画面、の順で全部行う |
