import SwiftUI

/// 環境設定「外観」から進む、すりガラスの面1つ分の子ページ。
///
/// 「外観」の面の一覧(AppearanceSettingsView.panelsSection)の行を押すか、ビューアの
/// 帯や枠を右クリック →「調整…」(PanelPartContextMenu)で開く。ウインドウのタイトルは
/// 面の名前になり、ツールバーの「戻る」で一覧へ戻る。
///
/// ■ 載っているもの
/// 1. 「背景」: すりガラスの4項目(濃さ・重ねる色・色の濃さ・文字の影)。どの面も共通で、
///    `PanelSurface`から機械的に組み立てる(面を足してもここは触らなくてよい)。
///    隠していない状態を持つ3面とウェルカム画面には「ウインドウの背後を透かす」、
///    自動的に隠れる3面には「表示までの時間」が末尾に加わる(面ごとの分岐は
///    behindWindowGlassBinding(for:) / revealDelayBinding(for:) が持つ)。
/// 2. その面だけが持つもの:
///    ・ページ一覧パネル → サムネイルの大きさ・間隔・余白・キャプション・枠の色・
///      ホバー拡大・ホイールのスクロール量(thumbnailGridSection)
///    ・プログレスバー → カーソルを合わせたときのサムネイル(filmstripSection)
///    ・ウェルカム画面 → 一覧(札)のコレクション名の大きさと地の色(librarySection)と、
///      コレクションの中で本のカバーの下に何を書くか(collectionSection)
///    1つのパネルの見た目を決める設定は必ず同じページに揃える、という「外観」の方針
///    (AppearanceSettingsView冒頭参照)に従って、ここに同居させている。以前は1枚の長い画面の
///    中で「ページ一覧」「プログレスバーのサムネイル」という独立したセクションだった。
///
/// ■ 「初期設定に戻す」は置かない
/// 「外観」の一覧ページ末尾のものが、全部の面の設定ごと戻す。面ごとに戻すボタンを
/// 足すと、同じ名前のボタンで戻る範囲が違うものが2つ並ぶことになる(SettingsResetSectionの
/// 「文言は全画面で同じ」の方針と噛み合わない)。
struct PanelSurfaceSettingsView: View {
    let surface: PanelSurface
    /// 編集している外観の揃い(ノーマル/シークレット。AppearanceSettingsView が選んで渡す)。
    @ObservedObject var appearance: AppearanceSettings

    @EnvironmentObject private var preferences: AppPreferences
    /// 環境設定「表示言語」。ウインドウのタイトル(面の名前)を引くのに使う。
    @Environment(\.locale) private var locale

    /// 色の指定ダイアログの編集対象。`.sheet(item:)`へ渡すため`Identifiable`にしてある。
    private enum ColorTarget: Identifiable, Hashable {
        /// この面に重ねる色。プリセットを持たず、常にこのダイアログで決める。
        case surfaceTint
        /// ページ一覧で表示中のページを示す枠の色(「カスタム」を選んだとき)。
        case pageBorder
        /// プログレスバーのサムネイルで、カーソル位置のページを示す色(同上)。
        case filmstripHighlight
        /// コレクションの一覧(札)の地の色(「未指定 = 既定」から離れるとき)。
        case collectionTileBackground
        /// スマートライブラリのシリーズの束の、後ろの紙の色(「未指定 = 既定」から離れるとき)。
        case smartLibrarySeriesSheet
        /// ライブラリ/スマートライブラリの「余白を付ける」ときの余白の色(「未指定 = 既定の白」から離れるとき)。
        case collectionCoverMargin
        case smartLibraryCoverMargin

        var id: Self { self }

        var titleKey: LocalizedStringKey {
            switch self {
            case .surfaceTint: "Custom Panel Color"
            // 「表示中のページ」と「カーソル位置のページ」で指す対象は違うが、どちらも
            // 「サムネイル1枚を色で示す」ためのカスタム色なので、同じ見出しでよい。
            case .pageBorder, .filmstripHighlight: "Custom Highlight Color"
            case .collectionTileBackground: "Custom Tile Background Color"
            case .smartLibrarySeriesSheet: "Custom Series Stack Color"
            case .collectionCoverMargin, .smartLibraryCoverMargin: "Custom Cover Margin Color"
            }
        }
    }

