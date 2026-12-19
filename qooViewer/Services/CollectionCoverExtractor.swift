import AppKit
import Foundation
import Combine
import CoreGraphics

/// コレクションに登録された本のカバー画像を、1冊ずつ順に抽出してディスクへ保存する司会役
/// (改善要望5)。アプリ全体で1つ(AppStoresが持つ)= ウインドウをまたいで1本の待ち行列。
///
/// ■ なぜ同時1件なのか
/// 抽出は「本を丸ごと開いて先頭ページを復号する」処理で、書庫なら展開、フォルダなら再帰走査を
/// 伴う。棚を1つドロップすると数十冊が一度に登録されるため、並列に走らせるとメモリも
/// ディスクI/Oも一気に食い、ビューアでページをめくる操作の邪魔になる。順番どおり1冊ずつ
/// 進めれば、画面の上から順にカバーが埋まっていく見え方にもなる。
///
/// ■ 何の絵を作るのか
/// **コレクション表紙**(棚・コレクションの表示に使う絵)であって、EPUB/CBZ/PDFへ書き出す
/// カバー画像ではない。2つは2026-09-11に分けた(BookLayoutSettingsの型コメント参照)ので、
/// この司会役が見るのは`shelfCover*`の列だけ ―― 書き出し用のカバー画像を変えても、ここは
/// 何もしない。
///
/// ■ 抽出をやり直す契機
/// - コレクション表紙の上書き(ページ指定・画像指定)が変わったとき
///   → `.layoutDataDidChange`(bookID付き)で届く。自分が最後に使った値と**比べて**違うときだけ
///     やり直す(ViewerViewModel.reloadLayoutDataと同じ方式)。
///
/// - 撤去した環境設定「並び順をFinderに揃える」をOFFで使っていた人の、**実効1ページ目が変わる本**
///   → 起動時に一度だけ。表紙を指定していない本だけが対象で、**表紙を出したまま**裏で作り直す
///     (refreshCoversForRetiredOrderSettingIfNeeded)。設定があった間は切り替えのたびに同じ判定を
///     していた(ユーザー要望 2026-09-13)。
///
/// それ以外 ―― **カバーの見せ方(比・切り出す位置・読み方向)では作り直さない。**
/// カバーは切らずに保存し、枠へ合わせるのは表示のたびに行うようになった
/// (CoverImageResolver.cropped(_:to:anchor:)のコメント参照)ので、抽出が気にするのは
/// 「どの画像か」だけになった。
///
/// ■ 実体が見つからない本は`.failed`にしない(監査で指摘 2026-09-09)
/// 外付け/ネットワークボリュームが未接続のときに待ち行列が回ると、そのボリューム上の本が全冊
/// `.failed`(灰色)になり、再接続しても二度と抽出されなかった。`.failed`は「本が壊れている」
/// ときだけにして、実体が見つからない本は`.pending`のまま置く。表示側は存在確認の結果
/// (CollectionStore.cachedFileExists)で淡く描くので、灰色と見分けがつく。
/// 見つからない本を待ち行列へ入れ続けないよう、refill()は存在確認で「無い」と分かっている本を
/// 飛ばし、実体確認の結果(`locationByItemID`)が変わったとき ―― 再接続・アプリのアクティブ化
/// ―― にもう一度refill()する。
@MainActor
final class CollectionCoverExtractor: ObservableObject {
    /// いま抽出中のitem(表示側がスピナーを出すために見る)。同時1件なので高々1つ。
    @Published private(set) var inFlightItemIDs: Set<UUID> = []
    /// 待ち行列から取り出して、ブックマークを解決している最中の item(`extract(itemID:)`。2026-09-25)。解決は FileSystem の上で待つ
    /// ので、その間は待ち行列にも`inFlightItemIDs`にも居ない。ここに無いと、その間に届いた組み直し(存在確認の結果・コレクションの
    /// 変更の知らせ)が同じ本をもう一度積み、終わった直後にもう 1 回抽出していた。publish しない(一覧の「抽出中」の印は
    /// 解決が済んでから立てる ―― 見つからない本で印が点滅しないように)。`cancelAll()` で空にする。
    private var resolvingItemIDs: Set<UUID> = []

    /// 本を解決しにいった回数(**テストのための口**)。実体が見つからない本を積まなくなった
    /// こと・切り出し位置の変更で抽出し直さないことを、状態ではなく回数で確かめるために持つ。
    private(set) var extractionAttemptCount = 0

    private let collectionStore: CollectionStore
    private let coverStore: CollectionCoverStore
    private let layoutStore: LayoutStore
    /// 抽出のために読み込んだ本のページ一覧を、ディスクキャッシュへ書き戻すか
    /// (**テストのための口**。LibraryImportExportService.cachesPageListと同じ理由)。
    private let cachesPageList: Bool
    /// その書き戻し先(BookDiskCaches)。
    private let diskCaches: BookDiskCaches
    /// カバーの保存世代(migrateCoverStorageIfNeeded)の置き場所。通常はアプリの
    /// `SavedSettings.app`で、テストだけが専用のsuiteを渡す(共有状態に触らないため。
    /// WelcomeLibraryState.defaultsと同じ理由)。
    private let defaults: SavedSettings

    /// 保存してあるカバーの作り方の世代。上げると次回の起動で全件が抽出し直される
    /// (migrateCoverStorageIfNeeded)。
    /// - 1: 抽出の時点で2:3へ切って保存していた
    /// - 2: 切らずに保存し、枠へ合わせるのは表示時(2026-09-09)
    static let coverStorageGeneration = 2

    /// 待ち行列(CollectionItem.id)。同じidを二重に積まない。
    private var queue: [UUID] = []
    private var queuedIDs: Set<UUID> = []
    private var currentTask: Task<Void, Never>?
    /// `cancelAll()`で取り消した直近のループ。取り消しても、走っていた抽出は読み込みの await から戻ってくるまで終わらない ――
    /// `waitUntilIdle()`がそこまで待てるように持っておく(**テストのための口**)。
    private var lastCancelledTask: Task<Void, Never>?
    private var isRunning = false
    /// 走行世代。cancelAll()で進める。走り終わったループが、その後に始まった新しいループの
    /// 状態を消してしまわないようにするための番号(ThumbnailDiskCacheの
    /// lastConfigurationGenerationと同じ考え方)。
    private var runGeneration = 0

    /// bookIDごとの「最後に**見た**ときの条件」。`.layoutDataDidChange`が届いたときに、
    /// 本当にカバーが変わる変更なのかを判定するために持つ(レイアウトの通知は、ページ単位の
    /// 見開き指定など、カバーと無関係な変更でも飛んでくる)。
    ///
    /// 抽出したときだけでなく、**知った時点**(起動時とrefill)でも記録する。前回の起動で
    /// 抽出済み(ready)の本はこの起動では一度も抽出を通らないため、抽出時にしか記録しないと
    /// 「比べる相手が無い」を理由に変更を取りこぼす ―― 起動してすぐカバーのページを変えても
    /// 作り直されない、という形で出る。
    private struct CoverSignature: Equatable {
        var shelfCoverPageKey: String?
        var shelfCoverImageFileName: String?
        /// 表紙を指定していない本(1 ページ目が表紙)だけ: ページの並べ替えと除外。1 ページ目を除外・並べ替えると表紙が変わる
        /// (2026-09-22 の監査。以前は見ておらず、除外した広告のページが棚の表紙に残り続けた)。指定のある本では空のまま
        /// (並べ替えても表紙は変わらないので、作り直さない)。
        var pageOrderOverride: [String]? = nil
        var excludedKeys: Set<String> = []
        /// ページごとの画像の向き(2026-11-23)。表紙のページを回したら作り直す(表紙のページを指定した本はそのページだけ、指定の無い本は
        /// どれが 1 ページ目かがここでは決まらないので本の分を全部 ―― signature(forBookID:))。
        var pageRotations: [String: Int] = [:]
    }
    private var signatures: [String: CoverSignature] = [:]

