import Foundation
import AppKit
import Combine
import SwiftUI
import SwiftData

/// アプリ全体で「今どの本を開いているか」を管理する。
/// 本棚は持たず、パネル選択・ドラッグ&ドロップ・Finderからの「開く」だけで本を開く。
@MainActor
final class AppState: ObservableObject {
    /// このウインドウがシークレットウインドウ(File › 新規シークレットウインドウ)かどうか。
    ///
    /// ■ 設計(ユーザー要望。Google Chromeのシークレットウインドウに倣った)
    /// アプリ全体のON/OFFトグルではなく**ウインドウ単位**の属性にしてある。AppStateは
    /// ウインドウごとに1つなので、「このウインドウで開いた本は何も記録しない」という性質が
    /// そのまま載り、通常ウインドウと並行して使える。ウインドウを閉じた時点で終わりなので、
    /// 「ONにした時点で既に開いていた本はどうなるのか」という中途半端な状態も生まれない。
    /// 生成時に確定し、以後変わらない(`let`)。
    ///
    /// ■ trueのとき書かないもの(=「その本を閉じた後に一切残らない」の定義)
    /// - 「最近開いたファイル」(RecentFilesStore)・「最後に開いていた本」(LastActiveBookStore)
    /// - 読書状態(BookReadingState。読書位置・表示モード等)
    /// - ブックマーク・レイアウト・メタデータの登録・編集、および
    ///   EPUB/PDF/ComicInfo.xmlからのそれらの自動取り込み
    /// - コレクションへの登録・編集(ライブラリ/コレクションの作成・リネーム・削除、本の
    ///   追加・削除)と、そのカバー画像の抽出(CollectionCoverStore)。シークレット
    ///   ウインドウのウェルカム画面は編集モードに入れないため、入り口の時点で塞がっている
    /// - ディスク上のサムネイルキャッシュ(ThumbnailDiskCache)・ページ一覧キャッシュ
    ///   (BookPageListCache。入れ子の書庫を含む本の**構造キャッシュ**と、下調べで分かった
    ///   **ページ寸法**(Entry.pageSizes。PageLoader.persistPageSizesIfNeeded)も同じ保管庫にあり、
    ///   シークレットウインドウでは書かないだけでなく**読みもしない** ―― 読むだけなら痕跡は
    ///   残らないが、同じ本でも開き方によって挙動が変わるのを避けるため。
    ///   BookLoader.restoredFromStructureCache / PageLoader.loadPersistedPageSizes参照。
    ///   下調べが作る進捗バー用サムネイル(PageLoader.scanPage)も同じガード)
    /// - スマートライブラリの本の記録(MetadataCorpusStore)と前回の一覧(catalog.json)。シークレットウインドウだけで出している間は
    ///   書かない(SmartLibraryCatalog.persistingCount)。保存した前回の一覧を読んで先に出すのは許す
    /// - 本の移動・リネーム追従によるbookIDの書き換え(reconcileBookIDIfMoved)や識別子の補完
    ///   (backfillIdentifiers)。これらも既存行への書き込みなので行わない
    /// - ファイルブラウザのよく使う項目の登録・削除、最後に表示したフォルダ、一括リネームの前回の入力(FileBrowserState.isPrivate)、
    ///   アイコン表示の絵のディスクキャッシュ(FileBrowserThumbnailProvider の savesToDisk。読むのは許す)。ファイル操作そのものは許す
    /// 既存データの**読み取り**(登録済みブックマークへのジャンプ、保存済みレイアウトでの表示、
    /// 環境設定)は通常どおり行う。書き込みを伴う操作のUI(メニュー・ツールバー・コンテキスト
    /// メニュー・サイドパネルの＋/鉛筆ボタン)は、このウインドウがフォーカス中はグレーアウトする。**項目ごと消すのは相手の機能が
    /// OFF のときだけ**(利用者の決定 2026-09-23)。どのウインドウにも属さない編集ウインドウ(「ブックマーク・レイアウトの編集」など。
    /// 「ウインドウ」メニューからも開ける)は、「今読んでいる本」を LaunchCoordinator.activeRecordableBookAppState から取り、
    /// このウインドウの本を対象にしない。本の書き出しはページ一覧キャッシュを使わない(BookExportViewModel.usesPageListCache)。
    /// 各書き込み箇所のガードはこのフラグを直接参照している(grep "isPrivateWindow" /
    /// "skipsPersistence")。新しい永続化経路を足すときは、ここに列挙したうえで同じガードを入れること。
    ///
    /// ■ 「その場限りの本」も同じ扱いになる
    /// ユーザーが直接渡した画像ファイルから作った本(MangaBook.isTransient。1枚でも複数枚でも)は、
    /// **通常ウインドウで開いていても上と同じものを一切書かない**。両者をORした値が
    /// ViewerViewModel.skipsPersistence / BookOpening.open内のローカル変数skipsPersistenceで、
    /// 実際のガードはそちらが担う。何を書かないかの一覧はこのコメントを正典とし、
    /// なぜ書いてはいけないのかはMangaBook.BookOriginのコメントを参照。
    /// ただし**フォルダのアクセス権(FolderAccessStore)だけは例外**で、本の記録ではなく
    /// サンドボックスの権限そのものなので、どちらの場合も従来どおり付与・保存してよい。
    ///
    /// ■ シークレットフォルダの本も同じ扱いになる(2026-10-03。SecretFolderStore)
    /// シークレットフォルダの中の本(MangaBook.isInSecretFolder。開いた時点の値)も`leavesNoRecord`に入り、どの窓で
    /// 開いても上と同じものを書かない。本を開かずに書く所(ホームの絵のディスクキャッシュ・コレクションへの追加・
    /// スマートライブラリの一覧・メタデータ生成・表紙の抽出・動画の絵の先作り・書き出しや編集ウインドウのキャッシュ)は、
    /// 窓ではなく場所で決めるので`SecretFolderStore.isSecretAppWide`で断る(.claude/plans/secret-folder-plan.md §3.2)。
    /// 窓の性質(履歴の表示・サイドパネル・ほかの本やフォルダへの操作)は**元のモードのまま**で、変わるのは
    /// 見た目だけ ―― ビューアに出ている間、外観一式とタイトルの「(シークレット)」がシークレットウインドウと同じになる
    /// (ContentView.showsAsPrivate)。
    ///
    /// ■ StackNest の本も同じ扱いになる(2026-10-18、利用者の決定「シークレットフォルダの本と同じ扱い」)
    /// 記録の鍵を持たない StackNest の本(同一性の付かない古い StackNest。MangaBook.hasRecordKey)も`leavesNoRecord`に入る。参照ファイルは
    /// 開くたびに同じパスへ書き直され、前回と同じ本かを qooViewer から確かめられないので、上のどれも残さない。同一性の付く本は
    /// 2026-12-21 から記録を残し、この見た目にならない。シークレットフォルダの本と違うのは:
    /// - タイトルは「(StackNest) 題名」(シークレットウインドウでは「(シークレット) (StackNest) 題名」)。外観はシークレットの揃い
    /// - 読書位置を StackNest へ返すのは続ける(保存データではない。シークレットウインドウでは返さない ――
    ///   ViewerViewModel.init(writesBackToStackNest:))
    /// - 本の置き場所が無い(MangaBook.hasBrowsableLocation): 前後の本・同じフォルダのファイル・Finder / ファイルブラウザで表示・
    ///   フォルダへのアクセスの許可・「直前の本へ戻る」は淡色、サイドパネルのフォルダブラウザは理由だけを出す
    ///
    /// 一方、次の2つは**シークレットウインドウ固有**で、その場限りの本・シークレットフォルダの本には適用しない
    /// (混同すると、通常ウインドウでその場限りの本を開いた瞬間に履歴が消える。タイトルの表記だけはシークレットフォルダの
    /// 本にも付ける ―― 上の段落):
    /// - 履歴の**表示**を隠すこと(ウェルカム画面・サイドパネル・File › 最近開いたファイル)
    /// - ウインドウタイトルの「(シークレット)」表記、主ウインドウの資格判定
    ///
    /// ■ 履歴の表示
    /// 記録しないだけでなく、シークレットウインドウでは(通常ウインドウで作られた)履歴も
    /// 一切表示しない(ユーザー要望)。ウェルカム画面・サイドパネルの履歴・File › 最近開いた
    /// ファイルの3箇所が、このフラグ(メニューはMenuCheckmarkState.isPrivateWindow)を見て空にする。
    let isPrivateWindow: Bool

    /// このウインドウを「普通のウインドウ」として扱ってよいか。
    ///
    /// シークレットウインドウには、記録を残さないこととは別に、次のような**役割上の除外**が
    /// 付いてまわる。
    ///   ・主ウインドウ(位置・サイズの記憶、外部からの「開く」の受け皿)にならない
    ///   ・「同じ本が既に開かれているか」の判定から外れる(LaunchCoordinator参照)
    ///   ・Finder等の外部から渡された本の行き先候補から外れる
    /// これらはいずれも「シークレットは例外的で、普通のウインドウが別に居る」ことを前提に
    /// している。ところが環境設定「シークレットモードで起動」(ユーザー要望)をONにすると、
    /// **シークレットのほうが普通**になり、前提が逆転する。そのまま除外を適用し続けると、
    /// 外部から本を開くたびに新しいウインドウが増える・ウインドウの位置が記憶されない、
    /// といった形で破綻する。
    ///
    /// そこで、これらの除外判定はすべて`isPrivateWindow`を直接見るのではなく、このプロパティを
    /// 見るようにしてある。**記録を残すかどうかの判定(skipsPersistence、履歴の表示、
    /// ウインドウタイトルの「(シークレット)」)には使わないこと** ―― あちらは既定かどうかに
    /// 関わらず`isPrivateWindow`のままでよい(既定でも記録は残さない)。
    var actsAsRegularWindow: Bool {
        !isPrivateWindow || AppPreferences.isPrivateModeDefault
    }

    /// このウインドウから本の痕跡(読書位置・ブックマーク・レイアウト・メタデータ・履歴・最後に開いていた本・キャッシュ)を書くとき、
    /// 窓口へ渡す値(2026-12-16、要求 Q38 ―― 計画 .claude/plans/write-permission-plan-2026-12-16.md)。シークレットウインドウか、表示中の本が
    /// 記録を残さない本(`leavesNoRecord`。開いた時点の値)か、**書く瞬間に**その本がシークレットフォルダの中なら `.discarded`。
    /// 以前は書く所ごとに `isPrivateWindow || leavesNoRecord` を書いてストアを呼ばずに止め、シークレットフォルダは開いた時点の値だけを見ていた。
    func recording(forBookID bookID: String) -> Recording {
        let leavesNoRecord = currentBook.map { $0.id == bookID && $0.leavesNoRecord } ?? false
        let rule = ViewerViewModel.recordingRule(bookLeavesNoRecord: leavesNoRecord, isPrivateWindow: isPrivateWindow)
        return Recording.of(bookID: bookID, leavesNoRecord: rule.skipsPersistence)
    }

    /// 見えている本(無ければこのウインドウ)に書けるか。シークレットウインドウ・その場限りの本・シークレットフォルダの本では書けない。
    var allowsSavingShownBook: Bool {
        currentBook.map { recording(forBookID: $0.id) == .kept } ?? !isPrivateWindow
    }

    /// 開いている本に、qooViewer から辿れる置き場所があるか(StackNest の本には無い。MangaBook.hasBrowsableLocation)。
    var shownBookHasLocation: Bool { currentBook?.hasBrowsableLocation ?? true }

