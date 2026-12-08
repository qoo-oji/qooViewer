import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// メタデータの窓口が値を返すようにしたこと(2026-12-08、保存データの読み書きの共通化の段 5d ―― 作業表
/// docs/plans/db-access-stage5-worktable-2026-12-08.md §4)で見え方が変わらないことを、入口から確かめる。
@MainActor
struct MetadataValueEntryTests {
    @Test("段 5d: 窓口が返すのは値の写し。書いた後は取り直すと新しい値で、取った値は変わらない。登録の戻り値は今の値")
    func valuesAreSnapshots() throws {
        let library = try InMemoryLibrary(label: "metadata-value-snapshot")
        defer { library.close() }
        let bookID = "/架空/metadata-value/book.cbz"
        let written = library.metadata.upsert(bookID: bookID, values: BookMetadataValues(title: "最初の題", authors: ["甲"]))
        let before = try #require(library.metadata.metadata(forBookID: bookID))
        #expect(written == before)
        library.metadata.upsert(bookID: bookID, values: BookMetadataValues(title: "直した題", authors: ["乙", "丙"]))
        #expect(before.title == "最初の題")
        #expect(before.authors == ["甲"])
        let after = try #require(library.metadata.metadata(forBookID: bookID))
        #expect(after.title == "直した題")
        #expect(after.authors == ["乙", "丙"])
        #expect(library.metadata.allMetadata() == [after])
    }

    @Test("段 5d: 目的に絞った口は、値と同じ答え(読みだけの行・ロックした行・直した欄のある行・行の無い本)")
    func narrowAccessorsAgreeWithTheValue() throws {
        let library = try InMemoryLibrary(label: "metadata-value-narrow")
        defer { library.close() }
        let parsed = "/架空/metadata-value/parsed.cbz"
        let locked = "/架空/metadata-value/locked.cbz"
        let edited = "/架空/metadata-value/edited.cbz"
        let missing = "/架空/metadata-value/missing.cbz"
        let edits = Confirmation.fields(ConfirmedFields([.title: ["直した題"]]))
        library.metadata.upsertAll([
            .init(bookID: parsed, values: BookMetadataValues(title: "読みの題", authors: ["読みの著者"]),
                  state: BookMetadataRowState(isLocked: false)),
            .init(bookID: locked, values: BookMetadataValues(title: "ロックした題", authors: ["甲", "乙"]), state: .locked),
            .init(bookID: edited, values: BookMetadataValues(title: "直した題", authors: ["丙"]),
                  state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "doujinshi")),
        ])
        let store = library.metadata
        for bookID in [parsed, locked, edited] {
            let value = try #require(store.metadata(forBookID: bookID))
            #expect(store.hasUserMetadata(forBookID: bookID) == !value.isParsedOnly)
            #expect(store.title(forBookID: bookID) == value.title)
            #expect(store.titleAndAuthor(forBookID: bookID)?.title == value.title)
            #expect(store.titleAndAuthor(forBookID: bookID)?.author == value.author)
            #expect(store.values(forBookID: bookID) == value.values)
            #expect(store.rowState(forBookID: bookID) == value.rowState)
            #expect(store.isLocked(forBookID: bookID) == value.isLocked)
            #expect(store.record(forBookID: bookID) == value.record)
        }
        #expect(!store.hasUserMetadata(forBookID: parsed))
        #expect(store.hasUserMetadata(forBookID: locked))
        #expect(store.hasUserMetadata(forBookID: edited))
        #expect(store.rowState(forBookID: edited)?.edits == edits)
        #expect(store.bookIDsWithUserMetadata == [locked, edited])
        // 行の無い本。
        #expect(store.metadata(forBookID: missing) == nil)
        #expect(!store.hasUserMetadata(forBookID: missing))
        #expect(store.title(forBookID: missing) == nil)
        #expect(store.titleAndAuthor(forBookID: missing) == nil)
        #expect(store.values(forBookID: missing) == nil)
        #expect(store.rowState(forBookID: missing) == nil)
        #expect(!store.isLocked(forBookID: missing))
    }

    /// 答えが同じことを確かめる(絞った口の実装が誤っていれば落ちる ―― 作業表 §4.5)。書き出しの窓の対象の集合(`reload`)は同定の記録の判定を
    /// 通るのでここでは通さない。集合そのもの(`bookIDsWithUserMetadata`)は `narrowAccessorsAgreeWithTheValue` が確かめる。
    @Test("段 5d: 書き出しの窓の行の「メタデータあり」と題・著者の種、題の解決は、絞った口でも以前と同じ答え")
    func exportRowsAndTitlesGiveTheSameAnswers() throws {
        let harness = try ViewerHarness(label: "metadata-value-export")
        defer { harness.close() }
        let library = harness.library
        let parsed = harness.temporary.file("parsed.cbz").path
        let locked = harness.temporary.file("locked.cbz").path
        library.metadata.upsertAll([
            .init(bookID: parsed, values: BookMetadataValues(title: "読みの題"), state: BookMetadataRowState(isLocked: false)),
            .init(bookID: locked, values: BookMetadataValues(title: "ロックした題", authors: ["甲"]), state: .locked),
        ])
        let viewModel = EpubExportViewModel(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts, metadataStore: library.metadata,
            readingStates: library.readingStates, preferences: harness.preferences, loadsEligibleRows: false
        )
        viewModel.applyEligibleBookIDs([parsed, locked], generation: viewModel.reloadGeneration)
        #expect(viewModel.rows.first { $0.bookID == parsed }?.hasMetadata == false)
        #expect(viewModel.rows.first { $0.bookID == locked }?.hasMetadata == true)
        // 題・著者の種(行ごと。読みだけの行も行の値を使う)。
        #expect(viewModel.titleOverrides[locked] == "ロックした題")
        #expect(viewModel.authorOverrides[locked] == "甲")
        #expect(viewModel.titleOverrides[parsed] == "読みの題")
        #expect(viewModel.authorOverrides[parsed] == "")
        // 題の解決(棚・検索)。
        #expect(library.bookTitles.title(forBookID: locked) == "ロックした題")
        #expect(library.bookTitles.searchableText(forBookID: locked).contains(LibrarySearchQuery.normalized("甲")))
    }

    @Test("段 5d: 開いているビューアの題は、絞った口でも以前と同じ「[著者] 題」(題だけなら題、行が無ければ本の名前)")
    func viewerTitleGivesTheSameAnswer() async throws {
        let harness = try ViewerHarness(label: "metadata-value-viewer-title")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 3)
        let viewer = await harness.open(book)
        let original = viewer.displayTitle
        harness.library.metadata.upsert(bookID: book.id, author: "架空の作者", title: "架空の題", series: "", seriesIndex: "")
        #expect(await eventuallyHere { viewer.displayTitle == "[架空の作者] 架空の題" })
        harness.library.metadata.upsert(bookID: book.id, author: "", title: "題だけ", series: "", seriesIndex: "")
        #expect(await eventuallyHere { viewer.displayTitle == "題だけ" })
        harness.library.metadata.delete(forBookID: book.id)
        #expect(await eventuallyHere { viewer.displayTitle == original })
        await viewer.settle()
    }
}
