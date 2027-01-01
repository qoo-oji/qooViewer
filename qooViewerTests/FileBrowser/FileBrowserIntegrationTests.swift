import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
import ZIPFoundation

@testable import qooViewer

/// ファイルブラウザと既存機能の接続(改善要望7 段階 8)。
///
/// - 「ファイルブラウザで開く」: 出す場所(このウインドウ / 新しいタブ・ウインドウ)と、何を見せるか(フォルダの中 / 入っている
///   フォルダで選ぶ)。新しいウインドウへ渡す値の往復と、受け取ったウインドウがその項目を選ぶこと。
/// - 右クリックの「コレクションを作成」「コレクションに登録」「メタデータの編集…」「本の書き出し」「このアプリケーションで開く」の
///   淡色の判定と、選んだときの振り分け(画像フォルダかどうかは選んだときに調べる)。
///
/// 待ち合わせは各操作が返す Task(テストのための口)と `settle()`。時間では待たない。
@MainActor
struct FileBrowserIntegrationTests {
    private struct Fixture {
        let temporary: TemporaryDirectory
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let library: InMemoryLibrary
        let welcome: WelcomeLibraryState
        let state: FileBrowserState
        let appState: AppState
        let actions = FileBrowserActions()
        let presenter = FileBrowserOperationsTests.ScriptedPresenter()
        /// ビューアで開いている本の代わり。
        let openBooks = OpenBookPaths()

        init(_ label: String, isPrivate: Bool = false) throws {
            temporary = try TemporaryDirectory(label)
            suite = PreferencesSuite(label: label)
            preferences = suite.makePreferences()
            // 読み取り専用モードは切っておく(既定は ON。ON のときは readOnlyMenuAvailability)。
            preferences.fileBrowserReadOnly = false
            library = try InMemoryLibrary(label: label)
            welcome = WelcomeLibraryState(defaults: suite.defaults, restoresMode: false)
            state = FileBrowserState(defaults: suite.defaults)
            state.preferences = preferences
            state.isPrivate = isPrivate
            state.operations.presenter = presenter
            state.operations.fileOps = FileItems(
                environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")).reading(openBooks)
            )
            appState = AppState(isPrivateWindow: isPrivate, usesPageListCache: false)
            appState.preferences = preferences
            appState.fileBrowser = state
            appState.welcomeLibrary = welcome
            actions.state = state
            actions.appState = appState
            actions.preferences = preferences
            actions.collectionStore = library.collections
            actions.bookmarkStore = library.bookmarks
            actions.layoutStore = library.layouts
            actions.metadataStore = library.metadata
        }

        func close() {
            state.releaseResources()
            library.close()
        }

        func entry(_ url: URL) -> FileBrowserEntry {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return FileBrowserEntry(
                url: url, displayName: url.lastPathComponent, isDirectory: isDirectory, isPackage: false,
                isSymbolicLink: false, isVolume: false, fileSize: nil, typeDescription: nil, creationDate: nil,
                modificationDate: nil
            )
        }

        func archive(_ relativePath: String, number: UInt8 = 1) throws -> URL {
            let url = temporary.file(relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var builder = ZipFixtureBuilder()
            builder.add("001.png", PageImageFactory.png(number: number))
            try builder.write(to: url)
            return url
        }

        func imageFolder(_ relativePath: String) throws -> URL {
            let url = temporary.file(relativePath)
            try FixtureFolder.make(at: url, pages: [.init("p01.png", number: 1), .init("p02.png", number: 2)])
            return url
        }
    }

    // MARK: - 記号リンク・エイリアス(2026-09-29)

