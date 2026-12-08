import Foundation
import SwiftData
import AppKit
import Combine

/// ライブラリ(BookLibrary)・コレクション(BookCollection)・その中の本(CollectionItem)の
/// 永続化と操作をまとめて担当する(改善要望5)。当時のお気に入りのストア(2026-10-24 に機能ごと削除)と同じ作り・
/// 同じ約束事で書いた。
///
/// ■ お気に入りのストアとの違い(当時)
/// - **メニューバーに出ない。** そのためMenuBarMenuGate/MenuBarMenuRefresherには一切関わらない
///   (`AppStores.allObjectWillChangePublishers`にも足さない)。当時のお気に入りの@Publishedが
///   メニュー全体を作り直していた轍を踏まないため(AppStoresの型コメント参照)。
/// - 並び順(ItemSortOption)はこのストアが持たない。ウェルカム画面の状態
///   (WelcomeLibraryState)が持ち、`collections(inLibraryID:sort:)`/`items(inCollectionID:sort:)`へ都度渡す。
///   例外は「常に先頭/末尾に表示するコレクション」で、これはウインドウごとの見え方ではなく
///   棚そのものの決めごとなのでDB(BookLibrary)に持つ(全ウインドウ共通。setPinnedCollection)。
/// - 件数・階層の上限は無い(ライブラリ → コレクション → 本の2段で固定)。
///
/// ■ SwiftDataの約束事(docs/06・CLAUDE.md)
/// - `#Predicate`での絞り込みフェッチは使わない。絞り込み無しで全件取得してSwift側で振り分ける
///   (LayoutStore.settingsRow(forBookID:)のコメント参照。絞り込みフェッチが誤って
///   0件を返す事象を踏んでいる)。
/// - `@Attribute(.unique)`は付けない。一意性はこのストアが登録前に確認して保証する。
/// - insert/deleteのたびに全件フェッチのキャッシュを捨てる(invalidateLookupCaches)。
@MainActor
final class CollectionStore: ObservableObject {
    /// 帯に並ぶライブラリ(sortOrder順)。値の写し(2026-12-08、保存データの読み書きの共通化の段 5e ―― 行は窓口の中だけ。書いたら `reload()` が
    /// 写し直して知らせる)。
    @Published private(set) var libraries: [BookLibraryValue] = []

    /// 本が「いまどうなっているか」のキャッシュ(CollectionItem.id -> BookLocation)。
    /// 確認そのものはメインアクターの外で行い、表示側はこの辞書を読むだけ。
    ///
    /// 以前は Bool(あるか無いか)だった。**消してよいかの判断には理由が要る**ので
    /// `BookLocation`に変えてある(あちらの型コメント参照)。淡く描くだけの用途は
    /// `cachedFileExists(forItemID:)`がそのまま担う。
    @Published private(set) var locationByItemID: [UUID: BookLocation] = [:] {
        // 左ペインの印の覚え(needsSyncAttention)は、本の様子が変わったら作り直す。
        didSet { syncAttentionCache = nil }
    }

    /// 本のファイル/フォルダの作成日・変更日のキャッシュ(CollectionItem.id -> 日付)。並び順
    /// 「作成日」「変更日」の鍵(ユーザー要望 2026-09-13。BookFileDatesの型コメント)。
    /// 実体確認と同じ契機・同じ`Task.detached`で読み、表示側は辞書を読むだけ。
    /// まだ読めていない本(実体が見つからない本を含む)は辞書に無い。
    @Published private(set) var fileDatesByItemID: [UUID: BookFileDates] = [:] {
        didSet { fileDatesRevision &+= 1 }
    }
    /// `fileDatesByItemID` を差し替えた回数(並べた一覧の控え `itemsMemo` の鍵。日付順の並びが変わる)。
    private var fileDatesRevision: UInt64 = 0

    /// 「ライブラリ/コレクション/本のどれかが変わった」ことだけを表す通し番号
    /// (saveAndNotifyのコメント参照)。値そのものは誰も読まない。
    @Published private(set) var revision: UInt64 = 0

    /// 保存先の部品(SwiftData ―― 全件の読み出しと、保存の失敗の記録。2026-12-07、保存データの読み書きの共通化の段 1)。
    /// 以前はここの保存がすべて `try?` で、失敗が黙って捨てられていた(仕様の V3)。
    private let storage: SwiftDataStorage
    private var modelContext: ModelContext { storage.context }
    /// 直近の保存が失敗したときの文(`SwiftDataStorage.lastSaveErrorMessage`。画面には出さない)。
    var lastSaveErrorMessage: String? { storage.lastSaveErrorMessage }
    /// ファイル・フォルダの同定の記録(2026-12-06、計画の段 2)。本の実体の確かめ(`scheduleExistenceRefresh`)は、この表の判定
    /// (`FileRecordStore.scheduleJudgement`)を通す。登録した本は記録を必ず持つ(`insertItems` が作り、無ければ行から写す)。
    let fileRecords: FileRecordStore
    /// カバー画像(ディスク上のJPEG)の保管庫。**書き込み・削除はこのストアが受け持つ**が、
    /// 読み出しはグリッドのセル(CollectionCoverThumbnail)が直接行うため公開している
    /// (`image(for:maxPixelSize:)`はnonisolatedで、actorの上を通らない)。
    let coverStore: CollectionCoverStore
    /// 焼いた札の絵(ディスク上のJPEG + メモリキャッシュ)の保管庫。カバーと同じく、
    /// 捨てるのはこのストアの仕事で、読み出しは札(CollectionTile)が直接行う。
    let tileStore: CollectionTileImageStore
    /// 本のタイトルを求める役(BookTitleResolver)。並び順「タイトル」の鍵をここで作る
    /// (ユーザー要望 2026-09-10)。カバーの下のキャプションも同じものを読むため公開している
    /// ―― 並べ替えと表示で別の関数を通すと、並びと見えている文字が食い違いうる。
    let titleResolver: BookTitleResolver

    /// 絞り込み無し全件フェッチの結果のキャッシュ。
    /// このストアが3つのモデルの唯一の書き込み口であるため、insert/deleteのたびに捨てておけば
    /// 毎回フェッチした場合と同じ結果になる。
    private var cachedLibraries: [BookLibrary]?
    private var cachedCollections: [BookCollection]?
    /// id → コレクションの行(2026-12-08、段 5e-C のレビュー R5eC-1 ―― id で受ける読み出しの口がサイドバー・札・サイドパネルの木で行ごとに
    /// 呼ばれ、毎回全件をたどると本体を組むたびにコレクションの数の 2 乗になった。`cachedCollections` と同じ寿命 ―― `invalidateLookupCaches` で捨てる)。
    private var cachedCollectionsByID: [UUID: BookCollection]?
    private var cachedItems: [CollectionItem]?
    /// 上の`cachedItems`をbookIDで引けるようにした索引。**cachedItemsと必ず一緒に捨てる。**
    ///
    /// 本1冊ぶんを引くたびに全件を線形に舐めていた(items(forBookID:)・membershipCount・
    /// 当時の anyBookmarkData)。「保存データの削除」ウインドウは知っている本の数だけこれを呼ぶので、
    /// 知っている本 × 登録件数の比較がメインアクター上で走り、削除のたびに繰り返されていた
    /// (監査で指摘 2026-09-13)。
    private var cachedItemsByBookID: [String: [CollectionItem]]?
    /// 上の`cachedItems`をidで引けるようにした索引(2026-09-25 の監査。`item(withID:)`は抽出 1 冊ごとに数回呼ばれ、
    /// そのたびに全件を線形に舐めていた)。**cachedItemsと必ず一緒に捨てる。** idは行の生涯変わらないので、bookIDの
    /// 書き換え(付け替え)では捨てなくてよい。
    private var cachedItemsByID: [UUID: CollectionItem]?
    /// id → 本の値(2026-12-08、段 5e-I ―― 段 5e の決定 1)。行から値を作るのはここで 1 冊につき 1 回(並べた一覧の控え `itemsMemo`・`leadingItemsMemo`
    /// も値の並びを持ち、作るときにこの索引から引く)。表紙の結果(`setCoverReady`・`setCoverStatus` の結果)は並びを変えないので控えを捨てず、索引と控えの
    /// その 1 冊を差し替える(`replaceInMemos`。並べ直さない ―― 監査 B8 のまま)。ほかの書き込みは並びの番号を進めるときにまとめて捨てる
    /// (`advanceItemOrderRevision`)。引いたものだけを入れる(全件を一度に作らない)。
    private var itemValueIndex: [UUID: CollectionItemValue] = [:]
    /// 行ごとの id と本のパス(正規化したもの)の値の写し。**`cachedItemsByBookID` と必ず一緒に捨てる**(付け替えで `bookID` が
    /// 変わると捨てられる)。実体の確かめの準備が、アプリへ切り替えるたびに全行の属性を読み直さないため ―― SwiftData の属性の
    /// 読み出しは重く、2 万冊でメインアクターを約 400 ms 塞いだ(2026-12-06、メモリの main-thread-cost-check-per-function)。
    private var cachedItemPaths: [(id: UUID, path: String)]?

    /// 同定の記録の判定が済んだ知らせの購読(`FileRecordStore.judgementFinished`)。
    private var judgementFinishedSubscription: AnyCancellable?
    private var isRefreshingExistence = false
    /// 走っている確かめが、判定の答え(`statusByPath`)をもう読んだか(`handleJudgementFinished`)。
    private var existenceRefreshHasReadStatuses = false
    private var needsAnotherExistenceRefresh = false
    /// もう 1 回の確かめで判定も頼むか(判定を頼む予約が来たときだけ true)。判定の回が終わったことによる組み直し
    /// (`handleJudgementFinished`)は、出ている答えから組み直すだけでよい ―― 以前はもう 1 回のたびに全冊の判定を頼み直していた
    /// (2026-12-07、PR #5 のレビュー)。
    private var anotherExistenceRefreshJudges = false
    /// 走っている存在確認(settleExistenceRefreshが待つためだけに持つ)。
    private var existenceRefreshTask: Task<Void, Never>?

    /// ライブラリ機能が有効か(環境設定「ライブラリを有効にする」。AppStores.applyLibraryFeature)。OFFの間は**実体の存在確認を走らせない**
    /// ―― 登録した全冊のブックマーク解決と stat で、契機(起動・アクティブ化・ボリュームの着脱)のたびに走る、このストアでいちばん
    /// 重い仕事。全件フェッチ(`allItems`)もここが最初に引くので、OFFで起動すれば登録した本の行はメモリに載らない。
    /// 読み書きの口はそのまま働く(保存データの読み込み・削除、アプリ自身が移した本の付け替えは、機能がOFFでもデータを正しく保つ)。
    private(set) var isLibraryFeatureEnabled: Bool

    /// - Parameter isLibraryFeatureEnabled: 起動時の値。false なら init での存在確認もしない(`setLibraryFeatureEnabled(true)` で動き出す)。
    init(
        modelContext: ModelContext, fileRecords: FileRecordStore, coverStore: CollectionCoverStore,
        tileStore: CollectionTileImageStore, titleResolver: BookTitleResolver,
        isLibraryFeatureEnabled: Bool = true
    ) {
        self.isLibraryFeatureEnabled = isLibraryFeatureEnabled
        self.storage = SwiftDataStorage(context: modelContext, ownerName: "CollectionStore")
        self.fileRecords = fileRecords
        self.coverStore = coverStore
        self.tileStore = tileStore
        self.titleResolver = titleResolver
        reload()

        // 実体の存在確認は重いので、描画のたびではなく「古くなっている可能性が生まれたとき」に
        // だけ非同期で行う。
        scheduleExistenceRefresh()
        // アプリへ切り替えた・ボリュームを着脱した・起動、の確かめは、同定の記録の判定が全部の記録について行う
        // (`FileRecordStore.startAutomaticJudgement`。2026-12-06、段 3d)。以前はこのストアが自分で通知を受けて、コレクションの本の
        // 分だけ判定を頼んでいた ―― 全部の判定と別に頼むと同じ本を 2 度確かめる。判定が済んだら、その答えから組み直す。
        judgementFinishedSubscription = fileRecords.judgementFinished.sink { [weak self] in
            MainActor.assumeIsolated { self?.handleJudgementFinished() }
        }
    }

    /// 判定が済んだ(`judgementFinished`)。確かめの最中で、まだ答えを読んでいなければ何もしない(その確かめが、待ち終えてから
    /// 読む)。もう読んだ後なら、終わってからもう 1 回。
    private func handleJudgementFinished() {
        guard isLibraryFeatureEnabled, !didRelease else { return }
        if isRefreshingExistence {
            if existenceRefreshHasReadStatuses { needsAnotherExistenceRefresh = true }
            return
        }
        scheduleExistenceRefresh(judges: false)
    }

    /// このストアが張った購読を外す。**テストのための口**(BookmarkStore.releaseResourcesと
    /// 同じ理由・同じ形。deinitでは間に合わない ―― 解放がメインスレッド以外で始まると
    /// 通知の処理と重なる)。
    func releaseResources() {
        judgementFinishedSubscription = nil
        // 走っている実体の確認は捨て、以後は予約も受けない(確認の後ろの仕事が、閉じた後のストアを読みに行かないように。テストで、
        // 閉じた後に終わった確認がコンテナの無い文脈を読んで落ちた)。
        didRelease = true
        existenceRefreshTask?.cancel()
        // 控えた行も手放す(閉じた後は allItems などが空を返す ―― 控えから閉じたコンテナの行を渡さない)。
        invalidateLookupCaches()
    }
    /// `releaseResources()` を通ったか(**テストのための口**)。
    private var didRelease = false

    // MARK: - 読み込み

    /// ライブラリ一覧を読み込み直す。コレクション・本はリレーションシップ経由でその都度取れる
    /// ため、ここでは読まない。**必ず最後にensureDefaultLibrary()を通す**ので、このストアを
    /// 作った時点でライブラリは必ず1つ以上ある。
    func reload() {
        invalidateLookupCaches()
        libraries = Self.orderedLibraries(allLibraries()).map(\.value)
        ensureDefaultLibrary()
    }

