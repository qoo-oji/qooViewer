import SwiftUI

/// 「編集」メニュー(取り消し・ブックマーク・レイアウト・メタデータ)。組み方は `MenuBarCommands` の型コメント。
struct EditMenuCommands: MenuBarCommands {
    let context: MenuBarContext

    var body: some Commands {
        // 要望: 標準の「編集」(Edit)メニューのうち、取り消す/やり直す(undoRedo)は
        // このアプリにアンドゥ機能自体が無いため見せかけになってしまうので、空の内容で
        // 置き換えて取り除く。一方カット/コピー/ペースト/すべてを選択(pasteboard)は、
        // ブックマークのリネーム欄・検索欄などの実テキスト編集フィールドで実際に機能する
        // (以前はこのアプリにテキスト編集機能自体が無いという前提でこちらも空にしていたが、
        // それらのフィールドが追加されたことで前提が崩れ、Cmd+Aで全選択できない等の不具合の
        // 原因になっていた。ユーザー報告で発覚)。SwiftUIの既定のpasteboardコマンド group は
        // 現在のファーストレスポンダに応じて自動的に有効/無効を切り替えてくれるため、あえて
        // 独自実装はせずSwiftUIの既定のままにしておく。
        //
        // 改善要望7 段階4(2026-09-13): ファイルブラウザのファイル操作の取り消し/やり直しをここに置く。
        // 題はフォーカス中のウインドウの MenuCheckmarkState(値型)から引く。ファイルブラウザが出ていない・
        // 積まれていないときは淡色(本の表示中に ⌘Z がファイル操作を戻すと、何が戻ったのか見えない)。
        // テキスト欄を編集中なら、ファイル操作ではなくその欄の取り消しへ流す。**そのときは淡色にしない**
        // (2026-09-19 の総点検。以前は淡色の条件がファイル操作の履歴だけで、読み取り専用モード・本の表示中・補助ウインドウでは
        // 欄の ⌘Z が効かなかった ―― TextEditingMenuState の型コメント)。
        CommandGroup(replacing: .undoRedo) {
            // メタデータの編集ウインドウが前にあれば、その窓の取り消し(2026-09-21。MetadataEditorUndoRouter)。
            let metadataWorkspace = MetadataEditorUndoRouter.shared.workspace
            // 保存データの削除の取り消し(2026-09-27、監査 34。DataUndoStack): 道具のウインドウ(ブックマーク・レイアウトの編集、
            // 履歴の削除)が前にあればその窓のもの、本のウインドウではそのウインドウのもの。ファイルブラウザが出ているときは、
            // **その画面で積んだ削除**(帯・吹き出し・メニュー)とファイル操作の新しいほう(2026-10-04 の監査 M-2、§3 の決定 13。
            // DataUndoMenuRoute)。それまではファイルブラウザが出ている間は削除の積み場所を見ず、確認文の「取り消せます」が守られなかった。
            let dataUndoStack = dataUndoTarget
            let fileBrowserShown = isDataUndoTargetOnFileBrowser
            // 道具のウインドウが前にあるときはファイル操作を出さない(今までどおり。その窓の積み場所だけ)。
            let offersFileBrowser = DataUndoRouter.shared.stack == nil
            let undoRoute = DataUndoMenuRoute.choose(
                data: dataUndoStack?.undoTop, fileBrowserShown: fileBrowserShown,
                fileBrowserRecency: offersFileBrowser && menuCheckmarkState?.fileBrowser.undoTitle != nil
                    ? menuCheckmarkState?.fileBrowser.undoRecency ?? 0 : nil
            )
            let redoRoute = DataUndoMenuRoute.choose(
                data: dataUndoStack?.redoTop, fileBrowserShown: fileBrowserShown,
                fileBrowserRecency: offersFileBrowser && menuCheckmarkState?.fileBrowser.redoTitle != nil
                    ? menuCheckmarkState?.fileBrowser.redoRecency ?? 0 : nil
            )
            let undoTitle = metadataWorkspace.map { $0.undoName } ?? {
                switch undoRoute {
                case .data: dataUndoStack?.undoTitle
                case .fileBrowser: menuCheckmarkState?.fileBrowser.undoTitle
                case nil: nil
                }
            }()
            let redoTitle = metadataWorkspace.map { $0.redoName } ?? {
                switch redoRoute {
                case .data: dataUndoStack?.redoTitle
                case .fileBrowser: menuCheckmarkState?.fileBrowser.redoTitle
                case nil: nil
                }
            }()
            let isEditingText = stores.textEditingMenuState.isEditingText
            // 欄を編集中は欄の取り消しなので、題と可否は欄のもの(「タイプ入力を取り消す」。2026-09-27、監査 22 ――
            // TextEditingMenuState の型コメント)。ファイル操作の名前は出さない。
            let textUndo = stores.textEditingMenuState.textUndo
            Button(isEditingText
                   ? textUndo.undoTitle ?? String(localized: "Undo")
                   : undoTitle.map { String(format: String(localized: "Undo %@"), $0) } ?? String(localized: "Undo")) { [weak dataUndoStack] in
                if QooViewerApp.isEditingText {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else if let metadataWorkspace = MetadataEditorUndoRouter.shared.workspace {
                    metadataWorkspace.undo()
                } else if undoRoute == .data {
                    dataUndoStack?.undo()
                } else if undoRoute == .fileBrowser {
                    focusedAppState?.fileBrowser?.operations.undo(shownTitle: undoTitle)
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(isEditingText ? !textUndo.canUndo : undoTitle == nil)
            Button(isEditingText
                   ? textUndo.redoTitle ?? String(localized: "Redo")
                   : redoTitle.map { String(format: String(localized: "Redo %@"), $0) } ?? String(localized: "Redo")) { [weak dataUndoStack] in
                if QooViewerApp.isEditingText {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                } else if let metadataWorkspace = MetadataEditorUndoRouter.shared.workspace {
                    metadataWorkspace.redo()
                } else if redoRoute == .data {
                    dataUndoStack?.redo()
                } else if redoRoute == .fileBrowser {
                    focusedAppState?.fileBrowser?.operations.redo(shownTitle: redoTitle)
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(isEditingText ? !textUndo.canRedo : redoTitle == nil)
        }

        // 「編集」(Edit)メニューの実際の内容。以前は「お気に入り」「レイアウト」という独立したトップレベルメニュー
        // (CommandMenu)だったが、この「編集」メニューへ統合した(要望)。CommandGroup(after: .pasteboard)は、標準のカット/コピー/
        // ペースト/すべてを選択グループの直後に項目を挿入する。ブックマーク→レイアウトのグループの並び順、および各グループ内の
        // 並び順はユーザーの指示により変えていない(お気に入りのグループは 2026-10-24 に機能ごと削除した)。追加・削除は別々の項目では
        // なく、現在のページの登録状態に応じて文言・動作が切り替わる1つのトグル項目にまとめている(ツールバー・コンテキストメニューと同じ)。
        CommandGroup(after: .pasteboard) {
            // ファイルブラウザの「ここに項目を移動」(⌥⌘V。Finder と同じキー。2026-09-15 までは一覧のキー操作だけだった)。
            // ファイルブラウザ機能がOFFの間は出さない。
            // Finder では「ペースト」の ⌥ の代わりの項目だが、ここでは常に見せる。「ペースト」は SwiftUI の標準の群(.pasteboard)の
            // 項目で `.modifierKeyAlternate` を付けられず、群ごと置き換えると手前の欄に合わせた淡色が効かなくなる(監査 16、2026-09-27 に
            // 利用者の判断で「このまま」。「すぐに削除…」のほうは代わりの項目にした ―― HomeMenuCommands.swift)。
            if preferences.fileBrowserFeatureEnabled {
            Button("Move Item Here") { [weak focusedAppState] in
                guard HomeMenuKeyRouting.shouldPerformOnSelection(forwardingTextAction: nil),
                      let actions = focusedAppState?.fileBrowserActions
                else { return }
                // 淡色の判定はペーストボードの写し(FileBrowserState.pasteboardHasFiles)なので古いことがある。押した時点で
                // 確かめ、貼れなければ鳴らして写しを直す(黙っていると押しても何も起きないように見える)。
                guard actions.canPerform(.moveItemHere) else {
                    UserFeedback.beep()
                    actions.state?.refreshPasteboardState()
                    return
                }
                actions.perform(.moveItemHere)
            }
            .homeMenuShortcut("v", modifiers: [.command, .option], isActive: menuCheckmarkState?.fileBrowser.selection != nil)
            .disabled(menuCheckmarkState?.fileBrowser.selection?.canMoveItemHere != true)

            Divider()
            }

            // ホーム画面の検索欄へ(⌘F。本棚はコレクション/本の検索、ファイルブラウザはフォルダの中の検索)。
            // ライブラリもファイルブラウザもスマートライブラリもOFF(本棚を足す前のウェルカム画面)なら、検索する相手が無いので出さない。
            if preferences.libraryFeatureEnabled || preferences.fileBrowserFeatureEnabled
                || preferences.smartLibraryFeatureEnabled {
            Button("Search") { [weak focusedAppState] in
                // 淡色と同じ写し(ホームが出ているか)で断る(レビュー R5-3。以前は `currentBook == nil` で、ホーム → 本の
                // 受け渡しの間は、ホームが出ていて押せるのに何もしなかった)。
                guard let appState = focusedAppState, appState.menu.home.isShown else { return }
                if appState.menu.home.mode == .browser {
                    appState.fileBrowser?.requestSearchFocus()
                } else {
                    appState.welcomeLibrary?.request(.focusSearch)
                }
            }
            .homeMenuShortcut("f", modifiers: .command, isActive: menuCheckmarkState?.home.isShown == true)
            .disabled(menuCheckmarkState?.home.isShown != true)
            }

            // ビューアに出ている本で見る(MenuCheckmarkState.shownBook.hasBook。監査 M-6)。
            let hasBook = menuCheckmarkState?.shownBook.hasBook == true
            // シークレットウインドウがフォーカス中か、記録を残さない本(直接渡された画像から
            // 作った本・一時フォルダに書き出した入れ子の書庫。MangaBook.leavesNoRecord)を表示中は、書き込みを伴う項目(ブックマークの
            // 追加・各編集ウインドウ・レイアウト変更)をすべて無効にする。
            // 一覧(Bookmark List)は読み取りだけなので使える。
            // 変数名がisPrivateのままなのは以前からの経緯だが、判定条件は
            // ViewerViewModel.skipsPersistenceと同じものになっている。
            let isPrivate = menuCheckmarkState.map { $0.isPrivateWindow || $0.shownBook.leavesNoRecord } ?? false
            // 以前はここに、EPUB/PDFのファイル側がレイアウトを規定している本で
            // レイアウト操作をまとめて無効化するためのisLayoutLockedがあった。
            // ユーザー要望によりそのロック自体を廃止したため、レイアウト関連の項目は
            // 「本を開いているかどうか」だけで判定する。

            Divider()

            // グループ1: ブックマーク(追加/削除→編集→一覧の順)
            // 文言は見開きの相方も数える(押したときの動き・ツールバーと同じ。監査 V-3)。
            Button(
                menuCheckmarkState?.isCurrentSpreadBookmarked == true
                    ? "Remove This Page from Bookmarks" : "Add This Page to Bookmarks"
            ) {
                focusedAppState?.viewer?.performViewerAction(.toggleBookmark)
            }
            .disabled(!hasBook || isPrivate)

            // performViewerAction(ViewerViewが表示されている
            // 間だけ登録されるクロージャ)には頼らず、直接openWindowで開く。以前は
            // focusedAppState?.viewer?.performViewerAction(.showBookmarkList)経由だったが、
            // 「ブックマークの編集」がすべての本を横断する構成になった今、この操作は
            // 特定の本が focusedAppState として存在すること自体に依存する理由が無い。
            // それどころか、.id(book.id)によってViewerViewが本の切り替えのたびに
            // 作り直される(ContentView.swift参照)関係で、短時間に連続して本を切り替えた
            // 直後はperformViewerActionの登録が一時的に外れている可能性があり、
            // 「メニューからブックマーク編集を選んでもウインドウが開かない」不具合の
            // 原因になっていた。
            Button("Edit Bookmarks…") {
                launchCoordinator.pendingEditorInitialFocus = .bookmarks
                openWindow(id: "editBookmarks")
            }
            .disabled(isPrivate)

            // ブックマーク一覧を(要望6により)フラットな並びではなくサブメニューにまとめる。
            // 中身は「同じフォルダのファイルを開く」と同じく、変わった印(currentBookmarksRevision)で組み直させる(監査 M-1)。
            // 古い一覧が残っても別の本のページへ飛ばないよう、飛ぶ側でも本を確かめる(ViewerViewModel.jump(to:))。
            MenuBarSubmenu("Bookmark List", isEnabled: hasBook) {
                Group {
                    if let focusedAppState, !focusedAppState.currentBookmarks.isEmpty {
                        // 「同じフォルダのファイルを開く」と同じく AppState を弱く掴む(外側の閉包で)。
                        ForEach(focusedAppState.currentBookmarks, id: \.id) { [weak focusedAppState] bookmark in
                            Button("\(bookmark.name) (\(bookmark.pageIndex + 1))") {
                                focusedAppState?.viewer?.jumpToBookmark(bookmark)
                            }
                        }
                    } else {
                        Text("(No Bookmarks)")
                    }
                }
                .id(menuCheckmarkState?.currentBookmarksRevision ?? 0)
            }

            Divider()

            // グループ2: ページレイアウト制御(設計コンセプト8.2節)。ここではこのビュー自身の
            // @StateObjectであるViewerViewModelへ直接アクセスできないため、「移動」「上の
            // ブックマーク」グループと同じFocusedValueブリッジ
            // (focusedViewerBridge.performLayoutStateChange/performLayoutClear/
            // performAutoLayout)を経由する。項目の有効/無効・件数構成はmenuCheckmarkState
            // (値型。AppState.swiftのコメント参照)の現在値で判定する。
            Button("Auto-Layout Based on Current View") {
                focusedAppState?.viewer?.performAutoLayout?()
            }
            .disabled(!hasBook || isPrivate)

            // ユーザー要望: 「自動でレイアウトする」の下、および下の「レイアウトの編集…」の
            // 上にあった区切り線は削除した(このグループ内は1つの塊として見せる)。

            if menuCheckmarkState?.viewer.hasPartnerPageDisplayed == true {
                // 見開き表示中に実際に2ページとも表示されている場合は、8.2節の通り
                // 左右それぞれのページ用に5項目ずつ(計10項目)並べる。設計doc本文は
                // フラットな10項目を想定しているが、視認性のためLeft Page/Right Pageの
                // サブメニューにまとめている(ViewerView.contextMenuContentのLayoutサブメニューと
                // 同じ考え方)。
                MenuBarSubmenu("Left Page", isEnabled: hasBook && !isPrivate) {
                    layoutMenuItems(
                        target: menuCheckmarkState?.viewer.isRightToLeft == true ? .partner : .current,
                        hasOverride: menuCheckmarkState?.viewer.isRightToLeft == true
                            ? (menuCheckmarkState?.viewer.hasPartnerPageLayoutOverride ?? false)
                            : (menuCheckmarkState?.viewer.hasCurrentPageLayoutOverride ?? false)
                    )
                }

                MenuBarSubmenu("Right Page", isEnabled: hasBook && !isPrivate) {
                    layoutMenuItems(
                        target: menuCheckmarkState?.viewer.isRightToLeft == true ? .current : .partner,
                        hasOverride: menuCheckmarkState?.viewer.isRightToLeft == true
                            ? (menuCheckmarkState?.viewer.hasCurrentPageLayoutOverride ?? false)
                            : (menuCheckmarkState?.viewer.hasPartnerPageLayoutOverride ?? false)
                    )
                }
            } else {
                layoutMenuItems(target: .current, hasOverride: menuCheckmarkState?.viewer.hasCurrentPageLayoutOverride ?? false)
                    .disabled(!hasBook || isPrivate)
            }

            // 「画像を回転」(2026-11-23、ユーザー要望)。見開きで 2 ページとも出ているときは左右を別々に回せるよう、
            // 左のページ・右のページの見出しで分ける(レイアウトの Left Page / Right Page と同じ対応)。記録を残さない本
            // (シークレットウインドウなど)でもメモリの上で回せるので、isPrivate では淡色にしない(ViewerViewModel.rotatePage)。
            MenuBarSubmenu("Rotate Image", isEnabled: hasBook && menuCheckmarkState?.viewer.canRotatePages == true) {
                if menuCheckmarkState?.viewer.hasPartnerPageDisplayed == true {
                    let isRightToLeft = menuCheckmarkState?.viewer.isRightToLeft == true
                    Section("Left Page") {
                        rotationMenuItems(
                            target: isRightToLeft ? .partner : .current,
                            hasOverride: isRightToLeft
                                ? (menuCheckmarkState?.viewer.hasPartnerPageRotationOverride ?? false)
                                : (menuCheckmarkState?.viewer.hasCurrentPageRotationOverride ?? false)
                        )
                    }
                    Section("Right Page") {
                        rotationMenuItems(
                            target: isRightToLeft ? .current : .partner,
                            hasOverride: isRightToLeft
                                ? (menuCheckmarkState?.viewer.hasCurrentPageRotationOverride ?? false)
                                : (menuCheckmarkState?.viewer.hasPartnerPageRotationOverride ?? false)
                        )
                    }
                } else {
                    rotationMenuItems(
                        target: .current, hasOverride: menuCheckmarkState?.viewer.hasCurrentPageRotationOverride ?? false
                    )
                }
            }

            // 「レイアウトの編集…」(8.2節)。4節の「ブックマーク・レイアウトの編集」
            // ウインドウを、4.5節の「レイアウトの編集」用フィルタで開く。本を開いていなくても
            // 有効(hasBook不問。上の「Edit Bookmarks…」と同じ)。
            Button("Edit Layout…") {
                launchCoordinator.pendingEditorInitialFocus = .layout
                openWindow(id: "editBookmarks")
            }
            .disabled(isPrivate)

            // ユーザー要望: 「レイアウトの編集」の下に区切り線を挟んで「メタデータの編集」を
            // 追加する。上の2つ(ブックマーク/レイアウトの編集)と同じく、本を開いていなくても
            // 有効(hasBook不問)。
            Divider()

            //
            // **この項目はいつも「メタデータの編集」ウインドウを開く**(2026-09-23、利用者の指示)。以前は、ホーム画面で
            // 本を 1 冊選んでいるとその本のシートを出していた(2026-09-15)が、シートは右クリックの「メタデータの編集…」に
            // 残し、メニューからは一覧を開く。選んでいる本が DB に登録してあれば、その行を選んで見える位置まで運ぶ
            // (`MetadataEditorReveal`。登録の無い本 ―― 棚やふつうのフォルダを選んでいるときも ―― なら、ただ開くだけ)。
            Button("Edit Metadata…") { [weak focusedAppState] in
                MetadataEditorReveal.shared.request(bookID: metadataRevealTarget(focusedAppState))
                openWindow(id: "editMetadata")
            }
            .disabled(isPrivate)
        }
    }

    /// 編集メニューの「メタデータの編集…」で、ウインドウの一覧から選び出してもらう本(2026-09-23、利用者の指示)。
    ///
    /// ホーム画面で本を 1 冊だけ選んでいるときのその本 ―― ファイルブラウザの選択か、コレクションの中で選んだ 1 冊。
    /// 本の id はパス(`BookLoader` が付ける id。ファイルブラウザから開くシートと同じ引き方)。本を読んでいるウインドウ・
    /// 複数選択・選んでいないときは nil(窓を開くだけ)。**DB に登録があるかはここでは見ない** ―― 一覧に無い本なら
    /// `MetadataWorkspace.reveal` が何もしない。
    private func metadataRevealTarget(_ appState: AppState?) -> String? {
        // 本を読んでいるかは画面に出ている本の写しで見る(レビュー R5-3。ホーム → 本の受け渡しの間はホームの選択が相手)。
        guard let appState, !appState.menu.shownBook.hasBook else { return nil }
        if appState.menu.fileBrowser.selection?.canEditMetadata == true,
           let entries = appState.fileBrowserActions?.state?.selectedEntries, entries.count == 1 {
            return entries[0].url.path
        }
        if let itemID = appState.menu.home.singleItemTarget {
            return collectionStore.item(withID: itemID)?.bookID
        }
        // スマートライブラリで 1 冊だけ選んでいる本(2026-09-23)。
        return appState.menu.home.singleSmartBookTarget
    }

    /// 編集メニューの「取り消す」が相手にする、保存データの削除の積み場所(DataUndoStack)。メタデータの編集ウインドウが前に
    /// あるときは使わない(呼ぶ側が先に見る)。道具のウインドウ(`DataUndoRouter`)が前にあればその窓のもの、無ければ手前の本のウインドウの
    /// もの。**ファイルブラウザが出ているときも本のウインドウのものを返す** ―― ファイル操作とどちらを出すかは `DataUndoMenuRoute` が
    /// 決める(2026-10-04 の監査 M-2、§3 の決定 13。以前はここで nil を返し、その画面の帯・吹き出し・メニューでした削除が「取り消す」に
    /// 出なかった)。
    private var dataUndoTarget: DataUndoStack? {
        guard MetadataEditorUndoRouter.shared.workspace == nil else { return nil }
        if let stack = DataUndoRouter.shared.stack { return stack }
        return focusedAppState?.dataUndo
    }

    /// 本のウインドウの積み場所(道具のウインドウのものでない)を相手にしているときに、ファイルブラウザが出ているか。道具のウインドウが
    /// 前にあるときはファイル操作を出さない(今までどおり)。
    private var isDataUndoTargetOnFileBrowser: Bool {
        guard DataUndoRouter.shared.stack == nil else { return false }
        let home = menuCheckmarkState?.home
        return home?.isShown == true && home?.mode == .browser
    }

    /// 「編集」(Edit)メニュー内のレイアウトグループの、1ページ分の項目群(設計コンセプト3.2節)。
    /// ViewerView.layoutStateMenuItems(forPageIndex:)と同じ構成だが、こちらは
    /// ViewerViewModelへ直接アクセスできないため、focusedAppState経由のクロージャを呼ぶ。
    /// 「レイアウト情報を削除する」は、hasOverride(menuCheckmarkState由来の現在値)が
    /// trueの場合のみ表示する。
    @ViewBuilder
    private func layoutMenuItems(target: LayoutMenuTarget, hasOverride: Bool) -> some View {
        Button("Set as Single Page") {
            focusedAppState?.viewer?.performLayoutStateChange?(target, .single)
        }
        Button("Set as Spread Right Page") {
            focusedAppState?.viewer?.performLayoutStateChange?(target, .spreadRight)
        }
        Button("Set as Spread Left Page") {
            focusedAppState?.viewer?.performLayoutStateChange?(target, .spreadLeft)
        }
        Button("Set as Excluded (Hidden)") {
            focusedAppState?.viewer?.performLayoutStateChange?(target, .excluded)
        }
        if hasOverride {
            Divider()
            Button("Delete Layout Info") {
                focusedAppState?.viewer?.performLayoutClear?(target)
            }
        }
    }

    /// 「画像を回転」の 1 ページ分の項目(PageRotationMenuItems。右クリックメニューと同じ)。
    private func rotationMenuItems(target: LayoutMenuTarget, hasOverride: Bool) -> some View {
        PageRotationMenuItems(hasOverride: hasOverride) { command in
            focusedAppState?.viewer?.performPageRotation(target, command)
        }
    }
}
