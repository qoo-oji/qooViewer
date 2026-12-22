import CoreGraphics
import Foundation
import QuickLookThumbnailing
import Synchronization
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
        return try? await FileSystem.withDeadline(.seconds(VideoThumbnailer.timeoutSeconds)) { await result(of: box) }
    }

    /// 期限のない版。期限が来ると、`withDeadline` がこの仕事を取り消す。
    private static func result(of box: RequestBox) async -> (image: CGImage, isIcon: Bool)? {
        let waiter = FirstResult()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // 取り消しが先に来ていたら、要求を出さない(2026-09-15 の 3 回目の監査。以前は出した要求を誰も取り消さなかった)。
                guard waiter.install(continuation) else { return }
                QLThumbnailGenerator.shared.generateBestRepresentation(for: box.request) { thumbnail, _ in
                    waiter.resume(thumbnail.map { ($0.cgImage, $0.type == .icon) })
                }
                // 確かめてから出すまでの間に取り消しが来ていたら(その取り消しは出す前の要求へ向いていた)、出した要求をここで取り消す。
                if waiter.isFinished { QLThumbnailGenerator.shared.cancel(box.request) }
            }
        } onCancel: {
            if waiter.resume(nil) { QLThumbnailGenerator.shared.cancel(box.request) }
        }
    }

    /// `QLThumbnailGenerator.Request` は Sendable ではない。取り消しの側からは `cancel(_:)` に渡すだけ。
    private struct RequestBox: @unchecked Sendable {
        let request: QLThumbnailGenerator.Request
    }

    /// 完了と取り消しのうち、最初に来たものだけで戻す箱。
    private final class FirstResult: Sendable {
        typealias Continuation = CheckedContinuation<(image: CGImage, isIcon: Bool)?, Never>
        private let state = Mutex<(continuation: Continuation?, isFinished: Bool)>((nil, false))

        var isFinished: Bool { state.withLock { $0.isFinished } }

        /// もう取り消されていたら、その場で nil を返して false。
        func install(_ continuation: Continuation) -> Bool {
            let isWaiting = state.withLock { state in
                if !state.isFinished { state.continuation = continuation }
                return !state.isFinished
            }
            if !isWaiting { continuation.resume(returning: nil) }
            return isWaiting
        }

        /// 最初の 1 回だけ戻す。戻したら true。
        @discardableResult
        func resume(_ value: (image: CGImage, isIcon: Bool)?) -> Bool {
            let (continuation, isFirst) = state.withLock { state in
                defer { state = (nil, true) }
                return (state.continuation, !state.isFinished)
            }
            continuation?.resume(returning: value)
            return isFirst
        }
    }
}
