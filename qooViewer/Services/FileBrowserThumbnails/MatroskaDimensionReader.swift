import CoreGraphics
import Foundation

/// Matroska(EBML)の先頭だけを読み、映像トラックの**表示の縦横**を取り出す(改善要望7 段階 7b、
/// 2026-09-14。qooLibrary の同名の型を写したもの)。`DisplayWidth` / `DisplayHeight` があればそれ、無ければ
/// `PixelWidth` / `PixelHeight`(2026-09-29: 画素が正方形でない mkv ―― 720×480 を 16:9 で見せる DVD 由来のもの ―― は
/// 画素数の比では横に詰まった絵になった。使うのは比だけなので、表示の単位は「不明」以外なら問わない)。
///
/// ■ なぜ要るのか
/// mkv の絵を作れる QuickLook 拡張のうち、qooLibrary の実測で採用できたのは QLMedia だけで、QLMedia は**要求した大きさへ
/// そのまま引き伸ばして**返す(正方形を頼めば正方形に潰れる)。そこで動画の縦横比を先に読み、要求の大きさを合わせる。
///
/// 読むのは `Segment > Tracks > TrackEntry > Video > PixelWidth/PixelHeight` の経路だけ。動画の中身は復号しない
/// (数 GB のファイルでも先頭の数 KB で済む)。Matroska の仕様全体を実装するものではない。
nonisolated enum MatroskaDimensionReader {
    /// 読む上限。Tracks はふつう先頭の数 KB にある。
    static let maxScanBytes = 8 * 1024 * 1024

    private static let ebmlHeaderID: UInt64 = 0x1A45_DFA3
    private static let segmentID: UInt64 = 0x1853_8067
    /// フレームの本体。ここまで来たら Tracks は無かった。
    private static let clusterID: UInt64 = 0x1F43_B675
    private static let tracksID: UInt64 = 0x1654_AE6B
    private static let trackEntryID: UInt64 = 0xAE
    private static let trackTypeID: UInt64 = 0x83
    private static let videoID: UInt64 = 0xE0
    private static let pixelWidthID: UInt64 = 0xB0
    private static let pixelHeightID: UInt64 = 0xBA
    private static let displayWidthID: UInt64 = 0x54B0
    private static let displayHeightID: UInt64 = 0x54BA
    private static let displayUnitID: UInt64 = 0x54B2
    /// `DisplayUnit` の「不明」。このときの `DisplayWidth` / `DisplayHeight` は比としても信用しない。
    private static let displayUnitUnknown: UInt64 = 4
    private static let trackTypeVideo: UInt64 = 1

    /// 映像の縦横。mkv でない・上限の中に Tracks が無い・壊れている、のどれでも nil(呼び出し側は正方形で頼む)。
    /// **ブロッキングするので FileSystem の上で呼ぶ。**
    static func dimensions(of url: URL, maxScanBytes: Int = maxScanBytes, access: borrowing FileAccess) -> CGSize? {
        // 先頭 `maxScanBytes` を読む(窓口の範囲の読み。ネットワーク上なら読み込み層 ―― 表 2 の 9)。
        guard let data = try? access.read(url, range: 0..<UInt64(maxScanBytes)), data.count > 8 else { return nil }
        return dimensions(in: [UInt8](data))
    }

    static func dimensions(in bytes: [UInt8]) -> CGSize? {
        var offset = 0
        guard let headerID = readElementID(bytes, &offset), headerID == ebmlHeaderID,
              let headerSize = readVINTSize(bytes, &offset), !headerSize.isUnknownSize,
              let afterHeader = VideoContainerDimensionReader.advance(offset, by: Int(clamping: headerSize.value), limit: bytes.count)
        else { return nil }
        offset = afterHeader

        while offset < bytes.count {
            guard let id = readElementID(bytes, &offset), let size = readVINTSize(bytes, &offset) else { return nil }
            if id == segmentID {
                let end = size.isUnknownSize ? bytes.count : min(bytes.count, offset.addingClamped(Int(clamping: size.value)))
                let start = offset
                var found: CGSize?
                forEachElement(in: bytes, from: start, to: end) { id, content in
                    if id == tracksID {
                        let dimensionsInTracks: CGSize?
                        do {
                            let start = content.lowerBound
                            let end = content.upperBound
                            var found: CGSize?
                            forEachElement(in: bytes, from: start, to: end) { id, content in
                                if id == trackEntryID {
                                    var isVideo = false
                                    var video: Range<Int>?
                                    let isReadable = forEachElement(in: bytes, from: content.lowerBound, to: content.upperBound) { id, content in
                                        if id == trackTypeID {
                                            isVideo = bytes.unsigned(at: content.lowerBound, length: content.count, bigEndian: true) == trackTypeVideo
                                        } else if id == videoID {
                                            video = content
                                        }
                                        return true
                                    }
                                    if isReadable, isVideo, let video {
                                        var pixelWidth: UInt64?
                                        var pixelHeight: UInt64?
                                        var displayWidth: UInt64?
                                        var displayHeight: UInt64?
                                        var displayUnit: UInt64 = 0
                                        // `DisplayWidth` は `PixelWidth` の後ろに来るので、見つけた所で止めずに Video の終わりまで読む。
                                        // 途中に読めない要素があっても、そこまでの値で答える。
                                        forEachElement(in: bytes, from: video.lowerBound, to: video.upperBound) { id, content in
                                            let value = bytes.unsigned(at: content.lowerBound, length: content.count, bigEndian: true)
                                            switch id {
                                            case pixelWidthID: pixelWidth = value
                                            case pixelHeightID: pixelHeight = value
                                            case displayWidthID: displayWidth = value
                                            case displayHeightID: displayHeight = value
                                            case displayUnitID: displayUnit = value ?? displayUnitUnknown
                                            default: break
                                            }
                                            return true
                                        }
                                        if displayUnit != displayUnitUnknown { found = validated(width: displayWidth, height: displayHeight) }
                                        if found == nil { found = validated(width: pixelWidth, height: pixelHeight) }
                                    }
                                }
                                return found == nil
                            }
                            dimensionsInTracks = found
                        }
                        found = dimensionsInTracks
                    }
                    return id != tracksID && id != clusterID
                }
                return found
            }
            guard !size.isUnknownSize, let next = VideoContainerDimensionReader.advance(offset, by: Int(clamping: size.value), limit: bytes.count) else { return nil }
            offset = next
        }
        return nil
    }

    /// `start`〜`end` に並ぶ要素を順に `body` へ渡す(識別子と中身の範囲)。`body` が false を返したらそこで止める。
    /// - Returns: 読めない要素・大きさ不明の要素に当たらなかったか。
    @discardableResult
    private static func forEachElement(
        in bytes: [UInt8], from start: Int, to end: Int, _ body: (_ id: UInt64, _ content: Range<Int>) -> Bool
    ) -> Bool {
        var offset = start
        while offset < end {
            guard let id = readElementID(bytes, &offset), let size = readVINTSize(bytes, &offset), !size.isUnknownSize
            else { return false }
            let contentEnd = max(offset, min(end, offset.addingClamped(Int(clamping: size.value))))
            guard body(id, offset..<contentEnd) else { return true }
            offset = contentEnd
        }
        return true
    }

    private static func validated(width: UInt64?, height: UInt64?) -> CGSize? {
        guard let width, let height, width > 0, height > 0, width < 100_000, height < 100_000 else { return nil }
        return CGSize(width: Double(width), height: Double(height))
    }

    // MARK: - EBML の基礎(VINT: 可変長の整数)

    private static func vintLength(_ firstByte: UInt8) -> Int {
        var mask: UInt8 = 0x80
        for length in 1...8 {
            if firstByte & mask != 0 { return length }
            mask >>= 1
        }
        return 0
    }

    /// 要素の ID は目印のビットを剥がさず、そのままの値を ID とする。
    private static func readElementID(_ bytes: [UInt8], _ offset: inout Int) -> UInt64? {
        guard offset >= 0, offset < bytes.count, bytes[offset] != 0 else { return nil }
        let length = vintLength(bytes[offset])
        guard length <= 4, let value = bytes.unsigned(at: offset, length: length, bigEndian: true) else { return nil }
        offset += length
        return value
    }

    private struct VINTSize {
        let value: UInt64
        let isUnknownSize: Bool
    }

    /// サイズの VINT は目印のビットを剥がして数にする。値のビットがすべて 1 なら「大きさ不明」(ストリーミングなど)。
    private static func readVINTSize(_ bytes: [UInt8], _ offset: inout Int) -> VINTSize? {
        guard offset >= 0, offset < bytes.count, bytes[offset] != 0 else { return nil }
        let length = vintLength(bytes[offset])
        guard let raw = bytes.unsigned(at: offset, length: length, bigEndian: true) else { return nil }
        // 目印のビットより下(1 バイトにつき 7 ビット)が値。
        let mask: UInt64 = 1 << (7 * length) - 1
        offset += length
        return VINTSize(value: raw & mask, isUnknownSize: raw & mask == mask)
    }

}
