import CoreGraphics
import Foundation
import Testing
import ZIPFoundation

@testable import qooViewer

/// 窓口の読み手 `ReadableFile`(`FileSystem.openForReading`)で、手元の書庫・PDF・画像を読む(ファイルシステムの共通部品化の
/// 計画の表 2 の 17。2026-12-17 まで、手元の 7z・rar はパッケージに、PDF は CoreGraphics に、画像は ImageIO に場所を渡していた)。
///
/// 比べる相手は、読み手を通らない読み方: 書庫はパッケージのメモリから開く口(`init(data:)` ―― 伸長は同じパッケージ)、PDF は
/// `CGPDFDocument(url)`、画像はファイルを丸ごと読んだ `Data`。
struct ReadableFileTests {

    nonisolated static let localReadFixturePaths: [String] = Fixtures.manifest.fixtures.keys
        .filter { [ArchiveKind.sevenZip, .rar].contains(archiveKind(forFileName: $0)) || $0.hasSuffix(".pdf") }
        .sorted()

    @Test("手元の 7z・rar・PDF は窓口の読み手で読み、ページの一覧・中身・描画が読み手を通らない読み方と同じ",
          arguments: localReadFixturePaths)
    func localReadsGoThroughReader(path: String) throws {
        let url = Fixtures.url(path)
        if path.hasSuffix(".pdf") {
            let viaReader = try #require(openPDFDocument(at: url))
            let viaURL = try #require(CGPDFDocument(url as CFURL))
            #expect(viaReader.numberOfPages == viaURL.numberOfPages)
            for number in stride(from: 1, through: viaURL.numberOfPages, by: 1) {
                #expect(render(viaReader.page(at: number)) == render(viaURL.page(at: number)), "\(number) ページ目")
            }
            return
        }
        let kind = try #require(archiveKind(forFileName: url.lastPathComponent))
        let bytes = try Data(contentsOf: url)
        let fromMemory: ArchiveReading? = switch kind {
        case .sevenZip: try? SevenZipArchiveReader(data: bytes)
        case .rar: try? RarArchiveReader(data: bytes)
        case .zip: nil
        }
        let viaReader = try? makeArchiveReader(for: url)
        #expect((viaReader == nil) == (fromMemory == nil), "開けるかどうか")
        guard let viaReader, let fromMemory else { return }
        let paths = try fromMemory.listFilePaths()
        #expect(try viaReader.listFilePaths() == paths)
        #expect(try viaReader.entriesInArchiveOrder() == fromMemory.entriesInArchiveOrder())
        for path in paths {
            #expect((try? viaReader.data(at: path)) == (try? fromMemory.data(at: path)), "\(path)")
        }
    }

    nonisolated static let imageFixturePaths: [String] = Fixtures.manifest.fixtures.keys
        .filter { $0.hasPrefix("images/") }
        .sorted()

    @Test("画像ファイルの寸法とサムネイルは窓口の読み手で読み、ファイルを丸ごと読んだときと同じ", arguments: imageFixturePaths)
    func localImageHeaderGoesThroughReader(path: String) throws {
        let url = Fixtures.url(path)
        let bytes = try Data(contentsOf: url)
        let viaReader = try #require(ImageDecoder.headerInfo(ofFileAt: url))
        let fromData = try #require(ImageDecoder.headerInfo(of: bytes))
        #expect(viaReader.pixelWidth == fromData.pixelWidth && viaReader.pixelHeight == fromData.pixelHeight)
        #expect(viaReader.orientation == fromData.orientation && viaReader.hasAlpha == fromData.hasAlpha)
        let thumbnail = try #require(ImageDecoder.decode(fileAt: url, maxPixelSize: 64))
        let fromDataThumbnail = try #require(ImageDecoder.decode(bytes, maxPixelSize: 64))
        #expect(thumbnail.width == fromDataThumbnail.width && thumbnail.height == fromDataThumbnail.height)
    }

    nonisolated static let zipFixturePaths: [String] = Fixtures.manifest.fixtures.keys
        .filter { archiveKind(forFileName: $0) == .zip }
        .sorted()

    @Test("書き終えた zip の確かめが数える項目の数は、自前の zip の読み手でも ZIPFoundation と同じ", arguments: zipFixturePaths)
    func zipVerificationCountsWithOwnReader(path: String) throws {
        let url = Fixtures.url(path)
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) } catch { return }  // ZIPFoundation が開けない zip は数えない
        var expected = 0
        for _ in archive { expected += 1 }
        #expect(try makeArchiveReader(kind: .zip, url: url).entriesInArchiveOrder().count == expected)
    }

    @Test("取っ手の read は全体と範囲を写像せずに返し、範囲はファイルの終わりで短く、無いファイルは notFound")
    func readReturnsWholeAndRange() throws {
        let folder = try TemporaryDirectory("readable-read")
        let url = folder.file("bytes.bin")
        let bytes = Data((0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        try bytes.write(to: url)
        func read(_ url: URL, _ range: Range<UInt64>? = nil) -> Result<Data, ItemProblem> {
            FileSystem.onCurrentThread { access in Result { () throws(ItemProblem) in try access.read(url, range: range) } }
        }
        #expect(read(url) == .success(bytes))
        #expect(read(url, 100..<300) == .success(bytes.subdata(in: 100..<300)))
        #expect(read(url, 9_990..<20_000) == .success(bytes.subdata(in: 9_990..<10_000)))
        #expect(read(url, 20_000..<20_016) == .success(Data()))
        #expect(read(folder.file("missing.bin")) == .failure(.notFound))
        #expect(read(folder.file("missing.bin"), 0..<16) == .failure(.notFound))
    }

    nonisolated static let videoFixturePaths: [String] = Fixtures.manifest.fixtures.keys
        .filter { $0.hasPrefix("video/") }
        .sorted()

    @Test("動画の形式の見分けと寸法(先頭の範囲の読み)は、ネットワーク扱いのボリュームでも読み込み層から同じ答え", arguments: videoFixturePaths)
    func headerReadsUseStagingOnNetworkVolume(path: String) throws {
        let folder = try TemporaryDirectory("readable-video")
        let url = folder.file((path as NSString).lastPathComponent)
        try FileManager.default.copyItem(at: Fixtures.url(path), to: url)
        func answers() -> (MediaContainer?, CGSize?, CGSize?) {
            FileSystem.onCurrentThread { access in
                let container = MediaContainerSniffer.sniff(fileAt: url, access: access)
                let matroska = MatroskaDimensionReader.dimensions(of: url, access: access)
                let other = container.flatMap { VideoContainerDimensionReader.displaySize(of: url, container: $0, access: access) }
                return (container, matroska, other)
            }
        }
        let local = answers()
        #expect(!NetworkVolumeReading.usesStagedReading(for: url))
        NetworkVolumeReading.treatAsRemoteForTesting(folder.url)
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(folder.url) }
        #expect(NetworkVolumeReading.usesStagedReading(for: url))
        let remote = answers()
        #expect(remote.0 == local.0 && remote.1 == local.1 && remote.2 == local.2)
        #expect(local.0 != nil)
    }

    /// 1 ページを 64×64 の RGBA に描いたバイト列(同じ PDF なら同じになる)。
    private func render(_ page: CGPDFPage?) -> Data? {
        guard let page else { return nil }
        let side = 64
        var pixels = Data(count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: CGRect(x: 0, y: 0, width: side, height: side),
                                                         rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return true
        }
        return drawn ? pixels : nil
    }
}
