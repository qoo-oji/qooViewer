import AppKit

/// キーウインドウにタブがあるときに AppKit がファイルメニューへ足す「ウインドウを閉じる」⇧⌘W を、環境設定「複数のタブが開いている
/// ウインドウを閉じるときに確認する」を通す閉じ方(TabbedWindowCloseMenuRouter.performCloseTabbedWindowGroup)へつなぐ。アプリ全体で 1 つ(shared)。
///
/// ■ AppKit の標準の閉じる項目(2026-09-27、アプリ内でメニューの項目を書き出して実測。macOS 27。AX で読む名前は古いまま残ることがあり、
///   判定に使えなかった)
/// - タブの無いウインドウ: ⌘W「閉じる」(`performClose:`)、⌥ で「すべてを閉じる」(`closeAll:`)。一度タブを使ったあとは、AppKit が
///   ⌘W の名前を「ウインドウを閉じる」にする(Finder と同じ)
/// - タブのあるウインドウ: AppKit が ⌘W を「タブを閉じる」にし、その上に「ウインドウを閉じる」⇧⌘W(`performCloseTabbedWindowGroup:`)と
///   ⌥ の「すべてを閉じる」を足す。⌘W の ⌥ は「その他のタブを閉じる」になる。項目はメニューが開くとき・キーを押したときに作り直される
/// つまり監査(.claude/plans/macos-conventions-audit-2026-09-26.md)の 8・9 が求めた並びと名前は、AppKit が標準で出している。自前の
/// 「ウインドウを閉じる」(2026-09-26 に「ウインドウ」メニューへ足したもの)は、ファイルメニューへ移すと同じ名前が 2 つ並ぶ(タブが無いと
/// ⌘W も「ウインドウを閉じる」と名乗る)ので、やめて AppKit の項目を使う。
///
/// ■ 何をつなぎ替えるか
/// AppKit の「ウインドウを閉じる」は確認を出さずにタブをすべて閉じる(実測)。そこで AppKit がこの項目を足したとき
/// (`NSMenu.didAddItemNotification`。同期で届くので、表示やキー入力の照合より前)に、送り先(target)だけをこのオブジェクトにする。
/// action は変えない ―― AppKit はタブが無くなったときに自分の項目を片付けるので、見分けの手掛かりを残しておく。項目の数・並び・名前・
/// ⌥ の代わりの項目は AppKit のまま。
@MainActor
final class TabbedWindowCloseMenuRouter: NSObject, NSMenuItemValidation {
    static let shared = TabbedWindowCloseMenuRouter()

    private static let closeTabbedWindowGroupAction = NSSelectorFromString("performCloseTabbedWindowGroup:")
    private let tokens = NotificationObserverTokens()

    private override init() {
        super.init()
        tokens.add(NotificationCenter.default.onMain(NSMenu.didAddItemNotification) { [weak self] notification in
            guard let self, let menu = notification.object as? NSMenu else { return }
            // 足された項目だけを見る(知らせの `NSMenuItemIndex`)。以前は項目が 1 つ足されるたびにそのメニューの全項目を見ていて、
            // 項目の多いメニュー(同じフォルダのファイルを開く、など)を組むと項目の数の 2 乗になった(2026-10-05 の効率の監査 C15)。
            // 番号が付いていなければ今までどおり全部を見る。
            if let index = (notification.userInfo?["NSMenuItemIndex"] as? NSNumber)?.intValue,
               index >= 0, index < menu.numberOfItems, let item = menu.item(at: index) {
                if item.action == Self.closeTabbedWindowGroupAction, item.target !== self { item.target = self }
                return
            }
            for item in menu.items where item.action == Self.closeTabbedWindowGroupAction && item.target !== self {
                item.target = self
            }
        })
    }

    /// AppKit の「ウインドウを閉じる」の中身の差し替え。
    @objc func performCloseTabbedWindowGroup(_ sender: Any?) {
        guard let window = NSApp.keyWindow else { return }
        // ファイルメニューの「ウインドウを閉じる」⇧⌘W(TabbedWindowCloseMenuRouter)の中身。`window`のタブをすべて閉じる。
        //
        // 本のウインドウには BookClosingWindowDelegate が付いているので、赤い閉じるボタンと同じ forceCloseWindow(_:) を通す
        // (2026-09-27 からはウインドウができた時点で付く。それまでは本を一度も開いていないタブには付いていなかった)。付いていない
        // ウインドウ(念のための予備)でも、同じ確認のあとタブをすべて閉じる。
        // 各タブはperformCloseで、それぞれのwindowShouldCloseを通す(デリゲートの付いたタブはcloseButtonClicked → closeTab())。
        // (2026-09-26 までは「ウインドウ」メニューの自前の項目の中身だった。)
        let preferences: AppPreferences? = (NSApp.delegate as? AppDelegate)?.preferences
        if let delegate = window.delegate as? BookClosingWindowDelegate {
            delegate.forceCloseWindow(nil)
            return
        }
        BookClosingWindowDelegate.confirmCloseIfMultipleTabs(for: window, preferences: preferences) { [weak window] in
            guard let window else { return }
            for tab in window.tabGroup?.windows ?? [window] {
                tab.performClose(nil)
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        NSApp.keyWindow != nil
    }
}