    /// 帯の並び(`sortOrder` の順)。**番号が同じものどうしは作った順、さらに id で決める**(2026-10-04 の監査 H-14)。以前は番号だけで
    /// 並べ、同じ番号どうしの前後が取得の順任せで、起動のたびに入れ替わりえた(番号が重なる経路は作成・取り消しで塞いだが、既に
    /// 重なっている保存データもある)。
    private static func orderedLibraries(_ libraries: [BookLibrary]) -> [BookLibrary] {
        libraries.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func invalidateLookupCaches() {
        syncAttentionCache = nil
        advanceItemOrderRevision()
        cachedLibraries = nil
        cachedCollections = nil
        cachedCollectionsByID = nil
        cachedItems = nil
        cachedItemsByBookID = nil
        cachedItemPaths = nil
        cachedItemsByID = nil
    }

    /// 並び・出し入れが変わった(`itemOrderRevision` を進める)。古い番号の控えはその場で捨てる(2026-10-25 のリークの点検)。
    /// 控えはどれも読むときに番号を見て捨て直すので答えは変わらないが、以前は次に読まれるまで ―― ホームが出ていない間ずっと ――
    /// 消した行(CollectionItem・BookCollection)への参照を持ち続けた。
    private func advanceItemOrderRevision() {
        itemOrderRevision &+= 1
        itemValueIndex.removeAll()
        leadingItemsMemo.removeAll()
        itemsMemo.removeAll()
        collectionsMemo.removeAll()
        itemCountMemo.removeAll()
        registeredBookIDsMemo = nil
    }

    private func allLibraries() -> [BookLibrary] {
        if let cachedLibraries { return cachedLibraries }
        // 閉じた後のストアは何も持たない(下の 2 つも同じ。releaseResources の後に終わった仕事が、コンテナの無い文脈を読んで落ちない
        // ように ―― テストで、閉じた後に書き終えた表紙の抽出が `item(withID:)` から読んで落ちた。2026-12-06)。
        guard !didRelease else { return [] }
        let fetched = storage.all(BookLibrary.self)
        cachedLibraries = fetched
        return fetched
    }

    private func allCollections() -> [BookCollection] {
        if let cachedCollections { return cachedCollections }
        guard !didRelease else { return [] }
        let fetched = storage.all(BookCollection.self)
        cachedCollections = fetched
        return fetched
    }

    /// 表紙の結果を書いた本の値を、索引と並べた一覧の控えの中で差し替える(段 5e の決定 1 ―― 控えは捨てない。並べ直さない)。
    /// 控えの数だけ並びを見る(id の比べだけで、行の属性は読まない)。
    private func replaceInMemos(_ value: CollectionItemValue) {
        itemValueIndex[value.id] = value
        for (key, entry) in leadingItemsMemo {
            guard let index = entry.items.firstIndex(where: { $0.id == value.id }) else { continue }
            leadingItemsMemo[key]?.items[index] = value
        }
        for (key, values) in itemsMemo {
            guard let index = values.firstIndex(where: { $0.id == value.id }) else { continue }
            itemsMemo[key]?[index] = value
        }
    }

    /// 本の値を作った回数(**テストのための口** ―― 段 5e-I のレビュー R5eI-1。表紙の結果の後の描き直しで全冊ぶん作り直さないことを数で確かめる)。
    private(set) var itemValueBuildCount = 0

    /// 行の値(索引から ―― 段 5e の決定 1。無ければ作って入れる)。
    private func itemValue(_ row: CollectionItem) -> CollectionItemValue {
        if let value = itemValueIndex[row.id] { return value }
        itemValueBuildCount += 1
        let value = row.value
        itemValueIndex[row.id] = value
        return value
    }

    /// 登録してあるすべての本の値(全コレクション横断。段 5e-I)。
    func allItems() -> [CollectionItemValue] {
        allItemRows().map(itemValue)
    }

    /// 登録してあるすべての本(全コレクション横断)の行(窓口の中だけ ―― 段 5e-I)。
    private func allItemRows() -> [CollectionItem] {
        if let cachedItems { return cachedItems }
        guard !didRelease else { return [] }
        let fetched = storage.all(CollectionItem.self)
        cachedItems = fetched
        return fetched
    }

    /// bookID → その本の登録(全コレクション横断)。cachedItemsByBookIDのコメント参照。
    private func itemsByBookID() -> [String: [CollectionItem]] {
        if let cachedItemsByBookID { return cachedItemsByBookID }
        let index = Dictionary(grouping: allItemRows(), by: \.bookID)
        cachedItemsByBookID = index
        return index
    }

    /// ライブラリが1つも無ければ既定のものを1つ作る。ウェルカム画面の帯は「必ず1つ以上」を
    /// 前提に描く(空の帯には何も選べず、コレクションの作り先も無い)。
    func ensureDefaultLibrary() {
        guard allLibraries().isEmpty else { return }
        // 名前は持たせるが、表示には使わない(BookLibrary.usesDefaultNameのコメント参照)。
        let library = BookLibrary(
            name: BookLibraryNames.defaultName(language: AppLanguage.currentLocale),
            sortOrder: 0, usesDefaultName: true
        )
        modelContext.insert(library)
        invalidateLookupCaches()
        storage.save("ensureDefaultLibrary()")
        libraries = [library.value]
    }

    // 名前が既定名と同じ行を既定のグループとして「拾い直す」処理(adoptDefaultLibraryName)は、2026-12-06 に外した(利用者の判断):
    // 既定かどうかの印(`usesDefaultName`)が無かった頃の保存データのためのもので、いまの保存データには印が付いている。既定名を
    // 「コレクショングループ」に変えた後で拾われるのは、利用者が自分で付けた名前だけ(既定のグループの名前を変えていた人の
    // 「コレクショングループ」というグループが、既定のグループに変わり、名前が表示言語で変わった ―― コードレビュー)。

    /// **既定のグループが塞いでいる名前を、ほかのグループが名乗っていたら番号を付ける**(14 回目のコードレビュー): 既定名を
    /// 「コレクショングループ」に変える前から、その名前のグループを利用者が作っていた場合、更新後に同じ名前のグループが
    /// 2 つ並ぶ(左ペイン・メニュー・「グループへ移動」で見分けられない)。新しく作る・名前を変えるときは断っている名前。
    /// **起動時の掃除として 1 回だけ**(AppStores が `Dependencies.runsLaunchSweeps` のときに呼ぶ ―― テストホストのアプリが Debug の
    /// 保存データのグループの名前を書き換えない)。
    func renameGroupsClashingWithDefaultName() {
        guard allLibraries().contains(where: \.usesDefaultName) else { return }
        var didRename = false
        for library in allLibraries() where !library.usesDefaultName {
            let name = library.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard BookLibraryNames.allDefaultNames.contains(name) else { continue }
            var number = 2
            while hasLibraryNamed("\(name) \(number)") { number += 1 }
            library.name = "\(name) \(number)"
            didRename = true
        }
        guard didRename else { return }
        saveAndNotify()
        reload()
    }

    // MARK: - 読み取り

    /// このライブラリのコレクション(指定した並び順)。**常に先頭/末尾に表示する指定**が
    /// あればそれを外へ出す(pinned(_:in:)参照)。
    ///
    /// - Parameter applyingPins: falseにすると指定を無視して純粋な並び順で返す。JSONの書き出し
    ///   だけが使う ―― あちらは「追加日時の昇順で固定」して差分を取りやすくするための並びで、
    ///   画面の見え方とは別物(exportCollections参照)。
    func collections(
        inLibraryID libraryID: UUID, sort: ItemSortOption, applyingPins: Bool = true
    ) -> [BookCollectionValue] {
        guard let library = libraryRow(withID: libraryID) else { return [] }
        return collections(in: library, sort: sort, applyingPins: applyingPins).map(\.value)
    }

    /// 行から(窓口の中だけ ―― 段 5e)。
    private func collections(
        in library: BookLibrary, sort: ItemSortOption, applyingPins: Bool = true
    ) -> [BookCollection] {
        let sorted = sorted(library.collections, sort: sort)
        return applyingPins ? pinned(sorted, in: library) : sorted
    }

    /// 「常に先頭に表示」に指定されているコレクション(指定なし・指した先が既に無いときはnil)。
    ///
    /// **idから毎回引き直す。**指した先が削除された/別のライブラリへ移されたときに、
    /// 引けない = 指定なしとして静かに戻るようにするため(BookLibrary.pinnedFirstCollectionID
    /// のコメント参照)。
    func pinnedFirstCollection(inLibraryID libraryID: UUID) -> BookCollectionValue? {
        libraryRow(withID: libraryID).flatMap { pinnedFirstCollection(in: $0) }?.value
    }

    /// 「常に末尾に表示」に指定されているコレクション(同上 ―― 段 5e)。
    func pinnedLastCollection(inLibraryID libraryID: UUID) -> BookCollectionValue? {
        libraryRow(withID: libraryID).flatMap { pinnedLastCollection(in: $0) }?.value
    }

    private func pinnedFirstCollection(in library: BookLibrary) -> BookCollection? {
        collection(withID: library.pinnedFirstCollectionID, in: library)
    }

    /// 「常に末尾に表示」に指定されているコレクション(同上)。
    private func pinnedLastCollection(in library: BookLibrary) -> BookCollection? {
        collection(withID: library.pinnedLastCollectionID, in: library)
    }

    private func collection(withID id: UUID?, in library: BookLibrary) -> BookCollection? {
        guard let id else { return nil }
        return library.collections.first { $0.id == id }
    }

    /// 常に先頭/末尾に表示するコレクションを決める(ユーザー要望 2026-09-10)。
    ///
    /// **先頭と末尾に同じコレクションは入れない。** 片方に指定したものをもう片方へ指定したら、
    /// 元の側は指定なしへ戻す ―― 「先頭かつ末尾」という置き場所の無い状態を作らないため
    /// (設定の面も候補から相手の選択を外すので、ここは二重の防御)。
    ///
    /// - Parameters:
    ///   - collectionID: 指定するコレクションの id。nilで指定なしへ戻す。
    ///   - atStart: trueなら先頭、falseなら末尾。
    ///   - libraryID: そのコレクションのグループの id(別のグループのコレクションは指定しない)。
    func setPinnedCollection(collectionID: UUID?, atStart: Bool, inLibraryID libraryID: UUID) {
        // id で受けて今の行を引く(段 5e、利用者の決定 ―― 古い写しの欄を読まない)。引けないコレクションは指定しない(nil は指定なしへ戻す)。
        guard let library = libraryRow(withID: libraryID) else { return }
        let collection = collectionID.flatMap { collectionRow(withID: $0) }
        guard collectionID == nil || collection != nil else { return }
        setPinnedCollection(collection, atStart: atStart, in: library)
    }

    private func setPinnedCollection(
        _ collection: BookCollection?, atStart: Bool, in library: BookLibrary
    ) {
        // 別のライブラリのコレクションは指定できない(設定の面はそのライブラリのぶんしか
        // 出さないので、ここも二重の防御)。
        guard collection == nil || collection?.library?.id == library.id else { return }
        let id = collection?.id
        if atStart {
            guard library.pinnedFirstCollectionID != id else { return }
            library.pinnedFirstCollectionID = id
            if id != nil, library.pinnedLastCollectionID == id {
                library.pinnedLastCollectionID = nil
            }
        } else {
            guard library.pinnedLastCollectionID != id else { return }
            library.pinnedLastCollectionID = id
            if id != nil, library.pinnedFirstCollectionID == id {
                library.pinnedFirstCollectionID = nil
            }
        }
        saveAndNotify()
        reload()
    }

    /// そのコレクションの本(**順不同** ―― 並べ替えない。bookID の集合を作る・数える所が使う。段 5e-C ―― 画面が行の対多 `items` を辿らずに
    /// 済むように)。
    func items(inCollectionID collectionID: UUID) -> [CollectionItemValue] {
        (collectionRow(withID: collectionID)?.items ?? []).map(itemValue)
    }

    /// そのコレクションの本のパス(順不同 ―― 自動登録の走査・保存データの読み込みが「もう入っているか」を見る。値を全冊ぶん作らない。
    /// 段 5e-I のレビュー R5eI-2)。
    func bookIDs(inCollectionID collectionID: UUID) -> [String] {
        (collectionRow(withID: collectionID)?.items ?? []).map(\.bookID)
    }

    /// このコレクションの本(指定した並び順)。「更新日時」の基準は本の追加日時(addedAt)で
    /// 解釈する ―― 本の行には「後から更新される」情報が無いため。
    ///
    /// 「名前」は登録した時点のファイル名(CollectionItem.title)、「タイトル」は書誌の
    /// タイトル(BookTitleResolver)で、この2つは別物。前者はDBの列を読むだけだが、後者は
    /// 未登録の本ではファイル名からの推測が走る(sortedByTitle参照)。
    func items(inCollectionID collectionID: UUID, sort: ItemSortOption) -> [CollectionItemValue] {
        (collectionRow(withID: collectionID).map { items(in: $0, sort: sort) } ?? []).map(itemValue)
    }

    private func items(in collection: BookCollection, sort: ItemSortOption) -> [CollectionItem] {
        sorted(collection.items, sort: sort)
    }

    /// このコレクションの本を並べたときの先頭 `limit` 冊(本棚の札が描く分)。答えは `items(inCollectionID:sort:)` の先頭と**必ず同じ**。
    ///
    /// ■ なぜ控えるのか(2026-09-27、表示の切り替えの監査)
    /// 本棚の札は 1 枚ごとに `items(inCollectionID:sort:)`(当時は `items(in:sort:)`)でコレクションの全冊を並べてから先頭の数冊だけを使っていた。並べ替えは数千冊の
    /// コレクションで 1 回数百ミリ秒かかり(`itemsMemo` のコメント)、本棚の body は表紙を 1 冊抽出するたび(`revision`)・ホームへ
    /// 戻って作り直すたびに組み直されるので、札の数だけ全冊の並べ替えが繰り返され、戻った直後の本棚がもたついていた。
    ///
    /// 並べ直しの答えを変えうるものは、本の出し入れ・名前・追加日時・付け替え(どれも `saveAndNotify` か
    /// `invalidateLookupCaches` を通る → `itemOrderRevision`)、日付(`fileDatesRevision`)、タイトル(`BookTitleResolver.stateToken`。
    /// タイトル順のときだけ)と並び順。**抽出の結果(`isCoverResult`)だけは並びを変えない**ので控えを残す ―― ここを捨てると
    /// 抽出 1 冊ごとに全札の並べ替えに戻る。上位 N 件だけを選ぶ方法にしなかったのは、同じ名前の本どうしの前後まで今の
    /// 全件の並べ替えと一致させるため(札の見た目を 1 冊も変えない)。
    func leadingItems(inCollectionID collectionID: UUID, sort: ItemSortOption, limit: Int) -> [CollectionItemValue] {
        collectionRow(withID: collectionID).map { leadingItems(in: $0, sort: sort, limit: limit) } ?? []
    }

    /// 控えは値の並びを持つ(2026-12-08、段 5e の決定 1 ―― 描き直しのたびに行から値を作り直さない。表紙の結果はその 1 冊を差し替える ――
    /// `replaceInMemos`。段 5e-I のレビュー R5eI-1)。
    private func leadingItems(in collection: BookCollection, sort: ItemSortOption, limit: Int) -> [CollectionItemValue] {
        let key = LeadingItemsMemoKey(collectionID: collection.id, sort: sort, limit: limit)
        let titleToken: String? = switch sort {
        case .titleAscending, .titleDescending: titleResolver.stateToken
        default: nil
        }
        if let memo = leadingItemsMemo[key], memo.itemOrderRevision == itemOrderRevision,
           memo.fileDatesRevision == fileDatesRevision, memo.titleToken == titleToken {
            return memo.items
        }
        // 古い控え(並びが変わった後のもの)は、消えた行を指していることがあるので持ち続けない。
        if leadingItemsMemoRevision != itemOrderRevision {
            leadingItemsMemo.removeAll()
            leadingItemsMemoRevision = itemOrderRevision
        }
        let result = Array(items(in: collection, sort: sort).prefix(limit)).map(itemValue)
        leadingItemsMemo[key] = LeadingItemsMemoEntry(
            itemOrderRevision: itemOrderRevision, fileDatesRevision: fileDatesRevision, titleToken: titleToken, items: result
        )
        return result
    }

    private struct LeadingItemsMemoKey: Hashable {
        let collectionID: UUID
        let sort: ItemSortOption
        let limit: Int
    }

    private struct LeadingItemsMemoEntry {
        let itemOrderRevision: UInt64
        let fileDatesRevision: UInt64
        let titleToken: String?
        var items: [CollectionItemValue]
    }

    /// 札の先頭の控え(`leadingItems`)。`itemsMemo` と違ってランループをまたいで持つ(控えの寿命は `itemOrderRevision`)。
    private var leadingItemsMemo: [LeadingItemsMemoKey: LeadingItemsMemoEntry] = [:]
    private var leadingItemsMemoRevision: UInt64 = 0
    /// 本の並びを変えうる変更の通し番号(`leadingItems`)。`revision` と違い、抽出の結果では進めない。publish しない。
    private var itemOrderRevision: UInt64 = 0

    // MARK: - 検索(ユーザー要望 2026-09-13)

    /// 検索に一致する本だけを、指定した並び順で。`query`がnilなら絞り込まない。
    ///
    /// **絞り込んでから並べる**(並べてから絞ると、「タイトル」順で一致しない本のぶんまで
    /// タイトルを求めることになる)。
    ///
    /// `keeping` の bookID の本は、検索に当たらなくても残す(インスペクタで直している本。直した題で検索から外れても、欄に焦点が
    /// ある間は一覧と選択に残す ―― `WelcomeLibraryState.bookKeptWhileEditing`。2026-10-04 のレビューの R2-2)。
    func items(
        inCollectionID collectionID: UUID, sort: ItemSortOption, matching query: LibrarySearchQuery?,
        keeping keptBookID: String? = nil
    ) -> [CollectionItemValue] {
        guard let collection = collectionRow(withID: collectionID) else { return [] }
        return items(in: collection, sort: sort, matching: query, keeping: keptBookID)
    }

    private func items(
        in collection: BookCollection, sort: ItemSortOption, matching query: LibrarySearchQuery?,
        keeping keptBookID: String? = nil
    ) -> [CollectionItemValue] {
        // 控えは値の並びを持つ(段 5e の決定 1 ―― 本体が 1 回の評価で 3〜4 回呼ぶので、そのたびに全冊の行から値を作らない。段 5e-I のレビュー
        // R5eI-1。表紙の結果はその 1 冊を差し替える ―― `replaceInMemos`)。
        // 同じ描き直しの中で何度も求められる(コレクションの中の一覧は body の中で見出し・件数・格子・マーキーの範囲・右クリックの
        // 対象のために 5〜6 回、選んだセルごとの右クリックメニューでも)ので、控えから返す(`itemsMemo` のコメント)。
        let kept = query == nil ? nil : keptBookID
        let key = ItemsMemoKey(
            collectionID: collection.id, sort: sort, terms: query?.terms, keptBookID: kept, itemOrderRevision: itemOrderRevision,
            fileDatesRevision: fileDatesRevision, titleToken: Self.usesTitles(sort: sort, query: query) ? titleResolver.stateToken : ""
        )
        if itemsMemoRevision != itemOrderRevision {
            itemsMemo.removeAll()
            itemsMemoRevision = itemOrderRevision
        }
        if let memoized = itemsMemo[key] { return memoized }
        let rows: [CollectionItem]
        if let query {
            rows = sorted(collection.items.filter { $0.bookID == kept || itemMatches($0, query: query) }, sort: sort)
        } else {
            rows = items(in: collection, sort: sort)
        }
        let result = rows.map(itemValue)
        rememberItems(result, for: key)
        return result
    }

    /// 並べた一覧の控え(2026-09-25 の監査)。
    ///
    /// コレクションの中の一覧は、`items(in:sort:matching:)` を 1 回の描き直しで 5〜6 回呼び、並べ替えは 1 回ごとに全冊の比較
    /// (名前順なら `localizedStandardCompare` と SwiftData の読み出し)をする。描き直しは表紙を 1 冊抽出するたび・選ぶたび・
    /// 検索の 1 文字ごとに起きるので、数千冊のコレクションではメインを 1 回あたり数百ミリ秒使っていた。
    ///
    /// 答えを変えうるものはすべて鍵に入れる: 中身・名前・追加日時・付け替え(`itemOrderRevision`。どれも `saveAndNotify` か
    /// `invalidateLookupCaches` を通る)、日付(`fileDatesRevision`)、タイトルと検索の文字列(`BookTitleResolver.stateToken`。
    /// タイトル順か検索中だけ ―― 名前順の並びはメタデータで変わらない)、並び順と検索語。
    ///
    /// **寿命は `itemOrderRevision`**(2026-10-05 の効率の監査 B8。札の先頭の控え `leadingItems` と同じ)。以前は鍵に `revision` を入れ、
    /// 控えを次のランループで捨てていた。`revision` は表紙を 1 冊抽出するたびにも進むので、選ぶ・矢印キー・表紙の大きさのスライダーの
    /// 1 コマ・抽出の 1 冊のたびに、数千冊のコレクションを全部並べ直していた(1 回数百ミリ秒)。抽出の結果(`isCoverResult`)は並びも
    /// 検索の当たりも変えない。並びが変わりうる変更の後は控えを全部捨てる(消えた行を指す控えを持ち続けない)。検索語ごとに増えるので
    /// 数に上限を設ける。
    private struct ItemsMemoKey: Hashable {
        let collectionID: UUID
        let sort: ItemSortOption
        let terms: [String]?
        let keptBookID: String?
        let itemOrderRevision: UInt64
        let fileDatesRevision: UInt64
        let titleToken: String
    }
    private var itemsMemo: [ItemsMemoKey: [CollectionItemValue]] = [:]
    private var itemsMemoRevision: UInt64 = 0
    private static let itemsMemoLimit = 16

    private func rememberItems(_ items: [CollectionItemValue], for key: ItemsMemoKey) {
        if itemsMemo.count >= Self.itemsMemoLimit { itemsMemo.removeAll() }
        itemsMemo[key] = items
    }

    /// 並び・検索の当たりがタイトル(`BookTitleResolver`)で変わるか。
    private static func usesTitles(sort: ItemSortOption, query: LibrarySearchQuery?) -> Bool {
        if query != nil { return true }
        switch sort {
        case .titleAscending, .titleDescending: return true
        default: return false
        }
    }

    /// 検索に一致するコレクションだけを、指定した並び順で(常に先頭/末尾の指定も効かせる)。
    ///
    /// 一致するのは、**コレクションの名前**が一致するもの、または**中に一致する本がある**もの
    /// (本の名前・メタデータ。BookTitleResolver.searchableText参照)。
    func collections(
        inLibraryID libraryID: UUID, sort: ItemSortOption, matching query: LibrarySearchQuery?
    ) -> [BookCollectionValue] {
        guard let library = libraryRow(withID: libraryID) else { return [] }
        // 値の写しは、控えた行の一覧から毎回作る(コレクションの数だけ。名前などの欄の変更はどれも並びの番号を進めて控えを捨てる ――
        // 表紙の結果だけが捨てないが、コレクションの欄は変えない)。
        return collections(in: library, sort: sort, matching: query).map(\.value)
    }

    private func collections(
        in library: BookLibrary, sort: ItemSortOption, matching query: LibrarySearchQuery?
    ) -> [BookCollection] {
        // 本棚の body は 1 回の描き直しでこれを 7 回前後呼び(見出し・件数・すべて選択・格子・マーキー・右クリックの相手)、検索中は
        // 名前の当たらないコレクションの全冊を照らす。`items(in:sort:matching:)` と同じ寿命で控える(2026-10-05 の効率の監査 B8)。
        let key = CollectionsMemoKey(
            libraryID: library.id, sort: sort, terms: query?.terms, itemOrderRevision: itemOrderRevision,
            titleToken: query == nil ? "" : titleResolver.stateToken
        )
        if collectionsMemoRevision != itemOrderRevision {
            collectionsMemo.removeAll()
            collectionsMemoRevision = itemOrderRevision
        }
        if let memoized = collectionsMemo[key] { return memoized }
        let all = collections(in: library, sort: sort)
        let result = query.map { query in
            all.filter { collection in
                query.matches(normalized: LibrarySearchQuery.normalized(collection.name))
                    || containsItem(in: collection, matching: query)
            }
        } ?? all
        if collectionsMemo.count >= Self.itemsMemoLimit { collectionsMemo.removeAll() }
        collectionsMemo[key] = result
        return result
    }

    /// `collections(in:sort:matching:)` の控えの鍵(`ItemsMemoKey` と同じ考え方。名前・並び・先頭/末尾の指定・出し入れはどれも
    /// `itemOrderRevision` を進める)。
    private struct CollectionsMemoKey: Hashable {
        let libraryID: UUID
        let sort: ItemSortOption
        let terms: [String]?
        let itemOrderRevision: UInt64
        let titleToken: String
    }
    private var collectionsMemo: [CollectionsMemoKey: [BookCollection]] = [:]
    private var collectionsMemoRevision: UInt64 = 0

    /// コレクションの冊数(札・見出し・インスペクタ)。`collection.items.count` は対多の関連を丸ごと読み出すので、出し入れの
    /// 番号(`itemOrderRevision`)が同じ間は控える(2026-10-05 の効率の監査 B8)。
    func itemCount(inCollectionID collectionID: UUID) -> Int {
        collectionRow(withID: collectionID).map { itemCount(in: $0) } ?? 0
    }

    private func itemCount(in collection: BookCollection) -> Int {
        if itemCountMemoRevision != itemOrderRevision {
            itemCountMemo.removeAll()
            itemCountMemoRevision = itemOrderRevision
        }
        if let count = itemCountMemo[collection.id] { return count }
        let count = collection.items.count
        itemCountMemo[collection.id] = count
        return count
    }
    private var itemCountMemo: [UUID: Int] = [:]
    private var itemCountMemoRevision: UInt64 = 0

    /// このコレクションの中に、検索に一致する本が1冊でもあるか。
    ///
    /// 絞り込んだ一覧からコレクションを開くとき、検索を残すかどうかをこれで決める
    /// (WelcomeLibraryState.searchTextのコメント参照)。
    func containsItem(inCollectionID collectionID: UUID, matching query: LibrarySearchQuery) -> Bool {
        collectionRow(withID: collectionID).map { containsItem(in: $0, matching: query) } ?? false
    }

    private func containsItem(in collection: BookCollection, matching query: LibrarySearchQuery) -> Bool {
        collection.items.contains { itemMatches($0, query: query) }
    }

    private func itemMatches(_ item: CollectionItem, query: LibrarySearchQuery) -> Bool {
        query.matches(normalized: titleResolver.searchableText(forBookID: item.bookID))
    }

    /// これらのコレクションを指している「常に先頭/末尾」の指定を、すべてのライブラリから外す。
    /// **削除・別のライブラリへの移動の前に呼ぶ**(保存は呼び出し側のsaveAndNotifyに乗せる)。
    ///
    /// 引く側(pinnedFirstCollection)はどのみち`library.collections`の中からしか探さないので、
    /// これを呼ばなくても表示は正しい。それでも消しておくのは、設定の面に「指定なし」以外の
    /// 何かが残らないようにするためと、移したコレクションを元のライブラリへ戻したときに
    /// 固定が勝手に復活しないようにするため。
    private func clearPins(referencing collectionIDs: Set<UUID>) {
        guard !collectionIDs.isEmpty else { return }
        for library in allLibraries() {
            if let id = library.pinnedFirstCollectionID, collectionIDs.contains(id) {
                library.pinnedFirstCollectionID = nil
            }
            if let id = library.pinnedLastCollectionID, collectionIDs.contains(id) {
                library.pinnedLastCollectionID = nil
            }
        }
    }

    /// そのグループの値(写し ―― 段 5e)。
    func library(withID id: UUID) -> BookLibraryValue? {
        libraryRow(withID: id)?.value
    }

    /// そのグループの行(窓口の中だけ ―― 段 5e)。
    private func libraryRow(withID id: UUID) -> BookLibrary? {
        allLibraries().first { $0.id == id }
    }

    /// そのグループのコレクション(**順不同** ―― 並べ替えない。名前で探す・集合にする所が使う。段 5e ―― 画面が行の対多 `collections` を
    /// 辿らずに済むように)。
    func collections(inLibraryID libraryID: UUID) -> [BookCollectionValue] {
        (libraryRow(withID: libraryID)?.collections ?? []).map(\.value)
    }

    /// そのグループのコレクションの数(段 5e ―― 画面が行の対多 `collections` を辿らずに済むように)。
    func collectionCount(inLibraryID libraryID: UUID) -> Int {
        libraryRow(withID: libraryID)?.collections.count ?? 0
    }

    /// そのコレクションの値(写し ―― 段 5e-C)。
    func collection(withID id: UUID) -> BookCollectionValue? {
        collectionRow(withID: id)?.value
    }

    /// そのコレクションの行(窓口の中だけ ―― 段 5e-C)。
    private func collectionRow(withID id: UUID) -> BookCollection? {
        if let cachedCollectionsByID { return cachedCollectionsByID[id] }
        // 同じ id の行が 2 つあることは無い(作るたびに新しい UUID)が、あっても落ちないよう先に見つけたほうを残す
        // (以前の`first { $0.id == id }`と同じ答え ―― `item(withID:)` と同じ形)。
        let index = Dictionary(allCollections().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cachedCollectionsByID = index
        return index[id]
    }

    /// その本の値(写し ―― 段 5e-I)。
    func item(withID id: UUID) -> CollectionItemValue? {
        itemRow(withID: id).map(itemValue)
    }

    private func itemRow(withID id: UUID) -> CollectionItem? {
        if let cachedItemsByID { return cachedItemsByID[id] }
        // 同じ id の行が 2 つあることは無い(作るたびに新しい UUID)が、あっても落ちないよう先に見つけたほうを残す
        // (以前の`first { $0.id == id }`と同じ答え)。
        let index = Dictionary(allItemRows().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cachedItemsByID = index
        return index[id]
    }

    /// このアプリのコレクションに登録されている本のbookID一覧(「このアプリが知っている本」を
    /// 横断的に集める用途)。
    func allRegisteredBookIDs() -> Set<String> {
        if let memo = registeredBookIDsMemo, memo.revision == itemOrderRevision { return memo.ids }
        let ids = Set(allItemRows().map(\.bookID))
        registeredBookIDsMemo = (itemOrderRevision, ids, nil)
        return ids
    }

    /// `allRegisteredBookIDs` を `MountTable.normalized` で揃えたもの(`FileSystemChange.touchesAny` の材料。AppStores)。
    func normalizedRegisteredBookPaths() -> Set<String> {
        let ids = allRegisteredBookIDs()
        if let normalized = registeredBookIDsMemo?.normalized { return normalized }
        let normalized = Set(ids.map(MountTable.normalized))
        registeredBookIDsMemo?.normalized = normalized
        return normalized
    }

    /// 登録した全冊の bookID の控え(2026-10-05 の効率の監査 C13)。表紙の抽出の待ち行列の積み直し・メタデータの母体の記録・
    /// ファイル操作の知らせのたびに全冊ぶん作り直していた。寿命は `itemOrderRevision`(本の出し入れ・付け替えで必ず進む ――
    /// bookID を書き換える所はどれも表紙の結果ではない `saveAndNotify` を通る)。
    private var registeredBookIDsMemo: (revision: UInt64, ids: Set<String>, normalized: Set<String>?)?

    /// 本の顔ぶれ(出し入れ・付け替え・名前)が変わるたびに進む番号(`itemOrderRevision`)。表紙の抽出の結果では進まない。
    /// 顔ぶれを写し取る側が、変わっていないときに写し直さないために読む(AppStores.recordCollectionBooks)。
    var itemMembershipRevision: UInt64 { itemOrderRevision }

    /// この本が登録されているコレクションの件数(同じ本を複数のコレクションへ入れられるため件数)。
    func membershipCount(forBookID bookID: String) -> Int {
        itemsByBookID()[bookID]?.count ?? 0
    }

    /// 同じライブラリの中に同じ名前のコレクションが既にあるか(前後の空白を除いた完全一致)。
    /// `excluding`にはリネーム中のコレクション自身を渡す(自分の名前とは衝突させない)。
    func hasCollectionNamed(
        _ name: String, inLibraryID libraryID: UUID, excludingID: UUID? = nil
    ) -> Bool {
        guard let library = libraryRow(withID: libraryID) else { return false }
        return hasCollectionNamed(name, in: library, excluding: excludingID.flatMap { collectionRow(withID: $0) })
    }

    private func hasCollectionNamed(
        _ name: String, in library: BookLibrary, excluding: BookCollection? = nil
    ) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return library.collections.contains {
            $0.id != excluding?.id
                && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
        }
    }

    /// 同じ名前のライブラリが既にあるか(ライブラリは1階層なので全体で見る)。
    func hasLibraryNamed(_ name: String, excludingID: UUID? = nil) -> Bool {
        hasLibraryNamed(name, excluding: excludingID.flatMap { libraryRow(withID: $0) })
    }

    private func hasLibraryNamed(_ name: String, excluding: BookLibrary?) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return allLibraries().contains {
            // 既定のライブラリは全言語の既定名を塞ぐ(BookLibrary.occupiedNames参照)。
            $0.id != excluding?.id && $0.occupiedNames.contains(trimmed)
        }
    }

    // MARK: - 並び順

    private func sorted(_ collections: [BookCollection], sort: ItemSortOption) -> [BookCollection] {
        switch sort {
        case .nameAscending:
            return collections.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameDescending:
            return collections.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        // コレクションには書誌のタイトルが無い(棚に付けた名前がすべて)。「タイトル」は本を
        // 並べるときだけの基準なのでメニューにも出さない(ItemSortOptionの型コメント)が、
        // 保存してある値が何かの拍子にこちらへ回ってきても並びが崩れないよう、名前として扱う。
        // 作成日・変更日もコレクションには無い(ファイルシステム上の日付を持つのは本だけ)。
        case .titleAscending, .dateCreatedAscending, .dateModifiedAscending:
            return collections.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .titleDescending, .dateCreatedDescending, .dateModifiedDescending:
            return collections.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .dateAddedAscending:
            return collections.sorted { $0.createdAt < $1.createdAt }
        case .dateAddedDescending:
            return collections.sorted { $0.createdAt > $1.createdAt }
        case .dateUpdatedAscending:
            return collections.sorted { $0.updatedAt < $1.updatedAt }
        case .dateUpdatedDescending:
            return collections.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    /// 並べ替え済みの一覧から、常に先頭/末尾に指定されたコレクションを抜き出して端へ置き直す
    /// (ユーザー要望 2026-09-10)。指定が無ければ受け取ったものをそのまま返す。
    ///
    /// **並び順の昇降に関わらず位置は変わらない。** 「未分類」のような棚を端に固定しておくための
    /// 設定なので、ソートの都合で反対側へ回ってしまっては意味が無い。
    private func pinned(_ collections: [BookCollection], in library: BookLibrary) -> [BookCollection] {
        let firstID = pinnedFirstCollection(in: library)?.id
        let lastID = pinnedLastCollection(in: library)?.id
        guard firstID != nil || lastID != nil else { return collections }
        var head: [BookCollection] = []
        var tail: [BookCollection] = []
        var middle: [BookCollection] = []
        for collection in collections {
            if collection.id == firstID {
                head.append(collection)
            } else if collection.id == lastID {
                tail.append(collection)
            } else {
                middle.append(collection)
            }
        }
        return head + middle + tail
    }

    private func sorted(_ items: [CollectionItem], sort: ItemSortOption) -> [CollectionItem] {
        switch sort {
        // 比べる値は 1 冊 1 回だけ読む(SwiftData の行の属性は読むたびに重い。比べるたびに 2 冊ぶん読むと、1 万冊の並べ替えで
        // 秒に届いた ―― 2026-10-06 の応答性の点検 R4-4)。比べ方・入力の順は以前と同じなので並びも同じ。
        case .nameAscending:
            return items.map { (item: $0, name: $0.title) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.item)
        case .nameDescending:
            return items.map { (item: $0, name: $0.title) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }.map(\.item)
        case .titleAscending, .titleDescending:
            return sortedByTitle(items, ascending: sort.isAscending)
        case .dateCreatedAscending, .dateCreatedDescending:
            return sortedByFileDate(items, ascending: sort.isAscending, date: \.created)
        case .dateModifiedAscending, .dateModifiedDescending:
            return sortedByFileDate(items, ascending: sort.isAscending, date: \.modified)
        // 本には「更新日時」に相当する情報が無いため、追加日時と同じものとして扱う
        // (items(inCollectionID:sort:)のコメント参照)。
        case .dateAddedAscending, .dateUpdatedAscending:
            return items.map { (item: $0, date: $0.addedAt) }.sorted { $0.date < $1.date }.map(\.item)
        case .dateAddedDescending, .dateUpdatedDescending:
            return items.map { (item: $0, date: $0.addedAt) }.sorted { $0.date > $1.date }.map(\.item)
        }
    }

    /// 本のファイル/フォルダの作成日・変更日で並べる(ユーザー要望 2026-09-13)。
    ///
    /// **日付の分からない本は、昇順・降順のどちらでも末尾へ**まとめる(実体が見つからない本・
    /// まだ読めていない本)。先頭に来ると、並べ替えた直後に淡く描かれた本が並んで目的の本が
    /// 押し出される。日付が同じ本(と日付の分からない本どうし)は名前で決める ―― `sorted(by:)`は
    /// 安定ではないので、描き直すたびに順番が入れ替わらないよう最後まで決め手を用意する
    /// (sortedByTitleと同じ)。
    private func sortedByFileDate(
        _ items: [CollectionItem], ascending: Bool, date: KeyPath<BookFileDates, Date?>
    ) -> [CollectionItem] {
        let keyed = items.map { (item: $0, date: fileDatesByItemID[$0.id]?[keyPath: date], name: $0.title) }
        return keyed.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (left?, right?) where left != right:
                return ascending ? left < right : left > right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }.map(\.item)
    }

    /// 書誌のタイトル(BookTitleResolver)で本を並べる(ユーザー要望 2026-09-10)。
    ///
    /// **タイトルは1冊ずつ求めてから並べる**(比較のたびに引き直さない)。キャッシュが効いて
    /// いても辞書引き × 比較回数ぶんになるうえ、キャッシュが空の1回目は推測が走る
    /// (BookTitleResolverの型コメント参照)。
    ///
    /// タイトルが同じ本(同じ作品の別ファイル・タイトルを空にして登録した本)はファイル名で
    /// 決める。`sorted(by:)`は安定ではないので、決め手を最後まで用意しておかないと、
    /// 同じ並びを描き直すたびに順番が入れ替わりうる。
    private func sortedByTitle(_ items: [CollectionItem], ascending: Bool) -> [CollectionItem] {
        let wanted: ComparisonResult = ascending ? .orderedAscending : .orderedDescending
        let keyed = items.map { (item: $0, title: titleResolver.title(forBookID: $0.bookID), name: $0.title) }
        return keyed.sorted { lhs, rhs in
            let order = lhs.title.localizedStandardCompare(rhs.title)
            guard order == .orderedSame else { return order == wanted }
            return lhs.name.localizedStandardCompare(rhs.name) == wanted
        }.map(\.item)
    }

    // MARK: - ライブラリ

    /// 新しいライブラリを作る。名前が空・重複している場合はnil(呼び出し側のシートが
    /// hasLibraryNamedで事前に検証しているので、ここは二重の防御)。
    @discardableResult
    func createLibrary(name: String) -> BookLibraryValue? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasLibraryNamed(trimmed) else { return nil }
        // 末尾の番号は「今ある番号の最大 + 1」(監査 H-14。以前は数を使い、取り消しで戻したライブラリの番号と重なりえた)。
        let library = BookLibrary(name: trimmed, sortOrder: (allLibraries().map(\.sortOrder).max() ?? -1) + 1)
        modelContext.insert(library)
        invalidateLookupCaches()
        saveAndNotify()
        reload()
        return library.value
    }

    func rename(libraryID: UUID, to newName: String) {
        guard let library = libraryRow(withID: libraryID) else { return }
        rename(library, to: newName)
    }

    private func rename(_ library: BookLibrary, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasLibraryNamed(trimmed, excluding: library) else { return }
        // 名前を変えずに確定した(シートの初期値は表示している見出し ―― 既定のグループなら表示言語の既定名)なら何もしない。
        // 既定のグループのまま残す(2026-12-06 のコードレビュー。以前は読み込み直しの `adoptDefaultLibraryName` が既定へ戻していたが、
        // 名前で既定のグループに戻す仕組みは外した ―― 名前を変えずに OK を押しただけで、表示言語に付いていかなくなった)。
        guard trimmed != library.displayName(language: AppLanguage.currentLocale) else { return }
        library.name = trimmed
        // 名前が付いた時点で「既定のライブラリ」ではなくなる(以後は表示言語で変わらない。付けた名前が既定名と同じでも、付けた
        // 名前のまま ―― 既定のグループが別にあるときは、その名前は付けられない。hasLibraryNamed)。
        library.usesDefaultName = false
        saveAndNotify()
        reload()
    }

    /// コレクショングループ(ライブラリ)の並びを、渡された順に付け替える(ユーザー要望 2026-09-09。
    /// 左ペインのボタンのドラッグ&ドロップ。2026-12-05 までは帯のチップ)。
    ///
    /// `sortOrder`は最初からこのために持っていた列(BookLibrary.sortOrderのコメント)。
    /// 呼び出し側(CollectionSidebar)が「動かした後の並び」をidの配列として作って渡す ―― どこへ
    /// 落としたかの解釈は画面の都合なので、ストアは言われたとおりに番号を振り直すだけにする。
    ///
    /// 渡された配列が今あるライブラリと1対1で対応しないときは**何もしない**。別のウインドウが
    /// 同時にライブラリを増減させていた場合に、取りこぼした行のsortOrderが0のまま残って
    /// 並びが壊れるより、その一回を捨てるほうがよい(次のドラッグでやり直せる)。
    func reorderLibraries(_ orderedIDs: [UUID]) {
        let all = allLibraries()
        guard orderedIDs.count == all.count, Set(orderedIDs).count == all.count else { return }
        var byID: [UUID: BookLibrary] = [:]
        for library in all { byID[library.id] = library }
        guard orderedIDs.allSatisfy({ byID[$0] != nil }) else { return }

        var didChange = false
        for (index, id) in orderedIDs.enumerated() {
            guard let library = byID[id], library.sortOrder != index else { continue }
            library.sortOrder = index
            didChange = true
        }
        guard didChange else { return }
        saveAndNotify()
        reload()
    }

    /// このライブラリのカバーの見せ方(縦横比と、比が合わないときに残す位置・切るか余白を付けるか)を書き込む
    /// (ユーザー要望 2026-09-09、余白は 2026-09-24。歯車 → LibrarySettingsPopover)。
    ///
    /// カバー画像そのものは作り直さない ―― 保存してあるのは切っていない画像で、枠へ合わせるのは
    /// 表示のたびに行うため、切り替えは即時かつ無損失(CoverImageResolver.cropped(_:to:anchor:)
    /// のコメント参照)。`.collectionsDidChange`で他のウインドウの一覧も描き直される。
    func setCoverAppearance(
        libraryID: UUID, aspectRatio: CoverAspectRatio, anchor: CoverCropAnchor, fit: CoverFit
    ) {
        guard let library = libraryRow(withID: libraryID) else { return }
        setCoverAppearance(library, aspectRatio: aspectRatio, anchor: anchor, fit: fit)
    }

    private func setCoverAppearance(
        _ library: BookLibrary, aspectRatio: CoverAspectRatio, anchor: CoverCropAnchor, fit: CoverFit
    ) {
        // 正方形の枠では「向きで切り替える」は選べない(CoverFit.byOrientation)。形を正方形へ変えたとき・読み込んだ値がそうなって
        // いるときは「切り取って埋める」へ戻す。
        let fit = fit.available(frameAspect: aspectRatio.value)
        guard library.coverAspectRatio != aspectRatio || library.coverCropAnchor != anchor
                || library.coverFit != fit else {
            return
        }
        library.coverAspectRatio = aspectRatio
        library.coverCropAnchor = anchor
        library.coverFit = fit
        saveAndNotify()
        reload()
    }

    /// ライブラリを削除する(配下のコレクション・本はカスケードで消える)。
    ///
    /// **ライブラリが1つしか無いときは何もしない。** 帯が空になると、コレクションの作り先が
    /// 無くなってウェルカム画面が操作不能になるため(ensureDefaultLibraryが次の起動で作り直す
    /// までの間、今開いている画面が壊れる)。UI側も2つ以上あるときだけ削除を出す。
    func delete(libraryID: UUID) {
        guard let library = libraryRow(withID: libraryID) else { return }
        delete(library)
    }

    private func delete(_ library: BookLibrary) {
        guard allLibraries().count > 1 else { return }
        // カスケードで消える前に、カバー画像のファイルを消すためのidを集めておく
        // (SwiftDataのcascadeはディスク上のファイルまでは面倒を見ない)。
        let itemIDs = library.collections.flatMap { $0.items.map(\.id) }
        let collectionIDs = library.collections.map(\.id)
        modelContext.delete(library)
        invalidateLookupCaches()
        saveAndNotify()
        removeCovers(itemIDs)
        removeTileImages(collectionIDs)
        reload()
    }

    // MARK: - コレクション

    /// 新しいコレクションを作り、最初の本を入れる。
    ///
    /// **1冊も入らないコレクションは作らない。** 空のコレクションはタイルとして何も描けず、
    /// 「作ったのに何も起きない」ように見えるため(検討メモ §5)。名前が空・同じライブラリ内で
    /// 重複、または本が1冊も登録できなかった場合はnilを返し、行を残さない。
    ///
    /// - Parameter allowsEmpty: 本が無くても作る。**フォルダと同期するコレクションを保存データから読み込むときだけ**
    ///   (2026-12-05、4 回目のコードレビュー): 同期しているコレクションは、フォルダが空でも在る(中身はフォルダが決める)。
    ///   画面から作るコレクションは今までどおり、空では作らない。
    @discardableResult
    func createCollection(
        name: String, inLibraryID libraryID: UUID, items: [PendingItem], allowsEmpty: Bool = false
    ) -> BookCollectionValue? {
        // 作る先のグループは id で今の行を引く(段 5e。待つ間に消えていれば作らない ―― 呼び出し側が知らせる)。
        guard let library = libraryRow(withID: libraryID) else { return nil }
        return createCollection(name: name, in: library, items: items, allowsEmpty: allowsEmpty)?.value
    }

    @discardableResult
    private func createCollection(
        name: String, in library: BookLibrary, items: [PendingItem], allowsEmpty: Bool = false
    ) -> BookCollection? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasCollectionNamed(trimmed, in: library), allowsEmpty || !items.isEmpty else {
            return nil
        }
        let collection = BookCollection(name: trimmed, library: library)
        modelContext.insert(collection)
        invalidateLookupCaches()
        let added = insertItems(items, into: collection)
        guard allowsEmpty || !added.isEmpty else {
            // 1冊も入らなかった(ブックマークが作れない等)。作りかけの行を残さない。
            modelContext.delete(collection)
            invalidateLookupCaches()
            storage.save("createCollection()")
            return nil
        }
        saveAndNotify()
        reload()
        return collection
    }

