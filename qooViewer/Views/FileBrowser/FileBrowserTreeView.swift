import AppKit
import Combine
import SwiftUI

/// ファイルブラウザの左のツリー(改善要望7 段階3、2026-09-13)。`NSOutlineView`を包む。
///
/// 3つのグループ: **ボリューム**(マウント表から。着脱で作り直す)/ **ホーム**(実際のホーム1行)/
/// **よく使う項目**(FavoriteLocationStore。見出しの右に「＋」)。
///
/// ■ ネットワーク(2026-10-25、利用者の要望)
/// 環境設定「ツリーに「ネットワーク」を表示」(既定 OFF)が ON なら、
/// LAN で SMB のサーバが見つかっている間だけ、ボリュームとホームの間に **ネットワーク** のグループを出し、サーバを 1 行ずつ並べる
/// (`NetworkServerDirectory`。探すのはツリーが画面に出ている間だけ)。サーバの行は選べず、子も無い。**クリックすると繋ぐ**:
/// macOS が認証(要れば)とマウントする共有の選択のダイアログを出し、マウントされたら右ペインがそのボリュームへ移る
/// (Finder を通さない ―― NetworkVolumeConnectorWire.swift の冒頭のコメント)。繋いでいる間は行に回転表示を出す。
/// 選べないのは、矢印キーで通りかかっただけで認証のダイアログが出ないようにするため。
///
/// ■ アンマウント(2026-10-25、利用者の要望)
/// ネットワーク越し・外付けのボリュームの行の右端に取り出しの印のボタンを出し、押すとそのボリュームをアンマウントする
/// (`VolumeUnmounting`。どの行に付けるかもそちら)。ビューアで開いている本がそのボリュームにあれば断り、使用中で失敗したら理由を出す。
/// 右ペインがそのボリュームの中を見ていたら、外したあとはコンピュータへ移る。同じことを右クリックの「「名前」を取り出す」からもできる
/// (2026-10-27、利用者の要望。ツリーの行と右ペインの「コンピュータ」のボリューム。中身は `FileBrowserActions.ejectVolume`)。
///
/// ■ 子は開いたときだけ読み、たたんだら捨てる
/// 子を読むとき、**それぞれの子に直下のサブフォルダがあるかも 1 回だけ調べ**、無ければその行に三角を出さない
/// (2026-09-13、ユーザー要望。qooLibrary と同じ。`DirectoryProbe`)。段階3では TCC と往復を理由に調べていなかったが、
/// TCC の保護下の場所はパスだけで除外し、ネットワーク越しの場所はマウント表で除外すれば避けられる。
/// 調べていない・調べられない行(ボリューム・ホーム・よく使う項目の根、保護下、ネットワーク、読めない)は
/// 今までどおり三角を出す(`Node.hasSubfolders` が nil)。
/// **起動時はボリュームもホームも閉じている**(要望)。展開の状態は保存しない。
///
/// ■ 作り直しても開き具合と位置は残す(2026-09-27、利用者の指示)
/// 本を開いてホームへ戻る・本棚やスマートライブラリから戻る・ファイルブラウザを出し直すたびに、ツリーは作り直される。以前は
/// そのたびにすべての行がたたまれ、先頭から見せ直していた。捨てるときに開いている行(根 + パス。同じフォルダでも根が違えば
/// 別の行)とスクロール位置を `FileBrowserState` に控え(ウインドウごと。アプリを終えれば消える)、作ったら上の行から順に開き直して
/// (子は非同期で読むので 1 段ずつ待つ ―― 「現在のフォルダまで開く」と同じ `expandedChildren`)、開き終えたら位置を戻す。
/// 途中で右ペインのフォルダが移ったら(世代番号)残りはやめる。開き終える前に利用者がスクロールしていたら位置は戻さない。
///
/// ■ クリック
/// 行を選ぶと右ペインがそのフォルダへ移る。右ペインで移動したら、そのフォルダの行が見えていれば
/// 選んだ状態にする(見えていなければ選択を外す ―― 違う行が選ばれたまま残らないように)。
///
/// ■ 現在のフォルダまで開く(環境設定、既定OFF。2026-09-14、ユーザー要望)
/// ON なら右ペインで移動するたびに、現在のフォルダを含む根(ボリューム・ホーム・よく使う項目)のうち**いちばん深いもの**
/// から、現在のフォルダの親までの行を 1 段ずつ開き、現在のフォルダの行を選んで見える位置へスクロールする
/// (道筋は FileBrowserTreePath)。約束事:
/// - **右ペインがそのフォルダを読み終えてから始める**(読めなかったら開かない)。道筋の階層はどれも現在のフォルダの
///   祖先なので、右ペインが読めた以上 TCC の確認をここで新しく出すことはない。
/// - 子は開いたときに `FileIO` で読む非同期なので、**1 段ずつ読み終わるのを待って**次を開く。途中で別のフォルダへ
///   移った・ツリーの行をクリックした・設定を OFF にしたら、世代番号で残りをやめる。
/// - ツリーの行をクリックして移動したときは何もしない(その行はもう見えている)。開いたほかの行はたたまない。
/// - 隠しフォルダ・パッケージ・リンクの先など、ツリーに出ない階層で道筋が切れたら、**その展開で開いた行をたたみ直す**
///   (2026-09-14。以前はそこまで開いたまま残り、現在のフォルダが見えないのに途中の行だけが開いていた ―― 計画 §4.13)。
///   前から開いていた行はたたまない。
///
/// ■ 外での変更(2026-09-14)
/// Finder など外でフォルダを作った・消した・名前を変えたときも、**開いている行を FSEvents で見張って**読み直す
/// (それまでは親をたたんで開き直すまで反映されなかった ―― 計画 §4.9)。見張るのは開いている行のうちいちばん上のものだけ
/// (FSEvents は配下も知らせる)。変わった項目の**親の行**だけを読み直し、閉じている行は三角の有無だけ調べ直す
/// (変更日で並べているときは、さらにその親の行も読み直す ―― 中身の変わったフォルダは変更日が変わり、並びが変わる)。
/// FSEvents はネットワークの共有では当てにならないので、アプリがアクティブになったときに共有の上の開いている行も読み直す。
/// FSEvents は記号リンクを解いたパスで知らせるので、リンクを含む根(よく使う項目など)の下の行へは、根ごとの書き方の表で読み替えて
/// 当てる。見張るフォルダの重なりもリンクを解いたパスで決める(`FileBrowserTreeWatchPlan`、2026-10-10。以前はその下の行に知らせが
/// 当たらなかった)。あふれた知らせ(`mustScanSubdirectories`)は、そのパスの配下の開いている行を全部読み直す。
///
/// ■ 子の並び(環境設定、既定OFF。2026-09-14、ユーザー要望)
/// 開いた行の子(サブフォルダ)は、既定では名前の昇順。「サブフォルダを右と同じ順に並べる」が ON なら、右ペインと同じ
/// 並べ替えの基準・向き(`FileBrowserState.sort`。比較は `FolderBrowserSort.sorted` を共有するので、右ペインに並ぶフォルダ
/// 同士の前後とツリーの並びは必ず一致する。子はフォルダだけなので「フォルダを上に」は効かない)。
/// **根(ボリューム・ホーム・よく使う項目)の並びは変えない**(ボリュームは起動ボリュームが先頭、よく使う項目は並べ替えた順)。
/// 並べ替えに要る値(サイズ・種類・日付)は子を読むときの `FileBrowserEntry` を行に持たせておき、基準が変わったら
/// **読み直さずに**読み込み済みの子を並べ直す(同じ Node を使い回すので、開いている孫の行は閉じない)。
/// **右ペインに出ているフォルダの行は、右ペインが読んだ値で並べる**(2026-10-10、ユーザー報告「変更日順で左右の並びがずれる」)。
/// 比較が同じでも、左右が別々の時刻に読んだ変更日で並べると食い違う(読み直すきっかけが左右で違う ―― 詳しくは
/// `FileBrowserState.LoadedFolderListing`)。右ペインが読み終えるたびにその値で子を組み直し(`adoptPaneListing`)、ツリーが自分で
/// 読んだ値が右ペインと違えば右ペインに読み直してもらう(`reconcileWithPane`)。
///
/// ■ ドラッグ&ドロップ(段階4b)
/// どの行(ボリューム・ホーム・よく使う項目・フォルダ)の上にも落とせる。`NSOutlineView` が「行の間」と判定したとき
/// (行の境目の数ポイント)は、**カーソルの真下にある行の上へ落とす形に直す**(グループの見出しなら断る)。
/// 2026-09-28 までは「その行の親のフォルダの上」に直していたので、サブフォルダの行の境目を通るたびに強調が親へ
/// 飛び、狙った行に落としたつもりが親へ入った(ユーザー報告)。Finder のサイドバーと同じく、行の間という状態は無い。
/// 掴んで運べるのは
/// **ふつうのフォルダの行だけ** ―― ボリューム・ホーム・よく使う項目の行を動かすと、ツリーの根そのものが
/// 消える(よく使う項目は登録したパスを失う)。
///
/// ■ Tab でのペインの行き来(2026-09-30、ユーザー要望)
/// Tab / ⇧Tab で右ペイン(リスト・アイコン表示)へ焦点を移す(`FileBrowserOutlineView.onTabKey` → `FileBrowserState.requestFocus`)。
/// 右ペインからの Tab はこちらへ来る(`focusRequest`): 現在のフォルダの行が見えていればそれを選んで焦点を受け、見えていなければ
/// 「現在のフォルダまで開く」と同じ道筋(`reveal`)で開いて選んでから受ける(設定が OFF でも。開き終える前に利用者が別の行を
/// クリックした・別のフォルダへ移ったら受けない ―― `focusRevealGeneration`)。道筋が切れた(隠しフォルダの下など)ときも焦点だけは受ける。
///
/// ■ Return で行を開閉する(2026-09-30、ユーザー要望)
/// 選ばれている行で Return / Enter を押すと、開いていればたたみ、閉じていれば開く(三角の無い行では何もしない)。画像フォルダ
/// (**直下に画像があるフォルダだけ**)は右ペインの Return と同じ設定に従う(`FileBrowserActions.openTreeRow`): 本として開く側なら
/// 調べて本なら開き、そうでなければ開閉。グループの見出しでは何もしない。
///
/// ■ コピー・カット・ペースト(2026-10-04、ユーザー要望)
/// ツリーに焦点があるときの ⌘C / ⌘X / ⌘V(編集メニュー)は、**選ばれている行**へ効く(`FileBrowserTreeOutlineView`)。
/// カットはふつうのフォルダの行だけ ―― 根(ボリューム・ホーム・よく使う項目)は移さない(ドラッグと同じ)。コピーは根でもよい
/// (ボリュームの行は右ペインと同じく運ばない)。ペーストはその行のフォルダへ(根でもよい。右クリックの「ペースト」と同じ)。
/// それまではツリーに受け手が無く、⌘V が鳴るだけだった。⌘⌫ / ⌥⌘⌫(ゴミ箱に入れる・すぐに削除)も選ばれている行へ効く(根は除く)。
///
/// ■ 右クリック(2026-10-04、ユーザー要望「同じフォルダなら右ペインと同じメニュー」)
/// 右ペインのフォルダと同じ項目・同じ並び(`FileBrowserMenuCommand.groups(for: .tree)`)。根の行では、移す・消す・名前を変える項目と、
/// 右ペインへ出して行う項目(名前を変更・クイックルック・メタデータの編集 ―― `FileBrowserActions.performOnTreeRowInList`)が淡色
/// (`FileBrowserMenuContext.isTreeRoot`)。
///
/// ■ よく使う項目の並べ替え(2026-09-14、ユーザー要望)
/// よく使う項目の行は**並べ替えのためだけに**掴める。運ぶのは項目の id だけ(`fileBrowserFavoriteLocationPasteboardType`。
/// ファイルの URL は書かないので、フォルダの行・リスト・Finder へ落としても何も起きない)。落とせるのはよく使う項目の
/// 行の間だけで、行の上へ落とそうとしたら、その行の上半分なら前・下半分なら後ろへ入れる形に直す。
/// 並びは保存されるので、シークレットウインドウでは掴めない(「＋」「削除」と同じ)。
struct FileBrowserTreeView: NSViewRepresentable {
    @ObservedObject var state: FileBrowserState
    @ObservedObject var favoriteLocations: FavoriteLocationStore
    /// 見つからないよく使う項目(段 5。行の印と右クリックの「場所を指定…」)。
    @EnvironmentObject var missingFolders: MissingFolderSettings
    let actions: FileBrowserActions
    let outlineWidth: CGFloat
    let locale: Locale
    /// よく使う項目の「＋」と「削除」を許すか(シークレットウインドウでは false)。
    let allowsEditingFavorites: Bool
    /// 右ペインで移動するたびに現在のフォルダまで開くか(型コメント「現在のフォルダまで開く」)。
    let expandsToCurrentFolder: Bool
    /// 開いた行の子を並べる順(型コメント「子の並び」)。
    let childSort: FolderBrowserSort
    /// 「ネットワーク」のグループに並べるサーバ(型コメント「ネットワーク」)。nil なら出さない。
    let networkServers: NetworkServerDirectory?
    /// 「ネットワーク」を出すか(環境設定「ツリーに「ネットワーク」を表示」。OFF の間は LAN を探さない)。
    let showsNetwork: Bool

