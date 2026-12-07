import AppKit
import SwiftUI

/// ファイルブラウザの項目に対してできること(改善要望7 段階3、2026-09-13)。リスト(AppKit)・
/// アイコン(SwiftUI)・ツリー(AppKit)の3つが**同じ1つ**を呼ぶ。
///
/// ■ クラスで、相手はすべて weak
/// AppKitのメニュー項目やセルの閉包は、ウインドウより長生きしうる(CLAUDE.md の
/// ViewerActionRelay の件)。ここが`AppState`などを強く掴むと、閉じたウインドウの
/// AppState/PageLoader/NSWindow が残る。持ち主はペインの`@State`で、AppKitの側も参照を
/// `dismantleNSView`で手放す。
@MainActor
final class FileBrowserActions {
    /// 最後に求めたドロップの判定と、その材料(`dropDecision(urls:into:allowsMove:modifiers:)`)。
    var dropDecisionMemo: (key: DropDecisionMemoKey, decision: FileBrowserDropDecision)?

    weak var state: FileBrowserState?
    weak var appState: AppState?
    weak var launchCoordinator: LaunchCoordinator?
    weak var folderAccess: FolderAccessStore?
    /// 画像のフォルダを読む許可があるか(`imageFileTarget`)。**テストの口**: nil なら `folderAccess` の控え(`isPathCovered`)で見る。
    var folderAccessCheck: ((URL) -> Bool)?
    weak var favoriteLocations: FavoriteLocationStore?
    weak var preferences: AppPreferences?
    /// 新しいタブ/ウインドウを開く口。値なので weak にできない。**ペインが消えたら外す**(`FileBrowserPane` の `onDisappear`。
    /// この箱は `.contextMenu` を通じてウインドウより長生きしうるので、閉じたウインドウの SwiftUI の中身を抱えさせない。監査 10)。
    var openWindow: OpenWindowAction?
    /// 既存機能との接続(段階 8。FileBrowserLibraryActions.swift)。
    weak var collectionStore: CollectionStore?
    weak var coverExtractor: CollectionCoverExtractor?
    weak var bookmarkStore: BookmarkStore?
    weak var layoutStore: LayoutStore?
    weak var metadataStore: BookMetadataStore?
    /// 読書位置の窓口(本を開かずに書き出すときの「最後に表示していた向き」。2026-12-08、段 2)。
    weak var readingStates: ReadingStateStore?
    /// 「コレクションに登録」のサブメニューの中身(FileBrowserActions.collectionMenuLibraries)。
    var collectionMenuCache: CollectionMenuCache?
    /// 自動リネーム(2026-09-15。FileBrowserAutoRenameActions.swift)。
    weak var autoRenameStore: AutoRenameStore?
    weak var autoRenameService: AutoRenameService?
    /// 「スマートライブラリの対象に追加」(2026-09-23。FileBrowserLibraryActions.swift)。
    weak var smartLibraryStore: SmartLibraryStore?
    /// 「シークレットフォルダに追加/から外す」(2026-10-03。FileBrowserSecretFolderActions.swift)。
    weak var secretFolderStore: SecretFolderStore?

    /// シークレットウインドウでは保存を伴う操作(よく使う項目の登録・削除)を塞ぐ(決定事項 Q8)。
    var allowsSaving: Bool { !(appState?.isPrivateWindow ?? true) }

    // MARK: - 開く

    /// ダブルクリック / Return。フォルダは中へ移動する ―― 画像フォルダ(直下に画像があるフォルダ)だけは環境設定
    /// (`fileBrowserImageFolderOpenAction`。既定はほかのフォルダと同じく中へ移動、2026-09-14 から選べる)に従う。
    /// 本と画像は qooViewer で開き、それ以外は既定のアプリで開く。画像を 1 つだけ開くときは、環境設定「画像ファイルを開くとき」
    /// (`fileBrowserImageFileOpenAction`。既定はそのフォルダ全体を本として、2026-10-24)に従う(`openBookFile`)。
    ///
    /// 複数を選んでいるとき、フォルダは開かない(移動先は1つしか選べない)。本は
    /// `BookOpenRequest`の規則でまとめる(全部画像なら1冊、それ以外は先頭の1冊)。
    ///
    /// 返す Task は画像フォルダかどうかを調べて開くまで(テストの待ち合わせ用。調べないときは nil)。
    @discardableResult
    func open(_ entries: [FileBrowserEntry]) -> Task<Void, Never>? {
        guard state != nil else { return nil }
        // 何も起きない組み合わせ(複数のフォルダ・リンクを含む)なら鳴らす。黙っていると押しても何も起きないように見える。
        guard canOpen(entries) else {
            if !entries.isEmpty { UserFeedback.beep() }
            return nil
        }
        if entries.count == 1, let entry = entries.first, entry.isNavigableFolder {
            return openFolder(entry, fromMenu: false)
        }
        if entries.count == 1, let entry = entries.first, entry.isLink {
            return openLink(entry, fromMenu: false)
        }
        if entries.count == 1, let entry = entries.first, entry.opensAsBook {
            openBookFile(entry, intent: nil)
            return nil
        }
        let books = entries.filter(\.opensAsBook).map(\.url)
        if !books.isEmpty {
            appState?.open(urls: books)
        }
        for entry in entries where !entry.opensAsBook && !entry.isNavigableFolder {
            NSWorkspace.shared.openWithoutWaiting(entry.url)
        }
        return nil
    }

    /// 「開く」(右クリック・メニューバー・⌘↓・Return・ダブルクリック)で何かが起きるか。**`open(_:)` の場合分けと同じ**
    /// (2026-09-19 の総点検。それまでの淡色の条件は「フォルダ・本・画像だけ」で、フォルダを 2 つ選ぶと押せるのに何も起きず、
    /// フォルダへのリンク・ふつうのファイルは淡色なのに Return では開けた)。
    /// - 1 件: 何でも開く(フォルダ・リンクは中へ、本と画像は qooViewer、それ以外は既定のアプリ)
    /// - 複数: フォルダ・リンク(記号リンク・エイリアス)を含まないときだけ(中へ入れるのは 1 つずつ。本はまとめて開き、それ以外は既定のアプリ)
    func canOpen(_ entries: [FileBrowserEntry]) -> Bool {
        guard !entries.isEmpty else { return false }
        if entries.count == 1 { return true }
        return !entries.contains { $0.isNavigableFolder || $0.isLink }
    }

    /// 右クリックの「開く」(メニューバーの「開く」をクリックしたときも)。**フォルダは設定に関係なく常に中へ移動する**(リンクの先が
    /// フォルダでも)。本として開くのは ⌥ を押している間の「本として開く」(`openAsBook`。2026-10-24、ユーザー決定 ―― それまでは
    /// 画像フォルダでダブルクリックの反対をしていた。FileBrowserImageFolderOpenAction の型コメント)。ファイルはダブルクリックと同じ。
    @discardableResult
    func openFromMenu(_ entries: [FileBrowserEntry]) -> Task<Void, Never>? {
        guard entries.count == 1, let entry = entries.first else { return open(entries) }
        if entry.isLink { return openLink(entry, fromMenu: true) }
        guard entry.isNavigableFolder else { return open(entries) }
        return openFolder(entry, fromMenu: true)
    }

    /// 本・画像のファイルを 1 つ、この窓で開く。画像は環境設定「画像ファイルを開くとき」に従う(フォルダ全体を本として、なら
    /// そのフォルダをその画像のページから。FileBrowserImageFileOpening)。
    /// - Parameter intent: 待ってから開くとき(リンクの先を解いた後)、待ち始めたときの開く意図。nil はその場で頼まれた要求。
    private func openBookFile(_ entry: FileBrowserEntry, intent: AppState.OpenIntent?) {
        guard let appState else { return }
        if case .folder(let folder, let page)? = imageFileTarget(for: entry) {
            appState.open(folder: folder, landingOn: page, intent: intent)
        } else if let intent {
            appState.open(url: entry.url, intent: intent)
        } else {
            appState.open(urls: [entry.url])
        }
    }

    /// 画像ファイルを 1 つ開くときに実際に開くもの(画像でなければ nil)。マウント表・パスの文字列・許可の控えだけで決める
    /// (ファイルに触らない。FileBrowserImageFileOpening.target)。
    func imageFileTarget(for entry: FileBrowserEntry) -> FileBrowserImageFileOpening.Target? {
        guard !entry.isDirectory, isImageFile(entry.url.lastPathComponent) else { return nil }
        let folderAccess = folderAccess
        let isFolderAccessible = folderAccessCheck ?? { folderAccess?.isPathCovered($0) == true }
        return FileBrowserImageFileOpening.target(
            for: entry.url, action: preferences?.fileBrowserImageFileOpenAction ?? .wholeFolder,
            mounts: .current(), isFolderAccessible: isFolderAccessible
        )
    }

    /// 本・画像のファイル 1 つを開く要求(新しいタブ・ウインドウへ渡す。画像は `imageFileTarget` のとおり)。
    private func bookRequest(forFile entry: FileBrowserEntry) -> BookOpenRequest {
        if case .folder(let folder, let page)? = imageFileTarget(for: entry) {
            return BookOpenRequest(folder, initialPagePath: page.path)
        }
        return BookOpenRequest(entry.url)
    }

    /// 記号リンク・エイリアスなら解けている先の項目、それ以外はそのまま(`FileBrowserState.effective`)。淡色の判定と操作の相手はこれで見る
    /// (Finder と同じく、リンクは先の項目として扱う。docs/15「記号リンクとエイリアスの先」)。
    func effective(_ entry: FileBrowserEntry) -> FileBrowserEntry {
        state?.effective(entry) ?? entry
    }

