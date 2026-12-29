import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// サイドパネル上段(フォルダブラウザ)の閲覧状態(ViewModels/SidePanelBrowserState.swift)。
///
/// 見るのは**状態機械の部分** ―― 履歴スタック、上へ移動、本を開いたときの再アンカー、
/// そして読み込みの結果(一覧・「直下に画像があるか」・アクセス権が要るか)。
/// `NSOpenPanel` を出す `requestFolderAccess()` と `NSWorkspace` を叩く `SidePanelView.folderSection` は
/// 実機側(docs/13 の「実機に残すもの」)。
///
/// 読み込みの待ち合わせは `reloadTask`(テストのための口)。**時間で待たないこと。**
@MainActor
struct SidePanelBrowserStateTests {
    private struct Fixture {
        let temporary: TemporaryDirectory
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let state = SidePanelBrowserState()
        /// `root/inner/leaf` の 3 階層と、`root/images`(画像だけが入るフォルダ)。
        let root: URL
        let inner: URL
        let leaf: URL
        let images: URL

        init(_ label: String) throws {
            temporary = try TemporaryDirectory(label)
            suite = PreferencesSuite(label: label)
            preferences = suite.makePreferences()
            root = try temporary.directory("root")
            inner = try temporary.directory("root/inner")
            leaf = try temporary.directory("root/inner/leaf")
            // フォルダとして作る(末尾に `/` の付く形)。`deletingLastPathComponent()` が返す
            // 親フォルダの URL と、そのまま `==` で比べられるようにするため。
            images = try temporary.directory("root/images")
            try FixtureFolder.make(at: images, pages: [
                .init("001.png", number: 1), .init("002.png", number: 2),
            ])
            state.preferences = preferences
        }

        /// 読み込みが片付くまで待つ。
        func settle() async { await state.settle() }

        /// 画像ファイルを**直接**開いた本(`MangaBook.BookOrigin.imageFiles`)。
        /// フォルダとして開くと `.fileSystem` になり、再アンカーの分岐が変わる。
        func makeImageBook() async throws -> MangaBook {
            try await BookLoader.load(imageFiles: [
                images.appendingPathComponent("001.png"),
                images.appendingPathComponent("002.png"),
            ])
        }
    }

    // MARK: - 戻る/進む/上へでの一覧の位置(2026-11-29)

    /// 一覧の代わりに位置を答え、着いた一覧を測ったことにする(`PanelListScrollTracker` そのものに実測を渡す)。
    private func measure(_ tracker: PanelListScrollTracker, offsetY: CGFloat, rowCount: Int) {
        // 1 行 20pt、見える高さ 200pt。
        _ = tracker.update(
            .init(offsetY: offsetY, visibleRect: CGRect(x: 0, y: offsetY, width: 200, height: 200),
                  contentHeight: CGFloat(rowCount) * 20),
            rowCount: rowCount
        )
    }

    @Test("入った先は先頭から、戻る・進む・直前の場所への上へは離れたときの位置から(戻る・上へは元いたフォルダを強調して中央寄せ)")
    func historyRestoresTheListPosition() async throws {
        // 2026-11-29、実機で測った: 入ると親で見ていた位置のまま、戻ると位置が失われ、上へで出たフォルダが一番下に来ていた。
        let fixture = try Fixture("browser-history-scroll")
        let tracker = PanelListScrollTracker()
        fixture.state.listScrollReporter = tracker
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        _ = fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: fixture.state.entries.count)
        let rootCount = fixture.state.entries.count
        measure(tracker, offsetY: 30, rowCount: rootCount)

        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        // まだ新しい一覧を測っていない(前の行数の実測しか無い)なら使わない。
        let innerCount = fixture.state.entries.count
        if innerCount != rootCount {
            #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: innerCount) == nil)
            #expect(tracker.hasPendingReveal)
        }
        measure(tracker, offsetY: 30, rowCount: innerCount)
        #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: innerCount) == 0)
        #expect(fixture.state.highlightPlacement == .minimal)
        measure(tracker, offsetY: 0, rowCount: innerCount)

        fixture.state.goBack()
        await fixture.settle()
        measure(tracker, offsetY: 0, rowCount: rootCount)
        // 届く範囲(行数 × 20 − 200)に収めた値。root の行は少ないので 0 に切り詰められることがある。
        let reachable = max(0, CGFloat(rootCount) * 20 - 200)
        #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: rootCount) == min(30, reachable))
        #expect(fixture.state.highlightedURL == fixture.inner)
        #expect(fixture.state.highlightPlacement == .centerIfHidden)
        // 使い切ったら残らない。
        #expect(!fixture.state.hasPendingArrival)

