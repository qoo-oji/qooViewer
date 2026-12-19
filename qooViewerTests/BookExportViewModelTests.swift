import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 書き出しウインドウの下ごしらえと書き込み(ViewModels/BookExportViewModel.swift)。
///
/// 実際の書き出しの中身(CBZ / EPUB / PDF の往復)は段階 3 の `CbzExportTests` などが見る。
/// ここで見るのは**その前後** ―― 材料の集め方(`prepare`)と、出力先への置き方(`write`)。
///
/// 書き込みはテスト用のサブクラスで差し替える。`prepare` と `write` を分けてあるのは、
/// `exportOne` が `BookLoader.load(from:)` を通る(= 共有のページ一覧キャッシュに触れる)ため。
@MainActor
struct BookExportViewModelTests {
    /// 実際には書き出さず、材料と「書いた瞬間の様子」だけを控えるサブクラス。
    private final class StubExportViewModel: BookExportViewModel {
        override var format: BookExportFormat { .cbz }
        override var supportsCoverSelection: Bool { true }

        private(set) var writtenTo: [URL] = []
        /// `export` が呼ばれた時点で、この URL がまだ存在していたか。
        var sourceURLToWatch: URL?
        private(set) var sourceExistedDuringExport: [Bool] = []
        /// true にすると書き込みが失敗する(後始末の確認用)。
        var failsToWrite = false
        /// true にすると書きかけのファイルを置いてから、取り消されるまで待つ(TW-4 の「いま書いている本」)。
        var waitsForCancellation = false
        /// `waitsForCancellation` の待ちに入ったか。
        private(set) var isWaitingInExport = false

        override func export(_ prepared: PreparedBook, to destination: WriteTarget) async throws {
            if waitsForCancellation {
                try Data("partial".utf8).write(to: destination.url)
                isWaitingInExport = true
                // 取り消されると Task.sleep が CancellationError を投げる(Exporter のページのループの checkCancellation と同じ)。
                // 待ち: 見立て(作り物の中の動き)
                while true { try await Task.sleep(for: .milliseconds(5)) }
            }
            if let sourceURLToWatch {
                sourceExistedDuringExport.append(
                    FileManager.default.fileExists(atPath: sourceURLToWatch.path)
                )
            }
            if failsToWrite { throw SimpleError(message: "stub failure") }
            writtenTo.append(destination.url)
            try Data("stub".utf8).write(to: destination.url)
        }
    }

    private struct Environment {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let temporary: TemporaryDirectory

        init() throws {
            library = try InMemoryLibrary(label: "export")
            suite = PreferencesSuite(label: "export")
            preferences = suite.makePreferences()
            temporary = try TemporaryDirectory("export")
        }

        func close() { library.close() }

        func makeViewModel() -> StubExportViewModel {
            let viewModel = StubExportViewModel(
                bookmarkStore: library.bookmarks, layoutStore: library.layouts,
                metadataStore: library.metadata, preferences: preferences,
                // 対象一覧は組み立てない(登録済みの全本の実在確認が走るため)。
                loadsEligibleRows: false
            )
            // 書き出したファイルを置く窓口は、変更の知らせ先を持たないもの(共有の FileItems.shared に触れない)。
            viewModel.fileOperations = FileItems()
            return viewModel
        }

        /// ページの中身を持たない、材料集めから見えるぶんだけの本。
        func book(_ name: String, pageKeys: [String] = ["p1", "p2", "p3"]) -> MangaBook {
            let url = temporary.file(name)
            return MangaBook(
                id: url.path, title: name, sourceURL: url,
                pages: SamplePages.pages(pageKeys), pageOrderSource: .fileName
            )
        }

        func row(for book: MangaBook) -> BookExportViewModel.Row {
            BookExportViewModel.Row(
                bookID: book.id, hasLayout: false, hasBookmarks: false, hasMetadata: false
            )
        }
    }

    // MARK: - 空き容量の確かめ(2026-10-04 の監査 TW-21)

