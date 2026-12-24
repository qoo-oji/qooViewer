# 同定・追従の共通部品: 最小の実装の再検討(2026-12-13)

依頼(2026-12-13): すべてのファイル・フォルダの同定・追従の処理について、共通部品化と窓口の共通化・抽象化に必要な最小の実装を考え直す。対象は台帳から導く。
**共通部品化・抽象化と関係のない、機能に固有の処理を取り込むことは禁止。**

## 1. 対象の導き方(台帳から)

1. 関数の表(`scripts/ledger/tables/functions.tsv`、`fa95d315`)で、判定に「比べる・揃える・同定の素材を使う」を含む関数を引いた: 781 関数。
2. その中から、同定の素材を自分で直に使う関数に絞った: **131 関数**。素材は、ブックマークの作成と解決、ボリュームの同定、ファイル番号、リンクの解決、綴りの揃え、ゴミ箱、存在の確認。
   残りの 650 は、パスを `==` で比べるか、アプリの判定を呼ぶだけの関数。共通部品の口を呼ぶ側になるもので、書き換えの対象には入れない。
3. 131 関数は私が 1 つずつ見て、どの窓口が引き取るか、または取り込まないかを決めた(付録)。
   書庫の中のパス、StackNest とサーバ名、拡張子の大文字小文字、名前でのメタデータの照合、ページの鍵の付け替えは、手順 2 の前に除いてある。
4. 素材を行ごとに写して持つ所は、台帳の path-decls の「ボリュームの同定」と、ブックマークの列から引いた。
   - 本の行: `Bookmark`・`BookLayoutSettings`(外部の表紙を含む)・`BookMetadata`・`CollectionItem`
   - フォルダの設定: `AutoRenameTarget`・`BookCollection.autoFolderVolume`・`FolderSettingBookmarks`
   - 履歴: `RecentFilesStore`・`LastActiveBookStore`・`LastUsedFolderMemory`
   - 許可: `FolderAccessStore`

## 2. 窓口(3 つ。分けた理由は、触れるものが違うこと)

| 窓口 | 触れるもの | 値の型 | 操作 | 引き取る(付録の数) |
|---|---|---|---|---|
| A 場所の鍵 | 何にも触れない(文字列だけ) | `PlaceKey` | `PlaceKey(url)`・`==`・`isAtOrUnder(_:)`・`path` | 自前の綴りの揃えと比べ方(30)。`comparisonKey`・`AutoRename.canonicalPath`・`comparablePath` の 3 種・`SecretFolderStore.comparable`・`isSamePlace` の 2 種・`identityPath`・`LastUsedFolderMemory.comparable`・`standardizedFileURL` での比べ方 |
| B 実体の事実 | ファイルとボリューム(`FileIO` の上) | `ItemFacts`(ボリュームの UUID・マウントポイント・ネットワークか・ファイル番号) | `facts(of:)`・`isSameEntry(_:_:)`・`resolvingLinks(_:stopsBeforeRemote:)`・`onDiskSpelling(_:)`・ボリュームの一覧 | リンクの解決 4 系統、ボリュームとマウントの判定、ファイル番号を読む 3 系統(`FileNodeIdentifier`・`FileIdentity`・キャッシュの鍵)(33)。`MountTable` は今の共通部品なので、この窓口の中身になる |
| C 記録と状態 | ファイル・フォルダ 1 つにつき記録 1 つ(保存先は窓口の中) | `ItemRef`・`ItemStatus`(ある/動いた/ゴミ箱/無い/ボリュームが無い/許可が無い/分からない) | `register(_:)`・`status(of:)`・`url(forOpening:)`・動いたことの知らせ 1 本 | ブックマークを作る・解く所、存在と所在の判定 21 種、外の移動の検出(39)。§1 の 4 の行ごとの写しは記録 1 つへ |

- 窓口はこの 3 つだけ。呼び出し元ごとの口は作らない。
- 機能に残すのは次のもの。窓口の答えを受けて何をするかなので、取り込まない。
  - 状態を受けた扱い(尋ねる・淡色・見直しの一覧)
  - 待つ上限
  - 本の行の `bookID` の付け替え(`BookRecordRelocator`)と、ページの鍵の付け替え(`PageKeyRelocation`)
  - 同期の見直しの一覧
  - 自動リネームの規則と書き込みの落ち着き待ち
  - ファイル操作の衝突・置き換え・ゴミ箱への移動の手順
  - 見張りの FSEvents の対応づけ
  - タグを書く方針
- 前の設計(`file-identity-library-design-2026-12-08.md` §3・§4・§9)から変えた点:
  1. 窓口を、触れるものの別で 3 つに分けた。
  2. ファイル操作の「同じ項目か・同じボリュームか」を B に入れた(2026-12-13 の範囲の決定)。
  3. 許可のブックマーク(`FolderAccessStore`)は、同定ではなく許可なので取り込まない(付録の「除外(許可)」)。
  4. 最初の段を、保存に触れない A・B にした。
  5. 規則を 1 つ選んで合わせるのはやめた(§4)。

## 3. 段(ブランチに積む。main には仕上がった段だけ)

1. **A**: `PlaceKey` を作り、付録の A の 30 関数をそれに置き換える。保存には触れない。
2. **B**: `ItemFacts` と、リンク・ボリューム・ファイル番号の口を作り、付録の B の 33 関数を置き換える。保存には触れない。
3. **C-1**: 記録と `register` を作り、§1 の 4 の行ごとの写しを記録 1 つへ移す。今の列は読み書きをやめるだけで残す(`hasEpubLayoutLock` と同じ扱い)。
4. **C-2**: `status`・`url(forOpening:)` で付録の C の判定を置き換える。フォルダの設定(シークレット・スマートライブラリ・自動登録・自動リネームの対象・よく使う項目)は `ItemRef` で持ち、各機能の `relocate(using:)` を消す。
5. **C-3**: 外の移動の検出を窓口の 1 本の知らせへまとめる。受け手は今の付け替えだけ。

## 4. 互換を守ったまま 1 つにする方法(2026-12-13 に考え直した。前の案は取り下げ)

前の案は、今ある規則のどれか 1 つ(`AutoRename.canonicalPath`)に全員を合わせるものだった。それでは、他の規則で同じと答えていた場面の答えが変わる。
また、ファイル操作の大文字小文字の照合を `isSameEntry` に置き換えると、実在しないパスの答えが変わる。統一することを目的にして、機能の互換を軽く見ていた。

今の規則の違いの多くは、正しさの違いではない。それぞれが、出会った綴りの違いだけを足してきた結果。そこで、規則を選ぶのではなく、**本当に同じ項目を指す綴りの関係**を 1 か所に集める。

1. **同値の表を作る。** 今の関数ごとに、どの綴りの違いを同じとみなすかを書き出す(関数 × 同値の表、付録の A・B の全関数)。分かっている同値は次のとおり。
   - 末尾のスラッシュ
   - `/System/Volumes/Data` の頭
   - `/private/var`・`/private/tmp`・`/private/etc`
   - `/private` をすべて外す
   - `..` を文字列で畳む
   - Unicode の正規化
   - 大文字小文字
   - シンボリックリンク
   - ディスク上の綴り
