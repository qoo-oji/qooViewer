import Foundation

/// 1冊分の書き出し(CBZ・EPUB・PDF)に必要な材料。呼び出し側(BookExportViewModel)が、対象の本ごとに BookLoader で読み込んだ
/// MangaBook と、LayoutStore/BookmarkStore から集めたデータをまとめて渡す。3 形式が同じ材料を別々の型(CbzExportInput・
/// EpubExportInput・PDFExportInput)で写していたものをまとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の
/// E5)。形式が使わない項目は、その形式では読まない:
/// - PDF はカバーの指定(`coverOverride`)・言語(`language`)・付記(`notes`)・並べ替え用の巻数(`volumeSort`)を読まない。PDF には EPUB の
///   properties="cover-image" のような「ページではない埋め込み画像」の仕組みが無く、1ページ目がカバーとして扱われる(Quick Look・
///   Acrobat 等の慣習)ので、カバー専用の指定機能自体を省いた(ユーザーの意向)。ページ単位のレイアウト(EPUB の
///   rendition:page-spread-left/right)に当たるものも PDF には無い(本全体への `/PageLayout` だけ。他のアプリが解釈できない独自の
///   形式は増やさない。ユーザー選択)。
/// - EPUB・PDF は `notes`・`volumeSort` を読まない(CBZ の ComicInfo だけの要素)。
struct BookExportInput {
    /// BookLoader で読み込んだ、並べ替え前・除外前の生の MangaBook(編集ウインドウと同じく、ViewerViewModel が加工した後の book では
    /// なく、除外済みページも含む全ページ一覧が要る)。
    let book: MangaBook
    let pageOrderOverride: [String]?
    /// pageKey(PageRef.sortKey) -> レイアウト状態。除外の判定と、EPUB の spine の properties・ComicInfo の `Page@DoublePage`
    /// (「単一ページ」指定のページ)に使う(PDF は除外の判定だけ)。
    let pageOverrides: [String: PageLayoutState]
    /// 本全体の読み方向。PreparedBook.readingDirection と同じく常に確定した値で、環境設定の既定値まで解決済み。
    /// EPUB は spine の page-progression-direction、PDF は `/ViewerPreferences` の `/Direction`、CBZ は `Manga` 要素
    /// (右開きなら `YesAndRightToLeft`)。
    let readingDirection: ReadingDirection
    /// 本ごとの見開き/単ページの強制指定。指定が無ければ nil(EPUB の rendition:spread・PDF の `/PageLayout` 自体を書かない)。
    var forcedDisplayMode: DisplayMode? = nil
    /// ページ順に並んでいる必要はない(書き出し側で実際の出力順に変換する)。
    let bookmarks: [ExportBookmark]
    var coverOverride: ExportCoverOverride? = nil
    /// 書き出しウインドウのタイトル欄で編集された値(Apple Books 互換性。ユーザー要望)。空文字/nil なら book.title
    /// (元のファイル/フォルダ名相当)をそのまま使う。
    let titleOverride: String?
    /// 著者名欄で編集された値。空文字/nil なら著者を書かない(dc:creator・PDF の Author・`Writer`/`Penciller`)。
    let author: String?
    /// メタデータ DB に登録されているシリーズ名。EPUB・PDF は空文字/nil ならシリーズ情報を書かない(PDF は XMP 自体を埋め込まない。
    /// 理由は PDFXMPMetadata.packet のコメント)。CBZ は空ならタイトルを `Series` に入れる(Kavita はシリーズ名を重視するため、
    /// 単巻の本でも 1 つのシリーズとして認識させたい)。
    let series: String?
    /// 巻数。series が空の場合は使わない(EPUB・PDF)。
    ///
    /// **EPUB・PDF には数値として解釈できる文字列(または空文字/nil)だけを渡すこと。** EPUB3 の group-position は数値必須で、
    /// 非数値を書くと epubcheck がエラーにする。Calibre の `calibreSI:series_index` も数値として読まれる。呼び出し側は
    /// BookMetadata.exportableVolumeSort を通してから渡す。**CBZ は生の文字列のまま** ―― ComicInfo の `Number` は xs:string で、
    /// 「上」「下」もそのまま書ける(`volumeSort` があるときは使わない)。
    let seriesIndex: String?
    /// BCP 47 の言語タグ("ja"/"en"など)。アプリの表示言語設定から解決した値(BookExportViewModel.exportLanguageCode)。
    ///
    /// EPUB の dc:language(以前は常に "und" で出していたが、Kindle Previewer がこれをエラーとして弾く。画像ベースのコミックで本文が
    /// 無く、言語を機械的に判定する手立てが無いため。空文字/nil なら "en"。dc:language は EPUB3 の必須要素)、CBZ の `LanguageISO`
    /// (空文字/nil なら要素自体を書かない)。
    var language: String? = nil
    /// 2 人目以降の著者(qooMeta の欄。2026-09-21)。`author` に続けて書く。
    var additionalAuthors: [String] = []
    /// ジャンル(dc:subject・Document Info の `Subject`・`Genre`)。空なら書かない(CBZ は引き継いだ値に触れない)。
    var genre: String? = nil
    /// 情報(名前の中の付記。CBZ の `Notes`)。空なら引き継いだ値に触れない。原作とイベントは ComicInfo v2.0 に合う要素が無い
    /// (`Tags` は v2.1 草案)ので書かない。
    var notes: String? = nil
    /// 巻数(並べ替え用。qooMeta の `volumeSort`)を書き出す文字列にしたもの(BookMetadataRow.exportableVolumeText)。CBZ は、あれば
    /// `seriesIndex` の代わりに `Number` へ書く(CbzExporter.export のコメント)。
    var volumeSort: String? = nil
    /// ページごとの画像の向き(PageRotationOverride。pageKey → 元の画素から見た時計回りの回転。2026-11-23)。書き出す画像はこの向きの
    /// 画素にする(ユーザー要望: 書き出しはアプリが記録した向きに従う。ファイルの向きの指定と食い違えばアプリの記録が勝つ)。
    var pageRotations: [String: Int] = [:]
}