        fixture.state.goForward()
        await fixture.settle()
        measure(tracker, offsetY: 0, rowCount: innerCount)
        #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: innerCount) == 0)
        #expect(fixture.state.highlightedURL == nil)

        fixture.state.goUp()
        await fixture.settle()
        measure(tracker, offsetY: 0, rowCount: rootCount)
        #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: rootCount) == min(30, reachable))
        #expect(fixture.state.highlightedURL == fixture.inner)
    }

    @Test("進む・親でない場所への戻るは、離れたときに枠で示していた行を示し直し、見えていなければ中央へ寄せる")
    func historyRestoresTheHighlight() async throws {
        // 2026-11-29、利用者の指示(ファイルブラウザと同じ)。
        let fixture = try Fixture("browser-history-highlight")
        let tracker = PanelListScrollTracker()
        fixture.state.listScrollReporter = tracker
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        fixture.state.navigate(into: fixture.leaf)
        await fixture.settle()
        // 上へで inner に戻ると leaf が枠で示される。そこから戻る(leaf へ)→ 進む(inner へ)。
        fixture.state.goUp()
        await fixture.settle()
        #expect(fixture.state.highlightedURL == fixture.leaf)
        fixture.state.goBack()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.leaf)
        fixture.state.goForward()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.inner)
        #expect(fixture.state.highlightedURL == fixture.leaf)
        #expect(fixture.state.highlightPlacement == .centerIfHidden)
    }

    @Test("移った先の一覧が空(置く物が無い)なら、移動の後の位置の頼みは残さない(2026-11-29 のレビュー)")
    func emptyListingDropsTheArrival() async throws {
        // 画面は一覧の差し替えを合図に頼みを使う。空から空では合図が来ず、残った頼みが後の目印の移動を置き損ねた位置へ跳ばしていた。
        let fixture = try Fixture("browser-arrival-empty")
        fixture.state.navigate(into: fixture.leaf)
        await fixture.settle()
        #expect(fixture.state.entries.isEmpty)
        #expect(!fixture.state.hasPendingArrival)
        fixture.state.goUp()
        await fixture.settle()
        #expect(!fixture.state.entries.isEmpty)
        #expect(fixture.state.hasPendingArrival)
    }

    @Test("上段の行から開いた本は、本の行を中央に保たない(押した行を動かさない。2026-11-29 のレビュー)")
    func bookOpenedFromTheListIsNotKeptCentered() async throws {
        let fixture = try Fixture("browser-open-from-list")
        await fixture.settle()
        let book = try await FixtureBook.load(fixture.images)
        fixture.state.noteBookOpenedFromList(fixture.images)
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.highlightPlacement == .centerIfHidden)
        // 開けなかった(別の本のまま読み込みが終わった)なら、印は下ろす(PR #4 のレビュー)。
        fixture.state.noteBookOpenedFromList(fixture.inner)
        fixture.state.handleOpenEnded(currentBook: book)
        fixture.state.handlePanelRevealed(currentBook: try await FixtureBook.load(fixture.images))
        #expect(fixture.state.highlightPlacement == .keepCentered)
        // 印は 1 度きり(次の切り替えはビューアからの本の送りなど ―― 中央に保つ)。
        fixture.state.handlePanelRevealed(currentBook: try await FixtureBook.load(fixture.images))
        #expect(fixture.state.highlightPlacement == .keepCentered)
    }

    @Test("利用者が動かしたスクロールだけを数える(頼んだスクロールの行き先へ向かう動き・一覧の差し替えは数えない)")
    func trackerCountsOnlyUserScrolls() {
        let tracker = PanelListScrollTracker()
        measure(tracker, offsetY: 0, rowCount: 100)
        tracker.noteScrolled(to: 300)
        measure(tracker, offsetY: 150, rowCount: 100)   // 向かう途中(アニメーション)
        measure(tracker, offsetY: 300, rowCount: 100)   // 着いた
        #expect(!tracker.consumeUserScroll())
        measure(tracker, offsetY: 360, rowCount: 100)   // 利用者が動かした
        #expect(tracker.consumeUserScroll())
        #expect(!tracker.consumeUserScroll())
        measure(tracker, offsetY: 0, rowCount: 40)      // 一覧の差し替え(行数が変わった)
        #expect(!tracker.consumeUserScroll())

        // 一覧の大きさが変わって位置が収め直された動きは数えない(PR #4 のレビュー)。
        _ = tracker.update(
            .init(offsetY: 100, visibleRect: CGRect(x: 0, y: 100, width: 200, height: 120), contentHeight: 800), rowCount: 40
        )
        #expect(!tracker.consumeUserScroll())

        // 頼んだスクロールが行き先ちょうどで止まらなくても、時間が過ぎたら控えを下ろし、その後の利用者の動きを数える。
        let start = Date()
        measure(tracker, offsetY: 0, rowCount: 100)
        tracker.noteScrolled(to: 300, now: start)
        _ = tracker.update(
            .init(offsetY: 298, visibleRect: CGRect(x: 0, y: 298, width: 200, height: 200), contentHeight: 2000),
            rowCount: 100, now: start.addingTimeInterval(0.2)
        )   // 2pt 手前で止まった
        #expect(!tracker.consumeUserScroll())
        _ = tracker.update(
            .init(offsetY: 250, visibleRect: CGRect(x: 0, y: 250, width: 200, height: 200), contentHeight: 2000),
            rowCount: 100, now: start.addingTimeInterval(1.5)
        )   // 少し戻した(範囲の中だが、控えはもう下りている)
        #expect(tracker.consumeUserScroll())
    }

    @Test("見開きの 2 行が見える高さに収まらないときは、中央に保たず先の行を上端に")
    func keepCenteredShowsTheFirstRowWhenTheRangeIsTooTall() {
        let tracker = PanelListScrollTracker()
        measure(tracker, offsetY: 0, rowCount: 100)   // 見える高さ 200(10 行)
        // 行 30〜45(600〜920、高さ 320 > 200): 先の行の上端 600 へ。
        #expect(tracker.offsetToReveal(rows: 30...45, rowCount: 100, mode: .keepCentered) == 600)
    }

    @Test("離れた後に並べ替えを変えたら、戻っても先頭から")
    func historyDropsThePositionWhenTheSortChanged() async throws {
        let fixture = try Fixture("browser-history-scroll-sort")
        let tracker = PanelListScrollTracker()
        fixture.state.listScrollReporter = tracker
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        let rootCount = fixture.state.entries.count
        measure(tracker, offsetY: 30, rowCount: rootCount)
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        fixture.preferences.folderBrowserSortDirection = fixture.preferences.folderBrowserSortDirection == .ascending
            ? .descending : .ascending
        fixture.state.applySortSettings()
        fixture.state.goBack()
        await fixture.settle()
        measure(tracker, offsetY: 0, rowCount: rootCount)
        #expect(fixture.state.takeArrivalOffsetIfMeasured(using: tracker, rowCount: rootCount) == 0)
    }

    @Test("上下に余白のある一覧を最小限に動かすときは余白ごと見せ、見えているかは行だけで決める")
    func revealsTheOuterMargin() {
        let tracker = PanelListScrollTracker(verticalPadding: 24, rowSpacing: 16)
        // 行 100pt・行間 16pt の 20 行(中身の高さ 24 × 2 + 116 × 20 − 16)。見える高さ 300pt。
        func measure(_ y: CGFloat) {
            _ = tracker.update(
                .init(offsetY: y, visibleRect: CGRect(x: 0, y: y, width: 200, height: 300), contentHeight: 2_352), rowCount: 20)
        }
        measure(24)   // 先頭の行の上端ちょうど
        #expect(tracker.offsetToReveal(rows: 0...0, rowCount: 20) == 0)
        #expect(tracker.offsetToReveal(rows: 0...0, rowCount: 20, mode: .centerIfHidden) == nil)
        // 5 行目は 604〜704。下の余白 24 まで見せる。
        #expect(tracker.offsetToReveal(rows: 5...5, rowCount: 20) == 428)
        #expect(tracker.offsetToReveal(rows: 19...19, rowCount: 20) == 2_052)
    }

    @Test("見えていない行は、中央寄せなら縦の中央へ、そうでなければ端まで最小限に(見えていれば動かさない)")
    func trackerRevealsCenteredOrMinimal() {
        let tracker = PanelListScrollTracker()
        measure(tracker, offsetY: 0, rowCount: 100)   // 0〜200 が見えている(10 行)
        #expect(tracker.offsetToReveal(rows: 5...5, rowCount: 100, mode: .centerIfHidden) == nil)
        // 行 50(1000〜1020)。最小限なら下端に合わせて 820、中央なら 1010 − 100 = 910。
        #expect(tracker.offsetToReveal(rows: 50...50, rowCount: 100) == 820)
        #expect(tracker.offsetToReveal(rows: 50...50, rowCount: 100, mode: .centerIfHidden) == 910)
        // 戻す位置(base)から測る: 900 にいれば行 50 は見えている。
        #expect(tracker.offsetToReveal(rows: 50...50, rowCount: 100, mode: .centerIfHidden, fromOffset: 900) == nil)
        // 末尾は届く所まで(2000 − 200)。
        #expect(tracker.offsetToReveal(rows: 99...99, rowCount: 100, mode: .centerIfHidden) == 1800)
        #expect(tracker.scrollOffsetIfReady(5000, rowCount: 100) == 1800)
        #expect(tracker.scrollOffsetIfReady(10, rowCount: 99) == nil)

        // 中央に保つ(ページ送り): 中央より上の行は動かさず、中央を過ぎた行は中央へ、末尾は届く所まで(2026-11-29、利用者の指示)。
        measure(tracker, offsetY: 0, rowCount: 100)
        #expect(tracker.offsetToReveal(rows: 3...3, rowCount: 100, mode: .keepCentered) == nil)   // 中心 70 < 100: 動かさない
        #expect(tracker.offsetToReveal(rows: 5...5, rowCount: 100, mode: .keepCentered) == 10)    // 中心 110: 10 動かす
        #expect(tracker.offsetToReveal(rows: 99...99, rowCount: 100, mode: .keepCentered) == 1800)
        measure(tracker, offsetY: 410, rowCount: 100)
        #expect(tracker.offsetToReveal(rows: 25...25, rowCount: 100, mode: .keepCentered) == nil) // もう中央(中心 510)
    }

    // MARK: - 移動と履歴

    @Test("許可のパネルで選んだフォルダは、許可に足し終えてから一覧を読み直す(段 3 で許可の追加をメインの外へ移した後の順)")
    func grantingAccessAddsThenReloads() async throws {
        let fixture = try Fixture("browser-grant")
        let folderAccess = FolderAccessStore(defaults: fixture.suite.defaults)
        fixture.state.folderAccess = folderAccess
        await fixture.settle()
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        #expect(folderAccess.isPathCovered(fixture.root) == false)
        // 一覧を読んだ後に置いた項目は、読み直したときだけ一覧に現れる(テストではファイルの変化を見張らない)。
        try FixtureFolder.make(at: fixture.root.appendingPathComponent("added"), pages: [.init("001.png", number: 1)])
        #expect(!fixture.state.entries.contains { $0.url.lastPathComponent == "added" })

        let opening = AppState(usesPageListCache: false).opening
        let responder = ScriptedSheetResponder(replies: [.choose([fixture.root])])
        SheetScripting.$responder.withValue(responder) {
            fixture.state.requestFolderAccess(in: opening)
        }

        #expect(await eventually { @MainActor in fixture.state.entries.contains { $0.url.lastPathComponent == "added" } })
        #expect(folderAccess.isPathCovered(fixture.root))
        #expect(responder.presentations.first?.directoryURL?.standardizedFileURL.path == fixture.root.standardizedFileURL.path)
    }

    @Test("作りたてはボリューム一覧(currentDirectory は nil)で、どこへも戻れない")
    func afreshStateShowsTheVolumeList() async throws {
        let fixture = try Fixture("browser-fresh")
        await fixture.settle()
        #expect(fixture.state.currentDirectory == nil)
        #expect(!fixture.state.canGoBack)
        #expect(!fixture.state.canGoForward)
        #expect(!fixture.state.canGoUp)
    }

    @Test("フォルダへ入ると、そこが現在地になり、戻れるようになる")
    func navigatingPushesTheHistory() async throws {
        let fixture = try Fixture("browser-navigate")
        await fixture.settle()

        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
        #expect(fixture.state.canGoBack)
        #expect(fixture.state.canGoUp)
        #expect(!fixture.state.canGoForward)
        // 入った先は「元いた場所を指し示す」対象を持たない。
        #expect(fixture.state.highlightedURL == nil)
    }

    @Test("戻る・進むが履歴を往復する")
    func backAndForwardWalkTheHistory() async throws {
        let fixture = try Fixture("browser-backforward")
        await fixture.settle()
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()

        fixture.state.goBack()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
        #expect(fixture.state.canGoForward)

        fixture.state.goBack()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == nil)   // ボリューム一覧まで戻る
        #expect(!fixture.state.canGoBack)

        fixture.state.goForward()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
        fixture.state.goForward()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.inner)
        #expect(!fixture.state.canGoForward)
    }

    @Test("戻った先から新しく移動すると、進む先は捨てられる")
    func navigatingAfterGoingBackDropsTheForwardHistory() async throws {
        let fixture = try Fixture("browser-branch")
        await fixture.settle()
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        fixture.state.goBack()
        await fixture.settle()
        #expect(fixture.state.canGoForward)

        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        #expect(!fixture.state.canGoForward)
        #expect(fixture.state.currentDirectory == fixture.images)
    }

    @Test("行き止まりでは何も起きない(空の履歴で戻る・進むを押しても現在地が変わらない)")
    func walkingPastTheEndsIsANoOp() async throws {
        let fixture = try Fixture("browser-ends")
        await fixture.settle()
        fixture.state.goBack()
        fixture.state.goForward()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == nil)
        #expect(!fixture.state.canGoBack)
        #expect(!fixture.state.canGoForward)
    }

    // MARK: - 上へ

    @Test("上へ移動すると 1 階層上へ行き、元いたフォルダが指し示される")
    func goingUpHighlightsWhereYouCameFrom() async throws {
        let fixture = try Fixture("browser-up")
        await fixture.settle()
        fixture.state.navigate(into: fixture.leaf)
        await fixture.settle()

        fixture.state.goUp()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.inner)
        // ユーザー要望: 上へ移動したら元いたフォルダがフォーカスされる。
        #expect(fixture.state.highlightedURL == fixture.leaf)
        #expect(fixture.state.canGoBack)
    }

    @Test("ボリューム一覧では上へ移動できない")
    func goingUpFromTheVolumeListDoesNothing() async throws {
        let fixture = try Fixture("browser-up-top")
        await fixture.settle()
        #expect(!fixture.state.canGoUp)
        fixture.state.goUp()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == nil)
        #expect(!fixture.state.canGoBack)
    }

    // MARK: - 本を開いたときの再アンカー

    @Test("本を開くと、その親フォルダを表示して本自身を指し示す")
    func openingABookAnchorsToItsParent() async throws {
        let fixture = try Fixture("browser-anchor")
        await fixture.settle()
        let temporary = try TemporaryDirectory("browser-anchor-book")
        let directory = temporary.file("shelf/book")
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1)])
        let book = try await FixtureBook.load(directory)

        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == directory.deletingLastPathComponent())
        #expect(fixture.state.highlightedURL == book.sourceURL)
    }

    @Test("画像を直接開いた本は**もう 1 階層上**を表示し、画像の入ったフォルダを指し示す")
    func anImageBookAnchorsOneLevelHigher() async throws {
        let fixture = try Fixture("browser-anchor-images")
        await fixture.settle()
        let book = try await fixture.makeImageBook()
        #expect(book.origin == .imageFiles)

        // 一覧は画像ファイルを行に出さないので、画像フォルダをそのまま表示すると空に見える。
        // 1 階層上なら、その画像フォルダ自体が「1 冊の本」として行に並ぶ(ユーザー要望)。
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
        #expect(fixture.state.highlightedURL == fixture.images)
    }

    @Test("本を開いていなければ、今いる場所を保つ(ウェルカム画面で毎回先頭へ戻されない)")
    func noBookLeavesTheBrowserWhereItIs() async throws {
        let fixture = try Fixture("browser-anchor-none")
        await fixture.settle()
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()

        fixture.state.handlePanelRevealed(currentBook: nil)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.inner)
    }

    @Test("パネルの中のクリックで開いた本は、再アンカーを 1 回だけ見送る")
    func aClickInsideThePanelSkipsTheNextAnchor() async throws {
        let fixture = try Fixture("browser-skip")
        await fixture.settle()
        let book = try await FixtureBook.load(fixture.images)

        // フォルダ行のクリックは「入る」と「開く」を同時に行う。ここで再アンカーすると、
        // せっかく入ったフォルダから親へ弾き返される。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        fixture.state.skipNextAnchorOnce(for: fixture.images)
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.images)

        // 見送るのは 1 回だけ。次からは通常どおり再アンカーする。
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
    }

    /// 2026-10-04 の監査 SP-1(シークレットウインドウへ回した・読み込みに失敗した本の見送りの印が残った)。
    @Test("見送りの印は相手付きで、別の本が開いたら見送らずに再アンカーし、印も下ろす")
    func theAnchorSkipOnlyAppliesToItsOwnBook() async throws {
        let fixture = try Fixture("browser-skip-target")
        await fixture.settle()
        let other = try temporaryBook(in: fixture, named: "elsewhere/book")

        // images を開こうとして印を立てたが、その本はこの窓に出なかった(回送・失敗)。別の経路で別の本が開く。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        fixture.state.skipNextAnchorOnce(for: fixture.images)
        fixture.state.handlePanelRevealed(currentBook: try await FixtureBook.load(other))
        await fixture.settle()
        #expect(fixture.state.currentDirectory == other.deletingLastPathComponent())

        // 印はもう無い: 後で images が開いても再アンカーする。
        fixture.state.handlePanelRevealed(currentBook: try await FixtureBook.load(fixture.images))
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
    }

    /// 2026-10-04 のレビューの R7-6(本を閉じても印が残り、後で同じ本を開いたときに再アンカーが見送られた)。
    @Test("見送りの印は、本を閉じても下ろす")
    func closingTheBookClearsTheAnchorSkip() async throws {
        let fixture = try Fixture("browser-skip-closed")
        await fixture.settle()

        // images を通り抜けで開こうとして印を立てたが、本が出る前に閉じた(ホームへ戻った)。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        fixture.state.skipNextAnchorOnce(for: fixture.images)
        fixture.state.handlePanelRevealed(currentBook: nil)
        await fixture.settle()

        // 後で同じ本を別の経路(履歴など)で開いたら、ふつうに本の親へ再アンカーする。
        fixture.state.handlePanelRevealed(currentBook: try await FixtureBook.load(fixture.images))
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
    }

    /// 2026-10-04 のレビューの RC-4。R7-6 の直しは本を閉じたときにしか印を下ろさず、通り抜けで頼んだフォルダの読み込みが失敗・
    /// 中止して今の本が残る(本が切り替わらない)と、印がそのフォルダのまま残った。
    @Test("見送りの印は、頼んだ本が出ないまま読み込みが終わったら下ろし、頼んだ本が出たなら残して 1 回だけ見送る")
    func anOpenThatEndsWithoutTheBookClearsTheAnchorSkip() async throws {
        let fixture = try Fixture("browser-skip-failed")
        await fixture.settle()
        // 今の本(画像ファイルを直接開いた本。images そのものとは別の本)。
        let other = try await fixture.makeImageBook()

        // images を通り抜けで開こうとして印を立てたが、読み込みに失敗して今の本(other)が残った。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        fixture.state.skipNextAnchorOnce(for: fixture.images)
        fixture.state.handleOpenEnded(currentBook: other)
        // 後で同じ本を履歴などから開いたら、ふつうに本の親へ再アンカーする。
        let images = try await FixtureBook.load(fixture.images)
        fixture.state.handlePanelRevealed(currentBook: images)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)

        // 開けたときは、読み込みの終わりと本の切り替わりが同じ更新で届く。どちらが先でも、入ったフォルダに留まる。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        fixture.state.skipNextAnchorOnce(for: fixture.images)
        fixture.state.handleOpenEnded(currentBook: images)
        fixture.state.handlePanelRevealed(currentBook: images)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.images)
    }

    /// 2026-10-04 の監査 SP-13・決定 12。
    @Test("今の本の行は、戻る/進むで本のフォルダへ戻っても今の本として分かる(「上へ」で出たフォルダの強調とは別)")
    func theCurrentBookRowSurvivesBackAndForward() async throws {
        let fixture = try Fixture("browser-current-row")
        await fixture.settle()
        let book = try await FixtureBook.load(fixture.images)
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentBookRowURL == fixture.images)
        // 本を開いた・替えたときは、本の行を中央に保つ(本の送りもページ送りと同じ。2026-11-29)。利用者が一覧を動かしたらやめる。
        #expect(fixture.state.highlightPlacement == .keepCentered)
        fixture.state.userDidScroll()
        #expect(fixture.state.highlightPlacement == .centerIfHidden)

        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        fixture.state.goBack()
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.root)
        // 戻り先が今いたフォルダの親なら、今いたフォルダを「上へ」と同じ強調(highlightedURL)で示す(2026-11-29。ファイルブラウザの
        // 戻ると同じ ―― 以前は外していた)。今の本の行は変わらない。
        #expect(fixture.state.highlightedURL == fixture.inner)
        #expect(fixture.state.currentBookRowURL == fixture.images)

        // 「上へ」で出てきたフォルダは highlightedURL の側。
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        fixture.state.goUp()
        await fixture.settle()
        #expect(fixture.state.highlightedURL == fixture.inner)
        #expect(fixture.state.currentBookRowURL == fixture.images)

        fixture.state.handlePanelRevealed(currentBook: nil)
        #expect(fixture.state.currentBookRowURL == nil)
    }

    /// 2026-10-04 の監査 SP-3・決定 14。
    @Test("章ごとの画像フォルダに分けた本(規則 2)の行は、一覧を読んだ後に分かる")
    func chapterBookFoldersAreFoundAfterListing() async throws {
        let fixture = try Fixture("browser-chapter-books")
        let chapter = try fixture.temporary.directory("root/chapters/ch1")
        try FixtureFolder.make(at: chapter, pages: [.init("001.png", number: 1)])
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        let chapters = fixture.root.appendingPathComponent("chapters")
        // 規則 2 の本だけ。inner(中のフォルダに画像が無い)と images(規則 1、直下に画像)は入らない。
        #expect(fixture.state.chapterBookFolderPaths == [chapters.path])
    }

    private func temporaryBook(in fixture: Fixture, named name: String) throws -> URL {
        let directory = fixture.temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.png", number: 1)])
        return directory
    }

    /// 2026-10-04 の監査 SP-4(実測: フォルダブラウザがアプリの一時フォルダへ移った)。
    @Test("一時コピーの本(本の中身ブラウザの「新しい本として開く」)では、再アンカーせず今いる場所を保つ")
    func aTemporaryCopyDoesNotReAnchor() async throws {
        let fixture = try Fixture("browser-anchor-temporary")
        await fixture.settle()
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        let copy = try TemporaryFileStore.makeFileURL(extension: "cbz").deletingPathExtension()
        try FixtureFolder.make(at: copy, pages: [.init("001.png", number: 1)])
        defer { try? FileManager.default.removeItem(at: copy) }
        let book = try await FixtureBook.load(copy)
        #expect(book.isTemporaryCopy)

        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        #expect(fixture.state.currentDirectory == fixture.inner)
    }

    @Test("同じフォルダへの再アンカーでは履歴を積まない")
    func reAnchoringToTheSameFolderDoesNotPushHistory() async throws {
        let fixture = try Fixture("browser-anchor-same")
        await fixture.settle()
        let book = try await fixture.makeImageBook()

        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        fixture.state.goBack()          // さっき積んだぶんを消費する
        await fixture.settle()
        fixture.state.handlePanelRevealed(currentBook: book)
        await fixture.settle()
        let depthAfterFirst = fixture.state.canGoBack

        fixture.state.handlePanelRevealed(currentBook: book)  // 同じ場所へもう一度
        await fixture.settle()
        #expect(fixture.state.canGoBack == depthAfterFirst)
        #expect(fixture.state.currentDirectory == fixture.root)
    }

    // MARK: - 読み込みの結果

    @Test("一覧にはサブフォルダが並び、画像ファイルは行にならない")
    func theListingShowsFoldersAndNotImages() async throws {
        let fixture = try Fixture("browser-listing")
        await fixture.settle()
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()

        let names = Set(fixture.state.entries.map(\.url.lastPathComponent))
        #expect(names == ["inner", "images"])
        #expect(!fixture.state.needsFolderAccessGrant)
    }

    @Test("「直下に画像がある」は、その導線を出すためだけの印(一覧の中身とは別)")
    func theHasImagesFlagFollowsTheCurrentFolder() async throws {
        let fixture = try Fixture("browser-hasimages")
        await fixture.settle()

        // 画像だけのフォルダ ―― 一覧は空になるが、行き止まりではないことを示す。
        fixture.state.navigate(into: fixture.images)
        await fixture.settle()
        #expect(fixture.state.entries.isEmpty)
        #expect(fixture.state.currentDirectoryHasImages)

        // サブフォルダだけのフォルダには印が付かない。
        fixture.state.navigate(into: fixture.inner)
        await fixture.settle()
        #expect(!fixture.state.currentDirectoryHasImages)
    }

    @Test("読めないフォルダは、空フォルダとは区別してアクセス権の要求として扱う")
    func anUnreadableFolderAsksForAccessInsteadOfLookingEmpty() async throws {
        let fixture = try Fixture("browser-denied")
        await fixture.settle()
        // 読む権限の無いフォルダは列挙が失敗する ―― パネルは「その場から許可する」ボタンを出す。
        let locked = try fixture.temporary.directory("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        fixture.state.navigate(into: locked)
        await fixture.settle()
        #expect(fixture.state.entries.isEmpty)
        #expect(fixture.state.needsFolderAccessGrant)
        #expect(!fixture.state.currentDirectoryHasImages)
        #expect(fixture.state.currentDirectory == locked)

        // 読める場所へ移れば印は下りる。
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        #expect(!fixture.state.needsFolderAccessGrant)
    }

    @Test("表示していたフォルダが消えていたら、アクセス権の要求にせず、残っているいちばん近い祖先へ移る")
    func aVanishedFolderRetreatsToTheNearestAncestor() async throws {
        // 2026-09-19 の監査の H3: 以前は読み込みの失敗を全部「アクセス権が無い」として「アクセスを許可…」を出した。
        let fixture = try Fixture("browser-vanished")
        fixture.state.navigate(into: fixture.leaf)
        await fixture.settle()
        try FileManager.default.removeItem(at: fixture.inner)
        fixture.state.reload()
        await fixture.settle()
        #expect(fixture.state.currentDirectory?.standardizedFileURL.path == fixture.root.standardizedFileURL.path)
        #expect(!fixture.state.needsFolderAccessGrant)
        #expect(Set(fixture.state.entries.map(\.url.lastPathComponent)) == ["images"])
    }

    /// 2026-10-25 の機能の ON/OFF の監査。以前は init で読み、サイドパネルが OFF・隠している・別のモードでも、ウインドウ・タブを
    /// 作るたびにボリューム一覧(付いている共有のルートの中まで)を読んでいた。
    @Test("アプリでは、出ると知らされるまで最初の一覧を読まない。隠れたままの知らせでも読まず、出たら読む")
    func waitsUntilShownBeforeTheFirstListing() async {
        let state = SidePanelBrowserState(changeCenter: FileSystemChangeCenter(), observesSystem: false, waitsUntilShown: true)
        #expect(!state.isVisible)
        #expect(state.reloadTask == nil)
        state.setVisible(false)
        #expect(state.reloadTask == nil)
        state.setVisible(true)
        #expect(state.reloadTask != nil)
        await state.settle()
    }

    @Test("アプリ自身がファイルを動かした知らせで、表示中のフォルダに関わるときだけ読み直す。フォルダの名前が変わったら付いていく")
    func fileSystemChangesReloadAndFollow() async throws {
        let temporary = try TemporaryDirectory("browser-changes")
        let root = try temporary.directory("root")
        let shelf = try temporary.directory("root/shelf")
        let other = try temporary.directory("other")
        let center = FileSystemChangeCenter()
        let state = SidePanelBrowserState(changeCenter: center, observesSystem: false)
        state.navigate(into: shelf)
        await state.settle()
        #expect(state.entries.isEmpty)

        // 表示中のフォルダに本ができた。
        let book = shelf.appendingPathComponent("a.zip")
        try Data("a".utf8).write(to: book)
        center.report(FileSystemChange(created: [book]))
        center.flush()
        await state.settle()
        #expect(state.entries.map(\.url.lastPathComponent) == ["a.zip"])

        // 関係の無いフォルダの変更では読み直さない(読み直していれば b.zip が出る)。
        try Data("b".utf8).write(to: shelf.appendingPathComponent("b.zip"))
        center.report(FileSystemChange(created: [other.appendingPathComponent("x.zip")]))
        center.flush()
        await state.settle()
        #expect(state.entries.map(\.url.lastPathComponent) == ["a.zip"])

        // 表示中のフォルダの名前が変わった → 付いていく。
        let renamed = root.appendingPathComponent("renamed", isDirectory: true)
        try FileManager.default.moveItem(at: shelf, to: renamed)
        center.report(FileSystemChange(relocations: [.init(from: shelf, to: renamed)]))
        center.flush()
        await state.settle()
        #expect(state.currentDirectory?.path == renamed.path)
        #expect(Set(state.entries.map(\.url.lastPathComponent)) == ["a.zip", "b.zip"])

        // 戻るの履歴の中のフォルダも付け替える。
        state.navigate(into: other)
        await state.settle()
        let again = root.appendingPathComponent("again", isDirectory: true)
        try FileManager.default.moveItem(at: renamed, to: again)
        center.report(FileSystemChange(relocations: [.init(from: renamed, to: again)]))
        center.flush()
        state.goBack()
        await state.settle()
        #expect(state.currentDirectory?.path == again.path)
        #expect(!state.needsFolderAccessGrant)
    }

    @Test("並べ替え設定を変えると、ディスクを読み直さずに今の一覧を並べ替える")
    func changingTheSortReordersWithoutReloading() async throws {
        let fixture = try Fixture("browser-sort")
        await fixture.settle()
        fixture.state.navigate(into: fixture.root)
        await fixture.settle()
        let ascending = fixture.state.entries.map(\.url.lastPathComponent)

        fixture.preferences.folderBrowserSortDirection = .descending
        fixture.state.applySortSettings()
        #expect(fixture.state.entries.map(\.url.lastPathComponent) == ascending.reversed())

        // 設定が変わっていなければ何もしない(呼び出し側が気軽に呼べる)。
        fixture.state.applySortSettings()
        #expect(fixture.state.entries.map(\.url.lastPathComponent) == ascending.reversed())
    }
}