    func rename(collectionID: UUID, to newName: String) {
        guard let collection = collectionRow(withID: collectionID) else { return }
        rename(collection, to: newName)
    }

    private func rename(_ collection: BookCollection, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let library = collection.library,
              !hasCollectionNamed(trimmed, in: library, excluding: collection)
        else { return }
        collection.name = trimmed
        collection.updatedAt = Date()
        saveAndNotify()
        reload()
    }

    func delete(collectionID: UUID) {
        delete(collectionIDs: [collectionID])
    }

    /// まとめて消す(引けない id は飛ばす ―― 段 5e-C)。
    func delete(collectionIDs: [UUID]) {
        // 渡された順のまま(以前は呼び出し側が行を渡していた順。段 5e-C のレビュー R5eC-5)。
        delete(collectionIDs.compactMap { collectionRow(withID: $0) })
    }

    /// コレクションをまとめて削除する(編集モードで選んだぶんをゴミ箱から)。
    /// 1件ずつ消すとそのたびにsave()と通知が走るため、まとめて消して保存は1回だけにする
    /// (removeItems(forBookID:)と同じ理由)。
    private func delete(_ collections: [BookCollection]) {
        guard !collections.isEmpty else { return }
        // カスケードで消える前に、カバー画像のファイルを消すためのidを集めておく
        // (SwiftDataのcascadeはディスク上のファイルまでは面倒を見ない)。
        let itemIDs = collections.flatMap { $0.items.map(\.id) }
        let collectionIDs = collections.map(\.id)
        // 消える前に、常に先頭/末尾の指定から外しておく(clearPins(referencing:)参照)。
        clearPins(referencing: Set(collectionIDs))
        for collection in collections { modelContext.delete(collection) }
        invalidateLookupCaches()
        saveAndNotify()
        removeCovers(itemIDs)
        removeTileImages(collectionIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
        reload()
    }

    /// コレクションを別のライブラリへ移す(ユーザー要望 2026-09-09。右クリック → 「移動」)。
    ///
    /// 移す先に同じ名前のコレクションがあるときは**何もしない** ―― 同じライブラリの中で名前が
    /// 重複しないという決まり(hasCollectionNamed)を、移動だけ例外にはできない。UI側は
    /// `canMove(collectionID:toLibraryID:)`で先に見て、その行を選べないようにする(押しても何も起きないボタンを
    /// 押させない)。
    @discardableResult
    func move(collectionID: UUID, toLibraryID libraryID: UUID) -> Bool {
        guard let library = libraryRow(withID: libraryID), let collection = collectionRow(withID: collectionID) else { return false }
        return move(collection, to: library)
    }

    /// まとめて移す(引けないコレクションが 1 つでもあれば移さない ―― 名前が重なるものが 1 つでもあれば移さない下の `move(_:to:)` と同じく、全部か無しか)。
    @discardableResult
    func move(collectionIDs: [UUID], toLibraryID libraryID: UUID) -> Bool {
        guard let library = libraryRow(withID: libraryID) else { return false }
        let collections = collectionIDs.compactMap { collectionRow(withID: $0) }
        guard collections.count == collectionIDs.count else { return false }
        return move(collections, to: library)
    }

    func canMove(collectionID: UUID, toLibraryID libraryID: UUID) -> Bool {
        guard let library = libraryRow(withID: libraryID), let collection = collectionRow(withID: collectionID) else { return false }
        return canMove(collection, to: library)
    }

    @discardableResult
    private func move(_ collection: BookCollection, to library: BookLibrary) -> Bool {
        guard canMove(collection, to: library) else { return false }
        // 元のライブラリの「常に先頭/末尾」の指定から外す(clearPins(referencing:)参照)。
        clearPins(referencing: [collection.id])
        collection.library = library
        // 「更新順」の並びで、移したものが上に来るようにする(棚をいじった記録として素直)。
        collection.updatedAt = Date()
        invalidateLookupCaches()
        saveAndNotify()
        reload()
        return true
    }

    /// コレクションをまとめて別のライブラリへ移す(編集モードで選んだぶんを右クリックから。
    /// ユーザー要望 2026-09-09)。
    ///
    /// 1件ずつmove(_:to:)を呼ぶとそのたびにsave()と通知とreloadが走るため、まとめて付け替えて
    /// 保存は1回にする(remove(_ items:)と同じ理由)。
    ///
    /// **1つでも移せないものが混ざっていたら何もしない。** 移せるものだけ動かすと、選んだうちの
    /// どれが動いてどれが残ったのかが画面から読めない ―― 呼び出し側は`canMove(collectionID:toLibraryID:)`を
    /// 全部について先に見て、1つでも通らなければその行き先を選べないようにする。
    @discardableResult
    private func move(_ collections: [BookCollection], to library: BookLibrary) -> Bool {
        guard !collections.isEmpty,
              collections.allSatisfy({ canMove($0, to: library) })
        else { return false }
        clearPins(referencing: Set(collections.map(\.id)))
        let now = Date()
        for collection in collections {
            collection.library = library
            // 「更新順」の並びで、移したものが上に来るようにする(棚をいじった記録として素直)。
            collection.updatedAt = now
        }
        invalidateLookupCaches()
        saveAndNotify()
        reload()
        return true
    }

    /// このコレクションをそのライブラリへ移せるか(いま居るライブラリと、名前が衝突する先を除く)。
    private func canMove(_ collection: BookCollection, to library: BookLibrary) -> Bool {
        guard collection.library?.id != library.id else { return false }
        return !hasCollectionNamed(collection.name, in: library)
    }

    // MARK: - 本

    /// 登録しようとしている本1冊ぶんの材料。SwiftDataのモデルを作る前に、URLから取れる情報を
    /// まとめておくためのもの(ドロップ・ファイル選択・JSON取り込みの3つの入り口が同じ形で渡す)。
    ///
    /// `nonisolated` + `Sendable`: 自動登録フォルダの走査(CollectionAutoFolderScanner)が
    /// メインアクターの外で組み立てて持ち帰るため。中身は値だけで、ストアには触れない。
    nonisolated struct PendingItem: Sendable {
        let url: URL
        let bookmarkData: Data
        let title: String
        let identifier: FileNodeIdentifier?
        /// 登録する時点で読んだ作成日・変更日。次の実体確認を待たずに並べられるようにする
        /// (fileDatesByItemIDのコメント)。読めなければnil。
        var fileDates: BookFileDates? = nil
        /// 登録の確かめ(`FileRegistration.inspect`)の結果。行を作るときに同定の記録へ渡す(`insertItems`)。登録済みの行を
        /// 引き継ぐとき(`pendingItems(reusingItemIDs:)` ―― 記録はもう在る)・保存データの読み込みで手がかりから作ったときは nil(材料の手がかりから記録を写す。記録が無いときだけ)。
        var registration: FileRegistration.Facts? = nil
    }

    /// URLから登録の材料を作る。セキュリティスコープ付きブックマークが作れなければnil
    /// (アクセス権が無いURL)。
    ///
    /// `nonisolated`: ブックマークの生成はファイルへの問い合わせを伴い、1件あたりは短いが
    /// 千冊規模の棚では合計で秒に近づく。自動登録フォルダの走査はこれをメインアクターの外で
    /// 回す(CollectionAutoFolderScanner.finishScan参照)。ストアの状態には一切触れない。
    nonisolated static func makePendingItem(for url: URL) -> PendingItem? {
        if case .made(let item) = inspectForRegistration(url) { return item }
        return nil
    }

    /// 登録の材料づくりの結果。断ったもの(リンク・エイリアス・ゴミ箱の中)は理由を返す ―― 入口が数を知らせる(仕様 §2)。
    nonisolated enum Registration: Sendable {
        case made(PendingItem)
        case refused(FileRegistration.Refusal)
        /// 許可が無い・無い・StackNest の参照ファイル(今までどおり黙って入れない)。
        case skipped
    }

    /// 1 冊ぶんの登録の確かめ(仕様 docs/plans/file-identity-spec-2026-12-06.md §2)。**本の鍵(`bookID`)は実体のパス**
    /// (途中のリンク・大小文字の違う綴りを直したもの ―― 同じ本がリンク越しの綴りと 2 つにならない。inventory §5 の S1)。
    /// ブックマークは渡された URL から作る(パスから組み立てた URL では、スコープを開けていないと作れない ―― review §4-8)。
    nonisolated static func inspectForRegistration(_ url: URL) -> Registration {
        // ブックマークから解決した URL(メタデータの編集・ビューアの「コレクションに登録」。2026-09-23)は、スコープを開けて
        // いないとブックマークを作れない。落とされた URL・対象フォルダの中の本では何もしない。
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        let facts: FileRegistration.Facts
        switch FileRegistration.inspect(url, makesBookmark: true) {
        case .accepted(let accepted): facts = accepted
        case .refused(let refusal): return .refused(refusal)
        case .notFound: return .skipped
        }
        // StackNest の参照ファイルの本は、どの入口から来ても入れない(2026-10-18 のレビュー。守りを入口ごとに足すと漏れるので
        // ここで): 参照ファイルは StackNest が開くたびに書き直し期限が切れると消すファイルで、行が消えるパスを指し、表紙を作る
        // 待ち行列が鍵の付いた要求を StackNest へ出し続ける。名前だけでなく実ファイルかも見る(同じ名前のフォルダは、BookLoader と
        // 同じくフォルダの本)。
        if !facts.isDirectory, isStackNestReferenceFile(url.lastPathComponent) { return .skipped }
        // ブックマークを作れない = 許可の無い URL(今までどおり入れない)。
        guard let bookmarkData = facts.bookmark else { return .skipped }
        let canonical = URL(filePath: facts.path, directoryHint: facts.isDirectory ? .isDirectory : .notDirectory)
        let title = itemTitle(for: canonical, isDirectory: facts.isDirectory)
        return .made(PendingItem(
            url: canonical, bookmarkData: bookmarkData, title: title,
            identifier: FileNodeIdentifier.current(for: url),
            fileDates: BookFileDates.read(at: url),
            registration: facts
        ))
    }

    /// `makePendingItem(for:)`をまとめて、**メインアクターの外で**行う版。
    ///
    /// ドロップ・「本を追加」パネル・「＋」からの作成は、以前これを`Task {}`(メインアクター)の
    /// 中で1冊ずつ同期に回していた。1冊あたりブックマークの生成・stat・日付の読み取りの3回
    /// ファイルに問い合わせるので、千冊規模の棚やネットワークボリュームではその間メインが
    /// 止まる(監査で指摘 2026-09-13)。自動登録フォルダの走査が同じ理由で外へ出していたのに、
    /// 画面の入り口だけが取り残されていた。
    ///
    /// **シークレットフォルダの本は入れない**(2026-10-03。SecretFolderStore ―― コレクションの項目は本のパスを持つ保存データ)。
    /// 画面の入り口(ドロップ・「本を追加」・「＋」・右クリックの「コレクションに登録」)はすべてここを通る。保存データの読み込みは
    /// 1 冊ずつの `makePendingItem` を使い、ここを通らない(読み込みは特別扱いしない ―― 決定 13)。
    ///
    /// - Parameter decidedNotSecret: **開いた時点で**シークレットフォルダの外と決まっている本のパス(ビューアに表示中の本の「コレクションに
    ///   登録」。2026-10-04 の監査 X-8・決定 10 の (a))。開いている本の扱いは開いた時点で決まる(決定 16。`MangaBook.isInSecretFolder`)ので、
    ///   淡色の判定(`AppState.canAddCurrentBookToCollection`)と同じくその値で通す ―― 以前は淡色は開いた時点の値、拒否は今の一覧で、
    ///   開いた後にそのフォルダをシークレットフォルダへ足すと、押せるのに断られた。開かずに書く経路(ドロップ・本を追加・ファイル
    ///   ブラウザ・サイドパネル)は渡さない(場所で決める。CLAUDE.md「Secret folders」)。
    ///
    /// 1 冊ごとにファイルへ問い合わせるブロッキング I/O なので FileIO の上で(2026-10-06 の応答性の点検 R7 ―― 以前は `@concurrent` で
    /// 協調スレッドプールの上を走り、応答しない共有の本を落とすとプールのスレッドを塞いだ)。
    nonisolated static func makePendingItems(
        for urls: [URL], decidedNotSecret: Set<String> = []
    ) async -> [PendingItem] {
        await makePendingItemsReportingRefusals(for: urls, decidedNotSecret: decidedNotSecret).items
    }

    /// `makePendingItems` と同じで、登録を断った本(リンク・エイリアス・ゴミ箱の中)の数も返す(入口が知らせる。仕様 §2)。
    nonisolated static func makePendingItemsReportingRefusals(
        for urls: [URL], decidedNotSecret: Set<String> = []
    ) async -> (items: [PendingItem], refused: [FileRegistration.Refusal]) {
        await FileIO.perform {
            var items: [PendingItem] = []
            var refused: [FileRegistration.Refusal] = []
            // **範囲外(意図してこのまま)**: シークレットフォルダの照合は渡された綴りで行う(実体のパスで持つシークレットフォルダとは
            // `PathSpellings` が写す)。写すのはよく使う項目の根のリンクだけで、それ以外のリンク越しの綴り(「フォルダへ移動」で打った
            // パス)は照合から外れうる ―― 計画 §16-A1 で利用者と合意した範囲外。ファイルブラウザでリンクのフォルダを開くと実体のパスへ
            // 移る(`FileBrowserActions.openLink`)ので、ふつうの操作ではリンク越しの綴りの本はここへ来ない(2026-12-07、PR #5 の振り分け
            // docs/plans/pr5-review-triage-2026-12-07.md の 11 回目)。
            for url in urls where decidedNotSecret.contains(url.path) || !SecretFolderStore.isSecretAppWide(url) {
                switch inspectForRegistration(url) {
                case .made(let item): items.append(item)
                case .refused(let refusal): refused.append(refusal)
                case .skipped: break
                }
            }
            return (items, refused)
        }
    }

    /// 登録を断った本の知らせ(仕様 §2。入口が結果の文に添える)。断ったものが無ければ nil。
    nonisolated static func refusedRegistrationMessage(_ refused: [FileRegistration.Refusal], locale: Locale) -> String? {
        let links = refused.filter { $0 != .inTrash }.count
        let trashed = refused.filter { $0 == .inTrash }.count
        var parts: [String] = []
        if links > 0 {
            parts.append(String(format: String(
                localized: "%lld links or aliases were not added. Add the original items instead.", language: locale), links))
        }
        if trashed > 0 {
            parts.append(String(format: String(localized: "%lld items in the Trash were not added.", language: locale), trashed))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// 登録済みの本を別のコレクションへ足すための材料(ファイルには触らない。WelcomeDropHandling.addKnownBooks)。手がかりは
    /// 引き継がない ―― 同じパスの同定の記録がそのまま使われる(段 9a。以前は行のブックマーク・識別子を写していた)。**シークレットフォルダの本は外す**(`makePendingItems` と同じ ―― 開かずに本の
    /// パスを書く経路は、場所で決める。CLAUDE.md「Secret folders」)。アプリの一覧の写し(作り置きの照合役)で確かめる。
    func pendingItems(reusingItemIDs itemIDs: [UUID]) -> [PendingItem] {
        pendingItems(reusing: itemIDs.compactMap { itemRow(withID: $0) })
    }

    private func pendingItems(reusing items: [CollectionItem]) -> [PendingItem] {
        // 何冊も続けて確かめるので、照合役を 1 回だけ取り出す(CLAUDE.md「Secret folders」)。
        let secretFolders = SecretFolderStore.currentAppWideMatcher
        return items.compactMap { item in
            guard !secretFolders.contains(path: item.bookID) else { return nil }
            return PendingItem(url: URL(filePath: item.bookID), bookmarkData: Data(), title: item.title, identifier: nil)
        }
    }

    /// 作る先のコレクショングループが、名前を確定してから作るまでの待ちの間に消えていた(2026-12-08、段 5e の決定 3 ―― 作らずに知らせる。
    /// 文言は「コレクションがもう無いため、何も登録しませんでした」に揃えた。トーストなので日本語の括りは「」)。
    nonisolated static func libraryMissingForCreationMessage(libraryName: String, locale: Locale) -> String {
        String(format: String(localized: "The collection was not created because the collection group “%@” no longer exists.", language: locale),
               libraryName)
    }

    /// シークレットフォルダの本を入れなかったことの知らせ(入り口が結果の文に添える)。
    nonisolated static func secretBooksNotAddedMessage(count: Int, locale: Locale) -> String {
        String(format: String(localized: "%lld books in secret folders were not added.", language: locale), count)
    }

    /// CollectionItem.titleの作り方。BookLoaderがMangaBook.titleを決めるのと同じ流儀
    /// (フォルダはそのまま、ファイルは拡張子を落とす)。
    ///
    /// 登録時(makePendingItem)とリネーム追従時(reconcileBookIDIfMoved)で同じ文字列になる
    /// 必要があるため、規則はここ1箇所に置く。追従側は`MangaBook.title`をそのまま使う
    /// ―― .fileSystemの本(フォルダ/書庫/PDF/EPUB)についてはBookLoaderの全経路がこの規則で
    /// titleを決めており、ファイルへの問い合わせを足さずに同じ値が得られる。
    nonisolated static func itemTitle(for url: URL, isDirectory: Bool) -> String {
        isDirectory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    /// コレクションへ本をまとめて追加する。**同じコレクションに同じ本は入らない**
    /// (パス一致、またはファイルノード識別子の一致で弾く)。保存と通知は最後に1回だけ
    /// (1件ずつsaveするとJSON取り込みが
    /// 目に見えて遅くなる)。
    @discardableResult
    func add(_ items: [PendingItem], toCollectionID collectionID: UUID) -> [CollectionItemValue] {
        guard let collection = collectionRow(withID: collectionID) else { return [] }
        return add(items, to: collection).map(itemValue)
    }

    @discardableResult
    private func add(_ items: [PendingItem], to collection: BookCollection) -> [CollectionItem] {
        let added = insertItems(items, into: collection)
        guard !added.isEmpty else { return [] }
        collection.updatedAt = Date()
        saveAndNotify()
        return added
    }

    /// save()も通知もしない、行を作るところだけ(createCollection/addが共有する)。
    private func insertItems(_ items: [PendingItem], into collection: BookCollection) -> [CollectionItem] {
        // collection.itemsはリレーションシップなので、まだsave()していないこのバッチ内の
        // 追加を反映しないことがある。重複判定と連番の材料はローカルに持っておく
        var existingPaths = Set(collection.items.map(\.bookID))
        // 同じ本かは、パスか**同定の記録の番号**で見る(段 8b ―― 行は識別子を持たなくなった。段 9a から行の値は控えとしても読まない)。
        // 番号はボリューム UUID のある組だけ(記録の番号と同じ形)。足す本の番号は、確かめた材料の識別子、無ければその本の記録。
        func node(_ identifier: FileNodeIdentifier?) -> FileIdentityChecks.PersistentNode? {
            identifier.flatMap { id in id.volumeUUID.map { .init(inodeNumber: id.inodeNumber, volumeUUID: $0) } }
        }
        // 範囲外(2026-12-07、PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md の 7 回目): アプリの中の移動では、記録が先に
        // 新しいパスへ動き(AppStores.handleFileSystemChange)、行は付け替えの下調べ(FileIO、知らせの約 80 ms 後に数 ms)の後で動く。
        // そのすき間に自動登録フォルダの走査が新しいパスを足すと、古い行のパスに記録が無く、ここで重なりを見逃しうる。走査は FSEvents の
        // 約 1 秒後なので現実には起きにくく、重なっても失うのはコレクションの行(アプリ内の情報)だけ ―― すき間を埋める仕組みは足さない。
        var existingIdentifiers = Set(collection.items.compactMap { fileRecords.node(forPath: $0.bookID) })
        var nextSortOrder = collection.items.count
        var created: [CollectionItem] = []

        for pending in items {
            let bookID = pending.url.path
            if existingPaths.contains(bookID) { continue }
            let pendingNode = node(pending.identifier) ?? fileRecords.node(forPath: bookID)
            if let pendingNode, existingIdentifiers.contains(pendingNode) { continue }
            // コレクションへは後でまとめてつなぐ(下の `append(contentsOf:)`)。手がかり(識別子・ブックマーク)は同定の記録にだけ
            // (段 8b。世代 9 から行に列が無い)。
            let item = CollectionItem(bookID: bookID, title: pending.title, collection: nil, sortOrder: nextSortOrder)
            modelContext.insert(item)
            // 同定の記録(仕様 §2 の 4)。確かめた材料が無い行(引き継ぎ)は、材料の手がかりから写す(記録が無いときだけ)。
            // 保存はこのストアの保存(saveAndNotify)で 1 回だけ(同じ文脈。register の saving のコメント)。
            if let registration = pending.registration {
                fileRecords.register(registration, saving: false)
            } else {
                fileRecords.adoptIfMissing(
                    path: bookID, bookmark: pending.bookmarkData.isEmpty ? nil : pending.bookmarkData, identifier: pending.identifier)
            }
            if let dates = pending.fileDates { fileDatesByItemID[item.id] = dates }
            existingPaths.insert(bookID)
            if let pendingNode { existingIdentifiers.insert(pendingNode) }
            nextSortOrder += 1
            created.append(item)
        }
        // **1 冊ずつつながない**(2026-10-06 の応答性の点検 R4-3)。SwiftData は行をコレクションへつなぐたびに逆の関係
        // (`collection.items`)を写し直すようで、1 冊ずつつなぐと「足す冊数 × コレクションの冊数」になった(実測 1 万冊で 7.9 秒、
        // まとめてつなぐと 0.8 秒)。
        if !created.isEmpty {
            collection.items.append(contentsOf: created)
            invalidateLookupCaches()
        }
        return created
    }

    /// 多くの本をまとめてコレクションから外して消す(`remove(itemIDs:)`・`removeItems(forBookID:)`・`performRemoval`)。
    ///
    /// **先にコレクションの側からまとめて外す**(2026-10-06 の応答性の点検 R4-1)。1 冊ずつ `delete` すると、SwiftData がそのたびに
    /// 相手のコレクションの `items` を写し直し、「消す冊数 × コレクションの冊数」になった(実測 1000/1 万冊で 6.4 秒 → 0.66 秒)。
    /// 外した後は `item.collection` が nil になるので、どのコレクションに入っていたかは呼ぶ側が先に控えること。
    private func deleteItems(_ items: [CollectionItem]) {
        var idsByCollection: [ObjectIdentifier: (collection: BookCollection, ids: Set<UUID>)] = [:]
        for item in items {
            guard let collection = item.collection else { continue }
            idsByCollection[ObjectIdentifier(collection), default: (collection, [])].ids.insert(item.id)
        }
        for (collection, ids) in idsByCollection.values {
            collection.items.removeAll { ids.contains($0.id) }
        }
        for item in items { modelContext.delete(item) }
    }

    /// 本をコレクションから外す(カバー画像のファイルも消す。引けない id は飛ばす ―― 段 5e-I)。1 冊なら 1 冊の経路(知らせにその本の bookID を
    /// 付ける)、2 冊以上ならまとめての経路(保存と知らせは 1 回、bookID は付けない)。以前は呼び出し側が行の数で 2 つの口を選んでいた ―― 取り消しの
    /// 積み場所の無い「外す」は 1 冊でも配列の口だったので、今は 1 冊のとき知らせに bookID が付く(bookID を読む受け手は今は無く、見え方は同じ。
    /// 段 5e-I のレビュー R5eI-5)。
    func remove(itemIDs: [UUID]) {
        let rows = itemIDs.compactMap { itemRow(withID: $0) }
        if rows.count == 1, let row = rows.first { remove(row) } else { remove(rows) }
    }

    /// 1 冊を外す(知らせにその本の bookID を付ける)。
    private func remove(_ item: CollectionItem) {
        let itemID = item.id
        let bookID = item.bookID
        let collection = item.collection
        modelContext.delete(item)
        invalidateLookupCaches()
        collection?.updatedAt = Date()
        saveAndNotify(bookID: bookID)
        removeCovers([itemID])
        locationByItemID.removeValue(forKey: itemID)
    }

    /// 本をまとめてコレクションから外す(選んだ本の「コレクションから外す」・同期の確認の一覧から。編集モードは 2026-12-05 に撤去した ――
    /// 以前は「編集モードで選んだぶんをゴミ箱から」と書いていた)。
    ///
    /// `.collectionsDidChange`のuserInfoに**bookIDは付けない** ―― 複数の本にまたがるので
    /// 1冊ぶんしか入らない枠に何を入れても正しくない(Notification.Name.collectionsDidChangeの
    /// コメント参照。付けなければ受け手は「何かが変わった」として全体を見直す)。
    private func remove(_ items: [CollectionItem]) {
        guard !items.isEmpty else { return }
        let itemIDs = items.map(\.id)
        let now = Date()
        var touchedCollections: [ObjectIdentifier: BookCollection] = [:]
        for item in items {
            if let collection = item.collection {
                touchedCollections[ObjectIdentifier(collection)] = collection
            }
        }
        deleteItems(items)
        for collection in touchedCollections.values { collection.updatedAt = now }
        invalidateLookupCaches()
        saveAndNotify()
        removeCovers(itemIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
    }

    /// この本の登録をすべてのコレクションから外す(「本ごとの保存データを削除」から)。
    /// 1件ずつremove(itemIDs:)を呼ぶとそのたびにsave()が走るため、まとめて消して保存は1回にする。
    func removeItems(forBookID bookID: String) {
        removeItems(forBookIDs: [bookID])
    }

    /// 何冊ぶんかの登録をまとめて外す(`BookSavedData.deleteAllData`)。保存と通知は 1 回。
    ///
    /// 1 冊ずつ `removeItems(forBookID:)` を呼ぶと、外すたびに索引(`invalidateLookupCaches`)が捨てられ、次の 1 冊が全登録を
    /// 取り直した(冊数 × 登録数。掃除のウインドウの「表示中をすべて削除」・シークレットフォルダの「データを削除」・起動時の
    /// NonBookFolderSweeper で、1000 冊 × 1 万件ならメインが数十秒止まりえた。2026-10-25 のハング・クラッシュの監査 #12)。
    func removeItems(forBookIDs bookIDs: [String]) {
        let wanted = Set(bookIDs)
        guard !wanted.isEmpty else { return }
        let index = itemsByBookID()
        let targets = wanted.flatMap { index[$0] ?? [] }
        guard !targets.isEmpty else { return }
        let itemIDs = targets.map(\.id)
        let now = Date()
        var touchedCollections: [ObjectIdentifier: BookCollection] = [:]
        for item in targets {
            if let collection = item.collection {
                touchedCollections[ObjectIdentifier(collection)] = collection
            }
        }
        deleteItems(targets)
        for collection in touchedCollections.values { collection.updatedAt = now }
        invalidateLookupCaches()
        // 1 冊なら従来どおりその本の知らせ。何冊もなら本を限らない知らせ(受け手は全体を見直す)。
        saveAndNotify(bookID: wanted.count == 1 ? wanted.first : nil)
        removeCovers(itemIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
    }

    /// カバー抽出の結果を書き戻す(CollectionCoverExtractorから)。
    ///
    /// - Parameter aspect: 保存できたカバーの縦横比(幅 ÷ 高さ)。失敗したときは0。
    /// カバーの**絵そのもの**が差し替わった回数(CollectionItem.id → 回数)。保存しない。
    ///
    /// 表示側(CollectionCoverThumbnail / CollectionTile)は読み直しの鍵にカバーの状態
    /// (coverStatus)を入れている。抽出のやり直しが状態を`.pending`経由で変える間はそれで
    /// 足りたが、**表紙を出したまま作り直す**(撤去した並び順の設定がOFFだった人の一度きりの
    /// 作り直し。CollectionCoverExtractor.refreshCoversForRetiredOrderSettingIfNeeded)と、状態は`.ready`のまま変わらず、
    /// 画面は古い絵を持ち続ける。その変化を鍵へ入れるための数。
    ///
    /// **publishしない。** 増やすのはsetCoverReadyだけで、あちらが保存と`revision`の更新で
    /// 描き直しを起こす。起動のたびに0から始まるが、比べる相手も同じ起動の中の値なので困らない。
    private(set) var coverRevisionByItemID: [UUID: Int] = [:]

    func coverRevision(forItemID itemID: UUID) -> Int {
        coverRevisionByItemID[itemID] ?? 0
    }

    /// 抽出が終わり、新しいカバーを書き終えた(CollectionCoverExtractor.extract)。
    ///
    /// setCoverStatus(.ready, ...)と違って、**状態も比も変わっていなくても**描き直させる
    /// (coverRevisionByItemIDのコメント参照)。
    func setCoverReady(aspect: Double, forItemID itemID: UUID) {
        guard let item = itemRow(withID: itemID) else { return }
        setCoverReady(aspect: aspect, for: item)
    }

    private func setCoverReady(aspect: Double, for item: CollectionItem) {
        coverRevisionByItemID[item.id, default: 0] &+= 1
        guard item.coverState != .ready || item.coverAspect != aspect else {
            // DBは変わらないので保存はしない。描き直しの合図だけ出す。
            revision &+= 1
            return
        }
        item.coverState = .ready
        item.coverAspect = aspect
        // 表紙の結果は並びを変えないので、索引と控えのこの 1 冊だけを差し替える(段 5e の決定 1)。
        replaceInMemos(item.value)
        saveAndNotify(bookID: item.bookID, isCoverResult: true)
    }

    func setCoverStatus(_ status: CollectionCoverStatus, aspect: Double, forItemID itemID: UUID) {
        guard let item = itemRow(withID: itemID) else { return }
        setCoverStatus(status, aspect: aspect, for: item)
    }

    private func setCoverStatus(
        _ status: CollectionCoverStatus, aspect: Double, for item: CollectionItem
    ) {
        guard item.coverState != status || item.coverAspect != aspect else { return }
        item.coverState = status
        item.coverAspect = aspect
        // 表紙の結果なら索引と控えのこの 1 冊だけを差し替える(`.pending` へ戻すのは結果ではないので、下の保存が並びの番号を進めて
        // 索引も控えも捨てる)。
        replaceInMemos(item.value)
        // `.pending` へ戻すのは「抽出して」の頼みなので、抽出役に積み直させる(結果の印は付けない)。
        saveAndNotify(bookID: item.bookID, isCoverResult: status != .pending)
    }

    /// 抽出をやり直させる(カバーの上書きが変わったとき)。`.pending`へ戻すだけで、
    /// 実際の抽出はCollectionCoverExtractorが行う。
    func markCoversPending(forBookID bookID: String) {
        let targets = itemRows(forBookID: bookID).filter { $0.coverState != .pending }
        guard !targets.isEmpty else { return }
        for item in targets { item.coverState = .pending }
        saveAndNotify(bookID: bookID)
    }

    /// これらの本のうち、抽出に**失敗した**登録だけを`.pending`へ戻す(表紙を出している`.ready`の登録は触らない)。保存と通知は1回だけ。
    ///
    /// ライブラリ機能が OFF の間に表紙の指定を変えた本の作り直しから呼ぶ(CollectionCoverExtractor.redoCoversChangedWhileDisabled)。
    /// `.failed`は表紙の指定を変えるまで二度と抽出されない印なので、指定が変わった本は ON の間の経路(`markCoversPending`)と同じく
    /// 試し直させる(2026-09-21 の監査の L1)。
    /// - Returns: `.pending`へ戻した登録。
    @discardableResult
    func markFailedCoversPending(forBookIDs bookIDs: [String]) -> [CollectionItemValue] {
        let targets = bookIDs.flatMap { itemRows(forBookID: $0) }.filter { $0.coverState == .failed }
        guard !targets.isEmpty else { return [] }
        for item in targets { item.coverState = .pending }
        saveAndNotify()
        return targets.map(itemValue)
    }

    /// 登録してある本すべてを、抽出のやり直し待ち(`.pending`)へ戻す。保存と通知は1回だけ。
    ///
    /// カバーの保存の仕方が変わったときの一度きりの移行(CollectionCoverExtractor.
    /// migrateCoverStorageIfNeeded)から呼ぶ。以前はbookIDごとにmarkCoversPending(forBookID:)を
    /// 回していたが、それだと冊数ぶんのsave()と通知が起動時(最初のウインドウが出る前)に走る
    /// (監査で指摘 2026-09-09)。
    func markAllCoversPending() {
        let targets = allItemRows().filter { $0.coverState != .pending }
        guard !targets.isEmpty else { return }
        for item in targets { item.coverState = .pending }
        saveAndNotify()
    }

    /// まだ抽出できていない本(coverStatus == pending)。CollectionCoverExtractor.refill()が使う。
    func itemsAwaitingCover() -> [CollectionItemValue] {
        allItemRows().filter { $0.coverState == .pending }.map(itemValue)
    }

    /// 指定したbookIDの登録の値(全コレクション横断。どのコレクションに入っているか ―― 段 5e-I)。
    func items(forBookID bookID: String) -> [CollectionItemValue] {
        itemRows(forBookID: bookID).map(itemValue)
    }

    /// 指定したbookIDの登録の行(窓口の中だけ ―― 段 5e-I)。
    private func itemRows(forBookID bookID: String) -> [CollectionItem] {
        itemsByBookID()[bookID] ?? []
    }

    // MARK: - 自動登録フォルダ

    /// 自動登録フォルダとして書くパス。**実体のパス**で、作り方は 2 つだけ(どちらも共通の手順 ―― CLAUDE.md「各機能が個別にパスを
    /// 管理しない」):
    /// - 利用者が選んだ・落としたフォルダ: `prepared(_:registeringIn:)` = 共通の登録の確かめ(`FileRecordStore.prepareFolderSettings` →
    ///   `FileRegistration.inspect`)。途中のリンクは OS の実体のパスに直し、**リンクそのもの・エイリアス・ゴミ箱の中のフォルダは断る**
    ///   (仕様 §8。ほかのフォルダの設定・コレクションの本・許可と同じ)。
    /// - 保存データの読み込みなど、書いてあるパスを写すとき: `recorded(path:)`(ファイルに触らない。綴りが実体と違えば、記録の判定の
    ///   「綴り違い」が付け替える ―― `registerFolderSettings` と同じ扱いで、共有にも触らない)。
    ///
    /// **2026-12-07 に自前の手順をやめた**(利用者の判断。網羅表 `docs/plans/file-identity-coverage-matrix-2026-12-07.md` の R6・R8、
    /// 振り分け `pr5-review-triage-2026-12-07.md`「網羅表から」): 以前は `AutoFolder.canonical` が自分でリンク(リンクそのものも)を辿り、
    /// 共有の段で辿るのをやめていた。共通の手順(シークレットフォルダはこちら)と NAS の共有の中のリンクで綴りが食い違い、自動登録
    /// フォルダの走査で見つけたシークレットフォルダの本が、文字列の照合から外れて記録されえた。
    ///
    /// 実体のパスで持つのは、走査役が足す本のパス・本のブックマークが解ける先と、同期の確認(本がフォルダの直下か)を同じ綴りで比べるため。
    nonisolated struct AutoFolder: Sendable, Equatable {
        let url: URL

        private init(url: URL) { self.url = url }

        /// 選んだ結果。断られたら理由を知らせる(`CollectionStore.refusedRegistrationMessage`)。
        enum Preparation: Sendable {
            case accepted(AutoFolder)
            case refused(FileRegistration.Refusal)

            var folder: AutoFolder? {
                if case .accepted(let folder) = self { return folder }
                return nil
            }
        }

        /// 利用者が選んだ・落としたフォルダを、共通の登録の確かめに通す(`FileIO` の上で確かめ、記録を登録する)。
        /// - Parameter records: 登録する記録の表(nil なら確かめと実体のパスだけ ―― 表を持たずに組んだストアのテスト)。
        static func prepared(_ url: URL, registeringIn records: FileRecordStore?) async -> Preparation {
            let preparation = await FileRecordStore.prepareFolderSettings([url], registeringIn: records)
            if let refusal = preparation.refused.first { return .refused(refusal) }
            let path = preparation.accepted.first?.path ?? MountTable.normalized(url.path)
            return .accepted(AutoFolder(url: URL(filePath: path, directoryHint: .isDirectory)))
        }

        /// 書いてあるパスを写す(保存データの読み込み。ファイルに触らない)。
        static func recorded(path: String) -> AutoFolder {
            AutoFolder(url: URL(filePath: MountTable.normalized(path), directoryHint: .isDirectory))
        }
    }

    /// 自動登録フォルダを設定する(nilで解除。ユーザー要望 2026-09-09)。パスは実体のパス(`AutoFolder`)。
    ///
    /// **解除しても、それまでに入った本はそのまま残す。** 自動で入ったか手で入れたかを
    /// 行に記録していない(区別する必要が出たことがない)し、仮に区別できたとしても、
    /// 設定を1つ外しただけで棚の中身が消えるのは取り消しの利かない破壊になる。
    ///
    /// `updatedAt`は動かさない ―― これは棚の中身でも見出しでもなく、棚の設定であるため
    /// (BookCollection.updatedAtのコメント参照。「更新順」の並びが設定を触るたびに
    /// 入れ替わるのは、並びの意味として読めない)。
    func setAutoFolder(_ folder: AutoFolder?, forCollectionID collectionID: UUID) {
        guard let collection = collectionRow(withID: collectionID) else { return }
        setAutoFolder(folder, for: collection)
    }

    private func setAutoFolder(_ folder: AutoFolder?, for collection: BookCollection) {
        let path = folder?.url.path
        guard collection.autoFolderPath != path else { return }
        collection.autoFolderPath = path
        saveAndNotify()
        // フォルダの設定も同定の記録に登録する(段 5。外での移動・「見つからない」の判定は共通の部品 ―― 仕様 §1)。
        if let path {
            let fileRecords = fileRecords
            Task { @MainActor in await fileRecords.registerFolderSettings([path]) }
        }
        reload()
        // 同期しているコレクションのフォルダを替えたら、確かめ直す(フォルダの外になった本を確認の一覧に載せる ―― syncReviewSweep)。
        forgetSyncAttention(of: collection)
        if collection.isSynced { scheduleExistenceRefresh() }
    }

    /// 自動登録フォルダと同期するかを切り替える(`BookCollection.autoFolderSyncs`)。`updatedAt` は動かさない(棚の設定。
    /// setAutoFolder と同じ)。
    func setAutoFolderSyncs(_ syncs: Bool, forCollectionID collectionID: UUID) {
        guard let collection = collectionRow(withID: collectionID) else { return }
        setAutoFolderSyncs(syncs, for: collection)
    }

    private func setAutoFolderSyncs(_ syncs: Bool, for collection: BookCollection) {
        guard collection.autoFolderSyncs != syncs else { return }
        collection.autoFolderSyncs = syncs
        saveAndNotify()
        reload()
        // 同期を始めたら確かめ直す(フォルダの外の本・見つからない本を確認の一覧に載せる ―― syncReviewSweep)。
        forgetSyncAttention(of: collection)
        if syncs { scheduleExistenceRefresh() }
    }

    /// アプリの中での移動・名前の変更に、自動登録フォルダを付いていかせる(2026-09-22 の監査。以前は付け替える先が無く、
    /// ファイルブラウザで自動登録フォルダの名前を変えると、自動登録が黙って止まった ―― docs/plans/fs-ui-consistency-audit.md の M4)。
    /// ライブラリ機能が OFF でも付け替える(設定を正しく保つ仕事。AppStores.applyLibraryFeature の決まり)。
    ///
    /// **覚えている本の場所(`locationByItemID` の `.found`)も、同じ知らせで同時に付け替える**(2026-12-06 のコードレビュー)。
    /// 同期の確認(`syncReviewItems`)はフォルダのパスと本の場所を比べるので、フォルダだけが新しいパスになると、次の実体の確認が
    /// 終わるまで全冊が「同期フォルダの外」に見えた(仕様の表の「フォルダの名前を変える → 何も尋ねない」に反する)。
    /// - Returns: 自動登録フォルダを書き換えたか。
    @discardableResult
    func relocateAutoFolders(using change: FileSystemChange) -> Bool {
        guard !change.relocations.isEmpty else { return false }
        relocateFoundLocations(using: change)
        var changed = false
        for collection in allCollections() {
            guard let path = collection.autoFolderPath,
                  let moved = change.relocatedPath(for: path).map(MountTable.normalized), moved != path else { continue }
            collection.autoFolderPath = moved
            changed = true
        }
        guard changed else { return false }
        saveAndNotify()
        reload()
        return true
    }

    /// 覚えている本の場所を、移動・名前の変更の知らせで付け替える(`relocateAutoFolders` が、フォルダと同時に呼ぶ)。
    private func relocateFoundLocations(using change: FileSystemChange) {
        guard !locationByItemID.isEmpty else { return }
        let relocator = change.relocator()
        var next = locationByItemID
        var changed = false
        for (id, location) in locationByItemID {
            guard let url = location.url, let moved = relocator.relocatedPath(for: url.path) else { continue }
            next[id] = .found(URL(filePath: moved, directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory))
            changed = true
        }
        guard changed else { return }
        syncAttentionCache = nil
        locationByItemID = next
    }

    /// 同期しているコレクションへ手で本を足そうとしたときの知らせ(`BookCollection.isSynced`)。
    nonisolated static func syncedAddRefusal(collectionName: String, locale: Locale) -> String {
        String(
            format: String(
                localized: "“%@” is synced with a folder, so books can’t be added to it by hand. Put them in that folder instead.",
                language: locale),
            collectionName)
    }

    /// 同期しているコレクションから手で本を外そうとしたときの知らせ。
    nonisolated static func syncedRemoveRefusal(collectionName: String, locale: Locale) -> String {
        String(
            format: String(
                localized: "“%@” is synced with a folder, so books can’t be removed from it by hand. Move them out of that folder instead.",
                language: locale),
            collectionName)
    }

    /// 本のパスが同期フォルダの直下か(文字列だけで見る。ファイルには触らない)。同期フォルダは実体のパス(`AutoFolder`)で持つので、
    /// 本のパス(ブックマークが解けた先)とそのまま比べられる。揃えるのは 2 つだけ: Unicode の正規化(ネットワークの共有の上の
    /// フォルダは打ったままの綴りで持つ ―― `AutoFolder`)と、頭の `/private` の有無(`MountTable.comparable`)。
    ///
    /// 何冊もの本を同じフォルダと比べる(14 回目のコードレビュー): フォルダの鍵は 1 回だけ作り、本の親の
    /// 判定は親の文字列ごとに覚える(同じフォルダの本は親が同じ)。1 冊ごとにフォルダのパスを整え直すと、1 万冊の同期
    /// コレクションで走査のたび・設定の欄の 1 打鍵ごとに、メインアクターの上で万単位の正規化が走った。
    /// 比べる形は綴りの対応表(`PathSpellings`。リンクのよく使う項目の下の綴りを実体の綴りへ写す ―― 2026-12-06、§16-A1)を通す。
    nonisolated struct DirectChildMatcher {
        private let folderKey: String
        private let spellings: PathSpellings
        private var verdicts: [String: Bool] = [:]

        init(folderPath: String, spellings: PathSpellings = .appWide) {
            self.spellings = spellings
            folderKey = spellings.comparable(folderPath)
        }

        mutating func contains(_ bookID: String) -> Bool {
            let parent = (bookID as NSString).deletingLastPathComponent
            if let known = verdicts[parent] { return known }
            let verdict = spellings.comparable(parent) == folderKey
            verdicts[parent] = verdict
            return verdict
        }
    }

    /// 自動登録フォルダが設定されているコレクション(走査役が使う)。
    ///
    /// SwiftDataのモデルはメインアクターの外へ渡せないので、**idとURLの組**にして返す
    /// (scheduleExistenceRefreshが行をUUIDとDataへ写し取っているのと同じ理由)。
    func autoFolderTargets() -> [(id: UUID, folder: URL)] {
        allCollections().compactMap { collection in
            collection.autoFolderURL.map { (id: collection.id, folder: $0) }
        }
    }

    /// このコレクションに**まだ入っていない**URLだけを残す(走査役が使う)。
    ///
    /// 重複はinsertItemsがパス/iノードで弾くので通してしまっても結果は同じだが、
    /// そこへ行き着く前に`makePendingItem`が1件ずつセキュリティスコープ付きブックマークを
    /// 作ってしまう。走査は繰り返し走るものなので、既に入っている本のぶんを毎回作り直さない。
    func unregisteredURLs(_ urls: [URL], inCollectionID collectionID: UUID) -> [URL] {
        guard let collection = collectionRow(withID: collectionID) else { return urls }
        return unregisteredURLs(urls, in: collection)
    }

    private func unregisteredURLs(_ urls: [URL], in collection: BookCollection) -> [URL] {
        let known = Set(collection.items.map(\.bookID))
        return urls.filter { !known.contains($0.path) }
    }

    // MARK: - 移動・リネームへの追従

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> { Set(allItemRows().map(\.bookID)) }

    /// アプリ自身が移した・名前を変えた本の棚の行を新しいパスへ付け替える(BookRelocationPlan の型コメント)。
    /// **本そのものの名前が変わったときは、キャプション(`title`)も新しいファイル名にする**(`reconcileBookIDIfMoved` と同じ理由。
    /// 付いていたのがファイル名から決まる題のときだけ ―― 取り込みなどで別の題が入っている行は触らない)。
    /// - Returns: 付け替えた行の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        let items = allItemRows()
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない)。
        let moves = plan.moves(present: Set(items.map(\.bookID)))
        var relocated = 0
        for item in items {
            guard let new = moves[item.bookID] else { continue }
            let old = item.bookID
            item.bookID = new
            for isDirectory in [false, true] where item.title == BookRelocationPlan.derivedTitle(forBookID: old, isDirectory: isDirectory) {
                item.title = BookRelocationPlan.derivedTitle(forBookID: new, isDirectory: plan.directoryBookIDs.contains(new))
                break
            }
            // 手がかり(識別子・ブックマーク)は書き直さない(段 8b。記録の付け替えがブックマークを取り直す)。
            relocated += 1
        }
        guard relocated > 0 else { return 0 }
        cachedItemsByBookID = nil
        cachedItemPaths = nil
        saveAndNotify()
        return relocated
    }

    /// 本を開けたときに、その本の識別子を同定の記録へ入れる(まだ無いときだけ。LayoutStore・BookmarkStore の同名と同じ)。
    /// 段 8b から行には書かない(以前は識別子を持たない古い行に補完していた)。コレクションに無い本は何もしない。
    func backfillFileNodeIdentifier(forBookID bookID: String, identifier: FileNodeIdentifier) {
        guard !itemRows(forBookID: bookID).isEmpty,
              fileRecords.adoptIfMissing(path: bookID, bookmark: nil, identifier: identifier) else { return }
        fileRecords.save()
    }

    // MARK: - 開く前のURL解決・存在確認

    /// キャッシュ済みの存在確認結果。**ファイルアクセスを一切行わない**ので、一覧の描画から
    /// 自由に呼んでよい。まだ確認できていない項目は「存在する」として扱う
    /// (起動直後に全部が消えたように見せない)。
    func cachedFileExists(forItemID itemID: UUID) -> Bool {
        locationByItemID[itemID]?.exists ?? true
    }

    /// 確認済みの「どうなっているか」。まだ確認できていない本はnil
    /// (「本が見つかりません」の文言を理由ごとに変えるために使う)。
    func cachedLocation(forItemID itemID: UUID) -> BookLocation? {
        locationByItemID[itemID]
    }

    /// 1冊ぶんの「どうなっているか」をその場で割り出す(同定の共通の判定。**判定はファイルに触るので FileIO の上で** ―― 以前は
    /// 「1件だけなのでメインアクター上で構わない」としてメインで同期に解いていたが、応答しない共有では 30 秒止まる。CLAUDE.md の
    /// 決定 18。2026-12-06)。一覧の淡い表示に使う一括の確認は`scheduleExistenceRefresh`のほう。
    func location(forItemID itemID: UUID) async -> BookLocation {
        guard let item = itemRow(withID: itemID) else { return .unreachable }
        return await location(for: item)
    }

    private func location(for item: CollectionItem) async -> BookLocation {
        adoptRecord(for: item)
        guard let probe = fileRecords.probe(forPath: item.bookID) else { return .unreachable }
        let status = await FileIO.perform { FileJudgement.judge(probe, context: .current()) }
        return BookLocation(status, recordedPath: probe.path, isDirectory: probe.isDirectory)
    }

    /// 本へ届くためのブックマーク(**同定の記録のもの**。2026-12-06、計画の段 3・段 9a)。記録が無い・ブックマークを持たない本は nil
    /// (パスで確かめる)。行は手がかりを持たない(世代 9 で列を外した。以前の版の値は `StoreHintMigration` が記録へ写した)。
    /// ファイルには触らない(値の写しを読むだけ)。
    func bookmarkData(forItemID itemID: UUID) -> Data? {
        itemRow(withID: itemID).flatMap { bookmarkData(for: $0) }
    }

    private func bookmarkData(for item: CollectionItem) -> Data? {
        fileRecords.probe(forPath: item.bookID)?.bookmark
    }

    /// 保存データから本の場所を割り出す口(`StoredBookLocator`)の材料。手がかりは同定の記録のブックマークだけ。
    func locatorMaterial(forItemID itemID: UUID) -> StoredBookLocator.Material? {
        itemRow(withID: itemID).map { locatorMaterial(for: $0) }
    }

    private func locatorMaterial(for item: CollectionItem) -> StoredBookLocator.Material {
        StoredBookLocator.Material(bookID: item.bookID, bookmarks: bookmarkData(for: item).map { [$0] } ?? [])
    }

    /// 行の同定の記録。無ければパスだけの記録を作る(保存データの読み込みで手がかりの無い行を足したとき・写し取りの走らないテスト。
    /// ファイルには触らない)。種類は、書庫・PDF・EPUB の拡張子でなければフォルダ(BookFileName の決まり)。
    @discardableResult
    func adoptRecord(forItemID itemID: UUID, saving: Bool = true) -> FileRecordValue? {
        guard let item = itemRow(withID: itemID) else { return nil }
        adoptRecord(for: item, saving: saving)
        return fileRecords.record(forPath: item.bookID)
    }

    /// 値は作らない(確かめで記録の無い行ごとに呼ぶ ―― 2026-12-08、段 5f のレビュー R5f-1)。
    private func adoptRecord(for item: CollectionItem, saving: Bool = true) {
        guard !fileRecords.hasRecord(forPath: item.bookID) else { return }
        fileRecords.register(FileRegistration.Facts(
            path: item.bookID, isDirectory: BookFileName.bookExtension(forBookID: item.bookID).isEmpty,
            bookmark: nil, node: nil), saving: saving)
    }

    /// ライブラリ機能のON/OFF(`isLibraryFeatureEnabled`のコメント)。ONへ戻ったら、止めていた存在確認をその場で1回走らせる。
    /// OFFにしたら、走っている存在確認も途中でやめる(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の §4 ―― 以前は残りの全冊ぶんの
    /// ブックマーク解決と stat を最後までやった)。途中までの結果は捨てる(`abandonExistenceRefresh`)。
    func setLibraryFeatureEnabled(_ isEnabled: Bool) {
        guard isEnabled != isLibraryFeatureEnabled else { return }
        isLibraryFeatureEnabled = isEnabled
        if isEnabled {
            scheduleExistenceRefresh()
        } else {
            existenceRefreshTask?.cancel()
            // 全行の写し・控えも手放す(2026-10-25 のリークの点検)。OFF の間も保存データを正しく保つ仕事(BookRecordRelocator・
            // KnownBooks)は `allItems()` を引くので、そのときにまた読む。
            invalidateLookupCaches()
        }
    }

    /// 全登録の実体確認を非同期に予約する。
    ///
    /// - Parameter judges: 同定の記録に判定を頼むか。false は、判定が済んだ直後に、その答えから組み直すとき
    ///   (`handleJudgementFinished`)。そのときも、答えのまだ無い本(写したばかりの記録)の分だけは頼む。
    func scheduleExistenceRefresh(judges: Bool = true) {
        // ライブラリ機能がOFFの間は確かめない(結果を見る画面がどこにも無い。isLibraryFeatureEnabledのコメント)。
        guard isLibraryFeatureEnabled, !didRelease else { return }
        guard !isRefreshingExistence else {
            needsAnotherExistenceRefresh = true
            if judges { anotherExistenceRefreshJudges = true }
            return
        }
        isRefreshingExistence = true
        existenceRefreshHasReadStatuses = false
        // 確かめは同定の記録の判定(FileRecordStore)で行う(2026-12-06、計画の段 2)。以前はここで行ごとのブックマークを解いて
        // 自前で割り出していた(BookLocationResolver)。記録の無い行は行の値から写す。判定はパスを先に見るので、在る本はブックマークを
        // 解かない(1,000 冊で数 ms ―― review §4-8)。
        // 行の id とパスは値の写し(`cachedItemPaths`)から読み、記録の側も値の写し(probe)から読む ―― SwiftData の属性の読み出しは
        // 重く、1 万冊でメインアクターが秒単位になった(2026-12-06、段 2 の実機確認の sample)。
        let itemPaths: [(id: UUID, path: String)]
        if let cachedItemPaths {
            itemPaths = cachedItemPaths
        } else {
            itemPaths = allItemRows().map { (id: $0.id, path: MountTable.normalized($0.bookID)) }
            cachedItemPaths = itemPaths
        }
        var recordedPaths: [UUID: String] = [:]
        var isDirectoryByPath: [String: Bool] = [:]
        var adopted = false
        for (id, path) in itemPaths {
            var probe = fileRecords.probe(forPath: path)
            // 範囲外(PR #5 の振り分けの 7 回目): 記録が先に動き行がまだ古いパスにあるすき間(insertItems のコメント)にここへ来ると、古い
            // パスにパスだけの記録を作る。すき間は数 ms で現実には起きにくく、その記録は次の起動の掃除で消える(保存データには触れない)。
            if probe == nil, let item = itemRow(withID: id) {
                adoptRecord(for: item, saving: false)
                probe = fileRecords.probe(forPath: path)
                adopted = true
            }
            recordedPaths[id] = path
            isDirectoryByPath[path] = probe?.isDirectory ?? false
        }
        // 写した記録はまとめて 1 回だけ保存する(register の saving のコメント)。
        if adopted { fileRecords.save() }
        // 同期しているコレクションのフォルダ(パス)。様子は本と同じ共通の判定で決める(SyncFolderStatus.init。段 5)。
        let syncFolders: [UUID: String] = Dictionary(
            allCollections().compactMap { collection -> (UUID, String)? in
                guard collection.isSynced, let path = collection.autoFolderPath else { return nil }
                return (collection.id, MountTable.normalized(path))
            }, uniquingKeysWith: { first, _ in first })
        guard !itemPaths.isEmpty || !syncFolders.isEmpty else {
            isRefreshingExistence = false
            if !locationByItemID.isEmpty { locationByItemID = [:] }
            if !fileDatesByItemID.isEmpty { fileDatesByItemID = [:] }
            publishSyncAttention(folderStatuses: [:], inTrash: [])
            return
        }
        // 同期フォルダも同じ判定の回に入れる(フォルダの設定も同定の記録 ―― 段 5)。記録のまだ無いフォルダ(登録の前)は入れない:
        // 判定は記録だけを確かめるので、入れると答えが出ないまま毎回頼み直し、判定の終わり → 組み直し → 頼み直しが回り続ける。
        // `self.` は省かない: 下の `let fileRecords` より前の閉包が同じ名前を捕まえると、CI の Xcode 26.6 は
        // 「宣言より前に捕まえた」としてエラーにする(Xcode 27 は通す。2026-12-07 の PR #5 の CI)。
        let syncFolderPaths = Set(syncFolders.values).filter { self.fileRecords.probe(forPath: $0) != nil }
        let paths = Set(recordedPaths.values).union(syncFolderPaths)
        let fileRecords = fileRecords
        existenceRefreshTask = Task { [weak self] in
            struct Outcome: Sendable {
                let dates: [UUID: BookFileDates]
            }
            let requested = judges ? paths : paths.filter { fileRecords.statusByPath[$0] == nil }
            if !requested.isEmpty {
                fileRecords.scheduleJudgement(paths: requested)
                await fileRecords.waitForJudgement()
            }
            guard let self, !Task.isCancelled, self.isLibraryFeatureEnabled, !self.didRelease else {
                self?.abandonExistenceRefresh()
                return
            }
            // 判定の答えを、行ごとの `BookLocation` へ写す(画面と文言は今までのまま。BookLocation.init(_:recordedPath:isDirectory:))。
            let statuses = fileRecords.statusByPath
            self.existenceRefreshHasReadStatuses = true
            var locations: [UUID: BookLocation] = [:]
            var inTrash: Set<UUID> = []
            var found: [UUID: URL] = [:]
            for (id, path) in recordedPaths {
                guard let status = statuses[path] else { continue }
                let location = BookLocation(status, recordedPath: path, isDirectory: isDirectoryByPath[path] ?? false)
                locations[id] = location
                // 見つからない本のうち、ゴミ箱の中にあるもの(戻せるので、同期でも尋ねない)。
                if status == .inTrash { inTrash.insert(id) }
                if let url = location.url { found[id] = url }
            }
            // 確かめ(日付の読み取り・同期フォルダの様子)はブロッキングする I/O なので FileIO の上で(2026-10-06 の応答性の点検 R7)。
            // 取り消し(ライブラリ機能を OFF にした)は FileIO が中の旗へ橋渡しする。
            let foundURLs = found
            let outcome = await FileIO.perform(qos: .utility) { () -> Outcome? in
                var dates: [UUID: BookFileDates] = [:]
                for (id, url) in foundURLs {
                    guard !Cancellation.isRequestedInCurrentScope else { return nil }
                    // 実体に届いた本だけ、ついでに作成日・変更日を読む(fileDatesByItemIDのコメント)。属性はサンドボックスの中でも
                    // 許可なしで読める(実測 review §4-8)ので、スコープは開けない。
                    dates[id] = BookFileDates.read(at: url)
                }
                return Outcome(dates: dates)
            }
            // 途中でやめた結果は一部の本しか含まないので、公開しない。
            guard let outcome, !Task.isCancelled else {
                self.abandonExistenceRefresh()
                return
            }
            // 同期フォルダの様子(段 5): フォルダの設定も同定の記録なので、本と同じ判定の答えを読む(記録の無いフォルダは「まだ分からない」)。
            let folderStatuses = syncFolders.mapValues { SyncFolderStatus(statuses[$0]) }
            self.finishExistenceRefresh(locations, fileDates: outcome.dates)
            // 確かめている間にフォルダや同期を替えたコレクションには、その回の結果を当てない(前のフォルダの様子で一覧に載せない)。
            let current = Set(self.allCollections().filter { collection in
                collection.isSynced && collection.autoFolderPath.map(MountTable.normalized) == syncFolders[collection.id]
            }.map(\.id))
            self.publishSyncAttention(
                folderStatuses: folderStatuses.filter { current.contains($0.key) }, inTrash: inTrash)
        }
    }

    /// 途中でやめた存在確認の後始末。結果は捨て、やめている間に頼まれたぶん(すぐ ON へ戻された)があれば最初からやり直す。
    private func abandonExistenceRefresh() {
        isRefreshingExistence = false
        existenceRefreshTask = nil
        if needsAnotherExistenceRefresh {
            needsAnotherExistenceRefresh = false
            let judges = anotherExistenceRefreshJudges
            anotherExistenceRefreshJudges = false
            scheduleExistenceRefresh(judges: judges)
        }
    }

    /// 予約した存在確認が終わるまで待つ(**テストのための口**。時間ではなく仕事の終わりで待つ。
    /// ViewerViewModel.settleと同じ考え方)。待っている間に予約し直されたぶんも待つ。
    func settleExistenceRefresh() async {
        while let task = existenceRefreshTask {
            await task.value
        }
    }

    /// 確かめの結果を公開する。**別の場所に見つかった本(アプリの外で名前を変えた・移した本)の付け替えは、ここでは流さない**
    /// ―― 判定(FileRecordStore)が見つけた移動を、アプリの中の移動と同じ知らせ(`FileSystemChangeCenter`)へ流す
    /// (2026-12-06、計画の段 2。以前はこのストアが `onBooksFoundAtNewPaths` で付け替え役へ渡していた)。
    private func finishExistenceRefresh(_ result: [UUID: BookLocation], fileDates: [UUID: BookFileDates]) {
        isRefreshingExistence = false
        existenceRefreshTask = nil
        defer {
            if needsAnotherExistenceRefresh {
                needsAnotherExistenceRefresh = false
                let judges = anotherExistenceRefreshJudges
                anotherExistenceRefreshJudges = false
                scheduleExistenceRefresh(judges: judges)
            }
        }
        // 消えた登録の「表紙を作り直した回数」は捨てる(2026-10-25 のリークの点検。消す所が無く、起動の間ずっと増えた)。
        // 確かめは全登録をなめるので、ここが全体を見直すのに合う。
        if !coverRevisionByItemID.isEmpty {
            let liveIDs = Set(allItemRows().map(\.id))
            coverRevisionByItemID = coverRevisionByItemID.filter { liveIDs.contains($0.key) }
        }
        // @Publishedは値が同じでも代入のたびに発火するため、変化したときだけ代入する。
        // 日付を先に入れる ―― locationByItemIDの購読者(抽出の待ち行列)より、並びに使う値が
        // 先に揃っているほうが、描き直しが1回で済む。
        if fileDates != fileDatesByItemID { fileDatesByItemID = fileDates }
        guard result != locationByItemID else { return }
        locationByItemID = result
    }

    // MARK: - フォルダとの同期(2026-12-05)

    /// 同期しているコレクションがあるか(走査役が、実体の確認も頼むかを決める)。
    var hasSyncedCollections: Bool { allCollections().contains { $0.isSynced } }

    /// 同期フォルダの様子(docs/14「同期」の状況の表)。**フォルダの設定も同定の記録なので、本と同じ共通の判定の答えから決める**
    /// (2026-12-06、計画の段 5。以前はこのストアがボリュームの記録・許可・ブックマークの控えから自前で割り出していた ――
    /// `SyncFolderProbe`・`syncFolderStatus`・`autoFolderVolume`。その列は世代 9 で外した)。
    nonisolated enum SyncFolderStatus: Sendable, Equatable {
        /// そのパスにフォルダが在る。フォルダの外の本・見つからない本を尋ねる。
        case present
        /// 見つからない(ボリュームは繋がっていて、パスに無く、ブックマークでも追えない)。コレクションを削除するか尋ねる。
        case missing
        /// それ以外: 未接続・確かめられない・動いた(共通の付け替えを待つ)・ゴミ箱の中・まだ確かめていない。何もしない。
        case unknown

        init(_ status: FileJudgement.Status?) {
            switch status {
            case .present?: self = .present
            case .missing?: self = .missing
            default: self = .unknown
            }
        }
    }

    /// 同期フォルダが見つからないコレクション(確認の一覧に削除の候補として並べる)。
    @Published private(set) var missingSyncFolderCollectionIDs: Set<UUID> = []
    /// `.missing` の本のうち、ゴミ箱の中にあるもの(同期でも尋ねない ―― まだ戻せる)。
    @Published private(set) var inTrashItemIDs: Set<UUID> = []
    /// 同期フォルダがそのパスに在るコレクション。フォルダの外の本・見つからない本を尋ねるのはここだけ(フォルダが無い・読めない・
    /// 動いた間は尋ねない)。帯・左ペインの印が読むので、変わったら知らせる。
    /// (読むのはこのストアと、「見つからない項目…」を押せるかの写し ―― HomeMenuDirectoryStore が購読する。)
    @Published private(set) var presentSyncFolderIDs: Set<UUID> = []

    /// フォルダ・同期の設定を替えたコレクションの、前の様子を忘れる(次の確認の結果が出るまで、帯・一覧に載せない)。
    private func forgetSyncAttention(of collection: BookCollection) {
        syncAttentionCache = nil
        if missingSyncFolderCollectionIDs.contains(collection.id) { missingSyncFolderCollectionIDs.remove(collection.id) }
        if presentSyncFolderIDs.contains(collection.id) { presentSyncFolderIDs.remove(collection.id) }
    }

    private func publishSyncAttention(
        folderStatuses: [UUID: SyncFolderStatus], inTrash: Set<UUID>
    ) {
        let missing = Set(folderStatuses.filter { $0.value == .missing }.keys)
        syncAttentionCache = nil
        let present = Set(folderStatuses.filter { $0.value == .present }.keys)
        if present != presentSyncFolderIDs { presentSyncFolderIDs = present }
        if inTrash != inTrashItemIDs { inTrashItemIDs = inTrash }
        if missing != missingSyncFolderCollectionIDs { missingSyncFolderCollectionIDs = missing }
    }

    /// 同期しているコレクションで、確認してほしい本(docs/14「同期」 ―― **外すものはすべて確認の一覧を通す**。2026-12-06、利用者の
    /// 決定)。同期フォルダがそのパスに在るときだけ。判定は既存の `BookLocation` をそのまま使う:
    /// - `.found` で、見つかった場所がフォルダの外(フォルダの外へ移した・元から外に在った)→ `.outsideFolder`
    /// - `.missing` で、ゴミ箱の中でない(削除した・ゴミ箱を空にした)→ `.missing`
    /// - それ以外(ゴミ箱の中・ボリュームが外れている・場所を確定できない)→ 尋ねない(今までどおり淡く出る)
    func syncReviewItems(inCollectionID collectionID: UUID) -> [(item: CollectionItemValue, reason: MissingBookSweep.Reason)] {
        (collectionRow(withID: collectionID).map { syncReviewItems(in: $0) } ?? []).map { (itemValue($0.item), $0.reason) }
    }

    private func syncReviewItems(in collection: BookCollection) -> [(item: CollectionItem, reason: MissingBookSweep.Reason)] {
        guard collection.isSynced, let folderPath = collection.autoFolderPath,
              presentSyncFolderIDs.contains(collection.id)
        else { return [] }
        // 同期フォルダは実体のパス(AutoFolder)なので、見つかった場所(ブックマークが解けた実体のパス)とそのまま比べる。
        var matcher = DirectChildMatcher(folderPath: folderPath)
        return collection.items.compactMap { item in
            switch locationByItemID[item.id] {
            case .found(let url)?:
                return matcher.contains(url.path) ? nil : (item, .outsideFolder)
            case .missing?:
                return inTrashItemIDs.contains(item.id) ? nil : (item, .missing)
            default:
                return nil
            }
        }
    }

    /// 決めてほしいことがあるコレクション(同期フォルダが見つからない・確認してほしい本がある)か。帯と左ペインの行の印
    /// (行ごとに全冊をなめないよう、確認の結果・本の出入りが変わるまで覚える)。
    func needsSyncAttention(collectionID: UUID) -> Bool {
        collectionRow(withID: collectionID).map { needsSyncAttention($0) } ?? false
    }

    private func needsSyncAttention(_ collection: BookCollection) -> Bool {
        if syncAttentionCache == nil {
            syncAttentionCache = Set(allCollections().filter { isSyncFolderMissing($0) || !syncReviewItems(in: $0).isEmpty }.map(\.id))
        }
        return syncAttentionCache?.contains(collection.id) ?? false
    }
    private var syncAttentionCache: Set<UUID>? {
        // 捨てるとき(本の場所・出入り・同期の様子が変わった)は、「見つからない項目…」を押せるかの控えも捨てる(同じ入力で決まる)。
        didSet { if syncAttentionCache == nil { hasItemsToReviewCache = nil } }
    }
    /// `hasItemsToReview` の控え(2026-12-07、PR #5 のレビュー: メニューの写しは表紙を 1 枚作るたびに読み直すので、そのたびに同期
    /// しているコレクションの全冊の id を読んでいた)。捨てるのは `syncAttentionCache` と同じ時(本の場所 `locationByItemID`・出入り
    /// `invalidateLookupCaches`・同期の様子 `publishSyncAttention` / `forgetSyncAttention`)。
    private var hasItemsToReviewCache: Bool?

    /// 同期フォルダが見つからないか。
    func isSyncFolderMissing(collectionID: UUID) -> Bool {
        collectionRow(withID: collectionID).map { isSyncFolderMissing($0) } ?? false
    }

    private func isSyncFolderMissing(_ collection: BookCollection) -> Bool {
        collection.isSynced && missingSyncFolderCollectionIDs.contains(collection.id)
    }

    // MARK: - 見つからない本の掃除

    /// 起動時に「コレクションから外しますか」と尋ねる材料(ユーザー要望 2026-09-10)。
    ///
    /// 対象は`BookLocation.missing`の本だけ ―― **ボリュームは付いているのに、ブックマークでも
    /// 記録してあるパスでも実体に届かない**本に限る。外付けを外しているだけの本
    /// (`.volumeUnavailable`)や、ブックマークが使えなくなっただけの本(`.unreachable`)は
    /// 入らない(判定の根拠はBookLocationの型コメント)。
    ///
    /// 実体確認が済んでいない本(辞書に無い)も入らない。呼ぶ側は
    /// `settleExistenceRefresh()`で確認の完了を待ってから呼ぶこと。
    struct MissingBookSweep: Equatable, Identifiable {
        /// シートを出すたびに別のもの(`.sheet(item:)`)。
        let id = UUID()
        /// 外す本1冊。シートに並べるための表示用の値で、モデルへの参照は持たない
        /// (シートを開いている間に別のウインドウが消していることがあるため、実行時にidから
        /// 引き直す。CollectionDetailViewの「本が見つかりません」と同じ作り)。
        struct Book: Equatable, Identifiable {
            let id: UUID
            let title: String
            let path: String
            let collectionName: String
            var collectionID: UUID?
            /// 同期の確認の一覧で、なぜ尋ねるか(起動時の掃除の一覧では nil ―― どれも見つからない本)。
            var reason: Reason?
            /// 行に「場所を指定…」を出すか(見つからない本で、ゴミ箱の中ではない ―― `FileJudgement.Status.offersLocating`)。
            var offersLocating = false
            /// 尋ねたときに、同期しているコレクションの本だったか。外すときに今の状態と比べ、変わった本は外さない
            /// (`missingBookSweepPlan`)。1 つの一覧に両方が並ぶ(ホームのメニューの「見つからない項目…」)ので、本ごとに持つ。
            var wasSynced = false
        }
        enum Reason: Equatable {
            /// 同期フォルダの外に在る(フォルダの外へ移した・元から外に在った)。
            case outsideFolder
            /// 見つからない(削除した・ゴミ箱を空にした)。
            case missing
            /// 「場所を指定…」で選んだ先の本が、すでにコレクションに入っている(そのため付け替えられなかった ―― 付け替えの決まり
            /// `BookRelocationPlan.moves`: 移った先に行がある表は付け替えない)。
            case alreadyInCollection
        }
        /// 同期フォルダが見つからないコレクション(同期の一覧だけ。チェックしたものを削除する)。
        struct GoneFolderCollection: Equatable, Identifiable {
            let id: UUID
            let name: String
            let folderPath: String
        }

        var books: [Book] = []
        var goneFolderCollections: [GoneFolderCollection] = []
        /// 同期しているコレクションの本の一覧か(外した本を取り消しで同期しているコレクションへ戻せるように ――
        /// ItemRemovalRecord.includesSynced)。
        var includesSynced = false
        /// 中の本が全部なくなるため、一緒に削除されるコレクションの名前(表示用)。
        var emptiedCollectionNames: [String] = []
        /// 同じコレクションの id。実行時に消してよいのは**ここに挙げた(シートで名指しした)コレクションだけ**
        /// (2026-10-04 の監査 H-12。`applyMissingBookSweep` のコメント)。
        var emptiedCollectionIDs: Set<UUID> = []

        /// 見つからないフォルダの設定(ホームのメニューの「見つからない項目…」だけ。行は「場所を指定…」だけ ―― 設定を外すのは
        /// それぞれの設定の画面で。仕様 §7。段 5)。
        var missingFolders: [MissingFolderSettings.Entry] = []

        var isEmpty: Bool { books.isEmpty && goneFolderCollections.isEmpty && missingFolders.isEmpty }
        /// 外す・削除するものがあるか(無ければ「場所を指定…」だけの一覧)。
        var hasRemovableItems: Bool { !books.isEmpty || !goneFolderCollections.isEmpty }
    }

    /// 掃除の候補を数える(何も消さない)。
    func missingBookSweep() -> MissingBookSweep {
        var sweep = MissingBookSweep()
        var missingCountByCollectionID: [UUID: Int] = [:]
        for item in allItemRows() {
            guard locationByItemID[item.id] == .missing else { continue }
            let collection = item.collection
            // フォルダと同期しているコレクションの本は尋ねない(同期の確認の一覧で尋ねる ―― syncReviewSweep。ここで外すと、空に
            // なった同期のコレクションまで「全部なくなる」として削除する)。
            if collection?.isSynced == true { continue }
            sweep.books.append(
                MissingBookSweep.Book(
                    id: item.id, title: item.title, path: item.bookID,
                    collectionName: collection?.name ?? "", collectionID: collection?.id,
                    offersLocating: !inTrashItemIDs.contains(item.id)
                )
            )
            if let collection { missingCountByCollectionID[collection.id, default: 0] += 1 }
        }
        guard !sweep.books.isEmpty else { return sweep }
        // 「全部なくなる」の判定は、そのコレクションの冊数と突き合わせる。
        for collection in allCollections() {
            guard let missingCount = missingCountByCollectionID[collection.id],
                  missingCount == collection.items.count
            else { continue }
            sweep.emptiedCollectionNames.append(collection.name)
            sweep.emptiedCollectionIDs.insert(collection.id)
        }
        // コレクションごとにまとめ、その中は名前順(シートで読める並びにする)。
        sweep.books.sort {
            let byCollection = $0.collectionName.localizedStandardCompare($1.collectionName)
            if byCollection != .orderedSame { return byCollection == .orderedAscending }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        sweep.emptiedCollectionNames.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return sweep
    }

    /// 同期しているコレクションで尋ねること(フォルダの外の本・見つからない本・見つからない同期フォルダ)の一覧。同期している
    /// **全コレクション**の分をまとめ、`first` のコレクションの分を先頭に並べる(docs/14「同期」の尋ね方)。同期しているコレクションは
    /// 空になっても残すので、「一緒に削除されるコレクション」は無い。
    func syncReviewSweep(first: UUID? = nil) -> MissingBookSweep {
        var sweep = MissingBookSweep()
        sweep.includesSynced = true
        let synced = allCollections().filter(\.isSynced).sorted {
            if ($0.id == first) != ($1.id == first) { return $0.id == first }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        for collection in synced {
            if isSyncFolderMissing(collection) {
                sweep.goneFolderCollections.append(.init(
                    id: collection.id, name: collection.name, folderPath: collection.autoFolderPath ?? ""))
                continue
            }
            let entries = syncReviewItems(in: collection)
                .sorted { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
            sweep.books += entries.map {
                .init(id: $0.item.id, title: $0.item.title, path: $0.item.bookID, collectionName: collection.name,
                      collectionID: collection.id, reason: $0.reason,
                      offersLocating: $0.reason == .missing && !inTrashItemIDs.contains($0.item.id), wasSynced: true)
            }
        }
        return sweep
    }

    /// ホームのメニューの「見つからない項目…」の一覧(仕様 §7: 見つからないものの一覧を 1 つの部品で)。起動時の一覧(同期していない
    /// コレクションの見つからない本)と同期の確認(同期しているコレクション)を 1 つに並べる。外すときの確かめは本ごと(`wasSynced`)。
    func homeMenuReviewSweep() -> MissingBookSweep {
        var sweep = missingBookSweep()
        let synced = syncReviewSweep()
        sweep.books += synced.books
        sweep.goneFolderCollections = synced.goneFolderCollections
        sweep.includesSynced = !synced.isEmpty
        return sweep
    }

    /// ホームのメニューの「見つからない項目…」を押せるか(並べるものがあるか)。**一覧(`homeMenuReviewSweep`)と同じ決まりで数える**:
    /// 同期していないコレクションの見つからない本(ゴミ箱の中も並ぶ ―― `missingBookSweep`)と、同期の確認(`needsSyncAttention`)。
    /// 以前は見つからない本を同期しているかを問わず数え、同期しているコレクションの本をゴミ箱へ入れただけで押せるのに、開くと一覧が空で
    /// ビープだけだった(2026-12-07、PR #5 のレビュー)。読むのは確かめの答え(`locationByItemID`)と、同期しているコレクションの本の id
    /// だけ(見つからない本があるときだけ。控えが無いときは、帯の印と同じく 1 回組む)。
    var hasItemsToReview: Bool {
        if let hasItemsToReviewCache { return hasItemsToReviewCache }
        let synced = allCollections().filter(\.isSynced)
        var answer = false
        if locationByItemID.values.contains(.missing) {
            let syncedItemIDs = Set(synced.flatMap { $0.items.map(\.id) })
            answer = locationByItemID.contains { $0.value == .missing && !syncedItemIDs.contains($0.key) }
        }
        if !answer { answer = synced.contains { needsSyncAttention($0) } }
        // `needsSyncAttention` が `syncAttentionCache` を作る(didSet は nil でないので控えを捨てない)。その後で控える。
        hasItemsToReviewCache = answer
        return answer
    }

    /// 「場所を指定…」で付け替えられなかったコレクションの本(選んだ先の本がすでにコレクションに入っている)を、外すかを尋ねる一覧
    /// (`FileLocating`)。黙って外さない(利用者の決まり 2026-12-06: 外すものは必ず理由つきの一覧で尋ねる)。空になるコレクションは
    /// 名指ししない ―― 外しても削除はしない。
    func alreadyInCollectionSweep(bookIDs: [String]) -> MissingBookSweep {
        var sweep = MissingBookSweep()
        for bookID in bookIDs {
            for item in itemRows(forBookID: bookID) {
                let collection = item.collection
                let synced = collection?.isSynced == true
                if synced { sweep.includesSynced = true }
                sweep.books.append(.init(
                    id: item.id, title: item.title, path: item.bookID, collectionName: collection?.name ?? "",
                    collectionID: collection?.id, reason: .alreadyInCollection, wasSynced: synced))
            }
        }
        return sweep
    }

    /// 一覧のうち、チェックした本・コレクションから、実際に外す本と削除するコレクションを決める。
    ///
    /// 候補を数えてから実行するまでの間に別のウインドウが消していることがあるので、**idから引き直してから**決める。数え直しは
    /// しない(確認した一覧と違うものを消さないため)。**空になるコレクションは、一覧で名指ししたもの(`emptiedCollectionIDs`)のうち、
    /// 中の本がチェックした本で全部なくなるものだけ**(2026-10-04 の監査 H-12。チェックを外した本が残るコレクションは消さない)。
    /// - Parameters:
    ///   - books: 外す本(nil = 一覧の全部)。
    ///   - collections: 削除する、同期フォルダが見つからないコレクション(nil = 一覧の全部)。
    func missingBookSweepPlan(
        _ sweep: MissingBookSweep, books: Set<UUID>? = nil, collections: Set<UUID>? = nil
    ) -> (itemIDs: [UUID], collectionIDs: [UUID]) {
        let plan = missingBookSweepRows(sweep, books: books, collections: collections)
        return (plan.items.map(\.id), plan.collections.map(\.id))
    }

    private func missingBookSweepRows(
        _ sweep: MissingBookSweep, books: Set<UUID>? = nil, collections: Set<UUID>? = nil
    ) -> (items: [CollectionItem], collections: [BookCollection]) {
        // 一覧を出している間に、同期を始めた・やめたコレクションの本は外さない(どちらの一覧で尋ねるかが変わった ―― 起動時の一覧は
        // 同期していないコレクション、同期の一覧は同期しているコレクションの本だけ。取り消しもそれに合わせて戻すので、変わったものを
        // 外すと戻せなくなる)。
        let items = sweep.books.filter { books?.contains($0.id) ?? true }.compactMap { book -> CollectionItem? in
            guard let item = itemRow(withID: book.id), (item.collection?.isSynced ?? false) == book.wasSynced else { return nil }
            return item
        }
        var removedCountByCollection: [UUID: (collection: BookCollection, count: Int)] = [:]
        for item in items {
            guard let collection = item.collection else { continue }
            let entry = removedCountByCollection[collection.id]
            removedCountByCollection[collection.id] = (collection, (entry?.count ?? 0) + 1)
        }
        let emptied = removedCountByCollection.values
            .filter { sweep.emptiedCollectionIDs.contains($0.collection.id) && $0.count == $0.collection.items.count }
            .map(\.collection)
        // 一覧を出している間に、フォルダが戻った・同期を外した・別のウインドウで消したものは削除しない(今も同期フォルダが
        // 見つからないものだけ ―― 空になるコレクションと同じく、確認した後で変わったものを消さない)。
        let gone = sweep.goneFolderCollections
            .filter { collections?.contains($0.id) ?? true }
            .compactMap { collectionRow(withID: $0.id) }
            .filter { isSyncFolderMissing($0) }
        return (items, emptied + gone)
    }

    /// 掃除を実行する(取り消しの積み場所が無いとき。ふだんは `DataUndoStack.applyMissingBookSweep`)。本をコレクションから外し、
    /// **中身が空になったコレクションは削除する**(ユーザーの指定。自動登録フォルダを持つコレクションも同じ扱い ―― フォルダの指定も
    /// 一緒に失われる点は承知の上での選択)。
    func applyMissingBookSweep(_ sweep: MissingBookSweep, books: Set<UUID>? = nil, collections: Set<UUID>? = nil) {
        let plan = missingBookSweepRows(sweep, books: books, collections: collections)
        if !plan.items.isEmpty { remove(plan.items) }
        if !plan.collections.isEmpty { delete(plan.collections) }
    }

    // MARK: - 一括削除

    /// ライブラリ・コレクション・本とカバー画像をすべて消す(JSONの上書き取り込みの前段、
    /// および環境設定「リセット」から)。
    ///
    /// `modelContext.delete(model:)`(述語なしの一括削除)は使わない。逆リレーションが
    /// mandatoryなモデルではバッチ削除が全件失敗し、その失敗がtry?で握り潰されて
    /// 「消したはずの行が残る」という形で表面化する(2026-09-06 に当時のお気に入りの一括削除で実測:
    /// mandatory な逆リレーションを持つ型の `delete(model:)` が `Constraint trigger violation: … mandatory OTO nullify inverse`
    /// で全件ぶん失敗し、フォルダのカスケードぶんしか消えなかった)。行をフェッチして1件ずつ消す。
    func deleteAll() {
        // コレクションの側からまとめて外してから消す(`deleteItems` のコメント。1 件ずつだと冊数 × コレクションの冊数)。
        deleteItems(storage.all(CollectionItem.self))
        for collection in storage.all(BookCollection.self) {
            modelContext.delete(collection)
        }
        for library in storage.all(BookLibrary.self) {
            modelContext.delete(library)
        }
        invalidateLookupCaches()
        saveAndNotify()
        locationByItemID = [:]
        let store = coverStore
        Task { await store.removeAll() }
        reload()
    }

    /// この本を含む札の焼いた絵を捨てる。**カバー画像そのものが差し替わった直後**に
    /// CollectionCoverExtractorが呼ぶ。
    ///
    /// 焼いた絵の指紋にはカバーの**中身**が入っていない(入れるには札を描くたびに6ファイルを
    /// statすることになる。CollectionTileImageRequest.signature参照)ため、中身だけが変わる
    /// この場合だけは、差し替えた側から明示的に捨てないと古い絵が残る。
    ///
    /// **捨て終わるまで待つ。** 呼んだ直後に「差し替わった」ことを画面へ知らせる
    /// (setCoverReady)ので、そのとき札が読みにいく先に古い絵がディスクにもメモリにも
    /// 残っていてはいけない ―― 以前は捨てる処理を`Task`で投げっぱなしにしていたが、
    /// 抽出の直後はカバーの状態が`.pending`を経由していたので、札が読み直すのは必ず後だった。
    /// 表紙を出したまま作り直す経路(CollectionCoverExtractor.refreshCoversForRetiredOrderSettingIfNeeded)では
    /// その前提が無い。
    func invalidateTileImages(forItemID itemID: UUID) async {
        guard let collectionID = itemRow(withID: itemID)?.collection?.id else { return }
        await tileStore.invalidate(collectionIDs: [collectionID])
    }

    /// 起動時に一度、行の無いカバー画像を掃除する(CollectionCoverStore.sweepOrphans参照)。
    ///
    /// **フェッチに失敗したら掃除しない。** allItems()は失敗を空配列に潰すので、そのまま渡すと
    /// 「行が1つも無い」と見なして全カバーを消してしまう(監査で指摘 2026-09-09)。ここだけは
    /// キャッシュを通さずにフェッチして、失敗を区別する。
    func sweepOrphanedCovers() {
        guard let items = storage.fetchAll(CollectionItem.self) else { return }
        let ids = Set(items.map(\.id))
        let store = coverStore
        Task { await store.sweepOrphans(keeping: ids) }
    }

    /// 起動時に一度、行の無いコレクションの焼いた絵を掃除する(容量の刈り込みも同時に行う。
    /// CollectionTileImageStore.sweepOrphans参照)。**フェッチに失敗したら掃除しない**理由は
    /// sweepOrphanedCovers()と同じ。
    func sweepOrphanedTileImages() {
        guard let collections = storage.fetchAll(BookCollection.self) else { return }
        let ids = Set(collections.map(\.id))
        let store = tileStore
        Task { await store.sweepOrphans(keeping: ids) }
    }

    // MARK: - 取り消せる削除(2026-09-27、監査 34。DataUndoStack)
    //
    // 消す前に値を控え、取り消しで同じ id・日付・並びの行を作り直す(`@Attribute(.unique)` も `persistentModelID` を鍵にする所も
    // 無いので、作り直した行は元の行と見分けが付かない)。**表紙のファイル(`CollectionCoverStore`)は消すときに消さず**、取り消せなく
    // なった時点(`finalizeDeletion` / `finalizeRemoval`)で消す ―― 表紙はキャッシュではなく、作り直すには本から取り出し直すしかない
    // (ボリュームが繋がっていなければ作れない)。ウインドウを閉じるなどで最後まで消されなかったものは、次の起動の
    // `sweepOrphanedCovers` が消す。焼いた札の絵(`CollectionTileImageStore`)は作り直せるので、今までどおりその場で捨てる。

    /// コレクション(とライブラリ)の削除の控え。
    struct CollectionDeletionRecord {
        /// ライブラリごと消したときだけ入る。
        let library: LibrarySnapshot?
        private(set) var collections: [CollectionSnapshot]
        /// 消す前に外した「常に先頭/末尾」の指定(`clearPins(referencing:)`)。
        let clearedPins: [ClearedPin]
        /// 消す前の「どうなっているか」(`restoreLocations`。2026-10-04 の監査 H-8)。
        var locations: [UUID: BookLocation] = [:]

        var itemIDs: [UUID] { collections.flatMap { $0.items.map(\.id) } }
        var collectionIDs: [UUID] { collections.map(\.id) }
    }

    struct ClearedPin {
        let libraryID: UUID
        let collectionID: UUID
        let isFirst: Bool
    }

    struct LibrarySnapshot {
        let id: UUID
        let name: String
        let sortOrder: Int
        let createdAt: Date
        let usesDefaultName: Bool
        let coverAspectRatioRaw: String
        let coverCropAnchorRaw: String
        let coverFitRaw: String
        let pinnedFirstCollectionID: UUID?
        let pinnedLastCollectionID: UUID?
        let coverBackgroundColorRaw: String?

        init(_ library: BookLibrary) {
            id = library.id
            name = library.name
            sortOrder = library.sortOrder
            createdAt = library.createdAt
            usesDefaultName = library.usesDefaultName
            coverAspectRatioRaw = library.coverAspectRatioRaw
            coverCropAnchorRaw = library.coverCropAnchorRaw
            coverFitRaw = library.coverFitRaw
            pinnedFirstCollectionID = library.pinnedFirstCollectionID
            pinnedLastCollectionID = library.pinnedLastCollectionID
            coverBackgroundColorRaw = library.coverBackgroundColorRaw
        }
    }

    struct CollectionSnapshot {
        let id: UUID
        let name: String
        let createdAt: Date
        let updatedAt: Date
        let libraryID: UUID?
        /// 戻せなかったときの一覧に出す、消した時点のコレクショングループの名前(DataUndoShortfall.place)。
        let libraryName: String
        private(set) var autoFolderPath: String?
        let autoFolderSyncs: Bool
        private(set) var items: [ItemSnapshot]

        init(_ collection: BookCollection) {
            id = collection.id
            name = collection.name
            createdAt = collection.createdAt
            updatedAt = collection.updatedAt
            libraryID = collection.library?.id
            libraryName = collection.library?.name ?? ""
            autoFolderPath = collection.autoFolderPath
            autoFolderSyncs = collection.autoFolderSyncs
            items = collection.items.map(ItemSnapshot.init)
        }
    }

    /// 本の手がかりは控えない(行に無い ―― 同定の記録がパスごとに持ち、コレクションから外しても記録は残る)。
    struct ItemSnapshot {
        let id: UUID
        private(set) var bookID: String
        let title: String
        let addedAt: Date
        let sortOrder: Int
        let coverStatus: Int
        let coverAspect: Double
        let collectionID: UUID?
        /// 戻せなかったときの一覧に出す、外した時点のコレクションの名前(DataUndoShortfall.place)。
        let collectionName: String

        init(_ item: CollectionItem) {
            id = item.id
            bookID = item.bookID
            title = item.title
            addedAt = item.addedAt
            sortOrder = item.sortOrder
            coverStatus = item.coverStatus
            coverAspect = item.coverAspect
            collectionID = item.collection?.id
            collectionName = item.collection?.name ?? ""
        }

        /// 戻せなかったときの一覧の 1 行。
        func shortfall(_ reason: DataUndoShortfall.Reason) -> DataUndoShortfall {
            DataUndoShortfall(
                id: id, title: title, path: bookID, place: collectionName, collectionID: collectionID, reason: reason)
        }

        /// 行を作る。**コレクションへはつながない** ―― `insert` した後にコレクションの `items` へまとめて足す(`restoreItems`)。作る時点で
        /// つないでおくと、コレクションから外した本を同じコレクションへ戻したときに `collection.items` へ現れなかった
        /// (DataUndoTests で実測。行は保存されていて id でも引けたが、コレクションの側の一覧に載らなかった。原因は確かめていない)。
        func makeItem() -> CollectionItem {
            let item = CollectionItem(bookID: bookID, title: title, collection: nil, sortOrder: sortOrder)
            item.id = id
            item.addedAt = addedAt
            item.coverStatus = coverStatus
            item.coverAspect = coverAspect
            return item
        }
    }

    /// コレクションからの削除の控え。
    struct ItemRemovalRecord {
        private(set) var items: [ItemSnapshot]
        /// 削除で書き換えた `BookCollection.updatedAt` の元の値(「更新日」の並びを戻すため)。
        let previousUpdatedAt: [UUID: Date]
        /// 外す前の「どうなっているか」(`restoreLocations`。2026-10-04 の監査 H-8)。
        var locations: [UUID: BookLocation] = [:]
        /// 同期しているコレクションの本も戻す・外し直すか(同期の「コレクションから外す」 ―― 利用者が尋ねられて外した本。ふだんの
        /// 「コレクションから削除」は同期しているコレクションに効かないので、取り消しも同期しているコレクションへは戻さない)。
        /// 範囲外(PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md): 控え全体で 1 つの旗なので、同期している本と同期していない
        /// 本が並ぶ一覧から外し、その後で同期を始めたコレクションへは、取り消しが戻しうる(まれな順序で、コレクションはアプリ内の情報)。
        var includesSynced = false

        var itemIDs: [UUID] { items.map(\.id) }
    }

    /// 消す・外す前の「どうなっているか」の控え(取り消しで戻したときに書き戻す)。
    private func recordedLocations(_ itemIDs: some Sequence<UUID>) -> [UUID: BookLocation] {
        var result: [UUID: BookLocation] = [:]
        for id in itemIDs { result[id] = locationByItemID[id] }
        return result
    }

    /// 取り消しで戻した本の「どうなっているか」を書き戻し、確かめ直しを頼む(2026-10-04 の監査 H-8)。
    ///
    /// 消す・外すときに `locationByItemID` から外すので、以前は戻した本が次の確かめ(起動・アクティブ化・ボリュームの着脱)まで
    /// 「未確認 = ある」として描かれ、「見つからない」の淡色が消えていた。控えの値をすぐ戻し(淡色が変わらない)、その間に
    /// 変わっていたら確かめ直しが直す(結果が同じなら `locationByItemID` は書き換わらず、表紙の抽出も走らない)。
    private func restoreLocations(_ locations: [UUID: BookLocation], restoredIDs: Set<UUID>) {
        guard !restoredIDs.isEmpty else { return }
        var next = locationByItemID
        for (id, location) in locations where restoredIDs.contains(id) && next[id] == nil { next[id] = location }
        if next != locationByItemID { locationByItemID = next }
        scheduleExistenceRefresh()
    }

    /// `delete(_ collections:)` と同じく消し、控えを返す(表紙のファイルは消さない)。
    func deleteRecording(collectionIDs: [UUID]) -> CollectionDeletionRecord? {
        // 渡された順のまま(控えの順 ―― 取り消しで作り直す順・不足のシートの並びが、以前の行を渡していた形と同じになるように。R5eC-5)。
        deleteRecording(collectionIDs.compactMap { collectionRow(withID: $0) })
    }

    private func deleteRecording(_ collections: [BookCollection]) -> CollectionDeletionRecord? {
        guard !collections.isEmpty else { return nil }
        let collectionIDs = Set(collections.map(\.id))
        var clearedPins: [ClearedPin] = []
        for library in allLibraries() {
            if let id = library.pinnedFirstCollectionID, collectionIDs.contains(id) {
                clearedPins.append(ClearedPin(libraryID: library.id, collectionID: id, isFirst: true))
            }
            if let id = library.pinnedLastCollectionID, collectionIDs.contains(id) {
                clearedPins.append(ClearedPin(libraryID: library.id, collectionID: id, isFirst: false))
            }
        }
        var record = CollectionDeletionRecord(
            library: nil, collections: collections.map(CollectionSnapshot.init), clearedPins: clearedPins
        )
        record.locations = recordedLocations(record.itemIDs)
        performDeletion(of: collections)
        return record
    }

    /// `delete(_ library:)` と同じく消し、控えを返す(ライブラリが 1 つしか無ければ何もしない)。
    func deleteRecording(libraryID: UUID) -> CollectionDeletionRecord? {
        guard let library = libraryRow(withID: libraryID) else { return nil }
        return deleteRecording(library)
    }

    private func deleteRecording(_ library: BookLibrary) -> CollectionDeletionRecord? {
        guard allLibraries().count > 1 else { return nil }
        var record = CollectionDeletionRecord(
            library: LibrarySnapshot(library), collections: library.collections.map(CollectionSnapshot.init),
            clearedPins: []
        )
        record.locations = recordedLocations(record.itemIDs)
        let collectionIDs = library.collections.map(\.id)
        modelContext.delete(library)
        invalidateLookupCaches()
        saveAndNotify()
        removeTileImages(collectionIDs)
        for itemID in record.itemIDs { locationByItemID.removeValue(forKey: itemID) }
        reload()
        return record
    }

    /// 控えからライブラリ・コレクション・本を作り直す。**入れ先のライブラリが無くなっていたコレクションは戻せない**(理由つきで返す ――
    /// `DataUndoShortfall.Reason.groupGone`)。名前が今ある別のものとぶつかるときは番号を足す(同じ名前を許さない決まり ――
    /// hasCollectionNamed / hasLibraryNamed)。同じ id のものが既にあれば(別のウインドウで戻した等)そのコレクションは飛ばす(戻って
    /// いるので、戻せなかったものには入れない)。
    func restore(_ record: CollectionDeletionRecord) -> DataUndoOutcome {
        var libraryByID: [UUID: BookLibrary] = [:]
        let existingLibraries = Self.orderedLibraries(allLibraries())
        for library in existingLibraries { libraryByID[library.id] = library }
        if let snapshot = record.library, libraryByID[snapshot.id] == nil {
            let library = BookLibrary(name: snapshot.name, sortOrder: snapshot.sortOrder, usesDefaultName: snapshot.usesDefaultName)
            library.id = snapshot.id
            library.createdAt = snapshot.createdAt
            library.coverAspectRatioRaw = snapshot.coverAspectRatioRaw
            library.coverCropAnchorRaw = snapshot.coverCropAnchorRaw
            library.coverFitRaw = snapshot.coverFitRaw
            library.pinnedFirstCollectionID = snapshot.pinnedFirstCollectionID
            library.pinnedLastCollectionID = snapshot.pinnedLastCollectionID
            library.coverBackgroundColorRaw = snapshot.coverBackgroundColorRaw
            // 既定のグループは 1 つだけ: 戻す間に別の既定のグループができていたら、ふつうのグループとして戻す(名前がぶつからなくても
            // ―― 以前の既定名「ライブラリ」の行は、今の既定名とは重複しない)。
            if snapshot.usesDefaultName {
                // 既定のグループは 1 つだけ: 戻す間に別の既定のグループができていたら、ふつうのグループとして戻す。名前は利用者が
                // 見ていた表示名から取る(行に入っている名前は以前の既定名「ライブラリ」のことがあり、画面には出ていなかった)。
                // 既定のグループが無い間に、既定名を名乗るふつうのグループができていた場合も同じ(同じ名前が 2 つ並ぶ)。
                if existingLibraries.contains(where: {
                    $0.usesDefaultName
                        || BookLibraryNames.allDefaultNames.contains($0.name.trimmingCharacters(in: .whitespacesAndNewlines))
                }) {
                    library.name = uniqueName(BookLibraryNames.defaultName(language: AppLanguage.currentLocale)) { hasLibraryNamed($0) }
                    library.usesDefaultName = false
                }
            } else if hasLibraryNamed(snapshot.name) {
                library.name = uniqueName(snapshot.name) { hasLibraryNamed($0) }
            }
            modelContext.insert(library)
            libraryByID[snapshot.id] = library
            // 元の位置へ差し込み、全体の番号を 0 から振り直す(監査 H-14。以前は元の番号のまま入れ、消した後に作ったライブラリの
            // 番号と重なって並びが取得の順任せになった)。
            var ordered = existingLibraries
            ordered.insert(library, at: min(max(snapshot.sortOrder, 0), ordered.count))
            for (index, each) in ordered.enumerated() where each.sortOrder != index {
                each.sortOrder = index
            }
        }
        var restoredAny = false
        var restoredItemIDs = Set<UUID>()
        var shortfalls: [DataUndoShortfall] = []
        let existingCollectionIDs = Set(allCollections().map(\.id))
        for snapshot in record.collections where !existingCollectionIDs.contains(snapshot.id) {
            guard let libraryID = snapshot.libraryID, let library = libraryByID[libraryID] else {
                shortfalls.append(DataUndoShortfall(
                    id: snapshot.id, title: snapshot.name, path: "", place: snapshot.libraryName,
                    collectionID: snapshot.id, reason: .groupGone))
                continue
            }
            let collection = BookCollection(name: snapshot.name, library: library)
            collection.id = snapshot.id
            collection.createdAt = snapshot.createdAt
            collection.updatedAt = snapshot.updatedAt
            collection.autoFolderPath = snapshot.autoFolderPath
            collection.autoFolderSyncs = snapshot.autoFolderSyncs
            if hasCollectionNamed(snapshot.name, in: library) {
                collection.name = uniqueName(snapshot.name) { hasCollectionNamed($0, in: library) }
            }
            modelContext.insert(collection)
            restoreItems(snapshot.items, into: collection)
            restoredItemIDs.formUnion(snapshot.items.map(\.id))
            restoredAny = true
        }
        for pin in record.clearedPins {
            guard let library = libraryByID[pin.libraryID] else { continue }
            if pin.isFirst, library.pinnedFirstCollectionID == nil {
                library.pinnedFirstCollectionID = pin.collectionID
            } else if !pin.isFirst, library.pinnedLastCollectionID == nil {
                library.pinnedLastCollectionID = pin.collectionID
            }
        }
        guard restoredAny || record.library != nil else { return DataUndoOutcome(applied: false, shortfalls: shortfalls) }
        invalidateLookupCaches()
        saveAndNotify()
        reload()
        restoreLocations(record.locations, restoredIDs: restoredItemIDs)
        return DataUndoOutcome(applied: true, shortfalls: shortfalls)
    }

    /// もう一度消す(やり直し)。表紙のファイルは消さない。消す相手が 1 つも無ければ false。
    func reapply(_ record: CollectionDeletionRecord) -> Bool {
        if let snapshot = record.library {
            guard let library = libraryRow(withID: snapshot.id), allLibraries().count > 1 else { return false }
            let collectionIDs = library.collections.map(\.id)
            modelContext.delete(library)
            invalidateLookupCaches()
            saveAndNotify()
            removeTileImages(collectionIDs)
            reload()
            return true
        }
        let targets = record.collectionIDs.compactMap { collectionRow(withID: $0) }
        guard !targets.isEmpty else { return false }
        performDeletion(of: targets)
        return true
    }

    /// 取り消せなくなった削除の後片付け: 表紙のファイルを消す(その id の本が今あれば ―― 取り消しで戻っていれば ―― 消さない)。
    func finalizeDeletion(_ record: CollectionDeletionRecord) {
        removeCovers(record.itemIDs.filter { itemRow(withID: $0) == nil })
    }

    /// `remove(_ items:)` と同じくコレクションから外し、控えを返す(表紙のファイルは消さない)。
    func removeRecording(itemIDs: [UUID], includesSynced: Bool = false) -> ItemRemovalRecord? {
        removeRecording(itemIDs.compactMap { itemRow(withID: $0) }, includesSynced: includesSynced)
    }

    private func removeRecording(_ items: [CollectionItem], includesSynced: Bool = false) -> ItemRemovalRecord? {
        guard !items.isEmpty else { return nil }
        var previousUpdatedAt: [UUID: Date] = [:]
        for item in items {
            if let collection = item.collection, previousUpdatedAt[collection.id] == nil {
                previousUpdatedAt[collection.id] = collection.updatedAt
            }
        }
        var record = ItemRemovalRecord(items: items.map(ItemSnapshot.init), previousUpdatedAt: previousUpdatedAt)
        record.locations = recordedLocations(record.itemIDs)
        record.includesSynced = includesSynced
        performRemoval(of: items)
        return record
    }

    /// 外した本をコレクションへ戻す。**同じ本が今そのコレクションにあれば(自動登録フォルダが足し直した等)戻さない**(戻っているので、
    /// 戻せなかったものには入れない)。コレクションが無くなっていた・同期している本は戻せない(理由つきで返す)。1 冊も戻せなければ
    /// `applied` が false。
    func restore(_ record: ItemRemovalRecord) -> DataUndoOutcome {
        var restoredCollections: [UUID: BookCollection] = [:]
        var restoredItemIDs = Set<UUID>()
        // 索引はループの後で 1 回だけ捨てる。以前は 1 冊戻すごとに捨てていて、次の 1 冊の `item(withID:)` が全件 fetch と索引の
        // 作り直しになり、「戻す冊数 × 全冊数」でメインが止まった(2026-10-06 の応答性の点検 R4-1。実測 200/2000 冊で 3.5 秒、
        // 1000/1 万冊で 110 秒)。ループの中で見るのは「戻す前からあった本か」だけなので、戻した本が索引に無くても答えは変わらない
        // (戻す本の id はどれも違う)。コレクションに今ある本(足し直された本を二重にしない)も、コレクションごとに 1 回だけ集める
        // (以前は 1 冊ごとに中の全冊をなめた)。
        var presentByCollection: [UUID: (bookIDs: Set<String>, nodes: Set<FileIdentityChecks.PersistentNode>)] = [:]
        // コレクションごとにまとめてつなぐ(`restoreItems`。1 冊ずつつなぐと逆の関係の写し直しで遅い ―― `insertItems` のコメント)。
        var restoredByCollection: [UUID: [ItemSnapshot]] = [:]
        var shortfalls: [DataUndoShortfall] = []
        for snapshot in record.items {
            guard itemRow(withID: snapshot.id) == nil else { continue }
            guard let collectionID = snapshot.collectionID, let collection = collectionRow(withID: collectionID) else {
                shortfalls.append(snapshot.shortfall(.collectionGone))
                continue
            }
            // フォルダと同期しているコレクションへは戻さない(手では足せない。外した後で同期を ON にした場合 ―― 中身はフォルダが
            // 決める。4 回目のコードレビュー)。
            // 範囲外: 控え全体で 1 つの旗なので、同期している本と同期していない本が並ぶ一覧から外した後で同期を始めたコレクション
            // へは戻しうる(まれな順序で、コレクションはアプリ内の情報。本ごとの控えは足さない ―― ItemRemovalRecord.includesSynced)。
            guard record.includesSynced || !collection.isSynced else {
                shortfalls.append(snapshot.shortfall(.collectionSynced))
                continue
            }
            // 同じ本かは、パスか同定の記録の番号で見る(`insertItems` と同じ。段 9a ―― 以前は行の識別子)。
            var present = presentByCollection[collectionID] ?? (
                bookIDs: Set(collection.items.map(\.bookID)),
                nodes: Set(collection.items.compactMap { fileRecords.node(forPath: $0.bookID) }))
            defer { presentByCollection[collectionID] = present }
            let snapshotNode = fileRecords.node(forPath: snapshot.bookID)
            guard !present.bookIDs.contains(snapshot.bookID),
                  !(snapshotNode.map(present.nodes.contains) ?? false)
            else { continue }
            restoredByCollection[collectionID, default: []].append(snapshot)
            present.bookIDs.insert(snapshot.bookID)
            if let snapshotNode { present.nodes.insert(snapshotNode) }
            restoredCollections[collectionID] = collection
            restoredItemIDs.insert(snapshot.id)
        }
        guard !restoredCollections.isEmpty else { return DataUndoOutcome(applied: false, shortfalls: shortfalls) }
        for (id, snapshots) in restoredByCollection {
            if let collection = restoredCollections[id] { restoreItems(snapshots, into: collection) }
        }
        for (id, collection) in restoredCollections {
            if let previous = record.previousUpdatedAt[id] { collection.updatedAt = previous }
        }
        invalidateLookupCaches()
        saveAndNotify()
        restoreLocations(record.locations, restoredIDs: restoredItemIDs)
        return DataUndoOutcome(applied: true, shortfalls: shortfalls)
    }

    /// もう一度外す(やり直し)。表紙のファイルは消さない。もう無い本は外れているので飛ばす。
    func reapply(_ record: ItemRemovalRecord) -> DataUndoOutcome {
        var targets: [CollectionItem] = []
        var shortfalls: [DataUndoShortfall] = []
        for snapshot in record.items {
            guard let item = itemRow(withID: snapshot.id) else { continue }
            // フォルダと同期しているコレクションの本は外さない(`restore` と同じ)。
            guard record.includesSynced || item.collection?.isSynced != true else {
                shortfalls.append(snapshot.shortfall(.collectionSynced))
                continue
            }
            targets.append(item)
        }
        guard !targets.isEmpty else { return DataUndoOutcome(applied: false, shortfalls: shortfalls) }
        performRemoval(of: targets)
        return DataUndoOutcome(applied: true, shortfalls: shortfalls)
    }

    /// 取り消せなくなった「コレクションから削除」の後片付け: 表紙のファイルを消す(戻っている本の表紙は消さない)。
    func finalizeRemoval(_ record: ItemRemovalRecord) {
        removeCovers(record.itemIDs.filter { itemRow(withID: $0) == nil })
    }

    /// `delete(_ collections:)` の中身から、表紙のファイルを消すところを除いたもの。
    private func performDeletion(of collections: [BookCollection]) {
        let itemIDs = collections.flatMap { $0.items.map(\.id) }
        let collectionIDs = collections.map(\.id)
        clearPins(referencing: Set(collectionIDs))
        for collection in collections { modelContext.delete(collection) }
        invalidateLookupCaches()
        saveAndNotify()
        removeTileImages(collectionIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
        reload()
    }

    /// `remove(_ items:)` の中身から、表紙のファイルを消すところを除いたもの。
    private func performRemoval(of items: [CollectionItem]) {
        let itemIDs = items.map(\.id)
        let now = Date()
        var touchedCollections: [ObjectIdentifier: BookCollection] = [:]
        for item in items {
            if let collection = item.collection {
                touchedCollections[ObjectIdentifier(collection)] = collection
            }
        }
        deleteItems(items)
        for collection in touchedCollections.values { collection.updatedAt = now }
        invalidateLookupCaches()
        saveAndNotify()
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
    }

    /// 控えから行を作り直してコレクションへつなぐ。**まとめてつなぐ**(`insertItems` のコメント。2026-10-06 の応答性の点検 R4-1)。
    private func restoreItems(_ snapshots: [ItemSnapshot], into collection: BookCollection) {
        guard !snapshots.isEmpty else { return }
        let items = snapshots.map { $0.makeItem() }
        for item in items { modelContext.insert(item) }
        collection.items.append(contentsOf: items)
    }

    /// 「名前 2」「名前 3」… のうち空いている最初のもの。
    private func uniqueName(_ name: String, isTaken: (String) -> Bool) -> String {
        var number = 2
        while isTaken("\(name) \(number)") { number += 1 }
        return "\(name) \(number)"
    }

    // MARK: - 保存と通知

    private func removeCovers(_ itemIDs: [UUID]) {
        guard !itemIDs.isEmpty else { return }
        let store = coverStore
        Task { await store.remove(itemIDs) }
    }

    /// 焼いた札の絵を捨てる。**本を1冊出し入れしただけのときは呼ばなくてよい** ――
    /// 中身が変われば指紋が変わって別のファイルになり、古いほうは次に焼いたときに
    /// 刈られる(CollectionTileImageStore.pruneOldSheets)。ここで消すのは、コレクション
    /// そのものが消えたとき(二度と参照されない)とカバーが差し替わったとき。
    private func removeTileImages(_ collectionIDs: [UUID]) {
        guard !collectionIDs.isEmpty else { return }
        let store = tileStore
        Task { await store.invalidate(collectionIDs: collectionIDs) }
    }

    /// 保存して、変更を他のウインドウへ知らせる。`bookID`は**本に関わる変更**のときだけ渡す
    /// (Notification.Name.collectionsDidChangeのコメント参照)。
    ///
    /// - Parameter isCoverResult: 抽出の結果(`.ready` / `.failed`)を書いただけか。そうなら通知に
    ///   `Notification.Name.collectionsDidChangeIsCoverResultKey` を付ける(抽出役の積み直しが読み飛ばす)。
    private func saveAndNotify(bookID: String? = nil, isCoverResult: Bool = false) {
        storage.save(bookID.map { "save() for bookID=\($0)" } ?? "save()")
        // 抽出の結果(状態と比だけ)は本の並びを変えない。それ以外はすべて並びを変えうるものとして札の先頭の控えを捨てる
        // (`leadingItems` のコメント)。
        if !isCoverResult { advanceItemOrderRevision() }
        // コレクションの名前・中身の変更は`libraries`配列そのものを変えないため、@Publishedの
        // 再代入だけでは画面が追随しない(SwiftDataのモデルはクラス=参照型で、SwiftUIから見た
        // 値は同じまま)。「何かが変わった」ことだけを表す通し番号を進めて描き直させる
        // (MenuBarMenuRefresher.revisionと同じ手。値そのものは誰も読まない)。
        revision &+= 1
        var userInfo: [String: Any] = [:]
        if let bookID { userInfo["bookID"] = bookID }
        if isCoverResult { userInfo[Notification.Name.collectionsDidChangeIsCoverResultKey] = true }
        NotificationCenter.default.post(
            name: .collectionsDidChange, object: nil,
            userInfo: userInfo.isEmpty ? nil : userInfo
        )
    }
}

// MARK: - 取り消しの控えの付け替え

/// 取り消しの控えが持つ bookID・自動登録フォルダのパスを、本の付け替えに付いていかせる(2026-12-07、網羅表 B4 ―― CLAUDE.md「bookID を
/// 持つ窓・シート・取り消しの控えは `BookRelocationNotice` を受ける」。ブックマークの控え `BookmarkDeletionUndo.followRelocation` と同じ)。
/// 以前はコレクションから外した本・削除したコレクションの控えが消した時点のパスのままで、外した後に本の名前を変えて ⌘Z すると古いパスへ戻った。
///
/// **移った先にコレクションの行が既にあるときは書き換えない**(`isOccupied`): 付け替えそのものと同じ決まり(`BookRelocationPlan` ――
/// 移った先に行があるストアでは付け替えない。網羅表 R1「混ぜない」)。行が付け替わらなかった本の控えだけが新しいパスへ移ると、取り消しで
/// 戻した行だけが付け替わったことになる(「場所を指定…」で先の本が別のコレクションにあり、付け替えられずに外した本 ―― FileLocatingTests)。
extension CollectionStore.ItemSnapshot {
    func relocated(by notice: BookRelocationNotice, isOccupied: (String) -> Bool) -> Self {
        var copy = self
        if let new = notice.newBookID(for: bookID), !isOccupied(new) { copy.bookID = new }
        return copy
    }
}

extension CollectionStore.CollectionSnapshot {
    func relocated(by notice: BookRelocationNotice, isOccupied: (String) -> Bool) -> Self {
        var copy = self
        copy.items = items.map { $0.relocated(by: notice, isOccupied: isOccupied) }
        if let path = autoFolderPath, let new = notice.newBookID(for: path) { copy.autoFolderPath = new }
        return copy
    }
}

extension CollectionStore.ItemRemovalRecord {
    mutating func followRelocation(_ notice: BookRelocationNotice, isOccupied: (String) -> Bool) {
        items = items.map { $0.relocated(by: notice, isOccupied: isOccupied) }
    }
}

extension CollectionStore.CollectionDeletionRecord {
    mutating func followRelocation(_ notice: BookRelocationNotice, isOccupied: (String) -> Bool) {
        collections = collections.map { $0.relocated(by: notice, isOccupied: isOccupied) }
    }
}
