import AppKit
import SwiftUI

/// ホームの「スマートライブラリ」(2026-09-21、利用者の指示。StackNest のスマートシェルフが土台)。
///
/// 2 ペイン: **左に絞り込みのすべて**(StackNest では画面の上にあるフィルタ・ブラウザ列と、サイドバーのスマートシェルフの一覧を
/// ここへ集めた)、右に表紙のグリッド。左ペインは上から 対象フォルダ / スマートコレクション / メタデータ(ブラウザ) / 絞り込み
/// (2026-09-22、利用者の指示)。
///
/// **UI の名前**: 保存した条件(コードでは `SmartShelf`、StackNest のスマートシェルフ)は「スマートコレクション」と呼ぶ
/// (2026-09-22、利用者の決定。画面そのものの「スマートライブラリ」と同じ名前で呼んでいて、どちらの話か読めなかった。
/// ライブラリの中にコレクション、と同じ並び)。対象の本・メタデータの決め方は `SmartLibraryCatalog` の型コメント、
/// 絞り込みの重なり方は `SmartLibraryViewState` の型コメント。
///
/// ■ すりガラス面の決まりごと
/// この画面も `PanelSurface.welcome` の上。文字・アイコンには `.panelOutlinedContent()`、選択中の行(アクセントの地)には
/// `.panelOutlinedAccent(in:)`、スライダーには `.panelControlWell()`(CLAUDE.md の表)。検索欄とメニューのボタンは
/// 本棚と同じ部品を使う。絞り込みのボタンは標準の `NSPopUpButton` の後ろに不透明な地と縁を敷く(`SmartFilterRow`)。
struct SmartLibraryPane: View {
    @ObservedObject var home: WelcomeLibraryState
    /// 表示の状態。**ウインドウに1つで、ContentView が持つ**(本を開いて戻ってきたとき、開いていた束・絞り込み・選択のまま。
    /// ペインの `@StateObject` だった頃は、本を開くたびに作り直されて束の一覧へ戻っていた。2026-09-24、利用者の報告)。
    @ObservedObject var state: SmartLibraryViewState
    let allowsEditing: Bool

    @EnvironmentObject private var catalog: SmartLibraryCatalog
    @EnvironmentObject private var store: SmartLibraryStore
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var preferences: AppPreferences
    @State private var liveSidebarWidth: CGFloat?

    private static let coordinateSpace = "smartLibraryPane"

    var body: some View {
        // 左ペインの幅は 3 つの画面で共通(WelcomeLibraryState.leftPaneWidth。2026-12-05)。
        let width = liveSidebarWidth ?? home.leftPaneWidth
        HStack(spacing: 0) {
            // 最上部は 3 つの画面で共通のボタン列(HomeLeftPaneHeader)。
            HomeLeftPane(home: home) {
                SmartLibrarySidebar(state: state, allowsEditing: allowsEditing)
            }
            .frame(width: width)
            WelcomeSeparator(axis: .vertical)
                .overlay { widthDragHandle(currentWidth: width) }
            SmartLibraryContent(home: home, state: state, allowsEditing: allowsEditing)
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        // シークレットウインドウに出している間は、並べた本を DB へ登録しない(SmartLibraryCatalog.persistingCount)。
        // 外側でも catalog と state を明示的に捕まえる(中の `[weak …]` と揃える。Swift 6.4 の #ImplicitStrongCapture)。
        .onAppear { [catalog, state] in
            catalog.activate(client: state, persistsMetadata: !appState.isPrivateWindow)
            // ウインドウごと閉じたときに onDisappear が来ないことがあるので、ContentView の willClose からも外せるようにする
            // (SmartLibraryViewState.releaseCatalogActivation)。
            state.catalogActivationRelease = { [weak catalog, weak state] in
                guard let catalog, let state else { return }
                catalog.deactivate(client: state)
            }
            // 本を渡す前に著者の設定を当てておく(先に渡すと、設定を当て直す分だけ 2 度並べ直す)。
            state.usesFirstAuthorOnly = preferences.smartLibraryUsesFirstAuthorOnly
            state.update(books: catalog.books, shelves: store.shelves)
        }
        .onDisappear {
            catalog.deactivate(client: state)
            home.smartSelectedBookPaths = []
        }
        // 選んでいる本をメニューバーの「Finder で表示」などの相手にする(2026-09-23。HomeMenuState.smartBookPaths)。
        .onChange(of: state.selectedBookPaths, initial: true) { _, paths in
            if home.smartSelectedBookPaths != paths { home.smartSelectedBookPaths = paths }
        }
        .onChange(of: catalog.revision) { state.update(books: catalog.books, shelves: store.shelves) }
        .onChange(of: store.shelves) { state.update(books: catalog.books, shelves: store.shelves) }
        // 環境設定「スマートライブラリ」→「先頭の著者だけを使う」(SmartLibraryViewState.usesFirstAuthorOnly)。
        .onChange(of: preferences.smartLibraryUsesFirstAuthorOnly) { _, value in state.usesFirstAuthorOnly = value }
    }

    /// 区切り線の上の、幅を変える掴みどころ(PaneWidthDragHandle。座標はペインの座標空間で読む)。
    private func widthDragHandle(currentWidth: CGFloat) -> some View {
        PaneWidthDragHandle(
            currentWidth: currentWidth, range: WelcomeLibraryState.leftPaneWidthRange, growth: .trailing,
            coordinateSpace: Self.coordinateSpace, liveWidth: $liveSidebarWidth,
            onCommit: { [home] width in home.leftPaneWidth = width }
        )
    }
}

// MARK: - 左ペイン

/// 左ペイン: 対象フォルダ / スマートコレクション / メタデータ(ブラウザ) / 絞り込み(2026-09-22、利用者の指示)。
struct SmartLibrarySidebar: View {
    @ObservedObject var state: SmartLibraryViewState
    let allowsEditing: Bool

    @EnvironmentObject private var store: SmartLibraryStore
    @EnvironmentObject private var catalog: SmartLibraryCatalog
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @EnvironmentObject private var appState: AppState
    /// 見つからない対象フォルダ(段 5。印と「場所を指定…」)。
    @EnvironmentObject private var missingFolders: MissingFolderSettings
    @Environment(\.locale) private var locale
    /// 対象フォルダの行の右クリックの「ファイルブラウザで表示」(2026-09-23)。
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    /// 対象フォルダの欄へフォルダをドラッグしている最中(受け口の強調)。
    @State private var isFolderDropTargeted = false

    /// 編集中のスマートシェルフ(新しく作るときは id の無いもの)。
    @State private var editing: SmartShelfEditorTarget?
    @State private var deleting: SmartShelf?

    var body: some View {
        ScrollView {
            // 後ろのウインドウでは左ペインを薄くする(InactiveWindowDimming。ファイルブラウザのツリーと同じ扱い)。節ごとに掛けるのは、
            // 対象フォルダの欄がドロップの受け口だから ―― ドラッグが乗っている間は、その節だけ濃く戻す。
            VStack(alignment: .leading, spacing: 14) {
                foldersSection.dimsInInactiveWindow(unless: isFolderDropTargeted)
                shelvesSection.dimsInInactiveWindow()
                browseSection.dimsInInactiveWindow()
                tagsSection.dimsInInactiveWindow()
                filterSection.dimsInInactiveWindow()
            }
            .padding(12)
        }
        .scrollIndicators(.automatic)
        .sheet(item: $editing) { target in
            SmartShelfEditorSheet(target: target) { saved in
                if store.shelf(withID: saved.id) != nil {
                    store.update(saved)
                } else {
                    store.add(saved)
                }
                state.selectedShelfID = saved.id
            }
        }
        // 取り消せない削除(DataUndoStack に積まない)なので、Finder の削除の確認と同じく「この操作は取り消せません。」だけを添える。
        .alert(
            "Delete the smart collection “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Cancel", role: .cancel) { deleting = nil }
            Button("Delete", role: .destructive) {
                if let deleting { store.removeShelf(id: deleting.id) }
                deleting = nil
            }
        } message: {
            Text("You can’t undo this action.")
        }
    }

    // MARK: スマートシェルフ

    private var shelvesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            SmartSidebarHeader(titleKey: "Smart Collections") {
                Button {
                    editing = SmartShelfEditorTarget(shelf: SmartShelf(
                        name: "", conditions: SmartShelfConditions(rules: [SmartShelfRule(field: .genre)])), isNew: true)
                } label: {
                    Image(systemName: "plus").panelIconButtonLabel()
                }
                .buttonStyle(.borderless)
                .disabled(!allowsEditing)
                .help("New Smart Collection…")
            }
            SmartSidebarRow(
                systemImage: "books.vertical", title: String(localized: "All Books", language: locale),
                count: state.shelfCounts[nil], isSelected: state.selectedShelfID == nil
            ) {
                state.selectedShelfID = nil
            }
            ForEach(store.shelves) { shelf in
                SmartSidebarRow(
                    systemImage: "line.3.horizontal.decrease.circle", title: shelf.name,
                    count: state.shelfCounts[shelf.id], isSelected: state.selectedShelfID == shelf.id
                ) {
                    state.selectedShelfID = shelf.id
                }
                .contextMenu {
                    Button("Edit Conditions…") { editing = SmartShelfEditorTarget(shelf: shelf, isNew: false) }
                        .disabled(!allowsEditing)
                    Button("Duplicate") {
                        store.duplicate(id: shelf.id, copySuffix: String(localized: " copy", language: locale))
                    }
                    .disabled(!allowsEditing)
                    Divider()
                    Button("Delete…", role: .destructive) { deleting = shelf }
                        .disabled(!allowsEditing)
                }
            }
        }
    }

    // MARK: 対象フォルダ

    /// 並ぶ本はここに登録したフォルダの中の本だけ(SmartLibraryCatalog の型コメント)。
    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SmartSidebarHeader(titleKey: "Target Folders") {
                Button {
                    catalog.reload()
                } label: {
                    Image(systemName: "arrow.clockwise").panelIconButtonLabel()
                }
                .buttonStyle(.borderless)
                .help("Look for Books Again")
            }
            ForEach(store.folders) { folder in
                HStack(spacing: 6) {
                    // 見つからないフォルダは印(押すと「場所を指定…」)。段 5。
                    if missingFolders.isMissing(folder.path) {
                        MissingFolderMark(path: folder.path, fileRecords: store.fileRecords, isEnabled: allowsEditing)
                    } else {
                        Image(systemName: folderAccess.isPathCovered(folder.url) ? "folder" : "folder.badge.questionmark")
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: folder.url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder.path)
                    Spacer(minLength: 0)
                    Button {
                        store.removeFolder(id: folder.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!allowsEditing)
                    .help("Remove This Folder")
                }
                .font(.callout)
                .panelOutlinedContent()
                .contentShape(Rectangle())
                // 右クリックで Finder / ファイルブラウザでフォルダを見に行く(2026-09-23、利用者の指示。外すのは右の −)。
                .contextMenu {
                    Button("Locate…") {
                        FolderSettingLocating.locate(path: folder.path, fileRecords: store.fileRecords, locale: locale)
                    }
                    .disabled(!allowsEditing || !missingFolders.isMissing(folder.path))
                    Divider()
                    Button("Show in Finder") { showFolderInFinder(folder.url) }
                    if revealInFileBrowser.isFeatureEnabled {
                        Button("Show in File Browser") { revealInFileBrowser(folder.url, isDirectory: true) }
                    }
                }
            }
            Button {
                addFolder()
            } label: {
                Label("Add Folder…", systemImage: "plus")
            }
            .buttonStyle(.link)
            .disabled(!allowsEditing)
            .panelOutlinedContent()
            if catalog.isTruncated {
                Text("Some folders have too many items, so not every book in them is shown.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .panelOutlinedContent()
            }
        }
        // ファイルブラウザ・Finder からフォルダを落として足す(2026-09-23)。シークレットウインドウでは受けない(ウインドウ全体の
        // 「本を開く」へ回る)。このウインドウのホームから運び出している本は受けない(HomeBookDragTracker)。
        .overlay {
            if isFolderDropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
        .modifier(SmartFolderDropTarget(
            isEnabled: allowsEditing, isTargeted: $isFolderDropTargeted,
            refusesDrop: { [weak appState] in appState.map { HomeBookDragTracker.isDragging(from: $0) } ?? false },
            receive: { urls in addDroppedFolders(urls) }
        ))
    }

    /// 対象フォルダを Finder で開く。在るかの確かめは FileIO の上で(ネットワークのボリュームで main を止めない)。
    private func showFolderInFinder(_ url: URL) {
        let path = url.path
        Task { @MainActor in
            if await FileIO.perform({ FileManager.default.fileExists(atPath: path) }) {
                FinderReveal.reveal(url)
            } else {
                UserFeedback.beep()
            }
        }
    }

    /// 対象フォルダの欄へ落とされたフォルダを足す(2026-09-23、利用者の指示。ファイルブラウザの右クリックの「スマートライブラリの
    /// 対象に追加」と同じ規則: 1 冊の本になるフォルダ・ファイルは足さない)。1 つも足せなければ鳴らす(足せたものは一覧に並ぶ)。
    private func addDroppedFolders(_ urls: [URL]) {
        guard allowsEditing, !urls.isEmpty else { return }
        // AppState は弱く持つ(応答しない共有から落とされたフォルダの確かめが終わらなくても、閉じたウインドウを生かし続けない。
        // 2026-09-23 の 3 回目の監査の低)。
        Task { @MainActor [weak appState, store, folderAccess] in
            let folders = await FileIO.perform {
                urls.filter { url in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                }
            }
            let result = await SmartLibraryTargetAdding.add(
                folders, store: store, folderAccess: folderAccess,
                isFeatureEnabled: { [weak appState] in
                    (appState?.preferences?.smartLibraryFeatureEnabled ?? false) && !(appState?.isPrivateWindow ?? true)
                }
            )
            if result?.added.isEmpty ?? true { UserFeedback.beep() }
            let locale = appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale
            // 1 冊の本になるフォルダは足さない。理由を名前つきで知らせる(ファイルブラウザの右クリックと同じ文言 ―― 以前はビープだけで、
            // 上のコメントと食い違っていた。2026-12-07、同定の外の点検表の G10)。
            if let appState, let refusedBooks = result?.refusedBooks, !refusedBooks.isEmpty {
                let problem = FileBrowserActions.bookFolderCannotBeSmartTarget(
                    names: refusedBooks.map(\.lastPathComponent), locale: locale)
                appState.postViewerNotice(problem.title + "\n" + problem.message)
            }
            // シークレットフォルダは足さない。黙って捨てると「落としたのに並ばない」になるので知らせる(X-7)。
            // リンク・エイリアス・ゴミ箱の中も同じく知らせる(段 5)。
            if let appState, let notice = result?.refusalNotice(locale: locale) {
                appState.postViewerNotice(notice)
            }
        }
    }

    /// 対象フォルダを足す。読む権限は FolderAccessStore に一本化(よく使う項目と同じ。SmartLibraryStore の型コメント)。
    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add", language: locale)
        panel.message = String(localized: "Choose folders to show in the smart library.", language: locale)
        // このウインドウのシート(2026-09-27。WindowSheet)。その間にスマートライブラリ機能が切られていたら足さない(上のドロップと同じ)。
        // 足すのはドロップと同じ口(段 5、UI の部品の共通化): 登録の確かめ・シークレットフォルダ・1 冊の本になるフォルダを同じ規則で断り、
        // 理由はホームの下に知らせる(AppState.postViewerNotice)。
        WindowSheet.beginChoosing(panel) { [weak appState] urls in
            guard let urls, appState?.preferences?.smartLibraryFeatureEnabled ?? false else { return }
            addDroppedFolders(urls)
        }
    }

    // MARK: ブラウザ

    /// 欄ごとのボタン(左ペインの幅いっぱい)。押すと選択パネルが出て、選んだ値(複数)はボタンの下に並ぶ
    /// (2026-09-22、利用者の指示。StackNest の上ペインのブラウザ列の代わり)。
    private var browseSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 見出しは「メタデータ」(「ブラウザ」では何を選ぶ所か読めなかった。2026-09-22、利用者の指示)。
            SmartSidebarHeader(titleKey: "Metadata") {
                let addable = SmartFacetField.arrangeable.filter { !state.facetFields.contains($0) }
                Menu {
                    ForEach(addable, id: \.self) { field in
                        Button(LocalizedStringKey(field.titleKey)) { state.addFacetField(field) }
                    }
                } label: {
                    Image(systemName: "plus").panelIconButtonLabel()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .panelOutlinedContent()
                .disabled(addable.isEmpty)
                .help("Add Browser Button")
            }
            ForEach(state.facetFields, id: \.self) { field in
                SmartFacetButton(state: state, field: field, allowsPinning: allowsEditing)
            }
        }
    }

    // MARK: タグ

    /// タグの節(2026-11-03、利用者の指示: タグの項目は独立させ、いちばん上に更新のボタン)。
    ///
    /// **タグは自動では更新しない**(`SmartLibraryCatalog.refreshTags`)ので、更新は文字のリンクでなく、はっきりボタンに見える形にする。形は下の欄のボタンと
    /// 同じ作り: 標準の `.bordered` は地が半透明で、面を文字の色で塗ると文字ごと消える(CLAUDE.md の表)。ファイルに書かないのでシークレットウインドウでも
    /// 押せる(「本を探し直す」と同じ)。読んでいる間はボタンの中に進み具合を出す(NAS では数秒かかる)。
    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmartSidebarHeader(titleKey: "Tags") { EmptyView() }
            SmartTagRefreshButton(isRefreshing: catalog.isRefreshingTags) {
                catalog.refreshTags()
            }
            .disabled(catalog.isRefreshingTags || catalog.isLoading || store.folders.isEmpty)
            SmartFacetButton(state: state, field: .tags, allowsPinning: allowsEditing)
        }
    }

    // MARK: 絞り込み

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmartSidebarHeader(titleKey: "Filter") {
                if state.isNarrowing {
                    Button("Clear All") { state.clearNarrowing() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .panelOutlinedContent()
                }
            }
            SmartKindPicker(selection: $state.quickFilter.kinds)
            SmartFilterPicker(titleKey: "Reading Status", selection: $state.quickFilter.readState,
                              options: SmartReadState.allCases.map { ($0, $0.titleKey) })
            SmartFilterPicker(titleKey: "Added", selection: $state.quickFilter.addedWithinDays,
                              options: Self.dayOptions)
            SmartFilterPicker(titleKey: "Last Read", selection: $state.quickFilter.readWithinDays,
                              options: Self.dayOptions)
        }
    }

    private static let dayOptions: [(Int, String)] = [
        (1, "Today"), (7, "In the last 7 days"), (30, "In the last 30 days"), (90, "In the last 90 days"),
        (365, "In the last year"),
    ]
}

