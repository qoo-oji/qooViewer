# ファイル・フォルダの同定と追従: 実装計画(引き継ぎ用)

> **段 0〜9 は実装済み**(2026-12-06。段 10 は未着手。実機の確認(GUI)は 2026-12-07 に済み ―― §15)。今の形は
> [docs/06「ファイル・フォルダの同定」](../06-persistence.md#ファイルフォルダの同定同定の記録2026-12-06)。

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

**実装の記録(2026-12-06)**: テスト全体(2,379)・`check-all.sh`・Release の警告ゼロのビルドが通った。上から変えた所:
- 登録の材料づくりは `CollectionStore.inspectForRegistration`(`makePendingItem` はこれの薄い包み)。`bookID` は実体のパス。断った本の
  知らせは `refusedRegistrationMessage`(ドロップ・「本を追加」・ドロップで作る・ファイルブラウザ / サイドパネル / スマートライブラリの
  「コレクションに登録」)。自動登録の走査と保存データの読み込みは黙って入れない(仕様 §2 の表)。
- 記録の無い行は、確かめのとき・行を作るときに行の値から写す(`CollectionStore.adoptRecord`)。
- `relocateFoundLocations`(覚えている `.found` の URL をフォルダの付け替えと同時に直す)は**残した**。`BookLocation.found` が URL を
  持ち、行の `bookID` の付け替えは非同期に遅れて届くので、消すと同期の確認が付け替えの間だけ全冊を「フォルダの外」と見る
  (2026-12-06 のコードレビューで直した件の再発)。同定の手続きではなく、表示用の控えの付け替え。
- 見つけた移動の流し先は `AppStores.reportFoundRelocations`(開いている本を見送る・同じ古いパスは起動の間に 1 回、を
  以前の `relocateBooksMovedOutsideTheApp` から引き継いだ)。
- 開く前の確かめ(`CollectionItemOpenProbe`)は、ストアの判定の列に並ばず、理由の割り出しだけを共通の `FileJudgement` で行う
  (開く操作そのもの ―― `.userOpen` の解決 ―― は今のまま)。
- 日付はスコープを開けずに読む(許可なしで読めることを実測した ―― review §4-8)。
- 判定の結果の反映は、手放した後のストアでは何もしない(`FileRecordStore.releaseResources`。待つ側が止まった件を直した)。
- **実機の確認(2026-12-06 夕方、使い捨ての APFS・exFAT のディスクイメージ・合成名の本・Debug のアプリを隠して起動、コンテナは写しから
  戻した)**: APFS で名前を変えた本・同じボリュームの中で移した本は付いてきた(行の `bookID` と題名も)。別のボリュームへ移した本・exFAT で
  名前を変えた本は「見つからない」。ボリュームを外すと「繋がっていない」、付け直すと元へ戻った。1 万冊は次の 2 つを直してから測った:
  - 登録が 1 冊ごとに保存していた(`FileRecordStore.register`)。1 万冊のコレクションを作るのに 10 分を超えた → まとめて 1 回の保存に
    (`saving: false`)して **20.5 秒**(ほぼスコープ付きのブックマークの作成)。
  - 確かめの準備が記録・行の SwiftData の属性を本ごとに 7 回ほど読んでいた(以前の実装は 4 回)→ 判定の材料を値の写し
    (`FileRecordStore.probe`)で持ち、行は 1 回だけ読む形にして、約 2 万冊の確かめ 1 回が **3.2 秒 → 約 540 ms**。
  前後の比較(以前の版)は、別の場所でテストホスト・アプリを起動しない決まりのため測っていない。以前の実装は全冊のスコープ付きの
  ブックマークを解いていた(1 個 約 0.4 ms ―― review §4-8 ―― 2 万冊で約 8 秒)。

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

**実装の記録(2026-12-06 夕方、段 3 の途中まで)**:
- 3a(`598758f`): 開く経路の登録。読み込む前に確かめて実体のパスから読む。リンク・エイリアス・ゴミ箱の中の本は `MangaBook.unregisteredReason`
  で記録を残さない本にし、見た目はシークレットフォルダの本と同じ・説明の文だけ理由別(利用者の決定)。リンクそのものは行き先から読む
  (フォルダへのリンクを起点にした列挙は何も返さない)。
- 3b(`111b984`): 開いたときの追従を記録の番号で(4 つの `reconcileBookIDIfMoved` を消した)。行に手がかりを書く所は
  `FileRecordStore.adoptIfMissing` で記録も作る(開いていない本 ―― メタデータの編集で登録しただけ ―― も、Finder で移した後に開いて付いて
  いけるように。既存のテストが落ちて分かった抜け)。
- 3c の 1(本へ届く読み): `StoredBookLocator`・コレクションの本を開く前の確かめ・一覧の並びの次の本・表紙の抽出・インスペクタ・書き出しの
  候補が、同定の記録のブックマークを先に使う(`CollectionStore.bookmarkData(for:)`)。行の値は記録が無いときの控え(段 9 で列ごと消える)。
- **3d の 1(2026-12-06 夜)**: 起動時の見回り `ExternalMoveSweeper` を消した(`excludingOpenBooks` は `BookRecordRelocator` へ、
  `isLocallyReachable` は `NonBookFolderSweeper` へ移した。使われなくなった `BookExistenceProbe.movedDestination` も消した)。
  - 契機は `FileRecordStore.startAutomaticJudgement`(起動・アプリへ切り替えたとき・ボリュームの着脱で、**全部の記録**を判定。AppStores が
    起動時の仕事として呼ぶ。テストの中では呼ばない)。見つけた移動は今までどおり `reportFoundRelocations` → 共通の知らせ。写し取り
    (`seedIfEmpty`、段 9a で `seed` に改名)で記録を作ったら、もう 1 回判定する。判定はフォルダの許可を要らないので、許可の解決を待たない。
  - コレクションは自分で切り替え・着脱の通知を受けるのをやめ、`FileRecordStore.judgementFinished` で組み直す(答えを読むだけ。答えの
    無い本の分だけ頼む ―― `scheduleExistenceRefresh(judges:)`)。全部の判定と別に頼むと同じ本を 2 度なめるため。
  - 判定の頼みは、回がメインアクターで始まる(材料を写す)までに頼まれた分を 1 回にまとめる(`queuedJudgement`。同じ契機の全部と
    コレクションの分が続けて来るため)。1 本の Task が列の空くまで回す。
  - 判定の 2 段目の手前で、記録したパスのボリュームが付いておらず、ブックマークの覚えている UUID もどこにも付いていなければ、解かずに
    未接続と答える(答えは解いた場合と同じ。取り外している間の解決は 1 個 0〜7 ms で、取り外した外付けの上の本の読書位置が何千件も
    ありうるため)。UUID の無い共有は省かない。
  - **メインに載る仕事の見積もり(2 万件)**: 回の始めに材料の写しを配列へ(記録の属性は読まない)・終わりに答えを辞書へ写して前と比べる
    ―― 辞書の引きと写しだけで数 ms〜十数 ms。保存は見つけた移動があるときだけ。コレクションの組み直しは、切り替えのたびに 1 回で
    今までと同じ(以前も切り替えの通知で 1 回)。ファイルに触るのは FileIO の上だけ(在る物は lstat と実体のパスで 1 件 10 µs ほど、
    2 万件で 0.2 秒ほど)。**実機ではまだ測っていない。**
  - **応答しない共有(仕様 §3 の「期限つき」、§9 の「期限まで待って確かめられない」)**: 判定の回は、ローカルの記録を 1 回の FileIO で
    まとめて確かめ、ネットワークのボリュームの記録はマウントごとに 50 件の束に分けて、束ごとに 5 秒の期限で確かめる(期限は
    `AppStores.existenceProbeLimit` の前例と同じ)。期限を過ぎたら、そのボリュームの残りは「確かめられない」にして、ほかの答えを
    待たせない。過ぎた束の仕事が戻るまで、次の回はそのボリュームに触らない(切り替えのたびに止まる FileIO の糸を増やさない ――
    `busyRemoteMounts`。ホームのインスペクタのタグの読みの前例)。マウントの見分けはマウント表の文字列だけ。以前はコレクションの本
    だけを 1 回の FileIO で順に確かめ、応答しない共有の上の本が 1 冊あると答えがまるごと止まっていた(全部の記録へ広げて範囲が
    広がったので、同じ段で直した)。テストは止まる判定と作り物のマウント表で確かめた(`aHungShareDoesNotHoldTheJudgement`)。実物の
    応答しない共有では測っていない。
- **3d の 2・3(2026-12-06 夜)**: 本の在る・無いを画面に出す所を、同定の記録の**使うときの判定**へ替えた。
  - `FileRecordStore.judgeForUse(paths:)`: 記録の在るパスはふだんの判定の列に並ぶ(見つけた移動は流れ、行は付け替えの知らせで動く)。
    記録の無いパス(ブックマークも番号も持たない行 ―― ファイル名から読んだだけのメタデータの行など)は、パスだけの材料で同じ判定に
    かけて答えを返すだけ(記録は作らない・公開しない。仕様 §1「作るのは登録だけ」)。
  - `FileRecordStore.judgeWithoutFollowing(paths:)`: 答えだけを返す(移動を流さない・公開しない)。メタデータの編集の、アプリの中の変更の
    直後の確かめ(R4-3 の決まり)が使う。
  - 「見つからない」は `FileJudgement.Status.isNotFoundForSavedData`(見つからない・ゴミ箱の中。仕様 §4 の保存データだけの本の行)。
  - メタデータの編集: 自前の付け替え(`relocateMovedBooks`)と付け替え役の受け渡し(`\.bookRecordRelocator`)を消した。掃除のウインドウ:
    動いた本は「在る」(付け替えで付いていく)、未接続・確かめられないは「分からない」。メタデータ生成の「行の無い本は記録どおりの場所に
    在るか」: `AppStores.probeExistence` を消し、在る(綴り直しを含む)だけを「在る」に。応答しない共有の期限と、取り外したボリュームの
    本を解かないことは判定の側が持つ。
  - `BookExistenceProbe` は本でないフォルダの確かめ(`NonBookFolderSweeper`)の材料だけになった(`evaluate`・`evaluateAtRecordedPath`・
    `locateAtRecordedPath`・`bookResult` を消した)。
  - 答えが変わる所: (1) 許可したフォルダの外の本も「見つからない」と言える(lstat は許可なしで答える ―― review §4-8。以前は許可の
    中でしか言えなかった)。(2) 本でないフォルダ(棚)は、その場所に在れば「在る」(以前は「無い」にしていた。本でないフォルダの
    保存データは起動時の掃除が消す)。(3) フォルダの本の中身(画像が在るか)は見ない。
  - メインに載る仕事: 1 冊あたりパスの正規化と辞書の引きだけ(記録の属性も行の属性も読まない)。以前はメタデータの編集・掃除の
    ウインドウ・メタデータ生成が、本ごとに 4 つの表の行のブックマークをメインで読んでいた。
- **3e(2026-12-06 夜)**: 保存データから本の場所を割り出す口を `StoredBookLocator` 1 つにした。
  - `StoredBookLocator.resolveNow` は、手がかりのブックマーク(同定の記録が先、行は控え)を 1 つずつ**共通の判定**(`FileJudgement.judge`)に
    掛け、在る・動いた → その場所の URL(ブックマークが同じ場所へ解ければ、スコープを開ける解いた URL)/ ゴミ箱の中 → 見つからない /
    見つからない・未接続・確かめられない → 次の手がかり。未接続は開く操作(`.userOpen`)なら繋ぎに行って解き直す(判定は繋ぎに行かない)。
    確かめられないは、ブックマークのスコープの中で在るかを見る。見つけた移動は流さない(全部の記録の判定・使うときの判定が流す)。
  - 消したもの: `BookURLResolver`(書き出しの候補 → `judgeForUse` で絞る。在る・動いた・確かめられないを並べる)、
    `LayoutStore.resolvedURL`(ブックマークの追加 2 か所・保存データの書き出しのレイアウト → `StoredBookLocator`)、
    `CollectionStore.existingURL` / `resolvedURL(for:)`(一覧の並びの次の本・コレクションの本を開く前・コピー・表紙の抽出・インスペクタ・
    保存データの書き出しのコレクション → `StoredBookLocator`)、`BookmarkStore.bookmarkDataList`。テストは `BookURLResolverTests` を外し、
    `StoredBookLocator` のテストを 1 件足した(ゴミ箱・在る本)。
  - 答えが変わる所: 記録したパスを先に見る(以前はブックマークを先に解いた。APFS では同じ答え ―― review §4-2)。書き出しの候補と
    保存データの書き出しで、ゴミ箱の中の本を「見つからない」にする(以前は在るにしていた)。
  - 残したもの: インスペクタのタグの読み(`HomeInspectorTagTarget` のブックマーク。読むためのスコープで、場所の割り出しではない)、
    外部の表紙の画像(`resolvedExternalCoverURL`。本ではない)、`CollectionItemOpenProbe.location(of:)`(共通の判定で理由を割り出すだけ)。
- **3c の 2(行へ手がかりを書くのをやめる)は段 8 と一緒にする。** 保存データの書き出しは行の識別子を読むので、書くのを先にやめると、その後に
  開いた本が書き出しで識別子を失う期間ができる。段 8 で書き出し・読み込みを記録から読むように替えるのと同時に、行への書き込みを止める。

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

**実装の記録(2026-12-06 夜。コミット前・実機未確認)**: テスト全体(2,379)・`check-all.sh`・Release の警告ゼロのビルドが通った。
作業表は `file-identity-stage4-worktable-2026-12-06.md`。利用者の決まり(同日): **共通の部品でそのまま実現できる範囲で既存の UI の
挙動を再現する / UI の部品もなるべく共通化する / 黙ってコレクションなどから外さず、必ず理由を添えた一覧のシートで尋ねる**。

- `FileLocating`(ViewModels/FileIdentity): パネル → `FileRegistration.inspect` → ほかの本 → `FileRecordStore.relocateAtUserRequest`
  → `onUserRelocations`(AppStores が `FileSystemChangeCenter` へ。開いている本は見送る)。選んだ URL のブックマークは記録へ書く
  (`refreshedBookmarks`)。
- 付け替えの決まり(`BookRelocationPlan.moves`: 移った先に行がある表は付け替えない)のため、選んだ先の本がすでにコレクションに
  あると、見つからない本の行は動かない。それを**理由(「指定した場所の本がすでにコレクションにあります」)つきの一覧**で尋ねて外す
  (`CollectionStore.alreadyInCollectionSweep`、`MissingBooksCleanupSheet`、⌘Z で戻る)。
- 続きの問い合わせ(ほかの N 冊・外すかの一覧)は `HostedSheet`(SwiftUI の中身を `WindowSheet.run(sheetWindow:)` で出す)。呼び出し元が
  4 か所あるので、各画面に `.sheet` の状態を持たせない。テストは `SheetScripting` で答える。
- 一覧の部品は 1 つ: `MissingBooksCleanupSheet` に行の「場所を指定…」(見つからない本の行だけ)と、本ごとの `wasSynced`(外すときの
  確かめを一覧の種類ではなく本ごとに)を足し、ホームのメニューの「見つからない項目…」(`MissingItemsDialog`、`homeMenuReviewSweep`)
  も同じ部品。淡色は `HomeMenuDirectory.hasItemsToReview`(値の写し。`locationByItemID` の変化で作り直す)。
- 「場所を指定…」を出すのは判定が「見つからない」の物だけ(`FileJudgement.Status.offersLocating`。ゴミ箱の中は出さない ―― 利用者の決定、
  共通化に伴う新しい扱いの標準)。どの画面もこれに揃える。
- 保存データの削除のウインドウは「見つかりません」の行のうちゴミ箱の中でないものに「場所を指定…」。付け替えが当たる
  (`.booksDidRelocate`、無ければ 2 秒)のを待って一覧を読み直す。メタデータの編集は右クリック(見つからない行を 1 行だけ選んだとき)。
- テストの畳み: 付け替えの知らせが届く前にハーネスを畳むと、`BookRecordRelocator.apply` が閉じた保存データを読んでテストホストが落ちた
  (2026-12-06 夜に 1 回)。テストは知らせが届いて当たり終えるのを待つ(`FileLocatingTests.locate`)。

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

**実装の記録(2026-12-06 夜。コミット前・実機未確認)**: テスト全体(2,381)・`check-all.sh`・Release の警告ゼロのビルドが通った。
作業表は `file-identity-stage5-worktable-2026-12-06.md`(利用者が合意)。

- 書く入口: `FileRecordStore.prepareFolderSettings`(FileIO で `inspect`、受けた物を登録、実体のパスを返す)。スマートライブラリの対象は
  `SmartLibraryTargetAdding.add` 1 つに寄せた(パネルもドロップと同じ口 ―― 1 冊の本になるフォルダもパネルから断るようになった)。
  シークレットフォルダ・よく使う項目は各ストアの `addFolders(_:) async`。断った理由は `CollectionStore.refusedRegistrationMessage` の文。
- 既存の設定: 起動時に `AppStores.registerFolderSettingsIfNeeded`(写し取りの後)。以前の控え(`LegacyFolderSettingBookmarks`、読むだけ)を
  ブックマークの元に使う。設定に書いてあるパスのまま登録し、利用者の綴りは判定の「綴り違い」で実体のパスへ揃う。
- `FolderSettingBookmarks` の追跡・`followFolderSettingsMovedOutsideTheApp`・`relocateBooksMovedOutsideTheApp` を消した。
- 同期フォルダ: `SyncFolderStatus(FileJudgement.Status?)`。本と同じ判定の回に、記録のある同期フォルダを入れる(**記録の無いフォルダを入れると、
  答えが出ないまま毎回頼み直し、判定の終わり → 組み直し → 頼み直しが回り続けてテストが止まった** ―― 入れないことで直した)。
  `SyncFolderProbe`・`syncFolderStatus`・`recordSyncFolderVolumes`・`syncFolderBookmark`・`syncFolderIsAccessible` を消し、`autoFolderVolume` の列は
  読まず書かない(世代は足していない)。許可の有無は判定に入らない(lstat は許可なしで答える ―― review §4-8)。
- 自動登録の欄: `FolderExistenceProbe` を消し、`judgeForUse`。未接続・確かめられない・ゴミ箱の中では「見つかりません」と言わない。設定の
  ポップオーバーの欄だけ「場所を指定…」(作るときの名前のシートは選び直せばよいので出さない)。
- 見つからない印: `MissingFolderSettings`(値の写し。見つからない設定の顔ぶれが変わったときだけ publish)。印と操作は共通の部品
  `MissingFolderMark` / `FolderSettingLocating`(スマートライブラリの対象の一覧・シークレットフォルダの設定の一覧・よく使う項目のツリーの行
  ―― ツリーは AppKit の付属ボタン)。右クリックの「場所を指定…」はスマートライブラリの対象とよく使う項目。
- 「見つからない項目…」: 一覧に「見つからないフォルダの設定」の節(行は「場所を指定…」だけ)。項目はコレクションの節から出し、ホームの
  メニューがある間はいつも出す。中身は ON の機能のものだけ。外すものが無い一覧はボタンが「完了」1 つ。
- 読み込み: `BackupFolderPaths.importable`(FileIO の上)。取り込んだフォルダは登録する。
- 変えなかったもの: `AutoFolder.canonical`(リンクを解いて実体のパスにする今の作り。リンクそのものを断るより今の挙動の再現を取った ――
  **2026-12-07 に共通の手順 `AutoFolder.prepared` へ置き換えた**。上の「設定を書く入口 → `inspect` + `register`」のとおり。網羅表 R6・R8)、
  `SmartLibraryScanner.pathRespeller`(起点が実体のパスなら何もしない。列挙が `/private` 付きで返す件の備え)。

## 8. 段 6: 自動リネーム

やること: 対象の `bookmark`・`volumeUUID` と `AutoRenameTargetProbe` の同定の部分(未接続・ボリュームの照合・在るか)→ 共通の状況。
移動の提案(`moveSuggestions`)→ 消す。動いた対象は付け替えたうえで、既存の確認待ち(`awaitsReviewAfterImport` と同じ扱いの旗。
名前は `awaitsReview` へ広げる)にする。「よく使う項目の配下」「ネットワークは対象外」「許可」の確かめは、この機能の決まりなので残す。
活動記録(元の名前へ戻す)の同定(`FileIdentity` ―― ファイル操作の型)は、ファイル操作の確かめなので残す。

テスト: `AutoRename*Tests`。実機: 対象フォルダを Finder で改名 → 付いていき、確認待ちになる。

**実装の記録(2026-12-06 夜。実機未確認)**: 作業表 `file-identity-stage6-worktable-2026-12-06.md`(利用者が合意。ゴミ箱の中は今と同じく OFF、
`AutoRename.canonicalPath` の `/private` を外す処理を消す、の 2 点も)。テスト全体(2,387)・`check-all.sh`・Release の警告ゼロのビルドが通った。

- 書く入口: `AutoRenameService.addTarget` が `FileRecordStore.prepareFolderSettings` を通す(断ったら `AddTargetResult.refused` ―― 設定ウインドウは
  段 5 と同じ文、右クリックは音)。よく使う項目の配下か・ネットワークでないかは、登録の前に渡された綴りで、後に実体のパスでもう一度見る。
- 既存の対象: 起動時の `folderSettingPaths` に足した(機能の ON/OFF に関わらず)。実行役は、判定の答えの無い対象について、記録があれば判定を、
  無ければ登録を頼む(`requestJudgementsForUnansweredTargets`。**答えが出るまで同じパスは頼み直さない** ―― `requestedJudgements`)。
- 判定: `AutoRenameTargetProbe` は `statusByPath` の答えと、この機能の決まり(よく使う項目・ネットワーク・許可と access())だけ。答えが無い・
  動いた・綴り違いは nil(使わず、状態も変えない)。実行役は `judgementFinished` を購読して読み直す(着脱の自前の購読は消した)。FSEvents で
  対象そのものが消えたら、そのパスだけ判定を頼む。見つからないの「1 秒置いて確かめ直す」は、置いた時間より後に**判定が回った**ことで見る
  (`lastJudgementFinishedAt`。判定の答えは時間だけ置いても変わらないので)。
- 付け替え: `AutoRenameStore.relocateTargets` が `FileSystemChange.isFoundOutsideTheApp`(判定が見つけた移動・「場所を指定…」)なら確認の印を外して
  `awaitsReview`(旧 `awaitsReviewAfterImport`。JSON の鍵はそのまま)を立て、OFF(見つからない)だった対象は元の ON/OFF へ戻す。アプリの中の移動は
  今までどおり印を付け直す(ボリュームの制限は外した)。
- 消したもの: 移動の提案(`MoveSuggestion`・帯・シート・`applyMoveSuggestions`・`suppressMoveSuggestions`・`store.relocate`・
  `suppressMoveSuggestion`)、`volumeAndBookmark`、属性 `volumeUUID`・`bookmark`・`suppressesMoveSuggestion`(古い JSON の鍵は読み飛ばす)。
- 「場所を指定…」: 設定ウインドウの対象の行(判定が「見つからない」のときだけ、段 5 の `FolderSettingLocating`)と、「見つからない項目…」の
  フォルダの設定の節(`MissingFolderSettings.Kind.autoRename`。ファイルブラウザ機能が ON の間だけ)。
- 読み込み: `BackupFolderPaths.importable`(FileIO)を渡し、取り込んだ対象を登録する(`AutoRenameStore.fileRecords`)。
- **途中で見つけた共通の穴(直した)**: `FileSystemChangeCenter` が外での移動の知らせをほかの知らせと `merge` していて、「同じ時点の写し」の印
  (`relocationsAreSimultaneous`)が落ちていた ―― 判定が見つけた移動がつないで当てられうる(`[1 → 2, 2 → 3]` が `1 → 3`)うえ、受け手は外での
  移動だと分からなかった(段 3d 以降、アプリの中で届く外での移動のすべてに効いていた)。外での移動の知らせはまとめず 1 つずつ配る(`pendingFound`)。
- テストの道具の穴(直した): `AutoRenameServiceTests.Harness` が自分を強く捕まえる輪で deinit されず、UserDefaults の領域を返していなかった
  (記録の表を足したら領域の借りが上限を越え、テストホストが落ちた)。
- 文書(docs/06・08・15 の自動リネームの節の「ボリュームの UUID・ブックマーク・移動の提案」)は段 9 でまとめて直す。

## 9. 段 7: アプリの控え(履歴・直前の本・最後に開いていた本・書き出し先)

やること: 履歴・最後に開いていた本のブックマークを記録から読む(履歴の行はパスと種類だけにする。旧形式の写し
`recentBookBookmarks` を書くのもやめる)。裏の確かめ直しは共通の判定(動いた → 付け替えの知らせで履歴のパスも直る、
見つからない・ゴミ箱の中 → 行を落とす、未接続 → 残す)。開くときの確かめ(`resolveForOpening`)は、理由の文言を今のまま、材料を共通の
状況に。`LastBookPresence` → 状況を読む。書き出し先(`LastUsedFolderMemory`)は、フォルダの記録 + 「どの用途か」の鍵だけにする。

注意: 履歴の「許可が無い → 行を消す」(今の開くときの動き)は、状況の「確かめられない」になる。行は残す(消すのは見つからない・
ゴミ箱の中だけ)。

**実装の記録(2026-12-06 夜。コミット前)**: 作業表 `file-identity-stage7-worktable-2026-12-06.md`(利用者が合意)。テスト全体(2,397)・
`check-all.sh`・Release の警告ゼロのビルドが通った。実機で見るのは書き出し先の環境設定のパスの見た目だけ(作業表 §4)。

- 共通の部品を広げた: `StoredBookLocator.locateNow`(理由つきの解決: 在る・動いた → URL / ゴミ箱の中 / 未接続 / 見つからない / 確かめられない)と
  `material(forRecordedPath:records:)`(パスだけを持つ控えの材料 = 記録のブックマーク)。`resolveNow` はこれの URL だけ。
- 履歴: 行はパスと種類だけ(旧い行のブックマークは読むだけ)。`attach(fileRecords:)` で判定の終わりを購読し、見つからない・ゴミ箱の中の行を落とす
  (`pruneByJudgement`)。`relocate(using:)` を共通の付け替えの受け手に足した。自前の `revalidate`・切り替え・着脱の購読、記録のときのブックマーク作り、
  旧形式の書き込みを消した。開くときは `locateNow`(`.background`)の理由を今の 4 つの文へ。確かめられないは「見つかりません」の文で行を残す
  (`OpenFailure.unverifiable`)。アプリの中の変更で履歴の本に関わるものは、その本だけ判定を頼む(以前は `scheduleRefresh`)。
- 移行: 起動時、写し取りと設定の登録の**後で** `AppStores.adoptLegacyAppBookmarks`(履歴の行のブックマーク → `adoptIfMissing`、旧形式の鍵を消す。
  書き出し先の以前のブックマークを消す)。写し取りには `rowsForSeeding`(旧い行のブックマークを添える)。
- 直前の本: `LastBookPresence.probe` を消し、`judgeForUse` の答えを `LastBookPresence.from` で当てる。
- 最後に開いていた本: 鍵 `qooViewer.lastActiveBookPath` にパスだけ(メインで書くだけ)。起動時は `locateNow`。旧い鍵のブックマークは、新しい記録・
  消去まで読む(`Recorded.legacyBookmark`)。
- 書き出し先: パスだけ。パネルの最初の場所の用途は `remember`(パスだけ)、固定の保存先は `rememberFolder(records:)`(`prepareFolderSettings` で
  登録。リンク・ゴミ箱の中は断る ―― 環境設定は音)と `lastFolder(records:)`(`locateNow`)。固定の保存先のパスは起動時の設定の登録に入る
  (以前のブックマークを控えに渡す)。付け替えは `LastUsedFolderMemory.relocateAll`。
- メインの負担: 履歴は 200 行まで、書き出し先は 8 鍵。判定の終わりごとに履歴の JSON を読んで辞書を引くだけ。ファイルに触るのは FileIO の上だけ。

## 10. 段 8: 保存データの書き出し・読み込み

形(`QooLibraryExportFile`、`formatVersion` 7)は変えない。本ごとの inode・ボリューム UUID は記録から書く(デバイス番号は書かない
か 0)。読み込みは、JSON の inode + UUID で `FileRecordStore.record(inode:volumeUUID:)` を引き、無ければ JSON のパスを `inspect`
して `register`。リンク・ゴミ箱なら読み込まない(仕様 §2)。フォルダの設定のパスは `BackupFolderPaths.shouldImport` の決まりのまま、
在るものは `inspect` を通す。記録の表そのものは書き出さない(その Mac でのブックマークなので)。

**実装の記録 8a(2026-12-06 夜)**: 作業表 `file-identity-stage8-worktable-2026-12-06.md`(利用者が合意。8a と 8b の 2 つのコミット)。
テスト全体(2,401)・`check-all.sh`・Release の警告ゼロのビルドが通った。

- 書き出し: 識別子は `LibraryImportExportService.exportIdentifier`(`FileRecordStore.node(forPath:)` の値の写し。デバイス番号は 0、記録の無い本は
  書かない)。識別子のための場所探しと行への書き足し(`backfillFileNodeIdentifier` 3 か所)を消し、読書位置・コレクション・メタデータの書き出しは
  ファイルに触らなくなった。ブックマークの書き出しの本の読み込み(古いページ番号を鍵へ)と、レイアウトの「見つからなかった本」は `StoredBookLocator`。
- 読み込み: `locatorMaterial`(JSON の番号 → `FileRecordStore.path(forNode:)`、無ければ JSON のパス)→ `locate` / `locateAll`(`StoredBookLocator.locateNow`、
  まとめて 1 回の FileIO)。見つけた本で記録の無いものは `FileRegistration.inspect` → `register`(まとめて 1 回の保存)。ゴミ箱の中(と登録の確かめが断った物)
  は `.refused` で読み込まない ―― ブックマーク・レイアウト・コレクションは「読み込まなかった本」の一覧へ、読書位置・メタデータは数えずに飛ばす
  (一覧の欄が無い)。メタデータの取り込みの `fillLocators`(行へ手がかり)を消した。
- 消したもの: `bookLocatorHints`・`gatherHints`・`FileNodeIndexes`・`BookLocatorHints`・以前の `locate`/`locateAll`、3 つのストアの
  `bookmarkDataCandidates`・`fileNodeIndex`、`FileNodeIndex`。
- 測った値(手元の Debug、3,000 冊の読書位置): 書き出し 1.3 秒(大半は読書位置の行の属性の読み出し ―― 以前から同じ。記録の保存 0 回)、読み込み
  4.9 秒(FileIO の上の登録の確かめを含む。記録の保存 1 回)。`FileIdentityScaleTests.exportingAndImportingManyBooksSavesOnce`。
- リンク越しの JSON のパス: 判定が実体のパスへ綴り直すので、リンクの先の本へ付く(断るのはゴミ箱の中)。

**実装の記録 8b(2026-12-06 夜。コミット前)**: テスト全体(2,402)・`check-all.sh`・Release の警告ゼロのビルドが通った。

- 行へ手がかりを書くのをやめた: 4 つのストアの行を作る所(メタデータの `applyUpsert`・レイアウトの `existingOrNewSettings` 2 つ・ブックマークの
  `addBookmark`/`addBookmarks`・コレクションの `insertItems`(`bookmarkData` は必須の列なので空のデータ)・ビューアの目次の取り込みとブックマークの
  追加)、埋める所(4 つの `backfill…`・メタデータの `fillLocators`)、付け替え(4 つの `applyBookRelocation` の `locators`)。どれも同定の記録への
  登録(`register` / `adoptIfMissing`)だけ残した。`adoptIfMissing` は記録を変えたかを返し、行を書かなかったときもストアが記録を保存する。
- `BookRelocationPlan.Locator` / `locators` を消した(別のボリュームへ移した本の識別子とブックマークの取り直し)。代わりに記録の付け替えの
  取り直し(`FileRecordStore.refreshBookmarks`)が番号も取り直す。
- 行の識別子を読んでいた判定を記録へ: コレクションの同じ本の判定(`insertItems` ―― パスか記録の番号)、本でないフォルダの掃除のボリュームの照合
  (`NonBookFolderSweeper` ―― 記録の番号のボリュームを足す)、メタデータの編集・インスペクタの「手がかりを作りに行くか」(`needsLocator(forBookID:)`
  ―― 記録のブックマーク。行を見ると毎回作り直すところだった)。
- 残したもの: 取り消しの写し(`ItemSnapshot`・`Bookmark.Snapshot` ―― 消した行を同じ値で作り直す)、行の控えを読む所(`StoredBookLocator.material` の
  行の控え・`CollectionStore.bookmarkData(for:)` の控え・写し取り)。列ごと段 9 で消す。
- テスト: `RowHintTests`(コレクション・メタデータ・ブックマークで行は空、記録が持つ)、`BookSourceFactsTests`・`MetadataWorkspaceTests`・
  `MetadataEditorModelTests`・`BookRecordRelocatorTests`(別のボリュームへ移した本の記録の番号が取り直される)を記録を見る形へ。

## 11. 段 9: 片付け

**この段落の決定は、同じ夜のうちに取り消した**(下の「9b のやり直し」)。以下は当時の記録:
**利用者の決定(2026-12-06 夜)**: 手がかりの列は**消さずに残す**(作業表の B)。「他に流用できるかもしれないし、バージョンを飛ばして
更新する人もいるかもしれない」。読み書きは止めたまま(段 8b)で、読むのは写し取り(`FileRecordSeed`)だけ。写し取りも残す(何版飛ばして
更新しても、記録の表が空なら行の手がかりから記録を作る)。下の 1 項目め(列を消す・世代を足す)は**やらない**。段 9 は 9a(コードの片付け)と
9c(docs/)だけ。`externalCoverBookmarkData` も列は残し、読み書きを記録へ移す(9a の 4)。
**同じ日の追加の指示**: 残す列は**使わなくなった列であることを明確に**する ―― モデルの各列のコメントに「使わない列(読み書きしない)。
読むのは写し取りだけ。残す理由」を書き、docs/06 にも同じことを書く(9a の 6)。

- 4 つの表の `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID` の列、`BookCollection.autoFolderVolume` を消す
  (世代を足す。軽量マイグレーションで落ちる。**消す前に、1 つ前の版で作ったストアから写し取りが済むことを、使い捨てのストアで
  確かめる** ―― `DisposableStore`)。`BookLayoutSettings.externalCoverBookmarkData` は本ではない画像への参照なので、記録の表へ
  移す(画像のファイルも記録を 1 つ持つ)。
- 使わなくなった型・関数(仕様 §11 の一覧)を消す。パスの比べ方の写しは、同定に使っていたものだけ消す(ファイル操作の衝突・
  ファイルブラウザの表示の綴りは残す)。
- 文書: docs/06(保存データ)・docs/10(サンドボックスとブックマーク)・docs/14・docs/15・docs/08・docs/12(実測の道具)・
  CLAUDE.md(該当の段落を、共通の部品の説明に置き換える)。MANUAL・CHANGELOG は、仕様 §10 の「今と変わること」を利用者向けに。
- `docs/plans/` の 4 つの文書の先頭に「実装済み。今の形は docs/◯◯」と書く。

**9a の実装の記録(2026-12-06 夜。外部の表紙の画像は答え待ち)**: テスト全体(2,403)が通った。

- **写し取りの穴を直した**(作業中に見つけた不具合): `seedIfEmpty` は材料を集めた**後**に「表が空か」を見直していた。材料を集める間
  (4 つの表を読み、500 行ごとにメインを譲る)に、Finder から本を開いて起動した・前回の本を開き直した入口が記録を 1 つ登録すると、ほかの本の
  写し取りがまるごと飛び、二度と走らなかった(行の手がかり = 許可が記録へ写らない。行の控えを読む所が隠していた)。空かは
  `AppStores.seedFileRecordsIfNeeded` の最初の await の前に 1 回だけ決め、`FileRecordStore.seed`(改名)は先に登録された記録を飛ばすだけにした。
  テスト `FileRecordStoreTests.seedSkipsRecordsRegisteredMeanwhile`。
- 1 行の控え: `StoredBookLocator.material` は記録のブックマークだけ。`CollectionStore.bookmarkData(for:)` は `Data?`(記録だけ)、材料は
  `locatorMaterial(for:)`。`anyBookmarkData`(2 つのストア)を消した。`CollectionItemOpenProbe`・一覧の並び・インスペクタも記録だけ。
  `adoptRecord(for:)` は行の値を写さずパスだけの記録を作る。`pendingItems(reusing:)` は手がかりを引き継がない(同じパスの記録がそのまま使われる)。
  同じ本かの判定(`insertItems`・取り消しの `restore`)は記録の番号だけ。取り消しの控え(`ItemSnapshot`・`CollectionSnapshot`・`Bookmark.Snapshot`)は
  使わない列を控えない。テスト `RowHintTests.legacyRowHintsAreReadOnlyBySeeding`。
- 2 本でないフォルダ: `BookExistenceProbe` は記録の判定の材料(`FileJudgement.Probe`)だけを持ち、在る・綴り違い・確かめられないときだけ
  記録のブックマークのスコープ(`StoredBookLocator.scopedURL` を公開)で中を読む。`isSamePlace` を消した。外付けのボリュームの照合は記録の番号の
  UUID とブックマークの UUID。`NonBookFolderSweeper.sweep` の `folderAccess` 引数を外した。更新して最初の起動で写し取りより先に走ると、記録の無い本は
  パスだけで確かめ・外付けは消さない(どちらも消さない側)。
- 3 比べ方: **作業表の「`MountTable.normalized` に置き換える」はやめ、同じ規則のまま `MountTable.comparable` へ移した**。シークレットフォルダの照合は
  本のパスを一覧・読み込み・サムネイルの綴りのまま受ける(実体のパスとは限らない)ので、`/private` と NFC を揃えるのをやめると記録が漏れうる。
  同期フォルダの直下かも、ネットワークの共有の上は打ったままの綴り。どちらも同定ではなく文字列の比べ方なので、共通のパスの道具に 1 つ置いた。
- 4 外部の表紙の画像: **未着手・利用者に尋ねる**。記録はパスで引くので、記録へ移すには画像のパスを持つ列が要る(モデルの変更・世代の追加)。
  今の `externalCoverBookmarkData` は画像そのものへの唯一の参照で(重複した手がかりではない)、ブックマークは Finder での移動にも付いていく。
- 5 `FileNodeIdentifier.needsBackfill` を消した。モデルの `fileNodeIdentifier`(計算型)は、列が空であることを確かめるテストが読むので残した。
- 6 残す列の印: 4 つのモデルの各列と `BookCollection.autoFolderVolume` に【使わない列】のコメント、`FileRecordSeed` の型コメントに残す理由、docs/06 にも。

**9b のやり直し(2026-12-06 夜、利用者の決定 C。作業表 §6 の手順と状態の表に合意)**: 「移し終えたら列を消せばよい」。同じ版で写して
消す(列のある中間の定義で先に開いて写し、いつもの定義で開いて列を消す)。外部の表紙の画像は 9a の 4 の答え B(画像のパスの列を足して記録へ)。

**9b の実装の記録(2026-12-06 夜)**:
- `App/StoreHintMigration.swift`: 中間の定義 `Bridge`(世代 8 の 10 モデルの凍結した写し + `BookLayoutSettings.externalCoverPath`)、
  写すかの判定 `shouldRun`、写し `copyHints`、起動の入口 `runIfNeeded`(`QooViewerApp.modelContainer` が番人の後・いつもの定義で開く前に呼ぶ)。
- **作業表 §6 から変えた所**: 写すストアを「世代 1〜8 と中間の定義」から「番人が通す(`.proceed`)世代 9 より前のストア全部」へ広げた。
  1.55 より前のストアこそ 2026-09-11 のカバーの分離の移行(`migrateCoverSeparation`)が外部のカバーを引き取る相手だと、実装中に
  StorePersistenceTests の 1.54 からの更新のテストで分かったため。番人が通すストアはどのみちいつもの定義へ移行されるので、失う物は増えない。
- 世代 9(`StoreSchemaGuard.generations`)。4 つのモデルの手がかりの列・`autoFolderVolume`・`externalCoverBookmarkData` を外し、
  `externalCoverPath` を足した。
- 起動後の写し取り(`FileRecordSeed`・`FileRecordStore.seed`・`AppStores.seedFileRecordsIfNeeded`・`RecentFilesStore.rowsForSeeding`)を
  消した(9a で直した「写し取りが飛ぶ」穴ごと無くなった)。フォルダの設定・履歴の以前のブックマークは今までの移行のまま。
- 外部の表紙の画像: 指定は `FileRegistration.inspect` → 記録へ登録 → `externalCoverPath`(リンク・エイリアス・ゴミ箱の中は
  `LayoutStore.ExternalCoverError` で断り、知らせは「場所を指定…」と同じ文)。読むのは `StoredBookLocator`。移動は
  `LayoutStore.relocateExternalCovers`(`AppStores.handleFileSystemChange`。指定のある行の写し `cachedExternalCoverRows` だけをなめる)。
- テスト `StoreHintMigrationTests`(凍結の写しが世代 8 と一致・判定の表・世代 8 のストアから写して列が消える・2 回目は何もしない・1.54 から・
  2 万行で 1.3 秒(上限 30 秒)・外部の表紙の登録/付け替え/見つからない/リンクを断る)。

## 12. 段 10: フォルダのアクセス許可(別に決める)

許可(`FolderAccessStore`)はスコープ付きブックマークそのもの。フォルダの記録のブックマークと 2 か所になっている。寄せ方の案
(「許可」は、フォルダの記録のうち開けたままにするものの印にする)を、ほかの段が済んでから利用者に見せて決める。それまでは触らない。

### 12-1. 今の形(2026-12-07 に洗い出し。利用者に見せて決める材料)

| 事柄 | 今の許可(`FolderAccessStore`) | 同定の記録(`FileRecordStore`) |
|---|---|---|
| 持つもの | スコープ付きブックマークの配列(UserDefaults `qooViewer.grantedFolderBookmarks`) | パス・ブックマーク・番号(SwiftData の `FileRecord`) |
| パス | ブックマークに書かれたパスを読む。開いたフォルダのパスは解決した結果 | 実体のパス(`canonicalPathKey`) |
| 在るかの判定 | 自前(開けた・ボリュームが無い・解決中・解決できない ―― 環境設定の一覧の状態) | 共通の判定(`FileJudgement`) |
| 動いたとき | アプリの中の移動はそのフォルダだけ解決し直す。Finder での移動は次の起動まで古いパスのまま(開いているフォルダはボリュームの着脱でも解決し直さない ―― `reloadInBackground`)。`isPathCovered` は開いたときのパスで答える | 共通の付け替え(アプリの中・外とも) |
| 見つからないとき | 環境設定の一覧に「解決できない」と出て、取り消すだけ | 「場所を指定…」 |
| 同じフォルダが両方にある | 対象フォルダ・自動登録フォルダなどを許可すると、同じフォルダのブックマークが 2 つ(許可と記録) | ― |
| 環境設定「すべてのデータを削除」 | このキーだけ書き戻して残す(利用者の指示) | 保存データと一緒に消える |
| 保存データの書き出し | 入れない(別の Mac では意味が無い) | 入れない |
| 読む所 | `isPathCovered` 24 か所(読めるかの判定)、`add`/`remove`(環境設定・パネル・ドロップ) | ― |

### 12-2. 案 A(計画どおり): 許可を記録の印にする

- 許可 = 「開けたままにする」印の付いたフォルダの記録。ブックマークは記録の 1 つだけ。
- 起動時にスコープを開くのは印の付いた記録(ローカルはその場、ネットワークは裏で 1 件ずつ ―― 今の `reloadInBackground` の決まりのまま)。
- 在る・動いた・見つからないは共通の判定と付け替え。Finder で許可したフォルダの名前を変えても、アプリへ切り替えたときに付いていく。
  見つからない許可は環境設定の一覧と「見つからない項目…」に並び、「場所を指定…」できる。
- 移行: 起動時に今の配列を記録へ写して印を付ける(記録が在れば印だけ)。写した後は配列を読まない(残すか消すかは別に決める)。
- 「すべてのデータを削除」で許可を残す決まりは保つ(記録の表ごと消えるので、印の付いた記録だけを残す手順が要る)。
- 起動時の記録の掃除(`pruneUnreferencedFileRecords`)は印の付いた記録を残す。

**2026-12-07、利用者が案 A を選び、4 つの決めごと(写し方とリセット・ゴミ箱の中・見つからない許可の一覧・確かめられない許可)もすべて推奨案。
同じ日に実装した**(世代 10)。作業表(今の働き・状態ごとの扱い・必ず動く場面・決めたこと・実装の記録): `file-identity-stage10-worktable-2026-12-07.md`。

### 12-3. 案 B: 許可は今のまま別に持つ

段 10 は「やらない」で閉じる。許可の在る・動いたの扱いは今のまま(Finder での移動は次の起動まで古い)。CLAUDE.md の「機能ごとにパスを
管理しない」の例外として書き残す。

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

## 15. 引き継ぎ(2026-12-06 深夜、段 9・ブランチ全体のレビュー・ドキュメントの更新の後)

次のセッションは、この節と §0(決まり)を読んでから始める。ブランチは **`collections-and-file-identity`**(main から 5 コミット。push 済み・
PR は無い)。旧 `home-left-pane`(95 コミット)は、利用者の指示で同じ中身の 5 コミットにまとめて移し、ローカル・リモートとも削除した ――
下の表のコミットの列の識別子は旧ブランチのもので、今のブランチには無い(5 コミットのどれに入ったかは表の下)。

### どこまで済んだか

| 段 | 状態 | コミット |
|---|---|---|
| 0 サンドボックスの中の実測 | 済み(review §4-8) | `5199fd7` |
| 仕様の修正(Finder で開くリンクは行き先が普通の本として記録される) | 済み(利用者の指示) | `30dcb29` |
| 1 土台(`FileRecord`・部品 3 つ・`FileRecordStore`・写し取り、世代 8) | 済み | `84cf547` |
| 2 コレクションの本(登録・確かめ・外で見つけた移動を共通の知らせへ、`BookLocationResolver` を消した) | 済み・実機確認済み | `693e416`、`5af06f7` |
| メインで重い処理を入れない対策 | 済み(下の「守ること」) | `3325256` |
| 3a 本を開く経路の登録・リンク/ゴミ箱は記録を残さない本 | 済み | `598758f` |
| 3b 開いたときの追従を記録の番号で(`reconcileBookIDIfMoved` を消した) | 済み | `111b984` |
| 3c の 1 本へ届く読みを記録のブックマーク優先に | 済み | `20536e7` |
| 3c の 2 行へ手がかりを書くのをやめる | 段 8b で済み | ― |
| 3d の 1 起動時の見回り(`ExternalMoveSweeper`)を消し、全記録の判定を起動・切り替え・着脱で | 済み | `7be6021` |
| 3d の 1 の続き: 応答しない共有で判定の回を待たせない(束ごとの期限) | 済み | `48eaecd` |
| 3d の 2・3 メタデータの編集・掃除のウインドウ・メタデータ生成の「見つからない」を使うときの判定へ、`locateAtRecordedPath` 系を消した | 済み | `c7e83e9` |
| 3e 保存データからの場所の割り出しを 1 つの口へ(`StoredBookLocator` を共通の判定の上に。`BookURLResolver`・`LayoutStore.resolvedURL`・`CollectionStore.existingURL` を消した) | 済み | `00167c1` |
| 4 「場所を指定…」と一覧 | 済み・実機未確認(§6 の実装の記録) | `010cb11` |
| 5 フォルダの設定 | 済み・実機未確認(§7 の実装の記録) | `0b9195a` |
| 6 自動リネーム | 済み・実機未確認(§8 の実装の記録) | `856bed4` |
| 検証の CI への移し替え(3d〜6) | 済み(下の「CI へ移した項目」) | `e25736c` |
| 7 アプリの控え | 済み(§9 の実装の記録) | `6c29f52` |
| 8a 保存データの書き出し・読み込みを記録から | 済み(§10 の実装の記録) | `e57a757` |
| 8b 行へ手がかりを書くのをやめる(3c の 2) | 済み(§10 の実装の記録 8b) | `4db4b66` |
| 9 片付け | 9a・9b(同じ版で写して列を消す。世代 9)・9c(docs/ を共通の部品の説明へ。中心は docs/06「ファイル・フォルダの同定」)済み(§11) | `ebd4684`・`8fdc9fc` |
| ブランチ全体のレビュー | 指摘 9 件(実装のバグ 7 件を修正、仕様の問題 2 件は A1・B1 で実装)済み(§16) | `fa56fb9`・`ba3eb75` |
| ドキュメントの更新 | CHANGELOG(main との利用者に見える差分)・MANUAL・README・CLAUDE.md・docs/ | `823ad5c` |
| 10 | 未着手 | ― |

今のブランチの 5 コミット(旧ブランチの範囲): 1 `c1a555b` ホームの左ペインと改名(旧 1〜5)/ 2 `0c7afe1` 同期・編集モードの廃止ほか(旧 6〜62)/
3 `9ed456d` 同定の共通化の調査・仕様・計画(旧 63〜69)/ 4 `44600cd` 実装の段 1〜8(旧 70〜90。`84cf547`〜`a089a71`)/
5 `f474ecc` 段 9・レビューの修正・A1・B1・ドキュメント(旧 91〜95)。各コミットの木は、その範囲の最後の旧コミットの木と同じ。

各段の細かい決定と、上の計画から変えた所は、各段の「実装の記録」(§3〜§10)に書いてある。段 3d 以降は実機で確かめていない
(GUI でない項目は CI へ移した ―― 下の「CI へ移した項目」。実機に残るのは GUI の見た目と操作だけ)。テストの数は 2,415(B1 の時点)。

**この時点の大事な事実(段 9 の後)**:
- 4 つの表の手がかりの列・`BookCollection.autoFolderVolume`・`BookLayoutSettings.externalCoverBookmarkData` は**世代 9 で外した**。世代 8 以前の
  ストアは、いつもの定義で開く前に `StoreHintMigration` が中間の定義(世代 8 の凍結した写し + `externalCoverPath`)で開いて記録へ写す
  (§11 の 9b の実装の記録)。起動後の写し取り(`FileRecordSeed`)は消した。**中間の定義は今後モデルを変えても書き換えない。**
- 起動時に、どこからも指されていない記録を消す(`AppStores.pruneUnreferencedFileRecords`)。**記録をパスで引く所を足したら、残す一覧にも足す**
  (足し忘れると、その記録のブックマーク = 許可が次の起動で消える)。
- 「パスの下か」を文字列で比べる所は `PathSpellings`(リンクのよく使う項目の綴り → 実体の綴り)を通す(§16-A1)。
- **このブランチはまだリリースしていない**。Debug のストアは、新しい版のテストを初めて走らせたときに世代 9 へ移った(足りなかった記録 23 件を写した)。

### この日に決まったこと(利用者)

- 作業は `home-left-pane` の上に積む。段ごとにテスト全体と `check-all.sh` を通してコミットする(コミットは利用者が都度指示した)。
- Finder で開く経路では macOS がリンク・エイリアスを行き先に直して渡す(実測)。仕様 §2・§8・§10 をその形に直した。
- 登録を断った本(リンク・エイリアス・ゴミ箱の中)を開いたときは、見た目はシークレットフォルダの本と同じ、説明の文だけ理由別
  (「ゴミ箱の中の項目なので、履歴と保存データを残しません。」「リンク(エイリアス)なので、履歴と保存データを残しません。」)。
- 夜: 判定を全部の記録へ広げたことで範囲が広がった「応答しない共有で判定がまるごと止まる」穴は、その場で直す(利用者の指示)。
  答えは仕様 §9 のとおり「確かめられない」(状態は足していない)。

**段 4・5 の利用者の決まり(2026-12-06 夜)**:
- 共通の部品でそのまま実現できる範囲で、既存の UI の挙動を再現する。UI の部品もなるべく共通化する。
- 黙ってコレクションなどから外さない。複数冊を外すものは、必ず理由を添えた一覧のシートで尋ねる(1 冊だけを外すダイアログのボタンは今のまま)。
- 共通化に伴う新しい扱いの標準に合わせてよい(例:「場所を指定…」は判定が「見つからない」の物だけ。ゴミ箱の中・未接続には出さない)。
- **アプリの責務の線**: 利用者が自分で名前を変えた物について、アプリがするのは「見つからない」と正直に出し、直す手段(「場所を指定…」)か
  外す手段を渡すところまで。利用者が作った組み合わせ(選んだ先が別のコレクションにも入っている等)のために共通の決まりを変えない。
- 判断を求める論点は **1 つずつ** 会話に全文で出す(作業表のファイルを読ませない。メモリ `one-topic-at-a-time-in-discussions`)。

### どの口を使うか(段 3d・3e で決まった形。新しいコードはこのどれかを通す)

| したいこと | 口 | 移動を流すか | 公開(`statusByPath`) |
|---|---|---|---|
| 契機(起動・切り替え・着脱)で全部を確かめる | `FileRecordStore.startAutomaticJudgement`(AppStores が起動時に 1 回) | 流す | する |
| 画面に「在る・無い」を出す(並べた本の淡色・絞り込み) | `FileRecordStore.judgeForUse(paths:)` | 記録の在る本だけ流す | 記録の在る本だけ |
| アプリの中の変更の直後に、関わる本を確かめ直す(R4-3) | `FileRecordStore.judgeWithoutFollowing(paths:)` | 流さない | しない |
| 保存データから本の URL を得て読む・開く | `StoredBookLocator.resolveNow` / `resolve`(FileIO の上) | 流さない | しない |
| 判定の答えから自分の表示を組み直す | `FileRecordStore.judgementFinished` を購読(コレクションの確かめの形) | ― | ― |
| 見つからない物に新しい場所を教える(段 4) | `FileLocating.locate`(本もフォルダも)→ `FileRecordStore.relocateAtUserRequest` | 流す(利用者の操作なので「起動の間に 1 回」を通さない) | ― |
| フォルダの設定を書く(段 5) | `FileRecordStore.prepareFolderSettings`(画面の入口)/ `registerFolderSettings`(起動時・読み込み) | ― | ― |
| 見つからないフォルダの設定を画面に出す(段 5) | `MissingFolderSettings`(値の写し)+ `MissingFolderMark` / `FolderSettingLocating` | ― | ― |

- 「見つからない」と出すのは `FileJudgement.Status.isNotFoundForSavedData`(見つからない・ゴミ箱の中)。未接続・確かめられないは
  「分からない」で、淡色にも削除の候補にもしない。動いた本は付け替えで付いていくので「在る」。
- 記録の無いパス(ブックマークも番号も無い行)は、`judgeForUse` がパスだけで確かめる(記録は作らない ―― 仕様 §1)。
- 画面ごとにブックマークを解いて `fileExists` を見る確かめを**書かない**(3d・3e で 6 つ消した。§0 の 1)。

### 守ること

- **新しく書く関数ごとに、書いた時点で確かめて報告する**: ファイルに触るなら `FileIO` の上か / メインで全件をなめるなら `@Model` の
  属性を 1 件あたり何回読むか(値の写しで持つ)/ 保存が件数ぶん走らないか(まとめて 1 回)。段 2 でこれを怠り、1 万冊の登録が 10 分を
  超え、確かめの準備がメインを秒単位で塞ぎ、判定をメインで同期に呼んだ(利用者に「なぜ繰り返すの」と言われた。メモリ
  `main-thread-cost-check-per-function`)。**`nonisolated` の async 関数は呼んだ側のアクターで走る**(`FileRecordStore.judgePass` の
  FileIO の外の部分はメイン。そこでは配列・辞書の操作だけにする)。
- 判定・登録・実体のパス・ボリュームの問い合わせ(`FileJudgement.judge`・`FileRegistration.inspect`・`FileIdentityChecks` の
  ブロッキングする関数、それを呼ぶ `StoredBookLocator.resolveNow`)は、Debug のアプリでメインから呼ぶと止まる
  (`FileIdentityChecks.assertOffMain`。テストの中では止めない)。
- `FileRecordStore` は記録の属性を読まないための値の写しを 3 つ持つ(`cachedProbes`・`pathByNode`・`nodeByPath`)。**索引
  (`cachedIndex`)を書き換える所では必ず一緒に保つ。** 何冊もまとめて登録する所は `register(_:saving: false)` と最後に 1 回の保存
  (`FileIdentityScaleTests` が保存の回数を数える)。
- **判定の答えを待って組み直す所(`judgementFinished` を購読する側)で `judgeForUse` を呼ばない**: `judgeForUse` も判定の回を回し、終わると
  `judgementFinished` が届くので、組み直し → 判定 → 組み直しが回り続ける(段 5 で一度テスト全体が止まった)。判定の回に入れるのは記録のある
  パスだけ(記録の無いパスは答えが出ず、毎回頼み直しになる)。
- 判定の列: 回がメインで始まる(材料を写す)までの頼みは 1 回にまとめる(`queuedJudgement`)。1 本の Task が列の空くまで回し、
  **どの道でも `judgementTask` を外してから** `judgementFinished` を送る(外し忘れで待つ側がメインを占有し、全体テストが止まった)。
- ネットワークのボリュームは束ごとに期限(`remoteJudgementLimit`)。期限切れの仕事が戻るまでそのボリュームに触らない
  (`busyRemoteMounts` ―― 束を始める前に入れ、仕事が戻ったら外す。期限の後に入れると残りうる)。
- 裏の仕事は `releaseResources()` の後に表に触らない。
- テストの口: `judgeProbe`(止まる判定を差す)・`makeJudgementContext`(作り物のマウント表・ブックマークのオプション)・
  `remoteJudgementLimit`・`judgementPassCount`(なめた回数)・`isJudgementStillWaiting(onMount:)`・`saveCount`。

### 答えが変わった所(段 3d・3e。利用者に見える)

- 保存データだけの本(読書位置・ブックマーク・メタデータ)も、アプリの外で名前を変えた・移したら、起動時だけでなくアプリへ切り替えた
  とき・ボリュームの着脱でも付いていく(仕様 §4)。
- メタデータの編集・保存データの掃除のウインドウ: 許可したフォルダの外の本も「見つからない」と言える(lstat は許可なしで答える)。
  本でないフォルダ(棚)はその場所に在れば「在る」(本でないフォルダの保存データは起動時の掃除が消す)。フォルダの本の中身は見ない。
- 書き出しの候補・保存データの書き出し: ゴミ箱の中の本は「見つからない」。
- 応答しない共有の上の本は、5 秒で「確かめられない」(コレクションでは今までの「場所を確定できない」の淡色)。

### 確かめ方

- テスト: `xcodebuild … build-for-testing` の後、`test-without-building`(署名つき、Debug のアプリを先に終える)。このセッションでは
  1 つのコマンドの中で `nohup` で走らせて終わるまで待つ形(フックが「アプリを起動しうるコマンドは裏で走らせない」と止める)。
  全体で約 55 秒。テストの数は 2,415(B1 の時点)。件数は `xcrun xcresulttool get test-results summary` で数える(ログの行数は当てにならない ――
  テストを消し過ぎたのに気づいたのはこの件数の差だった)。
- Release の警告: `xcodebuild … -configuration Release QOO_CI_WARNINGS_AS_ERRORS=YES build`。テストのターゲットには前からの
  `non-Sendable parameter '$6'` の警告が 2 つある(この作業のものではない。CI はアプリのターゲットだけを警告で落とす)。
- 実機: `scripts/dev/file-identity-devcheck.py`(段 2 の確認の道具。docstring に手順と注意)。Debug の制御口に `collectionState`・
  `refreshCollections` を足してある。走らせる前にスリープ対策と、出うるダイアログの予告。
- サンドボックスの中の API の答え: docs/12「サンドボックスの許可を測る探査アプリ」の形(段 0 で使った探査アプリの作り方)。

### 次にやること

**利用者の決定(2026-12-06 夜)**: 実機の確認は最後にまとめてやる。段 7 以降を先に進める(下の 1 は最後へ回す)。
**検証の方針(同日、利用者の指示)**: 内部にテストの口を設けて CI で網羅するのが基本。実機は GUI の操作・表示など、実機でしか確かめられない部分に
限る。作り直した仕組みもこの前提で検証する(メモリ `verify-in-ci-real-device-only-for-gui`)。段ごとの作業表に「CI で見るもの / 実機で見るもの」を書く。

**CI へ移した項目(2026-12-06 夜。以前は下の実機の一覧にあった)**:
- 3d (a) 読書位置だけの本を Finder で改名 → アプリへ切り替え → 付いてくる: `ExternalMoveTests.readingStateFollowsAnOutsideRenameOnActivation`
  (契機の知らせの箱を差す口 `startAutomaticJudgement(appCenter:workspaceCenter:)` を足した。切り替え・着脱の知らせで回ることは
  `FileRecordStoreTests.automaticJudgementFollowsActivationAndMounts`)。
- 3d (b) 保存データの削除のウインドウの判定(在る・本でないフォルダ・見つからない・ゴミ箱の中・未接続・「場所を指定…」を出す物):
  `LibraryCleanupTests.existenceFollowsTheSharedJudgement`。メタデータの編集は `MetadataEditorModelTests`(段 3d の 2 で書き換え済み)。
- 3d (c) 2 万件の判定の回のメインの所要: 計測の口 `FileRecordStore.lastJudgementMainCost` を足し、`FileIdentityScaleTests.judgingManyRecordsKeepsTheMainActorFree`
  が上限 1 秒(桁の崩れだけを捕まえる値)で見る。手元の Debug で 2 万件 約 10 ms。
- 3d (d) 応答しない共有で 5 秒後に「確かめられない」: `FileRecordStoreTests`(`remoteJudgementLimit`・`judgeProbe` で止まる判定を差す。段 3d の 1 の続き)。
  利用者の NAS での実測はしない。
- 4 の付け替えの流れ(パネルの答え → 付け替え →「ほかの N 冊」→ 付け替えられなかった本): `FileLocatingTests`(`SheetScripting.$responder`)。
- 5 よく使う項目が Finder の改名に付いていく: `FolderSettingIdentityTests.allFolderSettingsFollowOutsideRenames`。見つからない設定の一覧: 同 `missingSettingsAreListedAndLocatable`。
- 6 対象が Finder の改名に付いていき確認待ち・見つからない対象の OFF と「場所を指定…」・ゴミ箱・未接続・リンクを断る: `AutoRenameServiceTests`(本物の
  FSEvents)・`FileBrowserAutoRenameMenuTests`・`FolderSettingIdentityTests.autoRenameTargetsJoinTheSharedIdentity`。

1. **実機の確認(GUI の見た目と操作だけ。最後にまとめて)**(利用者に聞く。手順・道具・出うるダイアログと押し方を先に全部書いてから 1 本ずつ ――
   §0 の 7。使い捨てのボリュームに合成名の本とフォルダを置く):
   - 段 3d: メタデータの編集・保存データの削除のウインドウの淡色の見た目。
   - 段 4: コレクションの「見つかりません」のダイアログ(右から「OK」「場所を指定…」「コレクションから削除」。Finder のエイリアスのダイアログと
     撮り比べる)、見つからない本の一覧の行の「場所を指定…」、「ほかの N 冊」のシート、付け替えられなかった本の一覧、保存データの削除の
     ウインドウ、メタデータの編集の右クリック。`HostedSheet` で出すシートの大きさ・見た目。
   - 段 5: 自動登録の欄の「場所を指定…」、スマートライブラリの対象・シークレットフォルダ・よく使う項目の印(すりガラス面の輪郭も ―― CLAUDE.md)、
     「見つからない項目…」のフォルダの節と「完了」だけの一覧の見た目。
   - 段 6: 自動リネームの設定ウインドウの確認待ちの帯と確認のシート(0 件の一覧)、対象の行の「場所を指定…」、「見つからない項目…」の行の文、
     「フォルダを追加…」でリンクを選んだときの断りの文の見え方。
   - 段 7: 書き出し先の環境設定に出るパスが、フォルダを動かした後の場所になっていること。
   実機の確認では、上の段ごとの項目に加えて、**リンク・ゴミ箱の中の本を開いたときの知らせ**(「リンク(エイリアス)については何も保存しません。」
   「ゴミ箱の中の項目については何も保存しません。」とシークレットフォルダの本と同じ見た目)も見る。A1・B1 は CI で見ている(画面の変化が無い)。
   **結果(2026-12-07 未明、済み)**: 使い捨ての APFS のイメージ(QvGui)に合成名の本、Debug の保存データは中身を退けて空から(終わりに戻し、
   設定の差 0 件)。道具は scratchpad の `gv/gv.py`・`gv/cases.py`(パネルは Debug だけの `answerNextPanels` で答える)。上の項目はすべて
   見た目・操作とも期待どおり。途中で見つけた実装のバグ 1 件(「ほかの N 冊」で付け替えた本の行が見つからない項目の一覧に残る)は直し、
   新しいビルドで両方の行が消えるのを確かめた(`FileLocating.Outcome.relocated` に `from:`、`relocatedFromPaths`)。
   気づいた小さな点: (a) 重なりのシートは題が「外しますか?」でボタンが「削除」、(b) 自動リネームの規則名が見つからない項目の
   一覧で “「.zip」→「.cbz」” と引用符が二重、(c) 開いたままの環境設定の書き出し先のパスは、フォルダを動かしても画面を描き直すまで古いまま
   (記録は付け替わっている)、(d) 「ほかの N 冊」のシートは 1 冊でも一覧の枠が高い。**2026-12-07 にすべて直した**: (a) 題を用語表の
   「削除」に揃えた(「次の本を、コレクションから削除しますか?」。同期の一覧の題も)、(b) 規則名は文に置く形で渡し(付けた名前だけ “…”、
   `AutoRenameRule.nameInSentence`)、行の説明では囲まない、(c) 付け替えで記憶を書き換えたら `LastUsedFolderMemory.didRelocate` を送り、
   環境設定の行が描き直す、(d) 3 冊までは枠を行に合わせる(`LocateOtherBooksSheet.rowsShownWithoutScrolling`。テストホストの ImageRenderer で
   1 冊・3 冊の見た目を確かめた。実機の GUI ではまだ見ていない)。リンクの本は Finder・`open`・ファイルブラウザからは
   どれも実体へ解かれて届くので、「リンク(エイリアス)なので…」の知らせはパスを直接渡した開き方(制御口の `open`)でだけ確かめた。
2. **段 9(片付け、§11)**: **済み**(9a・9b・9c。9b は「列を残す」(B)をいったん決めた後、同じ夜に「同じ版で写して列を消す」(C)へ
   改めた ―― §11)。ブランチ全体のレビュー(§16)とドキュメントの更新も済み。上の 1(実機の確認)は 2026-12-07 に済み。**段 10(§12)も
   2026-12-07 に実装した**(画面の実機確認も同じ日に済み ―― 作業表 §7。CHANGELOG 等も更新済み)。
   以下は当時の記録:
   作業表 `file-identity-stage9-worktable-2026-12-06.md` を会話に全文で出した(2026-12-06 夜)。利用者の答え待ちだった問い:
   段 9b(列を消す)をいつやるか。
   - A(提案した): 次のリリースでは列を残して写し取りを一度走らせ、列を消すのはその次以降のリリース(次のリリースを飛ばして更新した人だけ手がかりを失う)。
   - B: 列は消さずに残し続ける(読み書きは止めたまま)。
   答えをもらってから着手する。A なら今は 9a(行の控えを読むのをやめる・本でないフォルダの確かめの材料を記録から・`/private` を外す比べ方 2 か所・
   外部の表紙の画像を記録へ・使わなくなった型)と 9c(docs/ だけ)を進め、9b は「次のリリースの後」として計画に残す。
   **CLAUDE.md・MANUAL・CHANGELOG は「ドキュメントを更新」の指示があるときだけ**(9c に含めない)。段 10 は §12。

作業表: 段 4 = `file-identity-stage4-worktable-2026-12-06.md`、段 5 = `file-identity-stage5-worktable-2026-12-06.md`、段 6・7 も同じ名前の形。

## 16. ブランチ全体のコードレビュー(2026-12-06 夜)

`home-left-pane` の main からの差分全体(92 コミット)を `/code-review high` で見た。指摘 9 件を、実装のバグと機能仕様に起因する問題に分けた。

**実装のバグ(直した。未コミット)**:
1. 判定: 記録したパスがゴミ箱の中(「置き換える」で付け替えた行き先 ―― `replacedIntoTrash`)でも「在る」と答えた → 1 段目でゴミ箱の中なら
   「ゴミ箱の中」(`FileJudgement.judge`)。仕様 §3 どおり。
2. 記録の掃除(仕様 §1「どこからも指されなくなった記録は起動時に 1 回まとめて消す」)が呼ばれていなかった → `AppStores.pruneUnreferencedFileRecords`
   (起動の仕事の最後。残すのは KnownBooks・フォルダの設定・履歴・前回の本・パネルの控え・外部のカバー画像・開いている本)。この起動で登録・
   付け替えた記録は消さない(`touchedThisSession` ―― 開いた直後の本は、読書位置の行がまだ無い)。**記録を引く所を足したら、残す一覧にも足す。**
3. 本を開くときのページ一覧のキャッシュの、シークレットフォルダの確かめが渡された綴りだけを見ていた(読み込むのは実体のパス)→ 両方で見る。
4. 自動登録の欄: 打ったパスがファイルでも「見つかりません」を出さなくなっていた(段 5 で `FolderExistenceProbe.isDirectory` から移したときに抜けた)→ 戻した。
5. 共通の知らせの箱: アプリの中の知らせをいつも先に配っていた(外での移動 A → B の後に同じまとめる間で B → C が届くと逆順に当たる)→ 届いた順に配る。
6. 外での移動を試した印(`outsideMoveAttempted`)が起動の間ずっと残り、A → B → A → B の 3 回目が流れなかった → 記録が古いパスを離れたら忘れる。
7. リンクを辿る `FileBrowserLinkResolver` が `URL(fileURLWithPath:)`(向きを渡さないと stat する)で、断る前に共有の段へ触っていた → `URL(filePath:)`。

テスト: `FileIdentityPartsTests.recordedPathInsideTheTrashIsInTrash`・`FileRecordStoreTests.pruningKeepsReferencedAndFreshRecords`・
`FileSystemChangeTests.changesAreDeliveredInReportOrder`・`ExternalMoveTests.repeatedOutsideRenamesAreAllFollowed`(全体 2,411)。

**機能仕様に起因する問題**(A は A1、B は B1 に決まり、実装した ―― 下の 16-A1・16-B1):

A. **実体のパスと、リンク越しの綴りが両方出回る**(シークレットフォルダの照合)。仕様は「記録するパスは実体のパス」と決めたが、「パスの下か」を
   文字列で比べる所(シークレットフォルダ・同期フォルダの直下・よく使う項目の下)へ、**実体のパスでない綴りが届く場合**を決めていない。
   ファイルブラウザはリンクのよく使う項目の下を、リンク越しの綴りのまま並べる(`FileBrowserTreeWatchPlan` が FSEvents の実体のパスを
   リンクの行へ写し戻す)。シークレットフォルダは段 5 から実体のパスで登録され、以前の版のリンク越しの綴りの設定も判定の「綴り違い」で
   実体のパスへ書き換わる。そのため、リンクのよく使う項目の下でシークレットフォルダの中を開くと、サムネイルのキャッシュ・コレクションへの
   追加の確かめなどの照合が外れ、記録が残りうる(ブランチより前は逆向きに、実体のパスで開いた本が外れた)。
   見直し案(推す順):
   - A1 **綴りの対応表を共通の部品に 1 つ持つ**: リンクの根(よく使う項目・フォルダの設定のうちリンクを通るもの)ごとに「リンク越しの頭 →
     実体の頭」を FileIO の上で求めて持ち(`FileBrowserTreeWatchPlan` が根ごとに求めている値と同じ)、比べる所は文字列のまま実体の綴りへ写して
     から比べる(ファイルには触らない ―― メインからも呼べる)。仕様 §1 に「比べるときは実体の綴りへ写す。写す表は共通の部品が持つ」を足す。
   - A2 ファイルブラウザもリンクの根の下を実体の綴りで並べる(綴りが 1 つになる)。見た目のパス(パスバー・ウインドウの題)が実体のパスに変わる。
   - A3 照合の入口ごとに FileIO で実体のパスを求める(呼ぶ所が多く、メインから同期に呼ばれている所があるので、入口ごとの作り直しになる)。
B. **「場所を指定…」の「ほかの N 冊」に許可が付いてこない**。仕様 §6 は「同じフォルダに在った、ほかの見つからない本を同じ場所へ付け替える」と
   決めたが、パネルで選んだ 1 冊の許可しか得ていない。ほかの本のブックマークはパスから作れない(許可の外 ―― review §4-8)ので、付け替えた
   本は「在る」と出るのに、許可したフォルダの外では開けない。名前の変更に付いていけないボリューム(exFAT・NAS ―― この機能がいちばん要る所)で、
   古いブックマークも解けない。
   見直し案(推す順):
   - B1 **開けるものだけを「ほかの N 冊」に入れる**: ブックマークを作れた本(新しいフォルダが許可の中)だけを並べ、作れなかった本は入れない
     (1 冊ずつ「場所を指定…」で指す。そのときはパネルが許可を渡す)。文言・画面は今のまま。
   - B2 ほかの本があって許可が無いときは、パネルでフォルダを選ばせる(フォルダの許可から全冊のブックマークを作る)。画面と文言が増える。

### 16-A1. 綴りの対応表(利用者が A1 を選び、手順と状態の表に合意。2026-12-06 夜に実装 ―― `PathSpellings`、テスト `PathSpellingsTests`)

**前提の実測(2026-12-06)**: `URLResourceKey.canonicalPathKey` は**途中のリンクは解くが、末端のリンクは解かない**(`~/work/link` → そのまま、
`~/work/link/Secret` → `~/work/real/Secret`。サンドボックスの外の swift で測った)。そのため、以前の版で足したリンクのよく使う項目(`~/nas`、
末端がリンク)は判定で「在る」のままリンクの綴りで残り、その下のシークレットフォルダ(`~/nas/秘密`、途中がリンク)は「綴り違い」で
`/Volumes/X/秘密` へ書き換わる。ファイルブラウザはよく使う項目の下を `~/nas/秘密/…` で並べるので、照合が外れる。段 5 から、リンクそのものを
よく使う項目に足すことはできない(登録が断る)ので、リンクの根は以前の版から残ったものだけ。

手順:
1. 共通の部品に**綴りの対応表**(リンク越しの頭 → 実体の頭)を 1 つ持つ(アプリ全体で 1 つ。ロックで守った値の写し ―― シークレットフォルダの
   照合役 `appWideMatcher` と同じ持ち方。テストは自分の表を渡す)。
2. 表に入れるのは、**よく使う項目の根のうち、リンクを辿ると別のパスになるもの**。辿り方は自動登録フォルダの実体のパスと同じ
   (`FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed`: リンクを 1 段ずつ読み、共有の段の手前で止める ―― 共有には触らない)。
   作るのは FileIO の上で、起動時・よく使う項目が変わったとき・ボリュームの着脱のとき。
3. 「パスの下か」を文字列で比べる共通の比べ方(シークレットフォルダの照合のすべての入口・`isListed`、同期フォルダの直下か)は、比べる前に
   表で実体の綴りへ写す(いちばん深い頭を 1 つだけ。両側とも)。ファイルには触らない(メインからも呼べる)。

| 届く綴り | 例 | 比べる前の形 |
|---|---|---|
| 実体のパス | `/Volumes/X/秘密/a.zip` | そのまま |
| リンクのよく使う項目の下 | `~/nas/秘密/a.zip` | `/Volumes/X/秘密/a.zip` |
| `/tmp`・`/var` | `/tmp/x` | 頭の `/private` を揃える(今まで通り) |
| 表を作り終える前(起動直後) | ― | 写さない(今と同じ) |
| リンクの先が応答しない共有 | `~/nas` → `/Volumes/X`(SMB) | リンクを読むのはローカルなので表に入る |
| リンクが循環・読めない | ― | 表に入れない |

必ず動く場面:
- リンクのよく使う項目の下にあるシークレットフォルダの中をアイコン表示で見ても、サムネイルをディスクへ保存しない。
- 同じ場所からコレクションへ足す・スマートライブラリの対象へ足すときも、シークレットフォルダの本は入らない。
- 右クリックに「シークレットフォルダから外す」が出る(`isListed`)。
- 実体のパスで開いた本は、今まで通り照合に当たる。
- よく使う項目を外すと、その綴りは表から消える。

範囲外: よく使う項目以外の経路で入るリンク越しの綴り(「フォルダへ移動」でリンクを含むパスを打つ等)・大小文字の違う綴り(今まで通り)・
フォルダのアクセス許可の照合(`FolderAccessStore.isPathCovered`。段 10 で扱う)。

実装の記録: `Services/FileIdentity/PathSpellings.swift`(表・`comparable`・`make`・アプリに 1 つの表)。`AppStores.refreshPathSpellings` が、
アプリに 1 つのストアのとき(`Dependencies.isAppWide`)だけ、よく使う項目の変化(`$items`)・ボリュームの着脱で FileIO の上で作り直し、
シークレットフォルダの照合役を作り直す(`SecretFolderStore.refreshSpellings`)。`SecretFolderStore.Matcher` と `CollectionStore.DirectChildMatcher` は
表を持ち、両側を写して比べる(`isListed` などの `SecretFolderStore.comparable` もアプリの表を通す)。

### 16-B1. 「ほかの N 冊」は開ける本だけ(利用者の決定 B1。2026-12-06 夜に実装)

`FileLocating.otherBooks` は、登録を受けられ**ブックマークを作れた**本だけを返す(仕様 §6 に追記)。テストホストはいつもブックマークを作れるので、
確かめの口 `FileLocating.inspectOther` を足し、`FileLocatingTests.otherBooksWithoutABookmarkAreLeftOut` が作れなかった本を外すことを見る。
画面と文言は変えていない。
