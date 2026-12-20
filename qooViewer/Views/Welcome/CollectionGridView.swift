import AppKit
import Combine
import CoreGraphics
import SwiftUI

/// 選択中のライブラリのコレクションを、タイルで並べる画面(改善要望5)。
///
/// ■ 画面外のカバーを手放す
/// SwiftUIのLazyコンテナは画面外へ出たセルの保持物を解放しない(LazyCellImageBudget参照)。
/// コレクションが多いライブラリでは端まで流すだけで相応の量が積み上がるため、ページ一覧
/// グリッドと同じ帳簿で数え、予算を超えたらグリッドごと作り直す。表示に必要な画素数までしか
/// 復号していない(CollectionTileImageStore.image(for:pixelSize:))ので、予算はあちらより
/// 小さくてよい。
///
/// 作り直しの直後は画面内の札が読み直しになるが、焼いた札の絵は復号済みのままメモリに
/// 残っている(CollectionTileImageCache)ので、待たずに描き直せる ―― 以前はここに
/// メモリキャッシュが無く、作り直しのたびに絵がいったん消えてから出てくるのが見えていた
/// (ユーザー報告 2026-09-09)。
struct CollectionGridView: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 削除を取り消せるようにする積み場所(DataUndoStack。2026-09-27、監査 34)。
    @Environment(\.dataUndoStack) private var dataUndo
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var appState: AppState
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState
    let library: LibraryRow
    let allowsEditing: Bool

    /// リネーム・削除の対象。**モデルの参照ではなくidで持つ。**`@Model`のクラスは
    /// PersistentModel経由でIdentifiableに適合しており、自前の`id: UUID`と要件が衝突しうるため、
    /// このアプリでは一貫してidを明示して扱う(BookLibrary.swift末尾のコメント参照)。
    @State private var renamingCollectionID: UUID?
    /// 削除の確認を出している対象。空なら出していない。右クリックの「削除…」(1件)と
    /// ゴミ箱(編集モードで選んだぶん)の**両方がここへ集まる** ―― 同じビューに`.alert`を
    /// 2つ重ねると片方しか出ないことがあるため(WelcomeLibraryPaneの`.sheet`と同じ癖)。
    @State private var deletingCollectionIDs: [UUID] = []

    /// `.layoutDataDidChange` が届くたびに増やすだけの数。`body` で読んで、描き直しの契機にだけ使う。
    ///
    /// カバーの切り出し位置は本ごとの上書き(BookLayoutSettings)から読んでいるが、LayoutStoreは
    /// その変更で`objectWillChange`を出さない ―― レイアウトの読み取りは頻繁なので、published を
    /// 「レイアウト情報を持つ本の集合が変わったとき」だけに絞ってある(LayoutStore.
    /// refreshLayoutBookID のコメント)。そのため、通知を自分で拾って body を組み直す必要がある。
    /// 拾わないと、メタデータ編集で位置を変えても**次に何かをクリックするまで絵が変わらない**
    /// (ユーザー指摘 2026-09-09)。
    @State private var layoutRevision = 0

    /// 検索欄の焦点(メニューバーの「検索」⌘Fで入れる)。
    @FocusState private var isSearchFocused: Bool

    /// 検索欄の文字列を照合できる形にしたもの。空欄ならnil(絞り込まない)。
    private var searchQuery: LibrarySearchQuery? {
        LibrarySearchQuery(state.searchText)
    }

    /// いま出ているコレクション(検索で絞り込んだ後)。全選択・マーキー・右クリックの対象は
    /// すべてこれ ―― 見えていないものに手を出さない決まり(WelcomeLibraryState.searchText参照)。
    private var collections: [CollectionRow] {
        collectionStore.collections(in: library, sort: state.collectionSort, matching: searchQuery)
    }

    var body: some View {
        // 表紙の切り出し位置が変わったら描き直す(layoutRevision のコメント)。
        let _ = layoutRevision
        VStack(spacing: 0) {
            WelcomePaneHeaderLayout {
                Color.clear.frame(width: 0, height: 0)
                WelcomeSearchField(text: $state.searchText, prompt: "Search Collections", focus: $isSearchFocused)
                // コレクションを作る「＋」は左ペインの見出しにある(CollectionSidebar)。ここは並べ替えと大きさだけ。
                LibraryPaneControls(
                    sort: $state.collectionSort,
                    // コレクションそのものには書誌のタイトルが無いので「タイトル」は出さない
                    // (ItemSortOptionの型コメント参照)。
                    sortFields: ItemSortOption.Field.withoutTitle,
                    size: $state.tileSize,
                    sizeRange: WelcomeLibraryState.tileSizeRange,
                    sizeHelp: "Tile Size",
                    allowsEditing: allowsEditing,
                    home: state,
                    // 一覧には歯車が無い(コレクショングループの設定は左ペイン。CollectionSidebar)。
                    isShowingSettings: .constant(false)
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            // 後ろのウインドウでは操作列を薄くする(InactiveWindowDimming)。
            .dimsInInactiveWindow()

            if collections.isEmpty {
                if searchQuery != nil, !collectionStore.collections(in: library).isEmpty {
                    WelcomeNoMatchesMessage(textKey: "No collections match the search.")
                } else {
                    emptyMessage
                }
            } else if appState.hasSettledWindowFrame {
                grid
            } else {
                // **札はまだ描かない。** ウインドウの位置・サイズの復元と、トップバー・
                // この画面の操作列といった基本パーツの描画を先に通す(ユーザー要望
                // 2026-09-09。AppState.hasSettledWindowFrameのコメント参照)。1画面に札が
                // 100枚載る棚では最初のフレームの費用がそのまま起動の待ちに乗り、ウインドウが
                // 復元される様子まで見えていた。数フレーム遅れて札が現れるほうが穏当、
                // という判断。
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 並びが変わったら選択を並びに絞る(WelcomeLibraryState.showCollections。監査 H-1)。出たとき(本を開いて戻った・
        // 中から一覧へ戻った)も、離れていた間の変化を拾うために一度通す(initial)。
        .onChange(of: collections.map(\.id), initial: true) { _, order in
            state.showCollections(order)
        }
        .collectionRenameSheet(renamingID: $renamingCollectionID, in: library, collectionStore: collectionStore)
        .alert(
            deletionTitle,
            isPresented: Binding(
                get: { !deletingCollectionIDs.isEmpty },
                set: { if !$0 { deletingCollectionIDs = [] } }
            )
        ) {
            Button("Cancel", role: .cancel) { deletingCollectionIDs = [] }
            Button("Delete", role: .destructive) { confirmDeletion() }
        } message: {
            Text("Book files aren’t deleted.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .layoutDataDidChange)) { _ in
            layoutRevision &+= 1
        }
        // メニューバーの「ホーム」メニューから(WelcomeLibraryState.menuRequestのコメント)。右クリック・ゴミ箱と同じ状態を立てる。
        .onChange(of: state.menuRequest) { _, _ in
            guard let kind = state.takeMenuRequest(where: {
                switch $0 {
                case .renameCollection, .deleteCollections, .focusSearch: true
                default: false
                }
            }) else { return }
            switch kind {
            case .renameCollection(let id) where allowsEditing:
                renamingCollectionID = id
            case .deleteCollections(let ids) where allowsEditing:
                // メニューの値を作った後で並びが変わっていることがあるので、いま出ているものに絞る(監査 H-1)。
                let shown = Set(collections.map(\.id))
                deletingCollectionIDs = ids.filter(shown.contains)
                // 1 つも残らなければ鳴らす(メニューを押したのに黙って何もしない、にしない。2026-10-04 のレビューの R2-6)。
                if deletingCollectionIDs.isEmpty { UserFeedback.beep() }
            case .focusSearch:
                isSearchFocused = true
            default:
                break
            }
        }
    }

    /// 1件のときは従来どおりの文言、まとめて消すときは冊数入りの文言。英語では
    /// 「1 collections」になってしまうので、単数・複数で鍵を分けている。
    /// 題は消す相手を名指しする(Finder の「タグ“…”を削除しますか?」と同じ形。ダイアログの作法 ―― docs/09)。
    private var deletionTitle: Text {
        if deletingCollectionIDs.count == 1 {
            let name = deletingCollectionIDs.first.flatMap { collectionStore.collection(withID: $0)?.name } ?? ""
            return Text("Delete the collection “\(name)”?")
        }
        return Text("Delete \(deletingCollectionIDs.count) collections?")
    }

    /// ゴミ箱の相手 = いま出ているもののうち選んでいるもの(表示順。WelcomeLibraryState.targetCollectionIDs と同じ交わり)。
    private var selectedShownCollectionIDs: [UUID] {
        state.collectionSelection.isEmpty ? [] : collections.map(\.id).filter(state.collectionSelection.contains)
    }

    /// 名前を変えるシートの相手。この一覧のライブラリにある棚だけ(別のウインドウが消した・移したら nil ―― シートを閉じる)。
    private func confirmDeletion() {
        // 確認を出している間に別のウインドウが消していることがあるので、idから引き直す。**いま一覧に出ているものだけ**
        // (確認の間に別のウインドウが別のライブラリへ移した棚を、見えないまま消さない。監査 H-1)。
        let shown = Set(collections.map(\.id))
        let targets = deletingCollectionIDs.filter(shown.contains).compactMap { collectionStore.collection(withID: $0) }
        deletingCollectionIDs = []
        guard !targets.isEmpty else { return }
        DataUndoStack.deleteCollections(targets, in: collectionStore, recordingOn: dataUndo)
        state.clearSelection()
    }

    /// 札の下の名前1行ぶんの高さ(概算)+ 絵との間隔(CollectionTileのVStackの6pt)。
    /// 既定の13ptでは23ptで、この見積もりが定数24だった頃とほぼ同じ
    /// (CollectionDetailView.captionHeightと同じ式)。
    private var nameLineHeight: CGFloat {
        (appearance.collectionTileNameFontSize * 1.3).rounded(.up) + 6
    }

    private var grid: some View {
        HomeShelfGrid(
            state: state, rows: collections, selection: $state.collectionSelection,
            itemWidth: state.tileSize,
            // 札の高さ = 絵(ほぼ正方形。CoverAspectRatio.tileColumnsの計算)+ 名前の1行。
            itemHeight: state.tileSize + nameLineHeight,
            spacing: 24, cellsPerItem: library.coverAspectRatio.tileCellCount,
            cellImageBudget: .init(byteBudget: 64 * 1024 * 1024, memoryUsageRole: .collectionGridCells),
            scrollKey: WelcomeLibraryState.scrollKey(library: library.id),
            name: \.name,
            resize: { [weak state] in state?.resizeTiles(byMagnification: $0) },
            open: open,
            // Delete は、選んでいるコレクションの削除(確認を出す。2026-12-05 ―― 編集モードのゴミ箱の代わり)。
            delete: {
                guard allowsEditing, !selectedShownCollectionIDs.isEmpty else { return UserFeedback.beep() }
                deletingCollectionIDs = selectedShownCollectionIDs
            },
            cell: tile
        )
    }

    @ViewBuilder
    private func tile(for collection: CollectionRow, in context: HomeShelfCellContext) -> some View {
        let tile = CollectionTile(
            collection: collection,
            // 先頭の数冊だけを控えから引く(札ごとに全冊を並べ直さない。2026-09-27、表示の切り替えの監査。
            // CollectionStore.leadingItems のコメント)。
            items: collectionStore.leadingItems(
                in: collection, sort: state.itemSort, limit: library.coverAspectRatio.tileCellCount
            ),
            exists: { collectionStore.cachedFileExists(for: $0) },
            isExtracting: { coverExtractor.inFlightItemIDs.contains($0.id) },
            cropAnchor: { cropAnchor(for: $0) },
            coverRevision: { collectionStore.coverRevision(for: $0) },
            coverStore: collectionStore.coverStore,
            tileStore: collectionStore.tileStore,
            aspectRatio: library.coverAspectRatio,
            fit: library.coverFit,
            backgroundColor: appearance.effectiveCollectionTileBackground,
            size: state.tileSize,
            nameFontSize: appearance.collectionTileNameFontSize,
            badgeSize: appearance.collectionTileBadgeSize,
            itemCount: collectionStore.itemCount(in: collection),
            onImageRetained: context.onImageRetained,
            isSelected: context.isSelected,
            isFocused: context.isFocused,
            isContextTarget: context.isContextTarget,
            onClick: context.onClick
        )
        let targets = state.collectionSelection.contextTargets(clicked: collection, among: collections)
        // 1つを相手にする操作は、複数選んでいる間は**選べないようにする**(ユーザー指摘
        // 2026-09-09)。押せてしまうと、右クリックした1つだけに効くのか選んだ全部に効くのかが
        // 画面から読めない。
        let isSingle = targets.count == 1
        // 右クリックのメニューは**いつでも付ける**(2026-09-27、ホームの操作の統一。監査 #30)。「削除…」もいつでも出す
        // (2026-12-05 に編集モードを無くした。確認を出し、⌘Z で取り消せる)。シークレットウインドウでは書き込む項目を淡色にする
        // (消さない ―― 利用者の決定 2026-09-23)。
        tile
            .contextMenuHover(id: collection.id.uuidString, in: context.contextHighlight)
            // 札の上に落とした本は、ほかの場所と同じく「開く」(中央へのドロップはいつでも開く。コレクションへ足すのは左ペインの行へ ――
            // 2026-12-05 に編集モードを無くした。それまでは編集モードの間だけ、札の上に落とすとその札のコレクションへ足していた)。
            .contextMenu {
                Button("Open") { open(collection) }
                    .disabled(!isSingle)
                Divider()
                Button("Add Books…") {
                    state.addingBooks = .init(
                        collectionID: collection.id, name: collection.name, libraryID: library.id
                    )
                }
                // フォルダと同期しているコレクションには手で足せない(CollectionRow.isSynced)。
                .disabled(!isSingle || !allowsEditing || collection.isSynced)
                Divider()
                // 移したものは今見えていないので選択から外す(見えていないものをゴミ箱が消さないための決まり)。
                // 選択の外のタイルを右クリックして移したときは、関係ない選択を残す(2026-10-04 の監査 H-13。以前は
                // 選択を丸ごと捨てていた。ホーム ▸ 別のライブラリへ移動と共通の WelcomeLibraryState.collectionsMovedAway)。
                CollectionMoveMenu(targets: targets, library: library, allowsEditing: allowsEditing) {
                    state.collectionsMovedAway($0)
                }
                Divider()
                Button("Rename…") { renamingCollectionID = collection.id }
                    .disabled(!isSingle || !allowsEditing)
                Button("Delete…", role: .destructive) {
                    deletingCollectionIDs = targets.map(\.id)
                }
                .disabled(!allowsEditing)
            }
    }

    /// コレクションの中へ入る。**検索を残すかはここで決める** ―― 中に一致する本があれば残して
    /// そのまま本を絞り込み、名前だけが一致した棚なら捨てて全冊を出す
    /// (ユーザー要望 2026-09-13。WelcomeLibraryState.searchTextのコメント参照)。
    private func open(_ collection: CollectionRow) {
        let keepsSearch = searchQuery.map {
            collectionStore.containsItem(in: collection, matching: $0)
        } ?? false
        state.openCollection(collection.id, keepingSearch: keepsSearch)
    }

    /// このカバーで残す位置。本ごとの上書き(BookLayoutSettings)があればそれ、無ければ
    /// ライブラリの既定。`bookLayoutSettings`はbookIDの辞書引きなのでセル単位で呼んでよい
    /// (行の窓口 `Records` の写しを引くだけ)。
    private func cropAnchor(for item: CollectionItemRow) -> CoverCropAnchor {
        layoutStore.bookLayoutSettings(forBookID: item.bookID)?.coverCropAnchor
            ?? library.coverCropAnchor
    }

    private var emptyMessage: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            if appState.isPrivateWindow {
                // シークレットウインドウであることと、その意味(何も記録されない)を、本を開く前に
                // 明示する。タイトルバーの「(シークレット)」だけでは見落とされるため。
                VStack(spacing: 6) {
                    Label("Private Window", systemImage: "eyeglasses")
                        .font(.headline)
                    Text("Books opened in this window leave no trace: no history, reading position, bookmarks, layouts, metadata, or thumbnail cache is saved.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                // 文字だけの塊なので、面の「文字の影」設定に乗せる(すりガラス面の決まりごと)。
                .panelOutlinedContent()
                .padding(.bottom, 8)
            }
            Image(systemName: "books.vertical")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            Text("No collections to show")
                .foregroundStyle(.secondary)
                .panelOutlinedContent()
            // コレクションの作り方を言う(2026-12-05 から、左ペインの「＋」か、左の一覧へのドロップ。中央へのドロップは開く)。
            // シークレットウインドウでは作れない(「＋」は淡色で、左の一覧は受け口を持たない)ので、できること ―― 落とせば
            // 開く ―― だけを言う(10 回目のコードレビュー)。
            Text(
                allowsEditing
                    ? "Use ＋ in the left pane, or drop books or folders on the list there, to make a collection"
                    : "You can also open by dragging and dropping here"
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
            .panelOutlinedContent()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

/// 行をファイルの落とし先にする(左ペインのコレクションの行。CollectionSidebar.row)。受け口の中身は本を開く経路と同じ
/// `fileURLDropTarget`(URL の取り出しを 1 か所に保つ ―― BookFileDropTarget.swift)。
struct CollectionTileDropTarget: ViewModifier {
    let isEnabled: Bool
    @Binding var isTargeted: Bool
    let refusesDrop: () -> Bool
    /// - Parameter isFromHome: 落とした時点で、ホームから始まった本のドラッグの最中だったか(HomeBookDragTracker)。
    ///   **落とした時点で**訊いておく ―― URL の取り出しは非同期で、終わる頃にはドラッグ元の記録が下りている。
    let receive: (_ urls: [URL], _ isFromHome: Bool) -> Void

    /// 落とした時点の「ホームからのドラッグか」を、URL を取り出し終えるまで持っておく入れ物。
    @MainActor
    private final class DropOrigin {
        var isFromHome = false
    }

    func body(content: Content) -> some View {
        if isEnabled {
            let origin = DropOrigin()
            content.fileURLDropTarget(
                isTargeted: $isTargeted,
                refusesDrop: { [refusesDrop] in
                    origin.isFromHome = HomeBookDragTracker.isDraggingFromHome
                    return refusesDrop()
                },
                receiveURLs: { [receive] urls in receive(urls, origin.isFromHome) }
            )
        } else {
            content
        }
    }
}
