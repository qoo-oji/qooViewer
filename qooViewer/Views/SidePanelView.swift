import SwiftUI
import AppKit

/// サイドパネル本体。既定では常時表示、表示メニューの「サイドパネルを隠す」がONのときだけ
/// ウインドウ端へのホバーで一時的に表示される(ContentView参照)。左右どちら側に表示するかは
/// 環境設定「一般」タブで選べる(SidePanelPosition。常時表示・ホバー表示のどちらにも効く)。
///
/// パネル最上部には、表示モード(SidePanelMode)をワンクリックで直接切り替えるスイッチ
/// (SidePanelModeSwitcher)を常に表示する。モードによって、その下に表示される内容が
/// 丸ごと入れ替わる。
///
/// **ブラウザモード**(既定): 上段(folderState、フォルダブラウザ)は常に表示し、下段
/// (bookContentsState、本の中身ブラウザ)は本を開いていて対応フォーマット(フォルダ、
/// zip/cbz/rar/cbr/7z/cb7、または直接渡された画像ファイル)のときだけ、ドラッグでサイズ
/// 調整可能な形で追加表示する。画像ファイルの本は辿るべき階層が無いため、渡された画像
/// そのものが平坦な1階層として並ぶ(BookEntryLevel.imageFileList参照)。
/// PDF/EPUBはページがファイル単位で存在しない、またはzipコンテナの生の中身を見せても
/// かえって分かりづらいため下段は非表示のまま(BookContentsBrowserState.init?がnilを返す)。
///
/// **ブックマークモード**: 上段は今開いている本のブックマーク一覧、下段はライブラリ → コレクション →
/// 本のツリー(2026-09-13)。ブックマークの段は「追加」「編集ウインドウを開く」の2ボタンを
/// 持つ(ユーザー要望)。実際の追加・編集ウインドウの表示は、このViewではなく呼び出し側
/// (ContentView、およびそこからAppState経由でViewerView)が行う。
///
/// 背景はViewerView.swiftの他のパネル(サムネイル一覧・Get Info)と違い自身で持つ
/// (フローティングカードではなくウインドウ端のフル高さのサイドバーとして背景を持つ。
/// SidebarVisualEffectView参照)。ユーザー要望により、ページ表示エリアなどパネルの外側を
/// クリックしても閉じない(常時表示が既定のため、クリックで閉じる仕組みは本を読む操作の
/// 妨げになる)。
struct SidePanelView: View {
    /// 初期・既定の幅。ContentView側の@State(sidePanelWidth)の初期値として使う。
    static let defaultWidth: CGFloat = 280
    private static let widthRange: ClosedRange<CGFloat> = 220...480

    @EnvironmentObject private var preferences: AppPreferences
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    /// 履歴モードの表示元(アプリ全体で1つ)。
    @EnvironmentObject private var recentFiles: RecentFilesStore
    /// 右クリックの「ファイルブラウザで開く」(改善要望7 段階 8。RevealInFileBrowserActionの型コメント)。
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    /// フォルダブラウザの右クリックの「スマートライブラリの対象に追加」(2026-09-23)。
    @EnvironmentObject private var smartLibraryStore: SmartLibraryStore
    @EnvironmentObject private var folderAccess: FolderAccessStore
    /// フォルダの行の「シークレットフォルダに追加/から外す」と、シークレットフォルダの本の「コレクションに登録」の淡色(2026-10-03)。
    @EnvironmentObject private var secretFolderStore: SecretFolderStore
    /// 右クリックの「コレクションに登録」などの結果をビューアのトーストへ(2026-09-23)。
    @Environment(\.windowNotice) private var windowNotice
    @ObservedObject var folderState: SidePanelBrowserState
    var bookContentsState: BookContentsBrowserState?
    /// パネル最上部のスイッチで切り替える表示モード。実体はAppPreferences.sidePanelMode
    /// (アプリ全体で1つ、次回起動時にも引き継ぐ)。
    @Binding var mode: SidePanelMode
    /// パネルの幅。ContentViewが@Stateとして保持し、Bindingで渡す(ドッキング表示・
    /// ホバーオーバーレイ表示のどちらでも同じ幅を共有するため)。ビューア側の端にある
    /// ドラッグハンドルでユーザーが調整できる。
    @Binding var width: CGFloat
    /// パネルをウインドウのどちら側に表示しているか(環境設定。AppPreferences.sidePanelPosition)。
    /// パネル自体の配置はContentViewが行うため、ここで使うのは「パネルのどちらの端が
    /// ビューア側を向いているか」に依存する部分だけ ― 幅調整ハンドル・ドラッグ中の目印の位置と
    /// ドラッグ方向、およびページモードの拡大プレビューを出す向き。
    var position: SidePanelPosition
    /// 常時表示(HStackへの組み込み)かどうか。背景のすりガラスのぼかし方を使い分ける
    /// ためだけに使う ―― 常時表示で、かつ環境設定「外観」の「ウインドウの背後を透かす」
    /// (AppPreferences.sidePanelDockedGlass。既定OFF)がONなら、ウインドウの背後を透かす
    /// `.behindWindow`。それ以外(ホバーによる一時表示、またはスイッチOFF)は従来どおり
    /// ウインドウ内をぼかす`.withinWindow`
    /// (使い分けの理由はSidebarVisualEffectViewのコメント参照)。
    var isDocked: Bool
    /// 下段のダブルクリックで、クリックした画像が本の何ページ目かを特定するための一覧
    /// (AppState.currentBookPages。並び替え/除外の変更を追従できるよう、本を開いた時点の
    /// スナップショットではなく最新値をContentViewから渡してもらう)。
    var bookPages: [PageRef]
    /// リソースモードが、このウインドウで開いている本のメモリキャッシュの状態を取るための
    /// 橋渡し(AppState.fetchResourceSnapshot)。本を開いていなければnil。
    var fetchResourceSnapshot: (() async -> ResourceMonitorSnapshot?)?
    /// 今開いている本そのものの場所。右クリックの「Finderで開く」で、書庫の中のページを
    /// 右クリックしたときに書庫自体を指すために使う(PageFileAccess参照)。
    var bookSourceURL: URL?
    /// 右クリックの「画像をエクスポート」(ユーザー要望)。書き出しの実装はViewerViewが
    /// 持っているため、ページ番号を渡すクロージャとして受け取る(AppState.exportPageImage参照)。
    var onExportPage: ((Int) -> Void)?
    /// 一覧のファイル/フォルダを本として開く(上段のファイル・フォルダ行、下段の
    /// 「新しい本として開く」フォールバックの両方から呼ばれる)。呼び出し側でパネルを
    /// 閉じてからAppState.open(url:)を行う。
    var onOpen: (URL) -> Void
    /// 「履歴」モードの行をクリックして開く。`onOpen` と違い、環境設定「本を開く」の「履歴から」に従って新しいタブ/ウインドウに
    /// 開くことがある(2026-09-28。`AppState.openFromHistory`)。パネルを閉じるかどうかは呼び出し側が結果で決める。
    /// 待ってから開く(ブックマークの解決を待った)ので、待ち始めたときの開く意図を添える(nil = 新しい窓・タブで開くので照合しない。
    /// AppState.OpenIntent、2026-10-04 のレビューの R6-1)。
    var onOpenFromHistory: (URL, AppState.OpenIntent?) -> Void
    /// 「履歴」モードの行が開けなかった(繋がっていないボリューム・消えた・ゴミ箱)ときの知らせを出す(2026-10-04 の監査 SP-7。
    /// 呼び出し側は `AppState.postViewerNotice` へ渡す。以前は黙って何もしなかった)。
    var onHistoryOpenFailure: (String) -> Void
    /// フォルダブラウザの移動でたどり着いたフォルダの画像を表示する(moveAndShowImages)。
    /// `onOpen`と違い**履歴に残さない** ―― 目的の本を探して通り抜けただけのフォルダで履歴が
    /// 埋まらないようにするため(BookOpenRequest.recordsInHistory参照)。
    /// 画像があるかを確かめてから呼ぶので、確かめ始めたときの控え(`AppState.openIntentWithoutClaiming`)を添える(レビューの R8a-1)。
    var onBrowseToFolder: (URL, AppState.OpenIntent) -> Void
    /// 開く意図(AppState.OpenIntent)を取る相手(このウインドウの AppState)。**観察はしない** ―― 本のたびに変わる値をこのビューの
    /// 描き直しの契機にしないため、`@EnvironmentObject` ではなく弱い参照で持つ。
    weak var openIntentOwner: AppState?
    /// 下段で、既に本のページ一覧に含まれている画像をダブルクリックしたときのジャンプ。
    var onJumpToPage: (Int) -> Void
    /// 下段で踏み込んだ階層の画像を表示する(BookContentsBrowserState.steppedInPageRequest)。`onJumpToPage` と違い、
    /// パネルを自動で隠す設定でも**パネルは閉じない** ―― 利用者は一覧を辿っている途中で、行を選んだわけではない。
    var onShowSteppedInPage: (Int) -> Void
    /// ページの右クリック →「このページをブックマークに追加/削除」(ユーザー要望)。
    /// ページモードと本の中身ブラウザの両方から呼ばれ、中身はページ一覧パネルと共通
    /// (PageContextMenuItems参照)。実装はViewerViewが持つため橋渡しのクロージャで受け取る。
    var onToggleBookmarkAtPage: (Int) -> Void
    /// 行の右クリックから、その本を新しいウインドウ/タブで開く(BookOpenContextMenuItems)。
    /// フォルダブラウザ(上段)と履歴モードの行から呼ばれる。
    ///
    /// `onOpen`と違い、パネルを閉じる処理は行わない ―― 開く先が別のウインドウ/タブなので、
    /// このウインドウのパネルは出したままのほうが「一覧から次々に開く」という使い方に合う
    /// (ユーザー要望の趣旨)。
    var onOpenInNewWindow: (URL, BookOpenDestination) -> Void
    /// ライブラリのツリーから本を開く(`onOpen` / `onOpenInNewWindow` の要求版。要求にコレクションの本の並び
    /// ―― `BookSequence` ―― が載る。2026-09-22)。パネルを閉じるかどうかは `onOpen` / `onOpenInNewWindow` と同じ。
    /// 開く意図を添える(ツリーは項目のブックマークの解決を待ってから開く。R6-1)。
    var onOpenRequest: (BookOpenRequest, AppState.OpenIntent?) -> Void
    var onOpenRequestInNewWindow: (BookOpenRequest, BookOpenDestination) -> Void

    // MARK: - ブックマークモード用

    /// 今開いている本のブックマーク一覧(AppState.currentBookmarks。ページ番号順)。
    /// 本を開いていないときは空。
    var bookmarks: [BookmarkValue]
    /// 今表示しているページ番号(0始まり)。一覧内で該当するブックマークをハイライトするために使う。
    var currentPageIndex: Int
    /// 見開きで2ページとも表示しているときの相方ページ(AppState.currentPartnerPageIndex)。
    /// ページモードで、画面に出ている2ページの両方をハイライトするために使う。
    var partnerPageIndex: Int?
    /// 本を開いているかどうか。「ブックマークを追加」ボタンは、本を
    /// 開いていない間は対象が無いため無効化する。
    var hasBook: Bool
    /// 今開いている本のパス(MangaBook.id)。履歴モードで、今読んでいる本の行を
    /// ハイライトするために使う。
    var currentBookPath: String?
    /// ページモードのサムネイル取得(AppState.loadPageThumbnail)と、その世代番号。
    /// 本を開いていないときはloadPageThumbnailがnilになる。
    var loadPageThumbnail: ((Int) async -> CGImage?)?
    /// このパネルを載せているウインドウがシークレットウインドウかどうか(AppState.isPrivateWindow)。
    /// trueなら履歴モードは一覧を出さない(ユーザー要望: シークレットウインドウでは通常ウインドウで
    /// 作られた履歴も見せない)。
    ///
    /// **＋/鉛筆ボタンの無効化はこちらではなくallowsLibraryEditingが担う。** 以前はこの1つの値が
    /// 「履歴を隠す」と「編集ボタンを無効にする」の両方を兼ねていたが、その場限りの本
    /// (MangaBook.isTransient)の導入で条件が食い違うようになったため分けた。ここへ単純にORして
    /// しまうと、**通常ウインドウでその場限りの本を開いた瞬間にサイドパネルの履歴が消える**。
    var isPrivateWindow: Bool = false
    /// ブックマークの＋(追加)・鉛筆(編集)ボタンを使えるかどうか。
    /// falseになるのは、シークレットウインドウか、その場限りの本を開いているとき
    /// (どちらもDBへ書けないため。ViewerViewModel.skipsPersistenceと同じ条件)。
    /// 一覧からのジャンプは読み取りなので、falseでも通常どおり使える。
    var allowsLibraryEditing: Bool = true
    /// 開いている本に、qooViewer から辿れる置き場所が無いか(StackNest の本。MangaBook.hasBrowsableLocation)。真の間、
    /// フォルダブラウザは一覧の代わりに理由を出し(前の本のフォルダを残さない ―― 2026-10-18、利用者の決定)、ページの右クリックの
    /// 「Finder で表示」「ファイルブラウザで表示」は淡色にする。
    var bookLacksBrowsableLocation: Bool = false
    /// ページモードのサムネイルをホバーしたときの拡大プレビュー用のフル解像度画像取得
    /// (AppState.loadPageImage)。loadPageThumbnailと同時に登録・解除される。
    var loadPageImage: ((Int) async -> CGImage?)?
    var pageThumbnailGeneration: Int
    /// 本だけ閉じて、同じウインドウにウェルカム画面を出す(モード切替の左のボタン)。
    /// nil = 本を開いていない = ボタンを無効にする。実体はViewerViewのreturnToWelcome()で、
    /// 呼び出し側はAppState.performViewerAction越しに渡す(ContentView.sidePanelView参照)。
    var onReturnToWelcome: (() -> Void)?
    /// 今表示しているページをブックマークへ追加する。
    var onAddBookmark: () -> Void
    /// 「ブックマーク・レイアウトの編集」ウインドウを開く。
    var onEditBookmarks: () -> Void
    /// ブックマーク一覧の項目をクリックして、そのページへジャンプする。
    var onJumpToBookmark: (BookmarkValue) -> Void
    /// ブックマークの名前を変更する / 削除する(行の右クリックから。ユーザー要望)。
    ///
    /// 入力欄をここではなくContentViewに持たせているのは、パネルを隠す設定で使っている場合、ダイアログが出ている間だけ
    /// ホバーによる自動非表示を止める必要があるため(メニューを開いている間に止めるのと同じ理屈。ContentView.isMenuTrackingの
    /// コメント参照)。その判断はホバーの監視を持っているContentView側にしか書けない。
    var onRenameBookmark: (BookmarkValue) -> Void
    var onDeleteBookmark: (BookmarkValue) -> Void
    /// ブックマークモード下段のライブラリのツリーの並び順(同じウインドウのウェルカム画面の
    /// 並び順。SidePanelLibraryTreeSectionの型コメント)。
    var librarySort: ItemSortOption = .nameAscending
    var libraryItemSort: ItemSortOption = .nameAscending

    @State private var topSectionFraction: CGFloat = 0.5
    /// ブックマークモードの上下分割比。ブラウザモードのtopSectionFraction(フォルダブラウザと
    /// 本の中身ブラウザの分割)とは意味も見せたい比率も別物のため、状態自体を分けて持つ
    /// (モードを行き来しても、それぞれのモードで最後に調整した比率がそのまま残る)。
    @State private var bookmarksTopSectionFraction: CGFloat = 0.5
    /// ブックマークモード下段(ライブラリのツリー)で展開中のライブラリ・コレクション。
    /// 最初は何も開いていない = ライブラリだけが並ぶ(ユーザー要望 2026-09-13)。
    @State private var expandedLibraryIDs: Set<UUID> = []
    @State private var expandedCollectionIDs: Set<UUID> = []
    /// 上段(フォルダブラウザ)の絞り込み検索欄の入力内容。フォルダを移動すると空に戻す
    /// (folderSection参照)。1つのフォルダに数百冊入っているケースで目的の本を素早く
    /// 見つけるための機能(ユーザー要望)。
    /// 右クリックされた行を枠で示すための状態(SidePanelContextMenuHighlight参照)。
    /// 各セクションのビューへは`.environmentObject`で配る。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    @State private var folderFilterText = ""
    /// 上段の行を最後にシングルクリックで処理した時刻・行・そのときのフォルダ(「開く・移動をダブルクリックにする」OFF のとき)。
    /// ダブルクリックの 2 回目を読み捨てるため(`handleSingleClick(_:)`)。
    @State private var lastRowClick: (date: Date, rowID: String, directory: URL?)?
    /// 上段(フォルダブラウザ)の一覧のスクロール位置と、今開いている本の行が見えているか
    /// どうかの判定(PanelListScrollTracker。3つの一覧で共有。行間・余白ゼロの詰めた一覧)。
    @State private var folderScrollPosition = ScrollPosition()
    @State private var folderScrollTracker = PanelListScrollTracker()
    #if DEBUG
    /// 制御口の操作の中身(DebugScrollProbes.registerAction)。この一覧と一緒に消える。
    @State private var debugActions = DebugActionHolder()
    #endif
    /// 寸法を測る前に頼まれた「目印の行を見せる」が、中央寄せ(パネルが出たとき)だったか。
    @State private var folderPendingRevealCentered = false
    @GestureState private var dragOffset: CGFloat = 0
    @GestureState private var widthDragOffset: CGFloat = 0

    /// ドラッグ中、ContentView.body(HStack)がこのパネルのために確保する幅・パネル自身の
    /// 中身(panelBody)の幅とも、ライブな値(effectiveWidth)に追随させている。以前は
    /// どちらも確定値(width)のまま固定し、ドラッグ中はマテリアル背景だけを伸縮させていた
    /// (HStackの再レイアウトを通じてViewerView側のGeometryReaderによる画像再スケーリングや、
    /// panelBody自身のGeometryReader+ScrollView+LazyVStackが毎フレーム再計算されると
    /// 描画が追いつかず振動して見える不具合があったため)。ドラッグハンドル自体の震え
    /// (widthDragHitAreaのコメント参照、ハンドルの位置が自分自身のジェスチャー出力に
    /// 依存する自己参照ループが原因)を解決した後にあらためて試したところ問題なく追随できた
    /// ため、ライブ追従に戻した。実機で重さが気になるようなら、この2箇所を再びwidthへ
    /// 戻せば以前の(背景だけライブな)方式に戻せる。
    var body: some View {
        Color.clear
            .frame(width: effectiveWidth)
            .frame(maxHeight: .infinity)
            .transaction { $0.animation = nil }
            .overlay(alignment: .leading) {
                // すりガラスの濃さと重ね色は環境設定「外観」に従う(ユーザー要望)。
                // 既定値では従来どおり SidebarVisualEffectView をそのまま敷いたのと
                // 同じ描画になる(SidePanelSurfaceBackground参照)。ぼかしの基準
                // (blendingMode)の使い分けはisDockedのコメント参照。
                SidePanelSurfaceBackground(
                    style: appearance.sidePanelSurfaceStyle,
                    blendingMode: isDocked && appearance.sidePanelDockedGlass
                        ? .behindWindow : .withinWindow
                )
                    .frame(width: effectiveWidth)
                    .frame(maxHeight: .infinity)
                    .transaction { $0.animation = nil }
            }
            .overlay(alignment: .leading) {
                panelBody
                    .frame(width: effectiveWidth)
                    .frame(maxHeight: .infinity)
                    .transaction { $0.animation = nil }
                    // 文字・アイコンの輪郭の太さを配る。他の4面はpanelSurfaceBackgroundが
                    // 背景と一緒に面倒を見てくれるが、この面だけは背景がbackgroundではなく
                    // overlayの兄弟なので、ここで直接配る(panelContentOutlineのコメント参照)。
                    .panelContentOutline(
                        width: PanelContentShadow.outlineWidth(
                            forLevel: appearance.sidePanelSurfaceStyle.contentShadowLevel
                        )
                    )
                    // パネルの空きスペースを右クリックしたら「サイドパネルを隠す」
                    // (ユーザー要望。ツールバー・プログレスバーの帯と同じ扱い)。
                    // 一覧の各行のように独自の`.contextMenu`を持つ部分はそちらが優先されるため、
                    // ここが受け持つのは行の無い余白・見出し・モード切り替えの帯だけになる。
                    .panelPartContextMenu(for: .sidePanel)
            }
            // ドラッグの当たり判定を持つビュー(widthDragHitArea)自体は、レイアウト上も
            // 見た目上も一切動かさない(offsetも含めて)。ジェスチャーを載せているビュー
            // 自身の位置・オフセットがそのジェスチャー自身の出力(widthDragOffset)に
            // 依存してしまうと、値がわずかでも動くたびにジェスチャーの基準座標がずれて
            // 再計算され、それがまた値を動かす……という自己参照ループになり、ドラッグの
            // 方向・量に応じて震えて見える不具合になっていた(ユーザー報告: 縮小方向は
            // 小刻みに、拡大方向は大きく震える ― offset(x: effectiveWidth - 3)という、
            // ハンドル自身の出力に依存するoffsetを与えていたのが原因)。
            .overlay(alignment: .leading) {
                widthDragHitArea
            }
            // 見た目としてドラッグ位置を追従させる表示は、当たり判定を持たない別のビュー
            // (widthDragIndicator)に分離する。こちらはジェスチャーを一切持たないため、
            // 自己参照ループが起きようがない。
            .overlay(alignment: .leading) {
                widthDragIndicator
            }
            .zIndex(1)
    }

