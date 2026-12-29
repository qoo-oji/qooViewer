import SwiftUI

/// セルが描くのに要る、グリッドの側の状態。
struct HomeShelfCellContext {
    let isSelected: Bool
    /// グリッドがキーの行き先か(選択の枠の色)。
    let isFocused: Bool
    /// 右クリックの相手か(枠を描く ―― TargetBorder)。
    let isContextTarget: Bool
    let contextHighlight: SidePanelContextMenuHighlight
    let onClick: () -> Void
    /// セルがカバーを持った(枚数つき。画面外のセルの帳簿に付ける)。
    let onImageRetained: (CGImage, Int) -> Void
}

/// ホームの表紙のグリッド(コレクションの一覧・コレクションの中・スマートライブラリ。2026-12-20、スマートライブラリは 2026-12-28 から)。
///
/// 列の割り付け・余白から引く帯・焦点・クリックとキー・ピンチとホイール・位置の復元・画面外のセルの帳簿はどの画面でも同じなので、
/// ここに 1 つだけ置く。画面ごとに違うのは、並ぶもの・大きさ・セルの中身と、開く・Delete・出るときに何をするかだけ。
///
/// - **キーは動かないグリッドの外枠で受ける**(ShelfRow が踏んだ罠: 使い回されるセルに焦点を持たせると、セルが手放された時点で
///   キーの行き先が消え、矢印キーを押し続けると止まる)。外枠は `.id` の外なので作り直されない
/// - スクロールは選択から一方向だけ(`reveal`)。行の位置を実測から割り出せるよう、1 つの画面のセルの高さは揃えておくこと
struct HomeShelfGrid<Owner: ObservableObject, Row: Identifiable, Cell: View>: View where Row.ID: Sendable {
    /// 項目の大きさの持ち主。
    @ObservedObject var state: Owner
    /// 焦点のやり取りの相手(左ペインの一覧・インスペクタ)。
    @ObservedObject var home: WelcomeLibraryState
    /// いま出ているもの(検索で絞り込んだ後)。全選択・帯・キーの対象はすべてこれ ―― 見えていないものに手を出さない決まり。
    let rows: [Row]
    /// `rows` の識別子(並びの順)。10 万件でも操作のたびに作り直さないよう、控えを持つ画面は控えを渡す。
    let order: () -> [Row.ID]
    @Binding var selection: GridSelection<Row.ID>
    /// 1 項目の幅(スライダーの値。ピンチでも変わる)とその範囲。
    let size: ReferenceWritableKeyPath<Owner, CGFloat>
    let sizeRange: ClosedRange<CGFloat>
    /// 1 項目のおおよその高さ(下の文字を含み、行間を含まない)。
    let itemHeight: CGFloat
    /// 行の位置を実測から割り出す控え。グリッドの外周の余白と項目の間隔もこれが持つ。
    @State var scrollTracker: PanelListScrollTracker
    /// 1 項目が持つカバーの数(札なら中のカバーの数)。
    var cellsPerItem = 1
    /// 画面外に残ってよいカバーの総量の帳簿。
    var cellImageBudget: LazyCellImageBudget.ViewState
    let scrollMemory: HomeScrollMemory
    /// 位置の控えの鍵(`WelcomeLibraryState.scrollKey`・`SmartLibraryViewState.scrollKey`)。**並ぶものが総入れ替えになる場面で変わる**ので、作り直しの鍵にも使う。
    let scrollKey: String
    /// 「この枠を見せて」の頼み(画面の外から選び直したとき)。
    var revealRequest: GridRevealRequest<Row.ID>?
    /// 進んだら先頭へ戻す(絞り込み・並べ替え・場面を変えた)。渡す画面は場面が変わっても先頭から出すので、控えの位置へは戻さない。
    var scrollResetSerial: Int?
    /// 頭文字(type-select)で見る名前。
    let name: (Row) -> String
    let open: (Row) -> Void
    /// 右クリックの相手の控え(`SidePanelContextMenuHighlight` の文字列)を、並びの識別子に読む。
    let rowID: (String) -> Row.ID?
    /// Delete(⌫ / ⌦)。断るときは呼ばれた側が鳴らす。nil なら受けない。
    var delete: (() -> Void)?
    /// Tab で左ペインの一覧へ焦点を移す(ファイルブラウザのツリー ⇄ 一覧と同じ。2026-12-05)。false なら標準のキーの巡回へ渡す。
    var tabMovesToSidebar = false
    /// Esc・⌘↑(入れ物から出る)。nil ならいちばん外側で、Esc は検索欄などへ渡す。
    var leave: (() -> Void)?
    @ViewBuilder let cell: (Row, HomeShelfCellContext) -> Cell

