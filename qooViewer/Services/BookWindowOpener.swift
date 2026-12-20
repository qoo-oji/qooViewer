import SwiftUI
import AppKit
import Combine

/// 「この本を新しいウインドウ/タブで開く」の**唯一の実装**。
///
/// ■ なぜ切り出したのか
/// この処理はもともと5箇所にコピーされていた ―― メニューバー(QooViewerApp)、ビューアの
/// お気に入り一覧(ウインドウ用とタブ用で2つ)、「お気に入りの編集」ウインドウ(同じく2つ。
/// お気に入りは 2026-10-24 に機能ごと削除)。どれも
///   ①WindowGroupのidを決める → ②セキュリティスコープを渡す → ③開く直前のNSApp.windowsを
///   控える → ④openWindow → ⑤ポーリングで増えたウインドウを見つける → ⑥位置とサイズを
///   決める → ⑦タブなら親へ追加する → ⑧前面に出す
/// という同じ8手順を書いており、実際にコピーごとの食い違いも生じていた
/// (「すでに同じ本を開いているウインドウがあればそれを前面に出す」重複判定と、カスケード
/// 位置が画面からはみ出す場合の押し戻しが、メニューバー版にしか無かった)。
/// サイドパネル等の右クリックメニュー(BookOpenContextMenuItems)を足すにあたり、6つ目の
/// コピーを作らずに済むよう、ここへ集約した。
///
/// 2026-12-20 に、メニューバーの写し(`QooViewerApp.openInNewWindow`・`openNewWindow`・`openNewTab`)もここへ吸収した。主ウインドウの役割を
/// 引き継ぐ経路(Finder/Dockから渡された本を、再利用できるmainウインドウが無いときに受ける場合)も `actsAsPrimaryWindow` で通る。
/// ウインドウは `openWindow` でSwiftUIに作らせる ―― 直接AppKitでNSWindow/NSHostingViewを組み立てると、SwiftUIのScene管理の外側に
/// なり、作成直後にメニューバーのViewerメニューがすべてグレーアウトした。
@MainActor
enum BookWindowOpener {
    /// `request`の本を`destination`で開く。
    ///
    /// - Parameter source: この操作の派生元となるウインドウのAppState。
    ///   シークレットかどうかの引き継ぎ(`BookWindowGroup`)、新しいウインドウのサイズと
    ///   カスケードの基準、タブの追加先(`source.hostWindow`)を、すべてここから取る。
    ///   派生元が無い場合(本を1つも開いていない、独立した編集ウインドウからの操作)はnil。
    ///   nilのときは`.newTab`も新しいウインドウとして開く ―― タブを追加すべき相手が
    ///   存在しないため。
    /// - Parameter onOpened: 実際に開き終えた(または既存のウインドウを前面に出し終えた)
    ///   あとに呼ぶ。「ブックマーク・レイアウトの編集」ウインドウが自分自身を閉じるために使う。
    ///   開けなかった場合(ウインドウが見つからなかった場合)は呼ばれない。
    /// - Parameter actsAsPrimaryWindow: 新しいウインドウが主ウインドウ(LaunchCoordinator.primaryAppState)の役割を引き継ぐ場合はtrue
    ///   (再利用できる既存のmainウインドウが無いときだけ)。派生元は持たず(`source` は nil)、シークレットかどうかは環境設定
    ///   「シークレットモードで起動」に従う。カスケード配置は行わず、前回終了時のフレームで開く(カスケードで上書きすると復元した位置が
    ///   失われる。実機で確認済みのバグ、ユーザー報告)。シークレットウインドウへ回すときも同じ位置に出す ―― 起動時に透明のまま閉じる
    ///   主ウインドウが出るはずだった所で、ずらすと意味も無くずれたように見える(2026-10-03、利用者の指摘)。
    static func open(
        _ request: BookOpenRequest,
        to destination: BookOpenDestination,
        from source: AppState?,
        launchCoordinator: LaunchCoordinator,
        openWindow: OpenWindowAction,
        newWindowFrame: NSRect? = nil,
        actsAsPrimaryWindow: Bool = false,
        onOpened: (() -> Void)? = nil
    ) {
        let newWindowFrame = actsAsPrimaryWindow ? savedMainWindowFrame : newWindowFrame
        let windowGroupID = BookWindowGroup.id(for: destination, inheritingFrom: source)
        let opensPrivately = (windowGroupID == "private")

        // シークレットフォルダの本で、環境設定「常にシークレットウインドウで開く」が ON なら、ノーマルの窓は作らずにシークレットウインドウへ
        // 回す(openSecretBookPrivatelyIfNeeded)。回した先はこの関数へシークレットの行き先で戻ってくるので、ここを二度は通らない。
        // onOpened は回した先が開き終えたときに呼ぶ(開けなければ呼ばない ―― 呼ぶと、編集ウインドウが本も出ないまま閉じる。
        // コードレビューの指摘)。
        if openSecretBookPrivatelyIfNeeded(request, opensPrivately: opensPrivately, source: source,
                                           launchCoordinator: launchCoordinator, openWindow: openWindow,
                                           newWindowFrame: newWindowFrame, onOpened: onOpened) {
            return
        }

        if frontExistingWindowOrHandOff(request, opensPrivately: opensPrivately, launchCoordinator: launchCoordinator) {
            onOpened?()
            return
        }

        presentNewWindow(
            groupID: windowGroupID, value: .book(request), destination: destination,
            source: source, openWindow: openWindow, frameOverride: newWindowFrame
        ) { newWindow in
            if actsAsPrimaryWindow { adoptAsPrimaryWindow(newWindow, launchCoordinator: launchCoordinator) }
            onOpened?()
        }
    }

    /// 選んだ項目を下調べしてから、1 つの要求にまとめて新しいウインドウ/タブで開く(「新規ウインドウで開く…」・ファイルブラウザの
    /// 「本として新規タブ…で開く」)。複数の本は先頭を開いて残りを「次の本・前の本」でたどる(2026-09-27。DroppedBooks)。
    ///
    /// 下調べは Dock・Finder からの「開く」と同じ `ExternalOpenPreparation`(2026-10-04 の監査 O-6)。以前は本を 1 冊も見つけない
    /// (本でないものだけ)と下調べ前の要求のまま新しい窓を開き、**窓を 1 枚作ってからエラーを出していた**。開けるものが無ければ窓を
    /// 作らず、`source` の窓(無ければアラート)に知らせる。本でないので並びに入れなかった数は、従来どおり知らせない(docs/04)。
    ///
    /// - Parameter source: 派生元(`open` と同じ)。下調べの間の札と知らせもここへ出す。
    static func openPrepared(
        _ urls: [URL], to destination: BookOpenDestination, from source: AppState?, order: SiblingBookOrder, locale: Locale,
        launchCoordinator: LaunchCoordinator, openWindow: OpenWindowAction
    ) {
        Task { @MainActor [weak source, weak launchCoordinator] in
            // 新しいタブ・ウインドウはこの窓の本と競わないので、開く意図は取らない。札の「中止」だけを見る。
            let answer = await BookOpening.waitToOpen(in: source?.opening) {
                await FileSystem.run { access in
                    ExternalOpenPreparation.prepareForNewWindow(urls, order: order, locale: locale, access: access)
                }
            }
            guard let answer, let launchCoordinator else { return }
            switch answer {
            case .open(let request):
                open(request, to: destination, from: source, launchCoordinator: launchCoordinator, openWindow: openWindow)
            case .refuse(let message):
                await BookOpenFailure.show(message, locale: locale, toast: source.map { $0.postViewerNotice })
            }
        }
    }

