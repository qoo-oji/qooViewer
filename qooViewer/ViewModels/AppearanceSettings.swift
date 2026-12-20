import AppKit
import Combine
import SwiftUI

/// 外観の設定のひと揃いが、どのウインドウのためのものか(2026-09-22、ユーザー要望)。
///
/// ノーマルウインドウ用(`.normal`)が従来からの設定で、保存キーも従来のまま。シークレットウインドウ用(`.privateWindow`)は
/// 環境設定「外観」の「シークレットウインドウに固有の外観を適用」を ON にしたときだけ使われ、同じキーの末尾に
/// `.privateWindow` を付けた別のキーへ保存する(AppPreferences.privateWindowsUseOwnAppearance参照)。
///
/// `nonisolated` にはしない ―― 環境設定のポップアップ(SettingsOption。メインアクター)に適合させるので、ほかの選択肢の型
/// (AppAppearance など)と同じくメインアクターに置く(nonisolated にすると、CI の Xcode 26.6 が適合を警告 = エラーにする)。
enum AppearanceProfile: String, CaseIterable, Hashable, Sendable {
    case normal
    case privateWindow

    /// この揃いの保存キー。ノーマルは従来のキーそのもの(既存の利用者の設定をそのまま読むため)。
    func key(_ base: String) -> String {
        switch self {
        case .normal: base
        case .privateWindow: base + ".privateWindow"
        }
    }
}

/// 環境設定「外観」タブの設定一式(2026-09-22 に AppPreferences から切り出した)。
///
/// ■ なぜ AppPreferences から分けたのか
/// ノーマルウインドウとシークレットウインドウで別々の外観を使えるようにするため(ユーザー要望)。外観タブの設定は
/// **全部**が対象で(ユーザーの決定)、同じ名前の設定が2揃い同時に生きている必要がある。1つの AppPreferences の中に
/// 2揃いを持たせると、読む側(ページ一覧・プログレスバー・すりガラスの面など)がどのウインドウの値かを毎回選ぶ
/// ことになるので、揃いを1つの型にし、ウインドウごとに環境オブジェクトとして渡す(ContentView。どちらを渡すかは
/// AppPreferences.appearance(forPrivateWindow:))。読む側は `@EnvironmentObject var appearance: AppearanceSettings`
/// を見るだけで、自分がどちらのウインドウにいるかを知らなくてよい。
///
/// 本のウインドウ以外(環境設定・補助ウインドウ・メニューバー)はノーマルの揃いを見る(QooViewerApp が
/// どのシーンにも `preferences.appearance` を渡す)。
///
/// ■ ライト/ダーク(appAppearance)
/// ノーマルの揃いの値だけが、実際のアプリの保存先のときだけ、アプリ全体(`NSApp.appearance`)に効く(テストの suite では外へ出る
/// 副作用を起こさない。AppPreferences.sharesGlobalState と同じ考え方)。シークレットの揃いの値は、
/// そのウインドウの `NSWindow.appearance` として ContentView が掛ける(WindowAppearance参照)。
@MainActor
final class AppearanceSettings: ObservableObject {
    let profile: AppearanceProfile
    let objectWillChange = ObservableObjectPublisher()
    /// 宣言したすべての設定(宣言の順)。
    private(set) var settings: [AnySetting] = []

    /// ビューワーの背景色(プリセット、または「カスタム」)
    @Setting("qooViewer.pref.backgroundColorOption") var backgroundColorOption: BackgroundColorOption = .black
    /// `backgroundColorOption`が`.custom`のときに使う、ユーザーが自分で指定した背景色。
    /// 環境設定「外観」の「ビューア」→「背景色」で「カスタム」を選ぶと開くダイアログ
    /// (CustomColorPickerSheet)で編集する。
    ///
    /// プリセット側(`backgroundColorOption`)とは独立に保存しているので、いったんプリセットの
    /// 黒に戻してから再び「カスタム」を選び直しても、作った色はそのまま残る。
    @Setting("qooViewer.pref.customBackgroundColor", decode: RGBColorValue.init(hexString:), encode: \.hexString)
    var customBackgroundColor: RGBColorValue = AppearanceSettings.defaultCustomBackgroundColor
    /// カスタム背景色をまだ一度も指定していないときの初期値(暗めのグレー)。
    /// 既定のプリセットである黒と近すぎず、かつ長時間の閲覧で目に痛くない明るさを選んである。
    static let defaultCustomBackgroundColor = RGBColorValue(red: 64, green: 64, blue: 64)

    /// 実際にビューワーの背景を塗るのに使う色。プリセットとカスタムの解決をここ1箇所に集約し、
    /// 表示側(ViewerView・実寸表示ウインドウ)が`.custom`の扱いを個別に持たなくて済むようにしている。
    var effectiveBackgroundColor: Color {
        backgroundColorOption.presetColor ?? customBackgroundColor.color
    }

