# 段 6「自動リネーム」 ―― 作業表

2026-12-06。計画 `file-identity-plan-2026-12-06.md` §8 を、今のコード(2026-12-06 の調べ)に当てはめたもの。状況ごとの画面と動きは
仕様 `file-identity-spec-2026-12-06.md` §4 の表の「自動リネームの対象」の行(合意済み)、一覧は §7。段 4・5 の利用者の決まり(共通の部品で
そのまま実現できる範囲で既存の UI を再現する / UI の部品を共通化する / 共通化に伴う新しい扱いの標準に合わせる)をそのまま使う。
2026-12-06 夜に利用者が合意(「すすめて」)。実装の記録は計画 §8。

## 1. 今の作り(調べた結果の要点)

| 項目 | 今 |
|---|---|
| 保存 | `AutoRenameTarget`(UserDefaults の JSON)。`path`(`AutoRename.canonicalPath`: `/private` と `/System/Volumes/Data` の頭を外す。リンクは解かない)、`volumeUUID`(`MountTable.volumeIdentifier`)、`bookmark`(スコープ無し)、`state`(ON / 利用者が OFF / 見つからないので OFF)、`stateBeforeMissing`、`suppressesMoveSuggestion`、`confirmedSignature`、`awaitsReviewAfterImport` |
| 書く入口 | 設定ウインドウの「フォルダを追加…」、ファイルブラウザの右クリック(どちらも `AutoRenameService.addTarget`)、保存データの読み込み(`importBackup`: ブックマーク・UUID・確認の印を落として確認待ちに。在るかは `BackupFolderPaths.shouldImport` をメインで) |
| 使えるかの判定 | `AutoRenameTargetProbe.availability`(FileIO): よく使う項目の外 → 未接続 → ネットワーク → UUID 違い(=未接続)→ 許可 → lstat(ENOENT = 見つからない、EPERM = 許可なし)→ access()。契機: 開始・規則・よく使う項目・許可の変更・着脱・FSEvents で対象そのものが消えた |
| 見つからない | 1 秒置いてもう一度見つからなければ OFF(`disabledMissing`)。戻ってきても自動で ON にしない。ゴミ箱へ入れた対象もここ(lstat で見えない) |
| 外での移動 | OFF になった対象のブックマークを解き、帯「移動したと思われる対象フォルダが N 件」→ シート(更新 / この提案を表示しない)。ゴミ箱は文字列の部分一致 |
| アプリの中の移動 | `relocateTargets(using:)`: 同じボリュームの中だけ付いていき、確認の印も付け直す(確認し直させない) |
| 同定の記録 | 写し取り(段 1)には入れている(ブックマーク無し)。段 5 の起動時の登録(`registerFolderSettings`)には入れていない |

## 2. 段 6 ですること

