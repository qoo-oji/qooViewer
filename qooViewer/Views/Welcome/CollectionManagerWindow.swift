import SwiftUI

/// 「コレクションの管理」ウインドウ(2026-12-30、利用者の要望)。左でコレクショングループを選び、右の一覧で、そのコレクションの名前・
/// 自動登録フォルダ・同期を見て、まとめて変える。追加と削除もできる。
///
/// 名前は一覧の欄でそのまま(`CollectionNameField`)、同期はチェックボックスで、フォルダは列の右端の「変更…」のパネルで変える。
/// フォルダを外す・パスを打つのは右クリックの「コレクションの設定…」(ホームと同じ `CollectionSettingsPopover`)。
/// 右クリックのメニューもホームと同じ部品(`CollectionMenuItems`)。追加は左で選んでいるグループへ、削除は選んでいる行を、どちらも
/// ホームと同じ手順(`CollectionBookAdding.create` / `collectionDeletionAlert`)で行う。
///
/// 見た目と操作は「メタデータの編集」(行の選択・右クリック・ツールバーの並び)と「ブックマーク・レイアウトの編集」(左ペイン)に揃える。
struct CollectionManagerWindow: View {
    static let windowID = "collectionManager"

    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var autoFolderScanner: CollectionAutoFolderScanner
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.locale) private var locale

    @State private var selectedGroupID: UUID?
    @State private var searchText = ""
    /// 設定の面を出しているコレクション。
    @State private var editingCollectionID: UUID?
    /// チェックを入れたコレクション(削除・移動の相手)。
    @State private var selectedIDs: Set<UUID> = []
    /// 削除の確認を出しているコレクション。
    @State private var deletingIDs: [UUID] = []
    /// 新しいコレクションの名前を訊いているか。
    @State private var isNaming = false
    /// 作っている間の仕事(フォルダを読む間は札を出す)。
    @State private var creating: Task<Void, Never>?
    /// 作った後の「本を追加」パネル。
    @State private var addingBooks: WelcomeLibraryState.AddBooksTarget?
    @State private var toast = ToastState()
    @State private var columnCustomization = TableColumnCustomization<CollectionRow>()
    @State private var nameColumnWidth: CGFloat = 160
    @State private var folderColumnWidth = ExportColumnWidthEstimator.pathColumnMin
    @State private var didAutoSizeColumns = false

    var body: some View {
        // 選んでいなければ先頭(グループは必ず 1 つ以上ある)。
        let group = WelcomeDropHandling.resolvedLibrary(selectedID: selectedGroupID, collectionStore: collectionStore)
        let collections = group.map { collectionStore.collections(in: $0, sort: .nameAscending) } ?? []
        let shown = LibrarySearchQuery(searchText).map { query in
            collections.filter {
                query.matchesAny(normalized: [$0.name, $0.autoFolderPath ?? ""].map(LibrarySearchQuery.normalized))
            }
        } ?? collections
        NavigationSplitView {
            List(selection: Binding(get: { group?.id }, set: { if let id = $0 { selectedGroupID = id } })) {
                ForEach(collectionStore.libraries) { library in
                    let name = library.displayName(language: locale)
                    SidebarRowLabel(
                        systemImage: "books.vertical", title: name, count: collectionStore.collections(in: library).count,
                        isSelected: library.id == group?.id)
                        .toolTip(name)
                }
            }
            .listStyle(.sidebar)
            .hardTopScrollEdgeEffect()
            .sidebarWidth(fitting: collectionStore.libraries.map { ($0.displayName(language: locale), 90) })
        } detail: {
            ListWindow(minWidth: 680, searchText: $searchText) {
                if collections.isEmpty {
                    ContentUnavailableView("No Collections", systemImage: "books.vertical")
                } else if shown.isEmpty {
                    ListWindowNoMatches(title: "No Matches", description: "No collections match the search.")
                } else if let group {
                    table(shown, in: group)
                        .collectionDeletionAlert($deletingIDs, in: group)
                }
            } status: {
                Text("\(shown.count) of \(collections.count) collections shown")
                ListWindowSelectedCount(count: selectedIDs.count, text: "\(selectedIDs.count) collections selected")
            } tools: {
                SelectAllToggle(isOn: $selectedIDs[containsEvery: shown.map(\.id)])
                    .disabled(shown.isEmpty)
                Button("New Collection…", systemImage: "plus") { isNaming = true }
                    .labelStyle(.titleAndIcon)
                    .toolTip("New Collection…")
                    // 作っている間(フォルダを読む間)は次を始めない ―― 札と「中止」は 1 つ分しか無い。
                    .disabled(creating != nil)
                DeleteSelectedButton(isDisabled: selectedIDs.isEmpty) {
                    deletingIDs = shown.map(\.id).filter(selectedIDs.contains)
                }
            }
            // 名前のシートとは別のビューに付ける(同じビューに `.sheet` を 2 つ付けると、後のものだけが効く)。
            .addBooksSheet($addingBooks)
            .overlay {
                BookLoadingOverlay(progress: creating == nil ? nil : BookLoadProgress(), purpose: .adding) {
                    creating?.cancel()
                    creating = nil
                }
            }
            .toastOverlay(toast)
        }
        .sheet(isPresented: $isNaming) {
            if let group {
                CollectionNameSheet(
                    kind: .newCollection, initialName: "", isDuplicate: { collectionStore.hasCollectionNamed($0, in: group) },
                    autoFolder: .init(),
                    onCommit: { name, chosen in
                        creating = Task {
                            let target = await CollectionBookAdding.create(
                                .init(defaultName: "", books: [], fromShelf: false, fromDrop: false), name: name, autoFolder: chosen,
                                in: group, preferences: preferences, folderAccess: folderAccess,
                                collectionStore: collectionStore, coverExtractor: coverExtractor, autoFolderScanner: autoFolderScanner,
                                // 待つ間に機能を OFF にされたら作らない。
                                isCancelled: { Task.isCancelled || !preferences.libraryFeatureEnabled },
                                notify: { toast.show($0) })
                            guard !Task.isCancelled else { return }
                            creating = nil
                            // 閉じかけのシートの上へ次のシートを重ねないよう、1 回だけ遅らせる(WelcomeView と同じ)。
                            if let target { DispatchQueue.main.async { addingBooks = target } }
                        }
                    })
            }
        }
        // 選択・削除の確認・設定の面の相手は、いま出ているものだけ(グループを替えた・絞り込んだ・消えたものを、見えないまま消さない)。確認と設定の面は
        // 一覧・行に付いているので、それが消えると自分では相手を捨てられず、また出たときに勝手に開く。
        .onChange(of: shown.map(\.id)) { _, ids in
            selectedIDs.formIntersection(ids)
            deletingIDs.removeAll { !ids.contains($0) }
            if let editing = editingCollectionID, !ids.contains(editing) { editingCollectionID = nil }
        }
        // 選んでいるグループが空でも、開いた時点で決める(測るのはすべてのグループのコレクション)。
        .autoSizesColumns(rowCount: collectionStore.libraries.count, isDone: $didAutoSizeColumns) {
            let all = collectionStore.libraries.flatMap { collectionStore.collections(in: $0) }
            nameColumnWidth = ExportColumnWidthEstimator.idealWidth(for: all.map(\.name), minWidth: 160, maxWidth: 320)
            folderColumnWidth = ExportColumnWidthEstimator.pathColumnWidth(for: all.compactMap(\.autoFolderPath))
                + ListRowButton.columnWidth("Change…", locale: locale)
        }
        // 選んでいたグループが消えたら、選択も捨てる(取り消しで戻ったときに、表示が勝手に移らないように)。
        .onChange(of: collectionStore.libraries.map(\.id)) { _, ids in
            if let selected = selectedGroupID, !ids.contains(selected) { selectedGroupID = nil }
        }
        // 閉じたら、検索・選択・出しているシートと設定の面・作っている途中の仕事・知らせを捨てる(`Window` シーンは閉じても @State が残る)。
        .auxiliaryWindowPresence { isPresented in
            guard !isPresented else { return }
            searchText = ""
            editingCollectionID = nil
            selectedIDs = []
            dropSheets()
            creating?.cancel()
            creating = nil
            toast.dismiss()
        }
        .closesWhileOff(\.libraryFeatureEnabled, windowID: Self.windowID) { dropSheets() }
    }

    private func dropSheets() {
        deletingIDs = []
        isNaming = false
        addingBooks = nil
    }

    private func table(_ collections: [CollectionRow], in group: LibraryRow) -> some View {
        Table(of: CollectionRow.self, columnCustomization: $columnCustomization) {
            listControlColumn(width: ListSelectionCell.width) { collection in
                ListSelectionCell(name: collection.name, isOn: $selectedIDs[contains: collection.id])
            }
            TableColumn("Collection") { collection in
                CollectionNameField(collection: collection) { toast.show($0) }
            }
                .listColumn("name", min: 120, ideal: nameColumnWidth)
            TableColumn("Auto-Add Folder") { collection in
                HStack(spacing: 8) {
                    if let folder = collection.autoFolderURL {
                        if !folderAccess.isPathCovered(folder) {
                            // 許可が無い・繋がっていないなど。理由は設定の面が言う。
                            Image(systemName: "folder.badge.questionmark")
                                .foregroundStyle(.secondary)
                                .toolTip("qooViewer can’t read this folder now. Open “Collection Settings…” to check it.")
                                .accessibilityLabel(Text("qooViewer can’t read this folder now. Open “Collection Settings…” to check it."))
                        }
                        TruncatedText(folder.path)
                    } else {
                        Text("None (no auto-add)").foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    ListRowButton(title: "Change…") {
                        CollectionAutoFolderRow.choose(
                            from: collection.autoFolderURL, locale: locale, folderAccess: folderAccess, in: collectionStore.folderChanges
                        ) { folder, _ in
                            await CollectionSettingsPopover.write(
                                folder: folder, syncs: nil, to: collection.id, in: collectionStore, scanner: autoFolderScanner)
                        }
                    }
                        .fixedSize()
                        .popover(isPresented: $editingCollectionID[is: collection.id], arrowEdge: .leading) {
                            CollectionSettingsPopover(collectionID: collection.id)
                        }
                }
            }
            .listColumn("folder", min: ExportColumnWidthEstimator.pathColumnMin, ideal: folderColumnWidth)
            TableColumn("Sync") { collection in
                // 行を選ぶチェックボックスと紛れないよう、こちらはスイッチ(2026-12-31、利用者の決定)。
                Toggle(isOn: Binding(
                    get: { collection.isSynced },
                    set: {
                        collectionStore.setAutoFolderSyncs($0, for: collection)
                        autoFolderScanner.scheduleScan()
                    }
                )) { Text(verbatim: "\(locale.text("Sync")) \(collection.name)") }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .disabled(collection.autoFolderPath == nil)
            }
            .fixedListColumn(width: MetadataButtonWidthEstimator.equalWidth(for: [locale.text("Sync")], minWidth: 48, chrome: 12))
        } rows: {
            ForEach(collections) { collection in
                // チェックを入れた行の上ならチェックした全部、それ以外の行ならその 1 つが相手。
                let targets = selectedIDs.contains(collection.id) ? collections.filter { selectedIDs.contains($0.id) } : [collection]
                TableRow(collection).contextMenu {
                    CollectionMenuItems(
                        collection: collection, targets: targets, library: group, allowsEditing: true, addingBooks: $addingBooks,
                        showSettings: { editingCollectionID = collection.id }, delete: { deletingIDs = targets.map(\.id) })
                }
            }
        }
        .id(didAutoSizeColumns)
        // 行を選ばない一覧は、押されても焦点を受け取らない。名前を打っている欄の外を押したら、焦点を外して書く(`FocusReleasingField` の
        // 型コメントと同じ事情。欄ごとに付けると、行の数だけクリックを見張ることになる)。
        .background(ClickWatch(events: [.leftMouseDown, .rightMouseDown]) { area, window, event in
            guard area.contains(event.locationInWindow), let field = window.editedField else { return false }
            return !field.convert(field.bounds, to: nil).contains(event.locationInWindow)
        })
    }
}

