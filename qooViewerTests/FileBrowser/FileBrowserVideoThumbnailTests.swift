import AVFoundation
import CoreGraphics
import Combine
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import qooViewer

/// ファイルブラウザの動画の絵(段階 7b。Services/FileBrowserThumbnails/)。
///
/// 実物の作り方のうち QuickLook・再タグ付け・Media Extensions(QLVideo)は、結果が入っている QuickLook 拡張と実物の動画に左右されるので自動テストの
/// 対象にしない(qooLibrary と同じ方針。実機で確かめる)。ここで固定するのは、形式の見分け方・寸法の読み方・作り方の
/// 並び・提供役と先に作る役の決まりごとと、AVFoundation で直接作る絵(OS のデコーダで読める合成の mp4 だけ)。作り方は作り物(`ScriptedVideoLoader`)に差し替える。
///
/// **拡張子は必ず mp4 を使う。** mkv の `.movie` への準拠は、mkv を扱うアプリが入っているかで変わる(qooLibrary の CI で落ちた)。
@MainActor
struct FileBrowserVideoThumbnailTests {
    // MARK: - 形式の見分け方

    /// qooLibrary の実機の蔵書にあった、`.mp4` を名乗る Matroska の先頭 32 バイト。
    private static let realMatroskaHeader: [UInt8] = [
        0x1A, 0x45, 0xDF, 0xA3, 0xA3, 0x42, 0x86, 0x81,
        0x01, 0x42, 0xF7, 0x81, 0x01, 0x42, 0xF2, 0x81,
        0x04, 0x42, 0xF3, 0x81, 0x08, 0x42, 0x82, 0x88,
        0x6D, 0x61, 0x74, 0x72, 0x6F, 0x73, 0x6B, 0x61,
    ]

    /// 同じく、健全な mp4 の先頭 16 バイト。
    private static let realISOBMFFHeader: [UInt8] = [
        0x00, 0x00, 0x00, 0x1C, 0x66, 0x74, 0x79, 0x70,
        0x69, 0x73, 0x6F, 0x6D, 0x00, 0x00, 0x02, 0x00,
    ]

    @Test("先頭バイト列でコンテナを見分ける。RIFF の音声を AVI と取り違えない")
    func sniffsContainers() {
        #expect(MediaContainerSniffer.sniff(Self.realMatroskaHeader) == .matroska)
        #expect(MediaContainerSniffer.sniff(Self.realISOBMFFHeader) == .isoBMFF)
        #expect(MediaContainerSniffer.sniff(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("AVI ".utf8)) == .avi)
        #expect(MediaContainerSniffer.sniff(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)) == nil)
        #expect(MediaContainerSniffer.sniff([0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66]) == .asf)
        #expect(MediaContainerSniffer.sniff(Array("FLV".utf8) + [0x01]) == .flv)
        #expect(MediaContainerSniffer.sniff(Array("OggS".utf8) + [0x00, 0x02]) == .ogg)
        #expect(MediaContainerSniffer.sniff(Array(".RMF".utf8) + [0x00, 0x00, 0x00, 0x12]) == .realMedia)
    }

    @Test("短すぎる・無関係なバイト列では nil", arguments: [
        [UInt8](), [0x1A, 0x45, 0xDF], Array("RIFF".utf8), [0x00, 0x00, 0x00, 0x1C, 0x66, 0x74, 0x79],
        Array("hello, this is not a video".utf8),
    ])
    func sniffRejectsTruncatedBytes(_ bytes: [UInt8]) {
        #expect(MediaContainerSniffer.sniff(bytes) == nil)
    }

    @Test("拡張子が実体と合っていれば宣言し直さない。食い違えばシステムの具体的な型を宣言する")
    func declaresContentTypeOnlyOnMismatch() throws {
        #expect(MediaContainer.matroska.contentTypeToDeclare(forFileNamed: "a.MKV") == nil)
        #expect(MediaContainer.isoBMFF.contentTypeToDeclare(forFileNamed: "a.mov") == nil)
        // 実体は mp4 なのに .mkv を名乗る(mp4 の型は OS の標準なので、どの機でも引ける)。
        let declared = MediaContainer.isoBMFF.contentTypeToDeclare(forFileNamed: "video.mkv")
        #expect(declared == UTType(filenameExtension: "mp4"))
        #expect(MediaContainer.isoBMFF.contentTypeToDeclare(forFileNamed: "video")?.identifier == "public.mpeg-4")
    }

