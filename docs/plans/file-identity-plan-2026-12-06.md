# ファイル・フォルダの同定と追従: 実装計画(引き継ぎ用)

2026-12-06。仕様は `file-identity-spec-2026-12-06.md`(利用者と合意済み)。この文書は、その仕様を実装する人(別のセッションを含む)が、
この文書と下の 3 つだけを読めば着手できるように書いた計画。

| 文書 | 中身 |
|---|---|
| `file-identity-spec-2026-12-06.md` | **仕様**(記録・登録・判定・状況ごとの画面・付け替え・「場所を指定…」・一覧・必ず動く場面・範囲外)。実装とレビューの基準はこれ |
| `file-identity-review-2026-12-06.md` | 外部の作法との照合、**実測の結果(§4)**、決定(§5) |
| `file-identity-inventory-2026-12-06.md` | 今のコードの洗い出し(どこに何が在るか。ファイル:行は調査時点のもの) |

名前(型・関数・ファイル)は案。実装のときに、周りの命名に合わせて変えてよい。**仕様に無い状態・分岐・設定を足したくなったら、足さずに
止まって利用者に相談する**(§0 の決まり)。

## 0. 決まり(着手の前に読む)

利用者が 2026-12-06 に決めたこと。CLAUDE.md の「Working conventions」と、メモリ(`no-per-feature-path-management`、
`design-for-realistic-use-not-rare-cases`、`verify-existing-spec-before-implementing`、`weigh-real-harm-before-adding-guards`)にも在る。

1. **各機能が個別にパス・同定・判定・追従を持つコードを書かない。** 必ず共通の部品(§1)を通す。部品に無いものが要るなら、機能の
   中に書かず、部品を広げる案を出して合意を取る。
2. **同じファイル・フォルダの情報を、複数の場所に分けて記録しない。**
3. **まれな場面のために仕様を複雑にしない。** 仕様の §9(範囲外)に当たる指摘は、直さない。どうしても扱うなら、何も変更せず一覧で
   見せる。制限の多い組み合わせは、登録を断る。
4. **実装が複雑になりそうなら、前提がおかしい。** 手を止めて、何が複雑にしているかを利用者に見せる。
5. 絶対に誤って消してはいけないのはユーザーデータ(ファイルと、本ごとの保存データ)。コレクションの登録・履歴・設定の一覧は
   アプリの中の情報。
6. 作業の作法: 段(§3〜)ごとに、テスト全体と `scripts/ci/check-all.sh` を通してコミットする(英語、1 行目に要約)。push は
   指示があるときだけ。レビューの指摘は、仕様のどの行か・既存の仕組みがもう扱っていないか・同じ箇所の何回目かを書いてから直す
   (同じ箇所の 2 回目は直さずに報告)。
7. 実機・使い捨てボリュームでの実測は、道具と手順を先に全部用意し、出うるダイアログと押し方を書いてから 1 本ずつ走らせる。
   **exFAT・FAT32 の上では、削除・rmdir・リンク・エイリアス・拡張属性の書き込みをしない**(rmdir がカーネルで止まった件)。
   ファイルを選ぶダイアログは自動操作しない。蔵書の名前を、コード・文書・ログ・コミットのどこにも書かない。

### 作業の場所

- ブランチ: **`home-left-pane` の上に積む**(2026-12-06、利用者の決定)。同期フォルダの判定(`syncFolderStatus`・`autoFolderVolume`・
  `AutoFolder`)は、この計画の段 5 で作り直す。push は指示があるときだけ。
- 保存データの世代: `StoreSchemaGuard.generations` の最新は 7(未リリース。`autoFolderSyncs`・`autoFolderVolume`)。モデルを変える
  たびに世代を足す(`StoreSchemaGuardTests` が落として知らせる)。

## 1. 作るもの(全体)

```
Services/FileIdentity/        メインアクターの外で動く、状態を持たない部品(nonisolated。ブロッキングするので FileIO の上で呼ぶ)
  FileIdentity.swift            実体のパス・種類の見分け・ゴミ箱・ボリュームの見分け
  FileRegistration.swift        登録の確かめ(仕様 §2)
  FileJudgement.swift           判定(仕様 §3)
Models/FileRecord.swift       同定の記録(@Model)
ViewModels/FileIdentity/
  FileRecordStore.swift         記録の表の持ち主(@MainActor。ほかのストアと同じ ModelContext)。登録・状況の公開・付け替え・掃除
  FileLocating.swift            「場所を指定…」(仕様 §6)。パネル → 確かめ → 付け替え
Views/FileIdentity/
  MissingItemsSheet.swift       見つからないものの一覧(既存の MissingBooksCleanupSheet を広げる。仕様 §7)
```

