import CoreGraphics
import SwiftUI

/// コレクション1つ分のタイル(改善要望5)。中身のカバーを敷き詰めた角丸の札で、クリックすると
/// その中へ入る。
///
/// ■ 割り付けはライブラリの縦横比で決まる
/// 2:3 なら3列2行で最大6冊、1:1 なら2列2行で最大4冊(CoverAspectRatio.tileColumns)。どちらも
/// **札全体がほぼ正方形になる**組み合わせで、縦横比の指定を別に書かなくても正方形に落ち着く
/// ので、タイルの大きさはスライダーの値(LazyVGridの`.adaptive(minimum:)`)にそのまま従わせられる
/// (計算はCoverAspectRatio.tileColumnsのコメント)。余白と間隔の値はCollectionTileLayoutが持つ
/// ―― 焼いた絵を作る側と表示側で食い違わせないため。
///
/// ■ 絵の出どころは2通り
/// - **焼いた札の絵**(CollectionTileImageStore): 中身のカバーを敷き詰めた1枚を先に作って
///   持っておき、ここではそれを切り分けて並べるだけ。1コレクションにつきファイル読みと復号が
///   1回で済む(セルごとに読むと札100枚で600回になる。あちらの型コメント参照)
/// - **生のセル**(CollectionCoverThumbnail): 抽出待ち・失敗・実体が見つからない本が混じる札は
///   こちら。どれも状態で見た目が変わるもので、絵に焼き込むと状態が伝わらなくなる
///
/// 割り付けはどちらも同じ`grid(cell:)`を通るので、経路が切り替わっても1ptも動かない。
///
/// ■ クリックは「選ぶ」(2026-09-27 から。ホームの操作の統一)
/// クリックの意味は一覧の側(CollectionGridView。`HomeGridInteraction`)が決める ―― ふつうは選び、ダブルクリックで中へ入る。
/// 札の絵も下の名前も同じ 1 つの枠(以前は絵だけが `Button` で、名前を押しても何も起きなかった)。
///
/// ■ 輪郭(すりガラス面の決まりごと)
/// - カバー画像・自前の地を持つ冊数バッジ・選択の印 → 何も付けない
/// - 札の下に置く名前 → `.panelOutlinedContent()`
/// - 選択中を示すアクセント色の枠 → `.panelOutlinedAccent(in:)`(面をアクセント色で
///   塗られると、枠だけが頼りの「選んである」が地に溶けるため)
struct CollectionTile: View {
    let collection: CollectionRow
    /// 表示する本(並び替え済み)。先頭`aspectRatio.tileCellCount`冊だけを描く。
    let items: [CollectionItemRow]
    /// この本の実体が見つかっているか。
    let exists: (CollectionItemRow) -> Bool
    /// いま抽出中か。
    let isExtracting: (CollectionItemRow) -> Bool
    /// この本のカバーで残す位置(本ごとの上書き ?? ライブラリの既定)。
    let cropAnchor: (CollectionItemRow) -> CoverCropAnchor
    /// この本のカバーの絵が差し替わった回数(CollectionStore.coverRevision(for:))。
    let coverRevision: (CollectionItemRow) -> Int
    let coverStore: CollectionCoverStore
    /// 焼いた札の絵の保管庫。
    let tileStore: CollectionTileImageStore
    /// このライブラリのカバーの縦横比。セルの形とここの割り付けの両方がこれで決まる。
    let aspectRatio: CoverAspectRatio
    /// 切って埋めるか、余白を付けて収めるか(ライブラリの設定。CoverFit)。
    let fit: CoverFit
    /// 札の地の色(ライブラリの設定。既定は明暗どちらにも馴染む薄い地)。
    let backgroundColor: Color
    /// タイルの一辺の目安(スライダーの値)。角丸とセルの復号サイズの見積もりに使う。
    let size: CGFloat
    /// 札の下に出す名前の文字の大きさ(pt。環境設定「外観」→「ウェルカム画面」)。
    /// 既定の13ptは、設定にする前の`Text`の既定(macOSの`.body`)そのもの。
    let nameFontSize: CGFloat
    /// 右下の冊数バッジの大きさ(環境設定「外観」→「ウェルカム画面」。CollectionTileBadgeSize)。
    let badgeSize: CollectionTileBadgeSize
    /// 札の下に名前を出すか(インスペクタは絵のすぐ下に自分の見出しを出すので出さない。2026-09-30)。
    let showsName: Bool
    /// 冊数(右下のバッジ)。呼び出し側が控えた値(`CollectionStore.itemCount(in:)`。札ごと・描き直しごとに全冊を数えない ――
    /// 2026-10-05 の効率の監査 B8。段 5 で、関連から数える既定の道を外した)。
    let itemCount: Int
    /// 保持した画像を呼び出し側の帳簿(LazyCellImageBudget)へ伝える。第2引数は
    /// **その1枚が何セル分に相当するか** ―― 焼いた札の絵は1枚で中身のカバー全部を兼ねる。
    let onImageRetained: ((CGImage, Int) -> Void)?
    let isSelected: Bool
    /// 一覧がキーの行き先か(選択の枠の色。検索欄へ移ると灰色 ―― SelectionEmphasisBorder)。
    let isFocused: Bool
    /// 右クリックのメニューの相手か(枠を描く。HomeContextMenuTarget)。
    let isContextTarget: Bool
    /// 札のクリック(意味は一覧が決める)。
    let onClick: () -> Void

