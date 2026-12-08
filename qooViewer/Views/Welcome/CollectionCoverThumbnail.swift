import CoreGraphics
import SwiftUI

/// コレクションのカバー画像1枚分のセル(改善要望5)。コレクションのタイル(札の中の小さな枠)と
/// コレクションの中(スライダーで大きさを変えられる一覧)、そしてメタデータ編集シートの
/// プレビューが、すべて同じこの部品を使う。
///
/// ■ 縦横比とトリミング
/// 枠の比は**ライブラリごと**に 2:3 か 1:1 を選べる(CoverAspectRatio)。保存してあるカバーは
/// **切っていない**ので、比が合わないぶんは表示のたびにここで切る
/// (CoverImageResolver.cropped(_:to:anchor:)。なぜ保存時ではなく表示時なのかもそちらのコメント)。
/// どこを残すかは呼び出し側が解決済みの`anchor`で渡す(本ごとの上書き → ライブラリの既定)。
///
/// 切ったうえでなお端数が出るぶんは`.scaledToFill()`で埋める ―― 一覧としては、比の違う画像が
/// 背の高さをばらつかせるより、同じ大きさの札が整然と並ぶほうが目的(どの本かを見分ける)に適う。
///
/// ライブラリの「形の合わせ方」が「余白を付ける」(`fit == .pad`、ユーザー要望 2026-09-24)なら切らない。セルの枠の
/// 大きさはそのままで、画像を枠の中央へ縦横比を保って収め、足りない側を余白の色(環境設定「外観」→「ホーム」→「ライブラリ」の
/// 「余白の色」、既定は白)で塗る。枠ごと塗って角丸も枠に掛けるので、表紙は枠の形のカードに見える(最初は余白を透明にして
/// いたが、横長の表紙を縦長の枠に収めても地が透けるだけで縦長に見えなかった。利用者の報告)。
///
/// ■ 状態の描き分け
/// - `.pending`(まだ抽出していない): 薄い地だけ。抽出中(`isExtracting`)ならスピナーを重ねる
/// - `.failed`(壊れている・実体が見つからない): 灰色の地 + 形式バッジ。何の本かは分かる
/// - `.ready`: カバー画像
/// 実体が見つからない本(`exists == false`)は、状態に関わらず全体を淡く描く。
///
/// ■ 輪郭(すりガラス面の決まりごと)
/// カバー画像そのものは輪郭を付けない側なので、この部品に`.panelOutlinedContent()`は掛けない
/// (CLAUDE.mdの表参照)。ただし**絵が出ていないセルは別**で、次の3つを手当てしてある
/// (ユーザー指示で実測 2026-09-10。以前は「形式バッジは自前の地を持つから何も要らない」と
/// 書いてあったが、あの地は`Color.secondary.opacity(0.15)`しかなく地になっていなかった ――
/// 面を白100%で塗ると、下地もバッジもスピナーも画素がまっ白に消え、カバーが並んでいる場所に
/// 何も無いように見えていた。カバー下の名前は既定で出さない設定なので手がかりもゼロ)。
/// - 下地(絵が無いとき) → `.panelOutlinedFrame(in:)`でセルの縁を1本引く
/// - 形式バッジ         → `.panelControlWell()`(文字ごと消えるので、反対色の溝に載せる)
/// - スピナー           → `.panelControlWell()`(輪郭が使えない部品。スライダーと同じ扱い)
struct CollectionCoverThumbnail: View {
    /// セルの角丸。選択中の枠(CollectionDetailView)も同じ形で描くため、ここを正典にする。
    static func cornerRadius(forWidth width: CGFloat) -> CGFloat {
        max(2, width * 0.03)
    }

    let item: CollectionItemValue
    let coverStore: CollectionCoverStore
    /// 枠の縦横比(このカバーが属するライブラリの設定)。
    let aspectRatio: CoverAspectRatio
    /// 比が合わないときに残す位置。呼び出し側が「本ごとの上書き ?? ライブラリの既定」を
    /// 解決して渡す(この部品はDBを見ない)。
    var anchor: CoverCropAnchor = .center
    /// 切って埋めるか、余白を付けて収めるか、向きで切り替えるか(ライブラリの設定)。この表紙に実際に使うのは
    /// `effectiveFit`(`.byOrientation` を表紙の比で解決したもの)。余白を付けるなら`anchor`は使わない。
    var fit: CoverFit = .crop
    /// 表示上の幅(pt)。復号する画素数の上限を決めるためだけに使う(枠の大きさはレイアウトが
    /// 決める)。CollectionCoverStore.image(for:maxPixelSize:)のコメント参照。
    let displayWidth: CGFloat
    /// 本の実体が見つかっているか(CollectionStore.cachedFileExists)。
    var exists: Bool = true
    /// いまカバーを抽出中か(CollectionCoverExtractor.inFlightItemIDs)。
    var isExtracting: Bool = false
    /// カバーの絵が差し替わった回数(CollectionStore.coverRevision(forItemID:))。状態が`.ready`のまま
    /// 絵だけが変わったときに読み直すための鍵。
    var coverRevision: Int = 0
    /// 保持した画像の大きさを呼び出し側の帳簿(LazyCellImageBudget)へ伝える。
    var onImageRetained: ((CGImage) -> Void)?

