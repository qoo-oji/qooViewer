import SwiftUI

/// カーソルを乗せてから環境設定の遅延(AppPreferences.thumbnailHoverPreviewDelay)の後にだけ吹き出しを出す(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B7)。ページ一覧・サイドパネルのページ・「ブックマーク・
/// レイアウトの編集」のページ行・カバーを選ぶ画面の行・書き出しのカバー列が、同じ「待つ Task を持ち、離れたら取り消して閉じる」
/// をそれぞれ書いていたのをまとめた。
///
/// ホバーした瞬間に出さないのは、一覧を縦に通り抜けるだけの動きで次々吹き出しが開くのと、ドラッグで並べ替える掴み始めを
/// 吹き出しが妨げる(ブックマークの編集のページ行。ユーザー報告)のを避けるため。指を置いてすぐ動かすドラッグでは、遅延の間に
/// カーソルが離れて取り消され、吹き出しは出ない。
@MainActor
@Observable
final class DelayedHover {
    var isPresented = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - hovering: カーソルが乗っているか(出してよい条件もここへ畳む)。false なら待ちを取り消して閉じる。
    ///   - canPresent: 待ち終えた時点でまだ出してよいか(書き出しのカバー列: 選ぶ画面を開いていない)。
    func update(hovering: Bool, delayNanoseconds: UInt64, canPresent: @escaping @MainActor () -> Bool = { true }) {
        task?.cancel()
        guard hovering else {
            task = nil
            isPresented = false
            return
        }
        task = Task.after(.nanoseconds(Int64(delayNanoseconds))) { [weak self] in
            guard canPresent() else { return }
            self?.isPresented = true
        }
    }

    func dismiss() {
        task?.cancel()
        task = nil
        isPresented = false
    }
}

/// 拡大プレビューの絵と、それを読んだ解像度。一度読めば同じセルを何度ホバーしても読み直さないよう、セルが `@State` に持つ
/// (素早くホバーを出し入れしたときのちらつき防止)。環境設定「プレビューの大きさ」を上げると読む解像度
/// (AppPreferences.thumbnailHoverPreviewPixelSize)も上がるので、違えば読み直す。
struct PagePreviewImage {
    private(set) var image: CGImage?
    private var pixelSize: CGFloat = 0

    func needsLoad(at pixelSize: CGFloat) -> Bool {
        image == nil || self.pixelSize != pixelSize
    }

    mutating func store(_ image: CGImage, pixelSize: CGFloat) {
        self.image = image
        self.pixelSize = pixelSize
    }

    mutating func reset() {
        image = nil
        pixelSize = 0
    }
}

extension Binding where Value == PagePreviewImage {
    /// 拡大プレビュー用の画像を、まだ無いか**解像度が今の設定と違う**ときだけ読む。読んで控えたときだけその絵を返す。
    ///
    /// 読んだ時点の解像度を覚えておかないと、小さく読んだ画像を大きな枠へ引き伸ばしてぼやけたまま出し続ける
    /// (監査で指摘。PageLoader側のキャッシュは解像度込みのキーなので、古いのはセルの@Stateだけだった)。
    @MainActor @discardableResult
    func load(at pixelSize: CGFloat, _ read: () async -> CGImage?) async -> CGImage? {
        guard wrappedValue.needsLoad(at: pixelSize) else { return nil }
        guard let loaded = await read(), !Task.isCancelled else { return nil }
        wrappedValue.store(loaded, pixelSize: pixelSize)
        return loaded
    }
}

