import AppKit

/// 本を開けなかった・開くのを断った知らせ(2026-12-18 に 3 つの写しをここへまとめた。履歴だけが名前の括りをトースト用に直していて、
/// 「新規ウインドウで開く…」とファイルブラウザの「本として開く」はダイアログ用の “…” のままトーストに出していた)。
///
/// 文はダイアログの決まり(名前は “…”)で作って渡す。トーストへ出すときは「」の括りへ直す(docs/09「ダイアログとシートの作法」:
/// 名前はダイアログでは “…”、トースト・メニューでは「」)。知らせる窓が無ければアラートで出す。
enum OpenFailureNotice {
    /// - Parameter toast: 知らせる窓のトースト(`AppState.postViewerNotice` など)。nil ならアプリのアラートで出す。
    static func show(_ message: String, locale: Locale, toast: ((String) -> Void)?) async {
        if let toast {
            toast(message.quotedForToast(locale: locale))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The book couldn’t be opened.", language: locale)
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK", language: locale))
        _ = await WindowSheet.run(alert)
    }
}