| # | こと | 中身 |
|---|---|---|
| 1 | 登録 | 「フォルダを追加…」と右クリックを段 5 の口 `FileRecordStore.prepareFolderSettings` へ。書くパスは実体のパス。リンク・エイリアスそのもの・ゴミ箱の中は断り、段 5 と同じ文で知らせる。`volumeAndBookmark` を消す。よく使う項目の配下か・ネットワークでないかの確かめ(`eligibility`)はこの機能の決まりなので残す |
| 2 | 既存の対象 | 起動時の登録(`folderSettingPaths`)に対象のパスを足す。古い綴り(リンク越し・大小文字違い)の対象は、判定の「綴り違い」で実体のパスへ付け替わる(下の 4 で確認待ちになる) |
| 3 | 使えるかの判定 | 同定の部分(未接続・UUID 違い・在るか)を `statusByPath[対象のパス]` に置き換える。在る・綴り違い → 機能の確かめへ / 未接続 → 「ボリュームが接続されていません」/ 確かめられない → 「アクセスがありません」(今の EPERM と同じ)/ 見つからない → 今と同じく 1 秒置いて確かめ直してから OFF / ゴミ箱の中 → 見つからないと同じく OFF(今と同じ結果。「場所を指定…」は出さない ―― 共通の標準)/ 動いた・答えがまだ無い → 使わない。残す確かめ: よく使う項目の配下・ネットワーク・許可(`FolderAccessStore` と access())。FSEvents で対象そのものが消えたら、そのパスだけ `scheduleJudgement(paths:)` を頼み、`judgementFinished` を受けて読み直す(受ける側で `judgeForUse` は呼ばない)。自前の着脱の購読は消す(判定が着脱で回り、終わりの知らせで読み直す)。付け替えた先(4)は答えが消えるので判定を頼む。`AutoRenameTargetProbe` の同定の部分を消す |
| 4 | 外での移動 | 判定が見つけた移動と「場所を指定…」(どちらも `FileSystemChange.foundOutsideTheApp`)を受けたら、`relocateTargets` が対象のパスを付け替え、確認の印を外し、確認待ちの旗を立てる(変えるものが無くても利用者の確認を待つ)。OFF(見つからない)だった対象は見つからなくなる前の ON/OFF に戻す(今の「更新」と同じ)。アプリの中の移動は今と同じく印を付け直して確認させない。ボリュームの制限は外す(記録が付いていくので UUID の照合が要らない)。旗は `awaitsReviewAfterImport` を `awaitsReview` へ名前だけ広げる(JSON の鍵は `awaitsReviewAfterImport` のまま ―― 保存済みの規則とバックアップを読めるように) |
| 5 | 移動の提案を消す | `moveSuggestions`・`MoveSuggestion`・帯・シート・`applyMoveSuggestions`・`suppressMoveSuggestions`・`store.relocate`・`suppressMoveSuggestion`、属性 `bookmark`・`volumeUUID`・`suppressesMoveSuggestion`(読まず書かない。古い JSON の余分な鍵は読み飛ばされる)。`stateBeforeMissing` は 4 で使うので残す |
| 6 | 場所を指定… | 判定が「見つからない」の対象(`offersLocating`)だけ。設定ウインドウの対象の行の「見つかりません」の横にボタン(段 5 の `FolderSettingLocating`)。指した後は 4 のとおり確認待ち。よく使う項目の外・ネットワークを指したら、付け替えた後に今の淡色の理由が出る(断らない ―― 共通の口のまま) |
| 7 | 見つからない項目… | 段 5 の「見つからないフォルダの設定」の節に自動リネームの対象を足す(`MissingFolderSettings.Kind.autoRename`、説明は規則の名前。行は「場所を指定…」だけ)。ファイルブラウザ機能が ON の間だけ |
| 8 | パスの直し方 | 対象のパス = 記録のパス(実体のパス)。`AutoRename.canonicalPath` の `/private` を外す処理を消す(対象・よく使う項目・FSEvents・走査の列挙がどれも実体のパスになるので要らない。残すと記録の `/private/var/…` と対象の `/var/…` が食い違って `statusByPath` を引けない ―― CI の一時フォルダで起きる)。起動ボリュームを見張ると FSEvents が付ける `/System/Volumes/Data` の頭を外す処理は残す |
| 9 | 読み込み | 在るかの確かめを FileIO の上へ(段 5 の `BackupFolderPaths.importable`)、取り込んだ対象を登録する。確認の印を落として確認待ちにするのは今のまま |
| 10 | 残すもの | 実行ログの「元の名前に戻す」(`FileIdentity` はファイル操作の確かめ)、除外パス(`relocateExcludedPaths` ―― 外での移動にも付いていくようになる)、確認の決まり |

メインの負担: 対象は 20 規則 × 20 個まで。判定の答えの辞書を引くだけで、ファイルには触らない(許可の access() は今どおり FileIO の上)。

## 3. 利用者に見える変化

- 対象フォルダを Finder で名前を変えた・移したら、「移動しましたか」の提案ではなく、付いていって確認待ちになる(APFS・HFS+)。移動の提案の帯とシートは無くなる。
- 見つからない対象の行に「場所を指定…」。「見つからない項目…」にも並ぶ。
- アプリの中で別のボリュームへ移した対象にも付いていく(今は見つからない → 提案)。
- リンク・エイリアスそのもの、ゴミ箱の中のフォルダは対象にできない。リンク越しに選んだフォルダは実体のパスで表示される。
- 古い綴りで入っている対象は、最初の起動で実体のパスへ付け替わり、一度確認待ちになる。
- 起動直後、全記録の最初の判定が終わるまで自動リネームは動き始めない(今は自前の確かめの直後)。

## 4. テスト

`AutoRenameServiceTests`(未接続と見つからないの区別・別のディスク・ゴミ箱・移動の提案の場面を、共通の判定の場面へ書き換え ―― `judgeProbe` /
`makeJudgementContext`)、`AutoRenameTests`(`canonicalPath`)、`FileBrowserAutoRenameMenuTests`、読み込みのテスト、`AppStoresWiringTests`。足す: 外で
動いた対象が付いていき確認待ちになる / アプリの中の移動は確認済みのまま / 「場所を指定…」の後に確認待ち / 見つからない項目の一覧に並ぶ / リンクを断る。

## 5. 範囲外(仕様 §9 のまま)

追えないボリューム(exFAT など)で名前を変えた対象は「見つからない」→ OFF →「場所を指定…」(今は提案も出ない)。