    /// コレクション `collection` の札(一覧とインスペクタ)。`context` は一覧の側の状態で、nil(インスペクタ)なら絵だけを出す。
    init(
        _ collection: CollectionRow, in library: LibraryRow, sort: ItemSortOption, size: CGFloat, collectionStore: CollectionStore,
        coverExtractor: CollectionCoverExtractor, layoutStore: LayoutStore, appearance: AppearanceSettings,
        context: HomeShelfCellContext? = nil
    ) {
        self.collection = collection
        // 先頭の数冊だけを控えから引く(札ごとに全冊を並べ直さない。2026-09-27、表示の切り替えの監査。
        // CollectionStore.leadingItems のコメント)。
        items = collectionStore.leadingItems(in: collection, sort: sort, limit: library.coverAspectRatio.tileCellCount)
        exists = { collectionStore.cachedFileExists(for: $0) }
        isExtracting = { coverExtractor.inFlightItemIDs.contains($0.id) }
        cropAnchor = { layoutStore.coverCropAnchor(for: $0, in: library) }
        coverRevision = { collectionStore.coverRevision(for: $0) }
        coverStore = collectionStore.coverStore
        tileStore = collectionStore.tileStore
        aspectRatio = library.coverAspectRatio
        fit = library.coverFit
        backgroundColor = appearance.effectiveCollectionTileBackground
        self.size = size
        nameFontSize = appearance.collectionTileNameFontSize
        badgeSize = appearance.collectionTileBadgeSize
        showsName = context != nil
        itemCount = collectionStore.itemCount(in: collection)
        onImageRetained = context?.onImageRetained
        isSelected = context?.isSelected ?? false
        isFocused = context?.isFocused ?? true
        isContextTarget = context?.isContextTarget ?? false
        onClick = context?.onClick ?? {}
    }

    /// いま持っている焼いた絵。`key`は`CollectionTileImageStore.cacheKey`で、これが
    /// 一致しないもの(比を変えた・本が増えた・大きさを変えた)は使わない。
    private struct LoadedSheet {
        var key: String
        /// 復号サイズを除いた鍵(CollectionTileImageStore.sheetKeyPrefix)。大きさだけが違う
        /// 同じ絵かどうかの判定に使う。
        var sheetPrefix: String
        var image: CGImage
    }
    @State private var loadedSheet: LoadedSheet?
    /// 余白を付けるときの余白の色(環境設定「外観」→「ホーム」→「ライブラリ」)。
    @EnvironmentObject private var appearance: AppearanceSettings