    @State private var colorTarget: ColorTarget?
    /// 「カスタム」を選んでダイアログを開いた直前の選択。キャンセルされたら戻す(revert参照)。
    @State private var borderOptionBeforeCustomizing: PageBorderColorOption?
    @State private var filmstripHighlightOptionBeforeCustomizing: PageBorderColorOption?

    /// 濃さが0%のまま色を選んだときに、代わりに設定する濃さ(commitのコメント参照)。
    /// 選んだ色がはっきり分かり、かつすりガラスの質感も残る程度。
    private static let tintOpacityWhenFirstColored: Double = 0.25

    var body: some View {
        SettingsPaneContainer {
            backgroundSection
            switch surface {
            case .pageList: thumbnailGridSection
            case .progressBar: filmstripSection
            case .welcome: welcomeSections
            case .toolbar, .sidePanel, .overlays: EmptyView()
            }
        }
        // 子ページの間はウインドウのタイトルを面の名前にする(一覧では「外観」)。
        // `Text(key)`ではなく表示言語で引いたStringを渡す(PanelSurface.titleValue参照)。
        .navigationTitle(surface.title(language: locale))
        // シートは行ではなく画面の土台側に付ける(理由はSettingsColorRowのコメント参照)。
        .sheet(item: $colorTarget) { target in
            CustomColorPickerSheet(
                titleKey: target.titleKey,
                initialColor: currentColor(for: target),
                onCommit: { commit($0, for: target) },
                onCancel: { revert(target) }
            )
        }
    }

    // MARK: - 背景(すりガラス)

    private var backgroundSection: some View {
        let style = appearance.surfaceStyleBinding(for: surface)
        return Section {
            SettingsSlider(
                "Frosted Glass",
                value: style.materialOpacity,
                in: 0...1,
                step: 0.05,
                help: "Lowering this makes the panel more see-through. At 0% the blur is gone entirely and only the color below is left."
            ) { value in
                "\(Int((value * 100).rounded()))%"
            }
            SettingsColorRow(
                "Panel Color",
                color: style.wrappedValue.tintColor.color,
                help: "The color only shows once Color Strength is above 0%. Picking a color while it is 0% raises it for you, so you can see what you chose."
            ) {
                colorTarget = .surfaceTint
            }
            SettingsSlider(
                "Color Strength",
                value: style.tintOpacity,
                in: 0...1,
                step: 0.05,
                help: "0% leaves the panel exactly as it looks by default. 100% fills it with the color, which hides the frosted glass completely."
            ) { value in
                "\(Int((value * 100).rounded()))%"
            }
            SettingsSlider(
                "Shadow Behind Text",
                value: contentShadowLevelBinding(style),
                in: Double(PanelContentShadow.range.lowerBound)...Double(PanelContentShadow.range.upperBound),
                step: 1,
                help: "Outlines the text and icons so they stay readable whatever is behind them — a dark panel color, or a page showing through. 1 is the tightest outline and 5 spreads the most."
            ) { value in
                PanelContentShadow.displayText(forLevel: Int(value.rounded()), locale: preferences.effectiveLocale)
            }
            // ウインドウの背後(デスクトップ/他のウインドウ)を透かすすりガラスのスイッチ
            // (ユーザー要望)。持つのは、隠していない状態を持つ3面とウェルカム画面だけ
            // (behindWindowGlassBinding(for:)参照)。**既定はOFF** ―― 従来からのユーザーが
            // 設定を変更しなければ見た目が変わらないようにするため(ユーザーの指定。
            // AppPreferences.toolbarDockedGlassのコメント参照)。
            if let glassEnabled = behindWindowGlassBinding(for: surface) {
                SettingsToggle(
                    "Show What’s Behind the Window",
                    isOn: glassEnabled,
                    help: surface == .welcome
                        ? "Other windows and the desktop show through Home faintly, following the settings above. When off, Home stays plain, as before."
                        : "Other windows and the desktop show through faintly while this part is set to always show, following the settings above. When off, the always-visible look stays as before. The floating version shown while hidden is unaffected."
                )
            }
            // 自動的に隠れる3面(ツールバー・プログレスバー・サイドパネル)にだけ、
            // 「隠しているとき、端にカーソルを近づけてから表示されるまでの待ち時間」を添える
            // (ユーザーの指示で、面ごとの設定へ統合した)。すりガラスの4項目と
            // 違って全面に共通ではないので、面ごとの分岐はrevealDelayBinding(for:)が持つ。
            if let revealDelay = revealDelayBinding(for: surface) {
                SettingsSlider(
                    "Delay Before Showing",
                    value: revealDelay,
                    in: AppearanceSettings.autoRevealDelayRange,
                    step: 0.1,
                    help: "How long the pointer has to stay near the window edge before this part appears while it is hidden. In full screen the toolbar and progress bar are always hidden, so it applies there too."
                ) { value in
                    String(format: "%.1f s", value)
                }
            }
        } header: {
            Text("Background")
        }
    }

