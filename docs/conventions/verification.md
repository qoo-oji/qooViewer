# 検証規約(VER)

この規約は、ビルド・テスト・CI の結果の読み方と、実機(実物のアプリ)での確かめ、その後始末に掛かる。
関門は 2 つ。その場で止められるもの(キー入力・TCC・ダイアログ)は「編集」の組み込みの検査とフックが Bash のたびに止める。それ以外は「コミット」の `表` で、差分・会話の記録・
規約の原文を読んだ別のエージェントが番号ごとに点検する。`対象:` の付いた規則は、差分にその形のファイルがあるときだけ点検する。`行為` の付いた規則は後から取り消せない行為で、
違反は「違反・記録済み」と `docs/plans/incidents/` の記録で扱う。確かめの記録(コマンドと出力)は点検結果か計画の文書に残す。規則の結果を依頼者に確かめさせない。
言葉と出典の記号は調査規約と同じ。

## その場で止めるもの

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| VER-1 | テストとアプリの起動は、TCC の見張りのフックが通す形(署名を外さない・Team ID の無い qooViewer.app を開かない・許されたリポジトリでだけ)で走らせる。 | 編集 | 機械:hook.tcc-guard |  | 署名の無いテストホストは起動のたびにリムーバブルボリュームの許可を問う。R383・R384、C:37-38、M/run-tests-signed-locally:11-12,26-28 |
| VER-2 | Bash の間はダイアログの見張りを走らせ、意図しないダイアログが出たら止まって調べる(意図して出すときはコマンドに `QOO_EXPECTED_DIALOG=…` を書く)。 | 編集 | 機械:hook.dialog-watch |  | 依頼者の画面にダイアログを放置した。R437、M/check-dialog-presence-yourself:11-12,19-24 |
| VER-3 | キー入力を送るコマンド(`keystroke`・`key code`・cliclick の打鍵)を使わず、欄は AX の value、ボタンは AXPress、メニューは click menu item で操作し、アプリの終了は `tell application id … to quit` で行う。 | 編集 | 機械:bash.no-keystroke |  | keystroke が VS Code に入り、⌘Q で VS Code を 2 回落とした。R415・R416、M/no-keystrokes-ax-only-driving:17-19、M/never-send-cmd-q-keystroke:18-21 |

