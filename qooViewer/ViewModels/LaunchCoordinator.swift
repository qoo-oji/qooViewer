import Foundation
import Combine
import AppKit

/// アプリ全体で一度だけ行いたい初期化と、Finderからの「開く」を受け取る最初のウインドウの
/// 参照を管理する。
///
/// qooViewerは「新しいウインドウで開く」「新しいタブで開く」により複数ウインドウ/タブを
/// 開けるが、次の2つはアプリを起動したときに最初に表示されるウインドウでだけ行いたい
/// (あとから追加したウインドウでは行いたくない)。
/// (1) 「前回開いていた本を自動的に開く」「起動時にフルスクリーンにする」設定の反映
/// (2) Finderで「このアプリケーションで開く」やダブルクリックをしたときに、そのURLを
///     どのウインドウで開くか
/// ContentViewのインスタンスごとに@Stateで管理すると、ウインドウ/タブごとに別々に
/// 判定されてしまう(たとえば新しいウインドウを開くたびに「前回の本」がまた自動的に
/// 開いてしまう)ため、アプリ全体で共有する1つのオブジェクトとして持つ。
@MainActor
final class LaunchCoordinator: ObservableObject {
    /// 上記(1)の初期化処理を既に行ったかどうか。
    @Published var didPerformInitialLaunchActions = false

    /// 「ブックマーク・レイアウトの編集」ウインドウ(BookmarkEditorView)を開く直前に、
    /// どちらの呼び出し元から開かれたかをセットしておく値(設計コンセプト4.5節)。
    /// Windowシーン自体はid一意の単一インスタンス(WindowGroupと違いfor:による値の
    /// パラメータ化ができない)のため、値渡しの代わりにこの共有オブジェクト経由で伝える。
    /// BookmarkEditorView側は.onAppear(初回表示)と.onChange(既に開いている状態で
    /// もう一方の呼び出し元から改めて開かれた場合)の両方でこの値を読み、初期フィルタへ反映する。
    @Published var pendingEditorInitialFocus: EditorInitialFocus?

    /// アプリ起動時、最初に作られたウインドウのAppState。2つ目以降の(新しいウインドウ/タブで
    /// 開いた)ウインドウでは上書きしない。
    ///
    /// バグ修正(ユーザー報告): 以前、SwiftUIの"main" WindowGroupの標準の状態復元
    /// (ウインドウが無い状態から再アクティブ化されたときに、前回のウインドウを復元しようとする
    /// 仕組み)が原因で、ウインドウを閉じてもその中身(@StateObjectのappState)がすぐには
    /// 解放されず、この`weak var`が閉じられたウインドウを指したまま残ることがあった。
    /// QooViewerApp.swiftの"main" WindowGroupで`.restorationBehavior(.disabled)`により
    /// その状態復元自体を無効化したことで解消済み(ウインドウが閉じればappStateも通常通り
    /// 解放され、この`weak var`も自然にnilへ戻るようになった)。念のためQooViewerApp.
    /// application(_:open:)ではprimaryAppState.hostWindowの有無も合わせて確認している。
    weak var primaryAppState: AppState?

    /// 現在開いているすべてのウインドウ/タブのAppStateへの弱参照一覧。
    /// 「すでに開いている本を新しいウインドウ/タブで開こうとしたときに、それを開いている
    /// 既存のウインドウ/タブをアクティブにする」機能のために保持する
    /// (QooViewerApp.openInNewWindow参照)。ウインドウが閉じられればAppStateも解放される
    /// べきなので、配列の要素はweakで保持し、参照が外れたものは都度取り除く
    /// (明示的なunregisterは行わない)。
    private var openAppStates: [WeakAppStateBox] = []

