import AppKit
import SwiftUI
import Testing

@testable import qooViewer

/// 設定の全画面・道具のウインドウ・シートと吹き出しの中身に、出るべきものが出ること(2026-12-28)。
///
/// シートと吹き出しは中身だけを載せる(本当に出すと、親が透明でも利用者の画面に見えてしまう ―― docs/02「テストのウインドウ」)。
@MainActor
@Suite(.serialized)
struct ToolSurfaceTests {
    // MARK: - 設定

    /// 画面ごとの見出しと操作できるもの(上から)。**設定を足した・消した・名前を変えたら、ここも直す**。
    private static let settings: [SettingsPane: [String]] = [
        .general: [
            "Language", "Display Language", "Home", "Enable File Browser", "Enable Smart Library", "Enable Collections", "On Launch",
            "Start in Private Mode", "Reopen the Book You Were Last Reading", "Start in Full Screen", "Windows & Tabs",
            "Quit When the Last Window Closes", "Confirm Before Closing a Window with Several Tabs", "Side Panel",
            "Enable Side Panel", "Panel Position", "Require a Double-Click to Open or Move Into Folders", "Sort Order",
            "Move Between Books in the Browser's Sort Order", "Saved Data", "Books to Keep Data For", "History",
            "Recent Files to Keep", "Updates", "Check for Updates Automatically", "Download and Install Updates Automatically"
        ],
        .appearance: [
            "Windows", "Use a Separate Appearance for Private Windows", "Private Window Title Prefix", "Emoji & Symbols",
            "App", "Appearance Mode", "Title Bar Color", "Viewer", "Background Color", "Panels",
            "Page List Panel, Frosted Glass 100% · Color 0%", "Toolbar, Frosted Glass 100% · Color 0%",
            "Progress Bar, Frosted Glass 100% · Color 0%", "Side Panel, Frosted Glass 100% · Color 0%",
            "Home, Frosted Glass 100% · Color 0%", "Other Panels, Frosted Glass 100% · Color 0%"
        ],
        .fileBrowser: [
            "File Operations", "Read-Only", "Show Warning Before Changing an Extension", "Auto Rename Settings…", "Drag and Drop",
            "When Items Are Dropped from Other Apps", "Opening Image Folders", "Double-Click or Return", "Opening Image Files",
            "What to Open", "When the File Browser Opens", "Folder to Show First", "Sorting", "Keep Folders on Top", "Icon View",
            "Make Thumbnails for Videos", "Tree", "Expand the Tree to the Current Folder", "Sort Subfolders Like the List",
            "Show Network in the Tree", "Compression", "Format of Compressed Files", "Show in File Browser", "While a Book Is Open"
        ],
        .smartLibrary: [
            "Authors", "Use Only the First Author", "Icon View", "Cover Shape", "Fit to Shape", "Keep When Cropping"
        ],
        .library: [
            "Clicking", "Open Items with a Single Click", "On Launch", "Offer to Remove Books That Are No Longer There"
        ],
        .opening: [
            "Opening a New Book", "Reading Direction", "Spread or Single Page", "Display Mode", "Reopening a Book", "Start Page",
            "Opening Another Book", "From Finder", "From History"
        ],
        .rendering: [
            "Display", "Maximum Upscale for Images Smaller Than the Window", "Maximum Pinch Zoom on a Trackpad", "Image Quality",
            "Interpolation Quality", "Loupe", "Magnification", "Diameter"
        ],
        .reading: [
            "Page Turning", "At the First Page", "At the Last Page", "Trackpad Flicks Turn Pages", "Scrolling",
            "Invert Two-Finger Scrolling", "Pointer", "Hide the Pointer While You Are Not Moving It", "Delay Before Hiding",
            "Slideshow", "Interval", "Bookmarks in Spread View", "Target Page", "Thumbnail Preview", "Delay Before Showing",
            "Preview Size"
        ],
        .layout: [
            "Spread Display", "Single-Page Threshold (Width ÷ Height)", "Opening a Book Without Layout Data", "Auto-Layout",
            "Export by Format", "EPUB, Ask Each Time", "PDF, Ask Each Time", "CBZ, Ask Each Time",
            "Exporting the Book You Are Reading", "Afterwards"
        ],
        .keyboard: [
            "Keyboard"
        ],
        .mouse: [
            "Mouse"
        ],
        .modeInput: [
            "Display Mode", "Display Mode to Configure", "Keyboard", "Mouse", "Mouse Wheel", "When Scrolling Is Possible",
            "Scrolling", "Distance per Scroll Step"
        ],
        .cache: [
            "Memory", "Page Images Kept in Memory", "Nested Archives Kept in Memory", "Preloading", "Pages to Preload on Each Side",
            "Preload Previews for Visible Thumbnails", "Page Thumbnails", "Cache Page Thumbnails on Disk", "Maximum Size",
            "File Browser Thumbnails", "Cache File Browser Thumbnails on Disk", "Disk Usage", "Delete"
        ],
        .access: [
            "Granted Folders", "Add Folder…"
        ],
        .secretFolders: [
            "Secret Folders", "Add Folder…", "Opening", "Always Open in a Private Window", "Open In",
            "While a Book in a Secret Folder Is Shown", "Appearance Settings…"
        ],
        .dataTransfer: [
            "Saved Data", "Import Saved Data…", "Export Saved Data…", "Collection Covers", "Import Collection Covers…",
            "Export Collection Covers…"
        ],
        .reset: [
            "Clean Up", "Delete Saved Data…", "Delete History…", "Delete All Data…"
        ],
    ]

    /// 名前が同じものがいくつも並ぶだけのボタンと、値を変えるまで隠してある矢印(Reset。隠したものが木に出るかは、組み立ての時機で変わる)。
    private static let repeatedNames: Set<String> = ["More Information", "Add", "Remove This Key", "Remove This Trigger", "Reset to Defaults", "Reset", ""]

    @Test("設定の全画面: 見出しと操作できるものが、決めたとおりに並ぶ", arguments: SettingsPane.allCases)
    func settingsPane(pane: SettingsPane) async throws {
        let window = try WindowHarness(label: "settings", size: NSSize(width: 800, height: 2600))
        defer { window.close() }
        window.show(pane.destination)
        let expected = try #require(Self.settings[pane])
        try await window.waitForScreen("\(expected) と違う") { screen in
            var names: [String] = []
            var label = ""
            for element in screen {
                if element.role == kAXStaticTextRole { label = element.text }
                guard element.isButton || ["AXHeading", kAXSliderRole, kAXTextFieldRole].contains(element.role) else { continue }
                // 選ぶボタンの文字は今の値なので、同じ行の題で見る。
                let name = element.role == kAXMenuButtonRole && element.text != "Add" ? label : element.text
                if !Self.repeatedNames.contains(name), !names.contains(name) { names.append(name) }
            }
            return names == expected
        }
    }

