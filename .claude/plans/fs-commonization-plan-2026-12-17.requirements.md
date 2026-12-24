# ファイルシステム操作の共通部品化 ―― 要求の一覧と、今の計画の点検

- 目的: 1 つの指摘を直すたびにほかの要求を落とさないように、この作業に掛かる要求を全部 1 か所に並べ、計画を直すたびに全行を当て直す(依頼者 2026-12-17 04:16「１つダメだしすると他の要求を忘れちゃっているように見える」)。
- 計画: .claude/plans/fs-commonization-plan-2026-12-17.md。振り分けの記録: 同じ名前の .review.md。
- 判定: 「満たす」= 計画の列・確かめで満たしている。「直した」= この点検で計画を直した(番号は下の「直したこと」)。「実装で」= 計画の外の決まりで、実装・報告の時に確かめる。
- 出典の時刻は会話の時刻(UTC)。

## 1. この作業で依頼者が出した要求(会話の記録から全部)

| 番号 | 要求 | 出典 | 満たす所 | 判定 |
|---|---|---|---|---|
| S01 | 作業ブランチを作って作業する | 03:05 | ブランチ filesystem-commonization | 満たす |
| S02 | FileIO を含むファイルシステム操作を、同定・追従や DB 操作と同じくアプリ内のライブラリにし、抽象化された窓口で使う | 03:11 | 表 1 の 1・2、表 3 | 満たす |
| S03 | 機能ごとにバラバラな処理は統一し、互換性を最大限に保てる処理に揃える | 03:11、04:01 | 表 4(候補と残る差)、表 2 の 9〜13 | 満たす(残る差は表 2 に出した) |
| S04 | 共通化の境界に留意し、機能が持つべき処理まで取り込まない | 03:11 | 表 1 の 2・4 | 直した(F13・F14) |
| S05 | ライブラリ化済みのものも含め、アプリからのファイルシステム操作はすべてこの部品を通す。台帳で漏れなく | 03:11 | 表 1 の 1・2・8、plan.touch.tsv | 満たす |
| S06 | 可読性・保守性・拡張性・堅牢性・速度 | 03:11 | 表 1 の 10(計測)、表 2 の 1(量) | 満たす |
| S07 | まず対象を徹底的に洗い出し、実装計画を立てる | 03:11 | plan.touch.tsv、表 4「今の扱いの種類」 | 満たす |
| S08 | 段を切り刻みすぎない。ただし一切切るなではない ―― 量を数えて決める | 03:11、03:58 | 表 1 の 9(1 万行前後の見込みから 6 段、依頼者の合意 03:59) | 満たす |
| S09 | 呼び出し元の機能ごとの窓口は禁止。機能・用途で分けるのはよいが、既存実装に合わせて分けない(Q39) | 12-17(会話。Q39 の出典) | 表 1 の 3、表 3 | 直した(F4) |
| S10 | ネットワーク・ローカル・ファイルシステムの違いは抽象化し、機能は意識しない。形式を足し外ししても機能は影響を受けない(Q40) | 12-17(会話。Q40 の出典) | 表 1 の 5・7、表 3 | 直した(F1・F2) |
| S11 | 過剰に取り込んでいないか、漏れていないか | 03:29 | 表 7(点検で直した所) | 満たす |
| S12 | FileCopyEngine は全体を取り込む | 03:37 | 表 1 の 2、表 3 copy | 満たす |
| S13 | ネットワークボリュームは主に SMB のこと | 03:37 | 表 1 の 5 | 満たす |
| S14 | ゴミ箱の扱いも取り込む | 03:38 | 表 1 の 2、表 3 trash・moveToTrash・restoreFromTrash・hasTrash | 満たす |
| S15 | リネーム・フォルダの作成なども。ファイル操作でなく、ファイルシステムに関する操作の全般 | 03:39 | 表 1 の 1、表 3 rename・createFolder・setInfo・拡張属性・見張り | 満たす |
| S16 | ビューアの読み込み・ファイルブラウザの操作・サイドパネルの表示・インポート/エクスポートが部品を通る。Undo/Redo はどうなるか | 03:46 | 表 1 の 1(全部通る)、表 1 の 4(取り消しの登録は機能のまま。材料は FileItems の受領書) | 満たす |
| S17 | 計画の作り方をメモリと CLAUDE.md から引き継ぐ | 03:48 | make-plan.py の 7 表、--check | 満たす |
| S18 | 計画がメモリと CLAUDE.md に違反しない | 03:51 | この一覧の 3・4 | 直した(F8) |
| S19 | メインスレッドではファイルシステムへアクセスしない。例外は起動直後に画面を出すのに要るものだけ(Q41) | 03:55 | 表 1 の 6、表 2 の 2〜7、表 7 | 直した(F3・F17・F18・F19) |
| S20 | 統一で振る舞いが変わること自体は仕方ない。ただし本当に互換性を最大にする処理に揃えたか点検する | 04:01 | 表 4、表 2 | 満たす |
| S21 | 機能が相手が何者かを知らないと成立しない形にしない(引数は意味だけ) | 04:11 | 表 1 の 7、表 3 | 直した(F1・F2・F6・F7・F11・F20) |
| S22 | 1 つ直すたびにほかの要求を忘れない。要求と決まりを一覧にして、案が全部に適うか点検する | 04:16 | この一覧(計画を直すたびに全行を当て直す) | 満たす(この点検) |

