import Foundation

/// PDF出力ウインドウのロジック。EpubExportViewModelと同じく、共通部分は
/// BookExportViewModelにあり、ここに残るのはBookExportInput/PDFExportOptionsへの
/// 詰め替えだけ。
///
/// カバー画像の選択機能は持たない(supportsCoverSelectionを上書きしない)。PDFには
/// EPUBのproperties="cover-image"のような「ページではない埋め込み画像メタデータ」の
/// 仕組みが無く、実質的にPDFの1ページ目がカバーとして扱われるため
/// (BookExportInputのコメント、ユーザーの意向参照)。
final class PDFExportViewModel: BookExportViewModel {
    override var format: BookExportFormat { .pdf }

    override func export(_ prepared: PreparedBook, to destination: WriteTarget) async throws {
        var input = BookExportInput(
            book: prepared.book,
            pageOrderOverride: prepared.pageOrderOverride,
            pageOverrides: prepared.pageOverrides,
            readingDirection: prepared.readingDirection,
            forcedDisplayMode: prepared.forcedDisplayMode,
            bookmarks: prepared.bookmarks,
            titleOverride: prepared.title,
            author: prepared.author,
            series: prepared.metadata?.series,
            // 巻数は、Calibreのcalibre:series_indexが数値(シリーズの中の位置)として読まれるため、
            // 並べ替え用の数を書く(BookMetadata.exportableVolumeSort参照)。
            seriesIndex: prepared.metadata?.exportableVolumeSort,
            additionalAuthors: prepared.additionalAuthors,
            genre: prepared.metadata?.genre
        )
        let options = PDFExportOptions(includeExcludedPages: includeExcludedPages)
        input.pageRotations = prepared.pageRotations
        try await PDFExporter.export(input, options: options, to: destination)
    }
}