    /// 焼いた絵を切り分けた結果の控え。**参照型**にしてあるのは、bodyの中で埋めても
    /// ビューの再評価を起こさないため(`@State`の値をbodyから書き換えることはできない)。
    ///
    /// ■ なぜ控えるのか(ユーザー報告 2026-09-10「サイドパネルの表示・非表示でウインドウ全体が
    /// 軽く明滅する」)
    /// `CGImage.cropping(to:)`は画素をコピーしない代わりに、呼ぶたびに**別のオブジェクト**を
    /// 返す。bodyのたびに切り直すと、SwiftUIから見て`Image`の中身が毎回すり替わったことになり
    /// 描き直しになる。しかもContentViewはサイドパネルのホバー表示に`.animation(_:value:)`を
    /// **ウインドウ全体へ**掛けているので、その差し替えがアニメーションの対象になり、カーソルを
    /// 端へ近づけるたびに画面中の札がまとめてクロスフェードしていた(実測: 1回の表示/非表示で
    /// 札104枚のbodyが再評価され、セル624枚を切り直していた)。同じオブジェクトを返せば
    /// SwiftUIは「変わっていない」と判断して何も描き直さない。
    private final class SliceCache {
        private var key: String?
        private var sheet: CGImage?
        private var slices: [CGImage] = []

        func slices(forKey key: String, sheet: CGImage, aspectRatio: CoverAspectRatio) -> [CGImage] {
            // 鍵が同じでも、いったんメモリから落ちて復号し直した絵は別のオブジェクトになる。
            if self.key == key, let cached = self.sheet, cached === sheet { return slices }
            var made: [CGImage] = []
            made.reserveCapacity(aspectRatio.tileCellCount)
            for index in 0..<aspectRatio.tileCellCount {
                guard let slice = sheet.cropping(to: CollectionTileLayout.cellRect(
                    index: index, inImageOfSize: (sheet.width, sheet.height), aspectRatio: aspectRatio
                )) else { break }
                made.append(slice)
            }
            self.key = key
            self.sheet = sheet
            self.slices = made
            return made
        }
    }
    @State private var sliceCache = SliceCache()

    /// セル1つの実寸の見積もり(復号サイズの上限にだけ使う。実際の割り付けはGridが決める)。
    private var cellWidth: CGFloat {
        CollectionTileLayout.cellWidth(tileWidth: size, aspectRatio: aspectRatio)
    }

    /// 札の角丸。選択の枠も同じ形で描く。
    private var cornerRadius: CGFloat { size * 0.08 }

    var body: some View {
        VStack(spacing: 6) {
            artwork

            if showsName {
                Text(collection.name)
                    .font(.system(size: nameFontSize))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .panelOutlinedContent()
            }
        }
        // 絵と名前の間の隙間も札のうち(押し損じで余白のクリック = 選択の解除にならないように)。
        .contentShape(Rectangle())
        .onTapGesture(perform: onClick)
        .toolTip(collection.name)
    }

