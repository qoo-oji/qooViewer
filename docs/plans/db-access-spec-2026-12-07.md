# 保存データ(DB)の読み書きの共通化 ―― 機能仕様(2026-12-07、案)

**状態: 案。この文書の表のマスすべてに合意するまで、コードには触れない**(CLAUDE.md「A feature spec covers every user × event cell」、
メモリ `verify-existing-spec-before-implementing` の 9・10)。マスの「今」は今のコードの動き(根拠の file:line か既存のテスト)、
「後」は共通化した後の動き。「後」が「今」と違うマスは §9 にすべて並べ、1 つずつ合意を取る。

前回(同定と追従の共通化、PR #5)の仕様は、仕組みの側から書き、表を「出来事 × ボリュームの種類」だけで作ったため、使う側ごとの結果が
決まっておらず、レビューと修正が 10 回を超えた(`file-identity-coverage-matrix-2026-12-07.md` の冒頭)。この文書は、メモリ
`analysis-frame-first` の順(目的 → 次元の点検 → 既存の基準との突き合わせ → 枠のセルフレビュー → 中身)で作る。

**作り直しの記録**: 最初の版は範囲を SwiftData の 10 のモデルに限り、UserDefaults と JSON ファイルを「SwiftData ではない保存先だから」
外していた。利用者の指摘(2026-12-07):「今 JSON ファイルなどであっても、DB の形式を将来変更する可能性を否定する理由はない。DB 操作として
共通化し、共通部品の中で振り分けるべき」。**保存先の種類で範囲を分けたのは、目的(機能が保存先を知らずに済むこと)と範囲の決め方が
食い違っていた**ので、範囲を「アプリが自分のために永続化するもの全部」にし、保存先を次元の 1 つ(共通部品が振り分ける値)にして、
目的から作り直した。

続けて利用者が目的を言い直した(同日):「共通部品化を通して各機能から見た DB を抽象化し、仮に将来 SQLite など別の DB 形式に載せ替えたとしても、
各機能には影響がないようにしたい」。この版の最初の案は、機能が SwiftData の行(`@Model` のオブジェクト)を読みのために受け取るのを許していた
(書き込みだけを窓口に限る)。それでは載せ替えたときに、行を受け取る78 のファイルが壊れる(§8.2)。**機能に見せるのは窓口の値の型と
関数だけ**にし、`@Model`・`ModelContext`・`UserDefaults`・コンテナのファイルのパスは窓口と保存先の部品の中に閉じ込める形に直した。

---

## 1. 目的

**各機能から見た保存データ(DB)を、保存の仕組みから切り離す。** アプリが自分のために永続化するデータすべて(今の保存先が SwiftData・
UserDefaults・コンテナの中のファイルのどれでも)を、機能は「データの種類ごとの窓口」が公開する**値の型と関数だけ**で読み書きし、保存の仕組みの型
(`@Model`・`ModelContext`・`UserDefaults`・ファイルのパス)を一切見ない。**将来、保存の仕組みを SQLite など別の形式へ載せ替えても、書き直すのは
窓口の中と保存先の部品だけで、機能のコードは変わらない**ようにする。どの保存先へどんな形で書くか・保存先をまたぐ操作(すべてのデータの削除・
初期設定に戻す・保存データの書き出しと読み込み・移動への追従・テストでの差し替え)は、共通部品の中で振り分ける。そのうえで、現実に起きる
出来事について利用者に見える結果を有限の表で決め、マスごとのテストで守る。直のアクセスが戻らないこと・機能に保存の仕組みの型が漏れないことは CI の検査で守る。

この文書で決めること:
- 永続化しているデータの種類と、その性質(保存先・役割・誤ったときに触れるもの・保存先をまたぐ操作への参加)(§5 表 A)。
- 書いてよいか(シークレットウインドウなどの文脈)(§5 表 0)。
- 出来事が起きたとき、データの種類ごとに何が起きるか(§6 表 B ―― 共通の層。1 回だけ決める)。
- 永続化したデータを使う機能ごとに、出来事が起きたとき利用者に何が見えるか(§7 表 C ―― 使う側 × 出来事)。
- 今のコードの直のアクセスを、どの窓口へ移すか(§8 表 D)。
- 共通化で「今」と変わるマス(§9)と、決めてもらう問い(§10)。

**決めないこと**(目的の外): 保存先を今変えること。どのデータも今の保存先・今の形(キー・ファイル名・JSON の形・SwiftData のモデル)の
まま移す(R12)。保存先を変えられるようにするのが目的で、変えるのは別の作業。

## 2. 範囲

「アプリが自分のために永続化する」= アプリが書き、次に起動したときに読み戻すもの。

| 入れる | 入れない(理由) |
|---|---|
| SwiftData の 10 のモデル(`QooViewerApp.modelTypes`) | **利用者のファイル**: 本の書き出し・保存データの JSON・コレクション表紙の zip・ファイル操作・Finder タグ・「常にこのアプリで開く」の拡張属性。利用者が選んだ場所の利用者の物で、アプリの保存先ではない。ただし**保存データの JSON を作る・読む操作**(書き出し・読み込み)は保存先をまたぐ操作として入れる(O9・O10) |
| アプリの UserDefaults のドメインのキーすべて(`@AppStorage` を含む。アプリのコードが書く OS のキー `AppleLanguages` を含む) | **AppKit が自分で書くもの**: `NSTableView` の `autosaveName` による列の幅と並び、ウインドウの復元。名前を渡すだけで、形も書く時期も AppKit が決める(共通部品が振り分けようがない)。表 A に行は置き、範囲外と書く |
| アプリのコンテナの中のファイル(Application Support・Caches): JSON の記録・写し、キャッシュ、コレクション表紙と元画像 | **一時ファイル**(`TemporaryFileStore`・書庫の展開): 本を閉じる・起動時の掃除で消え、次の起動で読み戻さない。表 A に行は置き、範囲外と書く |
| 保存先をまたぐ操作: すべてのデータの削除、初期設定に戻す、保存データの書き出しと読み込み、移動・名前の変更への追従、起動時の移行と掃除、テストでの保存先の差し替え | **開発用**: Debug の制御口(`DebugControlPort`)が書く受け渡しのファイル。Debug 版だけで、利用者のデータではない |
| ストアの外から保存先(`ModelContext`・`UserDefaults`・コンテナのファイル)に触る所すべて(§8 表 D)と、**機能が保存の仕組みの型を見ている所すべて**(`@Model` の型を名前で書く・窓口から `@Model` のオブジェクトを受け取る所 ―― §8.2) | **ストアの復旧とストアのファイルの削除**(`QooViewerApp` のコンテナの作成・「削除して作り直す」、`StoreHintMigration`): ストアが開けない・開く前にしか動けない処理で、行の窓口を通しようがない。ただし「すべてのデータの削除」で**何を消すか**の一覧は共通部品が持つ(M4) |
| テストのコードが保存データを作る経路 | 保存先の形そのもの(キー名・ファイル名・JSON の形・`@Model`)。**今回は変えない**(R12) |

## 3. 次元の点検(枠)

### 3.1 層を分ける

出来事を使う側と直接掛けると、「出来事 × データの種類(約 50)× 使う側 × 文脈」で数万のマスになり、使う側ごとに同じ「データに何が起きるか」を
繰り返し決めることになる(前回の網羅表 §2.1 と同じ問題)。データに何が起きるかを決めるのは共通の層(窓口と共通部品)だけなので、表を分ける。

| 表 | 縦 | 横 | マスに書くもの | 決める回数 |
|---|---|---|---|---|
| 表 0(§5.1) | 文脈(書いてよいか) | 操作 | 書いてよいか・誰が止めるか | 1 回 |
| 表 A(§5.2) | データの種類(約 50) | 性質と、保存先をまたぐ操作への参加 | 保存先・役割・窓口(今 → 後)・参加するか | 1 回 |
| 表 B(§6) | データの区画(性質が同じ種類の集まり)と例外の種類 | 出来事 | データに何が起きるか(今 → 後) | 1 回 |
| 表 C(§7) | 使う側(機能) | 出来事 | 利用者に見える結果(今 → 後) | 使う側ごと |
| 表 D(§8) | 直のアクセスの箇所(コードから洗い出した全部) | ― | 移す先の窓口 | 箇所ごと |
| 表 E(§5.4) | 写し・知らせの受け手 | データの種類 | どの知らせで読み直すか | 1 回 |

### 3.2 次元の候補と点検

| 次元 | 値(コードから) | 点検 |
|---|---|---|
| **データの種類**(表 A の縦) | §5.2 の S1〜S10(SwiftData)・K1〜K28(UserDefaults)・F1〜F12(ファイル)。洗い出しは、`ModelContext`・`UserDefaults`(`@AppStorage` を含む)・コンテナへのファイルの書き込み(`.write(to:`・`createFile`)を使うファイルすべてから、**同じ決まりで消え・書き出され・付け替わるキーやファイルの集まり**を 1 行にした | 1 つの概念: **消す・書き出す・付け替えるときの決まりが同じもの**。保存先ごとに分けない(同じ「設定」が UserDefaults にも JSON ファイルにもある ―― 環境設定とメタデータの規則)。1 つの保存先の行に決まりの違う中身が載るときは分けた(`BookLayoutSettings` の狭義のレイアウト・表紙の指定・補正と印、`qooViewer.pref.*` の中の設定とフォルダのブックマーク) |
| **保存先**(表 A の列。共通部品が振り分ける値) | SwiftData / UserDefaults / JSON ファイル / 画像ファイル / AppKit 任せ / 一時ファイル | 1 つの概念: **どこへどんな形で書くか**。機能はこの値を知らない(目的)。今の値を書き、**今回は変えない**(R12) |
| **役割**(表 A の列) | 記録(利用者が作ったもの・アプリが覚えたもの)/ 設定 / 控え(履歴・前回の場所・実行ログ)/ 画面の状態 / 版と移行の印 / 写し(作り直せる)/ キャッシュ / 一時 | 1 つの概念: **そのデータが何のためにあるか**。「誤ったときに触れるもの」(下)と混ぜない ―― 前回は「誰が作ったか」と「失ったときの重さ」を 1 つの軸に混ぜて誤った(`analysis-frame-first`)。役割は「すべてのデータの削除」「初期設定に戻す」「書き出し」に参加するかを決める材料、重さは振り分けの材料 |
| **誤ったときに触れるもの**(表 A の列) | ユーザーデータ / アプリ内 / 秘密 | **利用者の定義をそのまま使う**(`weigh-real-harm-before-adding-guards`): ユーザーデータ = ファイルと本ごとの保存データ(S1・S2・S3・S5 の補正・S6・S7・S8 の直した欄)。それ以外(コレクション・設定・控え・画面の状態・印・写し・キャッシュ・同定の記録・表紙の指定)はアプリ内。秘密 = シークレットフォルダ・シークレットウインドウの本を記録しない約束(CLAUDE.md)。表紙の元画像(F10)は作り直せないが、定義ではアプリ内(前回の網羅表 B9 の表紙の選択と同じ) |
| **保存先をまたぐ操作への参加**(表 A の列) | すべてのデータの削除 / 初期設定に戻す / 保存データの JSON(書き出し・読み込み) / 移動への追従(パスを持つか) / シークレットで書かないか / テストで保存先を差し替えられるか / 版の移行 / 上限と掃除 / 書いた後の知らせ | 1 つの概念ずつ: どれも「その操作がこの種類に何をするか」。今はそれぞれの操作が**自分の一覧**を持っている(すべてのデータの削除はフォルダの一覧を 2 か所に、書き出しはキーの接頭辞と名指しの一覧、移動への追従は `AppStores.handleFileSystemChange` の呼び出しの並び、記録の掃除は `pruneUnreferencedFileRecords` の集め方)ので、表 A の列にして種類ごとに 1 回だけ書き、共通部品の登録表(M4)にする |
| **機能に見える保存の仕組みの型**(表 D の列) | `@Model` の型 / `ModelContext` / `UserDefaults`(`@AppStorage` を含む)/ ファイルのパス / 無し | 1 つの概念: **載せ替えたら機能のコードが壊れる所**。目的(抽象化)の確かめの軸で、表 D の箇所ごとに書く。最初の案では「直のアクセス」(書き込み)だけを数え、読みのために `@Model` を受け取る所を数えていなかった(冒頭の作り直しの記録 2) |
| **使う側**(表 C の縦) | §7.1 の U1〜。洗い出しは、窓口(ストア・保存の型)の公開の関数を呼ぶファイルすべてと、保存先に直に触るファイルすべて(表 D)を、利用者に見える機能のまとまりへ割り当てて作った(§8.1) | 文書や前回の表から借りていない。付け替え役・削除役・「知っている本」・すべてのデータの削除の一覧は、共通化の後は共通の層そのもの(表 B)になるので、使う側の行には置かない |
| **出来事**(表 B・C の横) | 単発: E1 本を開く(初めて / 知っている本 / 中身が差し替わった) / E2 その機能で書く / E3 その機能で消す / E4 ほかの所が本ごとの保存データを消す / E5 本・フォルダが動く(アプリの中・外で見つかる・開いて見つかる・場所を指定) / E6 アプリの置き換え(元の物はゴミ箱へ) / E7 上限・掃除で自動に消える / E8 保存データの JSON の読み込み(足す・上書き) / E9 保存データの JSON の書き出し / E10 取り消し・やり直し / E11 すべてのデータを削除 / E12 初期設定に戻す / E13 起動(移行・掃除) / E14 環境設定「キャッシュ」の削除 / E15 保存の失敗。続けて・重なって: C1 同じ本・同じ設定を 2 つの窓で開いている / C2 開いている本の行を、ほかの所が消す・上書きする・付け替える / C3 書く前に待つ間の変化(行が消えた・本が動いた・機能が切れた) / C4 書いた直後に、写しを持つほかの画面が読む / C5 消す → 取り消す の間に本が動く / C6 すべてのデータの削除を予約してから終了するまでの書き込み | 1 つの概念: **データに何かが起きる契機**。起こす主体(利用者・アプリ・外のアプリ)は E5 の値に分けた(本が動いたことが**分かるか・いつ分かるか**は同定の層の表 A が決める ―― 網羅表で済み)。単発だけでなく、続けて・重なって起きるものを C で数えた(前回の仕様の欠け) |
| **文脈**(表 0 の縦) | X1 通常 / X2 シークレットウインドウ / X3 シークレットフォルダの本 / X4 StackNest の本 / X5 その場限りの本 / X6 機能が OFF(コレクション・スマートライブラリ・ファイルブラウザ) / X7 テストホスト | 1 つの概念: **書いてよいか・その仕事を走らせてよいか**。表 0 で 1 回決め、表 C では表 0 と違う所だけを書く。ファイルブラウザの読み取り専用は入れない(止めるのは利用者のファイルへの操作で、アプリの保存データの書き込みではない ―― `FileBrowserOperations.isReadOnly`) |
| **現実**(表 B・C に添える) | 起きる / まれ | 振り分け基準の軸(`design-for-realistic-use-not-rare-cases`)。まれな出来事のマスは R0 で決め、新しい動きを導かない |

**外した次元**:
- ボリュームの種類(APFS・exFAT・NAS)と「アプリを閉じている間」: 動いたことが分かるか・いつ分かるかは同定の層が決める(網羅表の表 A)。保存の層は
  「付け替えの知らせが届いたら当てる」だけで、ボリュームによって当て方は変わらない。
- 保存先の壊れ方(ストアが開けない・JSON が読めない): ストアの復旧は範囲外(§2)。JSON・UserDefaults の値が読めないときは種類ごとに既定へ落ちる
  (今の動き)ので、表 A の「版の移行」の列に書く。
- 本の形式(フォルダ・zip・PDF・EPUB): 違いは「ページの鍵が絶対パスか」(フォルダの本)と「ファイル自身の向き・目次を持つか」(EPUB・PDF)だけで、
  表 B のマスの中で書き分ける。

### 3.3 既存の基準との突き合わせ(メモリ `analysis-frame-first` の 2b)

| 基準(出典) | この表での使い方 |
|---|---|
| ユーザーデータ = ファイル・本ごとの保存データ。コレクションはアプリ内の作り直せる情報(`weigh-real-harm-before-adding-guards`) | 表 A の「誤ったときに触れるもの」に、そのまま使った |
| 現実に起きる使い方で作る。まれな場面の行・状態を足さない。まれでユーザーデータに触れないものは範囲外、触れるものは安全側(`design-for-realistic-use-not-rare-cases`) | 表 B・C に「現実」を添え、R0 で決める |
| 直すのは仕様に反する・現実でユーザーデータに触れる・CLAUDE.md の決まりに反するものだけ(`review-findings-triage-gate`) | §9 の「変わるマス」は、この 3 つのどれに当たるかを書く。どれにも当たらない変更はしない(作り直しの目的は窓口を 1 つにすることで、振る舞いを良くすることではない) |
| 共通の部品は単純な 1 本の手順にする(`design-for-realistic-use-not-rare-cases`) | §4 の共通部品は、今ある手順と一覧を 1 か所へ寄せるだけにし、新しい判定・状態を足さない |
| 各機能が個別にパスを管理しない(`no-per-feature-path-management`) | パスを持つ種類の付け替えは、同定の層の知らせ(`FileSystemChange`・`BookRelocationNotice`)と計算(`BookRelocationPlan`・`PageKeyRelocation`)を使う。保存の層で写しを作らない |
| 関数ごとにスレッド・ファイル I/O・1 万件での読み出しと保存の回数を確かめる(`main-thread-cost-check-per-function`) | 表 A の「量」の注記と、実装の時点で窓口の関数ごとに書く。ファイルの保存先(JSON・画像)の読み書きは今どおりメインの外(FileIO・actor・`Task.detached` を今使っている所はそのまま ―― 変えるなら §9) |
| 検証は CI で網羅、実機は GUI だけ(`verify-in-ci-real-device-only-for-gui`) | §11 で、マスごとのテストを CI と実機に分ける。この作り直しは画面を変えないので、実機の確認は原則として無い |
| docs/06「SwiftData の使い方」の 12 の規約 | §4 の共通部品と R の決まりに、そのまま入れた。規約 7「ストアは `lastSaveErrorMessage` に残して `NSLog` する」は今 2 つのストアだけが守っている(§9) |
| CLAUDE.md: 保存データの JSON はバックアップ。新しい永続化は書き出しに入るかを決め、ふつうは入る。設定は `qooViewer.pref.*` の接頭辞で自動に入り、ほかの接頭辞は名指しで足す。入れないのはセキュリティスコープのブックマーク(許可・履歴・`*FolderBookmark*`)と作り直せるもの | 表 A の「JSON」の列。今の決め方(接頭辞 + 名指し + 除外の印)は、共通部品の登録表で種類ごとに「入る・入らない」を持つ形に置き換える(結果は同じ ―― §9) |
| CLAUDE.md: 数値の設定は読むところで丸める(`AppPreferences.storedDouble`)、読み込みは 2 つの保持の上限を下げない | 表 A の「JSON」の列の読み込みの注記。今のまま |
| CLAUDE.md: シークレットウインドウ・シークレットフォルダ・StackNest の本は記録しない(`skipsPersistence`)、本を開かずに本のパスを書く経路は `isSecretAppWide`、機能が OFF の間は `CollectionItem` を読まない、保存データの削除は取り消せる、await の後で旗を確かめる、移動は `BookRelocationNotice` で書き込み先を動かす、新しい起動時の仕事はテストホストで止める、テストは共有の状態(`UserDefaults.standard`・`*.shared`)に触らない | 表 0 と R の決まり |
| CLAUDE.md: 「すべてのデータを削除」はフォルダのアクセス権を除くこのアプリがディスクに保存したすべて。予約して終了時に実行し、起動時にどのストアよりも先に再確認する | 表 A の「すべてのデータの削除」の列と E11・C6。消す一覧を共通部品の登録表から作る(今は 2 か所に手で並べている ―― §9) |

### 3.4 枠のセルフレビュー(壊すつもりで探したもの)

- **足りない行(データの種類)**: `ModelContext`・`UserDefaults`(`defaults.*`・`UserDefaults.standard`・`@AppStorage`)・コンテナへのファイルの
  書き込みを使うファイルを全部 grep し(§8.1)、キー・ファイルごとに持ち主を確かめて行にした。洗い出しで足したもの: ウインドウの枠
  (`qooViewer.mainWindowFrame`)、環境設定の画面とリソースモニタの畳み(`@AppStorage`)、ストアの世代と全削除の予約の印、コレクション機能が
  OFF の間に変わった本の控え、以前の形の残り(読むだけのキー)、OS のキー `AppleLanguages`。
- **足りない行(使う側)**: 窓口の公開の関数の呼び出し元と、直のアクセスの箇所(表 D)を突き合わせ、どの行にも入らないファイルが無いことを確かめた。
- **混ざった軸・欠けた軸**: 最初の版では「保存先」で範囲を切っていた(目的と範囲の食い違い ―― 冒頭の作り直しの記録)。次の版では「直のアクセス」を
  書き込みだけで数え、機能が読みのために `@Model` を受け取る所(載せ替えで壊れる所)の軸が無かった(作り直しの記録 2 ―― 「機能に見える保存の
  仕組みの型」の軸と §8.2 を足した)。「出来事」に「シークレット
  ウインドウで開く」「機能を OFF にする」を入れかけたが、書いてよいかの文脈なので表 0 へ分けた。「役割」と「誤ったときに触れるもの」を別の列にした。
- **同じことを 2 か所で決めていないか**: 書いてよいかは表 0 だけ、種類ごとの参加は表 A だけ、データに起きることは表 B だけ、利用者に見えることは
  表 C だけ。表 C のマスは表 B・表 0 から導けるときは「表 B のとおり」と書き、違う所だけを書く。
- **足りない列(出来事)**: 前回欠けていた「続けて・重なって起きるもの」を C1〜C6 として足した。保存先をまたぐ操作に合わせて、初期設定に戻す
  (E12)・キャッシュの削除(E14)・全削除の予約から終了までの書き込み(C6)を足した。保存の失敗(E15)は前回「出来事ではない」と外したが、
  この表は保存そのものを扱うので入れた。
- **見つからなかったもの**: 行を読み書きするのに、窓口も保存先の API も通らない経路(SQLite を直に読むなど)は無い。Core Data の型を使うのは
  `StoreSchemaGuard`(ストアのメタデータの版の指紋を読むだけ ―― StoreSchemaGuard.swift:143-150)だけで、ストアのファイルを名前で扱うのは削除
  (`QooViewerApp.deleteStoreFiles`、QooViewerApp.swift:492・600)と大きさの計測(`StorageUsageScanner`、:384)だけ。どれも行の中身に触れない。

---

## 4. 作るもの(共通部品)

今ある手順と一覧を 1 か所へ寄せるだけにし、新しい判定・状態は足さない(§3.3)。名前は仮。

| # | 部品 | 中身 | 今どこにあるか |
|---|---|---|---|
| M1 | **データの種類ごとの窓口は 1 つ。保存先に触るのは窓口だけ。機能に見せるのは値の型と関数だけ** | 表 A の種類それぞれに、読む・作る・書く・消す・保存する唯一の窓口(ストア・保存の型)を 1 つ決める。窓口の外は窓口の関数を呼ぶだけで、`ModelContext`・`UserDefaults`・コンテナのファイルのパスを知らない。**窓口が返す・受け取るのは、保存の仕組みに依存しない値の型(struct)と ID(本の ID・UUID)だけ**で、`@Model` のオブジェクトは窓口の外へ出さない(M1d)。載せ替えるときに書き直すのは窓口の中と保存先の部品(M5)だけ | SwiftData の 9 のモデルと、UserDefaults・ファイルの多くには持ち主の型がある。**読書位置(`BookReadingState`)だけ窓口が無く**、7 か所から直に読み書きしている。ほかに、持ち主の外からキー・ファイルを直に読み書きする所がある(表 D)。**窓口は `@Model` のオブジェクトをそのまま返し・受け取っている**(約 60 の関数。機能の78 のファイルが受け取る ―― §8.2) |
| M1a | 読書位置の窓口(`ReadingStateStore`、新設) | 読書位置の行の、開くときの取り出し(今の「絞り込み → 見つからなければ全件」のまま)・作る・書く(位置・表示設定・指紋・最後のページ)・保存のまとめ(0.4 秒と閉じるときの確定)・消す(本ごと・書き出し後)・保持冊数の上限・付け替え・JSON の書き出しと読み込み・「最後に表示していた向き」(今は `LayoutStore` が読書位置を読んでいる)。写しは本の ID → 行の辞書(ほかのストアと同じ) | `ViewerViewModel`・`BookRecordRelocator`・`BookSavedDataEraser`・`LibraryDataPruner`・`LibraryImportExportService`・`KnownBooks`・`ContentView`・`SmartLibraryCatalog`・`LayoutStore` |
| M1b | ブックマークの書き込みを `BookmarkStore` へ | ビューアの「追加」「目次・アウトラインの取り込み」「鍵の解決の保存」「中身が差し替わった本の、鍵の無いブックマークの削除」を `BookmarkStore` の関数にする。シークレットウインドウの `ephemeralBookmarks`(メモリの上だけ)はビューアに残す | `ViewerViewModel`(表 D) |
| M1c | 持ち主の外からのキー・ファイルの直のアクセスを、持ち主の窓口へ | 表 D の K・F の行(ほかの型がキー名を知って読み書きしている所、`@AppStorage` で画面が直にキーを持つ所、2 か所に並べたフォルダの一覧など) | 表 D |
| M1d | **値の型**(種類ごとに 1 つ) | 各種類の窓口が、機能に見せる値の型を持つ(例: 読書位置の値・ブックマークの値・本ごとのレイアウトの値・ページ単位の指定の値・メタデータの値・コレクショングループ/コレクション/その中の本の値・同定の記録の値)。今 `@Model` に書いてある計算の属性(`readingDirectionOverride`・`hasCoverOverride`・`isParsedOnly`・`coverState` など)は値の型へ移す。値は写しなので、新しい値は表 E の知らせ・`revision` で取り直す(R14)。機能が行を指すのは ID(`Bookmark.id`・`CollectionItem.id` など今の UUID と本の ID)で、行のオブジェクトの同一性(`===`・`ObjectIdentifier`)を使わない | 前例: `Bookmark.Snapshot`(取り消しの控え)・`BookMetadataRecord`・`CollectionStore.ItemSnapshot`・`FileJudgement.Probe`(どれも行の値の写し) |
| M2 | **本ごとの保存データの窓口**(`BookSavedData`、新設) | 本 1 冊ぶんの保存データ全部に同じ操作をする関数を 1 か所に置く: 付け替え(5 つの窓口 + 表紙の抽出の控え)・削除(今の `BookSavedDataEraser`。書き出し後の片付け・「レイアウトを削除」などの名前の付いた消し方 ―― 今の `BookDataDeletion` ―― も)・「保存データを持つ本」(今の `KnownBooks` の 2 つと付け替え役の `knownBookIDs`)・同定の記録への補完・古いページの鍵の直し。画面と仕事はこれを受け取る(`ModelContext` もストアの組も受け取らない) | 付け替え: `BookRecordRelocator.apply` と `AppState` の開くときの 2 か所。削除: `BookSavedDataEraser`(5 か所で組み立てる)と `BookDataDeletion`。知っている本: 3 通り。補完: 4 つのストアに同じ形の関数があり `AppState` が 4 回呼ぶ。鍵の直し: `AppState` が 2 つのストアに呼ぶ |
| M3 | **本ごとの行を持つ窓口の約束**(`PerBookStore`、プロトコル) | 本の ID で行を持つ 5 つの窓口(読書位置・ブックマーク・レイアウト・メタデータ・コレクションの本)が満たす: 行のある本の ID・付け替え・本ごとの全削除・同定の記録への補完の条件。M2 はこの一覧を順に回すだけにし、**窓口を足すときに足し忘れる所を 1 つにする** | 無い(呼ぶ側がストアを 1 つずつ名指しで並べている) |
| M4 | **保存の登録表**(`PersistenceCatalog`、新設) | 表 A の種類それぞれを、性質(保存先・役割・誤ったときに触れるもの)と、保存先をまたぐ操作への参加とともに 1 か所に登録する。保存先をまたぐ操作は、この表を回して行う: **すべてのデータの削除**(予約したとき・終了するとき・次の起動の再確認が同じ一覧を使う)・**初期設定に戻す**・**保存データの JSON への参加**・**移動への追従**(パスを持つ種類の付け替えを順に呼ぶ)・**同定の記録の掃除で残すパス**(パスを持つ種類が自分のパスを出す)・**キャッシュの削除と大きさ** | すべてのデータの削除: フォルダの一覧を `ResetDataSettingsView.performReset` と `QooViewerApp.performPendingStoreResetIfNeeded` の 2 か所に並べる(QooViewerApp.swift:564-575 のコメントが、片方だけに入っていなかった過去を書いている)。書き出し: `SettingsBackup` の接頭辞 + 名指し + 除外の印と、`LibraryImportExportService` のカテゴリの並び。付け替え: `AppStores.handleFileSystemChange` の呼び出しの並び。記録の掃除: `AppStores.pruneUnreferencedFileRecords`(CLAUDE.md が「足し忘れると許可が消える」と注意している) |
| M5 | **保存先の部品**(振り分け) | 窓口は保存先の部品だけを使う: (a) SwiftData(1 つの `ModelContext`、全件の読み出し、保存と失敗の記録)(b) キーと値(注入されたドメイン。JSON で包む値の読み書きと、読めないときに既定へ落とす)(c) 文書(JSON ファイル。置き場所の注入、まとめて書く `.atomic`、メインの外での読み書き)(d) 画像の保管(置き場所の注入、大きさの上限、孤児の掃除と隔離)。窓口は「どの部品のどの名前に置くか」を宣言するだけにし、**保存先を変えるときは宣言と移行だけを変える** | (a) 各ストアが同じ 1 行を書く(全件の読み出し約 25 か所、保存は `try?` と `do/catch` が混在)。(b) `UserDefaults.standard` を直に使う型と注入する型が混在(`BookmarkStore` の並べ方は直)。(c)(d) 型ごとに置き場所の決め方・書き方・掃除を持つ |
| M6 | **CI の検査**(`scripts/ci/check-persistence-access.sh`、`check-all.sh` の一部) | アプリとテストのコードで、許した所(窓口・保存先の部品・組み立て `AppStores`・コンテナを作る所・起動前の移行)の外に `FetchDescriptor`・`ModelContext`・`modelContext`・`@Query`・`.modelContext(`・`.modelContainer(`・`UserDefaults.standard`・`UserDefaults(suiteName:`・`@AppStorage`・コンテナのフォルダの取得(`applicationSupportDirectory`・`cachesDirectory`)、**10 の `@Model` の型名**(生成に限らず、引数・戻り値・変数の型として書くことも)が出てきたら落とす | 無い(規約は docs と CLAUDE.md に書いてあるだけ) |
| M7 | **テストの口** | `InMemoryLibrary`・`AppStoresHarness`・`ViewerHarness` が、保存先の部品を丸ごと差し替えて(メモリの上の SwiftData・専用の suite・一時フォルダ)すべての窓口と M2・M4 を組み立てる。テストは保存データを窓口の関数で作り、値の型で確かめる。保存先に直に触ってよいテストは、保存先の形・移行・世代を確かめるもの(`StorePersistenceTests`・`StoreHintMigrationTests`・`StoreSchemaGuardTests`・`SchemaSnapshot_1_54` など、表 D に名前を並べる)と `Support/` だけ | 窓口ごとに注入の有無がまちまち。読書位置を直に作るテストが約 19 ファイル |
| M8 | **形は変えない** | キー名・ファイル名・JSON の形・`@Model` の型と列・`QooViewerApp.modelTypes`・保存データの JSON(`formatVersion` 7)を変えない。`StoreSchemaGuard` の世代は 10 のまま | ― |

**作らないもの**(理由):
- 保存の仕組みを今載せ替えること・載せ替えの準備として 2 つ目の実装を作ること(目的は「載せ替えても機能が変わらない」形にすることで、載せ替え
  そのものは別の作業 ―― §1)。
- 窓口の中の層をさらに分けること(窓口 + 保存の仕組みごとの「行の出し入れ役」のプロトコル): 機能から見た抽象化は窓口の公開の値の型と関数で
  果たせ、窓口の中に層を足すと、今ある写し・知らせ・まとめての保存の手順を 2 層に割ることになる。載せ替えるときは窓口の中を書き直す(M1)。
- 記録してよいかの判定を窓口へ移すこと: 窓口は窓(シークレットウインドウか)を知らない。判定は今のまま呼び出し側(`skipsPersistence`・
  `isSecretAppWide`・`FileBrowserState.isPrivate`)で行い、表 0 で網羅する。
- 窓口の写し(キャッシュ)を共通の型にすること: 写しの形は窓口ごとに違い(ブックマークは本ごとの配列、メタデータは控えと revision、コレクションは
  id・本・並びの 3 つ)、揃えると中身を作り直すことになる。保存先の部品(M5)だけを共通にする。

---

## 5. 共通の層の決まり

### 5.1 表 0: 文脈 × 操作(書いてよいか・誰が止めるか)

「止める所」は今のコードの判定。**共通化の後も同じ所で止める**(M1 の「作らないもの」)。

| 文脈 | 読む | 書く・作る | 利用者が消す | 付け替え(本が動いた) | 自動で消える(掃除・上限) | 止める所(今 = 後) |
|---|---|---|---|---|---|---|
| X1 通常 | する | する | する | する | する | ― |
| X2 シークレットウインドウ | する(ジャンプ・保存済みのレイアウトで表示) | 本ごとの保存データ・コレクション・履歴・前回の本・ファイルブラウザの最後のフォルダと一括リネームの入力・よく使う項目・スマートライブラリの対象・シークレットフォルダの追加・ページ一覧とサムネイルのディスクキャッシュ(絵のキャッシュは読むのは許す)・母体の記録とスマートライブラリの一覧(シークレットウインドウだけで出している間): しない。書き込みの項目は淡色、淡色にできないキー・マウスはトーストで理由。**設定・画面の状態(K1・K2・K18 など)は書く**(本の記録ではない ―― 利用者の決定 2026-11-03)。許可は例外で書く | しない(淡色) | アプリの中の移動・外で見つかった移動はする(窓に関わらない共通の層)。**本を開いたときの付け替え・鍵の直し・補完・記録の登録はしない**(AppState.swift:1659・1678-1679) | 開いた本の上限の整理はしない(ViewerViewModel.swift:696-710) | `skipsPersistence`(`isPrivateWindow || book.leavesNoRecord`)・`MenuCheckmarkState`・`ViewerView.noteNothingIsRecorded` |
| X3 シークレットフォルダの本 | する | 開いた本: しない(X2 と同じ)。本を開かずに書く経路(コレクションへの登録・表紙の抽出・メタデータ生成の母体・スマートライブラリの一覧・ページ一覧のキャッシュ): しない | 消すのはする(シークレットフォルダの設定の「既存の保存データの削除」) | する(付け替えは記録ではない ―― 網羅表 R11) | する | 開いた本: `MangaBook.isInSecretFolder` → `leavesNoRecord`。開かない経路: `SecretFolderStore.isSecretAppWide` / `Matcher` |
| X4 StackNest の本 | する | しない(X2 と同じ)。保存データの読み込みでも外す | ― | 置き場所が無い本(`hasBrowsableLocation` = false)なので起きない | ― | `leavesNoRecord`・`removingStackNestBooks` |
| X5 その場限りの本 | する | しない | ― | ― | ― | `leavesNoRecord`(`isTransient`) |
| X6 機能が OFF | コレクション OFF の間は `CollectionItem` を読まない。ただし付け替え・削除・「保存データを持つ本」・JSON の書き出しと読み込み・掃除のウインドウは読む | 機能の画面が無いので書かない。保存データを正しく保つ仕事(付け替え)は続ける | 削除の窓口(M2)はコレクションの登録も外す | する | 機能だけの掃除は止める(コレクションの見つからない本の申し出など) | `AppStores.applyLibraryFeature` の一覧・各入口の旗、await の後で確かめ直す |
| X7 テストホスト | 実物のアプリの保存先は読むだけ | 実物の保存先へ書かない(テストは `InMemoryLibrary`・専用の suite・一時フォルダ)。**今は例外がある**: 既定のグループを作る・表紙の移行と掃除、実物の置き場所のコレクション表紙・元画像・札・`.shared` のキャッシュ、`ContentView` が既定の `.standard` で作る窓ごとの状態(K17・K19)と前回の本(K9)、`.standard` を直に使う K3〜K5・K24〜K26 → §9 の V9 | ― | 配線しない(`changeCenter` = nil) | 起動時の掃除は走らせない(`runsLaunchSweeps` = false) | `AppStores.Dependencies.live()` |


### 5.2 表 A: データの種類 × 性質・保存先をまたぐ操作への参加

列: **保存先**(共通部品が振り分ける値。今の値 ―― 今回は変えない)/ **役割** / **重さ**(誤ったときに触れるもの: ユ = ユーザーデータ、ア = アプリ内、秘 = 秘密を守る
約束に関わる)/ **窓口**(今。「直」= 窓口の外から保存先に触る所がある ―― 表 D)/ **全** = すべてのデータの削除で消えるか / **初** = 初期設定に戻すで消えるか /
**JSON** = 保存データの JSON に入るか / **追** = パスを持ち、移動に付いていくか / **秘** = シークレットウインドウ・シークレットフォルダの本で書かないか /
**試** = テストで保存先を差し替えられるか(今)/ **版** = 形の版と移行 / **上限** = 上限・掃除。

#### SwiftData(1 つのストアのファイル。すべてのデータの削除ではファイルごと消える ―― 許可の印だけ箱で持ち越す)

| # | 種類 | 役割 | 重さ | 窓口(今) | 全 | 初 | JSON | 追 | 秘 | 試 | 版 | 上限 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| S1 | 読書位置(`BookReadingState`) | 記録 | ユ | **無い(直 7 か所)** | 消える | 触れない | 入る | 付いていく(M2) | 書かない(開いた本 ―― `skipsPersistence`) | メモリの上の SwiftData(`InMemoryLibrary`) | `StoreSchemaGuard` の世代(全モデル共通) | 保持冊数(既定 500、最大 2,000)を超えたら古い順 |
| S2 | ブックマーク(`Bookmark`) | 記録 | ユ | `BookmarkStore`(**直: ビューア**) | 消える | 触れない | 入る | 付いていく(ページの鍵も) | 書かない | 同上 | 同上 | なし |
| S3 | 狭義のレイアウト(`BookLayoutSettings` の読み方向・見開き・ページ順) | 記録 | ユ | `LayoutStore` | 消える | 触れない | 入る | 付いていく | 書かない | 同上 | 同上 | なし |
| S4 | 表紙の指定(同じ行の書き出し用のカバー・コレクション表紙・切り出し位置) | 設定 | ア | `LayoutStore`(と F10 の画像) | 消える | 触れない | 入らない(コレクション表紙は別の zip) | 付いていく(外部のカバー画像のパスも ―― `relocateExternalCovers`) | 書かない(シークレットフォルダの本は `allowsCoverChanges`) | 同上 | 同上 | なし |
| S5 | 補正と記録の印(同じ行のコントラスト補正・指紋・取り込み済みの印) | 補正は記録、指紋・印は印 | 補正はユ、ほかはア | `LayoutStore` | 消える | 触れない | 入らない | 付いていく | 書かない | 同上 | 同上 | なし |
| S6 | ページ単位のレイアウト(`PageLayoutOverride`) | 記録 | ユ | `LayoutStore` | 消える | 触れない | 入る | 付いていく | 書かない | 同上 | 同上 | なし |
| S7 | ページの向き(`PageRotationOverride`) | 記録 | ユ | `LayoutStore` | 消える | 触れない | 入る | 付いていく | 書かない | 同上 | 同上 | なし |
| S8 | メタデータ(`BookMetadata`) | 直した欄・ロック・ルールセットは記録、読みだけの行は写し | 記録はユ、写しはア | `BookMetadataStore`(`modelContext` を公開 ―― 表 D) | 消える | 触れない | 入る | 付いていく | 書かない(シークレットフォルダの本は登録しない) | 同上 | 同上 | 読みだけの行で母体に無いものを起動時に消す |
| S9 | コレクション(`BookLibrary`・`BookCollection`・`CollectionItem`) | 記録 | ア | `CollectionStore` | 消える(表紙の F9 も) | 触れない | 入る | 付いていく(自動登録フォルダのパスも) | 書かない(淡色) | 同上 | 同上 | なし(見つからない本は尋ねる) |
| S10 | 同定の記録(`FileRecord`、許可の印を含む) | 記録 | ア | `FileRecordStore` | 消える(許可の印は箱で持ち越す) | 触れない | 入らない | 記録そのものが付いていく | 開いた本の登録はしない | 同上 | 同上 | どこからも指されていない記録を起動時に消す |

#### ファイル(アプリのコンテナの中)

| # | 種類 | 保存先 | 役割 | 重さ | 窓口(今) | 全 | 初 | JSON | 追 | 秘 | 試 | 版 | 上限 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| F1 | メタデータの規則(`qooMeta/settings.json`) | JSON ファイル | 設定 | ア | `MetadataRulesStore`(読み書きはメインで同期) | 消える | 触れない | 規則の差分だけ入る(スタンプ・以前の除外フォルダは入らない) | 持たない(以前の除外フォルダのパスは読むだけ) | ― | 置き場所を注入(テストホストは一時フォルダ) | 版の欄なし。読めないときは隣へ写して既定から | なし |
| F2 | メタデータの下書き(`qooMeta/drafts.json`) | JSON ファイル | 以前の形の残り | ア | `MetadataDraftStore`(起動時に DB へ移して消す) | 消える | ― | 入らない | ― | ― | テストでは作らない | ― | ― |
| F3 | メタデータ生成の母体の記録(`MetadataCorpus/corpus.json`) | JSON ファイル | 写し | ア | `MetadataCorpusStore` | 消える | ― | 入らない | 付いていく(`relocate(using:)`) | シークレットフォルダの本を記録しない。シークレットウインドウだけで出ている間は書かない | 置き場所を注入(テストは保存しない) | `version` 1。違えば空から | なし |
| F4 | スマートライブラリの前回の一覧(`SmartLibrary/catalog.json`) | JSON ファイル | 写し | ア | `SmartLibraryCatalog` | 消える | ― | 入らない | 付け替えず、探し直す(次の保存で直る) | 同上 | 同上 | `version` 2。違えば使わない | なし |
| F5 | ページ一覧のキャッシュ(`Caches/…/BookPageLists`) | JSON ファイル | キャッシュ | ア | `BookPageListCache` | 消える | ― | 入らない | 付いていかない(鍵は本のパスの hash。古いものは容量の刈り込みで消える) | 書きも読みもしない | 注入できる(`BookDiskCaches`)。**テストホストのアプリは実物の場所** | `schemaVersion` 5 | 50MB |
| F6 | ページのサムネイルのキャッシュ(`PageThumbnails`) | 画像ファイル | キャッシュ | ア | `ThumbnailDiskCache` | 消える | ― | 入らない | 付いていかない | 書かない | 同上 | 鍵に世代 | 既定 OFF、200MB |
| F7 | ファイルブラウザの絵(`FileBrowserThumbnails`) | 画像ファイル | キャッシュ | ア | `FileBrowserThumbnailDiskCache` | 消える | ― | 入らない | 鍵が inode なので同じボリュームの中ではそのまま当たる | 書かない(読むのは許す) | 同上 | 鍵に世代 | 既定 ON、200MB |
| F8 | コレクションの札(`CollectionTiles`) | 画像ファイル | キャッシュ | ア | `CollectionTileImageStore` | 消える | ― | 入らない | 持たない(コレクションの id) | ― | 注入できる。**テストホストのアプリは実物の場所** | 署名でファイル名が変わる | 128MB、1 コレクション 2 枚 |
| F9 | コレクション表紙(`CollectionCovers`) | 画像ファイル | 写し(全冊を読み直せば作れる。キャッシュではない) | ア | `CollectionCoverStore`(**直: パスを外が読む**) | 消える | ― | 入らない | 持たない(本の行の id) | シークレットフォルダの本は取り出さない | 同上 | 分離の移行 | 上限なし。行の無いものを起動時に消す |
| F10 | 表紙の元画像(`CollectionCoverSources`) | 画像ファイル | 記録(作り直せない) | ア | `CollectionCoverSourceStore`(**直: パスを外が読む・消すのはメインで同期**) | 消える | ― | 入らない(別の zip) | 持たない(UUID) | 表紙の指定(S4)と同じ | 同上 | ― | 参照の無いものは隔離して 30 日後に消す |
| F11 | 「置き換える」の退避の記録(`FileOperations/replace-backups.json`) | JSON ファイル | 控え(作り直せない) | ア(ただし利用者のファイルの居場所を持つ) | `ReplaceBackupJournal` | 終了時だけ消える(予約時は消さない ―― 終了までの置き換えが要る) | ― | 入らない | 持つが付いていかない(置き換えの最中だけの記録) | ― | 注入できる。テストは別の場所 | ― | 空になったらファイルごと消す |
| F12 | 一時ファイル(`tmp/qooViewer-<pid>`) | 一時ファイル | 一時 | ― | `TemporaryFileStore` | **範囲外**(次の起動で読み戻さない ―― §2) ||||||||
| ― | SwiftData のストアのファイル(`default.store` と `-wal`・`-shm`) | ― | S1〜S10 の入れ物 | ― | `QooViewerApp` | ファイルごと消える | ― | ― | ― | ― | テストはメモリの上 | ― | ― |
| ― | 以前のスマートライブラリの一覧の置き場所(`Caches/SmartLibrary`) | ― | 以前の形の残り | ― | `SmartLibraryCatalog.removeLegacyCache`(起動時に消す) | ― | ― | ― | ― | ― | ― | ― | ― |

#### UserDefaults(アプリのドメイン。すべてのデータの削除ではドメインごと消える ―― 許可の受け渡しの箱 K15 だけ控えて書き戻す)

AP = AppPreferences.swift、SB = SettingsBackup.swift(保存データの JSON の「環境設定」カテゴリ。接頭辞 `qooViewer.pref.` + 名指し、`excludedKeys` と `FolderBookmark` を含むキーは除く ―― SB:27-60)。

| # | 種類(キー) | 役割 | 重さ | 窓口(今) | 初 | JSON | 追 | 秘 | 試 | 版・上限 |
|---|---|---|---|---|---|---|---|---|---|---|
| K1 | 環境設定(`qooViewer.pref.*` の `AppPreferences` の分) | 設定 | ア | `AppPreferences`(注入できる ―― AP:1362)。**直**: static の読み口 4 つは `.standard`(AP:1187・1194・1199・1227)、`RecentFilesStore`(:73-80)・`AppLanguage`(:61-62)がキーを直に読む | 画面ごとの `keys(for:)` だけ消す。保存件数 2 つ・隠す 3 つ・サイドパネルの幅とモード・並べ替えなどは対象外(AP:1599-1626) | 入る(接頭辞)。読み込みは書いてあるキーだけ上書きし、保存件数 2 つは今より大きいときだけ(AP:1784-1785) | 持たない | 判定なし(設定は窓に関わらず書く ―― シークレットウインドウの隠す 3 つ・並べ替えも書く) | 注入できる | 数値は読むところで丸める(`storedDouble`) |
| K2 | 外観の設定(`qooViewer.pref.*`、シークレットの揃いは `.privateWindow`) | 設定 | ア | `AppearanceSettings`(2 組。`AppPreferences` が持つ) | 揃いごとに `allKeys` を消す | 入る(接頭辞) | 持たない | 揃いを分ける(書かないのではなく別のキー) | 注入できる | 丸めて読む |
| K3 | 表示言語の OS のキー(`AppleLanguages`)と印(`qooViewer.pref.appleLanguagesOverrideApplied`) | 設定の写し・印 | ア | `AppLanguage`(**直**: `systemLocale`・`current` は `.standard` ―― AppLanguage.swift:44・62) | 表示言語を戻すと書き直す | `AppleLanguages` は入らない、印は除外(表示言語そのものは K1 で入る) | ― | ― | 一部(`defaults:` を受け取る関数と受け取らない読み口) | ― |
| K4 | 隠し設定(`qooViewer.pref.networkVolumeStagedReading`) | 設定 | ア | `NetworkVolumeReading`(**直**: `.standard` ―― :27) | 対象外 | 入る(接頭辞) | ― | ― | フォルダ単位の見立てで代える | ― |
| K5 | ブックマークの並べ方(`qooViewer.pref.bookmarkSortOption`・`…BookSortOption`) | 設定 | ア | `BookmarkStore`(**直**: `.standard` ―― :80・92・135-152) | 対象外 | 入る(接頭辞)。読み込み後の読み直しは保存先が `.standard` のときだけ(LIES:744-746) | ― | ― | **できない** | ― |
| K6 | フォルダ選択の前回位置・固定の保存先(`qooViewer.pref.last*FolderBookmark`・`fixedExportFolderBookmark.<形式>` と `.path`・`.panelDirectory`) | 控え(固定の保存先は設定) | ア | `LastUsedFolderMemory`(static の 4 つは `.standard`) | 「レイアウト」で固定の保存先だけ | 入らない(`FolderBookmark` の印) | 付いていく(`relocateAll`)。固定の保存先は同定の記録に登録 | 判定なし | 一部 | 段 7 より前のブックマークは記録へ写して消す |
| K7 | キーとマウスの割り当て(`qooViewer.*Bindings.v1` など 6 つ。旧キー 2 つは読むだけ) | 設定 | ア | `KeyBindingStore`。**直**: `SettingsBackup` が同じキー名 6 つを持つ(SB:30-37) | モードごとに既定で上書き保存(消さない) | 入る(名指し)。読み込み後、無いキーは出荷時に戻す | ― | ― | 注入できる | スクロール量は丸めて読む |
| K8 | 履歴(`recentBookEntries`、旧 `recentBookBookmarks`) | 控え | ア | `RecentFilesStore` | ― | 入らない | 付いていく(`relocate(using:)`)、判定で見つからない・ゴミ箱の中の行を落とす | 書かない(`skipsPersistence`)、シークレットウインドウでは表示もしない | 注入できる | 10〜200 件(既定 30)。旧ブックマークは記録へ写して消す |
| K9 | 前回の本(`qooViewer.lastActiveBookPath`、旧 `…Bookmark`) | 控え | ア | `LastActiveBookStore`(**直**: `ContentView` が既定の `.standard` のまま呼ぶ ―― ContentView.swift:1081・1530・1532) | ― | 入らない | 付いていく | 書かない・消さない | 一部 | 旧ブックマークは記録・削除のときに消す |
| K10 | よく使う項目(`qooViewer.fileBrowser.favoriteLocations`) | 設定 | ア | `FavoriteLocationStore` | 対象外 | 入る(「ファイルブラウザ」カテゴリ。足す・上書き) | 付いていく。同定の記録に登録 | 画面の `allowsSaving` で淡色 | 注入できる | ― |
| K11 | 自動リネームの規則・除外(`…autoRename.rules`・`.excludedPaths`) | 設定 | ア | `AutoRenameStore` | 対象外 | 規則だけ入る(除外は入らない) | 規則の対象・除外とも付いていく(除外は記録を使わない) | 確認できず(画面側) | 注入できる | 規則 20・対象 20・除外 2,000 |
| K12 | 自動リネームの実行ログ(`…autoRename.activityLog`) | 控え | ア | `AutoRenameActivityLog` | ― | 入らない | 持つが付いていかない | 判定なし | 注入できる | 500 件 |
| K13 | スマートライブラリの設定(`qooViewer.smartLibrary.store`) | 設定 | ア | `SmartLibraryStore` | 対象外 | 入る(足す・上書き) | 付いていく。同定の記録に登録 | サイドパネルの追加は断る。ほかの入口は確認できず | 注入できる | 読める所だけ読む |
| K14 | シークレットフォルダ(`qooViewer.secretFolders` と印 2 つ) | 設定 | 秘 | `SecretFolderStore`(保存先は省略可、既定はメモリの上だけ) | 対象外(初期設定に戻しても記録が再開しないように接頭辞の外) | 「環境設定」カテゴリと一緒に入る。読み込みは足すだけ(上書きでも外さない) | 付いていく。同定の記録に登録 | 画面で淡色 | 注入できる(テストホストは nil) | 以前の除外フォルダを一度だけ移す |
| K15 | 許可の受け渡しの箱(`qooViewer.grantedFolderBookmarks`) | 控え(全削除をまたぐ運び役) | ア | `FolderAccessStore`。**直**: 全削除が控えて書き戻す(QooViewerApp.swift:584-590) | ― | 入らない | 中身は記録へ写して空にする | 例外(書いてよい) | テストホストは写さない | ― |
| K16 | 以前のフォルダ設定のブックマーク(`qooViewer.folderSettingBookmarks`) | 以前の形の残り(読むだけ) | ア | `LegacyFolderSettingBookmarks` | ― | 入らない | ― | ― | `defaults` を受け取る | 消す所は無い |
| K17 | ファイルブラウザの表示の状態(`qooViewer.fileBrowser.{viewMode,hiddenListColumns,iconSize,lastFolderPath,bulkRename,showsHiddenFiles}`) | 画面の状態 | ア | `FileBrowserState`(窓ごと。**直**: `ContentView` が既定の `.standard` で作る ―― ContentView.swift:195) | 対象外 | 入らない | `lastFolderPath` は開いている窓が付いていったときだけ書き換わる(付け替えの並びに入っていない) | `lastFolderPath`・`bulkRename` は書かない | 一部 | 大きさは丸める |
| K18 | ホームの表示の状態(`qooViewer.welcome.*` 10 個、旧キー 2 つは読むだけ) | 画面の状態 | ア | `WelcomeLibraryState`(窓ごと) | 対象外 | 入らない | ― | 判定なし(ホームのモードもシークレットウインドウから書く ―― 利用者の決定 2026-11-03) | 注入できる | 幅・大きさは丸める |
| K19 | スマートライブラリの表示の状態(`qooViewer.smartLibrary.{selectedShelf,…}`) | 画面の状態 | ア | `SmartLibraryViewState`(窓ごと。**直**: `ContentView` が既定で作る ―― :166) | ― | 入らない | ― | 判定なし | 一部 | 丸める |
| K20 | コレクション表紙の抽出の控えと印(`qooViewer.collections.*`) | 控え・印 | ア | `CollectionCoverExtractor`。**直**: `PageOrder.retiredSettingKey` を読む(:767) | 対象外(接頭辞の外) | 入らない | 控え(本のパス)は付いていく(`relocateBooksChangedWhileDisabled`) | ― | 注入できる(テストホストは控えを書かない) | 控え 500 冊を超えたら全冊の作り直しの印 |
| K21 | メタデータの規則の以前のキー(`qooViewer.metadata.*`) | 以前の形の残り | ア | `MetadataRulesStore`(引き継いで消す) | ― | 入らない | ― | ― | テストホストは nil | ― |
| K22 | ストアの世代(`qooViewer.store.schemaGeneration`) | 印 | ア | `StoreSchemaGuard`(呼び出しは `QooViewerApp` で `.standard`) | ― | 入らない | ― | ― | 関数は保存先を受け取る | 大きいほうを残す |
| K23 | 全削除の予約(`qooViewer.pendingStoreReset`・`pendingFullReset`) | 印 | ア | `QooViewerApp` | ― | 入らない | ― | ― | 実行の関数は保存先を受け取る | ― |
| K24 | メインウインドウの枠(`qooViewer.mainWindowFrame`) | 画面の状態 | ア | `ContentView`(ContentView.swift:1240-1282)。**直**: `QooViewerApp` が同じ文字列を 5 か所で読み書き(QooViewerApp.swift:130・2258・2486・2539-2541・2613-2615) | ― | 入らない | ― | 主ウインドウだけが書く | **できない** | ― |
| K25 | 環境設定で開いていた画面(`qooViewer.settings.selectedPane`) | 画面の状態 | ア | **直**: `SettingsView` の `@AppStorage`(:37)と `SettingsNavigator` の `.standard`(:97・105) | ― | 入らない | ― | ― | できない | ― |
| K26 | リソースモニタの畳み(`qooViewer.resourceMonitor.collapsedGroups`) | 画面の状態 | ア | **直**: `ResourceMonitorView` の `@AppStorage`(:71) | ― | 入らない | ― | ― | できない | ― |
| K27 | 表の列の幅と並び(`NSTableView` の `autosaveName` 3 つ) | 画面の状態 | ア | AppKit | **範囲外**(AppKit が形と時期を決める ―― §2) |||||||
| K28 | 読むだけ・登録だけのもの(`AppleInterfaceStyle`・`NSInitialToolTipDelay` の `register`・Sparkle 自身のキー) | ― | ― | ― | **範囲外**(アプリが永続化するものではない。Sparkle は外の部品で、保存の仕方を持つのは Sparkle ―― `SUFeedURL` を起動のたびに消すのは `AppUpdater` の設定の検査で、保存の窓口ではない) |||||||
### 5.3 S1〜S10 の操作ごとの窓口(今 → 後)

「後」の窓口の関数は、引数・戻り値を `@Model` ではなく値の型にする(V10)。下の表はどの窓口が持つかだけを書く。

「直」= ストアを通らず `ModelContext` を使う所(今)。**後はすべて右端の窓口だけ**。量は 1 万冊(読書位置は保持冊数の上限 ―― 既定 500、
最大 2,000)での、メインの上の読み出し・保存の回数。

#### S1 読書位置(`BookReadingState`) ―― ユーザーデータ

| 操作 | 今 | 後 | 量(後) |
|---|---|---|---|
| O1 1 冊ぶんを読む | **直**: `ViewerViewModel.init`(絞り込み → 全件)・`ContentView.resolveLastActiveBookURLIfUnchanged`(全件)・`LayoutStore.lastShownDisplaySettings`(全件。書き出しのウインドウは本ごとに呼ぶ) | `ReadingStateStore` | 写し(辞書)を 1 回作り、以後は辞書を引くだけ。開くときの取り出しは今のまま(絞り込み → 見つからなければ写し) |
| O2 全件・横断で読む | **直**: `KnownBooks.collect`・`collectWithoutFeatures`・`BookRecordRelocator.allReadingStates`(ファイルの変化の知らせのたび)・`SmartLibraryCatalog.gatherOnMain`・保存データの書き出し | `ReadingStateStore`(本の ID の集合・進み具合の値の写し) | 写しから。全件の読み出しは写しを作るときの 1 回 |
| O3 書く・作る | **直**: `ViewerViewModel.init`(作る・指紋)・`persistState`(位置・表示設定)・`loadCurrentSpread`(最後のページの印)・保存データの読み込み | `ReadingStateStore` | 1 冊ぶん。保存は 0.4 秒のまとめ(今のまま) |
| O4 1 冊ぶんを消す | **直**: `BookSavedDataEraser`(まとめて。`.bookReadingStatesDidDelete` を出す)・`ViewerViewModel` の差し替え(知らせなし)・`discardReadingState`(知らせなし) | `ReadingStateStore`(M2 の削除から) | まとめて消して保存 1 回 |
| O5 すべて消す | 無い(すべてのデータの削除はストアのファイルごと) | 同じ | ― |
| O6 付け替える | **直**: `BookRecordRelocator.relocateReadingStates`(アプリの中・外の移動と、`AppState` の開くとき) | `ReadingStateStore`(M2 から) | 写しから。保存 1 回 |
| O7 ページの鍵 | 付け替え: 上の O6 の中で `PageKeyRelocation`。古い鍵の直し: **しない**(レイアウト・ブックマークだけ) | 付け替えは同じ。直しは今のまま**しない**(2026-09-21 より前に移したフォルダの本の古いデータだけで、合わなければ番号へ落ちる ―― R0) | ― |
| O8 同定の記録への補完 | 補完の条件に入らない(読書位置だけの本は補完しない) | 同じ | ― |
| O9 書き出し(JSON) | **直**(全件) | `ReadingStateStore` | 写しから |
| O10 読み込み(JSON) | **直**(足す・上書き。途中で譲るたびに保存して取り直す) | `ReadingStateStore` | 譲るたびの保存は今のまま |
| O11 取り消し | 取り消せない(掃除のウインドウの確認文「取り消せません」) | 同じ | ― |
| O12 自動で消える | **直**: `LibraryDataPruner`(新しい行を作ったときだけ、古い順、開いている本を除く。知らせなし)。起動時の本でないフォルダの掃除(削除役から) | `ReadingStateStore`(上限)・M2(掃除) | 上限を超えたときだけ古い順に読む(今のまま) |
| O13 知らせ | 消したとき `.bookReadingStatesDidDelete`(削除役だけ)。表示設定が変わったとき `LayoutStore.lastShownDisplaySettingsDidChange`(ビューアが出す) | `ReadingStateStore` が出す(名前と userInfo は今のまま。出す契機は §9 の V2) | ― |

#### S2 ブックマーク(`Bookmark`) ―― ユーザーデータ

| 操作 | 今 | 後 | 量(後) |
|---|---|---|---|
| O1 1 冊ぶんを読む | `BookmarkStore.bookmarks(forBookID:)`。**直**: `ViewerViewModel.init`・`reloadBookmarks`(全件) | `BookmarkStore` | 写しから(今のビューアは開くたび・知らせのたびに全件を読む) |
| O2 全件・横断 | `BookmarkStore.groups`・`knownBookIDs` | 同じ | 同じ |
| O3 書く・作る | `addBookmark`・`addBookmarks`・`rename`・`renameBookmarks`。**直**: `ViewerViewModel.addBookmark(atIndex:)`・`importAutoTOCEntries`・`resolveKeys` の保存(init・`reloadBookmarks`) | `BookmarkStore` | 1 冊ぶん、保存 1 回 |
| O4 1 冊ぶんを消す | `delete`・`deleteAllBookmarks(forBookID:)`・`deleteRecording`。**直**: `ViewerViewModel.init` の差し替えの後始末(次のコマで知らせ) | `BookmarkStore` | 同じ |
| O5 すべて消す | `deleteAllBookmarks()` | 同じ | ― |
| O6 付け替える | `applyBookRelocation` | 同じ(M2 から) | 同じ |
| O7 ページの鍵 | 付け替えの中で `PageKeyRelocation`、古い鍵の直し `repairStalePageKeys`、番号の振り直し `resolveKeys`(静的。保存は呼び出し側)・`renumberBookmarks` | `resolveKeys` の保存もストアの中へ | 同じ |
| O8 補完 | `backfillFileNodeIdentifier`(行があれば) | M2 の補完の 1 つの条件 | ― |
| O9・O10 JSON | ストアの関数で | 同じ | ― |
| O11 取り消し | `deleteRecording` / `restore`(`DataUndoStack`) | 同じ | ― |
| O12 自動で消える | 自動では消えない。差し替え検知で鍵の無い分だけ(ビューア、直) | `BookmarkStore` | ― |
| O13 知らせ | `.bookmarksDidChange`(ストアとビューアが出す) | ストアだけが出す(名前・userInfo・出す契機は今のまま) | ― |

#### S3〜S7 レイアウト(`BookLayoutSettings`・`PageLayoutOverride`・`PageRotationOverride`)

**今もすべて `LayoutStore` だけが書く**(直のアクセスは無い)。違いは読書位置を読む `lastShownDisplaySettings` だけで、`ReadingStateStore` へ移す。

| 種類 | 消す(1 冊) | JSON | 「知っている本」に数えるか(今) | 自動で消える |
|---|---|---|---|---|
| S3 狭義のレイアウト(ユーザーデータ) | 「レイアウトを削除」・差し替えの「破棄」・書き出し後・上書きの読み込みの前 = `discardPageLayout`。本ごとの保存データの削除 = `deleteLayoutRow`(行ごと) | 入る | 数える(`layoutBookIDs`) | 本でないフォルダの掃除 |
| S4 表紙の指定(アプリ内。元画像のファイルは作り直せない) | `discardPageLayout` では残る。`deleteLayoutRow` で消える | 入らない(`holdsNonExportedData`。コレクション表紙は別の zip) | 書き出し用のカバー・コレクション表紙は数える(`coverOverrideBookIDs`・`shelfCoverBookIDs`)。**切り出し位置だけの行は数えない** | 参照の無い元画像は起動時に隔離してから消す(`sweepOrphanedShelfCoverImages`) |
| S5 補正と記録の印(補正はユーザーデータ、指紋・印はアプリ内) | `discardPageLayout` では補正は残り、印(取り込み済み)は消える | 補正は入らない | **数えない**(`isBookLevelSettingEmpty` は狭義の 3 項目だけを見る) | 同上 |
| S6 ページ単位のレイアウト(ユーザーデータ) | `discardPageLayout`・`deleteLayoutRow` | 入る | 数える | 同上 |
| S7 ページの向き(ユーザーデータ) | 同上 | 入る(`rotations`) | 数える | 同上 |

**後**: 「知っている本」の列は、V5(2026-12-07 に決定)で 1 つの基になり、S3〜S7 のどれか 1 つでも行がある本は数える(補正・切り出し位置・指紋・印だけの本も)。

知らせ: `.layoutDataDidChange`(ストアが出す。ビューアと「ブックマーク・レイアウトの編集」も、操作したページを伝える `focusPageKey` 付きで同じ名前を出す ―― データの書き込みではなく画面の合図なので、今のまま)。

#### S8 メタデータ(`BookMetadata`)

**今もすべて `BookMetadataStore` だけが書く**。ファイル名から値を作って書くのは `MetadataGenerator` だけ(CLAUDE.md)。直した欄・ロック・ルールセットのある行は
ユーザーデータ、読みだけの行(`isParsedOnly`)はアプリ内(起動時に母体の外のものを消す ―― `pruneParsedOnlyRows`)。`modelContext` を公開している
(`let`)のは直す(`AppState` が借りて読書位置を付け替えている ―― 表 D)。知らせ: `.bookMetadataDidChange`・`.bookMetadataUnlockedRowsRelocated`・`revision`。

#### S9 コレクション(`BookLibrary`・`BookCollection`・`CollectionItem`) ―― アプリ内

**今もすべて `CollectionStore` だけが書く**。本ごとの行(`CollectionItem`)は M3 の約束に入る(付け替え・削除・知っている本・補完)。グループ・
コレクションの操作は本ごとではないので約束の外。機能が OFF の間は `CollectionItem` を読まない(表 0 の X6)。知らせ: `.collectionsDidChange`・
`revision`・`libraries`(`CollectionStore` は `AppStores.allObjectWillChangePublishers` に入れない ―― CLAUDE.md)。

#### S10 同定の記録(`FileRecord`) ―― アプリ内

**今もすべて `FileRecordStore` だけが書く**(PR #5)。振る舞いは網羅表のとおりで変えない。共通化で変えるのは、ほかのストアが持つ「行があれば
記録へ補完」の 4 つの関数を M2 の 1 つにすることと、`StoredBookLocator` がどれかのストアから記録の窓口を借りている所(StoredBookLocator.swift:55)を
M2 から受け取る形にすることだけ。

### 5.4 表 E: 写し・知らせの受け手 × データの種類

共通化の後も、**書いたストアが今と同じ名前・同じ userInfo の知らせを出し、受け手は今と同じに読み直す**(R4)。この表は、窓口を移したときに
知らせが途切れないことを確かめる行の一覧(テストは §11)。

| 受け手 | S1 読書位置 | S2 ブックマーク | S3〜S7 レイアウト | S8 メタデータ | S9 コレクション |
|---|---|---|---|---|---|
| `ViewerViewModel`(開いている本) | `.bookReadingStatesDidDelete` で書くのを止める | `.bookmarksDidChange` で読み直す(自分の出したものは飛ばす) | `.layoutDataDidChange` で読み直す | `.bookMetadataDidChange` で題を出し直す | ― |
| `BookmarkStore`(自分の写し) | ― | `.bookmarksDidChange`(ほかが出したもの)で全件を取り直す ―― **ビューアが直に書かなくなれば、ほかが出す所は無くなる**(§9 の V1) | ― | ― | ― |
| ブックマーク・レイアウトの編集(`BookmarkListView`・`BookLayoutEditorViewModel`・`BulkRenameBookmarksSheet`) | `lastShownDisplaySettingsDidChange` で最後の向きを読み直す | ストアの `groups` / `bookmarks` を読む | `.layoutDataDidChange` | ― | ― |
| 表紙の指定(`CoverOverrideController`)・コレクションの画面(`CollectionDetailView`・`CollectionGridView`)・インスペクタ(`HomeInspectorBookView`)・スマートライブラリの画面 | ― | ― | `.layoutDataDidChange` | インスペクタ・スマートライブラリはストアを読む | `revision` |
| コレクション表紙の抽出(`CollectionCoverExtractor`) | ― | ― | `.layoutDataDidChange` | ― | `.collectionsDidChange` |
| ファイルブラウザのサムネイル(`FileBrowserThumbnailProvider`) | ― | ― | `.layoutDataDidChange` | ― | `$revision` |
| メタデータ生成(`MetadataGenerator`)・メタデータの編集(`MetadataEditorView`)・本の題名(`BookTitleResolver`)・サイドパネルの木(`SidePanelLibraryTreeModel`) | ― | ― | ― | `.bookMetadataDidChange`・`revision`(生成は `.bookMetadataUnlockedRowsRelocated` も) | サイドパネルの木は `$revision`・`$libraries` |
| スマートライブラリの一覧(`SmartLibraryCatalog`) | 知らせは無い。組み直すたびに全件を読む | ― | ― | `$revision` | ― |
| シークレットフォルダの設定(`SecretFolderSettingsView`) | ― | `.bookmarksDidChange` | `.layoutDataDidChange` | `.bookMetadataDidChange` | `.collectionsDidChange`(どれも「消せる保存データがあるか」を数え直す) |
| ホームメニュー(`HomeMenuDirectoryStore`)・メタデータの母体の記録(`AppStores`) | ― | ― | ― | ― | `$revision`・`$libraries` |
| 移動に付いていく画面(書き出し・表紙の指定・取り消しの控え・「場所を指定…」・ブックマークの一覧・一括の名前の変更・メタデータの編集・インスペクタの欄) | `.booksDidRelocate`(`BookRelocationNotice`。付け替えが済んだ後に M2 が出す ―― 今の `BookRecordRelocator` と同じ) |||||

UserDefaults・ファイルの種類の受け手(持ち主が `@Published`・知らせで伝える。共通化の後も同じ):

| 種類 | 知らせ | 受け手 |
|---|---|---|
| K1 環境設定 | `@Published`・`objectWillChange`、`recentFilesLimitDidChange`(`.standard` のときだけ) | 画面全般、メニューバー(`AppStores`)、`MissingFolderSettings`、`RecentFilesStore.applyLimit` |
| K6 フォルダ選択の前回位置 | `LastUsedFolderMemory.didRelocate` | `LayoutSettingsView`・`BookExportFormatSettingsView` |
| K7 割り当て・K8 履歴 | `@Published`・`objectWillChange` | メニューバー(`AppStores`) |
| K10 よく使う項目 | `@Published items` | `AutoRenameService`・`FileBrowserVideoThumbnailWarmer`・`AppStores` |
| K11 自動リネームの規則・除外 | `@Published` | `AutoRenameService`・`AppStores` |
| K13 スマートライブラリの設定 | `@Published` | `SmartLibraryCatalog`・`AppStores` |
| K14 シークレットフォルダ | `@Published`・`SecretFolderStore.didChange` | `MetadataGenerator`・`SmartLibraryCatalog`・`MetadataEditorView`・`AppStores` |
| K25・K26(`@AppStorage`) | SwiftUI が外からの変更も拾う | 環境設定・リソースモニタ |
| F1 メタデータの規則 | `rulesDidChange`(規則の hash が変わったとき) | `MetadataGenerator` |
| F3 母体の記録 | `changes`(ファイルを書き終える前に出る) | `MetadataGenerator` |
| F4 スマートライブラリの一覧 | `@Published books`・`revision` | スマートライブラリの画面 |
| F9 コレクション表紙 | 持ち主は知らせない(抽出役が `collectionStore.setCoverReady` を呼ぶ) | `CollectionStore` の `revision` |
| F10 表紙の元画像 | 持ち主は知らせない(`LayoutStore` が `.layoutDataDidChange`) | 表 E の上の受け手 |

### 5.5 決まり(表 B・C のマスはこの決まりから導き、今の動きと照らして書く)

| # | 決まり | 出典 |
|---|---|---|
| R0 | **まれな出来事は、アプリ内なら範囲外、ユーザーデータなら今のまま(何も変えずに見せる)。新しい動き・状態を導かない** | `design-for-realistic-use-not-rare-cases`、網羅表 R0 |
| R1 | **作り直しで利用者に見える結果を変えない。** 変えるマスは §9 にすべて並べ、(a) 仕様に反する (b) 現実でユーザーデータに触れる (c) CLAUDE.md・docs の決まりに反する、のどれに当たるかを書いて合意したものだけ | `review-findings-triage-gate` |
| R2 | **保存先に触る(作る・書く・消す・保存する)のは、その種類の窓口だけ**(表 A)。窓口の外は窓口の関数を呼ぶだけ。窓口は保存先の部品(M5)だけを使う | M1・M5 |
| R3 | **本 1 冊ぶん全部に当てる操作は M2 で 1 回だけ書き、5 つのストアに同じ順で当てる**(付け替え・削除・保存データを持つ本・同定の記録への補完・古い鍵の直し) | M2・M3 |
| R4 | **書いたストアが知らせを出す。** 名前・userInfo(本の ID・付け替えた本の集合)は今のまま。受け手は表 E のまま | docs/06「通知と自己エコー」 |
| R5 | **書いてよいかは表 0 のとおり、今と同じ所が止める** | CLAUDE.md「Private windows record nothing」「Secret folders」 |
| R6 | **機能が OFF の間も、保存データを正しく保つ仕事(付け替え・削除・保存データを持つ本・読み込み・すべてのデータの削除)は続け、機能だけの仕事は止める** | CLAUDE.md「The whole library feature can be switched off at run time」 |
| R7 | **開いている本の行は、ほかの所が消したら知らせ、ビューアは以後書かない。** 保持冊数の上限は開いている本を消さない。外での移動の付け替えは閉じるまで待ち、アプリの中の操作は断る | docs/06 の規約 9、網羅表 R12 |
| R8 | **書く前に待つ所は、待った後に今の状況(機能の旗・行の有無・本の ID の付け替え)で決め直す** | CLAUDE.md「re-checks it after every await」、`BookRelocationNotice` |
| R9 | **メインの負担**: 全件の読み出しは写しを作るときの 1 回。1 冊ぶんの書き込みで全件を読み直さない。まとめて書くときは保存 1 回。ファイルに触る手がかりはメインの外で作ったもの(`sourceFacts`・`BookRowAnchors`)だけを使う | `main-thread-cost-check-per-function`、CLAUDE.md「Saved-data rows get their fingerprint … from `MangaBook.sourceFacts`」 |
| R10 | **全件を読んでから Swift の側で選ぶ**(`#Predicate` で絞らない)。読書位置の開くときの取り出しだけは今の「絞り込み → 見つからなければ全件」を残す(結果は全件と同じ ―― ViewerViewModel.swift:644-660 のコメント) | docs/06 の規約 3 |
| R11 | **保存の失敗は `lastSaveErrorMessage` に残して `NSLog` し、画面には出さない**(行はメモリの上で変わったままで、次の保存で書かれる) | docs/06 の規約 7 |
| R12 | **保存先の形を変えない**: キー名・ファイル名・置き場所・JSON の形・`@Model`・保存データの JSON(`formatVersion` 7)・`StoreSchemaGuard` の世代 | M8、CLAUDE.md「The saved-data JSON is a backup」 |
| R14 | **機能が持つ値は写し。** 新しい値は、今と同じ知らせ・`revision`(表 E)を受けて窓口から取り直す。行のオブジェクトの同一性に頼らない(今 SwiftData の行を共有していることで「書いた値がほかの画面の持つ行にも見える」所は、知らせで取り直す形にする ―― 表 E の受け手がそのまま取り直しの契機) | M1d、目的 |
| R13 | **テストは共有の状態に触らない。** すべての窓口は、保存先の部品を差し替えてテストの口(`InMemoryLibrary`・`AppStoresHarness`)で組み立てられ、テストホストのアプリは実物の保存先へ書かない | CLAUDE.md「Tests must never touch shared state」、`launch-work-runs-in-test-host` |

---

## 6. 表 B: 出来事 × データの区画(データに何が起きるか)

**共通化の後も、マスの結果は今と同じ**(R1)。今と変わるマスは「→ V#」で §9 を指す。根拠の行番号は 2026-12-07 の main(`215c2b62`)。
VVM = ViewerViewModel.swift、LIES = LibraryImportExportService.swift、AS = AppStores.swift、LS = LayoutStore.swift。

### 6.1 表 B-1: 本ごとの保存データ・コレクション・同定の記録(SwiftData)

| 出来事 | 現実 | S1 読書位置 | S2 ブックマーク | S3〜S7 レイアウト(狭義・表紙の指定・補正と印・ページ単位・向き) | S8 メタデータ | S9 コレクション | S10 同定の記録 |
|---|---|---|---|---|---|---|---|
| E1a 本を開く(初めて) | 起きる | 作る(表示設定は環境設定の既定、指紋を記録。保存は 0.4 秒のまとめか自動保存 ―― VVM:749-771)。最初の見開きの後で保持冊数の上限を見る(VVM:1303-1312) | EPUB の目次・PDF のアウトラインを、ブックマークが無いときだけ取り込む(VVM:2441-2481) | EPUB・PDF の向き・見開きを一度だけ取り込む(`importSourceLayoutIfNeeded`、印 `didImportSourceLayout`)。ComicInfo の向きも(利用者が向きを変えていればそちらを記録) | ファイルの書誌を、行が無いとき・ロックされていないときだけ取り込む(`importSourceMetadata`)。メタデータ生成へ開いたことを知らせる | ― | 登録する(`register`。通常の窓で、ゴミ箱の中でない本だけ ―― AppState.swift:1737-1744) |
| E1b 本を開く(知っている本) | 起きる | 記録の位置から開き、指紋を記録し直す | 鍵を解いて番号を振り直し、変われば保存(知らせなし ―― VVM:589-595) → V1 | 保存済みのとおり当てる。外で動いていた本は付け替える(E5) | 同上 | 同上 | 外で動いていれば付け替え・補完(E5) |
| E1c 本を開く(中身が差し替わった) | 起きる | 消して作り直す。先頭から開き、表示モード・読み方向・拡大縮小は引き継ぐ。確認は出さない(VVM:716-755)。**知らせを出さない**(同じ本を別の窓が開いていれば、その窓は消えた行へ書く) → V2 | 今の中身に鍵が無いものだけ消す。次のコマで知らせ(VVM:729-744) | レイアウト側の指紋で判定し、確認ダイアログ(そのまま使う = 指紋を記録し直す / 破棄 = 狭義のレイアウト・ページ単位・向き・取り込みの印を消し、表紙の指定・補正は残す ―― `discardPageLayout`)。答えるまでレイアウトは当てない(VVM:3604-3606・3681-3703) | 変えない | 変えない | 変えない |
| E2・E3 その機能で書く・消す | 起きる | 表 C の各行 |||||||
| E4 ほかの所が本ごとの保存データを消す(掃除のウインドウ・シークレットフォルダの設定・本でないフォルダの掃除・置き換えでゴミ箱へ行かなかった本) | 起きる | 消す。`.bookReadingStatesDidDelete` を出し、開いているビューアは以後書かない(BookSavedDataEraser.swift:140-156) | 全部消す(`deleteAllBookmarks(forBookID:)`) | 行ごと消す(`deleteLayoutRow` ―― 表紙の指定・補正も。表紙の元画像のファイルは次の起動で参照の無いものとして隔離) | 消す | 登録を外す(表紙の JPEG も) | 消さない(次の起動の掃除で、どこからも指されていなければ消える) |
| (E4 の続き) | | ページ一覧のキャッシュも消す(BookSavedDataEraser.swift:124-127)。**取り消せない**(確認文「取り消せません」) |||||||
| E5 本が動く(アプリの中・外で見つかる・開いて見つかる・「場所を指定…」) | 起きる | 付け替える。移った先に行があれば付け替えない(`BookRelocationPlan.moves`)。フォルダの本は `lastPageKey` も(BookRecordRelocator.swift:160-177) | 付け替える(ページの鍵も) | 付け替える(表紙の鍵・ページ順の鍵・ページ単位・向きの鍵も ―― `relocatePageKeys`) | 付け替える | 付け替える(ファイル名から決まるキャプションも) | 付け替える(網羅表のとおり) |
| (E5 の続き) | | **付け替えの道が 2 本ある**: アプリの中・外で見つかった移動は `BookRecordRelocator.apply`(順: ブックマーク → レイアウト → メタデータ → コレクション → 読書位置 → 表紙の抽出の控え)、開いて見つかった移動は `AppState`(順: レイアウト → ブックマーク → メタデータ → コレクション → 読書位置。表紙の抽出の控えは付け替えない)→ V4。開いている本は外の移動を閉じるまで待ち、アプリの中の操作は断る(網羅表 R12)。シークレットウインドウでは開いて見つかった移動を付け替えない(表 0) |||||||
| E6 アプリの置き換え(元の本はゴミ箱へ) | 起きる | 置き換えられた本の保存データは、元の本と一緒にゴミ箱の中のパスへ付け替わり、⌘Z で戻る。ゴミ箱へ行かなかった物は E4 と同じに消す(BookRecordRelocator.swift:71-80・121-134) |||||||
| E7 上限・掃除で自動に消える | 起きる | 保持冊数の上限: 新しい行を作ったときだけ、古い順、開いている本を除く。知らせなし(LibraryDataPruner)。本でないフォルダの掃除(E4) | 自動では消えない(本でないフォルダの掃除だけ) | 同左。表紙の元画像の孤児の隔離(起動時) | 読みだけの行で、母体に無いものを起動時に消す(`pruneParsedOnlyRows`) | 自動では消えない(見つからない本は尋ねる ―― `MissingBooksCleanupSheet`) | 起動時に、どこからも指されていない記録を消す(`pruneUnreferenced`。残す本は「保存データを持つ本」→ V5) |
| E8 保存データの JSON の読み込み(足す) | 起きる | 行が無い本だけ入れる(LIES:833・844-857)。リンク・ゴミ箱の中の本は入れず数える | 同じページ番号のものは入れない。既存の行に同定の補完 | 本全体の設定は空のときだけ、ページ単位・向きはまだ無い鍵だけ(LIES:1325-1369) | 行が無い本・読みだけの行の本だけ(LIES:909・918-920) | 同じ名前のグループ・コレクションへ合流。同期しているコレクションへは足さず数える(LIES:1034-1131) | 見つかった本を登録する |
| E8 保存データの JSON の読み込み(上書き) | 起きる | 既存の行の欄をその場で書き換える(消さない ―― LIES:832-843)。**開いているビューアは気づかず、次のページ送りで位置を書き戻す**。知らせなし。保持冊数の上限は見ない | その本の分を消してから入れる(LIES:1243-1244) | 狭義のレイアウトを消してから入れる(`discardPageLayout`。表紙の指定・補正は残す) | 書き換える(ロックした行も ―― `onlyIfUnlocked` は false) | すべて消してから作る(`deleteAll`、表紙のファイルも ―― LIES:1018-1020) | 同上 |
| (E8 の続き) | | StackNest の本は全カテゴリで外す(LIES:563-585)。**シークレットフォルダの本は外さない**(CollectionStore.swift:1075-1077「読み込みは特別扱いしない ―― 決定 13」)。途中で譲る(200 件ごと)とき、読書位置は保存して取り直す |||||||
| E9 保存データの JSON の書き出し | 起きる | 入る(全件) | 入る | 狭義・ページ単位・向きは入る。表紙の指定・補正は入らない(`holdsNonExportedData`。コレクション表紙は別の zip) | 入る | 入る | 入らない(識別子だけ ―― 番号を書き、デバイス番号は 0) |
| E10 取り消し・やり直し | 起きる | 取り消せる削除は無い | 削除を取り消せる(`deleteRecording`/`restore`。同じページにあれば黙って飛ばす) | 取り消せない(確認文で言う) | 窓の中だけの取り消し(メタデータの編集の欄の直し・作り直し)。削除は取り消せない | 削除・外す・見つからない本の掃除を取り消せる(戻せなかったものは一覧) | ― |
| E11 すべてのデータを削除 | まれ(利用者が選ぶ) | ストアのファイルごと消える(終了時。許可の印だけ箱へ書き出して次の起動で取り込み直す) |||||||
| E12 初期設定に戻す | 起きる | 触れない(SwiftData は設定ではない) |||||||
| E13 起動(移行・掃除) | 起きる | ― | ― | 表紙の分離の移行(`migrateCoverSeparation`。コレクション機能が ON のとき) | 下書きの移行・読みだけの行の掃除 | 既定のグループを作る・既定の名前と重なるグループの名前を変える・表紙の保存の移行と孤児の掃除(ON のとき) | 世代 9 より前のストアの手がかりを写す(`StoreHintMigration`)・判定を始める・掃除 |
| (E13 の続き) | | 本でないフォルダの掃除は、許可の解決を最大 10 秒待ってから(AS:428-443)。記録の掃除とは別の仕事で、どちらが先に終わるかは決まっていない。テストホストではどれも走らない(`runsLaunchSweeps` = false)。**ただし `ensureDefaultLibrary`・表紙の分離と保存の移行・孤児の掃除はテストホストでも走る**(実物のアプリのストアに対して) → 点検表 |||||||
| E14 キャッシュの削除 | 起きる | 触れない |||||||
| E15 保存の失敗 | まれ | 今: 行はメモリの上で変わったまま、次の保存で書かれる。失敗を記録するのは `LayoutStore`・`BookMetadataStore` だけ(ほかは `try?` で捨てる)→ V3 |||||||
| C1 同じ本を 2 つの窓で開いている | 起きる | 位置は最後に書いた窓のもの。表示設定は変えた窓だけが書く。ほかの窓の変更は読み直さない(VVM:2906-2921) | 知らせで両方が読み直す | 知らせで両方が読み直す | 知らせで題を出し直す | ― | ― |
| C2 開いている本の行を、ほかの所が消す・上書きする・付け替える | 起きる(消す)/ まれ(上書き・差し替え) | 消す(E4): 書くのを止める。上限: 開いている本は消さない。上書き(E8): 気づかず書き戻す(R0 ―― 今のまま)。別の窓の差し替え(E1c): 知らせが無い → V2。付け替え: 閉じるまで待つ | 知らせで読み直す | 知らせで読み直す(差し替えの確認中は当てない) | 知らせで題を出し直す | ― | ― |
| C3 書く前に待つ間の変化 | まれ | 表 C の各行(待つ所は機能ごと) |||||||
| C4 書いた直後に写しを持つほかの画面が読む | 起きる | 写しは無い(読むたびに全件) → M1a で写しを持つ | ビューアが直に書いた分は、知らせを受けた `BookmarkStore` が全件を取り直すまで写しが古い → V1 | 書いたストアが写しをその場で直す | 同左(控えと revision) | 同左 | 同左 |
| C5 消す → 取り消す の間に本が動く | まれ | ― | 控えが付け替えに付いていく(網羅表 B4) | ― | ― | 控えが付いていく(移った先に行があれば書き換えない) | ― |
| C6 すべてのデータの削除を予約してから終了するまでの書き込み | まれ | ストアのファイルは終了時に消えるので、その間の書き込みも消える(予約したとき・終了時・次の起動の 3 回確かめる) |||||||

### 6.2 表 B-2: 設定・控え・画面の状態・印・ファイル

区画(表 A の役割でまとめた): **設定** = K1〜K5・K7・K10・K11・K13・K14・F1 / **控え** = K6・K8・K9・K12・K15・F11 / **画面の状態** = K17〜K19・K24〜K26 /
**印と以前の形** = K16・K20〜K23・F2 / **写し** = F3・F4・F9 / **キャッシュ** = F5〜F8 / **表紙の元画像** = F10。区画の中で違う種類は名指しで書く。

| 出来事 | 現実 | 設定 | 控え | 画面の状態 | 印と以前の形 | 写し | キャッシュ | 表紙の元画像 |
|---|---|---|---|---|---|---|---|---|
| E2・E3 その機能で書く・消す | 起きる | 表 C の各行 ||||||||
| E4 本ごとの保存データの削除 | 起きる | ― | 履歴は、シークレットフォルダの設定の削除で一緒に消す(SFS:263) | ― | ― | ― | その本のページ一覧のキャッシュ(F5)を消す | 行ごと消えた表紙の指定の画像は、次の起動で参照の無いものとして隔離 |
| E5 本・フォルダが動く | 起きる | K10・K11・K13・K14 は付け替える(同定の記録に登録)。K1・K2・K7 はパスを持たない | K6・K8・K9 は付け替える。K12(実行ログ)・F11 は付け替えない | K17 の最後のフォルダは開いている窓が付いていったときだけ | K20 の控え(本のパス)は付け替える(M2 から) | F3 は付け替える。F4 は探し直す(次の保存で直る)。F9 は持たない | F5・F6 は付いていかない(鍵が本のパスの hash。古いものは刈り込みで消える)。F7 は同じボリュームではそのまま当たる | 持たない |
| (E5 の続き) | | 付け替えは `AppStores.handleFileSystemChange` が種類を名指しで並べて呼ぶ(AS:752-774)→ 後は登録表(M4)を回す(V7) ||||||||
| E7 上限・掃除 | 起きる | K11: 規則 20・対象 20・除外 2,000 | K8: 件数の上限で古い行から。K12: 500 件 | ― | ― | ― | F5: 50MB、F6・F7: 200MB、F8: 128MB(古いものから 8 割まで) | 参照の無いものは隔離して 30 日後に消す |
| E8 保存データの JSON の読み込み | 起きる | K1・K2: 書いてあるキーだけ上書き(数値は読むところで丸める。保存件数 2 つは下げない)。K7: 上書き、無いキーは出荷時に戻す。K10・K11・K13: 足す・上書き。K14: 足すだけ。F1: 規則の差分を置き換える。「環境設定」は書き出しの既定が OFF、読み込みの既定が「無視」 | 入らない | 入らない | 入らない | 入らない | 入らない | 入らない |
| E9 保存データの JSON の書き出し | 起きる | K1・K2・K4・K5(接頭辞)・K7(名指し)・K10・K11 の規則・K13・K14・F1 の規則の差分。K3 の `AppleLanguages`・印、K6 は入らない | 入らない(許可・履歴・前回の本はその Mac でしか意味が無い ―― CLAUDE.md) | 入らない | 入らない | 入らない(作り直せる) | 入らない | 入らない(別の zip) |
| E10 取り消し | 起きる | ― | K8 の履歴の削除を取り消せる | ― | ― | ― | ― | ― |
| E11 すべてのデータを削除 | まれ | 消える(ドメインごと。F1 はフォルダごと) | 消える。**K15 だけ控えて書き戻す**。F11 は終了時だけ消す(予約時は消さない) | 消える | 消える | 消える | 消える(予約時にも消す) | 消える |
| (E11 の続き) | | 消す一覧を `ResetDataSettingsView.performReset`(予約時)と `QooViewerApp.performPendingStoreResetIfNeeded`(終了時・次の起動)の 2 か所に並べている(QooViewerApp.swift:564-566 のコメントが、片方だけに入っていなかった過去を書いている)。AppKit の表の列(K27)・一時ファイル(F12)は一覧に無い → 後は登録表(M4)から作る(V7) ||||||||
| E12 初期設定に戻す | 起きる | K1: 画面ごとの `keys(for:)` だけ消して既定を書き戻す。K2: 揃いごとに `allKeys` を消す。K7: モードごとに既定で上書き。K4・K5・K10・K11・K13・K14・F1 は対象外 | 対象外(K6 の固定の保存先だけ「レイアウト」で消える) | 対象外 | 対象外 | ― | ― | ― |
| E13 起動 | 起きる | K14: 以前の除外フォルダを一度だけ移す。K21 → F1: 以前のキーを引き継いで消す | K8・K9・K6: 以前のブックマークを記録へ写して消す。K15: 箱を記録へ写して空にする。F11: 退避を戻す(`ReplaceBackupRecovery`) | K18・K19: 以前のキーを読むだけ | K22: 世代を記録。K23: 予約があれば実行。F2: DB へ移して消す | F4: 以前の置き場所(Caches)を消す | F6・F7: 最初の設定で OFF なら消し、ON なら刈り込む。F8: 孤児の掃除(コレクション機能が ON のとき) | 孤児の隔離(ON のとき) |
| E14 キャッシュの削除(環境設定「キャッシュ」) | 起きる | ― | ― | ― | ― | ― | F5・F6・F7 を消せる(F6・F7 は OFF にするとその場で消える)。F8 は対象外 | ― |
| E15 保存の失敗 | まれ | UserDefaults は失敗を返さない。F1 は投げた失敗を記録、F3・F4・F11 は `try?` で捨てる | 同左 | ― | ― | 同左 | 書けなければ次に作り直す | 投げた失敗は利用者に知らせる(画像をカバーにできなかった ―― COC:535-571) |
| C1 同じ設定を 2 つの窓で | 起きる | 1 つの持ち主(アプリで 1 つ)なので同じ値 | 同左 | 窓ごとの状態(K17〜K19)は最後に書いた窓の値が残る | ― | ― | ― | ― |
| C6 全削除の予約から終了までの書き込み | まれ | 終了時にドメインごと消えるので残らない(予約したとき・終了時・次の起動の 3 回確かめる) ||||||||

---

## 7. 使う側 × 出来事(利用者に見える結果)

**共通化の後も、マスの結果は今と同じ**(R1)。今と変わるマスは「→ V#」で §9 を指す。「表 B」= 表 B のとおりで、利用者に見えることはそれだけ。
「―」= その使う側では起きない。根拠の略号は §6 と同じ(BLV = BookmarkListView.swift、BLE = BookLayoutEditorViewModel.swift、MEV = MetadataEditorView.swift、
MWS = MetadataWorkspace.swift、HMS = HomeInspectorMetadataSection.swift、COC = CoverOverrideController.swift、BEV = BookExportViewModel.swift、
LCV = LibraryCleanupViewModel.swift、SFS = SecretFolderSettingsView.swift、SCI = ShelfCoverImportViewModel.swift)。

### 7.1 使う側の一覧(§8.1 の棚卸しから)

| 行 | 使う側 | 使うデータ(表 A) | 誤ったときに触れるもの |
|---|---|---|---|
| U1 | ビューア(本を読む画面・サイドパネルのブックマーク・ビューアのメニュー) | S1〜S8(読み書き)・K1(読む)・F5・F6(キャッシュ) | ユーザーデータ |
| U2 | 本を開く手順(`AppState.open`) | S1〜S10(付け替え・鍵の直し・補完・登録) | ユーザーデータ |
| U3 | 前回の本を開き直す(起動時) | S1(指紋を読む)・K9 | アプリ内 |
| U4 | ブックマーク・レイアウトの編集ウインドウ | S1(最後の向きを読む)・S2・S3〜S7 | ユーザーデータ |
| U5 | メタデータの編集ウインドウ | S8・S4(表紙の列)・S10 | ユーザーデータ |
| U6 | ホームのインスペクタ(メタデータ欄・表紙) | S8・S4・S9(読む) | ユーザーデータ |
| U7 | 表紙の指定(`CoverOverrideController` ―― インスペクタ・メタデータの編集・書き出しの窓が使う) | S4 | アプリ内(元画像は作り直せない) |
| U8 | 本の書き出し(EPUB・CBZ・PDF の窓、書き出し後の片付け) | S1(最後の向き)・S2・S3〜S7・S8(読む)、S4(書く)、片付けで S1〜S3・S6〜S8 を消す | ユーザーデータ(片付け) |
| U9 | メタデータ生成 | S8(書く)・F3 | アプリ内(読みだけの行)/ ユーザーデータ(直した欄を書き換えない約束) |
| U10 | 本ごとの保存データの削除ウインドウ | S1〜S9(消す) | ユーザーデータ |
| U11 | シークレットフォルダの設定(既存の保存データの削除) | S1〜S9(消す)・K14・K8 | ユーザーデータ・秘密 |
| U12 | 保存データの JSON の書き出し・読み込み | S1〜S9・K1・K2・K4・K5・K7・K10・K11・K13・K14・F1(書き出す・読み込む) | ユーザーデータ |
| U13 | コレクション表紙の zip の読み込み・書き出し | S4・F10 | アプリ内 |
| U14 | データの取り消し(⌘Z) | S2・S9・K8 | ユーザーデータ(ブックマーク) |
| U15 | コレクションの画面と操作(ホーム・左ペイン・サイドパネルの木・「コレクションに登録」・ホームメニュー・ドラッグ) | S9・S4(読む) | アプリ内 |
| U16 | 自動登録フォルダと同期 | S9 | アプリ内 |
| U17 | コレクション表紙の抽出 | S9・S3〜S7(読む)・F9・F8・K20 | アプリ内 |
| U18 | スマートライブラリ | S1・S8(読む)・K13・K19・F3・F4 | アプリ内 |
| U19 | ファイルブラウザ(サムネイル・表示の状態・よく使う項目・自動リネーム・置き換えの退避) | S4・S7・S9(読む)・K10・K11・K12・K17・F7・F11 | アプリ内(自動リネームは利用者のファイルの名前を変えるが、それは保存データの外) |
| U20 | 本の題名 | S8(読む) | アプリ内 |
| U21 | 保存データから本を探す(`StoredBookLocator`) | S10(読む) | アプリ内 |
| U22 | メニューバー | S2(読む)・S9(読む・書く) | アプリ内 |
| U23 | 「場所を指定…」 | S10(付け替えの出どころ)・S9(掃除と同じ一覧) | ユーザーデータ(付け替え) |
| U24 | 起動時の仕事(移行・掃除) | S8・S9・S10・F2・F10・K16・K20〜K23 | ユーザーデータ(本でないフォルダの掃除) |
| U25 | 環境設定「リセット」(すべてのデータを削除・初期設定に戻す) | すべて | ユーザーデータ |
| U26 | 環境設定(設定・キーとマウスの割り当て・キャッシュの削除・リソースモニタ) | K1〜K5・K7・K25・K26・F5〜F7 | アプリ内 |
| U27 | 履歴・前回の本・フォルダ選択の前回位置 | K6・K8・K9 | アプリ内 |
| U28 | フォルダのアクセス許可 | S10(印)・K15 | アプリ内 |
| U29 | ホームとウインドウの表示の状態 | K18・K19・K24 | アプリ内 |
| U30 | 開発用(Debug の制御口・テスト) | すべて | ― |

**出来事の列の割り振り**: 使う側ごとに結果が違う出来事だけを表 C の列にした(C-1: E1・E2・E3・E10・文脈、C-2: E4・E5・E8・C1・C2・C3・C4)。
次の出来事は、どの使う側にも表 B の結果がそのまま見え、使う側ごとの違いが無いので列にしない(マスは表 B にある): E6 アプリの置き換え(使う側に
見えるのは E5 の付け替えと E4 の削除と同じ)、E7 上限・掃除(見えるのは E4 と同じ)、E9 書き出し(読むだけ)、E11 すべてのデータを削除・E12
初期設定に戻す・E14 キャッシュの削除(操作する画面は U25・U26 の行。ほかの使う側に見えるのは、終了・既定の値・作り直し)、E13 起動(U24 の行)、
E15 保存の失敗(画面には出ない ―― R11)、C5 消す → 取り消すの間の移動(U14 の行)、C6 全削除の予約から終了まで(U25 の行)。

### 7.2 表 C-1: その機能の操作(開く・書く・消す・取り消し)と文脈

| 行 | E1 本を開く | E2 その機能で書く | E3 その機能で消す | E10 取り消し | 文脈(表 0 との差だけ) |
|---|---|---|---|---|---|
| U1 ビューア | 表 B の E1a〜E1c。レイアウトの差し替えの疑いは確認ダイアログ(VV:1857-1882) | 位置・表示設定(0.4 秒のまとめ、閉じるときに確定)。ブックマークの追加(同じページにあれば足さずに鳴らす ―― VVM:2517-2543)、目次・アウトラインの取り込み、レイアウトの切り替え・回転・補正は `LayoutStore` | ブックマークの削除は `BookmarkStore` + `DataUndoStack`(VV:4258-4267) | ブックマークの削除を取り消せる | 表 0 のまま |
| U2 本を開く手順 | 外で動いていた本の付け替え → 古い鍵の直し(レイアウト・ブックマーク)→ 同定の補完 → 記録の登録 → 本を見せる(AppState.swift:1678-1745) | ― | ― | ― | シークレットウインドウ・記録を残さない本・ゴミ箱の中の本では、付け替え・鍵の直し・補完・登録をどれもしない(AppState.swift:1659・1678-1679) |
| U3 前回の本を開き直す | 前回の本の更新日時・大きさを読書位置の指紋と比べ、違えば開かない。指紋が無ければ開く。ページ数は比べない(ContentView.swift:1546-1610) | ― | ― | ― | シークレットウインドウでは呼ばない(ContentView.swift:1080) |
| U4 ブックマーク・レイアウトの編集 | ― | 追加・名前の変更・一括の名前の変更、レイアウト(ページ単位・ページ順・読み方向)。最後に表示していた向き(読書位置)を読む | ブックマーク 1 件・すべて: `DataUndoStack`。レイアウトをすべて・ブックマークとレイアウトをすべて: `BookDataDeletion`(狭義のレイアウトだけ) | ブックマークは取り消せる。レイアウトの 2 つは取り消せない(確認文で言う ―― BLV:937・964) | 左の一覧に足す「今読んでいる本」は `activeRecordableBookAppState`(シークレットウインドウの本は入らない)。シークレットフォルダの本も編集は止めない(ページ一覧・サムネイルのキャッシュを書かないだけ ―― BLE:290-310) |
| U5 メタデータの編集 | ― | 確定・ロック・ルールセット(`upsertAll`)、表紙の列(U7) | 「メタデータを削除…」(行を消して一覧から外す。覚えない ―― MWS:1172-1181) | 欄の直し・作り直しは窓の中で取り消せる。削除は取り消せない(MEV:853-866) | 窓はアプリで 1 つ。シークレットフォルダの本・StackNest の本は一覧に出さない(母体から外す) |
| U6 ホームのインスペクタ | ― | 欄が焦点を失う・窓が閉じる・欄が消えるときに書く(`upsertAll`。全部空なら行が消える ―― HMS:583)。表紙は U7 | 欄を全部空にすると行が消える(確認なし) | 取り消せない | シークレットウインドウ: 淡色・書かない(HMS:151・592)。シークレットフォルダの本: 注意書き・淡色・書かない(HMS:131-151) |
| U7 表紙の指定 | ― | コレクション表紙(ページ・画像)・書き出し用のカバー(ページ・外部の画像)・切り出し位置(COC) | 既定に戻す(確認なし) | 取り消せない | シークレットフォルダの本は断る(`allowsCoverChanges`) |
| U8 本の書き出し | ― | 書き出し用のカバーだけ(U7)。題・著者の欄はメモリの上だけ(BEV:191-196) | 書き出し後の片付け(環境設定「保存データ: 削除」): ブックマーク・狭義のレイアウト・メタデータ・読書位置を消す。コレクション・表紙の指定・補正は残す(BookDataDeletion.swift:28-35、ViewerView.swift:1144-1171) | 取り消せない | 片付けはシークレットウインドウ・記録を残さない本では何もしない。シークレットフォルダの本も一覧に出す(カバーの欄は淡色、キャッシュは書かない ―― EWC:682-689)。StackNest の本は出さない・断る |
| U9 メタデータ生成 | 開いた本を母体へ足す | ロックしていない行を作り直す。ロック・直した欄・ルールセットは書かない(CLAUDE.md) | 消さない(読みだけの行の掃除は U24) | ― | シークレットフォルダの本は母体に入れない |
| U10 本ごとの保存データの削除 | ― | ― | 一覧は「保存データを持つ本」(→ V5: 補正・切り出し位置・指紋・印だけの本も出る)。選んだ本の保存データ一式(表 B の E4)。確認「本のファイルは削除されません。この操作は取り消せません。」(LibraryCleanupWindow.swift:134-148) | 取り消せない | 分岐なし |
| U11 シークレットフォルダの設定 | ― | フォルダの一覧(K3) | 「このフォルダ内の保存データを削除」: 「保存データを持つ本」(→ V5)の保存データ一式と履歴。開いている本は残し、確認文で冊数と「閉じてから」を言う(SFS:127-159・256-265) | 取り消せない | ― |
| U12 保存データの JSON | ― | 読み込み(表 B の E8) | 上書きの読み込みは、カテゴリごとに既存を消す・置き換える(表 B) | 取り消せない | StackNest の本は外す。シークレットフォルダの本は外さない(決定 13) |
| U13 コレクション表紙の zip | ― | 読み込み: 「保存データを持つ本」(→ V5)と照合した本のコレクション表紙を書く(`setShelfCoverImage`) | ― | ― | 読み込みはシークレットフォルダの本を候補から外し、取り込む直前にも見直す(SCI:76-87・241-245) |
| U14 データの取り消し | ― | ― | ― | ブックマーク・履歴・コレクションの削除・外す・掃除を戻す。戻せなかったものは一覧(コレクションだけ理由を返す)、1 件も戻せなければ鳴らす | ― |
| U15 コレクションの画面と操作 | 開いた本の照合(コレクション機能が ON のとき) | 作る・名前の変更・並べ替え・登録・設定 | 削除・外す(`DataUndoStack`) | 取り消せる | シークレットウインドウ: 書き込みの項目は淡色。コレクション機能 OFF: 項目が消える。同期しているコレクションは手で足す・外すを断る |
| U16 自動登録フォルダと同期 | ― | 走査で足す | 自動では外さない(確認の一覧で尋ねる) | 掃除を取り消せる | コレクション機能 OFF の間は走査しない |
| U17 コレクション表紙の抽出 | ― | 抽出の結果(状態と縦横比) | ― | ― | コレクション機能 OFF の間は止まり、レイアウトが変わった本を控える(K12)。シークレットフォルダの本は抽出しない |
| U18 スマートライブラリ | ― | 設定(対象フォルダ・スマートコレクション・ピン)、窓ごとの表示の状態。一覧(F4)と母体(F3)は集めたときに写す | 対象フォルダ・スマートコレクションを外す | 取り消せない | シークレットウインドウだけで出している間は F3・F4 を書かない。シークレットフォルダの本は記録しない。機能 OFF の間は集めない |
| U19 ファイルブラウザ | ― | よく使う項目・自動リネームの規則・表示の状態・最後のフォルダ。置き換えの退避の記録(F11)は置き換えの最中だけ | よく使う項目・規則を外す | 自動リネームの「元に戻す」は実行ログから(ファイル操作) | シークレットウインドウ: よく使う項目は淡色、最後のフォルダ・一括リネームの入力・絵のキャッシュは書かない。機能 OFF: 項目が消え、自動リネームが止まる |
| U20 本の題名 | ― | ― | ― | ― | ― |
| U21 保存データから本を探す | ― | ― | ― | ― | ― |
| U22 メニューバー | ― | コレクションの操作(ホームメニュー) | 同上 | 同上 | メニューの淡色は窓の値の写し(`MenuCheckmarkState`)から |
| U23 「場所を指定…」 | ― | 付け替え(表 B の E5)。同じフォルダのほかの見つからない本も一覧で尋ねる | ― | 掃除と同じ一覧で取り消せる | ― |
| U24 起動時の仕事 | ― | 移行(表 B の E13) | 掃除(表 B の E7・E13) | 取り消せない | テストホストでは走らない(一部を除く ―― §9 の V9) |
| U25 環境設定「リセット」 | ― | すべてのデータを削除: 予約し(K23)、許可を箱へ書き出し(K15)、キャッシュ・表紙・規則・母体・一覧のフォルダと履歴・前回の本をその場で消し、完了の後に必ず終了(10 秒で自動)。ストアのファイルと UserDefaults のドメインは終了時に消す(ResetDataSettingsView.swift:260-317、QooViewerApp.swift:552-591・3439-3448) | 同左 | 取り消せない(確認文で言う) | ― |
| U26 環境設定 | ― | 設定・割り当てを書く。「初期設定に戻す」(表 B-2 の E12)。キャッシュの削除(E14) | 同左 | 取り消せない | 表 0 のまま(設定は窓に関わらず書く) |
| U27 履歴・前回の本・フォルダ選択の前回位置 | 開いた本を履歴・前回の本に書く | パネルで選んだフォルダを覚える | 履歴の削除(`DataUndoStack`)。書き出し後の片付けの「履歴: 削除」 | 履歴の削除は取り消せる | シークレットウインドウ・記録を残さない本は書かない。シークレットウインドウでは履歴を表示しない |
| U28 フォルダのアクセス許可 | ― | 許可を足す(同定の記録の印) | 外す | ― | 例外(シークレットウインドウでも書く) |
| U29 ホームとウインドウの表示の状態 | ― | 窓ごとの状態・メインウインドウの枠 | ― | ― | 判定なし(ホームのモードもシークレットウインドウから書く)。メインウインドウの枠は主ウインドウだけが書く |
| U30 開発用 | 制御口の「開く」は本を開く手順(U2)を通る | 制御口は窓口の関数を通す(今も ―― DebugControlPort.swift:401-404 の削除は削除役を組み立てる → M2) | 同左 | ― | Debug 版だけ。テストは M7 の口 |

### 7.3 表 C-2: ほかの所の出来事・重なり

| 行 | E4 ほかの所が保存データを消した | E5 本が動いた | E8 読み込みの後 | C1・C2 重なり | C3 待つ間の変化 | C4 写し |
|---|---|---|---|---|---|---|
| U1 ビューア | 読書位置: 以後書かない(そのまま開いていても位置は残らない)。ブックマーク・レイアウト: 知らせで読み直す | アプリの中の操作は断る。外の移動は閉じた後に付け替わる | 読書位置の上書きに気づかず、次のページ送りで書き戻す(まれ ―― R0、今のまま)。ブックマーク・レイアウト・メタデータは知らせで読み直す | 表 B の C1・C2。別の窓が差し替えで行を消すと知らせが無い → V2 | 取り込みの待ちの後に `hasReleasedResources`、ComicInfo は差し替えの確認中か・利用者が向きを変えたか、目次は「ブックマークが無いか」を書く直前に(VVM:2178-2434)。機能の旗は見ない(取り込みはどの機能にも属さない) | ブックマークの写し → V1 |
| U2 本を開く手順 | ― | (これが開いて見つかった移動の付け替えの道)→ V4 | ― | ― | 付け替えまで済ませてから本を見せる(`currentBook` の前)。開く要求は `OpenIntent` で後の要求が勝つ | ― |
| U3 前回の本を開き直す | 指紋が無くなれば開く | 前回の本のパスは付いていく(K8) | 上書きされた指紋で判定する(まれ) | ― | 2 秒の期限 | ― |
| U4 ブックマーク・レイアウトの編集 | 選んでいた本が一覧から消えたら選択を移す。確認の「削除」の時点で一覧に無ければ鳴らして何もしない(BLV:795-801・1037-1043) | 選択と確認の相手を付け替える。右ペインは作り直す(BLV:1011-1019)。**行の「＋」の追加は待つ前の本の ID のまま書く**(BLV:2286-2302)→ 点検表 | 知らせ・ストアの描き直しで反映 | ― | `setPageLayout` は待ち(`wideImageAspectRatios`)の後に確かめ直さない(BLE:804-840)→ 点検表 | ― |
| U5 メタデータの編集 | 知らせで行の形を合わせ、消えた行を外し、窓の取り消しを捨てる(MWS:586-608) | 書き込み先を付け替える(MWS:625-677) | 知らせ・生成の更新で組み直す | ― | ロック・解除・絞り込みの待ちの後に行の形を確かめ直す(MWS:1083-1153・1496-1503) | 自分の書き込み中の知らせは飛ばす |
| U6 ホームのインスペクタ | 打ちかけが無ければ読み直す。書くときに開いた後で鍵が変わっていれば書かずに読み直す(HMS:169-172・602-605) | 書き込み先を付け替える(HMS:191-202) | 同左 | ― | ― | ― |
| U7 表紙の指定 | 知らせで名前の控えを捨てる | 待っている書き込みの相手・切り出し位置を付け替える(COC:192-199) | ― | ― | 切り出し位置は待った後にシークレットフォルダを確かめ直す。**画像のファイルの指定は確かめ直さない**(COC:519-530)→ 点検表 | ― |
| U8 本の書き出し | 知らせで読み直し、消えた本の印を外す(BEV:335-345・572) | 選択・題・著者・行を付け替える。書き出しの最中は控えて、書く直前に当てる(BEV:347-403) | 同左 | ― | ディスクの空きの待ちの後に「まだ出ているか・同じ回か」を見る(BEV:797-803) | ― |
| U9 メタデータ生成 | 行が無くなった本は、母体にあれば作り直す(削除はその回だけ覚える ―― `deletedThisSession`) | パスを付け替える(`MetadataGenerator.relocate`) | ― | ― | ― | ― |
| U10 本ごとの保存データの削除 | 知らせは受けない。開き直したとき・自分の削除の後に読み直す(LCV:122-128) | 受けない。「場所を指定…」の後は付け替えを待って読み直す(LCV:228-239) | 開き直したときに読み直す | ― | 実在の判定は世代を見る | ― |
| U11 シークレットフォルダの設定 | 4 つの知らせで 250ms まとめて数え直す(SFS:107-114) | 受けない(数え直しのときに今の一覧で数える) | 同左 | 開いている本は消さない | 削除の相手は「削除」を押した時点の一覧(SFS:256-258) | ― |
| U12 保存データの JSON | ― | 見つかった場所へ書く(番号で引く) | ― | 開いている本の読書位置を上書きしても知らせない(U1 の E8) | 途中で譲る。読書位置は譲るたびに保存して取り直す。メタデータの「足す」は書く直前に確かめ直す | ― |
| U13 コレクション表紙の zip | ― | 取り込む直前に照合し直し、外れた本は取り込まずに知らせる(SCI:238-246) | ― | ― | 行ごとの待ちの後に照合・シークレットフォルダを見直さない(SCI:259-287)→ 点検表 | ― |
| U14 データの取り消し | 戻すとき、戻せなかったものを一覧 | 控えが付いていく(網羅表 B4) | ― | ― | ― | ― |
| U15〜U17 コレクション | 表 B(登録が外れる) | 表 B(付け替え) | 表 B | ― | 機能の旗・同期を待った後に確かめ直す(CLAUDE.md「re-checks it after every await」、`CollectionAutoFolderScanner.finishScan`) | `revision` で描き直す |
| U20 本の題名 | 題を作り直す(`revision`) | ― | 同左 | ― | ― | `revision` と規則の hash の控え |
| U21 保存データから本を探す | ― | 記録から引く(網羅表) | ― | ― | 期限付きで FileIO の上 | ― |
| U22 メニューバー | 写し(`HomeMenuDirectoryStore`)が変わったときだけ作り直す | 同左 | 同左 | ― | ― | 値の写し |
| U23 「場所を指定…」 | ― | 網羅表のとおり | ― | ― | ― | ― |
| U18 スマートライブラリ | 一覧を組み直す(メタデータの `revision`) | 一覧は付け替えず探し直す。対象フォルダは付け替える | 設定の変化で組み直す | 窓ごとの表示の状態は最後に書いた窓の値 | 組み直しは 1 つずつ(次が前を取り消して待つ)。探す仕事は組み直しと別で、取り消されない | 前回の一覧を先に出す |
| U19 ファイルブラウザ | ― | 今の場所・よく使う項目・規則・除外が付いていく(網羅表 B10・B15〜B17) | 規則・よく使う項目の読み込みで画面が変わる | 窓ごとの表示の状態は最後に書いた窓の値 | ― | ― |
| U24 起動時の仕事 | ― | 判定が見つけた移動を付け替えへ流す | ― | 本でないフォルダの掃除は開いている本を除かない(起動直後で開いている本はまだ無い ―― 前回の本を開き直す前に走るかは決まっていない)(点検表 F5) | 許可の解決を最大 10 秒待つ | ― |
| U25 環境設定「リセット」 | ― | ― | ― | 予約から終了までの書き込みは終了時に消える(C6) | ― | ― |
| U26 環境設定 | ― | ― | 読み込みの後に持ち主が読み直す(`reloadFromDefaults`・`copyValues`。並べ方は保存先が `.standard` のときだけ) | アプリで 1 つの持ち主なので同じ値 | ― | `@Published` |
| U27 履歴・前回の本・フォルダ選択の前回位置 | 判定で見つからない・ゴミ箱の中の履歴の行を落とす | 付いていく(網羅表 B6・B7・B19) | ― | ― | ― | `@Published entries` |
| U28 フォルダのアクセス許可 | ― | 網羅表 B18 | ― | ― | ― | ― |
| U29 ホームとウインドウの表示の状態 | ― | ― | ― | 最後に書いた窓の値 | ― | ― |
| U30 開発用 | ― | ― | ― | ― | ― | ― |

---

## 8. 表 D: 直のアクセスの箇所と移す先

コードから洗い出した**全部**: SwiftData は `grep -rnE "FetchDescriptor|ModelContext|modelContext|@Query" qooViewer`(コメントを除く)・モデルの生成
(10 種の `型名(`)・ストアの外での属性の書き換え(モデルの全属性名への代入を grep し、値型の同名の欄を除いたもの)。UserDefaults は `defaults.*`・
`UserDefaults.standard`・`@AppStorage` を使うファイル 26 と、キーの文字列を持ち主の外で持つ所。ファイルは `.write(to:`・`createFile`・
`Data(contentsOf:` でコンテナの中を読み書きするファイル 20。行番号は 2026-12-07 の main(`215c2b62`)。D-1〜D-30 は SwiftData、D-31〜D-39 は
ファイル、D-40〜D-49 は UserDefaults。

| # | 箇所 | 今していること | 移す先 |
|---|---|---|---|
| D-1 | `ViewerViewModel.init`(ViewerViewModel.swift:584-595) | ブックマークを全件読み、鍵を解いて変われば保存(知らせなし) | `BookmarkStore`(写しから読み、鍵の解決と保存をストアの中で) |
| D-2 | 同(:655-660) | 読書位置の取り出し(絞り込み → 全件) | `ReadingStateStore` |
| D-3 | 同(:716-755) | 中身が差し替わった本: 鍵の無いブックマークと読書位置を消し、次のコマで `.bookmarksDidChange`。読書位置を作って insert(保存はしない) | `BookmarkStore`(鍵の無い分を消す)・`ReadingStateStore`(作り直す) |
| D-4 | 同(:769-771) | 指紋を行の属性へ書く | `ReadingStateStore` |
| D-5 | `ViewerViewModel.reloadBookmarks`(:2085-2150) | 全件を読み、鍵を解いて変われば保存。シークレットでは表示用の写しへ番号を当てる | `BookmarkStore`(写しから読む・解く・保存)。表示用の写しはビューアに残す |
| D-6 | `ViewerViewModel.importAutoTOCEntries`(:2441-2481) | 目次・アウトラインのブックマークを insert して保存、`.bookmarksDidChange`(同期、object = self) | `BookmarkStore` |
| D-7 | `ViewerViewModel.addBookmark(atIndex:)`(:2517-2543) | insert して保存、`.bookmarksDidChange`(同期、object = self) | `BookmarkStore.addBookmark`(今もある関数) |
| D-8 | `ViewerViewModel.persistState`(:2890-2935) | 位置・変わった表示設定・`updatedAt` を行へ書き、まとめての保存を予約。表示設定が変われば `lastShownDisplaySettingsDidChange` | `ReadingStateStore` |
| D-9 | `ViewerViewModel.loadCurrentSpread`(:3059-3064) | 最後のページの印を書いて保存を予約 | `ReadingStateStore` |
| D-10 | `ViewerViewModel.scheduleSave` / `flushPendingSave`(:2938-2964) | 0.4 秒のまとめの保存・閉じるときの確定 | `ReadingStateStore`(まとめ方は今のまま) |
| D-11 | `ViewerViewModel.discardReadingState` / `stopWritingReadingState`(:4334-4348) | 書き出し後に行を消して保存(知らせなし) | `ReadingStateStore`(M2 の書き出し後の片付けから) |
| D-12 | `ViewerViewModel.pruneTrackedBooksIfPending`(:1303-1312)と `LibraryDataPruner`(全体) | 保持冊数の上限で古い順に消す | `ReadingStateStore` |
| D-13 | `ContentView.resolveLastActiveBookURLIfUnchanged`(ContentView.swift:1598) | 前回の本の指紋(更新日時・大きさ)を読む | `ReadingStateStore` |
| D-14 | `SmartLibraryCatalog.gatherOnMain`(SmartLibraryCatalog.swift:569)と `init` の `modelContext` | 進み具合・読み終えたかを全件から作る | `ReadingStateStore`(値の写し) |
| D-15 | `KnownBooks.collect` / `collectWithoutFeatures`(KnownBooks.swift:37・51) | 読書位置を全件読んで本の ID を足す | M2(V5 ―― 2026-12-07 に決定) |
| D-16 | `LayoutStore.lastShownDisplaySettings`(LayoutStore.swift:335-341) | ほかのストアのモデル(読書位置)を全件読む | `ReadingStateStore` |
| D-17 | `BookRecordRelocator.knownBookIDs` / `allReadingStates` / `relocateReadingStates`(BookRecordRelocator.swift:136-177) | 読書位置を全件読み、付け替えて保存 | M2 + `ReadingStateStore` |
| D-18 | `BookRecordRelocator.apply`(:97-103) | 4 つのストア + 読書位置 + 表紙の抽出の控えを名指しで付け替える | M2 の付け替え |
| D-19 | `BookRecordRelocator.eraseReplaced`(:125-134) | 削除役を組み立てて消す | M2 の削除 |
| D-20 | `AppState` の開く流れ(AppState.swift:1686-1739) | 4 つのストアを名指しで付け替え、`metadataStore.modelContext` を借りて読書位置を付け替え、2 つのストアの鍵を直し、4 つの補完を呼ぶ | M2 の付け替え・鍵の直し・補完 |
| D-21 | `BookSavedDataEraser`(BookSavedDataEraser.swift:98-157)と組み立てる 5 か所(`LibraryCleanupViewModel`・`SecretFolderSettingsView`・`NonBookFolderSweeper`・`BookRecordRelocator`・`DebugControlPort`) | 4 つのストア + 読書位置(直)を消す | M2 の削除 |
| D-22 | `BookDataDeletion`(BookDataDeletion.swift)と `ViewerView.cleanUpExportedBook`(ViewerView.swift:1144-1171) | 何を消すかの 3 つの決まり。書き出し後の読書位置だけ呼び出し側が `discardReadingState` を別に呼ぶ | M2 の名前の付いた削除(書き出し後の片付けは読書位置まで M2 の中で) |
| D-23 | `LibraryImportExportService` の読書位置の書き出し(:147-165)・読み込み(:797-861)・`BackupStores.modelContext`(:47) | 全件を読む・insert・属性を書く・保存 | `ReadingStateStore` |
| D-24 | 画面の `@Environment(\.modelContext)`: `ViewerView`(:36)・`ContentView`(:33)・`LibraryImportWindow`(:29)・`LibraryExportWindow`(:24)・`SecretFolderSettingsView`(:26)・`MetadataEditorView`(:35)・`ShelfCoverImportWindow`(:22)・`LibraryCleanupWindow`(:21) | どれも読書位置のため(`ViewerViewModel`・`KnownBooks`・削除役・`BackupStores` へ渡す) | 消す。ストア・M2 を受け取る |
| D-25 | シーンの `.modelContext(...)`(QooViewerApp.swift:2054・2078・2113)と `.modelContainer(...)`(:850・1769・1802・1831・1858・1947・2129)、古いコメント(:620-621・1846・1929) | 上の画面のために環境へ置く(渡し忘れで読書位置が黙って 0 件になった事故 ―― 2026-09-23 の監査の高 2) | 消す(環境から `ModelContext` を読む画面が無くなる)。M6 の検査が戻さない |
| D-26 | `BookMetadataStore.modelContext` が公開(BookMetadataStore.swift:21) | `AppState` が借りる | 非公開にする |
| D-27 | 本ごとの行を持つストアのまとまりを受け取る入れ物: `KnownBooks.Sources`・`MetadataEditorModel.Stores`(MetadataEditorView.swift:105-112)・`LibraryCleanupViewModel` の init・`NonBookFolderSweeper` の引数・`StoredBookLocator`(どれかのストアから `fileRecords` を借りる、StoredBookLocator.swift:55) | 呼ぶ側ごとにストアの組と `ModelContext` を並べる | M2 を 1 つ受け取る |
| D-28 | ストアの中の全件の読み出し(約 25 か所)と保存(`try?` の約 20 か所・`do/catch` の 11 か所) | 同じ 1 行を各ストアで書く。失敗の記録は 2 つのストアだけ | 保存先の部品(M5 の a) |
| D-31 | `FileBrowserThumbnailProvider`(FileBrowserThumbnailProvider.swift:634・640・704-706) | コレクション表紙(F9)・表紙の元画像(F10)のファイルのパスを持ち主から受け取り、自分で読む | 持ち主の窓口の読み出しの関数(画像の保管の部品 ―― M5) |
| D-32 | `CoverImageResolver`(CoverImageResolver.swift:228-229、`LayoutStore.shelfCoverSnapshot` から) | 表紙の元画像のファイルを自分で読む | 同上 |
| D-33 | `ShelfCoverArchive`(ShelfCoverArchive.swift:87、`LayoutStore.shelfCoverArchiveEntries` から) | 表紙の元画像のファイルを zip へ読み込む | 同上 |
| D-34 | `CollectionCoverExtractor` の表紙の保存の移行(CollectionCoverExtractor.swift:941-943) | コレクション表紙のファイルを自分で読む | 同上 |
| D-35 | `LayoutStore` から `CollectionCoverSourceStore.remove`(LayoutStore.swift:717・736・775・789) | 表紙の元画像のファイルを**メインで同期に**消す | 画像の保管の部品(メインの外 ―― §9 の V11) |
| D-36 | すべてのデータの削除の一覧: `ResetDataSettingsView.performReset`(ResetDataSettingsView.swift:283-302)と `QooViewerApp.performPendingStoreResetIfNeeded`(QooViewerApp.swift:564-580)・`metadataAndSmartLibraryDirectories` | 消すフォルダ・ファイルを 2 か所に手で並べる(以前は片方に入っていなかった ―― :564-566 のコメント) | 登録表(M4) |
| D-37 | `StorageUsageScanner`(StorageUsageScanner.swift:75-86・384) | 保存先のフォルダ・ストアのファイルの場所を自分で知って大きさを数える | 登録表(M4)から場所を受け取る |
| D-38 | `AppStores.Dependencies.live()`(AppStoresDependencies.swift:72-76) | テストホストのアプリにも、コレクション表紙・元画像・札の実物の場所と、`.shared` のキャッシュを渡す | 保存先の部品の差し替え(M7 ―― §9 の V9) |
| D-39 | `MetadataDraftStore.defaultURL`(MetadataDraftStore.swift:25) | 規則のファイル(F1)の場所から自分の場所を決める | 登録表(M4) |
| D-40 | メインウインドウの枠のキー(QooViewerApp.swift:130・2258・2486・2539-2541・2613-2615) | 持ち主(`ContentView`、:1240-1282)の外で、同じ文字列のキーを 5 か所で読み書きする | 1 つの窓口 |
| D-41 | `RecentFilesStore`(RecentFilesStore.swift:73-80)・`AppLanguage`(AppLanguage.swift:44・61-62)・`CollectionCoverExtractor`(:767 の `PageOrder.retiredSettingKey`) | ほかの持ち主のキーを直に読む | 持ち主(`AppPreferences`・`PageOrder`)の窓口 |
| D-42 | `AppPreferences` の static の読み口(AP:1187・1194・1199・1227) | 注入された保存先ではなく `.standard` を読む | 注入された保存先(キーと値の部品 ―― M5) |
| D-43 | `BookmarkStore` の並べ方(BookmarkStore.swift:80・92・135-152)と、それを読み直させる `LibraryImportExportService`(:744-746 の `.standard` かどうかの分岐) | `.standard` を直に使う | 同上 |
| D-44 | `ContentView` が窓ごとの状態(`FileBrowserState` :195・`SmartLibraryViewState` :166)と `LastActiveBookStore`(:1081・1530・1532)を既定の `.standard` で作る・呼ぶ | 注入されない | `AppStores.Dependencies` の保存先 |
| D-45 | `SettingsBackup`(SB:27-60) | `KeyBindingStore` のキー名 6 つ・言語の印・廃止キーを文字列で重ねて持ち、接頭辞 + 名指し + 除外の印で書き出すキーを決める | 登録表(M4)の「JSON に入る」 |
| D-46 | `QooViewerApp.performPendingStoreResetIfNeeded`(QooViewerApp.swift:584-590) | 許可の受け渡しの箱のキーを直に控えて書き戻す | 登録表(M4)の「全削除をまたいで持ち越す」 |
| D-47 | `@AppStorage`: `SettingsView`(:37)・`ResourceMonitorView`(:71)と `SettingsNavigator` の `.standard`(:97・105) | 画面が直にキーを持つ | 窓口 |
| D-48 | `StoreSchemaGuard` の世代の読み書き(呼び出しは QooViewerApp.swift:210・213・265・461 で `.standard`) | ストアを開く前の番人 | **そのまま**(コンテナを作る所 ―― 許した所。§2) |
| D-49 | `AppPreferences.keys(.layout)` が固定の保存先のキーを `BookExportFormat.fixedFolder.defaultsKeys` で取る(BookExportFormat.swift:85) | 初期設定に戻すとき、ほかの持ち主(`LastUsedFolderMemory`)のキーを消す | 登録表(M4)の「初期設定に戻す」 |
| D-29 | `StoreHintMigration`(StoreHintMigration.swift:94-95) | 起動前に別のコンテナで開いて写す | **そのまま**(範囲外 ―― §2) |
| D-30 | `QooViewerApp` のコンテナの作成・復旧(:212・264)と `ResetDataSettingsView` | ストアを作る・ファイルごと消す | **そのまま**(範囲外 ―― §2) |

ストアの外での属性の書き換えは、D-3・D-4・D-8・D-9・D-23(読書位置)と D-1・D-5(ブックマークの番号と鍵 ―― `BookmarkStore.resolveKeys`
は静的な関数で、行を書き換えるのはストアの外から呼ばれたとき)だけだった。ほかのモデルの属性をストアの外で書く所は無い(値型の同名の欄
―― `SourceBookMetadata` の `author`・`series` など ―― を除いて確かめた)。

### 8.1 呼び出しの棚卸し(使う側の行の出どころ)

ストアの型・変数(`BookmarkStore`・`LayoutStore`・`BookMetadataStore`・`CollectionStore`・`FileRecordStore` と、それを持つ変数名)か
`ModelContext` を参照するアプリのファイル 143 と、UserDefaults を読み書きするファイル 26・コンテナの中のファイルを読み書きするファイル 20 を、すべて §7.1 の
行へ割り当てた(コメントや型の参照だけのものは「型だけ」)。

| 行 | ファイル |
|---|---|
| U1 ビューア | ViewerViewModel, ViewerView, ContentView(ビューアの部分・サイドパネルのブックマークの名前の変更), Views/Export/OpenBookExportSheet, PageLoader・BookLoader(F5・F6 のキャッシュ), BookPageListCache, ThumbnailDiskCache |
| U2 本を開く手順 | AppState, AppState の拡張(StackNest の開き直し) |
| U3 前回の本を開き直す | ContentView(`resolveLastActiveBookURLIfUnchanged`), LaunchCoordinator |
| U4 ブックマーク・レイアウトの編集 | BookmarkListView, BulkRenameBookmarksSheet, BookLayoutEditorViewModel, BookDataDeletion |
| U5 メタデータの編集 | MetadataEditorView, MetadataWorkspace |
| U6 ホームのインスペクタ | HomeInspectorMetadataSection, HomeInspectorBookView, HomeInspectorPane |
| U7 表紙の指定 | CoverOverrideController, CoverImageResolver |
| U8 本の書き出し | BookExportViewModel, CbzExportViewModel, EpubExportWindow, PDFExportWindow, CbzExportWindow, Export/ExportWindowContent, BookExportFormatSettingsView, EpubExporter, Models/BookExportFormat, Models/BookExportPreferences |
| U9 メタデータ生成 | MetadataGenerator, MetadataCorpusStore, QooMeta/MetadataRulesStore(規則 F1), QooMeta/MetadataDraftStore, QooMeta/BookMetadataRecord, ComicInfoXML, EpubStructureResolver |
| U10 本ごとの保存データの削除 | LibraryCleanupViewModel, LibraryCleanupWindow |
| U11 シークレットフォルダの設定 | SecretFolderSettingsView, FileBrowserSecretFolderActions, SecretFolderStore |
| U12 保存データの書き出し・読み込み | LibraryImportExportService, LibraryJSONSchema, LibraryImportWindow, LibraryExportWindow |
| U13 コレクション表紙の zip | ShelfCoverImportViewModel, ShelfCoverExportViewModel, ShelfCoverImportWindow, ShelfCoverExportWindow |
| U14 データの取り消し | DataUndo/DataUndoStack, DataUndo/DataUndoSteps, DataUndoShortfallSheet |
| U15 コレクションの画面と操作 | Welcome/ の WelcomeView, WelcomeLibraryPane, CollectionSidebar, CollectionGridView, CollectionDetailView, CollectionTile, CollectionCoverThumbnail, LibrarySettingsPopover, AddBooksPanel, HomeBookTransfer, CrossFeatureActions, CollectionItemOpening; WelcomeLibraryState, HomeMenuCommands, Models/HomeMenuState, HomeMenuDirectoryStore, SidePanelLibraryTreeModel, SidePanelLibraryTreeSection, SidePanelView, FileBrowserLibraryActions, Models/BookSequence, Models/BookLocation, Services/BookFileDates |
| U16 自動登録フォルダと同期 | CollectionAutoFolderScanner, Welcome/CollectionAutoFolderRow, Welcome/CollectionSettingsPopover, Welcome/MissingItemsDialog, Welcome/MissingBooksCleanupSheet |
| U17 コレクション表紙の抽出 | CollectionCoverExtractor, CollectionCoverStore, CollectionTileImageStore, CollectionCoverSourceStore |
| U18 スマートライブラリ | SmartLibraryCatalog, SmartLibrary/SmartLibraryPane, SmartLibraryStore, SmartLibraryViewState |
| U19 ファイルブラウザ | FileBrowserState, FavoriteLocationStore, AutoRenameStore・AutoRenameActivityLog, FileBrowserThumbnails/FileBrowserThumbnailDiskCache, FileOperations/ReplaceBackupJournal, FileBrowserThumbnails/FileBrowserThumbnailProvider, FileBrowser/FileBrowserActions, FileBrowserPane, FileBrowserAutoRenameActions, FileBrowserTreeView, FileBrowserLinkResolver |
| U20 本の題名 | BookTitleResolver |
| U21 保存データから本を探す | StoredBookLocator |
| U22 メニューバー | QooViewerApp(メニュー), MenuBarMenuGate, MenuBarTracking |
| U23 「場所を指定…」 | FileIdentity/FileLocating |
| U24 起動時の仕事 | AppStores, AppStoresDependencies, NonBookFolderSweeper, StoreHintMigration, QooViewerApp(コンテナと復旧) |
| U25 環境設定「リセット」 | ResetDataSettingsView, QooViewerApp(全削除の予約と実行) |
| U26 環境設定 | AppPreferences, AppearanceSettings, AppLanguage, SettingsBackup, Settings/SettingsNavigator・SettingsView, CacheSettingsView, KeyBindingStore, NetworkVolumeReading, ResourceMonitorView, StorageUsageScanner, WindowChrome(読むだけ) |
| U27 履歴・前回の本・フォルダ選択の前回位置 | RecentFilesStore, LastActiveBookStore, LastUsedFolderMemory, HistoryCleanupWindow |
| U29 ホームとウインドウの表示の状態 | WelcomeLibraryState, SmartLibraryViewState(表示の部分), ContentView(メインウインドウの枠), QooViewerApp(枠) |
| U28 フォルダのアクセス許可と同定の記録を使う設定 | FileRecordStore の利用者: FolderAccessStore, LegacyFolderSettingBookmarks, SmartLibraryStore, FavoriteLocationStore, AutoRenameStore, AutoRename/AutoRenameService・AutoRenameScanning, RecentFilesStore, LastUsedFolderMemory, LastBookPresence, FileIdentity/MissingFolderSettings, MissingFolderMark, AccessPermissionsSettingsView, AutoRename/AutoRenameSettingsWindow, LegacyFolderSettingBookmarks, Models/AutoRename, FileIdentity/FileJudgement・FileRegistration, FileOperations/FileSystemChange, BookRelocation |
| U30 開発用 | DebugControlPort(とテスト) |
| 範囲外(§2) | TemporaryFileStore と書庫の展開(一時ファイル)、NSTableView の autosaveName を設定するファイル、AppUpdater(Sparkle) |
| 共通の層そのもの(M1〜M5 になる) | 6 つのストア, KnownBooks, BookSavedDataEraser, BookRecordRelocator, LibraryDataPruner, BookDataDeletion, UnobservedStores |
| 型・コメントだけ | Models/ の BookCollection, BookLibrary, CollectionItem, Bookmark, BookMetadata, BookLayoutSettings, PageLayoutState, PageRotationOverride, FileRecord, MangaBook, ItemSortOption; PageOrder, AppPreferences |

### 8.2 機能に見えている `@Model`(載せ替えで壊れる所 ―― V10)

窓口の外で、`@Model` の型を名前で書くファイル(コメントを除く。「型×回数」)と、`@Model` のオブジェクトを返す・受け取る窓口の関数を呼ぶファイル
(関数の呼び出しの棚卸し ―― §8.1 の道具。`delete`・`rename`・`remove`・`move`・`item(s)`・`collection`・`library`・`record` などの名前はほかの型の同名の関数も
拾うので、**候補**として扱い、段ごとの作業表で 1 か所ずつ確かめる)。窓口が `@Model` を返す・受け取る関数は約 60(`BookmarkStore` 5・`BookMetadataStore` 2・
`LayoutStore` 3・`CollectionStore` 約 45・`FileRecordStore` 3)。略号: ブ = BookmarkStore、メ = BookMetadataStore、レ = LayoutStore、コ = CollectionStore、記 = FileRecordStore。
`Models/` の中で `@Model` の型を名前で書くもの(`ViewerAction`・`BookSequence`・`HomeMenuState`・`BookLibrary` の拡張など)も値の型へ移す。

合計 78 ファイル。

| ファイル | 名前で書く `@Model` の型 | 受け取る窓口の関数(候補) |
|---|---|---|
| App/AppStores.swift | ― | コ: collection, items / 記: record |
| App/DebugControlPort.swift | ― | ブ: bookmarks, rename / メ: metadata / コ: bookmarkData, cachedLocation, createLibrary, item, items, move, remove, rename, setAutoFolder / 記: record |
| App/HomeMenuCommands.swift | ― | コ: collection, createLibrary, delete, library, move, remove |
| App/QooViewerApp.swift | BookCollection×1 BookLayoutSettings×1 BookLibrary×1 BookMetadata×1 BookReadingState×1 Bookmark×2 CollectionItem×1 FileRecord×1 PageLayoutOverride×1 PageRotationOverride×1 | ブ: bookmarks / コ: item, items |
| Models/BookLibrary.swift | ― | コ: library |
| Models/BookSequence.swift | CollectionItem×2 | ― |
| Models/HomeMenuState.swift | BookLibrary×1 | コ: library |
| Models/ViewerAction.swift | Bookmark×3 | ― |
| Services/CollectionAutoFolderScanner.swift | ― | コ: collection, items, unregisteredURLs |
| Services/CollectionCoverExtractor.swift | CollectionItem×4 | レ: bookLayoutSettings, pageOverrides / コ: allItems, item, items, itemsAwaitingCover, locatorMaterial, markFailedCoversPending, remove, setCoverReady |
| Services/ComicInfoXML.swift | Bookmark×2 | ― |
| Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | ― | レ: bookLayoutSettings / コ: coverRevision, item, items, remove |
| Services/LibraryDataPruner.swift | BookReadingState×2 | ― |
| Services/LibraryImportExportService.swift | BookCollection×2 BookLibrary×3 BookReadingState×4 | ブ: bookmarks, delete / メ: allMetadata, metadata / レ: bookLayoutSettings, pageOverrides / コ: createLibrary, delete, item, items, pinnedFirstCollection, pinnedLastCollection, setAutoFolder, setAutoFolderSyncs / 記: register |
| Services/LibraryJSONSchema.swift | BookMetadata×2 | ― |
| Services/QooMeta/BookMetadataRecord.swift | BookMetadata×4 | ― |
| Services/QooMeta/MetadataDraftStore.swift | ― | メ: metadata |
| Services/QooMeta/MetadataRulesStore.swift | BookMetadata×3 | ― |
| Services/QooMeta/QooMetaLocalization.swift | BookMetadata×1 | ― |
| Services/StoredBookLocator.swift | ― | ブ: bookmarks |
| ViewModels/AppState.swift | Bookmark×4 | コ: bookmarkData, item, remove / 記: record, register |
| ViewModels/BookDataDeletion.swift | ― | ブ: delete |
| ViewModels/BookExportViewModel.swift | BookLayoutSettings×1 BookMetadata×1 | ブ: bookmarks / メ: metadata / レ: bookLayoutSettings, pageOverrides |
| ViewModels/BookLayoutEditorViewModel.swift | Bookmark×3 | レ: bookLayoutSettings, pageOverrides |
| ViewModels/BookRecordRelocator.swift | BookReadingState×3 | ― |
| ViewModels/BookSavedDataEraser.swift | BookReadingState×1 | ブ: delete / コ: delete, remove |
| ViewModels/BookTitleResolver.swift | ― | メ: metadata |
| ViewModels/CbzExportViewModel.swift | BookMetadata×1 | ブ: bookmarks / メ: metadata / レ: pageOverrides |
| ViewModels/CoverOverrideController.swift | ― | レ: bookLayoutSettings, pageOverrides |
| ViewModels/DataUndo/DataUndoSteps.swift | BookCollection×1 BookLibrary×1 Bookmark×4 CollectionItem×1 | ブ: delete, deleteRecording / コ: collection, delete, deleteRecording, items, library, remove, removeRecording |
| ViewModels/FileIdentity/FileLocating.swift | ― | コ: items |
| ViewModels/FolderAccessStore.swift | ― | コ: remove |
| ViewModels/KnownBooks.swift | BookReadingState×2 | ― |
| ViewModels/LibraryCleanupViewModel.swift | ― | ブ: bookmarks / メ: metadata / レ: bookLayoutSettings, pageOverrides / コ: remove |
| ViewModels/MetadataGenerator.swift | ― | メ: metadata |
| ViewModels/ShelfCoverImportViewModel.swift | ― | レ: bookLayoutSettings |
| ViewModels/SidePanelLibraryTreeModel.swift | ― | コ: cachedFileExists, collection, items, leadingItems, library |
| ViewModels/SmartLibraryCatalog.swift | BookReadingState×1 | メ: metadata |
| ViewModels/ViewerViewModel.swift | BookLayoutSettings×2 BookReadingState×7 Bookmark×13 | ブ: bookmarks, delete / メ: metadata / レ: bookLayoutSettings, pageOverrides |
| ViewModels/WelcomeLibraryState.swift | ― | コ: remove |
| Views/AccessPermissionsSettingsView.swift | ― | コ: remove |
| Views/AutoRename/AutoRenameSettingsWindow.swift | ― | コ: items |
| Views/BookmarkListView.swift | Bookmark×10 | ブ: bookmarks, rename / レ: bookLayoutSettings |
| Views/BulkRenameBookmarksSheet.swift | Bookmark×12 | ブ: bookmarks, rename, renameBookmarks / レ: bookLayoutSettings, pageOverrides |
| Views/ContentView.swift | BookReadingState×1 Bookmark×4 | ブ: bookmarks, rename / コ: collection, items, location, move, remove, rename / 記: record |
| Views/FileBrowser/FileBrowserActions.swift | ― | ブ: rename / コ: item, items, location, move, remove, rename |
| Views/FileBrowser/FileBrowserAutoRenameActions.swift | ― | コ: item |
| Views/FileBrowser/FileBrowserLibraryActions.swift | ― | コ: item |
| Views/FileBrowser/FileBrowserPane.swift | ― | コ: move |
| Views/FileBrowser/FileBrowserSecretFolderActions.swift | ― | コ: remove |
| Views/FileBrowser/FileBrowserTreeView.swift | ― | 記: register |
| Views/LibraryCleanupWindow.swift | ― | コ: remove |
| Views/LibraryImportWindow.swift | ― | ブ: bookmarks / メ: metadata |
| Views/MetadataEditor/MetadataEditorView.swift | ― | ブ: delete / メ: metadata / コ: delete, items, locatorMaterial, move / 記: record |
| Views/MetadataEditor/MetadataWorkspace.swift | BookMetadata×1 | メ: metadata / 記: record |
| Views/SecretFolderSettingsView.swift | ― | コ: remove |
| Views/SidePanelLibraryTreeSection.swift | CollectionItem×2 | コ: collection, item, leadingItems, library, remove |
| Views/SidePanelView.swift | Bookmark×10 | コ: location, move, remove |
| Views/ViewerView.swift | Bookmark×1 | ブ: bookmarks, delete |
| Views/Welcome/AddBooksPanel.swift | BookCollection×1 BookLibrary×1 CollectionItem×3 | コ: cachedFileExists, collection, item, items, library, setAutoFolder |
| Views/Welcome/BookCoverEditAreas.swift | BookLibrary×1 CollectionItem×1 | ― |
| Views/Welcome/CollectionCoverThumbnail.swift | CollectionItem×1 | ― |
| Views/Welcome/CollectionDetailView.swift | BookCollection×1 BookLibrary×1 CollectionItem×16 | ブ: delete, rename / レ: bookLayoutSettings / コ: cachedFileExists, cachedLocation, collection, coverRevision, delete, item, itemCount, items, library, location, locatorMaterial, move, needsSyncAttention, rename |
| Views/Welcome/CollectionGridView.swift | BookCollection×9 BookLibrary×1 CollectionItem×1 | レ: bookLayoutSettings / コ: cachedFileExists, canMove, collection, containsItem, coverRevision, delete, itemCount, leadingItems, library, move, rename |
| Views/Welcome/CollectionItemOpening.swift | CollectionItem×1 | コ: bookmarkData |
| Views/Welcome/CollectionSettingsPopover.swift | BookCollection×1 | コ: collection, setAutoFolder, setAutoFolderSyncs |
| Views/Welcome/CollectionSidebar.swift | BookCollection×8 BookLibrary×6 | コ: canMove, collection, createLibrary, hasLibraryNamed, itemCount, library, move, needsSyncAttention, remove, rename |
| Views/Welcome/CollectionTile.swift | BookCollection×1 CollectionItem×5 | ― |
| Views/Welcome/CrossFeatureActions.swift | ― | コ: item |
| Views/Welcome/HomeBookTransfer.swift | ― | コ: collection, item |
| Views/Welcome/Inspector/HomeInspectorBookView.swift | BookLibrary×2 CollectionItem×3 | コ: bookmarkData, collection, item, items, library |
| Views/Welcome/Inspector/HomeInspectorMetadataSection.swift | BookMetadata×1 | メ: metadata |
| Views/Welcome/Inspector/HomeInspectorPane.swift | BookCollection×1 BookLibrary×1 | レ: bookLayoutSettings / コ: cachedFileExists, collection, coverRevision, item, itemCount, leadingItems, library |
| Views/Welcome/LibrarySettingsPopover.swift | BookCollection×1 BookLibrary×1 | コ: collection, pinnedFirstCollection, pinnedLastCollection |
| Views/Welcome/MissingBooksCleanupSheet.swift | ― | コ: remove |
| Views/Welcome/SmartLibrary/SmartLibraryPane.swift | ― | メ: metadata / レ: bookLayoutSettings / コ: items, move, remove |
| Views/Welcome/WelcomeLibraryPane.swift | BookCollection×2 BookLibrary×1 | コ: collection, library |
| Views/Welcome/WelcomeView.swift | BookLibrary×4 | コ: collection, items, library, move, pendingItems, setAutoFolder |

---

## 9. 共通化で「今」と変わるマス

### 9.1 変わるマス(すべて合意が要る)

列「根拠」は §3.3 の振り分けの 3 つ: (a) 仕様に反する (b) 現実でユーザーデータに触れる (c) CLAUDE.md・docs の決まりに反する。「目的」= 窓口を
1 つにすること自体の結果で、利用者に見える結果は変わらないもの。

| # | 変わること | 利用者に見える違い | 根拠 | 現実 | 決め方 |
|---|---|---|---|---|---|
| V1 | ブックマークを書くのは `BookmarkStore` だけになる(ビューアの追加・目次の取り込み・鍵の解決の保存・差し替えの削除を移す)。知らせの名前・userInfo は同じで、出すのはストアになる(ビューアは自分の書き込みの知らせも受けて読み直す ―― 自己エコーの判定 `object === self` が効かなくなる) | 無い(読み直しが 1 回増えるだけ。表示は同じ) | 目的 | 起きる | 決まりから(R2・R4) |
| V2 | 読書位置を消すときは、いつも `.bookReadingStatesDidDelete` を出す(今は削除役だけ。差し替えでの作り直し・書き出し後の片付けも出すようになる)。表示設定を書いたときの `lastShownDisplaySettingsDidChange` を、読み込みの上書きでも出す | 同じ本を別の窓でも開いているとき、片方の窓の差し替え・書き出し後の片付けで行が消えたら、もう片方の窓は消えた行へ書かなくなる(以後その窓の位置は残らない ―― E4 と同じ扱い)。読み込みで上書きした本の「最後に表示していた向き」が、開いていたブックマーク・レイアウトの編集にすぐ出る | (c) docs/06 の規約 9「削除済みの行へ書かない」、2026-10-04 の監査 BE-5「読書位置の変化を知らせる」 | まれ | 決まりから |
| V3 | 保存の失敗を、すべての窓口が `lastSaveErrorMessage` に残して `NSLog` する | 無い(画面には出さない) | (c) docs/06 の規約 7 | まれ | 決まりから |
| V4 | 付け替えの道を 1 本(M2)にする。開いて見つかった移動でも表紙の抽出の控えを付け替え、5 つの窓口へ当てる順を揃える | コレクション機能が OFF の間に表紙の指定を変えた本を、Finder で動かしてから開き、その後 ON に戻したとき、古いパスの控えが残らない(今は残り、作り直しで見つからない本として 1 回試すだけ ―― 新しいパスも知らせで控えられる) | 目的(R3) | まれ | 決まりから |
| V5 | 「保存データを持つ本」の基の集合を 1 つにする: **どこかの窓口(読書位置・ブックマーク・レイアウト・メタデータ・コレクションの本)に行がある本。ファイル名から読んだだけのメタデータの行(`isParsedOnly`)だけを除く**(付け替え・置き換えの `BookRecordRelocator.knownBookIDs` と同じ基に、読みだけの行の除外を足したもの)。各機能の一覧(書き出しの窓・ブックマークとレイアウトの編集・メタデータの編集・掃除のウインドウの「手を入れたメタデータ」)は、この基から M2 の名前の付いた絞り込みで作る | 明るさの補正・表紙の切り出し位置・指紋・取り込み済みの印だけを持つ本が、(1) 本ごとの保存データの削除ウインドウに出て消せる (2) シークレットフォルダの設定の「このフォルダ内の保存データを削除」で消える (3) 本でないフォルダの掃除の候補に入る (4) 起動時の同定の記録の掃除で残り、Finder での移動に付いていく (5) コレクション表紙の zip の照合の相手になる | (a)(b) | 起きる | **§10 の Q1 で A に決定(利用者、2026-12-07)** |
| V6 | 同じ本の読書位置の行が 2 つあるときに使う行を、窓口の 1 つの決まりにする(ビューアと同じ「先に見つかった行」) | スマートライブラリの進み具合が、新しいほうの行ではなく先に見つかった行から出る(重複があるときだけ) | 目的 | まれ(作る前に必ず探すので、重複は作られない) | R0(アプリ内の表示) |
| V7 | 表 A の保存先をまたぐ操作(すべてのデータの削除・書き出しへの参加・移動への追従・記録の掃除で残すパス)を、登録表(M4)から作る | 無い(今の一覧と同じ結果になることをテストで確かめる。§5 の表 A で今の一覧と食い違う行は V に足す) | 目的 | ― | 決まりから |
| V8 | 画面が保存先へ直に触る所をなくす(`@Environment(\.modelContext)` と、シーンの `.modelContext`・`.modelContainer`、`@AppStorage`) | 無い | 目的 | ― | 決まりから |
| V9 | テストホストで、実物のアプリの保存先へ書く仕事を止める: 起動時の仕事(既定のグループを作る・表紙の分離と保存の移行・孤児の掃除)と、テストホストのアプリに渡している実物の置き場所(コレクション表紙・元画像・札・`.shared` のキャッシュ ―― AppStoresDependencies.swift:72-76) | 無い(開発者の Debug の保存データとキャッシュが、テストの実行で書き換わらなくなる) | (c) CLAUDE.md「anything the app would do on its own that touches shared state … is switched off under `RuntimeEnvironment.isRunningTests`」、メモリ `launch-work-runs-in-test-host` | 起きる(テストのたび) | 決まりから(CLAUDE.md で決まっているので問わない ―― `verify-existing-spec-before-implementing` の 7) |
| V10 | **機能は窓口の値の型と ID だけを受け取る**(M1d)。窓口の約 60 の関数の引数・戻り値を `@Model` から値の型へ変え、受け取る78 のファイル(§8.2)を直す。SwiftData の行を画面どうしで共有していることで書いた値がすぐ見えていた所は、今ある知らせ・`revision` で取り直す(R14) | 無い(表示・動きは同じ。値を取り直す回数が増える所は、メインの負担を窓口の関数ごとに数える ―― R9) | 目的(利用者の指示 2026-12-07「載せ替えても機能に影響が無いように」) | ― | 目的 |
| V11 | 表紙の元画像のファイルを消すのを、メインの外(画像の保管の部品)で行う(今は `LayoutStore` がメインで同期に消す ―― 表 D の D-35) | 無い | (c) CLAUDE.md「Blocking file I/O … never runs synchronously on the main actor」 | 起きる(コレクション表紙を既定に戻す・置き換えるたび) | 決まりから |
| V12 | 古いコメントを直す: `BookSavedDataEraser` の型コメント(「メタデータの編集ウインドウの右クリックが使う」―― 今は使っていない)、`CollectionCoverExtractor.relocateBooksChangedWhileDisabled` のコメント(消えた `LayoutStore.reconcileBookIDIfMoved` を指す)、`QooViewerApp` の環境設定のシーンのコメント(リセット画面が `modelContext` を使うとある ―― 今は使っていない)、`BookmarkStore` の「ビューアが直接書く」の説明 | 無い | ― | ― | 決まりから |

### 9.2 書く前に待つ所の点検(`db-access-wait-checklist-2026-12-07.md`)

最初の版のこの節は、調査の途中で目に入った 5 件を「範囲の外」として見送っていた。利用者の指摘(2026-12-07:「本当に見送って大丈夫なの?今回で DB まわりを
きちんと整備しておきたい」)を受けて、**永続化するデータを書く前に待つ所をすべて**(候補 144 か所、まとめた後 91 行)点検表にし、待った後に確かめるべき 6 つ
(機能の旗・書いてよい文脈・対象がまだあるか・付け替え・持ち主が生きているか・後の操作が勝つ)をマスごとに確かめた。欠けは 79 マス。

| # | 変わること | 利用者に見える違い | 根拠 | 決め方 |
|---|---|---|---|---|
| V13 | 点検表 §4.1 の F1〜F10 を直す(71 マス)(待った後に今の状況で決め直す。1 つの組は 1 か所の直し ―― 例: フォルダの設定を足す 9 か所は `FileRecordStore.prepareFolderSettings` の 1 か所) | 待つ間に状況が変わったとき(窓を閉じた・本が動いた・保存データを消した・機能を OFF にした・シークレットフォルダにした・後から別の値を選んだ)に、誤った先・古い値で書かない・消さない。書かなかったときは知らせる | 点検表 §4 の P1(CLAUDE.md・網羅表の決まり)・P2(ユーザーデータ) | 決まりから |
| V14 | 書き出し後の片付けの範囲 | **変えない**(片付けの時点にあるものをすべて消す。書き出しの間に足されたものも) | ― | **§10 の Q2 で B に決定(利用者、2026-12-07)**: この設定は使う人が限られ、「保存データ: 削除」で書き出す人は DB に情報が残ること自体を望んでいない |

範囲外にしたもの(8 マス。書き出し後の片付けの 1 マスは利用者の決定)は、点検表 §4.2 に事実の根拠(待つ間に起こせない・既存の決まりで許された状態と同じ・後の操作が勝つ決まりどおり)を書き、ソースにも「範囲外」の
コメントを書く。点検表 §5 の確かめられなかったこと(シートを出したビューが消えたときに閉包が呼ばれないか)は、直す前にテストの口で確かめ、呼ばれるならそのマスを欠けに
書き換えて振り分け直す。

最初の版で見送っていた 5 件の行き先: ブックマーク・レイアウトの編集の「＋」→ F10、`setPageLayout` → F1(ビューアにも同じ欠けがあった)、表紙の画像のシークレット → F2、
コレクション表紙の zip → F2、起動時の掃除 → F5(開いている本だけでなく、待つ間に置き換えで来た本の保存データを消しうることが分かった)。

## 10. 決めてもらう問い(1 つずつ聞く ―― メモリ `one-topic-at-a-time-in-discussions`)

既存の仕様・決まりで答えが出るものは §9 に「決まりから」と書いた。それで決まらないものだけを、ここに並べる。

| # | 問い | 選択肢 | 推奨 |
|---|---|---|---|
| Q1 | 「保存データを持つ本」(掃除のウインドウの一覧・シークレットフォルダの設定の削除の対象・本でないフォルダの掃除の候補・起動時の記録の掃除で残す本・コレクション表紙の zip の照合)に、**明るさの補正・表紙の切り出し位置・指紋・取り込み済みの印だけを持つレイアウトの行の本**を入れるか。今は入れていない(`KnownBooks.collect` が狭義のレイアウトのある本だけを数える)。付け替え・置き換えは入れている(`BookRecordRelocator.knownBookIDs`) | A: 入れる(付け替えと同じ「どこかの窓口に行がある本」を基にし、読みだけのメタデータの行だけ除く)/ B: 今のまま入れない | A。今は、補正・切り出し位置だけを持つ本が掃除のウインドウに出ず消せない、シークレットフォルダへ入れて「このフォルダ内の保存データを削除」してもその行が残る、ほかに覚えている理由(履歴・メタデータの行など)が無ければ起動時に同定の記録が消えて Finder での移動に付いていけない ―― **決定: A**(利用者、2026-12-07) |
| Q2 | 環境設定「保存データ: 削除」で本を書き出した後の片付け(書き出した本のブックマーク・レイアウト・メタデータ・読書位置を消す)は、**書き出しの間にほかの窓で足したブックマーク・レイアウトも消す**(ViewerView.swift:1151-1157。取り消せない)。書き出しに入っていないものまで消してよいか | A: 書き出しを始めた時点にあったものだけ消す(後から足したものは残す)/ B: 今のまま、片付けの時点にあるものをすべて消す | A。書き出しに入っていない利用者の作業を、取り消せずに消さないため(点検表 F11) ―― **決定: B**(利用者、2026-12-07。使う人が限られる設定で、「保存データ: 削除」で書き出す人は DB に情報が残ること自体を望んでいない) |

---

## 11. 確かめ方(マスごとのテスト)

**テストの名前の列は、この文書の表に合意してから洗い出す**(前回の網羅表 §5 と同じ順。枠が決まる前にテストを数えると、誤った列のまま増える ――
メモリ `analysis-frame-first` の 4)。ここでは確かめ方の形だけを決める。

| 何を | どう(CI) | 実機 |
|---|---|---|
| 表 0 | 文脈ごとに、書き込みの入口が断る・淡色にすることを、今のテスト(`SecretFolderTests`・`FeatureTogglePersistenceTests`・`LibraryFeatureToggleTests`・`ViewerViewModelTests` など)で確かめ、窓口を移した後も同じテストが通ること | 無し(画面を変えない) |
| 表 A の「全」「JSON」「追」の列 | **登録表(M4)から作った一覧が、今の一覧と同じ**であることを、今の一覧を書き写した期待値と比べるテスト(すべてのデータの削除で消す場所、書き出しに入るキー、移動で付け替える種類、記録の掃除で残すパス)。種類を足して登録し忘れたら落ちるテスト(保存先に触る型をすべて数えて、登録表と突き合わせる) | 無し |
| 表 A の「試」の列 | すべての窓口を、保存先の部品を差し替えて組み立てられること(`AppStoresHarness`)。テストの実行の前後で、Debug の保存先(`com.qooProject.qooViewer.debug` の defaults・Application Support・Caches)が変わらないこと(全体のテストの後に比べる ―― メモリ `launch-work-runs-in-test-host`) | 無し |
| 表 B | 出来事ごとに、すべての種類を載せた 1 本のテスト(前回の `CoverageMatrixTests` と同じ形 ―― 配線そのままで出来事を起こし、種類ごとの結果を見る)。読書位置は `ReadingStateStore` のテストを新しく作り、今の `ReadingStateReplacementTests`・`LibraryDataPrunerTests`・`BookRecordRelocatorTests`・`LibraryBackupTests` を移す | 無し |
| 表 C | 行ごとに、今のテスト(`ViewerViewModelTests`・`BookLayoutEditorTests`・`MetadataWorkspaceTests`・`HomeInspectorTests`・`BookExportViewModelTests`・`LibraryCleanupTests`・`SecretFolderTests`・`LibraryImportTests`・`ShelfCoverImportTests`・`DataUndoTests`・`CollectionStoreTests`・`SmartLibraryTests` など)が窓口を移した後も通ること。§9 の変わるマスは、変わった結果を確かめるテストを足す | 無し |
| 表 D・§8.2 | M6 の検査(`scripts/ci/check-persistence-access.sh`)が、表 D の箇所と、窓口の外の `@Model` の型名(§8.2)が無くなったことを守る。検査そのもののテスト(許した所の外に書くと落ちる)を `scripts/ci/` の流儀で | 無し |
| メインの負担 | 窓口の関数ごとに、1 万冊での全件の読み出しと保存の回数を数えるテスト(`FileRecordStore.saveCount` と同じ口を窓口に置く) | 無し |
| 移行(版) | 今回は形を変えないので、`StoreSchemaGuardTests`(世代が増えていない)・`StorePersistenceTests` が通ること | 無し |

## 12. この後

1. §10 の問いを 1 つずつ決める(Q1 から)。決まったら §9 と表のマスを直す。**Q1 は 2026-12-07 に A で決定し、§9 の V5 と表のマスへ反映した。** Q2 は 2026-12-07 に B(今のまま)で決定。
2. 表 0・A・B・C・D・E の全マスに合意をもらう。
3. テストの名前を洗い出して §11 に書き、実装の段を決める(段ごとの作業表は、前回と同じく `docs/plans/db-access-stage*-worktable-*.md` に)。
4. 実装・レビューは表のマスごとに。レビューの指摘は振り分けの表(`docs/plans/db-access-review-triage-*.md`)を書いてから直す(メモリ `review-findings-triage-gate`)。
