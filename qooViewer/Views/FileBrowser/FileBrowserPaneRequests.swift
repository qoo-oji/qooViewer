import AppKit

/// ファイルブラウザの右の一覧(リスト表示・アイコン表示)が、状態(`FileBrowserState`)から受け取る依頼の取り込み(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B12)。2 つの表示がスクロール位置の戻し・焦点・クイックルック・
/// 「この項目を見せて」を「リスト表示と同じ」と書いて写していたのを、ここ 1 つにした。表示ごとに違うのは、項目の矩形の求め方と
/// 端まで見せる動かし方だけ(`FileBrowserPaneDisplay`)。名前の編集の始め方・待たせ方も同じものを使う(下の extension)。
@MainActor
protocol FileBrowserPaneDisplay: FileBrowserListScrollReporting {
    /// この表示の形式(スクロール位置の控えは形式ごと)。
    static var paneMode: FileBrowserViewMode { get }
    var state: FileBrowserState? { get set }
    var actions: FileBrowserActions? { get }
    var requests: FileBrowserPaneRequests { get }
    /// 焦点を受け取る一覧(表・アイコンの格子)。
    var paneListView: NSView? { get }
    /// 項目の矩形(一覧の座標)。`layingOut` なら先にレイアウトを済ませる。
    func paneFrame(ofEntryAt index: Int, layingOut: Bool) -> NSRect?
    /// 項目を端まで最小限に見せる(`FileBrowserRequests.ScrollPlacement.minimal`)。
    func paneScrollToVisible(entryAt index: Int)
    /// 戻る/進むで着いたときの位置の依頼を、この表示で使えるか(表示形式と、アイコン表示なら幅)。
    func paneCanRestore(_ restore: FileBrowserRequests.ScrollRestore) -> Bool
    func showPaneQuickLook(toggles: Bool)

    /// 名前のクリックから編集を始める予約。
    var nameClickRename: FileBrowserNameClickRename { get }
    /// 編集を始める前の、ディスクにまだあるかの確かめ(テストが待つ・差し替える)。
    var nameEditCheck: FileBrowserNameEditCheck { get }
    /// 名前を編集している項目(分からなければ id は nil)と、その欄(アイコン表示ではセル)。編集中でなければ nil。
    var nameEditing: (id: String?, view: NSView)? { get }
    func startNameEditing(at index: Int)
    func endNameEditing(commit: Bool)
}

extension FileBrowserPaneDisplay {
    // MARK: 選択とドラッグ(2 つの表示で同じ)

    /// 一覧が選んだものを状態へ書く。
    /// - Returns: 書いた後の選択の版(一覧はもうその選択を見せているので、表示の側は当てた版として控える)。
    func writeSelection(of indexes: IndexSet) -> Int? {
        guard let state else { return nil }
        let ids = Set(indexes.compactMap { requests.entries[safe: $0]?.id })
        if ids != state.selection { state.selection = ids }
        return state.selectionRevision
    }

    /// 選んでいる項目を開く。
    func openSelection() {
        guard let targets = state?.selectedEntries, !targets.isEmpty else { return }
        actions?.open(targets)
    }

    /// その項目がドロップの受け口になるフォルダ(パッケージでない)なら、そのフォルダ。フォルダへの記号リンク・エイリアスなら先の
    /// フォルダ(Finder と同じ。2026-09-29)。
    func dropFolder(at index: Int) -> URL? {
        guard let entry = requests.entries[safe: index] else { return nil }
        let effective = state?.effective(entry) ?? entry
        return effective.isNavigableFolder ? effective.url : nil
    }

    /// 項目のドラッグが始まった(ボリュームそのものは運ばない)。
    func beginDragOfEntries(at indexes: IndexSet) {
        FileBrowserDragTracker.begin(indexes.compactMap { requests.entries[safe: $0] }.filter { !$0.isVolume }.map(\.url))
    }

    /// 一覧のスクロールビュー。
    var paneScrollView: HomeWheelScrollView? { paneListView?.enclosingScrollView as? HomeWheelScrollView }

    /// 今の一覧の姿(戻る/進むの履歴に添える位置。FileBrowserState.listScrollReporter)。
    var listScrollSnapshot: FileBrowserState.ListScrollSnapshot? {
        guard paneListView?.window != nil, let scroll = paneScrollView else { return nil }
        return FileBrowserState.ListScrollSnapshot(
            folder: requests.displayedFolder, entriesRevision: requests.revision, mode: Self.paneMode,
            origin: scroll.scrollOriginForSaving, width: scroll.contentView.bounds.width
        )
    }

