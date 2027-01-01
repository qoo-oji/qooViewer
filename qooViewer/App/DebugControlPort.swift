#if DEBUG
import AppKit

/// **Debug ビルドだけの制御口**(2026-10-11、「GUI 無しで確かめる口」の点検)。起動中のアプリを、画面を操作せずにスクリプトから
/// 動かし、何が出ているかを読むためのもの。Release ビルドには含まれない(ファイルごと `#if DEBUG`)。
///
/// ■ なぜ要るのか
/// 実機での検証の多くは見た目ではなく「どの窓に何が出ているか・メニューが淡色か」という状態の読み取りなのに、読む手段が
/// アクセシビリティ(AX)しか無かった。AX は名前が古い(作り直したメニュー)・値が遅れる・SwiftUI のボタンに名前が無い、の 3 つの
/// 問題があり、キー入力は最前面のアプリへ届くので送れない(.claude/skills/drive-app/references/app-control.md)。ここは既存の入口(`BookOpening.open`・`selectMode`・メニューの項目
/// そのもの)を通して動かし、状態は値で書き出す。
///
/// ■ 口の形(scripts/dev/qoo-debug-control.py が使う)
/// - 置き場所: 環境変数 `QOO_DEBUG_CONTROL_DIR`、無ければ `NSTemporaryDirectory()/qooViewer-debug-control`(サンドボックスの中では
///   コンテナの `tmp/`)。起動すると `ready.json`(pid・bundle id・版)を書く。
/// - 頼む側は `inbox/<id>.json`(`{"id", "command", "arguments"}`)を**一時ファイルから rename で**置く。アプリは処理して
///   `outbox/<id>.json`(`{"id", "ok", "result" | "error"}`)を書き、inbox のファイルを消す。
/// - 監視はフォルダの書き込みの知らせ(`DispatchSource`)。サンドボックスの中でもアプリ自身のコンテナなので許可は要らない。
/// - ファイルの読み書きはすべて FileSystem の上(メインで I/O しない約束。CLAUDE.md)。返事のファイル名は頼みのファイル名から作り、
///   頼みの中の `id` は使わない(`../` を含む id で outbox の外へ書かせない。2026-10-11 のレビュー)。
///
/// テストホストの中では始めない(テストは入口を直に叩く)。
@MainActor
final class DebugControlPort {
    private(set) static var shared: DebugControlPort?

    nonisolated let directory: URL
    /// 外のスクリプトと取り決めた置き場(窓口の `agreedFolder`)。作る・読む・書く・消すのはこの中だけ。
    private nonisolated var folder: WorkFolder { FileSystem.agreedFolder(at: directory) }
    private nonisolated var inbox: URL { directory.appendingPathComponent("inbox", isDirectory: true) }
    private let stores: AppStores
    /// 外から本を渡す経路(Finder の「開く」と同じ。AppDelegate が起動の終わりに自分を入れる)。
    weak var appDelegate: AppDelegate?
    private var inboxWatch: ItemWriteWatch?
    private var processing: Set<String> = []
    /// 読み取りの最中か・その間にまた知らせが来たか(読み取りは 1 本ずつ。2 本が同じファイルを見て、後の 1 本が消えた後の
    /// ファイルを読んで「JSON ではない」と答えていた ―― CI で実測、2026-10-11)。
    private var isScanning = false
    private var needsRescan = false

    static func startIfNeeded(stores: AppStores) {
        guard shared == nil, !RuntimeEnvironment.isRunningTests else { return }
        let directory = ProcessInfo.processInfo.environment["QOO_DEBUG_CONTROL_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("qooViewer-debug-control", isDirectory: true)
        let port = DebugControlPort(directory: directory, stores: stores)
        shared = port
        Task { [port] in
            let inbox = port.inbox, folder = port.folder
            // 頼みの受け口を窓口の 1 つの項目の見張り(`watchForWrites`)で見張る(2026-12-17 の段 4。以前は O_EVTONLY の vnode を自前で)。
            let onWrite: @MainActor () -> Void = { [weak port] in port?.scanInbox() }
            let watch = await FileSystem.run(urgency: .soon) { (access: borrowing FileAccess) -> ItemWriteWatch? in
                do {
                    try folder.createFolder("inbox", using: access)
                    try folder.createFolder("outbox", using: access)
                } catch {
                    NSLog("DebugControlPort: could not create %@: %@", directory.path, String(describing: error))
                    return nil
                }
                // 前の起動の残りは捨てる(古い頼みを今の状態で実行しない)。
                for stale in (try? folder.entryNames("inbox", using: access)) ?? [] {
                    try? folder.remove("inbox/\(stale)", using: access)
                }
                return access.watchForWrites(inbox, onWrite: onWrite)
            }
            guard let watch else { return }
            port.inboxWatch = watch
            await port.write(["pid": ProcessInfo.processInfo.processIdentifier,
                              "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
                              "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""],
                             to: "ready.json")
            NSLog("DebugControlPort: listening at %@", directory.path)
            // 聞き始める前に置かれていた頼み。
            port.scanInbox()
        }
    }

    /// 作るだけで聞き始めない(聞き始めるのは `startIfNeeded`)。テストは `perform(_:arguments:)` を直に呼ぶ。
    init(directory: URL, stores: AppStores) {
        self.directory = directory
        self.stores = stores
    }

    // MARK: - 受け取り

    private func scanInbox() {
        guard !isScanning else {
            needsRescan = true
            return
        }
        isScanning = true
        let inbox = inbox, folder = folder
        Task { @MainActor in
            // 頼みを読み、inbox から消す(読めたものだけ)。読み書きは FileSystem の上。
            let requests = await FileSystem.run { access -> [(name: String, data: Data)] in
                let files = ((try? access.list(inbox, ListOptions(includesHidden: true))) ?? []).map(\.url)
                return files.filter { $0.pathExtension == "json" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    .compactMap { file in
                        guard let data = try? access.read(file) else { return nil }
                        try? folder.remove("inbox/\(file.lastPathComponent)", using: access)
                        return (file.deletingPathExtension().lastPathComponent, data)
                    }
            }
            for request in requests where self.processing.insert(request.name).inserted {
                defer { self.processing.remove(request.name) }
                let replyName = request.name
                guard Self.isSafeReplyName(replyName) else { continue }
                let replyPath = "outbox/\(replyName).json"
                guard let content = (try? JSONSerialization.jsonObject(with: request.data)) as? [String: Any] else {
                    await self.write(["id": replyName, "ok": false, "error": "the request is not a JSON object"], to: replyPath)
                    continue
                }
                // `id` は返事の中に写すだけ(ファイル名には使わない)。
                let id = content["id"] as? String ?? replyName
                let command = content["command"] as? String ?? ""
                let arguments = content["arguments"] as? [String: Any] ?? [:]
                let reply: [String: Any]
                do {
                    reply = ["id": id, "ok": true, "result": try await self.perform(command, arguments: arguments)]
                } catch {
                    reply = ["id": id, "ok": false, "error": String(describing: error)]
                }
                await self.write(reply, to: replyPath)
            }
            self.isScanning = false
            if self.needsRescan {
                self.needsRescan = false
                self.scanInbox()
            }
        }
    }

    /// 返事のファイル名にしてよい名前(頼みのファイル名。英数字と `-` `_` `.` だけ、`.` で始まらない)。
    nonisolated static func isSafeReplyName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), name.count <= 128 else { return false }
        return name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
            && name.unicodeScalars.allSatisfy(\.isASCII)
    }

    /// 読む側が書きかけを読まないよう、一時ファイルから置き換える(FileSystem の上で。置き場の中の `relative` へ)。
    private func write(_ object: [String: Any], to relative: String) async {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        ) else { return }
        let folder = folder
        await FileSystem.run(urgency: .soon) { access in try? folder.write(data, to: relative, using: access) }
    }

