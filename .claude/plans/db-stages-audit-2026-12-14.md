# DB の共通部品化の段 1〜4 の監査(2026-12-14)

依頼者の決定(会話 2026-12-14): 制限時間を設けず、ここまでの段の実装を、事実に基づく根拠で点検する。

## 目的

main(fc5862f2)から作業ツリーまでのアプリのコードの変更が、次のどちらかに当たるかを、旧と新のコードの引用・実行の結果・公式の文書だけで
確かめる。どちらにも当たらないものと、確かめられなかったものを全部挙げる。

- 利用者に見える振る舞いを変えない(SPC-25)。
- 依頼者が決めた変化(計画書の I9〜I16)のどれかに当たる。

## 対象

- 確定した段: 段 1(756529e2 ほか)・2a(10e8630d)・2b(5612d466)・3前(035b3226)・3a(87556626)・3b(5a0e080a)・4前(f02d9cca)。
  段の外で同じ枝に入った自動リネームの直し(5ea8f47f)も含める。
- 作業ツリーの段 4(未確定)。
- アプリのコード 51 ファイル。宣言の単位で 518 単位が変わった。そのうち、新しい行の型の 1 行の欄・型の頭・typealias を除いた 373 単位が
  点検の行になる(抜き出しは scratchpad の audit/units.py。main と作業ツリーを宣言ごとに切り、本文が違うものを挙げる)。

## 根拠として認めるもの

1. 旧(main)と新(作業ツリー)のコードの引用(ファイル:行)。
2. 実行の結果(テストの名前と、その回の結果。実データの集計)。
3. 公式の文書(Apple の文書など。URL)。

推論で埋めた欄は「未確認」と書き、判定には使わない。

## 判定

| 値 | 意味 |
|---|---|
| 同じ | 旧と新で、利用者に見える振る舞い・保存される値が同じ(引用で示す) |
| 合意 I# | 依頼者が決めた変化のどれか |
| 差 | 合意の無い、見える振る舞い・保存される値の違い |
| 不具合 | 新のコードの誤り(旧の振る舞いとも合意とも違い、利用者に害がある) |
| 未確認 | 根拠がまだ無い |

## 軸(1 軸 1 概念)

- A. 値と動き: 単位ごとに、旧の動き・新の動き・判定・根拠(下の「A の表」)。
- B. 保存の時機: いつ保存されるか(すぐ・0.4 秒の後・保存されない)。落ちたときに失われる範囲が変わるか。
- C. メインの重さ: 書き込み 1 回あたりの全件の走査・保存の回数(1 万行で)。
- D. 写しの一貫性: 窓口(`Records`)の写しと、同じ表へ窓口の外から書く所(一括削除・ストアのファイルの削除・別のコンテキスト)。
- E. 型の写し替え: 各 `@Model` の保存される欄を、行の型が読む・書くか(機械的な照合)。
- F. テストの裏付け: 各単位を確かめるテストの有無と、走らせた結果。

## E. 型の写し替え(機械的な照合 ―― scratchpad の audit/fields.py)

6 つのモデルの保存される欄 79 個のうち、行の型の `init(model:)` で読まないのは次の欄だけ(compositeKey 以外は `write(to:)` でも書かない)。

| モデル | 欄 | 理由(根拠) |
|---|---|---|
| Bookmark・BookLayoutSettings・BookMetadata | bookmarkData・inodeNumber・volumeDeviceNumber・volumeUUID | 本の場所の手がかりは main で既に同定の記録(`ItemRecords`)へ移っていた。main でもアプリの中にこれらの欄へ書く所は無い(`git grep '\.(bookmarkData\|inodeNumber\|volumeDeviceNumber\|volumeUUID) = ' main` の当たりは、どれも JSON の項目と `BookSourceFacts` で、モデルではない) |
| BookLayoutSettings | hasEpubLayoutLock | 読まず書かずの名残(CLAUDE.md「EPUB/PDF layout is a seed」)。main でも読み書きする所は無い |
| PageLayoutOverride | compositeKey | 読まない欄。書くのは、本の鍵かページの鍵が変わったとき(PageLayoutRow.swift:53-61 ―― 旧で書いていた所は main の LayoutStore.swift:228, 306, 351 と init で、どれも鍵が変わったとき)。main で読む所は無い(`git grep -n compositeKey main -- qooViewer` のコメント以外の当たりは、宣言・init・この 3 か所の代入だけ) |

判定: 同じ。

## 根拠に使う公式の文書(2026-12-14 に JSON 版を取得して文言を照合)