    @EnvironmentObject private var appearance: AppearanceSettings

    @State private var image: CGImage?
    /// いま持っている絵を、どの復号サイズの段(decodeTier)で読んだか。
    @State private var loadedTier = 0
    /// その絵のcontentKey。比・位置・絵が変わったら大きさに関わらず読み直す。
    @State private var loadedContentKey = ""
    /// `.task` が届く前に、メモリキャッシュから同期で引いた絵(`FirstFrameImage`)。
    @State private var firstFrame = FirstFrameImage()

    /// 作り直した直後のセルが最初のフレームから描く絵の控え(2026-09-27、表示の切り替えの監査)。
    ///
    /// ホームは本を開いている間は捨てられ、戻るとこのセルは `image == nil` から作り直される。以前は非同期の `.task`
    /// (`@concurrent` の `cachedImage`)しか絵を持ってこなかったので、**絵がメモリに残っていても**最初の数フレームは下地だけが
    /// 見え、戻るたびに表紙が一斉に「空 → 絵」と点滅していた。body でメモリキャッシュだけを同期で覗けば(ディスクには触れない。
    /// `CollectionCoverStore.memoryCachedImage`)、最初のフレームから絵が出る(棚の札の `CollectionTile.sheetImage` と同じ手)。
    /// 引いた結果(外れも)は鍵ごとに 1 度だけ ―― 切り出した `CGImage` は呼ぶたびに別物になり、body のたびに切ると SwiftUI が
    /// 絵の差し替えとみなして描き直す。`@State` の値ではなく参照型に持つのは、body の中で書き換えるため(描き直しは起こさない)。
    private final class FirstFrameImage {
        var key = ""
        /// 切る前の画像(帳簿へ渡す。`loadImage` のコメント)と、描く画像。
        var source: CGImage?
        var drawn: CGImage?
    }

    /// この表紙に実際に使う合わせ方(`.crop` か `.pad`)。比は抽出したときに控えてある(CollectionItem.coverAspect)。
    private var effectiveFit: CoverFit {
        fit.resolved(imageAspect: CGFloat(item.coverAspect), frameAspect: aspectRatio.value)
    }

    /// 描く絵。`.task` が届く前はメモリキャッシュから同期で引いたもの(`FirstFrameImage`)。
    private var displayedImage: CGImage? {
        if let image { return image }
        guard item.coverState == .ready else { return nil }
        let tier = decodeTier
        let key = "\(contentKey)|\(tier)"
        if firstFrame.key != key {
            let hit = coverStore.memoryCachedImage(
                for: item.id, revision: coverRevision, maxPixelSize: Self.decodePixelSize(forTier: tier)
            )
            firstFrame.key = key
            firstFrame.source = hit
            firstFrame.drawn = hit.map(drawnImage(from:))
        }
        return firstFrame.drawn
    }