    private var panelBody: some View {
        panelSections
            .environmentObject(contextHighlight)
    }

    @ViewBuilder
    private var panelSections: some View {
        VStack(spacing: 0) {
            SidePanelModeSwitcher(mode: $mode, onReturnToWelcome: onReturnToWelcome)
            Divider()
            switch mode {
            case .browser:
                browserModeBody
            case .bookmarks:
                bookmarksModeBody
            case .history:
                if isPrivateWindow {
                    SidePanelEmptyMessage(textKey: "History is not shown in a private window.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SidePanelHistorySectionView(
                        recentFiles: recentFiles,
                        currentBookPath: currentBookPath,
                        onOpen: onOpenFromHistory,
                        onOpenInNewWindow: onOpenInNewWindow,
                        onOpenFailure: onHistoryOpenFailure
                    )
                }
            case .pages:
                SidePanelPagesSectionView(
                    pages: bookPages,
                    bookSourceURL: bookSourceURL,
                    currentPageIndex: currentPageIndex,
                    partnerPageIndex: partnerPageIndex,
                    bookmarkedPageIndices: bookmarkedPageIndices,
                    allowsBookmarking: allowsLibraryEditing,
                    allowsRevealing: !bookLacksBrowsableLocation,
                    thumbnailGeneration: pageThumbnailGeneration,
                    loadThumbnail: loadPageThumbnail,
                    loadPageImage: loadPageImage,
                    previewArrowEdge: position.innerEdge,
                    onJumpToPage: onJumpToPage,
                    onExportPage: onExportPage,
                    onToggleBookmark: onToggleBookmarkAtPage
                )
            case .resources:
                ResourceMonitorView(fetchBookSnapshot: fetchResourceSnapshot)
            }
        }
    }

    /// ブラウザモード(従来のサイドパネル)の中身。
    @ViewBuilder
    private var browserModeBody: some View {
        if let bookContentsState {
            GeometryReader { geometry in
                let fraction = effectiveTopFraction(totalHeight: geometry.size.height, fraction: topSectionFraction)
                VStack(spacing: 0) {
                    folderSection
                        .frame(height: max(80, geometry.size.height * fraction - 4))
                        .clipped()
                    dragHandle(totalHeight: geometry.size.height, fraction: $topSectionFraction)
                    BookContentsSectionView(
                        state: bookContentsState,
                        bookPages: bookPages,
                        bookSourceURL: bookSourceURL,
                        bookmarkedPageIndices: bookmarkedPageIndices,
                        allowsBookmarking: allowsLibraryEditing,
                        allowsRevealing: !bookLacksBrowsableLocation,
                        openIntentOwner: openIntentOwner,
                        onOpen: onOpen,
                        onJumpToPage: onJumpToPage,
                        onShowSteppedInPage: onShowSteppedInPage,
                        onExportPage: onExportPage,
                        onToggleBookmark: onToggleBookmarkAtPage
                    )
                    .frame(maxHeight: .infinity)
                    .clipped()
                }
            }
        } else {
            folderSection
        }
    }

    /// ブックマークモードの中身。
    ///
    /// **いまの形(2026-09-13〜): 上段=ブックマーク一覧、下段=ライブラリのツリー**
    /// (ユーザー要望。SidePanelLibraryTreeSection)。以前の上段はお気に入りのツリーで(2026-10-24 に機能ごと削除)、
    /// そのあった場所をブックマークが引き継ぎ、空いた下半分にライブラリ・コレクション・本のツリーが入る。
    /// 2026-09-13 までは、ブックマーク一覧が全高を使う1列構成だった。
    private var bookmarksModeBody: some View {
        GeometryReader { geometry in
            let fraction = effectiveTopFraction(
                totalHeight: geometry.size.height, fraction: bookmarksTopSectionFraction
            )
            VStack(spacing: 0) {
                if !preferences.libraryFeatureEnabled {
                    // 環境設定「ライブラリを有効にする」がOFFの間は、ライブラリのツリーを出さず、ブックマーク一覧が全高を使う
                    // (2026-09-13 までの1列構成と同じ形)。
                    bookmarksSection
                        .frame(maxHeight: .infinity)
                        .clipped()
                } else {
                    bookmarksSection
                        .frame(height: max(80, geometry.size.height * fraction - 4))
                        .clipped()
                    dragHandle(totalHeight: geometry.size.height, fraction: $bookmarksTopSectionFraction)
                    SidePanelLibraryTreeSection(
                        expandedLibraryIDs: $expandedLibraryIDs,
                        expandedCollectionIDs: $expandedCollectionIDs,
                        collectionSort: librarySort,
                        itemSort: libraryItemSort,
                        currentBookPath: currentBookPath,
                        onOpen: onOpenRequest,
                        onOpenInNewWindow: onOpenRequestInNewWindow
                    )
                    .frame(maxHeight: .infinity)
                    .clipped()
                }
            }
        }
    }

    /// ブックマークモードのブックマーク一覧(上段)。
    private var bookmarksSection: some View {
        SidePanelBookmarksSectionView(
            bookmarks: bookmarks,
            currentPageIndex: currentPageIndex,
            partnerPageIndex: partnerPageIndex,
            hasBook: hasBook,
            allowsEditing: allowsLibraryEditing,
            onAdd: onAddBookmark,
            onEdit: onEditBookmarks,
            onJump: onJumpToBookmark,
            onRename: onRenameBookmark,
            onDelete: onDeleteBookmark
        )
    }

    private var effectiveWidth: CGFloat {
        Self.clampWidth(width + widthDragOffset)
    }

    private static func clampWidth(_ value: CGFloat) -> CGFloat {
        min(max(value, widthRange.lowerBound), widthRange.upperBound)
    }

