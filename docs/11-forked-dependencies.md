# 11. 依存ライブラリとフォーク

qooViewer は6つの Swift パッケージに依存します(下の表の 5 つと、[qooMeta](#qoometa2026-09-21))。うち2つは開発者自身のフォークで、
`Package.resolved` の revision で固定しています。

| パッケージ | 参照先 | 固定方法 | 用途 |
|---|---|---|---|
| ZIPFoundation | `weichsel/ZIPFoundation` | バージョン 0.9.21 | zip / cbz / EPUB(zip コンテナ)の読み取り、CBZ / EPUB・コレクション表紙の書き出し、ファイルブラウザの圧縮。使うのは書庫の共通部品 `Services/Archives/` の中だけ(`ZipWriter`・`ZipCompressor`・読み手。2026-12-18、`check-api-bans.py` の Q42) |
| SevenZip.swift | **`qoo-oji/SevenZip.swift`** ブランチ `streaming-extract` | revision `a829617` | 7z / cb7 の読み取り |
| Unrar.swift | **`qoo-oji/Unrar.swift`** ブランチ `memory-archive` | revision `c3fb525` | rar / cbr の読み取り |
| Sparkle | `sparkle-project/Sparkle` | **正確な版** 2.11.1(`exactVersion`) | 自動アップデート(2026-10-10。→ [下](#sparkle2026-10-10)) |
| StackNestViewerKit | `shelfsmith/StackNestViewerKit`(フォークではない) | **正確な版** 0.4.0(`exactVersion`) | StackNest の本の参照ファイル(`.stacknestbook`)の読み取り・通信・読書位置の書き戻し(下の「StackNestViewerKit」) |

フォークの作業ツリーは、開発機ではリポジトリの隣(`../SevenZip.swift`、`../Unrar.swift`)にあり、
どちらも `origin` = qoo-oji、`upstream` = mtgto(本家)という remote 構成です。各フォークには
それぞれ自身の記録(`docs/StreamingExtraction.md`、`docs/MemoryArchive.md`、いずれも日本語)と
テストがあります。本章はそれらの要約と、**qooViewer 側から見た理由**を書きます。
フォーク側の docs のほうが実装の細部は詳しいので、変更するときは必ずそちらも読んでください。

どちらのフォークも、フォーク独自の機能(ストリーミング取り出し、メモリからの読み取り)は
**upstream へ還元する予定はなく、フォークとして育てる前提**です。ただし作業の途中で見つかった
**本家由来の不具合**は別で、SevenZip.swift のぶんは 2026-09-06 に4本の PR に分けて送り、
upstream v0.3.0 / v0.4.0 に入りました(→ [upstream へ出した PR](#upstream-へ出した-pr))。

---

## SevenZip.swift フォーク(`streaming-extract`)

### 何が問題だったか

本家の `Archive.extract(entry:)` は LZMA SDK の `SzArEx_Extract` を使います。これは、エントリを
1つ取り出すために、そのエントリが属する**ソリッドブロック(7z の "folder")全体**をひとつの
バッファへ伸長し、別のブロックを要求するか `Archive` が解放されるまで保持し続けます。
7-Zip の既定はソリッド圧縮なので、GB 級の cb7 では **GB 単位のメモリが本を開いている間ずっと
常駐**し、しかもページ1枚を見るたびにブロック丸ごとの伸長が走っていました。

qooViewer はメモリ使用量を実測で詰めていく方針なので(→ [05](05-page-display-and-memory.md))、
ライブラリの外側では対処できないこの常駐が最後に残った大物でした。

### 何を加えたか

フォークのコミット順に:

| コミット | 内容 |
|---|---|
| `91f5110` Add streaming extraction with bounded memory | 引き出し型(pull 型)のブロックデコーダ `7zFolderStream.{h,c}`(C)と Swift API `ArchiveStreaming.swift`。メモリを「デコーダの状態(LZMA 辞書)+数百 KB」に抑える。設計は The Unarchiver(XADMaster)の `CSStreamHandle` / `XAD7ZipParser` を手本にした |
| `42950ba` Add opening archives held in memory | `Archive(data:)`。メモリ上のバッファを読む `ISeekInStream` 実装(`7zMemInStream.{h,c}`)。入れ子の 7z を一時ファイルに書き出さずに開くため |
| `381c826` Fix filter tails, read backwards from the dictionary, verify file CRCs | BCJ 等のフィルタ末尾の持ち越しの不具合修正、LZMA 辞書の範囲内での後方読み(replay)、ファイル単位の CRC 検証 |
| `81730ce` Add a history ring … → `979634b` Revert | 辞書の外へ戻るための履歴リングを一度足したが、**撤回**。「メモリを減らすためのフォークに、別のバッファを足すのは筋が通らない」という判断。qooViewer 側で後方読みを出さない設計にした(下記) |
| `a3d93ae` Fix Entry.modified and publish the restart counter | 本家由来の日時の不具合(下記)と、`folderStreamRestartCount` の public 化 |
| `dd39320` Release the Archive when its last reference goes | 本家由来の参照循環(下記)。`Archive` が一度も解放されていなかった |
| `35800eb` Merge upstream v0.4.0 | 上の4件が upstream に入ったので取り込み。参照循環の直し方は upstream の案(`Entry.archive` 削除)に寄せ、フォーク側の回避策は捨てた(下記) |
| `f93e3eb` Add reading an archive through a caller-supplied positional reader | `Archive(reader:)` / `Archive.PositionalReader`。`7zMemInStream.c` に「呼び出し側の関数から読む」`ISeekInStream`(`CCallbackInStream`)を足した。ネットワークボリューム上の 7z を qooViewer の読み込み層(`StagedFileSource`)経由で読むため(2026-09-24。[.claude/plans/network-volume-study.md](../.claude/plans/network-volume-study.md))。短い読みを返してよい(LZMA SDK が繰り返す)。`Archive` が reader を保持する |
| `0b4c1b9` Add a limit on whole-block decoding in the BCJ2 fallback | `Archive.maxWholeBlockBytes`。フォールバック(`extract`)の前にブロックの宣言の伸長後の大きさ(`SzAr_GetFolderUnpackSize`)と比べ、超えたら何も確保せずに `LZMAError.blockTooLarge` を投げる。既定は nil(従来どおり)。qooViewer はファイルブラウザの一覧の絵(BookThumbnailer)だけが 64MB を付ける(2026-09-14 の 2 回目の監査 20) |
| `4db7571` Merge upstream v0.4.1 | upstream の LZMA SDK v26.03 への更新の取り込み(2026-10-01)。先に fork の `main` を `upstream/main` へ早送りし、その `main` を `streaming-extract` へ merge した。`7zFolderStream.c` が使う SDK の入口のシグネチャは変わっていない |
| `f7a59c1` Merge upstream v0.5.0 | upstream の LZMA SDK v26.04 / v26.05 と、`Package.swift` の `unsafeFlags(["-mcrc"])`(iOS のみ)の削除の取り込み(2026-11-01)。手順は上と同じ。SDK の差分は `CpuArch.h` のマクロ追加と `XzDec.c` のあふれ対策などで、`7zFolderStream.c` が使う入口には触れていない |
| `a829617` Merge upstream main | upstream の GitHub Actions の変更(走らせる条件をパスで絞る、`swift-format-action` v1.1.1)の取り込み(2026-12-25)。ソースの変更は無い。手順は上と同じ |

追加・変更したファイルの一覧と API の詳細は `docs/StreamingExtraction.md` にあります。要点:

```swift
// エントリを順にチャンクで受け取る(false を返すと途中で止まる)
try archive.read(entry: entry, chunkSize: 1 << 16) { chunk -> Bool in ... }
// エントリ全体、または先頭 maxByteCount バイトだけ
let data = try archive.readData(entry: entry)
let head = try archive.readData(entry: entry, maxByteCount: 4096)
// 保持しているブロックデコーダを解放する(次はブロック先頭からやり直し)
archive.discardFolderStream()
// いま保持しているデコーダのメモリ(辞書+バッファ)
let bytes = archive.residentDecoderBytes
```

- 既存の公開 API(`init(path:)` / `entries` / `extract(entry:)`)は変えていない。
- `Archive` は「最後に読んだブロックのデコーダ」を1つだけ保持する。書庫順に読む限りブロックは
  1回しか伸長されない。前方はそのまま読み進め、後方は **Copy(無圧縮)ブロック内か、フィルタ無し
  LZMA/LZMA2 の辞書(通常 16〜64MB)の範囲内なら伸長せずに戻れる**。それ以外はブロック先頭から
  やり直し。
- 対応するコーダ構成は 7zDec.c が扱うもののうち BCJ2 を除く全部(Copy / LZMA / LZMA2 / PPMd +
  フィルタ1段)。非対応(BCJ2 など)は `SZ_ERROR_UNSUPPORTED` を返し、**Swift 側が従来の
  `extract` へフォールバック**する。つまり `read` が読める範囲は `extract` 以上。
- `Z7_PPMD_SUPPORT` を有効にした(本家は未定義で、PPMd 圧縮の 7z は `extract` でも失敗していた)。
- `Archive(data:)` は渡された `Data` を**1回コピー**する(`Archive` が長く生きるオブジェクトで、
  `Data` のポインタは `withUnsafeBytes` の外で安定しないため)。
- `LZMAError` を public にし `.unsupported` / `.decodeFailed(code:)` を追加。deinit でファイルを
  閉じる(本家は閉じていなかった)。
- `include/sevenzip.h` に足す関数は `static inline` にする(通常の関数定義だと Swift 側の
  重複シンボルになる)。
- `SzFolderStream_Create` に渡す `ISzAlloc` は値で複製して保持する(Swift の `&allocImp` は
  呼び出しの間しか有効でなく、最初の実装で SIGBUS を起こした)。
- 実測(308MB・JPEG 130 枚のソリッド LZMA2、Apple M4): 全エントリを書庫順に読むと
  `extract` 8.2 s / 364MB に対し `readData` 8.3 s / **88MB**。中間の1エントリだけなら
  8.3 s / 311MB に対し 5.4 s / **35MB**。速度は同じ(LZMA SDK のデコーダの速さそのもの)。

### qooViewer 側の使い方と約束事

`Services/Archives/SevenZipArchiveReader.swift` がこのフォークの利用者です。ここで決めていること:

- `data(at:)` は `readData(entry:)`、先頭だけ要る `dataPrefix(at:maxByteCount:)` は
  `readData(entry:maxByteCount:)`、`extract(to:maxByteCount:)` は `read(entry:chunkSize:)` で
  流しながら書く。
- `residentDecompressionBufferBytes` を `residentDecoderBytes` から返し、リソースモニタの
  「7z デコーダ」として表示する(`ResourceMonitorSnapshot.sevenZipDecoderBytes`)。本を閉じれば
  `releaseAllResources` → reader 解放で消える。
- 入れ子の 7z は、予算(環境設定「入れ子書庫をメモリに置く上限」)に収まるなら `Archive(data:)`
  でメモリから開く。収まらなければ一時ファイル(→ [04](04-book-loading.md#入れ子の書庫))。

**ソリッド 7z で後方読みを出さない約束事**(履歴リングを撤回した代わりに、読む側で守る):

1. 本を開いた直後の下調べ(寸法の取得とサムネイル生成)は、**専用の reader で書庫順**に行う
   (`PageLoader.beginWholeBookScan` / `scanPage` / `endWholeBookScan`)。表示用の reader と
   混ぜない。順序は「現在位置から末尾まで、次に先頭から現在位置の手前まで」。前後交互は禁物
   (実測: 250MB・100 ページの cb7 を中央から再開して 275 秒 → 書庫順で 10 秒)。
2. 調べた寸法は構造キャッシュ(`BookPageListCache.pageSizes`)へ永続化し、2回目以降は書庫に
   触らない(`PageLoader.persistPageSizesIfNeeded`)。
3. 先読みは**進行方向だけ**(`PageLoader.prefetch(direction:)`)。逆方向のページは辞書の範囲を
   超えるとブロック先頭からのやり直しになるため。
4. ページのヘッダー情報(寸法・形式)は、表示のために読んだバイト列から取る。ヘッダーのためだけに
   書庫へ戻らない。
5. 「後方」の基準はデコーダの位置であって、表示中のページではない。

これらは [05](05-page-display-and-memory.md#ソリッド-7z-の読み方) にも書いてあります。
7z に触るアクセス順を変えたら、**「ブロック先頭からのやり直し回数」を数えて**確かめてください
(`archive.folderStreamRestartCount`)。

### 既知の制限

- BCJ2 はストリーミングせず `extract` に任せる(x86 実行ファイル向けの構成で、画像用途では出ない)。ブロック丸ごとを最初に確保するので、
  細工された書庫では小さなファイル 1 つを読むだけで数百 MB を確保させられる。頼まれていないエントリを読む一覧の絵は `maxWholeBlockBytes` で
  上限を付ける(本として開いたときは付けない ―― 利用者が開いた本は読む)。
- BZip2 / Deflate / 7zAES は 7zDec.c 側にも実装が無く、どちらの経路でも読めない。
- `Archive` はスレッドセーフではない(本家と同じ)。qooViewer では `PageLoader`(actor)の中で
  しか触らない。

### upstream から直したもの(2026-09-05)

- **`Entry.modified` が常に nil だった。** `Archive.init` の
  `SevenZip_SzBitWithVals_Check(&db.MTime, i) == 0` は条件が逆で(このマクロは値が**ある**ときに
  非 0 を返す。`7z.h`)、日時を持つ書庫でも nil になり、逆に日時を持たない書庫では `MTime.Vals` を
  NULL のまま読んでいました。そのためコンテキストメニュー「情報を見る」の日時が 7z の本だけ
  空になっていました(qooViewer の `ArchiveReaderTests.entryDates` で発見)。`!= 0` と `Vals` の
  nil 検査へ直し、FILETIME → Unix 時間の計算も 1970 より前でアンダーフローしないよう Double に
  しました。フォーク側の `EntryDateTests` + フィクスチャ 2 本(`mtime.7z` / `no_mtime.7z`)。
  **これは本家(mtgto/SevenZip.swift)から引き継いだ不具合**で、最初の実装(2021-10-18 の
  `Implement`)から現在の `upstream/main` まで同じままです。
- **`Archive` が一度も解放されていなかった(2026-09-06)。** `Entry` は自分の `Archive` を強参照で
  持ち、その `Archive` が `entries: [Entry]` を保持していたため参照循環になり、`deinit` が走りません。
  つまり `PageLoader.releaseAllResources` で reader を捨てても、ファイルディスクリプタ・索引・
  `outBuffer`・**ブロックデコーダの LZMA 辞書(16〜64MB)**、さらに `Archive(data:)` が持つ書庫バイト列の
  コピーが、本を開くたびにプロセスの終わりまで残っていました(しかも reader から辿れなくなるので、
  リソースモニタの「7z デコーダ」にも出ません)。`entries` を格納プロパティから**アクセスのたびに
  組み立てる計算プロパティ**へ変え、各ファイルの情報は archive への逆参照を持たない `EntryRecord` で
  保持するようにしました。`Entry` を持っているあいだ `Archive` が生き続ける、という意味は変わりません。
  フォーク側の `ArchiveLifetimeTests`。
- **`deinit` がファイルを閉じていなかった。** `InFile_Open` で開いた fd が残ります(上の参照循環に
  隠れて表に出ていませんでした)。フォークでは `42950ba` の時点で `File_Close` を呼んでいます。
- **PPMd 圧縮の 7z が読めなかった。** `7zDec.c` は `Z7_PPMD_SUPPORT` が未定義だと PPMd を除外しますが、
  `Ppmd7.c` / `Ppmd7Dec.c` はビルドされています。フォークでは define を追加済み。
- **`folderStreamRestartCount` を public にしました。** `SevenZipArchiveReader.folderStreamRestartCount`
  から読めるので、「書庫順に読めばブロック先頭からのやり直しは 1 ブロックにつき 1 回」を
  単体テストの回帰にできます(`ArchiveReaderTests.solidSevenZipDoesNotRestart`)。表示には使いません。
  これはフォーク独自の追加で、upstream には出していません。

### upstream へ出した PR

上のうち**本家由来の4件**は、フォークが足したコードに一切依存しないので、`upstream/main` から
それぞれ独立したブランチを切って、**1件1 PR**で出しました(2026-09-06。メンテナが取捨選択できる
ようにするため)。どれも単体で `swift test` が通ることを確認済みです。

| PR | ブランチ | 内容 |
|---|---|---|
| [#5](https://github.com/mtgto/SevenZip.swift/pull/5) | `pr/fix-entry-modified` | `Entry.modified` が常に nil |
| [#6](https://github.com/mtgto/SevenZip.swift/pull/6) | `pr/release-archive` | `Entry` ↔ `Archive` の参照循環 |
| [#7](https://github.com/mtgto/SevenZip.swift/pull/7) | `pr/close-file-in-deinit` | `deinit` でファイルを閉じる |
| [#8](https://github.com/mtgto/SevenZip.swift/pull/8) | `pr/enable-ppmd` | `Z7_PPMD_SUPPORT` を定義する |

fd リークの回帰テストは #7 ではなく #6 側にあります(参照循環を直さないと `deinit` が走らず、
そもそも観測できないため)。

**結果**(2026-09-06):#5 / #7 / #8 はそのままマージされ v0.3.0 に、参照循環は **#6 とは違う直し方**で
v0.4.0 に入りました。メンテナは `Entry.archive` そのものを削除する破壊的変更(#9)を選び、#6 は
それを受けて閉じています。#6 は `Entry.archive` を残したまま `entries` をアクセスのたびに組み立てる
案で、循環の芽が残るうえ `entries` が毎回配列を作り直すので、upstream の案のほうが素直でした
(`Entry` が値だけになるので `Sendable` にもできる)。フォークもその形に合わせ、`entries` は
格納プロパティへ戻しています。

`Entry` が `Archive` を生かさなくなったので、エントリを使う側は `Archive` を自分で持つ必要があります
(`SevenZipArchiveReader` はもともと `archive` を保持しているので、qooViewer 側の変更は不要でした)。
取り込みは `35800eb` Merge upstream v0.4.0 です。

---

## Unrar.swift フォーク(`memory-archive`)

### 何が問題だったか

unrar の公開 API(`RAROpenArchiveEx`)は書庫を**ファイルパスでしか**受け取れません。そのため、
書庫の中に入っている RAR(入れ子)を読むには、いったん一時ファイルへ書き出す必要がありました。
入れ子の zip はメモリから開けるのに rar / 7z だけ必ずディスクに出る、という非対称があり、
一時ファイルの寿命管理と容量計上を複雑にしていました。

### 何を加えたか

| コミット | 内容 |
|---|---|
| `2fb14dc` Add reading archives held in memory | メモリ上の書庫を読む(下の箇条) |
| `376bd1a` / `8beb4e5` | Swift のワークフローをフォークのブランチで・手動でも走らせる |
| `2fa1c08` Include <climits> for INT_MAX in the in-memory read path | Linux のビルドの修正 |
| `2d2982e` Add reading every entry of an archive in one pass | `Archive.forEachEntry(_:)`(下の「全エントリを 1 回で読む」)。2026-09-14 |
| `485f7d3` Add reading an archive through a caller-supplied positional reader | `Archive.Source.reader(PositionalReader)` / `RAROpenArchiveCallback`(下の「呼び出し側の関数から読む」)。2026-09-24 |
| `70fe20d` Keep unrar's error state per thread | `ErrHandler` を `thread_local` に(下の「複数のスレッドで同時に読む」)。2026-09-25 |
| `1f375d3` Merge upstream main | upstream の GitHub Actions の固定(`actions.lock`、Dependabot)の取り込み(2026-11-01)。ソースの変更は無く、unrar は v7.23 のまま。先に fork の `main` を `upstream/main` へ早送りした |
| `c3fb525` Merge upstream v0.6.0 | upstream の unrar v7.23 → v7.30 への更新と、`UnrarError.badPassword` / `largeDictionary`・`Archive.isSolid` の追加の取り込み(2026-12-25)。unrar の変更は、壊れた・細工された書庫への守り(見出しの大きさの検査、1 つの流れに違う圧縮方式が混じるソリッドの拒否、申告を超える書き出しの打ち切りなど)が中心で、フォークの改変(メモリ・読み手からの読み取り、スレッドごとの `ErrHandler`)はそのまま載っている。`isSolid` はメモリ・読み手から開いた書庫でも入る。同じ名前のテスト用の書庫が upstream に入ったので、フォークの `solid.rar` は `solid-sequential.rar` に改名した。qooViewer は足されたエラーと `isSolid` を使っていない |

メモリ上の書庫(`2fb14dc`):

- 同梱の unrar ソース(C++)の `File` クラスにメモリモード(`MemData` / `MemSize` / `MemPos`、
  `OpenMemory()` / `IsMemory()`)を足し、実際の I/O が集約されている `DirectRead` / `RawSeek` と
  `Tell` / `Close` / `IsOpened` だけを分岐させた。DLL の `DataSet` は `Archive` を値で持つため
  サブクラスで差し替えられず、`File` 自身に持たせるしかなかった。
- `Archive::OpenMemory()`(QuickOpen のキャッシュを捨ててから `File::OpenMemory`)。
- `MergeArchive`(次巻へ移る処理)は、メモリモードでは冒頭で失敗を返す。もとの実装は次巻を
  パスで開こうとして失敗するたびにコールバックへ `UCM_CHANGEVOLUME` を投げて再試行するため、
  Unrar.swift のコールバック(0 = 続行を返す)と組み合わさると**無限ループ**になる(実装中に
  実際に起きた)。
- `dll.cpp` の `RAROpenArchiveEx` を `OpenArchiveCommon` に共通化し、
  `RAROpenArchiveMem(RAROpenArchiveDataEx*, const void*, size_t)` を追加。
- Swift 側に `Archive.Source`(`.file(URL)` / `.memory(Data)`)、`init(data:password:)`、
  `init(source:password:)`。開いて閉じる処理を `withOpenArchive` に共通化。
- Unrar.swift は `entries()` / `extract()` / `comment()` のたびに書庫を開いて閉じる作りなので、
  メモリ版は各操作を `data.withUnsafeBytes { ... }` の中で完結させ、**バイト列をコピーしない**
  (SevenZip.swift 側が1回コピーするのと対照的。あちらは `Archive` が開いたまま生きるため)。
- C++ 側のパッチには `[qoo-oji fork]` のコメントで印を付けてある(数十行)。
- `fileURL` は保持プロパティから計算プロパティになった(メモリから開いた場合は `memory:` という
  プレースホルダ URL。判別は `source` を見る)。

全エントリを 1 回で読む(`2d2982e`、2026-09-14。フォークの `docs/SequentialRead.md`):

- 本家の `extract(_:)` は呼ぶたびに書庫を開き直して見出しを先頭から辿る。**ソリッドの RAR では読み飛ばすエントリも伸長する**ので、
  全エントリを 1 つずつ取り出すと書庫の大きさの 2 乗に比例する。ファイルブラウザの展開(段階 6)で、180MB・60 ファイルのソリッド RAR が
  62 秒かかった(同じ中身の非ソリッドは 1.4 秒)。
- `forEachEntry { entry in … }` は 1 回開いて見出しの順に進み、エントリごとに「読み飛ばす(nil)/ 中身をチャンクで受け取る閉包」を返させる。
  中身は `RAR_TEST` のコールバックで渡すので CRC も検証される。閉包が投げたらその場で止めて投げ直す。同じ書庫で 2.2 秒。
- ページの表示(1 枚ずつの `extract`)は変えていない。ソリッドの RAR で後ろのページほど遅いのは本家から同じ。

呼び出し側の関数から読む(`485f7d3`、2026-09-24。フォークの `docs/MemoryArchive.md`):

- メモリモードと同じ形で、`File` に `CbRead` / `CbCtx` と `OpenCallback()` を足した(位置と大きさはメモリモードの `MemPos` / `MemSize` を
  共用し、`DirectRead` だけが関数を呼ぶ)。DLL に `RAROpenArchiveCallback`、Swift に `Archive.Source.reader(PositionalReader)`。
- ネットワークボリューム上の rar を qooViewer の読み込み層(`StagedFileSource`)経由で読むため
  ([.claude/plans/network-volume-study.md](../.claude/plans/network-volume-study.md))。unrar はヘッダーを「7 バイト+残り」の 2 回の素の `read()` で読み、
  操作のたびに書庫を開き直すので、SMB では 1 回ごとに往復を待っていた。
- unrar の `File::Read` は**短い読みを「データの終わり」と受け取る**(ディスクのファイルは終わりでしか短く返さないため)。Swift 側の
  橋渡しが、バッファが埋まるまで(または 0 / -1 まで)読み手を繰り返し呼ぶ。

複数のスレッドで同時に読む(`70fe20d`、2026-09-25):

- unrar は操作の結果を 1 つのオブジェクト `ErrHandler` に持ち、DLL は `RARReadHeaderEx` / `RARProcessFile` の最後にその値を返す
  (`RAROpenArchiveEx` は `ErrHandler.Clean()` で消す)。本家ではこれが**プロセスに 1 つ**なので、別のスレッドで別の書庫を読んでいると、
  片方の失敗(CRC エラー・壊れた書庫)が、もう片方の成功した読みの戻り値になっていた(`badData` / `unknown`)。
- qooViewer ではテストを並べて走らせたときに見つかった(壊れた rar のテストと同時に走った無関係な rar の読みが、ときどき失敗した)。
  アプリでも、壊れた rar の一覧の絵と別の rar の本の読み出しが重なれば起きうる(既存の不具合。読み込み層とは無関係に、ファイルから
  読む経路でも起きていた)。
- `global.hpp` / `array.hpp` の宣言を `thread_local` にした。DLL の 1 回の操作は呼び出したスレッドで完結する(内部のワーカースレッドを
  使う `RAR_SMP` は Windows でしか定義されない)。フォークの `ConcurrencyTests` が、片方のスレッドで CRC エラーの書庫を読み続けながら
  もう片方で正常な書庫を読み、一度も失敗しないことを確かめる(修正前は 400 周で 8 回失敗した)。

### qooViewer 側の使い方

`Services/Archives/RarArchiveReader.swift` がこのフォークの利用者で、`ArchiveReading` に
`init(data:)` 相当の入口があります。入れ子の rar も 7z と同じく、予算内ならメモリから、
超えれば一時ファイルから開きます(`NestedArchiveResolver`)。展開(`ArchiveReading.readEntriesInArchiveOrder`)は
`forEachEntry` を使います。ビューアの本全体の下調べ(ページの寸法)も、ルートが rar の本は専用の reader で `forEachEntry` を
書庫順に 1 回だけ読み通します(`PageLoader.beginWholeBookScan`、2026-10-05 の効率の監査 A1。1 件ずつの取り出しはソリッドで書庫の
大きさの 2 乗の伸長になり、合成した 80 ページのソリッドの cbr で 79.8 秒 → 2.1 秒)。rar がいくつも入ったフォルダの本は書庫ごとに順に。
ネットワークボリューム上の rar は `init(source:)`(`Source.reader`)で読み込み層を通します
(`makeArchiveReader(kind:url:)` が選ぶ)。7z も同じく `SevenZipArchiveReader.init(source:)`(`Archive(reader:)`)。

### 既知の制限

- 分割ボリューム(multi-volume)はメモリからは辿れない(最初の巻に収まるエントリの一覧は取れるが、
  次巻にまたがる取り出しはエラー)。ファイルから開いた場合も本家の時点で非対応。
- **Unicode 名を一切持たない極めて古い RAR4 のファイル名は文字化けする。** unrar ライブラリが
  書庫を読んだ時点でバイト列をシステムのロケール(UTF-8)として解釈してしまい、qooViewer 側から
  生のバイト列に手が届かないため、ライブラリの外側では対処できない(README にも記載)。
  zip では `EntryNameDecoder` が生のバイト列に触れるので同じ問題は起きない。
- `Archive` はスレッドセーフではない(本家と同じ)。

---

## qooMeta(2026-09-21)

フォークではなく、作者の別リポジトリ(`https://github.com/qoo-oji/qooMeta`)を**リリースのタグで**使う依存です
(`upToNextMajorVersion` from 0.3.0。`Package.resolved` が版と revision を固定し、`scripts/ci/check-package-pins.sh` が確かめる)。
0.2.0(2026-09-22)で入った、qooViewer が頼っている約束: 名前を確定した本の `metadata.series` は確定した表記のまま
(表記だけを直したシリーズ名が、比べる形の同じほかの本の表記に戻らない)、巻数(並べ替え用)を確定できる(`ConfirmedFields.volumeSort`。
メタデータの編集ウインドウの「並べ替え用の巻数」の列。docs/07)。0.2.1 で、巻数(表示用)の後ろの「〜」「-」は、表記の中に対があれば残るようになった。
0.3.0(2026-09-27。2026-10-01 に取り込んだ)で、シリーズと巻数のほかの欄が値をいくつも持てるようになり(`BookMetadata.moreValues`)、
主のシリーズの下にシリーズを足せるようになった(`alternateSeries`・`ConfirmedFields.alternateSeries`。中核は読まない)。qooViewer は
**著者・原作・情報だけ**を複数にし(利用者の判断。足したシリーズは持たない)、原作・情報の 2 つ目からを `BookMetadata.extraValuesData` に持って、
メタデータの編集ウインドウとインスペクタに段の表示と操作を移した(docs/07「1 つの欄に値をいくつも」)。
使う製品は `QooMetaKit`(ファイル名の解析・シリーズと巻の導出の中核。Foundation だけに依存し、ファイルを読まない)と
`QooMetaRules`(同梱の既定値の JSON ―― ルールセットの `filename-formats.json`、シリーズの規則の `series-rules.json` ―― と
システムの辞書の読み込み口)。

- **qooMeta を更新すれば、中核と同梱のプリセットの JSON はそのまま入る**(利用者の指示 2026-09-21)。qooViewer が持つのは利用者の
  差分だけ(`MetadataRulesStore`)で、既定値は毎回 `BuiltInRules.bundled()` から読む。更新は Xcode の
  「Update to Latest Package Versions」か `xcodebuild -resolvePackageDependencies` の後、`Package.resolved` の版を確かめる。
- 画面(`Views/MetadataEditor/`・`Views/MetadataRules/`)は qooMeta のアプリのコードを**移植したもの**で、自動では追従しない。
  言葉の鍵(英語)と訳は `Localizable.xcstrings` に合流させてある(`"…".ui` は表示言語の `.lproj` から引く。QooMetaLocalization.swift)。
- 英単語の辞書(`/usr/share/dict/words`)はサンドボックスの中からも読める。起動直後に画面の外で読んでおく(`AppStores.init`)。
- qooMeta の型 `BookMetadata` は qooViewer の同名の @Model と重なるので、`QMBookMetadata` と呼ぶ。

## Sparkle(2026-10-10)

自動アップデートの部品です(設計と信頼の作りは [10「自動アップデート」](10-sandbox-and-security.md#自動アップデートsparkle2026-10-10))。
フォークせず本家をそのまま使い、**`exactVersion` で版を 1 つに固定**しています(ほかの依存の `upToNextMajorVersion` と違う)。
更新の署名を確かめる側の部品なので、Xcode に黙って上げさせず、版を上げるときはリリースノート ―― 特にセキュリティの修正
(2.9.2〜2.9.6 は展開時のシンボリックリンクや権限昇格の修正が続いた。https://github.com/sparkle-project/Sparkle/discussions/2838)
と、Info.plist のキーの意味の変更 ―― を読んでから動かします。

- SwiftPM の製品は事前に組まれた `Sparkle.xcframework`(binaryTarget)で、Package.swift の `checksum` で SwiftPM が中身を確かめる。
  revision は `Package.resolved` が固定し、`scripts/ci/check-package-pins.sh` が `exactVersion` と版の一致を見る。
- 署名・appcast の道具(`generate_keys` / `generate_appcast` / `sign_update`)も同じ書庫に入っていて、DerivedData の
  `SourcePackages/artifacts/sparkle/Sparkle/bin/` にある。`scripts/release/make-appcast.sh` は固定した版の checkout の道具だけを使う。
- 動的フレームワークで、Xcode が自動で `Contents/Frameworks/` に入れて署名し直す(入れ子の XPC サービス・`Autoupdate`・`Updater.app` は
  Sparkle の配布物の ad-hoc 署名のまま。Sparkle の文書どおり `--deep` で署名し直さない)。
- 2.10.0 で最小の macOS が 12.0 になった(このアプリは 15.0 なので影響なし)。
- 2.10.1(2026-11-01 に更新)のリリースノートにセキュリティの修正は無く、2.10.0...2.10.1 の差分でも署名の確かめ方・`LICENSE` は変わっていない。利用者に関わるのは、NFC の文字を含むパスに置いたアプリで終了を待たずに更新が入る不具合の修正(sparkle-project/Sparkle#2943)。**古い版からの更新を実際に通す確認は、この版を載せた最初のリリースで行う**(リリース前は通せない)。
- 2.11.0(2026-12-21 に更新)は**セキュリティの修正を含む**(https://github.com/sparkle-project/Sparkle/discussions/2956)。
  - サンドボックスの外へ出られる穴(GHSA-rw5q-p75w-q253): サンドボックスの中で既にコードを動かされたとき、インストーラに
    自分の用意した鍵のバンドルを入れさせ、隔離属性なしで起動できた。このアプリの形(サンドボックス+インストーラ起動サービス、
    `SUVerifyUpdateBeforeExtraction`・`SURequireSignedFeed`)がそのまま対象。2.11 でサンドボックスのアプリは自分自身しか更新できなくなった(#2966)。
  - 更新の対象を探すのにバンドルのファイル名を使わなくなった(#2953)、リリースノートの HTML からのリンクを開かせない(#2973)。
  - `generate_appcast` が appcast の `<channel>` に `<sparkle:bundleIdentifier>` を書く(#2954。署名したフィードで、同じ鍵で
    署名した別の製品の appcast への差し替えを防ぐ。確かめるのは Info.plist の `SURequireFeedBundleIdentifier` を入れたアプリだけ ――
    このアプリは入れた。利用者の判断 2026-12-21。→ [10](10-sandbox-and-security.md#自動アップデートsparkle2026-10-10))。
    2.11 の道具と使い捨ての鍵で作った appcast を `verify-update-signatures.swift` と `make-appcast.sh` の中身の検査に通し、
    フィード・書庫の署名とも確かめられること、書き換えた appcast を拒むことを確かめた(2026-12-21)。
  - 新しい任意のキー `SUAllowsKeyRotationBeforeExtraction`(#2965)は、このアプリでは意味がない(`SURequireSignedFeed` と
    `SUSignedFeedFailureExpirationInterval = 0` の組では、展開前の鍵の入れ替えはもともと許されない)。`SUAllowsPackageUpdates`(#2975)は既定 YES。
  - `LICENSE` は変わっていない。最小の macOS は 12.0 のまま。
  - Release(`generic/platform=macOS`)で組んだ .app は `check-release-app.sh` を通った(2026-12-21)。更新の対象の探し方が変わった(#2953・#2966)ので、
    **古い版からの更新を実際に通す確認は、この版を載せた最初のリリースで行う**(リリース前は通せない)。
- 2.11.1(2026-12-30 に更新)は、差分更新(delta)の適用と署名の復号のメモリの安全の修正(#2984・#2987、GHSA-gp69-q8j4-86h7)。
  リリースノートによれば、配布元のサーバーと秘密鍵の両方が漏れていなければ普通は悪用できない。このアプリは差分更新を配らない
  (`make-appcast.sh` の `--maximum-deltas 0`)。2.11.0...2.11.1 の差分で、Info.plist のキーと `LICENSE` は変わっていない。
  Release で組んだ .app は `check-release-app.sh` を通った(2026-12-30)。

上げる手順: project.pbxproj の `XCRemoteSwiftPackageReference "Sparkle"` の `version` を書き換え → `xcodebuild -resolvePackageDependencies -packageAuthorizationProvider netrc`
(書庫を github.com から取るときに SwiftPM がキーチェーンの `github.com` を読みに行き、git の資格情報の項目だと許可のダイアログが出る。公開ファイルなので認証は要らない。2026-11-01)
→ `Package.resolved` の revision がそのタグの commit であることを `gh api repos/sparkle-project/Sparkle/commits/<版> --jq .sha` で確かめる
→ `python3 -I scripts/dev/build-credits.py`(ライセンス表記の版。中の部品が増えていないかも `LICENSE` で見る)
→ Release で組んで `scripts/release/check-release-app.sh` → 古い版からの更新を一度実際に通す(署名の確かめ方が変わっていないか)。

## StackNestViewerKit

StackNest の本の参照ファイル(`.stacknestbook`)を読む部品です(`https://github.com/shelfsmith/StackNestViewerKit`。MIT・依存ゼロ・
macOS 標準のフレームワークだけ(0.4.0 から AppKit も使う)・macOS 14 以上)。StackNest の開発者が、外部ビューア向けに公開している Swift パッケージで、フォークではありません。
**正確な版**(`exactVersion` 0.4.0。2026-10-19 に 0.1.0 から 0.2.0、2026-12-21 に 0.3.0、2026-12-30 に 0.4.0 へ上げた)で使います(2026-10-18 のレビューで `upToNextMinorVersion` から変えた。`Package.resolved` が
revision を固定し、`scripts/ci/check-package-pins.sh` が exactVersion と版の一致を確かめる)。作者 1 人の新しいパッケージで、コードは
ファイルの権限を持つアプリ本体の中で動くので、Sparkle と同じく、版を上げるのは新しい版の中身を読んでから手で行います
(手順は Sparkle と同じ: project.pbxproj の版を書き換え → `xcodebuild -resolvePackageDependencies` → revision がそのタグの commit か
確かめる → `build-credits.py` → テスト)。部品の不具合と改善の案は、作者へ PR で送りました(2026-10-18。shelfsmith/StackNestViewerKit
#1〜#10。すべて 0.2.0 に入った。2026-10-19 の任意の拡張 #11〜#13 と修正 #15・#16 は 0.3.0 に入った。本を渡し直す要求の #14 は、作者が形を変えて 0.4.0 の「開き直し」として実装した)。
0.3.0 は足すだけの版(manifest の `bookIdentity`・`pageNames` と `requestsPageNames`、参照ファイルの `handoff`、書き戻しと先読みの修正)で、
2026-12-21 から qooViewer は `bookIdentity`(記録の鍵 `stacknest:<同一性>`)と `pageNames`・`requestsPageNames`(ページの鍵と表示)を使う
(docs/10「StackNest の本と通信」)。`handoff` はまだ使っていない(参照ファイルの比べ方は自前の `StackNestReferenceIdentity` なので、`==` が組を比べるようになった影響は無い)。
0.4.0 も足すだけの版(参照ファイルの `reopenTicket`、StackNest に本を渡し直してもらう `StackNestReopener`)と、差し込んだ設定の
`proxyConfigurations` も外す修正で、2026-12-30 から qooViewer は履歴から開き直すのに使う(docs/10「StackNest の本と通信」)。
0.2.0 で qooViewer の側が変えたこと:
- 終了のときの送り切りを、部品の `StackNestProgressRegistry.flushAllBlocking` に替えた(アプリ側の `StackNestQuitFlush` を消した。→ [10](10-sandbox-and-security.md))。
- 書き戻しの役を作るときに登録簿を渡す(試験の役をプロセスで 1 つの `shared` に載せない)。
- リソースモニタの量を、部品の `cachedPageBytes` と `bufferedResponseBytes` にした(受け取ったページからの見積もりを消した。枚数は出さない)。
- そのまま残したもの: 要求の門(`StackNestRequestGate`。部品も 0.2.0 から同時の要求を 6 本に絞り、表示を先読みより先に出すが、門は
  取り寄せたバイト列がデコードを待つ数も絞り、先読みに合流した表示を前へ出す ―― 部品の列の前で決める)と、本ごとの恒久的な失敗の記録
  (`StackNestSessions.Book.permanentFailure`。部品も 0.2.0 から恒久的な失敗の後は要求を出さないが、同じ本を読む reader が要求を組む前に
  止められる)。参照ファイルの `book` のパスの形の検査(0.2.0 で部品に入った)は、XPC サービスの `StackNestConnectorPolicy` も別に持つ。

使う製品は `StackNestViewerKit`(アプリ。参照ファイルの型・本のセッション・同期の読み出しの橋渡し・読書位置の書き戻し。
`StackNestViewerKitCore` を再輸出する)と `StackNestViewerKitTesting`(試験だけ。`URLProtocol` の見立て)。

- 参照ファイルの形式・API・状態コードの意味・鍵の扱いは部品が持ちます。qooViewer に残るのは、書類の受け付けと開く経路、
  `ArchiveReading` に合わせる薄い reader(`StackNestReferenceReader`)、本ごとのセッションの表(`StackNestSessions`)と要求の門
  (`StackNestRequestGate`)、PageLoader の待ち方、通信を XPC サービスへ回す `StackNestConnectorURLProtocol` と、そのサービス
  (`StackNestConnector/`)です(→ [10](10-sandbox-and-security.md) の「StackNest の本と通信」)。
- 試験のビルドでは、アプリと試験の両方が使う部品のターゲット(`StackNestViewerKit`・`StackNestViewerKitCore`)を、Xcode が
  動的なフレームワークにしてアプリと試験で 1 つを共有します(試験の側に写しが 2 つできない)。そのとき
  「'StackNestViewerKit' is missing a dependency on 'StackNestViewerKitCore'」の警告が 1 つ出ます(Xcode の側の知らせで、
  ビルドと試験には響かない)。Release のアプリには静的に入ります(`Contents/Frameworks` に入るのは Sparkle.framework だけ)。

## ライセンス表記(Credits.rtf、2026-10-10)

配る .app には依存ライブラリが入っている(Sparkle.framework はそのまま、ほかは静的にリンク)ので、各ライセンスが求める表記を
**配布物そのもの**に持たせています。`qooViewer/Resources/Credits.rtf` をアプリのリソースに入れ、macOS の標準の「qooViewer について」に
表示させる(コードは何もしない)。README のリンクだけでは、BSD の「バイナリの配布物に付ける文書へ載せる」を満たすとは言い切れないため。

| 依存 | 載せるもの |
|---|---|
| Sparkle | `LICENSE`(本体の MIT と、中の bsdiff・SUSignatureVerifier(BSD)・sais-lite(MIT)・ed25519(zlib)) |
| ZIPFoundation | `LICENSE`(MIT) |
| SevenZip.swift | `LICENSE.txt`(MIT)+ 7-Zip / LZMA SDK の C のコード(Igor Pavlov、パブリックドメイン)とフォークで足した部分(MIT)の一文 |
| Unrar.swift | `LICENSE.txt`(MIT)+ `Sources/Cunrar/license.txt`(unRAR。改変した unrar を配るときは第 2 段落の全文を文書に載せる条件)+ `acknow.txt`(Intel の CRC32 は BSD)+「RAR 互換の圧縮ソフトの開発に使えない」の一文 + BLAKE2(パブリックドメイン) |
| qooMeta | `LICENSE`(MIT) |
| StackNestViewerKit | `LICENSE`(MIT。依存ゼロで、中に別の作者の部品は無い) |

- **作るのは `scripts/dev/build-credits.py`**(手元。Package.resolved の revision どおりの checkout を DerivedData から探して、ライセンスの
  ファイルを写す)。依存を足した・版を動かしたら作り直す。新しい依存はスクリプトの `PACKAGES` に足し、中に別の作者の部品が無いかを
  ソースで確かめる(上の表は 2026-10-10 にソースのヘッダーとライセンスのファイルを全部見て作った)。
- `scripts/ci/check-credits.sh`(`check-all.sh` の一部)が、Package.resolved のすべての依存が今の版で載っていることを見る
  (`PACKAGES` に無い依存も落とす)。`check-release-app.sh` は配る .app に `Credits.rtf` があることを見る。
- 文面は写すだけで変えないが、80 文字前後の改行は段落ごとにつなぐ(パネルの文字の欄は約 270pt で、等幅のままでは 1 行が途中で折り返して
  読めなかった)。unRAR の飾り文字の見出しだけは等幅・小さい文字のまま。
- RTF にしたのは、HTML から作った文字列は文字色が黒に固定され、ダークモードのパネルで読めなくなるため。色を指定しない RTF は、
  パネルの文字色(明暗に追従)で描かれる(ライト・ダークの両方で撮って確かめた)。

## 見送った依存と最適化(2026-09-10)

- **KaitoKit**(zip / 7z / RAR などを 1 つで読む Swift の部品): 利用実績が無く、3 形式のリスクが 1 点に集まり、エントリ名の解決が変わると
  `PageRef.sortKey` がずれて保存データが迷子になる。見直すなら `ArchiveReading` のもう 1 つの実装として足し、ゴールデンを両方で通してから比べる。
- **LZMA2 の辞書のリセット点からの再開**: 7-Zip は既定の圧縮で 128 MiB ごと、`-mx=9` では 1 つもリセットしないので、効く本がほとんど無い。

## 削除した依存: UniversalCharsetDetection

2026-09-01(コミット `5eaca7f`)まで、zip のファイル名の文字コード判定に uchardet の Swift
ラッパー `UniversalCharsetDetection` を使っていました。本家パッケージが uchardet を
`git://cgit.freedesktop.org/...` のサブモジュールとして参照しており、このプロトコルは配信終了で
誰も解決できないため、URL だけを差し替えたフォークを使っていました。

しかし実測すると、日本語ファイル名 60 件を1件ずつ判定して**正解は5件**、韓国語・中国語は 0 件
(`UHC` のように IANA 名として解決できない名前を返し、その場合は補正自体が行われない)という
成績で、Foundation の `NSString.stringEncoding(for:...)` に**書庫全体を連結して1回**渡す方式なら
日本語(CP932 / EUC-JP)・韓国語(CP949)・中国語(GBK / Big5)とも全件正しく戻せました。
依存ごと削除し、判定結果は「そのエンコーディングで実際に読めるか」を検証してから採用する
形にしてあります(`Services/Archives/EntryNameDecoder.swift`)。

---

## ピンの更新手順

フォークはブランチ名で参照していますが、`Package.resolved` には revision も記録されており、
Xcode はその revision を使います。フォークを更新したら:

1. フォークのリポジトリで変更をコミットし、`origin` の該当ブランチへ push する。
2. `qooViewer.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` の該当
   `revision` を**手で**新しいコミットハッシュに書き換える。
3. `xcodebuild -resolvePackageDependencies -project qooViewer.xcodeproj -scheme qooViewer` を
   実行して DerivedData のチェックアウトを更新する(Xcode の File › Packages › Update to Latest
   Package Versions でもよいが、ZIPFoundation まで上がるので注意)。
4. `python3 -I scripts/dev/build-credits.py` で「qooViewer について」のライセンス表記(`Credits.rtf`)を作り直す
   (版の表記が変わるので、作り直さないと `scripts/ci/check-credits.sh` が落ちる。→ 上の「ライセンス表記」)。
5. ビルドして動かす。

**ローカルのフォークをパスで参照する形にはしていません。** clone した人が同じものをビルド
できるように、必ず GitHub 上の revision を指すようにしてあります。

### upstream への追従

- SevenZip.swift: upstream の更新は主に LZMA SDK の差し替え(`Sources/CsevenZip/` 一式)。
  `7zFolderStream.c` は SDK の公開 API(`SzGetNextFolderItem`、`LzmaDec_*`、`Lzma2Dec_*`、
  `Ppmd7*`、`Bra.h`、`Delta.h`)だけに依存しているので、`git fetch upstream && git merge upstream/main`
  のあと、これらのシグネチャが変わっていないか確認して `swift test` を通す。
- Unrar.swift: unrar の新版を年に数回取り込む。パッチは `[qoo-oji fork]` の印を頼りに当て直し、
  `swift test` を通す。

どちらも、フォーク側のテスト(SevenZip 39 件・Unrar 38 件、2026-11 時点)が通ることを確認してから
上の手順でピンを更新してください。
