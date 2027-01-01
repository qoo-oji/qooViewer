# 04. 本を開く ―― ページ一覧ができるまで

## BookOpenRequest ―― 何冊の本にするか

ドロップ・Finder・Dock・「開く」パネル・サイドパネル・履歴・コレクション、どの入口から来ても、
渡された URL の束はまず `BookOpenRequest.init(openingCandidates:)` に通します。判定はここ1箇所です。

- 全部が画像ファイルなら **1冊のその場限りの本**(`MangaBook.BookOrigin.imageFiles`)。
  1枚でも複数枚でも同じ扱い。上限 1000 枚(それ以上は先頭 1000 枚)。並びは
  `naturalOrderSortedByPath`(正準順)。
- それ以外(フォルダ・書庫・PDF・EPUB が混ざる)なら**先頭の1件だけ**。ただし、ウインドウへのドロップ・「開く…」パネル・
  ファイルブラウザ(`BookOpening.open(urls:)`)と Dock・Finder(`application(_:open:)`)・「新規ウインドウで開く…」は、その前に
  **下調べする**(2026-09-27、`DroppedBooks`。ホームの操作の統一):
  - 複数なら、本だけを自然順に並べて(棚のフォルダは中の本に展開、中間フォルダは奥の最初の本)先頭を開き、残りを
    `BookSequence` に載せて「次の本・前の本」でたどる(コレクション・スマートライブラリから開いたときと同じ。下の「隣の本」)。
    画像 1 枚・空のフォルダ・対応しないファイルは並びに入れず、数を知らせる(`AppState.postViewerNotice`。「新規ウインドウで
    開く…」だけは知らせない ―― 開く先のウインドウが後から決まるため)。以前は先頭の 1 件だけを開き、残りを黙って捨てていた。
  - 1 件で、開けないもの(空のフォルダ・本を含まないフォルダ・対応しないファイル)なら開かずに知らせる(ドロップ・パネル・
    ファイルブラウザ・Dock・Finder・「新規ウインドウで開く…」)。以前は読み込みでエラーになり、**表示中の本まで閉じていた**。
    「新規ウインドウで開く…」(と本の窓に焦点が無いときの ⌘O)は Dock・Finder と同じ `ExternalOpenPreparation.prepare` を通し、開けるものが
    無ければ**窓を作らずに**手前の窓(無ければアラート)へ知らせる(2026-10-04 の監査 O-6。以前は本が 1 冊も見つからないと下調べ前の要求の
    まま新しい窓を作り、そこでエラーを出していた)。開くか・知らせる文は `ExternalOpenPreparation.prepareForNewWindow` が決める(テストが
    メニューの通る道で確かめられるように。レビュー R6-6)。読めないフォルダ(許可が無い)は
    「分からない」として従来どおり開きに行く(アクセスを求める導線がその先にある)。
  - **Dock・Finder からの「開く」は何回かに分かれて届く**(2026-09-27、実測)。LaunchServices は書類の種類ごとに別の
    `application(_:open:)` で届ける(書庫 3 冊とテキスト 1 つなら 2 回。間隔はコールド起動で約 50ms、起動済みで約 320ms)。
    最初の回から 1 秒のあいだに届いた回は 1 つにまとめ直し(`AppDelegate.externalOpenGroup`)、先の回をもう開いていれば同じ
    ウインドウで開き直す(起動のときも待たずに始める)。本の無い回が先に届いてホームを見せていたら、続きの回の本は新しいウインドウで
    開き、そのホームは閉じる。以前は回ごとに別の「開く」として扱い、起動時に
    ホームと本のウインドウが 2 枚残ったり、先の回の本が後の回に置き換えられたりした。下調べは `ExternalOpenPreparation`。
    **先の回をシークレットウインドウへ回したときは、その本と一緒に回した並びの本を控えて(`routedPrivatelyPaths` ←
    `ExternalOpenPreparation.routedPaths(of:)`。並びの本はレビューの R6-3)まとめ直しから除き、残りをふつうの「開く」として
    開く**(2026-10-04 の監査 O-9)。以前は回した元の窓(本を出していない)を「先の回を開いたウインドウ」と控え、まとめ直した並びを
    そこで開き直してまた回していたので、一緒に渡したノーマルの本がどこにも開かれず並びにも残らなかった(実測)。
    **1 つの回(またはまとめ直した回)の並びにシークレットフォルダの本とそれ以外が混ざっていたら、分けて開く**(2026-10-05 の実機確認。
    `ExternalOpenPreparation.splitBySecrecy`、`FileSystem` の上で下調べと一緒に)。「常にシークレットウインドウで開く」が回す場合だけ、シークレットの
    本だけの並びを先に回し(`runExternalOpen`)、残りの並びをふつうに開く。上の O-9 / R6-3 の直しは「種類ごとに分かれて届く」ことを前提に
    していたが、フォルダの本 2 冊と cbz 1 冊を一度に渡すと先の回の下調べが終わる前に次の回が届いて先の回を取り消し、まとめ直した 3 冊の
    並びの先頭がシークレットの本だったので並びごと回され、ふつうの本はシークレットウインドウの「次の本へ」の先にしか無かった。回した側の
    「開く」は今ある窓の開く意図を進める(`BookOpening.open` が回す手前の `noteOpenRequest` で進める)ので、**残りの意図は回し終えた後に取る** ―― 回すのも残りも
    `MenuBarMenuGate` を通して届いた順に走らせ、残りは番人を抜けた時点で `beginOpenIntentForAnyWindow()` を取る(頼まれた時点の意図を
    使うと、回した側の「開く」に負けて照合で捨てられる)。回さない(設定が OFF・回し先が無い)なら分けずに 1 つの要求のまま開く。
    テスト `HomeInteractionTests.externalOpenSplitsAMixedSequenceBySecrecy`(分け方だけ。窓の配線は実機)。
  - **待ってから本を開く入口は「開く意図」で照合し、後から頼んだ方が勝つ**(2026-10-04 の監査 O-7・SP-10、レビューの R6-1。
    `BookOpening.Intent`)。待ち始めるときに `beginOpenIntent()` で意図を進め、待った後に `isStillWanted(_:)` で照合し、開くときは
    `open(request:intent:)` へ渡す(`open` も照合する)。その場で頼まれた `open(request:)`・利用者の中止(`cancelOpen()`)も意図を
    進める。読み込みの失敗・棚の本を別の窓へ譲る(`abandonLoad`)・`closeBook()`(スライドショーの末尾・書き出しの後の動作でも
    呼ばれる)は進めない。照合に落ちた結果は、利用者が後から別の本を頼んだので**鳴らさず知らせない**。
    - 開く先の窓が待った後で決まる入口(ブックマーク・レイアウトの編集ウインドウ・Finder から開いた本)は
      `beginOpenIntentForAnyWindow()`(番号はアプリ全体の 1 本の時計)で取り、決まった窓で照合する。待っていた結果を
      開くときは意図の番号を引き継ぐ(新しい番号にすると、別の窓の意図として待っている入口まで捨てる)。焦点の無いメニューの
      「最近使った項目」は開く先の窓を押した時点で決めるので、その窓の `beginOpenIntent()`(置き換えるときだけ。レビューの RC-7 で
      記述を実装に合わせた)。
    - 窓を作った要求は、窓を作ると頼んだ時点で時計から番号を取り(`BookOpening.noteWindowCreatingRequest`。窓を作る所 ――
      `BookWindowOpener.presentNewWindow` ―― が `openWindow` の直前に呼ぶ)、作られた窓が最初の要求を
      開くときに引き取る(開いた回数は数えない)。それより前に取られた窓をまたぐ意図はその窓では通らない(レビューの RC-2。以前は
      新しい窓の番号が 0 のままで、編集ウインドウの「開く」が NAS の本を待つ間に作った本 B の窓で照合に通り、B が置き換わった)。
      窓が出た時点で新しく振らないのは、頼んだ後・窓が出る前に取られた意図(Finder から続けて届いた回)まで捨てさせないため。
      通り抜けの入れ替え先の控え(docs/06)は窓が開いた後に取るので外れない。控えは 60 秒で捨てる(2026-10-05 の監査 A2-3。窓が作られ
      なかった ―― 同じ値の窓を前へ出しただけ ―― ・出る前に閉じられたときは引き取られず、要求の値ごと積もった)。
    - 何も頼まれていない入口(サイドパネルのフォルダブラウザの通り抜けで画像を映す・起動時に前回の本を開き直す・スライドショーの
      末尾や書き出しの後の動作(設定どおりに動くとき)で次の本へ進む ―― `openSibling(after:claimsOpenIntent: false)`)は
      `openIntentWithoutClaiming()` で控えるだけ(先に頼まれた本を捨てさせない。控えた後にその窓で頼まれた・開いたら降りる)。
    - 新しいタブ・ウインドウへ開く入口は、その窓の本と競わないので意図を進めず照合もしない。待つ仕事を持つ入口でも、ほかの
      「開く」で取り消さない(編集ウインドウの `PendingBookOpens`: 置き換える「開く」同士は後が勝ち、新しいタブ・ウインドウへの
      「開く」は 1 件ずつ持って、ウインドウを閉じたときだけ取り消す。レビューの RC-3 ―― 1 つの箱で持つと、続けて 2 冊を新しい
      タブで開いたとき先の 1 冊が黙って開かれなかった)。
    - ファイルブラウザのリンクの先が画像フォルダなら、リンクを解き始めたときの意図を引き継いで照合する(新しく取らない。レビューの
      RC-1)。書き出しの後の「毎回確認」のシートで選んだ「次の本へ」は、利用者がその場で頼んだものなので意図を進める(RC-5)。
    - 以前は `openRequestToken`(`open(request:)` と `cancelOpen()` で進む)を控えて照合していた。待ち始めても何も進めないので、
      待つ入口が 2 つ重なると先に終わった方が開き、後から頼んだ方が黙って捨てられた(眠っている NAS の本をドロップ → 下調べの間に
      コレクションの本を押す → ドロップの本が出る)。照合の無い入口(ファイルブラウザの画像フォルダ・リンク、サイドパネルの
      通り抜け、編集ウインドウの「開く」)もあった。下調べは `FileSystem` の上(`Task.detached` をやめた)。次/前の本は表示中の本も見る。
      照合・中止・機能の OFF は `BookOpening.waitToOpen` が待った後に 1 か所で見る(2026-12-20)。
  - **本を渡されて起動したときの主ウインドウには本を開かない**(`AppDelegate.isLaunchingToOpenDocuments`)。そのウインドウは
    SwiftUI が起動の「開く」を受けて作ったもので、起動から 0.3 秒ほど経ってからそこへ本を開くと、以後タイトルが一切変わらなく
    なることがある(`.navigationTitle` の値は変わっても NSWindow へ届かない。6 回中 5 回。ふつうに起動した主ウインドウ・起動済みの
    ウインドウでは起きない)。新しい本のウインドウで開き、空の主ウインドウは、新しいウインドウが見えたら閉じる。