    /// 「表示までの時間」のBinding。自動的に隠れる面だけが持ち、それ以外はnil
    /// (ページ一覧パネルはキー/メニューで開閉するもので、浮かぶ表示は操作の結果として出る
    /// ものなので、どちらもカーソルを端へ近づけて出す仕組みを持たない)。
    private func revealDelayBinding(for surface: PanelSurface) -> Binding<Double>? {
        switch surface {
        case .toolbar: $appearance.toolbarRevealDelay
        case .progressBar: $appearance.progressBarRevealDelay
        case .sidePanel: $appearance.sidePanelRevealDelay
        case .pageList, .welcome, .overlays: nil
        }
    }

    /// 「ウインドウの背後を透かす」スイッチのBinding。隠していない(常に表示の)状態を
    /// 持つ3面と、ウェルカム画面だけが持つ。ページ一覧と浮かぶ表示は常にウインドウ内の
    /// 内容(ページ画像)の上に重なる面なので、背後のウインドウを透かす形は持たない。
    private func behindWindowGlassBinding(for surface: PanelSurface) -> Binding<Bool>? {
        switch surface {
        case .toolbar: $appearance.toolbarDockedGlass
        case .progressBar: $appearance.progressBarDockedGlass
        case .sidePanel: $appearance.sidePanelDockedGlass
        case .welcome: $appearance.welcomeGlass
        case .pageList, .overlays: nil
        }
    }

    /// 影の段階(Int)を`SettingsSlider`が扱う`Double`に橋渡しする。段階そのものは整数で
    /// 持っている(`PanelSurfaceStyle.contentShadowLevel`)ので、ここで丸めて往復させる。
    private func contentShadowLevelBinding(_ style: Binding<PanelSurfaceStyle>) -> Binding<Double> {
        Binding(
            get: { Double(style.wrappedValue.contentShadowLevel) },
            set: { style.wrappedValue.contentShadowLevel = Int($0.rounded()) }
        )
    }

    // MARK: - ページ一覧のサムネイル