依存の向き: 各機能(ストア・画面)→ `FileRecordStore` → `Services/FileIdentity`。`FileRecordStore` は `AppStores` が 1 つ作り、
`Dependencies` 経由で渡す(テストは `AppStoresHarness` / `InMemoryLibrary` が自分のものを作る。`isRunningTests` で分けない)。

### 1-1. 記録(`FileRecord`)

```swift
@Model final class FileRecord {
    var path: String            // 実体のパス。鍵(ストアが 1 パス 1 行を保つ。@Attribute(.unique) は付けない ―― CLAUDE.md)
    var bookmarkData: Data?     // スコープ付き。付け替えたら取り直す
    var inodeNumber: Int64?     // 番号が永続するボリュームでだけ入れる(volumeSupportsPersistentIDsKey)
    var volumeUUID: String?     // 同上(inode と組で、目の前のファイルから記録を引く鍵)
    var isDirectory: Bool
    var updatedAt: Date
}
```

- 既存の `FileNodeIdentifier`(inode + デバイス番号 + UUID)のうち、デバイス番号は使わない(マウント順で変わる ―― docs/06)。
- ボリュームの名前・UUID・最後のパスが要るときは、`URL.resourceValues(forKeys:fromBookmarkData:)` で読む(取り外している間も読める ――
  実測 §4-1)。
- 本の鍵(`bookID`)は今までどおりパスの文字列。**`bookID` == `FileRecord.path`**。行の側は記録への参照を持たない(パスで引く)。

### 1-2. 部品の形(案)

```swift
nonisolated enum FileIdentity {
    /// 実体のパス(canonicalPathKey)。得られなければ nil。
    static func canonicalPath(of url: URL) -> String?
    static func isInTrash(_ url: URL) -> Bool                       // 既存の BookLocationResolver.isInTrash を移す
    static func supportsPersistentIDs(_ url: URL) -> Bool           // volumeSupportsPersistentIDsKey
    /// ブックマークが覚えているボリュームが、今つながっているか(UUID、無ければマウント先。MountTable を使う)。
    static func isVolumeConnected(bookmark: Data?, recordedPath: String, mounts: MountTable) -> Bool
}

nonisolated enum FileRegistration {
    enum Refusal: Sendable, Equatable { case symbolicLink, alias, inTrash }
    struct Facts: Sendable { var path: String; var isDirectory: Bool; var bookmark: Data?; var inode: Int64?; var volumeUUID: String? }
    enum Outcome: Sendable { case accepted(Facts), refused(Refusal), notFound }
    /// 仕様 §2 の 1〜3。**システムが渡した URL**(パネル・ドロップ・開く・列挙)をそのまま受け取り、ブックマークはその URL から作る
    /// (パスから組み立てた URL でスコープ付きのブックマークを作ると失敗する ―― review §1-1)。
    static func inspect(_ url: URL, makesBookmark: Bool) -> Outcome
}

nonisolated enum FileJudgement {
    enum Status: Sendable, Equatable {
        case present                      // 仕様 §3 の 1
        case respelled(String)            // 1 で、実体のパスが記録と綴りだけ違った(その場で付け替える)
        case moved(to: URL, bookmark: Data?)   // 2。取り直したブックマークを添える
        case inTrash                      // 2
        case offline, missing             // 3
        case unverifiable                 // 許可が無い
    }
    struct Probe: Sendable { var path: String; var isDirectory: Bool; var bookmark: Data? }
    static func judge(_ probe: Probe, mounts: MountTable) -> Status
}

@MainActor final class FileRecordStore: ObservableObject {
    /// 登録(仕様 §2 の 4)。FileIO の上で inspect した結果を受けて、記録を返す(在ればそれ)。
    func register(_ facts: FileRegistration.Facts) -> FileRecord
    func record(forPath path: String) -> FileRecord?
    /// 目の前のファイル(inode + UUID)から記録を引く(番号が永続するボリュームだけ)。
    func record(inode: Int64, volumeUUID: String) -> FileRecord?
    /// いまの状況(まだ確かめていなければ nil)。画面はこれを読む。
    @Published private(set) var statusByPath: [String: FileJudgement.Status]
    /// 確かめを頼む(契機は仕様 §3。走っている間に頼まれたら、終わってからもう 1 回)。
    func scheduleJudgement(paths: Set<String>? = nil)
    /// 付け替えの入口(仕様 §5)。アプリの操作・判定・「場所を指定…」のすべてがここを通る。
    func relocate(_ change: FileSystemChange)
    /// どこからも指されていない記録を消す(起動時に 1 回)。
    func pruneUnreferenced(keeping paths: Set<String>)
}
```