    /// このウインドウで「本を開く」こと(読み込み・次の本/前の本・開く意図・待ちの札。2026-12-20 に分けた)。
    let opening: BookOpening
    private var openingChanges: AnyCancellable?

    /// シークレットフォルダの一覧の変化の購読(init のコメント)。
    private var secretFoldersObserver: AnyCancellable?

    /// - Parameter hiddenChrome: 「隠す」3つの初期値。**最初のフレームから正しい姿で描く**
    ///   ために、ウインドウを組み立てる時点で渡す(AppPreferences.HiddenChromeのコメント参照)。
    ///   既定は「何も隠していない」で、テストはそのまま使う ―― 既定でUserDefaultsを読むと、
    ///   テストが利用者の設定に触れることになる。
    /// - Parameter secretFolderChanges: シークレットフォルダの一覧の変わった知らせを聞く先(`SecretFolderStore.changes`。アプリの一覧は
    ///   `.default`、テストは自分のストアのものを渡す)。
    init(
        isPrivateWindow: Bool = false, usesPageListCache: Bool = true,
        hiddenChrome: AppPreferences.HiddenChrome = .init(), secretFolderChanges: NotificationCenter = .default
    ) {
        self.isPrivateWindow = isPrivateWindow
        opening = BookOpening(isPrivateWindow: isPrivateWindow, usesPageListCache: usesPageListCache)
        // initの中の代入はdidSetを通らないので、preferencesへの書き戻しは起きない
        // (この時点ではまだpreferences自体がnil)。
        self.hideToolbar = hiddenChrome.toolbar
        self.hideProgressBar = hiddenChrome.progressBar
        self.hideSidePanel = hiddenChrome.sidePanel
        opening.appState = self
        // 読み込みの進み具合・待ちの札・シークレットへの回しは、今までどおりこのウインドウの状態の変化として届ける。
        openingChanges = opening.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        edgeRevealChanges = edgeReveal.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // 削除の取り消しに「ファイルブラウザが出ている画面で積んだか」を付ける(DataUndoStack.recordsOnFileBrowserScreen。監査 M-2)。
        // 編集メニューが振り分けに使う値(メニューの写しの home)と同じものを見る ―― 別の式で見ると、積んだ画面と取り出す画面の
        // 判定が食い違う。
        dataUndo.recordsOnFileBrowserScreen = { [weak self] in
            guard let home = self?.menu.home else { return false }
            return home.isShown && home.mode == .browser
        }
        // 表示中の本の書き込みの可否(`recording(forBookID:)`・ビューアの `recording`)は書く瞬間のシークレットフォルダの一覧で決まる
        // (要求 Q38・決定 A)。一覧が変わったら購読している画面(ビューア・サイドパネル・メニューバーの写し)に淡色を決め直させる。
        // 知らせはストアの知らせ先(`SecretFolderStore.changes`)で聞く(テストの作ったストアの知らせは、そのストアの先にだけ出る)。
        secretFoldersObserver = secretFolderChanges.onMain(SecretFolderStore.didChange) { [weak self] _ in self?.objectWillChange.send() }
        #if DEBUG
        DebugLiveInstances.didCreate("AppState")
        #endif
    }

    deinit {
        #if DEBUG
        DebugLiveInstances.didRelease("AppState")
        #endif
    }

    @Published var currentBook: MangaBook?
    /// メニューバーへ自分を弱く渡す箱(`FocusedAppStateReference`。ウインドウごとに 1 つ)。
    lazy var focusReference = FocusedAppStateReference(self)
    @Published var errorMessage: String?

    /// このウインドウ(タブ)で**直前に開いていた本**(2026-09-28、利用者の要望「ホームから前の本に戻るボタン」)。
    ///
    /// 本を開けた時点で置き換え、閉じても(`closeBook`)消さない ―― ホームへ戻ったあとに、この本へ戻るための控え。開いた
    /// ことが一度も無いタブでは nil で、ホームのボタン(`HomeLastBookButton`)は淡色になる。
    ///
    /// **メモリの上にだけ持ち、ファイルにも UserDefaults にも書かない**(利用者の指示)。だからシークレットウインドウでも
    /// 使える(`isPrivateWindow` が書かないと約束しているのは記録であって、このウインドウが生きている間の状態ではない)。
    /// 「前回の本」(`LastActiveBookStore`)や履歴とは別物: あちらはアプリをまたいで残す記録、こちらはこのタブの中だけの控え。
    @Published var lastOpenedBook: LastOpenedBook?

    /// `lastOpenedBook` の中身。
    struct LastOpenedBook: Equatable {
        /// 開き直すための要求(棚のフォルダ・画像をまとめた 1 冊・コレクションから開いた並びも、そのまま)。URL は開いたときの
        /// URL そのもので、ブックマークから解決したもののセキュリティスコープも持っている(`open(request:)` が開き直す)。
        let request: BookOpenRequest
        /// 実際に開いた本の場所(棚なら中の 1 冊)。ファイルブラウザに選ばせるのはこちら。
        let sourceURL: URL
        /// 表示していた題名(ボタンのツールチップ用)。
        let title: String
        /// qooViewer から開き直せる本か(`MangaBook.canBeReopened`。2026-10-18、利用者の決定「案 2」: StackNest から受け取った本への
        /// 「直前の本へ戻る」は淡色)。参照ファイルは StackNest が渡すときにしか書き直されず、qooViewer から開き直すと古い開始ページ・
        /// 期限切れの鍵で開くことになる。開き直すのは渡したアプリから。ファイルブラウザに選ばせもしない(参照ファイルは本の置き場所では
        /// ない。MangaBook.hasBrowsableLocation)。
        var canBeReopened = true
        /// 本を渡したアプリの名前(`MangaBook.handedOverBy`。押せない理由の文)。
        var handedOverBy: String?
    }

    /// 直前の本(`lastOpenedBook`)へ**いま戻れるか**(2026-09-29、利用者の指摘「戻る先の本が移動したり削除されたりして
    /// 開けなくなった後もグレーアウトしない」)。
    ///
    /// 控えは「開けた時点」の写しなので、その後に本が消えても移っても控え自体は変わらない。以前はボタンの淡色の条件が
    /// 「控えが無い」だけで、押すたびに「見つかりません」の知らせが出るのに、ボタンは押せる見た目のままだった。
    /// 控えは消さずに、戻れるかどうかを別に持つ ―― 本が元の場所へ戻れば(ゴミ箱から戻した・取り消した・ボリュームを
    /// 繋ぎ直した)、また押せるようにするため。
    enum LastBookAvailability: Equatable, Sendable {
        /// 戻れる(確かめられなかった場合も。「読めなかった」は「無い」ではない)。
        case available
        /// 開いたときの場所に無い(`refreshLastBookAvailability` が確かめた)。そこにまた在れば `available` へ戻る。
        case missing
        /// 開き直そうとして失敗した(利用者の指摘: 一度押して開けない知らせが出た時点で、ボタンとして働かないことは
        /// 分かっている)。無いせいなら、直後の確かめで `missing` になる。**在るのに開けなかった**(壊れた・読めない)なら、
        /// 在ることを確かめ直しても押せる状態へは戻さない ―― 戻すと、押す → 失敗の知らせ → また押せる、を繰り返す。
        case failedToOpen
    }

    @Published var lastBookAvailability: LastBookAvailability = .available

    /// 「直前の本へ戻る」を押せるか。ボタンの淡色と `reopenLastBook` が同じものを見る(押せる見た目なのに何も起きない、
    /// を作らない)。
    /// 開き直せない本(渡された本)へは戻らない(`LastOpenedBook.canBeReopened`)。
    var canReopenLastBook: Bool {
        guard let lastOpenedBook, lastOpenedBook.canBeReopened else { return false }
        return lastBookAvailability == .available
    }

    /// 直前に開いていた本を、このウインドウで開き直す(ホームのボタン)。無い・戻れないなら何もしない。
    func reopenLastBook() {
        guard canReopenLastBook, let last = lastOpenedBook else { return }
        // 利用者が名指しした「開く」なので、履歴にも残す(2026-10-04 のレビューの R7-7)。控えの要求はサイドパネルのフォルダ
        // ブラウザの通り抜けで開いた本だと「履歴に残さない」のままで、シークレットウインドウへ回す本だと通り抜けの静かな回し方
        // (焦点を移さない。ContentView.applyShownBookObservers)になり、押したのに裏で開いていた。
        var request = last.request
        request.recordsInHistory = true
        opening.open(request: request)
    }

    /// 走っている確かめ(テストが終わりを待つ)。走っている間に次を頼まれたら、終わってからもう一度だけ確かめる
    /// (`lastBookProbeIsStale`) ―― 応答しないボリュームへの問い合わせを、頼まれた回数ぶん積まない。
    private(set) var lastBookProbeTask: Task<Void, Never>?
    private var lastBookProbeIsStale = false

    /// 直前の本が、開いたときの場所に今も在るかを確かめ直す。**ボタンが画面に出ている間だけ**、ボタンが頼む
    /// (`HomeLastBookButton`: 出たとき・アプリが前面に戻ったとき・アプリ自身がファイルを動かしたとき・ボリュームの
    /// 付け外し)。開き直しに失敗したときは自分でも頼む。
    ///
    /// 確かめは `FileSystem` の上で(応答しなければ今の状態のまま)。確かめるのは**ボタンが開く
    /// もの**(`request.urls`。棚ならフォルダ、画像をまとめた 1 冊ならその画像)で、実際に開いた本(`sourceURL`)ではない。
    func refreshLastBookAvailability() {
        // 開き直せない本(渡された本)は、在っても戻らないので確かめない(`LastOpenedBook.canBeReopened`)。
        guard let last = lastOpenedBook, last.canBeReopened else { return }
        guard lastBookProbeTask == nil else {
            lastBookProbeIsStale = true
            return
        }
        let urls = last.request.urls
        guard !urls.isEmpty else { return }
        lastBookProbeTask = Task { [weak self] in
            let presence = await FileSystem.read(at: urls[0], urgency: .soon) { access in LastBookPresence.probe(urls, access: access) }
            guard let self else { return }
            self.lastBookProbeTask = nil
            // 確かめている間に別の本を開けていたら、この答えは前の本のもの。
            if let presence, self.lastOpenedBook?.request.urls == urls {
                self.lastBookAvailability = self.lastBookAvailability.updated(by: presence)
            }
            if self.lastBookProbeIsStale {
                self.lastBookProbeIsStale = false
                self.refreshLastBookAvailability()
            }
        }
    }

    /// アプリ自身がファイルを動かした知らせ(`FileSystemChange`)のうち、直前の本に関わるものだけ確かめ直す(本そのもの・
    /// 入っているフォルダが移った・消えた・戻った)。
    func refreshLastBookAvailability(after change: FileSystemChange) {
        guard let last = lastOpenedBook else { return }
        let paths = Set(last.request.urls.map { PlaceKey.trimmingTrailingSlashes($0.path) })
        guard change.touchesAny(of: paths) else { return }
        refreshLastBookAvailability()
    }

