import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// サイドパネル下段(本の中身ブラウザ)の状態(ViewModels/BookContentsBrowserState.swift)のうち、画像の行のクリックの解決。
///
/// 一覧は裏で作る(`reload`)ので、行が出そろうまで待つ。
@MainActor
struct BookContentsBrowserStateTests {
    /// 一覧に `names` の行がそろうまで待つ(裏の一覧の作り直しを待つ口が無いので、期限つきで見に行く)。
    private func waitForRows(_ browser: BookContentsBrowserState, _ names: Set<String>) async throws {
        _ = await eventuallyHere { names.isSubset(of: Set(browser.entries.map(\.displayName))) }
        try #require(names.isSubset(of: Set(browser.entries.map(\.displayName))), "一覧が出そろわなかった")
    }

    /// 2026-10-04 の監査 SP-4。以前は同じ「除外したページの行のクリック」が、フォルダの本では何もせず、本そのものの書庫では本を開き直し、
    /// 入れ子の書庫ではその書庫を一時コピーにして新しい本として開いていた(実測: 開いた本は古いブラウザが一時コピーを消して真っ黒になった)。
    @Test("除外したページの画像の行は、フォルダの本でも入れ子の書庫の中でも行き先が無い。今のページの行はそのページへ")
    func excludedPagesHaveNoDestinationAtAnyLevel() async throws {
        // フォルダの本。
        let temporary = try TemporaryDirectory("contents-excluded")
        let directory = temporary.file("book")
        try FixtureFolder.make(at: directory, pages: [
            .init("001.png", number: 1), .init("002.png", number: 2), .init("003.png", number: 3),
        ])
        let folderBook = try await FixtureBook.load(directory)
        let folderBrowser = try #require(await BookContentsBrowserState.make(book: folderBook))
        defer { folderBrowser.releaseResources() }
        try await waitForRows(folderBrowser, ["001.png", "002.png", "003.png"])
        let folderShown = folderBook.pages.filter { !$0.sortKey.hasSuffix("/002.png") }
        let excludedRow = try #require(folderBrowser.entries.first { $0.displayName == "002.png" })
        let keptRow = try #require(folderBrowser.entries.first { $0.displayName == "003.png" })
        #expect(folderBrowser.resolveImageClick(on: excludedRow, bookPages: folderShown) == .excludedPage)
        #expect(folderBrowser.isExcludedPage(excludedRow, bookPages: folderShown))
        #expect(folderBrowser.resolveImageClick(on: keptRow, bookPages: folderShown) == .jumpToPage(1))
        #expect(!folderBrowser.isExcludedPage(keptRow, bookPages: folderShown))

        // 書庫の中の書庫(実測した形)。
        let nestedBook = try await FixtureBook.load(fixture: "nested/nested-zip-in-zip.cbz")
        let nestedBrowser = try #require(await BookContentsBrowserState.make(book: nestedBook))
        defer { nestedBrowser.releaseResources() }
        try await waitForRows(nestedBrowser, ["ch01.cbz", "ch02.cbz"])
        let chapter = try #require(nestedBrowser.entries.first { $0.displayName == "ch01.cbz" })
        nestedBrowser.navigate(chapter)
        try await waitForRows(nestedBrowser, ["001.png", "002.png", "003.png"])
        let nestedShown = nestedBook.pages.filter { $0.sortKey != "ch01.cbz/002.png" }
        let nestedExcluded = try #require(nestedBrowser.entries.first { $0.matchKey == "ch01.cbz/002.png" })
        #expect(nestedBrowser.resolveImageClick(on: nestedExcluded, bookPages: nestedShown) == .excludedPage)
        #expect(nestedBrowser.isExcludedPage(nestedExcluded, bookPages: nestedShown))
        let nestedKept = try #require(nestedBrowser.entries.first { $0.matchKey == "ch01.cbz/003.png" })
        #expect(nestedBrowser.resolveImageClick(on: nestedKept, bookPages: nestedShown) == .jumpToPage(1))
    }

