import SwiftUI

/// 「ファイル」メニュー(開く・最近使った項目・画像と本の書き出し)。組み方は `MenuBarCommands` の型コメント。
struct FileMenuCommands: MenuBarCommands {
    let context: MenuBarContext

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // グループ1: 通常の「開く」(単一ウインドウ内で、選んだファイル/フォルダに置き換える)
            // 本のウインドウが手前に無いとき(ウインドウが1枚も無い・環境設定などが手前)も押せる
            // (2026-09-26。Preview・TextEditと同じ)。以前は淡色で、ウインドウをすべて閉じた後に⌘Oが
            // 効かなかった。そのときは「新規ウインドウで開く…」と同じく新しいウインドウで開く。
            Button("Open…") {
                if let focusedAppState {
                    focusedAppState.opening.openWithPanel()
                } else {
                    context.openPickedURLInNewWindow()
                }
            }
            .keyboardShortcut("o", modifiers: .command)

            Divider()

            // グループ2: 新しいウインドウ/タブ
            // 「新規タブで開く…」はここに無い(2026-09-27、利用者の指示。監査 .claude/plans/macos-conventions-audit-2026-09-26.md の 6)。
            // 代わりに Safari・Finder と同じ「新規タブ」⌘T を下に置く ―― 空のタブ(ホーム)を足し、本はそこで開く。
            Button("Open in New Window…") {
                context.openPickedURLInNewWindow()
            }

