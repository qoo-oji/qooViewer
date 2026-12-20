import AppKit
import Combine
import SwiftUI

/// 1 つのウインドウ(タブ)で「本を開く」こと(2026-12-20 に `AppState` から分けた。docs/plans/book-opening-plan-2026-12-20.md):
/// 読み込み・次の本/前の本・開く意図(後から頼んだ方が勝つ)・開く前の待ちの札・シークレットウインドウへの回し・本のスコープと一時コピー。
///
/// ウインドウの状態(表示中の本・ストア・知らせ)は `AppState` が持ち、ここからは弱く見る(`AppState.opening` がこれを強く持つ。窓が閉じた後に
/// 終わった仕事は、何も書かない)。新しいウインドウ・タブを作るのは `BookWindowOpener`。ここの変化は `AppState` の変化として届く
/// (`AppState.init` の購読) ―― 画面・メニューは今までどおり `AppState` を見ればよい。
@MainActor
final class BookOpening: ObservableObject {
    weak var appState: AppState?
    /// `AppState` の同じ値の写し(ウインドウの一生で変わらない)。
    private let isPrivateWindow: Bool
    /// 共有のディスクキャッシュ(ページ一覧。`BookPageListCache`)を使うか。
    /// **テストのための口**で、既定はこれまでどおり使う ―― テストは実物のアプリと同じ
    /// キャッシュへテスト用の本を残してはいけない(`ViewerViewModel.usesDiskCaches` と同じ話)。
    private let usesPageListCache: Bool

    init(isPrivateWindow: Bool, usesPageListCache: Bool) {
        self.isPrivateWindow = isPrivateWindow
        self.usesPageListCache = usesPageListCache
    }

    /// 本を開いた直後に表示したいページ。「同じフォルダの画像をすべて開く」
    /// (openAllImagesInCurrentFolder)が、直前まで見ていた画像のページへ着地させるために使う。
    ///
    /// ページ番号ではなく`PageRef.id`(=ファイルのパス)で指定する。フォルダを読み直すと
    /// ページ数も並びも変わるため、番号では意味を持たないため。
    ///
    /// **bookIDとの組にしてある。** pageIDだけだと「どの本向けの指定なのか」が失われ、
    /// 読み込みに失敗したときや、待っている間にユーザーが別の本を開いたときに、
    /// 関係のない本へ誤爆する。フォルダの本のidはフォルダのパスなので、開く前に確定できる。
    ///
    /// 消費するのはViewerView(生成時にViewerViewModelへ渡し、onAppearでclearする)。
    /// ポーリングで待つ必要が無いので、既存のBookmarkListView.waitAndJump方式より確実。
    @Published private(set) var pendingInitialPage: PendingInitialPage?

    struct PendingInitialPage: Equatable {
        let bookID: String
        let pageID: String
    }

    /// 次に開く本で、保存された読書位置や環境設定「開始ページ」より優先して着地させたい端。
    /// 環境設定「閲覧中の動作」の「次の本の最初のページへ」「前の本の最後のページへ」専用。
    ///
    /// `pendingInitialPage`と違って本のIDで宛先を絞れない ―― 隣の本のIDは開いてみるまで
    /// 分からないため。代わりに、実際に読み込みを始める`open(request:…)`が毎回この値を
    /// 上書き(指定が無ければnilへ)することで、別の操作で開いた本へ取り違えて効かないように
    /// してある。受け取ったViewerViewは`clearPendingInitialPage()`で必ず捨てる。
    @Published private(set) var pendingInitialEdge: InitialPageEdge?

    /// 次に開く本で、開いたらすぐスライドショーを始めるか。スライドショーが最後のページに達し、環境設定「最後のページで」が
    /// 「次の本へ」「次の本の最初のページへ」だったときだけ true(cooViewer と同じく、次の本でもスライドショーを続ける。
    /// ViewerViewModel.handleSlideshowReachedEnd)。次の本は新しいビューアとして出るので、前のビューアのスライドショーは
    /// 続けられず、ここに積んで引き継ぐ。宛先を本のIDで絞れないのは`pendingInitialEdge`と同じで、扱いも同じ
    /// (`open(request:…)`が毎回上書きし、失敗したら捨て、受け取ったViewerViewは`clearPendingInitialPage()`で捨てる)。
    private(set) var pendingStartsSlideshow = false

    /// ViewerViewが`pendingInitialPage`/`pendingInitialEdge`/`pendingStartsSlideshow`を受け取り終えたあと(onAppear)に呼ぶ。
    /// 一度きりの指定なので、次に同じ本を開き直したときに再適用されないようここで捨てる。
    func clearPendingInitialPage() {
        pendingInitialPage = nil
        pendingInitialEdge = nil
        pendingStartsSlideshow = false
    }
    /// 本を開いた一覧の並び(ライブラリのコレクション・スマートライブラリから開いたとき。`BookSequence`)。
    /// あれば「次の本へ」「前の本へ」はこの並びをたどり、無ければ同じフォルダの本をたどる。本を開くたびに要求の値で
    /// 置き換える(一覧の外から開けば消える)。本を閉じても消える。
    private(set) var bookSequence: BookSequence?

    /// 現在進行中の読み込みタスク。開いている途中でさらに別の本を開こうとした場合、
    /// 古い方の結果でcurrentBookが上書きされてしまわないようキャンセルする。
    ///
    /// `private(set)` にしてあるのは**テストが完了を待ち合わせる**ため
    /// (`await openTask?.value`)。時間で待つ形は書かない(docs/13 の段階 2 の教訓)。
    private(set) var openTask: Task<Void, Never>?

    /// いま本を読み込んでいる最中なら、その進み具合(BookLoadProgress)。読み込んでいない
    /// あいだはnil。ContentViewがこれを見て読み込み中のオーバーレイを出す。
    ///
    /// ユーザー報告以前からの素の状態: 読み込み中は`currentBook`がnilのままなので
    /// ウェルカム画面が出たきりで、大きな入れ子の本を開くと「固まったのか、読んでいるのか」が
    /// 全く分からなかった。
    @Published private(set) var loadingProgress: BookLoadProgress?

    /// いま走っている読み込みの識別子。読み込みは非同期で進み、進捗の通知はメインアクターへ
    /// ホップしてから届くため、**中止した/次の本に切り替わった後に古い通知が遅れて届く**。
    /// そのままloadingProgressへ書くと、消したはずのオーバーレイが復活する。
    /// ViewerViewのactiveViewerTokenと同じ、使い捨てトークンで順序の逆転を解く。
    private var openToken = UUID()
    /// 走っている読み込みが取った「表示中の本のぶん」の控え(`StateBeforeOpen`)。読み込みが済む・やめる・本を閉じると nil。
    /// 読み込みの途中で次の読み込みを始めたら、新しい読み込みはこれを引き継ぐ(`open(request:)` の beforeOpen のコメント)。
    private var loadRestorePoint: StateBeforeOpen?
    /// 窓を作った要求(ContentView の initialRequest)の読み込みの識別子(`open(request:isInitialRequest:)`)。シークレットウインドウへ
    /// 回したとき、元の窓を閉じてよいのは**この読み込みから回したときだけ**(PrivateRedirect.closesUnusedWindow)。
    private var initialOpenToken: UUID?

    /// open(url:)で開いたセキュリティスコープ(開けたものだけ。窓口の `AccessScope`、URL 1 つにつき 1 つ)。
    ///
    /// バグ修正(予防): 以前は`_ = url.startAccessingSecurityScopedResource()`と、開いたきり
    /// 一度も閉じていなかった。Appleのドキュメントは、対になるstopAccessingSecurityScoped
    /// Resource()を呼ばないことについて「カーネルリソースを漏らす。使い果たすと、アプリは
    /// ファイルシステム上の場所を自身のサンドボックスへ追加する能力そのものを失う」と明記して
    /// いる。同一ボリューム内の次/前の本への移動は素のfile URLなのでstartAccessing…がfalseを
    /// 返し何も消費しないが、履歴・コレクションから開いた場合はブックマークから解決した
    /// セキュリティスコープ付きURLなので、開くたびに1つずつ確実に積み上がっていた。
    ///
    /// このウインドウが表示している本は常に1冊なので、次の本を開くとき・本を閉じるとき・
    /// このAppState自体が解放されるときに、直前の本のぶんを1回だけ閉じる。
    /// (BookLayoutEditorViewModel.deinitと同じく、閉じてもPageLoaderが既に開いている
    /// ファイルハンドルは無効にならないため、前の本の読み込みが残っていても影響しない。)
    ///
    /// 1冊がファイル1つとは限らない(Finderで複数選択された画像から組み立てた本)ため配列で持つ。
    /// **開けたものだけ**を入れること。開けなかったURLは何も消費していないので、閉じる対象にも
    /// ならない(素のfile URLでは開けないため、通常この配列は空のままになる)。
    private var securityScopedBookURLs: [AccessScope] = []

    /// **このウインドウが引き受けた一時コピーの本**(入れ子の書庫を一時フォルダへ書き出したもの。`MangaBook.isTemporaryCopy`)のパス。
    ///
    /// 2026-10-04 の監査 SP-4(実測): 本の中身ブラウザの「新しい本として開く」で書き出した一時コピーは、書き出したブラウザの状態(古い本の
    /// もの)が持っていたので、新しい本が開いた直後にその状態が解放されて消え、開いたばかりの本のページが真っ黒になった。寿命は**その本を
    /// 表示している側**が持つ: 開く要求に一時コピーが入っていれば引き受け(`adoptTemporaryCopies`)、表示中の本・直前の本(「直前の本へ戻る」
    /// の行き先)・読み込み中の本のどれでもなくなったら消す(`releaseUnusedTemporaryCopies`)。ウインドウを閉じたら残りも消す(deinit)。
    /// どれも消し損ねても、一時フォルダはアプリの終了時(と次の起動)に片付く(`TemporaryFileStore`)。
    ///
    /// 引き受けるのは本の中身ブラウザが**渡したもの**と、ほかの窓が持っているものだけで、消すのは最後の持ち主が手放したときだけ
    /// (`TemporaryCopyRegistry`。2026-10-05 の監査 A7-2 ―― 以前はパスが一時フォルダの下かだけで引き受けたので、同じ一時コピーを 2 つの窓で
    /// 開くと先に移った窓が消し、一時フォルダそのものを落とすと丸ごと消した)。
    private var ownedTemporaryCopies: Set<String> = []
    /// 読み込み中の要求に入っている一時コピー(まだ表示中の本ではないが、消してはいけない)。
    private var openingTemporaryCopies: Set<String> = []
    /// 一時コピーの持ち主の数(アプリで 1 つ。テストは自前のものを入れる)。
    var temporaryCopies: TemporaryCopyRegistry = .shared

    deinit {
        securityScopedBookURLs.forEach { $0.end() }
        // 持ち主の数はメインの上(deinit はどの糸で走るか決まっていない)。最後の持ち主だったものだけ消す。
        let owned = ownedTemporaryCopies
        guard !owned.isEmpty else { return }
        let registry = temporaryCopies
        Task { @MainActor in
            for key in owned { registry.release(key) }
        }
    }

    /// 開く要求に入っている一時コピーを引き受け、読み込み中として控える(`ownedTemporaryCopies` のコメント)。前の要求の分は控えから外れる。
    private func adoptTemporaryCopies(of request: BookOpenRequest) {
        let copies = Set(request.urls.filter(FileSystem.isTemporaryItem).map(TemporaryCopyRegistry.key))
        openingTemporaryCopies = copies
        for copy in copies where !ownedTemporaryCopies.contains(copy) {
            if temporaryCopies.adopt(copy) { ownedTemporaryCopies.insert(copy) }
        }
        releaseUnusedTemporaryCopies()
    }

    /// 引き受けた一時コピーのうち、表示中の本・直前の本・読み込み中の本のどれでもないものを消す。
    private func releaseUnusedTemporaryCopies() {
        guard !ownedTemporaryCopies.isEmpty else { return }
        var inUse = openingTemporaryCopies
        for url in [appState?.currentBook?.sourceURL, appState?.lastOpenedBook?.sourceURL].compactMap(\.self) {
            inUse.insert(TemporaryCopyRegistry.key(url))
        }
        let unused = ownedTemporaryCopies.subtracting(inUse)
        guard !unused.isEmpty else { return }
        ownedTemporaryCopies.subtract(unused)
        // ほかの窓も持っている一時コピーは消さない(TemporaryCopyRegistry。最後の持ち主が手放したら窓口が消す)。
        for key in unused { temporaryCopies.release(key) }
    }

    /// 引き受けている一時コピー(テストのための口)。
    var temporaryCopyPathsForTesting: Set<String> { ownedTemporaryCopies }

    /// 本を開くパネル(⌘O の「開く…」と「新規ウインドウで開く…」)。フォルダ、または本のファイルを選ばせる。画像は複数選択して1冊として
    /// まとめて開ける(ユーザー要望)。画像以外を複数選んだ場合の扱いは BookOpenRequest に集約。
    static func panel(locale: Locale) -> NSOpenPanel {
        ChoosingPanel.open(
            .filesAndFolders,
            allowsMultiple: true,
            prompt: locale.text("Open"),
            // 画像は複数選択して1冊にまとめられる(BookOpenRequest.init(openingCandidates:)参照)。
            message: locale.text("Choose a book to open. Selecting several images opens them as one book.")
        )
    }

    /// NSOpenPanelでフォルダ、またはzip/rar/7z/pdfファイルを選ばせる
    func openWithPanel() {
        let locale = appState?.preferences?.effectiveLocale ?? .autoupdatingCurrent
        let panel = Self.panel(locale: locale)
        // このウインドウのシート(2026-09-27。WindowSheet)。以前はアプリモーダルで、選ぶ間ほかのウインドウも止まっていた。
        WindowSheet.beginChoosing(panel, for: appState?.hostWindow) { [weak self] urls in
            guard let urls else { return }
            self?.open(urls: urls)
        }
    }

