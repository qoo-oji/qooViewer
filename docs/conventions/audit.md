# 点検規約(AUD)

この規約は、push の前の点検(docs/development-flow.md の段階 6・7)と、git・リリースの操作、会話での振る舞いに掛かる。
関門は 2 つ。`機械:commit.*` のうち、メッセージ・オプション・stage・check-all・検査のスクリプトは `git commit` のたびに、点検結果の規則(AUD-4〜10・52)は
コードの変更を含む `git push` のたびに、`~/.claude/hooks/qoo_flow.py pre` が確かめる。`機械:bash.*`・`hook.*` は Bash のたびに確かめる(関門は「編集」)。
**点検は段ごとに 1 回**(2026-12-13、依頼者:「実際にコードを生成・検証するコストよりも、点検のコストのほうが高い」): push する分(origin/main との分かれ目から HEAD まで)に
コードの変更があるときだけ、差分に当たる `表` の規則(`行為` を除く)を、規則の行を頼みに埋め込んで 1 人の点検者に判定させる。文書だけの push とコミットは点検しない。
直した後は、前に違反だった規則と、前の点検の後の差分に当たる規則だけを、その差分だけで点検し直し、ほかの判定は引き継ぐ(`qoo_flow.py brief range --recheck`)。
`行為` の付いた規則は会話や実機での行為で、差分からは判定できず後から取り消せないので、差分の点検には入れない。違反に気づいたら(依頼者の指摘・自分で気づいた)
`docs/plans/incidents/` に記録し、機械で止められるものは関門へ移していく。規則の結果を依頼者に確かめさせない。言葉と出典の記号は調査規約と同じ。

