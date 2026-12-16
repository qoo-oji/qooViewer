# 照合役の指摘の振り分け(db-stage11-book-lists-plan-2026-12-16)

## 1 回目(計画の案、実装前)

| 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 理由・処置 |
|---|---|---|---|---|---|---|---|
| 1 置き換え(ゴミ箱へ)では移った先の行がゴミ箱の中のパスへ移る差が表 2 に無い | CLAUDE.md 表 4 の決まり・Q08・Q31 | 履歴(画面の位置)・母体(作り直せる) | 「置き換える」の操作のたび | BookRecordRelocator.swift:51-56 が `replacedIntoTrash` を先に当てる。main の履歴・母体は `relocations` だけ(MetadataCorpusStore.swift:97-121) | 1 | 採る | 表 2 の 4 に置き換えの場合の差を書いた(元の 3 の「移った先に行がある」は、ゴミ箱へ送らない置き換え以外では起きないので 4 にまとめた)。表 4 の差を数え直し、表 6 に replacingMovesTheReplacedRowsIntoTheTrash |
| 2 「次の確かめ」はアクティブ化・着脱ではなく付け替えの直後 | Q01・Q23 | 無し | ― | AppStores.swift:745-747 が付け替えの後に `scheduleRefresh` | 1 | 採る | 表 2 の 4 を「付け替えの直後の確かめで消え」に直した |
| 3 表 4「移し替え」に差 0 の候補が無い | Q07・Q08 | 履歴(v1.20 より前の形式) | v1.20(2026-08)より前から直に上げた利用者だけ | RecentFilesStore.swift:558-564・741-746 | 1 | 一部採る | 2 つ目の候補の差の中身を書いた(確かめを待つ間、履歴の一覧が空)。パスの無い行を確かめで埋めてから移す形は、ブックマークを FileIO で解く確かめ(`ItemStatus.judge`)を窓口の移し替えの中へ持ち込むか、移し替えを窓口の外のストアに置くことになり、要求 Q37(移し替えは窓口の中、外はきっかけ 1 つ)と両立しない。差は表 2 の 2 で依頼者に伺う |
| 4 元を消すことが主計画の段 11 の確かめ・提案と食い違い、表 2 の「main」が main の振る舞いでない | 主計画:205・提案 §7・make-plan.py の表 2「main」 | UserDefaults・corpus.json | ― | RecentFilesStore.swift:86-88 | 1 | 採る | 表 2 の 3 の「main」を今の振る舞い(置き場と、消えるのは利用者の削除と全削除だけ)にし、主計画の「古い鍵を残す」をこの行の合意で置き換えると書いた |
| 5 移し替えが窓口の外(3 つのストア)にある | Q37・R10 | 無し | ― | ― | 1 | 採る | 表 1 の 4・9、表 3 に `BookListMigration.migrateIfNeeded`(Services/Persistence/、きっかけ 1 つ)。`ItemRecords.migrateIfNeeded` の呼び出しをその直前へ移し、履歴のブックマークの順を今と同じにした |
| 6 表 6 に無い既存テストを当てている | make-plan.py の表 6 の書き方 | 無し | ― | LibraryFeatureToggleTests.swift に 500 冊のテスト・途中で移すテストが無い | 1 | 採る | 新しいテスト coverRedoOverTheLimitRedoesEveryBook・coverRedoFinishesABookMovedDuringTheRedo にし、スマートライブラリの既存テストは関数名 aPrivateWindowAloneLeavesNoRecord で書いた |
| 7 起動の片付けが最初の `keepSmartLibraryRoots` より先に走り、外した対象フォルダの行の片付けが 1 起動遅れる | Q08 | 作り直せるデータ | 対象フォルダを外した次の起動 | AppStores.swift:331(片付け)→ :387(母体を保つ) | 1 | 採る | 行を消すのを `keepSmartLibraryRoots` から外し、片付け `pruneParsedOnlyMetadata` が今の対象フォルダで呼ぶ `dropSmartLibraryBooks` にした(表 3)。表 2 の 5 の「後」に今と同じ時点と書いた |
| 8 テストのホストでアプリの保存先へ書かない歯止めの行き先 | .claude/rules/tests-and-verification-ports.md | Debug の保存データ | テストの通知が届くたび | CollectionCoverExtractor.swift:349 | 1 | 採る | 表 1 の 10 に、今の判定(`defaults.isApp`。抽出役は印の設定の窓口を持ち続ける)を残すと書いた |
| 9 移動の無い知らせでは `apply` が途中で戻り、母体のゴミ箱へ送った本が残る | Q08 | 作り直せるデータ | ゴミ箱へ送るたび | BookRecordRelocator.swift:54-55 | 1 | 採る | 表 4 の 1 行目を「`apply` の前に同期で `removeBooks(where:)`」にし、表 6 の bookListsFollowInAppMoves にゴミ箱へ送るだけの知らせを足した |