    /// 現在開いている本と同じフォルダにある、他の本のURL一覧(現在の本自身は除く)。
    /// 「Fileメニュー」→「同じフォルダのファイルを開く」の一覧に使う。
    ///
    /// 変わるたびに `MenuCheckmarkState.siblingBooksRevision` を進める(メニューバーの作り直しの契機)。**メニューは参照
    /// (`focusedAppState`)から読む一覧の変化では作り直されない**(MenuCheckmarkState の型コメントの実機の記録)。
    /// 以前は一覧がこの値型に無く、許可を付けた後や並び順の設定を変えた後に走査が作り直しの**後**で終わると、「このフォルダへの
    /// アクセスを許可…」や前のフォルダの本が残った(2026-10-04 の監査 M-1)。一覧そのものを値に入れると、本体の評価のたびに
    /// 数千件の URL を比べることになるので、保留の後(`setSiblingBooks` の閉包の中)で進めた番号だけを入れる。
    @Published private(set) var siblingBooks: [URL] = []

    /// 表示中のビューアへの操作の橋渡し。本を開いていなければnil。
    var viewer: ViewerBridge?

    /// このウインドウの削除の取り消し(ブックマーク・履歴・コレクション。DataUndoStack の型コメント)。ホームとビューアで共有し、
    /// 画面へは ContentView が環境値 `\.dataUndoStack` で配る。
    let dataUndo = DataUndoStack()

    /// このウインドウへ落とされたファイル/フォルダの扱い(ウインドウ全体の受け口 ContentView.applyFileDropTarget と、ホームの
    /// インスペクタの列の受け口 HomeInspectorDropDelegate が共有する。2026-09-30)。**いつでも開く**。
    ///
    /// 2026-12-05 までは、ホームが「編集モードの本棚」の間だけドロップを横取りしてコレクションへ登録していた
    /// (`welcomeDropHandler`)。編集モードを無くし、登録するドロップは左ペインの行・一覧(CollectionSidebar)が自分の受け口で
    /// 受けるようにしたので、ここへ来るドロップはすべて「開く」。
    func openDroppedFiles(_ urls: [URL]) {
        opening.open(urls: urls)
    }

    /// ウインドウ全体の受け口より手前の受け口(インスペクタの列 HomeInspectorDropDelegate)が、`openDroppedFiles` へ回すドラッグを
    /// 受けている最中か。その間ウインドウ全体の受け口は反応しないので、ContentView がこれを見て同じ縁の強調を出す。
    @Published var isInnerFileDropTargeted = false

    /// 現在開いている本のブックマーク一覧。メニューバーの「ブックマーク」メニュー下部に
    /// 一覧表示するために、ViewerViewが自分自身のViewerViewModelの内容をここへ反映する
    /// (performViewerActionと同じ、本を表示している間だけ登録する仕組み)。
    /// 変わるたびに `MenuCheckmarkState.currentBookmarksRevision` を進める(`siblingBooks` と同じ理由。2026-10-04 の監査 M-1)。
    @Published private(set) var currentBookmarks: [BookmarkRow] = []
    /// 現在表示中のページ番号(0始まり)。currentBookmarksと突き合わせることで「現在のページが
    /// ブックマーク済みかどうか」を判定できる(`menu.isCurrentSpreadBookmarked` を決める
    /// ときに使う。currentBookmarksと同じ、ViewerViewが表示されている間だけ最新値を書き込む仕組み)。
    @Published private(set) var currentPageIndex = 0

    /// 端に近づけて出すもの(隠す設定のツールバー・プログレスバー・サイドパネル)の出し入れ。変化は自分の変化として届ける
    /// (init の `edgeRevealChanges`)ので、`AppState` を購読していれば足りる。
    let edgeReveal = EdgeReveal()
    private var edgeRevealChanges: AnyCancellable?

    /// サイドパネルが、ViewerViewの上に一時的に浮かぶ形(ホバー表示中)で表示されているか
    /// どうか。常時表示中(hideSidePanel == false)はパネルが専用の領域を占めているだけで
    /// 本の上には重ならないため、この値はfalseになる。ViewerViewはtrueの間だけ、背後の本の
    /// ページ送り(スクロール/スワイプ/キーボード/コンテキストクリック)を無視する
    /// (showThumbnailGridと同じ扱い。ViewerView.installScrollMonitor/installContextClickMonitor参照)。
    var isSidePanelFloatingOverlay: Bool { hideSidePanel && edgeReveal.isShown(.sidePanel) }

    /// ホバーで浮かせているサイドパネルの、スクリーン座標系での現在のフレーム
    /// (ContentViewがViewFrameReporterから受け取って更新する)。
    ///
    /// ページ一覧パネルを閉じるクリックの判定が、「画像表示エリアの上のクリック」から
    /// **その上に浮いているサイドパネルへのクリック**を除くために使う
    /// (ViewerView.installThumbnailGridDismissMonitorIfNeeded参照)。浮かせている間は
    /// パネルが画像表示エリアに重なるので、座標だけではどちらへのクリックか区別できない。
    ///
    /// `@Published`にしていないのは、この値を読むのがNSEventモニタのクロージャだけで、
    /// 画面の再描画とは無関係なため(レイアウトのたびに更新されるので、@Publishedにすると
    /// 無駄な再描画を誘発する)。**`isSidePanelFloatingOverlay`がtrueのときだけ参照すること**
    /// ―― パネルを隠すと報告が止まり、この値は最後のフレームのまま古くなる。
    var sidePanelScreenFrame: CGRect = .zero

    /// 常時表示(ドッキング)しているサイドパネルの、スクリーン座標系での現在のフレーム。
    /// 表示していない間は`.zero`(ContentViewが表示中だけ報告し、消えるときに戻す)。
    ///
    /// ビューアのスクロール/スワイプによるページ送りから、**パネルの上での操作**を除くために
    /// 使う(ViewerView.installScrollMonitor参照。ユーザー報告: 一覧の上でホイールを回すと、
    /// 一覧のスクロールと同時にページ送りまで起きてしまう)。浮かせているパネル
    /// (sidePanelScreenFrame)の側は、isSidePanelFloatingOverlayによる全体のガードで既に
    /// 除かれているため、ここで見るのは常時表示のときだけでよい。
    ///
    /// sidePanelScreenFrameと同じ理由で`@Published`にしていない(読むのはNSEventモニタだけ)。
    var dockedSidePanelScreenFrame: CGRect = .zero

    /// サイドパネルの下段(本の中身ブラウザ)が、ダブルクリックされた画像ファイルのパスから
    /// 「それが本の何ページ目か」を特定するために参照する、現在の本のページ一覧。
    ///
    /// MangaBookはstructであり、ViewerViewModelはinitで値渡しされた独自コピーを持つ。
    /// ページの並び替え・除外(レイアウト機能、ViewerViewModel.reloadLayoutData参照)による
    /// ライブな変更はViewerViewModel側のコピーにしか反映されず、currentBook(本を開いた
    /// 時点のコピー)には自動反映されないため、currentBook.pagesをそのまま使うと並び替え後に
    /// 誤ったページへジャンプしてしまう。そのため、currentBookmarks/currentPageIndexと同じ
    /// 「ViewerViewが自分自身のViewerViewModelの最新状態をここへ反映する」仕組みで、
    /// 別途この値を同期する(ViewerView.swiftの.onChange(of: viewModel.book.pages)参照)。
    @Published private(set) var currentBookPages: [PageRef] = []

    /// ViewerViewから、現在の本の最新のページ一覧を反映するために呼ばれる
    /// (updateCurrentBookmarksと同じ仕組み)。
    func updateCurrentBookPages(_ pages: [PageRef]) {
        currentBookPages = pages
    }

    /// ビューアに今実際に表示されているページのsortKey(単ページ表示なら1件、見開きで
    /// 2ページとも表示中なら2件、読み順)。サイドパネル下段(本の中身ブラウザ)が、
    /// 現在のページを一覧内で常にハイライト+スクロール表示し、ページ送りでフォルダ/
    /// ネストした書庫の境界をまたいだ場合は表示中のフォルダ/書庫ごと切り替えるために使う
    /// (BookContentsBrowserState.revealCurrentPage、ContentView.swiftの
    /// .onChange(of: appState.currentVisiblePageSortKeys)参照)。currentBookPagesと同じ理由で
    /// ViewerViewから同期してもらう。
    @Published private(set) var currentVisiblePageSortKeys: [String] = []

    func updateCurrentVisiblePageSortKeys(_ sortKeys: [String]) {
        currentVisiblePageSortKeys = sortKeys
    }

    /// 見開きで2ページとも表示しているときの、相方ページ(currentPageIndex + 1)。単ページ
    /// 表示や、見開きでも実際には1枚しか出ていない場合(横長画像の自動単ページ化など)はnil。
    ///
    /// サイドパネルのページモードが、画面に出ている2ページの**両方**をハイライトし、両方が
    /// 見えるようにスクロールするために使う(ユーザー報告: 見開きで2枚表示しているのに一覧の
    /// ハイライトが1行だけなのは違和感がある)。下段の本の中身ブラウザは
    /// currentVisiblePageSortKeysで既に2件ともハイライトしており、それに揃えた。
    /// currentVisiblePageSortKeysと同じ場所でViewerViewから同期してもらう。
    @Published private(set) var currentPartnerPageIndex: Int?

    func updateCurrentPartnerPageIndex(_ index: Int?) {
        guard currentPartnerPageIndex != index else { return }
        currentPartnerPageIndex = index
        // 相方が替わると「この見開きにブックマークがあるか」も変わる(isCurrentSpreadBookmarked。監査 V-3)。
        refreshIsCurrentPageBookmarked()
    }

    /// サイドパネル(ページモード)が、ページのサムネイルを取得するための橋渡し。
    /// サムネイルの実体はViewerViewModelが持つPageLoader(本ごとのactor。NSCacheつき)から
    /// 得るが、サイドパネルはViewerViewの外側(ContentView)にあってViewerViewModelを直接
    /// 参照できないため、jumpToPageIndex等と同じくViewerViewが表示されている間だけ自分自身を
    /// 登録する。nil(本を開いていない)の場合、ページモードは「本を開いていません」の表示になる。
    ///
    /// 【重要】この値が変わるたびにサイドパネル側のサムネイル読み込みをやり直す必要があるため、
    /// クロージャ自体は@Publishedにできない(関数はEquatableでなく、@Publishedにしても
    /// 差し替えの検知には使えない)。代わりに、本を開くたびに増えるページモード用の世代番号
    /// (pageThumbnailGeneration)を別途@Publishedで公開し、サイドパネルはそちらを
    /// .task(id:)の識別子に混ぜることで確実に読み込み直す。
    var loadPageThumbnail: ((Int) async -> CGImage?)?

    /// サイドパネル(ページモード)の行のサムネイルにカーソルをホバーしたときの、拡大
    /// プレビュー用の画像を取得するための橋渡し(ユーザー要望。ページ一覧グリッド・
    /// 「ブックマーク・レイアウトの編集」ウインドウと同じ拡大プレビューをここでも出すため)。
    /// loadPageThumbnailは進捗バー用の低解像度サムネイルで、そのまま拡大すると粗くなるため、
    /// プレビューにはこちら(ViewerViewModel.loadPreviewImage(at:)。ポップオーバーの枠に
    /// 合わせた解像度)を使う。
    /// 登録・解除はloadPageThumbnailと同時に行われるため、世代番号も共用する。
    var loadPageImage: ((Int) async -> CGImage?)?

    /// loadPageThumbnailの登録・解除のたびに増える世代番号(上のコメント参照)。
    @Published private(set) var pageThumbnailGeneration = 0

    func updateLoadPageThumbnail(
        _ loader: ((Int) async -> CGImage?)?,
        pageImageLoader: ((Int) async -> CGImage?)? = nil
    ) {
        loadPageThumbnail = loader
        loadPageImage = pageImageLoader
        pageThumbnailGeneration &+= 1
    }

