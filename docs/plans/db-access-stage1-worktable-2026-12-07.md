# 段 1 の作業表: SwiftData の保存先の部品(2026-12-07)

計画 `db-access-plan-2026-12-07.md` §4 の段 1。仕様 `db-access-spec-2026-12-07.md` の M5(a)・R10・R11・V3、表 D の D-28。

## 1. 段 1 の中身

| # | 中身 | 仕様 | 置き場所 |
|---|---|---|---|
| 1 | SwiftData の保存先の部品 `SwiftDataStorage` を作る: 全件の読み出し(`#Predicate` で絞らない ―― R10)と、保存して失敗を `lastSaveErrorMessage` と `NSLog` に残す手順(R11) | M5(a) | `qooViewer/Services/Persistence/SwiftDataStorage.swift`(新) |
| 2 | 5 つの窓口(`BookmarkStore`・`LayoutStore`・`BookMetadataStore`・`CollectionStore`・`FileRecordStore`)の中の全件の読み出しと保存を、すべてこの部品へ通す。読書位置の窓口は段 2 で作るときにこの部品を使う | D-28・V3 | 5 つのストア |
| 3 | 5 つの窓口が `lastSaveErrorMessage` を持ち、保存の失敗を残す(今は `LayoutStore`・`BookMetadataStore` だけ。ほかの 3 つは `try?` で黙って捨てていた) | V3・R11 | 同上 |
| 4 | テスト: 失敗する保存先(`InMemoryLibrary(allowsSave: false)`)で 5 つの窓口がそれぞれ今の操作の名前で失敗を残すこと、成功の後に文が残らないこと(消すのは部品 ―― 部品のテスト)、部品の全件の読み出しが絞らないこと | V3・D-28 | `qooViewerTests/Persistence/SwiftDataStorageTests.swift`(新) |

**範囲に入れないもの**(後の段): ストアの外の全件の読み出し・保存(`ViewerViewModel`・`KnownBooks`・`BookRecordRelocator`・`LibraryImportExportService`・`BookSavedDataEraser`・
`LibraryDataPruner`・`SmartLibraryCatalog`・`ContentView`・`ViewerView`・`RecentFilesStore` ―― 表 D の D-1〜D-23 で、段 2〜4 で窓口へ移す)。`StoreHintMigration`(D-29、そのまま)。
`insert`・`delete` は窓口の中で今までどおり `ModelContext` に頼む(M5(a) の部品は「1 つの `ModelContext`・全件の読み出し・保存と失敗の記録」。行の出し入れの層は
仕様 §4 の「作らないもの」)。`BookMetadataStore.modelContext` の公開(D-26)は段 2。

## 2. 今の箇所と、段 1 の後

全件の読み出し 18 か所・保存 21 か所(`ModelContext.save()` を直に呼ぶ所。`fileRecords.save()` は `FileRecordStore.save()` を呼ぶだけなので数えない)。

| ストア | 全件の読み出し(行) | 保存(行) | 失敗の扱い(今) | 段 1 の後 |
|---|---|---|---|---|
| `BookmarkStore` | 237 | 332・357・449・523・573・606・638・649・666・701・726・741(と 740 の一括削除) | すべて `try?` で捨てる | 部品の `save` / `saveAfter`(一括削除)。失敗を残す |
| `LayoutStore` | 94・107・116・338(読書位置 ―― 段 2 で窓口へ移す)・703(失敗を区別)・863(失敗を区別) | 281(残すが `NSLog` しない)・892(`NSLog` だけで残さない。結果で済み印を決める)・930(`try?`)・1338(一括削除 3 つ + 保存)・1388 | 3 通りが混在 | すべて部品。703・863 は失敗を区別する `fetchAll`(nil)のまま。892 は部品の結果(Bool)で済み印を決める(今と同じ) |
| `BookMetadataStore` | 63 | 221・392・428・471・494(一括削除 + 保存)・537・600 | 残して `NSLog`(`logSaveFailure`) | 部品(文の語順が少し変わる ―― §5) |
| `CollectionStore` | 214・222・231・2198・2199・2202・2237(失敗を区別)・2247(失敗を区別) | 255・901・2727 | すべて `try?` | 部品。2237・2247 は失敗を区別する `fetchAll`(nil)のまま |
| `FileRecordStore` | 155 | 1067 | `try?` | 部品。`saveCount`(テストの口)はそのまま |

