import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// 保存データの取り込み(`LibraryImportExportService.apply`)を、**メモリ内の SwiftData** の上で通す。
///
/// ファイル形式そのもの(往復・版 2)は `LibraryJSONSchemaTests` が見ている。こちらが見るのは
/// **JSON を実際のライブラリへ流し込んだ結果** ―― 方針(overwrite / merge / ignore)ごとの
/// 増減、ブックマークの鍵 → 番号の変換、そして「同じ JSON にレイアウトとブックマークの両方が
/// 入っているとき、どちらを先に取り込むか」。最後のものは利用者報告のあった不具合で、
/// 順序が逆に戻ると**保存済みのブックマークが別のページを指す**(`apply` のコメント参照)。
///
/// ライブラリは `InMemoryLibrary`(テストが自前で作るコンテナ)。本は `ExportSource` で
/// 作業フォルダの中に作る ―― 取り込みは本を実際に読み直す(鍵 → 番号の変換に実効ページ順が
/// 要る)ので、実在するファイルが必要になる。
///
/// ページ名は `001.png` … の連番だけを使う。この経路の `EffectivePageOrder` は
/// 「並び順を Finder に揃える」設定(`UserDefaults`)を読むが、連番の名前なら
/// どちらの比較でも同じ並びになるため、走らせる人の設定に結果が左右されない。
@MainActor
struct LibraryImportTests {

    // MARK: - 素材

    /// この JSON 1 冊分のブックマーク。
    private func bookmarkEntry(
        _ source: ExportSource, _ pages: [(page: String, name: String)]
    ) -> ExportedBookmarkEntry {
        ExportedBookmarkEntry(
            bookID: source.book.id,
            bookmarks: pages.map { ExportedBookmark(page: $0.page, name: $0.name) }
        )
    }

    private func layoutEntry(
        _ source: ExportSource,
        readingDirection: String? = nil,
        forcedDisplayMode: String? = nil,
        pageOrder: [String]? = nil,
        pages: [String: PageLayoutState] = [:]
    ) -> ExportedBookLayoutEntry {
        ExportedBookLayoutEntry(
            bookID: source.book.id,
            layout: ExportedBookLayout(
                readingDirection: readingDirection,
                forcedDisplayMode: forcedDisplayMode,
                pageOrder: pageOrder,
                pages: pages.isEmpty ? nil : pages.mapValues { ExportedPageState(state: $0.rawValue) }
            )
        )
    }

    // MARK: - ブックマーク

