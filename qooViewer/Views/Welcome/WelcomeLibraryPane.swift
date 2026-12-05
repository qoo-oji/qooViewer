import SwiftUI

/// ウェルカム画面の帯より下、本体の部分(改善要望5)。コレクションの一覧(タイル)と
/// コレクションの中(カバーの一覧)を切り替えて出す。
///
/// 右上の操作列は両方の画面で共通の部品(LibraryPaneControls)にしてあり、意味だけを
/// 引数で差し替える ―― 「＋」は一覧ならコレクションを作り、中なら本を足す。並べ替えと
/// 大きさのスライダーも、それぞれの画面の対象に効く。**位置と見た目が変わらない**ことを
/// 優先している(中へ入るたびにボタンが動くと、続けて操作するときに目で追う必要が出る)。
/// いちばん右の歯車も同じ ―― 一覧では**ライブラリの設定**、コレクションの中では**その
/// コレクションの設定**を出す(ユーザー指示 2026-09-09。以前はどちらでもライブラリの設定を
/// 出していたが、棚を開いているのにその外側の設定が出るのは筋が通らない)。そのぶん、カバーの
/// 見せ方(ライブラリ単位)を変えるには一覧へ戻ることになる。
/// 編集モードのときだけ増える「全選択」と「ゴミ箱」を**「＋」の左**に足すのも同じ理由 ―― 列は
/// 右端に揃えてあるので、左へ伸びるぶんには既にあるボタンが動かない。
struct WelcomeLibraryPane: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    @ObservedObject var state: WelcomeLibraryState
    let library: BookLibrary
    /// 編集操作を許すか(シークレットウインドウでは常にfalse。AppState.isPrivateWindow参照)。
    let allowsEditing: Bool

    /// 中を開いているコレクション。**このライブラリにあるものだけ**(別のウインドウが別のライブラリへ移した棚は、ここでは
    /// 「無い」。以前は引けるので中を出し続け、チップは元のライブラリのまま、表紙の比・位置も元のライブラリのもので描いていた。
    /// 2026-10-04、監査 H-15)。
    private var openedCollection: BookCollection? {
        guard let collection = state.openedCollectionID.flatMap({ collectionStore.collection(withID: $0) }),
              collection.library?.id == library.id
        else { return nil }
        return collection
    }

    /// 開いているはずのコレクションを引けない(消えた・別のライブラリへ移った)。
    private var hasStaleOpenedCollection: Bool {
        state.openedCollectionID != nil && openedCollection == nil
    }

    /// 左ペインの幅をドラッグしている間の幅(離したときに状態へ書く。毎フレーム保存しない)。
    @State private var liveSidebarWidth: CGFloat?

    private static let coordinateSpace = "welcome.collections"

    var body: some View {
        // 左ペインの幅は 3 つの画面で共通(WelcomeLibraryState.leftPaneWidth。2026-12-05)。
        let sidebarWidth = liveSidebarWidth ?? state.leftPaneWidth
        HStack(spacing: 0) {
            // 左ペイン(2026-12-05、利用者の指示): 最上部は 3 つの画面で共通のボタン列、その下にコレクショングループの
            // ボタンと、選んでいるグループのコレクションの一覧(CollectionSidebar)。
            HomeLeftPane(home: state) {
                CollectionSidebar(state: state, library: library, allowsEditing: allowsEditing)
            }
            .frame(width: sidebarWidth)

            // 左右の境目。標準の Divider はすりガラスの上で薄い(WelcomeSeparator参照)。
            WelcomeSeparator(axis: .vertical)
                .overlay {
                    PaneWidthDragHandle(
                        currentWidth: sidebarWidth, range: WelcomeLibraryState.leftPaneWidthRange, growth: .trailing,
                        coordinateSpace: Self.coordinateSpace, liveWidth: $liveSidebarWidth,
                        onCommit: { [state] width in state.leftPaneWidth = width }
                    )
                }

            VStack(spacing: 0) {
                // 開いていたコレクションが別のウインドウから消された(移された)場合は、黙って一覧へ戻す。
                if let collection = openedCollection {
                    CollectionDetailView(
                        state: state, collection: collection, library: library,
                        allowsEditing: allowsEditing
                    )
                } else {
                    CollectionGridView(
                        state: state, library: library, allowsEditing: allowsEditing
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 一覧へ戻したら、状態の id も捨てる(監査 H-2・H-15。§1-1 の方針 (4)「表示を差し替えたら元の状態も書き換える」)。
        // 以前は id が残り、インスペクタが一覧の選択を「選択されていません」と出し、メニューの相手も食い違い、削除が別のウインドウで
        // 取り消されると触っていないこのウインドウが勝手に中へ戻っていた。チップを押したときに消えた棚が選択に入ることもなくなる。
        .onChange(of: hasStaleOpenedCollection, initial: true) { _, isStale in
            if isStale { state.openedCollectionID = nil }
        }
        // 「本を追加」パネル。WelcomeView側には既に名前入力のシートが付いているため、
        // **別のビューに**付ける(SwiftUIでは同じビューに複数の`.sheet`を付けると
        // 後から付けたほうだけが効く)。
        .sheet(
            isPresented: Binding(
                get: { state.addingBooks != nil },
                set: { if !$0 { state.addingBooks = nil } }
            )
        ) {
            if let target = state.addingBooks {
                AddBooksPanel(
                    target: Binding(
                        get: { state.addingBooks ?? target },
                        // 閉じた後に書き戻さない ―― 追加の途中(フォルダの振り分けを待っている間)に
                        // 閉じると、終わった時点の書き戻しでパネルがもう一度開いていた。
                        set: { if state.addingBooks != nil { state.addingBooks = $0 } }
                    )
                )
            }
        }
    }
}

/// 一覧・コレクションの中に共通の、右上の操作列。
struct LibraryPaneControls: View {
    /// 「＋」。一覧では新しいコレクション、コレクションの中では本の追加。
    /// **編集モードとは無関係に押せる**(ユーザー指摘 2026-09-09。下の`isEditing`のコメント参照)。
    let addHelp: LocalizedStringKey
    let onAdd: () -> Void
    /// 「＋」を押せるか。フォルダと同期しているコレクションの中では false(手では足せない。BookCollection.isSynced)。
    var canAdd = true
    /// 全選択 / 全選択解除。ゴミ箱と同じく**編集モードのときだけ出し**、その左に並べる。
    /// 押すと、いまこの画面に出ているものを全部選ぶ ―― 既に全部選ばれていれば全部外す
    /// (ユーザー要望 2026-09-10)。**外す側も要る** ―― 選択を外す道はタイルを1枚ずつ
    /// クリックし直すしかなく、100枚選んだあとに気が変わったときの逃げ道が無かった。
    /// 形もアイコンも、書き出しウインドウ・履歴の整理・保存データの整理と揃えてある
    /// (ExportWindowContent / HistoryCleanupWindow / LibraryCleanupWindow)。
    let isAllSelected: Bool
    /// 選べるものがあるか。空の棚では淡色にする(押しても何も起きない、を押す前に見せる)。
    let canSelectAll: Bool
    let onToggleSelectAll: () -> Void
    /// ゴミ箱。一覧では選択したコレクションの削除、コレクションの中では選択した本の削除。
    /// **編集モードのときだけ出す**(閲覧しているだけのときに削除の入り口を置かない)。
    let deleteHelp: LocalizedStringKey
    /// 選んだものが1つでもあるか。無いときはゴミ箱を淡色にする(押しても何も起きない、を
    /// 押す前に見せる)。
    let canDelete: Bool
    let onDelete: () -> Void
    /// 編集モード。**ゴミ箱を出すかどうかだけ**に効く。
    ///
    /// 当初は「＋」も編集モード中しか押せなかったが、やめた(ユーザー指摘 2026-09-09。帯の
    /// ライブラリを編集モードから切り離したのと同じ話。CollectionGroupDialogs.allowsEditing参照)。
    /// 編集モードがあるのは、クリックの意味が変わる(開く/選ぶ)ことと、まとめて削除するための
    /// 選択が要るからで、**足す操作にはどちらの事情も無い** ―― 棚を作る・本を入れるのは
    /// この画面で最初にやることなのに、それがモードの奥に隠れていた。
    @Binding var isEditing: Bool
    @Binding var sort: ItemSortOption
    /// 並べ替えの基準として選ばせるもの。コレクションの中では「更新日時」を出さない
    /// (本の行には後から更新される情報が無いため。CollectionStore.items(in:sort:)参照)。
    /// 逆に「タイトル」はコレクションの中だけに出す(書誌のタイトルを持つのは本だけ。
    /// ItemSortOptionの型コメント参照)。
    let sortFields: [ItemSortOption.Field]
    @Binding var size: CGFloat
    let sizeRange: ClosedRange<CGFloat>
    let sizeHelp: LocalizedStringKey
    /// いま中を開いているコレクション。開いていれば**そのコレクションの設定**の歯車を出す。nil(一覧)なら歯車は出さない
    /// (コレクショングループの設定は左ペインのグループのボタンの右。2026-12-05)。
    var collection: BookCollection?
    /// 編集操作を許すか(シークレットウインドウではfalse)。
    let allowsEditing: Bool
    /// ホームの表示の状態(列のいちばん右のインスペクタの出し入れのボタン。2026-12-05 から操作列の右端)。
    let home: WelcomeLibraryState
    /// 歯車のポップオーバーを出しているか。持ち主は呼び出し側 ―― メニューバーの「ホーム」▸「ライブラリの設定…」
    /// 「コレクションの設定…」からも開くため(WelcomeLibraryState.menuRequest)。
    @Binding var isShowingSettings: Bool

    var body: some View {
        HStack(spacing: 6) {
            if allowsEditing && isEditing {
                SidePanelNavButton(
                    systemName: "checkmark.rectangle.stack", isDisabled: !canSelectAll,
                    help: "Select All / Deselect All"
                ) {
                    onToggleSelectAll()
                }
                SidePanelNavButton(
                    systemName: "trash", isDisabled: !canDelete, help: deleteHelp
                ) {
                    onDelete()
                }
            }
            SidePanelNavButton(
                systemName: "plus", isDisabled: !allowsEditing || !canAdd, help: addHelp
            ) {
                onAdd()
            }
            WelcomeEditToggle(isEditing: $isEditing, isDisabled: !allowsEditing)
            // 大きさのスライダー → 並べ替えの順(2026-12-05、利用者の指摘。ファイルブラウザ・スマートライブラリの操作列と揃えた ――
            // それまではここだけ並べ替えが先で、画面を切り替えると 2 つの左右が入れ替わった)。3 つの画面とも、右から
            // インスペクタ・(その画面だけの 1 つ: ここでは歯車、スマートライブラリでは束ねる)・並べ替え、その左にスライダー。
            // ネイティブのスライダーはつまみが白く、明るい面の上で見えなくなる。輪郭ではなく
            // 溝を敷く(panelControlWellのコメント参照)。
            Slider(value: $size, in: sizeRange)
                .frame(width: 110)
                .panelControlWell()
                .help(sizeHelp)
            WelcomeSortMenu(option: $sort, fields: sortFields)
            // コレクションの設定(自動登録フォルダ)。**コレクションの中でだけ出す**(2026-12-05、利用者の指示。それまでは一覧でも
            // 同じ位置に歯車があり、コレクショングループの設定を出していた ―― そちらは左ペインのグループのボタンの右へ移した。
            // CollectionSidebar)。**編集モードは条件にしない** ―― 棚の中身を変える操作ではないので、閲覧しているだけのときにも
            // 触れてよい。書き込みではあるので、シークレットウインドウでだけ塞ぐ。
            if let collection {
                SidePanelNavButton(
                    systemName: "gearshape", isDisabled: !allowsEditing, help: "Collection Settings"
                ) {
                    isShowingSettings = true
                }
                .popover(isPresented: $isShowingSettings, arrowEdge: .bottom) {
                    CollectionSettingsPopover(collectionID: collection.id)
                }
            }
            // いちばん右はインスペクタ(右ペイン)の出し入れ(どの画面でも操作列の右端)。
            HomeInspectorToggleButton(state: home)
        }
    }
}

/// 編集モードのトグル。選択中の見た目はサイドパネルのモードスイッチャと同じ
/// (アクセント地 + 反対色の縁)。
private struct WelcomeEditToggle: View {
    @Binding var isEditing: Bool
    let isDisabled: Bool
    /// 押している間の地の色(ウインドウが後ろなら灰色。`SelectionEmphasis`)。
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Button {
            isEditing.toggle()
        } label: {
            Image(systemName: isEditing ? "checkmark" : "pencil")
                .font(.system(size: 15, weight: .medium))
                // 押していないときは地がほぼ無いので輪郭を掛ける。押している間は不透明な
                // アクセント地があるので掛けない(SidePanelModeSwitcherと同じ判断)。
                .panelOutlinedContent(isEnabled: !isEditing)
                .frame(width: PanelIconButtonLabel.width, height: PanelIconButtonLabel.height)
                .background(
                    RoundedRectangle(cornerRadius: PanelIconButtonLabel.cornerRadius, style: .continuous)
                        .fill(isEditing ? SelectionEmphasis.fill(isActive: appearsActive) : Color.clear)
                )
                .panelOutlinedAccent(
                    in: RoundedRectangle(
                        cornerRadius: PanelIconButtonLabel.cornerRadius, style: .continuous
                    ),
                    isEnabled: isEditing
                )
                // 前景色は押している間(不透明な地の上)だけ指定する。ふだんも`Color.primary`を指定していたので、
                // 押せないとき(シークレットウインドウ)の SwiftUI の淡色表示が打ち消され、押せそうに見えていた
                // (PanelIconButtonLabel と同じ落とし穴。2026-09-19 の総点検)。
                .modifier(WelcomeEditToggleForeground(isEditing: isEditing, color: SelectionEmphasis.foreground(isActive: appearsActive)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        // 押している間はチェックマーク(=このモードを抜ける)なので、説明も入れ替える。
        // 「編集」のままだと、編集モード中に押すと何が起きるのかが読めない。
        .help(isEditing ? "Done" : "Edit")
    }
}

/// 並べ替えメニュー。基準と向きを区切り線で分けた2つのPickerにするのは、サイドパネルの
/// 並べ替え(SidePanelSortMenu)と同じ理由 ―― チェックマークの位置と字下げをSwiftUIに任せる。
private struct WelcomeEditToggleForeground: ViewModifier {
    let isEditing: Bool
    let color: Color

    func body(content: Content) -> some View {
        if isEditing {
            content.foregroundStyle(color)
        } else {
            content
        }
    }
}

private struct WelcomeSortMenu: View {
    @Binding var option: ItemSortOption
    let fields: [ItemSortOption.Field]

    var body: some View {
        Menu {
            Picker(selection: fieldBinding) {
                ForEach(fields) { field in
                    Text(field.titleKey).tag(field)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)

            Divider()

            Picker(selection: ascendingBinding) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .panelIconButtonLabel()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // 以下2つはSidePanelSortMenuで実測済みの決まり事。同じ見た目のボタンなので同じ扱いにする。
        // - fixedSize: Menuは既定で横に伸びようとするため、ラベルの寸法へ固定する
        //   (frame(width:)では、AppKitが描くベゼル自体は伸びたままで隣との間隔がずれる)。
        // - panelOutlinedContent: ラベル側に掛けた輪郭は`.borderlessButton`のMenuでは効かない
        //   (AppKitがラベルを描き直す際にSwiftUIの効果が落ちる)。Menu自体へ掛け直さないと、
        //   面を文字色で塗ったときにこのボタンだけ跡形もなく消える。
        .fixedSize()
        .panelOutlinedContent()
        .help("Sort By")
    }

    private var fieldBinding: Binding<ItemSortOption.Field> {
        Binding(
            get: { option.field },
            set: { option = ItemSortOption(field: $0, ascending: option.isAscending) }
        )
    }

    private var ascendingBinding: Binding<Bool> {
        Binding(
            get: { option.isAscending },
            set: { option = ItemSortOption(field: option.field, ascending: $0) }
        )
    }
}
