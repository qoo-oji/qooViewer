import SwiftUI
import AppKit
import CoreGraphics
import Combine

/// ページのサムネイル一覧画面(cooViewerの「一覧表示画面」に相当)。
/// クリックでそのページへジャンプする。
///
/// 以前は独立したシート(.sheet)として表示し、「閉じる」ボタンか並び順を反転するボタンを
/// ツールバーに持っていたが、ユーザー要望により「閉じる」ボタンと並び替え機能を廃止し、
/// 代わりにビューア画面(このパネルの外側)をクリックすると閉じるようにした。そのため
/// シートではなくViewerView.mainZStack内の1レイヤーとして重ねて表示する形に変更し
/// (ViewerView.applySheets/mainZStackのコメント参照)、閉じる操作は`@Environment(\.dismiss)`
/// ではなく`isPresented`(呼び出し元のshowThumbnailGrid)を直接falseにする形にしている。
///
/// パネル自体の大きさは、以前は5列表示に必要な幅だけに留めていた(ユーザー要望)が、その後の
/// 要望(サムネイルのサイズを変えたい・パネルまでの余白を設定したい)により、画像表示領域から
/// 環境設定の余白(上下・左右の%)を引いた大きさになった(bodyのコメント参照)。ビューア画面
/// いっぱいを覆う透明な背景レイヤーは、このビュー自身ではなくViewerView.mainZStack側
/// (ThumbnailGridBackdropView)が担当し、「パネルの外側=ビューア画面のどこをクリックしても
/// 閉じる」を実現している。
struct ThumbnailGridView: View {
    @ObservedObject var viewModel: ViewerViewModel
    @Binding var isPresented: Bool
    /// サムネイルの右クリック →「画像をエクスポート」で呼ぶ処理(ユーザー要望)。
    /// 書き出しの実装はViewerViewが持っているため、ページ番号を渡すクロージャとして受け取る。
    var onExportPage: ((Int) -> Void)?
    /// サムネイルの右クリック →「このページをブックマークに追加/削除」(ユーザー要望)。
    /// onExportPageと同じ理由で、実装を持つViewerViewからクロージャとして受け取る。
    var onToggleBookmark: ((Int) -> Void)?

    /// パネル本体(背景のマテリアルを持つ矩形)のスクリーン座標系でのフレームを報告する。
    /// ViewerViewが「パネルの外側をクリックしたら閉じる」判定に使う。以前はViewerView側で
    /// このビュー全体の.backgroundとして取っていたが、パネルが余白を含む領域いっぱいに
    /// 広がる構成(bodyのGeometryReader参照)になったため、パネル本体に直接付ける必要がある。
    var onPanelScreenFrameChange: (CGRect) -> Void = { _ in }
    /// 列の数が決まった・変わったときに知らせる(ViewerView が矢印キーの上下の行き先に使う。2026-09-27)。
    var onColumnCountChange: (Int) -> Void = { _ in }
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings

    private static let contentPadding: CGFloat = 16

    /// ホイールでのスクロール量を自前で決めるために掴んでおく、裏のNSScrollView
    /// (ScrollViewAccessor参照)。参照型の入れ物にしてあるのは、NSEventモニタの
    /// クロージャから常に最新の値を読む必要があるため(ViewerViewの同名の入れ物と同じ)。
    @State private var scrollGeometryBox = ScrollGeometryBox()
    /// 開いたときに今のページの行を見せ終えたか(`revealInitially`)。終えるまでグリッドは透明(先頭を描いてから跳ぶのを見せない)。
    @State private var didInitialReveal = false
    /// `revealInitially` の試し直しが次の周回に積まれている(入口が 2 つあるので、試し直しの列を 1 本にする)。
    @State private var isInitialRevealScheduled = false
    /// 前の周回で測った中身の高さ(`revealInitially` が、並べ終えたかを見る)。
    @State private var lastInitialRevealContentHeight: CGFloat = -1

    /// セルが@Stateに保持したサムネイル・プレビューの合計量の帳簿。LazyVGridは画面外へ
    /// 出たセルの保持物を解放しないため、予算(256MB)を超えたらグリッドを`.id(epoch)`で
    /// 作り直してまとめて解放する(仕組みと実測の詳細はLazyCellImageBudgetの型コメント参照)。
    /// 作り直してもScrollViewは残るのでスクロール位置は保たれ、画面内のセルだけが
    /// 読み直される(多くはgridThumbnailCacheから即座に復元される)。
    var cellImageBudget = LazyCellImageBudget.ViewState(byteBudget: 256 * 1024 * 1024, memoryUsageRole: .pageListCells)

