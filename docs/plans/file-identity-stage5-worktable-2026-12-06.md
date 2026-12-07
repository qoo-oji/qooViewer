# 段 5「フォルダの設定」 ―― 作業表

2026-12-06 夜。計画 `file-identity-plan-2026-12-06.md` §7 を、今のコード(2026-12-06 の調べ)に当てはめたもの。状況ごとの画面と動きは
仕様 `file-identity-spec-2026-12-06.md` §4 の表(合意済み)、一覧は §7。段 4 の利用者の決まり(共通の部品でそのまま実現できる範囲で既存の
UI を再現する / UI の部品を共通化する / 黙って外さず理由つきの一覧で尋ねる / 共通化に伴う新しい扱いの標準に合わせる)をそのまま使う。

## 1. 今の作り(調べた結果の要点)

| 設定 | 保存 | 書く入口 | 外での移動 | 見つからないときの今の画面 |
|---|---|---|---|---|
| 自動登録・同期フォルダ | `BookCollection.autoFolderPath`(実体のパス。`AutoFolder.canonical`)、`autoFolderVolume`(同期の判定用) | 設定のポップオーバー・名前のシート・ドロップ・本を追加のパネル・読み込み | `FolderSettingBookmarks` | 設定の欄に「そのフォルダが見つかりません。」(`FolderExistenceProbe`。未接続と区別しない)。同期なら帯・左ペインの印・一覧の「削除の候補」(`SyncFolderProbe`・`syncFolderStatus`) |
| スマートライブラリの対象 | `SmartLibraryStore.folders`(利用者の綴り。リンクを解かない) | パネル・ドロップ・ファイルブラウザ・サイドパネル・読み込み | `FolderSettingBookmarks` | 無し(`folder.badge.questionmark` は「許可が無い」の印) |
| シークレットフォルダ | `qooViewer.secretFolders`(利用者の綴り) | 設定・ファイルブラウザ・サイドパネル・読み込み | `FolderSettingBookmarks` | 無し |
| よく使う項目 | `FavoriteLocationStore`(利用者の綴り) | ツリーの「+」・右クリック・読み込み | **付いていかない** | 無し(開くと在るいちばん近い上のフォルダへ移る) |

- 外での移動は、同定の記録の判定(段 3d)と `FolderSettingBookmarks` の**2 本**が見ている(記録の表を写し取った時点のフォルダだけ記録がある。
  後から足したフォルダは記録が無い)。
- 綴りの決まりが設定ごとに逆(自動登録は実体のパス、ほかは利用者の綴り。スマートライブラリの走査は列挙したパスを利用者の綴りへ戻している ――
  `SmartLibraryScanner.pathRespeller`)。
- 読み込みの「在るフォルダだけ取り込む」(`BackupFolderPaths.shouldImport`)は、スマートライブラリとよく使う項目でメインで `fileExists` を呼んでいる。

## 2. 段 5 ですること(仕様どおりに当てはめた結果)

| # | こと | 中身 |
|---|---|---|
| 1 | 登録 | 4 つの設定を書く入口すべてで `FileRegistration.inspect` → `FileRecordStore.register`(FileIO の上)。**記録するのは実体のパス**(仕様 §1)。リンク・エイリアス・ゴミ箱の中は断って理由を知らせる(コレクションの本を足すときと同じ文言の形)。`AutoFolder.canonical` と 3 つのストアの `standardizedFileURL` の正規化は消す |
| 2 | 既存の設定 | 起動時に、記録の無い設定のフォルダを登録する(写し取りより後に足したもの)。利用者の綴りで入っている古い設定は、判定の「綴り違い」→ 共通の付け替えで実体のパスへ揃う(仕様 §9) |
| 3 | 外での移動 | 判定が見つけた移動を共通の知らせで流す(段 3d の口)。各ストアの `relocate(using:)` は今のまま受ける。**`FolderSettingBookmarks`・`followFolderSettingsMovedOutsideTheApp`・`relocateBooksMovedOutsideTheApp` を消す**。よく使う項目も付いていくようになる(仕様 §10 の 4) |
| 4 | 在るかの判定 | すべて `statusByPath`(と記録の無い入力中のパスは `judgeForUse`)。消すもの: `FolderExistenceProbe`、`SyncFolderProbe`・`syncFolderStatus`・`recordSyncFolderVolumes`・`syncFolderBookmark`・`syncFolderIsAccessible`(`autoFolderVolume` の列は読まず書かず残す ―― 世代を足さない)、スマートライブラリの走査の `pathRespeller`、読み込みのメインの `fileExists` |
| 5 | 同期の確認 | 今の決まりのまま材料だけ替える: フォルダが「在る」ときだけ本を尋ねる / 「見つからない」ならコレクションを削除の候補に / 未接続・確かめられない・ゴミ箱の中なら何もしない / 動いたら付け替え。`DirectChildMatcher` は親のパスの文字列の一致だけ(両方が実体のパス) |
| 6 | 見つからない印と「場所を指定…」 | 「場所を指定…」は段 4 の `FileLocating`(フォルダを選ぶパネル)。出すのは判定が「見つからない」の物だけ(`offersLocating`)。自動登録・同期: 設定の欄の「見つかりません」に「場所を指定…」(未接続のときは「見つかりません」と言わない ―― 新しい標準)。スマートライブラリの対象の一覧・シークレットフォルダの設定の一覧: 行に印(Finder のエイリアスの元が無いときと同じ `exclamationmark.triangle`)と「場所を指定…」。よく使う項目: ツリーの行に印、右クリックに「場所を指定…」 |
| 7 | 見つからないものの一覧 | 段 4 の一覧(「見つからない項目…」)に「見つからないフォルダの設定」の節。行は「場所を指定…」だけ(外すのはそれぞれの設定の画面で ―― 仕様 §7)。項目はホームのメニューがある間はいつも出し、中身は ON の機能のものだけ(機能の切り替えの決まり)。シークレットウインドウでは淡色 |
| 8 | 読み込み | 今の「在るフォルダだけ取り込む」の答えは変えない。確かめを FileIO の上へ移し、取り込んだフォルダを登録する |

## 3. 利用者に見える変化(仕様 §10 のうち段 5 のもの)

- よく使う項目が Finder での名前の変更・移動に付いていく(APFS・HFS+)。
- 見つからないスマートライブラリの対象・シークレットフォルダ・よく使う項目に印と「場所を指定…」が出る。自動登録フォルダの欄にも「場所を指定…」。
- 4 つの設定とも、リンク越しに選んだフォルダは実体のパスで記録・表示される。リンク・エイリアスそのもの、ゴミ箱の中のフォルダは設定できない。
- 自動登録フォルダの欄は、ボリュームを外しているだけのときに「見つかりません」と言わなくなる。

## 4. テスト

`CollectionAutoFolderScanTests`(同期の場面)、`SecretFolderTests`、`SmartLibraryTests`、`FileBrowserModelTests`・`FileBrowserStateTests`(よく使う
項目)、`ExternalMoveTests`(`FolderSettingBookmarks` の分は共通の判定の分へ)、`LibraryBackupTests`・`LibraryImportTests`(読み込み)、
`AppStoresWiringTests`。リンク越しに設定したフォルダが実体のパスになること、外で動いたフォルダに 4 つとも付いていくこと。

## 5. 範囲外(仕様 §9 のまま)

追えないボリュームで名前を変えたフォルダは「見つからない」→「場所を指定…」。フォルダのアクセス許可の持ち方は段 10。自動リネームは段 6。
