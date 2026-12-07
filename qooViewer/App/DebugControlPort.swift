#if DEBUG
import AppKit

/// **Debug ビルドだけの制御口**(2026-10-11、「GUI 無しで確かめる口」の点検)。起動中のアプリを、画面を操作せずにスクリプトから
/// 動かし、何が出ているかを読むためのもの。Release ビルドには含まれない(ファイルごと `#if DEBUG`)。
///
/// ■ なぜ要るのか
/// 実機での検証の多くは見た目ではなく「どの窓に何が出ているか・メニューが淡色か」という状態の読み取りなのに、読む手段が
/// アクセシビリティ(AX)しか無かった。AX は名前が古い(作り直したメニュー)・値が遅れる・SwiftUI のボタンに名前が無い、の 3 つの
/// 問題があり、キー入力は最前面のアプリへ届くので送れない(docs/12)。ここは既存の入口(`AppState.open`・`selectMode`・メニューの項目
/// そのもの)を通して動かし、状態は値で書き出す。
///
/// ■ 口の形(scripts/dev/qoo-debug-control.py が使う)
/// - 置き場所: 環境変数 `QOO_DEBUG_CONTROL_DIR`、無ければ `NSTemporaryDirectory()/qooViewer-debug-control`(サンドボックスの中では
///   コンテナの `tmp/`)。起動すると `ready.json`(pid・bundle id・版)を書く。
/// - 頼む側は `inbox/<id>.json`(`{"id", "command", "arguments"}`)を**一時ファイルから rename で**置く。アプリは処理して
///   `outbox/<id>.json`(`{"id", "ok", "result" | "error"}`)を書き、inbox のファイルを消す。
/// - 監視はフォルダの書き込みの知らせ(`DispatchSource`)。サンドボックスの中でもアプリ自身のコンテナなので許可は要らない。
/// - ファイルの読み書きはすべて FileIO の上(メインで I/O しない約束。CLAUDE.md)。返事のファイル名は頼みのファイル名から作り、
///   頼みの中の `id` は使わない(`../` を含む id で outbox の外へ書かせない。2026-10-11 のレビュー)。
///
/// テストホストの中では始めない(テストは入口を直に叩く)。
@MainActor
final class DebugControlPort {
    private(set) static var shared: DebugControlPort?

