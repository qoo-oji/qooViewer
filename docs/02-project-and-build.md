# 02. プロジェクト構成・ビルド・運用の約束

## リポジトリの構成

```
qooViewer/
├── qooViewer.xcodeproj/          Xcode プロジェクト(共有スキーム付き。Package.resolved もここ)
├── qooViewer/
│   ├── App/                      QooViewerApp(全シーン)、MenuBar/(メニューごとの中身)、AppStores
│   ├── Models/                   値型・列挙・SwiftData モデル(約90ファイル)
│   ├── Services/                 読み込み・デコード・書き出し・OS との橋渡し(nonisolated が多い)。共通の窓口はサブフォルダに分けてある:
│   │                             FileSystem/(ファイル I/O)・Identity/(同定)・Persistence/(保存データ)・FileItems/(利用者の項目の操作)・
│   │                             Archives/(書庫)。ほかに AutoRename・FileBrowser・FileBrowserThumbnails・FileOperations・
│   │                             LibraryImportExport・NetworkVolumes・QooMeta・StackNest
│   ├── ViewModels/               ストアと画面ごとの状態(FileCommands/ と DataUndo/ は取り消し・やり直し)
│   ├── Views/                    SwiftUI ビュー(AutoRename・Export・FileBrowser・MetadataEditor・MetadataRules・Settings・Welcome のサブフォルダあり)
│   ├── Resources/Localizable.xcstrings   文字列カタログ(英語ベース+日本語)
│   ├── Resources/Credits.rtf     「qooViewer について」に出す依存ライブラリのライセンス文(scripts/dev/build-credits.py が作る。→ 11)
│   └── Info.plist                書類の型・自動アップデートの設定(下記)
├── StackNestConnector/           StackNest の本の API への要求だけを出す XPC サービス(App Sandbox + 外への接続。→ 10)。
│                                 Wire と Policy の 2 ファイルはアプリにも入る(project.pbxproj のフォルダの例外)
├── NetworkVolumeConnector/       LAN の SMB サーバを探し、そのマウントを NetFS に頼むだけの XPC サービス(App Sandbox + 外への接続。→ 10)。
│                                 Wire のファイルはアプリにも入る
├── qooViewerTests/               単体テスト(Swift Testing、下記)。Fixtures/ に本のフィクスチャと台帳、Support/ にビルダー
├── Configurations/Shared.xcconfig  署名の Team ID を外出しするための設定(下記)。CI 用の警告設定と、配布物の大きさの設定もここ
├── Configurations/qooViewer.entitlements  Release だけが使う entitlement(Sparkle の XPC サービス用。下記)
├── .github/workflows/            CI(build.yml / check.yml、下記)。dependabot.yml も
├── scripts/ci/                   約束事の検査スクリプト(check-all.sh がまとめて走らせる。CI と手元で共用)
├── scripts/fixtures/             テストのフィクスチャを作り直すスクリプト(手元だけ。下記)
├── scripts/test/                 テスト用の使い捨てボリュームの付け外し(スキームの Test の前後と CI から呼ぶ。下記)
├── scripts/release/              配る .app の検品・Sparkle の appcast の作成・公開後の確かめ(手元。下記「リリース」)
├── scripts/dev/                  開発の道具(Debug の制御口・計画の表・ライセンス文・禁止語リスト・git hook の導入など)
├── scripts/ledger/               資源アクセス台帳(手元だけ。→ 16)
├── scripts/git-hooks/            個人情報の流出を止める git hook(下記「個人情報の検査」)
├── docs/                         この仕様書
├── .claude/                      AI アシスタント向け: skills/(作業の手順)・rules/(領域ごとの決まり)・notes/(決まりの理由と実測)・plans/(計画と記録)
├── README.md / MANUAL.md / CHANGELOG.md / LICENSE(MIT) / CLAUDE.md
├── .gitattributes                pbxproj と xcstrings は `-text merge=binary`、MANUAL/CHANGELOG は linguist-documentation
└── .gitignore                    Local.xcconfig、DerivedData など
```

Swift のコードは、アプリ本体が約 15 万行、テストを含めると約 22 万行です(2026-12 時点)。「Standard MVVM」と呼んでいますが、実態は

- **Models** = 永続化する型と、UI と Services の両方が使う語彙(列挙・値型)
- **Services** = メインアクターに縛られない処理(ファイル・書庫・画像・書き出し)
- **ViewModels** = アプリ全体で1つのストアと、画面ごとの状態オブジェクト
- **Views** = 画面。ビューの中に AppKit へ降りる小さな `NSViewRepresentable` が多数ある

という分け方です(→ [03](03-architecture.md))。

## ビルド

GUI アプリなので、確かめ方の中心は Xcode で `Cmd+R` して動かすことです。UI を伴わない経路は `qooViewerTests` の単体テストで確かめます(下記)。

