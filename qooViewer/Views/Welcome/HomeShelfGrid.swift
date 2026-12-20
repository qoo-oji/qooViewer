import SwiftUI

/// セルが描くのに要る、グリッドの側の状態。
struct HomeShelfCellContext {
    let isSelected: Bool
    /// グリッドがキーの行き先か(選択の枠の色)。
    let isFocused: Bool
    /// 右クリックの相手か(枠を描く ―― HomeContextMenuTargetBorder)。
    let isContextTarget: Bool
    let contextHighlight: SidePanelContextMenuHighlight
    let onClick: () -> Void
    /// セルがカバーを持った(枚数つき。画面外のセルの帳簿に付ける)。
    let onImageRetained: (CGImage, Int) -> Void
}

/// 本棚の 2 画面(コレクションの一覧・コレクションの中)のグリッド(2026-12-20)。
///
/// 列の割り付け・余白から引く帯・焦点・クリックとキー・ピンチとホイール・位置の復元・画面外のセルの帳簿は 2 つの画面で同じなので、
/// ここに 1 つだけ置く。画面ごとに違うのは、並ぶもの・大きさ・セルの中身と、開く・Delete・出るときに何をするかだけ。
/// スマートライブラリのグリッドは、行の位置の追い方(`PanelListScrollTracker`。束の出入りで元の位置へ戻す)が違うので別に持ち、
/// クリックとキーの読み方(`HomeGridInteraction`)だけを共有する。
struct HomeShelfGrid<Row: Identifiable, Cell: View>: View where Row.ID == UUID {
    @ObservedObject var state: WelcomeLibraryState
    /// いま出ているもの(検索で絞り込んだ後)。全選択・帯・キーの対象はすべてこれ ―― 見えていないものに手を出さない決まり。
    let rows: [Row]
    @Binding var selection: GridSelection<UUID>
    /// 1 項目の幅(スライダーの値)と、おおよその高さ(下の文字を含み、行間を含まない)。
    let itemWidth: CGFloat
    let itemHeight: CGFloat
    /// 項目の間隔。
    let spacing: CGFloat
    /// 1 項目が持つカバーの数(札なら中のカバーの数)。
    var cellsPerItem = 1
    /// 画面外に残ってよいカバーの総量の帳簿。
    var cellImageBudget: LazyCellImageBudget.ViewState
    /// 位置の控えの鍵(`WelcomeLibraryState.scrollKey`)。**並ぶものが総入れ替えになる場面で変わる**ので、作り直しの鍵にも使う。
    let scrollKey: String
    /// 頭文字(type-select)で見る名前。
    let name: (Row) -> String
    /// ピンチ 1 回ぶんの変化。**View の値を捕まえない**(`welcomeGridPinch`)。
    let resize: (CGFloat) -> Void
    let open: (Row) -> Void
    /// Delete(⌫ / ⌦)。断るときは呼ばれた側が鳴らす。
    let delete: () -> Void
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
    /// 右クリックの相手の枠(HomeContextMenuTargetBorder)。
    @StateObject private var contextHighlight = SidePanelContextMenuHighlight()
    /// 頭文字で選ぶ(type-select)の入力の控え。
    @State private var typeSelect = TypeSelect()

    /// グリッドの外周の余白。
    private var padding: CGFloat { 24 }

    /// グリッドの作り直しの鍵(下の`.id`とマーキーの控えの捨て方の両方が使う)。
    private var gridID: String { "\(scrollKey)-\(cellImageBudget.epoch)" }

    private func columns(in width: CGFloat) -> WelcomeGridColumns {
        WelcomeGridColumns(availableWidth: width, itemWidth: itemWidth, spacing: spacing, padding: padding)
    }