- 判定が返した `respelled` / `moved` は、`FileRecordStore` が `FileSystemChange.foundOutsideTheApp` に組んで **`FileSystemChangeCenter` へ
  流す**(いまは流れていない ―― inventory §3)。受け手(`AppStores.handleFileSystemChange` ほか)は、アプリ内の移動と同じ道で受ける。
  `AppStores.handleFileSystemChange` の先頭で `FileRecordStore` の表を書き換え、最後に、付け替えた記録のブックマークを取り直す。
- 付け替えの直列化: いまの `BookRecordRelocator.tail`(前の付け替えが済んでから次)と同じ並べ方に、判定の結果の反映も乗せる
  (判定の最中にパスが変わった記録には、その回の結果を当てない ―― いまの `recordedPaths` の比べ方と同じ)。

## 2. 段 0: サンドボックスの中の実測(コードを書く前)

実測(review §4)はサンドボックスの外でやった。アプリの中で違いうる点を、探査アプリで測る(作り方は docs/12「サンドボックスの
許可を測る探査アプリ」とメモリ `finder-tags-in-sandbox-measured`: Release と同じ entitlement で署名した LSUIElement の .app に、
`open -n -g -j -W --stdout … -a App 対象` で渡す。ファイルを選ぶダイアログは使わない)。

| 測ること | 分かれ目 |
|---|---|
| 渡されたファイル 1 個(親フォルダの許可は無い)に `canonicalPathKey` が答えるか。途中にリンクがあるとき、実体のパスを返すか | 答えない → 登録は「渡されたパスのまま」(仕様 §2 の 3 の但し書き)。判定の 1 段目は、`canonicalPathKey` が nil のとき `fileExists`(スコープを開けて)へ落とす |
| 許可のあるフォルダの下の項目に対する `canonicalPathKey`・lstat | 同上 |
| スコープ付きブックマークの解決の速さ(100 個・1,000 個。`ScopedBookmarkAgent` 経由) | 遅くても、解くのはパスに無かった物だけなので方針は変わらない。数値を docs に残す |
| リンクそのもの・エイリアスを `open` で渡したときに届く URL(リンクのままか、行き先か) | どちらでも `inspect` が物を見て断る。記録だけ残す |
| ゴミ箱の中の物を渡したとき、`isInTrash` が当たるか | ― |

測ったら review §4 に追記してコミットする。**済み(2026-12-06、review §4-8)。**

## 3. 段 1: 土台(動きは変えない)

やること:
1. `FileRecord` を足す(`QooViewerApp.modelTypes`、`StoreSchemaGuard.generations` に世代を 1 行、`StorePersistenceTests` に開き直しの
   テスト)。
2. `Services/FileIdentity` の 3 つを作る。既存から移すもの: `BookLocationResolver.isInTrash`、`FileNodeIdentifier.current` のうち
   inode と UUID の取り方(番号が永続するボリュームだけ値を入れる形に)。
3. `FileRecordStore` を作り、`AppStores` / `Dependencies` / `AppStoresHarness` / `InMemoryLibrary` に入れる。
4. **写し取り**(起動時に 1 回。印は UserDefaults ではなく「表が空で、既存の行が在る」で決める ―― 保存データの読み込み直しにも効く):
   既存の行から記録を作る。ファイルには触らない(DB だけ)。
   - 本: `KnownBooks.collect` の全パス。ブックマークは、その本の行(コレクション → レイアウト → メタデータ → ブックマークの順)の
     うち最初に在るもの。inode + UUID は、UUID を持つ行から。
   - フォルダ: 自動登録フォルダ・スマートライブラリの対象・シークレットフォルダ(ブックマークは `FolderSettingBookmarks`)、
     よく使う項目(ブックマーク無し)、自動リネームの対象(自前のブックマークはスコープ無しなので写さない。次に在るのを見たときに取る)。
   - 履歴: パスとブックマーク。
   綴りの直し(リンク越し・大小文字)は写し取りではやらない。段 2 以降で判定が回り始めると、1 段目が直す。