- `recordsInHistory`: フォルダブラウザで「通り抜けただけのフォルダ」を履歴に残さないための旗。
- ランダムな値を含まない(同じ入力から同じ request ができる。`WindowGroup(for:)` の値として
  使うため)。

## BookOpening.open(request:) の流れ

1. 進行中の読み込みがあれば `openToken` を進めて結果を捨てる(`cancelOpen` も同じ)。
2. 前の本の `securityScopedBookURLs` を閉じ、新しい URL を開く。開けなければ
   `ensureAccess`(フォルダのアクセス権を求めるパネル)へ。
3. フォルダなら `BookOpening.open` で**実際に開く1冊**へ解決する
   (下記「棚のフォルダ」)。セキュリティスコープは要求どおりフォルダのほうで開いてあるので、
   中のファイルへはそのまま到達できる。
4. `loadingProgress` を立てて `BookLoader.load(from:)` を待つ。`BookLoadingOverlay` は 0.4 秒(`WaitIndicator.delay`)
   待ってから出る(普通の本は一瞬で開くので、無条件に出すと点滅する)。走査は `FileSystem` の上(2026-10-06 まで `Task.detached`。
   応答しない共有で協調スレッドプールを塞いだ)。中止は FileSystem が中の `Cancellation` へ橋渡しし、走査は区切りごとに
   `BookLoader.checkLoadCancellation()` で見る(借りたスレッドでは `Task.isCancelled` が常に false)。