    /// フォルダを開く。画像フォルダを本として開く側のときだけ、画像フォルダかどうかをここで1回だけ調べる
    /// (一覧の読み込みでは子フォルダの中を見ない。FileBrowserEntryの型コメント)。中へ移動する側なら調べずにすぐ移動する
    /// (既定のダブルクリックに待ちを足さない)。
    /// - Parameter inheritedIntent: リンクの先として開くとき、リンクを解き始めたときに進めた開く意図(`openLink` → `openResolved`)。
    ///   渡されたらそれを引き継ぎ、新しく進めない(2026-10-04 のレビューの RC-1 ―― 以前はここで新しい意図を取ったので、リンクを
    ///   解く間に後から頼まれた本に勝ち、画像フォルダがその本を置き換える・確かめを待っているその本を捨てさせていた)。
    ///
    /// 本として開く側でも、**ボリューム・マウントポイントは調べずに中へ移動する**(2026-10-24。根に画像があってもボリューム全体を 1 冊に
    /// しない)。判定は直下に画像があるか(規則 1)だけ ―― 章ごとに画像フォルダを分けた本(規則 2)を本にすると、画像入りのフォルダを
    /// 1 つ持つだけの棚のフォルダやボリュームが本になる(ツリーの Return と同じ決まり。`openTreeRow`)。
    private func openFolder(
        _ entry: FileBrowserEntry, fromMenu: Bool, inheritedIntent: AppState.OpenIntent? = nil
    ) -> Task<Void, Never>? {
        guard let state else { return nil }
        let action = preferences?.fileBrowserImageFolderOpenAction ?? .openFolder
        guard !fromMenu, action.opensAsBook, !Self.isVolumeOrMountPoint(entry) else {
            state.navigate(to: entry.url)
            return nil
        }
        let startFolder = state.currentFolder
        // 調べる間にこの窓で別の本が頼まれたら、調べ終えたフォルダで置き換えない(2026-10-04 のレビューの R6-2)。「開く」の
        // 操作なので、待ち始めるここで開く意図を進める(後から頼んだ方が勝つ。AppState.OpenIntent)。リンクの先なら、リンクを
        // 解き始めたときの意図を引き継ぐ(RC-1)。
        let intent = inheritedIntent ?? appState?.beginOpenIntent()
        return Task { [weak self] in
            let isBook = await Self.isImageFolder(entry.url)
            guard let self, let state = self.state else { return }
            if isBook {
                guard let appState = self.appState, let intent, appState.isStillWanted(intent) else { return }
                appState.open(url: entry.url, intent: intent)
            } else if state.currentFolder == startFolder {
                // 調べている間に別のフォルダへ移っていたら、後から引き戻さない。
                state.navigate(to: entry.url)
            }
        }
    }

    /// 新規タブ / 新規ノーマルウインドウ / 新規シークレットウインドウで開く。**フォルダは常にファイルブラウザとして開く**
    /// (2026-10-24、ユーザー決定。本として開くのは ⌥ の「本として新規タブで開く」など ―― `openAsBook`)。それまでは画像フォルダかを
    /// 規則 1・2 で調べて本として開いていたので、根に画像入りのフォルダが 1 つあるだけのボリュームが本として開いた(ユーザー報告)。
    /// 本と画像はそのタブ・ウインドウのビューアで(画像は環境設定「画像ファイルを開くとき」のとおり)。記号リンク・エイリアスは
    /// 解けている先(Finder と同じ)。
    func open(_ entry: FileBrowserEntry, in destination: BookOpenDestination) {
        guard let openWindow, let launchCoordinator else { return UserFeedback.beep() }
        let entry = effective(entry)
        if entry.isNavigableFolder {
            BookWindowOpener.openFolder(entry.url, to: destination, from: appState, openWindow: openWindow)
        } else if entry.opensAsBook {
            BookWindowOpener.open(
                bookRequest(forFile: entry), to: destination, from: appState,
                launchCoordinator: launchCoordinator, openWindow: openWindow
            )
        }
    }

    /// 新しいタブ/ウインドウで開けるか(1件用。本かフォルダだけ。リンクは解けている先で見る)。
    func canOpenInNewWindow(_ entries: [FileBrowserEntry]) -> Bool {
        guard entries.count == 1, let entry = entries.first.map(effective) else { return false }
        return entry.isNavigableFolder || entry.opensAsBook
    }

    /// フォルダ(リンクの先がフォルダでも)を 1 つだけ選んでいるか。右クリックの開く 4 項目が ⌥ で「本として〜」に入れ替わるのは
    /// このときだけ(`FileBrowserMenuCommand.optionAlternate(for:actions:)`)。
    func isSingleFolder(_ entries: [FileBrowserEntry]) -> Bool {
        guard entries.count == 1, let entry = entries.first.map(effective) else { return false }
        return entry.isNavigableFolder
    }

    /// 「本として開く」系を押せるか。フォルダ 1 つで、ボリュームそのもの・マウントポイントでないとき(ボリュームを 1 冊の本として
    /// 読ませない。2026-10-24、ユーザー決定)。本があるかはここでは見ない(押したときに、ウインドウへ落としたのと同じ下調べで知らせる)。
    func canOpenAsBook(_ entries: [FileBrowserEntry]) -> Bool {
        guard isSingleFolder(entries), let entry = entries.first.map(effective) else { return false }
        return !Self.isVolumeOrMountPoint(entry)
    }

    /// ボリュームそのもの(「コンピュータ」・ツリーの根の行)か、マウントポイントか(`/Volumes` をフォルダとして開いたときの行・
    /// リンクの先は `isVolume` が偽)。マウント表とパスの文字列だけで決める(ファイルに触らない)。
    nonisolated static func isVolumeOrMountPoint(_ entry: FileBrowserEntry, mounts: MountTable = .current()) -> Bool {
        entry.isVolume || mounts.isMounted(entry.url.path)
    }

    /// 右クリックで ⌥ を押している間の「本として開く」「本として新規タブ/ノーマル/シークレットウインドウで開く」(2026-10-24)。
    /// フォルダを、**ウインドウへ落としたのと同じ決まり**で本として開く: 直下に画像がある・章ごとに画像フォルダを分けたフォルダは
    /// それ全体を 1 冊、棚は先頭の本、本が 1 冊も無ければ開かずに知らせる(DroppedBooks)。前もって画像フォルダかを調べない
    /// (下調べはそれぞれの開き方が待ちの札を出して行う)。
    /// - Parameter destination: nil ならこの窓で(`AppState.open(urls:)` ―― ドロップと同じ入口)。新しいタブ・ウインドウなら、
    ///   「新規ウインドウで開く…」と同じ下調べ(`ExternalOpenPreparation.prepareForNewWindow`)を待ってから、本が無ければ窓を作らずに
    ///   この窓に知らせる。
    func openAsBook(_ entry: FileBrowserEntry, in destination: BookOpenDestination?) {
        guard canOpenAsBook([entry]), let appState else { return UserFeedback.beep() }
        let url = effective(entry).url
        guard let destination else {
            appState.open(urls: [url])
            return
        }
        guard let openWindow, let launchCoordinator else { return UserFeedback.beep() }
        let order = preferences?.siblingBookOrder ?? .byName
        let locale = preferences?.effectiveLocale ?? AppLanguage.currentLocale
        // 新しいタブ・ウインドウはこの窓の本と競わないので、開く意図は取らない(SidePanelView.resolve と同じ)。札の「中止」だけを見る。
        let wait = appState.beginOpenWait()
        Task { @MainActor [weak appState, weak launchCoordinator] in
            let answer = await FileIO.perform {
                ExternalOpenPreparation.prepareForNewWindow([url], order: order, locale: locale)
            }
            appState?.endOpenWait(wait)
            guard appState?.isOpenWaitCancelled(wait) != true, let launchCoordinator else { return }
            switch answer {
            case .open(let request):
                BookWindowOpener.open(
                    request, to: destination, from: appState, launchCoordinator: launchCoordinator, openWindow: openWindow
                )
            case .refuse(let message):
                if let appState { appState.postViewerNotice(message) } else { UserFeedback.beep() }
            }
        }
    }

    func showInFinder(_ entries: [FileBrowserEntry]) {
        guard !entries.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(entries.map(\.url))
    }

    /// Finder の「情報を見る」ウインドウを開く(2026-09-18。実体と経路の説明は `FinderReveal.showInfo`)。
    func showInfo(_ entries: [FileBrowserEntry]) {
        FinderReveal.showInfo(entries.map(\.url))
    }

    // MARK: - 書く操作(段階4。実体は FileBrowserOperations)

    /// ホームのライブラリ機能が有効か(環境設定「ライブラリを有効にする」)。OFFなら右クリックにコレクションの項目を出さず、
    /// 操作の入り口でも断る(`allowsSaving`と並べて確かめる)。
    var isLibraryFeatureEnabled: Bool {
        preferences?.libraryFeatureEnabled ?? true
    }

    /// スマートライブラリ機能が有効か(環境設定「スマートライブラリを有効にする」)。OFFなら右クリックに「スマートライブラリの対象に追加」を
    /// 出さず、操作の入り口でも断る(`isLibraryFeatureEnabled` と同じ扱い)。
    var isSmartLibraryFeatureEnabled: Bool {
        preferences?.smartLibraryFeatureEnabled ?? true
    }

    /// ファイルを変える操作ができるか(読み取り専用モードでない。段階 8.5)。項目を淡色にするための読み出しで、
    /// 断るのは `FileBrowserOperations` の入り口(ここで淡色にし忘れても、そこで止まる)。
    var allowsFileChanges: Bool {
        !(state?.operations.isReadOnly ?? true)
    }

    /// 選んだ項目がペーストボードへ載せられるか(ボリュームそのもの・コンピュータの行は運ばない)。⌘C はこれだけで決まる。
    func canModify(_ entries: [FileBrowserEntry]) -> Bool {
        !entries.isEmpty && !entries.contains(where: \.isVolume)
    }

    /// 選んだ項目のファイルそのものを変えられるか(カット・ゴミ箱・名前の変更)。**ビューアで開いている本(と、それを含むフォルダ)は
    /// 淡色** ―― `FileBrowserOperations` が断る(`refusesBecauseOpenInViewer`)ので、以前は名前を打ち終えてから断られた(2026-09-19 の総点検)。
    ///
    /// **ボリュームそのもの・ボリュームがマウントされているフォルダも淡色**(2026-09-23 の 3 回目の監査の高 1)。「コンピュータ」の行でなく
    /// `/Volumes` をフォルダとして開いたときの行は `isVolume` が false で、以前は「すぐに削除…」がボリュームの中身を全部消した。判定は
    /// マウント表とパスの文字列だけ(ファイルに触らない)。移す・消すエンジンも断る。
    ///
    /// **macOS が要るフォルダ(ホーム・その標準のフォルダ・/Users など)と、中身を変えられないフォルダの中の項目も淡色**(2026-10-04 の
    /// 監査 FBA-11。ツリーの根の行と揃える)。前者はパスの文字列だけ(`FileOperationService.isProtectedLocation`)、後者は表示中のフォルダを
    /// 読んだときに一緒に求めた値(`FileBrowserState.isCurrentFolderWritable`)だけを見る ―― ここではファイルに触らない。ほかのフォルダの
    /// 項目(ツリーの行・最近の項目)は淡色にしないが、入口とエンジンが断る。
    func canChange(_ entries: [FileBrowserEntry]) -> Bool {
        canWrite(entries) && !isOpenInViewer(entries) && !containsMountPoint(entries)
            && !entries.contains { FileOperationService.isProtectedLocation($0.url) } && !isInUnwritableFolder(entries)
    }

