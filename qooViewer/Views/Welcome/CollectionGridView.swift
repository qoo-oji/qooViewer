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
    /// 札の下の名前の文字の大きさだけのために読む(nameLineHeight参照)。
    @EnvironmentObject private var preferences: AppPreferences
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState
    let library: BookLibrary
    let allowsEditing: Bool

    /// タイルの間隔。
    private static let spacing: CGFloat = 24
    /// グリッドの外周の余白。
    private static let gridPadding: CGFloat = 24
    /// 画面外に残ってよいカバーの総量。
    private static let coverByteBudget = 64 * 1024 * 1024

    var cellImageBudget = LazyCellImageBudget.ViewState(byteBudget: coverByteBudget, memoryUsageRole: .collectionGridCells)
    /// グリッドの見えている大きさ。帳簿の下限セル数(minimumCellCount)を見積もるためだけに持つ。
    @State private var gridSize: CGSize = .zero
    /// リネーム・削除の対象。**モデルの参照ではなくidで持つ。**`@Model`のクラスは
    /// PersistentModel経由でIdentifiableに適合しており、自前の`id: UUID`と要件が衝突しうるため、
    /// このアプリでは一貫してidを明示して扱う(BookLibrary.swift末尾のコメント参照)。
    @State private var renamingCollectionID: UUID?
    /// 削除の確認を出している対象。空なら出していない。右クリックの「削除…」(1件)と
    /// ゴミ箱(編集モードで選んだぶん)の**両方がここへ集まる** ―― 同じビューに`.alert`を
    /// 2つ重ねると片方しか出ないことがあるため(WelcomeLibraryPaneの`.sheet`と同じ癖)。
    @State private var deletingCollectionIDs: [UUID] = []

    /// `.layoutDataDidChange` が届くたびに増やすだけの数。**この値自体は読まない。**
    ///
    /// カバーの切り出し位置は本ごとの上書き(BookLayoutSettings)から読んでいるが、LayoutStoreは
    /// その変更で`objectWillChange`を出さない ―― レイアウトの読み取りは頻繁なので、published を
    /// 「レイアウト情報を持つ本の集合が変わったとき」だけに絞ってある(LayoutStore.
    /// refreshLayoutBookID のコメント)。そのため、通知を自分で拾って body を組み直す必要がある。
    /// 拾わないと、メタデータ編集で位置を変えても**次に何かをクリックするまで絵が変わらない**
    /// (ユーザー指摘 2026-09-09)。
    @State private var layoutRevision = 0

    /// 余白から帯を引いてまとめて選ぶための入れ物(MarqueeSelection参照)。**`@State`で持つ
    /// だけで購読しない** ―― 帯はドラッグ中ずっと動くので、購読すると一覧全体のbodyが
    /// 毎フレーム走る。帯を描くのは自分を購読する小さなビューのほう。
    @State private var marquee = MarqueeSelection()
    /// 検索欄の焦点(メニューバーの「検索」⌘Fで入れる)。
    @FocusState private var isSearchFocused: Bool
    /// 一覧がキーの行き先か(矢印キー・⌘A・Return を受ける。2026-09-27、ホームの操作の統一)。札を押す・余白を押すと入る。
    @FocusState private var isGridFocused: Bool
    /// 右クリックの相手の枠(HomeContextMenuTargetBorder)。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    /// 頭文字で選ぶ(type-select)の入力の控え。
    @State private var typeSelect = HomeTypeSelect()
    /// ファイルを運んでいる間、その上にある札(編集モードのとき。落とすとその札のコレクションへ足す)。
    @State private var dropTargetCollectionID: UUID?

    /// 検索欄の文字列を照合できる形にしたもの。空欄ならnil(絞り込まない)。
    private var searchQuery: LibrarySearchQuery? {
        LibrarySearchQuery(state.searchText)
    }

    /// いま出ているコレクション(検索で絞り込んだ後)。全選択・マーキー・右クリックの対象は
    /// すべてこれ ―― 見えていないものに手を出さない決まり(WelcomeLibraryState.searchText参照)。
    private var collections: [BookCollection] {
        collectionStore.collections(in: library, sort: state.collectionSort, matching: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            WelcomePaneHeaderLayout {
                Color.clear.frame(width: 0, height: 0)
                WelcomeSearchField(text: $state.searchText, prompt: "Search Collections", focus: $isSearchFocused)
                LibraryPaneControls(
                    addHelp: "New Collection",
                    onAdd: { beginCreatingCollection() },
                    isAllSelected: isEveryCollectionSelected,
                    canSelectAll: !collections.isEmpty,
                    onToggleSelectAll: { toggleSelectAll() },
                    deleteHelp: "Delete Selected Collections",
                    // 相手は表示中 ∩ 選択(監査 H-1。以前は生の選択で、見えていない棚まで消した)。
                    canDelete: !selectedShownCollectionIDs.isEmpty,
                    onDelete: { deletingCollectionIDs = selectedShownCollectionIDs },
                    isEditing: $state.isEditing,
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
                if searchQuery != nil, !library.collections.isEmpty {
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
        // 名前を変えるシートは、相手を解決できる間だけ出す(監査 H-3。以前は id の有無だけで出し、別のウインドウが消した・
        // 選択に残った消えた棚だと、中身の無いシートが出た)。解決できなくなったら id も捨てる。
        .sheet(
            isPresented: Binding(
                get: { renamingCollection != nil },
                set: { if !$0 { renamingCollectionID = nil } }
            )
        ) {
            if let collection = renamingCollection {
                CollectionNameSheet(
                    kind: .renameCollection,
                    initialName: collection.name,
                    isDuplicate: { name in
                        collectionStore.hasCollectionNamed(name, in: library, excluding: collection)
                    },
                    onCommit: { name, _ in collectionStore.rename(collection, to: name) }
                )
            }
        }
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
        .onChange(of: renamingCollectionID != nil && renamingCollection == nil) { _, isStale in
            if isStale { renamingCollectionID = nil }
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
        let selected = state.selectedCollectionIDs
        return selected.isEmpty ? [] : collections.map(\.id).filter(selected.contains)
    }

    /// 名前を変えるシートの相手。この一覧のライブラリにある棚だけ(別のウインドウが消した・移したら nil ―― シートを閉じる)。
    private var renamingCollection: BookCollection? {
        guard let collection = renamingCollectionID.flatMap({ collectionStore.collection(withID: $0) }),
              collection.library?.id == library.id
        else { return nil }
        return collection
    }

    /// いま出ているコレクションが残らず選ばれているか。空のときは false(押せる先が無い)。
    private var isEveryCollectionSelected: Bool {
        let shown = collections
        return !shown.isEmpty && shown.allSatisfy { state.selectedCollectionIDs.contains($0.id) }
    }

    /// 全選択 / 全選択解除。**いま出ているぶんだけ**を入れ替える ―― 選択は「いま目に見えて
    /// いる印」がすべて、という決まりに合わせる(WelcomeLibraryState.selectedCollectionIDs参照)。
    private func toggleSelectAll() {
        if isEveryCollectionSelected {
            state.clearSelection()
        } else {
            state.selectedCollectionIDs = Set(collections.map(\.id))
        }
    }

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

    /// 帳簿の下限セル数: 画面内に収まりうるカバーの数(列数 × 見えている行数 + 先読み分、
    /// × 札1枚のセル数)の3倍。これ未満で作り直すと、画面内ぶんの読み直しだけで再び予算へ達して
    /// 作り直しがループしかねない(LazyCellImageBudgetの型コメント参照。ThumbnailGridViewと
    /// 同じ見積もり方)。
    ///
    /// 以前は定数48(札8枚ぶん)だった(監査で指摘 2026-09-09)。どのウインドウでも1画面に
    /// 収まる札の数より少なく下限として効いておらず、27インチ5Kで札を最大・横長画像中心の
    /// ライブラリでは、画面内の168セルだけで64MBを超えてループする計算だった。
    private var minimumCellCount: Int {
        LazyCellImageBudget.minimumCellCount(
            visibleSize: gridSize,
            cellWidth: state.tileSize,
            // 札の高さ = 絵(ほぼ正方形。CoverAspectRatio.tileColumnsの計算)+ 名前の1行。
            cellHeight: state.tileSize + nameLineHeight,
            spacing: Self.spacing, padding: Self.gridPadding,
            cellsPerItem: library.coverAspectRatio.tileCellCount
        )
    }

    /// 札の下の名前1行ぶんの高さ(概算)+ 絵との間隔(CollectionTileのVStackの6pt)。
    /// 既定の13ptでは23ptで、この見積もりが定数24だった頃とほぼ同じ
    /// (CollectionDetailView.captionHeightと同じ式)。
    private var nameLineHeight: CGFloat {
        (appearance.collectionTileNameFontSize * 1.3).rounded(.up) + 6
    }

    /// グリッドの作り直しの鍵(下の`.id`とマーキーの控えの捨て方の両方が使う)。
    private var gridID: String {
        "\(library.id.uuidString)-\(cellImageBudget.epoch)"
    }

    private var grid: some View {
        // 列は**スライダーの値ちょうどの幅**で並べる(ユーザー要望 2026-09-13。
        // WelcomeGridColumns参照)。幅はGeometryReaderで取る ―― onGeometryChangeで測った
        // gridSizeは最初のフレームでは0で、1列で描いてから並び直すのが見えてしまう。
        GeometryReader { proxy in
            let columns = WelcomeGridColumns(
                availableWidth: proxy.size.width, itemWidth: state.tileSize,
                spacing: Self.spacing, padding: Self.gridPadding
            )
            ScrollView {
                LazyVGrid(columns: columns.gridItems(alignment: .top), spacing: Self.spacing) {
                    ForEach(collections, id: \.id) { collection in
                        tile(for: collection)
                            // 帯の当たり判定に使う矩形を知らせる(MarqueeSelection参照)。
                            .marqueeCell(collection.id, in: marquee)
                    }
                }
                // 固定幅の列はLazyVGridの左から詰められるので、グリッドの幅を列数ぶんに
                // 絞ってから中央に置く(ThumbnailGridViewと同じ)。**マーキーより内側で**
                // 広げ直すこと ―― 帯は余白(左右の空き)からも引けなければならない。
                .frame(width: columns.contentWidth)
                .frame(maxWidth: .infinity)
                .padding(Self.gridPadding)
                // 余白(札の隙間・外周・最後の行より下)から帯を引いてまとめて選べる。札の上で押し始めたドラッグは札のもの。
                // 2026-09-27 からは編集モードに関係なくいつでも、Finder と同じく ⌘ / ⇧ を押していなければ選び直し
                // (それまでは編集モードの中だけで、選択に足す向きだった)。余白のクリックは選択を外す。
                .marqueeSelectable(
                    marquee,
                    isEnabled: true,
                    minimumHeight: gridSize.height,
                    selection: $state.selectedCollectionIDs,
                    shownIDs: { Set(collections.map(\.id)) },
                    mode: .replacing,
                    onBackgroundClick: {
                        state.selectedCollectionIDs = []
                        isGridFocused = true
                    }
                )
                // 作り直しの鍵は2つ。
                //
                // - `epoch` … 画面外セルの保持物をまとめて手放すため(型コメント参照)
                // - `library.id` … ライブラリを切り替えたときに、**前のライブラリのカバーを手放す**
                //   ため。Lazyコンテナは ForEach の中身が総入れ替えになっても前に作ったセルを
                //   解放しない(型コメントと同じ話)ので、切り替えるたびに前の棚のぶんが
                //   `cellImageBudget` に乗ったまま積み上がる。並ぶものが全部変わる場面なので、
                //   ここで作り直して失うものは無い。
                .id(gridID)
            }
            // 本を開いて戻ってきた・コレクションから一覧へ戻ったときは、離れたときの位置から(2026-09-27。HomeScrollMemory)。
            .homeScrollRestoration(state.scrollMemory, key: WelcomeLibraryState.scrollKey(library: library.id))
        }
        // ピンチで札の大きさを変える(ユーザー要望 2026-09-13。ページ一覧パネルと同じ操作)。
        // 閉包はViewの値を捕まえない(welcomeGridPinchのコメント参照)。
        .welcomeGridPinch(scrollBox: marquee.scrollBox) { [weak state] magnification in
            state?.resizeTiles(byMagnification: magnification)
        }
        // 物理マウスホイール1ノッチで「設定したグリッドの行数」ぶん動かす(ユーザー要望 2026-09-23。
        // HomeWheelScroll)。裏の NSScrollView はマーキーが控えているものをそのまま使う。
        // 1行ぶん = 札の高さ(絵 + 名前1行)+ 行間(高さの式は minimumCellCount と同じ)。
        .homeGridWheelScroll(
            scrollBox: marquee.scrollBox,
            distancePerNotch: (state.tileSize + nameLineHeight + Self.spacing)
                * CGFloat(appearance.homeGridWheelScrollRows)
        )
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            gridSize = size
        }
        // 並ぶものが総入れ替えになったら、帯が覚えている矩形を捨てる(ライブラリの切り替え・
        // グリッドの作り直し)。**`.id`より外に付けること** ―― 中に付けるとビューごと
        // 作り直されて、変化に気づく前に消える。
        .onChange(of: gridID) { marquee.forgetFrames() }
        // キーは動かない外枠で受ける(セルに焦点を持たせると、Lazy なセルが手放されたときに行き先が消える ――
        // SmartLibraryPane.grid と同じ)。焦点の枠は描かない(選択の枠がある)。
        .focusable()
        .focusEffectDisabled()
        .focused($isGridFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKey(press)
        }
        // 「編集」▸「すべてを選択」(⌘A)。いま出ているぶんだけ。
        .onCommand(#selector(NSResponder.selectAll(_:))) {
            state.collectionSelection.selectAll(order: collections.map(\.id))
        }
        // 帯・全選択のボタンで選び直したら、そのままキーが効くように一覧へ焦点を移す。
        .onChange(of: state.selectedCollectionIDs) { _, selection in
            // 左の一覧を矢印キーで動かしている間は取らない(WelcomeLibraryState.isCollectionSidebarFocused)。
            if !selection.isEmpty, !state.isCollectionSidebarFocused { isGridFocused = true }
        }
        // 画面に出たらキーの行き先にする(コレクションへ入った・一覧へ戻った直後から矢印キー・Return・⌘↑ が効くように。
        // Finder がウインドウの一覧に焦点を置くのと同じ)。
        .onAppear { if !state.isCollectionSidebarFocused { isGridFocused = true } }
        // 左の一覧で Tab を押した(焦点をこちらへ)。
        .onChange(of: state.collectionContentFocusSerial) { _, _ in isGridFocused = true }
    }

    // MARK: - クリックとキー(2026-09-27、ホームの操作の統一。HomeGridInteraction)

    private var columnCount: Int {
        WelcomeGridColumns(
            availableWidth: gridSize.width, itemWidth: state.tileSize, spacing: Self.spacing, padding: Self.gridPadding
        ).count
    }

    /// 札のクリック。ふつうは選び、ダブルクリックで中へ入る(環境設定「クリック 1 回で開く」なら 1 回で入る)。
    private func clicked(_ collection: BookCollection) {
        isGridFocused = true
        switch HomeGridInteraction.currentClickAction(opensWithSingleClick: preferences.homeOpensWithSingleClick) {
        case .open:
            open(collection)
        case .select(let click):
            state.collectionSelection.click(collection.id, click, order: collections.map(\.id))
        case .ignore:
            break
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        // Tab は左ペインの一覧へ焦点を移す(ファイルブラウザのツリー ⇄ 一覧と同じ。2026-12-05)。
        if press.key == .tab, press.modifiers.isDisjoint(with: [.command, .option, .control]) {
            state.requestCollectionSidebarFocus()
            return .handled
        }
        guard let command = HomeGridInteraction.keyCommand(
            key: press.key, characters: press.characters, modifiers: press.modifiers
        ) else { return .ignored }
        let order = collections.map(\.id)
        var target: UUID?
        switch command {
        case .open:
            let selected = collections.filter { state.selectedCollectionIDs.contains($0.id) }
            guard let only = selected.first else { return .handled }
            // 複数を選んでいるときに 1 つだけ開くと、どれが開いたのか読めない(スマートライブラリと同じ)。
            guard selected.count == 1 else {
                UserFeedback.beep()
                return .handled
            }
            open(only)
            return .handled
        case .leave:
            // 一覧はいちばん外側(出る先が無い)。Esc は検索欄などへ渡す。
            return .ignored
        case .move(let direction, let extending):
            target = state.collectionSelection.move(direction, extending: extending, order: order, columns: columnCount)
        case .jump(let kind, let extending):
            let step = HomeGridReveal.rowsPerPage(marquee: marquee, spacing: Self.spacing) * columnCount
            target = state.collectionSelection.jump(kind.gridJump(step: step), extending: extending, order: order)
        case .typeSelect(let characters):
            let current = state.collectionSelection.cursor.flatMap { order.firstIndex(of: $0) }
            if let index = typeSelect.match(characters, names: collections.map(\.name), current: current) {
                state.collectionSelection.select(order[index])
                target = order[index]
            }
        }
        if let target, let index = order.firstIndex(of: target) {
            HomeGridReveal.reveal(row: index / columnCount, marquee: marquee, padding: Self.gridPadding, spacing: Self.spacing)
        }
        return .handled
    }

    /// この札が右クリックの相手か(枠を描く)。右クリックした札が選択の中なら選んだ札の全部(contextTargets と同じ規則)。
    private func isContextTarget(_ collection: BookCollection) -> Bool {
        guard let highlighted = contextHighlight.highlightedRowID else { return false }
        if highlighted == collection.id.uuidString { return true }
        let selection = state.selectedCollectionIDs
        return selection.count > 1 && selection.contains(collection.id)
            && selection.contains(where: { $0.uuidString == highlighted })
    }

    @ViewBuilder
    private func tile(for collection: BookCollection) -> some View {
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
            onImageRetained: { image, cellCount in
                cellImageBudget.note(
                    retaining: image, cellCount: cellCount, minimumCellCount: minimumCellCount
                )
            },
            isEditing: allowsEditing && state.isEditing,
            isSelected: state.selectedCollectionIDs.contains(collection.id),
            isFocused: isGridFocused,
            // 右クリックの相手・ファイルを落とす先のどちらでも同じ枠(どちらも「これが相手」の印)。
            isContextTarget: isContextTarget(collection) || dropTargetCollectionID == collection.id,
            onClick: { clicked(collection) }
        )
        let targets = contextTargets(for: collection)
        // 1つを相手にする操作は、複数選んでいる間は**選べないようにする**(ユーザー指摘
        // 2026-09-09)。押せてしまうと、右クリックした1つだけに効くのか選んだ全部に効くのかが
        // 画面から読めない。
        let isSingle = targets.count == 1
        // 右クリックのメニューは**いつでも付ける**(2026-09-27、ホームの操作の統一。監査 #30。それまでは編集モードの中だけで、
        // 閲覧中はメニューが出なかった)。**削除だけは今どおり編集モードの中**(利用者の判断 ―― 取り消せない書き込みなので、
        // ゴミ箱と同じくモードの奥に置く)。シークレットウインドウでは書き込む項目を淡色にする(消さない ―― 利用者の決定 2026-09-23)。
        tile
            .contextMenuHover(id: collection.id.uuidString, in: contextHighlight)
            // 編集モードでは、札の上に落とした本はその札のコレクションへ足す(2026-09-27、ホームの操作の統一。監査 #36 ―― 以前は
            // 札の上でも余白と同じく新しいコレクションを作っていた)。札の外(余白)はウインドウ全体の受け口のまま(WelcomeDropHandling)。
            .modifier(CollectionTileDropTarget(
                isEnabled: allowsEditing && state.isEditing,
                isTargeted: Binding(
                    get: { dropTargetCollectionID == collection.id },
                    set: { targeted in
                        if targeted {
                            dropTargetCollectionID = collection.id
                        } else if dropTargetCollectionID == collection.id {
                            dropTargetCollectionID = nil
                        }
                    }
                ),
                refusesDrop: { [weak appState] in
                    appState.map { HomeBookDragTracker.isDragging(from: $0) } ?? false
                },
                receive: { [weak appState] urls in
                    WelcomeDropHandling.addDropped(
                        urls, toCollection: collection.id, collectionStore: collectionStore,
                        coverExtractor: coverExtractor, preferences: preferences,
                        notify: { appState?.postViewerNotice($0) }, waitHost: appState
                    )
                }
            ))
            .contextMenu {
                Button("Open") { open(collection) }
                    .disabled(!isSingle)
                Divider()
                Button("Add Books…") {
                    state.addingBooks = .init(
                        collectionID: collection.id, name: collection.name, libraryID: library.id
                    )
                }
                // フォルダと同期しているコレクションには手で足せない(BookCollection.isSynced)。
                .disabled(!isSingle || !allowsEditing || collection.isSynced)
                Divider()
                if allowsEditing {
                    moveMenu(for: targets)
                } else if collectionStore.libraries.count > 1 {
                    // `.contextMenu` の中の `Menu` には `.disabled` が効かないので、押せない `Button` で描く
                    // (FileBrowserDisabledSubmenu の型コメント)。
                    FileBrowserDisabledSubmenu(title: String(localized: "Move to Collection Group", language: locale))
                }
                Divider()
                Button("Rename…") { renamingCollectionID = collection.id }
                    .disabled(!isSingle || !allowsEditing)
                if allowsEditing && state.isEditing {
                    Button("Delete…", role: .destructive) {
                        deletingCollectionIDs = targets.map(\.id)
                    }
                }
            }
    }

    /// コレクションの中へ入る。**検索を残すかはここで決める** ―― 中に一致する本があれば残して
    /// そのまま本を絞り込み、名前だけが一致した棚なら捨てて全冊を出す
    /// (ユーザー要望 2026-09-13。WelcomeLibraryState.searchTextのコメント参照)。
    private func open(_ collection: BookCollection) {
        let keepsSearch = searchQuery.map {
            collectionStore.containsItem(in: collection, matching: $0)
        } ?? false
        state.openCollection(collection.id, keepingSearch: keepsSearch)
    }

    /// この右クリックが相手にするコレクション(Finderと同じ規則)。
    ///
    /// **選んであるタイルを右クリックしたなら、選んだぶん全部。選択の外を右クリックしたなら、
    /// その1つだけ**(選択は変えない)。こうしておくと、ゴミ箱で消せるものと右クリックで消せる
    /// ものが食い違わない ―― 以前は右クリックの「削除」だけが常に1つきりで、3つ選んだ状態から
    /// 右クリックしても1つしか消えなかった。
    private func contextTargets(for collection: BookCollection) -> [BookCollection] {
        guard state.selectedCollectionIDs.count > 1,
              state.selectedCollectionIDs.contains(collection.id)
        else { return [collection] }
        return collections.filter { state.selectedCollectionIDs.contains($0.id) }
    }

    /// 選んだコレクションを別のライブラリへ移す(ユーザー要望 2026-09-09)。
    ///
    /// **まとめて動かせる操作**(ユーザー指摘 2026-09-09)。複数選んで右クリックしたら、選んだ
    /// ぶんが1回で移る ―― 棚をライブラリ間で整理するのに、1つずつ動かさせる理由が無い。
    ///
    /// ライブラリが1つしか無いときは項目ごと出さない ―― 行き先が存在しないメニューを開けても
    /// 意味が無い(「項目が空のcontextMenuは付けない」と同じ判断)。
    ///
    /// 移す先に同じ名前のコレクションがあるときは**選べないようにし、理由を名前に添える**。
    /// 押しても何も起きない項目にするより、なぜ選べないかがその場で分かるほうがよい
    /// (CollectionStore.canMove参照)。まとめて動かすときは**1つでも名前が衝突したらその
    /// 行き先ごと選べない** ―― 選んだうちのどれが動いてどれが残ったのかが読めない状態を作らない
    /// ため(CollectionStore.move(_ collections:to:)参照)。
    @ViewBuilder
    private func moveMenu(for targets: [BookCollection]) -> some View {
        let others = collectionStore.libraries.filter { $0.id != library.id }
        if !others.isEmpty {
            Menu("Move to Collection Group") {
                ForEach(others, id: \.id) { target in
                    let canMove = targets.allSatisfy { collectionStore.canMove($0, to: target) }
                    Button {
                        guard collectionStore.move(targets, to: target) else { return }
                        // 移したものは今見えていないので選択から外す(見えていないものをゴミ箱が消さないための決まり)。
                        // 選択の外のタイルを右クリックして移したときは、関係ない選択を残す(2026-10-04 の監査 H-13。以前は
                        // 選択を丸ごと捨てていた。ホーム ▸ 別のライブラリへ移動と共通の WelcomeLibraryState.collectionsMovedAway)。
                        state.collectionsMovedAway(Set(targets.map(\.id)))
                    } label: {
                        if canMove {
                            Text(target.displayName(language: locale))
                        } else {
                            Text("\(target.displayName(language: locale)) (name already used)")
                        }
                    }
                    .disabled(!canMove)
                }
            }
        }
    }

    /// このカバーで残す位置。本ごとの上書き(BookLayoutSettings)があればそれ、無ければ
    /// ライブラリの既定。`bookLayoutSettings`はbookIDの辞書引きなのでセル単位で呼んでよい
    /// (LayoutStore.settingsByBookID参照)。
    private func cropAnchor(for item: CollectionItem) -> CoverCropAnchor {
        layoutStore.bookLayoutSettings(forBookID: item.bookID)?.coverCropAnchor
            ?? library.coverCropAnchor
    }

    /// いまこの画面へのドロップが「登録」になるか(閲覧中は「開く」)。
    /// シークレットウインドウは編集モードに入れないので常にfalse。
    private var isRegisteringDrops: Bool { allowsEditing && state.isEditing }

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
            // ドロップの意味は編集モードで変わる(閲覧中は開く / 編集モード中は登録する。
            // WelcomeView.handleDrop参照)ので、**案内も一緒に変える**。編集モードに入っても
            // 「落とせば開けます」と出したままだったのは間違い(ユーザー指摘 2026-09-09)。
            Text(
                isRegisteringDrops
                    ? "Drop books or folders here to make a collection"
                    : "You can also open by dragging and dropping here"
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
            .panelOutlinedContent()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func beginCreatingCollection() {
        // 名前だけ先に決める(本はこの後の「本を追加」パネルで入れる)。1冊も入らなければ
        // コレクションの行は作られない(AddBooksPanelの型コメント参照)。
        state.pendingCreations.append(
            .init(defaultName: "", books: [], fromShelf: false, fromDrop: false)
        )
    }
}

/// 札をファイルの落とし先にする(編集モードのときだけ。CollectionGridView.tile)。受け口の中身は本を開く経路と同じ
/// `fileURLDropTarget`(URL の取り出しを 1 か所に保つ ―― BookFileDropTarget.swift)。
struct CollectionTileDropTarget: ViewModifier {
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