5. この段では、どの機能もまだ記録を読まない(動きは変わらない)。

テスト(Swift Testing。`qooViewerTests/FileIdentity/`):
- `inspect`: 普通のファイル・フォルダ / リンクそのもの(断る)/ 途中にリンクがあるパス(実体のパス)/ エイリアス(断る)/
  大小文字の違う綴り(ディスクの綴り)/ 無い物(notFound)。`TemporaryDirectory` の上で。
- `judge`: 在る / 名前を変えた(動いた)/ 消した(見つからない)/ 綴りだけ違う(respelled)。**使い捨てボリューム**
  (`DisposableVolume`: スキームが付ける APFS・exFAT・FAT32)の上で、APFS は「動いた」、exFAT・FAT32 は「見つからない」になることも
  確かめる(exFAT・FAT32 では削除・rmdir をしない。作成・改名だけ)。テストホストはサンドボックスの中なので、ブックマークが
  作れない場合は、その旨を記して判定の 1・3 段だけを確かめる(段 0 の結果で決める)。
- `FileRecordStore`: 登録の重複(同じパスは 1 行)、inode から引く、付け替え(フォルダの下もまとめて)、掃除、写し取り(4 つの表の行から)。

完了の条件: テスト全体が通る。アプリの動きが変わっていない(制御口の `state` が段の前後で同じ ―― `scripts/ci/smoke-control-port.py`)。

**実装の記録(2026-12-06)**: テスト全体(2,376)・`check-all.sh`・Release の警告ゼロのビルドが通った。上の案から変えた所:
- 状態を持たない部品の名前は `FileIdentityChecks`(`FileIdentity` はファイル操作の確かめの型として既にある ―― FileOperationTypes.swift)。
- `record(inode:volumeUUID:)` は `record(node: FileIdentityChecks.PersistentNode)`。`Status.moved` の行き先は URL ではなく実体のパスの文字列。
- 判定: 1 段目の lstat が `EACCES` / `EPERM` で、2 段目も解けなければ「確かめられない」。
- 付け替え(`relocate`)はこの段から `AppStores.handleFileSystemChange` の先頭につないだ(記録の表だけを書き換える。動きは変わらない)。
  判定が見つけた移動は `onFoundRelocations` が nil の間は流さない(段 2 でつなぐ)。
- 写し取りは `runsLaunchSweeps` のときだけ(テストホストは Debug の保存データに書かない)。
- 制御口の煙試験(`smoke-control-port.py`)は手元では流していない(Debug の実データで機能の ON/OFF を切り替えるため)。CI が流す。

## 4. 段 2: コレクションの本

いちばん大きい利用者(全冊の確かめ)から移す。

やること:
- `CollectionStore.makePendingItem(s)` → `FileRegistration.inspect` + `FileRecordStore.register`。断られた本は入れず、数を知らせる
  (既存のシークレットフォルダの本の知らせ `secretBooksNotAddedMessage` と同じ形)。
- `scheduleExistenceRefresh` の中身 → `FileRecordStore.scheduleJudgement`。`locationByItemID`(`BookLocation`)は、
  `statusByPath[item.bookID]` から読む形にする。対応: present → found、missing → missing、inTrash →(今の「missing + ゴミ箱の印」)、
  offline → volumeUnavailable、unverifiable → unreachable。**画面は変えない**(淡色・知らせの文言は今のまま)。
- `reportBooksFoundAtNewPaths` / `onBooksFoundAtNewPaths` / `relocateFoundLocations` → 消す(付け替えは `FileRecordStore` が流す)。
- 日付の読み取り(`BookFileDates`)は判定と別の仕事なので、今の場所に残す(「在る」と分かった物だけ読む)。

