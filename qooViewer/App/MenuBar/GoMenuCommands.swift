import SwiftUI

/// 「移動」メニュー。ファイルブラウザを出している間は `FileBrowserGoMenuItems` に入れ替わる。組み方は `MenuBarCommands` の型コメント。
struct GoMenuCommands: MenuBarCommands {
    let context: MenuBarContext

    var body: some Commands {
        // 英語のメニュー名は Finder・Preview と同じ "Go"(2026-09-27 まで "Move"。監査 19)。日本語は「移動」のまま。
        CommandMenu("Go") {
            // ファイルブラウザを表示している間は、Finder の「移動」メニューと同じ項目に入れ替える
            // (改善要望7 段階4 の追加要望。FileBrowserGoMenuItems のコメント)。項目の数が変わるのは
            // 本を開く・閉じる・本棚と切り替えるときだけで、どれもメニューを開いている最中には起きない
            // (MenuBarMenuGate の「開いている最中に項目数が変わると落ちる」に当たらない)。
            if let navigation = menuCheckmarkState?.fileBrowser.navigation {
                FileBrowserGoMenuItems(navigation: navigation, browser: focusedAppState?.fileBrowser)
            } else {
                viewerMoveMenuItems
            }
        }
    }

    /// 本を表示しているとき(と本棚)の「移動」メニューの中身。ファイルブラウザの間は FileBrowserGoMenuItems に入れ替わる。
    @ViewBuilder
    private var viewerMoveMenuItems: some View {
        // ビューアに出ている本で見る(MenuCheckmarkState.shownBook.hasBook。監査 M-6)。
        let hasBook = menuCheckmarkState?.shownBook.hasBook == true
        // 「右から左へ」がONのときは左方向が「次」、右方向が「前」になる
        // (マンガの標準的な読み方向)。OFFのときはその逆(左が前、右が次)。
        // menuCheckmarkStateを読むのはチェックマークの不具合と同じ理由
        // (値型のFocusedValueでないと変化が検知されないため)。
        let isRightToLeft = menuCheckmarkState?.viewer.isRightToLeft ?? false

        Button("Move to Next") {
            focusedAppState?.viewer?.performViewerAction(.move(toNext: true, isRightToLeft: isRightToLeft))
        }
        .disabled(!hasBook)

        Button("Move to Previous") {
            focusedAppState?.viewer?.performViewerAction(.move(toNext: false, isRightToLeft: isRightToLeft))
        }
        .disabled(!hasBook)

        Divider()

        // EPUBが見開き内の配置(page-spread-left/right/center)を明示している場合、
        // この調整でその組み合わせを崩してしまわないよう無効化する
        // (詳細はViewerViewModel.isPageShiftLocked参照)。
        Button("Shift One Page to Next") {
            focusedAppState?.viewer?.performViewerAction(.shiftOnePage(toNext: true, isRightToLeft: isRightToLeft))
        }
        .disabled(!hasBook || (menuCheckmarkState?.viewer.isPageShiftLocked ?? false))

        Button("Shift One Page to Previous") {
            focusedAppState?.viewer?.performViewerAction(.shiftOnePage(toNext: false, isRightToLeft: isRightToLeft))
        }
        .disabled(!hasBook || (menuCheckmarkState?.viewer.isPageShiftLocked ?? false))

        Divider()

        Button("Move to First") {
            focusedAppState?.viewer?.performViewerAction(.firstPage)
        }
        .disabled(!hasBook)

        Button("Move to Last") {
            focusedAppState?.viewer?.performViewerAction(.lastPage)
        }
        .disabled(!hasBook)

        Divider()

        // 置き場所の無い本(StackNest の本)には前後の本が無い(MangaBook.hasBrowsableLocation)。
        let hasAdjacentBooks = hasBook && menuCheckmarkState?.shownBook.hasBrowsableLocation != false

        // 相手は淡色と同じ「画面に出ている本」(MenuCheckmarkState.shownBook。レビュー R5-3 と同じ決まり ―― 以前は currentBook で、本の受け渡しの間は
        // 画面に出ていない次の本から進もうとした)。
        Button("Go to Previous Book") {
            if let url = focusedAppState?.menu.shownBook.sourceURL {
                focusedAppState?.opening.openSibling(of: url, forward: false)
            }
        }
        .disabled(!hasAdjacentBooks)

        Button("Go to Next Book") {
            if let url = focusedAppState?.menu.shownBook.sourceURL {
                focusedAppState?.opening.openSibling(of: url, forward: true)
            }
        }
        .disabled(!hasAdjacentBooks)
    }
}