    /// どれかが、中身を変えられない表示中のフォルダの中の項目か(`canChange`)。
    func isInUnwritableFolder(_ entries: [FileBrowserEntry]) -> Bool {
        guard let state, !state.isCurrentFolderWritable, let folder = state.currentFolder else { return false }
        let folderID = FileBrowserState.id(for: folder)
        return entries.contains { FileBrowserState.id(for: $0.url.deletingLastPathComponent()) == folderID }
    }

    /// どれかがマウントポイントそのものか、配下にマウントポイントを含むか(`canChange`)。
    func containsMountPoint(_ entries: [FileBrowserEntry]) -> Bool {
        let mounts = MountTable.current()
        return entries.contains { FileOperationService.containsMountPoint(path: $0.url.path, mounts: mounts) }
    }

    /// 読み取り専用モードでなく、運べる項目か(圧縮・展開の前提。元のファイルは変えないので、開いている本でもよい)。
    private func canWrite(_ entries: [FileBrowserEntry]) -> Bool {
        allowsFileChanges && canModify(entries)
    }

    /// どれかがビューアで開いている本(またはそれを含む・その中にある)か。`FileBrowserOperations.openBookConflict` と同じ判定。
    func isOpenInViewer(_ entries: [FileBrowserEntry]) -> Bool {
        guard let operations = state?.operations else { return false }
        return FileBrowserOperations.openBookConflict(
            among: entries.map(\.url), openBookPaths: operations.openBookPaths()
        ) != nil
    }

    func copy(_ entries: [FileBrowserEntry]) {
        state?.operations.copy(entries)
    }

    func cut(_ entries: [FileBrowserEntry]) {
        state?.operations.cut(entries)
    }

    /// 「パス名をコピー」ができるか。ファイルに触らないので、ボリュームでも読み取り専用の間でもよい。
    func canCopyPathnames(_ entries: [FileBrowserEntry]) -> Bool {
        !entries.isEmpty
    }

    func copyPathnames(_ entries: [FileBrowserEntry]) {
        state?.operations.copyPathnames(entries)
    }

    func canPaste(into folder: URL?) -> Bool {
        canWriteInto(folder) && (state?.operations.canPaste ?? false)
    }

    /// 新規フォルダを作れるか。
    func canCreateFolder(in folder: URL?) -> Bool {
        canWriteInto(folder)
    }

    /// `folder` へ書き込む操作(ペースト・新規フォルダ)を出してよいか。**表示中のフォルダが読めていないときは淡色**
    /// (「アクセスを許可…」の案内が出ている・見つからない。書いても失敗してダイアログが出るだけだった ―― 2026-09-19 の総点検)。
    /// ツリーの行のフォルダは右ペインの読み込みと関係しないので、表示中のフォルダのときだけ見る。
    func canWriteInto(_ folder: URL?) -> Bool {
        guard allowsFileChanges, let folder else { return false }
        if let state, state.loadError != nil, folder == state.currentFolder { return false }
        return true
    }

    func paste(into folder: URL?, forceMove: Bool = false) {
        guard let folder else { return }
        state?.operations.paste(into: folder, forceMove: forceMove)
    }

    func moveToTrash(_ entries: [FileBrowserEntry]) {
        guard canChange(entries) else { return }
        state?.operations.moveToTrash(entries)
    }

    /// 右クリックで ⌥ を押している間の「すぐに削除…」。淡色の条件は「ゴミ箱に入れる」と同じ(canChange)。
    func deleteImmediately(_ entries: [FileBrowserEntry]) {
        guard canChange(entries) else { return }
        state?.operations.deleteImmediately(entries)
    }

    func newFolder(in folder: URL?) {
        guard canCreateFolder(in: folder), let folder else { return }
        state?.operations.newFolder(in: folder)
    }

    /// 「エイリアスを作成」できるか(2026-10-01)。作る場所は項目の隣なので、圧縮と同じく同じフォルダの項目だけ・ボリュームそのものは
    /// 淡色、そのフォルダへ書けること(読み取り専用モード・読めていない表示中のフォルダは淡色)。元の項目は変えないので、
    /// ビューアで開いている本でもよい。
    func canMakeAlias(_ entries: [FileBrowserEntry]) -> Bool {
        canCompress(entries) && canWriteInto(entries.first?.url.deletingLastPathComponent())
    }

    func makeAliases(_ entries: [FileBrowserEntry]) {
        guard canMakeAlias(entries) else { return }
        state?.operations.makeAliases(entries)
    }

    /// クイックルック(右クリックメニュー。2026-10-01)。パネルは**選択**を見せる(FileBrowserQuickLook)ので、選択の外の項目を
    /// 右クリックしたときはその項目を選んでから出す(ダブルクリックで選択の外の行を開くときと同じ考え)。パネルを出すのは一覧の
    /// ビュー(`FileBrowserState.requestQuickLook` を拾う)。
    func quickLook(_ entries: [FileBrowserEntry]) {
        guard let state, !entries.isEmpty else { return }
        let ids = Set(entries.map(\.id))
        if state.selection != ids { state.selection = ids }
        state.requestQuickLook(toggles: false)
    }

    /// メニューバーの「クイックルック」(⌘Y)。Finder と同じく、出ていれば閉じ、出ていなければいまの選択で出す。
    func toggleQuickLook() {
        guard let state, !state.selection.isEmpty else { return }
        state.requestQuickLook(toggles: true)
    }

    /// 圧縮できるか(段階 6)。同じフォルダの項目だけ(1 つの zip の置き場所が決まらない)。
    func canCompress(_ entries: [FileBrowserEntry]) -> Bool {
        guard canWrite(entries), let parent = entries.first?.url.deletingLastPathComponent() else { return false }
        let parentID = FileBrowserState.id(for: parent)
        return entries.allSatisfy { FileBrowserState.id(for: $0.url.deletingLastPathComponent()) == parentID }
    }

    /// 展開できるか(段階 6)。**選んだ全部が書庫のときだけ**(書庫でない項目が混ざったら淡色。何が展開されるのか曖昧にしない)。
    /// 記号リンク・エイリアスは解けている先で見る(展開先はリンクのあるフォルダ。`FileBrowserOperations.extract`)。
    func canExtract(_ entries: [FileBrowserEntry]) -> Bool {
        canCompress(entries) && entries.allSatisfy { effective($0).isExtractableArchive }
    }

    /// 圧縮。**Finder のエイリアスは先の実体を入れる**(ユーザーの判断 2026-09-29: Finder はエイリアスのファイル自体を入れるが、このアプリは
    /// 拡張属性を運ばないので展開するとエイリアスでなくなる ―― それより先の実体を入れる方が役に立つ。Finder と違うことは許容)。
    /// 記号リンクは Finder と同じく記号リンクのまま(`ZipCompressor`)。解けていないエイリアス(読まない場所の先・無い先)はファイル自体。
    /// 同じ実体を指すエイリアスが複数あれば 1 つにまとめる(同じ名前を 2 度入れない)。
    func compress(_ entries: [FileBrowserEntry], choosingDestination: Bool) {
        guard canCompress(entries) else { return }
        var seen: Set<String> = []
        let items = entries.filter { !$0.isVolume }.compactMap { entry -> URL? in
            let url = entry.isFinderAlias ? effective(entry).url : entry.url
            return seen.insert(FileBrowserState.id(for: url)).inserted ? url : nil
        }
        state?.operations.compress(entries, items: items, choosingDestination: choosingDestination)
    }

    func extract(_ entries: [FileBrowserEntry], placement: ArchiveExtractor.Placement, choosingDestination: Bool) {
        guard canExtract(entries) else { return }
        state?.operations.extract(
            entries, archives: entries.map(effective).filter(\.isExtractableArchive).map(\.url),
            placement: placement, choosingDestination: choosingDestination
        )
    }

    /// 名前を変えられるか。`canChange` に加えて、**複数なら同じフォルダの項目だけ**(一括リネームは 1 つのフォルダの中で名前を
    /// 振り直す ―― `FileBrowserOperations.bulkRename` が断る条件)。2026-10-04 の監査 FBA-3: 以前は淡色の判定がこの条件を見ず、
    /// 「最近の項目」で別々のフォルダの項目を選ぶと「N 項目の名前を変更…」が押せるのに何も起きなかった(圧縮・展開・エイリアスは
    /// `canCompress` の同じ条件で淡色にしていた)。
    func canRename(_ entries: [FileBrowserEntry]) -> Bool {
        guard canChange(entries) else { return false }
        return entries.count <= 1 || canCompress(entries)
    }

    /// 右クリックの「名前を変更」。1 件なら一覧に名前の編集を始めてもらい、複数なら一括リネームのシートを出す(段階 5。Finder と同じ)。
    func beginRename(_ entries: [FileBrowserEntry]) {
        guard canRename(entries) else { return }
        if entries.count == 1, let entry = entries.first {
            state?.requestRename(entry.id)
        } else {
            state?.operations.bulkRename(entries)
        }
    }

    // MARK: - アクセス権・よく使う項目

    /// いま見ようとしているフォルダの読み取りを許可してもらう(SidePanelBrowserState.requestFolderAccessと同じ形)。
    func requestAccessToCurrentFolder() {
        guard let state, let folder = state.currentFolder else { return }
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = String(localized: "Grant Access", language: locale)
        panel.message = String(
            localized: "Grant access to this folder.",
            language: locale
        )
        // 操作されたウインドウのシート(2026-09-27。WindowSheet)。
        WindowSheet.beginChoosing(panel) { [self] urls in
            guard let granted = urls?.first else { return }
            let folderAccess = self.folderAccess
            Task { @MainActor in
                if let folderAccess {
                    await FolderAccessStore.report(await folderAccess.add(url: granted), name: granted.lastPathComponent, locale: locale)
                }
                state.reload()
            }
        }
    }

