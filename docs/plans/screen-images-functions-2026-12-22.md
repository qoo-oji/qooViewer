# 画面に出す絵の割り当て表(2026-12-22)

- 計画 [screen-images-plan-2026-12-22.md](screen-images-plan-2026-12-22.md) の材料。絵を作る・描く・符号化する・出す関数を、今の「なぜ」のコメントと合わせて 1 つずつ割り当てた。
- 探した範囲: `qooViewer/` の全 Swift。ImageIO・CGContext・CoreImage・QuickLook・VideoToolbox・`PagePixelBuffer`・`Image(decorative:)`・`NSImage(cgImage:)`。SF Symbols と `NSWorkspace` のアイコンを直接出す所(絵を復号しない)は除いた。

| 関数 | 使い道 | 今の形の理由 | 割り当て |
|---|---|---|---|
| ImageDecoder.decode(Data / fileAt / source) | 残す・書き出す・計算する | 縮小・向きを ImageIO に任せる。画素数の上限、ImageIO のキャッシュに載せない | 変えない(元の色の `CGImage` を作る口) |
| ImageDecoder.decodePixels | 画面に出す | 上限以下は直接描いて写しを 1 回減らす(実測) | `decodePixels(source:)` を足し、必ず画面に合わせる |
| ImageDecoder.hasAcceptablePixelCount | 残す・書き出す・計算する | 寸法が読めない画像は ImageIO に任せて通す(読めなくならないように) | 変えない |
| ImageDecoder.pngData・encodedData・orientedDrawing | 残す・書き出す・計算する | 書く手順と向きの変換は 2026-12-18 にまとめ済み | 変えない |
| PagePixelBuffer.init(rendering:)・storageColorSpace | 画面に出す | 色を変えないため元の色空間を引き継ぐ。広色域のページを狭い画面へは合わせない | `ScreenColorSpace.current` に合わせる |
| PagePixelBuffer.downscaled | 画面に出す | ページの絵から縮める。寸法は ImageIO と同じ切り捨て | 変えない(元の絵の色空間を引き継ぐ) |
| PageLoader.pageImage・cachedPageImage・prefetchImage | 画面に出す | キャッシュした絵を使い捨ての `CGImage` で渡す | 変えない |
| PageLoader.thumbnail・gridThumbnail・thumbnailDerivedFromPageImage | 画面に出す | メモリ → ページの絵 → ディスク → 元のファイルの順 | 順は変えない。ディスクからの描き写しだけ消す |
| PageLoader.fileScanPage | 残す(出すことにも使う) | 下調べのついでに 240px を控えに書く | 変えない(画面の色の PNG になる ―― 表 2 V4) |
| PageLoader.decodedPixels・renderBuffer | 画面に出す | 同時の数の枠、網越しの本の取り寄せの順、補正と PDF の分かれ道 | `display` の引数を消す |
| PageLoader.renderPDFPixels | 両方 | 半透明の重なりは描く先の色空間で結果が変わるので sRGB で描く | 変えない |
| PageLoader.decodedImage・renderPDFPage | 残す・書き出す・計算する | 補正は `CGImage` を相手にする | 変えない |
| PageLoader.highResolutionImage・actualSizeImage | 画面に出す | 覚えない。4096px 以下はページの絵を使う。ImageIO の `CGImage` のまま(差が無く戻した) | `madePixels` を使う |
| PageLoader.fullResolutionImage | 残す・書き出す・計算する | 見開きの結合の書き出し。元の解像度を保つ | `image(at:maxPixelSize:)` にして表紙も使う |
| ThumbnailDiskCache.thumbnail | 画面に出す | FileSystem の上で読む。素の ImageIO で、画素数の上限を見ない | `decodePixels(source:)` を使う |
| ThumbnailDiskCache.store | 残す | メモリの上で PNG にしてから原子的に書く | 変えない |
| CollectionCoverStore.image | 計算(札の合成) | 描く大きさだけ読む | 素の ImageIO の分かれ道(テストだけが使う)を消す |
| CollectionCoverStore.cachedImage・memoryCachedImage | 画面に出す | 同期で引けるので点滅しない | `decodePixels(source:)` の絵を覚える |
| CollectionCoverStore.write | 残す | 表紙は消えると作り直せないことがある | 変えない |
| CollectionTileImageStore.decode | 画面に出す | 同じ物を返し続けて点滅を防ぐ(CollectionTile.SliceCache) | `decodePixels(source:)` の `CGImage` を覚える |
| CollectionTileImageStore.compose・jpegData | 残す | 6 枚を 1 枚の JPEG に焼く | 変えない |
| CollectionTile.SliceCache・CoverImageResolver.cropped | 画面に出す | `cropping(to:)` は画素を写さない | 変えない(切り出した絵も同じ色空間) |
| CoverImageResolver.coverImage | 残す(コレクションの表紙・ファイルブラウザの控え)、出す(書き出しのプレビュー) | ページは `gridThumbnail`、指定の画像は `decode` | 両方とも元の色の `CGImage` に揃える |
| CollectionCoverExtractor.extract | 残す | 同時 1 件 | 変えない |
| CoverOverrideController.coverPreviewImage | 画面に出す | 本の読み込みは同時 2 冊、期限つき | 期限の中で `PagePixelBuffer(rendering:)` に写す |
| CollectionCoverSourceStore.store・ImageIntegrityCheck.inspect | 残す・検査 | 全部を復号しないと壊れた画像を見つけられない | 変えない |
| FileBrowserThumbnailProvider.run・encoded・decode・cachedThumbnail | 画面に出す | 控えの JPEG は元の色から作り、出す絵は別に復号する | 変えない(`decodePixels` が合わせる) |
| FileBrowserThumbnailProvider.jpegData | 残す | JPEG は透明を持てないので白地に描く | `flattened` を使う |
| BookThumbnailer.make・decodeEntry | 残す(控えの JPEG の元) | 追い出されたファイルを落とさない。伸長しながら大きさを数える | 変えない |
| BookThumbnailer.render | 残す(控えの JPEG の元) | 一覧の絵は埋め込み画像の解像度を見ない | 変えない |
| QuickLookVideoThumbnailLoader.makeThumbnail | 残す(控えの JPEG の元) | 期限と取り消し | `QuickLookThumbnail.generate` を使う |
| VideoThumbnailAspect.corrected | 残す(同上) | QuickLook が前の伸びた絵を返すことがある | 描き直しだけ `flattened` を使う |
| RetaggedHEVCThumbnailLoader.decode・downscale | 残す(同上) | 元の解像度で復号される | 縮める所だけ `flattened` を使う |
| FileBrowserSystemIcon.render | 画面に出す | メインの外で画素に描く | 今のまま(`PagePixelBuffer` が描き終えてから合わせる) |
| FileBrowserListSystemIcons・OpenWithApplications.loadIcon | 画面に出す | 16pt の小さいアイコン | 変えない(上の絵を使う) |
| HomeInspectorQuickLook.image | 画面に出す | 期限と取り消し | 返す前に `PagePixelBuffer(rendering:)` に写す |
| HomeInspectorInfo.load・SmartLibraryPane.load・BookCoverEditAreas.load・FileBrowserIconView.requestThumbnail | 画面に出す | 提供役の `PagePixelBuffer` を `CGImage` にする | 変えない |
| FileBrowserIconView.drawThumbnail | 画面に出す | 自分の面へ描く | 変えない |
| ViewerView.pageArea・ActualSizePageView・PageHoverPreview・ExportWindowContent の表示 | 画面に出す | 渡された絵を出すだけ | 変えない |
| ViewerViewModel.rebuildLoupeCombinedSourceImageIfNeeded・ImageExporter.combinedCGImage | 計算・書き出す | 2 枚を sRGB の 1 枚に。書き出しと同じ関数。画面の色の絵を渡しても時間は同じ(1736×2536 の 2 枚で 4.4 → 4.5ms) | 変えない |
| GPUImageUpscaler.upscaledCrop・LoupeOverlayView | 画面に出す | レンズの範囲だけを切り出して自分の面へ描く | 変えない |
| ContrastCorrector.downsampledRGBAPixels・levelsCorrected | 計算する | 点で拾わないと黒が薄まる。色の管理を切って計算する | 変えない(補正した後に合わせる) |
| OrientationBaking.bakedForExport・orientedPNG・drawn・canvas | 書き出す | CMYK・16bit・透明を保つ。向きは貼られた画素のまま読む | 変えない |
| OrientationBaking.hasAcceptablePixelCount | 書き出す | 書き直しは全部を展開するので、寸法が読めなければ断る | `PDFImageExtractor` も使う |
| PDFImageExtractor.jpegMatchingPageAppearance | 書き出す | EXIF の向きは PDF の見え方に入らない | 上限の確認だけ `OrientationBaking` を使う |
| PDFImageExtractor.makeImage・finish | 書き出す | 埋め込みの画素をそのまま取り出す | 変えない |
| PDFExporter.export・EpubExporter.epubImageData | 書き出す | 圧縮したデータをそのまま渡す | 変えない |
| MemoryLRUCache(`PagePixelCache`・`CollectionTileImageCache`) | 持つだけ | 札は同じ物を返す必要がある | 変えない |

