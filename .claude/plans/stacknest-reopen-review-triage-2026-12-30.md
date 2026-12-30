# 履歴からの開き直し(2026-12-30)のブランチ全体のレビューの振り分け

3 件とも直すことに依頼者が合意した(2026-12-30。2 の振る舞いの変更を含む)。

| # | 指摘 | 仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 何回目 | 実装か仕様か | 影響範囲 | 判定 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | シークレットウインドウで開く頼みが、用意に 10 秒を超えた後・時間切れの後に届くとノーマルの窓で開く | 計画 表 2 の 5、「シークレットウインドウでは何も残さない」 | 触れる(履歴・読書位置・StackNest への書き戻し) | まれ(用意が 10 秒を超える本) | 無し | 1 | 実装 | `StackNestSessions.reopen` / `receives`、`StoredBookLocator.status`、`RecentFilesStore.resolveForOpening`(右クリックの 2 か所が渡す)、`AppDelegate.application(_:open:)` | 直す: 券ごとに控え、遅れて届いたら新しいシークレットウインドウで開く |
| 2 | 「中止」の後、頼みが終わるまで、StackNest から同じ本を開いても何も起きない | 計画 表 2 の 4(「中止」なら届いた本は開かない) | 触れない | 起きる(起動が遅いので中止し、StackNest から開く) | `ResultWaiters` の `left` | 2(実装の照合の A-1 で却下した) | 仕様 | `BookOpening.cancelOpen`、`resolveForOpening` の確かめ。`waitToOpen` のほかの 17 か所は変わらない | 仕様を直す: 中止で頼みも取り消し、受け付け済みの本はふつうに開く |
| 3 | 届いた後も頼みが止まらず、StackNest が起動し終えるともう一度渡す | 計画 表 2 の 3 | 触れない | まれ(起動待ちの間に StackNest からも開く) | 部品の取り消し | 1 | 実装 | `StackNestSessions.receives` | 直す: 届いたら頼みを取り消す(1・2 と同じ仕組みの中) |
| 4 | 部品の理由の文を書式として扱う(`BookOpenFailure.message`) | 無し | 触れない | 起きない(部品の文に「%」が残らない) | 無し | 1 | 実装 | 無し | 範囲外 |
| 5 | 題名が「/」で始まる StackNest の本の、履歴の削除のバッジ | 無し | 触れない | まれ、見た目だけ | 無し | 1 | 実装 | 無し | 範囲外(後の「共通部品との重なりの再点検」の 3 で直した) |

## 同件チェック(アプリ全体。2026-12-30)

| 誤りの形(元の指摘) | 数えた所 | 見つかった残り | 処置 |
|---|---|---|---|
| 開き方の指定を頼んだ閉包だけが持ち、結果が別の道で届くと失われる(1) | `waitToOpen`・`resolveForOpening` の呼び出し全部、`openInNewWindowOrTab`・`isPrivateModeDefault` を使う所全部 | 0 件 | 別の道(`application(_:open:)`)で届くのは StackNest の渡し直しだけ。ほかは待った同じ閉包が指定を持つ |
| 要らなくなった頼みの控えが残り、後の頼みを黙って捨てる(2) | 走っている仕事の控え(辞書・集合・印)で後の頼みを断る所全部 | 3 件: (a)「次の本へ」の探索(`siblingProbeKey`)、(b) 履歴の頼みを待つ間に別の本を頼む・窓を閉じる、(c) リスト表示のアイコン(`FileBrowserListSystemIcons.loading`) | (a) 直した(`dropSupersededOpenWaits`)。`nextBookWorksAgainAfterAnotherRequestSupersededTheProbe` は直す前のコードで落ちる。(b) 今のまま: 届いた本が遅れた渡し直しか、利用者が開いたものかを見分けられず、開くと後から頼んだ本を置き換える。頼みは 1 度届けば消えるので、もう 1 度開けば開く。(c) 範囲外: 2 つの窓で同じフォルダを同時に出したときの絵だけで、行が描き直されれば出る |
| 答えが先に別の道で出たのに、頼みを止めない(3) | `withDeadline`・`SingleResume`・`ResultWaiters` を使う所全部、`waitToOpen` の確かめの中身 | 0 件 | 外へ頼み続けるのは StackNest の渡し直しだけ。ほかの確かめは読むだけで、期限で取り消される |