    /// よく使う項目に足す(「＋」)。選んだフォルダの読み取りも同時に許可される
    /// (FavoriteLocationStoreの型コメント)。
    func addFavoriteLocation() {
        guard allowsSaving else { return }
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = favoriteLocationPanelStartDirectory()
        panel.prompt = String(localized: "Add", language: locale)
        panel.message = String(
            localized: "Choose a folder to add to Favorite Locations.",
            language: locale
        )
        // 操作されたウインドウのシート(2026-09-27。WindowSheet)。その間にファイルブラウザ機能が切られていたら足さない。
        WindowSheet.beginChoosing(panel) { [self] urls in
            guard let granted = urls?.first,
                  preferences?.fileBrowserFeatureEnabled ?? true else { return }
            // 登録の確かめを通して実体のパスで足す(段 5)。リンク・ゴミ箱の中は足さずに知らせる(許可の追加も同じ確かめで断るので、
            // 知らせはよく使う項目の側の 1 回だけ)。**許可を待ってからそのフォルダへ移る**(許可の追加は FileIO の上の確かめを待つ ――
            // 先に移ると、最初の一覧が許可の無いまま読まれる。PR #5 の 10 回目のレビュー)。
            let locale = locale
            let folderAccess = folderAccess
            let favoriteLocations = favoriteLocations
            let start = panel.directoryURL ?? granted.deletingLastPathComponent()
            Task { @MainActor [weak self] in
                _ = await folderAccess?.add(url: granted)
                // 待つ間にファイルブラウザ機能が切られたら、もう書かない(CLAUDE.md「await の後で旗を確かめ直す」)。
                guard self?.preferences?.fileBrowserFeatureEnabled ?? true else { return }
                self?.state?.navigate(to: granted)
                // 次の「＋」は**パネルを閉じた時点で見ていた場所**から始める(2026-09-15、ユーザー判断)。FolderB の中まで入って
                // 何も選ばずに「追加」したなら FolderB の中から。
                // 以前の案は「足したフォルダの親」(granted.deletingLastPathComponent())で、入ってから追加しても FolderA に
                // 戻る。要望があればそちらへ戻すかもしれないので、戻すときはこの右辺を親に替えるだけでよい。
                self?.state?.lastAddedFavoriteLocation = (granted, start)
                guard let favoriteLocations else { return }
                let result = await favoriteLocations.addFolders([granted])
                if let notice = CollectionStore.refusedRegistrationMessage(result.refused, locale: locale) {
                    self?.state?.showToast(notice)
                }
            }
        }
    }

    /// 「＋」のパネルをどこから始めるか。基本は一覧で見ているフォルダ。ただし直前の「＋」で足したフォルダへ移動したまま
    /// なら、そのときパネルを閉じた場所から始める ―― FolderA の中で FolderB を選んで足した後、次の「＋」が FolderB の
    /// 中で開かないように(FileBrowserState.lastAddedFavoriteLocation)。一覧を別の場所へ動かしたら今のフォルダに戻る。
    private func favoriteLocationPanelStartDirectory() -> URL? {
        guard let state else { return nil }
        if let last = state.lastAddedFavoriteLocation,
           FileBrowserState.id(of: state.currentFolder) == FileBrowserState.id(of: FileBrowserState.folderURL(last.added)) {
            return last.panelDirectory
        }
        return state.currentFolder
    }

    /// 右クリックの「よく使う項目に登録」(2026-09-14、ユーザー要望)。まだ登録していないフォルダがあるときだけ押せる
    /// (全部登録済みなら淡色)。フォルダだけ(ファイルが混ざったら淡色)。
    func canAddToFavoriteLocations(_ entries: [FileBrowserEntry]) -> Bool {
        guard allowsSaving, let favoriteLocations, !entries.isEmpty,
              entries.allSatisfy(\.isNavigableFolder)
        else { return false }
        return entries.contains { !favoriteLocations.contains($0.url) }
    }

    /// 登録するのはパスだけ。**ここではアクセス権を足さない**: 一覧に見えている時点で読めているフォルダで、読めなくなれば
    /// 行は残って「アクセスを許可…」の案内に落ちる(FavoriteLocationStore の型コメント。「＋」とはここが違う)。
    func addToFavoriteLocations(_ entries: [FileBrowserEntry]) {
        guard canAddToFavoriteLocations(entries), let favoriteLocations else { return }
        // 登録の確かめを通して実体のパスで足す(段 5)。リンク・ゴミ箱の中は足さずに知らせる。
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        Task { @MainActor [weak self] in
            let result = await favoriteLocations.addFolders(entries.map(\.url))
            if let notice = CollectionStore.refusedRegistrationMessage(result.refused, locale: locale) { self?.state?.showToast(notice) }
        }
    }

    func removeFavoriteLocation(id: UUID) {
        guard allowsSaving else { return }
        favoriteLocations?.remove(id: id)
    }

    /// ツリーのドラッグでよく使う項目を並べ替える(2026-09-14、ユーザー要望)。登録・削除と同じく、並びも保存されるので
    /// シークレットウインドウでは断る。読み取り専用モードとは関係しない(ファイルは変わらない)。
    func moveFavoriteLocation(id: UUID, to destination: Int) {
        guard allowsSaving else { return }
        favoriteLocations?.move(id: id, to: destination)
    }

    // MARK: - 下請け

    /// 記号リンク・エイリアスを開く: 先の項目を開いたのと同じことをする(Finder と同じ。2026-09-29 ―― それまで記号リンクは
    /// `resolvingSymlinksInPath` で解いていたがエイリアスは解かず、先がアプリだとバンドルの中へ移動し、先が画像フォルダでも開き方の設定を
    /// 見なかった)。先は場所を選ばずに FileIO で解く(`FileBrowserLinkResolver.openingTargetInfo`)。先が無い・stat できない
    /// (サンドボックスの外の実体)ときはリンク自身を LaunchServices に渡す ―― LaunchServices はサンドボックスの外でも解けることがあり、
    /// 先が本当に無ければ Finder と同じ「元の項目が見つかりません」のダイアログを出す(レビュー 2026-09-29。それまでは鳴らすだけだった)。
    ///
    /// **開くときは一覧の控え(`FileBrowserState.target(of:)`)を使わずに、いつも解き直す**(2026-10-04、監査 FBU-2)。控えの鍵は
    /// リンク自身のパスと更新日時で、先が動いても消えても変わらないので、控えを先に使っていた頃は、Finder で先を動かした後に古い先へ
    /// 移ろうとして無関係な祖先のフォルダが出た。解いた先は控えにも入れる(淡色の判定を今の先に合わせる)。
    ///
    /// 返す Task は解いて開くまで(テストの待ち合わせ用)。
    @discardableResult
    private func openLink(_ entry: FileBrowserEntry, fromMenu: Bool) -> Task<Void, Never>? {
        let link = entry.url
        // リンクの先を解く間にこの窓で別の本が頼まれたら、解けた先の本で置き換えない(R6-2 と同じ。AppState.OpenIntent)。
        let intent = appState?.beginOpenIntent()
        return Task { [weak self] in
            let target = await FileIO.perform { FileBrowserLinkResolver.openingTargetInfo(of: link) }
            guard let self else { return }
            self.state?.noteLinkTarget(target, for: entry)
            guard let target, target.exists else {
                NSWorkspace.shared.openWithoutWaiting(link)
                return
            }
            await self.openResolved(target.entry, fromMenu: fromMenu, intent: intent)?.value
        }
    }

    /// 解けた先を、その項目を選んで開いたのと同じ場合分けで開く(フォルダは中へ ―― 画像フォルダの開き方の設定に従う、本と画像は
    /// qooViewer、アプリなどそれ以外は既定のアプリ = アプリは起動)。
    /// - Parameter intent: リンクを解き始めたときの開く意図。本を開くとき(先が本・画像、先が画像フォルダで本として開く側)に照合する
    ///   (フォルダの中へ移る・既定のアプリで開くのはこの窓の本と競わないので見ない)。先がフォルダなら `openFolder` へ引き継ぐ ――
    ///   そこで新しく取ると、リンクを解く間に後から頼まれた本に勝ってしまう(2026-10-04 のレビューの RC-1)。
    private func openResolved(_ target: FileBrowserEntry, fromMenu: Bool, intent: AppState.OpenIntent?) -> Task<Void, Never>? {
        if target.isNavigableFolder {
            return openFolder(target, fromMenu: fromMenu, inheritedIntent: intent)
        }
        if target.opensAsBook {
            guard let appState, let intent, appState.isStillWanted(intent) else { return nil }
            openBookFile(target, intent: intent)
        } else {
            NSWorkspace.shared.openWithoutWaiting(target.url)
        }
        return nil
    }

    /// ツリーの行の Return(2026-09-30、ユーザー要望。docs/15「ツリーの Return」)。右ペインの Return と同じ設定
    /// (`fileBrowserImageFolderOpenAction`)に従う: 画像フォルダを本として開く側なら調べて、本なら開く。本として開かなかった
    /// (中へ移動する側の設定・画像フォルダではない)ときは `otherwise`(行の開閉)。ツリーの行はもう現在のフォルダなので、
    /// 「中へ移動」に当たるものは無い。返す Task は調べて開くまで(調べないときは nil)。
    ///
    /// **本とみなすのは直下に画像があるフォルダだけ**(規則 1。`DirectoryBrowser.directlyContainsImageFile`)。右ペインの「開く」が
    /// 使う `isSingleBookFolder` は章ごとに画像フォルダを分けた本(規則 2)も本とするが、ツリーでそれを使うと、画像入りのサブフォルダを
    /// 持つだけの棚のフォルダ(よく使う項目の根など)が Return で本として開き、展開できなかった(使い捨てボリュームでの実機検証、
    /// 2026-09-30。利用者の指示で規則 1 だけにした)。
    @discardableResult
    func openTreeRow(_ entry: FileBrowserEntry, otherwise: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard state != nil else { return nil }
        let action = preferences?.fileBrowserImageFolderOpenAction ?? .openFolder
        // ボリューム(根の行)・マウントポイントは本にしない(`openFolder` と同じ。2026-10-24)。
        guard action.opensAsBook, !Self.isVolumeOrMountPoint(entry) else {
            otherwise()
            return nil
        }
        // 調べる間にこの窓で別の本が頼まれたら、調べ終えたフォルダで置き換えない(2026-10-04 のレビューの R6-2。Return は「開く」の
        // 操作なので、待ち始めるここで開く意図を進める。AppState.OpenIntent)。
        let intent = appState?.beginOpenIntent()
        return Task { [weak self] in
            let isBook = await Self.isImageFolder(entry.url)
            guard let self, self.state != nil else { return }
            if isBook {
                guard let appState = self.appState, let intent, appState.isStillWanted(intent) else { return }
                appState.open(url: entry.url, intent: intent)
            } else {
                otherwise()
            }
        }
    }

    /// ダブルクリック / Return で本として開く画像フォルダか: **直下に画像があるか(規則 1)だけ**を、FileIO の上で名前の列挙だけで
    /// 調べる(子フォルダの中は読まない)。2026-10-24 までは `ShelfFolderResolver.isSingleBookFolder`(規則 1・2)で、章ごとに画像
    /// フォルダを分けた本も本としたが、画像入りのフォルダを 1 つ持つだけの棚のフォルダ・ボリュームまで本として開いた(ツリーの Return は
    /// 2026-09-30 に同じ理由で規則 1 だけにしていた。`openTreeRow`)。章のフォルダの本は「本として開く」(⌥)で開く。
    private nonisolated static func isImageFolder(_ url: URL) async -> Bool {
        await FileIO.perform { DirectoryBrowser.directlyContainsImageFile(url) }
    }
}

