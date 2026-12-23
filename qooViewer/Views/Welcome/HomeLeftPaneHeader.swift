import SwiftUI

/// ホームの左ペインの最上部に置くボタン列(2026-12-05、利用者の指示。それまで画面いちばん上にあった帯 ―― トップバー ―― を
/// 無くし、並んでいたものをここへ移した)。ファイルブラウザ・スマートライブラリ・コレクションのどの画面でも、左ペインの
/// 同じ位置に同じ並びで出る(幅も 3 つの画面で共通 ―― `WelcomeLibraryState.leftPaneWidth`)。
///
/// ■ 並び(サイドパネル上部の `SidePanelModeSwitcher` と同じ構成)
/// 左から「直前の本へ戻る」(`HomeLastBookButton`)・「履歴から開く」・(ファイルブラウザが OFF の間だけ)「本を開く…」、
/// 区切り線を挟んで、画面の切り替え: ファイルブラウザ / スマートライブラリ / コレクション。**環境設定で OFF にした機能の
/// ボタンは出さない**。ON の機能が 1 つだけでも、その 1 つのボタンは出す(ファイルブラウザだけ ON のホームだけ形を変える、
/// という例外を作らない ―― 利用者の決定)。
///
/// 左の 3 つは切り替えの選択肢ではないので、幅は等分に加えず高さと同じ正方形。切り替えのボタンは残りを等分する。
/// いま出ている画面のボタンをもう一度押しても、そのまま(`WelcomeLibraryState.selectMode`)。
///
/// ■ 「コレクション」のボタン
/// トップバーの頃は、コレクションの画面へはライブラリ(今のコレクショングループ)のチップを押して入った。チップは
/// コレクションの画面の左ペインへ移った(`CollectionSidebar`)ので、ほかの画面から入るためのボタンをここに足した。
/// 離れたときのグループ・コレクションへ戻る(`openedCollectionID` はモードを跨いで残る)。
///
/// ■ 「本を開く…」
/// ファイルブラウザが OFF の間だけ(2026-09-21 のユーザー要望の名残。ON の間はファイルブラウザから開ける)。文字のボタン
/// だったが、ここでは左の 2 つと同じアイコンのボタン。⌘O は付けない(ファイルメニューの「開く…」が持っている)。
///
/// ■ 輪郭(すりガラス面の決まりごと)
/// どのボタンも地が 7% しかないので `.panelOutlinedContent()`。選択中の切り替えボタンは不透明な地があるので
/// `.panelOutlinedAccent(in:)`(`PanelModeIconButton` が持つ)。
struct HomeLeftPaneHeader: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState

    /// 「履歴から開く」のポップオーバー。
    @State private var isShowingRecentBooks = false

    private static let spacing: CGFloat = 6
    static let buttonHeight: CGFloat = 30

    var body: some View {
        HStack(spacing: Self.spacing) {
            HomeLastBookButton(squareSide: Self.buttonHeight)
            historyButton
            if !state.isFileBrowserFeatureEnabled {
                openButton
            }

            // 標準の Divider はすりガラスの上で薄く、区切りが読めない(WelcomeSeparator参照。2026-12-05 のレビュー ――
            // サイドパネルから写したときは Divider のままだった)。
            WelcomeSeparator(axis: .vertical, length: 20)

            if state.isFileBrowserFeatureEnabled {
                PanelModeIconButton(
                    systemImage: "folder", isSelected: state.mode == .browser, help: "File Browser",
                    height: Self.buttonHeight
                ) { state.selectMode(.browser) }
            }
            if state.isSmartLibraryFeatureEnabled {
                PanelModeIconButton(
                    systemImage: "sparkles.rectangle.stack", isSelected: state.mode == .smart,
                    help: "Smart Library", height: Self.buttonHeight
                ) { state.selectMode(.smart) }
            }
            if state.isLibraryFeatureEnabled {
                PanelModeIconButton(
                    systemImage: "square.stack.3d.up", isSelected: state.mode == .shelf, help: "Collections",
                    height: Self.buttonHeight
                ) { state.selectMode(.shelf) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        // 後ろのウインドウではボタン列ごと薄くする(InactiveWindowDimming。ホームの帯・左ペインの決まり)。
        .dimsInInactiveWindow()
    }

    /// 「履歴から開く」。押すと履歴の一覧(`RecentBooksPopover`)がぶら下がる。シークレットウインドウでは履歴を一切見せないので
    /// 淡色(`AppState.isPrivateWindow` のコメント)。
    private var historyButton: some View {
        let isEnabled = !appState.isPrivateWindow
        return iconButton(systemImage: "clock.arrow.circlepath", help: "Open from History") {
            isShowingRecentBooks = true
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .popover(isPresented: $isShowingRecentBooks, arrowEdge: .bottom) {
            RecentBooksPopover()
        }
    }

    /// 「本を開く…」(型コメント。ファイルブラウザ OFF の間だけ)。
    private var openButton: some View {
        iconButton(systemImage: "plus.rectangle.on.folder", help: "Open Book…") {
            appState.opening.openWithPanel()
        }
    }

    /// 切り替えではないボタン(正方形。選択状態にならない)。見た目はサイドパネルの「ホームへ戻る」と同じ。
    private func iconButton(
        systemImage: String, help: String.LocalizationValue, action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .panelOutlinedContent()
                .frame(width: Self.buttonHeight, height: Self.buttonHeight)
                .background(shape.fill(Color.primary.opacity(0.07)))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .toolTip(help)
        // 輪郭が絵を重ねて描くので、読み上げの名前は明示する(付けないと「ボタン」としか読まれなかった。2026-09-22 の実機検証)。
        .accessibilityLabel(Text(verbatim: locale.text(help)))
    }
}

/// ホームの左ペイン: 最上部のボタン列(`HomeLeftPaneHeader`)と、その下の画面ごとの中身。3 つの画面が同じ入れ物を使う。
struct HomeLeftPane<Content: View>: View {
    /// **購読しない**(渡すだけ。購読するのはボタン列 ―― HomeLeftPaneHeader。ここで購読すると、検索欄の 1 打鍵・選択・インスペクタの
    /// 幅など、ホームの状態が変わるたびに左ペインの中身ごと描き直される)。
    let home: WelcomeLibraryState
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HomeLeftPaneHeader(state: home)
            // 標準の Divider はすりガラスの上で薄い(WelcomeSeparator参照)。
            WelcomeSeparator(axis: .horizontal)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