    /// 自動隠し中のツールバーを、カーソルをウインドウの端へ近づけてから実際に表示するまでの
    /// 待ち時間(秒)。既定は0=これまでどおり即座に表示する。
    ///
    /// ユーザー要望: 別のウインドウやメニューバーへカーソルを動かしたいだけなのに、通りすがりで
    /// 隠していた部分が反応するのが鬱陶しいことがある。待っている間にカーソルを端から離せば
    /// 表示されないままになる(EdgeReveal参照)。
    ///
    /// 待ち時間はツールバー・プログレスバー・サイドパネルで**別々に**持つ(ユーザー要望)。
    /// ツールバーとプログレスバーは従来どおり「上端/下端どちらの帯でも両方が対象」という
    /// 同じきっかけで表示されるが、そこから何秒待つかだけがこの3つの値で決まる。
    ///
    /// 環境設定の画面上は「外観」の面ごとのセクション(ツールバー/プログレスバー/サイドパネル)に
    /// あり、リセットの担当もそちらの画面になる。
    @Setting("qooViewer.pref.toolbarRevealDelay", range: AppearanceSettings.autoRevealDelayRange)
    var toolbarRevealDelay: Double = 0
    /// プログレスバー側の同じもの(toolbarRevealDelay参照)。
    @Setting("qooViewer.pref.progressBarRevealDelay", range: AppearanceSettings.autoRevealDelayRange)
    var progressBarRevealDelay: Double = 0
    /// サイドパネル側の同じもの(toolbarRevealDelay参照)。こちらのきっかけは左右どちらかの
    /// 端の帯(ContentView.sidePanelAnswer参照)。
    @Setting("qooViewer.pref.sidePanelRevealDelay", range: AppearanceSettings.autoRevealDelayRange)
    var sidePanelRevealDelay: Double = 0
    /// 隠していない(常に表示の)状態のツールバーにも、ウインドウの背後(デスクトップ/
    /// 他のウインドウ)がうっすら透けるすりガラスを敷くかどうか。
    ///
    /// **既定はOFF** ―― 従来からのユーザーが設定を変更しなければ、見た目が1ピクセルも
    /// 変わらないようにするため(ユーザーの指定。面ごとの設定の既定値と同じ方針)。
    /// OFFのときの常時表示側は従来どおりの見た目 ―― ツールバー/プログレスバーは
    /// 色の層だけ(重ね色の設定は従来から常時表示にも効いていたので、それはOFFでも効く)、
    /// サイドパネルはウインドウ内をぼかすサイドバーのすりガラス。
    /// 自動的に隠す設定で画像の上に浮かべる帯/パネルには、この設定は関係しない。
    @Setting("qooViewer.pref.toolbarDockedGlass") var toolbarDockedGlass = false
    /// プログレスバー側の同じもの(toolbarDockedGlass参照)。
    @Setting("qooViewer.pref.progressBarDockedGlass") var progressBarDockedGlass = false
    /// サイドパネル側の同じもの(toolbarDockedGlass参照)。
    @Setting("qooViewer.pref.sidePanelDockedGlass") var sidePanelDockedGlass = false
    /// ウェルカム画面版の同じもの(toolbarDockedGlass参照。既定OFFの理由も同じ)。
    /// ウェルカム画面には「隠す」状態が無いので、これは画面全体のすりガラス
    /// (と面の設定一式)を使うかどうかのスイッチになる。OFFなら従来どおり、
    /// ウインドウの地の色のまま何も敷かない(WelcomeView参照)。
    @Setting("qooViewer.pref.welcomeGlass") var welcomeGlass = false
    /// コレクションの中で、本のカバーの下に何を書くか(CollectionCoverCaptionStyle参照)。
    /// 既定は「表示しない」= 従来どおりカバーだけが並ぶ。
    ///
    /// すりガラスの設定ではないが、**ウェルカム画面の見え方を決める設定はウェルカム画面の
    /// ページに揃える**という「外観」の方針(AppearanceSettingsView冒頭)に従って、
    /// 環境設定「外観」→「ウェルカム画面」に置いてある。
    @Setting("qooViewer.pref.collectionCoverCaptionStyle") var collectionCoverCaptionStyle: CollectionCoverCaptionStyle = .none
    /// カバーの下の文字の大きさ(pt)。
    ///
    /// 既定の10ptは、設定にする前に使っていた`.caption`の実寸そのもの ―― 既定値のままなら
    /// 見た目は1ピクセルも変わらない(filmstripFontSize / thumbnailGridCaptionFontSizeと
    /// 同じ考え方)。**範囲もページ一覧の「文字の大きさ」と揃えてある**(片方だけ別の範囲にしない)。
    @Setting("qooViewer.pref.collectionCoverCaptionFontSize", range: AppearanceSettings.collectionCoverCaptionFontSizeRange)
    var collectionCoverCaptionFontSize: Double = 10
    static let collectionCoverCaptionFontSizeRange: ClosedRange<Double> = 8...20

    /// コレクションの一覧(札)で、札の下に出るコレクション名の文字の大きさ(pt)。
    ///
    /// 既定の13ptは、設定にする前の`Text`の既定(macOSの`.body` = システムのフォントサイズ)
    /// そのもの ―― 既定値のままなら見た目は1ピクセルも変わらない。範囲は上の2つと揃える。
    @Setting("qooViewer.pref.collectionTileNameFontSize", range: AppearanceSettings.collectionTileNameFontSizeRange)
    var collectionTileNameFontSize: Double = 13
    static let collectionTileNameFontSizeRange: ClosedRange<Double> = 8...20