## 2. 依頼者の要求の台帳(.claude/requirements.md)

| 番号 | 要点 | 今の計画で満たす所 | 判定 |
|---|---|---|---|
| Q01 | 既存を確かめてから | plan.touch.tsv、表 2「main」と仕様の行 | 満たす |
| Q02 | 共通化で前より複雑・高コストにしない | 表 2 の 1(増えたら止めて伺う) | 満たす |
| Q03 | 機能ごとにパスを管理しない | 同定は `Services/Identity/` のまま。窓口はパスを記録しない | 満たす |
| Q04 | 窓口は抽象化し、機能ごとの口は禁止 | 表 3 | 満たす |
| Q05 | 機能境界を守る。UI への見せ方は機能 | 表 1 の 2・4(アラート・失敗の文言・エイリアスの名前は機能に残す) | 直した(F13・F14) |
| Q06 | 汎用の仕組みに | 表 3(操作の種類で並ぶ) | 満たす |
| Q07 | 同じ目的は統一し、互換を最大に | 表 4 | 満たす |
| Q08 | できたことができなくならない | 表 4「残る差」、表 2 | 満たす |
| Q09 | まれな場面で複雑にしない | 新しい型は、どれも今の分かれた扱いを 1 つに置き換えるもの(Reach・Urgency・TemporaryKind・WorkFolder・WatchPosition・BookmarkProblem・ItemProblem)。新しい状態は、ボリュームの表示名の写し(表 2 の 4 ―― メインで読まないために要る)と、名前の編集の答えの後の確かめ直し(表 2 の 3 ―― 今の条件をもう一度見るだけ)。まれな場面のための分岐は無い | 満たす(前の判定「2 つだけ」は誤りで、書き直した) |
| Q10 | まれな場面は安全側で尋ねる | 表 2 の 10(違えば止めて伺う) | 満たす |
| Q11 | 起きうる異常を放置しない | 表 7 | 満たす |
| Q12 | 失敗で DB を壊さない | ストアの前の 3 手順は今のまま | 満たす |
| Q13 | 無言で消さない | 消すのは窓口自身の一時の場所の書きかけだけ(temporaryFile の forPlacing) | 満たす |
| Q14 | リスクの多い組み合わせは対象外も | 表 7 の範囲外 | 満たす |
| Q15 | macOS の作法を調べる | ゴミ箱(recycle)・RENAME_EXCL・FSEvents は今の実測のまま | 満たす |
| Q16 | 要件に対してミニマル | --count・--consumed | 実装で |
| Q17 | 可読性・保守性・拡張性・速度・堅牢性・単純性 | 表 1 の 10、表 2 の 1 | 満たす |
| Q18 | ブロックする I/O をメインから外す | 表 1 の 6 | 直した(F3) |
| Q19 | 保存の形式の根拠 | 形式は変えない | 該当なし |
| Q20 | ハング・リーク | withDeadline、取っ手は閉包の外へ出せない、AccessScope は解放で閉じる、FolderWatch は解放で止まる | 満たす |
| Q21 | 誤った既存実装の上に積まない | 表 7 | 満たす |
| Q22 | 先送りしない。後へ回すなら目処の根拠 | 表 7 の先送り 3 行(コンパイラの一覧・Reach の数え・表 2 の 10)に目処の根拠 | 直した(F22。前の判定「先送りなし」は誤り) |
| Q23 | 根拠は事実 | 表 7「根拠(事実)」、この点検もソースを読んで確かめた | 満たす |
| Q24 | 触る所は台帳から | plan.touch.tsv | 満たす |
| Q25 | 台帳の漏れは原因を | 表 7 の台帳の漏れ | 満たす |
| Q26 | テストは CI で、部品にテストの口 | 表 6(取り外しだけは CI で付け外しできないので実機、表 7) | 直した(F23) |
| Q27 | 軸を混同しない | 表 2「影響先」 | 満たす |
| Q28 | 機能 OFF で固有の処理は止まる | 窓口は機能固有の処理を持たない。見張り・ボリュームの知らせは共通 | 満たす |
| Q29 | 部品は UI も含めて共通に | ファイルシステムの窓口に UI は無い(尋ね方は機能) | 該当なし |
| Q30 | 古い記述をコメントに残さない | 実装の差分で消す | 実装で |
| Q31 | 変更が出る画面を全部見る | 表 2「出る場所」、表 6 | 満たす |
| Q32 | 固定の遅延に頼らない | ゴミ箱の期限・handOff の遅延は今の根拠のまま | 満たす |
| Q33 | 依頼の範囲を逸脱しない | 表 1 の 11、表 7 | 満たす |
| Q34 | 状態を切り分ける | ItemProblem は事実だけ、判定は ItemStatus | 満たす |
| Q35 | 数千冊で 1 冊ずつの操作を求めない | 利用者の操作は増えない | 満たす |
| Q36 | 蔵書の名前を出さない | 計画・この一覧に実名なし。check-private-terms.sh | 実装で |
| Q37 | 保存先の載せ替えは窓口の中で | 該当なし | 該当なし |
| Q38 | 書き込みの可否は 1 か所 | 文書の窓口のまま(Recording) | 満たす |
| Q39 | S09 と同じ | | 直した(F4) |
| Q40 | S10 と同じ | 表 7 の VolumeLocation は例外ではない書き方に | 直した(F1・F2・F21) |
| Q41 | S19 と同じ | 同期に触るメソッドはすべて取っ手を受け取る。受け取れない読み手は Debug で止める | 直した(F3・F17・F18・F19) |
| Q42 | S21(この点検で台帳に足した) | 表 1 の 7、表 3 | 直した(F20) |
| P01 | 段は量を数えて決め、切り刻まない | 表 1 の 9 | 直した(F9 ―― 台帳の文を 12-17 の訂正に合わせた) |
| P02 | 不安定なものを main に入れない | 段ごとに全体のテスト | 満たす |
| P03・P09 | 指示を総点検し、毎回保証する | この一覧、台帳の P26 | 直した(F10) |
| P04 | 自分で点検してから出す | --check、この点検、レビュー役 | 満たす |
| P05 | 自分が間違えている前提で | この点検 | 満たす |
| P06 | 点検の手間を重さに合わせる | 7 表とこの一覧だけ | 満たす |
| P07・P25 | 台帳・文書だけで CI を流さない。CI に文書の検査を置かない | 台帳の検査は手元の local.sh(表 1 の 8) | 満たす |
| P08 | 一回で収束させる | 全行の当て直し | 満たす |
| P10 | 計画は表と箇条書き | 計画の形 | 満たす |
| P11 | 目的と手段を逆転させない | 表 1 の 1 | 満たす |
| P12 | 複雑な案は前提を疑う | 表 2 の 1 | 満たす |
| P13 | 実装の問題か仕様の問題か | 表 2 | 満たす |
| P14 | レビューが収束しない実装をしない | 段ごと、口と呼び出し元を同じ段で | 満たす |
| P15 | 議論は 1 項目ずつ、画面に書く | 返答の決まり | 実装で |
| P16・P24 | 実機は GUI だけ、声かけ、道具を揃えて | 表 6(実機は表 2 の 2 の目視だけ) | 満たす |
| P17 | 依頼した作業を否定する決まりを作らない | 該当なし | 満たす |
| P18 | 途中で止めない。止まるのは依頼者が決めることだけ | 表 2 に無い差のときだけ止める | 満たす |
| P19 | CHANGELOG は利用者に見える差 | 指示があるときだけ | 実装で |
| P20 | 着手前に CLAUDE.md・メモ・台帳を読む | この一覧 | 満たす |
| P21 | エージェントには機械的な作業だけ。照合はレビュー役 | 報告の前に spec-conformance-reviewer | 満たす |
| P22 | 作り直すコードをブランチに残さない | アプリのコードはまだ変えていない | 満たす |
| P23 | 指摘は振り分けてから直す | .review.md | 満たす |