## 2 回目のレビュー(ブランチ全体。2026-12-30、fd865117 まで)

依頼者が、1 を直し 2・3 は理由をコードに残すことに合意した。

| # | 指摘 | 仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 何回目 | 実装か仕様か | 影響範囲 | 判定 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 渡し直しを待つ間に続けて渡された本が、読み終わった順に開く | `application(_:open:)` のコメント「渡された順に並ぶ」 | 触れない | まれ(履歴の頼みが残る間に、StackNest で何冊か選んで開く) | `stackNestHandoffBurst`(開いた順のまとめ) | 1 | 実装 | `AppDelegate.application(_:open:)` だけ | 直す: 届いた順の列に積み、1 つずつ読む |
| 2 | シークレットで頼んで届かなかった券が残り、後日ふつうに開いた 1 回がシークレットになる | 「シークレットウインドウでは何も残さない」 | その 1 回の履歴・読書位置が残らない | まれ | 無し | 2 | 仕様 | 無し(コメントだけ) | 範囲外: 忘れると、遅れて届いた本がノーマルの窓で記録を残す。見分ける手段が無いので、残さない側 |
| 3 | 別の本に置き換えられた頼みの本を StackNest から開くと、1 回目は開かない | 後から頼んだ本が勝つ(docs/04 の開く意図) | 触れない | まれ | 無し | 2 | 仕様 | 無し(コメントだけ) | 範囲外: 開くと後から頼んだ本を置き換える。もう 1 度開けば開く |

| 誤りの形(1 の同件チェック) | 数えた所 | 見つかった残り | 処置 |
|---|---|---|---|
| 続けて届くものを 1 つずつ別の仕事で待ち、終わった順に処理する | 外から「開く」が届く口(`application(_:open:)`)、繰り返しの中で本を開く・仕事を始める所、知らせを受けて仕事を始める所(機械で抜き出して読んだ) | 0 件 | 直した `application(_:open:)` だけ。`booksHandedOverWhileAskingOpenInOrder` は直す前のコードで落ちる。Finder からの「開く」は先の回を取り消してまとめ直し、履歴の記録は前の記録を待つ。知らせを受けて始める仕事は、読み直しなど届いた順で結果が変わらないものか、上限の値を渡すだけのもの |

## 共通部品との重なりの再点検(2026-12-30)

依頼者の指示「すべて修正し、順に処理する列の共通部品化も実施して」。

| # | 指摘 | 仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 何回目 | 実装か仕様か | 影響範囲 | 判定 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 「中止」で確かめを取り消す仕組みを、履歴が `BookOpening` の控えを出し入れして持つ | 要求 Q45・Q53 | 触れない | 起きる | `BookOpening.waitToOpen`(取り消しの口が無い) | 1 | 実装 | `waitToOpen` の呼び出し全部(確かめは読むだけで、結果は前から捨てていた) | 直す: `waitToOpen` が確かめを持ち、「中止」と呼び出し側の取り消しを伝える |
| 2 | 届いた参照ファイルを期限の無い `FileSystem.run` で読む | CLAUDE.md「応答しないかもしれない場所は `read(at:)`」 | 触れない | まれ | `FileSystem.read(at:)` | 1 | 実装 | `AppDelegate.application(_:open:)`、`AppState.reloadIfStackNestReferenceChanged` | 直す |
| 3 | `BookPathCell` に鍵でなく題名を渡す | 要求 Q45 | 触れない | まれ(題名が「/」で始まる本のバッジ) | `BookPathCell` | 2(前に範囲外) | 実装 | `HistoryCleanupWindow` | 直す: 鍵と別に見せる文を渡せるようにする |
| 4 | 渡したアプリの名前を 2 か所に書く | 要求 Q53 | 触れない | - | `MangaBook.handedOverBy` | 1 | 実装 | `FormatBadgeView` | 直す: `StackNestText.senderName` |
| 5 | 「前の仕事が済んでから次をする」を 11 か所がそれぞれ書く | 要求 Q50・Q53 | 触れない(順は今のまま) | - | 無し(`previous?.value` で探して 10 か所、`unreadReferences` で 1 か所) | 1 | 実装 | 表の下の 11 か所 | 直す: `SerialWork`(`Models/DelayedTask.swift`)を作り、全部を載せる |