    /// コレクションの札の右下に出す冊数バッジの大きさ(ユーザー要望 2026-09-13。
    /// CollectionTileBadgeSize参照)。既定の`.small`は設定にする前の大きさ。
    @Setting("qooViewer.pref.collectionTileBadgeSize") var collectionTileBadgeSize: CollectionTileBadgeSize = .small

    /// コレクションの一覧(札)の地の色。**nil = 既定**(`defaultCollectionTileBackground`)。
    ///
    /// ■ ライブラリごとの設定から、アプリ全体で1つの設定へ移した(ユーザー指示 2026-09-09)
    /// 最初はライブラリ1つ分の設定(ウェルカム画面の歯車 → LibrarySettingsPopover)として
    /// `BookLibrary.coverBackgroundColorRaw`に持たせていたが、棚の地の色はライブラリを
    /// 切り替えるたびに変わってよいものではない ―― 帯でライブラリを選び直すたびに一覧の
    /// 地の色が入れ替わると、同じアプリの同じ画面には見えなくなる。カバーの形と切り取る
    /// 位置(こちらはライブラリごとのまま)と違って、これは「アプリの外観」の設定なので、
    /// 環境設定「外観」→「パネル」→「ウェルカム画面」の「ライブラリ」へ移した。
    ///
    /// ■ nilを残してあるのは、既定の地が明暗の外観に追従するため
    /// 既定は`Color.primary.opacity(0.07)`= ライト/ダークのどちらにも馴染む薄い地で、
    /// 色を1つ決め打ちで保存するとこの追従が失われる。「未指定」を別の状態として持ち、
    /// 「初期設定に戻す」とは別に、行の右の矢印ボタンでいつでもここへ戻せる。
    @Setting("qooViewer.pref.collectionTileBackgroundColor", decode: RGBColorValue.init(hexString:), encode: \.?.hexString)
    var collectionTileBackgroundColor: RGBColorValue? = nil

    /// スマートライブラリの表紙の下の文字(題・著者、シリーズの束ならシリーズ名・著者)の大きさ(pt。2026-09-22、利用者の要望)。
    /// 既定の10ptは設定にする前の`.caption`の実寸。範囲はコレクションの「カバーの下の文字」と揃える。
    @Setting("qooViewer.pref.smartLibraryCaptionFontSize", range: AppearanceSettings.smartLibraryCaptionFontSizeRange)
    var smartLibraryCaptionFontSize: Double = 10
    static let smartLibraryCaptionFontSizeRange: ClosedRange<Double> = 8...20

    /// スマートライブラリの束の右下に出す冊数バッジの大きさ(2026-09-22、利用者の要望。コレクションの札の
    /// `collectionTileBadgeSize` と同じ 3 段で、別に持つ)。
    @Setting("qooViewer.pref.smartLibraryBadgeSize") var smartLibraryBadgeSize: CollectionTileBadgeSize = .small

    /// スマートライブラリのシリーズの束で、表紙の後ろに重ねる紙の色(2026-09-22、利用者の要望)。**nil = 既定**
    /// (`defaultSmartLibrarySeriesSheet`。明暗の外観に追従するコントロールの地の色)。札の地の色と同じく「未指定」を別の状態で持つ。
    @Setting("qooViewer.pref.smartLibrarySeriesSheetColor", decode: RGBColorValue.init(hexString:), encode: \.?.hexString)
    var smartLibrarySeriesSheetColor: RGBColorValue? = nil

    /// ライブラリの「形の合わせ方」が「余白を付ける」(`CoverFit.pad`)のとき、表紙の周りの余白を塗る色(2026-09-24、利用者の要望)。
    /// **nil = 既定の白**(`defaultCoverMargin`)。余白を透明にしていた最初の版では、横長の表紙を縦長の枠に収めても地が
    /// 透けるだけで縦長の形に見えなかった(利用者の報告)。枠ごと塗って、表紙を枠の形のカードとして見せる。
    @Setting("qooViewer.pref.collectionCoverMarginColor", decode: RGBColorValue.init(hexString:), encode: \.?.hexString)
    var collectionCoverMarginColor: RGBColorValue? = nil

    /// スマートライブラリの同じもの(環境設定「スマートライブラリ」の「形の合わせ方」が「余白を付ける」のとき)。**nil = 既定の白**。
    @Setting("qooViewer.pref.smartLibraryCoverMarginColor", decode: RGBColorValue.init(hexString:), encode: \.?.hexString)
    var smartLibraryCoverMarginColor: RGBColorValue? = nil

    // MARK: - ホーム画面のホイールのスクロール量(ユーザー要望 2026-09-23)