/// 一覧でそのまま打ち直せるコレクションの名前。名前を押すと編集に入る。Return・焦点が外れたとき・ウインドウを閉じたときに書き、Esc で元に戻す。
/// 空の名前と、同じグループで使われている名前は書かずに元へ戻す(後者は知らせる)。
private struct CollectionNameField: View {
    let collection: CollectionRow
    let notify: (String) -> Void

    @EnvironmentObject private var collectionStore: CollectionStore
    @Environment(\.locale) private var locale
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(collection: CollectionRow, notify: @escaping (String) -> Void) {
        self.collection = collection
        self.notify = notify
        _text = State(initialValue: collection.name)
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .lineLimit(1)
            .toolTip(text)
            .accessibilityLabel(Text("Collection"))
            .focused($isFocused)
            .onSubmit {
                commit()
                isFocused = false
            }
            .onExitCommand {
                text = collection.name
                isFocused = false
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: collection.name) { _, name in text = name }
            .commitsBeforeClosing { commit() }
    }

    private func commit() {
        let name = text.trimmed
        text = collection.name
        guard name != collection.name, let group = collection.libraryID.flatMap({ collectionStore.library(withID: $0) }) else { return }
        if collectionStore.hasCollectionNamed(name, in: group, excluding: collection) {
            notify(locale.text("A collection with this name already exists."))
        } else {
            collectionStore.rename(collection, to: name)
        }
    }
}
