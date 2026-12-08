import AppKit
import SwiftUI

/// コレクションの画面の左ペインの中身(2026-12-05、利用者の指示)。上にコレクショングループ(コード上は `BookLibrary`。
/// 2026-12-05 までの UI 名は「ライブラリ」)のボタンを縦に並べ、区切り線を挟んで、選んでいるグループのコレクションを
/// 名前だけの行で並べる。
///
/// ■ 何のためか
/// それまでコレクションの画面には左ペインが無く、別のコレクションへ移るには一度コレクションの一覧へ戻る必要があった。
/// 左に一覧を出しておけば、コレクションの中に居るまま隣のコレクションへ移れる。グループのボタンは、画面いちばん上の帯
/// (トップバー。同じ日に廃止)に横に並んでいたチップが移ってきたもの。
///
/// ■ グループのボタン
/// 幅は左ペインいっぱい。押すとそのグループへ移り、**選んでいるグループをもう一度押すとコレクションの一覧へ戻る**
/// (チップの頃からの決まり。`WelcomeLibraryState.showLibrary`)。右クリックで名前の変更・削除、掴んで並べ替え
/// (`CollectionGroupReorder`)。ボタンの右の歯車はそのグループの設定(`LibrarySettingsPopover`)。いちばん下に、グループを増やす「＋」。作成・改名・削除のシートと確認は、ほかの画面からも
/// (メニューバーの「ホーム」)出せるよう `CollectionGroupDialogs` が持ち、ここは頼むだけ(`WelcomeLibraryState.request`)。
/// グループが多いときは、この欄だけがペインの高さの 45% までで止まり、中でスクロールする(下の一覧を押し出さない)。
///
/// ■ コレクションの一覧
/// 文字だけ、1 コレクション = 1 行(利用者の指定。表紙は出さない)。並びは中央の一覧と同じ(`collectionSort`)で、
/// 検索では絞らない(中に入ると検索欄は本の検索になる)。行を押すとそのコレクションの中へ移る ―― 移動のための一覧なので、
/// 中央のグリッド(クリックで選ぶ・ダブルクリックで開く)と違い 1 回で開く。中を開いているコレクションの行は選択の地で示し、
/// 見えていなければ中央へ寄せる(一覧の決まり: 印の付いた行は、全部見えていなければ中央に。自分の行を押したときは動かさない)。
/// 行の上へ落とした本(中央から運んだ本も、外から運んだファイルも)は、そのコレクションへ足す(中央から運んだ本は、元からは
/// 外さない)。フォルダと同期しているコレクションの行は、足さずに理由を知らせる。行の無い所(見出し・余白)へ落とすと、
/// 新しいコレクションを作る。見出しの右端の「＋」もコレクションを作る。
///
/// ■ 輪郭(すりガラス面の決まりごと)
/// 選ばれていないボタン・行は地がほぼ無いので `.panelOutlinedContent()`、選択中は不透明な地なので `.panelOutlinedAccent(in:)`。
struct CollectionSidebar: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 表紙の抽出役は、落とされた本を足すときに渡すだけ(描くものには使わない)。**購読しない**(抽出のたびに publish するので、
    /// 購読すると、表紙を作っている間じゅう一覧の全部の行を組み直す。CLAUDE.md「unobservedStores」。3 回目のコードレビュー)。
    @Environment(\.unobservedStores) private var unobservedStores
    @EnvironmentObject private var preferences: AppPreferences
    @EnvironmentObject private var appState: AppState
    @Environment(\.locale) private var locale
    /// 選択中のボタン・行の色(ウインドウが後ろなら灰色。`SelectionEmphasis`)。
    @Environment(\.appearsActive) private var appearsActive
    /// 削除を取り消せるようにする積み場所(DataUndoStack。行の右クリックの「削除…」)。
    @Environment(\.dataUndoStack) private var dataUndo
    @ObservedObject var state: WelcomeLibraryState
    /// いま見ているグループ(未選択・消えたときは先頭へ読み替えた後の値)。
    let library: BookLibraryValue
    /// 編集操作を許すか(シークレットウインドウでは false)。
    let allowsEditing: Bool

    /// いまドラッグしているグループ。落とし先の印を、掴んだボタン自身には出さないために持つ。
    @State private var draggingLibraryID: UUID?
    /// ドラッグが乗っているグループ。
    @State private var dropTargetLibraryID: UUID?
    /// ファイルを運んでいる間、その下にあるコレクションの行。
    @State private var dropTargetCollectionID: UUID?
    /// ファイルを運んでいる間、コレクションの見出し・一覧の上に居るか(落とすと新しいコレクションを作る)。
    @State private var isCreationDropTargeted = false
    /// 設定のポップオーバーを出しているグループ(ボタンの右の歯車。メニューバーの「コレクショングループの設定…」からも)。
    @State private var settingsGroupID: UUID?
    /// マウスが乗っているグループの行(歯車はその行にだけ出す)。
    @State private var hoveredGroupID: UUID?
    /// 削除の確認を出しているコレクション(行の右クリックの「削除…」)。
    @State private var deletingCollectionID: UUID?
    /// 名前を変えるコレクション(行の右クリック)。
    @State private var renamingCollectionID: UUID?
    /// 右クリックの相手の枠。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    /// 一覧のスクロール位置(印の付いた行を見える位置へ寄せる)。
    @State private var scrollPosition = ScrollPosition()
    /// 一覧の実測(位置と見えている高さ)。**購読しない入れ物** ―― スクロールのたびに body を回さない。
    @State private var scrollMetrics = ScrollMetrics()
    /// グループの欄の位置と実測(選んでいるグループの行を見える位置へ寄せる ―― `revealSelectedGroup`)。
    @State private var groupScrollPosition = ScrollPosition()
    @State private var groupScrollMetrics = ScrollMetrics()
    /// 自分の行を押して開いた直後か(そのときは一覧を動かさない)。
    @State private var openedFromList = false
    /// 矢印キーで隣へ移った(寄せるのは最小限 ―― CLAUDE.md「矢印キーは最小限のスクロール」)。
    @State private var openedByArrowKey = false
    /// 一覧がキーの行き先か(↑↓ で隣のコレクションへ移る。2026-12-05)。行を押すと入り、中央の画面からは Tab で入る。
    @FocusState private var isListFocused: Bool

    private static let rowHeight: CGFloat = 26
    private static let listPadding: CGFloat = 6
    /// 見出しのすぐ下なので、一覧の上の余白は詰める。
    private static let listTopPadding: CGFloat = 2
    private static let groupSpacing: CGFloat = 4
    private static let groupPadding: CGFloat = 8
    /// 節の見出しの左右の余白(スマートライブラリの左ペインと同じ)。
    private static let headerPadding: CGFloat = 12
    /// ボタン・行の中の、文字の左右の余白(グループのボタンとコレクションの行で同じ)。
    private static let rowInset: CGFloat = 10

    private final class ScrollMetrics {
        var offset: CGFloat = 0
        var viewport: CGFloat = 0
        /// 離れたときの位置を戻し終えたグループ。**戻すまでは控えを書き換えない**(2026-12-05 のコードレビュー: 一覧は
        /// グループを替えても作り直されないので、替えた直後の位置 ―― 中身が縮んで 0 へ詰められた値 ―― を、替えた先の
        /// グループの控えとして上書きしていた。戻すのも最初の 1 回だけだった)。
        var restoredLibraryID: UUID?
    }

    private struct ScrollReading: Equatable {
        var offset: CGFloat
        var viewport: CGFloat
        /// 中身の高さ(グループを替えて中身だけが変わったときにも、実測の知らせが来るように)。
        var contentHeight: CGFloat
    }

    /// このグループのコレクション(中央の一覧と同じ並び。検索では絞らない)。
    private var collections: [BookCollectionValue] {
        collectionStore.collections(inLibraryID: library.id, sort: state.collectionSort, matching: nil)
    }

    /// 中を開いているコレクション(このグループにあるものだけ)。
    private var openedCollectionID: UUID? {
        guard let id = state.openedCollectionID,
              collectionStore.collection(withID: id)?.libraryID == library.id
        else { return nil }
        return id
    }

    var body: some View {
        let collections = collections
        GeometryReader { proxy in
            VStack(spacing: 0) {
                // 節の見出しはスマートライブラリの左ペインと同じ形(小さな灰色の文字。右端にその節の操作)。グループを増やす「＋」は
                // 見出しの右端(スマートコレクションの「＋」と同じ置き方。2026-12-05 のレビュー ―― それまではボタンの並びの
                // いちばん下に同じ形の行で置いていて、グループの 1 つに見えた)。
                Group {
                    SmartSidebarHeader(titleKey: "Collection Groups") { newGroupButton }
                        .padding(.leading, Self.headerPadding)
                        // 「＋」の中心を、下の行の歯車の中心と縦に揃える(2026-12-05、利用者の指摘。見出しの余白のままだと
                        // 数ポイント左へずれた)。歯車は行の右端(groupPadding)から rowHeight の幅。
                        .padding(.trailing, Self.groupPadding + Self.rowHeight / 2 - PanelIconButtonLabel.width / 2)
                        .padding(.top, 4)
                    groups
                        .frame(maxHeight: min(groupsContentHeight, max(120, proxy.size.height * 0.45)))
                }
                .dimsInInactiveWindow(unless: dropTargetLibraryID != nil)
                WelcomeSeparator(axis: .horizontal)
                collectionsSection(collections)
                    .dimsInInactiveWindow(unless: dropTargetCollectionID != nil || isCreationDropTargeted)
            }
        }
        // 名前を変えるシートは、相手を引ける間だけ出す(CollectionGridView と同じ。監査 H-3)。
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
                        collectionStore.hasCollectionNamed(name, inLibraryID: library.id, excludingID: collection.id)
                    },
                    onCommit: { name, _ in collectionStore.rename(collectionID: collection.id, to: name) }
                )
            }
        }
        .onChange(of: renamingCollectionID != nil && renamingCollection == nil) { _, isStale in
            if isStale { renamingCollectionID = nil }
        }
        // 行の右クリックの「削除…」の確認(文言は中央の札の「削除…」と同じ。CollectionGridView)。
        .alert(
            "Delete the collection “\(deletingCollection?.name ?? "")”?",
            isPresented: Binding(
                get: { deletingCollection != nil },
                set: { if !$0 { deletingCollectionID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { deletingCollectionID = nil }
            Button("Delete", role: .destructive) {
                // 確認を出している間に別のウインドウが消している・移していることがあるので、引き直す。
                if let target = deletingCollection {
                    // 中を開いているコレクションなら、先に一覧へ戻す(消した行を中央の画面が描き直しで読まないように)。
                    if state.openedCollectionID == target.id { state.openedCollectionID = nil }
                    DataUndoStack.deleteCollections(collectionIDs: [target.id], in: collectionStore, recordingOn: dataUndo)
                }
                deletingCollectionID = nil
            }
        } message: {
            Text("Book files aren’t deleted.")
        }
        .onChange(of: deletingCollectionID != nil && deletingCollection == nil) { _, isStale in
            if isStale { deletingCollectionID = nil }
        }
        // メニューバーの「ホーム」▸「コレクショングループの設定…」(コレクションの一覧を出している間だけ有効な項目。中に居る間の
        // 「コレクションの設定…」は CollectionDetailView が受ける)。見ているグループの歯車を押したのと同じ。
        .onChange(of: state.menuRequest) { _, _ in
            guard state.openedCollectionID == nil,
                  state.takeMenuRequest(where: { $0 == .showSettings }) != nil
            else { return }
            if allowsEditing { settingsGroupID = library.id } else { UserFeedback.beep() }
        }
    }

    /// 「コレクション」の節: 見出し(右端に「＋」)と一覧。節の全体が、新しいコレクションを作るドロップの受け口。
    /// (body の GeometryReader の閉包の中に書くと、受け口の閉包の弱い捕まえ方が外側の暗黙の強い捕まえ方と食い違う ――
    /// #ImplicitStrongCapture。メソッドに出してある。)
    private func collectionsSection(_ collections: [BookCollectionValue]) -> some View {
        // コレクションを作る「＋」も、見出しの右端(2026-12-05、利用者の指摘: グループの「＋」が左ペインなのに、コレクションの
        // 「＋」が中央の操作列にあるのは不統一)。見出しと一覧は、落とした本から新しいコレクションを作る受け口でもある。
        VStack(spacing: 0) {
            SmartSidebarHeader(titleKey: "Collections") { newCollectionButton }
                .padding(.leading, Self.headerPadding)
                .padding(.trailing, Self.groupPadding + Self.rowHeight / 2 - PanelIconButtonLabel.width / 2)
                .padding(.top, 4)
            collectionList(collections)
        }
        // 行の無い所(見出し・一覧の余白・「すべてのコレクション」)へ落とした本・フォルダから、新しいコレクションを作る
        // (名前を訊く。ばらの本はまとめて 1 つ、棚のフォルダはフォルダごとに 1 つ ―― WelcomeDropHandling.createCollections)。
        // 行の上は行の受け口が先に受ける(そのコレクションへ足す)。2026-12-05 までは、編集モードの間に中央へ落とした。
        .modifier(CollectionTileDropTarget(
            isEnabled: allowsEditing,
            isTargeted: $isCreationDropTargeted,
            refusesDrop: { false },
            receive: { [weak appState, weak state, collectionStore, preferences] urls, isFromHome in
                guard let state else { return }
                WelcomeDropHandling.createCollections(
                    fromDropped: urls, allowsEditing: true, state: state,
                    collectionStore: collectionStore, preferences: preferences,
                    notify: { appState?.postViewerNotice($0) }, isFromHome: isFromHome, waitHost: appState
                )
            }
        ))
        // 落とし先の印(行の上に居る間は、行の枠だけを出す)。
        .overlay {
            if isCreationDropTargeted, dropTargetCollectionID == nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .panelOutlinedAccent(in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(3)
                    .allowsHitTesting(false)
            }
        }
    }

    private var renamingCollection: BookCollectionValue? {
        guard let collection = renamingCollectionID.flatMap({ collectionStore.collection(withID: $0) }),
              collection.libraryID == library.id
        else { return nil }
        return collection
    }

    // MARK: - コレクショングループ

    /// グループの欄の中身の高さ(ボタンの並び)。上限より低ければこの高さ、超えたら欄の中でスクロール。
    private var groupsContentHeight: CGFloat {
        let count = CGFloat(max(collectionStore.libraries.count, 1))
        return count * Self.rowHeight + (count - 1) * Self.groupSpacing + Self.groupTopPadding + Self.groupPadding
    }

    /// 見出しのすぐ下なので、上の余白は詰める。
    private static let groupTopPadding: CGFloat = 2

    private var groups: some View {
        ScrollView {
            VStack(spacing: Self.groupSpacing) {
                ForEach(collectionStore.libraries, id: \.id) { group in
                    groupRow(for: group)
                }
            }
            .padding(.horizontal, Self.groupPadding)
            .padding(.top, Self.groupTopPadding)
            .padding(.bottom, Self.groupPadding)
        }
        .scrollIndicators(.automatic)
        // 選んでいるグループの行が見えていなければ、真ん中へ寄せる(CLAUDE.md「目印の行は見えていなければ真ん中へ」。2026-12-07、
        // 同定の外の点検表の G2 ―― 以前はグループが欄に収まらないとき、本を開いて戻る・メニューから見えないグループを選ぶと、
        // 選んでいる行が見えないままだった)。最初に高さが測れたときと、グループが替わったときに寄せる。
        .scrollPosition($groupScrollPosition)
        .onScrollGeometryChange(for: ScrollReading.self) { geometry in
            ScrollReading(
                offset: geometry.contentOffset.y, viewport: geometry.containerSize.height,
                contentHeight: geometry.contentSize.height)
        } action: { old, new in
            groupScrollMetrics.offset = new.offset
            groupScrollMetrics.viewport = new.viewport
            if old.viewport == 0, new.viewport > 0 { revealSelectedGroup() }
        }
        .onChange(of: library.id) { _, _ in revealSelectedGroup() }
    }

    /// 選んでいるグループの行が全部見えていなければ、真ん中へ寄せる。
    private func revealSelectedGroup() {
        let libraries = collectionStore.libraries
        guard let index = libraries.firstIndex(where: { $0.id == library.id }), groupScrollMetrics.viewport > 0 else { return }
        let top = Self.groupTopPadding + CGFloat(index) * (Self.rowHeight + Self.groupSpacing)
        let visible = groupScrollMetrics.offset...(groupScrollMetrics.offset + groupScrollMetrics.viewport)
        guard top < visible.lowerBound || top + Self.rowHeight > visible.upperBound else { return }
        let target = top + Self.rowHeight / 2 - groupScrollMetrics.viewport / 2
        groupScrollPosition.scrollTo(y: min(max(0, target), max(0, groupsContentHeight - groupScrollMetrics.viewport)))
    }

    /// グループ 1 行: 選ぶボタンと、その右の設定の歯車。
    private func groupRow(for group: BookLibraryValue) -> some View {
        // 歯車は、マウスが乗っている行と、設定を出している行にだけ見せる(2026-12-05 のレビュー ―― 全部の行に出すとうるさい。
        // Mac の定石。選んでいるグループの行に出しっぱなしにするのも、うるさいので止めた ―― 利用者の指摘)。
        // 同じ設定は右クリックの「コレクショングループの設定…」からも出せる。
        //
        // **歯車はボタンの中の右端に重ねる**(同日、利用者の指摘)。ボタンの右隣に並べていた間は、歯車のぶんグループのボタンが
        // 下のコレクションの行より狭く、幅の違いが目に付いた。重ねれば、ボタンと行の左右の端が揃う。名前の右には、歯車の
        // ぶんの余白をいつも空けてある(groupButton)ので、出し入れで名前の切れ方は変わらない。
        let showsGear = hoveredGroupID == group.id || settingsGroupID == group.id
        return ZStack(alignment: .trailing) {
            groupButton(for: group)
            groupSettingsButton(for: group, isOnSelection: group.id == library.id)
                .opacity(showsGear ? 1 : 0)
                .accessibilityHidden(!showsGear)
                // 見えていない歯車・押せない歯車(シークレットウインドウ)はクリックを取らない(透明でもクリックは受ける ――
                // 下のグループのボタンの右端が押せなくなる)。
                .allowsHitTesting(showsGear && allowsEditing)
        }
        .onHover { isInside in
            if isInside {
                hoveredGroupID = group.id
            } else if hoveredGroupID == group.id {
                hoveredGroupID = nil
            }
        }
    }

    /// そのグループの設定(カバーの見せ方、先頭・末尾に固定するコレクション。`LibrarySettingsPopover`)。2026-12-05 までは
    /// 中央の操作列の右の歯車で、見ているグループの設定だけを出していた(利用者の指示で、グループのボタンの右へ移した)。
    /// **編集モードは条件にしない**(閲覧しているだけのときにも触れてよい)。書き込みなので、シークレットウインドウでは淡色。
    /// - Parameter isOnSelection: 選んでいるグループのボタン(不透明な選択の地)の上か。文字と同じ色にし、輪郭は掛けない。
    private func groupSettingsButton(for group: BookLibraryValue, isOnSelection: Bool) -> some View {
        Button {
            settingsGroupID = group.id
        } label: {
            Image(systemName: "gearshape")
                // 地の薄いボタンの上では輪郭を掛ける(すりガラス面の決まりごと)。選択の地の上では掛けない(グループの名前と同じ)。
                .panelOutlinedContent(isEnabled: !isOnSelection)
                .foregroundStyle(isOnSelection ? SelectionEmphasis.foreground(isActive: appearsActive) : Color.primary)
                .frame(width: Self.rowHeight, height: Self.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!allowsEditing)
        .help("Collection Group Settings")
        .accessibilityLabel(Text("Collection Group Settings"))
        .popover(
            isPresented: Binding(
                get: { settingsGroupID == group.id },
                set: { if !$0, settingsGroupID == group.id { settingsGroupID = nil } }
            ),
            arrowEdge: .trailing
        ) {
            LibrarySettingsPopover(library: group)
        }
    }

    @ViewBuilder
    private func groupButton(for group: BookLibraryValue) -> some View {
        let isSelected = group.id == library.id
        // コレクションの中に居る間も、選んでいるグループの色は変えない(2026-12-05、利用者の判断)。レビューで一度、中に居る間は
        // 灰色の選択に落とした(現在地はコレクションの行、という読み)が、選んでいる事実は変わらないのに色が変わるほうが
        // 違和感があった。
        let isEmphasized = appearsActive
        let name = group.displayName(language: locale)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button {
            // 選んでいるグループをもう一度押したら、そのグループのコレクションの一覧へ戻る(型コメント)。
            state.showLibrary(group.id, currentLibraryID: library.id)
        } label: {
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 選択中は不透明な地があるので輪郭は掛けない(SidePanelModeSwitcher と同じ判断)。
                .panelOutlinedContent(isEnabled: !isSelected)
                .padding(.leading, Self.rowInset)
                // 右は、中に重ねる歯車のぶんを空ける(groupRow)。
                .padding(.trailing, Self.rowHeight)
                .frame(height: Self.rowHeight)
                .background(shape.fill(isSelected ? SelectionEmphasis.fill(isActive: isEmphasized) : Color.primary.opacity(0.07)))
                .panelOutlinedAccent(in: shape, isEnabled: isSelected)
                .foregroundStyle(isSelected ? SelectionEmphasis.foreground(isActive: isEmphasized) : Color.primary)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        // 収まらない名前は中略して出し、全体はツールチップで読める。
        .help(name)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .opacity(draggingLibraryID == group.id ? 0.35 : 1)
        // 落とし先の印。ボタンを丸ごと縁取る(ドラッグ中は指の下にドラッグの絵が乗るので、挿入線だと隠れる。実測)。
        // 掴んだボタン自身には出さない(そこへ落としても何も起きないため)。
        .overlay {
            if dropTargetLibraryID == group.id, draggingLibraryID != group.id {
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
                    // 面をアクセント色で塗られると縁が地に溶けるので輪郭を掛ける(すりガラス面の決まりごと)。
                    .panelOutlinedAccent(in: shape)
            }
        }
        .modifier(
            CollectionGroupReorder(
                isEnabled: allowsEditing,
                group: group,
                title: name,
                draggingID: $draggingLibraryID,
                dropTargetID: $dropTargetLibraryID,
                onDrop: { droppedID in move(groupWithID: droppedID, onto: group) }
            )
        )
        // 右クリックはいつでも付け、書き込む項目は**消さずに淡色**にする(2026-10-04 の監査 X-4・決定 8)。
        .contextMenu {
            Button("Collection Group Settings…") { settingsGroupID = group.id }
                .disabled(!allowsEditing)
            Divider()
            Button("Rename…") { state.request(.renameLibrary(group.id)) }
                .disabled(!allowsEditing)
            // 最後の 1 つは消させない ―― グループが無くなるとコレクションを置く先が無くなる(CollectionStore.delete(_ library:))。
            Button("Delete…", role: .destructive) { state.request(.deleteLibrary(group.id)) }
                .disabled(!allowsEditing || collectionStore.libraries.count <= 1)
        }
    }

    /// グループを増やす「＋」。節の見出しの右端に置く(スマートライブラリの「新規スマートコレクション」と同じ形)。
    private var newGroupButton: some View {
        Button {
            state.request(.createLibrary)
        } label: {
            Image(systemName: "plus").panelIconButtonLabel()
        }
        .buttonStyle(.borderless)
        .disabled(!allowsEditing)
        .help("New Collection Group")
        .accessibilityLabel(Text("New Collection Group"))
    }

    /// コレクションを作る「＋」(「コレクション」の見出しの右端)。名前だけ先に決め、本はこの後の「本を追加」パネルで入れる
    /// (1 冊も入らなければコレクションの行は作られない ―― AddBooksPanel の型コメント)。2026-12-05 までは中央の操作列にあった。
    private var newCollectionButton: some View {
        Button {
            state.pendingCreations.append(.init(defaultName: "", books: [], fromShelf: false, fromDrop: false))
        } label: {
            Image(systemName: "plus").panelIconButtonLabel()
        }
        .buttonStyle(.borderless)
        .disabled(!allowsEditing)
        .help("New Collection")
        .accessibilityLabel(Text("New Collection"))
    }

    /// 落としたグループを、落とし先のグループが居た位置へ入れる。番号の振り直しだけを CollectionStore へ渡す。
    private func move(groupWithID draggedID: UUID, onto target: BookLibraryValue) -> Bool {
        guard draggedID != target.id else { return false }
        var ids = collectionStore.libraries.map(\.id)
        guard let from = ids.firstIndex(of: draggedID),
              let to = ids.firstIndex(of: target.id)
        else { return false }
        ids.remove(at: from)
        ids.insert(draggedID, at: to)
        collectionStore.reorderLibraries(ids)
        return true
    }

    // MARK: - コレクションの一覧

    private func collectionList(_ collections: [BookCollectionValue]) -> some View {
        let ids = collections.map(\.id)
        return ScrollView {
            // 文字だけの行なので Lazy にしない(行の位置を数えられる。LazyVStack では scrollTo の位置がずれる)。
            VStack(spacing: 0) {
                allCollectionsRow(count: collections.count)
                ForEach(collections, id: \.id) { collection in
                    row(for: collection)
                }
            }
            .padding(.top, Self.listTopPadding)
            .padding(.bottom, Self.listPadding)
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: ScrollReading.self) { geometry in
            ScrollReading(
                offset: geometry.contentOffset.y, viewport: geometry.containerSize.height,
                contentHeight: geometry.contentSize.height)
        } action: { _, new in
            scrollMetrics.offset = new.offset
            scrollMetrics.viewport = new.viewport
            guard new.viewport > 0 else { return }
            if scrollMetrics.restoredLibraryID != library.id {
                // 高さが測れた最初の機会に、このグループの離れたときの位置へ戻す(本を開いている間・ほかの画面を出している間、
                // ホームの一覧は捨てられる。HomeScrollMemory)。
                restoreScroll(in: ids)
            } else {
                state.scrollMemory.save(
                    CGPoint(x: 0, y: new.offset), for: WelcomeLibraryState.scrollKey(sidebarOfLibrary: library.id))
            }
        }
        // グループを替えたら、替えた先のグループの位置へ戻す(一覧は作り直されないので、自分で戻す)。
        .onChange(of: library.id) { _, _ in
            if scrollMetrics.viewport > 0 { restoreScroll(in: ids) }
        }
        // キーは動かない外枠で受ける(行に焦点を持たせない。中央のグリッドと同じ)。焦点の枠は描かない(選択の地がある)。
        .focusable()
        .focusEffectDisabled()
        .focused($isListFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKey(press, ids: ids)
        }
        .onChange(of: isListFocused, initial: true) { _, focused in
            state.isCollectionSidebarFocused = focused
        }
        .onDisappear { state.isCollectionSidebarFocused = false }
        // 中央の画面で Tab を押した(焦点をこちらへ)。
        .onChange(of: state.collectionSidebarFocusSerial) { _, _ in isListFocused = true }
        // 開いているコレクションが替わった(中央の一覧から開いた・グループを移った)・並びが変わったら寄せ直す。
        .onChange(of: openedCollectionID) { _, _ in
            if openedFromList {
                openedFromList = false
            } else {
                revealOpened(in: ids, minimally: openedByArrowKey)
            }
            openedByArrowKey = false
        }
        .onChange(of: ids) { _, newIDs in revealOpened(in: newIDs) }
    }

    /// いまのグループの、離れたときの位置へ戻す(無ければ先頭)。そのうえで、開いているコレクションの行が見えていなければ
    /// 見える位置へ。戻したグループを覚え、以後のスクロールはそのグループの控えへ書く(ScrollMetrics.restoredLibraryID)。
    private func restoreScroll(in ids: [UUID]) {
        scrollMetrics.restoredLibraryID = library.id
        let saved = state.scrollMemory.peek(for: WelcomeLibraryState.scrollKey(sidebarOfLibrary: library.id))?.y ?? 0
        scrollMetrics.offset = saved
        scrollPosition.scrollTo(y: saved)
        revealOpened(in: ids)
    }

    /// 一覧のキー(2026-12-05)。↑↓ で隣の行へ移り、その場で開く(移動のための一覧なので、選ぶ = 開く。行は上から
    /// 「すべてのコレクション」、コレクション…)。Home / End は端へ。→ / Return は中央の画面へ焦点を渡す。コレクションの中では
    /// Esc / ⌘↑ で一覧へ戻る。ほかは受けない ―― **Tab は
    /// 受けず、標準のキーの巡回へ渡す**(9 回目のコードレビュー: ここでも Tab を取って中央へ返すと、Tab が 2 つの一覧の間を
    /// 往復するだけで、検索欄やインスペクタの欄へキーで行けなくなる。中央の画面の Tab はここへ来る)。
    private func handleKey(_ press: KeyPress, ids: [UUID]) -> KeyPress.Result {
        // コレクションの中に居る間の Esc・⌘↑ は一覧へ戻る(中央の画面と同じ。行を押して入ると焦点はここに在るので、ここでも
        // 受けないと「⌘↑ / Esc で出る」が左から入ったときだけ効かない ―― 10 回目のコードレビュー)。
        if openedCollectionID != nil,
           (press.key == .escape && press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]))
            || (press.key == .upArrow && press.modifiers.intersection([.command, .option, .control, .shift]) == .command) {
            state.leaveCollection()
            return .handled
        }
        guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
        // いまの行(0 = 「すべてのコレクション」)。
        let current = openedCollectionID.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let target: Int
        switch press.key {
        case .upArrow: target = current - 1
        case .downArrow: target = current + 1
        case .home: target = 0
        case .end: target = ids.count
        // → と Return は中央の画面へ焦点を渡す(渡した先で Return・頭文字・矢印が効く)。
        case .rightArrow, .return:
            state.requestCollectionContentFocus()
            return .handled
        default:
            return .ignored
        }
        let row = min(max(target, 0), ids.count)
        guard row != current else { return .handled }
        if row == 0 {
            state.leaveCollection()
        } else {
            // 見える位置へ寄せる(行を押したときと違い、端の外へ出うる)。矢印キーなので最小限に。
            openedFromList = false
            openedByArrowKey = true
            state.openCollection(ids[row - 1], keepingSearch: false)
        }
        return .handled
    }

    /// 開いているコレクションの行が全部見えていなければ、見える位置へ寄せる。
    /// - Parameter minimally: 端に揃えるだけ(矢印キー)。false なら中央へ寄せる(現れた・中身が替わった)。
    private func revealOpened(in ids: [UUID], minimally: Bool = false) {
        guard let opened = openedCollectionID, let index = ids.firstIndex(of: opened), scrollMetrics.viewport > 0
        else { return }
        // 先頭に「すべてのコレクション」の行が 1 つある。
        let top = Self.listTopPadding + CGFloat(index + 1) * Self.rowHeight
        let visible = scrollMetrics.offset...(scrollMetrics.offset + scrollMetrics.viewport)
        guard top < visible.lowerBound || top + Self.rowHeight > visible.upperBound else { return }
        let contentHeight = Self.listTopPadding + Self.listPadding + CGFloat(ids.count + 1) * Self.rowHeight
        let target = minimally
            ? (top < visible.lowerBound ? top : top + Self.rowHeight - scrollMetrics.viewport)
            : top + Self.rowHeight / 2 - scrollMetrics.viewport / 2
        scrollPosition.scrollTo(y: min(max(0, target), max(0, contentHeight - scrollMetrics.viewport)))
    }

    @ViewBuilder
    private func row(for collection: BookCollectionValue) -> some View {
        let isOpened = collection.id == openedCollectionID
        let isTarget = dropTargetCollectionID == collection.id
            || contextHighlight.highlightedRowID == collection.id.uuidString
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        // 決めてほしいことがあるコレクション(同期フォルダが見つからない・フォルダから無くなった本がある)には印を付ける
        // (中の上部の 1 行と同じ判定。docs/14「同期」)。
        let needsAttention = collectionStore.needsSyncAttention(collectionID: collection.id)
        listRowButton(
            title: collection.name, count: collectionStore.itemCount(inCollectionID: collection.id), isSelected: isOpened,
            needsAttention: needsAttention
        ) {
            open(collection)
        }
        // 途中で切れる名前は、重ねると全文が読める(CLAUDE.md「切れうる名前はホバーで全文」)。
        .help(collection.name)
        .accessibilityLabel(Text(verbatim: collection.name))
        .accessibilityAddTraits(isOpened ? .isSelected : [])
        // 右クリックの相手・ファイルを落とす先の枠(どちらも「これが相手」の印。落とし先の強調はアクセント色のまま)。
        .overlay {
            if isTarget {
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
                    .panelOutlinedAccent(in: shape)
                    .padding(.horizontal, Self.groupPadding)
            }
        }
        .contextMenuHover(id: collection.id.uuidString, in: contextHighlight)
        // 行の上に落とした本を、そのコレクションへ足す(2026-12-05。中央から運んできた本も、外 ―― Finder など ―― から運んできた
        // ファイルも。編集モードは無い: 落とした場所が左ペインの行なら「足す」、中央なら「開く」)。中央から運んだ本は足すだけで、
        // 元のコレクションからは外さない(ミュージックのプレイリストと同じ)。
        // フォルダと同期しているコレクションの行は、落とされても足さずに理由を知らせる(WelcomeDropHandling.add)。
        .modifier(CollectionTileDropTarget(
            isEnabled: allowsEditing,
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
            refusesDrop: { false },
            receive: { [weak appState, collectionStore, unobservedStores, preferences] urls, isFromHome in
                let coverExtractor = UnobservedStores.required(unobservedStores.coverExtractor)
                // 中央から運んできた本(どれも登録済み)は、登録のブックマークを引き継いで足す(ファイルには触らない)。
                // **ホームから始まったドラッグのときだけ**(10 回目のコードレビュー): Finder から落としたファイルは、パスが
                // 登録済みでも落とされたファイルそのものから作り直す ―― 同じ名前の別のファイルに置き換わっていると、古い行の
                // ブックマークと同一性は前の実体(ゴミ箱の中)を指している。
                if isFromHome, WelcomeDropHandling.addKnownBooks(
                    urls, toCollection: collection.id, collectionStore: collectionStore, coverExtractor: coverExtractor,
                    locale: preferences.effectiveLocale, notify: { appState?.postViewerNotice($0) }
                ) { return }
                WelcomeDropHandling.addDropped(
                    urls, toCollection: collection.id, collectionStore: collectionStore,
                    coverExtractor: coverExtractor, preferences: preferences,
                    notify: { appState?.postViewerNotice($0) }, waitHost: appState
                )
            }
        ))
        // **中央の札と同じメニュー**(2026-12-05 のレビュー。ファイルブラウザの「ツリーの行は、右ペインのそのフォルダと同じメニュー」と
        // 同じ決まり ―― CollectionGridView.tile)。相手はこの行の 1 つだけ(左の一覧は選択を持たない)。書き込む項目は消さずに
        // 淡色(シークレットウインドウ)。
        .contextMenu {
            Button("Open") { open(collection) }
            Divider()
            Button("Add Books…") {
                state.addingBooks = .init(
                    collectionID: collection.id, name: collection.name, libraryID: library.id
                )
            }
            // フォルダと同期しているコレクションには手で足せない(BookCollection.isSynced)。
            .disabled(!allowsEditing || collection.isSynced)
            Divider()
            if allowsEditing {
                moveMenu(for: collection)
            } else if collectionStore.libraries.count > 1 {
                // `.contextMenu` の中の `Menu` には `.disabled` が効かないので、押せない `Button` で描く
                // (FileBrowserDisabledSubmenu の型コメント)。
                FileBrowserDisabledSubmenu(title: String(localized: "Move to Collection Group", language: locale))
            }
            Divider()
            Button("Rename…") { renamingCollectionID = collection.id }
                .disabled(!allowsEditing)
            Button("Delete…", role: .destructive) { deletingCollectionID = collection.id }
                .disabled(!allowsEditing)
        }
    }

    /// 一覧の先頭の「すべてのコレクション」(2026-12-05 のレビュー)。コレクションの一覧(中央のタイル)を見ている間はこの行が
    /// 選択の地で、コレクションの中に居る間に押すと一覧へ戻る。スマートライブラリの「すべての本」と同じ役 ―― それまでは
    /// 「いま一覧に居る」ことが左ペインから読めず、戻る手段も「選んでいるグループをもう一度押す」という見えない操作だけだった
    /// (そちらも残してある)。右の数はコレクションの数。
    private func allCollectionsRow(count: Int) -> some View {
        let title = String(localized: "All Collections", language: locale)
        return listRowButton(title: title, count: count, isSelected: openedCollectionID == nil) {
            takeListFocus()
            // 出てきたコレクションを中央の一覧で選んだ状態にする(見出しの ‹ と同じ。WelcomeLibraryState.leaveCollection)。
            state.leaveCollection()
        }
        .help(title)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(openedCollectionID == nil ? .isSelected : [])
    }

    /// 一覧の 1 行(名前と右端の数。選択中は選択の地)。数の文字はスマートライブラリの左ペインの行と同じ大きさ。
    private func listRowButton(
        title: String, count: Int, isSelected: Bool, needsAttention: Bool = false, action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if needsAttention {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help(String(localized: "This synced collection needs your attention.", language: locale))
                }
                Text(verbatim: "\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(SelectionEmphasis.foreground(isActive: appearsActive)) : AnyShapeStyle(.secondary))
            }
            .panelOutlinedContent(isEnabled: !isSelected)
            .padding(.horizontal, Self.rowInset)
            .frame(height: Self.rowHeight)
            .background(shape.fill(isSelected ? SelectionEmphasis.fill(isActive: appearsActive) : Color.clear))
            .panelOutlinedAccent(in: shape, isEnabled: isSelected)
            .foregroundStyle(isSelected ? SelectionEmphasis.foreground(isActive: appearsActive) : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // グループのボタンと左右の端を揃える(2026-12-05、利用者の指摘。幅・角の丸み・中の文字の位置も同じ)。
        .padding(.horizontal, Self.groupPadding)
    }

    /// 別のコレクショングループへ移す(中央の札の右クリックと同じ。CollectionGridView.moveMenu)。グループが 1 つなら項目ごと
    /// 出さない。移す先に同じ名前のコレクションがあるグループは選べないようにし、理由を名前に添える(CollectionStore.canMove)。
    @ViewBuilder
    private func moveMenu(for collection: BookCollectionValue) -> some View {
        let others = collectionStore.libraries.filter { $0.id != library.id }
        if !others.isEmpty {
            Menu("Move to Collection Group") {
                ForEach(others, id: \.id) { target in
                    let canMove = collectionStore.canMove(collectionID: collection.id, toLibraryID: target.id)
                    Button {
                        guard collectionStore.move(collectionID: collection.id, toLibraryID: target.id) else { return }
                        // 移したものは今見えていないので選択から外し、開いていたなら一覧へ戻る(WelcomeLibraryState.collectionsMovedAway)。
                        state.collectionsMovedAway([collection.id])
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

    /// 削除の確認の相手。このグループにあるものだけ(確認の間に別のウインドウが消した・移したら nil ―― 確認を下ろす)。
    private var deletingCollection: BookCollectionValue? {
        guard let collection = deletingCollectionID.flatMap({ collectionStore.collection(withID: $0) }),
              collection.libraryID == library.id
        else { return nil }
        return collection
    }

    /// 一覧をキーの行き先にする。**状態の印も同じ場で立てる**(2 回目のコードレビュー): 印は `isListFocused` の変化を受けて
    /// 立てているが、行を押すとコレクションを開く処理も同じ更新で走り、開いた先の画面が印の立つ前に焦点を取りうる。
    private func takeListFocus() {
        state.isCollectionSidebarFocused = true
        isListFocused = true
        // 焦点が実際には移らなかったとき(印だけが立ったまま残ると、中央の画面がいつまでも焦点を取らない)は、印を下ろす。
        DispatchQueue.main.async { [state] in
            if !isListFocused { state.isCollectionSidebarFocused = false }
        }
    }

    /// 行を押した: そのコレクションの中へ。開いているコレクションの行なら何もしない。
    /// 検索は捨てる(前のコレクション・一覧向けの絞り込みを、移った先へ持ち越さない)。
    private func open(_ collection: BookCollectionValue) {
        // 押した一覧をキーの行き先にする(続けて ↑↓ で隣へ移れる)。
        takeListFocus()
        guard collection.id != openedCollectionID else { return }
        openedFromList = true
        state.openCollection(collection.id, keepingSearch: false)
    }
}

/// コレクショングループの作成・名前の変更のシートと、削除の確認(2026-12-05。トップバーが持っていたものを移した)。
///
/// **`WelcomeView` の背景に 1 つ置く**(大きさの無いビュー)。左ペイン(`CollectionSidebar`)に持たせないのは、メニューバーの
/// 「ホーム」▸「新しいコレクショングループ…」などが、ファイルブラウザ・スマートライブラリを出している間にも届くから ――
/// 左ペインはコレクションの画面にしか無いので、そこに置くとメニューを押しても黙って何も起きない。左ペインのボタン・右クリックも
/// メニューと同じ口(`WelcomeLibraryState.request`)で頼む。`WelcomeView` 自身に付けないのは、同じビューに `.sheet` を
/// 2 つ付けると後から付けたほうだけが効くため(あちらにはコレクションの名前を訊くシートが付いている)。
struct CollectionGroupDialogs: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 削除を取り消せるようにする積み場所(DataUndoStack。2026-09-27、監査 34)。
    @Environment(\.dataUndoStack) private var dataUndo
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState
    /// 編集操作を許すか(シークレットウインドウでは false)。編集モードは条件にしない(グループの操作は、クリックの意味も
    /// まとめての選択も要らない。2026-09-09 のユーザー指摘)。
    let allowsEditing: Bool

    /// 出しているシート。**2 つの `.sheet` を同じビューに付けない**ため、作成と名前の変更を 1 つの状態にまとめている。
    @State private var sheet: Sheet?
    @State private var deletingID: UUID?

    private enum Sheet {
        case create
        case rename(UUID)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            // 名前を変えるシートは、相手のグループを引ける間だけ出す(監査 H-3)。引けなくなったら種類も捨てる。
            .sheet(
                isPresented: Binding(
                    get: { isSheetResolvable },
                    set: { if !$0 { sheet = nil } }
                )
            ) {
                sheetContent
            }
            .onChange(of: sheet != nil && !isSheetResolvable) { _, isStale in
                if isStale { sheet = nil }
            }
            // コレクションの機能を OFF にしたら、出したシートと削除の確認も下ろす(2026-10-04 の監査 X-3)。
            .onChange(of: state.isLibraryFeatureEnabled) { _, isEnabled in
                guard !isEnabled else { return }
                sheet = nil
                deletingID = nil
            }
            .alert(
                "Delete the collection group “\(deletingID.flatMap { collectionStore.library(withID: $0)?.displayName(language: locale) } ?? "")”?",
                isPresented: Binding(
                    get: { deletingID != nil && state.isLibraryFeatureEnabled },
                    set: { if !$0 { deletingID = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) { deletingID = nil }
                Button("Delete", role: .destructive) {
                    // 押した時点でも確かめる(X-3。アラートが下りる前の一瞬に OFF になった場合)。
                    if state.isLibraryFeatureEnabled,
                       let group = deletingID.flatMap({ collectionStore.library(withID: $0) }) {
                        DataUndoStack.deleteLibrary(libraryID: group.id, in: collectionStore, recordingOn: dataUndo)
                    }
                    deletingID = nil
                }
            } message: {
                Text("Its collections are deleted too. Book files aren’t deleted.")
            }
            // メニューバーの「ホーム」メニュー・左ペインのボタンと右クリックから(WelcomeLibraryState.menuRequest)。
            .onChange(of: state.menuRequest) { _, _ in
                guard let kind = state.takeMenuRequest(where: {
                    switch $0 {
                    case .createLibrary, .renameLibrary, .deleteLibrary: true
                    default: false
                    }
                }) else { return }
                // 頼まれたのに出せないときは鳴らす(押したのに黙って何もしない、にしない)。
                guard allowsEditing, state.isLibraryFeatureEnabled else {
                    UserFeedback.beep()
                    return
                }
                // グループが見える画面へ移ってから出す(11 回目のコードレビュー): トップバーを無くしてから、グループが見えるのは
                // コレクションの画面だけ。ファイルブラウザ・スマートライブラリのまま作る・名前を変える・削除すると、画面の何も
                // 変わらず、相手も見えない。
                // **移るのは、頼みを引き受けると決まってから**(14 回目のコードレビュー: 断る場合にも先に画面を移し、モードを保存して
                // から鳴らしていた)。
                switch kind {
                case .createLibrary:
                    state.selectMode(.shelf)
                    sheet = .create
                case .renameLibrary(let id):
                    guard collectionStore.library(withID: id) != nil else {
                        UserFeedback.beep()
                        return
                    }
                    state.selectMode(.shelf)
                    sheet = .rename(id)
                case .deleteLibrary(let id):
                    // 最後の 1 つは消させない(右クリック・メニューも淡色にしてある)。
                    guard collectionStore.libraries.count > 1, collectionStore.library(withID: id) != nil else {
                        UserFeedback.beep()
                        return
                    }
                    state.selectMode(.shelf)
                    deletingID = id
                default:
                    break
                }
            }
    }

    /// 出しているシートの相手を引けるか(作成は相手が無いので常に引ける)。機能が OFF なら出さない(X-3)。
    private var isSheetResolvable: Bool {
        guard state.isLibraryFeatureEnabled else { return false }
        return switch sheet {
        case .create: true
        case .rename(let id): collectionStore.library(withID: id) != nil
        case nil: false
        }
    }

    @ViewBuilder
    private var sheetContent: some View {
        switch sheet {
        case .create:
            CollectionNameSheet(
                kind: .newLibrary,
                initialName: "",
                isDuplicate: { collectionStore.hasLibraryNamed($0) },
                onCommit: { name, _ in
                    // シートの間に OFF になっていたら作らない(X-3)。
                    guard state.isLibraryFeatureEnabled else { return }
                    if let created = collectionStore.createLibrary(name: name) {
                        state.selectedLibraryID = created.id
                        state.openedCollectionID = nil
                    }
                }
            )
        case .rename(let id):
            if let group = collectionStore.library(withID: id) {
                CollectionNameSheet(
                    kind: .renameLibrary,
                    // 既定のグループは表示している見出しを初期値にする(BookLibrary.displayName参照)。
                    initialName: group.displayName(language: locale),
                    isDuplicate: { collectionStore.hasLibraryNamed($0, excludingID: group.id) },
                    onCommit: { name, _ in
                        // シートの間に OFF になっていたら変えない(X-3)。
                        guard state.isLibraryFeatureEnabled else { return }
                        collectionStore.rename(libraryID: group.id, to: name)
                    }
                )
            }
        case nil:
            EmptyView()
        }
    }
}

/// グループのボタンを掴んで並べ替えるための修飾(トップバーのチップの並べ替え ―― ユーザー要望 2026-09-09 ―― を引き継いだ)。
///
/// **修飾子として切り出してある理由。** `.onDrag`/`.dropDestination` は条件で付けたり外したりしたいのに(シークレット
/// ウインドウでは並べ替えさせない)、`if` で分岐すると SwiftUI から見て別のビューになり、ボタンが作り直される ―― 選択中の
/// 地が一瞬消える、という形で出る。`ViewModifier` にして中で分岐すれば、同じビューのまま効き目だけを切り替えられる。
///
/// 運ぶのは `BookLibrary.id` の文字列。`Transferable` に適合した専用の型は作らない ―― このアプリの中でしか意味を持たない値で、
/// 外のアプリへ落としても何も起きないほうがよい(文字列なら受け取り側が無視するだけで済む)。
private struct CollectionGroupReorder: ViewModifier {
    let isEnabled: Bool
    let group: BookLibraryValue
    /// ドラッグ中に出す絵の文字。既定のグループは DB の文字列を表示に使わないので、呼び出し側が解決して渡す。
    let title: String
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    /// 落とせたら true。false なら元の位置へ戻る。
    let onDrop: (UUID) -> Bool

    func body(content: Content) -> some View {
        content
            // `.draggable` ではなく `.onDrag` を使う ―― **掴んだ瞬間が分かる口が要る**ため(掴んでいるボタンを淡く描く)。
            .onDrag {
                guard isEnabled else { return NSItemProvider() }
                draggingID = group.id
                return NSItemProvider(object: group.id.uuidString as NSString)
            } preview: {
                // ドラッグ中に指の下へ出す絵。**自前の地を持たせる** ―― 文字だけにすると、下を通るボタンの文字と重なって
                // 両方読めなくなる(実測)。
                Text(title)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
            }
            .dropDestination(for: String.self) { items, _ in
                dropTargetID = nil
                draggingID = nil
                guard isEnabled,
                      let first = items.first,
                      let droppedID = UUID(uuidString: first)
                else { return false }
                return onDrop(droppedID)
            } isTargeted: { isTargeted in
                if isTargeted {
                    dropTargetID = group.id
                } else if dropTargetID == group.id {
                    dropTargetID = nil
                }
            }
            // ボタン以外で離した・Esc で取りやめたときにも淡色を戻す(2026-10-04 の監査 H-5)。`.onDrag` にはドラッグの終わりを
            // 知る口が無いので、掴んでいるボタンだけがマウスのボタンを見張り、離れたら戻す。受け口のほうが先に戻していれば、
            // この見張りは id が変わって取り消される。
            .task(id: draggingID == group.id) {
                guard draggingID == group.id else { return }
                while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                // 受け口の `performDrop` はボタンを離した少し後に届く。それを先に通す。
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, draggingID == group.id else { return }
                draggingID = nil
                dropTargetID = nil
            }
    }
}
