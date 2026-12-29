import Foundation
import CoreGraphics
import ImageIO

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
/// nonisolated: BookLoader/EpubExporterと同じくメインスレッド外(書き出しのViewModelが管理する
/// バックグラウンドタスク)から呼ばれるため、Xcode 26既定のMainActor自動分離の対象外にしている。
nonisolated enum PDFExporter {
    /// **`@concurrent`**(2026-10-05 の効率の監査 A4)。この型は `nonisolated` だが、Approachable Concurrency の下の `nonisolated async`
    /// は呼び出し側のアクタで走る(`BookPageListCache.pageList(forBookID:)` のコメント)。書き出しの VM(`@MainActor`)から呼ばれるので、
    /// 以前は画像の取り出し・圧縮・形式の変換・書き込みがすべてメインで走り、書き出しの間ほかのウインドウの操作が引っかかった。
    @concurrent static func export(_ input: BookExportInput, options: BookExportOptions, to destination: PendingItem) async throws -> Written {
        let source = try BookExportSource(input, options: options)
        let pageLoader = source.pageLoader

        // book.titleは元のファイル/フォルダ名。PDFにファイル名は入らないが、書誌メタデータは
        // EPUB/CBZと同じくNFCへ揃える(nfcNormalizedForExportのコメント参照)。
        let bookTitle = ExportText.title(override: input.titleOverride, book: input.book)
        // 著者の並び。Info辞書へは「, 」でつないで、XMPへは1人ずつ書く(同じ並びから作る)。
        let authors = ExportText.authors(input.author, additional: input.additionalAuthors)
        let genre = ExportText.cleaned(input.genre)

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
        // (1始まり、kCGPDFOutlineDestinationの仕様に合わせる)を求める。
        //
        // 画像はpageLoader.image(ImageDecoder.decode経由)ではなく、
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
        // **用意できないページが 1 つでもあれば書き出しを止める**(2026-12-27。CBZ・EPUB と同じ)。以前は黙って飛ばし、ページの欠けた
        // PDF を成功にしていた。書きかけは `FileItems.place` が捨て、置き換える前のファイルは残る。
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
        // 開いたPDFは、表示と同じ本数だけ持つ(PDFDocumentCache。2026-12-27 まで全部を持ち続け、PDFの並んだ書庫で中身ぶん常駐した)。
        var sourceDocuments = PDFDocumentCache()

        // ページを描く CGContext はその場で書くので、描画と一緒にこのタスクの上に残る(docs/08「共通の流れ」)。
        // **自分で書く**(2026-12-26): URL を渡して書かせると、書き込みの失敗(容量不足・共有の切断)がどこからも返らず、
        // 途中で切れた PDF が成功として置かれる。
        let output = PDFOutput(file: try await FileSystem.run { try destination.createFile(using: $0) })
        guard let consumer = output.makeConsumer(), let context = CGContext(consumer: consumer, mediaBox: nil, auxiliaryInfo as CFDictionary)
        else { throw BookExportError.creationFailed }

        var pageNumberByOriginalKey: [String: Int] = [:]
        for (offset, page) in source.orderedPages.enumerated() {
            // 書き出しの「キャンセル」はページごとに見る(2026-10-04 の監査 TW-4。書きかけは`FileItems.place`が捨てる)。
            try Task.checkCancellation()
            guard let originalIndex = source.originalIndexByKey[page.sortKey] else { throw source.unavailable(page) }
            pageNumberByOriginalKey[page.sortKey] = offset + 1

            if case .pdf(let container, let pdfPageIndex) = page.source {
                var document = sourceDocuments.document(for: container) {
                    // 窓口の読み手で読む(ネットワーク上なら読み込み層 ―― mmap しない。openPDFDocument のコメント。2026-09-27 の監査)。
                    if case .file(let url) = container { openPDFDocument(at: url) } else { nil }
                }
                if document == nil, let data = try await source.read(page, { await pageLoader.rawPDFFileData(at: originalIndex) }) {
                    document = sourceDocuments.document(for: container) {
                        CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }
                    }
                }
                // 書き出すページは、元のページを Finder(PDFKit)で見たとおりの向き・範囲にしたもの(PDFPageGeometry)。
                // CGPDFContext はページに `/Rotate` を書けないので、回転は中身へ焼き込み、箱は見たときの寸法にする。
                // 利用者がビューアで向きを記録したページは、`/Rotate` の代わりにその向きで(PageRotationOverride。2026-11-23)。
                guard let pdfPage = document?.page(at: pdfPageIndex + 1),
                      let geometry = PDFPageGeometry(page: pdfPage)?.overridingRotation(input.pageRotations[page.sortKey])
                else { throw source.unavailable(page) }
                var mediaBox = CGRect(origin: .zero, size: geometry.displayedSize)
                context.beginPage(mediaBox: &mediaBox)
                // 回転(`/Rotate`)・枠の原点・CropBox での切り取りを掛けてから写す。ビューアの描画(PageLoader.renderPDFPixels)と
                // 同じ PDFPageGeometry なので、画面で見たとおりのものが書き出される(2026-11-23 まではどちらも `/Rotate` を
                // 見ておらず、`/Rotate 180` のページは出力した PDF でも天地逆だった)。
                geometry.draw(pdfPage, in: context, scale: 1, onWhite: false)
            } else {
                guard let rawData = try await source.read(page, { await pageLoader.rawImageData(at: originalIndex) })
                else { throw source.unavailable(page) }
                // 向きは、利用者がビューアで記録した向き(PageRotationOverride)があればそれ、無ければファイルの指定(2026-11-23)。
                // 埋め込む JPEG の指定は、どちらの場合も圧縮し直さずに 1 へ戻す(losslesslyResettingOrientation は指定の無い画像では nil)。
                var imageSource = CGImageSourceCreateWithData(rawData as CFData, nil)
                let fileOrientation = imageSource.map { OrientationBaking.orientation(of: $0) } ?? 1
                let orientation = input.pageRotations[page.sortKey].map(PageRotation.orientation(for:)) ?? fileOrientation
                if fileOrientation != 1, let reset = OrientationBaking.losslesslyResettingOrientation(rawData) {
                    imageSource = CGImageSourceCreateWithData(reset as CFData, nil)
                }
                // 素通しの JPEG でも、貼ると画素が全部展開される(2026-12-27 の実測)ので、読み込みと同じ画素数の上限を掛ける。
                guard let imageSource,
                      ImageDecoder.hasAcceptablePixelCount(imageSource),
                      let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
                else { throw source.unavailable(page) }
                let drawing = ImageDecoder.orientedDrawing(of: image, orientation: orientation)
                var mediaBox = CGRect(x: 0, y: 0, width: CGFloat(drawing.width), height: CGFloat(drawing.height))
                context.beginPage(mediaBox: &mediaBox)
                // 向きは座標変換で付ける(上のコメント)。等倍で描くのでパススルーは保たれる。
                context.saveGState()
                drawing.prepare(context)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                context.restoreGState()
            }
            context.endPage()
        }

        // ブックマーク一覧を、CGPDFContextSetOutlineが受け取る形式のCFDictionary木へ変換する
        // (kCGPDFOutlineTitle/kCGPDFOutlineDestination/kCGPDFOutlineChildrenの3キー。
        // kCGPDFOutlineDestinationの値は1始まりのページ番号を表すCFNumber。
        // CGPDFDocument.hのコメント、およびPDFStructureResolver.resolveOutlineIfReadableが読み取り側で
        // 使っているkCGPDFOutlineキー一式と対になる)。ネスト(章立て)は行わず、EPUBの目次と同じく
        // フラットな一覧として埋め込む。1件も無ければnilを返す(アウトライン自体を設定しない)。
        let makeOutline: CFDictionary?
        let bookmarks = input.bookmarks
        var children: [[String: Any]] = []
        for bookmark in bookmarks {
            guard let pageNumber = pageNumberByOriginalKey[bookmark.pageKey] else { continue }
            children.append([
                kCGPDFOutlineTitle as String: bookmark.name,
                kCGPDFOutlineDestination as String: pageNumber as NSNumber
            ])
        }
        if !children.isEmpty {
            makeOutline = [kCGPDFOutlineChildren as String: children] as CFDictionary
        } else {
            makeOutline = nil
        }
        if let outline = makeOutline {
            CGPDFContextSetOutline(context, outline)
        }
        context.closePDF()
        do {
            try await FileSystem.run { _ in try output.finish() }
        } catch {
            throw BookExportError.writeFailed(.pdf, underlying: error)
        }

        // Document Catalogにしか置けない情報を、書き終わったファイルへ追記する。
        // CGPDFContextにはこれらを書き込む手段が無い(PDFCatalogAugmenterのコメント参照)。
        // 追記(ファイルを読んで書き足す)は FileSystem の上で(2026-10-11 の規約監査)。
        let augmentation = PDFCatalogAugmenter.Augmentation(
            xmpPacket: PDFXMPMetadata.packet(
                title: bookTitle, authors: authors, subject: genre,
                series: ExportText.cleaned(input.series) ?? "", seriesIndex: ExportText.cleaned(input.seriesIndex)
            ),
            // 読み方向は常に書く。本ごとの上書きが無い場合でも環境設定の既定値まで
            // 解決済みの値が渡ってくるので、EPUB書き出しがspineの
            // page-progression-directionを常に出力しているのと同じ扱いにする
            // (BookExportInput/PreparedBook.readingDirectionのコメント参照)。
            viewerPreferencesDirection: PDFStructureResolver.catalogDirectionName(
                for: input.readingDirection
            ),
            pageLayout: PDFStructureResolver.catalogPageLayoutName(
                for: input.forcedDisplayMode, direction: input.readingDirection
            )
        )
        try await FileSystem.run { access in try PDFCatalogAugmenter.apply(augmentation, to: .pending(destination), access: access) }
        return .file
    }

    /// CGPDFContext が書くバイト列の受け口。書けなかった理由を覚えておく(CoreGraphics は、書けなくても描き続けて何も言わない)。
    /// 数バイトずつ来るので、溜めてから書く(そのまま書くと、60 ページの書き出しが 4 倍かかった ―― 2026-12-26 の実測)。
    private final class PDFOutput: @unchecked Sendable {
        private let file: WritableFile
        private var buffer = Data()
        private var failure: (any Error)?

        init(file: WritableFile) {
            self.file = file
        }

        private func flush() {
            defer { buffer.removeAll(keepingCapacity: true) }
            guard failure == nil else { return }
            do { try file.write(buffer) } catch { failure = error }
        }

        /// 残りを書いて閉じる。途中で書けなかったなら、その理由を投げる。
        func finish() throws {
            flush()
            if let failure { throw failure }
            try file.close()
        }

        func makeConsumer() -> CGDataConsumer? {
            var callbacks = CGDataConsumerCallbacks(
                putBytes: { info, bytes, count in
                    guard let info else { return 0 }
                    let output = Unmanaged<PDFOutput>.fromOpaque(info).takeUnretainedValue()
                    output.buffer.append(bytes.assumingMemoryBound(to: UInt8.self), count: count)
                    if output.buffer.count >= 1 << 20 { output.flush() }
                    return output.failure == nil ? count : 0
                },
                releaseConsumer: { info in
                    if let info { Unmanaged<PDFOutput>.fromOpaque(info).release() }
                }
            )
            return CGDataConsumer(info: Unmanaged.passRetained(self).toOpaque(), cbks: &callbacks)
        }
    }
}
