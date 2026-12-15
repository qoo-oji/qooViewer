# 段 8 の計画の照合(spec-conformance-reviewer、2026-12-16)の振り分け

| 指摘 | 仕様か・ユーザーデータか・現実性・既存か | 採否 | 直したこと・理由 |
|---|---|---|---|
| 1 主計画の段 8 の「5 万行の読み込み中のメインの最大の隙間」のテストが無い | 仕様(主計画:199) | 採る | 表 7 の 1 行目に、窓を隠す形を採るときのテストで、採らないなら測るものが無いと書いた |
| 2 起動の後に初めて使う表(ライブラリ ON の後のコレクション・`release` の後)でもメインが待つ | 仕様(R4・X5) | 採る | 表 1 の 5 と表 7 の 1 行目に、3 つの場合を挙げて判断の対象にした |
| 3 corpus.json・settings.json の読み込みの先送りに行き先が無い・段 4 の +0.2 秒 | 仕様(主計画:102・104、X6、Q22) | 採る | 表 7 に判断との結びつきと、採らないなら X6 が残ることを書いた。+0.2 秒は表 7 の 1 行目 |
| 4 deferred をメインの仕事の終わりに保存するのは主計画 G5・規則・docs/06:67 に反する | 仕様と既存の実際の振る舞いの食い違い | 一部採る | 表 2 の 2-2 の main の列に食い違いを書いた。形は変えない: 今の実際の振る舞いはメインのコンテキストの自動保存がメインの仕事の終わりに書いている(下の実測)。規則・docs/06 は実装の段で直す(表 2 の 2-2 の「仕様の行」) |
| 5 表 1 の 5 と表 7 で判断が済んだかが食い違う | 書き方 | 採る | 表 1 の 5 を「依頼者が決める(推奨は入れない)」に |
| 6 BookMetadataStore に表 3 に無い口 `waitForWrites` を足す | 仕様(Q04・Q05) | 採る | ストアの口は足さず、下書きの移行が呼ぶ所(AppStores.swift:335)から窓口を受け取る形に(表 2 の 2-4・表 5) |
| 7 docs/06:99 の引用の値が違う(0.75 秒) | 事実の誤り | 採る | docs/06-persistence.md:98-99 の「5 万行でストアの init が約 0.8 秒長くなる」に直し、見積もりを約 0.06 秒に |
| 8 「25 ファイル」が合わない | 事実の誤り | 採る | 24 ファイル(表 5 の既存のテストのファイルの数)に |
| 9 `release` が実行者の対応を捨てない | 仕様(Q20 リーク) | 採る | 表 5 に `release`、表 6 に releaseDropsTheExecutorModels |

## 指摘 4 の根拠の実測(2026-12-16、手元の macOS 27.2)

**2026-12-16 の追記: この実測は誤り。** 最初の 1 回だけを見ていた。6 回書いて測り直すと、2 回目からは保存していない最初の変更から 14.5 秒後だった(計画の表 7)。表 1 の 3・表 2-2 は依頼者の判断「なるべく v1.90 と同じ」で 15 秒後の保存に書き直した。

```swift
// swiftc -o appprobe app.swift (スクラッチパッド)。NSApplication を回し、mainContext へ insert だけして、別のコンテキストから数える
container.mainContext.insert(Item(n: 1))   // save は呼ばない
// t=0 other: 0
// t=0.02 other: 1 hasChanges: false   ← 次のメインの仕事で自動保存されている
// t=6.29 other: 1 hasChanges: false
```

- `mainContext.autosaveEnabled` は true。NSApplication を回さない RunLoop だけでは 12 秒後も保存されなかった(自動保存は NSApplication の出来事に乗る)。
- Apple の説明: 「変えた後と、窓・シーン・ビュー・シートの節目に保存する」(developer.apple.com/documentation/swiftdata/modelcontext/autosaveenabled)。

# 実装の照合(spec-conformance-reviewer、2026-12-16)の振り分け

| 指摘 | 仕様か・ユーザーデータか・現実性・既存か | 採否 | 直したこと・理由 |
|---|---|---|---|
| should-fix: ViewerView.swift・LibraryExportWindow.swift のコメントが `mainContext`・同期の `modelContext.save()` を今の形として書いている | 仕様(Q30) | 採る | 3 か所のコメントを窓口・実行者の形に直した(表 5 に足した) |
| 注記 1: 15 秒の予約が途中の保存で取り消されず、その後の書き込みが 15 秒より早く保存されうる | 仕様(表 1 の 3「保存していない最初の書き込みから」) | 採る | 保存が済んだら予約を取り消す(`savingLater` を `DispatchWorkItem` に。`saveIfChanged` で取り消す) |
| 注記 2: settings.json の保存が FileIO へ回るので、規則を変えた直後に終了すると変更が残らないことがある | ユーザーデータ・現実性 | 採らない | 書き込みは不可分(`.atomic`)で、ファイルは前の中身か新しい中身のどちらか。窓は、メインの次の仕事で FileIO へ渡ってから小さなファイルを書き終えるまで(ミリ秒)。規則を変えて同じ瞬間に終了する場面は現実的でない(Q09)。保存を FileIO へ移すのは計画の表 1 の 6(総点検の求め)。表 7 に残した |
| 注記 3: settings.json の符号化はメイン(corpus.json は FileIO の上) | 仕様(表 2-5「同じ形」) | 採らない | 中身は規則の差分の文字列とスタンプで小さく、符号化を FileIO へ移すには保存する値を Sendable にする型の変更が要る。形(1 つずつ・最新の中身だけ)は同じ。コメントに理由がある |
| 注記 4: 終了の待ちの窓口は main のウインドウの onAppear で渡すので、そのウインドウが作られない起動では待たない | 既存 | 採らない | 同じ所で `preferences`・`launchCoordinator` も渡しており、終了の処理はもとから main のウインドウが起動時に作られる前提に依っている(QooViewerApp.swift:764-776)。この段で前提を変えない |
| 注記 5: update・rekey が写しを直す前に実行者へ送っている | 仕様(表 3「写しを直してから送る」) | 採る | 順を入れ替えた(写しを直してから送る) |

## 段 8 後半(書き込みと保存を窓口の中で組に)の照合の振り分け(2026-12-16)

| 指摘 | 採否 | 理由・直したこと |
|---|---|---|
| CollectionStore・BookmarkStore・LayoutStore・ItemRecords のコメントが `deferred`・`flush`・「notifyChanged が保存する」のまま(10 か所) | 採る | 保存は窓口が書いた回の終わりに送る、の形へ書き直した。LayoutStore の経緯の一括改名で誤った `notifyChanged(save()+…)` は当時の名前 `saveAndNotify` へ戻した |
| docs/05:237・docs/09:62 が `flushPendingSave` のまま | 採る | `closeReadingSync` と、読書位置は窓口が保存済みであることへ |
| scripts/ci/check-api-bans.py の変更が表 5 に無い | 採る | 表 5 に行を足した(`--consumed` はスクリプトを見ないので出ていなかった) |
| (自分で見つけた)HomeMenuDirectoryStore のコメント「保存するたびに」 | 採る | 「書くたびに」へ |