/// キーと編集メニューから届く操作(段階4)。リスト(`FileBrowserTableView`)とアイコン表示が同じ口へ渡す。
enum FileBrowserEditCommand {
    case copy, cut, paste
    /// ⌥⌘C「パス名をコピー」(Finder と同じキー。2026-09-21)。
    case copyPathname
    /// ⌥⌘V「ここに項目を移動」。
    case moveItemHere
    /// ⌘⌫。
    case moveToTrash
    /// ⌥⌘⌫「すぐに削除…」(Finder と同じキー。2026-09-23)。
    case deleteImmediately
    case goBack, goForward, goUp

    /// 一覧のキー操作から引く(⌘C/⌘X/⌘V は編集メニューが受けるのでここには無い)。
    static func forKey(_ event: NSEvent) -> FileBrowserEditCommand? {
        forKey(keyCode: event.keyCode, flags: event.modifierFlags)
    }

    static func forKey(keyCode: UInt16, flags modifierFlags: NSEvent.ModifierFlags) -> FileBrowserEditCommand? {
        let flags = modifierFlags.intersection([.command, .option, .shift, .control])
        switch (keyCode, flags) {
        case (51, [.command]): return .moveToTrash                // ⌘⌫
        case (51, [.command, .option]): return .deleteImmediately // ⌥⌘⌫
        case (8, [.command, .option]): return .copyPathname       // ⌥⌘C
        case (9, [.command, .option]): return .moveItemHere       // ⌥⌘V
        case (33, [.command]): return .goBack                     // ⌘[
        case (30, [.command]): return .goForward                  // ⌘]
        case (126, [.command]): return .goUp                      // ⌘↑
        default: return nil
        }
    }
}

@MainActor
protocol FileBrowserEditResponding: AnyObject {
    /// 名前の欄の編集を始めてよいか(読み取り専用モードの間は、クリックからも始めない。段階 8.5)。
    var allowsFileChanges: Bool { get }
    func canPerform(_ command: FileBrowserEditCommand) -> Bool
    func perform(_ command: FileBrowserEditCommand)
}

/// 対象は**いまの選択**(リストの選択は`state.selection`へ写してある)、行き先は表示中のフォルダ。
extension FileBrowserActions: FileBrowserEditResponding {
    func canPerform(_ command: FileBrowserEditCommand) -> Bool {
        guard let state else { return false }
        switch command {
        case .copy: return canModify(state.selectedEntries)
        case .copyPathname: return canCopyPathnames(state.selectedEntries)
        case .cut, .moveToTrash, .deleteImmediately: return canChange(state.selectedEntries)
        case .paste, .moveItemHere: return canPaste(into: state.currentFolder)
        case .goBack: return state.canGoBack
        case .goForward: return state.canGoForward
        case .goUp: return state.canGoUp
        }
    }

    func perform(_ command: FileBrowserEditCommand) {
        guard let state, canPerform(command) else { return }
        switch command {
        case .copy: copy(state.selectedEntries)
        case .copyPathname: copyPathnames(state.selectedEntries)
        case .cut: cut(state.selectedEntries)
        case .paste: paste(into: state.currentFolder)
        case .moveItemHere: paste(into: state.currentFolder, forceMove: true)
        case .moveToTrash: moveToTrash(state.selectedEntries)
        case .deleteImmediately: deleteImmediately(state.selectedEntries)
        case .goBack: state.goBack()
        case .goForward: state.goForward()
        case .goUp: state.goUp()
        }
    }
}

/// 左のツリーで選ばれている行(⌘C / ⌘X / ⌘V の相手。`FileBrowserTreeOutlineView`、2026-10-04)。
struct FileBrowserTreeEditTarget {
    /// 行のフォルダ。
    let entry: FileBrowserEntry
    /// ツリーの根(ボリューム・ホーム・よく使う項目)か。
    let isRoot: Bool
}

/// ツリーのキー(⌘C / ⌘X / ⌘V / ⌘⌫ / ⌥⌘⌫)。対象は**ツリーで選ばれている行**で、右ペインの選択ではない。
/// - コピー: 根の行(ボリューム・ホーム・よく使う項目)でもよい。判定は右ペインと同じ `canModify` なので、ボリュームの行だけは淡色。
/// - カット・ゴミ箱に入れる・すぐに削除: 根の行はしない(ユーザー決定 2026-10-04 ―― 根を移すとツリーの根そのものが動く。ドラッグで
///   掴ませないのと同じ。FileBrowserTreeView の型コメント「ドラッグ&ドロップ」。ホームをゴミ箱に入れられる状態にしない)。ほかは右ペインと
///   同じ `canChange`。
/// - ペースト: その行のフォルダへ(根でもよい。右クリックの「ペースト」と同じ行き先)。⌥⌘V「ここに項目を移動」も同じ行き先へ移す
///   (2026-10-04 の監査 FBA-7)。
extension FileBrowserActions {
    func canPerformInTree(_ command: FileBrowserEditCommand, on target: FileBrowserTreeEditTarget?) -> Bool {
        guard state != nil, let target else { return false }
        switch command {
        case .copy: return canModify([target.entry])
        case .cut, .moveToTrash, .deleteImmediately: return !target.isRoot && canChange([target.entry])
        case .paste, .moveItemHere: return canPaste(into: target.entry.url)
        default: return false
        }
    }

    func performInTree(_ command: FileBrowserEditCommand, on target: FileBrowserTreeEditTarget?) {
        guard let target, canPerformInTree(command, on: target) else { return }
        switch command {
        case .copy: copy([target.entry])
        case .cut: cut([target.entry])
        case .paste: paste(into: target.entry.url)
        case .moveItemHere: paste(into: target.entry.url, forceMove: true)
        case .moveToTrash: moveToTrash([target.entry])
        case .deleteImmediately: deleteImmediately([target.entry])
        default: break
        }
    }

    /// ツリーの行を右ペインへ出せるか(`performOnTreeRowInList` の前提)。根の行(`isTreeRoot`)と、親フォルダの無い行は出せない ――
    /// 隠しファイルを表示しているときに Macintosh HD ▸ Volumes の下に並ぶボリュームの行(マウントポイント)は、根ではない
    /// ふつうのフォルダの行だが、右ペインの一覧ではボリュームとして「コンピュータ」に並ぶので親フォルダが無い(2026-10-04 の監査:
    /// 押せるのに何も起きなかった)。ツリー以外の一覧の行は、いつも右ペインにあるので出せる。
    static func canRevealTreeRowInList(_ context: FileBrowserMenuContext) -> Bool {
        guard context.kind == .tree else { return true }
        guard !context.isTreeRoot, context.entries.count == 1, let entry = context.entries.first else { return false }
        return FileBrowserState.parent(of: entry.url) != nil
    }

    /// ツリーの行の右クリックの「名前を変更」「クイックルック」「メタデータの編集…」(2026-10-04、利用者の決定)。3 つとも**右ペインの一覧の
    /// 選択**を相手にする仕組み(名前の欄は一覧の行にだけある・クイックルックのパネルは一覧が受ける・インスペクタは一覧の選択を見せる)なので、
    /// 右ペインをその行の親フォルダへ移してその行を選び(`FileBrowserState.reveal`。「戻る」で元のフォルダへ戻れる)、読み終えてから一覧の
    /// 項目で行う。ツリーの中で完結させる案(ツリーの行に名前の欄・パネルの受け手を作る)は、名前の編集の安全策
    /// (`FileBrowserNameEditing`)をツリーにも作り直すことになるので採らなかった。根の行は淡色(親フォルダを読む許可が無いことがある)。
    ///
    /// 読み終える前に別のフォルダへ移った・一覧にその項目が無い(絞り込み・消えた)ときは鳴らして何もしない。
    /// - Returns: 移って行うまでの Task(**テストのための口**)。
    @discardableResult
    func performOnTreeRowInList(_ command: FileBrowserMenuCommand, _ entry: FileBrowserEntry) -> Task<Void, Never>? {
        guard let state, let parent = FileBrowserState.parent(of: entry.url) else {
            // 淡色にしてあるので来ないはず(`canRevealTreeRowInList`)。来たら黙らずに鳴らす。
            UserFeedback.beep()
            return nil
        }
        let parentKey = FileBrowserState.location(of: parent).selectionKey
        state.reveal(entry.url)
        return Task { [weak self, weak state] in
            await state?.settle()
            guard let self, let state, self.state === state else { return }
            guard state.location.selectionKey == parentKey, let listed = state.entry(withID: entry.id) else {
                UserFeedback.beep()
                return
            }
            switch command {
            case .rename: self.beginRename([listed])
            case .quickLook: self.quickLook([listed])
            case .editMetadata: await self.editMetadata([listed])?.value
            default: break
            }
        }
    }
}

/// 右クリックメニューの種類(要望の一覧どおり、フォルダ・ファイル・空きスペース・ツリーで並びが違う)。
/// **項目の数は選択の状態で変えない**(できない項目は淡色 ―― 計画 段階4)。
enum FileBrowserMenuKind {
    case folder
    case file
    /// 一覧の空きスペース。
    case background
    /// 左のツリーの行(共通の右クリックメニュー)。
    case tree

    /// 右クリックした項目から決める(複数選択でも、右クリックした 1 件の種類で決める)。
    static func of(_ entry: FileBrowserEntry) -> FileBrowserMenuKind {
        entry.isNavigableFolder ? .folder : .file
    }
}

extension FileBrowserActions {
    /// ツリーのホームの行か(根の行で、項目が実際のホーム)。パスの文字列だけで決める(ファイルに触らない)。
    static func isHomeTreeRoot(_ context: FileBrowserMenuContext) -> Bool {
        guard context.isTreeRoot, context.entries.count == 1, let entry = context.entries.first else { return false }
        return MountTable.normalized(entry.url.path)
            == MountTable.normalized(FileBrowserListing.realHomeDirectory().path)
    }
}

/// 右クリックメニューの対象。
struct FileBrowserMenuContext {
    let kind: FileBrowserMenuKind
    let entries: [FileBrowserEntry]
    /// 「ペースト」「新規フォルダ」の行き先。一覧では表示中のフォルダ、ツリーではその行のフォルダ。
    let folder: URL?
    /// ツリーの根(ボリューム・ホーム・よく使う項目)の行か。根は「カット」「ゴミ箱に入れる」「すぐに削除…」「名前を変更」「クイックルック」
    /// 「メタデータの編集…」が淡色(キーと同じ。`canPerformInTree`、`performOnTreeRowInList`)。
    var isTreeRoot = false
}

