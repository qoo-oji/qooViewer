# 書き出しの 1 ページの共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | 書き出しで 1 ページでも用意できなければ、CBZ・EPUB・PDF のどれでも、その本の書き出しを止めて理由を言う(監査 12) |
| R2 | 利用者が選んだカバー・画像の向き(記録した向き・画像が持つ向きの指定)を、書き出しが黙って捨てない(監査 17・35) |
| R3 | 画素数の上限は `ImageDecoder` の 1 つの判定にし、PDF の書き出しの画像と、PDF の中の画像の取り出しもそこを通す(監査 15・16) |
| R4 | 開いた PDF の持ち方は、表示と書き出しで同じ部品 `PDFDocumentCache` にする(監査 36) |
| R5 | 向きを画素に焼き込む処理は `OrientationBaking.bakedForExport` の 1 つにする(写し 2 つを消す) |
| R6 | コードを増やさない(P27)。書き出しの速さを落とさず、正常に書き出せていた本の中身を変えない(Q51)。段は 1 つ |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| B1 | PDF の書き出し: 読めないページを黙って飛ばし、ページの欠けた PDF を「成功」とする(CBZ・EPUB は止めて理由を出す) | CBZ・EPUB と同じく止めて「ページ「…」の画像を読み込めなかったため、この本は書き出せません。」を出す。ファイルは残さない。そのページを除外すれば書き出せる | 画面・ファイル | PDF の書き出しウインドウ、開いている本の書き出し | docs/08-export-and-import.md:169 の節(PDF)に 1 行足す。MANUAL.md「14. PDFの書き出し」(CBZ・EPUB は 1745・1787 に既にある) |
| B2 | 4 億画素(20000×20000)を超える画像: PDF の書き出しは復号して貼り、PDF の中の可逆の画像は PNG にして出す。寸法を偽った画像を PDF へ書き出すと、メモリを使い切ってアプリが落ちうる(20001×20001 の灰色 1 枚で最大 975 MB を実測) | どちらも、表示・縮小と同じ上限で断り、B1 と同じく止めて理由を出す。画像ファイルのこの大きさのページは、ビューアでも表示できない | 画面・ファイル | PDF の書き出し、PDF の本の CBZ・EPUB・画像への書き出し | docs/08-export-and-import.md:169 の節(PDF)・117 の節 |
| B3 | 画像の向き(ビューアで回して記録した向き・画像が持つ向きの指定)を画素に焼き込めないとき、回す前の画像を黙って出す。起きるのは、壊れて復号できない画像・上限を超える画像・中身が WebP の画像(名前が .jpg のものと、向きの指定を持つもの) | 中身が WebP の画像は、回して PNG の中身で出す(名前は今と同じ)。ほかの 2 つは B1 と同じく止めて理由を出す。向きが絡まない画像は、今と同じく元のまま入れる。1 辺が 65,535 を超えるが上限内の画像は、これまで回らなかったが回るようになる | 画面・ファイル | CBZ・EPUB の書き出し、画像の書き出し | docs/08-export-and-import.md:140・146 |
| B4 | 元が PDF の本を CBZ・EPUB・画像へ書き出すとき、ページの回転を画素に焼き込めなければ、回す前の向きで黙って出す(2026-11-23 に「向きの違う 1 ページのために本全体を失敗させない」として決めた) | B3 と同じく止めて「このPDFの N ページ目の画像を読み込めませんでした。」を出す。当時と違い、回せないのは壊れて復号できない画像と上限を超える画像だけ(7 形式 90 通りで、復号できる画像はすべて回せた) | 画面・ファイル | CBZ・EPUB の書き出し、画像の書き出し | docs/08-export-and-import.md:117-131 |
| B5 | カバーに選んだ画像ファイルが、無い・ゴミ箱の中・繋がっていないボリュームの上・応答しない・読めないとき(EPUB では、変換できないときも)、黙って先頭のページをカバーにして「成功」とする(MANUAL にもそう書いてある) | その本の書き出しを止めて「カバー画像を読み込めなかったため、この本は書き出せません。画像のある場所を確かめるか、カバー画像を選び直してください。」を出す。既定のカバーに戻せば書き出せる | 画面・ファイル | CBZ・EPUB の書き出し、開いている本の書き出し | docs/08-export-and-import.md:34、docs/14-library-collections.md:311、MANUAL.md:1733 |
| B6 | カバーに選んだページの画像を読めないとき、または選んだページが本からもう無くなっているとき、黙って先頭のページをカバーにする(カバーの列には、選んだページの名前が出たまま) | 取り出せないときは B1 の文、無くなっている・変換できないときは B5 の文で止める | 画面・ファイル | CBZ・EPUB の書き出し | docs/08-export-and-import.md:33 |
| B7 | 書庫の中に PDF が並ぶ本の PDF への書き出しで、開いた PDF を全部持ち続ける(8 MB の PDF 20 本で最大 670 MB) | 表示と同じく直近の 3 本だけ持つ(同じ条件で 529 MB)。PDF を順に写すふつうの本では、取り出す回数は同じ。4 本以上の PDF のページを 1 枚ずつ交互に並べ替えた本だけは、取り出し直しが起きる(表示でも同じ) | なし(メモリだけ) | PDF の書き出し | docs/08-export-and-import.md:169 の節(PDF) |
| B8 | Finder で動かしたフォルダの本を、保存データの付け替えより先に書き出すと、除外・並べ替え・回した向き・カバー・ブックマークが黙って外れる(除外したページが書き出される) | 今の場所のページの鍵へ読み替え、設定どおりに書き出す(保存データには書かない。2026-12-27 のレビューで見つけ、依頼者が同意) | ファイル | 3 形式の書き出しウインドウ | docs/08-export-and-import.md:33 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| bakedForExport | `OrientationBaking.bakedForExport(_ data: Data, orientationOverride: Int? = nil, asPNG: Bool = false) -> Data?`。書き直す必要が無ければ元のデータ、書き直せなければ nil(main は両方とも nil)。書く形式は中身と同じ。`asPNG`(名前を .png にすると決めたページ)か、中身の形式を ImageIO が書けない(WebP)なら PNG | 今の同名の関数(OrientationBaking.swift:52)。`orientedPNG`(76)と `PDFImageExtractor.jpegMatchingPageAppearance`(529)を吸収する |
| hasAcceptablePixelCount | `ImageDecoder.hasAcceptablePixelCount(_:maxFullDecodePixelCount:)`(private を外す)と、その寸法の判定だけの `hasAcceptablePixelCount(width:height:)`(PDF の中の画像は CGImageSource が無いので) | 今の同名の関数(ImageDecoder.swift:217)から寸法の判定を切り出す。写しの `OrientationBaking.hasAcceptablePixelCount`(129)を消す |
| coverImage | `BookExportSource.coverImage(forPageKey:) async throws -> (data: Data, fileExtension: String)`。本に無いページ・読めないページなら投げる | 今の同名の関数(BookExportSource.swift:142)。中身は `image(of:)` を呼ぶ |
| canWrite | `ImageExporter.canWrite(fileExtension:)`(変えない) | 今の同名の関数(ImageExporter.swift:85)。写しの `OrientationBaking.canWrite`(69)と `writableTypes` を消す |
| prepare | `BookExportViewModel.prepare(row:book:displayState:) async throws -> PreparedBook`(throws を足すだけ) | 今の同名の関数(BookExportViewModel.swift:919) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 読めないページ | 止めて理由を言う 2(CBZ・EPUB)、飛ばす 1(PDF) | 止めて理由を言う・飛ばす | 1・2 | 止めて理由を言う | B1 |
| 画素数の上限 | `ImageDecoder` の判定 3(表示・縮小・EPUB の変換)、`OrientationBaking` の判定 3(焼き込み・PNG・PDF の JPEG。寸法の分からない画像と 1 辺 65,535 超も断る)、1 辺 65,535 だけ 1(PDF の中の可逆の画像)、見ない 1(PDF の書き出しの画像) | ImageDecoder の判定・OrientationBaking の判定 | 2・4 | ImageDecoder の判定 | B2・B3 |
| 向きの焼き込み | できなければ回す前を出す 6(記録した向きの同じ形式・PNG、PDF の JPEG・可逆、CBZ・EPUB の画像が持つ指定) | できなければ止める・できなければ回す前を出す | 2・6 | できなければ止める | B3・B4 |
| 用意できないカバー | 先頭のページにする 4(外部のファイルが無い・変換できない・ページを読めない・ページが本に無い) | 止めて理由を言う・先頭のページにする | 2・4 | 止めて理由を言う | B5・B6 |
| 開いた PDF の持ち方 | `PDFDocumentCache` 1(表示)、全部持つ辞書 1(PDF の書き出し) | PDFDocumentCache・全部持つ辞書 | 1・2 | PDFDocumentCache | B7 |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/Services/OrientationBaking.swift | bakedForExport | 広げる(表 3) |
| qooViewer/Services/OrientationBaking.swift | canWrite | 消す。`ImageExporter.canWrite` を使う |
| qooViewer/Services/OrientationBaking.swift | orientedPNG | 消す。`bakedForExport` へ吸収 |
| qooViewer/Services/OrientationBaking.swift | hasAcceptablePixelCount | 消す。`ImageDecoder.hasAcceptablePixelCount` を使う |
| qooViewer/Services/OrientationBaking.swift | writableTypes | 消す。`ImageExporter.writableTypeIdentifiers` を使う |
| qooViewer/Services/ImageExporter.swift | writableTypeIdentifiers | private を外す |
| qooViewer/Services/ImageDecoder.swift | hasAcceptablePixelCount | private を外し、寸法の判定を切り出す(表 3) |
| qooViewer/Services/PDFImageExtractor.swift | finish | `bakedForExport` と `OrientationBaking.drawn` を使う。`jpegMatchingPageAppearance`・`rotatedClockwise` は消す |
| qooViewer/Services/PDFImageExtractor.swift | makeImage | `ImageDecoder.hasAcceptablePixelCount(width:height:)` を通す |
| qooViewer/Services/PDFPageGeometry.swift | applyClockwiseRotation | コメントだけ(消す `rotatedClockwise` の名前を外す) |
| qooViewer/Services/PageLoader.swift | rawPDFFileData | 使われていない `.file` の枝を消す |
| qooViewer/Services/BookExportSource.swift | coverImage | 表 3 |
| qooViewer/Services/BookExportSource.swift | errorDescription | `BookExportError.coverImageUnavailable` の文を足す。無し(`BookExportError` の 4 つを見た。カバーの失敗は無い) |
| qooViewer/Services/BookExportSource.swift | (ファイルの先頭) | 同じ場合分けを 1 つ足す |
| qooViewer/Services/BookExportSource.swift | authors | 無し(関数は変えていない。直後の `BookExportError` の場合分けが、道具にはこの関数の中と見える) |
| qooViewer/Services/EpubExporter.swift | standaloneCoverFile | 変換できなければ nil でなく投げる(同じ関数) |
| qooViewer/Services/PDFImageExtractor.swift | (ファイルの先頭) | 要らなくなった import を消す |
| qooViewer/Services/BookExportSource.swift | export | PDF の中の画像の失敗を、書き込みの失敗に包まない(1 節足す) |
| qooViewer/Services/PDFDocumentCache.swift | (ファイルの先頭) | コメントだけ(使う所が 2 つになった) |
| qooViewer/ViewModels/BookExportViewModel.swift | resolveCoverOverride | 外部の画像を読めなければ `coverImageUnavailable` を投げる |
| qooViewer/ViewModels/BookExportViewModel.swift | prepare | 表 3 |
| qooViewer/ViewModels/BookExportViewModel.swift | exportOne | `prepare` の呼び方(try) |
| qooViewer/Services/CbzExporter.swift | export | 呼び出し元が 1 つだけの `planEntries`・`resolveStandaloneCover` を中へ戻した(2026-12-27、依頼者の指示) |
| qooViewer/Services/CbzExporter.swift | planEntries | 消す(同) |
| qooViewer/Services/CbzExporter.swift | resolveStandaloneCover | 消す(同) |
| qooViewer/Services/EpubExporter.swift | export | `resolveCover`・`standaloneCoverFile`・`xhtmlFileName(forImage:)` を中へ戻した(同) |
| qooViewer/Services/EpubExporter.swift | resolveCover | 消す(同) |
| qooViewer/Services/EpubExporter.swift | xhtmlFileName | 消す(同) |
| qooViewer/Services/OrientationBaking.swift | encoded | 消す。`bakedForExport` の中へ戻した(同) |
| qooViewer/Services/OrientationBaking.swift | canvas | 消す。`drawn` の中へ戻した(同) |
| qooViewer/Services/OrientationBaking.swift | drawn | `canvas(for:)` を中へ戻した(同) |
| qooViewer/Services/OrientationBaking.swift | orientation | `Data` を受けるものを消す。`PDFExporter.export` は開いた画像からそのまま読む(同) |
| qooViewer/Services/OrientationBaking.swift | (ファイルの先頭) | コメントだけ(レビューの指摘 3) |
| qooViewer/ViewModels/BookExportViewModel.swift | runExport | `exportOne` を中へ戻した(同) |
| qooViewer/ViewModels/CoverOverrideController.swift | (ファイルの先頭) | コメントだけ(消した関数の名前) |
| qooViewer/Services/PDFCatalogAugmenter.swift | (ファイルの先頭) | コメントだけ(同) |
| qooViewer/Services/LibraryImportExport/BookmarksBackup.swift | (ファイルの先頭) | コメントだけ(同) |
| qooViewer/Views/Welcome/CollectionDetailView.swift | (ファイルの先頭) | コメントだけ(同) |
| qooViewer/Views/Export/BookExportRequest.swift | (ファイルの先頭) | コメントだけ(同) |
| qooViewerTests/Support/ImageOrientation.swift | orientation | テスト(アプリから消した `orientation(of: Data)` の代わり) |
| qooViewer/Services/PDFImageExtractor.swift | extractParts | 呼び出し元が 1 つだけの `makeImage` を中へ戻した(2026-12-27、依頼者の指示) |
| qooViewer/Services/PageLoader.swift | exportableImage | 呼び出し元が 1 つだけの `PDFImageExtractor.finish` を中へ戻した(同) |
| qooViewerTests/Support/ExportHarness.swift | fileURL を足す | テスト |
| qooViewerTests/Support/PageImageFactory.swift | jpegClaimingHugeSize を足す(ScreenImageTests から移す) | テスト |
| qooViewerTests/PDFExportTests.swift | 読めないページ・上限・書庫の中の PDF の試験を足す | テスト |
| qooViewerTests/ImageOrientationExportTests.swift | `bakedForExport` の「要らない」が元のデータになる。焼き込めない場合の試験を足す | テスト |
| qooViewerTests/ScreenImageTests.swift | `jpegMatchingPageAppearance` を `bakedForExport` へ | テスト |
| qooViewerTests/PageRotationTests.swift | 名前と中身の違う画像・焼き込めない画像の試験を足す | テスト |
| qooViewerTests/PDFPageOrientationTests.swift | 回せない埋め込み画像の試験を足す | テスト |
| qooViewerTests/EpubExportTests.swift | カバーを変換できない・選んだページを読めない・ページが本に無い試験を足す | テスト |
| qooViewerTests/CbzExportTests.swift | 選んだページを読めない・ページが本に無い試験を足す | テスト |
| qooViewerTests/BookExportViewModelTests.swift | `prepare` に try。外部の画像が無い試験を足す | テスト |
| qooViewerTests/ExportFormatViewModelTests.swift | `prepare` に try。動かしたフォルダの本の試験を足す | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| B1・読めないページ | anUnreadablePageStopsThePDFExport(5 ページの本の 1 枚を消す: 投げて、ファイルが残らない) | CI |
| B2・画素数の上限・hasAcceptablePixelCount | pixelCountLimit(寸法の見出しだけ 60000×60000 にした JPEG で PDF の書き出しが投げるのは anUnreadablePageStopsThePDFExport の中。寸法の判定は 20000×20000 を通し、20001×20000 を断る) | CI |
| B3 | anUnrotatableImageIsNotExportedAsIs(`exportableImage` が、記録した向きに回せない画像で nil。向きが絡まなければ元のまま) | CI |
| B3・向きの焼き込み・bakedForExport・canWrite | orientationIsNeverDropped(名前が .jpg の WebP・向きの指定を持つ画像は回した画素。壊れた画像・上限を超える画像は nil。向きが絡まない壊れた画像は元のまま) | CI |
| B3・bakedForExport | uprightImagesAreLeftAlone(要らなければ元のデータそのもの) | CI |
| B4・bakedForExport | orientedJPEGRejectsHugeDimensions(回せる JPEG は回り、上限を超えると nil) | CI |
| B4・向きの焼き込み | anUnrotatablePDFImageStops(壊れた JPEG を埋め込んだ /Rotate 90 のページ: 投げる) | CI |
| B5・用意できないカバー・prepare | aMissingCoverImageStopsTheExport(外部の画像を消す・ゴミ箱へ入れる: `prepare` が投げる。戻せば渡る) | CI |
| B5・用意できないカバー | anUnconvertibleCoverStopsTheEPUBExport(変換できない外部の画像: 投げる) | CI |
| B6・coverImage | anUnavailableCoverPageStopsTheExport(除外したページの画像を消す・本に無い鍵: CBZ・EPUB とも投げる) | CI |
| B7・開いた PDF の持ち方 | pdfsInsideAnArchiveAreCopiedInOrder(書庫の中の PDF 5 本を並べ替えて写す: ページの順と中身)。速さは、同じ本(画像 200 枚・回す画像 50 枚・PDF 20 本の書庫)の CBZ・EPUB・PDF への書き出しを main と交互に手元で測り、差が誤差の 1% を超えないこと | CI。速さは手元(画面は使わない) |
| B8 | aFolderMovedOutsideTheAppKeepsItsPageSettings(フォルダを動かしてから 3 形式で書き出す: 5 つの設定の鍵と、書き出したページ数) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 根拠を求められた判断 | B7 でも、書き出しの間メモリは増え続ける | PDF を手放しても、CoreGraphics の側に残るぶんがある。画像の本の書き出しでも同じだけ増える(20 枚で 164 MB)ことを実測した。公開の手段では外せない |
