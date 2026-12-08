import Foundation
import Testing

@testable import qooViewer

/// 保存データの読み込みが待つ間に本が動いたとき、移った先の本へ書くこと(2026-12-08、保存データの読み書きの共通化の段 5g ―― 点検表
/// docs/plans/db-access-wait-checklist-2026-12-07.md の F7 のレイアウト・コレクション・メタデータの部分。D10 の K4・D9 の K4・K6。
/// 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7)を、**入口(`InMemoryLibrary.apply` = 読み込みのウインドウが呼ぶ
/// `LibraryImportExportService.apply`)から**確かめる。ブックマークの部分は `BookmarkEntryTests.importFollowsABookThatMovedDuringTheWait`。
///
/// 待ちの止め方はそのテストと同じ: 止めずに同じ読み込みを別のライブラリで 1 回流して待ちの数を数え、書く直前の待ちで止める(それより前で止めると、
/// 解いた後に本を探す時点で本がもう動いていて、直す前の形でも移った先へ書いてしまい、テストが何も確かめない)。
@MainActor
struct ImportRelocationEntryTests {
    /// `file` を `probe` で止めずに流し、到着した待ちの種類を返す(止める番号を決めるため)。
    private func arrivals(
        of file: QooLibraryExportFile, policies: LibraryImportExportService.ImportPolicies, on probe: InMemoryLibrary
    ) async -> [WaitGate.Kind] {
        let counter = WaitGate(holding: [])
        _ = await WaitGate.$current.withValue(counter) {
            await probe.apply(file, policies: policies)
        }
        return counter.arrivedKinds
    }

    /// `file` を `library` へ読み込み、`hold` 番目の待ちで止めている間に `during` を行ってから進める。
    private func applyHeld(
        _ file: QooLibraryExportFile, policies: LibraryImportExportService.ImportPolicies, on library: InMemoryLibrary,
        hold: Int, during: () throws -> Void
    ) async throws -> LibraryImportExportService.ImportSummary {
        let gate = WaitGate(holding: [hold])
        let task = Task {
            await WaitGate.$current.withValue(gate) {
                await library.apply(file, policies: policies)
            }
        }
        #expect(await eventuallyHere { gate.heldCount == 1 })
        try during()
        gate.release()
        return await task.value
    }

    /// 3 ページのフォルダの本を作り、記録に使う形のパスを返す。
    private func makeFolderBook(at url: URL) throws -> String {
        try FixtureFolder.make(at: url, pages: (1...3).map { FixtureFolder.Page(String(format: "p%02d.png", $0), number: UInt8($0)) })
        return MountTable.normalized(FileIdentityChecks.canonicalPath(of: url) ?? url.path)
    }