    /// パネルのビューア側の端(左配置なら右端、右配置なら左端)にある幅調整用の、ドラッグの
    /// 当たり判定だけを持つ透明な領域。
    /// 上下分割のdragHandleと違い、こちらは意図的に**見た目上・レイアウト上まったく
    /// 動かさない**(常に確定済みのwidth基準の位置に固定)。DragGesture自身の出力
    /// (widthDragOffset)にこのビュー自身の位置を依存させてしまうと、自己参照の
    /// フィードバックループでドラッグ中に震えて見える不具合になるため(widthDragIndicator
    /// 参照)。.overlay(alignment: .leading)の基準(x:0、パネル左端)から、確定済みの
    /// width(ドラッグ中も変化しない値なのでフィードバックループの心配は無い)を使って
    /// 境界へ移動させている(右配置ではパネル左端が境界のため、移動量は幅に依存しない)。
    private var widthDragHitArea: some View {
        Color.clear
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .offset(x: position == .left ? width - 3 : -3)
            // push/popの対応はhoverCursorが取る(HoverCursor.swift参照)。
            .hoverCursor(.resizeLeftRight)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($widthDragOffset) { value, state, _ in
                        state = widthDelta(forDragTranslationWidth: value.translation.width)
                    }
                    .onEnded { value in
                        width = Self.clampWidth(
                            width + widthDelta(forDragTranslationWidth: value.translation.width)
                        )
                    }
            )
    }

    /// 幅調整ハンドルの横移動量を、パネルの幅の増減量へ読み替える。左配置ではハンドルが
    /// パネルの右端にあるため右へ動かすと広がるが、右配置ではハンドルが左端にあるため
    /// 左へ動かすと広がる(符号が反転する)。
    private func widthDelta(forDragTranslationWidth translation: CGFloat) -> CGFloat {
        position == .left ? translation : -translation
    }

    /// ドラッグ中、現在の確定予定位置を示す見た目だけの縦線。widthDragHitAreaとは別の
    /// ビュー(ジェスチャーを持たない)にすることで、自己参照ループを避けている。
    ///
    /// 右配置のときはパネルの左端が境界になる。パネル自身はウインドウの右端に固定されたまま
    /// 左へ伸びるので、パネル座標系での境界の位置は幅に関わらず常にx:0(この縦線の中心が
    /// そこに来るようoffsetは-1)であり、線はドラッグに合わせて自然に追従する。
    @ViewBuilder
    private var widthDragIndicator: some View {
        if widthDragOffset != 0 {
            Rectangle()
                .fill(Color.secondary.opacity(0.5))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: position == .left ? effectiveWidth - 1 : -1)
                .allowsHitTesting(false)
                .transaction { $0.animation = nil }
        }
    }

    /// 上下分割の、ドラッグ中も含めた実際の分割比。fractionはモードごとに別の@State
    /// (topSectionFraction/bookmarksTopSectionFraction)を渡す。ドラッグ中の追従に使う
    /// dragOffsetは共用でよい(分割ハンドルは同時に1つしか表示されないため)。
    private func effectiveTopFraction(totalHeight: CGFloat, fraction: CGFloat) -> CGFloat {
        guard totalHeight > 0 else { return fraction }
        return Self.clampFraction(fraction + dragOffset / totalHeight)
    }

    private static func clampFraction(_ value: CGFloat) -> CGFloat {
        min(max(value, 0.15), 0.85)
    }

    private func dragHandle(totalHeight: CGFloat, fraction: Binding<CGFloat>) -> some View {
        ZStack {
            Color.primary.opacity(0.0001)
            Rectangle()
                .fill(Color.secondary.opacity(0.3))
                .frame(height: 2)
        }
        .frame(height: 8)
        .contentShape(Rectangle())
        // push/popの対応はhoverCursorが取る(HoverCursor.swift参照)。
        .hoverCursor(.resizeUpDown)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragOffset) { value, state, _ in
                    state = value.translation.height
                }
                .onEnded { value in
                    guard totalHeight > 0 else { return }
                    fraction.wrappedValue = Self.clampFraction(
                        fraction.wrappedValue + value.translation.height / totalHeight
                    )
                }
        )
    }

    // MARK: - 上段(フォルダブラウザ)

    /// 上段。置き場所の無い本(StackNest の本)を開いている間は、見た目はいつもどおりのまま、一覧の場所に理由を出し、
    /// 移動・並べ替え・Finder で表示・絞り込みを淡色にする(`bookLacksBrowsableLocation`。「開いている本が置かれているフォルダを
    /// 表示する」という前提が崩れるので、前の本のフォルダを残さない ―― 2026-10-18、利用者の指示「デザインは通常どおりで、フォルダの
    /// 中身を出す場所に文言を出して非表示の状態に」)。フォルダ名の欄は「StackNest」(「情報を見る」の場所と同じ)。フォルダブラウザの
    /// 読み込みも止まっている(ContentView.isSidePanelFolderBrowserOnScreen)。
    private var folderSection: some View {
        let hidesFolder = bookLacksBrowsableLocation
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                SidePanelNavButton(systemName: "chevron.left", isDisabled: hidesFolder || !folderState.canGoBack, help: "Back") {
                    moveAndShowImages { folderState.goBack() }
                }
                SidePanelNavButton(systemName: "chevron.right", isDisabled: hidesFolder || !folderState.canGoForward, help: "Forward") {
                    moveAndShowImages { folderState.goForward() }
                }
                SidePanelNavButton(systemName: "arrow.up", isDisabled: hidesFolder || !folderState.canGoUp, help: "Enclosing Folder") {
                    moveAndShowImages { folderState.goUp() }
                }
                Spacer(minLength: 0)
                // 並べ替えの基準・向きの切替(ユーザー要望)。設定はアプリ全体で1つ
                // (AppPreferences.folderBrowserSortKey/Direction)で、次回起動時も引き継ぐ。
                //
                // 「Finderで表示」より**左**に置くこと(ユーザー要望)。並べ替えはこの一覧の
                // 中で完結する操作で、「Finderで表示」はアプリの外へ出る操作なので、
                // 影響範囲の小さいものから順に左から並ぶ形になる。
                SidePanelSortMenu(
                    key: $preferences.folderBrowserSortKey,
                    direction: $preferences.folderBrowserSortDirection
                )
                .disabled(hidesFolder)
                SidePanelNavButton(
                    systemName: "arrow.up.forward.square",
                    isDisabled: hidesFolder || folderState.currentDirectory == nil,
                    help: "Show in Finder"
                ) {
                    folderState.openInFinder()
                }
            }
            .padding(10)

            Text(hidesFolder
                ? "StackNest"
                : folderState.currentDirectoryName ?? String(localized: "Computer", language: preferences.effectiveLocale))
                .font(.callout)
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .help(hidesFolder ? "" : folderState.currentDirectory?.path ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)

            SidePanelSearchField(text: $folderFilterText)
                .disabled(hidesFolder)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                // フォルダを移動したら絞り込みは解除する(移動先でも前のフォルダ向けの
                // 絞り込みが効いたままだと、中身が空に見えて戸惑うため)。
                .onChange(of: folderState.currentDirectory) { _, _ in folderFilterText = "" }

            Divider()

            if hidesFolder {
                SidePanelEmptyMessage(textKey: "A book from StackNest has no folder that qooViewer can open.")
            } else if folderState.needsFolderAccessGrant {
                VStack(spacing: 8) {
                    Text("This folder isn't accessible yet.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .panelOutlinedContent()
                    Button("Grant Access…") { folderState.requestFolderAccess() }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = folderState.listingErrorMessage {
                // 権限以外の理由で読めなかった(2026-10-04 の監査 SP-8)。許可しても直らないので「アクセスを許可…」は出さない。
                VStack {
                    Text(message)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .panelOutlinedContent()
                        .padding()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let entries = filteredFolderEntries
                if entries.isEmpty && !folderState.entries.isEmpty {
                    SidePanelEmptyMessage(textKey: "(No Matches)")
                } else if entries.isEmpty, folderState.currentDirectoryHasImages,
                          let directory = folderState.currentDirectory {
                    // 画像だけが入っているフォルダ。この一覧は画像を行として出さないため
                    // 空に見えるが、行き止まりではなく「1冊の本」。移動した時点でその画像を
                    // 表示しているので(moveAndShowImages参照)、ここは一覧が空である理由を
                    // 伝えるだけでよい ―― 押すべきボタンは無い。
                    //
                    // 再アンカー(履歴やコレクションから本を開いた場合)でここへ来たときだけは
                    // まだ開いていないことがあるので、そのときは言い方を変える。
                    SidePanelEmptyMessage(
                        textKey: isCurrentBookFolder(directory)
                            ? "This folder's images are open."
                            : "This folder holds images."
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                folderRow(entry)
                            }
                        }
                        #if DEBUG
                        // 実機の検証で Debug の制御口が一覧を動かすため(PanelListScrollTracker.scrollView)。ScrollView の内側に置く。
                        .background(ScrollViewAccessor(onResolve: { [folderScrollTracker] in folderScrollTracker.scrollView = $0 }))
                        #endif
                    }
                    // 移った先を読み終えるまでは、前のフォルダの一覧を押させず、少し待ってから回転表示(2026-10-06 の応答性の点検 R5-3)。
                    .allowsHitTesting(!folderState.isListingStale)
                    .overlay {
                        if folderState.isListingStale {
                            DelayedProgressIndicator(boxed: true)
                        }
                    }
                    .scrollPosition($folderScrollPosition)
                    // 一覧の寸法とスクロール量を実測して控える(PanelListScrollTracker参照)。
                    .onScrollGeometryChange(for: PanelListScrollTracker.Metrics.self) { geometry in
                        PanelListScrollTracker.Metrics(
                            offsetY: geometry.contentOffset.y,
                            visibleRect: geometry.visibleRect,
                            contentHeight: geometry.contentSize.height
                        )
                    } action: { _, newValue in
                        let needsReveal = folderScrollTracker.update(newValue, rowCount: entries.count)
                        // 利用者が一覧を動かしたら、本を開いた・替えたときの「中央に保つ」はやめる(残すと、後の読み直し・並べ替えのたびに
                        // 手で送った一覧を本の行へ引き戻す ―― 2026-11-29 のレビュー。置き終えた時点でやめる形は、本を替えた直後に一覧が
                        // 一時的にパネル全体の高さへ広がり、その高さで「まだ中央より上」と判じて終わってしまった ―― 実機)。
                        if folderScrollTracker.consumeUserScroll() { folderState.userDidScroll() }
                        if needsReveal {
                            scrollToHighlightedFolder(animated: false)
                        }
                    }
                    // ScrollView(NSScrollViewをラップ)は既定でキーボードフォーカスを受け取れる。
                    // このパネルはクリック操作のみを想定しているため、Tabキーでの移動などで
                    // 意図せずスクロール領域へフォーカスが移らないようにしておく
                    // (フォーカスリング自体の抑制はContentView.body側の
                    // .focusEffectDisabled()で行っている。絞り込み検索欄への入力は
                    // これとは別で、通常どおりフォーカスを受け取れる)。
                    .focusable(false)
                    // 「サイドパネルを隠す」がONで、カーソルを左端に近づけてパネルが
                    // 現れた瞬間にも、今開いている本の行が見えている状態から始める
                    // (ユーザー要望)。下段(本の中身ブラウザ)の同名の.onAppearとまったく
                    // 同じ理由: SidePanelBrowserStateはContentViewが保持し続けていて
                    // 一覧(entries)は変わらないため下の.onChangeは発火せず、作り直された
                    // ScrollViewだけが先頭に戻ってしまっていた。現れた瞬間のスクロールは
                    // アニメーションさせない(パネルのスライドインと同時に中身も動くと
                    // 落ち着かないため)。
                    // 出たときは、見えていなければ中央へ(2026-11-29 ―― 以前は最小限で、本の行が一覧の一番下に来ることがあった)。
                    .onAppear { scrollToHighlightedFolder(animated: false, centered: true) }
                    // ハイライト対象(今開いている本)が変わったとき、または別のフォルダへ
                    // 移動して一覧そのものが変わったときに、その行が表示枠内に見えるよう
                    // スクロールする。highlightedURLの方も見ているのは、同じフォルダ内の
                    // 別の本へ切り替えた場合はentriesが変わらずハイライト位置だけが動くため
                    // (下段の本の中身ブラウザがhighlightedMatchKeysとentriesの両方を
                    // 見ているのと同じ理由)。
                    .onChange(of: folderState.highlightedURL) { _, _ in
                        scrollToHighlightedFolder()
                    }
                    .onChange(of: folderState.entries) { _, _ in
                        scrollToHighlightedFolder()
                    }
                }
            }
        }
        // 並べ替え設定が変わったら、その場で一覧を並べ替え直す(ディスクは読み直さない。
        // SidePanelBrowserState.applySortSettings参照)。preferences.folderBrowserSortは
        // 「基準・向き・フォルダのグループ分け」を束ねた値なので、環境設定「一般」タブ側の
        // 並び順を変えた場合もここで拾える。
        //
        // .onAppearでも同じ呼び出しをしておくのは、このセクションが表示されていない間
        // (パネルを隠している、別のモードを表示している、環境設定ウインドウで変更した)の
        // 変更を取りこぼさないため。設定が変わっていなければ何もしないので二重呼び出しは無害。
        .onAppear {
            folderState.applySortSettings()
            // 場所を離れるときに位置を答える(SidePanelBrowserState.listScrollReporter)。
            folderState.listScrollReporter = folderScrollTracker
            #if DEBUG
            folderScrollTracker.debugScrollTo = { [position = $folderScrollPosition] y in position.wrappedValue.scrollTo(y: y) }
            // 上段の行から本を開くのと同じ処理(openFromList)。この一覧自身(`self`)は捕まえない ―― 中身を持つ `debugActions` を
            // 一覧が持っているので、捕まえると互いに放さなくなる。
            let open = onOpen
            // 状態はウインドウ(ContentView)が持つので強く持ってよい(中身は一覧の `debugActions` が持ち、一覧と一緒に消える)。
            let browser = folderState
            DebugScrollProbes.registerAction("sidePanelFolder.openFromList", in: debugActions) { value in
                guard let path = value as? String else { return }
                let folderState = browser
                let url = URL(filePath: path)
                folderState.noteBookOpenedFromList(url)
                open(url)
            }
            #endif
        }

        .onChange(of: preferences.folderBrowserSort) { _, _ in
            folderState.applySortSettings()
        }
    }

    /// 今開いている本(folderState.highlightedURL)の行までスクロールする。
    /// 下段(本の中身ブラウザ)のscrollToHighlighted(proxy:animated:)のフォルダ一覧版。
    /// 行が画面から外れていたら、見える位置まで最小限だけスクロールする(既に見えているなら
    /// 何もしない)。計算と、なぜproxy.scrollToを使わないのかはPanelListScrollTracker参照。
    ///
    /// 移動の後(`SidePanelBrowserState.takeArrivalOffset`)は、新しい一覧を測れてから 1 度だけ、先頭か離れたときの位置へ置き、
    /// そこで目印の行が見えていなければ中央へ寄せる(1 回の scrollTo で。2026-11-29 ―― 以前は前の一覧の位置のまま最小限に
    /// 動かしたので、入った先が親で見ていた位置から始まり、戻ると位置が失われ、上へで出てきたフォルダが一番下に来ていた)。
    /// 上へ・戻る・進むで着いたときは、見えていなければ中央へ。本を開いた・替えたとき(本の送りを含む)は本の行を**中央に保つ**
    /// (`highlightPlacement`。2026-11-29、利用者の指示 ―― ページ送りと同じ。以前は同じフォルダの中の本の送りは最小限で、送り続けると
    /// 本の行が一覧の下へ進んでいった)。
    ///
    /// - Parameter centered: 見えていなければ中央へ(パネルが出たとき)。`highlightPlacement` が中央に保つなら、そちらが勝つ。
    private func scrollToHighlightedFolder(animated: Bool = true, centered: Bool = false) {
        let entries = filteredFolderEntries
        let placement = folderState.highlightPlacement
        let keeps = placement == .keepCentered
        let centers = centered || folderPendingRevealCentered || placement == .centerIfHidden
        let row = folderState.highlightedURL.flatMap { highlighted in
            // 絞り込みで一覧から外れている行へはスクロールできない。
            entries.firstIndex(where: { $0.url.path == highlighted.path })
        }
        if folderState.hasPendingArrival {
            // 新しい一覧を測れるまで待つ(測れていなければ保留の旗が立ち、次の実測でここへ戻る)。
            guard let wanted = folderState.takeArrivalOffsetIfMeasured(using: folderScrollTracker, rowCount: entries.count) else { return }
            // 出たときの中央寄せの持ち越しは、この置き方が引き継いだ(残すと、次の本の切り替えが 1 度だけ中央へ寄る)。
            folderPendingRevealCentered = false
            var target = wanted
            if let row, let reveal = folderScrollTracker.offsetToReveal(
                rows: row...row, rowCount: entries.count, centered: placement != .minimal, keepsCentered: keeps,
                fromOffset: wanted
            ) {
                target = reveal
            }
            if abs(target - (folderScrollTracker.currentOffsetY ?? -1)) > 0.5 {
                folderScrollPosition.scrollTo(y: target)
                folderScrollTracker.noteScrolled(to: target)
            }
            return
        }
        guard let row else { return }
        let target = folderScrollTracker.offsetToReveal(
            rows: row...row, rowCount: entries.count, centered: centers, keepsCentered: keeps
        )
        // 測る前なら、次の実測で同じ見せ方でやり直す。
        folderPendingRevealCentered = folderScrollTracker.hasPendingReveal && centers
        guard let target else { return }
        if animated {
            withAnimation { folderScrollPosition.scrollTo(y: target) }
        } else {
            folderScrollPosition.scrollTo(y: target)
        }
        folderScrollTracker.noteScrolled(to: target)
    }

    /// 絞り込み検索欄(folderFilterText)を適用した一覧。空欄のときは全件そのまま
    /// (フォルダ・ファイルの区別はせず、表示名に対する大文字小文字を区別しない部分一致で絞る)。
    /// ブックマークが付いているページ番号の集合。ページモードの行のしおりアイコンと、
    /// 右クリックメニューの文言(追加/削除)の両方が使う。
    ///
    /// **2つの区画へ同じ集合を渡すため、ここで一度だけ組む。** `.contextMenu`の中身は行の
    /// 本体評価の一部として組み立てられる(SidePanelContextMenuHighlightの型コメント参照)ので、
    /// 行ごとにbookmarksを走査させないこと。
    private var bookmarkedPageIndices: Set<Int> { Set(bookmarks.map(\.pageIndex)) }

    private var filteredFolderEntries: [DirectoryBrowser.Entry] {
        let trimmed = folderFilterText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return folderState.entries }
        return folderState.entries.filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
    }

    private func folderRow(_ entry: DirectoryBrowser.Entry) -> some View {
        // entry.urlはFileManagerが返した素のURL、highlightedURLは(最近使ったファイルなど
        // 経由の場合)セキュリティスコープ付きブックマークから解決したURLであることがあり、
        // パスの文字列は同じでも素のURL同士の==比較が一致しないことがある。下のscrollTo側は
        // 既にEntry.id(= url.path)を使っておりこの問題を回避できているため、ここも合わせて
        // パス文字列で比較する。
        //
        // 強調は 2 種類(2026-10-04 の監査 SP-13・決定 12)。今の本の行(currentBookRowURL)は、どう移動してきても塗りの選択色。
        // 「上へ」で出てきたフォルダ(highlightedURL。今の本の行でないとき)は枠だけ ―― 以前は強調が 1 つだけで、戻る/進むで本の
        // フォルダへ戻ると今の本の行が強調されず、「上へ」で出たフォルダと見分けもつかなかった。枠は右クリックの枠(アクセント 2pt)
        // より細い選択色の 1pt。
        let isCurrentBookRow = entry.url.path == folderState.currentBookRowURL?.path
        let isHighlighted = !isCurrentBookRow && entry.url.path == folderState.highlightedURL?.path
        let label = rowLabel(
            icon: iconName(fileName: entry.isDirectory ? nil : entry.url.lastPathComponent, isDirectory: entry.isDirectory),
            name: entry.displayName
        )
        .background { if isCurrentBookRow { SelectionEmphasisHighlight(shape: Rectangle()) } }
        .overlay {
            if isHighlighted {
                SelectionEmphasisReader { tint in Rectangle().strokeBorder(tint, lineWidth: 1) }
            }
        }
        // 選択行のハイライトも、重ね色がアクセントカラーに近いと消える(同上)。枠の側も同じ。
        .panelOutlinedAccent(in: Rectangle(), isEnabled: isCurrentBookRow || isHighlighted)
        // 名前は中間を省略して 1 行に収めるので、指したときに全体を出す(ブックマーク・履歴の行と同じ。
        // 2026-10-12 まではこの行と本の中身の行だけ出しておらず、長い名前の全体を見る手段が無かった)。
        // SwiftUI には省略されたときだけ出す AppKit の「展開ツールチップ」が無いので、常に出す。
        .help(entry.displayName)

        return Group {
            if entry.isDirectory {
                if preferences.sidePanelUsesDoubleClick {
                    // シングルクリックが使えないため、「移動する」「画像フォルダとして開く」の
                    // 2つの意味をダブルクリック1つに割り当てる必要がある。直下に画像ファイルが
                    // あれば開く、無ければ移動する、で判定する(ユーザー要望)。
                    label.onTapGesture(count: 2) { handleFolderDoubleClick(entry) }
                } else {
                    // ダブルクリックは「開く・移動をダブルクリックにする」ON のときと同じ判定(直下に画像があれば開く、無ければ移動)。
                    // 以前は判定なしで開きへ回し、本の無いフォルダでは読み込みに失敗して読んでいた本が閉じ、本を奥に含む中間フォルダでは
                    // 奥の最初の本が開いた(2026-10-04 の監査 SP-2)。
                    //
                    // **クリック回数の違う `.onTapGesture` を重ねない**(2026-10-06 の応答性の点検 R8-1)。SP-2 の直しで count: 2 と
                    // count: 1 を重ねたら、シングルクリックがシステムのダブルクリック間隔(既定 約 0.5 秒)だけ遅れた ―― 同じ不具合を
                    // お気に入りの編集ウインドウ(削除済み)・BookmarkListView で利用者の報告から直している。クリックはその場で処理し、ダブルクリックの
                    // 2 回目は読み捨てる(`handleSingleClick`)。1 回目で中へ移った後の 2 回目が、新しい一覧の別の行を開かないように。
                    label.onTapGesture { handleSingleClick(rowID: entry.id) { handleFolderClick(entry) } }
                }
            } else if preferences.sidePanelUsesDoubleClick {
                label.onTapGesture(count: 2) { openFromList(entry.url) }
            } else {
                label.onTapGesture { handleSingleClick(rowID: entry.id) { openFromList(entry.url) } }
            }
        }
        .sidePanelContextHighlight(rowID: "folder:\(entry.id)")
        // 上段はディスク上に実在するファイル/フォルダだけを並べているので、
        // どの行も素直にFinderで示せる(ユーザー要望)。
        .contextMenu {
            // 「開く」系はこの行が1冊の本を指しているときだけ出す。ファイルの行は
            // 開ける形式だけに絞られている(DirectoryBrowser冒頭のコメント参照)ので常に本。
            // フォルダの行は、直下に画像がある=それ自体が1冊の本になるものだけ ―― 奥の本へ
            // たどり着くための中間フォルダには、開くべき本がそもそも無い。
            //
            // 判定にEntryが持っている確定値を使い、ここではディスクを触らない。
            // `.contextMenu`の中身は右クリックの瞬間ではなく**行の本体評価の一部**として
            // 組み立てられるため、ここでI/Oをすると絞り込みの1文字ごとに表示中の全フォルダぶん
            // 走ることになる(DirectoryBrowser.Entry.containsImageFileのコメント参照)。
            if !entry.isDirectory || entry.containsImageFile {
                BookOpenContextMenuItems(
                    onOpen: { openFromList(entry.url) },
                    onOpenIn: { onOpenInNewWindow(entry.url, $0) }
                )
                Divider()
            }
            Button("Show in Finder") {
                // 種類は一覧を読んだ時点で分かっている(渡さないとメインで fileExists する。2026-10-06 の応答性の点検 R3-4)。
                FinderReveal.reveal(entry.url, isDirectory: entry.isDirectory)
            }
            // 一覧を読んだ時点でフォルダかどうかは分かっている(ここでディスクを触らない。上のコメント)。
            // 環境設定「ファイルブラウザを有効にする」がOFFの間は出さない(RevealInFileBrowserAction.isFeatureEnabled)。
            if revealInFileBrowser.isFeatureEnabled {
                Button("Show in File Browser") {
                    revealInFileBrowser(entry.url, isDirectory: entry.isDirectory)
                }
            }
            linkedFeatureItems(for: entry)
        }
    }

    /// ほかの機能へつなぐ項目(2026-09-23、利用者の指示)。本の行には「コレクションに登録」、本でないフォルダの行には
    /// 「スマートライブラリの対象に追加」。**相手の機能が OFF なら出さない**。どちらも保存データへの書き込みなので、シークレット
    /// ウインドウでは淡色(項目ごと消すのは機能が OFF のときだけ ―― 利用者の決定 2026-09-23。以前はシークレットウインドウでも
    /// 消していた)。結果はビューアのトーストへ(WindowNoticeAction)。
    @ViewBuilder
    private func linkedFeatureItems(for entry: DirectoryBrowser.Entry) -> some View {
        let isBook = !entry.isDirectory || entry.containsImageFile
        if isBook, preferences.libraryFeatureEnabled {
            Divider()
            // シークレットフォルダの本はコレクションに入れない(SecretFolderStore。CollectionStore.makePendingItems が断る)。
            AddToCollectionMenu(
                books: [entry.url], isEnabled: !isPrivateWindow && !secretFolderStore.contains(path: entry.url.path),
                report: { [windowNotice] in windowNotice($0) }
            )
        } else if !isBook, preferences.smartLibraryFeatureEnabled {
            Divider()
            // シークレットフォルダそのもの・その中は淡色(2026-10-04 の監査 X-7。足しても一冊も並ばない)。
            // 章ごとの画像フォルダに分けた本(規則 2)も淡色(監査 SP-3・決定 14。本のフォルダは対象にしない ―― 押すと断っていた)。
            // 規則 2 は一覧を読んだ後で分かる(SidePanelBrowserState.chapterBookFolderPaths)。
            Button("Add to Smart Library Targets") { addToSmartLibrary(entry) }
                .disabled(isPrivateWindow || smartLibraryStore.containsFolder(entry.url)
                          || secretFolderStore.contains(path: entry.url.path)
                          || folderState.chapterBookFolderPaths.contains(entry.url.path))
        }
        if entry.isDirectory {
            Divider()
            secretFolderItem(for: entry)
        }
    }

    /// 「シークレットフォルダに追加」/「シークレットフォルダから外す」(2026-10-03。ファイルブラウザの右クリックと同じ規則 ――
    /// FileBrowserSecretFolderActions)。元からシークレットウインドウなら淡色、別のシークレットフォルダの中なら追加は淡色。
    @ViewBuilder
    private func secretFolderItem(for entry: DirectoryBrowser.Entry) -> some View {
        if secretFolderStore.isListed(entry.url) {
            Button("Remove from Secret Folders") { [secretFolderStore] in
                secretFolderStore.remove(entry.url.standardizedFileURL.path)
            }
            .disabled(isPrivateWindow)
        } else {
            // 登録の確かめを通して実体のパスで足す(段 5)。リンク・ゴミ箱の中は足さずに知らせる。
            Button("Add to Secret Folders") { [secretFolderStore, windowNotice, locale = preferences.effectiveLocale] in
                Task { @MainActor in
                    let refused = await secretFolderStore.addFolders([entry.url])
                    if let notice = CollectionStore.refusedRegistrationMessage(refused, locale: locale) { windowNotice(notice) }
                }
            }
                .disabled(isPrivateWindow || secretFolderStore.contains(path: entry.url.path))
        }
    }

    /// 「スマートライブラリの対象に追加」。章ごとのフォルダに分けた本(直下に画像が無い本)もここへ来るので、足す前に本かを調べる
    /// (SmartLibraryTargetAdding。ファイルブラウザの右クリックと同じ規則)。
    private func addToSmartLibrary(_ entry: DirectoryBrowser.Entry) {
        guard !isPrivateWindow else { return }
        let locale = preferences.effectiveLocale
        let name = entry.displayName
        Task { @MainActor [smartLibraryStore, folderAccess, preferences, windowNotice, isPrivateWindow] in
            guard let result = await SmartLibraryTargetAdding.add(
                [entry.url], store: smartLibraryStore, folderAccess: folderAccess,
                isFeatureEnabled: { [weak preferences] in (preferences?.smartLibraryFeatureEnabled ?? false) && !isPrivateWindow }
            ) else { return }
            if result.added.isEmpty, let notice = result.refusalNotice(locale: locale), result.refusedBooks.isEmpty {
                windowNotice(notice)
            } else if result.added.isEmpty {
                windowNotice(FileBrowserActions.bookFolderCannotBeSmartTarget(names: [name], locale: locale).title)
            } else {
                windowNotice(SmartLibraryTargetAdding.addedMessage(result.added, locale: locale))
            }
        }
    }

    /// `directory`が、今開いている本そのものかどうか。
    ///
    /// 画像フォルダの本ならbookSourceURLはそのフォルダを指す。画像を直接開いた本の場合は
    /// 先頭ページの画像ファイルを指すので一致せず、「このフォルダの画像を開く」は出たままになる
    /// ―― 開き直せば別の(フォルダ全体の)本になるため、そちらは出したままでよい。
    ///
    /// パス文字列で比べるのは、行のハイライト判定と同じ理由(folderRowのコメント参照)。
    /// セキュリティスコープ付きブックマークから解決したURLは、同じ場所でも素のURLと
    /// `==`で一致しないことがある。
    private func isCurrentBookFolder(_ directory: URL) -> Bool {
        guard let bookSourceURL else { return false }
        return bookSourceURL.path == directory.path
    }

    /// フォルダブラウザの中で場所を移し、**移った先に画像があればそれを表示する**。
    /// 行のクリック・戻る・進む・1階層上へ、の4つすべてがここを通る。
    ///
    /// ユーザーの指示による整理。当初は行のクリックだけが本を開き、それ以外で到達したときは
    /// 「このフォルダの画像を開く」という導線を出していたが、**移動した時点で表示しているのに
    /// 「開く」とは何か**という指摘を受けて1本のルールにした ―― 「フォルダブラウザの現在地 =
    /// 表示している本」が常に成り立つので、例外も追加のUIも要らない。
    ///
    /// 引き換えに、フォルダを行き来するたびに本が切り替わり、そのぶん履歴と読書位置に記録が
    /// 増える(承知のうえでの選択)。読書位置は本ごとに残るので、戻れば元の位置から再開できる。
    ///
    /// 開いた後に本の親フォルダへ再アンカーされると、移ったばかりの場所から弾き返されて
    /// しまうため、その1回だけ見送らせる(SidePanelBrowserState.skipsNextAnchor参照)。
    ///
    /// **ここを通らない場所の変わり方もある** ―― 履歴やコレクションから本を開いたときの
    /// 再アンカー(handlePanelRevealed)がそれで、あちらは「開いた本に合わせて表示を移す」
    /// 逆向きの動きなので、ここで本を開き直してはいけない(無限に開き直すことになる)。
    ///
    /// 「直下に画像があるか」は `FileIO` の上で調べる(2026-10-04 の監査 §2-4・決定 18「ブロッキング I/O をメインで同期にしない」。
    /// 以前はメインで同期に列挙し、応答しない共有のフォルダへ移ると、その間アプリごと止まった)。待った後は、まだそのフォルダに
    /// いるか(その間に別の場所へ移っていないか)と、**その間にこの窓で何も頼まれていないか・開いていないか**を確かめ直す
    /// (2026-10-04 のレビューの R8a-1。以前は待つ前に取った表示中の本と比べていて、何も確かめておらず、待つ間に履歴・⌘→・ドロップで
    /// 開いた本を、確かめ終えたフォルダが置き換えた)。
    ///
    /// 開く意図は**控えるだけで進めない**(`openIntentWithoutClaiming`。AppState.OpenIntent の決まり)。移動は「開く」指示では
    /// なく、画像が無ければ何も開かない ―― 意図を進めると、先に頼まれて確かめを待っている本(コレクション・履歴)を、画像の無い
    /// フォルダへ移っただけで捨てさせてしまう。
    /// `moveAndShowImages` が「直下に画像があるか」の確かめを待つ上限。
    private static let imageCheckDeadline: Duration = .seconds(30)

    private func moveAndShowImages(_ move: () -> Void) {
        move()
        guard let directory = folderState.currentDirectory, !isCurrentBookFolder(directory),
              let intent = openIntentOwner?.openIntentWithoutClaiming() else { return }
        let folderState = folderState
        let onBrowseToFolder = onBrowseToFolder
        let owner = openIntentOwner
        // 待つのは期限まで、窓の状態は弱く持つ(2026-10-05 の監査 A7-4。以前は応答しない hard の NFS で確かめが戻らないと、閉じた窓の
        // 状態と AppState を放さず、戻る・進む・上へのたびに 1 本ずつ積もった)。期限を過ぎたら画像が無いのと同じく何も開かない。
        Task { @MainActor [weak owner, weak folderState] in
            let hasImages = (try? await FileIO.withDeadline(Self.imageCheckDeadline) {
                await FileIO.perform { DirectoryBrowser.directlyContainsImageFile(directory) }
            }) ?? false
            guard hasImages, let folderState, folderState.currentDirectory?.path == directory.path,
                  owner?.isStillWanted(intent) == true
            else { return }
            folderState.skipNextAnchorOnce(for: directory)
            onBrowseToFolder(directory, intent)
            // 読み込みを始めなかった(`open` の照合に落ちた・シークレットウインドウへ回した)なら、この窓の本は替わらないので、
            // 見送りの印をここで下ろす(読み込みが始まったなら、終わったときに ContentView が下ろす。2026-10-04 のレビューの RC-4)。
            if let owner, owner.loadingProgress == nil {
                folderState.handleOpenEnded(currentBook: owner.currentBook)
            }
        }
    }

    /// フォルダ行のシングルクリック(「開く・移動をダブルクリックにする」がOFFのとき)。
    ///
    /// ■ 行き止まりの本(画像しか入っていないフォルダ)は、中へ移動せずその場で開く
    /// 以前はどのフォルダも一律に「中へ移動し、画像があればそれを表示」だった
    /// (moveAndShowImages)。画像だけのフォルダに入ると、一覧は画像を並べない仕様のため
    /// 空になり、「このフォルダの画像を表示しています」というバナーで理由を説明していた。
    /// ユーザーからの提案で、こうしたフォルダは右クリック→「開く」と同じ扱い(親の一覧に
    /// 留まり、その行が選択色になる)に変えた ―― 空の一覧にバナーを出すより、親の一覧で
    /// 行が強調されているほうが「いまどのフォルダを見ているか」「隣は何か」が一目で分かる。
    ///
    /// この見え方は、履歴・コレクション・Finderから本を開いたときや、画像ファイルを直接
    /// 開いたときにブラウザが取る見え方(親に留まって本の行を強調。SidePanelBrowserState.
    /// browserAnchor参照)と同じで、辿り着き方による食い違いがむしろ減る。
    /// 行の強調は、本が切り替わったときの再アンカー(handlePanelRevealed)がそのまま担う。
    ///
    /// 右クリック→「開く」と同じなので、履歴にも残る(moveAndShowImagesが残さないのは
    /// 「目的の本を探して通り抜けただけのフォルダ」を想定してのことで、行き止まりは
    /// 通り抜けではなく目的地)。パネルを自動で隠す設定のときに閉じる点も「開く」と同じ。
    ///
    /// ■ サブフォルダがあるフォルダは従来どおり
    /// 先に進める場所がある以上、中へ移動する必要がある。画像が同居していれば表示も行い、
    /// 一覧の先頭にバナーが出る(こちらは通り抜けなので履歴には残さない)。
    private func handleFolderClick(_ entry: DirectoryBrowser.Entry) {
        if entry.isLeafBookFolder {
            openFromList(entry.url)
        } else {
            moveAndShowImages { folderState.navigate(into: entry.url) }
        }
    }

    /// シングルクリックで開く・移動するときの 1 回ぶん。直前のクリックからダブルクリック間隔の内なら、ダブルクリックの 2 回目として
    /// 読み捨てる ―― 1 回目が既に開く・移動を済ませているので、2 回目まで処理すると、移った先の一覧の別の行を開いてしまう
    /// (2026-10-04 の監査 SP-2 がダブルクリックを別に受けた理由)。
    ///
    /// 読み捨てた結果、ダブルクリックはシングルクリックと同じ動きになる。違いが出るのは「画像と子フォルダの両方を持つフォルダ」だけで、
    /// ダブルクリックの判定(`handleFolderDoubleClick`)ならその場で本として開き、シングルクリックなら中へ移って画像を表示する
    /// (どちらも同じ画像を出す)。シングルクリックを 0.5 秒待たせないことを優先した(2026-10-06 の応答性の点検 R8-1)。
    ///
    /// 読み捨てるのは、間隔の内の**同じ行への** 2 回目か、1 回目で一覧が替わった(中へ移った)後の 2 回目だけ ―― 同じ一覧の別の行を
    /// 素早く押したときは、それぞれ処理する(コードレビュー。最初の版はパネル全体で 1 つの時刻を見て、隣の本を素早く開けなかった)。
    private func handleSingleClick(rowID: String, _ action: () -> Void) {
        let now = Date()
        let directory = folderState.currentDirectory
        if let last = lastRowClick, now.timeIntervalSince(last.date) <= NSEvent.doubleClickInterval,
           last.rowID == rowID || last.directory != directory {
            lastRowClick = nil
            return
        }
        lastRowClick = (now, rowID, directory)
        action()
    }

    private func handleFolderDoubleClick(_ entry: DirectoryBrowser.Entry) {
        // 一覧の読み込み時に確定させた値を読むだけ(以前はここでその都度ディスクを見ていた)。
        // 右クリックメニューの出し分けと同じ値を使うので、「メニューには『開く』が出るのに
        // ダブルクリックでは移動してしまう」といった食い違いが起きない。
        if entry.containsImageFile {
            openFromList(entry.url)
        } else {
            folderState.navigate(into: entry.url)
        }
    }

    /// 上段の行から本を開く。開いた本の行は、押した行なので手元から動かさない(見えていれば中央へ寄せない ―― 本を開いた・替えたときの
    /// 「中央に保つ」の例外。2026-11-29 のレビュー)。
    private func openFromList(_ url: URL) {
        folderState.noteBookOpenedFromList(url)
        onOpen(url)
    }

    private func rowLabel(icon: String, name: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .frame(width: 16)
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .panelOutlinedContent()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func iconName(fileName: String?, isDirectory: Bool) -> String {
        if isDirectory { return "folder" }
        return sidePanelFileIconName(fileName: fileName)
    }
}