    /// 本を持たない(ホームから始まる)新しいウインドウ/タブを開く(「新規ノーマル/シークレットウインドウ」・「新規タブ」・Dock のメニュー)。
    ///
    /// WindowGroup は"normal"/"private"(値なし)。どちらもシークレットかどうかを固定で持っているので、行き先の選択がそのままウインドウの
    /// 性質になる。"book"を使わない理由は `BookWindowGroup.id(forBrowsing:inheritingFrom:)`。置き方は本の新しいウインドウと同じ
    /// (以前は`openWindow`を呼ぶだけで、違う大きさ・場所に開いていた。ユーザー報告)。基準にできるウインドウが1つも無ければ、起動時の
    /// 主ウインドウと同じく前回終了時のフレームで開く(シークレットウインドウ自身はこのフレームを書き戻さない ――
    /// ContentView.observeMainWindowFrameChanges参照)。
    static func openHome(to destination: BookOpenDestination, from source: AppState?, openWindow: OpenWindowAction) {
        presentNewWindow(
            groupID: BookWindowGroup.id(forBrowsing: destination, inheritingFrom: source), value: nil, destination: destination,
            source: source, openWindow: openWindow, frameOverride: source?.hostWindow == nil ? savedMainWindowFrame : nil
        )
    }

    // MARK: - 開く先の選び方(2026-12-20。履歴と Finder からの「開く」が使う)

    /// 環境設定「本を開く」の「履歴から」「Finderから」に従った開く先。nil は「そのウインドウで開く(置き換える)」。本を表示していない
    /// (ホーム)なら、閉じるべき「現在の本」が無いので設定に関わらず nil。
    nonisolated static func destination(following behavior: FinderOpenBehavior, hasOpenBook: Bool) -> BookOpenDestination? {
        guard hasOpenBook else { return nil }
        switch behavior {
        case .replaceCurrentBook: return nil
        case .newTab: return .newTab
        case .newWindow: return .newWindow
        }
    }

    /// 上の決まりで開く。シークレットかどうかは、新しいタブ・ウインドウへ開くとき `appState` のウインドウを引き継ぐ。
    ///
    /// - Parameter intent: 待ってから開くなら、待ち始めたときの開く意図(BookOpening.Intent)。このウインドウで開くときだけ照合する。
    /// - Parameter openNew: 新しいタブ/ウインドウを開く手(AppDelegate は openWindow を持てないので渡してもらう)。
    /// - Returns: このウインドウで開いた(置き換えた)なら true。サイドパネルを閉じるかどうかの判断に使う(別のタブ/ウインドウに
    ///   開いたときは、一覧から次々に開けるようパネルを残す)。
    @discardableResult
    static func openFollowing(
        _ behavior: FinderOpenBehavior, _ request: BookOpenRequest, in appState: AppState, intent: BookOpening.Intent?,
        openNew: (BookOpenDestination) -> Void
    ) -> Bool {
        if let destination = destination(following: behavior, hasOpenBook: appState.currentBook != nil) {
            openNew(destination)
            return false
        }
        appState.opening.open(request: request, intent: intent)
        return true
    }

    // MARK: - 新しいウインドウの基準