    /// 捨てる一覧の位置を状態へ控え(FileBrowserState.savedScrollOrigins。出しているフォルダのものとして)、位置を答えるのをやめる
    /// (`dismantleNSView`。後から作られた別の一覧が答えているなら、そちらはそのまま)。
    func saveScrollOriginAndStopReporting(of scroll: HomeWheelScrollView) {
        state?.saveScrollOrigin(scroll.scrollOriginForSaving, for: Self.paneMode, folder: requests.displayedFolder)
        if state?.listScrollReporter === self { state?.listScrollReporter = nil }
    }

    /// 選ばれている 1 件の名前をクリックした。ダブルクリックの間隔を待ち、その間に次の操作が無く、まだその 1 件だけを選んでいれば
    /// 編集を始める。
    func nameClicked(at index: Int) {
        guard requests.entries.indices.contains(index) else { return }
        let id = requests.entries[index].id
        nameClickRename.schedule { [weak self] in
            guard let self, paneListView?.window?.isKeyWindow == true, nameEditing == nil, state?.selection == [id],
                  let current = requests.entries.firstIndex(where: { $0.id == id })
            else { return }
            beginNameEditing(at: current)
        }
    }

    /// 名前の編集を始める(依頼・名前のクリックの両方がここを通る)。**名前の欄を編集できる欄にするのは `startNameEditing` だけ**
    /// (ふだんは編集できない欄なので、AppKit が自分の判断で編集を始めることはない)。
    func beginNameEditing(at index: Int) {
        nameClickRename.cancel()
        guard let entry = entryAllowedToEdit(at: index) else { return }
        // ディスクにまだあるかをメインの外で確かめ、答えの後にもう一度同じ判定を通してから始める(FileBrowserNameEditCheck)。
        nameEditCheck.begin(entry, recheck: { [weak self] id in
            guard let self, let index = requests.entries.firstIndex(where: { $0.id == id }), entryAllowedToEdit(at: index) != nil
            else { return nil }
            return index
        }, start: { [weak self] in self?.startNameEditing(at: $0) })
    }

    /// 名前の編集を始めてよい項目(ディスクのほかの条件)。読み取り専用モード・ビューアで開いている本・今の一覧に無い項目では、
    /// 依頼からも名前のクリックからも始めない(FileBrowserNameEditing。開いている本は、打ち終えてから断られていた ―― 2026-09-19 の総点検)。
    func entryAllowedToEdit(at index: Int) -> FileBrowserEntry? {
        guard let actions, let state, nameEditing == nil, requests.entries.indices.contains(index) else { return nil }
        let entry = requests.entries[index]
        return FileBrowserNameEditing.canBegin(
            entry, displayedFolder: requests.displayedFolder, state: state, allowsFileChanges: actions.canChange([entry])
        ) ? entry : nil
    }

    /// 編集を終えるのは状態を変えるので、SwiftUI の更新の外で。**頼んだ時点で編集していた欄のときだけ**(2026-09-15 の 4 回目の監査。
    /// 更新は編集中に何度も来るので、先に積んだ分で確定した後に新しい編集が始まっていると、残りの分がその編集まで確定させた)。
    private func endNameEditingSoon(commit: Bool) {
        DispatchQueue.main.async { [weak self, weak view = nameEditing?.view] in
            guard let self, let view, nameEditing?.view === view else { return }
            endNameEditing(commit: commit)
        }
    }

