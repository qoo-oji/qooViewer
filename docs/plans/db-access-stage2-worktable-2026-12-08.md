# 段 2 の作業表: 読書位置の窓口(2026-12-08)

計画 `db-access-plan-2026-12-07.md` §4 の段 2。仕様 `db-access-spec-2026-12-07.md` の M1a・§5.3 の S1(O1〜O13)・R9・R10・R11・V2・V3(残り)・V6、
表 D の D-2〜D-4・D-8〜D-17・D-23(読書位置の部分)・D-26、点検表 F7 の読書位置の部分。計画 5a のとおり、窓口は初めから値の型で作る。

## 1. 作るもの: `ReadingStateStore`(`qooViewer/ViewModels/ReadingStateStore.swift`)

| 部品 | 中身 | 仕様 |
|---|---|---|
| 値の型 `ReadingStateStore.Value` | 本の ID・最後のページ(番号・鍵)・表示モード・読み方向・拡大縮小・更新日時・指紋 3 つ・最後のページが写っていたか。`Sendable` な struct。窓口の外へ `BookReadingState` を出さない | M1d・V10 |
| 写し | 本の ID → 行の辞書。同じ本の行が 2 つなら**先に見つかった行**(V6 ―― 起こせない ―― R0 (i))。全件の読み出しは写しを作るときの 1 回(R9)。窓口の外の保存で行が増えた・消えた(`ModelContext.didSave` の挿入・削除の識別子に読書位置がある)ときは写しを捨て、次に読むときに作り直す(段 7 までテストが行を直に置くため。アプリの中で窓口の外から行を足す・消す所は段 2 の後に無い) | M1a・R9・R10・表 B の C4 |
| 開いている本の書き口 `Handle` | ビューアが本を開いている間持つ。中で行を 1 つ握り(今の `ViewerViewModel.readingState` と同じ行の同一性 ―― 同じ本を 2 つの窓で開くと同じ行、上書きの読み込みは同じ行をその場で書き換える)、外へは値と書く関数だけを見せる | 表 B の C1・C2・E8 上書き(今 = 後) |
| 開くときの取り出し `openingValue(forBookID:)` | 今の「絞り込み → 見つからなければ全件」のまま(写しがあれば写しから) | O1・R10 |
| 書く: `beginWriting`(既存の行 / 差し替えで作り直す / 新しく作る)・`recordFingerprint`・`recordPosition`(位置と変わった表示設定・更新日時)・`recordAtLastPage` | 1 冊ぶん。差し替えで作り直すときは古い行を消して**`.bookReadingStatesDidDelete` を出す**(V2)。表示設定を書いたら `lastShownDisplaySettingsDidChange`(名前・userInfo は今のまま。出すのはビューアから窓口へ) | O3・O4・O13・V2 |
| 保存のまとめ `scheduleSave`・`flushPendingSave` | 0.4 秒のまとめと閉じるときの確定(今のビューアの形のまま、持ち主を窓口へ)。保存は段 1 の部品(失敗を残す ―― V3) | D-10・V3 |
| 消す: `discard(_ handle:)`(書き出し後)・`delete(forBookIDs:)`(本ごとの保存データの削除) | まとめて消して保存 1 回。どちらも `.bookReadingStatesDidDelete`(書き出し後の片付けは新しく出す ―― V2) | O4・V2 |
| 上限 `pruneIfNeeded(maxTrackedBooks:excludingBookIDs:)` | 今の `LibraryDataPruner` のまま(新しい行を作ったときだけ、古い順、開いている本を除く。**知らせなし** ―― 表 B の E7 は今 = 後) | O12・D-12 |
| 付け替え `relocate(_:)` | 今の `BookRecordRelocator.relocateReadingStates` のまま(移った先に行があれば付け替えない、フォルダの本は鍵も) | O6・O7・D-17 |
| 横断の読み出し `bookIDs`・`values()`・`lastShownDisplaySettings(forBookID:)`・`fingerprint(forBookID:)` | 写しから | O2・D-13〜D-16 |
| JSON `exportValues()`・`importStates(_:policy:…)` | 今の `LibraryImportExportService` の書き出し・読み込みのまま(途中で譲るたびに保存して取り直す)。上書きで表示設定が変わったら `lastShownDisplaySettingsDidChange`(V2) | O9・O10・D-23・V2 |
| 失敗の記録 `lastSaveErrorMessage` | 段 1 の部品 | V3 |