    /// サムネイルの枠の縦横比(PageAspectSampler。ページ一覧とプログレスバーで同じ決め方)。
    @State private var pageAspect = PageAspectSampler()
    private var effectiveCellAspect: CGFloat { pageAspect.aspect }

    /// 利用できる幅に何列入るか。サムネイルのサイズと横の間隔(どちらも環境設定)から決める。
    ///
    /// 経緯: 最初は`GridItem(.adaptive(minimum: 120))`で幅に応じた自動列数、次にユーザー要望で
    /// 「リサイズのたびに折り返し位置が変わって迷う」ため5列×120pt固定(パネル幅もそこから逆算)
    /// になり、その後さらに「サムネイルのサイズをスライダーで変えたい。段数はそれに合わせて
    /// 自動で変わってほしい」という要望で現在の形になった。列数はサイズ・間隔・パネル幅
    /// (=画像表示領域から環境設定の余白を引いたもの)から決まるので、ウインドウをリサイズ
    /// すれば変わりうる点は、2番目の要望と相反するが、3番目の要望を優先した。
    /// サムネイル1枚の一辺(pt)。環境設定の値を、スライダーが許す範囲へ収めてから使う。
    ///
    /// スライダー経由では範囲外になりようがないが、UserDefaultsを直接書き換えられていた場合に
    /// 0が入ると、列数(FixedGridColumns)の割り算が0除算になり`Int(nan)`で**実行時トラップする**
    /// (レイアウトが崩れるだけでは済まない)。RecentFilesStore.maxCountが保存件数を
    /// 同じように読み出し時にクランプしているのと同じ考え方。
    private var cellSize: CGFloat {
        CGFloat(AppearanceSettings.thumbnailGridCellSizeRange.clamping(appearance.thumbnailGridCellSize))
    }

    /// サムネイル同士の横の間隔(pt)。負の値を弾くためにクランプする(理由はcellSizeと同じ)。
    private var horizontalSpacing: CGFloat {
        let range = AppearanceSettings.thumbnailGridSpacingRange
        return CGFloat(
            range.clamping(appearance.thumbnailGridHorizontalSpacing)
        )
    }