    private var thumbnailGridSection: some View {
        Section {
            SettingsSlider(
                "Thumbnail Size",
                value: $appearance.thumbnailGridCellSize,
                in: AppearanceSettings.thumbnailGridCellSizeRange,
                step: 10
            ) { value in
                "\(Int(value)) pt"
            }
            SettingsSlider(
                "Horizontal Spacing",
                value: $appearance.thumbnailGridHorizontalSpacing,
                in: AppearanceSettings.thumbnailGridSpacingRange,
                step: 2
            ) { value in
                "\(Int(value)) pt"
            }
            SettingsSlider(
                "Vertical Spacing",
                value: $appearance.thumbnailGridVerticalSpacing,
                in: AppearanceSettings.thumbnailGridSpacingRange,
                step: 2
            ) { value in
                "\(Int(value)) pt"
            }
            SettingsSlider(
                "Side Margins",
                value: $appearance.thumbnailGridHorizontalMarginPercent,
                in: AppearanceSettings.thumbnailGridMarginPercentRange,
                step: 1,
                help: "Percentage of the viewer area left empty on each side of the page list. The number of columns is calculated from the remaining width, the thumbnail size, and the spacing."
            ) { value in
                "\(Int(value))%"
            }
            SettingsSlider(
                "Top and Bottom Margins",
                value: $appearance.thumbnailGridVerticalMarginPercent,
                in: AppearanceSettings.thumbnailGridMarginPercentRange,
                step: 1
            ) { value in
                "\(Int(value))%"
            }
            // ここから下がユーザー要望による追加分。
            SettingsPicker("Caption Under Each Thumbnail", selection: $appearance.thumbnailGridCaptionStyle)
            SettingsSlider(
                "Caption Size",
                value: $appearance.thumbnailGridCaptionFontSize,
                in: AppearanceSettings.thumbnailGridCaptionFontSizeRange,
                step: 1
            ) { value in
                "\(Int(value)) pt"
            }
            // キャプションを出さない設定のときは、大きさを決めても何も起きない。
            .disabled(appearance.thumbnailGridCaptionStyle == .none)
            SettingsPicker("Current Page Highlight", selection: borderColorSelection)
            // サムネイルにカーソルを合わせたときの拡大プレビュー。**この2つはページ一覧に
            // しか効かない**ため、環境設定「閲覧中の動作」の「サムネイルプレビュー」から
            // ここへ移した(ユーザーの指摘: あちらには4箇所すべてに効く「表示までの時間」も
            // 並んでいて、どれがどこに効くのか分からない)。あちらには共通の項目だけが残っている。
            //
            // サイドパネルのページモード・ブックマーク/レイアウトの編集・書き出しウインドウの
            // 同種のプレビューは、この設定に関わらず常に出る(ユーザー指示: あれらのサムネイルは
            // サイズ調整が無く、拡大が無いと何のページか分からなくなるため)。
            SettingsToggle(
                "Show a Larger Preview on Hover",
                isOn: $appearance.showThumbnailHoverPreview,
                help: "Applies to the page list only."
            )
            // 「表示中のサムネイルの拡大画像を先読み」は、メモリの使用量に直結する設定を
            // 1画面に集める方針(ユーザー要望)により「キャッシュ」画面へ移した
            // (CacheSettingsView参照。ページ一覧にしか効かない点は変わらない)。
            // ホイールのスクロール行数。見た目の設定ではないが、**ページ一覧パネルにしか
            // 効かない**のでここへ移した(ユーザーの指示。移す前は環境設定「閲覧中の動作」に
            // 「ページ一覧」という別のセクションとして置かれていた)。
            SettingsSlider(
                "Rows per Wheel Notch",
                value: $appearance.thumbnailGridWheelScrollRows,
                in: AppearanceSettings.thumbnailGridWheelScrollRowsRange,
                step: 0.1,
                help: "Applies to a physical mouse wheel only. Trackpad scrolling is unchanged.",
                showsStepper: true
            ) { value in
                // 0.1刻みなので、整数のときも「1.0」と書いて桁数を揃える
                // (ドラッグ中に小数点が出たり消えたりして行が揺れるのを防ぐ)。
                String(format: "%.1f", value)
            }
        } header: {
            Text("Thumbnails")
        }
    }

    // MARK: - ウェルカム画面(ライブラリ / コレクション)

    /// ウェルカム画面だけが持つ2つのセクション。**画面の階層に合わせて分けてある**
    /// (ユーザー指示 2026-09-09。一度は1つの「コレクション」セクションに3行まとめたが、
    /// 一覧側の設定と中身側の設定が混ざって読めなかった)。
    ///
    /// - **ライブラリ** … コレクションの一覧(札)の見え方。ここに並ぶのはコレクションなので、
    ///   設定も「コレクション名の大きさ」1行。
    /// - **コレクション** … コレクションを開いた中(本のカバーが並ぶ画面)の見え方。
    ///
    /// この順に並ぶのは、画面としても一覧を見てから中へ入るため。
    @ViewBuilder
    private var welcomeSections: some View {
        librarySection
        collectionSection
        smartLibrarySection
        homeScrollingSection
    }

