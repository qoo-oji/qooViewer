import Foundation

/// フォルダ・zip/cbz・rar/cbr・7z/cb7・PDF・EPUBから読み込んだMangaBookを、ページ画像を
/// そのまま格納したzip(=CBZ)として書き出し、DB上の書誌メタデータ・ブックマーク・
/// レイアウトをルート直下の`ComicInfo.xml`として同梱する。
///
/// 設計上の要点:
/// - **画像は再エンコードしない。** 元のバイト列をそのままzipへ入れる(EpubExporterと同じ方針)。
///   CBZにはEPUBのような「コア画像形式」の制約が無いため、EPUBで必要だったPNGへの変換
///   (WebP/HEIC/AVIF等)も行わない — 変換すると可逆でもファイルサイズが数倍に膨らむうえ、
///   Komga/Kavita/YACReaderはいずれもこれらの形式を扱えるため、変換は害のほうが大きい。
/// - **既に圧縮されている画像形式は無圧縮(格納)でzipへ入れる。** JPEG/PNG等をdeflateしても
///   数%も縮まらず、ページ数ぶんのCPU時間だけが積み上がるため(ZipWriter.storedExtensions参照)。
/// - **元ファイルにComicInfo.xmlがあれば引き継ぐ。** qooViewerが管理しない項目(出版社・
///   あらすじ・発行年・ジャンルなど)を、書き出しのたびに失わないようにする。
///
/// nonisolated: BookLoader/EpubExporterと同じくメインスレッド外から呼ばれるため、
/// Xcode 26既定のMainActor自動分離の対象外にしている。
nonisolated enum CbzExporter {
    /// zipへ書き込む1エントリぶんの計画。ファイル名(=読み順)を先に全部確定させてから
    /// 書き込みループへ入るのは、EpubExporterがmanifestを先に組み立てるのと同じ理由:
    /// 途中で「このページは読めなかった」と分かってから引き返せる作りにしないと、
    /// 中途半端なファイルが出力先に残る。
    private struct PlannedEntry {
        /// 元のPageRef.sortKey。本に含まれない専用カバーファイルの場合はnil。
        let pageKey: String?
        /// 画像データの取得元。
        let source: ImageSource
        let fileName: String
        /// ComicInfoの`Page@Type="FrontCover"`を付けるページかどうか。
        let isFrontCover: Bool
        /// ComicInfoの`Page@DoublePage`の判定に使う、DB上のレイアウト状態。
        let layoutState: PageLayoutState?

        enum ImageSource {
            case page(PageRef)
            /// 本に含まれない専用カバーファイルの、既に読み込み済みのバイト列。
            case rawData(Data)
        }
    }

    /// **`@concurrent`**(2026-10-05 の効率の監査 A4)。この型は `nonisolated` だが、Approachable Concurrency の下の `nonisolated async`
    /// は呼び出し側のアクタで走る(`BookPageListCache.pageList(forBookID:)` のコメント)。書き出しの VM(`@MainActor`)から呼ばれるので、
    /// 以前は画像の取り出し・圧縮・形式の変換・書き込みがすべてメインで走り、書き出しの間ほかのウインドウの操作が引っかかった。
    @concurrent static func export(_ input: BookExportInput, options: BookExportOptions, to destination: PendingItem) async throws -> Written {
        let source = try BookExportSource(input, options: options)
        let planned = try await planEntries(input: input, options: options, source: source)

        // 元ファイルが既にComicInfo.xmlを持っているなら、それを土台にする(型コメント参照)。
        // 持っていない・読めない場合は空のComicInfoから始める。
        //
        // 書庫の場合は、上で作ったsource.pageLoaderが既に開いているReaderをそのまま使う
        // (同じ書庫を開き直さずに済ませるため。詳細はPageLoader.sourceComicInfo参照)。
        var comicInfo = await source.pageLoader.sourceComicInfo(bookSourceURL: input.book.sourceURL) ?? ComicInfo()

        return try await ZipWriter.export(.cbz, to: destination) { archive in
            // ComicInfoの`Page@Image`は「アーカイブ内の画像を名前順に並べたときの位置」を
            // 指す(0始まり)。書き込んだ順ではない。
            //
            // 連番リネームがONなら両者は一致するが、OFFのときは元のファイル名をそのまま使う
            // ため、qooViewerの並べ替えを反映した書き込み順と、リーダーが見る名前順とが
            // 食い違いうる。書き込み順のまま番号を振ると、カバー指定(FrontCover)や
            // ブックマークがすべて別のページに付いてしまうため、ここで名前順の位置へ
            // 変換してから番号を振る。
            //
            // 比較に正準順を使うのは、BookLoaderが本のページを並べるときと同じ名前順
            // (Finderと同じ照合)に揃えるため。以前あった環境設定「並び順をFinderに揃える」も
            // ここでは見ていなかった ―― 外へ出るファイルの中身を、アプリ内の表示設定に左右させない
            // ため(PageOrder.swift冒頭の「並び順の全体設計」参照)。
            let readerOrder = planned.indices.sorted {
                compareCanonicalPageOrder(planned[$0].fileName, planned[$1].fileName) == .orderedAscending
            }
            var imageIndexByPlannedIndex = [Int](repeating: 0, count: planned.count)
            for (imageIndex, plannedIndex) in readerOrder.enumerated() {
                imageIndexByPlannedIndex[plannedIndex] = imageIndex
            }

            // 画像を1ページぶんずつ「取得 → 寸法を算出 → 書き込み → 破棄」する
            // (全ページの生データを同時にメモリへ載せないため。EpubExporterと同じ方針)。
            // ComicInfoの<Pages>には各ページの実寸とバイト数が要るので、ここで集めておき、
            // ComicInfo.xml自体はこのループの後で書き出す(寸法を得るためだけに画像を
            // もう一度読み直すのは、ページ数の多い本では無駄が大きい)。zip内のエントリ順に
            // 仕様上の制約は無く、ComicInfo.xmlが末尾にあってもリーダーは名前で引くだけなので
            // 問題にならない。
            var comicInfoPages = [ComicInfoPage?](repeating: nil, count: planned.count)
            for (outputIndex, entry) in planned.enumerated() {
                // 書き出しの「キャンセル」はページごとに見る(2026-10-04 の監査 TW-4。書きかけは呼び出し側が一時ファイルごと捨てる)。
                try Task.checkCancellation()
                let sourceData = switch entry.source {
                case .rawData(let data): data
                case .page(let page): try await source.image(of: page).data
                }
                // 向きの指定(EXIF)を持つ画像は、回した画素で同じ形式に書き直す(読むアプリが指定に従わなくても、qooViewer で
                // 見たとおりの向きになるように。OrientationBaking のコメント)。形式は変わらないのでファイル名もそのまま。
                // ComicInfo の寸法(下)も書き直した画像から取る。
                guard let imageData = OrientationBaking.bakedForExport(sourceData) else {
                    if case .page(let page) = entry.source { throw source.unavailable(page) }
                    throw BookExportError.coverImageUnavailable
                }

                try await archive.add(entry.fileName, imageData, compressed: ZipWriter.compresses(entry.fileName))

                var page = ComicInfoPage(image: imageIndexByPlannedIndex[outputIndex])
                if entry.isFrontCover {
                    page.type = .frontCover
                }
                // 「単一ページ」指定 = 見開き表示中でも単独で表示するページ、つまり実質的に
                // 横長の見開き合成画像。ComicInfoのDoublePage(「1枚に2ページ分入っている」)
                // が表しているのはまさにこれなので、そこへ写す(ComicInfoPage.doublePage参照)。
                // falseは既定値のため、trueのときだけ属性を出す。
                if entry.layoutState == .single {
                    page.doublePage = true
                }
                page.imageSize = Int64(imageData.count)
                if let pixelSize = ImageDecoder.pixelSize(of: imageData) {
                    page.imageWidth = pixelSize.width
                    page.imageHeight = pixelSize.height
                }
                comicInfoPages[page.image] = page
            }

            // ブックマーク(元のpageKey)→ ComicInfo上のページ番号。
            var imageIndexByPageKey: [String: Int] = [:]
            for (outputIndex, entry) in planned.enumerated() {
                // 合成カバーが本文ページと同じpageKeyを指すことは無い(planEntriesで
                // 実際の本文ページに含まれないページだけを合成カバーにしているため)。
                if let pageKey = entry.pageKey, imageIndexByPageKey[pageKey] == nil {
                    imageIndexByPageKey[pageKey] = imageIndexByPlannedIndex[outputIndex]
                }
            }
            for bookmark in input.bookmarks {
                guard let imageIndex = imageIndexByPageKey[bookmark.pageKey],
                      comicInfoPages.indices.contains(imageIndex)
                else { continue }
                comicInfoPages[imageIndex]?.bookmark = nfcNormalizedForExport(bookmark.name)
            }

            // 全要素が必ず埋まる(imageIndexByPlannedIndexは0..<countの並べ替えのため)ので、
            // compactMapで落ちる要素は無い。
            applyMetadata(to: &comicInfo, input: input, options: options, pages: comicInfoPages.compactMap { $0 })
            if !comicInfo.isEmpty {
                try await archive.add(ComicInfoXML.fileName, Data(ComicInfoXML.makeDocument(comicInfo).utf8))
            }
        }
    }

    // MARK: - 書き出す順序とファイル名の決定

    /// カバー(必要なら)＋本文ページを、実際にzipへ書く順序で並べ、ファイル名まで確定させる。
    private static func planEntries(
        input: BookExportInput, options: BookExportOptions, source: BookExportSource
    ) async throws -> [PlannedEntry] {
        let orderedPages = source.orderedPages
        // 本文ページとは別に先頭へ差し込むカバー(本に含まれない専用ファイル、または除外設定に
        // より本文に含まれない既存ページを選んだ場合)。CBZではzipに入れた画像がそのまま
        // 1ページになるため、EPUBのように「読書対象ではないカバー」を持つことはできず、
        // ページ数が1増える形になる。
        let standaloneCover = try await resolveStandaloneCover(input: input, source: source)

        // 本文ページのうち、どれをカバー(Type="FrontCover")として印を付けるか。
        // 専用カバーを差し込む場合は、そちらが唯一のカバーになる。
        let coverPageKey: String? = {
            guard standaloneCover == nil else { return nil }
            if case .existingPage(let pageKey) = input.coverOverride,
               orderedPages.contains(where: { $0.sortKey == pageKey }) {
                return pageKey
            }
            // 上書き指定が無い場合は、実質的な先頭ページをカバーにする。
            return orderedPages.first?.sortKey
        }()

        var names = ExportImageNames(
            pages: orderedPages, imageCount: orderedPages.count + (standaloneCover == nil ? 0 : 1), options: options
        )
        var planned: [PlannedEntry] = []

        if let standaloneCover {
            // 連番リネームがOFFのときは、カバーが確実に先頭へ並ぶ名前を保証できない
            // (元の名前を活かす以上、既存ページの名前との大小関係は本ごとに変わる)。
            // 記号"!"はASCIIで数字・英字より小さく、実用上ほぼ確実に先頭へ来るため
            // これを使う。順序を確実にしたい場合は連番リネーム(既定ON)を使ってもらう。
            planned.append(
                PlannedEntry(
                    pageKey: nil, source: .rawData(standaloneCover.data),
                    fileName: names.next(base: "!cover", extension: standaloneCover.fileExtension), isFrontCover: true, layoutState: nil
                )
            )
        }

        for page in orderedPages {
            let name = names.next(
                base: PageFileName.originalBaseName(for: page), extension: try await source.imageFileExtension(of: page)
            )
            planned.append(
                PlannedEntry(
                    pageKey: page.sortKey, source: .page(page), fileName: name,
                    isFrontCover: page.sortKey == coverPageKey,
                    layoutState: input.pageOverrides[page.sortKey]
                )
            )
        }
        return planned
    }

    /// 本文ページとは別に先頭へ差し込む必要があるカバー画像。差し込む必要が無ければnil。
    private static func resolveStandaloneCover(
        input: BookExportInput, source: BookExportSource
    ) async throws -> (data: Data, fileExtension: String)? {
        switch input.coverOverride {
        case .externalFile(let data, let ext):
            return (data, PageFileName.normalizedExtension(ext))
        case .existingPage(let pageKey):
            // 本文に含まれているページなら、差し込まずにそのページへ印を付けるだけでよい。
            guard !source.orderedPages.contains(where: { $0.sortKey == pageKey }) else { return nil }
            // 除外設定により本文から外れているページをカバーに選んだ場合(ユーザー要望を
            // 汲んだ挙動)。画像を取り出して先頭へ差し込む。
            let cover = try await source.coverImage(forPageKey: pageKey)
            return (cover.data, PageFileName.normalizedExtension(cover.fileExtension))
        case nil:
            return nil
        }
    }

    // MARK: - ComicInfo.xmlの組み立て

    /// 元ファイルから引き継いだComicInfo(または空のComicInfo)へ、qooViewerが管理している
    /// 情報を上書きする。**qooViewerが値を持たない項目には触れない** — 引き継いだ内容を
    /// 消さないため(型コメント参照)。
    private static func applyMetadata(
        to info: inout ComicInfo, input: BookExportInput, options: BookExportOptions, pages: [ComicInfoPage]
    ) {
        // book.titleは元のファイル/フォルダ名なので、ファイル名と同じ理由でNFCへ揃える
        // (nfcNormalizedForExportのコメント参照)。ユーザーが入力した値も同じ扱いで通す。
        let title = ExportText.title(override: input.titleOverride, book: input.book)
        info.title = title
        // シリーズ名が未登録の本では、タイトルをそのままSeriesにも入れる(ユーザー選択)。
        // Komgaはフォルダからシリーズを決めるためSeriesが空でも困らないが、Kavitaは
        // ファイル名のパースに戻ってしまうため、単巻の本が意図せず分裂することがある。
        info.series = ExportText.cleaned(input.series) ?? title

        // 巻数。**並べ替え用の数があればそれを書く**(2026-09-22、利用者の判断)。ComicInfo v2.0 には表示用と
        // 並べ替え用を分けて持つ要素が無く、読み手は Number から並び順を作る(Komga は
        // `numberSort = number.toFloatOrNull()` ―― 「上」「総集編2」は並び順を持たない本になる)。表記は
        // タイトルに残るので、並び順のほうを取る。
        // 並べ替え用の数が無ければ、これまでどおり表示用の巻数をそのまま書く。Number は xs:string のため、
        // 「上」「下」のような値もそのまま書ける(EPUBのgroup-positionやPDFのcalibreSI:series_indexと違い、
        // 数値へ丸める必要が無い)。
        let number = ExportText.trimmed(input.volumeSort) ?? ExportText.cleaned(input.seriesIndex)
        if let number {
            info.number = number
            // Volumeはxs:intのため、整数として解釈できる場合だけ書ける(並べ替え用の 4.5 も書かない)。
            if options.writesVolumeElement, let volume = Int(number) {
                info.volume = volume
            }
        }

        // 著者は原作(Writer)と作画(Penciller)の両方へ入れる(ユーザー選択)。日本の漫画は
        // 同一人物であることが多く、Komga/Kavitaはどちらも役割ごとに著者を表示するため、
        // 片方だけだと「作画者不明」のように見えてしまう。
        // 2 人目以降の著者(qooMeta の欄)は「, 」でつなぐ(ComicInfo の人名の欄はカンマ区切りの並び)。
        let authors = ExportText.authors(input.author, additional: input.additionalAuthors)
        if !authors.isEmpty {
            info.writer = authors.joined(separator: ", ")
            info.penciller = authors.joined(separator: ", ")
        }
        if let genre = ExportText.cleaned(input.genre) { info.genre = genre }
        if let notes = ExportText.cleaned(input.notes) { info.notes = notes }

        info.pageCount = pages.count
        // 言語は、本の内容ではなくアプリの表示言語設定から決めた推定値にすぎない
        // (BookExportViewModel.exportLanguageCode参照)。元ファイルに明示的な値が書かれて
        // いた場合はそちらのほうが確かなので、空のときだけ埋める。
        if info.languageISO.isEmpty, let language = ExportText.trimmed(input.language) {
            info.languageISO = language
        }
        // 右開きを表せるのはYesAndRightToLeftだけ(ComicInfoMangaのコメント参照)。
        if input.readingDirection == .rightToLeft {
            info.manga = .yesAndRightToLeft
        } else if info.manga == nil || info.manga == .unknown || info.manga == .yesAndRightToLeft {
            // 左開き。Yesは「漫画である」という意味しか持たず方向は未指定だが、読み手は既定の
            // 左開きで開くため結果として正しく表示される。
            // 元ファイルがNo(西洋コミックである、という明示)だった場合だけは触らない —
            // qooViewer側の読み方向は「左開き」としか言っておらず、Noという申告を
            // Yesへ書き換えるだけの根拠が無いため。
            info.manga = .yes
        }
        // ページ構成そのものが変わっている(並べ替え・除外・カバーの差し込み)ため、
        // 引き継いだ<Pages>は必ず作り直したもので置き換える。
        info.pages = pages
    }


    // MARK: - zip への書き込み
}