    /// ホーム画面の**リスト**の上でマウスホイールを1ノッチ回したときに、何行ぶんスクロールするか。
    /// 効く先はファイルブラウザのリスト表示・左のフォルダツリー・スマートライブラリのリスト表示。
    ///
    /// ページ一覧の`thumbnailGridWheelScrollRows`と同じ考え方で、対象は**物理マウスのホイールだけ**
    /// (トラックパッドやMagic Mouseの滑らかなスクロールには効かせない。理由はあちらのコメント)。
    ///
    /// 既定の3行は、macOSの一般的なホイールの感覚に合わせた値(ユーザーの判断)。設定にする前は、
    /// 高解像度ホイールのマウスだと行の高さに関わらず1ノッチ13ptしか動かなかった
    /// (`HomeWheelScroll`の型コメント。実測値はThumbnailGridView.isWheelOriginated)。
    @Setting("qooViewer.pref.homeListWheelScrollRows", range: AppearanceSettings.homeListWheelScrollRowsRange)
    var homeListWheelScrollRows: Double = 3
    /// 下限0.5行はページ一覧と揃える。上限は10行 ―― リストの行は22ptと低く、5行では一度に動く量が
    /// 110ptにしかならないため(グリッドと違って1行が画面を占めない)。
    ///
    /// **刻みは0.5行**(ユーザーの指示 2026-09-23: ページ一覧と同じ0.1刻みでは細かすぎる)。ステッパーも
    /// 添えない ―― スライダーの実効幅およそ300ptに対して刻みは19段しかなく、ドラッグで狙って止まれる
    /// (`SettingsSlider.showsStepper`の目安「range幅 / step が300を超えたら」に掛からない)。
    static let homeListWheelScrollRowsRange: ClosedRange<Double> = 0.5...10

    /// ホーム画面の**アイコン/グリッド**の上でマウスホイールを1ノッチ回したときに、何行ぶん
    /// スクロールするか。効く先はファイルブラウザのアイコン表示・ライブラリのコレクション一覧(札)・
    /// コレクションの中のカバー・スマートライブラリのグリッド。
    ///
    /// 上限が5行なのはページ一覧と同じ理由(それ以上だと1ノッチで画面が丸ごと入れ替わる)。
    @Setting("qooViewer.pref.homeGridWheelScrollRows", range: AppearanceSettings.homeGridWheelScrollRowsRange)
    var homeGridWheelScrollRows: Double = 1
    /// 刻みは0.5行(リスト側と同じ)。
    static let homeGridWheelScrollRowsRange: ClosedRange<Double> = 0.5...5

    /// 本のウインドウ(ホーム・ビューア)のタイトルバーの色(環境設定「外観」→「アプリ」。2026-09-22、ユーザー要望)。
    ///
    /// nil(既定)は「システムの標準のタイトルバー」。札の地の色(collectionTileBackgroundColor)と同じく「未指定」を
    /// 別の状態として持つ ―― 標準のタイトルバーは明暗の外観に追従する素材で、1色に決め打ちするとそれが失われるため。
    /// 塗り方は WindowTitleBarColor(ウインドウの地の色 + 透明なタイトルバー)。
    @Setting("qooViewer.pref.titleBarColor", decode: RGBColorValue.init(hexString:), encode: \.?.hexString)
    var titleBarColor: RGBColorValue? = nil

    /// 色を指定していないときの札の地(明暗どちらの外観にも馴染む薄い地)。
    static let defaultCollectionTileBackground = Color.primary.opacity(0.07)

    /// 実際に札の地を塗るのに使う色。既定とカスタムの解決をここ1箇所に集約し、
    /// 表示側(CollectionGridView)がnilの扱いを持たなくて済むようにしている
    /// (`effectiveBackgroundColor`と同じ形)。
    var effectiveCollectionTileBackground: Color {
        collectionTileBackgroundColor?.color ?? Self.defaultCollectionTileBackground
    }