    /// ホーム画面の一覧を物理マウスホイールで転がしたときの、1ノッチぶんのスクロール量
    /// (ユーザー要望 2026-09-23。`HomeWheelScroll`)。
    ///
    /// ページ一覧の「ホイール1ノッチあたりの行数」(thumbnailGridSection の末尾)と同じ扱いで、
    /// 見た目の設定ではないが**ホーム画面にしか効かない**のでこの画面に置いてある。
    /// 上の3つ(ライブラリ・コレクション・スマートライブラリ)は画面の一部ごとの設定だが、
    /// これはホーム画面のどの一覧にも効くので、末尾に別のセクションとして分けてある。
    ///
    /// 2つに分けてあるのは、リストは行が22ptと低く、アイコン/グリッドは1行が画面を占めるほど
    /// 高いため ―― 片方に合う行数がもう片方では極端になる(ユーザーの指示)。
    private var homeScrollingSection: some View {
        Section {
            SettingsSlider(
                "Rows per Wheel Notch in Lists",
                value: $appearance.homeListWheelScrollRows,
                in: AppearanceSettings.homeListWheelScrollRowsRange,
                step: 0.5,
                help: "The file browser's list and folder tree, and the smart library's list. Applies to a physical mouse wheel only; trackpad scrolling is unchanged."
            ) { value in
                // 0.5刻みなので、整数のときも「3.0」と書いて桁数を揃える
                // (ドラッグ中に小数点が出たり消えたりして行が揺れるのを防ぐ。ページ一覧と同じ)。
                String(format: "%.1f", value)
            }
            SettingsSlider(
                "Grid Rows per Wheel Notch in Icon Views",
                value: $appearance.homeGridWheelScrollRows,
                in: AppearanceSettings.homeGridWheelScrollRowsRange,
                step: 0.5,
                help: "The file browser's icon view, the collection list, the covers inside a collection, and the smart library's grid. Applies to a physical mouse wheel only; trackpad scrolling is unchanged."
            ) { value in
                String(format: "%.1f", value)
            }
        } header: {
            Text("Scrolling")
        }
    }

    /// スマートライブラリの表紙の下の文字の大きさ、束の後ろの紙の色、束の冊数バッジの大きさ(2026-09-22、利用者の要望)。
    private var smartLibrarySection: some View {
        Section {
            SettingsSlider(
                "Caption Size",
                value: $appearance.smartLibraryCaptionFontSize,
                in: AppearanceSettings.smartLibraryCaptionFontSizeRange,
                step: 1
            ) { value in
                "\(Int(value)) pt"
            }
            SettingsColorRow(
                "Series Stack Color",
                color: appearance.effectiveSmartLibrarySeriesSheet,
                help: "The sheets drawn behind the first cover when books are grouped by series. Until you pick a color it follows the Light/Dark appearance.",
                reset: appearance.smartLibrarySeriesSheetColor == nil
                    ? nil
                    : { appearance.smartLibrarySeriesSheetColor = nil }
            ) {
                colorTarget = .smartLibrarySeriesSheet
            }
            // 環境設定「スマートライブラリ」の「形の合わせ方」が「余白を付ける」のときの余白(2026-09-24、利用者の要望。既定は白)。
            SettingsColorRow(
                "Cover Margin Color",
                color: appearance.effectiveSmartLibraryCoverMargin,
                help: "Fills the space around a cover when Fit to Shape is set to Add Margins in the Smart Library settings.",
                reset: appearance.smartLibraryCoverMarginColor == nil
                    ? nil
                    : { appearance.smartLibraryCoverMarginColor = nil }
            ) {
                colorTarget = .smartLibraryCoverMargin
            }
            // 束の冊数バッジ(ライブラリの札のものと同じ 3 段。2026-09-22、利用者の要望)。
            SettingsPicker("Book Count Badge Size", selection: $appearance.smartLibraryBadgeSize)
        } header: {
            Text("Smart Library")
        }
    }