**配布するビルドは Xcode 27(macOS 27 SDK)で作ります**(2026-09-16 に Xcode 26.6 から移行)。
macOS 26 SDK で組んだアプリは macOS 27 で環境設定のポップアップが現在の値を出さなくなるためで、
これはアプリ側ではなく OS の旧 SDK 互換経路の問題です(→ [09](09-ui-and-windows.md#環境設定settingsview))。
Xcode 27 は macOS 26.6 以降・Apple シリコンで動き、最低動作 macOS 15.0 はそのまま使えます。
移行で出た新しい警告は Swift 6.4 の `#ImplicitStrongCapture` だけで、「内側で `weak` に捕まえているのに
外側の閉包が同じものを暗黙に強参照している」形を指します ―― 外側にも捕獲リストを明示して黙らせました
(捕まえ方そのものは変えていない。`HomeMenuCommands` / `WelcomeView`)。

```sh
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug build
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Release build
# テスト。計測の組は分けて、後から 1 本ずつ流す(下の「テストの待ち方」)
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
  -destination 'platform=macOS' $(scripts/test/timing-suites.sh skip) test
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
  -destination 'platform=macOS' -parallel-testing-enabled NO $(scripts/test/timing-suites.sh only) test-without-building
```

依存パッケージは SwiftPM で自動解決されます(→ [11](11-forked-dependencies.md))。

### テストターゲット(qooViewerTests)

Swift Testing の単体テストです(2026-09-05 追加)。アプリを TEST_HOST にした
`com.apple.product-type.bundle.unit-test` で、`@testable import qooViewer` でアプリの型を直接見ます。
ビルド設定はアプリ側と揃えてあります(`SWIFT_VERSION = 5.0`、`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`)。

対象は **UI を伴わない経路**です(2026-09-05 に「純粋ロジックだけ」から広げました)。拡張子の
判定・並び順のような純粋な関数に加えて、書庫の読み取り → `BookLoader` → `PageRef` までの経路、
EPUB / PDF の構造解決、書き出しのラウンドトリップ、そして**メモリ内の SwiftData の上で動かす
保存データの取り込み**(段階 4。ストアはメインアクターの型なので、そこだけ `nonisolated` では
ありません)を、下記のフィクスチャで通します。画面の自動操作(AX 経由)は再現性が低いので
載せません。

suite の数は 270、テストは約 3,000 です(ほかに計測が 17 組・30 件。2026-12-30 時点)。以下は主なものです:

保存データ(ディスク上の使い捨てストア。2026-09-13 追加 → [06](06-persistence.md#古いアプリで新しいストアを開くと列が黙って消える2026-09-11-の事故と対策)):

| suite | 見るもの |
| --- | --- |
| `StoreSchemaGuardTests` | 古いアプリが新しいストアを開くのを止める判定、スキーマの世代の表(モデルを変えたら行を足す)、SwiftData が古いモデルで列を消すという前提 |
| `StorePersistenceTests` | 足した列が「書く → 閉じる → 開き直す」で残ること、1.54 のストアからの移行(`SchemaSnapshot_1_54`) |
| `CollectionCoverSourceStoreTests` | 表紙の元画像の掃除が、消さずに隔離して、参照が戻れば戻すこと・書いたばかりのファイルは隔離しないこと |

メモリ内のストア(`InMemoryLibrary`)は**開き直しも移行も通らない**。永続化する属性を足したら、
`DisposableStore` で開き直しを1本足すこと。

読み込みの経路(段階 1):

| suite | 見るもの |
| --- | --- |
| `PageOrderTests` / `ArchiveClassificationTests` | 正準順・表示順の比較、拡張子の判定 |
| `FixtureBookTests` | コミット済みの本を開いて台帳の `book` と突き合わせる(golden) |
| `GeneratedFixtureTests` | テストの中で作る本(フォルダ・zip・EPUB・PDF)を開く |
| `ArchiveReaderTests` | `ArchiveReading` の適合(zip / 7z / rar × ファイル入力 / メモリ入力) |
| `NestedArchiveResolverTests` | 入れ子の書庫の予算・行き先・一時ファイルの寿命・LRU |
| `NetworkVolumeReadingTests` | ネットワークボリューム上の書庫の読み方 ―― `CentralDirectoryZipReader` が zip 系フィクスチャ全件と境界ケース(ZIP64・コメント・先頭のゴミ・同名・暗号化)で ZIPFoundation と同じ答えを返すこと(意図した違い 2 つを含む)、読み込み層(任意の位置・大きさ、並行、揃ったら元が消えても読める、解放で一時ファイルが消える、止めた後、登録簿の共有と上限、裏の取り寄せの頼みを手放すと止まる、0 バイトのファイルで残らない、手元へ書けないときはネットワークから返す)、zip でないファイルで末尾だけ読む・細工した ZIP64 の値で落ちない、rar の読み取りの失敗が短い一覧ではなくエラーになること、ネットワーク上とみなした書庫の本と PDF がローカルと同じページ一覧・バイト列・描画になること |
| `WindowSheetTests` | シートを出したままウインドウが閉じられたら、`WindowSheet.run` が Cancel で終わること(待っている側が止まったままにならない。2026-09-27。自前のシートのウインドウ ―― 一括リネーム ―― も、2026-10-04 の FBA-2) |
| `ZipEntryNameTests` | UTF-8 フラグ無しの zip のファイル名の補正(`EntryNameDecoder` の黒箱) |
| `BookLoaderBehaviorTests` | 中止・進み具合・メモリ予算・`load(imageFiles:)` |
| `BookInternalBrowsingTests` | 本の中身ブラウザの `matchKey` と並び |
| `EpubStructureTests` / `PDFStructureTests` | spine / Catalog / 書誌メタデータ / 目次 |

純粋ロジック(段階 2、2026-09-06 追加):

| suite | 見るもの |
| --- | --- |
| `EffectivePageOrderTests` | 並べ替え・除外・`.document`・旧版の並び(ブックマークの添字空間) |
| `LayoutAutoCalculatorTests` / `PageLayoutStateTests` | 自動レイアウトのパリティ計算、EPUB の見開き配置との相互変換 |
| `BookOpenRequestTests` | 「開く対象」の分類と正規化(重複除去・自然順・上限) |
| `ComicInfoXMLTests` / `ComicInfoResolverTests` | ComicInfo.xml の生成・解析・往復・XXE の遮断、探し方 |
| `MetadataWorkspaceTests` / `MetadataEditorModelTests` / `MetadataRulesStoreTests` / `MetadataRegistrationTests` / `MetadataDraftStoreTests` | メタデータの編集ウインドウの中身(並べた本の登録・直した欄の書き込み・ロック・再生成・削除・ルールセットの切り替え・取り消し)、画面を持たない登録(本を開いたとき・ファイルの書誌情報の取り込み・規則を変えたときの読み直し)、以前の下書きの引き継ぎ、規則の保存と以前の規則の引き継ぎ・除外フォルダ(qooMeta。2026-09-21、登録の作り直しは 2026-09-22)、段の書き換えの確定先・消したルールセットの扱い・規則の窓へ渡す名前の写し・ホームの検索の値(2026-10-04 の MD-9・MD-13・MD-5・MD-15)、付け替えから組み直すまでの書き込みの行き先と、窓を開いた後の実在の確かめ(付け替えない・閉じたら止まる。同日のレビューの R4-2〜R4-4) |
| `SmartLibraryTests` | スマートライブラリの条件・絞り込み・ブラウザ・並べ替え・束ね方・保存・フォルダの探し方・qooMeta の差分の読み・保存した一覧・ON/OFF(2026-09-21/22)・開く前の確かめの理由 |
| `BookWindowSurfaceTests` / `BookWindowBehaviorTests` | **組み立てた本のウインドウ**(下の「画面を組み立てる試験」)―― 本の種類(フォルダ・書庫・章・StackNest・PDF・EPUB …)ごとに、サイドパネルの下段・ほかのモード・ツールバー・ページ一覧・題。章の追従、本を替える間に下段が消えないこと、パネルの隠し方、開けないファイル、シークレット |
| `HomeSurfaceTests` | 組み立てたホーム ―― 3 つの機能の ON/OFF の 8 通りと途中の OFF、3 つの画面、ツリーのボリューム、インスペクタ、シークレット、小さいウインドウに収まること、本から戻ったときの位置 |
| `ToolSurfaceTests` | 設定の全画面の項目の並び(**設定を足したらここも直す**)・面ごとの画面・選択肢の名前、道具のウインドウ、規則の画面の全項目、シートと吹き出し、1 冊の書き出しを最後まで、色・行き先のシート |
| `TextEditingEndTests` | 焦点が入ったことが SwiftUI に伝わる前に欄を離れても、打った値を失わない。打ちかけのままウインドウを閉じると書き、アプリを終えると元の値が残る |
| `SleepingDisplayWindowAnimationsTests` | ディスプレイが消えている間だけウインドウの動きを止め、点いたら戻す(消灯・点灯の知らせはテストが送る) |
| `ViewerActionSurfaceTests` | 割り当てられる操作(`ViewerAction`)を本物のビューアで 1 つずつ動かした結果(**操作を足すと、結果を書くまでビルドが通らない**)、見開きの 1 ページずらしと右から左の向き |
| `CoverOverrideControllerTests` / `SmallDecisionTableTests` | 表紙の指定・画像の指定・既定へ戻す・切り取るときに残す位置 / 新しいウインドウの種類、自動リネームの規則の並べ替え、規則を JSON で直す |
| `SecretFolderTests` | シークレットフォルダの判定(中とサブフォルダ)・保存と付け替え・取り込みは足すだけ・保存データの JSON の往復・記録の残らない本になること(2026-10-03) |
| `PagePixelCacheTests` | 厳密な LRU、`peek` が昇格しないこと、上限を瞬間的にも超えないこと |
| `BookPageListCacheEntryTests` / `ThumbnailDiskCacheTrimThresholdTests` / `TemporaryFileStoreStaleEntryTests`(`CacheHousekeepingTests.swift`) | 構造キャッシュの JSON(旧版含む)、刈り込みの境目、一時ファイルの残骸の判定 |
| `ImageDecoderTests` / `ContrastCorrectorTests` | 対応形式・EXIF の回転・壊れた入力、カラー判定とオートレベル |
| `DirectoryBrowserListingTests` / `DirectoryBrowserSortTests` / `SiblingFinderTests` / `FileNodeIdentifierTests`(`DirectoryBrowserTests.swift`) | 一覧と並べ替え(全順序)、`SiblingFinder`、`FileNodeIdentifier`(**ボリューム UUID が主・デバイス番号が控え**、補完の対象) |
| `BookLocationTests` | 本が「いまどうなっているか」の判定 ―― 実体がある / **ボリュームは健在で消えている**(掃除の対象) / **ボリュームが未接続**(対象外) / ブックマークが使えず記録したパスにも無い(対象外。パスに在れば「ある」)、UUID を持たない古い行の見当のつけ方、候補のブックマークを順に試すこと |
| `LibraryJSONSchemaTests` | 保存データの書き出し / 読み込みの往復と、版 2 のファイル |
| `RemappableKeyTests` / `MouseTriggerTests`(`InputMappingTests.swift`) | `RemappableKey` / `MouseTrigger` の安定した識別子と判定 |
| `AppLanguageTests` | `Locale.text(_:)` が**翻訳の選択まで**切り替えること |

書き出しのラウンドトリップ(段階 3、2026-09-06 追加):

| suite | 見るもの |
| --- | --- |
| `CbzExportTests` | 連番リネームが並べ替え・除外を焼き付けること、ComicInfo.xml(書誌・`Page@Image` が名前順であること・カバー・DoublePage・しおり)、元ファイルの ComicInfo の引き継ぎ、NFC 正規化 |
| `EpubExportTests` | spine が並べ替えを運ぶこと、mimetype が先頭・無圧縮であること、読み方向 / 見開き(本全体・ページごと)、目次、書誌、素通ししない形式の PNG 変換、形式だけ違う同名のページ・`cover` という名前のページと専用のカバーが別々のファイルになること |
| `PDFExportTests` | ページの並び、Catalog へ増分更新で書いた読み方向 / 見開き、Calibre 互換の XMP、アウトライン、**追記済みの PDF への 2 回目の追記を断ること**(ファイルに手を付けない) |

いずれも「書き出す → 読み込み側(`FixtureBook.load` / `EpubStructureResolver` / `CGPDFDocument`)で
開き直す」の往復で、**どのページがどこへ行ったかはファイル名ではなく中身の番号で追います**
(ページ画像の R = ページ番号。`PageColorReader`)。素材は `qooViewerTests/Support/ExportHarness.swift`
(`ExportSource` / `ExportInputs`)。

書式そのものが仕様に合っているかは、外の実装に任せます ―― テストは書き出した EPUB と
ComicInfo.xml を**添付ファイル**として結果バンドルに残し、CI が取り出して EPUBCheck と
ComicInfo v2.0 の XSD にかけます(下の「CI」)。**添付にしているのは、サンドボックスの中でも確実に
残せる唯一の手立てだから**です(2026-09-06 の実測: スキームの環境変数の値に `$(…)` と書いても
ビルド設定へは展開されず、xcodebuild を起動したシェルの環境変数もテストホストへは引き継がれず、
手元の TEST_HOST は署名済み = サンドボックスの中なのでコンテナの外へは書けない)。

保存データ(段階 4、2026-09-06 追加):

| suite | 見るもの |
| --- | --- |
| `LibraryImportTests` | JSON を実際のライブラリへ流し込んだ結果 ―― 方針(overwrite / merge / ignore)ごとの増減、ブックマークの鍵 → 番号の変換、**レイアウトをブックマークより先に取り込むこと**(利用者報告の回帰)、フォーマット定義の差し替え、別のライブラリへ移す往復、**フォルダとの同期の印は新しく作ったコレクションにだけ入り、既にあるコレクションへ混ぜるときは足すだけのまま**(2026-12-05) |
| `SourceLayoutImportTests` | EPUB / PDF が自分で持つレイアウトを DB へ**一度だけ**取り込むこと(`LayoutStore.importSourceLayoutIfNeeded`)。2 回目は何もしない・先にあった設定を上書きしない・取り込むものが無ければ行を作らない |

**`InMemoryLibrary` は使い終わったら `close()` すること**(`defer { library.close() }`)。ストアが
張っている通知の購読を、コンテナが解放されるより前に外すためのものです ―― 外さないと、
捨てられている最中のストアが**他のテスト**の投げた通知で目を覚まし、
解放されかけた保存先へフェッチしに行って**テストホストごと落ちます**(2026-09-06 に実測)。
deinit に任せられないのは、解放がメインスレッド以外で始まると通知の処理と重なるためです。

ライブラリは `qooViewerTests/Support/InMemoryLibrary.swift` ―― `isStoredInMemoryOnly` の
`ModelContainer` を**テストが自前で作り**、その容れ物の行の窓口(`Records`)の上にアプリと同じ 4 つのストアを
載せたものです(アプリの `QooViewerApp.modelContainer` には触れません)。スキーマは
アプリの `QooViewerApp.modelSchema` をそのまま使います(モデル型の一覧を書き写すと、アプリに
モデルを足したときテストだけ古いスキーマで走り続けるため)。

環境設定(段階 5、2026-09-06 追加):

| suite | 見るもの |
| --- | --- |
| `SpreadPairingTests` | 見開きの組の作り方(`SpreadPairing`)―― 明示指定だけで決まる 16 通り、横長ヒューリスティックとの優先順位、直前に表示したページを相方に再利用しないこと、ページ送りの歩幅、着地先の補正(2 条件)、消えたページの代わり(`PageLanding`) |
| `ViewerViewModelTests` | 本を開いてから閉じるまで ―― 開始ページの決定(`reopenBehavior` 4 通り × 前回位置 ―― 「読み終えた本のみ最初から」は見開きの最後の画面でも、開くページの指定、端の指定)、中身の差し替えで古い行を捨てること、番号しか持たない古いブックマークへの鍵の補完、ページ送りの歩幅と両端、スライドショーが最後のページに達したときの「最後のページで」の 8 通り(手で送ったときは引き継がない)、ブックマークの重複除去、表示モードの書き戻し先、記録を残さない本でメモリの上だけ切り替えた表示の設定がレイアウトの知らせで戻らないこと(2026-10-04 の V-14)、シークレットウインドウの契約 |
| `ReadingStateReplacementTests` | 読み方向・読書位置・ブックマークが消えない・戻されないこと ―― 途中でページを除外した後、フォルダに `.DS_Store` ができた後、1.71 までの記録(除外後の枚数)からの移行、本当にページが増減したとき(読み方向とブックマークは残り、位置だけ先頭へ。消えたページのブックマークだけ消える)、ComicInfo.xml の取り込み前の切り替え、同じ本を開いた 2 つのビューア、差し替えを確かめている間は DB のレイアウトを画面に当てないこと(2026-10-04 の V-13) |
| `FeatureTogglePersistenceTests` | ファイルブラウザ・コレクション(コードではライブラリ)・スマートライブラリの ON/OFF 8 通り × フォルダ・書庫・ネットワーク上とみなした書庫で、`BookOpening.open` から開いた本の読み方向・読書位置・ブックマークが開き直しても残ること |
| `DiskCacheTests` | 2つのディスクキャッシュ ―― サムネイルの往復、設定OFFのあいだは書きも読みもしないこと、キーが指紋/補正/寸法を含むこと、古い設定を無視すること、刈り込み(古い順に上限の8割まで)、ページ一覧の往復とページ寸法の指紋照合(引き継ぎを含む) |
| `StoreRecoveryTests` | ストアの復旧と「すべてのデータを削除」―― 本体が無いときだけ `-wal`/`-shm` を消すこと、予約が無ければ何もしないこと、ストアだけの削除が環境設定に触れないこと、全削除でフォルダのアクセス権だけが残ること(ファイルブラウザの「置き換える」の退避の記録も消えること) |
| `BulkBookmarkRenamingTests` | ブックマークの一括リネームの命名規則(`BulkBookmarkRenaming`)―― 「表紙 → 最後の固定名 → 連番」の順序、開始番号と前後の文字列、表紙が最後でもあるとき、戻り値が必ずページ順であること |
| `FilmstripLayoutTests` | プログレスバーの当たり判定とフィルムストリップの表示範囲(`FilmstripLayout`)―― 読み方向による左右の反転が効く場所と効かない場所、端での丸め、表示範囲の寄せ |
| `PageAreaLayoutTests` | ページ表示領域の幾何(`PageAreaLayout`)―― 空白スロットの挿入条件、基準の高さと縦横比を保った幅、4つの表示モードの倍率(`fitWidthSplit` の分割判定・最大拡大率)、スクロールできる中身の大きさ |
| `RecentFilesAndAccessTests` | 履歴(新しい順・重複除去・保持件数・新旧2形式への書き込み・一覧が空でも保存済みを消すこと・開けないときの理由と知らせ)と、フォルダのアクセス権(永続化・祖先/子孫の整理・区切り単位での配下判定・解決できない許可も一覧に出て取り消せること) |
| `AppStateOpenTests` | 本を開く要求の受け口 ―― 表示と履歴、履歴に残さない要求、シークレットウインドウが履歴にも既存の行にも書かないこと、移動・リネームの追従、失敗時、画像の枚数の上限、スライドショーを次の本へ引き継ぐ指定(開いた本にだけ積まれ、受け取れば・指定の無い開き方で消える)、下調べ・兄弟探しを待つ間に開いた本を後から置き換えないこと(2026-10-04 の O-7) |
| `BookOpeningCheckTests` | 本を開く前の確かめ(材料・1 冊ごとの答え・応答しない場所)、開けない理由の写し先と文、待つ間の札・中止・機能の OFF、新しいタブへの頼みが続けて 2 つとも残り頼んだ窓が閉じても残ること |
| `BookLocatingTests`(2026-12-27) | 本を探して渡す(`BookOpening.locate`・`resolveForOpening`)―― Finder で動かした本をどの画面も動いた先で見つけること、確かめている間に動いた本の解き直し、見つからない本が混ざったときの理由の知らせ、履歴の行を消してよいとき(場所を読めない本・作業中・付け替え中は残す)、インスペクタの「見つかりません」の出し分け、ページの鍵で開く位置が決まること、起動直後はフォルダの許可を待つこと、場所を読めない本を示すとき、名前を変えたボリュームの本を追うこと、1 万冊の時間の記録 |
| `PendingBookOpensTests` | ブックマーク・レイアウトの編集ウインドウの「開く」が待つ仕事 ―― 置き換える「開く」同士は後が勝ち、新しいタブ・ウインドウへの「開く」は続けて頼んでも両方開き、ウインドウを閉じたらどれも開かない(2026-10-04 のレビューの RC-3) |
| `MenuBarStateTests` | メニューバーへ出す値の写し(2026-10-04、監査の段 5)―― 編集メニューの文言は見開きの相方のブックマークも数え、サイドパネルの「+」の判定は起点のページだけ、ブックマーク一覧の作り直しの印が更新のたびに進むこと、本についての値はビューアに出ている本から作ること、削除の取り消しがファイルブラウザの画面で積んだかを覚えること |
| `BookExportViewModelTests` | 書き出しの**前後** ―― 読み方向と見開き強制の優先順位(DB > 開いている本 > 既定)、鍵を持つ / 持たないブックマークの解決、出力先が元ファイルと同じでも書いている間ずっと元が生きていること、失敗とスキップで出力先に手を付けないこと、「キャンセル」がいま書いている本にも届き何も置かないこと(2026-10-04 の TW-4)、書き出しの最中に 2 本目を始めないこと(2026-10-05 の A5-1)、ページ一覧キャッシュを使わない指定(シークレットウインドウ)がカバー欄にも届くこと |
| `LibraryCleanupTests` | 「本ごとの保存データを削除」―― 6 つの保存先すべてから本を集めること、削除が 6 つすべてから消すこと(他の本を巻き込まないこと)、絞り込みをまたいで選択が残ること |
| `BookLayoutEditorTests` | 「ブックマーク・レイアウトの編集」の右ペイン ―― 行の組み立てと読書順の番号、並べ替えで除外ページが直前の読めるページに付いて動くこと、隣が変わった見開き左右だけ解除されること、ブックマークがファイルに追従すること、伝播範囲(「このページだけ」が相方に触れないこと)、除外解除でファイル名順の位置へ戻ること |
| `KeyBindingStoreTests` | 割り当ての保存と読み直し、既定値の補完の 2 条件(表示モード別には適用しないこと)、旧 4 択のマウストリガーの読み替え、解決の優先順位(位置 > 全体、モード別 > 基本)、モードごとの初期化、隠した機能の割り当てを重複に数えないこと(2026-10-04 の BE-14)、スクロール量を読むときに収めること |
| `AppPreferencesTests` | 出荷時の既定値、保存する UserDefaults のキー、旧 `loopBehavior` の読み替え(4 分岐・旧キーをその場で消すこと・新しい値を上書きしないこと)、初回起動の読み方向を一度だけ決めて保存すること、**面ごとの「初期設定に戻す」の網羅**、すべての設定が保存されて開き直せること、保管件数とスライダーの範囲・正方形の表紙の合わせ方・プレビューの先読みの淡色(2026-10-04 の ST-13・ST-14・ST-9) |
| `AppearanceSettingsTests` | 外観タブの設定一式(2026-09-22)―― ノーマル/シークレットの 2 揃いとも全設定が保存・開き直し・「初期設定に戻す」できること(総なめ)、揃いごとのキー(ノーマルは従来のキー)、片方を動かしても戻してももう片方が動かないこと、「シークレットウインドウに固有の外観を適用」の初回だけノーマルから写すこと。同じファイルの `PrivateWindowTitlePrefixTests` は、シークレットウインドウの目印(未指定 = 表示言語の既定、空・空白だけなら付けない、絵文字の保存) |

段階 6(2026-09-06 追加、docs/13 の「変更しなくても書けるテスト」を消化したもの):

| suite | 見るもの |
| --- | --- |
| `PageLoaderTests` | ページ画像の読み出し役 ―― 番号どおりの画像・範囲外・メモリキャッシュの出入りと重複排除・同時要求のまとめ・上限を下げたときの即時追い出し・3 つのキャッシュの解放・サムネイル(寸法ごとの鍵)・ヘッダーだけで分かるページ寸法・書き出し用の生データ・先読みの範囲と後始末・ページ一覧の差し替え |
| `ResourceAnomalyDetectorTests` / `ResourceMonitorSnapshotTests` / `ResourceHistoryTests` | リソースモニタ ―― 誤報を出さないための持続回数(3 回・走査 2 回、持ち主ごと・種類ごと)とその数え直し、ディスクキャッシュの境目(上限 + 刈り込みの余裕、間欠的に刈り込むものは 2 倍)、孤児の一時ファイル(入れ子の書庫・ネットワークボリュームの写し)、帯と「既読」の数え方、グラフの 2 段の履歴(容量・平均の取り方・巻き戻りの丸め) |
| `MemoryUsageRegistryTests` | リソースモニタのメモリの内訳 ―― 届け出の順・項目を足すだけの届け出の合流・外れ方、機能ごとのまとまりと合計(見積もりは足さない)、「内訳の無いメモリ」、フットプリントから外れているページ画像の見分け(共有・解放済み・読み直し) |
| `BookmarkKeyResolutionTests` | ブックマークが指すページの決め方 ―― `resolveKeys`(鍵の無い古い行は**従来順**から埋める・今の並びへの振り直し・消えたページ・記録しない本)、並べ替えへの追従(ページの鍵から番号を引き直す)、一括改名(`renameBookmarks`) |
| `LayoutStoreTests` | ページ順の焼き付け、差し替え検知(指紋の比較と `pageCountMatches`、「そのまま適用する」で基準を更新すること)、1 冊ぶんの削除(消すものが無ければ通知も出さないこと)、カバーにできないファイルを選んだときの失敗 |
| `LibraryDataPrunerTests` | 読書履歴の刈り込み ―― 古い順に消すこと、開いている本を飛ばすこと、**ブックマーク・レイアウト・メタデータを道連れにしないこと** |
| `LaunchCoordinatorTests` | 開いているウインドウの登録簿 ―― 同じ本を開いているウインドウを**性質(通常 / シークレット)の一致**で探すこと、複数枚の画像をまとめた本を対象外にすること、編集ウインドウへ渡す「今読んでいる本」からシークレットウインドウと記録を残さない本を除くこと |
| `StorageUsageScannerTests` | コンテナの容量の内訳 ―― 機能ごとのフォルダへの振り分け、「無い」と「空」の区別、シンボリックリンクを数えないこと、他セッションの残骸の判定、入れ子の書庫とネットワークボリュームの写しの区別、スパースファイルは確保された量で数えること、DB(本体 + WAL/SHM)、その他の算出 |
| `ImageExporterTests` | 画像の書き出し ―― 既定のファイル名と形式(元の拡張子・PDF は jpg・NFC 正規化)、見開きの結合(低い方の高さに合わせて縮小、歪めない)、**ImageIO が書けない形式(webp)を PNG へ倒すこと**(名前・保存パネルの形式・中身が揃うこと。ページとして開ける 10 形式すべてで結合できること) |
| `PagePixelBufferTests` | ページ画像の入れ物 ―― カラー 4 バイト / 白黒 1 バイトと 16 バイト境界の行、画素の往復、`CGImage` を何枚作ってもバイト列は 1 つ、縮小(切り捨て・最低 1 画素・白黒のまま)、画面の色空間への変換(合わせる・合わせない場合、CoreGraphics が描いた画素との一致) |
| `ScreenImageTests` | 画面に出す絵と保存する絵の作り分け(表紙は元の色のまま)、拡大用・原寸大が復号の枠を待たないこと、表紙を持つ手順(`HeldCover`)、QuickLook の頼みの取り消し |
| `ContentFingerprintTests` | 中身の差し替え検知の指紋 ―― 3 点のいずれかが違えば疑う、記録が無い / 古いときは疑わない、フォルダの本にはファイルサイズが無く更新日時も比べないこと |
| `RGBColorValueTests` / `BookExportRowFilterTests` / `LayoutPropagationScopeTests` | 色の保存形式(`#RRGGBB` の往復・壊れた値・HSB・明るさ判定)、書き出し一覧の絞り込み(保存データは AND、形式は単一選択)、伝播範囲の選択肢(先頭 / 末尾で前後を出さない)。`WelcomeQuickOpenWidthTests`(旧ウェルカム画面の列幅)は、画面を本棚(当時の名前でライブラリ / コレクション)へ作り直した 2026-09-09 に対象ごと消えた |

コレクション(2026-09-09 追加。コレクショングループ(2026-12-05 までの UI 名はライブラリ)/ コレクション / 自動登録フォルダと同期 / カバーの抽出。監査で
直した箇所には回帰テストを付けてある):

| suite | 見るもの |
| --- | --- |
| `CollectionStoreTests` | コレクショングループ(`BookLibrary`)は必ず 1 つ以上、既定のグループの表示名(「コレクショングループ」/「Collection Group」)と全言語の既定名を塞ぐこと、名前の一意性の範囲、同じ本の二重登録の禁止(パス / i ノード)、削除でカバー画像まで消えること、移動(まとめて動かすときは 1 つでも衝突したら動かさない)、自動登録フォルダの設定、**全件を pending へ戻すのは save 1 回**、**起動時の掃除が行のあるカバーを消さないこと**、リネームへの追従(表示名も付け直す・デバイス番号がズレても UUID で追える)、**見つからない本の掃除**(対象は実体が消えた本だけ・空になったコレクションごと消える・未接続のボリュームの本は入らない・実行までに消えていた本は飛ばす) |
| `CollectionCoverStoreTests` / `CoverImageResolverTests` | カバーの保管庫の往復と孤児の掃除、「どのページがカバーか」(上書き > 実効 1 ページ目)、枠へ収める切り方(左右 / 上下、残す位置) |
| `CollectionTileImageStoreTests` | 焼いた札の絵 ―― セルの矩形が隙間も重なりも無く 1 枚を覆うこと、指紋が「絵が変わるものすべて」に追随すること、合成の往復(注文どおりの並びで入る・カバーが 1 枚でも欠けたら焼かない)、1 コレクションにつき新しい 2 枚だけ残す刈り込み、`invalidate` / 孤児の掃除、切って捨てるぶんを見込んだ復号サイズ |
| `CollectionCoverExtractorTests` | 抽出の司会役 ―― 開ける本は ready、**実体が見つからない本は failed にせず pending のまま**、開けない本だけ failed、**存在確認で「無い」本は積まない / 結果が変わったら組み直す**(`settleExistenceRefresh` で待つ)、**ページの指定で作り直し、切り出し位置では作り直さない**、保存の世代の移行は一度だけ・save 1 回 |
| `CollectionAutoFolderScanTests` | 自動登録フォルダ ―― 拾う範囲がドロップと一致すること(直下だけ)、書き込みが止まったかの判定の境界、**走査役を端から端まで**(書き終わった本から順に入る・二重に入らない・権限の無いフォルダは見送る。`settle()` で待つ)。**同期**(2026-12-05。走査 → 実体の確認 → 確認の一覧 `CollectionStore.syncReviewSweep`): フォルダから無くなった本は確認の一覧で選んだものだけが外れ、空になってもコレクションは残る / 中身を読めなくなっただけ・名前を変えただけの本は外さない / 既定の足すだけでは何も外れない / フォルダがそのパスに無い間は外さない / 同期しているコレクションへは手で足せない |
| `WatchTests`(以前の `FolderChangeWatcherTests`) | FSEvents の包み ―― 見張っているフォルダに本を置くと知らせが届くこと(知らせそのもので待つ)、見張るフォルダを入れ替えても履歴と番兵が届かないこと |
| `CollectionDropClassifierTests` / `WelcomeDropHandlingTests` | ドロップの振り分け(本 / 棚 / 対象外)と、コレクションの画面の左ペインでの扱い(2026-12-05。それまでは「編集モードの外では引き受けない」) ―― シークレットウインドウ・コレクションの機能が OFF の間は引き受けない、ばらの本は 1 つの作成待ちに、棚はフォルダ名で、自動登録フォルダの初期値は「全部が同じフォルダ」のときだけ、コレクションの行へは本を足す、待つ間に機能が OFF になった・ホームから離れたら作成を積まない、落とした先のコレクションが消えていたら作らずに知らせる(`onFinished` で待つ) |
| `WelcomeLibraryStateTests` / `LazyCellImageBudgetTests` | 選択を画面をまたいで残さないこと(グループを移る・コレクションへ出入りすると捨て、本を開いたときの後始末 `endEditing` では残す。2026-12-05 までは編集モードの出入りも見ていた)、Lazy コンテナの帳簿の下限セル数(**画面内ぶんだけでは作り直さない** ―― 定数だった頃の回帰)と、焼いた札 1 枚を中身のカバーぶんのセル数として数えること |

段階 7(2026-09-06 追加、計画に載っていなかった未カバーを洗い出したもの):

| suite | 見るもの |
| --- | --- |
| `FolderMemoryTests` | 場所をブックマークで覚える 2 つ(`LastUsedFolderMemory` / `LastActiveBookStore`)―― 保存されるのがパスの文字列ではなくブックマークであること(置き場所は項目の記録 `ItemRecords`、2026-12-13)、パネルの位置だけの記憶はブックマークを作らないこと、以前の形からの移行、移動に付いていくこと、表示用のパスを別のキーへ控えること、フォルダを選ぶパネルが前回閉じた場所から始まること(選んだフォルダの中からは始めない)、忘れるとキーが全部消えること、出荷時のキー、「固定の保存先」がパネルの記憶と別のキーであること、記録した本が消えていたら復元しないこと |
| `SidePanelBrowserStateTests` | フォルダブラウザの閲覧状態 ―― 履歴スタック(戻る / 進む / 分岐で進む先を捨てる / 行き止まり)、上へ移動と元いた場所の指し示し、本を開いたときの再アンカー(画像を直接開いた本だけもう 1 階層上)、パネル内クリックの見送り、一覧・「直下に画像があるか」・アクセス権が要るかの区別、ディスクを読み直さない並べ替え |

段階 8(2026-09-06 追加、段階 7 で先送りにした 2 つ):

| suite | 見るもの |
| --- | --- |
| `AccessTests`(以前の `SecurityScopedHandoffTests`) | 別のウインドウ / タブへ渡すあいだだけ開けておくスコープの**収支** ―― 開けた URL だけを 1 本の Task がまとめて閉じること(URL の数だけ Task を作らないこと)、開けなかった URL には手を出さないこと、渡す URL が無ければ Task を作らないこと、猶予がウインドウの出現待ちよりずっと長いこと |
| `ExportFormatViewModelTests` | 3 つの書き出し ViewModel の**形式ごとの差分** ―― どの Exporter が呼ばれるか(拡張子とその形式として開き直せること)、オプションが出力まで届くこと(除外ページ・CBZ の Volume・言語)、巻数の書き方の違い(CBZ は生のまま / EPUB・PDF は数値のときだけ)、カバーの上書きが PDF には渡らないこと、開いた直後のオプションが環境設定の既定から始まること |

ファイル操作(改善要望7 段階 2、2026-09-13 追加。2026-12-18 からはファイルシステムの窓口 `Services/FileSystem/`・利用者の項目の操作 `Services/FileItems/`・書庫 `Services/Archives/` と `ViewModels/FileCommands/`):

| suite | 見るもの |
| --- | --- |
| `FileSystemRunTests` | ブロッキング I/O の窓口 ―― **協調スレッドプールをコア数ぶん塞いでも走り出すこと**(測定はプールの外で)、期限で待つのをやめること(本体は止めない)、タスクの取り消しと中止ボタンの旗が借りたスレッドの上で見えること |
| `StalledReadsTests`(2026-12-27) | 応答しないかもしれない読み取りの部品(`StalledReads.swift`)―― 止まった共有があってもほかの場所は答えること、この Mac では止まった 1 件だけが nil になること、裏の頼みは止まっている場所を読み直さないこと、遅くても進んでいる間は切らないこと、同じ鍵の読み取りを重ねないこと |
| `IncompleteBookTests`(2026-12-29) | 中の書庫・PDF・EPUB・子フォルダを読めなかった本: 欠けたと分かること、一覧を控えない・書き出さない・ブックマークと読書位置を消さないこと |
| `StalledPlacesTests`(2026-12-27) | 応答しない場所が混ざっているときの各機能(履歴・コレクション・自動登録・自動リネーム・スマートライブラリ・掃除・付け替え・表紙・本の書き出し・保存データの書き出しと読み込み・メタデータの生成など)―― ほかの場所は進み、応答しない本の記録は消えないこと。戻らない場合と失敗が返る場合の両方を通すものがある |
| `StalledReadTimingTests`(2026-12-27) | 1 万件の確かめを、まとめて 1 回と `FileSystem.each` とで測る(記録を残すだけで、時間では落とさない) |
| `HomeGridTimingTests` / `PagesPerBookTimingTests`(2026-12-28) | 表紙 1 万件のグリッドのスクロールと選択 / 1 冊 500 ページと 1 万ページの取り込み・付け替え・鍵の直し・中身の一覧(記録を残すだけで、時間では落とさない) |
| `SettingsAndBadgeWidthTests`(2026-12-28) | 設定の「ウインドウを開くボタン」の幅が揃うこと、形式の印の幅がどの形式の文字も覆うこと |
| `ReadSideTests` / `WriteSideTests` / `ItemChangesTests` / `WatchTests` / `WorkFolderTests`(2026-12-17〜18) | 窓口の口そのもの ―― 読む側(リンク・エイリアス・拡張属性・空き容量・失敗の意味)、書く側(書く・作る・移す・写す・消す・コンテナの一時ファイル)、利用者の項目と書庫の部品が使う口(置き換え方・消す範囲・ロック・写す間の変化・書き上げの確かめ)、見張り(FSEvents・1 項目の書き込み)、作業フォルダ(外へ出る名前を断る・空のときだけ外す) |
| `FileItemsFailurePathTests` / `FileOperationErrorTextTests` / `ZipWriterTests`(2026-12-18) | 失敗と巻き戻しの道筋(展開・圧縮・エイリアスの名前の取り直し・バイト数)、失敗の文がすべて対象を名指すこと、zip の書き手(順・圧縮・現地時刻・格納のバイト列が既定の大きさと同じこと) |
| `DisposableVolumeTrashTests` / `VolumeUnmountTests`(2026-12-18) | 使い捨てボリュームの中だけで、本物のゴミ箱へ送って戻す・「置き換える」の元をゴミ箱へ・ゴミ箱が別のボリュームのときの戻し方、アンマウント専用のボリュームを窓口から外す(使用中なら断る) |
| `LaunchAndTerminationFileWorkTests` | 起動の読み込み(規則・下書き・corpus.json)はメインで読まず読み終えてから揃うこと、終了の片付けはメインの外で上限まで待つこと |
| `VolumeTests`(以前の `MountTableTests`) | マウント表の最長一致(まだ無いパスも `/` へ後退しない)、外れたボリュームの判定、接頭辞が同じだけの隣を配下とみなさないこと |
| `FileNameValidationTests` | 断る名前(`/`・`.`・`..`・NUL・NFD 後 255 単位)と断らない名前、Finder と同じ `name 2.ext`(既存の数字を解釈しない・大小文字と正規化を畳む)、新規フォルダの名前が表示言語に従うこと |
| `FileOperationServiceTests` / `MoveVerificationTests` | 起動ボリュームの上で ―― 同一ボリュームの移動が i ノードを変えない、クローン、EXCL と縮退経路が上書きしない、自分の中へ運ばない、パス長、衝突 4 方針と「以降すべてに適用」、部分失敗の受領書、実コピーの進捗、**置き換えの最中に中止しても元が残る**、ゴミ箱と戻す(擬似ゴミ箱)、完全削除、元が運ぶ間に変わったかの規則 |
| `PlacingTests`(2026-12-26) | 利用者の場所に項目を置く唯一の手順 ―― 隠しの名前・仮の名前を使わない、自分の作ったものだけを片付ける、書きかけの印、番号の取り直し、置き換えの順と戻し方、事前の検査と断る判定がどの操作でも同じこと、移動は待ってから元を消すこと(詳しくは [15](15-file-browser.md)) |
| `FileOperationVolumeTests` | 使い捨てボリュームの上で ―― 別ボリュームへの移動(ファイル・フォルダ)、**exFAT の `RENAME_EXCL` が ENOTSUP を返すこと**と縮退経路、クローンできない形式のコピー、FAT32 の 4GB 上限、空き容量の事前検査、作ったばかりのボリュームにもゴミ箱があること |
| `FileCommandStackTests` / `FileCommandsTests` | 取り消し・やり直しの積み方(深さ 50、部分的な取り消しは redo へ積まない、投げた・何も起きなかった・取り消せない操作は積まない、まとめた操作は中止のときだけ巻き戻す)と、各コマンドの取り消し(元の場所が塞がっていたら `name 2` で戻して「部分的」、置き換えた元も戻す、中身のある新規フォルダは戻さない) |

ファイルブラウザ(改善要望7 段階 3、2026-09-13 追加。`Services/FileBrowser/` と `ViewModels/FileBrowserState.swift`):

| suite | 見るもの |
| --- | --- |
| `FileBrowserListingTests` | 一覧の読み取り ―― 全ファイルを出し隠しファイルを出さない(「隠しファイルを表示」では出して印を付け、`.DS_Store` は出さない)、パッケージは 1 項目でファイルの側に並ぶ、無いフォルダ(`notFound`)と読めないフォルダ(`needsAccess`)の分類、コンピュータに出すボリュームの選び方、絞り込みの規則、消えたフォルダの退避先 |
| `FileBrowserStateTests` | 閲覧状態 ―― 並べ替えが読み直さない、表示の設定の保存、絞り込みと選択、上へ・戻る・進む、速く移動したときの世代番号、消えたフォルダの祖先への退避、reveal、読み直しで選択が残る、クリックと矢印キーの選択、起動時のフォルダ、シークレットウインドウで最後のフォルダを書かない、環境設定がつながる前に画面に出たら待ってから始める、読み取り専用を ON にした瞬間に名前の編集の取りやめを頼む、「隠しファイルを表示」の切り替えで読み直して保存する |
| `FileBrowserModelTests` | 矢印キーの移動先(`GridKeyboardNavigation`)、`WindowContentRequest` の往復と「同じフォルダでも毎回別の値」、`FavoriteLocationStore`、ホームのモードの保存 |

段階 4 以降に足したファイルブラウザの suite(書く操作・ドロップ・一括リネーム・圧縮展開・置き換えの記録・サムネイル・既存機能との接続・
読み取り専用モードなど)と、上の suite のその後の追加分は [15「テスト」](15-file-browser.md#テスト) の表にまとめてあります。

**使い捨てボリュームはテストの外で付けます。** テストホストはサンドボックスの中で、そこから起動した
`hdiutil` は止められます(2026-09-13 実測: `hdiutil create` が「装置が構成されていません」、カーネルの
ログに `deny(1) mach-lookup com.apple.system.hdiejectd.xpc`)。一方、外で付けたボリュームへはテストから
読み書きできます。そこで**スキーム qooViewer の Test の Pre-action / Post-action** が
`scripts/test/test-volumes.sh attach` / `detach` を呼び、`/Volumes/qooViewerTest-{apfs,exfat,fat32,tiny,unmount}` を
`-nobrowse` で付け外しします(イメージは `$TMPDIR/qooViewerTestVolumes/`。前の実行が落ちて残ったものは
attach の最初に外します)。テストは `qooViewerTests/Support/DisposableVolume.swift` でその上に UUID 付きの
作業フォルダを作り、**ボリュームが無ければ失敗します**(黙って飛ばさない)。スキームを通さずに
テストを走らせたときは、先に `scripts/test/test-volumes.sh attach` を手で呼んでください。CI の Debug ジョブは
`test-without-building` の前後でも同じスクリプトを呼びます。ゴミ箱は本物に触れず、
`FileOperationEnvironment.pseudoTrash(at:)` で一時フォルダを代わりにします。例外は使い捨てボリュームの中だけで、
`DisposableVolumeTrashTests` がそのボリュームの `.Trashes` へ本物の口で送ります(2026-12-18、利用者の判断)。
`qooViewerTest-unmount` はアンマウント専用で、`VolumeUnmountTests` だけが窓口から外します(ほかのテストは使わない。外れた後も
付いたままのディスクイメージは detach がイメージの場所で探して外す。2026-12-18、利用者の判断)。

ビューアは `qooViewerTests/Support/ViewerHarness.swift` から開きます ―― 作業フォルダ・
`InMemoryLibrary`・その場限りの環境設定を束ね、`ViewerViewModel(usesDiskCaches: false)` で
**実物のアプリと共有するディスクキャッシュ**(サムネイルとページ寸法)を塞ぎ、`close()` で
静的な登録簿(`ViewerViewModel.openBookIDs`)から外します。起動時に投げられる Task の
待ち合わせは `ViewerViewModel.settle()`(テストのための口)―― **時間で待つ形は書かないこと**。

`ThumbnailDiskCache` / `BookPageListCache` は保存先を `init(directory:)` で作業フォルダへ
向けられます(既定の `shared` は利用者のキャッシュそのものなので、テストから触りません)。
**キャッシュを通る経路を確かめるテストは、組(`BookDiskCaches(directory:)`)を渡します**(2026-10-11)。
`BookLoader.load(caches:)`・`PageLoader(diskCaches:)`・`ViewerViewModel(diskCaches:)`(`ViewerHarness.open(_:usesDiskCaches: true)`)・
`BookLayoutEditorViewModel(diskCaches:)`・`CoverOverrideController.diskCaches`・`BookExportViewModel.diskCaches`・
`BookSavedDataEraser(pageListCache:)` が受け取ります。`cachesPageList` / `usesThumbnailDiskCache` / `usesDiskCaches` の旗は
「この本はキャッシュを読み書きしない」(シークレット)の約束のまま残っていて、旗が false なら何を渡しても触りません。
裏で書き込むページ一覧は `BookLoader.load(onPageListStored:)` で書き終わりを待てます(`ViewerHarness.loadBookCachingPageList`)。
例は `qooViewerTests/DiskCacheInjectionTests.swift`。
`CollectionCoverStore` / `CollectionTileImageStore` も同じで、**テストは必ず一時フォルダを渡します**
(既定は利用者のカバー画像と札のキャッシュそのもの)。`InMemoryLibrary` はその 2 つを自分で作り、
`close()` で消します。

**アプリ全体の入れ物(`AppStores`)の配線**は `qooViewerTests/Support/AppStoresHarness.swift` で確かめます(2026-10-11)。
`AppStores(dependencies:)` に、メモリ内のコンテナ・借りた suite・作業フォルダ・そのテストの `FileSystemChangeCenter` を渡して
丸ごと組み立てます(`AppStores.Dependencies`。アプリは `Dependencies.live()` だけを使い、テストホストとして起動したときは
以前と同じく共有の状態に触る配線を外します ―― `AppStoresWiringTests.liveDependenciesUnderTestsStayOffSharedState` が固定)。
`isAppWide: false` なのでアプリで 1 つの写し(`MetadataGenerator.appWide` など)には触りません。知らせの後始末は
`AppStores.lastFileSystemChangeHandling` を待ってから確かめます。終わりに `close()`(`AppStores.releaseResources()`)。

**新しい配線は `Dependencies` か引数で渡す**のが原則で、認めている例外は 2 つだけです(2026-10-18、PR #1 のレビューで決めた):
- **ウインドウをまたいで 1 つでなければならない表**(`StackNestSessions` ―― 同じ本を開いたビューア(ほかのウインドウを含む)が同じ本のページの
  キャッシュと失敗の記録を共有する ―― と `NetworkVolumeReading`)は static のままでよい。テストは**自分の作業フォルダだけを登録して**分ける
  (`StackNestSessions.useConfigurationForTesting(_:under:)`・`NetworkVolumeReading.treatAsRemoteForTesting`)。表そのものを差し替える口は
  作らない(並行して走るテストが混ざる)。
- **テストが加わってはいけないアプリで 1 つの帳簿**は `forCurrentProcess`(テストでは nil)で載せる(`MemoryUsageRegistry`)。帳簿その
  もののテストは自分のインスタンスを作る。終了の前に待つ仕事の帳簿もテストでは nil で、数えるのを見るテストは
  自分のものを差し込む(`RunningWorkRegistry.$current.withValue`)。

**確認のアラート・パネルの先とビープ**もテストから通せます(2026-10-11)。`SheetScripting.$responder.withValue(ScriptedSheetResponder(replies: [...]))`
の中で入口を叩くと、`WindowSheet` は出す代わりに順に答え(ボタンの番号・選んだ URL・キャンセル)を返し、出したもの(見出し・
ボタン・パネルの `prompt` など)を記録します。選ばれた場所を読む側は `WindowSheet.beginChoosing` / `chooseURLs` の戻り値を使います
(`panel.urls` は出さずに埋められないので、答えを差し込めません)。ビープはすべて `UserFeedback.beep()` を通り、
`UserFeedback.$recorder.withValue(FeedbackRecorder())` の中では鳴らずに場所が記録されます。どちらも TaskLocal なので、並行する
ほかのテストのものは混ざりません。答える役が無いテストホストでは、出す先を省いたシートとアプリモーダルは出さずにキャンセルで
終わり(誰も閉じないシートや `runModal` でテストが止まらない)、記録先の無いビープは鳴りません。例は
`qooViewerTests/SheetAndFeedbackPortTests.swift`。

**保存データの失敗・シークレットフォルダ**もテストから起こせます(2026-12-17)。行の窓口は `InMemoryLibrary(faults:)`
(`RecordFaults`: 表の名前ごとの取得の失敗・保存の失敗)で読めない回と保存の失敗を起こします(例は `qooViewerTests/RecordsFaultTests.swift`)。
本を開かずに書く所のシークレットフォルダの判定は `Recording.$secretFoldersForTesting` でテスト自身の一覧を渡します(読むのは
`SecretFolderStore.currentAppWideMatcher` だけ。FileSystem の中では TaskLocal が届かないので、判定する所は入る前に写しを取る)。
一覧の変わったことの知らせはストアごとの `SecretFolderStore.changes`(アプリの一覧は `.default`、テストのストアは自分のもの)で、
見張る側(`AppState`・`BookLayoutEditorViewModel`・`SmartLibraryCatalog`・`MetadataGenerator`)は引数で受けた先だけを見ます。

`AppPreferences` / `KeyBindingStore` / `RecentFilesStore` / `FolderAccessStore` / `LastUsedFolderMemory` は
保存先を `init(defaults:)` で、`LastActiveBookStore` の関数は引数の `defaults:` で
差し替えられます(いずれも既定は `.standard`)。テストは
その場限りの suite を渡し(`qooViewerTests/Support/PreferencesSuite.swift`)、利用者の環境設定には
触れません。ブックマークの置き場所(項目の記録 `ItemRecords`)は `records:` で渡し、テストは自分のストアのもの
(`InMemoryLibrary` の `metadata.records`、記録だけなら `qooViewerTests/Support/TestItemRecords.swift`)を使います。テスト用の保存先を渡したインスタンスは、**保存先の外へ出ていく副作用**
――サムネイルのディスクキャッシュの設定・`NSApp.appearance`・2 つの通知――を行いません。

### テストの待ち方(2026-10-25)

CI(`xcode-27` も `macos-26` も 3 vCPU の仮想マシン。テストはスキームの `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` = 8 本ずつ並ぶ。`macos-15` のジョブだけは 1 本ずつ ―― 下の「macOS 15 は専用のジョブで見る」)では、
手元では起きない遅れと順序が出ます。2026-09-25〜10-25 の Build の失敗と再実行を仕分けると、テストに問題がないのに落ちたのは 5 回で、
どれもスレッド・プロセスをまたぐテスト(XPC と通信・窓の開け閉め・FSEvents・ディスクイメージ)でした。原因は 2 通りです:
**製品の競合が本当に表に出た**(StackNest の門が、渡した後の取り消しを誰にも見させていなかった → [10](10-sandbox-and-security.md))と、
**テストが「起きたこと」を短い締め切りで待っていた**(自動リネームを既定 5 秒で待った ―― 製品は書き込みが落ち着くのを待ってから
名前を変える)。「遅い実行のせい」と見て待ちを足しても直らなかった回もあります(10-04 のカットの記憶のテストは、本当は `/var` と
`/private/var` の綴りの違いで毎回落ちていた)。ログの「17 秒で合格」は実行時間ではありません(xcresult では CI も手元も中央値 0.03 秒)。

約束(`scripts/ci/check-test-waits.sh` が見る):

- **「成り立つまで待つ」は `Support/Eventually.swift` の `eventually`(Sendable な条件)/ `eventuallyHere`(呼び出し側のアクターの上で
  見る。メインアクターの値や手元の `var` もそのまま)/ `OneShotSignal.wait` を使う。** 締め切りは `TestPatience.condition`(30 秒)で、
  テストの中で短く書かない。通る回は成り立った時点で抜けるので、長くしても速さは変わりません(全体で 45 秒 → 40 秒、2026-10-25)。
  締め切りを過ぎても、条件を `TestPatience.leastLooks`(100 回)見るまでは諦めません(2026-12-27。並んで走る計測がメインを数十秒塞ぎ、1 回しか
  見ないまま落ちた)。
- **応答しない場所と、見切るまでの時計は `Support/StallTesting.swift` で作る**(`FileSystem.$stalling` に差し込む)。止める場所を名指しし、
  30 秒は待たずに `passStallLimit()` で過ぎたことにします。**時計を進めるのは、狙った待ちに入ったのを確かめてから**: 止まっている
  読み取りが無ければ、そのとき預かっている時計をすべて進めるので、先に走る別の読み取りまで見切られます(2026-12-30)。
  製品の待ちの関数に締め切りを渡すときも同じ値を渡します。
  待ち合わせる口があるならそちらが先です(`settle()`・`CollectionCoverExtractor.waitUntilIdle()`・`SmartLibraryCatalog.waitForPendingSaves()` など)。
- **それでも `Task.sleep` / `Task.yield` を書くときは、その行か直前の行に理由の印 `// 待ち: …` を付ける。** 印の種類:
  - 起きないこと ―― 何も起きないのを確かめる間(負荷が高いと誤って通ることはあっても、誤って落ちはしない)
  - 周回 ―― メインの順番で決まる待ち(時間では決まらない)
  - 時刻 ―― 更新日時の分解能などを跨ぐ(負荷で短くはならない)
  - 間隔・見立て ―― 刺激を間を空けて与える・作り物の中の動き
  - FSEvents の遅れ ―― 順序で決める口が無いもの(`WatchTests` の入れ替えの前提の 1 秒だけ)
  印の無い sleep の後で「起きたこと」を確かめる形は、負荷で落ちます。条件で待つ形にしてください。
- **本物の入力の状態を結果に使わない**(2026-12-30)。マウスのボタンの状態(`NSEvent.pressedMouseButtons`)などは、テストの間に人が触ると
  変わるので差し替えます。SwiftUI の焦点の出入りも、固定の長さではなく、伝わった結果が画面に出たことを見て待ちます。
- **振る舞いを経過時間で見分けない**(「何秒以内に終わった」「何秒待ったら起きた」。2026-12-21、依頼者の要求 Q48 ―― 「実時間での
  足切りは、ハングアップや切断を検出するウォッチドッグとしてならわかるが、固定遅延で回避するのは最悪」)。落ちたときに上限を緩めて
  通すのも同じです。時間の上限は、ハング・塞がりを見つける見張り(`TestPatience.condition`)にだけ使います。まとめ待ち・期限など時間で
  動く部品は、テストから時間を渡して「テストの間には来ない」値にし、起きたかどうかを条件で確かめます(StackNest の書き戻しの
  まとめ待ち ―― `ViewerHarness.stackNestProgressTiming` / `neverBatches`)。部品の見張り(StackNest の `waitLimit`)は、テストが
  応答を止めうる最長(見立ての門の 60 秒の自動の解放 + `TestPatience.condition`)より短くしません。速さそのものを確かめるテスト
  (2 乗にならない など)は別の区分で、遅い CI でも越えない上限で見ます。
- **メインを何秒もふさぐ計測は `*TimingTests` の組に置き、本体と分けて流す**(2026-12-16)。大きな表(1 万〜5 万行)の前後を量るテストは、
  量る読み・書きそのものがメインを使う(以前の形はメインのコンテキスト、窓口の最初の読みは実行者を待つ)ので、CI の遅い VM ではメインが
  20 秒前後ふさがり、並んで走るほかのテストの期限が切れる(run 49731578492: 5 万行の読みの間に `FinderTagStoreTests` の 10 秒の期限が
  切れた)。行を作る所はメインの外で(`fillOffMain`)、量る所は名前が `TimingTests` で終わる組に置く。CI も手元も、本体はその組を外して流し、
  その後で計測の組だけを 1 本ずつ流す。どの組かは `scripts/test/timing-suites.sh` がテストのコードから作る(一覧を build.yml に手で書いていた間は、
  足した組が 2 度漏れた ―― 2026-12-24 に 2 組、12-28 に 1 組)。
  名前で選ぶので、本体の組の中に 1 件だけ書いた計測は漏れる: 1 万冊の場所を探す計測が `BookLocatingTests` にあり、CI でほかのテストの読み取りを
  30 秒待たせて落とした(2026-12-28。`BookLocatingTimingTests` へ移した)。**大量の実物のファイル・ブックマークを扱うテストも計測の組に置く。**
  手元でも分ける(2026-12-28)。それまでは一緒に流していて、無関係なテストの期限切れが出た(2026-12-18 に 3 回のうち 2 回、12-28 に 1 回。
  12-28 の回は 28.6 秒のあいだどのテストも終わらず、StackNest の書き出しが失敗した)。M4 での実測は、一緒に流すと 248 秒、分けると本体が
  69 秒・計測が 240 秒(どちらも合格)。合計は延びるが、本体の合否が先に出て、計測の負荷を受けない。

### テストのウインドウ(2026-10-25)

テストはアプリの中(TEST_HOST)で走るので、テストが `orderFront` したウインドウやシートは利用者の画面にそのまま出る。出ている長さは
並行に走るほかのテストの混み具合で変わり(単独で 1.4 秒、全部を並べると 2 秒超)、手元の見張り(本物の確認ダイアログが出たらテストを
止める)が試験用のウインドウを確認ダイアログと取り違えて、全テストを続けて止めた。

- **テストのウインドウ・シート・アラートは `qooViewerTests/Support/TestWindows.swift` で作る**(`TestWindows.window(size:…, isShown:)` /
  `.panel(size:)` / `.alert(messageText:)`)。どれも透明(`alphaValue = 0`)で、クリックを受けない(`ignoresMouseEvents`)。シートは親が
  透明でも自分は不透明で出るので、シートにする窓・アラートの窓にもそれぞれ 0 を入れる(シートを出す動きの後も 0 のまま。単独の試し
  書きで実測)。透明でも `isVisible` は true で、シートを付ける・閉じる振る舞いはそのまま確かめられる。
  - 画面の外に置く方法は使えなかった: タイトルバーのあるウインドウは作った時点で AppKit が画面の中へ移し(`constrainFrameRect` を
    止めても)、シートは親が画面の外にあっても画面の左下に出た(同じく実測)。
- `scripts/ci/check-test-windows.sh`(`check-all.sh` の一部)が、ほかの場所での `NSWindow(` / `NSPanel(` / `NSAlert(` / `orderFront` /
  `makeKeyAndOrderFront` を断る。
- 手元の見張りは、透明なウインドウと、どの画面にも掛からないウインドウを見ない(本物のダイアログは不透明で画面の上に出る)。

### 画面を組み立てる試験

部品の試験は、画面がその部品をどう使うかを見ない。画面の側の条件を 1 つ間違えて、StackNest の本でサイドパネルの下段が出なくなったとき
(2026-12-28)、部品の試験はすべて通った。`qooViewerTests/Support/WindowHarness.swift` は、本物の `ContentView`(`openBookWindow`)や
道具のウインドウの中身(`show`)を透明なウインドウに丸ごと組み立て、出ている文字・ボタン・淡色・位置を読み、ボタンを押す。

- **読むのはアクセシビリティ(読み上げ)の木**。SwiftUI は読み上げの問い合わせがアプリに届くまで木を作らないので、先に OS の口
  (`AXUIElement`。相手が自分なので許可は要らない)で一度尋ね、中身は自分のプロセスの中のものを直にたどる(実測)。中身まで OS の口で
  読む形は捨てた: 画面がロックされている間はウインドウの識別子が伏せられ、席を外すと全部落ちた。
- **必ずメインで読む**。自分のプロセスへの問い合わせは呼んだスレッドの上で答えられるので、裏で呼ぶと SwiftUI の錠とメインが待ち合って止まる(実測)。
- **ウインドウは `close()` で畳む**。中で `window.toolbar = nil` にする ―― ツールバーにボタンがある画面は、閉じただけではツールバーの項目が
  中身を持ち続け、ストアごと解放されない(実測 2027-01-01)。
- スイッチ(`NSSwitch`)は読み上げからは押せず、`NSCollectionView` のアイコンは木に出ない(どちらも `views(_:)` で AppKit のビューを取って見る)。
- 保存先・設定・知らせの箱は `AppStoresHarness` のもの。`ContentView(defaults:)` に渡した設定が、ウインドウが覚える値(ホームのモードなど)の
  保存先にもなる。表示言語は英語に決める(期待値は英語の文字で書く)。
- テストホストが自分で開くウインドウは、これまでどおりコレクションの画面から始まり、ファイルブラウザ・スマートライブラリを動かさない
  (`ContentView.isTestHostWindow` ―― テスト中で、設定がアプリのもののときだけ)。
- 見えないもの: 色・外観・重なり・動き、右クリックのメニュー、メニューバー。それは実機で見る。

### テストと cfprefsd

テスト用の suite は `TestDefaultsPool` が決まった名前(`qooViewerTests.pool.<n>`)で貸し出し、使い回します。
`removePersistentDomain` は中身を消すだけで設定ファイルは残るので、テストごとに新しい名前を作ると
Debug 版のコンテナにファイルがたまり続けます(約 4 万個たまっていた)。

**番号が次のテストに貸されるのは、前に渡した設定(`UserDefaults`)が解放されてからです**(2027-01-01)。テストが終わっても、そのテストの
ストアや画面がしばらく残って設定へ遅れて書くことがあり、以前は返した番号をすぐ貸していたので、全テスト 1 回で 133 件が別のテストの
領域に書かれていました(`ShelfCoverSeparationTests` がまれに落ちる形)。書く部品は必ず設定を持っているので、持っている間は貸しません。

**テストの並行数はスキームで 8 に絞ってあります**(Test アクションの環境変数
`SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH = 8`)。2026-09-21 夜と 09-23 朝に、テストの後で macOS の
cfprefsd がすべてのアプリの設定の読み書きを断る状態になり(再起動まで戻らない)、Release 版が空の設定で
起動しました。再起動後に測った事実:

- ユーザーごとの cfprefsd が開けるファイルは 512 まで(`/System/Library/LaunchAgents/com.apple.cfprefsd.xpc.agent.plist`)。
- Swift Testing は既定で並行数に上限が無く、開始 2 秒で 127 のテストが走り出し、同時に借りている suite が約 490 に
  なりました。そのとき cfprefsd は Debug 版の `Library/Preferences` を約 485 個開いていて、テストホストを止めると
  元に戻りました。上限に当たると「Too many open files」で断られ、テストが終わっても戻りませんでした。
- 並行数 8 では、全テスト(1570 件)が同じ所要時間(約 30 秒)で通り、cfprefsd が開いたのは最大 39 でした。

suite 1 つにつき cfprefsd がフォルダを 1 つ開く仕組み自体は、公開資料では確かめられていません(数の一致という
実測だけ)。この環境変数は Swift Testing の「実験的・サポート外」の設定(Swift 6.3 から TEST_HOST でも効く)なので、
効かなくなったときの安全装置として、`TestDefaultsPool` は 128 個(全テストで使うのは約 50 個)より多く使おうとすると、新しい suite を
作らずにそのテストを失敗として記録します(共用の suite を 1 つ渡すので、cfprefsd が開く数は増えません。
テストホストを止める形はクラッシュ記録とダイアログが出るので使いません)。CI の Xcode 26.6 で効くかは、このときに分かります。発生中かどうかは `lsof -p <cfprefsd agent の pid> | wc -l` が
512 近いか、`defaults read -g` が「Domain not found」になるかで見分けられます。発生したら再起動するまで、
Release 版を起動しないでください(空の設定で動きます)。

網羅の 2 つ(`mutationTouchesEverySetting` と各画面の「初期設定に戻す」)は **Mirror で
`@Setting` を総なめ**にします(`qooViewerTests/Support/AppPreferencesProbe.swift`)。設定を 1 つ
足したときに、テスト側の書き写しが古いまま静かに素通りするのを防ぐためです ―― 新しい設定は
自動的に一覧へ載り、下ごしらえ(`mutateEverySetting`)や画面の担当表への足し忘れは、その
プロパティ名を挙げて落ちます。担当表をテスト側に別途置いているのは、
宣言(`@Setting`)に書いた画面の間違いが、保存先を見るだけでは見つからないためです。

**テストは共有の保存先に触れません。** TEST_HOST は実物のアプリなので、手元では自分の履歴・
キャッシュ・SwiftData と同じコンテナで走ります。本を開くときは `FixtureBook.load`
(`BookLoader.load(cachesPageList: false)` を固定)を通し、`UserDefaults.standard`・
`BookPageListCache.shared`・`ThumbnailDiskCache.shared`・`FileBrowserThumbnailDiskCache.shared`・アプリの `QooViewerApp.modelContainer` は読みも
書きもしません(キャッシュの経路は上の `BookDiskCaches(directory:)` で作業フォルダのものを通します)(並び順の設定は 2026-09-13 に撤去したので、`EffectivePageOrder` は環境設定を読みません)。
保存データの取り込みも同じで、`LibraryImportExportService.apply` /
`buildExportFile` の `cachesPageList:`(取り込みは本を読み直すため)を `false` にし、
`MetadataRulesStore` にはこのテスト専用の置き場所(一時ファイル・`legacyDefaults: nil`)を渡します
(どちらもテストのための口で、アプリからは既定のまま呼びます)。

手元でテストを回すときは通常の署名のままで(`CODE_SIGNING_ALLOWED=NO` を付けない)。署名の無い
TEST_HOST はビルドごとに別のアプリとして扱われ、起動のたびに macOS がリムーバブルボリュームへの
アクセス許可を聞き直します。

**テストターゲットもアプリと同じ既定分離(MainActor)です。** `@Test(arguments:)` に渡す引数は
Swift Testing がメインアクター外で評価し、`onProgress` のような callback も読み込みのタスクの中から
呼ばれるので、そこに出す `static` プロパティやヘルパー型には `nonisolated` を付けます。手元のビルドでは
**警告どまり**ですが CI は警告をエラーにするので、push する前に CI と同じ形で通しておくこと:

```sh
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug \
  -destination 'platform=macOS' QOO_CI_WARNINGS_AS_ERRORS=YES build-for-testing
```

#### テストのフィクスチャ

`qooViewerTests/Fixtures/` に小さな「本」を置き、台帳 `manifest.json` に **sha256・作り方
(`howMade`)・何のためか(`purpose`)・本として開いたときの期待(`book`)** を書きます。
`FixtureBookTests` が台帳の全冊を `BookLoader` で開き、`book.sortKeys`(`PageRef.sortKey` の列
= DB の pageKey、→ [04](04-book-loading.md#ページの識別子))と突き合わせます。並びを固定しない
ものは `pageCount`、開けないことが正しいものは `error`(`noPages` / `unreadable`)。

書庫として直接開くもの(reader の適合テスト)には `archive` も書きます ―― `entries` は
`listFilePaths()` が返すはずの**全件**で、値はページ画像に埋めた番号(`PageImageFactory` の R)、
**0 は画像ではないエントリ**(`__MACOSX/._*`、入れ子の書庫)。暗号化された書庫には
`"encrypted": true`。`ArchiveReaderTests` がこれを使い、取り出したバイト列が本当にそのエントリの
ものかを**中身の番号**で確かめます。

**golden はロケールに左右されない名前で作ること。** 正準順は `localizedStandardCompare` なので、
異なる文字体系が混ざった名前の前後は OS の言語で変わります(CI は英語、手元は日本語)。
`zip-mixed-utf8-cp932.zip` は名前の頭を `a-` / `b-` にして並びを ASCII で決めてあります。

- **コミットするもの**: 外部ツールや生のバイト列が要るもの ―― rar / 7z、UTF-8 フラグ無しの zip
  (CP932 / EUC-JP / CP949 / Big5)、Finder の「圧縮」相当(`__MACOSX/._*` 入り)、入れ子の書庫、
  壊れた書庫、Document Catalog に読み方向を書いた PDF、数コマの動画(`video/`。縦横を読む試験用。
  `scripts/fixtures/build-video-fixtures.sh` が ffmpeg で作る ―― `FFMPEG=…` で場所を渡す)。ページ画像は 8x12 px の単色 PNG で、
  **R = ページ番号**(書き出しの後で中身から順序を追えるように)。上限は 1 ファイル 200 KB・
  合計 2 MB。
- **テストの中で作るもの**: フォルダの本(`FixtureFolder`)、UTF-8 の zip(`ZipFixtureBuilder`)、
  EPUB(`EpubFixtureBuilder`: spine / spread / 読み方向 / 名前空間の書き方を選べる)、画像を貼った
  PDF(`PDFFixtureBuilder`)、画素を指定した画像(`PixelGrid`: 階調・EXIF の回転)。git のファイル名
  正規化や隠しファイルの扱いに左右されないよう、名前そのものを試すものはこちら。
  `qooViewerTests/Support/` にあります。

`Fixtures/images/` は画像形式の回帰用で、**テストの中では作れないものだけ**を置いています ――
`webp`(macOS にエンコーダが無い。ImageIO の書き出し形式にも `sips --formats` の Writable にも
無く、`cwebp` も標準では入っていない)と `avif`(`sips` でしか作れない)。webp は
`scripts/fixtures/make-webp.py` が自前で書きます: 可逆 WebP(VP8L)は 5 つのハフマン木を
「記号が 1 つだけの単純符号」にでき、その木は 1 記号あたり 0 ビットしか使わないので、**単色の画像
なら画素のデータが 1 ビットも要らない**(ヘッダーと符号定義だけの 32 バイト)。png / jpg / tiff /
gif / bmp / heic は `PageImageFactory` が毎回作れるので置きません。

`Fixtures/comicinfo/` は例外で、**テストが読まないファイル**を置いています ――
ComicInfo v2.0 の XSD(anansi-project/comicinfo、MIT)は CI の検品ツール(`xmllint --schema`)の
入力です。台帳に載せてあるのは、第三者のファイルが知らないうちに差し替わらないようにするため
(出所とライセンスは `Fixtures/comicinfo/README.md`)。

保存データの JSON(`QooLibraryExportFile` の旧版)はフィクスチャにせず、テストの中に直接書いて
います ―― 読めるテキストなので、期待値の隣に置いたほうが分かりやすいためです
(`LibraryJSONSchemaTests`)。

作り直しは `scripts/fixtures/build-fixtures.sh`(手元だけ。`7zz` と `rar` が要る。rar 7.2x は RAR4
を作れないので、RAR4 の書庫は実物が手に入ったときに手で置く)。`make-legacy-zip.py` はファイル名の
バイト列を決めて zip を直接書き、`make-pdf.py` は xref を計算して小さな PDF を、`make-webp.py` は
最小の可逆 WebP を書きます。
台帳の sha256 は `update-manifest.py` が書き、`scripts/ci/check-fixtures.sh` が「ファイルと台帳が
1 対 1」「sha256 一致」「上限」「howMade / purpose が空でない」「`archive.entries` が空でない」を
見ます。

フィクスチャを増やすときは: (1) `build-fixtures.sh` に作り方を足す(または手で置く)、
(2) `update-manifest.py` を走らせ、台帳に `howMade` / `purpose` / `book` を書く、
(3) `xcodebuild test` で `FixtureBookTests` が通ることを確かめる。`Fixtures/` は pbxproj の
`explicitFolders`(フォルダ参照)なので、ファイルを置くだけでバンドルに入ります。

既知の限界もテストで固定してあります(落ちない・ページ数は合う、の形)。zip のファイル名の文字コード
判定は Foundation の自動判定に頼るため、**EUC-JP は当たらず(単バイトの文字コードとして「読めて」
しまう)、CP949 は Shift-JIS / GB18030 に倒れます**(2026-09-05 に発見。言語の手がかり
(`likelyLanguageKey`)は渡していないので判定はロケール寄りで、Big5 は日本語ロケールでは当たる)。→ [13](13-history-and-known-limitations.md)

`MARKETING_VERSION` はこのターゲットには置いていません。アプリと 2 つの XPC サービスの Debug / Release(計 6 か所)に
持ち、`scripts/ci/check-version.sh` が全部の一致を見ています。

#### 既知のビルド警告(直さない。2026-10-24)

空の DerivedData からビルドすると(Xcode 27・テストのビルド)、次の警告が 1 件出ます。差分ビルドや Xcode からの実行では出ません。

```
warning: 'StackNestViewerKit' is missing a dependency on 'StackNestViewerKitCore' because dependency scan of Swift module 'StackNestViewerKit' discovered a dependency on 'StackNestViewerKitCore'
```

**Xcode のビルドシステム(swift-build)の誤検出**です(swiftlang/swift-build #1801、FB24266061。Apple のフォーラム thread 803541 にも
同じ形の報告)。アプリとテストの両方が同じパッケージを使うとパッケージの「動的な版」が作られ、その版が依存の表に載らないので、
パッケージが宣言している依存まで「無い」と言われる。swift-build の main では直っていて、6.4 系への取り込み待ち。警告をエラーにする
CI の設定(`QOO_CI_WARNINGS_AS_ERRORS`)はアプリのコードにだけ掛かるので、CI はこれでは落ちない。

試して**だめだった**直し方(どれも空のビルドで確かめた):

- テストのターゲットに `StackNestViewerKit` のプロダクトを足す(リンクあり・宣言だけのどちらも) ―― 警告は消えるが、テストの中に部品の
  2 つ目の写しができ、アプリ側の写しが投げた `StackNestViewerError` とテスト側の型が別物になって、StackNest のテストが 6 件落ちる。
- テストのターゲットだけ `SWIFT_ENABLE_EXPLICIT_MODULES = NO` ―― 警告は消えない(警告はパッケージの側の版から出ている)。

残る回避策(プロジェクト全体で明示的なモジュールのビルドを切る、非公式の `EnableDiagnosingDiamondProblemsWhenUsingPackages=0`)は
副作用があるので採らない(利用者の判断)。Xcode の修正が入ったら消えることを確かめて、この節を消す。

### CI

GitHub Actions(2026-09-05 導入)。push のたびに「clone してビルドできる」ことと「約束事が守られている」ことを GitHub 上で確かめます。
門番(required status check)にはしていません。main へ直接 push する運用なので、失敗は
Actions タブと GitHub のメール通知で見ます。README にバッジも付けていません。

| ワークフロー | ランナー | 内容 |
|---|---|---|
| `.github/workflows/build.yml` | `xcode-27`(macOS 27。**arm64 のみ**)+ Xcode 27.2(`DEVELOPER_DIR` で固定) | Debug / Release の 2 ジョブ。依存解決後に `Package.resolved` が変わらないこと、警告ゼロでビルドできること。Debug は `qooViewerTests` を実行し、書き出した EPUB / ComicInfo.xml を検品し、ビルドした .app を 15 秒起動して生存を確認したうえで、**Debug の制御口で動かして確かめる**(`scripts/ci/smoke-control-port.py`: フィクスチャの本 5 形式が manifest どおりのページ数で開く・ページ送り・メニューの木・本を閉じたら `ViewerViewModel`/`PageLoader` が残らない・機能の ON/OFF 8 通りのホームのモード・Finder から渡す経路・シークレットの窓の開閉・シークレットフォルダに足すと表示中の本へ書かなくなること(`state` の `isRecorded`。2026-12-17)。2026-10-11)。Debug のアプリは文書の窓口をメインで包まずに呼ぶと止まる(`FileSystem.onCurrentThread`、docs/06「文書の窓口」)ので、この確かめがその決まりも見る、Release は universal(arm64 + x86_64)と署名、自動アップデートの約束(`scripts/release/check-release-app.sh`)を検品して zip を artifact(14 日)に残す |
| `.github/workflows/build.yml`(`macos26` ジョブ) | `macos-26` + Xcode 26.6(`DEVELOPER_DIR` で固定) | Debug を組み(警告はエラーにしない)、テストを実行し、15 秒起動して生存を確認し、制御口の確かめ(同じスクリプト)を通す。Release の検品と書き出しの検品は主のジョブが見ているのでここではやらない。資源アクセス台帳は 2026-12-17 に CI から外した(手元の `scripts/ledger/local.sh`。[16-resource-ledger.md](16-resource-ledger.md)) |
| `.github/workflows/build.yml`(`macos15` ジョブ) | `macos-15` + Xcode 26.3(`DEVELOPER_DIR` で固定) | 2026-12-16 追加。Debug を組み(警告はエラーにしない)、テストを **1 本ずつ**実行し、15 秒起動と制御口の確かめを通す。台帳は作らない |
| `.github/workflows/check.yml` | `ubuntu-latest` | `scripts/ci/check-all.sh`。Team ID の混入、個人のパスの混入(一般形)、Info.plist の書類の型とコードの拡張子の一致、`Localizable.xcstrings` の妥当性、`MARKETING_VERSION` の整合(タグ push 時はタグと CHANGELOG の見出しも)、テストのフィクスチャと台帳の一致、フォークと Sparkle のピン、「qooViewer について」のライセンス表記(`Credits.rtf`)と依存の版の一致、改行コード、テストの待ち方(`check-test-waits.sh`、上の「テストの待ち方」)、テストのウインドウ(`check-test-windows.sh`、上の「テストのウインドウ」)、決まりのうち grep で判定できる禁止の書き方が増えていないか(`check-api-bans.py`。今ある出現は `api-bans-allow.txt` に載せて増えたものだけを止め、その行だけ許すときは `qoo-allow: <規則>` と理由を書く)、actionlint。`docs/` のリンク切れ(`check-docs-links.sh`)は手元の `check-all.sh` だけが確かめ、CI では飛ばす(環境変数 `CI`。2026-12-17、依頼者の判断 ―― CI に文書の検査を置かない) |

決めごと:

- **警告はエラー**(主のジョブだけ)。CI は `QOO_CI_WARNINGS_AS_ERRORS=YES` を `xcodebuild` に渡し、`Shared.xcconfig` が
  それを `SWIFT_TREAT_WARNINGS_AS_ERRORS` / `GCC_TREAT_WARNINGS_AS_ERRORS` に流します。間接参照に
  しているのは、`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` を直接渡すと SwiftPM の依存パッケージ(Xcode が
  `-suppress-warnings` を付ける)にも効いて `Conflicting options` で落ちるためです。手元では変数が
  未定義なので警告は警告のままです。
- **署名は検証用**。Debug は `CODE_SIGNING_ALLOWED=NO`、Release は ad-hoc(`CODE_SIGN_IDENTITY=-`)。
  配布用の zip は今まで通り手元で Apple Development 証明書(Personal Team)で作ります。署名の主体を
  バージョン間で変えないためで、CI の zip は配布しません。
- **主のジョブは、配布するアプリと同じ Xcode 27 で組む**(2026-12-24)。それまでは Debug / Release を macOS 26 + Xcode 26.6 で組み、
  macOS 27 は Debug だけの別のジョブだったので、配布に使う Xcode 27 での Release を CI で一度も組んでいませんでした。組む Xcode で
  動きは変わります(macOS 26 SDK で組むと、macOS 27 で環境設定のポップアップが現在の値を出さなくなる
  → [09](09-ui-and-windows.md#環境設定settingsview))。`macos-27` というランナーは存在せず、macOS 27 を試せるのは `xcode-27`
  イメージだけです(macOS 27 + Xcode 27 単独・arm64 のみ。公開プレビューとして始まり、2026-10-15 に正式版になりました)。
- **ほかの対応 OS のジョブは、Debug のテスト・起動・制御口の確かめだけ**。Release は 1 か所で組めば足ります。警告はエラーに
  しません ―― 配布に使わない古い Xcode だけの警告で落とさないためです。
- **Xcode の版はワークフローで明示**。ランナーの既定 Xcode は上がっていくので、手元の Xcode を上げたら `build.yml` の
  `DEVELOPER_DIR` も一緒に上げます(入っている版は actions/runner-images の `xcode-27-arm64-Readme.md` で確認)。2026-12-24 の時点では
  手元が 27.3、CI は 27.2 です(イメージの 27.3 は RC で、取り除く予定がある。
  [runner-images #15551](https://github.com/actions/runner-images/pull/15551))。
- **macOS 15 は専用のジョブで見る**(2026-12-16)。README で macOS 15 以降を支えると書いているのに「macOS 15(Sequoia)で使えない」
  という声が届き、手元の macOS は 27 なので確かめを CI に置いた。配布中の zip を arm64 と Intel で起動するジョブ `macos15-release` も
  同じ日に置いたが、2026-12-17 に依頼者の判断で外した。
  `macos15` は `macos-15` イメージで使える最新の Xcode 26.3 で組む(26.6・27 は入っていない。全体の `DEVELOPER_DIR` は使えないので、
  ジョブの中で 26.3 を指す)。**テストは `-parallel-testing-enabled NO` で 1 本ずつ流す**: 並行数の上限の環境変数
  `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` は 2025-11 に Swift Testing へ足されたもの([swift-testing #1390](https://github.com/swiftlang/swift-testing/pull/1390))で、
  Xcode 26.3 では効かず(推測。上限なしで走り、`TestDefaultsPool` の当時の上限 64 個を超えて共用の領域を踏み合い 97 件落ちたのは実測)、上限なしは
  cfprefsd の上限に当たる(上の「テストの並行数」)。1 本ずつでもテストの時間は 2 分 11 秒で、8 本ずつの `macos-26`(2 分 28 秒)・
  `xcode-27`(2 分 18 秒)と変わらない(3 vCPU なので並べても速くならない)。イメージに Xcode 26.4 以降が入れば並べる形に戻せる。
  OS の版で答えの変わるテストは `#available` で分ける(ImageIO が AVIF を書けるのは macOS 26 から ―― 15.8.3 では書けない。
  アプリは起動中の ImageIO に聞いて PNG へ倒すので、版を見るのはテストだけ)。`macos-15` イメージは 2027-08 に廃止が始まる。
- **Actions は SHA で固定**。`.github/dependabot.yml` が月 1 回、新しい版を PR で知らせます。
  Swift パッケージは対象外(フォークは revision を手で動かす、→ [11](11-forked-dependencies.md))。
- **テストはビルドと分ける**。Debug ジョブは `build-for-testing` → `test-without-building` の2段で、
  どちらで落ちたのかがログで分かるようにしています。署名していない .app にテストバンドルを
  差し込む形になりますが(`CODE_SIGNING_ALLOWED=NO`)、手元で同じ条件で通ることを確認済みです。
  署名していないので、CI のテストホストには entitlement がひとつも入りません(サンドボックスも無い)。entitlement を読むテストは、
  署名に entitlement が入っているときだけサンドボックスを確かめます(`StackNestViewerDeclarationTests`。2026-10-19、PR #1 で
  CI を初めて走らせて落ちた)。署名した配布物の entitlement は `scripts/release/check-release-app.sh` が見ます。
- **書き出したものは外の実装に照らす**。Debug ジョブの「Validate exported files」が
  `scripts/ci/validate-exports.sh` を呼び、結果バンドルから取り出した EPUB を EPUBCheck
  (W3C。zip の sha256 で版を固定し `actions/cache` に載せる)に、ComicInfo.xml を
  ComicInfo v2.0 の XSD にかけます。自分で書いたものを自分で読み直せるのは当たり前で、
  EPUB リーダーや Komga / Kavita が受け取れるかは別の話だからです。**素材が 1 つも
  取り出せなければ失敗**にします(添付の仕組みが静かに壊れて「0 件を検品して合格」に
  なるのを防ぐため)。手元で同じことをするなら、jar を落として
  `EPUBCHECK_JAR=… scripts/ci/validate-exports.sh <結果バンドル>`(java が要る)。
- **失敗した回の結果一式は 30 日残す**(2026-10-25。それまで 7 日)。xcresult・整形前のテストのログ・スモークのログ・クラッシュレポート。
  整形したログ(xcbeautify)は `Issue.record` のメッセージを落とすことがあり、10 月初めの使い捨てボリュームのテストの失敗は、中身を読む前に
  消えていた。**再実行で通った回**は Actions の一覧には成功としか出ないので、`scripts/dev/ci-flaky-runs.py` で拾う(試みが 2 回以上ある回の、
  失敗した試みのジョブ・段・メッセージ)。再実行で済ませた失敗も、ここで見て原因を仕分ける(上の「テストの待ち方」)。
- 検査の本体はリポジトリ内のスクリプトで、手元でも同じものが走ります。

### 個人情報の検査

- **個人情報の流出防止**(改善要望7、2026-09-13。`scripts/ci/check-private-terms.sh` + `check-private-terms.py`)。蔵書の
  フォルダ名・ファイル名がリポジトリに入っていないことを 2 層で見ます: ①手元の禁止語リスト
  (`~/Library/Application Support/qooViewer-dev/private-terms.txt`。`scripts/dev/build-private-terms.py <蔵書のフォルダ>…` で
  作る。**リポジトリの外**。中身が個人情報なので `.gitignore` の `private-terms*.txt` と検査の「追跡されていないこと」の
  項目でも塞いである)との一致 ―― NFC + 大小畳み、ASCII の語は単語境界、和文は文字種の境界で語の一部を除く。
  先頭 2 文字で引く索引で本文を 1 パス(語ごとに探すと 2 万語で 2 分超、索引で 2 秒。実測)。②リストが無くても動く
  一般形(`/Users/<名前>/…`、`/Volumes/<ボリューム>/<フォルダ>…`。説明用の `nobody` / `X` / `<名前>` は許可)。
  対象は追跡ファイルの中身と名前、全コミットメッセージ、ブランチ・タグ名。**一致した語は出力しない**(検査の出力も
  漏洩経路。手元で `--reveal`)。CI には①が無いので②だけが走ります。①を確実に走らせるのが git hook
  (`scripts/git-hooks/pre-commit` = ステージ済み、`commit-msg`、`pre-push` = push 範囲のメッセージ + 全体。
  `scripts/dev/install-git-hooks.sh` が `core.hooksPath` を設定。**リストが無ければコミットを拒否**します ―― 「検査
  できなかった」を「問題なし」と読み替えない)。一般語として見逃す語は `private-terms-allow.txt`(同じ場所)に書き、
  実在の固有名は絶対に足さないこと。

### 主要なビルド設定(project.pbxproj)

| 設定 | 値 | 意味 |
|---|---|---|
| `MACOSX_DEPLOYMENT_TARGET` | 15.0 | macOS 15 以降。macOS 26 専用 API は `#available` で分岐(`ScrollEdgeEffect`) |
| `SWIFT_VERSION` | 5.0 | **言語モードは Swift 5**(Swift 6 モードではない)。ただし下の2つで Swift 6 相当の隔離チェックが効く |
| `SWIFT_DEFAULT_ACTOR_ISOLATION` | MainActor | **何も書かなければメインアクター隔離**。メインアクターの外で使う型・関数は `nonisolated` 必須 |
| `SWIFT_APPROACHABLE_CONCURRENCY` | YES | Xcode 26 の「Approachable Concurrency」一式 |
| `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY` | YES | 暗黙のモジュール再エクスポートに頼らない |
| `ENABLE_APP_SANDBOX` | YES | App Sandbox。entitlement はビルド設定から生成される(Release だけ下の `CODE_SIGN_ENTITLEMENTS` の中身が合わさる) |
| `CODE_SIGN_ENTITLEMENTS` | Release だけ `Configurations/qooViewer.entitlements` | Sparkle の Installer.xpc と話す mach-lookup の例外 2 つ(→ [10](10-sandbox-and-security.md#自動アップデートsparkle2026-10-10))。通信の entitlement は足さない |
| `QOO_UPDATER_ENABLED` | Release: YES / Debug: NO | Info.plist の `QOOUpdaterEnabled`。NO ならアップデーターを起動しない(Debug は別のアプリなので配布版に置き換わってはいけない) |
| `ENABLE_HARDENED_RUNTIME` | YES | 公証の前提 |
| `ENABLE_USER_SELECTED_FILES` | readwrite | ユーザーが選んだファイル/フォルダの読み書き |
| `PRODUCT_BUNDLE_IDENTIFIER` | Release: com.qooProject.qooViewer / **Debug: com.qooProject.qooViewer.debug** | 変えると SwiftData のストア・UserDefaults・キャッシュの場所が変わる。Debug を分けた理由は下 |
| `INFOPLIST_KEY_CFBundleDisplayName` | Debug だけ「qooViewer Debug」 | Dock・Finder で普段使いのアプリと見分ける |
| `QOO_DOCUMENT_HANDLER_RANK` | Release: Default / Debug: Alternate | `Info.plist` の本の書類型の `LSHandlerRank`。Debug ビルドが Finder のダブルクリックの既定候補を奪わない |
| `MARKETING_VERSION` | 1.96(2026-12-31 時点) | アプリのバージョン。アプリと 2 つの XPC サービスの Debug/Release にある |
| `CURRENT_PROJECT_VERSION` | `$(MARKETING_VERSION)`(2026-10-10 から。以前は 1 固定) | `CFBundleVersion`。Sparkle はこれで新旧を比べるので、版と同じにした。版は小数点以下 2 桁で書き続ける(`1.9` と `1.10` は 1.9 < 1.10 と読まれる) |

アプリ本体にネットワークの entitlement はありません。通信するのは自動アップデートの Sparkle の Downloader.xpc
(GitHub の appcast と更新の書庫しか取りに行かない。→ [10](10-sandbox-and-security.md#自動アップデートsparkle2026-10-10))と、
アプリに入れた XPC サービス `StackNestConnector.xpc`(この Mac の StackNest の本の API への決まった形の要求だけ。
→ [10](10-sandbox-and-security.md#stacknest-の本と通信))です。

**StackNestConnector ターゲット**(`com.apple.product-type.xpc-service`、2026-10-18): アプリの Embed XPC Services でアプリの
`Contents/XPCServices` に入る。ビルド設定は `ENABLE_APP_SANDBOX = YES`・`ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES` だけ(ファイルの
アクセスは無し)、バンドル ID はアプリのものに `.StackNestConnector` を足したもの(Debug は `com.qooProject.qooViewer.debug.StackNestConnector`)。
アプリは Info.plist の `QOOStackNestConnectorService`(`$(PRODUCT_BUNDLE_IDENTIFIER).StackNestConnector`)でサービスの名前を知る。
`StackNestConnector/Info.plist` の ATS は `NSAllowsLocalNetworking` だけ。

**Debug ビルドは保存データが別**(2026-09-13 から)。バンドルIDが違うので、サンドボックスのコンテナ
(`~/Library/Containers/com.qooProject.qooViewer.debug/`)ごと別になり、SwiftData のストア・
UserDefaults・カバー画像・キャッシュのどれも普段使いのアプリ(Release)と共有しない。
テストのホストも Debug ビルドなので、テストが動くのもこちらのコンテナ。

分けたのは、2026-09-11 に**普段使いのデータを、バージョンの違うアプリが入れ替わりに開いた**ことで
表紙の列が消えたため(→ [06](06-persistence.md#古いアプリで新しいストアを開くと列が黙って消える2026-09-11-の事故と対策))。
開発中のビルドは日に何度もスキーマが変わる。同じデータを共有していると、作りかけのビルドが実データを
移行・書き換えるうえ、その後で普段使いのアプリ(古い)を起動すると今回と同じことが起きる。

代償: Xcode から起動したアプリは空の本棚から始まる。**実データでの確認は普段使いのアプリ
(`/Applications` に入れた Release)で行う。** ストアを Debug 側へ複写しても、コレクションの
**セキュリティスコープ付きブックマークはアプリごとに発行されたもの**なので、
Debug ビルドからは解決できず、本はほぼ「場所を確定できない」になる(→ [10](10-sandbox-and-security.md))。

「Swift 5 モード + 既定隔離 MainActor」という組み合わせがこのプロジェクトの最大の落とし穴です。
Swift 6 モードのようなデータ競合の完全検査はされませんが、**隔離のミスマッチは厳しくエラーに
なります**。`Services/Archives/ArchiveReading.swift` 冒頭のコメントが正典で、`PageLoader`(actor)や
`Task.detached` から触る型・関数・static プロパティは `nonisolated` を明示しています。
Models にも `nonisolated enum` / `nonisolated struct` が多いのはそのためです
(→ [03](03-architecture.md#並行処理の規約))。

### 署名(Configurations/Shared.xcconfig)

リポジトリには `DEVELOPMENT_TEAM` を**意図的に含めていません**。特定の開発者のアカウントに
結び付いた値をコミットすると、clone した他の人が「その Team のアカウントが無い」でビルドできなく
なるためです。Team を設定しなくても「Sign to Run Locally」でビルド・実行できます。

自分のアカウントで署名したいときは、`Configurations/Local.xcconfig`(gitignore 済み)に
`DEVELOPMENT_TEAM = XXXXXXXXXX` と書きます。`Shared.xcconfig` が `#include? "Local.xcconfig"`
(無ければ黙って無視)で取り込みます。Xcode の Signing & Capabilities で Team を選ぶ方法は
`project.pbxproj` へ直接書き込まれてコミット事故につながるので使いません。

配布物は公証(notarization)していません。初回起動時の Gatekeeper の扱いは README の冒頭に
書いてあります。

### 配布物の大きさ(Configurations/Shared.xcconfig)

Release だけに 3 つ掛けています(2026-12-22)。Debug に掛けないのは、テストバンドルがテストホスト(Debug のアプリ)の
シンボルを借りてリンクするためです。

| 設定 | 効果 |
|---|---|
| `DEAD_CODE_STRIPPING = YES` | どこからも呼ばれないコードをリンク時に落とす |
| `LD_EXPORT_SYMBOLS = NO` | 外へ見せるシンボルの表を作らない(プラグインを読み込まない実行ファイルなので要らない) |
| `STRINGS_FILE_OUTPUT_ENCODING = binary` | 翻訳の表を UTF-16 のテキストではなくバイナリ plist で入れる(約 1/2。読み込みも約 1.5 倍速い) |

最適化は `-O` のままです。`-Osize` は本体の実行コードを 17% 減らしますが、1 万行のメモリ内の処理(保存データの書き込み・
付け替え・番号の振り直し)が 10〜23% 遅くなりました(計時テスト 3 回ずつの中央値。画像のデコード・一覧・書庫の読み取りはほぼ同じ)。

大きさを比べるときは `CLANG_COVERAGE_MAPPING=NO CLANG_ENABLE_CODE_COVERAGE=NO` を付けて組みます。ただの `build` は
スキームのカバレッジの計測が入り、配布物(Archive)より大きくなります。

### Info.plist(書類の型)

`CFBundleDocumentTypes` に3グループあります。

1. 書庫・PDF・EPUB(`CFBundleTypeExtensions` で列挙)
2. フォルダ(`LSItemContentTypes` = `public.folder`、`LSHandlerRank` = None)
3. 画像ファイル(`CFBundleTypeExtensions` で列挙、`LSHandlerRank` = None)

Info.plist の中のコメントに書いてある要点:

- Dock アイコンへのドロップと Finder の「このアプリケーションで開く」は、ここに宣言された型しか
  受け付けない。
- 画像の拡張子の一覧は `ArchiveReading.swift` の `imageExtensions` と**必ず一致させる**。
- 画像グループには `LSItemContentTypes` を併記しない(UTI 側が優先されて拡張子側が無視される)。
- `LSHandlerRank None` は「開けるが既定のハンドラ候補にはならない」。画像の既定アプリを
  奪わないため。

## リリース

配布物は今まで通り手元で作ります(CI の zip は配布しない)。自動アップデート(Sparkle、2026-10-10)のために、zip と一緒に
**署名した appcast.xml** をリリースへ添付します。アプリは `https://github.com/qoo-oji/qooViewer/releases/latest/download/appcast.xml`
を読むので、**appcast.xml を添付したリリースが「Latest」**でなければなりません。設計と信頼の作りは
[10「自動アップデート」](10-sandbox-and-security.md#自動アップデートsparkle2026-10-10)。

### 最初に 1 度だけ: 署名の鍵

1. Xcode で一度ビルドして Sparkle を取ってくる(道具は DerivedData の `SourcePackages/artifacts/sparkle/Sparkle/bin/`)。
2. `generate_keys --account qooProject` を実行する。秘密鍵がログインキーチェーン(サービス `https://sparkle-project.org`、
   アカウント `qooProject`)に入り、公開鍵(base64)が表示される。アカウント名を付けるのは、道具の既定の `ed25519` がこの Mac の
   すべての Sparkle アプリで共有される名前だから(`qooProject` はバンドル ID の `com.qooProject.*` に合わせた。`make-appcast.sh` の既定)。
3. 公開鍵を `qooViewer/Info.plist` の `SUPublicEDKey` に入れてコミットする(公開鍵は秘密ではない)。
4. `generate_keys --account qooProject -x <リポジトリの外のパス>` で秘密鍵の控えを書き出し、パスワード管理ソフトなど安全な場所へ移して
   元のファイルを消す。iCloud Drive と同期しているフォルダ(「デスクトップと書類」の同期が ON なら書類フォルダも)に置くと、平文の秘密鍵が
   iCloud に上がる。
   **この鍵をなくすと以後の更新を配れず、漏れると誰でも更新を偽造できます**(差し替える逃げ道を設定で閉じてあるため)。

2026-10-10 に作成済み(公開鍵は Info.plist にある)。鍵の入っていないビルドではアップデーターが起動せず、`check-release-app.sh`
(CI の Release ジョブも)が失敗します。

### 毎回(2026-10-10 に決めた手順。作業は Claude Code に任せてよい)

リリースは main から出します。作者が「vX.YY をリリースして」と頼めば、Claude Code が 1〜6 を行います。**4 の確認の返事なしに公開しない**
(公開すると、自動アップデートで利用者のアプリへそのまま届くため)。手で行うときも同じ順番です。

1. **版と変更履歴**: CHANGELOG の `## [Unreleased]` を `## [X.YY] - YYYY-MM-DD` にして空の `## [Unreleased]` を上に戻し、`MARKETING_VERSION`
   (アプリと 2 つの XPC サービスの Debug / Release、計 6 か所)を `X.YY` にする。版は小数点以下 2 桁(Sparkle の版の比べ方。→ [10](10-sandbox-and-security.md#版番号))。
   `scripts/ci/check-all.sh vX.YY` を通してコミットする。**この CHANGELOG の節がアプリの更新のウインドウのリリースノートになる**ので、ここで書き終える。
2. **ビルド**: 作者が手でしていたこと(Xcode の Archive → Organizer の「Finder で表示」→ .xcarchive の「パッケージの内容を表示」→
   `Products/Applications/qooViewer.app` をコピー → Finder の「圧縮」)と同じことをコマンドで行う。2026-10-10 に、v1.82 の配布物と
   署名の証明書・署名の要件(designated requirement)・universal・ハードンドランタイム・entitlement(Sparkle の 2 つを除いて)が一致することを確かめた。
   ```bash
   xcodebuild archive -project qooViewer.xcodeproj -scheme qooViewer -configuration Release \
     -destination 'generic/platform=macOS' -archivePath <作業場所>/qooViewer.xcarchive
   ditto -c -k --sequesterRsrc --keepParent <作業場所>/qooViewer.xcarchive/Products/Applications/qooViewer.app <作業場所>/qooViewer.zip
   ```
   署名は自動署名(`Configurations/Local.xcconfig` の Team の Apple Development)。Archive は `get-task-allow` を付けない(Build で作った .app には付く
   ので、Build の .app は配らない)。zip の名前は `qooViewer.zip`(appcast のダウンロード先がこの名前になる。今までの添付ファイルと同じ)。
3. **appcast**: `scripts/release/make-appcast.sh <作業場所>/qooViewer.zip`。次をすべて確かめてから、zip の隣に `appcast.xml` を作る:
   - `check-release-app.sh`: 署名の確かめを緩めていない・本体に通信の entitlement と ATS の例外が無い・公開鍵が入っている・universal・
     `CFBundleVersion` = 版・`StackNestConnector.xpc` の権限は App Sandbox と外への接続だけで ATS はローカルだけ、など
   - アプリの公開鍵とキーチェーンの鍵(アカウント `qooProject`)が一致する(違う鍵で署名した更新は、利用者のアプリが受け付けない)
   - CHANGELOG の `## [X.YY]` をリリースノートとして埋め込み、`generate_appcast` が書庫と appcast の両方に署名する
   - 出来た appcast の署名と書庫の署名を、**配る .app の公開鍵で** CryptoKit で確かめ直す(`verify-update-signatures.swift`)
   - appcast の `<sparkle:bundleIdentifier>` が配る .app のバンドル ID と一致する(アプリは `SURequireFeedBundleIdentifier` で、合わない appcast を受け付けない。Sparkle 2.11)

   初回はキーチェーンへのアクセスを尋ねるダイアログが出る(`generate_appcast` / `generate_keys` / `sign_update` ごと)。「常に許可」なら次からは出ない
   (DerivedData を消すと道具の場所が変わり、また尋ねられる)。
4. **作者の確認**: 版・リリースノート(CHANGELOG の節)・zip の大きさと SHA-256・検査の結果を見せ、「公開して」の返事を待つ。
5. **公開**: コミットを push してから、リリースを作って 2 つを添付する。題は「qooViewer vX.YY」、本文は CHANGELOG の `## [X.YY]` の節
   (見出しの行を除いた中身。今までの作者のやり方と同じ)、タグはリリースと一緒に main の先頭に作る。
   ```bash
   gh release create vX.YY --target main --title "qooViewer vX.YY" --notes-file <節を書き出したファイル> --latest \
     <作業場所>/qooViewer.zip <作業場所>/appcast.xml
   ```
   **appcast.xml を添付したリリースが「Latest」**でなければならない(アプリは `releases/latest/download/appcast.xml` を読む)。
   プレリリースは Latest にならないので配信されない(試しに配るときに使える)。
6. **公開後の確かめ**: `scripts/release/verify-published.sh vX.YY <作業場所>/qooViewer.zip`。利用者のアプリと同じ URL から appcast と zip を取り直し、
   版・ダウンロード先・署名(Info.plist の公開鍵で)・手元の zip と同じバイト列であることを確かめる。

してはいけないこと:

- **添付した後に zip だけを差し替えない。** 署名は zip のバイト列に付くので、差し替えたら 3 からやり直して appcast.xml も上げ直す。
- **appcast.xml を手で直さない。** 署名が合わなくなり、利用者のアプリは「The update feed is improperly signed」で受け付けない。
- appcast.xml の無いリリースを Latest にしない。その間は誰にも更新が届かず、自動の確認ではエラーも出ない(手動の確認だけがエラーを出す)。
- GitHub のリリースの本文を後で直しても、アプリに出るリリースノート(appcast に埋め込んだもの)は変わらない。

Sparkle を組み込む前の版(1.82 まで)にはアップデーターが無いので、最初の Sparkle 入りの版だけは手で入れてもらう必要があります。

## ローカライズ

- 文字列は `Resources/Localizable.xcstrings`(String Catalog)。英語がベースで、日本語訳を持つ。
- 表示言語(`AppPreferences.displayLanguage`)は **OS のロケールと独立**に選べる。SwiftUI の
  `Text` は各ウインドウの**内容ビュー**に付けた `.environment(\.locale, ...)` で切り替わる
  (Scene に付けても中身に届かない)。
- コードで組み立てる文字列は必ず `locale.text("key", 引数…)`(`Models/AppLanguage.swift` の
  拡張)を使う。Foundation の `String(localized:locale:)` は**翻訳の選択には関わらず**書式にしか
  効かない(この取り違えが監査で見つかり、全箇所を置き換えた経緯がある)。
- ロケールの取り方は3通り: View の中は `@Environment(\.locale)`、ViewModel は
  `preferences.effectiveLocale`、nonisolated なサービス層や環境設定を作る前のコードは
  `AppLanguage.currentLocale`(UserDefaults を直接読む)。
- ウインドウのタイトルは `Window(locale.text("…"), id:)` のように **String で渡す**。
  `Window("key", id:)` だと OS の言語で解決されてしまう。
- メニューバーと OS のダイアログは実行中に切り替えられない。選んだ言語をアプリ自身の
  `AppleLanguages` に書いて、**次回起動から**揃える(`AppLanguage.applyAppleLanguagesOverride`)。
  **メニューバーの文言をコードで組み立てるときは、表示言語ではなく `AppLanguage.menuBarLocale`(起動時の言語)を渡す**
  (既定のコレクショングループの名前・「N 項目の名前を変更…」・取り消しの題など)。`LocalizedStringKey` の項目は起動時の言語のままなので、
  一部だけ表示言語で引くと、実行中に切り替えた直後に「Rename」「Add to Collection」だけ英語になって混ざった(2026-10-04 の監査 M-7、実測)。
  ウインドウの中は今までどおり表示言語に従わせる(`NSWindow` を直に作る実寸ウインドウの題も、表示言語の変化で付け直す)。
  「システムに従う」へ戻したときは、自分が書いた印(`overrideMarkerKey`)があるときだけ消す
  (ユーザーがシステム設定でアプリごとの言語を指定している場合を壊さないため)。
- Xcode でビルドすると `Localizable.xcstrings` にキーの追加・並び替えの差分が出ます。
  **戻さずにそのままコミットします**(戻すと次のビルドでまた出る)。
- 2文以上の説明文(ホバーの吹き出し)は、**日本語訳にだけ**文の切れ目(「。」の後ろ)で改行を
  入れてあります。macOS のテキスト描画は日本語を単語の途中でも折り返すため。読点では
  改行しません(`Views/Settings/SettingsControls.swift` 冒頭参照)。
- 拡張子(CBZ/ZIP など)や固有名詞は翻訳対象にせず `Text(verbatim:)` で出します。

## 運用の約束(CLAUDE.md とスキルの要約)

- **README.md / MANUAL.md / CHANGELOG.md は、その変更について明示的に指示されたときだけ更新する。
  `git commit` とリリースタグ(`vX.YY`)も同様。**
- CHANGELOG は Keep a Changelog 形式・日本語・**ユーザーから見える影響だけ**(実装の詳細は書かない)。
  `[Unreleased]` を先頭に置く。
- コミットメッセージは英語で簡潔に。1 行目は要約、空行を 1 つ挟んで変更点の箇条書き。
- `MARKETING_VERSION` と CHANGELOG の見出しは独立に管理されている(常に同期しているとは限らない)。
  タグは `vX.YY`、CHANGELOG の見出しは `[X.YY]`。
- 既存のコメントを消さない。変更したら更新する。
- すりガラスの面に UI を足したら、文字の輪郭の扱いをその変更の中で決める(→ [09](09-ui-and-windows.md))。
- SwiftUI/AppKit 自体の不具合と疑ったら、試行錯誤の前に検索する。

## CLAUDE.md との関係

CLAUDE.md は AI アシスタント向けの入口で、どの場面でどのスキルを使うかの表と、要点だけを持ちます。作業の手順は
`.claude/skills/`、領域ごとの細かい決まりは `.claude/rules/`、その理由と経緯は `.claude/notes/` にあります。設計上の判断を変えたときは、該当する
`.claude/rules/` とこの `docs/` の両方を更新してください
(どちらも README/MANUAL/CHANGELOG の「勝手に更新しない」規則の対象外です)。
