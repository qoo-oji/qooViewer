import Accelerate
import CoreGraphics
import Foundation
import Synchronization

/// デコード済みのページ画像を、`CGImage`ではなく**生のピクセルのバイト列**として保持するための箱。
/// PageLoaderのメモリキャッシュ(NSCache)に入るのはこの型で、表示のたびに
/// `makeImage()`で使い捨ての`CGImage`を作って渡す。
///
/// ■ なぜCGImageをそのままキャッシュしないのか(実測に基づく)
/// ImageIOがデコードした`CGImage`を画面に出すと、そのピクセル(幅×高さ×4バイト)に加えて
/// 同じ大きさのコピーが**2つ**作られる:
///   - CoreAnimationがGPUへ送るためのテクスチャ
///   - CoreAnimationが`CGDataProviderCopyData`で取り出す中間コピー(`vmmap`で"CG raster data")
/// しかもこの2つは、ページが画面から外れても**その`CGImage`が生きている限り残り続ける**。
/// キャッシュがCGImageを抱えたままだと、一度でも表示したページは実際には3倍のメモリを
/// 占め続ける(2500×3619のページで36MBのはずが108MB。4233×6050の本を8ページ送っただけで
/// アプリ全体が1GBを超えた)。NSCacheのコスト上限は1倍で数えているため、上限として機能
/// していなかった。
///
/// 実測した回避策のうち、最も効いたのがこの方式:
///   - キャッシュにはピクセルのバイト列(`Data`)だけを持つ(1倍)
///   - 表示には、そのバイト列を`CGDataProvider(data:)`で包んだ`CGImage`をその都度作る。
///     バイト列は共有され、コピーは発生しない
///   - CoreAnimationは`CGDataProvider(data:)`のバイト列を直接読めるため"CG raster data"の
///     コピーを作らない。テクスチャは作るが、それは使い捨ての`CGImage`に紐づくので、
///     ページが画面から外れてその`CGImage`が解放されると一緒に消える
/// 結果、キャッシュ済みで非表示のページ1枚あたり 108MB → 36MB になる(ImageIOが
/// purgeableゾーンに置くデコード直後のビットマップは、描き写しが済んだ時点で解放される)。
///
/// ■ ピクセル形式
/// CoreAnimationがそのまま使える形式に揃える。
///   - カラー: 8bit×4、BGRA(`premultipliedFirst` + `byteOrder32Little`)。色空間は出す画面のもの
///     (matchScreen)。**保存・書き出し・計算に使う絵は画面に合わせない**(ImageDecoder.decode の `CGImage`。PDF のページは `display: nil`)
///   - グレースケール: 8bit×1。ImageIOは白黒JPEGを1バイト/画素で返してくるので、
///     4バイトに広げずそのまま保持する(白黒の本では1/4で済む)。以前のキャッシュの
///     コスト計算は一律`幅×高さ×4`だったため、白黒の本ではキャッシュの1/4しか使えていなかった
///
/// nonisolated / @unchecked Sendable: PageLoader(actor)の外のデコードタスクで作られ、
/// actorの中のNSCacheに入り、MainActorのViewModel/Viewで`makeImage()`される。
/// 保持しているのはinit後に変更されない値だけなので、スレッド間で共有して安全。
nonisolated final class PagePixelBuffer: @unchecked Sendable {
    let width: Int
    let height: Int
    private let bytesPerRow: Int
    private let bitsPerPixel: Int
    private let colorSpace: CGColorSpace
    private let bitmapInfo: CGBitmapInfo
    /// ピクセル本体。`mmap`で確保した領域を`NSData(bytesNoCopy:length:deallocator:)`で包んだもの
    /// (解放時に`munmap`される。makePixelStorage参照)。
    ///
    /// ■ なぜmallocではなくmmapか(実測に基づく)
    /// `NSMutableData(length:)`や`Data(count:)`(=malloc)で確保した数十MBのバッファは、
    /// **解放してもプロセスの実メモリ(footprint)から減らない**。libmallocは大きなブロックを
    /// 次の確保に使い回すため手元に溜め込み、`malloc_zone_pressure_relief`を呼んでも
    /// 返さなかった(10枚×56MBを確保→解放しても562MBのまま)。本を閉じてもアクティビティ
    /// モニタの数字が戻らない原因がこれだった。`mmap`で確保して`munmap`で返せば、
    /// 解放した瞬間にOSへ戻る(同じ実験で562MB→1.9MB)。
    ///
    /// `NSData`のまま`CGDataProvider(data:)`へ渡すので、表示用のCGImageを作るときにも
    /// コピーは起きない(`CGDataProvider`は参照を保持するだけ)。
    private let pixels: NSData

    /// NSCacheのコストに使う、実際に占めているバイト数。
    var byteCount: Int { pixels.length }

    /// `image`のピクセルを描き写して作る。描き写しは1回だけで、以後`image`は不要になる
    /// (呼び出し側が手放せば、ImageIOのビットマップはそこで解放される)。
    ///
    /// CPUコストはメモリコピー相当(36MBで十数ms)。PageLoaderはこれをデコードと同じ
    /// バックグラウンドタスクの中で行うので、表示の待ち時間には実質乗らない。
    convenience init?(rendering image: CGImage) {
        let isGray = Self.isGrayscaleWithoutAlpha(image)
        self.init(
            width: image.width, height: image.height, grayscale: isGray, colorSpace: Self.storageColorSpace(for: image)
        ) { context in
            // 等倍の描き写しなので補間は要らない(ピクセルをそのまま運ぶ)。
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    /// 空のバッファを確保し、`draw`にそのバッファを描画先とするCGContextを渡して中身を描かせる。
    /// PDFのページ描画(PageLoader.renderPDFPixels)のように「CGImageを経由せず直接描ける」
    /// 場合に使う。CGImageを一度作ってから描き写すより、ビットマップ1枚ぶんの確保と
    /// コピーを省ける(4096pxのPDFページなら最大95MB)。
    ///
    /// - Parameters:
    ///   - grayscale: trueなら8bitグレー1チャンネル、falseならBGRA 8bit×4。
    ///   - colorSpace: 描画先の色空間。nil、または受け付けられない種類なら
    ///     グレーはデバイスグレー、カラーはsRGBにする。描き終えたカラーは画面の色空間へ変換する(matchScreen)。
    ///   - display: 画面の色空間。画面に出さない絵はnilを渡す。
    ///   - draw: 描画先のCGContext(原点が左下の、CoreGraphics標準の座標系)。
    init?(
        width: Int,
        height: Int,
        grayscale: Bool,
        colorSpace requestedColorSpace: CGColorSpace? = nil,
        display: CGColorSpace? = ScreenColorSpace.current,
        draw: (CGContext) -> Void
    ) {
        guard width > 0, height > 0 else { return nil }

        let bitmapInfo: CGBitmapInfo
        let bytesPerPixel: Int
        // 色空間の候補。先頭から順に試し、CGContextが受け付けたものを使う。
        let colorSpaceCandidates: [CGColorSpace]
        if grayscale {
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
            bytesPerPixel = 1
            colorSpaceCandidates = [requestedColorSpace, CGColorSpaceCreateDeviceGray()].compactMap { $0 }
        } else {
            bitmapInfo = CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
            bytesPerPixel = 4
            colorSpaceCandidates = [requestedColorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        }
        // 行の先頭を16バイト境界に揃える(CoreGraphics/CoreAnimationが速い経路を使える)。
        let bytesPerRow = (width * bytesPerPixel + 15) / 16 * 16

        // mmapはゼロ埋めの領域を返す。CGContextはここへ直接描く。
        // ピクセル領域を`mmap`で確保し、解放時に`munmap`される`NSData`として返す(pixelsのコメント参照)。
        // 確保に失敗した場合(アドレス空間の枯渇など)はnil。
        let makePixelStorage: NSData?
        let byteCount = bytesPerRow * height
        if byteCount > 0,
           let raw = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
           raw != MAP_FAILED {
            Self.liveStorage.withLock { $0[UInt(bitPattern: raw)] = Self.LiveStorage(byteCount: byteCount) }
            makePixelStorage = NSData(bytesNoCopy: raw, length: byteCount) { pointer, length in
                _ = Self.liveStorage.withLock { $0.removeValue(forKey: UInt(bitPattern: pointer)) }
                munmap(pointer, length)
            }
        } else {
            makePixelStorage = nil
        }
        guard let pixels = makePixelStorage else { return nil }
        var usedColorSpace: CGColorSpace?
        for candidate in colorSpaceCandidates {
            guard let context = CGContext(
                data: UnsafeMutableRawPointer(mutating: pixels.bytes),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: candidate,
                bitmapInfo: bitmapInfo.rawValue
            ) else { continue }
            draw(context)
            usedColorSpace = candidate
            break
        }
        guard var colorSpace = usedColorSpace else { return nil }
        if !grayscale, let display {
            var buffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(mutating: pixels.bytes),
                height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow
            )
            // 描き終えたカラーの画素を、同じ領域の上で画面の色空間へ変換する。変換したら true。
            //
            // ■ カラーを画面の色空間へ変換しておく理由(2026-12-22 の実測)
            // 画面と違う色空間の画像を出すと、CoreAnimationが表示のたびに1ページ分の複製を作って変換する。その最中に先読みの
            // デコードが重なると、CoreGraphicsの共通のキャッシュ(32枠)に変換用の複製が残り、本を閉じても戻らなかった
            // (1枚17MBのページで最大27枚)。画面に合わせておけばどちらも作られず、画面に届く画素の値は同じ。
            // 広色域のページは、画面が広色域でなければ変換しない(広色域の画面へウインドウを移したとき、色が狭いまま残る)。
            //
            // ■ 画面の色空間のコンテキストへ直接描かない理由
            // CoreGraphicsの描画に変換させると1スレッドで、8000pxのページに110ms掛かる(ここなら写しを含めて26ms、結果の画素は
            // 同じ)。描き先の色空間で変わる半透明の重なり(PDF・アイコンのバッジ)も、描き終えてから変換すれば変わらない。
            let matchScreen: Bool
            matchScreen: do {
                let source = colorSpace
                guard display != source, display.model == .rgb, display.isWideGamutRGB || !source.isWideGamutRGB,
                      let sourceFormat = vImage_CGImageFormat(
                          bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: source, bitmapInfo: bitmapInfo),
                      let displayFormat = vImage_CGImageFormat(
                          bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: display, bitmapInfo: bitmapInfo),
                      let converter = try? vImageConverter.make(sourceFormat: sourceFormat, destinationFormat: displayFormat),
                      // 同じ領域で動けない組(画面やページのプロファイル次第)は変換せず、元の色のまま CoreAnimation に任せる。
                      vImageConverter_MustOperateOutOfPlace(converter, &buffer, &buffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                else { matchScreen = false; break matchScreen }
                matchScreen = vImageConvert_AnyToAny(converter, &buffer, &buffer, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
            if matchScreen { colorSpace = display }
        }

        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.bitsPerPixel = bytesPerPixel * 8
        self.colorSpace = colorSpace
        self.bitmapInfo = bitmapInfo
        self.pixels = pixels
    }

    /// このバッファを縮小した新しいバッファ(長辺が`maxPixelSize`以下)を作る。既にそれ以下なら
    /// 自分自身を返す(拡大はしない。ImageIOのサムネイル生成も拡大はしないので、それと揃える)。
    ///
    /// PageLoaderが、表示用のページ画像(imageCache)が既にあるページのサムネイルを、元の
    /// ファイルを読み直してデコードし直す代わりに、そのページ画像から作るために使う。
    /// 2500×3600のページから720pxを作るのに3〜7ms(グレー/カラー)で、元ファイルからの
    /// デコード(JPEGで20ms、PNGで30〜50ms)より一桁近く速く、書庫の展開(actorで直列)も
    /// 通らない。`.high`補間はImageIOのサムネイル縮小と同じ結果になる(ImageDecoder.decodePixelsの
    /// コメント参照)ので、見た目も元ファイルから作った場合と変わらない。
    func downscaled(toFit maxPixelSize: CGFloat) -> PagePixelBuffer? {
        guard CGFloat(max(width, height)) > maxPixelSize else { return self }
        // 端数は切り捨てる(ImageIOのサムネイル生成と同じ丸め方。元ファイルから作った場合と
        // 寸法を揃え、同じページのサムネイルが経路によって1px違うことのないようにする)。
        let (targetWidth, targetHeight) = ImageDecoder.pixelSize(
            width: width, height: height, longSide: maxPixelSize, rounding: .down
        )
        guard let source = makeImage() else { return nil }
        defer { Self.didReadPixels(of: source) }
        return PagePixelBuffer(
            width: targetWidth, height: targetHeight, grayscale: bitsPerPixel == 8, colorSpace: colorSpace
        ) { context in
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        }
    }

    /// このバッファを参照する`CGImage`を作る(ピクセルのコピーは行わない)。
    ///
    /// 返る`CGImage`は呼び出し側が必要な間だけ持つこと。表示に使った`CGImage`を手放すと、
    /// CoreAnimationがそれ用に作ったテクスチャも一緒に解放される(型コメント参照)。
    /// 同じバッファから何度作っても、バイト列は1つのまま共有される。
    func makeImage() -> CGImage? {
        Self.liveStorage.withLock { $0[UInt(bitPattern: pixels.bytes)]?.isReread = false }
        guard let provider = CGDataProvider(data: pixels) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: bitsPerPixel,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // MARK: - フットプリントに数えられていない量(リソースモニタ)

    private struct LiveStorage {
        var byteCount: Int
        /// 画面表示の側と共有された後で、アプリが画素を読んだ(`didReadPixels`)。読んだ領域は、共有のままフットプリントに戻る。
        var isReread = false
    }

    /// いまあるすべてのピクセル領域(鍵は先頭のアドレス)。
    private static let liveStorage = Mutex<[UInt: LiveStorage]>([:])

    /// `image` の画素を、アプリが読んだ。`makeImage` で作った絵だけを渡す(ほかの絵は、ここで画素の複製ができる)。まだ共有されていなければ、読んでも何も変わらない。
    static func didReadPixels(of image: CGImage) {
        guard let data = image.dataProvider?.data else { return }
        let address = UInt(bitPattern: CFDataGetBytePtr(data))
        guard isShared(at: address) else { return }
        liveStorage.withLock { $0[address]?.isReread = true }
    }

    /// ピクセル領域のうち、メモリに残っているのにフットプリントに数えられていない量。
    ///
    /// 画面と同じ色空間の絵を出すと、CoreAnimation は複製を作らずに領域を画面表示の側と共有し、カーネルはその領域をこのプロセスの
    /// フットプリントから外す(画面から外しても戻らない。2026-12-24 の実測、macOS 27.2: 16.8MB のページを 20 枚出すと 347 → 12MB)。
    /// 見分けは領域の共有の種類。`VM_REGION_EXTENDED_INFO` の量・`mach_vm_page_range_query`・`mincore` には差が出ない。
    /// サムネイル・見開きの結合のために読み直した領域は、共有のままフットプリントに戻るので数えない(`LiveStorage.isReread`)。
    /// - Parameter address: 渡せば、その領域だけを数える(テスト用)。
    static func bytesOutsideFootprint(at address: UInt? = nil) -> Int {
        liveStorage.withLock { $0 }.filter { address == nil || $0.key == address }.reduce(0) { $0 + (!$1.value.isReread && isShared(at: $1.key) ? $1.value.byteCount : 0) }
    }

    /// `address` を含む領域が、ほかと共有されているか。解放済みなら false(カーネルは次の領域を答えるので、始まりを確かめる)。
    static func isShared(at address: UInt) -> Bool {
        var start = mach_vm_address_t(address)
        var size: mach_vm_size_t = 0
        var info = vm_region_top_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_region_top_info_data_t>.size / MemoryLayout<integer_t>.size)
        var object: mach_port_t = 0
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                mach_vm_region(mach_task_self_, &start, &size, VM_REGION_TOP_INFO, $0, &count, &object)
            }
        }
        return status == KERN_SUCCESS && start <= mach_vm_address_t(address)
            && [SM_COW, SM_SHARED, SM_TRUESHARED].contains(Int32(info.share_mode))
    }

    // MARK: - 形式の判定

    /// 1バイト/画素のまま保持してよい画像か(8bitグレースケール・アルファ無し)。
    /// ImageDecoder.decodePixelsも同じ判定で描き先を決めるため、privateにしていない。
    static func isGrayscaleWithoutAlpha(_ image: CGImage) -> Bool {
        guard image.bitsPerPixel == 8, image.bitsPerComponent == 8,
              image.colorSpace?.model == .monochrome
        else { return false }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        default: return false
        }
    }

    /// `image`を描き写す先の色空間。グレースケール(isGrayscaleWithoutAlpha)なら元の色空間
    /// (ビットマップコンテキストに使えない種類なら、指定init側でデバイスグレーへ落ちる)。
    /// カラーは、元がRGB系ならそのまま(色を変えないため)、それ以外(CMYK・Lab・インデックス
    /// カラー等)はsRGBへ変換する。ImageDecoder.decodePixelsも同じ判定を使う。
    static func storageColorSpace(for image: CGImage) -> CGColorSpace? {
        if isGrayscaleWithoutAlpha(image) {
            return image.colorSpace
        }
        if let colorSpace = image.colorSpace, colorSpace.model == .rgb {
            return colorSpace
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
}