    /// ViewerViewから、現在のブックマーク一覧を反映するために呼ばれる。
    ///
    /// siblingBooksと同じ理由で、メニューバーのメニューが開いている間は保留する
    /// (この一覧はそのまま「ブックマーク一覧」メニューの項目数になり、本を開いた直後の
    /// 反映など非同期に変わりうる。詳細はMenuBarMenuGateの型コメント参照)。
    func updateCurrentBookmarks(_ bookmarks: [BookmarkRow]) {
        liveCurrentBookmarks = bookmarks
        MenuBarMenuGate.shared.run(menuGateKey("currentBookmarks")) { [weak self] in
            // 比べずに毎回進める(以前は行が `@Model` で参照で比べたので、同じ行の名前の変更を見分けられなかった。値になった今も
            // 呼ばれるのは一覧が変わったときなので、比べ直さない)。
            guard let self else { return }
            self.currentBookmarks = bookmarks
            self.updateMenu { $0.currentBookmarksRevision &+= 1 }
        }
        refreshIsCurrentPageBookmarked()
    }

    /// ViewerViewから、現在のページ番号を反映するために呼ばれる(updateCurrentBookmarksと同じ仕組み)。
    ///
    /// この値だけは**保留しない**。メニューの内容には直接使わず(メニューが使うのは下の
    /// isCurrentSpreadBookmarked)、サイドパネルの現在ページのハイライト・自動スクロールが
    /// これを見ているため、保留するとメニューを開いている間サイドパネルが追従しなくなる。
    func updateCurrentPageIndex(_ index: Int) {
        currentPageIndex = index
        refreshIsCurrentPageBookmarked()
    }

    /// 保留を通さない、常に最新のブックマーク一覧。isCurrentSpreadBookmarkedの再計算にだけ使う
    /// (メニューが読むcurrentBookmarksは保留されるため、そちらを基準にすると保留中の再計算が
    /// 古い一覧を見てしまう)。
    private var liveCurrentBookmarks: [BookmarkRow] = []

    private func refreshIsCurrentPageBookmarked() {
        let partner = currentPartnerPageIndex
        let isBookmarked = liveCurrentBookmarks.contains { $0.pageIndex == currentPageIndex || $0.pageIndex == partner }
        updateMenu { $0.isCurrentSpreadBookmarked = isBookmarked }
    }

    /// 表示メニューの「ツールバーを隠す」。ウインドウ表示のときのみ効果があり、
    /// フルスクリーン表示中はこの設定に関わらず、フルスクリーン用の自動隠し/自動表示
    /// (マウスを画面端に近づけたときだけ表示)が優先される(ViewerView.body参照)。
    /// AppState自体はウインドウ(タブ)ごとに新しく作られる一時的なものだが、値が変わるたびに
    /// preferences(アプリ全体で共有・UserDefaultsに保存)へも書き戻すことで、次にウインドウを
    /// 開いたときや次回アプリを起動したときにも同じ設定が再現されるようにしている
    /// (初期値の引き継ぎはContentView.onAppear参照)。
    @Published var hideToolbar = false {
        didSet {
            guard oldValue != hideToolbar else { return }
            preferences?.hideToolbar = hideToolbar
        }
    }
    /// 表示メニューの「プログレスバーを隠す」。hideToolbarと同様、ウインドウ表示のときのみ
    /// 効果があり、フルスクリーン中は常にフルスクリーン用の自動隠し/自動表示が優先される。
    @Published var hideProgressBar = false {
        didSet {
            guard oldValue != hideProgressBar else { return }
            preferences?.hideProgressBar = hideProgressBar
        }
    }
    /// 表示メニューの「サイドパネルを隠す」。hideToolbar/hideProgressBarと違い、フルスクリーン
    /// 中かどうかに関わらず常に効果がある(サイドパネルはツールバー/プログレスバーと違って
    /// フルスクリーン専用の別の自動隠し挙動を持たない)。既定はOFF(=常時表示)。ONのときだけ、
    /// マウスをウインドウの端(環境設定のsidePanelPositionで選んだ左右どちらか)に近づけたときの
    /// 一時表示(edgeReveal)が意味を持つ
    /// (ContentView.sidePanelAnswer参照)。
    @Published var hideSidePanel = false {
        didSet {
            guard oldValue != hideSidePanel else { return }
            preferences?.hideSidePanel = hideSidePanel
            // 常時表示へ戻したら、ホバー表示中の印は落とす。浮いていたパネルは組み込みの
            // パネルに置き換わって見えなくなるが、この値が立ったままだとツールバー/
            // プログレスバーの自動表示が「サイドパネルが主導権を握っている」と見なされて
            // 効かなくなる(EdgeReveal.follow参照。浮いている
            // パネル自身の右クリックから隠す設定を外した場合、カーソルはウインドウの中なので
            // 自動で閉じる経路も通らない。監査で指摘)。
            if !hideSidePanel {
                edgeReveal.hide(.sidePanel)
            }
        }
    }

    /// メニューバーが読む値(`MenuCheckmarkState`)。書くのは `updateMenu` だけ。
    @Published private(set) var menu = MenuCheckmarkState()
    /// 保留を通さない最新の値。
    private var liveMenu = MenuCheckmarkState()

    /// メニューバーが読む値を書く、ただ 1 つの口。書くのは ContentView(出ている本・ファイルブラウザ・ホーム)、ViewerView(`viewer`)、
    /// このクラス(ブックマーク・同じフォルダのファイルの印)。
    ///
    /// **メニューバーのメニューが開いている間は反映を保留する。** 値の多くはユーザーの操作と無関係に非同期で変わり、しかもメニューの
    /// **項目数**を左右する:
    ///   ・viewer.hasPartnerPageDisplayed → 「画像のエクスポート」が1項目↔3項目、レイアウトのグループが左右2サブメニュー↔平坦
    ///   ・viewer.has(Current|Partner)PageLayoutOverride → 「レイアウト情報を削除する」の有無で4項目↔6項目
    ///   ・fileBrowser.navigation → 「移動」メニューの中身の入れ替わり
    /// 開いている最中に変わると macOS 26 ではメニューの再構築でアプリが落ちる(MenuBarMenuGate の型コメント)。チェックマークや
    /// グレーアウトだけを左右する値も含めてまとめて保留し、メニューを開いている間は一貫した1つのスナップショットを見せる。
    ///
    /// 値が変わったときだけ代入する。@Published は同じ値の代入でも発火し、ビューアはページを1枚めくるたびに2回以上ここへ来るので、
    /// 無条件に代入するとこの AppState を購読している ContentView を何度も再評価させる。
    func updateMenu(_ change: (inout MenuCheckmarkState) -> Void) {
        change(&liveMenu)
        publishMenu()
    }

    private func publishMenu() {
        MenuBarMenuGate.shared.run(menuGateKey("menu")) { [weak self] in
            guard let self, self.menu != self.liveMenu else { return }
            self.menu = self.liveMenu
        }
    }

    /// メニューバーへ渡す値(ContentView が `focusedSceneValue` で公開する)。保留した値に、このウインドウの設定を足したもの。
    var menuCheckmarkState: MenuCheckmarkState {
        var state = menu
        state.isPrivateWindow = isPrivateWindow
        state.hideToolbar = hideToolbar
        state.hideProgressBar = hideProgressBar
        state.hideSidePanel = hideSidePanel
        return state
    }

    /// このAppStateを他と区別するための識別子(menuGateKey(_:)専用)。ObjectIdentifierの
    /// hashValueではなくUUIDにしてあるのは、ハッシュ値は衝突しうるうえ、解放されたインスタンスの
    /// アドレスが再利用されると別のウインドウと同じ値になりうるため。
    private let menuGateInstanceID = UUID().uuidString

    /// 保留の単位を表すキー(MenuBarMenuGate.run(_:_:)へ渡す)。AppStateはウインドウごとに
    /// 別インスタンスがあるため、インスタンスの識別子を混ぜて別ウインドウの予約と混ざらない
    /// ようにする。
    func menuGateKey(_ name: String) -> String {
        "AppState.\(name)#\(menuGateInstanceID)"
    }

    /// siblingBooksへの唯一の書き込み口。メニューバーのメニューが開いている間は保留する。
    ///
    /// この値は「同じフォルダのファイルを開く」メニューの項目数そのもの(1項目の権限付与
    /// ボタン ↔ N項目の一覧)を決めるうえ、本を開いたあとのフォルダ走査が終わった瞬間に
    /// **ユーザーの操作と無関係に**変わる。開いている最中に変わるとmacOS 26では
    /// メニューの再構築でアプリが落ちる(詳細はMenuBarMenuGateの型コメント参照)。
    private func setSiblingBooks(_ newValue: [URL]) {
        MenuBarMenuGate.shared.run(menuGateKey("siblingBooks")) { [weak self] in
            guard let self, self.siblingBooks != newValue else { return }
            self.siblingBooks = newValue
            self.updateMenu { $0.siblingBooksRevision &+= 1 }
        }
    }

    /// 一覧を空にする。走査中のものがあれば取り消してから空にすること ―― 取り消さないと、
    /// 本を閉じた/開くのに失敗した後になって、走査し終えた古い一覧が届いて空でなくなる。
    func clearSiblingBooks() {
        siblingRefreshTask?.cancel()
        siblingRefreshTask = nil
        setSiblingBooks([])
    }

    /// performViewerAction/jumpToBookmark/addBookmarkAction/setScalingMode、および
    /// currentBookmarks・メニューのチェックマークの値(`updateMenu` の `viewer`)は、「今表示しているViewerViewが自分自身をappStateへ
    /// 登録する/閉じるときに取り除く」という仕組みで管理している。
    ///
    /// このAppState自体はウインドウ(タブ)ごとに1つだけ作られ、同じウインドウ内で本を
    /// 切り替える(ContentView.bodyの`ViewerView(...).id(book.id)`により、切り替えるたびに
    /// 古いViewerViewのonDisappearと新しいViewerViewのonAppearの両方が発生する)場合、
    /// この2つが同じappStateインスタンスへ書き込むため、SwiftUIが実際にどちらを先に
    /// 実行するかという保証が無い(新→旧の順で実行されると、新しい本の正しい登録が
    /// 古い本のonDisappearによる後始末で上書き消去されてしまい、メニューバーの
    /// 「ブックマークを追加」「ブックマークの編集」などが軒並み
    /// 反応しなくなる不具合になる。実際に本を連続して切り替えた際に発生が確認された)。
    ///
    /// この順序不定を解決するため、ViewerViewは自分自身を表す使い捨てのトークン(UUID)を
    /// onAppearのたびにここへ書き込み(activeViewerToken)、onDisappear側は「このトークンが
    /// 今も自分自身のものであるとき」だけ後始末(nilに戻す等)を行う。新しいViewerViewの
    /// onAppearが先に走っていれば、古いViewerViewのonDisappearの時点でこの値は既に
    /// 新しいトークンに書き換わっているため、後始末は行われず、新しい本の登録が
    /// 誤って消されることはない(逆に、本のウインドウ自体が閉じられて次のonAppearが
    /// 二度と来ない場合は、このトークンは古いままなので後始末は正しく実行される)。
    var activeViewerToken: UUID?

    /// NSOpenPanelの文言など、SwiftUIのView階層外で組み立てる文字列を
    /// 環境設定の「表示言語」に合わせて解決するために参照する。
    /// (QooViewerAppのonAppearで設定される。未設定の間はシステムのロケールを使う)
    weak var preferences: AppPreferences?

