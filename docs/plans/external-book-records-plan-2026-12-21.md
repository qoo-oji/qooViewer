# ファイルでない本(StackNest の本)の記録を正規の窓口で扱う

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | StackNest から渡された本のうち、manifest に本の同一性(`bookIdentity`、StackNest 0.18 以降)が付くものは記録を残す本にする。残すのはブックマーク・ページごとのレイアウト・回転・本のレイアウト設定・読書状態。記録は保存データの JSON にもほかの本と同じく入る。開く位置は今までどおり StackNest が渡したページ |
| 2 | 同一性の付かない本(StackNest 0.17 以前)は今までどおり何も残さない |
| 3 | 記録の鍵は同一性だけで作る(`stacknest:<同一性>`)。題名は鍵に入れない(同一性は改題・移動・中継で変わらないので、付け替えの仕組みは要らない) |
| 4 | 一覧に出す本の名前は、鍵が名前を持たない項目(パスでない鍵)では、同定の記録(ItemRecords。項目ごとに 1 つ)が持つ名前を使う。名前は記録を書くとき(本を開いている間)に本の題名(題名が空なら参照ファイルの名前 ―― 今の BookLoader の決まり)から書く。名前を出す所(編集ウインドウの一覧・サイドパネルのブックマーク・一括の名前変更・開けない知らせ)は、窓口の 1 つの口で鍵の名前をまとめて引く(ファイルを指す鍵は今の `BookFileName.displayName`) |
| 5 | 記録から在るかを答える窓口(ItemStatus.judge)は、パスでない鍵ではファイルに触れず「この本は渡したアプリから開く」と答え、開けない理由(BookOpenFailure)もその文で言う。編集ウインドウの右のページ一覧は、この答えのときだけその文を出す(ほかの理由は今の文)。URL を返す口は足さない(要求 Q47) |
| 6 | 機能の側に今ある StackNest の名指しを、本の性質へ置き換える。性質は分岐の元の理由ごとに分け、理由の違う分岐を 1 つの性質にまとめない: 置き場所を持つか(既存。メニュー)・開き直せるか・ページを 1 つずつ通信で取り寄せるか・ページの絵をディスクに残さないか・ページの名前が形式を表すか・記録の鍵を持つか・渡したアプリの名前・開く位置。メタデータの登録は、ファイルの本だけを扱う所と同じく窓口の判定(`PlaceKey.pointsToFile`)で絞る。受け渡しのファイルかの判定は名前を変えて残す。StackNest を名指しで残すのは要求 Q46 の許す所だけ |
| 7 | StackNest がページの名前(部品 0.3.0 の `StackNestBookManifest.pageNames`。`Configuration.requestsPageNames` で頼む。書庫の中のパス・フォルダの中のファイル名)を返す本では、その名前をページの名前(書庫の本のエントリのパスと同じ役。ページの鍵・表示)にする。並びは StackNest の番号順のまま(並べ替えない)。ページの取り寄せ・読書位置の書き戻し・ページの失敗の知らせは、名前から StackNest の番号を引く。名前の無い本(PDF・画像の EPUB・古い StackNest。部品は崩れた一覧も丸ごと nil にする)は今の番号の名前(`StackNestPageNaming`) |
| 8 | どの版も書いていない「参照ファイルのパスの行」への守りを外す。ファイルの本だけを扱う所は、窓口の判定(`PlaceKey.pointsToFile`)1 つで絞る |
| 9 | 保存データの JSON は、本を読み込めない行を、読書状態の今の形(記録の鍵のまま運ぶ)へ揃える。StackNest の本の行もこの流れで運び、名前も記録の手がかりと一緒に運ぶ |
| 10 | 開くたびに全ページを取り寄せる本全体の下調べは今どおり動かさない。自動レイアウトはほかの本と同じ流れ(記録してよいか ―― Recording)で動き、止める分岐を足さない。メタデータには登録しない(登録したメタデータを使う機能が無く、編集ウインドウ・起動時の掃除・生成がファイルの本を前提にしている。依頼者の決定 2026-12-21) |
| 11 | 段は 1 つ。新しい型は作らない。コードの増加は表 2 の 13 で合意を得る(要求 P27) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | StackNest の本には何も残らない。ビューアのブックマーク・レイアウトの項目は淡色 | 同一性の付く本は、ブックマーク・ページごとのレイアウト・回転・本のレイアウト設定・読書状態が残り、次に StackNest から開いたときに付いてくる。改題・移動・ローカルか中継かに関わらず同じ記録。項目は使える | 画面・保存データ | ビューアのメニュー・右クリック・サイドパネル | MANUAL.md 197、docs/10-sandbox-and-security.md 473〜485・514〜519、docs/06-persistence.md 754、.claude/rules/stacknest-books.md 21〜24 |
| 2 | 表示している間はシークレットウインドウの見た目で、開いたときに「StackNest の本は、履歴と保存データを残しません。」と出る | 同一性の付く本は普通のウインドウの見た目で、知らせは出ない。タイトルの「(StackNest)」は残る | 画面 | 本のウインドウ | MANUAL.md 198、docs/06-persistence.md 754、.claude/rules/stacknest-books.md 23 |
| 3 | 毎回 StackNest の読み方向で開き、切り替えはその本を閉じるまで | 初めて開いたときに StackNest の読み方向を取り込み、以後は qooViewer で切り替えた向き・見開きを覚える(EPUB・PDF と同じ) | 画面・保存データ | 2 回目以降に開いたとき | MANUAL.md 195、docs/10-sandbox-and-security.md 473 |
| 4 | ページの名前は StackNest のページ番号から作った名前(`000041.jpg`)で、ページの鍵・本の中身ブラウザ・「情報を見る」のページ名もそれ | StackNest がページの名前を返す本(書庫・フォルダの本)は、本の中の名前がページの鍵・本の中身ブラウザ(平坦な 1 階層のまま)・「情報を見る」のページ名になる。StackNest でページを足し引きしても、ブックマーク・ページごとのレイアウトは同じページを指す。ページの並びは今どおり StackNest の順 | 画面・保存データ | ビューア・本の中身ブラウザ | docs/10-sandbox-and-security.md 459〜470 |
| 5 | ― | 「中身が差し替わった可能性」の確かめは StackNest の本には出ない(同一性が同じ本だと保証する。差し替えの確かめは、同じパスに別のファイルが置かれうるファイルの本のもの) | 無し | 無し | docs/06-persistence.md「差し替え検知」 |
| 6 | ― | 「ブックマーク・レイアウトの編集」の一覧とサイドパネルのブックマークに、記録のある StackNest の本が名前(最後に StackNest から開いたときの題名)で並ぶ。形式のバッジは出さない。開く操作・右のページ一覧は「“題名”は渡したアプリから開いてください。」(その本をどこかの窓で開いていれば、ファイルの本と同じくその窓を前へ出す)。行の削除はできる | 画面 | ブックマーク・レイアウトの編集ウインドウ・サイドパネルのブックマーク | docs/10-sandbox-and-security.md 482 |
| 7 | 編集ウインドウの右のページ一覧は、本を読めなかった理由に関わらず「この本のファイルまたはフォルダが見つかりません。移動または削除された可能性があります。」 | ファイルの本は変わらない。渡したアプリから開く本だけ、開くときと同じ「“題名”は渡したアプリから開いてください。」 | 画面 | ブックマーク・レイアウトの編集ウインドウ | docs/07(編集ウインドウ) |
| 8 | 保存データの JSON: ブックマークは、書き出し・読み込みの時点で本を読み込めない(見つからない・ボリュームが繋がっていない)と外す。レイアウトは書き出しは運び(見つからない本は「見つからなかったファイル」に並べる)、読み込みは外す。読書状態はどちらも記録の鍵のまま運ぶ | ブックマーク・レイアウトも読書状態と同じく、本を読み込めなくても記録の鍵のまま運ぶ(ファイルの本でも、外したディスクの中の本が控えに入る)。StackNest の本の記録も控えに入り、ブックマーク・レイアウトの本の項目は、鍵がファイルを指さない本だけ名前も運び、読み込めば戻る(ファイルの本の名前は今どおり鍵のパスから作るので書かない・読まない。読書状態は同定の記録に札を持たないので名前を運ばない)。本を読み込めたときは今どおり(今の場所・今のページ順へ合わせる)。書き出しの「見つからなかったファイル」に並ぶのは、鍵がファイルを指す本で見つからなかったものと、鍵の無い古いブックマーク(1.36 以前)を落とした本。読み込みの「見つからなかったので飛ばした」の行は出なくなる。JSON のブックマーク・レイアウトの本の項目に名前の欄が増える(ファイルの本の項目には出ない。古い版は知らない欄を読み飛ばし、欄の無い古い JSON は今どおり読める) | 保存データ(JSON)・画面 | 保存データの書き出し・読み込みのウインドウ | docs/08-export-and-import.md、.claude/rules/stacknest-books.md 29 |
| 9 | ― | 保存データの掃除(見つからない本)・外での移動の追従・本でないフォルダの掃除・メタデータの登録と生成・表紙の取り込みの照合・シークレットフォルダの設定の数え・本の書き出しの一覧は、ファイルを指さない鍵の本を扱わない。StackNest の本の行を消すのは編集ウインドウから | 保存データ・画面 | 掃除のウインドウ・起動時の掃除・メタデータの編集・表紙の取り込み・本の書き出し | docs/06-persistence.md 754 |
| 10 | 履歴・起動時に開く前回の本・直前の本へ戻る・コレクションへの登録・メタデータの登録・本の書き出し・自動レイアウトは、StackNest の本では使えない | 同一性の付く本は、自動レイアウト(環境設定の「レイアウトの無い本を開いたとき」・「現在の表示を基準に自動でレイアウト」)が使える(最初に全ページを 1 回取り寄せ、結果は保存される)。履歴・前回の本・直前の本・コレクション・メタデータの登録・本の書き出しは変わらない | 画面・保存データ | ビューアのレイアウト | MANUAL.md 197〜199、docs/10-sandbox-and-security.md 459 |
| 11 | 同一性の付かない本(StackNest 0.17 以前) | 変わらない(何も残さない・シークレットの見た目・知らせの文も同じ) | 無し | 無し | MANUAL.md 197 |
| 12 | 参照ファイルのパスの行(どの版も書いていない)を、外での移動の追従・メタデータ生成・書き出しウインドウ(一覧 2 か所と書き出し)・保存データの書き出しの本の読み込み・本でないフォルダの掃除・保存データの読み込みがそれぞれ除いていた | その守りを外す。見える振る舞いは変わらない(書き出しウインドウの「StackNest の本は書き出せません。」・読み込みの「StackNest の本 N 冊は…」の文は出る道が無くなるので外す) | 無し | 無し | .claude/rules/stacknest-books.md 29 |
| 13 | コードの量 | 計画の時点の見込み: アプリのコードは 30〜80 行増える(名前の列と引く口・窓口の答え・ページの名前の対応・性質を理由ごとに分けた分が、名指しと守りを外す分を上回る)。型は増やさない(列挙の場合が 2 つ・記録の列が 1 つ・JSON の欄が 2 つ・接続の決まりの場合が 1 つ・`LastOpenedBook` の欄が 1 つ増える)。関数(計算する性質を含む)は差し引き 6 増える(足す 9: `pointsToFile`・名前を引く口・名前 → 番号・性質 6 つ。外す 3: `isStackNestReference`・`stackNestStartPageID`・`removingStackNestBooks`)。実装の後に --count で数え直して報告する | 無し | 無し | 無し |
| 14 | StackNest の書き戻しのテスト(閉じたら待たずに送る・終了で送り切る・送るものが無ければ待たない・飛んでいる送信の終わりを待つ)は、経過時間の上限(2 秒・1 秒・250 ミリ秒〜3 秒)で見分けていた。並行の全体テストで落ちた回に上限を 3 秒へ緩めていた(a81cc481) | まとめ待ちを試験の間に来ない時間にし(`ViewerHarness.neverBatches` → `ViewerViewModel(stackNestProgressTiming:)`)、届いたか・送り切りが受け取った役の数で見分ける(要求 Q48。応答を流すのは時間ではなく送り切りの直前の合図)。応答を止めて塞がりを見るテストの期限は見張りの `TestPatience.condition`。部品の切断の見張り `waitLimit` は止めうる最長(門の 60 秒 + `TestPatience.condition`) | 無し(テストだけ。アプリは部品の既定の時間のまま) | 無し | docs/02「テストの待ち方」 |
| 15 | StackNestViewerKit 0.2 系 | 0.3.0(版の確かめの期待値) | 無し | 無し | .claude/rules/stacknest-books.md 2 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| pointsToFile | `PlaceKey.pointsToFile(_ key: String) -> Bool`(記録の鍵がファイル・フォルダの絶対パスか。ファイルに触れない) | `PageKeyRelocation.relocated`・`repairs`(Services/BookRelocation.swift 103・117。記録の鍵を見る所だけ。122 はページの鍵を見るので移さない)の `hasPrefix("/")` と、`PlaceKey.spelling(of:)`(PlaceKey.swift 97)の同じ判定を移す |
| judge | `ItemStatus.judge(_:volumes:purpose:files:access:)`(形は今のまま。記録したパスがファイルを指さない鍵なら、ファイルに触れず新しい答え `.opensFromItsApp` を返す) | 既存(ItemStatus.swift 137)。答えの写し方は `BookOpenFailure` に場合を 1 つ足す(開けない理由の 1 か所) |
| names | `ItemRecords.names(for keys: [String]) -> [String: String]`(一覧に出す本の名前。ファイルを指す鍵は今の `BookFileName.displayName(forBookID:)`、指さない鍵は記録の名前。同期の読み ―― 呼ぶ所が今ある同期の流れ(ビューの本体・グループの組み立て)なので、`anchorsNow` と同じ形。引くのはファイルを指さない鍵だけで、ほとんどの回は 0 件) | 無し(Services/Identity/・Models/BookFileName.swift を調べた。名前は今は鍵の文字列からだけ作る) |
| register | `ItemRecords.register(_:anchors:owner:recording:replacesIdentifier:)`(形は今のまま。手がかり `BookRowAnchors` に名前が入っていれば記録の名前を書く) | 既存(ItemRecords.swift 64)。手がかりは行を作る所がすでに本から渡している(`MangaBook.recordAnchors`) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A 本の記録の鍵 | 参照ファイルのパス(開くたびに書き直され、題名とローカルか中継かで変わる) | 同一性をそのまま鍵にする・`stacknest:` を頭に付けた同一性 | 3・3 | `stacknest:` を頭に付けた同一性 | 1、2、3 |
| B 一覧に出す本の名前 | 鍵の文字列の最後の部分(`BookFileName.displayName`。名前を出す所が 4 つ) | 呼ぶ所ごとにファイルを指すかを見て記録の名前を引く・窓口の 1 つの口が鍵の名前をまとめて返す | 1・1 | 窓口の 1 つの口が鍵の名前をまとめて返す | 6 |
| C 記録の鍵がファイルを指すかの判定 | `hasPrefix("/")` が PageKeyRelocation(記録の鍵を見る 2 か所)と PlaceKey にそれぞれある | 新しく使う所も `hasPrefix("/")` を書く・窓口の判定 1 つを皆が使う | 0・0 | 窓口の判定 1 つを皆が使う | 無し |
| D 記録から在るかの答え | パスを stat して答える(パスでない鍵は作業フォルダの下の偽のパスを見る。保存データの JSON の本探し `BookLocating.firstLocated` も記録の鍵をパスとして見る) | 呼ぶ所(StoredBookLocator と BookLocating)で鍵を見分ける・`ItemStatus.judge` の頭で鍵を見分ける | 1・1 | `ItemStatus.judge` の頭で鍵を見分ける | 6 |
| E 開けない理由の文 | 開くときは理由ごとの文、編集ウインドウの右のページ一覧だけは理由に関わらず「見つかりません」 | 右のページ一覧に自分の文を書く・`BookOpenFailure` の文を開く所と右のページ一覧が使う | 1・1 | `BookOpenFailure` の文を開く所と右のページ一覧が使う | 7 |
| F 機能の側の StackNest の名指し | 本が StackNest の本かを各所が見る(約 40 か所。理由は 7 種類) | 読み込みで決めて MangaBook に保存する値・MangaBook の計算する性質(元は 1 か所) | 0・0 | MangaBook の計算する性質(元は 1 か所) | 無し |
| G 開き直すための記録(履歴・前回の本・直前の本・コレクション) | 記録を残さない本なので書かない | 本を開く所で 1 回見て書く所へ渡す・書く所がそれぞれ `canBeReopened` を見る | 0・0 | 書く所がそれぞれ `canBeReopened` を見る | 無し |
| H ページの名前 | StackNest のページ番号から作った名前(鍵・表示・取り寄せの番号の元が同じ) | 名前を鍵だけに使う(取り寄せの名前と表示は番号のまま)・名前を書庫のエントリのパスと同じ役に使う(鍵と表示に名前、取り寄せは名前から番号を引く) | 1・1 | 名前を書庫のエントリのパスと同じ役に使う(鍵と表示に名前、取り寄せは名前から番号を引く) | 4 |
| I 差し替えの確かめ | ファイルの事実(日時・大きさ)とページ数で比べる | 事実の無い本を見分ける分岐を置く・鍵がファイルを指さない本は事実を見る前に今の nil の扱いへ(事実の無い本の Debug の知らせ `noteMissingFacts` を、事実を持たないのが正しい本で出さない) | 0・0 | 鍵がファイルを指さない本は事実を見る前に今の nil の扱いへ(事実の無い本の Debug の知らせ `noteMissingFacts` を、事実を持たないのが正しい本で出さない) | 無し |
| J ファイルの本だけを扱う所(掃除・移動の追従・メタデータの登録と生成・表紙の照合・本の書き出し) | 記録の鍵すべて(本の書き出しは参照ファイルの名前で除く。メタデータは StackNest の本を名指しで除く) | 「知っている本」(KnownBooks)の 1 か所で絞りほかはそこを通す・それぞれが `PlaceKey.pointsToFile` で絞る | 0・0 | それぞれが `PlaceKey.pointsToFile` で絞る | 無し |
| K 保存データの JSON の、本を読み込めない行 | ブックマークは書き出し・読み込みとも外す。レイアウトは書き出しは運び読み込みは外す。読書状態はどちらも記録の鍵のまま運ぶ | 3 つの控えが共通の 1 つの関数を通す・ブックマークとレイアウトの控えがそれぞれ読書状態と同じ形を書く | 1・1 | ブックマークとレイアウトの控えがそれぞれ読書状態と同じ形を書く | 8 |
| L 参照ファイルのパスの行への守り | 8 か所の機能と読み込みの入口がそれぞれ除く | 守りを `PlaceKey.pointsToFile` に置き換える・守りを外す | 0・0 | 守りを外す | 無し |
| M 記録から開く口 | StoredBookLocator.check → ItemStatus(usableURL)→ 開く。理由は BookOpenFailure | 今の形・開く口が窓口の答えをそのまま受ける | 0・0 | 今の形 | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/Identity/PlaceKey.swift | pointsToFile(_:) | 表 3(PageKeyRelocation の判定を移す) |
| qooViewer/Services/Identity/PlaceKey.swift | spelling(of:) | `pointsToFile` を使う |
| qooViewer/Services/BookRelocation.swift | relocated(_:fromBookID:toBookID:) | `PlaceKey.pointsToFile` を使う |
| qooViewer/Services/BookRelocation.swift | repairs(forStaleKeys:bookID:currentPageKeys:) | `PlaceKey.pointsToFile` を使う |
| qooViewer/Services/Identity/ItemStatus.swift | judge(_:volumes:purpose:files:access:) | 表 3。答え `.opensFromItsApp` を足す(`usableURL`・`trackedURL` は nil) |
| qooViewer/ViewModels/BookOpenFailure.swift | init?(_:) | 場合 `.opensFromItsApp` を足す。掃除の理由にしない・文は「“%@”は渡したアプリから開いてください。」 |
| qooViewer/ViewModels/BookSavedDataEraser.swift | (ItemStatus の switch、98〜109 行) | 新しい答えは 98 行の組(ファイルに触れずに `.unknown`)へ入れる。102 行の組は相対パスに触れるので入れない |
| qooViewer/Services/BookLocationResolver.swift | (ItemStatus の switch) | 新しい答えを読めないと同じに |
| qooViewer/Services/AutoRename/AutoRenameScanning.swift | (ItemStatus の switch) | 新しい答え(フォルダには来ない)を読めないと同じに |
| qooViewer/Services/LastBookPresence.swift | (ItemStatus の switch) | 新しい答え(前回の本には来ない)を読めないと同じに |
| qooViewer/ViewModels/CollectionFolderSync.swift | (ItemStatus の switch) | 新しい答え(フォルダには来ない)を読めないと同じに |
| qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift | (ItemStatus の switch) | 新しい答え(ホームの本には来ない)を読めないと同じに |
| qooViewer/Models/ItemRecord.swift | ItemRecord | 列 `name: String?` を足す(宣言の型だけ。StoreSchemaGuard の世代を 1 つ上げる) |
| qooViewer/Services/Persistence/StoreSchemaGuard.swift | generations | 世代を足す |
| qooViewer/Services/Persistence/ItemRecordRow.swift | init(model:)・write(to:changedFrom:) | 名前の列を写す |
| qooViewer/Services/Identity/ItemRecords.swift | register(_:owner:recording:replacesIdentifier:) | 表 3 |
| qooViewer/Services/Identity/ItemRecords.swift | names(for:) | 表 3 |
| qooViewer/ViewModels/BookmarkStore.swift | rebuildGroups(publishOnlyWhenChanged:) | 名前を `ItemRecords.names(for:)` で 1 回まとめて引き、BookmarkBookGroup へ渡す |
| qooViewer/ViewModels/BookmarkStore.swift | BookmarkBookGroup.init | 名前を引数で受ける |
| qooViewer/Views/BookmarkListView.swift | mergedRows | 名前を `ItemRecords.names(for:)` で 1 回まとめて引き、行へ渡す |
| qooViewer/Views/BookmarkListView.swift | EditorBookRow.init | 名前を引数で受ける |
| qooViewer/Views/BookmarkListView.swift | EditorBookOpening.locate(bookID:records:failure:) | 開けない知らせの名前を `ItemRecords.names(for:)` から |
| qooViewer/Views/BulkRenameBookmarksSheet.swift | content(for:) | 名前を `ItemRecords.names(for:)` から |
| qooViewer/Services/BookSourceFacts.swift | BookRowAnchors | 名前 `name: String?` を足す(宣言の型だけ) |
| qooViewer/Services/BookSourceFacts.swift | recordAnchors | ファイルを指さない鍵の本は題名を名前として渡す |
| qooViewer/Services/BookSourceFacts.swift | recordAnchors | 置き場所の無い本は事実を読まず名前だけの手がかりを返す(事実を持たないのが正しいので noteMissingFacts を鳴らさない ―― 実装で noteMissingFacts でなく手前で分けた) |
| qooViewer/Services/ContentFingerprint.swift | current(for:) | 事実の無い本は nil(比べようがない。既存の nil の扱い) |
| qooViewer/Views/BookmarkListView.swift | body(右のページ一覧の `.failed`) | 失敗が「渡したアプリから開く」のときだけその文(`BookOpenFailure`)、ほかは今の文 |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | (読み込みの失敗) | 失敗の理由(`BookOpenFailure`)を持つ |
| qooViewer/Views/FormatBadgeView.swift | body | ファイルを指さない鍵では出さない |
| qooViewer/Models/MangaBook.swift | (ファイルの先頭) | 性質 `canBeReopened`・`fetchesPagesOnDemand`・`leavesPageImagesOffDisk`・`pageNamesShowFormat`・`handedOverBy`・`startPageID`・`hasRecordKey`(鍵から計算する性質)と、運ぶ値 `stackNestPageNames`(manifest のページの名前。開いた後のセッションが名前を知らなくても番号を引ける ―― レビューで見つけた誤り)を足し、`isStackNestReference` を外す。`startPageID` は開く位置の StackNest の番号の名前を本のページの並び(StackNest の順)から引く(ページの名前を返す本でも番号 → 名前の向きは並びの位置で決まる)。`hasBrowsableLocation`・`canBeExported`・`leavesNoRecord` は新しい性質から。無し(Models/ の本の性質は MangaBook だけ) |
| qooViewer/Services/BookLoader.swift | load(from:caches:cachesPageList:nestedArchiveMemoryLimitBytes:onProgress:onPageListStored:) | `isHandoffFile` へ名前を変える |
| qooViewer/Services/BookLoader.swift | stackNestReferenceBook(at:access:) | manifest の同一性・ページの名前を渡し、名前を `StackNestSessions.Book` へ渡す |
| qooViewer/Services/BookLoader.swift | stackNestReferenceBook(reference:pageCount:direction:at:) | 鍵 `stacknest:<同一性>`、`hasRecordKey`、ページの名前(無ければ `StackNestPageNaming.entryNames`)、`pageOrderSource: .document`(StackNest の順のまま並べ替えない) |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | isHandoffFile(_:) | `isStackNestReferenceFile` の名前を変える |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | pageDataHoldingPermit(at:priority:)・data(at:) | ページの名前から番号を `StackNestSessions.Book.pageNumber(ofEntry:)` で引く |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | listFilePaths()・entriesInArchiveOrder() | ページの名前を返す本では manifest の名前(無ければ今の番号の名前) |
| qooViewer/Services/StackNest/StackNestSessions.swift | Book.pageNumber(ofEntry:) | 新しい関数。開くときに読んだ manifest のページの名前から番号を引く(名前の無い本は今の `StackNestPageNaming.pageIndex(fromEntryName:)`) |
| StackNestConnector/StackNestConnectorPolicy.swift | validate(_:)・endpoint(ofPercentEncodedPath:) | manifest に `pageNames=1` の問い合わせだけを許す(ページ・表紙の `maxw` は今のまま。アプリ側 StackNestConnectorTransport とサービス側が同じ `validate` を使う) |
| qooViewerTests/StackNestConnectorTests.swift | manifest の問い合わせ | テスト |
| qooViewer/Services/StackNest/StackNestSessions.swift | (部品の設定、190 行) | `requestsPageNames` を立てる |
| qooViewer/Services/Archives/ArchiveReading.swift | makeArchiveReader(for:stagesWholeFile:) | `isHandoffFile` |
| qooViewer/Services/DroppedBooks.swift | booksIn(_:kind:order:access:) | `isHandoffFile` |
| qooViewer/App/QooViewerApp.swift | application(_:open:) | `isHandoffFile` |
| qooViewer/ViewModels/AppState+StackNestReopen.swift | reloadIfStackNestReferenceChanged(_:) | `isHandoffFile` |
| qooViewer/ViewModels/CollectionStore.swift | makePendingItem(for:access:) | `isHandoffFile` |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | add(_:to:collectionStore:coverExtractor:decidedNotSecret:isStillEnabled:) | `isHandoffFile` |
| qooViewer/ViewModels/AppState.swift | lacksBrowsableLocation(_:) | `hasBrowsableLocation` |
| qooViewer/ViewModels/AppState.swift | init(_:) | MenuCheckmarkState.ShownBook の欄を `hasBrowsableLocation` に |
| qooViewer/ViewModels/AppState.swift | canAddCurrentBookToCollection | `canBeReopened` |
| qooViewer/ViewModels/AppState.swift | isPrivateWindow | 宣言のコメント(StackNest の本は leavesNoRecord)を、記録の鍵を持たない本の話に直す |
| qooViewer/ViewModels/AppState.swift | canReopenLastBook | LastOpenedBook の `comesFromStackNest` を `canReopen`(開き直せるか)と名前の文の材料 `handedOverBy` に分ける |
| qooViewer/ViewModels/AppState.swift | refreshLastBookAvailability() | 同上 |
| qooViewer/ViewModels/AppState.swift | noteNoBrowsableLocation() | 文の名前は `handedOverBy`(Q46。名指しを外す) |
| qooViewer/ViewModels/AppState.swift | noBrowsableLocationNotice(from:locale:) | 既存の文を、渡したアプリの名前を差し込む文に(見える文は同じ) |
| qooViewer/ViewModels/AppState.swift | handedOverBy | MenuShownBook の欄(上の init(_:) の行と同じ写し。画面の本で断るときの名前) |
| qooViewer/Views/SidePanelView.swift | folderSection | 見出しと理由の文を `handedOverBy` から(Q46。名指しを外す) |
| qooViewer/Services/CollectionAutoFolderScanner.swift | settle() | テストの口。期限(folderScanLimit)を過ぎて走る列挙も待ってから走査し直す(無し: 待ち合わせの口はこれだけ) |
| qooViewer/App/MenuBar/FileMenuCommands.swift | body | ShownBook の `hasBrowsableLocation` |
| qooViewer/App/MenuBar/GoMenuCommands.swift | viewerMoveMenuItems | 同上 |
| qooViewer/ViewModels/ViewerExport.swift | writeImage(…) | `pageNamesShowFormat` |
| qooViewer/ViewModels/BookContentsBrowserState.swift | rootWithoutFiles(of:) | `fetchesPagesOnDemand` |
| qooViewer/ViewModels/ViewerViewModel.swift | init | 開く位置は `startPageID`。StackNest のセッション(書き戻し)は残す。書き戻しのまとめ待ちの時間を受ける(既定は部品の既定。テストの口 ―― 表 2 の 14) |
| qooViewer/ViewModels/ViewerViewModel.swift | releaseResources() | 控えの名前を変える |
| qooViewer/ViewModels/ViewerViewModel.swift | cancelStackNestPageInfoTasks() | 名前から StackNest を外す |
| qooViewer/ViewModels/ViewerViewModel.swift | flipTransitFrameSource() | `fetchesPagesOnDemand` |
| qooViewer/ViewModels/ViewerViewModel.swift | loadCurrentSpread(prefetch:ignorePreviousDisplayedRange:) | `fetchesPagesOnDemand` |
| qooViewer/ViewModels/ViewerViewModel.swift | cachePageImageInfo(at:) | `fetchesPagesOnDemand`(控えの名前も) |
| qooViewer/ViewModels/ViewerViewModel.swift | primeWideImageCache(around:radius:) | `fetchesPagesOnDemand`(控えの名前も) |
| qooViewer/ViewModels/ViewerViewModel.swift | scansWholeBook(_:) | `fetchesPagesOnDemand`(本全体の下調べだけ。自動レイアウトは止めない) |
| qooViewer/ViewModels/ViewerViewModel.swift | registersMetadata(for:skipsPersistence:) | StackNest の名指しを `PlaceKey.pointsToFile(book.id)` に(コメントの理由を「登録したメタデータを使う機能が無く、編集ウインドウ・起動時の掃除・生成がファイルの本を前提にしている」に書き直す。依頼者の決定 2026-12-21) |
| qooViewer/ViewModels/ViewerViewModel.swift | persistState() | 書き戻す番号を `StackNestSessions.Book.pageNumber(ofEntry:)` で引く |
| qooViewer/ViewModels/ViewerViewModel.swift | showStackNestPageFailureIfNeeded(at:) | 同上 |
| qooViewer/ViewModels/ViewerViewModel.swift | stackNestStartPageID(for:) | 外す(MangaBook の `startPageID` へ移す) |
| qooViewer/ViewModels/ViewerViewModel.swift | prepareBook(…) | `stackNestPageNames` を引き継ぐ(`hasRecordKey` は計算する性質なので引き継ぐ値は無い) |
| qooViewer/Services/PageLoader.swift | init(…) | `leavesPageImagesOffDisk` |
| qooViewer/Services/PageLoader.swift | isRemoteSource(_:) | `fetchesPagesOnDemand` |
| qooViewer/Services/PageLoader.swift | filePageImageInfo(at:) | 場所の名前は `handedOverBy` |
| qooViewer/Views/ContentView.swift | bookWindowTitle(base:book:isPrivateWindow:preferences:) | `handedOverBy` |
| qooViewer/Views/ContentView.swift | showsAsPrivate | `hasRecordKey` |
| qooViewer/Views/ContentView.swift | applyShownBookObservers(to:) | NoRecordReason の文は `handedOverBy` |
| qooViewer/Views/ContentView.swift | init(shown:) | NoRecordReason の `.stackNest` を、記録の鍵を持たない渡された本の一般の場合(`.handedOver(String)`)に |
| qooViewer/Views/ContentView.swift | updateLastActiveBookRecordIfKeyWindow() | `canBeReopened` |
| qooViewer/Views/ViewerView.swift | nothingIsRecordedNotice(isPrivateWindow:book:locale:) | `hasRecordKey`・`handedOverBy` |
| qooViewer/Views/Welcome/HomeLastBookButton.swift | helpText(for:availability:) | LastOpenedBook の `canReopen`・`handedOverBy` |
| qooViewer/ViewModels/BookOpening.swift | open(request:reusesExistingWindow:intent:step:) | 事実(`BookSourceFacts.probe`)は置き場所のある本だけ求める。直前の本・履歴は `canBeReopened` |
| qooViewer/ViewModels/KnownBooks.swift | collect(from:includingMetadata:) | `PlaceKey.pointsToFile` |
| qooViewer/ViewModels/KnownBooks.swift | collectWithoutFeatures(bookmarkStore:layoutStore:records:) | `PlaceKey.pointsToFile` |
| qooViewer/ViewModels/ExternalMoveSweeper.swift | movedBooks(…) | 守りを外す |
| qooViewer/ViewModels/MetadataGenerator.swift | run() | 守りを外す(StackNest の本は登録されず、母体の出どころ ―― 知っている本・行・開いた本 ―― のどれにも入らない) |
| qooViewer/ViewModels/BookExportViewModel.swift | reload() | 守りを `PlaceKey.pointsToFile` に |
| qooViewer/ViewModels/BookExportViewModel.swift | applyEligibleBookIDs(_:generation:) | 守りを外す |
| qooViewer/ViewModels/BookExportViewModel.swift | exportOne(row:destinationFolder:noticesApplied:) | 守りを外す |
| qooViewer/ViewModels/NonBookFolderSweeper.swift | candidates(in:) | 守りを外す |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | loadBook(bookID:fileNodeIdentifier:stores:cachesPageList:makesBookmark:) | 守りを外す(判定は下の firstLocated の 1 か所) |
| qooViewer/Services/LibraryImportExport/BookLocating.swift | firstLocated(…) | 記録したパスへ戻るのは `PlaceKey.pointsToFile` の鍵だけ(パスでない鍵で偽のパスを見ない) |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | removingStackNestBooks(from:) | 外す(表 4 の L) |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | apply(…) | 読み込みの選り分けと ImportSummary の StackNest の数・ブックマークとレイアウトの「飛ばした本」の欄を外す |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | exportBookmarks(stores:cachesPageList:) | 本を読み込めなければ、鍵を持つ行を記録の鍵のまま書き出す(読書状態の書き出しと同じ形)。鍵の無い古い行を落とした本は「見つからなかったファイル」に。名前は鍵がファイルを指さない本だけ書く |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | applyBookmarks(_:policy:stores:cachesPageList:summary:) | 本を読み込めなければ、JSON の鍵のまま足す(番号はファイルの中の並び。本を開いたときに鍵から振り直される ―― BookmarkStore.resolveKeys)。名前は鍵がファイルを指さない本だけ記録へ |
| qooViewer/Services/LibraryImportExport/LayoutsBackup.swift | exportLayouts(stores:) | 「見つからなかったファイル」に並べるのは鍵がファイルを指す本だけ。名前は鍵がファイルを指さない本だけ書く |
| qooViewer/Services/LibraryImportExport/LayoutsBackup.swift | applyLayouts(_:policy:stores:cachesPageList:summary:) | 本を読み込めなければ JSON の鍵のまま足す(指紋は記録しない)。ブックマークの振り直しは本を読み込めたときだけ |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | (書き出し・読み込み) | 変えない(読書状態は同定の記録に札を持たないので名前を運ばない)。テストで StackNest の鍵の行が往復することだけ確かめる |
| qooViewer/ViewModels/LayoutStore.swift | applyImportedLayout(…) | 本の代わりに bookID と、読み込めたときだけの本を受ける。本の無いときは既存の `existingOrNewSettings(forBookID:anchors:recording:)`(同じファイル 266) |
| qooViewer/Services/LibraryJSONSchema.swift | ExportedBookmarkEntry | 名前の欄 `name: String?` を足す(宣言の型だけ。古い JSON は nil) |
| qooViewer/Services/LibraryJSONSchema.swift | ExportedBookLayoutEntry | 同上 |
| qooViewer/Views/LibraryImportWindow.swift | resultLines(_:) | StackNest の知らせの文と、ブックマーク・レイアウトの「飛ばした本」の行を外す |
| qooViewer/Resources/Localizable.xcstrings | (ファイルの先頭) | StackNest を名指しした 4 つの文を渡したアプリの名前を差し込む文に(英日とも見える文は同じ)。書き出しウインドウ・読み込みの StackNest の文 2 つは外す。「渡したアプリから開いてください」の文を足す |
| qooViewer/Models/ItemRecord.swift | name | 列の宣言(上の ItemRecord の行と同じ。共通部品の記録そのもの) |
| qooViewer/Services/Persistence/ItemRecordRow.swift | name | 値の欄(上の init(model:)・write の行と同じ) |
| qooViewer/Services/Persistence/ItemRecordRow.swift | write | 名前の列を写す(既存の write(to:changedFrom:)) |
| qooViewer/Services/BookSourceFacts.swift | name | 手がかり BookRowAnchors の欄(上の BookRowAnchors の行と同じ) |
| qooViewer/Services/Identity/ItemRecords.swift | anchorsNow | 既存の口。写しに名前を入れる(保存データの書き出しが記録から名前を読む) |
| qooViewer/Services/Identity/ItemStatus.swift | (ファイルの先頭) | 答えの列挙に `.opensFromItsApp` を足す(表 3 の judge) |
| qooViewer/Services/Identity/ItemStatus.swift | usableURL | 新しい答えは nil(既存の場合の並び) |
| qooViewer/Services/Identity/ItemStatus.swift | trackedURL | 同上 |
| qooViewer/ViewModels/BookOpenFailure.swift | (ファイルの先頭) | 場合 `.opensFromItsApp`(上の init?(_:) の行と同じ) |
| qooViewer/ViewModels/BookOpenFailure.swift | message | 文「“%@”は渡したアプリから開いてください。」(既存の message) |
| qooViewer/ViewModels/BookOpenFailure.swift | removesEntry | 掃除の理由にしない(既存の removesEntry) |
| qooViewer/Models/MangaBook.swift | canBeReopened | 上の MangaBook の行(性質を理由ごとに。表 4 の F) |
| qooViewer/Models/MangaBook.swift | fetchesPagesOnDemand | 同上 |
| qooViewer/Models/MangaBook.swift | leavesPageImagesOffDisk | 同上 |
| qooViewer/Models/MangaBook.swift | pageNamesShowFormat | 同上 |
| qooViewer/Models/MangaBook.swift | handedOverBy | 同上 |
| qooViewer/Models/MangaBook.swift | startPageID | 同上(ViewerViewModel.stackNestStartPageID を移す) |
| qooViewer/Models/MangaBook.swift | hasRecordKey | 同上 |
| qooViewer/Models/MangaBook.swift | hasBrowsableLocation | 同上(新しい性質から) |
| qooViewer/Models/MangaBook.swift | canBeExported | 同上 |
| qooViewer/Models/MangaBook.swift | leavesNoRecord | 同上 |
| qooViewer/Models/MangaBook.swift | isStackNestReference | 外す(同上) |
| qooViewer/Services/LibraryJSONSchema.swift | name | 上の ExportedBookmarkEntry・ExportedBookLayoutEntry の行と同じ |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | keeps | removingStackNestBooks の中の関数(表 4 の L で外す) |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | policy | apply の中の関数。その直後の選り分けを外す(上の apply の行) |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | isStackNestReferenceFile | isHandoffFile へ名前を変える(上の行) |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | manifest | 読んだ manifest のページの名前をセッションへ渡す(Book.notePageNames) |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | data | 上の data(at:) の行と同じ |
| qooViewer/Services/StackNest/StackNestSessions.swift | book | 上の「部品の設定」の行(requestsPageNames) |
| qooViewer/Services/StackNest/StackNestSessions.swift | notePageNames | Book.pageNumber(ofEntry:) の材料を受ける(上の行と組) |
| qooViewer/Services/StackNest/StackNestSessions.swift | shared | Book の型の直下の控え pageNumbers(名前 → 番号) |
| qooViewer/Services/StackNest/StackNestSessions.swift | book(opening:reference:) | 新しい関数。開いた本のセッションに、本が運ぶページの名前を覚えさせる(ビューアと PageLoader が使う) |
| qooViewer/Services/StackNest/StackNestReferenceReader.swift | init(opening:reference:) | 新しい init。上の関数から(PageLoader.stackNestReader が使う) |
| qooViewer/Services/PageLoader.swift | stackNestReader(for:) | 開いた本から reader を作る(`at:` を外す) |
| qooViewer/Services/PageLoader.swift | reader | 上の stackNestReader(for:) の呼び方 |
| qooViewer/Services/PageLoader.swift | remoteReader | 同上 |
| qooViewer/Models/MangaBook.swift | stackNestPageNames | 上の MangaBook の行(運ぶ値) |
| qooViewer/Services/BookLoader.swift | stackNestReferenceBook(reference:manifest:at:) | `stackNestPageNames` に manifest の名前を入れる |
| qooViewer/Services/Identity/ItemRecords.swift | register | 名前はファイルを指さない鍵の記録だけに書く(レビュー 13) |
| qooViewer/ViewModels/AppState.swift | lastOpenedBook | 上の canReopenLastBook の行(LastOpenedBook の欄) |
| qooViewer/ViewModels/AppState.swift | isStackNestReference | MenuShownBook の欄を hasBrowsableLocation に(上の init(_:) の行) |
| qooViewer/ViewModels/AppState.swift | hasBrowsableLocation | 同上 |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | loadState | 上の(読み込みの失敗)の行。`handedOverMessage` を足す |
| qooViewer/ViewModels/BookLayoutEditorViewModel.swift | load | 同上(`StoredBookLocator.check` の答えから BookOpenFailure) |
| qooViewer/ViewModels/ViewerViewModel.swift | cancelOnDemandPageInfoTasks | 上の cancelStackNestPageInfoTasks の行(名前を変えた) |
| qooViewer/ViewModels/ViewerViewModel.swift | onDemandPageInfoTasks | 同上 |
| qooViewer/ViewModels/ViewerViewModel.swift | stackNestPageInfoTasks | 同上 |
| qooViewer/ViewModels/ViewerViewModel.swift | legacyOrderedKeys | init のコメント(書き戻しと skipsPersistence の関係)を直す |
| qooViewer/Views/ContentView.swift | scheduleSecretFolderMigrationNotice | makeViewerModel のコメントを直す |
| qooViewer/Views/FormatBadgeView.swift | badge | 上の body の行(今の中身を移しただけ) |
| qooViewer/Views/LibraryImportWindow.swift | addSkipped | 上の resultLines(_:) の行 |
| qooViewer/Views/ViewerView.swift | contextMenuContent | 「コレクションに登録」の淡色に canBeReopened(AppState.canAddCurrentBookToCollection と同じ条件) |
| qooViewerTests/LibraryImportTests.swift | 見つからない本のブックマークを鍵のまま取り込む | テスト |
| qooViewerTests/Support/RecordsKeptForTesting.swift | applyImportedLayout の新しい形 | テスト |
| qooViewerTests/StackNestRecordsTests.swift | 新しいテストのファイル | テスト |
| qooViewerTests/Support/StackNestTestBook.swift | manifest に同一性・ページの名前を答えさせる口 | テスト |
| qooViewerTests/StackNestOpeningTests.swift | 開く位置・メタデータ・走査・書き出し・掃除・取り込みのテストを新しい口に | テスト |
| qooViewerTests/StackNestUIRulesTests.swift | NoRecordReason・タイトル・知らせのテストを新しい口に | テスト |
| qooViewerTests/StackNestStringsTests.swift | 外す文のテスト | テスト |
| qooViewerTests/ToastDurationTests.swift | 知らせの文のキー | テスト |
| qooViewerTests/StackNestReferenceReaderTests.swift | `isHandoffFile`・ページの名前 | テスト |
| qooViewerTests/Support/ViewerHarness.swift | stackNestProgressTiming | テスト |
| qooViewerTests/StackNestReadingSyncTests.swift | closingSendsThePendingPage() | テスト |
| qooViewerTests/StackNestPageLoaderTests.swift | (見張りの期限) | テスト |
| qooViewerTests/StackNestViewerDeclarationTests.swift | linksTheKit() | テスト |
| qooViewerTests/StackNestRecordsTests.swift | 名前(書く・写しを引く)・名前の列を保存して閉じて開き直す(DisposableStore)・パスでない鍵の答え | テスト(ItemRecordsTests・StorePersistenceTests・ItemStatusTests に分けず、StackNest の記録のテストにまとめた) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 表 2 の 1 | identifiedBookKeepsRecords(同一性の付く本の記録が、閉じて開き直した後も、改題した後も、新しい鍵の参照ファイルでも同じ鍵で付いてくる。中継かどうかで道は分かれない ―― BookLoader) | CI |
| 表 2 の 2 | noRecordReason(StackNestUIRulesTests。同一性の付く本は `NoRecordReason` が出ない。`showsAsPrivate` は同じ `hasRecordKey`。タイトルの印は windowTitle が見る) | CI。見た目は実機(使い捨てのライブラリと StackNest の Debug で。声かけはロック解除のときだけ) |
| 表 2 の 3 | directionIsImportedOnce(初回は StackNest の向き、切り替えた向きが次に残る) | CI |
| 表 2 の 4 | pageKeysFollowPageNames(ページの名前を返す本の鍵・表示が名前になり、並びは StackNest の順、ページを足した後もブックマークが同じページを指す。取り寄せ・書き戻し・失敗の知らせが正しい番号を使う。名前の無い本・崩れた一覧は番号) | CI |
| 表 2 の 5 | identifiedBookKeepsRecords(同一性の付く本の指紋は nil ―― `ContentFingerprint.current`。ファイルの本の確かめは既存の ReadingStateReplacementTests のまま) | CI |
| 表 2 の 6 | editorListsIdentifiedBookByName(一覧の名前が記録の名前・バッジ無し・開く/選ぶと「渡したアプリから開いてください」・開いていればその窓が前へ・削除できる) | CI。一覧の見た目は実機 |
| 表 2 の 7 | editorPaneShowsHandedOverReason(渡したアプリから開く本は開くときと同じ文、ファイルの本は今の文) | CI |
| 表 2 の 8 | savedDataCarriesUnreadableBooks(LibraryImportTests の missingBooksAreReportedAndSkipped は missingBooksAreImportedUnderTheirKeys に書き換え。StackNest の本と見つからないファイルの本の記録(ブックマーク・レイアウト・読書位置)が名前ごと書き出して消して読み込むと戻る。読み込めるファイルの本は今の答えのまま。名前の無い古い JSON も読める。「見つからなかったファイル」に StackNest の本が並ばない) | CI |
| 表 2 の 9 | knownBooksAreFileBooks(知っている本・掃除・表紙の照合・本の書き出しの母体にファイルを指さない鍵が入らない) | CI |
| 表 2 の 10 | reopenTracesStayOffAndAutoLayoutRuns(履歴・前回の本・直前の本・コレクション・メタデータの登録・本の書き出しが同一性の付く本でも動かない)(自動レイアウトが記録の鍵で書かれ、本全体の下調べは走らない ―― 同じテストにまとめた) | CI |
| 表 2 の 11 | leavesNoRecordButWritesBack(既存の StackNestOpeningTests の記録を残さないテスト。開く位置の startPageID・直前の本の existingWindowReloadsARewrittenReference は口の移し替え) | CI |
| 表 2 の 12 | knownBooksAreFileBooks(外したテスト: StackNestOpeningTests の metadataGeneratorSkipsReferenceBooks・exportExcludesReferenceBooks・sweepersSkipReferenceBooks・importSkipsReferenceBooks、StackNestStringsTests の exportRefusalIsTranslated。参照ファイルのパスの行を直に入れて確かめていたもの) | CI |
| 表 2 の 13 | make-plan.py --count | CI でない(手元。報告に載せる) |
| 表 2 の 14 | closingSendsThePendingPage(まとめ待ちが来ない時間で、閉じたら届く。届かなければ見張りで落ちる ―― 閉じたときの送信を外すと落ちることを確かめた) | CI |
| 表 2 の 14 | flushesWithoutTheMainQueue(まとめ待ちが来ない時間で、送り切りが戻った時点で届いている。送るものが無ければ 0) | CI |
| 表 2 の 14 | quitFlushCoversJustClosedBooks(閉じた直後の役が登録簿に残り、送り切りが飛んでいる送信を受け取る ―― 1。応答は送り切りの直前の合図の後に流す) | CI |
| 表 2 の 15 | linksTheKit(版の定数が 0.3 系) | CI |
| pointsToFile | pointsToFileOnlyForAbsolutePaths(絶対パスだけ真) | CI |
| judge | judgeAnswersOpensFromItsAppForNonFileKeys(ファイルに触れずに答える。フォルダの許可が `/` でも) | CI |
| names | namesComeFromRecordsForNonFileKeys(ファイルを指す鍵は今の名前、指さない鍵は記録の名前。記録が無ければ鍵の文字列) | CI |
| register | registerWritesNameFromAnchors(手がかりの名前が記録に入り、開き直すと新しい題名に変わる。保存して閉じて開き直しても残る ―― DisposableStore) | CI |
| 表 4 の A 本の記録の鍵 | identifiedBookKeepsRecords(上と同じ) | CI |
| 表 4 の B 一覧に出す本の名前 | namesComeFromRecordsForNonFileKeys(上と同じ)と editorListsIdentifiedBookByName | CI |
| 表 4 の C 記録の鍵がファイルを指すかの判定 | pointsToFileOnlyForAbsolutePaths(上と同じ。PageKeyRelocation の既存のテストも通る) | CI |
| 表 4 の D 記録から在るかの答え | judgeAnswersOpensFromItsAppForNonFileKeys(上と同じ)と savedDataCarriesUnreadableBooks(JSON の本探しが偽のパスを見ない) | CI |
| 表 4 の E 開けない理由の文 | editorPaneShowsHandedOverReason(上と同じ) | CI |
| 表 4 の F 機能の側の StackNest の名指し | 手元の grep(Q46 の許す所の外に `stackNestReference`・`isStackNestReference`・`isStackNestReferenceFile` の分岐が無いこと) | CI でない(手元。名前の有無は振る舞いのテストで確かめられない) |
| 表 4 の G 開き直すための記録(履歴・前回の本・直前の本・コレクション) | reopenTracesStayOffAndAutoLayoutRuns(上と同じ) | CI |
| 表 4 の H ページの名前 | pageKeysFollowPageNames(上と同じ)と、既存の StackNestPageTurnTests・StackNestPageLoaderTests・StackNestConnectorTests | CI |
| 表 4 の I 差し替えの確かめ | identifiedBookKeepsRecords(上と同じ) | CI |
| 表 4 の J ファイルの本だけを扱う所(掃除・移動の追従・メタデータの登録と生成・表紙の照合・本の書き出し) | knownBooksAreFileBooks(上と同じ)と reopenTracesStayOffAndAutoLayoutRuns(メタデータ) | CI |
| 表 4 の K 保存データの JSON の、本を読み込めない行 | savedDataCarriesUnreadableBooks(上と同じ) | CI |
| 表 4 の L 参照ファイルのパスの行への守り | savedDataCarriesUnreadableBooks(取り込みの守りを外した後の答え。外した importSkipsReferenceBooks は表 2 の 12) | CI |
| 表 4 の M 記録から開く口 | editorListsIdentifiedBookByName(上と同じ。開く口は窓口の答えで断る) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | StackNest の本を qooViewer から開き直す(履歴・前回の本・コレクション) | StackNestViewerKit #14・StackNest #11 が未マージ。入れるときに触るのは、本の性質 `canBeReopened`・窓口の答え `.opensFromItsApp`(開き直せる答えへ)・その写し方(`BookOpenFailure`)。記録から開く所はすでに窓口の答えだけを見る(表 4 の M) |
| 根拠を求められた判断 | 鍵を同一性だけにした(表 4 の A) | 部品の `StackNestBookManifest.bookIdentity` は「同じライブラリの同じ本なら、改題・移動・StackNest の再起動・リモートの中継を通しても同じ値」。ライブラリをまたいで重ならないことは部品は約束しないが、今の StackNest(shelfsmith/stacknest の Sources/AppCore/ViewerBookIdentity.swift、2026-12-21 に gh で読んだ)は値を書庫の UUID・本の番号・取り込み日時の SHA-256 で作るので重ならない。中継の参照ファイルの URL にはライブラリが無いので、鍵にライブラリを足すことはできない。頭の `stacknest:` は、同一性の値(英数字と `-._~:`)が別のアプリから渡された本の鍵と重ならないため。題名を鍵に入れると、改題で鍵が変わるのを付け替えで追う仕組みが要った(依頼者の指摘 2026-12-21) |
| 根拠を求められた判断 | 名前を同定の記録に持たせ、窓口の 1 つの口で引く(表 4 の B) | 一覧の名前は鍵の文字列から作っていて(Models/BookFileName.swift 24)、パスでない鍵は名前を持たない。項目ごとに 1 つの記録(ItemRecords)が、その項目の手がかり(ブックマーク・iノード)と同じく、本を開いて行を書くときに本から受け取る(`MangaBook.recordAnchors`)。名前の関数(nonisolated)から引く形は、窓口の外にプロセスで 1 つの写しが要り、テストの規則(.claude/rules/tests-and-verification-ports.md)に反するので採らない(照合役 5 回目)。名前を出す所は 4 つで、どれもメインの同期の流れ。記録の列が増えるので StoreSchemaGuard の世代を上げる。古い版で開くと列が消え、名前は次に開いたときに書き直される(それまでは鍵の文字列が出る) |
| 根拠を求められた判断 | 窓口に答えを 1 つ足した(表 4 の D) | 分からない(`.undetermined`)と答えると、編集ウインドウ・サイドパネルの断りが「場所を読めない」になり、事実(渡したアプリから開く本)と違う。将来の開き直し(表 7 の範囲外)もこの答えを変えるだけで済む(要求 Q47) |
| 根拠を求められた判断 | 性質を理由ごとに分けた(表 4 の F) | 今の分岐の理由(各所のコメント): 置き場所が無い(メニュー・メタデータ)、開き直せない(直前の本 AppState 205)、1 枚ずつの通信(下調べ・先読み・通過コマ・本の中身ブラウザ・失敗したページの要求、ViewerViewModel 2690〜2918)、施錠できるライブラリの絵を残さない(PageLoader 277)、ページの名前が仮で形式が分からない(ViewerExport 70)、記録の鍵が無い(記録・見た目)。1 つにまとめると、将来どれか 1 つの理由だけが変わったときに食い違う |
| 根拠を求められた判断 | 開き直せるか(`canBeReopened`)を、履歴・前回の本・直前の本・コレクションが書き込みの可否(`Recording`)と別に見る(.claude/rules/ui-and-privacy-conventions.md の「書き込みの前に別の止めを置かない」との関係) | 規則と要求 Q38 が 1 か所にするのは「記録してよいか」(シークレット・記録を残さない本)の判定。この 4 つが書くのは開き直す場所で、参照ファイルの URL は書けるが、参照ファイルは渡すたびに作り直され鍵が切れるので、開き直しても役に立たない(AppState 202〜205 のコメント)。要求 Q46 も「開き直せるか」を独立の性質に挙げている。今も `LastOpenedBook.comesFromStackNest` が同じ判定を別に持つ |
| 根拠を求められた判断 | ページの名前を StackNest のページの名前にする(表 4 の H) | 依頼者が StackNest と部品へ PR してページの名前を送ってもらうようにした目的(2026-10-19、書庫の中の名前とフォルダが qooViewer に届かない)。記録を残すと、StackNest でページを足し引きした本の番号の鍵は別のページを指す。部品 0.3.0 の公開の形(CHANGELOG 18〜19、ReadingPages.md「ページの名前」)は `requestsPageNames` で頼み、`pageNames[n]` が `pages/{n}` の名前、崩れた一覧は丸ごと nil、名前は信頼できない文字列なので表示とページの見分けにだけ使う(ファイルのパスにしない)。qooViewer の接続の決まり(StackNestConnectorPolicy 55・120)は manifest の問い合わせを断るので許す。並びは名前順にすると StackNest の順とずれる(MangaBook 121 の既定 `.fileName`・EffectivePageOrder 75)ので `.document`。番号を引く所は 4 つ(取り寄せ 2・書き戻し・失敗の知らせ)なので 1 つの関数にまとめる |
| 根拠を求められた判断 | 自動レイアウトを止めない(表 4 の N) | 止まっていたのは記録を残さない本だったから(ViewerViewModel の scansWholeBook のコメント、`guard recording == .kept`)。本全体の下調べは開くたびに全ページを取り寄せるが、自動レイアウトは結果を保存し、保存データのある本では走らない(autoLayoutForBookWithoutLayoutData)ので取り寄せは最初の 1 回。止めるには分岐を足すことになり、押せる見た目で何もしない項目になる(.claude/rules/ui-and-privacy-conventions.md)。依頼者の問い(2026-12-21) |
| 根拠を求められた判断 | メタデータに登録しない(表 4 の J) | 依頼者の決定(2026-12-21「メタデータは今回非対応(登録しない)」)。登録を止めていた元の理由(参照ファイルのパスの行)は同一性の鍵で無くなったが、登録したメタデータを使う機能(コレクションとサイドパネルのライブラリの題名 BookTitleResolver・スマートライブラリ・書き出しへの埋め込み)に StackNest の本は入らず、編集ウインドウの右クリック(MetadataEditorView 1010〜1094)・起動時の読みだけの行の掃除(AppStores 662〜675)・生成(MetadataGenerator 265〜433)はファイルの本を前提にしている(照合役 5 回目) |
| 根拠を求められた判断 | 差し替えの確かめをしない(表 4 の I) | 確かめは、同じパスに別のファイルが置かれうることへの備え(ContentFingerprint)。同一性の鍵の本は同じ本だと StackNest が保証し、ファイルの事実(日時・大きさ)も無い。事実の無い本の指紋は既存の nil(比べようがない)の扱い |
| 根拠を求められた判断 | BookExistenceProbe(ViewModels/BookSavedDataEraser.swift)は呼び方を変えない | 中で `ItemStatus.judge` を呼ぶ層で、.claude/rules/relocation-and-feature-switches.md が認めた形。メタデータの行から StackNest の本の鍵が届くようになるが、judge がファイルに触れずに新しい答えを返し、BookSavedDataEraser の switch はそれを「在るか分からない」と同じに扱う(消さない)。switch に新しい答えの場合だけ足す |
| 根拠を求められた判断 | 本を読み込めない行を鍵のまま運ぶ形(表 4 の K)がファイルの本にも及ぶ(表 2 の 8) | StackNest のための別の流れを作らず、今ある読書状態の形へ揃えるため。今は外したディスクの中の本・消した本のブックマーク・レイアウトが控えから落ちていた。消した本の行は今の読書状態と同じく控えに入り、保存データの掃除で片付く |
| 根拠を求められた判断 | 本を読み込めない本へページ順を読み込んだとき、鍵の無い古いブックマーク(1.36 以前)の番号のための分岐は置かない | 鍵の無い行は本を開くたびに鍵へ焼き直される(BookmarkStore.resolveKeys)ので、残っているのは 1.36 から一度も開いていない本だけ。その本が読み込みの時点で読めず、しかも JSON にページ順がある場合に限られる |
| 根拠を求められた判断 | 保存データの読み込みの選り分けを置かない(表 4 の L) | 参照ファイルのパスの鍵で行を書いた版は無い(StackNest の本を読む変更 9d77d51e と記録を残さない変更 f9d5a1c8 はどちらも v1.85 で入った) |
| 根拠を求められた判断 | シークレットフォルダの判定には手を入れない(docs/10 の 519 の文だけを「パスで決める設定で、置き場所の無い StackNest の本には関係しない」に直す) | シークレットフォルダはパスで決める設定。StackNest の本の鍵はパスでない。参照ファイルは StackNest の受け渡し用の場所(docs/10 の 380)にあり利用者のフォルダではない |
| 根拠を求められた判断 | --count は自動のテストでない(表 6 の表 2 の 13) | 数はコードの量で、実装の後に手元で数えて報告する(make-plan.py の手順) |
| 根拠を求められた判断 | 前後の計測をする所 | 「知っている本」の絞り込み(`KnownBooks.collect`)はメインで全鍵に 1 回ずつ判定を足し、ブックマークの本の一覧の組み立て(`rebuildGroups`)と編集ウインドウの行(`mergedRows`)は名前を記録から 1 回引く。1 万〜2 万件で前後を同じテストで測り、コミットメッセージに書く(CLAUDE.md) |

## 引き継ぎ

- MANUAL.md 191〜204(StackNest から渡された本)・CHANGELOG.md・README.md 273(部品の版)は、依頼者の指示を受けてから直す(CLAUDE.md の決まり)。docs/06・docs/07・docs/08・docs/10 と .claude/rules/stacknest-books.md は実装と一緒に直す。
- 照合役の指摘と依頼者の指摘の振り分けは external-book-records-plan-2026-12-21.review.md。

- 2026-12-21 の依頼者の問い・決定と照合役 4 回目の指摘は表 1〜7 へ入れた(振り分けは .review.md)。