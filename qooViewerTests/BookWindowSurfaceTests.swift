import AppKit
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// 本の種類 × 本が出る場所。どの種類の本でも、本のウインドウのそれぞれの場所に決まったものが出ること(2026-12-28)。
///
/// StackNest の本でサイドパネルの下段が出なくなる後退が 2 度あり(2026-10-18・2026-12-28)、どちらも部品の試験は通った。
@MainActor
@Suite(.serialized)
struct BookWindowSurfaceTests {
    enum Kind: String, CaseIterable, CustomTestStringConvertible {
        case folder, chapterFolder, folderNamedLikeEPUB, imageFile, zip, sevenZip, rar, nestedArchive, pdf, epub, stackNest

        var testDescription: String { rawValue }

        /// サイドパネルの下段(本の中身)に並ぶもの。nil なら下段を出さない(PDF・EPUB)。
        var contents: [String]? {
            switch self {
            case .folder, .folderNamedLikeEPUB: ["p1.png", "p2.png", "p3.png"]
            case .imageFile: ["p2.png"]
            // 今のページのある階層を見せる。
            case .chapterFolder: ["c1", "p1.png", "p2.png"]
            case .zip: ["cover.png", "vol1", "vol2"]
            case .sevenZip, .rar: ["001.png", "002.png", "003.png", "004.png", "005.png"]
            case .nestedArchive: ["ch01.cbz", "001.png", "002.png", "003.png"]
            case .stackNest: ["000000.jpg", "000001.jpg", "000002.jpg", "000003.jpg"]
            case .pdf, .epub: nil
            }
        }

        var pageCount: Int {
            switch self {
            case .folder, .folderNamedLikeEPUB, .pdf: 3
            case .imageFile: 1
            case .chapterFolder, .stackNest: 4
            case .zip, .sevenZip, .rar: 5
            case .nestedArchive: 6
            case .epub: 2
            }
        }

        /// ファイルの場所のある本(StackNest の本は Finder に見せられない)。
        var hasLocation: Bool { self != .stackNest }
    }

    /// 本 1 冊と、終わったら片付けるもの。
    final class Book {
        let url: URL
        private let stackNest: StackNestTestBook?

        init(_ kind: Kind, in temporary: TemporaryDirectory) throws {
            var stackNest: StackNestTestBook?
            func folder(_ name: String, _ pages: [String]) throws -> URL {
                try FixtureFolder.make(at: temporary.file("books/\(name)"), pages: pages.enumerated().map {
                    .init($0.element, number: UInt8($0.offset + 1))
                })
            }
            switch kind {
            case .folder: url = try folder("Plain Folder", ["p1.png", "p2.png", "p3.png"])
            case .folderNamedLikeEPUB: url = try folder("Folder.epub", ["p1.png", "p2.png", "p3.png"])
            case .chapterFolder: url = try folder("Chapters", ["c1/p1.png", "c1/p2.png", "c2/p1.png", "c2/p2.png"])
            case .imageFile: url = try folder("Images", ["p1.png", "p2.png"]).appendingPathComponent("p2.png")
            case .zip: url = Fixtures.url("zip/zip-zipcli.cbz")
            case .sevenZip: url = Fixtures.url("7z/7z-solid.cb7")
            case .rar: url = Fixtures.url("rar/rar-solid.cbr")
            case .nestedArchive: url = Fixtures.url("nested/nested-zip-in-zip.cbz")
            case .pdf: url = Fixtures.url("pdf/pdf-plain.pdf")
            case .epub:
                url = temporary.file("Sample.epub")
                try EpubFixtureBuilder.pages(2).write(to: url)
            case .stackNest:
                let book = try StackNestTestBook(pageCount: 4, title: "Reference Title")
                stackNest = book
                url = book.referenceURL
            }
            self.stackNest = stackNest
        }

        func close() { stackNest?.close() }
    }

    private func withBook(
        _ kind: Kind, configure: (AppStoresHarness) throws -> Void = { _ in }, _ body: (WindowHarness) async throws -> Void
    ) async throws {
        let harness = try await WindowHarness.openBookWindow(label: "surface-\(kind.rawValue)", configure: configure)
        defer { harness.close() }
        let book = try Book(kind, in: harness.app.temporary)
        defer { book.close() }
        try await harness.open(book.url)
        try await body(harness)
    }

    @Test("サイドパネルのブラウザ: 下段に本の中身が並ぶ(PDF・EPUB には無い)。上段は本のあるフォルダ、場所の無い本では理由", arguments: Kind.allCases)
    func browserMode(kind: Kind) async throws {
        try await withBook(kind) { window in
            // 下段の印は、除外したページの行き先のボタンではなく「上へ」が 2 つ(上段と下段)あること。
            @MainActor func hasContents(_ screen: [WindowHarness.Element]) -> Bool {
                screen.buttonCount("Enclosing Folder") == 2
            }
            if let contents = kind.contents {
                try await window.waitForScreen("下段に \(contents) が並ばない") { hasContents($0) && Set(contents).isSubset(of: $0.texts) }
            } else {
                try await window.waitForScreen("上段の一覧が出ない") { $0.texts.contains(window.state.currentBook!.sourceURL.lastPathComponent) }
                #expect(!hasContents(window.screen()))
            }
            if kind.hasLocation {
                let folder = try #require(window.state.currentBook).sourceURL.deletingLastPathComponent().lastPathComponent
                try await window.waitForTexts(folder)
            } else {
                try await window.waitForTexts("A book from StackNest has no folder that qooViewer can open.")
            }
        }
    }