消すもの: `BookLocationResolver`(`isInTrash` は移動済み)、`CollectionItemOpenProbe` の中の独自の判定(開く前は
`scheduleJudgement(paths: [そのパス])` の結果を待つ。繋ぎに行く開き方 ―― `.userOpen` ―― は「開く」の操作として残す)。

テスト: 既存の `CollectionStoreTests` / `CollectionAutoFolderScanTests` / `ExternalMoveTests` の該当分が通ること。リンク越しに
登録した本が行き来しないこと(inventory §5 の S1)を足す。

実機で確かめること(使い捨てボリューム・合成名): コレクションの本を Finder で改名 → アプリへ切り替え → 付いてくる。別ボリュームへ
移す → 淡色。外付けを取り外す → 淡色、繋ぐ → 戻る。1 万冊のコレクションで、切り替えの確かめの所要(前後で比べる)。

## 5. 段 3: 本を開く・保存データだけの本

やること:
- `AppState.open` の `BookSourceFacts.probe` → `FileRegistration.inspect`。
  - 断られた(リンクそのもの・エイリアス・ゴミ箱の中): `MangaBook.leavesNoRecord` の条件に足す(`isUnregistrable` のような旗を 1 つ。
    仕様 §2 の表)。開くこと自体は今のまま。
  - 受けた: **`bookID` に実体のパスを使う**(`BookLoader` が `id: url.path` としている所へ、確かめ済みのパスを渡す)。フォルダの本の
    ページの鍵も実体のパスの下に揃う(列挙が返すパスと同じ綴りになる ―― inventory §1-2 の食い違いが消える)。
- `reconcileBookIDIfMoved`(4 つのストア)→ `FileRecordStore.record(inode:volumeUUID:)` で古い記録を引き、在れば `relocate` へ。
  4 つの写しは消す。
- 4 つのストアが行にブックマーク・識別子を書く所(`BookSourceFacts` を渡している所、`backfillFileNodeIdentifier`)→ 書かない。
  読む所(`bookmarkDataCandidates`、`anyBookmarkData`、`resolvedURL`)→ `FileRecordStore` から。
- `ExternalMoveSweeper`、メタデータの編集の `relocateMovedBooks`、`BookExistenceProbe.locateAtRecordedPath` 系 → 消して、
  `statusByPath` を読む。掃除のウインドウ(`LibraryCleanupViewModel`)とメタデータの編集の「見つからない」も同じ。
  本でないフォルダの掃除(`NonBookFolderSweeper` / `isNonBookFolder`)は同定ではないので残す。
- `StoredBookLocator` / `BookURLResolver` / `LayoutStore.resolvedURL` → `FileRecordStore` の 1 つの口
  (`resolveForUse(path:purpose:)`: 判定して、在る・動いたなら URL を返す。スコープを開けるのは呼ぶ側の今の作法のまま)。

テスト: `ReadingStateReplacementTests`・`ExternalMoveTests`・`FeatureTogglePersistenceTests` ほか、開く経路のテストが通ること。
リンク越しに開いた本が実体のパスで記録されること、リンクそのもの・ゴミ箱の中の本が記録を残さないこと、APFS で改名した本を開くと
保存データが付いてくること、exFAT では付いてこない(新しい本として開く)ことを足す。

注意: `bookID` が実体のパスに変わると、既存の保存データ(リンク越しの綴り)と食い違う。判定の 1 段目(`respelled`)が付け替えるが、
**本を開く経路でも、開く前に「渡されたパスの記録」を引いて、実体のパスと違えば付け替えてから開く**(1 か所。`register` の中)。

## 6. 段 4: 「場所を指定…」と一覧

やること:
- `FileLocating.locate(path:isDirectory:)`: `WindowSheet.beginChoosing` のパネル(初期位置は、ブックマークのデータの最後のパスの、
  在るいちばん近い上のフォルダ)→ 種類の確かめ → `inspect`(断る場合は理由)→ `relocate(old → new)`。本 1 冊のときだけ、同じ
  フォルダに在った見つからない本で、新しいフォルダに同じ名前で在るものを数え、在れば一覧つきで 1 回尋ねる。
- 出す所(仕様 §4 の太字): コレクションの本の「見つかりません」の知らせ(ボタンを足す。`WindowSheet.runAsFinderDialog` の既存の形)、
  掃除のウインドウとメタデータの編集の行、フォルダの設定の各画面(段 5・6 で足す)。