    @Test("元の本の合計はメインの外で数える材料から求まり(フォルダは中身の合計、見つからない本は 0)、確かめの後は淡色が解ける")
    func theSourceSizeIsSummedFromMaterials() async throws {
        let environment = try Environment()
        defer { environment.close() }
        let folder = try environment.temporary.directory("folder-book")
        try Data(repeating: 1, count: 300).write(to: folder.appendingPathComponent("001.png"))
        try Data(repeating: 1, count: 200).write(to: folder.appendingPathComponent("002.png"))
        let archive = environment.temporary.file("book.cbz")
        try Data(repeating: 1, count: 1_000).write(to: archive)
        let materials: [(direct: URL?, material: StoredBookLocator.Material)] = [
            (nil, StoredBookLocator.Material(bookID: folder.path, bookmark: nil)),
            (archive, StoredBookLocator.Material(bookID: "/not/recorded.cbz", bookmark: nil)),
            (nil, StoredBookLocator.Material(bookID: environment.temporary.file("gone.cbz").path, bookmark: nil)),
        ]
        let total = await FileSystem.run { _ in BookExportViewModel.totalSourceSize(of: materials) }
        #expect(total == 1_500)

        let viewModel = environment.makeViewModel()
        #expect(await viewModel.hasSufficientDiskSpace(at: environment.temporary.url))
        #expect(!viewModel.isBusy)
    }

    @Test("空き容量を確かめている間にウインドウを閉じたら書き出さず、開き直しても書き出さない(2026-10-04 のレビューの R8a-2)")
    func closingTheWindowDuringTheDiskCheckAbandonsTheExport() async throws {
        let environment = try Environment()
        defer { environment.close() }
        let viewModel = environment.makeViewModel()
        let destination = environment.temporary.url

        // 閉じずに待てば書き出しへ進む(対象の行が無いので書くものは無い)。
        #expect(await viewModel.exportAfterCheckingDiskSpace(destinationFolder: destination) == .exported)

        // 確かめている途中(メインの外で数えている間)に閉じる。確かめの結果はメインへ戻ってから読むので、淡色になったのを見て
        // 同じ周回の中で閉じれば、必ず「確かめている間」になる。
        let closed = Task { await viewModel.exportAfterCheckingDiskSpace(destinationFolder: destination) }
        // 待ち: 周回(メインの順番で決まる。時間では決まらない)
        while !viewModel.isBusy { await Task.yield() }
        viewModel.setPresented(false)
        #expect(await closed.value == .abandoned)

        // 閉じて開き直した場合も同じ。
        let reopened = Task { await viewModel.exportAfterCheckingDiskSpace(destinationFolder: destination) }
        // 待ち: 周回(メインの順番で決まる。時間では決まらない)
        while !viewModel.isBusy { await Task.yield() }
        viewModel.setPresented(true)
        viewModel.setPresented(false)
        viewModel.setPresented(true)
        #expect(await reopened.value == .abandoned)
        #expect(!viewModel.isBusy)
    }

    // MARK: - シークレットウインドウ

    /// シークレットウインドウからの 1 冊書き出しは、書き出し本体もカバー欄もページ一覧のディスクキャッシュを読み書きしない
    /// (2026-09-23 の監査まではどちらも既定のまま使っていた)。作った側が決めた値が、あとから作られるカバー欄にも届くこと。
    @Test("ページ一覧キャッシュを使わない指定は、カバー欄にも届く")
    func theNoPageListCacheSettingReachesTheCoverColumn() throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        #expect(viewModel.usesPageListCache)
        #expect(viewModel.coverController.usesPageListCache)

        viewModel.usesPageListCache = false
        #expect(!viewModel.coverController.usesPageListCache)