            // ユーザー要望: Google Chromeのシークレットウインドウに倣った、「開いた本の情報を
            // 一切残さない」ウインドウ。ウェルカム画面から始まり、そこで開いた本(および
            // そこから「新しいタブで開く」したタブ)は履歴・読書位置・ブックマーク等を
            // 書かない(何を書かないかはAppState.isPrivateWindowのコメント参照)。
            // 同じ「新しいウインドウを作る」仲間としてこのグループに置く。ショートカットは
            // 当初Chrome/Safariと同じ⇧⌘Nだったが、改善要望7 段階4(2026-09-13)でファイルブラウザの
            // 「新規フォルダ」をFinderと同じ⇧⌘Nにするため、⌥⌘Nへ移した(ユーザーの指示)。
            //
            // ■ 2項目とも、環境設定「シークレットモードで起動」の値に関わらず常に置く
            // (ユーザーの指示)。設定に応じて1項目のラベルと動作を入れ替える案もあったが、
            //   ・同じ位置の同じ項目が、設定によって別物になるのは分かりにくい
            //   ・メニューを開いている最中に項目数が変わるとmacOS 26で落ちる
            //     (MenuBarMenuGate参照)。設定は別ウインドウから変えられるため、
            //     項目数が動かない形にしておくほうが安全
            // という2点から、常に両方を並べる形にしてある。
            //
            // 「新規ウインドウ」ではなく「新規ノーマルウインドウ」という名前なのは、
            // シークレットが既定の状態では**こちらが例外**になるため。名前だけで
            // どちらが記録の残るウインドウなのか分かるようにしたい(ユーザーの指示)。
            Button("New Normal Window") {
                context.openNewWindow(isPrivate: false)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Private Window") {
                context.openNewWindow(isPrivate: true)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            // 「新規タブ」⌘T(2026-09-27、利用者の指示。Safari・Finder と同じキー)。手前のウインドウにホームのタブを足す。
            // シークレットかどうかはそのウインドウから引き継ぐ(記録の残るタブと残らないタブを同じタブバーに並べない。
            // BookOpenDestination.newTab のコメント)。本のウインドウが手前に無ければ、新しいウインドウを開く(Safari と同じ)。
            Button("New Tab") {
                // File ›「新規タブ」⌘T(2026-09-27)。手前の本のウインドウに、ホームから始まる空のタブを足す。
                //
                // タブバーの「＋」(SwiftUI が"main"の WindowGroup で作り、ContentView.applyWindowLifecycle が見分ける)とは
                // 別の経路で、こちらは自分で開いて自分でタブへ入れるので、見分けの推測を通らない。
                // 本のウインドウが手前に無い(ウインドウが 1 枚も無い・補助ウインドウや環境設定が手前)ときは、Safari と同じく新しいウインドウを
                // 開く。性質は環境設定「シークレットモードで起動」に従う(⌘N と違って性質を名前で選ぶ項目ではないので、起動時のウインドウと同じ)。
                // 手前の本のウインドウ。FocusedValue はキーウインドウのものしか届かないので、補助ウインドウや環境設定が手前のときは
                // メインウインドウ(本のウインドウのまま残る)から引く(Safari も、環境設定が手前でも ⌘T はブラウザのウインドウへタブを足す)。
                let source = self.focusedAppState
                    ?? launchCoordinator.allOpenAppStates.first { $0.hostWindow != nil && $0.hostWindow === NSApp.mainWindow }
                guard let source, source.hostWindow != nil else { return context.openNewWindow(isPrivate: AppPreferences.isPrivateModeDefault) }
                BookWindowOpener.openHome(to: .newTab, from: source, openWindow: openWindow)
            }
            .keyboardShortcut("t", modifiers: .command)

            // 環境設定「ファイルブラウザを有効にする」がOFFの間は、ファイルブラウザの項目を丸ごと省く(2026-09-21。
            // 「サイドパネルを隠す」と同じ省き方。設定は環境設定ウインドウでしか変わらないので、メニューを開いている最中には変わらない)。
            if preferences.fileBrowserFeatureEnabled {
                // ファイルブラウザの新規フォルダ(改善要望7 段階4)。Finderと同じ⇧⌘N。表示中のフォルダに作り、
                // そのまま名前の編集が始まる。ファイルブラウザが出ていない・コンピュータ(ボリュームの一覧)を
                // 表示中は淡色(項目の数は変えない ―― MenuBarMenuGate参照)。
                Button("New Folder") {
                    guard let browser = focusedAppState?.fileBrowser, let folder = browser.currentFolder else { return }
                    browser.operations.newFolder(in: folder)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(menuCheckmarkState?.fileBrowser.canCreateFolder != true)

                Divider()

                // ファイルブラウザで選んだ項目への操作(2026-09-15。Finder のファイルメニューと同じく、ファイルそのものへの
                // 操作をここに置く。HomeMenuCommands.swift の冒頭のコメント)。ファイルブラウザが出ていなければ淡色。
                FileBrowserFileMenuItems(
                    selection: menuCheckmarkState?.fileBrowser.selection,
                    appState: focusedAppState,
                    // メニューバーの文言は起動時の言語で揃える(AppLanguage.menuBarLocale。監査 M-7)。
                    locale: AppLanguage.menuBarLocale
                )
            }

            Divider()

            // グループ3: 現在の本と関連するファイルを開く(同じフォルダ内)
            // 中身はフォーカス中の AppState から読むので、変わった印(siblingBooksRevision)を `.id` に渡して組み直させる
            // (2026-10-04 の監査 M-1。参照の値の変化ではメニューは作り直されず、サブメニューの中身は入力が変わらなければ使い回される ――
            // docs/09「メニューバーのホーム画面の項目」の件数の実測)。
            // 本を開いていないとき・置き場所の無い本(StackNest の本。MangaBook.hasBrowsableLocation)では、サブメニューごと淡色
            // (MenuBarSubmenu ―― `Menu` に `.disabled` は効かない。以前は本が無くても開けて、淡色の 1 項目だけが出た)。
            MenuBarSubmenu(
                "Open File in Same Folder",
                isEnabled: menuCheckmarkState?.shownBook.hasBook == true && menuCheckmarkState?.shownBook.hasBrowsableLocation != false
            ) {
                Group {
                    if let focusedAppState, !focusedAppState.siblingBooks.isEmpty {
                        // 閉包は AppState を弱く掴む(2026-10-25 のリークの点検、実測: このサブメニューの ForEach と項目の閉包が、閉じた
                        // ウインドウの AppState を、次にフォーカスが動いてメニューが組み直されるまで掴んでいた)。外側の閉包が強く掴むと
                        // 内側を weak にしても同じなので、外側で弱くする(#ImplicitStrongCapture)。
                        ForEach(focusedAppState.siblingBooks, id: \.self) { [weak focusedAppState] url in
                            // タイトルは拡張子を除いた名前のため、同名のcbz/epubなど拡張子違いの
                            // 同じ本が同じフォルダに並ぶと見分けがつかない(ユーザー報告)。
                            // 拡張子バッジのプレーンテキスト版を末尾に付けて区別できるようにする。
                            Button(
                                FormatBadgeView.plainTextTitle(
                                    baseName: BookFileName.displayName(forBookID: url.path), bookID: url.path,
                                    locale: AppLanguage.menuBarLocale
                                )
                            ) {
                                focusedAppState?.opening.open(url: url)
                            }
                        }
                    } else {
                        Button("Grant Access to This Folder…") { [weak focusedAppState] in
                            focusedAppState?.grantAccessToCurrentFolder()
                        }
                        .disabled(menuCheckmarkState?.shownBook.hasBook != true)
                    }
                }
                .id(menuCheckmarkState?.siblingBooksRevision ?? 0)
            }

            // ユーザー要望: 画像を直接開いた本(その場限りの本。読書位置もブックマークも
            // 記録されない)から、普通のフォルダの本へ移るための導線。
            // 直前まで見ていた画像のページに着地する(AppState.openAllImagesInCurrentFolder参照)。
            //
            // **条件に関わらず常にこの1項目を置き、.disabledで切り替えること。**
            // メニューを開いている最中に項目数が変わると、macOS 26のメニュー実装が
            // NSRangeExceptionで落ちる(MenuBarMenuGateの型コメント参照)。
            Button("Open All Images in This Folder") {
                focusedAppState?.openAllImagesInCurrentFolder()
            }
            // 対象は画像を直接開いた本だけ(フォルダや書庫の本は既にフォルダ単位で開かれて
            // いる)。表示中のページではなく本の種別で判定するのは、ページ送りのたびに
            // 変わる値をメニューへ渡すと、メニューを開いたままスライドショーでページが
            // 進んだ瞬間にメニューが作り直されてしまうため(MenuBarMenuGate参照)。
            // 画像を直接開いた本のページは構造上すべて画像ファイルなので、これで足りる。
            .disabled(menuCheckmarkState?.shownBook.isTransient != true)

            // ユーザー要望: 現在の本(ファイルまたはフォルダ)をFinderで開く。
            // 「同じフォルダのファイルを開く」と同じ「今の本の場所」に関するグループの
            // 一員として、間に区切り線を挟まずすぐ下に置く。
            //
            // 本を開いていないときは、ホーム画面で選んでいるものに効く(2026-09-15): ファイルブラウザの選択、
            // またはコレクションの中で 1 冊だけ選んでいる本(実体の解決と「本が見つかりません」はその画面が持つ)。
            Button("Show in Finder") { [weak focusedAppState] in
                guard let appState = focusedAppState else { return }
                let home = appState.menu.home
                // 分岐も淡色と同じ写し(画面に出ている本 ―― MenuCheckmarkState.shownBook)で決める(2026-10-04 のレビュー R5-3)。以前は
                // `currentBook` を見たので、ホームから本へ受け渡す間(最長 300ms、画面はホームのまま)はファイルブラウザの選択で
                // 押せた項目が、まだ出ていない新しい本を Finder で示した。
                if let shownURL = appState.menu.shownBook.sourceURL {
                    appState.revealCurrentBookInFinder(shownURL)
                } else if appState.menu.fileBrowser.selection?.canShowInFinder == true,
                          let actions = appState.fileBrowserActions {
                    actions.showInFinder(actions.state?.selectedEntries ?? [])
                } else if let item = home.singleItemTarget {
                    appState.welcomeLibrary?.request(.showItemInFinder(item))
                } else if let path = home.singleSmartBookTarget {
                    // スマートライブラリで選んでいる本(2026-09-23)。在るかの確かめと「本が見つかりません」はその画面が持つ。
                    appState.welcomeLibrary?.request(.showSmartBookInFinder(path))
                }
            }
            // 置き場所の無い本(StackNest の本)を読んでいる間は淡色(MangaBook.hasBrowsableLocation)。
            .disabled(
                menuCheckmarkState?.shownBook.hasBrowsableLocation == false
                    || (menuCheckmarkState?.shownBook.hasBook != true
                        && menuCheckmarkState?.fileBrowser.selection?.canShowInFinder != true
                        && menuCheckmarkState?.home.hasSingleBookTarget != true)
            )
            // 「ファイルブラウザで開く」(改善要望7 段階 8)。本を開いているウインドウからは、行き先は常に
            // 環境設定「ファイルブラウザ」の新規タブ/ウインドウ(FileBrowserReveal)。コレクションの中で選んだ本は、
            // 右クリックと同じくこのウインドウのファイルブラウザへ。
            if preferences.fileBrowserFeatureEnabled {
                Button("Show in File Browser") { [weak focusedAppState] in
                    guard let appState = focusedAppState else { return }
                    // 「Finder で表示」と同じく、画面に出ている本で分ける(レビュー R5-3)。
                    if let shownURL = appState.menu.shownBook.sourceURL {
                        appState.revealCurrentBookInFileBrowser(openWindow: openWindow, shownURL: shownURL)
                    } else if let item = appState.menu.home.singleItemTarget {
                        appState.welcomeLibrary?.request(.showItemInFileBrowser(item))
                    } else if let path = appState.menu.home.singleSmartBookTarget {
                        appState.welcomeLibrary?.request(.showSmartBookInFileBrowser(path))
                    }
                }
                .disabled(
                    menuCheckmarkState?.shownBook.hasBrowsableLocation == false
                        || (menuCheckmarkState?.shownBook.hasBook != true && menuCheckmarkState?.home.hasSingleBookTarget != true)
                )
            }
            // 「コレクションに登録」(2026-09-23、利用者の指示)。読んでいる本を相手にする(ビューアの右クリックと同じ)。
            // ライブラリ機能が OFF の間は出さない。シークレットウインドウ・その場限りの本・本を開いていないときは淡色
            // (AppState.canAddCurrentBookToCollection)。名前は「ホーム」メニューと同じ写し(HomeMenuDirectoryStore)。
            if preferences.libraryFeatureEnabled {
                // 判定は値の写し(MenuCheckmarkState)からも引く ―― `focusedAppState` は参照なので、同じ窓で本が替わっても
                // メニューが組み直されないことがある(2026-10-03、ノーマルの本からシークレットフォルダの本へ移ったときに実機で)。
                // 淡色は押せない Button で描く: メニューバーの `Menu` にも `.disabled` は効かず、親項目は押せる見た目のまま
                // だった(同日、実機の AX で確認。`.contextMenu` の中と同じ ―― DisabledSubmenu)。
                // ライブラリの既定の名前などはメニューバーの言語(起動時の言語)で組む。淡色の題も同じ ―― 以前は表示言語で引いて
                // いたので、実行中に表示言語を替えると、この項目だけが新しい言語になった(2026-10-04 の監査 M-7、実測)。
                MenuBarSubmenu(
                    "Add to Collection",
                    isEnabled: focusedAppState?.canAddCurrentBookToCollection == true
                        && menuCheckmarkState.map({ $0.shownBook.hasBook && !$0.isPrivateWindow && !$0.shownBook.leavesNoRecord }) == true
                ) {
                    MenuNodeItems(nodes: CollectionMenuLibrary.addMenuNodes(
                        for: CollectionMenuLibrary.libraries(
                            from: stores.homeMenuDirectory.directory, locale: AppLanguage.menuBarLocale
                        ),
                        locale: AppLanguage.menuBarLocale
                    ) { [weak focusedAppState, collectionAddingContext = stores.collectionAddingContext] collectionID in
                        // 開いている本をコレクションへ登録し、結果をビューアのトーストに出す(2026-09-23、利用者の指示)。
                        guard let appState = focusedAppState, appState.canAddCurrentBookToCollection,
                              let url = appState.currentBook?.sourceURL else { return }
                        // シークレットフォルダかどうかは、淡色の判定(`canAddCurrentBookToCollection`)で決めた値を渡す(2026-10-04 の監査
                        // X-8・決定 10 の (a) ―― 淡色と登録の判定を食い違わせない)。2026-12-16(要求 Q38・決定 A)から淡色も書く瞬間の
                        // 一覧で決めるので、開いた後にそのフォルダをシークレットフォルダへ足すと、その時から淡色になる。
                        collectionAddingContext.add([url], to: collectionID, in: appState.opening, decidedNotSecret: [url.path]) {
                            [weak appState] message in appState?.postViewerNotice(message)
                        }
                    })
                }
            }

            Divider()

            // グループ4: 開いた履歴から選んで開く
            Menu("Open Recent") {
                // シークレットウインドウがフォーカス中は、(通常ウインドウで作られた)履歴も
                // 見せない(ユーザー要望。AppState.isPrivateWindowのコメント参照)。
                // 空のときは何も並べない(macOS の標準どおり、淡色の「メニューを消去」だけ。2026-09-27、監査 23 ―― それまでは淡色の
                // 「(なし)」を出していた)。
                let showsEntries = !recentFiles.entries.isEmpty && menuCheckmarkState?.isPrivateWindow != true
                if showsEntries {
                    ForEach(recentFiles.entries) { entry in
                        // entry.displayNameは拡張子を除いた名前(RecentFilesStore.Entry参照)。
                        // 同名のcbz/epubなど拡張子違いの同じ本を開いた履歴が並ぶと見分けが
                        // つかない(ユーザー報告)ため、上の「同じフォルダのファイルを開く」と
                        // 同様に拡張子バッジのプレーンテキスト版を末尾に付ける。
                        // bookIDに渡すのはキャッシュ済みのパス。メニューを組み立てる
                        // 時点でブックマークを解決してはいけない(それがメニュー描画を
                        // 止めていた原因。RecentFilesStoreの型コメント参照)。解決は
                        // 実際に選ばれた瞬間だけ行う。
                        Button(
                            FormatBadgeView.plainTextTitle(
                                baseName: entry.displayName, bookID: entry.path, locale: AppLanguage.menuBarLocale
                            )
                        ) {
                            // 開けなければ、開く先になるはずだった窓に理由を知らせる(窓が無ければアラート。2026-10-04 の
                            // 監査 SP-7 = M-4。以前は黙って何もしなかった)。
                            // 解決はメインの外で(RecentFilesStore.resolveForOpening。2026-10-04 の監査 §2-4)。
                            // 開く先の窓は押した時点で決め、その窓の本を置き換えるなら開く意図を進める(解決を待つ間に
                            // その窓で別の本が頼まれたら開かない。BookOpening.Intent、2026-10-04 のレビューの R6-1)。
                            let target = focusedAppState ?? launchCoordinator.frontmostContentAppStateForUnfocusedOpen()
                            recentFiles.resolveForOpening(
                                entry, reportingTo: target,
                                replacesBook: target.map {
                                    BookWindowOpener.destination(
                                        following: preferences.historyOpenBehavior, hasOpenBook: $0.currentBook != nil) == nil
                                } ?? false
                            ) { [weak target] url, intent in
                                FileSystem.beginAccess(url).handOff()
                                // 「最近使った項目を開く」から選んだ本を、環境設定「本を開く」の「履歴から」に従って開く(2026-09-28。
                                // 分岐は `BookWindowOpener.openFollowing`)。内容ウインドウが 1 枚も無ければ、主ウインドウの代わりの新しいウインドウで開く。
                                //
                                // 焦点が無いときの相手は、新しい窓と同じ性質の手前の窓(2026-10-04 の監査 M-8 = O-2。
                                // `LaunchCoordinator.frontmostContentAppStateForUnfocusedOpen`。以前は手前のシークレットウインドウで開いた)。
                                //
                                // - Parameter chosenTarget: 押した時点で決めた相手の窓(解決を待つ間に閉じられていれば、今の焦点から選び直す)。
                                // - Parameter intent: 相手の窓の本を置き換えるときに、押した時点で進めた開く意図(BookOpening.Intent)。
                                let chosenTarget: AppState? = target
                                let isChosenOpen = chosenTarget?.hostWindow != nil
                                guard let target = isChosenOpen
                                    ? chosenTarget : self.focusedAppState ?? launchCoordinator.frontmostContentAppStateForUnfocusedOpen()
                                else {
                                    BookWindowOpener.open(
                                        BookOpenRequest(url), to: .newWindow, from: nil, launchCoordinator: launchCoordinator, openWindow: openWindow,
                                        actsAsPrimaryWindow: true
                                    )
                                    return
                                }
                                BookWindowOpener.openFollowing(
                                    preferences.historyOpenBehavior, BookOpenRequest(url), in: target, intent: isChosenOpen ? intent : nil
                                ) { destination in
                                    BookWindowOpener.open(
                                        BookOpenRequest(url), to: destination, from: target, launchCoordinator: launchCoordinator, openWindow: openWindow)
                                }
                            }
                        }
                    }
                }

                // ユーザー要望: ここに出る履歴を消せるようにしたい。
                //
                // **条件に関わらず常にこの区切り線と項目を置き、.disabledで切り替えること。**
                // メニューを開いている最中に項目数が変わると、macOS 26のメニュー実装が
                // NSRangeExceptionで落ちる(MenuBarMenuGateの型コメント参照)。
                // 上の一覧と違い、こちらは件数が0でも項目そのものは残る。
                //
                // シークレットウインドウがフォーカス中も無効にする。そのウインドウでは
                // 履歴を一切見せない約束なので、見えていないものを消す操作だけができるのは
                // 筋が通らない(上の一覧の出し分けと同じ理由)。
                // 区切り線は一覧があるときだけ(一覧の項目数と一緒に変わるので、上の「項目数を変えない」約束の外にはならない。
                // 一覧の出し分けと同じ条件で、メニューを開いている最中には変わらない)。
                if showsEntries {
                    Divider()
                }
                // ⌘Z で取り消せる(2026-09-27、監査 34)。積むのは手前のウインドウ。
                // 積む先は編集メニューが取り出すのと同じ順で選ぶ(clearMenuUndoTarget。監査 M-3)。
                Button("Clear Menu") {
                    DataUndoStack.removeAllHistory(in: recentFiles, recordingOn: clearMenuUndoTarget)
                }
                .disabled(recentFiles.entries.isEmpty || menuCheckmarkState?.isPrivateWindow == true)
            }
        }

        // Fileメニューの標準「閉じる」(Cmd+W)の直前(=上のグループ2〜4を含むnewItemグループの
        // 直後)に置くグループ。
        //
        // ■ 保存データ/コレクション表紙の読み込み・書き出しはここに無い(2026-09-11)
        // 元は先頭に「読み込み…」「書き出し…」が並んでいたが、**どちらも実際の利用頻度が
        // ごく低い**という指摘を受けて環境設定「読み込みと書き出し」へ移した
        // (DataTransferSettingsViewの型コメント参照)。このメニューに残すのは
        // 「いま開いている本」に効く操作と、本そのものを書き出す操作だけにする。
        CommandGroup(after: .newItem) {
            Divider()
            // 画像のエクスポート機能(要望)。本を開いていないと
            // 実行しようがないため無効化する(EPUB出力・DBインポート/エクスポートと異なり
            // hasBook不問にはしない)。見開き表示中で、かつ実際に2ページとも表示されている
            // (hasPartnerPageDisplayed)ときだけ左右2件+結合の3件を、それ以外(単一ページ表示、
            // または見開き表示中でも横長画像の自動単ページ化等で実際には1枚しか表示されて
            // いない場合)は「このページをエクスポート」の1件のみを出す(ViewerView.
            // contextMenuContentのExport Imageサブメニューと同じ判定基準)。
            // 本が出ていないときは押せない Button で描く(`Menu` + `.disabled` では親が押せる見た目のまま。監査 X-1)。
            MenuBarSubmenu("Export Image", isEnabled: menuCheckmarkState?.shownBook.hasBook == true) {
                if menuCheckmarkState?.viewer.isSpreadMode == true, menuCheckmarkState?.viewer.hasPartnerPageDisplayed == true {
                    Button("Export Right Page…") {
                        focusedAppState?.viewer?.performImageExport(.rightPage)
                    }
                    Button("Export Left Page…") {
                        focusedAppState?.viewer?.performImageExport(.leftPage)
                    }
                    Button("Combine Spread and Export…") {
                        focusedAppState?.viewer?.performImageExport(.mergedSpread)
                    }
                } else {
                    Button("Export This Page…") {
                        focusedAppState?.viewer?.performImageExport(.currentPage)
                    }
                }
            }

            Divider()
            // 8.1節「epub出力」グループ。本を開いていなくても有効(hasBook不問、
            // 「ブックマーク・レイアウトの編集」ウインドウと同じ考え方)。
            //
            // ファイルブラウザで本を 1 冊選んでいるときは、書き出しのウインドウではなくその本を書き出す(2026-09-15。
            // 右クリックの「本の書き出し」と同じ。FileBrowserActions.exportBook)。
            Button("Export as EPUB…") {
                exportFromMenu(.epub)
            }
            // PDF出力(ユーザー要望: EPUB出力と同様、ブックマーク・タイトル・著者名を
            // 埋め込んだPDFを書き出せるようにしたい)。EPUB出力の直下に配置する。
            Button("Export as PDF…") {
                exportFromMenu(.pdf)
            }
            // CBZ出力(ユーザー要望: DB上のメタデータをComicInfo.xmlとして埋め込んだ
            // cbzを書き出せるようにしたい)。PDF出力の直下に配置する。
            Button("Export as CBZ…") {
                exportFromMenu(.cbz)
            }
        }
    }

