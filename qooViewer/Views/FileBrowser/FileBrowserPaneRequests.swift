import AppKit

/// ファイルブラウザの右の一覧(リスト表示・アイコン表示)が、状態(`FileBrowserState`)から受け取る依頼の取り込み(2026-12-18。
/// docs/plans/duplicate-implementations-audit-2026-12-18.md の B12)。2 つの表示がスクロール位置の戻し・焦点・クイックルック・
/// 「この項目を見せて」を「リスト表示と同じ」と書いて写していたのを、ここ 1 つにした。表示ごとに違うのは、項目の矩形の求め方と
/// 端まで見せる動かし方だけ(`FileBrowserPaneDisplay`)。
@MainActor
protocol FileBrowserPaneDisplay: AnyObject {
    /// 焦点を受け取る一覧(表・アイコンの格子)。
    var paneListView: NSView? { get }
    /// 一覧のスクロールビュー。
    var paneScrollView: HomeWheelScrollView? { get }
    /// いま一覧に出している項目(状態から取り込んだ並び)。
    var paneEntries: [FileBrowserEntry] { get }
    /// 項目の矩形(一覧の座標)。`layingOut` なら先にレイアウトを済ませる。
    func paneFrame(ofEntryAt index: Int, layingOut: Bool) -> NSRect?
    /// 項目を端まで最小限に見せる(`FileBrowserRequests.ScrollPlacement.minimal`)。
    func paneScrollToVisible(entryAt index: Int)
    /// 戻る/進むで着いたときの位置の依頼を、この表示で使えるか(表示形式と、アイコン表示なら幅)。
    func paneCanRestore(_ restore: FileBrowserRequests.ScrollRestore) -> Bool
    func showPaneQuickLook(toggles: Bool)
}

@MainActor
final class FileBrowserPaneRequests {
    private var appliedScroll: FileBrowserRequests.Scroll?
    /// 戻る/進むで着いたときの位置の依頼(`FileBrowserState.requests.scrollRestore`)のうち、使い終えた(または使わない)もの。
    private var appliedScrollRestore: FileBrowserRequests.ScrollRestore?
    /// 作り直した一覧で見せる項目(`FileBrowserState.SavedScrollRestoration.reveal`。監査 FBU-8)。スクロールの依頼と同じ所
    /// (一覧を取り込んだ後)で 1 度だけ使う。
    private var pendingRevealID: String?
    /// 取り込んだ「焦点を移して」(`FileBrowserState.requests.focus`)。作った時点のものは済んだことにする。
    private var appliedFocusRequest: FileBrowserRequests.Focus?
    /// 取り込んだ「クイックルックを出して」(`FileBrowserState.requests.quickLook`)。作った時点のものは済んだことにする。
    private var appliedQuickLookRequest: FileBrowserRequests.QuickLook?
    /// 取り込んだ「名前の編集を始めて」(`FileBrowserState.requests.rename`)。
    private var appliedRename: FileBrowserRequests.Scroll?

    /// 状態の一覧を表示の写しへ取り込む(2026-12-18。E8 ―― 2 つの表示が同じ取り込みをそれぞれ書いていた)。一覧が新しい(番号か
    /// フォルダが変わった)ときだけ取り込んで true。フォルダが変わったなら、前のフォルダの位置へ戻している途中を取りやめる
    /// (次のフォルダの一覧へ当てない。HomeWheelScrollView.cancelRestore)。
    static func adoptListing(
        from state: FileBrowserState, entries: inout [FileBrowserEntry], revision: inout Int, displayedFolder: inout URL?,
        scrollView: HomeWheelScrollView?
    ) -> Bool {
        if state.currentFolder != displayedFolder { scrollView?.cancelRestore() }
        guard state.entriesRevision != revision || state.currentFolder != displayedFolder else { return false }
        revision = state.entriesRevision
        entries = state.entries
        displayedFolder = state.currentFolder
        return true
    }

    /// まだ取り込んでいない「名前の編集を始めて」の依頼を済ませ、その項目の位置を返す(一覧に無ければ nil で、依頼は残す)。
    func takeRenameRequest(from state: FileBrowserState, in entries: [FileBrowserEntry]) -> Int? {
        guard let request = state.requests.rename, request != appliedRename,
              let index = entries.firstIndex(where: { $0.id == request.id })
        else { return nil }
        appliedRename = request
        state.finishRenameRequest(request)
        return index
    }