## 2 回目(実装の後)

| 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 理由・処置 |
|---|---|---|---|---|---|---|---|
| 1 履歴の削除の取り消しが、消す前の位置ではなく開いた時刻の位置へ戻る(表 2 に無い差) | 表 1 の 7 | 履歴(一覧の位置) | 削除の後に別の本を開いてから ⌘Z | main の `restore` は消す前の番号へ入れる(80e851be の RecentFilesStore.swift:535-546) | 1 | 採る | 差を残さない形にした: `RemovalRecord` が消す前の位置を持ち、`restore` がその位置の前後の行の間の時刻で戻す。テスト restoringPutsTheRowBackAtItsFormerPosition |
| 2 作り直しの途中でコレクションから外された登録の本の控えの行が残る | 表 4「OFF の間の作り直しの残り」(差 無し) | OFF の間に変わった本の控え | 作り直しの途中で本を外したとき | main は本ごとの数で 0 になれば外す | 1 | 採る | 登録ごとに積んだときの本を持ち、行が引けない登録はその本で数える(`redoItemIDs` を辞書に)。残りの判定は本の登録だけを見る(全登録をなめない) |
| 3 開いたときに見つけた移動で 3 つの表が動かないことを確かめていない | 表 6「本ごとの一覧の付け替え」 | 無し | ― | ― | 1 | 採る | bookListsFollowInAppMoves に `BookRecordRelocator.relocate` で動かないことを足した |
| 4 置き換えの後の履歴の一覧を確かめていない | 表 6 の 4・表 2 の 4 | 無し | ― | ― | 1 | 採る | replacingLeavesOnlyTheIncomingBookInTheHistoryList を足した(取り消しの確かめと同じテストに置くと、ストアの確かめ直しが取り消し用の行も落とすので分けた) |
| 5 移し替えのテストが「フォルダか」を確かめていない | 表 6 の 2 | 無し | ― | ― | 1 | 採る | historyMovesIntoRowsOnce の 2 冊目をフォルダにし、`isDirectory` を確かめる |
| 6 表 1 の 9「3 つの @Model の参照は Services/Persistence/ と Models/ の外に 0」と `QooViewerApp.modelTypes` | 表 1 の 9 | 無し | ― | ほかの表の @Model もスキーマの一覧 `modelTypes`(App/)にだけ出る | 1 | 採らない | スキーマの一覧はモデルを並べる所で、機能の読み書きではない(表 5 に挙げてある)。台帳の確かめでは、この一覧を除いた参照が 0 であることを見る |
| 7 表 1 の 3 の口の一覧に無い `row` を使う | 表 1 の 3 | 無し | ― | `row` は今ある口 | 1 | 採らない | 表 1 の 3 の要は「新しい口を足さない」で、今ある口を使っている |
| 8 docs/06 の「削除はブックマークとパスの両方で照合する」が古い | CLAUDE.md の docs の決まり | 無し | ― | 段 11 より前から古い | 1 | 採る | 今の照合(パスだけ)と取り消しの位置に書き直した |