    private var artwork: some View {
        // 注文書と鍵はここで1度だけ組み立てて、描画と`.task`の両方へ渡す(指紋の計算を
        // bodyの中で二重に走らせない)。
        let request = tileImageRequest
        let key = request.map { CollectionTileImageStore.cacheKey($0, pixelSize: sheetPixelSize) }
        // 読み直しの鍵には、中身のカバーが**状態を変えずに**差し替わった回数も入れる
        // (CollectionStore.coverRevisionByItemIDのコメント参照)。焼いた絵そのものの鍵
        // (key)には入れない ―― 差し替えた側が古い絵を捨て終えてから知らせるので、同じ鍵で
        // 読み直せば新しい絵が焼かれる。
        let taskKey = key.map { "\($0)#\(revisionToken)" } ?? "live"
        // いま描く焼いた絵。**ちょうどの大きさが無ければ、同じ絵の別の大きさでつなぐ。**
        //
        // ■ なぜつなぐのか(ユーザー報告 2026-09-13「スライダーで大きさを変えると、グリッドの中の
        // 表紙が一瞬消えて再描写される(点滅したように見える)」)
        // 札の大きさが復号サイズの段をまたぐと鍵が変わる。以前はその瞬間にこの関数がnilを返し、
        // 札は**生のセル**(CollectionCoverThumbnail)へ落ちていた。生のセルは自前の`@State`が
        // 空から始まるので、`.task`が届くまで下地だけが見え、届くと焼いた絵へ戻る ―― これが
        // 「1枚絵として持っているはずなのに消える」の正体。同じ絵を少し粗い/細かいまま拡大縮小して
        // 描き、ちょうどの大きさが届いたら差し替えれば、何も消えない。
        var sheet: CGImage?
        if let request, let key {
            if let loadedSheet, loadedSheet.key == key {
                sheet = loadedSheet.image
            } else if let hit = tileStore.cachedImage(forKey: key) {
                // グリッドが作り直された直後(LazyCellImageBudget.epoch)は@Stateが空から始まる。
                // メモリに残っていれば`.task`の到着を待たずにここで描けるので、絵がいったん消えて
                // から出てくる、というちらつきが出ない(CollectionTileImageCacheの型コメント参照)。
                sheet = hit
            } else {
                // 同じ絵の、**大きさを問わない**復号済みの1枚(メモリにあるぶんだけ、同期で)。
                // ちょうどの大きさが届くまでのつなぎに使う(MemoryLRUCache.mostRecentのコメント)。
                let prefix = CollectionTileImageStore.sheetKeyPrefix(request)
                sheet = loadedSheet?.sheetPrefix == prefix ? loadedSheet?.image : tileStore.memoryCache.mostRecent(withPrefix: prefix)
            }
        }
        return Group { [sheet] in
            if let request, let key, let sheet {
                // 切り分けは控えから取る(SliceCacheの型コメント参照)。ここで毎回切り直すと、
                // サイドパネルの表示・非表示のたびに画面中の札が描き直しになる。
                let slices = sliceCache.slices(forKey: key, sheet: sheet, aspectRatio: aspectRatio)
                let cells = request.cells
                // 焼いた絵から切り出した1セル。`CGImage.cropping(to:)`は元画像を参照する部分画像を
                // 作るだけで、画素のコピーは起きない(CoverImageResolver.cropped(_:to:anchor:)と同じ)。
                //
                // 余白を付ける表紙(`fit` を表紙の比で解決して `.pad`。「向きで切り替える」なら表紙ごとに違う)では、セルには画像がセルいっぱいに引き伸ばして焼いてあるので
                // (CollectionTileImageRequest.fit)、元の比へ戻して枠の中央に描き、周りを余白の色で塗る(CollectionCoverThumbnail と同じ見た目)。
                grid { index in
                    if index < cells.count, index < slices.count {
                        let shape = RoundedRectangle(
                            cornerRadius: CollectionCoverThumbnail.cornerRadius(forWidth: cellWidth),
                            style: .continuous
                        )
                        if fit.resolved(imageAspect: CGFloat(cells[index].coverAspect), frameAspect: aspectRatio.value) == .pad {
                            appearance.effectiveCollectionCoverMargin
                                .aspectRatio(aspectRatio.value, contentMode: .fit)
                                .overlay {
                                    Image.artwork(slices[index], ratio: CGFloat(cells[index].coverAspect))
                                }
                                .clipShape(shape)
                        } else {
                            Image.artwork(slices[index], ratio: aspectRatio.value)
                                .clipShape(shape)
                        }
                    } else {
                        emptyCell
                    }
                }
            } else {
                grid { index in
                    if index < items.count {
                        let item = items[index]
                        CollectionCoverThumbnail(
                            item: item,
                            coverStore: coverStore,
                            aspectRatio: aspectRatio,
                            anchor: cropAnchor(item),
                            fit: fit,
                            displayWidth: cellWidth,
                            exists: exists(item),
                            isExtracting: isExtracting(item),
                            coverRevision: coverRevision(item),
                            onImageRetained: { onImageRetained?($0, 1) }
                        )
                    } else {
                        emptyCell
                    }
                }
            }
        }
            .padding(CollectionTileLayout.padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(alignment: .bottomTrailing) {
                BookCountBadge(count: itemCount, size: badgeSize).padding(6)
            }
            // 選択中の枠。印だけだと、札が小さいときにどれを選んだのか一目で分からない。
            .overlay {
                SelectionEmphasisBorder(
                    shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), isFocused: isFocused
                )
                .opacity(isSelected ? 1 : 0)
            }
            // 右クリックの相手の枠(常に置いたまま色だけ変える ―― HomeContextMenuTarget)。
            .overlay {
                TargetBorder(
                    shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), isTarget: isContextTarget
                )
            }
            .panelOutlinedAccent(
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                isEnabled: isSelected
            )
            .contentShape(Rectangle())
            // 焼いた絵の読み込み。鍵が変われば(比・並び・切り出す位置・大きさが変わった)
            // 読み直す。焼いた絵を使えない札では鍵がnilで、何もしない。
            .task(id: taskKey) {
                guard let request, let key else {
                    if loadedSheet != nil { loadedSheet = nil }
                    return
                }
                if let hit = tileStore.cachedImage(forKey: key) {
                    adopt(hit, key: key, request: request)
                    return
                }
                let image = await tileStore.image(for: request, pixelSize: sheetPixelSize)
                guard !Task.isCancelled else { return }
                guard let image else {
                    // 焼けなかった(カバーのファイルが消えている等)。生のセルで描く。
                    if loadedSheet != nil { loadedSheet = nil }
                    return
                }
                adopt(image, key: key, request: request)
            }
    }

    // MARK: - 割り付け

    /// 割り付けは焼いた絵でも生のセルでも同じ。
    private func grid<Cell: View>(@ViewBuilder cell: @escaping (Int) -> Cell) -> some View {
        Grid(
            horizontalSpacing: CollectionTileLayout.cellSpacing,
            verticalSpacing: CollectionTileLayout.cellSpacing
        ) {
            ForEach(0..<aspectRatio.tileRows, id: \.self) { row in
                GridRow {
                    ForEach(0..<aspectRatio.tileColumns, id: \.self) { column in
                        cell(row * aspectRatio.tileColumns + column)
                    }
                }
            }
        }
    }

    /// 枠を埋めきらないぶんは、同じ大きさの空きとして残す(詰めて並べると、冊数によって
    /// 札の中の割り付けが変わり、一覧が揃って見えない)。
    private var emptyCell: some View {
        Color.clear
            .aspectRatio(aspectRatio.value, contentMode: .fit)
    }

    // MARK: - 焼いた札の絵

    /// この札を1枚の絵として焼けるか。焼けるならその注文書。
    ///
    /// 抽出待ち(スピナー)・失敗(形式バッジ)・実体が見つからない(淡く描く)が1つでも
    /// 混じっていたら焼かない ―― どれも状態で見た目が変わるもので、絵にしてしまうと
    /// 状態が変わったことが伝わらなくなる。棚が育ちきった後はほとんどの札が焼ける側に入る。
    private var tileImageRequest: CollectionTileImageRequest? {
        guard !items.isEmpty else { return nil }
        var cells: [CollectionTileImageRequest.Cell] = []
        cells.reserveCapacity(items.count)
        for item in items {
            guard item.coverState == .ready, exists(item) else { return nil }
            // 余白を付けるときは、表示側が元の比へ戻して描く(artwork)。比が分からない本は生のセルで描く。
            if fit.resolved(imageAspect: CGFloat(item.coverAspect), frameAspect: aspectRatio.value) == .pad,
               item.coverAspect <= 0 { return nil }
            cells.append(
                .init(itemID: item.id, anchor: cropAnchor(item), coverAspect: item.coverAspect)
            )
        }
        return CollectionTileImageRequest(
            collectionID: collection.id, aspectRatio: aspectRatio, fit: fit, cells: cells
        )
    }

    /// 焼いた絵を復号する最大辺(画素)。
    ///
    /// 焼いてあるのは一番大きく表示したとき(320pt)の画素数なので、それより小さい札では
    /// そのぶん縮めて復号する。スライダーを動かすたびに鍵が1ptごとに変わると、ドラッグ中に
    /// 復号し直しが延々と走るので量子化する。
    ///
    /// 刻みは128px(以前は32px)。焼いた絵の長辺は600px弱なので、全域でも5段で済む。32px刻みでは
    /// ドラッグ1回で十数回の読み直しになり、そのたびに帳簿(LazyCellImageBudget)へ積まれて
    /// グリッドの作り直しまで呼び込んでいた(ユーザー報告 2026-09-13「点滅して見える」の一因)。
    private var sheetPixelSize: Int {
        let sheet = CollectionTileLayout.sheetPixelSize(aspectRatio)
        let referenceCellWidth = CGFloat(CollectionTileLayout.cellPixelSize(aspectRatio).width)
        let scale = min(1, cellWidth * CollectionTileLayout.referenceScale / referenceCellWidth)
        let needed = CGFloat(max(sheet.width, sheet.height)) * scale
        let step = Self.sheetPixelSizeStep
        return max(step, Int((needed / CGFloat(step)).rounded(.up)) * step)
    }

    private static let sheetPixelSizeStep = 128

    /// 中身のカバーの差し替え回数をまとめた文字列(読み直しの鍵に入れる。artwork参照)。
    private var revisionToken: String {
        items.prefix(aspectRatio.tileCellCount).map { String(coverRevision($0)) }.joined(separator: ".")
    }

    private func adopt(_ image: CGImage, key: String, request: CollectionTileImageRequest) {
        loadedSheet = LoadedSheet(
            key: key, sheetPrefix: CollectionTileImageStore.sheetKeyPrefix(request), image: image
        )
        // 帳簿へ渡すのは焼いた絵**1枚だけ**。セルはこの1枚を参照する部分画像で、実際に
        // 確保されている画素はこの1枚ぶんだから(LazyCellImageBudget)。数えるセル数は
        // 中身のぶん(tileCellCount)にする ―― 1枚=1セルと数えると、下限セル数に届くまでに
        // 何画面ぶんも溜め込むことになる。
        onImageRetained?(image, aspectRatio.tileCellCount)
    }
}

/// 冊数バッジ(コレクションの札・スマートライブラリの束)。自前の塗り地を持つので輪郭(panelOutlinedContent)は付けない
/// (すりガラス面の決まりごとの例外側)。
///
/// **白い縁を付ける**(ユーザー要望 2026-09-13)。地は半透明の黒なので、暗いカバーの上に載るとカプセルの形が溶けて、数字だけが
/// 浮いて見えていた。縁は地の反対色で、カバーの明暗によらず形が読める。明暗の外観で色を変えない ―― 地と文字の色が外観で
/// 変わらない部品なので、縁も合わせて固定にする。
struct BookCountBadge: View {
    let count: Int
    let size: CollectionTileBadgeSize

    var body: some View {
        Text(verbatim: "\(count)")
            .font(.system(size: size.fontSize))
            .monospacedDigit()
            .padding(.horizontal, size.horizontalPadding)
            .padding(.vertical, size.verticalPadding)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: size.borderWidth))
            .foregroundStyle(Color.white)
    }
}