    @Test("開き直しの券が付いた StackNest の本は、履歴に題名と「StackNest」のバッジで載る。サイドパネルにも履歴の削除の一覧にも、記録の鍵は出ない")
    func historyShowsTitlesOfHandedOverBooks() async throws {
        let window = try await WindowHarness.openBookWindow(label: "surface-handed-over") { $0.stores.preferences.sidePanelMode = .history }
        defer { window.close() }
        let book = try StackNestTestBook(pageCount: 4)
        defer { book.close() }
        book.server.setBookIdentity("identity-surface")
        try book.writeReference(pageCount: 4, startPage: 0, carriesReopenTicket: true)
        try await window.open(book.referenceURL)
        await window.stores.recentFiles.waitForPendingRecords()
        #expect(window.stores.recentFiles.entries.map(\.path) == ["stacknest:identity-surface"])
        try await window.waitForScreen("履歴に題名が出ない") { screen in
            screen.texts.contains("Reference Title") && screen.texts.contains("StackNest")
                && !screen.texts.contains { $0.contains("identity-surface") }
        }
        window.show(HistoryCleanupWindow().ownsDataUndoStack())
        try await window.waitForScreen("履歴の削除の一覧に題名が出ない") { screen in
            screen.texts.contains("1 of 1 books shown") && screen.texts.contains("Reference Title") && screen.texts.contains("StackNest")
                && !screen.texts.contains { $0.contains("identity-surface") }
        }
    }

    @Test("サイドパネルのほかのモード・ツールバー・ページ一覧・題", arguments: Kind.allCases)
    func otherSurfaces(kind: Kind) async throws {
        try await withBook(kind, configure: { $0.stores.preferences.sidePanelMode = .pages }) { window in
            let book = try #require(window.state.currentBook)
            let isRecorded = window.state.recording(forBookID: book.id) == .kept
            // 記録を残さないのは、StackNest の本と、画像だけを開いた本。
            #expect(isRecorded == ![.stackNest, .imageFile].contains(kind))
            // ツールバー。書き込む項目は、記録を残す本でだけ押せる。
            try await window.waitForTexts("(1 / \(kind.pageCount))", "1 / \(kind.pageCount)")
            try await window.waitForScreen("ツールバーの押せるものが違う") { screen in
                // EPUB は、目次が取り込まれると 1 ページ目がブックマーク済みになる。
                (screen.button("Add This Page to Bookmarks") ?? screen.button("Remove This Page from Bookmarks"))?.isEnabled == isRecorded
                    && ["Next Book", "Previous Book"].allSatisfy { screen.button($0)?.isEnabled == kind.hasLocation }
            }
            #expect(await eventuallyHere { window.window.title == (kind == .stackNest ? "(StackNest) Reference Title" : book.sourceURL.lastPathComponent) })
            // ページのモード: 全ページの番号が並ぶ。
            try await window.waitForScreen("ページが並ばない") { screen in
                (1...kind.pageCount).allSatisfy { number in screen.contains { $0.role == kAXStaticTextRole && $0.text == "\(number)" } }
            }
            // 履歴のモード: 記録を残す本だけが載る(空なら空の文)。
            await window.stores.recentFiles.waitForPendingRecords()
            #expect(window.stores.recentFiles.entries.isEmpty == !isRecorded)
            window.preferences.sidePanelMode = .history
            try await window.waitForScreen("履歴が合わない") {
                $0.texts.contains("(No Recent Files)") == !isRecorded && (kind != .zip || $0.texts.contains("CBZ"))
            }
            // ブックマークのモード(この EPUB の目次は、開いたときにブックマークへ取り込まれる)。
            window.preferences.sidePanelMode = .bookmarks
            try await window.waitForTexts(kind == .epub ? "第1章" : "(No Bookmarks)")
            // リソースのモード。
            window.preferences.sidePanelMode = .resources
            try await window.waitForTexts("Memory Breakdown")
            // ページ一覧: 全ページの枠が並び、押すとそのページへ移って閉じる。
            try await window.press("Show Page Grid")
            try await window.waitForScreen("ページ一覧が出ない") { screen in
                screen.contains { $0.text.hasPrefix("Page List (Total \(kind.pageCount) page") }
                    && (1...kind.pageCount).allSatisfy { screen.button("\($0)") != nil }
            }
            try await window.press("\(kind.pageCount)")
            try await window.waitForScreen("ページ一覧から移らない") { screen in
                window.state.currentVisiblePageSortKeys.contains(window.state.currentBookPages[kind.pageCount - 1].sortKey)
            }
        }
    }
}
