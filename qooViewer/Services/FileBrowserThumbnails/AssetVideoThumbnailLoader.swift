import AVFoundation
import CoreGraphics
import Foundation
import MediaToolbox
import UniformTypeIdentifiers
import VideoToolbox

/// AVFoundation で動画の絵を直接作る(2026-12-31)。mp4 / mov などは OS のデコーダで、mkv などは利用者の機に入っている
/// Media Extensions(QLVideo など)で読む。どれも読めなければ nil(次の QuickLook へ回る)。
///
/// ■ なぜ QuickLook に頼むだけでは足りないのか
/// macOS の動画のサムネイル拡張は、頼みに非公開の指定(`thirdPartyVideoDecodersAllowed`)があるときだけ Media Extensions を使う。Finder の
/// 頼みには付くが、`QLThumbnailGenerator` の公開の口からは付けられず 102 で失敗する(macOS 27.3.1 で実測)。同じ拡張のプロセスが先に Finder の
/// 頼みを受けていれば通ることもあるが、当てにできない。自分のプロセスで使うための登録は公開 API にある。
///
/// ■ 絵の決め方は macOS の標準と同じ
/// 埋め込みのカバー画像があればそれ、無ければ `VideoThumbnailer.pictureTime` の場面。縦横比は画素の縦横比と回転を掛けたもの。
nonisolated struct AssetVideoThumbnailLoader: VideoThumbnailLoading {
    /// このプロセスで Media Extensions を使う登録(1 度だけ)。入っていない機では何も変わらない。
    private static let registersMediaExtensions: Void = {
        MTRegisterProfessionalVideoWorkflowFormatReaders()
        VTRegisterProfessionalVideoWorkflowVideoDecoders()
    }()

    @concurrent func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        Self.registersMediaExtensions
        // 実体と拡張子が食い違うファイルだけ、自分で読んで渡す(外側の nil は場所が応答しない)。
        guard let mislabeled = await FileSystem.read(at: url, urgency: .soon, { access -> MislabeledVideoSource? in
            guard let container = MediaContainerSniffer.sniff(fileAt: url, access: access),
                  let type = container.contentTypeToDeclare(forFileNamed: url.lastPathComponent),
                  let file = try? FileSystem.openForReading(url) else { return nil }
            return MislabeledVideoSource(file: file, contentType: type, fileExtension: container.canonicalExtension)
        }) else { return nil }
        return try? await FileSystem.withDeadline(.seconds(VideoThumbnailer.timeoutSeconds)) { () async -> DecodedImage? in
            let target = FileSystem.frameworkURL(for: url)
            // 枠組みが読み終えるまで、許可と読み手を握る(`AVAssetResourceLoader` は相手を弱く持つ)。
            defer { withExtendedLifetime((target, mislabeled)) {} }
            let asset = AVURLAsset(url: mislabeled?.url ?? target.url)
            if let mislabeled { asset.resourceLoader.setDelegate(mislabeled, queue: mislabeled.queue) }
            if let metadata = try? await asset.load(.commonMetadata),
               let artwork = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await artwork.load(.dataValue),
               let image = ImageDecoder.decode(data, maxPixelSize: CGFloat(maxPixelSize)) {
                return DecodedImage(image: image)
            }
            guard let duration = try? await asset.load(.duration) else { return nil }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            return (try? await generator.image(at: VideoThumbnailer.pictureTime(duration: duration)))
                .map { DecodedImage(image: $0.image) }
        }?.image
    }
}

/// 実体と拡張子が食い違う動画を、本当の形式を伝えながら AVFoundation へ渡す(2026-12-31)。
///
/// AVFoundation は形式を拡張子から決めるので、`.mp4` を名乗る mkv は mkv のデコーダへ届かない。`AVURLAssetOverrideMIMETypeKey` は
/// Media Extensions の形式には効かず、記号リンクも通らなかった(実測)。ファイルの名前や中身には触らない。
private nonisolated final class MislabeledVideoSource: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let chunkBytes = 1 << 20

    private let file: ReadableFile
    private let contentType: UTType
    /// AVFoundation へ渡す場所。AVFoundation が知らないスキームでないと、頼みがここへ来ない。
    let url: URL
    /// 頼みを受けるだけの実行先(AVFoundation が求める)。読むのは窓口の実行先(`FileSystem.submit`)。
    let queue = DispatchQueue(label: "jp.qooViewer.mislabeledVideo", qos: .utility)

    /// - Parameter fileExtension: 実体の形式の拡張子。
    init?(file: ReadableFile, contentType: UTType, fileExtension: String) {
        guard let url = URL(string: "qooviewer-video://local/video.\(fileExtension)") else { return nil }
        self.file = file
        self.contentType = contentType
        self.url = url
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let information = loadingRequest.contentInformationRequest {
            information.contentType = contentType.identifier
            information.contentLength = file.size
            information.isByteRangeAccessSupported = true
        }
        let request = LoadingRequest(value: loadingRequest)
        FileSystem.submit(urgency: .soon) { _ in self.respond(to: request.value) }
        return true
    }

    /// 頼まれた範囲を少しずつ返す(ブロックする。窓口の実行先の上で)。「終わりまで」の頼みは、要らなくなると取り消しで止まる。
    private func respond(to request: AVAssetResourceLoadingRequest) {
        guard let wanted = request.dataRequest else { return request.finishLoading() }
        let end = wanted.requestsAllDataToEndOfResource
            ? file.size : min(file.size, wanted.requestedOffset + Int64(wanted.requestedLength))
        while wanted.currentOffset < end {
            guard !request.isCancelled else { return }
            var data = Data(count: Int(min(Int64(Self.chunkBytes), end - wanted.currentOffset)))
            let count = data.withUnsafeMutableBytes { file.read(at: wanted.currentOffset, into: $0) }
            guard count > 0 else { return request.finishLoading(with: ItemProblem.ioError) }
            wanted.respond(with: data.prefix(count))
        }
        request.finishLoading()
    }

    /// `AVAssetResourceLoadingRequest` は Sendable ではない。渡した先のスレッド 1 本だけで触る。
    private struct LoadingRequest: @unchecked Sendable {
        let value: AVAssetResourceLoadingRequest
    }
}
