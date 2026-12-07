# 段 9「片付け」 ―― 作業表

2026-12-06 夜。計画 `file-identity-plan-2026-12-06.md` §11 と仕様 `file-identity-spec-2026-12-06.md` §11(無くなるもの)を、段 8 の後のコード
に当てはめたもの。

**利用者の決定(2026-12-06 夜。後に §6 で取り消し)**: 列は残す(下の 9b の問いの答えは B)。9a と 9c だけをする。写し取り(`FileRecordSeed`)・
`LegacyFolderSettingBookmarks`・旧い鍵を読む移行も、版を飛ばして更新する人のために残す。

## 1. 今の状態(調べた結果の要点)

| もの | 状態 |
|---|---|
| 4 つの表の手がかりの列(`bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID`)、`BookCollection.autoFolderVolume` | 段 8b から**書かない**。読むのは、控えとして読む所(`StoredBookLocator.material` の行の控え・`CollectionStore.bookmarkData(for:)` の控え・`CollectionItemOpenProbe`・本でないフォルダの掃除)と、**同定の記録の写し取り**(`FileRecordSeed` ―― 記録の表が空のとき、既存の行から記録を作る) |
| `BookLayoutSettings.externalCoverBookmarkData` | 外部の表紙の画像(本ではない)への参照。まだ列に書いている |
| 仕様 §11 の「消すもの」 | ほとんど段 2〜8 で消した(`BookLocationResolver`・`ExternalMoveSweeper`・`reconcileBookIDIfMoved`・`FolderSettingBookmarks`・`syncFolderStatus`・自動リネームの提案・`LastBookPresence` の確かめ・行の手がかりの集め方)。残っているのは下の表 |
| 残っている写し | `BookExistenceProbe`(本でないフォルダの確かめの材料。行のブックマークを集める `anyBookmarkData` を使う)・`BookExistenceProbe.comparablePath`(`/private` を外す比べ方。コレクションの実在確認とシークレットフォルダの照合)・`isSamePlace`(同上の確かめの中)・`LegacyFolderSettingBookmarks`(段 5 の移行で読むだけ) |
| 同定ではないので残すもの | ファイル操作の衝突の比べ方(`comparisonKey`)、ファイルブラウザの表示の綴り、`LastUsedFolderMemory.samePath`(パネルの場所)、`StorageUsageScanner`・`DirectoryProbe` の比べ方、`AutoFolder.canonical`(段 5 で残すと決めた) |

**大事な点**: 列を消すと、SwiftData は起動時(アプリのコードが動く前)に列の値を捨てる。今のブランチはまだ出していないので、**段 1 の写し取りと
列を消すのを同じ版で出すと、更新した人の行の手がかりが、記録へ写る前に消える**(ブックマークは許可でもあるので、許可したフォルダの外の本は
開き直しが要り、Finder で動かした本にも付いていけなくなる)。計画 §11 の「消す前に、1 つ前の版で作ったストアから写し取りが済むことを確かめる」は
この点。

## 2. 段 9 ですること(3 つに分ける)

### 9a コードの片付け(列には触らない)

| # | こと | 中身 |
|---|---|---|
| 1 | 行の控えを読むのをやめる | `StoredBookLocator.material` の行の控え(ブックマーク → レイアウト → メタデータ → コレクション)・`CollectionStore.bookmarkData(for:)` の控え・`CollectionItemOpenProbe` の控え・`anyBookmarkData` を消し、記録のブックマークだけにする。写し取り(`FileRecordSeed`)だけが列を読む |
| 2 | 本でないフォルダの確かめ | `BookExistenceProbe` の材料を記録から(行のブックマークを集めない)。`isSamePlace` は共通の判定の「在る・綴り違い」で置き換える |
| 3 | 比べ方の写し | `BookExistenceProbe.comparablePath` の 2 か所(コレクション・シークレットフォルダ)を `MountTable.normalized` に(どちらの側も実体のパスなので `/private` を外す必要が無い ―― 段 6 の自動リネームと同じ) |
| 4 | 外部の表紙の画像 | 指定するときに画像を同定の記録へ登録し、読むときは記録のブックマークから(`resolvedExternalCoverURL`)。列には書かない(列は 9b で消す) |
| 5 | 使わなくなった型・関数 | 1〜4 の後で使い手の無くなったもの(行の `fileNodeIdentifier` を読む補助・`FileNodeIdentifier.needsBackfill` ほか)を消す。モデルの列と、写し取りが読む計算型は残す |
| 6 | 残す列の印 | 利用者の指示(2026-12-06 夜): 残す列は使わなくなった列だと明確にする。モデルの各列のコメントに「使わない列。読むのは写し取り(`FileRecordSeed`)だけ。残す理由(版を飛ばして更新する人の写し取り・流用の余地)」を書く |