    /// ホイール1ノッチで動かす行数(リスト表示と共通の設定。HomeWheelScroll参照)。
    /// **値で受け取ること** ―― 設定が変わったときに`updateNSView`が呼ばれるようにするため。
    let wheelScrollRows: Double

    /// 「右と同じ順」が OFF のときの子の並び(従来の名前の昇順と同じ)。
    static let nameSort = FolderBrowserSort(grouping: .mixedByName, key: .name, direction: .ascending)

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> HomeWheelScrollView {
        let coordinator = context.coordinator
        let outline = FileBrowserTreeOutlineView()
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.headerView = nil
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.indentationPerLevel = 12
        outline.autoresizesOutlineColumn = false
        outline.focusRingType = .none
        outline.focusKeeper = FileBrowserPaneFocusKeeper(state: state, pane: .tree)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tree"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        outline.dataSource = coordinator
        outline.delegate = coordinator
        configureFileBrowserDragSource(outline)
        outline.registerForDraggedTypes([.fileURL, fileBrowserFavoriteLocationPasteboardType])
        outline.editResponder = actions
        outline.onTabKey = { [weak coordinator] in coordinator?.state?.requestFocus(.content) }
        outline.onReturnKey = { [weak coordinator] in coordinator?.handleReturn() }
        outline.canPerformEdit = { [weak coordinator] command in coordinator?.canPerformEdit(command) ?? false }
        outline.onEdit = { [weak coordinator] command in coordinator?.performEdit(command) }
        // サーバの行のクリック(選べない行なので選択の変化では受けられない。型コメント「ネットワーク」)。
        outline.target = coordinator
        outline.action = #selector(Coordinator.rowClicked(_:))
        let menu = NSMenu()
        menu.delegate = coordinator
        outline.menu = menu

        // ホイール1ノッチのスクロール量を設定に従わせる(HomeWheelScroll)。
        let scroll = HomeWheelScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        coordinator.outline = outline
        coordinator.scrollView = scroll
        // 前のツリーの開き具合と位置(型コメント「作り直しても開き具合と位置は残す」)。ボリュームの一覧を読み終えてから戻す。
        coordinator.pendingRestore = state.takeSavedTreeState()
        coordinator.appliedFocusRequest = state.focusRequest
        coordinator.concealUntilRestored()
        coordinator.update(from: self)
        coordinator.start()
        #if DEBUG
        DebugScrollProbes.register("fileBrowserTree") { [weak outline] in DebugScrollProbes.selectedRowGeometry(outline) }
        #endif
        return scroll
    }

    func updateNSView(_ scroll: HomeWheelScrollView, context: Context) {
        // 1ノッチ = 設定の行数ぶん(行の高さ + 行間)。行の高さは`rowSizeStyle`に従ってAppKitが決める。
        if let outline = context.coordinator.outline {
            scroll.wheelStepDistance = (outline.rowHeight + outline.intercellSpacing.height) * CGFloat(wheelScrollRows)
        }
        context.coordinator.update(from: self)
    }

    static func dismantleNSView(_ scroll: HomeWheelScrollView, coordinator: Coordinator) {
        coordinator.saveTreeState(scrollOrigin: scroll.scrollOriginForSaving)
        coordinator.stop()
        if let outline = coordinator.outline {
            outline.dataSource = nil
            outline.delegate = nil
            outline.unregisterDraggedTypes()
            outline.editResponder = nil
            outline.onTabKey = nil
            outline.onReturnKey = nil
            outline.canPerformEdit = nil
            outline.onEdit = nil
            outline.target = nil
            outline.action = nil
            outline.menu?.delegate = nil
            outline.menu = nil
        }
        coordinator.outline = nil
        coordinator.scrollView = nil
        coordinator.state = nil
        coordinator.actions = nil
    }

    // MARK: - 行

    @MainActor
    final class Node: NSObject {
        enum Kind: Equatable {
            case group(Group)
            case volume
            case home
            case favorite(UUID)
            case folder
            /// 「ネットワーク」のグループのサーバ(Bonjour のサービス名。url は無く、子も無い。クリックで繋ぐ)。
            case networkServer(String)
            /// 「ネットワーク」のグループの「ローカルネットワークへのアクセスが許可されていません」(クリックで戻し方を案内する)。
            case networkNotice
        }

        enum Group: CaseIterable {
            case volumes, network, home, favorites

            var title: String.LocalizationValue {
                switch self {
                case .volumes: "Volumes"
                case .network: "Network"
                case .home: "Home Folder"
                case .favorites: "Favorite Locations"
                }
            }
        }

        let kind: Kind
        let url: URL?
        let name: String
        /// nil = まだ読んでいない(または、たたんで捨てた)。
        var children: [Node]?
        /// 読み込みの世代(たたんでから開き直したとき、前の読み込みの結果を捨てる)。
        var loadGeneration = 0
        /// 直下にツリーに出るサブフォルダがあるか。**false のときだけ三角を消す**。nil は調べていない・調べられない
        /// (三角を出す。誤って消すと行き止まりになるが、誤って出しても「開いたら空」で済む)。
        var hasSubfolders: Bool?
        /// いちばん新しい子の読み込み。「現在のフォルダまで開く」が読み終わりを待つ。
        var childrenTask: Task<Void, Never>?
        /// 子を読んでいる最中か(`loadChildren` のコメント)。
        var isLoadingChildren = false
        /// 読んでいる最中に読み直しを頼まれた(読み終えたら 1 回だけ読み直す)。
        var needsReloadAfterLoad = false
        /// 子を読む時間が長いので、行に回転表示を出している(`showBusyIfStillLoading`)。
        var showsBusy = false
        /// 読み込んだときの一覧の行(フォルダの行だけ)。子の並べ替えに使う(型コメント「子の並び」)。
        var listing: FileBrowserEntry?
        /// 今の子を読み始めた順の番号(`FileBrowserState.takeReadTicket()`。右ペインの一覧から組み直したなら、その一覧の番号)。
        /// nil は読めなかった・まだ読んでいない。右ペインの値とどちらが新しいかを決める(`FileBrowserState.LoadedFolderListing`)。
        var childrenReadTicket: UInt64?

        init(
            kind: Kind, url: URL?, name: String, children: [Node]? = nil, hasSubfolders: Bool? = nil,
            listing: FileBrowserEntry? = nil
        ) {
            self.kind = kind
            self.url = url
            self.name = name
            self.children = children
            self.hasSubfolders = hasSubfolders
            self.listing = listing
        }

        var isGroup: Bool {
            if case .group = kind { return true }
            return false
        }

        /// 読み込んで子を出す行か(グループは自前で持つ)。
        var loadsChildren: Bool { !isGroup && !isNetworkRow }

        /// 「ネットワーク」のグループの行(サーバ・許可の案内)。選べず、子も無い。
        var isNetworkRow: Bool { serverName != nil || kind == .networkNotice }

        /// サーバの行の名前(サーバの行でなければ nil)。
        var serverName: String? {
            if case .networkServer(let name) = kind { return name }
            return nil
        }

        /// 右ペインの場所と突き合わせる鍵(`FileBrowserLocation.selectionKey` と同じ規則)。
        var selectionKey: String? {
            url.map { FileBrowserState.id(for: $0) }
        }