    /// 複数ウインドウ/タブの調整役。「この本はもう、同じ性質の別のウインドウ/タブで開かれて
    /// いないか」を調べるためだけに参照する(open(request:reusesExistingWindow:)参照)。
    /// (ContentView.onAppearで、他のストアと同じ場所で設定される)
    ///
    /// 未設定(nil)なら重複判定を行わず、従来どおりこのウインドウで開く。判定できないことを
    /// 理由に本が開かなくなるより、二重に開くほうがまだ穏当なため。
    weak var launchCoordinator: LaunchCoordinator?

    /// このAppStateを表示しているNSWindow(ContentViewのWindowAccessor経由で設定される)。
    /// Finderから別の本を開こうとしたとき(環境設定「本を開く」の「Finderから」が「新しいタブで
    /// 開く」の場合)、新しいタブをどのウインドウに追加すればよいかを確実に特定するために使う。
    /// 以前は「その時点でのNSApp.keyWindow」を頼りにタブの追加先を決めていたが、Finderからの
    /// 「開く」イベントが届く時点ではまだ本来のウインドウがキーウインドウになっていないことが
    /// あり、無関係な(あるいはこの操作の副作用として新しく作られた)ウインドウにタブが
    /// 追加されてしまう不具合があった。本を開いているAppStateそのものが持つウインドウ参照を
    /// 直接使うことで、常に正しいウインドウへタブを追加できるようにしている。
    weak var hostWindow: NSWindow?
    /// このウインドウが閉じたときのウインドウ(ContentView の閉じた知らせが控える)。WindowAccessor は閉じた後のウインドウでも
    /// 呼ばれることがあり、アプリが隠れている間は見えるかどうかで閉じたかを見分けられないので、これと比べる。
    weak var closedHostWindow: NSWindow?

    /// このウインドウのファイルブラウザ(改善要望7 段階4)。編集メニューの「取り消す」「やり直す」が
    /// ここから操作の積み場所へ届く。持ち主はContentView(`@StateObject`)なので weak。
    weak var fileBrowser: FileBrowserState?
    /// このウインドウのファイルブラウザの「開く」などの口(右クリックと同じもの。持ち主は FileBrowserPane の `@State`)。
    /// メニューバーのファイルブラウザの項目がここを通る(2026-09-15)。ペインが出ていない間は nil。
    weak var fileBrowserActions: FileBrowserActions?
    /// このウインドウのウェルカム画面の状態(段階 8)。「ファイルブラウザで開く」がモードを切り替える。持ち主はContentView。
    weak var welcomeLibrary: WelcomeLibraryState?
    /// このウインドウのスマートライブラリの状態。表示メニューの「アイコン」「リスト」が見せ方を切り替える(2026-09-27)。持ち主はContentView。
    weak var smartLibrary: SmartLibraryViewState?
    #if DEBUG
    /// サイドパネルの上段・下段の状態(実機の検証で、Debug の制御口が動かす・読むため。ContentView が入れる)。
    weak var debugSidePanelBrowser: SidePanelBrowserState?
    weak var debugBookContentsBrowser: BookContentsBrowserState?
    #endif

    /// ホーム(コレクション・スマートライブラリ)から出した「本の書き出し」シートの VM(2026-10-04 の監査 TW-6)。
    ///
    /// ビューアとファイルブラウザの 1 冊書き出しは、ウインドウを閉じたときに`cancel()`で同名確認の待ちを解く
    /// (ViewerExport.cancelBookExport、FileBrowserState.releaseResources)が、ホームのシートは View の
    /// `@State`に要求を持つだけで誰も取り消さなかった。同名確認の最中にタブ 1 枚の赤ボタンなどで閉じると、書き出しの Task が
    /// 答えを永久に待ち、`RunningWorkRegistry`に残って以後の終了のたびに「作業の途中」と尋ねられた。View の`onDisappear`は
    /// ウインドウごと閉じたときに来ないことがあるので(SmartLibraryPane の onAppear のコメント)、ウインドウの`willClose`から
    /// 届くこちらに控える。終わった VM を握り続けないよう弱い参照で持つ。
    private var homeBookExports: [WeakHomeBookExport] = []
    private struct WeakHomeBookExport { weak var viewModel: BookExportViewModel? }

    /// ホームから出した書き出しを、ウインドウが閉じたときに取り消す対象として控える。
    func trackHomeBookExport(_ viewModel: BookExportViewModel) {
        homeBookExports.removeAll { $0.viewModel == nil }
        homeBookExports.append(WeakHomeBookExport(viewModel: viewModel))
    }

    /// ウインドウが閉じる(ContentView の willClose)・ホームが畳まれるときに呼ぶ。走っている書き出しを止め、同名確認の待ちを
    /// 「スキップ」で解く(`BookExportViewModel.cancel()`)。
    func cancelHomeBookExports() {
        let exports = homeBookExports
        homeBookExports = []
        for export in exports { export.viewModel?.cancel() }
    }

    /// このウインドウの位置・サイズが決まって、最初の描画を1回通したか
    /// (ContentViewのWindowAccessorが立てる)。
    ///
    /// ■ 何のためか(ユーザー報告 2026-09-09)
    /// ウェルカム画面の一覧は、1画面に札が100枚載るような棚では最初のフレームの費用が
    /// そのまま起動の待ちに乗る。ウインドウの位置・サイズの復元と、トップバーなどの
    /// 基本パーツの描画を**先に**通してから札を描くために、一覧側がこれを見て待つ
    /// (CollectionGridView.grid)。札が数フレーム遅れて現れるのは、ウインドウの復元が
    /// 見えるより穏当だという判断(利用者の指定)。
    ///
    /// **必ずtrueになること。** WindowAccessorが発火しない経路があっても、ContentViewの
    /// onAppearが保険で立てる ―― ここがfalseのままだと一覧が永久に空になる。
    @Published private(set) var hasSettledWindowFrame = false

    /// 上を立てる唯一の口。2度目以降は何もしない(publishを繰り返さない)。
    func markWindowFrameSettled() {
        guard !hasSettledWindowFrame else { return }
        hasSettledWindowFrame = true
    }

    /// 「最近開いたファイルを開く」メニュー用の履歴。開くのに成功するたびに記録する。
    /// (QooViewerAppのonAppearで設定される)
    weak var recentFiles: RecentFilesStore?

    /// 環境設定「フォルダのアクセス権」で許可されたフォルダの管理。
    /// grantAccessToCurrentFolder()から許可を追加するのに使う。(QooViewerAppのonAppearで設定される。起動時のアクセス復元自体は
    /// FolderAccessStore自身のinitで行われるため、ここではURLを追加するためだけに参照する)
    weak var folderAccess: FolderAccessStore?

    /// ブックマーク(すべての本を横断)の管理。ツールバー・メニューバー・コンテキストメニュー・
    /// キーボードショートカットの「現在のページをブックマークから削除」から、
    /// BookmarkStore.delete(_:)を直接呼ぶために使う(削除・リネームはBookmarkStoreが
    /// SwiftDataを直接操作する設計のため。ViewerViewModel.swift:467あたりのコメント参照)。
    /// weakにしか保持しない。(QooViewerAppのonAppearで設定される)
    weak var bookmarkStore: BookmarkStore?

    /// ページレイアウト設定(本全体設定 + ページ単位設定)の管理。ユーザー要望:
    /// レイアウト・ブックマークが同一ボリューム内での移動・リネームを引き継げるようにしたい。
    /// open(url:)で本を開くたびに、bookmarkStoreと合わせてreconcileBookIDIfMoved
    /// (ファイルノード識別子(iノード番号)による自動追従)を呼ぶために参照する。
    /// bookmarkStoreと同じくweakにしか保持しない。(QooViewerAppのonAppearで設定される)
    weak var layoutStore: LayoutStore?

    /// 書誌メタデータの管理。layoutStore等と同じく、open(url:)で本を開くたびに
    /// reconcileBookIDIfMoved(ファイルノード識別子による自動追従)と、識別子・
    /// セキュリティスコープ付きブックマークの補完(backfillIdentifiers)を行うために参照する。
    /// 他のストアと同じくweakにしか保持しない。(QooViewerAppのonAppearで設定される)
    weak var metadataStore: BookMetadataStore?

    /// 保存データの行の窓口(読書位置。2026-12-14 の段 1)。開いた本がアプリの外で移っていたら、読書位置も付け替える
    /// (open の中)。他のストアと同じくweakにしか保持しない。(ContentView の connectWindowState で設定される)
    weak var records: Records?

    /// コレクション(ライブラリ → コレクション → 本)の管理。他のストアと同じく、
    /// open(url:)で本を開くたびにreconcileBookIDIfMoved(ファイルノード識別子による自動追従)と
    /// 識別子の補完を行うために参照する。weakにしか保持しない。
    /// (QooViewerAppのonAppearで設定される)
    weak var collectionStore: CollectionStore?

    /// 「同じフォルダのファイルを開く」の一覧を取得し直す走査。本を開いたときのほか、並び順に
    /// 関わる設定が変わったとき(ContentView参照)にも呼ばれる。
    ///
    /// 呼び出し口が複数ある以上、走査が終わる順番は呼ばれた順番と一致しない(フォルダによって
    /// かかる時間が違う)。**最後に始めたものだけが一覧に反映される**よう、始める前に前のものを
    /// 取り消す。
    private var siblingRefreshTask: Task<Void, Never>?

    /// 現在の本と同じフォルダにある他の本のURL一覧を取得し直す(「同じフォルダのファイルを開く」用)。
    func reloadSiblingBooks() {
        siblingRefreshTask?.cancel()
        // 置き場所の無い本(StackNest の本)では探さない(親フォルダは StackNest の Application Support の中で、並ぶのはほかの本の
        // 参照ファイル。MangaBook.hasBrowsableLocation)。メニューの「同じフォルダのファイルを開く」はこの本では淡色。
        guard let currentURL = currentBook?.sourceURL, currentBook?.hasBrowsableLocation != false else {
            siblingRefreshTask = nil
            setSiblingBooks([])
            return
        }
        // openSiblingと同じ理由で、並び順はTaskの外で取り出しておく。
        let order = opening.siblingBookOrder
        siblingRefreshTask = Task { [weak self] in
            let all = await SiblingFinder.siblingBookURLsAsync(of: currentURL, order: order)
            guard !Task.isCancelled, let self else { return }
            // 今開いている本自身は一覧から外す。SiblingFinderが位置を突き合わせるときと同じく、
            // URL同士ではなく正規化したパスで比べる(あちらのidentityPath(of:)のコメント参照)。
            let currentPath = PlaceKey(currentURL)
            self.setSiblingBooks(all.filter { PlaceKey($0) != currentPath })
        }
    }