/// 節の見出し(小さな灰色の文字と、右端の操作)。コレクションの画面の左ペインも同じものを使う(CollectionSidebar。2026-12-05 ――
/// 左ペインの見出しの形を画面の間で揃える)。
struct SmartSidebarHeader<Trailing: View>: View {
    let titleKey: LocalizedStringKey
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 4) {
            Text(titleKey)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .panelOutlinedContent()
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 22)
    }
}

/// スマートシェルフの行(選んでいる行はアクセントの地。本棚のチップと同じ強調)。
private struct SmartSidebarRow: View {
    let systemImage: String
    let title: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .frame(width: 16)
            Text(verbatim: title.isEmpty ? " " : title)
                .lineLimit(1)
                .truncationMode(.tail)
                // 省略された名前の全体(2026-10-12)。
                .help(title)
            Spacer(minLength: 4)
            if let count {
                Text(verbatim: "\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(SelectionEmphasis.foreground(isActive: appearsActive)) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .panelOutlinedContent(isEnabled: !isSelected)
        .foregroundStyle(isSelected ? SelectionEmphasis.foreground(isActive: appearsActive) : Color.primary)
        .background(shape.fill(isSelected ? SelectionEmphasis.fill(isActive: appearsActive) : Color.clear))
        .panelOutlinedAccent(in: shape, isEnabled: isSelected)
        .contentShape(shape)
        .onTapGesture(perform: action)
    }
}

/// 値の見出し(「(空)」と、形式の欄の値は訳す)。
private func smartFacetLabel(_ value: SmartFacetValue, field: SmartFacetField, locale: Locale) -> String {
    switch value {
    case .empty: return String(localized: "(empty)", language: locale)
    case .value(let v):
        if field == .kind, let kind = SmartBookKind(rawValue: v) {
            return String(localized: String.LocalizationValue(kind.titleKey), language: locale)
        }
        return v
    }
}

/// ブラウザの欄のボタン 1 つ(左ペインの幅いっぱい)と、その下の選んだ値。
///
/// ボタンの地は薄い(`Color.primary.opacity(0.07)`)ので、文字には輪郭を掛ける(CLAUDE.md の表)。選んだ値のチップも同じ。
/// 右クリックで欄を替える・ボタンを外す。
private struct SmartFacetButton: View {
    @ObservedObject var state: SmartLibraryViewState
    let field: SmartFacetField
    /// ピン留めを変えられるか(`SmartFacetPanel.allowsPinning`)。
    let allowsPinning: Bool
    @Environment(\.locale) private var locale
    @State private var isShowingPanel = false

    var body: some View {
        let selected = state.facetSelection[field].sorted(by: SmartFacetValue.precedes)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            Button {
                isShowingPanel.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(field.titleKey))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !selected.isEmpty {
                        Text(verbatim: "\(selected.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .panelOutlinedContent()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(shape.fill(Color.primary.opacity(0.07)))
                .panelOutlinedFrame(in: shape)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isShowingPanel, arrowEdge: .trailing) {
                SmartFacetPanel(state: state, field: field, allowsPinning: allowsPinning)
            }
            .contextMenu {
                // タグのボタンは節に固定(`SmartFacetField.arrangeable`)なので、替える・外すは出さない。
                if field != .tags {
                    Menu("Change Field") {
                        ForEach(SmartFacetField.arrangeable, id: \.self) { candidate in
                            Button(LocalizedStringKey(candidate.titleKey)) {
                                state.replaceFacetField(field, with: candidate)
                            }
                            .disabled(candidate == field)
                        }
                    }
                }
                Button("Clear Selection") { state.clearFacet(field) }
                    .disabled(selected.isEmpty)
                if field != .tags {
                    Divider()
                    Button("Remove Button") { state.removeFacetField(field) }
                }
            }
            if !selected.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(selected, id: \.self) { value in
                        SmartSelectedValueChip(title: smartFacetLabel(value, field: field, locale: locale)) {
                            state.toggleFacet(value, in: field)
                        }
                    }
                }
            }
        }
    }
}

/// 「タグを更新」のボタン(左ペインの幅いっぱい)。タグは自動では更新しないので、押す場所が一目で分かるように色を塗る(2026-11-03、利用者の要望)。
///
/// **色はアクセントにしない**(利用者の指定): この画面では選択中の行・選んだ値がアクセントなので、塗ると「選ばれている」ように読める。
/// 赤・橙・黄は警告に、緑は完了に読めるので、青緑の固定色にした。不透明の地に白い文字なので文字に輪郭は掛けないが、面を同じ色で塗ると形が
/// 消えるので枠は掛ける(CLAUDE.md の表)。
private struct SmartTagRefreshButton: View {
    let isRefreshing: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    /// 白い文字とのコントラストは 5:1 ほど。
    private static let fill = Color(red: 0.04, green: 0.47, blue: 0.52)
    /// 押せないとき。透明度で薄めると面の色が透けて文字が消えるので、不透明のまま色を抜く。
    private static let disabledFill = Color(red: 0.50, green: 0.60, blue: 0.62)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                if isRefreshing {
                    // 地の色に関わらず白い回転表示にする(外観が明るいと黒くなり、この地では見えにくい)。
                    ProgressView()
                        .controlSize(.mini)
                        .environment(\.colorScheme, .dark)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                Text("Update Tags")
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(shape.fill(isEnabled || isRefreshing ? Self.fill : Self.disabledFill))
            .panelOutlinedFrame(in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("Read the Finder tags of the books in the target folders again")
    }
}

/// 選んだ値のチップ(× で外す)。地は薄いので輪郭を掛ける。
private struct SmartSelectedValueChip: View {
    let title: String
    let onRemove: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 3) {
            Text(verbatim: title)
                .lineLimit(1)
                .truncationMode(.middle)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Remove")
        }
        .font(.caption)
        .panelOutlinedContent()
        .padding(.leading, 7)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(shape.fill(Color.accentColor.opacity(0.18)))
        .panelOutlinedFrame(in: shape)
        .help(title)
    }
}

/// ボタンを押すと出る選択パネル(ポップオーバー。中身は macOS が不透明に描くので輪郭は要らない)。
///
/// 上に検索欄、その下に**ピン留めした値**(よく使う値。アプリで共有して保存、`SmartLibraryStore.pins`)、続けてすべての値
/// (ピン留めした値もこちらに残す ―― 2026-09-22、利用者の指示)。行を押すと選ぶ / 外す(複数選べる)。
/// ピンは行の右端に**いつも出し**、ピン留めしているかは色で見せる(ポインタを乗せたときだけ出していたら、ピン留めが
/// できること自体に気づけなかった。2026-09-22、利用者の指摘)。
private struct SmartFacetPanel: View {
    @ObservedObject var state: SmartLibraryViewState
    let field: SmartFacetField
    /// ピン留めを変えられるか。**シークレットウインドウでは淡色**(ピンは `SmartLibraryStore` に保存され、保存データの書き出しにも入る。
    /// 2026-09-23 の監査まではシークレットウインドウでも書けた)。ピン留めした値を上に出すこと(読むだけ)は変わらない。
    let allowsPinning: Bool
    @EnvironmentObject private var store: SmartLibraryStore
    @Environment(\.locale) private var locale
    @State private var query = ""

    private struct Row: Identifiable {
        let value: SmartFacetValue
        let title: String
        let count: Int
        let isPinned: Bool
        /// 行の識別子。**ピン留めの節とすべての節で別にする** ―― ピン留めした値は両方の節に出るので、値だけを識別子にすると
        /// 同じ LazyVStack の中で重なり、すべての節の行が空白で描かれた(2026-09-22 の実機検証)。
        let section: String
        var id: String { "\(section)|\(value)" }
    }

