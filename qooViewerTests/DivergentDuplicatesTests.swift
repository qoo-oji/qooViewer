import AppKit
import Foundation
import ImageIO
import Testing
import ZIPFoundation
@testable import qooViewer

/// 食い違いのあった重複を 1 つにまとめた部品(計画 docs/plans/divergent-duplicates-2026-12-18.md の表 6)。
/// どの部品も、まとめる前に一方だけにあった直しを全員が受けることを確かめる。
@MainActor
struct DivergentDuplicatesTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("DDTIMING " + line).utf8), named: "DDTIMING.txt")
        print("DDTIMING " + line)
    }

    // MARK: - A1 XML の書き方

    @Test("XML の値は 5 文字を置き換え、書けない制御文字を落とす。PDF の XMP も同じで、XMLDocument で読み直せる")
    func xmlEscapeDropsControlCharacters() throws {
        #expect("a\u{1}b<&>\"'\tc\u{7F}".escapedForXML() == "ab&lt;&amp;&gt;&quot;&apos;\tc\u{7F}")
        #expect("改行\n復帰\r".escapedForXML() == "改行\n復帰\r", "タブ・改行・復帰は XML に書ける")

        // まとめる前は XMP だけ制御文字をそのまま書き、不正な XML になった。
        let packet = try #require(PDFXMPMetadata.packet(
            title: "Title\u{1}One", authors: ["A\u{2}"], subject: "G\u{3}", series: "S\u{4}", seriesIndex: "1"
        ))
        let document = try XMLDocument(data: packet)
        let text = document.rootElement()?.stringValue ?? ""
        #expect(text.contains("TitleOne"))
        #expect(!text.unicodeScalars.contains { $0.value < 0x20 && $0 != "\n" && $0 != "\t" && $0 != "\r" })

        // ComicInfo.xml も同じ口(XMLDocument で読み直せて、値は制御文字を落としたもの)。
        var info = ComicInfo()
        info.title = "Title\u{1}One<"
        let comicInfo = try XMLDocument(xmlString: ComicInfoXML.makeDocument(info))
        #expect(try comicInfo.nodes(forXPath: "//Title").first?.stringValue == "TitleOne<")
    }

    // MARK: - A2 種類

    @Test("種類はリンクと実体を別に引く(サイドパネルの一覧もファイルブラウザと同じ口)")
    func sidePanelKindSeparatesLinks() async throws {
        let temporary = try TemporaryDirectory("dd-kind")
        let real = temporary.file("b.cbz")
        try Data("x".utf8).write(to: real)
        let link = temporary.file("a.cbz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let kinds = await FileSystem.run { (access: borrowing FileAccess) -> (link: String?, real: String?) in
            var cache: [String: String] = [:]
            // 一覧の順(リンクが先)で引く。まとめる前のサイドパネルは拡張子だけで覚え、先に出たリンクの種類を実体にも付けた。
            let linkKind = FileBrowserListing.typeDescription(
                for: link, isDirectory: false, isPackage: false, isLink: true, cache: &cache, access: access
            )
            let realKind = FileBrowserListing.typeDescription(
                for: real, isDirectory: false, isPackage: false, isLink: false, cache: &cache, access: access
            )
            return (linkKind, realKind)
        }
        #expect(kinds.link != nil)
        #expect(kinds.real != nil)
        #expect(kinds.link != kinds.real)

        // サイドパネルの一覧が同じ口を通ることも(読んだ一覧の種類が同じ答え)。
        let listed = try await DirectoryBrowser.listingAsync(
            in: temporary.url, sort: FolderBrowserSort(grouping: .mixedByName, key: .name, direction: .ascending)
        ).entries
        let listedKinds = Dictionary(uniqueKeysWithValues: listed.map { ($0.displayName, $0.typeDescription) })
        #expect(listedKinds["a.cbz"] == kinds.link)
        #expect(listedKinds["b.cbz"] == kinds.real)
    }

    // MARK: - A3 開けないことの知らせ

    @Test("開けない知らせは、トーストなら日本語で「」の括り(英語はそのまま)、窓が無ければアラート")
    func openFailureNoticeQuotesToast() async {
        let japanese = Locale(identifier: "ja")
        var toasts: [String] = []
        await OpenFailureNotice.show("“Sample” couldn’t be opened.", locale: japanese) { toasts.append($0) }
        await OpenFailureNotice.show("“Sample” couldn’t be opened.", locale: Locale(identifier: "en")) { toasts.append($0) }
        #expect(toasts == ["「Sample」 couldn’t be opened.", "“Sample” couldn’t be opened."])

        let responder = ScriptedSheetResponder(replies: [.button(0)])
        await SheetScripting.$responder.withValue(responder) {
            await OpenFailureNotice.show("“Sample” couldn’t be opened.", locale: japanese, toast: nil)
        }
        let alert = responder.presentations.first
        #expect(alert?.kind == .alert)
        #expect(alert?.informativeText == "“Sample” couldn’t be opened.", "アラートはダイアログの括りのまま")
        #expect(alert?.buttonTitles.count == 1)
    }

    // MARK: - A4 並べ替え

    private struct Row: Equatable {
        let id: String
        let name: String
        let added: Date
    }

    @Test("同じ名前・同じ日時の項目は、入力の順を変えても同じ順に並ぶ(名前 → 識別子)")
    func sortTieBreaksAreStable() {
        let day = Date(timeIntervalSince1970: 1_000_000)
        let rows = [
            Row(id: "3", name: "b", added: day), Row(id: "1", name: "a", added: day), Row(id: "2", name: "a", added: day),
            Row(id: "4", name: "a", added: day.addingTimeInterval(60)),
        ]
        let keys: (Row) -> ItemSortKeys = { ItemSortKeys(name: $0.name, added: $0.added, updated: $0.added, id: $0.id) }
        for option in [ItemSortOption.nameAscending, .nameDescending, .dateAddedAscending, .dateAddedDescending,
                       .dateUpdatedAscending, .dateUpdatedDescending] {
            let once = option.sortedItems(rows, keys: keys).map(\.id)
            let reversed = option.sortedItems(rows.reversed(), keys: keys).map(\.id)
            #expect(once == reversed, "\(option)")
        }
        #expect(ItemSortOption.nameAscending.sortedItems(rows, keys: keys).map(\.id) == ["1", "2", "4", "3"])
        // 同じ日時は名前の昇順、同じ名前は識別子(日時の向きに依らない)。
        #expect(ItemSortOption.dateAddedAscending.sortedItems(rows, keys: keys).map(\.id) == ["1", "2", "3", "4"])
        #expect(ItemSortOption.dateAddedDescending.sortedItems(rows, keys: keys).map(\.id) == ["4", "1", "2", "3"])
    }

    // MARK: - A5 検索

    @Test("検索欄は語の AND・全角半角と大文字小文字を畳み・NFD の名前にも当たり、2 つの欄をまたいで当たる")
    func searchMatchesAnyOfFields() throws {
        let fields = ["Sample ﾊﾟﾝ Vol".precomposedStringWithCanonicalMapping, "/qdd/disk/shelf"].map(LibrarySearchQuery.normalized)
        let query = try #require(LibrarySearchQuery("ＳＡＭＰＬＥ　shelf"))
        #expect(query.matchesAny(normalized: fields), "語ごとに別の欄で当たる")
        #expect(try #require(LibrarySearchQuery("パン")).matchesAny(normalized: fields), "半角カナは全角と同じ")
        #expect(!(try #require(LibrarySearchQuery("sample missing")).matchesAny(normalized: fields)), "全部の語が要る")
        let decomposed = LibrarySearchQuery.normalized("ガイド".decomposedStringWithCanonicalMapping)
        #expect(try #require(LibrarySearchQuery("ガイド")).matchesAny(normalized: [decomposed]), "NFD の名前(フォルダの本)")
        #expect(!(try #require(LibrarySearchQuery("カイド")).matchesAny(normalized: [decomposed])), "濁点は畳まない")
    }

    @Test("1 万行の一覧で 1 打鍵ぶんの絞り込みの時間(前: 文字列全体の部分一致、後: 畳んだ欄の AND。合否にしない)")
    func searchFilterTimingBeforeAfter() throws {
        let rows = (0..<10_000).map { index in (name: "Sample Book \(index) Vol.\(index % 30)", path: "/qdd/disk/shelf \(index % 50)/x\(index).cbz") }
        let typed = "book 99"
        let before = ContinuousClock().measure {
            _ = rows.filter { $0.name.localizedCaseInsensitiveContains(typed) || $0.path.localizedCaseInsensitiveContains(typed) }
        }
        // 後: 大きな一覧は行を組むときに 1 度だけ畳む(その時間は別に出す)。
        var normalizedRows: [[String]] = []
        let prepare = ContinuousClock().measure {
            normalizedRows = rows.map { [LibrarySearchQuery.normalized($0.name), LibrarySearchQuery.normalized($0.path)] }
        }
        let query = try #require(LibrarySearchQuery(typed))
        var hits = 0
        let after = ContinuousClock().measure { hits = normalizedRows.filter { query.matchesAny(normalized: $0) }.count }
        Self.report("search rows=10000 before=\(before) after=\(after) prepareOnce=\(prepare) hits=\(hits)")
        #expect(hits > 0)
    }

    // MARK: - A6 アクセスを許可

    @Test("「アクセスを許可…」は、覆う許可があればパネルを出さず true。無ければパネルで選んだものを足す")
    func requestAccessSkipsPanelWhenCovered() async throws {
        let temporary = try TemporaryDirectory("dd-grant")
        let shelf = try temporary.directory("shelf")
        let inner = try temporary.directory("shelf/inner")
        let suite = PreferencesSuite(label: "dd-grant")
        let store = FolderAccessStore(defaults: suite.defaults)
        let responder = ScriptedSheetResponder(replies: [.choose([shelf])])
        let first = await SheetScripting.$responder.withValue(responder) {
            await store.requestAccess(toFolder: shelf, message: "m", locale: Locale(identifier: "en"))
        }
        #expect(first)
        #expect(responder.presentations.map(\.kind) == [.openPanel])
        let second = await SheetScripting.$responder.withValue(responder) {
            await store.requestAccess(toFolder: inner, message: "m", locale: Locale(identifier: "en"))
        }
        #expect(second, "親の許可が覆う")
        #expect(responder.presentations.count == 1, "覆われていればパネルを出さない")

        let cancelled = ScriptedSheetResponder(replies: [.cancel])
        let other = try temporary.directory("other")
        let third = await SheetScripting.$responder.withValue(cancelled) {
            await store.requestAccess(toFolder: other, message: "m", locale: Locale(identifier: "en"))
        }
        #expect(!third)
        #expect(cancelled.presentations.count == 1)
    }

    // MARK: - A7 自動リネーム

    @Test("自動リネームは、開いているフォルダの本の中の項目を候補にしない(本の外の項目は変える)")
    func scanSkipsItemsInsideOpenBook() throws {
        let temporary = try TemporaryDirectory("dd-auto-rename")
        let shelf = try temporary.directory("shelf")
        let book = try temporary.directory("shelf/book")
        try Data("x".utf8).write(to: book.appendingPathComponent("p [tag].png"))
        try Data("x".utf8).write(to: shelf.appendingPathComponent("other [tag].zip"))
        let text = AutoRename.RuleText(find: " [tag]", replaceWith: "", includesFolders: true)
        let plan = AutoRenamePlan(
            rules: [.init(id: UUID(), name: "1", text: text)],
            targets: [.init(id: UUID(), ruleIndex: 0, path: PlaceKey.spelling(of: shelf.path), includesSubfolders: true)]
        )
        let result = AutoRenameScanner.examine(
            folder: shelf.path, recursive: true, plan: plan, inUsePaths: [book.path], takesSnapshots: false, isProtected: { _ in false }
        )
        #expect(result.candidates.map(\.name) == ["other [tag].zip"])
        #expect(result.foldersWithItemsInUse == [PlaceKey.spelling(of: book.path)])
    }

    // MARK: - A8 書庫のエントリの上限

    /// 中身は `data`(deflate)で、申告(ローカルヘッダーと中央ディレクトリ)だけを `declared` に書き換えた zip。
    private static func underdeclaredZip(at url: URL, entry: String, data: Data, declared: UInt32) throws {
        var zip = ZipFixtureBuilder()
        zip.add(entry, data)
        try zip.write(to: url)
        var bytes = [UInt8](try Data(contentsOf: url))
        func patch(signature: [UInt8], offset: Int) {
            var index = 0
            while index + offset + 4 <= bytes.count {
                if Array(bytes[index..<index + 4]) == signature {
                    withUnsafeBytes(of: declared.littleEndian) { bytes.replaceSubrange(index + offset..<index + offset + 4, with: $0) }
                }
                index += 1
            }
        }
        patch(signature: [0x50, 0x4B, 0x03, 0x04], offset: 22)
        patch(signature: [0x50, 0x4B, 0x01, 0x02], offset: 24)
        try Data(bytes).write(to: url)
    }

    @Test("書庫のエントリは伸長しながら数えて上限で止まる(申告を偽った zip)。上限以下は今と同じバイト列。rar・7z も上限を守る")
    func boundedDataStopsAtLimit() throws {
        let temporary = try TemporaryDirectory("dd-bounded")
        let liar = temporary.file("liar.cbz")
        try Self.underdeclaredZip(at: liar, entry: "1.png", data: Data(count: 64 * 1024), declared: 100)
        let reader = try makeArchiveReader(for: liar)
        #expect(reader.entryUncompressedSize(at: "1.png") == 100, "申告は偽ってある")
        #expect((try? reader.data(at: "1.png", limit: 4096)) == nil, "申告は上限より小さいが、伸長した量で止まる")

        var zip = ZipFixtureBuilder()
        zip.add("1.png", PageImageFactory.png(number: 1))
        let honest = temporary.file("honest.cbz")
        try zip.write(to: honest)
        let honestReader = try makeArchiveReader(for: honest)
        let whole = try honestReader.data(at: "1.png")
        #expect(try honestReader.data(at: "1.png", limit: Int64(whole.count)) == whole)
        #expect((try? honestReader.data(at: "1.png", limit: Int64(whole.count - 1))) == nil)

        for fixture in ["rar/rar-flat.cbr", "7z/7z-flat.cb7"] {
            let archive = try FixtureArchive.reader(fixture)
            let path = try #require(try archive.listFilePaths().first)
            let data = try archive.data(at: path)
            #expect(try archive.data(at: path, limit: Int64(data.count)) == data, "\(fixture)")
            #expect((try? archive.data(at: path, limit: Int64(data.count - 1))) == nil, "\(fixture)")
        }
    }

    /// 渡された上限を覚え、伸長しすぎたものとして断る reader。
    private nonisolated final class LimitRecordingReader: ArchiveReading, @unchecked Sendable {
        private(set) var limits: [Int64] = []
        func listFilePaths() throws -> [String] { ["a.pdf"] }
        func data(at path: String) throws -> Data { Data() }
        func data(at path: String, limit: Int64) throws -> Data {
            limits.append(limit)
            throw ArchiveReaderError.entryTooLarge
        }
        func entryDates(at path: String) -> (created: Date?, modified: Date?) { (nil, nil) }
        func entriesInArchiveOrder() throws -> [ArchiveEntryDescriptor] { [] }
        func readEntry(at path: String, _ body: (Data) throws -> Void) throws {}
    }

    @Test("書庫の中の PDF・ページは上限つきの口で読む(上限を超えれば読まない。申告を偽った本のページも上限以下なら今どおり読める)")
    func pageLoaderRefusesUnderdeclaredEntry() async throws {
        let recorder = LimitRecordingReader()
        #expect(BookLoader.pdfDocument(atEntry: "a.pdf", in: recorder) == nil)
        #expect(recorder.limits == [BookLoader.maxInMemoryPDFBytes])

        // 実物の 512MB を超える伸長は CI で確保できないので、上限以下の偽った本で、ページの読み・寸法の下調べが新しい口を通って
        // 今どおり答えることを確かめる(上限での止まり方は boundedDataStopsAtLimit)。
        let temporary = try TemporaryDirectory("dd-pageloader")
        let png = PageImageFactory.png(number: 1)
        let url = temporary.file("book.cbz")
        // 申告だけを 10 バイトへ(中央ディレクトリとローカルヘッダー)。
        try Self.underdeclaredZip(at: url, entry: "1.png", data: png, declared: 10)
        let book = try await FixtureBook.load(url)
        let loader = PageLoader(book: book, usesThumbnailDiskCache: false)
        #expect(await loader.rawImageData(at: 0) == png)
        #expect(await loader.pageSize(at: 0) != nil)
    }

    @Test("1 万回のエントリの読みの時間(前: data(at:)、後: data(at:limit:)。合否にしない)")
    func pageReadTimingBeforeAfter() throws {
        let temporary = try TemporaryDirectory("dd-read-timing")
        var zip = ZipFixtureBuilder()
        zip.add("1.png", PageImageFactory.png(number: 1))
        let url = temporary.file("book.cbz")
        try zip.write(to: url)
        let reader = try makeArchiveReader(for: url)
        let before = try ContinuousClock().measure { for _ in 0..<10_000 { _ = try reader.data(at: "1.png") } }
        let after = try ContinuousClock().measure { for _ in 0..<10_000 { _ = try reader.data(at: "1.png", limit: 512 * 1024 * 1024) } }
        Self.report("entryRead reads=10000 before=\(before) after=\(after)")
    }

    // MARK: - A10 本の名前

    @Test("本の名前は 1 つの決まり: 本・画像の拡張子だけを外し、フォルダの本の「.」は残す")
    func bookFileNameRules() {
        #expect(BookFileName.displayName(forBookID: "/x/Sample vol.3") == "Sample vol.3")
        #expect(BookFileName.displayName(forBookID: "/x/Sample vol.3.cbz") == "Sample vol.3")
        #expect(BookFileName.displayName(forBookID: "/x/Sample.PDF") == "Sample")
        #expect(BookFileName.displayName(forBookID: "/x/page.png") == "page")
        #expect(BookFileName.displayName(forBookID: "/x/folder.cbz") == "folder", "本の拡張子で終わる名前のフォルダは外れる(問い合わせない)")
        #expect(MetadataRulesStore.baseName(forBookID: "/x/Sample vol.3") == BookFileName.displayName(forBookID: "/x/Sample vol.3"))
        #expect(MetadataRulesStore.baseName(forBookID: "/x/a.cbz") == "a")
    }

    @Test("コレクションの本の題も同じ決まり(フォルダの本の「.」は残し、本の拡張子で終わる名前のフォルダは外れる)")
    func collectionTitlesFollowBookFileName() async throws {
        let temporary = try TemporaryDirectory("dd-titles")
        let dotted = try temporary.directory("Sample vol.3")
        let suffixed = try temporary.directory("folder.cbz")
        let file = temporary.file("Other vol.2.cbz")
        try Data("x".utf8).write(to: file)
        let titles = await FileSystem.run { access in
            [dotted, suffixed, file].map { CollectionStore.makePendingItem(for: $0, access: access)?.title }
        }
        #expect(titles == ["Sample vol.3", "folder", "Other vol.2"])
    }

    // MARK: - A11 Finder で見せる

    @Test("Finder で見せる: フォルダの本 1 冊は開き、ファイル 1 つ・2 つ以上は親で選ぶ")
    func revealPlanForBooks() {
        let folder = URL(filePath: "/x/book", directoryHint: .isDirectory)
        let file = URL(filePath: "/x/a.cbz", directoryHint: .notDirectory)
        #expect(FinderReveal.plan(for: [folder], isDirectory: true) == .open(folder))
        #expect(FinderReveal.plan(for: [file], isDirectory: false) == .select([file]))
        #expect(FinderReveal.plan(for: [folder, file], isDirectory: nil) == .select([folder, file]))
        #expect(FinderReveal.plan(for: [folder], isDirectory: nil) == .select([folder]), "種別が分からなければ選ぶ")
        // メタデータの編集は種別を名前から決める(画像 1 枚の本はファイル。開くと既定のアプリが起動してしまう)。
        #expect(BookFileName.looksLikeFolderBook("/x/Sample vol.3"))
        #expect(!BookFileName.looksLikeFolderBook("/x/a.cbz"))
        #expect(!BookFileName.looksLikeFolderBook("/x/page.png"))
    }

    // MARK: - A12 バイト数

    @Test("バイト数は表示言語の書き方(0・999・1536 バイト)")
    func byteCountTextFollowsLocale() {
        let samples: [Int64] = [0, 999, 1536, 2_500_000]
        #expect(samples.map { $0.byteCountText(locale: Locale(identifier: "ja_JP")) } == ["0 kB", "1 kB", "2 kB", "2.5 MB"])
        #expect(samples.map { $0.byteCountText(locale: Locale(identifier: "en_US")) } == ["Zero kB", "1 kB", "2 kB", "2.5 MB"])
        // フランス語の数と単位のあいだは狭い改行しない空白(U+202F)。比べるときは空白を揃える。
        let french = samples.map { $0.byteCountText(locale: Locale(identifier: "fr_FR")).replacing(/\s/, with: " ") }
        #expect(french == ["Zéro ko", "1 ko", "2 ko", "2,5 Mo"])
    }

    // MARK: - A13 格納する拡張子

    @Test("CBZ と「圧縮」は同じ一覧で格納する(heif・jxl・jp2 も)。BMP・XML は deflate")
    func cbzStoresSameExtensionsAsCompressor() {
        for name in ["a.heif", "a.JXL", "a.jp2", "a.jpg", "a.webp", "a.zip"] {
            #expect(!ZipWriter.compresses(name), "\(name)")
            #expect(ZipWriter.compressionMethod(for: name) == .none, "\(name)")
        }
        for name in ["a.bmp", "ComicInfo.xml", "a.tif"] {
            #expect(ZipWriter.compresses(name), "\(name)")
            #expect(ZipWriter.compressionMethod(for: name) == .deflate, "\(name)")
        }
    }

    // MARK: - A14 入れ物の絵の縮小

    @Test("入れ物の絵の縮小は画素数の上限を見る(巨大な寸法の見出しは読まない)。縮小した寸法は今と同じ")
    func decodeSourceRejectsHugePixelCount() throws {
        let huge = Self.bmpHeader(width: 30000, height: 30000)
        let hugeSource = try #require(CGImageSourceCreateWithData(huge as CFData, nil))
        #expect(ImageDecoder.decode(source: hugeSource, maxPixelSize: 128) == nil)

        let png = PageImageFactory.png(number: 1)
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(ImageDecoder.decode(source: source, maxPixelSize: 64))
        #expect(max(image.width, image.height) <= 64)
        let oldSource = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let old = try #require(CGImageSourceCreateThumbnailAtIndex(oldSource, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ] as CFDictionary))
        #expect(image.width == old.width && image.height == old.height)
    }

    private static func bmpHeader(width: Int32, height: Int32) -> Data {
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let pixelBytes = UInt32(clamping: Int64(width) * Int64(height) * 4)
        data.append(contentsOf: [0x42, 0x4D])
        append(UInt32(54).addingReportingOverflow(pixelBytes).partialValue.littleEndian)
        append(UInt32(0))
        append(UInt32(54).littleEndian)
        append(UInt32(40).littleEndian)
        append(width.littleEndian)
        append(height.littleEndian)
        append(UInt16(1).littleEndian)
        append(UInt16(32).littleEndian)
        append(UInt32(0))
        append(pixelBytes.littleEndian)
        append(Int32(2835).littleEndian)
        append(Int32(2835).littleEndian)
        append(UInt32(0))
        append(UInt32(0))
        return data
    }
}