**利用者に見える変化**: 無い(R11: 画面には出さない)。変わるのは、3 つのストアの保存の失敗が `NSLog` に出て `lastSaveErrorMessage` に残ること(V3)と、`LayoutStore` の
2 か所(281 は `NSLog` も出す、892 は `lastSaveErrorMessage` にも残す)。

## 3. 変えた関数・型(触れる決まり・メインの負担)

| 関数・型 | 何をしたか | 触れる決まり | スレッド | ファイル I/O | 1 万件での読み出し・保存 |
|---|---|---|---|---|---|
| `SwiftDataStorage`(新)`fetchAll`・`all` | 全件の読み出し(`FetchDescriptor<T>()`、絞らない)。`fetchAll` は失敗で nil、`all` は失敗で空 | R10(全件を読んでから Swift で選ぶ)。失敗を「行が無い」と区別する所(表紙の掃除・表紙の分離の移行・カバーと札の孤児の掃除)は `fetchAll` | メイン(ストアと同じ) | SQLite の読み出し(今と同じ。`ModelContext` はメインの物 ―― CLAUDE.md の SwiftData の約束) | 呼ばれた回数だけ 1 回。回数は今と同じ(呼び出しの置き換えだけ) |
| `SwiftDataStorage.save(_:)`・`saveAfter(_:_:)` | 保存する。投げたら `lastSaveErrorMessage` に「qooViewer: <持ち主>.<何>」の文で残して `NSLog`、成功なら nil。結果を Bool で返す | R11(画面には出さない。行はメモリの上で変わったまま) | メイン | SQLite への書き込み(今と同じ) | 回数は今と同じ。失敗のときだけ文を 1 つ作る |
| 5 つのストアの `lastSaveErrorMessage` | 部品の値を返す(`BookmarkStore`・`CollectionStore`・`FileRecordStore` は新しく持つ) | V3 | メイン | なし | なし |
| 5 つのストアの全件の読み出し・保存の各行 | 部品の呼び出しへ置き換え(上の §2 の行) | 保存の後の知らせ・控えの扱いは変えない(失敗しても今どおり知らせる) | 今と同じ | 今と同じ | 今と同じ |

**触れる決まりの点検**(計画 §5 の「変えた関数 × CLAUDE.md の決まり」):

| 決まり | 段 1 で |
|---|---|
| メインの負担(全件の読み出しは写しを作るときの 1 回 ―― R9) | 呼び出しの置き換えだけで回数は変わらない |
| FileIO(ファイルに触る処理をメインで同期に走らせない) | SwiftData の読み書きは今までどおりメインの `ModelContext`(CLAUDE.md の約束どおり 1 つ)。ファイルには触らない |
| await の後の旗の確かめ直し | await を足さない |
| 断ったら知らせる | 保存の失敗は画面に出さない(R11、docs/06 の規約 7)。「断る」入口ではない |
| 1 つの `ModelContext`(別のコンテキストを作らない) | 部品は渡された `ModelContext` を持つだけで作らない |
| `@Attribute(.unique)` を足さない・`@Model` を変えない(M8) | 変えない。`StoreSchemaGuard` の世代は 10 のまま |
| 記録しない文脈・付け替えの知らせ・弱い参照・淡色の条件 | 触れない |
| CI の Xcode 26.6(Sendable) | 部品はメインアクターの `final class`。値を Sendable な閉包へ渡さない |

## 4. 直のアクセスの検査(許可の残り)

部品のファイルは段 9 で許す所(保存先の部品)。段 1 で許可の残りに足す: `qooViewer/Services/Persistence/SwiftDataStorage.swift` の `ModelContext`・`FetchDescriptor`。
5 つのストアの `FetchDescriptor`・`modelContext` の数は減る(`check-persistence-access.sh --write` で書き直し、差分を §5 に書く)。テストの新しいファイルが失敗する保存先を
組むのに `context` を使う分も数える(保存先の形を確かめるテスト ―― 仕様 M7 が許す種類)。