    /// 色を指定していないときのシリーズの束の紙の色。
    ///
    /// 明るい外観ではほぼ白、暗い外観では**明るめの灰色**。コントロールの地の色(controlBackgroundColor)にしていたら、暗い外観では
    /// ホームの地とほとんど同じ濃さになり、束の紙が見えなかった(2026-09-22 の実機検証)。
    static let defaultSmartLibrarySeriesSheet = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.46, alpha: 1) : NSColor(white: 0.97, alpha: 1)
    })

    /// 実際に束の紙を塗るのに使う色(effectiveCollectionTileBackground と同じ形)。
    var effectiveSmartLibrarySeriesSheet: Color {
        smartLibrarySeriesSheetColor?.color ?? Self.defaultSmartLibrarySeriesSheet
    }

    /// 色を指定していないときの、表紙の余白の色(利用者の指定で白。明暗の外観には追従しない)。
    static let defaultCoverMarginRGB = RGBColorValue(red: 255, green: 255, blue: 255)
    static let defaultCoverMargin = defaultCoverMarginRGB.color

    /// 実際にライブラリの表紙の余白を塗るのに使う色。
    var effectiveCollectionCoverMargin: Color {
        collectionCoverMarginColor?.color ?? Self.defaultCoverMargin
    }

    /// 実際にスマートライブラリの表紙の余白を塗るのに使う色。
    var effectiveSmartLibraryCoverMargin: Color {
        smartLibraryCoverMarginColor?.color ?? Self.defaultCoverMargin
    }
    /// 上の3つに共通の、指定できる範囲。0.1秒刻みで最大2秒まで(ユーザーの指定)。
    static let autoRevealDelayRange: ClosedRange<Double> = 0...2
    /// 3つの遅延をTask.sleep用のナノ秒で返す。保存値が負でも0として扱う。
    var toolbarRevealDelayNanoseconds: UInt64 { Self.revealDelayNanoseconds(toolbarRevealDelay) }
    var progressBarRevealDelayNanoseconds: UInt64 { Self.revealDelayNanoseconds(progressBarRevealDelay) }
    var sidePanelRevealDelayNanoseconds: UInt64 { Self.revealDelayNanoseconds(sidePanelRevealDelay) }
    private static func revealDelayNanoseconds(_ seconds: Double) -> UInt64 {
        // 範囲へ収めてから(範囲の外の値で UInt64 の変換がトラップしない。2026-09-23 の 3 回目の監査の中 3)。
        UInt64(AppPreferences.storedDouble(seconds, default: 0, range: autoRevealDelayRange) * 1_000_000_000)
    }

    /// アプリの外観(ライト/ダーク。既定は「システムに従う」)。
    /// 表示言語と同じく、macOSのシステム設定とは独立して選べる(ユーザー要望)。
    /// 表示言語はSceneごとの`.environment(\.locale, ...)`で効かせるが、こちらはウインドウの外の
    /// AppKitのUI(ダイアログ・カラーパネル・Dockメニュー)にも効かせる必要があるため、
    /// SwiftUIではなくNSApp.appearanceで反映する(AppAppearanceApplierの型コメント参照)。
    @Setting("qooViewer.pref.appAppearance") var appAppearance: AppAppearance = .system

    /// プログレスバーにカーソルを合わせたときに、フィルムストリップ(サムネイル・ファイル名・
    /// ページ番号を含むプレビュー)を表示するかどうか(既定ON)。OFFにすると、サムネイルの
    /// 読み込みは一切行わず、カーソル位置に対応するページ番号だけを表示するシンプルな表示になる
    /// (ProgressBarView.swift参照)。
    ///
    /// 画面上の置き場所は、環境設定「閲覧中の動作」から「外観」の
    /// 「プログレスバーのフィルムストリップ」セクションへ移してある。以下のフィルムストリップの
    /// 見た目の設定(枚数・文字の大きさ・強調)を足すにあたって、**この1つだけ別の画面に残すと
    /// 「どれがどこに効くのか分からない」**からで、ページ一覧の拡大プレビューを「外観」へ
    /// 移したときとまったく同じ理由(AppearanceSettingsView.pageListSectionのコメント参照)。
    @Setting("qooViewer.pref.showProgressBarThumbnailPreview") var showProgressBarThumbnailPreview = true

    // MARK: - プログレスバーのフィルムストリップの見た目(ユーザー要望)

    /// フィルムストリップに一度に並べるサムネイルの枚数(既定9枚)。
    ///
    /// **枚数を減らすと1枚が大きくなる**(バーの幅を均等割りするため。ProgressBarViewの
    /// cellWidth(for:)参照)ので、「サムネイルの大きさ」の設定を別に持たせてはいない ――
    /// 幅いっぱいに並べる仕組みでは、両方を独立に決めさせると必ず矛盾する
    /// (大きさを指定できても、結局は幅に収まる枚数しか置けない)。
    ///
    /// 上限15枚は、これ以上並べても1枚が数十ptになってページを見分けられなくなるため。
    /// 下限3枚は、カーソル位置の前後が1枚ずつは見えるという最低限。なお枚数を減らしすぎた
    /// ときに1枚が画面を突き抜けるほど大きくならないよう、1枚の幅には上限がある
    /// (ProgressBarView.maxCellWidth参照)。
    /// SettingsSliderがDoubleを扱うため、枚数もDoubleとして持つ(recentFilesLimitと同じ)。
    @Setting("qooViewer.pref.filmstripThumbnailCount", range: AppearanceSettings.filmstripThumbnailCountRange)
    var filmstripThumbnailCount: Double = 9
    static let filmstripThumbnailCountRange: ClosedRange<Double> = 3...15

    /// フィルムストリップのサムネイルに添える文字として何を出すか(FilmstripCaptionStyle参照)。
    /// 既定はこれまでどおりファイル名とページ番号の2行。
    ///
    /// 枚数を増やすとファイル名は潰れて読めなくなり、ただの帯になってしまうため、
    /// 出す情報を選べるようにした(ユーザー要望)。カーソル位置のページ番号だけは
    /// この設定に関わらず常に出す(理由はFilmstripCaptionStyleのコメント参照)。
    @Setting("qooViewer.pref.filmstripCaptionStyle") var filmstripCaptionStyle: FilmstripCaptionStyle = .fileNameAndPageNumber

    /// フィルムストリップのサムネイルに添える文字(ファイル名・ページ番号・書庫内の相対パス)の
    /// 大きさ(pt、既定10)。
    ///
    /// 既定の10ptは、設定にする前に使っていた`.caption`/`.caption2`の実寸そのもの ――
    /// macOSではこの2つはどちらも10ptなので、既定値のままなら見た目は1ピクセルも変わらない
    /// (thumbnailGridCaptionFontSizeの既定11ptと同じ考え方)。
    /// 範囲もページ一覧の「文字の大きさ」と揃えてある(片方だけ別の範囲にしない)。
    @Setting("qooViewer.pref.filmstripFontSize", range: AppearanceSettings.filmstripFontSizeRange)
    var filmstripFontSize: Double = 10
    static let filmstripFontSizeRange: ClosedRange<Double> = 8...20

    /// カーソル位置以外のサムネイルを暗くするか(既定ON=従来どおり)。
    ///
    /// ONのときは、カーソル直下のセル**以外**の画像と文字を少し暗くして、直下のセルが
    /// 相対的に目立つようにする。暗くされたページの中身を読み取りたい場合に邪魔になる
    /// (画像そのものが暗いページでは特に)ため、OFFにできるようにした。OFFでも、
    /// カーソル直下のセルは枠・光彩・ページ番号バッジの色で区別が付く。
    @Setting("qooViewer.pref.filmstripDimsOtherPages") var filmstripDimsOtherPages = true

    /// カーソル位置のサムネイルを強調する色(プリセット、または「カスタム」)。
    /// 枠線・光彩(shadow)・ページ番号バッジの3つに同じ色を使う(ProgressBarView参照)。
    ///
    /// 選択肢はページ一覧の「表示中のページの枠の色」と同じ`PageBorderColorOption`を使い回す ――
    /// 「サムネイルの中の1枚を色で示す」というまったく同じ用途で、同じ選択肢が要るため
    /// (同じ意味の列挙を2つ持つと、片方にだけ色を足したときに食い違う)。
    /// 既定の`.accent`は従来どおりシステムの強調表示の色(多くの環境では青)。
    @Setting("qooViewer.pref.filmstripHighlightColorOption") var filmstripHighlightColorOption: PageBorderColorOption = .accent
    /// 上が`.custom`のときに使うRGB値(thumbnailGridBorderCustomColorとまったく同じ考え方)。
    @Setting("qooViewer.pref.filmstripHighlightCustomColor", decode: RGBColorValue.init(hexString:), encode: \.hexString)
    var filmstripHighlightCustomColor: RGBColorValue = AppearanceSettings.defaultFilmstripHighlightCustomColor
    /// カスタムの強調色をまだ一度も指定していないときの初期値。ページ一覧の枠と同じ橙
    /// (既定の`.accent`から遠く、暗いサムネイルの上でも埋もれない色)。
    static let defaultFilmstripHighlightCustomColor = RGBColorValue(red: 255, green: 149, blue: 0)

    /// 実際に強調に使う色。プリセット・カスタム・アクセントカラーの解決をここへ集約する
    /// (effectiveCurrentPageBorderColorとまったく同じ)。
    var effectiveFilmstripHighlightColor: Color {
        if let preset = filmstripHighlightColorOption.presetColor { return preset }
        if filmstripHighlightColorOption == .accent { return .accentColor }
        return filmstripHighlightCustomColor.color
    }

    /// カーソル位置のサムネイルの枠線の太さ(pt、既定3)。強調していないセルの枠は1ptのまま。
    /// 上限8ptは、サムネイルを小さくしている(=枚数を多くしている)ときに枠だけで
    /// セルが埋まってしまわない範囲。
    @Setting("qooViewer.pref.filmstripHighlightBorderWidth", range: AppearanceSettings.filmstripHighlightBorderWidthRange)
    var filmstripHighlightBorderWidth: Double = 3
    static let filmstripHighlightBorderWidthRange: ClosedRange<Double> = 1...8

    // MARK: - ページ一覧(サムネイルグリッド)。ユーザー要望: サイズ・間隔・余白を調整したい

    /// ページ一覧のサムネイル1枚の大きさ(pt、正方形の一辺)。パネル上部のスライダーと
    /// 環境設定「閲覧中の動作」の両方から同じ値を変える。以前は120pt固定だった。
    @Setting("qooViewer.pref.thumbnailGridCellSize", range: AppearanceSettings.thumbnailGridCellSizeRange)
    var thumbnailGridCellSize: Double = 120
    static let thumbnailGridCellSizeRange: ClosedRange<Double> = 80...320
    /// サムネイル同士の横の間隔(pt)。
    @Setting("qooViewer.pref.thumbnailGridHorizontalSpacing", range: AppearanceSettings.thumbnailGridSpacingRange)
    var thumbnailGridHorizontalSpacing: Double = 10
    /// サムネイル同士の縦の間隔(pt)。
    @Setting("qooViewer.pref.thumbnailGridVerticalSpacing", range: AppearanceSettings.thumbnailGridSpacingRange)
    var thumbnailGridVerticalSpacing: Double = 10
    static let thumbnailGridSpacingRange: ClosedRange<Double> = 0...40
    /// パネルの左右に残す余白(画像表示領域の幅に対する片側の%)。列数は残りの幅から自動で決まる。
    @Setting("qooViewer.pref.thumbnailGridHorizontalMarginPercent", range: AppearanceSettings.thumbnailGridMarginPercentRange)
    var thumbnailGridHorizontalMarginPercent: Double = 10
    /// パネルの上下に残す余白(画像表示領域の高さに対する片側の%)。
    @Setting("qooViewer.pref.thumbnailGridVerticalMarginPercent", range: AppearanceSettings.thumbnailGridMarginPercentRange)
    var thumbnailGridVerticalMarginPercent: Double = 5
    static let thumbnailGridMarginPercentRange: ClosedRange<Double> = 0...40

    /// サムネイルの下に何を書くか(ThumbnailCaptionStyle参照)。既定はこれまでどおりページ番号。
    @Setting("qooViewer.pref.thumbnailGridCaptionStyle") var thumbnailGridCaptionStyle: ThumbnailCaptionStyle = .pageNumber
    /// サムネイルの下の文字の大きさ(pt)。既定の11ptは、従来使っていた`.caption2`の実寸に
    /// 合わせたもの(値を変えていない人の見た目が変わらないようにするため)。
    @Setting("qooViewer.pref.thumbnailGridCaptionFontSize", range: AppearanceSettings.thumbnailGridCaptionFontSizeRange)
    var thumbnailGridCaptionFontSize: Double = 11
    /// 下限8ptは、Retinaでもぎりぎり字形が潰れない大きさ。上限20ptは、サムネイルの最小サイズ
    /// (80pt)に対して文字が主役になってしまわない範囲。
    static let thumbnailGridCaptionFontSizeRange: ClosedRange<Double> = 8...20

    /// 表示中のページを示す枠の色(プリセット、または「カスタム」)。ユーザー要望。
    @Setting("qooViewer.pref.thumbnailGridBorderColorOption") var thumbnailGridBorderColorOption: PageBorderColorOption = .accent
    /// 上が`.custom`のときに使うRGB値。`customBackgroundColor`とまったく同じ考え方で、
    /// プリセットへ戻してからカスタムを選び直しても、作った色はそのまま残る。
    @Setting("qooViewer.pref.thumbnailGridBorderCustomColor", decode: RGBColorValue.init(hexString:), encode: \.hexString)
    var thumbnailGridBorderCustomColor: RGBColorValue = AppearanceSettings.defaultThumbnailGridBorderCustomColor
    /// カスタムの枠色をまだ一度も指定していないときの初期値。既定の`.accent`(多くの環境では青)
    /// から遠く、暗いサムネイルの上でも埋もれない橙にしてある。
    static let defaultThumbnailGridBorderCustomColor = RGBColorValue(red: 255, green: 149, blue: 0)

    /// 実際に枠を描くのに使う色。プリセット・カスタム・アクセントカラーの解決をここ1箇所に
    /// 集約し、表示側が場合分けを持たなくて済むようにしている(effectiveBackgroundColorと同じ考え方)。
    var effectiveCurrentPageBorderColor: Color {
        if let preset = thumbnailGridBorderColorOption.presetColor { return preset }
        // `.accent`は固定値を持たない(システム設定に追従する)ため、ここで初めてColorに解決する。
        if thumbnailGridBorderColorOption == .accent { return .accentColor }
        return thumbnailGridBorderCustomColor.color
    }

    /// ページ一覧の上でマウスホイールを1ノッチ回したときに、何行ぶんスクロールするか
    /// (ユーザー要望)。
    ///
    /// 対象は**物理マウスのホイールだけ**で、トラックパッドやMagic Mouseの滑らかな
    /// スクロールには効かせない。理由は`invertTwoFingerScrolling`が逆にトラックパッド
    /// だけを対象にしているのと同じで、両者は操作の質が違い、片方に合う値がもう片方では
    /// 極端になるため(そちらのコメント参照)。
    @Setting("qooViewer.pref.thumbnailGridWheelScrollRows", range: AppearanceSettings.thumbnailGridWheelScrollRowsRange)
    var thumbnailGridWheelScrollRows: Double = 1
    /// 下限0.5行は「1ノッチで半行ぶんだけ動かして、行の途中を覗く」用途。上限5行は、
    /// それ以上にすると1ノッチで画面が丸ごと入れ替わり、どこを見ていたか分からなくなるため。
    ///
    /// 刻みは0.1行(ユーザー要望)。スライダーの1ステップが1pt未満になるため、
    /// 環境設定側ではスライダーにステッパーを添えてある(SettingsSlider.showsStepper参照)。
    static let thumbnailGridWheelScrollRowsRange: ClosedRange<Double> = 0.5...5

    // MARK: - すりガラスの面ごとの見た目(ユーザー要望)

    /// ページ一覧パネルの背景。
    @Setting(surface: .pageList) var pageListSurfaceStyle: PanelSurfaceStyle
    /// ツールバーの背景(自動的に隠す設定のときに重ねて表示される帯)。
    @Setting(surface: .toolbar) var toolbarSurfaceStyle: PanelSurfaceStyle
    /// プログレスバーの背景(同上)。
    @Setting(surface: .progressBar) var progressBarSurfaceStyle: PanelSurfaceStyle
    /// サイドパネルの背景。
    @Setting(surface: .sidePanel) var sidePanelSurfaceStyle: PanelSurfaceStyle
    /// 上記以外の浮かぶ表示(「情報を見る」パネル・トースト・拡大率表示)の背景。
    @Setting(surface: .welcome) var welcomeSurfaceStyle: PanelSurfaceStyle
    @Setting(surface: .overlays) var overlaySurfaceStyle: PanelSurfaceStyle

    /// 面を指定した設定。環境設定「外観」画面が`PanelSurface.allCases`を
    /// そのまま並べられるようにするための窓口(面ごとの`if`を画面側に書かせないため)。
    private func surfaceSetting(_ surface: PanelSurface) -> Setting<PanelSurfaceStyle> {
        switch surface {
        case .pageList: _pageListSurfaceStyle
        case .toolbar: _toolbarSurfaceStyle
        case .progressBar: _progressBarSurfaceStyle
        case .sidePanel: _sidePanelSurfaceStyle
        case .welcome: _welcomeSurfaceStyle
        case .overlays: _overlaySurfaceStyle
        }
    }

    func surfaceStyle(for surface: PanelSurface) -> PanelSurfaceStyle { surfaceSetting(surface).wrappedValue }

    func setSurfaceStyle(_ style: PanelSurfaceStyle, for surface: PanelSurface) { surfaceSetting(surface).wrappedValue = style }

    /// 面を指定したBinding。`ForEach(PanelSurface.allCases)`の中からスライダー等へ直接渡せる。
    func surfaceStyleBinding(for surface: PanelSurface) -> Binding<PanelSurfaceStyle> {
        Binding(
            get: { self.surfaceStyle(for: surface) },
            set: { self.setSurfaceStyle($0, for: surface) }
        )
    }

    /// ページ一覧のサムネイルにカーソルを合わせたとき拡大プレビュー(ポップオーバー)を出すか。
    /// OFFにしたい、というユーザー要望。**ページ一覧だけ**に効く。サイドパネルのページモード・
    /// ブックマーク編集・書き出しウインドウの同種のプレビューには効かせない(それらのサムネイルは
    /// サイズ調整が無く、拡大が無いと何のページか分からなくなるため。ユーザー指示)。
    @Setting("qooViewer.pref.showThumbnailHoverPreview") var showThumbnailHoverPreview = true

    init(profile: AppearanceProfile, defaults: SavedSettings) {
        self.profile = profile
        settings = AnySetting.connect(self, to: defaults, willChange: objectWillChange, key: profile.key)
        guard profile == .normal, defaults.isApp else { return }
        _appAppearance.onChange = { [unowned self] in AppAppearanceApplier.shared.apply(appAppearance) }
        // onChange は初期化では走らないので、ライト/ダークはここから1回。最初のウインドウが作られるより前
        // (AppStores 経由で QooViewerApp.init() から呼ばれる)なので、既定の外観が一瞬見えてから切り替わる、ということにはならない。
        AppAppearanceApplier.shared.apply(appAppearance)
    }

    // MARK: - 揃いごと写す・戻す

    /// 別の揃いの値をすべて写す。代入と同じに知らせて、この揃いのキーへ書く。シークレットの揃いを初めて使うときに
    /// ノーマルの値から始める(AppPreferences.privateWindowsUseOwnAppearance)のと、保存データの取り込みに使う。
    func copyValues(from source: AppearanceSettings) {
        for (setting, other) in zip(settings, source.settings) { setting.copy(from: other) }
    }

    /// 環境設定「外観」の「初期設定に戻す」。**この揃いだけ**を出荷時の値へ戻す(もう一方の揃いには触れない)。
    func resetToDefaults() {
        for setting in settings { setting.reset() }
    }
}

