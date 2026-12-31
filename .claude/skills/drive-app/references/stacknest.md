# StackNest の本

StackNest の本の扱いを変えたら、**本が出る場所をすべて**目で確かめる。変えた所だけでなく「そのまま動くはず」の所も見る。並ぶもの・題・ツールバーの淡色は
`BookWindowSurfaceTests` が見るので、見た目(外観・色・配置)、メニューバー、右クリック、通信を見る。

- **道具**: `scripts/dev/fake-stacknest.py`(本の API の作り物。`serve` で待ち受け、`reference` で参照ファイルを書く。`--progress-status 401` で
  書き戻しの失敗、`--hang` で応答しない StackNest、`reference --expired` で期限切れ)。参照ファイルは Debug のコンテナの `tmp/` の下に置き
  (サンドボックスの外のファイルは開けない)、制御口の `open … --via finder`(Finder・Dock から渡されたのと同じ入口)で開く。普通の本を
  比べる相手として一緒に開く(`qooViewerTests/Fixtures/zip` の書庫を写す)。始める前に Debug の保存データと設定の写しを取り、終わったら戻す
  ([app-control.md](app-control.md))。
- **読み方**: 状態は制御口の `state`(題・ページ・`leavesNoRecord`)。**メニューバーの淡色は AX で読む**(普通の本も必ず読む)。
  前面に出すのは `osascript -e 'tell application id "com.qooProject.qooViewer.debug" to activate'`(制御口の `focusWindow` だけでは、隠して
  起動したアプリは前面にならない)。見た目はそのウインドウだけを `screencapture -x -o -l<ウインドウ番号>` で撮って見る(ホームの窓は撮らない)。
- **見る所**(普通の本・StackNest の本・シークレットウインドウの StackNest の本で):
  1. ビューア: タイトル「(StackNest) 題名」/「(シークレット) (StackNest) 題名」、外観がシークレットの揃い、開いたときのトースト、開くページが
     `startPage`、ツールバーの前の本・次の本が淡色、右クリック(本の移動・Finder・ファイルブラウザ・コレクション・本の書き出し・ブックマーク・
     レイアウトの項目)、「情報を見る」の場所が「StackNest」、キーの「次の本へ」が理由のトースト
  2. メニューバー: ファイル(同じフォルダのファイルを開く・Finder で表示・ファイルブラウザで表示・コレクションに登録)、移動(前の本へ・次の本へ)、
     編集とブックマークの書き込みの項目
  3. サイドパネルの全モード: ブラウザ(上段は見た目どおりで一覧の場所に理由・ボタンと絞り込みが淡色、下段はページの一覧・今のページの強調・
     押すとそのページへ)、ブックマーク、履歴(StackNest の本は、開き直しの券の付いたものだけが題名で増える。右クリックの Finder が淡色)、ページ(右クリックの Finder が淡色)、リソース(StackNest のページ)
  4. ページ一覧(サムネイルグリッド)の右クリック、画像の書き出し(形式が中身どおり)
  5. 閉じた後のホーム: 「直前の本へ戻る」が淡色で理由のツールチップ、履歴の吹き出しには券の付いた本だけが出る。選ぶと、StackNest が
     起動中でも終了中でも開く(券は渡した先のアプリにだけ効くので、Debug 版で試すなら Debug 版へ渡し直しておく)
  6. 通信: 作り物のログで、普通の窓では読書位置の POST がある・シークレットウインドウでは無い、終了(⌘Q 相当の `quit`)で送り切る、
     失敗(401・期限切れ・応答しない)の知らせ
  7. 保存データ: DB(`ZBOOKREADINGSTATE`・`ZBOOKMARK`・`ZBOOKLAYOUTSETTINGS`・`ZBOOKMETADATA`)にその本の行が無い
- **速さ**: 同じ本を直接開いた場合と比べる(前の結果は docs/10「ページ送りの待ち」)。StackNest は clone した Debug ビルドを使い捨てのライブラリで動かし、
  遠い StackNest の代わりに `fake-stacknest.py serve --page-delay-ms 300 --image <実物の大きさの JPEG>` を使う。見開きを出した時刻・サムネイルの所要・
  門の待ちを `os_log` に出す一時的な計測を入れ、`log stream --style ndjson` で読む。頼みは制御口の inbox へ直接置いて 33〜100 ms おきに送る。計測は入れたままにしない。

## 自分でビルドした StackNest との通し

clone を別の bundle id(`app.shelfsmith.stacknest.qootest`)でビルドする。写しに当てる変更: `Application Support/StackNest` を書く 4 か所
(BookReference・OfflineStore・RemotePageCache・RemoteLibraryWindowContainer)を別名に、`CFBundleDocumentTypes` を外す、
`SUEnableAutomaticChecks: false`、分散通知で `openInExternalViewerSyncing` を呼ぶ口と、使い捨てライブラリの作成(`LibraryBundleCreator.createEmpty` +
`insertBookReturningID`)。`xcodebuild` には `-packageAuthorizationProvider netrc` を付ける。

- 開き直しの券は既定でオフ。設定の値を書くだけでは秘密が無く付かないので、`ViewerReopenSetting.setAllowed(true)` を呼ぶ。
- 部品が起動する相手は bundle id 固定なので、終了中からの起動は qooViewer 側の `launcher` を一時的に差し替える。
- 履歴の項目は制御口では古いまま。AXUIElement で読み、題名で選ぶ(先頭を押すと利用者の本に当たる)。
