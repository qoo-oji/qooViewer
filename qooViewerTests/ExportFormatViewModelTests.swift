import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// 書き出しの ViewModel の、**形式ごとの差分**(ViewModels/BookExportViewModel.swift の `export(_:to:)`・`supportsCoverSelection` と、
/// `BookExportOptions` の既定値)。共通の流れは `BookExportViewModelTests` が見る。
///
/// 見方は `prepare` → `write` の往復。`write` は `export(_:to:)` を呼ぶので、
/// **詰め替えの結果は実物の出力を読み直せば分かる**(スタブで受け止めると、詰め替えを間違えても
/// テストは通ってしまう)。書き出しの中身そのものは段階 3 の `CbzExportTests` などの担当なので、
/// ここでは「ViewModel の値が出力まで届くか」だけを見る。
///
/// `runExport` ではなく `prepare` + `write` を呼ぶのは、あちらが `BookLoader.load(from:)` を
/// 通る = 共有のページ一覧キャッシュに触れるため(`BookExportViewModelTests` と同じ)。
@MainActor
struct ExportFormatViewModelTests {
    private struct Environment {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let source: ExportSource

        static func make(pages: Int = 4, label: String = "format") async throws -> Environment {
            let suite = PreferencesSuite(label: label)
            return Environment(
                library: try InMemoryLibrary(label: label),
                suite: suite,
                preferences: suite.makePreferences(),
                source: try await ExportSource.folder(pages: pages, label: label)
            )
        }

        func close() { library.close() }

        var book: MangaBook { source.book }

        var row: BookExportViewModel.Row {
            BookExportViewModel.Row(
                bookID: book.id, hasLayout: false, hasBookmarks: false, hasMetadata: false
            )
        }

        /// 対象一覧は組み立てない(登録済みの全本の実在確認が走るため)。
        func viewModel(for format: BookExportFormat) -> BookExportViewModel {
            let viewModel = BookExportViewModel(
                format: format, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
                metadataStore: library.metadata, preferences: preferences, loadsEligibleRows: false
            )
            // 書き出したファイルを置く窓口は、変更の知らせ先を持たないもの(共有の FileItems.shared に触れない)。
            viewModel.fileOperations = FileItems()
            return viewModel
        }

        /// 材料を集めて、その形式で 1 冊書き出す。返すのは書き出したファイル。
        func write(_ viewModel: BookExportViewModel, name: String = "out") async throws -> URL {
            let folder = try source.temp.directory("\(name)-\(UUID().uuidString)")
            let prepared = try await viewModel.prepare(row: row, book: book, displayState: nil)
            try await viewModel.write(prepared, to: folder)
            return folder.appendingPathComponent("\(row.displayName).\(viewModel.format.fileExtension)")
        }

        /// 巻数だけを登録する(シリーズ名が無いと PDF は XMP 自体を書かない)。
        func setSeries(_ series: String, index: String) {
            library.metadata.upsert(
                bookID: book.id, author: "", title: "", series: series, seriesIndex: index
            )
        }

        /// 表示用と並べ替え用の巻数を分けて登録する(qooMeta の欄。メタデータの編集ウインドウのロックと同じ入り口)。
        func setSeries(_ series: String, volume: String, volumeSort: Double) {
            library.metadata.upsert(
                bookID: book.id,
                values: BookMetadataValues(series: series, volume: volume, volumeSort: volumeSort)
            )
        }
    }

    /// 書き出した cbz の ComicInfo.xml。
    private func comicInfo(in url: URL) throws -> ComicInfo {
        let reader = try ZipArchiveReader(url: url)
        return try #require(ComicInfoXML.parse(try reader.data(at: ComicInfoXML.fileName)))
    }

    /// 書き出した PDF に埋め込まれた XMP(Calibre 互換のシリーズ名・巻数)。
    /// `#require` は入れ子にできない(マクロの再帰展開になる)ので 1 つずつ解く。
    private func xmp(in url: URL) throws -> SourceBookMetadata {
        let document = try #require(CGPDFDocument(url as CFURL))
        let packet = try #require(PDFXMPMetadata.readPacket(from: document), "XMP が埋め込まれていない")
        return PDFXMPMetadata.parse(packet)
    }