/// 右クリックメニューの項目(リスト・アイコン・ツリーで共有)。
enum FileBrowserMenuCommand {
    case open
    case openInNewTab
    case openInNewNormalWindow
    case openInNewPrivateWindow
    /// ⌥ を押している間の「開く」「新規タブで開く」「新規ノーマルウインドウで開く」「新規シークレットウインドウで開く」
    /// (フォルダだけ。`optionAlternate(for:actions:)`、2026-10-24)。
    case openAsBook
    case openAsBookInNewTab
    case openAsBookInNewNormalWindow
    case openAsBookInNewPrivateWindow
    case createCollection
    case addToCollection
    case openWith
    /// ⌥ を押している間の「このアプリケーションで開く」(`optionAlternate`)。
    case alwaysOpenWith
    case rename
    case copy
    /// ⌥ を押している間の「コピー」(`optionAlternate`)。
    case copyPathname
    case cut
    case paste
    case newFolder
    case moveToTrash
    /// ⌥ を押している間の「ゴミ箱に入れる」(`optionAlternate`。Finder の「すぐに削除…」)。
    case deleteImmediately
    /// サブメニュー「圧縮」(ここに圧縮 / 保存先を選んで圧縮…)。
    case compress
    /// サブメニュー「展開」(ここに展開 / 「〈名前〉」に展開 / 展開先を選んで展開…)。
    case extract
    case compressHere
    case compressTo
    case extractHere
    case extractToFolder
    case extractTo
    case editMetadata
    case exportBook
    case addToFavoriteLocations
    /// 「スマートライブラリの対象に追加」(2026-09-23、利用者の指示)。本(画像フォルダ)でないフォルダだけ ―― 本かどうかは
    /// 選んだときに調べる(FileBrowserActions.addToSmartLibrary)。
    case addToSmartLibrary
    /// サブメニュー「自動リネーム」(規則ごとのチェック・このフォルダの規則を作る・設定を開く。2026-09-15)。
    case autoRename
    case showInFinder
    /// Finder の「情報を見る」(FileBrowserActions.showInfo。2026-09-18)。
    case getInfo
    /// Finder の「クイックルック」(2026-10-01、利用者の要望)。スペースキーと同じパネルを出す(FileBrowserActions.quickLook)。
    /// ツリーには出さない(ツリーはパネルの受け手にならない。Finder のサイドバーにも無い)。
    case quickLook
    /// Finder の「エイリアスを作成」(2026-10-01、利用者の要望。FileBrowserActions.makeAliases)。名前は Finder と同じ(FinderAliasName)。
    case makeAlias
    /// 「シークレットフォルダに追加」/「シークレットフォルダから外す」(2026-10-03。FileBrowserSecretFolderActions.swift)。
    /// アプリ固有の項目なので一番下の群。フォルダとツリーだけ。
    case secretFolder
    /// Finder の「“名前”を取り出す」(2026-10-27、利用者の要望。FileBrowserVolumeActions.swift)。**アンマウントできるボリューム 1 つを
    /// 右クリックしたときだけ**「ゴミ箱に入れる」の後ろに出る(Finder がボリュームでその位置に出す)。`groups(for:)` には載せない ――
    /// 組む側(FileBrowserMenuBuilder)が足す。ほかの項目と違って出たり消えたりするのは、Finder もボリュームにしか出さないから。
    case eject

    /// 種類ごとの並び。内側の配列が区切り線で分かれる 1 群。
    ///
    /// **並びの方針(2026-10-01、利用者の決定)**: 上は Finder 由来の項目を Finder の群の並びで(開く ─ ゴミ箱 ─ 情報を見る・名前・圧縮・
    /// エイリアス・クイックルック ─ コピー ─ 場所)、**アプリ固有の項目は下にまとめる**(コレクション ─ メタデータ・書き出し ─
    /// スマートライブラリ・自動リネーム。Finder がクイックアクション・サービスを下に置くのと同じ)。Finder にそろえ切ることはしない
    /// (群として適切に並んでいればよい): 新規タブ・ウインドウで開くは開くの群、展開は圧縮の隣、よく使う項目に登録(Finder の
    /// 「サイドバーに追加」)は Finder で表示の隣。項目を足すときもこの方針で置き場所を決める(docs/15「右クリック」)。
    ///
    /// - Parameters:
    ///   - includesLibrary: false なら「コレクションを作成」「コレクションに登録」の群を省く(環境設定「ライブラリを有効にする」がOFF。
    ///     2026-09-21)。選択の状態で項目の数を変えない決まりとは別の話 ―― 機能そのものが無いので、淡色で残さずに消す。
    ///   - includesSmartLibrary: false なら「スマートライブラリの対象に追加」を省く(「スマートライブラリを有効にする」がOFF。同じ理由)。
    static func groups(
        for kind: FileBrowserMenuKind, includesLibrary: Bool = true, includesSmartLibrary: Bool = true
    ) -> [[FileBrowserMenuCommand]] {
        let groups = allGroups(for: kind)
        guard !includesLibrary || !includesSmartLibrary else { return groups }
        return groups
            .map { group in
                group.filter { command in
                    switch command {
                    case .createCollection, .addToCollection: includesLibrary
                    case .addToSmartLibrary: includesSmartLibrary
                    default: true
                    }
                }
            }
            .filter { !$0.isEmpty }
    }

    private static func allGroups(for kind: FileBrowserMenuKind) -> [[FileBrowserMenuCommand]] {
        switch kind {
        case .folder:
            [[.open, .openInNewTab, .openInNewNormalWindow, .openInNewPrivateWindow, .openWith],
             [.moveToTrash],
             [.getInfo, .rename, .compress, .makeAlias, .quickLook],
             [.copy, .cut, .paste, .newFolder],
             [.showInFinder, .addToFavoriteLocations],
             [.createCollection, .addToCollection],
             [.editMetadata, .exportBook],
             [.addToSmartLibrary, .autoRename],
             [.secretFolder]]
        case .file:
            [[.open, .openInNewTab, .openInNewNormalWindow, .openInNewPrivateWindow, .openWith],
             [.moveToTrash],
             [.getInfo, .rename, .compress, .extract, .makeAlias, .quickLook],
             [.copy, .cut, .paste],
             [.showInFinder],
             [.createCollection, .addToCollection],
             [.editMetadata, .exportBook]]
        case .tree:
            // 同じフォルダなら右ペインのフォルダと同じメニューにする(2026-10-04、ユーザー要望)。コピー・カットはツリーのキー ⌘C / ⌘X と
            // 揃えた。根の行はカット・ゴミ箱に入れる(⌥ ですぐに削除)・名前を変更・クイックルック・メタデータの編集を淡色にする(isTreeRoot)。
            // 圧縮・エイリアス・コレクション・書き出しは項目の URL だけで済むので同じに出す(できたものは行のフォルダの親に置かれる)。
            // 名前を変更・クイックルック・メタデータの編集は一覧の選択を使うので、右ペインを親フォルダへ移して選んでから行う
            // (`FileBrowserActions.performOnTreeRowInList`)。表示中のフォルダをゴミ箱に入れたら、右ペインは残っている祖先へ移る
            // (FileBrowserState の読み込みの notFound)。
            [[.open, .openInNewTab, .openInNewNormalWindow, .openInNewPrivateWindow, .openWith],
             [.moveToTrash],
             [.getInfo, .rename, .compress, .makeAlias, .quickLook],
             [.copy, .cut, .paste, .newFolder],
             [.showInFinder, .addToFavoriteLocations],
             [.createCollection, .addToCollection],
             [.editMetadata, .exportBook],
             [.addToSmartLibrary, .autoRename],
             [.secretFolder]]
        case .background:
            // 「表示」「表示順序」のサブメニューは組む側が足す(FileBrowserMenuBuilder)。
            [[.paste, .newFolder]]
        }
    }

    /// 右クリックメニューを開いたまま ⌥ を押している間、この項目と入れ替わる項目(Finder と同じ。2026-09-21)。
    /// AppKit の「代わりの項目」(`NSMenuItem.isAlternate`)で組むので、入れ替わっても**見えている項目の数は変わらない**。
    /// `groups(for:)` には載せない ―― 元の項目のすぐ後ろに、組む側(FileBrowserMenuBuilder)が足す。
    ///
    /// 開く 4 項目は、フォルダ(リンクの先がフォルダでも)を 1 つ選んでいるときだけ「本として〜」に入れ替わる(2026-10-24、ユーザー決定。
    /// 既定の開く 4 項目はフォルダを常にファイルブラウザで開く)。ファイルには入れ替わる項目が無い(本・画像はもとからビューアで開く)。
    func optionAlternate(for entries: [FileBrowserEntry], actions: FileBrowserActions) -> FileBrowserMenuCommand? {
        switch self {
        case .copy: .copyPathname
        case .openWith: .alwaysOpenWith
        case .moveToTrash: .deleteImmediately
        case .open, .openInNewTab, .openInNewNormalWindow, .openInNewPrivateWindow:
            actions.isSingleFolder(entries) ? asBookAlternate : nil
        default: nil
        }
    }

    /// 開く 4 項目それぞれの「本として〜」。
    private var asBookAlternate: FileBrowserMenuCommand? {
        switch self {
        case .open: .openAsBook
        case .openInNewTab: .openAsBookInNewTab
        case .openInNewNormalWindow: .openAsBookInNewNormalWindow
        case .openInNewPrivateWindow: .openAsBookInNewPrivateWindow
        default: nil
        }
    }

    var title: String.LocalizationValue {
        switch self {
        case .open: "Open"
        case .openInNewTab: "Open in New Tab"
        case .openInNewNormalWindow: "Open in New Normal Window"
        case .openInNewPrivateWindow: "Open in New Private Window"
        case .openAsBook: "Open as Book"
        case .openAsBookInNewTab: "Open as Book in New Tab"
        case .openAsBookInNewNormalWindow: "Open as Book in New Normal Window"
        case .openAsBookInNewPrivateWindow: "Open as Book in New Private Window"
        case .createCollection: "Create Collection"
        case .addToCollection: "Add to Collection"
        case .openWith: "Open With"
        case .alwaysOpenWith: "Always Open With"
        case .rename: "Rename"
        case .copy: "Copy"
        case .copyPathname: "Copy as Pathname"
        case .cut: "Cut"
        case .paste: "Paste"
        case .newFolder: "New Folder"
        case .moveToTrash: "Move to Trash"
        case .deleteImmediately: "Delete Immediately…"
        case .compress: "Compress"
        case .extract: "Extract"
        case .compressHere: "Compress Here"
        case .compressTo: "Compress To…"
        case .extractHere: "Extract Here"
        case .extractToFolder: "Extract to Folder"
        case .extractTo: "Extract To…"
        case .editMetadata: "Edit Metadata…"
        case .exportBook: "Export Book"
        case .addToFavoriteLocations: "Add to Favorite Locations"
        case .addToSmartLibrary: "Add to Smart Library Targets"
        case .autoRename: "Auto Rename"
        case .showInFinder: "Show in Finder"
        case .getInfo: "Get Info"
        case .quickLook: "Quick Look"
        case .makeAlias: "Make Alias"
        case .secretFolder: "Add to Secret Folders"
        case .eject: "Eject"
        }
    }