        // カバー欄を先に作ってから決めても届く。
        let other = env.makeViewModel()
        _ = other.coverController
        other.usesPageListCache = false
        #expect(!other.coverController.usesPageListCache)
    }

    // MARK: - 読み方向の優先順位(DB > 開いている本 > 既定)

    @Test("読み方向は、本ごとの上書き → 開いている本の表示 → 環境設定の既定 の順に決まる")
    func theReadingDirectionFollowsItsPriority() async throws {
        let env = try Environment()
        defer { env.close() }
        env.preferences.defaultReadingDirectionSetting = .leftToRight
        let viewModel = env.makeViewModel()
        let book = env.book("book")
        let row = env.row(for: book)
        let openRightToLeft = BookExportViewModel.OpenBookDisplayState(
            readingDirection: .rightToLeft, displayMode: .spread
        )

        // 3つとも無いときは環境設定の既定。**必ず確定した値になる**(nil のままにすると、
        // Apple Books が既定の左開きで開いてしまう。PreparedBook.readingDirection 参照)。
        #expect(await viewModel.prepare(row: row, book: book, displayState: nil).readingDirection
            == .leftToRight)
        // 開いている本の表示は、環境設定より優先される。
        #expect(await viewModel.prepare(row: row, book: book, displayState: openRightToLeft)
            .readingDirection == .rightToLeft)
        // 本ごとの上書きがあれば、それがいちばん強い。
        env.library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        #expect(await viewModel.prepare(row: row, book: book, displayState: openRightToLeft)
            .readingDirection == .leftToRight)
    }

    @Test("見開きの強制も同じ順序で決まる(こちらは上書きが無ければ nil のまま)")
    func theForcedDisplayModeFollowsTheSamePriority() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("book")
        let row = env.row(for: book)
        let openSingle = BookExportViewModel.OpenBookDisplayState(
            readingDirection: .leftToRight, displayMode: .single
        )

        #expect(await viewModel.prepare(row: row, book: book, displayState: nil).forcedDisplayMode == nil)
        #expect(await viewModel.prepare(row: row, book: book, displayState: openSingle)
            .forcedDisplayMode == .single)
        env.library.layouts.setForcedDisplayMode(for: book, .spread)
        #expect(await viewModel.prepare(row: row, book: book, displayState: openSingle)
            .forcedDisplayMode == .spread)
    }

    @Test("書き出しウインドウでは、上書きが無ければ最後にビューアで表示していた読み方向・見開きを使う")
    func theLastShownStateFillsInWithoutAnOverride() async throws {
        let env = try Environment()
        defer { env.close() }
        env.preferences.defaultReadingDirectionSetting = .rightToLeft
        let viewModel = env.makeViewModel()
        let book = env.book("book")
        let row = env.row(for: book)
        // ビューアの r キーでの切り替えは、上書きの無い本では BookReadingState にだけ残る(2026-09-26 まで無視されていた)。
        env.library.records.insert(ReadingStateRow(bookID: book.id, displayMode: .single, readingDirection: .leftToRight))

        let prepared = await viewModel.prepare(row: row, book: book, displayState: nil)
        #expect(prepared.readingDirection == .leftToRight)
        #expect(prepared.forcedDisplayMode == .single)
        // 本ごとの上書きのほうが強い。
        env.library.layouts.setReadingDirectionOverride(for: book, .rightToLeft)
        #expect(await viewModel.prepare(row: row, book: book, displayState: nil).readingDirection == .rightToLeft)
    }

    @Test("まだ取り込んでいないファイル自身の指定は、最後の表示状態・既定より先に使い、取り込み済みなら見ない")
    func anUnimportedSourceHintComesBeforeTheLastShownState() async throws {
        let env = try Environment()
        defer { env.close() }
        env.preferences.defaultReadingDirectionSetting = .leftToRight
        let viewModel = env.makeViewModel()
        var book = env.book("book")
        book.sourceLayoutHint = SourceLayoutHint(pageProgressionDirection: .rightToLeft, forcedDisplayMode: .single)
        let row = env.row(for: book)

        let prepared = await viewModel.prepare(row: row, book: book, displayState: nil)
        #expect(prepared.readingDirection == .rightToLeft)
        #expect(prepared.forcedDisplayMode == .single)

        // 取り込んだ後に利用者が上書きを消した本では、ファイルの指定には戻らない(ビューアと同じ)。
        env.library.layouts.importSourceLayoutIfNeeded(for: book)
        env.library.layouts.setReadingDirectionOverride(for: book, nil)
        env.library.layouts.setForcedDisplayMode(for: book, nil)
        let afterImport = await viewModel.prepare(row: row, book: book, displayState: nil)
        #expect(afterImport.readingDirection == .leftToRight)
        #expect(afterImport.forcedDisplayMode == nil)
    }

    // MARK: - ブックマークの解決

    @Test("鍵を持つブックマークは鍵で、持たない古い行は従来順の番号で解決する")
    func bookmarksAreResolvedByKeyOrByLegacyIndex() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("book", pageKeys: ["p1", "p2", "p3"])
        let row = env.row(for: book)

        env.library.bookmarks.addBookmark(
            bookID: book.id, pageIndex: 0, pageKey: "p3", name: "keyed"
        )
        // 1.36 以前の行。番号は**従来順**で記録されている。
        env.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, name: "legacy")
        // 範囲外の番号を持つ壊れた行は落とす。
        env.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 99, name: "broken")

        let prepared = await viewModel.prepare(row: row, book: book, displayState: nil)
        #expect(prepared.bookmarks.map(\.name) == ["keyed", "legacy"])
        // 鍵を持つ行は、番号(0)ではなく鍵(p3)が権威。
        #expect(prepared.bookmarks.map(\.pageKey) == ["p3", "p2"])
    }

    @Test("除外ページは、含めない設定なら古いブックマークの番号の数え方からも外れる")
    func excludedPagesShiftTheLegacyBookmarkIndices() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("book", pageKeys: ["p1", "p2", "p3"])
        let row = env.row(for: book)
        env.library.layouts.setPageLayoutState(for: book, pageKey: "p1", state: .excluded)
        env.library.bookmarks.addBookmark(bookID: book.id, pageIndex: 1, name: "legacy")

        // 既定(除外ページを含めない)では、p1 が消えるので番号1は p3。
        #expect(await viewModel.prepare(row: row, book: book, displayState: nil)
            .bookmarks.map(\.pageKey) == ["p3"])

        viewModel.includeExcludedPages = true
        #expect(await viewModel.prepare(row: row, book: book, displayState: nil)
            .bookmarks.map(\.pageKey) == ["p2"])
    }

    // MARK: - 出力先への置き方

    @Test("出力先が元ファイルと同じでも、書いている間ずっと元ファイルは生きている")
    func theOriginalSurvivesWhenTheDestinationIsTheSameFile() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        // 「cbz を開いて cbz として同じ場所へ書き出す」= 出力先のパスが元ファイルと同じになる。
        let sourceURL = env.temporary.file("book.cbz")
        try Data("original".utf8).write(to: sourceURL)
        let book = env.book("book.cbz")
        viewModel.sourceURLToWatch = sourceURL
        // 同名ファイルの確認には先に答えておく(この経路では画面が無い)。
        viewModel.resolveOverwrite(.overwrite, applyToRemaining: true)

        let prepared = await viewModel.prepare(row: env.row(for: book), book: book, displayState: nil)
        try await viewModel.write(prepared, to: env.temporary.url)

        // バグ修正の要: Exporter は書き始めに出力先を消すので、直接書くと**元ファイルが消え**、
        // そこから1枚ずつ読み出すページ画像も失われていた。必ず一時ファイルへ書いて置き換える。
        #expect(viewModel.sourceExistedDuringExport == [true])
        #expect(viewModel.writtenTo.first?.lastPathComponent.hasPrefix(".qooViewer-export-") == true)
        #expect(try String(contentsOf: sourceURL, encoding: .utf8) == "stub")
        // 一時ファイルは残らない。
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: env.temporary.url.path)
        #expect(leftovers.contains { $0.hasPrefix(".qooViewer-export-") } == false)
    }

    @Test("書き出しに失敗したら、一時ファイルも出力先の中途半端なファイルも残さない")
    func aFailedExportLeavesNothingBehind() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let destination = env.temporary.file("book.cbz")
        try Data("original".utf8).write(to: destination)
        let book = env.book("book.cbz")
        viewModel.failsToWrite = true
        viewModel.resolveOverwrite(.overwrite, applyToRemaining: true)

        let prepared = await viewModel.prepare(row: env.row(for: book), book: book, displayState: nil)
        await #expect(throws: (any Error).self) {
            try await viewModel.write(prepared, to: env.temporary.url)
        }

        // 元(= 出力先)のファイルはそのまま。
        #expect(try String(contentsOf: destination, encoding: .utf8) == "original")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: env.temporary.url.path)
        #expect(leftovers.contains { $0.hasPrefix(".qooViewer-export-") } == false)
    }

    @Test("同名ファイルの確認でスキップを選ぶと、出力先には手を付けない")
    func skippingLeavesTheExistingFileAlone() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let destination = env.temporary.file("book.cbz")
        try Data("original".utf8).write(to: destination)
        let book = env.book("book.cbz")
        viewModel.resolveOverwrite(.skip, applyToRemaining: true)

        let prepared = await viewModel.prepare(row: env.row(for: book), book: book, displayState: nil)
        await #expect(throws: BookExportViewModel.ExportSkippedByUser.self) {
            try await viewModel.write(prepared, to: env.temporary.url)
        }
        #expect(viewModel.writtenTo.isEmpty)
        #expect(try String(contentsOf: destination, encoding: .utf8) == "original")
    }

    @Test("「キャンセル」はいま書いている本にも届き、出力先に何も置かず、成功にも失敗にも数えない(2026-10-04 の監査 TW-4)")
    func cancellingReachesTheBookBeingWritten() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        // 共有のページ一覧キャッシュに触れない(BookLoader.load を通るので)。
        viewModel.usesPageListCache = false
        viewModel.waitsForCancellation = true
        let folder = try FixtureFolder.make(at: env.temporary.file("book"), pages: [.init("p01.png", number: 1)])
        let output = env.temporary.file("out")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let book = MangaBook(id: folder.path, title: "book", sourceURL: folder, pages: [])

        let run = Task { await viewModel.exportOpenBook(book, displayState: nil, to: output) }
        _ = await eventuallyHere { viewModel.isWaitingInExport }
        #expect(viewModel.isWaitingInExport)
        viewModel.cancel()
        let failure = await run.value

        #expect(failure == nil)
        #expect(viewModel.wasCancelled)
        #expect(viewModel.successCount == 0)
        #expect(viewModel.failures.isEmpty)
        #expect(!viewModel.isExporting)
        // 書きかけの一時ファイルも残らない。
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    @Test("前に落ちた書き出しの一時ファイルは、次にそのフォルダへ書き出すときに片付ける。新しいもの・名前の形が違うものは残す(2026-10-05 の監査)")
    func staleTemporaryFilesAreSweptFromTheDestination() async throws {
        let env = try Environment()
        defer { env.close() }
        let folder = try env.temporary.directory("out")
        let prefix = TemporaryFileStore.placingPrefix
        let stale = folder.appendingPathComponent("\(prefix)\(UUID().uuidString).cbz")
        let fresh = folder.appendingPathComponent("\(prefix)\(UUID().uuidString).epub")
        // 画像・保存データの書き出し(`FileItems.place(_:at:)`)は宛先の拡張子で作るので、拡張子は問わない(2026-12-18 のレビュー)。
        let staleImage = folder.appendingPathComponent("\(prefix)\(UUID().uuidString).png")
        let lookalike = folder.appendingPathComponent("\(prefix)notes.cbz")
        let userFile = folder.appendingPathComponent("book.cbz")
        for url in [stale, staleImage, fresh, lookalike, userFile] { try Data("x".utf8).write(to: url) }
        let old = Date().addingTimeInterval(-2 * TemporaryFileStore.placingLeftoverAge)
        for url in [stale, staleImage, lookalike, userFile] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }

        await FileSystem.sweepPlacingLeftovers(in: folder)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(!FileManager.default.fileExists(atPath: staleImage.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path), "走っているかもしれない書き出しの一時ファイルを消した")
        #expect(FileManager.default.fileExists(atPath: lookalike.path), "名前の形が違うファイルを消した")
        #expect(FileManager.default.fileExists(atPath: userFile.path))
    }

    @Test("同じ ViewModel で書き出しが走っている間は、2 本目を始めない(1 本目の状態と待ちを壊さない。2026-10-05 の監査 A5-1)")
    func aSecondExportDoesNotStartWhileOneRuns() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        viewModel.usesPageListCache = false
        viewModel.waitsForCancellation = true
        let folder = try FixtureFolder.make(at: env.temporary.file("book"), pages: [.init("p01.png", number: 1)])
        let output = env.temporary.file("out")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let book = MangaBook(id: folder.path, title: "book", sourceURL: folder, pages: [])

        let first = Task { await viewModel.exportOpenBook(book, displayState: nil, to: output) }
        _ = await eventuallyHere { viewModel.isWaitingInExport }
        #expect(viewModel.isWaitingInExport)

        // 2 本目はすぐ戻り、1 本目は書き出し中のまま(以前は状態を初めに戻して並んで走った)。
        let second = await viewModel.exportOpenBook(book, displayState: nil, to: output)
        #expect(second == nil)
        #expect(viewModel.isExporting)
        #expect(viewModel.totalCount == 1)

        viewModel.cancel()
        _ = await first.value
        #expect(!viewModel.isExporting)
        #expect(viewModel.wasCancelled)
    }

    // MARK: - 題・著者の種と付け替え(2026-10-04 の監査 TW-1・TW-5)

    @Test("題・著者の欄は、触っていなければメタデータの今の値へ付いていき、書き換えた欄はそのまま残る(TW-1)")
    func seededTitlesFollowTheMetadataUntilEdited() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("book")
        env.library.metadata.upsert(bookID: book.id, author: "架空の一", title: "架空の題", series: "", seriesIndex: "")
        viewModel.prepareOpenBook(book)
        #expect(viewModel.titleOverrides[book.id] == "架空の題")
        #expect(viewModel.authorOverrides[book.id] == "架空の一")

        // ほかの画面(インスペクタ・メタデータの編集ウインドウ)で直した。以前は最初の値のまま凍っていた。
        env.library.metadata.upsert(bookID: book.id, author: "架空の二", title: "直した題", series: "", seriesIndex: "")
        viewModel.prepareOpenBook(book)
        #expect(viewModel.titleOverrides[book.id] == "直した題")
        #expect(viewModel.authorOverrides[book.id] == "架空の二")

        // この画面で書き換えた題は残り、触っていない著者は付いていく。
        viewModel.titleOverrides[book.id] = "書き出し用の題"
        env.library.metadata.upsert(bookID: book.id, author: "架空の三", title: "また直した題", series: "", seriesIndex: "")
        viewModel.prepareOpenBook(book)
        #expect(viewModel.titleOverrides[book.id] == "書き出し用の題")
        #expect(viewModel.authorOverrides[book.id] == "架空の三")
        let prepared = await viewModel.prepare(row: env.row(for: book), book: book, displayState: nil)
        #expect(prepared.title == "書き出し用の題")
        #expect(prepared.author == "架空の三")
    }

    @Test("行があるのに題が空の本は、題がファイル名・著者が行の値になる(棚のキャプションと同じ。MD-15(a))")
    func anEmptyTitleInARowFallsBackToTheFileName() throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("[架空工房] 架空の題")
        env.library.metadata.upsert(bookID: book.id, author: "架空の一", title: "", series: "", seriesIndex: "")
        viewModel.prepareOpenBook(book)
        #expect(viewModel.titleOverrides[book.id] == BookFileName.displayName(forBookID: book.id))
        #expect(viewModel.authorOverrides[book.id] == "架空の一")
    }

    @Test("書き出しウインドウのチェックと題・著者の編集は、本が付け替えられたら新しい bookID へ付いていく(TW-5)")
    func checksAndEditsFollowARelocatedBook() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let book = env.book("book-a")
        viewModel.prepareOpenBook(book)
        viewModel.selectedBookIDs = [book.id]
        viewModel.titleOverrides[book.id] = "書き出し用の題"
        let moved = env.temporary.file("book-b").path

        viewModel.followRelocation(BookRelocationNotice(change: FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: book.id), to: URL(fileURLWithPath: moved)),
        ])))

        #expect(viewModel.selectedBookIDs == [moved])
        #expect(viewModel.titleOverrides[moved] == "書き出し用の題")
        #expect(viewModel.titleOverrides[book.id] == nil)
        let movedRow = BookExportViewModel.Row(bookID: moved, hasLayout: false, hasBookmarks: false, hasMetadata: false)
        #expect(await viewModel.prepare(row: movedRow, book: book, displayState: nil).title == "書き出し用の題")
    }

    @Test("カバー名の控えは、ほかの画面でカバーを変えたら捨てて求め直す(TW-2)")
    func coverNamesAreDroppedWhenAnotherWindowChangesTheCover() async throws {
        let env = try Environment()
        defer { env.close() }
        let viewModel = env.makeViewModel()
        let controller = viewModel.coverController
        let book = env.book("book")
        env.library.layouts.setCoverPageKey(for: book, pageKey: "p1", displayName: "p1.jpg")
        await controller.refreshCoverName(forBookID: book.id)
        #expect(controller.coverDisplayName(forBookID: book.id) == "p1.jpg")
        let taskID = controller.coverNameTaskID(forBookID: book.id)

        // もう 1 つの書き出しウインドウ(別のコントローラ)で変えた ―― 知らせ(.layoutDataDidChange)だけが届く。
        env.library.layouts.setCoverPageKey(for: book, pageKey: "p3", displayName: "p3.jpg")
        #expect(controller.coverNameTaskID(forBookID: book.id) != taskID, "セルが求め直さない")
        #expect(controller.resolvedCoverNames[book.id] == nil)
        await controller.refreshCoverName(forBookID: book.id)
        #expect(controller.coverDisplayName(forBookID: book.id) == "p3.jpg")
    }

    // MARK: - ゴミ箱(要求 Q43)

    @Test("ゴミ箱へ入れた本は、書き出しの一覧に出ない")
    func aTrashedBookIsNotListed() async throws {
        let env = try Environment()
        defer { env.close() }
        let kept = env.temporary.file("kept.cbz")
        let trashed = env.temporary.file("trashed.cbz")
        for url in [kept, trashed] {
            try Data("a".utf8).write(to: url)
            env.library.metadata.upsert(
                bookID: url.path, author: "a", title: "t", series: "", seriesIndex: "", anchors: .probe(url))
        }
        let trash = try env.temporary.directory(".Trash")
        try FileManager.default.moveItem(at: trashed, to: trash.appendingPathComponent("trashed.cbz"))

        let viewModel = env.makeViewModel()
        viewModel.reload()
        _ = await eventuallyHere { !viewModel.isLoadingRows }
        #expect(viewModel.rows.map(\.bookID) == [kept.path])
    }

    @Test("カバーに選んだ画像をゴミ箱へ入れたら使わない。戻せばまた使う")
    func aTrashedCoverImageIsNotUsed() async throws {
        let env = try Environment()
        defer { env.close() }
        let book = env.book("book")
        let cover = env.temporary.file("cover.jpg")
        try Data("a".utf8).write(to: cover)
        try await env.library.layouts.setExternalCover(forBookID: book.id, anchors: nil, fileURL: cover)
        #expect(await env.library.layouts.resolvedExternalCoverURL(forBookID: book.id) != nil)

        let trashed = try env.temporary.directory(".Trash").appendingPathComponent("cover.jpg")
        try FileManager.default.moveItem(at: cover, to: trashed)
        #expect(await env.library.layouts.resolvedExternalCoverURL(forBookID: book.id) == nil)
        try FileManager.default.moveItem(at: trashed, to: cover)
        #expect(await env.library.layouts.resolvedExternalCoverURL(forBookID: book.id) != nil)
    }
}
