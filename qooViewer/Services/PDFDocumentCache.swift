import CoreGraphics

/// 開いた `CGPDFDocument` の使い回し。`PageLoader`(表示)と `PDFExporter`(PDF への書き出し)が、それぞれ自分の値として持つ(同時に触られることはない)。開き方は呼ぶ側が渡す。
///
/// 書庫の中のPDFは、書庫からバイト列を取り出してCGDataProviderから作るのでCoreGraphicsが中身を丸ごと抱えたままになり、
/// ディスク上のPDF(mmapで必要なところだけ読む)と違って常駐する。章ごとにPDFが並んだ本で溜め込まないよう、**メモリ上のPDFだけ**は
/// 持っておく本数に上限を設けて、使っていないものから手放す。次にそのページへ戻ってきたときに取り出し直されるだけで、
/// 動作は変わらない(NestedArchiveResolverのLRUと同じ考え方)。
nonisolated struct PDFDocumentCache {
    private var documents: [String: CGPDFDocument] = [:]
    /// メモリ上のPDF(書庫の中のPDF)の鍵を、使った順に並べたもの(末尾が直近)。ディスク上のPDFは追い出しの対象ではないので入れない。
    private var inMemoryKeys: [String] = []
    /// 1本あたりPDFファイルのバイト列を丸ごと抱えるため、入れ子の書庫(NestedArchiveResolver.Limits.maxOpenReaders)より
    /// 更に絞ってある。見開き2ページが別々のPDFにまたがっても取り出し直しが起きない数。
    static let maxInMemoryDocuments = 3

    /// 開いてあればそれを、無ければ `open` で開いて覚える(開けなければ覚えない)。
    mutating func document(for container: PDFContainer, open: () -> CGPDFDocument?) -> CGPDFDocument? {
        let key = container.cacheKey
        let cached = documents[key]
        guard let document = cached ?? open() else { return nil }
        documents[key] = document
        if case .entry = container {
            inMemoryKeys.removeAll { $0 == key }
            inMemoryKeys.append(key)
            while inMemoryKeys.count > Self.maxInMemoryDocuments {
                documents[inMemoryKeys.removeFirst()] = nil
            }
        }
        return document
    }

    mutating func removeAll() {
        documents.removeAll()
        inMemoryKeys.removeAll()
    }
}
