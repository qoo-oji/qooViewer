import SwiftUI

/// 「表示」メニュー。ホームを出している間は `HomeViewMenuItems` に入れ替わる。組み方は `MenuBarCommands` の型コメント。
struct ViewMenuCommands: MenuBarCommands {
    let context: MenuBarContext

    var body: some Commands {
        // 以前は「Viewer」という独立したメニューだったが、標準の「表示」(View)メニューに
        // 統合してほしいという要望を受けて、CommandMenu("View")という「新しいトップレベル
        // メニューを作る」仕組みを使っていた。しかしCommandMenuは、たとえ既存メニューと
        // 同じタイトルを付けても実際にはマージされず、標準の「View」メニュー(AppKitが
        // 自動的に追加する「Enter Full Screen」などを含む)とは別に、同名の2つ目のメニューが
        // できてしまっていた。CommandGroup(after: .toolbar)を使うと、既存の標準「View」
        // メニューの中に項目を追記する形になり、メニューが1つにまとまる。
        // ページ/ファイルの移動に関する項目は「移動」(Move)メニューへ、ブックマーク関連の
        // 項目は「ブックマーク」(Bookmark)メニューへ、それぞれ分離してある。
        // 「閉じる」は、Fileメニューの標準「閉じる」(Cmd+W)がこの役割を兼ねるように
        // したため、ここからは削除した(QooViewerApp.swift下部のBookClosingWindowDelegate、
        // およびViewerView.swiftのsetUpWindowObserversでの委譲設定を参照)。
        CommandGroup(after: .toolbar) {
            // ホーム画面を出している間は、ホーム画面の見せ方の項目に入れ替える(2026-09-15。HomeViewMenuItems)。
            // 入れ替わるのは本を開く・閉じるときだけで、メニューを開いている最中には起きない(「移動」メニューと同じ)。
            if menuCheckmarkState?.home.isShown == true {
                HomeViewMenuItems(
                    isLibraryFeatureEnabled: preferences.libraryFeatureEnabled,
                    isFileBrowserFeatureEnabled: preferences.fileBrowserFeatureEnabled,
                    isSmartLibraryFeatureEnabled: preferences.smartLibraryFeatureEnabled,
                    home: menuCheckmarkState?.home ?? HomeMenuState(), appState: focusedAppState
                )
                // ライブラリ・ファイルブラウザ・スマートライブラリが3つともOFFのホーム(本棚を足す前のウェルカム画面)ではサイドパネルが出る
                // (ContentView.isSidePanelSuppressedForWelcome)ので、v1.42 までと同じく「サイドパネルを表示/隠す」を置く。
                if preferences.sidePanelFeatureEnabled && menuCheckmarkState?.home.mode == .classic {
                    sidePanelVisibilityButton
                }
            } else {
                // ビューアに出ている本で見る(MenuCheckmarkState.shownBook.hasBook。監査 M-6)。
                let hasBook = menuCheckmarkState?.shownBook.hasBook == true

                // ウインドウ表示のときは、この設定のON/OFFで表示/非表示を切り替える。
                // フルスクリーン中は、この設定に関わらず常にフルスクリーン用の自動隠し/自動表示
                // (マウスを画面端に近づけたときだけ表示)が優先される。ONのときは、ウインドウ
                // 表示中でもフルスクリーンと同様、マウスを上下端に近づけると一時的に表示される
                // (ViewerView.bodyのshowToolbar/showProgressBar、
                // chromeAnswer参照)。
                //
                // 名前が「表示」と「隠す」で入れ替わる(sidePanelVisibilityButton のコメント)。キーはツールバーが macOS の標準の ⌥⌘T、
                // プログレスバーは標準の項目が無いので ⌥⌘P(利用者の指定で P。Finder の「パスバーを表示/隠す」と同じキー)。
                Button(ViewerPanelPart.toolbar.visibilityTitleKey(isHidden: menuCheckmarkState?.hideToolbar ?? false)) {
                    [weak focusedAppState] in
                    focusedAppState?.hideToolbar.toggle()
                }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(!hasBook)

                Button(ViewerPanelPart.progressBar.visibilityTitleKey(isHidden: menuCheckmarkState?.hideProgressBar ?? false)) {
                    [weak focusedAppState] in
                    focusedAppState?.hideProgressBar.toggle()
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(!hasBook)

                // サイドパネルは既定で常時表示。ONにすると、ツールバー/プログレスバーの
                // 「隠す」と同様、マウスをウインドウの端(環境設定「一般」タブで選んだ左右
                // どちらか)に近づけたときだけ一時的に表示される
                // (ContentView.sidePanelAnswer参照)。ウェルカム画面
                // (本を開いていない状態)でもボリューム一覧をたどれるようにしたい機能のため、
                // hideToolbar/hideProgressBarと異なりhasBookによる無効化はしない。
                //
                // 環境設定「一般」タブの「Enable Side Panel」がOFFのときは、この項目自体を
                // 無効化(.disabled)ではなくメニューから丸ごと省く。パネル自体が表示されない
                // 状態でこの項目だけ残しても意味が無いため(ユーザー要望)。Commandsも
                // ViewBuilderと同様に結果ビルダーのため、if で丸ごと省ける。
                if preferences.sidePanelFeatureEnabled {
                    // 本を開いていない間はどちらに倒してもパネルは出てこないため
                    // (ContentView.isSidePanelSuppressedForWelcome)、hideToolbar/hideProgressBarと
                    // 同じくグレーアウトする(効かない設定を触れるままにしない)。
                    sidePanelVisibilityButton.disabled(!hasBook)
                }

                Divider()

                Button("Show Page Grid") {
                    focusedAppState?.viewer?.performViewerAction(.showThumbnailGrid)
                }
                .disabled(!hasBook)

                Divider()

                // 実行中かどうかという明確なON/OFF状態があるため、Buttonではなく
                // Toggleにして、実行中は左にチェックマークが表示されるようにしている
                // (isOnの値自体はAppState側の状態から取るだけで、setクロージャでは
                // クリックのたびにトグル用のアクションを呼ぶだけでよい)。
                Toggle(
                    "Slideshow",
                    isOn: Binding(
                        get: { menuCheckmarkState?.viewer.isSlideshowActive ?? false },
                        set: { _ in focusedAppState?.viewer?.performViewerAction(.toggleSlideshow) }
                    )
                )
                .disabled(!hasBook)

                // ルーペ(qooViewer独自の追加機能)。スライドショーと同じ、実行中かどうかを
                // チェックマークで表すToggle形式(ユーザー要望: スライドショーと同じ並びに配置)。
                Toggle(
                    "Loupe",
                    isOn: Binding(
                        get: { menuCheckmarkState?.viewer.isLoupeActive ?? false },
                        set: { _ in focusedAppState?.viewer?.performViewerAction(.toggleLoupe) }
                    )
                )
                .disabled(!hasBook)

                Divider()

                // 見開き/単ページも同様に、ON/OFFのチェックマークで表す
                // (ONのとき見開き表示、OFFのとき単ページ表示)。
                // 以前はEPUB/PDFのファイル側が見開きを強制している間グレーアウトしていたが、
                // ユーザー要望によりそのロック自体を廃止したため、本を開いてさえいれば常に
                // 操作できる(LayoutStore.importSourceLayoutIfNeeded参照)。
                Toggle(
                    "Spread",
                    isOn: Binding(
                        get: { menuCheckmarkState?.viewer.isSpreadMode ?? false },
                        set: { _ in focusedAppState?.viewer?.performViewerAction(.toggleDisplayMode) }
                    )
                )
                .disabled(!hasBook)

                // 読み方向も同様に、現在右から左かどうかというON/OFF状態をチェックマークで表す
                // (ONのとき右から左=マンガの標準的な読み方向。「移動」メニューの各項目の
                // 左右の意味も、この値によって切り替わる)。
                // EPUBがpage-progression-directionで読み方向を明示している間は同様にグレーアウトする。
                Toggle(
                    "Right-to-Left",
                    isOn: Binding(
                        get: { menuCheckmarkState?.viewer.isRightToLeft ?? false },
                        set: { _ in focusedAppState?.viewer?.performViewerAction(.toggleReadingDirection) }
                    )
                )
                .disabled(!hasBook)

                // 古いスキャン本(紙の黄ばみ等)を、きっちりした白黒に見えるよう補正する機能
                // (ユーザー要望)。本単位で記憶するON/OFFのため、見開き/読み方向と同じ
                // チェックマーク付きToggle形式にする。EPUB/PDF由来のロックに相当するものが
                // 無いため、hasBook以外の無効化条件は無い。
                Toggle(
                    "Contrast Correction",
                    isOn: Binding(
                        get: { menuCheckmarkState?.viewer.isContrastCorrectionEnabled ?? false },
                        set: { _ in focusedAppState?.viewer?.performViewerAction(.toggleContrastCorrection) }
                    )
                )
                .disabled(!hasBook)

                // 表示モードの切り替えは複数から選ぶものなので、単純なON/OFFのToggleではなく
                // 直接選べるサブメニューにし、現在選ばれているモードにチェックマークを表示する。
                // 各モードには ⌘1〜⌘4 を割り当てている(cooViewer準拠。詳細は
                // ScalingMode.menuShortcutKeyのコメント参照)。
                MenuBarSubmenu("Cycle Display Mode", isEnabled: hasBook) {
                    ForEach(ScalingMode.allCases) { mode in
                        Toggle(
                            mode.titleKey,
                            isOn: Binding(
                                get: { menuCheckmarkState?.viewer.scalingMode == mode },
                                set: { isOn in
                                    guard isOn else { return }
                                    focusedAppState?.viewer?.setScalingMode(mode)
                                }
                            )
                        )
                        .keyboardShortcut(mode.menuShortcutKey, modifiers: .command)
                    }
                }

                Divider()

                // ピンチ拡大をメニューとキーからも(2026-09-27、監査 31。Preview と同じ ⌘+ / ⌘- / ⌘0)。
                // 中身は ViewerView.performZoomStep。拡大鏡の表示中は、ピンチと同じく拡大を拡大鏡に任せる。
                let isLoupeActive = menuCheckmarkState?.viewer.isLoupeActive ?? false
                let isPinchZoomed = menuCheckmarkState?.viewer.isPinchZoomed ?? false
                // 上限(環境設定の最大倍率)に達したら淡色(2026-10-04 の監査 V-19。以前は押せて何も起きなかった)。
                let isPinchZoomedToMax = menuCheckmarkState?.viewer.isPinchZoomedToMax ?? false
                Button("Zoom In") { [weak focusedAppState] in focusedAppState?.viewer?.performViewerZoom(.zoomIn) }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!hasBook || isLoupeActive || isPinchZoomedToMax)
                Button("Zoom Out") { [weak focusedAppState] in focusedAppState?.viewer?.performViewerZoom(.zoomOut) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!hasBook || isLoupeActive || !isPinchZoomed)
                Button("Reset Zoom") { [weak focusedAppState] in focusedAppState?.viewer?.performViewerZoom(.reset) }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!hasBook || isLoupeActive || !isPinchZoomed)

                // macOSが自動的に追加する「フルスクリーンにする」/「フルスクリーンを解除」は、
                // 左にアイコンが付くため、区切り線を挟まず同じ並びにしてしまうと、
                // 「見開き」「右から左へ」「表示モード切替」の文字列がアイコンの分だけ余分に
                // 右にインデントされてしまう。区切り線を入れてフルスクリーン項目を独立した
                // グループにすることで、この並びのインデントをそろえる。
                Divider()
            }
        }
    }

    /// 表示メニューの「サイドパネルを表示/隠す」⌃⌘S。本を開いている間の項目と、3つともOFF(ライブラリ・ファイルブラウザ・スマートライブラリ)のホームの項目で共用する(呼ぶ側が
    /// 環境設定「サイドパネルを有効にする」を見て、OFFなら丸ごと省く)。
    ///
    /// ツールバー・プログレスバーの項目とあわせて、チェックの付く「隠す」ではなく名前が「表示」と「隠す」で入れ替わる項目にした
    /// (2026-09-27、監査 20。macOS の「ツールバーを表示/隠す」「サイドバーを表示/隠す」と同じ形。キーもそれに合わせた)。
    private var sidePanelVisibilityButton: some View {
        let isHidden = menuCheckmarkState?.hideSidePanel ?? false
        return Button(ViewerPanelPart.sidePanel.visibilityTitleKey(isHidden: isHidden)) { [weak focusedAppState] in
            focusedAppState?.hideSidePanel.toggle()
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
    }
}
