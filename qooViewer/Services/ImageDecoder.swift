import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// ImageIOを使った、シンプルなページ画像デコーダー。
///
/// `CGImageSourceCreateThumbnailAtIndex` を使うことで、
/// - 指定した最大ピクセルサイズへのダウンサンプリング(巨大なスキャン画像でも高速)
/// - EXIFの回転情報の自動反映
/// を1回の呼び出しで行う。ページ全体の表示にも、プログレスバーの小さいサムネイルにも
/// この同じ関数を使い、maxPixelSize だけを変える。
/// nonisolated: Xcode 26 (Swift 6.2)からの新規プロジェクトは既定で「Default Actor Isolation = MainActor」
/// になっており、注釈のない型は暗黙的にMainActor専用になる。ここはPageLoader(actor、メインスレッド外)
/// から呼ばれるため、明示的にnonisolatedを付けて「どのアクターからでも呼べる」ことを保証している。
nonisolated enum ImageDecoder {
    /// ページ表示用の最大ピクセルサイズ(Retina画面でも十分な解像度)
    static let pageMaxPixelSize: CGFloat = 4096
    /// プログレスバーのホバー時プレビュー用サムネイルの最大ピクセルサイズ
    static let progressBarThumbnailMaxPixelSize: CGFloat = 240
    /// 画像のエクスポート機能(要望)向け: 「見開きを結合してエクスポート」で使う最大ピクセルサイズ。
    /// 通常の表示用(pageMaxPixelSize、4096)のまま結合すると、それより高解像度のスキャン画像は
    /// 表示用に落とした解像度で書き出されてしまい、要望の「元の画像ファイルの解像度は維持する」
    /// を満たせない。実務上のスキャン画像がここまでの解像度に達することはまず無いという前提で、
    /// 安全のため上限だけは設けておく(無制限にすると巨大画像で不必要にメモリを消費するリスクが
    /// あるため)。
    static let exportMaxPixelSize: CGFloat = 20000
    /// 拡大して見るとき(拡大鏡=ルーペ、およびピンチイン・ピンチアウトによる拡大)のソースに使う
    /// 最大ピクセルサイズ。通常の表示用(pageMaxPixelSize、4096)より高解像度にしつつ、
    /// exportMaxPixelSize(20000、ページ全体を1枚メモリに保持すると巨大になりうる)ほどは上げない
    /// 中間の値(1枚あたり最大で8000×8000×4byte≈256MB程度)。
    /// 現在表示中の見開き分だけを対象に、ページ切替のたびに1回だけデコードする設計のため
    /// (ViewerViewModel.highResolutionSourceImages参照)、常時保持されるのは高々1〜2枚。
    static let highResolutionMaxPixelSize: CGFloat = 8000

    /// デコードを引き受ける元画像の画素数の上限(20000×20000 = 4億画素)。
    ///
    /// `CGImageSourceCreateThumbnailAtIndex`はJPEG以外(PNG/WebP/GIF/BMP/TIFF)では元画像を
    /// フル解像度で展開してから縮小するため、一時メモリは出力サイズではなく**元画像の
    /// 大きさ**で決まる。ヘッダーに巨大な寸法を書いた画像(細工されたファイル、または壊れた
    /// ファイル)を渡すと、Image I/Oがその画素数ぶんの確保を試みてアプリごと落ちうる
    /// (監査で指摘)。ヘッダーの寸法は展開せずに読めるので、先に確かめる。
    /// 上限はexportMaxPixelSize(書き出しで許している1辺)の正方形に揃えてある ―― 実在する
    /// ページ画像がこれに達することはなく、拒否によって読めなくなる本は無い。
    static let maxSourcePixelCount = Int(exportMaxPixelSize) * Int(exportMaxPixelSize)

    /// - Parameter orientationOverride: ファイルの向きの指定の**代わりに**使う向き(1〜8。利用者がビューアで回したページ ――
    ///   PageRotationOverride。2026-11-23)。nil ならファイルの指定に従う。
    static func decode(
        _ data: Data, maxPixelSize: CGFloat, maxFullDecodePixelCount: Int? = nil, orientationOverride: Int? = nil
    ) -> CGImage? {
        guard let source = source(of: data) else { return nil }
        guard hasAcceptablePixelCount(source, maxFullDecodePixelCount: maxFullDecodePixelCount) else { return nil }
        guard let orientationOverride else { return decodeThumbnail(from: source, maxPixelSize: maxPixelSize) }
        // ファイルの指定を当てずに縮小して読み、こちらの向きで描き直す(OrientationBaking.drawn ―― 等倍の写し)。
        guard let raw = decodeThumbnail(from: source, maxPixelSize: maxPixelSize, appliesFileOrientation: false) else {
            return nil
        }
        return OrientationBaking.drawn(raw, orientation: orientationOverride)
    }

    /// ディスク上の画像ファイルを縮小して読む(ファイルブラウザの絵、BookThumbnailer)。`Data` に読み込まないので、
    /// JPEG なら ImageIO が縮小に要る部分だけを読む。画素数の上限は `decode(_:maxPixelSize:)` と同じ。
    /// 読むのは窓口の読み手(`fileSource(at:)`)。
    static func decode(fileAt url: URL, maxPixelSize: CGFloat, maxFullDecodePixelCount: Int? = nil) -> CGImage? {
        fileSource(at: url).flatMap {
            decode(source: $0, maxPixelSize: maxPixelSize, maxFullDecodePixelCount: maxFullDecodePixelCount)
        }
    }

    /// 開いてある画像の源を縮小して読む(札に焼くコレクションの表紙など。2026-12-18 にまとめた ―― それまでは素の
    /// ImageIO で、画素数の上限を見ず、ImageIO のキャッシュに載せていた)。画素数の上限・キャッシュの扱い・向きは `decode(_:maxPixelSize:)` と同じ。
    static func decode(source: CGImageSource, maxPixelSize: CGFloat, maxFullDecodePixelCount: Int? = nil) -> CGImage? {
        guard hasAcceptablePixelCount(source, maxFullDecodePixelCount: maxFullDecodePixelCount) else { return nil }
        return decodeThumbnail(from: source, maxPixelSize: max(1, maxPixelSize.rounded()))
    }

    /// 縮小を**間引いて読める**形式(2026-09-14 の 2 回目の監査で実測: 16000² の画像の `CGImageSourceCreateThumbnailAtIndex` は
    /// PNG / TIFF / HEIC で数十 MB、無圧縮の BMP は約 2GB)。ここに無い形式は元の大きさぶん展開してから縮小するものとして扱う。
    static let subsamplingTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier, UTType.heic.identifier, UTType.heif.identifier,
    ]

    private static func decodeThumbnail(
        from source: CGImageSource, maxPixelSize: CGFloat, appliesFileOrientation: Bool = true
    ) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: appliesFileOrientation,
            // ImageIO自身のキャッシュには載せない(sourceOptionsのコメント参照)。
            kCGImageSourceShouldCache: false,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// decode(_:maxPixelSize:)の結果をそのままPagePixelBuffer(キャッシュに入れる形)にしたもの。
    /// PageLoaderの通常のページ表示・サムネイルはこちらを使う。
    ///
    /// ■ 上限以下の画像は「サムネイル」経路を通さない(実測に基づく)
    /// `CGImageSourceCreateThumbnailAtIndex`は、縮小が要らない(元画像が上限以下の)画像でも
    /// 一度ImageIO側のビットマップへ完全に展開してから返し、それをこちらがバッファへ描き写す
    /// ので、ピクセルのコピーが2回になる。`CGImageSourceCreateImageAtIndex`が返す遅延デコードの
    /// CGImageを**バッファへ直接描く**と、デコード結果がそのまま描き先へ落ちてコピーが1回減る。
    /// 2500×3600のページで、カラーJPEGは38ms→29ms、カラーPNGは60ms→48ms、グレーJPEGは
    /// 20ms→18ms(合成した検証画像での実測。出力のピクセルは従来と完全に一致)。
    /// マンガのページは大半が上限(pageMaxPixelSize、4096)以下なので、ページ送りのたびに
    /// 払っているデコード時間がそのぶん縮む。
    ///
    /// 縮小が要る(上限を超える)画像は従来どおりサムネイル経路に任せる。ImageIOの縮小は
    /// CoreGraphicsの`.high`補間と同じ結果を同じ時間で返す(実測、ピクセル一致)ため、
    /// 自前で縮小しても得るものが無い。
    ///
    /// ■ EXIFの向き
    /// サムネイル経路は`kCGImageSourceCreateThumbnailWithTransform`で回転を反映してくれるが、
    /// `CGImageSourceCreateImageAtIndex`は反映しない。ヘッダーの向き(1〜8)を読み、描き写す
    /// ときにこちらで同じ変換をかける(orientedDrawing参照)。8方向すべてで従来の結果と
    /// ピクセル一致することを確認済み。
    /// - Parameter orientationOverride: ファイルの向きの指定の**代わりに**使う向き(1〜8。decode(_:maxPixelSize:) の同名の引数)。
    static func decodePixels(_ data: Data, maxPixelSize: CGFloat, orientationOverride: Int? = nil) -> PagePixelBuffer? {
        source(of: data)
            .flatMap { decodePixels(source: $0, maxPixelSize: maxPixelSize, orientationOverride: orientationOverride) }
    }

    /// 上の、開いてある画像の源から読む版(アプリの入れ物の絵: 表紙・札・ページのサムネイル)。
    static func decodePixels(source: CGImageSource, maxPixelSize: CGFloat, orientationOverride: Int? = nil) -> PagePixelBuffer? {
        guard hasAcceptablePixelCount(source) else { return nil }
        let maxPixelSize = max(1, maxPixelSize.rounded())
        let header = header(of: source)
        let image: CGImage
        if let header, CGFloat(max(header.width, header.height)) <= maxPixelSize {
            // kCGImageSourceShouldCacheImmediatelyは付けない(既定のfalse)。ここで先にデコードさせると
            // ImageIO側のビットマップが1枚余計にでき、サムネイル経路より遅くなる(実測: グレーJPEGで
            // 20ms→37ms)。描き写しの中で描き先へ直接デコードさせるのがいちばん速い。
            guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions) else { return nil }
            image = decoded
        } else if orientationOverride == nil {
            // 寸法が取れない・上限を超える: 従来どおりImageIOに縮小(と向きの反映)を任せる。
            return decodeThumbnail(from: source, maxPixelSize: maxPixelSize).flatMap { PagePixelBuffer(rendering: $0) }
        } else {
            // 向きを差し替えるページは、ファイルの指定を当てずに縮小して読み、下でこちらの向きを当てる。
            guard let decoded = decodeThumbnail(from: source, maxPixelSize: maxPixelSize, appliesFileOrientation: false)
            else { return nil }
            image = decoded
        }
        let orientation = orientationOverride ?? header?.properties[kCGImagePropertyOrientation] as? Int ?? 1
        let drawing = orientedDrawing(of: image, orientation: orientation)
        return PagePixelBuffer(
            width: drawing.width, height: drawing.height,
            grayscale: PagePixelBuffer.isGrayscaleWithoutAlpha(image),
            colorSpace: PagePixelBuffer.storageColorSpace(for: image)
        ) { context in
            // 等倍の描き写しなので補間は要らない(PagePixelBuffer(rendering:)と同じ)。
            context.interpolationQuality = .none
            drawing.prepare(context)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    /// 白地の sRGB へ、決めた大きさで描き直す(保存する JPEG の元。JPEG は透明を持てず、そのままだと透明な PNG の地が黒になる)。
    static func flattened(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = opaqueContext(width: width, height: height) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// 透明を持たない sRGB の 8bit の描き先(1 画素 4 バイト。補間は高品質)。保存する JPEG の元・画素の分析に使う。
    static func opaqueContext(width: Int, height: Int, bytesPerRow: Int = 0) -> CGContext? {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        context?.interpolationQuality = .high
        return context
    }

    /// 縦横比を保って長辺を `longSide` にした画素の寸法(拡大もする。どちらの辺も 1 以上)。
    static func pixelSize(
        width: Int, height: Int, longSide: CGFloat, rounding rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero
    ) -> (width: Int, height: Int) {
        let scale = longSide / CGFloat(max(width, height, 1))
        return (max(1, Int((CGFloat(width) * scale).rounded(rule))), max(1, Int((CGFloat(height) * scale).rounded(rule))))
    }

    /// EXIF/TIFFの向き(kCGImagePropertyOrientation、1〜8)を、CoreGraphicsの座標系(原点が左下)
    /// で描き先に適用するための、出力の寸法と描画前の座標変換。`prepare`を呼んだあとで
    /// 元画像を(0, 0, 幅, 高さ)へ描くと、向きを反映した結果になる。
    /// 5〜8は90度の回転を含むため幅と高さが入れ替わる。
    /// OrientationBaking(書き出しで向きを画素へ焼き込む)と PDFExporter(画像の本の PDF 書き出し)も同じ変換を使う。
    static func orientedDrawing(
        of image: CGImage, orientation: Int
    ) -> (width: Int, height: Int, prepare: (CGContext) -> Void) {
        let isSideways = (5...8).contains(orientation)
        return (isSideways ? image.height : image.width, isSideways ? image.width : image.height, {
            applyOrientation(orientation, to: $0, width: CGFloat(image.width), height: CGFloat(image.height))
        })
    }

    /// 幅 `w`・高さ `h` のものを向きの指定どおりに描くための座標変換(PDF のページの `/Rotate` ―― PDFPageGeometry ―― も同じ変換)。
    static func applyOrientation(_ orientation: Int, to context: CGContext, width w: CGFloat, height h: CGFloat) {
        // xとyを入れ替える(対角線での反転)。
        let transpose = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        switch orientation {
        case 2: // 左右反転
            context.translateBy(x: w, y: 0); context.scaleBy(x: -1, y: 1)
        case 3: // 180度回転
            context.translateBy(x: w, y: h); context.rotate(by: .pi)
        case 4: // 上下反転
            context.translateBy(x: 0, y: h); context.scaleBy(x: 1, y: -1)
        case 5: // 左上-右下の対角線で反転
            context.translateBy(x: h, y: w); context.scaleBy(x: -1, y: -1); context.concatenate(transpose)
        case 6: // 時計回りに90度
            context.translateBy(x: 0, y: w); context.rotate(by: -.pi / 2)
        case 7: // 右上-左下の対角線で反転
            context.concatenate(transpose)
        case 8: // 反時計回りに90度
            context.translateBy(x: h, y: 0); context.rotate(by: .pi / 2)
        default: // 1(そのまま)、および未知の値
            break
        }
    }

    /// ヘッダーの項目と、向きを反映する前の寸法。寸法が取れなければ nil。
    static func header(of source: CGImageSource) -> (properties: [CFString: Any], width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (properties, width, height)
    }

    /// 元画像の画素数がmaxSourcePixelCount以下か(decodeのコメント参照)。ヘッダーの解析だけ
    /// なので、デコード本体に比べれば無視できる(かつ、この直後のデコードがImage I/Oの
    /// 内部で同じヘッダーを読む)。寸法が取れないファイルはImage I/Oの判断に任せる
    /// (=従来どおり通す。形式によってプロパティが欠けても読めなくならないように)。
    /// - Parameter maxFullDecodePixelCount: 間引いて読めない形式(`subsamplingTypeIdentifiers` に無い)だけに掛ける、より小さな画素数の上限。
    ///   一覧の絵のように、頼まれていない画像を並べて同時に作る呼び出し側が渡す(nil なら `maxSourcePixelCount` だけ)。
    static func hasAcceptablePixelCount(_ source: CGImageSource, maxFullDecodePixelCount: Int? = nil) -> Bool {
        guard let (_, width, height) = header(of: source) else { return true }
        guard hasAcceptablePixelCount(width: width, height: height) else { return false }
        if let maxFullDecodePixelCount, width * height > maxFullDecodePixelCount,
           !subsamplingTypeIdentifiers.contains((CGImageSourceGetType(source) as String?) ?? "") {
            return false
        }
        return true
    }

    /// 寸法だけの判定(PDF の中の画像のように、CGImageSource の無い画像が使う)。
    static func hasAcceptablePixelCount(width: Int, height: Int) -> Bool {
        // 溢れよけ: 一辺だけで既に上限を超える寸法は掛けずに弾く。
        guard (1...maxSourcePixelCount).contains(width), (1...maxSourcePixelCount).contains(height) else { return false }
        return width * height <= maxSourcePixelCount
    }

    /// 画像全体をデコードせず、ヘッダー部分だけから読み取れる情報(ピクセルサイズ・色空間・
    /// カラープロファイル・アルファチャンネルの有無)。PageLoader.pageImageInfo(at:)
    /// (コンテキストメニュー「情報を見る」、ユーザー要望)向け。colorModel/colorProfileNameは
    /// フォーマットによっては取得できないことがある(その場合nil)。
    struct HeaderInfo {
        /// **見たときの**幅・高さ(向きの指定が 5〜8 ―― 90° 回す ―― なら、ヘッダーの幅と高さを入れ替えたもの。2026-11-23)。
        /// 表示(decodePixels・サムネイル)は向きを反映するので、横長の判定・「情報を見る」・書き出しの寸法もそれに揃える。
        /// 以前は回す前の値で、向き 6 の横長の画像を縦長として見開きに組んでいた。
        let pixelWidth: Int
        let pixelHeight: Int
        /// 例: "RGB"、"Gray"、"CMYK"。
        let colorModel: String?
        /// ICCカラープロファイル名(例: "sRGB IEC61966-2.1")。
        let colorProfileName: String?
        let hasAlpha: Bool
        /// 中身から見た形式の拡張子(`fileExtension(sniffing:)` と同じ。JPEGは"jpg")。名前が中身の形式を表さないページ
        /// (StackNestの本の仮の名前)の「情報を見る」が使う。分からなければnil。
        var sniffedFileExtension: String? = nil
        /// ファイルの向きの指定(1〜8。無ければ 1)。利用者が向きを差し替えたページの寸法を求めるのに使う(PageLoader.pageSize)。
        var orientation: Int = 1
    }

    /// 画像全体をデコードせず、ヘッダー部分だけを読み取る(CGImageSourceCopyPropertiesAtIndexは
    /// フォーマットのヘッダー構造体(JPEGのSOFマーカー、PNGのIHDRチャンク等)だけを解析するため、
    /// 画像の解像度に関わらずほぼ一瞬で終わる)。
    static func headerInfo(of data: Data) -> HeaderInfo? {
        guard let source = source(of: data) else { return nil }
        return headerInfo(from: source)
    }

    /// バイト列の中身から見た画像の形式の拡張子(小文字。JPEGはほかの書き出しと同じく"jpg")。形式が分からなければnil。
    /// 名前が中身の形式を表さないページ(StackNestの本の仮の名前`000001.jpg`。PageLoader.exportableImage参照)に使う。
    static func fileExtension(sniffing data: Data) -> String? {
        guard let source = source(of: data) else { return nil }
        return fileExtension(of: source)
    }

    private static func fileExtension(of source: CGImageSource) -> String? {
        guard let typeID = CGImageSourceGetType(source) as String?, let type = UTType(typeID) else { return nil }
        if type.conforms(to: .jpeg) { return "jpg" }
        return type.preferredFilenameExtension
    }

    /// headerInfo(of:)のファイルURL版。
    ///
    /// フォルダの本(PageSource.file)のように、画像が独立したファイルとして存在する場合に使う。
    /// Dataを経由する版と違い、ファイル全体をメモリへ読み込まない: Image I/Oは必要な範囲だけを
    /// 読み手(`fileSource(at:)`)から逐次読むため、ヘッダーの解析に必要な先頭の数KBしか実際には触らない。
    ///
    /// 経緯: 以前はフォルダの本でも、ページの縦横比を知りたいだけの場面(横長判定。
    /// ViewerViewModel.warmUpWideImageCacheForEntireBookが本を開いた直後に全ページへ行う)で
    /// PageLoader.rawData経由のData(contentsOf:)を使っており、幅と高さを得るためだけに画像
    /// ファイルを丸ごと読み込んでいた。1冊あたりの総読み込み量がページ数×ファイルサイズに
    /// なるため、高解像度スキャンのフォルダ本を開いた直後に大量のディスクI/Oが発生していた。
    static func headerInfo(ofFileAt url: URL) -> HeaderInfo? {
        guard let source = fileSource(at: url) else { return nil }
        return headerInfo(from: source)
    }

    /// ディスク上の画像ファイルの ImageIO の出所。**窓口の読み手(`FileSystem.openForReading`)を直接読み出しの提供役で渡す**
    /// (2026-12-17。以前は `CGImageSourceCreateWithURL` に場所を渡していた)。ImageIO は提供役からも要る範囲だけを読むので、
    /// 手元では読む量は変わらない。ネットワーク上では読み込み層を通る(64KB の区切りで一時の写しへ。残りは裏で取り寄せない)。
    private static func fileSource(at url: URL) -> CGImageSource? {
        guard let file = try? FileSystem.openForReading(url), let provider = readableFileDataProvider(file) else { return nil }
        return CGImageSourceCreateWithDataProvider(provider, sourceOptions)
    }

    /// kCGImageSourceShouldCache: false — Image I/Oにデコード結果を保持させない。
    ///
    /// ヘッダーの問い合わせ(headerInfo)では、そもそもデコード結果を持たせる意味が無い。
    /// decode(_:maxPixelSize:)でも不要で、しかも害がある: 既定(true)のままだと、Image I/Oは
    /// 作ったサムネイルを自前のキャッシュに抱え込み、呼び出し側がCGImageを手放した後も
    /// 本1冊ぶん(実測で30枚、1枚47〜59MB)が居座り続ける。大半はpurgeable(揮発)として
    /// OSが回収できる状態だが、一部は常駐のまま残り、数百MBの差になっていた。
    /// PageLoaderはデコード結果を即座にPagePixelBufferへ描き写して自分で保持するので、
    /// Image I/O側のキャッシュは二重に持つだけで役に立たない。
    static let sourceOptions: CFDictionary =
        [kCGImageSourceShouldCache: false] as CFDictionary

    /// メモリの上の画像の ImageIO の出所(`sourceOptions` で開く)。
    static func source(of data: Data) -> CGImageSource? {
        CGImageSourceCreateWithData(data as CFData, sourceOptions)
    }

    private static func headerInfo(from source: CGImageSource) -> HeaderInfo? {
        guard let (properties, width, height) = header(of: source) else { return nil }
        let orientation = OrientationBaking.orientation(in: properties)
        let isSideways = (5...8).contains(orientation)
        return HeaderInfo(
            pixelWidth: isSideways ? height : width,
            pixelHeight: isSideways ? width : height,
            colorModel: properties[kCGImagePropertyColorModel] as? String,
            colorProfileName: properties[kCGImagePropertyProfileName] as? String,
            hasAlpha: properties[kCGImagePropertyHasAlpha] as? Bool ?? false,
            sniffedFileExtension: fileExtension(of: source),
            orientation: orientation
        )
    }

    /// 画像全体をデコードせず、ヘッダーだけからピクセルサイズを読み取る(EPUB書き出し、
    /// EpubExporterが各ページXHTMLのviewport metaを組み立てるために使う。decode(_:maxPixelSize:)と
    /// 違いフルデコードを伴わないため、書き出し対象の全ページに対して呼んでも軽量)。
    /// headerInfo(of:)の薄いラッパー(ピクセルサイズしか要らない呼び出し元向け)。
    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let info = headerInfo(of: data) else { return nil }
        return (info.pixelWidth, info.pixelHeight)
    }

    /// 画像データをPNGへ変換する(EPUB書き出し用)。
    ///
    /// EpubExporterは元の画像のバイト列をそのまま埋め込むのが基本だが、EPUBに直接入れられない
    /// 形式(WebP・HEIC・BMP・TIFF・AVIF)だけはここでPNGへ変換してから入れる。実測で、
    /// これらはKindle Previewerの変換がエラー(E21019)で失敗するか、EPUBCheckが
    /// 「コア画像形式ではないのに代替が無い」(RSC-032)としてエラーにする。PNGは可逆形式なので、
    /// 変換によって元の画像より画質が落ちることはない(ファイルサイズは大きくなりうる)。
    ///
    /// デコードにdecode(_:maxPixelSize:)を使うのは、EXIFの回転指定をここでも反映させるため。
    static func pngData(from data: Data) -> Data? {
        guard let image = decode(data, maxPixelSize: exportMaxPixelSize) else { return nil }
        return pngData(from: image)
    }

    /// 絵を PNG のバイト列にする(EPUB 書き出しの変換と、PDF から取り出した絵 ―― PDFImageExtractor ―― が使う。2026-12-18 に写しをまとめた。B24)。
    static func pngData(from image: CGImage) -> Data? {
        encodedData(image, type: UTType.png.identifier)
    }

    /// 絵を `type`(UTI)の形式のバイト列にする。`lossyQuality` は非可逆の形式の画質(nil なら ImageIO の既定)。メモリの上で作るので、
    /// 書き出す側は窓口の原子的な `write` で置ける(直接ファイルへ書くと、書き込み途中のファイルを読み手が読みうる)。
    /// PNG・表紙・札・サムネイル・向きの焼き込み・ページ画像の書き出しがそれぞれ写していたものをまとめた(2026-12-18。
    /// .claude/plans/duplicate-implementations-audit-2026-12-18.md の E1)。
    static func encodedData(_ image: CGImage, type: String, lossyQuality: CGFloat? = nil) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = lossyQuality.map { [kCGImageDestinationLossyCompressionQuality: $0] } ?? [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// pixelSize(of:)のファイルURL版(headerInfo(ofFileAt:)の薄いラッパー)。
    static func pixelSize(ofFileAt url: URL) -> (width: Int, height: Int)? {
        guard let info = headerInfo(ofFileAt: url) else { return nil }
        return (info.pixelWidth, info.pixelHeight)
    }
}
