import Foundation
import SwiftUI
import Combine

/// CBZ出力ウインドウのロジック。EpubExportViewModelと同じく、共通部分は
/// BookExportViewModelにあり、ここに残るのはCBZ固有の出力オプションと
/// CbzExportInput/CbzExportOptionsへの詰め替えだけ。
final class CbzExportViewModel: BookExportViewModel {
    /// ComicInfo.xmlの`Volume`要素にも巻数を書き出すか(既定OFF)。
    /// 既定をOFFにしている理由はCbzExportOptions.writesVolumeElementのコメント参照。
    @Published var writesVolumeElement = false

    override var format: BookExportFormat { .cbz }

    /// ユーザー選択: CBZ出力にもカバー画像の選択機能を設ける(ComicInfo.xmlの
    /// `Page@Type="FrontCover"`として書き出す)。
    override var supportsCoverSelection: Bool { true }

    override init(
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore,
        readingStates: ReadingStateStore, preferences: AppPreferences, collectionStore: CollectionStore? = nil,
        loadsEligibleRows: Bool = true
    ) {
        super.init(
            bookmarkStore: bookmarkStore, layoutStore: layoutStore, metadataStore: metadataStore,
            readingStates: readingStates, preferences: preferences, collectionStore: collectionStore,
            loadsEligibleRows: loadsEligibleRows
        )
        // 連番リネームは基底クラスが環境設定「レイアウト」の既定値から入れる。CBZだけは
        // 出荷時の既定がONで、それはこちらではなくAppPreferencesが持っている
        // (CBZには読み順を表すメタデータが無く、リーダーはファイル名の並び順だけで
        // ページ順を決めるため。CbzExportOptionsのコメント参照)。
        writesVolumeElement = preferences.bookExportWritesVolumeElement
    }

    /// 開くたびに環境設定の既定から始める項目に、Volume も入れる(docs/08「開いた直後の値」)。基底クラスは連番リネームと除外ページの
    /// 2 つしか戻さないので、この項目だけ init で一度読んだ値(か、前回このウインドウで切り替えた値)のまま残っていた(2026-10-04 の監査 TW-3)。
    override func resetOptionsToDefaults() {
        super.resetOptionsToDefaults()
        writesVolumeElement = preferences.bookExportWritesVolumeElement
    }

    override func export(_ prepared: PreparedBook, to destinationURL: URL) async throws {
        var input = CbzExportInput(
            book: prepared.book,
            pageOrderOverride: prepared.pageOrderOverride,
            pageOverrides: prepared.pageOverrides,
            readingDirection: prepared.readingDirection,
            bookmarks: prepared.bookmarks,
            coverOverride: prepared.coverOverride,
            titleOverride: prepared.title,
            author: prepared.author,
            series: prepared.metadata?.series,
            // ComicInfoのNumberはxs:stringのため、EPUB/PDFと違い数値へ丸めずに
            // 生のseriesIndexをそのまま渡す(「上」「下」もそのまま書ける)。
            seriesIndex: prepared.metadata?.seriesIndex,
            language: exportLanguageCode,
            additionalAuthors: prepared.additionalAuthors,
            genre: prepared.metadata?.genre,
            notes: prepared.metadata?.info,
            // 並べ替え用の数があれば、表示用の巻数に代わって Number へ入る(CbzExporter.applyMetadata参照)。
            volumeSort: prepared.metadata?.volumeSort.flatMap(BookMetadataCoding.exportableVolumeText)
        )
        let options = CbzExportOptions(
            renumberImagesSequentially: renumberImagesSequentially,
            includeExcludedPages: includeExcludedPages,
            writesVolumeElement: writesVolumeElement
        )
        input.pageRotations = prepared.pageRotations
        try await CbzExporter.export(input, options: options, to: destinationURL)
    }
}