    /// 今表示している画像と同じフォルダにある画像を、すべてまとめて1冊のフォルダの本として
    /// 開き直す(ユーザー要望)。
    ///
    /// ■ なぜこの操作があるのか
    /// 画像を直接開いた本は「その場限りの本」で、読書位置もレイアウトも記録されない
    /// (MangaBook.BookOrigin.imageFiles参照)。この操作は、そこから**普通のフォルダの本**
    /// (idが実在パスで、読書位置もブックマークも使える)へ移るための唯一の導線。
    /// 逆に言えば、画像のドロップ側を単純なまま(=同じフォルダへ勝手に展開しない)に保てるのは、
    /// この明示的な逃げ道があるからでもある。
    ///
    /// ■ 起点は「本のsourceURL」ではなく「今表示しているページ」
    /// 複数枚の画像は複数のフォルダにまたがっていることがあり、本のsourceURLはその先頭1枚でしか
    /// ない。今見ているページのフォルダを開くほうが、ユーザーの意図に一致する。
    ///
    /// ■ アクセス権
    /// サンドボックスでは、画像を直接渡されてもその1枚ぶんの権限しか無く、親フォルダの列挙は
    /// できない。権限が無いまま開くとBookLoader.loadFolderが1枚も見つけられずnoPages
    /// (=「対応する画像が見つかりません」)になり、原因が分からないエラーになってしまうため、
    /// **開く前に**許可を確認し、無ければパネルを出す。キャンセルされたら何もしない。
    func openAllImagesInCurrentFolder() {
        guard let pageURL = currentPageFileURL else { return }
        let folderURL = pageURL.deletingLastPathComponent()
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let accessMessage = locale.text("Grant access to this folder.")
        let bookID = currentBook?.id
        // 許可のパネル(シート)を待つ間に別の本を頼んだら、開かない(開く意図。2026-10-04 のレビューの R6-1)。
        let intent = opening.beginOpenIntent()
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await ensureAccess(toFolder: folderURL, message: accessMessage) else { return }
            // パネルはシートなので、その間にメニューバーから別の本へ移っていれば何もしない(置き換える先が違う)。
            guard currentBook?.id == bookID, opening.isStillWanted(intent) else { return }
            // フォルダの本のidはフォルダのパスそのもの(BookLoader.loadFolder)なので、
            // 開く前に着地先(pendingInitialPage)の宛先を確定できる。要求に載せ、読み込みを始めるところで積む
            // (BookOpenRequest.initialPagePath。2026-10-24 まではここで直接積んでいた)。
            // 今見ているページへ着地させるpendingInitialPageはこのAppStateに積むので、
            // 別のウインドウへ譲ると着地先を失う(open(request:reusesExistingWindow:)のコメント参照)。
            opening.open(request: BookOpenRequest(folderURL, initialPagePath: pageURL.path), reusesExistingWindow: false, intent: intent)
        }
    }

    /// 今表示しているページの実ファイルURL(そのページがフォルダ内の独立した画像の場合のみ)。
    private var currentPageFileURL: URL? {
        guard currentBookPages.indices.contains(currentPageIndex) else { return nil }
        guard case .file(let url) = currentBookPages[currentPageIndex].source else { return nil }
        return url
    }

    /// 指定フォルダを列挙できる状態を確保する。既に許可済み(またはその祖先が許可済み)なら
    /// パネルを出さずにtrueを返す。
    ///
    /// 許可は環境設定の「アクセス権」タブと同じ仕組み(FolderAccessStore)へ追加するので、
    /// ここで許可したフォルダも一箇所で確認・取り消しができる。セキュリティスコープ付き
    /// ブックマークとして保存されるため次回起動以降も有効。
    /// アクセスの開閉はFolderAccessStoreが一手に管理するため、**自前でstartAccessing…しないこと**
    /// (以前それをやって対になるstopが漏れていた。FolderAccessStore.accessedURLsByPathのコメント参照)。
    ///
    /// - Parameter message: パネルに出す説明文。呼び出し元によって目的が違うため受け取る。
    /// - Returns: 許可が得られたらtrue。ユーザーがパネルをキャンセルしたらfalse。
    ///
    /// パネルはこのウインドウのシート(2026-09-27。WindowSheet)なので async。
    private func ensureAccess(toFolder folderURL: URL, message: String) async -> Bool {
        await folderAccess?.requestAccess(
            toFolder: folderURL, message: message, locale: preferences?.effectiveLocale ?? .autoupdatingCurrent, window: hostWindow,
            in: opening
        ) ?? false
    }

    /// 「同じフォルダのファイルを開く」が常に空になってしまう場合の対処。
    ///
    /// サンドボックス環境では、パネルでファイル単体(zip/cbz等)を直接選んで開いた場合、
    /// そのファイル自体にしかアクセス許可がなく、同じ階層にある他のファイルを一覧しようとしても
    /// 権限がないため常に0件になってしまう(フォルダを開いた場合は配下ごと許可されるため
    /// 問題にならない)。この操作は、現在の本の親フォルダを選ぶフォルダ選択パネルを表示し、
    /// ユーザーに明示的にフォルダへのアクセスを許可してもらうことで、以後
    /// 「同じフォルダのファイルを開く」が正しく機能するようにする。
    /// (許可はセキュリティスコープ付きブックマークとして保存されるため、次回以降も有効)
    func grantAccessToCurrentFolder() {
        guard let currentURL = currentBook?.sourceURL else { return }
        // StackNest の参照ファイルの本の親フォルダは StackNest の Application Support の中(本の部屋)。許可を求めない
        // (2026-10-18 のレビュー: 許可すると、その中の参照ファイルをファイルブラウザから改名・ゴミ箱へ移せるようになった)。
        // メニューは同じ条件で淡色(MenuCheckmarkState.shownBook.hasBrowsableLocation。MangaBook.hasBrowsableLocation)。
        guard !lacksBrowsableLocation() else { return noteNoBrowsableLocation() }
        let parent = currentURL.deletingLastPathComponent()

        // 既に許可済みならensureAccessがパネルを出さずにtrueを返す。通常その状態なら
        // 「同じフォルダのファイルを開く」に一覧が出ておりこのメソッド自体が呼ばれないはずだが、
        // 念のため一覧を取り直しておく(保険)。
        let locale = preferences?.effectiveLocale ?? .autoupdatingCurrent
        let accessMessage = locale.text("Grant access to this folder.")
        Task { @MainActor [weak self] in
            guard let self, await ensureAccess(toFolder: parent, message: accessMessage) else { return }
            reloadSiblingBooks()
        }
    }

    /// 現在の本(ファイルまたはフォルダ)をFinderで開く(ユーザー要望)。ファイルメニュー・
    /// コンテキストメニューの両方から呼ばれる共通の実装。
    ///
    /// フォルダの本は、中身(画像ファイル一覧)を確認できるようフォルダ自体をFinderで開く。
    /// 一方アーカイブ・PDF・EPUBなどファイルの本は、Finderで「開く」と既定のアプリ
    /// (このアプリ自身やアーカイブユーティリティ等)が起動されてしまい、Finderでその場所を
    /// 確認したいという目的には合わない。そのため、ファイルの場合は親フォルダをFinderで開いた
    /// うえでそのファイル自体を選択状態にする(NSWorkspace.activateFileViewerSelectingの
    /// 標準的な「Finderで表示」の挙動。Xcode・Preview等、他の多くのMacアプリの「Finderで表示」
    /// メニュー項目と同じ動作)。
    /// ビューアのトーストに出す知らせ(2026-09-23。サイドパネル・メニューバーから「コレクションに登録」「スマートライブラリの対象に
    /// 追加」をしたときの結果。ViewerView が見て出す)。
    @Published private(set) var viewerNotice: ViewerNotice?

    func postViewerNotice(_ message: String) {
        viewerNotice = ViewerNotice(message: message)
    }

    /// `url` の本(nil なら画面に出ている本)に、qooViewer から辿れる置き場所が無いか(MangaBook.hasBrowsableLocation ―― StackNest
    /// の本)。読み込みの受け渡しの間は `currentBook` と画面の本(`menu.shownBook`)が違うことがあるので、`url` がどちらかの本ならその本で
    /// 決める。
    func lacksBrowsableLocation(_ url: URL? = nil) -> Bool {
        if let book = currentBook, url == nil || book.sourceURL == url, !book.hasBrowsableLocation { return true }
        return !menu.shownBook.hasBrowsableLocation && (url == nil || menu.shownBook.sourceURL == url)
    }

    /// 置き場所の無い本なので断ったことを知らせる(キー・境界の動作・開いたままの古いメニューのように、淡色を通らずに届いた入口)。
    /// 文の名前は断った本を渡したアプリ(`lacksBrowsableLocation` と同じく `currentBook` か画面の本。置き場所を持たないのは渡された
    /// 本だけなので、名前を持つ方が断った本)。
    func noteNoBrowsableLocation() {
        let app = currentBook?.handedOverBy ?? menu.shownBook.handedOverBy ?? ""
        postViewerNotice(Self.noBrowsableLocationNotice(from: app, locale: preferences?.effectiveLocale ?? AppLanguage.currentLocale))
    }

    /// その文(`app` は本を渡したアプリの名前 ―― `MangaBook.handedOverBy`)。サイドパネルのフォルダブラウザが一覧の代わりに出す文と
    /// 同じ(SidePanelView.folderSection)。
    nonisolated static func noBrowsableLocationNotice(from app: String, locale: Locale) -> String {
        locale.text("A book from %@ has no folder that qooViewer can open.", app)
    }

    /// 開いている本を「コレクションに登録」できるか(メニューバー・ビューアの右クリック)。ライブラリ機能が ON で、記録を残す
    /// ウインドウで、その場限りの本(画像を直接開いた本)でないとき。
    var canAddCurrentBookToCollection: Bool {
        guard let book = currentBook else { return false }
        // 開き直せない本(渡された本 ―― コレクションから開けない。MangaBook.canBeReopened)は登録しない。
        return (preferences?.libraryFeatureEnabled ?? false) && book.canBeReopened && recording(forBookID: book.id) == .kept
    }

    /// 開いている本をコレクションへ登録し、結果をビューアのトーストに出す(2026-09-23、利用者の指示)。
    @discardableResult
    func addCurrentBook(toCollection collectionID: UUID, using adding: CollectionAddingContext) -> Task<Void, Never>? {
        guard canAddCurrentBookToCollection, let url = currentBook?.sourceURL else { return nil }
        // シークレットフォルダかどうかは、淡色の判定(上の canAddCurrentBookToCollection)で決めた値を渡す(2026-10-04 の監査 X-8・
        // 決定 10 の (a) ―― 淡色と登録の判定を食い違わせない)。2026-12-16(要求 Q38・決定 A)から淡色も書く瞬間の一覧で決めるので、
        // 開いた後にそのフォルダをシークレットフォルダへ足すと、その時から淡色になる。
        return adding.add([url], to: collectionID, in: opening, decidedNotSecret: [url.path]) { [weak self] message in
            self?.postViewerNotice(message)
        }
    }

    /// - Parameter shownURL: 相手にする本の場所。メニューバーは画面に出ている本(`menu.shownBook.sourceURL`)を渡す(レビュー R5-3)。
    ///   nil なら `currentBook`。
    func revealCurrentBookInFinder(_ shownURL: URL? = nil) {
        locateCurrentBook(shownURL) { FinderReveal.reveal($0, isDirectory: $1) }
    }

    /// 開いている本の今の場所を探して示す(Finder・ファイルブラウザ)。場所を読めない本は、開いたときのパスで示す。
    func locateCurrentBook(_ shownURL: URL?, reveal: @escaping @MainActor (URL, _ isDirectory: Bool?) -> Void) {
        guard let url = shownURL ?? currentBook?.sourceURL, let records else { return }
        // 置き場所の無い本(StackNest の本)は示さない(MangaBook.hasBrowsableLocation。項目は淡色)。
        guard !lacksBrowsableLocation(url) else { return noteNoBrowsableLocation() }
        // 開いている本の種別は、開いたときにメインの外で求めてある(`MangaBook.sourceFacts`)。それ以外は FinderReveal が FileSystem の上で
        // 確かめる(2026-10-11 の規約監査 ―― 以前はここでメインで stat していた)。
        let isDirectory = currentBook.flatMap { $0.sourceURL == url ? $0.sourceFacts?.isDirectory : nil }
        BookOpening.locate([(url.path, url.lastPathComponent)], records: ItemRecords(records: records), for: self, missing: { [weak self] _, failure in
            guard failure != .unreadable else { return reveal(url, isDirectory) }
            self?.postViewerNotice(failure.toast(
                name: url.lastPathComponent, locale: self?.preferences?.effectiveLocale ?? AppLanguage.currentLocale))
        }, perform: { reveal($0[0], isDirectory) })
    }
}

