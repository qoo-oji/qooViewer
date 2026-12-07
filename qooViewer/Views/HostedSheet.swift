import AppKit
import SwiftUI

/// SwiftUI で組んだシートの中身を、`WindowSheet.run(sheetWindow:for:)` で出す(2026-12-06、「場所を指定…」の続きの問い合わせ ――
/// `FileLocating`)。
///
/// ■ なぜ SwiftUI の `.sheet` ではないのか
/// 「場所を指定…」はコレクションの中・見つからない本の一覧(それ自体がシート)・保存データの削除のウインドウ・メタデータの編集から
/// 呼ばれ、パネルの後に「ほかの本も変えますか」「外しますか」を同じ流れの中で尋ねる。呼び出し元ごとに `.sheet` の状態を持たせると、
/// 同じ問い合わせを 4 か所に書くことになる(共通化の決まり)。`WindowSheet` に任せれば、いちばん上のシートに重ね、下のウインドウが
/// 閉じたら Cancel で終わり、テストは `SheetScripting.$responder` で答えられる(ほかのパネル・アラートと同じ)。
///
/// 中身は `finish` を呼んで閉じる。中身の `@Environment(\.dismiss)` は使わない(SwiftUI が出したものではないので効かない)。
/// テストで答える役が応答だけを返したとき、中身は描かれないので、結果は呼び出し側が既定の値で受ける。
@MainActor
enum HostedSheet {
    /// - Parameters:
    ///   - title: シートのウインドウの題(画面には出ないが、テストの記録 `Presentation.messageText` と VoiceOver が読む)。
    ///   - content: 中身。`finish(response)` で閉じる。
    static func run<Content: View>(
        title: String, for window: NSWindow? = nil, locale: Locale,
        @ViewBuilder content: (_ finish: @escaping @MainActor (NSApplication.ModalResponse) -> Void) -> Content
    ) async -> NSApplication.ModalResponse {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 200),
            styleMask: [.titled, .docModalWindow], backing: .buffered, defer: true
        )
        panel.isReleasedWhenClosed = false
        panel.title = title
        // 閉包はシートを弱く掴む(中身の閉包はホスティングの部品が持ち続けるので、強く持つと輪になる)。
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { [weak panel] response in
            guard let panel else { return }
            if let parent = panel.sheetParent {
                parent.endSheet(panel, returnCode: response)
            } else {
                NSApp.stopModal(withCode: response)
            }
        }
        let host = NSHostingController(rootView: content(finish).environment(\.locale, locale))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        return await WindowSheet.run(sheetWindow: panel, for: window)
    }
}