extension PageLocation {
    /// ファイル名の上に添える、本の直下からの相対パスの 1 行。書庫の中のフォルダ・入れ子の書庫の中にある画像は、ファイル名だけでは
    /// どの章のページか分からない(章ごとに001.jpgから振り直されている本では同じ名前が並ぶ)ので、一段弱い見た目で添える
    /// (ユーザー要望)。本の直下の画像では何も出ない。
    @ViewBuilder var folderPathLine: some View {
        if let folderPath {
            Text(folderPath)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

extension View {
    /// 小さいサムネイルの上に一定時間カーソルを乗せたら、拡大した絵とファイル名の吹き出しを出す(DelayedHover)。ページ一覧・
    /// サイドパネルのページ・「ブックマーク・レイアウトの編集」のページ行・書き出しのカバーを選ぶ行で共通(ユーザー要望)。
    ///
    /// - Parameters:
    ///   - preview: 読んだ絵の控え(セルが `@State` に持つ)。
    ///   - isEnabled: ON/OFF の設定(`showThumbnailHoverPreview`)はページ一覧専用で、ほかの画面には効かせない(サイズ調整の無い
    ///     サムネイルでは、拡大が無いと何のページか分からなくなるため。ユーザー指示)。遅延と大きさは共通の設定。
    ///   - onRetained: 絵を控えに持ったときに呼ぶ(一覧の帳簿。LazyCellImageBudget)。
    ///   - read: 絵を読む。引数は吹き出しの枠に合わせた解像度。
    func pageHoverPreview(
        _ preview: Binding<PagePreviewImage>, location: @autoclosure @escaping () -> PageLocation,
        isEnabled: Bool = true, arrowEdge: Edge = .trailing,
        onRetained: @escaping (CGImage) -> Void = { _ in },
        read: @escaping @MainActor (_ pixelSize: CGFloat) async -> CGImage?
    ) -> some View {
        modifier(PageHoverPreview(preview: preview, location: location, isEnabled: isEnabled, arrowEdge: arrowEdge,
                                  onRetained: onRetained, read: read))
    }
}

private struct PageHoverPreview: ViewModifier {
    @Binding var preview: PagePreviewImage
    let location: () -> PageLocation
    let isEnabled: Bool
    let arrowEdge: Edge
    let onRetained: (CGImage) -> Void
    let read: @MainActor (CGFloat) async -> CGImage?
    @State private var hover = DelayedHover()
    @EnvironmentObject private var preferences: AppPreferences

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                hover.update(hovering: hovering && isEnabled,
                             delayNanoseconds: preferences.thumbnailHoverPreviewDelayNanoseconds)
            }
            .popover(isPresented: $hover.isPresented, arrowEdge: arrowEdge) { balloon }
    }

    /// 吹き出しは表示のたびに中身を作り直すので、表示されるたびに読みが走る(読むかどうかは控えが決める)。
    private var balloon: some View {
        let location = location()
        let sideLength = preferences.thumbnailHoverPreviewSideLength
        return VStack(spacing: 8) {
            Group {
                if let image = preview.image {
                    Image.artwork(image)
                } else {
                    DelayedProgressIndicator()
                }
            }
            .frame(width: sideLength, height: sideLength)

            VStack(spacing: 2) {
                location.folderPathLine
                Text(location.fileName)
                    .secondaryNote()
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: sideLength)
            // 2 行に収まらない名前の全体(2026-10-12)。
            .toolTip(location.fullPath)
        }
        .padding(12)
        .task {
            let pixelSize = preferences.thumbnailHoverPreviewPixelSize
            if let loaded = await $preview.load(at: pixelSize, { await read(pixelSize) }) { onRetained(loaded) }
        }
    }
}

extension Image {
    /// 表紙・サムネイルを枠に合わせて描く(縮めても粗く見えない補間で)。`ratio` は絵の比と違う比で描くとき。
    static func artwork(_ image: CGImage, _ mode: ContentMode = .fit, ratio: CGFloat? = nil) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(ratio, contentMode: mode)
    }
}

/// ページの小さな絵。下地は、読み込み中と枠に比率の合わないページ(横長の見開きなど)のときにだけ見える。
/// 大きさと角の切り抜きは呼び出し側が付ける。
struct PageThumbnailImage: View {
    let image: CGImage?
    var cornerRadius: CGFloat = 4
    var base = Color.black.opacity(0.15)
    /// 絵のまわりに残す下地の幅。一覧のセルでは 0(帯を残さない)。
    var margin: CGFloat = 0

    /// このセル高さ(pt)のサムネイルを、ぼやけずに描くのに要するデコード解像度(px)。ページ一覧と進捗バーで共通。
    /// セルの高さ×画面倍率を、120px刻みのバケットへ量子化する(大きさを少し変えるたびに
    /// 別解像度で再デコード・キャッシュが断片化するのを防ぐ)。下限240px(小さいサムネイルと同等)、
    /// 上限720px(ページ一覧の最大セル320pt×2倍=640pxを1段上へ丸めた値)。
    static func pixelSize(forCellHeight height: CGFloat, scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2) -> CGFloat {
        (240...720).clamping((height * scale / 120).rounded(.up) * 120)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius).fill(base)
            if let image {
                Image.artwork(image)
                    .padding(margin)
            } else {
                DelayedProgressIndicator(controlSize: .small)
            }
        }
    }
}