`SerialWork` の口: `add`(頼む)・`settle`(すべて終わるまで待つ)・`isEmpty`・`tasks`(済んでいない仕事)・`cancelAll`(止めて忘れる)。

載せた所: `AppDelegate`(StackNest から届いた本)・`RecentFilesStore`・`MetadataGenerator`・`BookRecordRelocator`・`FileBrowserOperations`・`SmartLibraryCatalog`・`CollectionSettingsPopover`・`HomeInspectorTagsModel`・`MetadataWorkspace`(2 つ)・`MetadataEditorModel`。

動きの差は 1 つ: `SmartLibraryCatalog` は、集め直しが途中で抜けた後に画面から消えると「読み込み中」が残りえた(控えが空に戻らなかった)。今は下りる。

| 誤りの形 | 数えた所 | 見つかった残り | 処置 |
|---|---|---|---|
| 前の仕事の `Task` を控えて次の仕事が待つ(5) | `await …?.value` の全部(名前によらず) | 部品の外に 0 件。残る 10 件は、起動の準備・規則の読み込み・付け替えの済みなど、1 つの仕事を 1 度待つだけ | 無し |
| 順番を待つ仕組みで、列ではないもの(5) | 計画の時に読んだもの | `AddBooksPanel.queuedURLs`(待つ間の分をまとめて 1 回)・`pageFlipQueue`・`ConcurrencySlots`(同時の数)・`CollectionCoverExtractor`(優先つき)・`ReadTurns`(途中の頼みを捨てる) | 載せない: 働きが違う |
| 参照ファイルの読み取り(2) | `loadThroughFileSystem` の呼び出し全部 | 開く前に読む 2 か所は直した。本を読み込む側(`BookLoader`)は、札の「中止」で止める決まりどおり | 無し |
| `waitToOpen` の確かめが、取り消されて困る副作用を持つ(1) | `waitToOpen` の呼び出し全部 | 0 件(読むだけか、作った値を呼び出し側へ返すだけ。許可の解決は待つだけで、解決の仕事は止まらない) | 無し |
| 鍵でなく見せる文を渡す・名前の直書き(3・4) | `BookPathCell`・`FormatBadgeView` の呼び出し、`"StackNest"` の文字列 | 0 件 | 無し |
| テストの同じ写し | `Gate` | 2 件(`PendingBookOpensTests`・`BookOpeningCheckTests`) | `Support/Gate.swift` へまとめた |

## 3 回目のブランチ全体のレビュー(2026-12-30)

| # | 指摘 | 仕様の行 | ユーザーデータ | 現実に起きるか | 既存の仕組み | 何回目 | 実装か仕様か | 影響範囲 | 判定 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 「最近使った項目を開く」だけ、StackNest の本に印が付かない | CHANGELOG「どの一覧でも」 | 触れない | 起きる | `FormatBadgeView.plainTextTitle` | 1 | 実装 | 文字だけの題を作る 3 か所 | 直す: `plainTextTitle` が「(StackNest) 題名」を返す |
| 2 | 「次の本へ」が効かなくなる不具合の修正が CHANGELOG に無い・余分な空行 | CHANGELOG の書き方 | 触れない | - | - | 1 | 文書 | CHANGELOG | 直す |

| 誤りの形 | 数えた所 | 見つかった残り | 処置 |
|---|---|---|---|
| 形式の印を付ける所が、ファイルを指さない鍵の本を扱わない(1) | `plainTextTitle`・`bookExtension(forBookID:)` の呼び出し全部 | 0 件(同じフォルダのファイルはファイルの本だけ、タイトルは `bookWindowTitle` が付ける、書き出しの絞り込みはファイルの本だけ) | 無し |