/// qooViewerは「新しいウインドウで開く」「新しいタブで開く」により複数ウインドウ/タブを開けるため、
/// ウインドウごとに独立したAppStateを持つ(ContentViewが自身の@StateObjectとして生成する)。
/// 一方でメニューバーはアプリ全体で1つしかないため、「Open…」や「Viewer」メニューの各操作は、
/// 常に「今アクティブな(キーウインドウの)AppState」を参照する必要がある。
/// ContentViewが`.focusedSceneValue(\.qooViewerAppStateReference, appState.focusReference)`で自分自身のAppStateを
/// 公開し、QooViewerAppの`.commands`側は`@FocusedValue(\.qooViewerAppStateReference)`でそれを読み取る。
///
/// **渡すのは AppState そのものではなく、AppState を弱く持つ箱**(`FocusedAppStateReference`。2026-10-25 のリークの点検、実測)。
/// メニューバーはアプリで 1 つで、その項目の閉包は App の構造体(= フォーカスの値)ごと捕まえる。AppState を直に渡していた間は、
/// フォーカスを持っていたウインドウを閉じた後、次にフォーカスが動いてメニューが組み直されるまで、メニューの閉包と SwiftUI の
/// focusedValues の保存領域が閉じたウインドウの AppState を掴んでいた(後ろのタブを閉じたときに `leaks --traceTree` で確認。
/// docs/13 の「AppState が 1 つ残る」の持ち主)。箱はウインドウごとに 1 つ(AppState が持つ)なので、フォーカスの移り変わりは
/// 今までどおり箱が替わることで伝わる。
extension FocusedValues {
    @Entry var qooViewerAppStateReference: FocusedAppStateReference?
}

/// フォーカス中のウインドウの AppState を、メニューバーへ**弱く**渡す箱(上の FocusedValues のコメント)。
@MainActor
final class FocusedAppStateReference {
    private(set) weak var appState: AppState?

    init(_ appState: AppState) {
        self.appState = appState
    }
}

/// メニューバーのチェックマーク表示(「ツールバーを隠す」「見開き」「右から左へ」など)専用に、
/// 現在値だけをまとめた値型(Equatableな構造体)。
///
/// 当初はAppState(クラス、つまり参照型)をqooViewerAppState(今の qooViewerAppStateReference の前身)として公開し、そこから
/// `focusedAppState?.hideToolbar`のように読み取ってToggleのisOnに使っていたが、実機で
/// 確認したところチェックマークが一切更新されない不具合が起きた。考えられる原因は、
/// SwiftUIの@FocusedValueは「値そのもの」が変わったかどうかで再描画の要否を判断しており、
/// クラス参照は中のプロパティ(hideToolbarなど)が変化しても参照自体(オブジェクトの
/// アイデンティティ)は変わらないため、変化が検知されずメニュー項目の見た目(チェックマーク)が
/// 更新されないというもの。
/// (一方でhasBookによる項目の有効/無効切り替えは、ファイルを開くパネルを閉じる操作自体が
/// ウインドウのフォーカス移動を伴うため、たまたまそのタイミングで再同期がかかり、問題が
/// 表面化していなかったと考えられる。メニューのトグル操作自体はウインドウのフォーカスを
/// 一切動かさないため、この問題がそのまま表に出ていた)
///
/// この構造体のように値型(Equatable)として公開すれば、値そのものが変わるたびに
/// SwiftUIが正しく変化を検知できるはずなので、チェックマークに関わる値はすべてここに
/// まとめて値型として公開する。書き込み(実際にトグルする操作)は、これまでどおり
/// qooViewerAppStateReference(AppState を弱く持つ箱)の先のクロージャ/プロパティ経由で行う。
struct MenuCheckmarkState: Equatable {
    /// フォーカス中のウインドウがシークレットウインドウかどうか(AppState.isPrivateWindow)。
    /// メニューバー側で、書き込みを伴う項目(ブックマーク/レイアウト/メタデータの
    /// 編集)のグレーアウトと、「最近開いたファイル」を空にする判定に使う。
    var isPrivateWindow = false
    var hideToolbar = false
    var hideProgressBar = false
    var hideSidePanel = false
    /// **ビューアに出ている本**(`ViewerHandoff.shown`)の値。
    ///
    /// `currentBook` ではなく出ている本で作る(2026-10-04 の監査 M-6)。本を替えるときは新しい本の最初の見開きが揃うまで(最長
    /// 300ms)前の中身を出しておく(ViewerHandoff)が、ビューアの登録(`performViewerAction` など)も前の本のまま残る。以前は
    /// メニューの淡色だけが `currentBook`(新しい本)から作られ、シークレットフォルダの本 → ノーマルの本の間に押せた「ブックマークに
    /// 追加」を前の本のビューアが黙って断る・ホーム → 本の間に表示メニューがビューアの項目に替わって ⌘1〜⌘4 が何もしない、が起きた。
    /// ウインドウの題は `currentBook` に従う(secret-folder-plan.md の決定。外観とは 300ms ずれてよいとした)ので、ここには入れない。
    var shownBook = MenuShownBook()
    var viewer = ViewerMenuState()
    /// 表示中の見開き(起点のページと相方のページ)のどちらかにブックマークがあるか。編集メニューの「このページをブックマークに
    /// 追加/から削除」の文言はこちら ―― 押したときの動き(`ViewerView.toggleCurrentPageBookmark`)とツールバー・右クリックは
    /// 相方も数える(利用者の要望)。以前はメニューの写しだけ起点のページしか見ず、相方だけにブックマークがあると「追加」と
    /// 出したまま相方のブックマークを消した(2026-10-04 の監査 V-3)。
    ///
    /// ページ番号とブックマークの一覧から都度計算しないのは、ページ番号(AppState.updateCurrentPageIndex)を保留しないため ――
    /// スライドショーのページ送りで、メニューを開いている最中に文言が変わる。サイドパネルの「+」の淡色は別の判定
    /// (`SpreadBookmarkTargetBehavior.canAddBookmark`。押したときと同じ式。R5-1)。
    var isCurrentSpreadBookmarked = false
    /// 「同じフォルダのファイルを開く」「ブックマーク一覧」の中身(AppState.siblingBooks / currentBookmarks)が変わった印(監査 M-1)。
    /// メニューは中身をフォーカス中の AppState から読むが、それだけでは作り直されないので、この値の変化を契機にする。
    var siblingBooksRevision = 0
    var currentBookmarksRevision = 0
    var fileBrowser = FileBrowserMenuSnapshot()
    /// ホーム画面の値(「ホーム」メニュー・表示メニュー。2026-09-15。HomeMenuStateの型コメント)。
    var home = HomeMenuState()
}

/// メニューバーが読む値のうち、ビューアが一度に書くもの(`ViewerView.syncMenuCheckmarkState`)。本を閉じると既定値へ戻す。
///
/// 値は非同期に変わり(見開きのデコード完了・スライドショーのページ送り)、`hasPartnerPageDisplayed` と
/// `has(Current|Partner)PageLayoutOverride` はメニューの**項目数**も左右する(AppState.updateMenu のコメント)。
struct ViewerMenuState: Equatable {
    var isSlideshowActive = false
    var isLoupeActive = false
    /// ピンチ拡大中か(表示メニューの「縮小」「拡大を解除」の淡色)。
    var isPinchZoomed = false
    /// ピンチ拡大が上限(環境設定の最大倍率)に達しているか(表示メニューの「拡大」の淡色。2026-10-04 の監査 V-19 ―― 以前は上限でも
    /// 押せて、押しても何も変わらなかった)。
    var isPinchZoomedToMax = false
    var isSpreadMode = false
    /// 右から左(マンガの標準的な読み方向)か。「移動」メニューの各項目(次へ移動/前へ移動など)が、左右どちらの操作に対応するかも
    /// この値を見て決める。
    var isRightToLeft = false
    var scalingMode: ScalingMode = .fitToScreen
    /// 古いスキャン本を白黒補正して表示する機能(ユーザー要望、本単位で記憶)がONかどうか。
    /// 2026-12-20 までは、AppState の項目ごとの写しから詰め替えるときに渡し忘れていて、チェックマークが一度も付かなかった。
    var isContrastCorrectionEnabled = false
    /// 明示的なページ単位のレイアウト指定を持つ見開きを表示中、「1ページだけ送る/戻す」をグレーアウトする
    /// (ViewerViewModel.isPageShiftLocked)。
    var isPageShiftLocked = false
    /// 見開き表示中に、実際に2ページとも表示されているかどうか(横長画像の自動単ページ化等で実際には1枚しか表示されていない場合は
    /// false)。レイアウトのグループの項目構成(現在のページのみか、左右2ページ分か)の切り替えに使う。
    var hasPartnerPageDisplayed = false
    /// 現在のページ・相方のページに、レイアウト上書き(PageLayoutOverride)があるか(「レイアウト情報を削除する」項目の表示/非表示)。
    var hasCurrentPageLayoutOverride = false
    var hasPartnerPageLayoutOverride = false
    /// 現在のページ・相方のページに、アプリが記録した画像の向き(PageRotationOverride)があるか(「元の向きに戻す」の淡色。2026-11-23)。
    var hasCurrentPageRotationOverride = false
    var hasPartnerPageRotationOverride = false
    /// いま画像を回せるか(中身の差し替えを確かめている間は回さない。ViewerViewModel.canRotatePages)。
    var canRotatePages = false
}

/// ビューアに出ている本のうち、メニューバーが読む値(MenuCheckmarkState.shownBook)。
struct MenuShownBook: Equatable {
    /// メニューの「本を開いているか」はこれで見る(監査 M-6 ―― 以前メニューは `focusedAppState?.currentBook` を参照で読み、受け渡し中は
    /// 新しい本、画面と操作の相手は前の本、とずれた)。
    var hasBook = false
    /// 「その場限りの本」(MangaBook.isTransient)か。Fileメニューの「このフォルダの画像をすべて開く」の有効/無効に使う
    /// (その本が画像を直接開いた本のときだけ意味のある操作のため)。
    /// **「最近開いたファイル」を空にする判定には使わない** — その場限りの本を開いていても
    /// 履歴そのものは通常どおり見せる(AppState.isPrivateWindowのコメント参照)。
    var isTransient = false
    /// 保存データに何も残さない本か(`MangaBook.leavesNoRecord` ―― その場限りの本と、一時フォルダに書き出した入れ子の書庫など)。
    /// 書き込みを伴う項目のグレーアウトはこちらと`isPrivateWindow`をORする。
    /// 2026-09-23 の監査まではグレーアウトも`isTransient`で見ていて、一時フォルダの本では項目が押せるのに
    /// 何も起きなかった(実際に断るのは`ViewerViewModel.skipsPersistence` = `leavesNoRecord`)。
    var leavesNoRecord = false
    /// 本の場所。メニューバーの「Finder で表示」「ファイルブラウザで表示」の相手(2026-10-04 のレビュー R5-3 ―― 淡色をこの写しで
    /// 決めるのに、押したときは `currentBook` を見ていたので、受け渡しの間は画面に出ていない新しい本を示した)。
    var sourceURL: URL?
    /// 置き場所(親フォルダ)を持つ本か(MangaBook.hasBrowsableLocation)。持たない本(StackNest から渡された本)では前の本・次の本・
    /// 同じフォルダのファイルを開く・Finder / ファイルブラウザで表示・フォルダへのアクセスの許可を淡色にする。本が無ければ true(淡色は
    /// `hasBook` が決める)。
    var hasBrowsableLocation = true
    /// 本を渡したアプリの名前(`MangaBook.handedOverBy`。置き場所の無い本を断る知らせの文 ―― `AppState.noteNoBrowsableLocation`)。
    var handedOverBy: String?