    @EnvironmentObject private var preferences: AppPreferences
    @EnvironmentObject private var appearance: AppearanceSettings
    /// グリッドの見えている大きさ。
    @State private var gridSize: CGSize = .zero
    /// 余白から帯を引いてまとめて選ぶための入れ物(MarqueeSelection参照)。**`@State`で持つ
    /// だけで購読しない** ―― 帯はドラッグ中ずっと動くので、購読すると一覧全体のbodyが
    /// 毎フレーム走る。帯を描くのは自分を購読する小さなビューのほう。
    @State private var marquee = MarqueeSelection()
    /// 一覧がキーの行き先か(矢印キー・⌘A・⌘C・Return を受ける。2026-09-27、ホームの操作の統一)。セル・余白を押すと入る。
    @FocusState private var isFocused: Bool
    /// 右クリックの相手の枠(TargetBorder)。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    /// 頭文字で選ぶ(type-select)の入力の控え。
    @State private var typeSelect = TypeSelect()

    /// グリッドのスクロール位置。選んだ枠を見える位置へ動かすときは、行の位置を実測から割り出して pt で渡す
    /// (`PanelListScrollTracker` の型コメント: Lazy コンテナの `scrollTo(id:anchor:)` は遠い行へ届かない)。
    @State private var scrollPosition = ScrollPosition()
    /// いまの一覧に最初の位置を渡し終えた場面(`startingY`)。
    @State private var placedKey: String?
    /// 寸法を実測する前に頼まれた「見せる」相手(実測が届いたらやり直す)。
    @State private var pendingReveal: GridRevealRequest<Row.ID>?

    private var itemWidth: CGFloat { state[keyPath: size] }
    private var spacing: CGFloat { scrollTracker.rowSpacing }
    private var padding: CGFloat { scrollTracker.verticalPadding }

    private func columns(in width: CGFloat) -> FixedGridColumns {
        FixedGridColumns(availableWidth: width, itemWidth: itemWidth, spacing: spacing, padding: padding)
    }