## コミットの関門

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| AUD-1 | `git commit` は、依頼者の最新の発言にコミットの指示があるときだけ行う。 | コミット | 機械:commit.user-instruction |  | 都度の明示の指示(CLAUDE.md・メモリ)。R359、C:830-831、M/git-actions-need-explicit-instruction:8-9,18 |
| AUD-2 | コミットメッセージは英語の要約の 1 行・空行・箇条書きの順にし、Co-Authored-By の行を付ける(箇条書きから始めない)。 | コミット | 機械:commit.message-format |  | 箇条書きだけで始めて指摘された。R366、C:948-950、M/commit-message-summary-line:11,21-22 |
| AUD-3 | 試作の作業ツリー(`.claude/worktrees/`)ではコミットしない。 | コミット | 機械:commit.not-in-worktree |  | 試作は捨てる。docs/development-flow.md §2(段階 2) |
| AUD-4 | コードの変更を含む push の前に、push する分の差分の指紋に結びついた点検結果を置く(コミットごとには求めない)。 | コミット | 機械:commit.audit-present |  | docs/development-flow.md §2(段階 6・7) |
| AUD-5 | 点検は今の版の規約で行い、規約が変わったら点検し直す。 | コミット | 機械:commit.audit-conventions |  | docs/development-flow.md §7 |
| AUD-6 | 点検結果は、点検したエージェントが最後の発言(SubagentHandback の本文を含む)に出した JSON を、`qoo_flow.py audit --agent <ID>` で関門に受け取らせたものだけを使い、自分で書かない・書き換えない(関門の状態は関門だけが書く)。 | コミット | 機械:commit.audit-from-auditor |  | 要約をそのまま受け取った。点検結果のファイルを手で書けた(2026-12-09 の独立の点検)。docs/development-flow.md §1・§5・§7 |
| AUD-7 | 点検は、関門が規則の行を埋め込んだ頼みの文を受け取った別のエージェントが、差分(頼みの文の `git diff …` を実行して)を自分で全部読んで行う。規約のファイルの全部と会話の抜き書きは読ませない(判定する行は頼みの文にある)。点検者は 1 人を基本にし、同じ番号を判定し直してもよいが、違反の数は全部を足し、結果は悪い方を採る。直した後の点検し直しは `qoo_flow.py brief range --recheck`(前に違反だった規則と、前の点検の後の差分に当たる規則だけを、その差分だけで)。 | コミット | 機械:commit.auditor-read-inputs |  | 1 つの差分に当たる表の規則が百を超え、1 人では読み切れない。会話の記録の全部(20 MB)は読めない(2026-12-09 の独立の点検)。関門は Read の範囲を足し合わせて全行を読んだかを確かめる。docs/development-flow.md §5・§7 |
| AUD-8 | 違反が 1 件でもある点検結果では push せず、直してから点検し直す。 | コミット | 機械:commit.no-violations |  | docs/development-flow.md §2(段階 6) |
| AUD-9 | 点検結果には、差分に当たる `表` の規則(`行為` を除く)すべてに、「守れている」と file:line、または「該当しない」と理由を書く。 | コミット | 機械:commit.results-table |  | 拾い読みの指摘ゼロで終えない。docs/development-flow.md §2(段階 6)、M/review-loop-root-causes:11,28-31 |
| AUD-10 | push する分の、文書以外の各ファイルを、合意した計画の要件の番号(R…)に対応づける。 | コミット | 機械:commit.requirements-mapped |  | 目的の外の変更が混ざった。R327、C:825-827、docs/development-flow.md §2(段階 6) |
| AUD-11 | コミットの前に `scripts/ci/check-all.sh` を通す。 | コミット | 機械:commit.check-all |  | CI と同じ検査。R365、C:104-105、M/ci-plan-decisions:16-17 |
| AUD-12 | 「検査」の関門の規則のスクリプトは、1 つずつ通す。 | コミット | 機械:commit.inspection-scripts |  | check-all.sh が失敗を拾い損ねても止まるように。docs/development-flow.md §7 |
| AUD-13 | 点検結果に、可読性・保守性・拡張性・速度・堅牢性・単純性の 6 軸で前の実装と比べた根拠を書き、前より悪い軸には、それを受け入れた計画の行(点検を通った要件・設計の行)を書く(依頼者に品質の判断を求めない ―― AUD-48)。 | コミット | 表 |  | 「重視するのは可読性・保守性・拡張性・速度・堅牢性・単純性」(会話 2026-12-08T13:41)。R329、M/commonization-rules:42、docs/development-flow.md §2(段階 6) |
| AUD-14 | 段の結果の数(行・型・状態・公開の口・決まり。数え方は PLN-6)が計画の見積もりより増えたら、その点検結果を違反とし、計画を直して合意の関門を通し直す。 | コミット | 表 |  | 前より複雑になったら意味がない。人に判断を投げずに関門で止める形にした。R326、C:821-822、M/commonization-rules:66-67 |
| AUD-15 | 点検の最初の問いを「この差分は目的に効くか・目的の外の変更が混ざっていないか」とし、その答えを点検結果に書く。 | コミット | 表 |  | 「すべての変更に対し、本当の目的に沿ったものなのかを棚卸しして」(会話 2026-12-08T11:59)。R356、M/goal-means-inversion:25、M/review-loop-root-causes:33 |
| AUD-52 | 点検者には、関門が作った頼みの文(`qoo_flow.py brief`)をそのまま渡し、要約・結論・補足を足さない。 | コミット | 機械:commit.brief-from-gate |  | 要約を渡すと、点検者が作業者の仮説を確かめるだけになる(docs/development-flow.md §5)。頼みの文は関門が会話の記録で照合する |
| AUD-53 | コミットは stage した差分だけで行い、`-a`・パスの指定・`--amend`・`--no-verify`・`--allow-empty` を使わない。 | コミット | 機械:commit.no-bypass-options |  | 点検していない中身がコミットに入る。`--no-verify` は禁止語の git hook を飛ばす(2026-12-09 の独立の点検) |
| AUD-54 | コミットの前に、コードの変更をすべて stage する(check-all.sh が、コミットする中身を見るように)。 | コミット | 機械:commit.stage-matches-worktree |  | check-all.sh は作業ツリーで走る(2026-12-09 の独立の点検) |

