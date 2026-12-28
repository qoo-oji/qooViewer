import Combine
import Foundation
import Testing

@testable import qooViewer

/// メニューバーへ出す値の写し(`AppState` が保留つきで持ち、`ContentView` が `MenuCheckmarkState` へ詰める値)。
///
/// 決まり(2026-10-04 の監査 §1-4、段 5): メニューが読む値は値型の写しに入れ、写しの鍵には表示に効く入力をすべて入れる。
/// ここでは AppState の側で、写しが中身の変化に付いていくかを見る。メニューの見た目そのもの(作り直されるか)は実機。
@MainActor
struct MenuBarStateTests {
    @Test("編集メニューの文言は見開きの相方のブックマークも数える(監査 V-3)")
    func spreadBookmarkFlagCountsThePartnerPage() {
        let state = AppState(usesPageListCache: false)
        let onPartner = BookmarkRow(bookID: "/book", pageIndex: 3, name: "partner")
        state.updateCurrentBookmarks([onPartner])
        state.updateCurrentPageIndex(2)
        state.updateCurrentPartnerPageIndex(3)
        // 以前は起点のページ(2)だけを見て「追加」と出し、押すと相方のブックマークを消した。
        #expect(state.menu.isCurrentSpreadBookmarked)

        // 相方が居なくなれば(単ページ・横長の自動単ページ化)、見開きの判定も外れる。
        state.updateCurrentPartnerPageIndex(nil)
        #expect(!state.menu.isCurrentSpreadBookmarked)

        // 起点のページにあれば、相方が居なくても。
        state.updateCurrentPageIndex(3)
        #expect(state.menu.isCurrentSpreadBookmarked)
    }

    @Test("サイドパネルの「+」は、押したときに足しうるページのどれかが空いているときだけ押せる(2026-10-04 のレビュー R5-1)")
    func sidePanelPlusFollowsWhatPressingItWouldAdd() {
        let ask = SpreadBookmarkTargetBehavior.askEachTime
        let fixed = SpreadBookmarkTargetBehavior.defaultSide
        // 尋ねる設定で相方を表示中: 足しうるのは起点と相方の 2 つ(尋ねる)。
        #expect(ask.pagesAddableFromCurrentPage(start: 2, partner: 3) == [2, 3])
        // 起点にだけある → 相方へ足せるので押せる(以前は淡色で、相方へ足す手段が無かった)。
        #expect(ask.canAddBookmark(start: 2, partner: 3, bookmarkedPages: [2]))
        // 相方にだけある → 押せる(起点へ足せる)。相方を選んだら鳴らす(ViewerView.addBookmarkWithToast)。
        #expect(ask.canAddBookmark(start: 2, partner: 3, bookmarkedPages: [3]))
        // 両方にある → 淡色。
        #expect(!ask.canAddBookmark(start: 2, partner: 3, bookmarkedPages: [2, 3]))
        // 1 枚しか出ていない・既定側の設定では起点だけ(SP-5 のまま)。
        #expect(ask.pagesAddableFromCurrentPage(start: 2, partner: nil) == [2])
        #expect(!ask.canAddBookmark(start: 2, partner: nil, bookmarkedPages: [2]))
        #expect(fixed.pagesAddableFromCurrentPage(start: 2, partner: 3) == [2])
        #expect(!fixed.canAddBookmark(start: 2, partner: 3, bookmarkedPages: [2]))
        #expect(fixed.canAddBookmark(start: 2, partner: 3, bookmarkedPages: [3]))
    }

    @Test("ブックマーク一覧が変わるたびに、メニューの作り直しの印が進む(同じ行の名前の変更も。監査 M-1)")
    func bookmarkListRevisionAdvancesOnEveryUpdate() {
        let state = AppState(usesPageListCache: false)
        var bookmark = BookmarkRow(bookID: "/book", pageIndex: 0, name: "first")
        let start = state.menu.currentBookmarksRevision
        state.updateCurrentBookmarks([bookmark])
        #expect(state.menu.currentBookmarksRevision == start &+ 1)
        // 名前だけ変わった同じ行(配列の比較では見分けられない)でも進める。
        bookmark.name = "renamed"
        state.updateCurrentBookmarks([bookmark])
        #expect(state.menu.currentBookmarksRevision == start &+ 2)
    }

