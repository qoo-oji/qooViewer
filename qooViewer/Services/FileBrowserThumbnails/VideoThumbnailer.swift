import CoreGraphics
import CoreMedia
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// 動画の絵を作る口(改善要望7 段階 7b、2026-09-14。qooLibrary の `VideoThumbnailLoading` を写したもの)。
/// テストは作り物を差し込む(実物は入っている拡張に左右される。自動テストの対象にする実物は、OS のデコーダで直接作る絵だけ)。
nonisolated protocol VideoThumbnailLoading: Sendable {
    /// 長辺 `maxPixelSize` 程度の絵。作れなければ nil。**呼び出し側のアクターの上で重い仕事をしないこと**
    /// (Approachable Concurrency の nonisolated async は呼び出し側のアクターで走る)。
    func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage?
}

/// 動画の絵に関わる判定と上限。
nonisolated enum VideoThumbnailer {
    /// 1 本を待つ上限(秒)。QuickLook の拡張が応答しないと完了が来ないので、ここで `cancel` する。
    static let timeoutSeconds: Double = 8

    /// ディスクキャッシュの鍵に付ける、動画の絵の作り方の世代(`FileBrowserThumbnailKey.ofVideo`)。**作り方を変えたら変える。**
    /// 2: 縦横比を mkv 以外でも合わせる(2026-09-29。それまでの絵は QLMedia の入った機で正方形に伸びていた)。
    /// 本・画像の絵まで作り直させないよう、鍵全体の世代(`FileBrowserThumbnailKey.generation`)は上げない。
    /// 3: AVFoundation で直接作るのを先にし、採る場面を揃える(2026-12-31)。
    static let cacheVariant = "video:3"

    /// 絵にする場面: 10 秒と尺の半分の早いほう。尺が分からなければ先頭。**macOS の標準の動画サムネイルと同じ**
    /// (2026-12-31、尺 1〜300 秒の合成の動画で実測)。冒頭は黒い画面やロゴのことが多い。
    static func pictureTime(duration: CMTime) -> CMTime {
        guard duration.isNumeric, duration.seconds > 0 else { return .zero }
        return CMTime(seconds: min(10, duration.seconds / 2), preferredTimescale: 600)
    }

    /// 動画の名前か。**入っているアプリに左右される**(mkv の `.movie` への準拠は、mkv を扱うアプリがあるときだけ)。
    /// ―― それで困らない: 扱うアプリが無ければ、どのみち絵は作れない。
    static func isVideoFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie)
    }
}

/// `QLThumbnailGenerator` で作る(qooLibrary の `QLVideoThumbnailLoader`)。`AssetVideoThumbnailLoader` が作れなかったときだけ働く。
///
/// ■ mkv は入っている QuickLook 拡張しだい
/// qooLibrary の比較(2026-08): QLVideo 3.x はサムネイルの拡張点を持たず 102 で失敗(だから直接作る ―― `AssetVideoThumbnailLoader`)、QLCodec-mkv は同時に頼むと
/// **別のファイルの絵と入れ替わり、上下も逆**、**QLMedia(App Store)は正しい** ―― ただし要求の大きさへ引き伸ばすので、
/// 縦横比を読んで要求の大きさを合わせる。どれも無ければ mkv は種類のアイコンのまま。
///
/// ■ 縦横比はどの形式でも合わせる(2026-09-29)
/// QLMedia が入っている機では、mp4 / mov を含む**すべての動画**の絵を QLMedia が作り、どれも要求の大きさへ引き伸ばす(実測)。
/// 以前は実体が Matroska のときだけ合わせていたので、ほかの形式は正方形に伸びていた。いまは `VideoDimensionReader` が形式ごとに
/// 表示の縦横を読み、返ってきた絵の比が違えば直す(`VideoThumbnailAspect.corrected` ―― QuickLook が前の伸びた絵を返すことがある)。
/// 縦横が読めない形式(MXF・HEVC の ts・`onMetaData` の無い FLV など)は今までどおり正方形で頼む。
///
/// ■ 実体と拡張子が食い違うファイル
/// `MediaContainerSniffer` で実体を見て、食い違うときだけ `Request.contentType` で宣言し直す。
///
/// ■ `hev1` の HEVC
/// AVFoundation が入口で断るので、どの型を宣言しても作れない。`RetaggedHEVCThumbnailLoader` が引き取る。
nonisolated struct QuickLookVideoThumbnailLoader: VideoThumbnailLoading {
    private struct Preparation: Sendable {
        let size: CGSize
        let contentType: UTType?
        /// 表示の縦横(読めなければ nil)。返ってきた絵の比を確かめるのに使う。
        let displaySize: CGSize?
    }

    @concurrent func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        // 要求の大きさと宣言する型を決める。先頭 16 バイトの判定が「型の宣言し直し」と「縦横の読み方の選択」を兼ねる
        // (拡張子で選ぶと、`.mp4` を名乗る mkv で補正が効かず正方形に潰れた ―― qooLibrary 実測)。
        let probe = await VideoDimensionReader.probe(url)
        let preparation = Self.Preparation(
            size: VideoThumbnailAspect.requestSize(displaySize: probe.displaySize, maxPixelSize: maxPixelSize),
            contentType: probe.container?.contentTypeToDeclare(forFileNamed: url.lastPathComponent),
            displaySize: probe.displaySize
        )
        if Task.isCancelled { return nil }
        guard let thumbnail = await QuickLookThumbnail.generate(
            for: url, size: preparation.size, types: .thumbnail, contentType: preparation.contentType
        )?.image else { return nil }
        // 縮め直しは画素を描く。この関数は `@concurrent` なので、呼び出し側のアクターの外で走る。
        return VideoThumbnailAspect.corrected(thumbnail, displaySize: preparation.displaySize)
    }
}

/// 複数の作り方を順に試し、最初にできた絵を返す。既定は **AVFoundation で直接 → QuickLook → `hev1` の再タグ付け**(2026-12-31)。
///
/// 直接作るのを先にするのは、QLVideo(Media Extensions)と QLMedia(QuickLook 拡張)の両方が入っていれば QLVideo を使うため(ユーザーの
/// 判断)。どれが入っているかは調べず、作れなければ次へ進む。QLMedia が全部の動画を引き伸ばす機でも、OS が読める動画は通らずに済む。
/// 再タグ付けは `hev1` に絞った最小限の代わりの経路で、対象外のファイルはトラックの情報を読むだけで nil を返す。
nonisolated struct CompositeVideoThumbnailLoader: VideoThumbnailLoading {
    /// private にしないのは、既定の並びをテストで確かめるため。
    let loaders: [any VideoThumbnailLoading]

    @concurrent func makeThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        for loader in loaders {
            // 取り消されていたら次を試さない(画面の外へ出たセルの頼みが、代わりの経路のぶんだけ余計に走らないように)。
            if Task.isCancelled { return nil }
            if let image = await loader.makeThumbnail(for: url, maxPixelSize: maxPixelSize) { return image }
        }
        return nil
    }
}

nonisolated extension CompositeVideoThumbnailLoader {
    init() {
        self.init(loaders: [AssetVideoThumbnailLoader(), QuickLookVideoThumbnailLoader(), RetaggedHEVCThumbnailLoader()])
    }
}