## 5. 結果

- 5 つのストアの中の `ModelContext.fetch`・`ModelContext.save` は 0 になった(残る `modelContext` は `insert`・`delete`・`delete(model:)` と、部品から借りる
  計算の属性だけ)。`try? modelContext.save()` の残りはコメントの中の 1 つだけ(LayoutStore の `lastSaveErrorMessage` の経緯)。
- 失敗の文は「qooViewer: <窓口>.<操作> failed: <エラー>」に揃えた(以前の `LayoutStore`・`BookMetadataStore` の文と語順が少し違う。画面には出ないので
  利用者に見える変化は無い)。`BookMetadataStore.logSaveFailure` は部品へ移したので消した。
- 振る舞いの違い: 失敗の記録だけ(3 つのストアが新しく残す、`LayoutStore.applyBookRelocation` が `NSLog` も出す、`migrateCoverSeparation` が文も残す)。
  流れ・知らせ・控えは変わらない(`BookmarkStore.deleteAllBookmarks()` は、最初の版で一括削除が投げたら保存しない形にしていたが、レビュー R1-3 で HEAD と同じ
  「投げても保存する」へ戻した)。
- 直のアクセスの検査: 許可の残り 332 → 330 行(5 つのストアの `FetchDescriptor` 17 か所が消え、`modelContext` が 120 → 70)。足したのは
  `SwiftDataStorage.swift` の `FetchDescriptor` 1・`ModelContext` 2(保存先の部品 ―― 段 9 で許す所)と、`SwiftDataStorageTests.swift` の `Bookmark` 5
  (部品の全件の読み出しを確かめるために行を作る ―― 保存先の形を確かめるテスト)。
- レビュー R1-1 で、検査に保存の語「`…context.save(`」を足した(`modelContext` の語の数だけでは、insert・delete が増えて `--write` したときに紛れた保存を見分けられず、
  `storage.context.save()` は素通りした)。許可の残りに今の直の保存を並べた: アプリは部品 1・窓口の外 13(ViewerViewModel 7・LibraryImportExportService 2・BookRecordRelocator・
  BookSavedDataEraser・LibraryDataPruner 各 1 ―― 段 2〜4 で窓口へ移す)・`StoreHintMigration` 1(D-29、そのまま)、テストは保存先を直に作るテストの分。5 つのストアは 0 で、
  ストアに直の全件の読み出し(`FetchDescriptor`)・保存を書き足すと検査が落ちる(D-28 の根拠に検査を挙げた理由)。許可の残りは 363 行(数える行 360)。
- 台帳: D:D-28 を済(根拠: `SwiftDataStorageTests` の 4 本と `check-persistence-access.sh`)。V:V3 は未のまま「一部」(5 つの窓口は済。足りないのは読書位置の窓口 ―― 段 2 と、
  窓口の外の直の保存 ―― 段 2〜4。レビュー R1-2)。
  済 228・該当しない 236・未 1,387。
- 確かめ: 警告=エラーの `build-for-testing` が通る。`SwiftDataStorageTests` 4 本が通る。全体のテスト(`SheetDisappearanceTests` を除く ―― シート・アラートが一瞬出うる
  ので、利用者へ伝えずに走らせないため。段 1 の変更はシートに触れない)通過 2,621・失敗 0・既知の問題 1(点検表 D11 の K4)。`check-all.sh` が通る。
- 段のレビュー(2026-12-08): 振り分けは `db-access-review-triage-2026-12-07.md` の「段 1 のレビュー」(R1-1〜R1-7。直す 6・該当しない 1)。直したもの: 検査の保存の語(R1-1)・
  V3 の注記(R1-2)・`deleteAllBookmarks` の流れ(R1-3)・部品のコメントと作業表の文(R1-4)・成功のテストの名前と言い方(R1-5)・失敗のテストが操作の名前まで見る(R1-6)。