    /// コレクションの一覧(札)の見え方。札の下の名前の大きさ(`CollectionTile`。既定13pt =
    /// 設定にする前の`Text`の既定 = macOSの`.body`)と、札の地の色。
    ///
    /// 地の色は**アプリ全体で1つ**。以前はライブラリごと(ウェルカム画面の歯車 →
    /// LibrarySettingsPopover)だったが、ライブラリを選び直すたびに一覧の地の色が入れ替わる
    /// のは外観として落ち着かないので、ここへ移した(ユーザー指示 2026-09-09。経緯は
    /// AppPreferences.collectionTileBackgroundColor参照)。カバーの縦横比と切り取る位置は
    /// ライブラリごとのままなので、引き続きウェルカム画面の歯車にある ―― あちらは
    /// 「そのライブラリの本をどう見せるか」で、アプリの外観の設定ではない。
    private var librarySection: some View {
        Section {
            SettingsSlider(
                "Collection Name Size",
                value: $appearance.collectionTileNameFontSize,
                in: AppearanceSettings.collectionTileNameFontSizeRange,
                step: 1
            ) { value in
                "\(Int(value)) pt"
            }
            // 札の右下の冊数バッジの大きさ(ユーザー要望 2026-09-13。3段。
            // CollectionTileBadgeSize参照)。
            SettingsPicker("Book Count Badge Size", selection: $appearance.collectionTileBadgeSize)
            SettingsColorRow(
                "Tile Background Color",
                color: appearance.effectiveCollectionTileBackground,
                help: "The backdrop each collection's covers are laid out on. Until you pick a color it follows the Light/Dark appearance.",
                // 色を決めてあるときだけ、既定(外観に追従する薄い地)へ戻す道を出す。
                reset: appearance.collectionTileBackgroundColor == nil
                    ? nil
                    : { appearance.collectionTileBackgroundColor = nil }
            ) {
                colorTarget = .collectionTileBackground
            }
            // ライブラリの設定(歯車)の「形の合わせ方」が「余白を付ける」のときの余白(2026-09-24、利用者の要望。既定は白)。
            // ライブラリごとではなくアプリで 1 つ(札の地の色と同じく外観の設定)。
            SettingsColorRow(
                "Cover Margin Color",
                color: appearance.effectiveCollectionCoverMargin,
                help: "Fills the space around a cover when a collection group’s Fit to Shape is set to Add Margins.",
                reset: appearance.collectionCoverMarginColor == nil
                    ? nil
                    : { appearance.collectionCoverMarginColor = nil }
            ) {
                colorTarget = .collectionCoverMargin
            }
        } header: {
            // コレクションの一覧(タイルの並ぶ画面)の見た目。2026-12-05 までの見出しは「ライブラリ」(下の「コレクション」= コレクションの
            // 中の見た目、と対)。機能の名前を「コレクション」へ改めたとき、いったん両方が「コレクション」になっていた。
            Text("Collection List")
        }
    }

    /// コレクションの中(棚を開いた画面)で、本のカバーの下に何を書くか・その大きさ
    /// (ユーザー要望 2026-09-09)。
    ///
    /// **コレクションごとの設定にはしない。** 最初はコレクションの設定(歯車 →
    /// CollectionSettingsPopover)へ置く案だったが、あの面はコレクション1つだけに効くので、
    /// 棚ごとに下の文字が変わることになる ―― 一覧としての見え方が揃わないうえ、棚を作るたびに
    /// 設定し直すことになる。アプリ全体の外観の設定として、ページ一覧のキャプション
    /// (thumbnailGridSection)と同じ形で持たせる(ユーザーの判断)。
    ///
    /// 「タイトル」は書誌メタデータのタイトルで、未登録の本では「メタデータの編集」が候補として
    /// 出すもの(ファイル名からの推測)がそのまま出る。どちらも取れないときはファイル名へ落ちる
    /// (CollectionDetailView.caption(for:)参照)。
    private var collectionSection: some View {
        Section {
            SettingsPicker(
                "Caption Under Each Cover", selection: $appearance.collectionCoverCaptionStyle
            )
            SettingsSlider(
                "Caption Size",
                value: $appearance.collectionCoverCaptionFontSize,
                in: AppearanceSettings.collectionCoverCaptionFontSizeRange,
                step: 1
            ) { value in
                "\(Int(value)) pt"
            }
            // 文字を出さない設定のときは、大きさを決めても何も起きない
            // (ページ一覧の「文字の大きさ」と同じ扱い)。
            .disabled(appearance.collectionCoverCaptionStyle == .none)
        } header: {
            Text("Collections")
        }
    }

    // MARK: - プログレスバーのフィルムストリップ

