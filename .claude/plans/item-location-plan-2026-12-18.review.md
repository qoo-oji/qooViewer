# item-location-plan-2026-12-18 の照合の振り分け

## 1 回目(2026-12-19、spec-conformance-reviewer)

| 指摘 | 確かめた事実 | 判断 | 直したこと |
|---|---|---|---|
| ゴミ箱の本で `locate` が見つからなくなると、ブックマーク・レイアウトが保存データの書き出しから落ち、読み込みでも取り込まれない(表 2 に無い) | `loadBook`(LibraryImportExportService.swift 323〜)が nil なら `exportBookmarks` は skipped へ入れて書かない(355〜365) | 採る。書き出しの JSON はバックアップなので、落とすのは Q43 の「内部で残す」に反する | 書き出し・読み込みを「見分ける所」(表 1 の 2、`trackedURL`)へ移し、ゴミ箱の中も追う。表 2 の旧 2 を消した |
| `LayoutStore.resolvedURL` の呼び出し元(ブックマークの追加・一括リネーム・`exportLayouts`)と `exportCollections` は識別子を書く側で、使う側ではない | BookmarkListView.swift 2264・BulkRenameBookmarksSheet.swift 464 は識別子を求めて `addBookmark` へ渡すだけ。LibraryImportExportService.swift 485・575 は `backfill` | 採る | 組 D を足し、`trackedURL` を表 3 に足した。`exportCollections` だけ追わなかった差を表 2 の 2 にした |
| 場所を確定できない本が `.found` になると、同期しているコレクションで「フォルダの外」と尋ねうる | CollectionStore.swift 1879〜1880 | 採る | 表 2 の 4 の「後」と「出る場所」に書いた |
| 組 B の「数える」の並べ方と数が違う(ゴミ箱を除くのは `StoredBookLocator` だけ) | BookURLResolver.swift 38・HomeInspectorBookView.swift 361 はゴミ箱を見ない | 採る | 組 B の今の扱いを 3 通りに分け、候補を 3 つにして出る場所で数え直した。`locateAtRecordedPath` は保存データを消すかの判断なので組から外し、表 1 の 3(変えない)へ |
| `locate`・`makePendingItems` の記録したパスへの落ち先がゴミ箱を見ない | 270〜273・1062〜1064 | 採る(見分ける所なので、ゴミ箱の中も追うのが決まりどおり) | 表 1 の 2 に入れた。`trackedURL` は `undetermined` の url をゴミ箱かを問わず返す |
| `movedFolders` は残す・追う側なのに組 A に入れている | FolderSettingBookmarks.swift 83。記録したパスを渡さないので `usableURL` と `presentURL` の答えは同じ | 採る | 組 A から外し、表 1 の 3(移動の追従。ゴミ箱へは付いていかない今の写し方のまま)へ |
| 保存データの側の組が表 4 に無い | ― | 採る | 組 D(見分ける所)を足した。動かす・消す所は今の写し方のまま(表 1 の 3)で、組にはしない |
| `.claude/rules/` の 2 つのファイルが引き継ぎに無い | home-collections-file-browser.md・relocation-and-feature-switches.md | 採る | 引き継ぎに足した |
| `outsideTrash` の呼び出し元が無くなる | ItemStatus.swift 335、呼び出しは StoredBookLocator.swift 68 だけ | 採る(Q44) | 表 1 の 4・表 5 に足した |
| `withUsable`(前の版)について | ― | 照合役は食い違いなしとしたが、取り下げた | 割り出しを使う所が「使う」と「見分ける」に分かれ、口が 2 つ要る。スコープを開くのは既存の `FileSystem.beginAccess` の 2 行で足りる(Q09: 口を足さない) |

## 2 回目(2026-12-19、spec-conformance-reviewer)

| 指摘 | 確かめた事実 | 判断 | 直したこと |
|---|---|---|---|
| 表 2 の 7 の「main」が違う(`judgePath` はゴミ箱の中を `.present` と答えるので、スマートライブラリは普通に開く)。「後」には 3 か所の写し替えが要り、テストが `ItemStatus` だけ | ItemStatus.swift 196、SmartBookOpenProbe.swift 34、HomeInspectorBookView.swift 341、LastBookPresence.swift 42 | 採る | 表 2 の 7 の「main」を直し、表 1 の 8(3 か所の写し替え)と表 6 のテスト 2 つを足した |
| `syncFolderStatus` が `presentURL` を読むのに、どの組にも無い。`usableURL` にすると答えが変わる | CollectionStore.swift 1817、judgeFolder の 4 で `undetermined(そのパス)` が出うる | 採る | 表 1 の 7(フォルダの判定は `.present` だけを読む。答えは今と同じ)と表 5 に足した |
| 消す口(`evaluate`・`outsideTrash`・`presentURL`・`BookURLResolver`)を既存のテストが使っているのに表 5 に無い。`evaluate()` の期待値が表 2 に属さない | BookExistenceProbeRecordedPathTests.swift 37・93・104、AppStateOpenTests.swift 395・396、ItemStatusTests.swift 36・279・295、FileAccessOnTestThread.swift 51 | 採る | 表 5 に足し、表 2 の 8(呼び出し元の無い関数と期待値を消す。見える変化なし)と表 6 を足した |

## 3 回目(2026-12-20、実装の差分。spec-conformance-reviewer)

| 指摘 | 確かめた事実 | 判断 | 直したこと |
|---|---|---|---|
| `firstLocated` の記録したパスへの落ち先が `judge`・`trackedURL` を通らず `access.exists` で見る(main のまま。見える変化は無い) | LibraryImportExportService.swift 277〜280 | 直さない。手がかりのブックマークが何件もあり、記録したパスは全部が外れた後に 1 度だけ見る形なので、`judge` の 1 件ぶんの材料に合わない。`judge` へ替えると繋がっていないボリューム・許可の無い所の答えが変わり、表 2 に無い変化になる | 無し |
| 古い記述 6 件(`LastBookPresence` の「無い」の条件 2 か所、消した `evaluate` の説明 2 か所、`.unreachable`・`.missing` の説明) | 各行を読んだ | 採る(Q30) | .claude/rules/home-collections-file-browser.md・docs/02・07・09・10、LibraryCleanupViewModel・CollectionStore・BookLocationResolver のコメントを直した |
