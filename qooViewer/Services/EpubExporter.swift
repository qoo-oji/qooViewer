import Foundation
import ImageIO

/// EpubStructureResolverの逆方向。フォルダ・zip/cbz・rar/cbr・7z/cb7から読み込んだMangaBookと
/// レイアウト・ブックマーク情報を、固定レイアウト(pre-paginated)のコミックEPUBとして書き出す
/// (設計コンセプト7節)。
///
/// 画像を直接spineに置く簡易方式ではなく、ページごとに画像を全画面表示する最小限のXHTML
/// ラッパー(+インラインCSS)を生成する(7.4節、他の一般的なEPUBリーダーでも正しく開けるように
/// するため)。zip の書き込みは書庫の共通部品の `ZipWriter`(中は ZIPFoundation ―― 読み込みの `ZipArchiveReader` と同じ
/// パッケージ)。
///
/// nonisolated: BookLoader/PageLoaderと同じくメインスレッド外(書き出しのViewModelが管理する
/// バックグラウンドタスク)から呼ばれるため、Xcode 26既定のMainActor自動分離の対象外にしている。
nonisolated enum EpubExporter {
    private static let textDirectory = "Text"
    private static let imagesDirectory = "Images"

    /// ページ画像のピクセル寸法。Kindle向けのoriginal-resolutionメタデータを決めるために
    /// ページごとの実寸を集計するので、辞書のキーにできるHashableな型にしてある。
    private struct PixelSize: Hashable {
        let width: Int
        let height: Int
    }

    private struct PreparedPage {
        /// 元のPageRef.sortKey(pageOverrides/bookmarksとの突き合わせに使う)。
        let originalPageKey: String
        let imageFileName: String
        let xhtmlFileName: String
        let spreadPosition: PageSpreadPosition?
    }

    /// カバー画像の解決結果(ユーザー要望: EPUB出力時のカバー画像を選択・変更できるように
    /// したい)。
    private enum ResolvedCover {
        /// カバーが、書き出し済みのprepared配列内の既存ページと同じ画像を指す場合の
        /// インデックス。この場合は新たにファイルを追加せず、既存の画像manifest項目に
        /// properties="cover-image"を付け足すだけで済む。
        case page(Int)
        /// 既存ページの画像を使い回せない(専用ファイル、または除外設定によりspineに
        /// 含まれない既存ページをカバーに選んだ)場合に、別途zipへ追加する画像ファイルの情報。
        case file(name: String, data: Data, mediaType: String)
    }

    /// input.coverOverrideに従って、実際にカバーとして使う画像を決定する。選ばれていない・用意できないときは、
    /// 実質的な先頭ページ。
    private static func resolveCover(input: BookExportInput, prepared: [PreparedPage], source: BookExportSource) async -> ResolvedCover {
        switch input.coverOverride {
        case .existingPage(let pageKey):
            if let index = prepared.firstIndex(where: { $0.originalPageKey == pageKey }) { return .page(index) }
            // 除外設定により選んだページが実際のspineに含まれていない場合でも、カバーとしては
            // 使えるようにする(ユーザー要望を汲んだ挙動)。専用ファイルとして別途埋め込む。
            if let image = await source.coverImage(forPageKey: pageKey),
               let cover = standaloneCoverFile(data: image.data, sourceExtension: image.fileExtension, besides: prepared) { return cover }
        case .externalFile(let data, let ext):
            // 変換に失敗した(壊れている・デコードできない)場合は、カバー指定だけを諦めて
            // 既定のカバー(先頭ページ)へ落とす。本の書き出し自体は続けられる。
            if let cover = standaloneCoverFile(data: data, sourceExtension: ext, besides: prepared) { return cover }
        case nil: break
        }
        return .page(0)
    }

    /// 本に含まれない専用ファイルとして埋め込むカバー画像。EPUBへそのまま入れられない形式は
    /// ページ画像と同じくPNGへ変換する(passthroughImageExtensions参照)。名前は cover で、同じ名前のページがあれば番号を付ける。
    private static func standaloneCoverFile(
        data: Data, sourceExtension ext: String, besides pages: [PreparedPage]
    ) -> ResolvedCover? {
        let exportExtension = epubImageFileExtension(forSource: ext)
        guard let exportData = epubImageData(data, sourceExtension: ext) else { return nil }
        var used = Set(pages.map { $0.xhtmlFileName.lowercased() })
        let xhtmlFileName = PageFileName.unique(base: "cover", extension: "xhtml", numbering: .hyphen, used: &used)
        return .file(
            name: (xhtmlFileName as NSString).deletingPathExtension + "." + exportExtension, data: exportData,
            mediaType: ImageFileFormat.mediaType(forExtension: exportExtension)
        )
    }

    // MARK: - 書き出し

    /// **`@concurrent`**(2026-10-05 の効率の監査 A4)。この型は `nonisolated` だが、Approachable Concurrency の下の `nonisolated async`
    /// は呼び出し側のアクタで走る(`BookPageListCache.pageList(forBookID:)` のコメント)。書き出しの VM(`@MainActor`)から呼ばれるので、
    /// 以前は画像の取り出し・圧縮・形式の変換・書き込みがすべてメインで走り、書き出しの間ほかのウインドウの操作が引っかかった。
    @concurrent static func export(_ input: BookExportInput, options: BookExportOptions, to destination: PendingItem) async throws -> Written {
        let source = try BookExportSource(input, options: options)

        // 出力ファイル名の決定(7.2節)。
        var names = ExportImageNames(pages: source.orderedPages, imageCount: source.orderedPages.count, options: options)
        var prepared: [PreparedPage] = []
        for page in source.orderedPages {
            // EPUBへそのまま入れられない形式は、ここでPNGに決めておく(実際の変換は下の
            // 書き込みループ。passthroughImageExtensions参照)。
            let ext = epubImageFileExtension(forSource: try await source.imageFileExtension(of: page))
            // 重ならないように決めるのは xhtml の名前で、画像はそれに揃える。画像の名前で決めると、形式だけ違う同名のページ
            // (001.jpg と 001.png)の xhtml がどちらも 001.xhtml になり、片方のページが失われる。
            let xhtmlFileName = names.next(base: PageFileName.originalBaseName(for: page), extension: "xhtml")
            prepared.append(
                PreparedPage(
                    originalPageKey: page.sortKey,
                    imageFileName: (xhtmlFileName as NSString).deletingPathExtension + "." + ext,
                    xhtmlFileName: xhtmlFileName,
                    spreadPosition: input.pageOverrides[page.sortKey]?.asEpubEquivalentSpreadPosition
                )
            )
        }

        // ブックマーク → 目次(7.5節、順方向)。元のpageKeyから、書き出し後のxhtmlファイル名を求める。
        var xhtmlFileNameByOriginalKey: [String: String] = [:]
        for item in prepared { xhtmlFileNameByOriginalKey[item.originalPageKey] = item.xhtmlFileName }
        var tocEntries: [(href: String, title: String)] = []
        for bookmark in input.bookmarks {
            guard let xhtmlFileName = xhtmlFileNameByOriginalKey[bookmark.pageKey] else { continue }
            tocEntries.append((href(textDirectory, xhtmlFileName), nfcNormalizedForExport(bookmark.name)))
        }

        // Apple Books互換性(ユーザー要望): タイトル・著者名をEPUB出力ウインドウで編集できる
        // ようにしたい。空文字/空白のみの場合は編集していない扱いとし、元のbook.titleを使う。
        // book.titleは元のファイル/フォルダ名なので、ファイル名と同じ理由でNFCへ揃える
        // (nfcNormalizedForExportのコメント参照)。
        let bookTitle = ExportText.title(override: input.titleOverride, book: input.book)

        // カバー画像の決定(ユーザー要望: EPUB出力時のカバー画像を選択・変更できるようにしたい)。
        let cover = await resolveCover(input: input, prepared: prepared, source: source)

        // Apple Books互換性(ユーザー要望): カバー画像をproperties="cover-image"だけで
        // マークしていたが、それに加えてEPUB2互換の<guide><reference type="cover">を
        // (XHTMLページへのhrefとして)併記しておくと、カバーの認識がより安定するリーダーが
        // 多いことが知られている。既存ページをカバーに使う場合はそのページ自身のxhtmlを
        // 指せば済むが、本に含まれない専用ファイルをカバーにした場合(standaloneFile)は
        // 参照先のXHTMLページが無いため、ここで専用の"cover.xhtml"を追加で書き出す。
        let coverXHTMLFileName = switch cover {
        case .page(let index): prepared[index].xhtmlFileName
        case .file(let name, _, _): xhtmlFileName(forImage: name)
        }

        return try await ZipWriter.export(.epub, to: destination) { archive in
            // mimetypeファイルはEPUB仕様上、zip内の最初のエントリかつ無圧縮(格納)である必要がある。
            try await archive.add("mimetype", Data("application/epub+zip".utf8), compressed: false)
            try await archive.add("META-INF/container.xml", Data(makeContainerDocument().utf8))
            let navXML = makeNavDocument(
                title: bookTitle, tocEntries: tocEntries, fallbackHref: href(textDirectory, prepared[0].xhtmlFileName)
            )
            try await archive.add("OEBPS/nav.xhtml", Data(navXML.utf8))

            // 画像の生データ(デコードなし、画質を落とさない)は、以前は全ページぶんを先に
            // imageDataByFileName辞書へ集めてからまとめて書き込んでいたが、ページ数が多い本では
            // 全ページの生データを同時にメモリ上に保持することになり無駄が大きかった。
            // 1ページぶんずつ「取得 → (必要ならピクセルサイズを算出) → 書き込み → 破棄」する形に
            // まとめることで、同時に保持する画像データを常に1ページぶんだけにする
            // (書き出されるzipの内容・順序はどちらの実装でも同一)。
            //
            // package.opfのKindle向けoriginal-resolutionメタデータ(makePackageDocument参照)には
            // 全ページの実寸が要るため、ここで1ページずつ算出済みのピクセルサイズを集めておき、
            // package.opf自体はこのループの後で書き出す(サイズを得るためだけに画像をもう一度
            // 読み直すのは、ページ数の多い本では無駄が大きい)。zip内のエントリ順は
            // mimetypeが先頭であることだけが仕様上の要件で、package.opfの位置は自由。
            var pageResolutions: [PixelSize] = []
            for (page, item) in zip(source.orderedPages, prepared) {
                // 書き出しの「キャンセル」はページごとに見る(2026-10-04 の監査 TW-4。書きかけは呼び出し側が一時ファイルごと捨てる)。
                try Task.checkCancellation()
                // 画像が読めないページがあれば、そこで書き出しを中断する。飛ばして進むと
                // 実体の無いファイルを参照するmanifestを持った不正なEPUBが出来上がる
                // (BookExportError.pageImageUnavailableのコメント参照)。
                let exportable = try await source.image(of: page)
                guard let imageData = epubImageData(exportable.data, sourceExtension: exportable.fileExtension)
                else { throw source.unavailable(page) }
                let pixelSize = ImageDecoder.pixelSize(of: imageData)
                if let pixelSize {
                    pageResolutions.append(PixelSize(width: pixelSize.width, height: pixelSize.height))
                }
                let pageXHTML = makePageDocument(title: bookTitle, imageFileName: item.imageFileName, pixelSize: pixelSize)
                try await archive.add("OEBPS/\(textDirectory)/\(item.xhtmlFileName)", Data(pageXHTML.utf8))
                try await archive.add("OEBPS/\(imagesDirectory)/\(item.imageFileName)", imageData)
            }

            // カバー専用ファイル(本に含まれない専用ファイル、または除外設定によりspineに
            // 含まれない既存ページをカバーに選んだ場合)は、通常のページとは別にここで書き出す。
            // spineには追加しない(通常の読書対象ではなく、カバーとしてのみ扱う)。
            if case .file(let name, let data, _) = cover {
                try await archive.add("OEBPS/\(imagesDirectory)/\(name)", data)
                // <guide>のカバー参照先として使う専用XHTML(上のcoverXHTMLFileName参照)。
                // 固定レイアウトのページはviewportで実寸を宣言する必要があるため、
                // 通常のページと同じくカバー画像のピクセルサイズを渡す。
                let coverXHTML = makePageDocument(
                    title: bookTitle, imageFileName: name, pixelSize: ImageDecoder.pixelSize(of: data)
                )
                try await archive.add("OEBPS/\(textDirectory)/\(coverXHTMLFileName)", Data(coverXHTML.utf8))
            }

            // package.opfは、上のページ書き出しループで集めたピクセルサイズが要るため最後に書く
            // (ループ冒頭のコメント参照)。
            let opfXML = makePackageDocument(
                input, title: bookTitle, pages: prepared, cover: cover, coverHref: href(textDirectory, coverXHTMLFileName),
                originalResolution: representativeResolution(of: pageResolutions)
            )
            try await archive.add("OEBPS/package.opf", Data(opfXML.utf8))
        }
    }

    // MARK: - ファイル名の決定(7.2節)

    private static func xhtmlFileName(forImage name: String) -> String {
        (name as NSString).deletingPathExtension + ".xhtml"
    }

    // MARK: - 画像形式の調整

    /// 元のバイト列をそのままEPUBへ入れてよい画像形式(拡張子)。
    ///
    /// 実測(Kindle Previewer 3.106 / EPUBCheck 5.2.1)では、これ以外の形式は次のように扱われる:
    /// - WebP・HEIC・BMP・AVIF: Kindle Previewerの変換がE21019で失敗する(画像を復号できない)。
    /// - HEIC・BMP・TIFF・AVIF: EPUBのコア画像形式ではないため、代替(fallback)の無いリソースとして
    ///   EPUBCheckがRSC-032のエラーにする。
    /// そのため、ここに無い形式は書き出し時にPNG(可逆)へ変換する。
    private static let passthroughImageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif"]

    /// 書き出すページ画像の拡張子。画像データを読まずに決まるため、ファイル名(=manifest)を
    /// 先に確定させる必要のあるprepareの段階でも使える。
    private static func epubImageFileExtension(forSource ext: String) -> String {
        passthroughImageExtensions.contains(ext.lowercased()) ? ext.lowercased() : "png"
    }

    /// epubImageFileExtension(forSource:)がPNGへの変換を選んだ形式なら、実際に変換したデータを返す。
    /// 変換が不要な形式ならバイト列をそのまま返す(元の画質・ファイルサイズを保つ)。
    ///
    /// ただし向きの指定(EXIF)を持つ画像は、回した画素で同じ形式に書き直す(2026-11-23、ユーザー判断: 読むアプリが指定に
    /// 従わなくても qooViewer で見たとおりの向きになるように。OrientationBaking のコメント)。PNG へ変換する形式は、変換
    /// (ImageDecoder.pngData)が以前から向きを反映している。
    private static func epubImageData(_ data: Data, sourceExtension ext: String) -> Data? {
        guard epubImageFileExtension(forSource: ext) != ext.lowercased() else {
            return OrientationBaking.bakedForExport(data) ?? data
        }
        return ImageDecoder.pngData(from: data)
    }

    // MARK: - qooViewer側 → EPUB側の語彙変換(7.4節の対応表)

    private static func epubRenditionSpread(_ mode: DisplayMode?) -> String? {
        switch mode {
        case .single: return "none"
        case .spread: return "both"
        case nil: return nil
        }
    }

    private static func epubSpreadProperty(_ position: PageSpreadPosition?) -> String? {
        switch position {
        case .left: return "page-spread-left"
        case .right: return "page-spread-right"
        case .center: return "rendition:page-spread-center"
        case nil: return nil
        }
    }

    /// Kindleのoriginal-resolutionメタデータに書く「この本の代表的なページ寸法」を求める。
    ///
    /// 判型が途中で変わる本(見開き結合ページ、巻末のおまけページなど)もあるため、
    /// 先頭ページを無条件に使うのではなく、最も多くのページで使われている寸法を採用する。
    /// 同数の場合は先に現れた(＝巻頭に近い)ほうを選び、出力を安定させる。
    private static func representativeResolution(of sizes: [PixelSize]) -> PixelSize? {
        var counts: [PixelSize: Int] = [:]
        for size in sizes { counts[size, default: 0] += 1 }
        var best: PixelSize?
        var bestCount = 0
        for size in sizes where counts[size, default: 0] > bestCount {
            best = size
            bestCount = counts[size, default: 0]
        }
        return best
    }

    // MARK: - XML生成

    /// エンコードせずに残す文字(RFC 3986のunreserved)。CharacterSet.alphanumericsは日本語などの
    /// 非ASCII文字も「英数字」として含んでしまい、そのまま素通しになるため使わない。
    private static let urlPathAllowedCharacters: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        set.insert(charactersIn: "abcdefghijklmnopqrstuvwxyz")
        set.insert(charactersIn: "0123456789")
        set.insert(charactersIn: "-._~")
        return set
    }()

    /// OPFのhref・XHTMLのsrcに書くための、ファイル名1つ分のパーセントエンコード。
    ///
    /// 連番リネームがOFFのときは元のファイル名をそのまま使うため、名前に空白や記号、非ASCII文字が
    /// 入りうる。エンコードせずに書くと、実測で次のように壊れる:
    /// - "&"を含む名前: OPFがXMLとして壊れる(EPUBCheckはRSC-016のFATAL)。Kindle Previewerは
    ///   その画像を見つけられず、W14010の警告を出したうえでページが空のまま変換される。
    /// - 空白を含む名前: EPUBCheckが「有効なURLではない」(RSC-020)としてエラーにする。
    ///
    /// zip内のエントリ名は元のファイル名のままにし、参照側だけをエンコードする(リーダーがURLとして
    /// 解決すると元の名前に戻るため、両者は一致する)。
    private static func urlPathComponent(_ fileName: String) -> String {
        fileName.addingPercentEncoding(withAllowedCharacters: urlPathAllowedCharacters) ?? fileName
    }

    /// ディレクトリ名 + パーセントエンコードしたファイル名。OPF・XHTML・目次のすべてで使う。
    private static func href(_ directory: String, _ fileName: String) -> String {
        "\(directory)/\(urlPathComponent(fileName))"
    }

    private static func makeContainerDocument() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
    }

    private static func makePackageDocument(
        _ input: BookExportInput, title: String, pages: [PreparedPage], cover: ResolvedCover, coverHref: String,
        originalResolution: PixelSize?
    ) -> String {
        let modifiedFormatter = DateFormatter()
        modifiedFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        modifiedFormatter.timeZone = TimeZone(identifier: "UTC")
        modifiedFormatter.locale = Locale(identifier: "en_US_POSIX")
        let modified = modifiedFormatter.string(from: Date())

        // dc:languageはEPUB3の必須要素のため、値が渡ってこなかった場合も省略はせず"en"にする
        // (BookExportInput.languageのコメント参照)。
        let language = ExportText.trimmed(input.language) ?? "en"
        var metadataLines = [
            "    <dc:identifier id=\"book-id\">urn:uuid:\(UUID().uuidString)</dc:identifier>",
            "    <dc:title>\(title.escapedForXML())</dc:title>",
            "    <dc:language>\(language.escapedForXML())</dc:language>",
            "    <meta property=\"dcterms:modified\">\(modified)</meta>",
            "    <meta property=\"rendition:layout\">pre-paginated</meta>"
        ]
        if let spread = epubRenditionSpread(input.forcedDisplayMode) {
            metadataLines.append("    <meta property=\"rendition:spread\">\(spread)</meta>")
        }

        // Kindle互換性(ユーザー報告: Kindle Previewerが変換に失敗し、エラーE34002
        // 「幅 x 高さの形式で、元の解像度のメタデータ値を指定してください」を返す)。
        // Kindleはrendition:layout=pre-paginatedのEPUBを固定レイアウト本として扱うが、その際は
        // EPUB2形式のname/content属性で書かれたKindle独自メタデータ、特にoriginal-resolution
        // (基準となるページの実寸)を必須としており、無いと変換自体が失敗する。
        // 他のEPUBリーダーはname/content属性のmetaを単に無視するため、併記しても害はない
        // (calibre:seriesや<meta name="cover">と同じ扱い)。
        //
        // 値の内訳はKindle Comic Converterが出力するものに合わせている:
        // - fixed-layout: 固定レイアウト本であることの明示。
        // - original-resolution: 基準ページの「幅x高さ」(representativeResolution参照)。
        // - book-type=comic: コミックとして扱わせる(ページ送り・表示の最適化)。
        // - primary-writing-mode: ページ送り方向。右開き(rtl)ならhorizontal-rl。
        //   縦書き(vertical-rl)は扱わない — 本アプリが書き出すのは画像だけのコミックEPUBで、
        //   Kindleが見るのはページ送りの向きだけのため、これで足りる。
        // - zero-gutter / zero-margin: ページ画像を余白なしで全画面に敷く(生成CSSと同じ意図)。
        // - orientation-lock=none: 端末の向きを固定しない(横向きでの見開き表示を妨げない)。
        let isRightToLeft = input.readingDirection == .rightToLeft
        if let originalResolution {
            metadataLines += [
                "    <meta name=\"fixed-layout\" content=\"true\"/>",
                "    <meta name=\"original-resolution\" content=\"\(originalResolution.width)x\(originalResolution.height)\"/>",
                "    <meta name=\"book-type\" content=\"comic\"/>",
                "    <meta name=\"primary-writing-mode\" content=\"\(isRightToLeft ? "horizontal-rl" : "horizontal-lr")\"/>",
                "    <meta name=\"zero-gutter\" content=\"true\"/>",
                "    <meta name=\"zero-margin\" content=\"true\"/>",
                "    <meta name=\"orientation-lock\" content=\"none\"/>",
            ]
        }

        // Apple Books互換性(ユーザー要望): タイトルに加えて著者名も設定できるようにしたい。
        // id="creator"を付けたうえでrole(aut=著者)を明示しておく(EPUB3の推奨形式)。
        // 2 人目以降の著者(qooMeta の欄)も、1 人ずつ dc:creator にする(EPUB3 の書き方)。
        for (index, author) in ExportText.authors(input.author, additional: input.additionalAuthors).enumerated() {
            let id = index == 0 ? "creator" : "creator\(index + 1)"
            metadataLines += [
                "    <dc:creator id=\"\(id)\">\(author.escapedForXML())</dc:creator>",
                "    <meta refines=\"#\(id)\" property=\"role\" scheme=\"marc:relators\">aut</meta>",
            ]
        }
        // ジャンル(qooMeta の欄)。
        if let subject = ExportText.cleaned(input.genre) {
            metadataLines.append("    <dc:subject>\(subject.escapedForXML())</dc:subject>")
        }

        // ユーザー要望: メタデータのシリーズ名と巻数を、2種類の形式の両方で埋め込む。
        // 読み取る側のソフトによって対応している形式が違うため、片方だけでは取りこぼす。
        //
        // 1. EPUB3の標準形式。belongs-to-collectionにidを振り、collection-typeとgroup-positionを
        //    refinesでそれに結び付ける(EpubStructureResolver.resolveMetadataIfReadableが読む形と同じ)。
        // 2. Calibre独自の拡張メタデータ。EPUB2形式のname/content属性で書く。
        //    Calibreをはじめ、この形式にしか対応していない読み手が多いため併記する。
        if let series = ExportText.cleaned(input.series)?.escapedForXML() {
            let seriesIndex = ExportText.cleaned(input.seriesIndex)?.escapedForXML()
            metadataLines += [
                "    <meta property=\"belongs-to-collection\" id=\"series\">\(series)</meta>",
                "    <meta refines=\"#series\" property=\"collection-type\">series</meta>",
                seriesIndex.map { "    <meta refines=\"#series\" property=\"group-position\">\($0)</meta>" },
                "    <meta name=\"calibre:series\" content=\"\(series)\"/>",
                seriesIndex.map { "    <meta name=\"calibre:series_index\" content=\"\($0)\"/>" },
            ].compactMap { $0 }
        }

        var manifestLines = [
            "    <item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>"
        ]
        var spineLines: [String] = []
        var coverItemID = "cover-image"
        if case .page(let index) = cover { coverItemID = "img\(index)" }
        for (index, page) in pages.enumerated() {
            let itemID = "page\(index)"
            let imageID = "img\(index)"
            let ext = (page.imageFileName as NSString).pathExtension
            // ユーザー要望: カバー画像を選択・変更できるようにしたい。既存ページがカバーに
            // 選ばれている場合(既定の先頭ページ、または明示的に選んだ既存ページ)は、新たに
            // ファイルを追加せず、その画像のmanifest項目にproperties="cover-image"を
            // 付け足すだけにする。
            let imageProperties = coverItemID == imageID ? " properties=\"cover-image\"" : ""
            manifestLines.append(
                "    <item id=\"\(itemID)\" href=\"\(href(textDirectory, page.xhtmlFileName))\" "
                    + "media-type=\"application/xhtml+xml\"/>"
            )
            manifestLines.append(
                "    <item id=\"\(imageID)\" href=\"\(href(imagesDirectory, page.imageFileName))\" "
                    + "media-type=\"\(ImageFileFormat.mediaType(forExtension: ext))\"\(imageProperties)/>"
            )
            let property = epubSpreadProperty(page.spreadPosition).map { " properties=\"\($0)\"" } ?? ""
            spineLines.append("    <itemref idref=\"\(itemID)\"\(property)/>")
        }

        // カバー専用ファイル(本に含まれない専用ファイル、または除外設定によりspineに
        // 含まれない既存ページをカバーに選んだ場合)を、通常のページとは別のmanifest項目として
        // 追加する。spineには加えない(通常の読書対象ではなくカバーとしてのみ扱う)。
        // 専用cover.xhtml(export側で生成済み)も同じく追加する。
        if case .file(let name, _, let mediaType) = cover {
            manifestLines += [
                "    <item id=\"\(coverItemID)\" href=\"\(href(imagesDirectory, name))\" "
                    + "media-type=\"\(mediaType)\" properties=\"cover-image\"/>",
                "    <item id=\"cover-page\" href=\"\(coverHref)\" media-type=\"application/xhtml+xml\"/>",
            ]
        }
        // EPUB2互換のカバー指定(<meta name="cover">)。EPUB3のproperties="cover-image"だけでは
        // 認識しないリーダー向けの互換措置として両方書いておく。
        metadataLines.append("    <meta name=\"cover\" content=\"\(coverItemID)\"/>")

        // Apple Books互換性(ユーザー要望: カバー画像を認識しない): EPUB3のproperties=
        // "cover-image"だけでなく、EPUB2互換の<guide><reference type="cover">も併記しておく。
        // 一部のリーダー/カタログ表示(ライブラリのサムネイル生成)は、こちらの古い形式を
        // 優先または併用して参照することが知られているため、両対応にしておくのが安全。
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        \(metadataLines.joined(separator: "\n"))
          </metadata>
          <manifest>
        \(manifestLines.joined(separator: "\n"))
          </manifest>
          <spine page-progression-direction="\(isRightToLeft ? "rtl" : "ltr")">
        \(spineLines.joined(separator: "\n"))
          </spine>
          <guide>
            <reference type="cover" title="Cover" href="\(coverHref.escapedForXML())"/>
          </guide>
        </package>
        """
    }

    /// EPUB3のnav文書。`<nav epub:type="toc">`にブックマークを目次として埋め込む(7.5節)。
    /// ブックマークが1件も無い場合は、目次自体を完全に空にはせず、先頭ページへのリンクを
    /// 1件だけ入れておく(有効なEPUBとして開けることを優先した、こちら側の判断)。
    private static func makeNavDocument(
        title: String, tocEntries: [(href: String, title: String)], fallbackHref: String?
    ) -> String {
        let entries: [(href: String, title: String)]
        if tocEntries.isEmpty, let fallbackHref {
            entries = [(fallbackHref, title)]
        } else {
            entries = tocEntries
        }
        let listItems = entries
            .map { "      <li><a href=\"\($0.href)\">\($0.title.escapedForXML())</a></li>" }
            .joined(separator: "\n")

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head>
          <meta charset="UTF-8"/>
          <title>\(title.escapedForXML())</title>
        </head>
        <body>
          <nav epub:type="toc" id="toc">
            <h1>\(title.escapedForXML())</h1>
            <ol>
        \(listItems)
            </ol>
          </nav>
        </body>
        </html>
        """
    }

    /// ページ1枚分のXHTMLラッパー(7.4節)。画像を画面いっぱいに表示する最小限のインラインCSSのみ。
    private static func makePageDocument(title: String, imageFileName: String, pixelSize: (width: Int, height: Int)?) -> String {
        let viewportMeta = pixelSize.map {
            "\n  <meta name=\"viewport\" content=\"width=\($0.width), height=\($0.height)\"/>"
        } ?? ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head>
          <meta charset="UTF-8"/>
          <title>\(title.escapedForXML())</title>\(viewportMeta)
          <style>
            html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000000; }
            img { display: block; width: 100%; height: 100%; object-fit: contain; }
          </style>
        </head>
        <body>
          <img src="../\(href(imagesDirectory, imageFileName))" alt=""/>
        </body>
        </html>
        """
    }
}