    var body: some View {
        // パネルの大きさは「画像表示領域から、環境設定の余白(上下・左右それぞれ片側の%)を
        // 引いた残り」。列数はその幅から自動で決まる(FixedGridColumns)。
        // このビュー自身は画像表示領域いっぱいに広がり、パネル本体をその中央に置く。
        GeometryReader { geometry in
            let hMargin = geometry.size.width * CGFloat(appearance.thumbnailGridHorizontalMarginPercent) / 100
            let vMargin = geometry.size.height * CGFloat(appearance.thumbnailGridVerticalMarginPercent) / 100
            let panelWidth = max(geometry.size.width - hMargin * 2, 120)
            let panelHeight = max(geometry.size.height - vMargin * 2, 120)
            let cellHeight = cellSize
            let cellWidth = cellHeight * effectiveCellAspect
            let gridPixelSize = PageThumbnailImage.pixelSize(forCellHeight: cellHeight)
            let grid = FixedGridColumns(
                availableWidth: panelWidth, itemWidth: cellWidth, spacing: horizontalSpacing, padding: Self.contentPadding,
                scrollerWidth: 0
            )
            let count = grid.count
            // alignment: .top を明示する。GridItemの既定(.center)のままだと、キャプションが
            // 1行のセル(本の直下に置かれた画像。相対パスの行が出ない)だけが行の中で上下中央に
            // 置かれ、**そのセルのサムネイルだけが下にずれて見える**(ユーザー報告)。
            // 上端を揃えれば、キャプションの行数が違ってもサムネイルは必ず一直線に並ぶ。
            let columns = grid.gridItems(alignment: .top)
            // 固定幅の列はLazyVGridの先頭(左)から詰められるので、グリッド自体の幅を列数ぶんに
            // 絞ってから中央に置く(そうしないと右側だけ余る)。
            let gridWidth = grid.contentWidth

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    (Text("Page List (Total ") + Text("\(viewModel.pageCount)") + Text(" pages)"))
                        .font(.headline)
                        .panelOutlinedContent()
                    Spacer(minLength: 8)
                    // サムネイルのサイズをその場で変えるスライダー(ユーザー要望)。値は環境設定と
                    // 共通(AppPreferences.thumbnailGridCellSize)なので、次回以降も引き継がれる。
                    Image(systemName: "photo")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .panelOutlinedContent()
                    Slider(
                        value: $appearance.thumbnailGridCellSize,
                        in: AppearanceSettings.thumbnailGridCellSizeRange
                    )
                    .frame(width: 140)
                    .controlSize(.small)
                    .accessibilityLabel(Text("Thumbnail Size"))
                    // つまみは白く、明るい面の上ではほとんど見えない。文字と同じ輪郭は
                    // 使えない(つまみの落ち影までにじむ)ので、部品ごと薄い溝に収める
                    // (panelControlWellのコメント参照)。
                    .panelControlWell()
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .panelOutlinedContent()
                    // 拡大プレビューのON/OFF(ユーザー要望)。環境設定「外観」→「ページ一覧」の
                    // 「カーソルを合わせたら拡大プレビューを表示」とまったく同じ値
                    // (AppPreferences.showThumbnailHoverPreview)で、どちらから変えても即座に
                    // 両方へ反映される。読みながら切り替えたい設定なので、その場に口を出す。
                    //
                    // サムネイルサイズの3部品(小さいアイコン・スライダー・大きいアイコン)の
                    // **右**に置く(ユーザーの指示)。あの3つで1つのまとまりなので、間に
                    // 割り込ませず外側へ出してある。
                    //
                    // 見出しは画面に出さず、ツールチップだけにする(ユーザーの指示)。
                    // 隣のスライダーも同じで、この行に文字を増やさず部品だけを並べる形に
                    // 揃っている。ラベル自体はToggleに持たせたまま`.labelsHidden()`で
                    // 隠すので、読み上げには従来どおり文言が伝わる。
                    //
                    // 面の塗りつぶし対策は`.panelControlWell()`。スイッチはONのとき
                    // アクセントカラーで塗られ、つまみは白い部品なので、文字と同じ輪郭は
                    // 掛けられない(つまみの落ち影までシルエットに含まれてにじむ)。
                    // 隣のスライダーとまったく同じ理由・同じ対処になる
                    // (panelControlWellのコメント参照)。
                    Toggle(isOn: $appearance.showThumbnailHoverPreview) {
                        Text("Show Preview")
                    }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .toolTip("Show Preview")
                    .panelControlWell()
                }
                .padding()

                ScrollView {
                    // 右クリックメニューの文言(追加/削除)を決めるためのページ番号の集合。
                    // **ここで一度だけ組む。** `.contextMenu`の中身はセルの本体評価の一部として
                    // 組み立てられる(SidePanelContextMenuHighlightの型コメント参照)ため、
                    // セルごとにviewModel.bookmarksを走査すると、ページ数×ブックマーク数の
                    // 走査が描画のたびに走る。
                    let bookmarkedPageIndices = Set(viewModel.bookmarks.map(\.pageIndex))
                    // 帳簿の下限セル数: 画面内に収まりうるセル数(列数×見えている行数+先読み分)の
                    // 3倍。これ未満で作り直すと、画面内ぶんの読み直しだけで再び予算へ達して
                    // 作り直しがループしかねない(LazyCellImageBudgetの型コメント参照)。
                    let rowHeight = gridRowHeight
                    let visibleCellEstimate = count * (Int((panelHeight / max(rowHeight, 1)).rounded(.up)) + 2)
                    let minimumCellCount = max(visibleCellEstimate * 3, 64)
                    LazyVGrid(columns: columns, spacing: CGFloat(appearance.thumbnailGridVerticalSpacing)) {
                        ForEach(0..<viewModel.pageCount, id: \.self) { index in
                            Button {
                                viewModel.jump(toPageIndex: index)
                                isPresented = false
                            } label: {
                                ThumbnailCell(
                                    viewModel: viewModel, index: index,
                                    // 番号の指すページと補正・画像の向き(2026-11-23)が変わったら読み直す(ThumbnailCell.contentID。監査 V-9)。
                                    contentID: viewModel.book.pages.indices.contains(index)
                                        ? "\(viewModel.book.pages[index].id)|\(viewModel.isContrastCorrectionEnabled)"
                                            + "|\(viewModel.pageRotation(atIndex: index).map(String.init) ?? "-")" : "",
                                    // 見開きで2ページとも表示しているときは、2枚とも枠で
                                    // 囲む(ViewerViewModel.partnerPageIndex参照)。
                                    isCurrent: index == viewModel.currentIndex
                                        || index == viewModel.partnerPageIndex,
                                    cellWidth: cellWidth, cellHeight: cellHeight, pixelSize: gridPixelSize,
                                    onAspectMeasured: { aspect in
                                        // 複数ページの中央値でこの本のページ比率を決める
                                        // (先頭だけ横長のカバー等に引きずられないため)。
                                        pageAspect.record(aspect, pageCount: viewModel.pageCount)
                                    },
                                    onRetainedImage: { image in
                                        cellImageBudget.note(retaining: image, minimumCellCount: minimumCellCount)
                                    }
                                )
                            }
                            .buttonStyle(.plain)
                            // 右クリックの内容はサイドパネルのページモード・本の中身ブラウザと
                            // 完全に同じ(ユーザー要望。PageContextMenuItems参照)。
                            .contextMenu {
                                if viewModel.book.pages.indices.contains(index) {
                                    PageContextMenuItems(
                                        page: viewModel.book.pages[index],
                                        bookSourceURL: viewModel.book.sourceURL,
                                        onExport: onExportPage.map { export in { export(index) } },
                                        isBookmarked: bookmarkedPageIndices.contains(index),
                                        // シークレットウインドウ・その場限りの本ではグレーアウト。
                                        allowsBookmarking: !viewModel.skipsPersistence,
                                        // 置き場所の無い本(StackNest の本)では Finder などで示さない。
                                        allowsRevealing: viewModel.book.hasBrowsableLocation,
                                        onToggleBookmark: onToggleBookmark.map { toggle in { toggle(index) } }
                                    )
                                }
                            }
                        }
                    }
                    // 保持量が予算を超えたらグリッドごと作り直して、画面外セルが抱えた
                    // サムネイル・プレビューをまとめて解放する(cellImageBudgetのコメント参照)。
                    .id(cellImageBudget.epoch)
                    .frame(width: gridWidth)
                    .frame(maxWidth: .infinity)
                    .padding(Self.contentPadding)
                    // ホイール1ノッチあたりのスクロール量を環境設定に従わせるために、裏の
                    // NSScrollViewを控えておく(homeGridWheelScroll)。
                    // **ScrollViewの内側**(スクロールされる中身)に置くこと。外側に付けると、
                    // 祖先をたどってもNSScrollViewには行き当たらない(ViewerViewの
                    // 同じアクセサの取り付け位置と同じ理由。実際にここで一度間違えて、
                    // ホイールの設定が効かずAppKitの既定のスクロールだけが起きていた)。
                    .background(ScrollViewAccessor(onResolve: { scrollView in
                        scrollGeometryBox.scrollView = scrollView
                        // 開いたら今のページの行を見せる(2026-11-29、利用者の点検の依頼 ―― 以前は開くたびに先頭から表示し、
                        // 今のページが画面の外にあっても動かさなかった)。
                        if scrollView != nil { revealInitially(columns: count) }
                    }))
                }
                // 今のページの行を見せ終えるまで隠す(開くたびに作られるので、最初の 1 フレームは先頭が描かれる)。
                .opacity(didInitialReveal ? 1 : 0)
            }
            .frame(width: panelWidth, height: panelHeight)
            .onChange(of: count, initial: true) { _, newValue in
                onColumnCountChange(newValue)
                #if DEBUG
                registerDebugProbe(columns: newValue)
                #endif
            }
            // 矢印キーで表示中のページが動いたら、そのページの行を中央に保つ(2026-09-27、監査 32 ―― ViewerView のキーのモニタが動かす。
            // 2026-11-29 から、見えていても中央へ。届く所に収めるので、先頭・末尾の近くでは動かない。reveal(index:columns:))。
            .onChange(of: viewModel.currentIndex) { reveal(columns: count) }
            // パネルの背景の濃さと重ね色は環境設定「外観」に従う(ユーザー要望)。
            // 既定値では従来の .background(.regularMaterial, in:) と同じ描画になる。
            .panelSurfaceBackground(
                appearance.pageListSurfaceStyle,
                material: .regularMaterial,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
            .contentShape(Rectangle())
            .onTapGesture {
                isPresented = false
            }
            // 余白を右クリックしたら「調整…」(ユーザー要望。ツールバー・プログレスバー・
            // サイドパネルの帯と同じ扱い)。飛び先は環境設定「外観」画面の「ページ一覧」
            // セクション。**左クリックで閉じる上の.onTapGestureとは競合しない** ――
            // TapGestureが拾うのは左クリックだけで、右クリックはこのメニューが受け取る。
            // このパネルには「隠す」設定が無いので、メニューは「調整…」の1項目だけになる
            // (理由はViewerPanelPart.pageListのコメント参照)。
            .panelPartContextMenu(for: .pageList)
            .background(ViewFrameReporter(in: .screen, onChange: onPanelScreenFrameChange))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                // 裏の NSScrollView がまだ見つかっていなくても、試し直しの末に必ず見せる(revealInitially)。
                DispatchQueue.main.async { revealInitially(columns: count) }
            }
            // ホイール1ノッチで「設定した行数」ぶん動かし、ピンチでサムネイルの大きさ(環境設定・上のスライダーと同じ値)を変える。どちらも
            // ホームのグリッドと同じ部品。ビューアの側のモニタは、ページ一覧の表示中は素通しする(ViewerView.installScrollMonitor)。
            .homeGridWheelScroll(
                scrollBox: scrollGeometryBox, distancePerNotch: gridRowHeight * CGFloat(appearance.thumbnailGridWheelScrollRows)
            )
            .welcomeGridPinch(
                scrollBox: scrollGeometryBox, resizing: appearance, \.thumbnailGridCellSize, in: AppearanceSettings.thumbnailGridCellSizeRange
            )
        }
    }

    /// 行の高さ(行間込み)。並んだ中身の高さから割り出す(列数・行数とパディングから。行はどれも同じ高さ)。中身がまだ並んで
    /// いなければ見積もり(gridRowHeight)。
    private func rowPitch(bounds: ScrollViewBounds, columns: Int) -> CGFloat {
        let rows = (viewModel.pageCount + max(1, columns) - 1) / max(1, columns)
        let spacing = CGFloat(appearance.thumbnailGridVerticalSpacing)
        let measured = (bounds.contentSize.height - Self.contentPadding * 2 + spacing) / CGFloat(max(rows, 1))
        return rows > 0 && measured > spacing ? measured : gridRowHeight
    }

    /// 今のページの行の、並んだ中身の中での上端・下端と、行の間隔。
    private func currentRow(bounds: ScrollViewBounds, columns: Int) -> (top: CGFloat, bottom: CGFloat, pitch: CGFloat) {
        let pitch = rowPitch(bounds: bounds, columns: columns)
        let top = Self.contentPadding + CGFloat(viewModel.currentIndex / max(1, columns)) * pitch
        return (top, top + pitch - CGFloat(appearance.thumbnailGridVerticalSpacing), pitch)
    }

    /// 開いた直後に、今のページの行を見せる(2026-11-29)。**見えていればそのまま、見えていなければ縦の中央へ**(端の行は届く所まで。
    /// ファイルブラウザ・サイドパネルの移動と同じ決まり)。中身がその行まで並ぶ高さになるのを待ってから動かす(LazyVGrid の高さは
    /// 作った直後は決まっていない)。待ちきれなければ届く所まで動かして見せる(隠したままにしない)。
    private func revealInitially(columns: Int, attempt: Int = 0) {
        // 試し直しが待っている間の別の入口(onAppear と裏の NSScrollView が見つかったとき)は、その試し直しに任せる。
        guard !didInitialReveal, attempt > 0 || !isInitialRevealScheduled else { return }
        guard let bounds = ScrollViewBounds(scrollGeometryBox.scrollView), bounds.visibleSize.height > 0 else {
            retryInitialReveal(columns: columns, attempt: attempt)
            return
        }
        let (top, bottom, pitch) = currentRow(bounds: bounds, columns: columns)
        // 今のページの行を縦の中央に(届く所まで ―― 先頭の近くでは動かない。開いている間のページ送りと同じ。2026-11-29、利用者の指示)。
        let centered = (0...bounds.maxY).clamping((top + bottom) / 2 - bounds.visibleSize.height / 2)
        // 見せてよい: 行が並んでいて、見えきっていて、中央(届く所)から半行以内。中身の高さの見積もりが伸びるたびに中央の位置も少し
        // 動くので、ぴったり一致を待つと試し直しが続いて透明の時間が延びる(2026-11-29 のレビュー)。
        let visibleTop = bounds.position.y
        let isLaidOut = bottom <= bounds.contentSize.height - Self.contentPadding + 0.5
        let isFullyVisible = top >= visibleTop - 0.5 && bottom <= visibleTop + bounds.visibleSize.height + 0.5
        // 中身の高さが前の周回から変わっていない(並べ終えた)ことも条件にする: 作った直後の見積もりは小さく、末尾の行まで
        // 「見えている」と出てしまう(実機: 最後のページで、見積もりの小さいうちに見せて、伸びた後に行が外れていた)。
        let isStable = abs(bounds.contentSize.height - lastInitialRevealContentHeight) < 0.5
        lastInitialRevealContentHeight = bounds.contentSize.height
        if isLaidOut, isFullyVisible, isStable, abs(visibleTop - centered) <= pitch / 2 {
            didInitialReveal = true
            return
        }
        // 中身がまだその行まで並んでいなければ次の周回で。並んでいれば、中央へ寄せた位置(端の行は届く所まで ―― scroll が収める)へ。
        // 以前は「中央へ寄せた位置まで届くか」で待ったので、末尾近くの行(中央まで寄せられない)では試し直しを使い切るまで透明だった
        // (2026-11-29 のレビュー)。
        if bottom > bounds.contentSize.height - Self.contentPadding + 0.5, attempt < 20 {
            retryInitialReveal(columns: columns, attempt: attempt)
            return
        }
        let target = (top + bottom) / 2 - bounds.visibleSize.height / 2
        bounds.scroll(to: CGPoint(x: bounds.position.x, y: target))
        // LazyVGrid の中身の高さは見積もりで、動かした先の行が並ぶと伸びることがある(実機: 最後のページで、動かした後に中身が伸び、
        // 行が下に外れたまま残った)。次の周回で中央(届く所)にいるか確かめ、ずれていれば寄せ直す(いればそこで見せる)。
        retryInitialReveal(columns: columns, attempt: attempt)
    }

    private func retryInitialReveal(columns: Int, attempt: Int) {
        guard attempt < 20 else {
            // 待ちきれなかった: 今の寸法で届く所まで動かしてから見せる(何もせずに見せると、今のページが画面の外のまま)。
            reveal(columns: columns)
            didInitialReveal = true
            return
        }
        isInitialRevealScheduled = true
        DispatchQueue.main.async {
            isInitialRevealScheduled = false
            revealInitially(columns: columns, attempt: attempt + 1)
        }
    }

    /// 開いている間にページが動いたら(矢印キー)、今のページの行を**縦の中央に保つ**(届く所まで。2026-11-29、利用者の指示 ―― 以前は
    /// 外れたら最小限で、送り続けると今のページが下端に張り付いた。実機: 0.85 の位置で止まった)。先頭の近くでは中央まで寄せられない
    /// ので動かない。
    private func reveal(columns: Int) {
        guard let bounds = ScrollViewBounds(scrollGeometryBox.scrollView), bounds.visibleSize.height > 0 else { return }
        let (top, bottom, _) = currentRow(bounds: bounds, columns: columns)
        if let y = PanelListScrollTracker.Metrics(bounds).offsetToReveal(top: top, bottom: bottom, mode: .keepCentered) {
            bounds.scroll(to: CGPoint(x: bounds.position.x, y: y))
        }
    }

    #if DEBUG
    /// 制御口へ、今のページの行の見え方を答える(DebugScrollProbes)。行の高さは並んだ中身の高さから割り出す。
    private func registerDebugProbe(columns: Int) {
        let padding = Self.contentPadding
        DebugScrollProbes.register("pageListPanel") { [weak viewModel, weak box = scrollGeometryBox, weak appearance] in
            guard let viewModel, let appearance, let scrollView = box?.scrollView, scrollView.window != nil,
                  let bounds = ScrollViewBounds(scrollView) else { return nil }
            let columns = max(1, columns)
            let rows = max(1, (viewModel.pageCount + columns - 1) / columns)
            let spacing = CGFloat(appearance.thumbnailGridVerticalSpacing)
            let pitch = (bounds.contentSize.height - padding * 2 + spacing) / CGFloat(rows)
            let top = padding + CGFloat(viewModel.currentIndex / columns) * pitch
            var result = DebugScrollProbes.geometry(scrollView, target: (top, top + pitch - spacing)) ?? [:]
            result["currentIndex"] = viewModel.currentIndex
            result["columns"] = columns
            return result
        }
    }
    #endif

    // MARK: - ホイール1ノッチあたりのスクロール量(ユーザー要望)

    /// グリッド1行分の高さ(pt)。サムネイルの高さ + キャプション + 行間。
    ///
    /// 実測ではなく見積もりである。実測しようとすると、行の高さはLazyVGridが決めた
    /// あとでしか分からず、そのときには既にホイールイベントを処理し終えている。
    /// 見積もりで十分なのは、この値の用途が「1ノッチで何行ぶん動かすか」という
    /// **ユーザーが感覚で決める量**だからで、数pxの誤差はそのまま設定値の微差に埋もれる。
    /// キャプションの高さは、SwiftUIの標準的な行間(フォントサイズの約1.3倍)と、
    /// セル内VStackのspacing(4pt)から求めている。
    private var gridRowHeight: CGFloat {
        let captionHeight: CGFloat = appearance.thumbnailGridCaptionStyle == .none
            ? 0
            : appearance.thumbnailGridCaptionFontSize.estimatedLineHeight + 4
        return cellSize + captionHeight
            + CGFloat(appearance.thumbnailGridVerticalSpacing)
    }
}