2. **同値を、いつ正しいかで分ける。**
   - 常に正しい(文字列だけで決まる): 末尾のスラッシュ、データ側の頭、`/private` の 3 つ、Unicode の正規化
   - ボリュームによる: 大文字小文字。区別しないボリュームでだけ正しい
   - ファイルを読まないと決まらない: リンク、ディスク上の綴り、`..`(手前がリンクなら文字列で畳むと誤る)
   - 正しくない: `/private` をすべて外す(`/private/x` と `/x` は別の場所)
3. **窓口の作り。**
   - A は、常に正しい同値をすべて当てる。
   - 大文字小文字は、B が持つボリュームの事実(区別するか)を受け取ったときだけ畳む。
   - ファイルを読む同値は B の `resolvingLinks`・`onDiskSpelling` で当てる。今それを使っている呼び出し元だけが使う。
   - どちらを使うかは、呼び出し元ごとの口ではない。その場でファイルに触れてよいか(メインの上か・ネットワークか)という、今もある制約で決まる。
4. **答えが変わる所を 1 つずつ確かめる。** 関数ごとに、今の答えと窓口の答えが違う場面を表から出す。
   - 今は「違う」で、窓口では「同じ」: 本当に同じ項目を指す。綴りの揺れで漏れていた所が直るだけで、機能の約束は変わらない。一覧にして示す。
   - 今は「同じ」で、窓口では「違う」: 互換が壊れる。今の答えが正しくない同値によるものなら、その場面が実際に起きるか、頼っている機能があるかを調べて示す。正しい同値(ボリュームの大文字小文字など)によるものなら、事実として窓口に入れて答えを保つ。
5. **C も同じ考え方にする。** 判定 21 種を 1 つの規則へ寄せない。今の判定が区別しているすべての場合(ボリュームが無い・許可が無い・ゴミ箱・リンクの先・時間切れなど)の和集合を `ItemStatus` に持たせる。各機能は、今の自分の扱いへ写すだけにする。処理は 1 つで、各機能の答えは今と同じになる。

### 4.1 綴りの規則の表(2026-12-13、付録の A・B と、台帳で「揃える」とした関数から、規則を決めている所だけ)

同値の記号:
- E1 末尾のスラッシュ
- E2 `/System/Volumes/Data` の頭
- E3 `/private` の var・tmp・etc
- E4 `/private` をすべて
- E5 `standardizedFileURL`(`.`・`..` を文字列で畳む。`/private` は実在するときだけ外れる)
- E6 Unicode の正規化
- E7 大文字小文字
- E8 リンク(ファイルを読む)
- E9 ディスク上の綴り(ファイルを読む)

E6 は、Swift の中で比べる所では効いているが、それ以外では効いていない(§4.4)。

| 規則を決めている所 | E1 | E2 | E3 | E4 | E5 | E7 | E8 | 使う所(例) |
|---|---|---|---|---|---|---|---|---|
| `MountTable.normalized` | ○ | | | | | | | `TemporaryCopyRegistry.key`・`isTemporaryCopy`・`FileSystemChange.path(of:)` ほか多数 |
| `DirectoryProbe.comparablePath` | ○ | ○ | | | | | | TCC の場所の判定 |
| `AutoRename.canonicalPath` | ○ | ○ | ○ | | URL 版だけ | | | 自動リネームの対象・除外 |
| `FileOperationService.comparisonKey` | ○ | ○ | | | | ○ | 親だけ(`comparisonForms`) | ファイル操作の重なり・開いている本の保護(そのあと実体で確かめる) |
| `BookExistenceProbe.comparablePath` | ○ | | | ○ | | (E6 を明示) | 記録の側だけ(`isSamePlace`) | 起動時の掃き出し・`SecretFolderStore.comparable`・同期フォルダの鍵 |
| `LastUsedFolderMemory.comparable`・`FinderReveal` | ○ | | | ○ | | | | 最後のフォルダ・一時フォルダか |
| `FolderAccessStore.normalizedComponents` | ○ | | | ○ | ○ | | | 許可の範囲か |
| `StorageUsageScanner.comparablePath` | ○ | | var・tmp | | ○ | | | 容量の集計 |
| `standardizedFileURL` だけ | (一部) | | | | ○ | | | 横の本・サイドパネル・落とした先・よく使う項目・切り取り・スマートライブラリ・シークレットの登録 |
| `FileCutClipboard.spellings`・`FileBrowserTreeWatchPlan.RootSpellings` | ○ | | ○(両向き) | | | | ○(遠いボリュームの手前まで) | 綴りの一覧を作って照合 |
| `FileOperationPreflight.checkNotInsideSource` | | | (Foundation が外す) | | ○ | | ○(全部) | 自分の中へ写すのを断る |
| `CollectionStore.AutoFolder.canonical` | | | | | | | ○ + E9 | 自動登録フォルダの登録 |

リンクの解き方は 4 系統ある。
- `FileBrowserLinkResolver.walk`: 読んでよいかの判定で止まる。32 段まで
- `FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes`: 遠いボリュームに当たったら nil。40 段まで
- `realpath`: `SmartLibraryScanner.pathRespeller`
- Foundation の `resolvingSymlinksInPath`: `/private` も外す。遠いボリュームにも触れる

どれも手順は同じで、違うのは次の 3 点だけ。
1. どこで止まるか。これは、その場でファイルに触れてよいかという今ある制約で決まる。
2. 段の上限。カーネルの上限が 32 段なので、40 段は実際には届かない。
3. Foundation の `/private` の扱い。E3 を当てれば同じ答えになる。

ファイル番号を読む所(`FileNodeIdentifier`・`FileIdentity`・サムネイルの鍵・`StagedFileSource.key`)の違いは 2 点。
- リンクそのもの(`lstat`)か、リンクの先(`stat`)か
- 一緒に読む値(ボリュームの UUID・作成日時・変更日時・大きさ)

### 4.2 窓口の答えにした場合に変わる所

窓口 A の鍵 = E1 + E2 + E3 + E5(+ E6)。
- **「違う」から「同じ」へ変わる所**: すべて、本当に同じ項目を指す綴りの組。
  - E2 が足される: `BookExistenceProbe.comparablePath` を使う所(シークレットフォルダの照合・同期フォルダの鍵・起動時の掃き出し)、`LastUsedFolderMemory`・`FinderReveal`・`FolderAccessStore`・`StorageUsageScanner`・`standardizedFileURL` だけの所
  - E3 が足される: `MountTable.normalized` だけの所、`standardizedFileURL` だけの所(実在しないパスのとき)
  - `/private/etc` が足される: `StorageUsageScanner`

  例えば、データ側の綴り(データ側の頭 `/System/Volumes/Data` の付いたホームの下)で届いた本が、シークレットフォルダの中だと分かるようになる。機能の約束どおりの答えで、綴りの揺れで漏れていたもの。