    @Test("どの操作も、キーボード・マウス・表示モード別のどれかの設定画面で割り当てられる")
    func everyActionIsAssignable() async throws {
        func texts(_ content: some View, _ isReady: ([WindowHarness.Element]) -> Bool) async throws -> Set<String> {
            let window = try WindowHarness(label: "settings", size: NSSize(width: 800, height: 2600))
            defer { window.close() }
            window.show(content)
            return Set(try await window.waitForScreen("並ばない", isReady).texts)
        }
        var shown: Set<String> = []
        for pane in [SettingsPane.keyboard, .mouse, .modeInput] {
            shown.formUnion(try await texts(pane.destination) { $0.buttonCount("Add") > 5 })
        }
        let actions = ViewerAction.allCases.filter { $0 != .none }
        let names = try await texts(VStack { ForEach(actions, id: \.self) { Text($0.titleKey) } }) { $0.texts.contains("Move Left") }
            .subtracting(["", "window"])
        try #require(names.count >= actions.count)
        let missing = names.subtracting(shown)
        #expect(missing.isEmpty)
    }

    @Test("設定のスイッチを押すと、その設定が替わる")
    func togglesWriteTheSetting() async throws {
        let window = try WindowHarness(label: "settings", size: NSSize(width: 800, height: 2600))
        defer { window.close() }
        window.show(SettingsPane.general.destination)
        let preferences = window.preferences
        // 名前は読み上げの木から、押すのは同じ順に並ぶスイッチそのもの(`WindowHarness.press` のコメント)。
        let names = try await window.waitForScreen("スイッチが並ばない") { screen in
            screen.contains { $0.role == kAXCheckBoxRole } && screen.count { $0.role == kAXCheckBoxRole } == window.views(NSSwitch.self).count
        }.filter { $0.role == kAXCheckBoxRole }.map(\.text)
        let switches = window.views(NSSwitch.self)
        for (name, setting) in [
            ("Enable File Browser", \AppPreferences.fileBrowserFeatureEnabled), ("Enable Smart Library", \.smartLibraryFeatureEnabled),
            ("Enable Collections", \.libraryFeatureEnabled), ("Enable Side Panel", \.sidePanelFeatureEnabled),
        ] {
            #expect(preferences[keyPath: setting], "\(name)")
            switches[try #require(names.firstIndex(of: name))].performClick(nil)
            #expect(await eventuallyHere { !preferences[keyPath: setting] }, "\(name)")
        }
    }

    /// 選択肢の種類ごとの名前。
    private func titles<Option: SettingsOption>(_ type: Option.Type) -> (String, [LocalizedStringKey]) {
        (String(describing: type), type.allCases.map(\.titleKey))
    }

    @Test("設定のどの選択肢にも、ほかと違う名前がある")
    func optionTitles() async throws {
        let options = [
            titles(ReopenBehavior.self), titles(FinderOpenBehavior.self), titles(SpreadBookmarkTargetBehavior.self),
            titles(DefaultReadingDirection.self), titles(DisplayMode.self), titles(AppLanguage.self), titles(AppAppearance.self),
            titles(AppearanceProfile.self), titles(SidePanelPosition.self), titles(SidePanelSortOrder.self), titles(InterpolationQuality.self),
            titles(BackgroundColorOption.self), titles(ScalingMode.self), titles(FirstPageBehavior.self), titles(LastPageBehavior.self),
            titles(WheelScrollBehavior.self), titles(ThumbnailCaptionStyle.self), titles(PageBorderColorOption.self),
            titles(FilmstripCaptionStyle.self), titles(CollectionCoverCaptionStyle.self), titles(CollectionTileBadgeSize.self),
            titles(MissingLayoutAutoLayout.self), titles(BookExportDestinationMode.self), titles(BookExportCleanup.self),
            titles(BookExportCompletionBehavior.self), titles(FileBrowserRevealDestination.self), titles(FileBrowserCompressionFormat.self),
            titles(FileBrowserExternalDropAction.self), titles(FileBrowserImageFolderOpenAction.self), titles(FileBrowserImageFileOpenAction.self),
            titles(FileBrowserStartupLocation.self), titles(CoverCropAnchor.self), titles(CoverFit.self), titles(SmartLibraryCoverShape.self),
        ]
        let window = try WindowHarness(label: "options", size: NSSize(width: 800, height: 4000))
        defer { window.close() }
        window.show(VStack(alignment: .leading) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(verbatim: "## \(option.0)")
                ForEach(Array(option.1.enumerated()), id: \.offset) { Text($0.element) }
            }
            Text(verbatim: "## end")
        })
        let shown = try await window.waitForTexts("## end").filter { $0.role == kAXStaticTextRole }.map(\.text)
        for (name, titles) in options {
            let start = try #require(shown.firstIndex(of: "## \(name)")) + 1
            let names = shown[start...].prefix { !$0.hasPrefix("## ") }
            #expect(names.count == titles.count && Set(names).count == titles.count && !names.contains(""), "\(name): \(names)")
        }
    }

    @Test("設定の「外観」の面ごとの画面と、「レイアウト」の書き出しの形式ごとの画面")
    func settingsSubpages() async throws {
        func check(_ title: String, _ texts: [String], _ content: (WindowHarness) -> some View) async throws {
            let window = try WindowHarness(label: "settings-sub", size: NSSize(width: 800, height: 2600))
            defer { window.close() }
            window.show(content(window))
            try await window.waitForScreen("\(title): \(texts) が出ない") { screen in texts.allSatisfy(screen.texts.contains) }
        }
        for surface in PanelSurface.allCases {
            var texts = ["Background", "Frosted Glass", "Panel Color", "Color Strength", "Shadow Behind Text"]
            switch surface {
            case .pageList: texts += ["Thumbnails"]
            case .progressBar: texts += ["Preview the Page Under the Pointer"]
            case .welcome: texts += ["Smart Library", "Collections"]
            case .toolbar, .sidePanel, .overlays: break
            }
            try await check("\(surface)", texts) { PanelSurfaceSettingsView(surface: surface, appearance: $0.preferences.appearance) }
        }
        for format in BookExportFormat.allCases {
            try await check("\(format)", ["Destination"]) { _ in BookExportFormatSettingsView(format: format) }
        }
    }

    @Test("シリーズと巻数の抽出: 左のどの項目を選んでも、右がその項目の中身に替わる")
    func everyRulePage() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        window.show(SeriesRulesView(settings: window.stores.metadataRulesStore))
        try await window.waitForTexts("What do you want to change?", "All the settings")
        let sidebar = try #require(window.views(NSOutlineView.self).first)
        // 畳んである「すべての設定」を開く。
        for row in (0..<sidebar.numberOfRows).reversed() { sidebar.expandItem(sidebar.item(atRow: row)) }
        try await window.waitForTexts(SeriesRulesView.Pane.json.title)
        let pages = Goal.all.map(\.title) + SeriesRulesView.Pane.allCases.map(\.title)
        var seen: Set<[String]> = []
        for page in pages {
            let row = try #require((0..<sidebar.numberOfRows).first { row in
                sidebar.view(atColumn: 0, row: row, makeIfNecessary: true).map { window.texts(in: $0).contains(page) } == true
            }, "\(page) の行が無い")
            sidebar.selectRowIndexes([row], byExtendingSelection: false)
            #expect(await eventuallyHere { window.window.subtitle == page || window.window.title.contains(page) }, "\(page)")
            try await window.waitForScreen("\(page) の中身が、ほかの項目と同じ") { screen in
                seen.insert(Array(screen.texts.drop { $0 != "series-rules.json" })).inserted
            }
        }
    }

    @Test("シリーズと巻数の抽出: 開いたときの大きさで、ボタンと選択メニューの題が切れない(題の長い日本語で)", arguments: [
        (page: "タイトルの語の見分け方", role: NSAccessibility.Role.button), ("総集編・番外編をどこに入れるか", .popUpButton),
    ])
    func ruleControlsAreNotCut(page: String, role: NSAccessibility.Role) async throws {
        let window = try WindowHarness(label: "tools", size: NSSize(width: 1080, height: 760))
        defer { window.close() }
        window.show(SeriesRulesView(settings: window.stores.metadataRulesStore), locale: "ja")
        try await window.waitForTexts("詳しい設定")
        let sidebar = try #require(window.views(NSOutlineView.self).first)
        for row in (0..<sidebar.numberOfRows).reversed() { sidebar.expandItem(sidebar.item(atRow: row)) }
        try await window.waitForTexts("タイトルの語の見分け方")
        let row = try #require((0..<sidebar.numberOfRows).first { row in
            sidebar.view(atColumn: 0, row: row, makeIfNecessary: true).map { window.texts(in: $0).contains(page) } == true
        })
        sidebar.selectRowIndexes([row], byExtendingSelection: false)
        // 絵だけのボタン(題は読み上げの名前)は除く。ツールバーの分は幅で見分けられない(macOS 26 では 48pt ある)ので、場所で除く。
        let content = window.window.convertToScreen(window.window.contentLayoutRect)
        func controls(_ screen: [WindowHarness.Element]) -> [WindowHarness.Element] {
            screen.filter { $0.role == role.rawValue && $0.text.count > 8 && $0.frame.width > 45 && $0.frame.intersects(content) }
        }
        let screen = try await window.waitForScreen("\(page) の中身が出ない") { window.window.subtitle == page && !controls($0).isEmpty }
        for control in controls(screen) {
            // 題のまわりの余白は OS で違う(macOS 15 のボタンは 6pt ほど)ので、題そのものが入るかだけを見る。
            #expect(control.frame.width >= control.text.width(in: .systemFont(ofSize: NSFont.systemFontSize)), "\(control.text) \(control.frame.width)")
        }
    }

    // MARK: - 道具のウインドウ

    enum Tool: String, CaseIterable {
        case bookmarkEditor, metadataEditor, fileNameRules, seriesRules, exportEPUB, exportPDF, exportCBZ
        case savedDataExport, savedDataImport, coverExport, coverImport, cleanup, historyCleanup, autoRename, collections

        @MainActor @ViewBuilder
        func content(_ stores: AppStores) -> some View {
            switch self {
            case .bookmarkEditor: BookmarkEditorWindow().ownsDataUndoStack()
            case .metadataEditor: MetadataEditorWindow()
            case .fileNameRules: FileNameRulesView(settings: stores.metadataRulesStore)
            case .seriesRules: SeriesRulesView(settings: stores.metadataRulesStore)
            case .exportEPUB: BookExportWindow(format: .epub)
            case .exportPDF: BookExportWindow(format: .pdf)
            case .exportCBZ: BookExportWindow(format: .cbz)
            case .savedDataExport: LibraryExportWindow(stores: stores.savedData)
            case .savedDataImport: LibraryImportWindow(stores: stores.savedData)
            case .coverExport: ShelfCoverExportWindow()
            case .coverImport: ShelfCoverImportWindow()
            case .cleanup: LibraryCleanupWindow()
            case .historyCleanup: HistoryCleanupWindow().ownsDataUndoStack()
            case .autoRename: AutoRenameSettingsWindow()
            case .collections: CollectionManagerWindow()
            }
        }

        /// 出る文字(ブックマークを 1 つ付けた本と、その本を入れたコレクションと、自動リネームの規則が 1 つあるとき)。
        var texts: [String] {
            switch self {
            case .bookmarkEditor: ["Sample Book", "Page", "Thumbnail", "Layout", "Bookmark", "Mark A"]
            case .metadataEditor: ["Sample Book"]
            case .fileNameRules: ["filename-formats.json", "Bundled rule sets", "Your rule sets", "Formats", "Author separators", "Excluded text"]
            case .seriesRules: ["series-rules.json", "What do you want to change?", "All the settings"]
            case .exportEPUB, .exportPDF, .exportCBZ: ["Sample Book", "1 of 1 books shown"]
            case .savedDataExport:
                ["Collections", "Bookmarks", "Page Layout Settings", "Metadata", "Metadata Rules", "Reading Positions", "Smart Library",
                 "File Browser", "Settings"]
            case .savedDataImport:
                ["No File Selected", "Collections", "Bookmarks", "Page Layout", "Metadata", "Metadata Rules", "Reading Positions",
                 "Smart Library", "File Browser", "Settings"]
            case .coverExport: ["No Collection Covers to Export", "0 of 0 books shown"]
            case .coverImport: ["No Collection Covers Loaded", "0 of 0 images shown"]
            case .cleanup: ["Sample Book", "Found", "1 of 1 books shown"]
            case .historyCleanup: ["No History Entries", "0 of 0 books shown"]
            case .autoRename: ["Untitled Rule", "Applied from top to bottom", "Rename By", "Target Folders", "1 of 1 rules on"]
            case .collections: ["Collection Group", "None (no auto-add)", "1 of 1 collections shown"]
            }
        }

        /// 押せるボタンと、押せないボタン。
        var buttons: (enabled: [String], dimmed: [String]) {
            switch self {
            case .bookmarkEditor:
                (["No Layout", "Add Bookmark", "Delete Bookmark", "Filter Books", "Reading Direction", "Filter Pages"], ["Move Selected Page Earlier", "Move Selected Page Later"])
            case .metadataEditor: (["Select All", "Parsing Settings", "Extraction Settings"], ["Lock", "Regenerate Metadata", "Move Up", "Move Down"])
            case .fileNameRules: (["Rule sets", "Your changes (JSON)"], [])
            case .seriesRules: ([], [])
            case .exportEPUB: (["Select All", "Filter Options…", "Export Options…", "Cancel", "Cover"], ["Start EPUB Export…"])
            case .exportPDF: (["Select All", "Filter Options…", "Export Options…", "Cancel"], ["Start PDF Export…"])
            case .exportCBZ: (["Select All", "Filter Options…", "Export Options…", "Cancel"], ["Start CBZ Export…"])
            case .savedDataExport: (["Select All", "Cancel", "Export Saved Data"], [])
            case .savedDataImport: (["Choose File…", "Cancel"], ["Overwrite", "Merge", "Ignore", "Import Saved Data"])
            case .coverExport: ([], ["Select All", "Export Collection Covers…"])
            case .coverImport: (["Choose File…"], ["Select All", "Import Collection Covers"])
            case .cleanup: (["Select All", "Delete", "Filter Books"], ["Delete Selected…"])
            case .historyCleanup: ([], ["Select All", "Delete Selected…"])
            case .autoRename: (["Add Rule", "Delete Rule", "Replace Text", "Add Text", "Add Folder…", "Activity Log"], [])
            case .collections: (["Select All", "New Collection…", "Change…"], ["Sync Shelf A", "Delete Selected…"])
            }
        }
    }

    /// 本 1 冊・ブックマーク・コレクション・自動リネームの規則のある保存データ。
    private func makeWindow() throws -> (window: WindowHarness, book: URL) {
        let window = try WindowHarness(label: "tool")
        let book = try FixtureFolder.make(
            at: window.app.temporary.file("books/Sample Book"), pages: [.init("1.png", number: 1), .init("2.png", number: 2)])
        window.stores.bookmarkStore.addBookmark(bookID: book.path, pageIndex: 1, name: "Mark A")
        let collections = window.stores.collectionStore
        collections.createCollection(
            name: "Shelf A", in: try #require(collections.libraries.first), items: [try #require(CollectionStore.makePendingItem(for: book))])
        window.stores.autoRenameStore.addRule()
        return (window, book)
    }

    @Test("道具のウインドウ: 中身の文字と、押せる・押せないボタン", arguments: Tool.allCases)
    func toolWindow(tool: Tool) async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        window.show(tool.content(window.stores))
        let (enabled, dimmed) = tool.buttons
        try await window.waitForScreen("\(tool) の中身が合わない") { screen in
            tool.texts.allSatisfy(screen.texts.contains)
                && enabled.allSatisfy { screen.button($0)?.isEnabled == true } && dimmed.allSatisfy { screen.button($0)?.isEnabled == false }
        }
    }

    // MARK: - シートと吹き出し

    enum Panel: String, CaseIterable {
        case recentBooks, bulkRenameBookmarks, groupSettings, collectionSettings, addBooks, smartCollection, missingBooks
        case newCollection, renameCollection, newGroup, renameGroup, autoRenameConfirmation, autoRenameMoves, autoRenameLog, undoShortfall

        var texts: [String] {
            switch self {
            case .recentBooks: ["(No Recent Files)"]
            case .bulkRenameBookmarks: ["Sample Book", "Last Bookmark", "Sequential Rename Settings", "Preview", "Mark A", "Episode 1"]
            case .groupSettings: ["Collection Group Settings", "Cover Shape", "Fit to Shape", "Keep When Cropping", "Always First", "Always Last"]
            case .collectionSettings: ["Collection Settings", "Shelf A", "Auto-Add Folder"]
            case .addBooks: ["Add Books", "Shelf A", "1", "Drag books here, or use “Add Books…”."]
            case .smartCollection: ["New Smart Collection", "Name:", "Shelf", "Show books that match"]
            case .missingBooks: ["Remove books that are no longer there from their collections?"]
            case .newCollection: ["New Collection", "A collection with this name already exists."]
            case .renameCollection: ["Rename Collection", "A collection with this name already exists."]
            case .newGroup: ["New Collection Group", "A collection group with this name already exists."]
            case .renameGroup: ["Rename Collection Group", "A collection group with this name already exists."]
            case .autoRenameConfirmation: ["Rename Items Already in the Folders?", "Current Name", "New Name"]
            case .autoRenameMoves: ["Target Folders That Seem to Have Moved", "Original Location", "Found At"]
            case .autoRenameLog: ["Activity Log", "0 entries"]
            case .undoShortfall: ["These items couldn’t be restored.", "Gone Book", "Shelf A ・ The collection no longer exists"]
            }
        }

        var buttons: (enabled: [String], dimmed: [String]) {
            switch self {
            case .recentBooks: ([], [])
            case .bulkRenameBookmarks: (["Cancel", "Apply", "Normal Bookmark"], [])
            case .groupSettings: (["Portrait (2:3)", "Square (1:1)", "Landscape (3:2)", "Crop to Fill", "Add Margins", "By Orientation", "Center"], [])
            case .collectionSettings: (["Choose…"], ["Sync with This Folder"])
            case .addBooks: (["Add Books…", "Done"], [])
            case .smartCollection: (["Add Condition", "Cancel"], ["Save"])
            case .missingBooks: (["Gone Book, /x/Gone Book, Shelf A", "Cancel", "Remove"], [])
            case .newCollection: (["Cancel", "Choose…"], ["Create", "Sync with This Folder"])
            case .newGroup: (["Cancel"], ["Create"])
            case .renameCollection, .renameGroup: (["Cancel"], ["Rename"])
            case .autoRenameConfirmation: (["Not Now"], [])
            case .autoRenameMoves: (["Cancel"], [])
            case .autoRenameLog: (["Done"], ["Restore Original Names", "Delete Log…"])
            case .undoShortfall: (["OK"], [])
            }
        }
    }

    @ViewBuilder
    private func content(of panel: Panel, book: URL, collection: CollectionRow, group: LibraryRow, caches: BookDiskCaches) -> some View {
        switch panel {
        case .recentBooks: RecentBooksPopover().environmentObject(AppState(isPrivateWindow: false))
        case .bulkRenameBookmarks: BulkRenameBookmarksSheet(bookID: book.path, diskCaches: caches)
        case .groupSettings: LibrarySettingsPopover(library: group)
        case .collectionSettings: CollectionSettingsPopover(collectionID: collection.id)
        case .addBooks: AddBooksPanel(target: .constant(.init(collectionID: collection.id, name: collection.name, libraryID: group.id)))
        case .smartCollection:
            SmartShelfEditorSheet(target: .init(shelf: SmartShelf(name: "Shelf", conditions: SmartShelfConditions()), isNew: true)) { _ in }
        case .missingBooks:
            MissingBooksCleanupSheet(
                sweep: .init(books: [.init(id: UUID(), title: "Gone Book", path: "/x/Gone Book", collectionName: "Shelf A")]),
                onRemove: { _, _ in }, onCancel: {})
        case .newCollection: nameSheet(.newCollection, autoFolder: .init())
        case .renameCollection: nameSheet(.renameCollection)
        case .newGroup: nameSheet(.newLibrary)
        case .renameGroup: nameSheet(.renameLibrary)
        case .autoRenameConfirmation: AutoRenameConfirmationSheet(targetIDs: [])
        case .autoRenameMoves: AutoRenameMoveSuggestionsSheet()
        case .autoRenameLog: AutoRenameActivityLogSheet()
        case .undoShortfall:
            DataUndoShortfallSheet(report: .init(
                shortfalls: [.init(id: UUID(), title: "Gone Book", path: "/x/Gone Book", place: "Shelf A", collectionID: nil, reason: .collectionGone)],
                isRedo: false))
        }
    }

    /// 名前がもう使われているとき。
    private func nameSheet(_ kind: CollectionNameSheet.Kind, autoFolder: CollectionNameSheet.AutoFolderField? = nil) -> some View {
        CollectionNameSheet(kind: kind, initialName: "Shelf A", isDuplicate: { $0 == "Shelf A" }, autoFolder: autoFolder, onCommit: { _, _ in })
    }

    @Test("シートと吹き出し: 中身の文字と、押せる・押せないボタン", arguments: Panel.allCases)
    func panel(panel: Panel) async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        window.show(content(of: panel, book: book, collection: collection, group: group,
            caches: BookDiskCaches(folder: DocumentFolder(testRoot: window.app.temporary.file("book-caches")))))
        let (enabled, dimmed) = panel.buttons
        try await window.waitForScreen("\(panel) の中身が合わない") { screen in
            panel.texts.allSatisfy(screen.texts.contains)
                && enabled.allSatisfy { screen.button($0)?.isEnabled == true } && dimmed.allSatisfy { screen.button($0)?.isEnabled == false }
        }
    }

    @Test("左の一覧は、開いたときの名前の長さに合わせた幅になり、名前が省略されない(下限より狭くならない)", arguments: [Tool.bookmarkEditor, .collections], [false, true])
    func sidebarWidth(tool: Tool, hasLongName: Bool) async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        if hasLongName {
            let name = Self.longName
            let book = try FixtureFolder.make(at: window.app.temporary.file("books/\(name)"), pages: [.init("1.png", number: 1)])
            window.stores.bookmarkStore.addBookmark(bookID: book.path, pageIndex: 0, name: "Mark B")
            _ = window.stores.collectionStore.createLibrary(name: name)
        }
        window.show(tool.content(window.stores))
        try await window.waitForScreen("一覧が出ない") { !$0.isEmpty && !window.views(NSSplitView.self).isEmpty }
        let width = try #require(window.views(NSSplitView.self).first?.arrangedSubviews.first).frame.width
        #expect(hasLongName ? width > 300 : width >= 220, "\(width)")
        let name = hasLongName ? Self.longName : tool == .collections ? "Collection Group" : "Sample Book"
        let shown = try #require(window.screen().first { $0.text == name && $0.role == NSAccessibility.Role.staticText.rawValue })
        // 省略された名前も、読み上げの文字は全部ある。出ている幅で確かめる(1 は端数)。
        #expect(
            shown.frame.width >= name.width(in: .systemFont(ofSize: NSFont.systemFontSize)) - 1,
            "名前 \(shown.frame.width) 左の一覧 \(width) ウインドウ \(window.window.frame.width)")
    }

    /// 下限の幅(220pt)では入らず、狭い画面(CI の macOS 15 は 1024pt)でも右ペインの下限を残して入る長さ。
    private static let longName = "A Fairly Long Sample Name Here"

    @Test("シートと吹き出しの大きさ: 長いパスで広がらず、出ていない警告の場所を空けない")
    func sheetsTakeNoMoreRoomThanTheirContents() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let long = URL(filePath: "/Volumes/Sample Disk/" + String(repeating: "Long Folder Name/", count: 10))
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(long), for: collection)
        // 中身がいちばん自然に収まる大きさ(ウインドウの大きさには依らない)。
        func ideal() throws -> NSSize { try #require(window.window.contentView).intrinsicContentSize }
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        // パスは出たときに欄へ入る。入る前に測ると、広がる誤りを見逃す。
        try await window.waitForScreen("パスが欄に入らない") { $0.texts.contains { $0.contains("Long Folder Name") } }
        window.window.contentView?.layoutSubtreeIfNeeded()
        #expect(try ideal().width == 340)

        // 名前は出たときに入り、そこで警告が付く。
        window.show(CollectionNameSheet(kind: .renameCollection, initialName: "Shelf A", isDuplicate: { _ in false }, onCommit: { _, _ in }))
        try await window.waitForScreen("名前が入らない") { $0.button("Rename")?.isEnabled == true }
        let plain = try ideal().height
        window.show(nameSheet(.renameCollection))
        #expect(await eventuallyHere { ((try? ideal().height) ?? 0) > plain })
    }

    @Test("自動登録フォルダの欄: 名前が「%」や空白で終わるフォルダも、在るフォルダとして扱う")
    func autoFolderNameEndingWithSymbols() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let folder = window.app.temporary.file("Shelf 100% ")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(folder), for: collection)
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        // 在ると分かったときだけ「アクセスを許可」が押せる(見つからなければ「見つかりません」になる)。
        try await window.waitForScreen("フォルダが見つからない扱い") { $0.button("Grant Access")?.isEnabled == true }
    }

    @Test("コレクションの管理: 読めない自動登録フォルダには印が出て、許可すると消える")
    func unreadableFolderIsMarkedInTheCollectionManager() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let folder = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
        store.setAutoFolder(folder, for: collection)
        window.show(CollectionManagerWindow())
        let mark = "qooViewer can’t read this folder now. Open “Collection Settings…” to check it."
        try await window.waitForTexts(folder.url.path, mark)
        #expect(await window.stores.folderAccess.add(url: folder.url))
        try await window.waitForScreen("許可しても印が消えない") { $0.texts.contains(folder.url.path) && !$0.texts.contains(mark) }
    }

    @Test("コレクションの管理: 一覧のスイッチで、同期が入る。行を選ぶチェックボックスは変わらない")
    func syncFromTheCollectionManager() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent()), for: collection)
        window.show(CollectionManagerWindow())
        try #require(await eventuallyHere { window.views(NSSwitch.self).first?.isEnabled == true })
        try #require(window.views(NSSwitch.self).first).performClick(nil)
        #expect(await eventuallyHere { store.collection(withID: collection.id)?.isSynced == true })
        try await window.waitForScreen("同期を入れたら、行も選ばれた") { $0.button("Delete Selected…")?.isEnabled == false }
    }

    @Test("コレクションの管理: 名前を一覧の欄で打ち直せる(焦点を外す・Return)。Esc と、空・使われている名前は元へ戻る")
    func renameInTheCollectionManager() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let item = try #require(CollectionStore.makePendingItem(for: book))
        store.createCollection(name: "Shelf B", in: group, items: [item])
        window.show(CollectionManagerWindow())
        func field(_ name: String) -> NSTextField? { window.views(NSTextField.self).first { $0.isEditable && $0.stringValue == name } }
        /// 欄に焦点を入れて打ち、`leave` で離れるまでを **1 回のうちに** 済ませる。SwiftUI へはまだ焦点が伝わっていない ―― メインが
        /// 込み合うと、人の操作の間でも伝わらない(2026-12-31、メインを塞いで実測)。それでも書く・戻すこと。
        func type(_ text: String, over name: String, leavingBy leave: (NSTextView) -> Void) async throws {
            try #require(await eventuallyHere { field(name).map { $0.currentEditor() == nil } == true }, "\(name) → \(text)")
            leave(try window.type(text, into: #require(field(name))))
        }
        try await type("Shelf D", over: "Shelf A") { _ in window.window.makeFirstResponder(nil) }
        #expect(await eventuallyHere { store.collection(withID: collection.id)?.name == "Shelf D" })
        // 一覧の何も無い所を押しても、焦点が外れて書かれる。
        try #require(await eventuallyHere { field("Shelf D") != nil })
        let first = try #require(field("Shelf D"))
        let table = try #require(window.views(NSTableView.self).first { first.isDescendant(of: $0) })
        let blank = table.convert(NSPoint(x: table.bounds.midX, y: table.rect(ofRow: 1).maxY + 60), to: nil)
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: blank, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        try await type("Shelf F", over: "Shelf D") { _ in NSApp.sendEvent(click) }
        #expect(await eventuallyHere { store.collection(withID: collection.id)?.name == "Shelf F" })
        try await type("Shelf D", over: "Shelf F") { $0.insertNewline(nil) }
        try await type("Shelf C", over: "Shelf D") { $0.insertNewline(nil) }
        #expect(await eventuallyHere { store.collection(withID: collection.id)?.name == "Shelf C" })
        try await type("Shelf E", over: "Shelf C") { $0.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }
        #expect(await eventuallyHere { field("Shelf C") != nil })
        #expect(store.collection(withID: collection.id)?.name == "Shelf C")
        for refused in ["Shelf B", " "] {
            try await type(refused, over: "Shelf C") { $0.insertNewline(nil) }
            #expect(await eventuallyHere { field("Shelf C") != nil })
            #expect(store.collection(withID: collection.id)?.name == "Shelf C")
        }
    }

    @Test("コレクションの管理: 右クリックの項目と相手(チェックした行の上ならチェックした全部、それ以外はその行だけ)")
    func contextMenuOfTheCollectionManager() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        _ = store.createLibrary(name: "Second Group")
        let item = try #require(CollectionStore.makePendingItem(for: book))
        for name in ["Shelf B", "Shelf C"] { store.createCollection(name: name, in: try #require(store.libraries.first), items: [item]) }
        window.show(CollectionManagerWindow())
        func nameField(_ name: String) -> NSTextField? { window.views(NSTextField.self).first { $0.isEditable && $0.stringValue == name } }
        /// その行の右クリックのメニュー。
        func menu(on name: String) throws -> NSMenu {
            let field = try #require(nameField(name))
            let table = try #require(sequence(first: field as NSView, next: \.superview).first { $0 is NSTableView })
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: field.convert(NSPoint(x: 10, y: field.bounds.midY), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            return try #require(table.menu(for: event))
        }
        try #require(await eventuallyHere { nameField("Shelf C") != nil })
        #expect(try menu(on: "Shelf A").items.filter { !$0.isSeparatorItem }.map(\.title)
            == ["Add Books…", "Move to Collection Group", "Collection Settings…", "Delete…"])
        // 「本を追加…」は相手が 1 つのときだけ押せる。
        func isForOne(_ name: String) throws -> Bool { try #require(menu(on: name).item(withTitle: "Add Books…")).isEnabled }
        #expect(try isForOne("Shelf A"))
        for name in ["Shelf A", "Shelf B"] { try await window.press(name) }
        #expect(await eventuallyHere { (try? isForOne("Shelf A")) == false })
        try await window.waitForTexts("2 collections selected")
        #expect(try isForOne("Shelf C"))
    }

    @Test("自動登録フォルダと同期は、設定の面からも一覧の「変更…」からも、同じ列で選んだ順に書く")
    func folderChangesFromEveryEntryShareOneQueue() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let first = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
        store.setAutoFolder(first, for: collection)
        let second = window.app.temporary.file("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        // 先に選んだフォルダが、まだ確かめ終わっていない。
        let earlier = Gate()
        store.folderChanges.add { await earlier.wait() }
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        try await window.press("Sync with This Folder")
        window.show(CollectionManagerWindow())
        #expect(await eventuallyHere { store.folderChanges.tasks.count == 2 })
        try await SheetScripting.$responder.withValue(ScriptedSheetResponder(replies: [.choose([second])])) {
            try await window.press("Change…")
        }
        #expect(await eventuallyHere { store.folderChanges.tasks.count == 3 })
        #expect(store.collection(withID: collection.id)?.autoFolderPath == first.url.path)
        #expect(store.collection(withID: collection.id)?.isSynced == false)
        earlier.open()
        await store.folderChanges.settle()
        #expect(store.collection(withID: collection.id)?.autoFolderPath == (await CollectionStore.AutoFolder.canonical(second)).url.path)
        #expect(store.collection(withID: collection.id)?.isSynced == true)
    }

    @Test("コレクションの管理: 「変更…」で選んだ後の書き込みは、フォルダだけを替え、同期はそのまま")
    func changeTheFolderFromTheCollectionManager() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let first = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
        store.setAutoFolder(first, for: collection)
        store.setAutoFolderSyncs(true, for: collection)
        let second = window.app.temporary.file("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        await store.changeAutoFolder(of: collection.id, to: second, scanner: window.stores.collectionAutoFolderScanner).value
        let changed = try #require(store.collection(withID: collection.id))
        #expect(changed.autoFolderPath == (await CollectionStore.AutoFolder.canonical(second)).url.path)
        #expect(changed.isSynced)
    }

    @Test("コレクションの管理: 「変更…」で選んだフォルダを確かめている間に切り替えた同期を、書き込みが戻さない")
    func changingTheFolderKeepsTheSyncChangedMeanwhile() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent()), for: collection)
        store.setAutoFolderSyncs(true, for: collection)
        let second = window.app.temporary.file("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        var hasStarted = false
        let writing = store.changeAutoFolder(of: collection.id, to: second, scanner: window.stores.collectionAutoFolderScanner) {
            hasStarted = true
        }
        // 待ち: 書き込みが、実体のパスを確かめる最初の待ちに入った直後を捉える(eventuallyHere の間隔では、その待ちが終わってしまう)
        while !hasStarted { await Task.yield() }
        try #require(store.collection(withID: collection.id)?.autoFolderPath != second.path)
        store.setAutoFolderSyncs(false, for: collection)
        await writing.value
        let changed = try #require(store.collection(withID: collection.id))
        #expect(changed.autoFolderPath == (await CollectionStore.AutoFolder.canonical(second)).url.path)
        #expect(!changed.isSynced)
    }

    @Test("コレクションの設定: 同期だけの書き込みは、その間に変わったフォルダを古い方へ戻さない")
    func writingOnlyTheSyncKeepsTheFolderChangedMeanwhile() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        let first = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
        store.setAutoFolder(first, for: collection)
        let folder = window.app.temporary.file("second")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let second = await CollectionStore.AutoFolder.canonical(folder)
        await store.changeAutoFolder(of: collection.id, syncs: true, scanner: window.stores.collectionAutoFolderScanner) {
            store.setAutoFolder(second, for: collection)
        }.value
        let changed = try #require(store.collection(withID: collection.id))
        #expect(changed.autoFolderPath == second.url.path)
        #expect(changed.isSynced)
    }

    @Test("コレクションの設定: 開いている間に外で変わったフォルダと同期を、閉じるときの古い下書きで戻さない")
    func closingTheSettingsKeepsWhatChangedOutside() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent()), for: collection)
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        try await window.waitForScreen("設定が出ない") { $0.button("Sync with This Folder")?.isEnabled == true }
        let second = window.app.temporary.file("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let moved = await CollectionStore.AutoFolder.canonical(second)
        store.setAutoFolder(moved, for: collection)
        store.setAutoFolderSyncs(true, for: collection)
        window.show(Text("Closed"))
        try await window.waitForTexts("Closed")
        try await Task.sleep(for: .seconds(1)) // 待ち: 起きないこと(閉じたときの書き込みがフォルダと同期を戻す)を見る
        #expect(store.collection(withID: collection.id)?.autoFolderPath == moved.url.path)
        #expect(store.collection(withID: collection.id)?.isSynced == true)
    }

    @Test("コレクションの管理: 名前を打ちかけのままアプリを終えると、元の名前が残る")
    func quittingWhileTypingACollectionName() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        window.show(CollectionManagerWindow())
        func field() -> NSTextField? { window.views(NSTextField.self).first { $0.isEditable && $0.stringValue == collection.name } }
        try #require(await eventuallyHere { field() != nil })
        // 閉じたことを受ける部品は、メインの順番が 1 回回ってからウインドウを覚える。打ってからは譲らない(TextEditingEndTests.type)。
        await withCheckedContinuation { turned in DispatchQueue.main.async { turned.resume() } }
        let target = try #require(field())
        _ = try window.type("Shelf Z", into: target)
        window.stores.records.finishWritesBeforeTermination()
        // AppKit は終了の知らせの後でウインドウを閉じる。
        window.window.close()
        #expect(store.collection(withID: collection.id)?.name == collection.name)
    }

    @Test("コレクションの管理: 「変更…」で選んだフォルダは、終了の前に待つ保存に入り、書き終えるまでは前のフォルダのまま")
    func quittingAfterChoosingAFolderInTheCollectionManager() async throws {
        let saves = RunningWorkRegistry()
        try await RunningWorkRegistry.$current.withValue(saves) {
            let (window, book) = try makeWindow()
            defer { window.close() }
            let store = window.stores.collectionStore
            let group = try #require(store.libraries.first)
            let collection = try #require(store.collections(in: group).first)
            let folder = window.app.temporary.file("second")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let chosen = await CollectionStore.AutoFolder.canonical(folder).url.path
            let before = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
            store.setAutoFolder(before, for: collection)
            let earlier = Gate()
            store.folderChanges.add { await earlier.wait() }
            window.show(CollectionManagerWindow())
            try await SheetScripting.$responder.withValue(ScriptedSheetResponder(replies: [.choose([folder])])) {
                try await window.press("Change…")
            }
            try #require(await eventuallyHere { store.folderChanges.tasks.count == 2 })
            #expect(store.collection(withID: collection.id)?.autoFolderPath == before.url.path)
            #expect(saves.isRunning(.save))
            earlier.open()
            await saves.waitUntilIdle(.save)
            #expect(store.collection(withID: collection.id)?.autoFolderPath == chosen)
        }
    }

    @Test("同期を選んで作るコレクションは、フォルダが空でもでき、同期が入っている。選ばなければ、空では作らない")
    func createSyncedCollection() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let folder = await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent())
        func create(_ name: String, syncs: Bool) -> CollectionRow? {
            CollectionBookAdding.create(
                name: name, in: group, items: [], autoFolder: folder, syncs: syncs,
                context: window.stores.collectionAddingContext)?.collection
        }
        let created = try #require(create("Synced", syncs: true))
        #expect(store.collection(withID: created.id)?.isSynced == true)
        #expect(create("Not Synced", syncs: false) == nil)
    }

    @Test("名前のシートからの作成: フォルダの本が入り、「本を追加」パネルへ渡る。同期ならパネルは出さず、残りの本もすぐ入る", arguments: [false, true])
    func createFromTheNameSheet(syncs: Bool) async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let stores = window.stores
        let store = stores.collectionStore
        let group = try #require(store.libraries.first)
        let folder = window.app.temporary.file("archives")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let books = ["First.cbz", "Second.cbz"].map(folder.appendingPathComponent)
        for (index, book) in books.enumerated() {
            var builder = ZipFixtureBuilder()
            builder.add("001.png", PageImageFactory.png(number: UInt8(index + 1)))
            try builder.write(to: book)
        }
        #expect(await stores.folderAccess.add(url: folder))
        let target = await CollectionBookAdding.create(
            // 同期の回は、1 冊だけ落として作る(残りはフォルダの走査が入れる)。
            .init(defaultName: "", books: syncs ? [books[0]] : [], fromShelf: false, fromDrop: false), name: "Shelf B",
            autoFolder: .init(folder: folder, syncs: syncs), in: group, context: stores.collectionAddingContext,
            folderAccess: stores.folderAccess, autoFolderScanner: stores.collectionAutoFolderScanner,
            isCancelled: { false }, notify: { _ in })
        let created = try #require(store.collections(in: group).first { $0.name == "Shelf B" })
        #expect(created.isSynced == syncs)
        #expect(target?.addedItemIDs.count == (syncs ? nil : 2))
        #expect(await eventuallyHere { store.items(in: created).count == 2 })
    }

    @Test("名前のシートからの作成: 本を用意している間にコレクションの機能が OFF になったら作らない(2027-01-01)")
    func creatingWhileTheFeatureIsTurnedOffCreatesNothing() async throws {
        let (window, book) = try makeWindow()
        defer { window.close() }
        let stores = window.stores
        let group = try #require(stores.collectionStore.libraries.first)
        let before = stores.collectionStore.collections(in: group).count
        let creating = Task {
            await CollectionBookAdding.create(
                .init(defaultName: "", books: [book], fromShelf: false, fromDrop: false), name: "Shelf B",
                autoFolder: .init(), in: group, context: stores.collectionAddingContext, folderAccess: stores.folderAccess,
                autoFolderScanner: stores.collectionAutoFolderScanner, isCancelled: { false }, notify: { _ in })
        }
        stores.preferences.libraryFeatureEnabled = false
        #expect(await creating.value == nil)
        #expect(stores.collectionStore.collections(in: group).count == before)
    }

    @Test("「本を追加」パネル: 作った時点で入った本は、はじめから一覧に並ぶ")
    func addBooksPanelListsTheBooksOfTheNewCollection() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let store = window.stores.collectionStore
        let group = try #require(store.libraries.first)
        let collection = try #require(store.collections(in: group).first)
        window.show(AddBooksPanel(target: .constant(.init(
            collectionID: collection.id, name: collection.name, libraryID: group.id, addedItemIDs: store.items(in: collection).map(\.id)))))
        let screen = try await window.waitForTexts("Sample Book")
        #expect(!screen.texts.contains("Drag books here, or use “Add Books…”."))
    }

    // MARK: - 書き出し・色・行き先

    @Test("1 冊の書き出し: 尋ねる画面の項目と、「書き出す」で実際にファイルができて閉じること。形式ごと", arguments: BookExportFormat.allCases)
    func exportOneBook(format: BookExportFormat) async throws {
        let (window, url) = try makeWindow()
        defer { window.close() }
        let destination = window.app.temporary.file("exported")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let model = exportModel(window, format: format)
        let finished = OneShotSignal()
        window.show(OpenBookExportSheet(
            viewModel: model, format: format, book: try await FixtureBook.load(url), displayState: nil,
            initialDestination: .init(url: destination, isSecurityScoped: false), asksBeforeExporting: true, allowsCoverSelection: true,
            onFinish: { if $0 { finished.fire() } }))
        try await window.waitForScreen("尋ねる画面の項目が合わない") { screen in
            ["Sample Book", "Destination", destination.path, "Title", "Author", "Include Excluded Pages"].allSatisfy(screen.texts.contains)
                && screen.texts.contains("Cover") == (format != .pdf)
                && screen.texts.contains("Renumber Image Files Sequentially") == (format != .pdf)
                && ["Change…", "Cancel", "Export"].allSatisfy { screen.button($0)?.isEnabled == true }
        }
        try await window.press("Export")
        #expect(await finished.wait())
        let made = try FileManager.default.contentsOfDirectory(atPath: destination.path)
        #expect(made == ["Sample Book.\(format.fileExtension)"])
    }

    private func exportModel(_ window: WindowHarness, format: BookExportFormat) -> BookExportViewModel {
        let model = BookExportViewModel(
            format: format, bookmarkStore: window.stores.bookmarkStore, layoutStore: window.stores.layoutStore,
            metadataStore: window.stores.metadataStore, preferences: window.preferences, loadsEligibleRows: false)
        model.usesPageListCache = false
        model.diskCaches = BookDiskCaches(folder: DocumentFolder(testRoot: window.app.temporary.file("book-caches")))
        return model
    }

    @Test("書き出しの進み・結果・絞り込みと、読めない本の表紙選び")
    func exportParts() async throws {
        let (window, _) = try makeWindow()
        defer { window.close() }
        let model = exportModel(window, format: .cbz)
        window.show(ExportProgressSheet(viewModel: model, progressTitle: "Exporting Book…", fileExtension: "cbz"))
        try await window.waitForScreen("進み") { $0.texts.contains("Exporting Book…") && $0.texts.contains("0 of 0") && $0.button("Cancel") != nil }
        window.show(ExportResultSheet(viewModel: model))
        try await window.waitForScreen("結果") { $0.texts.contains("Export Complete") && !$0.texts.contains("Failed:") }
        window.show(ExportFilterOptions(viewModel: model))
        try await window.waitForTexts("Has Layout Info", "Has Bookmarks", "Has Metadata", "File Format")
        try await window.press("Has Bookmarks")
        #expect(await eventuallyHere { model.rowFilter.requiresBookmarks })
        window.show(ExportCoverPickerContent(
            bookID: "/x/Gone Book",
            controller: CoverOverrideController(
                target: .collectionCover, layoutStore: window.stores.layoutStore, preferences: window.preferences, resolveURL: { _ in nil }),
            showsCropAnchor: true))
        try await window.waitForScreen("表紙選び") { screen in
            screen.texts.contains("Could not open this book.") && screen.button("Reset to Default (First Page)") != nil
                && screen.button("Choose File…")?.isEnabled == false && screen.button("Choose")?.isEnabled == false
        }
    }

    @Test("色を選ぶシート: 見本を押すと今の色が替わり、「元に戻す」で戻り、「選択」で渡る")
    func colorPicker() async throws {
        let window = try WindowHarness(label: "color")
        defer { window.close() }
        var chosen: RGBColorValue?
        let start = RGBColorValue(red: 18, green: 52, blue: 86)
        window.show(CustomColorPickerSheet(ColorPicking(titleKey: "Custom Panel Color", initialColor: start, onCommit: { chosen = $0 })))
        try await window.waitForTexts("Custom Panel Color", "Palette", "Red", "Green", "Blue", start.hexString)
        let swatch = try #require(window.screen().first { $0.isButton && $0.text.hasPrefix("#") && $0.text != start.hexString }).text
        // 選べる文字(`.textSelection`)には AppKit の部品が重なり、その読み上げの値だけが前の文字のまま残ることがある(CI の macOS 27.0.1)。
        // 前の色が消えたことではなく、今の色が文字で出たことと「元に戻す」の淡色で見る。
        func waitForColor(_ hex: String, canRevert: Bool) async throws {
            try await window.waitForScreen("\(hex) にならない") { screen in
                screen.contains { !$0.isButton && $0.text == hex } && screen.button("Revert")?.isEnabled == canRevert
            }
        }
        try await window.press(swatch)
        try await waitForColor(swatch, canRevert: true)
        try await window.press("Revert")
        try await waitForColor(start.hexString, canRevert: false)
        try await window.press(swatch)
        try await waitForColor(swatch, canRevert: true)
        try await window.press("Choose")
        #expect(await eventuallyHere { chosen?.hexString == swatch })
    }

    @Test("行き先を打つシート: いまのフォルダで始まる候補が並び、押すとそこへ移る")
    func goToFolder() async throws {
        let window = try WindowHarness(label: "go-to")
        defer { window.close() }
        let state = FileBrowserState(defaults: window.app.defaults)
        // 試験の一時フォルダは `~/Library` の中(許可のダイアログが出うるので候補を読まない場所)なので、どの Mac にもあるフォルダを使う。
        state.navigate(to: URL(filePath: "/usr/lib", directoryHint: .isDirectory))
        window.show(FileBrowserGoToFolderSheet(state: state))
        try await window.waitForScreen("候補が並ばない") { screen in
            screen.contains { $0.isButton && $0.text.hasSuffix("libexec") } && !screen.contains { $0.isButton && $0.text.hasSuffix("bin") }
        }
        try await window.press(try #require(window.screen().first { $0.isButton && $0.text.hasSuffix("libexec") }).text)
        #expect(await eventuallyHere { state.currentFolder?.path == "/usr/libexec" })
    }

    @Test("4 択のシート: 渡した選択肢が順に並び、使えないものは淡色で、押したものが返る")
    func choiceList() async throws {
        let window = try WindowHarness(label: "choices")
        defer { window.close() }
        var chosen: Int?
        window.show(ChoiceListSheet(
            titleKey: "Export Complete",
            choices: [.init(id: 1, titleKey: "Choose"), .init(id: 2, titleKey: "Skip", isDisabled: true), .init(id: 3, titleKey: "Cancel")],
            cancelID: 3, onChoose: { chosen = $0 }))
        try await window.waitForTexts("Export Complete")
        let buttons = window.screen().filter { $0.isButton && ["Choose", "Skip", "Cancel"].contains($0.text) }
        #expect(buttons.map(\.text) == ["Choose", "Skip", "Cancel"] && buttons.map(\.isEnabled) == [true, false, true])
        try await window.press("Choose")
        #expect(await eventuallyHere { chosen == 1 })
    }
}