    @Test("未知の拡張子は dyn. の型になるが、動画ではないので宣言しない")
    func doesNotDeclareDynamicTypes() throws {
        let synthesized = try #require(UTType(filenameExtension: "zzzznotarealextension"))
        #expect(synthesized.identifier.hasPrefix("dyn."))
        #expect(MediaContainer.concreteMovieType(forExtension: "zzzznotarealextension") == nil)
        #expect(MediaContainer.concreteMovieType(forExtension: "mp4")?.identifier == "public.mpeg-4")
    }

    @Test("ファイルの先頭を読んで見分ける。無い・空のファイルは nil")
    func sniffsFiles() throws {
        let temporary = try TemporaryDirectory("video-sniff")
        let misnamed = temporary.file("misnamed.mp4")
        try Data(Self.realMatroskaHeader).write(to: misnamed)
        #expect(MediaContainerSniffer.sniff(fileAt: misnamed) == .matroska)
        let empty = temporary.file("empty.mp4")
        try Data().write(to: empty)
        #expect(MediaContainerSniffer.sniff(fileAt: empty) == nil)
        #expect(MediaContainerSniffer.sniff(fileAt: temporary.file("missing.mp4")) == nil)
    }

    // MARK: - Matroska の寸法

    /// EBML の構造だけを手で組んだ最小の mkv(`EBML header > Segment(大きさ不明) > Tracks > TrackEntry > Video`)。
    private static func minimalMatroska(width: UInt16, height: UInt16, trackType: UInt8 = 1) -> [UInt8] {
        let pixels: [UInt8] = [0xB0, 0x82, UInt8(width >> 8), UInt8(width & 0xFF),
                               0xBA, 0x82, UInt8(height >> 8), UInt8(height & 0xFF)]
        let video: [UInt8] = trackType == 1 ? [0xE0, 0x80 | UInt8(pixels.count)] + pixels : []
        let entryContent: [UInt8] = [0x83, 0x81, trackType] + video
        let entry: [UInt8] = [0xAE, 0x80 | UInt8(entryContent.count)] + entryContent
        let tracks: [UInt8] = [0x16, 0x54, 0xAE, 0x6B, 0x80 | UInt8(entry.count)] + entry
        return [0x1A, 0x45, 0xDF, 0xA3, 0x84, 0x01, 0x02, 0x03, 0x04] + [0x18, 0x53, 0x80, 0x67, 0xFF] + tracks
    }

    @Test("Matroska の映像トラックの寸法を読む")
    func readsMatroskaDimensions() throws {
        #expect(MatroskaDimensionReader.dimensions(in: Self.minimalMatroska(width: 1920, height: 1080)) == CGSize(width: 1920, height: 1080))
        #expect(MatroskaDimensionReader.dimensions(in: Self.minimalMatroska(width: 1980, height: 808)) == CGSize(width: 1980, height: 808))
        let temporary = try TemporaryDirectory("video-mkv")
        let url = temporary.file("fixture.mkv")
        try Data(Self.minimalMatroska(width: 640, height: 480)).write(to: url)
        #expect(MatroskaDimensionReader.dimensions(of: url) == CGSize(width: 640, height: 480))
    }