    /// 名前の編集中か。**編集中は一覧を取り込まない**(2026-09-14 の監査の 5)。以前は描き直しだけを待たせて一覧の写しは
    /// 差し替えていたので、編集中に一覧が読み直される(FSEvents・アプリの再アクティブ化・ボリュームの着脱・他の
    /// ウインドウの操作)と、確定のときに表に出ている古い行番号で新しい写しを引き、**別の
    /// ファイルの名前を変えた**。選択・スクロールの反映も同じ添字ずれを起こすので、まとめて編集の終わりまで待たせる
    /// (`requests.needsSyncAfterEditing`)。
    func holdsSyncWhileEditing(_ state: FileBrowserState, needsRedraw: Bool) -> Bool {
        // 読み取り専用モードを ON にした(ファイルブラウザ機能を OFF にした)。編集中なら打った名前を捨てて終える
        // (確定しても入口が断るだけなので、欄を残さない。2026-09-23、利用者の決定)。
        if state.requests.nameEditingCancelSerial != requests.nameEditingCancelSerial {
            requests.nameEditingCancelSerial = state.requests.nameEditingCancelSerial
            endNameEditingSoon(commit: false)
        }
        guard let editing = nameEditing else { return false }
        let folderChanged = state.currentFolder != requests.displayedFolder
        let listingChanged = state.entriesRevision != requests.revision
        if needsRedraw || folderChanged || listingChanged || state.cutPaths != requests.cutPaths {
            requests.needsSyncAfterEditing = true
        }
        if folderChanged {
            // 編集中に表示するフォルダが変わった(⌘[・戻るボタンは編集欄に焦点があっても効く)なら、打った名前で確定して、待たせていた
            // 取り込みをする(2026-09-15 の 3 回目の監査。画面を古いフォルダのままにしない)。
            endNameEditingSoon(commit: true)
        } else if listingChanged, let id = editing.id,
                  // 編集中に届いた一覧から、編集している項目が消えたか。**表示するフォルダが同じまま**のときだけ ―― フォルダが変わったときは
                  // 打った名前で確定する(それぞれの一覧の `update` のコメント)。消えていたら編集を取りやめる(打った名前で変えようとしても元が無い)。
                  (state.currentFolder == requests.displayedFolder && state.entry(withID: id) == nil) {
            // 編集中の項目が、同じフォルダのまま一覧から消えた(ドラッグで移した・Finder で消した・他のウインドウで名前を変えた)。
            // 打った名前では変えられないので取りやめ、待たせていた一覧を取り込む(`FileBrowserNameEditing` の型コメント)。
            endNameEditingSoon(commit: false)
        }
        return true
    }
}

@MainActor
final class FileBrowserPaneRequests {
    /// いま一覧に出している項目(状態から取り込んだ並び)と、その番号。
    private(set) var entries: [FileBrowserEntry] = []
    private(set) var revision = -1
    /// いま出している一覧のフォルダ(最後に一覧を取り込んだ時点の `state.currentFolder`)。**一覧全体へのドロップ・背景のメニューはこれを使う**
    /// (2026-09-15 の 3 回目の監査。名前の編集中は取り込みを止めるので、`state.currentFolder` は画面と違うフォルダを指しうる)。
    private(set) var displayedFolder: URL?
    /// 取り込んだカットの印。
    var cutPaths: Set<String> = []
    /// 取り込んだ「名前の編集を取りやめて」の通し番号(`FileBrowserState.requests.nameEditingCancelSerial`)。
    fileprivate var nameEditingCancelSerial = 0
    /// 名前の編集中に取り込みを待たせた(編集が終わったら取り込んで描き直す)。
    var needsSyncAfterEditing = false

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
    func adoptListing(from state: FileBrowserState, scrollView: HomeWheelScrollView?) -> Bool {
        if state.currentFolder != displayedFolder { scrollView?.cancelRestore() }
        guard state.entriesRevision != revision || state.currentFolder != displayedFolder else { return false }
        scrollView?.stopCentering()
        revision = state.entriesRevision
        entries = state.entries
        displayedFolder = state.currentFolder
        return true
    }

    /// まだ取り込んでいない「名前の編集を始めて」の依頼を済ませ、その項目の位置を返す(一覧に無ければ nil で、依頼は残す)。
    func takeRenameRequest(from state: FileBrowserState) -> Int? {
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
            // 作り直した直後の一覧で、項目が見えていなければ中央へ ―― 大きさが変わるたびに寄せ直す(`HomeWheelScrollView.centerWhenLaidOut`)。選択が
            // 変わったらやめる。
            display.paneScrollView?.centerWhenLaidOut { [weak display, weak state] in
                guard let display else { return nil }
                if state?.selection.contains(id) != true { display.paneScrollView?.stopCentering() }
                guard state?.selection.contains(id) == true, let index = display.requests.entries.firstIndex(where: { $0.id == id }) else { return nil }
                return display.paneFrame(ofEntryAt: index, layingOut: false)
            }
        }
    }

    /// 項目が見えていなければ一覧の縦の中央へ(`FileBrowserRequests.ScrollPlacement.centeredIfHidden`)。
    private static func centerIfHidden(id: String, in display: FileBrowserPaneDisplay) {
        guard let index = display.requests.entries.firstIndex(where: { $0.id == id }),
              let frame = display.paneFrame(ofEntryAt: index, layingOut: true)
        else { return }
        display.paneScrollView?.scrollToCenterVerticallyIfHidden(frame)
    }
}
