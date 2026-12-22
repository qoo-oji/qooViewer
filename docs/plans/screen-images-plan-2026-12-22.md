# 画面に出す絵を作る入口を 1 つにする 計画(2026-12-22)

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 画面に出す絵は `PagePixelBuffer` として作る。`PagePixelBuffer` へ描き写すとき(`init(rendering:)`・`ImageDecoder.decodePixels`)に、カラーは必ず画面の色空間へ合わせる。呼ぶ側は画面を渡さず、選ばない(渡し忘れが起きない形) |
| R2 | 保存する・書き出す・計算に使う絵は `ImageDecoder.decode`(`CGImage`、元の色のまま)で作る。コレクションの表紙(消えると作り直せないことがある)を画面の色で保存しない |
| R3 | どの画面かは `ScreenColorSpace` が 1 か所で答える。ビューアから `PageLoader` まで渡していた引数(同じブランチの未コミットの変更)は消す |
| R4 | 4096px を超える拡大用と原寸大のページも、ほかのページと同じ作り方(`madePixels`)で作る。ページをめくるときの復号の枠(同時 2 件)には、今と同じく並ばせない |
| R5 | 同じ描き直し(白地の sRGB へ、決めた大きさで)と、同じ画素数の上限の確認を 1 つずつにする |
| R6 | 理由があって `CGImage` を直接扱う所は変えない(書き出しの元の画素・画像の検査・補正の分析・見開きの結合・拡大鏡のレンズ)。割り当ては screen-images-functions-2026-12-22.md |
| R7 | 速さは後退させない。量の見込みは差分 400 行前後、触る関数は約 40。段は分けず 1 回で行い、コミットは「入口」と「呼び出し元」の 2 つに分ける |
| R8 | 絵を頼んで出す側の重複をまとめる: QuickLook に絵を頼む手順(2 つ)、表紙を持って出す手順(3 つ)、サムネイルの解像度の式(2 つ)。それぞれ別の理由がある所は分けたままにし、理由を割り当て表に書く |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| V1 | コードの量(コメント・空行を除くアプリの Swift) | main より 111 行減った(このブランチの前のコミットからは 97 行。`--count`) | 無し | 無し | 無し |
| V2 | 4096px を超えるページをピンチで拡大する・原寸大で開くと、1 枚ごとに CoreAnimation が複製を作って色を変換する(8000px の 2 枚で 1386MB、消した後も 703MB。メインの描画の送り出し 98ms) | 複製が作られない(同じ条件で 361MB・19MB・3ms)。画面に届く色は同じ | 画面 | ビューアのピンチ拡大、原寸大のウインドウ | docs/05 41〜61 行、docs/13 248 行(見送りの記録)、.claude/rules/efficiency-rules.md 37〜38 行(「CGImage のまま」の決まりを書き換える) |
| V3 | サムネイル・表紙・札・ホバーのプレビューも、画面に出すと複製が作られる(512px の 40 枚で 86MB、1536px の 12 枚で 296MB) | 複製が作られない(同じ条件で 45MB・93MB)。画面に届く色は同じ | 画面 | ページ一覧、進捗バー、ホバーのプレビュー、コレクションの札と表紙、スマートライブラリ、ファイルブラウザ、インスペクタ、表紙の編集、書き出しの表紙のプレビュー | docs/05 41〜61 行、docs/14 186 行 |
| V4 | ページのサムネイルのディスクの控え(既定は OFF)は、元の画像の色空間の PNG | 作ったときの画面の色空間の PNG(前に作った控えもそのまま使える)。sRGB より色の狭い画面で作った控えは、別の画面で出しても、キャッシュを消すまで狭いまま。今の画面(sRGB とほぼ同じ広さ)では、4096 色を往復させて差 0 | 作り直せるデータ | ページ一覧、進捗バー、サイドパネル(sRGB より狭い画面を使ったときだけ) | docs/05 106〜121 行 |
| V5 | CoreAnimation が画面ごとに変換するので、どの画面でも同じ手間 | 絵を作るときに手前にあるウインドウの画面に合わせる。色の違う画面を 2 つ使うと、別の画面に出た絵は main と同じく CoreAnimation が変換する(複製が作られる)。sRGB より色の狭い画面に合わせた絵は、別の画面に出しても、作り直すまで狭いまま(本のページは本を開き直すまで、表紙・札はメモリから外れるまで) | 画面 | 色の違う画面を 2 つ使うとき | docs/05 58〜59 行(「次に本を開くまで」を書き換える) |
| V6 | インスペクタの QuickLook の絵は、すぐ別の項目を選び直しても、前の項目の絵作りが最後まで走ることがある(動画のほうは 2026-09-15 に直したが、写しのこちらには入っていない) | 選び直したら前の絵作りを始めない・止める | 画面(見た目は同じ) | ホームのインスペクタ | 無し |
| V7 | ライブラリの表紙の切り方(比・残す位置・余白)を変えると、読み直してから絵が変わる | 持っている絵をその場で切り直すので、すぐ変わる | 画面 | コレクションの中の一覧、札の中の小さい表紙、「本を追加」のパネル | 無し |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| current | `ScreenColorSpace`(nonisolated enum)の `static var current: CGColorSpace?`。手前のウインドウがある画面の色空間。どのスレッドからも読める。`follow` を呼ぶまでは nil(元の色のまま) | 無し(Services/ の PagePixelBuffer・ImageDecoder・PageLoader・RuntimeEnvironment を見た。画面の色空間を読む所は ContentView.swift 1389 行の引数だけで、これを移す) |
| follow | `ScreenColorSpace` の `@MainActor static func follow()`。起動時に 1 回(QooViewerApp.swift 973 行の、テストでは通らない既存の囲みの中)。画面・手前のウインドウが変わった知らせのたびに `current` を読み直す | 移す: ContentView.swift 1389 行の `hostWindow?.screen ?? NSScreen.main`。共通部品 `NotificationCenter.onMain` を使う |
| matchScreen | `PagePixelBuffer` の `private static func matchScreen(_:bitmapInfo:from:to:) -> Bool`。呼ぶのは `init(width:height:grayscale:colorSpace:display:draw:)` だけ(`display` の既定は `ScreenColorSpace.current`。保存する絵は nil) | 今の `storageColorSpace`(PagePixelBuffer.swift 235 行)。`init(rendering:display:)` と `decodePixels` の `display` は消す |
| decodePixels | `ImageDecoder` の `static func decodePixels(source: CGImageSource, maxPixelSize: CGFloat, orientationOverride: Int? = nil) -> PagePixelBuffer?`。バイト列を取る今の口は、源を作ってこれを呼ぶ。大きさの丸め(`max(1, 四捨五入)`)は `decode(source:)` と同じ | 移す: `decodePixels(_:maxPixelSize:orientationOverride:)`(ImageDecoder.swift 121 行)の中身 |
| image | `PageLoader` の `func image(at index: Int, maxPixelSize: CGFloat) async -> CGImage?`。元の色のまま(保存・書き出し用)。覚えない | 移す: `fullResolutionImage(at:)`(PageLoader.swift 1376 行)。大きさを引数にして名前を変える |
| flattened | `ImageDecoder` の `static func flattened(_ image: CGImage, width: Int, height: Int) -> CGImage?`。白地の sRGB へ、決めた大きさで描く | 移す: `FileBrowserThumbnailProvider.jpegData`(823 行)・`VideoThumbnailAspect.corrected`(VideoDimensionReader.swift 124 行)・`RetaggedHEVCThumbnailLoader.downscale`(200 行)の同じ描き直し |
| generate | `QuickLookThumbnail`(nonisolated enum)の `@concurrent static func generate(for url: URL, size: CGSize, types: QLThumbnailGenerator.Request.RepresentationTypes, contentType: UTType? = nil) async -> (image: CGImage, isIcon: Bool)?`。完了・期限・取り消しのうち最初の 1 つで戻る。期限は共通部品 `FileSystem.withDeadline`(終われば期限も止まる。期限が来ると中の仕事へ取り消しが伝わり、QuickLook への頼みを取り消す) | 移す: `QuickLookVideoThumbnailLoader.makeThumbnail`(VideoThumbnailer.swift 81 行)の頼む部分と `FirstResult`(125 行)。`HomeInspectorQuickLook.image`(HomeInspectorInfo.swift 432 行)の `Once`・`RequestBox` と、2 つの手書きの期限(`Task.sleep`・`DispatchQueue.asyncAfter`)は消す |
| shown | `HeldCover`(`@MainActor @Observable final class`。セルが `@State` に持つ)の `func shown(_ key: String, tier: CGFloat, peek: () -> CGImage?) -> CGImage?`。持っている絵、無ければメモリから 1 度だけ引いた絵(切る前)。控えは観測の対象から外す(body の中で書き換えても描き直しを起こさない) | 移す: `CollectionCoverThumbnail.displayedImage`(96 行)と `SmartBookThumbnail.displayedImage`(SmartLibraryPane.swift 2162 行)の `FirstFrameImage` |
| load | `HeldCover` の `func load(_ key: String, tier: CGFloat, onRetained: (CGImage) -> Void, read: () async -> CGImage?) async -> Bool`。同じ絵で段が下がるだけなら読まない。前の絵は新しい絵が届くまで放さない。読めなかったときだけ false。取り消しは何も変えず true(前の絵を出し続ける) | 移す: `CollectionCoverThumbnail.loadImage`(181 行)と `SmartBookThumbnail.load`(SmartLibraryPane.swift 2248 行)の同じ判断 |
| discard | `HeldCover` の `func discard()`。持っている絵を捨てる。ライブラリの表紙だけが使う(抽出のやり直し中と、読めなかったとき。スマートライブラリは前の絵のまま ―― どちらも今と同じ) | 移す: `CollectionCoverThumbnail.loadImage`(181 行)の `image = nil` |
| cropped | `HeldCover` の `func cropped(_ image: CGImage, to aspect: CGFloat, anchor: CoverCropAnchor) -> CGImage`。同じ切り方なら同じ物を返す | 移す: `SmartBookThumbnail.CropCache`(SmartLibraryPane.swift 2081 行)。切る計算は共通部品 `CoverImageResolver.cropped` |
| pixelSize | `PageThumbnailImage` の `static func pixelSize(forCellHeight: CGFloat, scale: CGFloat = 画面の倍率) -> CGFloat` | 移す: `ThumbnailGridView.gridThumbnailPixelSize`(58 行)と `ProgressBarView.thumbnailPixelSize`(334 行)の同じ式 |
| madePixels | `PageLoader` の `private func madePixels(for source: PageSource, maxPixelSize: CGFloat, prefetched: Data? = nil, rotation: Int?) async -> PagePixelBuffer?`。取り寄せの順番待ちと復号の枠を除いた、絵を作る部分だけ | 移す: `decodedPixels`(PageLoader.swift 1675 行)の枠を取った後の部分。`decodedPixels`・`highResolutionImage`・`actualSizeImage` が使う |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 画面に出す絵を作る | `PagePixelBuffer` で画面に合わせる(本のページ)・`PagePixelBuffer` で元の色(サムネイル、ファイルブラウザ)・`CGImage` のまま(拡大用、原寸大、札、表紙、QuickLook、書き出しのプレビュー)の 3 種類 | `PagePixelBuffer` へ描き写すときに必ず合わせる・画面を引数で渡す・出す画面の側で変換する | 0・9・12 | `PagePixelBuffer` へ描き写すときに必ず合わせる | V2・V3・V5 |
| 保存する絵を作る | `decode` で元の色(ファイルブラウザ、取り込んだ表紙)・サムネイルの経路(コレクションの表紙 ―― `CoverImageResolver` 267 行)の 2 種類 | `decode` に揃える・サムネイルの経路に「保存用」の印を足す | 0・1 | `decode` に揃える | 無し(2026-12-22 に 8 種類の画像 ―― カラー・P3・透明つき・白黒・CMYK・16bit ―― で、保存する JPEG の画素が同じことを確かめた) |
| ページのサムネイルのディスクの控え | 出した絵をそのまま書く(`thumbnail` 644 行、下調べ 1198 行) | 出した絵をそのまま書く・控えのためだけに元の色でもう 1 枚作る | 1・2 | 出した絵をそのまま書く | V4 |
| 札と表紙のメモリのキャッシュ | 復号した `CGImage` を持ち、同じ物を返し続ける(札を切り分けた絵の控え `SliceCache` が同じ物かどうかで見分け、点滅を防いでいる) | 画面に合わせた絵の `CGImage` を持つ・`PagePixelBuffer` を持って出すたびに `CGImage` を作る | 0・1 | 画面に合わせた絵の `CGImage` を持つ | 無し |
| 白地の sRGB への描き直し | 同じ 8 行前後が 3 か所 | 1 つの関数・今のまま | 0・2 | 1 つの関数 | 無し(動画の絵の透明は、このあと必ず白地の JPEG にするので結果は同じ。HEVC の寸法は今の四捨五入のまま渡す) |
| 書き直す前の画素数の確認 | `OrientationBaking.hasAcceptablePixelCount` と `PDFImageExtractor.jpegMatchingPageAppearance` に同じ条件(1 辺 65535・4 億画素・寸法が読めなければ断る) | `OrientationBaking` の 1 つ・`ImageDecoder` のものも含めて 1 つ・今のまま | 0・1・1 | `OrientationBaking` の 1 つ | 無し(`ImageDecoder` のものは、寸法が読めない画像を ImageIO に任せて通す理由があるので分けたまま) |
| QuickLook に絵を頼む | 動画の絵とインスペクタで、期限・取り消し・1 度だけ戻す箱を別々に持つ。直しが片方にしか入っていない | 動画の側の形で 1 つ・今のまま | 1・2 | 動画の側の形で 1 つ | V6 |
| 表紙を持って出す | ライブラリの表紙とスマートライブラリの表紙が、最初のフレーム・段・出どころの鍵の同じ判断を別々に持つ。表紙の編集も、頼む・取り消しを見る・持つ、の手順が同じで、描くたびに切り直す | `HeldCover` 1 つ・切る控えだけ 1 つ・今のまま | 1・2・3 | `HeldCover` 1 つ | V7(スピナーを出すまでの待ちと「作れなかった」の印は、使う側に残す) |
| サムネイルの解像度の式 | 同じ 3 行がページ一覧と進捗バーに 1 つずつ | 1 つの関数・今のまま | 0・1 | 1 つの関数 | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/ScreenColorSpace.swift | (ファイルの先頭) | 表 3 |
| qooViewer/Services/ScreenColorSpace.swift | current | 表 3 |
| qooViewer/Services/ScreenColorSpace.swift | follow | 表 3 |
| qooViewer/App/QooViewerApp.swift | applicationWillFinishLaunching | `ScreenColorSpace.follow` を呼ぶ |
| qooViewer/Services/PagePixelBuffer.swift | init | 引数 `display` を消す |
| qooViewer/Services/PagePixelBuffer.swift | storageColorSpace | コメントだけ |
| qooViewer/Services/PagePixelBuffer.swift | matchScreen | 表 3 |
| qooViewer/Services/PagePixelBuffer.swift | (ファイルの先頭) | `import Accelerate` |
| qooViewer/Services/ImageDecoder.swift | decodePixels | 表 3 |
| qooViewer/Services/ImageDecoder.swift | flattened | 表 3 |
| qooViewer/Services/PageLoader.swift | (ファイルの先頭) | `displayColorSpace` を消す |
| qooViewer/Services/PageLoader.swift | init | 引数 `displayColorSpace` を消す |
| qooViewer/Services/PageLoader.swift | image | 表 3 |
| qooViewer/Services/PageLoader.swift | decodedPixels | 作る中身は `madePixels`。サムネイルの大きさでも画面に合わせる |
| qooViewer/Services/PageLoader.swift | renderBuffer | 引数 `display` を消す |
| qooViewer/Services/PageLoader.swift | thumbnail | `ThumbnailDiskCache.thumbnail` が `PagePixelBuffer` を返すので、描き写しを消す |
| qooViewer/Services/PageLoader.swift | madePixels | 表 3 |
| qooViewer/Services/PageLoader.swift | actualSizeImage | `madePixels` を使う |
| qooViewer/Services/PageLoader.swift | highResolutionImage | `madePixels` を使う |
| qooViewer/Services/ThumbnailDiskCache.swift | thumbnail | `decodePixels(source:)` を使う(素の ImageIO をやめ、画素数の上限も掛かる) |
| qooViewer/Services/CollectionCoverStore.swift | image | 大きさを省いたときの素の ImageIO をやめ、既定の大きさを `ImageDecoder.pageMaxPixelSize` にする(省くのはテストだけで、保存してあるのは 768px なので結果は同じ。テストは直さない) |
| qooViewer/Services/CollectionCoverStore.swift | cachedImage | `decodePixels(source:)` を使う |
| qooViewer/Services/CollectionTileImageStore.swift | decode | `decodePixels(source:)` を使う |
| qooViewer/Services/CoverImageResolver.swift | coverImage | `PageLoader.image` を使う |
| qooViewer/ViewModels/CoverOverrideController.swift | coverPreviewImage | `PagePixelBuffer(rendering:)` を使う(メインの外で) |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | image | `PagePixelBuffer(rendering:)` を使う(メインの外で) |
| qooViewer/Services/FileBrowserThumbnails/FileBrowserThumbnailProvider.swift | jpegData | `flattened` を使う |
| qooViewer/Services/FileBrowserThumbnails/VideoDimensionReader.swift | corrected | `flattened` を使う |
| qooViewer/Services/FileBrowserThumbnails/RetaggedHEVCThumbnailLoader.swift | downscale | `flattened` を使う |
| qooViewer/Services/OrientationBaking.swift | hasAcceptablePixelCount | `private` を外す |
| qooViewer/Services/PDFImageExtractor.swift | jpegMatchingPageAppearance | `OrientationBaking.hasAcceptablePixelCount` を使う |
| qooViewer/ViewModels/ViewerViewModel.swift | init | 引数 `displayColorSpace` を消す |
| qooViewer/ViewModels/ViewerViewModel.swift | fullResolutionImage | `PageLoader.image` を使う |
| qooViewer/Views/ContentView.swift | makeViewerModel | 引数 `displayColorSpace` を消す |
| qooViewerTests/ScreenImageTests.swift | 新しいテスト | テスト |
| qooViewerTests/PagePixelBufferTests.swift | `display` を渡す形はそのまま | テスト |
| qooViewerTests/DiskCacheTests.swift | `aStoredThumbnailComesBack`(戻り値の型) | テスト |
| qooViewer/Services/ImageDecoder.swift | decode | ファイルから読む口が、源から読む口を使う(呼び出し元が 1 つだけの口を残さない) |
| qooViewer/Services/PDFExporter.swift | (コメント) | 古くなる名前を直す |
| qooViewer/Services/QuickLookThumbnail.swift | (ファイルの先頭) | 表 3 |
| qooViewer/Services/QuickLookThumbnail.swift | generate | 表 3 |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | makeThumbnail | `QuickLookThumbnail.generate` を使う |
| qooViewer/Views/Welcome/HeldCover.swift | (ファイルの先頭) | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | shown | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | load | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | cropped | 表 3 |
| qooViewer/Views/Welcome/HeldCover.swift | discard | 表 3 |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | displayedImage | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | loadImage | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | displayedImage | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | load | `HeldCover` を使う |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | body | `HeldCover.cropped` を使う |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | load | `HeldCover` を使う(段は 512 の 1 つ) |
| qooViewer/Views/PageHoverPreview.swift | pixelSize | 表 3 |
| qooViewer/Views/ThumbnailGridView.swift | gridThumbnailPixelSize | `PageThumbnailImage.pixelSize` を使い、消す |
| qooViewer/Views/ProgressBarView.swift | thumbnailPixelSize | `PageThumbnailImage.pixelSize` を使い、消す |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | init | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | install | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | prepare | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | resume | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | setTimer | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/FileBrowserThumbnails/VideoThumbnailer.swift | timeoutSeconds | `QuickLookThumbnail` へ移して消す・呼び方の直し |
| qooViewer/Services/QuickLookThumbnail.swift | install | `generate` の内側(移す元は表 3) |
| qooViewer/Services/QuickLookThumbnail.swift | result | `generate` の内側(移す元は表 3) |
| qooViewer/Services/QuickLookThumbnail.swift | resume | `generate` の内側(移す元は表 3) |
| qooViewer/Services/ScreenColorSpace.swift | observers | `current`・`follow` の内側 |
| qooViewer/Services/ScreenColorSpace.swift | read | `current`・`follow` の内側 |
| qooViewer/Services/ScreenColorSpace.swift | stored | `current`・`follow` の内側 |
| qooViewer/Views/ProgressBarView.swift | filmstrip | `PageThumbnailImage.pixelSize` を使う |
| qooViewer/Views/ThumbnailGridView.swift | body | `PageThumbnailImage.pixelSize` を使う |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | frameSize | `HeldCover` を使う |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | held | `HeldCover` を使う |
| qooViewer/Views/Welcome/BookCoverEditAreas.swift | image | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | body | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | contentKey | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | decodePixelSize | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | decodeTier | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | firstFrame | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | held | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | image | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | loadedContentKey | `HeldCover` を使う |
| qooViewer/Views/Welcome/CollectionCoverThumbnail.swift | loadedTier | `HeldCover` を使う |
| qooViewer/Views/Welcome/HeldCover.swift | crop | `HeldCover` が持つ値 |
| qooViewer/Views/Welcome/HeldCover.swift | early | `HeldCover` が持つ値 |
| qooViewer/Views/Welcome/HeldCover.swift | loaded | `HeldCover` が持つ値 |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | install | `QuickLookThumbnail` へ移して消す・`PagePixelBuffer(rendering:)` に写す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | mayReadUnentered | `QuickLookThumbnail` へ移して消す・`PagePixelBuffer(rendering:)` に写す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | pixels | `QuickLookThumbnail` へ移して消す・`PagePixelBuffer(rendering:)` に写す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | resume | `QuickLookThumbnail` へ移して消す・`PagePixelBuffer(rendering:)` に写す |
| qooViewer/Views/Welcome/Inspector/HomeInspectorInfo.swift | timeoutSeconds | `QuickLookThumbnail` へ移して消す・`PagePixelBuffer(rendering:)` に写す |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | cropCache | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | firstFrame | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | held | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | image | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | isSpinnerDue | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | loadedContentKey | `HeldCover` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | loadedTier | `HeldCover` を使う |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| V1 | `storedCoverKeepsItsPixels`(ほか下のテスト全部。量そのものは `make-plan.py --count main` で確かめる) | CI |
| V2・`decodePixels`・`madePixels` | `enlargedPagesMatchTheOldDecode`(5000px の絵の拡大用・原寸大の寸法と画素が、`ImageDecoder.decode` の結果と同じ。向き・PDF・補正ありを含む。画素の形式(透明の持ち方)で `PagePixelBuffer` を通ったと分かる。復号の枠を全部塞いでも返る) | CI |
| V3・`matchScreen`・画面に出す絵を作る | `aDisplayedColorPageTakesTheColorSpaceOfTheScreen`(既にある。合わせる・合わせない場合)・`matchingTheScreenGivesThePixelsCoreGraphicsDraws`(変換した画素が CoreGraphics の描いたものと同じ) | CI |
| V3・札と表紙のメモリのキャッシュ | `cachedCoverIsTheSameObject`(表紙を続けて頼むと同じ `CGImage` が返る。札も同じ `CollectionTileImageCache`) | CI |
| V4・ページのサムネイルのディスクの控え | `diskThumbnailKeepsItsColorSpace`(P3 の PNG を控えから戻すと、画素と色空間が保たれる) | CI |
| V5・`current`・`follow` | `screenColorSpaceIsUnsetInTests`(`follow` を呼んでいないので nil)。画面の移動は自動では試せない(表 7) | CI |
| 保存する絵を作る・`image` | `storedCoverKeepsItsPixels`(カラー・白黒・透明つき・CMYK・16bit・回したページの表紙が、変える前の作り方と同じ画素。画素の形式で、画面用の経路を通っていないと分かる)。PDF の表紙は、テストでは画面の色が決まっていないので見分けられず、`renderPDFPage` の `display: nil` をコードで確かめた | CI |
| `flattened`・白地の sRGB への描き直し | `flattenedMatchesTheOldRedraws`(拡大縮小・透明つきで、変える前の 3 つと同じ JPEG になる) | CI |
| 書き直す前の画素数の確認 | `orientedJPEGRejectsHugeDimensions`(PDF から取り出す JPEG でも、大きすぎる寸法を断る) | CI |
| V6・`generate`・QuickLook に絵を頼む | `aCancelledQuickLookRequestIsNotSent`(先に取り消した頼みは nil で戻る。期限は `FileSystem.withDeadline` のテスト) | CI |
| V7・`shown`・`load`・`cropped`・`discard`・表紙を持って出す | `heldCoverKeepsTheImageUntilTheNextArrives`(最初のフレームの絵と読んだ絵が同じ物、段が下がっても読まない、鍵が変われば読む、同じ切り方なら同じ物、取り消しでは絵が消えない、捨てた後は前の絵が出ない)。ホームへ戻ったときの点滅は実機で見る | CI。点滅だけ実機(描画の途中は自動で見られない。合成の本で行い、始める前に声をかける) |
| `pixelSize`・サムネイルの解像度の式 | `thumbnailPixelSizeIsBucketed`(120px 刻み・240〜720) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | 速さとメモリは、変える前と後を同じ使い捨てのテストで交互に測る: ピンチ拡大が出るまで、ページ一覧・コレクションを開いて埋まるまで、メインの描画の送り出し、出している間と閉じた後のメモリ。結果はコミットメッセージに書く | 合成の画像での計測(2026-12-22): 縮小は 40 枚・512px でメイン 4.6 → 1.0ms、86 → 45MB。変換の手間は作る側へ移るので、埋まるまでの時間は測るまで分からない |
| 根拠を求められた判断 | 拡大用と原寸大は「`PagePixelBuffer` に通しても差が無く戻した」という決まりを改める | 同じ計測で、`PagePixelBuffer` でも元の色のままなら 1215MB(`CGImage` は 1386MB)、画面の色に合わせると 361MB。差が無かったのは色を合わせていなかったため、と計測と合う |
| 根拠を求められた判断 | 拡大用と原寸大は、ページの復号の枠(同時 2 件)に並ばせない | 並ばせると、8000px の復号が枠を占める間、ページめくりが待つ(PageLoader.swift 1747〜1767 行)。今と同じにする |
| 根拠を求められた判断 | 画面の色への変換は、描き終えた同じ領域の上で vImage で行う(`PagePixelBuffer.matchScreen`)。PDF とアイコンの描き写しは無くした | 計測で、CoreGraphics の描画に変換させる形は PDF の拡大用 2 枚が 680 → 796ms と遅くなった。同じ領域での変換は 8000px で 110 → 26ms(写しを含む)、sRGB の絵の画素は全バイト同じ、AdobeRGB は差 2 以下。PDF の 2 枚ぶんのメモリも要らない |
| 根拠を求められた判断 | 拡大鏡の結合画像は sRGB のまま作る | 8000px の 2 枚で、sRGB の絵から 25.5ms、画面の色・P3 の絵から 25.7〜25.8ms(2026-12-22 に計測) |
| 根拠を求められた判断 | 画面をまたぐ移動は、自動のテストでは確かめられない | 色の違う画面が 2 つ要る。合わない絵は CoreAnimation が変換する。sRGB より狭い画面に合わせた絵の色は戻らない(V5) |
| 範囲外 | 白黒(8bit グレー)のページは、今と同じ形のまま | カラーへ広げると 1 画素 1 バイトが 4 バイトになる。2026-12-22 の案で依頼者が対象外に合意 |
| 見送り | ファイルブラウザのアイコン表示の描き方(`NSImage.draw`)は変えない | 自分の面へ描くので、絵ごとの CoreAnimation の複製は作られない。絵は同じ `PagePixelBuffer` なので色は合う |
| 見送り | PDF を小さく描く `BookThumbnailer.render` と、本のページの `renderPDFPixels` は分けたまま | 倍率の決め方が違う理由がコメントにある(BookThumbnailer.swift 210 行)。向きと範囲は `PDFPageGeometry` で共通になっている |
| 見送り | 札(`CollectionTile`)は `HeldCover` に寄せない | 1 枚に焼いた絵を切り分け、別の大きさの絵でつなぐ(CollectionTile.swift の `sheetImage` のコメント)。段の比べ方が違う |
| 見送り | `highResolutionImage` と `actualSizeImage` は 1 つにしない | 埋め込み画像の無い PDF の扱いが違う: 拡大用は 8000px まで描き、原寸大は表示用のまま(2026-10-05 の監査 A3-2 ―― 1.1GB を作った)。作る中身だけ `madePixels` に揃える |
| 見送り | ページの行(ページ一覧・サイドパネル・ブックマークの編集・表紙を選ぶ画面)の読み込みは分けたまま | 出す部品(`PageThumbnailImage`)とプレビュー(`pageHoverPreview`)は共通になっている。表紙を選ぶ画面は一覧の取り消しの癖のために包み(ExportWindowContent.swift 970 行のコメント)、ページ一覧は絵の比を測って先読みもする。サイドパネルとブックマークの編集は同じ形だが 3 行で、まとめても減らない |
| 見送り | 書き出しの表紙の吹き出しとページの吹き出しは分けたまま | 待ちの部品(`DelayedHover`)は共通。違うのは読めなかったときの表示・名前の省き方・補間で、同じなのは並べ方の 10 行ほど |
| 見送り | ページのサムネイルを頼む口(`thumbnail` と `gridThumbnail`)は分けたまま | 止め方がわざと違う: `thumbnail` は同じページの頼みを合流させ、取り消しても読み終える。`gridThumbnail` は画面を外れたセルの復号をやめる(PageLoader.swift 1589〜1664 行・1704〜1715 行)。まとめると、ページ一覧を流し見したときに通り過ぎたページの復号が残る。探す順と作り方は、今も中で共通 |