    var body: some View {
        // 列は**スライダーの値ちょうどの幅**で並べる(ユーザー要望 2026-09-13。
        // WelcomeGridColumns参照)。幅はGeometryReaderで取る ―― onGeometryChangeで測った
        // gridSizeは最初のフレームでは0で、1列で描いてから並び直すのが見えてしまう。
        GeometryReader { proxy in
            let columns = columns(in: proxy.size.width)
            ScrollView {
                LazyVGrid(columns: columns.gridItems(alignment: .top), spacing: spacing) {
                    ForEach(rows) { row in
                        cell(row, context(for: row))
                            // 帯の当たり判定に使う矩形を知らせる(MarqueeSelection参照)。
                            .marqueeCell(row.id, in: marquee)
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
                .marqueeSelectable(
                    marquee,
                    isEnabled: true,
                    minimumHeight: gridSize.height,
                    selection: $selection.members,
                    shownIDs: { Set(rows.map(\.id)) },
                    mode: .replacing,
                    onBackgroundClick: {
                        selection.clear()
                        isFocused = true
                    }
                )
                // 作り直しの鍵は2つ。
                //
                // - `epoch` … 画面外セルの保持物をまとめて手放すため(LazyCellImageBudgetの型コメント参照)
                // - `scrollKey` … ライブラリ・コレクションを切り替えたときに、**前のカバーを手放す**
                //   ため。Lazyコンテナは ForEach の中身が総入れ替えになっても前に作ったセルを
                //   解放しない(型コメントと同じ話)ので、切り替えるたびに前の棚のぶんが
                //   `cellImageBudget` に乗ったまま積み上がる。並ぶものが全部変わる場面なので、
                //   ここで作り直して失うものは無い。
                .id(gridID)
            }
            // 本を開いて戻ってきた・コレクションから一覧へ戻ったときは、離れたときの位置から(2026-09-27。HomeScrollMemory)。
            .homeScrollRestoration(state.scrollMemory, key: scrollKey)
        }
        // ピンチで大きさを変える(ユーザー要望 2026-09-13。ページ一覧パネルと同じ操作)。
        .welcomeGridPinch(scrollBox: marquee.scrollBox, onMagnify: resize)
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
        }
        // 並ぶものが総入れ替えになったら、帯が覚えている矩形を捨てる(ライブラリの切り替え・
        // グリッドの作り直し)。**`.id`より外に付けること** ―― 中に付けるとビューごと
        // 作り直されて、変化に気づく前に消える。
        .onChange(of: gridID) { marquee.forgetFrames() }
        // キーは動かない外枠で受ける(セルに焦点を持たせると、Lazy なセルが手放されたときに行き先が消える ――
        // SmartLibraryPane.grid と同じ)。焦点の枠は描かない(選択の枠がある)。
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKey(press)
        }
        // 「編集」▸「すべてを選択」(⌘A)。いま出ているぶんだけ。
        .onCommand(#selector(NSResponder.selectAll(_:))) {
            selection.selectAll(order: rows.map(\.id))
        }
        // 選び直したら(帯・全選択も)、そのままキーが効くようにグリッドへ焦点を移す。
        // 右クリックの「メタデータの編集…」で選び直したときは移さない(インスペクタの題の欄が焦点を取る。2026-09-30)。
        .onChange(of: selection.ids) { _, ids in
            // 左の一覧にキーの行き先が在る間は取らない(左の矢印キーで移ってきたとき)。ただし**帯を引いて選んでいる最中**
            // (マウスのボタンを押したまま選択が変わった)なら取る ―― 左の行を押して入った後に帯で選ぶと、Delete・矢印・⌘A が
            // 左の一覧へ行ったままだった(15 回目のコードレビュー)。
            let isMarqueeing = NSEvent.pressedMouseButtons & 1 != 0
            if !ids.isEmpty, !state.isInspectorTakingFocus(), !state.isCollectionSidebarFocused || isMarqueeing {
                isFocused = true
            }
        }
        // 画面に出たらキーの行き先にする(コレクションへ入った・一覧へ戻った直後から矢印キー・Return・⌘↑ が効くように。
        // Finder がウインドウの一覧に焦点を置くのと同じ)。
        // 左の一覧を矢印キーで動かして入ってきたときは取らない(WelcomeLibraryState.isCollectionSidebarFocused)。
        .onAppear { if !state.isCollectionSidebarFocused { isFocused = true } }
        // 左の一覧で Tab を押した(焦点をこちらへ)。
        .onChange(of: state.collectionContentFocusSerial) { _, _ in isFocused = true }
    }

