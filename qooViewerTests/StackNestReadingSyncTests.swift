import Combine
import Foundation
import StackNestViewerKit
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// ビューアからの書き戻し(StackNestViewerKit の StackNestProgressReporter)。番号は StackNest の番号・シークレットウインドウでは
/// 送らない・閉じるときに待たずに送る・失敗の知らせ。まとめ待ち・1 件ずつ・恒久的な失敗で止まる・終了時の送り切りといった役
/// そのものの振る舞いは部品の試験が押さえる。
@MainActor
struct StackNestReadingSyncTests {
    @Test("書き戻すのは今の並びの位置ではなく、ページの名前が持つ StackNest の番号(鍵と名乗りを付けて POST)")
    func progressUsesStackNestPageNumbers() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 3)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        // StackNest の 0 番を除外する。今の並びの 0 番目は StackNest の 1 番になる。
        harness.library.layouts.setPageLayoutState(for: book, pageKey: book.pages[0].sortKey, state: .excluded)
        let viewer = await harness.openInWindow(book)
        #expect(viewer.book.pages[viewer.currentIndex].sortKey == "000003.jpg")
        viewer.jump(toPageIndex: 0)
        await viewer.settle()
        viewer.closeReadingSync()
        await viewer.stackNestProgress?.waitUntilIdle()
        #expect(fixture.progressPages == [1])
        let post = try #require(fixture.requests.last { $0.route == .progress })
        #expect(post.method == "POST")
        #expect(post.carriesExpectedToken)
        #expect(post.viewerHeader == StackNestViewerIdentification.forMainBundle(format: 1).headerValue)
    }

    @Test("本を閉じる(releaseResources)と、まとめ待ち(3 秒)を待たずに位置を送る")
    func closingSendsThePendingPage() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        // まとめ待ちは試験の間に来ない時間にする。届いたなら、閉じたこと自体が送った(時間では見分けない ―― 要求 Q48。以前は
        // 「3 秒未満で届いた」で見分け、並行の全体テストでまとめ待ちが先に送って落ちた)。
        harness.stackNestProgressTiming = ViewerHarness.neverBatches
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        let progress = try #require(viewer.stackNestProgress)
        #expect(fixture.progressPages.isEmpty)
        #expect(progress.hasUnsentWork)
        viewer.releaseResources()
        // 閉じても送らない作りなら、まとめ待ちが来ないので届かず、見張り(TestPatience.condition)で落ちる。
        try #require(await eventually { fixture.progressPages == [2] })
        // 届いたと記録されるのはサーバが受けた時で、役が送り終えるのは応答が戻った後。その間を待つ(2026-12-24、CI の macOS 26 で落ちた)。
        await progress.waitUntilIdle()
        #expect(!progress.hasUnsentWork)
    }

    @Test("シークレットウインドウでは書き戻さない(ページは同じセッションで読む)")
    func privateWindowsDoNotWriteBack() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL), isPrivateWindow: true)
        #expect(viewer.stackNestProgress == nil)
        #expect(viewer.stackNestBook != nil)
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        viewer.closeReadingSync()
        #expect(fixture.progressPages.isEmpty)
    }

    @Test("書き戻しが 401 で失敗したら、読書は続けたまま「StackNest から開き直して」を表示言語で知らせる")
    func failureIsShownAsANotice() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        fixture.server.respond(.progress, with: .status(401))
        let harness = try ViewerHarness()
        defer { harness.close() }
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        viewer.jump(toPageIndex: 1)
        await viewer.settle()
        viewer.closeReadingSync()
        await viewer.stackNestProgress?.waitUntilIdle()
        #expect(
            viewer.stackNestNotice?.message
                == StackNestText.message(for: StackNestViewerError(.unauthorized), locale: harness.preferences.effectiveLocale)
        )
        #expect(viewer.currentIndex == 1)
    }

    @Test("開いたままの本を StackNest が開き直したら(同じパス・新しい鍵)、新しく開いたビューアは新しい鍵で読み、古いビューアは古いまま")
    func reopenedReferenceGetsANewSession() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        let first = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let firstBook = try #require(first.stackNestBook)
        try fixture.writeReference(token: "renewed-token-0123456789", pageCount: 6, startPage: 2)
        let second = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let secondBook = try #require(second.stackNestBook)
        #expect(secondBook !== firstBook)
        #expect(secondBook.reference.token == "renewed-token-0123456789")
        #expect(firstBook.reference.token == StackNestTestBook.token)
        // 新しいビューアの要求(開いた後のページ)は新しい鍵を持つ(見立ては新しい鍵を期待している)。
        second.jump(toPageIndex: 4)
        await second.settle()
        let page = try #require(fixture.requests.last { $0.route == .page(4) })
        #expect(page.carriesExpectedToken)
    }

    @Test("ビューアのページの reader と書き戻しの役は、同じセッションを使う(開いている間はビューアが持つ)")
    func viewerHoldsTheSharedSession() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let held = try #require(viewer.stackNestBook)
        let reader = try StackNestReferenceReader(referenceFileURL: fixture.referenceURL)
        #expect(reader.book === held)
    }
}

/// 終了の前に、送っていない読書位置を送り終える(`RunningWorkRegistry.sendsNow`)。
@MainActor
struct StackNestQuitFlushTests {
    @Test("終了を頼まれたら、まとめ待ちの途中の位置を送り終えるまで数え、終了をやめた後も続きを送る")
    func sendsUnsentPagesBeforeQuitting() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        // まとめ待ちは試験の間に来ない時間にする(送ったかを、時間ではなく届いたかで見る ―― 要求 Q48)。
        harness.stackNestProgressTiming = ViewerHarness.neverBatches
        let saves = RunningWorkRegistry()
        try await RunningWorkRegistry.$current.withValue(saves) {
            let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
            for page in [3, 5] {
                viewer.jump(toPageIndex: page)
                await viewer.settle()
                #expect(viewer.stackNestProgress?.hasUnsentWork == true)
                #expect(fixture.progressPages.last != page)
                saves.sendsNow.send()
                #expect(saves.isRunning(.save))
                await saves.waitUntilIdle(.save)
                #expect(fixture.progressPages.last == page)
            }
            // 送るものが無ければ数えない。
            saves.sendsNow.send()
            #expect(!saves.isRunning(.save))
        }
    }

    @Test("送れずに残った位置は、終了を頼まれたときにもう 1 度送る。また送れなくても、待ちは終わる")
    func sendsThePageThatFailedEarlierBeforeQuitting() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.stackNestProgressTiming = ViewerHarness.neverBatches
        let saves = RunningWorkRegistry()
        try await RunningWorkRegistry.$current.withValue(saves) {
            let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
            fixture.server.respond(.progress, with: .status(500))
            viewer.jump(toPageIndex: 3)
            await viewer.settle()
            for tries in 1...3 {
                if tries == 3 { fixture.server.respond(.progress, with: .status(200)) }
                saves.sendsNow.send()
                #expect(saves.isRunning(.save))
                await saves.waitUntilIdle(.save)
                #expect(fixture.server.requestCount(.progress) == tries)
                #expect(viewer.stackNestProgress?.hasUnsentWork == (tries < 3))
            }
        }
    }
}