## git とリリースの操作

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| AUD-16 | リリースのタグ(`vX.YY`、CHANGELOG の `[X.YY]` に合わせる)は、依頼者の最新の発言にその指示があるときだけ作る。 | 編集 | 機械:bash.release-instruction |  | R362、C:831-832,953-954 |
| AUD-17 | リリースの公開(`gh release`)は、docs/02「リリース」の手順の検査(`scripts/release/` のスクリプト)を通した後、版・リリースノート・zip の SHA-256・検査の結果を依頼者に示し、依頼者の公開の指示の後だけ行う(更新はアプリの利用者へ自動で届くので、出すかどうかは依頼者が決める「何を出すか」の決定。検査の合否の判定を依頼者に任せるのではない)。 | 編集 | 機械:bash.release-instruction |  | CLAUDE.md C:154-155(「stop and show the author the version, notes, zip SHA-256 and check results, and publish only after their go-ahead」)。R380 |
| AUD-18 | 強制 push と履歴の書き換え(既に履歴に残っている 1 件の流出を消すためのものを含む)は、依頼者の最新の発言にその指示があるときだけ行う。 | 編集 | 機械:bash.discard-instruction |  | R364・R309、C:805、M/git-actions-need-explicit-instruction:21、M/private-terms-leak-defense:27 |
| AUD-19 | 変更や履歴を捨てる操作(reset --hard・clean -f・restore・checkout -- ・branch -D・stash drop・push --delete)は、依頼者の最新の発言にその指示があるときだけ行う。 | 編集 | 機械:bash.discard-instruction |  | R363・R364、M/git-actions-need-explicit-instruction:19-21 |
| AUD-55 | push は、依頼者の最新の発言にその指示があるときだけ行う。 | 編集 | 機械:bash.push-instruction |  | 通常の push も外に出る操作(M/git-actions-need-explicit-instruction:8-9)。2026-12-09 の独立の点検で、通常の push が関門の外だった |
| AUD-56 | PR の作成・変更・コメントなど GitHub への書き込み(`gh pr`・`gh issue`・書き込みの `gh api`)は、依頼者の最新の発言にその指示があるときだけ行う。 | 編集 | 機械:bash.pr-instruction |  | 外に出る操作。R382 |
| AUD-57 | 作業ツリーの中身を変える git 操作(switch・checkout・merge・rebase・pull・stash の適用など)は、依頼者の最新の発言にその指示があるか、計画で Bash を許した段の中でだけ行う。 | 編集 | 機械:bash.git-instruction |  | git の操作は都度の明示の指示で(M/git-actions-need-explicit-instruction)。`git -C` などの大域のオプションで関門を素通りした(2026-12-09 の独立の点検) |
| AUD-58 | 関門の状態(合意・点検結果・頼みの文・会話の抜き書き)を手で書かない(`qoo_flow.py agree` / `brief` / `audit` だけが書く)。 | 編集 | 機械:edit.protected-state |  | 合意や点検結果のファイルを Write で偽れた(2026-12-09 の独立の点検) |
| AUD-59 | 規約を採った後は、関門のフックと設定を、依頼者の最新の発言にその指示(「関門」「フック」)があるときだけ書き換える。 | 編集 | 機械:edit.gate-files-instruction |  | 関門そのものを書き換えて規則を弱められた(2026-12-09 の独立の点検)。関門をどう強制するかは依頼者が決める流れの形 |
| AUD-20 | 取り消し・巻き戻しを頼まれたら、方法(revert / 履歴から除いて force push など)を挙げて依頼者に選んでもらってから実行する。 | コミット | 表 | 行為 | 履歴の扱いは何を作るかの決定。R363、M/git-actions-need-explicit-instruction:19-20 |
| AUD-21 | README.md・MANUAL.md・CHANGELOG.md は、その変更について依頼者の明示の指示があるときだけ書き換える。 | コミット | 表 | 対象:README.md,MANUAL.md,CHANGELOG.md | R360、C:830-831 |
| AUD-22 | 「ドキュメントを更新」の指示では、CHANGELOG.md の `[Unreleased]`・MANUAL.md・README.md・docs/・必要なら CLAUDE.md を一式見直し、`MARKETING_VERSION` とリリースは含めない。 | コミット | 表 | 対象:README.md,MANUAL.md,CHANGELOG.md,docs/*,CLAUDE.md | docs/ だけで止めた。R361、C:832-834、M/docs-update-means-full-set:8-9,15-17 |
| AUD-23 | リリースのタグを作る前に `scripts/ci/check-all.sh vX.YY` を通す。 | コミット | 表 | 行為 | R365、C:104,831-832 |
| AUD-24 | 会話でコミットメッセージを提案するときは、コードブロックに入れる。 | コミット | 表 | 行為 | R367、C:950、M/commit-message-summary-line:20 |
| AUD-25 | コミットメッセージ・ブランチ名・タグ名・スクリーンショットに、蔵書のフォルダ名・ファイル名(ボリューム名を除く)を書かない。 | コミット | 表 | 行為 | 検査のスクリプトはファイルの中身しか見ない。R303、C:796-798 |
| AUD-26 | 禁止語の検査の git hook(`scripts/dev/install-git-hooks.sh` で入れるもの)を入れた状態でコミットする。 | コミット | 表 |  | 一覧が無いとコミットを拒む仕組み。R306、C:801-802、M/private-terms-leak-defense:25 |
| AUD-27 | 「CI が通ったら〜」の指示では、進む直前に API の status・conclusion を読み、その出力を示してから進み、確かめる前に同じブランチへ push しない。 | コミット | 表 | 行為 | 条件を確かめずに進んだ(2 回)。R376、M/ci-result-read-conclusion-not-pipe-exit:23-25、M/verify-provenance-before-acting:23-24 |
| AUD-28 | ワークフローには Xcode の版を明示し、手元の Xcode を上げたら `build.yml` の `DEVELOPER_DIR` も上げ、テストターゲットに `MARKETING_VERSION` を置かない。 | コミット | 表 | 対象:.github/*,qooViewer.xcodeproj/* | R377、M/ci-plan-decisions:19,26 |
| AUD-29 | 配布の zip は手元で作って署名し、リリースを CI で自動化しない。 | コミット | 表 | 対象:.github/* | R378、C:105-106、M/ci-plan-decisions:23-24 |
| AUD-30 | リリースを任されたら、docs/02「リリース」の 1〜6 をそのとおりに行う。 | コミット | 表 | 行為 | R379、C:153-155 |
| AUD-31 | リリースの zip だけを上げ直したり、appcast.xml を手で編集したりしない。 | コミット | 表 | 行為 | R381、C:156 |
| AUD-32 | Sparkle の版を上げるときは `-packageAuthorizationProvider netrc` で依存を解決する。 | コミット | 表 | 行為 | キーチェーンのダイアログを避ける。R370、M/swiftpm-binary-artifact-keychain-prompt:13 |
| AUD-33 | upstream への PR は、修正 1 件ごとに独立したブランチから分けて出す。 | コミット | 表 | 行為 | メンテナが取捨選択できるように(PR の作成そのものは bash.pr-instruction が依頼者の指示を求める)。R382、M/split-upstream-prs-per-fix:8,13-16、M/stacknest-kit-extensions:40 |
| AUD-34 | 取り返しのつかない・外に出る操作(commit・push・削除・リリース)の直前の確認は単独の呼び出しにし、その出力を引用してから、別の呼び出しで操作する。 | コミット | 表 | 行為 | R442、M/verify-provenance-before-acting:23-24,39-41 |

## 会話での振る舞い

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| AUD-35 | ターンの途中で依頼者の言葉が届いたら、内容を判定せず、次のツールを呼ぶ前に分かっている範囲で答える(「調べます」だけでもよい)。 | コミット | 表 | 行為 | 7 回繰り返した。後の決定(2026-09-13)が前の「追加の指示は手順に組み込んでよい」に勝つ。R432、M/one-measurement-then-report:22-23、M/answer-mid-turn-messages-before-next-tool-call:44-45 |
| AUD-36 | 作業中に見つけた不具合・想定外の事実は、見つけたその返答の中で依頼者に書き、直すのは不具合修正規約の振り分け(FIX-2)を通してからにする。 | コミット | 表 | 行為 | 直してから一括で報告し、判断の機会を奪った。人の判断を待つ形ではなく、記録と関門で扱う形にした。R433、M/answer-mid-turn-messages-before-next-tool-call:29-31 |
| AUD-37 | 依頼者の画面に何かが出た(出たかもしれない)知らせは作業より先に伝え、自分が出したダイアログについて聞かれたら、最初の一文で押すべきボタンを答える。 | コミット | 表 | 行為 | R434、M/answer-mid-turn-messages-before-next-tool-call:55,62-63,69 |
| AUD-38 | ダイアログが出うる実測は、ツールを呼ぶ前のメッセージに「出うるダイアログ → 押すボタン」(クラッシュの報告を含む)を全部書き、1 回の呼び出しで 1 つの試験だけを走らせる。 | コミット | 表 | 行為 | R435、M/dialog-instructions-before-every-run:11-12,16-17、M/announce-crashes-before-running:11-12,16-17 |
| AUD-39 | 依頼者の操作が要るダイアログを出す前は、案内だけの短いメッセージでターンを終え、返事をもらってから出す。 | コミット | 表 | 行為 | R436、M/dialog-instructions-before-every-run:19-21 |
| AUD-40 | 意図して出すダイアログは、予告と押し方を書いてから、コマンドに `QOO_EXPECTED_DIALOG=…` を付けて走らせる(意図しないものは見張りのフックが止める)。 | コミット | 表 | 行為 | R437、M/check-dialog-presence-yourself:11-12,19-24 |
| AUD-41 | 実物のアプリを操作する前に、内容・触るデータ・戻し方を一言伝え、却下されたら同じコマンドを送り直さない。 | コミット | 表 | 行為 | 黙って画面が動くと割り込みに見える。R438、M/announce-before-driving-real-app:11-12,17-19 |
| AUD-42 | 試行のたびに、打つ前に「何が分かっていて・何のために・何が分かれば成功か」、打った後に結果を 1〜3 行書く。 | コミット | 表 | 行為 | R439、M/one-measurement-then-report:20-21 |
| AUD-43 | 「待つ」と書いたらその文でターンを終え、自分のターンの中に現れた通知を根拠にしない。 | コミット | 表 | 行為 | 自分のターン内の通知は自作の偽物だった(3 回)。R440、M/verify-provenance-before-acting:37-38 |
| AUD-44 | 事実として扱うのはその場で自分が実行した結果だけにし、報告では確認済みと未確認を書き分ける。 | コミット | 表 | 行為 | R441、M/verify-provenance-before-acting:11,21,25、M/evidence-before-root-cause-fix:23-24 |
| AUD-45 | 依頼者が言っていない観察を依頼者の報告として扱わず、質問を不具合の報告に読み替えない。 | コミット | 表 | 行為 | R443、M/do-not-attribute-observations-to-user:8,12-13 |
| AUD-46 | 依頼者に判断を求める項目は、中身・選択肢・案・理由を毎回会話の本文に全部書き、ファイルの参照で済ませない。 | コミット | 表 | 行為 | R444、M/questions-must-be-shown-in-chat:11-12,17 |
| AUD-47 | 問いは、対象(どの画面・どのボタン・何冊)を最初の一文で限定し、具体例(登場するもの → 起きる順 → 今 → 望ましい)で説明し、聞き返されたらまず はい / いいえ で答える。 | コミット | 表 | 行為 | R446、M/one-topic-at-a-time-in-discussions:14-16 |
| AUD-60 | 依頼者に判断を求める論点(何を作るか・アプリの利用者に見える振る舞い)は、1 通に 1 つにする。規約の結果や項目の確認は求めない(AUD-48)。 | コミット | 表 | 行為 | R445、M/one-topic-at-a-time-in-discussions:8,13(依頼者 2026-12-06)。2026-12-08T15:46 の「1 件ずつ確認させない」は報告・規約の結果を確かめさせる話で、判断の論点をまとめて出すことを求めたものではない(2026-12-09 の独立の点検で読み直した) |
| AUD-61 | 関門の確かめを避ける書き方(コマンドの置き換え・xargs・find -exec の中の git、git の別名、環境変数で向け先を変える git、スクリプトの中で組み立てたパスへの書き込み、関門の状態や会話の記録の書き換え)で操作しない。関門が読めない形を見つけたら、読める形で書く。 | コミット | 表 | 行為 | 関門は不注意を止める道具で、故意の回避までは読み切れない。2 回目の点検で見つかった回避の形は、一般の形として読める形への書き直しを求める(関門)。それより先の穴を探して足し続けると点検が収束しない(CLAUDE.md「Never build something whose review cannot converge」) |
| AUD-48 | 依頼者に問うのは要件とアプリの利用者に見える振る舞いの変更だけにし、規約の結果や実装の選択を依頼者に確かめさせない。 | コミット | 表 | 行為 | 「報告やらなにやらを１件１件見ていられるほどわたしは暇じゃない」(会話 2026-12-08T15:46)、「その規約の結果を人間にチェックさせるのでは意味がない」(会話 2026-12-08T15:47) |
| AUD-49 | 指示の外のことをしてしまった(指示の無い commit など)と気づいたら、作業を続けずにその場で返答に書く。 | コミット | 表 | 行為 | R447、M/git-actions-need-explicit-instruction:22 |
| AUD-50 | 蔵書の名前を会話に書かない(依頼者が書いたものの引用だけは可)。 | コミット | 表 | 行為 | R304、M/private-terms-leak-defense:3,19、M/window-watch-must-not-log-titles:14 |
| AUD-51 | 禁止語の検査の `--reveal` の出力は手元だけで見て、返答に貼らない。 | コミット | 表 | 行為 | R307、C:802、M/private-terms-leak-defense:23-24 |