    /// 新しいウインドウ・タブの基準(大きさ・位置・タブの追加先・シークレットかどうかの引き継ぎ)にする、手前の本のウインドウ。
    ///
    /// 以前は`NSApp.keyWindow`そのものを使っていたので、環境設定や道具のウインドウ(ブックマーク・レイアウトの編集、履歴の削除など)が
    /// 手前だと、**そのウインドウの大きさ**で新しいウインドウが開き(高さ 480 前後のものもあり、本のウインドウの最小の大きさを下回る)、
    /// 「新しいタブで開く」ではそのウインドウへタブを足そうとしていた(2026-09-27、表示の切り替えの監査の 14)。キーウインドウが本の
    /// ウインドウでなければ、いちばん手前の本のウインドウ(⌘T と同じ考え方。Safari も環境設定が手前でもブラウザのウインドウを基準にする)。
    /// 本のウインドウが 1 枚も無ければ nil(前回終了時のフレームへ落ちる)。
    static func frontmostBookAppState(_ launchCoordinator: LaunchCoordinator) -> AppState? {
        if let key = NSApp.keyWindow, let focused = launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow === key }) {
            return focused
        }
        return launchCoordinator.frontmostContentAppState()
    }

    /// いま記憶してある主ウインドウのフレーム(起動時に 1 度だけ読む`savedMainWindowFrame`と違い、読むたびに最新)。
    /// キー文字列はContentView.mainWindowFrameDefaultsKeyと同じもの(そちらのコメント参照)。
    static var savedMainWindowFrame: NSRect? {
        guard let saved = (SavedSettings.app.value(forKey: "qooViewer.mainWindowFrame") as String?) else { return nil }
        let rect = NSRectFromString(saved)
        return rect.width > 0 && rect.height > 0 ? rect : nil
    }

    /// 新しいウインドウを作る前の 2 手(2026-12-18 に写しをまとめた。
    /// docs/plans/duplicate-implementations-audit-2026-12-18.md の B16)。
    ///
    /// 1. すでにこの本を開いているウインドウ/タブがあれば、同じ本をもう1つ開く代わりにそれをアクティブにして true を返す
    ///    (タブなら makeKeyAndOrderFront でそのタブも選ばれる)。探す相手は「これから作ろうとしているウインドウと**同じ性質**のもの」
    ///    に限る(記録の残るウインドウで開きたいのにシークレットウインドウが前面に出てきては、開いたつもりの記録がどこにも残らない。
    ///    その逆も同じ)。複数の画像を1冊にまとめる要求は対象外(まとめた本は「同じ本」という同一性を持たない。
    ///    LaunchCoordinator.openAppState(forBookAt:isPrivate:)参照)。StackNest の参照ファイルを StackNest が書き直していたら
    ///    (新しい鍵)、前へ出すだけでなく、そのウインドウで読み込み直す(AppState.reloadIfStackNestReferenceChanged)。
    /// 2. 無ければ、渡しのためのセキュリティスコープを開いて false を返す。上限を超える要求は、この後どのウインドウが受け取っても
    ///    `BookOpening.open(request:)`が弾くので開かない(拒否されるだけの要求のためにURLの数だけ拡張を消費しない ――
    ///    BookOpenRequest.exceedsImageSelectionLimit)。ウインドウ自体は開く ―― 黙って何も起きないより、開いた先でエラーが出るほうがよい。
    static func frontExistingWindowOrHandOff(
        _ request: BookOpenRequest, opensPrivately: Bool, launchCoordinator: LaunchCoordinator
    ) -> Bool {
        if !request.bundlesMultipleImages, let url = request.primaryURL,
           let existingAppState = launchCoordinator.openAppState(forBookAt: url, isPrivate: opensPrivately),
           let existingWindow = existingAppState.hostWindow {
            existingAppState.reloadIfStackNestReferenceChanged(request)
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        if !request.exceedsImageSelectionLimit {
            FileSystem.beginAccess(request.urls).handOff()
        }
        return false
    }

    // MARK: - シークレットフォルダの本をシークレットウインドウで開く(2026-10-03)

    /// その要求をシークレットウインドウへ回すか。ノーマルの行き先で、環境設定「シークレットフォルダの本は常にシークレットウインドウで
    /// 開く」が ON で、要求の本(のどれか)がシークレットフォルダの中にあるとき。値で試せるよう、設定と判定は引数で受ける。
    nonisolated static func shouldOpenPrivately(
        _ request: BookOpenRequest, opensPrivately: Bool, isEnabled: Bool, isSecret: (URL) -> Bool
    ) -> Bool {
        isEnabled && !opensPrivately && request.urls.contains(where: isSecret)
    }

    /// アプリの設定と一覧で決める版(`shouldOpenPrivately` の値を入れたもの)。
    static func shouldOpenSecretBookPrivately(_ request: BookOpenRequest, opensPrivately: Bool) -> Bool {
        shouldOpenPrivately(request, opensPrivately: opensPrivately,
                            isEnabled: AppPreferences.opensSecretFolderBooksPrivately,
                            isSecret: SecretFolderStore.isSecretAppWide)
    }

    /// 回すなら回して true を返す。**`open` は、窓を作る前に**呼ぶ ―― ノーマルの窓が
    /// 一瞬でも出ないように(利用者の要望: 「透明で起動して、透明なまま閉じる」ように、そもそも開いたように見えない)。今の窓で開く所
    /// (BookOpening.open)は窓を作らないので、BookOpening.privateRedirect を経て ContentView がここの `openSecretBookPrivately` を呼ぶ。
    @discardableResult
    static func openSecretBookPrivatelyIfNeeded(
        _ request: BookOpenRequest, opensPrivately: Bool, source: AppState?,
        launchCoordinator: LaunchCoordinator, openWindow: OpenWindowAction, newWindowFrame: NSRect? = nil,
        onOpened: (() -> Void)? = nil
    ) -> Bool {
        guard shouldOpenSecretBookPrivately(request, opensPrivately: opensPrivately) else { return false }
        openSecretBookPrivately(request, source: source, launchCoordinator: launchCoordinator, openWindow: openWindow,
                                newWindowFrame: newWindowFrame, onOpened: onOpened)
        return true
    }

    /// シークレットウインドウで開く。開き先は環境設定(`SecretFolderPrivatePlacement`): いちばん手前のシークレットウインドウのタブ、
    /// その窓の本と入れ替え(どちらも、シークレットウインドウが無ければ新しいシークレットウインドウ)、毎回新しいシークレットウインドウ。同じ本を開いているシークレットウインドウがあれば
    /// それを前に出すだけ(`open` の重複の判定)。
    ///
    /// - Parameter newWindowFrame: 新しいシークレットウインドウを作るときの位置と大きさ。**回さなければ作られていたノーマルの窓の
    ///   位置**を渡す。とくに、窓が 1 つも無い状態で Finder から開いたときは主ウインドウの記憶した
    ///   位置 ―― 起動時に透明のまま閉じる主ウインドウが出るはずだった所 ―― で、ずらすと利用者からは意味も無くずれたように見える
    ///   (2026-10-03、利用者の指摘)。nil なら元の窓を基準にずらす(`placedFrame`)。今の画面に載らない位置(外したディスプレイの
    ///   上など)なら使わない(`visibleFrameOrNil`)。
    /// - Parameter initialEdge, startsSlideshow: 着地の指定とスライドショー。今あるシークレットウインドウで入れ替えるときだけ効く
    ///   (BookOpening.PrivateRedirect のコメント)。
    /// - Parameter quietly: 通り抜けの移動(サイドパネルのフォルダブラウザで画像のフォルダへ入った。`recordsInHistory == false`)から
    ///   回すとき true。`openSecretBookPrivatelyQuietly` のコメント。
    static func openSecretBookPrivately(
        _ request: BookOpenRequest, source: AppState?, launchCoordinator: LaunchCoordinator, openWindow: OpenWindowAction,
        newWindowFrame: NSRect? = nil, initialEdge: InitialPageEdge? = nil, startsSlideshow: Bool = false,
        quietly: Bool = false, onOpened: (() -> Void)? = nil
    ) {
        if quietly, let source {
            openSecretBookPrivatelyQuietly(request, source: source, launchCoordinator: launchCoordinator, openWindow: openWindow)
            return
        }
        let placement = AppPreferences.currentSecretFolderPrivatePlacement
        if placement != .newPrivateWindow, let host = frontmostPrivateAppState(launchCoordinator: launchCoordinator) {
            switch placement {
            case .replaceInPrivateWindow:
                // その窓の本(またはホーム)と入れ替える。同じ本を別のシークレットウインドウで開いていれば、そちらを前に出す
                // (BookOpening.open の重複の判定)。
                host.hostWindow?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                host.opening.open(request: request, initialEdge: initialEdge, startsSlideshow: startsSlideshow)
                onOpened?()
            default:
                open(request, to: .newTab, from: host, launchCoordinator: launchCoordinator, openWindow: openWindow,
                     onOpened: onOpened)
            }
        } else {
            // 大きさ・位置の基準は元の窓(シークレットかどうかは行き先が決める)。決まった位置があればそこ。
            open(request, to: .newPrivateWindow, from: source, launchCoordinator: launchCoordinator, openWindow: openWindow,
                 newWindowFrame: newWindowFrame.flatMap(visibleFrameOrNil), onOpened: onOpened)
        }
    }

    /// 通り抜けの移動から回すとき(2026-10-04 の監査 O-4・決定 4 の (b))。「常にシークレットウインドウで開く」は破らずに回すが、
    /// **焦点を移さず、前回この窓から回したシークレットウインドウのタブを入れ替える**。以前は名指しの「開く」と同じ扱いで、ノーマルの窓の
    /// サイドパネルでシークレットフォルダの中を行き来すると、画像のフォルダへ入るたびにシークレットウインドウへタブが 1 枚ずつ足され、
    /// 焦点もそちらへ移った(実測)。
    ///
    /// - 同じ本をもうシークレットウインドウで出していれば、何もしない(前にも出さない)。
    /// - 前回回した先(`BookOpening.passThroughPrivateTarget`。まだその本を出している・読み込み中のとき)があれば、そこで入れ替える。
    ///   無ければ、前回回した本をいま出しているシークレットウインドウを探す。
    /// - どちらも無い初回は、環境設定の開き先(タブ・入れ替え・新しい窓)のとおりに開き、開いた後で元の窓へ焦点を戻す。開いた窓が
    ///   その時点で分かれば、次の回のためにそれを控える。
    private static func openSecretBookPrivatelyQuietly(
        _ request: BookOpenRequest, source: AppState, launchCoordinator: LaunchCoordinator, openWindow: OpenWindowAction
    ) {
        guard let url = request.primaryURL else { return }
        if let shown = launchCoordinator.openAppState(forBookAt: url, isPrivate: true) {
            source.opening.notePassThroughPrivateTarget(shown, url: url)
            return
        }
        if let target = source.opening.passThroughPrivateTarget(in: launchCoordinator) {
            target.opening.open(request: request, reusesExistingWindow: false)
            // 開いた**後**の意図を控える(この要求そのものは数え終えている。R7-5)。
            source.opening.notePassThroughPrivateTarget(target, url: url)
            return
        }
        // 初回のタブ・窓を作っている最中(まだどの窓か分からない)なら、作り終えてからそこで開く(2026-10-04 のレビューの R7-5。
        // 以前はこの間の通り抜けごとにタブを足し、焦点も一瞬移った)。窓が分からないまま上限を過ぎたら回し直す(RC-6)。
        if source.opening.deferPassThroughWhileTargetIsPending(request) {
            retryPassThroughPendingWhenExpired(source: source, launchCoordinator: launchCoordinator, openWindow: openWindow)
            return
        }
        source.opening.notePassThroughPrivateTargetPending(url: url)
        let sourceWindow = source.hostWindow
        openSecretBookPrivately(
            request, source: source, launchCoordinator: launchCoordinator, openWindow: openWindow,
            onOpened: { [weak source, weak sourceWindow] in
                // 開いた窓はこの時点で手前(キー)にある。次の回の入れ替え先として控えてから、焦点を元の窓へ戻す。
                if let source, let key = NSApp.keyWindow, key !== sourceWindow,
                   let opened = launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow === key && $0.isPrivateWindow }) {
                    source.opening.notePassThroughPrivateTarget(opened, url: url)
                    // 作っている間に来た次の通り抜けは、ここで同じ窓に入れ替える。
                    if let pending = source.opening.takePassThroughPending(), let pendingURL = pending.primaryURL {
                        opened.opening.open(request: pending, reusesExistingWindow: false)
                        source.opening.notePassThroughPrivateTarget(opened, url: pendingURL)
                    }
                } else if let source, let pending = source.opening.takePassThroughPending() {
                    // 開いた窓を見分けられなかった。作っている間に来た次の通り抜けは捨てずに、同じ静かな経路で回し直す
                    // (前回回した本を出しているシークレットウインドウがあればそこで入れ替わる。2026-10-04 のレビューの RC-6 ――
                    // 以前は黙って捨てていた)。
                    openSecretBookPrivatelyQuietly(
                        pending, source: source, launchCoordinator: launchCoordinator, openWindow: openWindow)
                }
                sourceWindow?.makeKeyAndOrderFront(nil)
            })
    }

    /// 初回の窓が分かるのを待つ間に控えた通り抜けを、上限(`BookOpening.passThroughPendingLimit`)を過ぎても窓が分からなければ回し直す
    /// (2026-10-04 のレビューの RC-6)。新しい窓が見つからないと `presentNewWindow` は onOpened を呼ばないので、以前は控えた要求が
    /// 次の通り抜けまで残り、次が来なければ黙って捨てられた。回し直すときも「常にシークレットウインドウで開く」の決まりは守る ――
    /// その間に設定が切れていたら、この窓で開く代わりに鳴らす(移動はもう済んでおり、後から勝手に本を出すと別の頼みに見える)。
    private static func retryPassThroughPendingWhenExpired(
        source: AppState, launchCoordinator: LaunchCoordinator, openWindow: OpenWindowAction
    ) {
        Task { @MainActor [weak source] in
            try? await Task.sleep(for: .seconds(BookOpening.passThroughPendingLimit + 0.1))
            guard let source, source.hostWindow != nil,
                  let pending = source.opening.takeExpiredPassThroughPending() else { return }
            guard shouldOpenSecretBookPrivately(pending, opensPrivately: source.isPrivateWindow) else {
                UserFeedback.beep()
                return
            }
            openSecretBookPrivatelyQuietly(pending, source: source, launchCoordinator: launchCoordinator, openWindow: openWindow)
        }
    }

    /// 今つながっている画面のどれかに十分に載る位置ならそのまま、載らなければ nil(元の窓を基準にずらす側へ倒す)。
    /// 記憶した主ウインドウの位置が、外したディスプレイの上だったときのため(`placedFrame` は画面の内側へ押し戻すが、決め打ちの
    /// 位置にはそれが無い。コードレビューの指摘)。
    static func visibleFrameOrNil(_ frame: NSRect) -> NSRect? {
        let isVisible = NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(frame)
            return overlap.width >= min(frame.width, 200) && overlap.height >= min(frame.height, 100)
        }
        return isVisible ? frame : nil
    }

    /// 画面のいちばん手前にある(最小化されていない)シークレットウインドウ。
    private static func frontmostPrivateAppState(launchCoordinator: LaunchCoordinator) -> AppState? {
        let candidates = launchCoordinator.allOpenAppStates.filter { $0.isPrivateWindow && $0.hostWindow != nil }
        for window in NSApp.orderedWindows where !window.isMiniaturized {
            if let match = candidates.first(where: { $0.hostWindow === window }) { return match }
        }
        return nil
    }

    /// フォルダを`destination`のファイルブラウザで開く(改善要望7 段階3)。
    ///
    /// 本と違って**重複の判定をしない**(同じフォルダを2枚で見るのは普通のこと。
    /// WindowContentRequestの型コメント)。セキュリティスコープの受け渡しは本と同じ10秒
    /// (`AccessScope.handOff`)。受け取った側がFolderAccessStoreの許可で読み直すまでの橋渡し。
    ///
    /// - Parameter item: 開いたフォルダの中で選ぶ項目(「ファイルブラウザで開く」でファイルを示すとき。段階 8)。
    static func openFolder(
        _ folder: URL,
        selecting item: URL? = nil,
        to destination: BookOpenDestination,
        from source: AppState?,
        openWindow: OpenWindowAction
    ) {
        FileSystem.beginAccess(folder).handOff()
        presentNewWindow(
            groupID: BookWindowGroup.id(forBrowsing: destination, inheritingFrom: source),
            value: .browse(folder, selecting: item), destination: destination, source: source,
            openWindow: openWindow
        )
    }

    /// ③〜⑧(型コメントの手順)。本もフォルダもホームも同じ。
    /// - Parameter value: WindowGroup の値。nil ならホームから始まるウインドウ。
    private static func presentNewWindow(
        groupID windowGroupID: String,
        value: WindowContentRequest?,
        destination: BookOpenDestination,
        source: AppState?,
        openWindow: OpenWindowAction,
        frameOverride: NSRect? = nil,
        onOpened: ((NSWindow) -> Void)? = nil
    ) {
        let sourceWindow = source?.hostWindow
        let opensPrivately = (windowGroupID == "private")
        // タブとして開けるのは、追加先のウインドウが実在する場合だけ。
        let asTab = destination.isTab && sourceWindow != nil
        // 位置の指定はタブでないときだけ効く(タブは追加先の窓の大きさになる)。
        let frameOverride = asTab ? nil : frameOverride
        expectNewWindow(
            frame: frameOverride ?? sourceWindow.map { placedFrame(basedOn: $0, asTab: asTab) },
            basedOn: sourceWindow, hidesUntilTabbed: asTab
        )
        let existingWindowIDs = Set(NSApp.windows.map(ObjectIdentifier.init))
        // 窓を作ると頼んだ時点の開く意図の番号を控える(作られた窓が最初の要求を開くときに引き取る。BookOpening.Intent、
        // 2026-10-04 のレビューの RC-2)。
        if let request = value?.bookRequest { BookOpening.noteWindowCreatingRequest(request) }
        if let value {
            openWindow(id: windowGroupID, value: value)
        } else {
            openWindow(id: windowGroupID)
        }

        Task { @MainActor in
            guard let newWindow = await newlyOpenedWindow(excluding: existingWindowIDs) else { return }
            detachIfTabbedWithMismatchedPrivacy(
                newWindow,
                sourceWindow: sourceWindow,
                sourceIsPrivate: source?.isPrivateWindow,
                opensPrivately: opensPrivately,
                asTab: asTab
            )
            if let frameOverride {
                if newWindow.frame != frameOverride { newWindow.setFrame(frameOverride, display: true) }
            } else {
                place(newWindow, basedOn: sourceWindow, asTab: asTab)
            }
            // 透明を戻すのはタブへ入れる**前**(revealIfHiddenUntilTabbed のコメント)。
            revealIfHiddenUntilTabbed(newWindow)
            if asTab, let sourceWindow {
                sourceWindow.addTabbedWindow(newWindow, ordered: .above)
            }
            newWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            onOpened?(newWindow)
        }
    }

    /// `open(actsAsPrimaryWindow: true)` で開いたウインドウに、主ウインドウの役割(primaryAppState)と、位置・大きさの記憶を引き継がせる。
    ///
    /// 前回終了時の位置・大きさは `presentNewWindow` が当て終えている。ContentViewのWindowAccessor(restoreMainWindowFrameIfNeeded)に
    /// 任せないのは、"book"ウインドウグループが`.windowResizability(.contentSize)`のため、WindowAccessorが発火する早いタイミングでは
    /// まだSwiftUI自身の自動リサイズが済んでおらず、後からそちらに上書きされるため(ユーザー報告、実機で確認)。
    private static func adoptAsPrimaryWindow(_ newWindow: NSWindow, launchCoordinator: LaunchCoordinator) {
        // バグ修正(ユーザー報告): この「book」ウインドウは主ウインドウの役割を
        // 引き継ぐが、"main" WindowGroupの通常の起動経路(ContentView.onAppear)を
        // 経由しないため、launchCoordinator.primaryAppStateが自然にはこのウインドウを
        // 指さない。これにより、(1)このウインドウを動かしても位置・サイズが記憶されない
        // (ContentView.observeMainWindowFrameChangesはprimaryAppState === appStateの
        // ときにしか登録されないため)、(2)続けて外部から本を開こうとしたときに
        // 「再利用できる主ウインドウが無い」と誤判定され、このウインドウを再利用せず
        // 毎回新しいウインドウを作ってしまう、という2つの不具合があった
        // (frontmostContentAppStateによる再利用〈application(_:open:)参照〉は本を
        // 表示していれば効くが、位置・サイズの記憶にはprimaryAppState自体の更新が必要)。
        // このウインドウのAppStateを直接見つけ、ここで明示的にprimaryAppStateへ設定する。
        guard let matchedAppState = launchCoordinator.allOpenAppStates.first(where: { $0.hostWindow === newWindow }) else { return }
        launchCoordinator.primaryAppState = matchedAppState

        // バグ修正(ユーザー報告): この「book」ウインドウは主ウインドウの役割を
        // 引き継ぐが、"main" WindowGroupの通常の起動経路(ContentView.onAppear)を
        // 経由しないため、位置・サイズの記憶(ContentView.observeMainWindowFrameChanges
        // 相当)がこのウインドウには自然には効かない。加えて、このウインドウは
        // 「book」WindowGroup(`.windowResizability(.contentSize)`)に属するため、
        // このウインドウ内で別の本へ切り替える(=主ウインドウとして使い続けたまま
        // 外部から別の本を開く)たびに、SwiftUIが新しいコンテンツのサイズに合わせて
        // フレームを自動で調整し直すことがあり(ページ画像のデコード完了を待って
        // 複数回にわたって起こることもある)、これをユーザー操作と誤認してそのまま
        // 保存してしまうと、手動で調整した位置・サイズが本を切り替えるたびに失われる
        // (3冊目までの間で不定期に発生)。"main" WindowGroup
        // (`.windowResizability(.automatic)`)ではコンテンツに合わせた強制的な
        // 再調整が行われないためこの問題は起きない。
        //
        // 「今保存すべき位置・サイズ」をこのTask内だけで完結する状態
        // (desiredFrame/isSettling)として自前で管理する。本の切り替え中
        // (isSettling)は、SwiftUI側の自動調整による移動・リサイズをそのまま
        // 保存せず、代わりにdesiredFrameへ強制的に戻し続ける。切り替え中でない
        // ときの移動・リサイズだけを、正真正銘ユーザーによる操作とみなして
        // desiredFrameを更新・保存する。
        //
        // これらの状態は複数のエスケープするクロージャ(通知の購読とTask)から
        // 読み書きされるため、ローカルのvarではなくPrimaryWindowFrameKeeper
        // (参照型)へまとめて持たせる(理由はそちらの型コメント参照)。
        let keeper = PrimaryWindowFrameKeeper(desiredFrame: newWindow.frame)
        let saveFrame: @Sendable (Notification) -> Void = { notification in
            // queue: .mainで登録するため実行時には必ずMainActor上にいる。
            MainActor.assumeIsolated {
                guard !keeper.isSettling, let window = notification.object as? NSWindow else { return }
                keeper.desiredFrame = window.frame
                SavedSettings.app.set(
                    NSStringFromRect(window.frame), forKey: "qooViewer.mainWindowFrame"
                )
            }
        }
        // バグ修正(ユーザー報告): 以下の購読とタスクは、以前はどちらも後始末を
        // 一切していなかった。
        // (1) didMove/didResizeの購読はトークンすら受け取っておらず、
        //     removeObserverされることが無かった。NotificationCenterのobject:に
        //     よるフィルタはポインタ一致で行われるため、解除し損ねた購読が残って
        //     いる間に、閉じたウインドウとたまたま同じメモリアドレスに新しい
        //     NSWindowが確保されると、その新しいウインドウの移動・リサイズが
        //     「主ウインドウのフレーム」として保存されてしまう
        //     (ViewerView.setUpWindowObserversの末尾、および
        //     ContentView.observeMainWindowFrameChangesと同じ原因)。
        // (2) 下の`for await`のループには終わらせる手段が無く、matchedAppState
        //     (AppState)とlaunchCoordinatorを強参照したまま永久に生き続けていた。
        //     ContentView側でウインドウが閉じるときにhostWindow/primaryAppStateを
        //     nilへ戻して「閉じたら即座に解放される」ようにした意図を、この
        //     タスクが打ち消してしまっていた。
        // ウインドウが閉じる(NSWindow.willCloseNotification)タイミングで、
        // 自分自身を含めて確実に後始末する。
        keeper.tokens.add(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: newWindow, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                keeper.tearDown()
            }
        })
        // バグ修正(ユーザー報告): すぐに登録すると、上のsetFrameによる復元がまだ
        // 完全には収まっておらず、SwiftUI側がこの直後にもう一度自動でフレームを
        // 調整し直すことがあり(このタイミングでもなお微妙にズレることが実機で
        // 確認された)、その調整による移動をユーザー操作と誤認して「復元した値」を
        // 「SwiftUIが調整し直した値」で即座に上書き保存してしまう不具合があった。
        // 少し待ってSwiftUI側の調整が収まってから登録する。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            // この待ち時間の間にウインドウが閉じられていた場合、上の後始末は
            // 既に済んでしまっている。ここで登録すると解除される機会が二度と
            // 訪れないため、何もせずに終える。
            guard !keeper.isWindowClosed else { return }
            keeper.tokens.add(NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification, object: newWindow, queue: .main, using: saveFrame
            ))
            keeper.tokens.add(NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: newWindow, queue: .main, using: saveFrame
            ))
        }
        // 本を切り替えるたびに、切り替わった時点のdesiredFrame(=直前まで表示されて
        // いた本での、ユーザーが最後に調整した値)を目標として、その後しばらくの間
        // 繰り返し再適用し続けることで、後から入るどんな自動調整にも最終的に勝つ
        // ようにする。
        keeper.settlingTask = Task { @MainActor in
            for await _ in matchedAppState.$currentBook.dropFirst().values {
                // 内側のTask.sleepは`try?`で待っているためキャンセルされても
                // そのまま進んでしまう。ウインドウが閉じられた後に保存まで
                // 走らないよう、ループの頭で明示的に確認する。
                guard !Task.isCancelled else { break }
                keeper.isSettling = true
                for _ in 0..<8 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled,
                          launchCoordinator.primaryAppState === matchedAppState,
                          let window = matchedAppState.hostWindow else { break }
                    if window.frame != keeper.desiredFrame {
                        window.setFrame(keeper.desiredFrame, display: true)
                    }
                }
                keeper.isSettling = false
                // 併せて、この保存を「今もこのウインドウが主ウインドウである」場合に
                // 限定する。以前はこの1行が上のガードの外にあったため、既に主ウインドウ
                // ではなくなったウインドウのフレームで上書きされることがあった。
                guard !Task.isCancelled,
                      launchCoordinator.primaryAppState === matchedAppState else { continue }
                SavedSettings.app.set(
                    NSStringFromRect(keeper.desiredFrame), forKey: "qooViewer.mainWindowFrame"
                )
            }
        }
    }

    /// 記録の残るウインドウと残らないウインドウが、同じタブバーに並んでしまうのを防ぐ。
    ///
    /// macOSは「タブ環境設定」(システム設定 › デスクトップとDock ›「書類を開くときはタブで開く」)が
    /// 「常に」のとき、`tabbingMode`が`.automatic`のウインドウを、同じ`tabbingIdentifier`を持つ
    /// 既存のウインドウのタブとして自動的に開く。SwiftUIはWindowGroupごとに別の
    /// `tabbingIdentifier`を振るはずなので、"book"のウインドウが"private"のウインドウへ
    /// 合流することは本来起こらない ―― **これは実機で「起きた」のを直したコードではなく、
    /// 起きた場合の被害が大きいことに対する保険である**(その前提が将来のmacOSで変わっても
    /// 気づけない類の挙動なので、明示的に打ち消しておく)。
    ///
    /// 被害が大きい理由: タイトルバーの「(シークレット)」表示は最前面のタブのぶんしか出ない
    /// ため、両者が同じタブバーに並ぶと、今読んでいる本が記録されるのかどうかを見分けられなく
    /// なる。シークレットウインドウという機能の前提そのものが壊れる。
    ///
    /// 逆に、性質が一致している場合(通常→通常、シークレット→シークレット)にタブへまとまるのは
    /// **ユーザーがOSに設定したとおりの挙動**なので、何もしない。
    private static func detachIfTabbedWithMismatchedPrivacy(
        _ newWindow: NSWindow,
        sourceWindow: NSWindow?,
        sourceIsPrivate: Bool?,
        opensPrivately: Bool,
        asTab: Bool
    ) {
        // 明示的に「新規タブで開く」を選んだ場合は、そもそも派生元の性質を引き継いでいるので
        // 食い違いようがない(BookOpenDestination.newTab参照)。
        guard !asTab, let sourceWindow, let sourceIsPrivate,
              sourceIsPrivate != opensPrivately,
              let group = newWindow.tabGroup, group === sourceWindow.tabGroup
        else { return }
        group.removeWindow(newWindow)
    }

    /// 本・ホームのウインドウ(WindowGroup の窓)になりうるか。新しく出た窓を「いま開いたウインドウ」と見なす所
    /// (`newlyOpenedWindow`・`prepareNextNewWindowOnceShown`・AppDelegate の起動の窓を隠す見張り)が、パネル・シート・アラート・
    /// ツールチップ・文字入力の窓(TUINSWindow)を取り違えないように(2026-10-25 のハング・クラッシュの監査 A4-3)。取り違えると、
    /// そのアラートに枠を当てて透明にしたうえタブへ入れ、本物の新しい窓は置き場所も決まらないまま残った。
    static func isContentWindowCandidate(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.sheetParent == nil && window.styleMask.contains(.titled) && window.canBecomeMain
    }

    /// `openWindow(id:)`で開いたばかりのウインドウのNSWindowを取り出す。openWindowが実際に
    /// NSWindowを作り終えるのは次以降のランループになるため、短い間隔で何度か確認し、新しく
    /// 増えたウインドウを見つける。
    ///
    /// - Parameter existingWindowIDs: openWindowを呼ぶ**直前**のNSApp.windowsから作った集合。
    static func newlyOpenedWindow(excluding existingWindowIDs: Set<ObjectIdentifier>) async -> NSWindow? {
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if let found = NSApp.windows.first(where: {
                !existingWindowIDs.contains(ObjectIdentifier($0)) && isContentWindowCandidate($0)
            }) {
                return found
            }
        }
        return nil
    }

    /// 新しく開いたウインドウ(「新しいウインドウ/タブで開く」および「新規ノーマル/シークレット
    /// ウインドウ」)のサイズ・位置を決める。
    ///
    /// 新しいウインドウのサイズは、元になったウインドウ(`previousKeyWindow`)と同じ大きさに
    /// する。元のウインドウが見つからない場合(環境設定ウインドウがアクティブだった場合など)は
    /// SwiftUIの既定サイズのままにする。
    /// 「新しいタブで開く」の場合は、この後addTabbedWindowで元のウインドウのタブグループに
    /// 加わり、位置は自動的にそのウインドウに揃うため、位置の調整は不要。
    /// 「新しいウインドウで開く」の場合は、元のウインドウとほぼ重なる位置に開かれてしまい
    /// 2枚あることが分かりにくいという指摘を受け、右下方向へ明確にずらして配置する
    /// (Macの標準的な「カスケード」表示を、より分かりやすい間隔で自前に行っている)。
    /// ずらした結果、画面の表示可能領域からはみ出してしまう場合は、はみ出さない範囲に
    /// 収まるよう位置を調整し直す。これにより、元のウインドウがすでに画面いっぱいに
    /// 広がっている場合は(はみ出す分だけ押し戻された結果)実質的にずれない、上下どちらかだけ
    /// いっぱいの場合はその方向だけずれない、という見た目に自然となる(個別に「いっぱいか
    /// どうか」を判定するよりも、この方法の方が中途半端なサイズのウインドウにも正しく対応できる)。
    static func place(_ newWindow: NSWindow, basedOn previousKeyWindow: NSWindow?, asTab: Bool) {
        guard let previousKeyWindow else { return }
        let frame = placedFrame(basedOn: previousKeyWindow, asTab: asTab)
        if newWindow.frame != frame {
            newWindow.setFrame(frame, display: true)
        }
    }

    /// `place(_:basedOn:asTab:)`が決める位置・大きさ。新しいウインドウ自身の値は使わないので、開く前にも求められる
    /// (`expectNewWindow`)。
    static func placedFrame(basedOn previousKeyWindow: NSWindow, asTab: Bool) -> NSRect {
        var frame = NSRect.zero
        frame.size = previousKeyWindow.frame.size
        if asTab {
            frame.origin = previousKeyWindow.frame.origin
        } else {
            let cascadeOffset: CGFloat = 48
            var origin = CGPoint(
                x: previousKeyWindow.frame.origin.x + cascadeOffset,
                y: previousKeyWindow.frame.origin.y - cascadeOffset
            )
            if let visibleFrame = (previousKeyWindow.screen ?? NSScreen.main)?.visibleFrame {
                if origin.x + frame.size.width > visibleFrame.maxX {
                    origin.x = visibleFrame.maxX - frame.size.width
                }
                if origin.x < visibleFrame.minX {
                    origin.x = visibleFrame.minX
                }
                if origin.y + frame.size.height > visibleFrame.maxY {
                    origin.y = visibleFrame.maxY - frame.size.height
                }
                if origin.y < visibleFrame.minY {
                    origin.y = visibleFrame.minY
                }
            }
            frame.origin = origin
        }
        return frame
    }

    // MARK: - 開く前に決めた位置・大きさを、画面に出る前に当てる

    /// これから`openWindow`で開くウインドウの位置・大きさ(2026-09-27、利用者の指摘)。
    ///
    /// ■ なぜ要るか
    /// 位置・大きさは`newlyOpenedWindow`で新しいウインドウを見つけてから`place`で決めていたが、見つかるのは画面に出た後で、
    /// それまでの約 70ms は WindowGroup の既定の大きさ(900×640)で画面の中ほどに出て、開くアニメーションのあと元のウインドウの
    /// 大きさへ飛んでいた(CGWindowList を 4ms おきに読んで実測)。タブで開くときは、タブへ入る前の 1 枚のウインドウとしても見えていた。
    /// そこで開く前に行き先を控え、SwiftUI がウインドウを作るときに`.defaultWindowPlacement`(`pendingWindowPlacement`)で最初の
    /// 位置・大きさとして渡し、画面に出たその場(`prepareNextNewWindowOnceShown`)でも当て直す。ContentView の WindowAccessor
    /// (画面に出てから約 20ms 後)は`applyPendingPlacement`で同じ値を当て直し、`place`も後からもう一度同じ値を当てる
    /// (どこかで当て損ねても、以前と同じ結果に落ちる)。
    ///
    /// - Parameter frame: nil なら位置・大きさは SwiftUI に任せる(隠すだけ)。
    /// - Parameter hidesUntilTabbed: タブで開くとき。タブへ入れるまで透明にしておく(`revealIfHiddenUntilTabbed`で戻す)。
    static func expectNewWindow(frame: NSRect?, basedOn source: NSWindow? = nil, hidesUntilTabbed: Bool) {
        guard frame != nil || hidesUntilTabbed else {
            pendingPlacement = nil
            return
        }
        pendingPlacement = PendingPlacement(
            frame: frame,
            styleMask: source?.styleMask ?? [.titled, .closable, .miniaturizable, .resizable],
            hidesUntilTabbed: hidesUntilTabbed,
            deadline: Date().addingTimeInterval(1)
        )
        prepareNextNewWindowOnceShown(frame: frame, hides: hidesUntilTabbed)
    }

    /// 新しいウインドウに、画面に出たその場で行き先を当てる(タブで開くときは透明にもする)。
    ///
    /// WindowAccessor が呼ばれるのは画面に出てから約 20ms 後で、その間、タブへ入る前の 1 枚のウインドウ(ホーム)が元のウインドウに
    /// 少しずらして重なって見えていた(CGWindowList で実測)。SwiftUI がウインドウを前へ出すとキーウインドウの知らせが同期で届くので、
    /// その場で当てれば最初の描画に間に合う。相手は「控えた時点で無かったウインドウ」だけ。1 秒で見張りをやめる。
    ///
    /// ■ 位置・大きさもここで当てる(2026-09-27、表示の切り替えの監査)
    /// 本を指定して開くウインドウ(`openWindow(id:value:)`)は、`.defaultWindowPlacement`で渡した位置・大きさより**タイトルバーの
    /// 高さ(32pt)だけ上端が下がって短く**作られ、約 20ms 後に WindowAccessor が当て直した瞬間に 32pt 跳んでいた(開くアニメーションの
    /// 途中で跳ぶ。値を渡さない ⌘N では起きない。CGWindowList で実測)。作られたばかりのウインドウにはまだ`.fullSizeContentView`が
    /// 付いていて、中身の領域として渡した矩形がフレームとして使われたと見られる(値の有無で扱いが違う理由は分からない)。
    /// SwiftUI の解釈に頼らず、ここで`.fullSizeContentView`を外して(WindowAccessor が後でするのと同じ)フレームを当てる。
    private static func prepareNextNewWindowOnceShown(frame: NSRect?, hides: Bool) {
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let tokens = NotificationObserverTokens()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            tokens.add(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                MainActor.assumeIsolated {
                    guard let window = notification.object as? NSWindow,
                          !existing.contains(ObjectIdentifier(window)), isContentWindowCandidate(window) else { return }
                    tokens.removeAll()
                    applyPlacement(frame: frame, hides: hides, to: window)
                }
            })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated { tokens.removeAll() }
        }
    }

    struct PendingPlacement {
        let frame: NSRect?
        /// 大きさの基準にしたウインドウのスタイル(フレームから中身の領域を出すため)。
        let styleMask: NSWindow.StyleMask
        let hidesUntilTabbed: Bool
        /// `newlyOpenedWindow`が探すのをやめるまで(約 0.5 秒)より少し長く。過ぎたら、あとから現れた別のウインドウに当てない。
        let deadline: Date
    }

    private static var pendingPlacement: PendingPlacement?

    /// 控えてある行き先を 1 回だけ渡す(期限を過ぎていれば nil)。
    static func takePendingPlacement() -> PendingPlacement? {
        defer { pendingPlacement = nil }
        guard let pendingPlacement, pendingPlacement.deadline > Date() else { return nil }
        return pendingPlacement
    }

    /// 本のウインドウの WindowGroup("book"/"normal"/"private")の`.defaultWindowPlacement`から、SwiftUI がウインドウを作るときに呼ばれる。
    /// 控えてある行き先があれば、それをウインドウの最初の位置・大きさにする(控えは消さない ―― 透明にする指定と、当て損ねたときの
    /// やり直しは WindowAccessor の`applyPendingPlacement`が受け取る)。無ければ WindowGroup の既定のまま。
    ///
    /// `.defaultWindowPlacement`の閉包はメインアクタの外として型付けされているので、控えを読むところだけを
    /// `MainActor.assumeIsolated`に入れ、そこから返すのは Sendable な`CGRect`にする。macOS 26 の SDK では`WindowPlacement`の
    /// Sendable 適合が使えない(unavailable)ので、`WindowPlacement`そのものを assumeIsolated から返すと Swift 6 ではエラー
    /// (2026-09-27、CI の Xcode 26.6。Xcode 27 では通っていた)。
    nonisolated static func pendingWindowPlacement() -> WindowPlacement {
        guard let content = MainActor.assumeIsolated({ pendingContentRect() }) else { return WindowPlacement() }
        return WindowPlacement(content.origin, size: content.size)
    }

    /// 控えてある行き先の中身の領域を、`WindowPlacement`の座標で。
    private static func pendingContentRect() -> CGRect? {
        guard let pendingPlacement, pendingPlacement.deadline > Date(), let frame = pendingPlacement.frame else { return nil }
        // WindowPlacement の位置と大きさは**中身の領域**(タイトルバーを除く)のもので、座標は左上が原点で下向き(主画面の左上が 0)。
        // AppKit のフレームは左下が原点で上向きで、タイトルバーを含む。
        let content = NSWindow.contentRect(forFrameRect: frame, styleMask: pendingPlacement.styleMask)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? content.maxY
        return CGRect(origin: CGPoint(x: content.minX, y: primaryHeight - content.maxY), size: content.size)
    }

    /// 新しく決まったウインドウに、控えてある行き先を当てる(ContentView の WindowAccessor から、ウインドウが決まった最初の 1 回)。
    static func applyPendingPlacement(to window: NSWindow) {
        guard let placement = takePendingPlacement() else { return }
        applyPlacement(frame: placement.frame, hides: placement.hidesUntilTabbed, to: window)
    }

    /// 新しいウインドウに控えた行き先を当て、タブで開くなら透明にする(画面に出たその場の`prepareNextNewWindowOnceShown`と、
    /// WindowAccessor の`applyPendingPlacement`の 2 か所から。どちらが先に来ても同じ結果になる)。
    ///
    /// ■ もうタブに入っているウインドウには何もしない(2026-10-25、利用者の報告)
    /// SMB のボリュームをファイルブラウザの左ペインから「新規タブで開く」としたとき、ウインドウ全体が消え、1〜2 秒後に新しいタブ付きで
    /// 出直した(1 回だけ。再現せず)。タブへ入れる側(`newlyOpenedWindow`)は「`NSApp.windows`に現れた」ことしか見ないので、SwiftUI が
    /// まだ画面に出していない・キーにしていないウインドウを見つけて、透明を戻し(まだ透明でないので何もしない)タブへ入れることがある。
    /// その後に届く SwiftUI の表示やタブへ入れた側の`makeKeyAndOrderFront`のキーウインドウの知らせ、または遅れて来た WindowAccessor が
    /// ここで透明にすると、`addTabbedWindow`で元のタブはもう画面から外れているので、ウインドウがどこにも無くなり、下の 1.5 秒の保険で
    /// 戻るまで消えていた。報告の 1 回は自然には再現しなかったが、WindowAccessor を 150ms 遅らせ画面に出た知らせでは透明にしない細工で
    /// この順番を起こすと、修正前は ⌘T・「新規タブで開く」とも毎回約 1.55 秒消え、修正後は 0ms だった(CGWindowList で実測)。タブに入った後は
    /// 元のウインドウのタブとして見えるのが正しい姿で、位置・大きさもタブのまとまりに従うので、どちらも当てない。
    static func applyPlacement(frame: NSRect?, hides: Bool, to window: NSWindow) {
        guard !isTabbedWithOtherWindows(window) else { return }
        if let frame {
            window.styleMask.remove(.fullSizeContentView)
            if window.frame != frame {
                window.setFrame(frame, display: false)
            }
        }
        guard hides else { return }
        window.alphaValue = 0
        // タブへ入れる側が見つけ損ねた(newlyOpenedWindow が nil を返した)ときに、透明のまま残さない。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak window] in
            MainActor.assumeIsolated { if let window { revealIfHiddenUntilTabbed(window) } }
        }
    }

    /// ほかのウインドウと同じタブのまとまりに入っているか(見えていないウインドウでも`addTabbedWindow`の直後から真。2026-10-25 に実測)。
    static func isTabbedWithOtherWindows(_ window: NSWindow) -> Bool {
        (window.tabbedWindows?.count ?? 0) > 1
    }

    /// `applyPendingPlacement`で透明にしたウインドウを見えるように戻す。
    ///
    /// **タブへ入れる前に呼ぶ**(2026-09-27、表示の切り替えの監査)。`addTabbedWindow`は元のタブをその場で画面から外すが、透明を戻した
    /// 新しいタブが画面に出るのは次の描画で、タブへ入れた後に戻していた間は約 10〜27ms、このアプリのウインドウがどこにも無いフレームが
    /// 出ていた(後ろのデスクトップが透ける。⌘T と「新しいタブで開く」で CGWindowList と画面の取り込みで実測)。新しいウインドウは
    /// 元のウインドウとまったく同じ位置・大きさで作ってある(`placedFrame(asTab: true)`)ので、先に見せても元のウインドウの上に重なる
    /// だけで、ずれて見えることは無い。
    static func revealIfHiddenUntilTabbed(_ window: NSWindow) {
        if window.alphaValue == 0 { window.alphaValue = 1 }
    }
}