**作らないもの**: 「最後に表示していた向き」以外の読書位置の意味の変更、ページの鍵の古い鍵の直し(O7: 今のまま**しない**)、取り消し(O11: 今のまま取り消せない)。

## 2. 移す所(今 → 後)

| 表 D | 今 | 後 |
|---|---|---|
| D-2・D-3(読書位置の部分)・D-4・D-8・D-9・D-10・D-11・D-12 | `ViewerViewModel` が行を握って直に読み書き・保存のまとめ・書き出し後の削除・上限の整理(`LibraryDataPruner`) | `ReadingStateStore` の書き口と関数。シークレットウインドウ・記録を残さない本の「どこにも入れない写し」はビューアが値で持つ。D-3 のブックマークの部分は段 3 |
| D-13 | `ContentView.resolveLastActiveBookURLIfUnchanged` が全件から指紋を読む | `fingerprint(forBookID:)` |
| D-14 | `SmartLibraryCatalog.gatherOnMain` が全件から進み具合を作る(同じ本の行が 2 つなら新しいほう) | `values()`(先に見つかった行 ―― V6) |
| D-15 | `KnownBooks.collect`・`collectWithoutFeatures` が全件を読む | `bookIDs`(M2 にまとめるのは段 4) |
| D-16 | `LayoutStore.lastShownDisplaySettings` がほかのモデルを読む | `ReadingStateStore.lastShownDisplaySettings`(呼ぶ側: 書き出し・ブックマークとレイアウトの編集) |
| D-17 | `BookRecordRelocator` の `allReadingStates`・`relocateReadingStates`(と `AppState` の開くときの付け替え) | `bookIDs`・`relocate`(1 本にまとめるのは段 4 ―― V4) |
| D-23 | `LibraryImportExportService` の書き出し・読み込み・`BackupStores.modelContext` | `exportValues`・`importStates`、`BackupStores.readingStates` |
| D-26 | `BookMetadataStore.modelContext` を公開(`AppState` が借りる) | 非公開 |
| (BookSavedDataEraser) | 全件から選んで消し、知らせる | `delete(forBookIDs:)` |

配線: `AppStores.readingStateStore`(段 1 の部品と同じ 1 つの `ModelContext`)。本のウインドウは `UnobservedStores.readingStates`、ほかのシーンは `layoutStore` を入れている所すべてに
`.environmentObject(readingStateStore)` を並べる(入れ忘れは実行時に落ちるので、規則を「`layoutStore` の隣」に固定する)。`@Environment(\.modelContext)` を読書位置のためだけに
読んでいた画面(保存データの書き出し・読み込み・掃除・シークレットフォルダの設定・表紙の読み込み・メタデータの編集)は窓口を受け取る。画面の `.modelContext` の注入そのものを
外すのは段 6(D-24・D-25)。

## 3. 変える関数・型(触れる決まり・メインの負担)

| 関数・型 | 触れる決まり | スレッド | ファイル I/O | 1 万件(読書位置は最大 2,000 行)での読み出し・保存 |
|---|---|---|---|---|
| `ReadingStateStore` の写し | R9・R10、V6 | メイン | なし | 全件の読み出しは写しを作るときの 1 回(今は付け替えの知らせのたび・スマートライブラリの組み直しのたび・書き出しの窓の本ごとに全件) |
| 書き口の書く関数 | 表 B の C1(表示設定は変えた窓だけが書く)・削除済みの行へ書かない(docs/06 の規約 9) | メイン | なし | 行の属性を書くだけ。保存は 0.4 秒のまとめ(今のまま) |
| `openingValue` | R10 の例外(開くときだけ絞り込み → 全件) | メイン | なし | 今と同じ(知っている本は 1 件) |
| `pruneIfNeeded` | 開いている本を消さない(R7) | メイン | なし | 今と同じ(上限を超えたときだけ古い順) |
| `relocate`・`delete`・`importStates` | 付け替えの知らせ・削除の知らせ(R4) | メイン(読み込みは今どおり途中で譲る) | なし(読み込みの場所の照合は今どおり FileIO) | 写しから。保存 1 回(読み込みは譲るたび) |
| `ViewerViewModel` の読書位置の所 | await を足さない。`hasReleasedResources` の後は保存を予約しない(今の決まりをビューアで先に見る) | メイン | なし | 今と同じ |
| 呼ぶ側(ContentView・SmartLibraryCatalog・KnownBooks・BookRecordRelocator・BookSavedDataEraser・LibraryImportExportService・AppState・書き出し・編集の窓) | 呼び出しの置き換え | 今と同じ | 今と同じ | 全件の読み出しが写しの参照になる |

