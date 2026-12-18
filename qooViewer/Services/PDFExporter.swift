import Foundation
import CoreGraphics
import ImageIO

/// PDF書き出しのオプション。EpubExportOptionsと異なりrenumberImagesSequentially相当の項目は
/// 無い(PDFはページごとに独立したファイルを持たず、1つのファイルへ直接描画するため、
/// 画像ファイル名という概念自体が無い)。
struct PDFExportOptions {
    /// 除外(非表示)ページを含めるか。false(既定)なら除外ページはPDFに含めない
    /// (EpubExportOptions.includeExcludedPagesと同じ既定)。
    var includeExcludedPages: Bool
}

/// 1冊分のPDF書き出しに必要な材料。EpubExportInputのPDF版だが、以下の理由でEPUB版に
/// あった項目の一部を持たない(呼び出し元のPDFExportViewModel.exportOneのコメント参照)。
///
/// - coverOverride: PDFにはEPUBのproperties="cover-image"のような「ページではない埋め込み
///   画像メタデータ」の仕組みが無く、実質的にPDFの1ページ目がカバーとして扱われる(Finderの
///   Quick Look・Acrobat等の慣習)。カバー専用の指定機能自体をPDF出力からは省いた
///   (ユーザーの意向)。
/// - ページ単位のレイアウト: EPUBのrendition:page-spread-left/rightに相当するものがPDFには
///   無い(本全体への指定である`/PageLayout`しかない)。qooViewer独自の表現を作ることもできるが、
///   他のアプリが一切解釈できない形式を新たに増やさない方針(ユーザー選択)。
struct PDFExportInput {
    /// BookLoaderで読み込んだ、並べ替え前・除外前の生のMangaBook(EpubExportInput.bookと同じ)。
    let book: MangaBook
    let pageOrderOverride: [String]?
    /// pageKey(PageRef.sortKey) -> レイアウト状態。除外(excluded)判定にのみ使う
    /// (見開き配置の情報自体はPDFには埋め込まないため、それ以外の値は参照しない)。
    let pageOverrides: [String: PageLayoutState]
    /// ページ順に並んでいる必要はない(書き出し側で実際の出力順に変換する)。
    let bookmarks: [ExportBookmark]
    /// Apple Books互換性の項目と同じ考え方(EpubExportInput.titleOverride参照)。
    /// 空文字/nilの場合はbook.titleをそのまま使う。
    let titleOverride: String?
    /// 空文字/nilの場合はPDFのAuthorメタデータを出力しない。
    let author: String?
    /// メタデータDBに登録されているシリーズ名。空文字/nilならXMPメタデータ自体を埋め込まない
    /// (理由はPDFXMPMetadata.packetのコメント参照)。
    let series: String?
    /// 巻数。seriesが空の場合は使わない。
    ///
    /// **数値として解釈できる文字列(または空文字/nil)だけを渡すこと。** Calibreの
    /// `calibreSI:series_index`は数値(float)として読まれるため、非数値を書くと往復できない
    /// (EpubExportInput.seriesIndexと同じ制約。呼び出し側は
    /// BookMetadata.exportableVolumeSortを通してから渡す)。
    let seriesIndex: String?
    /// 本全体の読み方向。`/ViewerPreferences`の`/Direction`として埋め込む。
    /// PreparedBook.readingDirectionと同じく常に確定した値で、環境設定の既定値まで解決済み。
    let readingDirection: ReadingDirection
    /// 本ごとの見開き/単ページの強制指定。`/PageLayout`として埋め込む。
    /// 指定が無ければnil(その場合は`/PageLayout`自体を書かない)。
    let forcedDisplayMode: DisplayMode?
    /// 2 人目以降の著者(qooMeta の欄。2026-09-21)。`Author` に「, 」でつなぐ。
    var additionalAuthors: [String] = []
    /// ジャンル。Document Info の `Subject` に書く。
    var genre: String? = nil
    /// ページごとの画像の向き(PageRotationOverride。pageKey → 元の画素から見た時計回りの回転。2026-11-23)。書き出す画像はこの向きの
    /// 画素にする(ユーザー要望: 書き出しはアプリが記録した向きに従う。ファイルの向きの指定と食い違えばアプリの記録が勝つ)。
    var pageRotations: [String: Int] = [:]
}