- 一覧: `MissingBooksCleanupSheet` を広げる(行に「場所を指定…」、フォルダの設定の節)。ホームのメニューに「見つからない項目…」
  (`HomeMenuDirectoryStore` と同じく、値の写しで淡色を決める ―― メニューバーの決まり、docs/09)。
- シークレットウインドウでは淡色。取り消しの対象にしない(仕様 §6)。
- 文言は String Catalog へ(英語 + 日本語。用語はメモリ `ui-terminology-glossary`)。ダイアログは docs/09「ダイアログとシートの作法」。

テスト: 付け替えの結果(本 1 冊・フォルダ・「ほかの N 冊」)、断る場合、シークレットウインドウ。パネルは `SheetScripting.$responder`
で答える。画面は実機で、普通の本と並べて目で見る(メモリ `verify-every-surface-the-change-touches`)。

## 7. 段 5: フォルダの設定(自動登録・同期・スマートライブラリ・シークレット・よく使う項目)

やること:
- 設定を書く入口 → `inspect` + `register`(自動登録フォルダの `AutoFolder.canonical` はこれに置き換えて消す)。
- 同期フォルダの状況(`syncFolderStatus`・`SyncFolderProbe`・`autoFolderVolume`・`recordSyncFolderVolumes`・`syncFolderBookmark`・
  `syncFolderIsAccessible`)→ `statusByPath[フォルダ]` を読む。同期の確認の一覧(`syncReviewItems`)は、フォルダが present のとき
  だけ本を尋ねる、missing のときフォルダを候補にする、という今の決まりのまま、材料を共通の状況に替える。
  `DirectChildMatcher` は、両方が実体のパスになるので、親のパスの文字列の一致だけにできる。
- `FolderSettingBookmarks` と `followFolderSettingsMovedOutsideTheApp` → 消す(判定が見つけて、同じ知らせで流れる)。
- よく使う項目: 記録を持つ(ブックマークが付く)ので、外の移動に付いていく。行の印と「場所を指定…」。
- スマートライブラリの対象・シークレットフォルダの一覧に、見つからない印と「場所を指定…」。
- シークレットフォルダの照合(`SecretFolderStore.Matcher`): 設定も本も実体のパスになるので、今の比べ方のまま漏れが無くなる
  (inventory §5 の S2)。比べ方は変えない。

テスト: `CollectionAutoFolderScanTests` の同期の場面(仕様の「必ず動く場面」)、`SecretFolder*Tests`、`SmartLibraryTests`、
`FavoriteLocation*Tests`。リンク越しに設定したフォルダが実体のパスになること。

## 8. 段 6: 自動リネーム

やること: 対象の `bookmark`・`volumeUUID` と `AutoRenameTargetProbe` の同定の部分(未接続・ボリュームの照合・在るか)→ 共通の状況。
移動の提案(`moveSuggestions`)→ 消す。動いた対象は付け替えたうえで、既存の確認待ち(`awaitsReviewAfterImport` と同じ扱いの旗。
名前は `awaitsReview` へ広げる)にする。「よく使う項目の配下」「ネットワークは対象外」「許可」の確かめは、この機能の決まりなので残す。
活動記録(元の名前へ戻す)の同定(`FileIdentity` ―― ファイル操作の型)は、ファイル操作の確かめなので残す。

テスト: `AutoRename*Tests`。実機: 対象フォルダを Finder で改名 → 付いていき、確認待ちになる。

## 9. 段 7: アプリの控え(履歴・直前の本・最後に開いていた本・書き出し先)

やること: 履歴・最後に開いていた本のブックマークを記録から読む(履歴の行はパスと種類だけにする。旧形式の写し
`recentBookBookmarks` を書くのもやめる)。裏の確かめ直しは共通の判定(動いた → 付け替えの知らせで履歴のパスも直る、
見つからない・ゴミ箱の中 → 行を落とす、未接続 → 残す)。開くときの確かめ(`resolveForOpening`)は、理由の文言を今のまま、材料を共通の
状況に。`LastBookPresence` → 状況を読む。書き出し先(`LastUsedFolderMemory`)は、フォルダの記録 + 「どの用途か」の鍵だけにする。