        var entry: FileBrowserEntry? {
            guard let url else { return nil }
            return FileBrowserEntry(
                url: url, displayName: name, isDirectory: true, isPackage: false, isSymbolicLink: false,
                isVolume: kind == .volume, fileSize: nil, typeDescription: nil, creationDate: nil,
                modificationDate: nil
            )
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        weak var outline: FileBrowserTreeOutlineView?
        weak var scrollView: HomeWheelScrollView?
        var state: FileBrowserState?
        /// 作り直す前のツリーの開き具合と位置(ボリュームの一覧を読み終えたら戻す。型コメント)。
        var pendingRestore: FileBrowserState.SavedTreeState?
        var actions: FileBrowserActions?
        private weak var favoriteLocations: FavoriteLocationStore?
        private var outlineWidth: CGFloat = 0
        private var locale = Locale.current
        private var allowsEditingFavorites = false
        private var appliedFavorites: [FavoriteLocationStore.Item] = []
        private var appliedFolderID: String??
        private var appliedChange: FileBrowserState.TreeReloadRequest?
        /// 行に反映したカットの記憶(右ペインと同じく、カットしたフォルダの行を淡くする)。
        private var appliedCutPaths: Set<String> = []
        /// 子を読むときに隠しフォルダも出すか(FileBrowserState.showsHiddenFiles を写したもの。変わったら開いている行を読み直す)。
        private var includesHidden = false
        private var isApplyingSelection = false
        private let menuBuilder = FileBrowserMenuBuilder()
        private var volumeObservers: [NSObjectProtocol] = []
        private var volumeLoadGeneration = 0
        /// ボリュームの一覧を 1 度読み終えたか(それまではボリュームの配下へ開けない)。
        private var hasLoadedVolumes = false
        private var expandsToCurrentFolder = false
        private var childSort = FileBrowserTreeView.nameSort
        /// 右ペインが読み終わったら開く、現在のフォルダの id。
        private var pendingRevealFolderID: String?
        /// 「現在のフォルダまで開く」の世代(型コメントの「途中でやめる」)。
        private var revealGeneration = 0
        /// 取り込んだ「焦点を移して」(`FileBrowserState.focusRequest`)。作った時点のものは済んだことにする(`makeNSView`)。
        var appliedFocusRequest: FileBrowserState.FocusRequest?
        /// 開き終えたら焦点を受ける展開の世代(型コメント「Tab でのペインの行き来」)。世代が進めば受けない。
        private var focusRevealGeneration: Int?
        /// 開いている行の見張り(型コメント「外での変更」)。
        private var watcher: FolderChangeWatcher?
        private var watchUpdateScheduled = false
        private var activationObserver: NSObjectProtocol?

        private let volumesGroup = Node(kind: .group(.volumes), url: nil, name: "", children: [])
        private let homeGroup: Node = {
            let home = FileBrowserListing.realHomeDirectory()
            return Node(
                kind: .group(.home), url: nil, name: "",
                children: [Node(kind: .home, url: home, name: home.lastPathComponent)]
            )
        }()
        private let favoritesGroup = Node(kind: .group(.favorites), url: nil, name: "", children: [])
        /// 「ネットワーク」(型コメント)。サーバが 1 つも見つかっていない間は出さない。
        private let networkGroup = Node(kind: .group(.network), url: nil, name: "", children: [])
        private var showsNetworkGroup: Bool { !(networkGroup.children ?? []).isEmpty }
        private var groups: [Node] {
            [volumesGroup] + (showsNetworkGroup ? [networkGroup] : []) + [homeGroup, favoritesGroup]
        }
        private weak var networkServers: NetworkServerDirectory?
        /// `NetworkServerDirectory.activate(client:)` に渡す、このツリーの番号。
        private let networkClientID = UUID()
        private var networkSubscriptions: [AnyCancellable] = []
        /// 環境設定で「ネットワーク」を出すか(`update` が写す)。
        private var showsNetwork = false
        /// `start` を通ったか(それまでは設定が変わっても探し始めない ―― `start` が始める)。
        private var hasStarted = false
        /// アンマウントのボタンを付けるボリューム(`FileBrowserEntry.isUnmountable`。ボリュームの一覧と一緒に読む)。
        private var unmountableMountPoints: Set<String> = []
        /// 見つからないフォルダの設定のパス(よく使う項目の行の印。MissingFolderSettings)。
        private var appliedMissingFolderPaths: Set<String> = []
        /// 「場所を指定…」で使う記録の表(よく使う項目のストアがつながっているもの)。
        private weak var missingFolderRecords: FileRecordStore?
        /// アンマウントしている最中のボリューム(`FileBrowserState.unmountingVolumePaths` の写し。ボタンを淡色にし、行に回転表示)。
        private var unmountingMountPoints: Set<String> = []
        /// ツリーの根: グループ(2026-12-05 までは、設定で先頭に「最近の項目」の行も出せた。FileBrowserLocation の型コメント)。
        private var roots: [Node] { groups }

        func start() {
            guard let outline else { return }
            outline.reloadData()
            // グループの見出しは開いた状態で始める(中の行は閉じている ―― 型コメント)。
            for group in groups { outline.expandItem(group) }
            reloadVolumes()
            hasStarted = true
            if showsNetwork { startNetworkServers() }
            watcher = FolderChangeWatcher(onEvents: { [weak self] events in
                // ファイルの書き換えだけの知らせでは読み直さない(ツリーにはフォルダしか出ないので何も変わらない。
                // `FolderChangeWatcher.Event.isFileModificationOnly`。2026-10-05 の効率の監査 B13)。
                let events = events.filter { !$0.isFileModificationOnly }
                guard !events.isEmpty else { return }
                // FSEvents 自身のキューから呼ばれる(FolderChangeWatcher.init のコメント)。
                Task { @MainActor [weak self] in self?.handleExternalChange(events) }
            })
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadRemoteExpandedRows() }
            }
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                         NSWorkspace.didRenameVolumeNotification] {
                volumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reloadVolumes() }
                })
            }
        }

        func stop() {
            hasStarted = false
            stopNetworkServers()
            let center = NSWorkspace.shared.notificationCenter
            volumeObservers.forEach(center.removeObserver)
            volumeObservers.removeAll()
            if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
            activationObserver = nil
            watcher?.tearDown()
            watcher = nil
        }

        // MARK: 外での変更

        /// 開いている行が変わったら、見張るフォルダを入れ替える。開閉が続いても 1 回にまとめる(次のランループで)。
        ///
        /// 根の行の書き方(記号リンクを解いたパス。`FileBrowserTreeWatchPlan`)は**根ごとに 1 回だけ** FileIO の上で調べて覚える
        /// (2026-10-10 の監査の 1)。ここは行の子を読み終えるたび・右ペインの一覧を取り込むたびに呼ばれるので、以前は呼ばれるたびに
        /// すべての根を解き直していた ―― 何も変わらない回にもスレッドを起こし、リンクの先が応答しない共有なら 1 回 30 秒塞がった
        /// スレッドが積もった。覚えた書き方は、根をたたんだとき(開き直せば調べ直す)とマウント表が変わったときに捨てる。
        /// 調べている最中の根の配下の行は、調べ終えるまで見張らない(調べ終えたらもう一度ここを通る)。
        private func scheduleWatchUpdate() {
            guard !watchUpdateScheduled else { return }
            watchUpdateScheduled = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.watchUpdateScheduled = false
                guard let watcher = self.watcher else { return }
                let mounts = MountTable.current()
                let mountPoints = mounts.entries.map(\.mountPoint)
                if mountPoints != self.rootSpellingsMountPoints {
                    // マウントされた・外れた共有の上へリンクが向くようになったかもしれない。調べ直す(調べている最中の結果も捨てる)。
                    self.rootSpellingsMountPoints = mountPoints
                    self.rootSpellings = [:]
                    self.rootSpellingsGeneration &+= 1
                    self.rootsBeingResolved = []
                }
                let (rows, rootPaths) = self.expandedLocalRows(mounts: mounts)
                let openRoots = Set(rootPaths)
                self.rootSpellings = self.rootSpellings.filter { openRoots.contains($0.key) }
                let unknown = rootPaths.filter { self.rootSpellings[$0] == nil && !self.rootsBeingResolved.contains($0) }
                if !unknown.isEmpty { self.resolveRootSpellings(unknown, mounts: mounts) }
                let plan = FileBrowserTreeWatchPlan.make(
                    rows: rows, roots: rootPaths.compactMap { self.rootSpellings[$0] },
                    pendingRoots: openRoots.subtracting(self.rootSpellings.keys), mountTable: mounts
                )
                self.watchPlan = plan
                await watcher.watch(plan.watchedPaths)
            }
        }

        /// 根の書き方を FileIO の上で調べ、覚えてから見張りを作り直す(`scheduleWatchUpdate`)。同じ根を重ねて調べない。
        private func resolveRootSpellings(_ rootPaths: [String], mounts: MountTable) {
            rootsBeingResolved.formUnion(rootPaths)
            let generation = rootSpellingsGeneration
            Task { @MainActor [weak self] in
                let resolved = await FileIO.perform {
                    rootPaths.map { FileBrowserTreeWatchPlan.RootSpellings.make(rowPath: $0, mountTable: mounts) }
                }
                guard let self, self.rootSpellingsGeneration == generation else { return }
                self.rootsBeingResolved.subtract(rootPaths)
                for spellings in resolved { self.rootSpellings[spellings.rowPath] = spellings }
                self.scheduleWatchUpdate()
            }
        }

        /// 見張るフォルダと、知らせのパスを行のパスへ読み替える表(`FileBrowserTreeWatchPlan`)。
        private var watchPlan = FileBrowserTreeWatchPlan.empty
        /// 開いている根の行の書き方(根の行のパス → 書き方。`scheduleWatchUpdate`)。
        private var rootSpellings: [String: FileBrowserTreeWatchPlan.RootSpellings] = [:]
        /// いま FileIO の上で書き方を調べている根の行のパス。
        private var rootsBeingResolved: Set<String> = []
        /// 書き方を調べたときのマウント表(マウント先の並び)。変わったら調べ直す。
        private var rootSpellingsMountPoints: [String] = []
        /// 覚えた書き方を捨てた回数(捨てる前に始めた調べの結果を据えない)。
        private var rootSpellingsGeneration = 0

        /// 開いている(子を読む)ローカルの行のパスと、そのうち根の行(ボリューム・ホーム・よく使う項目)のパス。
        /// **ネットワーク上の行は含めない**(FSEvents はそこでは飛ばず、応答しない共有では生成が 30 秒塞ぐ。
        /// そちらはアクティブ化の `reloadRemoteExpandedRows` が追いつかせる。2026-09-14 の監査の 4)。
        private func expandedLocalRows(mounts: MountTable) -> (rows: [String], roots: [String]) {
            guard let outline else { return ([], []) }
            var rows: [String] = []
            var roots: [String] = []
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.loadsChildren, let url = node.url,
                      outline.isItemExpanded(node), !mounts.isRemote(url)
                else { continue }
                let path = FileBrowserState.id(for: url)
                rows.append(path)
                if node.kind != .folder, !roots.contains(path) { roots.append(path) }
            }
            return (rows, roots)
        }

        /// FSEvents が知らせたパス(ファイル単位)の親と、そのもの(フォルダ自身の中身の変化)の行を読み直す。知らせのパスは
        /// 記号リンクを解いた書き方なので、リンクを含む根の下の行の書き方へも読み替えて当てる(`FileBrowserTreeWatchPlan`)。
        /// **あふれた知らせ**(`mustScanSubdirectories`。個別の変更が省かれている)は、そのパスの配下の開いている行を全部読み直す
        /// (右ペインの `eventsRequireReload` と同じ扱い。以前はそのパスと親の行しか読み直さなかった)。
        private func handleExternalChange(_ events: [FolderChangeWatcher.Event]) {
            guard !events.isEmpty else { return }
            var ids = Set<String>()
            var subtrees: [String] = []
            for event in events {
                // **URL を作らずに文字列で親を求める**(2026-09-14 の 2 回目の監査 17)。`URL(fileURLWithPath:)` は `isDirectory:` を
                // 渡さないとパスを stat するので、ダウンロードが続くフォルダでは FSEvents のパスごとにメインの上で stat が走っていた。
                // 行の id は末尾の / を持たないパス(FileBrowserState.id(for:))なので、揃えて比べられる。
                let path = MountTable.normalized(FileBrowserState.pathOutsideDataVolume(event.path))
                for spelling in watchPlan.rowPaths(forEventPath: path) {
                    ids.insert(spelling)
                    ids.insert((spelling as NSString).deletingLastPathComponent)
                    if event.mustScanSubdirectories { subtrees.append(spelling) }
                }
            }
            reloadExpandedRows(in: ids, subtrees: subtrees)
        }

        /// 最後に応えたフォルダの許可の変化(`FileBrowserState.folderAccessRevision`)。
        private var appliedFolderAccessRevision = 0

        /// フォルダの許可が付いた・外れた後に、開いているのに子が空の行を読み直し、三角の有無が分からなかった閉じた行を調べ直す
        /// (2026-10-04 の監査 FBU-5)。読めないフォルダの子の読み込みは黙って空になり、三角は `hasSubdirectory` が nil で出たままに
        /// なる。以前は許可の後も、たたんで開き直すまで空だった。ネットワーク上の閉じた行は調べない(`reprobe` の決まり)。
        private func reloadRowsAfterAccessChange() {
            guard let outline else { return }
            let mounts = MountTable.current()
            var collapsed: [Node] = []
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.loadsChildren, let url = node.url else { continue }
                if outline.isItemExpanded(node) {
                    if node.children?.isEmpty == true { loadChildren(of: node) }
                } else if node.hasSubfolders == nil, !mounts.isRemote(url) {
                    collapsed.append(node)
                }
            }
            reprobe(collapsed)
        }

        /// 共有の上の開いている行を読み直す(FSEvents が当てにならない。型コメント「外での変更」)。
        private func reloadRemoteExpandedRows() {
            guard let outline else { return }
            let mounts = MountTable.current()
            var ids = Set<String>()
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.loadsChildren, let url = node.url,
                      outline.isItemExpanded(node), mounts.isRemote(url)
                else { continue }
                ids.insert(FileBrowserState.id(for: url))
            }
            if !ids.isEmpty { reloadExpandedRows(in: ids) }
        }

        func update(from view: FileBrowserTreeView) {
            guard let outline else { return }
            state = view.state
            if networkServers == nil, let directory = view.networkServers { networkServers = directory }
            // 環境設定「ツリーに「ネットワーク」を表示」の切り替え。OFF にしたらグループを引っ込め、探すのもやめる。
            if view.showsNetwork != showsNetwork {
                showsNetwork = view.showsNetwork
                if hasStarted {
                    if showsNetwork { startNetworkServers() } else { stopNetworkServers() }
                }
            }
            actions = view.actions
            favoriteLocations = view.favoriteLocations
            var needsRedraw = false
            // 「隠しファイルを表示」を切り替えたら、開いている行の子と閉じている行の三角を読み直す(右ペインと揃える。
            // 開いていた隠しフォルダの行は、隠すと子ごと消える)。最初の update(makeNSView から)では、まだ何も読んでいない。
            if view.state.showsHiddenFiles != includesHidden {
                includesHidden = view.state.showsHiddenFiles
                reloadExpandedRows(in: nil)
            }
            if view.outlineWidth != outlineWidth || view.locale != locale
                || view.allowsEditingFavorites != allowsEditingFavorites {
                outlineWidth = view.outlineWidth
                locale = view.locale
                allowsEditingFavorites = view.allowsEditingFavorites
                outline.outlineWidth = outlineWidth
                needsRedraw = true
            }
            // フォルダの許可が変わった(FileBrowserState.handleFolderAccessChange。FBU-5)。読めずに空だった行を読み直す。
            if view.state.folderAccessRevision != appliedFolderAccessRevision {
                appliedFolderAccessRevision = view.state.folderAccessRevision
                reloadRowsAfterAccessChange()
            }
            if view.state.cutPaths != appliedCutPaths {
                appliedCutPaths = view.state.cutPaths
                if !needsRedraw { applyCutAppearance() }
            }
            // アンマウントを始めた・終えた(ツリーの印・右ペインの右クリックのどちらからでも)。ボリュームの行の印と回転表示を描き直す。
            if view.state.unmountingVolumePaths != unmountingMountPoints {
                let changed = view.state.unmountingVolumePaths.symmetricDifference(unmountingMountPoints)
                unmountingMountPoints = view.state.unmountingVolumePaths
                if !needsRedraw {
                    for node in volumesGroup.children ?? []
                    where node.url.map({ changed.contains($0.standardizedFileURL.path) }) == true && outline.row(forItem: node) >= 0 {
                        outline.reloadItem(node)
                    }
                }
            }
            if view.childSort != childSort {
                childSort = view.childSort
                resortLoadedChildren()
            }
            // 右ペインが表示中のフォルダを読み終えた。同じフォルダの行の子をその値に揃える(FileBrowserState.LoadedFolderListing)。
            if let listing = view.state.loadedFolderListing, listing.serial != appliedPaneListingSerial {
                appliedPaneListingSerial = listing.serial
                adoptPaneListing(listing)
            }
            // 見つからないよく使う項目の顔ぶれが変わったら、その行の印を描き直す(段 5)。
            if view.missingFolders.paths != appliedMissingFolderPaths {
                appliedMissingFolderPaths = view.missingFolders.paths
                missingFolderRecords = view.favoriteLocations.fileRecords
                outline.reloadItem(favoritesGroup, reloadChildren: true)
            }
            if view.favoriteLocations.items != appliedFavorites {
                appliedFavorites = view.favoriteLocations.items
                // 同じ項目(id と場所が同じ)の行は同じ Node を使い回す(2026-09-14 の 2 回目の監査。以前は並べ替えるたびに作り直したので、
                // NSOutlineView が開閉を項目の同一性で覚えている都合で、開いていた行が閉じた)。
                let previousFavorites = favoritesGroup.children ?? []
                favoritesGroup.children = appliedFavorites.map { item in
                    previousFavorites.first { $0.kind == .favorite(item.id) && $0.url == item.url }
                        ?? Node(kind: .favorite(item.id), url: item.url, name: item.url.lastPathComponent)
                }
                outline.reloadItem(favoritesGroup, reloadChildren: true)
                outline.expandItem(favoritesGroup)
                scheduleWatchUpdate()
                // 行を作り直すと選択が外れる。いまのフォルダの行を選び直す(2026-09-14 の実機検証で発見。並べ替えで、表示中の
                // よく使う項目の行の選択が消えた)。下の `folderID != appliedFolderID` はフォルダが変わらないと通らない。
                applySelection(folderID: appliedFolderID ?? nil)
            }
            if needsRedraw {
                outline.reloadData()
                for group in groups { outline.expandItem(group) }
            }
            if let change = view.state.fileSystemChange, change != appliedChange {
                appliedChange = change
                reloadExpandedRows(in: change.isUnknownScope ? nil : change.folderIDs)
            }
            // 右ペインの場所の鍵(フォルダはパス、コンピュータは nil)。
            let folderID = view.state.location.selectionKey
            if view.expandsToCurrentFolder != expandsToCurrentFolder {
                // ON にしたら、いまのフォルダまで開く。OFF にしたら走っている展開をやめる。
                expandsToCurrentFolder = view.expandsToCurrentFolder
                revealGeneration += 1
                pendingRevealFolderID = expandsToCurrentFolder ? folderID : nil
            }
            if folderID != appliedFolderID || needsRedraw {
                if folderID != appliedFolderID {
                    revealGeneration += 1
                    pendingRevealFolderID = expandsToCurrentFolder ? folderID : nil
                }
                appliedFolderID = folderID
                applySelection(folderID: folderID)
            }
            // 右ペインからの Tab(型コメント「Tab でのペインの行き来」)。
            if let request = view.state.focusRequest, request.pane == .tree, request != appliedFocusRequest {
                appliedFocusRequest = request
                focusTree(folderID: folderID)
            }
            startPendingRevealIfReady()
        }

        // MARK: Return で行を開閉する

        /// 選ばれている行の Return(型コメント「Return で行を開閉する」)。
        func handleReturn() {
            guard let outline, outline.selectedRow >= 0, let node = outline.item(atRow: outline.selectedRow) as? Node,
                  node.loadsChildren, let entry = node.entry, let actions
            else { return }
            actions.openTreeRow(entry) { [weak self, weak node] in
                guard let self, let outline = self.outline, let node else { return }
                // 調べている間に別の行へ移っていたら、その行は触らない。
                guard outline.selectedRow >= 0, outline.item(atRow: outline.selectedRow) as? Node === node else { return }
                if outline.isItemExpanded(node) {
                    outline.collapseItem(node)
                } else if node.hasSubfolders != false {
                    outline.expandItem(node)
                }
            }
        }

        // MARK: コピー・カット・ペースト

        /// 選ばれている行(型コメント「コピー・カット・ペースト」)。グループの見出しは対象にしない。
        private var editTarget: FileBrowserTreeEditTarget? {
            guard let outline, outline.selectedRow >= 0, let node = outline.item(atRow: outline.selectedRow) as? Node,
                  node.loadsChildren, let entry = node.entry
            else { return nil }
            return FileBrowserTreeEditTarget(entry: entry, isRoot: node.kind != .folder)
        }

        func canPerformEdit(_ command: FileBrowserEditCommand) -> Bool {
            actions?.canPerformInTree(command, on: editTarget) ?? false
        }

        func performEdit(_ command: FileBrowserEditCommand) {
            actions?.performInTree(command, on: editTarget)
        }

        // MARK: Tab でのペインの行き来

        /// 焦点を受ける。現在のフォルダの行が見えていなければ、そこまで開いてから(`reveal` の終わりで受ける)。
        private func focusTree(folderID: String?) {
            guard let outline else { return }
            if folderID == nil || row(forSelectionKey: folderID) >= 0 {
                applySelection(folderID: folderID)
                // SwiftUI の更新の中から呼ばれる(`update`)ので、焦点は更新の外で動かす。
                DispatchQueue.main.async { [weak outline] in
                    guard let outline, let window = outline.window else { return }
                    window.makeFirstResponder(outline)
                }
                return
            }
            revealGeneration += 1
            focusRevealGeneration = revealGeneration
            pendingRevealFolderID = folderID
        }

        /// 開き終えた(または開けなかった)展開の世代で焦点を受ける。世代が進んでいれば(別の行をクリックした・別のフォルダへ移った)受けない。
        private func takeFocusIfRequested(for generation: Int) {
            guard focusRevealGeneration == generation, revealGeneration == generation else { return }
            focusRevealGeneration = nil
            guard let outline, let window = outline.window else { return }
            window.makeFirstResponder(outline)
        }

        // MARK: 作り直しても開き具合と位置は残す

        /// 行を指す控えの鍵: 根(ボリュームはパス、ホーム、よく使う項目は id)+ その行のパス。同じフォルダが別の根の下にも出るので、
        /// 根まで含めて見分ける。グループの見出しは鍵を持たない(いつも開いている)。
        private func restoreKey(for node: Node) -> String? {
            guard let outline, let url = node.url else { return nil }
            var root = node
            while let parent = outline.parent(forItem: root) as? Node, !parent.isGroup { root = parent }
            let rootKey: String
            switch root.kind {
            case .volume: rootKey = "volume:" + (root.url.map { FileBrowserState.id(for: $0) } ?? "")
            case .home: rootKey = "home"
            case .favorite(let id): rootKey = "favorite:" + id.uuidString
            case .group, .folder, .networkServer, .networkNotice: return nil
            }
            return rootKey + "|" + FileBrowserState.id(for: url)
        }

        /// 開き直しと位置の戻しが終わるまで、ツリーを透明にしておく(2026-09-27、表示の切り替えの監査)。
        ///
        /// 開き直しは子を 1 段ずつ非同期で読むので、以前は行が上から順に開いていく様子が見え、開き終えてから位置へ跳んでいた。
        /// 隠しておき、戻し終えたら見せる(位置は `restoreScrollOrigin` が戻し、戻した時点で見せる)。子を読むのが遅い場所
        /// (共有など)で待たせすぎないよう、`maximumConcealment` 秒経ったら途中でも見せる(残りは今までどおり見えながら開く)。
        /// 子の一覧を控えから同期で組み立てる案は採らなかった ―― ボリュームの一覧もその都度 `FileIO` で読んでおり、控えた
        /// 子が古いまま一度描かれると、読み直した時点で行が入れ替わるのが見える(隠す時間はローカルなら数十ミリ秒)。
        func concealUntilRestored() {
            guard let saved = pendingRestore, let scrollView,
                  !saved.expandedKeys.isEmpty || saved.scrollOrigin != .zero
            else { return }
            scrollView.alphaValue = 0
            concealGeneration += 1
            let mine = concealGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.maximumConcealment) { [weak self] in
                guard let self, self.concealGeneration == mine else { return }
                self.revealTree()
            }
        }

        /// 隠しておく上限(秒)。
        private static let maximumConcealment: TimeInterval = 0.5
        private var concealGeneration = 0

        /// 隠していたツリーを見せる(位置を戻している途中なら、戻した時点で `HomeWheelScrollView` が見せる)。
        private func revealTree() {
            concealGeneration += 1
            guard let scrollView, scrollView.pendingRestoreOrigin == nil else { return }
            scrollView.alphaValue = 1
        }

        /// 捨てるツリーの開いている行(上から。親が先に来る)と位置を控える(`dismantleNSView` から)。
        func saveTreeState(scrollOrigin: CGPoint) {
            guard let outline, let state else { return }
            var expanded: [String] = []
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.loadsChildren, outline.isItemExpanded(node),
                      let key = restoreKey(for: node)
                else { continue }
                expanded.append(key)
            }
            // 開き直す途中で捨てられたら、まだ開いていない行の控えも引き継ぐ(次に作ったときに続きから)。
            if let pending = pendingRestore {
                for key in pending.expandedKeys where !expanded.contains(key) { expanded.append(key) }
            }
            state.saveTreeState(FileBrowserState.SavedTreeState(
                expandedKeys: expanded, scrollOrigin: pendingRestore?.scrollOrigin ?? scrollOrigin
            ))
        }

        /// 控えた行を上から順に開き直し、開き終えたら位置を戻す(ボリュームの一覧を読み終えた時点で呼ぶ)。
        private func restorePendingTreeState() {
            guard let saved = pendingRestore else { return }
            let generation = revealGeneration
            let startOrigin = scrollView?.contentView.bounds.origin
            Task { [weak self] in
                guard let self else { return }
                for key in saved.expandedKeys {
                    guard self.revealGeneration == generation, let outline = self.outline else { break }
                    // 親は先に開いてあるので、見えている行から探せる。無ければ(消えた・たためない)飛ばす。
                    guard let node = (0..<outline.numberOfRows).lazy
                        .compactMap({ outline.item(atRow: $0) as? Node })
                        .first(where: { $0.loadsChildren && self.restoreKey(for: $0) == key })
                    else { continue }
                    _ = await self.expandedChildren(of: node, generation: generation)
                }
                self.pendingRestore = nil
                // 途中でやめた・戻さなかったときも、隠したままにしない(`concealUntilRestored`)。
                defer { self.revealTree() }
                guard self.revealGeneration == generation, let outline = self.outline, let scroll = self.scrollView else { return }
                self.applySelection(folderID: self.appliedFolderID ?? nil)
                // 開き直している間に利用者がスクロールしたら、そのまま(位置を奪わない)。
                if scroll.contentView.bounds.origin == startOrigin, outline.numberOfRows > 0 {
                    scroll.restoreScrollOrigin(saved.scrollOrigin)
                }
            }
        }

        // MARK: 子の並び

        /// 行の子を今の並びで並べる。読み込んだ値を持たない行が混じっていたら(来ないはず)名前順にする。
        private func sortedChildren(_ nodes: [Node]) -> [Node] {
            let pairs = nodes.compactMap { node in node.listing.map { ($0, node) } }
            guard pairs.count == nodes.count else {
                return nodes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
            let byID = Dictionary(pairs.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first })
            return childSort.sorted(pairs.map(\.0)).compactMap { byID[$0.id] }
        }

        /// 並べ替えの基準が変わったら、読み込み済みの子を読み直さずに並べ直す(型コメント「子の並び」)。
        /// 上の行から順に見て、並びが変わった行だけ描き直す(同じ Node を使うので開閉はそのまま残る)。
        private func resortLoadedChildren() {
            guard let outline else { return }
            var stack = groups.flatMap { $0.children ?? [] }
            var changed = false
            while let node = stack.popLast() {
                guard let children = node.children, !children.isEmpty else { continue }
                let sorted = sortedChildren(children)
                if !zip(sorted, children).allSatisfy({ $0 === $1 }) {
                    node.children = sorted
                    outline.reloadItem(node, reloadChildren: true)
                    changed = true
                }
                stack.append(contentsOf: sorted)
            }
            if changed { applySelection(folderID: appliedFolderID ?? nil) }
        }

        // MARK: 現在のフォルダまで開く

        /// 右ペインが現在のフォルダを読み終えていれば開き始める(型コメント)。まだ読んでいる間は待つ
        /// (読み終わりの `isLoading` の変化でまた `update` が呼ばれる)。
        private func startPendingRevealIfReady() {
            guard let target = pendingRevealFolderID, let state else { return }
            guard FileBrowserState.id(of: state.currentFolder) == target, state.loadError == nil else {
                pendingRevealFolderID = nil
                // 開けないが、焦点は受ける(Tab から。型コメント「Tab でのペインの行き来」)。
                takeFocusIfRequested(for: revealGeneration)
                return
            }
            guard !state.isLoading, hasLoadedVolumes else { return }
            pendingRevealFolderID = nil
            let mine = revealGeneration
            Task { [weak self] in await self?.reveal(target, generation: mine) }
        }

        private func reveal(_ target: String, generation: Int) async {
            // 出口はどれも、Tab から頼まれていれば焦点を受ける。
            defer { takeFocusIfRequested(for: generation) }
            let roots = groups.flatMap { $0.children ?? [] }.compactMap { node in node.url.map { (node, $0.path) } }
            guard let plan = FileBrowserTreePath.plan(to: target, roots: roots.map(\.1)) else { return }
            var node = roots[plan.rootIndex].0
            var reachedTarget = plan.steps.isEmpty
            /// この展開で開いた行(道筋が切れたらたたみ直す)。
            var opened: [Node] = []
            for (offset, step) in plan.steps.enumerated() {
                let wasExpanded = outline?.isItemExpanded(node) ?? true
                guard let children = await expandedChildren(of: node, generation: generation) else { break }
                if !wasExpanded { opened.append(node) }
                guard let index = FileBrowserTreePath.index(of: step, in: children.map { $0.url?.path ?? "" }) else { break }
                node = children[index]
                reachedTarget = offset == plan.steps.count - 1
            }
            guard revealGeneration == generation, let outline else { return }
            if !reachedTarget {
                for item in opened.reversed() { outline.collapseItem(item) }
                applySelection(folderID: appliedFolderID ?? nil)
                return
            }
            applySelection(folderID: appliedFolderID ?? nil)
            let row = outline.row(forItem: node)
            // 見えていなければ中央へ(2026-11-29、利用者の点検の依頼 ―― 以前は scrollRowToVisible で、今のフォルダの行がツリーの
            // 端に来ていた。右の一覧の `ScrollPlacement.centeredIfHidden` と同じ)。
            if row >= 0 { outline.enclosingScrollView?.scrollToCenterVerticallyIfHidden(outline.rect(ofRow: row)) }
        }

        /// 行を開いて、子を読み終えるまで待つ。開けなかった・途中でやめたら nil。
        private func expandedChildren(of node: Node, generation: Int) async -> [Node]? {
            guard revealGeneration == generation, let outline else { return nil }
            if !outline.isItemExpanded(node) {
                if node.hasSubfolders == false {
                    // 三角を消した後で(Finder などで)サブフォルダができている。右ペインがその配下を読めた以上、ある。
                    node.hasSubfolders = nil
                    outline.reloadItem(node, reloadChildren: false)
                }
                outline.expandItem(node)
                // ドラッグ中は開かない(shouldExpandItem)。
                guard outline.isItemExpanded(node) else { return nil }
            }
            // 読み直しが重なったら、いちばん新しい読み込みまで待つ。
            while let task = node.childrenTask {
                await task.value
                if node.childrenTask == task { break }
            }
            guard revealGeneration == generation, let outline = self.outline, outline.isItemExpanded(node) else {
                return nil
            }
            return node.children
        }

        /// 右ペインの場所の鍵を持つ行(無ければ -1)。
        private func row(forSelectionKey folderID: String?) -> Int {
            guard let outline, let folderID else { return -1 }
            for row in 0..<outline.numberOfRows {
                if let node = outline.item(atRow: row) as? Node, node.selectionKey == folderID { return row }
            }
            return -1
        }

        /// 右ペインのフォルダの行を選ぶ(見えていなければ選択を外す)。
        private func applySelection(folderID: String?) {
            guard let outline else { return }
            let target = row(forSelectionKey: folderID)
            let indexes = target >= 0 ? IndexSet(integer: target) : IndexSet()
            guard indexes != outline.selectedRowIndexes else { return }
            isApplyingSelection = true
            outline.selectRowIndexes(indexes, byExtendingSelection: false)
            isApplyingSelection = false
        }

        private func reloadVolumes() {
            volumeLoadGeneration += 1
            let mine = volumeLoadGeneration
            Task { [weak self] in
                let volumes = await FileIO.perform { FileBrowserListing.volumeEntries(mountTable: .current()) }
                guard let self, let outline = self.outline, self.volumeLoadGeneration == mine else { return }
                self.unmountableMountPoints = Set(volumes.filter(\.isUnmountable).map { $0.url.standardizedFileURL.path })
                let sorted = volumes.sorted { lhs, rhs in
                    // 起動ボリュームを先頭に、残りは名前順(Finderのサイドバーと同じ)。
                    if (lhs.url.path == "/") != (rhs.url.path == "/") { return lhs.url.path == "/" }
                    return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
                }
                // 残っているボリュームの行は同じ Node を使い回す(着脱のたびに作り直すと、ほかのボリュームの開いていた行が閉じた。
                // 2026-09-14 の 2 回目の監査)。名前が変わったら作り直す(行の名前は Node が持つ)。
                let previousVolumes = self.volumesGroup.children ?? []
                self.volumesGroup.children = sorted.map { volume in
                    previousVolumes.first { $0.url == volume.url && $0.name == volume.displayName }
                        ?? Node(kind: .volume, url: volume.url, name: volume.displayName)
                }
                outline.reloadItem(self.volumesGroup, reloadChildren: true)
                outline.expandItem(self.volumesGroup)
                self.scheduleWatchUpdate()
                self.applySelection(folderID: self.appliedFolderID ?? nil)
                self.hasLoadedVolumes = true
                self.restorePendingTreeState()
                self.startPendingRevealIfReady()
            }
        }

        /// 自分の操作で中身が変わったフォルダのうち、**開いていて子を読み終えている行だけ**を読み直す
        /// (段階3の既知の制限「たたんで開き直すまで反映されない」の手当て。閉じた行は次に開いたときに読む)。
        /// - Parameter folderIDs: nil はどこが変わったか分からない(取り消し・やり直し)。見えている行を全部見直す。
        ///
        /// **変更日で並べているときは、変わったフォルダの親の行も読み直す**(2026-09-17、ユーザー報告)。中身が変わったフォルダは
        /// 自分の変更日も変わるので、親の行の子の並びが変わる。以前は変わったフォルダ自身とその中身しか読み直さなかったので、
        /// 右ペインのフォルダから(親の違う)ツリーのサブフォルダへファイルを運んでも、運び先の親の行が並び替わらず、
        /// たたんで開き直すまで古い順のままだった(操作の `affected` は運び先と運び元のフォルダだけ。FSEvents も
        /// 運んだファイルのパスしか知らせない)。変わるのは変更日だけ(作成日は変わらず、フォルダはサイズを持たない)。
        /// - Parameter subtrees: 配下の開いている行も全部読み直すパス(あふれた FSEvents の知らせ。`handleExternalChange`)。
        private func reloadExpandedRows(in folderIDs: Set<String>?, subtrees: [String] = []) {
            guard let outline else { return }
            let parentIDs: Set<String> = childSort.key == .modificationDate
                ? Set((folderIDs ?? []).map { ($0 as NSString).deletingLastPathComponent })
                : []
            var collapsed: [Node] = []
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? Node, node.loadsChildren, let url = node.url else { continue }
                let id = FileBrowserState.id(for: url)
                let isChanged = folderIDs?.contains(id) ?? true
                    || subtrees.contains { MountTable.path(id, isAtOrUnder: $0) }
                if outline.isItemExpanded(node) {
                    // 親として並びだけ変わりうる行は、開いているときだけ読み直す(閉じた行の三角の有無は変わらない)。
                    if isChanged || parentIDs.contains(id), node.children != nil { loadChildren(of: node) }
                } else if isChanged, node.hasSubfolders != nil {
                    // 閉じている行も、中でフォルダを作った・運び込んだ・運び出したなら三角の有無が変わる。
                    collapsed.append(node)
                }
            }
            reprobe(collapsed)
        }

        /// 閉じている行の「サブフォルダがあるか」を調べ直し、変わっていれば行を描き直す。
        ///
        /// **まとめて 1 本の FileIO で順に調べる**(2026-09-14 の監査)。FileIO は投げるたびに新しいスレッドを起こすので、
        /// 1 行ずつ投げると、取り消し・やり直し(どこが変わったか分からないので見えている行を全部見直す)のたびに閉じた行の数だけ
        /// スレッドが同時に立った。
        private func reprobe(_ nodes: [Node]) {
            let targets = nodes.compactMap { node in node.url.map { (WeakNode(node: node), $0) } }
            guard !targets.isEmpty else { return }
            let weakNodes = targets.map(\.0)
            let urls = targets.map(\.1)
            let includesHidden = self.includesHidden
            Task { [weak self] in
                let results = await FileIO.perform {
                    urls.map { DirectoryProbe.hasSubdirectory(at: $0, includesHidden: includesHidden) }
                }
                guard let self, let outline = self.outline else { return }
                for (weakNode, result) in zip(weakNodes, results) {
                    guard let node = weakNode.node, node.hasSubfolders != result, !outline.isItemExpanded(node) else { continue }
                    node.hasSubfolders = result
                    outline.reloadItem(node, reloadChildren: false)
                }
            }
        }

        private struct WeakNode {
            weak var node: Node?
        }

        /// 子の行に出るもの: どの行か(並びも)、三角の有無、淡く描くか(隠しフォルダ)。読み直しの前後で比べる(`startLoadingChildren`)。
        /// 名前は Node ごとに決まっている(名前が変われば別のパス = 別の Node)。カットの淡さは `applyCutAppearance` が別に直す。
        private struct ShownChild: Equatable {
            let node: ObjectIdentifier
            let hasSubfolders: Bool?
            let isHidden: Bool

            init(_ node: Node) {
                self.node = ObjectIdentifier(node)
                hasSubfolders = node.hasSubfolders
                isHidden = node.listing?.isHidden == true
            }
        }

        /// 行の子を読む。**読んでいる最中なら重ねずに、読み終えてから 1 回だけ読み直す**(2026-09-14 の 2 回目の監査 17)。
        /// 以前は前の読み込みを残したまま新しい読み込みを始めたので、開いたダウンロードフォルダの中でダウンロードが続くと
        /// 0.3 秒ごとに FileIO のスレッドが 1 本ずつ立ち(応答しない共有なら戻らないまま積もる)、いちばん新しい読み込みが
        /// 次々に差し替わるので「現在のフォルダまで開く」の待ちも終わらなかった。
        private func loadChildren(of node: Node) {
            guard node.url != nil else { return }
            if node.isLoadingChildren {
                node.needsReloadAfterLoad = true
                return
            }
            startLoadingChildren(of: node)
        }

        private func startLoadingChildren(of node: Node) {
            guard let url = node.url else { return }
            node.isLoadingChildren = true
            node.needsReloadAfterLoad = false
            // 世代は、たたんだ(`outlineViewItemDidCollapse`)ときにだけ進む。読み直しの頼みでは進めない(進めると、読み直しが
            // 続く間ずっと結果を捨て続ける)。
            let mine = node.loadGeneration
            let includesHidden = self.includesHidden
            // 読み始めた順(右ペインの一覧とどちらが新しいかを決める。FileBrowserState.LoadedFolderListing の型コメント)。
            let readTicket = FileBrowserState.takeReadTicket()
            // 読み終えるのが遅ければ、行に回転表示を出す(R5-2。`DelayedProgressIndicator` と同じく、ちらつかないよう少し待つ)。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak node] in
                guard let self, let node, node.isLoadingChildren, node.loadGeneration == mine, !node.showsBusy else { return }
                node.showsBusy = true
                self.applyBusy(of: node)
            }
            node.childrenTask = Task { [weak self, weak node] in
                let folders: [(FileBrowserEntry, Bool?)]
                /// 読めたか(読めずに空になった回は、右ペインと比べない)。
                var didRead = true
                do {
                    folders = try await FileIO.perform {
                        // 三角のための問い合わせは、子を読むこの 1 回にまとめる(行を描くたびに調べない)。
                        // **ネットワーク越しでは調べない**(子の数だけ往復する)。マウント表はファイルシステムに触らない。
                        let probes = !MountTable.current().isRemote(url)
                        return try FileBrowserListing.entries(in: url, includesHidden: includesHidden, foldersOnly: true)
                            .filter(\.isNavigableFolder)
                            .map { ($0, probes ? DirectoryProbe.hasSubdirectory(at: $0.url, includesHidden: includesHidden) : nil) }
                    }
                } catch {
                    folders = []
                    didRead = false
                }
                guard let self, let node else { return }
                node.isLoadingChildren = false
                if node.showsBusy {
                    node.showsBusy = false
                    self.applyBusy(of: node)
                }
                defer {
                    // 読んでいる間に頼まれた読み直し(またはたたんで開き直した行)を、ここで 1 回だけ。
                    if node.needsReloadAfterLoad, let outline = self.outline, outline.isItemExpanded(node) {
                        self.startLoadingChildren(of: node)
                    }
                }
                guard let outline = self.outline, node.loadGeneration == mine, outline.isItemExpanded(node) else { return }
                node.childrenReadTicket = didRead ? readTicket : nil
                self.installChildren(folders, in: node, outline: outline, keepsKnownSubfolders: false)
                // 右ペインに出ているフォルダの行なら、右ペインの値と比べる(FileBrowserState.LoadedFolderListing の型コメント)。
                if didRead { self.reconcileWithPane(node: node) }
            }
        }

        /// 読んだ子(フォルダの行と、三角の有無)を行に入れ、今の並びで並べ、行に出るものが変わったときだけ描き直す。
        /// - Parameter keepsKnownSubfolders: 三角の有無を調べていない値(右ペインの一覧から組み直すとき)。いる子は今の三角を残す。
        /// - Returns: 新しく作った子の行(三角の有無はまだ分からない)。
        @discardableResult
        private func installChildren(
            _ folders: [(FileBrowserEntry, Bool?)], in node: Node, outline: NSOutlineView, keepsKnownSubfolders: Bool
        ) -> [Node] {
            // 読み直し(reloadExpandedRows)で開いている孫の行が閉じないよう、同じパスの行は同じ Node を使い回す
            // (NSOutlineView は開閉を項目の同一性で覚えている)。
            let previous = Dictionary(
                (node.children ?? []).compactMap { child in child.url.map { (FileBrowserState.id(for: $0), child) } },
                uniquingKeysWith: { first, _ in first }
            )
            let shownBefore = (node.children ?? []).map(ShownChild.init)
            var created: [Node] = []
            let children = folders.map { entry, hasSubfolders in
                let existing = previous[FileBrowserState.id(for: entry.url)]
                let child = existing ?? Node(kind: .folder, url: entry.url, name: entry.displayName)
                if existing == nil { created.append(child) }
                // 並べ替えの値(日付など)は読み直すたびに新しくする。
                child.listing = entry
                if keepsKnownSubfolders, existing != nil { return child }
                // 開いている孫の行は、読み直しの一瞬の判定で三角を消さない(開いたまま展開できない行になる)。
                if !(outline.isItemExpanded(child) && hasSubfolders == false) { child.hasSubfolders = hasSubfolders }
                return child
            }
            // 並べるのは結果を受け取ったこの時点の並び(読んでいる間に基準が変わっても古い順で入らない)。
            let sorted = sortedChildren(children)
            node.children = sorted
            // **行に出るものが何も変わっていなければ描き直さない**(2026-09-29、ユーザー報告「ほかの行を開閉すると、開いている
            // 行が開き直すように描き直される」)。読み直しは、フォルダの中のファイルが書き換わっただけでも頼まれる(FSEvents は
            // ファイル単位で知らせる)。`reloadItem(_:reloadChildren:)` は配下の行を全部作り直すので、そのたびに開いている行の
            // 配下がまるごと描き直されていた。開いた直後の最初の読み込みは、子が増えるのでここを通らない(空のフォルダなら
            // 描き直すものが無い)。
            if sorted.map(ShownChild.init) != shownBefore {
                outline.reloadItem(node, reloadChildren: true)
            }
            applySelection(folderID: appliedFolderID ?? nil)
            // 開いていた子が消えた(外で消された)なら、見張るフォルダも変わる。
            scheduleWatchUpdate()
            return created
        }

        // MARK: 右ペインと揃える

        /// 最後に揃えた右ペインの一覧の通し番号(`FileBrowserState.LoadedFolderListing`)。
        private var appliedPaneListingSerial: Int?

        /// 右ペインが読み終えた一覧を、同じフォルダの開いている行に当てる(`FileBrowserState.LoadedFolderListing` の型コメント)。
        /// 自分では読まない。子を読んでいる最中の行は飛ばす(読み終えたところで `reconcileWithPane` が比べる)。
        /// 行の子のほうが後に読み始めたもので、中身も違えば(この一覧を読んでいる間に変化があった)、組み直さずに右ペインに
        /// 読み直してもらう(`LoadedFolderListing.treeAction`)。
        private func adoptPaneListing(_ listing: FileBrowserState.LoadedFolderListing) {
            guard let outline, listing.includesHidden == includesHidden else { return }
            // 組み直すと行の番号が動くので、先に集める(同じフォルダが別の根の下にも出る)。
            let nodes = (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? Node }.filter { node in
                node.loadsChildren && node.selectionKey == listing.folderID && node.children != nil
                    && !node.isLoadingChildren && outline.isItemExpanded(node)
            }
            var asksPaneToReload = false
            for node in nodes {
                switch listing.treeAction(forTreeChildrenReadAt: node.childrenReadTicket, folders: shownListings(of: node)) {
                case .adopt: install(listing, in: node, outline: outline)
                case .keep: break
                case .askPaneToReload: asksPaneToReload = true
                }
            }
            if asksPaneToReload { state?.reloadForTree(folderID: listing.folderID) }
        }

        /// 右ペインの一覧で行の子を組み直す(三角の有無は、いる子は今のまま、新しく現れた子は調べ直す)。
        private func install(_ listing: FileBrowserState.LoadedFolderListing, in node: Node, outline: NSOutlineView) {
            let created = installChildren(
                listing.folders.map { ($0, nil) }, in: node, outline: outline, keepsKnownSubfolders: true
            )
            node.childrenReadTicket = listing.readTicket
            // 新しく現れた子の三角は調べ直す(ネットワーク上では調べない ―― 子を読むときと同じ決まり)。
            let mounts = MountTable.current()
            reprobe(created.filter { $0.url.map { !mounts.isRemote($0) } ?? false })
        }

        /// 行の子が持っている一覧の値(右ペインの一覧と比べる)。
        private func shownListings(of node: Node) -> [FileBrowserEntry] {
            (node.children ?? []).compactMap(\.listing)
        }

        /// 自分で読み終えた行の子を、右ペインに出ている同じフォルダの一覧と突き合わせる(`LoadedFolderListing.treeAction`)。
        /// - 右ペインがそのフォルダを読んでいる最中なら比べない(読み終えたら `adoptPaneListing` がこの行の値と比べる。以前はここで
        ///   読み直しを重ねて頼み、同じ知らせで読み始めた右ペインに、読み終えてからもう 1 回読ませていた ―― 2026-10-10 の監査の 4)。
        /// - 右ペインの一覧のほうが後に読み始めたものなら、その値を取る。こちらが新しく中身が違えば、右ペインに読み直してもらう。
        /// - 右ペインがまだ一度も読み終えていなければ何もしない(読み終えたら揃えに来る)。
        private func reconcileWithPane(node: Node) {
            guard let state, let outline, let key = node.selectionKey, state.location.selectionKey == key,
                  !state.isReadingFolder(key),
                  let listing = state.loadedFolderListing, listing.folderID == key, listing.includesHidden == includesHidden
            else { return }
            switch listing.treeAction(forTreeChildrenReadAt: node.childrenReadTicket, folders: shownListings(of: node)) {
            case .adopt: install(listing, in: node, outline: outline)
            case .keep: break
            case .askPaneToReload: state.reloadForTree(folderID: key)
            }
        }

        /// 行の回転表示を、見えているセルへ当てる(見えていなければ、次に作るセルが `viewFor` で当てる)。
        private func applyBusy(of node: Node) {
            guard let outline else { return }
            let row = outline.row(forItem: node)
            guard row >= 0, let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileBrowserCellView else { return }
            cell.setBusy(node.showsBusy)
        }

        // MARK: データ

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let node = item as? Node else { return roots.count }
            return node.children?.count ?? 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            // 数を答えた後に配列が変わっていても(1 回の update(from:) が roots を変え、reloadData の前に reloadItem する ――
            // 2026-10-25 のハング・クラッシュの監査 A7-4)範囲外で落ちない。`node.children?[index]` の `?` は配列が nil のときだけで、
            // 範囲は確かめない(以前の `?? Node(…)` は範囲外では効かなかった)。外れたら空の行を返し、続く読み直しで正される。
            guard let node = item as? Node else {
                return roots.indices.contains(index) ? roots[index] : Node(kind: .folder, url: nil, name: "")
            }
            guard let children = node.children, children.indices.contains(index) else {
                return Node(kind: .folder, url: nil, name: "")
            }
            return children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            // サブフォルダが無いと分かった行だけ三角を消す(型コメント)。
            (item as? Node)?.hasSubfolders != false
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            (item as? Node)?.isGroup ?? false
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            // サーバの行は選ばせない(クリックで繋ぐ ―― 型コメント「ネットワーク」)。
            guard let node = item as? Node else { return false }
            return !node.isGroup && !node.isNetworkRow
        }

        /// グループの見出し(ボリューム・ホーム・よく使う項目)には開閉の印を出さない(2026-09-14、ユーザー報告)。
        /// `.sourceList` のグループ行は、カーソルを乗せると右端に開閉の印(下向きの矢印)を出し、そのぶんセルが縮む。
        /// よく使う項目の見出しでは、右端の「＋」に合わせようとすると矢印が出て「＋」が左へずれ、押しにくかった。
        /// グループは常に開いておく(`expandItem(group)`)ので、たたむ手段は要らない。
        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
            !((item as? Node)?.isGroup ?? false)
        }

        /// **ドラッグ中は行を開かない**(スプリングローデッドを止める)。`NSOutlineView` はドラッグで静止した行を
        /// 自動で開くが、開いた直後はその行が受け口から外れ、マウスを動かさずに離したドロップが黙って断られた
        /// (ツリーの行へ落としたのに何も起きず、絵が元へ戻る。静止 1.2〜1.7 秒で開いた回は 5 回とも失敗、開いていない回は
        /// 成功。実機 2026-09-13。子の入れ方を `reloadItem` から `insertItems` に変えても同じ)。検討メモ §9 の
        /// 「スプリングローデッドは最初は入れない」にも合う。
        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
            !((outlineView as? FileBrowserOutlineView)?.isReceivingDrag ?? false)
        }

        func outlineViewItemWillExpand(_ notification: Notification) {
            guard let node = notification.userInfo?["NSObject"] as? Node, node.loadsChildren,
                  node.children == nil
            else { return }
            node.children = []
            loadChildren(of: node)
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            scheduleWatchUpdate()
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard let node = notification.userInfo?["NSObject"] as? Node, node.loadsChildren else { return }
            // たたんだら子を捨てる(型コメント)。次に開いたときに読み直す。
            node.children = nil
            node.loadGeneration += 1
            outline?.reloadItem(node, reloadChildren: true)
            scheduleWatchUpdate()
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            if case .group(let group) = node.kind {
                let identifier = NSUserInterfaceItemIdentifier("tree.group")
                let cell = (outlineView.makeView(withIdentifier: identifier, owner: nil) as? GroupCellView)
                    ?? GroupCellView(identifier: identifier)
                cell.configure(
                    title: String(localized: group.title, language: locale),
                    outlineWidth: outlineWidth,
                    showsAddButton: group == .favorites,
                    isAddEnabled: allowsEditingFavorites,
                    addHelp: String(localized: "Add Folder to Favorite Locations…", language: locale),
                    target: self, action: #selector(addFavorite(_:))
                )
                return cell
            }
            let identifier = NSUserInterfaceItemIdentifier("tree.row")
            let cell = (outlineView.makeView(withIdentifier: identifier, owner: nil) as? FileBrowserCellView)
                ?? FileBrowserCellView(identifier: identifier, showsIcon: true)
            switch node.kind {
            case .volume:
                cell.icon?.image = FileBrowserIconProvider.volumeIcon
                cell.configure(text: node.name, outlineWidth: outlineWidth)
            case .networkServer(let name):
                cell.icon?.image = FileBrowserIconProvider.networkServerIcon
                cell.configure(text: name, outlineWidth: outlineWidth)
            case .networkNotice:
                cell.icon?.image = FileBrowserIconProvider.networkNoticeIcon
                cell.configure(
                    text: String(localized: "Local network access isn’t allowed", language: locale),
                    color: .secondaryLabelColor, outlineWidth: outlineWidth
                )
            default:
                cell.icon?.image = FileBrowserIconProvider.folderIcon
                cell.configure(text: node.name, outlineWidth: outlineWidth)
            }
            if case .favorite = node.kind, let path = node.url.map({ MountTable.normalized($0.path) }),
               appliedMissingFolderPaths.contains(path) {
                // 見つからないよく使う項目(段 5)。印を押すと「場所を指定…」(MissingFolderMark と同じ印・同じ操作)。
                cell.setAccessory(
                    symbol: "exclamationmark.triangle.fill",
                    help: String(localized: "This folder can’t be found. Click to locate it.", language: locale),
                    outlineWidth: outlineWidth, target: self, action: #selector(locateFavorite(_:))
                )
                cell.accessoryButton?.isEnabled = allowsEditingFavorites
                cell.accessoryButton?.contentTintColor = .systemOrange
            } else if node.kind == .volume, let path = node.url?.standardizedFileURL.path, unmountableMountPoints.contains(path) {
                cell.setAccessory(
                    symbol: "eject",
                    help: String(format: String(localized: "Unmount “%@”", language: locale), node.name),
                    outlineWidth: outlineWidth, target: self, action: #selector(unmountVolume(_:))
                )
                cell.accessoryButton?.isEnabled = !unmountingMountPoints.contains(path)
            } else {
                cell.setAccessory(symbol: nil, help: "", outlineWidth: outlineWidth, target: nil, action: nil)
            }
            cell.alphaValue = isDimmed(node) ? 0.5 : 1
            cell.setBusy(node.showsBusy || isBusyServer(node) || isUnmounting(node))
            return cell
        }

        /// 淡く描く行か: カットしたフォルダと、隠しフォルダ(「隠しファイルを表示」のとき。右ペインと同じく Finder に揃える)。
        private func isDimmed(_ node: Node) -> Bool {
            isCut(node) || node.listing?.isHidden == true
        }

        /// カットしたフォルダの行か(リスト・アイコン表示の淡い表示と揃える。2026-09-19 の総点検 ―― それまでは右ペインで
        /// 淡くなったフォルダが、ツリーではふつうに見えていた)。
        private func isCut(_ node: Node) -> Bool {
            guard !appliedCutPaths.isEmpty, !node.isGroup, let entry = node.entry, let state else { return false }
            return state.isCut(entry)
        }

        /// 見えている行の淡さを、いまのカットの記憶に合わせ直す(読み直さない ―― 開閉を崩さない)。
        private func applyCutAppearance() {
            guard let outline else { return }
            outline.enumerateAvailableRowViews { rowView, row in
                guard let node = outline.item(atRow: row) as? Node, !node.isGroup,
                      let cell = rowView.view(atColumn: 0) as? NSView
                else { return }
                cell.alphaValue = self.isDimmed(node) ? 0.5 : 1
            }
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let view = FileBrowserRowView()
            view.outlineWidth = outlineWidth
            return view
        }

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            (item as? Node)?.isGroup == true ? 26 : 24
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isApplyingSelection, let outline, outline.selectedRow >= 0,
                  let node = outline.item(atRow: outline.selectedRow) as? Node
            else { return }
            guard let url = node.url else { return }
            let id = FileBrowserState.id(for: url)
            appliedFolderID = id
            // 行をクリックして移ったときは開かない(型コメント)。走っている展開もやめる。
            revealGeneration += 1
            pendingRevealFolderID = nil
            state?.navigate(to: url)
        }

        // MARK: ドラッグ&ドロップ

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            guard let node = item as? Node else { return nil }
            if case .favorite(let id) = node.kind {
                // 並べ替えだけ(型コメント)。並べる相手が無い・保存できないウインドウでは掴ませない。
                guard allowsEditingFavorites, (favoritesGroup.children?.count ?? 0) > 1 else { return nil }
                let pasteboardItem = NSPasteboardItem()
                pasteboardItem.setString(id.uuidString, forType: fileBrowserFavoriteLocationPasteboardType)
                return pasteboardItem
            }
            guard node.kind == .folder, let url = node.url else { return nil }
            return url as NSURL
        }

        func outlineView(
            _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
            forItems draggedItems: [Any]
        ) {
            // よく使う項目の並べ替えはファイルのドラッグではない(アプリの中のファイルのドラッグとして数えない)。
            let folders = draggedItems.compactMap { $0 as? Node }.filter { $0.kind == .folder }
            guard !folders.isEmpty else { return }
            FileBrowserDragTracker.begin(folders.compactMap(\.url))
        }

        func outlineView(
            _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            FileBrowserDragTracker.end()
        }

        func outlineView(
            _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
            proposedChildIndex index: Int
        ) -> NSDragOperation {
            if draggedFavoriteID(info) != nil {
                guard let destination = favoriteDropIndex(for: info, proposedItem: item, proposedChildIndex: index)
                else { return [] }
                // 動かない位置(自分の前後)でも線は出す。落としても何も変わらないだけ。
                outlineView.setDropItem(favoritesGroup, dropChildIndex: destination)
                return .move
            }
            guard let actions else { return [] }
            // 「ビューアで開く」の設定(外から来たもの)は、どの行・行の間・空き領域の上でも同じく開くので、行を探す前に判定して
            // ツリー全体を受け口にする(2026-10-04 の監査 FBU-1。以前は行の上だけ受け入れの表示を出し、行の間・空き領域・グループの
            // 見出しでは断っていた ―― ツリーは登録済みの受け口なので、ウインドウ全体の「本を開く」受け口へも落ちなかった)。
            let (wholeTreeDecision, _) = actions.dropDecision(for: info, into: nil)
            if case .openInViewer = wholeTreeDecision {
                outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
                return wholeTreeDecision.dragOperation(sourceMask: info.draggingSourceOperationMask)
            }
            var target = item as? Node
            if index != NSOutlineViewDropOnItemIndex {
                // 行の間 → カーソルの真下の行の上へ(型コメント)。提案された item は境目の「親」なので使わない。
                guard let node = rowNode(under: info, in: outlineView) else { return [] }
                target = node
                outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            }
            guard let node = target, !node.isGroup, let url = node.url else { return [] }
            let (decision, _) = actions.dropDecision(for: info, into: url)
            return decision.dragOperation(sourceMask: info.draggingSourceOperationMask)
        }

        func outlineView(
            _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
        ) -> Bool {
            (outlineView as? FileBrowserOutlineView)?.noteDropAccepted()
            if let id = draggedFavoriteID(info) {
                guard (item as? Node) === favoritesGroup, index != NSOutlineViewDropOnItemIndex else { return false }
                actions?.moveFavoriteLocation(id: id, to: index)
                return true
            }
            guard let actions else { return false }
            // 「ビューアで開く」は行を強調しない(validateDrop で受け口を nil にした)ので、ここへ来る item は nil。SDK
            // (NSOutlineView.h)の約束どおり、acceptDrop の item は validateDrop で最後に置いた値。以前は item が Node でなければ
            // false を返していたので、受け入れの表示を出したのに落としても何も起きなかった(2026-10-04 の監査 FBU-1、実測)。
            // 受け口が無いときは、validateDrop と同じくまずツリー全体への判定(開く)を見る。
            guard let node = item as? Node else {
                let (decision, urls) = actions.dropDecision(for: info, into: nil)
                guard case .openInViewer = decision else { return false }
                actions.performDrop(decision, urls: urls)
                return true
            }
            guard !node.isGroup, let url = node.url else { return false }
            let (decision, urls) = actions.dropDecision(for: info, into: url)
            actions.performDrop(decision, urls: urls)
            return decision.isAccepted
        }

        /// ドラッグのカーソルの真下にある行のノード。行の間(`intercellSpacing` の隙間)なら上の行。どの行の上でもなければ nil。
        /// `NSOutlineView` の「行の間」の提案(`proposedChildIndex != NSOutlineViewDropOnItemIndex`)は境目の数ポイントで出るので、
        /// 提案された親の代わりにこれを受け口にする(型コメント「ドラッグ&ドロップ」)。
        private func rowNode(under info: NSDraggingInfo, in outlineView: NSOutlineView) -> Node? {
            let point = outlineView.convert(info.draggingLocation, from: nil)
            var row = outlineView.row(at: point)
            if row < 0 {
                // 行と行の隙間(座標は上から下へ増える)。すぐ上の行にする。
                row = outlineView.row(at: NSPoint(x: point.x, y: point.y - outlineView.intercellSpacing.height))
            }
            guard row >= 0 else { return nil }
            return outlineView.item(atRow: row) as? Node
        }

        /// このツリーから始まった、よく使う項目の並べ替えのドラッグなら、その項目の id(型コメント)。
        /// ほかのウインドウのツリーから来たものも受ける(並びはアプリで 1 つ)。
        private func draggedFavoriteID(_ info: NSDraggingInfo) -> UUID? {
            guard info.draggingSource is FileBrowserOutlineView,
                  let string = info.draggingPasteboard.string(forType: fileBrowserFavoriteLocationPasteboardType)
            else { return nil }
            return UUID(uuidString: string)
        }

        /// よく使う項目を落とす位置(よく使う項目の中の子の添字)。落とせない場所なら nil。
        /// 行の上 → カーソルが行の上半分なら前、下半分なら後ろ。グループの見出しの上 → 先頭。
        private func favoriteDropIndex(for info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> Int? {
            guard allowsEditingFavorites, let outline, let node = item as? Node else { return nil }
            let children = favoritesGroup.children ?? []
            if node === favoritesGroup {
                return index == NSOutlineViewDropOnItemIndex ? 0 : index
            }
            guard case .favorite = node.kind, let position = children.firstIndex(where: { $0 === node }) else { return nil }
            let row = outline.row(forItem: node)
            guard row >= 0 else { return nil }
            let point = outline.convert(info.draggingLocation, from: nil)
            let rect = outline.rect(ofRow: row)
            // NSOutlineView は上から下へ座標が増える(isFlipped)。
            return point.y < rect.midY ? position : position + 1
        }

        @objc private func addFavorite(_ sender: Any?) {
            actions?.addFavoriteLocation()
        }

        // MARK: ネットワーク

        /// 見つかっているサーバの購読を始める(型コメント「ネットワーク」)。ツリーが画面にある間だけ探す。
        private func startNetworkServers() {
            guard let directory = networkServers, networkSubscriptions.isEmpty else { return }
            networkSubscriptions = [
                directory.$servers.combineLatest(directory.$isLocalNetworkDenied)
                    .removeDuplicates { $0 == $1 }
                    .sink { [weak self] names, denied in
                        MainActor.assumeIsolated { self?.applyNetworkServers(names, isDenied: denied) }
                    },
                directory.$connectingServers.removeDuplicates().dropFirst().sink { [weak self] _ in
                    // 回転表示は次のランループで(publish は値が入る前に届く)。
                    DispatchQueue.main.async { self?.refreshNetworkServerRows() }
                },
            ]
            directory.activate(client: networkClientID)
            activatedNetworkServers = directory
        }

        /// 探させているサーバの一覧(`startNetworkServers` が印を付けた相手)。deinit の保険が外すためだけに持つ。
        nonisolated(unsafe) private weak var activatedNetworkServers: NetworkServerDirectory?

        /// 後始末は `stop`(dismantleNSView から)が正。それが来ないまま手放されたときの保険として、探索の印だけは外す(2026-10-25 の
        /// リークの点検。印が残ると、ツリーが無いのに Bonjour の探索が XPC で続く)。購読・FSEvents はそれぞれ自分の後始末で止まる
        /// (閉包は weak)。deinit はメインの上とは限らないので、外すのはメインへ回す。
        deinit {
            guard let directory = activatedNetworkServers else { return }
            let id = networkClientID
            Task { @MainActor in directory.deactivate(client: id) }
        }

        /// 見つかっているサーバの購読をやめ、グループを引っ込める(環境設定で OFF にした・ツリーが消える)。
        private func stopNetworkServers() {
            guard !networkSubscriptions.isEmpty else { return }
            networkSubscriptions.removeAll()
            networkServers?.deactivate(client: networkClientID)
            activatedNetworkServers = nil
            applyNetworkServers([], isDenied: false)
        }

        /// サーバの行を一覧に合わせる(残るサーバの行は同じ Node を使い回す)。グループは 1 つ目が見つかったら出し、
        /// 全部消えたら引っ込める。ローカルネットワークの許可が無ければ、サーバの代わりに案内の行を 1 つ出す(型コメント「ネットワーク」)。
        private func applyNetworkServers(_ names: [String], isDenied: Bool) {
            guard let outline else { return }
            let wasShown = showsNetworkGroup
            // 引っ込めるときの位置は、変える前の並びから読む(根の並びの写しを別に持たない ―― 2026-10-25 のレビュー)。
            let previousIndex = roots.firstIndex { $0 === networkGroup }
            let previous = networkGroup.children ?? []
            let rows: [Node]
            if isDenied && names.isEmpty {
                rows = [previous.first { $0.kind == .networkNotice }
                    ?? Node(kind: .networkNotice, url: nil, name: "", hasSubfolders: false)]
            } else {
                rows = names.map { name in
                    previous.first { $0.serverName == name }
                        ?? Node(kind: .networkServer(name), url: nil, name: name, hasSubfolders: false)
                }
            }
            guard rows.map(\.kind) != previous.map(\.kind) else { return }
            networkGroup.children = rows
            switch (wasShown, showsNetworkGroup) {
            case (false, true):
                // ボリュームのグループのすぐ後ろ。
                outline.insertItems(at: IndexSet(integer: roots.firstIndex { $0 === networkGroup } ?? 0), inParent: nil)
                outline.expandItem(networkGroup)
            case (true, false):
                guard let previousIndex else { break }
                outline.removeItems(at: IndexSet(integer: previousIndex), inParent: nil)
            case (true, true):
                outline.reloadItem(networkGroup, reloadChildren: true)
                outline.expandItem(networkGroup)
            case (false, false):
                break
            }
            // 行が増減すると選択の行番号がずれる。いまのフォルダの行を選び直す。
            applySelection(folderID: appliedFolderID ?? nil)
        }

        private func refreshNetworkServerRows() {
            guard let outline else { return }
            for node in networkGroup.children ?? [] {
                let row = outline.row(forItem: node)
                guard row >= 0, let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileBrowserCellView
                else { continue }
                cell.setBusy(isBusyServer(node))
            }
        }

        private func isBusyServer(_ node: Node) -> Bool {
            guard let server = node.serverName else { return false }
            return networkServers?.isConnecting(to: server) ?? false
        }

        private func isUnmounting(_ node: Node) -> Bool {
            guard node.kind == .volume, let path = node.url?.standardizedFileURL.path else { return false }
            return unmountingMountPoints.contains(path)
        }

        /// 行のクリック(`outline.action`)。サーバの行だけを扱う(ほかの行は選択の変化で右ペインが移る)。
        @objc func rowClicked(_ sender: Any?) {
            // ダブルクリックの 2 回目は無視する(1 回目で繋ぎ始めている。2 回目が「繋いでいる最中」の音を鳴らさないように ――
            // 2026-10-25 のレビュー)。
            guard (NSApp.currentEvent?.clickCount ?? 1) <= 1, let outline, outline.clickedRow >= 0,
                  let node = outline.item(atRow: outline.clickedRow) as? Node
            else { return }
            if let server = node.serverName {
                connect(to: server)
            } else if node.kind == .networkNotice {
                explainLocalNetworkAccess()
            }
        }

        /// ローカルネットワークの許可の戻し方を案内し、望めばシステム設定を開く。「ローカルネットワーク」の画面を直接開く URL は
        /// 無い(2026-10-25 実測: どの書き方でも「プライバシーとセキュリティ」の最初の画面まで)ので、その先は文で案内する。
        /// 戻して qooViewer へ戻れば、探し直して並ぶ(`NetworkServerDirectory.refreshOnActivation`)。
        private func explainLocalNetworkAccess() {
            let alert = NSAlert()
            alert.messageText = String(localized: "qooViewer can’t look for devices on your local network.", language: locale)
            alert.informativeText = String(
                localized: "To allow it, open System Settings, choose Privacy & Security, then Local Network, and turn on qooViewer.",
                language: locale
            )
            alert.addButton(withTitle: String(localized: "Open System Settings", language: locale))
            alert.addButton(withTitle: String(localized: "Cancel", language: locale))
            let window = outline?.window
            Task {
                guard await WindowSheet.run(alert, for: window) == .alertFirstButtonReturn,
                      let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
                else { return }
                NSWorkspace.shared.open(url)
            }
        }

        @objc private func connectFromMenu(_ sender: NSMenuItem) {
            guard let server = sender.representedObject as? String else { return }
            connect(to: server)
        }

        /// サーバに繋ぐ(macOS が認証と共有の選択のダイアログを出す)。マウントされたら右ペインをそのボリュームへ移す。
        /// 取り消したら何もしない。繋げなかったら理由を出す(CLAUDE.md「断る・失敗した入口は言う」)。
        private func connect(to server: String) {
            guard let directory = networkServers else { return UserFeedback.beep() }
            Task { [weak self] in
                guard let result = await directory.connect(serverName: server) else {
                    // 同じサーバへ繋いでいる最中(認証や共有の選択のダイアログが出ている)。
                    return UserFeedback.beep()
                }
                guard let self else { return }
                switch result {
                case .mounted(let mountPoints):
                    guard let first = mountPoints.first else { return }
                    self.state?.navigate(to: URL(filePath: first, directoryHint: .isDirectory))
                case .cancelled:
                    break
                case .failed(let status) where status == EEXIST:
                    // もうマウントしてある共有だけを選んだ。そのボリュームへ移る(2026-10-25 のレビュー)。
                    // マウント先が見つからなければ何もしない(失敗の知らせは下の `.failed` と同じく macOS が出す)。
                    if let existing = NetworkMountLookup.mountPoints(ofServer: server, in: .current()).first {
                        self.state?.navigate(to: URL(filePath: existing, directoryHint: .isDirectory))
                    }
                case .failed(let status) where status == NetworkVolumeConnectorPolicy.refusedStatus:
                    // サービスが送らずに断った(一覧に無い名前など)。macOS は何も出していないので、ここで知らせる。
                    self.showProblem(
                        title: String(format: String(localized: "Couldn’t connect to “%@”.", language: self.locale), server),
                        message: Self.message(forNetFSStatus: status)
                    )
                case .failed:
                    // 認証・共有の選択のダイアログを許して頼んだ(`kNAUIOptionAllowUI`)ので、接続・マウントの失敗は macOS の
                    // NetAuthAgent が自分のダイアログ(「サーバ“…”への接続で問題が起きました。」)で知らせ終えている。重ねて出さない
                    // (2026-10-25 の実機: 共有の選択を 4 分待たせたらマウントが EPIPE で失敗し、macOS と qooViewer のアラートが続けて出た)。
                    break
                case .unavailable:
                    self.showProblem(
                        title: String(format: String(localized: "Couldn’t connect to “%@”.", language: self.locale), server),
                        message: String(localized: "The network connection service isn’t available.", language: self.locale)
                    )
                }
            }
        }

        /// NetFS の値(正 = errno、負 = OSStatus)を文にする(OS の言語。システムの文言)。
        private static func message(forNetFSStatus status: Int32) -> String {
            let domain = status > 0 ? NSPOSIXErrorDomain : NSOSStatusErrorDomain
            return NSError(domain: domain, code: Int(status)).localizedDescription
        }

        private func showProblem(title: String, message: String) {
            guard let presenter = state?.operations.presenter else { return UserFeedback.beep() }
            presenter.showProblem(FileBrowserProblem(title: title, message: message))
        }

        // MARK: アンマウント

        /// ボリュームの行の取り出しの印(型コメント「アンマウント」)。右クリックの「取り出す」と同じ入り口へ渡す。
        @objc private func unmountVolume(_ sender: NSButton) {
            guard let outline, let actions, let node = outline.item(atRow: outline.row(for: sender)) as? Node,
                  let entry = volumeEntry(for: node)
            else { return UserFeedback.beep() }
            actions.ejectVolume(entry)
        }

        /// ボリュームの行の項目。アンマウントできるか(`isUnmountable`)はボリュームの一覧と一緒に読んだ値を載せる
        /// (`Node.entry` は名前と URL しか持たない)。ボリュームの行でなければ nil。
        private func volumeEntry(for node: Node) -> FileBrowserEntry? {
            guard node.kind == .volume, var entry = node.entry else { return nil }
            entry.isUnmountable = unmountableMountPoints.contains(entry.url.standardizedFileURL.path)
            return entry
        }

        // MARK: 右クリック

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard let outline else { return }
            let row = outline.clickedRow
            if row >= 0, let node = outline.item(atRow: row) as? Node, let server = node.serverName {
                // サーバの行は「接続」だけ(ファイルの項目は無い)。淡色を自分で決めるので自動の有効化を切る(既定の ON のままだと
                // `isEnabled` が無視される ―― 2026-10-25 のレビュー)。
                menu.removeAllItems()
                menu.autoenablesItems = false
                let item = NSMenuItem(
                    title: String(localized: "Connect", language: locale), action: #selector(connectFromMenu(_:)), keyEquivalent: ""
                )
                item.target = self
                item.representedObject = server
                item.isEnabled = !(networkServers?.isConnecting(to: server) ?? true)
                menu.addItem(item)
                return
            }
            guard row >= 0, let node = outline.item(atRow: row) as? Node, let entry = volumeEntry(for: node) ?? node.entry else {
                menu.removeAllItems()
                return
            }
            menuBuilder.rebuild(
                menu, for: FileBrowserMenuContext(
                    kind: .tree, entries: [entry], folder: node.url, isTreeRoot: node.kind != .folder
                ),
                actions: actions, locale: locale
            )
            if case .favorite(let id) = node.kind {
                menu.addItem(.separator())
                // 見つからない項目に新しい場所を教える(段 5。仕様 §4: 行に印、右クリックに「場所を指定…」)。
                let locate = NSMenuItem(
                    title: String(localized: "Locate…", language: locale),
                    action: #selector(locateFavorite(_:)), keyEquivalent: ""
                )
                locate.target = self
                locate.representedObject = node.url
                let isMissing = node.url.map { appliedMissingFolderPaths.contains(MountTable.normalized($0.path)) } ?? false
                locate.isEnabled = allowsEditingFavorites && isMissing
                menu.addItem(locate)
                let item = NSMenuItem(
                    title: String(localized: "Remove from Favorite Locations", language: locale),
                    action: #selector(removeFavorite(_:)), keyEquivalent: ""
                )
                item.target = self
                item.representedObject = id
                item.isEnabled = allowsEditingFavorites
                menu.addItem(item)
            }
        }

        /// 「場所を指定…」(行の印のボタン・右クリックの項目)。
        @objc private func locateFavorite(_ sender: Any) {
            let url: URL? = if let item = sender as? NSMenuItem {
                item.representedObject as? URL
            } else if let button = sender as? NSButton, let outline {
                (outline.item(atRow: outline.row(for: button)) as? Node)?.url
            } else {
                nil
            }
            guard let url, allowsEditingFavorites else { return UserFeedback.beep() }
            FolderSettingLocating.locate(path: url.path, fileRecords: missingFolderRecords, locale: locale)
        }

        @objc private func removeFavorite(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? UUID else { return }
            actions?.removeFavoriteLocation(id: id)
        }
    }

    /// グループの見出し(「ボリューム」「ホーム」「よく使う項目 ＋」)。
    final class GroupCellView: NSTableCellView {
        private let label: NSTextField
        private let addButton: FileBrowserOutlinedIconButton

        init(identifier: NSUserInterfaceItemIdentifier) {
            let cell = FileBrowserOutlinedTextFieldCell(textCell: "")
            cell.lineBreakMode = .byTruncatingTail
            let field = NSTextField(frame: .zero)
            field.cell = cell
            field.isBordered = false
            field.drawsBackground = false
            field.isEditable = false
            field.font = .systemFont(ofSize: 11, weight: .semibold)
            field.textColor = .secondaryLabelColor
            field.translatesAutoresizingMaskIntoConstraints = false
            label = field
            let button = FileBrowserOutlinedIconButton(frame: .zero)
            button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.translatesAutoresizingMaskIntoConstraints = false
            addButton = button
            super.init(frame: .zero)
            self.identifier = identifier
            textField = field
            addSubview(field)
            addSubview(button)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
                field.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -4),
                // ボリュームの行の取り出しの印と同じ列(行の右端から `FileBrowserCellView.accessoryTrailingInset`)。見出しのセルは
                // 行の右端の 2pt 内側で終わる(2026-10-25 実測)。以前はセルの右端から 4pt で、選択の帯より右にあった。
                button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(FileBrowserCellView.accessoryTrailingInset - 2)),
                button.centerYAnchor.constraint(equalTo: centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: 18),
                button.heightAnchor.constraint(equalToConstant: 18),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        func configure(
            title: String, outlineWidth: CGFloat, showsAddButton: Bool, isAddEnabled: Bool, addHelp: String,
            target: AnyObject, action: Selector
        ) {
            label.stringValue = title
            (label.cell as? FileBrowserOutlinedTextFieldCell)?.outlineWidth = outlineWidth
            label.needsDisplay = true
            addButton.outlineWidth = outlineWidth
            addButton.isHidden = !showsAddButton
            addButton.isEnabled = isAddEnabled
            addButton.toolTip = addHelp
            addButton.target = target
            addButton.action = action
        }

        // 後ろのウインドウでは「＋」も薄くする(InactiveWindowDimming)。`.sourceList` の一覧は、後ろのウインドウでセルの
        // `textField` / `imageView`(行の名前とアイコン、この見出しの文字)を自分で 50% にするが、セルに足したボタンには
        // 手を出さないので、見出しの「＋」だけが濃いまま残った(実機 2026-09-30)。AppKit が薄くする契機はキーウインドウの出入り。
        // セレクタ形式の購読にする(解放時に自動で外れる。閉包形式だと、ウインドウごと捨てられたセルの購読が残る)。
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.removeObserver(self, name: name, object: nil)
                if let window {
                    center.addObserver(self, selector: #selector(applyWindowDimming), name: name, object: window)
                }
            }
            applyWindowDimming()
        }

        @objc private func applyWindowDimming() {
            addButton.alphaValue = window?.isKeyWindow ?? true ? 1 : InactiveWindowDimming.opacity
        }
    }
}