    // MARK: - 頼み

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// 頼みを 1 つ実行する(テストからも呼べる)。
    func perform(_ command: String, arguments: [String: Any]) async throws -> Any {
        switch command {
        case "ping":
            return ["pid": ProcessInfo.processInfo.processIdentifier]
        case "state":
            let coordinator = stores.launchCoordinator
            let appStates = coordinator.allOpenAppStates
            let frontmost = coordinator.frontmostContentAppState()
            // 見えている窓と、本を出す窓(アプリを隠して起動したときは見えていなくても数える)。
            let windows: [[String: Any]] = NSApp.windows.filter { window in
                window.isVisible || appStates.contains { $0.hostWindow === window }
            }.map { window in
                var entry: [String: Any] = [
                    "windowNumber": window.windowNumber,
                    "isVisible": window.isVisible,
                    "title": window.title,
                    "frame": (["x": window.frame.origin.x, "y": window.frame.origin.y, "width": window.frame.width, "height": window.frame.height] as [String: Double]),
                    "isKey": window.isKeyWindow,
                    "isMain": window.isMainWindow,
                    "isSheet": window.isSheet,
                    "isMiniaturized": window.isMiniaturized,
                    "isOcclusionVisible": window.occlusionState.contains(.visible),
                    "attachedSheet": window.attachedSheet.map { $0.title } ?? NSNull(),
                    "tabbingIdentifier": window.tabbingIdentifier,
                    "tabbedWindows": window.tabbedWindows?.map(\.windowNumber) ?? [],
                    "className": NSStringFromClass(type(of: window)),
                ]
                if let appState = appStates.first(where: { $0.hostWindow === window }) {
                    let content: [String: Any]
                    do {
                        let isFrontmost = appState === frontmost
                        var entry: [String: Any] = [
                            "isFrontmost": isFrontmost,
                            "isPrivateWindow": appState.isPrivateWindow,
                            "isWaitingToOpen": appState.opening.isWaitingToOpen,
                            "isLoading": appState.opening.loadingProgress != nil,
                            "errorMessage": appState.errorMessage ?? NSNull(),
                            // 画面の下の知らせ(「本として開けません」など。実機で、開かなかった理由が出たかを読むため)。
                            "viewerNotice": appState.viewerNotice?.message ?? NSNull(),
                            "homeMode": appState.currentBook == nil ? (appState.welcomeLibrary?.mode.rawValue ?? NSNull()) : NSNull(),
                            "fileBrowserFolder": appState.fileBrowser?.currentFolder?.path ?? NSNull(),
                            // ファイルブラウザのペインが出ている(FileBrowserState.activate 済み)か。
                            "isFileBrowserPaneActive": appState.fileBrowser?.isVisible ?? false,
                            "isSidePanelRevealed": appState.edgeReveal.isShown(.sidePanel),
                            "hideToolbar": appState.hideToolbar,
                            "hideProgressBar": appState.hideProgressBar,
                            "hideSidePanel": appState.hideSidePanel,
                        ]
                        if let book = appState.currentBook {
                            entry["book"] = [
                                "id": book.id,
                                "title": book.title,
                                // 読み込んだ本のページ数(除外の前)と、ビューアが並べているページ数(ビューアが出るまでは 0)。
                                "pageCount": book.pages.count,
                                "shownPageCount": appState.currentBookPages.count,
                                "currentPageIndex": appState.currentPageIndex,
                                "partnerPageIndex": appState.currentPartnerPageIndex ?? NSNull(),
                                "isSpreadMode": appState.menu.viewer.isSpreadMode,
                                "isRightToLeft": appState.menu.viewer.isRightToLeft,
                                "scalingMode": appState.menu.viewer.scalingMode.rawValue,
                                "isSlideshowActive": appState.menu.viewer.isSlideshowActive,
                                "isLoupeActive": appState.menu.viewer.isLoupeActive,
                                "isPinchZoomed": appState.menu.viewer.isPinchZoomed,
                                "bookmarkCount": appState.currentBookmarks.count,
                                "leavesNoRecord": book.leavesNoRecord,
                                // 今この本へ書くか(書き込みの項目の淡色と同じ値 `AppState.recording(forBookID:)`。シークレットフォルダは書く瞬間の一覧で
                                // 決まる)。メニューの淡色は `menu` では今の状態を映さないことがある(.claude/skills/drive-app/references/app-control.md)ので、確かめはこの値で読む。
                                "isRecorded": appState.recording(forBookID: book.id) == .kept,
                            ] as [String: Any]
                        }
                        content = entry
                    }
                    entry["content"] = content
                }
                return entry
            }
            let preferences = stores.preferences
            return [
                "isAppActive": NSApp.isActive,
                "isAppHidden": NSApp.isHidden,
                "windows": windows,
                "contentWindowCount": appStates.count,
                "openBookIDs": ViewerViewModel.openBookIDs.sorted(),
                "hasRunningWork": RunningWorkRegistry.current?.isRunning() ?? false,
                "liveInstances": DebugLiveInstances.snapshot,
                "features": [
                    "library": preferences.libraryFeatureEnabled,
                    "fileBrowser": preferences.fileBrowserFeatureEnabled,
                    "smartLibrary": preferences.smartLibraryFeatureEnabled,
                    "fileBrowserReadOnly": preferences.fileBrowserReadOnly,
                    "fileBrowserShowsNetwork": preferences.fileBrowserShowsNetwork,
                ],
                // ツリーの「ネットワーク」に並んでいるサーバ(探していなければ空)。
                "networkServers": stores.networkServers.servers,
                // ツリーのどれかが「ネットワーク」を探させているか(画面に出ているツリーが 1 つでもあれば true)。
                "isBrowsingNetwork": stores.networkServers.isBrowsing,
            ] as [String: Any]
        case "menu":
            return DebugStateDump.menuTree(NSApp.mainMenu)
        case "open":
            // 本を開く。`via: "finder"` は Finder から渡したのと同じ経路(環境設定の「Finder から」の開き方に従う)、
            // `via: "windowNumber"` は `windowNumber` の窓で開く。既定はいちばん前の
            // 窓のうち、焦点の外から開くときの相手(`frontmostContentAppStateForUnfocusedOpen`)で開く。
            guard let path = arguments["path"] as? String else { throw Failure("missing path") }
            let url = await FileSystem.run(urgency: .soon) { access in access.fileURL(path: path) }
            switch arguments["via"] as? String ?? "window" {
            case "finder":
                guard let delegate = appDelegate else { throw Failure("the app delegate is not ready") }
                delegate.application(NSApp, open: [url])
            case "windowNumber":
                // 窓を名指しで(実機の検証で、シークレットの窓にだけ本を開くため)。
                guard let number = arguments["windowNumber"] as? Int,
                      let state = stores.launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow?.windowNumber == number })
                else { throw Failure("no content window \(arguments["windowNumber"] ?? "nil")") }
                state.opening.open(url: url)
            default:
                // 外からの頼みなので、メニューが焦点の外から開くときと同じ相手(シークレットかどうかを新しい窓と揃える。.claude/rules/opening-books-and-home-transfer.md)。
                guard let state = stores.launchCoordinator.frontmostContentAppStateForUnfocusedOpen() else {
                    throw Failure("no content window")
                }
                state.opening.open(url: url)
            }
            return ["path": url.path]
        case "closeBook":
            // `windowNumber` があればその窓(実機で、シークレットの窓の本だけを閉じるため)。
            try appState(arguments).opening.closeBook()
            return [:] as [String: Any]
        case "perform":
            guard let raw = arguments["action"] as? String, let action = ViewerAction(rawValue: raw) else {
                throw Failure("unknown viewer action: \(arguments["action"] ?? "nil")")
            }
            // `windowNumber` があればその窓(シークレットの窓の本を動かすため。2026-11-29)。
            guard let performer = try appState(arguments).viewer?.performViewerAction else { throw Failure("no viewer is shown") }
            performer(action)
            return [:] as [String: Any]
        case "jumpToPage":
            guard let index = arguments["index"] as? Int else { throw Failure("missing index") }
            guard let jump = try appState(arguments).viewer?.jumpToPageIndex else { throw Failure("no viewer is shown") }
            jump(index)
            return [:] as [String: Any]
        case "selectHomeMode":
            guard let raw = arguments["mode"] as? String, let mode = WelcomeMode(rawValue: raw) else {
                throw Failure("unknown mode: \(arguments["mode"] ?? "nil")")
            }
            // `windowNumber` があればその窓(実機で、後ろのタブ・しまった窓のホームを切り替えるため)。
            guard let library = try appState(arguments).welcomeLibrary else { throw Failure("Home is not shown") }
            library.selectMode(mode)
            return ["mode": library.mode.rawValue]
        case "setPreference":
            // 実行中に切り替えてよい設定(機能の ON/OFF と読み取り専用)。設定の画面と同じ `@Published` を書くので、購読している側
            // (AppStores.init など)まで同じ経路で届く。
            guard let key = arguments["key"] as? String, let value = arguments["value"] as? Bool else {
                throw Failure("setPreference needs key and a Bool value")
            }
            let preferences = stores.preferences
            switch key {
            case "libraryFeatureEnabled": preferences.libraryFeatureEnabled = value
            case "fileBrowserFeatureEnabled": preferences.fileBrowserFeatureEnabled = value
            case "smartLibraryFeatureEnabled": preferences.smartLibraryFeatureEnabled = value
            case "fileBrowserReadOnly": preferences.fileBrowserReadOnly = value
            case "fileBrowserShowsNetwork": preferences.fileBrowserShowsNetwork = value
            default: throw Failure("not a switchable preference: \(key)")
            }
            return [key: value]
        case "performMenuItem":
            // メニューバーの項目を押す(`path` は題の並び。例 ["File", "Close Window"]、表示言語の題でもよい)。押す前に項目を検証し、
            // 淡色なら押さずに断る(利用者が押せない項目を押した形にしない)。
            guard let path = arguments["path"] as? [String], !path.isEmpty, var menu = NSApp.mainMenu else {
                throw Failure("missing path")
            }
            // `occurrence`: 最後の項目と同じ題が 1 つのメニューにいくつも並ぶとき(見出しで分けた「画像を回転」の左のページ・右のページ。
            // 2026-11-23)、何番目(0 始まり)を押すか。省けば最初。
            let occurrence = arguments["occurrence"] as? Int ?? 0
            for (depth, title) in path.enumerated() {
                menu.update()
                let matches = menu.items.indices.filter { menu.items[$0].title == title }
                let wanted = depth == path.count - 1 ? occurrence : 0
                guard matches.indices.contains(wanted) else {
                    throw Failure("no menu item “\(title)” (#\(wanted)) in \(path.prefix(depth))")
                }
                let index = matches[wanted]
                let item = menu.items[index]
                if depth == path.count - 1 {
                    guard item.isEnabled, !item.isHidden else { throw Failure("the menu item “\(title)” is disabled") }
                    menu.performActionForItem(at: index)
                    return ["performed": path]
                }
                guard let submenu = item.submenu else { throw Failure("“\(title)” has no submenu") }
                menu = submenu
            }
            throw Failure("missing path")
        case "setSidePanel":
            // サイドパネルのモード(アプリ全体で 1 つ)と、前面の窓の「サイドパネルを隠す」(実機の検証で、全モードを順に見るため)。
            if let raw = arguments["mode"] as? String {
                guard let mode = SidePanelMode(rawValue: raw) else { throw Failure("unknown side panel mode: \(raw)") }
                stores.preferences.sidePanelMode = mode
            }
            // `windowNumber` があればその窓(シークレットの窓のサイドパネルを出すため。2026-11-29)。
            if let hidden = arguments["hidden"] as? Bool { try appState(arguments).hideSidePanel = hidden }
            return ["mode": stores.preferences.sidePanelMode.rawValue]
        case "secretFolder":
            // フォルダをシークレットフォルダに足す・外す(実機で、表示中の本のフォルダを足した瞬間の淡色を確かめるため。設定の画面は
            // ファイルの選択を開くので使わない。2026-12-16、要求 Q38)。一覧の中身(実在のフォルダの名前)は返さない。
            guard let path = arguments["path"] as? String, let add = arguments["add"] as? Bool else {
                throw Failure("secretFolder needs path and a Bool add")
            }
            if add { stores.secretFolderStore.add(paths: [path]) } else { stores.secretFolderStore.remove(path) }
            return ["listed": stores.secretFolderStore.isListed(URL(filePath: path))]
        case "newWindow":
            guard let opener = appDelegate?.openNewWindowFromDock else { throw Failure("the app delegate is not ready") }
            opener(arguments["private"] as? Bool ?? false)
            return [:] as [String: Any]
        case "focusWindow":
            // 窓を前に出してキーにする(実機の検証で、合成した入力をその窓へ届けるため)。
            let window = try window(arguments)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return ["isKey": window.isKeyWindow]
        case "mergeAllWindows":
            // 窓をすべて 1 つのタブの組へまとめる(ウインドウメニューの「すべてのウインドウを結合」。実機で、後ろのタブの振る舞いを確かめるため)。
            // `windowNumber` があればその窓の組へ(シークレットの窓どうしをまとめるため。タブの組は tabbingIdentifier ごと)。
            let number = arguments["windowNumber"] as? Int
            guard let window = NSApp.windows.first(where: { window in
                (number == nil || window.windowNumber == number)
                    && stores.launchCoordinator.allOpenAppStates.contains { $0.hostWindow === window }
            }) else { throw Failure("no content window") }
            window.mergeAllWindows(nil)
            return ["tabbedWindows": window.tabbedWindows?.map(\.windowNumber) ?? []]
        case "selectTab":
            // タブの組の中でその窓を選ぶ(アプリを前へ出さずに。実機で、後ろのタブを前のタブへ切り替えるため)。
            guard let group = try window(arguments).tabGroup
            else { throw Failure("no tabbed window \(arguments["windowNumber"] ?? "nil")") }
            group.selectedWindow = try window(arguments)
            return [:] as [String: Any]
        case "setMiniaturized":
            // 窓を Dock へしまう・戻す(実機で、しまった窓の振る舞いを確かめるため)。
            let window = try window(arguments)
            guard let value = arguments["value"] as? Bool else { throw Failure("setMiniaturized needs a Bool value") }
            if value { window.miniaturize(nil) } else { window.deminiaturize(nil) }
            return [:] as [String: Any]
        case "contextClick":
            // 窓の中の点(内容の左上を原点とする pt)を右クリックした形にして、右クリックメニューを開く(実機の検証で、メニューの中身を
            // AX で読むため。2026-10-19: プロセスを名指しした CGEvent の右クリックは窓へ届かず、HID の段から流すとポインタが動く)。
            // メニューは開いている間メインで回り続けるので、返事を先に返してから開く。閉じるのは頼む側(AX の AXCancel)。
            let window = try window(arguments)
            guard let x = arguments["x"] as? Double, let y = arguments["y"] as? Double,
                  let contentHeight = window.contentView?.bounds.height
            else { throw Failure("contextClick needs x and y") }
            let location = NSPoint(x: x, y: contentHeight - y)
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { throw Failure("could not make the event") }
            DispatchQueue.main.async { [weak window] in window?.sendEvent(event) }
            return ["windowNumber": window.windowNumber]
        case "fileBrowserTransfer":
            // 前面の窓のファイルブラウザで、項目をコピー・移動する(ペースト・ドロップと同じ `FileBrowserOperations.transfer`)。
            // 実機で衝突・名前が長すぎるなどの問い合わせの行を出して、Finder の画像と並べて撮るため(2026-10-24)。
            guard let paths = arguments["paths"] as? [String], let destination = arguments["to"] as? String else {
                throw Failure("fileBrowserTransfer needs paths and to")
            }
            guard let browser = try frontmost().fileBrowser else { throw Failure("the file browser is not shown") }
            browser.operations.transfer(
                paths.map { URL(filePath: $0) }, to: URL(filePath: destination, directoryHint: .isDirectory),
                isMove: arguments["move"] as? Bool ?? false
            )
            return [:] as [String: Any]
        case "fileBrowserRename":
            // 前面の窓のファイルブラウザで、インラインの名前の変更を確定したのと同じ入口を呼ぶ(Finder と同じ確認 ―― ドット・拡張子・
            // 同じ名前 ―― を実機で出して撮るため。2026-10-24)。
            guard let path = arguments["path"] as? String, let name = arguments["name"] as? String else {
                throw Failure("fileBrowserRename needs path and name")
            }
            guard let browser = try frontmost().fileBrowser else { throw Failure("the file browser is not shown") }
            let entry = await fileBrowserEntries([path])[0]
            browser.operations.rename(entry, to: name)
            return [:] as [String: Any]
        case "fileBrowserDelete":
            // ゴミ箱に入れる・すぐに削除(Finder と同じ確認を実機で出して撮るため。2026-10-24)。
            guard let paths = arguments["paths"] as? [String] else { throw Failure("fileBrowserDelete needs paths") }
            guard let browser = try frontmost().fileBrowser else { throw Failure("the file browser is not shown") }
            let entries = await fileBrowserEntries(paths)
            if arguments["immediately"] as? Bool ?? false {
                browser.operations.deleteImmediately(entries)
            } else {
                browser.operations.moveToTrash(entries)
            }
            return [:] as [String: Any]
        case "fileBrowserNavigate":
            // 窓のファイルブラウザで、そのフォルダへ移る(実機で右クリックの「開く」系を確かめるため。2026-10-24)。
            guard let path = arguments["path"] as? String else { throw Failure("fileBrowserNavigate needs path") }
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            browser.navigate(to: URL(filePath: path, directoryHint: .isDirectory))
            return [:] as [String: Any]
        case "resizeWindow":
            // 窓の大きさを変える(左上を保つ)。実機で、離れた後に表示領域が変わってから戻る・進むときの見せ方を確かめるため(2026-11-29)。
            let window = try window(arguments)
            var frame = window.frame
            let top = frame.maxY
            if let width = arguments["width"] as? Double { frame.size.width = CGFloat(width) }
            if let height = arguments["height"] as? Double { frame.size.height = CGFloat(height) }
            frame.origin.y = top - frame.size.height
            window.setFrame(frame, display: true)
            return ["width": window.frame.width, "height": window.frame.height]
        case "fileBrowserGo":
            // 戻る・進む・上へ(ペインの戻る/進むのボタン・移動メニューと同じ入口。実機で、戻ったときの一覧の位置を確かめるため。2026-11-29)。
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            switch arguments["direction"] as? String {
            case "back": browser.goBack()
            case "forward": browser.goForward()
            case "up": browser.goUp()
            default: throw Failure("fileBrowserGo needs direction: back / forward / up")
            }
            return [:] as [String: Any]
        case "fileBrowserViewMode":
            // 表示形式(⌘1 / ⌘2 と同じ値)。
            guard let raw = arguments["mode"] as? String, let mode = FileBrowserViewMode(rawValue: raw) else {
                throw Failure("fileBrowserViewMode needs mode: list / icons")
            }
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            browser.viewMode = mode
            return [:] as [String: Any]
        case "fileBrowserArrangement":
            // 一覧の並び(並べ替えの基準・向き・隠しファイル・アイコンの大きさ・ツリーの幅)。どれも省けば変えない。今の値を返す
            // (実機で、離れた後に並びを変えたら戻る/進むが位置を使わないことを確かめるため。2026-11-29)。
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            if let raw = arguments["sortKey"] as? String {
                guard let key = FolderBrowserSortKey(rawValue: raw) else { throw Failure("unknown sortKey: \(raw)") }
                browser.sortKey = key
            }
            if let raw = arguments["sortDirection"] as? String {
                guard let direction = FolderBrowserSortDirection(rawValue: raw) else { throw Failure("unknown sortDirection: \(raw)") }
                browser.sortDirection = direction
            }
            if let value = arguments["showsHiddenFiles"] as? Bool { browser.showsHiddenFiles = value }
            if let value = arguments["iconSize"] as? Double { browser.iconSize = CGFloat(value) }
            return [
                "sortKey": browser.sortKey.rawValue, "sortDirection": browser.sortDirection.rawValue,
                "showsHiddenFiles": browser.showsHiddenFiles, "iconSize": browser.iconSize,
            ] as [String: Any]
        case "probeAction":
            // 一覧の中の操作(DebugScrollProbes.registerAction。`sidePanelPages.click` {value: 行} / `bookContents.click` {value: 行} /
            // `sidePanelFolder.openFromList` {value: パス})。
            guard let name = arguments["name"] as? String else { throw Failure("probeAction needs name") }
            guard DebugScrollProbes.perform(name, arguments["value"]) else { throw Failure("no probe action \(name)") }
            return [:] as [String: Any]
        case "setPageLayout":
            // ビューアの本のページのレイアウト(`excluded` など。`clear` で消す)。今のページ以外も指せる(実機で、今のページを動かさずに一覧の
            // 中身を変えるため。2026-11-29)。シークレットウインドウ・記録しない本では効かない(書き込まない)。
            guard let index = arguments["index"] as? Int, let raw = arguments["state"] as? String else {
                throw Failure("setPageLayout needs index and state")
            }
            // 保存データへ直に書く(ビューアの経路はそのページへ移るので、今のページを動かさずに一覧の中身だけを変えられない)。ビューアは
            // 保存データの変化の知らせで並びを読み直す。
            let state = try appState(arguments)
            guard let book = state.currentBook, book.pages.indices.contains(index) else {
                throw Failure("no book with page \(index)")
            }
            let recording = state.recording(forBookID: book.id)
            guard recording == .kept else { throw Failure("no recordable book with page \(index)") }
            let pageKey = book.pages[index].sortKey
            if let layout = PageLayoutState(rawValue: raw) {
                stores.layoutStore.setPageLayoutStates(
                    for: book, [pageKey: layout], allPageKeys: book.pages.map(\.sortKey), recording: recording)
            } else {
                stores.layoutStore.clearPageLayoutStates(for: book, pageKeys: [pageKey])
            }
            return [:] as [String: Any]
        case "scrollProbe":
            // 一覧の見え方(DebugScrollProbes)。出ていなければ nil。
            guard let name = arguments["name"] as? String else { throw Failure("scrollProbe needs name") }
            return DebugScrollProbes.read(name) ?? NSNull()
        case "fileBrowserFocus":
            // 焦点をツリー / 右の一覧へ(Tab / ⇧Tab と同じ入口。ツリーへ移ると今のフォルダの行を見せる)。
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            browser.requestFocus(arguments["pane"] as? String == "tree" ? .tree : .content)
            return [:] as [String: Any]
        case "metadataReveal":
            // 「メタデータの編集」ウインドウに、その本の行を選んで見せるよう頼む(編集メニューの「メタデータの編集…」の頼みと同じ。
            // 窓が開いていれば token の変化で届く)。
            guard let bookID = arguments["bookID"] as? String else { throw Failure("metadataReveal needs bookID") }
            MetadataEditorReveal.shared.request(bookID: bookID)
            return [:] as [String: Any]
        case "sidePanelFolder", "bookContents", "smartLibraryGrid":
            // サイドパネルの上段(フォルダブラウザ)・下段(本の中身ブラウザ)・スマートライブラリのグリッドの移動と、一覧の寸法
            // (戻る/進む/上へ・束から出たときの位置の検証。2026-11-29)。
            // `sidePanelFolder` / `bookContents` / `smartLibraryGrid` の中身。`action`(back / forward / up / into)・`path`(上段の into)・
            // `index`(下段の into: 一覧の何行目へ踏み込むか)・`grouping` / `openGroup` / `exitGroup`(グリッド)・`scrollToY` を受け、
            // 動かした後の状態を返す(寸法は次の実測で更新されるので、動かした直後の値は古いことがある ―― 読む側が待って読み直す)。
            let app = try appState(arguments)
            let action = arguments["action"] as? String
            switch command {
            case "sidePanelFolder":
                guard let browser = app.debugSidePanelBrowser else { throw Failure("no side panel folder browser") }
                switch action {
                case "back": browser.goBack()
                case "forward": browser.goForward()
                case "up": browser.goUp()
                case "into":
                    guard let path = arguments["path"] as? String else { throw Failure("into needs path") }
                    browser.navigate(into: URL(filePath: path, directoryHint: .isDirectory))
                case "reload":
                    browser.reload()
                case nil: break
                default: throw Failure("unknown action: \(action ?? "")")
                }
                let tracker = browser.listScrollReporter as? PanelListScrollTracker
                if let y = arguments["scrollToY"] as? Double { tracker?.debugScroll(toY: CGFloat(y)) }
                let entries = browser.entries
                let highlighted = browser.highlightedURL.flatMap { url in entries.firstIndex { PlaceKey($0.url) == PlaceKey(url) } }
                let bookRow = browser.currentBookRowURL.flatMap { url in entries.firstIndex { PlaceKey($0.url) == PlaceKey(url) } }
                return [
                    "directory": browser.currentDirectory?.path ?? NSNull(), "isListingStale": browser.isListingStale,
                    "entryCount": entries.count, "highlighted": highlighted ?? NSNull(), "bookRow": bookRow ?? NSNull(),
                    "placement": "\(browser.highlightPlacement)", "hasPendingArrival": browser.hasPendingArrival,
                    "geometry": tracker?.debugGeometry(highlightedRows: highlighted.map { [$0] } ?? []) ?? NSNull(),
                ] as [String: Any]
            case "bookContents":
                guard let contents = app.debugBookContentsBrowser else { throw Failure("no book contents browser") }
                switch action {
                case "back": contents.goBack()
                case "forward": contents.goForward()
                case "up": contents.goUp()
                case "into":
                    guard let index = arguments["index"] as? Int, contents.entries.indices.contains(index) else {
                        throw Failure("into needs a valid index")
                    }
                    contents.navigate(contents.entries[index])
                case nil: break
                default: throw Failure("unknown action: \(action ?? "")")
                }
                let tracker = contents.listScrollReporter as? PanelListScrollTracker
                if let y = arguments["scrollToY"] as? Double { tracker?.debugScroll(toY: CGFloat(y)) }
                let entries = contents.entries
                let highlighted = entries.indices.filter { contents.highlightedMatchKeys.contains(entries[$0].matchKey) }
                return [
                    "locationName": contents.currentLocationName ?? NSNull(), "canGoBack": contents.canGoBack,
                    "entryCount": entries.count, "highlighted": highlighted,
                    "geometry": tracker?.debugGeometry(highlightedRows: highlighted) ?? NSNull(),
                ] as [String: Any]
            default:
                guard let smart = app.smartLibrary else { throw Failure("no smart library") }
                if let raw = arguments["grouping"] as? String {
                    guard let grouping = SmartGrouping(rawValue: raw) else { throw Failure("unknown grouping: \(raw)") }
                    smart.grouping = grouping
                }
                if let raw = arguments["viewMode"] as? String {
                    guard let mode = SmartLibraryViewMode(rawValue: raw) else { throw Failure("unknown viewMode: \(raw)") }
                    smart.viewMode = mode
                }
                // `shelf`: スマートシェルフの何番目か(-1 は「すべての本」)。
                if let index = arguments["shelf"] as? Int {
                    let shelves = stores.smartLibraryStore.shelves
                    guard index < shelves.count else { throw Failure("no shelf #\(index)") }
                    smart.selectedShelfID = index < 0 ? nil : shelves[index].id
                }
                if let id = arguments["click"] as? String { smart.click(id, .plain) }
                if let name = arguments["openGroup"] as? String { smart.openedGroup = name }
                if arguments["exitGroup"] as? Bool == true { smart.openedGroup = nil }
                let tracker = smart.scrollMemory.debugGridTracker
                if let y = arguments["scrollToY"] as? Double { tracker?.debugScroll(toY: CGFloat(y)) }
                let items = smart.gridItems
                let selected = items.indices.filter { smart.selection.contains(items[$0].id) }
                let columns = max(tracker?.columns ?? 1, 1)
                let itemIDs = items.map(\.id)
                let groupNames: [String] = items.compactMap { item in
                    if case .group(_, let name, _) = item { return name }
                    return nil
                }
                return [
                    "openedGroup": smart.openedGroup ?? NSNull(), "itemCount": items.count, "groupNames": groupNames,
                    "itemIDs": itemIDs, "viewMode": smart.viewMode.rawValue,
                    "selected": selected, "columns": columns,
                    "geometry": tracker?.debugGeometry(highlightedRows: selected.map { $0 / columns }) ?? NSNull(),
                ] as [String: Any]
            }
        case "fileBrowserListGeometry":
            // 右の一覧(リスト・アイコン)のスクロール位置と、縦に見えきっている項目の範囲・選んでいる項目の位置(2026-11-29)。
            // `scrollToY` があれば先にその位置へ動かす(利用者がスクロールしたのと同じく、クリップビューを動かす)。
            // `fileBrowserListGeometry` の中身。窓の中の出ている一覧(FileBrowserTableView / FileBrowserCollectionView)を探して測る。
            let state = try appState(arguments)
            guard let window = state.hostWindow, let content = window.contentView else { throw Failure("no host window") }
            func find(_ view: NSView) -> NSView? {
                if (view is FileBrowserTableView || view is FileBrowserCollectionView), !view.isHiddenOrHasHiddenAncestor { return view }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            guard let list = find(content), let scroll = list.enclosingScrollView else { throw Failure("no file browser list on screen") }
            let clip = scroll.contentView
            if let y = arguments["scrollToY"] as? Double {
                scroll.scrollConstrained(toY: y)
                list.layoutSubtreeIfNeeded()
            }
            let insets = clip.contentInsets
            let visibleTop = clip.bounds.minY + insets.top
            let visibleBottom = clip.bounds.maxY - insets.bottom
            var frames: [NSRect] = []
            var selected: [Int] = []
            var mode = "list"
            if let table = list as? NSTableView {
                frames = (0..<table.numberOfRows).map { table.rect(ofRow: $0) }
                selected = Array(table.selectedRowIndexes)
            } else if let collection = list as? NSCollectionView {
                mode = "icons"
                let count = collection.numberOfItems(inSection: 0)
                frames = (0..<count).map { collection.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame ?? .zero }
                selected = collection.selectionIndexPaths.map(\.item).sorted()
            }
            let fullyVisible = frames.indices.filter { frames[$0].minY >= visibleTop - 0.5 && frames[$0].maxY <= visibleBottom + 0.5 }
            // 選んだ項目の中心が、見える範囲の縦のどこにあるか(0 = 上端、1 = 下端)。
            let selectedPositions = selected.map { index -> Double in
                Double((frames[index].midY - visibleTop) / max(visibleBottom - visibleTop, 1))
            }
            return [
                "mode": mode,
                "alpha": scroll.alphaValue,
                "originY": clip.bounds.origin.y,
                "visibleHeight": visibleBottom - visibleTop,
                "visibleWidth": clip.bounds.width,
                "itemCount": frames.count,
                "firstFullyVisible": fullyVisible.first ?? NSNull(),
                "lastFullyVisible": fullyVisible.last ?? NSNull(),
                "selected": selected,
                "selectedPositions": selectedPositions,
            ] as [String: Any]
        case "fileBrowserSelect":
            // 一覧の選択(メニューバーの「ファイル」の項目が相手にするもの)。
            guard let paths = arguments["paths"] as? [String] else { throw Failure("fileBrowserSelect needs paths") }
            guard let browser = try appState(arguments).fileBrowser else { throw Failure("the file browser is not shown") }
            browser.selection = Set(paths.map { FileBrowserState.id(for: URL(filePath: $0)) })
            return ["selected": browser.selectedEntries.map(\.url.path)]
        case "fileBrowserOpen":
            // ダブルクリック / Return と同じ入口(FileBrowserActions.open)。
            guard let paths = arguments["paths"] as? [String] else { throw Failure("fileBrowserOpen needs paths") }
            let actions = try fileBrowserActions(arguments)
            actions.open(await fileBrowserEntries(paths))
            return [:] as [String: Any]
        case "fileBrowserContextMenu":
            // 右クリックメニューを、AppKit の一覧が組むのと同じ部品(FileBrowserMenuBuilder)で組んで中身を返す(⌥ で入れ替わる項目も)。
            let (context, actions) = try await fileBrowserMenuContext(arguments)
            let menu = NSMenu()
            FileBrowserMenuBuilder.rebuild(menu, for: context, actions: actions, locale: stores.preferences.effectiveLocale)
            return DebugStateDump.menuTree(menu)
        case "fileBrowserMenuCommand":
            // 右クリックメニューの項目を選んだのと同じ(淡色なら断る)。開く系だけ(実機の検証で使うもの)。
            guard let name = arguments["command"] as? String, let command = Self.openMenuCommands[name] else {
                throw Failure("unknown command: \(arguments["command"] ?? "nil")")
            }
            let (context, actions) = try await fileBrowserMenuContext(arguments)
            guard command.isEnabled(in: context, actions: actions) else { throw Failure("“\(name)” is disabled") }
            command.perform(in: context, actions: actions)
            return [:] as [String: Any]
        case "setFileBrowserOpenActions":
            // 環境設定「画像フォルダを開くとき」「画像ファイルを開くとき」(実機で両方の値を確かめるため)。
            if let raw = arguments["imageFolder"] as? String {
                guard let value = FileBrowserImageFolderOpenAction(rawValue: raw) else { throw Failure("unknown value: \(raw)") }
                stores.preferences.fileBrowserImageFolderOpenAction = value
            }
            if let raw = arguments["imageFile"] as? String {
                guard let value = FileBrowserImageFileOpenAction(rawValue: raw) else { throw Failure("unknown value: \(raw)") }
                stores.preferences.fileBrowserImageFileOpenAction = value
            }
            return ["imageFolder": stores.preferences.fileBrowserImageFolderOpenAction.rawValue,
                    "imageFile": stores.preferences.fileBrowserImageFileOpenAction.rawValue]
        case "showGoToFolder":
            guard let browser = try frontmost().fileBrowser else { throw Failure("the file browser is not shown") }
            browser.isShowingGoToFolder = true
            return [:] as [String: Any]
        case "promptRows":
            // 出ている問い合わせ・報告の行の数(Finder と同じ形の操作ウインドウ ―― FileOperationPromptCenter)。
            return ["count": FileOperationPromptCenter.shared.pendingCount]
        case "rememberExportFolder":
            // 本の書き出しの「決まったフォルダ」を、パネルを通さずに覚えさせる(実機で書き出しの上書きの行を出すため。2026-10-24)。
            // ブックマークはアプリ自身が作る(外で作ったセキュリティスコープ付きのブックマークは、このアプリでは解けない)。
            guard let raw = arguments["format"] as? String, let format = BookExportFormat(rawValue: raw),
                  let path = arguments["path"] as? String
            else { throw Failure("rememberExportFolder needs format and path") }
            await format.fixedFolder.remember(
                PanelPlace(chosen: URL(filePath: path, directoryHint: .isDirectory)), records: stores.metadataStore.records)
            return ["path": format.fixedFolder.lastFolderPath() ?? ""]
        case "makeGrantBookmark":
            // フォルダの許可のブックマーク(セキュリティスコープ付き)をアプリ自身に作らせ、base64 で返す(実機で「許可が 1 つだけ」の状態を
            // 作って、取り消せない移動・アクセスの許可の知らせを出すため。2026-10-24)。書き込むのは頼む側(defaults)。
            guard let path = arguments["path"] as? String else { throw Failure("makeGrantBookmark needs path") }
            let url = URL(filePath: path, directoryHint: .isDirectory)
            let data = try await FileSystem.run { access in try access.bookmark(for: url, use: .reopenLater) }
            return ["base64": data.base64EncodedString()]
        case "createCollection":
            // 合成名のライブラリとコレクションを作る(実機で削除の確認・見つからない本の片付けを出すため。2026-10-24)。
            guard let libraryName = arguments["library"] as? String, let name = arguments["name"] as? String,
                  let paths = arguments["paths"] as? [String]
            else { throw Failure("createCollection needs library, name and paths") }
            let store = stores.collectionStore
            guard let library = store.libraries.first(where: { $0.name == libraryName }) ?? store.createLibrary(name: libraryName)
            else { throw Failure("could not create the library") }
            let items = await CollectionStore.makePendingItems(for: paths.map { URL(filePath: $0) }).items
            guard let created = store.createCollection(name: name, in: library, items: items) else {
                throw Failure("could not create the collection")
            }
            // 同期フォルダ(実機で、起動直後の同期の確認の一覧を確かめるため。2026-12-17、段 3)。
            if let syncFolder = arguments["syncFolder"] as? String {
                let folder = await CollectionStore.AutoFolder.canonical(URL(filePath: syncFolder, directoryHint: .isDirectory))
                store.setAutoFolder(folder, for: created)
                store.setAutoFolderSyncs(true, for: created)
            }
            return ["items": items.count]
        case "collectionSync":
            // 合成名のコレクションの同期の様子(確認の一覧の数)。`deleteLibrary` で、そのライブラリごと消す(実機の後片付け)。
            guard let libraryName = arguments["library"] as? String else { throw Failure("collectionSync needs library") }
            let store = stores.collectionStore
            guard let library = store.libraries.first(where: { $0.name == libraryName }) else { return ["exists": false] }
            if arguments["deleteLibrary"] as? Bool == true {
                store.delete(library)
                return ["deleted": true]
            }
            let collections = store.collections(in: library)
            return ["exists": true, "reviewCounts": collections.map { store.syncReviewItems(in: $0).count }]
        case "folderAccess":
            // フォルダの許可の様子(実機で、起動直後にローカルの許可が開くまでを確かめるため。2026-12-17、段 3)。パスは返さない。
            // `add` で許可を足し、`remove` でそのパスを開いた・記録した許可を取り消す。`path` が覆われているかも返す。
            let access = stores.folderAccess
            if let add = arguments["add"] as? String {
                _ = await access.add(url: URL(filePath: add, directoryHint: .isDirectory))
            }
            if let remove = arguments["remove"] as? String {
                for grant in access.grants where grant.path == remove { access.remove(grant) }
            }
            var result: [String: Any] = ["statuses": access.grants.map { String(describing: $0.status) }]
            if let path = arguments["path"] as? String {
                result["covered"] = access.isPathCovered(URL(filePath: path, directoryHint: .isDirectory))
                result["status"] = access.grants.first { $0.path == path }.map { String(describing: $0.status) } ?? NSNull()
            }
            return result
        case "closeWindow":
            let window = try window(arguments)
            window.performClose(nil)
            return [:] as [String: Any]
        case "nudge":
            // 何もしないイベントを流し、窓を描き直させる。SwiftUI・AppKit の後始末(閉じた本のビューの解放など)は次のイベント・
            // 次の描画まで遅れることがある(.claude/skills/investigate/references/measuring.md「閉じたウインドウのリーク」。実機ではカーソルを動かして待っていた)ので、数える前に送る。
            if let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, subtype: 0, data1: 0, data2: 0
            ) {
                NSApp.postEvent(event, atStart: false)
            }
            for window in NSApp.windows where window.isVisible {
                if let moved = NSEvent.mouseEvent(
                    with: .mouseMoved, location: NSPoint(x: 1, y: 1), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
                ) {
                    NSApp.postEvent(moved, atStart: false)
                }
                window.contentView?.needsLayout = true
                window.layoutIfNeeded()
                window.displayIfNeeded()
            }
            return [:] as [String: Any]
        case "quit":
            // 返事を書いてから終える(待っている側が時間切れにならない)。
            Task.after(.milliseconds(300)) { NSApp.terminateAfterCurrentWork() }
            return [:] as [String: Any]
        default:
            throw Failure("unknown command: \(command)")
        }
    }

    /// `windowNumber` の窓。
    private func window(_ arguments: [String: Any]) throws -> NSWindow {
        guard let number = arguments["windowNumber"] as? Int, let window = NSApp.windows.first(where: { $0.windowNumber == number })
        else { throw Failure("no window \(arguments["windowNumber"] ?? "nil")") }
        return window
    }

    /// `windowNumber` があればその窓、無ければいちばん前の窓(`frontmost`)。
    private func appState(_ arguments: [String: Any]) throws -> AppState {
        guard let number = arguments["windowNumber"] as? Int else { return try frontmost() }
        guard let state = stores.launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow?.windowNumber == number }) else {
            throw Failure("no content window \(number)")
        }
        return state
    }

    private func fileBrowserActions(_ arguments: [String: Any]) throws -> FileBrowserActions {
        guard let actions = try appState(arguments).fileBrowserActions else { throw Failure("the file browser is not shown") }
        return actions
    }

    /// 右クリックの相手(`path`。`isVolume` ならボリュームの行 ―― 「コンピュータ」・ツリーの根と同じ項目)と種類(`kind`: folder / file / tree)。
    /// パスの項目の行(項目を読むのはメインの外で)。
    private func fileBrowserEntries(_ paths: [String]) async -> [FileBrowserEntry] {
        await FileSystem.run { access in
            var kinds: [String: String] = [:]
            return paths.map { FileBrowserListing.makeEntry(URL(filePath: $0), kindCache: &kinds, access: access) }
        }
    }

    private func fileBrowserMenuContext(_ arguments: [String: Any]) async throws -> (FileBrowserMenuContext, FileBrowserActions) {
        guard let path = arguments["path"] as? String else { throw Failure("missing path") }
        let actions = try fileBrowserActions(arguments)
        let isVolume = arguments["isVolume"] as? Bool == true
        // 項目を読むのはメインの外で(段 4 まではメインで読んでいた。Debug だけの口)。
        let found = await FileSystem.run { (access: borrowing FileAccess) -> FileBrowserEntry? in
            if isVolume {
                return FileBrowserListing.volumeEntries(mountTable: FileSystem.volumes(), access: access)
                    .first(where: { PlaceKey($0.url) == PlaceKey(path: path) })
            }
            var kinds: [String: String] = [:]
            return FileBrowserListing.makeEntry(URL(filePath: path), kindCache: &kinds, access: access)
        }
        guard let entry = found else { throw Failure("no volume at \(path)") }
        let kind: FileBrowserMenuKind = switch arguments["kind"] as? String {
        case "tree": .tree
        case "file": .file
        case "folder": .folder
        default: FileBrowserMenuKind.of(entry)
        }
        var context = FileBrowserMenuContext(kind: kind, entries: [entry], folder: actions.state?.currentFolder)
        context.isTreeRoot = kind == .tree && entry.isVolume
        return (context, actions)
    }

    private static let openMenuCommands: [String: FileBrowserMenuCommand] = [
        "open": .open, "openInNewTab": .openInNewTab, "openInNewNormalWindow": .openInNewNormalWindow,
        "openInNewPrivateWindow": .openInNewPrivateWindow, "openAsBook": .openAsBook, "openAsBookInNewTab": .openAsBookInNewTab,
        "openAsBookInNewNormalWindow": .openAsBookInNewNormalWindow, "openAsBookInNewPrivateWindow": .openAsBookInNewPrivateWindow,
    ]

    /// 頼みの相手(いちばん前の、本を出す窓)。開いている本・ホームに対する操作なので、プライバシーで選び直さない(開く頼みは `open` を参照)。
    private func frontmost() throws -> AppState {
        guard let state = stores.launchCoordinator.frontmostContentAppState() else { throw Failure("no content window") }
        return state
    }
}

