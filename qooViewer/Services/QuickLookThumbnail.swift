import CoreGraphics
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// QuickLook に絵を頼む(動画の絵・ホームのインスペクタ)。完了・期限・呼び出し元の取り消しのうち、最初の 1 つで戻る。
///
/// **期限が来たら、QuickLook の完了を待たずに戻る**(2026-09-14 の 2 回目の監査): QuickLook が取り消しに応えない(完了ハンドラを
/// 呼ばない)と、そこから抜けられず提供役の枠が塞がったままになった。
nonisolated enum QuickLookThumbnail {
    /// - Returns: 元の色のままの絵と、中身の絵ではなくアイコンだったか。作れない・期限切れ・取り消しなら nil。
    @concurrent static func generate(
        for url: URL, size: CGSize, types: QLThumbnailGenerator.Request.RepresentationTypes,
        contentType: UTType? = nil
    ) async -> (image: CGImage, isIcon: Bool)? {
        let target = FileSystem.frameworkURL(for: url)
        defer { withExtendedLifetime(target) {} }  // 枠組みが読み終えるまで許可を握る
        let request = QLThumbnailGenerator.Request(fileAt: target.url, size: size, scale: 1, representationTypes: types)
        // `contentType` は null_resettable。拡張子任せのままにするときは代入自体をしない。
        if let contentType { request.contentType = contentType }
        let box = RequestBox(request: request)
        return try? await FileSystem.withDeadline(.seconds(VideoThumbnailer.timeoutSeconds)) {
            // 期限のない版。期限が来ると、`withDeadline` がこの仕事を取り消す。
            let waiter = SingleResume<(image: CGImage, isIcon: Bool)?, Never>()
            let result: (image: CGImage, isIcon: Bool)? = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    // 取り消しが先に来ていたら、要求を出さない(2026-09-15 の 3 回目の監査。以前は出した要求を誰も取り消さなかった)。
                    guard waiter.arm(continuation) else { return }
                    QLThumbnailGenerator.shared.generateBestRepresentation(for: box.request) { thumbnail, _ in
                        waiter.resume(.success(thumbnail.map { ($0.cgImage, $0.type == .icon) }))
                    }
                    // 確かめてから出すまでの間に取り消しが来ていたら(その取り消しは出す前の要求へ向いていた)、出した要求をここで取り消す。
                    if waiter.isFinished { QLThumbnailGenerator.shared.cancel(box.request) }
                }
            } onCancel: {
                if waiter.resume(.success(nil)) { QLThumbnailGenerator.shared.cancel(box.request) }
            }
            return result
        }
    }

    /// `QLThumbnailGenerator.Request` は Sendable ではない。取り消しの側からは `cancel(_:)` に渡すだけ。
    private struct RequestBox: @unchecked Sendable {
        let request: QLThumbnailGenerator.Request
    }
}