    var body: some View {
        // 列は**スライダーの値ちょうどの幅**で並べる(ユーザー要望 2026-09-13。
        // FixedGridColumns参照)。幅はGeometryReaderで取る ―― onGeometryChangeで測った
        // gridSizeは最初のフレームでは0で、1列で描いてから並び直すのが見えてしまう。
        GeometryReader { proxy in
            let columns = columns(in: proxy.size.width)
            let highlighted = contextHighlight.highlightedRowID.flatMap(rowID)
            ScrollView {
                LazyVGrid(columns: columns.gridItems(alignment: .top), spacing: spacing) {
                    ForEach(rows) { row in
                        cell(row, HomeShelfCellContext(
                            isSelected: selection.contains(row.id),
                            isFocused: isFocused,
                            isContextTarget: highlighted.map {
                                // 右クリックした項目(`highlighted`)が選択の中なら、選んだ項目の全部。
                                $0 == row.id || selection.ids.count > 1 && selection.contains(row.id) && selection.contains($0)
                            } ?? false,
                            contextHighlight: contextHighlight,
                            onClick: {
                                // セルのクリック。ふつうは選び、ダブルクリックで開く(環境設定「クリック 1 回で開く」なら 1 回で開く)。
                                isFocused = true
                                // いま処理しているクリックの意味(`NSApp.currentEvent` から)。
                                //
                                // 「クリック 1 回で開く」のとき、ダブルクリックの 1 回目がウインドウを前に出すだけのクリック(`WindowActivationClickFilter`
                                // が受けて、グリッドへ届いていない)なら、2 回目を 1 回目として読む ―― 2 回目を捨てる決まりのせいで、後ろのウインドウの
                                // タイルをダブルクリックしても何も起きなかった(2026-10-07 のレビュー)。ふだんの設定では 2 回目はそのまま「開く」。
                                let event = NSApp.currentEvent
                                let opensWithSingleClick = preferences.homeOpensWithSingleClick
                                var clickCount = event?.clickCount ?? 1
                                if opensWithSingleClick, clickCount == 2, let event,
                                   WindowActivationClickFilter.shared.firstClickWasActivation(of: event) {
                                    clickCount = 1
                                }
                                switch HomeGridInteraction.clickAction(
                                    clickCount: clickCount,
                                    modifiers: event?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? [],
                                    opensWithSingleClick: opensWithSingleClick
                                ) {
                                case .open: open(row)
                                case .select(let click): selection.click(row.id, click, order: order())
                                case .ignore: break
                                }
                            },
                            onImageRetained: { image, count in
                                // 帳簿の下限セル数: 画面内に収まりうるカバーの数(列数 × 見えている行数 + 先読み分、× 1 項目のセル数)の 3 倍。これ未満で
                                // 作り直すと、画面内ぶんの読み直しだけで再び予算へ達して作り直しがループしかねない(LazyCellImageBudgetの型コメント参照)。
                                // 以前は定数(48 と 24)だった(監査で指摘 2026-09-09)。どのウインドウでも1画面に収まる数より少なく下限として効いて
                                // おらず、27インチ5Kで札を最大・横長画像中心のライブラリでは、画面内の168セルだけで64MBを超えてループする計算だった。
                                cellImageBudget.note(
                                    retaining: image, cellCount: count,
                                    minimumCellCount: LazyCellImageBudget.minimumCellCount(
                                        visibleSize: gridSize, cellWidth: itemWidth, cellHeight: itemHeight,
                                        spacing: spacing, padding: padding, cellsPerItem: cellsPerItem
                                    )
                                )
                            }
                        ))
                            // 帯の当たり判定に使う高さを知らせる(MarqueeSelection参照)。
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { marquee.cellHeight = $0 }
                    }
                }
                // 固定幅の列はLazyVGridの左から詰められるので、グリッドの幅を列数ぶんに
                // 絞ってから中央に置く(ThumbnailGridViewと同じ)。**マーキーより内側で**
                // 広げ直すこと ―― 帯は余白(左右の空き)からも引けなければならない。
                .frame(width: columns.contentWidth)
                .frame(maxWidth: .infinity)
                .padding(padding)
                // 余白(セルの隙間・外周・最後の行より下)から帯を引いてまとめて選べる。セルの上で押し始めたドラッグはセルのもの
                // (本の運び出し)。2026-09-27 からは編集モードに関係なくいつでも、Finder と同じく ⌘ / ⇧ を押していなければ選び直し
                // (それまでは編集モードの中だけで、選択に足す向きだった)。余白のクリックは選択を外す。
                .modifier(MarqueeSelectable(
                    marquee: marquee,
                    isEnabled: true,
                    minimumHeight: gridSize.height,
                    selection: Binding { selection.ids } set: { selection.set($0, cursor: selection.cursor, order: order()) },
                    order: order, columns: columns, padding: padding,
                    mode: .replacing,
                    onBackgroundClick: {
                        selection.clear()
                        isFocused = true
                    }
                ))
                // 画面外セルの保持物をまとめて手放すための作り直しの鍵(LazyCellImageBudgetの型コメント参照)。
                .id(cellImageBudget.epoch)
            }
            .scrollPosition(Binding {
                placedKey == scrollKey ? scrollPosition : ScrollPosition(y: startingY(in: proxy.size))
            } set: { scrollPosition = $0 })
            // 一覧の寸法とスクロール量を実測して控える(PanelListScrollTracker)。
            .onPanelListScroll { newValue in
                // 位置を控える(HomeScrollMemory)。中身の高さが 0 の実測(捨てる途中)は見ない。
                if newValue.contentHeight > 0 { scrollMemory.save(CGPoint(x: 0, y: newValue.offsetY), for: scrollKey) }
                #if DEBUG
                scrollTracker.columns = columns.count
                scrollMemory.debugGridTracker = scrollTracker
                if scrollTracker.debugScrollTo == nil {
                    scrollTracker.debugScrollTo = { [position = $scrollPosition] y in position.wrappedValue.scrollTo(y: y) }
                }
                #endif
                if scrollTracker.update(newValue, rowCount: columns.rows(forItemCount: rows.count)), pendingReveal != nil {
                    // 並べている途中の scrollTo は無視されることがあるので、並べ終えた次の回に動かす(2026-12-28 の実機: 束から
                    // 出たとき、ときどき先頭のままだった)。
                    DispatchQueue.main.async { if let pendingReveal { reveal(pendingReveal) } }
                }
            }
            .onAppear {
                let y = startingY(in: proxy.size)
                scrollPosition = ScrollPosition(y: y)
                placedKey = scrollKey
                pendingReveal = nil
                // 作った時に渡した位置は、SwiftUI が持ち続ける: 中身がそこまで届かなくても・後から短くなっても直らず、何も描かれない
                // ことがあった。置いた後に同じ位置へ動かし直すと手放し、届く所に収まる(2026-12-28 のレビュー。試験で測った)。
                DispatchQueue.main.async { scrollPosition.scrollTo(y: y) }
            }
            // 場面(ライブラリ・コレクション・棚・束)が変わったら ScrollView ごと作り直す(2026-12-28、利用者の報告と実機)。
            // - 最初の位置(`startingY`)を渡せるのは作った時だけ。後から動かすと、先頭のコマが見える
            // - 同じ ScrollView のまま中身が短くなると、SwiftUI の覚えている位置だけが中身の下端より下に残り、何も描かれないことがあった
            // - Lazy コンテナは中身が総入れ替えになっても前に作ったセルを手放さないので、前の場面のカバーもここで手放す
            .id(scrollKey)
        }
        // ピンチで大きさを変える(ユーザー要望 2026-09-13。ページ一覧パネルと同じ操作)。
        .welcomeGridPinch(scrollBox: marquee.scrollBox, resizing: state, size, in: sizeRange)
        // 物理マウスホイール1ノッチで「設定したグリッドの行数」ぶん動かす(ユーザー要望 2026-09-23。
        // HomeWheelScroll)。裏の NSScrollView はマーキーが控えているものをそのまま使う。
        .homeGridWheelScroll(
            scrollBox: marquee.scrollBox,
            distancePerNotch: (itemHeight + spacing) * CGFloat(appearance.homeGridWheelScrollRows)
        )
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            gridSize = size
            // 列の数はこの寸法から割り出す。寸法より先に届いた「見せて」は、寸法が決まってからやり直す。
            if let pendingReveal { reveal(pendingReveal) }
        }
        // 焦点の枠は描かない(選択の枠がある)。
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onChange(of: isFocused) { _, focused in
            if focused { home.hasFocusedShelfGrid = true }
        }
        .onKeyPress(phases: [.down, .repeat]) { press in
            let plain = press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
            // ⇧Tab は受けない(標準のキーの
            // 巡回へ渡す。Tab を全部ここで取ると、検索欄やインスペクタの欄へキーで行けなくなる ―― 8 回目のコードレビュー)。
            if tabMovesToSidebar, press.key == .tab, plain {
                home.requestCollectionSidebarFocus()
                return .handled
            }
            if let delete, HomeGridInteraction.isDelete(press.key), plain {
                delete()
                return .handled
            }
            guard let command = HomeGridInteraction.keyCommand(
                key: press.key, characters: press.characters, modifiers: press.modifiers
            ) else { return .ignored }
            let order = order()
            let columnCount = self.columns(in: gridSize.width).count
            var target: Row.ID?
            switch command {
            case .open:
                let selected = rows.filter { selection.contains($0.id) }
                guard let only = selected.first else { return .handled }
                // 複数を選んでいるときに 1 つだけ開くと、どれが開いたのか読めない(スマートライブラリと同じ)。
                guard selected.count == 1 else {
                    UserFeedback.beep()
                    return .handled
                }
                open(only)
            case .leave:
                guard let leave else { return .ignored }
                leave()
            case .move(let direction, let extending):
                target = selection.move(direction, extending: extending, order: order, columns: columnCount)
            case .jump(let kind, let extending):
                // 裏の `NSScrollView` とセルの高さから、いまの値で測る(`scrollTracker` は寸法が変わったときしか測り直さないので、全部が
                // 画面に収まる一覧の行が増えただけでは古いまま)。
                let rowsPerPage = ScrollViewBounds(marquee.scrollBox.scrollView).map {
                    // 1 画面に収まる行の数(行の高さ + 行間で割る)。
                    max(1, Int(((PanelListScrollTracker.Metrics($0).visibleRect.height + spacing)
                        / max(1, marquee.cellHeight + spacing)).rounded(.down)))
                }
                let step = (rowsPerPage ?? 1) * columnCount
                // `GridSelection.jump` に渡す形。`step` は 1 画面ぶんの件数(PageUp / PageDown)。
                let gridJump: GridSelectionJump = switch kind {
                case .first: .first
                case .last: .last
                case .pageUp: .pageUp(step)
                case .pageDown: .pageDown(step)
                }
                target = selection.jump(gridJump, extending: extending, order: order)
            case .typeSelect(let characters):
                if let index = typeSelect.match(characters, count: rows.count, current: selection.currentIndex(in: order),
                                                name: { name(rows[$0]) }) {
                    selection.select(order[index])
                    target = order[index]
                }
            }
            if let target { reveal(GridRevealRequest(id: target, centersIfHidden: false)) }
            return .handled
        }
        // 「編集」▸「すべてを選択」(⌘A)。いま出ているぶんだけ。
        .onCommand(#selector(NSResponder.selectAll(_:))) {
            selection.selectAll(order: order())
        }
        // 選び直したら(帯・全選択も)、そのままキーが効くようにグリッドへ焦点を移す。
        // 右クリックの「メタデータの編集…」で選び直したときは移さない(インスペクタの題の欄が焦点を取る。2026-09-30)。
        .onChange(of: selection.ids) { _, ids in
            // 左の一覧にキーの行き先が在る間は取らない(左の矢印キーで移ってきたとき)。ただし**帯を引いて選んでいる最中**
            // (マウスのボタンを押したまま選択が変わった)なら取る ―― 左の行を押して入った後に帯で選ぶと、Delete・矢印・⌘A が
            // 左の一覧へ行ったままだった(15 回目のコードレビュー)。
            if !ids.isEmpty, mayTakeFocus(isMarqueeing: NSEvent.pressedMouseButtons & 1 != 0) { isFocused = true }
        }
        .onAppear {
            // 画面に出たらキーの行き先にする(コレクションへ入った・一覧へ戻った直後から矢印キー・Return・⌘↑ が効くように。
            // Finder がウインドウの一覧に焦点を置くのと同じ)。
            if mayTakeFocus() { isFocused = true }
        }
        .onChange(of: revealRequest) { _, request in
            if let request { reveal(request) }
        }
        // 絞り込み・検索・並べ替え・棚・束ね方を変えたら先頭から。
        .onChange(of: scrollResetSerial) { _, _ in
            pendingReveal = nil
            scrollPosition.scrollTo(edge: .top)
        }
        // 左の一覧で Tab を押した(焦点をこちらへ)。
        .onChange(of: home.collectionContentFocusSerial) { _, _ in isFocused = true }
    }

    /// 利用者がグリッドを触っていないのに、キーの行き先をこちらへ移してよいか。左の一覧を矢印キーで動かしているとき・文字を
    /// 打っているとき(検索で一覧が空になってから出直すと、このグリッドは作り直される)・インスペクタが題の欄へ焦点を渡すとき
    /// (右クリックの「メタデータの編集…」。2026-09-30)は取らない。
    ///
    /// ウインドウが開くと、macOS が検索欄へ焦点を入れる。グリッドがまだ一度も焦点を持っておらず、欄も空なら、利用者が打っているの
    /// ではないので取る(2026-12-28 の実機: 起動の直後、矢印キーが検索欄へ行ったままだった)。
    private func mayTakeFocus(isMarqueeing: Bool = false) -> Bool {
        let isTyping = QooViewerApp.isEditingText
            && (home.hasFocusedShelfGrid || (NSApp.keyWindow?.firstResponder as? NSTextView)?.string.isEmpty == false)
        return !home.isInspectorTakingFocus() && (isMarqueeing || !home.isCollectionSidebarFocused && !isTyping)
    }

    /// 作り直した一覧を、最初のコマから見せる位置。離れたときの位置(本を開いて戻った・リストから切り替えた・一覧へ戻った)。控えが
    /// 無ければ先頭から。先頭では選んでいる枠が見えないなら、その枠が中央に来る所(行の高さは見積もりでよい ―― 見えれば足りる)。
    ///
    /// 先頭から見せる画面(`scrollResetSerial`)の中で場面が変わったときは、選んでいるものが残っていても先頭から。束から出たとき
    /// (`revealRequest`)だけ、入る前の位置から測って同じように見せる。
    private func startingY(in size: CGSize) -> CGFloat {
        var base: CGFloat = 0
        if placedKey != nil, scrollResetSerial != nil {
            guard let revealRequest else { return 0 }
            base = revealRequest.restoringY ?? 0
        } else if let saved = scrollMemory.peek(for: scrollKey)?.y, saved > 0.5 {
            return saved
        }
        guard let index = selection.isEmpty ? nil : selection.currentIndex(in: order()) else { return base }
        let columns = columns(in: size.width)
        let pitch = itemHeight + spacing
        let top = padding + CGFloat(index / columns.count) * pitch
        return PanelListScrollTracker.Metrics(
            offsetY: base, visibleHeight: size.height,
            contentHeight: padding * 2 - spacing + CGFloat(columns.rows(forItemCount: rows.count)) * pitch
        ).offsetToReveal(top: top, bottom: top + itemHeight, mode: .centerIfHidden) ?? base
    }

    // MARK: - クリックとキー(2026-09-27、ホームの操作の統一。HomeGridInteraction)

    /// 枠を見える位置へ(見えていれば動かさない。アニメーションはしない ―― 矢印キーを押し続けたときに追いつかない)。寸法をまだ
    /// 実測していなければ、届いたときにやり直す。
    ///
    /// 束から出たときは、`restoringY` があれば先にその位置へ置いたとして測り、見えていなければ中央へ寄せる(1 回の scrollTo で。
    /// 2026-11-29 ―― 以前は束の中の位置のまま最小限に動かしたので、出てきた束がグリッドの一番下に来ていた)。
    private func reveal(_ request: GridRevealRequest<Row.ID>) {
        // 保留している間に選択が外れていたら見せない(検索を消した一覧が、前に選んだ枠の所へ跳んだ。2026-12-28 のレビュー)。
        guard selection.contains(request.id), let index = order().firstIndex(of: request.id) else {
            pendingReveal = nil
            return
        }
        let columns = columns(in: gridSize.width)
        let row = index / columns.count
        let rowCount = columns.rows(forItemCount: rows.count)
        var target: CGFloat?
        if let restoringY = request.restoringY {
            // 寸法が今の並びのものになるまで待つ(保留の旗が立ち、次の実測でやり直す)。
            if let base = scrollTracker.scrollOffsetIfReady(restoringY, rowCount: rowCount) {
                target = scrollTracker.offsetToReveal(rows: row...row, rowCount: rowCount, mode: .centerIfHidden, fromOffset: base) ?? base
            }
        } else {
            target = scrollTracker.offsetToReveal(
                rows: row...row, rowCount: rowCount, mode: request.centersIfHidden ? .centerIfHidden : .minimal)
        }
        scrollTracker.scroll($scrollPosition, to: target)
        let pending = scrollTracker.hasPendingReveal ? request : nil
        if pendingReveal != pending { pendingReveal = pending }
    }
}