    /// 読んだ画像から、描く画像を作る(余白なら切らない。切るのは`CGImage.cropping(to:)`なので画素は写さない)。
    private func drawnImage(from loaded: CGImage) -> CGImage {
        effectiveFit == .pad ? loaded : CoverImageResolver.cropped(loaded, to: aspectRatio.value, anchor: anchor)
    }

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: Self.cornerRadius(forWidth: displayWidth), style: .continuous
        )
        let shownImage = displayedImage
        // 絵が出ているか。出ていないセルだけ縁を引く(型コメントの「輪郭」参照)。
        let hasArtwork = item.coverState == .ready && shownImage != nil
        return ZStack {
            switch item.coverState {
            case .ready:
                if let image = shownImage {
                    if effectiveFit == .pad {
                        // 余白の色で枠いっぱいを塗る(これが枠の大きさも決める ―― 画像だけだと、ZStackが収めた画像の大きさに
                        // 縮み、セルの大きさがばらつく)。
                        appearance.effectiveCollectionCoverMargin
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    }
                } else {
                    placeholder(Color.primary.opacity(0.06))
                }
            case .pending:
                placeholder(Color.primary.opacity(0.06))
                if isExtracting {
                    ProgressView()
                        .controlSize(.small)
                        // 輪郭が使えない部品なので、反対色の溝に載せる(panelControlWell参照)。
                        .panelControlWell()
                }
            case .failed:
                placeholder(Color.primary.opacity(0.12))
                FormatBadgeView(bookID: item.bookID)
                    // バッジ自身の地は15%しかなく、面を文字色で塗ると文字ごと消える
                    // (型コメントの「輪郭」参照)。溝はバッジと一緒に縮める。
                    .panelControlWell()
                    // 小さいセルではバッジがはみ出すので、収まらないときは黙って消す。
                    .fixedSize()
                    .scaleEffect(min(1, displayWidth / 60))
            }
        }
        .aspectRatio(aspectRatio.value, contentMode: .fit)
        .clipShape(shape)
        // 絵が無いセルの縁。面を文字色で塗ってもセルの在りかが分かるようにする。
        .panelOutlinedFrame(in: shape, isEnabled: !hasArtwork)
        .opacity(exists ? 1 : 0.35)
        // 読み直しの契機。抽出のやり直し(カバーの変更)はcoverStatusをいったん.pendingへ
        // 戻してから.readyにするので状態を鍵に含め、状態を変えずに絵だけ差し替わったときの
        // ためにcoverRevisionも含める。比と位置と合わせ方は**切り直し**が要るので含める(歯車で比を
        // 変えた瞬間に、抽出を待たずに一覧が変わるのはこのため)。復号サイズの段は、スライダー・
        // ピンチで大きくしたときに粗いまま引き伸ばさないため(decodeTierのコメント参照)。
        .task(
            id: "\(item.id.uuidString)-\(item.coverStatus)-\(coverRevision)-\(aspectRatio.rawValue)-\(anchor.rawValue)-\(effectiveFit.rawValue)-\(decodeTier)"
        ) {
            await loadImage()
        }
    }

    private func placeholder(_ color: Color) -> some View {
        Rectangle().fill(color)
    }

    private func loadImage() async {
        guard item.coverState == .ready else {
            if image != nil { image = nil }
            loadedTier = 0
            return
        }
        // **表示中の絵は、新しい絵が届くまで手放さない**(ユーザー報告 2026-09-13「スライダーで
        // 大きさを変えると表紙が一瞬消えて点滅して見える」)。ここでnilへ戻すと、読み直しの
        // 間だけ下地が見える。
        //
        // 大きさだけが変わった(比・位置・絵は同じ)ときは、**小さくする方向では読み直さない。**
        // 持っている絵を縮めて描けば足りるうえ、読み直した画像は帳簿(LazyCellImageBudget)に
        // 積まれていくので、ドラッグのたびに往復するとグリッドの作り直しを呼び込み、
        // 結局そこで絵が消える。
        let tier = decodeTier
        let key = contentKey
        if image != nil, loadedContentKey == key, tier <= loadedTier { return }
        // 最初のフレームのためにメモリから同期で引いた絵があれば、それをそのまま持つ(`FirstFrameImage`。読み直すと同じ絵の
        // 別の `CGImage` が届き、描き直しが 1 回増えるだけ)。
        if image == nil, firstFrame.key == "\(key)|\(tier)", let source = firstFrame.source, let drawn = firstFrame.drawn {
            onImageRetained?(source)
            image = drawn
            loadedTier = tier
            loadedContentKey = key
            return
        }
        // アプリで 1 つのメモリキャッシュを通す(CollectionCoverStore.memoryCache のコメント)。戻ってきた・作り直した一覧は
        // ディスクを読まずに埋まる。
        let loaded = await coverStore.cachedImage(
            for: item.id, revision: coverRevision, maxPixelSize: Self.decodePixelSize(forTier: tier)
        )
        guard !Task.isCancelled else { return }
        guard let loaded else {
            image = nil
            return
        }
        // 帳簿へは**切る前**の画像を渡す。CGImage.cropping(to:)が返すのは元画像を参照する
        // 部分画像で、実際に確保されている画素は切る前のぶんだから(LazyCellImageBudget)。
        onImageRetained?(loaded)
        image = drawnImage(from: loaded)
        loadedTier = tier
        loadedContentKey = key
    }

    /// 大きさ以外で絵が変わる要素(読み直しの鍵から復号サイズの段を除いたもの)。
    private var contentKey: String {
        "\(item.id.uuidString)-\(coverRevision)-\(aspectRatio.rawValue)-\(anchor.rawValue)-\(effectiveFit.rawValue)"
    }

    /// 復号する画素数の上限。Retinaぶんを見込んで実寸の2倍を要求する。切って捨てるぶんの
    /// 見込みは`CoverImageResolver.decodePixelSize`が持つ(焼いた札の合成と同じ見積もりを
    /// 使うため。あちらのコメント参照)。
    private var decodeMaxPixelSize: CGFloat {
        CoverImageResolver.decodePixelSize(
            croppedWidth: displayWidth * 2, targetAspect: aspectRatio.value,
            imageAspect: CGFloat(item.coverAspect), fit: effectiveFit
        )
    }

    /// 復号サイズを**段**に丸めたもの(1段 = 256px)。
    ///
    /// スライダー・ピンチで大きさを連続的に変えると必要な画素数も連続的に変わるが、1pxごとに
    /// 読み直すとドラッグ中ずっと復号が走る。保存してあるカバーは長辺768pxまで
    /// (CollectionCoverStore.maxPixelSize)なので、256px刻みなら全域でも数段で済む。
    private var decodeTier: Int {
        max(1, Int((decodeMaxPixelSize / Self.decodeTierStep).rounded(.up)))
    }

    private static let decodeTierStep: CGFloat = 256

    private static func decodePixelSize(forTier tier: Int) -> CGFloat {
        CGFloat(tier) * decodeTierStep
    }
}