/// ファイル名(拡張子)から行アイコンを決める。View外の関数として切り出してある(以前はお気に入りのツリーとも共用していた)。
func sidePanelFileIconName(fileName: String?) -> String {
    guard let fileName else { return "doc" }
    if isArchiveFile(fileName) { return "doc.zipper" }
    if isPDFFile(fileName) { return "doc.richtext" }
    if isEpubFile(fileName) { return "book" }
    return "doc"
}

/// サイドパネル下段(本の中身ブラウザ)。@ObservedObjectはOptionalなObservableObjectを
/// 直接ラップできないため、親(SidePanelView)がbookContentsStateの有無で表示自体を
/// 出し分け、非nilのときだけこの専用のView(stateを非Optionalで受け取る)を使う構成にしている。
private struct BookContentsSectionView: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    @ObservedObject var state: BookContentsBrowserState
    var bookPages: [PageRef]
    var bookSourceURL: URL?
    /// 右クリックメニューの文言(追加/削除)の判定用(SidePanelView.bookmarkedPageIndices参照)。
    var bookmarkedPageIndices: Set<Int>
    /// falseならブックマークの項目をグレーアウトする(SidePanelView.allowsLibraryEditing参照)。
    var allowsBookmarking: Bool
    /// falseなら「Finder で表示」「ファイルブラウザで表示」をグレーアウトする(SidePanelView.bookLacksBrowsableLocation参照)。
    var allowsRevealing: Bool
    /// 入れ子の書庫を書き出してから開くときの、開く意図の相手(SidePanelView.openIntentOwner と同じ。観察しない)。
    weak var openIntentOwner: AppState?
    var onOpen: (URL) -> Void
    var onJumpToPage: (Int) -> Void
    var onShowSteppedInPage: (Int) -> Void
    var onExportPage: ((Int) -> Void)?
    var onToggleBookmark: (Int) -> Void

    /// 上段と同じ絞り込み検索欄の入力内容(SidePanelView.folderFilterText参照)。
    /// 本の中の階層を移動したら空に戻す。
    @State private var filterText = ""
    /// 一覧のスクロール位置と、ハイライト行が見えているかどうかの判定
    /// (PanelListScrollTracker。3つの一覧で共有。行間・余白ゼロの詰めた一覧)。
    @State private var scrollPosition = ScrollPosition()
    @State private var scrollTracker = PanelListScrollTracker()
    #if DEBUG
    /// 制御口の操作の中身(DebugScrollProbes.registerAction)。この一覧と一緒に消える。
    @State private var debugActions = DebugActionHolder()
    #endif
    /// 一覧の中のクリックでページへ移った直後(この時刻まで)。その間の「今のページの行を見せる」は、見えていれば動かさない。
    @State private var clickRevealUntil: Date?
    /// 寸法を測る前に頼まれた「今のページの行を見せる」の見せ方(次の実測でやり直す)。
    @State private var pendingRevealMode: PanelListScrollTracker.RevealMode?
    /// 出している「踏み込めなかった」の知らせ(BookContentsBrowserState.stepInFailure)と、それを下ろす待ち。
    @State private var stepInFailureMessage: String?
    @State private var stepInFailureDismissTask: Task<Void, Never>?

    /// 絞り込みを適用した一覧。
    private var filteredEntries: [BookInternalBrowsing.Entry] {
        let trimmed = filterText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return state.entries }
        return state.entries.filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SidePanelNavButton(systemName: "chevron.left", isDisabled: !state.canGoBack, help: "Back") {
                    state.goBack()
                }
                SidePanelNavButton(systemName: "chevron.right", isDisabled: !state.canGoForward, help: "Forward") {
                    state.goForward()
                }
                SidePanelNavButton(systemName: "arrow.up", isDisabled: !state.canGoUp, help: "Enclosing Folder") {
                    state.goUp()
                }
                Spacer(minLength: 0)
            }
            .padding(10)

            // ユーザー要望: 本の中の階層を移動しているときは、今どこにいるか分かるよう
            // ボタンの下にフォルダ/書庫のファイル名を表示する。ルート階層(本自身)にいる
            // ときはstate.currentLocationNameがnilになり、この行自体を出さない。
            if let locationName = state.currentLocationName {
                Text(locationName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .panelOutlinedContent()
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .help(locationName)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            SidePanelSearchField(text: $filterText)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .onChange(of: state.currentLocationName) { _, _ in filterText = "" }

            Divider()

            if let errorMessage = state.navigationErrorMessage {
                VStack {
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .panelOutlinedContent()
                        .padding()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let entries = filteredEntries
                if entries.isEmpty && !state.entries.isEmpty {
                    SidePanelEmptyMessage(textKey: "(No Matches)")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                row(for: entry)
                            }
                        }
                        #if DEBUG
                        .background(ScrollViewAccessor(onResolve: { [scrollTracker] in scrollTracker.scrollView = $0 }))
                        #endif
                    }
                    .scrollPosition($scrollPosition)
                    // 一覧の寸法とスクロール量を実測して控える(PanelListScrollTracker参照)。
                    .onScrollGeometryChange(for: PanelListScrollTracker.Metrics.self) { geometry in
                        PanelListScrollTracker.Metrics(
                            offsetY: geometry.contentOffset.y,
                            visibleRect: geometry.visibleRect,
                            contentHeight: geometry.contentSize.height
                        )
                    } action: { _, newValue in
                        if scrollTracker.update(newValue, rowCount: entries.count) {
                            scrollToHighlighted(animated: false, mode: pendingRevealMode)
                        }
                    }
                    // folderSectionの同名の.focusable(false)と同じ理由。
                    .focusable(false)
                    // 「サイドパネルを隠す」がONで、カーソルを左端に近づけてパネルが
                    // 現れた瞬間にも、現在のページの行が見えている状態から始める
                    // (ユーザー要望)。このときBookContentsBrowserState自体はContentViewが
                    // 保持し続けていてハイライト対象(highlightedMatchKeys)も一覧(entries)も
                    // 変わっていないため、下の.onChangeはどちらも発火せず、作り直された
                    // ScrollViewが先頭のまま表示されてしまっていた。ページモードの一覧が
                    // .onAppearでも現在ページへ合わせているのと同じ対処
                    // (SidePanelPagesSectionView.revealCurrentPageIfNeeded参照)。
                    // 現れた瞬間のスクロールはアニメーションさせない(パネルのスライドインと
                    // 同時に中身も動くと落ち着かないため)。
                    // 出たときも、今のページの行を中央に保つ(ページモードと同じ。2026-11-29)。
                    .onAppear { scrollToHighlighted(animated: false) }
                    // ページ送りでハイライト対象が変わるたび、またはハイライト対象を含む
                    // 新しい階層へ切り替わって一覧そのものが変わるたびに、その行が常に
                    // 表示枠内に見えるようスクロールする(ユーザー要望)。
                    .onChange(of: state.highlightedMatchKeys) { _, _ in scrollToHighlighted() }
                    // 一覧の中身だけが変わった(同じ階層の読み直し・並び順の補正)ときは、見えていれば動かさない(2026-11-29 のレビュー)。
                    // 階層を移った後は scrollToHighlighted の「移動の後」の扱いが先に効く。
                    .onChange(of: state.entries) { _, _ in scrollToHighlighted(mode: .centerIfHidden) }
                }
            }
        }
        // 踏み込みに失敗した知らせ(2026-10-04 の監査 SP-6。BookContentsBrowserState.stepInFailure)。一覧はそのまま残し、下に短く
        // 浮かべる(クリックは一覧へ通す)。見た目はビューアのトーストと共通(OverlayToast。文字の輪郭もそちらで掛ける)。
        .overlay(alignment: .bottom) {
            ZStack {
                if let stepInFailureMessage {
                    OverlayToast(message: stepInFailureMessage)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: stepInFailureMessage)
        }
        .onChange(of: state.stepInFailure) { _, failure in
            guard let failure else { return }
            UserFeedback.beep()
            stepInFailureMessage = failure.message
            stepInFailureDismissTask?.cancel()
            let message = failure.message
            stepInFailureDismissTask = Task { @MainActor in
                try? await Task.sleep(for: ToastDuration.duration(for: message))
                guard !Task.isCancelled else { return }
                stepInFailureMessage = nil
            }
        }
        .onDisappear {
            stepInFailureDismissTask?.cancel()

        }
        // 階層を離れるときに位置を答える(BookContentsBrowserState.listScrollReporter)。本が替わると状態も替わる。
        .task(id: ObjectIdentifier(state)) {
            state.listScrollReporter = scrollTracker
            #if DEBUG
            scrollTracker.debugScrollTo = { [position = $scrollPosition] y in position.wrappedValue.scrollTo(y: y) }
            // 画像の行のクリックと同じ処理(handleImageClick のページへ飛ぶ場合)。この一覧自身(`self`)は捕まえない(上段と同じ理由)。
            let jump = onJumpToPage
            let pages = bookPages
            let clickUntil = $clickRevealUntil
            let contents = state
            DebugScrollProbes.registerAction("bookContents.click", in: debugActions) { value in
                let state = contents
                guard let index = value as? Int, state.entries.indices.contains(index) else { return }
                guard case .jumpToPage(let page) = state.resolveImageClick(on: state.entries[index], bookPages: pages)
                else { return }
                clickUntil.wrappedValue = Date().addingTimeInterval(0.5)
                jump(page)
            }
            #endif
        }
        // 踏み込んだ階層の画像をビューアに表示する(BookContentsBrowserState.requestPageOfSteppedInLevel)。ページ番号は今の並びから
        // 引く(頼みは鍵で来る。除外・並べ替えで番号はずれうる)。
        .onChange(of: state.steppedInPageRequest) { _, request in
            guard let request, let index = state.pageIndex(ofMatchKey: request.matchKey, in: bookPages) else { return }
            onShowSteppedInPage(index)
        }
    }

    /// 今表示しているページの行(見開きで2ページとも表示中なら、その2行)が画面から外れて
    /// いたら、見える位置まで最小限だけスクロールする。既に見えているなら何もしない
    /// (計算と、なぜproxy.scrollToを使わないのかはPanelListScrollTracker参照)。
    ///
    /// 階層を移った後(`BookContentsBrowserState.takeArrivalOffsetIfMeasured`)は、新しい一覧を測れてから 1 度だけ、先頭か離れたときの
    /// 位置へ置き、そこで今のページの行が見えていなければ中央へ寄せる(上段の scrollToHighlightedFolder と同じ。2026-11-29 ―― 以前は
    /// 前の一覧の位置のまま最小限に動かしたので、戻ると位置が失われ先頭から見えていた)。
    ///
    /// 移った後以外(ページ送り・出たとき)は、今のページの行を**中央に保つ**(ページモードの revealCurrentPageIfNeeded と同じ。
    /// 2026-11-29、利用者の指示 ―― 以前は最小限で、読み進めると下端に張り付いていた。実機: 0.96 の位置で止まった)。
    ///
    /// - Parameter mode: 省けば中央に保つ(一覧の中のクリックで移った直後だけは「見えていなければ中央へ」)。
    private func scrollToHighlighted(animated: Bool = true, mode requested: PanelListScrollTracker.RevealMode? = nil) {
        let entries = filteredEntries
        // 絞り込みで一覧から外れている行へはスクロールできない(folderSectionと同じ理由)。
        let first = entries.firstIndex(where: { state.highlightedMatchKeys.contains($0.matchKey) })
        let last = entries.lastIndex(where: { state.highlightedMatchKeys.contains($0.matchKey) })
        if state.hasPendingArrival {
            guard let wanted = state.takeArrivalOffsetIfMeasured(using: scrollTracker, rowCount: entries.count) else { return }
            // 戻る・進む・踏み込むは「戻した位置で見えていなければ中央へ」、ページ送りで別の階層へ移ったときは中央に保つ。
            var target = wanted
            if let first, let last, let reveal = scrollTracker.offsetToReveal(
                rows: first...last, rowCount: entries.count, centered: true,
                keepsCentered: state.arrivalKeepsCentered, fromOffset: wanted
            ) {
                target = reveal
            }
            if abs(target - (scrollTracker.currentOffsetY ?? -1)) > 0.5 {
                scrollPosition.scrollTo(y: target)
                scrollTracker.noteScrolled(to: target)
            }
            return
        }
        guard let first, let last else { return }
        let mode = requested ?? (clickRevealUntil.map { Date() < $0 } == true ? .centerIfHidden : .keepCentered)
        let target = scrollTracker.offsetToReveal(rows: first...last, rowCount: entries.count, mode: mode)
        pendingRevealMode = scrollTracker.hasPendingReveal ? mode : nil
        guard let target else { return }
        if animated {
            withAnimation { scrollPosition.scrollTo(y: target) }
        } else {
            scrollPosition.scrollTo(y: target)
        }
        scrollTracker.noteScrolled(to: target)
    }

    private func row(for entry: BookInternalBrowsing.Entry) -> some View {
        let isHighlighted = state.highlightedMatchKeys.contains(entry.matchKey)
        // 除外したページの行は文字を淡く描く(押しても行き先が無い ―― 鳴らすだけ。2026-10-04 の監査 SP-4)。輪郭(下の panelOutlinedContent)は
        // 文字の色によらず掛かるので、パネルの色と同じでも消えない。
        let isExcluded = state.isExcludedPage(entry, bookPages: bookPages)
        let label = HStack(spacing: 8) {
            Image(systemName: icon(for: entry))
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(entry.displayName)
                .foregroundStyle(isExcluded ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        // アイコンと文字だけのHStackなので、まとめて輪郭を掛けてよい
        // (**背景を敷く前に**掛けること。後ろに回すとハイライトの地まで縁取られる)。
        .panelOutlinedContent()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .background { if isHighlighted { SelectionEmphasisHighlight(shape: Rectangle()) } }
        // 選択行のハイライトも、重ね色がアクセントカラーに近いと消える(同上)。
        .panelOutlinedAccent(in: Rectangle(), isEnabled: isHighlighted)
        // 省略された名前の全体(上段のフォルダの行と同じ。SidePanelView.folderRow)。
        .help(entry.displayName)

        // 下段のコンテナ・画像はどちらも1つの意味しか持たない(上段のフォルダのような
        // 「移動する」「開く」の使い分けが無い)ため、設定に応じてクリック回数を
        // そのまま切り替えるだけでよい。
        let clickCount = preferences.sidePanelUsesDoubleClick ? 2 : 1
        return Group {
            if entry.isContainer {
                label.onTapGesture(count: clickCount) { state.navigate(entry) }
            } else if entry.isImage {
                label.onTapGesture(count: clickCount) { handleImageClick(entry) }
            } else {
                label
            }
        }
        .sidePanelContextHighlight(rowID: "contents:\(entry.id)")
        .contextMenu {
            contextMenuItems(for: entry)
        }
    }

    /// 下段の1行の右クリックメニュー(ユーザー要望)。
    ///
    /// この一覧には「ディスク上に実在するもの(フォルダの本の中身、入れ子の書庫ファイル)」と
    /// 「書庫の中にしか存在しないもの(仮想フォルダ、書庫内の画像)」が混ざる。前者は
    /// そのままFinderで示せるが、後者はFinderからは見えないので、代わりに**本そのもの**を
    /// 示す(ユーザー要望どおりの挙動)。
    ///
    /// 画像の行は、本のページとして特定できたときだけページ用の共通メニュー
    /// (PageContextMenuItems)へ委ねる。こうすると「書庫内の画像には画像をエクスポートも
    /// 出す」という判断がページ一覧・ページモードとひとりでに揃う。
    @ViewBuilder
    private func contextMenuItems(for entry: BookInternalBrowsing.Entry) -> some View {
        if entry.isImage, let index = state.pageIndex(ofMatchKey: entry.matchKey, in: bookPages) {
            PageContextMenuItems(
                page: bookPages[index],
                bookSourceURL: bookSourceURL,
                onExport: onExportPage.map { export in { export(index) } },
                isBookmarked: bookmarkedPageIndices.contains(index),
                allowsBookmarking: allowsBookmarking,
                allowsRevealing: allowsRevealing,
                onToggleBookmark: { onToggleBookmark(index) }
            )
        } else if hasRevealTarget(entry) {
            Button("Show in Finder") {
                withRevealTarget(for: entry) { FinderReveal.reveal($0) }
            }
            .disabled(!allowsRevealing)
            // 環境設定「ファイルブラウザを有効にする」がOFFの間は出さない(RevealInFileBrowserAction.isFeatureEnabled)。
            if revealInFileBrowser.isFeatureEnabled {
                Button("Show in File Browser") {
                    let reveal = revealInFileBrowser
                    withRevealTarget(for: entry) { reveal($0) }
                }
                .disabled(!allowsRevealing)
            }
        }
    }

    /// ページとして特定できなかった行(仮想フォルダ、入れ子の書庫、レイアウトで除外された
    /// 画像など)を「Finderで開く」ときに指す実体があるか。
    ///
    /// 右クリックメニューの中身は行の body と一緒に組まれる(ページを送るたびに見えている行の数だけ)ので、ここではファイルに
    /// 触らない(2026-10-05 の効率の監査 C14。以前は除外したページの行ごとにメインで `fileExists` していた ―― ネットワーク上の
    /// フォルダの本では往復)。実体の確かめは押したとき(`withRevealTarget`)。本そのものを示せないとき(本の場所が無い)も、
    /// 確かめは押したときに回す(2026-10-11 の規約監査。以前はここだけメインで `fileExists` していた)。見つからなければ鳴らす。
    private func hasRevealTarget(_ entry: BookInternalBrowsing.Entry) -> Bool {
        switch entry.navigateTarget {
        case .realFolder, .archiveFileOnDisk, .documentFileOnDisk:
            return true
        case .archiveVirtualFolder, .nestedArchiveEntry, .documentEntry:
            return bookSourceURL != nil
        case nil:
            if bookSourceURL != nil { return true }
            return entry.matchKey.hasPrefix("/")
        }
    }

    /// 「Finderで開く」ときに指す実体を求めて `body` へ渡す(`hasRevealTarget` が true の行だけ)。
    private func withRevealTarget(for entry: BookInternalBrowsing.Entry, _ body: @escaping @MainActor (URL) -> Void) {
        switch entry.navigateTarget {
        case .realFolder(let url), .archiveFileOnDisk(let url), .documentFileOnDisk(let url):
            // ディスク上に実在するフォルダ/書庫/PDF/EPUBファイル。そのまま示せる。
            body(url)
        case .archiveVirtualFolder, .nestedArchiveEntry, .documentEntry:
            // 書庫の中にしか存在しない。本そのものを示す。
            if let bookSourceURL { body(bookSourceURL) }
        case nil:
            // 画像(またはその他のファイル)。フォルダの本ではmatchKeyが絶対パスそのもの
            // (BookInternalBrowsing.folderEntries/imageFileEntries参照)なので、それが実在
            // すればその実体を示す。書庫の中の画像ならパスではないので本そのものを示す。
            // 実在の確かめはメインの外で(FileIO。CLAUDE.md の約束)。
            let fallback = bookSourceURL
            guard entry.matchKey.hasPrefix("/") else {
                if let fallback { body(fallback) }
                return
            }
            let path = entry.matchKey
            Task { @MainActor in
                // 在るかと向きを FileIO の上で一緒に求め、URL はパスから作るだけ(`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する。2026-10-11 の規約監査)。
                let found = await FileIO.perform { () -> Bool? in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) ? isDirectory.boolValue : nil
                }
                if let isDirectory = found {
                    body(URL(filePath: path, directoryHint: isDirectory ? .isDirectory : .notDirectory))
                } else if let fallback {
                    body(fallback)
                } else {
                    // 示すものが無い(押したときには消えていた)。黙らない(CLAUDE.md「断る・失敗する入口は知らせる」)。
                    UserFeedback.beep()
                }
            }
        }
    }

    private func icon(for entry: BookInternalBrowsing.Entry) -> String {
        if entry.isImage { return "photo" }
        switch entry.navigateTarget {
        case .realFolder, .archiveVirtualFolder:
            return "folder"
        case .archiveFileOnDisk, .nestedArchiveEntry:
            return "doc.zipper"
        case .documentFileOnDisk(let url):
            return sidePanelFileIconName(fileName: url.lastPathComponent)
        case .documentEntry(let entryPath):
            return sidePanelFileIconName(fileName: (entryPath as NSString).lastPathComponent)
        case nil:
            return "doc"
        }
    }

    private func handleImageClick(_ entry: BookInternalBrowsing.Entry) {
        // 入れ子の書庫は裏で書き出してから開く(BookContentsBrowserState.resolveImageClick)。待つ間に別の本が頼まれていたら開かない
        // (後から頼んだ方が勝つ。AppState.OpenIntent)。意図は書き出しを始めたと分かってから取る(ページへ飛ぶだけのクリックで、
        // 待っているほかの入口を降ろさない)。
        let pendingIntent = PendingOpenIntent()
        let state = state
        let onOpen = onOpen
        let result = state.resolveImageClick(on: entry, bookPages: bookPages) { [weak owner = openIntentOwner] url in
            guard let intent = pendingIntent.intent, owner?.isStillWanted(intent) == true else { return }
            // 一時コピーの寿命は開く側(AppState)へ移す(下の .openAsNewBook と同じ)。
            state.handOffTemporaryFile(url)
            onOpen(url)
        }
        switch result {
        case .jumpToPage(let index):
            // 一覧の中のクリックで移ったときは、押した行を手元から動かさない(ページモードと同じ。2026-11-29 のレビュー)。強調の
            // 変化はビューアを回って後から届くので、少しの間だけ効かせる。
            clickRevealUntil = Date().addingTimeInterval(0.5)
            onJumpToPage(index)
        case .materializingNewBook:
            pendingIntent.intent = openIntentOwner?.beginOpenIntent()
        case .openAsNewBook(let url):
            // 入れ子の書庫を書き出した一時コピーなら、寿命は開く側(AppState)へ移す。この状態は本が替わった直後に解放されるので、
            // 持ったままだと開いたばかりの本のファイルを消す(2026-10-04 の監査 SP-4、実測: ページが真っ黒になった)。
            state.handOffTemporaryFile(url)
            onOpen(url)
        case .excludedPage:
            // 除外したページには行き先が無い(どの階層でも同じ。BookContentsBrowserState.resolveImageClick のコメント)。
            UserFeedback.beep()
        case .unavailable:
            break
        }
    }
}

