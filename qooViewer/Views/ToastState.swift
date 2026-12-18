import Observation
import SwiftUI

/// 操作の結果を短い間だけ浮かべる知らせ(トースト)の状態。ビューア・ホーム・ファイルブラウザ・スマートライブラリ・メタデータの編集・
/// サイドパネルが、同じ「出す・文の長さに応じた時間で消す・出している間に次が来たら差し替えて数え直す」をそれぞれ写していたものを
/// まとめた(2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B8)。見た目は `OverlayToast`、置き方は
/// `toastOverlay(_:)`。
@MainActor @Observable
final class ToastState {
    /// 出している文。nil なら出していない。
    private(set) var message: String?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    /// 文の長さに応じた時間(`ToastDuration`)だけ出す。出している間に次が来たら差し替えて数え直す(古いタイマーが先に発火して
    /// 新しい文を消さないよう、前のタスクを取り消してから積み直す)。
    func show(_ message: String) {
        dismissTask?.cancel()
        self.message = message
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: ToastDuration.duration(for: message))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }

    /// すぐ消す(ウインドウ・画面が閉じるとき)。
    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        message = nil
    }
}

extension View {
    /// トーストを下に浮かべる。クリックは下の一覧へ通す。文字の輪郭は OverlayToast が掛ける。
    func toastOverlay(_ toast: ToastState, horizontalPadding: CGFloat = 16, bottomPadding: CGFloat = 20) -> some View {
        overlay(alignment: .bottom) {
            ToastLayer(toast: toast, horizontalPadding: horizontalPadding, bottomPadding: bottomPadding)
        }
    }
}

/// トーストの層そのもの。重なりの順を自分で決める画面(ビューア: ページ一覧のパネルの下、zIndex 1)は ZStack へ直に置く ――
/// `toastOverlay` だと画面全体の上に描かれ、ページ一覧のパネルにかぶさる。
struct ToastLayer: View {
    let toast: ToastState
    var horizontalPadding: CGFloat = 16
    var bottomPadding: CGFloat = 20

    var body: some View {
        ZStack(alignment: .bottom) {
            if let message = toast.message {
                OverlayToast(message: message)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, bottomPadding)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: toast.message)
    }
}