    @Test("ブックマークは鍵で書かれ、取り込み時に実効ページ順の番号へ変換される")
    func bookmarksConvertKeysToIndices() async throws {
        let source = try await ExportSource.zip(pages: 5, label: "import-bm")
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                bookmarks: [bookmarkEntry(source, [(source.key(2), "二枚目"), (source.key(5), "最後")])]
            ),
            policies: .all(.merge)
        )

        #expect(summary.bookmarksImportedBooks == 1)
        #expect(summary.bookmarksImportedEntries == 2)
        let rows = library.bookmarkRows(forBookID: source.book.id)
        #expect(rows.map(\.pageIndex) == [1, 4])
        // 番号だけの行にはしない ―― 鍵を持っていれば、あとで並びが変わっても追従できる。
        #expect(rows.map(\.pageKey) == [source.key(2), source.key(5)])
        #expect(rows.map(\.name) == ["二枚目", "最後"])
    }

    @Test("書き出した後に名前を変えたフォルダの本も、ブックマークとページ単位の設定の鍵を新しいパスへ付け替えて取り込む(2026-09-22 の監査)")
    func keysOfARenamedFolderBookAreRelocated() async throws {
        let source = try await ExportSource.folder(pages: 3, label: "import-renamed")
        let library = try InMemoryLibrary()
        defer { library.close() }
        let identifier = try #require(FileNodeIdentifier.current(for: source.book.sourceURL))
        let renamed = source.temp.file("book-renamed")
        try FileManager.default.moveItem(at: source.book.sourceURL, to: renamed)
        // 取り込み先には、名前を変えた後のパスでこの本を知っている行がある(識別子で照合される)。
        var renamedBook = try await FixtureBook.load(renamed)
        // アプリが開いた本と同じく、行に添える事実(ブックマークを含む)を持たせる(事実を持たない本ではブックマークを作らない ――
        // 計画 fs-commonization の表 2 の 16)。
        renamedBook.sourceFacts = await BookSourceFacts.gather(renamed, makesBookmark: true)
        library.layouts.setForcedDisplayMode(for: renamedBook, .single)
        var bookmarks = bookmarkEntry(source, [(source.key(2), "二枚目")])
        bookmarks.inodeNumber = identifier.inodeNumber
        bookmarks.volumeDeviceNumber = identifier.volumeDeviceNumber
        bookmarks.volumeUUID = identifier.volumeUUID
        var layout = layoutEntry(source, pages: [source.key(3): .excluded])
        layout.inodeNumber = identifier.inodeNumber
        layout.volumeDeviceNumber = identifier.volumeDeviceNumber
        layout.volumeUUID = identifier.volumeUUID

        let summary = await library.apply(QooLibraryExportFile(bookmarks: [bookmarks], layouts: [layout]), policies: .all(.merge))

        #expect(summary.bookmarksImportedEntries == 1, "鍵が古いパスのままで、ブックマークが黙って落ちた")
        let newKey = try #require(PageKeyRelocation.relocated(source.key(2), fromBookID: source.book.id, toBookID: renamedBook.id))
        #expect(library.bookmarkRows(forBookID: renamedBook.id).map(\.pageKey) == [newKey])
        let excludedKey = try #require(PageKeyRelocation.relocated(source.key(3), fromBookID: source.book.id, toBookID: renamedBook.id))
        #expect(library.pageStates(forBookID: renamedBook.id) == [excludedKey: .excluded])
    }

    @Test("同じ JSON のレイアウトが先に効くので、除外があってもブックマークは同じページを指す")
    func layoutsAreImportedBeforeBookmarks() async throws {
        // 利用者報告の回帰テスト(apply のコメント参照)。3 ページ目を除外すると、
        // 4 枚目のページの番号は 3(0 始まり)へ繰り上がる。ブックマークを先に取り込むと
        // 除外前の並びで数えてしまい、番号 3 は 5 枚目を指してしまう。
        let source = try await ExportSource.zip(pages: 5, label: "import-order")
        let library = try InMemoryLibrary()
        defer { library.close() }

        await library.apply(
            QooLibraryExportFile(
                bookmarks: [bookmarkEntry(source, [(source.key(4), "四枚目")])],
                layouts: [layoutEntry(source, pages: [source.key(3): .excluded])]
            ),
            policies: .all(.merge)
        )

        let rows = library.bookmarkRows(forBookID: source.book.id)
        #expect(rows.map(\.pageIndex) == [2])
        #expect(rows.map(\.pageKey) == [source.key(4)])
    }

    @Test("並べ替えも同じ ―― 番号は取り込み後の並びで数える")
    func bookmarksFollowTheImportedPageOrder() async throws {
        let source = try await ExportSource.zip(pages: 4, label: "import-order-reverse")
        let library = try InMemoryLibrary()
        defer { library.close() }

        await library.apply(
            QooLibraryExportFile(
                bookmarks: [bookmarkEntry(source, [(source.key(1), "一枚目")])],
                layouts: [layoutEntry(source, pageOrder: source.pageKeys.reversed())]
            ),
            policies: .all(.merge)
        )

        // 逆順にしたので、1 枚目は最後(番号 3)。
        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.pageIndex) == [3])
    }

    @Test("手元のブックマークも、取り込んだレイアウトの並びへ番号を振り直す(2026-10-04 のレビューの R2-7)")
    func existingBookmarksAreRenumberedAfterALayoutImport() async throws {
        let source = try await ExportSource.zip(pages: 4, label: "import-order-renumber")
        let library = try InMemoryLibrary()
        defer { library.close() }
        library.bookmarks.addBookmark(bookID: source.book.id, pageIndex: 0, pageKey: source.key(1), name: "手元の印")

        await library.apply(
            QooLibraryExportFile(layouts: [layoutEntry(source, pageOrder: source.pageKeys.reversed())]),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite)
        )

        // 逆順にしたので、1 枚目は最後(番号 3)。以前は本を開くまで 0 のままだった。
        let rows = library.bookmarkRows(forBookID: source.book.id)
        #expect(rows.map(\.pageIndex) == [3])
        #expect(rows.map(\.name) == ["手元の印"])
    }

    @Test("本の中に無い鍵のブックマークは落ちる(本ごと落ちはしない)")
    func unknownKeysAreDropped() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-bm-unknown")
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                bookmarks: [bookmarkEntry(source, [("999.png", "無いページ"), (source.key(1), "一枚目")])]
            ),
            policies: .all(.merge)
        )

        #expect(summary.bookmarksImportedEntries == 1)
        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.pageKey) == [source.key(1)])
    }

    @Test("ファイルが見つからない本のブックマークは飛ばし、残りは取り込む")
    func missingBooksAreReportedAndSkipped() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-bm-missing")
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                bookmarks: [
                    ExportedBookmarkEntry(
                        bookID: "/nowhere/missing.cbz", bookmarks: [ExportedBookmark(page: "001.png", name: "x")]
                    ),
                    bookmarkEntry(source, [(source.key(1), "一枚目")])
                ]
            ),
            policies: .all(.merge)
        )

        #expect(summary.bookmarksSkippedBookIDs == ["/nowhere/missing.cbz"])
        #expect(summary.bookmarksImportedBooks == 1)
        #expect(library.bookmarkRows(forBookID: source.book.id).count == 1)
    }

    @Test("merge は同じページの既存ブックマークを残し、overwrite は入れ替える")
    func bookmarkPolicies() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-bm-policy")
        let library = try InMemoryLibrary()
        defer { library.close() }
        library.bookmarks.addBookmark(
            bookID: source.book.id, pageIndex: 0, pageKey: source.key(1), name: "自分で付けた名前"
        )
        let file = QooLibraryExportFile(bookmarks: [bookmarkEntry(source, [(source.key(1), "JSON の名前")])])

        await library.apply(file, policies: .all(.merge))
        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.name) == ["自分で付けた名前"])

        await library.apply(file, policies: LibraryImportExportService.ImportPolicies(bookmarks: .overwrite))
        #expect(library.bookmarkRows(forBookID: source.book.id).map(\.name) == ["JSON の名前"])
    }

    // MARK: - レイアウト設定

    @Test("レイアウトは読み方向・見開き・ページ順・ページ単位設定をまとめて取り込む")
    func layoutsImportEverything() async throws {
        let source = try await ExportSource.zip(pages: 4, label: "import-layout")
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                layouts: [layoutEntry(
                    source,
                    readingDirection: ReadingDirection.leftToRight.stableID,
                    forcedDisplayMode: DisplayMode.spread.stableID,
                    pageOrder: source.pageKeys.reversed(),
                    pages: [source.key(2): .excluded, source.key(3): .spreadLeft]
                )]
            ),
            policies: .all(.merge)
        )

        #expect(summary.layoutsImportedBooks == 1)
        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        #expect(settings.readingDirectionOverride == .leftToRight)
        #expect(settings.forcedDisplayMode == .spread)
        #expect(settings.pageOrderOverride == source.pageKeys.reversed())
        #expect(library.pageStates(forBookID: source.book.id) == [
            source.key(2): .excluded, source.key(3): .spreadLeft
        ])
    }

    @Test("merge は、本全体の設定が既にあるならその 3 つを丸ごと守る")
    func mergeKeepsExistingBookLevelSettings() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-layout-merge")
        let library = try InMemoryLibrary()
        defer { library.close() }
        library.layouts.setReadingDirectionOverride(for: source.book, .rightToLeft)

        await library.apply(
            QooLibraryExportFile(
                layouts: [layoutEntry(
                    source,
                    readingDirection: ReadingDirection.leftToRight.stableID,
                    forcedDisplayMode: DisplayMode.spread.stableID,
                    pages: [source.key(1): .excluded]
                )]
            ),
            policies: .all(.merge)
        )

        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        // 本全体設定は 1 つの単位。読み方向が既にある以上、見開きだけ埋めることはしない。
        #expect(settings.readingDirectionOverride == .rightToLeft)
        #expect(settings.forcedDisplayMode == nil)
        // ページ単位設定は別勘定で、まだ無い鍵は入る。
        #expect(library.pageStates(forBookID: source.book.id) == [source.key(1): .excluded])
    }

    @Test("merge は既にあるページ単位設定を上書きしない")
    func mergeKeepsExistingPageStates() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-layout-pages")
        let library = try InMemoryLibrary()
        defer { library.close() }
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.key(1), state: .spreadRight)

        await library.apply(
            QooLibraryExportFile(
                layouts: [layoutEntry(source, pages: [source.key(1): .excluded, source.key(2): .excluded])]
            ),
            policies: .all(.merge)
        )

        #expect(library.pageStates(forBookID: source.book.id) == [
            source.key(1): .spreadRight, source.key(2): .excluded
        ])
    }

    @Test("overwrite はこの本のレイアウトを捨ててから入れ直す")
    func overwriteReplacesLayoutData() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-layout-overwrite")
        let library = try InMemoryLibrary()
        defer { library.close() }
        library.layouts.setReadingDirectionOverride(for: source.book, .rightToLeft)
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.key(1), state: .spreadRight)

        await library.apply(
            QooLibraryExportFile(
                layouts: [layoutEntry(
                    source, forcedDisplayMode: DisplayMode.single.stableID, pages: [source.key(2): .excluded]
                )]
            ),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite)
        )

        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        #expect(settings.readingDirectionOverride == nil)
        #expect(settings.forcedDisplayMode == .single)
        #expect(library.pageStates(forBookID: source.book.id) == [source.key(2): .excluded])
    }

    // MARK: - 書誌メタデータ

    @Test("メタデータは実ファイルが無くても取り込める")
    func metadataDoesNotNeedTheFile() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let entry = ExportedBookMetadataEntry(
            bookID: "/nowhere/missing.cbz", author: "著者", title: "題名", series: "シリーズ", seriesIndex: "3"
        )

        let summary = await library.apply(
            QooLibraryExportFile(metadata: [entry]), policies: .all(.merge)
        )

        #expect(summary.metadataImportedBooks == 1)
        let stored = try #require(library.metadata.metadata(forBookID: "/nowhere/missing.cbz"))
        #expect(stored.author == "著者")
        #expect(stored.seriesIndex == "3")
    }

    @Test("メタデータの merge は既存の登録を触らず、overwrite は置き換える")
    func metadataPolicies() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let bookID = "/nowhere/missing.cbz"
        let first = ExportedBookMetadataEntry(
            bookID: bookID, author: "最初の著者", title: "題名", series: "", seriesIndex: ""
        )
        let second = ExportedBookMetadataEntry(
            bookID: bookID, author: "あとの著者", title: "題名", series: "", seriesIndex: ""
        )
        await library.apply(QooLibraryExportFile(metadata: [first]), policies: .all(.merge))

        await library.apply(QooLibraryExportFile(metadata: [second]), policies: .all(.merge))
        #expect(library.metadata.metadata(forBookID: bookID)?.author == "最初の著者")

        await library.apply(
            QooLibraryExportFile(metadata: [second]),
            policies: LibraryImportExportService.ImportPolicies(metadata: .overwrite)
        )
        #expect(library.metadata.metadata(forBookID: bookID)?.author == "あとの著者")
    }

    @Test("ロックと直した欄は書き出して取り込むと戻り、merge はロックしていない行を置き換える(2026-09-22)")
    func metadataLockRoundTrips() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let edits = Confirmation.fields(ConfirmedFields([.title: ["直した題"]]))
        library.metadata.upsertAll([
            .init(bookID: "/nowhere/unlocked.cbz", values: BookMetadataValues(title: "直した題"),
                  state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "doujinshi")),
            .init(bookID: "/nowhere/locked.cbz", values: BookMetadataValues(title: "ロックした題"), state: .locked),
        ])
        library.metadata.markSourceMetadataImported(["/nowhere/unlocked.cbz"])
        let exported = library.metadata.allMetadata().map { ExportedBookMetadataEntry($0, identifier: nil) }
        let data = try JSONEncoder().encode(QooLibraryExportFile(metadata: exported))
        let file = try JSONDecoder().decode(QooLibraryExportFile.self, from: data)

        let other = try InMemoryLibrary()
        defer { other.close() }
        // 取り込む前に、ファイル名の読みで(ロックせずに)登録されていた行は merge でも置き換わる。
        other.metadata.registerParsedForTesting(bookID: "/nowhere/unlocked.cbz", rules: other.metadataRules.rules)
        await other.apply(file, policies: .all(.merge))
        let unlocked = try #require(other.metadata.record(forBookID: "/nowhere/unlocked.cbz"))
        #expect(!unlocked.isLocked)
        #expect(unlocked.edits == edits)
        #expect(unlocked.ruleSet == "doujinshi")
        #expect(unlocked.values.title == "直した題")
        // ファイルの書誌を取り込み済みの印も戻る(次に開いたとき取り込み直さない)。
        #expect(other.metadata.metadata(forBookID: "/nowhere/unlocked.cbz")?.didImportSourceMetadata == true)
        #expect(other.metadata.metadata(forBookID: "/nowhere/locked.cbz")?.didImportSourceMetadata == false)
        #expect(other.metadata.record(forBookID: "/nowhere/locked.cbz")?.isLocked == true)

        // 以前の書き出し(ロックの印が無い)の行は、ロックした行として入る。
        let legacy = ExportedBookMetadataEntry(bookID: "/nowhere/legacy.cbz", author: "", title: "以前の題",
                                               series: "", seriesIndex: "")
        await other.apply(QooLibraryExportFile(metadata: [legacy]), policies: .all(.merge))
        #expect(other.metadata.record(forBookID: "/nowhere/legacy.cbz")?.isLocked == true)
    }

    @Test("merge は、ロックしていなくても直した欄のある行を変えない(読みだけの行だけを置き換える。2026-09-22 の監査)")
    func mergeKeepsAnUnlockedEditedRow() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let bookID = "/nowhere/edited.cbz"
        let edits = Confirmation.fields(ConfirmedFields([.title: ["直した題"]]))
        library.metadata.upsertAll([
            .init(bookID: bookID, values: BookMetadataValues(title: "直した題"),
                  state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "doujinshi")),
        ])
        let incoming = ExportedBookMetadataEntry(bookID: bookID, author: "", title: "古い題", series: "", seriesIndex: "")

        await library.apply(QooLibraryExportFile(metadata: [incoming]), policies: .all(.merge))

        let record = try #require(library.metadata.record(forBookID: bookID))
        #expect(record.values.title == "直した題")
        #expect(record.edits == edits)
        #expect(record.ruleSet == "doujinshi")
    }

    @Test("以前の形のフォーマット定義は、ファイル名フォーマットだけが利用者のルールセットとして入る")
    func legacyMetadataFormatsBecomeARuleSet() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                metadataFormats: ExportedMetadataFormats(
                    filenameFormats: ["(@author) @title"],
                    volumeNumberPatterns: ["第(\\d+)巻"],
                    seriesSeparatorPatterns: [" 上巻"],
                    exclusionPatterns: ["\\(同人\\)"]
                )
            ),
            policies: LibraryImportExportService.ImportPolicies(metadataRules: .overwrite)
        )

        #expect(summary.didImportMetadataRules)
        let entry = try #require(library.metadataRules.rules.presetCatalog.entries
            .first { $0.id == MetadataRulesStore.legacyPresetName })
        #expect(entry.preset.formats.map(\.text) == ["(@author) @title"])
    }

    @Test("規則(qooMeta の差分)は書き出して読み込むと、そのまま入れ替わる")
    func metadataRulesRoundTrip() async throws {
        let origin = try InMemoryLibrary(label: "rules-origin")
        let destination = try InMemoryLibrary(label: "rules-destination")
        defer { origin.close(); destination.close() }
        // 規則を変えるのは設定ファイルを読み終えてから(読む前の変更はストアが断る ―― 2026-12-18 のレビュー)。
        await origin.metadataRules.waitUntilLoaded()
        let errors = origin.metadataRules.update { $0.setPolicy("ownSeries", for: "compilations") }
        #expect(errors.isEmpty)

        let (file, _) = await origin.buildExportFile(.everything)
        #expect(file.metadataRules != nil)
        let summary = await destination.apply(file, policies: .all(.overwrite))

        #expect(summary.didImportMetadataRules)
        #expect(destination.metadataRules.rules.contentHash == origin.metadataRules.rules.contentHash)
    }

    @Test("qooMeta の欄(著者の並び・ジャンルなど)は保存データの JSON を往復する")
    func qooMetaFieldsRoundTrip() async throws {
        let origin = try InMemoryLibrary(label: "fields-origin")
        let destination = try InMemoryLibrary(label: "fields-destination")
        defer { origin.close(); destination.close() }
        let values = BookMetadataValues(title: "題名", authors: ["著者1", "著者2"], genre: "ジャンル", event: "催し",
                                        source: "原作", info: "付記", series: "題名", volume: "2", volumeSort: 2)
        origin.metadata.upsert(bookID: "/nowhere/fields.cbz", values: values)

        let (file, _) = await origin.buildExportFile(.everything)
        let entry = try #require(file.metadata?.first)
        #expect(entry.author == "著者1")
        #expect(entry.authors == ["著者1", "著者2"])
        await destination.apply(file, policies: .all(.merge))

        #expect(destination.metadata.metadata(forBookID: "/nowhere/fields.cbz")?.values == values)
    }

    @Test("題と著者 1 人だけの今の版の行は、往復しても今の版のまま(以前の版の欄と尋ね直さない。2026-09-22 の監査)")
    func fieldsVersionSurvivesTheRoundTrip() async throws {
        let origin = try InMemoryLibrary(label: "version-origin")
        let destination = try InMemoryLibrary(label: "version-destination")
        defer { origin.close(); destination.close() }
        origin.metadata.upsert(bookID: "/nowhere/current.cbz", values: BookMetadataValues(title: "題名", authors: ["著者"]))
        origin.metadata.upsert(bookID: "/nowhere/old.cbz", values: BookMetadataValues(title: "古い", authors: ["著者"]),
                               fieldsVersion: 0)

        let (file, _) = await origin.buildExportFile(.everything)
        await destination.apply(file, policies: .all(.merge))

        #expect(destination.metadata.metadata(forBookID: "/nowhere/current.cbz")?.fieldsVersion
            == BookMetadataRow.currentFieldsVersion)
        #expect(destination.metadata.metadata(forBookID: "/nowhere/old.cbz")?.fieldsVersion == 0)
        #expect(destination.metadata.outdatedFieldBookIDs == ["/nowhere/old.cbz"])
    }

    @Test("版の無い以前のファイルの行は、qooMeta の欄があるかで版を推す")
    func fieldsVersionIsGuessedForOlderFiles() {
        func entry(authors: [String]?) -> ExportedBookMetadataEntry {
            ExportedBookMetadataEntry(bookID: "/nowhere/a.cbz", author: "著者", title: "題名", series: "", seriesIndex: "",
                                      authors: authors)
        }
        #expect(entry(authors: nil).importedFieldsVersion == 0)
        #expect(entry(authors: ["著者", "二人目"]).importedFieldsVersion == BookMetadataRow.currentFieldsVersion)
    }

    @Test("情報の 2 つ目からの値は、書き出して読み込んでも残る(2026-10-01、qooMeta 0.3.0)")
    func extraMetadataValuesRoundTrip() async throws {
        let origin = try InMemoryLibrary(label: "origin-extra")
        defer { origin.close() }
        let destination = try InMemoryLibrary(label: "destination-extra")
        defer { destination.close() }
        var values = BookMetadataValues(title: "題名", authors: ["著者1", "著者2"], series: "題名", volume: "1")
        values.setAllValues("info", to: ["付記1", "付記2"])
        origin.metadata.upsert(bookID: "/nowhere/extra.cbz", values: values)
        origin.metadata.upsert(bookID: "/nowhere/plain.cbz", values: BookMetadataValues(title: "題名だけ"))

        let entries = try [
            ExportedBookMetadataEntry(#require(origin.metadata.metadata(forBookID: "/nowhere/extra.cbz")), identifier: nil),
            ExportedBookMetadataEntry(#require(origin.metadata.metadata(forBookID: "/nowhere/plain.cbz")), identifier: nil),
        ]
        // 1 つずつしか持たない本の行は、前の版と同じ形のまま(新しい鍵を書かない)。
        #expect(!encoded(entries[1]).contains("moreValues"))
        let decoded = try JSONDecoder().decode([ExportedBookMetadataEntry].self, from: JSONEncoder().encode(entries))
        await destination.apply(QooLibraryExportFile(metadata: decoded), policies: .all(.merge))
        #expect(destination.metadata.metadata(forBookID: "/nowhere/extra.cbz")?.values == values)
        #expect(destination.metadata.metadata(forBookID: "/nowhere/plain.cbz")?.values == BookMetadataValues(title: "題名だけ"))
    }

    // MARK: - ignore

    @Test("ignore の指定があるカテゴリは、キーがあっても何も変えない")
    func ignoreChangesNothing() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-ignore")
        let library = try InMemoryLibrary()
        defer { library.close() }

        let summary = await library.apply(
            QooLibraryExportFile(
                bookmarks: [bookmarkEntry(source, [(source.key(1), "一枚目")])],
                layouts: [layoutEntry(source, readingDirection: ReadingDirection.leftToRight.stableID)],
                metadata: [ExportedBookMetadataEntry(
                    bookID: source.book.id, author: "著者", title: "題名", series: "", seriesIndex: ""
                )]
            ),
            policies: .all(.ignore)
        )

        #expect(summary.bookmarksImportedEntries == 0)
        #expect(summary.layoutsImportedBooks == 0)
        #expect(summary.metadataImportedBooks == 0)
        #expect(library.bookmarkRows(forBookID: source.book.id).isEmpty)
        #expect(library.layouts.bookLayoutSettings(forBookID: source.book.id) == nil)
        #expect(library.metadata.metadata(forBookID: source.book.id) == nil)
    }

    // MARK: - 書き出し → 取り込みの往復

    /// 比べるために JSON の一部分を文字列にする(キーの並びを固定する)。
    private func encoded<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "<encode failed>"
    }

    @Test("別のライブラリへ移しても、書き出した内容がそのまま復元される")
    func aLibraryRoundTripsThroughTheFile() async throws {
        let source = try await ExportSource.zip(pages: 5, label: "roundtrip")
        let origin = try InMemoryLibrary(label: "origin")
        defer { origin.close() }
        let destination = try InMemoryLibrary(label: "destination")
        defer { destination.close() }

        // 移す側のライブラリを、3 カテゴリすべてが埋まった状態にする。
        origin.layouts.setReadingDirectionOverride(for: source.book, .leftToRight)
        origin.layouts.setPageLayoutState(for: source.book, pageKey: source.key(3), state: .excluded)
        origin.bookmarks.addBookmark(
            bookID: source.book.id, pageIndex: 3, pageKey: source.key(5), name: "最後"
        )
        _ = origin.metadata.upsert(
            bookID: source.book.id, author: "著者", title: "題名", series: "シリーズ", seriesIndex: "1",
            anchors: .probe(source.book.sourceURL)
        )

        let (file, result) = await origin.buildExportFile(.everything)
        #expect(result.allSkippedFilePaths.isEmpty)
        await destination.apply(file, policies: .all(.merge))

        #expect(destination.bookmarkRows(forBookID: source.book.id).map(\.pageKey) == [source.key(5)])
        // 除外を挟んだ実効ページ順で数え直されるので、番号も移す前と同じ。
        #expect(destination.bookmarkRows(forBookID: source.book.id).map(\.pageIndex) == [3])
        #expect(destination.pageStates(forBookID: source.book.id) == [source.key(3): .excluded])
        #expect(
            destination.layouts.bookLayoutSettings(forBookID: source.book.id)?.readingDirectionOverride
                == .leftToRight
        )
        #expect(destination.metadata.metadata(forBookID: source.book.id)?.series == "シリーズ")

        // 移した先から書き出し直すと、同じファイルになる。
        let (again, _) = await destination.buildExportFile(.everything)
        #expect(encoded(again.bookmarks) == encoded(file.bookmarks))
        #expect(encoded(again.layouts) == encoded(file.layouts))
        #expect(encoded(again.metadata) == encoded(file.metadata))
        #expect(again.metadataRules == file.metadataRules)
    }

    // MARK: - コレクション

    /// ライブラリ 1 つ・コレクション 1 つ・本 1 冊だけの JSON。
    private func collectionsFile(
        _ sources: [ExportSource], library: String, collection: String
    ) -> QooLibraryExportFile {
        QooLibraryExportFile(libraries: [ExportedLibrary(
            name: library,
            collections: [ExportedCollection(
                name: collection, createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: sources.map {
                    ExportedCollectionBook(
                        bookID: $0.book.id, title: $0.book.title,
                        addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001)
                    )
                }
            )]
        )])
    }

    @Test("コレクションはライブラリ・コレクション・本の3段そのまま取り込まれる")
    func collectionsAreImportedWholesale() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection")
        let library = try InMemoryLibrary(label: "import-collection")
        defer { library.close() }

        let summary = await library.apply(
            collectionsFile([source], library: "Manga", collection: "シリーズ"),
            policies: .all(.merge)
        )

        #expect(summary.collectionsImportedLibraries == 1)
        #expect(summary.collectionsImportedCollections == 1)
        #expect(summary.collectionsImportedBooks == 1)
        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        let collection = try #require(
            library.collections.collections(in: target, sort: .nameAscending).first
        )
        #expect(collection.name == "シリーズ")
        #expect(library.collections.items(in: collection).map(\.bookID) == [source.book.id])
        // カバーはまだ抽出していない(ウェルカム画面の refill が拾う)。
        #expect(library.collections.items(in: collection).first?.coverState == .pending)
    }

    @Test("同期の印は新しく作ったコレクションにだけ入り、既にあるコレクションへ混ぜるときは足すだけのまま")
    func theSyncChoiceIsImportedOnlyIntoNewCollections() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-sync")
        let temporary = try TemporaryDirectory("import-collection-sync")
        let folder = try temporary.directory("shelf")
        var file = collectionsFile([source], library: "Manga", collection: "シリーズ")
        file.libraries?[0].collections[0].autoFolderPath = folder.path
        file.libraries?[0].collections[0].autoFolderSyncs = true

        // 新しく作るコレクションには、フォルダと一緒に同期の印も入る。
        let fresh = try InMemoryLibrary(label: "import-collection-sync-new")
        defer { fresh.close() }
        await fresh.apply(file, policies: .all(.merge))
        let created = try #require(fresh.collections.libraries.first { $0.name == "Manga" }.flatMap { fresh.collections.collections(in: $0).first })
        #expect(created.autoFolderPath == folder.path)
        #expect(created.isSynced)

        // 既にある同じ名前のコレクション(フォルダ未設定)へ混ぜるときは、フォルダだけ入り、同期にはしない
        // (手元で集めた本が、読み込んだだけで外れないように)。
        let existing = try InMemoryLibrary(label: "import-collection-sync-existing")
        defer { existing.close() }
        var plain = file
        plain.libraries?[0].collections[0].autoFolderPath = nil
        plain.libraries?[0].collections[0].autoFolderSyncs = nil
        await existing.apply(plain, policies: .all(.merge))
        await existing.apply(file, policies: .all(.merge))
        let merged = try #require(existing.collections.libraries.first { $0.name == "Manga" }.flatMap { existing.collections.collections(in: $0).first })
        #expect(merged.autoFolderPath == folder.path)
        #expect(!merged.isSynced)

        // 既にあるコレクションがフォルダと同期していれば、読み込みでも本を足さない(数にも入れない)。
        existing.collections.setAutoFolderSyncs(true, for: merged)
        existing.collections.remove(existing.collections.items(in: merged))
        let summary = await existing.apply(file, policies: .all(.merge))
        #expect(existing.collections.items(in: merged).isEmpty)
        #expect(summary.collectionsImportedBooks == 0)

        // 本が 1 冊も無い(空のフォルダと同期していた)コレクションも、同期の設定ごと作られる。足すだけのコレクションは、
        // 今までどおり本が無ければ作られない。
        var emptyFile = file
        emptyFile.libraries?[0].collections[0].books = []
        let restored = try InMemoryLibrary(label: "import-collection-sync-empty")
        defer { restored.close() }
        await restored.apply(emptyFile, policies: .all(.merge))
        let empty = try #require(restored.collections.libraries.first { $0.name == "Manga" }.flatMap { restored.collections.collections(in: $0).first })
        #expect(restored.collections.items(in: empty).isEmpty)
        #expect(empty.isSynced)
        emptyFile.libraries?[0].collections[0].autoFolderSyncs = nil
        let addOnly = try InMemoryLibrary(label: "import-collection-add-only-empty")
        defer { addOnly.close() }
        await addOnly.apply(emptyFile, policies: .all(.merge))
        #expect(addOnly.collections.libraries.first { $0.name == "Manga" }.map { addOnly.collections.collections(in: $0).isEmpty } != false)
    }

    @Test("以前の既定名(「ライブラリ」)で書き出された既定のグループは、手元の既定のグループへ合流する")
    func anOldDefaultGroupMergesIntoTheDefaultGroup() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-legacy-default")
        let library = try InMemoryLibrary(label: "import-legacy-default")
        defer { library.close() }

        await library.apply(collectionsFile([source], library: "ライブラリ", collection: "シリーズ"), policies: .all(.merge))
        #expect(library.collections.libraries.count == 1)
        #expect(library.collections.libraries.first?.usesDefaultName == true)
        #expect(library.collections.libraries.first.map { library.collections.collections(in: $0).count } == 1)

        // 「既定のグループではない」と書いてある「ライブラリ」(利用者が付けた名前)は、既定のグループへ混ぜずに別のグループとして作る。
        var named = collectionsFile([source], library: "ライブラリ", collection: "別の棚")
        named.libraries?[0].usesDefaultName = false
        await library.apply(named, policies: .all(.merge))
        #expect(library.collections.libraries.count == 2)
        let made = try #require(library.collections.libraries.first { !$0.usesDefaultName })
        #expect(made.name == "ライブラリ")
        // 「既定のグループ」と書いてあれば、名前が何語でも手元の既定のグループへ入る。
        var flagged = collectionsFile([source], library: "Whatever", collection: "三つ目")
        flagged.libraries?[0].usesDefaultName = true
        await library.apply(flagged, policies: .all(.merge))
        #expect(library.collections.libraries.count == 2)
        #expect(library.collections.libraries.first { $0.usesDefaultName }.map { library.collections.collections(in: $0).count } == 2)
        // 既定のグループが塞いでいる名前(今の既定名)を利用者が付けていたグループは、作れないので、塞いでいるグループへ入る
        // (読み飛ばして、そのグループのコレクションを落とさない)。
        var occupied = collectionsFile([source], library: "Collection Group", collection: "四つ目")
        occupied.libraries?[0].usesDefaultName = false
        await library.apply(occupied, policies: .all(.merge))
        #expect(library.collections.libraries.count == 2)
        #expect(library.collections.libraries.first { $0.usesDefaultName }.map { library.collections.collections(in: $0).count } == 3)
    }

    @Test("同じファイルを 2 回 merge しても、ライブラリもコレクションも本も増えない")
    func mergingCollectionsTwiceDoesNotDuplicate() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-twice")
        let library = try InMemoryLibrary(label: "import-collection-twice")
        defer { library.close() }
        let file = collectionsFile([source], library: "Manga", collection: "シリーズ")

        await library.apply(file, policies: .all(.merge))
        let second = await library.apply(file, policies: .all(.merge))

        #expect(second.collectionsImportedLibraries == 0)
        #expect(second.collectionsImportedCollections == 0)
        #expect(second.collectionsImportedBooks == 0)
        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        #expect(library.collections.collections(in: target, sort: .nameAscending).count == 1)
        #expect(library.collections.membershipCount(forBookID: source.book.id) == 1)
    }

    @Test("overwrite は既存のコレクションを消してから入れ直し、空のライブラリを残さない")
    func overwriteReplacesEveryCollection() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-overwrite")
        let library = try InMemoryLibrary(label: "import-collection-overwrite")
        defer { library.close() }

        await library.apply(
            collectionsFile([source], library: "Old", collection: "古い棚"), policies: .all(.merge)
        )
        await library.apply(
            collectionsFile([source], library: "New", collection: "新しい棚"),
            policies: LibraryImportExportService.ImportPolicies(collections: .overwrite)
        )

        #expect(library.collections.libraries.map(\.name) == ["New"])
        let target = try #require(library.collections.libraries.first)
        #expect(library.collections.collections(in: target, sort: .nameAscending).map(\.name)
            == ["新しい棚"])
    }

    @Test("ignore はコレクションに一切触らない")
    func ignoreLeavesCollectionsAlone() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-ignore")
        let library = try InMemoryLibrary(label: "import-collection-ignore")
        defer { library.close() }

        let summary = await library.apply(
            collectionsFile([source], library: "Manga", collection: "シリーズ"),
            policies: .all(.ignore)
        )

        #expect(summary.collectionsImportedCollections == 0)
        #expect(library.collections.allRegisteredBookIDs().isEmpty)
    }

    @Test("実体の見つからない本は飛ばす。1冊も残らなければコレクションを作らない")
    func booksWithoutFilesAreSkipped() async throws {
        let library = try InMemoryLibrary(label: "import-collection-missing")
        defer { library.close() }
        var file = QooLibraryExportFile(libraries: [ExportedLibrary(
            name: "Manga",
            collections: [ExportedCollection(
                name: "シリーズ", createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
                books: [ExportedCollectionBook(
                    bookID: "/nowhere/missing.cbz", title: "無い本",
                    addedAt: Date(timeIntervalSinceReferenceDate: 700_000_001)
                )]
            )]
        )])
        file.formatVersion = 4

        let summary = await library.apply(file, policies: .all(.merge))

        #expect(summary.collectionsSkippedBookIDs == ["/nowhere/missing.cbz"])
        #expect(summary.collectionsImportedCollections == 0)
        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        #expect(library.collections.collections(in: target, sort: .nameAscending).isEmpty)
    }

    @Test("書き出して取り込み直すと、同じライブラリ・コレクション・本になる")
    func collectionsRoundTripThroughTheFile() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-roundtrip")
        let origin = try InMemoryLibrary(label: "import-collection-roundtrip-origin")
        defer { origin.close() }
        let target = try #require(origin.collections.libraries.first)
        origin.collections.rename(target, to: "Manga")
        origin.collections.setCoverAppearance(target, aspectRatio: .square, anchor: .end, fit: .pad)
        let pending = try #require(CollectionStore.makePendingItem(for: source.book.sourceURL))
        let created = try #require(
            origin.collections.createCollection(name: "シリーズ", in: target, items: [pending])
        )
        // 自動登録フォルダは**パスだけ**を運ぶ(ExportedCollection.autoFolderPath 参照)。
        // 実在するフォルダでないと取り込み側が設定しないので、本の入っている場所を指す。
        let autoFolder = source.book.sourceURL.deletingLastPathComponent()
        origin.collections.setAutoFolder(await CollectionStore.AutoFolder.canonical(autoFolder), for: created)

        let (file, _) = await origin.buildExportFile(.everything)
        let destination = try InMemoryLibrary(label: "import-collection-roundtrip-dest")
        defer { destination.close() }
        await destination.apply(file, policies: .all(.merge))

        let copied = try #require(destination.collections.libraries.first { $0.name == "Manga" })
        let collection = try #require(
            destination.collections.collections(in: copied, sort: .nameAscending).first
        )
        #expect(collection.name == "シリーズ")
        #expect(destination.collections.items(in: collection).map(\.bookID) == [source.book.id])
        // カバーの見せ方もライブラリの属性なので一緒に運ぶ。
        #expect(copied.coverAspectRatio == .square)
        #expect(copied.coverCropAnchor == .end)
        #expect(copied.coverFit == .pad)
        // 自動登録フォルダもパスとして運ばれる(その場所が実在するときだけ設定される)。
        #expect(collection.autoFolderURL?.path == autoFolder.path)
    }

    @Test("JSON の自動登録フォルダは、実在しないパスなら設定しない")
    func anAutoAddFolderThatDoesNotExistIsIgnored() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-auto-missing")
        let library = try InMemoryLibrary(label: "import-collection-auto-missing")
        defer { library.close() }
        var file = collectionsFile([source], library: "Manga", collection: "シリーズ")
        file.libraries?[0].collections[0].autoFolderPath = "/nowhere/does-not-exist"

        await library.apply(file, policies: .all(.merge))

        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        let collection = try #require(
            library.collections.collections(in: target, sort: .nameAscending).first
        )
        #expect(collection.autoFolderPath == nil)
    }

    @Test("常に先頭/末尾の指定は、書き出して取り込み直しても残る")
    func pinnedCollectionsRoundTripThroughTheFile() async throws {
        let alphaSource = try await ExportSource.zip(pages: 2, label: "import-collection-pin-a")
        let miscSource = try await ExportSource.zip(pages: 2, label: "import-collection-pin-b")
        let origin = try InMemoryLibrary(label: "import-collection-pin-origin")
        defer { origin.close() }
        let target = try #require(origin.collections.libraries.first)
        origin.collections.rename(target, to: "Manga")
        // #require の入れ子は展開が再帰してビルドが通らないので、先に取り出しておく。
        let alphaItem = try #require(CollectionStore.makePendingItem(for: alphaSource.book.sourceURL))
        let miscItem = try #require(CollectionStore.makePendingItem(for: miscSource.book.sourceURL))
        let alpha = try #require(origin.collections.createCollection(
            name: "Alpha", in: target, items: [alphaItem]
        ))
        let misc = try #require(origin.collections.createCollection(
            name: "未分類", in: target, items: [miscItem]
        ))
        origin.collections.setPinnedCollection(misc, atStart: true, in: target)
        origin.collections.setPinnedCollection(alpha, atStart: false, in: target)

        let (file, _) = await origin.buildExportFile(.everything)
        // JSON には**名前**で入る(取り込み側では id を作り直すため。
        // ExportedLibrary.pinnedFirstCollection 参照)。
        #expect(file.libraries?.first?.pinnedFirstCollection == "未分類")
        #expect(file.libraries?.first?.pinnedLastCollection == "Alpha")

        let destination = try InMemoryLibrary(label: "import-collection-pin-dest")
        defer { destination.close() }
        await destination.apply(file, policies: .all(.merge))

        let copied = try #require(destination.collections.libraries.first { $0.name == "Manga" })
        #expect(destination.collections.pinnedFirstCollection(in: copied)?.name == "未分類")
        #expect(destination.collections.pinnedLastCollection(in: copied)?.name == "Alpha")
        // 名前順なら Alpha が先に来るところを、指定が勝つ。
        #expect(destination.collections.collections(in: copied, sort: .nameAscending).map(\.name)
            == ["未分類", "Alpha"])
    }

    @Test("常に先頭/末尾の指定が入っていない JSON を読んでも、手元の指定は消えない")
    func aFileWithoutPinsLeavesTheExistingPinAlone() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-pin-legacy")
        let library = try InMemoryLibrary(label: "import-collection-pin-legacy")
        defer { library.close() }
        // collectionsFile は指定の2フィールドを入れない = これらを足す前に書き出した JSON。
        var file = collectionsFile([source], library: "Manga", collection: "シリーズ")
        file.formatVersion = 4
        await library.apply(file, policies: .all(.merge))

        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        let collection = try #require(
            library.collections.collections(in: target, sort: .nameAscending).first
        )
        library.collections.setPinnedCollection(collection, atStart: true, in: target)

        // 同じ JSON をもう一度読んでも、手元で決めた指定はそのまま。
        await library.apply(file, policies: .all(.merge))

        #expect(library.collections.pinnedFirstCollection(in: target)?.name == "シリーズ")
    }

    @Test("カバーの見せ方が入っていない古い JSON を読んでも、既定(2:3・中央・切り取る)のまま")
    func anolderFileLeavesTheCoverAppearanceAlone() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-legacy")
        let library = try InMemoryLibrary(label: "import-collection-legacy")
        defer { library.close() }
        // collectionsFile はカバーの 2 フィールドを入れない = これらを足す前に書き出した JSON。
        var file = collectionsFile([source], library: "Manga", collection: "シリーズ")
        file.formatVersion = 4

        await library.apply(file, policies: .all(.merge))

        let target = try #require(library.collections.libraries.first { $0.name == "Manga" })
        #expect(target.coverAspectRatio == .portrait)
        #expect(target.coverCropAnchor == .center)
        #expect(target.coverFit == .crop)
    }

    // MARK: - 監査の指摘(2026-09-13)の回帰

    @Test("レイアウトの overwrite は、JSON に無いコレクション表紙・切り出し位置を消さない")
    func layoutOverwriteKeepsColumnsTheFileDoesNotCarry() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-layout-keeps-cover")
        let library = try InMemoryLibrary(label: "import-layout-keeps-cover")
        defer { library.close() }
        let image = source.temp.file("cover.png")
        try PageImageFactory.png(number: 9).write(to: image)
        try await library.layouts.setShelfCoverImage(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL), fileURL: image
        )
        library.layouts.setCoverCropAnchor(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL), anchor: .end
        )
        library.layouts.setReadingDirectionOverride(for: source.book, .rightToLeft)
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.key(1), state: .spreadRight)
        let storedName = try #require(library.layouts.shelfCoverImageFileName(forBookID: source.book.id))

        await library.apply(
            QooLibraryExportFile(
                layouts: [layoutEntry(
                    source, forcedDisplayMode: DisplayMode.single.stableID, pages: [source.key(2): .excluded]
                )]
            ),
            policies: LibraryImportExportService.ImportPolicies(layouts: .overwrite)
        )

        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: source.book.id))
        // JSON が持っているもの: 入れ替わる。
        #expect(settings.readingDirectionOverride == nil)
        #expect(settings.forcedDisplayMode == .single)
        #expect(library.pageStates(forBookID: source.book.id) == [source.key(2): .excluded])
        // JSON が持っていないもの: 残る(以前は行ごと消え、表紙の画像は隔離の後に消えていた)。
        #expect(settings.shelfCoverImageFileName == storedName)
        #expect(settings.coverCropAnchor == .end)
        #expect(library.layouts.shelfCoverImageFileNames() == [storedName])
    }

    @Test("libraries が空の JSON を overwrite で読んでも、コレクションは消えない")
    func emptyLibrariesDoNotWipeCollections() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-empty")
        let library = try InMemoryLibrary(label: "import-collection-empty")
        defer { library.close() }
        await library.apply(
            collectionsFile([source], library: "Manga", collection: "シリーズ"), policies: .all(.merge)
        )

        await library.apply(
            QooLibraryExportFile(libraries: []),
            policies: LibraryImportExportService.ImportPolicies(collections: .overwrite)
        )

        #expect(library.collections.membershipCount(forBookID: source.book.id) == 1)
        #expect(library.collections.libraries.contains { $0.name == "Manga" })
    }

    @Test("改名した本も、overwrite の取り込みでコレクション自身の登録から見つけ直す")
    func overwriteFindsRenamedBooksThroughTheirOwnRegistration() async throws {
        let source = try await ExportSource.zip(pages: 3, label: "import-collection-renamed")
        let library = try InMemoryLibrary(label: "import-collection-renamed")
        defer { library.close() }
        await library.apply(
            collectionsFile([source], library: "Manga", collection: "シリーズ"), policies: .all(.merge)
        )
        let identifier = try #require(FileNodeIdentifier.current(for: source.book.sourceURL))
        let renamed = source.temp.file("renamed.zip")
        try FileManager.default.moveItem(at: source.book.sourceURL, to: renamed)

        // JSON のパスは改名前のまま。手がかりはファイルノード識別子と、コレクションの登録が持つ
        // ブックマークだけ(以前は上書きで登録を消してから探していたので、必ず見失っていた)。
        var file = collectionsFile([source], library: "Manga", collection: "シリーズ")
        file.libraries?[0].collections[0].books[0].inodeNumber = identifier.inodeNumber
        file.libraries?[0].collections[0].books[0].volumeDeviceNumber = identifier.volumeDeviceNumber
        file.libraries?[0].collections[0].books[0].volumeUUID = identifier.volumeUUID
        let summary = await library.apply(
            file, policies: LibraryImportExportService.ImportPolicies(collections: .overwrite)
        )

        #expect(summary.collectionsSkippedBookIDs.isEmpty)
        #expect(summary.collectionsImportedBooks == 1)
        let bookIDs = library.collections.allRegisteredBookIDs()
        #expect(bookIDs.map { ($0 as NSString).lastPathComponent } == ["renamed.zip"])
    }

    @Test("メタデータの書き出しの識別子は、同定の記録から読む。記録に識別子の無い本は書かない(段 6)")
    func metadataExportTakesTheIdentifierFromTheRecord() async throws {
        let library = try InMemoryLibrary(label: "export-metadata-identifier")
        defer { library.close() }
        library.metadata.upsert(bookID: "/nowhere/a.cbz", values: BookMetadataValues(title: "記録あり"))
        library.metadata.upsert(bookID: "/nowhere/b.cbz", values: BookMetadataValues(title: "記録なし"))
        let identifier = FileNodeIdentifier(inodeNumber: 42, volumeDeviceNumber: 7, volumeUUID: "VOL-A")
        library.metadata.records.register("/nowhere/a.cbz", anchors: BookRowAnchors(fileNodeIdentifier: identifier), owner: .metadata)

        let (file, _) = await library.buildExportFile(.everything)
        let entries = Dictionary(uniqueKeysWithValues: (file.metadata ?? []).map { ($0.bookID, $0) })
        let recorded = try #require(entries["/nowhere/a.cbz"])
        #expect(recorded.inodeNumber == 42)
        #expect(recorded.volumeDeviceNumber == 7)
        #expect(recorded.volumeUUID == "VOL-A")
        let unrecorded = try #require(entries["/nowhere/b.cbz"])
        #expect(unrecorded.inodeNumber == nil)
        #expect(unrecorded.volumeDeviceNumber == nil)
        #expect(unrecorded.volumeUUID == nil)
    }
}
