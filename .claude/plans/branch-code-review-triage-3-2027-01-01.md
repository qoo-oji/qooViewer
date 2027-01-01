# ブランチのコードレビューの振り分け・3 回目(2027-01-01)

対象: `video-thumbnails-media-extensions`(`46a5ece2`)と main の差分(`code-review` high、全件)。確かめ方はコードの読み合わせ(main との比較を含む)。動かしての再現はしていない。

| # | 指摘 | 仕様のどの行か | ユーザーデータ | 現実に起きるか | 既存の仕組み | 同じ箇所の何回目か | 実装か仕様か | 判定 | 影響範囲 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | StackNest へ送れずに残った読書位置を、終了のときに送り直さない(`ViewerViewModel.persistState`) | docs/10「終了のときは、送っていない位置を今すぐ送らせ」 | 触れる(StackNest 側の読書位置) | 起きる(StackNest が止まっていた間に読み、戻った後にページを送らず終了) | 無し。送信が失敗すると数えた仕事が終わり、`sendNow` の相手が居ない。main は部品の登録簿から残りを全部送った | 1 | 実装 | 直す | `persistState`、`applicationShouldTerminate`、rules `persistence-and-saved-data`・`dialogs-and-failures` |
| 2 | 対象フォルダへ多数をコピー・移動する間、スマートライブラリの探し直しが 1 件ごとに最初からになる(`SmartLibraryCatalog.handleFileSystemChange`・`scheduleRebuild`) | 要求 Q51(速度を後退させない) | 触れない | 起きる(スマートライブラリを出したまま、別のウインドウで多数を対象フォルダへコピー) | `CoalescedWork` の `.turn(in:)` が、受け手の進む速さで渡す形を持つ。ここは使っていない | 1 | 実装 | 直す | `scheduleRebuild` の呼び出し全部、`invalidateScan`、rules `smart-library`・`efficiency-rules` |
| 3 | 読み込み中の本のページを編集ウインドウで開くと、選んだページへ移らない(`EditorBookOpening.open`) | docs/07「開くページは要求に載せ、もう出しているウインドウがあればそこで飛ぶ」 | 触れない | 起きる(読み込みに時間のかかる本) | 無し。main は読み込み中の窓を「開いている」と数えず、ページを載せた要求で開いた | 1 | 実装 | 直す | `EditorBookOpening.open`(ファイルブラウザの画像は docs/15 が「ページはそのまま」と決めているので対象外) |
| 4 | 本でないファイルで起動した後、StackNest から本を開くと、使っているホームのウインドウが閉じる(`runExternalOpen` の `externalOpenGroup?.launchWindow`) | `runExternalOpen` のコメント(利用者がホームとして使うウインドウは閉じない。2026-09-27 の監査) | 触れない | まれ(本でないファイルを渡しての起動 + その後に普通の「開く」をせず StackNest から開く) | 無し。控えは次の普通の「開く」でしか替わらない。main には控えが無い | 1 | 実装 | 直す(足すのではなく、参照ファイルの道で古い控えを見ない) | `runExternalOpen` の呼び出し 3 か所 |
| 5 | 頼んだウインドウが出来なかったら、控えが残ってその本を新しいウインドウで開けなくなる(`BookWindowOpener.expectedWindows`) | 無し | 触れない | 起きる道筋を見つけられない。名乗りは `NSWindow` が決まった時と `onAppear` の両方から呼ばれ、失うのは出来てすぐ(約 20 ミリ秒)閉じたときだけ | ― | 1 | ― | 範囲外(まれな場面のために仕組みを足さない) | ― |
| 6 | 無くなった名前を指す文が 3 か所: テストのコメントの `RunningWorkRegistry.sendUnsentPages`、`runExternalOpen` のコメントの `openRest`、docs/14 の `SmartLibraryCatalog.scanning`(確かめの途中で見つけた) | CLAUDE.md(変えたら直す) | 触れない | 起きる | ― | 1 | 実装 | 直す | コメント 2 か所と docs/14 の 1 行だけ |