| 記号 | 文書 | 引用 |
|---|---|---|
| DOC-1 | ModelContext.autosaveEnabled(https://developer.apple.com/documentation/swiftdata/modelcontext/autosaveenabled) | "When `true`, the context calls `save()` after you make changes to any inserted or registered models. The context also calls `save()` at various times during the lifecycle of windows, scenes, views, and sheets." / "The default value is `false`. SwiftData automatically sets this property to `true` for the model container's mainContext." |
| DOC-2 | FetchDescriptor.includePendingChanges(https://developer.apple.com/documentation/swiftdata/fetchdescriptor/includependingchanges) | "Set this property's value to `false` to ignore any unsaved changes in the model context …" / "The default value is `true`." |
| DOC-3 | Model() マクロ(https://developer.apple.com/documentation/swiftdata/model()) | "At build time, the macro expands to provide conformance to the PersistentModel and Observable protocols." |

アプリの保存データのコンテキストは `QooViewerApp.modelContainer.mainContext`(CLAUDE.md「SwiftData persistence」)で、アプリの中に
`autosaveEnabled` を書く所・`rollback()`・`undoManager` を設定する所は無い(`grep -rn 'rollback()\|undoManager\s*=\|isUndoEnabled\|autosaveEnabled' qooViewer` が 0 件)。
よって、旧のコードで「行を直して保存を呼ばない」書き込みは、DOC-1 により、いつかの自動保存か次の明示の保存で書かれる(時機は文書に無い)。

## 窓口(Records)の性質 ―― 使う側の判定が引く事実

各行の根拠は作業ツリーの `qooViewer/Services/Persistence/Records.swift`(以下 R)と `RecordRow.swift`。

| 記号 | 性質 | 根拠 |
|---|---|---|
| R-1 | 表ごとに、最初の使用で全行を 1 度だけ取得して写しにする。取得に失敗したらその回は空として答え、写しにしない(次の使用で取り直す) | R:172-186。旧の `(try? fetch) ?? []` はその回を空として答えた(例: main の BookRecordRelocator.swift:143) ―― 同じ |
| R-2 | `insert` はモデルを作って全欄を書き、コンテキストへ入れ、写しへ足し、保存する(`deferred` なら 0.4 秒後に 1 回) | R:69-77, 225-240 |
| R-3 | `update` は id の行が無ければ何もしない。変化が無ければ何もしない。変わった欄だけをモデルへ書く | R:80-89。各行の型の `write(to:changedFrom:)`(下の「行の型」) |
| R-4 | `delete` は写しにある id だけをモデルごと消す。1 つでも消したら保存 | R:92-102 |
| R-5 | `rows(bookID:)`: 本ごとに 1 行の表は更新日の新しい 1 行、ページごとに 1 行の表はページごとに新しい 1 行、`.many` は全行。順は読み込み・作った順 | R:38-53, 275-281 ―― 行が重なったときだけ旧と違う(I10)。重なりはどの版でも作られない(db-row-overlap-audit-2026-12-14.md) |
| R-6 | `all` は呼ぶたびに表の全行を順の番号で並べ替える(O(n log n)) | R:56-59 ―― 軸 C |
| R-7 | `rekeyBooks`: 動かす組は付け替えの後の姿で決め(`BookRelocationPlan.moves(present:)`、`present` は渡した表の和)、ページの鍵は `PageKeyRelocation` で書き換え、更新日は書かない。何か変えたらすぐ保存 | R:124-157, 210-223。更新日を書かないのは、`rekey` が `updatedAt` を触らず、`write` が変わった欄だけを書くから(R:216-218) ―― I11 |
| R-8 | `rekeyBooks` の「譲る」: 移った先の行がすべて `yieldsToRelocatedRow` で、元に譲らない行があれば、移った先の行を消してから組を決める | R:130-149。`yieldsToRelocatedRow` が true なのはメタデータの読みだけの行だけ(BookMetadataRow.swift:194。ほかは RecordRow.swift:50 の既定 false)。ほかの表では R:141 の `destinationYields` が偽になり何もしない |
| R-9 | 保存の失敗はログに残し、呼び出し側へは `flush()` の戻り値でだけ返す(`insert`・`update`・`delete`・`rekeyBooks` は返さない) | R:159-168, 242-252 |
| R-10 | 遅らせた保存は窓口に 1 つ。新しい遅らせた書き込みは前の待ちを取り消して 0.4 秒を数え直す。すぐの保存は待ちを取り消して全体を保存する | R:225-240 |
| R-11 | 窓口の外から写しを持つ表へ書く所が無い(写しが古くならない) | 下の軸 D |

## 行の型(写し替え)の点検

| 行の型 | 点検 | 判定 | 根拠 |
|---|---|---|---|
| ReadingStateRow | `init(model:)` が全欄を読む。`write` は old が nil なら全欄(任意の欄は `old == nil ||` で明示)、そうでなければ変わった欄だけ。計算した欄 `displayMode` 等は生の値を読み書きし、書いても更新日を進めない | 同じ | ReadingStateRow.swift:38-51, 64-98。旧のモデルの計算した欄も更新日を進めない(main の BookReadingState.swift の `displayMode` 等、作業ツリーにも残っている同じ欄) |
| BookmarkRow | 全欄の読み・書き。新しい行の既定(id・作成日・更新日)はモデルの init と同じ。`relocated(to:)` は旧の `Bookmark.Snapshot.relocated(to:)` と同じ式 | 同じ | BookmarkRow.swift:23-42, 55-80。旧: main の Bookmark.swift の `Snapshot`(この差分で消えた部分) |
| PageLayoutRow | `state` の setter が更新日を今にする(旧のモデルの `state` と同じ)。`compositeKey` は本・ページの鍵が変わったときに書く(旧: LayoutStore が付け替えのたびに書いていた ―― main の LayoutStore.swift:228, 306, 351)。`compositeKey` を読む所は main にも無い | 同じ | PageLayoutRow.swift:24-30, 53-61。`git grep -n '\.compositeKey' main` の当たりは代入とコメントだけ |
| PageRotationRow | 新しい行は回転を `PageRotation.normalized` で揃える(モデルの init と同じ)。`rotation` を後から書く所は LayoutStore の点検で見る | 同じ(後半は LayoutStore で) | PageRotationRow.swift:16-21 |
| BookLayoutRow | モデルから移した計算した欄 7 つ(`readingDirectionOverride`・`forcedDisplayMode`・`pageOrderOverride`・`isBookLevelSettingEmpty`・`coverCropAnchor`・`hasCoverOverride`・`hasShelfCoverOverride`・`holdsNonExportedData`)は旧と同じ式。`rewritePageOrder` は main の LayoutStore.swift:271-288 と同じ式。`relocatePageKeys` は main の LayoutStore.swift:259-267 と同じ | 同じ | BookLayoutRow.swift:43-143。旧: この差分で消えた BookLayoutSettings.swift の部分 |
| BookMetadataRow | モデルと BookMetadataRecord.swift の拡張から移した欄(`authors`・`values`・`sortableVolume`・`isEmpty`・`numericSeriesIndex`・`numericVolume`・`exportableVolumeSort`・`exportableVolumeText`・`record`・`edits`・`isParsedOnly`・`rowState`・`apply`)は旧と同じ式。新しい行の既定(欄は空・版 0・ロック・日付は今)はモデルの既定と同じ(作業ツリーの BookMetadata.swift:86, 93、main の BookMetadata.swift の init) | 同じ | BookMetadataRow.swift:44-185。旧: この差分で消えた BookMetadata.swift・BookMetadataRecord.swift の部分 |

## A の表

### ViewerViewModel.swift(28 単位)

旧 = main の qooViewer/ViewModels/ViewerViewModel.swift、新 = 作業ツリーの同じファイル。

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `readingState` → `readingStateID`・`records`(旧 220・229 → 新 217・225) | 管理された行(モデル)への参照を持つ。シークレットではどのコンテキストにも入れない写し | 窓口の id を持つ。シークレット・その場限りの本は nil | 同じ(下の各単位で動きを確かめる) | 旧 220, 229, 701, 772。新 217, 225, 692, 763-775 |
| init の読書位置の取得(旧 656-662 → 新 649-650) | 絞り込みの取得、0 件なら全件から探す。重なっていれば取得の順で最初 | 窓口の写しから本ごとに引く。重なっていれば更新日の新しい行 | 同じ(重なりのときだけ I10) | R-1, R-5 |
| init の差し替えた本の片付け(旧 729-745 → 新 719-737) | 鍵が今の中身に無いブックマークと読書位置の行を消し、保存は呼ばない。次のコマで知らせる | 同じ行を `delete(deferred: true)` で消す(0.4 秒後に保存)。知らせは同じ | 同じ(値)。保存の時機は B | 旧 729-735(保存の呼び出しが無い ―― DOC-1 の自動保存か次の保存)。新 719-727 |
| init の新しい読書位置(旧 749-755 → 新 741-772) | 既定で作って挿入、保存は呼ばない | 同じ値の行を作り、`insert(deferred: true)` | 同じ(値)。時機は B | 旧 749-755。新 741-746, 772 |
| init の指紋の記録(旧 769-771 → 新 760-775) | 管理された行の 3 欄を書く(保存は呼ばない) | 既にある行は `update(deferred: true)` で同じ 3 欄、新しい行は挿入の値に含める | 同じ(値)。時機は B | 旧 769-771。新 760-775 |
| init のブックマークの鍵の補い(旧 584-595 → 新 578-599) | 全件を取得して本の行を選び、`resolveKeys` が書いたら保存 | 窓口から本の行を引き、書いたら `flush()` し、次のコマで「振り直しだけ」の印を付けて知らせる | 値は同じ。知らせは新しい(下の「振り直しの知らせ」) | 旧 584-595。新 578-599 |
| `bookLayoutSettings`(旧 279 → 新 279-282) | 初期化と `reloadLayoutData` で行(モデル)の参照を入れる。差し替えの疑いの間は nil | 読むたびに `layoutStore.bookLayoutSettings(forBookID:)` を引く計算した欄。差し替えの疑いの間は nil | 同じ | 旧: 疑いの間は `prepareBook` が nil を返す(main 3610-3612)、解消時は `reloadLayoutData` が読み直す(main 3694-3700, 3773)。旧の参照は管理されたモデルなので読むたびに今の値を返す(DOC-3: Observable のモデルは同じコンテキストの同じ実体)。新は毎回今の値を引く。両者が違いうるのは行が消えてから読み直すまでの間だけで、旧は消えた行を、新は nil を読む ―― 旧のほうが危うい(SwiftData の消した行を読むと落ちうる、旧 736 のコメント) |
| init の `prepared.settings` の読み(旧 781-782, 881 → 新 784-785, 884) | `bookLayoutSettings`(= `prepared.settings`)を読む | `prepared.settings` を直接読む | 同じ | 旧 599 で同じ値を入れてから読んでいた |
| init の購読 `readingStatesDeleteObserver` の削除(旧 1052-1063 → 新 なし) | 保存データの削除が読書位置を消したら、以後その行へ書かない | 購読なし。消えた id への `update` は何もしない | 同じ | R-3(R:82)。消した側は窓口の `eraseBooks`・`delete` を通る(軸 D) |
| 振り直しの知らせ(新 587-599, 2106-2115 と、購読の 1050) | `resolveKeys` が鍵・番号を書いても知らせない。編集ウインドウの一覧は管理されたモデル(Observable)を body で読んでいたので、書いた値で描き直された | 書いたら `.bookmarksDidChange` を「振り直しだけ」の印付きで出す。ブックマークの一覧(BookmarkStore)は読み直して発行し、ほかのビューアは読み飛ばす | 同じ(見える結果)。受け手の仕事は増える(軸 C) | 旧の一覧: main の BookmarkListView.swift:1810-1812 が body で `bookmarksByRowKey` を呼び、main の BookLayoutEditorViewModel.swift:995-1012 がモデルの `pageKey`・`pageIndex` を読む(DOC-3 で観測される)。新の行は値なので観測されず、知らせが代わる。受け手: 新の BookmarkStore.swift:151、ViewerViewModel.swift:1026、BookExportViewModel.swift:336、SecretFolderSettingsView.swift:105 |
| `reloadBookmarks`(旧 2085-2167 → 新 2071-2152) | 全件を取得して本の行を選ぶ。シークレットではずれた番号の行を管理外の写しへ差し替える | 窓口から本の行を引く。値なので写しの番号を直すだけ | 同じ | 旧 2092-2093, 2123, 2138-2146。新 2079, 2106-2136 |
| `importAutoTOCEntries`(旧 2441-2483 → 新 2426-2470) | 項目ごとに挿入し、最後に 1 回保存 | 項目ごとに `insert(deferred: true)`、最後に `flush()`(保存 1 回) | 同じ | 旧 2472-2480。新 2457-2467。R-2, R-10 |
| `addBookmark(atIndex:)`(旧 2519-2549 → 新 2506-2536) | 挿入してすぐ保存 | `insert`(すぐ保存) | 同じ | 旧 2544-2545。新 2532 |
| `jump(to:)`・`storedBookmarksShown`(型だけ) | `Bookmark` | `BookmarkRow` | 同じ | 本文は同じ(差分は型名だけ) |
| `persistState`(旧 2896-2941 → 新 2883-2924) | 管理された行の位置・鍵、このウインドウで変わった表示の欄、更新日を書き、0.4 秒後に保存。手放した後(`hasReleasedResources`)とシークレットでは保存を呼ばない。消した行には書かない | 同じ欄を `update(deferred: true)` で書く。id が無い(シークレット・消した行)なら書かない。手放した後も書き、窓口が 0.4 秒後に保存する | 値は同じ。手放した後の書き込みが保存される時機だけ違う(B) | 旧 2905-2933, 2944-2956。新 2893-2917。旧でも手放した後の書き込みは管理された行に残り、DOC-1 の自動保存か次の保存で書かれた(旧 2944-2946 は保存を断るだけで、行の値は直していた) |
| `loadCurrentSpread` の最後のページの印(旧 3067-3070 → 新 3033-3038) | 管理された行の位置が表示中の起点と同じなら印を書き、0.4 秒後に保存 | 窓口の今の行で同じ判定をし、`update(deferred: true)` | 同じ | 同じ本を 2 つのウインドウで開いたとき、旧は同じ実体(同じコンテキスト)を、新は窓口の同じ行を読む |
| `flushPendingSave`(旧 2961-2970 → 新 2929-2937) | 自分の遅らせた保存があれば今すぐ保存 | id があれば窓口の遅らせた保存を今すぐ行う(ほかのウインドウの分も) | 同じ(書かれる値)。B | R-10 |
| `scheduleSave`・`saveDebounceTask` の削除 | ビューアごとのデバウンス(0.4 秒) | 窓口のデバウンス(0.4 秒、窓口に 1 つ) | B で見る | R-10 |
| `discardReadingState`・`stopWritingReadingState`(旧 4338-4352 → 新 4299-4303) | 行を消して保存し、以後書かない | id を捨て、行を消す(すぐ保存) | 同じ | 旧 4339-4342。新 4300-4302。R-4 |
| `releaseResources`(コメントだけ)・`stopObservingChanges`・`deinit` | 削除の購読も外す | 削除の購読が無い | 同じ | 上の購読の行 |
| `pruneTrackedBooksIfPending`(旧 1303-1312 → 新 1294-1303) | `LibraryDataPruner` へコンテキストを渡す | 窓口を渡す | LibraryDataPruner の行で判定 | |
| `reloadLayoutData`(旧 3760-3959 → 新 3728-3925) | 行の参照を入れ直してから補正の差を取る | 計算した欄が毎回引く | 同じ | 旧 3773 の入れ直しが無くなっただけ。差を取る基準は旧も新も `isContrastCorrectionEnabled`(旧 3772, 新 3740) |
| `prepareBook`(型だけ) | `BookLayoutSettings?` を返す | `BookLayoutRow?` を返す | 同じ | 本文は同じ |
| `bookmarks`・`ephemeralBookmarks`(型だけ) | `[Bookmark]` | `[BookmarkRow]` | 同じ | |

### BookmarkStore.swift(36 単位)

旧 = main の qooViewer/ViewModels/BookmarkStore.swift、新 = 作業ツリー。旧のストアは自分の写し `cachedBookmarksByBookID`(管理されたモデルの配列)を持ち、ほかの書き手(ビューア)の書き込みは通知を受けて全件を取り直して取り込んでいた。新は窓口の写しを読む(R-1)。

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `init`・`records`(旧 146-192, 144 → 新 133-179, 111, 131) | コンテキストを受け取る。`records` は ItemRecords | 窓口とコンテキストを受け取る。ItemRecords は `itemRecords` に改名 | 同じ | 改名の取り違えはコンパイルが拾う(軸 F のビルド) |
| 通知の購読(旧 165-172 → 新 151-161) | 他の書き手の通知で `reload()`(全件の取り直し) | 他の書き手の通知で `reload()`(写しから組み直すだけ) | 同じ | ほかの書き手も窓口を通る(軸 D)ので、取り直さなくても写しに入っている |
| `reload`(旧 224-232 → 新 211-214)・`rebuildGroups`(旧 245-271 → 新 240-266) | 写しを捨てて全件を取得し、本ごとに組んで並べる | 窓口の全件から本ごとに組んで並べる | 同じ(値)。費用は C | 並べ方の本文は変わらない(差分は `entries.map(\.row)` だけ) |
| `bookmarksByBookID`・`allBookmarks`・`cacheInserted…`・`cacheRemoved…` の削除 → `entries`・`entriesByBookID`・`currentEntries`(新 217-237) | 自分の写しの出し入れ | 窓口から引く | 同じ | R-1。`currentEntries` は呼ぶたびに全件をなめる(C) |
| `postChange`(新 273-277)・`renumberedOnlyUserInfoKey`(新 270) | 各所で同じ形の通知を直に出す | 同じ通知を 1 か所で出す。印は ViewerViewModel が付ける | 同じ | 通知の中身は旧の各所と同じ `["bookID": …]`(+ `oldBookID`) |
| `reconcileBookIDIfMoved`(旧 332-364 → 新 314-326) | 今のパスに行が無ければ、候補のパスの行を**すべて**今のパスへ移す。通知の `oldBookID` は名前の順で最初 | 候補のうち名前の順で最初のパスの行だけ移し、残りは元のパスに残す。ページの鍵の書き換えは窓口 | 合意 I15 | 計画の I15。`BookRelocationPlan.moves(present:)`(BookRelocation.swift)が同じ行き先へ向かう組のうち名前の順で最初だけを残す。窓口の `rekeyBooks`(Records.swift:124-161)が同じ `moves` で組を決める |
| `repairStalePageKeys`(旧 367-378 → 新 329-347) | 古い鍵を書き換えて保存。知らせない | 同じ書き換えを `update(deferred:)`+`flush()`、書いたら組み直して知らせる | 値は同じ。知らせは新しい(見える差は無い) | 旧が知らせなかった理由はモデルの観察(DOC-3)。新の行は値なので知らせが代わる(ViewerViewModel の「振り直しの知らせ」と同じ理由) |
| `knownBookIDs`(旧 381 → 新 350) | 写しのキー | 窓口の全件の bookID | 同じ(値)。費用は C | 旧の写しも空の配列のキーを持たない(`Dictionary(grouping:)`) |
| `applyBookRelocation`(旧 386-410 → 新 355-368) | `moves(present: 行のある本)` の組ごとに行の bookID とページの鍵を書き換え、数を返す | 同じ `moves` を求めて窓口の `rekeyBooks` へ渡し、組の数を返す | 同じ | 窓口は渡された `moves` に `moves(present:)` をもう一度かける(Records.swift:154)。ブックマークは譲らない(`yieldsToRelocatedRow` が既定の false ―― R の行)ので present は同じ集合で、1 回目の結果は 2 回目の不動点(行き先が一意、行き先は「動かない行のある本」ではない ―― BookRelocation.swift の `moves` の 2 つのループ)。よって同じ組が動く |
| `resolveKeys`(旧 429-466 → 新 389-438) | `persists` なら渡されたモデルに鍵・番号を書く | 書く値を作り、窓口の行を id で引き直して `update(deferred:)`。窓口に無い行は飛ばす | 同じ | 呼び出し元は 3 つ(新 ViewerViewModel.swift:580, 2102、BookmarkStore.swift:453)。`persists: true` で渡すのはどれも窓口から引いた行(ViewerViewModel の init・`reloadBookmarks` の通常の窓、`renumberBookmarks`)。窓口に無い行(シークレット・その場限りの写し)は `persists: false` のときだけ(旧 ViewerViewModel 2138-2146 の写しの差し替え) |
| `renumberBookmarks`(旧 475-490 → 新 447-462) | 書いたら保存して知らせる | 書いたら `flush()` して知らせる | 同じ | R-10 |
| `bookmarks(forBookID:)`(旧 501-518 → 新 470-487) | 写しから引いて並べる | 窓口から引いて並べる | 同じ | 並べ方の本文は同じ |
| `addBookmark`(旧 543-566 → 新 512-532) | 同じページが無ければ記録を登録、挿入してすぐ保存 | 同じ判定・登録、`insert`(すぐ保存) | 同じ | 新しい行の既定は BookmarkRow の init(BookmarkRow.swift:23-32)= モデルの init |
| `addBookmarks`(旧 594-618 → 新 560-585) | 挿入を重ね、記録を登録して 1 回保存 | 挿入を `deferred`、登録、`flush()` で 1 回保存 | 同じ | R-10 |
| `rename(bookmarkID:to:)`(旧 629-633 → 新 596-608) | 全件から id で引き(消したものは除く)、モデルの `rename(_:to:)` へ | 窓口から id で引き、同じ欄(名前・更新日)を書いてすぐ保存 | 同じ | 旧の `rename(_:to:)`(旧 640-651)と同じ空白の扱い・欄・知らせ |
| `rename(_:to:)`(旧 640-651 → 新 616-618) | 渡されたモデルに直に書く | id で引き直す版へ回す | 同じ(呼び出し元が無い) | 作業ツリーの `grep -rnE '(bookmarkStore\|store)\.rename\('` の当たりは `rename(bookmarkID:)` とコメントだけ(ContentView.swift:2211、BookmarkListView.swift:874、BulkRenameBookmarksSheet.swift:429, 497 はコメント) |
| `renameBookmarks`(旧 666-682 → 新 633-653) | 渡されたモデルに書いて 1 回保存 | id で引き直した行にだけ書き、`flush()` | 渡された行が既に消えていたときだけ違う(旧は消えたモデルに書く、新は飛ばして数えない) | 呼び出し元はシートが開いたときの値を持つ(新 BulkRenameBookmarksSheet)。消えたものに書いても旧は何も残らないので、違うのは戻り値の数だけ |
| `delete(_:)`(旧 686-693 → 新 657-659) | 消して保存して知らせる | `deleteRecording` へ回す | 同じ | 呼び出し元が無い(作業ツリーの grep。ViewerView.swift:4241, 4251 はコメント) |
| `deleteRecording`(旧 700-713 → 新 666-672)・`deleteEntries`(新 681-689) | 渡されたモデルの控えを取って消し、控えを全部返す | id で窓口の行を引き直し、在るものだけ消して返す(同じ id は 1 つ) | 渡された行が既に消えていたときだけ違う(下の注 1) | 呼び出し元: DataUndoSteps.swift:156(ViewerView.swift:4264, 4327 は消す直前に `storedBookmarksShown` で引いた行、ContentView.swift:1772 と BookmarkListView.swift:1857 は表示中の一覧の行) |
| `deleteAllBookmarksRecording`(旧 717-719 → 新 676-678)・`deleteAllBookmarks(forBookID:)`(旧 760-770 → 新 734-736) | 本の行を全部消す | 同じ | 同じ | |
| `restore`(旧 724-748 → 新 695-721) | 書き戻す前の行と比べ、控えから id・日付まで同じモデルを作って挿入、1 回保存 | 同じ比べ方、控えの行をそのまま `insert(deferred:)`、`flush()` | 同じ | 旧の `Snapshot.makeBookmark`(main の Bookmark.swift)は全欄を写す。新は `write(to:changedFrom: nil)` が全欄を書く(BookmarkRow.swift:66-76) |
| `delete(ids:bookIDs:)`(旧 751-755 → 新 724-727) | id で引いて `deleteRecording` | id で引いて `deleteEntries` | 同じ | |
| `deleteAllBookmarks()`(旧 780-788 → 削除) | 全件を消す | 無い | 同じ(呼び出し元が無かった) | `git grep -n 'deleteAllBookmarks()' main` の当たりは定義だけ |

注 1(`deleteRecording`・`renameBookmarks` の「既に消えていた」場合): 旧は消えたモデルの控えも返したので、⌘Z がほかの窓で消された行まで作り直した。新は作り直さない。これが起きるのは、表示中の一覧の行が、ほかの窓での削除の後、一覧が組み直される前に押された場合だけ。組み直しは削除の知らせ(`queue: .main` の購読 ―― BookmarkStore.swift:150-152、ViewerViewModel.swift:1025-1027)で行われるが、知らせが届く前に押せる間があるかは **未確認**(NotificationCenter がメインから出した知らせを `queue: .main` の購読へその場で渡すかを公式の文書で確かめていない)。どちらの動きも保存データを壊さない。

### LayoutStore.swift(64 単位)

旧 = main の qooViewer/ViewModels/LayoutStore.swift、新 = 作業ツリー。旧は 3 つの表の写し(本ごとの辞書)を持ち、本の設定は「取得の順で最初の行」、ページの行は本ごとの配列だった。新は窓口の写しを読み、本の設定は更新日の新しい行、ページの行はページごとに更新日の新しい行(R-1)。以下「重なり」は同じ本(ページ)に行が 2 つ以上ある状態で、選ぶ行の違いはすべて合意 I10。

**前提の事実 L-1(ページの行があれば本の設定の行がある)。** main で、ページ単位の行・向きの行を作る所はすべて、同じ操作の中で `existingOrNewSettings` を呼ぶ: `setPageLayoutState`(main 1059-1060)、`setPageLayoutStates`(1098, 1109)、`importSourceLayoutIfNeeded`(612, 630)、`applyImportedLayout`(1147 → `writeRotations`)、`setPageRotation`(1201-1202)。本の設定の行を消すのは `deleteLayoutRow`(1309-1333、同じ本のページの行も全部消す)と `deleteAllLayoutData`(1396-1421、全部)だけ。ページの行・向きの行の本の鍵を書き換えるのは、本の設定の行と一緒に動かす `reconcileBookIDIfMoved`・`applyBookRelocation` と、窓口の外の書き手(軸 D で 0 件と確かめる)だけ。よって main の到達できる状態では「ページの行がある本には本の設定の行がある」。

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `init`・`rows`・`layoutKinds`(旧 80-84 → 新 57-69) | 初期化で `rebuildLayoutBookIDs` | 同じ。窓口を受け取る | 同じ | |
| 写しの関数の削除(`settingsByBookID` 等 9 つ)→ `settingsEntry`・`allPageEntries`・`pageEntriesByKey`(新 72-80, 918-922) | 自分の写しの出し入れ | 窓口から引く。`allPageEntries` は重なりも含めて全部(表全体をなめる ―― C) | 同じ(重なりは I10) | R-1 |
| `allBookLayoutSettings`(旧 121-123 → 新 84-86) | 本ごとに 1 行 | 本ごとに 1 行(選ぶ行は I10) | 同じ(I10) | |
| `rebuildLayoutBookIDs`・`refreshLayoutBookID`(旧 149-169 → 新 90-110) | 「本の設定が空でない」∪「ページの行がある」∪「向きの行がある」 | 同じ式を窓口で | 同じ | |
| `reconcileBookIDIfMoved`(旧 205-253 → 新 146-169) | 今のパスに本の設定が無ければ、候補のうち更新日の新しい本の設定とその本のページ・向きの行を今のパスへ移し、本の設定の更新日を今にする | 同じ選び方で、窓口の `rekeyBooks` で 3 つの表を移す。移った先にどれかの表の行があれば動かさない(後の確かめで nil)。更新日は進めない | 更新日は合意 I11。「移った先にページの行だけある」場合の違いは到達しない | 入口の `guard bookLayoutSettings(forBookID: book.id) == nil`(旧・新とも)で今のパスに本の設定は無い。L-1 より今のパスにページの行・向きの行も無い。よって窓口の「移った先に行があれば動かさない」(Records.swift:154 の `moves(present:)`)は main の到達できる状態では効かず、旧と同じ組が動く。動かなかったときの確かめ(新 164)も同じ理由で効かない |
| `relocatePageKeys`・`rewritePageOrder` の削除(旧 259-288) | ストアの static | BookLayoutRow へ移った(行の型の点検で同じ式と確認済み) | 同じ | |
| `repairStalePageKeys`(旧 292-320 → 新 173-206) | 本の設定とページ・向きの行の古い鍵を直す。直した先の鍵に行があるページは触らない | 同じ。判定はページごとに 1 行の読みで、書き換えは重なりも含めて全部 | 同じ(重なりは I10 の範囲で、旧も重なった行を全部なめていた ―― 旧の `pageOverrides` は本の全行) | 旧 296-303、新 180-196 |
| `knownBookIDs`(旧 323-325 → 新 211-213) | 3 つの表の行のある本の和 | `layoutBookIDs` ∪ 本の設定の行のある本 | 同じ | `layoutBookIDs` = 「空でない本の設定」∪「ページの行」∪「向きの行」(上の行)。空の本の設定は右の項が補う。`layoutBookIDs` は LayoutStore の書き込みのたびに `saveAndNotify` → `refreshLayoutBookID` で直る(新 1261-1267)。レイアウトの 3 つの表へ窓口で書くのは LayoutStore だけ(作業ツリーで `Records` の `insert`・`update`・`delete`・`eraseBooks`・`rekeyBooks` に `BookLayoutRow`・`PageLayoutRow`・`PageRotationRow` を渡す所 ―― 軸 D の表) |
| `applyBookRelocation`(旧 331-376 → 新 219-235) | 3 つの表の和で `moves(present:)` を決めて各表を書き換え、保存、`rebuildLayoutBookIDs`、組の数を返す | 同じ和で `moves` を決め、`rekeyBooks` に渡し、動いた本だけ `refreshLayoutBookID`、組の数を返す | 同じ | `rekeyBooks` が 2 回目にかける `moves(present:)` は、レイアウトの行は譲らないので 1 回目の不動点(BookmarkStore の行と同じ理由)。`layoutBookIDs` の差は動いた本の新旧だけで、ほかの本は変わらない |
| `bookLayoutSettings(forBookID:)`(旧 395-397 → 新 254-256) | 行(モデル)を返す | 行の値を返す | 同じ(I10) | 呼ぶ側は値を読むだけ(型だけの変更の点検) |
| `lastShownDisplaySettings`(旧 406-412 → 新 265-270) | 読書位置を全件取得して最初の一致 | 窓口の読書位置(重なりは更新日の新しい行) | 同じ(I10) | |
| `existingOrNewSettings(for:)`(旧 434-453 → 新 294-312)・`(forBookID:anchors:)`(旧 469-479 → 新 328-335)・`updateSettings`(新 338-340) | 無ければ指紋を入れて作り、記録を登録して挿入(保存は呼び出し側) | 同じ値で `insert(deferred:)`、id を返す | 同じ | 保存は呼び出し側の `saveAndNotify` → `flush()`(R-10)。記録の登録は同じコンテキストなので同じ保存に乗る |
| `setCoverCropAnchor`・`setReadingDirectionOverride`・`setForcedDisplayMode`・`setContrastCorrectionEnabled`・`setPageOrderOverride`(旧 489-581 → 新 350-448) | 欄と更新日を書いて保存・知らせ | 同じ欄を `update(deferred:)`、`saveAndNotify` | 同じ | |
| `importSourceLayoutIfNeeded`(旧 602-640 → 新 469-506) | 本の設定を用意し、空の欄にだけファイルの向き・見開きを入れ、ページの行を足し、済み印と更新日を書く | 同じ値。本の設定の欄はページの行を足した後に書く(1 回の保存の中の順) | 同じ | 保存は最後の 1 回(旧・新とも `saveAndNotify`)なので、書く順は保存される値を変えない。新の `guard … == false`(新 480)は、作った直後の行が窓口に無い場合(起きない ―― `insert` は必ず写しへ足す、Records.swift:69-77)にだけ旧と違う |
| `applyCoverPageKey`・`applyExternalCover`・`clearCoverOverride`(旧 679-728 → 新 545-600) | 同じ欄を書いて保存 | `update(deferred:)` | 同じ | |
| `sweepOrphanedShelfCoverImages`(旧 762-767 → 新 634-642) | 取得に失敗したら掃除しない。取得できたら参照のある名前を残して掃除(参照が 0 なら全部を隔離) | 窓口の全行の参照を残して掃除。**参照が 0 なら掃除しない** | **差 (a)** | 旧 763-764。新 638-640。窓口は取得の失敗を空として答える(R の行、Records.swift:176-183)ので、新は「取得の失敗」と「参照が 0」を区別できず、両方とも掃除しない側に倒した。違いが出るのは「表紙の画像の指定が 1 冊も無い」状態で、旧は元画像を 30 日の隔離へ回し、新は残す。合意の一覧(計画の I9〜I16)に無い |
| `setShelfCoverPageKey`・`setShelfCoverImage(fileURL:)`・`setShelfCoverImage(data:)`・`clearShelfCover`・`replaceShelfCoverImage`(旧 771-855 → 新 646-735) | 古い複製を消して欄を書き、保存 | 同じ順(複製を消してから `update(deferred:)`)。2 つの画像の口は 1 つの関数にまとめた | 同じ | 旧 796-802 と 834-840 は同じ本文。新 725-735 |
| `migrateCoverSeparation`(旧 920-958 → 新 802-836) | 取得に失敗したら `completed: false`。全行を書き換え、保存に失敗したら `completed: false` | 全行を書き換えて `flush()`。**結果を見ずに `completed: true`** | **差 (b)** | 旧 924-927, 948-954。新 831-835。呼ぶ側(CollectionCoverExtractor.swift:960-963)は `completed` が false なら済み印を立てず次の起動でやり直す。新では取得の失敗(窓口が空で答える)でも保存の失敗でも済み印が立つ。`flush()` は Bool を返す(Records.swift:163-168)のに使っていない。合意の一覧に無い |
| `resolvedExternalCoverURL`(旧 965-991 → 新 843-871) | 古いブックマークを記録へ移し、行を書いてすぐ保存。更新日は進めない | `update`(すぐ保存)。更新日は進めない | 同じ | |
| `externalCoverPaths`(旧 994-996 → 新 874-876) | 本ごとに 1 行の値から | 同じ(I10) | 同じ(I10) | |
| `pageOverrides`・`pageOverride`(旧 1007-1024 → 新 892-910) | 本の全行(重なりも)。1 ページは最初の一致 | ページごとに 1 行 | 同じ(I10) | |
| `setPageLayoutState`(旧 1050-1071 → 新 930-949)・`setPageLayoutStates`・`writePageStates`(旧 1089-1112 → 新 967-992) | 既存の行を書き換えるか、本の設定を用意して足す。nil なら消す | 同じ | 同じ(重なりは I10) | `PageLayoutRow.state` は更新日を進める(行の型の点検)。旧のモデルの `state` と同じ |
| `applyImportedLayout`(旧 1129-1173 → 新 1009-1044) | 本の設定を用意して欄と更新日を書き、ページの行・向きを書き、1 回保存 | 同じ | 同じ | |
| `pageRotations`・`setPageRotation`・`writeRotations`・`removeRotationRows`(旧 1178-1240 → 新 1049-1097) | 重なりは先に現れた行を採り、書くときは残りを消す | 重なりは更新日の新しい行を採り、残りを消す | 同じ(I10) | |
| `clearPageLayoutStates`(旧 1251-1261 → 新 1108-1116) | 指定ページの行を全部消す | 同じ | 同じ | |
| `acceptCurrentContent`(旧 1290-1297 → 新 1145-1154) | 指紋の 3 欄を書いて保存 | 同じ | 同じ | 値が同じなら新は保存を予約しない(`update` の `guard new != old` ―― Records.swift:84)。旧は変更の無い保存で、書かれる値は同じ |
| `deleteLayoutRow`(旧 1309-1333 → 新 1166-1180)・`hasPageRows`(新 1182-1184) | 本の設定 1 行とページ・向きの行を全部消す | 同じ | 同じ(本の設定の重なりは旧・新とも 1 行だけ消す ―― I10 の範囲) | |
| `discardPageLayout`(旧 1360-1385 → 新 1211-1229) | 本の設定の 4 欄を戻し、ページ・向きの行を全部消す | 同じ | 同じ | |
| `deleteAllLayoutData`(旧 1396-1421 → 新 1240-1247) | `delete(model:)` で 3 つの表を空にする | 窓口の全行を消す | 同じ(呼び出し元が無い) | `git grep -n 'deleteAllLayoutData' main` の当たりは定義とコメントだけ(BookLayoutSettings.swift:272、BookMetadataStore.swift:491、BookmarkStore.swift:784) |
| `saveAndNotify`(旧 1445-1464 → 新 1261-1267)・`lastSaveErrorMessage` の削除(旧 1443) | 保存し、失敗を記録・ログに出す。所属を直して知らせる | `flush()`(失敗は窓口がログに出す)。所属を直して知らせる | 同じ | `LayoutStore.lastSaveErrorMessage` を読む所は main に無い(`git grep -n lastSaveErrorMessage main` の当たりは BookMetadataStore と MetadataDraftStore だけで、どちらも BookMetadataStore のもの) |

### BookMetadataStore.swift(36 単位、段 4 ―― 未コミット)

旧 = main の qooViewer/ViewModels/BookMetadataStore.swift、新 = 作業ツリー。旧は本ごとに「取得の順で最初の行」の写しを持った。新は窓口の写し(本ごとに更新日の新しい行 ―― I10)。保存は新の `save(_:)`(新 608-622)= 窓口の `flush()`、失敗なら記録して戻る。成功してもコンテキストに変更が残っていれば(同定の記録だけを書いた回、または前の保存の失敗の残り)直に保存し、失敗を記録する。

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `init`・`rows`(旧 50-53 → 新 21, 45-49) | 写しのキーで `registeredBookIDs` | 窓口の全行の bookID で `registeredBookIDs` | 同じ | |
| `metadataByBookID`・`cachedByBookID` の削除 → `entry`・`allEntries`(新 55-63) | 本ごとに 1 行の写し | 窓口から本ごとに 1 行 | 同じ(I10)。`allEntries` の費用は C | |
| `metadata`・`allMetadata`・`allRecords`(旧 72-97 → 新 65-90) | モデルを返す | 値を返す | 同じ(I10) | 呼ぶ側は値を読むだけ(型だけの変更の点検) |
| `upsert` 2 つ・`BatchEntry`・`UpsertOutcome`(型と既定値の名前だけ) | `BookMetadata.currentFieldsVersion` | `BookMetadataRow.currentFieldsVersion` | 同じ | 同じ値(作業ツリーの BookMetadata.swift / BookMetadataRow.swift の定義) |
| `applyUpsert`(旧 310-348 → 新 296-335) | 値が空なら消す。同じ値なら書かない。違えば欄・版・状態・更新日を書く。無ければ作る。モデルを返す | 同じ判定と欄を窓口へ(`deferred`)。返すのは書いた後の値 | 同じ | 旧が返したモデルは書いた後の値を持つ(同じ実体)。新は書いた後に引き直す(新 323)。作るときの既定は BookMetadataRow の init(行の型の点検) |
| `upsertAll`(旧 188-242 → 新 181-228) | まとめて書いて 1 回保存、失敗なら `lastSaveErrorMessage` | まとめて `deferred` で書き、`save(_:)` で 1 回保存、失敗なら同じく記録 | 同じ | 下書きの移行(MetadataDraftStore.swift:72、作業ツリーでも同じ行)は `lastSaveErrorMessage` を見て、保存が失敗したらファイルを消さない。新の `save(_:)` は `flush()` の Bool と直の保存の失敗の両方を記録する(新 609-618)ので、この約束は保たれる |
| `importSourceMetadata`(旧 357-374 → 新 344-361)・`markSourceMetadataImported`(旧 378-388 → 新 365-372) | 印を立てて保存 | 同じ | 同じ | |
| `pruneParsedOnlyRows`(旧 406-428 → 新 390-405) | 本ごとに 1 行から対象を選んで消し、保存 | 同じ(本ごとに 1 行 ―― I10) | 同じ(I10) | |
| `outdatedFieldBookIDs`・`fillMissingFields`(旧 431-470 → 新 408-445) | 同じ式 | 同じ式 | 同じ | |
| `delete(forBookID:)`(旧 473-479 → 新 448-453) | 1 行消して保存 | 同じ | 同じ | |
| `deleteAllMetadata`(旧 482-496 → 新 456-463) | `delete(model:)` | 窓口の全行を消す | 同じ(呼び出し元が無い) | `git grep -n deleteAllMetadata main` の当たりは定義とコメントだけ(コメントの「環境設定のリセット・JSON の置き換え」は今のコードに無い) |
| `reconcileBookIDIfMoved`(旧 511-540 → 新 478-502) | 今のパスの行が読みだけなら消し、候補のうち更新日の新しい行(今のパスに行があれば読みだけでない行だけ)を移し、更新日を今にする | 同じ選び方。窓口の `rekeyBooks` が、今のパスの行が全部読みだけで元に読みだけでない行があれば今のパスの行を消してから移す。更新日は進めない | 更新日は I11。それ以外は同じ(重なりは I10・I16) | 窓口の置き換えの条件(Records.swift:129-145): 移った先の行がすべて `yieldsToRelocatedRow`(= `isParsedOnly`、BookMetadataRow)、元に譲らない行がある、移った先は動かない。旧の条件: 今のパスの行(本ごとに 1 行)が読みだけ(旧 514)で、選んだ行は読みだけでない(旧 519)。重なりが無ければ同じ条件。`rekeyBooks` の戻り値の確かめ(新 491)は、この条件が成り立つ限り外れない(`moves` は 1 組で、行き先は元と違う ―― 候補から `book.id` を除いている) |
| `knownBookIDs`(旧 543 → 新 505) | 写しのキー | 窓口の全行の bookID | 同じ | |
| `applyBookRelocation`(旧 548-582 → 新 510-522) | 新しいパスの読みだけの行を、古い行が読みだけでなく新しいパスが動かないなら消し、`moves(present:)` で動かす。ロックしていない行が動いたら知らせる | 窓口の `rekeyBooks(plan.bookIDs)` が同じ置き換えと同じ `moves` で動かす。ロックしていない行は動いた先で引いて判定 | 同じ(重なりは I10・I16) | 旧 553-560 の条件と Records.swift:129-145 の条件は、重なりが無ければ同じ(上の行)。窓口の `moves` は `plan.bookIDs` だけで決まる(BookRelocation.swift の `moves(present:)` は `locators`・`directoryBookIDs` を読まない)。動いた数・`registeredBookIDs` も同じ |
| `backfillIdentifiers`(旧 589-600 → 新 529-539)・`fillLocators`(旧 621-632 → 新 560-572) | 記録を書いてコンテキストを保存 | 同じ(コメントだけ変更、`fillLocators` は行のある本を `knownBookIDs` で) | 同じ | |
| `saveAndNotify`(旧 635-651 → 新 575-586)・`save(_:)`(新 608-622) | 保存し、失敗なら記録。所属を直して知らせる | `save(_:)`。所属を直して知らせる | 同じ | 上の `upsertAll` の行 |
| `advanceRevision`(旧 657-669 → 新 592-603) | 写しから控えを差し替える | 窓口から | 同じ | |

### LibraryImportExportService.swift(8 単位)

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `BackupStores.modelContext` → `records`(旧 47 → 新 46)・`buildExportFile`・`apply` の受け渡し(旧 82-141, 704-827 → 新 81-140, 704-827) | コンテキストを渡す | 窓口を渡す | 同じ | 差分は引数の名前だけ |
| `exportReadingStates`(旧 149-192 → 新 148-192) | 全件を取得して書き出す(重なりも全部) | 窓口の全行(重なりも全部) | 同じ | 旧 153、新 153。順は旧が取得の順、新が読み込んだ順(R-1)で、書き出しの後の処理は順に依らない(本ごとの手がかりを添えるだけ) |
| `exportBookmarks`・`applyBookmarks`(旧 336-408, 1302-1373 → 新 336-408, 1289-1360) | `bookmarkStore.records`(ItemRecords) | `bookmarkStore.itemRecords` | 同じ | 改名だけ |
| `applyReadingStates`(旧 866-926 → 新 866-913) | 全件を本ごとの辞書にし、在れば(上書きのときだけ)10 欄を書き、無ければ同じ 10 欄で作る。譲るたびに保存して取り直す。最後に保存 | 窓口から本の行を引き、同じ 10 欄を書く・作る(`deferred`)。譲っても取り直さない。最後に `flush()` | 値は同じ(重なりは I10)。保存の時機は B | 旧の 2 つの枝の欄(旧 898-907, 909-918)と新の `fill`(新 889-900)は同じ 10 欄。同じファイルの中で同じ本へ 2 回入る場合も、旧は辞書へ足し(旧 921)、新は窓口の写しへ足す(`insert` ―― Records.swift:69-77)ので、2 回目は同じく「在る」。譲っている間にほかの窓が書いた・消した行は、旧は取り直しで、新は窓口の写しで見える(軸 D: 書き手は窓口だけ) |

### LibraryDataPruner.swift(2 単位)

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `pruneIfNeeded`(旧 29-56 → 新 27-42) | 件数(重なりも)が上限を超えたら、更新日の古い順(SQLite の並べ替え)に、開いている本を飛ばして超えた数だけ消し、保存 | 窓口の全行の数で同じ判定、Swift の並べ替えで同じ選び方、`delete`(すぐ保存) | 同じ | 更新日が同じ行どうしの順は、旧は `SortDescriptor` の 1 キーで決まらず、新は `sorted(by:)` の比較が決めない(どちらも指定していない)。消す数は同じ。消すものが 0 なら旧は保存せず、新も保存しない(`delete` は消した行が無ければ保存しない ―― Records.swift:92-102) |

### BookSavedDataEraser.swift(4 単位)

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `deleteAllData`・`deleteReadingStates`(旧 253-295 → 新 253-269) | 読書位置を全件取得し、対象の本の行(重なりも)を消して保存し、「読書位置を消した」の知らせを出す。その本を開いているビューアは知らせで以後書かない | 窓口の `eraseBooks`(対象の本の行を重なりも全部消し、すぐ保存)。知らせは無い。ビューアの持つ id は消えたので、以後の `update` は何もしない | 同じ | 旧の知らせの受け手は ViewerViewModel だけ(`git grep -n bookReadingStatesDidDelete main` の当たりは定義・送り手・ViewerViewModel.swift:1053 の購読)。R-3(消えた id への `update` は何もしない ―― Records.swift:80-83) |

### BookRecordRelocator.swift(8 単位)

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `init`・`records`(旧 20-31 → 新 19, 22-34) | | 窓口を受け取る | 同じ | |
| `apply` の読書位置(旧 82 → 新 86)・`relocateReadingStates` 3 つの削除(旧 129-158) | 全件を取得し、`moves(present: 行のある本)` の組で、行(重なりも)の bookID とページの鍵を書き換えて保存。更新日は触らない | 窓口の `rekeyBooks(plan.bookIDs, ReadingStateRow)`: 同じ `moves`、同じ書き換え、更新日は触らない、すぐ保存 | 同じ | 読書位置の行は譲らない(`yieldsToRelocatedRow` の既定 false)ので、窓口の置き換えの枝(Records.swift:129-145)は働かない。`rekey`(Records.swift:210-223)は元の本の行を全部書き換える(旧も全部)。書く欄は bookID とページの鍵だけ(`write(to:changedFrom:)` は変わった欄だけ ―― ReadingStateRow.swift:82-98) |
| `eraseReplaced`(旧 105-115 → 新 109-119) | 消す係にコンテキストを渡す | 窓口を渡す | 同じ | |
| `knownBookIDs`(旧 117-125 → 新 121-129) | 読書位置の全件の bookID | 窓口の全行の bookID | 同じ | |

### AppState.swift(6 単位)

| 単位(旧の行 → 新の行) | 旧の動き | 新の動き | 判定 | 根拠 |
|---|---|---|---|---|
| `currentBookmarks`・`jumpToBookmark`・`liveCurrentBookmarks`・`updateCurrentBookmarks`(旧 349, 359, 550-559, 574 → 新 349, 359, 550-560, 575) | `[Bookmark]` | `[BookmarkRow]`。毎回番号を進めるのは同じ | 同じ | 本文は同じ(コメントだけ) |
| `records`(新 1045) | | 窓口を weak に持つ | 同じ | ContentView の `connectWindowState` で `metadataStore` と並べて入れる(作業ツリーの ContentView.swift:1167-1168。旧の `metadataStore` は main の ContentView.swift:1165) |
| `open` の読書位置の付け替え(旧 1675 → 新 1680) | `metadataStore` があればそのコンテキストで `relocateReadingStates([old: new])` | `records` があれば `rekeyBooks([old: new], ReadingStateRow)` | 同じ | 2 つは同じ関数で並べて入る(上の行)ので、片方だけ nil になる時は無い。付け替えの中身は BookRecordRelocator の行と同じ |

### 型と受け渡しだけの変更(残りのファイル)

下の各ファイルの差分を `git diff main -U0` でコメント以外の行に絞って全部読んだ(2026-12-14)。変わったのは型の名前(`Bookmark` → `BookmarkRow`、`BookLayoutSettings` → `BookLayoutRow`、`BookMetadata` → `BookMetadataRow`、`Bookmark.Snapshot` → `BookmarkRow`)と、`modelContext` を `records` に替えた受け渡しだけで、式の中身は同じ。値の型の欄・計算した欄が旧のモデルと同じことは「行の型の点検」で確かめた。

| ファイル(単位) | 変わったこと | 判定 | 根拠 |
|---|---|---|---|
| AppStores.swift(3) | 窓口を 1 つ作り、ストア・カタログ・付け替え係・掃除へ渡す。`pruneParsedOnlyMetadata` は `KnownBooks` へ窓口を渡す | 同じ | 窓口は 1 つで、中のコンテキストは旧と同じ共有の 1 つ(作業ツリーの AppStores.swift:184-193) |
| QooViewerApp.swift(2) | 7 つのシーンに `.environment(\.records, stores.records)` | 同じ | 窓口を読む画面は 6 つ。どれも注入のあるシーンの中にだけある: ContentView(QooViewerApp.swift:671 → 注入 709)、SecretFolderSettingsView(SettingsPane.swift:269 ← SettingsView、QooViewerApp.swift:1825 → 1848)、LibraryExportWindow(2030 → 2047)、LibraryImportWindow(2054 → 2071)、ShelfCoverImportWindow(2098 → 2107)、LibraryCleanupWindow(2117 → 2124)。`Records.required` は入れ忘れを落とす(Records+Environment.swift:12-15)が、上のとおり入れ忘れは無い。旧の 2 つの窓は `assert` だった(Release では素通りし、既定の空のコンテキストを使った) |
| ContentView.swift(8) | 窓口を受け取り、AppState とビューアへ渡す。`resolveLastActiveBookURLIfUnchanged` の読書位置を窓口から | 同じ(重なりは I10) | 旧 main の ContentView.swift:1569-1570 は全件取得の最初の一致 |
| ViewerView.swift(2) | init で窓口をビューアへ渡す。後始末のコメント | 同じ | |
| BookmarkListView・SidePanelView・BulkRenameBookmarksSheet・DataUndoSteps・BookLayoutEditorViewModel(26) | 型の名前 | 同じ | 一覧が書いた値で描き直される経路は ViewerViewModel の「振り直しの知らせ」と BookmarkStore の行(書いたら必ず組み直して知らせる) |
| LibraryExportWindow・LibraryImportWindow・LibraryCleanupWindow・ShelfCoverImportWindow・SecretFolderSettingsView・LibraryCleanupViewModel(21) | `modelContext` → `records` | 同じ | 上の注入の行 |
| KnownBooks・ExternalMoveSweeper・NonBookFolderSweeper(6) | 読書位置の bookID を窓口から | 同じ | 全件の bookID の集合は旧の全件取得と同じ |
| SmartLibraryCatalog(4) | 読書位置を窓口から | 同じ | 重なった行は、旧も新も更新日で選ぶ式が残っている(作業ツリーの SmartLibraryCatalog.swift:575 は差分の外 = 旧と同じ行) |
| BookExportViewModel・CbzExportViewModel・CbzExporter・HomeInspectorMetadataSection(4。CbzExporter はコメントだけ) | 型の名前 | 同じ | |
| BookMetadataRecord.swift(7) | 拡張 5 つを値の型へ移し、`exporting` の型 | 同じ | 行の型の点検(BookMetadataRow) |
| LibraryJSONSchema.swift(2) | 書き出す識別子を `legacyFileNodeIdentifier`(i ノードと装置番号が両方あるときだけ値)から | 同じ(到達できる値で) | 旧は 3 列をそのまま書いた。違いが出るのは「i ノードか装置番号の片方だけがある行」だけ。94feb24c より前(この 3 列を書いていた最後)のコードで 3 列を書く所はすべて 1 つの `FileNodeIdentifier` から 3 つを同時に書き(`git grep` で 94feb24c^ のモデルの init と BookMetadataStore の書き込み)、`FileNodeIdentifier` の i ノードと装置番号は省略できない(FileNodeIdentifier.swift:41-49)。UUID だけ無い行(fc79e543 より前)は旧・新とも UUID を書かない |
| BookLayoutSettings・BookMetadata・BookReadingState・Bookmark・PageLayoutOverride のモデルから消した欄(35) | 計算した欄・控え・知らせの名前を消した | 同じ | 移した先の式は「行の型の点検」。消した知らせ `bookReadingStatesDidDelete` は BookSavedDataEraser の行 |
| AutoRenameService.swift(4、コミット 5ea8f47f) | 見張りを対象を読む前から張る | 合意(DB の目的とは別の直し) | .claude/plans/auto-rename-watch-start-fix-2026-12-14.md(依頼者の「実装して」を記録) |

## B. 保存の時機

旧で「書いた後にどこで保存されたか」と、新の保存の時機を、書く所ごとに並べた。新の窓口の保存は 2 通り: すぐ(`deferred: false`、または `flush()`)と、0.4 秒後(`deferred: true`。窓口に 1 つで、次のすぐの保存が一緒に書く ―― R-10, Records.swift:225-240)。共有のコンテキストの保存は全部の変更を書くので、どちらでも「次にどこかで保存した時」にも書かれる(旧も同じ)。

| 書く所 | 旧 | 新 | 違い |
|---|---|---|---|
| LayoutStore・BookMetadataStore・BookmarkStore の書き込み(全部) | 操作の終わりにすぐ保存 | 操作の中は `deferred`、終わりに `flush()`(すぐ) | 無い |
| ViewerViewModel の `addBookmark`・`importAutoTOCEntries`・`discardReadingState`・鍵の補い | すぐ保存 | すぐ(`insert`・`delete`・`flush()`) | 無い |
| ViewerViewModel の `persistState`・最後のページの印 | 0.4 秒後(ビューアごと) | 0.4 秒後(窓口に 1 つ) | 遅らせる仕組みがビューアごとから窓口に 1 つへ。後から来た書き込みが前の予約を取り消して 0.4 秒を数え直すのは同じ。ほかの窓が続けて書いていると、旧は窓ごとに 0.4 秒後、新は最後の書き込みから 0.4 秒後になる |
| ViewerViewModel の init(読書位置の作成・差し替えの片付け・指紋) | 保存を呼ばない(DOC-1 の自動保存、または次の誰かの保存) | 0.4 秒後 | 旧の自動保存の時機は文書に書かれていない(DOC-1: 変更の後と、いろいろなライフサイクルの時)。新は 0.4 秒以内に決まる。書かれる値は同じ |
| ViewerViewModel の手放した後の書き込み | 保存を呼ばない(自動保存か次の保存) | 0.4 秒後 | 同上 |
| 閉じるとき(`flushPendingSave`) | 自分の予約があればすぐ保存 | id があれば窓口の予約をすぐ保存(ほかの窓の分も) | 書かれる値は同じ。ほかの窓の予約が早く書かれるだけ |
| 保存データの読み込みの読書位置(`applyReadingStates`) | 譲るたびに保存(200 件ごと ―― LibraryImportExportService.swift:836-840 の `yieldPeriodically`)と最後 | 最後の `flush()` だけ(間に誰かのすぐの保存があればそこでも書かれる) | 読み込みの途中でアプリが落ちたときに残る分が、旧は最後に譲った所まで、新は最後のすぐの保存まで。読み込みが終われば同じ |
| 付け替え・消去(BookRecordRelocator・BookSavedDataEraser・LibraryDataPruner) | すぐ保存 | すぐ(`rekeyBooks`・`eraseBooks`・`delete`) | 無い |


## C. 費用(全件をなめる読み)

窓口の `all()` は呼ぶたびに読み込み順で並べ替える(Records.swift:56-59)。`rows(bookID:)` は本の行だけを見る(Records.swift:38-53)。費用は窓口の表と読みの関数を写したもの(`Table`・`all`・`rows`、モデルは持たない)をこの Mac で `swiftc -O` して測った(scratchpad の bench/bench.swift、20 回の最良値):

| 読み | 1 万行 | 5 万行 |
|---|---|---|
| `all()` | 2.9 ms | 16.2 ms |
| `Set(all().bookID)`(`knownBookIDs`) | 2.9 ms | 16.2 ms |
| `Dictionary(grouping: all())`(BookmarkStore の組み直し) | 3.5 ms | 19.5 ms |
| `all().filter(bookID)`(LayoutStore の `allPageEntries`) | 2.7 ms | 15.1 ms |
| 本ごとに 1 行(`allEntries`・`allBookLayoutSettings`) | 4.3 ms | 23.5 ms |
| `rows(bookID:)`(本 1 冊、5 行) | 0.001 ms | 0.001 ms |

これはアプリの中の実測ではない(写した関数の実測)。旧の同じ所の費用は測っていない(**未確認**)。

全件の読みを呼ぶ所と、呼ばれる頻度(コードから):

- ページ送り・本を開く: 全件の読みは無い。ビューアの書き込みは id で(`update`)、読みは `rows(bookID:)`。本を開くときの `LibraryDataPruner` は読書位置の全件(上限は環境設定の「データを保持する本の数」、2,000 まで)を読む ―― 旧は件数だけを数えてから、超えたときだけ並べ替えて取得した。
- ブックマークの名前の変更・削除 1 回: `currentEntries` と組み直しで `all()` が 2 回(1 万件で約 6 ms)。ほかの窓からの知らせのたびの組み直しで 1 回(旧は知らせのたびに全件を取り直していた)。
- 画像の向きを変える 1 回: 向きの表の `all()` が 1 回(向きの表は回したページの数だけ)。
- メタデータ: `allRecords()` の作り直しは `revision` が控えより進んだときだけ(BookMetadataStore.swift:586-603 の差し替えがある)。作り直すときの並べ替えの分は 5 万行で約 23 ms(作り直し全体は 2026-10-05 の監査の実測で 5 万行約 0.5 秒 ―― 同じ関数のコメント)。
- 起動時・掃除の窓・付け替え: `knownBookIDs`・`KnownBooks`・`shelfCoverArchiveEntries` などが 1 回ずつ。

## D. 窓口の写しが正しい前提

窓口の写しは、表を一度読んだ後、窓口を通った書き込みだけで直る(R-1)。これが正しいための事実を作業ツリーで確かめた(2026-12-14):

| 前提 | 確かめたこと | 結果 |
|---|---|---|
| 6 つの表に窓口の外から書く所が無い | `grep -rnE 'FetchDescriptor<(Bookmark\|BookReadingState\|BookLayoutSettings\|PageLayoutOverride\|PageRotationOverride\|BookMetadata)>'` の当たりは ItemRecords.swift:271-277 だけで、そこは旧列を読んで記録を作るだけ(`ItemRecord` だけを書く ―― 同じ関数の続き)。6 つのモデルを作るのは各行の型の `makeModel` だけ(`grep` の当たりは行の型の 6 か所と QooViewerApp.swift のコメント)。`modelContext.delete(` は CollectionStore・ItemRecords・Records だけ | 無い |
| 関係(Relationship)での連鎖の削除が無い | 6 つのモデルのファイルに `@Relationship` が無い | 無い |
| 取り消し・巻き戻しが無い | `rollback(`・`undoManager =`・`autosaveEnabled`・`@Query`・`registeredModel`・新しい `ModelContext(` が qooViewer/ に無い | 無い |
| 窓口は 1 つ | アプリで作るのは AppStores.swift:187 の 1 か所。テストは InMemoryLibrary.swift:82 のほか、RecordsTests・BookMetadataStoreTests・PageRotationTests・StorePersistenceTests・LayoutStoreTests:467 が自分で作る(同じコンテキストに 2 つ目を作るテストがあるかは F で見る) | アプリは 1 つ |

## 判定の集計(A の表)

- 差(合意に無いもの): **差 (a)**(LayoutStore `sweepOrphanedShelfCoverImages`)、**差 (b)**(LayoutStore `migrateCoverSeparation`)。
- 渡された行が既に消えていたときだけの違い: BookmarkStore `deleteRecording`・`renameBookmarks`(注 1。到達できるかは **未確認**)。
- 重なり(I10・I16)・更新日(I11)・付け替えの選び方(I15)の違いは、どれも合意のもの。
- 呼び出し元が無いまま残っている関数: `LayoutStore.deleteAllLayoutData`、`BookMetadataStore.deleteAllMetadata`、`BookmarkStore.rename(_:to:)`・`delete(_:)`(どれも main から呼び出し元が無い)。
- それ以外は同じ。

## F. テスト

作業ツリー(段 4 の未コミットの変更を含む)で全部のテストを走らせた(2026-12-14 23:47〜23:49、`xcodebuild … -scheme qooViewer -configuration Debug test`、結果は scratchpad の audit/test-full.xcresult): 2,467 件のうち 2,466 件が通り、失敗 0、飛ばし 1(手動の「実物の StackNestConnector.xpc を通して…」で、以前から手動)。走らせた後の tccd のログには「Prompting policy for hardened runtime … requires entitlement … but it is missing」(AppleEvents・AddressBook)が出ている。権利を持たないので断る方針の記録で、ダイアログが出たかはこのログからは判断していない(ダイアログの見張りは何も止めていない)。

上の差と、テストが確かめているか(テストのファイルを関数の名前で `grep` した結果):

| 単位 | テスト | 確かめていること |
|---|---|---|
| 差 (a) `sweepOrphanedShelfCoverImages` | 無い(元画像の保管庫の `sweepOrphans` だけ ―― CollectionCoverSourceStoreTests) | 「参照が 0 なら掃除しない」を通るテストは無い |
| 差 (b) `migrateCoverSeparation` | StorePersistenceTests.swift:83-86 | 移した数だけ。`completed` は見ていない(保存・取得の失敗は作っていない) |
| 注 1 `deleteRecording`(消えた行を渡された場合) | DataUndoTests・CollectionStoreTests | 消えた行を渡す場合は無い |
| 振り直しの知らせ(`renumberedOnly`) | 無い | |
| 付け替え(I15・I11・I16) | RecordsTests・ExternalMoveTests・BookMetadataStoreTests・PageKeyRelocationTests・BookmarkKeyResolutionTests・LayoutStoreTests | 重なり・譲る行・更新日を進めないこと |
| 保存の失敗の記録(下書きの移行) | RecordsTests(`lastSaveErrorMessage`) | |

テストが通ることは、上の 2 つの差と注 1 が無いことの根拠にならない(それらを通るテストが無い)。

同じコンテキストに 2 つ目の窓口を作るテスト(LayoutStoreTests.swift:467、BookMetadataStoreTests.swift:32、RecordsTests.swift:481, 547)は、コンテキストへ直に入れた重なった行を新しい窓口に読ませるためのもの(窓口の口からは重なった行を作れない)。読ませた後は、その窓口とそれを持つストアだけを使う。

## G. 互換の点検(2026-12-15 ―― 統一で出た差が最小か)

依頼者の指示(要件 R5「機能ごとにばらばらに実装され処理が食い違っている所は、互換性を保つ形で統一する」、会話 2026-12-14「統一はしてほしい。でも、
それによる動作の差分が最小化されるように、互換性を最大限担保する実装案を考えろ」)に照らし、A・B の表で旧と新が違った所ごとに、
旧の機能ごとの扱い・選んだ統一・差の無い(より小さい)統一の案があったかを、旧のコードの引用で確かめた。A の表で「合意」と判定した所も、
合意を得るときに差の無い案を示していなかったので、ここで点検し直す。

| # | 違い | 旧の機能ごとの扱い(main) | 新(選んだ統一) | 差の無い案 | 判定 |
|---|---|---|---|---|---|
| G1 | 付け替えの更新日(I11) | 開いて移動が見つかったとき: レイアウトは更新日を今にする(LayoutStore.swift:220)、メタデータも今にする(BookMetadataStore.swift:531)、ブックマークは触らない(BookmarkStore.swift:332-364)、読書位置も触らない(BookRecordRelocator.swift:142-160)。アプリの中の移動(`applyBookRelocation`): 4 つとも触らない(LayoutStore.swift:331-376、BookMetadataStore.swift:548-582 に `updatedAt` の代入が無い) | どの経路も更新日を進めない(窓口の `rekeyBooks` は `updatedAt` に触れない ―― R-7) | ある: 窓口は今のまま触れず、レイアウトとメタデータのストアが開いたときの付け替えの後に、動かした行の更新日を `update` で今にする(旧と同じ所・同じ値。窓口に決まりを足さない)。8 つの組み合わせのうち旧と違うのは 0 | **差の無い案を示さずに合意を受けた**。旧の更新日は「最後に使われた行」を候補から選ぶ基準にも使っていた(LayoutStore.swift:207-215 のコメント)ので、機能の側の扱い |
| G2 | 開いたときのブックマークの付け替え(I15) | ブックマーク: 候補のパスの行を**全部**今のパスへ集める(BookmarkStore.swift:337-353)。レイアウト・メタデータ: 候補のうち更新日の新しい 1 つ(1 本 1 行の表なので 1 つしか移せない ―― LayoutStore.swift:213-215、BookMetadataStore.swift:517-520)。アプリの中の移動: どの表も `moves(present:)`(1 対 1) | ブックマークも名前の順で最初の 1 つのパスだけ(BookmarkStore.swift:314-326 ―― 作業ツリー)。残りは元のパスに残る | ある: ブックマークのストアは窓口の `rekeyBooks` に全部の組(候補 → 今のパス)を渡したまま、窓口が「本ごとに何行も持つ表(`rowsPerBook == .many`)は同じ行き先へ何組来ても全部動かす」とする。アプリの中の移動はファイルシステムの移動を合成したもので行き先は 1 対 1(db-row-overlap-audit の「鍵を書き換える所」)なので、この決まりで変わる所は無い。1 本 1 行の表は今のまま 1 つ | **差の無い案を示さずに合意を受けた**。旧の「1 本 1 行の表は 1 つ、ブックマークは全部」は表の性質の違いで、食い違いではなかった |
| G3 | 重なった行の選び方(I10・I16) | 取得の順で最初の行など | 更新日の新しい行など | ― | 重なった行はリリースのどの版でも作られない(db-row-overlap-audit)。到達できる状態では旧と新は同じ。差を消す案を考える対象ではなく、起きない状態のためのコード(別に扱う) |
| G4 | 保存データの読み込み(読書位置)の途中の保存 | 200 件ごとに譲る前に保存し、全件を取り直す(LibraryImportExportService.swift:882-886) | 最後の `flush()` だけ(作業ツリー :876-878, 912) | ある: 譲る前に `records.flush()` を呼ぶ(取り直しは要らない ―― 窓口の写しは書き込みで直る)。読み込みの途中で落ちたときに残る分が旧と同じになる | **差を見つけたのに(B の表)、差の無い案を検討していない** |
| G5 | ビューアの読書位置の 0.4 秒後の保存 | ビューアごとに予約(ViewerViewModel.swift:2944-2955)。ほかの窓の書き込みはこの予約を取り消さない | 窓口に 1 つの予約。どの窓の書き込みも取り消して数え直す(Records.swift:225-240) | ある: 遅らせる保存の予約を呼ぶ側ごとに持つ(窓口の `deferred` に予約の持ち主を渡す、またはビューアが自分で 0.4 秒待って `flush()` を呼ぶ)。ほかの窓が続けて書いていても、その窓の分は旧と同じく 0.4 秒後に保存される | **差を見つけたのに(B の表)、差の無い案を検討していない** |
| G6 | 既に消えたブックマークを渡された削除・名前の変更(注 1) | 渡された行の控えを全部返す(⌘Z で作り直す) | 窓口に在る行だけ | ある: 渡された値(`BookmarkRow` は値)をそのまま控えに入れて返す | 到達できるかは未確認(A の注 1)。到達できるなら差の無い案を採る |
| G7 | 起動時の元画像の掃除・表紙の分離の移行(差 (a)・(b)) | A の表 | A の表 | ある(計画「段 3後」) | 依頼者「推奨でよい」(2026-12-14)で差の無い案に決まった。未実装 |
| G8 | 移動で題を変える(I9)・読めない文書の写し(I13) | ― | まだ実装していない(段 5前・10前) | ― | 統一で出る差ではなく、依頼者が決めた直し。実装の前に、その段で同じ点検をする |

まとめ: 統一で出た差のうち、G1・G2・G4・G5 は差の無い案があったのに、検討しないまま(G1・G2 は差を「変化」として合意を求め、G4・G5 は差を
記録しただけで)進めた。R5 と依頼者の指示に反する。G6 は到達の確かめが先。G3 は起きない状態の話で、互換の対象ではない。

## 段 R・段 3後 の後(2026-12-15)

段 R(コミット 00188d3b)と段 3後 で、上の差を main と同じに戻した。それぞれの分岐を main fc5862f2 の版と並べて確かめた結果:

| 差 | main | 段 R・段 3後 の後 | テスト |
|---|---|---|---|
| G1(開いたときの付け替えの更新日) | レイアウトの本の設定の行・メタデータの行の更新日を今にする(LayoutStore.swift:220、BookMetadataStore.swift:531) | 同じ(付け替えの後にストアが `update` で今にする)。アプリの中の移動は main も今も進めない | LayoutStoreTests・BookMetadataStoreTests の `reconcilingAMovedBookUpdatesTheDate`・`inAppRelocationKeepsTheDate` |
| G2(開いたときのブックマークの付け替え) | 候補の全部の行を今のパスへ(BookmarkStore.swift:332-362)。知らせの元のパスは名前の順で最初 | 同じ(窓口は `.many` だけのまとまりで同じ行き先へ全部を動かす) | BookmarkKeyResolutionTests `reconcileGathersEveryOldPath`、RecordsTests `rekeyMergesSourcesOnlyForMultiRowTables` |
| G4(読み込みの途中の保存) | 譲った後に保存(LibraryImportExportService.swift:882-886) | 同じ時点で `records.flush()` | 既存の読み込みのテスト(途中で落とす場面は作っていない) |
| G5(ビューアの 0.4 秒の保存) | ビューアごとの予約(ViewerViewModel.swift:2944-2955) | 同じ(ビューアが予約を持ち、時間が来たら `records.flush()`。窓口の予約は外した) | ViewerViewModelTests `readingPositionSavesWhileOthersKeepWritingDeferred` |
| G6(注 1 の `deleteRecording`) | 渡された全部の控え(生きたモデルの今の値)を返す(BookmarkStore.swift:700-713) | 渡された全部を控える。窓口に在る行は今の値、無いものは渡された値 | BookmarkKeyResolutionTests `deleteRecordingKeepsEveryPassedBookmark` |
| 差 (a) `sweepOrphanedShelfCoverImages` | 取得に失敗したら掃除しない。読めたら参照 0 でも掃除(LayoutStore.swift:762-767) | 同じ(`Records.allIfReadable` が nil なら掃除しない) | LayoutStoreTests `sweepWithNoReferencesQuarantinesOldSources`(参照 0)。取得の失敗は起こせない(段 R の B の 1 回)ので、コードを読んで確かめた |
| 差 (b) `migrateCoverSeparation` | 取得の失敗・保存の失敗で `completed: false`(LayoutStore.swift:924-927, 948-954) | 同じ(`allIfReadable` の nil と `flush()` の結果) | StorePersistenceTests(`completed` が true)。失敗の 2 つはコードを読んで確かめた |

注 1 のうち `renameBookmarks`(消えた行を渡されたとき)は、段 R の計画に入れていないので今のまま(窓口に在る行だけを書き換える)。