    /// URLが1つ分かっている状態からの読み込み(次の本/前の本への移動、履歴からの
    /// 復元、Fileメニューからの選択など)。実体はopen(request:)。
    func open(
        url: URL, recordsInHistory: Bool = true, reusesExistingWindow: Bool = true,
        initialEdge: InitialPageEdge? = nil, startsSlideshow: Bool = false, intent: Intent? = nil
    ) {
        open(
            request: BookOpenRequest(url, recordsInHistory: recordsInHistory),
            reusesExistingWindow: reusesExistingWindow,
            initialEdge: initialEdge, startsSlideshow: startsSlideshow, intent: intent
        )
    }

    /// ファイルブラウザで画像を開いたとき、その画像のフォルダを本として、その画像のページから開く(環境設定「画像ファイルを開くとき」、
    /// 2026-10-24。FileBrowserImageFileOpening)。フォルダは直下に画像があるので必ず本になる ―― 下調べ(`open(urls:)`)は要らない。
    /// 同じフォルダの本を別のウインドウで開いていれば、そちらを前へ出す(ページはそのまま。`open(request:)` の重複の判定)。
    func open(folder: URL, landingOn page: URL, intent: Intent? = nil) {
        open(request: BookOpenRequest(folder, initialPagePath: page.path), intent: intent)
    }

    /// ウインドウへのドロップ・「開く…」のパネル・ファイルブラウザ(複数を選んで開く/外から落とす)から URL が渡された場合の入口。
    /// 全部が画像なら 1 冊にまとめる(BookOpenRequest)。
    ///
    /// それ以外は**読み込みの前に下調べする**(2026-09-27、ホームの操作の統一。DroppedBooks):
    /// - 1 件で、開けないもの(空のフォルダ・本を含まないフォルダ・対応しないファイル)なら開かずに知らせる。以前はそのまま
    ///   読み込みへ回してエラーになり、**表示中の本まで閉じていた**
    /// - 複数なら、本だけを自然順に並べ(棚は中の本に展開)、先頭を開いて残りを「次の本・前の本」でたどれるようにする。
    ///   以前は先頭の 1 件だけを開き、残りを黙って捨てていた。本でないものがあれば数を知らせる
    ///
    /// 知らせはビューア・ホームの下に出す(`postViewerNotice`)。
    func open(urls: [URL]) {
        guard let request = BookOpenRequest(openingCandidates: urls) else { return }
        guard request.urls.count == 1 else {
            // 画像をまとめた 1 冊。
            open(request: request)
            return
        }
        let order = siblingBookOrder
        let locale = appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale
        var seen = Set<String>()
        let candidates = urls.filter { seen.insert($0.path).inserted }
        // 下調べを待つ間に別の本を頼んだ・読み込みを中止したら、後から来た結果で置き換えない(2026-10-04 の監査 O-7)。
        // 待ち始めるここで「開く意図」を進める(`beginOpenIntent`。2026-10-04 のレビューの R6-1 ―― 以前は待ち始めても何も進めず、
        // 2 つの待つ入口が重なると先に終わった方が開いて、後から頼んだ方が捨てられた)。
        let intent = beginOpenIntent()
        // 下調べの間は札を出す(2026-10-06 の応答性の点検 R2-6。以前は棚のフォルダを落とすと、何も出ないまま一覧を 2〜3 回読んだ)。
        let wait = beginOpenWait(intent: intent)
        openProbeTask = Task { @MainActor [weak self] in
            defer { self?.endOpenWait(wait) }
            // 下調べはファイルを読むので FileSystem の上で(CLAUDE.md「Blocking file I/O goes through FileSystem」。O-7 の付記。以前は
            // `Task.detached` で、応答しない共有ではプールのスレッドを止めていた)。
            if candidates.count == 1, let url = candidates.first {
                let verdict = await FileSystem.run { access in DroppedBooks.single(url, order: order, access: access) }
                guard let self, self.isStillWanted(intent), !self.isOpenWaitCancelled(wait) else { return }
                guard verdict == .open else {
                    self.appState?.postViewerNotice(locale.text("“%@” can’t be opened as a book.", url.lastPathComponent))
                    return
                }
                self.open(request: request, intent: intent)
                return
            }
            let found = await FileSystem.run { access in DroppedBooks.multiple(candidates, order: order, access: access) }
            guard let self, self.isStillWanted(intent), !self.isOpenWaitCancelled(wait) else { return }
            guard let first = found.books.first else {
                self.appState?.postViewerNotice(locale.text("None of the items can be opened as a book."))
                return
            }
            let sequence = found.books.count > 1
                ? BookSequence(entries: found.books.map { .file(path: $0.path) }, position: 0) : nil
            self.open(request: BookOpenRequest(first, sequence: sequence), intent: intent)
            if found.skipped > 0 {
                self.appState?.postViewerNotice(Self.skippedNotice(found.skipped, locale: locale))
            }
        }
    }

    /// 複数を開いたときに、本でないので並びに入れなかった数の知らせ。
    static func skippedNotice(_ count: Int, locale: Locale) -> String {
        count == 1
            ? locale.text("1 item wasn’t opened because it isn’t a book.")
            : locale.text("%lld items weren’t opened because they aren’t books.", count)
    }

    /// ドラッグ&ドロップやFinderからの「開く」、次の本/前の本への移動、Fileメニューからの選択など、
    /// 開く対象が分かっている状態からの読み込みはすべてここを通る。
    ///
    /// フォルダの再帰スキャンやアーカイブの展開は時間がかかることがあるため、
    /// BookLoader.load自体がメインスレッド外で実行される(BookLoader.swiftのコメント参照)。
    /// このメソッド自体は同期のままにして呼び出し側(メニューのボタンアクションなど)を
    /// 変更せずに済むようにしつつ、内部でTaskを使って非同期の読み込みを待つ。
    /// - Parameter reusesExistingWindow: 同じ本が、同じ性質(ノーマル同士/シークレット同士)の
    ///   別のウインドウ/タブで既に開かれている場合に、このウインドウを差し替える代わりに
    ///   **そちらを前面に出して終える**かどうか(ユーザー要望: 同じ本を二重に開かない)。
    ///
    ///   既定はtrue ―― ここを通る経路の大半は、ユーザーが一覧やパネルから「この1冊」を
    ///   名指しした操作だから。falseにするのは、**行き先がユーザーの名指しではなく、この
    ///   ウインドウの中で完結すべき**次の3つだけ:
    ///     ・次の本 / 前の本への移動(openSibling)。読んでいる最中に、たまたま次の本を
    ///       別のウインドウでも開いていたというだけで、このウインドウが進まず別の
    ///       ウインドウが前面に出てきては、ページ送りの延長という操作の性質が壊れる。
    ///     ・フォルダブラウザを移動した先の画像の表示(SidePanelView.moveAndShowImages)。
    ///       こちらも「移動した結果そこが映る」だけの操作で、開く指示ではない。
    ///     ・「このフォルダの画像をすべて開く」(openAllImagesInCurrentFolder)。今見ている
    ///       ページに着地させるためのpendingInitialPageをこのAppStateに積んでから開くので、
    ///       別のウインドウへ渡すと着地先を失う。
    ///   加えて、ウインドウが自分の初期値として受け取った本(ContentView.initialRequest)も
    ///   false ―― そのウインドウは**その本のために作られた**もので、ここで譲ると中身の無い
    ///   ウインドウだけが残る(そもそも作る前にBookWindowOpenerが同じ判定を済ませている)。
    /// - Parameter initialEdge: 開いた本で、読書位置の記憶や環境設定「開始ページ」より優先して
    ///   着地させたい端(`pendingInitialEdge`参照)。指定が無ければ、前の操作が積んだ指定を
    ///   ここで確実に捨てる。
    /// - Parameter startsSlideshow: 開いた本ですぐスライドショーを始めるか(`pendingStartsSlideshow`参照)。
    ///   `initialEdge`と同じく、指定が無ければ前の操作が積んだ指定をここで捨てる。
    /// - Parameter isInitialRequest: 窓を作った要求そのものを開く(ContentView の onAppear だけが true)。シークレットウインドウへ
    ///   回したときに、本を出さないまま残る窓を閉じてよいかの判定に使う(`initialOpenToken`)。
    /// - Parameter step: 次の本・前の本(一覧の並びを含む)として開くときの向きと並びの残り(`BookStep`)。開いた本が画像の本でない
    ///   EPUB なら、同じ向きへ飛ばして次を試す(2026-10-04 の監査 O-1・決定 2 の (c))。シークレットウインドウへ回したら、その本を
    ///   「越えた」ことにする(O-10・決定 3。`passedOverBook`)。
    ///
    /// - Parameter intent: 待ってから開く入口が、待ち始めたときに得た「開く意図」(`beginOpenIntent` ほか。2026-10-04 のレビューの
    ///   R6-1)。もう要らなくなっていれば(その後この窓で別の本を頼んだ・読み込みを中止した)何もしない ―― 本を閉じただけでは
    ///   要らなくならない(`closeBook()` は意図を進めない。Intent の決まり。レビューの RC-7)。nil はその場で頼まれた要求
    ///   (新しい意図として数える)。
    ///
    /// **今の本を置き換える読み込みが失敗したら、どの入口でも今の本を残して知らせる**(2026-10-04 の監査 O-1・SP-2、決定 2 の (a))。
    /// 以前は失敗すると今の本を閉じてホームとエラーにしていた ―― 次の本が小説の EPUB・壊れた書庫だと、読んでいた本が閉じ、
    /// 「直前の本へ戻る」で戻ってもまた同じ本で閉じて先へ進めなかった。本を出していない窓(ホーム・本のために作った窓)では従来どおり
    /// ホームにエラーを出す。
    func open(
        request: BookOpenRequest, reusesExistingWindow: Bool = true,
        initialEdge: InitialPageEdge? = nil, startsSlideshow: Bool = false, isInitialRequest: Bool = false,
        step: BookStep? = nil, intent: Intent? = nil
    ) {
        // 待ってから開く入口の結果が、もう要らなくなっていれば開かない(呼ぶ側も確かめるが、ここでも必ず見る ―― 確かめ忘れた入口が
        // 後から頼んだ本を置き換えないように。R6-1)。
        if let intent, !isStillWanted(intent) { return }
        // この要求を「開く意図」として数える(後から終わった、先に頼まれていた入口の結果を捨てさせる)。窓を作った要求そのものは、
        // 窓を作ると頼んだ時点の番号だけを引き取る(`noteInitialRequest`。開いた回数は数えない)。
        // 2026-10-04 のレビューの RC-2: 以前は窓を作った要求を何も数えず、新しい窓の番号が 0 のままだったので、窓を作る**前**に
        // 取られた窓をまたぐ意図(編集ウインドウの「開く」が NAS の本の解決を待つ間に、本 B の新しい窓を作った)がその窓で照合に
        // 通り、B が黙って置き換わった。番号を窓が出た時点で新しく振らないのは、窓を作ると頼んだ後・窓が出る前に取られた意図
        // (Finder から続けて届いた回のまとめ直し)まで捨てさせないため。通り抜けの入れ替え先の控え(R7-5)は窓が開いた後に取るので
        // (BookWindowOpener の onOpened は、この窓が開いている窓の一覧に載った後 ―― 載るのと最初の要求を開くのは ContentView の
        // 同じ onAppear)、ここで番号が進んでも外れない。
        if isInitialRequest {
            noteInitialRequest(request)
        } else {
            noteOpenRequest(fulfilling: intent)
        }
        // シークレットフォルダの本で、環境設定「常にシークレットウインドウで開く」が ON なら、この窓では開かずにシークレットウインドウへ
        // 回す(2026-10-03。この窓は今の中身のまま)。窓を開くのはビューの側なので、頼みだけ出す(privateRedirect)。
        if BookWindowOpener.shouldOpenSecretBookPrivately(request, opensPrivately: isPrivateWindow) {
            // 次の本・前の本で回したなら、その本を越えたことにする(passedOverBook のコメント)。
            if let step, let url = request.primaryURL {
                passedOverBook = PassedOverBook(forward: step.forward, url: url, sequence: request.sequence)
            }
            privateRedirect = PrivateRedirect(request: request, initialEdge: initialEdge, startsSlideshow: startsSlideshow,
                                              closesUnusedWindow: isInitialRequest)
            return
        }
        // ユーザー要望: 同じ本を、同じ性質のウインドウ/タブで二重に開かない。既に開いて
        // いるものがあれば、そちらを前面に出すだけにする(ページ位置はそのまま。向こうで
        // 読み進めた位置を巻き戻さない)。
        //
        // 判定は「新しいウインドウ/タブで開く」経路(BookWindowOpener)と**同じもの**を使う。
        // 同じ本かどうかはパス、同じ性質かどうかはisPrivateWindowで見る ―― 記録の残る
        // ウインドウで開きたいのに、同じ本を開いているシークレットウインドウが前面に出て
        // きては、開いたつもりの記録がどこにも残らない(その逆も同じ)。
        // 複数の画像を1冊にまとめる要求は対象外(まとめた本は「同じ本」という同一性を
        // 持たない。LaunchCoordinator.openAppState(forBookAt:isPrivate:)参照)。
        //
        // 自分自身は対象にしない。同じ本をこのウインドウでもう一度開くのは「開き直し」で
        // あって二重に開くことではないため、従来どおり読み込み直す。
        if reusesExistingWindow, !request.bundlesMultipleImages,
           let url = request.primaryURL,
           let existingAppState = appState?.launchCoordinator?.openAppState(forBookAt: url, isPrivate: isPrivateWindow),
           existingAppState !== appState,
           let existingWindow = existingAppState.hostWindow {
            // StackNest の参照ファイルを StackNest が書き直していたら(新しい鍵)、前へ出すだけでなく、そのウインドウで読み込み
            // 直す。こちらで開くと同じ本が 2 つのウインドウで開くので、落として開かない(reloadIfStackNestReferenceChanged)。
            existingAppState.reloadIfStackNestReferenceChanged(request)
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let locale = appState?.preferences?.effectiveLocale ?? .autoupdatingCurrent
        // セキュリティスコープを実際に開き始める**前**に上限で頭を押さえる
        // (BookOpenRequest.exceedsImageSelectionLimitのコメント参照)。
        guard !request.exceedsImageSelectionLimit else {
            appState?.errorMessage = locale.text("You can open up to %lld images at once.", BookOpenRequest.maxImageSelectionCount)
            return
        }
        openTask?.cancel()
        // 越えた本の控えは、この窓で次の読み込みを始めたら要らない(passedOverBook のコメント)。
        passedOverBook = nil
        // 一時コピーの本(本の中身ブラウザの「新しい本として開く」)なら、このウインドウが寿命を引き受ける(ownedTemporaryCopies のコメント)。
        adoptTemporaryCopies(of: request)
        // 棚を読み替えた先の本が別のウインドウで開いていて読み込みをやめるとき(下の Task)に、今の本のぶんへ戻すための控え
        // (2026-09-23 の 3 回目の監査の低: 以前はセキュリティスコープ・一覧の並び・着地指定を新しい本のものへ替えた後でやめるので、
        // 表示中の本のスコープが閉じ、「次の本」も今の本の一覧をたどれなくなった)。
        //
        // **読み込みの途中で次の読み込みを始めたら、前の読み込みが取った控えを引き継ぐ**(2026-10-05 の監査 A2-1)。今のスコープ・並びは
        // 途中だった本のもの(上で替えてある)で、表示中の本のものではない ―― 以前はそれを控えたので、読み込み中に「次の本」をもう一度
        // 押して次の本も開けなかったとき、表示中の本のスコープが閉じたまま(まだ読んでいないページが読めない)、並びも途中の本の位置に
        // なった。
        let beforeOpen = loadRestorePoint ?? StateBeforeOpen(scopedURLs: securityScopedBookURLs.flatMap(\.urls), sequence: bookSequence,
                                                             initialEdge: pendingInitialEdge, startsSlideshow: pendingStartsSlideshow)
        loadRestorePoint = beforeOpen
        // 「次の本の最初のページへ」等の着地指定は、実際に読み込みを始めるここで毎回置き換える
        // (pendingInitialEdgeのコメント参照)。上の早期returnを抜けた後でしか書かないので、
        // 別のウインドウを前面に出して終わった場合はこのウインドウの指定に触れない。
        pendingInitialEdge = initialEdge
        pendingStartsSlideshow = startsSlideshow
        // 着地するページ(「このフォルダの画像をすべて開く」・ファイルブラウザで画像を開いてそのフォルダを本として開く。
        // BookOpenRequest.initialPagePath)も、ここで毎回置き換える ―― 持っていない要求なら捨てる。以前は積んだ側が後始末を頼っていて、
        // 着地の付いた読み込みを中止すると(cancelOpen は消さない)残り、後で同じフォルダを履歴などから開いたときに読書位置ではなく
        // そのページへ着地した(2026-10-24 のコードレビュー)。別のウインドウを前面に出して終えたときは触れない(上の早期 return)。
        pendingInitialPage = request.initialPagePath.flatMap { pagePath in
            request.primaryURL.map { PendingInitialPage(bookID: $0.path, pageID: pagePath) }
        }
        // 一覧の並びも、実際に読み込みを始めるここで置き換える(別のウインドウを前面に出して終えた場合は触れない)。
        bookSequence = request.sequence
        // 先に新しい本のぶんを開いてから、直前の本のぶんを閉じる(securityScopedBookURLsの
        // コメント参照)。この順序なのは、同じ本をもう一度開いた場合に、閉じる→開くの順だと
        // アクセスが一瞬途切れてしまうため(スコープの開閉は参照
        // カウント式なので、先に開いておけばカウントが0になる瞬間が生じない)。
        let newlyAccessed = Self.beginAccess(request.urls)
        securityScopedBookURLs.forEach { $0.end() }
        securityScopedBookURLs = newlyAccessed
        // シークレットウインドウではページ一覧のディスクキャッシュも書かない
        // (isPrivateWindowのコメント参照)。画像ファイルを直接開く場合も同じで、こちらは
        // 本が出来上がる前からその場限りの本になると分かっている(BookOpenRequest.opensImageFiles)。
        // 一時フォルダに書き出した入れ子の書庫(MangaBook.isTemporaryCopy)も同じ ―― パスはこの起動の間しか無いので、
        // その鍵で書いても誰も読まない(2026-09-23 の監査まで書いていた)。
        //
        // この値はTaskの**外で**取り出しておくこと。中で`!isPrivateWindow`と書くと、
        // `[weak self]`があっても暗黙のselfとして**強参照でも**捕捉され、下の
        // `guard let self`まで弱参照にした意味が無くなる(BookLoader.loadは書庫の全走査を
        // 伴い、未接続の外付け/ネットワークボリューム上の本では長く待つ。その間ずっと
        // このAppStateが解放できなくなる)。Swift 6言語モードではエラーにもなる。
        let cachesPageList = usesPageListCache && !isPrivateWindow && !request.opensImageFiles
            && !request.urls.contains(where: FileSystem.isTemporaryItem)
        // 同じ理由(Taskの中で`preferences`を読むと暗黙のselfを強参照で捕まえる)で、
        // 入れ子書庫のメモリ上限と、棚の解決に使う並び順もここで取り出しておく。
        let nestedArchiveMemoryLimitBytes =
            appState?.preferences?.nestedArchiveMemoryLimitBytes ?? AppPreferences.defaultNestedArchiveMemoryLimitBytes
        let shelfOrder = siblingBookOrder
        let isPrivate = isPrivateWindow
        // メニューの保留の鍵もウインドウごと(AppState.menuGateKey)。待った後に窓が無くなっていても引けるように、ここで取り出す。
        let gateKey = appState?.menuGateKey("openCompleted") ?? "openCompleted"

        let token = UUID()
        openToken = token
        if isInitialRequest { initialOpenToken = token }
        loadingProgress = BookLoadProgress()
        // 進捗はメインアクター外(BookLoaderの読み込みタスク)から届く。**必ずweakで捕まえる**
        // ―― 読み込みは未接続の外付け/ネットワークボリューム上の本では長く待つため、強参照だと
        // そのあいだこのAppStateごと解放できなくなる(上のcachesPageListと同じ話)。
        let onProgress: @Sendable (BookLoadProgress) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self, self.openToken == token else { return }
                self.loadingProgress = progress
            }
        }