    /// フォルダの本を動かし、付け替えが済んだ知らせを出す(アプリの中の移動で `BookRecordRelocator` が出すものと同じ形)。
    private func move(_ from: URL, foundAs found: String, to destination: URL) throws -> String {
        try FileManager.default.moveItem(at: from, to: destination)
        let movedTo = MountTable.normalized(FileIdentityChecks.canonicalPath(of: destination) ?? destination.path)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: found), to: URL(filePath: movedTo))]))
        return movedTo
    }

    @Test("点検表 D10 の K4(F7 のレイアウトの部分): 本を読む待ちの間に本が動いたら、移った先で読み込み直して、移った先の本へレイアウトを書く")
    func layoutImportFollowsABookThatMovedDuringTheWait() async throws {
        let temporary = try TemporaryDirectory("import-relocation-layout")
        let library = try InMemoryLibrary(label: "import-relocation-layout")
        defer { library.close() }
        let before = temporary.file("book")
        let found = try makeFolderBook(at: before)
        let entry = ExportedBookLayoutEntry(
            bookID: found,
            layout: ExportedBookLayout(readingDirection: ReadingDirection.leftToRight.stableID,
                                       pages: ["\(found)/p02.png": ExportedPageState(state: PageLayoutState.excluded.rawValue)]))
        let file = QooLibraryExportFile(layouts: [entry])
        let policies = LibraryImportExportService.ImportPolicies(layouts: .merge)

        let probe = try InMemoryLibrary(label: "import-relocation-layout-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)
        #expect(!waits.isEmpty)
        #expect(probe.layouts.bookLayoutSettings(forBookID: found)?.readingDirectionOverride == .leftToRight, "対照: 動かなければ書く")

        var movedTo = ""
        let summary = try await applyHeld(file, policies: policies, on: library, hold: waits.count - 1) {
            movedTo = try move(before, foundAs: found, to: temporary.file("book-moved"))
        }

        #expect(library.layouts.bookLayoutSettings(forBookID: found) == nil, "待つ前のパスへ書いた")
        #expect(library.layouts.bookLayoutSettings(forBookID: movedTo)?.readingDirectionOverride == .leftToRight)
        // ページの鍵(フォルダの本は絶対パス)も移った先のもの。
        #expect(library.layouts.pageOverrides(forBookID: movedTo).map(\.pageKey) == ["\(movedTo)/p02.png"])
        #expect(summary.layoutsSkippedBookIDs.isEmpty)
        #expect(summary.layoutsImportedBooks == 1)
    }

    @Test("点検表 D10 の K4(F7 のコレクションの部分): 場所と材料を求める待ちの間に本が動いたら、移った先で材料を作り直して、移った先の本をコレクションへ入れる")
    func collectionImportFollowsABookThatMovedDuringTheWait() async throws {
        let temporary = try TemporaryDirectory("import-relocation-collection")
        let library = try InMemoryLibrary(label: "import-relocation-collection")
        defer { library.close() }
        let before = temporary.file("book")
        let found = try makeFolderBook(at: before)
        let file = QooLibraryExportFile(libraries: [ExportedLibrary(
            name: "グループ",
            collections: [ExportedCollection(
                name: "コレクション", createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: [ExportedCollectionBook(bookID: found, title: "book", addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001))]
            )]
        )])
        let policies = LibraryImportExportService.ImportPolicies(collections: .merge)

        let probe = try InMemoryLibrary(label: "import-relocation-collection-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)
        #expect(!waits.isEmpty)
        #expect(probe.collections.allRegisteredBookIDs().contains(found), "対照: 動かなければ入れる")

        var movedTo = ""
        let summary = try await applyHeld(file, policies: policies, on: library, hold: waits.count - 1) {
            movedTo = try move(before, foundAs: found, to: temporary.file("book-moved"))
        }

        let group = try #require(library.collections.libraries.first { $0.name == "グループ" })
        let collection = try #require(library.collections.collections(inLibraryID: group.id, sort: .nameAscending).first)
        let bookIDs = library.collections.items(inCollectionID: collection.id).map(\.bookID)
        #expect(!bookIDs.contains(found), "待つ前のパスの本を入れた")
        #expect(bookIDs == [movedTo])
        #expect(summary.collectionsSkippedBookIDs.isEmpty)
        #expect(summary.collectionsImportedBooks == 1)
    }

    @Test("点検表 D9 の K4(F7 のメタデータの部分): 場所を探す待ちの間に本が動いたら、移った先の本の ID でメタデータを書く")
    func metadataImportFollowsABookThatMovedDuringTheLocateWait() async throws {
        let library = try InMemoryLibrary(label: "import-relocation-metadata")
        defer { library.close() }
        // メタデータは本を読み込まずに読み込む(実ファイルが無い本も)。場所の照合(FileIO)の待ちの間に動いた知らせを出す。
        let old = "/架空/import-relocation-metadata/old.cbz"
        let new = "/架空/import-relocation-metadata/new.cbz"
        let file = QooLibraryExportFile(metadata: [
            ExportedBookMetadataEntry(bookID: old, author: "著者", title: "題名", series: "", seriesIndex: "")])
        let policies = LibraryImportExportService.ImportPolicies(metadata: .merge)

        let probe = try InMemoryLibrary(label: "import-relocation-metadata-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)
        let lastFileIO = try #require(waits.lastIndex(of: .fileIO))
        #expect(probe.metadata.isRegistered(bookID: old), "対照: 動かなければ書く")

        let summary = try await applyHeld(file, policies: policies, on: library, hold: lastFileIO) {
            BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))
        }

        #expect(!library.metadata.isRegistered(bookID: old), "待つ前のパスへ書いた")
        #expect(library.metadata.values(forBookID: new)?.title == "題名")
        #expect(summary.metadataImportedBooks == 1)
    }

    @Test("点検表 D9 の K4・K6: 書く区切りの間に本が動いた・利用者が行に手を入れたら、次の区切りは移った先へ書き、「足す」は手を入れた行を変えない")
    func metadataImportRechecksEachBatch() async throws {
        let library = try InMemoryLibrary(label: "import-relocation-metadata-batch")
        defer { library.close() }
        // 区切りは `BookMetadataStore.registrationBatchSize` 件。その 1 件後ろの 2 冊は 2 つ目の区切りで書かれる。
        let size = BookMetadataStore.registrationBatchSize
        let paths = (0...(size + 1)).map { "/架空/import-relocation-metadata-batch/\($0).cbz" }
        let movedFrom = paths[size]
        let movedTo = "/架空/import-relocation-metadata-batch/moved.cbz"
        let editedByUser = paths[size + 1]
        let file = QooLibraryExportFile(metadata: paths.map {
            ExportedBookMetadataEntry(bookID: $0, author: "著者", title: "読み込んだ題", series: "", seriesIndex: "")
        })
        let policies = LibraryImportExportService.ImportPolicies(metadata: .merge)

        let probe = try InMemoryLibrary(label: "import-relocation-metadata-batch-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)
        let betweenBatches = try #require(waits.firstIndex(of: .batchYield))
        #expect(probe.metadata.values(forBookID: editedByUser)?.title == "読み込んだ題", "対照: 手を入れなければ書く")

        let summary = try await applyHeld(file, policies: policies, on: library, hold: betweenBatches) {
            #expect(library.metadata.isRegistered(bookID: paths[0]), "前提: 1 つ目の区切りは書いてある")
            #expect(!library.metadata.isRegistered(bookID: movedFrom), "前提: 2 つ目の区切りはまだ")
            BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: movedFrom), to: URL(filePath: movedTo))]))
            library.metadata.upsertAll([.init(bookID: editedByUser, values: BookMetadataValues(title: "利用者の題"), state: .locked)])
        }

        #expect(!library.metadata.isRegistered(bookID: movedFrom), "区切りの間に動いた本を、待つ前のパスへ書いた")
        #expect(library.metadata.values(forBookID: movedTo)?.title == "読み込んだ題")
        #expect(library.metadata.values(forBookID: editedByUser)?.title == "利用者の題", "区切りの間に利用者が手を入れた行を「足す」が変えた")
        #expect(summary.metadataImportedBooks == paths.count - 1)
    }

    // MARK: - 同じパスの使い回し(段 5g のレビュー R5g-1)

    /// 待つ間に、P の本 B が Z へ動き、続いて読み込む本 A が P へ動く(知らせはこの順)。A の保存データは P へ書く(B のいる Z へ書かない)。
    private func reuseThePath(_ temporary: TemporaryDirectory, a: URL, foundA: String, p: URL, foundP: String) throws -> (p: String, z: String) {
        let z = try move(p, foundAs: foundP, to: temporary.file("z-book"))
        let movedA = try move(a, foundAs: foundA, to: p)
        return (movedA, z)
    }

    @Test("段 5g のレビュー R5g-1(点検表 D10 の K4): 待つ間に P の本が Z へ動き、続いて読み込む本が P へ動いたら、レイアウトは P へ書く(Z の本へ書かない)")
    func layoutImportDoesNotFollowTheReusedPathTwice() async throws {
        let temporary = try TemporaryDirectory("import-relocation-layout-reuse")
        let library = try InMemoryLibrary(label: "import-relocation-layout-reuse")
        defer { library.close() }
        let a = temporary.file("a-book")
        let foundA = try makeFolderBook(at: a)
        let p = temporary.file("p-book")
        let foundP = try makeFolderBook(at: p)
        let file = QooLibraryExportFile(layouts: [ExportedBookLayoutEntry(
            bookID: foundA, layout: ExportedBookLayout(readingDirection: ReadingDirection.leftToRight.stableID))])
        let policies = LibraryImportExportService.ImportPolicies(layouts: .merge)
        let probe = try InMemoryLibrary(label: "import-relocation-layout-reuse-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)

        var paths = (p: "", z: "")
        _ = try await applyHeld(file, policies: policies, on: library, hold: waits.count - 1) {
            paths = try reuseThePath(temporary, a: a, foundA: foundA, p: p, foundP: foundP)
        }

        #expect(library.layouts.bookLayoutSettings(forBookID: paths.p)?.readingDirectionOverride == .leftToRight)
        #expect(library.layouts.bookLayoutSettings(forBookID: paths.z) == nil, "P へ移った本のレイアウトを、Z へ動いた別の本へ書いた")
    }

    @Test("段 5g のレビュー R5g-1(点検表 D10 の K4): 待つ間に P の本が Z へ動き、続いて読み込む本が P へ動いたら、コレクションへは P の本を入れる")
    func collectionImportDoesNotFollowTheReusedPathTwice() async throws {
        let temporary = try TemporaryDirectory("import-relocation-collection-reuse")
        let library = try InMemoryLibrary(label: "import-relocation-collection-reuse")
        defer { library.close() }
        let a = temporary.file("a-book")
        let foundA = try makeFolderBook(at: a)
        let p = temporary.file("p-book")
        let foundP = try makeFolderBook(at: p)
        let file = QooLibraryExportFile(libraries: [ExportedLibrary(
            name: "グループ",
            collections: [ExportedCollection(
                name: "コレクション", createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: [ExportedCollectionBook(bookID: foundA, title: "a", addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001))]
            )]
        )])
        let policies = LibraryImportExportService.ImportPolicies(collections: .merge)
        let probe = try InMemoryLibrary(label: "import-relocation-collection-reuse-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)

        var paths = (p: "", z: "")
        _ = try await applyHeld(file, policies: policies, on: library, hold: waits.count - 1) {
            paths = try reuseThePath(temporary, a: a, foundA: foundA, p: p, foundP: foundP)
        }

        let group = try #require(library.collections.libraries.first { $0.name == "グループ" })
        let collection = try #require(library.collections.collections(inLibraryID: group.id, sort: .nameAscending).first)
        #expect(library.collections.items(inCollectionID: collection.id).map(\.bookID) == [paths.p], "Z へ動いた別の本を入れた")
    }

    @Test("段 5g のレビュー R5g-1(点検表 D9 の K4): 待つ間に P の本が Z へ動き、続いて読み込む本が P へ動いたら、メタデータは P へ書く")
    func metadataImportDoesNotFollowTheReusedPathTwice() async throws {
        let library = try InMemoryLibrary(label: "import-relocation-metadata-reuse")
        defer { library.close() }
        let a = "/架空/import-relocation-metadata-reuse/a.cbz"
        let p = "/架空/import-relocation-metadata-reuse/p.cbz"
        let z = "/架空/import-relocation-metadata-reuse/z.cbz"
        let file = QooLibraryExportFile(metadata: [
            ExportedBookMetadataEntry(bookID: a, author: "著者", title: "a の題", series: "", seriesIndex: "")])
        let policies = LibraryImportExportService.ImportPolicies(metadata: .merge)
        let probe = try InMemoryLibrary(label: "import-relocation-metadata-reuse-probe")
        defer { probe.close() }
        let waits = await arrivals(of: file, policies: policies, on: probe)
        let lastFileIO = try #require(waits.lastIndex(of: .fileIO))

        _ = try await applyHeld(file, policies: policies, on: library, hold: lastFileIO) {
            BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: p), to: URL(filePath: z))]))
            BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: a), to: URL(filePath: p))]))
        }

        #expect(library.metadata.values(forBookID: p)?.title == "a の題")
        #expect(!library.metadata.isRegistered(bookID: z), "P へ移った本のメタデータを、Z へ動いた別の本へ書いた")
    }

    // MARK: - 重さ(段 5g のレビュー R5g-2)

    @Test("段 5g のレビュー R5g-2: 何千冊のメタデータの読み込みは、付け替えの控えを 1 冊あたり 2 回だけ引き(照合と書く直前)、区切りごとに全件を引き直さない。取り込み済みの印は全冊に付く")
    func importingManyMetadataEntriesLooksUpEachBookTwice() async throws {
        let library = try InMemoryLibrary(label: "import-relocation-metadata-scale")
        defer { library.close() }
        // 区切り(`registrationBatchSize`)を何回もまたぐ数。
        let count = BookMetadataStore.registrationBatchSize * 4 + 7
        let paths = (0..<count).map { "/架空/import-relocation-metadata-scale/\($0).cbz" }
        let file = QooLibraryExportFile(metadata: paths.map {
            var entry = ExportedBookMetadataEntry(bookID: $0, author: "著者", title: "題", series: "", seriesIndex: "")
            entry.importedSourceMetadata = true
            return entry
        })
        let counter = BookRelocationLog.LookupCounter()
        let start = ContinuousClock.now
        let summary = await BookRelocationLog.$lookupCounter.withValue(counter) {
            await library.apply(file, policies: LibraryImportExportService.ImportPolicies(metadata: .merge))
        }
        let elapsed = ContinuousClock.now - start
        print("ImportRelocationScale metadata import: \(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) ms, \(counter.count) lookups for \(count)")

        #expect(summary.metadataImportedBooks == count)
        // 照合で 1 回・書く直前(区切りの `prepare`)で 1 回。区切りごとに印の全件を引き直すと、区切りの数 × 冊数が加わる(以前の形は約 6 倍)。
        #expect(counter.count <= count * 2, "区切りごとに全件の控えを引き直した")
        let marked = Set(library.metadata.allMetadata().filter { $0.didImportSourceMetadata }.map { $0.bookID })
        let unmarked = paths.filter { !marked.contains($0) }
        #expect(unmarked.isEmpty, "取り込み済みの印が付かない本がある")
    }

    @Test("段 5g のレビュー R5g-2((k) の規模のテスト): 何百冊のレイアウトの読み込みは、本を読み込み直す判定で控えを 1 冊あたり 2 回だけ引く(動いていない本は読み込み直さない)")
    func importingManyLayoutsLooksUpEachBookTwice() async throws {
        let temporary = try TemporaryDirectory("import-relocation-layout-scale")
        let library = try InMemoryLibrary(label: "import-relocation-layout-scale")
        defer { library.close() }
        let count = 300
        var entries: [ExportedBookLayoutEntry] = []
        for index in 0..<count {
            let folder = temporary.file(String(format: "book-%04d", index))
            try FixtureFolder.make(at: folder, pages: [.init("p01.png", number: 1)])
            let found = MountTable.normalized(FileIdentityChecks.canonicalPath(of: folder) ?? folder.path)
            entries.append(ExportedBookLayoutEntry(
                bookID: found, layout: ExportedBookLayout(readingDirection: ReadingDirection.leftToRight.stableID)))
        }
        let counter = BookRelocationLog.LookupCounter()
        let start = ContinuousClock.now
        let summary = await BookRelocationLog.$lookupCounter.withValue(counter) {
            await library.apply(QooLibraryExportFile(layouts: entries), policies: LibraryImportExportService.ImportPolicies(layouts: .merge))
        }
        let elapsed = ContinuousClock.now - start
        print("ImportRelocationScale layout import: \(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) ms, \(counter.count) lookups for \(count)")

        #expect(summary.layoutsImportedBooks == count)
        // 読み込み直す判定(1 回)と、返す前の確かめ(1 回)。
        #expect(counter.count <= count * 2, "本ごとに控えを引き直しすぎた")
    }
}
