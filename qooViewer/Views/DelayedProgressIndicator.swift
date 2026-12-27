import SwiftUI

/// 待っていることを見せるまでの時間。**回転表示・札・帯は全部これ**(以前は所ごとに 0.25・0.3・0.4 秒と、すぐ出すものがあった)。
/// 一瞬で終わる待ちでは出さず(出すとちらつく)、「反応が無い」と感じ始める手前で出す。
///
/// **時限は `DispatchQueue`**: 協調スレッドプールが塞がると `Task.sleep` は発火しない(FileSystem.swift の型コメントの実測)―― 待ちが
/// 長くなるのはまさにその場面。
nonisolated enum WaitIndicator {
    static let delay: TimeInterval = 0.4

    /// `delay` を過ぎたら `show` を呼ぶ。まだ待っているかは `show` の中で確かめる。
    static func afterDelay(_ show: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(show) }
    }
}

extension View {
    /// 画面に出てから `WaitIndicator.delay` を過ぎるまで見せない(場所は取る)。
    func shownAfterWaitDelay() -> some View { modifier(ShownAfterWaitDelay()) }
}

private struct ShownAfterWaitDelay: ViewModifier {
    @State private var isShown = false
    /// 出たときの番号(前に出たときの時限が、出直した後の待ちを縮めないように)。
    @State private var appearance = 0

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .animation(.easeInOut(duration: 0.15), value: isShown)
            .allowsHitTesting(isShown)
            .onAppear {
                appearance &+= 1
                let mine = appearance
                WaitIndicator.afterDelay {
                    if appearance == mine { isShown = true }
                }
            }
            .onDisappear {
                appearance &+= 1
                isShown = false
            }
    }
}

/// 読み込みを待っている一覧・ペインに、少し待ってから出す回転表示(2026-10-06 の応答性の点検 R5)。
///
/// 待ちが長くなるのは遅い・応答しない共有で、以前はその間、空の一覧(ファイルブラウザ)や前のフォルダの一覧(サイドパネル)が
/// 何の印も無いまま残っていた。
///
/// - `boxed`: 不透明な地の上に載せる(サイドパネルなど、利用者が任意の色で塗れる面 `PanelSurface` の上で、回転表示が面の色に
///   溶けないように。CLAUDE.md「Anything drawn on a frosted-glass surface」―― 不透明な地を持つ部品なので輪郭は付けない)。
struct DelayedProgressIndicator: View {
    var controlSize: ControlSize = .regular
    var boxed = false

    var body: some View { indicator.shownAfterWaitDelay().allowsHitTesting(false) }

    @ViewBuilder
    private var indicator: some View {
        if boxed {
            ProgressView()
                .controlSize(controlSize)
                .padding(10)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        } else {
            ProgressView()
                .controlSize(controlSize)
        }
    }
}