/// 状態の書き出し(DebugControlPort の `state` と `menu`)。値はすべて JSON にできる型。
@MainActor
enum DebugStateDump {
    /// メニューバーの木(題・淡色・隠し・キー)。各メニューを `update()` してから読む(押せるかは利用者が開いたときと同じ判定)。
    static func menuTree(_ menu: NSMenu?) -> [[String: Any]] {
        guard let menu else { return [] }
        menu.update()
        return menu.items.map { item in
            var entry: [String: Any] = [
                "title": item.title,
                "isEnabled": item.isEnabled,
                "isHidden": item.isHidden,
                "isSeparator": item.isSeparatorItem,
                "state": item.state == .on ? "on" : (item.state == .mixed ? "mixed" : "off"),
            ]
            if !item.keyEquivalent.isEmpty {
                entry["keyEquivalent"] = item.keyEquivalent
                entry["keyEquivalentModifiers"] = Int(item.keyEquivalentModifierMask.rawValue)
            }
            if item.isAlternate { entry["isAlternate"] = true }
            if let submenu = item.submenu { entry["items"] = menuTree(submenu) }
            return entry
        }
    }
}

/// 一覧が持つ、制御口の操作の中身(`DebugScrollProbes.registerAction`)。一覧が消えれば一緒に消える。
@MainActor
final class DebugActionHolder {
    var actions: [String: (Any?) -> Void] = [:]
}

