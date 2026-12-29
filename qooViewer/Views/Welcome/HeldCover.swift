import CoreGraphics
import Observation
import SwiftUI

/// 表紙のセルが持つ絵。ライブラリの表紙・スマートライブラリの表紙・表紙の編集が同じ約束で持つ。
///
/// - **最初のフレームから描く**(`shown`、2026-09-27、表示の切り替えの監査): ホームは本を開いている間は捨てられ、戻るとセルは空から
///   作り直される。非同期の読み込みだけに頼ると、絵がメモリに残っていても最初の数フレームは下地が見え、戻るたびに表紙が一斉に
///   「空 → 絵」と点滅した。body でメモリだけを同期で覗けば、最初のフレームから絵が出る。
/// - **出している絵は、新しい絵が届くまで手放さない**(`load`、ユーザー報告 2026-09-13「スライダーで大きさを変えると表紙が一瞬消えて
///   点滅して見える」)。
/// - **同じ絵には同じ `CGImage` を返す**: `makeImage()` も `cropping(to:)` も呼ぶたびに別物を返し、SwiftUI は絵が差し替わったものと
///   みなして描き直す(札の `CollectionTile.SliceCache` と同じ理由)。
///
/// 控えを観測の対象から外してあるのは、body の中で書き換えるため(描き直しを起こさない)。
@MainActor
@Observable
final class HeldCover {
    /// 読んだ絵(切る前。帳簿 `LazyCellImageBudget` にもこちらを数える ―― 切った絵は元の画素を参照するだけ)。
    private(set) var image: CGImage?
    /// `image` の出どころと、読んだ大きさの段。
    @ObservationIgnored private var loaded: (key: String, tier: CGFloat) = ("", 0)
    /// メモリから引いた絵。外れも覚え、鍵と段ごとに 1 度だけ引く。
    @ObservationIgnored private var early: (key: String, tier: CGFloat, image: CGImage?) = ("", 0, nil)
    @ObservationIgnored private var crop: (source: CGImage, aspect: CGFloat, anchor: CoverCropAnchor, result: CGImage)?

    /// 描く絵。読み込みが届く前は `peek`(メモリだけを見る。ディスクに触れないこと)で引いたもの。
    /// - Parameter key: 大きさ以外で絵が変わる要素。
    func shown(_ key: String, tier: CGFloat, peek: () -> CGImage?) -> CGImage? {
        if let image { return image }
        if (early.key, early.tier) != (key, tier) { early = (key, tier, peek()) }
        return early.image
    }

    /// 絵を読む。出どころが同じで持っている絵が今の段以上なら読まない(縮めて描けば足りるうえ、読み直した絵は帳簿に積まれて
    /// グリッドの作り直しを呼び込む)。
    /// - Returns: 読めなかったときだけ false。取り消しは何も変えず true。
    func load(
        _ key: String, tier: CGFloat, onRetained: (CGImage) -> Void = { _ in }, read: () async -> CGImage?
    ) async -> Bool {
        if image != nil, loaded.key == key, tier <= loaded.tier { return true }
        var made: CGImage?
        // メモリから引いた絵があれば、それをそのまま持つ(読み直すと同じ絵の別の `CGImage` が届き、描き直しが 1 回増えるだけ)。
        if image == nil, (early.key, early.tier) == (key, tier) { made = early.image }
        if made == nil {
            made = await read()
            guard !Task.isCancelled else { return true }
        }
        guard let made else { return false }
        onRetained(made)
        image = made
        early.image = nil  // もう描かない(大きい絵に読み直した後も、小さい絵を持ち続けない)
        loaded = (key, tier)
        return true
    }

    /// ファイルブラウザの提供役から絵を読む(スマートライブラリの表紙・インスペクタの表紙)。
    /// - Parameters:
    ///   - kind: 絵の種類(作れない項目は nil)。
    ///   - knownKey: 探したときに記録した鍵。あれば、ネットワークの本でもファイルを読みに行かずに、保存してある表紙が出る。
    /// - Returns: 出せる絵が無いか。取り消されたら nil(印は、代わりに始まった読み込みのもの)。
    func loadThumbnail(
        _ key: String, of entry: FileBrowserEntry, kind: BookThumbnailer.Kind?, tier: CGFloat,
        from thumbnails: FileBrowserThumbnailProvider, savesToDisk: Bool, knownKey: FileBrowserThumbnailKey?,
        onRetained: (CGImage) -> Void = { _ in }
    ) async -> Bool? {
        guard let kind else { return true }
        let isLoaded = await load(key, tier: tier, onRetained: onRetained) {
            await thumbnails.thumbnail(for: entry, kind: kind, pixelSize: tier, savesToDisk: savesToDisk, knownKey: knownKey)?.makeImage()
        }
        return Task.isCancelled ? nil : !isLoaded && image == nil
    }

    /// 絵を捨てる(下地に戻す)。
    func discard() {
        if image != nil { image = nil }
    }

    /// 枠の比 `frameAspect` に合わせて描く絵: 切る(`anchor` の所を残して枠いっぱいに)か、余白の色で塗った枠の中央に収める。枠が
    /// 無い(nil)ならそのまま。枠の大きさと角は呼び出し側が付ける。
    @ViewBuilder
    func artwork(
        _ image: CGImage, in frameAspect: CGFloat?, fit: CoverFit, anchor: CoverCropAnchor, margin: Color
    ) -> some View {
        if let frameAspect {
            // 「向きで切り替える」は表紙ごとに違うので、絵の比で決める(CoverFit.resolved)。
            if fit.resolved(imageAspect: image.aspectRatio, frameAspect: frameAspect) == .crop {
                // 切るのは表示のたび(CoverImageResolver.cropped のコメント)。切った後の端数は .fill と枠で吸収する。
                Image.artwork(cropped(image, to: frameAspect, anchor: anchor), .fill)
            } else {
                // 余白の色が枠の大きさも決める(画像だけだと、枠が収めた画像の大きさに縮む)。
                ZStack {
                    margin
                    Image.artwork(image)
                }
            }
        } else {
            Image.artwork(image)
        }
    }

    /// 切った絵(画素は写さない)。
    func cropped(_ image: CGImage, to aspect: CGFloat, anchor: CoverCropAnchor) -> CGImage {
        if let crop, crop.source === image, crop.aspect == aspect, crop.anchor == anchor { return crop.result }
        let result = CoverImageResolver.cropped(image, to: aspect, anchor: anchor)
        crop = (image, aspect, anchor, result)
        return result
    }
}