    @Test("記号リンク・エイリアスは先の項目として扱う: 開くと先へ移動し、新規タブ・本の判定・展開・このアプリケーションで開くは先で見る")
    func linksActAsTheirTargets() async throws {
        let fixture = try Fixture("fb-links")
        defer { fixture.close() }
        // 一時フォルダはコンテナ(`~/Library/Containers`)の中で既定では保護下なので、先を読んでよい場所の一覧は空にする。
        fixture.state.linkTargetProtectedPrefixes = []
        fixture.state.linkTargetCategoryPrefixes = []
        let root = try fixture.temporary.directory("root")
        let book = try fixture.archive("shelf/book.cbz")
        let plain = try fixture.temporary.directory("shelf/plain")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("to-book"), withDestinationURL: book)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("to-plain"), withDestinationURL: plain)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("to-finder"),
            withDestinationURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
        )
        try URL.writeBookmarkData(
            try book.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil),
            to: root.appendingPathComponent("book alias")
        )
        try Data("zip".utf8).write(to: root.appendingPathComponent("real.cbz"))

        fixture.state.navigate(to: root)
        await fixture.state.settle()
        await fixture.state.waitForLinkTargets()
        func entry(_ name: String) throws -> FileBrowserEntry {
            try #require(fixture.state.entries.first { $0.url.lastPathComponent == name })
        }
        let toBook = try entry("to-book")
        let toPlain = try entry("to-plain")
        let toFinder = try entry("to-finder")
        let alias = try entry("book alias")
        let real = try entry("real.cbz")
        #expect(toBook.isSymbolicLink && alias.isAliasFile && !alias.isSymbolicLink)

        // 先の控え。先の項目の形(フォルダ・パッケージ)を持つ。
        #expect(fixture.state.target(of: toBook)?.url.path == book.path)
        #expect(fixture.state.target(of: alias)?.url.path == book.path)
        #expect(fixture.state.effective(toPlain).isNavigableFolder)
        #expect(fixture.state.effective(toFinder).isPackage)
        #expect(fixture.state.target(of: real) == nil)

        // 淡色の判定は先で見る。
        #expect(fixture.actions.canOpenInNewWindow([toPlain]))
        #expect(fixture.actions.canOpenInNewWindow([toBook]))
        #expect(!fixture.actions.canOpenInNewWindow([toFinder]))
        #expect(fixture.actions.canUseAsBooks([alias]))
        #expect(fixture.actions.canUseAsBooks([toBook, toPlain]))
        #expect(!fixture.actions.canUseAsBooks([toFinder]))
        #expect(fixture.actions.canExtract([toBook]))
        #expect(fixture.actions.canExtract([alias]))
        #expect(!fixture.actions.canExtract([toPlain]))
        // 複数の「開く」はリンクを含むと淡色(フォルダと同じ)。
        #expect(!fixture.actions.canOpen([toBook, real]))

        // 「このアプリケーションで開く」の候補は先の種類(本と同じ)。
        let forBook = fixture.actions.openWithApplications(for: [try entry("to-book")]).map(\.url)
        #expect(forBook == fixture.actions.openWithApplications(for: [real]).map(\.url))

        // 種類の列: リンクは「エイリアス」で、同じ拡張子の実体とは別(先に出た方の種類が付いていた)。
        #expect(toBook.typeDescription != nil && toBook.typeDescription == alias.typeDescription)
        #expect(real.typeDescription != toBook.typeDescription)

        // 圧縮: エイリアスは先の実体を入れる(zip の名前も先の名前。ユーザーの判断)。記号リンクは Finder と同じく記号リンクのまま。
        fixture.actions.compress([alias], choosingDestination: false)
        fixture.actions.compress([toBook], choosingDestination: false)
        await fixture.state.operations.settle()
        let aliasZip = root.appendingPathComponent("book.cbz.zip")
        let linkZip = root.appendingPathComponent("to-book.zip")
        #expect(FileManager.default.fileExists(atPath: aliasZip.path))
        #expect(FileManager.default.fileExists(atPath: linkZip.path))
        let aliasReader = try makeArchiveReader(kind: .zip, url: aliasZip)
        #expect(try aliasReader.listFilePaths() == ["book.cbz"])
        #expect(try aliasReader.data(at: "book.cbz") == Data(contentsOf: book))
        // 記号リンクのエントリ(reader の一覧はファイルだけなので ZIPFoundation で見る)。中身はリンク先のパスで、実体ではない。
        let linkArchive = try Archive(url: linkZip, accessMode: .read)
        let linkEntry = try #require(linkArchive["to-book"])
        #expect(linkEntry.type == .symlink)
        #expect(linkArchive["book.cbz"] == nil)

        // 開く: フォルダへのリンクは先へ移動する。
        let task = fixture.actions.open([toPlain])
        await task?.value
        await fixture.state.settle()
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: plain))
    }

    // MARK: - ファイルブラウザで開く

    @Test("本を開いていないウインドウはそのウインドウで、開いているウインドウは環境設定の行き先で開く")
    func revealPlacementFollowsOpenBookAndPreference() {
        #expect(FileBrowserReveal.placement(hasOpenBook: false, preference: .newPrivateWindow) == .thisWindow)
        #expect(FileBrowserReveal.placement(hasOpenBook: true, preference: .newTab) == .newWindow(.newTab))
        #expect(FileBrowserReveal.placement(hasOpenBook: true, preference: .newNormalWindow) == .newWindow(.newNormalWindow))
        #expect(FileBrowserReveal.placement(hasOpenBook: true, preference: .newPrivateWindow) == .newWindow(.newPrivateWindow))
        // 既定は新規タブ(決定事項 Q6)。
        let suite = PreferencesSuite(label: "fb-reveal-default")
        #expect(suite.makePreferences().fileBrowserRevealDestination == .newTab)
    }

    // MARK: - 画像フォルダをダブルクリックで開く

    @Test("画像フォルダを本として開くのはダブルクリック / Return が「ビューアで開く」のときだけ。既定はフォルダを開く。画像ファイルの既定はフォルダ全体を本として")
    func imageFolderOpenActionDecidesDoubleClick() {
        #expect(!FileBrowserImageFolderOpenAction.openFolder.opensAsBook)
        #expect(FileBrowserImageFolderOpenAction.openInViewer.opensAsBook)
        let suite = PreferencesSuite(label: "fb-image-folder-open-default")
        let preferences = suite.makePreferences()
        #expect(preferences.fileBrowserImageFolderOpenAction == .openFolder)
        #expect(preferences.fileBrowserImageFileOpenAction == .wholeFolder)
    }

    /// 本として開く側(`appState.open`)はここでは通さない(読み込みは下の画像ファイルのテストで見る)。ここで確かめるのは
    /// 「右クリックの「開く」はどの設定でも調べずに中へ移動する」「ダブルクリックで本として開く側でも、直下に画像の無いフォルダ
    /// (棚・章ごとに画像フォルダを分けたフォルダ)とボリュームは中へ移動する」こと(2026-10-24、ユーザー決定)。
    @Test("右クリックの「開く」は常に中へ移動し、ダブルクリックで本として開く側でも直下に画像の無いフォルダ・ボリュームは中へ移動する")
    func openingFoldersFollowsImageFolderOpenAction() async throws {
        let fixture = try Fixture("fb-image-folder-open")
        defer { fixture.close() }
        let imageFolder = try fixture.imageFolder("root/Pictures")
        let shelf = fixture.temporary.file("root/Shelf")
        _ = try fixture.archive("root/Shelf/book.cbz")
        // 章ごとに画像フォルダを分けたフォルダ(規則 2)。直下に画像も書庫も無い。
        let chapters = fixture.temporary.file("root/Chapters")
        _ = try fixture.imageFolder("root/Chapters/ch1")

        // 既定(フォルダを開く): ダブルクリックは画像フォルダでも調べずに移動する。
        #expect(fixture.actions.open([fixture.entry(imageFolder)]) == nil)
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: imageFolder))

        // 右クリックの「開く」はどちらの設定でも、画像フォルダでも調べずに移動する。
        for action in FileBrowserImageFolderOpenAction.allCases {
            fixture.preferences.fileBrowserImageFolderOpenAction = action
            fixture.state.navigate(to: shelf)
            #expect(fixture.actions.openFromMenu([fixture.entry(imageFolder)]) == nil)
            #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: imageFolder))
        }

        // ビューアで開く: ダブルクリックは調べる側。棚・章のフォルダは本にせず中へ移動する。
        fixture.preferences.fileBrowserImageFolderOpenAction = .openInViewer
        for folder in [shelf, chapters] {
            let task = fixture.actions.open([fixture.entry(folder)])
            #expect(task != nil)
            await task?.value
            #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: folder))
        }
        #expect(fixture.appState.opening.openTask == nil)

        // ボリュームの行(根に画像があっても)とマウントポイントは調べずに中へ移動する。
        let volume = FileBrowserEntry(
            url: imageFolder, displayName: "Volume", isDirectory: true, isPackage: false, isSymbolicLink: false,
            isVolume: true, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        fixture.state.navigate(to: shelf)
        #expect(fixture.actions.open([volume]) == nil)
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: imageFolder))
        #expect(fixture.appState.opening.openTask == nil)
    }

    @Test("右クリックの開く 4 項目は、フォルダ 1 つのときだけ ⌥ で「本として〜」に入れ替わる。ボリューム・マウントポイントでは淡色")
    func openItemsTurnIntoOpenAsBookWithOption() throws {
        let fixture = try Fixture("fb-menu-open-as-book")
        defer { fixture.close() }
        let folder = try fixture.imageFolder("Pictures")
        let book = try fixture.archive("book.cbz")
        let english = Locale(identifier: "en")

        func alternates(_ kind: FileBrowserMenuKind, _ entries: [FileBrowserEntry]) -> [String: NSMenuItem] {
            let menu = NSMenu()
            FileBrowserMenuBuilder.rebuild(
                menu, for: FileBrowserMenuContext(kind: kind, entries: entries, folder: nil),
                actions: fixture.actions, locale: english
            )
            var result: [String: NSMenuItem] = [:]
            for (index, item) in menu.items.enumerated() where item.isAlternate {
                #expect(item.keyEquivalentModifierMask == [.option])
                result[menu.items[index - 1].title] = item
            }
            return result
        }
        let expected = [
            "Open": "Open as Book", "Open in New Tab": "Open as Book in New Tab",
            "Open in New Normal Window": "Open as Book in New Normal Window",
            "Open in New Private Window": "Open as Book in New Private Window",
        ]
        for kind in [FileBrowserMenuKind.folder, .tree] {
            let found = alternates(kind, [fixture.entry(folder)])
            for (primary, alternate) in expected {
                let item = try #require(found[primary], "\(primary)")
                #expect(item.title == alternate)
                #expect(item.isEnabled)
            }
        }
        // ファイル・複数のフォルダには入れ替わる項目が無い(本・画像はもとからビューアで開く)。
        let other = try fixture.imageFolder("Other")
        for entries in [[fixture.entry(book)], [fixture.entry(folder), fixture.entry(other)]] {
            let found = alternates(entries.count == 1 ? .file : .folder, entries)
            #expect(expected.keys.allSatisfy { found[$0] == nil })
        }
        // ボリュームの行・マウントポイント(`/`)は淡色(ボリュームを 1 冊の本として読ませない)。
        let volume = FileBrowserEntry(
            url: folder, displayName: "Volume", isDirectory: true, isPackage: false, isSymbolicLink: false,
            isVolume: true, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        let root = FileBrowserEntry(
            url: URL(filePath: "/", directoryHint: .isDirectory), displayName: "/", isDirectory: true, isPackage: false,
            isSymbolicLink: false, isVolume: false, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        for entry in [volume, root] {
            let found = alternates(.tree, [entry])
            #expect(expected.keys.allSatisfy { found[$0]?.isEnabled == false })
            #expect(!fixture.actions.canOpenAsBook([entry]))
            // 既定の項目は押せる(ファイルブラウザで開く)。
            #expect(fixture.actions.canOpenInNewWindow([entry]))
        }
        #expect(fixture.actions.canOpenAsBook([fixture.entry(folder)]))
        #expect(!fixture.actions.canOpenAsBook([fixture.entry(book)]))
    }

    @Test("画像ファイルを 1 つ開くとき: 設定が「フォルダ全体を本として」なら、許可があり、ボリュームの直下でなければフォルダをその画像から")
    func imageFileOpeningTarget() {
        let image = URL(filePath: "/tmp/qoo-image-open/Pictures/p02.png")
        let folder = image.deletingLastPathComponent()
        let mounts = FileSystem.volumes()
        #expect(FileBrowserImageFileOpening.target(for: image, action: .onlyThatImage, mounts: mounts) { _ in true }
                == .image(image))
        #expect(FileBrowserImageFileOpening.target(for: image, action: .wholeFolder, mounts: mounts) { _ in true }
                == .folder(folder, landingOn: image))
        // 許可が無い・確かめた相手はそのフォルダ。
        var asked: [String] = []
        #expect(FileBrowserImageFileOpening.target(for: image, action: .wholeFolder, mounts: mounts) {
            asked.append($0.path)
            return false
        } == .image(image))
        #expect(asked == [folder.path])
        // マウントポイントの直下(`/` は常にマウントされている)、ホーム・その標準のフォルダの直下、隠しファイル。
        let home = FileBrowserListing.realHomeDirectory()
        for alone in [
            URL(filePath: "/qoo-image-open.png"), home.appendingPathComponent("qoo-image-open.png"),
            home.appendingPathComponent("Pictures/qoo-image-open.png"), folder.appendingPathComponent(".qoo-hidden.png"),
        ] {
            #expect(FileBrowserImageFileOpening.target(for: alone, action: .wholeFolder, mounts: mounts) { _ in true }
                    == .image(alone), "\(alone.lastPathComponent)")
        }
        // 標準のフォルダの中のフォルダはふつうのフォルダ。
        let inPictures = home.appendingPathComponent("Pictures/Trip/qoo-image-open.png")
        #expect(FileBrowserImageFileOpening.target(for: inPictures, action: .wholeFolder, mounts: mounts) { _ in true }
                == .folder(inPictures.deletingLastPathComponent(), landingOn: inPictures))
    }

    @Test("画像をダブルクリックすると、既定ではそのフォルダが本としてその画像から開き、「その画像だけ」なら 1 枚の本。控える要求には着地の指定を残さない")
    func openingAnImageFileFollowsImageFileOpenAction() async throws {
        let fixture = try Fixture("fb-image-file-open")
        defer { fixture.close() }
        fixture.appState.bookmarkStore = fixture.library.bookmarks
        fixture.appState.layoutStore = fixture.library.layouts
        fixture.appState.metadataStore = fixture.library.metadata
        fixture.actions.folderAccessCheck = { _ in true }
        let folder = try fixture.imageFolder("Pictures")
        let image = fixture.entry(folder.appendingPathComponent("p02.png"))

        // 既定: フォルダ全体を本として、その画像のページから。
        #expect(fixture.actions.open([image]) == nil)
        await fixture.appState.opening.openTask?.value
        let book = try #require(fixture.appState.currentBook)
        #expect(book.id == folder.path)
        #expect(book.pages.count == 2)
        #expect(fixture.appState.opening.pendingInitialPage == BookOpening.PendingInitialPage(place: PlaceKey(folder), pageKey: image.url.path))
        // 「直前の本へ戻る」・ウインドウの値は読書位置から開き直す。
        let shown = try #require(fixture.appState.lastOpenedBook?.request)
        #expect(shown.urls.map(\.path) == [folder.path])
        #expect(shown.initialPagePath == nil)
        fixture.appState.opening.clearPendingInitialPage()

        // フォルダを読む許可が無ければ、その画像だけ。
        fixture.actions.folderAccessCheck = { _ in false }
        #expect(fixture.actions.imageFileTarget(for: image) == .image(image.url))

        // その画像だけ: 1 枚の本(その場限り)。
        fixture.actions.folderAccessCheck = { _ in true }
        fixture.preferences.fileBrowserImageFileOpenAction = .onlyThatImage
        #expect(fixture.actions.open([image]) == nil)
        await fixture.appState.opening.openProbeTask?.value
        await fixture.appState.opening.openTask?.value
        let single = try #require(fixture.appState.currentBook)
        #expect(single.pages.count == 1)
        #expect(single.isTransient)
        #expect(fixture.appState.opening.pendingInitialPage == nil)
        // 本・画像でないものは対象外。
        #expect(fixture.actions.imageFileTarget(for: fixture.entry(folder)) == nil)
    }

    @Test("着地の指定は新しいウインドウへも運べる(Codable で往復する)。指定の無い要求とは別の値")
    func bookOpenRequestCarriesInitialPage() throws {
        let folder = URL(filePath: "/tmp/qoo-image-open/Pictures", directoryHint: .isDirectory)
        let request = BookOpenRequest(folder, initialPagePath: folder.appendingPathComponent("p02.png").path)
        let decoded = try JSONDecoder().decode(BookOpenRequest.self, from: JSONEncoder().encode(request))
        #expect(decoded == request)
        #expect(decoded.initialPagePath == request.initialPagePath)
        #expect(request != BookOpenRequest(folder))
    }

    /// 2026-10-04 のレビューの RC-1。リンクの先がフォルダのとき、リンクを解き始めたときの開く意図を引き継がずに `openFolder` で新しく
    /// 取っていたので、リンクを解く間に後から頼まれた本に勝った(確かめを待っているその本を捨てさせ、先が画像フォルダならその本を
    /// 置き換えた)。本を読み込む前の照合で落ちる形で確かめる。調べる側はダブルクリックで「ビューアで開く」のとき(右クリックの「開く」は
    /// 2026-10-24 から常に中へ移動する)。
    @Test("リンクの先のフォルダをダブルクリックで開くと、リンクを解く間に後から頼まれた本に勝たない")
    func aLinkToAFolderKeepsTheIntentTakenWhenResolvingStarted() async throws {
        let fixture = try Fixture("fb-link-intent")
        defer { fixture.close() }
        fixture.state.linkTargetProtectedPrefixes = []
        fixture.state.linkTargetCategoryPrefixes = []
        fixture.preferences.fileBrowserImageFolderOpenAction = .openInViewer
        let root = try fixture.temporary.directory("root")
        let shelf = fixture.temporary.file("shelf")
        _ = try fixture.archive("shelf/book.cbz")
        let pictures = try fixture.imageFolder("pictures")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("to-shelf"), withDestinationURL: shelf)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("to-pictures"), withDestinationURL: pictures)
        fixture.state.navigate(to: root)
        await fixture.state.settle()
        await fixture.state.waitForLinkTargets()
        let toShelf = try #require(fixture.state.entries.first { $0.url.lastPathComponent == "to-shelf" })
        let toPictures = try #require(fixture.state.entries.first { $0.url.lastPathComponent == "to-pictures" })

        // 先が本でないフォルダなら中へ移るだけだが、リンクを解く間に頼まれた本(確かめを待っている)を捨てさせない。
        let shelfTask = fixture.actions.open([toShelf])
        let later = fixture.appState.opening.beginOpenIntent()
        await shelfTask?.value
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: shelf))
        try #require(fixture.appState.opening.isStillWanted(later), "リンクの先のフォルダが、後から頼まれた本を捨てさせた")

        // 先が画像フォルダでも、後から頼まれた本があれば開かない。
        fixture.state.navigate(to: root)
        await fixture.state.settle()
        let picturesTask = fixture.actions.open([toPictures])
        _ = fixture.appState.opening.beginOpenIntent()
        await picturesTask?.value
        #expect(fixture.appState.opening.openTask == nil)
        #expect(fixture.appState.opening.loadingProgress == nil && fixture.appState.currentBook == nil)
    }

    @Test("フォルダはその中を、ファイルは入っているフォルダでその項目を選ぶ(Finder で開くと同じ)")
    func revealTargetMatchesFinderReveal() {
        let folder = URL(fileURLWithPath: "/tmp/qoo-reveal/shelf", isDirectory: true)
        let file = URL(fileURLWithPath: "/tmp/qoo-reveal/shelf/book.cbz")
        #expect(FileBrowserReveal.target(for: folder, isDirectory: true)
                == .init(folder: FileBrowserState.folderURL(folder), selecting: nil))
        let fileTarget = FileBrowserReveal.target(for: file, isDirectory: false)
        #expect(fileTarget.folder?.path == folder.path)
        #expect(fileTarget.selecting == file)
    }

    @Test("新しいウインドウへは、フォルダと選ぶ項目を一緒に渡す(Codable で往復する)")
    func browseRequestCarriesSelection() throws {
        let folder = URL(fileURLWithPath: "/tmp/qoo-reveal", isDirectory: true)
        let item = URL(fileURLWithPath: "/tmp/qoo-reveal/book.cbz")
        let request = WindowContentRequest.browse(folder, selecting: item)
        let decoded = try JSONDecoder().decode(WindowContentRequest.self, from: JSONEncoder().encode(request))
        #expect(decoded == request)
        #expect(decoded.browsedFolder?.path == folder.path)
        #expect(decoded.browsedSelection == item)
        #expect(WindowContentRequest.browse(folder).browsedSelection == nil)
    }

    @Test("出ていないときに頼まれた項目は、次に出たときにそのフォルダで選ばれる。出ていればその場で移る")
    func showWaitsUntilVisibleThenRevealsTheItem() async throws {
        let fixture = try Fixture("fb-reveal-show")
        defer { fixture.close() }
        let book = try fixture.archive("shelf/book.cbz")
        let shelf = book.deletingLastPathComponent()
        let other = try fixture.temporary.directory("other")

        fixture.state.show(book, isDirectory: false)
        #expect(fixture.state.currentFolder == nil)
        fixture.state.activate()
        await fixture.state.settle()
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: shelf))
        #expect(fixture.state.selection == [FileBrowserState.id(for: book)])

        // 出ている間はその場で(フォルダはその中へ)。
        fixture.state.show(other, isDirectory: true)
        await fixture.state.settle()
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: other))
        #expect(fixture.state.selection.isEmpty)
        #expect(fixture.state.canGoBack)
    }

    @Test("新しいウインドウで受け取った「選ぶ項目」も、出たときに選ばれる")
    func preparedSelectionIsRevealedOnActivate() async throws {
        let fixture = try Fixture("fb-reveal-prepare")
        defer { fixture.close() }
        let book = try fixture.archive("shelf/book.cbz")
        let shelf = book.deletingLastPathComponent()
        fixture.state.prepare(showing: shelf, selecting: book)
        fixture.state.activate()
        await fixture.state.settle()
        #expect(FileBrowserState.id(of: fixture.state.currentFolder) == FileBrowserState.id(for: shelf))
        #expect(fixture.state.selection == [FileBrowserState.id(for: book)])
    }

    @Test("本を開いていないウインドウでは、ウェルカム画面がファイルブラウザに切り替わる")
    func revealInThisWindowSwitchesTheWelcomeMode() async throws {
        let fixture = try Fixture("fb-reveal-this-window")
        defer { fixture.close() }
        let book = try fixture.archive("shelf/book.cbz")
        #expect(fixture.welcome.mode == .shelf)

        fixture.appState.showInFileBrowser(book, isDirectory: false, openWindow: nil)
        #expect(fixture.welcome.mode == .browser)
        fixture.state.activate()
        await fixture.state.settle()
        #expect(fixture.state.selection == [FileBrowserState.id(for: book)])
    }

    @Test("環境設定「ファイルブラウザを有効にする」がOFFなら、「ファイルブラウザで開く」は何もしない(ホームは本棚のまま)")
    func revealDoesNothingWhileTheFileBrowserIsOff() throws {
        let fixture = try Fixture("fb-reveal-feature-off")
        defer { fixture.close() }
        let book = try fixture.archive("shelf/book.cbz")
        fixture.preferences.fileBrowserFeatureEnabled = false
        fixture.welcome.isFileBrowserFeatureEnabled = false

        fixture.appState.showInFileBrowser(book, isDirectory: false, openWindow: nil)
        #expect(fixture.welcome.mode == .shelf)
    }

    // MARK: - 右クリックの判定

    @Test("コレクション・メタデータはシークレットウインドウで淡色、書き出しは使える。画像1枚・複数選択は1冊用の項目が淡色")
    func libraryMenuAvailability() throws {
        let normal = try Fixture("fb-menu-normal")
        defer { normal.close() }
        let secret = try Fixture("fb-menu-private", isPrivate: true)
        defer { secret.close() }
        let book = normal.entry(try normal.archive("book.cbz"))
        let folder = normal.entry(try normal.temporary.directory("folder"))
        let image = normal.temporary.file("page.png")
        try PageImageFactory.png(number: 1).write(to: image)
        let imageEntry = normal.entry(image)

        func enabled(_ command: FileBrowserMenuCommand, _ entries: [FileBrowserEntry], in fixture: Fixture) -> Bool {
            command.isEnabled(
                in: FileBrowserMenuContext(kind: .of(entries[0]), entries: entries, folder: nil), actions: fixture.actions
            )
        }

        for command in [FileBrowserMenuCommand.createCollection, .addToCollection, .editMetadata, .exportBook, .openWith] {
            #expect(enabled(command, [book], in: normal), "\(command)")
        }
        // フォルダは選ぶまで本かどうか分からないので淡色にしない。
        #expect(enabled(.createCollection, [folder], in: normal))
        #expect(enabled(.editMetadata, [folder], in: normal))
        // 画像ファイル 1 枚は本にしない。
        #expect(!enabled(.createCollection, [imageEntry], in: normal))
        #expect(!enabled(.exportBook, [imageEntry], in: normal))
        #expect(enabled(.openWith, [imageEntry], in: normal))
        // 1 冊用の項目は複数選択で淡色、コレクションはまとめて扱える。
        #expect(!enabled(.editMetadata, [book, folder], in: normal))
        #expect(!enabled(.exportBook, [book, folder], in: normal))
        #expect(enabled(.addToCollection, [book, folder], in: normal))
        // シークレットウインドウ。
        #expect(!enabled(.createCollection, [book], in: secret))
        #expect(!enabled(.addToCollection, [book], in: secret))
        #expect(!enabled(.editMetadata, [book], in: secret))
        #expect(enabled(.exportBook, [book], in: secret))
    }

    @Test("読み取り専用モードでは、ファイルを変える右クリックの項目とキーの操作が淡色。開く・コピー・コレクション・メタデータ・書き出しは使える")
    func readOnlyMenuAvailability() throws {
        let fixture = try Fixture("fb-menu-readonly")
        defer { fixture.close() }
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let folder = try fixture.temporary.directory("dest")
        let pasteboard = NSPasteboard.withUniqueName()
        fixture.state.operations.pasteboard = pasteboard
        pasteboard.clearContents()
        pasteboard.writeObjects([book.url as NSURL])

        func enabled(_ command: FileBrowserMenuCommand, kind: FileBrowserMenuKind = .file) -> Bool {
            command.isEnabled(
                in: FileBrowserMenuContext(kind: kind, entries: kind == .background ? [] : [book], folder: folder),
                actions: fixture.actions
            )
        }
        let changing: [FileBrowserMenuCommand] = [
            .rename, .cut, .paste, .moveToTrash, .deleteImmediately, .compress, .compressHere, .compressTo,
            .extract, .extractHere, .extractToFolder, .extractTo, .alwaysOpenWith,
        ]
        let keeping: [FileBrowserMenuCommand] = [
            .open, .openInNewTab, .createCollection, .addToCollection, .openWith, .copy, .copyPathname,
            .editMetadata, .exportBook, .showInFinder, .getInfo, .quickLook,
        ]
        for command in changing + keeping { #expect(enabled(command), "OFF: \(command)") }
        #expect(enabled(.newFolder, kind: .background))
        #expect(fixture.actions.allowsFileChanges)

        fixture.preferences.fileBrowserReadOnly = true
        for command in changing { #expect(!enabled(command), "ON: \(command)") }
        for command in keeping { #expect(enabled(command), "ON: \(command)") }
        #expect(!enabled(.newFolder, kind: .background))
        #expect(!enabled(.paste, kind: .background))
        #expect(!fixture.actions.allowsFileChanges)
        // 項目の数は変えない(淡色にするだけ)。
        #expect(FileBrowserMenuCommand.groups(for: .file).flatMap { $0 }.contains(.moveToTrash))

        // キー・編集メニューの口(選択・表示中のフォルダによらず、読み取り専用なら断る)。
        #expect(!fixture.actions.canPerform(.cut))
        #expect(!fixture.actions.canPerform(.paste))
        #expect(!fixture.actions.canPerform(.moveItemHere))
        #expect(!fixture.actions.canPerform(.moveToTrash))
        #expect(!fixture.actions.canPerform(.deleteImmediately))
    }

    @Test("ツリーの ⌘C / ⌘X / ⌘V / ⌥⌘V と右クリックは選ばれている行へ効く。根の行はカット・ゴミ箱に入れるができないが、コピー・ペースト・圧縮はできる(ボリュームはコピーもしない。2026-10-04)")
    func treeEditCommandsActOnSelectedRow() throws {
        let fixture = try Fixture("fb-tree-edit")
        defer { fixture.close() }
        let folder = fixture.entry(try fixture.temporary.directory("shelf/folder"))
        let root = fixture.entry(try fixture.temporary.directory("shelf"))
        let pasteboard = NSPasteboard.withUniqueName()
        fixture.state.operations.pasteboard = pasteboard
        pasteboard.clearContents()
        let actions = fixture.actions
        let row = FileBrowserTreeEditTarget(entry: folder, isRoot: false)
        let rootRow = FileBrowserTreeEditTarget(entry: root, isRoot: true)

        // 選ばれている行が無ければ何もできない(グループの見出し・「最近の項目」)。
        for command in [FileBrowserEditCommand.copy, .cut, .paste] {
            #expect(!actions.canPerformInTree(command, on: nil), "\(command)")
        }
        // ペーストボードが空ならペーストは淡色。
        #expect(!actions.canPerformInTree(.paste, on: rootRow))
        // 根はカットしないが、コピーはできる。ボリュームの行は右ペインと同じくコピーもしない。
        #expect(!actions.canPerformInTree(.cut, on: rootRow))
        #expect(actions.canPerformInTree(.copy, on: rootRow))
        let volume = FileBrowserEntry(
            url: URL(fileURLWithPath: "/", isDirectory: true), displayName: "volume", isDirectory: true, isPackage: false,
            isSymbolicLink: false, isVolume: true, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        #expect(!actions.canPerformInTree(.copy, on: FileBrowserTreeEditTarget(entry: volume, isRoot: true)))
        // ほかの操作は受けない(右ペインの選択へ効く口とは別)。
        #expect(!actions.canPerformInTree(.goUp, on: row))
        // ⌥⌘V「ここに項目を移動」はペーストと同じ条件(2026-10-04 の監査 FBA-7)。ペーストボードが空なので淡色。
        #expect(!actions.canPerformInTree(.moveItemHere, on: row))

        #expect(actions.canPerformInTree(.copy, on: row))
        actions.performInTree(.copy, on: row)
        let copied = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        #expect(copied?.map(\.standardizedFileURL.path) == [folder.url.standardizedFileURL.path])
        #expect(!fixture.state.isCut(folder))
        // 根へもふつうのフォルダへも貼れる。
        #expect(actions.canPerformInTree(.paste, on: rootRow))
        #expect(actions.canPerformInTree(.paste, on: row))
        #expect(actions.canPerformInTree(.moveItemHere, on: rootRow))
        #expect(actions.canPerformInTree(.moveItemHere, on: row))

        #expect(actions.canPerformInTree(.cut, on: row))
        actions.performInTree(.cut, on: row)
        #expect(fixture.state.isCut(folder))

        // 右クリックメニューも同じ条件(根の行はカットだけ淡色)。
        #expect(FileBrowserMenuCommand.groups(for: .tree).joined().contains(.copy))
        #expect(FileBrowserMenuCommand.groups(for: .tree).joined().contains(.cut))
        func menuEnabled(_ command: FileBrowserMenuCommand, _ target: FileBrowserTreeEditTarget) -> Bool {
            command.isEnabled(
                in: FileBrowserMenuContext(
                    kind: .tree, entries: [target.entry], folder: target.entry.url, isTreeRoot: target.isRoot
                ),
                actions: actions
            )
        }
        for command in [FileBrowserMenuCommand.copy, .cut, .paste] {
            #expect(menuEnabled(command, row), "\(command)")
        }
        #expect(menuEnabled(.copy, rootRow))
        #expect(!menuEnabled(.cut, rootRow))
        #expect(menuEnabled(.paste, rootRow))
        // ゴミ箱に入れる・すぐに削除も根の行では淡色。圧縮・エイリアスは根でもできる(元を変えない)。
        for command in [FileBrowserMenuCommand.moveToTrash, .deleteImmediately, .compress, .makeAlias] {
            #expect(menuEnabled(command, row), "\(command)")
        }
        #expect(!menuEnabled(.moveToTrash, rootRow))
        #expect(!menuEnabled(.deleteImmediately, rootRow))
        #expect(menuEnabled(.compress, rootRow))
        #expect(menuEnabled(.makeAlias, rootRow))
        #expect(menuEnabled(.compressHere, rootRow))
        // ただしホームの行は、行き先の親(/Users)へ書けないので「ここに圧縮」とエイリアスだけ淡色(2026-10-04 の監査 FBA-10)。
        // 保存先を選ぶ圧縮はできる。ファイルには触らない(パスの文字列だけで決める)。
        let home = FileBrowserEntry(
            url: FileBrowserListing.realHomeDirectory(), displayName: "home", isDirectory: true, isPackage: false,
            isSymbolicLink: false, isVolume: false, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        let homeRow = FileBrowserTreeEditTarget(entry: home, isRoot: true)
        #expect(!menuEnabled(.compressHere, homeRow))
        #expect(!menuEnabled(.makeAlias, homeRow))
        #expect(menuEnabled(.compressTo, homeRow))
        // 同じフォルダでも根でない(右ペインの行)なら、この判定には掛からない。
        #expect(!FileBrowserActions.isHomeTreeRoot(
            FileBrowserMenuContext(kind: .tree, entries: [home], folder: home.url, isTreeRoot: false)
        ))
        // 右ペインへ出して行う項目も根の行では淡色。
        #expect(menuEnabled(.rename, row))
        #expect(menuEnabled(.quickLook, row))
        for command in [FileBrowserMenuCommand.rename, .quickLook, .editMetadata] {
            #expect(!menuEnabled(command, rootRow), "\(command)")
        }
        // 根ではないが親フォルダの無い行(Volumes の下に並ぶマウントポイント。ここでは `/` で代える)も、右ペインへ出せないので淡色
        // (2026-10-04 の監査: 押せるのに何も起きなかった)。
        let mountPoint = FileBrowserEntry(
            url: URL(fileURLWithPath: "/", isDirectory: true), displayName: "mount", isDirectory: true, isPackage: false,
            isSymbolicLink: false, isVolume: false, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )
        let mountRow = FileBrowserTreeEditTarget(entry: mountPoint, isRoot: false)
        for command in [FileBrowserMenuCommand.rename, .quickLook, .editMetadata] {
            #expect(!menuEnabled(command, mountRow), "\(command)")
        }
        // キーのゴミ箱(⌘⌫ / ⌥⌘⌫)も根の行ではしない。
        #expect(actions.canPerformInTree(.moveToTrash, on: row))
        #expect(actions.canPerformInTree(.deleteImmediately, on: row))
        #expect(!actions.canPerformInTree(.moveToTrash, on: rootRow))
        #expect(!actions.canPerformInTree(.deleteImmediately, on: rootRow))

        // 読み取り専用モードではカット・ペーストは淡色、コピーは使える(右ペインと同じ)。
        fixture.preferences.fileBrowserReadOnly = true
        #expect(actions.canPerformInTree(.copy, on: row))
        #expect(!actions.canPerformInTree(.cut, on: row))
        #expect(!actions.canPerformInTree(.paste, on: rootRow))
    }

    @Test("ツリーの行の「名前を変更」「クイックルック」「メタデータの編集…」は、右ペインを親フォルダへ移してその行を選んでから行う(2026-10-04)")
    func treeRowSelectionActionsRevealInList() async throws {
        let fixture = try Fixture("fb-tree-reveal")
        defer { fixture.close() }
        let shelf = try fixture.temporary.directory("shelf")
        let folder = fixture.entry(try fixture.temporary.directory("shelf/folder"))
        let pictures = fixture.entry(try fixture.imageFolder("shelf/pictures"))
        func perform(_ command: FileBrowserMenuCommand, on entry: FileBrowserEntry) async {
            // ツリーではふつう、右ペインは行のフォルダ自身を表示している。
            fixture.state.navigate(to: entry.url)
            await fixture.state.settle()
            let context = FileBrowserMenuContext(kind: .tree, entries: [entry], folder: entry.url)
            #expect(command.isEnabled(in: context, actions: fixture.actions), "\(command)")
            // 右クリックの項目はこれを呼ぶ(FileBrowserMenuCommand.perform)。
            await fixture.actions.performOnTreeRowInList(command, entry)?.value
        }
        let shelfKey = FileBrowserState.location(of: shelf).selectionKey

        await perform(.rename, on: folder)
        #expect(fixture.state.location.selectionKey == shelfKey)
        #expect(fixture.state.selection == [folder.id])
        #expect(fixture.state.requests.rename?.id == folder.id)

        let before = fixture.state.requests.quickLook
        await perform(.quickLook, on: folder)
        #expect(fixture.state.location.selectionKey == shelfKey)
        #expect(fixture.state.selection == [folder.id])
        #expect(fixture.state.requests.quickLook != nil && fixture.state.requests.quickLook != before)

        await perform(.editMetadata, on: pictures)
        #expect(fixture.state.location.selectionKey == shelfKey)
        #expect(fixture.state.selection == [pictures.id])
        #expect(fixture.welcome.inspectorFocusRequest?.bookID == pictures.url.path)
    }

    @Test("「開く」は開いて何かが起きるときだけ押せる: 1 件なら何でも、複数ならフォルダ・リンクを含まないときだけ(2026-09-19)")
    func openAvailabilityMatchesOpen() throws {
        let fixture = try Fixture("fb-menu-open")
        defer { fixture.close() }
        let folderA = fixture.entry(try fixture.temporary.directory("a"))
        let folderB = fixture.entry(try fixture.temporary.directory("b"))
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let other = fixture.entry(try fixture.archive("other.cbz", number: 2))
        let textURL = fixture.temporary.file("notes.txt")
        try Data("x".utf8).write(to: textURL)
        let text = fixture.entry(textURL)
        let link = FileBrowserEntry(
            url: fixture.temporary.file("link"), displayName: "link", isDirectory: false, isPackage: false,
            isSymbolicLink: true, isVolume: false, fileSize: nil, typeDescription: nil, creationDate: nil, modificationDate: nil
        )

        func enabled(_ entries: [FileBrowserEntry]) -> Bool {
            FileBrowserMenuCommand.open.isEnabled(
                in: FileBrowserMenuContext(kind: .file, entries: entries, folder: nil), actions: fixture.actions
            )
        }
        // 1 件: フォルダ・本・ふつうのファイル(既定のアプリ)・リンク(中へ)のどれでも開ける。
        #expect(enabled([folderA]))
        #expect(enabled([book]))
        #expect(enabled([text]))
        #expect(enabled([link]))
        // 複数: 本とファイルはまとめて開ける。フォルダ・リンクを含むと中へ入れないので淡色(以前は押せて何も起きなかった)。
        #expect(enabled([book, other]))
        #expect(enabled([book, text]))
        #expect(!enabled([folderA, folderB]))
        #expect(!enabled([folderA, book]))
        #expect(!enabled([link, book]))
        #expect(!enabled([]))
        // 淡色の条件と開く側の場合分けは同じもの。
        #expect(fixture.actions.canOpen([folderA, folderB]) == enabled([folderA, folderB]))
    }

    @Test("ビューアで開いている本(とそれを含むフォルダ)は、名前の変更・カット・ゴミ箱が淡色。コピー・圧縮は押せる(2026-09-19)")
    func openBookDisablesChanges() throws {
        let fixture = try Fixture("fb-menu-open-book")
        defer { fixture.close() }
        let shelf = try fixture.temporary.directory("shelf")
        let bookURL = try fixture.archive("shelf/book.cbz")
        let book = fixture.entry(bookURL)
        let folder = fixture.entry(shelf)
        let other = fixture.entry(try fixture.archive("other.cbz", number: 2))
        fixture.openBooks.paths = [bookURL.path]

        func enabled(_ command: FileBrowserMenuCommand, _ entries: [FileBrowserEntry]) -> Bool {
            command.isEnabled(in: FileBrowserMenuContext(kind: .file, entries: entries, folder: nil), actions: fixture.actions)
        }
        for command in [FileBrowserMenuCommand.rename, .cut, .moveToTrash] {
            #expect(!enabled(command, [book]), "\(command)")
            #expect(!enabled(command, [folder]), "含むフォルダ: \(command)")
            #expect(enabled(command, [other]), "ほかの本: \(command)")
        }
        #expect(enabled(.copy, [book]))
        #expect(enabled(.compress, [book]))
        // 名前の編集も始めない(打ち終えてから断られていた)。
        #expect(!fixture.actions.canChange([book]))
    }

    @Test("読めないフォルダを表示している間は、ペースト・新規フォルダが淡色(2026-09-19)")
    func unreadableFolderDisablesWrites() async throws {
        let fixture = try Fixture("fb-menu-unreadable")
        defer { fixture.close() }
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let pasteboard = NSPasteboard.withUniqueName()
        fixture.state.operations.pasteboard = pasteboard
        pasteboard.clearContents()
        pasteboard.writeObjects([book.url as NSURL])
        let readable = try fixture.temporary.directory("readable")
        fixture.state.navigate(to: readable)
        await fixture.state.settle()
        #expect(fixture.actions.canCreateFolder(in: readable))
        #expect(fixture.actions.canPaste(into: readable))

        // 読めないフォルダ(権限が無い)。見つからないフォルダは祖先へ移るので読み込みの失敗にならない。
        let locked = try fixture.temporary.directory("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        fixture.state.navigate(to: locked)
        await fixture.state.settle()
        try #require(fixture.state.loadError != nil)
        #expect(!fixture.actions.canCreateFolder(in: locked))
        #expect(!fixture.actions.canPaste(into: locked))
        #expect(!fixture.actions.canPerform(.moveItemHere))
        // ツリーの行のフォルダ(右ペインと関係しない)には書ける。
        #expect(fixture.actions.canCreateFolder(in: readable))
    }

    @Test("ペーストボードの写しは、このアプリがファイルを書いたときと確かめ直したときに変わる(2026-09-19)")
    func pasteboardSnapshotFollowsWrites() throws {
        let fixture = try Fixture("fb-pasteboard-snapshot")
        defer { fixture.close() }
        let pasteboard = NSPasteboard.withUniqueName()
        fixture.state.operations.pasteboard = pasteboard
        pasteboard.clearContents()
        fixture.state.refreshPasteboardState()
        #expect(!fixture.state.pasteboardHasFiles)
        let book = fixture.entry(try fixture.archive("book.cbz"))
        fixture.actions.copy([book])
        #expect(fixture.state.pasteboardHasFiles)
        pasteboard.clearContents()
        pasteboard.setString("text", forType: .string)
        fixture.state.refreshPasteboardState()
        #expect(!fixture.state.pasteboardHasFiles)
    }

    @Test("「よく使う項目に登録」はフォルダだけ。登録済みなら淡色、シークレットウインドウでも淡色。読み取り専用モードでは押せる")
    func addToFavoriteLocations() throws {
        let fixture = try Fixture("fb-menu-favorite")
        defer { fixture.close() }
        let favorites = FavoriteLocationStore(defaults: fixture.suite.defaults)
        fixture.actions.favoriteLocations = favorites
        let folder = fixture.entry(try fixture.temporary.directory("shelf"))
        let other = fixture.entry(try fixture.temporary.directory("other"))
        let book = fixture.entry(try fixture.archive("book.cbz"))

        func enabled(_ entries: [FileBrowserEntry], kind: FileBrowserMenuKind = .folder) -> Bool {
            FileBrowserMenuCommand.addToFavoriteLocations.isEnabled(
                in: FileBrowserMenuContext(kind: kind, entries: entries, folder: nil), actions: fixture.actions
            )
        }

        #expect(FileBrowserMenuCommand.groups(for: .folder).flatMap { $0 }.contains(.addToFavoriteLocations))
        #expect(FileBrowserMenuCommand.groups(for: .tree).flatMap { $0 }.contains(.addToFavoriteLocations))
        #expect(!FileBrowserMenuCommand.groups(for: .file).flatMap { $0 }.contains(.addToFavoriteLocations))

        fixture.preferences.fileBrowserReadOnly = true
        #expect(enabled([folder]))
        #expect(enabled([folder], kind: .tree))
        #expect(!enabled([folder, book]))

        FileBrowserMenuCommand.addToFavoriteLocations.perform(
            in: FileBrowserMenuContext(kind: .folder, entries: [folder], folder: nil), actions: fixture.actions
        )
        #expect(favorites.contains(folder.url))
        #expect(favorites.items.count == 1)
        // 登録済みなら淡色。まだのものが混ざっていれば押せて、足すのはそのぶんだけ。
        #expect(!enabled([folder]))
        #expect(enabled([folder, other]))
        fixture.actions.addToFavoriteLocations([folder, other])
        #expect(favorites.items.count == 2)
        #expect(!enabled([folder, other]))
    }

    @Test("シークレットウインドウでは「よく使う項目に登録」は淡色")
    func addToFavoriteLocationsInPrivateWindow() throws {
        let fixture = try Fixture("fb-menu-favorite-private", isPrivate: true)
        defer { fixture.close() }
        let favorites = FavoriteLocationStore(defaults: fixture.suite.defaults)
        fixture.actions.favoriteLocations = favorites
        let folder = fixture.entry(try fixture.temporary.directory("shelf"))
        #expect(!fixture.actions.canAddToFavoriteLocations([folder]))
        fixture.actions.addToFavoriteLocations([folder])
        #expect(favorites.items.isEmpty)
    }

    @Test("「コレクションに登録」はライブラリが1つなら1段、「本の書き出し」は3形式。コレクションが増えると並びも変わる")
    func dynamicSubmenus() throws {
        let fixture = try Fixture("fb-menu-dynamic")
        defer { fixture.close() }
        let book = try fixture.archive("book.cbz")
        let target = try #require(fixture.library.collections.libraries.first)
        let context = FileBrowserMenuContext(kind: .file, entries: [fixture.entry(book)], folder: nil)
        let english = Locale(identifier: "en")

        func titles(_ command: FileBrowserMenuCommand) -> [String] {
            (command.dynamicChildren(in: context, actions: fixture.actions, locale: english) ?? []).compactMap {
                if case .item(let title, _, _, _) = $0 { return title }
                if case .submenu(let title, _, _) = $0 { return title }
                return nil
            }
        }

        #expect(titles(.addToCollection) == ["No Collections"])
        // ライブラリが 1 つの間、「コレクションを作成」はサブメニューにしない(選ぶものが無い)。
        #expect(FileBrowserMenuCommand.createCollection.dynamicChildren(in: context, actions: fixture.actions, locale: english) == nil)
        let pending = CollectionStore.makePendingItem(for: book).map { [$0] } ?? []
        #expect(fixture.library.collections.createCollection(name: "Shelf B", in: target, items: pending) != nil)
        #expect(fixture.library.collections.createCollection(name: "Shelf A", in: target, items: pending) != nil)
        #expect(titles(.addToCollection) == ["Shelf A", "Shelf B"])
        #expect(titles(.exportBook) == ["Export This Book as EPUB", "Export This Book as PDF", "Export This Book as CBZ"])
        #expect(FileBrowserMenuCommand.copy.dynamicChildren(in: context, actions: fixture.actions, locale: english) == nil)
        // 「このアプリケーションで開く」の末尾は必ず「その他…」。
        #expect(titles(.openWith).last == "Other…")

        // ライブラリが増えると、「コレクションを作成」は作る先のライブラリを選ぶサブメニューになる(名前は本棚の帯と同じ。
        // 既定のライブラリは表示言語の訳)。「コレクションに登録」もライブラリごとの 2 段になる。
        #expect(fixture.library.collections.createLibrary(name: "Second") != nil)
        #expect(titles(.createCollection) == ["Collection Group", "Second"])
        #expect(titles(.addToCollection) == ["Collection Group", "Second"])
        let menu = NSMenu()
        FileBrowserMenuBuilder.rebuild(menu, for: context, actions: fixture.actions, locale: english)
        let createItem = try #require(menu.items.first { $0.title == "Create Collection" })
        #expect(createItem.submenu?.items.map(\.title) == ["Collection Group", "Second"])
    }

    @Test("AppKit のメニューに組んだ場面で変わる項目は、押すと自分の閉包へ届く(NSObject のメソッドを指さない)")
    func appKitDynamicMenuItemsReachTheirActions() throws {
        // 2026-09-14 の実機検証: 項目の action を `perform(_:)` と名付けていたため NSObject の `performSelector:` と
        // ぶつかり、押しても何も起きなかった。
        let fixture = try Fixture("fb-menu-appkit-selector")
        defer { fixture.close() }
        let book = try fixture.archive("book.cbz")
        let context = FileBrowserMenuContext(kind: .file, entries: [fixture.entry(book)], folder: nil)
        let menu = NSMenu()
        FileBrowserMenuBuilder.rebuild(menu, for: context, actions: fixture.actions, locale: Locale(identifier: "en"))

        let exportItem = try #require(menu.items.first { $0.title == "Export Book" })
        let formats = try #require(exportItem.submenu?.items)
        #expect(formats.count == 3)
        for item in formats {
            let action = try #require(item.action)
            let target = try #require(item.target as? NSObject)
            #expect(!NSObject.instancesRespond(to: action), "\(NSStringFromSelector(action))")
            #expect(target.responds(to: action))
        }
    }

    @Test("右クリックの並びは、上に Finder 由来の項目、下にアプリ固有の項目(FileBrowserMenuCommand.groups のコメント)")
    func appSpecificItemsComeAfterFinderItems() {
        let appSpecific: Set<FileBrowserMenuCommand> = [
            .createCollection, .addToCollection, .editMetadata, .exportBook, .addToSmartLibrary, .autoRename, .secretFolder,
        ]
        for kind in [FileBrowserMenuKind.file, .folder, .tree] {
            let groups = FileBrowserMenuCommand.groups(for: kind)
            // 1 つの群にアプリ固有と Finder 由来を混ぜない。
            for group in groups {
                #expect(group.allSatisfy(appSpecific.contains) || !group.contains(where: appSpecific.contains), "\(kind): \(group)")
            }
            // アプリ固有の群は最後に続けて並ぶ。
            let flags = groups.map { $0.contains(where: appSpecific.contains) }
            if let first = flags.firstIndex(of: true) {
                #expect(flags[first...].allSatisfy { $0 }, "\(kind)")
            }
        }
        // ツリーの行は右ペインのフォルダと同じ項目・同じ並び(2026-10-04、ユーザー要望)。
        #expect(FileBrowserMenuCommand.groups(for: .tree) == FileBrowserMenuCommand.groups(for: .folder))
                // Finder と同じく、情報を見る・名前を変更・圧縮・エイリアスを作成・クイックルックは 1 つの群に並ぶ。
        #expect(FileBrowserMenuCommand.groups(for: .file).contains([.getInfo, .rename, .compress, .extract, .makeAlias, .quickLook]))
        #expect(FileBrowserMenuCommand.groups(for: .folder).contains([.getInfo, .rename, .compress, .makeAlias, .quickLook]))
    }

    @Test("右クリックの「“名前”を取り出す」: アンマウントできるボリューム 1 つだけ、「ゴミ箱に入れる」(⌥ の代わりの項目)の後ろ、外している間は淡色")
    func ejectMenuItem() throws {
        let fixture = try Fixture("fb-menu-eject")
        defer { fixture.close() }
        let english = Locale(identifier: "en")
        // 実在しないマウント先(押さないので触らない)。
        func volume(_ name: String, unmountable: Bool) -> FileBrowserEntry {
            var entry = FileBrowserEntry(
                url: URL(filePath: "/Volumes/\(name)", directoryHint: .isDirectory), displayName: name, isDirectory: true,
                isPackage: false, isSymbolicLink: false, isVolume: true, fileSize: nil, typeDescription: nil,
                creationDate: nil, modificationDate: nil
            )
            entry.isUnmountable = unmountable
            return entry
        }
        func titles(_ context: FileBrowserMenuContext) -> [String] {
            let menu = NSMenu()
            FileBrowserMenuBuilder.rebuild(menu, for: context, actions: fixture.actions, locale: english)
            return menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
        }
        let disk = volume("Disk", unmountable: true)
        for kind in [FileBrowserMenuKind.folder, .tree] {
            var context = FileBrowserMenuContext(kind: kind, entries: [disk], folder: nil)
            context.isTreeRoot = kind == .tree
            let items = titles(context)
            let trash = try #require(items.firstIndex(of: "Move to Trash"))
            #expect(Array(items[trash...].prefix(4)) == ["Move to Trash", "Delete Immediately…", "Eject “Disk”", "-"], "\(kind)")
            #expect(FileBrowserMenuCommand.eject.isEnabled(in: context, actions: fixture.actions))
        }
        // アンマウントできないボリューム・ふつうのフォルダ・複数には出さない。
        let folderURL = fixture.temporary.file("Plain")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let folder = fixture.entry(folderURL)
        for entries in [[volume("Internal", unmountable: false)], [folder], [disk, volume("Other", unmountable: true)]] {
            let context = FileBrowserMenuContext(kind: .folder, entries: entries, folder: nil)
            #expect(!titles(context).contains { $0.hasPrefix("Eject") })
        }
        // 外している間は淡色(押し重ねない)。
        fixture.state.setUnmounting(disk.url.standardizedFileURL.path, true)
        #expect(!FileBrowserMenuCommand.eject.isEnabled(
            in: FileBrowserMenuContext(kind: .folder, entries: [disk], folder: nil), actions: fixture.actions
        ))
        fixture.state.setUnmounting(disk.url.standardizedFileURL.path, false)
        #expect(fixture.actions.canEject([disk]))
    }

    @Test("右クリックの「シークレットフォルダに追加/から外す」: フォルダ 1 つだけ、載っていれば題が「外す」、中のフォルダとシークレットウインドウでは淡色")
    func secretFolderMenuItem() throws {
        let fixture = try Fixture("fb-menu-secret-folder")
        defer { fixture.close() }
        let store = SecretFolderStore(defaults: nil)
        fixture.actions.secretFolderStore = store
        let folder = fixture.temporary.file("秘密")
        let inner = fixture.temporary.file("秘密/下の階")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let book = try fixture.archive("本.cbz")
        let english = Locale(identifier: "en")
        func context(_ urls: [URL]) -> FileBrowserMenuContext {
            FileBrowserMenuContext(kind: .folder, entries: urls.map(fixture.entry), folder: nil)
        }
        #expect(FileBrowserMenuCommand.groups(for: .folder).joined().contains(.secretFolder))
        #expect(FileBrowserMenuCommand.groups(for: .tree).joined().contains(.secretFolder))
        #expect(!FileBrowserMenuCommand.groups(for: .file).joined().contains(.secretFolder))

        #expect(FileBrowserMenuCommand.secretFolder.isEnabled(in: context([folder]), actions: fixture.actions))
        #expect(FileBrowserMenuCommand.secretFolder.title(in: context([folder]), locale: english, actions: fixture.actions)
            == "Add to Secret Folders")
        // ファイル・複数は淡色。
        #expect(!FileBrowserMenuCommand.secretFolder.isEnabled(in: context([book]), actions: fixture.actions))
        #expect(!FileBrowserMenuCommand.secretFolder.isEnabled(in: context([folder, inner]), actions: fixture.actions))

        FileBrowserMenuCommand.secretFolder.perform(in: context([folder]), actions: fixture.actions)
        #expect(store.isListed(folder))
        #expect(FileBrowserMenuCommand.secretFolder.title(in: context([folder]), locale: english, actions: fixture.actions)
            == "Remove from Secret Folders")
        // もうシークレットフォルダの中にあるフォルダは、足しても何も変わらないので淡色。
        #expect(!FileBrowserMenuCommand.secretFolder.isEnabled(in: context([inner]), actions: fixture.actions))
        FileBrowserMenuCommand.secretFolder.perform(in: context([folder]), actions: fixture.actions)
        #expect(store.folders.isEmpty)

        // 元からシークレットウインドウなら淡色(パスを保存する設定。よく使う項目と同じ)。
        let privateFixture = try Fixture("fb-menu-secret-folder-private", isPrivate: true)
        defer { privateFixture.close() }
        privateFixture.actions.secretFolderStore = store
        let privateFolder = privateFixture.temporary.file("秘密")
        try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        let privateContext = FileBrowserMenuContext(kind: .folder, entries: [privateFixture.entry(privateFolder)], folder: nil)
        #expect(!FileBrowserMenuCommand.secretFolder.isEnabled(in: privateContext, actions: privateFixture.actions))
    }

    @Test("右クリックの「クイックルック」はファイル・フォルダ・ツリーの行に出る(空きスペースには出ない)。押すと右クリックした項目を選んで一覧へ頼む")
    func quickLookMenuItem() throws {
        let fixture = try Fixture("fb-menu-quick-look")
        defer { fixture.close() }
        let first = fixture.entry(try fixture.archive("book.cbz"))
        let second = fixture.entry(try fixture.archive("other.cbz"))
        let english = Locale(identifier: "en")
        #expect(FileBrowserMenuCommand.groups(for: .file).joined().contains(.quickLook))
        #expect(FileBrowserMenuCommand.groups(for: .folder).joined().contains(.quickLook))
        // ツリーの行は右ペインへ出してから頼む(2026-10-04。treeRowSelectionActionsRevealInList)。空きスペースには対象が無い。
        #expect(FileBrowserMenuCommand.groups(for: .tree).joined().contains(.quickLook))
        #expect(!FileBrowserMenuCommand.groups(for: .background).joined().contains(.quickLook))

        // 項目の target は弱い参照なので、組む側を生かしておく。
        let menu = NSMenu()
        func item(_ entries: [FileBrowserEntry]) throws -> NSMenuItem {
            FileBrowserMenuBuilder.rebuild(
                menu, for: FileBrowserMenuContext(kind: .file, entries: entries, folder: nil),
                actions: fixture.actions, locale: english
            )
            return try #require(menu.items.first { $0.title == "Quick Look" })
        }
        // 題は Finder(macOS 27)と同じく名前を入れない。
        #expect(try item([first, second]).isEnabled)

        // 押すと、選択の外を右クリックしていてもその項目を選び、一覧へ「出して」と頼む(閉じない)。
        fixture.state.selection = [first.id]
        let before = fixture.state.requests.quickLook
        let pressed = try item([second])
        #expect(pressed.isEnabled)
        #expect(NSApp.sendAction(try #require(pressed.action), to: pressed.target, from: pressed))
        #expect(fixture.state.selection == [second.id])
        let request = try #require(fixture.state.requests.quickLook)
        #expect(request != before && !request.toggles)

        // メニューバーの ⌘Y は開け閉めの頼み。
        fixture.actions.toggleQuickLook()
        #expect(fixture.state.requests.quickLook?.toggles == true)

        // 読み取り専用モードでも使える(何も書き換えない)。
        fixture.preferences.fileBrowserReadOnly = true
        #expect(try item([first]).isEnabled)
    }

    @Test("右クリックの「エイリアスを作成」は一覧(ファイル・フォルダ)だけ。読み取り専用・別のフォルダの項目の混在では淡色、開いている本では押せる")
    func makeAliasMenuItem() throws {
        let fixture = try Fixture("fb-menu-make-alias")
        defer { fixture.close() }
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let elsewhere = fixture.entry(try fixture.archive("sub/other.cbz"))
        #expect(FileBrowserMenuCommand.groups(for: .file).joined().contains(.makeAlias))
        #expect(FileBrowserMenuCommand.groups(for: .folder).joined().contains(.makeAlias))
        // ツリーの行にも出す(右ペインのフォルダと揃える。2026-10-04)。
        #expect(FileBrowserMenuCommand.groups(for: .tree).joined().contains(.makeAlias))
        #expect(!FileBrowserMenuCommand.groups(for: .background).joined().contains(.makeAlias))

        func enabled(_ entries: [FileBrowserEntry]) -> Bool {
            FileBrowserMenuCommand.makeAlias.isEnabled(
                in: FileBrowserMenuContext(kind: .file, entries: entries, folder: nil), actions: fixture.actions
            )
        }
        #expect(enabled([book]))
        #expect(!enabled([book, elsewhere]))
        // 元の項目は変えないので、ビューアで開いている本でも作れる(名前の変更・ゴミ箱は淡色になる)。
        fixture.openBooks.paths = [book.url.path]
        #expect(enabled([book]))
        #expect(!fixture.actions.canChange([book]))
        fixture.preferences.fileBrowserReadOnly = true
        #expect(!enabled([book]))
    }

    @Test("右クリックの「コピー」「このアプリケーションで開く」「ゴミ箱に入れる」のすぐ後ろに、⌥ で入れ替わる項目が付く(見えている項目の数は変わらない)")
    func optionAlternatesFollowTheirPrimaryItems() throws {
        let fixture = try Fixture("fb-menu-alternates")
        defer { fixture.close() }
        let book = try fixture.archive("book.cbz")
        let english = Locale(identifier: "en")

        func alternates(_ kind: FileBrowserMenuKind) -> [String: String] {
            let menu = NSMenu()
            let entries = kind == .background ? [] : [fixture.entry(book)]
            FileBrowserMenuBuilder.rebuild(
                menu, for: FileBrowserMenuContext(kind: kind, entries: entries, folder: nil),
                actions: fixture.actions, locale: english
            )
            var result: [String: String] = [:]
            for (index, item) in menu.items.enumerated() where item.isAlternate {
                #expect(item.keyEquivalentModifierMask == [.option])
                #expect(item.keyEquivalent == menu.items[index - 1].keyEquivalent)
                #expect(!menu.items[index - 1].isAlternate)
                result[menu.items[index - 1].title] = item.title
            }
            // 並びの定義には載せない(⌥ を押していないときの項目の数を変えない)。
            let listed = FileBrowserMenuCommand.groups(for: kind).flatMap { $0 }
            #expect(!listed.contains(.copyPathname) && !listed.contains(.alwaysOpenWith) && !listed.contains(.deleteImmediately))
            return result
        }
        let both = ["Copy": "Copy as Pathname", "Open With": "Always Open With", "Move to Trash": "Delete Immediately…"]
        #expect(alternates(.file) == both)
        #expect(alternates(.folder) == both)
        // ツリーも右ペインのフォルダと同じ(コピー・ゴミ箱は 2026-10-04 から)。
        #expect(alternates(.tree) == both)
        #expect(alternates(.background).isEmpty)

        // 入れ替わる側もサブメニューを持ち、末尾は「その他…」。
        let menu = NSMenu()
        FileBrowserMenuBuilder.rebuild(
            menu, for: FileBrowserMenuContext(kind: .file, entries: [fixture.entry(book)], folder: nil),
            actions: fixture.actions, locale: english
        )
        let always = try #require(menu.items.first { $0.title == "Always Open With" })
        #expect(always.submenu?.items.last?.title == "Other…")
    }

    @Test("環境設定「ライブラリを有効にする」がOFFなら、右クリックにコレクションの項目が無く、操作の入り口でも断る")
    func libraryFeatureOffRemovesCollectionItems() async throws {
        let fixture = try Fixture("fb-menu-library-off")
        defer { fixture.close() }
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let context = FileBrowserMenuContext(kind: .file, entries: [book], folder: nil)
        let english = Locale(identifier: "en")
        func titles() -> [String] {
            let menu = NSMenu()
            FileBrowserMenuBuilder.rebuild(menu, for: context, actions: fixture.actions, locale: english)
            return menu.items.map(\.title)
        }
        #expect(titles().contains("Create Collection") && titles().contains("Add to Collection"))

        fixture.preferences.libraryFeatureEnabled = false
        #expect(!titles().contains("Create Collection") && !titles().contains("Add to Collection"))
        // 区切り線が 2 本続かない(空になった群を残さない)。
        let menu = NSMenu()
        FileBrowserMenuBuilder.rebuild(menu, for: context, actions: fixture.actions, locale: english)
        for (index, item) in menu.items.enumerated() where item.isSeparatorItem {
            #expect(index > 0 && !menu.items[index - 1].isSeparatorItem)
        }
        #expect(!FileBrowserMenuCommand.createCollection.isEnabled(in: context, actions: fixture.actions))
        #expect(fixture.actions.createCollection(from: [book]) == nil)
        let shelf = try #require(fixture.library.collections.libraries.first)
        #expect(fixture.actions.addToCollection([book], collectionID: shelf.id) == nil)
        #expect(fixture.welcome.pendingCreations.isEmpty)
    }

    @Test("「スマートライブラリの対象に追加」はフォルダだけ。登録済み・シークレットウインドウでは淡色、機能がOFFなら項目ごと出ず入り口でも断る")
    func addToSmartLibraryAvailability() throws {
        let fixture = try Fixture("fb-menu-smart-availability")
        defer { fixture.close() }
        let store = SmartLibraryStore(defaults: fixture.suite.defaults)
        fixture.actions.smartLibraryStore = store
        let folder = fixture.entry(try fixture.temporary.directory("shelf"))
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let english = Locale(identifier: "en")
        func enabled(_ entries: [FileBrowserEntry], kind: FileBrowserMenuKind = .folder) -> Bool {
            FileBrowserMenuCommand.addToSmartLibrary.isEnabled(
                in: FileBrowserMenuContext(kind: kind, entries: entries, folder: nil), actions: fixture.actions
            )
        }
        func titles(_ kind: FileBrowserMenuKind, _ entries: [FileBrowserEntry]) -> [String] {
            let menu = NSMenu()
            FileBrowserMenuBuilder.rebuild(
                menu, for: FileBrowserMenuContext(kind: kind, entries: entries, folder: nil), actions: fixture.actions,
                locale: english
            )
            return menu.items.map(\.title)
        }

        #expect(titles(.folder, [folder]).contains("Add to Smart Library Targets"))
        #expect(titles(.tree, [folder]).contains("Add to Smart Library Targets"))
        #expect(!titles(.file, [book]).contains("Add to Smart Library Targets"))
        // 読み取り専用モードでも押せる(ファイルは変わらない)。ファイルが混ざったら・登録済みなら淡色。
        fixture.preferences.fileBrowserReadOnly = true
        #expect(enabled([folder]))
        #expect(!enabled([folder, book]))
        store.addFolder(folder.url)
        #expect(!enabled([folder]))
        store.removeFolder(id: try #require(store.folders.first).id)

        fixture.preferences.smartLibraryFeatureEnabled = false
        #expect(!titles(.folder, [folder]).contains("Add to Smart Library Targets"))
        #expect(!titles(.tree, [folder]).contains("Add to Smart Library Targets"))
        #expect(!enabled([folder]))
        #expect(fixture.actions.addToSmartLibrary([folder]) == nil)
        // 区切り線が 2 本続かない(空になった群を残さない)。
        let menu = NSMenu()
        FileBrowserMenuBuilder.rebuild(
            menu, for: FileBrowserMenuContext(kind: .folder, entries: [folder], folder: nil), actions: fixture.actions,
            locale: english
        )
        for (index, item) in menu.items.enumerated() where item.isSeparatorItem {
            #expect(index > 0 && !menu.items[index - 1].isSeparatorItem)
        }
        #expect(store.folders.isEmpty)

        let privateFixture = try Fixture("fb-menu-smart-private", isPrivate: true)
        defer { privateFixture.close() }
        // actions は弱く持つので、手元でも持っておく(持たないとすぐ解放され、下の確かめが「ストアが無い」で淡色になっていた)。
        let privateStore = SmartLibraryStore(defaults: privateFixture.suite.defaults)
        privateFixture.actions.smartLibraryStore = privateStore
        defer { withExtendedLifetime(privateStore) {} }
        let privateFolder = privateFixture.entry(try privateFixture.temporary.directory("shelf"))
        #expect(!FileBrowserMenuCommand.addToSmartLibrary.isEnabled(
            in: FileBrowserMenuContext(kind: .folder, entries: [privateFolder], folder: nil), actions: privateFixture.actions
        ))
        #expect(privateFixture.actions.addToSmartLibrary([privateFolder]) == nil)
    }

    @Test("「スマートライブラリの対象に追加」は本が並ぶフォルダを足して知らせ、画像フォルダ(1 冊の本)は足さずに伝える")
    func addToSmartLibraryAddsOnlyNonBookFolders() async throws {
        let fixture = try Fixture("fb-menu-smart-add")
        defer { fixture.close() }
        let store = SmartLibraryStore(defaults: fixture.suite.defaults)
        fixture.actions.smartLibraryStore = store
        let shelfURL = try fixture.temporary.directory("shelf")
        _ = try fixture.archive("shelf/book.cbz")
        let shelf = fixture.entry(shelfURL)
        let imageFolder = fixture.entry(try fixture.imageFolder("pages"))

        await fixture.actions.addToSmartLibrary([imageFolder])?.value
        #expect(store.folders.isEmpty)
        let locale = fixture.preferences.effectiveLocale
        let refused = SmartLibraryTargetAdding.Result(added: [], refusedBooks: [imageFolder.url])
        #expect(refused.message(locale: locale)?.contains("pages") == true)
        #expect(fixture.state.toast.message == refused.message(locale: locale))

        await fixture.actions.addToSmartLibrary([shelf, imageFolder])?.value
        #expect(store.folders.map(\.path) == [PlaceKey.trimmingTrailingSlashes(shelfURL.standardizedFileURL.path)])
        #expect(fixture.presenter.problems.isEmpty)
        // 足したことと、足さなかった理由の両方を言う。
        #expect(fixture.state.toast.message
            == SmartLibraryTargetAdding.Result(added: [shelfURL], refusedBooks: [imageFolder.url]).message(locale: locale))
        // 足したフォルダは登録済み ―― 画像フォルダは残っているので、2 つを選べばまだ押せる。
        #expect(!fixture.actions.canAddToSmartLibrary([shelf]))

        let secretURL = try fixture.temporary.directory("secret-shelf")
        await Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher([secretURL.path])) {
            await fixture.actions.addToSmartLibrary([fixture.entry(secretURL), imageFolder])?.value
        }
        #expect(store.folders.count == 1)
        #expect(fixture.state.toast.message == SmartLibraryTargetAdding.Result(
            added: [], refusedBooks: [imageFolder.url], refusedSecret: [secretURL]).message(locale: locale))
    }

    @Test("本のフォルダとシークレットフォルダを混ぜて断ったとき、理由ごとに分けて言う(2026-10-04 のレビューの R6-5)")
    func smartTargetRefusalSeparatesBooksFromSecretFolders() {
        let locale = Locale(identifier: "en")
        let secret = URL(fileURLWithPath: "/架空/秘密", isDirectory: true)
        let books = [URL(fileURLWithPath: "/架空/pages", isDirectory: true)]
        let result = SmartLibraryTargetAdding.Result(added: [], refusedBooks: books, refusedSecret: [secret])
        #expect(result.message(locale: locale) == "“pages” is a book, so it can’t be a target folder.\n"
            + "“秘密” is in a secret folder, so it wasn’t added to the smart library.")
        #expect(SmartLibraryTargetAdding.Result(added: [], refusedBooks: []).message(locale: locale) == nil)
        // トーストに出す文なので、日本語の名前は「」で括る(docs/09「ダイアログとシートの作法」)。
        let japanese = SmartLibraryTargetAdding.Result(
            added: [], refusedBooks: books, refusedSecret: [secret], notResponding: books, unusable: [(secret, .missing)]
        ).message(locale: Locale(identifier: "ja"))
        #expect(japanese?.contains("“") == false && japanese?.split(separator: "\n").count(where: { $0.contains("「") }) == 4)
    }

    @Test("「パス名をコピー」はパスを文字列で載せる(複数なら 1 行に 1 つ)。読み取り専用でも使え、ペーストは淡色になる")
    func copyPathnames() throws {
        let fixture = try Fixture("fb-copy-pathname")
        defer { fixture.close() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        fixture.state.operations.pasteboard = pasteboard
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let folder = fixture.entry(try fixture.temporary.directory("folder"))
        fixture.preferences.fileBrowserReadOnly = true

        fixture.actions.copy([book])
        #expect(fixture.state.operations.canPaste)
        fixture.actions.copyPathnames([book, folder])
        #expect(pasteboard.string(forType: .string) == book.url.path + "\n" + folder.url.path)
        #expect(!fixture.state.operations.canPaste)

        #expect(FileBrowserOperations.pathnames(of: [URL(fileURLWithPath: "/tmp/qoo-sample/dir", isDirectory: true)])
                == "/tmp/qoo-sample/dir")
        #expect(FileBrowserOperations.pathnames(of: [URL(fileURLWithPath: "/", isDirectory: true)]) == "/")
        #expect(FileBrowserEditCommand.forKey(keyCode: 8, flags: [.command, .option]) == .copyPathname)
        #expect(FileBrowserEditCommand.forKey(keyCode: 8, flags: [.command]) == nil)
        #expect(FileBrowserEditCommand.forKey(keyCode: 51, flags: [.command]) == .moveToTrash)
        #expect(FileBrowserEditCommand.forKey(keyCode: 51, flags: [.command, .option]) == .deleteImmediately)
    }

    @Test("「常にこのアプリケーションで開く」は書けた項目だけ開き、書けなかったことは知らせる。読み取り専用では何もしない")
    func alwaysOpenWith() async throws {
        let fixture = try Fixture("fb-always-open-with")
        defer { fixture.close() }
        let first = fixture.entry(try fixture.archive("first.cbz"))
        let second = fixture.entry(try fixture.archive("second.cbz"))
        let application = URL(fileURLWithPath: "/System/Applications/Preview.app", isDirectory: true)
        struct Refused: Error {}
        // 閉包が書き換える値は箱に入れる(`@MainActor` の閉包は Sendable。捕まえた変数の書き換えは CI のコンパイラが断る)。
        @MainActor final class Record {
            var asked: [URL] = []
            var opened: [FileBrowserEntry] = []
        }
        let record = Record()

        let task = fixture.actions.alwaysOpen(
            [first, second], withApplicationAt: application,
            setDefault: { app, file in
                #expect(app == application)
                record.asked.append(file)
                if file == second.url { throw Refused() }
            },
            thenOpen: { record.opened = $0 }
        )
        await task?.value
        #expect(record.asked == [first.url, second.url])
        #expect(record.opened.map(\.url) == [first.url])
        #expect(fixture.presenter.problems.count == 1)

        fixture.preferences.fileBrowserReadOnly = true
        #expect(!fixture.actions.canAlwaysOpenWith([first]))
        #expect(fixture.actions.alwaysOpen(
            [first], withApplicationAt: application, setDefault: { _, _ in Issue.record("read-only") }, thenOpen: { _ in }
        ) == nil)
    }

    @Test("「本ではありません」の説明は 1 文だけ(ダイアログの作法。2026-10-24 にコレクションのときの 2 文目を外した)")
    func noBooksMessageIsOneSentence() {
        let english = Locale(identifier: "en")
        let collection = FileBrowserActions.noBooksProblem(names: ["Folder"], forCollection: true, locale: english)
        let single = FileBrowserActions.noBooksProblem(names: ["Folder"], forCollection: false, locale: english)
        #expect(collection.title == "“Folder” isn’t a book.")
        #expect(collection.message == "Archives, PDF and EPUB files, and folders of images can be books.")
        #expect(single.message == collection.message)
        #expect(FileBrowserActions.noBooksProblem(names: ["a", "b"], forCollection: false, locale: english).title
                == "The selected items aren’t books.")
    }

    // MARK: - ウインドウのタイトル

    @Test("本を開いていないウインドウのタイトルは、ファイルブラウザならフォルダ、本棚ならコレクションかライブラリの名前")
    func welcomeWindowTitles() {
        let folder = URL(fileURLWithPath: "/tmp/qoo-title/Sample Shelf", isDirectory: true)
        let name = WindowTitle.folderName(folder, computerTitle: "Computer", startupVolumeName: "Startup")
        #expect(name == "Sample Shelf")
        #expect(WindowTitle.folderName(nil, computerTitle: "Computer") == "Computer")
        #expect(WindowTitle.folderName(URL(fileURLWithPath: "/"), computerTitle: "Computer", startupVolumeName: "Startup") == "Startup")
        #expect(WindowTitle.welcome(mode: .browser, folderName: name, libraryName: "Library", collectionName: "Shelf") == name)
        #expect(WindowTitle.welcome(mode: .shelf, folderName: name, libraryName: "Library", collectionName: "Shelf") == "Shelf")
        #expect(WindowTitle.welcome(mode: .shelf, folderName: name, libraryName: "Library", collectionName: nil) == "Library")
        #expect(WindowTitle.welcome(mode: .shelf, folderName: name, libraryName: nil, collectionName: nil) == "qooViewer")
    }

    // MARK: - 選んだとき

    @Test("「コレクションを作成」はドロップと同じ振り分けで名前の入力待ちを積む。本にならないものだけなら伝える")
    func createCollectionQueuesPendingCreations() async throws {
        let fixture = try Fixture("fb-create-collection")
        defer { fixture.close() }
        let loose = try fixture.archive("loose.cbz", number: 1)
        let shelfBook = try fixture.archive("Shelf/01.cbz", number: 2)
        let shelf = shelfBook.deletingLastPathComponent()

        await fixture.actions.createCollection(from: [fixture.entry(loose), fixture.entry(shelf)])?.value
        #expect(fixture.welcome.pendingCreations.count == 2)
        #expect(fixture.welcome.pendingCreations.first?.books == [loose])
        #expect(fixture.welcome.pendingCreations.last?.defaultName == "Shelf")
        #expect(fixture.welcome.pendingCreations.map(\.fromDrop) == [true, true])
        // 作る先を選ばなければ、本棚で選んでいるライブラリ(nil)。
        #expect(fixture.welcome.pendingCreations.map(\.libraryID) == [nil, nil])
        #expect(fixture.presenter.problems.isEmpty)

        // サブメニューでライブラリを選んだときは、積んだ全部がそのライブラリ宛てになる。
        fixture.welcome.pendingCreations = []
        let second = try #require(fixture.library.collections.createLibrary(name: "Second"))
        await fixture.actions.createCollection(from: [fixture.entry(loose), fixture.entry(shelf)], libraryID: second.id)?.value
        #expect(fixture.welcome.pendingCreations.map(\.libraryID) == [second.id, second.id])

        fixture.welcome.pendingCreations = []
        let empty = try fixture.temporary.directory("empty")
        await fixture.actions.createCollection(from: [fixture.entry(empty)])?.value
        #expect(fixture.welcome.pendingCreations.isEmpty)
        #expect(fixture.presenter.problems.count == 1)
    }

    @Test("「コレクションに登録」は棚を中の本へ展開して足し、同じ本は二重に入れない")
    func addToCollectionExpandsShelves() async throws {
        let fixture = try Fixture("fb-add-to-collection")
        defer { fixture.close() }
        let first = try fixture.archive("Shelf/01.cbz", number: 1)
        let second = try fixture.archive("Shelf/02.cbz", number: 2)
        let shelf = first.deletingLastPathComponent()
        let target = try #require(fixture.library.collections.libraries.first)
        let firstItem = try #require(CollectionStore.makePendingItem(for: first))
        let collection = try #require(fixture.library.collections.createCollection(
            name: "Shelf", in: target, items: [firstItem]
        ))

        let locale = fixture.preferences.effectiveLocale
        await fixture.actions.addToCollection([fixture.entry(shelf)], collectionID: collection.id)?.value
        #expect(fixture.presenter.problems.isEmpty)
        let items = { fixture.library.collections.items(in: collection, sort: .nameAscending) }
        #expect(Set(items().map(\.bookID)) == [first.path, second.path])
        // 登録の後に知らせが出る(棚の 2 冊のうち 1 冊は入っていた)。
        #expect(fixture.state.toast.message == CollectionBookAdding.Result(
            addedTitles: ["02"], requestedCount: 2, collectionName: "Shelf"
        ).message(locale: locale))
        await fixture.actions.addToCollection([fixture.entry(second)], collectionID: collection.id)?.value
        #expect(items().count == 2)
        #expect(fixture.state.toast.message == CollectionBookAdding.Result(
            addedTitles: [], requestedCount: 1, collectionName: "Shelf"
        ).message(locale: locale))
    }

    @Test("本と本でないものを一緒に選ぶと、登録でも作成でも、本でないものの数を知らせる(ホームへのドロップと同じ文。2027-01-01)")
    func mixedSelectionsSayWhatWasNotABook() async throws {
        let fixture = try Fixture("fb-mixed-collection")
        defer { fixture.close() }
        let first = try fixture.archive("01.cbz", number: 1)
        let second = try fixture.archive("02.cbz", number: 2)
        let empty = try fixture.temporary.directory("empty")
        let target = try #require(fixture.library.collections.libraries.first)
        let firstItem = try #require(CollectionStore.makePendingItem(for: first))
        let collection = try #require(fixture.library.collections.createCollection(name: "Shelf", in: target, items: [firstItem]))
        let locale = fixture.preferences.effectiveLocale
        let skipped = WelcomeDropHandling.skippedMessage(1, locale: locale)

        await fixture.actions.addToCollection([fixture.entry(second), fixture.entry(empty)], collectionID: collection.id)?.value
        #expect(fixture.library.collections.items(in: collection).count == 2)
        #expect(fixture.state.toast.message == CollectionBookAdding.Result(
            addedTitles: ["02"], requestedCount: 1, collectionName: "Shelf"
        ).message(locale: locale) + " " + skipped)

        await fixture.actions.createCollection(from: [fixture.entry(second), fixture.entry(empty)])?.value
        #expect(fixture.welcome.pendingCreations.map(\.books) == [[second]])
        #expect(fixture.state.toast.message == skipped)
        #expect(fixture.presenter.problems.isEmpty)
    }

    @Test("名前の欄を変えずに確定したら(前後の空白だけの違いも)、何も始めない")
    func unchangedNameStartsNothing() async throws {
        let fixture = try Fixture("fb-unchanged-name")
        defer { fixture.close() }
        for name in ["book.cbz", " spaced.cbz"] {
            let entry = fixture.entry(try fixture.archive(name))
            for typed in [name, name == name.trimmed ? " \(name) " : name] {
                fixture.state.operations.rename(entry, to: typed)
                #expect(!fixture.state.operations.isBusy)
            }
            #expect(FileManager.default.fileExists(atPath: entry.url.path))
        }
        #expect(fixture.presenter.problems.isEmpty)
    }

    @Test("「本の書き出し」は、保存先を選ぶとその本のシートを出す。取り消せば出さない")
    func exportsFromTheFileBrowser() async throws {
        let fixture = try Fixture("fb-export")
        defer { fixture.close() }
        let book = fixture.entry(try fixture.archive("book.cbz"))
        let output = try fixture.temporary.directory("out")
        let responder = ScriptedSheetResponder(replies: [.cancel, .choose([output])])
        SheetScripting.$responder.withValue(responder) { fixture.actions.exportBook([book], format: .epub) }
        #expect(await eventuallyHere { responder.presentations.count == 1 })
        #expect(fixture.state.bookSheet == nil)
        SheetScripting.$responder.withValue(responder) { fixture.actions.exportBook([book], format: .epub) }
        #expect(await eventuallyHere { fixture.state.bookSheet != nil })
        let sheet = try #require(fixture.state.bookSheet)
        #expect(sheet.book.id == book.url.path && sheet.format == .epub)
        #expect(sheet.destination.url.path == output.path)
    }

    @Test("「コレクションに登録」のメニューは本棚と同じ並び順で、同期しているコレクションに印が付く")
    func contextMenuFollowsTheShelfOrder() throws {
        let fixture = try Fixture("fb-collection-menu")
        defer { fixture.close() }
        let store = fixture.library.collections
        let target = try #require(store.libraries.first)
        for name in ["B", "A", "C"] { _ = store.createCollection(name: name, in: target, items: []) }
        for sort in [ItemSortOption.nameAscending, .nameDescending] {
            var cache: CollectionMenuCache?
            let menu = CollectionMenuLibrary.libraries(in: store, sort: sort, locale: Locale(identifier: "en"), cache: &cache)
            #expect(menu.map(\.id) == store.libraries.map(\.id))
            #expect(menu.first?.collections.map(\.name) == store.collections(in: target, sort: sort).map(\.name))
            #expect(menu.first?.syncedCollectionIDs.isEmpty == true)
        }
    }

    @Test("「コレクションに登録」の知らせは、1 冊なら名前・複数なら冊数・入っていた本があればそれも伝える")
    func addedToCollectionMessageWording() {
        let ja = Locale(identifier: "ja")
        func message(_ titles: [String], of requested: Int) -> String {
            CollectionBookAdding.Result(
                addedTitles: titles, requestedCount: requested, collectionName: "Shelf"
            ).message(locale: ja)
        }
        #expect(message(["Book"], of: 1) == "「Book」をコレクション「Shelf」に登録しました")
        #expect(message(["A", "B", "C"], of: 3) == "3 冊をコレクション「Shelf」に登録しました")
        #expect(message(["A"], of: 3) == "3 冊のうち 1 冊をコレクション「Shelf」に登録しました(残りは登録済みです)")
        #expect(message([], of: 2) == "すでにコレクション「Shelf」に登録されています")
    }

    @Test("シークレットウインドウでは、コレクションにもメタデータにも手を付けない")
    func privateWindowDoesNotWriteLibraryData() async throws {
        let fixture = try Fixture("fb-private-library", isPrivate: true)
        defer { fixture.close() }
        let book = try fixture.archive("book.cbz")
        #expect(fixture.actions.createCollection(from: [fixture.entry(book)]) == nil)
        #expect(fixture.actions.editMetadata([fixture.entry(book)]) == nil)
        #expect(fixture.welcome.pendingCreations.isEmpty)
        #expect(fixture.welcome.inspectorFocusRequest == nil)
        #expect(!fixture.welcome.isInspectorShown)
    }

    @Test("「メタデータの編集…」は書庫ならその場で、画像フォルダは調べてから、その項目を選んでインスペクタを出す。棚のフォルダは本ではないと伝える")
    func editMetadataResolvesImageFolders() async throws {
        let fixture = try Fixture("fb-edit-metadata")
        defer { fixture.close() }
        let book = try fixture.archive("book.cbz")
        #expect(fixture.actions.editMetadata([fixture.entry(book)]) == nil)
        #expect(fixture.welcome.isInspectorShown)
        #expect(fixture.welcome.inspectorFocusRequest?.bookID == book.path)
        #expect(fixture.state.selection == [fixture.entry(book).id])
        #expect(fixture.state.bookSheet == nil)

        // 頼みは、その本の欄だけが拾える。
        #expect(!fixture.welcome.takeInspectorFocusRequest(for: "/elsewhere/other.cbz"))
        #expect(fixture.welcome.takeInspectorFocusRequest(for: book.path))
        #expect(fixture.welcome.inspectorFocusRequest == nil)

        let folder = try fixture.imageFolder("pictures")
        await fixture.actions.editMetadata([fixture.entry(folder)])?.value
        #expect(fixture.welcome.inspectorFocusRequest?.bookID == folder.path)
        #expect(fixture.state.selection == [fixture.entry(folder).id])

        fixture.welcome.isInspectorShown = false
        #expect(fixture.welcome.inspectorFocusRequest == nil)
        let shelf = try fixture.archive("Shelf/01.cbz").deletingLastPathComponent()
        await fixture.actions.editMetadata([fixture.entry(shelf)])?.value
        #expect(!fixture.welcome.isInspectorShown)
        #expect(fixture.welcome.inspectorFocusRequest == nil)
        #expect(fixture.presenter.problems.count == 1)
    }

    // MARK: - このアプリケーションで開く

    @Test("候補は既定のアプリが先頭、残りは名前順。同じアプリの複製と qooViewer 自身は除く")
    func openWithCandidatesAreArranged() {
        func app(_ path: String, _ name: String, _ id: String?) -> OpenWithApplications.Candidate {
            .init(url: URL(fileURLWithPath: path), name: name, bundleIdentifier: id)
        }
        let preview = app("/System/Applications/Preview.app", "Preview", "com.apple.Preview")
        let copy = app("/opt/copies/Preview.app", "Preview", "com.apple.Preview")
        let zeta = app("/Applications/Zeta.app", "Zeta", "example.zeta")
        let alpha = app("/Applications/alpha.app", "alpha", "example.alpha")
        let me = app("/Applications/qooViewer.app", "qooViewer", "example.me")
        let noID = app("/Applications/Old.app", "Old", nil)

        let arranged = OpenWithApplications.arrange(
            [zeta, copy, preview, me, alpha, noID], default: preview, excludingBundleIdentifier: "example.me"
        )
        #expect(arranged.map(\.name) == ["Preview", "alpha", "Old", "Zeta"])
        #expect(arranged.map(\.isDefault) == [true, false, false, false])
        #expect(arranged.first?.url == preview.url)

        // 既定のアプリが qooViewer 自身なら、先頭に既定は来ない。
        let withoutDefault = OpenWithApplications.arrange([alpha, me], default: me, excludingBundleIdentifier: "example.me")
        #expect(withoutDefault.map(\.name) == ["alpha"])
        #expect(withoutDefault.allSatisfy { !$0.isDefault })
    }

    @Test("候補は種類の決まる単位で覚え、種類は名前だけで決める(ファイルに触らない。監査 11)")
    func openWithCacheKeys() {
        func key(_ path: String, directory: Bool = false, package: Bool = false) -> String {
            OpenWithApplications.cacheKey(for: URL(fileURLWithPath: path), isDirectory: directory, isPackage: package)
        }
        func type(_ path: String, directory: Bool = false, package: Bool = false) -> UTType {
            OpenWithApplications.contentType(for: URL(fileURLWithPath: path), isDirectory: directory, isPackage: package)
        }
        #expect(key("/x/a.CBZ") == key("/y/b.cbz"))
        // 拡張子の無いファイルはどれも同じ種類(.data)で引くので、パスごとには覚えない。
        #expect(key("/x/README") == key("/y/README"))
        #expect(type("/x/README") == .data)
        #expect(key("/x/folder", directory: true) != key("/x/folder"))
        // 中へ入れるフォルダは名前に . があってもフォルダ。パッケージは拡張子の種類。
        #expect(key("/x/vol.1", directory: true) == key("/x/folder", directory: true))
        #expect(type("/x/vol.1", directory: true) == .folder)
        #expect(type("/Applications/Safari.app", directory: true, package: true).conforms(to: .application))
        // どれも存在しないパス。種類を決めるのにファイルは要らない。
        #expect(type("/x/a.pdf") == .pdf)
    }
}