    /// 本を表示しているウインドウ(ContentView)のうち、最後にキーウインドウになったもののAppState。
    /// 「ブックマークの編集」ウインドウ(特定の本のウインドウには属さない独立ウインドウ)が、
    /// 「今読んでいる本」を特定するために参照する。
    ///
    /// @Publishedとweakは同時に付けられない(Swiftの制約)ため、このプロパティ自体は
    /// 素のweak varにしておき、更新はsetActiveBookAppState(_:)経由でのみ行う。その中で
    /// objectWillChange.send()を手動で発行することで、これを@ObservedObject/@EnvironmentObjectで
    /// 観測しているSwiftUI側にも変化が伝わるようにしている。
    ///
    /// 「ブックマークの編集」自身がキーウインドウになってもこの値は
    /// 変わらない(本を表示しているウインドウ(ContentView)がキーウインドウになったときだけ
    /// ViewerView.setUpWindowObserversから更新されるため)。そのため、「ブックマークの編集」を
    /// 開いた後にそのウインドウを操作していても、直前まで読んでいた本の内容を表示し続けられる。
    private(set) weak var activeBookAppState: AppState?

    /// activeBookAppStateを更新する。同じインスタンスなら何もしない(不要なobjectWillChange
    /// 発行を避ける)。
    ///
    /// **そのウインドウで表示している本が替わったときも知らせる**(`activeBookSubscription`。2026-10-04 の監査 BE-6)。以前は
    /// 同じウインドウで「次の本」・履歴から別の本・ホームへ戻る、のどれでも AppState が同じなので何も出さず、「ブックマーク・
    /// レイアウトの編集」ウインドウでは前の本に「読書中」が残り、データの無い前の本の行も一覧に残った(実測。何か別の描き直しが
    /// 起きるまで)。
    func setActiveBookAppState(_ appState: AppState) {
        guard activeBookAppState !== appState else { return }
        objectWillChange.send()
        activeBookAppState = appState
        activeBookSubscription = appState.$currentBook
            .map { $0?.id }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }
    }

    /// `activeBookAppState` の今の本の変化の購読(`setActiveBookAppState`)。
    private var activeBookSubscription: AnyCancellable?

    /// 本のウインドウが閉じる(ContentView の willClose)。その窓が「今読んでいる本」の窓なら、本の変化の購読を外す(2026-10-25 の
    /// リークの点検)。購読は AppState の `@Published currentBook` の中身(今の値 = 表示していた本のページ一覧)を掴むので、
    /// AppState が解放された後も、別の本のウインドウがキーになるまで閉じた窓の本が残った。
    func bookWindowWillClose(_ appState: AppState) {
        guard activeBookAppState === appState else { return }
        activeBookSubscription = nil
    }

    /// 「今読んでいる本」のうち、**記録を残してよいもの**(シークレットウインドウと、記録を残さない本 ―― その場限りの本・
    /// 一時フォルダに書き出した入れ子の書庫 ―― を除く)。保存データを書く独立ウインドウ(「ブックマーク・レイアウトの編集」)は、`activeBookAppState` ではなくこちらを見る。
    ///
    /// 2026-09-23 の監査: 「ブックマーク・レイアウトの編集」は「ウインドウ」メニューからも開けるので、編集メニューの項目を淡色にしても
    /// 入り口は塞がらない。以前はシークレットウインドウで読んでいる本を一覧に足して選び、右ペインからブックマークの追加・レイアウトの
    /// 変更をそのまま DB へ書けた(ページ一覧・サムネイルのディスクキャッシュも書いた)。シークレットウインドウの本でも、通常の
    /// ウインドウで作った保存データがあれば一覧には元から載る ―― それを編集するのは保存データの編集で、読んだ痕跡ではない。
    var activeRecordableBookAppState: AppState? {
        // 記録するかは書き込みの可否と同じ判定(`AppState.recording(forBookID:)` ―― 要求 Q38)。
        guard let appState = activeBookAppState,
              appState.currentBook.map({ appState.recording(forBookID: $0.id) == .kept }) ?? !appState.isPrivateWindow
        else { return nil }
        return appState
    }

    /// このウインドウ/タブのAppStateを、開いているウインドウの一覧に登録する。
    /// ContentView.onAppearで、このウインドウ/タブが正当なものと確認できた時点
    /// (isConfirmedLegitimateWindow参照)で呼ぶ。
    func registerOpenAppState(_ appState: AppState) {
        openAppStates.removeAll { $0.appState == nil }
        guard !openAppStates.contains(where: { $0.appState === appState }) else { return }
        openAppStates.append(WeakAppStateBox(appState: appState))
    }

    /// 指定したURLの本をすでに開いているウインドウ/タブがあれば、そのAppStateを返す。
    /// 「同じ本」かどうかは、プロジェクト内の他の同種の判定(RecentFilesStore・
    /// LastActiveBookStoreなど)に合わせて、URLを正規化などはせずURL.pathの文字列一致で行う。
    ///
    /// - Parameter isPrivate: これから開こうとしているウインドウがシークレットかどうか。
    ///   **同じ性質のウインドウだけを候補にする。** 通常ウインドウで開こうとしたときに、
    ///   同じ本を開いているシークレットウインドウが前面に出てくると、「記録される/されない」
    ///   という性質の違うウインドウを取り違えることになる(開いたつもりの読書位置が
    ///   どこにも残らない)。逆もまた同じ。
    ///
    ///   以前はここが「シークレットウインドウは一律に対象外」だった。それは
    ///   「シークレットは例外で、通常ウインドウが別に居る」ことが前提の書き方で、
    ///   環境設定「シークレットモードで起動」がONだと**候補が1つも無くなる**か、
    ///   逆に性質の違うウインドウを拾ってしまう。性質の一致で見れば、どちらのモードでも
    ///   同じ理屈が通る。
    func openAppState(forBookAt url: URL, isPrivate: Bool) -> AppState? {
        openAppStates.removeAll { $0.appState == nil }
        // 複数枚の画像をまとめた本は対象外。そのsourceURLは「先頭1枚の画像」であって
        // 本そのものではないため、後から同じ画像1枚をFinderで開くと、複数枚を表示している
        // ウインドウが「同じ本」として前面に出てきてしまう(MangaBook.isIdentifiedBySourceURL参照)。
        // 画像1枚の本はsourceURLが本そのものなので、他の形式と同じく重複を防いでよい。
        return openAppStates.first {
            guard let appState = $0.appState, appState.isPrivateWindow == isPrivate else { return false }
            guard appState.currentBook?.isIdentifiedBySourceURL != false else { return false }
            return appState.currentBook?.sourceURL.path == url.path
        }?.appState
    }

    /// 指定したbookID(MangaBook.id、フォルダ/アーカイブファイルのパスと同じ文字列)の本を
    /// すでに開いているウインドウ/タブがあれば、そのAppStateを返す。「ブックマークの編集」
    /// ウインドウ(BookmarkStore)が、左ペインで選択中の本が今開いているかどうか
    /// (開いていればジャンプ・「Add This Page」ボタンを有効化できる)を判定するために使う。
    /// openAppState(forBookAt:)と役割は同じだが、こちらはURLではなくbookID文字列を直接比較する
    /// (MangaBook.id自体がパス文字列そのものであるため、URLを介さず直接比較できる)。
    func openAppState(forBookID bookID: String) -> AppState? {
        openAppStates.removeAll { $0.appState == nil }
        return openAppStates.first {
            guard let appState = $0.appState, appState.actsAsRegularWindow else { return false }
            // 複数枚の画像をまとめた本は対象外(forBookAt:と同じ理由。そのbookIDは開くたびに
            // 変わるランダム値なので理論上一致しないが、対称性のため同じガードを置いておく)。
            guard appState.currentBook?.isIdentifiedBySourceURL != false else { return false }
            return appState.currentBook?.id == bookID
        }?.appState
    }

    /// 現在登録されているすべてのContentViewウインドウ/タブのAppState一覧(本を表示中か
    /// ウェルカム画面かを問わない。nilになった弱参照は都度取り除く)。
    /// 「ブックマークの編集」ウインドウのダブルクリックで、対象の本をまだどこにも開いていない
    /// 場合に「今一番手前にあるコンテンツウインドウ」を探すために使う
    /// (frontmostContentAppState参照)。
    var allOpenAppStates: [AppState] {
        openAppStates.removeAll { $0.appState == nil }
        return openAppStates.compactMap(\.appState)
    }

    /// 登録済みのContentViewウインドウ(本を表示中か、ウェルカム画面かを問わない)のうち、
    /// 現在いちばん手前にあるものを返す。「ブックマークの編集」ウインドウの
    /// ダブルクリックで本を開く/置き換える先を決めるために使う
    /// (BookmarkListView参照)。「ブックマークの編集」「環境設定」など、
    /// ContentView以外のウインドウはAppStateを持たないため、ここで手前にあると判定されることは
    /// ない(ダブルクリックした時点ではそれらのうちのどれかが最前面のはずだが、除外される)。
    /// コンテンツウインドウが1つも開いていない場合はnilを返す。
    /// - Parameter matchingPrivacy: 指定すると、シークレットかどうかが**その値と一致する**
    ///   ウインドウだけを候補にする。Finder等の外部から渡された本
    ///   (AppDelegate.application(_:open:))が、意図と違う性質のウインドウへ流し込まれるのを
    ///   防ぐために使う ―― 記録を残さないつもりの本を記録の残るウインドウで開いてしまう
    ///   (およびその逆)を、どちらの向きにも起こさない。
    ///   nil(既定)なら性質を問わない。操作しているウインドウ自身が対象のとき(そのウインドウが手前にある)だけ
    ///   こちらでよい。焦点の無いメニュー・道具のウインドウ(編集ウインドウなど)から本を開く行き先は
    ///   `frontmostContentAppStateForUnfocusedOpen()` を使う(2026-10-04 の監査 M-8 = O-2。以前はこのコメントが
    ///   「メニュー操作由来は性質を問わないでよい」と書き、編集ウインドウ・最近使った項目からも nil で呼んで、手前の
    ///   シークレットウインドウで読んでいた本を置き換えていた)。
    ///
    ///   以前は`excludingPrivateWindows: Bool`で「シークレットを一律に外す」形だった。
    ///   それは「シークレットは例外で、通常ウインドウが別に居る」ことが前提の書き方で、
    ///   環境設定「シークレットモードで起動」がONだと **外すべきなのは通常ウインドウのほう**に
    ///   反転する(openAppState(forBookAt:isPrivate:)とまったく同じ理由)。
    func frontmostContentAppState(matchingPrivacy: Bool? = nil) -> AppState? {
        let hostWindows = allOpenAppStates.compactMap { appState -> (AppState, NSWindow)? in
            if let matchingPrivacy, appState.isPrivateWindow != matchingPrivacy { return nil }
            guard let window = appState.hostWindow else { return nil }
            return (appState, window)
        }
        guard !hostWindows.isEmpty else { return nil }
        for window in NSApp.orderedWindows {
            if let match = hostWindows.first(where: { $0.1 === window }) {
                return match.0
            }
        }
        // NSApp.orderedWindowsに見つからない場合(通常は起こらないはずだが、念のためのフォール
        // バック)は、登録順の先頭を返す。
        return hostWindows.first?.0
    }

    /// 焦点の無いメニュー(本の窓に焦点が無いときの「最近使った項目」など)・道具のウインドウ(ブックマーク・レイアウトの編集)
    /// から本を開くときの行き先(2026-10-04 の監査 M-8 = O-2)。手前の窓のうち、**新しい窓を作るならなる性質**(環境設定
    /// 「シークレットモードで起動」)と同じ性質のもの。無ければ nil ―― 呼ぶ側はその性質の新しい窓で開く。以前は性質を問わない
    /// 手前の窓で、手前にシークレットウインドウがあるとそこで読んでいた本を置き換え、開いた本の記録も残らなかった
    /// (「最近使った項目」はシークレットウインドウに焦点があると出さないのに、焦点が無いと出して、そこへ開いた)。
    func frontmostContentAppStateForUnfocusedOpen() -> AppState? {
        frontmostContentAppState(matchingPrivacy: AppPreferences.isPrivateModeDefault)
    }
}

/// 配列の要素自体をweakにはできないため、AppStateへの弱参照を1つ持つだけの箱として使う。
private struct WeakAppStateBox {
    weak var appState: AppState?
}

/// 「ブックマーク・レイアウトの編集」ウインドウ(設計コンセプト4節)を、どちらの目的で
/// 開いたか。4.5節の通り、呼び出し元によって初期フィルタが異なる。
enum EditorInitialFocus: Equatable {
    /// 「ブックマークの編集」として開いた場合: 左ペイン=「ブックマークがある本のみ」、
    /// 右ペイン=「ブックマークがあるページのみ」。
    case bookmarks
    /// 「レイアウトの編集」として開いた場合: 左ペイン=「レイアウト情報がある本のみ」、
    /// 右ペイン=「すべて」。
    case layout
}