    nonisolated let directory: URL
    private nonisolated var inbox: URL { directory.appendingPathComponent("inbox", isDirectory: true) }
    private nonisolated var outbox: URL { directory.appendingPathComponent("outbox", isDirectory: true) }
    private let stores: AppStores
    /// 外から本を渡す経路(Finder の「開く」と同じ。AppDelegate が起動の終わりに自分を入れる)。
    weak var appDelegate: AppDelegate?
    private var source: DispatchSourceFileSystemObject?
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
        Task { await port.start() }
    }

    /// 作るだけで聞き始めない(`start` しない)。テストは `perform(_:arguments:)` を直に呼ぶ。
    init(directory: URL, stores: AppStores) {
        self.directory = directory
        self.stores = stores
    }

    private func start() async {
        let inbox = inbox, outbox = outbox, directory = directory
        let descriptor = await FileIO.perform(qos: .utility) { () -> Int32 in
            let manager = FileManager.default
            do {
                try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
                try manager.createDirectory(at: outbox, withIntermediateDirectories: true)
            } catch {
                NSLog("DebugControlPort: could not create %@: %@", directory.path, String(describing: error))
                return -1
            }
            // 前の起動の残りは捨てる(古い頼みを今の状態で実行しない)。
            for stale in (try? manager.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? [] {
                try? manager.removeItem(at: stale)
            }
            return Darwin.open(inbox.path, O_EVTONLY)
        }
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scanInbox() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        self.source = source
        await Self.write(["pid": ProcessInfo.processInfo.processIdentifier,
                          "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
                          "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""],
                         to: directory.appendingPathComponent("ready.json"))
        NSLog("DebugControlPort: listening at %@", directory.path)
        // 聞き始める前に置かれていた頼み。
        scanInbox()
    }

    // MARK: - 受け取り

    private func scanInbox() {
        guard !isScanning else {
            needsRescan = true
            return
        }
        isScanning = true
        let inbox = inbox
        Task { @MainActor in
            // 頼みを読み、inbox から消す(読めたものだけ)。読み書きは FileIO の上。
            let requests = await FileIO.perform(qos: .userInitiated) { () -> [(name: String, data: Data)] in
                let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
                return files.filter { $0.pathExtension == "json" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    .compactMap { file in
                        guard let data = try? Data(contentsOf: file) else { return nil }
                        try? FileManager.default.removeItem(at: file)
                        return (file.deletingPathExtension().lastPathComponent, data)
                    }
            }
            for request in requests where self.processing.insert(request.name).inserted {
                await self.handle(data: request.data, replyName: request.name)
                self.processing.remove(request.name)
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

    private func handle(data: Data?, replyName: String) async {
        guard Self.isSafeReplyName(replyName) else { return }
        let replyURL = outbox.appendingPathComponent("\(replyName).json")
        guard let data, let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            await Self.write(["id": replyName, "ok": false, "error": "the request is not a JSON object"], to: replyURL)
            return
        }
        // `id` は返事の中に写すだけ(ファイル名には使わない)。
        let id = request["id"] as? String ?? replyName
        let command = request["command"] as? String ?? ""
        let arguments = request["arguments"] as? [String: Any] ?? [:]
        let reply: [String: Any]
        do {
            reply = ["id": id, "ok": true, "result": try await perform(command, arguments: arguments)]
        } catch {
            reply = ["id": id, "ok": false, "error": String(describing: error)]
        }
        await Self.write(reply, to: replyURL)
    }

    /// 読む側が書きかけを読まないよう、一時ファイルから置き換える(FileIO の上で)。
    private static func write(_ object: [String: Any], to url: URL) async {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        ) else { return }
        await FileIO.perform(qos: .utility) { try? data.write(to: url, options: .atomic) }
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
            return DebugStateDump.state(stores: stores)
        case "menu":
            return DebugStateDump.menuTree(NSApp.mainMenu)
        case "open":
            return try open(arguments)
        case "closeBook":
            // `windowNumber` があればその窓(実機で、シークレットの窓の本だけを閉じるため)。
            try appState(arguments).closeBook()
            return [:] as [String: Any]
        case "perform":
            guard let raw = arguments["action"] as? String, let action = ViewerAction(rawValue: raw) else {
                throw Failure("unknown viewer action: \(arguments["action"] ?? "nil")")
            }
            // `windowNumber` があればその窓(シークレットの窓の本を動かすため。2026-11-29)。
            guard let performer = try appState(arguments).performViewerAction else { throw Failure("no viewer is shown") }
            performer(action)
            return [:] as [String: Any]
        case "jumpToPage":
            guard let index = arguments["index"] as? Int else { throw Failure("missing index") }
            guard let jump = try appState(arguments).jumpToPageIndex else { throw Failure("no viewer is shown") }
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
            return try setPreference(arguments)
        case "performMenuItem":
            return try performMenuItem(arguments)
        case "setSidePanel":
            // サイドパネルのモード(アプリ全体で 1 つ)と、前面の窓の「サイドパネルを隠す」(実機の検証で、全モードを順に見るため)。
            if let raw = arguments["mode"] as? String {
                guard let mode = SidePanelMode(rawValue: raw) else { throw Failure("unknown side panel mode: \(raw)") }
                stores.preferences.sidePanelMode = mode
            }
            // `windowNumber` があればその窓(シークレットの窓のサイドパネルを出すため。2026-11-29)。
            if let hidden = arguments["hidden"] as? Bool { try appState(arguments).hideSidePanel = hidden }
            return ["mode": stores.preferences.sidePanelMode.rawValue]
        case "newWindow":
            guard let opener = appDelegate?.openNewWindowFromDock else { throw Failure("the app delegate is not ready") }
            opener(arguments["private"] as? Bool ?? false)
            return [:] as [String: Any]
        case "focusWindow":
            // 窓を前に出してキーにする(実機の検証で、合成した入力をその窓へ届けるため)。
            guard let number = arguments["windowNumber"] as? Int,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number })
            else { throw Failure("no window \(arguments["windowNumber"] ?? "nil")") }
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
            guard let number = arguments["windowNumber"] as? Int,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number }), let group = window.tabGroup
            else { throw Failure("no tabbed window \(arguments["windowNumber"] ?? "nil")") }
            group.selectedWindow = window
            return [:] as [String: Any]
        case "setMiniaturized":
            // 窓を Dock へしまう・戻す(実機で、しまった窓の振る舞いを確かめるため)。
            guard let number = arguments["windowNumber"] as? Int, let value = arguments["value"] as? Bool,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number })
            else { throw Failure("setMiniaturized needs windowNumber and a Bool value") }
            if value { window.miniaturize(nil) } else { window.deminiaturize(nil) }
            return [:] as [String: Any]
        case "contextClick":
            // 窓の中の点(内容の左上を原点とする pt)を右クリックした形にして、右クリックメニューを開く(実機の検証で、メニューの中身を
            // AX で読むため。2026-10-19: プロセスを名指しした CGEvent の右クリックは窓へ届かず、HID の段から流すとポインタが動く)。
            // メニューは開いている間メインで回り続けるので、返事を先に返してから開く。閉じるのは頼む側(AX の AXCancel)。
            guard let number = arguments["windowNumber"] as? Int,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number }),
                  let x = arguments["x"] as? Double, let y = arguments["y"] as? Double,
                  let contentHeight = window.contentView?.bounds.height
            else { throw Failure("contextClick needs windowNumber, x and y") }
            let location = NSPoint(x: x, y: contentHeight - y)
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { throw Failure("could not make the event") }
            DispatchQueue.main.async { [weak window] in window?.sendEvent(event) }
            return ["windowNumber": number]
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
            var kinds: [String: String] = [:]
            let entry = FileBrowserListing.makeEntry(URL(filePath: path), kindCache: &kinds)
            browser.operations.rename(entry, to: name)
            return [:] as [String: Any]
        case "fileBrowserDelete":
            // ゴミ箱に入れる・すぐに削除(Finder と同じ確認を実機で出して撮るため。2026-10-24)。
            guard let paths = arguments["paths"] as? [String] else { throw Failure("fileBrowserDelete needs paths") }
            guard let browser = try frontmost().fileBrowser else { throw Failure("the file browser is not shown") }
            var kinds: [String: String] = [:]
            let entries = paths.map { FileBrowserListing.makeEntry(URL(filePath: $0), kindCache: &kinds) }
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
            guard let number = arguments["windowNumber"] as? Int,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number })
            else { throw Failure("no window \(arguments["windowNumber"] ?? "nil")") }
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
            guard let book = state.currentBook, !state.isPrivateWindow, !book.leavesNoRecord, book.pages.indices.contains(index) else {
                throw Failure("no recordable book with page \(index)")
            }
            stores.layoutStore.setPageLayoutState(
                for: book, pageKey: book.pages[index].sortKey, state: raw == "clear" ? nil : PageLayoutState(rawValue: raw)
            )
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
        case "addBookmark":
            // 本にブックマークを 1 つ足す(実機で「ブックマーク・レイアウトの編集」の一覧に合成の本を出すため。2026-12-07、網羅表 B8)。
            guard let bookID = arguments["bookID"] as? String else { throw Failure("addBookmark needs bookID") }
            let added = stores.bookmarkStore.addBookmark(bookID: MountTable.normalized(bookID), pageIndex: 0, name: "p1")
            return ["added": added]
        case "renameFile":
            // アプリのファイル操作で名前を変える(ファイルブラウザの窓が前に無くても。知らせはアプリの中の移動と同じ道で届く)。
            guard let path = arguments["path"] as? String, let name = arguments["name"] as? String else {
                throw Failure("renameFile needs path and name")
            }
            let receipt = try await FileOperationService.shared.rename(URL(filePath: path), to: name)
            return ["renamed": receipt.renamed.path]
        case "eraseSavedData":
            // 本の保存データをすべて消す(「本ごとの保存データを削除」と同じ。実機の確かめで作った合成の本の後片付け)。
            guard let bookIDs = arguments["bookIDs"] as? [String] else { throw Failure("eraseSavedData needs bookIDs") }
            let eraser = BookSavedDataEraser(
                collectionStore: stores.collectionStore, bookmarkStore: stores.bookmarkStore, layoutStore: stores.layoutStore,
                metadataStore: stores.metadataStore, readingStates: stores.readingStateStore)
            await eraser.deleteAllData(forBookIDs: bookIDs.map(MountTable.normalized))?.value
            return [:] as [String: Any]
        case "moveFile":
            // アプリのファイル操作で移す(実機で、本をシークレットフォルダの中へ移す確かめのため。2026-12-07、網羅表 B14)。
            guard let path = arguments["path"] as? String, let folder = arguments["toFolder"] as? String else {
                throw Failure("moveFile needs path and toFolder")
            }
            let outcome = try await FileOperationService.shared.move(
                [URL(filePath: path)], to: URL(filePath: folder, directoryHint: .isDirectory))
            return ["failures": outcome.failures.count]
        case "bookmarkCount":
            guard let bookID = arguments["bookID"] as? String else { throw Failure("bookmarkCount needs bookID") }
            return ["count": stores.bookmarkStore.bookmarks(forBookID: MountTable.normalized(bookID)).count]
        case "historyHas":
            // 履歴にそのパスの行があるか(利用者の履歴の中身は返さない)。
            guard let path = arguments["path"] as? String else { throw Failure("historyHas needs path") }
            let wanted = MountTable.normalized(path)
            return ["has": stores.recentFiles.entries.contains { MountTable.normalized($0.path) == wanted }]
        case "addGrant":
            guard let path = arguments["path"] as? String else { throw Failure("addGrant needs path") }
            let outcome = await stores.folderAccess.add(url: URL(filePath: path, directoryHint: .isDirectory))
            return ["outcome": String(describing: outcome)]
        case "accessGrants":
            // `under` の下の許可だけ(利用者の許可のパスは返さない ―― 実機で、合成のボリュームの許可の状況を読むため)。
            guard let under = arguments["under"] as? String else { throw Failure("accessGrants needs under") }
            let prefix = MountTable.normalized(under)
            return ["grants": stores.folderAccess.grants
                .filter { MountTable.path($0.grantPath, isAtOrUnder: prefix) }
                .map { ["path": $0.grantPath, "status": String(describing: $0.status)] }]
        case "removeGrant":
            guard let path = arguments["path"] as? String else { throw Failure("removeGrant needs path") }
            let wanted = MountTable.normalized(path)
            for grant in stores.folderAccess.grants where grant.grantPath == wanted { stores.folderAccess.remove(grant) }
            return [:] as [String: Any]
        case "removeSecretFolder":
            guard let path = arguments["path"] as? String else { throw Failure("removeSecretFolder needs path") }
            stores.secretFolderStore.remove(MountTable.normalized(path))
            return [:] as [String: Any]
        case "metadataRow":
            // その本のメタデータの行の題(実機で、インスペクタの欄が本の付け替えに付いていくかを確かめるため。2026-12-07、網羅表 B8)。
            guard let bookID = arguments["bookID"] as? String else { throw Failure("metadataRow needs bookID") }
            let row = stores.metadataStore.metadata(forBookID: MountTable.normalized(bookID))
            return ["exists": row != nil, "title": row?.title ?? ""] as [String: Any]
        case "metadataReveal":
            // 「メタデータの編集」ウインドウに、その本の行を選んで見せるよう頼む(編集メニューの「メタデータの編集…」の頼みと同じ。
            // 窓が開いていれば token の変化で届く)。
            guard let bookID = arguments["bookID"] as? String else { throw Failure("metadataReveal needs bookID") }
            MetadataEditorReveal.shared.request(bookID: bookID)
            return [:] as [String: Any]
        case "sidePanelFolder", "bookContents", "smartLibraryGrid":
            // サイドパネルの上段(フォルダブラウザ)・下段(本の中身ブラウザ)・スマートライブラリのグリッドの移動と、一覧の寸法
            // (戻る/進む/上へ・束から出たときの位置の検証。2026-11-29)。
            return try sidePanelOrSmartGrid(command, arguments)
        case "fileBrowserListGeometry":
            // 右の一覧(リスト・アイコン)のスクロール位置と、縦に見えきっている項目の範囲・選んでいる項目の位置(2026-11-29)。
            // `scrollToY` があれば先にその位置へ動かす(利用者がスクロールしたのと同じく、クリップビューを動かす)。
            return try fileBrowserListGeometry(arguments)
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
            var kinds: [String: String] = [:]
            actions.open(paths.map { FileBrowserListing.makeEntry(URL(filePath: $0), kindCache: &kinds) })
            return [:] as [String: Any]
        case "fileBrowserContextMenu":
            // 右クリックメニューを、AppKit の一覧が組むのと同じ部品(FileBrowserMenuBuilder)で組んで中身を返す(⌥ で入れ替わる項目も)。
            let (context, actions) = try fileBrowserMenuContext(arguments)
            let menu = NSMenu()
            FileBrowserMenuBuilder().rebuild(menu, for: context, actions: actions, locale: stores.preferences.effectiveLocale)
            return menu.items.map { item -> [String: Any] in
                var entry: [String: Any] = ["title": item.title, "isEnabled": item.isEnabled, "isSeparator": item.isSeparatorItem]
                if item.isAlternate { entry["isAlternate"] = true }
                return entry
            }
        case "fileBrowserMenuCommand":
            // 右クリックメニューの項目を選んだのと同じ(淡色なら断る)。開く系だけ(実機の検証で使うもの)。
            guard let name = arguments["command"] as? String, let command = Self.openMenuCommands[name] else {
                throw Failure("unknown command: \(arguments["command"] ?? "nil")")
            }
            let (context, actions) = try fileBrowserMenuContext(arguments)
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
            await format.fixedFolder.rememberFolder(URL(filePath: path, directoryHint: .isDirectory), records: stores.fileRecords)
            return ["path": format.fixedFolder.lastFolderPath() ?? ""]
        case "makeGrantBookmark":
            // フォルダの許可のブックマーク(セキュリティスコープ付き)をアプリ自身に作らせ、base64 で返す(実機で「許可が 1 つだけ」の状態を
            // 作って、取り消せない移動・アクセスの許可の知らせを出すため。2026-10-24)。書き込むのは頼む側(defaults)。
            guard let path = arguments["path"] as? String else { throw Failure("makeGrantBookmark needs path") }
            let data = try URL(filePath: path, directoryHint: .isDirectory)
                .bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            return ["base64": data.base64EncodedString()]
        case "createCollection":
            // 合成名のライブラリとコレクションを作る(実機で削除の確認・見つからない本の片付けを出すため。2026-10-24)。
            guard let libraryName = arguments["library"] as? String, let name = arguments["name"] as? String,
                  let paths = arguments["paths"] as? [String]
            else { throw Failure("createCollection needs library, name and paths") }
            let store = stores.collectionStore
            guard let library = store.libraries.first(where: { $0.name == libraryName }) ?? store.createLibrary(name: libraryName)
            else { throw Failure("could not create the library") }
            let items = await CollectionStore.makePendingItems(for: paths.map { URL(filePath: $0) })
            guard store.createCollection(name: name, in: library, items: items) != nil else {
                throw Failure("could not create the collection")
            }
            return ["items": items.count]
        case "answerNextPanels":
            // 次に開くファイル選択のパネルたちに、出さずに答える(実機確認でパネルを画面で操作しない。WindowSheet.debugPanelAnswers)。
            //   answers: [[パス]](空の配列はキャンセル)。答えたパネルの文言は panelMessages で読む。
            guard let answers = arguments["answers"] as? [[String]] else { throw Failure("answerNextPanels needs answers") }
            WindowSheet.debugPanelAnswers = answers.map { $0.map { URL(filePath: $0) } }
            WindowSheet.debugPanelMessages = []
            return ["queued": answers.count]
        case "panelMessages":
            return ["messages": WindowSheet.debugPanelMessages, "pending": WindowSheet.debugPanelAnswers.count]
        case "seedFolderSettings":
            // 合成名のフォルダの設定を、画面の入口と同じ確かめ(FileRecordStore.prepareFolderSettings)を通して足す(2026-12-06、同定の
            // 共通化の実機確認 ―― 見つからない設定の印・「見つからない項目…」・自動リネームの確認待ちを出すため)。どれも省略できる。
            //   favorites / secret / smartLibrary: [パス]、autoAdd: {"collection", "path"}、
            //   autoRename: {"find", "replace", "scope": "name"|"fileExtension", "targets": [パス]}
            func folders(_ key: String) -> [URL] {
                (arguments[key] as? [String] ?? []).map { URL(filePath: $0, directoryHint: .isDirectory) }
            }
            var result: [String: Any] = [:]
            result["favorites"] = await stores.favoriteLocations.addFolders(folders("favorites")).items.count
            result["secretRefused"] = await stores.secretFolderStore.addFolders(folders("secret")).count
            let smart = await SmartLibraryTargetAdding.add(
                folders("smartLibrary"), store: stores.smartLibraryStore, folderAccess: stores.folderAccess,
                isFeatureEnabled: { true })
            result["smartLibrary"] = smart?.added.count ?? 0
            if let autoAdd = arguments["autoAdd"] as? [String: Any], let name = autoAdd["collection"] as? String,
               let path = autoAdd["path"] as? String {
                guard let collection = stores.collectionStore.libraries.lazy.flatMap(\.collections).first(where: { $0.name == name })
                else { throw Failure("no collection \(name)") }
                guard let folder = await CollectionStore.AutoFolder.prepared(
                    URL(filePath: path, directoryHint: .isDirectory), registeringIn: stores.fileRecords).folder
                else { throw Failure("refused \(path)") }
                stores.collectionStore.setAutoFolder(folder, for: collection)
                result["autoAdd"] = folder.url.path
            }
            if let autoRename = arguments["autoRename"] as? [String: Any] {
                guard var rule = stores.autoRenameStore.addRule() else { throw Failure("could not add a rule") }
                rule.find = autoRename["find"] as? String ?? ""
                rule.replaceWith = autoRename["replace"] as? String ?? ""
                rule.replaceScope = AutoRenameRule.ReplaceScope(rawValue: autoRename["scope"] as? String ?? "name") ?? .name
                stores.autoRenameStore.update(rule: rule)
                var outcomes: [String] = []
                for path in autoRename["targets"] as? [String] ?? [] {
                    let outcome = await stores.autoRenameService.addTarget(
                        folder: URL(filePath: path, directoryHint: .isDirectory), toRule: rule.id)
                    outcomes.append(String(describing: outcome))
                }
                result["autoRename"] = outcomes
            }
            return result
        case "collectionState":
            // 合成名のコレクション 1 つの本と、確かめの結果(2026-12-06、同定の共通の部品の段 2 の実機確認)。利用者の蔵書の名前を
            // 出さないよう、名前で指したコレクションだけを返す。
            guard let name = arguments["name"] as? String else { throw Failure("collectionState needs name") }
            let store = stores.collectionStore
            guard let collection = store.libraries.lazy.flatMap(\.collections).first(where: { $0.name == name }) else {
                throw Failure("no collection \(name)")
            }
            return collection.items.sorted { $0.sortOrder < $1.sortOrder }.map { item -> [String: Any] in
                let location: String
                switch store.cachedLocation(for: item) {
                case .found?: location = "found"
                case .missing?: location = "missing"
                case .volumeUnavailable?: location = "volumeUnavailable"
                case .unreachable?: location = "unreachable"
                case nil: location = "unchecked"
                }
                return ["title": item.title, "bookID": item.bookID, "location": location,
                        "foundPath": store.cachedLocation(for: item)?.url?.path ?? "",
                        "hasRecord": stores.fileRecords.record(forPath: item.bookID) != nil]
            }
        case "refreshCollections":
            // 本の実体の確かめを 1 回走らせて待つ(アプリへ切り替えたときと同じ仕事)。見つけた移動の付け替え(知らせの箱 → 付け替え役)
            // も済むまで待ち、確かめにかかった時間を返す。
            let store = stores.collectionStore
            await store.settleExistenceRefresh()
            let start = ContinuousClock.now
            store.scheduleExistenceRefresh()
            await store.settleExistenceRefresh()
            let elapsed = ContinuousClock.now - start
            // 知らせの箱はまとめる間隔(80 ms)の後に届ける。届いた後の付け替えと、それが頼んだ確かめ直しまで待つ。
            try? await Task.sleep(for: .milliseconds(400))
            await stores.lastFileSystemChangeHandling?.value
            await store.settleExistenceRefresh()
            let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
            return ["elapsedMs": ms]
        case "closeWindow":
            guard let number = arguments["windowNumber"] as? Int,
                  let window = NSApp.windows.first(where: { $0.windowNumber == number })
            else { throw Failure("no window \(arguments["windowNumber"] ?? "nil")") }
            window.performClose(nil)
            return [:] as [String: Any]
        case "nudge":
            // 何もしないイベントを流し、窓を描き直させる。SwiftUI・AppKit の後始末(閉じた本のビューの解放など)は次のイベント・
            // 次の描画まで遅れることがある(docs/12「閉じた直後に数えない」。実機ではカーソルを動かして待っていた)ので、数える前に送る。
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
            return [:] as [String: Any]
        default:
            throw Failure("unknown command: \(command)")
        }
    }

    /// `sidePanelFolder` / `bookContents` / `smartLibraryGrid` の中身。`action`(back / forward / up / into)・`path`(上段の into)・
    /// `index`(下段の into: 一覧の何行目へ踏み込むか)・`grouping` / `openGroup` / `exitGroup`(グリッド)・`scrollToY` を受け、
    /// 動かした後の状態を返す(寸法は次の実測で更新されるので、動かした直後の値は古いことがある ―― 読む側が待って読み直す)。
    private func sidePanelOrSmartGrid(_ command: String, _ arguments: [String: Any]) throws -> Any {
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
            let highlighted = browser.highlightedURL.flatMap { url in entries.firstIndex { $0.url.path == url.path } }
            let bookRow = browser.currentBookRowURL.flatMap { url in entries.firstIndex { $0.url.path == url.path } }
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
            let tracker = smart.debugGridScrollTracker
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
    }

    /// `fileBrowserListGeometry` の中身。窓の中の出ている一覧(FileBrowserTableView / FileBrowserCollectionView)を探して測る。
    private func fileBrowserListGeometry(_ arguments: [String: Any]) throws -> Any {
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
            let target = clip.constrainBoundsRect(NSRect(origin: CGPoint(x: clip.bounds.origin.x, y: y), size: clip.bounds.size)).origin
            clip.scroll(to: target)
            scroll.reflectScrolledClipView(clip)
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
    private func fileBrowserMenuContext(_ arguments: [String: Any]) throws -> (FileBrowserMenuContext, FileBrowserActions) {
        guard let path = arguments["path"] as? String else { throw Failure("missing path") }
        let actions = try fileBrowserActions(arguments)
        let entry: FileBrowserEntry
        if arguments["isVolume"] as? Bool == true {
            guard let volume = FileBrowserListing.volumeEntries(mountTable: .current())
                .first(where: { MountTable.normalized($0.url.path) == MountTable.normalized(path) })
            else { throw Failure("no volume at \(path)") }
            entry = volume
        } else {
            var kinds: [String: String] = [:]
            entry = FileBrowserListing.makeEntry(URL(filePath: path), kindCache: &kinds)
        }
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

    /// 本を開く。`via: "finder"` は Finder から渡したのと同じ経路(環境設定の「Finder から」の開き方に従う)、
    /// `via: "windowNumber"` は `windowNumber` の窓で開く。既定はいちばん前の
    /// 窓のうち、焦点の外から開くときの相手(`frontmostContentAppStateForUnfocusedOpen`)で開く。
    private func open(_ arguments: [String: Any]) throws -> Any {
        guard let path = arguments["path"] as? String else { throw Failure("missing path") }
        let url = URL(fileURLWithPath: path)
        switch arguments["via"] as? String ?? "window" {
        case "finder":
            guard let delegate = appDelegate else { throw Failure("the app delegate is not ready") }
            delegate.application(NSApp, open: [url])
        case "windowNumber":
            // 窓を名指しで(実機の検証で、シークレットの窓にだけ本を開くため)。
            guard let number = arguments["windowNumber"] as? Int,
                  let state = stores.launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow?.windowNumber == number })
            else { throw Failure("no content window \(arguments["windowNumber"] ?? "nil")") }
            state.open(url: url)
        default:
            // 外からの頼みなので、メニューが焦点の外から開くときと同じ相手(シークレットかどうかを新しい窓と揃える。CLAUDE.md)。
            guard let state = stores.launchCoordinator.frontmostContentAppStateForUnfocusedOpen() else {
                throw Failure("no content window")
            }
            state.open(url: url)
        }
        return ["path": url.path]
    }

    /// 実行中に切り替えてよい設定(機能の ON/OFF と読み取り専用)。設定の画面と同じ `@Published` を書くので、購読している側
    /// (AppStores.applyLibraryFeature など)まで同じ経路で届く。
    private func setPreference(_ arguments: [String: Any]) throws -> Any {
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
    }

    /// メニューバーの項目を押す(`path` は題の並び。例 ["File", "Close Window"]、表示言語の題でもよい)。押す前に項目を検証し、
    /// 淡色なら押さずに断る(利用者が押せない項目を押した形にしない)。
    private func performMenuItem(_ arguments: [String: Any]) throws -> Any {
        guard let path = arguments["path"] as? [String], !path.isEmpty, var menu = NSApp.mainMenu else {
            throw Failure("missing path")
        }
        // `occurrence`: 最後の項目と同じ題が 1 つのメニューにいくつも並ぶとき(見出しで分けた「画像を回転」の左のページ・右のページ。
        // 2026-11-23)、何番目(0 始まり)を押すか。省けば最初。
        let occurrence = arguments["occurrence"] as? Int ?? 0
        for (depth, title) in path.enumerated() {
            // 開いたときと同じく中身を作り直させてから探す(menuTree のコメント)。
            menu.delegate?.menuNeedsUpdate?(menu)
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
    }
}