        openTask = Task { [weak self] in
            // 実際に試した本(棚を読み替えた先・EPUB を飛ばした先)。失敗の知らせと、開けたときの「直前の本」に使う。
            var attempted = request.primaryURL
            // 一覧の並びで EPUB を飛ばしたら、着いた位置(開けたときの bookSequence)。
            var landedSequence: BookSequence?
            // EPUB を飛ばした先の本のために開けたスコープ(R7-1)。開けたときだけ、要求の URL のぶんを閉じてよい(下の成功側)。
            var landedScope: URL?
            var sequenceSteps = step?.sequence
            do {
                var loaded: MangaBook
                if request.bundlesMultipleImages {
                    // その場限りの本。ページ一覧のキャッシュは意味を持たないためそもそも引数が無い
                    // (BookLoader.load(imageFiles:)のコメント参照)。
                    loaded = try await BookLoader.load(imageFiles: request.urls)
                } else if let url = request.primaryURL {
                    // 本が並んでいるだけのフォルダ(棚)は、その先頭の1冊を開く ―― そのファイルを
                    // 直接開いたときと同じ状態にする(ユーザー要望。ShelfFolderResolver参照)。
                    // 棚でなければurlがそのまま返る。セキュリティスコープは要求どおり
                    // **フォルダのほうで**開いてあるので(上のnewlyAccessedURLs)、その中の
                    // ファイルへはそのまま到達できる。
                    let target = await ShelfFolderResolver.resolvedBookURLAsync(for: url, order: shelfOrder)
                    // 棚を読み替えた先がシークレットフォルダの本なら、この窓では開かずにシークレットウインドウへ回す(上の早期 return は
                    // 棚のフォルダのパスで見るので、棚の外にシークレットフォルダの本だけがある形はここで分かる)。下の「別のウインドウで
                    // 開いていた」より先に見る(関数の頭と同じ順 ―― 回すかどうかが先で、同じ本の窓探しは回した先がする)。
                    if PlaceKey(target) != PlaceKey(url), let self, !Task.isCancelled,
                       self.redirectShelfBookIfNeeded(target, shelfRequest: request, sequence: request.sequence, step: step,
                                                      beforeOpen: beforeOpen, token: token) {
                        return
                    }
                    // 棚を先頭の本に読み替えたら、その本が別のウインドウで開いていないかをもう一度見る(2026-09-22 の監査。
                    // 上の判定は読み替える前のパス ―― 棚のフォルダ ―― で見るので、同じ本が 2 つのウインドウで開き、
                    // 読書位置を取り合った)。開いていれば、そのウインドウを前へ出して読み込みをやめる。
                    if reusesExistingWindow, PlaceKey(target) != PlaceKey(url),
                       let self, !Task.isCancelled, self.openToken == token,
                       let existingAppState = self.appState?.launchCoordinator?.openAppState(forBookAt: target, isPrivate: isPrivate),
                       existingAppState !== appState, let existingWindow = existingAppState.hostWindow {
                        existingWindow.makeKeyAndOrderFront(nil)
                        NSApp.activate(ignoringOtherApps: true)
                        self.restoreState(beforeOpen)
                        return
                    }
                    // 棚の先頭が画像の本ではない EPUB(小説など)なら、同じ棚の次の本へ進む(2026-09-22 の監査。本の数え方は
                    // 拡張子で決めるので、棚の先頭が小説だと棚そのものが開けなかった)。以前は進むのは棚を開いたとき(読み替えたとき)
                    // だけだったが、次の本・前の本と一覧の並びでも、同じ向きへ飛ばして次を試す(2026-10-04 の監査 O-1・決定 2 の (c)。
                    // 次の本は利用者が名指しした本ではなく、ページ送りの延長 ―― 以前はそこで止まって先へ進めなかった)。
                    var candidate = target
                    var skipped = 0
                    // 飛ばした先の本のために開いたスコープ(次へ飛ばしたら閉じて差し替える。R7-1)。
                    var candidateScope: URL?
                    while true {
                        attempted = candidate
                        // EPUB を飛ばして進んだ先がシークレットフォルダの本なら、そこで回す(先頭の本は上で見た)。一覧の並びなら、
                        // 回した先にも着いた位置を渡す。
                        if skipped > 0, let self, !Task.isCancelled,
                           self.redirectShelfBookIfNeeded(candidate, shelfRequest: request,
                                                          sequence: landedSequence ?? request.sequence, step: step,
                                                          beforeOpen: beforeOpen, token: token) {
                            return
                        }
                        do {
                            loaded = try await BookLoader.load(
                                from: candidate,
                                // シークレットフォルダの本はページ一覧のキャッシュも読み書きしない(シークレットウインドウと同じ。
                                // SecretFolderStore)。判定は BookLoader.load が読み替えた先の candidate で行う(要求 Q38)。
                                cachesPageList: cachesPageList,
                                nestedArchiveMemoryLimitBytes: nestedArchiveMemoryLimitBytes,
                                onProgress: onProgress
                            )
                            break
                        } catch BookLoaderError.epubNotPictureBook
                                    where (candidate != url || step != nil) && skipped < 50 && !Task.isCancelled {
                            let next: URL
                            if var steps = sequenceSteps {
                                // 一覧の並び: 残りの位置を近い順に確かめる(openInSequence と同じ確かめ・期限)。
                                guard let self else { return }
                                let result = await self.nextReachable(in: &steps, stillWanted: { [weak self] in
                                    self?.openToken == token
                                })
                                sequenceSteps = steps
                                switch result {
                                case .found(let position, let foundURL):
                                    landedSequence = steps.sequence.moved(to: position)
                                    next = foundURL
                                case .timedOut:
                                    // 期限切れは先へ進まずに止める(openInSequence のコメント)。
                                    UserFeedback.beep()
                                    throw BookLoaderError.epubNotPictureBook
                                case .end, .abandoned:
                                    throw BookLoaderError.epubNotPictureBook
                                }
                            } else {
                                // 棚の中・同じフォルダの兄弟: 向きは step(棚は前向き)。
                                let forward = step?.forward ?? true
                                let found = forward
                                    ? await SiblingFinder.url(after: candidate, order: shelfOrder)
                                    : await SiblingFinder.url(before: candidate, order: shelfOrder)
                                guard let found else { throw BookLoaderError.epubNotPictureBook }
                                next = found
                            }
                            candidate = next
                            skipped += 1
                            // 飛ばした先の本のセキュリティスコープを開く(2026-10-04 のレビューの R7-1)。一覧の並びの本は
                            // コレクションの項目のブックマークから解いた URL で(`sequenceMaterial(for:)`)、確かめ終えたところでスコープを
                            // 閉じて返ってくる。上で開いたのは要求の URL(飛ばした EPUB)のぶんだけなので、ブックマークが唯一の
                            // 許可の本だと読めなかった。
                            if let self { candidateScope = self.adoptCandidateScope(next, replacing: candidateScope, token: token) }
                            landedScope = candidateScope
                        }
                    }
                } else {
                    throw BookLoaderError.notFound
                }
                // シークレットフォルダの本か(開いた時点の値。MangaBook.isInSecretFolder)。真なら記録の残らない本になり
                // (leavesNoRecord)、表示している間この窓はシークレットウインドウの見た目になる(showsAsPrivate)。
                loaded.isInSecretFolder = SecretFolderStore.isSecretAppWide(loaded.sourceURL)
                    || request.urls.contains(where: SecretFolderStore.isSecretAppWide)
                // 本の識別子(iノード・ボリューム)と「フォルダか」は、**反映の前にメインの外で**求めておく(2026-09-27、表示の切り替えの
                // 監査の 11)。どちらもボリュームへの問い合わせで、以前は下の反映(メイン)の中で求めていた ―― FileNodeIdentifier.current の
                // コメントのとおり、遅い・眠っているボリュームでは秒単位で止まりうる。本は読み終えたところなので、ここで求めても同じ値に
                // なる(下の追従・補完はこの値だけを使い、ほかに識別子を読む所は無い)。記録の残らない本(シークレットウインドウ・その場
                // 限りの本)では使わないので求めない(下の skipsPersistence と同じ条件)。
                //
                // 2026-10-11 の規約監査で、同じ問い合わせに差し替え検知の指紋(更新日時・大きさ)と行に添えるブックマークも足し、本に
                // 持たせた(`MangaBook.sourceFacts`)。以前はビューアの初期化(指紋)と、レイアウト・ブックマークの行を作るたびに
                // (識別子・ブックマーク)メインで問い合わせていた。指紋は記録しない本でも読書位置の照合に使うので、識別子と
                // ブックマークだけを記録する本に限る。
                let sourceURL = loaded.sourceURL
                let recordsBook = !ViewerViewModel.recordingRule(
                    bookLeavesNoRecord: loaded.leavesNoRecord, isPrivateWindow: isPrivate
                ).skipsPersistence
                let facts = await FileSystem.run { access in
                    var facts = BookSourceFacts.probe(sourceURL, makesBookmark: recordsBook, access: access)
                    if !recordsBook { facts.fileNodeIdentifier = nil }
                    return facts
                }
                loaded.sourceFacts = facts
                let book = loaded
                let probedIdentifier = recordsBook ? facts.fileNodeIdentifier : nil
                guard !Task.isCancelled, let self else { return }
                // 同じファイルノードを指す記録の鍵(窓口 C)。下の反映の中で 4 つのストアへ同じ値を渡す(以前は各ストアが自分の行の
                // 識別子の写しと比べていた)。
                let movedCandidates: [String] = if let identifier = probedIdentifier, let itemRecords = self.appState?.metadataStore?.records {
                    await itemRecords.keys(sharing: identifier)
                } else {
                    []
                }
                guard !Task.isCancelled else { return }
                // 読み込み完了の反映(currentBookの設定から履歴の記録まで)は、メニューバーの
                // メニューが開いている間は保留する。**低速なストレージ上の本は、ユーザーが
                // メニューを開いて待っている最中に読み込みが完了しがち**で、その瞬間の
                // currentBookの発火は (1) ウインドウタイトルの変更を通じて、開いている最中の
                // ウインドウメニューの項目リスト全体を何度も作り直させ(実測: 追跡中に262回の
                // 項目追加/削除/変更)、(2) MenuCheckmarkStateのshownBookを変えて
                // メニューバー全体の再構築も引き起こしうる。
                // どちらもmacOS 26のメニュー実装では描画崩れ/NSRangeExceptionの条件になる
                // (詳細はMenuBarMenuGateの型コメント参照)。ユーザー報告(2026-08-30、
                // 表示/ウインドウメニューの描画崩れ)は、BookLoader.loadに人工遅延を入れて
                // 「読み込み中にウインドウメニューを開いたまま待つ」ことで再現・確認した。
                //
                // openTokenの照合: 保留中にユーザーが読み込みを中止した/別の本を開いた場合、
                // この適用は既に古い(cancelOpen()と次のopen(request:)がopenTokenを進める)。
                // Task.isCancelledは上で確認済みだが、それはメニューが開く前の時点の話なので、
                // 適用の瞬間にもう一度確かめる。
                MenuBarMenuGate.shared.run(gateKey) { [weak self] in
                    guard let self, self.openToken == token else { return }
                    self.loadingProgress = nil
                    // この本についてDBへ一切書かないかどうか。シークレットウインドウに加えて、
                    // **その場限りの本**(直接渡された画像から作った本)も同じ扱いにする。
                    // 複数枚をまとめた本のbookIDは実在パスではないため、下のreconcileBookIDIfMovedを
                    // 通すと、iノードが一致した既存のレイアウト/ブックマークのbookIDが
                    // その場限りのIDへ恒久的に書き換わり、復旧不能になる
                    // (詳細はMangaBook.BookOriginのコメント参照)。
                    let skipsPersistence = ViewerViewModel.recordingRule(
                        bookLeavesNoRecord: book.leavesNoRecord, isPrivateWindow: self.isPrivateWindow
                    ).skipsPersistence
                    // ユーザー要望: レイアウト・ブックマークが、同一ボリューム内での
                    // ファイルの移動・リネームを引き継げるようにしたい。この本を開くたびに、現在の
                    // bookID(パス)でまだ見つからない登録済みデータがあれば、ファイルノード識別子
                    // (iノード番号)を手がかりに自動的に追従(bookIDを書き換え)させておく。本を
                    // 表示する前(currentBookを設定する前)に行うことで、ViewerViewModelの初期化時点
                    // では既に正しいbookIDでレイアウト/ブックマークが見つかる状態にしておく。
                    // シークレットウインドウでは、追従(bookIDの書き換え)も識別子の補完も既存行への
                    // 書き込みなので行わない(isPrivateWindowのコメント参照)。
                    // 本の識別子(iノード・ボリューム)は 1 回だけ求めて、下の追従・補完のすべてへ渡す(2026-09-25 の監査。以前は
                    // 行の無いストアごとと補完とで最大 7 回、ボリュームへ問い合わせていた ―― 未接続・遅いボリュームでは秒単位で
                    // 止まりうる)。記録の残らない本では使わないので求めない。
                    // 上(反映の前)でメインの外で求めた値(2026-09-27)。ここではボリュームへ問い合わせない。
                    let identifier = skipsPersistence ? nil : probedIdentifier
                    // **ゴミ箱の中の本では、付け替え・ページの鍵の修理・識別子の補完をしない**(2026-10-04 の監査 O-11)。ブックマークも iノードも
                    // ゴミ箱へ送った本に付いていくので、Finder・ドロップ・編集ウインドウからゴミ箱の中の本を開くと、5 つのストアと読書位置が
                    // ゴミ箱の中のパスへ移っていた ―― 元へ戻しても次に開くまで付いてこず、ゴミ箱を空にすると取り残された。外での移動の追従
                    // (ExternalMoveSweeper・メタデータの編集の relocateMovedBooks)がゴミ箱を飛ばすのと同じ決まり(ItemStatus.isInTrash)。
                    // 開くこと自体は止めない(利用者がゴミ箱の中を名指しした)。読書位置・履歴などの記録は、ほかの本と同じくそのパスで残る。
                    let isInTrash = ItemStatus.isInTrash(book.sourceURL)
                    if !skipsPersistence, !isInTrash {
                        var movedFrom: [String?] = []
                        movedFrom.append(self.appState?.layoutStore?.reconcileBookIDIfMoved(book: book, candidates: movedCandidates))
                        movedFrom.append(self.appState?.bookmarkStore?.reconcileBookIDIfMoved(book: book, candidates: movedCandidates))
                        movedFrom.append(self.appState?.metadataStore?.reconcileBookIDIfMoved(book: book, candidates: movedCandidates))
                        // **ライブラリ機能がOFFの間もコレクションの行を追従させる**(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の D2。
                        // 「止めないもの」の側 ―― AppStores.applyLibraryFeature)。いったんは「登録した本の全件フェッチを伴うので触らない。
                        // ONへ戻したときの存在確認がブックマークで追う」としたが、存在確認が埋めるのは場所の辞書だけで`bookID`は直さない。
                        // 上の3つだけを付け替えると、コレクションの行だけが古いパスに残り、その行から`bookID`で引くもの(表紙の指定・
                        // メタデータ)が、ONへ戻してその本をもう一度開くまで外れたままになった。4つは必ず揃えて付け替える(2026-10-24 にお気に入りを削除するまでは5つ)。
                        movedFrom.append(self.appState?.collectionStore?.reconcileBookIDIfMoved(book: book, candidates: movedCandidates))
                        // 上の 4 つのどれかが元のパスを見つけたら、その元のパスで**4 つと読書位置をまとめて**付け替える(2026-09-22)。
                        // 識別子で探せるのは識別子を持つ行だけで、読書位置は識別子を持たず、メタデータの編集ウインドウ・スマートライブラリ
                        // が作った行も持たないことがある ―― 1 つずつだと、そういう行が古いパスに取り残された(読書位置が無いと 1 ページ目
                        // から始まり、直したメタデータが付いてこなかった。2026-09-22 の利用者の報告と監査)。付け替えの決まり(移った先に
                        // 行があるストアは付け替えない、メタデータの読みだけの行は置き換える)は BookRecordRelocator と同じ。
                        if let oldBookID = movedFrom.compactMap({ $0 }).first {
                            let plan = BookRelocationPlan(bookIDs: [oldBookID: book.id], locators: [:])
                            // 知らせの URL の向き。上でメインの外で求めた本の事実(2026-09-27)。
                            let isDirectory = book.sourceFacts?.isDirectory == true
                            // 4 つのストア・読書位置・記録(窓口 C)をまとめて(アプリの中の移動と同じ手順。記録は次の保存に任せる ―― 以前から)。
                            BookRecordRelocator.relocate(
                                plan, bookmarkStore: self.appState?.bookmarkStore, layoutStore: self.appState?.layoutStore,
                                metadataStore: self.appState?.metadataStore, collectionStore: self.appState?.collectionStore, records: self.appState?.records
                            )
                            let found = FileSystemChange.foundOutsideTheApp([
                                // パスから作るだけ(`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する。2026-10-11 の規約監査)。向きは上でメインの外で求めたもの。
                                .init(from: URL(filePath: oldBookID, directoryHint: isDirectory ? .isDirectory : .notDirectory),
                                      to: URL(filePath: book.id, directoryHint: isDirectory ? .isDirectory : .notDirectory)),
                            ])
                            // メタデータ生成が古いパスを「確かめ済み」のまま持たないように(MetadataGenerator.relocate)。
                            MetadataGenerator.appWide?.relocate(using: found)
                            // 画面の側が握っている bookID も付いていかせる(BookRelocationNotice。2026-10-04 の監査 §1-7 ――
                            // 書き出し・編集・メタデータの編集ウインドウはアプリの中の移動と同じ知らせで受ける)。
                            BookRelocationNotice.post(found)
                        }
                        // 付け替え漏れのページの鍵(2026-09-21 より前に移したフォルダの本)を、ページが分かったいま直す
                        // (PageKeyRelocation.repairs。フォルダの本でなければ何もしない)。
                        let pageKeys = book.pages.map(\.sortKey)
                        self.appState?.layoutStore?.repairStalePageKeys(forBookID: book.id, currentPageKeys: pageKeys)
                        self.appState?.bookmarkStore?.repairStalePageKeys(forBookID: book.id, currentPageKeys: pageKeys)
                        // 識別子の補完(backfill)は4つのストアすべてに対して行う。
                        // 識別子を持たない古い行に足すのが元々の役目だったが、**ボリュームUUIDを
                        // 持たない行をUUIDでの照合へ昇格させる唯一の経路**でもある
                        // (FileNodeIdentifier.needsBackfill参照)。ここで4つ揃えておかないと、
                        // マウント順でデバイス番号が変わる外付けの本で、追従するストアと
                        // しないストアが混ざる。識別子の取得は1回で済ませて使い回す
                        // (未接続のボリュームでは秒単位ブロックしうる問い合わせのため。上で求めた値)。
                        // 識別子は項目ごとに 1 つの記録にある(窓口 C)ので、書き足すのは 1 回。
                        if let identifier {
                            self.appState?.metadataStore?.records.backfill(
                                book.id, identifier: identifier, recording: Recording.of(bookID: book.id, leavesNoRecord: skipsPersistence)
                            )
                        }
                    }
                    // メタデータを登録した時点ではこの本を開いていない(「メタデータの編集」
                    // ウインドウはファイルを開かない)ことが多く、その場合はセキュリティスコープ付き
                    // ブックマークもファイルノード識別子も持てていない。実際に本を開けた今なら
                    // どちらも取得できるため、ここで補完しておく(EPUB/PDF出力が、今開いていない
                    // 本の実ファイルへ到達するために必要)。
                    // 書くかどうかは書く口へ渡す `Recording` が決める(2026-12-16、要求 Q38。前に同じ判定を重ねない)。
                    if !isInTrash {
                        // 手がかりは上でメインの外で求めたもの(`MangaBook.sourceFacts`)。
                        self.appState?.metadataStore?.backfillIdentifiers(
                            forBookID: book.id, anchors: book.recordAnchors,
                            recording: Recording.of(bookID: book.id, leavesNoRecord: skipsPersistence)
                        )
                    }
                    self.appState?.currentBook = book
                    self.loadRestorePoint = nil
                    self.appState?.errorMessage = nil
                    // 次の本・一覧の並びで EPUB を飛ばして開いたなら、控える要求も実際に開いた本(と並びの位置)にする ―― 元の要求は
                    // 開けなかった EPUB を指す(「直前の本へ戻る」・ウインドウの値がそれを開き直してしまう)。棚の読み替えは
                    // 棚の要求のまま(開き直せば同じ本へ読み替わる)。
                    var shownRequest = request
                    if step != nil, let attempted, attempted != request.primaryURL {
                        shownRequest = BookOpenRequest(attempted, recordsInHistory: request.recordsInHistory,
                                                       sequence: landedSequence ?? request.sequence)
                    }
                    // 着地の指定は一度きり(BookOpenRequest.initialPagePath)。控えた要求から開き直したときは読書位置から。
                    shownRequest.initialPagePath = nil
                    if let landedSequence { self.bookSequence = landedSequence }
                    // 次の本・前の本で飛ばして別の本を開いたなら、飛ばした本(要求の URL)のスコープはもう要らない(R7-1)。
                    // 表示中の本のぶんだけを持つ(securityScopedBookURLs のコメント)。棚の読み替え(step が無い)は、棚の
                    // フォルダのスコープで中の本を読むので残す。
                    //
                    // 閉じるのは**着いた本のスコープを開けたときだけ**(2026-10-05 の監査 A2-2)。次の本の先が棚で、その中の本を
                    // (飛ばさずに・または棚の中の兄弟へ飛ばして)開いたときは、要求の URL ―― 棚のフォルダ ―― のスコープで中の本を
                    // 読んでいる。以前は「試した本が要求と違う」だけで閉じ、ブックマークが唯一の許可の棚では、読み込んだ後のページが
                    // 読めなくなった。
                    if step != nil, let attempted, attempted != request.primaryURL, landedScope != nil {
                        self.releaseScopes(of: request.urls)
                    }
                    // ホームへ戻ったあとに戻れるよう、開けた本を控える(lastOpenedBook のコメント。シークレットウインドウでも)。
                    self.appState?.lastOpenedBook = AppState.LastOpenedBook(
                        request: shownRequest, sourceURL: book.sourceURL, title: book.title,
                        comesFromStackNest: book.isStackNestReference)
                    self.appState?.lastBookAvailability = .available
                    // 読み込みが済んだ。前の本が一時コピーだったなら、表示中でも直前の本でもなくなったので消える。
                    self.openingTemporaryCopies = []
                    self.releaseUnusedTemporaryCopies()
                    // 別の本向けだった指定(読み込み中にユーザーが他の本を開いた等)は捨てる。
                    if self.pendingInitialPage?.bookID != book.id {
                        self.pendingInitialPage = nil
                    }
                    // シークレットウインドウで開いた本は「最近開いたファイル」に残さない(ユーザー要望)。
                    // その場限りの本も、そもそも1つのURLでは開き直せないため記録しない。
                    // request.recordsInHistory: フォルダブラウザで通り抜けただけのフォルダを
                    // 履歴に積まないための除外(BookOpenRequest.recordsInHistory参照)。
                    // 記録するのは**実際に開いた本**(book.sourceURL)。棚を開いた場合は、
                    // 要求されたフォルダではなくその中の1冊が残る(ShelfFolderResolver参照)。
                    //
                    // ブックマークの作成(ボリュームへの問い合わせ)はメインの外で行い、書き込みは頼んだ順に行う
                    // (RecentFilesStore.recordInBackground。2026-09-27、表示の切り替えの監査の 11)。
                    if request.recordsInHistory, request.primaryURL != nil {
                        self.appState?.recentFiles?.recordInBackground(
                            url: book.sourceURL, recording: Recording.of(bookID: book.id, leavesNoRecord: skipsPersistence)
                        )
                    }
                    self.appState?.reloadSiblingBooks()
                }
            } catch {
                // 中止された場合も、オーバーレイだけは必ず片付ける(下のガードより先に行う。
                // Task.isCancelledのときはそこで抜けてしまうため)。
                if let self, self.openToken == token { self.loadingProgress = nil }
                guard !Task.isCancelled, let self else { return }
                let attemptedName = attempted?.lastPathComponent ?? ""
                // 失敗の反映も成功と同じ理由で保留する(currentBookの変更はメニューに波及する。
                // 上の成功側のコメント参照)。キーも成功側と共用する: 同じopen()の結果は
                // どちらか一方しか来ないうえ、保留中に別のopen()の結果が来た場合は
                // 最後の1つだけが適用されるのが正しい(openTokenの照合はその二重の保険)。
                MenuBarMenuGate.shared.run(gateKey) { [weak self] in
                    guard let self, self.openToken == token else { return }
                    let failure = (error as? LocalizedError)?.errorDescription
                        ?? locale.text("The book could not be opened.")
                    // 開けなかったのが直前の本なら、「直前の本へ戻る」はもう働かない(LastBookAvailability.failedToOpen の
                    // コメント。ボタンから開き直したときに限らない ―― 履歴などから同じ本を開こうとして失敗しても同じ)。
                    // 無いせいなのかは、続けて確かめる。
                    if let last = self.appState?.lastOpenedBook, last.request.urls == request.urls {
                        self.appState?.lastBookAvailability = .failedToOpen
                        self.appState?.refreshLastBookAvailability()
                    }
                    // 本を表示している窓なら、その本を残して知らせる(この関数の doc コメント。決定 2 の (a))。セキュリティスコープ・
                    // 一覧の並び・着地の指定を表示中の本のぶんへ戻し(restoreState。棚の読み替えでやめるときと同じ)、知らせは
                    // ビューアのトーストへ。
                    if self.appState?.currentBook != nil {
                        self.pendingInitialPage = nil
                        self.restoreState(beforeOpen)
                        self.appState?.postViewerNotice(locale.text("“%1$@” couldn’t be opened. %2$@", attemptedName, failure))
                        return
                    }
                    self.appState?.currentBook = nil
                    self.loadRestorePoint = nil
                    self.appState?.clearSiblingBooks()
                    self.pendingInitialPage = nil
                    self.pendingInitialEdge = nil
                    self.pendingStartsSlideshow = false
                    // 開けなかった一時コピーは、直前の本でなければもう要らない。
                    self.openingTemporaryCopies = []
                    self.releaseUnusedTemporaryCopies()
                    self.appState?.errorMessage = failure
                }
            }
        }
    }

    /// 読み込み中のオーバーレイの「中止」から呼ぶ。
    ///
    /// 実際に走査を止めるのはBookLoader側で、`Task.detached`はキャンセルを継承しないため
    /// あちらがwithTaskCancellationHandlerで橋渡ししている(BookLoader.load参照)。
    /// ここでオーバーレイを即座に消すのは、中止したのに表示が残る時間を作らないため
    /// (実際の打ち切りは次のcheckCancellationまで数百ミリ秒かかりうる)。
    func cancelOpen() {
        // 利用者が中止した ―― 待っている入口(この窓で先に頼まれていたもの)の結果も、もう要らない(開く意図を進める。R6-1)。
        noteOpenRequest(fulfilling: nil)
        // 開く前の確かめの札も下ろし、新しいタブ・ウインドウへ開く確かめの結果も捨てさせる(2026-10-06 の応答性の点検 R2)。
        openWaitsCancelledThrough = openWaitCounter
        activeOpenWaits = []
        // 中止した探索が期限まで残っていても、次の「次の本へ」を受け付ける(`stepToSibling` の重ね防止。コードレビュー)。
        siblingProbeKey = nil
        // 本を表示している窓なら、スコープ・並び・着地の指定も表示中の本のぶんへ戻す(2026-10-05 の監査 A2-1。以前は読み込みをやめる
        // だけで、表示中の本のスコープは新しい本を読み始めたときに閉じたままになった)。
        if appState?.currentBook != nil, let loadRestorePoint {
            restoreState(loadRestorePoint)
        } else {
            abandonLoad()
        }
    }

    /// 走っている読み込みをやめる(中止・棚を読み替えた先を別の窓へ譲る・失敗して今の本へ戻す)。**開く意図は進めない** ――
    /// 利用者が何も頼んでいないのに、待っている入口の結果を捨てさせない(2026-10-04 のレビューの R6-1。以前は `restoreState` も
    /// 中止と同じ `cancelOpen` で、読み込みの失敗が待っている入口の結果まで捨てさせた)。
    private func abandonLoad() {
        openTask?.cancel()
        openTask = nil
        loadRestorePoint = nil
        openToken = UUID()
        loadingProgress = nil
        openingTemporaryCopies = []
        releaseUnusedTemporaryCopies()
    }

    /// 「次の本へ」「前の本へ」および「同じフォルダのファイルを開く」が使う並び順。
    /// 環境設定がまだ結び付いていない間は名前順(SiblingBookOrder.byName)へ落とす。
    var siblingBookOrder: SiblingBookOrder {
        appState?.preferences?.siblingBookOrder ?? .byName
    }

    /// 同じフォルダ内の次の本へシームレスに移動する
    /// - Parameter landsOnFirstPage: 環境設定「最後のページで」が「次の本の最初のページへ」の
    ///   場合にtrue。その本の読書位置の記憶や「開始ページ」の設定より優先して先頭へ着地させる。
    /// - Parameter startsSlideshow: 開いた本でスライドショーを続けるか(`pendingStartsSlideshow`参照)。次の本が無ければ
    ///   何も開かないので、スライドショーは止まったままになる。
    /// - Parameter claimsOpenIntent: 利用者がその場で頼んだ「次の本へ」か(開く意図を進める。Intent)。スライドショーが
    ///   末尾に達した・書き出しの後の動作で進むときは false ―― 控えるだけにして、待っている入口(利用者が頼んだ本)を捨てさせない
    ///   (2026-10-04 のレビューの R6-1)。スライドショーを続けるとき(`startsSlideshow`)は常に false。
    func openSibling(
        after currentURL: URL, landsOnFirstPage: Bool = false, startsSlideshow: Bool = false, claimsOpenIntent: Bool = true
    ) {
        let claims = claimsOpenIntent && !startsSlideshow
        // 置き場所の無い本(StackNest の本)には「次の本」が無い(MangaBook.hasBrowsableLocation)。利用者が頼んだ一歩なら理由を
        // 知らせ、スライドショーの末尾・書き出しの後の動作なら黙る(兄弟が見つからなかったときと同じ使い分け ―― stepToSibling)。
        if appState?.lacksBrowsableLocation(currentURL) == true {
            if claims { appState?.noteNoBrowsableLocation() }
            return
        }
        // シークレットウインドウへ回した本を越えたことにする(passedOverBook のコメント。同じ向きのときだけ)。
        let passed = passedOverBook?.forward == true ? passedOverBook : nil
        if let bookSequence {
            openInSequence(
                passed?.sequence ?? bookSequence, forward: true, initialEdge: landsOnFirstPage ? .first : nil,
                startsSlideshow: startsSlideshow, origin: bookSequence, claimsOpenIntent: claims
            )
            return
        }
        let currentURL = passed?.url ?? currentURL
        stepToSibling(from: currentURL, forward: true, claims: claims) { [weak self] next, intent in
            // ページ送りの延長なので、別のウインドウへ譲らない
            // (open(request:reusesExistingWindow:)のコメント参照)。
            self?.open(
                request: BookOpenRequest(next), reusesExistingWindow: false,
                initialEdge: landsOnFirstPage ? .first : nil, startsSlideshow: startsSlideshow,
                step: BookStep(forward: true), intent: intent
            )
        }
    }

    /// 同じフォルダ内の前の本へシームレスに移動する
    /// - Parameter landsOnLastPage: 環境設定「最初のページで」が「前の本の最後のページへ」の
    ///   場合にtrue(openSibling(after:landsOnFirstPage:)の逆向き)。
    func openSibling(before currentURL: URL, landsOnLastPage: Bool = false) {
        // 「次の本へ」と同じ(置き場所の無い本には前の本も無い)。前へは利用者が頼んだときしか進まないので、いつも知らせる。
        if appState?.lacksBrowsableLocation(currentURL) == true {
            appState?.noteNoBrowsableLocation()
            return
        }
        let passed = passedOverBook?.forward == false ? passedOverBook : nil
        if let bookSequence {
            openInSequence(passed?.sequence ?? bookSequence, forward: false, initialEdge: landsOnLastPage ? .last : nil,
                           origin: bookSequence)
            return
        }
        let currentURL = passed?.url ?? currentURL
        stepToSibling(from: currentURL, forward: false, claims: true) { [weak self] previous, intent in
            // 次の本への移動と同じ理由で、別のウインドウへ譲らない。
            self?.open(
                request: BookOpenRequest(previous), reusesExistingWindow: false,
                initialEdge: landsOnLastPage ? .last : nil, step: BookStep(forward: false), intent: intent
            )
        }
    }

    /// 同じフォルダの次/前の本を探す(`openSibling(after:)` / `openSibling(before:)`)。
    ///
    /// ■ 探す間は札を出し、期限を付け、見つからなければ言う(2026-10-06 の応答性の点検 R2-1)
    /// 探すのは親フォルダの一覧で、子フォルダごとに中まで読む(本かどうかの判定)。画像フォルダの本が並ぶ NAS の棚では数秒〜数十秒
    /// かかるのに、以前は何も出ず・期限も無く(応答しない共有では戻らない)、端の本・読めないフォルダでは黙って何もしなかった。
    /// いまは利用者が頼んだ一歩(`claims`)なら、探す間は読み込み中の札を出し(`beginOpenWait`。札の「中止」で打ち切れる)、
    /// `siblingProbeLimit` を過ぎたら「応答しません」、端ならビープ、読めないフォルダなら理由を知らせる。スライドショーの末尾など
    /// 頼まれていない一歩は今までどおり黙る。
    ///
    /// 同じ本から同じ向きの探索が走っている間は、重ねて探さない(押すたびに FileSystem の糸が増え、応答しない共有では 1 本ずつ残った)。
    private func stepToSibling(
        from currentURL: URL, forward: Bool, claims: Bool, open: @escaping @MainActor (URL, Intent) -> Void
    ) {
        let probeKey = SiblingProbeKey(path: currentURL.path, forward: forward)
        // 利用者が頼んだ探索だけを重ねない(頼まれていない一歩 ―― スライドショーの末尾 ―― の探索は、利用者の「次の本へ」を止めない)。
        if claims, siblingProbeKey == probeKey { return }
        // 並び順は**Taskの外で**取り出しておく(MainActor隔離のpreferencesを非同期の文脈から
        // 読み直さずに済ませるため。この直前まで有効だった設定でそのまま動く)。
        let order = siblingBookOrder
        let locale = appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale
        // 兄弟を探す間に別の本を頼んだ・閉じたら、見つけた結果で置き換えない(2026-10-04 の監査 O-7。開く意図はレビューの R6-1)。
        let intent = claims ? beginOpenIntent() : openIntentWithoutClaiming()
        let wait = claims ? beginOpenWait(intent: intent) : nil
        let bookAtStart = appState?.currentBook?.id
        if claims { siblingProbeKey = probeKey }
        openProbeTask = Task { [weak self] in
            defer {
                if let wait { self?.endOpenWait(wait) }
                if claims, self?.siblingProbeKey == probeKey { self?.siblingProbeKey = nil }
            }
            let step: SiblingFinder.Step?
            do {
                step = try await FileSystem.withDeadline(Self.siblingProbeLimit) {
                    forward
                        ? await SiblingFinder.step(after: currentURL, order: order)
                        : await SiblingFinder.step(before: currentURL, order: order)
                }
            } catch {
                step = nil
            }
            guard let self, self.isStillWanted(intent), self.appState?.currentBook?.id == bookAtStart else { return }
            if let wait, self.isOpenWaitCancelled(wait) { return }
            let folderName = currentURL.deletingLastPathComponent().lastPathComponent
            switch step {
            case .found(let url):
                open(url, intent)
            case .atEnd:
                if claims { UserFeedback.beep() }
            case .notListed:
                // 開いた後に本が動いた・消えた(または、この並びに入らない形の本)。ビープだけでは理由が分からない(コードレビュー)。
                guard claims else { return }
                self.appState?.postViewerNotice(locale.text(
                    "“%@” is no longer in its folder, so the next or previous book can’t be found.", currentURL.lastPathComponent
                ))
            case .unreadable:
                guard claims else { return }
                self.appState?.postViewerNotice(locale.text(
                    "The folder “%@” can’t be read, so the next or previous book can’t be found.", folderName
                ))
            case nil:
                guard claims else { return }
                self.appState?.postViewerNotice(locale.text("The location of “%@” isn’t responding.", folderName))
            }
        }
    }

    /// 同じフォルダの次/前の本を探すのを待つ上限(`stepToSibling`)。親フォルダの子フォルダの中まで読むので、コレクションの本の
    /// 確かめ(`StoredBookLocator.limit`)と同じ長さにする。
    private static let siblingProbeLimit: Duration = StoredBookLocator.limit
    private struct SiblingProbeKey: Equatable {
        let path: String
        let forward: Bool
    }
    /// いま走っている同じフォルダの探索(`stepToSibling`)。
    private var siblingProbeKey: SiblingProbeKey?

    /// 次の本・前の本(一覧の並びを含む)として開くときの向きと、一覧の並びならその残り(`open(request:step:)`)。
    struct BookStep: Sendable {
        let forward: Bool
        /// 一覧の並びをたどっているときの、開こうとしている本より先の位置。nil なら同じフォルダの兄弟をたどる。
        var sequence: SequenceSteps?
    }

    /// 一覧の並びの、まだ確かめていない位置(向きの順。近い順)。
    struct SequenceSteps: Sendable {
        let sequence: BookSequence
        var remaining: [Int]
    }

    enum SequenceProbeResult {
        case found(position: Int, url: URL)
        /// 端まで開ける本が無い。
        case end
        /// 1 冊の確かめが期限を過ぎた(先へ進まずに止める。openInSequence のコメント)。
        case timedOut
        /// 待つ間に取り消された・もう要らなくなった。
        case abandoned
    }

    /// 並びの残りを近い順に確かめ、最初に開ける本の位置と URL を返す(見つからない本は飛ばす)。確かめは FileSystem の上で、1 冊ごとに
    /// 期限つき。繋がっていないボリューム上のパスは触らずに飛ばす。openInSequence と、開いた本が画像の本でない EPUB だったときの
    /// 続き(open(request:step:))が使う。
    private func nextReachable(in steps: inout SequenceSteps, stillWanted: () -> Bool) async -> SequenceProbeResult {
        let mounts = FileSystem.volumes()
        while !steps.remaining.isEmpty {
            guard !Task.isCancelled, stillWanted() else { return .abandoned }
            let position = steps.remaining.removeFirst()
            let entry = steps.sequence.entries[position]
            if case .file(let path) = entry, mounts.isOnDisconnectedVolume(URL(fileURLWithPath: path, isDirectory: false)) { continue }
            let probe = sequenceMaterial(for: entry)
            // 裏の解決 ―― 飛ばす本の共有へ繋ぎに行かない。
            let status = await StoredBookLocator.check([probe], purpose: .background, within: Self.sequenceProbeLimit)?.first
            guard !Task.isCancelled, stillWanted() else { return .abandoned }
            guard let status else { return .timedOut }
            if let url = status.usableURL { return .found(position: position, url: url) }
        }
        return .end
    }

    /// ノーマルの窓の「次の本へ」「前の本へ」で、行き先をシークレットウインドウへ回したとき(シークレットフォルダの本で、「常に
    /// シークレットウインドウで開く」が ON)、その本を**越えた**ことにする控え(2026-10-04 の監査 O-10・決定 3)。この窓は今の本の
    /// ままなので、以前は次にまた同じ本を探し当てて回し続け、ノーマルの窓ではその本の先へ進めなかった。同じ向きの次の一歩は
    /// この本(一覧の並びならその位置)から探す。逆向きは今の本から(越えた本の手前は今の本そのもの)。この窓で次の読み込みを
    /// 始めたら・本を閉じたら捨てる。
    struct PassedOverBook {
        let forward: Bool
        let url: URL
        /// 一覧の並びをたどっていたなら、回した本の位置へ動かした並び。
        let sequence: BookSequence?
    }
    private(set) var passedOverBook: PassedOverBook?

    /// 一覧の並び(`bookSequence`)の次/前の本を開く。**見つからない本は飛ばして**その先を試し、端まで無ければ何もしない
    /// (同じフォルダの本へは戻らない ―― 一覧で絞り込んだ範囲の外へ出ないため。利用者の指示 2026-09-22)。
    /// 開く本の URL の決め方は一覧から開いたときと同じ(コレクションの本は項目のブックマークから、スマートライブラリの本は
    /// パスから。`sequenceMaterial(for:)`)。
    ///
    /// ■ 確かめはすべてメインの外で、1 冊ごとに期限つき(2026-09-22 の 2 回目の監査で指摘)
    /// 以前はコレクションの本をメインで解決・存在確認し(`CollectionStore.resolvedExistingURL`)、見つからない本を飛ばして
    /// **残りの候補すべて**を順に試していた。1 クリックで 1 冊を確かめる一覧と違い、ボリュームが応答しないと「候補の数 ×
    /// ネットワークの待ち(SMB で 30 秒)」ぶんメインが止まる。いまは `FileSystem` の上で確かめ、`sequenceProbeLimit` を過ぎたら
    /// **先へ進まずに止める**(鳴らす)。飛ばして先へ進むと、眠っていたディスクが起きるのを待てば開けた本を、黙って越えて
    /// しまう ―― 止めておけば、もう一度押したときにはディスクが起きている。繋がっていないボリューム上のパス(スマート
    /// ライブラリの本)は、マウント表の綴りだけで分かるので触らずに飛ばす。
    ///
    /// - Parameter origin: いま表示中の本の並び(`bookSequence`)。待つ間にこれが変わったら(別の本を開いた)やめる。`sequence` と
    ///   違うのは、シークレットウインドウへ回した本を越えて探すとき(`passedOverBook`)だけ。
    private func openInSequence(
        _ sequence: BookSequence, forward: Bool, initialEdge: InitialPageEdge?, startsSlideshow: Bool = false,
        origin: BookSequence? = nil, claimsOpenIntent: Bool = true
    ) {
        let origin = origin ?? sequence
        let candidates = sequence.candidatePositions(forward: forward)
        guard !candidates.isEmpty else {
            // 並びの端(2026-10-06 の応答性の点検 R2-2。以前は黙って何もしなかった)。頼まれていない一歩(スライドショーの末尾)は黙る。
            if claimsOpenIntent { UserFeedback.beep() }
            return
        }
        sequenceTask?.cancel()
        // 確かめを待つ間に別の本を頼んだら(開く意図。R6-1。利用者が頼んでいない進み方なら控えるだけ ―― openSibling の
        // claimsOpenIntent)・並びが変わったらやめる。
        let intent = claimsOpenIntent ? beginOpenIntent() : openIntentWithoutClaiming()
        // 確かめの間は札を出す(R2-2。1 冊ごとに最長 `sequenceProbeLimit`、見つからない本を飛ばす間も)。
        let wait = claimsOpenIntent ? beginOpenWait(intent: intent) : nil
        let locale = appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale
        sequenceTask = Task { [weak self] in
            defer { if let wait { self?.endOpenWait(wait) } }
            guard let self else { return }
            var steps = SequenceSteps(sequence: sequence, remaining: candidates)
            let result = await self.nextReachable(in: &steps, stillWanted: { [weak self] in
                guard let self else { return false }
                return self.bookSequence == origin && self.isStillWanted(intent)
            })
            guard !Task.isCancelled, self.bookSequence == origin, self.isStillWanted(intent) else { return }
            if let wait, self.isOpenWaitCancelled(wait) { return }
            switch result {
            case .found(let position, let url):
                // ページ送りの延長なので、別のウインドウへ譲らない(openSibling と同じ)。開いた本が画像の本でない EPUB なら、
                // 残りの位置から続きを試す(step)。
                self.open(
                    request: BookOpenRequest(url, sequence: sequence.moved(to: position)),
                    reusesExistingWindow: false, initialEdge: initialEdge, startsSlideshow: startsSlideshow,
                    step: BookStep(forward: forward, sequence: steps), intent: intent
                )
            case .timedOut:
                // 期限切れ(応答しないボリューム・眠っていたディスク)。上の「先へ進まずに止める」。以前はビープだけで、待たせた理由が
                // 分からなかった(R2-2)。
                guard claimsOpenIntent else { return }
                self.appState?.postViewerNotice(locale.text("The location of the next book didn’t respond. Try again later."))
            case .end:
                // 残りに開ける本が無かった(見つからない本ばかり)。
                if claimsOpenIntent { UserFeedback.beep() }
            case .abandoned:
                return
            }
        }
    }

    /// 一覧の並びをたどって次の本を探している最中の仕事(テストが終わりを待つ。続けて押されたら前のものは取り消す)。
    private(set) var sequenceTask: Task<Void, Never>?

    // MARK: - 開く意図(2026-10-04 のレビューの R6-1)

    /// **待ってから本を開く入口**(確かめ・下調べ・解決を待ってから `open` を呼ぶもの)が、待った後に「まだ開いてよいか」を
    /// 確かめるための印。**後から頼んだ方が勝つ。**
    ///
    /// ■ なぜ要るのか
    /// 以前は入口ごとに `openRequestToken`(`open(request:)` と `cancelOpen()` で進む)を控えて照合していた。それは「待つ間に
    /// 別の本を**開いた**」は分かるが、待ち始めたときには何も進めないので、待つ入口が 2 つ重なると**先に終わった方**が開いて
    /// 番号を進め、後から頼んだ方が黙って捨てられた(眠っている NAS の本 A をドロップ → 下調べの間にコレクションの本 B を押す
    /// → A が先に終わると A が出て B は消える)。照合の無い入口(ファイルブラウザの画像フォルダ、サイドパネルの通り抜け、編集
    /// ウインドウの「開く」)もあった。
    ///
    /// ■ 決まり
    /// - 待ってから開く入口は、**待ち始めるときに** `beginOpenIntent()` で意図を進め、待った後に `isStillWanted(_:)` で照合し、
    ///   開くときはその意図を `open(request:intent:)` へ渡す。照合に落ちたら結果を捨てる。利用者が後から別の本を頼んだ
    ///   (または中止した)ので、**鳴らさず知らせもしない**(見つからない・期限切れの知らせも出さない)。
    /// - その場で頼まれた `open(request:)`(意図を持たない)・`cancelOpen()`(利用者の中止)も意図を進める。読み込みの失敗・
    ///   棚の本を別の窓へ譲る(`abandonLoad`)・`closeBook()`(スライドショーの末尾・書き出しの後の動作でも呼ばれる)は進めない ――
    ///   利用者が何も頼んでいないのに捨てさせない。
    /// - 開く先の窓が待った後でないと決まらない入口(ブックマーク・レイアウトの編集ウインドウ・Finder から開いた本)は、
    ///   `beginOpenIntentForAnyWindow()` で意図を取り、決まった窓の `isStillWanted(_:)` で照合する。番号はアプリ全体で 1 本の
    ///   時計から振るので、窓をまたいでも「どちらが後に頼まれたか」が比べられる。焦点の無いメニューの「最近使った項目」は、開く先の
    ///   窓を押した時点で決めるので、その窓の `beginOpenIntent()`(置き換えるときだけ。`RecentFilesStore.resolveForOpening`)。
    /// - 窓を作った要求は、窓を作ると頼んだ時点で時計から番号を取り(`noteWindowCreatingRequest`。窓を作る所が `openWindow` の
    ///   直前に呼ぶ)、作られた窓が最初の要求を開くときにそれを引き取る(`noteInitialRequest`)。それより前に取られた窓をまたぐ
    ///   意図は、その窓では通らない(レビューの RC-2)。
    /// - 自分では何も頼んでいない入口(サイドパネルのフォルダブラウザの通り抜けで画像を映す、起動時に前回の本を開き直す、
    ///   スライドショーの末尾・書き出しの後の動作で次の本へ進む ―― `openSibling(after:claimsOpenIntent: false)`)は
    ///   `openIntentWithoutClaiming()` で今の意図を控えるだけにする ―― 先に頼まれた本を捨てさせない。控えた後にこの窓で何か
    ///   頼まれた・開いたら(開いた回数も控えに入る)、自分の結果を捨てる。
    struct Intent: Equatable, Sendable {
        fileprivate let serial: UInt64
        /// `openIntentWithoutClaiming()` で控えたときの、この窓で開いた回数(`openRequestCount`)。自分で頼んだ意図では nil。
        fileprivate let openCount: UInt64?
    }

    /// 意図の番号を振る時計(アプリ全体で 1 本。上の「窓をまたいでも比べられる」)。
    private static var openIntentClock: UInt64 = 0
    /// この窓でいちばん後に頼まれた意図の番号。
    private var latestOpenIntentSerial: UInt64 = 0
    /// この窓で `open(request:)` を受けた回数(窓を作った要求は数えない)。`openIntentWithoutClaiming` の控えが見る。
    private var openRequestCount: UInt64 = 0
    /// 窓を作ると頼んだ時点の意図の番号(上の決まりの「窓を作った要求」。2026-10-04 のレビューの RC-2)。キーは要求の値
    /// (WindowGroup の値と同じ。同じ値の窓が既にあれば SwiftUI はそれを前へ出すだけなので、後から頼んだ方で上書きしてよい ――
    /// そのとき残る行は、同じ値の次の窓が作られるときに上書きされる)。
    ///
    /// **古い行は捨てる**(2026-10-05 の監査 A2-3)。行が消えるのは作った窓が最初の要求を開いたときだけなので、窓が作られなかった
    /// (同じ値の窓を前へ出しただけ)・出る前に閉じられたときは残り続けた。値は要求ごと(一覧の並び `BookSequence` も入る)なので、
    /// 頼むたびに積もる。窓は頼んでから 1 秒もかからずに最初の要求を開くので、`windowCreatingIntentLifetime` を過ぎた行は要らない。
    private static var windowCreatingIntentSerials: [BookOpenRequest: (serial: UInt64, notedAt: ContinuousClock.Instant)] = [:]
    private static let windowCreatingIntentLifetime: Duration = .seconds(60)

    /// 待ってから開く入口が、待ち始めるときに呼ぶ(この窓で先に頼まれていた入口の結果を捨てさせる)。
    func beginOpenIntent() -> Intent {
        Self.openIntentClock += 1
        latestOpenIntentSerial = Self.openIntentClock
        dropSupersededOpenWaits()
        return Intent(serial: latestOpenIntentSerial, openCount: nil)
    }

    /// 開く先の窓が待った後でないと決まらない入口の意図(どの窓の意図も進めない)。
    static func beginOpenIntentForAnyWindow() -> Intent {
        openIntentClock += 1
        return Intent(serial: openIntentClock, openCount: nil)
    }

    /// 窓を作る所(`BookWindowOpener.presentNewWindow`)が、本の要求で `openWindow` を呼ぶ直前に
    /// 呼ぶ(RC-2)。
    static func noteWindowCreatingRequest(_ request: BookOpenRequest) {
        openIntentClock += 1
        let now = ContinuousClock.now
        windowCreatingIntentSerials = windowCreatingIntentSerials.filter { now - $0.value.notedAt < windowCreatingIntentLifetime }
        windowCreatingIntentSerials[request] = (openIntentClock, now)
    }

    /// 窓を作った要求を開く(`open(request:isInitialRequest: true)`)。頼んだ時点の番号を引き取る。控えが無ければ(窓を作る所を
    /// 通らずに作られた窓)今の時計で新しく振る ―― 少なくとも、窓が出る前に取られた意図は通さない側へ倒す。開いた回数は数えない。
    private func noteInitialRequest(_ request: BookOpenRequest) {
        let serial: UInt64
        if let noted = Self.windowCreatingIntentSerials.removeValue(forKey: request) {
            serial = noted.serial
        } else {
            Self.openIntentClock += 1
            serial = Self.openIntentClock
        }
        latestOpenIntentSerial = max(latestOpenIntentSerial, serial)
    }

    /// 自分では何も頼んでいない入口の控え(上の決まりの最後)。
    func openIntentWithoutClaiming() -> Intent {
        Intent(serial: latestOpenIntentSerial, openCount: openRequestCount)
    }

    /// その意図の結果を、まだこの窓で開いてよいか(その後この窓で別の本が頼まれていないか)。
    func isStillWanted(_ intent: Intent) -> Bool {
        guard latestOpenIntentSerial <= intent.serial else { return false }
        if let openCount = intent.openCount { return openCount == openRequestCount }
        return true
    }

    // MARK: - 開く前の確かめの間の表示(2026-10-06 の応答性の点検 R2)

    /// 開く前の確かめ(兄弟の探索・ドロップの下調べ・履歴やスマートライブラリの本の確かめ …)を待っている入口の印。
    ///
    /// **読み込み中の札(`BookLoadingOverlay`)は、これが空でない間も出す。** 以前は札が `loadingProgress`(`open(request:)` が
    /// 読み込みを始めた後)にしか連動せず、その手前の確かめは入口ごとに 0〜45 秒、何も出ないまま待った(点検 R2。回転表示が
    /// あるのはコレクションの本だけだった)。待つ入口は `waitToOpen(in:_:intent:isEnabled:_:)` を通る。
    /// 確かめから読み込みへ移るときは、`open(request:)` が `loadingProgress` を立てた**後**に印を下ろす(`endOpenWait` は次の周回で
    /// 下ろす)ので、札は途切れず、400ms の待ちも測り直さない(以前は確かめの後にさらに 400ms 待ってから出た。R2-7)。
    struct Wait: Hashable, Sendable {
        fileprivate let id: UInt64
        let purpose: Purpose
        /// この窓の本を置き換える入口なら、その開く意図の番号。**後から別の本が頼まれた(意図が進んだ)ら、待ちの途中でも札を下ろす**
        /// (`dropSupersededOpenWaits`。コードレビュー ―― 以前は確かめが返るまで、後から開いた本の上に札と暗幕が最長 45 秒残った)。
        /// nil は新しいタブ・ウインドウへ開く入口(この窓の本と競わない)。
        fileprivate let intentSerial: UInt64?

        /// 札の文言を分ける(開く入口か、本の場所を確かめるだけの入口 ―― スマートライブラリの「Finder に表示」「コピー」など ―― か)。
        enum Purpose: Sendable {
            case opening
            case locating
            /// コレクションへ本を足している(ホームへのドロップの振り分けとブックマークの作成)。
            case adding
        }
    }
    /// 待っている入口(複数のことがある ―― 新しいタブへ開く確かめを 2 つ続けて頼んだなど)。札は 1 つでも在れば出す。
    @Published private(set) var activeOpenWaits: Set<Wait> = []
    private var openWaitCounter: UInt64 = 0
    /// 札の「中止」で打ち切った印の番号(これ以下の印の結果は捨てる)。置き換える入口は開く意図(`isStillWanted`)で照合するので、
    /// これを見るのは新しいタブ・ウインドウへ開く入口(この窓の本と競わない)だけ。
    private var openWaitsCancelledThrough: UInt64 = 0

    var isWaitingToOpen: Bool { !activeOpenWaits.isEmpty }
    /// 札に出す待ちの種類(開く入口が 1 つでもあれば「開いています」)。待っていなければ nil。
    var openWaitPurpose: Wait.Purpose? {
        guard !activeOpenWaits.isEmpty else { return nil }
        if activeOpenWaits.contains(where: { $0.purpose == .opening }) { return .opening }
        if activeOpenWaits.contains(where: { $0.purpose == .locating }) { return .locating }
        return .adding
    }

    func beginOpenWait(_ purpose: Wait.Purpose = .opening, intent: Intent? = nil) -> Wait {
        openWaitCounter += 1
        let wait = Wait(id: openWaitCounter, purpose: purpose, intentSerial: intent?.serial)
        activeOpenWaits.insert(wait)
        return wait
    }

    /// 印を下ろす。**次の周回で**下ろす ―― 待った後に `open(request:)` が読み込みを始めるなら、その間に札が一度消えて、
    /// 400ms 待ち直してから出直すことがないように(上の型コメント)。
    func endOpenWait(_ wait: Wait) {
        DispatchQueue.main.async { [weak self] in
            self?.activeOpenWaits.remove(wait)
        }
    }

    /// 札の「中止」で打ち切られたか(新しいタブ・ウインドウへ開く入口が、待った後に見る)。
    func isOpenWaitCancelled(_ wait: Wait) -> Bool {
        wait.id <= openWaitsCancelledThrough
    }

    /// 待ってから開く入口の共通の流れ(2026-12-20): 札を出し、`check`(開く前の確かめ)を待ち、**まだ頼んだときのままなら**その答えを返す。
    /// nil はもう要らなくなった ―― 後からこの窓で別の本が頼まれた・札の「中止」が押された・待つ間に機能が OFF になった。利用者はもう別の
    /// ことをしているので、呼ぶ側は黙って捨てる(鳴らさず知らせもしない)。
    ///
    /// - Parameter opening: 札を出す窓。nil(本のウインドウが 1 つも無い)なら札なしで確かめるだけ。**待つ間は持たない**(要るたびに
    ///   読む。呼ぶ側は `[weak appState]` から渡す)―― 持つと、待つ間に閉じた窓の後始末(`deinit`)が確かめの返るまで遅れる。
    /// - Parameter intent: この窓の本を置き換える入口なら、**待ち始めるとき**(Task を作る前)に取った開く意図。nil は新しいタブ・ウインドウへ
    ///   開く・Finder に表示するなど、この窓の本と競わない頼み ―― 続けて頼まれても互いに捨てず、頼んだ窓を閉じても捨てない
    ///   (以前は入口ごとに照合が違い、待つ間にこの窓で本を開くと新しいタブの頼みまで消えるものがあった)。
    static func waitToOpen<T>(
        in opening: @autoclosure () -> BookOpening?, _ purpose: Wait.Purpose = .opening, intent: Intent? = nil,
        isEnabled: () -> Bool = { true }, _ check: () async -> T
    ) async -> T? {
        /// 置き換える入口が、まだこの窓で開いてよいか(窓が閉じていたら開く先が無い)。
        func isWanted() -> Bool {
            guard let intent else { return true }
            guard let opening = opening(), opening.appState != nil else { return false }
            return opening.isStillWanted(intent)
        }
        guard isWanted() else { return nil }
        let wait = opening()?.beginOpenWait(purpose, intent: intent)
        defer { if let wait { opening()?.endOpenWait(wait) } }
        let result = await check()
        if let wait, opening()?.isOpenWaitCancelled(wait) == true { return nil }
        return isEnabled() && isWanted() ? result : nil
    }

    /// コレクションの本の場所を確かめて `perform` へ渡す(ホームのコレクションの中と、サイドパネルのツリーの共通の入口)。
    ///
    /// **解決と在るかの確かめはメインの外で**(2026-09-27、表示の切り替えの監査の 11)。以前はメインのまま `.userOpen` で解決していて、
    /// 眠っている・応答しない NAS の本だと、SMB のタイムアウト(約 30 秒)まで何も出ないまま固まった(StoredBookLocator の型コメント)。
    /// 待つ間の札と、待つ間にライブラリ機能が OFF になったときの取りやめは `waitToOpen`。行の値は呼ばれた時点で写し取る(待つ間に
    /// 外されていることがある)。
    ///
    /// 見つからなければ理由を窓の下に短く知らせる。`missing` があれば、期限切れのほかはそちらへ渡す。
    static func locate(
        _ item: CollectionItemRow, records: ItemRecords, for appState: AppState?, preferences: AppPreferences,
        purpose: Wait.Purpose, intent: Intent?, missing: (@MainActor (BookOpenFailure) -> Void)? = nil,
        perform: @escaping @MainActor (URL) -> Void
    ) {
        let (bookID, title) = (item.bookID, item.title)
        Task { @MainActor [weak appState] in
            let answer = await waitToOpen(
                in: appState?.opening, purpose, intent: intent, isEnabled: { preferences.libraryFeatureEnabled }
            ) {
                await StoredBookLocator.check(
                    [await StoredBookLocator.material(forBookID: bookID, records: records)], purpose: .userOpen)
            }
            guard let answer else { return }
            let status = answer?.first
            if let url = status?.usableURL { return perform(url) }
            guard let failure = BookOpenFailure(status) else { return }
            if let missing, status != nil { return missing(failure) }
            appState?.postViewerNotice(failure.toast(name: title, locale: preferences.effectiveLocale))
        }
    }

    /// 開く意図が先へ進んだ(この窓で別の本が頼まれた・中止した)ので、それより前の意図の札を下ろす。今の意図の札(読み込みへ移る
    /// 入口のもの)は残す ―― 読み込みの札へ途切れずに移るため(`endOpenWait` のコメント)。
    private func dropSupersededOpenWaits() {
        let superseded = activeOpenWaits.filter { ($0.intentSerial ?? .max) < latestOpenIntentSerial }
        guard !superseded.isEmpty else { return }
        activeOpenWaits.subtract(superseded)
    }

    /// `open(request:)` を受けた・中止した。待っていた入口の結果を開くとき(`intent` あり)は、その意図の番号を引き継ぐ ――
    /// 新しい番号にすると、後から頼まれて別の窓の意図として待っている入口(編集ウインドウ・Finder)まで捨ててしまう。
    private func noteOpenRequest(fulfilling intent: Intent?) {
        if let intent {
            latestOpenIntentSerial = max(latestOpenIntentSerial, intent.serial)
        } else {
            Self.openIntentClock += 1
            latestOpenIntentSerial = Self.openIntentClock
        }
        openRequestCount += 1
        dropSupersededOpenWaits()
    }

    /// 開く前の下調べ(`open(urls:)`)・同じフォルダの次/前の本を探している最中の仕事。テストが終わりを待つ(2026-10-04 の監査 O-7)。
    /// 取り消しはしない ―― 待った後に開く意図(`isStillWanted`)と表示中の本で、まだ頼んだときのままかを確かめる。
    private(set) var openProbeTask: Task<Void, Never>?

    /// 一覧の並びをたどるとき、1 冊の確かめを待つ上限(`openInSequence` のコメント)。眠っていた外付けディスクが回り出す
    /// 数秒は待ち、応答しない SMB の 30 秒は待たない。
    nonisolated static let sequenceProbeLimit: Duration = .seconds(5)

    /// 一覧の並びの 1 冊を確かめる材料。コレクションの本は項目のブックマークから(開く権限でもある ―― パスだけで在るかを確かめると、
    /// 許可の無い場所の本はサンドボックスで「無い」になる)、スマートライブラリの本と項目が見つからなくなった本は記録したパスで。
    private func sequenceMaterial(for entry: BookSequence.Entry) -> ItemStatus.Material {
        if case .collectionItem(let id, _) = entry, let item = appState?.collectionStore?.item(withID: id) {
            return .init(recordedPath: item.bookID, bookmark: appState?.collectionStore?.anyBookmarkData(forBookID: item.bookID))
        }
        return .init(recordedPath: entry.path, bookmark: nil)
    }

    func closeBook() {
        // 開く意図は進めない(R6-1)。閉じるのはスライドショーの末尾・書き出しの後の動作のように、利用者がその場で頼んでいない
        // こともある ―― 待っている入口(利用者が頼んだ本)をそれで捨てさせない(以前の照合でも、閉じても待っている入口は開いた)。
        openTask?.cancel()
        // 戻る先(表示中の本)が無くなる。下でスコープもすべて閉じる。
        loadRestorePoint = nil
        bookSequence = nil
        passedOverBook = nil
        appState?.currentBook = nil
        appState?.clearSiblingBooks()
        siblingProbeKey = nil
        // 開いていた本のセキュリティスコープ付きアクセスを閉じる(securityScopedBookURLsの
        // コメント参照)。
        securityScopedBookURLs.forEach { $0.end() }
        securityScopedBookURLs = []
    }

    /// シークレットフォルダの本をシークレットウインドウで開いてほしい、という頼み(2026-10-03。`open(request:)` が出し、ContentView が
    /// 受けて BookWindowOpener.openSecretBookPrivately を呼ぶ ―― 窓を開く OpenWindowAction は AppState に持たせない約束なので)。
    @Published private(set) var privateRedirect: PrivateRedirect?

    struct PrivateRedirect: Equatable {
        let id = UUID()
        let request: BookOpenRequest
        /// 着地の指定とスライドショー(前の本の最後のページへ、など)。**今あるシークレットウインドウで入れ替えるときだけ**引き継ぐ ――
        /// 新しい窓・タブは作られた窓が自分で要求を開くので、渡す口が無い(1 ページ目から、スライドショー無し)。
        var initialEdge: InitialPageEdge?
        var startsSlideshow = false
        /// 回した後、本を一度も出していない元の窓を閉じてよいか。**窓を作った要求の読み込みから回したときだけ** true
        /// (2026-10-04 の監査: 以前は窓ごとの「本を開くために作った」だけで決めていたので、最初の本が開けずにホームへ戻った窓から
        /// 後でシークレットフォルダの本を開くと、利用者が使っていたその窓が閉じた)。
        var closesUnusedWindow = false
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    /// 通り抜けの移動(サイドパネルのフォルダブラウザ)でシークレットウインドウへ回した先と、その本(2026-10-04 の監査 O-4・決定 4。
    /// BookWindowOpener.openSecretBookPrivatelyQuietly)。次の通り抜けは同じタブで入れ替える。
    private weak var passThroughPrivateTargetState: AppState?
    private var passThroughPrivateURL: URL?
    /// 回した先で開いた直後の、その窓の開く意図の控え(`openIntentWithoutClaiming`。2026-10-04 のレビューの R7-5)。これが今も
    /// 通る(その窓でその後何も頼まれていない)間は、その窓を入れ替え先にする。
    private var passThroughPrivateIntent: Intent?
    /// 初回(新しいタブ・窓を作った)で、その窓がまだ分からない間に来た次の通り抜けの要求と、待ち始めた時刻(R7-5)。窓が分かったら
    /// そこで開く。以前はこの間にも新しいタブを足していた。
    private var passThroughPrivatePendingSince: Date?
    private var passThroughPrivatePendingRequest: BookOpenRequest?
    /// 初回の窓が分かるのを待つ上限(BookWindowOpener.newlyOpenedWindow が探すのは 0.5 秒ほど)。過ぎたら見失ったものとして、
    /// 次の通り抜けはまた新しく開く。控えた要求は、過ぎた時点で回し直す(`takeExpiredPassThroughPending`。レビューの RC-6)。
    static let passThroughPendingLimit: TimeInterval = 3

    /// 回した先で開いた(`target` がその窓。`target.open` の**後**に呼ぶ)。
    func notePassThroughPrivateTarget(_ target: AppState, url: URL) {
        passThroughPrivateTargetState = target
        passThroughPrivateURL = url
        passThroughPrivateIntent = target.opening.openIntentWithoutClaiming()
        passThroughPrivatePendingSince = nil
    }

    /// 初回で、新しいタブ・窓を作り始めた(窓はまだ分からない)。
    func notePassThroughPrivateTargetPending(url: URL) {
        passThroughPrivateTargetState = nil
        passThroughPrivateURL = url
        passThroughPrivateIntent = nil
        passThroughPrivatePendingSince = Date()
        passThroughPrivatePendingRequest = nil
    }

    /// 初回の窓を作り始めた後、窓が分かる前に次の通り抜けが来たら、その要求を控えて true(窓が分かったら開く。`takePassThroughPending`)。
    func deferPassThroughWhileTargetIsPending(_ request: BookOpenRequest, now: Date = Date()) -> Bool {
        guard let since = passThroughPrivatePendingSince else { return false }
        guard now.timeIntervalSince(since) < Self.passThroughPendingLimit else {
            passThroughPrivatePendingSince = nil
            passThroughPrivatePendingRequest = nil
            return false
        }
        passThroughPrivatePendingRequest = request
        return true
    }

    /// 初回の窓が分からないまま上限を過ぎていたら、控えていた要求を取り出す(呼ぶ側が回し直す)。2026-10-04 のレビューの RC-6:
    /// 窓が見つからない(`BookWindowOpener.presentNewWindow` は見つけられないと onOpened を呼ばない)と、控えた要求は次の通り抜けまで
    /// 残り、次が来なければ黙って捨てられた。窓が分かった後・まだ上限の内なら nil。
    func takeExpiredPassThroughPending(now: Date = Date()) -> BookOpenRequest? {
        guard let since = passThroughPrivatePendingSince,
              now.timeIntervalSince(since) >= Self.passThroughPendingLimit else { return nil }
        return takePassThroughPending()
    }

    /// 初回の窓が分かった(または見失った)。窓が分かる前に来た要求があれば返す(呼ぶ側がその窓で開く)。
    func takePassThroughPending() -> BookOpenRequest? {
        defer {
            passThroughPrivatePendingSince = nil
            passThroughPrivatePendingRequest = nil
        }
        return passThroughPrivatePendingRequest
    }

    /// 次の通り抜けで入れ替える先。控えた窓がまだ開いていて、**回した後その窓で何も頼まれていない**ときだけ ―― 利用者がその
    /// タブで別の本を読み始めていたら、それを入れ替えない(R7-5。以前は「何も出していないか、前回回した本を出している」で見たので、
    /// 前の本を出したまま次を読み込んでいる最中・読み込みに失敗した後は見失い、通り抜けるたびにタブを足していた)。控えが無ければ、
    /// 前回回した本を出しているシークレットウインドウ。
    func passThroughPrivateTarget(in launchCoordinator: LaunchCoordinator) -> AppState? {
        guard let url = passThroughPrivateURL else { return nil }
        if let target = passThroughPrivateTargetState, target.isPrivateWindow, target.hostWindow != nil,
           launchCoordinator.allOpenAppStates.contains(where: { $0 === target }),
           let intent = passThroughPrivateIntent, target.opening.isStillWanted(intent) {
            return target
        }
        return launchCoordinator.openAppState(forBookAt: url, isPrivate: true)
    }

    /// 読み込みを始めた後でやめるときに、表示中の本のぶんへ戻すための控え(`open(request:)` の beforeOpen)。
    private struct StateBeforeOpen {
        let scopedURLs: [URL]
        let sequence: BookSequence?
        let initialEdge: InitialPageEdge?
        let startsSlideshow: Bool
    }

    /// 表示中の本のぶんへ戻して、読み込みをやめる(棚を読み替えた先が、別のウインドウで開いていた・シークレットウインドウへ回すとき)。
    /// 先に開き直してから、新しい本のぶんを閉じる(同じ URL でも途切れないように。securityScopedBookURLs のコメント)。
    private func restoreState(_ beforeOpen: StateBeforeOpen) {
        let reopened = Self.beginAccess(beforeOpen.scopedURLs)
        securityScopedBookURLs.forEach { $0.end() }
        securityScopedBookURLs = reopened
        bookSequence = beforeOpen.sequence
        pendingInitialEdge = beforeOpen.initialEdge
        pendingStartsSlideshow = beforeOpen.startsSlideshow
        abandonLoad()
    }

    /// 次の本・前の本で画像の本でない EPUB を飛ばした先の本のスコープを開き、前に飛ばした先のぶんを閉じる(2026-10-04 のレビューの
    /// R7-1)。開けたら(`securityScopedBookURLs` へ足したら)その URL を返す。読み込みが既に別の要求に替わっていれば何もしない
    /// (スコープの一覧はその要求のもの)。失敗したときは `restoreState` が一覧ごと表示中の本のぶんへ戻す。
    private func adoptCandidateScope(_ url: URL, replacing previous: URL?, token: UUID) -> URL? {
        guard openToken == token else { return previous }
        // 先に開いてから閉じる(同じ URL でも途切れないように。securityScopedBookURLs のコメント)。
        let scope = FileSystem.beginAccess(url)
        if let previous { releaseScopes(of: [previous]) }
        guard scope.isOpen else { return nil }
        securityScopedBookURLs.append(scope)
        return url
    }

    /// `securityScopedBookURLs` のうち `urls` のぶんを閉じて外す。
    private func releaseScopes(of urls: [URL]) {
        securityScopedBookURLs.removeAll { scope in
            guard scope.urls.contains(where: urls.contains) else { return false }
            scope.end()
            return true
        }
    }

    /// URL ごとにスコープを開き、開けたものだけを返す(1 つずつ閉じられるように ―― `releaseScopes`)。
    private static func beginAccess(_ urls: [URL]) -> [AccessScope] {
        urls.map { FileSystem.beginAccess($0) }.filter(\.isOpen)
    }

    /// 棚を読み替えた先の本がシークレットフォルダの中なら、読み込みをやめてシークレットウインドウへ回す(「常にシークレットウインドウで
    /// 開く」が ON のとき)。回したら true。
    ///
    /// 次の本・前の本で画像の本でない EPUB を飛ばした先(2026-10-04 の監査 O-1)もここを通る。`sequence` は回した先へ渡す並び
    /// (飛ばして着いた位置)、`step` があれば回した本を越えたことにする(passedOverBook)。
    private func redirectShelfBookIfNeeded(
        _ book: URL, shelfRequest: BookOpenRequest, sequence: BookSequence?, step: BookStep?,
        beforeOpen: StateBeforeOpen, token: UUID
    ) -> Bool {
        guard openToken == token,
              BookWindowOpener.shouldOpenSecretBookPrivately(BookOpenRequest(book), opensPrivately: isPrivateWindow)
        else { return false }
        let initialEdge = pendingInitialEdge, startsSlideshow = pendingStartsSlideshow
        // 回した先の窓が本を読めるよう、棚のフォルダのアクセスを渡す(この窓はすぐ下で閉じる。コードレビューの指摘: 棚をパネルや
        // ドロップで開いて許可の外にあると、本の URL だけでは読めない)。新しい窓・タブへの受け渡しと同じ 10 秒の橋渡し。
        // EPUB を飛ばした先の本(一覧の並びのブックマークから解いた本)も渡す(R7-1。棚の中の本なら棚のぶんで足りるが、
        // 渡しても害は無い)。
        FileSystem.beginAccess(shelfRequest.urls + [book]).handOff()
        restoreState(beforeOpen)
        if let step { passedOverBook = PassedOverBook(forward: step.forward, url: book, sequence: sequence) }
        privateRedirect = PrivateRedirect(
            request: BookOpenRequest(book, recordsInHistory: shelfRequest.recordsInHistory, sequence: sequence),
            initialEdge: initialEdge, startsSlideshow: startsSlideshow, closesUnusedWindow: token == initialOpenToken)
        return true
    }
}