/// オーバーレイ表示するパネル(ページ一覧・「情報を見る」)の背後に敷く、ビューア画面
/// いっぱいの透明なレイヤー。パネルの外側へ漏れたクリックを受け止め、背後のツールバーや
/// ページ送りが誤って反応しないようにする。
///
/// ■ `isPresented`を渡すかどうかで役割が変わる
/// 渡した場合は「外側をクリックしたら閉じる」層になる(「情報を見る」パネルはこちら。
/// 従来どおりの挙動)。渡さない場合はクリックを受け止めるだけで何もしない層になる。
///
/// ページ一覧は後者を使う。閉じる条件が「画像表示領域のクリックだけ」に限定された
/// (ツールバー・プログレスバーのクリックでは閉じない)ため、このレイヤーのタップ
/// ジェスチャーでは条件を表現できないためである。ページ一覧を閉じる判定は
/// ViewerView.installThumbnailGridDismissMonitorIfNeededがスクリーン座標で行う。
///
/// なお、ページ一覧の表示中にツールバーをクリックしても何も起きない(このレイヤーが
/// 受け止めて終わる)のは意図した挙動である。パネルを出したまま背後のページを送れて
/// しまうほうが分かりにくい。
struct ThumbnailGridBackdropView: View {
    var isPresented: Binding<Bool>?

