DB の共通化の計画(.claude/plans/db-commonization-plan-2026-12-14.md)の段 1 の途中で見つけて直した、自動リネームの不具合の記録。
DB の共通化の目的の変更ではない。計画の規則(PLN-10・PLN-3)では「別の課題」に書くだけにするものだったが、段 1 の合意の範囲に入れて
実装した(コミット 5ea8f47f。依頼者の「実装して」、会話 2026-12-14)。計画書には、この文書を指す 1 行だけを残した(2026-12-14、依頼者の了承)。

# CI の失敗: 自動リネームの見張りが立つ前の移動を取りこぼす(2026-12-14)

CI 49178002941(e3e6b665)の Debug で `AutoRenameServiceTests.missingTargetIsTurnedOffAndMoveIsSuggested` が 60 秒待って落ちた。
段 1 の変更とは関係しない(自動リネームは `Records` も読書位置も使わない。1 回目の CI・手元の全体テストでは通っていて、
`ci-flaky-runs.py --limit 300` にもこのテストの再実行の記録は無い)。

段 1 の合意の範囲に入れて直した: 「## 合意する段」の段 1 を「…(と、CI の失敗の対策: 自動リネームの見張りの起点 ―― 「別の課題」)」と書き、
依頼者の「実装して」(会話 2026-12-14)で合意を記録した。目的(DB の共通化)の変更ではなく、段 1 の CI を通すための直しで、別のコミット
(5ea8f47f)に分けた。

- 原因(コードから。確認済み: 下の「結果」で負荷をかけて同じ形で落ちることを再現した B。Web の裏付けは下に。`SinceNow` が張る前の変更を送らないことは、同じ穴を塞いだファイルブラウザの監査 L3(docs/15)で確かめ済みの C): `AutoRenameService.performAvailabilityPass` は、対象の状態(`availability`)を公開した**後**、最後の `updateWatcher()` で
  `Task { await watcher.watch(paths) }` を投げる。`FolderChangeWatcher.watch` はストリームを `FileIO`(qos .utility)の上で作り、
  起点を渡されないと `SinceNow` で張る。テストは `availability == .available` を見た直後にフォルダを移すので、ストリームが立つ前に
  移すと FSEvents の知らせは来ない。ほかに状態を読み直す契機(規則の変更・よく使う項目・マウント・権限)は起きないので、対象は
  永久に「使える」のままで、OFF にも提案にもならない。3 vCPU の CI で 8 テストが並ぶと `FileIO` の .utility が遅れ、この窓が開く(推測。負荷をかけた再現の B と合う)。
- Web の裏付け(2026-12-14、あとから取った): Apple の「Using the File System Events API」(FSEvents Programming Guide)は、`sinceWhen` に
  `kFSEventStreamEventIdSinceNow` を渡すと新しい事象だけを、過去の事象 ID を渡すとその後の事象を(履歴として先に)送る、と書く。ヘッダーの
  コメントの引用(Stack Overflow)は、控えた ID から再開すれば取りこぼさない(余分な事象が来ることはある)と書く。「SinceNow」の起点が
  作った時か始めた時かは、メーリングリストで問われたまま答えが無い(Apple の cocoa-dev 2010-01)。張る前の変更が来ないことは確認済み
  (上の再現の B と合う)、起点の正確な時点は推測。
  出典: https://developer.apple.com/library/mac/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html 、
  https://kiwix.lema.org/stackoverflow.com_en_all_2023-11/questions/63905527/what-is-the-definition-of-since-now-for-fseventstreamcreate 、
  https://lists.apple.com/archives/cocoa-dev/2010/Jan/msg01741.html
- 製品の不具合でもある: 実際のアプリでも、状態を読んでから見張りが立つまでの間に対象フォルダを移すと、次の契機まで気付かない
  (応答しない共有が混ざると生成は約 30 秒かかる ―― `FolderChangeWatcher.watch` のコメント)。
- 既存の扱い: ファイルブラウザは同じ穴を 2026-09-19 の監査 L3 で塞いである ―― 読み始める**前**に `FSEventsGetCurrentEventId()` を控え、
  `watch(paths, startingAt:)` に渡す(`FileBrowserState` の監視)。`FolderChangeWatcher` は起点から後の履歴を再生し、それ以前は捨てる。
- 対策(新しい振る舞い・状態を足さず、既存の L3 の形をそのまま使う): `performAvailabilityPass` の最初(対象を読む前)に
  `FSEventsGetCurrentEventId()` を控え、`updateWatcher(startingAt:)` → `watcher.watch(paths, startingAt:)` へ渡す。2 本目以降の
  ストリーム(パスの入れ替え)は `FolderChangeWatcher` が止めた時点の ID を起点にするので変わらない。読み直しのパス以外から
  `updateWatcher()` を呼ぶ所(読み取り専用の切り替え)は起点無しのまま(その時点で状態を読んでいないので、取りこぼす窓が無い)。
- 触る所: `qooViewer/Services/AutoRename/AutoRenameService.swift` だけ。テストはこの失敗したテストがそのまま回帰テストになる。
- 確かめ方: 手元で負荷をかけてこのテストを繰り返し、直す前に落ちること・直した後に落ちないことを見る(落ちる再現が取れなければそう書く)。
  全体テスト・Release の警告ゼロ・`check-all.sh`、CI の Debug。
- 結果(2026-12-14、手元 Xcode 27): CPU に 20 本の負荷(`yes`)をかけて `-test-iterations 30 -run-tests-until-failure` で回すと、
  直す前は 1 回目で CI と同じ 3 件で落ち(60.6 秒)、直した後は 30 回とも通った。全体テスト 2440 件通過、Release(警告をエラー扱い)成功、
  `check-all.sh` 通過。CI の再実行(Debug)は直す前のコードのまま通っていて、負荷しだいで出る競合だったことと合う。
- 読み取り専用の切り替えで見張りを張る所(`readOnlyDidChange`)にも、その場で控えた ID を渡す。そこで予約した読み直しは控えた後に
  対象を読むので、同じく取りこぼさない。
