import Foundation

/// 書き出すページのファイル名と、拡張子から分かる画像の形式(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の
/// B2・B3)。CBZ・EPUB・1 ページの書き出し・表紙の zip・ページの読み込みが、同じ組み立てをそれぞれ写していたものをまとめた。
nonisolated enum PageFileName {
    /// ページの元の拡張子(小文字)。拡張子が無ければ jpg とみなす。PDF のページには元の形式が無いので jpg(見開きの結合などは
    /// JPEG で書き出す)。
    static func fileExtension(for page: PageRef) -> String {
        switch page.source {
        case .file(let url):
            return normalizedExtension(url.pathExtension)
        case .archive(_, let entryPath):
            return normalizedExtension((entryPath as NSString).pathExtension)
        case .pdf:
            return "jpg"
        }
    }

    /// 拡張子を小文字に揃える。空なら jpg。
    static func normalizedExtension(_ ext: String) -> String {
        let lowered = ext.lowercased()
        return lowered.isEmpty ? "jpg" : lowered
    }

    /// ページの元の名前(拡張子を除く)。PDF のページは `<PDF の名前>-<ページ番号>`。
    /// NFC へ揃えるのは、フォルダの本のファイル名が NFD のまま出て Windows で濁点が分離して見える問題への対処
    /// (`nfcNormalizedForExport` のコメント参照)。ここで 1 回通せば、zip のエントリ名・EPUB の xhtml の名前・href が同じ文字列から
    /// 組み立てられる。
    static func originalBaseName(for page: PageRef) -> String {
        switch page.source {
        case .file(let url):
            return nfcNormalizedForExport(url.deletingPathExtension().lastPathComponent)
        case .archive(_, let entryPath):
            return nfcNormalizedForExport(((entryPath as NSString).lastPathComponent as NSString).deletingPathExtension)
        case .pdf(let container, let pageIndex):
            return nfcNormalizedForExport("\(container.baseName)-\(pageIndex + 1)")
        }
    }

    /// 番号の付け方。ページは `名前-2`(書き出しの従来の形)、表紙の zip の本の名前は Finder と同じ `名前 (2)`。
    enum Numbering {
        case hyphen
        case parenthesized
    }

    /// `used` に無い名前を決めて `used` へ加える。名前が空なら `fallback`。
    /// 大文字小文字だけが違う名前もぶつかったとみなす(`used` は `FileNameValidation.foldedForComparison` で畳んだ名前。大文字小文字を区別しないファイルシステムへ展開するとぶつかる。表紙の zip が
    /// 先に畳んで比べていたのに、CBZ・EPUB は比べていなかった)。
    static func unique(
        base: String, extension ext: String, numbering: Numbering, fallback: String = "page", used: inout Set<String>
    ) -> String {
        let base = base.isEmpty ? fallback : base
        // 番号 1 は番号の無い名前。
        let name = FileNameValidation.firstAvailable(from: 1, { number in
            switch numbering {
            case _ where number == 1: "\(base).\(ext)"
            case .hyphen: "\(base)-\(number).\(ext)"
            case .parenthesized: "\(base) (\(number)).\(ext)"
            }
        }, isTaken: { used.contains(FileNameValidation.foldedForComparison($0)) }).name
        used.insert(FileNameValidation.foldedForComparison(name))
        return name
    }
}

/// 拡張子から分かる画像の形式(EPUB の media-type と、ページ情報に出す形式の名前)。表は 1 つ。
nonisolated enum ImageFileFormat {
    private static let table: [String: (mediaType: String, name: String)] = [
        "jpg": ("image/jpeg", "JPEG"), "jpeg": ("image/jpeg", "JPEG"),
        "png": ("image/png", "PNG"),
        "gif": ("image/gif", "GIF"),
        "bmp": ("image/bmp", "BMP"),
        "webp": ("image/webp", "WebP"),
        "heic": ("image/heic", "HEIC"),
        "tif": ("image/tiff", "TIFF"), "tiff": ("image/tiff", "TIFF"),
        "avif": ("image/avif", "AVIF"),
    ]

    /// EPUB の media-type。表に無ければ image/jpeg。
    static func mediaType(forExtension ext: String) -> String {
        table[ext.lowercased()]?.mediaType ?? "image/jpeg"
    }

    /// 表示用の形式の名前。表に無ければ拡張子を大文字にしたもの。
    static func name(forFileName fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return table[ext]?.name ?? ext.uppercased()
    }
}