## 3. CLAUDE.md の決まり

| 番号 | 決まり | 今の計画で満たす所 | 判定 |
|---|---|---|---|
| C01 | 既定のアクタは MainActor。外で使うものは nonisolated | 表 3(FileSystem・FileAccess は nonisolated、FileItems は actor) | 満たす |
| C02 | ブロックするファイル I/O は FileIO を通し、Task.detached やメインで同期にしない | 表 1 の 6(FileSystem.run に替え、CLAUDE.md の 1 行を段 6 で直す) | 満たす |
| C03 | 保存データの行は Records、コンテナのファイルは DocumentFolder | 表 1 の 4(どちらも窓口のまま。DocumentFolder は FileAccess を呼ぶ) | 満たす |
| C04 | 蔵書の名前を書かない | Q36 | 実装で |
| C05 | 機能が個別にパスを管理しない。記録は 1 つ | Q03 | 満たす |
| C06 | 共通化は抽象化された窓口とセット。窓口の口を増やして次の機能が知ることを増やさない | 表 3、表 2 の 1 | 満たす |
| C07 | エージェントには機械的な作業だけ | P21 | 満たす |
| C08 | 収束しないレビューの実装をしない。新しい振る舞い・状態を足さない | P14、Q09 | 満たす |
| C09 | 計画は make-plan.py の雛形、--check・--consumed・--count | --check 通過。--consumed・--count は実装の後 | 満たす |
| C10 | requirements.md に新しい要求を足す | Q42・P26 を足した | 直した(F10) |
| C11 | 触る所は台帳から(scripts/ledger/local.sh) | plan.touch.tsv | 満たす |
| C12 | 出す前に before-proposing の問いと「過去の誤り × この案」の表 | 返答に載せる | 満たす |
| C13 | 合意を取るのは表 1・表 2 だけ | 返答の問いは表 1・表 2 | 満たす |
| C14 | 保存データの読み書きの回数・メインで走る量を変える差分は前後を測ってコミットメッセージへ | 表 1 の 10 | 直した(F8) |
| C15 | README・MANUAL・CHANGELOG・コミット・タグは指示があるときだけ | 計画は docs/ だけを直す(段 6) | 満たす |
| C16 | docs/ は設計の変更と一緒に直す | 表 1 の 9 の段 6 | 満たす |
| C17 | 台帳の同定の 2 表(identity-dispositions・record-owners) | 表 1 の 8 | 満たす |
| C18 | Japanese のコメントを消さずに直す | 実装で | 実装で |
| C19 | AppKit/SwiftUI の不具合を疑ったら先に検索 | 該当なし | 該当なし |