- **「同じ」から「違う」へ変わる所**: E4 だけが E3 より広い。`/private` の下にあるのは etc・tmp・var・tftpboot だけ(このマシンで確かめた)で、`/tftpboot` は無い。差が出る組は実在しないので、互換は壊れない。
- **大文字小文字(E7)**: `comparisonKey` の照合は「同じかもしれないので、実体で確かめる」という別の問い。A の鍵には入れず、A の 2 つ目の問い「同じかもしれないか」として今の規則のまま持つ。前の案の「`isSameEntry` へ置き換える」は取り下げる。ボリュームが大文字小文字を区別するかは使わないので、検索で分からなかった「ネットワークのボリュームで止まらずに得られるか」は前提にしない。ネットワークのボリュームは組み合わせを網羅して実測できないので、調べた結果をもとに実装を決めてよい(依頼者 2026-12-13)。
- **登録・表示の綴り**: 鍵と、記録して画面に出す綴りは分ける。登録する所(シークレット・スマートライブラリ・よく使う項目・自動リネームの対象・自動登録フォルダ)は今の綴りのまま記録する。鍵で綴りを書き換えると、設定に出るパスが変わるため。

### 4.3 これで決まる窓口の問い(呼び出し元ごとの口ではなく、問いの違い)

| 窓口 | 問い | 今の所 |
|---|---|---|
| A | 同じ場所か・下にあるか(鍵 = E1 + E2 + E3 + E5) | 4.1 の表の鍵の行すべて |
| A | 同じかもしれないか(鍵に E7 を足す。答えは実体で確かめる前提) | `comparisonKey`・`ComparisonForm` |
| A | 別の綴りの下へ書き直す(解いた根の下のパスを、利用者の綴りの根の下へ) | `pathRespeller`・見張りの綴りの対応づけ |
| B | 項目の場所を解く(親だけ)/ 指す先を解く(全部)。止まる所は「触れてよいか」で渡す | 4 系統のリンクの解き方・`comparisonForms`・`onDiskSpelling` |
| B | 実体の値を読む(項目そのもの / 指す先) | ファイル番号を読む 4 か所 |


### 4.4 Unicode の正規化(依頼者の指摘、2026-12-13 に macOS 27・Swift 6.4 で確かめた)

同じ名前の NFC(`é` が 1 文字)と NFD(`e` + 結合文字)を比べた結果:

| 比べ方 | 同じと答えるか |
|---|---|
| Swift の `String` の `==`・`hasPrefix`・`Set`・`Dictionary`・`range(of:)` | 同じ |
| `URL` の `==`・`Set<URL>`、`NSString.hasPrefix` | 同じ |
| `NSString.isEqual`・`NSDictionary` のキー(`UserDefaults` から読んだ辞書の引き方と同じ) | 違う |
| バイト列(UTF-8)。SQLite の比較(SwiftData の `#Predicate`)・JSON・ファイル名を書く時はこれ | 違う |
| `folding(options: .caseInsensitive)` の結果 | 形が変わる(元のバイト列のままではない) |

窓口での扱い:
- **鍵は NFC にそろえてから持つ**(`precomposedStringWithCanonicalMapping`)。
  - 今は Swift の中で比べている所が大半なので、答えは変わらない。鍵が辞書・DB・JSON に入っても同じ答えになる。
  - 大文字小文字を畳む鍵は、畳んだあとで NFC にそろえる(`FileNameValidation.foldedForComparison` と同じ順)。
- **ファイルに触れる綴りは正規化しない**。
  - 開く・書く・表示する綴りは、受け取ったままを使う。正規化を区別するボリューム(SMB・exFAT の一部)では、形を変えると別の名前になって開けない(書き出しの名前の件と同じ方針)。
  - 鍵と綴りを分ける理由(§4.2)が、ここにもう 1 つ増える。
- **記録と状態(C)で記録をパスから引くときも、この鍵で引く**。
  - 今の `#Predicate { $0.bookID == id }` はバイト列で比べるので、NFC と NFD で届いた同じ本は別の行になる。
  - C の段で、関数ごとの答えの変化として扱う。

### 4.5 「違う」から「同じ」へ変わる所の一覧(段 A で変わるもの)

| 規則を決めている所 | 足される同値 | 使う機能 | 画面に出る変化 |
|---|---|---|---|
| `BookExistenceProbe.comparablePath`(`SecretFolderStore.comparable`・同期フォルダの鍵・`isSamePlace`) | E2 | シークレットフォルダの照合、同期の見直し、起動時の掃き出し | データ側の綴りで届いた本も、シークレットフォルダの中・同期フォルダの中と分かる |
| `FolderAccessStore.normalizedComponents` | E2 | フォルダの許可の範囲 | データ側の綴りで届いたパスも、許可の中と分かる(許可を求める表示が出なくなる) |
| `LastUsedFolderMemory.comparable` | E2 | 書き出し・読み込みのパネルの最初のフォルダ | ほぼ無し |
| `FinderReveal.isInTemporaryDirectory` | E2 | Finder で見せるときの一時コピーの判定 | ほぼ無し |
| `StorageUsageScanner.comparablePath` | E2・`/private/etc` | リソースモニタのディスクの内訳 | ほぼ無し |
| `MountTable.normalized` だけの所(`FileSystemChange.path(of:)`・一時コピーの判定ほか) | E2・E3・E5 | アプリの中の変更の知らせを受けた付け替え、一時コピー | 別の綴りで届いた移動・リネームにも追従する |
| `standardizedFileURL` だけの所(サイドパネル・横の本・落とした先・よく使う項目・切り取り・スマートライブラリ) | E2・E3(実在しないとき) | 同じ場所か・登録済みか | データ側の綴りで届いても同じ場所と分かる |
| `comparisonKey`(同じかもしれないか) | E3 | ファイル操作の重なりの候補 | 候補が増えるだけ。答えは実体で確かめるので変わらない |
| `AutoRename.canonicalPath`・`DirectoryProbe.comparablePath` | (NFC のバイト列だけ) | 自動リネーム、TCC の場所 | 無し |

どれも、本当に同じ項目を指す綴りの組でだけ答えが変わる。「同じ」から「違う」へ変わる所は無い(§4.2)。

### 4.6 段 A の範囲

- **新しい型 `PlaceKey`**(`Services/Identity/`): §4.3 の A の 3 つの問い。鍵は NFC で持つ。ファイルに触れない。
- **置き換え**:
  - §4.1 の規則を決めている所の本体を `PlaceKey` に替える。
  - 呼び出し元を、`PlaceKey` を直に使う形へ移す。同じ規則を持つ関数は消す。
  - 登録・表示の綴りには触れない。
- **テスト**:
  - 同値ごと(E1〜E5・E6・E7)
  - 「同じかもしれないか」
  - 綴りの書き直し
  - §4.5 の各行の前後の答え
