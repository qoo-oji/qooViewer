---
name: run-tests
description: qooViewer のテストを流すとき、テストを書く・直すときに必ず使う。流す前の確かめ、コマンド、アプリが落ちたときの扱い、テストの書き方の決まり。
---

# テストを流す

## 流す前
次の一覧を返答に写し、確かめた結果を書いて印を付ける。埋まらない項目があれば、先へ進まない。

- [ ] 1. **変えたコードと新しいテストを読む。** 添字の範囲外、`!`、本物の「開く」パネルやアラート、大きなファイル、長い繰り返しが無いか。**アプリごと落ちると分かっているものは流さない。**
- [ ] 2. 起動時の処理・モデル・スキーマを変えたなら、テストホスト(実物の Debug 版)が利用者の画面に何か出さないか、Debug の保存データを書き換えないかを見る。起動時に書く処理の先頭には `guard !(RuntimeEnvironment.isRunningTests && defaults === UserDefaults.standard)`。
- [ ] 3. ほかのビルド・テスト・台帳が走っていないことを確かめる: `pgrep -lx xcodebuild; pgrep -fl '^/bin/bash scripts/ledger/local.sh'`。裏に回った実行の終わりは通知で受け、待ちのループを作らない。
- [ ] 4. 自作の計測(使い捨ての計測用テストも含む)なら、先にスキル drive-app も使う。重い計測や、画面に何か出るテストは、内容・負荷・止め方を伝え、**返事をもらってから**流す。

## 流す
本体のリポジトリの根から、通常の署名で、前で流す。関係する組が通ってから、最後に1回だけ全部を流す。

```bash
# 関係する組だけ
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' -only-testing:qooViewerTests/<組> test
# 全部(本体 → 計測の組。混ぜない)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' $(scripts/test/timing-suites.sh skip) test
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO $(scripts/test/timing-suites.sh only) test-without-building
```

## 落ちたとき
- **アプリがクラッシュしたら、同じコードのまま流し直さない。** `~/Library/Logs/DiagnosticReports/` の記録を読み、原因を直してから流す。
- 「負荷のせい」「たまたま」で済ませない。時間の上限を緩めて通さない。スキル investigate で調べる。
- 自分の変更と無関係な失敗は、報告して分ける。

## 書くとき
- 待つのは条件(`eventually`・`eventuallyHere`・`OneShotSignal.wait`)で、時間は見張り(`TestPatience.condition`)だけ。応答しない場所は `StallTesting`。`Task.sleep` を書くときだけ `docs/02`「テストの待ち方」の印の種類を見る。
- 窓・シート・アラートは `TestWindows` で作る。画面の中身は `WindowHarness` で確かめる(`docs/02`「画面を組み立てる試験」)。閉じるのは、メインの順番を1回回してから。
- 起動の仕事(`AppStores` の `runsLaunchSweeps`)の中でつながる値は、テストでは既定のまま。使うなら、本番と同じものをテストでつなぐ。
- 新しいテストは、直す前のコードで落ちることを確かめる。
- 共有の状態(`UserDefaults.standard`・`*.shared`)に触らない。`InMemoryLibrary` は `close()` で閉じる。
- ファイルの出力は `Attachment.record` で渡す。
- `#expect` の中で呼び出しを複数行に折らない。`#require` を入れ子にしない。Optional への代入は、いったん `let` に受ける。
- 閉包が捕まえた変数を後から書き換えない。