    @Test("メニューの「本が出ているか」は、ビューアに出ている本から作る(監査 M-6)")
    func menuShownBookFollowsTheShownBook() {
        let state = AppState(usesPageListCache: false)
        #expect(!state.menu.shownBook.hasBook)
        let book = MangaBook(id: "/shown", title: "shown", sourceURL: URL(fileURLWithPath: "/shown"), pages: [])
        state.updateMenu { $0.shownBook = MenuShownBook(book) }
        #expect(state.menu.shownBook.hasBook)
        #expect(state.menu.shownBook.sourceURL == book.sourceURL)
        #expect(!state.menu.shownBook.leavesNoRecord)
        state.updateMenu { $0.shownBook = MenuShownBook(nil) }
        #expect(state.menu.shownBook == MenuShownBook())
    }

    @Test("ビューアの値はまとめて 1 つの値でメニューへ届く(コントラスト補正も。知らせは変わったときに 1 回だけ)")
    func viewerValuesReachTheMenuAsOneValue() {
        let state = AppState(isPrivateWindow: true, usesPageListCache: false)
        var changes = 0
        let watch = state.objectWillChange.sink { changes += 1 }
        let viewer = ViewerMenuState(
            isSlideshowActive: true, isSpreadMode: true, scalingMode: .fitToScreen, isContrastCorrectionEnabled: true,
            hasPartnerPageDisplayed: true)
        state.updateMenu { $0.viewer = viewer }
        #expect(changes == 1)
        // 以前は、項目ごとの写しから詰め替えるときに渡し忘れていて、コントラスト補正のチェックマークが付かなかった。
        #expect(state.menuCheckmarkState.viewer.isContrastCorrectionEnabled)
        #expect(state.menuCheckmarkState.viewer == viewer)
        state.updateMenu { $0.viewer = viewer }
        #expect(changes == 1)
        watch.cancel()

        // このウインドウの設定は、書くたびに写さず、渡すときに足す。
        state.hideToolbar = true
        #expect(state.menuCheckmarkState.hideToolbar)
        #expect(!state.menuCheckmarkState.hideProgressBar)
        #expect(state.menuCheckmarkState.isPrivateWindow)
    }

    @Test("本のウインドウの削除の取り消しは、ファイルブラウザが出ている画面で積んだかを覚える(監査 M-2)")
    func dataUndoStepsRememberTheFileBrowserScreen() {
        let state = AppState(usesPageListCache: false)
        var home = HomeMenuState()
        home.isShown = true
        home.mode = .shelf
        state.updateMenu { $0.home = home }
        state.dataUndo.push(MenuBarTestStep(title: "shelf"))
        #expect(state.dataUndo.undoTop?.isFromFileBrowserScreen == false)

        home.mode = .browser
        state.updateMenu { $0.home = home }
        state.dataUndo.push(MenuBarTestStep(title: "browser"))
        #expect(state.dataUndo.undoTop?.isFromFileBrowserScreen == true)

        // 本を読んでいる間(ホームが出ていない)はファイルブラウザの画面ではない。
        home.isShown = false
        state.updateMenu { $0.home = home }
        state.dataUndo.push(MenuBarTestStep(title: "viewer"))
        #expect(state.dataUndo.undoTop?.isFromFileBrowserScreen == false)
    }
}

/// 積み場所の振る舞いだけを見るための、何もしない操作。
@MainActor
private final class MenuBarTestStep: DataUndoStep {
    let title: String
    init(title: String) { self.title = title }
    func undo() -> DataUndoOutcome { .done }
    func redo() -> DataUndoOutcome { .done }
    func follow(_ notice: BookRelocationNotice) {}
    func discard() {}
}