/// 状態の書き出し(DebugControlPort の `state` と `menu`)。値はすべて JSON にできる型。
@MainActor
enum DebugStateDump {
    static func state(stores: AppStores) -> [String: Any] {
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
                // 透明度(起動の窓を隠す仕組み ―― AppDelegate.hideLaunchWindowWhenShown ―― が外れたかを実機で読むため。2026-12-07)。
                "alpha": window.alphaValue,
                "title": window.title,
                "frame": frame(window.frame),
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
                entry["content"] = content(appState, isFrontmost: appState === frontmost)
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
            "hasRunningWork": RunningWorkRegistry.forCurrentProcess?.hasRunningWork ?? false,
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
        ]
    }

    private static func content(_ state: AppState, isFrontmost: Bool) -> [String: Any] {
        var entry: [String: Any] = [
            "isFrontmost": isFrontmost,
            "isPrivateWindow": state.isPrivateWindow,
            "isWaitingToOpen": state.isWaitingToOpen,
            "isLoading": state.loadingProgress != nil,
            "errorMessage": state.errorMessage ?? NSNull(),
            // 画面の下の知らせ(「本として開けません」など。実機で、開かなかった理由が出たかを読むため)。
            "viewerNotice": state.viewerNotice?.message ?? NSNull(),
            "homeMode": state.currentBook == nil ? (state.welcomeLibrary?.mode.rawValue ?? NSNull()) : NSNull(),
            // ホームのインスペクタが出ているか(実機で、インスペクタの欄の確かめが出せたかを読むため。2026-12-07)。
            "isInspectorShown": state.welcomeLibrary?.isInspectorShown ?? NSNull(),
            // メニューバーへ渡すホームの値(MenuCheckmarkState.homeMenu の元)。これが true なのに「表示」メニューがビューアの項目のままなら、
            // メニューへ値が届いていない(focusedSceneValue)。2026-12-07 の実機の診断。
            "homeMenuIsShown": state.homeMenu.isShown,
            "fileBrowserFolder": state.fileBrowser?.currentFolder?.path ?? NSNull(),
            // ファイルブラウザのペインが出ている(FileBrowserState.activate 済み)か。
            "isFileBrowserPaneActive": state.fileBrowser?.isVisible ?? false,
            "isSidePanelRevealed": state.isSidePanelRevealed,
            "hideToolbar": state.hideToolbar,
            "hideProgressBar": state.hideProgressBar,
            "hideSidePanel": state.hideSidePanel,
        ]
        if let book = state.currentBook {
            entry["book"] = [
                "id": book.id,
                "title": book.title,
                // 読み込んだ本のページ数(除外の前)と、ビューアが並べているページ数(ビューアが出るまでは 0)。
                "pageCount": book.pages.count,
                "shownPageCount": state.currentBookPages.count,
                "currentPageIndex": state.currentPageIndex,
                "partnerPageIndex": state.currentPartnerPageIndex ?? NSNull(),
                "isSpreadMode": state.isSpreadMode,
                "isRightToLeft": state.isRightToLeft,
                "scalingMode": state.currentScalingMode.rawValue,
                "isSlideshowActive": state.isSlideshowActive,
                "isLoupeActive": state.isLoupeActive,
                "isPinchZoomed": state.isPinchZoomed,
                "bookmarkCount": state.currentBookmarks.count,
                "leavesNoRecord": book.leavesNoRecord,
            ] as [String: Any]
        }
        return entry
    }

    /// メニューバーの木(題・淡色・隠し・キー)。各メニューを `update()` してから読む(押せるかは利用者が開いたときと同じ判定)。
    static func menuTree(_ menu: NSMenu?) -> [[String: Any]] {
        guard let menu else { return [] }
        // メニューを開いたときと同じく、中身を作り直させてから読む(SwiftUI のメニューは開くときに項目を入れ替える。読むだけでは
        // 前の中身が残っていることがある ―― 2026-12-07 の実機の診断)。
        menu.delegate?.menuNeedsUpdate?(menu)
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

    private static func frame(_ rect: NSRect) -> [String: Double] {
        ["x": rect.origin.x, "y": rect.origin.y, "width": rect.width, "height": rect.height]
    }
}