    /// プログレスバーにカーソルを合わせたときに出るフィルムストリップの見え方
    /// (ユーザー要望: グレーアウトの有無・文字の大きさ・枚数・強調の色と太さを選びたい)。
    ///
    /// 表示のON/OFF(「カーソルを合わせたページをプレビュー」)も、以前あった環境設定
    /// 「閲覧中の動作」からこのセクションへ移してある ―― ON/OFFだけ別の画面に残すと、
    /// ページ一覧の設定が2画面に分かれていたときとまったく同じ
    /// 「どれがどこに効くのか分からない」状態になるため。
    /// リセットの担当も一緒に移してある(AppPreferences.keys(for:)の.appearance参照。
    /// **画面の置き場所とkeys(for:)は必ず揃えること**)。
    ///
    /// OFFのときはサムネイル自体が出ないので、以下の項目は何も変えない。効かない設定を
    /// 触れるままにしておくと壊れているように見えるため、まとめて灰色にする
    /// (ページ一覧の「文字の大きさ」がキャプション無しのときに灰色になるのと同じ)。
    private var filmstripSection: some View {
        Section {
            SettingsToggle(
                "Preview the Page Under the Pointer",
                isOn: $appearance.showProgressBarThumbnailPreview,
                help: "When off, hovering over the progress bar shows just the page number under the pointer, and no thumbnails are loaded."
            )
            Group {
                SettingsSlider(
                    "Number of Thumbnails",
                    value: $appearance.filmstripThumbnailCount,
                    in: AppearanceSettings.filmstripThumbnailCountRange,
                    step: 1,
                    help: "The thumbnails always fill the width of the bar, so showing fewer of them makes each one larger."
                ) { value in
                    "\(Int(value))"
                }
                // ページ一覧の同名の設定と同じ意味・同じ名前(効く先だけが違う)。選択肢は
                // あちらより1つ多い ―― フィルムストリップは元々2行出しているため
                // (FilmstripCaptionStyle参照)。
                SettingsPicker(
                    "Caption Under Each Thumbnail",
                    selection: $appearance.filmstripCaptionStyle,
                    help: "The page number under the pointer is always shown. When file names are hidden, so is the location line above thumbnails that live in a folder inside the book."
                )
                // ページ一覧の同名の設定とまったく同じ意味(サムネイルに添える文字の大きさ)なので、
                // 同じ名前にしてある。効く先はこちらがフィルムストリップ、あちらがページ一覧。
                SettingsSlider(
                    "Caption Size",
                    value: $appearance.filmstripFontSize,
                    in: AppearanceSettings.filmstripFontSizeRange,
                    step: 1,
                    help: "Applies to the file name, the page number, and the location shown above thumbnails that live in a folder inside the book."
                ) { value in
                    "\(Int(value)) pt"
                }
                SettingsToggle(
                    "Dim the Other Pages",
                    isOn: $appearance.filmstripDimsOtherPages,
                    help: "Dimming every thumbnail except the one under the pointer makes that one stand out. Turn this off to see them all at full brightness — the one under the pointer is still marked by its border and page number."
                )
                SettingsPicker("Highlight Color", selection: filmstripHighlightColorSelection)
                SettingsSlider(
                    "Highlight Thickness",
                    value: $appearance.filmstripHighlightBorderWidth,
                    in: AppearanceSettings.filmstripHighlightBorderWidthRange,
                    step: 1,
                    help: "The thickness of the border around the thumbnail under the pointer."
                ) { value in
                    "\(Int(value)) pt"
                }
            }
            .disabled(!appearance.showProgressBarThumbnailPreview)
        } header: {
            // 見出しに「フィルムストリップ」は使わない ―― この機能を指す言葉として
            // ユーザーには通じない(ユーザーの指摘)。コード内のコメント・型名は開発者向けなので
            // 従来どおり「フィルムストリップ」のままにしてある。
            // ページの名前が「プログレスバー」なので、見出しは「サムネイル」だけでよい
            // (ページ一覧パネルのページのサムネイルのセクションと同じ見出し)。
            Text("Thumbnails")
        }
    }

    // MARK: - プリセット付きポップアップ

    /// 「表示中のページを示す枠の色」ポップアップ用のBinding。値を保存するだけでなく、
    /// 「カスタム」が選ばれたらその場で色の指定ダイアログを開く。
    ///
    /// `.onChange`ではなくBindingの`set`側で開いているのは、**既に「カスタム」が選ばれている
    /// 状態でもう一度「カスタム」を選び直したとき**にも開けるようにするため。`.onChange`は
    /// 値が変わったときにしか呼ばれないので、その場合に何も起きず、一度別のプリセットへ
    /// 逃げてから戻る以外に色を編集し直す方法が無くなってしまう。
    private var borderColorSelection: Binding<PageBorderColorOption> {
        Binding(
            get: { appearance.thumbnailGridBorderColorOption },
            set: { newValue in
                let previous = appearance.thumbnailGridBorderColorOption
                appearance.thumbnailGridBorderColorOption = newValue
                guard newValue == .custom else { return }
                borderOptionBeforeCustomizing = previous
                colorTarget = .pageBorder
            }
        )
    }

    /// フィルムストリップの「カーソル位置の強調色」ポップアップ用のBinding(同上)。
    private var filmstripHighlightColorSelection: Binding<PageBorderColorOption> {
        Binding(
            get: { appearance.filmstripHighlightColorOption },
            set: { newValue in
                let previous = appearance.filmstripHighlightColorOption
                appearance.filmstripHighlightColorOption = newValue
                guard newValue == .custom else { return }
                filmstripHighlightOptionBeforeCustomizing = previous
                colorTarget = .filmstripHighlight
            }
        )
    }