**開く前の確かめも同じ札で覆う**(2026-10-06 の応答性の点検 R2。[.claude/plans/responsiveness-audit-2026-10-06.md](../.claude/plans/responsiveness-audit-2026-10-06.md))。
`loadingProgress` が立つ前の待ち ―― 次の本/前の本の探索(`BookOpening.openSibling`)、ドロップ・「開く…」の下調べ(`open(urls:)`)、
履歴(`RecentFilesStore.resolveForOpening`)・コレクション・サイドパネルのライブラリ・スマートライブラリの確かめ、「新規ウインドウで開く…」の
下調べ(`BookWindowOpener.openPrepared`)、起動時の前回の本の確かめ ――
は、`BookOpening.waitToOpen(in:_:intent:isEnabled:_:)`(「本を開く」の中では `beginOpenWait`〜`endOpenWait`)で `activeOpenWaits` に印を立て、`ContentView` は
`loadingProgress ?? (isWaitingToOpen ? 空の進捗 : nil)` を札へ渡す。以前は入口ごとに 0〜45 秒、何も出なかった(回転表示があるのは
コレクションの本だけだった。2026-12-20 にコレクションとサイドパネルのライブラリもこの札に揃えた ―― 回転表示には取りやめる手段が無かった)。
記録している本を探して渡す入口(コレクション・スマートライブラリ・サイドパネルのツリー・履歴・開いている本を示す所・ブックマークとレイアウトの編集・
メタデータの編集)は、どれも `BookOpening.locate` を通る(2027-01-01。履歴は `resolveForOpening` がその上で行を片付ける)。`.userOpen` で探し、待ちは
`waitToOpen` に任せる。ブックマークの無い本は、覆うフォルダの許可の解決を待ってから見る。場所を示すだけの操作(`.revealing`)は、場所を読めない本を
記録したパスで示す。確かめの本体は `StoredBookLocator.check`(何冊でも。応答しない場所の本は「応答しない」と答える → [03「応答しないかもしれない場所の読み取り」](03-architecture.md#応答しないかもしれない場所の読み取り))、開けない理由は `BookOpenFailure`(ボリュームが無い・ゴミ箱の中・無い・
場所を読めない・応答しない)で、どの入口も同じ文で言う(出し方 ―― ダイアログ・トースト・シート ―― は画面ごと)。決まり:
- 印は**次の周回で**下ろす(`endOpenWait`)。確かめの後に `open(request:)` が `loadingProgress` を立てるので、札は途切れず、400ms も
  測り直さない(以前は確かめの後にさらに 400ms 待ってから出た)。
- この窓の本を置き換える入口は `Intent` を渡す。**後から別の本が頼まれた(意図が進んだ)ら、待ちの途中でも印を下ろす**
  (`dropSupersededOpenWaits`)―― 古い確かめの札が後から開いた本の上に残らない。
- 札の「中止」(`cancelOpen`)は、走っている確かめを取り消し(2026-12-30。確かめは `waitToOpen` が持つ)、印をすべて下ろし、`openWaitsCancelledThrough` で新しいタブ・ウインドウへ開く確かめの結果も捨てさせる
  (置き換える入口は開く意図で捨てる)。窓が閉じた(`appState` が無い)ときは打ち切らない ―― 新しいタブで開く頼みは以前どおり開く。
- 札の文言は `BookOpening.Wait.Purpose`: 開く(既定)/場所を確かめるだけ(スマートライブラリ・コレクション・履歴・開いている本の「Finder に表示」など。「本を探して
  います…」)/コレクションへ足す(ホームへのドロップ。「本を追加しています…」)。
- 札の時限は `Task.after`(中身は `DispatchQueue.main.asyncAfter`。`Task.sleep` はプールが塞がると発火しない ―― 待ちが長いのはまさにその場面)。
- 窓に属さない編集ウインドウ(ブックマーク・レイアウト、メタデータ)は `PendingBookOpens.isShowingWait` で「本を探しています…」を出し、
  期限切れは理由を出す(以前はビープだけ)。
5. 成功したら `reconcileBookIDIfMoved(book:)` を `BookmarkStore` /
   `LayoutStore` / `BookMetadataStore` / `CollectionStore` の4つで呼ぶ(同一ボリューム内の
   移動・リネームに inode で追従。コレクションはファイル名の表示もここで追従する。
   → [06](06-persistence.md#移動リネームへの追従))。
6. 履歴(`RecentFilesStore.record`)と `LastActiveBookStore.record`。記録するのは
   **`book.sourceURL`**(=解決後の1冊)で、要求された URL ではない。シークレットウインドウと
   その場限りの本では行わない。
7. `currentBook` を差し替える → `ContentView` が `ViewerView` を作り直す。
8. `reloadSiblingBooks()`(「次の本へ/前の本へ」の一覧を `SiblingFinder` で作り直す)。

## 棚のフォルダ ―― 開くのは先頭の1冊

ユーザー報告(2026-09-06): 書庫・PDF・EPUB が並んだフォルダをドロップすると、中の全ファイルを
走査して1冊にまとめるため表示が遅く、履歴にもフォルダのほうが残る。期待は「先頭の本を直接
ドロップしたのと同じ動作」。`ShelfFolderResolver` が、開く直前にフォルダを1冊へ解決します
(判定に使うのはフォルダの一覧だけで、中の書庫・PDF は開きません)。

| フォルダの中身 | 開くもの |
|---|---|
| 直下に画像がある | そのフォルダ全体で1冊(従来どおり。中の書庫・PDF・EPUB のページも含む) |
| 本のファイルが無く、画像フォルダだけが並ぶ | そのフォルダ全体で1冊(章ごとに画像を分けた本) |
| 直下に書庫・PDF・EPUB がある(棚) | 並び順の先頭の1冊。**画像フォルダも1冊として競う** |
| 本を直接持たない中間フォルダだけ | 1段ずつ降りて、最初に見つかった本(深さ上限8) |

「本」の定義(開ける形式のファイル、または上の表の 1 行目・2 行目のフォルダ ―― `ShelfFolderResolver.isBookEntry`)と
並び順(`SiblingBookOrder`)は、棚に並ぶ本(`role`。コレクションへの追加・自動登録フォルダ)・`SiblingFinder`(次の本・前の本)・
スマートライブラリの走査(`SmartLibraryScanner`)で共有します ―― 棚を開く → 「次の本へ」で2冊目、という並びが
サイドパネルの見た目と一致します。2026-09-22 の監査までは、章ごとに画像を分けた本(2 行目)を棚・次の本が数えず、
スマートライブラリは章を 1 冊ずつ、画像フォルダの本の中の書庫も別の本として並べていました。
パッケージ(`.app`・`.rtfd` など)は本でも棚でもありません(一覧に出さず、中へ降りず、フォルダの本の読み込みでも中を読まない)。
棚の先頭が画像の本ではない EPUB(小説など)なら、同じ棚の次の本へ進みます(`BookOpening.open`)。次の本・前の本(一覧の並びを含む)でも
同じ向きへ飛ばして次を試します(2026-10-04 の監査 O-1・決定 2 の (c)。以前は棚を開いたときに限っていて、次の本が小説の EPUB だと
そこで止まった ―― 下の「隣の本」)。

## BookLoader ―― 形式ごとの分岐

`BookLoader.load(from:progress:)` の走査は `FileSystem` の上で動きます(走査と展開は遅い。2026-10-06 までは `Task.detached`)。

| 入力 | 処理 | ページ順の由来 |
|---|---|---|
| フォルダ | `BookLoader.load` → `collectPages(inFolder:)` を再帰。中に書庫・PDF・EPUB があれば中まで辿る | `.fileName`(正準順) |
| zip/cbz/rar/cbr/7z/cb7 | `BookLoader.load` → `makeArchiveReader` → `collectPages(at:)`。中の書庫・PDF・EPUB も再帰 | `.fileName` |
| PDF | `BookLoader.load`(`CGPDFDocument`)。ページ数ぶんの `PageRef` | `.document` |
| EPUB | `BookLoader.load`(`EpubStructureResolver`)。spine の順に画像を解決 | `.document` |
| 画像ファイル群 | `load(imageFiles:)` | `.fileName` |

**中の書庫・PDF・EPUB・子フォルダのどれかを読めなければ、読めた分のページで開き、`MangaBook.isIncomplete` を付けます**(2026-12-29)。
以前は黙って飛ばすだけで、使う側には「ページの少ない本」と区別が付かず、NAS の瞬断の間に開いただけで、読めなかった章の
ブックマークと読書位置が消え、欠けたままの書き出しが成功になり、欠けた一覧が構造キャッシュに残りました。欠けた本では:

- 開いたときに、表示していないページがあると知らせる。
- 書き出しは失敗にする([08](08-export-and-import.md))。
- ページ一覧を控えない。読めないままの本は、開くたびに読み直す。
- 差し替えとみなさない([06](06-persistence.md)「指紋と差し替え検知」)。
- 保存データの読み込みでは、読み込めない本と同じに扱う([08](08-export-and-import.md))。
- ページの並びを保存しない([07](07-page-order-layout-bookmarks.md)「編集ウインドウ」)。

ほかは特別に扱いません(レイアウト・目次・表紙は、読めたページで作ります)。

**`pageOrderSource` は `MangaBook` を作り直すとき必ず引き継いでください。** `.document` の本
(PDF/EPUB)を名前順に並べ替えてはいけません。`origin` も同様で、落とすとその場限りの本が
通常の本と誤認され、右クリックの「本の書き出し」が有効になって1ページだけのファイルが黙って
できます(`ViewerViewModel.init` のコメント)。

書庫の展開サイズには上限があります(コミット `f2a635f`。細工されたファイルでのクラッシュ防止。
`ArchiveReading.data(at:limit:)` / `dataPrefix`)。

## ページの識別子

`PageRef` は次の2つの文字列を持ちます。**どちらも決して変えてはいけません。**

- `id` = `"\(idPrefix)#\(path)"`: ビューの識別に使う。
- `sortKey` = `"\(prefix)/\(path)"`: **DB の `pageKey`** に使う(ブックマーク・レイアウト・
  読書位置と、開くページの指定 `BookOpenRequest.initialPagePath` がこの文字列でページを指す)。フォルダの本ならファイルの絶対パス、書庫なら
  エントリのパス(入れ子は親のパスを `/` で連結)、PDF/EPUB はゼロ埋めの連番(`%06d`。
  `BookLoader.documentPageSortKey`)。

`id` と `sortKey` で区切り文字が違うのは、書庫の中に `a.zip` というファイルと `a.zip/` という
フォルダが同居するような本で、`sortKey` が偶然一致しうるためです(`id` は衝突しない)。
`sortKey` をキーにする辞書は `uniquingKeysWith` で「最初の1件を採る」形にしてあります。

`PageSource`(`.file(URL)` / `.archive(locator, path)` / `.pdf(URL, pageIndex)` / EPUB)と
`PageLocation`(本の直下からの相対パス。表示用)も `PageRef` から引けます。

## MangaBook

| プロパティ | 意味 |
|---|---|
| `id` | bookID。**パス文字列そのもの**(`sourceURL.path`)。DB のすべての本ごとのデータの鍵。StackNest から渡された本だけは、参照が持つ本の同一性の鍵 |
| `title` / `displayName(locale:)` | 表示名。画像群の本だけ「(N images)」を添える |
| `sourceURL` | 実体。画像群の本では先頭1枚の画像 |
| `pages` | `var`。除外・並べ替えの反映で差し替える |
| `pageOrderSource` | `.fileName` / `.document` |
| `sourceLayoutHint` | EPUB/PDF が持つ読み方向・見開き強制(`SourceLayoutHint`)。ComicInfo からも作る |
| `isIncomplete` | 中の書庫・PDF・EPUB・子フォルダのどれかを読めず、ページが欠けている(「BookLoader ―― 形式ごとの分岐」) |
| `sourceFileName` | ファイルの本の名前。フォルダの本は nil(`.pdf` で終わる名前のフォルダを PDF と取り違えない)。種類を名前で決める所はこれを通す |
| `origin` | `.fileSystem` / `.imageFiles` |
| `isTransient` | 画像群の本。DB へ書かない |
| `leavesNoRecord` | 記録を残さない本か(画像群の本・一時コピー・シークレットフォルダの本・同一性の鍵の無い StackNest の本) |
| `stackNestReference` | StackNest から渡された本の参照(ふつうの本は nil) |
| `entersHistory` | 履歴に載せる本か(ファイルの本と、開き直しの券が付いた StackNest の本。2026-12-30。[10](10-sandbox-and-security.md#stacknest-の本と通信)) |
| `isIdentifiedBySourceURL` | 「同じ本を開いているウインドウ」の判定に使えるか(画像群の本は不可) |

## 書庫の読み取り(ArchiveReading)

```swift
protocol ArchiveReading {
    func listFilePaths() throws -> [String]
    func data(at path: String) throws -> Data
    func dataPrefix(at path: String, maxByteCount: Int) throws -> Data
    func data(at path: String, limit: Int64) throws -> Data   // 展開の上限つき
    func entryDates(at path: String) -> (created: Date?, modified: Date?)   // 「情報を見る」用
    func entryUncompressedSize(at path: String) -> Int64?
    var residentDecompressionBufferBytes: Int { get }
    func entriesInArchiveOrder() throws -> [ArchiveEntryDescriptor]   // 書庫の中の順(全件を順に読むとき)
    var listsAllEntries: Bool { get }   // 上の一覧が最後まで並んでいるか(zip だけ偽になりうる。展開は偽なら断る → 15 章)
    func readEntry(at path: String, _ body: (Data) throws -> Void) throws
}
```

- zip は `CentralDirectoryZipReader`(ローカル・ネットワーク上・入れ子のどれも。下の「ネットワークボリューム上の書庫」)、
  `RarArchiveReader`(Unrar.swift フォーク)、`SevenZipArchiveReader`(SevenZip.swift フォーク)。`ArchiveKind` と
  `makeArchiveReader(url:)` / `makeArchiveReader(kind:data:)` で作る。
  - **ローカルの zip も 2026-10-25 から `CentralDirectoryZipReader`**(ハング・クラッシュの監査 #1・#6)。ZIPFoundation 0.9.20 の
    `Archive` は、終端レコード(EOCD)の無いファイル(中身が RAR の .cbz・途中までのコピー)でファイル全体を末尾から 1 バイトずつ
    遡り(100MB で約 100 秒、中止も効かない ―― フォルダをアイコン表示するだけでサムネイル作りから届いた)、ZIP64 の位置・大きさに
    2^63 以上を書いた書庫で `off_t(…)` / `Int64(…)` が trap した。答えは ZIPFoundation と一致させてあり(`NetworkVolumeReadingTests`)、
    違いは型コメントの 2 つ(途中のローカルヘッダーだけが壊れた書庫はページが増えて読めないページになる・末尾に 64KB を超える
    ゴミが付いた zip は開けない)。`ZipArchiveReader`(ZIPFoundation)は突き合わせの基準としてテストからだけ使う。
  - ZIPFoundation 0.9.21(2026-12-21 に更新)に合わせて、ZIP64 の拡張欄の値は「32 ビットの欄が 0xFFFFFFFF のとき」使い、ZIP64 の終わりの
    レコードは「展開に要る版」を見ずに読む(上流の #378)。0.9.20 までの「値が 0 でなければ使う」では、先頭のエントリ(位置 0)を ZIP64 の欄で
    書いた書庫の一覧が止まっていた。それまで開けていた書庫の答えは変わらない(変わるのは 0xFFFFFFFF をそのまま使って読めなかった項目だけ)。
  - rar の取り出しはフォークの `extract(_:) -> Data` を使わない(申告の大きさで先に確保するので、大きさ「不明」の項目 ―― `rar a -si`
    ―― で落ちた)。`dataPrefix` も持つ(以前は全体読み)。申告が Int64 を超える項目は読まずに断る(フォークの `Progress` が trap する)。
- `imageExtensions`(Info.plist と一致させる)、`archiveExtensions`、`isExcludedArchiveEntry`。
  後者は 2 つの判定の OR で、書庫のエントリを数え上げる側(`BookLoader.collectPages`)と
  本の中身ブラウザ(`BookInternalBrowsing`)が**必ず同じものを使う**(片方だけに足すと、
  ページには無いものが一覧にだけ並ぶ)。
  - `isAppleDoubleEntry`: `__MACOSX/` と `._*` を除く(除かないと `._001.jpg` がページになる)。
  - `isHiddenArchiveEntry`: パスの要素のどれかが `.` で始まるものを除く。フォルダの本は
    `FileManager` の列挙を `.skipsHiddenFiles` 付きで呼んでおり、隠しファイルも隠しフォルダの
    中身も(そこへ降りていかないので)最初から見えない。同じ中身を書庫に固めた途端に
    `.hidden/001.jpg` がページになるのは非対称なので、書庫の側でも揃える。書庫のエントリには
    隠し属性に当たるものが実質無く(zip の DOS 属性は読んでいない)、判定できるのは名前だけ。
  - どちらも「ユーザーが自分で開いたもの」には効かない。隠しフォルダや隠しファイルそのものを
    ドロップ / ダイアログで開いた場合は普通に開く(列挙が外すのは中身だけ)。
- reader は `Sendable` ではない。`PageLoader` の中でだけ触る。

### ネットワークボリューム上の書庫(読み込み層、2026-09-24)

ネットワーク越しのボリューム(マウントの `MNT_LOCAL` が立っていない。`NetworkVolumeReading`)にある書庫と PDF は、
`makeArchiveReader(kind:url:)` / `openPDFDocument(at:)` が**読み込み層 `StagedFileSource` を通して**読みます。ローカル・外付けの
ディスクは従来どおり各ライブラリが直接開きます。検討・実測・経緯は [.claude/plans/network-volume-study.md](../.claude/plans/network-volume-study.md)。

- **なぜ**: ネットワーク越しの読みは 1 回ごとに往復を待つ。ZIPFoundation の一覧はエントリごとにローカルヘッダーを読み、unrar は
  ファイルごとのヘッダーを 2 回の素の `read()` で読むので、200 ページの本で数百〜数千回の往復になっていた(1 往復 5ms の模擬で、
  cbz の最初の見開きまで 10.5 秒)。リースを出す実物の NAS では、1.71 でも**アイコン表示でサムネイルを作った後の本だけ**は速く開いた
  (サムネイル作りが一覧を読み、それが Mac 側のキャッシュに残る)。Finder やリスト表示から開く本には下読みが無く、1.71 で約 2 秒、
  読み込み層で 0.4〜0.65 秒([.claude/plans/network-volume-study.md](../.claude/plans/network-volume-study.md) §10.5)。
- **読み込み層**: ファイルを 64KB のブロックに分けて手元の一時ファイル(`TemporaryFileStore` のセッションのディレクトリ)へ写す。
  足りない部分は連続する並びごとに 1 回の大きな読みで取り寄せ、順読みには読んだ量に応じて先読みし(上限 4MB)、本をめくる画面
  (ビューア・ブックマークとレイアウトの編集)で開いた本は、手が空いたら残りを裏で順に取り寄せる(`PageLoader(stagesWholeFile: true)`)。
  全部揃えばネットワーク上のファイルは閉じる。
  - **裏の取り寄せは頼み(`StagedFillLease`)を持っている間だけ**(2026-09-27 の監査)。reader・PDF の提供役が頼みを出所として持ち、
    手放すと次の区切り(2MB)で止まる。以前は PageLoader が常に頼み、止める人もいなかったので、コレクションの表紙・ファイルブラウザの
    表紙ページのサムネイルを 1 枚作るたびに本を丸ごと取り寄せ、閉じた後も登録簿の猶予の間は取り寄せ続けていた。書き出しは全ページを
    順に読むので、要るぶんの取り寄せ(先読みつき)で足りる。
  - 一時ファイルの置き場所の空きが 1GB を切ったら裏の取り寄せをやめる。手元へ書けなかった読みは、ネットワークから読んだバイト列を
    そのまま返す(空きが尽きてもページは読める)。
  - 登録簿はネットワーク上のファイルを**ロックの外で**開く(応答しない共有のファイルを開くと約 30 秒戻らず、ロックを持ったままだと
    ほかの共有の本の読みまで待たされた)。
  **読み終えた写しは残さない**(利用者の判断 2026-09-24)。同じファイルは登録簿(`StagedFileRegistry`)で共有し、使われなくなってから
  30 秒・直近 4 本までは残す(BookLoader → PageLoader の受け渡しのため。記述子を溜めないよう本数に上限)。
- **形式ごと**: zip・cbz・epub は自前の `CentralDirectoryZipReader`(一覧を中央ディレクトリだけから作る。ZIPFoundation と答えを一致させて
  あり、意図した違いは 2 つ ―― 型コメント)。rar・7z はフォークの「呼び出し側の関数から読む」入口([11](11-forked-dependencies.md))。
  PDF は `CGDataProvider` の直接読み出しで(`CGPDFDocument(url)` は mmap する)。
  - zip の 2 つ目の違い(2026-09-27 の監査): **EOCD を探すのは末尾から 22+65535 バイト(コメントの最大長)まで**。ZIPFoundation と同じく
    上限なしで探していたときは、zip ではないファイル(中身が RAR の .cbz・途中までコピーされた zip)1 本ごとにファイル全体を取り寄せ、
    窓を前へ連結し続けてメモリに載せていた(254MB で最大フットプリント約 15GB。アイコン表示のサムネイル作りだけで起きた)。末尾に
    64KB を超えるゴミの付いた zip だけは、ローカルでは開けてネットワーク上では開けない。
  - 書庫の中の値(位置・大きさ。ZIP64 の拡張欄は任意の 64 ビット値)は、足し算・変換があふれない形で扱う(細工・破損した書庫で
    trap していた。2026-09-27)。
  - **rar は読み取りの失敗を覚えて投げ直す**(`RarArchiveReader.ReadFailureLog`、2026-09-27)。unrar は DLL として組むと読み取りの失敗を
    「書庫がそこで終わった」として扱うので、ネットワークの瞬断でページの少ない本として開き、「中身が差し替わった本」と判断されて読書位置と
    残りのページのブックマークが消え、短い一覧が構造キャッシュにも残っていた。7z はフォークが失敗を読み取りのエラーとして返す。
- **ページのキーは変わらない**。読み込み層は reader の中の話で、`ArchiveLocator` はネットワーク上のパスのまま。
- 隠し設定 `qooViewer.pref.networkVolumeStagedReading = false` で従来の読み方に戻せる(逃げ道)。テストは作業フォルダを
  `NetworkVolumeReading.treatAsRemoteForTesting` で「ネットワーク上」に見立てる(`NetworkVolumeReadingTests`、`FixtureArchive.Input.staged`)。
- フォルダの本(ページが別々のファイル)は対象外。ページの寸法を `CGImageSourceCreateWithURL`(mmap しうる)で読むのは残っている。

### zip のファイル名の文字コード

古い日本語 Windows/Mac の zip は UTF-8 フラグが無く、ZIPFoundation は codepage437 として読んで
文字化けします。`EntryNameDecoder` は、化けていそうなパスを codepage437 で元のバイト列に戻し、
**書庫全体を連結して1回**だけ Foundation の `NSString.stringEncoding(for:...)` に判定させます
(1件ずつだと短い名前で外れる: 60 件中 46 件しか戻せなかった)。判定結果はアルゴリズム非公開で
OS 更新で変わりうるので、「そのエンコーディングで実際に読めるか」を検証し、読めなければ
決め打ちの候補順、最後は補正なしへ落とします。UTF-8 はバイト列で厳密に検証できるので
エントリ単位で先に拾います。限界: 1つの書庫に CP932 と CP949 が混在すると一方に倒れる。

**推定より先に、Info-ZIP Unicode Path 拡張欄(0x7075、APPNOTE 4.6.9)を見ます**(2026-11-13、`CentralDirectoryZipReader`)。
UTF-8 フラグの無いエントリにこの欄があり、版が 1 で、欄の CRC-32 が元のファイル名のバイト列と一致すれば、欄の UTF-8 名を
そのまま使い、そのエントリは推定の標本からも外します(WinRAR などがレガシーな名前に添える欄)。きっかけは、CP932 の書庫で
日本語が全エントリ共通のフォルダ名(カタカナ 7 文字)だけ、残りが英数字だった本です。Foundation の判定は全件 Windows-1254
(トルコ語)を返し、1 バイトの文字コードはどのバイト列も「読めて」しまうので検証も通って、全ページの名前が化けました。
欄の名前は正しかったのに読んでいなかったのが原因です。ZIPFoundation はこの欄を読まないので、基準の `ZipArchiveReader` とは
ここだけ答えが違います(型コメントの「違い」の 3 つ目)。欄の無い書庫の推定の弱さ(1 バイトの文字コードへの外れ)は残っています。
ページのキーはパスなので、欄を持つ書庫を以前に開いていれば鍵が変わります(構造キャッシュは `BookPageListCache` の版 5 で捨てる)。

以前使っていた UniversalCharsetDetection を捨てた経緯は [11](11-forked-dependencies.md#削除した依存-universalcharsetdetection)。

### rar のファイル名

Unicode 名を持たない古い RAR4 は文字化けします。unrar ライブラリが読んだ時点で UTF-8 として
解釈してしまい、生のバイト列に触れないためです。ライブラリの外側では対処できません。

## 入れ子の書庫

書庫の中の書庫、フォルダの中に並んだ書庫は、どの深さでも1冊の本の一部として辿ります。

- **`ArchiveLocator`** = `rootURL` + `nestedPath`(親から順のエントリパスの列)。ページの
  `PageSource.archive` が持つ座標。
- **`NestedArchiveResolver`**: 座標から reader を得る係。親 reader から中の書庫のバイト列を
  取り出し、`Limits.standard(inMemoryBytes:)` の予算に収まればメモリのまま(`makeArchiveReader(kind:data:)`。
  3形式とも可)、超えれば一時ファイルへ書き出して開く。開いた書庫は LRU(`maxOpenReaders` = 8)
  で保持し、メモリ予算・一時ファイル予算(max(256MB, 予算×2))・単一ファイル上限(4GB)を超えたら
  古いものから捨てる。**スレッド安全性を持たせない代わりに所有者ごとに1インスタンス**
  (`PageLoader` 用と `BookContentsBrowserState` 用は別)。
- `openTransient`: `BookLoader` の走査中と、サイドパネルの中身ブラウザが踏み込むときは
  LRU に載せない(履歴が寿命を持つ)。
- `materializeToIndependentFile`: 「新しい本として開く」ために独立したコピーを書き出す
  (LRU の追い出しに寿命を握られないため)。削除は呼び出し側が持つ ―― 書き出した `BookContentsBrowserState` は開く側へ渡すまでだけ持ち
  (`handOffTemporaryFile`)、**その本を表示するウインドウの `AppState` が引き受ける**(`ownedTemporaryCopies`。表示中の本・直前の本・読み込み中の本の
  どれでもなくなったら消し、ウインドウを閉じたら残りも消す)。2026-10-04 の監査 SP-4(実測)まではブラウザが持ち続け、本が替わった直後に
  古い本のブラウザが解放されて消したので、開いたばかりの本のページが真っ黒になった。一時コピーの本ではサイドパネルのフォルダブラウザを
  再アンカーしない(親はアプリの一時フォルダ)。引き受けるのは**渡したものと、ほかの窓が持っているものだけ**で、消すのは最後の持ち主が
  手放したときだけ(`TemporaryCopyRegistry` が持ち主の数を数える。2026-10-05 の監査 A7-2 ―― 以前はパスが一時フォルダの下かだけで引き受け、
  同じ一時コピーを 2 つの窓で開くと先に移った窓が消し、一時フォルダそのものを落とすと丸ごと消した)。渡されていない一時フォルダの中のものは
  どの窓も消さず、終了時(と次の起動)に `TemporaryFileStore` が片付ける。
- 本の中身ブラウザで**除外したページ**の画像の行は淡く描き、押しても鳴らすだけ(`ImageClickResult.excludedPage`。どの階層でも同じ ―― 以前は
  フォルダの本では何もせず、本そのものの書庫では本を開き直し、入れ子の書庫では一時コピーを新しい本として開いた)。「新しい本として開く」に
  なるのは、本のページでもない画像(入れ子の深さ・大きさの上限で読み込まなかった書庫の中など)だけ。
- **`TemporaryFileStore`**: 一時ファイルの置き場(`~/Library/Containers/<bundle id>/Data/tmp`
  配下、起動ごとの pid 付きディレクトリ)と後始末。`deinit` は本を開いたまま終了すると走らない
  ため(実際に 11 日ぶん・120 個・8.4GB が残っていた)、**起動時に他の pid のディレクトリを
  掃除**する。リソースモニタは「前の起動の残骸」「本を読んでいるものが無いのに入れ子の書庫が残っている」
  「読み込み層が知らないネットワークボリュームの写しが残っている」を異常として出す(`ResourceAnomaly.staleTemporaryFiles` /
  `orphanTemporaryFiles` / `orphanNetworkCopies`)。ネットワークボリュームの写し(`StagedFileSource` の `.staged`)も同じ
  ディレクトリに置く。
- 一時ファイルは `TemporaryFile`(窓口が作る一時の項目)の `deinit` が削除を持つ(最後の持ち主が手放した瞬間に消える)。

環境設定「入れ子書庫をメモリに置く上限」(既定 256MB、0 で常に一時ファイル)がこれらの予算の
唯一の入口です。上限を2つ3つ並べても意味が伝わらないので、一時ファイルの上限もここから
導いています。

## 構造キャッシュ(BookPageListCache)

`BookLoader.load` の結果(ページの `sortKey` / `displayName` / `folderPath`、および下調べで分かった
ページの寸法)を、bookID をキーにディスクへ保存します(`schemaVersion` 5、指紋は mtime+size)。
一部を読めなかった本(`MangaBook.isIncomplete`)の一覧は控えません。

使い道:

- 「ブックマーク・レイアウトの編集」の右ペインを、本体の読み込みを待たずに描く
  (`BookLayoutEditorViewModel.load` の2段構え)。
- 書き出しウインドウのカバー列の「実質的な先頭ページ」名(`resolveDefaultCoverName`)。
- 一括リネームの「表紙」ブックマークの鍵。
- ソリッド 7z の下調べを2回目以降スキップする(`pageSizes`)。
- 「ファイルに無かった」ことを覚える(`Entry.sourceProbe`、2026-09-25)。ComicInfo.xml・EPUB の目次・PDF のアウトライン・
  EPUB/PDF の書誌情報は、取り込めたときだけ DB に印が付くので、何も持たない本は開くたびに探し直していた(PDF は 2〜3 回
  開き直して解析)。指紋が同じ間だけ「無かった」を信じ、ファイルが変われば項目ごと捨てる。`BookMetadata.didImportSourceMetadata`
  を立てて代わりにしないのは、印の無い行だけが掃除の対象(`isParsedOnly`)だから。シークレットウインドウと
  `cachesPageList: false` の読み込みでは読み書きしない。**覚えるのは「読めたうえで無かった」ときだけ**で、読めなかった
  (NAS の瞬断・本を開いてすぐ閉じて PageLoader が解放された)ときは覚えない(2026-09-26 のレビューで直した。以前は読めなかった
  ことも「無い」と覚え、ファイルが変わるまで取り込みが試されなくなった)。そのために読み手が「無い」と「読めなかった」を分けて
  答える: `ComicInfoResolver.Lookup`、`EpubStructureResolver.resolveMetadataIfReadable` / `resolveTableOfContentsIfReadable`、
  `PDFStructureResolver.resolveMetadataIfReadable` / `resolveOutlineIfReadable`(nil = 読めなかった)。
- ComicInfo.xml は、本そのものが zip・rar なら PageLoader が開いている reader で読む(一覧を取り直さない)。**7z だけは actor の外で
  別の reader で読む**(2026-09-27 の監査): ソリッドなので、表示用の reader で名前順の後ろ(ブロックの末尾)にある ComicInfo.xml を
  読むと、actor の上でブロックを丸ごと伸長してページの読みを止め、伸長器が末尾へ進んで次のページが後方読みになった。

開くたびの `store` は、前と同じ中身なら書き直さない(鍵を並べて書く `.sortedKeys` なのでバイト列が揃う。更新日時は
刈り込みに使うので、古いときだけ触る ―― 文書の窓口の `touchIfStale`)。

環境設定「キャッシュ」から容量の確認と削除ができます。EPUB は `folderPath` を持たない
(古いキャッシュに残っていても読まない)。

## フォルダ・書庫の中の PDF と EPUB

ユーザー報告(2026-09-06)を受けて、**フォルダや書庫の中に置かれた PDF・EPUB も、その位置へ
中身が展開されたかのように1冊のページ一覧へ統合**します(zip/cbz・rar・7z が以前からそうなって
いたのと同じ扱い)。以前は画像と書庫しか拾わず、PDF・EPUB は読み飛ばしていました。

対象になるのは「1冊として開くフォルダ」(上記の表の1・2行目)と書庫の中です。棚のフォルダは
そもそも1冊にまとめないので、ここは通りません。

- ページ順はそのファイル自身のもの(PDF はページ番号、EPUB は spine)。`sortKey` は
  そのファイルまでの接頭辞 + ゼロ埋めの連番(`…/chapters/vol1.pdf/000003`)で、書庫の入れ子と
  同じ組み立て方。`id` は、その PDF/EPUB を単体で開いたときと同じ形。
- EPUB は zip コンテナなので、ページは `PageSource.archive`(その EPUB を指す `ArchiveLocator`)。
  書庫の中の EPUB は入れ子の書庫とまったく同じ経路(`openTransient`)で開きます。
- PDF のページは `PageSource.pdf(container:pageIndex:)`。`PDFContainer` が `.file`(ディスク上)か
  `.entry`(書庫の中)かを持ちます。`.entry` は CGPDFDocument をバイト列から作るため中身が常駐
  するので、`PageLoader` はメモリ上の PDF を3本までしか抱えません(上限は書庫内エントリと同じ
  512MB/本)。書庫の中の PDF を含む本は、構造キャッシュの高速経路(復元にページ番号が要る)から
  外れて通常の読み込みになります。
- 本そのものは依然としてフォルダ/書庫なので `pageOrderSource` は `.fileName` のまま、
  `sourceLayoutHint`(読み方向・見開き強制)も引き継ぎません。ページ単位の見開き指定
  (`PageRef.epubSpreadPosition`)だけは、その EPUB のぶんがそのまま効きます。
- サイドパネル下段の本の中身ブラウザにも並び、踏み込むとそのファイルのページ一覧
  (`BookEntryLevel.documentPages`)になります。行の `matchKey` は `BookLoader.documentPageSortKey`
  と同じ式で組み立てます(食い違うとページへ飛べません)。
- 「本の中のどこか」(`PageLocation.folderPath`)は、その PDF/EPUB ファイルまでの道順
  (`chapters/vol1.epub`)。EPUB の中のフォルダ(`OEBPS/Images/`)は従来どおり畳んで捨てます。

## PDF と EPUB

- **PDF**: 表示は `CGPDFDocument`(`PageLoader.decodedImage`、描画倍率あり)。アウトライン・
  書誌情報・`/ViewerPreferences/Direction`・`/PageLayout` は `PDFStructureResolver`(PDFKit)で
  読み、初回オープン時に取り込む。中の画像の取り出し(書き出し用)は `PDFImageExtractor`。
- **PDF のページは Finder(PDFKit)で見たとおりの向き・範囲で扱う**(2026-11-23、`PDFPageGeometry`)。発端は「一部の PDF が
  qooViewer でだけ天地逆に表示される」報告で、表示が `/Rotate`(表示するとき時計回りに何度回すか)を見ず MediaBox をそのまま
  描いていた ―― スキャンして逆さまだったページをプレビュー等で「回転」して保存すると、画像はそのままで `/Rotate 180` だけが書かれる。
  ファイルブラウザのアイコン(`BookThumbnailer.render`)だけが `/Rotate` を見ていて、アプリの中でも向きが食い違っていた。
  ページを描く・寸法を答える所(表示・サムネイル・`pageSize`・「情報を見る」・描画倍率・アイコン・PDF 書き出し)はすべて
  `PDFPageGeometry` を通す。決まりは PDFKit と突き合わせて実測したもの:
  - 範囲は **CropBox ∩ MediaBox**(ユーザー判断で Finder に揃えた。トンボ付きの印刷用 PDF では見える範囲と寸法が変わる)。
    `getBoxRect(.cropBox)` は MediaBox からはみ出した CropBox を切らずに返す(PDFKit は切る)ので、自分で重ねる。
  - `rotationAngle` は親の `/Pages` から継承した値も返すが正規化しない(-180・540 がそのまま)。90 の倍数でない値は PDFKit と同じく
    いちばん近い 90° 単位へ丸める(45 → 90、135 → 180)。90°/270° では寸法の縦横も入れ替わる(横長の判定に効く)。
  - 埋め込みの JPEG の EXIF の向きは、CoreGraphics も PDFKit も**無視して**貼られた画素のまま描く(表示はそれで正しい。書き出しは
    [08](08-export-and-import.md)「PDF のページの向き」)。
  - 扱わないもの: ページの中で画像を置く変換行列(内容ストリームの `cm`)による反転・回転。描画は CoreGraphics が反映するので
    表示は正しいが、画像を取り出す書き出しには反映されない。
  - 描き方を変えたとき: 進捗バーのサムネイルのディスクキャッシュは PDF を含む本だけ鍵に世代が入る
    (`ThumbnailDiskCache.pdfRenderingGeneration`)。コレクション表紙は保存物なので、PDF を含みうる本の表紙を起動時に一度だけ
    作り直す(`CollectionCoverExtractor.finishPreparing`。テストホストでは走らない)。
- **EPUB**: `EpubStructureResolver` が container.xml → package document → spine の順に画像を
  解決し、`page-spread-left/right` / `rendition:page-spread-center` を `PageRef.epubSpreadPosition`
  に、`page-progression-direction` / `rendition:spread` を `sourceLayoutHint` に入れる。
  目次は nav.xhtml(`toc.ncx` へのフォールバックは未対応)。書誌は dc:* と calibre の meta。
  **Foundation の `XMLDocument` の XPath は `namespace-uri()` が壊れている**ため、名前空間の
  判定は `uri` / `localName` で行う(実測で確認した Foundation の不具合)。
- どちらも `MangaBook` 自体は目次やアウトラインを保持しないため、取り込みは
  `ViewerViewModel.init` から `FileSystem` の上で読み直す(2026-10-06 までは `Task.detached`。初回だけ DB へ書くので、2回目以降は
  早期に抜ける)。

## 隣の本(次の本へ/前の本へ、同じフォルダのファイルを開く)

`SiblingFinder`(nonisolated)が、本の親フォルダの一覧を `DirectoryBrowser` と同じ照合で
並べます。並び順は `SiblingBookOrder`: 既定は名前順で同じ種類(フォルダの本同士/ファイルの本同士)
に限る。環境設定「フォルダブラウザの並べ替えに合わせる」が ON ならパネルの並びをそのまま辿る
(種類を混ぜる)。**サイドパネル機能が OFF のときはこの設定を無視**する(見えない設定に従わせない)。
`AppPreferences.siblingBookOrder` がその打ち消しを一手に引き受け、読む側はそこだけを見ます。

「次の本の最初のページへ」「前の本の最後のページへ」は `BookOpening.pendingInitialEdge` に積み、
`ViewerViewModel.init` が読書位置より優先して着地させます。

**スライドショーが最後のページに達したときも「最後のページで」に従う**(2026-09-27、利用者の指示。cooViewer と同じ ――
cooViewer のスライドショーは手でページを送るのと同じ処理を呼び、最後のページでは「ループ」の設定で分かれて、「しない」のとき
だけ止まる。coo-ona/cooViewer の `Controller.m` `lockedImageDisplay`)。以前は設定に関係なく止まるだけで、MANUAL もそう書いていた。
`ViewerViewModel.handleSlideshowReachedEnd` が振り分ける: ループは先頭へ戻して続ける。「次の本へ」「次の本の最初のページへ」は
このビューアのスライドショーを止め、`PageBoundaryRequest.openSiblingBook(continuesSlideshow: true)` で頼む。次の本は同じウインドウに
**新しいビューア**として出るので、続きは `BookOpening.pendingStartsSlideshow` に積んで引き継ぐ(`pendingInitialEdge` と同じ扱い ――
`open(request:…)` が毎回上書きし、失敗・棚の読み替えで別のウインドウへ譲ったときは戻し、`ViewerView.applyLifecycleHandlers` が読んで
`clearPendingInitialPage()` で捨てる)。次の本が無ければ何も開かないので、止まったまま。ホームへ戻る・タブ/ウインドウを閉じる・
何もしないは止めてから、その動作。「毎回確認」は止めてからシートを出す(選んだ動作でスライドショーは続けない)。

**一覧から開いた本は、一覧の並びをたどる**(2026-09-22、利用者の指示)。コレクション(ホームの中・サイドパネルの
ツリー)とスマートライブラリから開いた本は、要求に**そのとき見えていた並び**(検索・絞り込み・並べ替えの後。スマート
ライブラリの束はその位置に中の本を巻の順に展開)を `BookSequence` として載せ(`BookOpenRequest.sequence`。新しいタブ/
ウインドウへも渡る)、`BookOpening.bookSequence` に置く。「次の本へ」「前の本へ」(キー・メニュー・最後/最初のページでの移動)は
これがあれば `BookOpening.openSibling` でこの並びをたどり、見つからない本は飛ばし、**端では止まる**(同じフォルダの本へは戻らない ――
絞り込んだ範囲の外へ出ないため)。どちらの本も記録のブックマークで探し(コレクションの本は、開いた後に移した
本も追えるように項目の id で今の bookID を引き直す)、記録の無い本はパスから開く(2026-12-27。以前はスマートライブラリの本をパスだけで探し、
Finder で動かした直後の本を飛ばした)。繋がっていない共有へは繋ぎに行かない(候補を順に試すので、1 冊ごとに待つことになる)。**確かめはすべて FileSystem の上で、1 冊ごとに期限つき**(`StoredBookLocator.check`。
期限はほかと同じ 30 秒 ―― 2026-12-27 まではここだけ 5 秒。2026-09-22 の 2 回目の監査): 1 クリックで 1 冊を確かめる一覧と違い、ここは見つからない本を
飛ばして残りの候補を順に試すので、以前のようにメインで確かめると「候補の数 × ネットワークの待ち」ぶん止まりえた。期限を過ぎたら
**先へ進まずに止めて鳴らす**(飛ばすと、眠っていたディスクが起きれば開けた本を黙って越える)。外してあるボリュームの
本も見つからない本として飛ばす。名前を変えたボリュームの本は、ブックマークで今の場所を見つけて開く(2027-01-01)(期限切れはほかの入口と同じ「“…”のある場所が応答しません。」のトースト)。並びは開いた時点の写しで、一覧の側で後から絞り込みを
変えても開いている本の並びは変わらない。**一覧の外から本を開く(履歴・ファイルブラウザ・ドロップなど)と消え**、本を閉じても
消える。たどって開いた本では並びを持ったまま位置だけが進む。

**同じフォルダの次の本を探す間・見つからないとき**(2026-10-06 の応答性の点検 R2-1):
- 探索(`SiblingFinder.step(after:)`。親フォルダを、子フォルダの中まで読む)は FileSystem の上で、`FileSystem.withDeadline` の中で読む(30 秒進まなければやめる)。
  利用者が頼んだ一歩なら札を出す。同じ本から同じ向きの探索が走っている間は重ねない(押すたびに FileSystem の糸が増えた)。中止・本を閉じると
  重ね防止の印も下ろす。
- 見つからない理由を返す(`SiblingFinder.Step`): 端は**ビープ**、一覧に今の本が無い・フォルダを読めない・期限切れは**理由をトースト**で
  (以前はどれも黙って何もしなかった)。スライドショーの末尾など頼まれていない一歩は今までどおり黙る。一覧の並び(`BookOpening.openSibling`)の
  端もビープ、期限切れはトースト(以前はビープだけ)。
- 開いたときに作った兄弟の一覧(`siblingBooks`)は使わず、押すたびに読み直す(一覧は今の本を除いて持っていて、作った後にフォルダが
  変わりうる)。待ちは札で見せる。
- ドロップ・「開く…」の下調べ(`DroppedBooks`)は、画像が直下にあれば名前だけの列挙で答え、それ以外は一覧を 1 回だけ作って立ち位置
  (`ShelfFolderResolver.role(of: listing)`)に渡す(以前は同じフォルダを 2〜3 回読んだ)。

**次の本・前の本が開けないとき**(2026-10-04 の監査 O-1・SP-2、決定 2):
- **画像の本でない EPUB は飛ばして、同じ向きの次を試す**(`open(request:step:)` の `BookStep`)。同じフォルダの兄弟は `SiblingFinder` で、
  一覧の並びは残りの位置を `BookOpening.openSibling` と同じ確かめ(FileSystem・1 冊ごとの期限・繋がっていないボリュームは触らずに飛ばす)で順に
  試し、着いた位置を `bookSequence` にする(`sequence.moved(to:)`)。飛ばした先がシークレットフォルダの本なら、そこでシークレット
  ウインドウへ回す(着いた位置の並びを渡す)。開けた本は「直前の本」とウインドウの値にも、元の要求(開けなかった EPUB)ではなく
  実際に開いた本で残る。期限切れは鳴らして止める。**飛ばした先の本のセキュリティスコープは、候補を替えるたびに開き直す**
  (`BookOpening.open`。2026-10-04 のレビューの R7-1)。一覧の並びの本はコレクションの項目のブックマークから解いた URL で、
  確かめ終えるとスコープを閉じて返ってくる ―― 以前は要求の URL(飛ばした EPUB)のぶんしか開かず、ブックマークが唯一の許可の本だと
  読めなかった。開けたら飛ばした本のぶんは閉じる(棚の読み替えは棚のフォルダのスコープで読むので残す)。閉じるのは**着いた本の
  スコープを開けたときだけ**(2026-10-05 の監査 A2-2。次の本の先が棚で、その中の本を棚のフォルダのスコープで読んでいるときに閉じて、
  読み込んだ後のページが読めなくなった)。
- **今の本を置き換える読み込みが失敗したら、どの入口でも今の本を残して知らせる**(壊れた書庫・端まで EPUB だった、など)。
  セキュリティスコープ・一覧の並び・着地の指定を表示中の本のぶんへ戻し(`restoreState`)、「“名前”を開けませんでした。理由」をビューアの
  トーストに出す。以前は今の本を閉じてホームとエラーにしていた(「直前の本へ戻る」で戻ってもまた同じ本で閉じ、先へ進めなかった)。
  戻す先の控えは `BookOpening.loadRestorePoint`: **読み込みの途中で次の読み込みを始めたら、前の読み込みが取った控えを引き継ぐ**
  (2026-10-05 の監査 A2-1)。今のスコープ・並びは途中だった本のもので、表示中の本のものではない ―― 以前はそれを控えたので、読み込み中に
  「次の本」をもう一度押して次の本も開けなかったとき、表示中の本のスコープが閉じたまま(まだ読んでいないページが読めない)になった。
  読み込み中の「中止」(`cancelOpen`)も、本を表示している窓では同じ控えへ戻す。
  本を出していない窓(ホーム・本のために作った窓)では従来どおりホームにエラーを出す。
- ノーマルの窓で回した本(シークレットフォルダの本)は越えたことにする(`passedOverBook`。[06](06-persistence.md)「シークレットフォルダ」)。