    @Test("mkv でない・映像トラックが無い・途中で切れている・大きさが巨大な細工では nil(落ちない)")
    func rejectsBrokenMatroska() {
        #expect(MatroskaDimensionReader.dimensions(in: Array("plain text, not an mkv".utf8)) == nil)
        #expect(MatroskaDimensionReader.dimensions(in: Self.minimalMatroska(width: 1, height: 1, trackType: 2)) == nil)
        #expect(MatroskaDimensionReader.dimensions(in: [0x1A, 0x45, 0xDF, 0xA3, 0x84]) == nil)
        // EBML ヘッダの大きさに 8 バイトの最大値(大きさ不明ではない 0x00FF…FE)を書く。足し算が溢れても落ちないこと。
        let huge: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE, 0x00]
        #expect(MatroskaDimensionReader.dimensions(in: huge) == nil)
        let hugeSegment: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0x80] + [0x18, 0x53, 0x80, 0x67, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE]
            + [0x16, 0x54, 0xAE, 0x6B, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE]
        #expect(MatroskaDimensionReader.dimensions(in: hugeSegment) == nil)
    }

    @Test("Video の途中に読めない要素があっても、そこまでに読めた寸法で答える。その外側が読めなければ nil")
    func keepsValuesReadBeforeABrokenElement() {
        let video: [UInt8] = [0xB0, 0x82, 0x07, 0x80, 0xBA, 0x82, 0x04, 0x38]
        func file(videoTail: [UInt8] = [], entryTail: [UInt8] = []) -> [UInt8] {
            let content = video + videoTail
            let entryContent: [UInt8] = [0x83, 0x81, 1, 0xE0, 0x80 | UInt8(content.count)] + content + entryTail
            let entry: [UInt8] = [0xAE, 0x80 | UInt8(entryContent.count)] + entryContent
            return [0x1A, 0x45, 0xDF, 0xA3, 0x80, 0x18, 0x53, 0x80, 0x67, 0xFF, 0x16, 0x54, 0xAE, 0x6B, 0x80 | UInt8(entry.count)] + entry
        }
        let size = CGSize(width: 1920, height: 1080)
        #expect(MatroskaDimensionReader.dimensions(in: file()) == size)
        // 0xFF は大きさ不明。
        #expect(MatroskaDimensionReader.dimensions(in: file(videoTail: [0xB0, 0xFF])) == size)
        #expect(MatroskaDimensionReader.dimensions(in: file(entryTail: [0xB0, 0xFF])) == nil)
    }

    // MARK: - 作り方の並び

    @Test("最初にできた作り方で止まる。できなければ次を試す。既定は 直接 → QuickLook → 再タグ付け")
    func compositeOrder() async {
        let url = URL(fileURLWithPath: "/nonexistent/clip.mp4")
        let first = ScriptedVideoLoader { _ in nil }
        let second = ScriptedVideoLoader { _ in PageImageFactory.cgImage(number: 3) }
        let third = ScriptedVideoLoader { _ in PageImageFactory.cgImage(number: 4) }
        let image = await CompositeVideoThumbnailLoader(loaders: [first, second, third]).makeThumbnail(for: url, maxPixelSize: 64)
        #expect(image.flatMap { PageColorReader.number(in: $0) } == 3)
        #expect(first.calls.count == 1)
        #expect(second.calls.count == 1)
        #expect(third.calls.isEmpty)

        let loaders = CompositeVideoThumbnailLoader().loaders
        #expect(loaders.count == 3)
        #expect(loaders.first is AssetVideoThumbnailLoader)
        #expect(loaders[1] is QuickLookVideoThumbnailLoader)
        #expect(loaders.last is RetaggedHEVCThumbnailLoader)
    }

    // MARK: - AVFoundation で直接作る

    @Test("絵にする場面は 10 秒と尺の半分の早いほう。尺が分からなければ先頭", arguments: [
        (1.0, 0.5), (3.0, 1.5), (8.0, 4.0), (20.0, 10.0), (300.0, 10.0), (0.0, 0.0), (Double.nan, 0.0),
    ])
    func pictureTimeMatchesTheSystem(_ duration: Double, _ expected: Double) {
        let time = duration.isNaN ? CMTime.indefinite : CMTime(seconds: duration, preferredTimescale: 600)
        #expect(VideoThumbnailer.pictureTime(duration: time).seconds == expected)
    }

    @Test("表示の縦横比で、上下左右を保って作る(横長・縦長・画素が正方形でない)", arguments: [
        (320, 180, 1, 1, 128, 72), (180, 320, 1, 1, 72, 128), (720, 480, 32, 27, 128, 72),
    ])
    func assetLoaderKeepsDisplayAspect(_ w: Int, _ h: Int, _ parH: Int, _ parV: Int, _ shownW: Int, _ shownH: Int) async throws {
        let temporary = try TemporaryDirectory("video-asset")
        let url = temporary.file("clip.mp4")
        try await Self.writeVideo(to: url, width: w, height: h, pixelAspect: (parH, parV))
        let image = try #require(await AssetVideoThumbnailLoader().makeThumbnail(for: url, maxPixelSize: 128))
        #expect(abs(image.width - shownW) <= 1)
        #expect(abs(image.height - shownH) <= 1)
        // 左上の 4 分の 1 だけ赤い絵。
        #expect(Self.isRed(image, x: 0.1, y: 0.1))
        #expect(!Self.isRed(image, x: 0.9, y: 0.1))
        #expect(!Self.isRed(image, x: 0.1, y: 0.9))
    }

    @Test("埋め込みのカバー画像があれば、場面ではなくそれを使う")
    func assetLoaderPrefersEmbeddedArtwork() async throws {
        let temporary = try TemporaryDirectory("video-artwork")
        let url = temporary.file("clip.mp4")
        let artwork = try #require(ImageDecoder.pngData(from: PageImageFactory.cgImage(number: 5)))
        try await Self.writeVideo(to: url, width: 320, height: 180, artwork: artwork)
        let image = await AssetVideoThumbnailLoader().makeThumbnail(for: url, maxPixelSize: 128)
        let covers = AVMetadataItem.metadataItems(
            from: try await AVURLAsset(url: url).load(.metadata), filteredByIdentifier: .iTunesMetadataCoverArt)
        #expect(covers.count == 1, "試験の動画にカバー画像が入っている")
        // 大きさで見分ける(カバーは 8×12、場面は 128×72)。
        #expect(image?.width == PageImageFactory.width)
        #expect(image?.height == PageImageFactory.height)
    }

    @Test("別の形式の拡張子を名乗る動画も、実体の形式で読む。動画でなければ nil")
    func mislabeledVideoIsReadAsItsRealFormat() async throws {
        let temporary = try TemporaryDirectory("video-mislabeled")
        let url = temporary.file("clip.mkv")
        try await Self.writeVideo(to: temporary.file("clip.mp4"), width: 320, height: 180)
        try FileManager.default.moveItem(at: temporary.file("clip.mp4"), to: url)
        let image = try #require(await AssetVideoThumbnailLoader().makeThumbnail(for: url, maxPixelSize: 128))
        #expect(image.width == 128)
        #expect(image.height == 72)
        #expect(Self.isRed(image, x: 0.1, y: 0.1))

        let broken = temporary.file("broken.mkv")
        try Data(Self.realISOBMFFHeader).write(to: broken)
        #expect(await AssetVideoThumbnailLoader().makeThumbnail(for: broken, maxPixelSize: 128) == nil)
    }

    /// 左上の 4 分の 1 だけ赤い、2 秒の H.264 の mp4。**メインの外で書く**(符号化の用意がメインを塞ぐと、同時に走る画面のテストの
    /// 焦点の受け渡しを邪魔しうる)。
    @concurrent nonisolated private static func writeVideo(
        to url: URL, width: Int, height: Int, pixelAspect: (Int, Int) = (1, 1), artwork: Data? = nil
    ) async throws {
        // カバー画像は `.m4v` で書く。`.mp4` は、OS によって iTunes の形(`covr`)で入らない。入れ物はどちらも ISO。
        let writer = try AVAssetWriter(url: url, fileType: artwork == nil ? .mp4 : .m4v)
        if let artwork {
            let item = AVMutableMetadataItem()
            item.identifier = .iTunesMetadataCoverArt
            item.dataType = kCMMetadataBaseDataType_PNG as String
            item.value = artwork as NSData
            writer.metadata = [item]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoPixelAspectRatioKey: [
                AVVideoPixelAspectRatioHorizontalSpacingKey: pixelAspect.0, AVVideoPixelAspectRatioVerticalSpacingKey: pixelAspect.1,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &created)
        let buffer = try #require(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = try #require(CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height / 2))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for frame in 0..<4 {
            #expect(await eventuallyHere { input.isReadyForMoreMediaData })
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 2)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    /// 絵の中の位置(左上が原点、0〜1)が赤いか。
    private static func isRed(_ image: CGImage, x: Double, y: Double) -> Bool {
        let pixel = PixelGrid.pixels(of: image).rgb(Int(Double(image.width) * x), Int(Double(image.height) * y))
        return pixel.0 > 150 && pixel.2 < 100
    }

    // MARK: - 種類

    @Test("動画は名前で決まり、環境設定が OFF なら対象にしない")
    func videoKind() {
        #expect(BookThumbnailer.kind(forName: "clip.mp4", isNavigableFolder: false, isPackage: false, isSymbolicLink: false) == .video)
        #expect(BookThumbnailer.kind(forName: "clip.MOV", isNavigableFolder: false, isPackage: false, isSymbolicLink: false) == .video)
        #expect(BookThumbnailer.kind(
            forName: "clip.mp4", isNavigableFolder: false, isPackage: false, isSymbolicLink: false, includesVideo: false
        ) == nil)
        // 記号リンクは動画でも先のアイコン(2026-09-29)。
        #expect(BookThumbnailer.kind(forName: "clip.mp4", isNavigableFolder: false, isPackage: false, isSymbolicLink: true) == .alias)
        #expect(VideoThumbnailer.isVideoFile("song.mp3") == false)
        #expect(VideoThumbnailer.isVideoFile("noextension") == false)
        #expect(BookThumbnailer.thumbnail(of: URL(fileURLWithPath: "/nonexistent/clip.mp4"), kind: .video, maxPixelSize: 64) == nil)
    }

    // MARK: - 提供役

    private func entry(named name: String, in folder: URL) throws -> FileBrowserEntry {
        try #require(FileBrowserListing.entries(in: folder).first { $0.url.lastPathComponent == name })
    }

    @Test("提供役: 動画の絵を作ってディスクに入れ、別の提供役はディスクから読む。作れなければ覚える")
    func providerMakesVideoThumbnails() async throws {
        let temporary = try TemporaryDirectory("video-provider")
        let folder = try temporary.directory("shelf")
        try Data("not real video bytes".utf8).write(to: folder.appendingPathComponent("ok.mp4"))
        try Data("not real video bytes either".utf8).write(to: folder.appendingPathComponent("broken.mp4"))
        let disk = FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.file("cache")))
        let loader = ScriptedVideoLoader { url in
            url.lastPathComponent == "ok.mp4" ? PageImageFactory.cgImage(number: 6) : nil
        }

        let provider = FileBrowserThumbnailProvider(diskCache: disk, videoLoader: loader)
        let made = try #require(await provider.thumbnail(for: try entry(named: "ok.mp4", in: folder), kind: .video, pixelSize: 128))
        #expect(abs((PageColorReader.number(in: try #require(made.makeImage())) ?? 0) - 6) <= 2)
        #expect(await provider.thumbnail(for: try entry(named: "broken.mp4", in: folder), kind: .video, pixelSize: 128) == nil)
        #expect(await provider.thumbnail(for: try entry(named: "broken.mp4", in: folder), kind: .video, pixelSize: 256) == nil)
        #expect(loader.calls.map(\.lastPathComponent) == ["ok.mp4", "broken.mp4"])

        let another = FileBrowserThumbnailProvider(diskCache: disk, videoLoader: loader)
        #expect(await another.thumbnail(for: try entry(named: "ok.mp4", in: folder), kind: .video, pixelSize: 256) != nil)
        #expect(another.generatedCount == 0)
        #expect(loader.calls.count == 2)
    }

    @Test("提供役: 環境設定の「動画のサムネイルを生成」を写す")
    func providerFollowsPreference() throws {
        let suite = PreferencesSuite()
        let preferences = suite.makePreferences()
        let temporary = try TemporaryDirectory("video-pref")
        let provider = FileBrowserThumbnailProvider(diskCache: FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.file("cache"))))
        provider.connect(preferences: preferences)
        #expect(provider.includesVideo)
        preferences.fileBrowserVideoThumbnailsEnabled = false
        #expect(!provider.includesVideo)
    }

    // MARK: - 先に作る役

    private struct WarmerFixture {
        let temporary: TemporaryDirectory
        let root: URL
        let disk: FileBrowserThumbnailDiskCache
        let loader: ScriptedVideoLoader

        @MainActor
        func warmer(
            protectedPrefixes: [String] = [], isRemote: @escaping @Sendable (URL) -> Bool = { _ in false },
            isDataless: @escaping @Sendable (URL, borrowing FileAccess) -> Bool = { _, _ in false }
        ) -> FileBrowserVideoThumbnailWarmer {
            FileBrowserVideoThumbnailWarmer(
                dependencies: .init(
                    diskCache: disk, loader: loader, isRemote: isRemote, isDataless: isDataless,
                    protectedPrefixes: protectedPrefixes, formatFailureThreshold: 3
                )
            )
        }

        @discardableResult
        func video(_ relativePath: String) throws -> URL {
            let url = root.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not real video bytes \(relativePath)".utf8).write(to: url)
            return url
        }
    }

    private func warmerFixture(_ label: String, result: @escaping @Sendable (URL) -> CGImage? = { _ in
        PageImageFactory.cgImage(number: 1)
    }) throws -> WarmerFixture {
        let temporary = try TemporaryDirectory(label)
        let root = try temporary.directory("favorite")
        return WarmerFixture(
            temporary: temporary, root: root, disk: FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: temporary.file("cache"))),
            loader: ScriptedVideoLoader(result)
        )
    }

    private func sweep(_ warmer: FileBrowserVideoThumbnailWarmer, roots: [URL]) async -> FileBrowserVideoThumbnailWarmer.SweepReport? {
        warmer.update(roots: roots, isEnabled: true)
        await warmer.awaitCurrentSweep()
        return warmer.lastReport
    }

    @Test("先に作る役: シークレットフォルダの中の動画は作らない(一覧は FileSystem に入る前に読む ―― テストの一覧はタスクの値で、FileSystem の中へ届かない)")
    func videoWarmerSkipsSecretFolders() async throws {
        let fixture = try warmerFixture("warm-secret")
        try fixture.video("open.mp4")
        let hidden = try fixture.video("secret/hidden.mp4")
        let warmer = fixture.warmer()
        let secretFolders = SecretFolderStore.Matcher([hidden.deletingLastPathComponent().path])

        let report = await Recording.$secretFoldersForTesting.withValue(secretFolders) {
            await sweep(warmer, roots: [fixture.root])
        }
        #expect(report?.generated.map(\.lastPathComponent) == ["open.mp4"])
        let key = try #require(FileBrowserThumbnailKey.ofVideo(hidden, mountTable: FileSystem.volumes()))
        #expect(await !fixture.disk.contains(key))
    }

    @Test("先に作る役: サブフォルダの動画まで作ってディスクに入れる。作り済みは次の掃引で飛ばす")
    func warmerGeneratesAndSkipsCached() async throws {
        let fixture = try warmerFixture("warm-basic")
        let first = try fixture.video("a.mp4")
        try fixture.video("sub/deeper/b.mp4")
        try Data("text".utf8).write(to: fixture.root.appendingPathComponent("note.txt"))
        let warmer = fixture.warmer()

        let report = try #require(await sweep(warmer, roots: [fixture.root]))
        #expect(report.generated.map(\.lastPathComponent) == ["a.mp4", "b.mp4"])
        let key = try #require(FileBrowserThumbnailKey.ofVideo(first, mountTable: FileSystem.volumes()))
        #expect(await fixture.disk.contains(key))

        warmer.restart()
        await warmer.awaitCurrentSweep()
        #expect(warmer.lastReport?.generated.isEmpty == true)
        #expect(fixture.loader.calls.count == 2)
    }

    @Test("先に作る役: ディスクキャッシュの上限の半分までしか書かない。使用量が半分を超えていれば作らない(2 回目の監査 22)")
    func warmerStaysWithinHalfOfTheCacheLimit() async throws {
        // 以前は上限を知らずに書き続け、刈り込みと作り直しを起動のたびに繰り返した。
        let fixture = try warmerFixture("warm-budget")
        let names = (0..<10).map { "\(Character(UnicodeScalar(UInt8(ascii: "a") + UInt8($0)))).mp4" }
        for name in names { try fixture.video(name) }
        let limit = 10 * 1024 * 1024

        func sweepWithUsage(_ usage: Int, label: String) async throws -> FileBrowserVideoThumbnailWarmer.SweepReport {
            let directory = fixture.temporary.file("cache-\(label)")
            // いまの使用量のぶんの、ほかの絵(刈り込みの上限は超えない)。
            let filler = directory.appendingPathComponent("zz/filler.jpg")
            try FileManager.default.createDirectory(at: filler.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: usage).write(to: filler)
            let cache = FileBrowserThumbnailDiskCache(folder: DocumentFolder(testRoot: directory), configuration: .init(isEnabled: true, maxTotalBytes: limit))
            let warmer = FileBrowserVideoThumbnailWarmer(
                dependencies: .init(
                    diskCache: cache, loader: fixture.loader, isRemote: { _ in false }, isDataless: { _, _ in false },
                    protectedPrefixes: [], formatFailureThreshold: 3
                )
            )
            return try #require(await sweep(warmer, roots: [fixture.root]))
        }

        let full = try await sweepWithUsage(limit / 2, label: "full")
        #expect(full.generated.isEmpty && full.stoppedForCacheBudget, "使用量が上限の半分に届いていれば作らない")
        #expect(fixture.loader.calls.isEmpty)

        // 使用量はディスクの上で確保された量(DiskFootprint)で数えるので、取り分は 1 ブロック(4096 バイト)にする。JPEG は 1 枚でも
        // 数百バイトを超えるので、10 本を作り切る前に取り分を使い切って止まる。
        let almost = try await sweepWithUsage(limit / 2 - 4096, label: "almost")
        #expect(!almost.generated.isEmpty, "取り分があれば作る")
        #expect(almost.generated.count < names.count, "取り分を使い切ったら止める")
        #expect(almost.generated.first?.lastPathComponent == "a.mp4")
        #expect(almost.stoppedForCacheBudget)
    }

    @Test("先に作る役: 1 度も成功しない拡張子は 3 回失敗したらこの掃引では諦める。1 度でも成功した拡張子は諦めない")
    func warmerSkipsFailingFormats() async throws {
        let failing = try warmerFixture("warm-fail") { _ in nil }
        for index in 1...5 { try failing.video("clip\(index).mp4") }
        let failReport = try #require(await sweep(failing.warmer(), roots: [failing.root]))
        #expect(failing.loader.calls.count == 3)
        #expect(failReport.skippedExtensions == ["mp4"])

        let mixed = try warmerFixture("warm-mixed") { url in
            url.lastPathComponent.contains("ok") ? PageImageFactory.cgImage(number: 1) : nil
        }
        for name in ["a.mp4", "b-ok.mp4", "c.mp4", "d.mp4", "e.mp4"] { try mixed.video(name) }
        let mixedReport = try #require(await sweep(mixed.warmer(), roots: [mixed.root]))
        #expect(mixed.loader.calls.count == 5)
        #expect(mixedReport.skippedExtensions.isEmpty)
    }

    @Test("先に作る役: ネットワーク越し・途中のマウント・実体の無いファイル・隠しフォルダは辿らない(失敗とも数えない)")
    func warmerSkipsRemoteDatalessAndHidden() async throws {
        let fixture = try warmerFixture("warm-skip")
        try fixture.video("real.mp4")
        try fixture.video(".hidden/secret.mp4")
        try fixture.video("mounted/remote.mp4")
        for index in 1...4 { try fixture.video("cloud\(index).mp4") }
        let warmer = fixture.warmer(
            isRemote: { $0.lastPathComponent == "mounted" },
            isDataless: { url, _ in url.lastPathComponent.hasPrefix("cloud") }
        )
        let report = try #require(await sweep(warmer, roots: [fixture.root]))
        #expect(fixture.loader.calls.map(\.lastPathComponent) == ["real.mp4"])
        #expect(report.failed.isEmpty)

        let remoteRoot = fixture.warmer(isRemote: { _ in true })
        _ = await sweep(remoteRoot, roots: [fixture.root])
        #expect(fixture.loader.calls.count == 1)
    }

    @Test("先に作る役: 保護下の場所は、よく使う項目そのものがその中にあるときだけ辿る")
    func warmerRespectsProtectedLocations() throws {
        let fixture = try warmerFixture("warm-protected")
        try fixture.video("open.mp4")
        try fixture.video("Desktop/inside.mp4")
        try fixture.video("Desktop/Movies/deeper.mp4")
        let desktop = PlaceKey.trimmingTrailingSlashes(fixture.root.appendingPathComponent("Desktop").path)

        let fromAbove = FileBrowserVideoThumbnailWarmer.videoFiles(
            under: fixture.root, protectedPrefixes: [desktop], isRemote: { _ in false }, secretFolders: .init([])
        )
        #expect(fromAbove.map(\.lastPathComponent) == ["open.mp4"])

        let fromInside = FileBrowserVideoThumbnailWarmer.videoFiles(
            under: fixture.root.appendingPathComponent("Desktop/Movies"), protectedPrefixes: [desktop], isRemote: { _ in false },
            secretFolders: .init([])
        )
        #expect(fromInside.map(\.lastPathComponent) == ["deeper.mp4"])
    }

    @Test("先に作る役: 入れ子のよく使う項目でも 1 本を 1 回だけ。OFF なら動かない。止めたら残りへ進まない")
    func warmerDedupesDisablesAndStops() async throws {
        let fixture = try warmerFixture("warm-stop")
        try fixture.video("a.mp4")
        try fixture.video("sub/b.mp4")
        let nested = fixture.warmer()
        _ = await sweep(nested, roots: [fixture.root, fixture.root.appendingPathComponent("sub")])
        #expect(fixture.loader.calls.map(\.lastPathComponent) == ["a.mp4", "b.mp4"])

        let gated = try warmerFixture("warm-gated")
        try gated.video("a.mp4")
        try gated.video("b.mp4")
        let disabled = gated.warmer()
        disabled.update(roots: [gated.root], isEnabled: false)
        await disabled.awaitCurrentSweep()
        #expect(gated.loader.calls.isEmpty)

        let gate = VideoLoaderGate()
        let stopping = FileBrowserVideoThumbnailWarmer(
            dependencies: .init(
                diskCache: gated.disk, loader: GatedVideoLoader(gate: gate, wrapped: gated.loader),
                isRemote: { _ in false }, isDataless: { _, _ in false }, protectedPrefixes: [], formatFailureThreshold: 3
            )
        )
        stopping.update(roots: [gated.root], isEnabled: true)
        await gate.waitUntilFirstCall()
        stopping.stop()
        gate.open()
        await stopping.awaitCurrentSweep()
        #expect(gated.loader.calls.map(\.lastPathComponent) == ["a.mp4"])
    }

    @Test("先に作る役: 回っている間に対象が続けて変わっても、前の回が終わってから次を始め、最後の対象だけを回る")
    func warmerSweepsOneAtATimeAndEndsWithTheLastRoots() async throws {
        let fixture = try warmerFixture("warm-serial")
        for name in ["first/a.mp4", "skipped/b.mp4", "last/c.mp4"] { try fixture.video(name) }
        let gate = VideoLoaderGate()
        let warmer = FileBrowserVideoThumbnailWarmer(dependencies: .init(
            diskCache: fixture.disk, loader: GatedVideoLoader(gate: gate, wrapped: fixture.loader),
            isRemote: { _ in false }, isDataless: { _, _ in false }, protectedPrefixes: [], formatFailureThreshold: 3
        ))
        func roots(_ name: String) -> [URL] { [fixture.root.appendingPathComponent(name)] }
        warmer.update(roots: roots("first"), isEnabled: true)
        await gate.waitUntilFirstCall()
        warmer.update(roots: roots("skipped"), isEnabled: true)
        warmer.update(roots: roots("last"), isEnabled: true)
        // 止めた回が降りるまで、後の 2 回は列で待つ。
        #expect(warmer.sweeps.tasks.count == 3)
        gate.open()
        await warmer.awaitCurrentSweep()
        #expect(fixture.loader.calls.map(\.lastPathComponent) == ["a.mp4", "c.mp4"])
        #expect(warmer.lastReport?.generated.map(\.lastPathComponent) == ["c.mp4"])
    }

    @Test("先に作る役: 起動してから最初のウインドウが見えるまで始めず、見えたらよく使う項目の中を作る")
    func warmerStartsWhenTheFirstWindowIsShown() async throws {
        let fixture = try warmerFixture("warm-launch")
        try fixture.video("a.mp4")
        let suite = PreferencesSuite()
        let favorites = FavoriteLocationStore(defaults: suite.defaults)
        favorites.add(fixture.root)
        let preferences = suite.makePreferences()
        preferences.fileBrowserFeatureEnabled = true
        preferences.fileBrowserVideoThumbnailsEnabled = true
        preferences.fileBrowserThumbnailCacheEnabled = true
        let warmer = fixture.warmer()
        let hasShownWindow = LaunchCoordinator().hasShownWindow
        warmer.connect(favorites: favorites, preferences: preferences, after: hasShownWindow)
        #expect(warmer.sweeps.isEmpty)
        hasShownWindow.send(true)
        #expect(!warmer.sweeps.isEmpty)
        await warmer.awaitCurrentSweep()
        #expect(warmer.lastReport?.generated.map(\.lastPathComponent).contains("a.mp4") == true)
    }
}