/// 「主ウインドウの役割を引き継いだbookウインドウ」1枚ぶんの、位置・サイズ記憶のための状態。
/// `BookWindowOpener.open(actsAsPrimaryWindow: true)`の経路でのみ使う。
///
/// これらは本来ローカル変数で足りる内容だが、複数のエスケープするクロージャ
/// (移動・リサイズ・クローズの購読と、フレームを再適用し続けるTask)が同じ状態を読み書きする。
/// ローカルのvarのままだとSwift 6の並行性チェックが
/// 「'x' mutated after capture by sendable closure」として警告するため、参照型へまとめてある
/// (詳細はNotificationObserverTokensの型コメント参照)。
///
/// @MainActor: 購読はすべて`queue: .main`、Taskも`@MainActor`で走る。@MainActorにしておけば
/// このクラス自体が暗黙にSendableになり、`@Sendable`なクロージャから安全にキャプチャできる。
@MainActor
private final class PrimaryWindowFrameKeeper {
    /// 「今保存すべき位置・サイズ」。ユーザーが最後に自分で調整した値。
    var desiredFrame: NSRect
    /// 本の切り替えに伴うSwiftUI側の自動調整が収まるのを待っている最中かどうか。
    /// この間の移動・リサイズはユーザー操作とみなさず、保存もしない。
    var isSettling = false
    /// ウインドウが既に閉じられたかどうか(遅延して登録される購読が、閉じた後に登録されて
    /// しまわないようにするための確認用)。
    private(set) var isWindowClosed = false
    /// 切り替え後にdesiredFrameを繰り返し再適用するタスク。
    var settlingTask: Task<Void, Never>?
    /// 移動・リサイズ・クローズの購読トークン。
    let tokens = NotificationObserverTokens()

    init(desiredFrame: NSRect) {
        self.desiredFrame = desiredFrame
    }

    /// ウインドウが閉じたときの後始末。購読を自分自身も含めてすべて解除し、タスクを畳む。
    /// settlingTaskをnilに戻すのは、そのタスクのクロージャがこのインスタンスを強参照して
    /// いるため(nilにしないと参照が循環したまま残る)。
    func tearDown() {
        isWindowClosed = true
        tokens.removeAll()
        settlingTask?.cancel()
        settlingTask = nil
    }
}