    /// 抽出中にもう一度作り直しを頼まれたitem。走っている抽出は古い条件で読み始めているので、
    /// 終わったらもう一度積む(refreshCoversForRetiredOrderSettingIfNeeded)。
    private var redoAfterExtraction: Set<UUID> = []
    /// 撤去した並び順の設定の後始末の判定(ページ一覧のキャッシュを読む)。
    private var pageOrderEvaluation: Task<Void, Never>?
    /// PDF の描き方を直したあとの表紙の作り直しの判定(refreshPDFCoversForRenderingFixIfNeeded。ページ一覧のキャッシュを読む)。
    private var pdfCoverEvaluation: Task<Void, Never>?
    /// 表紙の読み込みを始める直前に呼ぶ(**テストのための口**)。「抽出の最中にライブラリ機能を OFF にする」を、時間に頼らずに起こす。
    var willLoadCoverImageForTesting: (@MainActor () async -> Void)?
    /// 本のページ一覧のキャッシュの読み口(**テストのための口**。既定はBookPageListCache.shared)。
    private let cachedPageList: @Sendable (String) async -> [BookPageListCache.Entry.Page]?

    /// **一時的な理由で**抽出できなかったitem。次にアプリがアクティブになるまで積み直さない。
    ///
    /// ■ なぜ`.failed`にしないのか(監査で指摘 2026-09-13)
    /// `.failed`は表紙の指定を変えるまで二度と抽出されない。以前はディスクが一杯でJPEGを
    /// 書けなかったとき・読んでいる途中で外付けを抜いたときも`.failed`にしていたので、原因が
    /// 解消しても灰色のまま戻らなかった。とはいえ`.pending`のまま置くだけだと、
    /// `.collectionsDidChange`のたび(=他の本の抽出が1冊終わるたび)にrefill()が積み直し、
    /// ディスクが一杯の間じゅう失敗を繰り返す。そこで状態は`.pending`のまま、この集合で
    /// 「いまは積まない」とし、アクティブ化(利用者が何かをしに戻ってきた)で解く。
    private var deferredItemIDs: Set<UUID> = []

    /// 本の場所の確かめ(ブックマークの解決と存在確認)を待つ上限(`extract(itemID:)`)。
    static let resolutionLimit: Duration = .seconds(15)

    /// ライブラリ機能が有効か(環境設定「ライブラリを有効にする」。AppStores.applyLibraryFeature)。OFFの間は**何も抽出せず、待ち行列にも
    /// 積まない**。起動時の下ごしらえ(移行・登録済みの全冊の控え取り ―― 全件フェッチを伴う)も、最初にONになるまで先送りする
    /// (`prepareIfNeeded`)。
    ///
    /// ■ OFFの間に表紙の指定が変わった本(`booksChangedWhileDisabled`)
    /// コレクション表紙の指定は、ライブラリ機能がOFFでも変えられる(ファイルブラウザの「メタデータの編集…」・表紙の読み込み。
    /// 指定はファイルブラウザのアイコンにも使う)。OFFの間は控え(`signatures`)が無く、届いた通知が表紙に関わる変更かどうかを
    /// 判定できないので、**レイアウトが変わった本のパスだけ**を覚えておき、ONへ戻ったときにその本の表紙を作り直す(関係ない
    /// 変更のぶんも作り直すが、やらずに古い表紙を残すよりよい)。アプリを終えても失わないよう行の窓口の表 `CoverRedoRow` に置く
    /// (2026-12-16、DB 段 11。以前は UserDefaults の本のパスの一覧で、アプリ自身が本を移したら自分で付け替えていた ―― 今は
    /// `BookRecordRelocator.apply` が窓口の `rekeyBooks` で付け替える)。
    /// 多すぎるとき(`maxBooksChangedWhileDisabled` 超)は覚えるのをやめ(行を消し)、ONへ戻ったときに全冊を作り直す(印は設定)。
    ///
    /// **控えから外すのは、その本の抽出が終わってから**(`redoItemIDs`)。最初の版は ON へ戻した時点で控えを消してから
    /// 待ち行列へ積んでいたので、作り直しの途中でもう一度 OFF にする(`cancelAll`が行列を捨てる)かアプリを終えると、残りの本は
    /// `.ready`のまま古い表紙で残り、`signatures`も今の値になっているので二度と拾われなかった(2026-09-21 の監査の L1)。
    /// 取り消されずに終わった抽出は、結果に関わらず(見つからない・書けなかったも含めて)済みと数える ―― 数えないと、届かない本の
    /// ぶんだけ起動や切り替えのたびに作り直しが繰り返される。
    private(set) var isLibraryFeatureEnabled: Bool
    /// OFF の間に覚える本を、コレクションの本に絞る問い(AppStores が MetadataCorpusStore の記録を渡す。nil なら全部覚える)。
    /// 2026-10-25 の機能の ON/OFF の監査: 以前はどのコレクションにも入っていない本のレイアウトの変更まで覚え、500 冊を超えると
    /// ON へ戻したときに全冊の表紙を作り直していた。OFF の間は `CollectionItem` を読まない約束なので、行ではなく最後に写した記録で
    /// 判定する(OFF の間に顔ぶれが変わるのは保存データの読み込みだけで、その本はまだ表紙が無く ON へ戻した `refill` が拾う)。
    var isRecordedCollectionBook: ((String) -> Bool)?
    private var didPrepare = false
    /// 分離の移行を待っている下ごしらえ(`prepareIfNeeded`)。テストの `waitUntilIdle` も待つ。
    private var preparation: Task<Void, Never>?
    /// `cancelAll()` を呼んだ回数。下ごしらえ(`preparation`)を待つ間に止められたかを見分ける。
    private var cancellationCount = 0
    static let changedTooManyWhileDisabledKey = "qooViewer.collections.changedTooManyWhileLibraryDisabled"
    static let maxBooksChangedWhileDisabled = 500
    /// OFF の間に変わった本の作り直しで、まだ抽出が終わっていない登録と、積んだときの本(`isLibraryFeatureEnabled`のコメント)。本は
    /// 登録の今の行から引き(作り直しの途中で本が移っても、登録の行は付け替わる ―― 段 11。以前は本ごとの数を持ち、移ったら鍵を自分で
    /// 写していた)、途中でコレクションから外された登録だけ積んだときの本を使う。
    private var redoItemIDs: [UUID: String] = [:]
    /// OFF の間に変わった本の表(`CoverRedoRow`)を持つ行の窓口(コレクションと同じ窓口)。
    private var rows: Records { collectionStore.records.records }

    private var observers: [NSObjectProtocol] = []
    /// `.collectionsDidChange` による積み直しを次のメインの周回へ予約済みか。同じ周回に届いた知らせは 1 回の積み直しにまとめる
    /// (2026-10-25 のハング・クラッシュの監査 #12: 一括の削除・取り込みは 1 冊・1 コレクションごとに知らせ、そのたびに
    /// 全登録を走査する積み直しが走って、冊数 × 登録数の仕事がメインで続いた)。
    private var isRefillScheduled = false
    /// 存在確認の結果が変わったら待ち行列を組み直す(型コメント「実体が見つからない本」参照)。
    private var existenceCancellable: AnyCancellable?

