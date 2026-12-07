import Foundation
import QooMetaKit
import SwiftData
import Testing

@testable import qooViewer

/// 段 0 のレビューの直し(docs/plans/db-access-review-triage-2026-12-07.md の R0-3、2026-12-07)。台帳(docs/plans/db-access-ledger.tsv)で「済」と
/// 書いたが、マスの言うことを一部しか確かめていなかった表 C のマスに、足りない部分のテストを足す。
///
/// - メタデータの編集ウインドウ(C:U5 の E4・E8): 以前のテストは `applyExternalChanges` を直に呼んでいた。ここでは窓の持ちもの
///   (`MetadataEditorModel`)を開き、ほかの所が DB を書いたときの知らせ(`.bookMetadataDidChange`)の購読を通す ―― bookID つき・bookID 無し、
///   行の形が変わったときに窓の取り消しを捨てること、付け替えの知らせが来ないまま行が消えたら作り直すこと。
/// - 表紙の指定の窓口(C:U7:E5): 切り出し位置に加えて、同じ待ち(手がかりを求める間)を通る画像のファイルの指定の付け替え。
/// - 書き出しウインドウ(C:U8:E5): 付け替えで著者の編集欄と一覧の行も新しい bookID へ移ること(付け替えの知らせを通す)。
/// - メタデータ生成(C:U9:E4): 同じ起動の間に本を開き直したとき(`noteBookOpened`)と、開いていない母体の本が次の起動で作り直されること。
/// - コレクション表紙の zip の取り込み(C:U13:E5): 外れた本を知らせる文の中身。
/// - スマートライブラリの一覧(C:U18 の E8・C3): 保存データの読み込みから組み直しまでの一続きと、重なった組み直しが探す仕事を 1 回で共有すること。
/// - 本の題名(C:U20:C4): 規則の変化で控えを捨てて題を作り直すこと。
/// - 起動時の判定(C:U24:E5): アプリを閉じている間の移動を、次の起動の最初の判定が見つけて付け替えへ流すこと。
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct PersistenceReviewTableC2Tests {
    private let first = "/書庫/[架空工房] 月の庭 1.zip"
    private let second = "/書庫/[架空工房] 月の庭 2.zip"

    // MARK: - メタデータの編集ウインドウ(C:U5 の E4・E8)

    /// 窓の持ちもの(ウインドウが作るものと同じ形)。アプリの中の変更の知らせと規則の窓への名前の置き場は、このテスト専用のものを渡す。
    private func makeEditorModel(_ library: InMemoryLibrary, books: [String],
                                 suite: PreferencesSuite) -> (model: MetadataEditorModel, generator: MetadataGenerator) {
        let generator = library.makeMetadataGenerator(books: books)
        generator.start()
        let model = MetadataEditorModel(
            metadataStore: library.metadata, rulesStore: library.metadataRules,
            stores: .init(collectionStore: library.collections, bookmarkStore: library.bookmarks,
                          layoutStore: library.layouts, metadataStore: library.metadata,
                          folderAccess: FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults),
                          generator: generator, readingStates: library.readingStates),
            preferences: library.preferences, fileSystemChanges: FileSystemChangeCenter(),
            rulesPicked: MetadataRulesPicked())
        return (model, generator)
    }

    @Test("メタデータの編集ウインドウは、ほかの所が 1 冊を書いた知らせ(bookID つき)で行の形を合わせてその本の窓の取り消しを捨て、行が消えた知らせで一覧から外す(C:U5:E4)")
    func theEditorWindowFollowsOneBookWrittenElsewhere() async throws {
        let library = try InMemoryLibrary(label: "review-c2-editor-one-book")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-c2-editor-one-book")
        defer { withExtendedLifetime(suite) {} }
        let (model, generator) = makeEditorModel(library, books: [first, second], suite: suite)
        defer {
            model.close()
            generator.stop()
        }
        await model.open()
        let workspace = try #require(model.workspace)
        workspace.set(.info, to: ["架空の付記"], for: [first])
        await workspace.settle()
        #expect(workspace.canUndo)

        // ほかの所(インスペクタ・1 冊の取り込み)が 1 冊を書いてロックした。窓には知らせ(.bookMetadataDidChange、bookID つき)だけが届く。
        library.metadata.upsertAll([.init(bookID: first, values: BookMetadataValues(title: "外で直した題"), state: .locked)])
        #expect(await eventuallyHere { workspace.isLocked(first) })
        #expect(!workspace.canUndo, "行の形が変わった本の窓の取り消しを捨てていない")
        await workspace.settle()
        #expect(workspace.row(first)?.metadata.title == "外で直した題")

        // ほかの所が行を消した(bookID つきの知らせ)。
        library.metadata.delete(forBookID: second)
        #expect(await eventuallyHere { workspace.row(second) == nil })
        #expect(model.workspace === workspace, "1 冊の知らせで一覧を作り直した")
    }

    @Test("メタデータの編集ウインドウは、bookID 無しの知らせで行が消え、付け替えの知らせが続かなければ、一覧を作り直して新しいパスの本を並べる(C:U5:E4)")
    func theEditorWindowReopensWhenRowsVanishWithoutARelocationNotice() async throws {
        let library = try InMemoryLibrary(label: "review-c2-editor-reopen")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-c2-editor-reopen")
        defer { withExtendedLifetime(suite) {} }
        // 付け替えの知らせ(.booksDidRelocate)はアプリで 1 つの通知センターに届く。並んで走るほかのテストの知らせがこの本に当たらない
        // よう、このテストだけのパスにする。
        let first = "/書庫/review-c2-editor-reopen/[架空工房] 月の庭 1.zip"
        let second = "/書庫/review-c2-editor-reopen/[架空工房] 月の庭 2.zip"
        let (model, generator) = makeEditorModel(library, books: [first, second], suite: suite)
        defer {
            model.close()
            generator.stop()
        }
        await model.open()
        let original = try #require(model.workspace)
        #expect(original.row(first) != nil)

        // ストアとメタデータ生成だけが付け替わり(ストアの知らせは bookID 無し)、付け替えの知らせ(.booksDidRelocate)は来ない。
        let moved = "/書庫/review-c2-editor-reopen/移した先/[架空工房] 月の庭 1.zip"
        let change = FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: first), to: URL(fileURLWithPath: moved)),
        ])
        library.metadata.applyBookRelocation(BookRelocationPlan(bookIDs: [first: moved], directoryBookIDs: []))
        generator.relocate(using: change)

        #expect(await eventuallyHere {
            guard let current = model.workspace else { return false }
            return current !== original && current.row(moved) != nil && current.row(first) == nil
        })
    }

    @Test("メタデータの編集ウインドウは、ほかの所が何冊もまとめて書いた知らせ(bookID 無し)で、作り直さずに並べている本の行を組み直す(C:U5:E8)")
    func theEditorWindowFollowsBatchWritesElsewhere() async throws {
        let library = try InMemoryLibrary(label: "review-c2-editor-batch")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-c2-editor-batch")
        defer { withExtendedLifetime(suite) {} }
        let (model, generator) = makeEditorModel(library, books: [first, second], suite: suite)
        defer {
            model.close()
            generator.stop()
        }
        await model.open()
        let workspace = try #require(model.workspace)

        // ほかの所(保存データの読み込みなど)が 2 冊をまとめて書いた ―― 知らせは bookID 無しの 1 回。
        library.metadata.upsertAll([
            .init(bookID: first, values: BookMetadataValues(title: "まとめて書いた題 1"), state: .locked),
            .init(bookID: second, values: BookMetadataValues(title: "まとめて書いた題 2"), state: .locked),
        ])
        #expect(await eventuallyHere { workspace.isLocked(first) && workspace.isLocked(second) })
        await workspace.settle()
        #expect(workspace.row(first)?.metadata.title == "まとめて書いた題 1")
        #expect(workspace.row(second)?.metadata.title == "まとめて書いた題 2")
        #expect(model.workspace === workspace, "行が消えていない知らせで一覧を作り直した")
    }

    // MARK: - 表紙の指定の窓口(C:U7:E5)

    @Test("行の無い本へ画像のファイルを指定した直後に本が付け替えられると、指定は新しいパスの本へ書かれ、古いパスには行を作らない(C:U7:E5)")
    func coverFileFollowsARelocationWhileWaiting() async throws {
        let library = try InMemoryLibrary(label: "review-c2-cover-file")
        defer { library.close() }
        let temporary = try TemporaryDirectory("review-c2-cover-file")
        let oldURL = temporary.file("volume.cbz")
        try Data("x".utf8).write(to: oldURL)
        let oldID = MountTable.normalized(oldURL.path)
        let newURL = temporary.file("volume-renamed.cbz")
        let newID = MountTable.normalized(newURL.path)
        let image = temporary.file("cover.png")
        try PageImageFactory.png(number: 3).write(to: image)
        // 手がかりを求めている間(本の場所を解く ―― `resolveURL`)に付け替えの知らせが届く形にする。
        let entered = OneShotSignal()
        let gate = OneShotSignal()
        let controller = CoverOverrideController(
            target: .coverImage, layoutStore: library.layouts, preferences: library.preferences,
            resolveURL: { _ in
                entered.fire()
                _ = await gate.wait()
                return nil
            })

        let setting = Task { await controller.setCoverFile(forBookID: oldID, fileURL: image) }
        #expect(await entered.wait())
        try FileManager.default.moveItem(at: oldURL, to: newURL)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: oldURL, to: newURL)]))
        gate.fire()

        #expect(await setting.value)
        #expect(library.layouts.bookLayoutSettings(forBookID: newID)?.externalCoverPath != nil, "待っている指定が新しいパスへ移らない")
        #expect(library.layouts.bookLayoutSettings(forBookID: oldID) == nil, "古いパスに行を作った")
    }

    // MARK: - 書き出しウインドウ(C:U8:E5)

    /// 実際には書き出さない書き出しの持ちもの(BookExportViewModelTests の StubExportViewModel と同じ形)。
    private final class QuietExportViewModel: BookExportViewModel {
        override var format: BookExportFormat { .cbz }
        override var supportsCoverSelection: Bool { true }

        override func export(_ prepared: PreparedBook, to destinationURL: URL) async throws {
            try Data("stub".utf8).write(to: destinationURL)
        }
    }

    @Test("書き出しウインドウは、付け替えの知らせで一覧の行・チェック・題と著者の編集欄を新しい bookID へ移す(C:U8:E5)")
    func exportWindowRowsAndAuthorsFollowARelocation() async throws {
        let library = try InMemoryLibrary(label: "review-c2-export-relocation")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-c2-export-relocation")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("review-c2-export-relocation")
        let book = try temporary.directory("book-a")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        library.layouts.setReadingDirectionOverride(
            for: MangaBook(id: book.path, title: "a", sourceURL: book, pages: []), .rightToLeft)
        let viewModel = QuietExportViewModel(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, readingStates: library.readingStates, preferences: suite.makePreferences())
        viewModel.fileOperations = FileOperationService()
        #expect(await eventuallyHere { viewModel.rows.map(\.bookID) == [book.path] })
        viewModel.selectedBookIDs = [book.path]
        viewModel.titleOverrides[book.path] = "書き出し用の題"
        viewModel.authorOverrides[book.path] = "書き出し用の著者"

        // アプリでの順(BookRecordRelocator.apply): ストアを付け替えてから、付け替えの知らせ(.booksDidRelocate)が届く。
        let moved = temporary.file("book-b")
        try FileManager.default.moveItem(at: book, to: moved)
        let relocator = BookRecordRelocator(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            collectionStore: library.collections, readingStates: library.readingStates)
        await relocator.apply(FileSystemChange(relocations: [.init(from: book, to: moved)])).value

        #expect(await eventuallyHere { viewModel.rows.map(\.bookID) == [moved.path] })
        #expect(viewModel.rows.first?.hasLayout == true)
        #expect(viewModel.selectedBookIDs == [moved.path])
        #expect(viewModel.titleOverrides[moved.path] == "書き出し用の題")
        #expect(viewModel.authorOverrides[moved.path] == "書き出し用の著者", "著者の編集欄が新しい bookID へ移らない")
        #expect(viewModel.authorOverrides[book.path] == nil)
    }

    // MARK: - メタデータ生成(C:U9:E4)

    @Test("メタデータを削除した本は、同じ起動の間は母体にあっても作り直さず、その本を開き直したら作り直す(C:U9:E4)")
    func deletedMetadataComesBackWhenTheBookIsOpenedAgain() async throws {
        let library = try InMemoryLibrary(label: "review-c2-deleted-reopened")
        defer { library.close() }
        // 母体の本(読書位置などを持つ「知っている本」)。開いた本としては渡さない。
        let generator = library.makeMetadataGenerator(knownBooks: [first])
        await generator.update()
        #expect(library.metadata.record(forBookID: first) != nil)

        library.metadata.delete(forBookID: first)
        await generator.update()
        #expect(library.metadata.record(forBookID: first) == nil, "同じ起動の間に、母体にある本の行を作り直した")

        // 同じ起動の間に本を開き直した(記録の残るウインドウ ―― ViewerViewModel がメタデータ生成へ知らせる)。
        generator.noteBookOpened(first)
        await generator.update()
        #expect(library.metadata.record(forBookID: first) != nil)
    }

    @Test("メタデータを削除した本は、次の起動では開かなくても母体にあれば作り直し、母体に無い本は作り直さない(C:U9:E4)")
    func deletedMetadataOfCorpusBooksComesBackOnTheNextLaunchWithoutOpening() async throws {
        let library = try InMemoryLibrary(label: "review-c2-deleted-next-launch")
        defer { library.close() }
        let generator = library.makeMetadataGenerator(knownBooks: [first, second])
        await generator.update()
        #expect(library.metadata.record(forBookID: first) != nil)
        #expect(library.metadata.record(forBookID: second) != nil)
        library.metadata.delete(forBookID: first)
        library.metadata.delete(forBookID: second)
        await generator.update()
        #expect(library.metadata.record(forBookID: first) == nil)

        // 次の起動: 同じ保存先の上に、新しいストアとメタデータ生成を作る。母体に残るのは first だけ(second は知っている本でなくなった)。
        let nextStore = BookMetadataStore(modelContext: library.context)
        let nextGenerator = MetadataGenerator(
            metadataStore: nextStore, rulesStore: library.metadataRules, corpusStore: MetadataCorpusStore(url: nil),
            secretFolders: library.secretFolders, knownBooks: { [first] }, probe: { Set($0) })
        await nextGenerator.update()
        #expect(nextStore.record(forBookID: first) != nil, "開いていない母体の本を、次の起動で作り直さない")
        #expect(nextStore.record(forBookID: second) == nil, "母体に無い本を作り直した")
    }

    // MARK: - コレクション表紙の zip の取り込み(C:U13:E5)

    @Test("zip を読み込んだ後で本が動いていたら、その行は取り込まず、外れた冊数と読み込み直しの案内を結果の文で知らせる(C:U13:E5)")
    func staleTargetsAreReportedInTheResultMessage() async throws {
        let library = try InMemoryLibrary(label: "review-c2-cover-import-stale")
        defer { library.close() }
        let suite = PreferencesSuite(label: "review-c2-cover-import-stale")
        defer { withExtendedLifetime(suite) {} }
        let temporary = try TemporaryDirectory("review-c2-cover-import-stale")
        for (bookID, title) in [("/books/第1巻.cbz", "第1巻"), ("/books/第2巻.cbz", "第2巻")] {
            _ = library.metadata.upsert(bookID: bookID, author: "", title: title, series: "", seriesIndex: "")
        }
        var builder = ZipFixtureBuilder()
        builder.add("第1巻.jpg", PageImageFactory.jpeg(number: 1))
        builder.add("第2巻.jpg", PageImageFactory.jpeg(number: 2))
        let zipURL = temporary.file("stale.zip")
        try builder.write(to: zipURL)
        let preferences = suite.makePreferences()
        preferences.displayLanguage = .english
        let viewModel = ShelfCoverImportViewModel(sources: library.knownBookSources, preferences: preferences)
        await viewModel.load(zipAt: zipURL)
        #expect(viewModel.importableCount == 2)

        // 2 冊目は読み込んだ後で動いた(保存データは新しいパスへ付け替わった)。
        library.metadata.delete(forBookID: "/books/第2巻.cbz")
        _ = library.metadata.upsert(bookID: "/moved/第2巻.cbz", author: "", title: "第2巻", series: "", seriesIndex: "")
        await viewModel.apply()

        #expect(library.layouts.bookLayoutSettings(forBookID: "/books/第1巻.cbz")?.shelfCoverImageFileName != nil)
        #expect(library.layouts.bookLayoutSettings(forBookID: "/books/第2巻.cbz") == nil)
        #expect(library.layouts.bookLayoutSettings(forBookID: "/moved/第2巻.cbz") == nil)
        #expect(viewModel.didSucceed == false)
        let message = try #require(viewModel.resultMessage)
        #expect(message.contains("Imported 1 collection covers."))
        #expect(message.contains("1 weren't imported because their books have moved since the zip was loaded."), "外れた冊数を知らせない")
        #expect(message.contains("Choose the zip again to match them anew."))
    }

    // MARK: - スマートライブラリの一覧(C:U18 の E8・C3)

    private func makeCatalogRoot(_ label: String, names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.\(label).\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in names { try Data().write(to: root.appendingPathComponent(name)) }
        return root
    }

    @Test("スマートライブラリの一覧は、保存データの読み込みが対象フォルダを足すと、組み直してそのフォルダの本も並べる(C:U18:E8)")
    func theSmartLibraryCatalogRebuildsAfterAnImportAddsFolders() async throws {
        let library = try InMemoryLibrary(label: "review-c2-catalog-import")
        defer { library.close() }
        let root = try makeCatalogRoot("review-c2-catalog-import-a", names: ["[架空工房] 月の庭 1.zip"])
        defer { try? FileManager.default.removeItem(at: root) }
        let imported = try makeCatalogRoot("review-c2-catalog-import-b", names: ["星の本.pdf"])
        defer { try? FileManager.default.removeItem(at: imported) }
        // 読み込みが書くのと同じ対象フォルダの持ち主(InMemoryLibrary.smartLibrary)を一覧に渡す。
        library.smartLibrary.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: library.smartLibrary,
                                          rulesStore: library.metadataRules, readingStates: library.readingStates)
        catalog.activate()
        defer { catalog.deactivate() }
        #expect(await eventuallyHere { catalog.hasLoaded && catalog.books.count == 1 })

        let file = QooLibraryExportFile(smartLibrary: ExportedSmartLibrary(shelves: [], folderPaths: [imported.path], pins: [:]))
        let summary = await library.apply(file, policies: .all(.merge))
        #expect(summary.smartLibraryImportedFolders == 1)

        #expect(await eventuallyHere { catalog.books.count == 2 })
    }

    @Test("スマートライブラリの組み直しが探す仕事の最中に重なっても、探す仕事は取り消されずに 1 回で済み、後の組み直しがその結果で並べる(C:U18:C3)")
    func overlappingCatalogRebuildsScanOnlyOnce() async throws {
        let library = try InMemoryLibrary(label: "review-c2-catalog-overlap")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = try makeCatalogRoot("review-c2-catalog-overlap", names: ["[架空工房] 月の庭 1.zip", "星の本.pdf"])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          readingStates: library.readingStates)
        defer {
            catalog.deactivate(persistsMetadata: true)
            catalog.deactivate(persistsMetadata: false)
        }

        // 最初の組み直しの探す仕事の I/O(この一覧の FileIO はそれだけ ―― 前回の一覧の保存先を渡していない)で止める。
        let gate = WaitGate(holding: [0])
        WaitGate.$current.withValue(gate) { catalog.activate(persistsMetadata: false) }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        // 止めている間に、待たずに始まる組み直しを頼む(記録の残るウインドウが加わった)。同じ口を差し込んで頼むので、後の組み直しが
        // 探し直せば、その I/O も口に記録される。
        WaitGate.$current.withValue(gate) { catalog.activate(persistsMetadata: true) }
        for _ in 0..<3 {
            // 待ち: 周回(後の組み直しの予約はメインで待たずに始まる。その後ろに並び、前の組み直しを取り消して待つところまで進める)
            await Task.yield()
        }
        gate.release()

        #expect(await eventuallyHere { catalog.hasLoaded && catalog.books.count == 2 })
        #expect(gate.arrivedKinds == [.fileIO], "探す仕事が取り消されて探し直した(または共有されなかった)")
    }

    // MARK: - 本の題名(C:U20:C4)

    @Test("本の題名は、規則が変わると控えを捨て、新しい規則でファイル名を読み直した題を返す(C:U20:C4)")
    func bookTitlesAreReparsedWhenTheRulesChange() async throws {
        let library = try InMemoryLibrary(label: "review-c2-titles-rules")
        defer { library.close() }
        let bookID = "/nonexistent/review-c2-titles/[架空工房] 月の庭 1.zip"
        let resolver = BookTitleResolver(metadataStore: library.metadata, rulesStore: library.metadataRules)
        let before = resolver.title(forBookID: bookID)
        // 控えに入ったことを確かめる(同じ規則なら同じ題)。
        #expect(resolver.title(forBookID: bookID) == before)

        // 既定のルールセットの型を「名前全体が題」だけにする(角括弧の著者を題から外さなくなる)。
        let catalog = library.metadataRules.rules.presetCatalog
        let entry = try #require(catalog.entries.first { $0.preset.name == catalog.defaultPreset })
        var titleOnly = entry.preset
        titleOnly.formats = [PresetCatalog.Format(text: "@title")]
        let errors = library.metadataRules.update { $0.setPreset(titleOnly, original: entry.original ?? entry.preset) }
        #expect(errors.isEmpty)
        let expected = MetadataRulesStore.reading(forBookID: bookID, rules: library.metadataRules.rules)
            .metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(expected != before, "規則の変化で題が変わる本になっていない(テストの前提)")

        #expect(resolver.title(forBookID: bookID) == expected, "規則が変わっても控えの古い題を返した")
    }

    // MARK: - 起動時の判定(C:U24:E5)

    @Test("アプリを閉じている間に Finder で改名した本は、次の起動の最初の判定が見つけて付け替えへ流し、読書位置とブックマークが新しい名前へ付いていく(C:U24:E5)")
    func theLaunchJudgementFollowsAMoveMadeWhileTheAppWasClosed() async throws {
        // 前の起動: 本を記録へ登録し(本を開いたときと同じ)、読書位置とブックマークを持たせて閉じる。
        let previous = try AppStoresHarness(label: "review-c2-launch-previous")
        defer { withExtendedLifetime(previous) {} }
        let old = previous.temporary.file("before.cbz")
        try Data("a".utf8).write(to: old)
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(old, makesBookmark: true) { return facts }
            return nil
        }
        let registered = try #require(facts)
        previous.stores.fileRecords.register(registered)
        previous.stores.modelContext.insert(BookReadingState(bookID: registered.path, lastPageIndex: 7))
        try previous.stores.modelContext.save()
        #expect(previous.stores.bookmarkStore.addBookmark(bookID: registered.path, pageIndex: 2, name: "p3"))
        previous.close()

        // アプリを閉じている間に改名した。
        let new = previous.temporary.file("after.cbz")
        try FileManager.default.moveItem(at: old, to: new)
        let newPath = FileIdentityChecks.canonicalPath(of: new) ?? new.path

        // 次の起動: 同じ保存先の上に AppStores を作り直し、起動時と同じく自動の判定を始める(最初の判定はここで走る)。
        let harness = try AppStoresHarness(label: "review-c2-launch-next") { $0.modelContext = previous.context }
        defer { harness.close() }
        let stores = harness.stores
        stores.fileRecords.startAutomaticJudgement(appCenter: NotificationCenter(), workspaceCenter: NotificationCenter())
        await stores.fileRecords.waitForJudgement()
        // 見つけた移動は知らせの箱(まとめる間隔の後に届く)を通って付け替えへ流れる。届いて付け替わるまで条件で待つ。
        #expect(await eventuallyHere {
            let states = (try? stores.modelContext.fetch(FetchDescriptor<BookReadingState>())) ?? []
            return states.map { MountTable.normalized($0.bookID) } == [newPath]
        })
        await stores.lastFileSystemChangeHandling?.value

        let states = try stores.modelContext.fetch(FetchDescriptor<BookReadingState>())
        #expect(states.first?.lastPageIndex == 7)
        #expect(await eventuallyHere { stores.bookmarkStore.bookmarks(forBookID: newPath).count == 1 })
        #expect(stores.bookmarkStore.bookmarks(forBookID: registered.path).isEmpty)
    }
}