## 4. メモの決まり(この作業に掛かるもの)

| メモ | 決まり | 今の計画で満たす所 | 判定 |
|---|---|---|---|
| before-proposing | 6 つの問い | 返答に表 | 満たす |
| commonization-rules | 記録は 1 つ・窓口とセット・前より単純に・見える振る舞いを変えない・収束しない実装をしない | 表 2 の 1、表 3 | 満たす |
| no-per-feature-path-management | パス・同定・判定・追従は共通の手順 | 同定は Identity のまま。volumeIdentifier も同定の表の処置の対象 | 満たす |
| no-more-stage-splitting | 段を足さない。段の数は量を数えてから | 表 1 の 9 | 満たす |
| process-cost-proportional-to-work | 点検の周回を重さに合わせ、2 回を超えそうなら尋ねる | 照合役は計画に 2 回(全行の点検の後・関数ごとの割り当ての後)。3 回目は回さず、依頼者に出す | 満たす |
| design-for-realistic-use-not-rare-cases | レアケースの状態・分岐を足さない | Q09 | 満たす |
| main-thread-cost-check-per-function | 関数ごとにスレッド・I/O を確かめる | 表 1 の 6(取っ手でコンパイラが止める) | 直した(F3) |
| db-abstraction-scope-all-persistence | 機能には値の型と関数だけ | 表 3(意味の値の型) | 満たす |
| feature-off-stops-feature-specific-work | OFF で固有の処理は止まる | Q28 | 満たす |
| verify-in-ci-real-device-only-for-gui | 検証は CI、実機は GUI だけ | 表 6 | 満たす |
| real-device-test-notice-only-for-unlock・announce-before-driving-real-app | 実機の前に一言 | 表 7(表 2 の 2 の目視は事前に声かけ) | 満たす |
| verify-file-browser-on-disposable-volume | 実機は使い捨てボリュームの合成名で | 表 7 | 満たす |
| run-tests-signed-locally・launch-work-runs-in-test-host | テストは署名つきで主のリポジトリ。起動の処理はテストホストでも走る | 表 2 の 6・7 を移すとき isRunningTests の止め方を今のまま | 実装で |
| st-dev-changes-with-mount-order | ボリュームの同定は UUID | volumeIdentifier は今の値のまま | 満たす |
| foundation-standardizedfileurl-private-prefix | /private は実在依存 | 表 7(同定の処置のまま) | 満たす |
| sevenzip-access-pattern-rules | ソリッド 7z の読む順を変えない | 書庫の読み方は機能のまま。openForReading は今の読み込み層を吸収するだけ | 満たす |
| network-volume-simulation-harness | 模擬の dylib で測る | 表 6(表 2 の 9 のテストに今の NetworkVolumeReadingTests の模擬) | 満たす |
| fsevents-measured-findings-qoolibrary | FSEventStreamCreate は 30 秒止まりうる | 表 3 watch(作るのは async のまま。ボリュームを問わず張る ―― 自動登録フォルダの今の形、表 2 の 13) | 直した(F34) |
| macos-trash-and-rename-on-fresh-volumes・copyfile-and-removeitem-measured-facts | trashDirectory は失敗するが recycle は通る。RENAME_EXCL の ENOTSUP。copyfile の失敗 | 表 3 trash・move・copy は今の手順のまま | 満たす |
| terminate-later-hangs-in-main-queue-job | 終了前の仕事はメイン外の Task + セマフォで上限付き | 表 2 の 7 | 満たす |
| restore-after-migration-loses-data | 移行のファイルを控える | 表 2 の 6 の移行は今の手順のまま場所だけ移す | 満たす |
| git-actions-need-explicit-instruction・commit-message-summary-line | コミットは指示で。要約行から | 実装で | 実装で |
| reply-in-japanese・questions-must-be-shown-in-chat・one-topic-at-a-time-in-discussions | 日本語・問いは画面に全文・1 項目ずつ | 返答 | 満たす |
| review-findings-triage-gate | 振り分けの表を docs に書いてから直す | .review.md | 満たす |
| remove-rejected-code-from-branch | 捨てるコードを残さない | アプリのコードは未変更 | 満たす |