    /// ファイルメニューの「EPUB/PDF/CBZとして書き出す…」。ファイルブラウザで本を1冊選んでいればその本を書き出し
    /// (右クリックの「本の書き出し」と同じ)、それ以外は従来どおり書き出しのウインドウを開く(2026-09-15)。
    private func exportFromMenu(_ format: BookExportFormat) {
        // 本が出ているかは画面に出ている本の写しで見る(レビュー R5-3。ファイルブラウザの選択の写しと同じ時点の値)。
        if let appState = focusedAppState, !appState.menu.shownBook.hasBook,
           appState.menu.fileBrowser.selection?.canExportBook == true,
           let actions = appState.fileBrowserActions {
            actions.exportBook(actions.state?.selectedEntries ?? [], format: format)
        } else {
            openWindow(id: format.windowID)
        }
    }

    /// 「メニューを消去」を積む先(2026-10-04 の監査 M-3)。編集メニューが取り出すのと同じ順(`dataUndoTarget`)で選び、本のウインドウに
    /// 焦点が無い(環境設定・メタデータの編集ウインドウが手前)ときは、手前のノーマルの本のウインドウへ積む ―― 以前は積まずに消し、
    /// 「⌘Z で取り消せる」が守られなかった。シークレットウインドウへは積まない(履歴を見せない窓に「履歴の削除を取り消す」を出さない)。
    /// どこにも窓が無ければ積まずに消す(macOS の「メニューを消去」と同じく確認もしない)。
    private var clearMenuUndoTarget: DataUndoStack? {
        if let stack = UndoRouter.tool.current { return stack }
        if let focusedAppState { return focusedAppState.isPrivateWindow ? nil : focusedAppState.dataUndo }
        return launchCoordinator.frontmostContentAppState(matchingPrivacy: false)?.dataUndo
    }
}
