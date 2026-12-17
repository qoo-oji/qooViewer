# 照合役の指摘の振り分け(write-permission-plan-2026-12-16)

## 1 回目(2026-12-16)

| 番号 | 重さ | 指摘 | 採否 | 理由・直したこと |
|---|---|---|---|---|
| 1 | blocking | コレクション側のシークレットフォルダの判定(追加の断り・表紙)の扱いが無い | 採る | 断って冊数を知らせる判定・表紙を作らない判定は「書かないためだけ」ではないので残す、と表 1 の 3 に書き、表 4 に「コレクションへの追加と表紙」の組を足した(コレクションの行は常に `.kept` なので、消すとシークレットフォルダの本がコレクションに入る ―― 差 2)。表 6 に `secretBooksStayOutOfCollections` |
| 2 | blocking | 表示中にフォルダを足した後、押せる見た目で黙って何もしない項目ができる(規則に反する) | 採る | 書き込みを伴う項目の淡色と知らせを `Recording.of` で決め、一覧の変化で決め直す(表 1 の 4、表 2 の 2 の「後」、表 2 の 1 の見込み、表 5)。表 6 の 2 で淡色の値も確かめる |
| 3 | blocking | 既存の `secretBooksLeaveNoRecord` はフラグしか見ておらず、3 つの組を確かめていない | 採る | 窓口での止め方は `secretFolderBookWritesNothing`、式の統一は `noRecordBooksSkipHistoryLastBookAndCollections` に替えた。`registersMetadata` の組は下の 9 で取り下げた |
| 4 | should-fix | 母体を「行ごとに判定を渡す」は表 3 のまとめての口では渡せない | 採る | 「今の絞り込みを残して記録するを渡す」(差 0)に替えた。表 3 の insert に「まとめての口は 1 つの値」と書いた |
| 5 | should-fix | 取り消しの戻しを `.kept` にするのは「例外なし」と食い違う | 採る(依頼者に伺う) | 表 1 の 5 に「例外なしに対する唯一の例外」と明記し、表 1 の合意で決めてもらう。取り消しで戻らないと、黙って戻らない操作になる(規則に反する)ので、案は `.kept` のまま |
| 6 | should-fix | 読み込みの `removingSecretFolderBooks` は機能の側の同じ判定。どの時点の一覧かも未定 | 採る | 冊数を知らせるための判定として残す(表 1 の 3)。ファイルのシークレットフォルダを先に足してから判定する、と表 2 の 4 に書いた(順の変化も表 2 の 4 の main と後に入れた) |
| 7 | should-fix | 表 2 の 2 のテストが一部しか確かめない。取り消しのテストもブックマークだけ | 採る | `folderMadeSecretWhileOpenStopsRecording` の確かめる範囲を表 2 の 2 の全部に、取り消しは `undoRestoresSecretFolderData`(ブックマークと履歴。コレクションは常に `.kept` で今と変わらない)に広げた |
| 8 | nit | 表 5 に無い新しい宣言 | 採る | 表 5 に AppState の決め直し・編集の可否・`ImportSummary` の欄を足した。テストのファイルは `RecordingTests.swift` と既存の `SecretFolderTests.swift` に置く。func の見込みを +4 にした |
| 9 | nit | 判定の材料が狭くなる・件数の不一致・規則の文面 | 採る | 2 つの材料を見る所は、それぞれ `Recording.of` に通すと表 7 に書いた。式は「recordingRule のほかに 8 か所」に揃えた。規則と docs/06:624-626 の書き換えを表 1 の 9 に足した |
| ―― | (自分で見つけた) | `registersMetadata` の重複を消すと、既存のテスト `libraryActionsAreDisabled`(`skipsPersistence: false` で StackNest の本を断る)の期待値が変わる | ―― | 表 4 から組を外し、残す理由を表 7 に書いた |

## 2 回目(2026-12-16、実装の差分 9606911b..作業ツリー)

| 番号 | 重さ | 指摘 | 採否 | 理由・直したこと |
|---|---|---|---|---|
| 1 | 表 6 | `folderMadeSecretWhileOpenStopsRecording` が表 6 の 2 の範囲を確かめていない | 採る | ページのレイアウトの設定を足した。メタデータ・履歴・最後に開いていた本・キャッシュ・AppState の淡色は別のテストが確かめているので、表 6 の 2 の文面をそのテスト名を指す形に直した |
| 2 | 表 6 | 取り消しのテストが履歴を確かめていない | 採る | `undoRestoresSecretFolderData` に履歴の削除と取り消しを足した |
| 3 | 表 6 | 読み込みのテストが 2 つのカテゴリとコレクションを確かめていない | 採る | 実在する本(ExportSource.zip)で、ブックマーク・レイアウト・読書位置・メタデータを飛ばし、コレクションは取り込むことを確かめる形に書き直した |
| 4 | 表 6 | `canAddCurrentBookToCollection` が設定の無い AppState で常に偽(何も確かめていない) | 採る | コレクションの機能を ON にした設定を渡し、シークレットではないとき真・シークレットのとき偽を確かめる |
| 5 | 表 6 | `secretFolderBookWritesNothing` が表の文面の一部しか確かめていない | 採る | ページのレイアウトの設定を足し、表の文面を確かめるものに合わせた(履歴・最後に開いていた本・サムネイルは別のテスト名を書いた) |
| 6 | 規則 | `withValue` の外で `Recording.of` を読み、アプリの一覧(共有の状態)に結果が左右される | 採る | 「シークレットではない」ときの値も空の一覧(`SecretFolderStore.Matcher([])`)を渡して確かめる |
| 7 | 表 1 の 3 | 書き出しのシートの淡色が `isSecretAppWide` を直に見ている | 採る | `Recording.of` に替えた(ホームの呼び出し元はウインドウの値だけを渡すので、本ごとの判定はシートに残す)。表 5 に足した |
| 8 | 規則 | `backfillIdentifiers` の前の `!skipsPersistence` が書く前の同じ判定 | 採る | 外して `!isInTrash` だけにした |
| 9 | docs | 規則と docs/07 が `resolveKeys(persists: true)` のまま | 採る | `resolveKeys(recording:)` に直した |
| 10 | docs | docs/15 が `Job.savesToDisk` のまま | 採る | `Job.recording` に直した |
| 11 | 規則 | 規則の「joins that list and its guard」が「前に guard を足さない」と食い違う | 採る | 「書く口に `Recording` を渡す」に直した |
| 12 | 表 5 | `ImportSummary.secretFolderSkippedBookIDs` が表 5 に無い | 採る | 足した |