// MARK: - モード切替スイッチ

/// パネル最上部の表示モード切替スイッチ(ユーザー要望)。ポップアップメニューやセグメント
/// コントロールではなく、モードの数だけボタンを横に並べて「ワンクリックで直接そのモードへ
/// 切り替わる」形にしている。ボタンはクリックしやすいよう、SidePanelNavButton(28pt高)より
/// さらに一回り大きい30pt高+パネル幅を等分した幅を取る。
///
/// 表示はアイコンのみで、モード名はカーソルを合わせたときのツールチップで示す(ユーザー要望)。
/// 以前はパネル幅に余裕があればアイコン+モード名、狭ければアイコンのみ、と自動で切り替えて
/// いたが、幅やモード数によって見た目が変わるより、常に同じ並び・同じ大きさのアイコンが
/// 並んでいる方が分かりやすいとの判断による。
private struct SidePanelModeSwitcher: View {
    @Binding var mode: SidePanelMode
    /// ウェルカム画面へ戻るボタン(左端)。nilなら無効(本を開いていない)。
    let onReturnToWelcome: (() -> Void)?

    private static let spacing: CGFloat = 6
    private static let buttonHeight: CGFloat = 30

    var body: some View {
        HStack(spacing: Self.spacing) {
            // ウェルカム画面へ戻る(改善要望5)。モードボタンと同じ高さ・同じ地にして
            // 並びの流れは揃えつつ、**幅はモードボタンの等分に加えず高さと同じ30pt固定**に
            // する ―― モードの選択肢ではないので、押しても選択状態にはならない。
            // 区切りのDividerを挟んで「ここから右がモードの切り替え」と読めるようにする。
            Button {
                onReturnToWelcome?()
            } label: {
                Image(systemName: "books.vertical")
                    .font(.system(size: 15, weight: .medium))
                    // 地が7%しかなく実質パネルの上に直接アイコンが乗っているのと同じなので、
                    // 未選択のモードボタンと同じく輪郭を掛ける。
                    .panelOutlinedContent()
                    .frame(width: Self.buttonHeight, height: Self.buttonHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(onReturnToWelcome == nil)
            .help("Return to Home")

            Divider()
                .frame(height: Self.buttonHeight)

            ForEach(SidePanelMode.allCases) { candidate in
                // 既に選ばれているモードをもう一度押した場合も、同じ値の代入になるだけで
                // 実害は無い(意味の無い再描画を避けたい場合だけガードする価値があるが、
                // ここは押下頻度が低くコストも小さいためガードしない)。
                PanelModeIconButton(
                    systemImage: candidate.systemImage, isSelected: candidate == mode, help: candidate.titleKey,
                    height: Self.buttonHeight
                ) { mode = candidate }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }
}

/// モードを切り替えるアイコンのボタン 1 つ(サイドパネルのモード切替と、ホームのインスペクタの「情報 / リソース」で共通。
/// 2026-10-11、利用者の指示: 同じ機能なのに見た目・表記が違うと混乱する ―― インスペクタのリソースはサイドパネルのリソースと
/// 同じアイコン・同じ形にする)。名前はツールチップで出す。
struct PanelModeIconButton: View {
    let systemImage: String
    let isSelected: Bool
    let help: LocalizedStringKey
    var height: CGFloat = 30
    let action: () -> Void

    /// 選択中のモードの地の色(ウインドウが後ろなら灰色。`SelectionEmphasis`)。
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                // アイコンだけになったぶん、以前(13pt)より一回り大きくして
                // 何のモードか判別しやすくする。
                .font(.system(size: 15, weight: .medium))
                // 未選択のボタンは地が7%しかなく、実質パネルの上に直接アイコンが
                // 乗っているのと同じなので輪郭を掛ける。選択中は不透明な地(アクセント色 /
                // 後ろでは灰色)があるため掛けない(掛けると縁だけ浮いて見える)。
                .panelOutlinedContent(isEnabled: !isSelected)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? SelectionEmphasis.fill(isActive: appearsActive) : Color.primary.opacity(0.07))
                )
                // 重ね色をアクセントカラーに近い色にすると、選択中の地がパネルへ溶けて
                // どれが選ばれているか分からなくなる。縁取って区別を残す
                // (panelOutlinedAccentのコメント参照)。
                .panelOutlinedAccent(
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous),
                    isEnabled: isSelected
                )
                .foregroundStyle(isSelected ? SelectionEmphasis.foreground(isActive: appearsActive) : Color.primary)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(help))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - ブックマークモード下段(ブックマーク一覧)

/// ブックマークモードの下段。今開いている本のブックマークを一覧表示し、上部に「今のページを
/// ブックマークに追加」「ブックマークの編集ウインドウを開く」の2ボタンを置く(ユーザー要望)。
/// 一覧はメニューバーの「ブックマーク一覧」と同じ内容(AppState.currentBookmarks)で、
/// 今表示中のページに対応する行をハイライトする。
private struct SidePanelBookmarksSectionView: View {
    @EnvironmentObject private var preferences: AppPreferences
    var bookmarks: [BookmarkValue]
    var currentPageIndex: Int
    /// 見開きで2ページとも表示しているときの相方ページ(AppState.currentPartnerPageIndex)。
    /// 相方のページに付いているブックマークも「今表示中」として印を付ける(ユーザー報告:
    /// 2枚表示しているのに印が1枚にしか付かないのは違和感がある)。
    var partnerPageIndex: Int?
    var hasBook: Bool
    /// falseなら追加・編集ボタンを無効にする(SidePanelView.allowsLibraryEditing参照)。
    var allowsEditing: Bool
    var onAdd: () -> Void
    var onEdit: () -> Void
    var onJump: (BookmarkValue) -> Void
    /// 行の右クリックからのリネーム・削除(SidePanelView.onRenameBookmark / onDeleteBookmark)。
    var onRename: (BookmarkValue) -> Void
    var onDelete: (BookmarkValue) -> Void

