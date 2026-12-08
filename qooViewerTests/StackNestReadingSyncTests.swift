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
        viewer.flushPendingSave()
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
        // まとめ待ちを試験の待ちの上限より長くする: 閉じたことが送らせていなければ、待つ間に送られることは無い。
        // 以前はページを動かしてから送り終わるまでを時計で測り(2 秒未満)、並行実行の重さで描画の待ちが延びて外れた
        // (2026-12-08、3.9 秒。CLAUDE.md「テストは時間ではなく条件を待つ」)。
        var timing = StackNestProgressReporter.Timing()
        timing.debounce = TestPatience.condition * 4
        timing.maxWait = TestPatience.condition * 4
        harness.stackNestProgressTiming = timing
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        viewer.jump(toPageIndex: 2)
        await viewer.settle()
        let progress = try #require(viewer.stackNestProgress)
        // まとめ待ちの間に閉じる。
        #expect(fixture.progressPages.isEmpty)
        #expect(progress.hasUnsentWork)
        viewer.releaseResources()
        // 閉じたこと自体が送った(まとめ待ちは試験の待ちより長いので、閉じたのでなければここで送られていない)。
        #expect(await eventuallyHere { fixture.progressPages == [2] && !progress.hasUnsentWork }, "閉じても送らなかった")
        #expect(fixture.progressPages == [2])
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
        viewer.flushPendingSave()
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
        viewer.flushPendingSave()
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

/// 終了のときの送り切り(部品 0.2.0 の `StackNestProgressRegistry.flushAllBlocking`。AppDelegate が `shared` に対して呼ぶ)。
/// 部品の役そのものの振る舞いは部品の試験が押さえる。ここは、ビューアの役がその登録簿に載り、メインで待っても送り切れることを見る。
@MainActor
struct StackNestQuitFlushTests {
    @Test("終了のときは、送っていない位置をメインキューを使わずに送り切る(メインの仕事の中から呼んでも止まらない)")
    func flushesWithoutTheMainQueue() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        // まとめ待ちを試験の待ちより長くする(既定の 3 秒だと、重いときは settle の間にまとめの終わりで送られ、前提が崩れる)。
        var timing = StackNestProgressReporter.Timing()
        timing.debounce = TestPatience.condition * 4
        timing.maxWait = TestPatience.condition * 4
        harness.stackNestProgressTiming = timing
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let progress = try #require(viewer.stackNestProgress)
        viewer.jump(toPageIndex: 3)
        await viewer.settle()
        #expect(progress.hasUnsentWork)
        #expect(fixture.progressPages.isEmpty)
        // このテストはメインアクター(= メインキューの仕事)の上: ここで待つ作りなら、送りがメインを要るときに止まる。
        // 時計では測らない(2026-12-08 ―― 並行実行の重さで外れる形だった)。送りがメインを要る作りなら、待ちが上限で切れて戻った
        // 時点ではまだ送られていない(メインはここで塞がっている)ので、戻った直後に送り終わっていることがメインを使わない証拠になる。
        #expect(harness.stackNestProgressRegistry.flushAllBlocking(timeout: TestPatience.condition) == 1)
        #expect(fixture.progressPages == [3])
        // 送り切りへ渡した役は、以後は送らない(送るものが無いので待たずに 0 を返す)。
        #expect(!progress.hasUnsentWork)
        #expect(harness.stackNestProgressRegistry.flushAllBlocking(timeout: TestPatience.condition) == 0)
    }
}
