import Foundation

/// 本の書き出し(CBZ・EPUB・PDF)が共通に使う、書き出すページの用意・書誌の整え方・失敗の知らせ(2026-12-18。
/// docs/plans/duplicate-implementations-audit-2026-12-18.md の B1)。3 つの書き出しが同じ前半をそれぞれ写していたものをまとめた。
nonisolated struct BookExportSource {
    /// 書き出す順のページ(除外を落とし、並べ替えを反映したもの)。
    let orderedPages: [PageRef]
    /// pageKey → 元の book.pages の位置(PageLoader は元の並びのまま本を持っているため)。
    let originalIndexByKey: [String: Int]
    let pageLoader: PageLoader

    /// - Throws: 書き出せるページが 1 枚も無ければ `BookExportError.noEligiblePages`。
    init(
        book: MangaBook, pageOrderOverride: [String]?, pageOverrides: [String: PageLayoutState],
        includeExcludedPages: Bool, pageRotations: [String: Int]
    ) throws {
        let excludedKeys: Set<String> = includeExcludedPages
            ? []
            : Set(pageOverrides.filter { $0.value == .excluded }.map(\.key))
        orderedPages = EffectivePageOrder.orderedPages(for: book, pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys)
        guard !orderedPages.isEmpty else { throw BookExportError.noEligiblePages }
        var indexByKey: [String: Int] = [:]
        for (index, page) in book.pages.enumerated() { indexByKey[page.sortKey] = index }
        originalIndexByKey = indexByKey
        // リソースモニタには本の名前を出さない(書き出しはシークレットウインドウの本でも走る)。
        pageLoader = PageLoader(book: book, memoryUsageRole: .exporting, rotationOverrides: pageRotations)
    }
}

/// 書き出す書誌の値の整え方。前後の空白を落とし、空なら無いものとし、NFC へ揃える(元のファイル・フォルダ名から来る文字列が NFD のまま
/// 出ると Windows で濁点が分離して見える ―― `nfcNormalizedForExport` のコメント)。
nonisolated enum ExportText {
    /// 空白を落として空なら nil。
    static func trimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// 空白を落として空なら nil、あれば NFC。
    static func cleaned(_ value: String?) -> String? {
        trimmed(value).map(nfcNormalizedForExport)
    }

    /// 題。上書きが空なら元の本の名前。
    static func title(override: String?, book: MangaBook) -> String {
        nfcNormalizedForExport(trimmed(override) ?? book.title)
    }

    /// 著者の並び(1 人目と 2 人目以降)。1 人目が無ければ空(2 人目以降だけは書かない)。
    static func authors(_ author: String?, additional: [String]) -> [String] {
        guard let author = cleaned(author) else { return [] }
        return [author] + additional.compactMap(cleaned)
    }
}

/// 本の書き出しの失敗。CBZ・EPUB・PDF が同じ 3 つの場合をそれぞれの型で持っていたものをまとめた。
enum BookExportError: LocalizedError {
    enum Format {
        case cbz, epub, pdf
    }

    /// 除外設定・空のページ一覧などにより、書き出せるページが1枚も無かった。
    case noEligiblePages
    /// あるページの画像データを読み出せなかった(書庫が壊れている、PDFを開けない等)。
    ///
    /// 黙ってそのページを飛ばすことはしない。CBZ は ComicInfo.xml の`<Pages>`と PageCount が実際に書き込んだ枚数と一致している
    /// 必要があり、途中で欠けるとページ番号を根拠にしているブックマーク(Page@Bookmark)がすべて1つずつずれる。EPUB は package
    /// document(OPF)の manifest を全ページぶん先に組み立ててあるため、画像だけ書き込まずに進むと実体の無いファイルを参照する
    /// 不正な EPUB になる(リーダーによってはファイル自体を開けなくなる)。
    case pageImageUnavailable(pageName: String)
    /// PDFコンテキスト自体の作成に失敗した(書き込み先に書き込めない等)。
    case creationFailed
    case writeFailed(Format, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noEligiblePages:
            return String(localized: "This book has no pages to export (all pages may be excluded).", language: AppLanguage.currentLocale)
        case .pageImageUnavailable(let pageName):
            return String(
                format: String(localized: "Couldn't read the image for page “%@”, so this book can't be exported.", language: AppLanguage.currentLocale),
                pageName
            )
        case .creationFailed:
            return String(localized: "Couldn't create the PDF file.", language: AppLanguage.currentLocale)
        case .writeFailed(let format, let underlying):
            let template = switch format {
            case .cbz: String(localized: "Couldn't write the CBZ file: %@", language: AppLanguage.currentLocale)
            case .epub: String(localized: "Couldn't write the EPUB file: %@", language: AppLanguage.currentLocale)
            case .pdf: String(localized: "Couldn't write the PDF file: %@", language: AppLanguage.currentLocale)
            }
            return String(format: template, underlying.localizedDescription)
        }
    }
}