    init() {}

    init(_ book: MangaBook?) {
        hasBook = book != nil
        isTransient = book?.isTransient == true
        // 書き込みを伴う項目の淡色は、書く瞬間のシークレットフォルダの一覧も見る(要求 Q38・決定 A。ContentView がシークレット
        // フォルダの一覧を購読しているので、一覧が変わると作り直される)。
        leavesNoRecord = book.map { Recording.of(bookID: $0.id, leavesNoRecord: $0.leavesNoRecord) == .discarded } ?? false
        sourceURL = book?.sourceURL
        hasBrowsableLocation = book?.hasBrowsableLocation ?? true
        handedOverBy = book?.handedOverBy
    }
}

/// ファイルブラウザがメニューバーへ出す値のひとまとまり(MenuCheckmarkState.fileBrowser)。
struct FileBrowserMenuSnapshot: Equatable {
    /// 「取り消す」「やり直す」の対象の名前(改善要望7 段階4)。ファイルブラウザが画面に出ていない・積まれていないなら nil
    /// (編集メニューの項目を淡色にする)。
    var undoTitle: String?
    var redoTitle: String?
    /// 取り消し・やり直しの一番上の操作の新しさ(`UndoRecency`。編集メニューが削除の取り消しと並べるときに比べる。監査 M-2)。
    var undoRecency: Int?
    var redoRecency: Int?
    /// ファイルメニューの「新規フォルダ」(⇧⌘N)を使えるか(ファイルブラウザがフォルダを表示中)。
    var canCreateFolder = false
    /// ファイルブラウザが出ているなら、その戻る/進む/上へ の可否。**nil でない間、「移動」メニューの中身が
    /// Finder の「移動」メニューと同じ項目に入れ替わる**(FileBrowserGoMenuItems)。
    var navigation: FileBrowserMenuNavigation?
    /// 選んでいる項目について、ファイル・編集メニューの項目を押せるか(2026-09-15)。
    /// ファイルブラウザが出ていなければ nil(項目はすべて淡色)。
    var selection: FileBrowserMenuSelection?
}

/// メニューバーのLayoutメニュー(8.2節)で、見開き表示中に左右どちらのページを対象にする
/// 操作かを表す。単一ページ表示中は常に.currentのみを使う。
enum LayoutMenuTarget {
    case current
    case partner
}

/// 表示メニューの「拡大」「縮小」「拡大を解除」(AppState.performViewerZoom)。
enum ViewerZoomStep {
    case zoomIn
    case zoomOut
    case reset
}

extension FocusedValues {
    @Entry var qooViewerMenuCheckmarkState: MenuCheckmarkState?
}

/// 表示中のビューアへの、メニューバー・サイドパネル・編集ウインドウからの操作の橋渡し。ViewerViewが現れたときに 1 つにまとめて
/// 登録し(`AppState.viewer`)、消えるときに外す。nil の項目は、DBへ書かない本(シークレットウインドウ・その場限りの本)では使えない操作。
struct ViewerBridge {
    /// 現在表示中のビューワー(ViewerView)へ、メニューバーからの操作を橋渡しするためのクロージャ。
    /// ViewerViewが表示されている間だけ自分自身を登録し、閉じるときにnilへ戻す。
    /// (見開き切替・ブックマーク・スライドショーなど、ツールバーにある操作をメニューバーからも
    /// 呼べるようにするためのもの。フルスクリーン時などメニューバー経由で操作したい場合に使う)
    var performViewerAction: (ViewerAction) -> Void
    /// 表示メニューの「拡大」「縮小」「拡大を解除」(⌘+ / ⌘- / ⌘0。2026-09-27、監査 31)を、表示中のビューアのピンチ拡大へ
    /// 橋渡しする。performViewerActionと同じ、ViewerViewが表示されている間だけ登録する仕組み。ViewerAction に足さないのは、
    /// あちらはキー・マウスの割り当て画面に並ぶ一覧でもあり、メニューのキーと同じ操作を割り当て先に増やす理由が無いため。
    var performViewerZoom: (ViewerZoomStep) -> Void
    /// メニューバーの「ブックマーク」メニューの一覧から、特定のブックマークへジャンプするための
    /// 橋渡し。ViewerViewが表示されている間だけ自分自身を登録し、閉じるときにnilへ戻す。
    var jumpToBookmark: (BookmarkRow) -> Void
    /// サイドパネルのリソースモニタが、このウインドウで開いている本のメモリキャッシュと
    /// 先読みの状態(ResourceMonitorSnapshot)を1秒ごとに取りに来るための橋渡し。
    /// performViewerActionと同じ、ViewerViewが表示されている間だけ登録する仕組み。
    /// 本を開いていなければnilで、モニタはその節を出さない(戻り値のnilは、橋渡しの
    /// 先のViewerViewModelが既に解放されていた場合)。
    var fetchResourceSnapshot: () async -> ResourceMonitorSnapshot?
    /// 「ブックマーク・レイアウトの編集」ウインドウ(4節)の右ペインで、ブックマークが付いて
    /// いないページのサムネイルをダブルクリックした場合に、そのページ番号へ直接ジャンプする
    /// ための橋渡し。jumpToBookmarkと同じ仕組み(ViewerViewが表示されている間だけ自分自身を
    /// 登録し、閉じるときにnilへ戻す)だが、対象がBookmarkではなくページ番号(0始まり、
    /// ViewerViewModel.currentIndexと同じ空間)である点が異なる。
    var jumpToPageIndex: (Int) -> Void
    /// サイドパネル(ブックマークモード)の「+」ボタンから、今読んでいるページをこの本のブックマークとして
    /// 追加するための橋渡し。ツールバー・メニュー・キーと同じ追加(見開きでは SpreadBookmarkTargetBehavior に従う。
    /// 2026-10-04 の監査 V-16)。以前は「ブックマークの編集」ウインドウの空の画面の「Add This Page」ボタンも
    /// 使っていた(BE-9 で外した)。
    /// jumpToBookmarkと同じく、ViewerViewが表示されている間だけ自分自身を登録し、
    /// 閉じるときにnilへ戻す。
    ///
    /// 以前はここに削除・リネーム用の同様のクロージャ(removeBookmarkAction/
    /// renameBookmarkAction)もあったが、ブックマークの編集がすべての本を横断する構成になり、
    /// 「今開いている本かどうかに関わらず削除・リネームできる」必要が生じたため、
    /// BookmarkStore.delete(_:)/rename(_:to:)がSwiftDataを直接操作する形に変更し、
    /// これらは廃止した(削除・リネームされた内容は、Notification.Name.bookmarksDidChange経由で
    /// このAppStateが指すViewerViewModelにも反映される。詳細はBookmark.swift参照)。
    var addBookmarkAction: (() -> Void)?
    /// **指定したページ**のブックマークを追加/削除する(ユーザー要望。ページ一覧パネル・
    /// サイドパネルのページモード/本の中身ブラウザの、サムネイル右クリックから呼ぶ)。
    ///
    /// 上のaddBookmarkActionが「今表示しているページ」を対象にするのに対し、こちらは
    /// 右クリックしたセル/行のページが対象。実装(トーストの表示、見開きの相方ページには
    /// 触れないこと)はViewerView.toggleBookmark(atIndex:)が持つ。
    ///
    /// addBookmarkActionと同じく、シークレットウインドウとその場限りの本ではnilのままにする
    /// (UI側でもグレーアウトするが、経路が増えても漏れないよう二重に止める)。
    var toggleBookmarkAtIndex: ((Int) -> Void)?
    /// メニューバーの「表示モード切替」サブメニューから、特定のモードへ直接切り替えるための
    /// 橋渡し。ViewerViewが表示されている間だけ自分自身を登録し、閉じるときにnilへ戻す。
    var setScalingMode: (ScalingMode) -> Void
    /// メニューバー「Edit」のレイアウトのグループ(設計コンセプト8.2節)、および将来同じ経路を
    /// 使うコンテキストメニューから、現在表示中のビューワーへレイアウト操作を橋渡しするための
    /// クロージャ群。performViewerActionと同じ、ViewerViewが表示されている間だけ自分自身を
    /// 登録し、閉じるときにnilへ戻す仕組み。
    ///
    /// レイアウトの状態変更(単一/見開き右/見開き左/除外に設定する)は、値を書き込むだけでなく
    /// 3.3節の伝播範囲選択ダイアログを表示する必要があり、そのダイアログの@Stateはビュー階層
    /// (ViewerView)側にしか置けない。そのため、performViewerActionのように直接ViewModelの
    /// メソッドを呼ぶのではなく、いったんViewerView自身が登録したこのクロージャを経由して
    /// 「対象ページ・新しい状態」を伝え、ViewerView側でダイアログ表示までを行う。
    var performLayoutStateChange: ((LayoutMenuTarget, PageLayoutState) -> Void)?
    /// レイアウト情報を削除する(3.2節「レイアウト情報を削除する」)。伝播範囲ダイアログは
    /// 挟まないため、直接ViewModelへ反映してよい。
    var performLayoutClear: ((LayoutMenuTarget) -> Void)?
    /// 現在の表示を基準に自動でレイアウトする(3.1節)。
    var performAutoLayout: (() -> Void)?
    /// 「画像を回転」(メニューバー。2026-11-23)。記録を残さない本でもメモリの上で回せるので、レイアウトと違って
    /// シークレットウインドウでも外さない(ViewerViewModel.rotatePage)。
    var performPageRotation: (LayoutMenuTarget, PageRotationCommand) -> Void
    /// 画像のエクスポート機能(要望)。メニューバーの「画像のエクスポート」サブメニューから、
    /// 実際の画像取得・保存先パネル表示・書き込みを行うViewerView側の処理を橋渡しするための
    /// クロージャ。performViewerActionと同じ、ViewerViewが表示されている間だけ自分自身を登録し、
    /// 閉じるときにnilへ戻す仕組み(ImageExportKindのコメント参照)。
    var performImageExport: (ImageExportKind) -> Void
    /// ページ番号を直接指定して1ページ分を書き出す橋渡し(ユーザー要望: サイドパネルや
    /// ページ一覧の右クリックからも「画像をエクスポート」を使えるようにしたい)。
    ///
    /// `performImageExport`との違いは、対象の決め方だけである。あちらはメニューバーから
    /// 呼ばれるためクリック位置の情報が無く、「今のページ/見開きの左/右」という
    /// 相対的な指定(ImageExportKind)しかできない。こちらは右クリックされた行そのものが
    /// 対象なので、ページ番号で一意に指定できる。実際の処理(保存先パネル・書き込み)は
    /// どちらも同じViewerView.exportImageへ行き着く。
    ///
    /// サイドパネルはViewerViewの外(ContentView)にあってViewerViewModelを直接参照
    /// できないため、loadPageThumbnail等と同じくこの橋渡しが必要になる。
    var exportPageImage: (Int) -> Void
}