    /// 「+」で足せるページが残っているか。押したときの動き(`ViewerView.addCurrentPageBookmark`)と同じ式
    /// (`SpreadBookmarkTargetBehavior.canAddBookmark`)―― 「毎回尋ねる」で相方を表示中なら両ページとも登録済みのときだけ淡色、
    /// それ以外は起点のページにあれば淡色(2026-10-04 のレビュー R5-1。以前は常に起点のページだけを見た)。
    private var canAddBookmark: Bool {
        preferences.spreadBookmarkTargetBehavior.canAddBookmark(
            start: currentPageIndex, partner: partnerPageIndex, bookmarkedPages: Set(bookmarks.map(\.pageIndex))
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // 足す相手に既にあるときも淡色(2026-10-04 の監査 SP-5。以前は押せて、`addBookmark()` の重複の guard で黙って戻った)。
                // 足す相手は「見開きでブックマークを追加するとき」で決まる(canAddBookmark。レビュー R5-1)―― 編集メニューの文言
                // (起点か相方のどちらかにあれば「削除」。AppState.isCurrentSpreadBookmarked)とは別の判定。
                SidePanelNavButton(
                    systemName: "plus",
                    isDisabled: !hasBook || !allowsEditing || !canAddBookmark,
                    help: "Add This Page to Bookmarks"
                ) {
                    onAdd()
                }
                SidePanelNavButton(systemName: "pencil", isDisabled: !allowsEditing, help: "Edit Bookmarks…") {
                    onEdit()
                }
                Spacer(minLength: 0)
            }
            .padding(10)

            Text("Bookmarks")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .panelOutlinedContent()
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            if bookmarks.isEmpty {
                SidePanelEmptyMessage(textKey: "(No Bookmarks)")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(bookmarks, id: \.id) { bookmark in
                            row(for: bookmark)
                        }
                    }
                }
                // folderSection/BookContentsSectionViewの同名の.focusable(false)と同じ理由。
                .focusable(false)
            }
        }
    }

    private func row(for bookmark: BookmarkValue) -> some View {
        let isCurrent = bookmark.pageIndex == currentPageIndex
            || bookmark.pageIndex == partnerPageIndex
        return HStack(spacing: 8) {
            Image(systemName: isCurrent ? "bookmark.fill" : "bookmark")
                .frame(width: 16)
                .selectionEmphasisForeground(isCurrent, otherwise: .secondary)
            Text(bookmark.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            // ページ番号は1始まりで表示する(メニューバーの「ブックマーク一覧」と同じ)。
            Text("\(bookmark.pageIndex + 1)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .panelOutlinedContent()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .background { if isCurrent { SelectionEmphasisHighlight(shape: Rectangle()) } }
        // 今のページの行の強調も、重ね色がアクセントカラーに近いと面に溶ける(フォルダ行と同じ。2026-10-04 の監査 SP-11 ――
        // 面をアクセント色 100% にした実測で、フォルダ行には縁が出てこの行には出ず、どれが今か分からなかった)。
        .panelOutlinedAccent(in: Rectangle(), isEnabled: isCurrent)
        .help(bookmark.name)
        // ページへのジャンプも「開く」に準じる操作のため、環境設定に従う。
        .onTapGesture(count: preferences.sidePanelUsesDoubleClick ? 2 : 1) { onJump(bookmark) }
        // ユーザー要望: 無理のない範囲でコンテキストメニューを足す。
        // このモードの一覧は「今開いている本」のブックマークなので、行ごとに別の本を
        // Finderで示す、という状況は生じない。
        //
        // 名前の変更・削除もここから直接行える(ユーザーの指示。当初は編集系を編集ウインドウの担当にしていた ―― 幅の狭い
        // パネルの行の右クリックに置くと、掴み損ねたドラッグの直後などに誤って選ぶ危険が増えるため)。**削除に確認ダイアログは
        // 挟まない** ―― 「ブックマーク・レイアウトの編集」ウインドウのゴミ箱ボタンが確認なしで消す作りなので、同じものを別の
        // 場所から消したときに見え方が変わらないよう揃えてある(取り消しは ⌘Z。DataUndoStack)。
        .sidePanelContextHighlight(rowID: "bookmark:\(bookmark.id)")
        .contextMenu {
            Button("Go to This Page") { onJump(bookmark) }
            Button("Edit Bookmarks…") { onEdit() }
                .disabled(!allowsEditing)
            Divider()
            Button("Rename…") { onRename(bookmark) }
                .disabled(!allowsEditing)
            Button("Delete Bookmark", role: .destructive) { onDelete(bookmark) }
                .disabled(!allowsEditing)
        }
    }
}

// MARK: - 履歴モード

/// 履歴モード。最近開いた本(RecentFilesStore)を新しい順に一覧表示する。上下2段には分けず、
/// パネルの全高を1つの一覧に使う(履歴と対になる自然な相方が無いため)。
///
/// 従来この一覧はウェルカム画面(本を開いていないときだけ見える)とファイルメニューの
/// 「Open Recent」からしか辿れなかった。本を読んでいる最中でも一覧として見られるように
/// するのがこのモードの目的(ユーザー要望)。保持件数は環境設定「一般」タブの
/// 「履歴の保存件数」で変更できる(既定30件)。
private struct SidePanelHistorySectionView: View {
    /// 削除を取り消せるようにする積み場所(DataUndoStack。2026-09-27、監査 34)。
    @Environment(\.dataUndoStack) private var dataUndo
    @EnvironmentObject private var preferences: AppPreferences
    /// 開く前の確かめを待つ間に、この窓で別の本が頼まれたかを見る(開く意図 `AppState.OpenIntent`。`resolve(_:replacesBook:then:)`)。
    @EnvironmentObject private var appState: AppState
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    @ObservedObject var recentFiles: RecentFilesStore
    var currentBookPath: String?
    /// 行の「開く」(SidePanelView.onOpenFromHistory)。待ち始めたときの開く意図を添える(この窓の本を置き換えないなら nil)。
    var onOpen: (URL, AppState.OpenIntent?) -> Void
    /// 行の右クリックから、新しいウインドウ/タブで開く(SidePanelView.onOpenInNewWindow)。
    var onOpenInNewWindow: (URL, BookOpenDestination) -> Void
    /// 開けなかった理由の知らせ(SidePanelView.onHistoryOpenFailure)。
    var onOpenFailure: (String) -> Void

    @State private var filterText = ""

    private var filteredEntries: [RecentFilesStore.Entry] {
        let trimmed = filterText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return recentFiles.entries }
        return recentFiles.entries.filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 履歴をすべて消去するボタン(ユーザー要望)。他のモードの上部ボタン列
            // (ブラウザモードの戻る/進む、ブックマークモードの＋/鉛筆)と同じ位置・同じ
            // 見た目に揃えてある。履歴が無いときはグレーアウトする。
            HStack(spacing: 6) {
                SidePanelNavButton(
                    systemName: "trash",
                    isDisabled: recentFiles.entries.isEmpty,
                    help: "Clear History"
                ) {
                    // 確かめずに消す(Finder の「最近使った項目」の「メニューを消去」・メニューバーの同じ項目と同じ。2026-10-24)。
                    // ⌘Z で戻せる(DataUndoStack)。
                    DataUndoStack.removeAllHistory(in: recentFiles, recordingOn: dataUndo)
                }
                Spacer(minLength: 0)
            }
            .padding(10)

            // 他のモードのセクションと同じ位置・同じ書式の見出し。件数を添えて、環境設定で
            // 増やした保存件数がどこまで溜まっているか分かるようにする。
            HStack(spacing: 6) {
                Text("History")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(recentFiles.entries.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .panelOutlinedContent()
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            SidePanelSearchField(text: $filterText)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)

            Divider()

            let entries = filteredEntries
            if recentFiles.entries.isEmpty {
                SidePanelEmptyMessage(textKey: "(No Recent Files)")
            } else if entries.isEmpty {
                SidePanelEmptyMessage(textKey: "(No Matches)")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { entry in
                            row(for: entry)
                        }
                    }
                }
                // folderSection/BookContentsSectionViewの同名の.focusable(false)と同じ理由。
                .focusable(false)
            }
        }
    }

    /// 開く直前の解決。開けなければ理由を知らせる(2026-10-04 の監査 SP-7。RecentFilesStore.resolveForOpening)。解決は
    /// メインの外なので、開けたら `body` を呼ぶ(監査 §2-4)。
    ///
    /// この窓の本を置き換える開き方(`replacesBook`)なら、待ち始めるここで開く意図を進め、待つ間にこの窓で別の本が頼まれていたら
    /// 開かない(後から頼んだ方が勝つ。AppState.OpenIntent、2026-10-04 のレビューの R6-1)。新しいタブ・ウインドウへ開くときは
    /// この窓の本と競わないので、意図を進めず照合もしない(以前は照合して、待つ間にこの窓で本を開くと新しいタブの頼みまで消えた)。
    private func resolve(
        _ entry: RecentFilesStore.Entry, replacesBook: Bool,
        then body: @escaping @MainActor (URL, AppState.OpenIntent?) -> Void
    ) {
        let appState = appState
        let intent = replacesBook ? appState.beginOpenIntent() : nil
        // 確かめの間は窓の札を出す(2026-10-06 の応答性の点検 R2-3。以前は最長 45 秒、何も出なかった)。札の「中止」で打ち切られたら
        // 新しいタブ・ウインドウへ開くものも結果を捨てる。
        let wait = appState.beginOpenWait(intent: intent)
        let task = recentFiles.resolveForOpening(
            entry, locale: preferences.effectiveLocale, report: onOpenFailure,
            stillWanted: { [weak appState] in
                // 窓が閉じた(appState が無い)ときは、新しいタブ・ウインドウへ開く頼みを捨てない(以前と同じ)。
                if appState?.isOpenWaitCancelled(wait) == true { return false }
                guard let intent else { return true }
                return appState?.isStillWanted(intent) == true
            },
            then: { url in body(url, intent) }
        )
        Task { @MainActor [weak appState] in
            await task.value
            appState?.endOpenWait(wait)
        }
    }

    private func row(for entry: RecentFilesStore.Entry) -> some View {
        // 今開いている本(MangaBook.id = パス)と同じ行を強調する。ハイライト判定を
        // URL同士の==ではなくパス文字列で行う理由は、SidePanelView.folderRowと同じ
        // (セキュリティスコープ付きブックマーク由来のURLは、パスが同じでも==が一致しない
        // ことがある)。
        // entry.path/isDirectoryはキャッシュ済みの情報で、参照してもファイルアクセスは
        // 発生しない(RecentFilesStoreの型コメント参照)。
        let isCurrent = entry.path == currentBookPath
        return HStack(spacing: 8) {
            Image(
                systemName: entry.isDirectory
                    ? "folder"
                    : sidePanelFileIconName(fileName: entry.displayURL.lastPathComponent)
            )
            .frame(width: 16)
            .selectionEmphasisForeground(isCurrent, otherwise: .secondary)
            Text(entry.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .panelOutlinedContent()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .background { if isCurrent { SelectionEmphasisHighlight(shape: Rectangle()) } }
        // 今の本の行の強調も、重ね色がアクセントカラーに近いと面に溶ける(フォルダ行と同じ。監査 SP-11)。
        .panelOutlinedAccent(in: Rectangle(), isEnabled: isCurrent)
        // パスまで見せることで、同名の本が複数ある場合に見分けられるようにする。
        .help(entry.path)
        // 開く直前に初めてブックマークを解決する(消えた本は履歴から取り除かれ、開けない理由は知らせる ―― resolve(_:))。
        .onTapGesture(count: preferences.sidePanelUsesDoubleClick ? 2 : 1) {
            resolve(entry, replacesBook: appState.historyOpenReplacesCurrentBook) { url, intent in onOpen(url, intent) }
        }
        .sidePanelContextHighlight(rowID: "history:\(entry.id)")
        .contextMenu {
            // 「開く」も「新規◯◯で開く」も、選ばれた時点で初めてブックマークを解決する
            // (消えた本は履歴から取り除かれ、何も開かずに理由を知らせる)。行を描くたびに解決すると
            // 一覧全体でディスクを触ることになるため、必ずクロージャの中で行うこと。
            BookOpenContextMenuItems(
                onOpen: {
                    resolve(entry, replacesBook: appState.historyOpenReplacesCurrentBook) { url, intent in onOpen(url, intent) }
                },
                onOpenIn: { destination in
                    resolve(entry, replacesBook: false) { url, _ in onOpenInNewWindow(url, destination) }
                }
            )
            Divider()
            // entry.displayURLはセキュリティスコープの付いていない表示専用のURLなので、
            // フォルダかどうかを**キャッシュ済みの値から渡す**。渡さないとFinderReveal側の
            // 存在確認がサンドボックスに阻まれて失敗し、何も起きない
            // (FinderReveal.reveal(_:isDirectory:)のコメント参照)。
            // Finderへ場所を見せるよう頼むこと自体には、このアプリのアクセス権は要らない。
            Button("Show in Finder") {
                FinderReveal.reveal(entry.displayURL, isDirectory: entry.isDirectory)
            }
            // 同じ理由でフォルダかどうかはキャッシュ済みの値を渡す。一覧を読むのはファイルブラウザ側で、
            // そのフォルダに許可が無ければ「アクセスを許可…」が出る。
            // 環境設定「ファイルブラウザを有効にする」がOFFの間は出さない(RevealInFileBrowserAction.isFeatureEnabled)。
            if revealInFileBrowser.isFeatureEnabled {
                Button("Show in File Browser") {
                    revealInFileBrowser(entry.displayURL, isDirectory: entry.isDirectory)
                }
            }

            Divider()

            // ユーザー要望: 「履歴をすべて消去」しかなく、見られたくない1件だけを
            // 消すことができなかった。消えるのは履歴の項目だけで、ファイルの実体には
            // 触れない(文言でもそれを明示する)。
            //
            // 「すべて消去」と違って確認のアラートは挟まない。対象が1件だけで、消えたことが
            // 一覧からすぐ分かり、もう一度開けば履歴に戻る(record(url:))ため。
            Button("Remove from History", role: .destructive) {
                DataUndoStack.removeHistory([entry], in: recentFiles, recordingOn: dataUndo)
            }
        }
    }
}

// MARK: - ページモード(ページ一覧)

/// ページモード。今開いている本の全ページを、ページ番号+サムネイル+ファイル名の縦一列で
/// 表示する(ユーザー要望による並び順。左から番号・サムネイル・ファイル名)。
///
/// レイアウト機能で除外(.excluded)したページはここには現れない。ここで表示している
/// `pages`はAppState.currentBookPages、すなわちViewerViewModelが除外・並べ替えを適用した
/// あとのbook.pagesが同期されたものであり、除外の解除/追加にもそのまま追従する
/// (ViewerViewModel.applyLayoutData / ViewerView.swiftの.onChange(of: viewModel.book.pages)参照)。
///
/// 既存の「ページ一覧」(ThumbnailGridView、tキー)は5列のオーバーレイパネルで、ページへ
/// ジャンプすると閉じる作りになっている。こちらは読みながら出しっぱなしにできる常設の
/// 一覧として、細い1列に絞り、現在ページへ自動スクロールする(ユーザー要望)。
///
/// サムネイルの取得はAppState経由の橋渡し(loadThumbnail)で行う。実体はThumbnailGridViewと
/// 同じPageLoaderの軽量サムネイルキャッシュのため、両方を使ってもデコードが二重になることは無い。
private struct SidePanelPagesSectionView: View {
    var pages: [PageRef]
    /// 本そのものの場所(右クリックの「Finderで開く」用。PageContextMenuItems参照)。
    var bookSourceURL: URL?
    var currentPageIndex: Int
    /// 見開きで2ページとも表示しているときの相方ページ(currentPageIndex + 1)。単ページ表示や、
    /// 見開きでも実際には1枚しか出ていない場合はnil(AppState.currentPartnerPageIndex参照)。
    /// 画面に出ている2ページは、どちらの行も同じようにハイライトする(ユーザー報告: 見開きで
    /// 2枚表示しているのに一覧のハイライトが1行だけなのは違和感がある)。
    var partnerPageIndex: Int?
    /// ブックマークが付いているページ番号(0始まり)。一覧の行にしおりアイコンで示すほか、
    /// 右クリックメニューの文言(追加/削除)の判定にも使う。
    var bookmarkedPageIndices: Set<Int>
    /// falseならブックマークの項目をグレーアウトする(SidePanelView.allowsLibraryEditing参照)。
    var allowsBookmarking: Bool
    /// falseなら「Finder で表示」「ファイルブラウザで表示」をグレーアウトする(SidePanelView.bookLacksBrowsableLocation参照)。
    var allowsRevealing: Bool
    var thumbnailGeneration: Int
    var loadThumbnail: ((Int) async -> CGImage?)?
    /// ホバー時の拡大プレビュー用(フル解像度)。
    var loadPageImage: ((Int) async -> CGImage?)?
    /// 拡大プレビューをパネルのどちら側へ出すか(SidePanelPageCell.previewArrowEdge参照)。
    var previewArrowEdge: Edge
    var onJumpToPage: (Int) -> Void
    /// 右クリックの「画像をエクスポート」(SidePanelView.onExportPage参照)。
    var onExportPage: ((Int) -> Void)?
    /// 右クリックの「このページをブックマークに追加/削除」(SidePanelView.onToggleBookmarkAtPage参照)。
    var onToggleBookmark: (Int) -> Void

    /// 各行が@Stateに保持したサムネイル・プレビューの合計量の帳簿。LazyVStackは画面外へ
    /// 出た行の保持物を解放しないため、この一覧を長い本で流したり読み進めたり(自動スクロールで
    /// 通過した行も生成される)するだけで、訪れた行の数だけ画像が積み上がる。予算(128MB)を
    /// 超えたら一覧を`.id(epoch)`で作り直してまとめて解放する(仕組みと実測の詳細は
    /// LazyCellImageBudgetの型コメント参照)。ScrollViewは残るのでスクロール位置は保たれる。
    var cellImageBudget = LazyCellImageBudget.ViewState(byteBudget: 128 * 1024 * 1024, memoryUsageRole: .sidePanelPageCells)

    /// 帳簿の下限セル数。行の高さは固定(サムネイル72pt+間隔)なので、現実的な最大サイズの
    /// ディスプレイでも画面内は30行に届かない。その3倍強を固定値で持てば、作り直し直後の
    /// 画面内ぶんの読み直しだけで再び予算へ達するループは起きない。
    private static let budgetMinimumCellCount = 120

    /// 一覧の縦の余白と行間。現在ページの行がどこにあるかを実測値から割り出す
    /// (revealCurrentPageIfNeeded)ときに使うため、レイアウトへ直接書かずここから配る。
    static let listVerticalPadding: CGFloat = 6
    static let rowSpacing: CGFloat = 6

    /// 一覧のスクロール位置と、現在ページの行が見えているかどうかの判定
    /// (PanelListScrollTracker。3つの一覧で共有している部品。理由はそちらのコメント参照)。
    @State private var scrollPosition = ScrollPosition()
    @State private var scrollTracker = PanelListScrollTracker(
        verticalPadding: SidePanelPagesSectionView.listVerticalPadding,
        rowSpacing: SidePanelPagesSectionView.rowSpacing
    )
    /// 一覧の中のクリックでページへ移った直後(この時刻まで)。その間の「今のページを見せる」は、見えていれば動かさない。
    @State private var clickRevealUntil: Date?
    #if DEBUG
    /// 制御口の操作の中身(DebugScrollProbes.registerAction)。この一覧と一緒に消える。
    @State private var debugActions = DebugActionHolder()
    #endif
    /// 寸法を測る前に頼まれた「今のページを見せる」の見せ方(次の実測でやり直す)。
    @State private var pendingRevealMode: PanelListScrollTracker.RevealMode?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Pages")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !pages.isEmpty {
                    // 「現在ページ / 総ページ数」。プログレスバーを隠しているときでも、
                    // 今どのあたりを読んでいるか分かるようにする。
                    Text("\(currentPageIndex + 1) / \(pages.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .panelOutlinedContent()
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider()

            if pages.isEmpty || loadThumbnail == nil {
                SidePanelEmptyMessage(textKey: "(No Book Open)")
            } else {
                ScrollView {
                    LazyVStack(spacing: Self.rowSpacing) {
                        ForEach(pages.indices, id: \.self) { index in
                            SidePanelPageCell(
                                index: index,
                                location: pages[index].location(inBookAt: bookSourceURL),
                                pageNumberWidth: pageNumberWidth,
                                isCurrent: index == currentPageIndex || index == partnerPageIndex,
                                isBookmarked: bookmarkedPageIndices.contains(index),
                                thumbnailGeneration: thumbnailGeneration,
                                loadThumbnail: loadThumbnail,
                                loadPageImage: loadPageImage,
                                previewArrowEdge: previewArrowEdge,
                                onTap: {
                                    // 一覧の中のクリックで移ったときは、押した行を手元から動かさない(見えていれば中央へ寄せない。
                                    // 2026-11-29 のレビュー: 中央に保つと、押した行が滑っていき、続けて押す・拡大プレビューを
                                    // 出すと別の行に当たった)。見開きの相方の変化も続けて届くので、少しの間だけ効かせる。
                                    clickRevealUntil = Date().addingTimeInterval(0.5)
                                    onJumpToPage(index)
                                },
                                onRetainedImage: { image in
                                    cellImageBudget.note(
                                        retaining: image,
                                        minimumCellCount: Self.budgetMinimumCellCount
                                    )
                                }
                            )
                            .id(index)
                            .sidePanelContextHighlight(rowID: "page:\(index)")
                            // 右クリックの内容はページ一覧パネル・本の中身ブラウザと
                            // 完全に同じ(ユーザー要望。PageContextMenuItems参照)。
                            .contextMenu {
                                PageContextMenuItems(
                                    page: pages[index],
                                    bookSourceURL: bookSourceURL,
                                    onExport: onExportPage.map { export in { export(index) } },
                                    isBookmarked: bookmarkedPageIndices.contains(index),
                                    allowsBookmarking: allowsBookmarking,
                                    allowsRevealing: allowsRevealing,
                                    onToggleBookmark: { onToggleBookmark(index) }
                                )
                            }
                        }
                    }
                    // 保持量が予算を超えたら一覧ごと作り直して、画面外の行が抱えた
                    // サムネイル・プレビューをまとめて解放する(cellImageBudgetのコメント参照)。
                    .id(cellImageBudget.epoch)
                    .padding(.vertical, Self.listVerticalPadding)
                }
                .scrollPosition($scrollPosition)
                // 一覧の寸法とスクロール量を実測して控える。現在ページの行が本当に見えて
                // いるのかを、推測ではなくこの値から判断する(revealCurrentPageIfNeeded)。
                .onScrollGeometryChange(for: PanelListScrollTracker.Metrics.self) { geometry in
                    PanelListScrollTracker.Metrics(
                        offsetY: geometry.contentOffset.y,
                        visibleRect: geometry.visibleRect,
                        contentHeight: geometry.contentSize.height
                    )
                } action: { _, newValue in
                    // 寸法が分かる前に来ていた指示(本を開いた直後など)は、ここで実行する。
                    if scrollTracker.update(newValue, rowCount: pages.count) {
                        revealCurrentPageIfNeeded(animated: false, mode: pendingRevealMode)
                    }
                }
                .focusable(false)
                // 現在ページの行が画面から外れていたら、見える位置まで一覧をスクロールする
                // (サイドパネル上段のフォルダブラウザ・下段の本の中身ブラウザと同じ考え方)。
                // ・.onAppear: 本を開いた/切り替えた直後と、「サイドパネルを隠す」がONのときに
                //   カーソルを端へ寄せてパネルが現れた瞬間。現在ページが見えている状態から
                //   始める(アニメーションはさせない。パネルのスライドインと同時に中身も
                //   動くと落ち着かないため)。
                // ・currentPageIndex: ページ送りでハイライト対象そのものが変わったとき。
                // ・pages: レイアウトの除外/ページ順補正で一覧の中身が変わったとき。同じ
                //   currentPageIndexでも行の位置が動くため、これも見る必要がある。
                // 出たとき(本を開いた・替えたときも、下の .id で作り直されてここを通る)も、ページ送りも、今のページを中央に保つ
                // (revealCurrentPageIfNeeded。2026-11-29、利用者の指示)。
                .onAppear {
                    revealCurrentPageIfNeeded(animated: false)
                    #if DEBUG
                    registerDebugProbe()
                    #endif
                }
                .onChange(of: currentPageIndex) { _, _ in
                    revealCurrentPageIfNeeded(animated: true)
                    #if DEBUG
                    registerDebugProbe()
                    #endif
                }
                .onChange(of: partnerPageIndex) { _, _ in revealCurrentPageIfNeeded(animated: true) }

                // 一覧の中身だけが変わった(除外・並べ替えの補正)ときは、見えていれば動かさない(手で送っていた一覧を今のページへ
                // 引き戻さない。2026-11-29 のレビュー)。
                .onChange(of: pages) { _, _ in revealCurrentPageIfNeeded(animated: true, mode: .centerIfHidden) }
                // 本を切り替えたら一覧そのものを作り直す。世代番号は本を開くたびに増える
                // (AppState.pageThumbnailGeneration)ので、同じ本を読んでいる間ここは変わらない。
                // 狙いは2つ: 切り替え時に走る自動スクロールの起点を.onAppearの1本にまとめること
                // (作り直さないとcurrentPageIndexとpagesの.onChangeが同時に発火する)と、
                // 前の本の行がLazyVStackに抱えたままのサムネイルをまとめて解放すること
                // (画面外の行は解放されない。LazyCellImageBudgetの型コメント参照)。
                // 【注意】作り直してもスクロール量(pt)は前の本のまま残る(macOS 26で実測)。
                // 先頭へ戻すのはあくまで上のrevealCurrentPageIfNeededの役目。
                .id(thumbnailGeneration)
            }
        }
    }

    #if DEBUG
    /// 制御口へ、今のページの行の見え方を答える(DebugScrollProbes。行は実測の寸法から割り出す)。
    private func registerDebugProbe() {
        let rows = [currentPageIndex]
        DebugScrollProbes.register("sidePanelPages") { [weak scrollTracker] in scrollTracker?.debugGeometry(highlightedRows: rows) }
        // 行のクリックと同じ処理(onTap)。
        let jump = onJumpToPage
        let clickUntil = $clickRevealUntil
        scrollTracker.debugScrollTo = { [position = $scrollPosition] y in position.wrappedValue.scrollTo(y: y) }
        DebugScrollProbes.registerAction("sidePanelPages.scrollTo", in: debugActions) { [weak scrollTracker] value in
            guard let y = value as? Double else { return }
            scrollTracker?.debugScroll(toY: CGFloat(y))
        }
        DebugScrollProbes.registerAction("sidePanelPages.click", in: debugActions) { value in
            guard let index = value as? Int else { return }
            clickUntil.wrappedValue = Date().addingTimeInterval(0.5)
            jump(index)
        }
    }
    #endif

    /// 先頭列のページ番号に割り当てる幅。総ページ数の桁数から見積もり、全行で同じ幅に固定する
    /// (行ごとに桁数が変わると、右隣のサムネイル・ファイル名の左端が揃わずガタつくため)。
    /// 数字は等幅(.monospacedDigit)で描画するので、1桁あたりの見込み幅×桁数で足りる。
    private var pageNumberWidth: CGFloat {
        let digits = max(2, String(pages.count).count)
        return CGFloat(digits) * 8 + 2
    }

    /// 現在ページ(見開きで2ページとも表示中なら、その相方も)の行を、一覧の**縦の中央に保つ**(届く所まで。出たとき・本を替えたとき・
    /// ページ送り。2026-11-29、利用者の指示 ―― 以前は見えていれば動かさず、外れたら最小限だったので、読み進めると今のページが一覧の
    /// 下端に張り付いていた。実機: 0.91 の位置で止まったまま一覧だけが送られた)。先頭・末尾の近くでは中央まで寄せられないので動かない。
    /// 位置の計算と、なぜproxy.scrollToを使わないのかはPanelListScrollTrackerを参照。
    ///
    /// - Parameter mode: 省けば中央に保つ(一覧の中のクリックで移った直後だけは「見えていなければ中央へ」)。
    private func revealCurrentPageIfNeeded(animated: Bool, mode requested: PanelListScrollTracker.RevealMode? = nil) {
        guard pages.indices.contains(currentPageIndex) else { return }
        let mode = requested ?? (clickRevealUntil.map { Date() < $0 } == true ? .centerIfHidden : .keepCentered)
        // 見開きで2ページとも表示しているときは、相方の行まで含めて見えるようにする
        // (ハイライトも2行に付くため。SidePanelPageCell.isCurrent参照)。
        let lastRow = partnerPageIndex.map { max(currentPageIndex, min($0, pages.count - 1)) }
            ?? currentPageIndex
        let target = scrollTracker.offsetToReveal(rows: currentPageIndex...lastRow, rowCount: pages.count, mode: mode)
        // 測る前なら、次の実測で同じ見せ方でやり直す。
        pendingRevealMode = scrollTracker.hasPendingReveal ? mode : nil
        guard let target else { return }
        if animated {
            withAnimation { scrollPosition.scrollTo(y: target) }
        } else {
            scrollPosition.scrollTo(y: target)
        }
        scrollTracker.noteScrolled(to: target)
    }
}