enum PDFExportError: LocalizedError {
    /// 除外設定・空のページ一覧などにより、書き出せるページが1枚も無かった。
    case noEligiblePages
    /// PDFコンテキスト自体の作成に失敗した(書き込み先に書き込めない等)。
    case creationFailed
    case writeFailed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noEligiblePages:
            return String(localized: "This book has no pages to export (all pages may be excluded).", language: AppLanguage.currentLocale)
        case .creationFailed:
            return String(localized: "Couldn't create the PDF file.", language: AppLanguage.currentLocale)
        case .writeFailed(let underlying):
            return String(
                format: String(localized: "Couldn't write the PDF file: %@", language: AppLanguage.currentLocale),
                underlying.localizedDescription
            )
        }
    }
}

/// フォルダ・zip/cbz・rar/cbr・7z/cb7から読み込んだMangaBookとブックマーク情報を、qooViewer
/// 自身のブックマークをPDFのアウトライン(しおり)として埋め込んだ1つのPDFファイルとして
/// 書き出す。EpubExporterのPDF版(設計としてはEPUB書き出し機能と対になる)。
///
/// シリーズ名・巻数(Calibre互換のXMP)と、本全体の読み方向・見開き強制(`/ViewerPreferences`・
/// `/PageLayout`)は、CoreGraphicsのPDFコンテキストからは書き込めないため、閉じたあとに
/// PDFCatalogAugmenterが増分更新で書き加える(理由と仕組みはそちらのコメント参照)。
///
/// 画像を直接PDFページとして描画する(EpubExporterのようなXHTMLラッパー相当のものは無い)。
/// PDFの生成自体はCoreGraphicsのCGContext(PDFコンテキスト)を使う。ページ描画に使っている
/// 既存のCGPDFDocument(読み取り専用)とは別のAPI(CGPDFContextCreateWithURL系)だが、
/// 同じCoreGraphicsフレームワークの標準APIのため追加の依存は不要。
///
/// nonisolated: BookLoader/EpubExporterと同じくメインスレッド外(PDFExportWindowが管理する
/// バックグラウンドタスク)から呼ばれるため、Xcode 26既定のMainActor自動分離の対象外にしている。
nonisolated enum PDFExporter {
    /// **`@concurrent`**(2026-10-05 の効率の監査 A4)。この型は `nonisolated` だが、Approachable Concurrency の下の `nonisolated async`
    /// は呼び出し側のアクタで走る(`BookPageListCache.pageList(forBookID:)` のコメント)。書き出しの VM(`@MainActor`)から呼ばれるので、
    /// 以前は画像の取り出し・圧縮・形式の変換・書き込みがすべてメインで走り、書き出しの間ほかのウインドウの操作が引っかかった。
    @concurrent static func export(_ input: PDFExportInput, options: PDFExportOptions, to destination: WriteTarget) async throws {
        let excludedKeys: Set<String> = options.includeExcludedPages
            ? []
            : Set(input.pageOverrides.filter { $0.value == .excluded }.map(\.key))
        let orderedPages = EffectivePageOrder.orderedPages(
            for: input.book, pageOrderOverride: input.pageOrderOverride, excludedKeys: excludedKeys
        )
        guard !orderedPages.isEmpty else { throw PDFExportError.noEligiblePages }

        // pageKey -> 元のbook.pagesのインデックス(PageLoaderは元の並びのままbookを保持しているため。
        // EpubExporter.exportの同名の変数と同じ役割)。
        var originalIndexByKey: [String: Int] = [:]
        for (index, page) in input.book.pages.enumerated() { originalIndexByKey[page.sortKey] = index }

        // リソースモニタには本の名前を出さない(書き出しはシークレットウインドウの本でも走る)。
        let pageLoader = PageLoader(
            book: input.book, memoryUsageRole: .exporting, rotationOverrides: input.pageRotations
        )

        // book.titleは元のファイル/フォルダ名。PDFにファイル名は入らないが、書誌メタデータは
        // EPUB/CBZと同じくNFCへ揃える(nfcNormalizedForExportのコメント参照)。
        let trimmedTitleOverride = input.titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bookTitle = nfcNormalizedForExport(
            (trimmedTitleOverride?.isEmpty == false) ? trimmedTitleOverride! : input.book.title
        )
        let trimmedAuthor = input.author?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (trimmedAuthor?.isEmpty == false) ? trimmedAuthor.map(nfcNormalizedForExport) : nil

        // 著者の並び。Info辞書へは「, 」でつないで、XMPへは1人ずつ書く(同じ並びから作る)。
        let authors: [String] = author.map { author in
            [author] + input.additionalAuthors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.map(nfcNormalizedForExport)
        } ?? []
        let trimmedGenre = input.genre?.trimmingCharacters(in: .whitespacesAndNewlines)
        let genre = (trimmedGenre?.isEmpty == false) ? trimmedGenre.map(nfcNormalizedForExport) : nil

        var auxiliaryInfo: [String: Any] = [kCGPDFContextTitle as String: bookTitle]
        if !authors.isEmpty {
            auxiliaryInfo[kCGPDFContextAuthor as String] = authors.joined(separator: ", ")
        }
        if let genre {
            auxiliaryInfo[kCGPDFContextSubject as String] = genre
        }
        // シリーズ名・巻数はここ(Document Info辞書)には書かない。以前はKeywordsへ
        // `series:シリーズ名, series_index:巻数番号`という独自形式で埋めていたが、
        // Calibre互換のXMPへ移行した(経緯はPDFXMPMetadataのコメント参照)。XMPは
        // CGPDFContextからは書けないため、下でPDFを閉じたあとに書き加える。

        // ブックマーク → アウトライン用に、元のpageKeyから実際に書き出したPDFページ番号
        // (1始まり、kCGPDFOutlineDestinationの仕様に合わせる)を求める。画像の取得に失敗して
        // ページ自体を書き出せなかった場合はここに追加しないため、そのページを指すブックマークは
        // 後段で自動的に読み飛ばされる。
        //
        // 画像はpageLoader.fullResolutionImage(ImageDecoder.decode経由)ではなく、
        // rawImageData(生のバイト列)からCGImageSourceCreateImageAtIndexで直接作る。
        // ImageDecoder.decodeはCGImageSourceCreateThumbnailAtIndexを使っており、
        // (ページ表示用に)常に新規のビットマップとして再デコードする作りのため、元がJPEGの場合
        // でも圧縮元データとの結び付きが失われる。これをそのままCGContextへdraw()すると、
        // CoreGraphics側はPDF内に再度(可逆圧縮相当で)エンコードし直すため、ファイルサイズが
        // 元のアーカイブより大幅に(実測で1桁以上)膨れ上がることを確認した。
        // CGImageSourceCreateImageAtIndexで作ったCGImageは圧縮元データへの参照を保持したままに
        // なるため、等倍(スケーリング無し)でPDFページへ描画すると、CoreGraphicsが元のJPEG
        // 圧縮データをそのまま(再エンコードせずに)埋め込む「パススルー」が働き、EPUB書き出し
        // (zip内にraw bytesをそのまま格納)と同等のファイルサイズに収まる。
        //
        // EXIFの向きの指定は、このCGImageには反映されない(CGImageSourceCreateImageAtIndexは向きを見ない)し、PDFの描画も
        // 埋め込みJPEGの指定を無視する(2026-11-23 実測)。そこで**ページに貼るときの座標変換で**向きを付け、ページの寸法も
        // 回した後のものにする(ImageDecoder.orientedDrawing。座標変換を掛けてもパススルーは保たれることを実測)。埋め込むJPEGの
        // 指定は圧縮し直さずに1へ戻す(OrientationBaking.losslesslyResettingOrientation ―― 指定に従う描き手があっても二重に
        // 回らないように)。2026-11-23 までは向きを捨てていて、ビューアで正しく見えるページが書き出したPDFでは回る前の向きだった。
        //
        // バグ修正: 以前はこのループの前でPDFコンテキストを作り、ループを抜けた後で
        // 「1ページも書き出せなかった」と分かった時点でnoEligiblePagesを投げていた。この経路は
        // closePDF()を通らないうえ、その時点では既に上書き先の既存ファイルを削除し、空の
        // PDFファイルを作った後だったため、書き出しに失敗すると「元のPDFは消え、壊れた
        // ファイルだけが残る」状態になっていた。
        // 「書き出せるページが1枚でもあるか」の判定をコンテキスト生成より前に行うため、
        // 最初に描画できるページが見つかるまでコンテキストを作らない(=既存ファイルにも
        // 触れない)構成にする。1枚も無ければ、そもそも何も作らずにthrowするだけで済む。
        // ユーザー要望により、元がPDFの本もPDF書き出しの対象になった。その場合は画像を
        // 取り出して描き直すのではなく、元のページをそのままコピーする(CGContext.drawPDFPage)。
        // ページの内容をベクター・テキストも含めて丸ごと写すため、埋め込まれている画像の形式を
        // 問わず無劣化で、かつ再エンコードも発生しない
        // (ユーザー指示: PDF→PDFについては画像形式に関する制約は考えない)。
        // 元PDFはページごとに違いうる ―― フォルダ/書庫の中に複数のPDFが並んだ本
        // (ユーザー要望。BookLoader.collectPages参照)では、ページごとにどのPDFから来たかを
        // 見てそのつど開く必要がある。本そのものが1つのPDFなら、従来どおりここは1本しか作らない。
        // 書庫の中のPDFはバイト列をPageLoaderから受け取って開く(書庫のreaderはactorの外へ
        // 出さない、というこのアプリの約束に従う)。
        // 値がnilの項目は「開けなかったPDF」。同じPDFのページごとに取り出しを繰り返さない。
        var sourcePDFDocuments: [String: CGPDFDocument?] = [:]

        var pageNumberByOriginalKey: [String: Int] = [:]
        var pageNumber = 0
        var context: CGContext?
        for page in orderedPages {
            // 書き出しの「キャンセル」はページごとに見る(2026-10-04 の監査 TW-4。書きかけは呼び出し側が一時ファイルごと捨てる)。
            try Task.checkCancellation()
            guard let originalIndex = originalIndexByKey[page.sortKey] else { continue }

            // 描画に必要な材料(元PDFのページ、または画像)を先に用意する。用意できない
            // ページは飛ばす(この時点ではまだ書き出し先に触れない)。
            var sourcePage: CGPDFPage?
            var sourceGeometry: PDFPageGeometry?
            var image: CGImage?
            /// 画像のページの向きの指定(1〜8。上のコメント)。
            var imageOrientation = 1
            var mediaBox: CGRect
            if case .pdf(let container, let pdfPageIndex) = page.source {
                let key = container.cacheKey
                if sourcePDFDocuments[key] == nil {
                    switch container {
                    case .file(let url):
                        // 窓口の読み手で読む(ネットワーク上なら読み込み層 ―― mmap しない。openPDFDocument のコメント。2026-09-27 の監査)。
                        sourcePDFDocuments[key] = openPDFDocument(at: url)
                    case .entry:
                        sourcePDFDocuments[key] = await pageLoader.rawPDFFileData(at: originalIndex)
                            .flatMap { CGDataProvider(data: $0 as CFData) }
                            .flatMap { CGPDFDocument($0) }
                    }
                }
                guard let document = sourcePDFDocuments[key] ?? nil,
                      let pdfPage = document.page(at: pdfPageIndex + 1)
                else { continue }
                // 書き出すページは、元のページを Finder(PDFKit)で見たとおりの向き・範囲にしたもの(PDFPageGeometry)。
                // CGPDFContext はページに `/Rotate` を書けないので、回転は中身へ焼き込み、箱は見たときの寸法にする。
                // 利用者がビューアで向きを記録したページは、`/Rotate` の代わりにその向きで(PageRotationOverride。2026-11-23)。
                guard let geometry = PDFPageGeometry(page: pdfPage)?.overridingRotation(input.pageRotations[page.sortKey])
                else { continue }
                sourcePage = pdfPage
                sourceGeometry = geometry
                mediaBox = CGRect(origin: .zero, size: geometry.displayedSize)
            } else {
                guard let rawData = await pageLoader.rawImageData(at: originalIndex) else { continue }
                // 向きは、利用者がビューアで記録した向き(PageRotationOverride)があればそれ、無ければファイルの指定(2026-11-23)。
                // 埋め込む JPEG の指定は、どちらの場合も圧縮し直さずに 1 へ戻す(losslesslyResettingOrientation は指定の無い画像では nil)。
                let fileOrientation = OrientationBaking.orientation(of: rawData)
                let orientation = input.pageRotations[page.sortKey].map(PageRotation.orientation(for:)) ?? fileOrientation
                let data = fileOrientation == 1
                    ? rawData : (OrientationBaking.losslesslyResettingOrientation(rawData) ?? rawData)
                guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                      let decoded = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
                else { continue }
                image = decoded
                imageOrientation = orientation
                let drawing = ImageDecoder.orientedDrawing(of: decoded, orientation: orientation)
                mediaBox = CGRect(x: 0, y: 0, width: CGFloat(drawing.width), height: CGFloat(drawing.height))
            }

            // 最初に描画できるページが確定した、このタイミングで初めて書き出し先を作る。
            let pdfContext: CGContext
            if let context {
                pdfContext = context
            } else {
                // 書き出し先はいつも窓口が払い出したばかりの一時の項目(`BookExportViewModel.write` ―― `TemporaryKind.forPlacing`)なので、
                // 消しておく既存のファイルは無い(段 5 までは在れば消していた)。ページを描く CGContext はその場で書くので、描画と一緒に
                // このタスクの上に残る(docs/08「共通の流れ」)。
                // 書かせる枠組み(CGPDFContext)へは、書き先の許可を握った URL で(表 3 の frameworkURL の書く側)。
                let target = FileSystem.frameworkURL(writingTo: destination)
                guard let created = CGContext(
                    target.url as CFURL, mediaBox: nil, auxiliaryInfo as CFDictionary
                ) else {
                    throw PDFExportError.creationFailed
                }
                context = created
                pdfContext = created
            }

            pageNumber += 1
            pageNumberByOriginalKey[page.sortKey] = pageNumber

            pdfContext.beginPage(mediaBox: &mediaBox)
            if let sourcePage, let sourceGeometry {
                // 回転(`/Rotate`)・枠の原点・CropBox での切り取りを掛けてから写す。ビューアの描画(PageLoader.renderPDFPixels)と
                // 同じ PDFPageGeometry なので、画面で見たとおりのものが書き出される(2026-11-23 まではどちらも `/Rotate` を
                // 見ておらず、`/Rotate 180` のページは出力した PDF でも天地逆だった)。
                pdfContext.saveGState()
                sourceGeometry.prepare(pdfContext, scale: 1)
                pdfContext.drawPDFPage(sourcePage)
                pdfContext.restoreGState()
            } else if let image {
                // 向きは座標変換で付ける(上のコメント)。等倍で描くのでパススルーは保たれる。
                pdfContext.saveGState()
                ImageDecoder.orientedDrawing(of: image, orientation: imageOrientation).prepare(pdfContext)
                pdfContext.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                pdfContext.restoreGState()
            }
            pdfContext.endPage()
        }
        // contextがnilであることと「1ページも書き出せなかった」ことは同値(上のとおり、最初の
        // 1ページを描画する直前にしか生成しないため)。この時点ではまだ何も作っていないので、
        // 後始末の必要なくそのままthrowできる。
        guard let context else { throw PDFExportError.noEligiblePages }

        if let outline = makeOutline(bookmarks: input.bookmarks, pageNumberByOriginalKey: pageNumberByOriginalKey) {
            CGPDFContextSetOutline(context, outline)
        }
        context.closePDF()

        // Document Catalogにしか置けない情報を、書き終わったファイルへ追記する。
        // CGPDFContextにはこれらを書き込む手段が無い(PDFCatalogAugmenterのコメント参照)。
        // 追記(ファイルを読んで書き足す)は FileSystem の上で(2026-10-11 の規約監査)。
        let augmentation = PDFCatalogAugmenter.Augmentation(
            xmpPacket: PDFXMPMetadata.packet(
                title: bookTitle, authors: authors, subject: genre,
                series: input.series ?? "", seriesIndex: input.seriesIndex
            ),
            // 読み方向は常に書く。本ごとの上書きが無い場合でも環境設定の既定値まで
            // 解決済みの値が渡ってくるので、EPUB書き出しがspineの
            // page-progression-directionを常に出力しているのと同じ扱いにする
            // (EpubExportInput/PreparedBook.readingDirectionのコメント参照)。
            viewerPreferencesDirection: PDFStructureResolver.catalogDirectionName(
                for: input.readingDirection
            ),
            pageLayout: PDFStructureResolver.catalogPageLayoutName(
                for: input.forcedDisplayMode, direction: input.readingDirection
            )
        )
        try await FileSystem.run { access in try PDFCatalogAugmenter.apply(augmentation, to: destination, access: access) }
    }

    /// ブックマーク一覧を、CGPDFContextSetOutlineが受け取る形式のCFDictionary木へ変換する
    /// (kCGPDFOutlineTitle/kCGPDFOutlineDestination/kCGPDFOutlineChildrenの3キー。
    /// kCGPDFOutlineDestinationの値は1始まりのページ番号を表すCFNumber。
    /// CGPDFDocument.hのコメント、およびPDFStructureResolver.resolveOutlineが読み取り側で
    /// 使っているkCGPDFOutlineキー一式と対になる)。ネスト(章立て)は行わず、EPUBの目次と同じく
    /// フラットな一覧として埋め込む。1件も無ければnilを返す(アウトライン自体を設定しない)。
    private static func makeOutline(
        bookmarks: [ExportBookmark], pageNumberByOriginalKey: [String: Int]
    ) -> CFDictionary? {
        var children: [[String: Any]] = []
        for bookmark in bookmarks {
            guard let pageNumber = pageNumberByOriginalKey[bookmark.pageKey] else { continue }
            children.append([
                kCGPDFOutlineTitle as String: bookmark.name,
                kCGPDFOutlineDestination as String: pageNumber as NSNumber
            ])
        }
        guard !children.isEmpty else { return nil }
        return [kCGPDFOutlineChildren as String: children] as CFDictionary
    }
}