    var body: some View {
        let selected = state.facetSelection[field]
        let (pinned, others) = rows(selected: selected)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // 標準の検索欄(虫眼鏡と消去ボタン。2026-10-24、利用者の決定: 部品を標準に寄せる)。
                SmartFacetSearchField(text: $query, placeholder: String(localized: "Search", language: locale))
                Button("Clear Selection") { state.clearFacet(field) }
                    .disabled(selected.isEmpty)
            }
            .padding(8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if !pinned.isEmpty {
                        Section {
                            ForEach(pinned) { row in rowView(row, isSelected: selected.contains(row.value), isPinned: true) }
                        } header: {
                            sectionHeader("Pinned")
                        }
                    }
                    Section {
                        ForEach(others) { row in
                            rowView(row, isSelected: selected.contains(row.value), isPinned: row.isPinned)
                        }
                    } header: {
                        if !pinned.isEmpty { sectionHeader("All") }
                    }
                    if pinned.isEmpty, others.isEmpty {
                        Text("No Matches")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(width: 300, height: 380)
    }

    /// ピン留めした値(冊数が 0 でも出す ―― 覚えておいた場所が消えないように)と、すべての値(ピン留めした値も含む)。
    /// どちらも検索で絞る。
    private func rows(selected: Set<SmartFacetValue>) -> (pinned: [Row], others: [Row]) {
        let counts = state.facetValues[field] ?? []
        var countByValue: [SmartFacetValue: Int] = [:]
        for entry in counts { countByValue[entry.value] = entry.count }
        let pinnedValues = Set(store.pins[field] ?? [])
        // 候補に無くなっても、選んでいる値とピン留めした値は出す(外せるように)。
        var all = counts.map(\.value)
        for value in pinnedValues.union(selected) where countByValue[value] == nil { all.append(value) }
        all.sort(by: SmartFacetValue.precedes)
        let needle = LibrarySearchQuery.normalized(query.trimmingCharacters(in: .whitespaces))
        var pinned: [Row] = []
        var others: [Row] = []
        for value in all {
            let title = smartFacetLabel(value, field: field, locale: locale)
            if !needle.isEmpty, !LibrarySearchQuery.normalized(title).contains(needle) { continue }
            let isPinned = pinnedValues.contains(value)
            let count = countByValue[value] ?? 0
            if isPinned { pinned.append(Row(value: value, title: title, count: count, isPinned: true, section: "pinned")) }
            // ピン留めした値でも、冊数が 0 のもの(候補に無いもの)は上にだけ出す。
            if !isPinned || countByValue[value] != nil || selected.contains(value) {
                others.append(Row(value: value, title: title, count: count, isPinned: isPinned, section: "all"))
            }
        }
        return (pinned, others)
    }

    private func sectionHeader(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(.bar)
    }

    private func rowView(_ row: Row, isSelected: Bool, isPinned: Bool) -> some View {
        SmartFacetPanelRow(
            title: row.title, count: row.count, isSelected: isSelected, isPinned: isPinned,
            allowsPinning: allowsPinning,
            onToggle: { state.toggleFacet(row.value, in: field) },
            onPin: { [allowsPinning] in
                guard allowsPinning else { return }
                store.togglePin(row.value, in: field)
            }
        )
    }
}

private struct SmartFacetPanelRow: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let isPinned: Bool
    let allowsPinning: Bool
    let onToggle: () -> Void
    let onPin: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            // 標準のチェックボックス(2026-10-24。それまでは SF Symbols の四角を自前で描いていた)。押すと行を押したのと同じ。
            Toggle("", isOn: Binding(get: { isSelected }, set: { _ in onToggle() }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            Text(verbatim: title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(verbatim: "\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button(action: onPin) {
                Image(systemName: "pin.fill")
                    .foregroundStyle(isPinned ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
            }
            .buttonStyle(.borderless)
            .disabled(!allowsPinning)
            // 淡色のボタンは押しても何もしないが、押したところが行の onTapGesture に落ちて**値を選んでしまった**(実機 2026-09-23、
            // シークレットウインドウ)。淡色の間はピンの上の押下を受け止めて捨てる。
            .overlay {
                if !allowsPinning {
                    Color.clear.contentShape(Rectangle()).onTapGesture {}
                }
            }
            .help(isPinned ? "Unpin" : "Pin")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .opacity(count == 0 && !isSelected ? 0.5 : 1)
        .background(isHovering ? Color.primary.opacity(0.06) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { isHovering = $0 }
        .help(title)
    }
}

/// 値の選択パネルの検索欄。標準の `NSSearchField`(虫眼鏡・消去ボタン・Esc で空にする)。打つたびに絞り込む。
private struct SmartFacetSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>?
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text?.wrappedValue = field.stringValue
        }
        @objc func searched(_ sender: NSSearchField) { text?.wrappedValue = sender.stringValue }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
    }

    static func dismantleNSView(_ field: NSSearchField, coordinator: Coordinator) {
        coordinator.text = nil
        field.delegate = nil
        field.target = nil
    }
}

/// 絞り込みのポップアップボタンの幅(4 つとも同じ幅に揃える ―― 2026-09-22、利用者の指摘)。
private let smartFilterPopUpWidth: CGFloat = 140

/// 絞り込みの 1 行: 見出しと、ポップアップボタン。
///
/// **ボタンは標準の `NSPopUpButton`**(2026-10-24、利用者の決定: Finder の検索条件・表示オプションと同じ部品にする)。それまでは
/// 自前の Button + ポップオーバーで、(1)SwiftUI の Menu は項目を 1 つ押すたびに閉じるので形式を続けて何個も選べない(利用者の指摘)、
/// (2)Menu はラベルに付けた幅を OS の版によって無視する(SettingsPicker.widthProbe のコメント)、の 2 つを避けていた。
/// `NSPopUpButton` は幅をそのまま守り、選ぶと閉じる動きは 1 つだけ選ぶ絞り込みにはそのまま合う。複数を選ぶ「本の形式」だけは、
/// 押したときにメニューの代わりにポップオーバーを出す(`SmartFilterPopUpButton.onPress`。macOS では SwiftUI のメニューを
/// 開いたままにする指定 `menuActionDismissBehavior(.disabled)` が使えない ―― Apple の資料の対応 OS に macOS が無い)。
///
/// ■ すりガラス面の決まりごと
/// 見出しの文字には輪郭を掛ける。ボタンは**後ろに不透明な地(テキスト欄の色)と細い縁を敷く**(ホームの検索欄 WelcomeSearchField と
/// 同じ扱い)。標準のポップアップボタンの地は半透明で、面を文字と同じ色で塗りつぶすと(ダーク表示で白・ライト表示で黒)ボタンが文字ごと
/// 消えた(2026-10-24 の実機。最初は「不透明なベゼルを持つ部品」と判断して何も敷いていなかった)。ボタンには輪郭を掛けない。
private struct SmartFilterRow<Control: View>: View {
    let titleKey: LocalizedStringKey
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 6) {
            Text(titleKey)
                .font(.callout)
                .lineLimit(1)
                .panelOutlinedContent()
            Spacer(minLength: 4)
            control
                .background(
                    RoundedRectangle(cornerRadius: smartFilterGroundCornerRadius, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: smartFilterGroundCornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        .allowsHitTesting(false)
                )
        }
    }
}

/// 絞り込みのボタンの後ろに敷く地の角の丸み(小さいポップアップボタンのベゼルの角に合わせる)。
private let smartFilterGroundCornerRadius: CGFloat = 6

/// 標準の `NSPopUpButton`(小さいサイズ)。`items` の nil は区切り線。
private struct SmartFilterPopUpButton: NSViewRepresentable {
    let items: [String?]
    let selectedIndex: Int
    /// 値があれば、押したときにメニューを開かずにこれを呼ぶ(複数を選ぶポップオーバーを出す「本の形式」)。
    var onPress: (() -> Void)?
    var onSelect: (Int) -> Void = { _ in }

    final class PopUp: NSPopUpButton {
        var onPress: (() -> Void)?
        override func mouseDown(with event: NSEvent) {
            if let onPress { onPress() } else { super.mouseDown(with: event) }
        }
        // キー操作(スペース)で押されたときも同じ。
        override func performClick(_ sender: Any?) {
            if let onPress { onPress() } else { super.performClick(sender) }
        }
        // VoiceOver などのアクセシビリティの「押す」も同じ(2026-10-24: AX の押す・メニューを表示は performClick を通らず、
        // 「指定なし」1 項目だけのメニューが開いた)。
        override func accessibilityPerformPress() -> Bool {
            guard let onPress else { return super.accessibilityPerformPress() }
            onPress()
            return true
        }
        override func accessibilityPerformShowMenu() -> Bool {
            guard let onPress else { return super.accessibilityPerformShowMenu() }
            onPress()
            return true
        }
    }