/// パネルの一覧(LazyVStack)で「対象の行が画面から外れていたら、見えるところまで最小限だけ
/// スクロールする」を実測ベースで行うための控えと計算。サイドパネルの3つの一覧 ―― 上段の
/// フォルダブラウザ・下段の本の中身ブラウザ・ページモード ―― で共有する。
///
/// 【なぜScrollViewReader(proxy.scrollTo)を使わないのか。macOS 26で実測して決めた】
/// 120行のLazyVStackで測った、proxy.scrollToのanchorごとの挙動:
///
/// - `anchor: .center`(3つの一覧がいずれも以前使っていた): 目的の行が現在の描画範囲から遠いと、
///   その行ではなく**コンテンツ全体の中央**へ飛ぶ。末尾まで読んだ状態から別の本へ切り替えると、
///   1ページ目ではなく53ページ目付近が表示され、ハイライトがどこにも無い状態になっていた
///   (ユーザー報告)。加えて、行が既に見えていてもページ送りのたびに中央へ寄せ直すため、
///   一覧が絶えず不要にスクロールしていた(これもユーザー報告)。
/// - `anchor: nil`(最小限のスクロール): ページ送りには具合が良いが、一覧の中身ごと
///   差し替わった直後(本の切り替え)は**まったく動かない**ことがある。
/// - `anchor: .top`: 遠い行へも確実に届くが、行が見えていてもそのたびに最上段へ跳ね上がる。
///
/// どれも「見えていなければ最小限だけ動かす」にはならないため、行の位置とスクロール量を
/// 自分で持ち、pt単位で指定する(ScrollPosition.scrollTo(y:))。**行の高さは一覧内で全行同じ**
/// なので、実測したコンテンツ全体の高さから正確に割り出せる(定数で持つと、行の作りを将来
/// 変えたときに静かにずれる)。
///
/// スクロール中は毎フレーム実測値が届くため、@Stateではなくこの参照型に控える
/// (@Stateに書くと、指を動かしている間じゅう一覧全体のbodyが評価され直す)。
@MainActor final class PanelListScrollTracker: PanelListScrollReporting {
    /// 一覧の寸法とスクロール量の実測値(.onScrollGeometryChangeが届ける)。
    struct Metrics: Equatable {
        var offsetY: CGFloat
        var visibleRect: CGRect
        var contentHeight: CGFloat
    }

    /// 一覧の上下の余白と行間(一覧ごとに違うため、生成時に受け取る)。
    private let verticalPadding: CGFloat
    private let rowSpacing: CGFloat

    init(verticalPadding: CGFloat = 0, rowSpacing: CGFloat = 0) {
        self.verticalPadding = verticalPadding
        self.rowSpacing = rowSpacing
    }

    private var metrics: Metrics?
    /// metricsを観測したときの行数。行数が変われば1行の高さの計算も変わるため、
    /// 古い高さのまま計算しないよう突き合わせる。
    private var rowCount = 0
    /// 寸法をまだ観測できていない時点で来た「この行を見せる」指示を覚えておく旗。
    private(set) var hasPendingReveal = false

    #if DEBUG
    /// 実機の検証(Debug の制御口)が一覧を動かすための、裏の NSScrollView(`ScrollViewAccessor` が入れる)。
    weak var scrollView: NSScrollView?
    /// グリッドの列の数(スマートライブラリのグリッドが入れる。制御口が枠の位置を割り出すため)。
    var columns = 1
    /// 制御口が読む、最後に測った寸法と、そのときの行数。
    var currentMetrics: Metrics? { metrics }
    var observedRowCount: Int { rowCount }

    /// 制御口へ返す寸法: 位置・見える高さ・行数・縦に見えきっている行の範囲と、`highlightedRows` の行の縦位置(0 = 上端、1 = 下端)。
    func debugGeometry(highlightedRows: [Int]) -> [String: Any] {
        guard let metrics, metrics.contentHeight > 0, rowCount > 0 else { return ["ready": false] }
        let pitch = (metrics.contentHeight - verticalPadding * 2 + rowSpacing) / CGFloat(rowCount)
        let rowHeight = pitch - rowSpacing
        let visible = metrics.visibleRect
        func top(_ row: Int) -> CGFloat { verticalPadding + pitch * CGFloat(row) }
        let fully = (0..<rowCount).filter { top($0) >= visible.minY - 0.5 && top($0) + rowHeight <= visible.maxY + 0.5 }
        return [
            "ready": true, "offsetY": metrics.offsetY, "visibleHeight": visible.height,
            "contentHeight": metrics.contentHeight, "rowCount": rowCount,
            "firstFullyVisible": fully.first ?? NSNull(), "lastFullyVisible": fully.last ?? NSNull(),
            "highlightedRows": highlightedRows,
            "highlightedPositions": highlightedRows.map { Double((top($0) + rowHeight / 2 - visible.minY) / max(visible.height, 1)) },
        ]
    }

    /// 一覧の `ScrollPosition` を動かす口(一覧が入れる)。クリップビューを直に動かすと、SwiftUI が次の更新で `ScrollPosition` の
    /// 位置へ戻すことがあったので、こちらを先に使う(2026-11-29 の実測)。
    var debugScrollTo: ((CGFloat) -> Void)?

    /// 制御口から一覧を `y` へ動かす。
    func debugScroll(toY y: CGFloat) {
        if let debugScrollTo { return debugScrollTo(y) }
        guard let scrollView else { return }
        let clip = scrollView.contentView
        let target = clip.constrainBoundsRect(NSRect(origin: CGPoint(x: clip.bounds.origin.x, y: y), size: clip.bounds.size)).origin
        clip.scroll(to: target)
        scrollView.reflectScrolledClipView(clip)
    }
    #endif

    /// `.onScrollGeometryChange`のactionから呼ぶ。控えを更新し、保留中の指示があればtrueを返す
    /// (呼び出し側はその場でスクロールをやり直す)。
    func update(_ metrics: Metrics, rowCount: Int, now: Date = Date()) -> Bool {
        // 頼んだスクロールの控えは、着いた・時間が過ぎた(行き先ちょうどで止まらなかった ―― SwiftUI の届く上限が控えと違う、アニメーションが
        // 途中で止まった)ら下ろす。残すと、その間の利用者のスクロールを見逃した(PR #4 のレビュー)。
        if let deadline = programmaticDeadline, now > deadline { clearProgrammatic() }
        // 動いたのが、こちらが頼んだスクロール(`noteScrolled` の行き先へ向かう途中・着いた)でなく、一覧の差し替え(行数が変わった)でも
        // 一覧・中身の大きさの変化(窓やパネルの大きさを変えて位置が収め直された)でもなければ、利用者が動かした(PR #4 のレビュー: 大きさの
        // 変化まで数えて、本の行を中央に保つのが黙って止まっていた)。
        if let previous = self.metrics, abs(metrics.offsetY - previous.offsetY) > 0.5 {
            let sameShape = self.rowCount == rowCount
                && abs(metrics.contentHeight - previous.contentHeight) < 0.5
                && abs(metrics.visibleRect.height - previous.visibleRect.height) < 0.5
            if let target = programmaticTarget {
                let from = programmaticFrom ?? previous.offsetY
                let wasBetween = (min(from, target) - 0.5...max(from, target) + 0.5).contains(metrics.offsetY)
                if !wasBetween, sameShape { userScrolled = true }
                if abs(metrics.offsetY - target) < 0.5 || !wasBetween { clearProgrammatic() }
            } else if sameShape {
                userScrolled = true
            }
        }
        self.metrics = metrics
        self.rowCount = rowCount
        return hasPendingReveal
    }

    private func clearProgrammatic() {
        programmaticTarget = nil
        programmaticFrom = nil
        programmaticDeadline = nil
    }

    /// こちらが頼んだスクロールの行き先(`noteScrolled`)。着くまでの動きは利用者の操作と見なさない。
    private var programmaticTarget: CGFloat?
    /// 頼んだスクロールを始めた位置(`noteScrolled` は控えの位置を行き先へ進めるので、向かう途中の実測と比べる起点を別に持つ)。
    private var programmaticFrom: CGFloat?
    /// 頼んだスクロールの控えを下ろす時刻(アニメーションが終わるのに足りる長さ)。
    private var programmaticDeadline: Date?
    private var userScrolled = false

    /// 前に聞いてから、利用者が一覧を動かしたか(聞いたら下ろす)。行数の変わった実測(一覧の差し替え)での動きは数えない。
    func consumeUserScroll() -> Bool {
        defer { userScrolled = false }
        return userScrolled
    }

    /// `rows`の行(見開きで2行にまたがるときは、その範囲)を見せるために必要なスクロール位置。
    /// 既に見えていて動かす必要が無ければnil。寸法をまだ観測していない/控えが古い場合も、
    /// 保留の旗を立ててnilを返す(次に実測値が届いた時点でやり直される)。
    ///
    /// - Parameter centered: 見えていなければ、最小限ではなく**縦の中央**へ寄せる(端では届く所まで)。移動の後に元いたフォルダ・束を
    ///   見せるとき(上へ・戻る)。最小限だと、下のほうにあった行が一覧の一番下に来ていた(2026-11-29、利用者の報告 ―― ファイル
    ///   ブラウザの `FileBrowserState.ScrollPlacement.centeredIfHidden` と同じ決まり)。
    /// - Parameter base: 今の位置の代わりに、この位置にいるとして測る(これから戻す位置。`scrollOffsetIfReady` で求めた値)。
    ///   動かす必要が無ければ nil(呼び出し側は `base` へ動かす)。
    /// - Parameter keepsCentered: 見えていても**いつも縦の中央へ**(届く所まで)。ページ送りで今のページを中央に保つ(2026-11-29、
    ///   利用者の指示「ハイライトが一覧の中央にきてからスクロールする」―― 先頭のうちは中央まで寄せられないので動かず、中央に来てから
    ///   一覧が動き、末尾では届く所で止まる。以前「ページ送りのたびに中央へ寄せ直して目障り」と言われたのは、`proxy.scrollTo(anchor:
    ///   .center)` が最初のページ送りから動いていたため(このコメントの上の経緯)で、届く所に収める計算ではそうならない)。
    func offsetToReveal(
        rows: ClosedRange<Int>, rowCount: Int, centered: Bool = false, keepsCentered: Bool = false,
        fromOffset base: CGFloat? = nil
    ) -> CGFloat? {
        guard let metrics, metrics.contentHeight > 0, rowCount > 0, self.rowCount == rowCount else {
            hasPendingReveal = true
            return nil
        }
        hasPendingReveal = false
        // 行の高さ+行間。余白は上下に1つずつ、行間は行数-1個ある。
        let pitch = (metrics.contentHeight - verticalPadding * 2 + rowSpacing) / CGFloat(rowCount)
        guard pitch > rowSpacing else { return nil }
        let rowHeight = pitch - rowSpacing
        let top = verticalPadding + pitch * CGFloat(rows.lowerBound)
        let bottom = verticalPadding + pitch * CGFloat(rows.upperBound) + rowHeight
        let offset = base ?? metrics.offsetY
        let visible = metrics.visibleRect.offsetBy(dx: 0, dy: offset - metrics.offsetY)

        let target: CGFloat
        if keepsCentered {
            let maxOffset = max(0, metrics.contentHeight - visible.height)
            // 目印の行の範囲(見開きの 2 行)が見える高さに収まらないときは、読み順で先の行を上端に(最小限の計算と同じ扱い。
            // 真ん中を中央に置くと、離れた 2 行がどちらも外れる ―― 2026-11-29 のレビュー)。
            let wanted = bottom - top > visible.height ? top : (top + bottom) / 2 - visible.height / 2
            target = min(max(0, wanted), maxOffset)
        } else if top >= visible.minY, bottom <= visible.maxY {
            return nil // 既に見えている: 動かさない(ユーザー報告: 不要なスクロールが目障り)
        } else if centered {
            let maxOffset = max(0, metrics.contentHeight - visible.height)
            target = min(max(0, (top + bottom) / 2 - visible.height / 2), maxOffset)
        } else if top < visible.minY {
            // 上へはみ出している。はみ出した分だけ戻す。
            target = max(0, offset + top - visible.minY)
        } else {
            // 下へはみ出している。はみ出した分だけ進める(2行が画面に収まらないほど狭い
            // ときは、読み順で先にくる行の方を優先して見せる)。
            target = max(0, offset + min(bottom - visible.maxY, top - visible.minY))
        }
        guard abs(target - offset) > 0.5 else { return nil }
        return target
    }

    /// 目印の行の見せ方(`offsetToReveal(rows:rowCount:mode:)`)。
    enum RevealMode: Equatable {
        /// 見えていなければ最小限。
        case minimal
        /// 見えていなければ縦の中央へ。
        case centerIfHidden
        /// いつも縦の中央に保つ(届く所まで)。
        case keepCentered
    }

    func offsetToReveal(rows: ClosedRange<Int>, rowCount: Int, mode: RevealMode) -> CGFloat? {
        offsetToReveal(rows: rows, rowCount: rowCount, centered: mode != .minimal, keepsCentered: mode == .keepCentered)
    }