    /// 項目の表示名。複数を選んで右クリックしたときの「名前を変更」だけ、件数入りの「N 項目の名前を変更…」にする
    /// (Finder の「^0項目の名称変更…」。押すと一括リネームのシートが出る)。項目の数は変わらない。
    func title(in context: FileBrowserMenuContext, locale: Locale, actions: FileBrowserActions? = nil) -> String {
        // 一覧にそのまま載っているフォルダなら「外す」(項目の数は変わらない)。
        if self == .secretFolder, actions?.isListedSecretFolder(context.entries) == true {
            return String(localized: "Remove from Secret Folders", language: locale)
        }
        if self == .eject, let entry = FileBrowserActions.ejectTarget(context.entries) {
            return String(format: String(localized: "Eject “%@”", language: locale), entry.displayName)
        }
        if self == .rename, context.entries.count > 1 {
            return String(format: String(localized: "Rename %lld Items…", language: locale), context.entries.count)
        }
        // 「〈名前〉に展開」は作るフォルダの名前を出す(Finder の「アーカイブユーティリティ」は名前を見せずに作るので、何ができるか分からない)。
        if self == .extractToFolder {
            if context.entries.count == 1, let entry = context.entries.first {
                return String(
                    format: String(localized: "Extract to “%@”", language: locale), ArchiveExtractor.folderName(for: entry.url)
                )
            }
            return String(localized: "Extract Each to Its Own Folder", language: locale)
        }
        return String(localized: title, language: locale)
    }

    /// サブメニューの中身(サブメニューを持たない項目は nil)。
    var submenu: [FileBrowserMenuCommand]? {
        switch self {
        case .compress: [.compressHere, .compressTo]
        case .extract: [.extractHere, .extractToFolder, .extractTo]
        default: nil
        }
    }

    @MainActor
    func isEnabled(in context: FileBrowserMenuContext, actions: FileBrowserActions) -> Bool {
        let entries = context.entries
        switch self {
        case .open:
            // Return・ダブルクリックと同じ判定(canOpen)。段階 4a では「ファイルは本と画像だけ」(要望)だったが、Return では
            // ほかのファイルも既定のアプリで開けたので、2026-09-19 にユーザー判断でそちらへ揃えた。フォルダは常に中へ
            // (本として開くのは ⌥ の「本として開く」。openFromMenu)。
            return actions.canOpen(entries)
        case .openInNewTab, .openInNewNormalWindow, .openInNewPrivateWindow:
            return actions.canOpenInNewWindow(entries)
        case .openAsBook, .openAsBookInNewTab, .openAsBookInNewNormalWindow, .openAsBookInNewPrivateWindow:
            // ボリューム・マウントポイントは淡色(ボリュームを 1 冊の本として読ませない。canOpenAsBook)。
            return actions.canOpenAsBook(entries)
        case .createCollection, .addToCollection:
            // 保存データへの書き込みなので、シークレットウインドウでは淡色(決定事項 Q8)。ライブラリ機能がOFFなら項目ごと出ない。
            // シークレットフォルダの本だけなら淡色(入れられない。FileBrowserActions.canAddToCollections)。
            return actions.isLibraryFeatureEnabled && actions.allowsSaving && actions.canAddToCollections(entries)
        case .openWith:
            return !entries.isEmpty && !entries.contains(where: \.isVolume)
        case .alwaysOpenWith:
            return actions.canAlwaysOpenWith(entries)
        case .copyPathname:
            return actions.canCopyPathnames(entries)
        case .editMetadata:
            // ツリーの根の行は右ペインへ出せないことがある(`performOnTreeRowInList`)。
            return FileBrowserActions.canRevealTreeRowInList(context) && actions.allowsSaving && actions.canUseAsSingleBook(entries)
        case .exportBook:
            return actions.canUseAsSingleBook(entries) && actions.state?.bookSheet == nil
        case .compressHere:
            // ツリーのホームの行は、行き先(親の /Users)へ書けない(2026-10-04 の監査 FBA-10)。押せるのに必ず失敗を報告していた。
            // 「保存先を選んで圧縮…」は動くので淡色にしない。よく使う項目の根は親へ書ける許可があれば成功するので、パスだけで
            // 決まるホームの行だけを淡色にする(書けるかを確かめに行くのは、ネットワーク上の根でメインを止めうるのでしない)。
            return !FileBrowserActions.isHomeTreeRoot(context) && actions.canCompress(entries)
        case .compress, .compressTo:
            return actions.canCompress(entries)
        case .extract, .extractHere, .extractToFolder, .extractTo:
            return actions.canExtract(entries)
        // 読み取り専用モードの間は、ファイルを変える項目を淡色にする(消さない ―― 項目の数を変えない。段階 8.5)。
        case .rename, .cut, .moveToTrash, .deleteImmediately:
            // ツリーの根(ボリューム・ホーム・よく使う項目)は移さない・消さない・名前を変えない(`canPerformInTree` と同じ。根を移すと
            // ツリーの根そのものが動く。ホームをゴミ箱に入れる項目を押せる状態にしない。名前の変更は右ペインへ出せないことがある)。
            if context.isTreeRoot { return false }
            if self == .rename {
                guard FileBrowserActions.canRevealTreeRowInList(context) else { return false }
                return actions.canRename(entries)
            }
            return actions.canChange(entries)
        case .copy:
            return actions.canModify(entries)
        case .paste:
            return actions.canPaste(into: context.folder)
        case .newFolder:
            return actions.canCreateFolder(in: context.folder)
        case .addToFavoriteLocations:
            return actions.canAddToFavoriteLocations(entries)
        case .addToSmartLibrary:
            return actions.canAddToSmartLibrary(entries)
        case .autoRename:
            // 親はフォルダ 1 つ・保存できるウインドウなら開ける。中の項目は autoRenameMenuNodes が 1 つずつ決める(2026-09-19)。
            return actions.canShowAutoRenameMenu(entries)
        case .showInFinder, .getInfo:
            return !entries.isEmpty
        case .quickLook:
            return FileBrowserActions.canRevealTreeRowInList(context) && !entries.isEmpty
        case .makeAlias:
            // エイリアスもその項目の隣(親)に作る。ホームの行は「ここに圧縮」と同じく淡色(監査 FBA-10)。
            return !FileBrowserActions.isHomeTreeRoot(context) && actions.canMakeAlias(entries)
        case .secretFolder:
            return actions.canToggleSecretFolder(entries)
        case .eject:
            // 読み取り専用モードでも押せる(ファイルを変えない ―― ツリーの印のボタンと同じ)。
            return actions.canEject(entries)
        }
    }

    @MainActor
    func perform(in context: FileBrowserMenuContext, actions: FileBrowserActions) {
        let entries = context.entries
        switch self {
        case .open: actions.openFromMenu(entries)
        case .openInNewTab: entries.first.map { actions.open($0, in: .newTab) }
        case .openInNewNormalWindow: entries.first.map { actions.open($0, in: .newNormalWindow) }
        case .openInNewPrivateWindow: entries.first.map { actions.open($0, in: .newPrivateWindow) }
        case .openAsBook: entries.first.map { actions.openAsBook($0, in: nil) }
        case .openAsBookInNewTab: entries.first.map { actions.openAsBook($0, in: .newTab) }
        case .openAsBookInNewNormalWindow: entries.first.map { actions.openAsBook($0, in: .newNormalWindow) }
        case .openAsBookInNewPrivateWindow: entries.first.map { actions.openAsBook($0, in: .newPrivateWindow) }
        case .createCollection: actions.createCollection(from: entries)
        case .editMetadata:
            if context.kind == .tree, let entry = entries.first {
                actions.performOnTreeRowInList(self, entry)
            } else {
                actions.editMetadata(entries)
            }
        // サブメニューを持つ項目(中身は submenu / dynamicChildren)。
        case .addToCollection, .openWith, .alwaysOpenWith, .compress, .extract, .exportBook, .autoRename: break
        case .compressHere: actions.compress(entries, choosingDestination: false)
        case .compressTo: actions.compress(entries, choosingDestination: true)
        case .extractHere: actions.extract(entries, placement: .contents, choosingDestination: false)
        case .extractToFolder: actions.extract(entries, placement: .ownFolder, choosingDestination: false)
        case .extractTo: actions.extract(entries, placement: .contents, choosingDestination: true)
        case .rename:
            if context.kind == .tree, let entry = entries.first {
                actions.performOnTreeRowInList(self, entry)
            } else {
                actions.beginRename(entries)
            }
        case .copy: actions.copy(entries)
        case .copyPathname: actions.copyPathnames(entries)
        case .cut: actions.cut(entries)
        case .paste: actions.paste(into: context.folder)
        case .newFolder: actions.newFolder(in: context.folder)
        case .moveToTrash: actions.moveToTrash(entries)
        case .deleteImmediately: actions.deleteImmediately(entries)
        case .addToFavoriteLocations: actions.addToFavoriteLocations(entries)
        case .addToSmartLibrary: actions.addToSmartLibrary(entries)
        case .secretFolder: actions.toggleSecretFolder(entries)
        case .showInFinder: actions.showInFinder(entries)
        case .getInfo: actions.showInfo(entries)
        case .quickLook:
            if context.kind == .tree, let entry = entries.first {
                actions.performOnTreeRowInList(self, entry)
            } else {
                actions.quickLook(entries)
            }
        case .makeAlias: actions.makeAliases(entries)
        case .eject: FileBrowserActions.ejectTarget(entries).map { actions.ejectVolume($0) }
        }
    }
}

/// AppKitの一覧(リスト・ツリー)の右クリックメニューを組む。項目は`FileBrowserMenuCommand`に委ねる。
@MainActor
final class FileBrowserMenuBuilder: NSObject {
    private var context = FileBrowserMenuContext(kind: .background, entries: [], folder: nil)
    private weak var actions: FileBrowserActions?

