import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// レイアウト設定の 3 つの経路(ViewModels/LayoutStore.swift)。
///
/// - `setPageOrderOverride`: ユーザーが決めたページの並びを鍵の配列として焼き付ける。
/// - `checkContentReplacement`: 同じパスのまま中身が差し替わっていないかを見る(指紋の比較)。
/// - `discardPageLayout`: 1 冊ぶんの狭義のレイアウト(読み方向・見開き・ページ順・ページ単位)を消す。利用者が「レイアウト」を
///   消す操作はすべてこれ。`deleteLayoutRow` は行ごと(保存データをすべて消すときだけ)。
///
/// どれも「利用者が手で作ったものを、いつ捨てるか」に関わる。特に `deleteLayoutRow` の
/// 早期リターン(消すものが無ければ通知も出さない)は、一括削除の重さに直結する。
@MainActor
struct LayoutStoreTests {
    private struct Source {
        let temporary: TemporaryDirectory
        let book: MangaBook

        var keys: [String] { book.pages.map(\.sortKey) }
    }

    private func makeSource(_ label: String, pageCount: Int = 4) async throws -> Source {
        let temporary = try TemporaryDirectory(label)
        let directory = temporary.file("book")
        try FixtureFolder.make(at: directory, pages: (1...pageCount).map {
            FixtureFolder.Page(String(format: "%03d.jpg", $0), number: UInt8($0))
        })
        return Source(temporary: temporary, book: try await FixtureBook.load(directory))
    }

    private func settings(_ library: InMemoryLibrary, _ book: MangaBook) -> BookLayoutRow? {
        library.layouts.bookLayoutSettings(forBookID: book.id)
    }

    // MARK: - 表紙(実効 1 ページ目)・ページごとの行