    /// 書き出した EPUB の package document(OPF)の中身。
    private func opf(in url: URL) throws -> String {
        let reader = try ZipArchiveReader(url: url)
        let path = try #require(try reader.listFilePaths().first { $0.hasSuffix(".opf") })
        return String(decoding: try reader.data(at: path), as: UTF8.self)
    }

    // MARK: - どの Exporter が呼ばれるか

    @Test("形式ごとに、その拡張子で、その形式として開き直せる本が書き出される", arguments: BookExportFormat.allCases)
    func eachFormatWritesItsOwnKindOfFile(format: BookExportFormat) async throws {
        let environment = try await Environment.make(label: "kind-\(format.rawValue)")
        defer { environment.close() }

        let url = try await environment.write(environment.viewModel(for: format))
        #expect(url.pathExtension == format.fileExtension)
        // 開き直せる = その形式として妥当なファイルが書けている(どの Exporter が呼ばれたか)。
        let reopened = try await FixtureBook.load(url)
        #expect(reopened.pages.count == 4)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - オプションが出力まで届くか

    @Test("除外ページを含める指定は、どの形式でも出力のページ数に効く", arguments: BookExportFormat.allCases)
    func includingExcludedPagesReachesTheExporter(format: BookExportFormat) async throws {
        let environment = try await Environment.make(label: "excluded-\(format.rawValue)")
        defer { environment.close() }
        environment.library.layouts.setPageLayoutState(
            for: environment.book, pageKey: environment.source.key(2), state: .excluded
        )

        let withoutExcluded = try await environment.write(environment.viewModel(for: format), name: "off")
        let withoutExcludedPages = try await FixtureBook.load(withoutExcluded).pages.count
        #expect(withoutExcludedPages == 3)

        let viewModel = environment.viewModel(for: format)
        viewModel.options.includeExcludedPages = true
        let withExcluded = try await environment.write(viewModel, name: "on")
        let withExcludedPages = try await FixtureBook.load(withExcluded).pages.count
        #expect(withExcludedPages == 4)
    }

    @Test("Volume にも書き出す指定は、CBZ の ComicInfo.xml に届く")
    func theVolumeToggleReachesComicInfo() async throws {
        let environment = try await Environment.make(label: "volume")
        defer { environment.close() }
        environment.setSeries("シリーズ", index: "3")

        let off = try await environment.write(environment.viewModel(for: .cbz), name: "off")
        #expect(try comicInfo(in: off).volume == nil)

        let viewModel = environment.viewModel(for: .cbz)
        viewModel.options.writesVolumeElement = true
        let on = try await environment.write(viewModel, name: "on")
        #expect(try comicInfo(in: on).volume == 3)
    }

    @Test("書き出しの言語は、CBZ の LanguageISO と EPUB の dc:language に同じ値で入る")
    func theExportLanguageReachesBothFormats() async throws {
        let environment = try await Environment.make(label: "language")
        defer { environment.close() }

        // 期待値は環境から取る ―― 言語はアプリの表示言語設定(「システムに従う」なら OS の
        // ロケール)から決まるので、手元と CI で違う値になる。
        let cbz = environment.viewModel(for: .cbz)
        let expected = cbz.exportLanguageCode
        #expect(try comicInfo(in: try await environment.write(cbz, name: "cbz")).languageISO == expected)

        let opfText = try opf(in: try await environment.write(environment.viewModel(for: .epub), name: "epub"))
        #expect(opfText.contains(">\(expected)<"))
    }

    // MARK: - 巻数の書き方(CBZ だけ生のまま)

    @Test("CBZ は数値として読めない巻数もそのまま Number に書く(ComicInfo の Number は文字列)")
    func cbzWritesANonNumericSeriesIndexAsIs() async throws {
        let environment = try await Environment.make(label: "cbz-index")
        defer { environment.close() }
        environment.setSeries("シリーズ", index: "上")

        let info = try comicInfo(in: try await environment.write(environment.viewModel(for: .cbz)))
        #expect(info.series == "シリーズ")
        #expect(info.number == "上")
        // Volume は xs:int なので、書く指定でも数値でなければ入らない。
        let viewModel = environment.viewModel(for: .cbz)
        viewModel.options.writesVolumeElement = true
        #expect(try comicInfo(in: try await environment.write(viewModel, name: "volume")).volume == nil)
    }

    @Test("EPUB は数値として読めない巻数を書き出さない(group-position は数値必須)")
    func epubDropsANonNumericSeriesIndex() async throws {
        let environment = try await Environment.make(label: "epub-index")
        defer { environment.close() }

        environment.setSeries("シリーズ", index: "上")
        let dropped = try opf(in: try await environment.write(environment.viewModel(for: .epub), name: "non-numeric"))
        #expect(dropped.contains("シリーズ"))
        #expect(!dropped.contains("group-position"))

        environment.setSeries("シリーズ", index: "3")
        let kept = try opf(in: try await environment.write(environment.viewModel(for: .epub), name: "numeric"))
        #expect(kept.contains("group-position"))
    }

    @Test("PDF も数値として読めない巻数を書き出さない(Calibre は数値として読む)")
    func pdfDropsANonNumericSeriesIndex() async throws {
        let environment = try await Environment.make(label: "pdf-index")
        defer { environment.close() }

        environment.setSeries("シリーズ", index: "上")
        let dropped = try xmp(in: try await environment.write(environment.viewModel(for: .pdf), name: "non-numeric"))
        #expect(dropped.series == "シリーズ")
        #expect(dropped.seriesIndex.isEmpty)

        environment.setSeries("シリーズ", index: "3")
        let kept = try xmp(in: try await environment.write(environment.viewModel(for: .pdf), name: "numeric"))
        #expect(kept.seriesIndex == "3")
    }

    // MARK: - 巻数(並べ替え用)

    /// qooMeta は「上」「総集編2」のような表記を表示用に、シリーズの中の位置を並べ替え用の数に入れる。
    /// 数の欄(EPUB の group-position・PDF の series_index)は並べ替え用の数から作る ―― 表示用だけを数に
    /// 読んでいたころは、表記が数に読めない本の巻が消えていた(BookMetadata.exportableVolumeSort)。
    @Test("EPUB と PDF の巻数は、並べ替え用の数から書かれる(表示用が数に読めなくても)")
    func epubAndPDFWriteTheSortVolume() async throws {
        let environment = try await Environment.make(label: "volume-sort-numeric")
        defer { environment.close() }
        environment.setSeries("シリーズ", volume: "上", volumeSort: 1)

        let opfText = try opf(in: try await environment.write(environment.viewModel(for: .epub), name: "epub"))
        #expect(opfText.contains("<meta refines=\"#series\" property=\"group-position\">1</meta>"))
        #expect(opfText.contains("<meta name=\"calibre:series_index\" content=\"1\"/>"))

        let pdfMetadata = try xmp(in: try await environment.write(environment.viewModel(for: .pdf), name: "pdf"))
        #expect(pdfMetadata.seriesIndex == "1")
    }

    @Test("CBZ の Number は、並べ替え用の数があればそれ(Volume は整数のときだけ)")
    func cbzWritesTheSortVolumeAsNumber() async throws {
        let environment = try await Environment.make(label: "volume-sort-cbz")
        defer { environment.close() }
        let viewModel = environment.viewModel(for: .cbz)
        viewModel.options.writesVolumeElement = true

        environment.setSeries("シリーズ", volume: "上", volumeSort: 1)
        let whole = try comicInfo(in: try await environment.write(viewModel, name: "whole"))
        #expect(whole.number == "1")
        #expect(whole.volume == 1)

        // 総集編を収録範囲の後ろに置いた 4.5。Volume は xs:int なので書かない。
        environment.setSeries("シリーズ", volume: "総集編1", volumeSort: 4.5)
        let fraction = try comicInfo(in: try await environment.write(viewModel, name: "fraction"))
        #expect(fraction.number == "4.5")
        #expect(fraction.volume == nil)
    }

    /// 書き出しは並べ替え用の数を書くので、読み込み直すときも数を並べ替え用に戻す
    /// (ViewerViewModel の取り込みと同じく、`BookMetadataRow.numericVolume` を `volumeSort` として渡す)。
    @Test("書き出した巻数は、読み込み直すと並べ替え用の数としても戻る")
    func theSortVolumeSurvivesReimport() async throws {
        let environment = try await Environment.make(label: "volume-sort-reimport")
        defer { environment.close() }
        environment.setSeries("シリーズ", volume: "総集編1", volumeSort: 4.5)
        let url = try await environment.write(environment.viewModel(for: .epub))

        let source = EpubStructureResolver.resolveMetadata(reader: try ZipArchiveReader(url: url))
        #expect(source.seriesIndex == "4.5")

        let other = try InMemoryLibrary(label: "volume-sort-reimport-target")
        defer { other.close() }
        let imported = try #require(other.metadata.upsert(
            bookID: environment.book.id, author: source.author, title: source.title, series: source.series,
            seriesIndex: source.seriesIndex, volumeSort: BookMetadataRow.numericVolume(source.seriesIndex)
        ))
        #expect(imported.series == "シリーズ")
        #expect(imported.seriesIndex == "4.5")
        #expect(imported.volumeSort == 4.5)
    }

    // MARK: - カバーの選択を持つ形式・持たない形式

    @Test("カバーの上書きは EPUB と CBZ にだけ渡り、PDF には渡らない")
    func onlyTheFormatsWithCoversReceiveTheCoverOverride() async throws {
        let environment = try await Environment.make(label: "cover")
        defer { environment.close() }
        let coverKey = environment.source.key(3)
        environment.library.layouts.setCoverPageKey(
            for: environment.book, pageKey: coverKey, displayName: "003.png"
        )

        for viewModel in [environment.viewModel(for: .cbz) as BookExportViewModel, environment.viewModel(for: .epub)] {
            #expect(viewModel.supportsCoverSelection)
            let prepared = try await viewModel.prepare(row: environment.row, book: environment.book, displayState: nil)
            guard case .existingPage(let pageKey) = prepared.coverOverride else {
                Issue.record("カバーの上書きが \(viewModel.format) に渡っていない")
                continue
            }
            #expect(pageKey == coverKey)
        }

        // PDF は「ページではないカバー」の仕組みを持たないため、DB に指定があっても無視する。
        let pdf = environment.viewModel(for: .pdf)
        #expect(!pdf.supportsCoverSelection)
        #expect(try await pdf.prepare(row: environment.row, book: environment.book, displayState: nil).coverOverride == nil)
    }

    /// カバーの選び方は `CoverOverrideController` へ切り出してあり(改善要望5 §5.2)、
    /// 書き出しウインドウ・「メタデータの編集」ウインドウ・メタデータ編集シートが同じ部品を使う。
    /// **切り出した先で書いたものが、そのまま書き出しへ届く**ことの確認 ―― ここが切れると
    /// 「一覧では変えたのに、出てきた EPUB のカバーは元のまま」になる。
    @Test("カバー列(CoverOverrideController)で選んだページが、そのまま書き出しへ渡る")
    func aCoverChosenThroughTheControllerReachesTheExport() async throws {
        let environment = try await Environment.make(label: "cover-controller")
        defer { environment.close() }
        let viewModel = environment.viewModel(for: .cbz)
        let coverKey = environment.source.key(2)
        let page = try #require(environment.book.pages.first { $0.sortKey == coverKey })

        viewModel.coverController.setCover(
            forBookID: environment.book.id, book: environment.book, page: page
        )

        // 表示名は本を読み直さずに、選んだその場のものが出る(カバー列の表示)。
        #expect(
            viewModel.coverController.coverDisplayName(forBookID: environment.book.id)
                == page.location(inBookAt: environment.book.sourceURL).fullPath
        )

        let prepared = try await viewModel.prepare(row: environment.row, book: environment.book, displayState: nil)
        guard case .existingPage(let pageKey) = prepared.coverOverride else {
            Issue.record("カバーの上書きが書き出しへ渡っていない")
            return
        }
        #expect(pageKey == coverKey)

        // 既定へ戻せば、書き出しも既定(実質的な先頭ページ)に戻る。
        //
        // `CoverOverrideController.resetCover` はここでは呼ばない ―― あれは表示名を作り直す
        // ために `BookPageListCache.shared` を読み、必要なら本を読み込んでそこへ書き戻す
        // (テストは共有のキャッシュに触れないこと)。書き出しに効くのは DB の側だけなので、
        // 同じ結果になる `LayoutStore.clearCoverOverride` で確かめる。
        environment.library.layouts.clearCoverOverride(forBookID: environment.book.id)
        #expect(
            try await viewModel.prepare(row: environment.row, book: environment.book, displayState: nil)
                .coverOverride == nil
        )
    }

    /// フォルダの本のページの鍵は絶対パスなので、読み替えないと、どの設定も今のページと合わずに外れる。
    @Test("アプリの外で動かしたフォルダの本も、保存した除外・並べ替え・向き・カバー・ブックマークどおりに書き出す", arguments: BookExportFormat.allCases)
    func aFolderMovedOutsideTheAppKeepsItsPageSettings(format: BookExportFormat) async throws {
        let environment = try await Environment.make(label: "moved-\(format.rawValue)")
        defer { environment.close() }
        let source = environment.source, layouts = environment.library.layouts
        layouts.setPageLayoutState(for: source.book, pageKey: source.key(2), state: .excluded, recording: .kept)
        layouts.setPageOrderOverride(for: source.book, source.keys([4, 3, 2, 1]), recording: .kept)
        layouts.setPageRotation(for: source.book, pageKey: source.key(1), rotation: 90, recording: .kept)
        layouts.setCoverPageKey(for: source.book, pageKey: source.key(3), displayName: "cover", recording: .kept)
        environment.library.bookmarks.addBookmark(
            bookID: source.book.id, pageIndex: 0, pageKey: source.key(4), name: "mark", anchors: nil, recording: .kept)
        let newURL = source.book.sourceURL.deletingLastPathComponent().appendingPathComponent("moved")
        try FileManager.default.moveItem(at: source.book.sourceURL, to: newURL)
        let moved = try await FixtureBook.load(newURL)
        func newKey(_ number: Int) -> String { moved.id + source.key(number).dropFirst(source.book.id.count) }

        let viewModel = environment.viewModel(for: format)
        let prepared = try await viewModel.prepare(row: environment.row, book: moved, displayState: nil)
        #expect(prepared.pageOverrides == [newKey(2): .excluded])
        #expect(prepared.pageOrderOverride == [4, 3, 2, 1].map(newKey))
        #expect(prepared.pageRotations == [newKey(1): 90])
        #expect(prepared.bookmarks.map(\.pageKey) == [newKey(4)])
        if case .existingPage(let pageKey)? = prepared.coverOverride {
            #expect(pageKey == newKey(3))
        } else {
            #expect(!viewModel.supportsCoverSelection)
        }
        // 除外したページは入らない。
        let folder = try source.temp.directory("out-\(format.rawValue)")
        try await viewModel.write(prepared, to: folder)
        let written = folder.appendingPathComponent("\(environment.row.displayName).\(format.fileExtension)")
        #expect(try await FixtureBook.load(written).pages.count == 3)
    }

    // MARK: - 開いた直後のオプション

    @Test("連番リネームの出荷時の既定は CBZ だけ ON", arguments: BookExportFormat.allCases)
    func theRenumberDefaultIsOnForCbzOnly(format: BookExportFormat) async throws {
        let environment = try await Environment.make(pages: 1, label: "renumber-\(format.rawValue)")
        defer { environment.close() }

        #expect(environment.viewModel(for: format).options.renumberImagesSequentially == (format == .cbz))
    }

    @Test("Volume にも書き出すかは、環境設定の既定値から始まる(CBZ 専用)")
    func theVolumeToggleStartsFromThePreference() async throws {
        let environment = try await Environment.make(pages: 1, label: "volume-default")
        defer { environment.close() }

        #expect(!environment.viewModel(for: .cbz).options.writesVolumeElement)
        environment.preferences.bookExportWritesVolumeElement = true
        #expect(environment.viewModel(for: .cbz).options.writesVolumeElement)
    }

    @Test("開き直すたびの既定への戻しは、Volume にも効く(2026-10-04 の監査 TW-3)")
    func reopeningResetsTheVolumeToggleToThePreference() async throws {
        let environment = try await Environment.make(pages: 1, label: "volume-reset")
        defer { environment.close() }

        let viewModel = environment.viewModel(for: .cbz)
        // 前回このウインドウで ON にした。環境設定の既定は OFF のまま。
        viewModel.options.writesVolumeElement = true
        viewModel.resetOptionsToDefaults()
        #expect(!viewModel.options.writesVolumeElement)

        // 環境設定で既定を変えてから開き直すと、その値から始まる(init は二度と走らない)。
        environment.preferences.bookExportWritesVolumeElement = true
        viewModel.resetOptionsToDefaults()
        #expect(viewModel.options.writesVolumeElement)
    }
}