    init(
        collectionStore: CollectionStore,
        coverStore: CollectionCoverStore,
        layoutStore: LayoutStore,
        cachesPageList: Bool = true,
        diskCaches: BookDiskCaches = .shared,
        defaults: SavedSettings = .app,
        /// nil なら `diskCaches` のページ一覧のキャッシュから引く(以前の既定値は `BookPageListCache.shared` を直に読み、`diskCaches` を
        /// 入れ替えてもこちらだけ共有のものを見た。2026-10-11 の規約監査)。
        cachedPageList: (@Sendable (String) async -> [BookPageListCache.Entry.Page]?)? = nil,
        isLibraryFeatureEnabled: Bool = true
    ) {
        self.isLibraryFeatureEnabled = isLibraryFeatureEnabled
        self.collectionStore = collectionStore
        self.coverStore = coverStore
        self.layoutStore = layoutStore
        self.cachesPageList = cachesPageList
        self.diskCaches = diskCaches
        self.defaults = defaults
        let pageLists = diskCaches.pageLists
        self.cachedPageList = cachedPageList ?? { await pageLists.pageList(forBookID: $0)?.pages }

        // queue: .mainを指定しているため実行時には必ずMainActor上で呼ばれるが、クロージャ自体の
        // 型はMainActorに分離されていないため、コンパイラは静的にそれを保証できない
        // (ViewerViewModel の同種のコメント参照)。
        let layoutObserver = NotificationCenter.default.addObserver(
            forName: .layoutDataDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                self?.handleLayoutChange(bookID: notification.userInfo?["bookID"] as? String)
            }
        }
        // 本が増えた/やり直しの印が付いた、を取りこぼさないための保険。まだ抽出していない本を
        // 拾うだけなので、自分の書き込みで呼ばれても何も起きない(収束する)。
        //
        // 抽出の結果を書いただけの知らせ(`collectionsDidChangeIsCoverResultKey`)では組み直さない(2026-09-25 の監査)。
        // 結果は新しい「抽出待ち」を生まないのに、組み直しは全登録を走査する(`seedSignatures` と `itemsAwaitingCover`)ので、
        // 1 冊終わるたびに走らせると、登録の多い棚の作り直しでメインを冊数の 2 乗ぶん使っていた。
        let collectionsObserver = NotificationCenter.default.addObserver(
            forName: .collectionsDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            let isCoverResult = notification.userInfo?[Notification.Name.collectionsDidChangeIsCoverResultKey] as? Bool == true
            MainActor.assumeIsolated {
                guard !isCoverResult else { return }
                self?.scheduleRefill()
            }
        }
        // 一時的な理由で見送ったitemを、戻ってきた時点で積み直す(deferredItemIDsのコメント参照)。
        let activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isLibraryFeatureEnabled, !self.deferredItemIDs.isEmpty else { return }
                self.deferredItemIDs.removeAll()
                self.refill()
            }
        }
        observers = [layoutObserver, collectionsObserver, activationObserver]
        // `@Published`の投影はwillSetで飛ぶ(ストアの値はまだ差し替わっていない)ので、
        // 届いた値のほうで組み直す。代入はメインアクター上(finishExistenceRefresh)なので
        // ここも同期的にメインアクター上で走る。
        // Taskで1拍遅らせないのは、存在確認の待ち合わせ(CollectionStore.settleExistenceRefresh)
        // が返った時点で待ち行列が組み直されている、と言えるようにするため。
        existenceCancellable = collectionStore.$locationByItemID
            .dropFirst()
            .sink { [weak self] locations in
                MainActor.assumeIsolated { self?.refill(locations: locations) }
            }

        // ライブラリ機能がOFFなら、下ごしらえは最初にONになるまで先送り(isLibraryFeatureEnabledのコメント)。
        if isLibraryFeatureEnabled { prepareIfNeeded() }
    }

    /// 起動時の下ごしらえ(1回だけ)。
    private func prepareIfNeeded() {
        guard !didPrepare else { return }
        didPrepare = true
        // **控えを取る前に**分離の移行を済ませる ―― 移行はshelfCover*の列を書き換えるので、
        // 先に控えを取ると「移行によって変わった」ことを変更と見なして全件抽出し直してしまう。
        // 移行は絵をメインの外で写すので、済んでから残りを行う(済み印のある起動 ―― 移行の後のすべての起動 ―― は今までどおりここで続ける)。
        guard defaults.value(forKey: Self.shelfCoverSeparationKey) as Bool? ?? false else {
            let cancellations = cancellationCount
            preparation = Task { [weak self] in
                await self?.migrateShelfCoverSeparation()
                guard let self else { return }
                self.finishPreparing()
                // 待つ間に止められた(cancelAll・releaseResources)なら、下ごしらえが積んだ抽出も止め、積み直さない(以前は下ごしらえが
                // 作ったその場で済み、その後の止め方がそれも止めていた)。`runGeneration` は抽出を始めるたびにも進むので使わない。
                guard self.cancellationCount == cancellations else {
                    self.cancelAll()
                    return
                }
                // 待っている間に見送った積み直し(`refill(locations:)`)を拾う。積み直しは抽出待ちを拾うだけなので、余分に呼んでも収束する。
                self.refill()
            }
            return
        }
        finishPreparing()
    }

    /// 起動時の下ごしらえの、分離の移行の後の残り。
    private func finishPreparing() {
        preparation = nil
        // 既に登録済みの本(前回の起動で抽出を終えているもの)の条件を先に控えておく
        // (signaturesのコメント参照)。
        seedSignatures(for: collectionStore.allRegisteredBookIDs())

        migrateCoverStorageIfNeeded()
        refreshCoversForRetiredOrderSettingIfNeeded()
        refreshPDFCoversForRenderingFixIfNeeded()
        redoCoversChangedWhileDisabled()
    }

    /// ライブラリ機能のON/OFF(`isLibraryFeatureEnabled`のコメント)。OFFにしたら走っている抽出も含めて全部やめる
    /// (やめた本は`.pending`のまま残り、ONへ戻ったときの`refill()`が拾う ―― 走っていた抽出を`.pending`のまま置くのは
    /// `extract(itemID:)`の読み込みの直後の確認)。
    func setLibraryFeatureEnabled(_ isEnabled: Bool) {
        guard isEnabled != isLibraryFeatureEnabled else { return }
        isLibraryFeatureEnabled = isEnabled
        if isEnabled {
            if didPrepare { redoCoversChangedWhileDisabled() } else { prepareIfNeeded() }
            refill()
        } else {
            cancelAll()
        }
    }

    /// OFFの間にレイアウトが変わった本の表紙を作り直す(`isLibraryFeatureEnabled`のコメント)。表紙は出したまま積む
    /// (refreshCoversForRetiredOrderSettingIfNeeded と同じ ―― `.pending`へ戻すと順番を待つ間ずっと下地になる)。
    /// 抽出に失敗していた(`.failed`)登録は`.pending`へ戻して積む(`CollectionStore.markFailedCoversPending`のコメント)。
    /// 控えはここでは消さない ―― 本ごとに抽出が終わった時点で外す(`noteRedoExtractionFinished`)。
    private func redoCoversChangedWhileDisabled() {
        let changedAll = (defaults.value(forKey: Self.changedTooManyWhileDisabledKey) as Bool? ?? false)
        let bookIDs = rows.all(CoverRedoRow.self).map(\.row.bookID)
        guard changedAll || !bookIDs.isEmpty else { return }
        let targets = changedAll ? Array(collectionStore.allRegisteredBookIDs()) : bookIDs
        for bookID in targets { signatures[bookID] = signature(forBookID: bookID) }
        redoItemIDs = [:]
        // 表紙を出している本を先に、まだ表紙の無い本(失敗から戻すぶんを含む)を後に積む。`.pending`の本は refill も拾うが、
        // 控えを外すのはここで数えたぶんの抽出が終わったときなので、同じく数に入れる。
        var ready: [CollectionItemRow] = []
        var others: [CollectionItemRow] = []
        for bookID in targets {
            for item in collectionStore.items(forBookID: bookID) {
                if item.coverState == .ready { ready.append(item) } else { others.append(item) }
            }
        }
        let items = ready + others
        redoItemIDs = Dictionary(items.map { ($0.id, $0.bookID) }, uniquingKeysWith: { first, _ in first })
        // 作り直す登録が 1 つも無い本(どのコレクションにも入っていない本。記録がまだ無かった・この版より前に覚えた本は、
        // OFF の間もそれを覚えている。`isRecordedCollectionBook`)は、ここで済みにする。
        let redone = Set(items.map(\.bookID))
        removeFromChangedWhileDisabled(targets.filter { !redone.contains($0) })
        enqueue(ready)
        // 失敗から戻すのは積んだ後(戻した保存の通知が、その場で refill を呼んで`.pending`の本を積む)。
        collectionStore.markFailedCoversPending(forBookIDs: targets)
        enqueue(others)
    }

    /// 作り直しの抽出が 1 件終わった(取り消されずに)。その登録の今の本に残りが無くなったら控えから外す。
    private func noteRedoExtractionFinished(itemID: UUID) {
        guard let queuedBookID = redoItemIDs.removeValue(forKey: itemID) else { return }
        let bookID = collectionStore.item(withID: itemID)?.bookID ?? queuedBookID
        let remaining = collectionStore.items(forBookID: bookID).contains { redoItemIDs[$0.id] != nil }
        removeFromChangedWhileDisabled(remaining ? [] : [bookID])
    }

    /// 控えから本を外す。作り直しが全部済んだら「全冊を作り直す」の印も下ろす。
    private func removeFromChangedWhileDisabled(_ bookIDs: [String]) {
        let ids = bookIDs.flatMap { rows.rows(CoverRedoRow.self, bookID: $0).map(\.id) }
        rows.delete(ids)
        if redoItemIDs.isEmpty, (defaults.value(forKey: Self.changedTooManyWhileDisabledKey) as Bool? ?? false) {
            defaults.remove(forKey: Self.changedTooManyWhileDisabledKey)
        }
    }

    /// OFFの間に届いたレイアウトの変更を覚える(`isLibraryFeatureEnabled`のコメント)。
    private func rememberChangeWhileDisabled(bookID: String) {
        // テストの中で走る実物のアプリの抽出役には、テストのストアが出す通知も届く(通知はアプリ全体に飛ぶ)。
        // 開発機の本物の保存先へテストの本を書かない。
        guard !(RuntimeEnvironment.isRunningTests && defaults.isApp) else { return }
        if let isRecordedCollectionBook, !isRecordedCollectionBook(bookID) { return }
        guard !(defaults.value(forKey: Self.changedTooManyWhileDisabledKey) as Bool? ?? false) else { return }
        guard rows.rows(CoverRedoRow.self, bookID: bookID).isEmpty else { return }
        let remembered = rows.all(CoverRedoRow.self)
        guard remembered.count < Self.maxBooksChangedWhileDisabled else {
            rows.delete(remembered.map(\.id))
            defaults.set(true, forKey: Self.changedTooManyWhileDisabledKey)
            return
        }
        rows.insert(CoverRedoRow(bookID: bookID), recording: Recording.of(bookID: bookID, leavesNoRecord: false))
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 購読を外して待ち行列を空にする。**テストのための口**(CollectionStore.releaseResourcesと
    /// 同じ理由)。
    func releaseResources() {
        cancelAll()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        existenceCancellable = nil
    }

    // MARK: - 待ち行列

    /// 抽出を予約する。既に並んでいる/抽出中のものは無視する。
    ///
    /// - Parameter atFront: 列の先頭へ入れる(既に並んでいれば先頭へ移す)。利用者が表紙を選び直した本(`handleLayoutChange`)は、
    ///   大量の登録・保存データの読み込みの直後でも列の末尾で数分〜数十分待たせない(2026-10-06 の応答性の点検 R6-5。以前は
    ///   今の表紙を下地へ戻したまま末尾に並び、既に並んでいた本も前へ出なかった)。
    func enqueue(_ items: [CollectionItemRow], atFront: Bool = false) {
        // ライブラリ機能がOFFの間は積まない(本は`.pending`のまま残り、ONへ戻ったときのrefill()が拾う)。
        guard isLibraryFeatureEnabled else { return }
        var didAppend = false
        if atFront {
            var front: [UUID] = []
            for item in items where !inFlightItemIDs.contains(item.id) && !resolvingItemIDs.contains(item.id) {
                guard !front.contains(item.id) else { continue }
                front.append(item.id)
            }
            guard !front.isEmpty else { return }
            let moving = Set(front)
            queue.removeAll { moving.contains($0) }
            queue.insert(contentsOf: front, at: 0)
            queuedIDs.formUnion(front)
            startIfNeeded()
            return
        }
        for item in items where !queuedIDs.contains(item.id) && !inFlightItemIDs.contains(item.id)
            && !resolvingItemIDs.contains(item.id) {
            queue.append(item.id)
            queuedIDs.insert(item.id)
            didAppend = true
        }
        guard didAppend else { return }
        startIfNeeded()
    }

    /// まだ抽出できていない本(coverStatus == pending)をすべて予約し直す。
    /// ウェルカム画面を表示したとき、JSONを取り込んだあと、`.collectionsDidChange`のたび、
    /// そして存在確認の結果が変わったとき。
    ///
    /// 存在確認で「無い」と分かっている本は積まない(型コメント「実体が見つからない本」参照)。
    /// まだ確認できていない本は「ある」として扱われる(cachedFileExistsの既定)ので、起動直後は
    /// 一度は試みる ―― 見つからなければ`.pending`のまま戻り、通知も出ないので、次に組み直す
    /// 契機まで積み直されない。
    func refill() {
        guard isLibraryFeatureEnabled else { return }
        refill(locations: collectionStore.locationByItemID)
    }

    /// `.collectionsDidChange` の積み直しを次のメインの周回で 1 回だけ行う(`isRefillScheduled`)。
    private func scheduleRefill() {
        guard !isRefillScheduled else { return }
        isRefillScheduled = true
        // 予約の後に止められた(cancelAll・releaseResources は runGeneration を進める)なら積み直さない。
        let generation = runGeneration
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isRefillScheduled = false
                guard self.runGeneration == generation else { return }
                self.refill()
            }
        }
    }

    /// - Parameter locations: 判定に使う実体確認の結果(CollectionStore.locationByItemID、
    ///   またはその投影から届いた新しい値)。まだ確認していない本は「ある」として扱う
    ///   (cachedFileExistsと同じ)。
    private func refill(locations: [UUID: BookLocation]) {
        guard isLibraryFeatureEnabled else { return }
        // 分離の移行を待っている間は積まない(ここで取る控えが移行の前の値になり、移行の後の知らせで変わったと見なして作り直す。
        // 以前は移行が作ったその場で済み、積み直しはその後だった)。移行が済んだら積み直す(`prepareIfNeeded`)。
        guard preparation == nil else { return }
        seedSignatures(for: collectionStore.allRegisteredBookIDs())
        enqueue(collectionStore.itemsAwaitingCover().filter { item in
            // 一時的な理由で見送ったものは、アクティブ化まで積まない(deferredItemIDsのコメント)。
            guard !deferredItemIDs.contains(item.id) else { return false }
            // 実体が見つからない本は積まない ―― ただし、利用者が用意した画像を表紙にして
            // いる本は本を開かずに作れるので積む(extract(itemID:)のコメント参照)。
            if locations[item.id]?.exists ?? true { return true }
            return layoutStore.shelfCoverImageFileName(forBookID: item.bookID) != nil
        })
    }

    /// まだ控えていないbookIDの条件を、いまのDBの値で記録する(抽出はしない)。`bookIDs` が登録してある本の全部なので、
    /// もう登録されていない本(コレクションから外した・移動や改名で bookID が変わった)の控えはここで捨てる(2026-10-25 の
    /// リークの点検。捨てる所が無く、表紙を指定していない本ではページ鍵の全リストまで、起動の間ずっと残った)。
    private func seedSignatures(for bookIDs: Set<String>) {
        if signatures.keys.contains(where: { !bookIDs.contains($0) }) {
            signatures = signatures.filter { bookIDs.contains($0.key) }
        }
        for bookID in bookIDs where signatures[bookID] == nil {
            signatures[bookID] = signature(forBookID: bookID)
        }
    }

    /// 起動時の下ごしらえ(分離の移行を含む)が済むまで待つ。掃除(行の無い表紙の元画像)は移行が作る複製の後に行う。
    func waitUntilPrepared() async {
        await preparation?.value
    }

    /// 待ち行列が空になり、走っている抽出が終わるまで待つ(**テストのための口**。
    /// ViewerViewModel.settleと同じく、時間ではなく仕事の終わりで待つ)。
    /// 待っている間に積まれたぶんも含めて、静かになるまで繰り返す。
    func waitUntilIdle() async {
        await waitUntilPrepared()
        while let task = currentTask ?? lastCancelledTask {
            await task.value
            if lastCancelledTask == task { lastCancelledTask = nil }
        }
    }

    /// 走行中の抽出も含めて全部やめる。
    func cancelAll() {
        queue.removeAll()
        queuedIDs.removeAll()
        redoAfterExtraction.removeAll()
        pageOrderEvaluation?.cancel()
        pageOrderEvaluation = nil
        pdfCoverEvaluation?.cancel()
        pdfCoverEvaluation = nil
        currentTask?.cancel()
        if let currentTask { lastCancelledTask = currentTask }
        currentTask = nil
        isRunning = false
        runGeneration &+= 1
        cancellationCount &+= 1
        if !inFlightItemIDs.isEmpty { inFlightItemIDs = [] }
        resolvingItemIDs.removeAll()
        // 作り直しの途中なら、残りは控えの行に残っている(外すのは抽出が終わってから)。次に ON になったとき・次の起動で拾う。
        redoItemIDs = [:]
    }

    private func takeNext() -> UUID? {
        guard !queue.isEmpty else { return nil }
        let id = queue.removeFirst()
        queuedIDs.remove(id)
        return id
    }

    private func startIfNeeded() {
        guard !isRunning else { return }
        isRunning = true
        runGeneration &+= 1
        let generation = runGeneration
        currentTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let extractor = self, let itemID = extractor.takeNext() else { break }
                await extractor.extract(itemID: itemID)
                // 取り消された(`cancelAll()`で世代が進んだ)抽出は、後始末に触らない。
                guard extractor.runGeneration == generation else { break }
                // 抽出中に作り直しを頼まれていたら、もう一度積む(redoAfterExtractionのコメント)。
                // 作り直しは利用者が選び直した本なので、列の先頭へ(R6-5。以前は末尾へ積み直し、列が長いと待たせた)。
                if extractor.redoAfterExtraction.remove(itemID) != nil,
                   !extractor.queuedIDs.contains(itemID) {
                    extractor.queue.insert(itemID, at: 0)
                    extractor.queuedIDs.insert(itemID)
                }
                // OFF の間に変わった本の作り直しの控え(isLibraryFeatureEnabled のコメント)。積み直したぶんは、それが終わってから。
                if !extractor.queuedIDs.contains(itemID) {
                    extractor.noteRedoExtractionFinished(itemID: itemID)
                }
            }
            guard let extractor = self, extractor.runGeneration == generation else { return }
            extractor.isRunning = false
            extractor.currentTask = nil
        }
    }

    // MARK: - 抽出

    private func extract(itemID: UUID) async {
        guard let item = collectionStore.item(withID: itemID) else { return }
        let bookID = item.bookID
        // シークレットフォルダの本の表紙は作らない(表紙の JPEG とページ一覧のキャッシュが残る。SecretFolderStore)。
        // `.pending` のまま置く(シークレットフォルダから外せば、次の抽出の契機で作られる)。
        guard !SecretFolderStore.isSecretAppWide(path: bookID) else { return }
        extractionAttemptCount += 1
        // 抽出に使う条件はここでだけ組み立てる。控えに要るのは「どの画像か」を表す2列だけなので、
        // 控えのほうは本を解決せずにDBの値から作る(signature(forBookID:)参照)。
        let snapshot = layoutStore.shelfCoverSnapshot(forBookID: bookID)
        // ブックマークの解決と存在確認はボリュームへの問い合わせなので、メインスレッドでは行わない(2026-09-25 の監査。応答しない
        // 共有の上の本 1 冊ごとに、`fileExists` がメインを秒単位で止めうる)。
        let generationBeforeResolving = runGeneration
        // 手がかりは項目ごとの記録(窓口 C)。
        let anchors = await collectionStore.records.anchors(for: bookID)
        let bookmarkData = anchors?.bookmarkData
        let volumeUUID = anchors?.fileNodeIdentifier?.volumeUUID
        guard !Task.isCancelled, runGeneration == generationBeforeResolving, isLibraryFeatureEnabled else { return }
        // 解決を待つ間も「抽出の最中」として積み直させない(`resolvingItemIDs` のコメント)。
        resolvingItemIDs.insert(itemID)
        // **期限つきで待つ**(2026-09-27 の監査): 抽出は 1 冊ずつなので、応答しない共有(止まった NFS・答えなくなった SMB)の本の
        // 確かめが戻らないと、アプリ全体の表紙の抽出がそこで止まった。期限を過ぎたら、その本はアクティブ化まで見送って次へ進む
        // (確かめ自体は止まらないが、結果は捨てる。FileSystem.withDeadline)。
        let url: URL?
        var timedOut = false
        do {
            url = try await FileSystem.withDeadline(Self.resolutionLimit) {
                await FileSystem.run { access in
                    ItemStatus.judge(
                        .init(recordedPath: bookID, bookmark: bookmarkData, volumeUUID: volumeUUID), volumes: .current(),
                        access: access).usableURL
                }
            }
        } catch {
            url = nil
            timedOut = true
        }
        if runGeneration == generationBeforeResolving { resolvingItemIDs.remove(itemID) }
        // 解決を待つ間に取り消された(ライブラリ機能を OFF にした・`cancelAll()`)なら、何もせずに戻る(下の読み込み後の確認と同じ)。
        guard !Task.isCancelled, runGeneration == generationBeforeResolving, isLibraryFeatureEnabled else { return }
        if timedOut {
            deferredItemIDs.insert(itemID)
            return
        }
        // ブックマークが解決できない・実体が無い本は`.pending`のまま置いて戻る
        // (型コメント「実体が見つからない本」参照)。`.failed`は本を開けなかったときだけ。
        //
        // **ただし、利用者が用意した画像を表紙にしている本は別**(2026-09-11) ―― その絵は
        // 保管庫(CollectionCoverSourceStore)にあり、本を1バイトも読まずに作れる。未接続の
        // 外付けボリューム上の本でも表紙は出せるので、ここで弾いてはいけない。
        guard url != nil || snapshot.chosenImage != nil else { return }
        // `cancelAll()`で世代が進んだ後は、抽出中の印に触らない(もう空にしてあり、同じ本を次の世代が抽出し始めているかもしれない)。
        let generation = runGeneration
        inFlightItemIDs.insert(itemID)
        defer { if runGeneration == generation { inFlightItemIDs.remove(itemID) } }

        signatures[bookID] = signature(forBookID: bookID)

        await willLoadCoverImageForTesting?()
        let scope = url.map { FileSystem.beginAccess($0) }
        let image = await CoverImageResolver.coverImage(
            bookAt: url, snapshot: snapshot,
            maxPixelSize: CollectionCoverStore.maxPixelSize, cachesPageList: cachesPageList, caches: diskCaches
        )
        scope?.end()

        // 読み込みの最中に取り消された(`cancelAll()` ―― ライブラリ機能を OFF にした)なら、結果を見ずに`.pending`のまま置いて戻る。
        // 取り消しは`BookLoader.load`の中まで伝わって読み込みを投げさせるので、ここへは nil が返ってくる。確認が無かったころは
        // それを「本を開けなかった」と取り違えて`.failed`にし、表紙の指定を変えるまで灰色のままになった(2026-09-21 の監査
        // docs/plans/feature-toggle-audit.md の L1)。読めていた場合も、OFF の間に JPEG を書いて`.ready`にはしない。
        guard !Task.isCancelled, runGeneration == generation, isLibraryFeatureEnabled else { return }

        // 読み込んでいる間にコレクションから外された可能性があるので、書き戻す前に引き直す。
        guard let current = collectionStore.item(withID: itemID) else { return }
        guard let image, image.width > 0, image.height > 0 else {
            // 読んでいる途中で本が見えなくなった(外付けを抜いた・共有が落ちた)なら、本が壊れて
            // いるとは言えない。`.pending`のまま置き、実体確認の結果が変われば積み直される
            // (deferredItemIDsのコメント・型コメント「実体が見つからない本」参照)。
            let currentBookID = current.bookID
            let currentAnchors = await collectionStore.records.anchors(for: currentBookID)
            let currentBookmark = currentAnchors?.bookmarkData
            let currentVolumeUUID = currentAnchors?.fileNodeIdentifier?.volumeUUID
            if url != nil, snapshot.chosenImage == nil,
               await FileSystem.run({ access in
                   ItemStatus.judge(
                       .init(recordedPath: currentBookID, bookmark: currentBookmark, volumeUUID: currentVolumeUUID),
                       volumes: .current(), access: access).usableURL
               }) == nil {
                return
            }
            guard !Task.isCancelled, runGeneration == generation, isLibraryFeatureEnabled,
                  let latest = collectionStore.item(withID: itemID) else { return }
            collectionStore.setCoverStatus(.failed, aspect: 0, for: latest)
            return
        }
        // **切らずに**そのまま保存する。枠の比(ライブラリごと)へ合わせるのは表示側の仕事
        // (CoverImageResolver.cropped(_:to:anchor:)のコメント参照)。
        do {
            try await coverStore.write(image, for: itemID)
        } catch {
            // 書けなかったのはこちら側の事情(ディスクが一杯など)で、本は読めている。
            // `.failed`にせず、アクティブ化まで見送る(deferredItemIDsのコメント参照)。
            NSLog("%@", "qooViewer: collection cover write failed for \(itemID): \(error)")
            deferredItemIDs.insert(itemID)
            return
        }
        // 焼いてある札の絵は、この本のカバーが**差し替わった**ことを自分では知りようがない
        // (指紋にカバーの中身は入っていない)ので、ここで捨てる
        // (CollectionStore.invalidateTileImages(forItemID:)参照)。
        await collectionStore.invalidateTileImages(forItemID: itemID)
        guard let stored = collectionStore.item(withID: itemID) else { return }
        collectionStore.setCoverReady(
            aspect: Double(image.width) / Double(image.height), for: stored
        )
    }

    /// 「どの画像か」の控え。**DBの2列だけから作り、外部カバーのURLは解決しない。**
    ///
    /// 以前はshelfCoverSnapshot(forBookID:)を経由していたが、当時のあれは外部カバーの
    /// セキュリティスコープ付きブックマークを解決して実体の有無まで確かめていた
    /// (表紙の絵はアプリの中へ複製するようになったので、今はもう解決しない)。起動時に全登録冊ぶん
    /// (seedSignatures)、レイアウトの通知のたび(handleLayoutChange)にそれが走ると、外部カバーが
    /// 到達できない共有上にある本1冊ごとにメインが秒単位で止まる(監査で指摘 2026-09-09)。
    /// 控えの比較に要るのはファイル名で足りる。
    ///
    /// 2026-09-11の分離以降、見るのは**コレクション表紙の列だけ**。書き出し用のカバー画像を
    /// 変えても棚の絵は変わらないので、あちらの変更でここが反応してはいけない。
    private func signature(forBookID bookID: String) -> CoverSignature {
        let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
        var signature = CoverSignature(
            shelfCoverPageKey: settings?.shelfCoverPageKey,
            shelfCoverImageFileName: settings?.shelfCoverImageFileName
        )
        if signature.shelfCoverImageFileName == nil {
            let rotations = layoutStore.pageRotations(forBookID: bookID)
            // 表紙のページを指定してある本では、そのページの向きだけを見る(ほかのページを回しても表紙は変わらない。2026-11-23 の
            // レビュー: 以前は全ページの向きを控えに入れ、どのページを回しても表紙を作り直した)。指定の無い本は実効 1 ページ目が表紙で、
            // どれが 1 ページ目かは本を読まないと決まらないので、全ページのまま(並べ替え・除外と同じ扱い)。
            if let pageKey = signature.shelfCoverPageKey {
                signature.pageRotations = rotations[pageKey].map { [pageKey: $0] } ?? [:]
            } else {
                signature.pageRotations = rotations
            }
        }
        if signature.shelfCoverPageKey == nil, signature.shelfCoverImageFileName == nil {
            signature.pageOrderOverride = settings?.pageOrderOverride
            signature.excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
            )
        }
        return signature
    }

    // MARK: - やり直しの契機

    /// レイアウトの変更通知。カバーに関わる値が実際に変わっている本だけをやり直す。
    ///
    /// - Parameter prioritizes: 作り直す本を列の先頭へ入れる(本を名指しした知らせ ―― 利用者が表紙を選び直した)。bookID の無い知らせ
    ///   (レイアウトの読み込み・全削除・付け替え)の本は末尾へ(大量の本が先頭へ逆順に割り込まないように。コードレビュー)。
    private func handleLayoutChange(bookID: String?, prioritizes: Bool = true) {
        // 分離の移行を待っている間は比べない(控えがまだ無い。移行の後に取る控えが、それまでの変更を含む ―― 以前は移行も控えも
        // 作ったその場で済み、その前の変更は控えに入っていた)。
        guard preparation == nil else { return }
        // bookID の無い知らせ(レイアウトの全削除・付け替え・読み込み)では、控えのある本を全部比べる(2026-09-22 の監査。以前は
        // 捨てていて、表紙の指定を全部消しても棚の表紙が古いままだった)。比べるのは DB の値だけで、ファイルには触らない。
        guard let bookID else {
            for id in signatures.keys.sorted() where signatures[id] != signature(forBookID: id) {
                handleLayoutChange(bookID: id, prioritizes: false)
            }
            return
        }
        guard isLibraryFeatureEnabled else {
            rememberChangeWhileDisabled(bookID: bookID)
            return
        }
        let items = collectionStore.items(forBookID: bookID)
        guard !items.isEmpty else { return }
        let current = signature(forBookID: bookID)
        // 控えが無い本は、この通知より後に登録されたもの。pendingのままなのでrefillが拾う。
        guard let previous = signatures[bookID] else {
            signatures[bookID] = current
            return
        }
        guard previous != current else { return }
        signatures[bookID] = current
        // 利用者が表紙を選び直した = いま試すべき契機。見送りは解く。
        for item in items { deferredItemIDs.remove(item.id) }
        collectionStore.markCoversPending(forBookID: bookID)
        // 抽出の最中(ブックマークの解決を含む)の本は、古い指定で読み始めているので、終わったらもう一度積む
        // (redoAfterExtraction。refreshCovers と同じ)。積み直さないと、終わった抽出が古い絵で`.ready`にしてしまう。
        for item in items where inFlightItemIDs.contains(item.id) || resolvingItemIDs.contains(item.id) {
            redoAfterExtraction.insert(item.id)
        }
        // 利用者が選び直した本は列の先頭へ(`enqueue` の atFront)。
        enqueue(items, atFront: prioritizes)
    }

    /// 撤去した環境設定「並び順をFinderに揃える」を**OFFで使っていた人**の表紙を、起動時に一度だけ
    /// 今の並び(正準順)へ合わせる(2026-09-13)。
    ///
    /// ■ なぜ要るのか
    /// 設定があった間は、切り替えのたびにこの判定をして作り直していた(ユーザー要望 2026-09-13)。
    /// 設定を撤去すると、OFFだった人の表示順は黙って正準順へ変わる ―― 本の中身はその場で
    /// 並び直るが、保存してある表紙の絵は従来順の1ページ目のまま残る。そこで「OFFから正準順へ
    /// 切り替えた」のと同じ判定を1回だけ行う。値が未設定かONの人(既定)は何もしない。
    /// UserDefaultsの値そのものは消さない(PageOrder.retiredSettingKeyのコメント参照)。
    ///
    /// ■ 何を作り直すか
    /// 表紙を指定していない(= 実効1ページ目を表紙にしている)`.ready`の本のうち、**従来順と正準順で
    /// 実効1ページ目が変わる本だけ**。並べ替え(レイアウト)で順番を固定した本・PDF/EPUBは、
    /// 判定の式(CoverImageResolver.firstPage)がそのまま「変わらない」と答える。
    /// 判定は本を開かずに、ページ一覧のキャッシュ(BookPageListCache)で行う。**キャッシュが無い本は
    /// 作り直す**(ユーザーの判断 2026-09-13 ―― 判定できないまま古い表紙を残すより、1冊ずつ
    /// 読み直して確実に合わせる。作り直した本はキャッシュが埋まるので、次からは判定できる)。
    ///
    /// ■ 表紙を出したまま作り直す
    /// `.pending`へ戻さない ―― 戻すと、作り直しが順番を待つ間ずっと表紙が下地とスピナーになる。
    /// 待ち行列へ積むだけにして、書き終えた時点で差し替える(CollectionStore.setCoverReadyが
    /// 描き直しの合図を出す)。本が見つからなければextractが何もせずに戻り、古い表紙が残る。
    func refreshCoversForRetiredOrderSettingIfNeeded() {
        let doneKey = "qooViewer.collections.retiredOrderSettingCovers"
        guard (defaults.value(forKey: PageOrder.retiredSettingKey) as Bool?) == false,
              !(defaults.value(forKey: doneKey) as Bool? ?? false)
        else { return }
        // SwiftDataのモデルはメインアクターの外へ渡せないので、判定に要る値へ写し取る。
        struct Candidate: Sendable {
            let bookID: String
            let isDocument: Bool
            let snapshot: CoverImageResolver.OverrideSnapshot
        }
        var seen: Set<String> = []
        var candidates: [Candidate] = []
        for item in collectionStore.allItems() where item.coverState == .ready {
            guard seen.insert(item.bookID).inserted else { continue }
            let snapshot = layoutStore.shelfCoverSnapshot(forBookID: item.bookID)
            // 表紙を指定している本は、並び順と関係が無い。
            guard snapshot.coverPageKey == nil, snapshot.chosenImage == nil else { continue }
            candidates.append(Candidate(
                bookID: item.bookID,
                isDocument: isPDFFile(item.bookID) || isEpubFile(item.bookID),
                snapshot: snapshot
            ))
        }
        // 済み印は**待ち行列へ積んだ時点で**立てる。積んだ抽出が終わる前にアプリを終えると
        // その本は古い表紙のまま残るが、そのために毎回の起動で全冊を判定し直すほうが高くつく。
        guard !candidates.isEmpty else {
            defaults.set(true, forKey: doneKey)
            return
        }
        let cachedPageList = cachedPageList
        pageOrderEvaluation = Task { [weak self] in
            // 判定はメインの外で(ページ一覧のキャッシュを引いて先頭を比べるだけ)。`Task.detached` は外側の取り消しを受け継がないので、
            // 取り消しを手で渡す(2026-10-11 の規約監査 ―― 以前は中の `Task.isCancelled` が効かず、止めても全冊ぶん判定し続けた)。
            let evaluation = Task.detached(priority: .utility) { () -> [String] in
                var affected: [String] = []
                for candidate in candidates {
                    if Task.isCancelled { return [] }
                    // PDF/EPUBはファイル自身のページ順なので、名前の照合で先頭は変わらない。
                    guard !candidate.isDocument else { continue }
                    guard let pages = await cachedPageList(candidate.bookID), !pages.isEmpty else {
                        affected.append(candidate.bookID)
                        continue
                    }
                    var before = candidate.snapshot
                    before.usesLegacyOrder = true
                    let after = candidate.snapshot
                    let oldFirst = CoverImageResolver.firstPage(of: pages, pageOrderSource: .fileName, snapshot: before)
                    let newFirst = CoverImageResolver.firstPage(of: pages, pageOrderSource: .fileName, snapshot: after)
                    if oldFirst?.sortKey != newFirst?.sortKey { affected.append(candidate.bookID) }
                }
                return affected
            }
            let affected = await withTaskCancellationHandler { await evaluation.value } onCancel: { evaluation.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.refreshCovers(forBookIDs: affected)
            self.defaults.set(true, forKey: doneKey)
        }
    }

    // MARK: - PDF の描き方を直したあとの一度きりの作り直し(2026-11-23)

    /// 表紙が PDF のページから作られうる本の表紙を、一度だけ作り直す。
    ///
    /// PDF のページの描き方(PageLoader.renderPDFPixels)が `/Rotate` と CropBox を見ていなかった(PDFPageGeometry のコメント)ので、
    /// `/Rotate 180` のページを表紙にした本は、保存してある表紙(CollectionCoverStore。キャッシュではなく、自然には作り直されない)が
    /// 天地逆のまま残っている。どの本が該当するかは PDF を開かないと分からないので、PDF を含みうる本をまとめて作り直す:
    /// PDF そのものの本と、ページ一覧のキャッシュに PDF のページ(BookLoader.pdfPages の id の `#pdf#`)が見えている本
    /// (フォルダ・書庫の中の PDF)。キャッシュの無い書庫・フォルダの本は分からないので飛ばす(その本は表紙を描き直したときに直る)。
    /// 利用者が用意した画像を表紙にしている本は PDF を描かないので飛ばす。
    ///
    /// 作り直しの間も古い表紙は出したまま(refreshCovers)。済み印は積んだ時点で立てる(refreshCoversForRetiredOrderSettingIfNeeded と同じ判断)。
    /// キーが `qooViewer.pref.` で始まらないのは migrateCoverStorageIfNeeded と同じ理由。
    static let pdfCoverRenderingFixDoneKey = "qooViewer.collections.pdfRotationCoverRefresh"

    func refreshPDFCoversForRenderingFixIfNeeded() {
        // テストの中で走る実物のアプリ(TEST_HOST)では何もしない(rememberChangeWhileDisabled と同じ条件)。開発機の Debug の保存データ
        // (本番の写し)の PDF の本を、テストの間に読みに行って表紙を描き直すことになる(2026-11-23、全体のテストの実行で実際に走った)。
        guard !(RuntimeEnvironment.isRunningTests && defaults.isApp) else { return }
        let doneKey = Self.pdfCoverRenderingFixDoneKey
        guard !(defaults.value(forKey: doneKey) as Bool? ?? false) else { return }
        struct Candidate: Sendable {
            let bookID: String
            let isPDF: Bool
        }
        var seen: Set<String> = []
        var candidates: [Candidate] = []
        for item in collectionStore.allItems() where item.coverState == .ready {
            guard seen.insert(item.bookID).inserted else { continue }
            guard layoutStore.shelfCoverSnapshot(forBookID: item.bookID).chosenImage == nil else { continue }
            // EPUB は PDF を含まない(画像だけの本)。
            guard !isEpubFile(item.bookID) else { continue }
            candidates.append(Candidate(bookID: item.bookID, isPDF: isPDFFile(item.bookID)))
        }
        guard !candidates.isEmpty else {
            defaults.set(true, forKey: doneKey)
            return
        }
        let cachedPageList = cachedPageList
        pdfCoverEvaluation = Task { [weak self] in
            // 判定はメインの外で(ページ一覧のキャッシュを引くだけ。refreshCoversForRetiredOrderSettingIfNeeded と同じ形で、取り消しを手で渡す)。
            let evaluation = Task.detached(priority: .utility) { () -> [String] in
                var affected: [String] = []
                for candidate in candidates {
                    if Task.isCancelled { return [] }
                    if candidate.isPDF {
                        affected.append(candidate.bookID)
                        continue
                    }
                    guard let pages = await cachedPageList(candidate.bookID) else { continue }
                    if pages.contains(where: { $0.idSuffix?.contains("#pdf#") == true }) {
                        affected.append(candidate.bookID)
                    }
                }
                return affected
            }
            let affected = await withTaskCancellationHandler { await evaluation.value } onCancel: { evaluation.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.refreshCovers(forBookIDs: affected)
            self.defaults.set(true, forKey: doneKey)
        }
    }

    /// PDF の表紙の作り直しの判定が終わるまで待つ(**テストのための口**)。
    func settlePDFCoverEvaluation() async {
        await pdfCoverEvaluation?.value
    }

    /// 表紙を出したまま、これらの本のカバーを作り直す(refreshCoversForRetiredOrderSettingIfNeededのコメント)。
    private func refreshCovers(forBookIDs bookIDs: [String]) {
        var items: [CollectionItemRow] = []
        for bookID in bookIDs {
            for item in collectionStore.items(forBookID: bookID) where item.coverState == .ready {
                if inFlightItemIDs.contains(item.id) || resolvingItemIDs.contains(item.id) {
                    redoAfterExtraction.insert(item.id)
                } else {
                    items.append(item)
                }
            }
        }
        enqueue(items)
    }

    /// 撤去した並び順の設定の後始末の判定が終わるまで待つ(**テストのための口**)。
    func settlePageOrderEvaluation() async {
        await pageOrderEvaluation?.value
    }

    // MARK: - カバー画像と表紙の分離(2026-09-11の一度きりの移行)

    /// 分離前に「カバー画像」として保存されていた指定を、コレクション表紙へ引き取る
    /// (LayoutStore.migrateCoverSeparationのコメントに、何をどちらへ寄せるかを書いてある)。
    ///
    /// ■ 抽出はし直さない
    /// 外部ファイル指定だった本の表紙の元画像として渡すのは、**その本の
    /// `CollectionCovers/<itemID>.jpg`そのもの** ―― 分離前から棚に出ていた絵だ。元ファイルは
    /// 実測で131冊すべて失われており、この768pxのJPEGがその絵の最後の1枚になっている。
    /// 焼き直さずにバイトのまま保管庫へ複製し(CollectionCoverSourceStore.storeCopy)、
    /// `CollectionCovers`側には指一本触れない ―― 棚の見え方は1枚も変わらず、JPEGの世代も
    /// 増えない。
    ///
    /// ■ 取りこぼしたら次の起動でやり直す
    /// まだ抽出できていない(`.pending`)本は複製元が無い。その1冊のために移行全体を諦めるのは
    /// もったいないので、**1冊でも取りこぼしたときだけ**済み印を立てずに戻る(既に引き取った
    /// 本は`hasShelfCoverOverride`で飛ばされるので、やり直しても二重には入らない)。
    ///
    /// キーが`qooViewer.pref.`で始まらないのはmigrateCoverStorageIfNeededと同じ理由
    /// (環境設定の「初期設定に戻す」で消えると、移行がもう一度走ってしまう)。
    ///
    /// 絵を写すのはメインの外(2026-12-17 まではメインで同期に写していた ―― 計画 docs/plans/fs-commonization-plan-2026-12-17.md の
    /// 表 2 の 6)。引き取る本ごとの候補(その本の登録の表紙)をメインで集め、写してから行を書き換える。
    ///
    /// 写している間にその本の表紙を指定されると、行の書き換えはその本を飛ばし、写した絵は保管庫に残る。範囲外(2026-12-18 のレビュー、
    /// docs/plans/branch-review-triage-2026-12-18.md の A): 次の起動の `CollectionCoverSourceStore.sweepOrphans` が参照の無い写しを
    /// 隔離して 30 日後に消す。
    private func migrateShelfCoverSeparation() async {
        let key = Self.shelfCoverSeparationKey
        let sourceStore = layoutStore.coverSourceStore
        let candidates = Dictionary(
            (layoutStore.booksAwaitingShelfCoverSeparation() ?? []).map { bookID in
                (bookID, collectionStore.items(forBookID: bookID).map { coverStore.document(for: $0.id) })
            }, uniquingKeysWith: { first, _ in first })
        let stored = await FileSystem.run { access in
            // 本ごとに、写せた最初の候補(取っ手は閉包へ持ち出せないので、遅延の compactMap ではなく素の繰り返しで)。
            var stored: [String: String] = [:]
            for (bookID, sources) in candidates {
                for source in sources {
                    if let name = try? sourceStore.storeCopy(of: source, access: access) {
                        stored[bookID] = name
                        break
                    }
                }
            }
            return stored
        }
        var didSkip = false
        let result = layoutStore.migrateCoverSeparation { bookID in
            if let storedName = stored[bookID] { return storedName }
            didSkip = true
            return nil
        }
        // 行のフェッチ・保存に失敗したときも済み印を立てない(LayoutStore.migrateCoverSeparationの
        // 戻り値のコメント参照)。
        if !didSkip, result.completed {
            defaults.set(true, forKey: key)
        }
        if result.images + result.pages > 0 || didSkip || !result.completed {
            NSLog(
                "%@",
                "qooViewer: shelf cover separation migrated images=\(result.images) "
                    + "pages=\(result.pages) skipped=\(didSkip) completed=\(result.completed)"
            )
        }
    }

    /// 分離の移行の済み印。
    private static let shelfCoverSeparationKey = "qooViewer.collections.shelfCoverSeparation"

    // MARK: - 保存の仕方が変わったときの一度きりの作り直し

    /// 保存してあるカバーの**作り方**が変わったときに、全件を抽出し直す。
    ///
    /// この起動で必要なのは第2世代への移行 ―― 第1世代は抽出の時点で2:3へ切ってJPEGを保存して
    /// いた(CoverImageResolver.cropped(_:to:anchor:)のコメント参照)。そのまま残すと、
    /// 1:1のライブラリで「一度2:3に切られた画像をさらに正方形へ切る」ことになり、横が二重に
    /// 失われる。世代番号をUserDefaultsに持ち、上がっていたら1回だけ`.pending`へ戻す。
    ///
    /// `qooViewer.pref.`で始まらないキーにしてあるのは、環境設定の「初期設定に戻す」で
    /// 消えないようにするため ―― 消えると起動のたびに全件を抽出し直してしまう
    /// (WelcomeLibraryStateのキーと同じ判断)。
    private func migrateCoverStorageIfNeeded() {
        let key = "qooViewer.collections.coverStorageGeneration"
        guard (defaults.value(forKey: key) as Int? ?? 0) < Self.coverStorageGeneration else { return }
        defaults.set(Self.coverStorageGeneration, forKey: key)
        // save()と通知は1回だけ(CollectionStore.markAllCoversPendingのコメント参照)。
        collectionStore.markAllCoversPending()
    }
}