- **範囲外**: B と C、保存の形、ファイルに触れる判定。

**段 A の実装(2026-12-13、作業ツリー `.claude/worktrees/stage-a`、ブランチ `identity-stage-a`。ビルドとテストのビルドは通った。テストは未実行)**

| 置き換えたもの | 置き換え先 |
|---|---|
| `AutoRename.canonicalPath`(2 つ) | `PlaceKey.spelling(of:)` |
| `FileOperationService.comparisonKey`・`spelledOutsideDataVolume`・`ComparisonForm` の鍵 | `PlaceKey.Candidate` |
| `FileOperationService.isSameItemOrInside`・`isSameEntry` の綴りの比べ | `PlaceKey`・`PlaceKey.Candidate`(lstat には元の書き方) |
| `BookExistenceProbe.comparablePath`・`isSamePlace` | `PlaceKey` |
| `SecretFolderStore.comparable`(`Matcher` は鍵の UTF-8 で比べる) | `PlaceKey` |
| `CollectionStore.DirectChildMatcher` の鍵、見つけた移動の判定 | `PlaceKey` |
| `FolderSettingBookmarks` の見つけた移動の判定 | `PlaceKey` |
| `FolderAccessStore.normalizedComponents` | `PlaceKey.isAtOrUnder(anyOf:)` |
| `LastUsedFolderMemory.comparable`・`FinderReveal.isInTemporaryDirectory`・`StorageUsageScanner.comparablePath`・`DirectoryProbe.comparablePath` | `PlaceKey` |
| `standardizedFileURL` で比べていた所(サイドパネル・横の本 2 か所・落とした先・切り取り・よく使う項目・スマートライブラリ・自動登録の欄) | `PlaceKey` |

登録・表示の綴りは変えていない(よく使う項目・スマートライブラリ・シークレットの登録)。

段 A から外して次へ回したもの:
- `MountTable.normalized` だけで比べている所(30 ファイル・90 か所)、`FileSystemChange` の照合、`FileCutClipboard.spellings`。
  - `FileSystemChange.relocatedPath` は、比べた結果から**新しい綴りを作って記録へ書く**。鍵で比べつつ綴りは元のまま返す作りが要るので、追従の段(C-3)と一緒にする。
  - §4.5 のこの行の変化(別の綴りで届いた移動への追従)は、そこで出る。
- `FileBrowserTreeWatchPlan.RootSpellings`・`SmartLibraryScanner.pathRespeller`・`FileOperationPreflight.checkNotInsideSource`・`AutoFolder.canonical`: リンクを解くので段 B へ回す(`PlaceKey.respell` は用意済み)。


## 要件

- R1: ファイル・フォルダの場所を文字列だけで比べる規則(同じ場所か・下にあるか・同じかもしれないか・綴りの書き直し)を、共通部品 `PlaceKey` の 1 か所にまとめる。窓口は §4.3 の A の 3 つの問いだけ。
- R2: §4.1 の規則を決めている所のうち、ファイルに触れないものを `PlaceKey` に置き換え、同じ規則を持つ関数を消す。§4.6 で次へ回したものは置き換えない。
- R3: 答えが変わるのは §4.5 の「違う」から「同じ」へ(本当に同じ項目を指す綴りの組)だけにする。「同じ」から「違う」へ変わる所を作らない。
- R4: 登録・表示・ファイルに触れる綴りは変えない(NFC にしない)。鍵は NFC にそろえて持つ。
- R5: 同値ごと・「同じかもしれないか」・綴りの書き直し・正規化(NFC と NFD のバイト列)のテストを足し、今のテストを通す。

## 見える振る舞い

- データ側の綴り(データ側の頭 `/System/Volumes/Data` の付いた形)で届いた本も、シークレットフォルダの中・同期フォルダの中・フォルダの許可の中と分かる。
- `/private/var`・`/private/tmp` と `/var`・`/tmp` の綴りの違いは、実在しないパスでも同じ場所と分かる。
- ほかの見える振る舞いは変わらない(§4.5 のとおり)。

## 未決

なし

## 合意する段