注意: 履歴の「許可が無い → 行を消す」(今の開くときの動き)は、状況の「確かめられない」になる。行は残す(消すのは見つからない・
ゴミ箱の中だけ)。

## 10. 段 8: 保存データの書き出し・読み込み

形(`QooLibraryExportFile`、`formatVersion` 7)は変えない。本ごとの inode・ボリューム UUID は記録から書く(デバイス番号は書かない
か 0)。読み込みは、JSON の inode + UUID で `FileRecordStore.record(inode:volumeUUID:)` を引き、無ければ JSON のパスを `inspect`
して `register`。リンク・ゴミ箱なら読み込まない(仕様 §2)。フォルダの設定のパスは `BackupFolderPaths.shouldImport` の決まりのまま、
在るものは `inspect` を通す。記録の表そのものは書き出さない(その Mac でのブックマークなので)。

## 11. 段 9: 片付け

- 4 つの表の `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID` の列、`BookCollection.autoFolderVolume` を消す
  (世代を足す。軽量マイグレーションで落ちる。**消す前に、1 つ前の版で作ったストアから写し取りが済むことを、使い捨てのストアで
  確かめる** ―― `DisposableStore`)。`BookLayoutSettings.externalCoverBookmarkData` は本ではない画像への参照なので、記録の表へ
  移す(画像のファイルも記録を 1 つ持つ)。
- 使わなくなった型・関数(仕様 §11 の一覧)を消す。パスの比べ方の写しは、同定に使っていたものだけ消す(ファイル操作の衝突・
  ファイルブラウザの表示の綴りは残す)。
- 文書: docs/06(保存データ)・docs/10(サンドボックスとブックマーク)・docs/14・docs/15・docs/08・docs/12(実測の道具)・
  CLAUDE.md(該当の段落を、共通の部品の説明に置き換える)。MANUAL・CHANGELOG は、仕様 §10 の「今と変わること」を利用者向けに。
- `docs/plans/` の 4 つの文書の先頭に「実装済み。今の形は docs/◯◯」と書く。

## 12. 段 10: フォルダのアクセス許可(別に決める)

許可(`FolderAccessStore`)はスコープ付きブックマークそのもの。フォルダの記録のブックマークと 2 か所になっている。寄せ方の案
(「許可」は、フォルダの記録のうち開けたままにするものの印にする)を、ほかの段が済んでから利用者に見せて決める。それまでは触らない。

## 13. 段ごとの確かめ(共通)

1. `xcodebuild … test`(署名つき。Debug のアプリを先に終了しておく)と `scripts/ci/check-all.sh`。
2. 変えた機能を、Debug の制御口(`scripts/dev/qoo-debug-control.py`)と使い捨てボリュームで動かす。手順と道具を先に書き、
   出うるダイアログを書いてから。
3. レビュー(`/code-review`)は、仕様に照らして振り分ける(§0 の 6)。
4. コミット。

## 14. 分かっている不確かさ

| 事柄 | いつ分かるか | 分かれ目 |
|---|---|---|
| ~~サンドボックスの中の `canonicalPathKey`~~ | 段 0(済み。review §4-8) | 許可の無いパスにも答える。分かれ目は要らない |
| テストホスト(サンドボックス)の中でスコープ付きブックマークが作れるか | 段 1 | 作れなければ、判定の 2 段目のテストは素のブックマークで(部品はオプションを引数で受ける) |
| NAS を繋ぎ直した後・別の場所に付いた後のブックマーク | 利用者の NAS で、段 2 の実機確認のとき | 解けなければ「見つからない」→ フォルダを 1 つ「場所を指定…」(仕様 §8 に既に書いてある) |
| スコープ付きブックマークの作成が NAS で 1 個 約 46 ms(実測) | 段 2 | 走査で 1,000 冊足すと 46 秒。今も同じ作り方(`makePendingItem`)なので後退ではない。遅ければ、作成を「初めて開いたとき」へ遅らせる案を出す(仕様の変更なので相談) |
| 1 万件を超える記録での判定の所要(メインアクターでの反映) | 段 2 | `statusByPath` の差分だけを公開する |
| 既存のリンク越しの記録の付け替えが、移った先の行とぶつかる | 段 3 | `BookRelocationPlan` の今の決まり(移った先に行があるストアは付け替えない)のまま |