## 5. 直したこと(この点検、2026-12-17)

| 番号 | 当たった要求 | 前の計画 | 直した形 |
|---|---|---|---|
| F1 | S10・S21(Q40) | `ListOptions.includesAppleDouble` ―― ファイルの形式の名前を機能に見せていた | `includesSystemCompanions`(ディスクにあるとおりに数える、の意味) |
| F2 | S10・S21(Q40) | `FolderWatch.watch(startingAt: FSEventStreamEventId?)`。機能(AutoRenameService)が `FSEventsGetCurrentEventId()` を直に呼ぶ | 中身を見せない `WatchPosition` と `currentWatchPosition()` |
| F3 | S19(Q41)・main-thread-cost-check-per-function | 項目へ触る問い合わせ(`removalRefusal`・`isLocked`・`containsLockedItem`・`isMergeableFolder`・`itemExists` など)を `static` のまま残していた ―― どこからでも呼べ、コンパイラがメインからの呼び出しを止めない | `FileAccess` のメソッドにする。パスとマウントの表だけで決まる 3 つは static のまま。今の呼び出しはどれも FileIO の中(読んで確かめた)なので見える差は無い |
| F4 | S09(Q39) | `run` の `Reach` を「所ごとに今の選び方を写す」 | 閉包が何に触るかで決める |
| F5 | (表の整合) | 表 4 に古い名前 `besideDestination` | `forPlacing` |
| F6 | S21 | setInfo の `followingLinks` を「今の所ごと」 | 「項目そのものかリンクの先か」の意味 |
| F7 | S21 | `ItemProblem.other(errno:)` ―― 機能が errno で分けられた | `other(message:)` |
| F8 | S18・C14 | 計測が表 2 の 2 と一覧だけ | 段 1 の実行の場・表 2 の 2〜7・起動・表 2 の 9 を足した |
| F9 | P01 | 台帳の P01「段の表を作らない」が 12-17 の訂正と合っていない | 台帳の文を直した |
| F10 | S22・P03・C10 | S21・S22 が台帳に無い | 台帳に Q42・P26 を足した。作業ごとの要件の表からこの一覧を指す |
| F11 | S21 | `openForReading(fetchesRestInBackground:)` ―― 取り寄せの仕組みの名前 | `expectsToReadAll`(読み進める見込み) |
| F12 | 表 1 の 8 と frameworkURL の食い違い(照合役 1) | 検査が枠組みへ URL を渡す機能を必ず落とす形だった | 同じ関数の中で `frameworkURL` を呼んでいれば通す |
| F13 | S04・Q05(照合役 3・23) | 起動時の戻しのアラート、失敗の文言、エイリアスの名前の決め方まで吸収に入れていた | 戻す手順と値の型だけ吸収。アラート・文言・名前の決め方は機能に残す |
| F14 | 表 1 の 4・8(照合役 2・4) | 書庫の形式の部品・ストアのファイル・Debug の制御口の作る・消すの行き場が無かった | 許す場所を 2 つの窓口のフォルダ(FileSystem・Persistence)にし、ほかは `WorkFolder`・`TemporaryFile` の中に閉じた口だけ |
| F15 | 表どうし(照合役 5・8・9) | FileSystem の説明・表 5 の WatchOptions・数(onMainThread 9、4 関数) | 説明を直し、WatchOptions を外し、数を 8 か所・2 関数と 3 か所に揃えた |
| F16 | C16(照合役 7) | 段 6 で直す文書が表 2 の仕様の行と合っていなかった | docs/04・06・08 と rules 3 つを足した |
| F17 | Q41(照合役 10) | `containsMountPoint(_ item:)` は親のリンクを読むのに static のまま | 取っ手のメソッドへ |
| F18 | Q41(照合役 11) | `watchFile` が static | 取っ手のメソッドへ |
| F19 | Q41(照合役 12・13) | 取っ手から返る値のメソッドと枠組みの読みが閉包の外で呼べた | 返る値のメソッドも取っ手を受け取る。受け取れない読み手と枠組みは Debug で止め、表 7 に限界を書いた |
| F20 | Q40・Q42(照合役 14・15・16・17) | `allowsCloning`・`BookmarkScope`・`DispatchQoS`・「複製できるか」 | クローンはテストの口へ、`BookmarkUse`(意味)、`Urgency`(意味)、複製できるかは窓口の中だけ |
| F21 | Q40(照合役 21) | 表 7 が VolumeLocation を「Q40 の例外」と書いていた | 種類ではなく画面の区分なので Q40 に反しない、と書き直した |
| F22 | Q22(照合役 18) | 実装の時に調べることを先送りとして書いていなかった | 表 7 に先送り 3 行と目処 |
| F23 | Q26(照合役 22) | 付け外しのテストを CI としていたが、テストのホストは付けられない | 知らせは差し替えの口で CI、取り外しは実機(表 7) |