- 段: 同定・追従の共通部品 段 A(場所の鍵 PlaceKey)
- 範囲: qooViewer/Models/AutoRename.swift, qooViewer/Models/FileDropPlan.swift, qooViewer/Models/FileNameValidation.swift, qooViewer/Services/AutoRename/AutoRenameScanning.swift, qooViewer/Services/AutoRename/AutoRenameService.swift, qooViewer/Services/FileBrowser/DirectoryProbe.swift, qooViewer/Services/FileOperations/FileOperationService.swift, qooViewer/Services/FinderReveal.swift, qooViewer/Services/LastUsedFolderMemory.swift, qooViewer/Services/SiblingFinder.swift, qooViewer/Services/StorageUsageScanner.swift, qooViewer/ViewModels/AppState.swift, qooViewer/ViewModels/AutoRenameStore.swift, qooViewer/ViewModels/BookSavedDataEraser.swift, qooViewer/ViewModels/CollectionStore.swift, qooViewer/ViewModels/FavoriteLocationStore.swift, qooViewer/ViewModels/FileBrowserOperations.swift, qooViewer/ViewModels/FileBrowserState.swift, qooViewer/ViewModels/FolderAccessStore.swift, qooViewer/ViewModels/FolderSettingBookmarks.swift, qooViewer/ViewModels/SecretFolderStore.swift, qooViewer/ViewModels/SidePanelBrowserState.swift, qooViewer/ViewModels/SmartLibraryStore.swift, qooViewer/Views/AutoRename/AutoRenameSettingsWindow.swift, qooViewer/Views/FileBrowser/FileBrowserAutoRenameActions.swift, qooViewer/Views/Welcome/CollectionAutoFolderRow.swift, qooViewerTests/ExternalMoveTests.swift, qooViewerTests/FileBrowser/AutoRenameServiceTests.swift, qooViewerTests/FileBrowser/AutoRenameTests.swift, qooViewerTests/FileBrowser/FileBrowserAutoRenameMenuTests.swift, qooViewerTests/FileBrowser/FileSystemChangeTests.swift, qooViewerTests/FileOperations/FileOperationServiceTests.swift, qooViewerTests/LibraryBackupTests.swift, qooViewer/Services/Identity/*, qooViewerTests/Identity/*, .claude/plans/identity-minimal-design-2026-12-13.md, scripts/ledger/tables/*
- Bash: 許す

## 自分での点検

漏れ探し(台帳から): 関数の表で「揃える」とした関数と、素材を直に使う 131 関数(付録)から規則を決めている所を引き、§4.1 の表にした。
置き換えなかった所は §4.6 の「段 A から外して次へ回したもの」に書いた。そのほかに見つけた所:
- `FileBrowserTreePath.plan`・`index(of:in:)`(大文字小文字を区別せずに探すのは、見つからないときの 2 番目の探し方)
- `FileBrowserActions.isHomeTreeRoot`・`MangaBook.isTemporaryCopy`・`TemporaryCopyRegistry.key`

どれも `MountTable.normalized` だけで比べる所なので、同じ組に入れて次へ回す。

計画と差分の点検(私が読んだ):
- `isSameItemOrInside`: 鍵では `/private`・データ側の頭を外すので、lstat に使う切ったパスは元の書き方から作る(外した成分の数だけ先へずらす)。`.`・`..` を含み数が合わないときは、断る側(真)へ倒す。ファイル操作の URL には現れない。
- `SecretFolderStore.Matcher`: 鍵は NFC なので、UTF-8 のバイト列で比べてよい(前と同じ前提)。1 冊ごとに鍵を作る手間は、前の `comparablePath` より成分の分割の分だけ増える。5 万冊で確かめるのはテストの段で行う。
- 登録の綴り(よく使う項目・スマートライブラリ・シークレット)は変えず、比べる所だけを鍵にした。自動リネームの対象は前から揃えた綴りで記録していたので、その綴りを `PlaceKey.spelling(of:)` で作る(NFC にはしない)。違いは `.`・`..` を畳むことと、URL からファイルに触れずに作ること。
- 切り取りの記憶(`FileBrowserOperations.paths(of:)`)は鍵の文字列で持つ。ペーストボードへは書かない(確かめた)。

push 前の差分の点検(`31b9afcf` の全差分を私が読んだ。2026-12-13):
- `PlaceKey`: E1・E2・E3・E5・E6 は計画の §4.1 どおり。`Substring` の `==`・`hasPrefix` は正準等価で比べ、鍵は NFC なのでバイト列でも同じ答え。相対パスの鍵は `isAtOrUnder(anyOf:)` で祖先に当たらない(前と同じ)。
- `FolderAccessStore`: 前は `/private` を**すべて**外していた(E4)。今は var・tmp・etc だけ。差の出る組は実在しない(§4.1)。
- 見つけた不具合 1 件: `isSameItemOrInside` は `.`・`..` を含む書き方を「数が合わないとき」として扱うつもりだったが、鍵が畳むので外した数が正になり、guard を素通りして 1 段ずれた所を lstat した。`.`・`..` を含むなら確かめずに断る側へ倒すよう直した(この点検の後のコミット)。全テスト 2365 件が通った。
- 登録・表示の綴り、ファイルに触れる綴りは変えていない(差分に `spelling(of:)` を記録へ書く所は、自動リネームの対象と前の `canonicalPath` の所だけ)。

push する HEAD: `f043649f`(`31b9afcf` + 上の修正。修正の差分も読んだ)。

CI(実行 49076919532)で落ちた 4 組(DirectoryProbe・動画の先読み・インスペクタのタグ・1 冊のフォルダ)は 1 つの原因: `DirectoryProbe` で
本の側だけを鍵にし、保護下の一覧の側を素の文字列のまま比べていた(CI はサンドボックスの外で一時フォルダが `/private/var/…`。手元は
コンテナの中なので通っていた)。両側を鍵で比べるよう直した。差分の中のほかの比べ方は、両側とも同じ関数を通ることを確かめた
(`StorageUsageScanner`・切り取りの記憶・シークレットの `Matcher` ほか)。手元の全テスト 2365 件が通った。

push する HEAD: `c99af449`(上の DirectoryProbe の修正。差分を読んだ)。

台帳の表(CI 実行 49078855882 の資料から。差 0 を手元で確かめた): 消えた 11 関数・62 宣言・`ComparisonForm` の行を消し、`PlaceKey` の
ファイル・所有者・宣言・関数を足した。関数の判定は私が付けた。規則: 鍵の作り方を `PlaceKey` へ渡した関数は「揃える」を外して「比べる」
(または鍵を返すなら「鍵にする」)、揃えた綴りを記録・返す関数(自動リネームの対象・`spelling`・`respell`)は「揃える」のまま。

push する HEAD: `e04230df`(台帳の表の更新。差分を読んだ)。

## 引き継ぎ(2026-12-13 夜、段 A の終わり)―― `file-identity-handoff-2026-12-09.md` §0 より新しい

次にこの作業を続ける人(Claude を含む)向け。§0 の文書は段 A の合意の範囲の外なので書き換えていない。今の状態の正典はここ。

**今の状態**
- 段 A は `file-identity-library` の上で仕上がった。コミットは `31b9afcf`(本体)→ `f043649f`(`.`・`..` の守り)→ `c99af449`(`DirectoryProbe` の両側を鍵に)→ `e04230df`(台帳の表)。
- CI の実行 49080272653(`e04230df`)は Debug・Release・macOS 27 のすべてが成功し、台帳の差は 0。手元の全テスト 2365 件も通った。main へはまだ入れていない(PR は未作成)。
- CI の注記に出る ✗ 2 件(CoreData の `Persistent History (1) has to be truncated`)は、段 A の前の実行(49065044122)にも出ていたログの行で、テストの失敗ではない。出どころのテストは未確認で、段 A の範囲外。

**次の手**
1. 段 A を main へ入れるか(PR)を依頼者に尋ねる。main には仕上がった段だけ。
2. 次の段の計画を書いて合意を取る。候補は §3 の順で、まず §4.6 で回した A-2 の組を C-3 と一緒にするか、段 B を先にするか。
   - A-2 / C-3: `MountTable.normalized` だけで比べる所(30 ファイル・90 か所)、`FileSystemChange` の照合と `relocatedPath`、`FileCutClipboard.spellings`、
     `FileBrowserTreePath`・`isHomeTreeRoot`・`MangaBook.isTemporaryCopy`・`TemporaryCopyRegistry.key`。
   - B: `FileBrowserTreeWatchPlan.RootSpellings`・`SmartLibraryScanner.pathRespeller`・`checkNotInsideSource`・`AutoFolder.canonical`(リンクを解く所。`PlaceKey.respell` は用意済み)。
3. 計画を書くときは「## 合意する段」の範囲に、触るアプリのファイル・この種の文書・**`scripts/ledger/tables/*`**・引き継ぎの文書を最初から入れる
   (段 A では後から足して、合意を 3 回取り直した)。

**段 A で分かったこと(次の段でも同じ穴に落ちないように)**
- **比べる両側を同じ鍵にする。** 片側だけ `PlaceKey` にして、もう一方を素の文字列のまま比べると、手元(サンドボックスのコンテナの中で `/private` が現れない)では通り、
  CI(一時フォルダが `/private/var/…`)で落ちる。置き換えるときは比べる相手の出どころまで辿る。
- 文字列の鍵が `.`・`..` を畳むので、鍵と元の書き方の成分の数を合わせて使う所(`isSameItemOrInside`)はずれる。そうした所は畳む前の形を見る。
- このブランチは push で CI が動かない(`build.yml` の push は main だけ)。`gh workflow run build.yml --ref file-identity-library` で起動する。
- 台帳の表は CI の資料(artifact「resource-ledger」)から作る。`PlaceKey` の宣言を表に足すと、それを呼ぶ関数の鍵(値の区分・操作)が変わってもう一度差が出るので、
  `build-ledger.sh` は差 0 まで繰り返す。関数の判定の規則: 比べ方を `PlaceKey` に任せた関数は「比べる」(鍵を返すなら「鍵にする」)、揃えた綴りを記録・返す関数は「揃える」。
- scratchpad へ Bash で書くときは絶対パスを直に書く(`$S/…` のように変数で書くと、関門が書き先を範囲の外と読んで止める)。

## 付録: 素材を直に使う 131 関数と引き取り先(台帳 `fa95d315` から)

| # | 窓口 | 所 | 関数 | 素材 |
|---|---|---|---|---|
| 1 | A 場所の鍵 | `qooViewer/Models/AutoRename.swift:225` | `canonicalPath(_:)` | 綴り |
| 2 | A 場所の鍵 | `qooViewer/Models/AutoRename.swift:235` | `canonicalPath(of:)` | 綴り |
| 3 | C 記録と状態 | `qooViewer/Models/BookSequence.swift:63` | `resolve()` | 存在 |
| 4 | A 場所の鍵 | `qooViewer/Models/FileBrowserTreeWatchPlan.swift:39` | `make(rowPath:mountTable:)` | 綴り |
| 5 | B 実体の事実 | `qooViewer/Models/FileBrowserTreeWatchPlan.swift:68` | `resolvedWithoutTouchingRemoteVolumes(_:mountTable:)` | リンク,存在 |
| 6 | A 場所の鍵 | `qooViewer/Models/FileDropPlan.swift:71` | `path(of:)` | 綴り |
| 7 | 除外 | `qooViewer/Models/FileNameValidation.swift:112` | `foldedForComparison(_:)` | 綴り |
| 8 | 除外 | `qooViewer/Models/FileNameValidation.swift:45` | `validatedExactly(_:)` | 綴り |
| 9 | 除外 | `qooViewer/Services/AutoRename/AutoRenameScanning.swift:188` | `visit(_:recursive:plan:inUseKeys:takesSnapshots:isRegistered:isProtected:result:visited:)` | リンク,存在 |
| 10 | C 記録と状態 | `qooViewer/Services/AutoRename/AutoRenameScanning.swift:30` | `availability(_:mounts:)` | リンク,存在 |
| 11 | C 記録と状態 | `qooViewer/Services/AutoRename/AutoRenameService.swift:400` | `volumeAndBookmark(for:)` | ブックマーク |
| 12 | C 記録と状態 | `qooViewer/Services/AutoRename/AutoRenameService.swift:591` | `refreshMoveSuggestions(generation:)` | ブックマーク,ゴミ箱 |
| 13 | 除外 | `qooViewer/Services/AutoRename/AutoRenameService.swift:784` | `runPendingWork(generation:)` | リンク,存在 |
| 14 | 除外 | `qooViewer/Services/BookExportShared.swift:54` | `nfcNormalizedForExport(_:)` | 綴り |
| 15 | 除外 | `qooViewer/Services/BookLoader.swift:824` | `loadImageFilesSync(_:)` | 存在 |
| 16 | C 記録と状態 | `qooViewer/Services/BookLocationResolver.swift:149` | `saysNoSuchFile(_:scopedError:)` | ブックマーク |
| 17 | A 場所の鍵 | `qooViewer/Services/BookLocationResolver.swift:172` | `isVolumeAvailable(_:mountedVolumeUUIDs:)` | 綴り |
| 18 | B 実体の事実 | `qooViewer/Services/BookLocationResolver.swift:71` | `mountedVolumeUUIDs()` | ボリューム |
| 19 | C 記録と状態 | `qooViewer/Services/BookLocationResolver.swift:80` | `resolve(_:mountedVolumeUUIDs:)` | 存在 |
| 20 | C 記録と状態 | `qooViewer/Services/BookRelocation.swift:74` | `make(knownBookIDs:change:mounts:)` | ブックマーク,存在 |
| 21 | C 記録と状態 | `qooViewer/Services/BookSourceFacts.swift:67` | `makeBookmark(for:)` | ブックマーク |
| 22 | C 記録と状態 | `qooViewer/Services/BookURLResolver.swift:45` | `resolvedExistingURL(fromBookmark:)` | 存在 |
| 23 | C 記録と状態 | `qooViewer/Services/BookURLResolver.swift:50` | `resolvedURL(fromBookmark:bookID:)` | 存在 |
| 24 | C 記録と状態 | `qooViewer/Services/BookmarkResolution.swift:45` | `resolveOrThrow(_:purpose:)` | ブックマーク |
| 25 | 除外 | `qooViewer/Services/CentralDirectoryZipReader.swift:306` | `kind(path:versionMadeBy:external:)` | リンク |
| 26 | 除外 | `qooViewer/Services/CollectionCoverSourceStore.swift:218` | `sweepOrphans(keeping:now:)` | 存在 |
| 27 | 除外 | `qooViewer/Services/CollectionCoverSourceStore.swift:73` | `url(forFileName:)` | 綴り |
| 28 | 除外 | `qooViewer/Services/ComicInfoResolver.swift:79` | `lookupInFolder(_:)` | 存在 |
| 29 | B 実体の事実 | `qooViewer/Services/DirectoryBrowser.swift:293` | `mountedVolumeURLs()` | ボリューム |
| 30 | B 実体の事実 | `qooViewer/Services/DirectoryBrowser.swift:307` | `isVolumeRoot(_:)` | 綴り |
| 31 | 除外 | `qooViewer/Services/DroppedBooks.swift:26` | `single(_:order:)` | 存在 |
| 32 | 除外 | `qooViewer/Services/DroppedBooks.swift:71` | `booksIn(_:order:)` | 存在 |
| 33 | B 実体の事実 | `qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:151` | `info(of:)` | リンク |
| 34 | B 実体の事実 | `qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:167` | `target(of:bookmarkOptions:mayRead:)` | リンク |
| 35 | B 実体の事実 | `qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:182` | `targetOnce(of:bookmarkOptions:mayRead:)` | ブックマーク,リンク,存在 |
| 36 | B 実体の事実 | `qooViewer/Services/FileBrowser/FileBrowserLinkResolver.swift:217` | `walk(_:mayRead:maxHops:)` | リンク,存在 |
| 37 | 除外 | `qooViewer/Services/FileBrowser/FileBrowserListing.swift:151` | `entries(in:includesHidden:foldersOnly:)` | 存在 |
| 38 | B 実体の事実 | `qooViewer/Services/FileBrowser/FileBrowserListing.swift:238` | `volumeEntries(mountTable:)` | 綴り |
| 39 | C 記録と状態 | `qooViewer/Services/FileBrowser/FileBrowserListing.swift:330` | `nearestExistingAncestor(of:mountTable:)` | 存在 |
| 40 | B 実体の事実 | `qooViewer/Services/FileBrowser/FinderTagStore.swift:108` | `location(of:mounts:)` | 存在 |
| 41 | 除外 | `qooViewer/Services/FileBrowser/OpenWithApplications.swift:171` | `arrange(_:default:excludingBundleIdentifier:)` | 綴り |
| 42 | 除外 | `qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift:166` | `firstImageFile(inFolder:)` | リンク,存在 |
| 43 | B 実体の事実 | `qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailDiskCache.swift:25` | `of(_:mountTable:)` | ファイル番号,リンク,存在 |
| 44 | B 実体の事実 | `qooViewer/Services/FileNodeIdentifier.swift:64` | `current(for:)` | ボリューム |
| 45 | 除外 | `qooViewer/Services/FileOperations/ArchiveExtractor.swift:201` | `makeDirectories(_:under:made:)` | リンク,存在 |
| 46 | 除外 | `qooViewer/Services/FileOperations/ArchiveExtractor.swift:224` | `place(_:archive:into:placement:)` | リンク,存在 |
| 47 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationPreflight.swift:138` | `willBeCloned(items:destination:)` | ボリューム |
| 48 | 除外 | `qooViewer/Services/FileOperations/FileOperationPreflight.swift:149` | `walk(_:)` | リンク,綴り |
| 49 | 除外 | `qooViewer/Services/FileOperations/FileOperationPreflight.swift:254` | `nameBytesAtDestination(_:)` | 綴り |
| 50 | A 場所の鍵 | `qooViewer/Services/FileOperations/FileOperationPreflight.swift:284` | `checkNotInsideSource(_:destination:)` | リンク,綴り |
| 51 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationPreflight.swift:346` | `looksIdentical(source:destination:)` | リンク |
| 52 | 除外 | `qooViewer/Services/FileOperations/FileOperationService.swift:129` | `makeAlias(of:localization:)` | ブックマーク |
| 53 | A 場所の鍵 | `qooViewer/Services/FileOperations/FileOperationService.swift:1542` | `comparisonKey(_:)` | 綴り |
| 54 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationService.swift:1603` | `comparisonForms(of:resolvedParents:)` | リンク |
| 55 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationService.swift:1651` | `containsMountPoint(_:mounts:)` | リンク |
| 56 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationService.swift:1687` | `refersToSameEntry(_:_:)` | ファイル番号,リンク,存在 |
| 57 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationService.swift:199` | `isOnSameVolume(_:_:mounts:)` | リンク |
| 58 | 除外 | `qooViewer/Services/FileOperations/FileOperationService.swift:207` | `withLocksLifted(from:to:allowed:_:)` | リンク |
| 59 | 除外 | `qooViewer/Services/FileOperations/FileOperationService.swift:298` | `trash(_:unlockingLocked:)` | ゴミ箱 |
| 60 | A 場所の鍵 | `qooViewer/Services/FileOperations/FileOperationService.swift:628` | `preflight(items:destination:sink:isMove:allowsCloning:)` | 綴り |
| 61 | A 場所の鍵 | `qooViewer/Services/FileOperations/FileOperationService.swift:790` | `checkConflict(_:_:decision:isMove:placed:protectedPaths:environment:)` | 綴り |
| 62 | 除外 | `qooViewer/Services/FileOperations/FileOperationService.swift:904` | `carry(_:to:expectedIdentity:using:tracker:environment:)` | ゴミ箱 |
| 63 | B 実体の事実 | `qooViewer/Services/FileOperations/FileOperationTypes.swift:172` | `of(_:)` | ファイル番号,リンク,存在 |
| 64 | B 実体の事実 | `qooViewer/Services/FileOperations/MountTable.swift:119` | `isOnAnUnmountedVolume(_:)` | 綴り |
| 65 | B 実体の事実 | `qooViewer/Services/FileOperations/MountTable.swift:131` | `volumeIdentifier(_:)` | ボリューム |
| 66 | B 実体の事実 | `qooViewer/Services/FileOperations/MountTable.swift:42` | `current()` | ボリューム |
| 67 | B 実体の事実 | `qooViewer/Services/FileOperations/MountTable.swift:80` | `entry(containing:)` | 綴り |
| 68 | C 記録と状態 | `qooViewer/Services/FileOperations/ReplaceBackupJournal.swift:163` | `presence(of:mounts:)` | リンク,存在 |
| 69 | 除外 | `qooViewer/Services/FileOperations/TrashAvailability.swift:29` | `hasTrash(for:mounts:)` | ゴミ箱 |
| 70 | 除外 | `qooViewer/Services/FileOperations/ZipCompressor.swift:255` | `add(_:to:tracker:)` | リンク,存在 |
| 71 | 除外 | `qooViewer/Services/FileOperations/ZipCompressor.swift:56` | `collect(_:)` | リンク,綴り,存在 |
| 72 | A 場所の鍵 | `qooViewer/Services/FinderReveal.swift:149` | `isInTemporaryDirectory(_:)` | 綴り |
| 73 | C 記録と状態 | `qooViewer/Services/LastBookPresence.swift:35` | `probe(_:mounts:)` | 存在 |
| 74 | A 場所の鍵 | `qooViewer/Services/LastUsedFolderMemory.swift:109` | `comparable(_:)` | 綴り |
| 75 | C 記録と状態 | `qooViewer/Services/LastUsedFolderMemory.swift:64` | `remember(_:panelDirectory:)` | ブックマーク |
| 76 | C 記録と状態 | `qooViewer/Services/LibraryImportExportService.swift:1048` | `makePendingItems(for:)` | 存在 |
| 77 | C 記録と状態 | `qooViewer/Services/LibraryImportExportService.swift:251` | `locate(_:identifies:)` | 存在 |
| 78 | B 実体の事実 | `qooViewer/Services/NetworkVolumes/VolumeUnmounting.swift:16` | `unmountableMountPoints(of:mountTable:)` | 綴り |
| 79 | C 記録と状態 | `qooViewer/Services/SettingsBackup.swift:106` | `shouldImport(_:mounts:)` | 存在 |
| 80 | 除外 | `qooViewer/Services/ShelfCoverArchive.swift:65` | `write(entries:to:)` | 存在 |
| 81 | A 場所の鍵 | `qooViewer/Services/SiblingFinder.swift:130` | `identityPath(of:)` | 綴り |
| 82 | B 実体の事実 | `qooViewer/Services/SmartLibraryScanner.swift:52` | `pathRespeller(root:)` | リンク |
| 83 | B 実体の事実 | `qooViewer/Services/StagedFileSource.swift:548` | `key(for:)` | ファイル番号,存在 |
| 84 | A 場所の鍵 | `qooViewer/Services/StorageUsageScanner.swift:308` | `comparablePath(_:)` | 綴り |
| 85 | C 記録と状態 | `qooViewer/Services/StoredBookLocator.swift:49` | `resolveNow(_:purpose:)` | 存在 |
| 86 | A 場所の鍵 | `qooViewer/ViewModels/AppState.swift:2355` | `reloadSiblingBooks()` | 綴り |
| 87 | C 記録と状態 | `qooViewer/ViewModels/BookMetadataStore.swift:645` | `makeBookmarkData(for:)` | ブックマーク |
| 88 | A 場所の鍵 | `qooViewer/ViewModels/BookSavedDataEraser.swift:190` | `isSamePlace(recorded:resolved:)` | リンク |
| 89 | A 場所の鍵 | `qooViewer/ViewModels/BookSavedDataEraser.swift:198` | `comparablePath(_:)` | 綴り |
| 90 | C 記録と状態 | `qooViewer/ViewModels/BookSavedDataEraser.swift:52` | `evaluate()` | 存在 |
| 91 | C 記録と状態 | `qooViewer/ViewModels/BookSavedDataEraser.swift:83` | `locateAtRecordedPath()` | 存在 |
| 92 | C 記録と状態 | `qooViewer/ViewModels/CollectionStore.swift:1025` | `makePendingItem(for:)` | ブックマーク,存在 |
| 93 | C 記録と状態 | `qooViewer/ViewModels/CollectionStore.swift:1624` | `existingURL(fromBookmark:purpose:)` | 存在 |
| 94 | C 記録と状態 | `qooViewer/ViewModels/CollectionStore.swift:1896` | `syncFolderStatus(_:mounts:mountedVolumeUUIDs:)` | 存在 |
| 95 | A 場所の鍵 | `qooViewer/ViewModels/FavoriteLocationStore.swift:103` | `path(for:)` | 綴り |
| 96 | A 場所の鍵 | `qooViewer/ViewModels/FileBrowserOperations.swift:1049` | `paths(of:)` | 綴り |
| 97 | A 場所の鍵 | `qooViewer/ViewModels/FileBrowserState.swift:1349` | `isCut(_:)` | 綴り |
| 98 | B 実体の事実 | `qooViewer/ViewModels/FileBrowserState.swift:1654` | `watchedFolderSpellings(of:resolvingLinks:)` | リンク,綴り |
| 99 | A 場所の鍵 | `qooViewer/ViewModels/FileCutClipboard.swift:76` | `spellings(of:)` | 綴り |
| 100 | 除外(許可) | `qooViewer/ViewModels/FolderAccessStore.swift:202` | `add(url:)` | ブックマーク |
| 101 | A 場所の鍵 | `qooViewer/ViewModels/FolderAccessStore.swift:336` | `normalizedComponents(_:)` | 綴り |
| 102 | C 記録と状態 | `qooViewer/ViewModels/FolderSettingBookmarks.swift:27` | `sync(paths:)` | ブックマーク |
| 103 | C 記録と状態 | `qooViewer/ViewModels/LastActiveBookStore.swift:100` | `resolve(bookmarkData:)` | 存在 |
| 104 | C 記録と状態 | `qooViewer/ViewModels/LastActiveBookStore.swift:38` | `record(url:defaults:)` | ブックマーク |
| 105 | C 記録と状態 | `qooViewer/ViewModels/LayoutStore.swift:1002` | `resolvedExternalCoverURL(forBookID:)` | 存在 |
| 106 | C 記録と状態 | `qooViewer/ViewModels/LayoutStore.swift:180` | `resolvedURL(bookmarkData:bookID:purpose:)` | 存在 |
| 107 | C 記録と状態 | `qooViewer/ViewModels/LayoutStore.swift:742` | `externalCoverBookmarkData(for:)` | ブックマーク |
| 108 | C 記録と状態 | `qooViewer/ViewModels/RecentFilesStore.swift:206` | `prepareRecord(url:)` | ブックマーク |
| 109 | C 記録と状態 | `qooViewer/ViewModels/RecentFilesStore.swift:312` | `probeForOpening(_:recordedPath:)` | 存在 |
| 110 | C 記録と状態 | `qooViewer/ViewModels/RecentFilesStore.swift:737` | `revalidate(_:)` | 存在 |
| 111 | A 場所の鍵 | `qooViewer/ViewModels/SecretFolderStore.swift:123` | `add(_:)` | 綴り |
| 112 | A 場所の鍵 | `qooViewer/ViewModels/SidePanelBrowserState.swift:206` | `isSamePlace(_:_:)` | 綴り |
| 113 | A 場所の鍵 | `qooViewer/ViewModels/SmartLibraryStore.swift:176` | `containsFolder(_:)` | 綴り |
| 114 | A 場所の鍵 | `qooViewer/ViewModels/SmartLibraryStore.swift:182` | `addFolder(_:)` | 綴り |
| 115 | A 場所の鍵 | `qooViewer/Views/FileBrowser/FileBrowserGoMenu.swift:272` | `resolve(_:home:)` | 綴り |
| 116 | A 場所の鍵 | `qooViewer/Views/FileBrowser/FileBrowserSecretFolderActions.swift:30` | `toggleSecretFolder(_:)` | 綴り |
| 117 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1321` | `outlineView(_:viewFor:item:)` | 綴り |
| 118 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1646` | `isUnmounting(_:)` | 綴り |
| 119 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:1756` | `volumeEntry(for:)` | 綴り |
| 120 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserTreeView.swift:968` | `reloadVolumes()` | 綴り |
| 121 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift:19` | `canEject(_:)` | 綴り |
| 122 | B 実体の事実 | `qooViewer/Views/FileBrowser/FileBrowserVolumeActions.swift:24` | `ejectVolume(_:)` | 綴り |
| 123 | C 記録と状態 | `qooViewer/Views/MetadataEditor/MetadataEditorView.swift:1199` | `showInFinder(_:)` | 存在 |
| 124 | A 場所の鍵 | `qooViewer/Views/SecretFolderSettingsView.swift:261` | `addFolders()` | 綴り |
| 125 | C 記録と状態 | `qooViewer/Views/SidePanelView.swift:1492` | `withRevealTarget(for:_:)` | 存在 |
| 126 | A 場所の鍵 | `qooViewer/Views/SidePanelView.swift:930` | `secretFolderItem(for:)` | 綴り |
| 127 | 除外 | `qooViewer/Views/ViewerView.swift:1144` | `cleanUpExportedBook(format:)` | 綴り |
| 128 | A 場所の鍵 | `qooViewer/Views/Welcome/CollectionAutoFolderRow.swift:208` | `panelStartDirectory()` | 綴り |
| 129 | C 記録と状態 | `qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:318` | `readSmartBook(_:mounts:)` | 存在 |
| 130 | C 記録と状態 | `qooViewer/Views/Welcome/Inspector/HomeInspectorBookView.swift:338` | `readCollectionItem(bookmark:recordedPath:)` | 存在 |
| 131 | C 記録と状態 | `qooViewer/Views/Welcome/SmartLibrary/SmartBookOpenProbe.swift:28` | `presence(atPath:mounts:)` | 存在 |
