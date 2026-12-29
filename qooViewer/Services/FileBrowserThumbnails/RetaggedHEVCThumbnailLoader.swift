import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import VideoToolbox

/// `hev1` の HEVC から絵を作る(改善要望7 段階 7b、2026-09-14。qooLibrary の同名の型を写したもの)。
/// **元のファイルは 1 バイトも書き換えない。**
///
/// ■ なぜ要るのか(qooLibrary の実機の蔵書で踏んだ)
/// HEVC を mp4 に入れるときのサンプルエントリのタグは 2 通りある。`hvc1`(パラメータセットはサンプルエントリにある)は
/// Apple のメディアスタックで再生も絵もできる。`hev1`(ビットストリームの中にもある)は仕様上正しいが、AVFoundation が
/// **入口で断る**ので、QuickLook も Finder も絵を作れない(102 を 0.02〜0.04 秒で返す)。ffmpeg の libx265 の mp4 は
/// 既定で `hev1` を付けるので、動画を集めていれば普通に出会う。
///
/// ■ どう避けるか
/// 「復号できない」のではなく「タグを見て断られている」だけだった。`hvcC` には VPS/SPS/PPS が揃っている。
/// 1. `AVAssetReaderTrackOutput(track:, outputSettings: nil)`(復号しない素通し)でキーフレームを取り出す
///    (`decodable=false` のトラックでも読める)
/// 2. 元の format description の extensions(`hvcC` を含む)をそのまま使い、subtype だけ `hvc1` で作り直す
/// 3. 同じデータに新しい description を付けたサンプルを組み、`VTDecompressionSession` に渡す(VideoToolbox は受け付ける)
///
/// QuickLook が失敗したときだけ働く(`CompositeVideoThumbnailLoader`)。
nonisolated struct RetaggedHEVCThumbnailLoader: VideoThumbnailLoading {
    private let timeoutSeconds: Double
    /// キーフレームを探して読むサンプルの数の上限。
    private let keyframeScanLimit: Int

    /// 探し始める位置(尺に対する割合と、その上限の秒)。冒頭は黒い画面やロゴのことが多い。
    static let seekFraction = 0.1
    static let seekCapSeconds = 120.0

    init(timeoutSeconds: Double = VideoThumbnailer.timeoutSeconds, keyframeScanLimit: Int = 600) {
        self.timeoutSeconds = timeoutSeconds
        self.keyframeScanLimit = keyframeScanLimit
    }

    /// AVFoundation が入口で断るタグ → VideoToolbox が受け付けるタグ。**実測で確かめた組み合わせだけ**
    /// (Dolby Vision の `dvhe`/`dvh1` も同じ関係だが、確かめるファイルが無いので入れていない)。
    private static let retagTable: [FourCharCode: CMVideoCodecType] = [
        Array("hev1".utf8).reduce(FourCharCode(0)) { ($0 << 8) | FourCharCode($1) }: kCMVideoCodecType_HEVC,
    ]

    @concurrent func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        // 1 本の異常なファイルで同時実行の枠をふさがないよう、QuickLook の経路と同じ上限を付ける。
        try? await FileSystem.withDeadline(.seconds(timeoutSeconds)) { () async -> DecodedImage? in
            let target = FileSystem.frameworkURL(for: url)
            defer { withExtendedLifetime(target) {} }  // 枠組みが読み終えるまで許可を握る
            let asset = AVURLAsset(url: target.url)
            // `loadTracks` / `load` は AVFoundation 自身のキューで走るので、FileSystem は要らない。
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let original = (try? await track.load(.formatDescriptions))?.first else { return nil }
            // subtype だけを差し替えた format description。対象外のタグなら nil。
            let retaggedFormatDescription: CMFormatDescription?
            if let replacement = Self.retagTable[CMFormatDescriptionGetMediaSubType(original)] {
                let dimensions = CMVideoFormatDescriptionGetDimensions(original)
                // **extensions をそのまま引き継ぐのが要点**(`hvcC` がここにあるので VideoToolbox が復号器を組める)。
                var retagged: CMVideoFormatDescription?
                let status = CMVideoFormatDescriptionCreate(
                    allocator: kCFAllocatorDefault, codecType: replacement, width: dimensions.width, height: dimensions.height,
                    extensions: CMFormatDescriptionGetExtensions(original), formatDescriptionOut: &retagged
                )
                retaggedFormatDescription = status == noErr ? retagged : nil
            } else {
                retaggedFormatDescription = nil
            }
            guard let retagged = retaggedFormatDescription
            else { return nil }
            let start: Double
            if let duration = try? await asset.load(.duration), duration.isNumeric {
                let seconds = CMTimeGetSeconds(duration)
                if seconds.isFinite, seconds > 0 {
                    start = min(seconds * Self.seekFraction, Self.seekCapSeconds)
                } else {
                    start = 0
                }
            } else {
                start = 0
            }
            // AVURLAsset / AVAssetTrack は Sendable ではない。借りたスレッド 1 本へ渡して、そこだけで触る。
            let box = AssetBox(asset: asset, track: track)
            return await FileSystem.run { (_: borrowing FileAccess) -> DecodedImage? in
                // **ブロッキング。FileSystem の上で呼ぶ**(`copyNextSampleBuffer()` は実際に読む)。
                let thumbnail: DecodedImage?
                let asset = box.asset
                let track = box.track
                // 少し進んだ位置で同期サンプルが見つからなければ先頭から取り直す。
                var sample = Self.copyKeyframe(asset: asset, track: track, startSeconds: start, scanLimit: keyframeScanLimit)
                if sample == nil, start > 0 {
                    sample = Self.copyKeyframe(asset: asset, track: track, startSeconds: 0, scanLimit: keyframeScanLimit)
                }
                // 同じデータに、差し替えた format description を付けたサンプル。
                var retaggedSample: CMSampleBuffer?
                if let sample, let dataBuffer = CMSampleBufferGetDataBuffer(sample) {
                    var timing = CMSampleTimingInfo(
                        duration: CMSampleBufferGetDuration(sample),
                        presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sample),
                        decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(sample)
                    )
                    let count = CMSampleBufferGetNumSamples(sample)
                    var sizes = (0..<count).map { CMSampleBufferGetSampleSize(sample, at: $0) }
                    // 個々の大きさが取れない構成では、合計を 1 件として渡す。
                    if sizes.isEmpty || sizes.contains(0) {
                        sizes = [CMSampleBufferGetTotalSampleSize(sample)]
                    }
                    if sizes.allSatisfy({ $0 > 0 }) {
                        let status = CMSampleBufferCreateReady(
                            allocator: kCFAllocatorDefault, dataBuffer: dataBuffer, formatDescription: retagged,
                            sampleCount: CMItemCount(sizes.count), sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                            sampleSizeEntryCount: CMItemCount(sizes.count), sampleSizeArray: &sizes, sampleBufferOut: &retaggedSample
                        )
                        if status != noErr { retaggedSample = nil }
                    }
                }
                var image: CGImage?
                if let retaggedSample {
                    var session: VTDecompressionSession?
                    let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA]
                    let created = VTDecompressionSessionCreate(
                        allocator: kCFAllocatorDefault, formatDescription: retagged, decoderSpecification: nil,
                        imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &session
                    )
                    // 失敗するのは `hvcC` にパラメータセットが無いなど、差し替えても復号器を組めないとき。
                    if created == noErr, let session {
                        defer { VTDecompressionSessionInvalidate(session) }

                        // 出力のハンドラは VideoToolbox のスレッドから呼ばれうるので、受け取り口は錠で守る。借りたスレッドの上に
                        // いるので、待ち合わせは `WaitForAsynchronousFrames` に任せる(継続を使わないので、期限で見捨てられても
                        // 継続が取り残されない)。
                        let sink = ImageSink()
                        let submitted = VTDecompressionSessionDecodeFrame(
                            session, sampleBuffer: retaggedSample, flags: [], infoFlagsOut: nil
                        ) { status, _, imageBuffer, _, _ in
                            guard status == noErr, let imageBuffer else { return }
                            var decoded: CGImage?
                            VTCreateCGImageFromCVPixelBuffer(imageBuffer, options: nil, imageOut: &decoded)
                            sink.store(decoded)
                        }
                        if submitted == noErr {
                            VTDecompressionSessionWaitForAsynchronousFrames(session)
                            image = sink.take()
                        }
                    }
                }
                if let image {
                    // 復号は元の解像度(1920×1080 など)で行われるので、ほかの経路と同じ大きさに収める。
                    let downscale: CGImage?
                    if max(image.width, image.height) > maxPixelSize {
                        let (width, height) = ImageDecoder.pixelSize(
                            width: image.width, height: image.height, longSide: CGFloat(maxPixelSize)
                        )
                        downscale = ImageDecoder.flattened(image, width: width, height: height)
                    } else {
                        downscale = image
                    }
                    thumbnail = DecodedImage(image: downscale ?? image)
                } else {
                    thumbnail = nil
                }
                return thumbnail
            }
        }?.image
    }

    // MARK: - キーフレームの取り出しと復号(ブロッキング)

    private static func copyKeyframe(
        asset: AVURLAsset, track: AVAssetTrack, startSeconds: Double, scanLimit: Int
    ) -> CMSampleBuffer? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        // `outputSettings: nil` は素通し(復号しない)。これが `decodable=false` のトラックでも読める理由。
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        // **コピーさせる。** false だとファイルのメモリ写像を指しうる。ネットワークの共有が落ちると写像への
        // フォルトが SIGBUS になり、try では捕まえられない(qooLibrary の遮断の計測で実測)。
        output.alwaysCopiesSampleData = true
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        if startSeconds > 0 {
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: startSeconds, preferredTimescale: 600), duration: .positiveInfinity
            )
        }
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }

        var scanned = 0
        while scanned < scanLimit, !Cancellation.isRequestedInCurrentScope {
            guard let candidate = output.copyNextSampleBuffer() else { return nil }
            scanned += 1
            // 中身を持たない印だけのバッファ(フォーマットの変化の通知など)は飛ばす。飛ばさないと空のバッファを
            // キーフレームと取り違える(qooLibrary の実装中に踏んだ)。
            guard CMSampleBufferGetNumSamples(candidate) > 0, CMSampleBufferGetDataBuffer(candidate) != nil
            else { continue }
            // 同期サンプル(キーフレーム)か。添付が無ければ同期扱い(「同期でない」という指定が無い)。
            let attachments = CMSampleBufferGetSampleAttachmentsArray(candidate, createIfNecessary: false) as? [[CFString: Any]]
            let isSyncSample = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
            if isSyncSample { return candidate }
        }
        return nil
    }

    // MARK: - Sendable でない型の受け渡し

    private struct AssetBox: @unchecked Sendable {
        let asset: AVURLAsset
        let track: AVAssetTrack
    }

    /// VideoToolbox のスレッドから書かれ、こちらのスレッドから読まれる 1 枚。
    private final class ImageSink: @unchecked Sendable {
        private let lock = NSLock()
        private var image: CGImage?

        /// 最初の 1 枚だけを採る。
        func store(_ newValue: CGImage?) { lock.withLock { image = image ?? newValue } }

        func take() -> CGImage? { lock.withLock { image } }
    }
}