    var body: some View {
        Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .onTapGesture {
                isPresented?.wrappedValue = false
            }
    }
}

/// グリッドの1セル。あえて `@ObservedObject` にせず素の参照として `viewModel` を持つ。
/// ページ一覧は数十〜数百セル並ぶことがあり、`@ObservedObject` で ViewerViewModel 全体を
/// 購読してしまうと、どこか1セルのサムネイル読み込みが完了するたびに
/// (@Publishedプロパティの更新経由で)画面内の全セルが再描画対象になってしまう。
/// ここでは各セルが自分専用の `@State` で結果を保持し、`.task(id:)` で1回だけ非同期取得することで、
/// 再描画がそのセル自身に閉じるようにしている。
private struct ThumbnailCell: View {
    let viewModel: ViewerViewModel
    let index: Int
    /// このセルの絵の中身を決めるもの(ページの識別子と補正の有無)。セルは番号で並ぶ(`ForEach(0..<pageCount)`)ので、除外・並べ替え・
    /// 補正の切り替えで番号の指すページや絵が変わったときは、これが変わる ―― 読み直しの `.task(id:)` に入れる(2026-10-04、監査 V-9。
    /// 以前は番号と解像度だけで、キャプションは新しいのに絵は古いページのまま残った)。
    let contentID: String
    let isCurrent: Bool
    /// サムネイル枠の大きさ(pt)。高さがAppPreferences.thumbnailGridCellSize、幅はその
    /// cellAspectRatio倍(以前は120×120の正方形固定)。
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    /// このセルのサムネイルをデコードする解像度(px)。セルの大きさに追従する(ぼやけ対策)。
    let pixelSize: CGFloat
    /// 読み込めた画像の実寸から測った縦横比(幅/高さ)を、最初の1回だけ親へ知らせる。
    var onAspectMeasured: (CGFloat) -> Void = { _ in }
    /// このセルが@Stateに画像(サムネイル・拡大プレビュー)を保持したことを親へ知らせる。
    /// 親はLazyCellImageBudgetで合計量を数え、予算超過でグリッドを作り直す
    /// (LazyVGridは画面外セルの保持物を解放しないため。詳細は同型コメント参照)。
    var onRetainedImage: (CGImage) -> Void = { _ in }
    @EnvironmentObject private var preferences: AppPreferences
    /// 外観タブの設定。本のウインドウではそのウインドウの揃い(ノーマル/シークレット。ContentView が渡す)。
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var image: CGImage?
    /// `image` と `preview` がどの中身の絵か(`contentID`)。中身が変わったら、別のページの絵は出さずに読み直す。
    @State private var loadedContentID: String?