private extension Setting<PanelSurfaceStyle> {
    /// すりガラスの面ごとの見た目(PanelSurface参照)。面の識別子ごとに4つのキーへ分かれる。1つでも欠けていればその項目だけ
    /// 既定値で補う(面を後から増やしたときに、既存ユーザーの環境で既定値が使われるようにするため)。
    convenience init(surface: PanelSurface) {
        let fallback = surface.defaultStyle
        self.init(
            fallback,
            keys: ["materialOpacity", "tintColor", "tintOpacity", "contentShadowLevel"]
                .map { "qooViewer.pref.surface.\(surface.rawValue).\($0)" },
            pane: nil,
            load: { settings, keys in
                PanelSurfaceStyle(
                    materialOpacity: settings.value(forKey: keys[0]) ?? fallback.materialOpacity,
                    tintColor: (settings.value(forKey: keys[1]) as String?).flatMap(RGBColorValue.init(hexString:))
                        ?? fallback.tintColor,
                    tintOpacity: settings.value(forKey: keys[2]) ?? fallback.tintOpacity,
                    contentShadowLevel: settings.value(forKey: keys[3]) ?? fallback.contentShadowLevel
                )
            },
            store: { style, settings, keys in
                settings.set(style.materialOpacity, forKey: keys[0])
                settings.set(style.tintColor.hexString, forKey: keys[1])
                settings.set(style.tintOpacity, forKey: keys[2])
                settings.set(style.contentShadowLevel, forKey: keys[3])
            }
        )
    }
}