**決まりの点検**(段のレビューで埋め直す): メインの負担 → 上の表。FileIO → 触れない。await の後の旗 → 足さない(読み込みの譲りは今のまま)。断ったら知らせる → 触れない。
記録しない文脈 → シークレットウインドウ・記録を残さない本はビューアが値で持ち、窓口に書かない(今と同じ所で止める ―― R5)。付け替えの知らせ → 名前・userInfo は今のまま。
弱い参照 → 窓口は `AppState`・`BookRecordRelocator` から弱く持つ(今のストアと同じ)。CI の Xcode 26.6 → 値の型は `Sendable`、書き口はメインアクターの class。

## 4. テスト(台帳)

§5.3 の S1 の O1〜O13、表 B の S1 の列(特に E1c・C2・C4 ―― V2 と写し)、表 C の U1・U3・U12・U18 の読書位置のマス、V2・V3・V6。今ある
`ReadingStateReplacementTests`・`LibraryDataPrunerTests`・`BookRecordRelocatorTests`・`LibraryBackupTests` の読書位置の部分は、窓口を相手に書き直す。

## 5. 結果

- **アプリのコードで `BookReadingState` を名指しするのは窓口(`ReadingStateStore`)と、モデルの一覧(`QooViewerApp.modelTypes`)・起動前の移行(`StoreHintMigration`)だけになった**
  (直のアクセスの検査で固定。ほかのファイルが読書位置を直に読み書きすると検査が落ちる)。`LibraryDataPruner` は窓口の `pruneIfNeeded` へ移して消した。
  `LayoutStore.lastShownDisplaySettings` と知らせの名前は窓口へ移した(知らせの文字列は同じ)。`BookMetadataStore.modelContext` は非公開(D-26)。
- 配線: `AppStores.readingStateStore`、本のウインドウは `UnobservedStores.readingStates`、ほかのシーンは `layoutStore` を入れている 12 か所すべての隣に
  `.environmentObject(readingStateStore)`。読書位置のためだけに `@Environment(\.modelContext)` を読んでいた 6 つの画面(保存データの書き出し・読み込み・掃除・
  シークレットフォルダの設定・表紙の読み込み・メタデータの編集)は窓口を受け取る(画面の `.modelContext` の注入そのものは段 6)。書き出しの 3 つのビューモデル・
  ブックマークとレイアウトの編集のビューモデル・本を開かずに書き出す入口(ファイルブラウザ・コレクション・スマートライブラリ)は窓口を受け取る。
- **振る舞いの変化(仕様 §9 に並べたものだけ)**: V2(差し替えでの作り直し・書き出し後の片付けで `.bookReadingStatesDidDelete` を出す。上書きの読み込みで表示設定が
  変わった本に「最後に表示していた向き」の知らせを出す)、V3(窓口が保存の失敗を残す)、V6(スマートライブラリの進み具合は先に見つかった行から ―― 起こせない)、
  点検表 D8 の K4(F7 の読書位置の部分: 読み込みの待ちの間の付け替えを当てる。共通の部品 `BookRelocationLog` を `BookIDFollower` の隣に足した ―― 段 3・5 の
  ブックマーク・メタデータの読み込みも同じ部品を使う)。