    /// 一覧を作った時点(`makeNSView`)。前の一覧のスクロール位置へ戻すか(本を開いてホームへ戻った・表示形式を切り替えて戻した。
    /// FileBrowserState.savedScrollOrigins)を返す。戻すときは、残っている「この項目まで見せて」の依頼を済んだことにする(作り直した
    /// 一覧が古い依頼を拾うと、戻した位置から動いてしまう)。控えた後にもう一方の表示で選択を動かしていたら、そちらを見せる
    /// (FileBrowserState.takeSavedScrollRestoration。監査 FBU-8)。戻る/進むで着いたときの位置の依頼は、着いた時点の一覧だけが使う
    /// (FileBrowserState.requests.scrollRestore)。
    func adoptWhenCreated(from state: FileBrowserState, mode: FileBrowserViewMode) -> FileBrowserState.SavedScrollRestoration? {
        let restoration = state.takeSavedScrollRestoration(for: mode)
        if restoration != nil { appliedScroll = state.requests.scroll }
        if case .reveal(let id) = restoration { pendingRevealID = id }
        appliedScrollRestore = state.requests.scrollRestore
        appliedFocusRequest = state.requests.focus
        appliedQuickLookRequest = state.requests.quickLook
        return restoration
    }

    /// ツリーからの Tab(FileBrowserState.requestFocus)と、右クリック・メニューバーの「クイックルック」
    /// (FileBrowserState.requestQuickLook)。焦点を動かす・パネルを出すのは SwiftUI の更新の外で(選択が一覧へ写った後)。
    func applyFocusAndQuickLook(from state: FileBrowserState, to display: FileBrowserPaneDisplay) {
        if let request = state.requests.focus, request.pane == .content, request != appliedFocusRequest {
            appliedFocusRequest = request
            DispatchQueue.main.async { [weak display] in
                guard let list = display?.paneListView, let window = list.window else { return }
                window.makeFirstResponder(list)
            }
        }
        if let request = state.requests.quickLook, request != appliedQuickLookRequest {
            appliedQuickLookRequest = request
            DispatchQueue.main.async { [weak display] in display?.showPaneQuickLook(toggles: request.toggles) }
        }
    }

    /// 一覧を取り込んだ後のスクロール。戻る/進むで着いた: 離れたときの位置へ戻す。元いたフォルダを見せる依頼が同じ読み終わりで
    /// 来ていれば、戻し終えてから、そこで見えていなければ中央へ寄せる(戻すのはレイアウトを待つことがあるので、その後で測る)。
    func applyScroll(from state: FileBrowserState, to display: FileBrowserPaneDisplay) {
        let entries = display.paneEntries
        var restoringOrigin: CGPoint?
        if let restore = state.requests.scrollRestore, restore != appliedScrollRestore {
            appliedScrollRestore = restore
            if display.paneCanRestore(restore) { restoringOrigin = restore.origin }
        }
        if let request = state.requests.scroll, request != appliedScroll {
            appliedScroll = request
            if let index = entries.firstIndex(where: { $0.id == request.id }) {
                switch request.placement {
                case .minimal:
                    display.paneScrollToVisible(entryAt: index)
                case .centeredIfHidden:
                    if let origin = restoringOrigin, let scroll = display.paneScrollView {
                        restoringOrigin = nil
                        let id = request.id
                        scroll.restoreScrollOrigin(origin) { [weak display] in
                            if let display { Self.centerIfHidden(id: id, in: display) }
                        }
                    } else {
                        Self.centerIfHidden(id: request.id, in: display)
                    }
                }
            }
        }
        if let origin = restoringOrigin, let scroll = display.paneScrollView {
            scroll.restoreScrollOrigin(origin)
        }
        if let id = pendingRevealID {
            pendingRevealID = nil
            // 作り直した一覧に選択を見せる: 見えていなければ中央へ(2026-11-29 のレビュー ―― 以前は端まで最小限)。作った直後は
            // 一覧の大きさがまだ決まっていない(見える高さ 0)ので、決まるまで次の周回で試し直す(実機で、その場では何も動かなかった)。
            Self.centerWhenLaidOut(id: id, in: display)
        }
    }

    /// 項目が見えていなければ一覧の縦の中央へ(`FileBrowserRequests.ScrollPlacement.centeredIfHidden`)。
    private static func centerIfHidden(id: String, in display: FileBrowserPaneDisplay) {
        guard let index = display.paneEntries.firstIndex(where: { $0.id == id }),
              let frame = display.paneFrame(ofEntryAt: index, layingOut: true)
        else { return }
        display.paneScrollView?.scrollToCenterVerticallyIfHidden(frame)
    }

    /// 作り直した直後の一覧で、項目が見えていなければ中央へ ―― 一覧の大きさが決まるまで寄せ直す(`HomeWheelScrollView.centerWhenLaidOut`)。
    private static func centerWhenLaidOut(id: String, in display: FileBrowserPaneDisplay) {
        display.paneScrollView?.centerWhenLaidOut { [weak display] in
            guard let display, let index = display.paneEntries.firstIndex(where: { $0.id == id }) else { return nil }
            return display.paneFrame(ofEntryAt: index, layingOut: false)
        }
    }
}