    /// 拡大プレビュー用の画像(ポップオーバーの枠に合わせた解像度。ViewerViewModel.loadPreviewImage参照)。
    @State private var preview = PagePreviewImage()

    var body: some View {
        VStack(spacing: 4) {
            // 枠が実際のページ比率(effectiveCellAspect)に合っているので、通常ページでは画像が枠いっぱいに収まり、
            // 下地は見えなくなる(左右のプレースホルダが消える)。
            PageThumbnailImage(image: image)
            .frame(width: cellWidth, height: cellHeight)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    // 枠の色は環境設定「外観」で選べる(ユーザー要望)。既定の「アクセントカラー」は
                    // 従来と同じ Color.accentColor に解決される(AppPreferences.
                    // effectiveCurrentPageBorderColor参照)。
                    .stroke(isCurrent ? appearance.effectiveCurrentPageBorderColor : Color.clear, lineWidth: 3)
            )
            .pageHoverPreview($preview, location: location, isEnabled: appearance.showThumbnailHoverPreview,
                              onRetained: onRetainedImage) { _ in await viewModel.loadPreviewImage(at: index, isHovered: true) }
            // サムネイルの下に何を書くかは環境設定「外観」で選ぶ(ユーザー要望:
            // ページ番号のみ/ファイル名/表示なし)。「表示なし」のときは`Text`自体を
            // 置かないので、VStackのspacingぶんの隙間も消え、サムネイルだけが詰まって並ぶ。
            if let caption {
                VStack(spacing: 1) {
                    // ファイル名表示のとき、書庫の中のフォルダ・入れ子の書庫の中にある画像は
                    // 本の直下からの相対パスも添える(ユーザー要望。ファイル名だけでは、章ごとに
                    // 001.jpgから振り直されている本でどの章のページか区別できないため)。
                    // ページ番号表示のときと、本の直下にある画像のときはnilで、従来どおり1行。
                    if let captionFolderPath {
                        Text(captionFolderPath)
                            .font(.system(size: appearance.thumbnailGridCaptionFontSize * 0.85))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(caption)
                        // 大きさも環境設定から(既定の11ptは、従来使っていた.caption2の実寸と同じ)。
                        .font(.system(size: appearance.thumbnailGridCaptionFontSize))
                        // ユーザー報告: .secondary(グレー)だと、サムネイル一覧パネルの背景
                        // (.regularMaterial)上では視認性が悪い。白固定にして見やすくする。
                        .foregroundStyle(.white)
                        // ファイル名はページ番号と違って長くなりうる。セルの幅で頭打ちにし、
                        // 中央を省略する(先頭と末尾のほうが見分けに使えるため)。
                        // 番号のときも同じ指定で問題ない(折り返しようがない短さのため)。
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                // 文字だけに輪郭を掛ける(すぐ上のサムネイルは画像なので対象外 ――
                // 掛けると画像の縁に色が回ってしまう)。この文字は白のベタ書きなので、
                // 明るい面では輪郭が無いと完全に消える。
                .panelOutlinedContent()
                .frame(maxWidth: cellWidth)
                // セルの幅に収まりきらず省略された相対パスも、ここで全体を確かめられるように
                // する(ページ番号表示のときは、キャプションからは分からないファイル名と
                // 居場所がツールチップだけで分かることになる)。
                .toolTip(location.fullPath)
            }
        }
        // セルの大きさ(pixelSize)が変わったら、その解像度で読み直す(スライダーで拡大したときに
        // ぼやけないように)。idにpixelSizeを含めることで、サイズ変更時に.taskが再実行される。
        .task(id: "\(index)-\(contentID)-\(Int(pixelSize))") {
            // 中身が変わった(別のページ・補正違い)なら、古い絵とプレビューを捨てる。解像度だけの違いなら出したまま読み直す。
            if loadedContentID != contentID {
                if loadedContentID != nil {
                    image = nil
                    preview.reset()
                }
                loadedContentID = contentID
            }
            image = await viewModel.loadGridThumbnail(at: index, maxPixelSize: pixelSize)
            if let image, image.height > 0 {
                onAspectMeasured(image.aspectRatio)
            }
            if let image {
                onRetainedImage(image)
            }
            // 環境設定「表示中のサムネイルの拡大画像を先読み」: 見えているセルのプレビュー画像を
            // 先にデコードしておく(PageLoaderのメモリキャッシュに載るので、プレビューが即座に
            // 出る)。LazyVGridは画面内のセルしか作らないため「表示中」に自然と限定される。
            if preferences.preloadThumbnailGridPreviews, appearance.showThumbnailHoverPreview,
               !Task.isCancelled {
                let loaded = await $preview.load(at: preferences.thumbnailHoverPreviewPixelSize) {
                    await viewModel.loadPreviewImage(at: index, isHovered: false)
                }
                if let loaded { onRetainedImage(loaded) }
            }
        }
    }

    /// サムネイルの下に書く文字。環境設定が「表示なし」ならnil(呼び出し側はTextごと省く)。
    private var caption: String? {
        switch appearance.thumbnailGridCaptionStyle {
        case .pageNumber: return "\(index + 1)"
        case .fileName: return location.fileName
        case .none: return nil
        }
    }

    /// キャプションのファイル名の上に添える相対パス。ページ番号表示のときは出さない。
    private var captionFolderPath: String? {
        guard appearance.thumbnailGridCaptionStyle == .fileName else { return nil }
        return location.folderPath
    }

    /// このページの本の中での居場所(ファイル名 + 書庫内フォルダ/入れ子書庫の相対パス。
    /// PageRef.location(inBookAt:)参照)。
    private var location: PageLocation { viewModel.book.location(ofPageAt: index) }
}