/// 一覧の見え方を制御口へ答える口(実機の検証で、開いた・切り替えた直後に目印の行がどこに見えるかを測るため。2026-11-29)。
/// 一覧が名前で 1 つずつ登録し(同じ名前は後から登録したものが勝つ)、`scrollProbe` が呼ぶ。閉包は一覧の部品を弱く持つこと。
@MainActor
enum DebugScrollProbes {
    private static var providers: [String: () -> [String: Any]?] = [:]

    static func register(_ name: String, _ provider: @escaping () -> [String: Any]?) {
        providers[name] = provider
    }

    static func read(_ name: String) -> [String: Any]? {
        if name == "log" { return ["lines": logLines] }
        return providers[name]?()
    }

    /// 調べ物の一時的な記録(`scrollProbe` の名前 `log` で読む)。
    private(set) static var logLines: [String] = []
    static func log(_ line: String) {
        logLines.append(line)
        if logLines.count > 200 { logLines.removeFirst() }
    }

    /// 一覧の中の操作(行のクリックなど)を、画面と同じ処理で行う口(`probeAction`)。閉包は一覧の部品を弱く持つこと。
    /// 操作の中身は一覧が自分の `DebugActionHolder`(`@State`)に持ち、ここには持ち物を**弱く**置くだけ(閉包は一覧の状態・窓を
    /// 捕まえるので、ここで強く持つと閉じた窓が解放されなかった ―― PR #4 のレビュー。消えるときに外す形は、出し直したサイドパネルで
    /// 消える・現れるの知らせが対で届かず、外したまま登録し直されなかった)。
    private final class WeakHolder {
        weak var holder: DebugActionHolder?
        init(_ holder: DebugActionHolder) { self.holder = holder }
    }

