import Foundation
import CoreGraphics

/// ディスク上の PDF を開く。**ボリュームを問わず窓口の読み手(`ReadableFile`)を通して読む**(2026-12-17。以前はネットワーク上だけ
/// 読み込み層を通し、手元は `CGPDFDocument(url)` に場所を渡していた)。
///
/// `CGPDFDocument(url)` はファイルを mmap して読む(ローカルで実測。.claude/plans/network-volume-study.md §1.2)。ネットワーク上の
/// ファイルを mmap すると、読むところごとにページフォルト 1 回ぶんの往復を待ち、接続が切れるとバスエラーで落ちうる
/// (Apple の「Mapping Files Into Memory」)。読み手の上に `CGDataProvider` の直接読み出しを置いて開く ―― PDF は末尾の相互参照表
/// からあちこちを読むので、ネットワーク上では書庫と同じく「一度取り寄せたところは手元から」が効く。手元の PDF を読み手で読む差は
/// 全ページの描画で 1% 未満(2026-12-17 の計測)。
///
/// PDF の目次と文書情報(Info)は PDFKit が読み手を受け取れないので、`PDFStructureResolver` が場所を渡して開く(計画の表 1 の 8)。
///
/// - Parameter stagesWholeFile: 残りを裏で取り寄せ始める(ビューアで本として開くときだけ。makeArchiveReader と同じ)。
nonisolated func openPDFDocument(at url: URL, stagesWholeFile: Bool = false) -> CGPDFDocument? {
    guard let file = try? FileSystem.openForReading(url, expectsToReadAll: stagesWholeFile),
          let provider = readableFileDataProvider(file)
    else { return nil }
    return CGPDFDocument(provider)  // qoo-allow: COD-89 PDF を開く唯一の入口(窓口の読み手の提供役から)
}

/// 読み手を `CGDataProvider`(位置を指定して読む直接読み出し)に包む(PDF と画像の寸法・サムネイル ―― `ImageDecoder`)。
/// 提供役が読み手を保持し、手放すときに解放する。
nonisolated func readableFileDataProvider(_ file: ReadableFile) -> CGDataProvider? {
    var callbacks = CGDataProviderDirectCallbacks(
        version: 0,
        getBytePointer: nil,
        releaseBytePointer: nil,
        getBytesAtPosition: { info, buffer, position, count in
            guard let info else { return 0 }
            let file = Unmanaged<ReadableFile>.fromOpaque(info).takeUnretainedValue()
            // 読めなければ 0(CoreGraphics はその部分を読めなかったものとして扱う。ページが描けないだけで落ちない)。
            return max(0, file.read(at: Int64(position), into: UnsafeMutableRawBufferPointer(start: buffer, count: count)))
        },
        releaseInfo: { info in
            guard let info else { return }
            Unmanaged<ReadableFile>.fromOpaque(info).release()
        }
    )
    let info = Unmanaged.passRetained(file).toOpaque()
    guard let provider = CGDataProvider(directInfo: info, size: off_t(file.size), callbacks: &callbacks) else {
        Unmanaged<ReadableFile>.fromOpaque(info).release()
        return nil
    }
    return provider
}
