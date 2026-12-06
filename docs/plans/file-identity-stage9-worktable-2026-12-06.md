# 段 9「片付け」 ―― 作業表

2026-12-06 夜。計画 `file-identity-plan-2026-12-06.md` §11 と仕様 `file-identity-spec-2026-12-06.md` §11(無くなるもの)を、段 8 の後のコード
に当てはめたもの。**利用者の合意前**。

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
