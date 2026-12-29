import Foundation
import CoreGraphics

/// PDFの1ページに埋め込まれている画像を、再エンコードせずに(または可逆に)取り出すための処理。
///
/// ユーザー要望: EPUB書き出しの対象を、元がPDFの本にも広げたい。その際、
/// - JPEG形式(`/DCTDecode`)は、元のJPEGデータをそのままjpgファイルとして書き出す
///   (`/Rotate` のあるページと EXIF の向きを持つ JPEG だけは、PDF で見たとおりの向きの画素にして圧縮し直す。
///   `ExtractedParts` のコメント、2026-11-23)
/// - Flate可逆圧縮形式(`/FlateDecode`)は、pngファイルへ変換して書き出す
/// - それ以外の形式の画像データを含むPDFは、書き出しに対応しない
///
/// PDFのページを画像としてレンダリングし直す方法(CGContextへ描画してPNG化)もあるが、
/// それでは解像度の選択が必要になり、元の画質を保てない。ここでは埋め込まれている画像
/// オブジェクトそのものを取り出すため、元の画質がそのまま維持される
/// (PDFExporter.exportが、元がJPEGのページでファイルサイズを膨らませないために
/// CGImageSourceCreateImageAtIndexによるパススルーを使っているのと同じ考え方)。
///
/// nonisolated: EpubExporter/BookLoaderと同じくメインスレッド外から呼ばれるため、
/// Xcode 26既定のMainActor自動分離の対象外にしている(ArchiveReading.swift冒頭のコメント参照)。
nonisolated enum PDFImageExtractor {

    /// 取り出せる画像の形式。
    enum ImageFormat {
        /// `/DCTDecode`。埋め込まれているJPEGのバイト列をそのまま書き出せる。
        case jpeg
        /// `/FlateDecode`など、CoreGraphicsが完全に復号してくれる可逆フィルタ。
        /// 復号後のサンプル値からCGImageを組み立て、PNGとしてエンコードし直す。
        case losslessRaw

        var fileExtension: String {
            switch self {
            case .jpeg: return "jpg"
            case .losslessRaw: return "png"
            }
        }
    }

    enum ExtractionError: LocalizedError {
        /// このページに画像オブジェクトが1つも見つからない(ベクター図形・文字だけのページなど)。
        case noEmbeddedImage(pageNumber: Int)
        /// JPEG/Flate以外の形式(JPEG 2000・CCITT G3/G4・JBIG2など)の画像が含まれている。
        case unsupportedImageFormat(pageNumber: Int)
        /// 画像は見つかったが、データの取り出し・復元に失敗した。
        case imageDataUnavailable(pageNumber: Int)

        var errorDescription: String? {
            switch self {
            case .noEmbeddedImage(let pageNumber):
                return AppLanguage.currentLocale.text("Page %lld of this PDF has no embedded image, so it can't be exported.", pageNumber)
            case .unsupportedImageFormat(let pageNumber):
                return AppLanguage.currentLocale.text(
                    "Page %lld of this PDF uses an image format other than JPEG or Flate (lossless), which isn't supported for export.",
                    pageNumber
                )
            case .imageDataUnavailable(let pageNumber):
                return AppLanguage.currentLocale.text("Couldn't read the image on page %lld of this PDF.", pageNumber)
            }
        }
    }

    /// 実際にデータを取り出さずに、このページの画像形式だけを調べる。
    ///
    /// 書き出しファイル名の拡張子は、実際に書き込むより前に(ページ一覧を組み立てる段階で)
    /// 決める必要があるため、その用途に使う。ストリームの辞書だけを読むので、画像本体の
    /// 復号・コピーは発生しない。
    static func imageFormat(of page: CGPDFPage, pageNumber: Int) throws -> ImageFormat {
        guard let stream = largestImage(of: page)?.stream else { throw ExtractionError.noEmbeddedImage(pageNumber: pageNumber) }
        return try format(of: stream, pageNumber: pageNumber)
    }

    /// このページの画像を、書き出しにそのまま使えるバイト列として取り出す(`extractParts` → `PageLoader.exportableImage(at:)`)。
    ///
    /// ■ 向きは PDF で見たとおりに焼き込む(2026-11-23、ユーザー判断「描画ソフトに依存しないように」)
    /// 書き出した画像は、**向きの指定(EXIF の Orientation)を持たず、画素そのものが PDF で見たときの向き**になるようにする。
    /// 読む側(EPUB リーダー・CBZ リーダー)が EXIF の向きに従うかどうかはまちまちなので(従わないものが少なくない)、
    /// 指定で済ませると読む側によって向きが変わる。作り直すのは次の 2 つだけで、それ以外は従来どおり元のバイト列のまま:
    /// - ページに `/Rotate`(PDFPageGeometry)がある: 画像を時計回りに回す(90°/270° なら縦横が入れ替わる)。JPEG は
    ///   高画質(`OrientationBaking.jpegQuality`)で圧縮し直す(ユーザー判断: メタデータだけの書き換えではなく再圧縮)。可逆形式は PNG のまま無劣化。
    /// - JPEG が EXIF の向き(1 以外)を持つ: **PDF の描画(CoreGraphics・PDFKit)はこの向きを無視する**(2026-11-23 実測: 向き 3 の
    ///   JPEG を貼った PDF は、CG でも PDFKit でも貼った画素のまま描かれ、PDF の中には EXIF が残っていた)。そのまま渡すと、
    ///   EXIF に従う読む側では PDF と違う向きになるので、画素のまま(向きを無視して)読み、指定を付けずに出し直す。
    ///
    /// 扱わないもの: ページの中で画像を置くときの変換行列(内容ストリームの `cm`)による反転・回転。見分けるには内容ストリームを
    /// 読み解く必要がある(`/Rotate` だけを扱う、という判断。docs/08)。
    ///
    /// `extractParts` の結果: ページのストリームを読み、可逆形式なら CGImage を組むところまで(CGPDFPage に触れる部分)。
    /// PageLoader は PDF の参照を actor に閉じ込めるので、ここだけを actor の上で呼び、重い後半(復号・回転・符号化)は
    /// actor の外で行う(2026-11-23 のレビュー: 以前は全部を actor の上で同期に行い、大きなページの書き出しの間、表示の要求が待った)。
    struct ExtractedParts: @unchecked Sendable {
        enum Payload {
            /// 埋め込みの JPEG のバイト列そのもの。
            case jpeg(Data)
            /// 可逆形式のサンプル値から組んだ CGImage(コピーしたバイト列を持つ。PDF の参照には依らない)。
            case lossless(CGImage)
        }
        let payload: Payload
        /// 画像に当てる時計回りの回転(0 / 90 / 180 / 270)。
        let rotation: Int
        let pageNumber: Int
    }

    static func extractParts(
        from page: CGPDFPage, pageNumber: Int, rotationOverride: Int? = nil
    ) throws -> ExtractedParts {
        guard let stream = largestImage(of: page)?.stream else { throw ExtractionError.noEmbeddedImage(pageNumber: pageNumber) }
        let imageFormat = try format(of: stream, pageNumber: pageNumber)
        let rotation = PDFPageGeometry.normalizedRotation(rotationOverride ?? Int(page.rotationAngle))

        var dataFormat: CGPDFDataFormat = .raw
        guard let copied = CGPDFStreamCopyData(stream, &dataFormat) else {
            throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber)
        }
        let data = copied as Data

        switch imageFormat {
        case .jpeg:
            // CGPDFStreamCopyDataは、最終フィルタがDCTDecodeのストリームについては
            // 復号せずJPEGのバイト列をそのまま返す(dataFormatは.jpegEncoded)。
            // そのままjpgファイルとして書き出せる。
            guard dataFormat == .jpegEncoded else {
                throw ExtractionError.unsupportedImageFormat(pageNumber: pageNumber)
            }
            return ExtractedParts(payload: .jpeg(data), rotation: rotation, pageNumber: pageNumber)
        case .losslessRaw:
            // CoreGraphicsが可逆フィルタを復号済みのサンプル値を返している(.raw)。
            // ここからCGImageを組み立てる(PNGへの符号化は受け取った側)。
            //
            // 対応する色空間はDeviceGray/DeviceRGB/DeviceCMYK、CalGray/CalRGB(それぞれGray/RGB相当
            // として扱う)、ICCBased(`/N`の成分数から相当する色空間を選ぶ)、Indexed(パレット)。
            // `/ImageMask true`のステンシルマスクは1bitのグレースケールとして扱う。
            //
            // `/SMask`(別ストリームで持つアルファチャンネル)は反映しない。マンガのページ画像で
            // アルファが使われることは実質的に無く、対応すると復号経路がもう1本必要になるため。
            // 反映しない場合でも、書き出される画像は元の色そのままの不透明な画像になる。
            guard dataFormat == .raw, let dictionary = CGPDFStreamGetDictionary(stream)
            else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }
            guard let width = PDFDictionary.integer(dictionary, "Width"), let height = PDFDictionary.integer(dictionary, "Height"),
                  // 範囲検査(pixelCount(width:height:)参照)。ここで通した値は以下の掛け算で
                  // 溢れない(監査で指摘)。
                  pixelCount(width: width, height: height) != nil,
                  ImageDecoder.hasAcceptablePixelCount(width: width, height: height)
            else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }

            var isImageMask: CGPDFBoolean = 0
            CGPDFDictionaryGetBoolean(dictionary, "ImageMask", &isImageMask)

            // ImageMaskは仕様上必ず1bit。BitsPerComponent自体が省略されていることがある。
            let bitsPerComponent = PDFDictionary.integer(dictionary, "BitsPerComponent") ?? (isImageMask != 0 ? 1 : 8)
            // 仕様外の値(負・巨大)は不正なファイルとして扱う(掛け算の溢れよけでもある)。
            guard validBitsPerComponent.contains(bitsPerComponent) else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }

            let colorSpace: CGColorSpace?
            let componentCount: Int
            if isImageMask != 0 {
                colorSpace = CGColorSpaceCreateDeviceGray()
                componentCount = 1
            } else {
                // `/ColorSpace`を解決する。名前(DeviceRGBなど)と配列(ICCBased・Indexedなど)の両方に対応する。
                let resolveColorSpace: (colorSpace: CGColorSpace, componentCount: Int)?
                if let name = PDFDictionary.name(dictionary, "ColorSpace") {
                    resolveColorSpace = Self.colorSpace(forName: name)
                } else {
                    if let array = PDFDictionary.array(dictionary, "ColorSpace"), CGPDFArrayGetCount(array) > 0,
                       let familyName = PDFDictionary.name(array, at: 0) {
                        switch familyName {
                        case "ICCBased":
                            // [/ICCBased ストリーム]。ストリームの`/N`が成分数(1=Gray, 3=RGB, 4=CMYK)。
                            if let stream = PDFDictionary.stream(array, at: 1), let streamDictionary = CGPDFStreamGetDictionary(stream) {
                                switch PDFDictionary.integer(streamDictionary, "N") {
                                case 1:
                                    resolveColorSpace = (CGColorSpaceCreateDeviceGray(), 1)
                                case 3:
                                    resolveColorSpace = (CGColorSpaceCreateDeviceRGB(), 3)
                                case 4:
                                    resolveColorSpace = (CGColorSpaceCreateDeviceCMYK(), 4)
                                default:
                                    resolveColorSpace = nil
                                }
                            } else {
                                resolveColorSpace = nil
                            }
                        case "CalRGB":
                            resolveColorSpace = (CGColorSpaceCreateDeviceRGB(), 3)
                        case "CalGray":
                            resolveColorSpace = (CGColorSpaceCreateDeviceGray(), 1)
                        case "Indexed", "I":
                            // [/Indexed 基底色空間 最大インデックス パレット]。1サンプル=1インデックス。
                            // `[/Indexed 基底色空間 最大インデックス パレット]`からインデックス色空間を作る。
                            // パレットは文字列オブジェクトかストリームのどちらでも書けるため、両方に対応する。
                            // 基底色空間(名前で書かれている場合のみ対応。入れ子のICCBasedなどは扱わない)。
                            if CGPDFArrayGetCount(array) >= 4,
                               let base = PDFDictionary.name(array, at: 1).flatMap(Self.colorSpace(forName:)) {
                                var lastIndex: CGPDFInteger = 0
                                // 仕様上hivalは0〜255。それ以外は不正(上限を確かめないと下の掛け算が溢れうる)。
                                if CGPDFArrayGetInteger(array, 2, &lastIndex), lastIndex >= 0, lastIndex <= 255 {
                                    var paletteData: Data?
                                    var paletteString: CGPDFStringRef?
                                    if CGPDFArrayGetString(array, 3, &paletteString), let paletteString,
                                       let bytes = CGPDFStringGetBytePtr(paletteString) {
                                        paletteData = Data(bytes: bytes, count: CGPDFStringGetLength(paletteString))
                                    } else {
                                        var streamFormat: CGPDFDataFormat = .raw
                                        if let paletteStream = PDFDictionary.stream(array, at: 3),
                                           let copied = CGPDFStreamCopyData(paletteStream, &streamFormat), streamFormat == .raw {
                                            paletteData = copied as Data
                                        }
                                    }
                                    if let paletteData,
                                       paletteData.count >= (Int(lastIndex) + 1) * base.componentCount {
                                        let indexed = paletteData.withUnsafeBytes { buffer -> CGColorSpace? in
                                            guard let baseAddress = buffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
                                            return CGColorSpace(
                                                indexedBaseSpace: base.colorSpace, last: Int(lastIndex), colorTable: baseAddress
                                            )
                                        }
                                        if let indexed {
                                            resolveColorSpace = (indexed, 1)
                                        } else {
                                            resolveColorSpace = nil
                                        }
                                    } else {
                                        resolveColorSpace = nil
                                    }
                                } else {
                                    resolveColorSpace = nil
                                }
                            } else {
                                resolveColorSpace = nil
                            }
                        case let deviceName:
                            resolveColorSpace = Self.colorSpace(forName: deviceName)
                        }
                    } else {
                        resolveColorSpace = nil
                    }
                }
                guard let resolved = resolveColorSpace else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }
                colorSpace = resolved.colorSpace
                componentCount = resolved.componentCount
            }
            guard let colorSpace else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }

            let bitsPerPixel = componentCount * Int(bitsPerComponent)
            let bytesPerRow = (Int(width) * bitsPerPixel + 7) / 8
            guard data.count >= bytesPerRow * Int(height) else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }

            guard let provider = CGDataProvider(data: data as CFData) else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }
            guard let image = CGImage(
                width: Int(width),
                height: Int(height),
                bitsPerComponent: Int(bitsPerComponent),
                bitsPerPixel: bitsPerPixel,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            ) else { throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber) }
            return ExtractedParts(payload: .lossless(image), rotation: rotation, pageNumber: pageNumber)
        }
    }

    // MARK: - 画像ストリームの特定

    /// Form XObjectをたどる深さの上限。壊れたPDF(自分自身を参照するFormなど)で
    /// 走査が終わらなくなるのを防ぐための保険。実在のPDFでこれほど深く入れ子になることは無い。
    private static let maxFormNestingDepth = 8

    /// 画像ストリームの探索中に結果を溜めるための箱。
    ///
    /// CGPDFDictionaryApplyBlockのブロックへSwiftの変数を直接キャプチャして書き戻すことは
    /// できないため、クラス参照を1つだけinfoポインタで渡し、その中へ結果を貯める。
    private final class Collector {
        var best: CGPDFStreamRef?
        var bestPixelCount: Int = -1
        /// bestに選ばれた画像のピクセル寸法(largestEmbeddedImagePixelSize(of:)が使う)。
        var bestWidth: Int = 0
        var bestHeight: Int = 0
        /// 現在たどっているForm XObjectの深さ(maxFormNestingDepthと比較する)。
        var depth: Int = 0
        /// 辿った`/XObject`の辞書と、そのときの深さ(2026-10-25 のハング・クラッシュの監査 #15)。同じ辞書を**同じか深い所から**
        /// 辿り直しても見つかるものは増えないので飛ばす(浅い所から来たときだけ辿り直す ―― 深さの上限で切れた先を拾い直す)。
        /// 深さの上限だけでは、Form がページと同じ`/Resources`(自分自身を含む)を共有する PDF で、訪問が「Form の数 ^ 8」に
        /// 増えた(10 個で 1 億回。PDF のページを描くたびに PageLoader の actor の上で通る)。鍵は`/Resources`ではなく`/XObject`の
        /// 辞書(別々の`/Resources`が 1 つの`/XObject`を共有しても、なめ直さない。直しのレビュー)。辿り直しは深さの段の数まで。
        var shallowestVisit: [CGPDFDictionaryRef: Int] = [:]
        /// なめた`/XObject`の項目の数(`maxVisitedEntries`)。
        var visitedEntries = 0
    }

    /// 1 ページでなめる`/XObject`の項目の数の上限(別々の Form を大量に並べた PDF への保険)。
    private static let maxVisitedEntries = 100_000

    /// このページに埋め込まれた画像のうち、いちばん画素数の多いもののピクセル寸法。
    /// 画像を1枚も持たないページ(ベクター描画だけのページ)ではnil。
    ///
    /// largestImage(of:)と同じ「ピクセル数が最大のものがページ本体」という
    /// 見方をそのまま使う(そちらのコメント参照)。ストリームの辞書の`/Width`・`/Height`を
    /// 読むだけで、画像データの復号・コピーは一切行わないため軽い。
    ///
    /// 用途はPageLoader.decodedImageの解像度決め。PDFのページは寸法がpt(72dpi基準)でしか
    /// 分からないため、要求された最大ピクセル数まで無条件に引き伸ばすと、実際には中身より
    /// 高い解像度で描くことになり、得るもの無くメモリだけを消費する。
    static func largestEmbeddedImagePixelSize(of page: CGPDFPage) -> (width: Int, height: Int)? {
        guard let largest = largestImage(of: page), largest.width > 0, largest.height > 0 else { return nil }
        return (largest.width, largest.height)
    }

    /// このページの`/Resources /XObject`から、ページ本体にあたる画像ストリームを1つ選ぶ。
    ///
    /// マンガのPDFは「1ページ = 1枚のスキャン画像」がほとんどだが、透かしや小さな装飾が
    /// 別の画像として一緒に置かれていることがある。そのため単純に最初の1つを採るのではなく、
    /// ピクセル数(幅×高さ)が最大のものをページ本体とみなす。
    ///
    /// Form XObject(`/Subtype /Form`)の中も再帰的に探す。他形式からの変換ツールが作るPDFは、
    /// ページの内容をFormで一段包んでいることが多く、ページ直下の`/XObject`には画像ではなく
    /// そのFormしか無い。以前はページ直下しか見ていなかったため、画像が入っているのに
    /// 「埋め込み画像がありません」として書き出しを断っていた。
    private static func largestImage(of page: CGPDFPage) -> (stream: CGPDFStreamRef, width: Int, height: Int)? {
        guard let resources = page.dictionary.flatMap({ PDFDictionary.dictionary($0, "Resources") }) else { return nil }
        let collector = Collector()
        collectImageStreams(in: resources, collector: collector)
        return collector.best.map { ($0, collector.bestWidth, collector.bestHeight) }
    }

    /// `/Resources`の`/XObject`をなめて、画像はcollectorへ、Formはその`/Resources`を再帰で辿る。
    private static func collectImageStreams(in resources: CGPDFDictionaryRef, collector: Collector) {
        guard collector.depth < maxFormNestingDepth, collector.visitedEntries < maxVisitedEntries else { return }
        guard let xObjects = PDFDictionary.dictionary(resources, "XObject") else { return }
        if let earlier = collector.shallowestVisit[xObjects], earlier <= collector.depth { return }
        collector.shallowestVisit[xObjects] = collector.depth
        collector.visitedEntries += CGPDFDictionaryGetCount(xObjects)

        CGPDFDictionaryApplyBlock(xObjects, { _, object, info in
            guard let info else { return true }
            let collector = Unmanaged<Collector>.fromOpaque(info).takeUnretainedValue()
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream)
            else { return true }

            switch PDFDictionary.name(dictionary, "Subtype") {
            case "Image":
                let width = PDFDictionary.integer(dictionary, "Width") ?? 0
                let height = PDFDictionary.integer(dictionary, "Height") ?? 0
                // /Width・/Heightはファイル内の任意の整数(64bit)。範囲を確かめずに掛けると
                // 細工されたPDFで整数オーバーフローのトラップ=クラッシュになる(監査で指摘。
                // この経路はPDFのページを表示するたびに通る)。範囲外の画像は候補に入れない。
                guard let pixelCount = PDFImageExtractor.pixelCount(width: width, height: height) else {
                    return true
                }
                if pixelCount > collector.bestPixelCount {
                    collector.bestPixelCount = pixelCount
                    collector.best = stream
                    collector.bestWidth = Int(width)
                    collector.bestHeight = Int(height)
                }
            case "Form":
                guard let formResources = PDFDictionary.dictionary(dictionary, "Resources") else { return true }
                collector.depth += 1
                PDFImageExtractor.collectImageStreams(in: formResources, collector: collector)
                collector.depth -= 1
            default:
                break
            }
            return true
        }, Unmanaged.passUnretained(collector).toOpaque())
    }

    /// 画像XObjectの`/Width`・`/Height`として受け付ける上限(1辺)。
    ///
    /// PDF内の整数は64bitで、ファイルがどんな値でも書ける。上限を設けるのは伸長爆弾よけ
    /// ではなく、**掛け算そのものが溢れてトラップしない**ためのもの。65535×65535でも
    /// 画素数は2^32に収まり、後段のbytesPerRow×heightもInt64の範囲に余裕で収まる。
    /// 実在するスキャンのページ画像がこの1辺に達することはない(ImageDecoder.exportMaxPixelSize=
    /// 20000より大きい)。
    private static let maxImageDimension: CGPDFInteger = 65_535

    /// `/Width`×`/Height`を、範囲を確かめたうえで求める。どちらかが0以下、または上限を
    /// 超えているならnil(候補から外す)。
    private static func pixelCount(width: CGPDFInteger, height: CGPDFInteger) -> Int? {
        guard width > 0, height > 0, width <= maxImageDimension, height <= maxImageDimension else {
            return nil
        }
        return Int(width) * Int(height)
    }

    /// `/BitsPerComponent`として受け付ける値(PDF仕様が許す5通り)。それ以外は不正なファイル。
    private static let validBitsPerComponent: Set<CGPDFInteger> = [1, 2, 4, 8, 16]

    /// ストリームの`/Filter`を見て、書き出せる形式かどうかを判定する。
    ///
    /// CGPDFStreamCopyDataの戻り値(CGPDFDataFormat)だけで判断しないのは、CoreGraphicsが
    /// 復号できないフィルタ(CCITTFaxDecode・JBIG2Decodeなど)について、圧縮されたままの
    /// バイト列を`.raw`として返す可能性があるため。そのまま「復号済みサンプル値」として
    /// 扱うと、意味を成さない画像が書き出されてしまう。フィルタ名を明示的に確認し、
    /// 安全に扱えるものだけを通す。
    ///
    /// `/ASCII85Decode`・`/ASCIIHexDecode`は、実データのフィルタの前段に置かれる文字符号化で
    /// あり、CoreGraphicsが必ず解いてくれるため、判定では読み飛ばす。
    private static func format(of stream: CGPDFStreamRef, pageNumber: Int) throws -> ImageFormat {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else {
            throw ExtractionError.imageDataUnavailable(pageNumber: pageNumber)
        }
        // `/Filter`は単一の名前、または名前の配列で書かれる。両方の形に対応して名前の並びを返す。
        let filterNames: [String]
        if let name = PDFDictionary.name(dictionary, "Filter") {
            filterNames = [name]
        } else {
            if let array = PDFDictionary.array(dictionary, "Filter") {
                filterNames = (0..<CGPDFArrayGetCount(array)).compactMap { PDFDictionary.name(array, at: $0) }
            } else {
                filterNames = []
            }
        }
        let filters = filterNames
            .filter { $0 != "ASCII85Decode" && $0 != "ASCIIHexDecode" }

        // フィルタが無い = 非圧縮のサンプル値がそのまま入っている。可逆側として扱える。
        guard let terminal = filters.last else { return .losslessRaw }
        switch terminal {
        case "DCTDecode":
            return .jpeg
        case "FlateDecode", "LZWDecode", "RunLengthDecode":
            // いずれもCoreGraphicsが完全に復号する可逆フィルタ。ユーザー指定はFlateのみだが、
            // 同じ経路で正しくPNG化できるうえ、対応しないと拒否する理由が無いため一緒に通す。
            return .losslessRaw
        default:
            // JPXDecode(JPEG 2000)、CCITTFaxDecode、JBIG2Decodeなど。
            throw ExtractionError.unsupportedImageFormat(pageNumber: pageNumber)
        }
    }

    // MARK: - 色空間

    private static func colorSpace(forName name: String) -> (colorSpace: CGColorSpace, componentCount: Int)? {
        switch name {
        case "DeviceGray", "G", "CalGray": return (CGColorSpaceCreateDeviceGray(), 1)
        case "DeviceRGB", "RGB", "CalRGB": return (CGColorSpaceCreateDeviceRGB(), 3)
        case "DeviceCMYK", "CMYK": return (CGColorSpaceCreateDeviceCMYK(), 4)
        default: return nil
        }
    }
}