    final class Coordinator: NSObject {
        var onSelect: ((Int) -> Void)?
        var items: [String?] = []
        @objc func selectionChanged(_ sender: NSPopUpButton) { onSelect?(sender.indexOfSelectedItem) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PopUp {
        let button = PopUp(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    func updateNSView(_ button: PopUp, context: Context) {
        let coordinator = context.coordinator
        if coordinator.items != items || button.numberOfItems != items.count {
            button.removeAllItems()
            for item in items {
                if let item { button.menu?.addItem(NSMenuItem(title: item, action: nil, keyEquivalent: "")) }
                else { button.menu?.addItem(.separator()) }
            }
            coordinator.items = items
        }
        if button.indexOfSelectedItem != selectedIndex, items.indices.contains(selectedIndex) {
            button.selectItem(at: selectedIndex)
        }
        coordinator.onSelect = onSelect
        button.onPress = onPress
        button.toolTip = items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PopUp, context: Context) -> CGSize? {
        CGSize(width: smartFilterPopUpWidth, height: nsView.intrinsicContentSize.height)
    }

    // AppKit の部品が閉包を窓より長く持たないように外す(CLAUDE.md の NSViewRepresentable の決まり)。
    static func dismantleNSView(_ button: PopUp, coordinator: Coordinator) {
        button.onPress = nil
        coordinator.onSelect = nil
        button.target = nil
    }
}

/// 形式の絞り込み(複数選べる ―― 2026-09-22、利用者の指示)。何も選ばなければ全部。見た目はほかの 3 つと同じポップアップボタンで、
/// 押すとポップオーバーに標準のチェックボックスが並び、開いたまま何個でも付け外しできる。外をクリックするか「指定なし」を押すと閉じる
/// (「指定なし」は全部外す)。
private struct SmartKindPicker: View {
    @Binding var selection: Set<SmartBookKind>
    @Environment(\.locale) private var locale
    @State private var isOpen = false

    var body: some View {
        SmartFilterRow(titleKey: "Book Format") {
            SmartFilterPopUpButton(items: [currentTitle], selectedIndex: 0, onPress: { isOpen.toggle() })
                .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Button("Any") {
                            selection = []
                            isOpen = false
                        }
                        .buttonStyle(.link)
                        Divider()
                        ForEach(SmartBookKind.allCases, id: \.self) { kind in
                            Toggle(LocalizedStringKey(kind.titleKey), isOn: Binding(
                                get: { selection.contains(kind) },
                                set: { isOn in
                                    if isOn { selection.insert(kind) } else { selection.remove(kind) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                    .padding(12)
                    .fixedSize()
                }
        }
    }

    private var currentTitle: String {
        let chosen = SmartBookKind.allCases.filter(selection.contains)
        guard !chosen.isEmpty else { return String(localized: "Any", language: locale) }
        return chosen.map { String(localized: String.LocalizationValue($0.titleKey), language: locale) }
            .joined(separator: ", ")
    }
}

/// 1 つだけ選ぶ絞り込み(読書の状態・追加日・最後に読んだ日)。標準のポップアップボタンで、先頭が「指定なし」、区切り線の下に選択肢。
private struct SmartFilterPicker<Value: Hashable>: View {
    let titleKey: LocalizedStringKey
    @Binding var selection: Value?
    let options: [(Value, String)]
    @Environment(\.locale) private var locale

    var body: some View {
        let titles = options.map { String(localized: String.LocalizationValue($0.1), language: locale) }
        // 並び: 「指定なし」(0)・区切り線(1)・選択肢(2…)。
        let selectedIndex = selection.flatMap { value in options.firstIndex { $0.0 == value } }.map { $0 + 2 } ?? 0
        SmartFilterRow(titleKey: titleKey) {
            SmartFilterPopUpButton(
                items: [String(localized: "Any", language: locale), nil] + titles,
                selectedIndex: selectedIndex,
                onSelect: { [options] index in
                    selection = index >= 2 && options.indices.contains(index - 2) ? options[index - 2].0 : nil
                }
            )
        }
    }
}

// MARK: - 右ペイン

/// 右: 見出し(棚の名前・検索・並べ替え・大きさ)と表紙のグリッド。
struct SmartLibraryContent: View {
    @ObservedObject var home: WelcomeLibraryState
    @ObservedObject var state: SmartLibraryViewState
    let allowsEditing: Bool

    @EnvironmentObject private var catalog: SmartLibraryCatalog
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var launchCoordinator: LaunchCoordinator
    /// 開く前の確かめで、起動直後のフォルダの許可の裏の解決を待つ(withResolvedURL。O-5)。
    @EnvironmentObject private var folderAccess: FolderAccessStore
    /// 右クリックの「コレクションを作成」「コレクションに登録」(2026-09-23、利用者の指示。ファイルブラウザの右クリックと同じ)。
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    /// 右クリックの「本の書き出し」(2026-09-23)。
    @EnvironmentObject private var preferences: AppPreferences
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @EnvironmentObject private var readingStates: ReadingStateStore
    /// 表紙の下の文字の大きさ(行の高さの見積もり)と、ホイール1ノッチのスクロール量。
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser
    @Environment(\.locale) private var locale
    /// 文字の輪郭の太さ(リスト表示の AppKit のセルへ渡す。すりガラス面の決まりごと)。
    @Environment(\.panelContentOutlineWidth) private var outlineWidth
    @FocusState private var isSearchFocused: Bool
    /// グリッドがキーの行き先か(矢印キー・Return を受ける。選択の枠の色もこれで決まる ―― `SelectionEmphasisBorder`)。
    @FocusState private var isGridFocused: Bool
    /// 余白から帯を引いてまとめて選ぶ(MarqueeSelection。`@State` で持つだけで購読しない理由は CollectionGridView の同じ宣言)。
    @State private var marquee = MarqueeSelection()
    /// 右クリックの相手の枠(HomeContextMenuTargetBorder)。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()

    /// 「本が見つかりません」の相手と理由(2026-10-04 の監査 O-5。以前はパスだけで、理由を書き分けなかった)。
    @State private var missingBook: MissingBook?

    private struct MissingBook {
        let path: String
        let presence: SmartBookOpenProbe.Presence
    }

    /// 「本が見つかりません」の題(コレクションの同じアラートと同じ文 ―― BookNotFoundText。外しているだけなら「消えた」と読ませない)。
    private func missingBookTitle(_ missing: MissingBook) -> String {
        let name = (missing.path as NSString).lastPathComponent
        let reason: BookNotFoundText.Reason = switch missing.presence {
        case .volumeNotConnected: .volumeNotConnected
        case .unreadable: .unreadable
        case .missing, .present: .missing
        }
        return BookNotFoundText.title(name: name, reason: reason, locale: locale)
    }
    /// グリッドのスクロール位置。選んだ枠を見える位置へ動かすときは、行の位置を実測から割り出して pt で渡す
    /// (`PanelListScrollTracker` の型コメント: Lazy コンテナの `scrollTo(id:anchor:)` は遠い行へ届かない)。
    @State private var scrollPosition = ScrollPosition()
    @State private var scrollTracker = PanelListScrollTracker(verticalPadding: Self.gridPadding, rowSpacing: Self.spacing)
    /// 寸法を実測する前に頼まれた「見せる」相手(実測が届いたらやり直す)。
    @State private var pendingRevealID: String?
    /// `pendingRevealID` の見せ方(束から出た: 戻す位置と、見えていなければ中央へ。`SmartLibraryViewState.RevealRequest`)。
    @State private var pendingRevealPlacement: RevealPlacement?

    private struct RevealPlacement: Equatable {
        var restoringY: CGFloat?
        var centered: Bool
    }
    /// 本を開いて戻ってきたとき・リストから切り替えたときに、離れたときの位置へ戻す段取り(HomeScrollMemory)。
    @State private var scrollRestorer = HomeScrollRestorer()
    /// 画面外の表紙を手放すための帳簿(型コメントは CollectionGridView「画面外のカバーを手放す」)。2026-09-22 の監査で指摘:
    /// ここだけ帳簿が無く、表紙の CGImage はセルの `@State` に残る ―― 絵は提供役の mmap 領域を共有するので、提供役の
    /// メモリの上限(96 MB)で追い出されても本体は残り、2,439 冊を端まで流すと 1.7 GB ほどがペインを閉じるまで残る計算だった。
    var cellImageBudget = LazyCellImageBudget.ViewState(byteBudget: Self.coverByteBudget, memoryUsageRole: .smartLibraryCells)
    /// グリッドの見えている大きさ(帳簿の下限セル数を見積もるためだけ)。
    @State private var gridSize: CGSize = .zero
    /// グリッドを描いている `NSScrollView` の入れ物(ホイール1ノッチのスクロール量。`HomeWheelScroll`)。
    @State private var scrollBox = ScrollGeometryBox()
    /// 「コレクションに登録」のサブメニューの中身の控え(右クリックのメニューはセルの本体評価のたびに組まれる。
    /// CollectionMenuLibrary.libraries)。本体評価の中で書き換えるので `@State` の値ではなく入れ物に持つ。
    @State private var collectionMenuCache = CollectionMenuCacheBox()
    /// 操作の結果の知らせ(「コレクションに登録」。ファイルブラウザの FileBrowserState.showToast と同じ見た目・長さ)。
    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?
    /// 出している「本の書き出し」のシート。
    @State private var exportRequest: HomeBookExportRequest?
    /// レイアウトの DB が変わった回数(本ごとの「切り取るときに残す位置」を読み直す契機。`cropAnchor(for:)`)。
    /// LayoutStore はこの種の変更で publish しない(CoverOverrideController.revision のコメント)ので、知らせを数える。
    @State private var layoutRevision = 0

    private static let spacing: CGFloat = 16
    private static let gridPadding: CGFloat = 16
    /// 画面外に残ってよい表紙の総量(コレクションの一覧と同じ)。
    private static let coverByteBudget = 64 * 1024 * 1024

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                // 後ろのウインドウでは操作列を薄くする(InactiveWindowDimming)。
                .dimsInInactiveWindow()
            WelcomeSeparator(axis: .horizontal)
            // まだ一度も集め終えていない・集めている最中で並べる本がまだ無い間は、「本がありません」ではなく読み込み中
            // (SmartLibraryCatalog.hasLoaded のコメント)。
            if (!catalog.hasLoaded || catalog.isLoading), state.gridItems.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.gridItems.isEmpty {
                emptyMessage
            } else if state.viewMode == .list {
                list
            } else {
                grid
            }
        }
        // メニューバーの「ホーム」▸「検索」(⌘F)。
        .onChange(of: home.menuRequest) { _, _ in
            if home.takeMenuRequest(where: { if case .focusSearch = $0 { true } else { false } }) != nil {
                isSearchFocused = true
            }
        }
        // Finder のエイリアスの元が見つからないときと同じ、ウインドウから切り離したダイアログ(docs/09「ダイアログとシートの作法」)。
        .task(id: missingBook?.path) {
            guard let missing = missingBook else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = missingBookTitle(missing)
            alert.addButton(withTitle: String(localized: "OK", language: locale))
            _ = WindowSheet.runAsFinderDialog(alert)
            missingBook = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .layoutDataDidChange)) { _ in
            layoutRevision &+= 1
        }
        .homeBookExportSheet($exportRequest, allowsCoverSelection: !appState.isPrivateWindow)
        // メニューバーの「Finder で表示」「ファイルブラウザで表示」(2026-09-23。選んでいる 1 冊。HomeMenuState.singleSmartBookTarget)。
        .onChange(of: home.menuRequest) { _, _ in
            handleBookMenuRequest()
        }
        // 操作の結果の知らせ。一覧の下に浮かべ、クリックは一覧へ通す(FileBrowserPane と同じ作り。文字の輪郭は OverlayToast が掛ける)。
        .overlay(alignment: .bottom) {
            ZStack {
                if let toastMessage {
                    OverlayToast(message: toastMessage)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: toastMessage)
        }
        .onDisappear { toastDismissTask?.cancel() }
    }

    private var header: some View {
        WelcomePaneHeaderLayout {
            HStack(spacing: 8) {
                // シリーズの束を開いている間は、戻るボタンとシリーズ名(束の一覧へ戻る)。
                if let series = state.openedGroup {
                    Button {
                        state.openedGroup = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .panelIconButtonLabel()
                    }
                    .buttonStyle(.borderless)
                    // Esc はここ(キー等価)では受けない(2026-10-04 の監査 SL-5)。キー等価は焦点のある欄の keyDown より先に
                    // 処理されるので、インスペクタの題名欄で Esc を押すと束から出た(実測)。グリッドの `handleKey` とリストの
                    // keyDown が、一覧に焦点があるときだけ受ける(ライブラリのグリッド ―― HomeGridInteraction ―― と同じ)。
                    .help(String(format: String(localized: "Back to %@", language: locale),
                                 state.selectedShelf?.name ?? String(localized: "All Books", language: locale)))
                    Text(verbatim: series)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(series)
                } else {
                    let shelfName = state.selectedShelf?.name ?? String(localized: "All Books", language: locale)
                    Text(verbatim: shelfName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(shelfName)
                }
                Text(verbatim: countText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if catalog.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .panelOutlinedContent()

            WelcomeSearchField(text: $state.searchText, prompt: "Search Books", focus: $isSearchFocused)

            HStack(spacing: 6) {
                // 表紙の大きさはグリッドのときだけ(ファイルブラウザのアイコンの大きさと同じ置き方。左へ伸びるので、出し入れしても
                // 右のボタンは動かない)。
                if state.viewMode == .grid {
                    Slider(value: $state.coverSize, in: SmartLibraryViewState.coverSizeRange)
                        .frame(width: 110)
                        .panelControlWell()
                        .help("Cover Size")
                }
                // 並びはファイルブラウザと同じ: 表示切替(アイコン → リスト)のすぐ右に並べ替え、そのあとに束ねる
                // (2026-09-27、利用者の指摘。それまでは束ねるが表示切替と並べ替えの間に挟まっていた)。
                PanelViewModeButton(systemImage: "square.grid.2x2", helpKey: "as Icons",
                                    isSelected: state.viewMode == .grid) { state.viewMode = .grid }
                PanelViewModeButton(systemImage: "list.bullet", helpKey: "as List",
                                    isSelected: state.viewMode == .list) { state.viewMode = .list }
                sortMenu
                groupingMenu
                // いちばん右はインスペクタ(右ペイン)の出し入れ(2026-12-05 から、どの画面でも操作列の右端)。
                HomeInspectorToggleButton(state: home)
            }
        }
    }

    /// 束ねない / シリーズで束ねる / 著者で束ねる。束ねている間はアイコンが塗りつぶしになる。
    /// 形は並べ替えのメニューと同じ(WelcomeSortMenu の決まり事: fixedSize と、Menu 自体への輪郭)。
    private var groupingMenu: some View {
        Menu {
            Picker(selection: $state.grouping) {
                ForEach(SmartGrouping.allCases, id: \.self) { grouping in
                    Text(LocalizedStringKey(grouping.titleKey)).tag(grouping)
                }
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: state.grouping == .none ? "square.stack" : "square.stack.fill")
                .panelIconButtonLabel()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .panelOutlinedContent()
        .help(String(localized: String.LocalizationValue(state.grouping.titleKey), language: locale))
    }

    private var countText: String {
        if state.openedGroup != nil {
            return String(format: String(localized: "%lld books", language: locale), state.gridItems.count)
        }
        let visible = state.visibleBooks.count
        let total = state.shelfBookCount
        if visible == total {
            return String(format: String(localized: "%lld books", language: locale), total)
        }
        return String(format: String(localized: "%1$lld of %2$lld books", language: locale), visible, total)
    }

    private var sortMenu: some View {
        Menu {
            Picker(selection: Binding(get: { state.sortKey }, set: { key in
                state.sortKey = key
                state.sortAscending = key.defaultAscending
            })) {
                ForEach(SmartSortKey.allCases, id: \.self) { key in
                    Text(LocalizedStringKey(key.titleKey)).tag(key)
                }
            } label: { EmptyView() }
            .pickerStyle(.inline)
            Divider()
            Picker(selection: $state.sortAscending) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .panelIconButtonLabel()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // WelcomeSortMenu と同じ決まり事(fixedSize と、Menu 自体への輪郭)。
        .fixedSize()
        .panelOutlinedContent()
        .help("Sort By")
    }

    private var emptyMessage: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Text(catalog.books.isEmpty ? "No books to show" : "No books match")
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            Text(catalog.books.isEmpty
                 ? "Books in the target folders you add on the left appear here."
                 : "Change the conditions or the filters on the left.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .panelOutlinedContent()
            if state.isNarrowing {
                Button("Clear All Filters") { state.clearNarrowing() }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// その本の表紙を切るときに残す位置(2026-09-23、利用者の要望)。ライブラリと同じく**本ごとの指定
    /// (`BookLayoutSettings.coverCropAnchor`)があればそれ、無ければ環境設定の既定**(ライブラリでは既定がライブラリの設定)。
    /// 本ごとの指定の列はライブラリと共有 ―― 1 冊の表紙の見せ方は、どこに並べても同じ所を残す。
    /// `layoutRevision` を読んで、指定が変わったら描き直させる。
    private func cropAnchor(for book: SmartBook) -> CoverCropAnchor {
        _ = layoutRevision
        return layoutStore.bookLayoutSettings(forBookID: book.id)?.coverCropAnchor ?? preferences.smartLibraryCoverCropAnchor
    }

    /// 帳簿の下限セル数(CollectionGridView.minimumCellCount と同じ見積もり。表紙 + 下の 2 行)。
    private var minimumCellCount: Int {
        LazyCellImageBudget.minimumCellCount(
            visibleSize: gridSize, cellWidth: state.coverSize,
            cellHeight: state.coverSize * preferences.smartLibraryCoverShape.heightRatio + 30,
            spacing: Self.spacing, padding: Self.gridPadding
        )
    }

    /// セルが表紙を持った(帳簿に付ける)。
    private func noteRetained(_ image: CGImage) {
        cellImageBudget.note(retaining: image, minimumCellCount: minimumCellCount)
    }

    /// グリッドの作り直しの鍵。帳簿の世代に加えて、並ぶものが総入れ替えになる場面(棚の切り替え・束を開く/戻る)でも
    /// 作り直す ―― Lazy コンテナは ForEach の中身が入れ替わっても前のセルを手放さない(CollectionGridView の gridID と同じ)。
    private var gridID: String {
        "\(cellImageBudget.epoch)|\(state.selectedShelfID?.uuidString ?? "")|\(state.openedGroup ?? "")"
    }

    /// 列の数(グリッドの割り付けと同じ式)。矢印キーの上下の移動量と、行の位置の割り出しに使う。
    private var columnCount: Int {
        WelcomeGridColumns(
            availableWidth: gridSize.width, itemWidth: state.coverSize, spacing: Self.spacing, padding: Self.gridPadding
        ).count
    }

    private func rowCount(columns: Int) -> Int {
        (state.gridItems.count + columns - 1) / max(1, columns)
    }

    /// グリッド1行ぶんの間隔(表紙の高さ + 下の文字2行 + 行間)。ホイール1ノッチのスクロール量が使う。
    ///
    /// 実測ではなく見積もりである(`ThumbnailGridView.gridRowHeight` と同じ理由: 行の高さは LazyVGrid が
    /// 決めたあとでしか分からず、そのときにはホイールのイベントを処理し終えている)。下の文字は常に2行ぶん
    /// (`SmartCaptionLines`)で、行間1pt + 表紙との間 4pt。既定の10ptでは 31pt ―― `minimumCellCount` が
    /// 使っている概算の 30 とほぼ同じ。
    static func gridRowPitch(coverSize: CGFloat, coverShape: SmartLibraryCoverShape, appearance: AppearanceSettings) -> CGFloat {
        let fontSize = appearance.smartLibraryCaptionFontSize
        let caption = (fontSize * 1.3).rounded(.up) * 2 + 1 + 4
        return coverSize * coverShape.heightRatio + caption + Self.spacing
    }

    /// ■ 選択とキー操作(2026-09-22、利用者の指示。StackNest / ShelfRow の調査から)
    /// - クリックで選ぶ、⌘ で足す/外す、⇧ で範囲、余白のクリックで外す。**ダブルクリックで開く**(本は開き、束は中へ。
    ///   Finder・ファイルブラウザのアイコン表示と同じ。それまでは 1 回のクリックで開いていた)
    /// - 矢印キー(⇧ で範囲)・Home / End・PageUp / PageDown・⌘A・文字のキーで頭文字の枠へ(type-select)。Return / Enter /
    ///   ⌘↓ で開く、⌘↑ で束から出る(Esc の「戻る」と同じ)
    /// - 絞り込み・検索・並べ替えを変えたら先頭へ戻す(`scrollResetSerial`。裏での集め直しでは戻さない)
    /// - **キーは動かないグリッドの外枠で受ける**(ShelfRow が踏んだ罠: 使い回されるセルに焦点を持たせると、セルが
    ///   手放された時点でキーの行き先が消え、矢印キーを押し続けると止まる)。外枠は `.id(gridID)` の外なので作り直されない
    /// - スクロールは選択から一方向だけ(`reveal`)。見えていれば動かさず、はみ出したぶんだけ動かす
    ///
    /// 行の位置を割り出せるよう、セルの高さは揃えてある(`SmartCaptionLines`。下の文字は常に 2 行ぶん)。
    private var grid: some View {
        GeometryReader { proxy in
            let columns = WelcomeGridColumns(
                availableWidth: proxy.size.width, itemWidth: state.coverSize,
                spacing: Self.spacing, padding: Self.gridPadding
            )
            ScrollView {
                LazyVGrid(columns: columns.gridItems(alignment: .top), spacing: Self.spacing) {
                    ForEach(state.gridItems) { item in
                        let isSelected = state.selection.contains(item.id)
                        switch item {
                        case .book(let book):
                            SmartBookCell(
                                book: book, width: state.coverSize, coverShape: preferences.smartLibraryCoverShape,
                                coverFit: preferences.smartLibraryCoverFit, cropAnchor: cropAnchor(for: book),
                                // 著者でまとめている一覧では、束と同じく著者名だけを出す(2026-09-22、利用者の指示)。
                                showsAuthorOnly: state.grouping == .author && state.openedGroup == nil,
                                isSelected: isSelected, isFocused: isGridFocused,
                                isContextTarget: isContextTarget(item),
                                savesToDisk: !appState.isPrivateWindow, onImageRetained: noteRetained
                            )
                                .onTapGesture { clicked(item) }
                                .contextMenuHover(id: item.id, in: contextHighlight)
                                .marqueeCell(item.id, in: marquee)
                                // Finder などへ運ぶと本がコピーされる(2026-09-23。HomeBookTransfer.swift の冒頭)。
                                .homeBookDragSource { beginDrag(from: item) }
                                .contextMenu { contextMenu(for: item) }
                        case .group(let grouping, let name, let books):
                            SmartGroupCell(grouping: grouping, name: name, books: books, width: state.coverSize,
                                           coverShape: preferences.smartLibraryCoverShape,
                                           coverFit: preferences.smartLibraryCoverFit,
                                           cropAnchor: books.first.map(cropAnchor(for:)) ?? .center,
                                           isSelected: isSelected, isFocused: isGridFocused,
                                           isContextTarget: isContextTarget(item),
                                           savesToDisk: !appState.isPrivateWindow, onImageRetained: noteRetained)
                                .onTapGesture { clicked(item) }
                                .contextMenuHover(id: item.id, in: contextHighlight)
                                .marqueeCell(item.id, in: marquee)
                                .contextMenu {
                                    Button(grouping == .author ? "Show Books by This Author" : "Show Books in Series") {
                                        state.openedGroup = name
                                    }
                                    if grouping == .series, let first = books.first {
                                        Button("Open First Volume") { open(first) }
                                    }
                                }
                        }
                    }
                }
                .frame(width: columns.contentWidth)
                .frame(maxWidth: .infinity)
                .padding(Self.gridPadding)
                // 余白から帯を引いてまとめて選ぶ(2026-09-27、ホームの操作の統一。監査 #39。本棚と同じ MarqueeSelection)。
                // ⌘ / ⇧ を押していなければ選び直し。余白のクリックは選択を外す(外枠の onTapGesture と同じ)。
                .marqueeSelectable(
                    marquee,
                    isEnabled: true,
                    minimumHeight: gridSize.height,
                    selection: Binding(
                        get: { state.selection.ids },
                        set: { state.setSelection($0, cursor: state.selection.cursor) }
                    ),
                    shownIDs: { Set(state.gridItemIDs) },
                    mode: .replacing,
                    onBackgroundClick: {
                        state.clearSelection()
                        isGridFocused = true
                    }
                )
                // 画面外の表紙をまとめて手放す(`cellImageBudget`)。ScrollView の内側なのでスクロール位置は変わらない。
                .id(gridID)
                // ホイール1ノッチのスクロール量のために、裏の NSScrollView を控える(ScrollViewAccessor の
                // コメント: **ScrollView の内側**に置くこと)。
                .background(ScrollViewAccessor(onResolve: { [scrollTracker] in
                    scrollBox.scrollView = $0
                    #if DEBUG
                    scrollTracker.scrollView = $0
                    #endif
                }))
            }
            .scrollPosition($scrollPosition)
            // 一覧の寸法とスクロール量を実測して控える(PanelListScrollTracker)。
            .onScrollGeometryChange(for: PanelListScrollTracker.Metrics.self) { geometry in
                PanelListScrollTracker.Metrics(
                    offsetY: geometry.contentOffset.y,
                    visibleRect: geometry.visibleRect,
                    contentHeight: geometry.contentSize.height
                )
            } action: { _, newValue in
                #if DEBUG
                scrollTracker.columns = columns.count
                state.debugGridScrollTracker = scrollTracker
                if scrollTracker.debugScrollTo == nil {
                    scrollTracker.debugScrollTo = { [position = $scrollPosition] y in position.wrappedValue.scrollTo(y: y) }
                }
                #endif
                if scrollTracker.update(newValue, rowCount: rowCount(columns: columns.count)), let pendingRevealID {
                    reveal(pendingRevealID, placement: pendingRevealPlacement)
                }
            }
            // 位置を控え、戻す途中なら届く高さになったところで戻す(HomeScrollRestorer)。
            .onScrollGeometryChange(for: HomeScrollRestorer.Metrics.self) { geometry in
                HomeScrollRestorer.Metrics(geometry)
            } action: { [state] _, metrics in
                if let y = scrollRestorer.observe(metrics, key: state.scrollKey(for: .grid), memory: state.scrollMemory) {
                    scrollPosition.scrollTo(y: y)
                }
            }
        }
        // 離れたときの位置へ戻し終えるまで見せない(2026-09-27、表示の切り替えの監査。先頭で描いてから跳ぶのを見せない ――
        // HomeScrollRestorer の型コメント「戻し終えるまで隠す」)。GeometryReader の中ではなくここで読む(戻し終えたことを
        // Observation で確実にこの body へ届けるため)。
        .opacity(scrollRestorer.conceals(memory: state.scrollMemory, key: state.scrollKey(for: .grid)) ? 0 : 1)
        // 物理マウスホイール1ノッチで「設定したグリッドの行数」ぶん動かす(HomeWheelScroll)。
        .homeGridWheelScroll(
            scrollBox: scrollBox,
            distancePerNotch: Self.gridRowPitch(coverSize: state.coverSize, coverShape: preferences.smartLibraryCoverShape,
                                                appearance: appearance)
                * CGFloat(appearance.homeGridWheelScrollRows)
        )
        // 余白のクリックで選択を外す(セルのクリックはセルの側が先に受ける)。
        .contentShape(Rectangle())
        .onTapGesture {
            state.clearSelection()
            isGridFocused = true
        }
        .focusable()
        .focused($isGridFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKey(press)
        }
        // 「編集」▸「すべてを選択」(⌘A)。グリッドがキーの行き先のときだけ効く。
        .onCommand(#selector(NSResponder.selectAll(_:))) {
            state.selectAll()
        }
        // 「編集」▸「コピー」(⌘C)。選んでいる本をコピーする(束は運ばない。右クリックと同じ)。
        .onCommand(#selector(NSText.copy(_:))) {
            copy(state.selectedItems)
        }
        .onChange(of: state.revealRequest) { _, request in
            // 束から出た(このときだけ届く)。束へ入る前の位置へ戻し、出てきた束が見えていなければ中央へ。
            if let request { reveal(request.id, placement: RevealPlacement(restoringY: request.restoringY, centered: true)) }
        }
        // 本を開いて戻ってきたとき(状態はウインドウが持つので、選んでいた本も開いていた束も残っている)・リストから切り替えたときは、
        // **離れたときの位置から**(2026-09-27。HomeScrollMemory)。控えが無ければ(初めて見る場面)、選んでいる枠が見える所から
        // (2026-09-24。グリッドは作り直されて先頭から描かれるので、開いた本が画面の外に残っていた ―― 位置を控えるまでの手当て)。
        .onAppear {
            let saved = state.scrollMemory.take(for: state.scrollKey(for: .grid)).map(\.y).flatMap { $0 > 0.5 ? $0 : nil }
            scrollRestorer.begin(saved) { y in scrollPosition.scrollTo(y: y) }
            if saved != nil {
                pendingRevealID = nil
                pendingRevealPlacement = nil
                return
            }
            // 見えていなければ中央へ(2026-11-29、利用者の点検の依頼 ―― 以前は最小限で、選んでいた本が端に来た)。
            if let id = state.selection.cursor.flatMap({ state.selection.contains($0) ? $0 : nil })
                ?? state.gridItems.first(where: { state.selection.contains($0.id) })?.id {
                reveal(id, placement: RevealPlacement(restoringY: nil, centered: true))
            }
        }
        // 絞り込み・検索・並べ替え・棚・束ね方を変えたら先頭から(`SmartLibraryViewState.scrollResetSerial`)。
        .onChange(of: state.scrollResetSerial) { _, _ in
            pendingRevealID = nil
            pendingRevealPlacement = nil
            scrollRestorer.begin(nil) { _ in }
            scrollPosition.scrollTo(edge: .top)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            gridSize = size
            // 列の数はこの寸法から割り出す。寸法より先に届いた「見せて」は、寸法が決まってからやり直す。
            if let pendingRevealID { reveal(pendingRevealID, placement: pendingRevealPlacement) }
        }
        // 並ぶものが総入れ替えになったら、帯が覚えている矩形を捨てる(`.id` の外に付ける ―― CollectionGridView の同じ箇所)。
        .onChange(of: gridID) { marquee.forgetFrames() }
    }

    /// セルのクリック。2 回目のクリック(ダブルクリック)なら開く。修飾キーはクリックの出来事から読む
    /// (SwiftUI の `TapGesture` は修飾キーもクリックの回数も渡さない。回数ごとに別の `TapGesture` を重ねると、
    /// 1 回のクリックがダブルクリックの間隔ぶん待たされる)。
    ///
    /// 2026-09-27 からは読み方を本棚と共有する(`HomeGridInteraction`)。環境設定「クリック 1 回で開く」なら 1 回で開く。
    private func clicked(_ item: SmartGridItem) {
        isGridFocused = true
        switch HomeGridInteraction.currentClickAction(opensWithSingleClick: preferences.homeOpensWithSingleClick) {
        case .open: activate(item)
        case .select(let click): state.click(item.id, click)
        case .ignore: break
        }
    }

    /// この枠が右クリックの相手か(枠を描く)。本は、右クリックした本が選択の中なら選んだ本の全部(`contextTargets`)。
    /// 束の右クリックは選択に関係なくその束だけが相手。
    private func isContextTarget(_ item: SmartGridItem) -> Bool {
        guard let highlighted = contextHighlight.highlightedRowID else { return false }
        if highlighted == item.id { return true }
        guard case .book = item, state.selection.contains(highlighted), state.selection.ids.count > 1 else { return false }
        return state.selection.contains(item.id)
    }

    /// 枠を開く: 本は開き、束はその中へ。
    private func activate(_ item: SmartGridItem) {
        switch item {
        case .book(let book): open(book)
        case .group(_, let name, _): state.openedGroup = name
        }
    }

    /// Return / ⌘↓。開けるのは 1 つだけ選んでいるとき(複数のときに 1 つだけ開くと、どれが開いたのか読めない)。
    private func openSelection() {
        let items = state.selectedItems
        guard !items.isEmpty else { return }
        guard items.count == 1, let item = items.first else {
            UserFeedback.beep()
            return
        }
        activate(item)
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let modifiers = press.modifiers
        guard modifiers.isDisjoint(with: [.option, .control]) else { return .ignored }
        let command = modifiers.contains(.command)
        let extending = modifiers.contains(.shift)
        let columns = columnCount
        var target: String?
        switch press.key {
        case .return, KeyEquivalent("\u{03}"):
            // Return とテンキーの Enter。
            guard !command else { return .ignored }
            openSelection()
            return .handled
        case .upArrow where command:
            guard state.openedGroup != nil else { return .ignored }
            state.openedGroup = nil
            return .handled
        case .escape where !command:
            // 束から出る(焦点がグリッドにあるときだけ。見出しの戻るボタンのコメント、監査 SL-5)。
            guard state.openedGroup != nil else { return .ignored }
            state.openedGroup = nil
            return .handled
        case .downArrow where command:
            openSelection()
            return .handled
        case _ where command:
            return .ignored
        case .upArrow: target = state.moveSelection(.up, extending: extending, columns: columns)
        case .downArrow: target = state.moveSelection(.down, extending: extending, columns: columns)
        case .leftArrow: target = state.moveSelection(.left, extending: extending, columns: columns)
        case .rightArrow: target = state.moveSelection(.right, extending: extending, columns: columns)
        case .home: target = state.jumpSelection(.first, extending: extending)
        case .end: target = state.jumpSelection(.last, extending: extending)
        case .pageUp: target = state.jumpSelection(.pageUp(pageStep(columns: columns)), extending: extending)
        case .pageDown: target = state.jumpSelection(.pageDown(pageStep(columns: columns)), extending: extending)
        default:
            // 文字のキーは type-select(`SmartLibraryViewState.typeSelect`)。制御文字・矢印などの機能キー(U+F700〜)は受けない。
            let characters = press.characters
            guard !characters.isEmpty,
                  characters.unicodeScalars.allSatisfy({ scalar in
                      !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
                          && scalar.value != 0x7F
                  })
            else { return .ignored }
            target = state.typeSelect(characters)
        }
        if let target { reveal(target) }
        return .handled
    }

    /// PageUp / PageDown で動く件数(1 画面の行数 × 列数)。
    private func pageStep(columns: Int) -> Int {
        (scrollTracker.rowsPerPage(rowCount: rowCount(columns: columns)) ?? 1) * columns
    }

    /// 枠を見える位置へ(見えていれば動かさない。はみ出していればそのぶんだけ。アニメーションはしない ―― 矢印キーを
    /// 押し続けたときに追いつかない)。寸法をまだ実測していなければ、届いたときにやり直す。
    ///
    /// - Parameter placement: 束から出たとき(`SmartLibraryViewState.RevealRequest`)。`restoringY` があれば先にその位置へ置いたとして
    ///   測り、見えていなければ中央へ寄せる(1 回の scrollTo で。2026-11-29 ―― 以前は束の中の位置のまま最小限に動かしたので、
    ///   出てきた束がグリッドの一番下に来ていた)。nil なら最小限(矢印キーなど)。
    private func reveal(_ id: String, placement: RevealPlacement? = nil) {
        guard let index = state.gridItems.firstIndex(where: { $0.id == id }) else {
            pendingRevealID = nil
            pendingRevealPlacement = nil
            return
        }
        let columns = columnCount
        let row = index / columns
        let rows = rowCount(columns: columns)
        var target: CGFloat?
        if let restoringY = placement?.restoringY {
            // 寸法が今の並びのものになるまで待つ(保留の旗が立ち、次の実測でやり直す)。
            if let base = scrollTracker.scrollOffsetIfReady(restoringY, rowCount: rows) {
                target = scrollTracker.offsetToReveal(rows: row...row, rowCount: rows, centered: true, fromOffset: base) ?? base
            }
        } else {
            target = scrollTracker.offsetToReveal(rows: row...row, rowCount: rows, centered: placement?.centered ?? false)
        }
        if let target {
            scrollPosition.scrollTo(y: target)
            scrollTracker.noteScrolled(to: target)
        }
        let pending = scrollTracker.hasPendingReveal ? id : nil
        if pendingRevealID != pending { pendingRevealID = pending }
        let pendingPlacement = pending == nil ? nil : placement
        if pendingRevealPlacement != pendingPlacement { pendingRevealPlacement = pendingPlacement }
    }

    /// 本の右クリック。**右クリックした本が選択に入っていれば選んだ本の全部が相手**(`SmartLibraryViewState.contextTargets`)。
    /// 1 冊を相手にする操作(開く・ファイルブラウザで表示・メタデータの編集)は、複数が相手のあいだ淡色にする
    /// (コレクションの中のカバーと同じ。押せてしまうと、どの 1 冊に効くのか画面から読めない)。
    /// 「情報を見る」はファイルブラウザの右クリックと同じ Finder の情報ウインドウ(2026-09-22、利用者の指示)。
    /// リスト表示の右クリック(`listMenu`)も同じ項目・同じ動き。
    @ViewBuilder
    private func contextMenu(for item: SmartGridItem) -> some View {
        let items = state.contextTargets(for: item)
        let targets = Self.books(in: items)
        // 「1 つだけ」は束も数えて決める(2026-10-04、監査 SL-11。以前は本だけを数え、本と束をまとめて選ぶと、インスペクタは
        // 「2 項目」なのに「開く」「メタデータの編集…」が 1 冊に効いた)。
        let isSingle = items.count == 1 && targets.count == 1
        if let book = targets.first {
            BookOpenContextMenuItems(
                onOpen: { open(book) },
                onOpenIn: { openIn(book, $0) }
            )
            .disabled(!isSingle)
            openWithMenu(for: book, isEnabled: isSingle)
            if showsCollections {
                Divider()
                collectionMenuItems(for: targets)
            }
            Divider()
            Button("Copy") { copy(targets) }
            Divider()
            Button("Show in Finder") { showInFinder(targets) }
            if revealInFileBrowser.isFeatureEnabled {
                Button("Show in File Browser") { showInFileBrowser(book) }
                    .disabled(!isSingle)
            }
            Button("Get Info") { getInfo(targets) }
            Divider()
            // シークレットウインドウでは淡色(保存データへの書き込み。項目ごと消すのは機能が OFF のときだけ ―― 利用者の決定 2026-09-23)。
            Button("Edit Metadata…") { editMetadata(book) }
                .disabled(!allowsEditing || !isSingle)
            // 「本の書き出し」(2026-09-23。ファイルブラウザの右クリックと同じ。書き出し自体は保存データを書かないので、シークレット
            // ウインドウでも使える ―― カバーの選択は淡色、ページ一覧のディスクキャッシュも読み書きしない)。
            BookExportMenu(isEnabled: isSingle && exportRequest == nil) { format in startExport(book, format: format) }
        }
    }

    /// 「このアプリケーションで開く」(2026-09-23。コレクションの中の本と同じ中身。候補は名前だけで引く)。
    @ViewBuilder
    private func openWithMenu(for book: SmartBook, isEnabled: Bool) -> some View {
        let title = String(localized: "Open With", language: locale)
        if isEnabled {
            Menu(title) { FileBrowserMenuNodeItems(nodes: openWithNodes(for: book)) }
        } else {
            FileBrowserDisabledSubmenu(title: title)
        }
    }

    private func openWithNodes(for book: SmartBook) -> [FileBrowserMenuNode] {
        let locale = locale
        return OpenWithApplications.shared.menuNodes(
            for: HomeBookOpenWith.applications(forBookAt: book.id), locale: locale,
            open: { application in openWith(book, application: application) },
            chooseOther: {
                OpenWithApplications.chooseApplication(locale: locale, itemNames: [(book.id as NSString).lastPathComponent]) { application in
                    openWith(book, application: application)
                }
            }
        )
    }

    private func openWith(_ book: SmartBook, application: URL) {
        let locale = locale
        withResolvedURL(for: book, purpose: .opening) { url in
            HomeBookOpenWith.open(url, withApplicationAt: application, scoped: false, locale: locale)
        }
    }

    /// 「本の書き出し」▸ 形式。保存先の決め方はファイルブラウザ・ビューアの右クリックと同じ(FileBrowserBookSheet.Export.make)。
    private func startExport(_ book: SmartBook, format: BookExportFormat) {
        guard exportRequest == nil else { return }
        withResolvedURL(for: book) { url in
            Task {
                guard let export = await FileBrowserBookSheet.Export.make(
                    url: url, bookID: book.id, isDirectory: book.kind == .folder, format: format, preferences: preferences,
                    bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
                    readingStates: readingStates, usesPageListCache: !appState.isPrivateWindow
                ), exportRequest == nil else { return }
                // ウインドウを閉じたら取り消す(TW-6。AppState.trackHomeBookExport)。
                appState.trackHomeBookExport(export.viewModel)
                exportRequest = HomeBookExportRequest(export: export)
            }
        }
    }

    /// リスト表示の右クリック(AppKit のメニュー。中身はグリッドの `contextMenu` / 束の右クリックと同じ)。
    private func listMenu(clicked: SmartGridItem, targets: [SmartGridItem]) -> [SmartLibraryListView.MenuItem] {
        func title(_ key: String.LocalizationValue) -> String { String(localized: key, language: locale) }
        typealias Item = SmartLibraryListView.MenuItem
        if case .group(let grouping, let name, let books) = clicked {
            var items = [Item(title: title(grouping == .author ? "Show Books by This Author" : "Show Books in Series"),
                              action: { state.openedGroup = name })]
            if grouping == .series, let first = books.first {
                items.append(Item(title: title("Open First Volume"), action: { open(first) }))
            }
            return items
        }
        let books = Self.books(in: targets)
        guard let book = books.first else { return [] }
        // 束も数える(contextMenu(for:) と同じ。監査 SL-11)。
        let isSingle = targets.count == 1 && books.count == 1
        var items: [Item] = [
            Item(title: title("Open"), isEnabled: isSingle, action: { open(book) }),
            .separator,
            Item(title: title("Open in New Normal Window"), isEnabled: isSingle, action: { openIn(book, .newNormalWindow) }),
            Item(title: title("Open in New Private Window"), isEnabled: isSingle, action: { openIn(book, .newPrivateWindow) }),
            Item(title: title("Open in New Tab"), isEnabled: isSingle, action: { openIn(book, .newTab) }),
            Item(title: title("Open With"), isEnabled: isSingle, submenu: isSingle ? openWithNodes(for: book) : []),
        ]
        if showsCollections {
            let libraries = collectionMenuLibraries()
            let isEnabled = allowsCollections
            items.append(.separator)
            if let nodes = CollectionMenuLibrary.createMenuNodes(for: libraries, create: { createCollection(from: books, libraryID: $0) }) {
                items.append(Item(title: title("Create Collection"), isEnabled: isEnabled, submenu: nodes))
            } else {
                items.append(Item(
                    title: title("Create Collection"), isEnabled: isEnabled, action: { createCollection(from: books, libraryID: nil) }
                ))
            }
            items.append(Item(
                title: title("Add to Collection"), isEnabled: isEnabled,
                submenu: CollectionMenuLibrary.addMenuNodes(for: libraries, locale: locale) { addToCollection(books, collectionID: $0) }
            ))
        }
        items += [
            .separator,
            Item(title: title("Copy"), action: { copy(books) }),
            .separator,
            Item(title: title("Show in Finder"), action: { showInFinder(books) }),
        ]
        if revealInFileBrowser.isFeatureEnabled {
            items.append(Item(title: title("Show in File Browser"), isEnabled: isSingle, action: { showInFileBrowser(book) }))
        }
        items.append(Item(title: title("Get Info"), action: { getInfo(books) }))
        items.append(.separator)
        items.append(Item(title: title("Edit Metadata…"), isEnabled: allowsEditing && isSingle, action: { editMetadata(book) }))
        items.append(Item(
            title: title("Export Book"), isEnabled: isSingle && exportRequest == nil,
            submenu: BookExportFormat.menuNodes(locale: locale) { format in startExport(book, format: format) }
        ))
        return items
    }

    /// メニューバーから、選んでいる本を Finder / ファイルブラウザで表示する。在るかの確かめは右クリックと同じ(withResolvedURL)。
    private func handleBookMenuRequest() {
        guard let kind = home.takeMenuRequest(where: {
            switch $0 {
            case .showSmartBookInFinder, .showSmartBookInFileBrowser: true
            default: false
            }
        }) else { return }
        switch kind {
        case .showSmartBookInFinder(let path):
            guard let book = catalog.books.first(where: { $0.id == path }) else { return }
            showInFinder([book])
        case .showSmartBookInFileBrowser(let path):
            guard revealInFileBrowser.isFeatureEnabled, let book = catalog.books.first(where: { $0.id == path }) else { return }
            showInFileBrowser(book)
        default:
            break
        }
    }

    // MARK: コレクション・コピー・ドラッグ(2026-09-23、利用者の指示)

    /// 右クリックに「コレクションを作成」「コレクションに登録」を出すか。ライブラリ機能が ON なら出す(ファイルブラウザの右クリックと同じ)。
    private var showsCollections: Bool { home.isLibraryFeatureEnabled }

    /// それらを押せるか。シークレットウインドウでは淡色(コレクションは保存データへの書き込み。項目ごと消すのは機能が OFF のときだけ ――
    /// 利用者の決定 2026-09-23。以前はシークレットウインドウでも消していた)。操作の入口もこれで断る。
    private var allowsCollections: Bool {
        allowsEditing && home.isLibraryFeatureEnabled
    }

    private func collectionMenuLibraries() -> [CollectionMenuLibrary] {
        CollectionMenuLibrary.libraries(
            in: collectionStore, sort: home.collectionSort, locale: locale, cache: &collectionMenuCache.cache
        )
    }

    /// 「コレクションを作成」「コレクションに登録」(グリッドの右クリック)。ライブラリが複数なら作る先はサブメニューで選ぶ
    /// (ファイルブラウザと同じ形。FileBrowserMenuCommand.dynamicChildren)。
    @ViewBuilder
    private func collectionMenuItems(for books: [SmartBook]) -> some View {
        if allowsCollections {
            enabledCollectionMenuItems(for: books)
        } else {
            // `.contextMenu` の中の `Menu` には `.disabled` が効かない(FileBrowserDisabledSubmenu の型コメント)。
            FileBrowserDisabledSubmenu(title: String(localized: "Create Collection", language: locale))
            FileBrowserDisabledSubmenu(title: String(localized: "Add to Collection", language: locale))
        }
    }

    @ViewBuilder
    private func enabledCollectionMenuItems(for books: [SmartBook]) -> some View {
        let libraries = collectionMenuLibraries()
        if let nodes = CollectionMenuLibrary.createMenuNodes(for: libraries, create: { createCollection(from: books, libraryID: $0) }) {
            Menu("Create Collection") { FileBrowserMenuNodeItems(nodes: nodes) }
        } else {
            Button("Create Collection") { createCollection(from: books, libraryID: nil) }
        }
        Menu("Add to Collection") {
            FileBrowserMenuNodeItems(nodes: CollectionMenuLibrary.addMenuNodes(for: libraries, locale: locale) {
                addToCollection(books, collectionID: $0)
            })
        }
    }

    /// 「コレクションを作成」。名前を訊くシート(ホームが持つ。WelcomeView.creationSheet)を積む。ここに並ぶのは 1 冊ずつの本なので、
    /// 選んだ本をまとめて 1 つのコレクションにする(ファイルブラウザでばらの本を選んだときと同じ。WelcomeDropHandling.queueCreations)。
    private func createCollection(from books: [SmartBook], libraryID: UUID?) {
        guard allowsCollections else { return }
        withResolvedURLs(for: books) { [home] urls in
            // 本を確かめているあいだにライブラリ機能を OFF にされていたら、シートを積まない(FileBrowserActions.createCollection と同じ)。
            guard home.isLibraryFeatureEnabled else { return }
            WelcomeDropHandling.queueCreations(from: urls.map { .book($0) }, into: home, libraryID: libraryID)
        }
    }

    /// 「コレクションに登録」▸ コレクション。同じ本が既に入っていれば足さない(CollectionStore.add)。何が入ったかを短く知らせる。
    private func addToCollection(_ books: [SmartBook], collectionID: UUID) {
        guard allowsCollections else { return }
        let locale = locale
        withResolvedURLs(for: books) { [home, collectionStore, coverExtractor] urls in
            // 本を確かめているあいだにライブラリ機能を OFF にされていたら登録しない(OFF の間はコレクションの行に触らない)。
            guard home.isLibraryFeatureEnabled else { return }
            Task { @MainActor in
                guard let result = await CollectionBookAdding.add(
                    urls, to: collectionID, collectionStore: collectionStore, coverExtractor: coverExtractor,
                    isStillEnabled: { home.isLibraryFeatureEnabled }
                ) else { return }
                showToast(FileBrowserActions.addedToCollectionMessage(
                    addedTitles: result.addedTitles, requestedCount: result.requestedCount,
                    collectionName: result.collectionName, locale: locale, skippedSecretCount: result.skippedSecretCount,
                    refusedAsSynced: result.refusedAsSynced, refusedRegistrations: result.refusedRegistrations
                ))
            }
        }
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: ToastDuration.duration(for: message))
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    /// 右クリックの「コピー」・⌘C。本の実体をペーストボードへ(Finder へ貼るとコピーになる。HomeBookTransfer.swift の冒頭)。
    /// 束は運ばない(ファイルとしての実体が無い)。本が無ければ鳴らす。
    private func copy(_ items: [SmartGridItem]) {
        let books = Self.books(in: items)
        guard !books.isEmpty else {
            UserFeedback.beep()
            return
        }
        copy(books)
    }

    private func copy(_ books: [SmartBook]) {
        withResolvedURLs(for: books) { [weak appState] urls in
            HomeBookPasteboard.copy(urls, fileBrowser: appState?.fileBrowser)
        }
    }

    /// 表紙を引きずり始めた。右クリックと同じく、選んでいる本を掴んだなら選んだ本の全部を運ぶ(束は運ばない)。
    /// 在るかは確かめない ―― ドラッグは出来事の中で始めるので待てない(無ければ落とした先が断る)。
    private func beginDrag(from item: SmartGridItem) {
        let books = Self.books(in: state.contextTargets(for: item))
        HomeBookDragSource.begin(
            books: books.map { (URL(fileURLWithPath: $0.id, isDirectory: $0.kind == .folder), $0.kind == .folder) },
            appState: appState
        )
    }

    private static func books(in items: [SmartGridItem]) -> [SmartBook] {
        items.compactMap { item in
            if case .book(let book) = item { return book }
            return nil
        }
    }

    private func openIn(_ book: SmartBook, _ destination: BookOpenDestination) {
        let sequence = state.sequence(opening: book)
        withResolvedURL(for: book, purpose: .opening) { url in
            BookWindowOpener.open(
                BookOpenRequest(url, sequence: sequence), to: destination, from: appState,
                launchCoordinator: launchCoordinator, openWindow: openWindow
            )
        }
    }

    private func showInFinder(_ books: [SmartBook]) {
        withResolvedURLs(for: books) { urls in
            if urls.count == 1, let url = urls.first {
                FinderReveal.reveal(url)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
        }
    }

    private func showInFileBrowser(_ book: SmartBook) {
        withResolvedURL(for: book) { revealInFileBrowser($0) }
    }

    private func getInfo(_ books: [SmartBook]) {
        withResolvedURLs(for: books) { FinderReveal.showInfo($0) }
    }

    /// 「メタデータの編集…」: その本を選んでインスペクタ(右ペイン)を出し、題の欄へ焦点を入れる(2026-09-30、利用者の指示。以前は
    /// 1 冊ぶんのシートを出していた)。表紙の面はインスペクタがスマートライブラリの形・残す位置で出す(本ごとの「切り取るときに
    /// 残す位置」をそこで選ぶ)。
    private func editMetadata(_ book: SmartBook) {
        // シークレットウインドウでは淡色(右クリック)。入口でも断る。
        guard allowsEditing else { return }
        let id = SmartGridItem.bookIDPrefix + book.id
        state.setSelection([id], cursor: id)
        home.revealInspector(editingMetadataOf: book.id)
    }

    /// リスト表示(`SmartLibraryListView`。束は疑似的なフォルダ)。選択・並べ替え・束の出入りはグリッドと同じ状態を使う。
    private var list: some View {
        SmartLibraryListView(
            items: state.gridItems,
            selection: state.selection,
            sortKey: state.sortKey,
            sortAscending: state.sortAscending,
            revealRequest: state.revealRequest,
            scrollResetSerial: state.scrollResetSerial,
            outlineWidth: outlineWidth,
            locale: locale,
            wheelScrollRows: appearance.homeListWheelScrollRows,
            scrollMemory: state.scrollMemory,
            scrollKey: state.scrollKey(for: .list),
            onSelectionChange: { [state] ids, cursor in state.setSelection(ids, cursor: cursor) },
            onSort: { [state] key, ascending in
                state.sortKey = key
                state.sortAscending = ascending
            },
            onActivate: { item in activate(item) },
            expandedGroupIDs: state.expandedListGroupIDs,
            onExpansionChange: { [state] ids in state.expandedListGroupIDs = ids },
            onLeaveGroup: { [state] in
                guard state.openedGroup != nil else { return false }
                state.openedGroup = nil
                return true
            },
            menu: { clicked, targets in listMenu(clicked: clicked, targets: targets) },
            onCopy: { items in copy(items) },
            onDragBegan: { [weak appState] urls in HomeBookDragTracker.begin(urls, from: appState) }
        )
    }

    /// 本の実体の URL(パスそのもの。FolderAccessStore が許可した対象フォルダの中)を確かめてから `body` を呼ぶ。
    /// 見つからなければ理由を添えて「本が見つかりません」(SmartBookOpenProbe)。
    ///
    /// **在るかの確かめは FileIO の上で**(2026-09-22 の監査で指摘)。一覧は保存した前回のものを先に出すので、対象フォルダが
    /// 眠っている・切れているネットワークのボリュームでも表紙は並ぶ。そこで main から `fileExists` を呼ぶと、クリック 1 回で
    /// SMB のタイムアウト(30 秒)までアプリ全体が固まった。返ってこなければ期限で鳴らしてやめる(2026-10-04 の監査 O-5)。
    ///
    /// 待った後は、スマートライブラリ機能が ON のままか(と、`stillWanted` があればそれ)を確かめる(2026-10-04 の監査 O-8 = SP-10。
    /// 以前は何も見ず、待つ間に別の本を開いても、確かめ終わった本がそれを置き換えた)。
    private func withResolvedURL(
        for book: SmartBook, purpose: AppState.OpenWait.Purpose = .locating, intent: AppState.OpenIntent? = nil,
        stillWanted: (@MainActor () -> Bool)? = nil, _ body: @escaping @MainActor (URL) -> Void
    ) {
        let url = URL(fileURLWithPath: book.id, isDirectory: book.kind == .folder)
        let path = url.path
        let preferences = preferences
        let access = folderAccess
        let appState = appState
        let name = book.fileName
        // 確かめの間は窓の札を出す(2026-10-06 の応答性の点検 R2。以前は最長 45 秒、何も出なかった)。札の「中止」で打ち切られたら
        // 結果を捨てる。
        let wait = appState.beginOpenWait(purpose, intent: intent)
        Task { @MainActor [weak appState] in
            defer { appState?.endOpenWait(wait) }
            let presence = await SmartBookOpenProbe.check(paths: [path], firstAwaiting: {
                await access.waitForPendingResolutions(covering: url)
            })?.first
            guard preferences.smartLibraryFeatureEnabled, stillWanted?() ?? true,
                  appState?.isOpenWaitCancelled(wait) != true
            else { return }
            switch presence {
            case .present: body(url)
            case .some(let presence): missingBook = MissingBook(path: book.id, presence: presence)
            case nil: appState?.postViewerNotice(Self.notRespondingNotice(name, locale: preferences.effectiveLocale))
            }
        }
    }

    /// 何冊か(右クリックの相手)の URL を確かめてから `body` を呼ぶ。見つかった本だけを渡し、1 冊も見つからなければ
    /// 「本が見つかりません」(先頭の本の理由)。確かめは FileIO の上で、期限つき(`withResolvedURL` と同じ理由)。
    private func withResolvedURLs(for books: [SmartBook], _ body: @escaping @MainActor ([URL]) -> Void) {
        let urls = books.map { URL(fileURLWithPath: $0.id, isDirectory: $0.kind == .folder) }
        let paths = urls.map(\.path)
        let preferences = preferences
        let access = folderAccess
        let appState = appState
        let name = books.first?.fileName ?? ""
        let wait = appState.beginOpenWait(.locating)
        Task { @MainActor [weak appState] in
            defer { appState?.endOpenWait(wait) }
            let presences = await SmartBookOpenProbe.check(paths: paths, firstAwaiting: {
                await access.waitForPendingResolutions()
            })
            guard preferences.smartLibraryFeatureEnabled, appState?.isOpenWaitCancelled(wait) != true else { return }
            guard let presences else {
                // 期限切れ。以前はビープだけで、45 秒待たせた理由が分からなかった(R2-5。履歴の確かめと同じ文)。
                appState?.postViewerNotice(Self.notRespondingNotice(name, locale: preferences.effectiveLocale))
                return
            }
            let found = zip(urls, presences).filter { $0.1 == .present }.map(\.0)
            if found.isEmpty {
                if let first = books.first, let presence = presences.first {
                    missingBook = MissingBook(path: first.id, presence: presence)
                }
            } else {
                body(found)
            }
        }
    }

    /// 確かめが期限までに返ってこなかったときの知らせ(履歴と同じ文)。
    static func notRespondingNotice(_ name: String, locale: Locale) -> String {
        RecentFilesStore.OpenFailure.timedOut.message(name: name, locale: locale)
    }

    private func open(_ book: SmartBook) {
        // 見えている並びを渡す ―― 「次の本へ」「前の本へ」がこの並びをたどる(BookSequence)。
        let sequence = state.sequence(opening: book)
        // 確かめを待つ間にこの窓で別の本を頼んでいたら、後から置き換えない(O-8。待ち始めるここで開く意図を進める ――
        // 後から頼んだ方が勝つ。AppState.OpenIntent、2026-10-04 のレビューの R6-1)。
        let appState = appState
        let intent = appState.beginOpenIntent()
        withResolvedURL(
            for: book, purpose: .opening, intent: intent, stillWanted: { [weak appState] in appState?.isStillWanted(intent) == true }
        ) {
            appState.open(request: BookOpenRequest($0, sequence: sequence), intent: intent)
        }
    }
}

/// 表紙 1 枚と、その下の題・著者。
private struct SmartBookCell: View {
    let book: SmartBook
    let width: CGFloat
    /// 表紙の形(環境設定「スマートライブラリ」。枠の高さと、切るかどうか)。
    var coverShape: SmartLibraryCoverShape = .matchImage
    /// 形の合わせ方(環境設定「スマートライブラリ」)。余白を付けるなら切らない。
    var coverFit: CoverFit = .crop
    /// 切るときに残す位置(本ごとの指定 ?? 環境設定。`SmartLibraryContent.cropAnchor(for:)`)。
    var cropAnchor: CoverCropAnchor = .center
    /// 著者名だけを出す(著者でまとめた一覧の、1 冊だけの著者の本。束の下と揃える)。著者の無い本は題を出す
    /// (出せる名前が無いので)。
    var showsAuthorOnly = false
    /// 選んでいるか・グリッドがキーの行き先か(選択の枠の色。`SmartBookThumbnail`)。
    var isSelected = false
    var isFocused = true
    /// 右クリックの相手か(`SmartBookThumbnail`)。
    var isContextTarget = false
    /// 作った表紙をディスクキャッシュへ書くか(シークレットウインドウは false。FileBrowserThumbnailProvider の型コメント)。
    var savesToDisk = true
    /// 表紙の絵をセルが持ったときに呼ぶ(グリッドの帳簿。SmartLibraryContent.cellImageBudget)。
    var onImageRetained: (CGImage) -> Void = { _ in }
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        // 文字の大きさは環境設定「外観」→「ホーム」→「スマートライブラリ」(2026-09-22)。2 行とも同じ大きさ
        // (設定にする前の .caption / .caption2 は macOS ではどちらも 10pt)。
        let fontSize = appearance.smartLibraryCaptionFontSize
        VStack(spacing: 4) {
            SmartBookThumbnail(book: book, width: width, height: width * coverShape.heightRatio,
                               frameAspect: coverShape.cropAspect, fit: coverFit, cropAnchor: cropAnchor,
                               marginColor: appearance.effectiveSmartLibraryCoverMargin,
                               alignment: coverShape.uncroppedAlignment, isSelected: isSelected, isFocused: isFocused,
                               isContextTarget: isContextTarget,
                               savesToDisk: savesToDisk, onImageRetained: onImageRetained)
            SmartCaptionLines(fontSize: fontSize, width: width) {
                if showsAuthorOnly, let author = book.metadata.authors.first, !author.isEmpty {
                    Text(verbatim: author)
                        .font(.system(size: fontSize, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(verbatim: book.displayTitle)
                        .font(.system(size: fontSize))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let author = book.metadata.authors.first {
                        Text(verbatim: author)
                            .font(.system(size: fontSize))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .help(helpText)
    }

    /// 指したときの説明。下の 2 行はどちらも 1 行で省略するので、出している題・著者の全体も入れる(2026-10-12 ―― 以前は
    /// ファイル名とシリーズだけで、メタデータの題・著者が省略されると全体を見る手段が無かった)。
    private var helpText: String {
        var lines: [String] = []
        if book.displayTitle != MetadataRulesStore.baseName(forBookID: book.id) { lines.append(book.displayTitle) }
        lines.append(book.fileName)
        if !book.metadata.authors.isEmpty { lines.append(book.metadata.authors.joined(separator: "、")) }
        if !book.metadata.series.isEmpty {
            lines.append(book.metadata.volume.isEmpty ? book.metadata.series : "\(book.metadata.series) \(book.metadata.volume)")
        }
        return lines.joined(separator: "\n")
    }
}

/// 表紙の下の文字。**いつも 2 行ぶんの高さを取る**(2026-09-22): グリッドの行の高さが揃っていないと、キー操作で選んだ枠の
/// 行の位置を実測から割り出せない(`SmartLibraryContent.reveal`)。StackNest も同じ理由で文字の高さを固定している。
/// 中身が 1 行なら上に寄せる。
private struct SmartCaptionLines<Content: View>: View {
    let fontSize: CGFloat
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) {
            // 高さを取るためだけの 2 行(見せない)。
            VStack(spacing: 1) {
                Text(verbatim: " ")
                Text(verbatim: " ")
            }
            .font(.system(size: fontSize))
            .hidden()
            VStack(spacing: 1) { content }
        }
        .frame(width: width)
        .panelOutlinedContent()
    }
}

/// シリーズの束(2026-09-22、利用者の指示)。**束だと見て分かるように**、1 巻目の表紙の後ろに紙を 2 枚ずらして重ね、
/// 右下に冊数のバッジを付ける(コレクションの札の冊数バッジと同じ形 ―― 地が不透明なので輪郭は掛けない)。
/// 紙とバッジは**表紙の絵の実際の大きさ**に合わせる(枠に合わせると、細長い表紙の左右から紙がはみ出した。利用者の指摘)
/// ので、描くのは表紙と同じ `SmartBookThumbnail`(`stack`)。下の文字はシリーズ名と著者(冊数はバッジにあるので書かない。
/// 2026-09-22、利用者の指示)。押すと束の中の本が並ぶ(SmartLibraryViewState.openedGroup)。
///
/// 著者の束(2026-09-22)も同じ形。下の文字は著者名と、2 行目にその著者のシリーズ(1 つならその名前、複数なら
/// 「N シリーズ」、シリーズの無い本だけなら出さない)。
private struct SmartGroupCell: View {
    let grouping: SmartGrouping
    let name: String
    let books: [SmartBook]
    let width: CGFloat
    var coverShape: SmartLibraryCoverShape = .matchImage
    var coverFit: CoverFit = .crop
    /// 前に出す 1 冊目の表紙を切るときに残す位置。
    var cropAnchor: CoverCropAnchor = .center
    var isSelected = false
    var isFocused = true
    var isContextTarget = false
    var savesToDisk = true
    var onImageRetained: (CGImage) -> Void = { _ in }
    @EnvironmentObject private var appearance: AppearanceSettings

    /// 名前の下の 2 行目。シリーズの束は著者。**著者の束は何も出さない**(2026-09-22、利用者の指示: 著者でまとめたら、
    /// 著者名の下に作品名は出さない。以前は束の本が 1 つのシリーズならその名前、複数なら「N シリーズ」を出していた ――
    /// 1 冊だけの著者の本も著者名だけなので、束によって作品名が出たり出なかったりした)。
    private var subtitle: String? {
        switch grouping {
        case .series: return author
        case .author, .none: return nil
        }
    }

    /// シリーズの著者: 束の本の先頭の著者のうち、いちばん多く出てくるもの(同数なら巻の早いほう)。
    /// 巻ごとに作画担当が違うシリーズでも 1 人に決まり、束の下が長くならない。
    private var author: String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for book in books {
            guard let first = book.metadata.authors.first, !first.isEmpty else { continue }
            if counts[first] == nil { order.append(first) }
            counts[first, default: 0] += 1
        }
        return order.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) || ((counts[$0] ?? 0) == (counts[$1] ?? 0)
            && (order.firstIndex(of: $0) ?? 0) > (order.firstIndex(of: $1) ?? 0)) }
    }

    /// 後ろの紙のずらし幅。
    private var offset: CGFloat { max(3, width * 0.035) }

    var body: some View {
        let height = width * coverShape.heightRatio
        VStack(spacing: 4) {
            if let first = books.first {
                // 紙をずらすぶん(右と上に 2 枚ぶん)を空けて、表紙はその内側に描く。
                SmartBookThumbnail(
                    book: first, width: width - offset * 2, height: height - offset * 2,
                    frameAspect: coverShape.cropAspect, fit: coverFit, cropAnchor: cropAnchor,
                    marginColor: appearance.effectiveSmartLibraryCoverMargin,
                    alignment: coverShape.uncroppedAlignment,
                    stack: .init(layers: 2, offset: offset, count: books.count),
                    isSelected: isSelected, isFocused: isFocused, isContextTarget: isContextTarget,
                    savesToDisk: savesToDisk, onImageRetained: onImageRetained
                )
                .frame(width: width, height: height, alignment: .bottomLeading)
            }
            SmartCaptionLines(fontSize: appearance.smartLibraryCaptionFontSize, width: width) {
                Text(verbatim: name)
                    .font(.system(size: appearance.smartLibraryCaptionFontSize, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.system(size: appearance.smartLibraryCaptionFontSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        // 下の 2 行はどちらも 1 行で省略するので、添え書き(シリーズの主な著者)の全体も入れる(2026-10-12)。
        .help(subtitle.map { name + "\n" + $0 } ?? name)
    }
}

/// 本の表紙(ファイルブラウザのアイコン表示と同じ提供役から引く。FileBrowserCoverArea と同じ)。
private struct SmartBookThumbnail: View {
    /// 束として描くときの、後ろの紙と冊数バッジ(SmartGroupCell)。
    struct Stack {
        let layers: Int
        let offset: CGFloat
        let count: Int
    }

    let book: SmartBook
    let width: CGFloat
    let height: CGFloat
    /// 枠の比(幅 ÷ 高さ。`SmartLibraryCoverShape.cropAspect`)。nil(「実際の画像に合わせる」)なら切らずに箱へ収める。
    /// 枠があるときは、その比の枠を `width`×`height` に収めた大きさで描く(束は紙のずらし幅を引いた箱なので、箱の比と
    /// 少し違う)。切るか余白を付けるかは `fit` を**この表紙の比で**解決して決める(`CoverFit.resolved`。「向きで切り替える」は
    /// 表紙ごとに違うので、絵が届いてから決める)。切るなら絵をその比に切って(`cropAnchor` の所を残す)枠いっぱいに、
    /// 余白なら枠を `marginColor` で塗って絵を中央に収め、枠ごと 1 枚の表紙として描く(紙・バッジ・選択の枠も枠に合わせる)。
    var frameAspect: CGFloat?
    var fit: CoverFit = .crop
    /// 切るときに残す位置(切らないときは使わない)。
    var cropAnchor: CoverCropAnchor = .center
    /// 余白を付けるときの余白の色。
    var marginColor: Color = AppearanceSettings.defaultCoverMargin
    /// 絵を枠のどこへ置くか(切らないときだけ違いが出る。`SmartLibraryCoverShape.uncroppedAlignment`)。
    var alignment: Alignment = .bottom
    var stack: Stack?
    /// 選択の枠(表紙の絵の実際の大きさに掛ける ―― 枠に掛けると細長い表紙の左右が空く。紙と同じ理由)。
    var isSelected = false
    var isFocused = true
    /// 右クリックの相手か(枠を描く。HomeContextMenuTargetBorder。2026-09-27)。
    var isContextTarget = false
    var savesToDisk = true
    var onImageRetained: (CGImage) -> Void = { _ in }
    @EnvironmentObject private var appearance: AppearanceSettings

    @EnvironmentObject private var thumbnails: FileBrowserThumbnailProvider
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var didFail = false
    /// いま持っている絵を、どの段(`pixelTier`)で引いたか。
    @State private var loadedTier: CGFloat = 0
    /// その絵の出どころの鍵(`contentKey`)。出どころが変わったら大きさに関わらず引き直す。
    @State private var loadedContentKey = ""
    /// 切った絵の控え(`CropCache`)。
    @State private var cropCache = CropCache()
    /// `.task` が届く前に、提供役のメモリから同期で引いた絵(`FirstFrameImage`)。
    @State private var firstFrame = FirstFrameImage()
    /// 絵が届かないまま少し経ったか(スピナーを出す。`load` のコメント)。
    @State private var isSpinnerDue = false

    /// 作り直した直後のセルが最初のフレームから描く絵の控え(2026-09-27、表示の切り替えの監査)。
    ///
    /// ホームは本を開いている間は捨てられ、戻るとこのセルは `image == nil` から作り直される。以前は非同期の頼み
    /// (`FileBrowserThumbnailProvider.thumbnail`)しか絵を持ってこなかったので、**絵が提供役のメモリに残っていても**最初の
    /// 数フレームはスピナーが見え、戻るたびに表紙が一斉に「スピナー → 絵」と点滅していた。body で提供役のメモリだけを
    /// 同期で覗けば(`cachedThumbnail`。ディスク・ネットワークには触れない)、最初のフレームから絵が出る。引いた結果(外れも)は
    /// 鍵ごとに 1 度だけ(`makeImage()` は呼ぶたびに別の `CGImage` を返すので、body のたびに作ると描き直しを招く。`CropCache` と
    /// 同じ理由)。参照型に持つのは body の中で書き換えるため。
    private final class FirstFrameImage {
        var key = ""
        var image: CGImage?
    }

    /// 切った絵を、元の絵と切り方が同じ間は同じオブジェクトで返す(2026-09-25 の監査)。`CGImage.cropping(to:)` は呼ぶたびに
    /// 別のオブジェクトを返すので、body で毎回切ると、選択・矢印キー・一覧の publish のたびに SwiftUI が絵を差し替わったものと
    /// みなして描き直していた(ライブラリの札の `CollectionTile.SliceCache` と同じ理由)。
    private final class CropCache {
        private var source: CGImage?
        private var aspect: CGFloat = 0
        private var anchor: CoverCropAnchor = .center
        private var cropped: CGImage?

        func cropped(_ image: CGImage, to aspect: CGFloat, anchor: CoverCropAnchor) -> CGImage {
            if let cached = cropped, source === image, self.aspect == aspect, self.anchor == anchor { return cached }
            let made = CoverImageResolver.cropped(image, to: aspect, anchor: anchor)
            source = image
            self.aspect = aspect
            self.anchor = anchor
            cropped = made
            return made
        }
    }

    private var entry: FileBrowserEntry { book.fileBrowserEntry }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CollectionCoverThumbnail.cornerRadius(forWidth: width), style: .continuous)
        ZStack(alignment: alignment) {
            if let image = displayedImage {
                // この表紙に実際に使う合わせ方(枠が無ければ nil = 切らずに収める)。
                let mode = frameAspect.map {
                    fit.resolved(imageAspect: image.height > 0 ? CGFloat(image.width) / CGFloat(image.height) : 0, frameAspect: $0)
                }
                let cropAspect = mode == .crop ? frameAspect : nil
                let padding = mode == .pad ? frameAspect.map { (aspect: $0, color: marginColor) } : nil
                // 絵を描く大きさ(紙とバッジをこの大きさに合わせる)。切らないなら絵を枠に収めた大きさ、切るならその比の枠。
                let box = CGSize(width: width, height: height)
                let size = (cropAspect ?? padding?.aspect).map { Self.fittedSize(aspect: $0, in: box) }
                    ?? Self.fittedSize(of: image, in: box)
                // 切るのは表示のたび(ライブラリのカバーと同じ。CoverImageResolver.cropped のコメント)。CGImage の切り出しは
                // 画素を写さないので軽い。切った後の端数は下の .fill と枠で吸収する。
                let drawn = cropAspect.map { cropCache.cropped(image, to: $0, anchor: cropAnchor) } ?? image
                ZStack {
                    // 余白を付けるときは枠を余白の色で塗る(ライブラリの CollectionCoverThumbnail と同じ見た目)。
                    if let padding { padding.color }
                    Image(decorative: drawn, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: cropAspect == nil ? .fit : .fill)
                }
                    .frame(width: size.width, height: size.height)
                    .clipShape(shape)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .overlay { selectionBorder(shape: shape) }
                    .panelOutlinedAccent(in: shape, isEnabled: isSelected)
                    .overlay { HomeContextMenuTargetBorder(shape: shape, isTarget: isContextTarget) }
                    .background(alignment: .bottomLeading) { stackedSheets(shape: shape) }
                    .overlay(alignment: .bottomTrailing) { countBadge }
            } else {
                shape.fill(Color.secondary.opacity(0.15))
                    .panelOutlinedFrame(in: shape)
                    .overlay { selectionBorder(shape: shape) }
                    .overlay { HomeContextMenuTargetBorder(shape: shape, isTarget: isContextTarget) }
                    .background(alignment: .bottomLeading) { stackedSheets(shape: shape) }
                    .overlay(alignment: .bottomTrailing) { countBadge }
                    .overlay {
                        if didFail {
                            Image(systemName: book.kind == .folder ? "folder" : "book.closed")
                                .font(.system(size: width / 4))
                                .foregroundStyle(.secondary)
                        } else if isSpinnerDue {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .frame(width: width, height: height, alignment: alignment)
        // 引き直しの契機は「出どころ」(`contentKey`)と「段」(`pixelSize`)だけ(2026-09-25 の監査)。以前は表示の幅(pt)と
        // 提供役の `revision` を入れていたので、スライダー・ピンチで幅が 1pt 変わるたび、表紙が 1 冊できるたびに、見えている
        // 全セルが頼み直して使い捨ての CGImage を作り、帳簿(LazyCellImageBudget)に積んでグリッドの作り直しを呼び込んでいた。
        // 段が同じなら持っている絵を縮めて描けば足りる(`.resizable()`)。小さくする方向でも引き直さない(`load`)。
        .task(id: "\(contentKey)|\(Int(pixelSize))") {
            await load(pixelSize: pixelSize, contentKey: contentKey)
        }
    }

    /// 描く絵。`.task` が届く前は提供役のメモリから同期で引いたもの(`FirstFrameImage`)。
    private var displayedImage: CGImage? {
        if let image { return image }
        guard let kind = thumbnailKind else { return nil }
        let size = pixelSize
        let key = "\(contentKey)|\(Int(size))"
        if firstFrame.key != key {
            firstFrame.key = key
            firstFrame.image = thumbnails.cachedThumbnail(for: entry, kind: kind, pixelSize: size)?.makeImage()
        }
        return firstFrame.image
    }

    /// 絵の種類(作れない項目は nil)。
    private var thumbnailKind: BookThumbnailer.Kind? {
        BookThumbnailer.kind(
            forName: URL(fileURLWithPath: book.id, isDirectory: book.kind == .folder).lastPathComponent,
            isNavigableFolder: book.kind == .folder, isPackage: false, isSymbolicLink: false
        )
    }

    /// 引く段。切るときは、枠からはみ出して捨てるぶんも見込んで 1.5 倍で引く(2:3 の絵を 1:1 や 3:2 の枠いっぱいに合わせると、
    /// 長いほうの辺は枠の長いほうの辺の 1.5 倍になる。3:2 の絵を 2:3 の枠に合わせても同じ)。
    private var pixelSize: CGFloat {
        let displaySize = max(width, height) * (frameAspect == nil || fit == .pad ? 1 : 1.5)
        return FileBrowserThumbnailProvider.pixelTier(forDisplaySize: displaySize, scale: displayScale)
    }

    /// 大きさ以外で絵が変わる要素: 出どころ(コレクションの表紙ができた・差し替わった、表紙の指定、キャッシュを消した。
    /// `FileBrowserThumbnailProvider.sourceKey`)と、探したときに記録した鍵(更新日時・サイズ・inode ―― 探し直してファイルが
    /// 差し替わっていたと分かったら、新しい表紙を引き直す)。セルは提供役を観測しているので、`revision` が進めばここを読み直す。
    private var contentKey: String {
        let source = thumbnailKind.map { thumbnails.sourceKey(for: entry, kind: $0) } ?? ""
        return "\(book.id)|\(source)|\(book.thumbnailKey.map { "\($0.inode)-\($0.modified)-\($0.size)" } ?? "")"
    }

    /// 枠(`box`)に縦横比を保って収めた大きさ。
    static func fittedSize(of image: CGImage, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        return fittedSize(aspect: CGFloat(image.width) / CGFloat(image.height), in: box)
    }

    /// 比(幅 ÷ 高さ)`aspect` の長方形を、枠(`box`)に収めた大きさ。
    static func fittedSize(aspect: CGFloat, in box: CGSize) -> CGSize {
        guard aspect > 0, box.height > 0 else { return box }
        if aspect > box.width / box.height {
            return CGSize(width: box.width, height: box.width / aspect)
        }
        return CGSize(width: box.height * aspect, height: box.height)
    }

    /// 選択の枠(コレクションの中のカバーと同じ形。すりガラス面の色に溶けないよう、呼ぶ側で反対色の縁も掛ける)。
    @ViewBuilder
    private func selectionBorder(shape: RoundedRectangle) -> some View {
        if isSelected {
            SelectionEmphasisBorder(shape: shape, isFocused: isFocused)
        }
    }

    /// 束の後ろの紙(奥ほど薄く、右上へずらす)。表紙と同じ大きさ(`.background` なので前の面の大きさで描かれる)。
    /// 絵の無い面なので、すりガラス面を文字色で塗っても在りかが分かるよう縁を引く。
    @ViewBuilder
    private func stackedSheets(shape: RoundedRectangle) -> some View {
        if let stack {
            ZStack {
                ForEach((1...max(1, stack.layers)).reversed(), id: \.self) { layer in
                    // 色は環境設定「外観」→「ホーム」→「スマートライブラリ」(既定は明暗に追従するコントロールの地)。
                    shape.fill(appearance.effectiveSmartLibrarySeriesSheet.opacity(layer == stack.layers ? 0.7 : 0.9))
                        .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                        .panelOutlinedFrame(in: shape)
                        .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                        .offset(x: stack.offset * CGFloat(layer), y: -stack.offset * CGFloat(layer))
                }
            }
        }
    }

    /// 束の冊数バッジ(表紙の右下。コレクションの札の冊数バッジと同じ形。大きさは環境設定「外観」→「ホーム」→
    /// 「スマートライブラリ」の「冊数バッジの大きさ」)。
    @ViewBuilder
    private var countBadge: some View {
        if let stack {
            let size = appearance.smartLibraryBadgeSize
            Text(verbatim: "\(stack.count)")
                .font(.system(size: size.fontSize))
                .monospacedDigit()
                .padding(.horizontal, size.horizontalPadding)
                .padding(.vertical, size.verticalPadding)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: size.borderWidth))
                .foregroundStyle(Color.white)
                .padding(4)
        }
    }

    private func load(pixelSize: CGFloat, contentKey: String) async {
        let entry = entry
        guard let kind = thumbnailKind else {
            didFail = true
            return
        }
        // 出どころが同じで、持っている絵が今の段以上なら引き直さない(縮めて描けば足りる。CollectionCoverThumbnail と同じ ――
        // 引き直した絵は帳簿に積まれていくので、往復のたびにグリッドの作り直しを呼び込む)。
        if image != nil, loadedContentKey == contentKey, pixelSize <= loadedTier { return }
        // 最初のフレームのためにメモリから同期で引いた絵があれば、それをそのまま持つ(`FirstFrameImage`。頼み直すと同じ絵の
        // 別の `CGImage` が届き、描き直しが 1 回増えるだけ)。
        if image == nil, firstFrame.key == "\(contentKey)|\(Int(pixelSize))", let early = firstFrame.image {
            didFail = false
            image = early
            loadedTier = pixelSize
            loadedContentKey = contentKey
            onImageRetained(early)
            return
        }
        // スピナーは、絵が少し待っても届かないときだけ出す(2026-09-27、表示の切り替えの監査)。ディスクキャッシュから引ける
        // 絵は数ミリ秒で届くので、すぐ出すと戻るたびにスピナーが一瞬ずつ瞬いていた。
        // 時限は `DispatchQueue.main.asyncAfter`(CLAUDE.md「待ちを見せる」の決まり。2026-10-11 の規約監査 ―― 以前の `Task.sleep` は
        // 協調スレッドプールが塞がっていると発火せず、絵が届かないままスピナーも出なかった)。
        let spinnerTimer: SpinnerTimer? = image == nil && !isSpinnerDue ? SpinnerTimer() : nil
        if let spinnerTimer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard !spinnerTimer.isCancelled else { return }
                isSpinnerDue = true
            }
        }
        defer { spinnerTimer?.isCancelled = true }
        // 探したときに記録した鍵で引く(ネットワークの本でもファイルを読みに行かずに、保存してある表紙が出る)。
        let buffer = await thumbnails.thumbnail(for: entry, kind: kind, pixelSize: pixelSize, savesToDisk: savesToDisk,
                                                knownKey: book.thumbnailKey)
        guard !Task.isCancelled else { return }
        guard let made = buffer?.makeImage() else {
            didFail = image == nil
            return
        }
        didFail = false
        image = made
        loadedTier = pixelSize
        loadedContentKey = contentKey
        onImageRetained(made)
    }
}

/// 表紙のスピナーを出すまでの時限の取り消し印(`asyncAfter` は取り消せないので、届いたときに見る)。
private final class SpinnerTimer {
    var isCancelled = false
}

/// 対象フォルダの欄の受け口(使えないときは付けない ―― 付けたまま断ると、ウインドウ全体の受け口へ回らない)。
private struct SmartFolderDropTarget: ViewModifier {
    let isEnabled: Bool
    @Binding var isTargeted: Bool
    let refusesDrop: () -> Bool
    let receive: ([URL]) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content.fileURLDropTarget(isTargeted: $isTargeted, refusesDrop: refusesDrop, receiveURLs: receive)
        } else {
            content
        }
    }
}