- 仕様の表 B の E8 上書きの S1 のマスに「→ V2」の印が無かった(V2 の文は読み込みの上書きを挙げている)ので、マスに書き足した(台帳はその値で取り直した)。
- まとめの保存の持ち主は窓口(`scheduleSave`・`flushPendingSave`)。ビューアは「この窓が予約したか」(`hasScheduledSave`)だけを持ち、閉じるときはその窓が予約して
  いたときだけ窓口に確定させる。**保存の時期だけが少し違う**(レビュー R2-1): 以前はビューアのタスクが走った後も残り、閉じるときに必ずもう一度保存した。今は窓口の
  まとめが走った後なら閉じるときは保存しない(書かれる中身は同じ ―― 走ったまとめが同じ行を保存済み)。まとめが窓口で 1 つなので、同じ時に 2 つの窓でページを送ると
  予約がやり直される(最後の送りから 0.4 秒後に両方の分が書かれる。`mainContext` の自動保存もある)。書き出し後の片付け・知らせで止まった窓は以後予約しない。まとめ待ちの保存は取り消さない(共有の `ModelContext`
  全体の保存で、消した行へは書かない)。
- 写し: 本の ID → 行。窓口の中の作る・消す・付け替えは写しを直し、窓口の外の保存で読書位置の行が増減したら(`ModelContext.didSave` の挿入・削除の識別子)捨てる。
  読み出しが失敗したら写しにしない(レビュー R2-2)。付け替え・消す・書き出しも写しから(R9 ―― レビュー R2-3)。
- 直のアクセスの検査: 許可の残り(見出しを除く行)327 → 305 行。足したのは `ReadingStateStore.swift`(窓口 ―― 段 9 で許す所)と `ReadingStateStoreTests.swift`(写しが窓口の外の
  行に気づくかを確かめるために行を直に置く ―― 保存先の形を確かめるテスト)。
- 台帳(レビューの後、入口のテストを足した後): §5.3 の S1 の O1〜O4・O6・O7・O9・O10・O12・O13(済)、O5・O8・O11(該当しない)、D-2・D-4・D-8〜D-14・D-16・D-23・D-26、
  V2、V6(該当しない ―― 起こせない)、表 B の E1c・E8 上書き・C4、表 C の U3 の E1・E4、点検表の W:D8:K4 を済。D-3(ブックマークは段 3)・D-15・D-17(M2 は段 4)・
  V3(窓口の外の直の保存はビューアのブックマークだけ ―― 段 3)・表 B の C2 は未のまま「一部」。済 256・該当しない 240・未 1,355。
- 確かめ: 警告=エラーの `build-for-testing` が通る。全体のテスト(`SheetDisappearanceTests` を除く ―― シート・アラートが一瞬出うるので、利用者へ伝えずに走らせない
  ため。段 2 の変更はシートに触れない)通過 2,644・失敗 0・既知の問題 1(点検表 D11 の K4)。`check-all.sh` が通る。D8 の K4 のテストは、直す前の形に戻すと落ちることを
  確かめた。
- 途中で落ちたテスト 2 本: 上書きの読み込みが知らせを出さないことを固定していたテスト(V2 で変わると決めていたマス ―― 新しい結果に書き直した)と、私が書いたテストの
  集合を並びで比べる誤り(直した)。
- 段のレビュー(2026-12-08): 振り分けは `db-access-review-triage-2026-12-07.md` の「段 2 のレビュー」(R2-1〜R2-7。直す 4・範囲外 2・止まって報告 1)。
  R2-4(台帳の済の多くが、マスの言う入口を通らず窓口を直に呼ぶテストだけ ―― 段 0 の R0-3 と同じ種類の 2 回目)は、決まりどおりコードを直さず、台帳を「未(一部)」へ
  戻して利用者に報告した。
- **入口のテスト(R2-4 の後、利用者の判断「段 2 の中で足してからコミット」)**: `ReadingStateEntryTests`(11 本)。ビューアのページ送り・最後のページの印・閉じるときの確定・
  開いている本を除く上限、KnownBooks・付け替え役・スマートライブラリの組み直し・書き出しと編集のビューモデル・起動時の前回の本の確かめ・削除役・読み込みの途中の待ちを、
  それぞれの入口から確かめる。そのために足した口と取り出し: 起動時の前回の本の確かめを `ContentView` の private 関数から `LastActiveBookStore.resolveIfUnchanged` へ
  取り出した(判定はそのまま ―― 計画 §9.3「画面の中だけにある処理は、触る段でビューモデルへ取り出してから」)。待ちの口に読み込みの途中で譲る待ち(`WaitGate.Kind.importYield`、
  W2)を足した。保存の回数を数える口(`SwiftDataStorage.saveCount` / `ReadingStateStore.saveCount`)を足した。どれもアプリの動きは変えない。
