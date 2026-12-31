import Foundation
import StackNestViewerKit
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// StackNest の本の画面の決まり(タイトル・知らせ・置き場所の無い本の淡色・端のページのシート・終了時の送り切り)。
/// 見た目そのものは実機で確かめる(.claude/skills/drive-app/references/stacknest.md)。ここは、画面が使う判定を押さえる。
@MainActor
struct StackNestUIRulesTests {
    @Test("タイトル: StackNest の本は「(StackNest) 題名」、シークレットウインドウでは「(シークレット) (StackNest) 題名」、ふつうの本はそのまま")
    func windowTitle() async throws {
        let fixture = try StackNestTestBook(pageCount: 3)
        defer { fixture.close() }
        let suite = PreferencesSuite(label: "stacknest-title")
        let preferences = suite.makePreferences()
        let book = try await FixtureBook.load(fixture.referenceURL)
        let stackNest = preferences.effectiveLocale.text("(%@) %@", "StackNest", "Base")
        #expect(ContentView.bookWindowTitle(base: "Base", book: book, isPrivateWindow: false, preferences: preferences) == stackNest)
        #expect(stackNest.hasSuffix("Base") && stackNest.contains("StackNest"))
        // シークレットの印が外側(先頭)、StackNest の印がその内側。
        #expect(ContentView.bookWindowTitle(base: "Base", book: book, isPrivateWindow: true, preferences: preferences)
            == preferences.privateWindowTitle(for: stackNest))
        var plain = book
        plain.stackNestReference = nil
        #expect(ContentView.bookWindowTitle(base: "Base", book: plain, isPrivateWindow: false, preferences: preferences) == "Base")
        #expect(ContentView.bookWindowTitle(base: "Base", book: nil, isPrivateWindow: false, preferences: preferences) == "Base")
        withExtendedLifetime(preferences) {}
    }

    @Test("出たときの知らせの理由: 同一性の付かない StackNest の本は渡したアプリの名前で、同一性の付く本・ふつうの本・本が無いときは知らせない")
    func noRecordReason() async throws {
        let fixture = try StackNestTestBook(pageCount: 3)
        defer { fixture.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        #expect(NoRecordReason(shown: book) == .handedOver("StackNest"))
        var secretStackNest = book
        secretStackNest.isInSecretFolder = true
        #expect(NoRecordReason(shown: secretStackNest) == .handedOver("StackNest"))
        // 同一性の付く本は記録を残す本なので、知らせない(2026-12-21)。
        fixture.server.setBookIdentity("identity-1")
        let identified = try await FixtureBook.load(fixture.referenceURL)
        #expect(identified.id == "stacknest:identity-1")
        #expect(NoRecordReason(shown: identified) == nil)
        var secret = book
        secret.stackNestReference = nil
        secret.isInSecretFolder = true
        #expect(NoRecordReason(shown: secret) == .secretFolder)
        var plain = book
        plain.stackNestReference = nil
        #expect(NoRecordReason(shown: plain) == nil)
        #expect(NoRecordReason(shown: nil) == nil)
    }

    @Test("記録しない操作の知らせ: StackNest の本はその本の文言、シークレットウインドウではシークレットウインドウの文言")
    func nothingIsRecordedNotice() async throws {
        let fixture = try StackNestTestBook(pageCount: 3)
        defer { fixture.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        let locale = Locale(identifier: "en")
        #expect(ViewerView.nothingIsRecordedNotice(isPrivateWindow: false, book: book, locale: locale)
            == locale.text("Nothing is saved for books from %@.", "StackNest"))
        #expect(ViewerView.nothingIsRecordedNotice(isPrivateWindow: true, book: book, locale: locale)
            == locale.text("Nothing is saved in a private window."))
    }

    @Test("置き場所の無い本か: 本の受け渡しの間は、画面に出ている本(MenuCheckmarkState.shownBook)で答える")
    func lacksBrowsableLocationFollowsTheShownBook() async throws {
        let fixture = try StackNestTestBook(pageCount: 3)
        defer { fixture.close() }
        let book = try await FixtureBook.load(fixture.referenceURL)
        let state = AppState(isPrivateWindow: false, usesPageListCache: false)
        #expect(!state.lacksBrowsableLocation())
        // 画面にはまだ StackNest の本が出ている(currentBook は替わっていない・次の本の読み込み中)。
        state.updateMenu { $0.shownBook = MenuShownBook(book) }
        #expect(state.lacksBrowsableLocation())
        #expect(state.lacksBrowsableLocation(fixture.referenceURL))
        // ほかの本の URL を名指ししたら、その本ではない。
        #expect(!state.lacksBrowsableLocation(fixture.temporary.file("Other.cbz")))
        #expect(!book.hasBrowsableLocation)
    }

    @Test("端のページの「毎回確認」: 前の本・次の本へ移る選択肢だけが、置き場所の無い本で淡色になる")
    func boundaryChoicesThatOpenAdjacentBooks() {
        #expect(FirstPageBehavior.promptChoices.filter(\.opensAdjacentBook) == [.previousBookLastPage, .previousBook])
        #expect(LastPageBehavior.promptChoices.filter(\.opensAdjacentBook) == [.nextBookFirstPage, .nextBook])
        #expect(!FirstPageBehavior.loop.opensAdjacentBook)
        #expect(!LastPageBehavior.returnToWelcome.opensAdjacentBook)
    }

    @Test("終了時の送り切り: 本を閉じた直後で、閉じたときの送信がまだ届いていなければ、終了でもその送信を待つ")
    func quitFlushCoversJustClosedBooks() async throws {
        let fixture = try StackNestTestBook(pageCount: 6, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        // まとめ待ちは試験の間に来ない時間にする(閉じるまでの間にまとめ待ちが先に送らない ―― 要求 Q48)。
        harness.stackNestProgressTiming = ViewerHarness.neverBatches
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        viewer.jump(toPageIndex: 4)
        await viewer.settle()
        // 役は試験の側で持たない(閉じた後に役を生かしているのが役自身であることも見るため)。
        #expect(viewer.stackNestProgress?.hasUnsentWork == true)
        // 書き戻しの応答を止めたまま本を閉じる(閉じたときの送信が飛んだまま。役は送り終えるまで自分を保ち、登録簿に残る)。
        let held = fixture.server.gate(.progress)
        viewer.releaseResources()
        #expect(await FileSystem.run { _ in held.waitForArrival() })
        // 応答はメインの外から流す(送り切りはメインで待つ)。流すのは送り切りを呼ぶ直前の合図の後(時間では決めない ―― 要求 Q48。
        // 以前は 0.3 秒後に流し、待った時間が 250 ミリ秒以上 3 秒未満かで見ていた。負荷で送り切りより先に流れると、送信が終わって
        // 役が空になり 0 が返って誤って落ちえた)。合図から送り切りが役の仕事を受け取るまではメインアクターの上の続きの処理で、送信の
        // 終わりを役へ反映する処理(メインアクター)は間に入れない。だから流すのが早くても、送り切りは必ず「飛んでいる送信」を受け取る。
        // 1 は、閉じた直後の役が登録簿に残り、送り切りがその送信を受け取って待ったこと(待ち方そのもの ―― 終わりまで待つ ―― は部品の
        // 試験が押さえる)。
        let flushing = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            flushing.wait()
            held.open()
        }
        flushing.signal()
        #expect(harness.stackNestProgressRegistry.flushAllBlocking(timeout: TestPatience.condition) == 1)
        #expect(fixture.progressPages == [4])
    }
}