| F24 | 照合役 2 回目 a | 表 2 の 14 と表紙の書き出しの書きかけを宛先の隣に置くと、保存パネルで選んだファイル 1 つの許可ではサンドボックスが断る見込み | 置き場を許可の形で窓口が決める(置き換え用のフォルダ)。表 2 の 13(表紙の置き場を変える)を外し、14 を直した。実際に断るかは段 5 で確かめる(表 7)**実機で確かめた(2026-12-18、Debug 版・使い捨てボリュームの合成名の本、ビューアの「このページを書き出す…」、「/」の許可を一時的に外して保存パネルの許可だけにした): 宛先の隣への作成はサンドボックスが断り(`deny(1) file-write-create …/.qooViewer-export-<UUID>.png`)、置き換え用のフォルダ(ボリュームの `.TemporaryItems`、保存と同じ時刻に作られた)へ回って、元と同じバイト列のファイルが宛先に置かれた。見込みどおり。** |
| F25 | 照合役 2 回目 b | Debug の制御口の取り決めた場所を一時の場所では指せない | 意味で名付けた口 `agreedFolder(at:)`(表 7) |
| F26 | 照合役 2 回目 c | `ItemProblem` に EDQUOT・EROFS・ENAMETOOLONG・EFBIG・ENOTEMPTY・EBUSY が無い(失敗の文言 `PosixFailure.reason` が分けている。grep が FileOperationTypes を外していた) | readOnlyVolume・nameTooLong・tooLarge・inUse を足し、EDQUOT は noSpace へ |
| F27 | 照合役 2 回目 d | `FileItems` の行は書いてよい場所を Documents.swift だけ、表 1 の 8 は `Services/Persistence/` と食い違う | `Services/Persistence/` に揃えた(`RecordStoreFiles` を含む) |
| F28 | 照合役 2 回目 e | 保存データの窓口が任意の場所へ書く口が無い | `WriteTarget.anyPlace(URL)` を足し、使えるのは窓口の中と保存データの窓口だけ(表 1 の 8 で止める) |
| F29 | 照合役 2 回目 f | `frameworkURL(writing: true)` で機能がどこへでも書ける | `frameworkURL(writingTo: WriteTarget)` に分け、書き先を一時の場所と作業フォルダに |
| F30 | 照合役 2 回目 g | `watchFile` は実はフォルダ inbox を見張っている | `watchForWrites` へ改名(1 つの項目) |
| F31 | 照合役 2 回目 h | 「どの口も ItemProblem」は誤り(`BookmarkProblem`・項目の URL を持つ `FileOperationError` がある) | 取っ手の口は ItemProblem、`FileItems` は理由に ItemProblem を持つ FileOperationError、ブックマークは BookmarkProblem と書き分けた |
| F32 | 照合役 2 回目 i | `nameOnDisk` は同定の材料なのに同定の処置の対象に無い | 表 1 の 8 の材料に `nameOnDisk`・`bookmarkRecordedPath` を足した |
| F33 | 照合役 2 回目 j | 表示名の出どころが `volumeDetails` と `VolumeInfo.name` の 2 つ。mapping #12・#268 は取っ手のメソッドを指していた | 表示名は `VolumeInfo.name` だけ。#12・#268 を直した |
| F34 | 照合役 2 回目 k | 「止まりうるボリュームは見張らない」は自動登録フォルダの今の振る舞い(ネットワークも見張る)を変えるのに表 2 に無い | 見張りはボリュームを問わず張る(自動登録フォルダの形)に揃え、ファイルブラウザの差を表 2 の 13 に |