    private func context(for row: Row) -> HomeShelfCellContext {
        HomeShelfCellContext(
            isSelected: selection.contains(row.id),
            isFocused: isFocused,
            isContextTarget: selection.isContextTarget(
                row.id, highlighted: contextHighlight.highlightedRowID.flatMap(UUID.init(uuidString:))),
            contextHighlight: contextHighlight,
            onClick: { clicked(row) },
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
        )
    }

    // MARK: - クリックとキー(2026-09-27、ホームの操作の統一。HomeGridInteraction)

    /// セルのクリック。ふつうは選び、ダブルクリックで開く(環境設定「クリック 1 回で開く」なら 1 回で開く)。
    private func clicked(_ row: Row) {
        isFocused = true
        switch HomeGridInteraction.currentClickAction(opensWithSingleClick: preferences.homeOpensWithSingleClick) {
        case .open: open(row)
        case .select(let click): selection.click(row.id, click, order: rows.map(\.id))
        case .ignore: break
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let plain = press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
        // Tab は左ペインの一覧へ焦点を移す(ファイルブラウザのツリー ⇄ 一覧と同じ。2026-12-05)。⇧Tab は受けない(標準のキーの
        // 巡回へ渡す。Tab を全部ここで取ると、検索欄やインスペクタの欄へキーで行けなくなる ―― 8 回目のコードレビュー)。
        if press.key == .tab, plain {
            state.requestCollectionSidebarFocus()
            return .handled
        }
        if press.key == .delete || press.key == .deleteForward, plain {
            delete()
            return .handled
        }
        guard let command = HomeGridInteraction.keyCommand(
            key: press.key, characters: press.characters, modifiers: press.modifiers
        ) else { return .ignored }
        let order = rows.map(\.id)
        let columnCount = columns(in: gridSize.width).count
        var target: UUID?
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
            target = selection.jump(kind.gridJump(step: rowsPerPage * columnCount), extending: extending, order: order)
        case .typeSelect(let characters):
            let current = selection.cursor.flatMap { order.firstIndex(of: $0) }
            if let index = typeSelect.match(characters, names: rows.map(name), current: current) {
                selection.select(order[index])
                target = order[index]
            }
        }
        if let index = target.flatMap({ order.firstIndex(of: $0) }) { reveal(row: index / columnCount) }
        return .handled
    }

    /// 実際のセルの高さと、裏の `NSScrollView`(帯の `MarqueeSelection` が控えているもの)。
    ///
    /// **どのセルも同じ高さ**(タイルは札 + 名前 1 行、コレクションの中はカバー + 文字 0〜1 行で、1 つの画面の中では揃う)なので、
    /// 行の位置は「外周の余白 + 行 × (セルの高さ + 行間)」で決まる。セルの高さは作られているセルの矩形から取る(Lazy なので、
    /// 行き先のセルはまだ作られていないことがある)。
    private var measuredRows: (cellHeight: CGFloat, bounds: ScrollViewBounds)? {
        guard let cellHeight = marquee.anyFrame?.height, cellHeight > 0,
              let bounds = ScrollViewBounds(marquee.scrollBox.scrollView)
        else { return nil }
        return (cellHeight, bounds)
    }

    /// 選んだ枠を見える位置へ送る。見えていれば動かさず、はみ出したぶんだけ動かす(スマートライブラリと同じ)。
    private func reveal(row: Int) {
        guard let (cellHeight, bounds) = measuredRows else { return }
        let top = padding + CGFloat(row) * (cellHeight + spacing)
        let bottom = top + cellHeight
        let visibleTop = bounds.position.y
        let visibleBottom = visibleTop + bounds.visibleSize.height
        let target: CGFloat
        if top - padding < visibleTop {
            target = max(0, top - padding)
        } else if bottom + padding > visibleBottom {
            target = bottom + padding - bounds.visibleSize.height
        } else {
            return
        }
        bounds.scroll(to: CGPoint(x: bounds.position.x, y: target))
    }

    /// 1 画面に収まる行の数(PageUp / PageDown)。
    private var rowsPerPage: Int {
        guard let (cellHeight, bounds) = measuredRows else { return 1 }
        return max(1, Int(bounds.visibleSize.height / (cellHeight + spacing)))
    }
}