// MARK: - 作り物

/// 呼ばれた URL を控え、決めた結果を返す作り方。
nonisolated final class ScriptedVideoLoader: VideoThumbnailLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URL] = []
    private let result: @Sendable (URL) -> CGImage?

    init(_ result: @escaping @Sendable (URL) -> CGImage?) {
        self.result = result
    }

    var calls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        record(url)
        return result(url)
    }

    // NSLock.lock() は async の本体から呼べない(noasync)ので、同期の関数に閉じ込める。
    private func record(_ url: URL) {
        lock.lock()
        recorded.append(url)
        lock.unlock()
    }
}

/// 「作っている最中」を時間ではなく状態で作るための門。
nonisolated final class VideoLoaderGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var wasCalled = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    private var callWaiters: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in arrive(continuation) }
    }

    func waitUntilFirstCall() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in awaitCall(continuation) }
    }

    func open() {
        lock.lock()
        isOpen = true
        let waiters = gateWaiters
        gateWaiters = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    private func arrive(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        wasCalled = true
        let announce = callWaiters
        callWaiters = []
        if isOpen {
            lock.unlock()
            announce.forEach { $0.resume() }
            continuation.resume()
            return
        }
        gateWaiters.append(continuation)
        lock.unlock()
        announce.forEach { $0.resume() }
    }

    private func awaitCall(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if wasCalled {
            lock.unlock()
            continuation.resume()
            return
        }
        callWaiters.append(continuation)
        lock.unlock()
    }
}

nonisolated struct GatedVideoLoader: VideoThumbnailLoading {
    let gate: VideoLoaderGate
    let wrapped: any VideoThumbnailLoading

    func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        await gate.pass()
        return await wrapped.makeThumbnail(for: url, maxPixelSize: maxPixelSize)
    }
}