/// 書き出しのオプション(3 つの形式に共通。形式が持たない項目は読まれない ―― 画面に出すかは `BookExportFormat` が決める)。
struct BookExportOptions: Equatable {
    /// 画像ファイルの連番リネーム。ON の場合、書き出す順序(ページ順の補正を反映済み)を基準に、桁数可変の連番("000.jpg" など)へ変える。
    /// **CBZ では既定 ON** ―― CBZ には読み順を表すメタデータが無く、どのリーダーもファイル名の並び順だけでページ順を決めるため、
    /// 並べ替え・除外をした本は連番にしないと書き出した先で元の順に戻る(spine が読み順を持つ EPUB とは事情が違う)。
    /// PDF はページごとの画像ファイル名という概念が無い。
    var renumberImagesSequentially = false
    /// 除外(非表示)ページを含めるか。
    var includeExcludedPages = false
    /// ComicInfo.xml の `Volume` 要素にも巻数を書き出すか(CBZ だけ)。
    ///
    /// Kavita は `Volume` を「巻」として扱うため ON にすると表示が正確になるが、Komga は `Volume` をシリーズ名へ
    /// `<Series> (<Volume>)` の形で連結するため、巻ごとに別シリーズへ分裂しうる(ComicInfo.volume のコメント)。どちらの
    /// サーバーを使うかで正解が変わるので、ユーザーが選べるようにしてある。
    var writesVolumeElement = false
}

extension BookExportOptions {
    /// 環境設定「レイアウト」の既定値。
    @MainActor
    init(defaultsFor format: BookExportFormat, in preferences: AppPreferences) {
        self.init(
            renumberImagesSequentially: preferences.bookExportRenumbersImages(for: format),
            includeExcludedPages: preferences.bookExportIncludesExcludedPages(for: format),
            writesVolumeElement: preferences.bookExportWritesVolumeElement
        )
    }
}

