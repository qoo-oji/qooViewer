# 段 3 の作業表: ブックマークの書き込みを `BookmarkStore` へ(2026-12-08)

計画 `db-access-plan-2026-12-07.md` §4 の段 3。仕様 `db-access-spec-2026-12-07.md` の M1b・§5.3 の S2(O1〜O13)・R4・V1・V3(残り)、表 D の D-1・D-3(ブックマークの
部分)・D-5〜D-7、点検表 F7 のブックマークの部分(D10 の K4 の `applyBookmarks`)。値の型にするのは段 5(5b)。この段は「書くのはストアだけ」にする。

## 1. 移す所(今 → 後)

| 表 D | 今(`ViewerViewModel`) | 後 |
|---|---|---|
| D-1 | init: Bookmark を全件読み、この本の行の鍵を解いて変われば保存(知らせなし) | `BookmarkStore.resolveKeys(forBookID:legacyOrderedKeys:currentOrderedKeys:persists:)`(写しから読み、鍵の解決と保存をストアの中で。知らせは今どおり出さない ―― O13「出す契機は今のまま」) |
| D-3(ブックマーク) | 差し替わった本: 今の中身に鍵の無いブックマークを消し(保存は後のまとめ)、次のコマで `.bookmarksDidChange`(object なし) | `BookmarkStore.deleteBookmarks(forBookID:missingFrom:)`(消してその場で保存し、`.bookmarksDidChange` は以前と同じく次のコマで出す ―― O13。最初の版は同期に出していた ―― レビュー R3-6) |
| D-5 | reloadBookmarks: 全件を読み、鍵を解いて変われば保存。シークレットでは表示用の写しへ番号を当てる | 行はストアの写しから(`rows(forBookID:)`)、鍵の解決と保存は D-1 と同じ関数。表示用の写し・`ephemeralBookmarks` はビューアに残す(M1b) |
| D-6 | importAutoTOCEntries: 目次・アウトラインのブックマークを insert して保存、`.bookmarksDidChange`(object = ビューア) | `BookmarkStore.addTableOfContentsBookmarks(bookID:entries:)`(範囲内の項目をすべて足す ―― 同じページを指す項目もそれぞれ。以前のビューアと同じ。最初の版は `addBookmarks` で同じページの重複を除いていた ―― レビュー R3-1) |
| D-7 | addBookmark(atIndex:): insert して保存、`.bookmarksDidChange`(object = ビューア) | `BookmarkStore.addBookmark(bookID:pageIndex:pageKey:name:)`(今もある関数。同じページに行があれば false) |

**V1 の結果**: 知らせの名前・userInfo は同じで、出すのはストアになる。ビューアは自分の書き込みの知らせも受けて読み直す(自己エコーの判定 `object === self` が効かなくなる ――
読み直しが 1 回増えるだけで、表示は同じ)。ストアの写しはビューアが直に書いた分で古くならなくなる(表 B の C4)。ストアの購読(ほかが出した知らせで全件を取り直す)は残すが、
ほかが出す所は無くなる(表 E)。

**写しと窓口の外の行**: アプリの中で窓口の外からブックマークの行を足す・消す所は段 3 の後に無い(`StoreHintMigration` は起動前で別)。段 7 まではテストが行を直に置くので、
読書位置の窓口と同じく、窓口の外の保存で Bookmark の行が増減したら(`ModelContext.didSave`)写しを捨てる。

## 2. 点検表 F7 のブックマークの部分(D10 の K4)

`LibraryImportExportService.applyBookmarks` は本を読み込む待ち(W1 ―― `loadBook`)の後に、待つ前に見つけた本の ID で書く。待つ間に本が動くと古いパスへ書く。
直し(P0 ―― 待った後に判定をやり直す、点検表 F7 のとおり): 待つ間に届いた付け替えを `BookRelocationLog`(段 2)で見て、**動いていたら移った先で本を読み込み直してから、
移った先の本の ID へ書く**(利用者の決定 2026-12-08 ―― レビュー R3-2 の問い。読書位置と同じ扱い)。読み込み直すので、ページの鍵(フォルダの本は絶対パス)・並び・除外が
移った先の本と保存データで揃い、付け替えの分岐は要らない。読み込み直す間にまた動いたらもう一度(3 回で諦めて読み込めなかった本に数える ―― 終わらない繰り返しを避けるため)。
最初の版は「動いていたら書かずに読み込めなかった本に数える」で、理由に点検表 P3 が禁じる「まれ」を挙げていた(レビュー R3-2)。

## 3. 変える関数・型(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|
| `BookmarkStore.rows(forBookID:)`(新) | R10(写しから) | メイン | なし | 写しを引くだけ(以前のビューアは開くたび・知らせのたびに全件を読んだ) |
| `BookmarkStore.resolveKeys(forBookID:…)`(新、静的な `resolveKeys` を中で使う) | 計算を 2 か所に書かない(静的な関数のコメント)。`persists: false` は書かない | メイン | なし | その本の行だけ。変わったときだけ保存 1 回 |
| `BookmarkStore.deleteBookmarks(forBookID:missingFrom:)`(新) | 知らせ(R4) | メイン | なし | その本の行だけ。保存 1 回 |
| `BookmarkStore.addBookmarks(…, isEpubDerived:)`(引数を足す) | ― | メイン | なし | 今と同じ |
| `ViewerViewModel` の 5 か所 | シークレットウインドウは今と同じ所で止める(R5 ―― `skipsPersistence` の guard と `ephemeralBookmarks`)。後始末の後はストアに触れない | メイン | なし | 全件の読み出しが写しの参照になる |
| `LibraryImportExportService.applyBookmarks` | P0・K4 | メイン(読み込みは今どおり FileIO) | 今と同じ | 今と同じ |

