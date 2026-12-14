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
            guard let bookID = notification.userInfo?["bookID"] as? String,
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
            guard notification.userInfo?["bookID"] as? String == notifiedPrefix else { return }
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
        #expect(library.layouts.records.anchorsNow(for: [coverFile.path])[coverFile.path]?.bookmarkData != nil)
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

        let resolved = try #require(await library.layouts.resolvedExternalCoverURL(forBookID: source.book.id))
        #expect(PlaceKey(resolved) == PlaceKey(coverFile))
        let row = try #require(settings(library, source.book))
        #expect(row.externalCoverBookmarkData == nil)
        let path = try #require(row.externalCoverPath)
        #expect(library.layouts.records.anchorsNow(for: [path])[path]?.bookmarkData != nil)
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

    // MARK: - 重なった行の選び方(I10)と付け替えの更新日(I11)

    // 重なった行は今のアプリでは作られない(`@Attribute(.unique)` を外す前後の名残 ―― PageLayoutOverride.swift)。ここではコンテキストへ
    // 直に入れて保存し、新しく作ったストアで読む(そういう保存データで起動したのと同じ)。入れる順を逆にした 2 通りで、フェッチの順に
    // 頼らず更新日で選んでいることを確かめる(2026-12-14、計画 docs/plans/db-commonization-plan-2026-12-14.md の段 3前)。

    private static let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
    private static let newerDate = Date(timeIntervalSince1970: 1_700_100_000)

    /// 行を入れて保存し、それを読む新しいストアを返す。
    private func storeReading(_ rows: [any PersistentModel], in library: InMemoryLibrary) throws -> LayoutStore {
        for row in rows { library.context.insert(row) }
        try library.context.save()
        // 行の窓口は表を最初に使うときに 1 度だけ読むので、ストアへ直に入れた行は新しい窓口に読ませる(重なった行は窓口の口からは
        // 作れない ―― 以前の版の行や、一意制約を外す前の不具合で残った行)。
        return LayoutStore(modelContext: library.context, rows: Records(modelContext: library.context))
    }

    private func overrideRows(_ library: InMemoryLibrary, bookID: String) throws -> [PageLayoutOverride] {
        try library.context.fetch(FetchDescriptor<PageLayoutOverride>()).filter { $0.bookID == bookID }
    }

    private func rotationRows(_ library: InMemoryLibrary, bookID: String) throws -> [PageRotationOverride] {
        try library.context.fetch(FetchDescriptor<PageRotationOverride>()).filter { $0.bookID == bookID }
    }

    @Test("本ごとの設定が重なっていたら更新日の新しい行を読み、書き込みもその行へ入る。重なった行は消えない", arguments: [false, true])
    func overlappingBookSettingsUseTheNewerRow(newerFirst: Bool) throws {
        let library = try InMemoryLibrary(label: "layout-overlap-settings")
        defer { library.close() }
        let bookID = "/qooViewerTests/overlap/book.cbz"
        let older = BookLayoutSettings(bookID: bookID)
        older.readingDirectionOverrideRaw = ReadingDirection.leftToRight.rawValue
        older.updatedAt = Self.olderDate
        let newer = BookLayoutSettings(bookID: bookID)
        newer.readingDirectionOverrideRaw = ReadingDirection.rightToLeft.rawValue
        newer.updatedAt = Self.newerDate
        let store = try storeReading(newerFirst ? [newer, older] : [older, newer], in: library)

        #expect(store.bookLayoutSettings(forBookID: bookID)?.readingDirectionOverride == .rightToLeft)
        store.setCoverCropAnchor(forBookID: bookID, anchors: nil, anchor: .center)
        #expect(newer.coverCropAnchorRaw == CoverCropAnchor.center.rawValue)
        #expect(older.coverCropAnchorRaw == nil)
        let rows = try library.context.fetch(FetchDescriptor<BookLayoutSettings>()).filter { $0.bookID == bookID }
        #expect(rows.count == 2)
    }

    @Test("同じページの見開きの指定が重なっていたら、読みも書きも更新日の新しい行。重なった行は消えない", arguments: [false, true])
    func overlappingPageStatesUseTheNewerRow(newerFirst: Bool) async throws {
        let library = try InMemoryLibrary(label: "layout-overlap-pages")
        defer { library.close() }
        let source = try await makeSource("layout-overlap-pages")
        let key = source.keys[0]
        let older = PageLayoutOverride(bookID: source.book.id, pageKey: key, state: .single)
        older.updatedAt = Self.olderDate
        let newer = PageLayoutOverride(bookID: source.book.id, pageKey: key, state: .spreadLeft)
        newer.updatedAt = Self.newerDate
        let other = PageLayoutOverride(bookID: source.book.id, pageKey: source.keys[1], state: .excluded)
        let store = try storeReading(newerFirst ? [newer, older, other] : [older, newer, other], in: library)

        let shown = store.pageOverrides(forBookID: source.book.id)
        #expect(shown.count == 2)
        #expect(shown.first { $0.pageKey == key }?.state == .spreadLeft)
        #expect(store.pageOverride(forBookID: source.book.id, pageKey: key)?.state == .spreadLeft)

        // 書いた値が、読む所(ビューアなどが辞書にする `pageOverrides`)に効く。
        store.setPageLayoutState(for: source.book, pageKey: key, state: .excluded)
        #expect(store.pageOverrides(forBookID: source.book.id).first { $0.pageKey == key }?.state == .excluded)
        #expect(newer.stateRaw == PageLayoutState.excluded.rawValue)
        #expect(older.stateRaw == PageLayoutState.single.rawValue)
        #expect(try overrideRows(library, bookID: source.book.id).count == 3)
    }

    @Test("同じページの画像の向きが重なっていたら、更新日の新しい行の値を読む", arguments: [false, true])
    func overlappingRotationsUseTheNewerRow(newerFirst: Bool) async throws {
        let library = try InMemoryLibrary(label: "layout-overlap-rotations")
        defer { library.close() }
        let source = try await makeSource("layout-overlap-rotations")
        let key = source.keys[0]
        let older = PageRotationOverride(bookID: source.book.id, pageKey: key, rotation: 90)
        older.updatedAt = Self.olderDate
        let newer = PageRotationOverride(bookID: source.book.id, pageKey: key, rotation: 180)
        newer.updatedAt = Self.newerDate
        let store = try storeReading(newerFirst ? [newer, older] : [older, newer], in: library)

        #expect(store.pageRotations(forBookID: source.book.id) == [key: 180])
        #expect(try rotationRows(library, bookID: source.book.id).count == 2)

        // 書くときは読みと同じ行を残して書き、ほかを消す(消すのは以前から)。
        store.setPageRotation(for: source.book, pageKey: key, rotation: 270)
        #expect(store.pageRotations(forBookID: source.book.id) == [key: 270])
        #expect(try rotationRows(library, bookID: source.book.id).map(\.rotation) == [270])
    }

    @Test("ページ単位の行を消す操作は、重なった行も残さない")
    func removingPageRowsRemovesOverlappingRowsToo() async throws {
        let library = try InMemoryLibrary(label: "layout-overlap-remove")
        defer { library.close() }
        let source = try await makeSource("layout-overlap-remove")
        let bookID = source.book.id
        let rows: [any PersistentModel] = [
            PageLayoutOverride(bookID: bookID, pageKey: source.keys[0], state: .single),
            PageLayoutOverride(bookID: bookID, pageKey: source.keys[0], state: .spreadLeft),
            PageLayoutOverride(bookID: bookID, pageKey: source.keys[1], state: .single),
            PageLayoutOverride(bookID: bookID, pageKey: source.keys[1], state: .excluded),
            PageRotationOverride(bookID: bookID, pageKey: source.keys[2], rotation: 90),
            PageRotationOverride(bookID: bookID, pageKey: source.keys[2], rotation: 180),
        ]
        let store = try storeReading(rows, in: library)

        // 並べ替えの片付け(1 ページ)。
        store.clearPageLayoutStates(for: source.book, pageKeys: [source.keys[0]])
        #expect(try overrideRows(library, bookID: bookID).map(\.pageKey) == [source.keys[1], source.keys[1]])

        // 保存データの削除(本ごと)。
        store.deleteLayoutRow(forBookID: bookID)
        #expect(try overrideRows(library, bookID: bookID).isEmpty)
        #expect(try rotationRows(library, bookID: bookID).isEmpty)
    }

    @Test("開いたときに移動を見つけて付け替えても、レイアウトの行の更新日は進まない")
    func reconcilingAMovedBookKeepsTheUpdateDate() async throws {
        let library = try InMemoryLibrary(label: "layout-reconcile-date")
        defer { library.close() }
        let source = try await makeSource("layout-reconcile-date")
        library.layouts.setPageOrderOverride(for: source.book, Array(source.keys.reversed()))
        let id = try #require(library.records.rows(BookLayoutRow.self, bookID: source.book.id).first?.id)
        library.records.update(BookLayoutRow.self, id: id) { $0.updatedAt = Self.olderDate }

        let moved = source.temporary.file("moved")
        try FileManager.default.moveItem(at: source.book.sourceURL, to: moved)
        let reopened = try await FixtureBook.load(moved)
        #expect(library.layouts.reconcileBookIDIfMoved(book: reopened) == source.book.id)
        let relocated = try #require(library.layouts.bookLayoutSettings(forBookID: reopened.id))
        #expect(relocated.updatedAt == Self.olderDate)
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
