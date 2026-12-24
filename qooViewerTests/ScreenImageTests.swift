import CoreGraphics
import Foundation
import ImageIO
import QuickLookThumbnailing
import Testing
import UniformTypeIdentifiers

@testable import qooViewer

/// 画面に出す絵(`PagePixelBuffer`)と、保存・書き出しに使う絵(元の色のままの `CGImage`)の作り分け
/// (.claude/plans/screen-images-plan-2026-12-22.md)。
///
/// テストでは画面の色空間は決まっていない(`ScreenColorSpace.follow` を呼ばない)ので、どちらの経路を通ったかは画素の形式で見分ける:
/// `PagePixelBuffer` は不透明な絵も透明つき(`premultipliedFirst`)で持ち、ImageIO が返す不透明な絵はそうならない。
@MainActor
struct ScreenImageTests {
    // MARK: - 道具

    /// 左半分と右半分で色の違う絵。
    private static func image(
        _ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB, components: [[CGFloat]] = [[0.9, 0.2, 0.1, 1], [0.1, 0.3, 0.8, 1]],
        alpha: CGImageAlphaInfo = .noneSkipLast, bits: Int = 8
    ) throws -> CGImage {
        let space = try #require(CGColorSpace(name: space))
        let order: CGBitmapInfo = bits == 16 ? .byteOrder16Little : []
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0, space: space,
            bitmapInfo: alpha.rawValue | order.rawValue
        ))
        for (index, components) in components.enumerated() {
            context.setFillColor(try #require(CGColor(colorSpace: space, components: components)))
            context.fill(CGRect(x: index * width / 2, y: 0, width: width / 2, height: height))
        }
        return try #require(context.makeImage())
    }

    private static func cmyk(_ width: Int, _ height: Int) throws -> CGImage {
        try image(width, height, space: CGColorSpace.genericCMYK, components: [[0.1, 0.8, 0.7, 0.1, 1], [0.7, 0.2, 0.1, 0, 1]], alpha: .none)
    }

    /// sRGB・透明つきに描き直した画素。
    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// 画素の差の最大(寸法が違えば 255)。
    private static func difference(_ a: CGImage, _ b: CGImage) throws -> Int {
        guard a.width == b.width, a.height == b.height else { return 255 }
        return zip(try pixels(a), try pixels(b)).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    private static func folder(_ temporary: TemporaryDirectory, _ files: [String: Data]) throws -> URL {
        let folder = temporary.file("book")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }
        return folder
    }

    // MARK: - 保存する絵

    @Test("保存する表紙は、元の色のまま、画面用の作り方と同じ画素で読む(カラー・白黒・透明つき・CMYK・16bit・回したページ)")
    func storedCoverKeepsItsPixels() async throws {
        let temporary = try TemporaryDirectory("screen-cover")
        let files: [String: Data] = [
            "1.png": PixelGrid.encoded(try Self.image(150, 210), as: .png),
            "2.png": PixelGrid.encoded(
                try Self.image(150, 210, space: CGColorSpace.genericGrayGamma2_2, components: [[0.2, 1], [0.8, 1]], alpha: .none), as: .png),
            "3.png": PixelGrid.encoded(
                try Self.image(150, 210, components: [[0.9, 0.2, 0.1, 0.5], [0, 0, 0, 0]], alpha: .premultipliedLast), as: .png),
            "4.jpg": PixelGrid.encoded(try Self.cmyk(150, 210), as: .jpeg),
            "5.png": PixelGrid.encoded(try Self.image(150, 210, bits: 16), as: .png),
        ]
        let folder = try Self.folder(temporary, files)
        let keys = try await FixtureBook.load(folder).pages.map(\.sortKey)
        #expect(keys.count == files.count)
        for key in keys {
            let data = try #require(files[URL(filePath: key).lastPathComponent])
            for rotation in [nil, 90] as [Int?] {
                let cover = try #require(await CoverImageResolver.coverImage(
                    bookAt: folder, snapshot: .init(coverPageKey: key, pageRotations: rotation.map { [key: $0] } ?? [:]),
                    maxPixelSize: 100, cachesPageList: false
                ))
                let screen = try #require(ImageDecoder.decodePixels(
                    data, maxPixelSize: 100, orientationOverride: rotation.map(PageRotation.orientation(for:))
                )?.makeImage())
                #expect(try Self.difference(cover, screen) <= 1, "\(URL(filePath: key).lastPathComponent) \(rotation ?? 0)")
                if key.hasSuffix(".jpg") { #expect(cover.alphaInfo != .premultipliedFirst && screen.alphaInfo == .premultipliedFirst) }
            }
        }
    }

    @Test("白地への描き直しは、決めた大きさで、透明な所を白にする")
    func flattenedMatchesTheOldRedraws() throws {
        let image = try Self.image(200, 100, components: [[0.9, 0.2, 0.1, 1], [0, 0, 0, 0]], alpha: .premultipliedLast)
        for (width, height) in [(200, 100), (80, 40), (160, 90)] {
            let flattened = try #require(ImageDecoder.flattened(image, width: width, height: height))
            #expect(flattened.width == width && flattened.height == height)
            // 以前の 3 か所の描き直し(不透明な描き先へ `.high` で描く)を、白地の上で行ったもの。
            let context = try #require(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            #expect(try Self.difference(flattened, try #require(context.makeImage())) <= 1)
            #expect(try Self.pixels(flattened).suffix(4) == [255, 255, 255, 255])
        }
    }

    @Test("PDF から取り出した JPEG を回すときも、画素数の上限を見る")
    func orientedJPEGRejectsHugeDimensions() throws {
        var data = PageImageFactory.jpeg(number: 1)
        #expect(PDFImageExtractor.jpegMatchingPageAppearance(data, rotation: 90) != nil)
        // 寸法の見出し(SOF0: FF C0 長さ2 精度1 高さ2 幅2)だけを 60000×60000 にする。
        let start = try #require(data.range(of: Data([0xFF, 0xC0]))).lowerBound
        data.replaceSubrange(start + 5..<start + 9, with: [0xEA, 0x60, 0xEA, 0x60])
        #expect(PDFImageExtractor.jpegMatchingPageAppearance(data, rotation: 90) == nil)
    }

    // MARK: - 画面に出す絵

    @Test("拡大用・原寸大も画面に出す形で作る。復号の枠が全部塞がっていても待たない。向きの記録・補正・PDF でも寸法は同じ")
    func enlargedPagesMatchTheOldDecode() async throws {
        let temporary = try TemporaryDirectory("screen-enlarged")
        let data = PixelGrid.encoded(try Self.cmyk(5000, 40), as: .jpeg)
        let book = try await FixtureBook.load(try Self.folder(temporary, ["1.jpg": data]))
        let key = try #require(book.pages.first?.sortKey)
        for (rotation, contrast) in [(nil, false), (90, false), (nil, true)] as [(Int?, Bool)] {
            let loader = PageLoader(
                book: book, contrastCorrectionEnabled: contrast, usesThumbnailDiskCache: false,
                rotationOverrides: rotation.map { [key: $0] } ?? [:]
            )
            _ = await loader.occupyDecodeSlotsForTesting()
            let direct = try #require(ImageDecoder.decode(
                data, maxPixelSize: ImageDecoder.highResolutionMaxPixelSize, orientationOverride: rotation.map(PageRotation.orientation(for:))
            ))
            for image in [try #require(await loader.highResolutionImage(at: 0)), try #require(await loader.actualSizeImage(at: 0))] {
                #expect(image.alphaInfo == .premultipliedFirst && direct.alphaInfo != .premultipliedFirst)
                if contrast {
                    #expect(image.width == direct.width && image.height == direct.height)
                } else {
                    #expect(try Self.difference(image, direct) <= 1)
                }
            }
            await loader.releaseAllResources()
        }

        let pdf = temporary.file("book.pdf")
        try HandWrittenPDF.write([.init(image: Quadrants.jpeg())], to: pdf)
        let loader = PageLoader(book: try await FixtureBook.load(pdf), usesThumbnailDiskCache: false)
        let page = try #require(await loader.pageImage(at: 0))
        let enlarged = try #require(await loader.highResolutionImage(at: 0))
        #expect(Quadrants.corners(of: enlarged) == Quadrants.corners(of: page))
        await loader.releaseAllResources()

        // 埋め込み画像が表示用(4096px)より大きい PDF は、画像の解像度で描き直す。
        let largePDF = temporary.file("large.pdf")
        let embedded = PixelGrid.encoded(try Self.image(5000, 400), as: .jpeg)
        try HandWrittenPDF.write(
            [.init(image: .jpeg(embedded, width: 5000, height: 400), mediaBox: CGRect(x: 0, y: 0, width: 500, height: 40))], to: largePDF)
        let largeLoader = PageLoader(book: try await FixtureBook.load(largePDF), usesThumbnailDiskCache: false)
        #expect(await largeLoader.pageImage(at: 0)?.width == 4096)
        for image in [await largeLoader.highResolutionImage(at: 0), await largeLoader.actualSizeImage(at: 0)] {
            let image = try #require(image)
            #expect(image.width == 5000 && image.height == 400 && image.alphaInfo == .premultipliedFirst)
        }
        await largeLoader.releaseAllResources()
    }

    @Test("表紙は、続けて頼むと同じ CGImage を返す(別物だと SwiftUI が描き直して点滅する)")
    func cachedCoverIsTheSameObject() async throws {
        let temporary = try TemporaryDirectory("screen-same")
        let covers = CollectionCoverStore(folder: DocumentFolder(testRoot: temporary.file("covers")))
        let id = UUID()
        try await covers.write(try Self.image(200, 300), for: id)
        let first = try #require(await covers.cachedImage(for: id, revision: 0, maxPixelSize: 256))
        #expect(await covers.cachedImage(for: id, revision: 0, maxPixelSize: 256) === first)
        #expect(covers.memoryCachedImage(for: id, revision: 0, maxPixelSize: 256) === first)
    }

    @Test("ディスクに控えたサムネイルは、画素も色空間も変わらずに戻る")
    func diskThumbnailKeepsItsColorSpace() async throws {
        let temporary = try TemporaryDirectory("screen-disk")
        let cache = ThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.url))
        await cache.configure(isEnabled: true, maxTotalBytes: 10 * 1024 * 1024, generation: 1)
        let key = ThumbnailDiskCache.BookKey(
            sourceURL: URL(fileURLWithPath: "/books/a"), bookID: "/books/a", contrastCorrectionEnabled: false, maxPixelSize: 240
        )
        let image = try Self.image(120, 200, space: CGColorSpace.displayP3)
        await cache.store(image, bookKey: key, pageID: "p1")
        let restored = try #require(await cache.thumbnail(bookKey: key, pageID: "p1")?.makeImage())
        #expect(restored.colorSpace?.isWideGamutRGB == true)
        #expect(try Self.difference(restored, image) <= 1)
    }

    @Test("テストの中では画面の色空間は決まっていない(結果が画面に左右されない)")
    func screenColorSpaceIsUnsetInTests() {
        #expect(ScreenColorSpace.current == nil)
    }

    @Test("サムネイルの解像度は 120px 刻みで、240〜720px")
    func thumbnailPixelSizeIsBucketed() {
        for (height, expected) in [(80, 240), (120, 240), (121, 360), (200, 480), (320, 720), (900, 720)] as [(CGFloat, CGFloat)] {
            #expect(PageThumbnailImage.pixelSize(forCellHeight: height, scale: 2) == expected)
        }
    }

    // MARK: - QuickLook

    @Test("先に取り消した QuickLook の頼みは nil で戻る(期限は FileSystem.withDeadline のテスト)")
    func aCancelledQuickLookRequestIsNotSent() async throws {
        let temporary = try TemporaryDirectory("screen-quicklook")
        let url = temporary.file("a.png")
        try PageImageFactory.png(number: 1).write(to: url)
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await QuickLookThumbnail.generate(for: url, size: CGSize(width: 64, height: 64), types: .thumbnail) == nil
        }
        #expect(await request.value)
    }

    // MARK: - 表紙を持つ手順

    @Test("表紙は、新しい絵が届くまで前の絵を出し続ける")
    func heldCoverKeepsTheImageUntilTheNextArrives() async throws {
        let small = try Self.image(100, 150), large = try Self.image(200, 300), other = try Self.image(100, 150)
        let held = HeldCover()

        // 最初のフレーム: 1 度だけ覗き、読み込みはその絵をそのまま持つ。
        var peeks = 0
        for _ in 0..<2 { #expect(held.shown("a", tier: 256) { peeks += 1; return small } === small) }
        #expect(peeks == 1)
        var retained: [CGImage] = []
        #expect(await held.load("a", tier: 256, onRetained: { retained.append($0) }) { Issue.record("読み直した"); return nil })
        #expect(held.image === small)
        #expect(retained.count == 1)

        // 段が上がれば読み、下がっても読まない。
        var shownWhileReading: CGImage?
        #expect(await held.load("a", tier: 512) { shownWhileReading = held.image; return large })
        #expect(shownWhileReading === small)
        #expect(await held.load("a", tier: 256) { Issue.record("読み直した"); return nil })
        #expect(held.image === large)

        // 同じ切り方なら同じ物。
        let cropped = held.cropped(large, to: 1, anchor: .center)
        #expect(held.cropped(large, to: 1, anchor: .center) === cropped)
        #expect(held.cropped(large, to: 0.5, anchor: .center) !== cropped)

        // 取り消しでは何も変わらない。読めなかったら false で、前の絵のまま。
        let cancelled = Task { @MainActor in
            await held.load("b", tier: 256) {
                withUnsafeCurrentTask { $0?.cancel() }
                return other
            }
        }
        #expect(await cancelled.value)
        #expect(held.image === large)
        #expect(await held.load("b", tier: 256) { nil } == false)
        #expect(held.image === large)

        // 鍵が変われば読む。捨てた後は前の絵が出ない。
        #expect(await held.load("b", tier: 256) { other })
        #expect(held.image === other)
        held.discard()
        #expect(held.shown("b", tier: 256) { nil } == nil)

        // 読み込みに渡した後は、最初に引いた絵を持ち続けない。
        let adopted = HeldCover()
        #expect(adopted.shown("c", tier: 256) { small } === small)
        #expect(await adopted.load("c", tier: 256) { nil })
        adopted.discard()
        #expect(adopted.shown("c", tier: 256) { nil } == nil)
    }
}
