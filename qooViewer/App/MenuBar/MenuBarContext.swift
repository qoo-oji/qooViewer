import SwiftUI

/// メニューバーの型(`MenuBarCommands`)へ `QooViewerApp` が渡すもの。
///
/// **フォーカス中のウインドウの値は `QooViewerApp` の本体が読み、ここへ入れて渡す。** メニューの型の中で `@FocusedValue` を読まない ――
/// `Commands` の型の中で読むと値が届かない・古いまま残るという報告がある(Apple Developer Forums 693580・682503・667768)。
/// `revision`(`MenuBarMenuRefresher`)は誰も読まないが、ストアだけが変わったときにもこの値が変わり、中身が組み直されるように入れてある。
struct MenuBarContext {
    let stores: AppStores
    let revision: UInt64
    /// フォーカス中のウインドウの AppState を**弱く**持つ箱。メニューの閉包はこの値ごと捕まえるので、AppState を直に入れない
    /// (閉じたウインドウの AppState を、メニューが組み直されるまで掴む。AppState.swift の FocusedValues のコメント)。
    let focusedReference: FocusedAppStateReference?
    let state: MenuCheckmarkState?
    let openWindow: OpenWindowAction

    private var preferences: AppPreferences { stores.preferences }
    private var launchCoordinator: LaunchCoordinator { stores.launchCoordinator }
    private var locale: Locale { preferences.displayLanguage.locale }

    /// 「新規ウインドウで開く…」。ファイル/フォルダ選択パネルを表示し、選択したURLを新しく作成したウインドウで開く
    /// (「新規タブで開く…」は 2026-09-27 に「新規タブ」⌘T へ置き換えた。ファイルメニューのコメント)。
    func openPickedURLInNewWindow() {
        // アプリモーダル(どのウインドウにも属さない頼み)。選ばれた場所は WindowSheet が読む(テストが答えを差し込める口)。
        guard let urls = WindowSheet.chooseURLsAppModally(BookOpening.panel(locale: locale)) else { return }
        BookWindowOpener.openPrepared(
            urls, to: .newWindow, from: BookWindowOpener.frontmostBookAppState(launchCoordinator), order: preferences.siblingBookOrder,
            locale: locale, launchCoordinator: launchCoordinator, openWindow: openWindow
        )
    }

    /// File › 「新規ノーマルウインドウ」/「新規シークレットウインドウ」、およびDockアイコンの右クリックメニューの同名の項目。
    func openNewWindow(isPrivate: Bool) {
        BookWindowOpener.openHome(
            to: isPrivate ? .newPrivateWindow : .newNormalWindow, from: BookWindowOpener.frontmostBookAppState(launchCoordinator),
            openWindow: openWindow
        )
    }
}

/// メニューバーの 1 つのメニューの中身(2026-12-20 に `QooViewerApp.body` から分けた)。下の読み替えで、どの型の中でも同じ名前で書ける。
@MainActor
protocol MenuBarCommands: Commands {
    var context: MenuBarContext { get }
}

extension MenuBarCommands {
    var stores: AppStores { context.stores }
    var preferences: AppPreferences { context.stores.preferences }
    var launchCoordinator: LaunchCoordinator { context.stores.launchCoordinator }
    var recentFiles: RecentFilesStore { context.stores.recentFiles }
    var collectionStore: CollectionStore { context.stores.collectionStore }
    var focusedAppState: AppState? { context.focusedReference?.appState }
    var menuCheckmarkState: MenuCheckmarkState? { context.state }
    var openWindow: OpenWindowAction { context.openWindow }
}