### 9b 列を消す(**いつ消すかを決めてほしい** ―― 下の問い)

4 つの表の手がかりの列・`autoFolderVolume`・`externalCoverBookmarkData` を消し、`StoreSchemaGuard` の世代を 9 へ。写し取り(`FileRecordSeed`)と
`LegacyFolderSettingBookmarks`・行の旧い鍵を読む移行(段 5・7)もここで消す。

### 9c 文書

docs/(06 保存データ・08 書き出し・10 サンドボックスとブックマーク・12 実測の道具・14 コレクション・15 ファイルブラウザ)を、共通の部品の説明に
書き直す。`docs/plans/` の同定の文書 4 つの先頭に「実装済み。今の形は docs/◯◯」。**CLAUDE.md・MANUAL・CHANGELOG は、利用者の「ドキュメントを
更新」の指示があるときだけ**(CLAUDE.md の決まり)。

## 3. 利用者に見える変化

9a・9c はなし(外部の表紙の画像も、Finder で動かしたときに付いていくようになるだけ)。9b は、決め方による(下の問い)。

## 4. 検証(CI で見るもの / 実機で見るもの)

CI: 9a は既存のテスト全体(開く・付いていく・掃除・シークレット・書き出し)と、外部の表紙の画像の登録と付け替え。9b は、**世代 8(列あり)で作った
使い捨てのストアを世代 9 で開いて、写し取り済みの記録が残り、列の値が無くても開ける・付いていく**こと(`DisposableStore` / `StorePersistenceTests`)と
`StoreSchemaGuardTests`。実機: なし。

## 5. 範囲外

フォルダのアクセス許可(`FolderAccessStore`)は段 10。

## 6. 9b をやり直す: 同じ版で写してから列を消す(2026-12-06 夜、利用者の決定 C。手順と状態の表に合意・実装済み)

上の「列は残す」(B)は取り消し。利用者:「移し終えたら消せばよい」。同じ版で写して消すには、列のある古い定義と列の無い新しい定義を
同じアプリに持つ(SwiftData は、列の無い定義でストアを開いた時点で値を捨てるので、写すには列のある定義で先に開く必要がある)。
外部の表紙の画像も記録へ移す(9a の 4 の答えは B: 画像のパスの列を足す)。**利用者が合意して実装した**(写すストアの範囲だけ実装中に広げた ―― 計画 §11 の 9b の実装の記録)。

### 手順(起動時、ストアを開く前。`QooViewerApp.modelContainer`)

1. ストアのメタデータの指紋を読む(今の `StoreSchemaGuard` と同じ。ファイルを開かない)。
2. 指紋が「列を持つ世代」(世代 1〜8、または下の中間の定義)なら、**中間の定義**で開く。中間の定義 = 世代 8 のモデル 11 個の凍結した写し
   + `BookLayoutSettings.externalCoverPath`(足す列)。古い世代のストアは、ここで今までと同じ軽量マイグレーションがかかる。
3. 中間の定義の文脈で写す(下の表)。ファイルには触らない。保存して、コンテナを手放す。
4. いつもの定義(世代 9。手がかりの列が無い)で開く。ここで列の値が捨てられる。
5. 次の起動からは指紋が世代 9 なので、2〜3 は走らない。

### 状態の表

