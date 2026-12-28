# 本やフォルダの一覧に足す・消す・付け替える・戻すの共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | フォルダが動いたときに付け替える相手の並びを、アプリの中の移動と外で見つけた移動で 1 本にする(監査 9) |
| R2 | 本の保存データを消す口は 1 つで、開いている本は消さず、残したことを言う(監査 21) |
| R3 | スマートライブラリの対象に足す 4 つの入口(ファイルブラウザ・サイドパネル・ドロップ・「フォルダを追加…」)を 1 つの手順に通し、足さなかった理由を言う(監査 23・34) |
| R4 | コレクションに足す手順(同期の断り・消えたコレクション・表紙の依頼・結果の文)を 1 つにする(監査 32 の周り。32 自体は PR #22 で直っている) |
| R5 | フォルダの一覧を持つ店は、同じ場所かを `PlaceKey` だけで決める。よく使う項目・スマートライブラリ・シークレットフォルダは、足す・調べる・読み込む・付け替えるを同じ手順で行う(監査 39) |
| R6 | 取り消しを待つ間に動いた本は、どの削除でも新しい場所へ戻す(監査 40) |
| R7 | 閉じた補助ウインドウは、確認の相手・選択・前回の結果を持ち越さない(監査 20・44) |
| R8 | 書き出しで求めた本の識別子は、どの種類でも記録へ戻す(監査 46) |
| R9 | コードを増やさない(P27)。機能と速さを落とさない(Q51)。保存データの形式を変えない。段は 1 つ(量の見込み: 表 5 のアプリの関数 81 個。同じ中身を持つ関数をまとめるので、行は減る見込み) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| B1 | よく使う項目のフォルダを Finder で移す・名前を変えると、行は古い場所のまま残り、押すと上のフォルダが開く | 同じボリュームの中なら、シークレットフォルダなどと同じく、qooViewer に戻ったときに新しい場所へ変わる。移った先がもう登録済みなら 1 行にまとまる(アプリの中で移したときと同じ) | 画面・保存データ(よく使う項目のパス、追うためのブックマーク) | ファイルブラウザの左ペイン | docs/06-persistence.md:359-366。docs/15-file-browser.md:2184。MANUAL.md:1120 |
| B2 | フォルダが Finder で動いたと分かっても、自動リネームの「元の名前に戻した項目」とフォルダのアクセス権の一覧は古い場所のまま。戻した項目はまた名前を変えられうる。アクセス権は、起動かボリュームの着脱まで「許可なし」と答える | どちらもその場で付いていく。自動リネームの対象フォルダも付いていき、名前が変わる項目があれば確認してから動く(2026-12-27 に利用者の合意で改めた。よく使う項目の中の対象フォルダだけが動いたときは、今のまま移動の提案で尋ねる) | 保存データ(除外の一覧)・画面 | 自動リネーム、環境設定「フォルダのアクセス権」 | docs/06-persistence.md:323-326。docs/15-file-browser.md:1672 |
| B3 | 「保存データの削除」は、ビューアで開いている本の保存データも消す。その本は、閉じるまで読書位置を保存できない | 開いている本は残し、確認の文に「1 冊はビューアで開いているため、保存データを残します。…」を添える(シークレットフォルダの設定と同じ文)。選んだ本がすべて開いているときは、その文だけを出して消さない。消す口の中で残すので、自動の片付け(本ではないフォルダの掃除・置き換えられた本)でも、開いている本は残る | 画面・保存データ | 環境設定「リセット」の「保存データの削除」、自動の片付け | docs/08-export-and-import.md:429。MANUAL.md:2754 の節 |
| B4 | 「履歴の削除」のウインドウを閉じて開き直すと、前の選択・検索・削除の確認が残る | 残らない(「保存データの削除」と同じ) | 画面 | 環境設定「リセット」の「履歴の削除」 | docs/03-architecture.md:198-201。docs/08-export-and-import.md:432 |
| B5 | 「保存データの書き出し」のウインドウを開き直すと、前回の「書き出しました」やエラーが残る | 残らない(読み込みのウインドウと同じ)。書き出しの途中で閉じた回の結果は、次に開いたときに見える。チェックした種類は今のまま残る | 画面 | 保存データの書き出し | docs/03-architecture.md:198-201 |
| B6 | スマートライブラリの対象に本のフォルダを足そうとしたとき: 「フォルダを追加…」は何でも足す(直下が画像だけのフォルダでは何も並ばない)。ドロップは音だけ。サイドパネルは下に短く言う。ファイルブラウザは、全部が本ならダイアログ、ほかに足せたものがあれば何も言わない | どの入口も足さず、画面の下に「「〈名前〉」は本なので、対象フォルダにできません。」と出す。「フォルダを追加…」だけは、足せば本が 1 冊でも並ぶフォルダ(画像フォルダの本の本棚など)は今のとおり足す(2026-12-27 のレビューで改めた)。ファイルブラウザのダイアログは無くなる。「フォルダを追加…」で選んだ応答しない場所のフォルダも、足さずに言う。すでに対象のフォルダだけを選んだ・落としたときは「すでに対象フォルダです」と言う(今はパネルが無言、ドロップが音だけ)。パネルで選び直すと読む許可が付くのは今のまま。ファイルだけを落としたときの音も今のまま | 画面・保存データ(対象フォルダ) | スマートライブラリ、ファイルブラウザ、サイドパネル | docs/14-library-collections.md:1612-1618。docs/15-file-browser.md:1015-1019。MANUAL.md:1145・1342 |
| B7 | 保存データの読み込みで、スマートライブラリの対象は、同じ場所でも書き方が違うと(`/private/var/…` と `/var/…` など)別のフォルダとして 2 行になる。よく使う項目と自動リネームの対象は、以前の書き方の行が手元に残っているときだけ同じことが起きる | 1 行のまま。ふつうのフォルダでは今と変わらない | 保存データ | 保存データの読み込み、自動リネームの設定 | docs/08-export-and-import.md:355-366 |
| B8 | 履歴・コレクション・グループの削除を取り消すまでの間に、その本や自動登録フォルダを移す・名前を変えると、古い場所で戻る | 新しい場所で戻る(ブックマークの取り消しと同じ)。コレクションの本の題も、ファイル名のままのものは新しい名前になる | 保存データ | 編集メニューの「取り消す」 | docs/09-ui-and-windows.md:969-976。MANUAL.md:989 の節 |
| B9 | 保存データの書き出しで調べた本の識別子を、読書位置だけは記録に残さず、書き出すたびに調べ直す | 記録のある本は残す(レイアウト・ブックマークと同じ) | 保存データ(記録の識別子) | 保存データの書き出し(画面は変わらない) | docs/08-export-and-import.md:286・346-347 |
| B10 | 「本を追加」パネルは、入っていた本の数を「1 冊はすでにコレクションに入っていました。」のように自前の文で言う。右クリックの「コレクションに登録」は、待つ間にコレクションが消えると何も言わない | パネルも、入らなかった本があるときは、ほかの入口と同じ文(「3 冊のうち 2 冊を…に登録しました(残りは…)」)で言う。全部入ったときは今までどおり何も出ない。消えたコレクションは、どの入口も「コレクションがもう無い」と言う | 画面 | 「本を追加」パネル、右クリックの「コレクションに登録」 | docs/14-library-collections.md:983-984。MANUAL.md:917 |
| B11 | アプリの中で本を移す・名前を変えるのと、表紙の読み込み・カバーの指定・メタデータの自動の登録・レイアウトの範囲の適用・ブックマークの追加・コレクションへの追加・保存データの読み込みが重なると、もう無い元のパスに保存データを作る(同件チェックで見つけた) | 移った先の本に書く。表紙の読み込みで読んでいる間に移っていた本・レイアウトの範囲の適用は書かない(読み込みは今ある「移動したため取り込まなかった」の文で言う) | 保存データ(メタデータ・レイアウト・表紙・ブックマーク) | メタデータの編集、カバーの指定、表紙の読み込み、ブックマーク | docs/06-persistence.md:346 |
| B12 | 名前・題・著者などの欄と検索の語は、前後の空白だけを落とす。貼り付けた改行は残る所がある | どこでも前後の空白と改行を落とす | 画面・保存データ | 名前を入れる欄すべて | docs/06-persistence.md |
| B13 | コレクションの札の絵の控えは、枚数で刈り込む | 使っている量で刈り込む(ほかのディスクのキャッシュと同じ) | 作り直せるデータ | 無し(見た目は同じ) | docs/14-library-collections.md |
| B14 | 本棚の PageUp / PageDown は、画面にちょうど収まる行数のとき 1 行少なく動く。選んだ行が画面より高いとき、下端に合わせる。落とす先の枠は、面によって輪郭の無いものがある | ファイルブラウザと同じ(収まる行数だけ動く・上端に合わせる・どの面でも輪郭が付く)。ページ一覧の行も同じ | 画面 | 本棚、ページ一覧、落とす先 | docs/14-library-collections.md。docs/09-ui-and-windows.md |
| B15 | カバーの切り出し位置を変えても、インスペクタのコレクションの札だけは次に作り直すまで古い絵 | すぐ描き直す(本棚の札と同じ) | 画面 | インスペクタ | docs/14-library-collections.md |
| B16 | 細かな見た目が同じ部品の間で違う: 形式の名前「7z」と「CB7」が別に並ぶ・閉じるだけのシートの一部が Esc で閉じない・何も選んでいないインスペクタの案内のアイコンと余白・拡大率の表示の地・スマートコレクションの左の列の省略(末尾)・検索欄の × やアイコンだけのボタンに読み上げ名の無いものがある・一覧の「一致なし」が表紙の読み込みに無い | 1 つの形にそろえる(「7z / CB7」・Esc で閉じる・40pt と 16pt・知らせと同じ地・中央で省略・読み上げ名あり・「一致する本がありません」を出す) | 画面 | 書き出し、シート、インスペクタ、ビューア、スマートライブラリ、検索欄、表紙の読み込み | docs/09-ui-and-windows.md |
| B17 | メタデータの編集の「すべて選択」は、全部選ぶと「選択を解除」に変わる | チェックのトグルになる(ほかの一覧のウインドウと同じ) | 画面 | メタデータの編集 | docs/09-ui-and-windows.md |
| B18 | 画像 1 枚の本を「このアプリケーションで開く」・ドラッグで渡すと、フォルダとして扱う。規則の試し読みは「vol.3」の 3 を拡張子とみなして落とす。表紙の読み込みで待つ間にシークレットフォルダへ移った本は「取り込めなかった」に数える | ファイルとして扱う。落とさない。シークレットフォルダの本として別に数える | 画面 | ホーム、メタデータの規則、表紙の読み込み | docs/14-library-collections.md |
| B19 | フォルダの本を最後に開いていたとき、Finder でそのフォルダを見ただけで(更新日時が変わる)、次の起動で前回の本が開かない | 開く。フォルダの本は更新日時を比べない(本を開くときの確かめと同じ部品) | 画面 | 起動時に前回の本を開く設定 | docs/06-persistence.md |
| B20 | 書き出しの一覧の「メタデータあり」の印の 1 つが、ファイル名を読んだだけの本にも付く | 利用者が手を入れた本だけに付く(「保存データの削除」と同じ) | 画面 | 書き出しの一覧 | docs/08-export-and-import.md |
| B21 | 表紙の読み込みで、合計の大きさの上限を超えた画像は何も言わずに抜ける。取り込むときに zip を読み直せないと「取り込めませんでした」とだけ言う | 読まなかった数に入る。読めなかった理由も言う | 画面 | 表紙の読み込み | docs/08-export-and-import.md |
| B22 | ページ一覧の上でホイールを横に回すと縦に動く。スマートライブラリのグリッドはピンチで大きさが変わらない。コレクションとページのサムネイルは縮めると粗い | 横に回しても縦に動かない(ホームのグリッドと同じ)。ピンチで変わる。表紙と同じ補間で描く | 画面 | ページ一覧、スマートライブラリ、コレクション、サイドパネル | docs/15-file-browser.md:180-200。docs/14-library-collections.md |
| B23 | 「フォルダへ移動」の候補と表紙の名前の照合は、「ß」と「SS」、組み方の違う同じ文字を別とみなす所がある | ボリュームと同じ比べ方で同じとみなす | 画面 | フォルダへ移動、表紙の読み込み | docs/15-file-browser.md:1629 |
| B24 | 「情報を見る」と自動リネームの記録は、日時の形がほかの画面と違う | ほかと同じ形(情報は長い日付、記録は一覧の形に秒まで。今日・昨日は言葉) | 画面 | 情報を見る、自動リネームの記録 | docs/09-ui-and-windows.md |
| B25 | 並べ替え用の数の無い巻は、前後に空白があると末尾に並び、メタデータの編集では 10 が 2 の前に来る | 絞り込みと同じ読み方で、数として並ぶ | 画面 | スマートライブラリ、メタデータの編集 | docs/14-library-collections.md |
| B26 | 表紙の大きさを変えた後、帯で余白だけを囲んでも、見えていない本が選ばれることがある(続けて削除すると、その本もコレクションから外れる)。矢印キーで選んだ表紙の下が切れることがある(2026-12-28 の実機。main から) | 帯に触れた本だけが選ばれる。選んだ表紙の全体が見える | 画面 | コレクションの一覧、コレクションの中、スマートライブラリ | docs/14-library-collections.md |
| B27 | 「コレクション表紙の書き出し」「コレクション表紙の読み込み」「保存データの読み込み」の途中でウインドウを閉じると、その回の結果(件数・失敗)は一度も見えない | 次に開いたときに見える(「保存データの書き出し」と同じ)。一覧と読み込んだファイルは今のとおり捨てる。読み込みの結果があるときは、ファイルを選ぶパネルを自動では出さない | 画面 | 3 つのウインドウ | docs/03-architecture.md:194-201 |
| B28 | 書き出しの固定の保存先は、フォルダを移す・名前を変えても古いパスのまま。同じフォルダがよく使う項目などでもあると保存先が効かなくなり、書き出しのたびに選ぶパネルが出る | 付いていく(アプリの中・外とも)。環境設定の表示も新しい場所になる。パネルの前回の場所と、ファイルブラウザの「最後に表示したフォルダ」(起動時に出す設定のとき)も付いていく。フォルダを本として開いて移動が見つかったときも、同じフォルダを覚えている設定(よく使う項目など)が付いていく | 画面・保存データ(保存先のパス) | 書き出し、環境設定「レイアウト」 | docs/06-persistence.md:576-580 |
| B29 | フォルダや本の番号を振り直す(2 → 3、1 → 2)と、移動を追うための控えが別のフォルダのものと混ざり、前回開いていた本の控えも別の本のものになりうる | 混ざらない | 保存データ(項目の記録) | 無し(次に Finder で動かしたときに、違う場所へ付いていかない) | docs/06-persistence.md:371 |
| B30 | 自動リネームの実行ログの「元の名前に戻す」は、フォルダを移す・名前を変えた後は断る | 戻せる。ログの場所も新しい場所になる | 画面・保存データ(実行ログ) | 自動リネームの設定 | docs/15-file-browser.md「自動リネーム」 |
| B31 | 本と表紙を書き出すとき、「ß」と「SS」のように、ボリュームが同じとみなす名前に番号が付かない | 番号が付く(「-2」) | 書き出したファイルの中の名前 | EPUB・CBZ・表紙の書き出し | 無し |
| B32 | 「ブックマーク・レイアウトの編集」を閉じて開き直すと、前の検索の語が残り、開いている本が一覧に無いことがある | 選択・検索は残らない(「履歴の削除」と同じ) | 画面 | ブックマーク・レイアウトの編集 | docs/03-architecture.md:203-210 |
| B33 | 「本を追加」パネルの小さな表紙は、本ごとの切り出し位置を使わず、差し替えた絵も出し直さない。画像 1 枚で開いた本のウインドウの題に拡張子が付かない | 本棚と同じ位置・同じ絵。題に拡張子が付く(書庫の本と同じ) | 画面 | 「本を追加」パネル、本のウインドウの題 | docs/14-library-collections.md |
| B26 | コードの量 | アプリの Swift は 1,936 行減る。1 か所にまとめた部品のぶん、型の宣言は 20、func は 29 増える | 無し(コードだけ) | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| relocateSettings | `AppStores.relocateSettings(using: FileSystemChange)` private | `AppStores.receiveFoundMoves`(625-631 行)と `handleFileSystemChange`(738-748 行)の並び 2 本 |
| SavedFolder | `struct SavedFolder: Codable, Identifiable { id, path, url }` と `[SavedFolder]` の `folder(at:)`・`add(_:)`・`importBackup(paths:replacing:importable:)`・`relocated(using:)` | `FavoriteLocationStore.Item`・`SmartLibraryStore.Folder` と、両店の `add`・`addFolder`・`contains`・`containsFolder`・`importBackup`・`relocate` の中身。`SecretFolderStore` の `isListed`・`add(paths:)`・`remove`・`importBackup`・`relocate`(保存の形 `[String]` は変えず、`SavedFolder` の並びにして同じ手順を通し、パスだけを保存する) |
| target | `AutoRenameRule.target(at path: String) -> AutoRenameTarget?` | `AutoRenameStore` の `add`・`removeTarget(path:)`・`ruleContains`・`relocateTargets`・`relocate` と `AutoRenameService.addTarget` の `$0.path == path` 6 か所 |
| deleteAllData | `BookSavedDataEraser.deleteAllData(forBookIDs:)`(開いている本を除く)と `BookSavedDataEraser.openBooksNote(count:)` | `SecretFolderSettingsView` の `openSavedBookCount`・`deleteData` の絞り込みと、確認の文 2 つ |
| message | `SmartLibraryTargetAdding.Result.message(locale:)`(足したもの + 足さなかった理由)。`refusal(locale:)` は本だったもの・すでに対象のものも言う | `FileBrowserActions.addToSmartLibrary`・`bookFolderCannotBeSmartTarget`、`SidePanelView.addToSmartLibrary` の場合分け |
| place | `CollectionBookAdding.place(_ pending: CollectionStore.PendingItems, in: UUID, …) -> Result` | `CollectionBookAdding.add`(295-312 行)・`AddBooksPanel.addBooks`・`WelcomeDropHandling.addKnownBooks` の後半 |
| follow | `DataUndoStep.follow(_ notice: BookRelocationNotice)`。知らせは `DataUndoStack` が 1 回受けて、積んだものへ配る | `BookmarkDeletionUndo.followRelocation` と購読 |
| following | `BookRelocationNotice.following(_ rows: [Row], in: ItemRecords) -> [Row]`(行を移った先の行にし、残っている手がかりの記録も移す) | `BookmarkDeletionUndo.followRelocation` の中身、`RecordRow.relocated(to:)`、`ItemRecords.rekey` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 動いたフォルダの付け替え先 | 2(アプリの中・外) | 並びを 1 本にして両方が呼ぶ・外の側に足りないものを書き足す | 2・3 | 並びを 1 本にして両方が呼ぶ | B2(自動リネームの対象も両方で付いていくが、外では確認の印を外すので並びの外で呼ぶ。最後に開いた本は本の記録なので並びに入れず、外では今のまま、開いている本を除いた組だけに当てる) |
| 保存データの削除と開いている本 | 2(除く・除かない) | 消す口の中で除く・呼ぶ画面ごとに除く | 0・4 | 消す口の中で除く | 無し(B3 で揃う) |
| スマートライブラリの対象に足す | 4 | 手順と文を 1 つにする・足す手順だけ 1 つにする | 1・3 | 手順と文を 1 つにする | B6(対象フォルダの欄では、足せたものが目の前に並ぶので「追加しました」は出さない) |
| コレクションに足す | 3(右クリックとドロップ・パネル・ホームの中のドラッグ) | 入れる段から後を 1 つにする・文だけ 1 つにする | 1・3 | 入れる段から後を 1 つにする | B10(まだ行の無いコレクションは、パネルが作る) |
| フォルダの一覧 | 4(よく使う項目・スマートライブラリ・シークレットフォルダ・自動リネーム) | 3 店を同じ手順にし、自動リネームは比べ方を 1 つの関数にする・比べ方だけ揃える | 1・3 | 3 店を同じ手順にし、自動リネームは比べ方を 1 つの関数にする | B7(自動リネームの対象は、確認の印とボリュームを持つ) |
| 取り消しの控え | 3(ブックマーク・履歴・コレクション) | 積み場所が知らせを受けて配る・控えごとに受ける | 0・3 | 積み場所が知らせを受けて配る | 無し(B8 で揃う) |
| 閉じたときに捨てる | 2(捨てる・捨てない) | `auxiliaryWindowPresence` で捨てる・開くたびに中身を作り直す | 0・2 | `auxiliaryWindowPresence` で捨てる | 無し(B4・B5 で揃う) |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/App/AppStores.swift | relocateSettings | 表 3 |
| qooViewer/App/AppStores.swift | followFolderSettingsMovedOutsideTheApp | テストから呼べるように見せる |
| qooViewer/Models/SavedFolder.swift | (ファイルの先頭) | 表 3(新しいファイル。比べ方は `PlaceKey`、付け替えは `relocated(using:)`) |
| qooViewer/Models/SavedFolder.swift | url | `FavoriteLocationStore.Item.url` を移す |
| qooViewer/Models/SavedFolder.swift | folder | 両店の `contains`・`containsFolder` から移す |
| qooViewer/Models/SavedFolder.swift | add | 両店の `add`・`addFolder` から移す |
| qooViewer/Models/SavedFolder.swift | importBackup | 両店の `importBackup` から移す |
| qooViewer/Models/SavedFolder.swift | relocated | 両店の `relocate` と `FileSystemChange.relocating` から移す |
| qooViewer/Models/SavedFolder.swift | id | 両店の型の欄 |
| qooViewer/Models/SavedFolder.swift | path | 両店の型の欄 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | (ファイルの先頭) | `Item` を `SavedFolder` にする |
| qooViewer/ViewModels/FavoriteLocationStore.swift | items | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | url | 消す(`SavedFolder` へ) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | init | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | add | 表 3 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | importBackup | 表 3 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | item | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | reconcileStartupFavorite | 消す(呼び出し元の `LibraryImportExportService.apply` へ戻す) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | contains | 消す(呼び出し元の `canAddToFavoriteLocations` へ戻す。テスト用は `FavoriteLocationStoreForTesting.swift`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | path | 消す(`PlaceKey.spelling`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | importPath | 消す(`PlaceKey.spelling`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | relocate | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | (ファイルの先頭) | `Folder` を `SavedFolder` にする |
| qooViewer/ViewModels/SmartLibraryStore.swift | url | 消す(`SavedFolder` へ) |
| qooViewer/ViewModels/SmartLibraryStore.swift | folders | 型だけ |
| qooViewer/ViewModels/SmartLibraryStore.swift | init | 型だけ |
| qooViewer/ViewModels/SmartLibraryStore.swift | importBackup | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | containsFolder | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | addFolder | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | relocate | 表 3 |
| qooViewer/ViewModels/SecretFolderStore.swift | saved | `folders` を `SavedFolder` の並びにする(新しい、1 行) |
| qooViewer/ViewModels/SecretFolderStore.swift | isListed | `folder(at:)` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | add | `SavedFolder` の `add` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | remove | `folder(at:)` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | importBackup | `SavedFolder` の `importBackup` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | relocate | `SavedFolder` の `relocated` を使う |
| qooViewer/Services/FileOperations/FileSystemChange.swift | relocating | 消す(呼び出し元の `[SavedFolder].relocated` へ戻す) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | appliedFavorites | 型だけ |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | init | 型だけ |
| qooViewer/Models/AutoRename.swift | target | 表 3 |
| qooViewer/ViewModels/AutoRenameStore.swift | relocateTargets | 比べ方を `PlaceKey` へ |
| qooViewer/ViewModels/AutoRenameStore.swift | add | `target(at:)` を使う |
| qooViewer/ViewModels/AutoRenameStore.swift | removeTarget | `target(at:)` を使う |
| qooViewer/ViewModels/AutoRenameStore.swift | relocate | 比べ方を `PlaceKey` へ |
| qooViewer/ViewModels/AutoRenameStore.swift | ruleContains | `target(at:)` を使う |
| qooViewer/ViewModels/BookSavedDataEraser.swift | openBookIDs | `ViewerViewModel.openBookIDs`(`pageListCache` と同じく既定の値。テストだけが別の値を渡す) |
| qooViewer/ViewModels/BookSavedDataEraser.swift | deleteAllData | 表 3 |
| qooViewer/ViewModels/BookSavedDataEraser.swift | openBooksNote | `SecretFolderSettingsView.deletionMessage` から移す |
| qooViewer/Views/SecretFolderSettingsView.swift | deletionMessage | 文を共通の口へ |
| qooViewer/Views/SecretFolderSettingsView.swift | openSavedBookCount | 消す |
| qooViewer/Views/SecretFolderSettingsView.swift | deleteData | 消す(呼び出し元の `body` へ戻す) |
| qooViewer/Views/LibraryCleanupWindow.swift | body | 確認の文(B3) |
| qooViewer/Views/HistoryCleanupWindow.swift | body | `auxiliaryWindowPresence` を付ける |
| qooViewer/Views/LibraryExportWindow.swift | body | `auxiliaryWindowPresence` を付ける |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | refusal | 本だったものも言う |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | message | 表 3 |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | add | すでに対象のものにも読む許可を付ける(`FolderAccessStore.add`。パネルの今の働き)。消えたコレクションも `report` へ渡る(B10) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | secretRefusedMessage | 消す(呼ぶ所が 1 つになったので `refusal` へ) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | addedMessage | 消す(同じく `message` へ) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | body | 欄の宣言だけ(次の型の欄) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addDroppedFolders | 消す(ドロップとパネルが同じ関数を呼ぶ) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addFolder | 消す(呼び出し元のボタンへ戻す) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addFolders | `addDroppedFolders` の中身。`SmartLibraryTargetAdding.add` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | 呼ぶ名前だけ |
| qooViewer/Views/SidePanelView.swift | addToSmartLibrary | 消す(呼び出し元の `linkedFeatureItems` へ戻す) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | addToSmartLibrary | `Result.message` を使う |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | bookFolderCannotBeSmartTarget | 消す |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | (ファイルの先頭) | `Result` の欄 |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | message | 消えたコレクションの文を足す |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | add | 後半を `place` へ |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | place | 表 3 |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | cache | 欄の宣言だけ(次の型の欄) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | addBooks | 消す(呼び出し元の `add` へ戻す) |
| qooViewer/Views/Welcome/WelcomeView.swift | addDropped | 消えたコレクションの確かめと文の継ぎ足しを消す |
| qooViewer/Views/Welcome/WelcomeView.swift | addKnownBooks | `CollectionBookAdding.place` を使う |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | relocationSubscription | `BookmarkDeletionUndo` から移す |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | follow | `DataUndoStep` の口の宣言 |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | push | 最初に積んだときに購読を始め、積んだものへ配る |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | (ファイルの先頭) | import と `DataUndoStep` の口 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | (ファイルの先頭) | 控えを持ち替えられる形にする |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | relocationSubscription | 消す |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | init | 閉包に控えを捕まえさせず、値を持つ |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | followRelocation | 消す |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | follow | 表 3 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | following | 表 3 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | undo | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | redo | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | discard | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | record | 控えを書き換えられるようにする |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | relocate | 控えを新しい場所へ書き換える閉包(ほかの 3 つと同じ控えを握る) |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | (ファイルの先頭) | 控えの行を書き換えられるようにする |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | follow | `BookRelocationNotice.following` を使う |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | init | 欄の宣言だけ |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | shortfall | 欄の宣言だけ(次の型の欄) |
| qooViewer/ViewModels/RecentFilesStore.swift | (ファイルの先頭) | `RemovalRecord` の行を書き換えられるようにする |
| qooViewer/ViewModels/RecentFilesStore.swift | records | 取り消しの控えが手がかりの記録へ届くように見せる |
| qooViewer/ViewModels/RecentFilesStore.swift | remove | 欄の宣言だけ(次の型の欄) |
| qooViewer/Services/Persistence/RecordRow.swift | relocated | 返す型を行の型そのものにする(ブックマークだけが持っていた同じ関数を消せる) |
| qooViewer/Services/Persistence/BookmarkRow.swift | relocated | 消す |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | exportReadingStates | 消す(呼び出し元の `buildExportFile` へ戻す。`ItemRecords.backfill` はそのまま使う) |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | policy | 有無を確かめる綴りを `PlaceKey.spelling` へ(2 か所) |
| qooViewer/ViewModels/AppPreferences.swift | (ファイルの先頭) | コメントの型の名前だけ |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | (ファイルの先頭) | コメントの列挙だけ |
| qooViewer/Services/Identity/ItemRecords.swift | Owner | コメントの列挙だけ |
| qooViewer/Localizable.xcstrings | (ファイルの先頭) | 使わなくなった文を消す |
| qooViewerTests/AppStoresWiringTests.swift | 外の移動の試験に、よく使う項目・除外を足す | テスト |
| qooViewerTests/LibraryCleanupTests.swift | 開いている本を残す試験を足す | テスト |
| qooViewerTests/LibraryBackupTests.swift | 書き方の違う同じ場所の試験を足す | テスト |
| qooViewerTests/DataUndoTests.swift | 履歴・コレクションの付け替えの試験を足す。`NoOpStep` に `follow` | テスト |
| qooViewerTests/MenuBarStateTests.swift | `MenuBarTestStep` に `follow` | テスト |
| qooViewerTests/SheetAndFeedbackPortTests.swift | `FailingStep` に `follow` | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 本のフォルダの断りを知らせで確かめる | テスト |
| qooViewerTests/FileBrowser/AutoRenameServiceTests.swift | 書き方の違う同じ対象の試験を足す | テスト |
| qooViewerTests/StalledPlacesTests.swift | 断りの文 | テスト |
| qooViewerTests/WelcomeDropHandlingTests.swift | 消えたコレクションの試験を右クリックの入口にも足す | テスト |
| qooViewer/Services/LibraryJSONSchema.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | sync | 無し(付け替えたパスは作り直す) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | relocated | 無し(作り直すパスと、今のブックマークを作ったときのパス。値 1 つ) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | relocate | 無し(付け替えたパスを控える) |
| qooViewer/ViewModels/AutoRenameStore.swift | relocateExcludedPaths | `FileSystemChange.relocator()`(組が多いとき) |
| qooViewer/ViewModels/FileBrowserState.swift | handleFileSystemChange | `FileSystemChange.relocator()`(履歴の件数だけ組をなめない) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | handleFileSystemChange | `FileSystemChange.relocator()`(同上) |
| qooViewer/ViewModels/FileBrowserState.swift | relocated | `FileSystemChange.relocator()`(同上) |
| qooViewer/ViewModels/FileBrowserState.swift | relocatedEntry | 無し(手前の行だけ) |
| qooViewer/ViewModels/FileBrowserState.swift | relocatedSelection | `FileSystemChange.relocator()`(同上) |
| qooViewer/ViewModels/SidePanelBrowserState.swift | relocated | `FileSystemChange.relocator()`(同上) |
| qooViewer/Services/BookRelocation.swift | make | `FileSystemChange.relocator()`(重なっていた前置きの除外を外す) |
| qooViewer/Services/BookRelocation.swift | unlessMoved | `BookIDFollower` に足す(待つ前の場所の手がかりを捨てる。呼び出し元 6 つ) |
| qooViewer/Services/BookRelocation.swift | init | `BookIDFollower` に元の bookID を持たせる |
| qooViewer/Services/BookRelocation.swift | original | 同上(値 1 つ) |
| qooViewer/ViewModels/LayoutStore.swift | setExternalCover | `BookIDFollower` |
| qooViewer/ViewModels/LayoutStore.swift | setShelfCoverImage | `BookIDFollower` |
| qooViewer/ViewModels/CoverOverrideController.swift | rowAnchorsFollowingRelocation | 自前の控え `inFlightWriteTargets` を `BookIDFollower` に。`rowAnchors` を戻す |
| qooViewer/ViewModels/CoverOverrideController.swift | rowAnchors | 消す(呼び出し元へ戻す) |
| qooViewer/ViewModels/CoverOverrideController.swift | init | `inFlightWriteTargets` の付け替えを外す |
| qooViewer/ViewModels/CoverOverrideController.swift | inFlightWriteTargets | 消す(`BookIDFollower`) |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | setPageLayout | `BookIDFollower` |
| qooViewer/ViewModels/BookmarkStore.swift | addBookmark | `BulkRenameBookmarksSheet.applyRenaming` と `BookmarkListView.addBookmark` の同じ手順を移す(呼び出し元 2 つ) |
| qooViewer/Views/BookmarkListView.swift | addBookmark | `BookmarkStore.addBookmark(toUnopenedBook:…)` |
| qooViewer/Views/BulkRenameBookmarksSheet.swift | applyRenaming | `BookmarkStore.addBookmark(toUnopenedBook:…)` |
| qooViewer/ViewModels/ShelfCoverImportViewModel.swift | apply | `BookIDFollower`。`anchorsForNewRow` を戻す |
| qooViewer/ViewModels/ShelfCoverImportViewModel.swift | anchorsForNewRow | 消す(呼び出し元へ戻す) |
| qooViewer/ViewModels/MetadataGenerator.swift | relocations | 無し(本が移った回数。値 1 つ) |
| qooViewer/ViewModels/MetadataGenerator.swift | relocate | 無し(回数を数える) |
| qooViewer/ViewModels/MetadataGenerator.swift | moved | 無し(書き方だけ) |
| qooViewer/ViewModels/MetadataGenerator.swift | run | 無し(控えた一覧が古くなったら次の回で読み直す) |
| qooViewer/ViewModels/MetadataGenerator.swift | write | 無し(同上) |
| qooViewer/Views/MetadataEditor/MetadataEditorView.swift | checkExistence | `FileSystemChange.relocator()`(重なっていた前置きの除外を外す) |
| qooViewerTests/BookLayoutEditorTests.swift | aBookMovedWhileMeasuringGetsNoLayoutAtTheOldPath | テスト |
| qooViewerTests/LayoutStoreTests.swift | coversFollowABookMovedWhileSaving | テスト |
| qooViewerTests/LayoutStoreTests.swift | moving | テスト |
| qooViewerTests/LayoutStoreTests.swift | bookmarksForUnopenedBooksFollowAMove | テスト |
| qooViewerTests/MetadataGeneratorTests.swift | booksMovedWhileBeingProbedAreNotRegisteredAtTheOldPath | テスト |
| qooViewerTests/MetadataGeneratorTests.swift | booksMovedWhileBeingWrittenAreNotRegisteredAtTheOldPath | テスト |
| qooViewerTests/ShelfCoverImportTests.swift | booksMovedWhileReadingGetNoCover | テスト |
| qooViewer/ViewModels/CollectionStore.swift | relocateAutoFolders | `FileSystemChange.relocator()`(組が多いとき) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | refreshConfirmations | 無し(調べている間に規則が変わったら、その答えを使わず調べ直す) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | isOutdated | 無し(計画が古くなったか。呼び出し元 2 つ) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | runPendingWork | 無し(途中で規則が変わったら、残りを新しい計画で読み直す) |
| qooViewer/Services/AutoRename/AutoRenameService.swift | process | 無し(同上) |
| qooViewer/Models/AutoRename.swift | follow | `AutoRenameStore.relocate(targetIDs:to:anchors:)` の状態を戻す処理を移し、`relocateTargets` と共に使う |
| qooViewer/ViewModels/AutoRenameStore.swift | relocate | 状態を戻す処理を `AutoRenameTarget.follow` へ |
| qooViewer/Services/AutoRename/AutoRenameService.swift | performAvailabilityPass | 無し(調べている間に対象が変わったら、その答えを使わず調べ直す) |
| qooViewer/Services/CollectionAutoFolderScanner.swift | finishScan | `CollectionStore.DirectChildMatcher`(走査している間に替えたフォルダの、前のフォルダの本を足さない) |
| qooViewerTests/ItemInfoTests.swift | 開いている記述子を、その試験の木の中だけで数える(並んで走る試験の分が混ざって落ちた) | テスト |
| qooViewerTests/CollectionAutoFolderScanTests.swift | 走査している間にフォルダを替える試験を足す | テスト |
| qooViewer/ViewModels/FolderAccessStore.swift | handleFileSystemChange | `FileSystemChange.relocator()`(組が多いとき) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | movedFolders | `ItemFacts.resolvingLinks`(記号リンクを通るだけの場所を「動いた」にしない) |
| qooViewer/ViewModels/FolderAccessStore.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/ViewModels/MetadataCorpusStore.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/Views/SecretFolderSettingsView.swift | body | `deleteData` を呼び出し元へ戻す |
| qooViewer/Views/Welcome/AddBooksPanel.swift | add | `addBooks`・`finishAdding` を呼び出し元へ戻す |
| qooViewer/Views/Welcome/AddBooksPanel.swift | finishAdding | 消す(`add` へ戻す) |
| qooViewerTests/Support/AppStoresHarness.swift | コメントの、消した関数の名前だけ | テスト |
| qooViewerTests/Support/FavoriteLocationStoreForTesting.swift | `contains` を `FavoriteLocationStore` から移す | テスト |
| qooViewer/App/AppStores.swift | bumpRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: AppStores.scheduleBump |
| qooViewer/App/AppStores.swift | onToggle | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: AppStores.init |
| qooViewer/App/HomeMenuCommands.swift | createCollection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: HomeMenuCommands.fileBrowserSelectionItems |
| qooViewer/App/MenuBar/EditMenuCommands.swift | pageTarget | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: EditMenuCommands.body |
| qooViewer/App/MenuBar/ViewMenuCommands.swift | viewerToggle | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: ViewMenuCommands.body |
| qooViewer/Models/BookMetadata.swift | sortableVolume | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookMetadataRow.exportableVolumeSort・MetadataWorkspace.init・SmartLibrary.numberValue・SmartLibrary.sortedIndices |
| qooViewer/Models/ByteReading.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/ByteReading.swift | hasBytes | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: MediaContainerSniffer.sniff・PDFCatalogAugmenter.find・PDFCatalogAugmenter.indirectReference・PDFCatalogAugmenter.lastRange ほか |
| qooViewer/Models/ByteReading.swift | unsigned | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 14: CentralDirectoryZipReader.le16・CentralDirectoryZipReader.le32・CentralDirectoryZipReader.le64・MatroskaDimensionReader.dimensionsInTrackEntry ほか |
| qooViewer/Models/CappedMemo.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/CappedMemo.swift | remember | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 12: AutoRenameService.process・CollectionStore.collections・CollectionStore.items・FileBrowserAppKitParts.aliasIcon ほか |
| qooViewer/Models/Clamping.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/Clamping.swift | addingClamped | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 13: ArchiveExtractionPlan.checkLimits・ArchiveExtractionPlan.init・ArchiveExtractor.extract・BookThumbnailer.readsTooMuchBefore ほか |
| qooViewer/Models/Clamping.swift | clamping | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 64: AppPreferences.storedDouble・AppPreferences.thumbnailHoverPreviewSideLength・BookWindowOpener.placedFrame・BulkRenameBookmarksSheet.previewOriginalColumnWidth ほか |
| qooViewer/Models/DelayedTask.swift | forEachBatch | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookLocating.gatherHints・MetadataBackup.applyMetadata・MetadataGenerator.write・ReadingStatesBackup.applyReadingStates |
| qooViewer/Models/DelayedTask.swift | isScheduled | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: DelayedTask.schedule |
| qooViewer/Models/DelayedTask.swift | offMain | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionCoverExtractor.refreshCoversOnce・NameCheckView.update |
| qooViewer/Models/DelayedTask.swift | schedule | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 12: AppStores.scheduleBump・CollectionCoverExtractor.scheduleRefill・FileBrowserOperations.push・FileBrowserTreeWatch.setNeedsUpdate ほか |
| qooViewer/Models/FileNameValidation.swift | firstAvailable | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: ArchiveExtractionPlan.availableName・BulkRename.avoiding・BulkRename.plan・CollectionStore.uniqueName ほか |
| qooViewer/Models/FileNameValidation.swift | isASCIIControl | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: ArchiveExtractionPlan.components・CollectionCoverSourceStore.document・ShelfCoverArchive.sanitized |
| qooViewer/Models/FileNameValidation.swift | joined | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: AutoRename.applying・BulkRename.avoiding・BulkRename.numberSuffix・BulkRename.plan ほか |
| qooViewer/Models/MangaBook.swift | assumed | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: BookLayoutEditorViewModel.pageOrderSource・BulkRenameBookmarksSheet.resolveCoverPageKey・CoverOverrideController.resolveDefaultCoverName |
| qooViewer/Models/NameSorting.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/NameSorting.swift | compare | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: Documents.trim・FolderBrowserSort.compare・NameSorting.compare・NameSorting.precedes |
| qooViewer/Models/NameSorting.swift | isWithin | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: SmartLibrary.matches・SmartLibrary.matchesNonText |
| qooViewer/Models/NameSorting.swift | precedes | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: BookInternalBrowsing.sortedEntries・CollectionTileImageStore.pruneOldSheets・FileBrowserOperations.bulkRename・ItemSortOption.order ほか |
| qooViewer/Models/NameSorting.swift | sortedByName | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 17: ArchiveExtractor.extract・BookExportViewModel.applyEligibleBookIDs・BookExportViewModel.followRelocation・BookmarkListView.displayedRows ほか |
| qooViewer/Models/NonBlankText.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/NonBlankText.swift | isSameName | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: CollectionStore.hasCollectionNamed・CollectionStore.hasLibraryNamed・HomeMenuState.library |
| qooViewer/Models/NonBlankText.swift | nonBlank | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 52: AppPreferences.privateWindowTitle・AppUpdater.validate・AutoRename.displayName・BookExportSource.cleaned ほか |
| qooViewer/Models/NonBlankText.swift | trimmed | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 37: AppPreferences.defaultPrivateWindowTitlePrefix・AutoRename.bareExtension・BookMetadata.trimmed・BookMetadataStore.mergedLegacyValues ほか |
| qooViewer/Models/PageLayoutState.swift | excludedKeys | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 6: BookExportSource.init・BookExportViewModel.prepare・LayoutStore.excludedPageKeys・ViewerViewModel.applyLayoutData ほか |
| qooViewer/Models/RecencyOrdered.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/RecencyOrdered.swift | remove | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: MemoryLRUCache.remove・NestedArchiveResolver.evictIfNeeded・PDFDocumentCache.document |
| qooViewer/Models/RecencyOrdered.swift | removeAll | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: MemoryLRUCache.removeAll・NestedArchiveResolver.purgeAll・PDFDocumentCache.removeAll |
| qooViewer/Models/RecencyOrdered.swift | store | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: MemoryLRUCache.store・NestedArchiveResolver.materialized・PDFDocumentCache.document |
| qooViewer/Models/RecencyOrdered.swift | touch | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: RecencyOrdered.store・RecencyOrdered.use |
| qooViewer/Models/RecencyOrdered.swift | use | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: MemoryLRUCache.object・NestedArchiveResolver.materialized・PDFDocumentCache.document |
| qooViewer/Models/RegisteredType.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/RegisteredType.swift | registered | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: BulkRename.isRegisteredExtension・FileBrowserAppKitParts.fileKind・HomeInspectorInfo.kind・ImageExporter.canWrite ほか |
| qooViewer/Models/SmartLibrary.swift | url | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: HomeInspectorBookView.sourceURL・HomeInspectorInfo.init・SmartLibrary.fileBrowserEntry・SmartLibraryListView.outlineView ほか |
| qooViewer/Models/ThumbnailCaptionStyle.swift | color | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: AppearanceSettings.effectiveCurrentPageBorderColor・AppearanceSettings.effectiveFilmstripHighlightColor |
| qooViewer/Models/UndoHistory.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/UndoHistory.swift | compactMap | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: MetadataWorkspace.carryRelocations・MetadataWorkspace.forgetUndo |
| qooViewer/Models/UndoHistory.swift | depth | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: UndoHistory.push |
| qooViewer/Models/UndoHistory.swift | push | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: DataUndoStack.push・FileCommandStack.run・MetadataWorkspace.finishEdit |
| qooViewer/Models/UndoHistory.swift | redo | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Models/UndoHistory.swift | undo | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Models/UniquedSequence.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Models/UniquedSequence.swift | uniqued | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 16: AutoRenameService.preview・BookExportViewModel.followRelocation・BookLayoutRow.rewritePageOrder・BookListMigration.migrateCoverRedo ほか |
| qooViewer/Models/ViewerAction.swift | move | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: GoMenuCommands.viewerMoveMenuItems・ViewerView.contextMenuContent |
| qooViewer/Models/ViewerAction.swift | shiftOnePage | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: GoMenuCommands.viewerMoveMenuItems・ViewerView.contextMenuContent |
| qooViewer/Services/Archives/ArchiveReading.swift | collect | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ArchiveReading.data・RarArchiveReader.data |
| qooViewer/Services/Archives/ArchiveReading.swift | isBookFileName | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 11: BookFileName.bookExtension・BookFileName.displayName・BookSavedDataEraser.isNonBookFolder・CollectionDropClassifier.classify ほか |
| qooViewer/Services/Archives/ArchiveReading.swift | isDocumentFileName | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: ArchiveReading.isBookFileName・BookInternalBrowsing.archiveEntries・BookInternalBrowsing.folderEntries・CollectionCoverExtractor.refreshCoversForRetiredOrderSettingIfNeeded ほか |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | extraField | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CentralDirectoryZipReader.unicodePath・CentralDirectoryZipReader.zip64Values |
| qooViewer/Services/Archives/EntryNameDecoder.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Services/Archives/EntryNameDecoder.swift | archiveEncoding | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/Archives/EntryNameDecoder.swift | codepage437 | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CentralDirectoryZipReader.readCentralDirectory・EntryNameDecoder.rawBytes |
| qooViewer/Services/Archives/EntryNameDecoder.swift | codepage936 | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: EntryNameDecoder.fallbackCandidates |
| qooViewer/Services/Archives/EntryNameDecoder.swift | codepage949 | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: EntryNameDecoder.fallbackCandidates |
| qooViewer/Services/Archives/EntryNameDecoder.swift | codepage950 | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: EntryNameDecoder.fallbackCandidates |
| qooViewer/Services/Archives/EntryNameDecoder.swift | correctedPath | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: CentralDirectoryZipReader.path |
| qooViewer/Services/Archives/EntryNameDecoder.swift | decode | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: EntryNameDecoder.encoding・ZipArchiveReader.correctedPath |
| qooViewer/Services/Archives/EntryNameDecoder.swift | decodedAsUTF8 | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ZipArchiveReader.correctedPath・ZipArchiveReader.init |
| qooViewer/Services/Archives/EntryNameDecoder.swift | decodesAll | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/Archives/EntryNameDecoder.swift | detect | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: EntryNameDecoder.encoding・ZipArchiveReader.correctedPath |
| qooViewer/Services/Archives/EntryNameDecoder.swift | encoding | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: ZipArchiveReader.init |
| qooViewer/Services/Archives/EntryNameDecoder.swift | fallbackCandidates | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: EntryNameDecoder.encoding |
| qooViewer/Services/Archives/EntryNameDecoder.swift | fromCFStringEncoding | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: EntryNameDecoder.codepage437・EntryNameDecoder.codepage936・EntryNameDecoder.codepage949・EntryNameDecoder.codepage950 |
| qooViewer/Services/Archives/EntryNameDecoder.swift | localDate | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/Archives/EntryNameDecoder.swift | rawBytes | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ZipArchiveReader.correctedPath・ZipArchiveReader.init |
| qooViewer/Services/Archives/EntryNameDecoder.swift | zipFoundationDate | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/BookRelocation.swift | notices | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/BookRelocation.swift | withoutBlocked | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookRelocation.moves・Records.mergingMoves |
| qooViewer/Services/BookWindowOpener.swift | onNextContentWindowShown | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookWindowOpener.prepareNextNewWindowOnceShown・QooViewerApp.hideLaunchWindowWhenShown |
| qooViewer/Services/CollectionAutoFolderScanner.swift | requestExistenceRefreshIfWanted | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionAutoFolderScanner.finishScan・CollectionAutoFolderScanner.recheckPendingFiles |
| qooViewer/Services/CollectionAutoFolderScanner.swift | SettlingObservation | 足した。自動登録フォルダと自動リネームが別々に持っていた観測の型と「書き終わったか」の判定をまとめた型。使う所 2: CollectionAutoFolderScanner(本 1 件)・AutoRename.isSettled(ファイル・フォルダ) |
| qooViewer/Services/CollectionCoverExtractor.swift | refillRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: CollectionCoverExtractor.scheduleRefill |
| qooViewer/Services/CollectionTileImageStore.swift | budget | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: CollectionTileImageStore.composeAndWrite |
| qooViewer/Services/ConcurrencySlots.swift | background | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/ConcurrencySlots.swift | backgroundLimit | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/ConcurrencySlots.swift | cancel | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CoverOverrideController.acquireNameLoadSlot・StackNestRequestGate.acquire |
| qooViewer/Services/ConcurrencySlots.swift | display | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/ConcurrencySlots.swift | resumeWaiters | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ConcurrencySlots.promote・ConcurrencySlots.release |
| qooViewer/Services/CoverImageResolver.swift | aspectRatio | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 8: BookCoverEditAreas.body・BookCoverEditAreas.frameSize・FileBrowserIconView.drawThumbnail・HomeInspectorInfo.frameSize ほか |
| qooViewer/Services/DiskCacheBudget.swift | store | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserThumbnailDiskCache.store・ThumbnailDiskCache.store |
| qooViewer/Services/FileBrowser/FileBrowserSystemIcon.swift | slots | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileBrowserSystemIcon.startWaitingLoads |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | remoteSlots | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: FileBrowserThumbnailProvider.finish・FileBrowserThumbnailProvider.pump・FileBrowserThumbnailProvider.waitUntilIdle |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | slots | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: FileBrowserThumbnailProvider.finish・FileBrowserThumbnailProvider.pump・FileBrowserThumbnailProvider.waitUntilIdle |
| qooViewer/Services/FileItems/FileItems.swift | mergeStep | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserOperationViews.keptItems・FileItems.merge |
| qooViewer/Services/FileItems/FileItems.swift | relock | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileItems.deletePermanently・FileItems.moveToTrash |
| qooViewer/Services/FileItems/FileOperationPreflight.swift | exclude | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileItems.merge |
| qooViewer/Services/FileNodeIdentifier.swift | identified | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookmarksBackup.exportBookmarks・CollectionsBackup.exportCollections・LayoutsBackup.exportLayouts・LibraryImportExportService.buildExportFile |
| qooViewer/Services/FileOperations/FileSystemChange.swift | delivery | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileSystemChange.report |
| qooViewer/Services/FileSystem/FileSystem.swift | early | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/FileSystem/FileSystem.swift | hasAnswered | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/FileSystem/FileSystem.swift | isFinished | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: QuickLookThumbnail.result |
| qooViewer/Services/FileSystem/ItemInfo.swift | displaySize | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: CollectionAutoFolderScanner.snapshot・FileBrowserLinkResolver.info・FileBrowserListing.makeEntry・HomeInspectorInfo.sum |
| qooViewer/Services/FileSystem/ItemInfo.swift | isAliasFile | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserLinkResolver.info・FileBrowserLinkResolver.target |
| qooViewer/Services/FileSystem/ItemInfo.swift | isKnownUnwritable | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileOperationPreflight.checkWritable・RecordStoreFiles.storeFolderCannotBeWritten |
| qooViewer/Services/FileSystem/ItemInfo.swift | posixCode | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ItemChanges.isTransientRemovalFailure・ItemInfo.init |
| qooViewer/Services/FileSystem/Listing.swift | allNames | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookSavedDataEraser.isNonBookFolder・ComicInfoResolver.lookupInFolder・FileBrowserOperations.names・ZipCompressor.collect |
| qooViewer/Services/FileSystem/Listing.swift | wholeTree | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 6: FileItems.lockedItems・FileOperationPreflight.walk・HomeInspectorInfo.sum・MoveVerification.treeSummary ほか |
| qooViewer/Services/FileSystem/ReadableFile.swift | pwriteFully | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ReadableFile.fetch・TemporaryFileStore.spillToTemporaryFile |
| qooViewer/Services/FileSystem/TemporaryFileStore.swift | staleEntries | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: TemporaryFileStore.removeStaleSessionDirectories・TemporaryFileStore.temporaryUsage |
| qooViewer/Services/FileSystem/Volumes.swift | namesChanged | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: Volumes.noteNamesChanged |
| qooViewer/Services/Identity/PlaceKey.swift | anyAncestor | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: PlaceKey.isAtOrUnder・PlaceKey.path・PlaceKey.selfAndAncestors |
| qooViewer/Services/Identity/PlaceKey.swift | depth | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: FileBrowserTreePath.plan・FileItems.isSameItemOrInside・PlaceKey.respell |
| qooViewer/Services/Identity/PlaceKey.swift | outermost | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: AutoRenameScanning.roots・AutoRenameService.runPendingWork・FileBrowserTreeWatchPlan.make・SmartLibraryScanner.scan |
| qooViewer/Services/Identity/PlaceKey.swift | relativePath | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 8: AutoRename.snapshot・BookRelocation.relocated・BookRelocation.repairs・Documents.entries ほか |
| qooViewer/Services/ImageDecoder.swift | applyOrientation | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ImageDecoder.orientedDrawing・PDFPageGeometry.prepare |
| qooViewer/Services/ImageDecoder.swift | header | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: ImageDecoder.decodePixels・ImageDecoder.hasAcceptablePixelCount・ImageDecoder.headerInfo・ImageIntegrityCheck.inspect |
| qooViewer/Services/ImageDecoder.swift | opaqueContext | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookThumbnailer.render・CollectionTileImageStore.compose・ContrastCorrector.downsampledRGBAPixels・ImageDecoder.flattened |
| qooViewer/Services/MenuBarMenuGate.swift | flushRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: MenuBarMenuGate.scheduleFlush |
| qooViewer/Services/MenuBarMenuGate.swift | isEmpty | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: MenuBarMenuGate.scheduleFlush |
| qooViewer/Services/MenuBarMenuGate.swift | items | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/MenuBarMenuGate.swift | runAll | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: MenuBarMenuGate.flush |
| qooViewer/Services/MenuBarMenuGate.swift | set | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: MenuBarMenuGate.onMenuBarMenuDidClose・MenuBarMenuGate.run |
| qooViewer/Services/PDFDictionary.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Services/PDFDictionary.swift | array | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: PDFImageExtractor.filterNames・PDFImageExtractor.resolveColorSpace |
| qooViewer/Services/PDFDictionary.swift | dictionary | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: PDFCatalogAugmenter.verify・PDFImageExtractor.collectImageStreams・PDFImageExtractor.largestImage・PDFStructureResolver.readingDirection |
| qooViewer/Services/PDFDictionary.swift | integer | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: PDFImageExtractor.collectImageStreams・PDFImageExtractor.extractParts・PDFImageExtractor.resolveColorSpace |
| qooViewer/Services/PDFDictionary.swift | name | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: PDFCatalogAugmenter.verify・PDFImageExtractor.collectImageStreams・PDFImageExtractor.filterNames・PDFImageExtractor.indexedColorSpace ほか |
| qooViewer/Services/PDFDictionary.swift | stream | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: PDFCatalogAugmenter.verify・PDFImageExtractor.indexedColorSpace・PDFImageExtractor.resolveColorSpace・PDFXMPMetadata.readPacket |
| qooViewer/Services/PDFDocumentCache.swift | inMemory | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: PDFDocumentCache.document・PDFDocumentCache.removeAll |
| qooViewer/Services/PDFDocumentCache.swift | onDisk | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/PDFImageExtractor.swift | largestImage | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: PDFImageExtractor.extractParts・PDFImageExtractor.imageFormat・PDFImageExtractor.largestEmbeddedImagePixelSize |
| qooViewer/Services/PDFXMPMetadata.swift | timestampStyle | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: PDFXMPMetadata.packet |
| qooViewer/Services/PageLoader.swift | nestedArchiveStatistics | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: PageLoader.cacheStatistics・PageLoader.memoryUsageItems |
| qooViewer/Services/PageLoader.swift | removeCachedImages | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: PageLoader.releaseAllResources・PageLoader.setContrastCorrectionEnabled |
| qooViewer/Services/Persistence/RecordStoreFiles.swift | files | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: RecordStoreFiles.deleteStoreFiles・RecordStoreFiles.removeOrphanedAuxiliaryStoreFiles・StorageUsageScanner.databaseSize |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | add | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: StorageUsageScanner.scan・StorageUsageScanner.total |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | compile | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: MetadataRulesStore.replaceRules・MetadataRulesStore.setRulesDiff |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | lastParsed | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/QooMeta/MetadataRulesStore.swift | parsedDiff | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: MetadataRulesStore.changes・MetadataRulesStore.unparsableDiffIssue |
| qooViewer/Services/ResultWaiters.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Services/ResultWaiters.swift | continuations | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Services/ResultWaiters.swift | isEmpty | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserThumbnailProvider.dropIfUnwanted・FileBrowserThumbnailProvider.resolveAliasTarget |
| qooViewer/Services/ResultWaiters.swift | resumeAll | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: FileBrowserThumbnailProvider.finish・FileBrowserThumbnailProvider.startAliasResolutionsIfNeeded・RunningWorkRegistry.end・SmartLibraryCatalog.saveFinished |
| qooViewer/Services/ResultWaiters.swift | wait | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: FileBrowserThumbnailProvider.pixels・FileBrowserThumbnailProvider.resolveAliasTarget・RunningWorkRegistry.waitUntilIdle・SmartLibraryCatalog.waitForPendingSaves |
| qooViewer/Services/StackNest/StackNestRequestGate.swift | slots | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: StackNestRequestGate.acquire・StackNestRequestGate.inUseCount・StackNestRequestGate.promote・StackNestRequestGate.release ほか |
| qooViewer/Services/StoredBookLocator.swift | identifier | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: StoredBookLocator.fileNodeIdentifier・StoredBookLocator.identify |
| qooViewer/Services/StoredBookLocator.swift | identify | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: CollectionsBackup.exportCollections・LayoutsBackup.exportLayouts・LibraryImportExportService.buildExportFile |
| qooViewer/Services/WindowsMenuGrouper.swift | deferredCheck | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: WindowsMenuGrouper.scheduleDeferredCheck |
| qooViewer/Services/WindowsMenuGrouper.swift | regroupRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: WindowsMenuGrouper.scheduleRegroup |
| qooViewer/ViewModels/AppPreferences.swift | treatsAsSinglePage | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookLayoutEditorViewModel.wideImageAspectRatios・ViewerViewModel.isWideImage |
| qooViewer/ViewModels/BookContentsBrowserState.swift | arrive | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookContentsBrowserState.goBack・BookContentsBrowserState.goForward |
| qooViewer/ViewModels/BookContentsBrowserState.swift | history | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: BookContentsBrowserState.applyResolvedLevel・BookContentsBrowserState.canGoBack・BookContentsBrowserState.canGoForward・BookContentsBrowserState.finishNavigate ほか |
| qooViewer/ViewModels/BookExportViewModel.swift | at | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookExportViewModel.followRelocation・BookExportViewModel.runExport |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | startPageLoader | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: BookLayoutEditorViewModel.load |
| qooViewer/ViewModels/BookMetadataStore.swift | fillMissingLocators | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: HomeInspectorMetadataSection.fillLocatorIfNeeded・MetadataWorkspace.commit |
| qooViewer/ViewModels/BookMetadataStore.swift | hasUserMetadata | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: BookExportViewModel.applyEligibleBookIDs・BookExportViewModel.prepareOpenBook・BookExportViewModel.reload・LibraryCleanupViewModel.reload ほか |
| qooViewer/ViewModels/BookSavedDataEraser.swift | evaluateAtRecordedPaths | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: AppStores.probeExistence・LibraryCleanupViewModel.scheduleExistenceScan |
| qooViewer/ViewModels/BookmarkStore.swift | settings | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/ViewModels/CollectionStore.swift | insert | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionStore.plannedItems・CollectionStore.restore |
| qooViewer/ViewModels/CollectionStore.swift | pins | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionStore.clearPins・CollectionStore.deleteRecording |
| qooViewer/ViewModels/CoverOverrideController.swift | nameLoadSlots | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: CoverOverrideController.acquireNameLoadSlot・CoverOverrideController.coverPreviewImage・CoverOverrideController.loadBookForCoverName |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | history | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: DataUndoStack.move・DataUndoStack.publish・DataUndoStack.push・DataUndoStack.removeAll |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | metadataEditor | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: EditMenuCommands.body・EditMenuCommands.dataUndoTarget・MetadataEditorView.body・MetadataEditorView.close |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | release | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: DataUndoStack.body・DataUndoStack.windowKeyStateChanged・MetadataEditorView.close |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | tool | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: DataUndoStack.body・EditMenuCommands.body・EditMenuCommands.dataUndoTarget・EditMenuCommands.isDataUndoTargetOnFileBrowser ほか |
| qooViewer/ViewModels/FileBrowserOperations.swift | delivery | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileBrowserOperations.push |
| qooViewer/ViewModels/FileBrowserState.swift | gridSelection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: FileBrowserState.apply・FileBrowserState.moveSelection・FileBrowserState.requestFocus・FileBrowserState.requestRename ほか |
| qooViewer/ViewModels/FileBrowserState.swift | keptGridSelection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserState.gridSelection・FileBrowserState.setSelectionAnchor |
| qooViewer/ViewModels/FileBrowserState.swift | setSort | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserState.sortDirection・FileBrowserState.sortKey |
| qooViewer/ViewModels/FileCommands/FileCommand.swift | of | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 7: FileCommand.execute・FileCommand.undo・FileCommands.execute・FileCommands.extract ほか |
| qooViewer/ViewModels/FileCommands/FileCommandStack.swift | history | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 6: FileCommandStack.nextRedo・FileCommandStack.nextUndo・FileCommandStack.publish・FileCommandStack.redo ほか |
| qooViewer/ViewModels/FileCommands/FileCommands.swift | halves | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/ViewModels/HomeMenuDirectoryStore.swift | refreshRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: HomeMenuDirectoryStore.scheduleRefresh |
| qooViewer/ViewModels/LayoutChangeRedraw.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/ViewModels/LayoutChangeRedraw.swift | subscription | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/ViewModels/LayoutStore.swift | coverCropAnchor | 足した。同じ仕事を写していた所をまとめた形で、行から引く形(`for:in:`)の呼び出し元 4: CollectionDetailView・CollectionGridView・HomeInspectorPane・AddBooksPanel。鍵から引く形は CoverOverrideController も使う |
| qooViewer/ViewModels/LayoutStore.swift | pageStates | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: BookLayoutEditorViewModel.currentOverridesByKey・LayoutStore.excludedPageKeys・ViewerViewModel.prepareBook・ViewerViewModel.reloadLayoutData |
| qooViewer/ViewModels/RecentFilesStore.swift | newestFirst | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: RecentFilesStore.removeRecording・RecentFilesStore.stored・RecentFilesStore.trimToLimit |
| qooViewer/ViewModels/SidePanelLibraryTreeModel.swift | rebuildRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: SidePanelLibraryTreeModel.scheduleRebuild |
| qooViewer/ViewModels/SmartLibraryViewState.swift | recomputeRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: SmartLibraryViewState.setNeedsRecompute |
| qooViewer/ViewModels/ViewerViewModel.swift | pageImageWait | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/ViewModels/ViewerViewModel.swift | warmUpPrefetchPollLimit | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/ViewModels/WelcomeLibraryState.swift | requestEmptyCollection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionSidebar.newCollectionButton・HomeMenuCommands.libraryItems |
| qooViewer/Views/BookLoadingOverlay.swift | visibilityWait | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/BookmarkListView.swift | coordinateSpace | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/BookmarkListView.swift | liveWidth | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/BookmarkListView.swift | title | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: BookmarkListView.body・BookmarkListView.showMenu |
| qooViewer/Views/DelayedProgressIndicator.swift | wait | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/EventMonitor.swift | modifiersOfCurrentMouseEvent | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserDragAndDrop.current・MarqueeSelection.begin |
| qooViewer/Views/Export/BookExportRequest.swift | presentFromHome | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: CollectionDetailView.startExport・SmartLibraryPane.startExport |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | columnMenuNodes | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: FileBrowserListView.menuNeedsUpdate・MetadataBookTable.menuNeedsUpdate・SmartLibraryListView.menuNeedsUpdate |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | doubleClickedRow | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserListView.handleDoubleClick・SmartLibraryListView.doubleClicked |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | editedField | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 6: FileBrowserAppKitParts.editedField・FileBrowserAppKitParts.holdsFocus・FileBrowserAppKitParts.viewDidMoveToWindow・FileBrowserIconView.refreshSelectionEmphasis ほか |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | fileKind | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileBrowserAppKitParts.icon |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | isDark | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: AppearanceSettings.defaultSmartLibrarySeriesSheet・FileBrowserAppKitParts.fileBrowserOutlineColor・MetadataBookTable.lockedTextColor |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | isOpenSelectionKey | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserPaneKeys.handleKey・SmartLibraryListView.keyDown |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | isReturnKey | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserAppKitParts.isOpenSelectionKey・FileBrowserAppKitParts.keyDown |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | outlineRects | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: FileBrowserAppKitParts.draw・FileBrowserAppKitParts.drawInterior・FileBrowserAppKitParts.outlined・FileBrowserIconView.drawName |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | setSelectedRows | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: FileBrowserAppKitParts.doubleClickedRow・FileBrowserListView.applySelection・FileBrowserTreeView.applySelection・MetadataBookTable.select ほか |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | strokeFileBrowserOutline | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserAppKitParts.fillRoundedRow・FileBrowserIconView.draw |
| qooViewer/Views/FileBrowser/FileBrowserDragAndDrop.swift | acceptDrop | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: FileBrowserIconView.performDrop・FileBrowserListView.tableView・FileBrowserTreeView.outlineView |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | beginDragOfEntries | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserIconView.collectionView・FileBrowserListView.tableView |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | dropFolder | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: FileBrowserIconView.dragOperation・FileBrowserIconView.folderIndex・FileBrowserIconView.performDrop・FileBrowserListView.tableView |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | openSelection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserListView.handleDoubleClick・FileBrowserListView.makeNSView |
| qooViewer/Views/FileBrowser/FileBrowserPaneRequests.swift | writeSelection | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserIconView.writeSelection・FileBrowserListView.tableViewSelectionDidChange |
| qooViewer/Views/FileBrowser/FileBrowserTreeWatch.swift | updateRequest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FileBrowserTreeWatch.setNeedsUpdate |
| qooViewer/Views/FixedGridColumns.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Views/FixedGridColumns.swift | axis | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | body | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | contentWidth | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: HomeShelfGrid.body・SmartLibraryPane.grid・ThumbnailGridView.body |
| qooViewer/Views/FixedGridColumns.swift | count | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | font | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 6: CollectionDetailView.body・CollectionGridView.body・FileBrowserPane.content・FixedGridColumns.body ほか |
| qooViewer/Views/FixedGridColumns.swift | gridItems | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: HomeShelfGrid.body・SmartLibraryPane.grid・ThumbnailGridView.body |
| qooViewer/Views/FixedGridColumns.swift | itemWidth | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | length | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | opacity | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | rows | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: FileBrowserIconView.prepare・SmartLibraryPane.grid・SmartLibraryPane.pageStep・SmartLibraryPane.reveal |
| qooViewer/Views/FixedGridColumns.swift | spacing | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | systemImage | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | systemScrollerWidth | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: FixedGridColumns.init |
| qooViewer/Views/FixedGridColumns.swift | text | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/FixedGridColumns.swift | thickness | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | anyFrame | 消した(B26。セルの矩形を控えない) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | forgetFrames | 消した(B26) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | frames | 消した(B26) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | setFrame | 消した(B26) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | shown | 消した(B26。order に替えた) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | shownIDs | 消した(B26。order に替えた) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | update | B26。列の割り付けは FixedGridColumns を使う |
| qooViewer/Views/Welcome/MarqueeSelection.swift | tick | B26。遅れて届く矩形を待つ数え直しを外した |
| qooViewer/Views/Welcome/MarqueeSelection.swift | marqueeCell | B26。高さだけを知らせる |
| qooViewer/Views/Welcome/MarqueeSelection.swift | marqueeSelectable | B26。並びと列の割り付けを受け取る |
| qooViewer/Views/Welcome/MarqueeSelection.swift | bandGesture | B26。並びと列の割り付けを渡す |
| qooViewer/Views/Welcome/MarqueeSelection.swift | cellHeight | 足した。B26 の値(関数ではない) |
| qooViewer/Views/Welcome/MarqueeSelection.swift | order | 足した。B26 の値 |
| qooViewer/Views/Welcome/MarqueeSelection.swift | layout | 足した。B26 の値 |
| qooViewer/Views/Welcome/MarqueeSelection.swift | columns | 足した。B26 の値 |
| qooViewer/Views/Welcome/MarqueeSelection.swift | padding | 足した。B26 の値 |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | measuredRows | B26。帯が控える高さを使う |
| qooViewerTests/StackNestPageFailureTests.swift | lockChangeShowsTheKitMessageOnceAndStopsRetrying | テスト |
| qooViewerTests/LibrarySearchTests.swift | bandCoversOnlyItemsUnderIt | テスト |
| qooViewer/Views/LibraryExportWindow.swift | content | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/LibraryExportWindow.swift | width | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | bookID | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | description | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | fixedListColumn | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: ExportWindowContent.bookTable・LibraryCleanupWindow.bookTable・ListWindow.listControlColumn・ShelfCoverImportWindow.rowTable |
| qooViewer/Views/ListWindow.swift | isSelectable | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | listColumn | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: ExportWindowContent.bookTable・HistoryCleanupWindow.entryTable・LibraryCleanupWindow.bookTable・ShelfCoverExportWindow.rowTable ほか |
| qooViewer/Views/ListWindow.swift | listControlColumn | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: ExportWindowContent.bookTable・HistoryCleanupWindow.entryTable・LibraryCleanupWindow.bookTable・ShelfCoverExportWindow.rowTable |
| qooViewer/Views/ListWindow.swift | pendingDeletion | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | selected | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ListWindow.swift | systemImage | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataButtonWidthEstimator.swift | acceptsEscape | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataButtonWidthEstimator.swift | action | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataButtonWidthEstimator.swift | title | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataEditor/MetadataWorkspace.swift | history | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 9: MetadataWorkspace.canRedo・MetadataWorkspace.canUndo・MetadataWorkspace.carryRelocations・MetadataWorkspace.finishEdit ほか |
| qooViewer/Views/MetadataRules/RuleLabels.swift | option | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: RulesEditorView.body・RulesEditorView.picker |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | action | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | chip | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | confirm | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | count | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | duplicate | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/MetadataRules/RulesEditorView.swift | index | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PageHoverPreview.swift | artwork | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 8: BookCoverEditAreas.body・CollectionCoverThumbnail.body・CollectionTile.bakedCell・ExportWindowContent.body ほか |
| qooViewer/Views/PageMenuItems.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Views/PageMenuItems.swift | body | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PageMenuItems.swift | clear | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PageMenuItems.swift | hasOverride | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PageMenuItems.swift | rotate | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PageMenuItems.swift | set | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/PanelSurfaceBackground.swift | panelBand | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ViewerView.progressBarBand・ViewerView.toolbarBand |
| qooViewer/Views/PanelSurfaceBackground.swift | panelSurfaceLayers | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: PanelSurfaceBackground.panelSurfaceBackground |
| qooViewer/Views/Settings/SettingsControls.swift | buttons | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | isDimmed | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | name | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | note | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | path | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | systemImage | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Settings/SettingsControls.swift | titleWidth | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelContextHighlight.swift | lineWidth | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | canGoBack | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | canGoForward | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | canGoUp | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | goBack | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | goForward | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | goUp | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/SidePanelView.swift | move | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/TextWidth.swift | (ファイルの先頭) | 足した共通部品のファイル |
| qooViewer/Views/TextWidth.swift | body | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/TextWidth.swift | estimatedLineHeight | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: CollectionDetailView.captionHeight・CollectionGridView.nameLineHeight・SmartLibraryPane.gridRowPitch・ThumbnailGridView.gridRowHeight |
| qooViewer/Views/TextWidth.swift | mode | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/TextWidth.swift | percentText | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: AppearanceSettingsView.body・PanelSurfaceSettingsView.backgroundSection・SmartLibraryListView.text |
| qooViewer/Views/TextWidth.swift | text | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/TextWidth.swift | widest | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 3: BulkRenameBookmarksSheet.previewOriginalColumnWidth・MetadataButtonWidthEstimator.equalWidth・RulesEditorView.sidebarWidth |
| qooViewer/Views/TextWidth.swift | width | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: ClassicWelcomeView.ideal・ExportSharedViews.idealWidth・FileBrowserIconView.characterWidth・FormatBadgeView.estimatedWidth ほか |
| qooViewer/Views/ViewerHandoff.swift | timeout | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/ViewerView.swift | edgeRevealed | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: ViewerView.mainZStack |
| qooViewer/Views/ViewerView.swift | inScreenOrder | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: ViewerView.orderedCurrentImages・ViewerView.orderedHighResolutionSlots |
| qooViewer/Views/ViewerView.swift | progressBarBand | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: ViewerView.mainZStack |
| qooViewer/Views/ViewerView.swift | toolbarBand | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 1: ViewerView.mainZStack |
| qooViewer/Views/Welcome/CollectionDetailView.swift | layoutChange | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionGridView.swift | layoutChange | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionMenuParts.swift | delete | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionMenuParts.swift | name | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionMenuParts.swift | open | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionMenuParts.swift | rename | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionMenuParts.swift | state | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/CollectionTile.swift | count | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | create | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: AddBooksPanel.add・WelcomeView.finishCreation |
| qooViewer/Views/Welcome/HomeGridInteraction.swift | isTypeSelectText | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: FileBrowserIconView.typeSelectCharacters・HomeGridInteraction.keyCommand |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | size | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/HomeShelfGrid.swift | sizeRange | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/HomeWheelScroll.swift | constrained | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: HomeWheelScroll.applyPendingRestoreOrigin・HomeWheelScroll.scrollConstrained |
| qooViewer/Views/Welcome/HomeWheelScroll.swift | pendingCenterTick | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/HomeWheelScroll.swift | scrollConstrained | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 4: DebugControlPort.fileBrowserListGeometry・FileBrowserIconView.autoscrollDuringDrag・HomeWheelScroll.scrollToCenterVertically・SidePanelView.debugScroll |
| qooViewer/Views/Welcome/Inspector/HomeInspectorCoverDrop.swift | firstImage | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: HomeInspectorCoverDrop.body・HomeInspectorCoverDrop.performDrop |
| qooViewer/Views/Welcome/Inspector/HomeInspectorPane.swift | layoutChange | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | layoutChange | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | measuredColumns | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: SmartLibraryPane.handleKey・SmartLibraryPane.reveal |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | needsAttention | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/WelcomeGridPinch.swift | magnify | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: HomeMenuCommands.resize・WelcomeGridPinch.welcomeGridPinch |
| qooViewer/Views/Welcome/WelcomeGridPinch.swift | next | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/WelcomeSearchField.swift | iconSize | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/Welcome/WelcomeSearchField.swift | showsClearButton | 足した。上の部品の欄・値(呼び出しは型を通す) |
| qooViewer/Views/WindowMouseExitAccessor.swift | trackMouse | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 5: LoupeOverlayView.dismantleNSView・LoupeOverlayView.updateTrackingAreas・LoupeOverlayView.viewDidMoveToWindow・WindowMouseExitAccessor.updateTrackingAreas ほか |
| qooViewer/Views/WindowSheet.swift | handler | 足した。同じ仕事を写していた所をまとめた形で、呼び出し元 2: WindowSheet.begin・WindowSheet.run |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | copy | 使う: `FileAccess.info`。3 回目のレビューの 3(写し終えた後の確かめで中止したら、中止として返す) |
| qooViewer/Services/FileSystem/FileCopyEngine.swift | statusCallback | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/FileSystem/PendingItem.swift | complete | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/FileSystem/PendingItem.swift | createFolder | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/FileSystem/PendingItem.swift | didCreate | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/Archives/CentralDirectoryZipReader.swift | kind | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/Archives/ZipCompressor.swift | stampFields | 使う: `MoveVerification.stampFields`(自分で並べた項目を消した) |
| qooViewer/Services/FileSystem/Listing.swift | requireFolder | 使う: `FileAccess.kind(of:)` |
| qooViewer/Services/FileSystem/MoveVerification.swift | init | 使う: `FileAccess.info`(`lstat` から作る口を消す) |
| qooViewer/Services/FileSystem/MoveVerification.swift | stamp | 使う: `FileAccess.info`(`lstat` から作る口を消す) |
| qooViewer/Services/FileSystem/MoveVerification.swift | stampFields | 姿を比べるのに要る項目。`FileCopyEngine` と `ZipCompressor` が使う。同じ並びは他に無し |
| qooViewer/Services/FileSystem/Volumes.swift | prepareAtLaunch | 使う: `FileAccess.list`・`forEachItem`(窓口を渡す) |
| qooViewer/Services/Persistence/StorageUsageScanner.swift | resourceKeys | 消す(`DiskFootprint.bytes(_ info:)` を使う) |
| qooViewer/ViewModels/LayoutStore.swift | clearShelfCover | 触れない(`--consumed` が、すぐ上の関数の変更をこの名前で数える) |
| qooViewer/ViewModels/LayoutStore.swift | replaceShelfCover | 3 回目のレビューの 1(書けない本なら元の画像に触れない) |
| qooViewer/ViewModels/LayoutStore.swift | setShelfCoverPageKey | 3 回目のレビューの 1(判定を `replaceShelfCover` へ移す) |
| qooViewer/Views/BookmarkListView.swift | moveButton | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorTagsSection.swift | removeTitle | 消す(`IconOnlyButton` を使う) |
| qooViewer/Views/WindowSheet.swift | (ファイルの先頭) | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/WindowSheet.swift | chain | 触れない(`--consumed` が、近くの変更をこの名前で数える) |
| qooViewer/Views/WindowSheet.swift | init | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/WindowSheet.swift | stop | 使う: `NotificationCenter.onMain`(購読の解除は持ち主の解放に任せる) |
| qooViewerTests/FileOperations/FileOperationServiceTests.swift | (ファイルの先頭) | テスト |
| qooViewerTests/Support/RecordsKeptForTesting.swift | (ファイルの先頭) | テスト |
| qooViewer/Views/PanelIconButtonLabel.swift | body | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorToggleButton.swift | body | 使う: `PanelViewModeButton` の `name` |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | (ファイルの先頭) | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | applyWindowDimming | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/FileBrowser/FileBrowserAppKitParts.swift | observers | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/FileBrowser/FileBrowserPane.swift | name | `PanelViewModeButton` の読み上げの名前(`PanelModeIconButton` へ渡す) |
| qooViewer/Views/Settings/SettingsControls.swift | icon | `IconOnlyButton` の絵に掛けるもの(輪郭・枠)。使う側の差を部品の中で受ける |
| qooViewer/Views/SidePanelView.swift | idle | `PanelViewModeButton` の中身を `PanelModeIconButton` にまとめる |
| qooViewer/Views/SidePanelView.swift | name | 読み上げの名前(`IconOnlyButton` へ渡す) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | backButton | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | addButton | 消す(`iconButton` を直に呼ぶ) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | header | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | iconButton | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | lineField | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | moveButtons | 使う: `IconOnlyButton` |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | header | 使う: `PanelIconButton` |
| qooViewer/Views/WindowActivationClick.swift | noteBecameMain | 消す(`onMain` を使う) |
| qooViewer/Views/WindowActivationClick.swift | noteResignedMain | 消す(`onMain` を使う) |
| qooViewer/Views/WindowActivationClick.swift | observers | 使う: `NotificationCenter.onMain` |
| qooViewer/Views/WindowActivationClick.swift | viewWillMove | 使う: `NotificationCenter.onMain` |
| qooViewer/App/AppStores.swift | fixedExportFolders | 足した。固定の保存先の並び。使う所 3: folderSettingPaths・prepareItemRecords・relocateSettings(B28) |
| qooViewer/Services/EpubExporter.swift | export | 表紙の名前の重なりを共通の比べ方で(B31) |
| qooViewer/Services/PageFileName.swift | unique | 同上(B31) |
| qooViewer/Services/FileOperations/FileSystemChange.swift | includingTrash | 足した。`BookRecordRelocator.apply` の中の組み立てを移した。使う所 2: apply・relocateSettings(B29) |
| qooViewer/Services/Identity/ItemRecords.swift | rekey | 1 回の知らせで動かした記録を答え、渡された記録は動かさない(B29) |
| qooViewer/Services/Identity/ItemRecords.swift | backfill | 触れない(差分の見出しだけ) |
| qooViewer/Services/LastUsedFolderMemory.swift | fixedExportFolder | 保存先を渡せるようにした(試験のため) |
| qooViewer/Services/LastUsedFolderMemory.swift | panelFolders | 足した。使う所 2: prepareItemRecords・relocateSettings(B28) |
| qooViewer/Services/LastUsedFolderMemory.swift | relocate | 足した。鍵が非公開なので型の中に置く。使う所 1: relocateSettings(B28) |
| qooViewer/Models/BookFileName.swift | bookExtension | 画像 1 枚の本の拡張子も答える(B33) |
| qooViewer/ViewModels/AutoRenameStore.swift | relocate | `AutoRenameActivityLog` に足した。`entries` が外から書けないので型の中に置く。使う所 1: relocateSettings(B30) |
| qooViewer/ViewModels/BookRecordRelocator.swift | apply | 動かした記録を受け取る(B29) |
| qooViewer/ViewModels/BookRecordRelocator.swift | relocate | 同上(B29) |
| qooViewer/ViewModels/LastActiveBookStore.swift | relocate | パスだけを書き換え、組を答える(B29) |
| qooViewer/ViewModels/ShelfCoverExportViewModel.swift | setPresented | 結果は閉じたときに捨てる(B27) |
| qooViewer/ViewModels/ShelfCoverImportViewModel.swift | setPresented | 途中で閉じた回の結果を残す(B27) |
| qooViewer/Views/LibraryImportWindow.swift | handlePresence | 同上(B27) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | row | 本ごとの切り出し位置と、差し替えの回数を渡す(B33) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | layoutStore | 足した(B33) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | layoutChange | 足した(B33) |
| qooViewerTests/FolderMemoryTests.swift | theLastBookFollowsInAppMoves・theLastBookFollowsMovesWithoutARekey | 記録を呼ぶ側が動かす形に(B29) |
| qooViewerTests/ShelfCoverArchiveTests.swift | namesTheVolumeTreatsAsEqualGetNumbers | 足した(B31) |
| qooViewer/Views/FileBrowser/FileBrowserIconView.swift | magnify | 共通の `magnify` を呼ぶ(動きは同じ) |
| qooViewer/Services/Persistence/SavedSettings.swift | relocatePath | 足した。パスを持つ設定の書き換え。使う所 2: LastUsedFolderMemory.relocate・AppStores.relocateSettings(B28) |
| qooViewer/ViewModels/BookOpening.swift | open | 開いて見つけた移動を、フォルダの設定へも伝える(B28) |
| qooViewer/ViewModels/FileBrowserState.swift | lastFolderPathKey | 鍵の置き場所を `Keys` から出した(B28) |
| qooViewer/ViewModels/FileBrowserState.swift | startupLocation | 同上(B28) |
| qooViewer/ViewModels/FileBrowserState.swift | rememberLastFolder | 同上(B28) |
| qooViewer/ViewModels/FileBrowserState.swift | listScrollSnapshot | 触れない(差分の見出しだけ) |
| qooViewer/Services/LastUsedFolderMemory.swift | lastFolderPath | 同上 |
| qooViewer/Services/Persistence/SavedSettings.swift | set | 同上 |
| qooViewer/Services/Identity/FoundMoves.swift | FoundMoves | コメントだけ |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| B1・B2・relocateSettings・動いたフォルダの付け替え先 | foundMovesReachSettingsAndBooks(よく使う項目・除外した項目・フォルダのアクセス権の一覧も新しい場所。自動リネームの対象も新しい場所。よく使う項目だけを動かしたときも控えから見つかる。移った先が別の書き方で登録済みなら 1 行) | CI |
| B3・deleteAllData・保存データの削除と開いている本 | deletingKeepsBooksOpenInAViewer(2 冊のうち開いている 1 冊のデータだけが残る。確認の文に冊数が入る) | CI |
| B4・B5・閉じたときに捨てる | (自動のテストは無い。理由は表 7) | 実機。ウインドウを閉じて開き直した見た目は、動かさないと確かめられない。始める前に声をかける |
| B6・message・スマートライブラリの対象に足す | addToSmartLibraryAddsOnlyNonBookFolders(本のフォルダだけ・混ぜたとき・シークレットフォルダと混ぜたとき。どれも知らせに理由が出て、ダイアログは出ない) | CI |
| B6・スマートライブラリの対象に足す | smartTargetRefusalSeparatesBooksFromSecretFolders(本とシークレットフォルダの理由が 1 行ずつ) | CI |
| B1 | aFavoriteFollowsAnOutsideRename(よく使う項目だけに登録したフォルダ)、aFavoriteThroughALinkStaysUntilItMoves(記号リンクを通る場所は、動くまで書き換えない)、aFavoriteFollowsACaseOnlyRename(大文字小文字だけの変更) | CI |
| B2 | ruleTargetsFollowOutsideMoves(オン・オフ・見つからない × 大文字小文字だけ・名前の変更。対象は新しい場所、確認の印は外れ、見つからないは前の状態に戻る)、renumberedRuleTargetsAllFollow(番号の振り直し)、aTargetMovedWhileBeingCheckedIsNotConfirmed(調べている間に動いた対象は確認済みにしない)、aRuleTurnedOffWhileBeingCheckedIsNotConfirmed・turningARuleOffStopsTheRunningPass(途中で OFF にした規則)、aTargetMovedWhileBeingProbedStaysOn(有無を調べている間に動いた対象を「見つからない」にしない)、booksOfTheFormerAutoFolderAreNotAdded(同じ誤りの自動登録フォルダ) | CI |
| B1 | aRelocatedFavoriteStaysWhenTheOldNameIsReused(アプリの中で名前を変えた直後に元の名前のフォルダができても戻らない)、aFavoriteStaysWhenItsBookmarkCannotBeRemade(作り直せない間も戻らず、次の移動には付いていく)、aNewFolderAtTheOldPlaceIsNotMistakenForTheMovedOne(元の場所に作り直したフォルダを登録しても、前の移動先と混ざらない) | CI |
| B8 | undoingKeepsAnAutoFolderReplacedIntoTheTrash(「置き換える」でゴミ箱へ行ったフォルダには付いていかない) | CI |
| B6 | addingSmartFoldersSaysWhyEachWasRefused(本・応答しない・消えた・すでに対象の理由が並ぶ。すでに対象のフォルダを選び直すと、読む許可が付く) | CI |
| B7・SavedFolder・フォルダの一覧 | importingTheSameFolderInAnotherSpellingAddsNothing(手元が `/var/…`、読み込む側が `/private/var/…`。スマートライブラリは main で 2 行になる。よく使う項目は id も残る。シークレットフォルダの今ある試験も通る) | CI |
| B7・target | aTargetInAnotherSpellingIsTheSameTarget(手元に以前の書き方の行がある規則で、足せない・外せる・チェックが付く) | CI |
| B8・follow・following・取り消しの控え | undoingFollowsARelocationForEveryKind(履歴は undoingAHistoryRemovalFollowsARelocation。コレクション・グループ・コレクションから外した本を、待つ間に動かして戻す: 新しいパス・新しい題・自動登録フォルダも新しいパス。戻した本のブックマークの記録が引ける) | CI |
| B8 | undoingABookmarkDeletionFollowsARelocation(今ある試験が通る) | CI |
| B9 | exportedReadingStatesFillInTheIdentifier(識別子の無い記録を持つ本を書き出すと、記録に識別子が入る) | CI |
| B11 | booksMovedWhileBeingProbedAreNotRegisteredAtTheOldPath(メタデータの自動の登録。調べている間)、booksMovedWhileBeingWrittenAreNotRegisteredAtTheOldPath(同。書いている間)、booksMovedWhileReadingGetNoCover(表紙の読み込み)、coversFollowABookMovedWhileSaving(カバーの指定 3 つ)、aBookMovedWhileMeasuringGetsNoLayoutAtTheOldPath(レイアウトの範囲の適用)、collectionAddsFollowAMove(コレクションへの追加)、bookmarksForUnopenedBooksFollowAMove(ブックマークの追加)、importsFollowAMove(保存データの読み込み 4 種)。コレクション・ブックマークの追加と保存データの読み込みのほかは、直す前のコードで落ちた | CI |
| B12 | libraryNamesAreUniqueAcrossTheWholeApp(名前の前後の空白と改行) | CI |
| B13 | trimmingDropsTheOldestFilesFirst(どのキャッシュも使う刈り込み) | CI |
| 3 回目のレビューの 1 | aCoverThatIsNotWrittenLeavesTheCurrentImage(取り込みの間に本がシークレットフォルダへ移ったら、今の表紙の画像が残り、作った複製は消える) | CI |
| B14・B15・B16・B17 | (自動のテストは無い。理由は表 7) | 実機。見た目と操作は動かさないと確かめられない。始める前に声をかける |
| B18 | bookFileNameRules(「vol.3」を落とさない)、revealPlanForBooks(画像 1 枚の本はファイル)、secretFolderBooksGetNoCover(シークレットフォルダへ移った本) | CI |
| B19 | aFolderIsComparedByPageCountOnly(フォルダの本は更新日時を比べない)。起動し直して開くことは実機 | CI と実機 |
| B20・B24 | (自動のテストは無い。理由は表 7) | 実機。見た目と操作は動かさないと確かめられない。始める前に声をかける |
| B21 | entriesOverTheTotalLimitAreCountedAsIgnored(合計の上限)、aZipThatDisappearedIsReported(読み直せない理由) | CI |
| B22 | pinchAccumulatesWithinTheRange(大きさの積み上げと端)。ホイールと補間は実機 | CI と実機 |
| B23 | namesMatchTheWayTheVolumeCompares(「ß」と「SS」、濁点の組み方) | CI |
| B25 | paddedVolumesSortAsNumbers(スマートライブラリ)、volumesWithoutASortNumberSortAsNumbers(巻の数の読み) | CI |
| B26 | bandCoversOnlyItemsUnderIt(帯)。矢印キーの位置は実機 | CI と実機 |
| B27 | theResultOfAnExportFinishedWhileClosedIsShown(書き出し)、theResultOfAnImportFinishedWhileClosedIsShown(読み込み。どちらも直す前のコードで落ちる)。保存データの読み込みは実機(状態が View の `@State` にある) | CI と実機 |
| B28 | theLastShownFolderAndTheSettingsPageFollowMoves(最後に表示したフォルダと環境設定の描き直し)、settingsFollowAMoveFoundByOpeningTheBook(本として開いて見つけた移動)、theFixedExportFolderFollowsMoves(よく使う項目でもあるフォルダを中で移す・外で移す。3 つとも直す前のコードで落ちる) | CI |
| B29 | anOpenBookKeepsItsRecordInPlace(開いている本の控えは本の保存データと一緒に残る)、renumberingMovesEachRecordOnce(中・外の 2 通り。前回の本も。直す前のコードで落ちる)、theLastBookFollowsInAppMoves・theLastBookFollowsMovesWithoutARekey・targetsFollowInAppRenames・folderSettingBookmarksFollowMoves(記録は呼ぶ側が動かす形に直した) | CI |
| B30 | theRenameLogFollowsMovedFolders(直す前のコードで落ちる) | CI |
| B31 | namesTheVolumeTreatsAsEqualGetNumbers(直す前のコードで落ちる) | CI |
| B32 | (自動のテストは無い。状態が View の `@State` にある。B4 と同じ理由) | 実機 |
| B33 | bookNamesKeepDotsInFolderNames(題の拡張子。直す前のコードで落ちる)。パネルの表紙は実機 | CI と実機 |
| B26 | (自動のテストは無い。`--count` で数える) | 手元 |
| B12・B26 | byteCountOfFolders(と transientOpenIsNotCached・relocatorMatchesRelocatedPath。消した関数の代わりに新しい部品を呼ぶ形にした)。ホームの一覧の幅は列が 1 つだけになったので、2 列のときの noColumnsYieldNoWidths・oneWidthPerColumn・theColumnWithLongerNamesGetsMoreRoom・aPinnedColumnGivesItsSlackToTheOther を消し、shortNamesStillGetTheMinimumWidth・veryLongNamesAreCappedAtTheMaximum・anOverflowingLayoutIsScaledDownToFit・theMinimumWinsOverAVeryNarrowWindow を 1 列の形にした | CI |
| B10・place・コレクションに足す | droppingIntoAVanishedCollectionCreatesNothing(右クリックの入口も「もう無い」と言う)。syncedCollectionsRefuseManualAdds(今ある試験) | CI |
| R9 | 台帳と `--count`、`__text`。書き出し・フォルダの追従・まとめて消す(1 万冊)を main と交互に測る | 手元(画面は使わない) |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | 監査 32(「本を追加」パネルでシークレットフォルダの本の知らせが消える)は、直すものが無い | 2026-12-27 の `91403e73`(PR #22)で、知らせを理由ごとに集めて最後に出す形になっている |
| 範囲外 | 監査 9 の「母体の記録の片付け」は、外の移動には足さない | `AppStores.removeDisplacedBooksFromCorpus` が外すのは、移った先の無い本だけ。外で見つけた移動は、どれも移った先を持つので、呼んでも何も外れない |
| 根拠を求められた判断 | 自動リネームの対象フォルダは、外の移動にも付いていかせ、確認の印を外す | docs/15-file-browser.md「見つからない対象」。よく使う項目だけが付いていくと、対象は「よく使う項目の外」になって止まり、提案も出ない。名前を自動で書き換える機能なので、変わる項目があれば確認してから動く |
| 根拠を求められた判断 | B4・B5 に自動のテストを足さない | 状態は View の `@State` にあり、テストの窓では閉じる・開き直すを起こせない。`auxiliaryWindowPresence` 自体は 8 つの窓が使っている |
| 根拠を求められた判断 | B14〜B17・B20・B24 と、B22 のホイール・補間に自動のテストを足さない | どれも SwiftUI・AppKit の部品を同じ部品に替えたもので、違いは描いた結果と実際のイベントにだけ出る |
| 先送り | 別のボリュームへ移したよく使う項目は、外の移動では追えない | ブックマークは同じボリュームの中だけを追う(docs/13-history-and-known-limitations.md:182 と同じ制限) |
