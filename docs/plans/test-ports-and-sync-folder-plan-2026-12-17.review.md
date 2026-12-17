# 照合役の指摘の振り分け(test-ports-and-sync-folder-plan-2026-12-17)

## 1 回目(計画の案、実装前)

| 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 理由・処置 |
|---|---|---|---|---|---|---|---|
| 1 欄の有無の確かめは許可より先に在るかを見る。judgeFolder の順では「見つからない」が「許可が要る」・繋がっていないに変わる | docs/14 の欄の案内 | 無し | 許可の無いフォルダを指定したとき | CollectionAutoFolderRow.swift:116-122・264-279 | 1 | 採る | 表 1 の 8・表 4 に写し方を書いた(`hasAccess: true`・ブックマーク無し、`.present` だけを在る、ほかは無い)。今の答えと同じ |
| 2 欄の専用の直列のキューと 10 秒の期限を残す | docs/14-library-collections.md:1051-1056 | 無し | 応答しない共有のたび | CollectionAutoFolderRow.swift:264-279 | 1 | 採る | 表 1 の 8 に残すと書いた。替えるのは判定の中身だけ |
| 3 タスクの値は FileIO の実行先へ届かない | ― | 無し | テストが通らない | FileIO.swift の `submit` は呼ぶたびに新しい `DispatchQueue` | 1 | 採る | FileIO の中で判定する 2 か所(`videoFiles`・`finishScan`)は、入る前に読んだ `Matcher` を受ける形にした(表 1 の 4・表 4・表 5) |
| 4 `currentAppWideMatcher` を読む所はタスクの値を見ない | ― | 無し | テストが通らない | SmartLibraryCatalog.swift:388・476、CollectionStore.swift:1158、ShelfCoverImportViewModel.swift:69 | 1 | 採る | 表 3 の口を `currentAppWideMatcher` にし、`isSecretAppWide` はこれを通す形にした |
| 5 知らせを受ける 5 つ目の `MetadataGenerator` が漏れている | ― | 無し | テストのストアの知らせが届かない | MetadataGenerator.swift:119-124 | 1 | 採る | 表 1 の 6・表 3・表 4・表 5 に足した |
| 6 場所を忘れると、確かめ直しが終わるまで同期の印・帯が変わって見える | 表 1 の 12 | 無し | アプリの中で移すたび | CollectionStore.swift:1473-1476 のコメント(2026-12-06 のレビューで足した理由) | 1 | 採る | 外すのは私が考えた変更なので、変更自体をやめた。写しは共通の `FileSystemChange.relocator` を使っていて自分でパスを扱っていない。表 1 の 9・表 4・表 7 を直し、計時は起動の流れに替えた |
| 7 ボリュームの記録を最初に見たときに取る扱いが、同期と自動リネームで重なっている | ― | 無し | ― | CollectionStore.swift:1936-1944、AutoRenameService.swift:404 | 1 | 採らない | どちらも共通の `MountTable.volumeIdentifier` で読み、`ItemRecords.register` で書く。取る時期の違いは機能の仕様(表 7) |
| 8 列を消すのは決まり 5 の例外 | docs/06-persistence.md:161 | 未リリースの列だけ | ― | ― | 1 | 採る | 表 1 の 14 に例外を書くと入れ、表 2 の 2 の仕様の行に足した |
| 9 表 5 に計時のテストと ItemFactsTests が無い | make-plan.py 手順 | 無し | ― | CollectionStageFiveTimingTests.swift:64・112 | 1 | 採る | 表 5 に足した |
| 10 表 6 に欄の写しのテストが無い | ― | 無し | ― | HangCrashAuditTests.swift:181-186 | 1 | 採る | 既存の folderExistenceProbeAnswers を表 6 に足した |

## 2 回目(実装の差分、2026-12-17)

| 番号 | 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 処置 |
|---|---|---|---|---|---|---|---|---|
| 1 | 知らせのテストにスマートライブラリの一覧が無く、淡色の値を見ていない | 表 6 の行どおりでない | 無し | 有る(テストの不足) | 新しいテスト | 1 | 採る | `secretFolderChangeRedrawsWriteItems` に一覧を足し、並ぶ本が 0 になること・`canEdit`・`recording(forBookID:)` を見る |
| 2 | `exportFolder`・`externalCover` の「付け替えない決まり」のテストが無い | 表 1 の 3 | 無し | 有る | 新しいテスト | 1 | 採る | 本の付け替え(`BookRecordRelocator.apply`)の後も覚えたパスが動かないことを `exportFolderAndExternalCoverOwners` に足す |
| 3 | 表 2 の 2 の main の世代が 9 と書いてある(実物は 10) | 表 2 は依頼者が合意する表 | 無し | 有る | 計画の誤記 | 1 | 採る | 10 に直す |
| 4 | コードの量 +52 行に依頼者の合意が無い | CLAUDE.md の --consumed の決まり | 無し | 有る | 手順 | 1 | 採る | 報告で実績を示して伺う(コードは変えない) |
| 5 | ファイルブラウザの絵のテストが提供役を通らない | 表 1 の 4 | 無し | 有る | 新しいテスト | 1 | 採る | `FileBrowserThumbnailProvider.thumbnail` を通して、書かない・書く(対照)を見る形に替えた |
| 付記 | 表 1 の 5 を合意の後に絞った | 表 1 は依頼者が合意する表 | 無し | 有る | 計画 | 1 | 採る | 報告で伺う |

## 3 回目(036dfa56..679b8f27 の総点検、2026-12-17)

| 番号 | 指摘 | 仕様 | ユーザーデータ | 現実性 | 既存 | 回数 | 採否 | 処置 |
|---|---|---|---|---|---|---|---|---|
| 1 | 4 つ目のメインの例外(155e3615)と表 5 に無い 2 ファイルが計画に無い | 表 1 の 2・表 3・表 5 | 無し | 有る | CI の後の直し | 1 | 採る | 表 1 の 2・表 3・表 5・表 2 の 1 を直した(--consumed は 0) |
| 2 | 同期がパスを URL の `==` で比べている | CLAUDE.md「パスの比較は共通の手順」 | 無し | 有る(窓口の URL の形に頼る) | 新しいコード | 1 | 採る | 窓口 A の鍵(`PlaceKey`)で比べる |
| 3 | `onDiskSpelling` の説明が `realPath` の頭につながった | ― | 無し | 有る | 新しいコード | 1 | 採る | 説明を関数の前へ戻した |
| 4 | 外した列を「以前は」と書いたコメント 3 か所 | Q30 | 無し | ― | ― | 1 | 一部採る | 同期のボリュームを書く関数の 1 か所は今の説明に要らないので消した。ItemRecord の統合の経緯と計時の前の値は、理由と計測の記録として残す(CLAUDE.md「コメントの why を残す」) |
| 5 | `checksMainThread` が `isRunningTests` で分かれる | 規則「配線は Dependencies」 | 無し | ― | 計画で合意 | 1 | 採らない | 配線ではなく確かめで、表 3・表 7 で合意済み |