    /// 画面もこれを見て、作り始める前に下段の有無を決める(2026-12-28。StackNest の本は StackNestOpeningTests)。
    @Test("下段を出すのは、フォルダ(.epub という名でも)・書庫の本。PDF の本には出さない", arguments: [
        ("pdf/pdf-plain.pdf", false), ("nested/nested-zip-in-zip.cbz", true),
    ])
    func documentBooksHaveNoContents(fixture: String, isShown: Bool) async throws {
        #expect(BookContentsBrowserState.hasContents(try await FixtureBook.load(fixture: fixture)) == isShown)
        let temporary = try TemporaryDirectory("contents-named-epub")
        let folder = temporary.file("book.epub")
        try FixtureFolder.make(at: folder, pages: [.init("001.png", number: 1)])
        #expect(BookContentsBrowserState.hasContents(try await FixtureBook.load(folder)))
    }

    /// 本を替える間、手放した前の一覧をパネルに出しておく(2026-12-28)。押せなくするのは画面の側(SidePanelView)。
    @Test("手放した後も一覧の行と見出しは残り、並び・今のページを渡しても動かない")
    func aReleasedListingStaysVisible() async throws {
        let temporary = try TemporaryDirectory("contents-released")
        let directory = temporary.file("book")
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1), .init("002.png", number: 2)])
        let book = try await FixtureBook.load(directory)
        let browser = try #require(await BookContentsBrowserState.make(book: book))
        await browser.waitUntilListed()
        let rows = browser.entries
        #expect(rows.map(\.displayName) == ["001.png", "002.png"])
        browser.releaseResources()
        browser.pageOrder = [book.pages[1].sortKey: 0]
        browser.revealCurrentPage(sortKeys: [book.pages[1].sortKey])
        await browser.waitUntilListed()
        #expect(browser.entries == rows)
        #expect(browser.highlightedMatchKeys.isEmpty)
        #expect(!browser.isExcludedPage(rows[0], bookPages: []))

        // 章の中に居たら、見出し(章の名前)も残る ―― 消えると、残した一覧が 1 行ぶん上へずれる。続けて本を替えると 2 度手放される。
        let nested = try #require(await BookContentsBrowserState.make(book: try await FixtureBook.load(fixture: "nested/nested-zip-in-zip.cbz")))
        await nested.waitUntilListed()
        nested.navigate(try #require(nested.entries.first { $0.displayName == "ch01.cbz" }))
        await nested.waitUntilListed()
        try #require(nested.currentLocationName == "ch01.cbz")
        nested.releaseResources()
        nested.releaseResources()
        #expect(nested.currentLocationName == "ch01.cbz")
    }

    /// 2026-10-04 の監査 SP-6。以前は踏み込みの失敗も一覧の代わりに出すエラー文にしていて、階層は動いていないのに一覧が消え、
    /// ルートでは戻る手段が無かった。
    @Test("踏み込めない行(読めない EPUB)を押しても、一覧はそのまま残り、知らせだけが出る")
    func aFailedStepInKeepsTheListing() async throws {
        let temporary = try TemporaryDirectory("contents-step-in-failure")
        let root = try FixtureFolder.make(at: temporary.file("book"), pages: [.init("001.png", number: 1)])
        var builder = EpubFixtureBuilder.pages(2)
        builder.omitContainer = true
        try builder.write(to: root.appendingPathComponent("broken.epub"))
        let book = try await FixtureBook.load(root)
        let browser = try #require(FileSystem.onCurrentThread { BookContentsBrowserState(book: book, access: $0) })
        defer { browser.releaseResources() }
        await browser.waitUntilListed()
        let broken = try #require(browser.entries.first { $0.displayName == "broken.epub" && $0.navigateTarget != nil })
        let listed = browser.entries.map(\.displayName)

        browser.navigate(broken)
        await browser.waitUntilListed()
        #expect(browser.stepInFailure != nil, "失敗を知らせていない")
        #expect(browser.navigationErrorMessage == nil, "一覧をエラー文に置き換えた")
        #expect(browser.entries.map(\.displayName) == listed)
        #expect(!browser.canGoBack)
    }

    /// 2026-10-05 の監査(範囲外の指摘)。書庫・入れ子の書庫を開くこと・入れ子の書庫の書き出しは裏で行い、走っている間は入口が断る。
    @Test("入れ子の書庫を新しい本として開くための書き出しは裏で行い、済んだら知らせる。渡さなかった一時ファイルは手放すと消える")
    func nestedArchivesAreMaterializedInTheBackground() async throws {
        let nestedBook = try await FixtureBook.load(fixture: "nested/nested-zip-in-zip.cbz")
        // 1 章目のページを本のページから外す ―― その画像の行は「本のページでもない画像」になり、押すと章の書庫を新しい本として開く。
        var partial = nestedBook
        partial.pages = nestedBook.pages.filter { !$0.sortKey.hasPrefix("ch01.cbz/") }
        let browser = try #require(await BookContentsBrowserState.make(book: partial))
        try await waitForRows(browser, ["ch01.cbz", "ch02.cbz"])
        let chapter = try #require(browser.entries.first { $0.displayName == "ch01.cbz" })
        browser.navigate(chapter)
        // 開いている最中は、もう一度押しても重ねて開かない(reader を使う仕事は一度に 1 つ)。
        browser.navigate(chapter)
        try await waitForRows(browser, ["001.png"])
        #expect(browser.canGoBack)
        let image = try #require(browser.entries.first { $0.displayName == "001.png" })

        var materialized: URL?
        let result = browser.resolveImageClick(on: image, bookPages: partial.pages) { materialized = $0 }
        #expect(result == .materializingNewBook)
        // 書き出している間は、ほかの画像の行も受け付けない。
        #expect(browser.resolveImageClick(on: image, bookPages: partial.pages) == .unavailable)
        await browser.waitUntilListed()
        let url = try #require(materialized)
        #expect(FileSystem.isTemporaryItem(url))
        #expect(FileManager.default.fileExists(atPath: url.path))

        // 渡さなかった(開かなかった)一時ファイルは、ブラウザを手放すと消える。
        browser.releaseResources()
        _ = await eventuallyHere { !FileManager.default.fileExists(atPath: url.path) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// 2026-10-08 のユーザー提案。以前は踏み込んでも一覧が替わるだけで、ビューアは前のフォルダのページのままだった。
    @Test("踏み込んだフォルダの画像を表示するよう頼む。今のページがある階層・画像の無い階層・上へ・戻る・進むでは頼まない")
    func steppingIntoAnImageFolderAsksToShowItsFirstPage() async throws {
        let temporary = try TemporaryDirectory("contents-step-in-shows-page")
        var builder = ZipFixtureBuilder()
        for (index, path) in ["ch1/001.png", "ch1/002.png", "ch2/001.png", "ch2/002.png", "ch3/sub/001.png"].enumerated() {
            builder.add(path, PageImageFactory.data(number: UInt8(index + 1), fileExtension: "png"))
        }
        let url = temporary.file("book.cbz")
        try builder.write(to: url)
        let book = try await FixtureBook.load(url)
        // 2 章の 1 ページ目は除外してある ―― 飛ぶ先は除外していない最初のページ。
        let shown = book.pages.filter { $0.sortKey != "ch2/001.png" }
        let browser = try #require(await BookContentsBrowserState.make(book: book))
        defer { browser.releaseResources() }
        browser.pageOrder = Dictionary(uniqueKeysWithValues: shown.enumerated().map { ($1.sortKey, $0) })
        await browser.waitUntilListed()

        // 開いた時点: 1 章の 1 ページ目を表示していて、一覧は 1 章の中。上へ出ても頼まない。
        browser.revealCurrentPage(sortKeys: ["ch1/001.png"])
        await browser.waitUntilListed()
        #expect(browser.entries.map(\.matchKey).contains("ch1/002.png"))
        browser.goUp()
        await browser.waitUntilListed()
        #expect(browser.steppedInPageRequest == nil)

        func stepInto(_ name: String) async throws {
            let folder = try #require(browser.entries.first { $0.displayName == name && $0.isContainer })
            browser.navigate(folder)
            await browser.waitUntilListed()
        }

        // 2 章へ踏み込む → 2 章の(除外していない)最初のページを頼む。
        try await stepInto("ch2")
        let request = try #require(browser.steppedInPageRequest)
        #expect(request.matchKey == "ch2/002.png")
        #expect(browser.pageIndex(ofMatchKey: request.matchKey, in: shown) == 2)

        // 戻る・進むで 2 章へ来ても、頼み直さない。
        browser.goBack()
        await browser.waitUntilListed()
        browser.goForward()
        await browser.waitUntilListed()
        #expect(browser.steppedInPageRequest == request)

        // 今のページ(1 章)がある階層へ戻ってきただけなら頼まない。
        browser.goBack()
        await browser.waitUntilListed()
        try await stepInto("ch1")
        #expect(browser.steppedInPageRequest == request)

        // 直下に画像が無い(章を束ねるだけの)フォルダでは頼まない。
        browser.goBack()
        await browser.waitUntilListed()
        try await stepInto("ch3")
        #expect(browser.steppedInPageRequest == request)
    }

    @Test("踏み込んだ先は先頭から、戻る・進むは離れたときの一覧の位置から(2026-11-29)")
    func historyRestoresTheListPosition() async throws {
        // 実機で測った: 戻ると一覧が先頭から見え、離れたときの位置が失われていた。
        let temporary = try TemporaryDirectory("contents-history-scroll")
        var builder = ZipFixtureBuilder()
        for (index, path) in ["ch1/001.png", "ch2/001.png", "ch3/001.png"].enumerated() {
            builder.add(path, PageImageFactory.data(number: UInt8(index + 1), fileExtension: "png"))
        }
        let url = temporary.file("book.cbz")
        try builder.write(to: url)
        let book = try await FixtureBook.load(url)
        let browser = try #require(await BookContentsBrowserState.make(book: book))
        defer { browser.releaseResources() }
        browser.pageOrder = Dictionary(uniqueKeysWithValues: book.pages.enumerated().map { ($1.sortKey, $0) })
        await browser.waitUntilListed()
        let tracker = PanelListScrollTracker()
        browser.listScrollReporter = tracker
        func measure(offsetY: CGFloat) {
            // 1 行 20pt、見える高さ 20pt(1 行ぶん。3 行の一覧なら 40 まで動ける)。
            let rows = browser.entries.count
            _ = tracker.update(
                .init(offsetY: offsetY, visibleRect: CGRect(x: 0, y: offsetY, width: 200, height: 20),
                      contentHeight: CGFloat(rows) * 20),
                rowCount: rows
            )
        }
        #expect(browser.entries.count == 3)
        measure(offsetY: 40)

        let chapter = try #require(browser.entries.first { $0.displayName == "ch3" })
        browser.navigate(chapter)
        await browser.waitUntilListed()
        #expect(!browser.arrivalKeepsCentered)
        measure(offsetY: 40)
        #expect(browser.takeArrivalOffsetIfMeasured(using: tracker, rowCount: browser.entries.count) == 0)

        browser.goBack()
        await browser.waitUntilListed()
        measure(offsetY: 0)
        #expect(browser.takeArrivalOffsetIfMeasured(using: tracker, rowCount: browser.entries.count) == 40)
        #expect(!browser.hasPendingArrival)
        // 画面はその位置へ動かす(その実測が届いた)。
        measure(offsetY: 40)

        browser.goForward()
        await browser.waitUntilListed()
        measure(offsetY: 0)
        #expect(browser.takeArrivalOffsetIfMeasured(using: tracker, rowCount: browser.entries.count) == 0)
        browser.goUp()
        await browser.waitUntilListed()
        measure(offsetY: 0)
        #expect(browser.takeArrivalOffsetIfMeasured(using: tracker, rowCount: browser.entries.count) == 40)

        // 戻る・進むは「戻した位置で見えていなければ中央へ」(中央に保たない)。
        #expect(!browser.arrivalKeepsCentered)

        // ページ送りで別の階層へ移ったときは先頭から置き、今のページの行を中央に保つ(2026-11-29)。
        browser.revealCurrentPage(sortKeys: ["ch2/001.png"])
        await browser.waitUntilListed()
        #expect(browser.entries.map(\.matchKey).contains("ch2/001.png"))
        #expect(browser.arrivalKeepsCentered)
        measure(offsetY: 0)
        #expect(browser.takeArrivalOffsetIfMeasured(using: tracker, rowCount: browser.entries.count) == 0)
    }

    @Test("書庫を開いている最中に手放されたら、結果を当てずに捨てる")
    func releasingWhileOpeningDiscardsTheResult() async throws {
        let nestedBook = try await FixtureBook.load(fixture: "nested/nested-zip-in-zip.cbz")
        let browser = try #require(await BookContentsBrowserState.make(book: nestedBook))
        try await waitForRows(browser, ["ch01.cbz", "ch02.cbz"])
        let chapter = try #require(browser.entries.first { $0.displayName == "ch01.cbz" })
        browser.navigate(chapter)
        browser.releaseResources()
        await browser.waitUntilListed()
        #expect(browser.entries.map(\.displayName) == ["ch01.cbz", "ch02.cbz"], "手放した時点の一覧のまま")
        #expect(!browser.canGoBack)
    }
}