| ストアの状態 | すること |
|---|---|
| ストアが無い(初めての起動・リセットの後) | 何もしない |
| 世代 9(移し終えた) | 何もしない |
| 世代 1〜8、または中間の定義(3 の保存の後、4 の前に落ちた) | 2〜4。写しは何度走っても同じ結果(在る記録は飛ばす) |
| 新しいアプリのストア・指紋の分からないストア | 何もしない(今の番人が尋ねる。「それでも開く」でも写さない) |
| 1.55 より前のストア(番人の表に無い指紋) | 何もしない(手がかりは捨てられる。本を開き直せば記録ができる)。1.55 は 2026-09 で、自動更新があるので実際には居ない想定 |
| 2〜3 が失敗した(開けない・保存できない) | 記録に残して 4 へ進む(4 が失敗すれば今の「開けません」のダイアログ)。その場合の手がかりは捨てられる |

### 写すもの

| 元(中間の定義の列) | 先 |
|---|---|
| 4 つの表の `bookmarkData`・`inodeNumber`・`volumeUUID`(本のパスごと) | 同定の記録(`FileRecord`)。ブックマークはコレクション → レイアウト → メタデータ → ブックマークの順で最初のもの、番号は両方を持つ最初の行(今の写し取りと同じ)。**手がかりを 1 つも持たない本には作らない**(仕様 §1。今の写し取りはパスだけの記録も作っていた)。同じパスの記録が在れば飛ばす |
| `BookLayoutSettings.externalCoverBookmarkData` | ブックマークの中身からパスを読み(ファイルに触らない ―― `URL.resourceValues(forKeys:fromBookmarkData:)`)、`externalCoverPath` へ。画像の記録も作る(ブックマークつき) |
| `volumeDeviceNumber`・`BookCollection.autoFolderVolume` | 写さない(記録は番号に UUID だけを使う ―― 仕様 §1。同期フォルダのボリュームは段 5 から記録が持つ) |

フォルダの設定・履歴の以前のブックマーク(UserDefaults)は今のまま(`registerFolderSettingsIfNeeded`・`adoptLegacyAppBookmarks` が、無い記録だけ足す)。
起動後の写し取り(`AppStores.seedFileRecordsIfNeeded`・`FileRecordSeed`・`FileRecordStore.seed`)は消す。

### 外部の表紙の画像(世代 9 の動き)

- 指定: 画像を共通の登録(`FileRegistration`。FileIO の上)に通して記録へ登録し、`externalCoverPath` に実体のパスを書く。リンク・ゴミ箱の中は
  登録の決まりどおり断る(今の「指定できなかった」と同じ出し方)。
- 読む: `StoredBookLocator`(記録のブックマーク → 判定)。見つからなければ今までどおり既定の表紙で書き出す。
- 動いたとき: アプリの中・外の移動の知らせ(`FileSystemChange`)で `externalCoverPath` を書き換える(フォルダの設定と同じ形)。
- 解除: `externalCoverPath` を空に。2026-09-11 の一度きりの移行(`migrateCoverSeparation`)の目印も `externalCoverPath` に。

### 守ること・コスト

- 中間の定義はアプリの中に持ち続ける(古い世代のストアから更新する人のため)。今後モデルを変えても中間の定義は変えない(世代 9 以降の
  定義への移行は、中間の定義からの軽量マイグレーション)。
- 2〜3 は起動時にメインで同期に走る(SwiftData の移行と同じ場所)。一度きり。2 万冊で 1〜2 秒の見積もり ―― テストで測って上限を付ける。
- テストホストもアプリなので、新しい版のテストを初めて走らせたとき Debug のストアにもこの手順が走る(Debug のアプリを起動したのと同じ)。

### 検証(CI)

- 中間の定義が世代 8 の写しであること: 中間の定義から `externalCoverPath` を除いた指紋が世代 8 の指紋と一致(凍結の写し間違いを捕まえる)。
- 使い捨てのストア(`DisposableStore`)で: 1.54 の写し(`SchemaSnapshot_1_54`)で作ったストア・中間の定義で作ったストアのそれぞれに、手がかり
  つきの行と外部の表紙を書く → 手順を通す → 世代 9 で開き直す: 記録ができている・`externalCoverPath` が入っている・ほかのデータ
  (読書位置・レイアウト・コレクション)が残っている・もう一度通しても何も変わらない。
- 2 万行で 2〜3 の所要に上限。
- `StoreSchemaGuardTests`(世代 9 の行)。外部の表紙の指定・付け替え・解除。

実機: なし(GUI に変化が無い)。
