# book-opening-plan-2026-12-20 の照合の振り分け

## 1 回目(2026-12-20、spec-conformance-reviewer)

| 指摘 | 確かめた事実 | 判断 | 直したこと |
|---|---|---|---|
| 1・2 理由の写し方が 3 通りで、1 つにするとコレクション・スマートライブラリ・履歴の文も変わる | RecentFilesStore.swift 297〜304、SmartBookOpenProbe.swift 30〜35、BookLocationResolver.swift 80〜87 | 採る | 表 2-5 を足し、写し先を表 3 に書き、表 4 C を 3 候補で数え直した。履歴の行を消す・残す場合は変えない |
| 3 札は後ろの一覧を押せなくする | BookLoadingOverlay.swift 41〜46 | 採る | 表 2-1・2-2 に書いた |
| 4 `openInFrontWindow` は飛び先の候補を決める間を持てない | BookmarkListView.swift 2303〜2321 | 採る(口をやめる。使うのも 1 ファイルの中だけ) | 表 3 から外し、表 7 の見送りへ |
| 5 `AppDelegate` の橋の行き先が無い | QooViewerApp.swift 725〜732・2455・2461 | 採る | 表 3・5 に書いた。`openFollowing` は新しい窓を開く手を受け取る |
| 6 StackNest の参照と「最近使った項目」が無い | QooViewerApp.swift 2022〜2030・2849〜2884 | 採る | 表 1-8・表 5・表 6 |
| 7 本の窓が手前に無いときの「開く…」にも札が出る | QooViewerApp.swift 805〜807 | 採る | 表 2-4 |
| 8 しまってある窓を戻すのは Finder からだけ | QooViewerApp.swift 3105〜3107 | 採る | 選び方の外(`openInPrimaryWindow`)に残す。差は 0 のまま |
| 9 窓が無いとき・閉じたとき | RecentFilesStore.swift 389〜411 | 採る | `waitToOpen` は窓が無くても呼べる形に。表 1-8・表 6 |
| 10 待つ口が 3 組になる | AppState.swift 2280〜2306 | 採る | `waitingToOpen` を残さない |
| 11 `BookOpenPanel` の呼び出し元は無くならない | AppState.swift 1187、QooViewerApp.swift 1990 | 採る(書き方の誤り) | 表 1-7 を「本を開く」の中へ戻す、に直した |
| 12 呼び出し元 1 つの `openHome` | QooViewerApp.swift の中だけ | 採らない(理由を表 7 に書いた) | 窓を作る手順を 1 か所に保つため |
| 13・14・15 表 5 の抜け | AppState+HistoryOpen.swift、AppState.swift 1142〜1155、BookmarkListView.swift 142〜、CollectionDetailView.swift 107〜130 | 採る | 表 5 に足した |
| 16 `resolveNow`・`resolveAll` が包みになる | StoredBookLocator.swift 61〜81 | 採る | 消す。期限なしは `check(within: nil)` |
| 17 `copy` の理由の割り出し | CollectionDetailView.swift 827〜831 | 採る | `check` の答えから理由を作る(表 3) |
| 18 シークレットへ回すときの枠 | QooViewerApp.swift 2204〜2212、BookWindowOpener.swift 306〜308 | 一部採る | 主ウインドウの代わりのときだけ枠を渡す。ほかは元の窓から同じ枠が決まるので変わらない |
| 19 実機の行の抜け・制御口に無い口 | CollectionDetailView.swift 244〜247、DebugControlPort.swift | 採る | 表 2-1・表 6。制御口は足さず、同じ関数を通る「本として新規タブで開く」で見る |
| 自分で見つけた: 「応答しない」は 3 か所で既に言っている | SidePanelLibraryTreeSection.swift 280〜284、MetadataEditorView.swift 1116〜1118 | 採る | 表 2-3 の main を直した |

## 2 回目(2026-12-20、実装の差分)

| 指摘 | 確かめた事実 | 判断 | 直したこと |
|---|---|---|---|
| 1 規則に消した口と以前の 3 つの理由 | ui-and-privacy-conventions.md 57 | 採る | 今の口と `BookOpenFailure` に書き直した |
| 2 待つ間に閉じた窓の後始末が遅れる | 履歴・「新規ウインドウで開く…」は弱く持っていた。`waitToOpen` の引数も待つ間は強く持つ | 採る | `waitToOpen` は窓を要るたびに読む(持たない)。呼ぶ側の控えの変数も消した。テスト aNewTabRequestSurvivesItsWindowClosing で、待つ間に解放されることを見る |
| 3・4 コメントに古い名前 | 挙げられた 12 か所と、同じ語で探した docs/04・テスト | 採る | 今の名前へ直した |
| 表 6: 文と理由の対応を見ていない | BookOpeningCheckTests.swift | 採る | 5 つの文をそのまま比べる |
| 表 6: `openFollowing` を通っていない | AppStateOpenTests.swift | 採る | openFollowingUsesThisWindowOrHandsOver を足した |
| 参考: 「新規ウインドウで開く…」の元の窓を下調べの前に決める | BookWindowOpener.swift `openPrepared` | 採らない | 下調べの間の札を出す窓を先に決めないと、表 2-4(合意済み)ができない |

## 実機の確かめ(2026-12-20、Debug ビルド・空の保存データ・使い捨てボリュームの合成名の本)

| 表 6 の行 | 見たこと | 結果 |
|---|---|---|
| 1 | コレクション・サイドパネル・スマートライブラリで、遅い本を開く | 札が出る。キャンセルで開かない。待てば開く |
| 4・openPrepared | ファイルブラウザの「本として新規タブで開く」 | 下調べの間に札が出る。キャンセルで窓を作らない。本でないフォルダは窓を作らず知らせる |
| open・openHome・D | 新規ノーマル・シークレット・新規タブ、窓が 1 枚も無いとき | 大きさ・位置・タブの組・シークレットの引き継ぎとも期待どおり。窓が無ければ前回の枠 |
| open | Finder からの「開く」と「最近使った項目を開く」の 3 つの設定、しまってある窓、窓が無いとき、未起動から | 期待どおり |
| 3・5 | 外したボリューム・ゴミ箱・無い本を、コレクション・履歴・サイドパネル・ブックマーク・レイアウトの編集で開く | 理由どおりの文。履歴の行が残るのは外したボリュームだけ |
| 3 | メタデータの編集 | 外したボリュームの本は理由が出る。ゴミ箱・無い本は「開く」が淡色(以前から) |
| 5 | スマートライブラリ | 無い本は理由が出る。外したボリュームの本は見ていない(起動し直した一覧に並ばなかった) |
| 4 | 「新規ウインドウで開く…」そのもの | 見ていない(ファイル選択のパネルは自動操作しない。同じ `openPrepared` をファイルブラウザから見た) |
