# 動画の絵を、入っているデコーダ(QLVideo)で直接作ってから QuickLook へ回す

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | QLVideo(Media Extensions)と QLMedia(QuickLook 拡張)のどちらでも動画の絵が出る。両方あれば QLVideo を先に使う(依頼者 2026-12-31) |
| R2 | 順番だけで決める: 直接作る → QuickLook → `hev1` の再タグ付け。どれが入っているかを調べる処理・設定・分岐は足さない |
| R3 | 公開 API だけを使う(`MTRegisterProfessionalVideoWorkflowFormatReaders`・`VTRegisterProfessionalVideoWorkflowVideoDecoders`・`AVAssetImageGenerator`)。QuickLook の非公開の指定 `thirdPartyVideoDecodersAllowed` は使わない |
| R5 | 中身と拡張子が食い違う動画(`.mp4` を名乗る mkv など)も、QLVideo だけの機で絵を出す。利用者は拡張子の正しさを確かめない(依頼者 2026-12-31) |
| R4 | 外の部品をアプリに入れない。どちらも入っていない機・macOS 15 でも今と同じに動く |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | QLVideo だけの機では mkv などは種類のアイコン | QLVideo で中の絵を出す。両方あれば QLVideo、QLMedia だけなら今どおり QLMedia、どちらも無ければアイコン | 画面・作り直せるデータ | ファイルブラウザのアイコン表示、ホームのインスペクタ、よく使う項目の動画を先に作る処理 | docs/15-file-browser.md:1777・1956・1995・2219、docs/12-verification-and-debugging.md:382〜388、MANUAL.md:1153・2527 |
| 2 | mp4・mov などは QuickLook が作る。QLMedia の入った機では QLMedia の選んだ場面を縮め直した絵 | macOS のデコーダで直接作る。埋め込みのカバー画像があればそれ(そのままの縦横比)、無ければ 10 秒と尺の半分の早いほうの場面。macOS 標準の絵と同じ決め方なので、拡張の無い機では絵が変わらない。QLMedia の入った機では場面が変わることがある | 画面・作り直せるデータ | 番号 1 と同じ | docs/15-file-browser.md:1956〜1967・2175、MANUAL.md:1153 |
| 3 | 作成済みの絵はディスクキャッシュから出る | 作り方の世代を `video:2` から `video:3` に上げる。動画の絵だけ 1 度作り直す(古い絵は当たらなくなり、刈り込みで消える。本・画像の絵は作り直さない) | 作り直せるデータ | 番号 1 と同じ | docs/15-file-browser.md:1990、.claude/rules/auto-rename.md:33 |
| 4 | 応答しないファイルに待つ上限は、縦横を読む前段(30 秒が最大 2 回)のほかに、作り方ごとに 8 秒が 2 回 | 作り方ごとの 8 秒が 3 回になり、その前に実体を見る読み取りの見切り(30 秒)が 1 回増える。作れない形式は待たずに次へ進む | 画面 | 番号 1 と同じ | docs/15-file-browser.md:1957〜1964・1980 |
| 5 | コードの量 | アプリ +77 行(+93/-16)・新しいファイル 1・新しい型 3・関数 +5(実績。見込みは +95 行) | 無し | 無し | 無し |
| 6 | `hev1` の HEVC は尺の 10%(最大 120 秒)の場面 | ほかの動画と同じ、10 秒と尺の半分の早いほうの場面 | 画面・作り直せるデータ | 番号 1 と同じ | docs/15-file-browser.md:1962 |
| 8 | 環境設定「動画のサムネイルを生成」の説明が、Quick Look だけで作ると書いている | 「Quick Look で」を消し、mkv などには「それを読めるほかのアプリの機能拡張(メディア機能拡張や Quick Look 機能拡張)」が要ると書く | 画面 | 環境設定 ▸ ファイルブラウザ | MANUAL.md:2527 |
| 7 | 中身と拡張子が食い違う動画は QLMedia があるときだけ絵が出る | QLVideo だけでも出す。ファイルの名前・中身には触らず、qooViewer が読んで本当の形式を伝えながらデコーダへ渡す | 画面・作り直せるデータ | 番号 1 と同じ | docs/15-file-browser.md:1959、MANUAL.md:1153 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| `makeThumbnail` | `AssetVideoThumbnailLoader.makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage?`(今の `VideoThumbnailLoading` を満たす 1 つ。口は増えない) | 無し(`AVAssetImageGenerator`・`commonIdentifierArtwork` を qooViewer/ で探して 0 件)。待つ上限は `FileSystem.withDeadline`、許可は `FileSystem.frameworkURL`、カバー画像の縮小は `ImageDecoder.decode(_:maxPixelSize:)` |
| `pictureTime` | `VideoThumbnailer.pictureTime(duration: CMTime) -> CMTime`(10 秒と尺の半分の早いほう。尺が分からなければ 0) | `RetaggedHEVCThumbnailLoader.makeThumbnail` の中の開始位置の計算(RetaggedHEVCThumbnailLoader.swift:69〜79)を移し、両方で使う |
| `resourceLoader` | `MislabeledVideoSource.resourceLoader(_:shouldWaitForLoadingOfRequestedResource:) -> Bool`(AVFoundation の `AVAssetResourceLoaderDelegate`。機能から直接は呼ばない) | 無し(`AVAssetResourceLoader` を qooViewer/ で探して 0 件)。読むのは `FileSystem.openForReading`、形式は今の `MediaContainer.contentTypeToDeclare(forFileNamed:)`(QuickLook へ宣言する型と同じ) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| A | 絵の作り方の順。どの形式も QuickLook が先 | macOS で読めない形式だけ直接作るを先にする・どの形式も直接作るを先にする | 1・0 | どの形式も直接作るを先にする | 2 |
| B | 採る場面の決め方。QuickLook は 10 秒と尺の半分の早いほう、`hev1` は尺の 10% | どれも尺の 10%(拡張の無い機の mp4 と、直接作るの全部が変わる)・どれも 10 秒と尺の半分の早いほう | 2・1 | どれも 10 秒と尺の半分の早いほう | 6 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | makeThumbnail(for:maxPixelSize:) | `FileSystem.withDeadline`・`FileSystem.frameworkURL`・`FileSystem.read(at:)`・`MediaContainerSniffer.sniff`・`MediaContainer.contentTypeToDeclare`・`ImageDecoder.decode(_:maxPixelSize:)` を使う。作る処理は無し(Services/ を `AVAssetImageGenerator` で探して 0 件) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | resourceLoader(_:shouldWaitForLoadingOfRequestedResource:) | `FileSystem.openForReading` の読み手 |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | (ファイルの先頭) | import だけ |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | registersMediaExtensions | 無し(登録の公開 API。プロセスで 1 度) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | url | 同じ目的の処理は `VideoDimensionReader.probe` の MIME 型の宣言(実体が mp4 のときだけ効く)。Media Extensions の形式には効かないと実測したので使えない(表 7) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | init | 無し(値を持つだけ) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | file | `ReadableFile` |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | contentType | 無し(値) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | queue | 無し(AVFoundation が受け手に求める実行先。読むのは `FileSystem.submit`) |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | value | 無し(Sendable でない値を渡す箱) |
| qooViewer/Services/FileBrowserThumbnails/BookThumbnailer.swift | Kind | コメントだけ |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserVideoThumbnailWarmer.swift | (ファイルの先頭) | コメントだけ |
| qooViewer/Services/FileBrowserThumbnails/MediaContainerSniffer.swift | contentTypeToDeclare(forFileNamed:) | コメントだけ |
| qooViewer/Services/FileSystem/FileAccess.swift | isDataless(_:) | コメントだけ |
| qooViewer/ViewModels/AppPreferences.swift | fileBrowserVideoThumbnailsEnabled | コメントだけ |
| qooViewer/Views/FileBrowserSettingsView.swift | body | 説明の文だけ |
| qooViewer/Resources/Localizable.xcstrings | (文言) | 説明の文だけ |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | chunkBytes | 無し(定数) |
| qooViewer/Services/FileBrowserThumbnails/RetaggedHEVCThumbnailLoader.swift | seekFraction | 消す(`pictureTime` へ) |
| qooViewer/Services/FileBrowserThumbnails/RetaggedHEVCThumbnailLoader.swift | seekCapSeconds | 消す(`pictureTime` へ) |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | (ファイルの先頭) | import だけ |
| qooViewer/Services/FileBrowserThumbnails/AssetVideoThumbnailLoader.swift | respond(to:) | 無し(AVFoundation の頼みへ少しずつ返す処理。Services/ を `dataRequest` で探して 0 件) |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | init() | 並びの先頭に 1 つ足す |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | pictureTime(duration:) | `RetaggedHEVCThumbnailLoader` の計算を移す |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | cacheVariant | 値だけ変える |
| qooViewer/Services/FileBrowserThumbnails/RetaggedHEVCThumbnailLoader.swift | makeThumbnail(for:maxPixelSize:) | 移した `pictureTime` を使う。`seekFraction`・`seekCapSeconds` は消す |
| qooViewerTests/FileBrowser/FileBrowserVideoThumbnailTests.swift | 既定の並びの期待値と、直接作る絵のテスト | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 1・A | compositeOrder(既定の並びが 直接 → QuickLook → 再タグ付け の 3 つ。期待値を 2 から 3 に変える) | CI |
| 2・`makeThumbnail` | assetLoaderKeepsDisplayAspect(合成の mp4: 横長・縦長・画素が正方形でないもの・3 秒の短いものの縦横比と向き) | CI |
| 2・6・`pictureTime`・B | pictureTimeMatchesTheSystem(1・3・8・20・300 秒と、尺が分からないとき) | CI |
| 2 | (テストなし。拡張の無い状態で、カバー画像あり・なしの mp4 の絵を前後で比べる) | 実機(拡張を外した状態が要る。声をかける) |
| 2 | assetLoaderPrefersEmbeddedArtwork(カバー画像を埋めた mp4 はその画像) | CI |
| 7・`resourceLoader` | mislabeledVideoIsReadAsItsRealFormat(`.mkv` を名乗る mp4) | CI(QLVideo が要る `.mp4` を名乗る mkv は番号 1 の実機の行で確かめる) |
| 1 | (テストなし。QLVideo だけ・QLMedia だけ・両方・どちらも無しの 4 通りで、サンドボックスの中の実物の作り方に mkv 4 本と `.mp4` を名乗る mkv を読ませる) | 実機(2026-12-31 に済み。CI に拡張が無い) |
| 8 | (テストなし。文言だけ。翻訳の有無は check-all.sh) | CI |
| 3 | videoKeyCarriesTheVariant(今あるテスト。鍵に世代が入る) | CI |
| 4 | compositeOrder(できなければ次へ進む) | CI |
| 5 | make-plan.py --count(自動のテストではなく、実装の後の数え) | 手元 |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | Finder は両方入っていると QLMedia を使い、正方形に伸びる | 2026-12-31 の実測: QuickLook 経由の 10 本とも 512×512。qooViewer から順番は変えられない |
| 見送り | `hev1` の HEVC は QLVideo 3.14 があっても直接は作れず、今の再タグ付けを残す | 実測: 合成した `hev1` の mp4 で -11869 |
| 根拠を求められた判断 | Apple のヘッダは、この登録を映像制作アプリ向けとし、通信が中心のアプリには勧めていない | qooViewer が読むのは利用者のファイルで、復号は拡張の別プロセスで動く。依頼者に伝えて合意(2026-12-31) |
| 根拠を求められた判断 | 食い違う動画はリソースローダーで渡す | 実測(2026-12-31): MIME 型 5 種の宣言と記号リンクは失敗、ハードリンクは成功するが利用者のフォルダに名前を作る。リソースローダーは成功 |
| 根拠を求められた判断 | 拡張の組み合わせ(表 6 の実機の行)に自動のテストが無い | 他社の拡張の有無に左右され、CI に入れられない |
| 根拠を求められた判断 | 「macOS 標準の絵と同じ決め方」 | 2026-12-31 の実測(macOS 27.3.1、QLMedia を外した状態): 尺 1〜60 秒・キーフレーム間隔 1〜7 秒の 13 通りで場面が一致。60 秒より長い 300 秒も 10 秒で一致。カバー画像を埋めた mp4 は標準もその画像(200×300)を返した |
| 先送り | H.264 以外(VP9・AV1・wmv など)と macOS 15 + QLVideo 3.09 は未実測 | 手元の合成は H.264 だけ。3.09 は macOS 15 で動く最後の版 |