    /// `menu`の中身を`context`向けに作り直す。空きスペースには「表示」「表示順序」のサブメニューも付ける。
    func rebuild(_ menu: NSMenu, for context: FileBrowserMenuContext, actions: FileBrowserActions?, locale: Locale) {
        menu.removeAllItems()
        // 既定の autoenablesItems = true は、対象がアクションに応答するだけで項目を有効にし、`isEnabled` を
        // 無視する(段階3から、淡色にしたはずの項目がすべて押せる状態だった。段階4の実機検証 2026-09-13)。
        menu.autoenablesItems = false
        self.context = context
        self.actions = actions
        guard let actions else { return }
        for group in FileBrowserMenuCommand.groups(
            for: context.kind, includesLibrary: actions.isLibraryFeatureEnabled,
            includesSmartLibrary: actions.isSmartLibraryFeatureEnabled
        ) {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for command in group {
                menu.addItem(fullMenuItem(for: command, locale: locale, actions: actions))
                // ⌥ を押している間だけ入れ替わる項目(Finder と同じ)。AppKit の決まり: 元の項目の**すぐ後ろ**に置き、
                // キーは同じ(どちらも無し)で修飾キーだけ違える。メニューを開いたまま ⌥ を押す・離すと、その場で入れ替わる。
                if let alternate = command.optionAlternate(for: context.entries, actions: actions) {
                    let item = fullMenuItem(for: alternate, locale: locale, actions: actions)
                    item.isAlternate = true
                    item.keyEquivalentModifierMask = [.option]
                    menu.addItem(item)
                }
                // アンマウントできるボリュームなら「ゴミ箱に入れる」(と ⌥ の「すぐに削除…」)の後ろに「“名前”を取り出す」。
                if command == .moveToTrash, FileBrowserActions.ejectTarget(context.entries) != nil {
                    menu.addItem(fullMenuItem(for: .eject, locale: locale, actions: actions))
                }
            }
        }
        guard context.kind == .background, let state = actions.state else { return }
        menu.addItem(.separator())
        let view = NSMenu()
        for mode in FileBrowserViewMode.allCases {
            let item = NSMenuItem(title: String(localized: mode.menuTitle, language: locale),
                                  action: #selector(chooseViewMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = state.viewMode == mode ? .on : .off
            view.addItem(item)
        }
        let viewItem = NSMenuItem(title: String(localized: "View", language: locale), action: nil, keyEquivalent: "")
        viewItem.submenu = view
        menu.addItem(viewItem)

        let sort = NSMenu()
        for key in FolderBrowserSortKey.allCases {
            let item = NSMenuItem(title: String(localized: key.titleValue, language: locale),
                                  action: #selector(chooseSortKey(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key.rawValue
            item.state = state.sortKey == key ? .on : .off
            sort.addItem(item)
        }
        sort.addItem(.separator())
        for direction in FolderBrowserSortDirection.allCases {
            let item = NSMenuItem(title: String(localized: direction.titleValue, language: locale),
                                  action: #selector(chooseSortDirection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = direction.rawValue
            item.state = state.sortDirection == direction ? .on : .off
            sort.addItem(item)
        }
        let sortItem = NSMenuItem(title: String(localized: "Sort By", language: locale), action: nil, keyEquivalent: "")
        sortItem.submenu = sort
        menu.addItem(sortItem)
    }

    /// 1 項目ぶん(サブメニューを持つものは中身ごと)。
    private func fullMenuItem(for command: FileBrowserMenuCommand, locale: Locale, actions: FileBrowserActions) -> NSMenuItem {
        let item = menuItem(for: command, locale: locale, actions: actions)
        if let nodes = command.dynamicChildren(in: context, actions: actions, locale: locale) {
            item.action = nil
            item.submenu = Self.menu(from: nodes)
        } else if let children = command.submenu {
            item.action = nil
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for child in children {
                submenu.addItem(menuItem(for: child, locale: locale, actions: actions))
            }
            item.submenu = submenu
        }
        return item
    }

    private func menuItem(for command: FileBrowserMenuCommand, locale: Locale, actions: FileBrowserActions) -> NSMenuItem {
        let item = NSMenuItem(
            title: command.title(in: context, locale: locale, actions: actions),
            action: #selector(performCommand(_:)), keyEquivalent: ""
        )
        item.target = self
        item.representedObject = CommandBox(command)
        item.isEnabled = command.isEnabled(in: context, actions: actions)
        return item
    }

    /// 場面で変わるサブメニュー(FileBrowserMenuNode)を NSMenu に。スマートライブラリのリストの右クリックも使う。
    static func menu(from nodes: [FileBrowserMenuNode]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for node in nodes {
            switch node {
            case .separator:
                menu.addItem(.separator())
            case .item(let title, let image, let isEnabled, let action):
                let item = NSMenuItem(title: title, action: #selector(MenuNodeBox.invokeAction(_:)), keyEquivalent: "")
                let box = MenuNodeBox(action)
                item.target = box
                // target は weak なので、箱は項目の representedObject に持たせて生かす。
                item.representedObject = box
                item.image = image
                item.showsImageOnMacOS27()
                item.isEnabled = isEnabled
                menu.addItem(item)
            case .toggle(let title, let isOn, let isEnabled, let action):
                let item = NSMenuItem(title: title, action: #selector(MenuNodeBox.invokeAction(_:)), keyEquivalent: "")
                let box = MenuNodeBox(action)
                item.target = box
                item.representedObject = box
                item.state = isOn ? .on : .off
                item.isEnabled = isEnabled
                menu.addItem(item)
            case .submenu(let title, let isEnabled, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = Self.menu(from: children)
                item.isEnabled = isEnabled
                menu.addItem(item)
            }
        }
        return menu
    }

    /// 場面で変わる項目の閉包を NSMenuItem の target にするための箱。
    ///
    /// **action を `perform(_:)` と名付けない**(段階 8 の実機検証 2026-09-14)。NSObject の `perform(_:)`(`performSelector:`)と
    /// 名前がぶつかり、`#selector` がそちらを指して、項目を押しても何も起きなかった(テストはメニューを通らないので通っていた)。
    private final class MenuNodeBox: NSObject {
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        @objc func invokeAction(_ sender: NSMenuItem) { action() }
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? CommandBox, let actions else { return }
        box.command.perform(in: context, actions: actions)
    }

    @objc private func chooseViewMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FileBrowserViewMode(rawValue: raw) else { return }
        actions?.state?.viewMode = mode
    }

    @objc private func chooseSortKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = FolderBrowserSortKey(rawValue: raw) else { return }
        actions?.state?.sortKey = key
    }

    @objc private func chooseSortDirection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let direction = FolderBrowserSortDirection(rawValue: raw) else { return }
        actions?.state?.sortDirection = direction
    }

    /// 項目の`representedObject`に列挙型を載せるための箱。
    private final class CommandBox: NSObject {
        let command: FileBrowserMenuCommand
        init(_ command: FileBrowserMenuCommand) { self.command = command }
    }
}

/// 場面で変わるサブメニューの中身(SwiftUI 版)。
struct FileBrowserMenuNodeItems: View {
    let nodes: [FileBrowserMenuNode]

    var body: some View {
        ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
            switch node {
            case .separator:
                Divider()
            case .item(let title, let image, let isEnabled, let action):
                Button {
                    action()
                } label: {
                    if let image {
                        // macOS 27 SDK ではメニューの画像が既定で隠れる(NSMenuItem.showsImageOnMacOS27 のコメント)。
                        // SwiftUI 側は`.titleAndIcon`で表示を指定する(macOS 27 のリリースノートが示す方法)。
                        Label { Text(verbatim: title) } icon: { Image(nsImage: image) }
                            .labelStyle(.titleAndIcon)
                    } else {
                        Text(verbatim: title)
                    }
                }
                .disabled(!isEnabled)
            case .toggle(let title, let isOn, let isEnabled, let action):
                // Toggle の `set` は渡される値を使わない(HomeMenuItems の型コメント)。
                Toggle(isOn: Binding(get: { isOn }, set: { _ in action() })) {
                    Text(verbatim: title)
                }
                .disabled(!isEnabled)
            case .submenu(let title, let isEnabled, let children):
                if isEnabled {
                    Menu {
                        FileBrowserMenuNodeItems(nodes: children)
                    } label: {
                        Text(verbatim: title)
                    }
                } else {
                    FileBrowserDisabledSubmenu(title: title)
                }
            }
        }
    }
}

/// 淡色のサブメニューの代わり。**SwiftUI の `.contextMenu` の中の `Menu` には `.disabled` が効かない**(2026-09-14、macOS 26.6 で実測。
/// `.disabled` を `Menu` / `Group` / `Section` に付ける・`\.isEnabled` を入れる・`menuStyle` を変える・`primaryAction` 付き、のどれも親項目は
/// 押せる見た目のままで、中の項目だけが淡色になった)。押せない `Button` は矢印が出ないが、項目の数は変わらない。
/// ファイルブラウザのアイコン表示は 2026-09-15 に AppKit のメニューへ移ったので、使うのはコレクションの中の右クリック。
///
/// **メニューバーの `Menu` も同じ**(2026-10-03 と 2026-10-04 の実機: 親は押せる見た目のまま、中の項目は淡色)。メニューバーでは
/// `MenuBarSubmenu` がこれで描き分ける(監査 X-1。淡色のときに中身を空にしていた「コレクションに登録」「このアプリケーションで開く」は、
/// 押せる見た目の親を開くと空のサブメニューが出た)。
struct FileBrowserDisabledSubmenu: View {
    private let label: Text

    init(title: String) {
        label = Text(verbatim: title)
    }

    /// 題が LocalizedStringKey のとき(メニューバー。`Text` の引き方は `Menu("…")` と同じ)。
    init(_ titleKey: LocalizedStringKey) {
        label = Text(titleKey)
    }

    var body: some View {
        Button {} label: { label }
            .disabled(true)
    }
}

extension NSMenuItem {
    /// 画像を必ず表示させる。`FileBrowserMenuNode.item`の画像(「このアプリケーションで開く」のアプリアイコン)用。
    ///
    /// ■ macOS 27 SDK でリンクするとメニューの画像が既定で隠れる(2026-09-18、実機で確認)
    /// macOS 27 から、メニューバーと右クリックメニューの項目の画像は AppKit が表示するかどうかを決め、
    /// 既定では隠す。SF Symbols は 26 SDK 以降でリンクしたアプリから、アプリアイコンのような普通の画像も
    /// **27 SDK でリンクしたアプリから**隠れる(macOS 27 リリースノート 170477566 / 179374305)。
    /// Finder の「このアプリケーションで開く」は 27 でもアイコン付きなので、それに揃えて表示を指定する。
    /// SF Symbols の項目(ほかのメニュー)は OS の新しい既定に任せ、ここは通さない。
    ///
    /// `preferredImageVisibility`は macOS 27 SDK にしかないので、`#if compiler`で 26 SDK(CI の Xcode 26.6)の
    /// ビルドから外す。26 SDK でリンクしたビルドは普通の画像が隠れないので、外れても見た目は変わらない。
    func showsImageOnMacOS27() {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            preferredImageVisibility = .visible
        }
        #endif
    }
}