    private static var actions: [String: WeakHolder] = [:]

    static func registerAction(_ name: String, in holder: DebugActionHolder, _ action: @escaping (Any?) -> Void) {
        holder.actions[name] = action
        actions[name] = WeakHolder(holder)
    }

    static func perform(_ name: String, _ value: Any?) -> Bool {
        guard let action = actions[name]?.holder?.actions[name] else { return false }
        action(value)
        return true
    }

    /// 一覧の見え方(上端を 0 として下へ測る): 位置・見える高さ・中身の高さと、目印(上からの top/bottom)が縦に見えきっているか・
    /// 縦位置(中心が 0 = 上端、1 = 下端)。上下の余白(リストの見出し)は見える範囲から除く。
    static func geometry(_ scrollView: NSScrollView?, target: (top: CGFloat, bottom: CGFloat)?) -> [String: Any]? {
        guard let scrollView, let document = scrollView.documentView else { return nil }
        let clip = scrollView.contentView
        let insets = clip.contentInsets
        let height = document.frame.height
        let bounds = clip.bounds
        let visibleTop = (document.isFlipped ? bounds.minY : height - bounds.maxY) + insets.top
        let visibleHeight = bounds.height - insets.top - insets.bottom
        var result: [String: Any] = [
            "offsetTop": visibleTop, "visibleHeight": visibleHeight, "documentHeight": height,
            "alpha": scrollView.alphaValue,
        ]
        if let target {
            result["targetFullyVisible"] = target.top >= visibleTop - 0.5 && target.bottom <= visibleTop + visibleHeight + 0.5
            result["targetPosition"] = Double(((target.top + target.bottom) / 2 - visibleTop) / max(visibleHeight, 1))
        }
        return result
    }

    /// 表・アウトラインの選んでいる行の見え方(`geometry` に行の番号と行数を足したもの)。
    static func selectedRowGeometry(_ table: NSTableView?) -> [String: Any]? {
        guard let table, table.window != nil, let scroll = table.enclosingScrollView else { return nil }
        let row = table.selectedRow
        // 文書の座標の矩形を、上からの (top, bottom) へ。
        var target: (top: CGFloat, bottom: CGFloat)?
        if row >= 0, let document = scroll.documentView {
            let rect = table.rect(ofRow: row)
            let height = document.frame.height
            target = document.isFlipped ? (rect.minY, rect.maxY) : (height - rect.maxY, height - rect.minY)
        }
        var result = geometry(scroll, target: target) ?? [:]
        result["selectedRow"] = row
        result["rowCount"] = table.numberOfRows
        return result
    }
}
#endif
