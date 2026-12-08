import SwiftUI

/// ウェルカム画面の帯より下、本体の部分(改善要望5)。コレクションの一覧(タイル)と
/// コレクションの中(カバーの一覧)を切り替えて出す。
///
/// 右上の操作列は両方の画面で共通の部品(LibraryPaneControls)にしてあり、並べ替えと大きさのスライダーは、それぞれの
/// 画面の対象に効く。コレクションの中でだけ、本を足す「＋」とコレクションの設定の歯車が増える(コレクションを作る「＋」と
/// コレクショングループの設定は左ペイン ―― CollectionSidebar。2026-12-05)。
struct WelcomeLibraryPane: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    @ObservedObject var state: WelcomeLibraryState
    let library: BookLibraryValue
    /// 編集操作を許すか(シークレットウインドウでは常にfalse。AppState.isPrivateWindow参照)。
    let allowsEditing: Bool

    /// 中を開いているコレクション。**このライブラリにあるものだけ**(別のウインドウが別のライブラリへ移した棚は、ここでは
    /// 「無い」。以前は引けるので中を出し続け、チップは元のライブラリのまま、表紙の比・位置も元のライブラリのもので描いていた。
    /// 2026-10-04、監査 H-15)。
    private var openedCollection: BookCollectionValue? {
        guard let collection = state.openedCollectionID.flatMap({ collectionStore.collection(withID: $0) }),
              collection.libraryID == library.id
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
///
/// 2026-12-05 までは、ここに編集モードの鉛筆と、編集モードの間だけ出る「全選択」「ゴミ箱」があった。編集モードは無くした
/// (`WelcomeLibraryState` の「編集モードは無い」): 削除は右クリック・Delete キー・メニューバーの「ホーム」から、全選択は ⌘A。
struct LibraryPaneControls: View {
    /// 「＋」= いま開いているコレクションへ本を足す。**コレクションの中でだけ出す**(`collection` があるとき)。コレクションを
    /// 作る「＋」は左ペインの見出しにある(2026-12-05、利用者の指摘: グループの「＋」が左ペインなのに、コレクションの「＋」が
    /// 中央にあるのは不統一。左ペインの「＋」は入れ物を作り、ここの「＋」は開いているものへ中身を足す)。
    var addHelp: LocalizedStringKey = "Add Books…"
    var onAdd: () -> Void = {}
    /// 「＋」を押せるか。フォルダと同期しているコレクションの中では false(手では足せない。BookCollection.isSynced)。
    var canAdd = true
    @Binding var sort: ItemSortOption
    /// 並べ替えの基準として選ばせるもの。コレクションの中では「更新日時」を出さない
    /// (本の行には後から更新される情報が無いため。CollectionStore.items(inCollectionID:sort:)参照)。
    /// 逆に「タイトル」はコレクションの中だけに出す(書誌のタイトルを持つのは本だけ。
    /// ItemSortOptionの型コメント参照)。
    let sortFields: [ItemSortOption.Field]
    @Binding var size: CGFloat
    let sizeRange: ClosedRange<CGFloat>
    let sizeHelp: LocalizedStringKey
    /// いま中を開いているコレクション。開いていれば**そのコレクションの設定**の歯車を出す。nil(一覧)なら歯車は出さない
    /// (コレクショングループの設定は左ペインのグループのボタンの右。2026-12-05)。
    var collection: BookCollectionValue?
    /// 編集操作を許すか(シークレットウインドウではfalse)。
    let allowsEditing: Bool
    /// ホームの表示の状態(列のいちばん右のインスペクタの出し入れのボタン。2026-12-05 から操作列の右端)。
    let home: WelcomeLibraryState
    /// 歯車のポップオーバーを出しているか。持ち主は呼び出し側 ―― メニューバーの「ホーム」▸「ライブラリの設定…」
    /// 「コレクションの設定…」からも開くため(WelcomeLibraryState.menuRequest)。
    @Binding var isShowingSettings: Bool

    var body: some View {
        HStack(spacing: 6) {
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
            // 本を足す「＋」は、この画面だけのボタンとして並べ替えの右へ(3 つの画面の操作列の並び ―― スライダー・表示・並べ替え・
            // その画面だけのボタン・インスペクタ。CLAUDE.md)。それまでは列の左端にあり、画面を替えるとスライダーの位置がずれた。
            if collection != nil {
                SidePanelNavButton(
                    systemName: "plus", isDisabled: !allowsEditing || !canAdd, help: addHelp
                ) {
                    onAdd()
                }
            }
            // コレクションの設定(自動登録フォルダ)。**コレクションの中でだけ出す**(2026-12-05、利用者の指示。それまでは一覧でも
            // 同じ位置に歯車があり、コレクショングループの設定を出していた ―― そちらは左ペインのグループのボタンの右へ移した。
            // CollectionSidebar)。書き込みなので、シークレットウインドウでだけ塞ぐ。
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

/// 並べ替えメニュー。基準と向きを区切り線で分けた2つのPickerにするのは、サイドパネルの
/// 並べ替え(SidePanelSortMenu)と同じ理由 ―― チェックマークの位置と字下げをSwiftUIに任せる。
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