## 絵を頼む側(画面)

| 画面 | 頼む先 | 同じことをしている相手 | 割り当て |
|---|---|---|---|
| ライブラリの表紙 `CollectionCoverThumbnail` | `CollectionCoverStore` | スマートライブラリの表紙(最初のフレーム・段・鍵の判断が同じ) | `HeldCover` を使う |
| スマートライブラリの表紙 `SmartBookThumbnail` | `FileBrowserThumbnailProvider` | 上と同じ | `HeldCover` を使う |
| 表紙の編集 `BookCoverEditArea` | `FileBrowserThumbnailProvider` | 上と同じ(頼む・取り消しを見る・持つ)。描くたびに切り直している | `HeldCover` を使う |
| ライブラリの札 `CollectionTile` | `CollectionTileImageStore` | 無し(1 枚に焼いた絵を切り分ける) | 変えない |
| インスペクタの絵 | `FileBrowserThumbnailProvider`、QuickLook、システムのアイコン | 動画の絵(QuickLook に頼む手順) | `QuickLookThumbnail` を使う |
| 動画の絵 `QuickLookVideoThumbnailLoader` | QuickLook | 上と同じ | `QuickLookThumbnail` を使う |
| ファイルブラウザのアイコン表示 | `FileBrowserThumbnailProvider` | 無し(AppKit のセル) | 変えない |
| ページ一覧・進捗バー | `PageLoader.gridThumbnail` | 解像度の式が同じ | 式を 1 つに。口は変えない |
| サイドパネル・情報を見る・ブックマークの編集・表紙を選ぶ画面 | `PageLoader.thumbnail` | 口が `gridThumbnail` と 2 つ | 変えない(合流と取り消しの扱いがわざと違う) |
| ホバーのプレビュー 4 か所 | `PageLoader.gridThumbnail` | 部品は共通済み(`pageHoverPreview`) | 変えない |
| 書き出しの表紙の吹き出し | `CoverImageResolver` | 並べ方だけ | 変えない |
| 本のページ・拡大用・原寸大 | `PageLoader` の 3 つの口 | 大きさの決め方が違う | 口は 3 つのまま、作る中身を `madePixels` 1 つに |