/// 一覧が持つ、制御口の操作の中身(`DebugScrollProbes.registerAction`)。一覧が消えれば一緒に消える。
@MainActor
final class DebugActionHolder {
    var actions: [String: (Any?) -> Void] = [:]
    /// 読む口(`DebugScrollProbes.registerReader`)。持ち主と一緒に消える。
    var readers: [String: () -> [String: Any]] = [:]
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

    /// 読む口を、操作と同じく一覧の持ち物に置いて登録する(閉包が一覧の状態を捕まえても、一覧が消えれば一緒に消える ―― `register` に
    /// 直に渡すと、ここが閉じた窓の状態を持ち続ける。2026-12-07 の差分の点検)。
    static func registerReader(_ name: String, in holder: DebugActionHolder, _ reader: @escaping () -> [String: Any]) {
        holder.readers[name] = reader
        providers[name] = { [weak holder] in holder?.readers[name]?() }
    }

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
        let target = row >= 0 ? topBased(table.rect(ofRow: row), in: scroll) : nil
        var result = geometry(scroll, target: target) ?? [:]
        result["selectedRow"] = row
        result["rowCount"] = table.numberOfRows
        return result
    }

    /// 文書の座標の矩形を、上からの (top, bottom) へ。
    static func topBased(_ rect: NSRect, in scrollView: NSScrollView?) -> (top: CGFloat, bottom: CGFloat)? {
        guard let document = scrollView?.documentView else { return nil }
        if document.isFlipped { return (rect.minY, rect.maxY) }
        let height = document.frame.height
        return (height - rect.maxY, height - rect.minY)
    }
}
#endif