## 6. 関数ごとの割り当て(2026-12-17、依頼者「OPT キーで…細かい検討本当にできている？」への答えとして、依頼者の了承「よい」で実施)

- 対象: 台帳(247da6e3 を手元で組んだもの)で、層 FS・VOL・TRASH の操作(パスの文字列の組み立てだけのものを除く)を持つアプリの関数のうち、吸収する部品の外の 287 関数。全部の該当行を読んで割り当てた。結果は fs-commonization-plan-2026-12-17.mapping.tsv(1 関数 1 行: 今の操作・窓口の口・判定・理由)。
- 吸収する部品(FileOperationService など 95 関数)は窓口の中へそのまま移すので、外から呼ばれている口(MountTable・TrashAvailability・FileOperationPreflight・TemporaryFileStore・TemporaryCopyRegistry・DatalessFiles・NetworkVolumeReading・BookmarkResolution・ArchiveExtractor/ZipCompressor からの FileOperationService の口)を別に grep で全部拾って割り当てた。
- 判定: 組める 222・対象外 11(ファイルシステムに触らない)・抜け 54 関数(下の G1〜G20。G5 は組めた)。抜けはすべて表 3 をまとめて直して塞いだ(1 件ずつの継ぎ当てにしない)。

| 番号 | 抜け | 当たった所 | 直した形(表 3) | 見える差 |
|---|---|---|---|---|
| G1 | ゴミ箱の有無を、ファイルブラウザとファイル操作が別々の差し替え口で問い合わせる | FileBrowserOperations.swift:49・446・935、FileOperationService.swift:300・860・937 | `FileItems.canTrash`(差し替え口は FileItems の 1 つ)。`hasTrash` は窓口の中だけ | 無し |
| G2 | 権限の設定では書けるのにサンドボックスが断るか | mapping #232・#235 | `ItemInfo.permissionsAllowWriting` | 無し |
| G3 | 同じボリュームか(ドラッグ&ドロップ)、判定の控えにボリュームの表 | FileBrowserDragAndDrop.swift:120–180、FileDropPlan.swift:46–58 | `VolumeTable`(Equatable の値)と `areOnSameVolume` | 無し |
| G4 | ボリュームの表の口(isOnAnUnmountedVolume 28・isMounted 4 など)と、1 回の走査で同じ表を使い回す形。パスの文字列の関数 78 か所 | grep | `VolumeTable` のメソッド。文字列の関数は同定の窓口の `PlaceKey` へ(答えは今と同じ) | 無し |
| G5 | 重ならない名前を探すための名前の一覧 | mapping #233・#234 | `list` で組める(抜けではなかった) | 無し |
| G6 | 起動ボリュームの表示名をウインドウのタイトルのために読む | mapping #12 | 表 2 の 4 の出る場所に足した | 表 2 の 4 |
| G7 | 中へ入れるか(access の X_OK) | mapping #17 | `ItemInfo.isTraversable` | 無し |
| G8 | 画像の保存・保存データと規則の書き出しが、選んだ場所へ直に書く。書く口に置き場の決まりが無かった | mapping #124・#125・#132・#273(#7 は Debug の制御口の例外へ) | `write`・`openForWriting` の書き先を一時の場所と作業フォルダに限り、利用者の場所へは `place`。書きかけの置き場は許可の形で窓口が決める(選んだファイル 1 つの許可なら置き換え用のフォルダ)。表 1 の 8 の検査に「書く」を足した | 表 2 の 14 |
| G9 | Finder と同じ大きさ・種類の説明・追加日・ディスク上の綴り | mapping #39・#55・#57・#64・#66・#69・#112・#187・#189・#283 | `ItemInfo` に `totalSize`・`typeDescription`・`added`・`nameOnDisk` | 無し |
| G10 | 機能が errno・NSError の番号で失敗を分ける | mapping #65・#71・#76・#96・#106 と grep(機能が分けている番号の全部) | どの口も `throws(ItemProblem)`。`ItemProblem` に exists・noSpace・tooManyLinks・invalid・ioError を足した | 無し |
| G11 | AVFoundation・QuickLook は開いた後に自分のスレッドで読む(「閉包の中だけ」が成り立たない) | mapping #86〜#92 | 決まりを「メインで読ませない」に直した | 無し |
| G12 | 書庫の取り出し・圧縮の部品が、出来たものを利用者のフォルダへ自分で置き、名前も決める | mapping #94・#95・#98・#101・#108、ArchiveExtractor.swift:123・262・285、ZipCompressor.swift:182 | 書庫の部品は `WorkFolder` の中だけ。置くのは `FileItems`、名前の決め方は機能が閉包で渡す | 無し |
| G14 | 保存データの使用量の画面が、一時の場所の中を自分で数え、古い残りを自分で判定する | mapping #178・#179、StorageUsageScanner.swift:157・386 | `temporaryUsage()` | 無し |
| G16 | ブックマークに記録されたパスを解かずに読む | mapping #245 | `bookmarkRecordedPath` | 無し |
| G17 | マウントの知らせの購読 15 か所に、1 人しか読めない AsyncStream で配る形だった | mapping #1 ほか 14 | `volumeChanges()` は購読者ごとに新しい流れ | 無し |
| G18 | 一時の写しかのパスの判定と、起動の後の一時の場所の片付けのきっかけ | MangaBook.swift:164、QooViewerApp.swift:2696 | `isTemporaryItem`・`prepareAtLaunch` | 無し |
| G19 | 書き込めるフォルダかの下調べを、ファイルブラウザが貼り付けの淡色に使う | FileBrowserState.swift:1081 | `FileAccess.canWrite(into:)` | 無し |
| G20 | 窓どうしで分け合う一時の写しを、パスで数えて消す | mapping #201、AppState.swift:1140〜1186 | `TemporaryFile` を参照の型にし、持ち主がいなくなったら窓口が消す | 無し |