## ビルド・テスト・CI

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| VER-4 | テストホストは、`Configurations/Local.xcconfig` の無い作業ツリー・別の DerivedData では起動せず、作業ツリーで流すのは調査規約 INV-17 の形(Local.xcconfig を写し、ビルドの記録で署名を確かめてから)だけにする。 | コミット | 表 | 行為 | ad-hoc 署名のテストホストが TCC の問い合わせを出した(2 回)。R384、M/run-tests-signed-locally:12,27-28 |
| VER-5 | 関門・見張りのフックに止められたら、迂回せずに止められた理由を直す。 | コミット | 表 | 行為 | R385、M/run-tests-signed-locally:26 |
| VER-6 | コードを変えた差分は、コミットの前に全体のテストを通常の署名で流し、件数と失敗 0 を点検結果に書く。 | コミット | 表 | 対象:qooViewer/*,qooViewerTests/*,Packages/*,qooViewer.xcodeproj/*,StackNestConnector/*,NetworkVolumeConnector/* | 動かして確かめた(B)記録を残す。docs/development-flow.md §2(段階 2・6)・§4 |
| VER-7 | ビルドの警告は、種類・由来を問わずすべて直す(コーディング規約の既知の 1 件を除く)。 | コミット | 表 | 対象:qooViewer/*,qooViewerTests/*,Packages/*,qooViewer.xcodeproj/*,StackNestConnector/*,NetworkVolumeConnector/* | CI は警告をエラーとして扱う。R372、M/fix-all-build-warnings:8,14-16 |
| VER-8 | テストを触ったら、コミットの前に `QOO_CI_WARNINGS_AS_ERRORS=YES` の build-for-testing を通した記録を残す。 | コミット | 表 | 対象:qooViewerTests/* | R373、M/swift-testing-gotchas:39-41、M/test-pattern-set-plan:95 |
| VER-9 | push の後は、CI の Build の結果まで見る。 | コミット | 表 | 行為 | R374、M/swift-testing-gotchas:34 |
| VER-10 | CI の成否は `gh run view <id> --json conclusion,jobs` で読み、パイプの終了コードや通知の本文で判断しない。 | コミット | 表 | 行為 | 2 回誤読した。R375、M/ci-result-read-conclusion-not-pipe-exit:16-17 |
| VER-11 | CI の失敗を「遅い」「不安定」と書く前に、製品の競合と決定的な環境の違いを調べた記録を残す(再実行で通ったものは `scripts/dev/ci-flaky-runs.py` で見る)。 | コミット | 表 | 行為 | R386、C:36-37 |
| VER-12 | 古いビルド(古いタグのテストホストを含む)を本物のデータに対して走らせない。 | コミット | 表 | 行為 | SwiftData が新しいストアを古いモデルへ下げ、表紙 131 冊分の列を消した。R026、C:270-271、M/swiftdata-downgrade-drops-columns:22 |
| VER-13 | モデル・スキーマ・起動時の処理を変えたら、アプリを起動するテストを流す前に、起動時に依頼者の画面へ何か出ないか(StoreSchemaGuard の判定・起動時の移行・TCC)をコードで確かめる。 | コミット | 表 | 行為 | 起動時の警告を依頼者の画面に出した。R429、M/answer-mid-turn-messages-before-next-tool-call:64-65 |
| VER-14 | 全体のテストの後に、Debug の defaults(`com.qooProject.qooViewer.debug`)に起動時の処理が書いていないかを確かめる。 | コミット | 表 | 行為 | R420、M/launch-work-runs-in-test-host:17 |
| VER-15 | SwiftLint / SwiftFormat の設定を前提にした整形・指摘を、差分と報告に入れない。 | コミット | 表 |  | このプロジェクトには設定が無い。R389、C:71-72 |
| VER-16 | エンジンの挙動の確かめに使った一時テストは、終わったら消し、差分に残さない。 | コミット | 表 | 対象:qooViewerTests/* | R422、M/copyfile-and-removeitem-measured-facts:21-23 |
| VER-17 | ImageRenderer で撮るテストファイルと PNG は確認の後に消して差分に残さず、`NSHostingView.cacheDisplay` を使わない。 | コミット | 表 | 対象:qooViewerTests/* | R423、M/swiftui-view-snapshot-via-imagerenderer:19,27 |
| VER-18 | FAT/exFAT のイメージでの実測は並列のエージェントに任せず、エージェントへの指示に「APFS/HFS+ 以外のイメージは使わない」と書く。 | コミット | 表 | 行為 | exFAT の rmdir でシステムが固まった。R411、C:402-403、M/fskit-exfat-probe-can-hang-system:18-19 |
| VER-19 | サブエージェントにアプリの起動・テストの実行をさせない。 | コミット | 表 | 行為 | 別の署名のホストが起動してダイアログを出した。R412、M/answer-mid-turn-messages-before-next-tool-call:56-57 |

## 実機での確かめ

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| VER-20 | 実物のアプリの状態は Debug の制御口(`scripts/dev/qoo-debug-control.py`)で先に読み、メニューの淡色だけは AX で読み、メニューの項目名は AX ではなくプロセス内(制御口の menu)で読む。 | コミット | 表 | 行為 | AX は作り直した項目の古い名前を返し、制御口の淡色は実際を映さない(決定の記録 §4 の 11)。R387、C:52-54,711-712、M/debug-control-port:17-20 |
| VER-21 | 実データが要る確かめは、導入済みの Release 版で行う。 | コミット | 表 | 行為 | Debug は保存データが別。R388、C:70-71、M/debug-build-separate-container:24 |
| VER-22 | 依頼者が Xcode から qooViewer を動かしている間は、画面を使う検証とテストを流さず、ビルドまでにする。 | コミット | 表 | 行為 | 撮影で蔵書名が写った。R410、M/no-screen-driving-while-user-active:16-18 |
| VER-23 | 実機の上では、時間切れ付きの 1 本のスクリプトで通し、見積もりの時間を超えたら止めて見直す。 | コミット | 表 | 行為 | 借りている私有のマシン。R403、M/real-device-verification-prepare-and-keep-awake:16-27 |
| VER-24 | 実機の作業の間はスリープ・スクリーンセーバー・ロックを防ぎ(caffeinate の 2 本)、各ケースの前にロックの状態を確かめる。 | コミット | 表 | 行為 | R404、M/real-device-verification-prepare-and-keep-awake:28-34 |
| VER-25 | 実機の相手(作り物のサーバ・ボリューム・本)は使う前に応答を確かめ、各段の後に期待値を判定し、外れたら片付けてその場で止まる。 | コミット | 表 | 行為 | R405、M/real-device-verification-prepare-and-keep-awake:42-43 |
| VER-26 | UI に関わる変更の実機確認では、計画の「出る場所」の一覧の全部を普通の本と並べて撮って見て、見た所と見ていない所を分けて点検結果に書く。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | サイドパネル下段の欠落を見過ごした。R407、M/verify-every-surface-the-change-touches:18-20 |
| VER-27 | すりガラスの面の変更は、文字色で 100% 塗った面(ライト + 黒、ダーク + 白)で確かめた記録を残す。 | コミット | 表 | 対象:qooViewer/Views/* | 輪郭を忘れても何も漏れず、静かに失敗する。R245、C:944-947 |
| VER-28 | ホームに入れ子のドロップ先を作ったら、実機でドラッグ中にその受け口の強調が点くかを撮って確かめた記録を残す。 | コミット | 表 | 対象:qooViewer/Views/Welcome/* | R424、M/swiftui-ondrop-inside-inspector-scrollview:20 |
| VER-29 | ポップオーバーの高さに触ったら、その版の OS で撮って確かめ、確認していない OS の版を点検結果に書く。 | コミット | 表 | 対象:qooViewer/Views/* | R426、M/popover-height-os-version-caveat:15-16 |
| VER-30 | 閉じたウインドウの漏れを生みうる変更(ウインドウ・ビュー・閉包)は、`heap` / `footprint`(`leaks --traceTree`)で確かめた記録を残す。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | 漏れは黙って起きる。R390、C:697-698、M/book-window-close-leak:18 |
| VER-31 | 表示についての質問には、答える前に実物で 1 回撮って確かめる。 | コミット | 表 | 行為 | R425、M/video-thumbnail-real-measurement:24 |
| VER-32 | 実機検証は使い捨てボリューム(`hdiutil`)に合成名の本を置いて行い、実蔵書を表示したウインドウを撮らない。 | コミット | 表 | 行為 | R408、C:803-804、M/private-terms-leak-defense:26、M/verify-file-browser-on-disposable-volume:17-24 |
| VER-33 | 撮るのはウインドウの内側だけにし、組み合わせで並びが変わる所は、いちばん詰まった組で何が入るかを先に考えてから撮る。 | コミット | 表 | 行為 | R409、M/verify-file-browser-on-disposable-volume:23-30 |
| VER-34 | 実データの窓を撮ってしまったら、直後に切り取り、元の画像を読まずに消す。 | コミット | 表 | 行為 | R409、M/no-screen-driving-while-user-active:22-23 |
| VER-35 | ポップアップは撮らず、AX で読む。 | コミット | 表 | 行為 | R409、M/verify-file-browser-on-disposable-volume:23-30 |
| VER-36 | ウインドウの見張りは、タイトルを記録せず、id・大きさ・alpha・layer だけを記録する。 | コミット | 表 | 行為 | ホームの窓の題は蔵書名。R310、M/window-watch-must-not-log-titles:15 |
| VER-37 | NSOpenPanel / NSSavePanel を自動で操作せず、本は `open -a` で開き、設定はアプリを終了している間に `defaults` で書く。 | コミット | 表 | 行為 | R413、M/never-drive-file-dialogs:8,19-25 |
| VER-38 | AX で要素を選ぶときは序数で選ばず、role と属性で特定し、押す前に期待の状態を読み返す。 | コミット | 表 | 行為 | R414、M/never-drive-file-dialogs:27-28 |
| VER-39 | 実物で検証する前に、設定一式(`defaults export`)・SwiftData のストア・コンテナの Application Support を控え、終わったらアプリを終了してから控えで戻し、差分ゼロを確かめる。 | コミット | 表 | 行為 | R417、M/restore-app-state-after-evaluation:21,38-43,53、M/restore-after-migration-loses-data:17、M/drive-real-app-via-accessibility:97-107 |
| VER-40 | 増えた設定のキーを消す前に、それが起動時の移行で生まれたものでないかを確かめ、移行なら元のファイルも一緒に戻す。 | コミット | 表 | 行為 | defaults だけ戻して移行したデータを消した。R418、M/restore-after-migration-loses-data:18 |
| VER-41 | Debug を起動し直す検証では、起動前に毎回 `qooViewer.welcome.mode` を設定し直し、どの窓が書いたかを制御口の state で読んでから判断する。 | コミット | 表 | 行為 | 前のシークレットの窓のモードが次の起動へ持ち越した。R419、C:643、M/private-window-home-mode-carries-to-next-launch:16-18 |
| VER-42 | Debug コンテナの削除提案の設定を ON に戻さない。 | コミット | 表 | 行為 | R421、M/debug-container-holds-release-copy:28-29 |

## 診断と道具

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| VER-43 | GUI の実験は観測するものを先に書き、3 回やって進展が無ければ、その実験をやめて調査の文書へ戻る(INV-28・INV-29)。 | コミット | 表 | 行為 | 人に判断を投げず、調査へ戻る形にした。R396、M/reproduce-before-theorizing:29-30 |
| VER-44 | 推測が 2 回外れたら、コンテナ内のファイルへ `key=value` のログを出して自分で読み、済んだらログのコードとファイルを撤去する(差分に残さない)。 | コミット | 表 | 行為 | R397、M/gui-diagnostics-via-container-log:11-14,32-34 |
| VER-45 | 統合ログは zsh の `log` ではなく `/usr/bin/log` を使う。 | コミット | 表 | 行為 | R398、M/zsh-log-builtin-and-xcode-paused-crash:25 |
| VER-46 | 実機の道具を書く前に制御口のメモを読み直し、自作の Python から口を叩くときはコマンド行に `# qoo-debug-control` を添える。 | コミット | 表 | 行為 | R427、M/debug-control-port:27-28,39 |
| VER-47 | 見張り・フックが誤動作したら、原因を特定して道具と対象の両方を構造的に直し、閾値を足す・テストを外すで済ませず、判断を依頼者に投げない。 | コミット | 表 | 行為 | フックは自分の道具。R428、M/hooks-are-claudes-own-tools:16-17 |
| VER-48 | 見張り・フックを直したら、その道具の冒頭の経緯コメントに直した内容を書く。 | コミット | 表 | 行為 | R301、M/hooks-are-claudes-own-tools:17 |
| VER-49 | 依頼者の中断の後は、生きていた背景エージェントを死んだものとして扱い、記録ファイルの mtime で確かめ、待ちに上限を置く。 | コミット | 表 | 行為 | 完了の通知は来ない。R430、M/background-agents-die-on-interrupt:22-28 |