    // MARK: - ダイアログの読み書き

    private func currentColor(for target: ColorTarget) -> RGBColorValue {
        switch target {
        case .surfaceTint: appearance.surfaceStyle(for: surface).tintColor
        case .pageBorder: appearance.thumbnailGridBorderCustomColor
        case .filmstripHighlight: appearance.filmstripHighlightCustomColor
        // 未指定のまま開いたときは、既定の見た目に近い中間のグレーから始める(真っ黒から
        // 始めると、少し変えたいだけの人が毎回遠回りになる)。
        case .collectionTileBackground:
            appearance.collectionTileBackgroundColor
                ?? RGBColorValue(red: 128, green: 128, blue: 128)
        case .smartLibrarySeriesSheet:
            appearance.smartLibrarySeriesSheetColor
                ?? RGBColorValue(red: 200, green: 200, blue: 200)
        case .collectionCoverMargin:
            appearance.collectionCoverMarginColor ?? AppearanceSettings.defaultCoverMarginRGB
        case .smartLibraryCoverMargin:
            appearance.smartLibraryCoverMarginColor ?? AppearanceSettings.defaultCoverMarginRGB
        }
    }

    private func commit(_ color: RGBColorValue, for target: ColorTarget) {
        switch target {
        case .surfaceTint:
            var style = appearance.surfaceStyle(for: surface)
            style.tintColor = color
            // ユーザー報告: 色を変えても見た目が変わらない。
            //
            // 原因は不具合ではなく、この2段構えの分かりにくさだった。既定の「背景色の濃さ」は
            // 0%(=完全に透明)なので、**色を選んでも1ピクセルも変わらない**。保存も描画も
            // 正しく動いているのに、操作の結果が画面のどこにも現れないため、壊れているように見える。
            //
            // 色をわざわざ選ぶのは「その色にしたい」という明確な意思表示なので、濃さが
            // まだ0のときだけ、見える濃さまで上げる。すでに自分で濃さを決めている場合
            // (0より大きい)は、その値を尊重して触らない。上げすぎると今度は
            // すりガラスが完全に潰れてしまうため、控えめな値にしてある。
            if style.tintOpacity == 0 {
                style.tintOpacity = Self.tintOpacityWhenFirstColored
            }
            appearance.setSurfaceStyle(style, for: surface)
        case .pageBorder:
            appearance.thumbnailGridBorderCustomColor = color
        case .filmstripHighlight:
            appearance.filmstripHighlightCustomColor = color
        case .collectionTileBackground:
            appearance.collectionTileBackgroundColor = color
        case .smartLibrarySeriesSheet:
            appearance.smartLibrarySeriesSheetColor = color
        case .collectionCoverMargin:
            appearance.collectionCoverMarginColor = color
        case .smartLibraryCoverMargin:
            appearance.smartLibraryCoverMarginColor = color
        }
    }

    /// キャンセルされたときの後始末。プリセットのポップアップから「カスタム」を選んで
    /// 開いた場合だけ、その選択自体を開く前の値へ戻す(「キャンセルしたのに色の種類だけ
    /// 変わってしまった」を防ぐため)。直前も「カスタム」だったなら、色だけが元のまま残る。
    ///
    /// 面の重ね色と札の地の色にはプリセットが無く、ダイアログを開くこと自体が設定を
    /// 変えないので、戻すものが無い。
    private func revert(_ target: ColorTarget) {
        switch target {
        case .surfaceTint:
            break
        case .pageBorder:
            if let previous = borderOptionBeforeCustomizing {
                appearance.thumbnailGridBorderColorOption = previous
            }
            borderOptionBeforeCustomizing = nil
        case .filmstripHighlight:
            if let previous = filmstripHighlightOptionBeforeCustomizing {
                appearance.filmstripHighlightColorOption = previous
            }
            filmstripHighlightOptionBeforeCustomizing = nil
        // 札の地の色もプリセットを持たない(ダイアログを開くだけでは何も変わらない)。
        case .collectionTileBackground, .smartLibrarySeriesSheet, .collectionCoverMargin, .smartLibraryCoverMargin:
            break
        }
    }
}
