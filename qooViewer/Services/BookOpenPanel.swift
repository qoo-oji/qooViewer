import AppKit

/// 本を開くパネル(⌘O の「開く…」と「新規ウインドウで開く…」)。2 か所が同じ設定をそれぞれ写していたものをまとめた
/// (2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B15)。出し方(このウインドウのシート・アプリモーダル)と
/// 選んだ後の扱いは呼ぶ側のまま。
enum BookOpenPanel {
    /// フォルダ、または本のファイルを選ばせるパネル。画像は複数選択して1冊としてまとめて開ける(ユーザー要望)。画像以外を複数
    /// 選んだ場合の扱いは BookOpenRequest に集約。
    static func make(locale: Locale) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Open", language: locale)
        panel.message = String(
            // 画像は複数選択して1冊にまとめられる(BookOpenRequest.init(openingCandidates:)参照)。
            localized: "Choose a book to open. Selecting several images opens them as one book.",
            // `locale:` は書式だけを替え、訳文は OS の言語のものになる(CLAUDE.md「Localization」)。表示言語で引くのは `language:`
            // (2026-10-11 の規約監査で直した)。
            language: locale
        )
        return panel
    }
}