    @Test("上書きの無い表紙は、並べ替えと除外を反映した先頭のページ")
    func firstPageFollowsOrderAndExclusions() async throws {
        let library = try InMemoryLibrary(label: "layout-first-page")
        defer { library.close() }
        let source = try await makeSource("layout-first-page")
        func first() -> String? {
            CoverImageResolver.firstPage(
                of: source.book.pages, pageOrderSource: source.book.pageOrderSource,
                snapshot: library.layouts.pageOrderSnapshot(forBookID: source.book.id)
            )?.sortKey
        }
        #expect(first() == source.keys[0])
        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.reversed()))
        #expect(first() == source.keys[3])
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[3], state: .excluded)
        #expect(first() == source.keys[2])
        // 表紙の指定は入らない。
        #expect(library.layouts.pageOrderSnapshot(forBookID: source.book.id).coverPageKey == nil)
    }

    @Test("ページのレイアウトを書くと、並べ方しだいで並びの変わる本は、今の並びに固定される(2027-01-01 からは書く口の中で)")
    func writingAPageLayoutPinsTheOrder() async throws {
        let library = try InMemoryLibrary(label: "layout-pins-order")
        defer { library.close() }
        let temporary = try TemporaryDirectory("layout-pins-order")
        // 大文字と小文字が混ざった名前は、Finder の並びと 1.36 以前の並びが違う。
        func book(_ label: String, _ names: [String]) async throws -> MangaBook {
            let folder = temporary.file(label)
            try FixtureFolder.make(at: folder, pages: names.enumerated().map { .init($1, number: UInt8($0 + 1)) })
            return try await FixtureBook.load(folder)
        }
        let mixed = try await book("mixed", ["Beta.jpg", "alpha.jpg"])
        let plain = try await book("plain", ["001.jpg", "002.jpg"])
        for book in [mixed, plain] {
            let keys = book.pages.map(\.sortKey)
            library.layouts.setPageLayoutStates(for: book, [keys[0]: .single], allPageKeys: keys, recording: .kept)
        }
        #expect(settings(library, mixed)?.pageOrderOverride == mixed.pages.map(\.sortKey))
        #expect(settings(library, plain) != nil)
        #expect(settings(library, plain)?.pageOrderOverride == nil)
    }

    @Test("ページごとの書き込みは、頼んだページの行だけを足し・書き換える")
    func writesOnlyChangedPages() async throws {
        let library = try InMemoryLibrary(label: "layout-page-rows")
        defer { library.close() }
        let source = try await makeSource("layout-page-rows")
        let keys = source.keys, id = source.book.id
        library.layouts.setPageLayoutStates(for: source.book, [keys[0]: .excluded, keys[1]: .excluded])
        library.layouts.setPageRotation(for: source.book, pageKey: keys[0], rotation: 90)
        library.layouts.setPageRotation(for: source.book, pageKey: keys[1], rotation: 180)

        library.layouts.setPageLayoutStates(for: source.book, [keys[1]: .single, keys[2]: .excluded])
        library.layouts.setPageRotation(for: source.book, pageKey: keys[1], rotation: 270)
        #expect(library.layouts.excludedPageKeys(forBookID: id) == [keys[0], keys[2]])
        #expect(library.layouts.pageRotations(forBookID: id) == [keys[0]: 90, keys[1]: 270])
        // 同じページに 2 行できない。
        #expect(library.records.rows(PageLayoutRow.self, bookID: id).count == 3)
        #expect(library.records.rows(PageRotationRow.self, bookID: id).count == 2)
    }

    @Test("本の設定の列は、JSON へ書き出すか・書き出さずに残すかのどちらかに分けてある(足した列の振り分け忘れを見つける)")
    func nonExportedColumnsAreClassified() {
        let kept: [(String, (inout BookLayoutRow) -> Void)] = [
            ("coverPageKey", { $0.coverPageKey = "k" }),
            ("externalCoverBookmarkData", { $0.externalCoverBookmarkData = Data([1]) }),
            ("externalCoverPath", { $0.externalCoverPath = "/a" }),
            ("shelfCoverPageKey", { $0.shelfCoverPageKey = "k" }),
            ("shelfCoverImageFileName", { $0.shelfCoverImageFileName = "a" }),
            ("coverCropAnchorRaw", { $0.coverCropAnchorRaw = "center" }),
            ("contrastCorrectionEnabled", { $0.contrastCorrectionEnabled = true }),
        ]
        for (name, set) in kept {
            var row = BookLayoutRow(bookID: "/b")
            #expect(!row.holdsNonExportedData)
            set(&row)
            #expect(row.holdsNonExportedData, "\(name) を持つ行が捨てられる")
        }
        let others: Set = [
            // 書き出す(狭義のレイアウト)。
            "readingDirectionOverrideRaw", "forcedDisplayModeRaw", "pageOrderOverrideJSON",
            // 上の列に添える表示名・行の帳簿。単独では残す理由にならない。
            "coverPageDisplayName", "externalCoverFileName", "shelfCoverPageDisplayName",
            "bookID", "didImportSourceLayout", "recordedPageCount", "recordedSourceModificationDate", "recordedSourceFileSize", "updatedAt",
        ]
        #expect(Set(Mirror(reflecting: BookLayoutRow(bookID: "/b")).children.compactMap(\.label)) == others.union(kept.map(\.0)))
    }

    // MARK: - ページ順の固定

    @Test("並びを焼き付けると、その本のレイアウト設定に鍵の配列として残る")
    func thePinnedOrderIsStoredAsKeys() async throws {
        let library = try InMemoryLibrary(label: "layout-order")
        defer { library.close() }
        let source = try await makeSource("layout-order")

        let reversed = Array(source.keys.reversed())
        library.layouts.setPageOrderOverride(for: source.book, reversed)
        #expect(settings(library, source.book)?.pageOrderOverride == reversed)
        #expect(library.layouts.layoutBookIDs.contains(source.book.id))
    }

    @Test("nil を渡すと「ページ順を初期化する」と同じで、行は残ったまま並びだけ消える")
    func passingNilClearsTheOrderButKeepsTheRow() async throws {
        let library = try InMemoryLibrary(label: "layout-order-clear")
        defer { library.close() }
        let source = try await makeSource("layout-order-clear")

        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.reversed()))
        library.layouts.setPageOrderOverride(for: source.book, nil)
        let row = try #require(settings(library, source.book))
        #expect(row.pageOrderOverride == nil)
    }

    @Test("焼き付けは何度でも上書きできる")
    func thePinnedOrderCanBeReplaced() async throws {
        let library = try InMemoryLibrary(label: "layout-order-replace")
        defer { library.close() }
        let source = try await makeSource("layout-order-replace")

        library.layouts.setPageOrderOverride(for: source.book, source.keys)
        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.dropLast()))
        #expect(settings(library, source.book)?.pageOrderOverride?.count == source.keys.count - 1)
    }

    // MARK: - 差し替え検知

    @Test("レイアウト設定が無い本は、そもそも守るものが無いので常に unaffected")
    func aBookWithoutLayoutDataIsNeverFlagged() async throws {
        let library = try InMemoryLibrary(label: "layout-replace-none")
        defer { library.close() }
        let source = try await makeSource("layout-replace-none")
        #expect(library.layouts.checkContentReplacement(book: source.book) == .unaffected)
    }

    @Test("開き直しただけなら unaffected(指紋は行を作った時点で記録されている)")
    func reopeningTheSameBookIsUnaffected() async throws {
        let library = try InMemoryLibrary(label: "layout-replace-same")
        defer { library.close() }
        let source = try await makeSource("layout-replace-same")

        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[0], state: .single)
        #expect(library.layouts.checkContentReplacement(book: source.book) == .unaffected)
    }

    @Test("ページ数が変わったら差し替えの疑い(pageCountMatches: false)")
    func addingAPageRaisesTheSuspicionWithADifferentPageCount() async throws {
        let library = try InMemoryLibrary(label: "layout-replace-count")
        defer { library.close() }
        let source = try await makeSource("layout-replace-count")
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[0], state: .single)

        try FixtureFolder.make(at: source.temporary.file("book"), pages: [.init("099.jpg", number: 99)])
        let reopened = try await FixtureBook.load(source.temporary.file("book"))
        #expect(reopened.pages.count == source.book.pages.count + 1)
        #expect(library.layouts.checkContentReplacement(book: reopened)
                == .possiblyReplaced(pageCountMatches: false))
    }

    /// `makeSource` と同じページを cbz に固めた本。`variant` を変えると、同じページ数で中身の違う書庫になる。
    private func makeArchive(in temporary: TemporaryDirectory, pageCount: Int = 4, variant: UInt8 = 0) async throws -> MangaBook {
        let pagesFolder = temporary.file("pages-\(variant)")
        try FixtureFolder.make(at: pagesFolder, pages: (1...pageCount).map {
            FixtureFolder.Page(String(format: "%03d.jpg", $0), number: UInt8($0) &+ variant)
        })
        var builder = ZipFixtureBuilder()
        for index in 1...pageCount {
            let name = String(format: "%03d.jpg", index)
            builder.add(name, try Data(contentsOf: pagesFolder.appendingPathComponent(name)), stored: true)
        }
        let url = temporary.file("book.cbz")
        try builder.write(to: url)
        return try await FixtureBook.load(url)
    }

    @Test("書庫の本: ページ数は同じでも中身が変わったら疑う(pageCountMatches: true)")
    func replacingTheContentWithTheSamePageCountIsStillFlagged() async throws {
        let library = try InMemoryLibrary(label: "layout-replace-same-count")
        defer { library.close() }
        let temporary = try TemporaryDirectory("layout-replace-same-count")
        let book = try await makeArchive(in: temporary)
        library.layouts.setPageLayoutState(for: book, pageKey: book.pages[0].sortKey, state: .single)

        // 同じページ数の別の書庫で置き換える(大きさ・更新日時が変わる)。
        // 待ち: 時刻(更新日時の分解能などを跨ぐ。負荷で短くはならない)
        try await Task.sleep(for: .milliseconds(1100))
        let reopened = try await makeArchive(in: temporary, variant: 50)
        #expect(reopened.pages.count == book.pages.count)
        #expect(library.layouts.checkContentReplacement(book: reopened)
                == .possiblyReplaced(pageCountMatches: true))
    }

    @Test("フォルダの本: ページ数が同じなら、フォルダの更新日時が変わっただけでは疑わない(.DS_Store などでも変わるため)")
    func aFolderWhoseDateChangedIsNotFlagged() async throws {
        let library = try InMemoryLibrary(label: "layout-folder-date")
        defer { library.close() }
        let source = try await makeSource("layout-folder-date")
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[0], state: .single)

        let directory = source.temporary.file("book")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: directory.path)
        let reopened = try await FixtureBook.load(directory)
        #expect(library.layouts.checkContentReplacement(book: reopened) == .unaffected)
    }

    @Test("「そのまま適用する」を選ぶと基準が今の指紋へ更新され、次からは疑われない")
    func acceptingTheCurrentContentUpdatesTheBaseline() async throws {
        let library = try InMemoryLibrary(label: "layout-replace-accept")
        defer { library.close() }
        let temporary = try TemporaryDirectory("layout-replace-accept")
        let book = try await makeArchive(in: temporary)
        library.layouts.setPageLayoutState(for: book, pageKey: book.pages[0].sortKey, state: .single)

        // 待ち: 時刻(更新日時の分解能などを跨ぐ。負荷で短くはならない)
        try await Task.sleep(for: .milliseconds(1100))
        let reopened = try await makeArchive(in: temporary, variant: 50)
        #expect(library.layouts.checkContentReplacement(book: reopened) != .unaffected)

        library.layouts.acceptCurrentContent(book: reopened)
        #expect(library.layouts.checkContentReplacement(book: reopened) == .unaffected)
        // レイアウトそのものは残っている(「そのまま適用する」なので)。
        #expect(library.pageStates(forBookID: reopened.id) == [book.pages[0].sortKey: .single])
    }

    // MARK: - 1 冊ぶんの削除

    @Test("本全体の設定もページ単位の設定もまとめて消える")
    func discardingRemovesBothKindsOfRows() async throws {
        let library = try InMemoryLibrary(label: "layout-discard")
        defer { library.close() }
        let source = try await makeSource("layout-discard")

        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.reversed()))
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[0], state: .spreadLeft)
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[1], state: .excluded)
        #expect(library.pageStates(forBookID: source.book.id).count == 2)

        library.layouts.discardPageLayout(forBookID: source.book.id)
        // 狭義のレイアウトしか無い行は、行ごと消える(空の行を残さない)。
        #expect(settings(library, source.book) == nil)
        #expect(library.pageStates(forBookID: source.book.id).isEmpty)
        #expect(!library.layouts.layoutBookIDs.contains(source.book.id))
    }

    @Test("他の本のレイアウトは残る")
    func discardingOneBookLeavesTheOthers() async throws {
        let library = try InMemoryLibrary(label: "layout-discard-other")
        defer { library.close() }
        let first = try await makeSource("layout-discard-a")
        let second = try await makeSource("layout-discard-b")

        library.layouts.setPageLayoutState(for: first.book, pageKey: first.keys[0], state: .single)
        library.layouts.setPageLayoutState(for: second.book, pageKey: second.keys[0], state: .single)

        library.layouts.discardPageLayout(forBookID: first.book.id)
        #expect(library.pageStates(forBookID: first.book.id).isEmpty)
        #expect(library.pageStates(forBookID: second.book.id).count == 1)
    }

    /// 利用者がレイアウトを消す 3 つの操作(呼び出し側が使う `BookDataDeletion` の入口)。
    enum DiscardingOperation: CaseIterable, Sendable {
        case deleteLayout, deleteBookmarksAndLayout, cleanUpAfterExport
    }

    @Test(
        "利用者がレイアウトを消す操作は、コレクション表紙・切り出し位置・書き出し用のカバー・補正を残す(2026-10-04 の監査 BE-2、レビューの R1-4)",
        arguments: DiscardingOperation.allCases
    )
    func discardingTheLayoutKeepsCoversAndCorrection(_ operation: DiscardingOperation) async throws {
        // 以前のテストは `discardPageLayout` そのものを呼んでいたので、呼び出し側(編集ウインドウの 2 つの確認・書き出し後の
        // 片付け)が行ごと消す形に戻っても通った。呼び出し側が通る `BookDataDeletion` から確かめる(レビューの R1-4)。
        let library = try InMemoryLibrary(label: "layout-discard-keeps-covers")
        defer { library.close() }
        let source = try await makeSource("layout-discard-keeps-covers")
        let book = source.book

        library.layouts.setReadingDirectionOverride(for: book, .leftToRight)
        library.layouts.setPageOrderOverride(for: book, Array(source.keys.reversed()))
        library.layouts.setPageLayoutState(for: book, pageKey: source.keys[0], state: .single)
        library.layouts.setShelfCoverPageKey(forBookID: book.id, anchors: .probe(book.sourceURL), pageKey: source.keys[1], displayName: "002.jpg")
        library.layouts.setCoverPageKey(for: book, pageKey: source.keys[2], displayName: "003.jpg")
        library.layouts.setCoverCropAnchor(forBookID: book.id, anchors: .probe(book.sourceURL), anchor: .center)
        library.layouts.setContrastCorrectionEnabled(for: book, true)
        library.bookmarks.addBookmark(bookID: book.id, pageIndex: 0, pageKey: source.keys[0], name: "印")

        switch operation {
        case .deleteLayout:
            BookDataDeletion.deleteLayout(forBookID: book.id, layoutStore: library.layouts)
        case .deleteBookmarksAndLayout:
            BookDataDeletion.deleteBookmarksAndLayout(
                forBookID: book.id, bookmarkStore: library.bookmarks, layoutStore: library.layouts
            )
        case .cleanUpAfterExport:
            BookDataDeletion.deleteAfterExport(
                forBookID: book.id, bookmarkStore: library.bookmarks, layoutStore: library.layouts,
                metadataStore: library.metadata
            )
        }

        let row = try #require(settings(library, book), "行ごと消えた(表紙・切り出し位置・補正も失われる)")
        #expect(row.isBookLevelSettingEmpty)
        #expect(library.pageStates(forBookID: book.id).isEmpty)
        #expect(!library.layouts.layoutBookIDs.contains(book.id))
        // EPUB/PDF なら次に開いたときにファイルの指定を取り込み直す(行を消していた頃と同じ結果)。
        #expect(!row.didImportSourceLayout)
        #expect(row.shelfCoverPageKey == source.keys[1])
        #expect(row.coverPageKey == source.keys[2])
        #expect(row.coverCropAnchor == .center)
        #expect(row.contrastCorrectionEnabled)
        #expect(library.bookmarkRows(forBookID: book.id).count == (operation == .deleteLayout ? 1 : 0))

        // 「その本の保存データをすべて消す」ほうは行ごと。
        library.layouts.deleteLayoutRow(forBookID: book.id)
        #expect(settings(library, book) == nil)
    }

    @Test("消すものが無ければ変更通知を出さない(一括削除で本の件数ぶん空振りしないため)")
    func discardingNothingDoesNotNotify() async throws {
        let library = try InMemoryLibrary(label: "layout-discard-empty")
        defer { library.close() }

        // 並行して走る他のテストも同じ通知を投げるので、この本の bookID だけを数える。
        let prefix = "/books/no-layout-\(UUID().uuidString)-"
        let counter = NotificationCounter()
        let token = NotificationCenter.default.addObserver(
            forName: .layoutDataDidChange, object: nil, queue: nil
        ) { notification in
            guard let bookID = SavedDataChange(notification)?.onlyBookID,
                  bookID.hasPrefix(prefix) else { return }
            counter.increment()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        for index in 0..<20 {
            library.layouts.deleteLayoutRow(forBookID: "\(prefix)\(index).cbz")
        }
        #expect(counter.count == 0)

        // 対になる確認: 実際に消すものがあるときは 1 冊につき 1 回だけ出る。
        let source = try await makeSource("layout-discard-notify")
        library.layouts.setPageLayoutState(for: source.book, pageKey: source.keys[0], state: .single)
        let notifiedPrefix = source.book.id
        let secondCounter = NotificationCounter()
        let secondToken = NotificationCenter.default.addObserver(
            forName: .layoutDataDidChange, object: nil, queue: nil
        ) { notification in
            guard SavedDataChange(notification)?.onlyBookID == notifiedPrefix else { return }
            secondCounter.increment()
        }
        defer { NotificationCenter.default.removeObserver(secondToken) }
        library.layouts.deleteLayoutRow(forBookID: source.book.id)
        library.layouts.deleteLayoutRow(forBookID: source.book.id)  // 2 回目は消すものが無い
        #expect(secondCounter.count == 1)
    }

    // MARK: - カバーの指定(本を読み込まずに書く版)

    /// コレクションのメタデータ編集シートと「メタデータの編集」ウインドウは、対象の本を
    /// **開かないまま**カバーを指定する。MangaBook を要る版と同じ行・同じ属性へ書けること
    /// (別々の行が2つできると、書き出しと一覧で違うカバーが出る)。
    @Test("本を読み込まない版のカバー指定は、MangaBook 版と同じ行へ書く")
    func theBookIDVariantWritesTheSameRow() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-bookid")
        defer { library.close() }
        let source = try await makeSource("layout-cover-bookid")

        library.layouts.setCoverPageKey(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL),
            pageKey: source.keys[2], displayName: "003.jpg"
        )
        #expect(settings(library, source.book)?.coverPageKey == source.keys[2])
        #expect(settings(library, source.book)?.coverPageDisplayName == "003.jpg")

        // MangaBook 版で上書きしても行は増えない。
        library.layouts.setCoverPageKey(for: source.book, pageKey: source.keys[1], displayName: "002.jpg")
        #expect(settings(library, source.book)?.coverPageKey == source.keys[1])
        #expect(library.layouts.coverOverrideBookIDs() == [source.book.id])
    }

    @Test("専用ファイルの指定は、ページの指定を打ち消す(両方が同時に立たない)")
    func anExternalCoverReplacesThePageCover() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-external")
        defer { library.close() }
        let source = try await makeSource("layout-cover-external")
        let coverFile = source.temporary.file("cover.jpg")
        try Data("not really a jpeg".utf8).write(to: coverFile)

        library.layouts.setCoverPageKey(for: source.book, pageKey: source.keys[0], displayName: "001.jpg")
        try await library.layouts.setExternalCover(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL), fileURL: coverFile
        )
        #expect(settings(library, source.book)?.coverPageKey == nil)
        #expect(settings(library, source.book)?.externalCoverFileName == "cover.jpg")
        // ブックマークは画像の記録(窓口 C)に置き、行は画像のパスだけを持つ(2026-12-13)。
        #expect(settings(library, source.book)?.externalCoverPath == coverFile.path)
        #expect(settings(library, source.book)?.externalCoverBookmarkData == nil)
        #expect(library.layouts.records.anchors(for: coverFile.path)?.bookmarkData != nil)
        #expect(library.layouts.externalCoverPaths == [coverFile.path])
        let resolved = await library.layouts.resolvedExternalCoverURL(forBookID: source.book.id)
        #expect(resolved.map { PlaceKey($0) } == PlaceKey(coverFile))
    }

    @Test("以前の行の専用ファイルのブックマークは、解いたときに画像の記録(窓口 C)へ移り、行は画像のパスを持つ(2026-12-13)")
    func aLegacyExternalCoverMovesIntoTheRecordWhenResolved() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-external-legacy")
        defer { library.close() }
        let source = try await makeSource("layout-cover-external-legacy")
        let coverFile = source.temporary.file("cover.jpg")
        try Data("not really a jpeg".utf8).write(to: coverFile)
        // 以前の版が書いた行(列にブックマークを持ち、パスは無い)。
        library.layouts.setCoverPageKey(for: source.book, pageKey: source.keys[0], displayName: "001.jpg")
        let id = try #require(library.records.rows(BookLayoutRow.self, bookID: source.book.id).first?.id)
        let bookmark = try coverFile.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        library.records.update(BookLayoutRow.self, id: id) { row in
            row.coverPageKey = nil
            row.coverPageDisplayName = nil
            row.externalCoverBookmarkData = bookmark
            row.externalCoverFileName = "cover.jpg"
        }
        #expect(settings(library, source.book)?.hasCoverOverride == true)
        // 同じ画像を、別の本が先に記録している。
        let newer = try coverFile.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        library.layouts.records.register(
            coverFile.path, anchors: BookRowAnchors(bookmarkData: newer), owner: .externalCover, recording: .kept)

        let resolved = try #require(await library.layouts.resolvedExternalCoverURL(forBookID: source.book.id))
        #expect(PlaceKey(resolved) == PlaceKey(coverFile))
        let row = try #require(settings(library, source.book))
        #expect(row.externalCoverBookmarkData == nil)
        let path = try #require(row.externalCoverPath)
        #expect(library.layouts.records.anchors(for: path)?.bookmarkData == newer, "移し替えが新しい記録を上書きした")
        // 2 回目は記録から解く。
        #expect(await library.layouts.resolvedExternalCoverURL(forBookID: source.book.id).map { PlaceKey($0) } == PlaceKey(coverFile))
    }

    /// 2026-10-04 の監査 TW-14。以前は `try?` で捨て、画像として読めないファイルを選んでも何も起きず、何も知らせなかった。
    /// 知らせのアラートは SheetAndFeedbackPortTests.coverFileFailureIsReportedWithAnAlert が確かめる(答える役の無いここでは出ない)。
    @Test("カバーを選ぶ画面の「ファイルを選ぶ…」: 画像として読めないファイルは失敗を返して何も書かない。読める画像は表紙になる")
    func choosingAFileThatIsNotAnImageReportsFailure() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-file-failure")
        defer { library.close() }
        let source = try await makeSource("layout-cover-file-failure")
        let notAnImage = source.temporary.file("notes.jpg")
        try Data("not really a jpeg".utf8).write(to: notAnImage)
        let bookURL = source.book.sourceURL
        let controller = CoverOverrideController(
            target: .collectionCover, layoutStore: library.layouts, preferences: library.preferences, resolveURL: { _ in bookURL }
        )

        #expect(await controller.setCoverFile(forBookID: source.book.id, fileURL: notAnImage) == false)
        #expect(settings(library, source.book)?.shelfCoverImageFileName == nil)

        let image = source.temporary.file("book/001.jpg")
        #expect(await controller.setCoverFile(forBookID: source.book.id, fileURL: image))
        #expect(settings(library, source.book)?.shelfCoverImageFileName != nil)
    }

    /// 切り出し位置は「どの画像か」ではなく「その画像のどこを見せるか」なので、
    /// カバーを既定へ戻しても残る(LayoutStore.setCoverCropAnchor のコメント)。
    @Test("「カバーを既定に戻す」は、カバーの切り出し位置の指定まで消さない")
    func resettingTheCoverKeepsTheCropAnchor() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-anchor")
        defer { library.close() }
        let source = try await makeSource("layout-cover-anchor")

        library.layouts.setCoverPageKey(for: source.book, pageKey: source.keys[1], displayName: "002.jpg")
        library.layouts.setCoverCropAnchor(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL), anchor: .start
        )
        library.layouts.clearCoverOverride(forBookID: source.book.id)

        #expect(settings(library, source.book)?.coverPageKey == nil)
        #expect(settings(library, source.book)?.coverCropAnchor == .start)
    }

    @Test("「ライブラリに従う」のままの指定は、まだ一行も無い本に空の行を作らない")
    func settingTheInheritedAnchorDoesNotCreateARow() throws {
        let library = try InMemoryLibrary(label: "layout-cover-anchor-empty")
        defer { library.close() }
        let bookID = "/books/never-touched-\(UUID().uuidString).cbz"

        library.layouts.setCoverCropAnchor(forBookID: bookID, anchors: nil, anchor: nil)
        #expect(library.layouts.bookLayoutSettings(forBookID: bookID) == nil)

        library.layouts.setCoverCropAnchor(forBookID: bookID, anchors: nil, anchor: .center)
        #expect(library.layouts.bookLayoutSettings(forBookID: bookID)?.coverCropAnchor == .center)
    }

    /// 本を読み込まない版は差し替え検知の指紋を記録しない(ページ数が分からないため)。
    /// 中途半端な指紋を書いてしまうと、その本を次に開いたときに「差し替えられた」と
    /// 誤判定してレイアウトを捨てる提案が出る ―― それを踏まないことの確認。
    @Test("本を読み込まずに作った行は指紋を持たず、差し替え検知は判定しない")
    func theBookIDVariantDoesNotRecordAFingerprint() async throws {
        let library = try InMemoryLibrary(label: "layout-cover-fingerprint")
        defer { library.close() }
        let source = try await makeSource("layout-cover-fingerprint")

        library.layouts.setCoverCropAnchor(
            forBookID: source.book.id, anchors: .probe(source.book.sourceURL), anchor: .end
        )
        #expect(settings(library, source.book)?.recordedPageCount == nil)
        #expect(library.layouts.checkContentReplacement(book: source.book) == .unaffected)
    }

    // MARK: - 起動の表紙の元画像の掃除(段 3後 ―― 以前と同じ)

    @Test("表紙の画像の指定が 1 冊も無ければ、古い元画像は隔離される(表を読めたので。以前と同じ)")
    func sweepWithNoReferencesQuarantinesOldSources() async throws {
        let library = try InMemoryLibrary(label: "layout-sweep-no-refs")
        defer { library.close() }
        let store = library.layouts.coverSourceStore
        let orphan = try await store.store(imageData: PageImageFactory.jpeg(number: 1))
        let url = try #require(store.document(forFileName: orphan)).fileURLForTesting
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-2 * CollectionCoverSourceStore.recentFileGrace)], ofItemAtPath: url.path
        )

        let sweep = try #require(library.layouts.sweepOrphanedShelfCoverImages())
        await sweep.value

        #expect(!FileManager.default.fileExists(atPath: url.path))
        let quarantined = store.folder.url
            .appendingPathComponent(CollectionCoverSourceStore.quarantineFolderName)
            .appendingPathComponent(orphan)
        #expect(FileManager.default.fileExists(atPath: quarantined.path))
    }

    @Test("表紙の画像を差し替える・既定へ戻すと、前の画像の複製は行の保存の後で消え、保存できなかったら消えない(2026-12-17 のレビュー)")
    func replacedShelfCoverImagesAreRemovedOnlyAfterTheRowIsSaved() async throws {
        // nonisolated: 保存の失敗の問い合わせは実行者のキューの上で呼ばれる(既定のメインアクターのままだと CI の Xcode 26.6 が止める)。
        nonisolated final class SaveSwitch: @unchecked Sendable {
            private let lock = NSLock()
            private var failing = false
            var fails: Bool {
                get { lock.withLock { failing } }
                set { lock.withLock { failing = newValue } }
            }
        }
        let saves = SaveSwitch()
        let library = try InMemoryLibrary(label: "layout-shelf-cover-replace", faults: RecordFaults(failsSave: { saves.fails }))
        defer { library.close() }
        let store = library.layouts.coverSourceStore
        let book = "/架空/本.cbz"
        // 入れ子の関数の中の #require は、この版の Xcode が「throw が無い try」と見なして警告する(CI では誤り)ので、引数で受けて外で確かめる。
        func url(_ document: DocumentRef) -> URL { document.fileURLForTesting }

        _ = try await library.layouts.setShelfCoverImage(forBookID: book, anchors: nil, data: PageImageFactory.jpeg(number: 1))
        let first = url(try #require(library.layouts.shelfCoverImageFileName(forBookID: book).flatMap(store.document(forFileName:))))

        // 保存できない間は、差し替えても前の画像は残る(行はまだ前の画像を指している)。
        saves.fails = true
        _ = try await library.layouts.setShelfCoverImage(forBookID: book, anchors: nil, data: PageImageFactory.jpeg(number: 2))
        let second = url(try #require(library.layouts.shelfCoverImageFileName(forBookID: book).flatMap(store.document(forFileName:))))
        #expect(!library.records.waitForWrites())
        #expect(FileManager.default.fileExists(atPath: first.path), "保存できなかったのに前の画像を消した")

        // 保存できれば、既定へ戻した後に画像が消える。
        saves.fails = false
        library.layouts.clearShelfCover(forBookID: book)
        #expect(library.records.waitForWrites())
        #expect(await eventually { !FileManager.default.fileExists(atPath: second.path) })
        #expect(FileManager.default.fileExists(atPath: first.path), "保存できなかった回の画像は起動時の掃除に任せる")
    }

    // MARK: - 付け替えの更新日(段 R ―― 以前と同じ: 開いたときの付け替えは今にし、アプリの中の移動は進めない)

    private static let olderDate = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("開いたときに移動を見つけて付け替えると、本の設定の行の更新日が今になる(以前と同じ)")
    func reconcilingAMovedBookUpdatesTheDate() async throws {
        let library = try InMemoryLibrary(label: "layout-reconcile-date")
        defer { library.close() }
        let source = try await makeSource("layout-reconcile-date")
        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.reversed()))
        let id = try #require(library.records.rows(BookLayoutRow.self, bookID: source.book.id).first?.id)
        library.records.update(BookLayoutRow.self, id: id) { $0.updatedAt = Self.olderDate }

        let moved = source.temporary.file("moved")
        try FileManager.default.moveItem(at: source.book.sourceURL, to: moved)
        let reopened = try await FixtureBook.load(moved)
        let before = Date()
        #expect(library.layouts.reconcileBookIDIfMoved(book: reopened) == source.book.id)
        let relocated = try #require(library.layouts.bookLayoutSettings(forBookID: reopened.id))
        #expect(relocated.updatedAt >= before)
        #expect(try library.storeContext { try $0.fetch(FetchDescriptor<BookLayoutSettings>()).first?.updatedAt } ?? .distantPast >= before)
    }

    @Test("アプリの中の移動の付け替えでは、レイアウトの行の更新日は進まない(以前と同じ)")
    func inAppRelocationKeepsTheDate() throws {
        let library = try InMemoryLibrary(label: "layout-relocation-date")
        defer { library.close() }
        var row = BookLayoutRow(bookID: "/qooViewerTests/relocate/old.cbz")
        row.updatedAt = Self.olderDate
        library.records.insert(row, anchors: nil)
        let plan = BookRelocationPlan(
            bookIDs: ["/qooViewerTests/relocate/old.cbz": "/qooViewerTests/relocate/new.cbz"], locators: [:]
        )
        #expect(library.layouts.applyBookRelocation(plan) == 1)
        #expect(library.layouts.bookLayoutSettings(forBookID: "/qooViewerTests/relocate/new.cbz")?.updatedAt == Self.olderDate)
    }

    /// 待っている間に本が移った、という知らせを `work` の最初の待ちの間に出す。
    private func moving(_ old: String, to new: String, during work: @escaping @MainActor () async throws -> Void) async throws {
        var started = false
        let task = Task { started = true; try await work() }
        while !started { await Task.yield() }  // 待ち: 最初の待ちに入った直後を捉える(eventuallyHere の間隔では、その待ちが終わってしまう)
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))
        try await task.value
    }

    @Test("開いていない本へブックマークを足している間に本が移ったら、移った先の本に、移った先のページの鍵で書く")
    func bookmarksForUnopenedBooksFollowAMove() async throws {
        let library = try InMemoryLibrary(label: "bookmark-follow")
        defer { library.close() }
        let (old, new) = ("/架空/follow/棚", "/架空/moved/棚")
        try await moving(old, to: new) {
            _ = await library.bookmarks.addBookmark(
                toUnopenedBook: old, pageIndex: 0, pageKey: old + "/001.png", name: "Page 1",
                records: library.layouts.records, recording: { _ in .kept })
        }
        #expect(library.bookmarks.bookmarks(forBookID: old).isEmpty)
        #expect(library.bookmarks.bookmarks(forBookID: new).map(\.pageKey) == [new + "/001.png"])
    }

    @Test("コレクションへ足す材料を作っている間に本が移ったら、移った先の本で作り直す")
    func collectionAddsFollowAMove() async throws {
        let temporary = try TemporaryDirectory("collection-follow")
        let (old, new) = (temporary.file("a.cbz"), temporary.file("b.cbz"))
        for url in [old, new] { try Data("book".utf8).write(to: url) }
        var items: [CollectionStore.PendingItem] = []
        try await moving(old.path, to: new.path) { items = await CollectionStore.makePendingItems(for: [old]).items }
        #expect(items.map(\.url.lastPathComponent) == ["b.cbz"])
    }

    @Test("保存データを読み込んでいる間に本が移ったら、移った先の本に、移った先のページの鍵で書く")
    func importsFollowAMove() async throws {
        typealias Import = LibraryImportExportService
        let library = try InMemoryLibrary(label: "import-follow")
        defer { library.close() }
        let (old, new) = ("/架空/follow/棚", "/架空/moved/棚")
        let stores = library.stores
        var summary = Import.ImportSummary()
        let layout = ExportedBookLayoutEntry(
            bookID: old, layout: ExportedBookLayout(pageOrder: [old + "/002.png", old + "/001.png"]))
        let bookmark = ExportedBookmarkEntry(bookID: old, bookmarks: [ExportedBookmark(page: old + "/001.png", name: "一枚目")])
        let metadata = ExportedBookMetadataEntry(bookID: old, author: "", title: "題名", series: "", seriesIndex: "")
        let state = ExportedBookReadingState(
            bookID: old, lastPageIndex: 0, lastPageKey: old + "/001.png", displayMode: "", readingDirection: "", scalingMode: "",
            updatedAt: Self.olderDate)
        let steps: [@MainActor () async -> Void] = [
            { await Import.applyLayouts([layout], policy: .merge, stores: stores, cachesPageList: false, summary: &summary) },
            { await Import.applyBookmarks([bookmark], policy: .merge, stores: stores, cachesPageList: false, summary: &summary) },
            { await Import.applyMetadata([metadata], policy: .merge, stores: stores, summary: &summary) },
            { await Import.applyReadingStates([state], policy: .merge, stores: stores, summary: &summary) },
        ]
        for step in steps { try await moving(old, to: new, during: step) }
        #expect(library.layouts.bookLayoutSettings(forBookID: new)?.pageOrderOverride == [new + "/002.png", new + "/001.png"])
        #expect(library.bookmarks.bookmarks(forBookID: new).map(\.pageKey) == [new + "/001.png"])
        #expect(library.metadata.metadata(forBookID: new)?.title == "題名")
        let states = ReadingStates(records: library.records)
        #expect(states.entry(forBookID: new)?.row.lastPageKey == new + "/001.png")
        #expect(library.layouts.bookLayoutSettings(forBookID: old) == nil)
        #expect(library.bookmarks.bookmarks(forBookID: old).isEmpty)
        #expect(library.metadata.metadata(forBookID: old) == nil)
        #expect(states.entry(forBookID: old) == nil)
    }

    @Test("表紙の画像を保存している間に本が移ったら、移った先の本に書く")
    func coversFollowABookMovedWhileSaving() async throws {
        let library = try InMemoryLibrary(label: "cover-follow")
        defer { library.close() }
        let temporary = try TemporaryDirectory("cover-follow")
        let image = temporary.file("cover.png")
        try PageImageFactory.png(number: 1).write(to: image)
        let data = PageImageFactory.jpeg(number: 2)
        let layouts = library.layouts
        let writes: [@MainActor (String) async throws -> Void] = [
            { try await layouts.setExternalCover(forBookID: $0, anchors: nil, fileURL: image) },
            { try await layouts.setShelfCoverImage(forBookID: $0, anchors: nil, fileURL: image) },
            { _ = try await layouts.setShelfCoverImage(forBookID: $0, anchors: nil, data: data) },
        ]
        for (index, write) in writes.enumerated() {
            let (old, new) = ("/架空/follow/\(index).cbz", "/架空/moved/\(index).cbz")
            try await moving(old, to: new) { try await write(old) }
            #expect(layouts.bookLayoutSettings(forBookID: old) == nil)
            #expect(layouts.bookLayoutSettings(forBookID: new) != nil)
        }
        // 移った先がシークレットフォルダなら書かない(書く先の本で決める)。
        try await Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher(["/架空/秘密"])) {
            for (index, write) in writes.enumerated() {
                let (old, new) = ("/架空/follow/秘密\(index).cbz", "/架空/秘密/\(index).cbz")
                try await moving(old, to: new) { try await write(old) }
                #expect(layouts.bookLayoutSettings(forBookID: old) == nil)
                #expect(layouts.bookLayoutSettings(forBookID: new) == nil)
            }
        }
    }

    @Test("表紙の画像を保存している間に本がシークレットフォルダへ移ったら、今の表紙の画像を残し、作った複製を消す(2026-12-28 のレビュー)")
    func aCoverThatIsNotWrittenLeavesTheCurrentImage() async throws {
        let library = try InMemoryLibrary(label: "cover-not-written")
        defer { library.close() }
        let temporary = try TemporaryDirectory("cover-not-written")
        let image = temporary.file("cover.png")
        try PageImageFactory.png(number: 1).write(to: image)
        let layouts = library.layouts
        let writes: [@MainActor (String) async throws -> Bool] = [
            { try await layouts.setShelfCoverImage(forBookID: $0, anchors: nil, fileURL: image); return false },
            { try await layouts.setShelfCoverImage(forBookID: $0, anchors: nil, data: PageImageFactory.jpeg(number: 2)) != nil },
        ]
        for (index, write) in writes.enumerated() {
            let (old, new) = ("/架空/follow/\(index).cbz", "/架空/秘密/\(index).cbz")
            // シークレットフォルダにする前に付けた表紙(移った先の本の行)。
            _ = try await layouts.setShelfCoverImage(forBookID: new, anchors: nil, data: PageImageFactory.jpeg(number: 1))
            #expect(library.records.waitForWrites())
            let name = try #require(layouts.shelfCoverImageFileName(forBookID: new))
            let current = try #require(layouts.coverSourceStore.document(forFileName: name)).fileURLForTesting
            let folder = current.deletingLastPathComponent()
            let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            var isWritten = true
            try await Recording.$secretFoldersForTesting.withValue(SecretFolderStore.Matcher(["/架空/秘密"])) {
                try await moving(old, to: new) { isWritten = try await write(old) }
            }
            #expect(!isWritten)
            #expect(layouts.shelfCoverImageFileName(forBookID: new) == name)
            #expect(library.records.waitForWrites())
            #expect(await eventually { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) == before })
        }
    }
}

/// 通知の回数を数えるだけの箱。`NotificationCenter` のクロージャは `@Sendable` なので、
/// ローカルの `var` は捕まえられない。
private final class NotificationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        value += 1
    }
}