## 4. テスト(台帳)

§5.3 の S2 の O1〜O13、表 B の S2 の E1b・C4、表 E の `ViewerViewModel`・`BookmarkStore` の S2、表 D の D-1・D-3・D-5〜D-7、V1・V3、点検表 W:D10:K4(ブックマークの部分)。
**どれもマスの言う入口から**(ビューアを開く・ページの並べ替えの後の読み直し・目次の取り込み・ブックマークの追加・保存データの読み込み)。

## 5. 結果

- **ブックマークを書くのは `BookmarkStore` だけになった**。`ViewerViewModel` は `ModelContext` を持たなくなり(引数ごと外した)、`ViewerView`・`ContentView` の
  `@Environment(\.modelContext)` も要らなくなったので外した(ビューアへ渡すためだけに読んでいた)。ビューアはストアを引数で受け取る。
- **アプリの中で `ModelContext` を直に保存するのは、保存先の部品(`SwiftDataStorage`)と起動前の移行(`StoreHintMigration` ―― 表 D の D-29、そのまま)だけ**(直のアクセスの
  検査の `…context.save(` で固定)。これで V3(保存の失敗の記録)が閉じた。
- ストアの購読(ほかが出した `.bookmarksDidChange` で全件を取り直す)は外した: 知らせを出すのがストアだけになり、ほかが出す所が無くなった(表 E の `BookmarkStore` の行)。
  アプリではストアが 1 つなので振る舞いは変わらない(テストでは、並んで走るほかのライブラリのストアの知らせで関係の無い取り直しが起きていた)。
- 写しを捨てるのは**窓口の外の**保存で行が増減したときだけにした(保存先の部品が「今保存中か」を持つ ―― `isSaving`)。読書位置の窓口も同じにした(段 2 では自分の保存でも
  捨て、次に読むときに全件を読み直していた)。
- 点検表 D10 の K4(ブックマークの部分): 読み込みが本を読む待ちの間に本が動いたら、移った先で読み込み直して移った先の本へ書く(§2。利用者の決定)。
- テストの口: `BookmarkStore.cacheBuildCount`・`saveCount`。
- 直のアクセスの検査: 許可の残り(見出しを除く行)305 → 297 行。ストアは窓口なので増えてよい(`Bookmark`・`ModelContext`・`modelContext`)。ビューアの `Bookmark` 8 は
  表示用の写し・`ephemeralBookmarks` の型(値の型にするのは段 5 の 5b)。
- 台帳: §5.3 の S2 の O1〜O7・O9〜O13、D-1・D-3・D-5〜D-7、V1・V3、表 B の E1b・C4、表 E の `ViewerViewModel` の S2 を済。O8(補完 ―― 段 4 の M2)と W:D10:K4
  (applyCollections・applyLayouts・loadBook ―― 段 5)は未のまま「一部」。済 277・該当しない 240・未 1,334。
- 入口のテスト `BookmarkEntryTests`(8 本): ビューアの追加・開いたときと読み直しの番号の振り直し・差し替えでの削除・アウトラインの取り込み・ほかの窓の読み直し・付け替え役・
  すべての削除・読み込みの待ち。読み込みの待ちのテストは、最初に止めた待ちが本を読み込む前で直す前の形でも通ってしまったので、止めずに 1 回流して待ちの数を数え、
  本を読み終えた最後の待ちで止める形に直した。直す前の形で落ち、直した形で通ることを確かめた。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く ―― シート・アラートが一瞬出うるので、利用者へ伝えずに走らせない
  ため。段 3 の変更はシートに触れない)通過 2,652・失敗 0・既知の問題 1(点検表 D11 の K4)。`check-all.sh` が通る。
- 段のレビュー(2026-12-08): 振り分けは `db-access-review-triage-2026-12-07.md` の「段 3 のレビュー」(R3-1〜R3-8)。直したもの: 目次の取り込みの同じページの項目(R3-1 ――
  `addTableOfContentsBookmarks`)、付け替えの数え始め(R3-3)、古いコメント(R3-4)、台帳の `E:BookmarkStore:S2`(R3-5)、差し替えの知らせの契機(R3-6)、テスト(R3-8)。
  止まって報告: R3-2(読み込みの待ちの直し方が点検表 F7 と違った ―― 利用者の決定 A で F7 どおりに直した)、R3-7(台帳の済の根拠不足の 3 回目 ―― 8 マスを「未(一部)」へ戻した)。
  済 268・該当しない 241・未 1,342。
- **入口のテスト(R3-7 の後、利用者の判断「段 3 の中で足してからコミット」)**: `BookmarkEntryTests` に 6 本足した(計 15 本): 足した窓が自分の知らせでも読み直すこと
  (テストの口 `ViewerViewModel.bookmarkReloadCount`)、シークレットの窓の表示用の写し、名前の変更(1 件・一括)、1 件・1 冊ぶんの削除、編集ウインドウの番号の振り直し、付け替えの
  知らせ。戻した 8 マスを埋め直した(O1 はビューアが `ModelContext` を持たないことを直のアクセスの検査で固定したことを根拠に足した)。済 276・該当しない 241・未 1,334。
  全体のテスト 2,659 本が通る(既知の問題 1)。