/// 本の書き出し(CBZ・EPUB・PDF)が共通に使う、書き出すページの用意・書誌の整え方・失敗の知らせ(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B1)。3 つの書き出しが同じ前半をそれぞれ写していたものをまとめた。
nonisolated struct BookExportSource {
    private let book: MangaBook
    /// 書き出す順のページ(除外を落とし、並べ替えを反映したもの)。1 枚以上ある。
    let orderedPages: [PageRef]
    /// pageKey → 元の book.pages の位置(PageLoader は元の並びのまま本を持っているため)。
    let originalIndexByKey: [String: Int]
    let pageLoader: PageLoader

    /// - Throws: 書き出せるページが 1 枚も無ければ `BookExportError.noEligiblePages`。
    init(_ input: BookExportInput, options: BookExportOptions) throws {
        book = input.book
        let excludedKeys: Set<String> = options.includeExcludedPages
            ? []
            : input.pageOverrides.excludedKeys
        orderedPages = EffectivePageOrder.orderedPages(
            for: book, pageOrderOverride: input.pageOrderOverride, excludedKeys: excludedKeys
        )
        guard !orderedPages.isEmpty else { throw BookExportError.noEligiblePages }
        var indexByKey: [String: Int] = [:]
        for (index, page) in book.pages.enumerated() { indexByKey[page.sortKey] = index }
        originalIndexByKey = indexByKey
        // リソースモニタには本の名前を出さない(書き出しはシークレットウインドウの本でも走る)。
        pageLoader = PageLoader(book: book, memoryUsageRole: .exporting, rotationOverrides: input.pageRotations)
    }

    func unavailable(_ page: PageRef) -> BookExportError {
        .pageImageUnavailable(pageName: page.location(inBookAt: book.sourceURL).fullPath)
    }

    /// 書き出す画像の拡張子。PDF の場合だけ実際に埋め込まれている画像の形式(JPEG→jpg / 可逆形式→png)から決まるため、PageLoader に
    /// 問い合わせる。対応していない形式や読み出せないページがあればここでエラーになり、書き出し先を作る前に中断できる
    /// (書き込みのループで初めて気付くと、途中まで書いたファイルが残る)。
    func imageFileExtension(of page: PageRef) async throws -> String {
        guard let index = originalIndexByKey[page.sortKey] else { throw unavailable(page) }
        return try await read(page) { [pageLoader] in try await pageLoader.exportableImageFileExtension(at: index) }
    }

    func image(of page: PageRef) async throws -> (data: Data, fileExtension: String) {
        guard let index = originalIndexByKey[page.sortKey],
              let image = try await read(page, { [pageLoader] in try await pageLoader.exportableImage(at: index) })
        else { throw unavailable(page) }
        return image
    }

    /// `page` を読む。途中で応答しなくなったら、読めなかったページとして投げる(待ち続けると残りの本を書き出せず、中止も効かない)。
    func read<Value: Sendable>(_ page: PageRef, _ body: @escaping @Sendable () async throws -> Value) async throws -> Value {
        do { return try await FileSystem.withDeadline { try await body() } } catch is ItemProblem { throw unavailable(page) }
    }

    /// カバーに選んだが書き出すページに無い(除外した)ページの画像。読めない・本からもう無くなっているなら投げる
    /// (選んだものと違うカバーで黙って書き出さない。2026-12-27)。
    func coverImage(forPageKey pageKey: String) async throws -> (data: Data, fileExtension: String) {
        guard let index = originalIndexByKey[pageKey] else { throw BookExportError.coverImageUnavailable }
        return try await image(of: book.pages[index])
    }
}

/// 書き出す画像のファイル名を、出力順に 1 つずつ決める。連番リネームが OFF のときだけ元の名前を活かす。
///
/// 元が PDF の本は、ページに「元のファイル名」という単位が無いため、連番リネームの設定に関わらず常にページ順の6桁連番にする
/// (ユーザー指定)。ほかの本の連番の桁数は、出力するページ数の桁数に応じて可変(例: 100ページなら3桁で"000"〜)。
nonisolated struct ExportImageNames {
    private let isPDFSource: Bool
    private let renumbers: Bool
    private let digitWidth: Int
    private var count = 0
    private var used: Set<String> = []

    init(pages: [PageRef], imageCount: Int, options: BookExportOptions) {
        isPDFSource = pages.first.map { if case .pdf = $0.source { true } else { false } } ?? false
        renumbers = options.renumberImagesSequentially
        digitWidth = String(imageCount).count
    }

    mutating func next(base: String, extension ext: String) -> String {
        defer { count += 1 }
        if isPDFSource { return String(format: "%06d.%@", count + 1, ext) }
        if renumbers { return String(format: "%0\(digitWidth)d.%@", count, ext) }
        return PageFileName.unique(base: base, extension: ext, numbering: .hyphen, used: &used)
    }
}