    /// 一覧を `y` へ戻すときの、届く範囲に収めた位置(移動で着いた一覧を、離れたときの位置・先頭へ。2026-11-29)。今の行数の寸法を
    /// まだ測っていなければ、保留の旗を立てて nil(次の実測で `update` が true を返すので、呼び出し側がやり直す)。
    func scrollOffsetIfReady(_ y: CGFloat, rowCount: Int) -> CGFloat? {
        guard let metrics, metrics.contentHeight > 0, self.rowCount == rowCount else {
            hasPendingReveal = true
            return nil
        }
        hasPendingReveal = false
        return min(max(0, y), max(0, metrics.contentHeight - metrics.visibleRect.height))
    }

    /// 今の位置(ふつうに動かした後の実測)。動かした直後で実測がまだなら、`noteScrolled` で控えた行き先。
    var currentOffsetY: CGFloat? { metrics?.offsetY }

    /// 一覧を `y` へ動かすよう頼んだ(`ScrollPosition.scrollTo(y:)`)。実測が届くまでの間に来る次の「見せる」を、動かした先から測る
    /// ため、控えの位置をその場で行き先へ進める(2026-11-29 の実機: 下段で、別の章へ移って中央へ寄せた直後に、見開きの相方の分の
    /// 強調の変化が古い実測(位置 0)から最小限に測り直し、行を一覧の下端へ戻していた)。
    func noteScrolled(to y: CGFloat, now: Date = Date()) {
        guard var metrics else { return }
        let target = min(max(0, y), max(0, metrics.contentHeight - metrics.visibleRect.height))
        // 続けて頼まれたときは、最初に動き始めた位置から行き先までを「こちらの動き」とする。
        if programmaticTarget == nil { programmaticFrom = metrics.offsetY }
        programmaticTarget = target
        programmaticDeadline = now.addingTimeInterval(0.8)
        metrics.visibleRect = metrics.visibleRect.offsetBy(dx: 0, dy: target - metrics.offsetY)
        metrics.offsetY = target
        self.metrics = metrics
    }

    /// `PanelListScrollReporting`: 今 `rowCount` 行の一覧を測っているなら、その位置(場所を離れるときに履歴へ添える)。
    func scrollOffset(showingRowCount rowCount: Int) -> CGFloat? {
        guard let metrics, metrics.contentHeight > 0, rowCount > 0, self.rowCount == rowCount else { return nil }
        return metrics.offsetY
    }

    /// 1 画面に収まる行の数(PageUp / PageDown で動く行数。スマートライブラリのグリッド、2026-09-22)。寸法をまだ
    /// 観測していない/控えが古ければ nil。
    func rowsPerPage(rowCount: Int) -> Int? {
        guard let metrics, metrics.contentHeight > 0, rowCount > 0, self.rowCount == rowCount else { return nil }
        let pitch = (metrics.contentHeight - verticalPadding * 2 + rowSpacing) / CGFloat(rowCount)
        guard pitch > 0 else { return nil }
        return max(1, Int(((metrics.visibleRect.height + rowSpacing) / pitch).rounded(.down)))
    }
}

/// ページモードの1行。左からページ番号・サムネイル・ファイル名の順に並べる(ユーザー要望)。
/// ThumbnailGridView.ThumbnailCellと同じ理由で、読み込んだ画像は各行自身の@Stateに持つ
/// (1行の読み込み完了が一覧全体の再描画を引き起こさないようにするため)。
private struct SidePanelPageCell: View {
    let index: Int
    /// 3列目に出すファイル名と、本の中でのその画像の居場所(PageRef.location(inBookAt:)参照)。
    /// 書庫内のフォルダ・入れ子の書庫の中にある画像では、ファイル名の上に相対パスも出す。
    let location: PageLocation
    /// 1列目のページ番号に割り当てる固定幅(SidePanelPagesSectionView.pageNumberWidth参照)。
    let pageNumberWidth: CGFloat
    let isCurrent: Bool
    let isBookmarked: Bool
    let thumbnailGeneration: Int
    let loadThumbnail: ((Int) async -> CGImage?)?
    let loadPageImage: ((Int) async -> CGImage?)?
    /// 拡大プレビュー(popover)を出す向き。パネルのビューア側 ― 左配置なら右へ、右配置なら
    /// 左へ ― に出すことで、プレビューがパネル自身や画面の外へはみ出さないようにする
    /// (SidePanelPosition.innerEdge)。
    let previewArrowEdge: Edge
    let onTap: () -> Void
    /// この行が@Stateに画像(サムネイル・拡大プレビュー)を保持したことを親へ知らせる。
    /// 親はLazyCellImageBudgetで合計量を数え、予算超過で一覧を作り直す
    /// (LazyVStackは画面外の行の保持物を解放しないため。詳細は同型コメント参照)。
    var onRetainedImage: (CGImage) -> Void = { _ in }

    @State private var image: CGImage?

    /// カーソルがサムネイルの上にあるかどうか。拡大プレビュー用のpopoverの表示制御に使う
    /// (ページ一覧グリッド・「ブックマーク・レイアウトの編集」ウインドウと同じ拡大プレビューを
    /// ここでも出してほしい、というユーザー要望)。
    @State private var isHoveringThumbnail = false
    /// 拡大プレビュー用のフル解像度画像。一度読み込めば、同じ行を何度ホバーしても読み込み直さない
    /// よう@Stateにキャッシュしておく(素早くホバーを出し入れしたときのちらつき防止)。
    @State private var previewImage: CGImage?
    /// previewImageをデコードしたときの解像度。設定が変わっていれば読み直すための控え
    /// (ThumbnailGridView.ThumbnailCell.loadPreviewImageIfNeeded参照)。
    @State private var previewPixelSize: CGFloat = 0
    /// ホバー開始から実際にpopoverを出すまでの遅延用タスク。
    @State private var hoverPreviewTask: Task<Void, Never>?
    /// ホバー開始から実際にpopoverを出すまでの遅延(ナノ秒)。ThumbnailGridView.ThumbnailCell /
    /// BookmarkListView.PageRowViewのhoverPreviewDelayNanosecondsと同じ値(350ms)を使う。
    /// 遅延は環境設定(AppPreferences.thumbnailHoverPreviewDelay)。ON/OFFの設定はページ一覧
    /// 専用で、ここには効かせない(サイズ調整の無いサムネイルでは、拡大が無いと何のページか
    /// 分からなくなるため。ユーザー指示)。
    @EnvironmentObject private var preferences: AppPreferences
    /// 拡大プレビューの一辺。ページ一覧グリッド・「ブックマーク・レイアウトの編集」ウインドウ・
    /// 書き出しウインドウの拡大プレビューと揃える(ユーザー要望)。以前は4箇所それぞれに440と
    /// 直接書いていたが、環境設定から変えられるようにしたため、そちらを読む
    /// (AppPreferences.thumbnailHoverPreviewSideLength参照)。
    private var previewSize: CGFloat { preferences.thumbnailHoverPreviewSideLength }

    private static let thumbnailHeight: CGFloat = 72

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.callout)
                .monospacedDigit()
                .selectionEmphasisForeground(isCurrent, otherwise: .primary)
                .panelOutlinedContent()
                .lineLimit(1)
                .frame(width: pageNumberWidth, alignment: .trailing)

            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.15))
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(2)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: Self.thumbnailHeight * 0.75, height: Self.thumbnailHeight)
            .overlay {
                if isCurrent {
                    SelectionEmphasisReader { tint in
                        RoundedRectangle(cornerRadius: 4).stroke(tint, lineWidth: 2)
                    }
                }
            }
            // 今のページの枠はアクセント色の状態そのもの ―― 面をアクセント色で塗ると消える(監査 SP-11)。
            // 反対色の縁は同じ形の内側に重なる(右クリックの枠 HomeContextMenuTargetBorder と同じ描き方)。
            .panelOutlinedAccent(in: RoundedRectangle(cornerRadius: 4), isEnabled: isCurrent)
            // サムネイルにカーソルを乗せている間、拡大プレビューとファイル名を表示する
            // (ユーザー要望)。ホバーした瞬間に即座にpopoverを出さず、一定時間
            // (hoverPreviewDelayNanoseconds)ホバーし続けた場合にだけ表示する。一覧を縦に
            // 通り抜けるだけの動きで次々popoverが開くのを避けるため。
            .onHover { hovering in
                hoverPreviewTask?.cancel()
                if hovering, loadPageImage != nil {
                    hoverPreviewTask = Task {
                        try? await Task.sleep(nanoseconds: preferences.thumbnailHoverPreviewDelayNanoseconds)
                        guard !Task.isCancelled else { return }
                        isHoveringThumbnail = true
                    }
                } else {
                    hoverPreviewTask = nil
                    isHoveringThumbnail = false
                }
            }
            .popover(isPresented: $isHoveringThumbnail, arrowEdge: previewArrowEdge) {
                thumbnailPreviewContent
            }

            VStack(alignment: .leading, spacing: 1) {
                // 書庫の中のフォルダ・入れ子の書庫の中にある画像は、ファイル名だけでは
                // どの章のページか分からない(章ごとに001.jpgから振り直されている本では
                // 同じ名前が一覧に何度も並ぶ)。本の直下からの相対パスを、ファイル名より
                // 一段弱い見た目で上に添える(ユーザー要望)。直下の画像ではnilになり、
                // 従来どおりファイル名だけの1行になる。
                if let folderPath = location.folderPath {
                    Text(folderPath)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(location.fileName)
                    .font(.caption)
                    .selectionEmphasisForeground(isCurrent, otherwise: .secondary)
                    // パネルは幅が狭く、ファイル名は長くなりがちなため2行まで折り返す。それでも
                    // 収まらない場合は中間を省略する(先頭も末尾も手がかりになるファイル名が多いため)。
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            // この2行はサムネイル(画像)と同じHStackに入っているため、まとめて掛けられない。
            // 文字とブックマーク印にだけ個別に掛ける。
            .panelOutlinedContent()
            .help(location.fullPath)
            if isBookmarked {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .panelOutlinedContent()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .background(
            Group {
                if isCurrent {
                    // 行の地も同じ(監査 SP-11)。縁は地の形にだけ引く(行全体に引くと横の余白 4pt の外へはみ出す)。
                    SelectionEmphasisHighlight(shape: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .panelOutlinedAccent(in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(.horizontal, 4)
        )
        // ページ送りは他のパネル操作と違って行き来が頻繁なため、「開く」ほど重い操作では
        // ない。とはいえ一覧内の操作としては同じ性質のため、他の行と同じく環境設定
        // (シングル/ダブルクリック)には従う……のではなく、ここでは常にシングルクリックに
        // している。この一覧は読みながら出しっぱなしにして次々ページを送る用途のもので、
        // ダブルクリックを要求すると本来の使い勝手を損なうため(既存のページ一覧グリッドも
        // 常にシングルクリックで、設定の影響を受けない)。
        .onTapGesture { onTap() }
        // 本を切り替えると同じindexでも中身が変わるため、世代番号も識別子に含めて
        // 読み込み直させる(AppState.loadPageThumbnailのコメント参照)。
        .task(id: "\(thumbnailGeneration)#\(index)") {
            image = await loadThumbnail?(index)
            if let image {
                onRetainedImage(image)
            }
        }
    }

    /// サムネイルをホバーしたときのpopoverの中身。フル解像度画像(previewImage)とファイル名を
    /// 縦に並べる。構成・サイズ(一辺は環境設定。previewSize参照)はThumbnailGridView.ThumbnailCell /
    /// BookmarkListView.PageRowViewのthumbnailPreviewContentと揃えてある(ユーザー要望)。
    /// popoverが実際に画面へ表示されるたびに.taskが実行される(SwiftUIのpopoverは表示のたびに
    /// コンテンツビューを作り直すため)ので、まだ読み込んでいなければそこで読み込む。
    /// previewImageは@Stateとして親(SidePanelPageCell)側に持たせているため、閉じて再度
    /// ホバーしても読み込み直さない。
    private var thumbnailPreviewContent: some View {
        VStack(spacing: 8) {
            Group {
                if let previewImage {
                    Image(decorative: previewImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                }
            }
            .frame(width: previewSize, height: previewSize)

            VStack(spacing: 2) {
                // 行と同じ理由で、本の中での居場所も添える(location参照)。
                if let folderPath = location.folderPath {
                    Text(folderPath)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(location.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: previewSize)
            // 2 行に収まらない名前の全体(行と同じ)。
            .help(location.fullPath)
        }
        .padding(12)
        .task {
            // 解像度が設定と違えば読み直す(ThumbnailGridView.ThumbnailCell.
            // loadPreviewImageIfNeededと同じ理由)。
            let pixelSize = preferences.thumbnailHoverPreviewPixelSize
            guard previewImage == nil || previewPixelSize != pixelSize else { return }
            guard let loaded = await loadPageImage?(index), !Task.isCancelled else { return }
            previewImage = loaded
            previewPixelSize = pixelSize
            onRetainedImage(loaded)
        }
    }
}

/// 一覧を名前で絞り込むための検索欄(ユーザー要望: 1つのフォルダに数百冊入っているケースで、
/// 目的の本を素早く見つけられるようにする)。上段(フォルダブラウザ)・下段(本の中身ブラウザ)の
/// どちらでも同じものを使う。
///
/// 【注意】この入力欄を追加したことで、パネルにキーボードフォーカスを持つ要素が初めて存在する
/// ようになった。ViewerViewのNSEventローカルモニタは、同じウインドウ宛ての.keyDownを
/// ページ送り等のショートカットとして横取りするため、入力欄の編集中はそれを行わないよう
/// ViewerView側にガードを入れてある(makeScrollMonitorの.keyDownケース参照)。
///
/// フォーカスの外し方(欄の外のクリック・Return・Esc)は、他のウインドウの検索欄と共通の
/// `releasesFocusOnOutsideClick()`に任せる(FocusReleasingField.swift参照。ユーザー要望)。
private struct SidePanelSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Filter", text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
                .releasesFocusOnOutsideClick()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// 一覧が空のときにセクション本体いっぱいに表示する案内文(ブックマーク・ライブラリのツリーなどで共用)。
struct SidePanelEmptyMessage: View {
    let textKey: LocalizedStringKey

    var body: some View {
        Text(textKey)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .panelOutlinedContent()
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 上段・下段で共通の、戻る/進む/1階層上への移動ボタン。ユーザー要望: 既定のボタンサイズは
/// 小さく操作しづらいため、アイコンサイズ・タップ領域とも一回り大きくしている。
/// 具体的な装飾は、同じ見た目を使うツールバー・プログレスバーのボタンと共通化するため
/// PanelIconButtonLabelに切り出してある。
struct SidePanelNavButton: View {
    let systemName: String
    let isDisabled: Bool
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .panelIconButtonLabel()
        }
        .buttonStyle(.borderless)
        .disabled(isDisabled)
        .help(help)
    }
}

/// 上段(フォルダブラウザ)の並べ替えメニュー(ユーザー要望)。「Finderで表示」ボタンの隣に
/// 並ぶ、他のボタンとまったく同じ見た目のアイコンボタンで、押すと基準(名前/サイズ/種類/
/// 作成日/変更日)と向き(昇順/降順)をチェックマーク付きで選べる。Finderの「並べ替え」と
/// 同じく、基準と向きは区切り線で分けた別のグループにしている。
///
/// 各グループをPicker(.inline)にしているのは、選択中の項目のチェックマークをSwiftUIに任せる
/// ため。Buttonを並べる形だと、macOSのメニューでのチェックマークの位置・字下げを自前で
/// 再現することになる。
///
/// SidePanelNavButtonと違いButtonではなくMenuのため、`.buttonStyle(.borderless)`ではなく
/// `.menuStyle(.borderlessButton)`と`.menuIndicator(.hidden)`で枠と下向き矢印を消し、
/// ラベル側は同じ`.panelIconButtonLabel()`を使って寸法・角丸を他のボタンと揃えている。
private struct SidePanelSortMenu: View {
    @Binding var key: FolderBrowserSortKey
    @Binding var direction: FolderBrowserSortDirection

    var body: some View {
        Menu {
            Picker(selection: $key) {
                ForEach(FolderBrowserSortKey.allCases) { key in
                    Text(key.titleKey).tag(key)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)

            Divider()

            Picker(selection: $direction) {
                ForEach(FolderBrowserSortDirection.allCases) { direction in
                    Text(direction.titleKey).tag(direction)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .panelIconButtonLabel()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // Menuは既定で横に伸びようとするため、ラベル(panelIconButtonLabel)の寸法へ固定する。
        // これがないと、隣の「Finderで表示」ボタンとの間隔が広がって見える。
        .fixedSize()
        // 文字の影(環境設定「外観」)を、**ラベルの中ではなくMenu自体へ**掛ける。
        // panelIconButtonLabelがラベル側で掛ける輪郭は、`.borderlessButton`のMenuでは
        // 効かない ―― AppKitがラベルを描き直す際にSwiftUIの効果が落ちるらしく、白い面の上で
        // このボタンだけ跡形もなく消えることを実測で確認した(他のボタンは輪郭が出ていた)。
        // Menu全体へ掛ければ、描画済みの内容に対して効くため輪郭が出る。
        .panelOutlinedContent()
        .help("Sort By")
    }
}

/// サイドパネルの背景に使う、AppKit本来の「サイドバー」用マテリアル
/// (NSVisualEffectView.Material.sidebar)。SwiftUIの.background(.regularMaterial)は
/// 汎用のマテリアルのため、フル高さでタイトルバー直下から続くサイドバー配置だと、
/// ウインドウがキーのときだけ境界に沿って青いアクセントカラーの線が描画されてしまう
/// 不具合が実機で確認された(SidePanelView.bodyのコメント参照)。実際のFinder等のサイドバーと
/// 同じ.sidebarマテリアルを直接指定することでこれを回避する。
struct SidebarVisualEffectView: NSViewRepresentable {
    // ぼかしの基準をどちらにするか。
    //   ・.behindWindow ―― ウインドウの「背後」(デスクトップ/他のウインドウ)を透過して
    //     見せる方式。**常時表示(hideSidePanelがOFF、HStackへの組み込み)のときに使う**
    //     (ユーザー要望: 隠していない状態のサイドパネルがのっぺりして見えるので、背後が
    //     少しだけ透けて見えるようにしたい)。組み込み時のパネルはViewerViewと並んで置かれ、
    //     ウインドウ内の不透明な描画と重ならないため、下記の震えの不具合は起きない
    //     (幅のドラッグもHStackの再レイアウトとして同期的に行われ、はみ出しは生じない)。
    //   ・.withinWindow ―― 同じウインドウ内の背後の描画をぼかす方式。**ホバーによる
    //     一時表示(hideSidePanelがON、画像の上に浮かべる)のときに使う**。こちらを
    //     .behindWindowにしてしまうと、パネルの背後に描画され続けているViewerViewの
    //     不透明な内容と.behindWindowのサンプリング対象(ウインドウの背後)が競合し、
    //     ドラッグでパネルを拡大する方向だけ震えて見える不具合が実機で確認された
    //     (縮小方向は単に隠れていた領域を再び見せるだけのため問題が起きなかった)。
    //     また浮かべているパネル越しに見えるべきなのは背後のページ画像であって
    //     デスクトップではないので、見た目の意味としてもこちらが正しい。
    var blendingMode: NSVisualEffectView.BlendingMode = .withinWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.blendingMode = blendingMode
    }
}

/// 本の中身ブラウザで入れ子の書庫を書き出して開くときの、開く意図の入れ物(`BookContentsSectionView.handleImageClick`)。書き出しを
/// 始めたと分かってから入れ、書き出しが済んだときに読む。
@MainActor
private final class PendingOpenIntent {
    var intent: AppState.OpenIntent?
}