extension ZipWriter {
    /// 1 エントリを FileSystem の上で書く(`addEntry`)。
    nonisolated func add(_ path: String, _ data: Data, compressed: Bool = true) async throws {
        try await FileSystem.run { try self.addEntry(path: path, data: data, compressed: compressed, access: $0) }
    }

    /// `item` に書き出しの zip を作って `body` で中身を書き、閉じる。
    ///
    /// zip の作成と書き込みは FileSystem の上で(書庫の共通部品の ZipWriter。1 エントリずつ。2026-10-11 の規約監査)。
    /// 閉じる(最後の吐き出しと fclose)のも FileSystem の上で(ZipWriter.close)。
    nonisolated static func export(
        _ format: BookExportError.Format, to item: PendingItem, body: (ZipWriter) async throws -> Void
    ) async throws -> Written {
        do {
            let archive = try await FileSystem.run { try ZipWriter.create(at: item, access: $0) }
            try await body(archive)
            await FileSystem.run { archive.close(access: $0) }
            return .zip(entryCount: archive.entryCount)
        } catch let error as BookExportError {
            throw error
        } catch let error as PDFImageExtractor.ExtractionError {
            throw error // 書き込みの失敗ではなく、ページの画像の失敗(文に「書き込めませんでした」を付けない)
        } catch {
            throw BookExportError.writeFailed(format, underlying: error)
        }
    }
}

/// 書き出す書誌の値の整え方。前後の空白を落とし、空なら無いものとし、NFC へ揃える(元のファイル・フォルダ名から来る文字列が NFD のまま
/// 出ると Windows で濁点が分離して見える ―― `nfcNormalizedForExport` のコメント)。
nonisolated enum ExportText {
    /// 空白を落として空なら nil、あれば NFC。
    static func cleaned(_ value: String?) -> String? {
        value?.nonBlank.map(nfcNormalizedForExport)
    }

    /// 題。上書きが空なら元の本の名前。
    static func title(override: String?, book: MangaBook) -> String {
        nfcNormalizedForExport(override?.nonBlank ?? book.title)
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
    /// 不正な EPUB になる(リーダーによってはファイル自体を開けなくなる)。PDF も同じ(2026-12-27 まで黙って飛ばしていた)。
    case pageImageUnavailable(pageName: String)
    /// 本の一部(中の書庫・PDF・EPUB・フォルダ)を読めなかった(`MangaBook.isIncomplete`)。理由は上と同じ。
    case bookIncomplete
    /// カバーに選んだ画像を用意できなかった(ファイルが無い・ゴミ箱の中・ボリュームが繋がっていない・読めない、選んだページが本に無い)。
    case coverImageUnavailable
    /// PDFコンテキスト自体の作成に失敗した(書き込み先に書き込めない等)。
    case creationFailed
    case writeFailed(Format, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noEligiblePages:
            return AppLanguage.currentLocale.text("This book has no pages to export (all pages may be excluded).")
        case .pageImageUnavailable(let pageName):
            return AppLanguage.currentLocale.text("Couldn't read the image for page “%@”, so this book can't be exported.", pageName)
        case .bookIncomplete:
            return AppLanguage.currentLocale.text("Some of the files or folders in this book couldn't be read, so it can't be exported.")
        case .coverImageUnavailable:
            return AppLanguage.currentLocale.text("Couldn't read the cover image, so this book can't be exported. Check where the image is, or choose it again.")
        case .creationFailed:
            return AppLanguage.currentLocale.text("Couldn't create the PDF file.")
        case .writeFailed(let format, let underlying):
            let template = switch format {
            case .cbz: AppLanguage.currentLocale.text("Couldn't write the CBZ file: %@")
            case .epub: AppLanguage.currentLocale.text("Couldn't write the EPUB file: %@")
            case .pdf: AppLanguage.currentLocale.text("Couldn't write the PDF file: %@")
            }
            return String(format: template, PosixFailure.reason(underlying))
        }
    }
}
