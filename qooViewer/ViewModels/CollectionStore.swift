import Foundation
import SwiftData
import AppKit
import Combine

/// ライブラリ(`LibraryRow`)・コレクション(`CollectionRow`)・その中の本(`CollectionItemRow`)の
/// 永続化と操作をまとめて担当する(改善要望5)。行は保存データの行の窓口 `Records` を通して読み書きする(2026-12-15、DB 操作の
/// 共通部品化の段 5 ―― 以前はモデル `BookLibrary`・`BookCollection`・`CollectionItem` を全件取得して控え、関係をたどっていた)。
/// 当時のお気に入りのストア(2026-10-24 に機能ごと削除)と同じ作り・
/// 同じ約束事で書いた。
///
/// ■ お気に入りのストアとの違い(当時)
/// - **メニューバーに出ない。** そのためMenuBarMenuGate/MenuBarMenuRefresherには一切関わらない
///   (`AppStores.allObjectWillChangePublishers`にも足さない)。当時のお気に入りの@Publishedが
///   メニュー全体を作り直していた轍を踏まないため(AppStoresの型コメント参照)。
/// - 並び順(ItemSortOption)はこのストアが持たない。ウェルカム画面の状態
///   (WelcomeLibraryState)が持ち、`collections(in:sort:)`/`items(in:sort:)`へ都度渡す。
///   例外は「常に先頭/末尾に表示するコレクション」で、これはウインドウごとの見え方ではなく
///   棚そのものの決めごとなのでDB(BookLibrary)に持つ(全ウインドウ共通。setPinnedCollection)。
/// - 件数・階層の上限は無い(ライブラリ → コレクション → 本の2段で固定)。
///
/// ■ SwiftDataの約束事(docs/06・CLAUDE.md)
/// - `#Predicate`での絞り込みフェッチは使わない。絞り込み無しで全件取得してSwift側で振り分ける
///   (LayoutStore.bookLayoutSettings(forBookID:)のコメント参照。絞り込みフェッチが誤って
///   0件を返す事象を踏んでいる)。
/// - `@Attribute(.unique)`は付けない。一意性はこのストアが登録前に確認して保証する。
/// - 全件の写し・本の鍵と id の索引・親子のつなぎ方(まとめての付け外し)は窓口が持つ。このストアが持つのは並べた id の控えだけ。
/// - 1 つの操作は何行書いても保存は 1 回(窓口が書いた回の終わりに送る。このストアは保存を呼ばず、`notifyChanged` で知らせるだけ)。
@MainActor
final class CollectionStore: ObservableObject {
    /// 帯に並ぶライブラリ(sortOrder順)。
    @Published private(set) var libraries: [LibraryRow] = []

    /// 本が「いまどうなっているか」のキャッシュ(CollectionItem.id -> BookLocation)。
    /// 確認そのものはメインアクターの外で行い、表示側はこの辞書を読むだけ。
    ///
    /// 以前は Bool(あるか無いか)だった。**消してよいかの判断には理由が要る**ので
    /// `BookLocation`に変えてある(あちらの型コメント参照)。淡く描くだけの用途は
    /// `cachedFileExists(for:)`がそのまま担う。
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
    /// (notifyChangedのコメント参照)。値そのものは誰も読まない。
    @Published private(set) var revision: UInt64 = 0

    /// 保存データの行の窓口(コレクションの 3 つの表と、同定の記録 ―― `records`)。
    private let rows: Records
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

    // 全件の写しと、bookID・id で引く索引は窓口が持つ(段 5。以前はここで全件フェッチを控え、bookID の索引(2026-09-13 の監査 ――
    // 本 1 冊ぶんを引くたびに全件を線形に舐めていた)と id の索引(2026-09-25 の監査)を作り、insert/delete のたびに捨てていた)。

    private var activationObserver: NSObjectProtocol?
    private var volumeObservers: [NSObjectProtocol] = []
    private var isRefreshingExistence = false
    private var needsAnotherExistenceRefresh = false
    /// 走っている存在確認(settleExistenceRefreshが待つためだけに持つ)。
    private var existenceRefreshTask: Task<Void, Never>?

    /// ライブラリ機能が有効か(環境設定「ライブラリを有効にする」。AppStores.applyLibraryFeature)。OFFの間は**実体の存在確認を走らせない**
    /// ―― 登録した全冊のブックマーク解決と stat で、契機(起動・アクティブ化・ボリュームの着脱)のたびに走る、このストアでいちばん
    /// 重い仕事。全件フェッチ(`allItems`)もここが最初に引くので、OFFで起動すれば登録した本の行はメモリに載らない。
    /// 読み書きの口はそのまま働く(保存データの読み込み・削除、アプリ自身が移した本の付け替えは、機能がOFFでもデータを正しく保つ)。
    private(set) var isLibraryFeatureEnabled: Bool

    /// - Parameter isLibraryFeatureEnabled: 起動時の値。false なら init での存在確認もしない(`setLibraryFeatureEnabled(true)` で動き出す)。
    init(
        rows: Records, coverStore: CollectionCoverStore,
        tileStore: CollectionTileImageStore, titleResolver: BookTitleResolver,
        isLibraryFeatureEnabled: Bool = true
    ) {
        self.isLibraryFeatureEnabled = isLibraryFeatureEnabled
        self.rows = rows
        self.coverStore = coverStore
        self.tileStore = tileStore
        self.titleResolver = titleResolver
        reload()

        // 実体の存在確認は重いので、描画のたびではなく「古くなっている可能性が生まれたとき」に
        // だけ非同期で行う。
        scheduleExistenceRefresh()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleExistenceRefresh() }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        volumeObservers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleExistenceRefresh() }
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in volumeObservers {
            workspaceCenter.removeObserver(observer)
        }
    }

    /// このストアが張った購読を外す。**テストのための口**(BookmarkStore.releaseResourcesと
    /// 同じ理由・同じ形。deinitでは間に合わない ―― 解放がメインスレッド以外で始まると
    /// 通知の処理と重なる)。
    func releaseResources() {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in volumeObservers {
            workspaceCenter.removeObserver(observer)
        }
        volumeObservers = []
        // 走っている実体の確認は捨て、以後は予約も受けない(確認の後ろの仕事が、閉じた後のストアを読みに行かないように。テストで、
        // 閉じた後に終わった確認がコンテナの無い文脈を読んで落ちた)。
        didRelease = true
        existenceRefreshTask?.cancel()
        // 並べた id の控えも手放す(閉じた後は allItems などが空を返す ―― 読みの入口が `didRelease` を見る)。
        invalidateLookupCaches()
    }
    /// `releaseResources()` を通ったか(**テストのための口**)。
    private var didRelease = false

    // MARK: - 読み込み

    /// ライブラリ一覧を読み込み直す。コレクション・本は窓口から親ごとにその都度引ける
    /// ため、ここでは読まない。**必ず最後にensureDefaultLibrary()を通す**ので、このストアを
    /// 作った時点でライブラリは必ず1つ以上ある。
    func reload() {
        invalidateLookupCaches()
        libraries = Self.orderedLibraries(allLibraries())
        ensureDefaultLibrary()
    }

    /// 帯の並び(`sortOrder` の順)。**番号が同じものどうしは作った順、さらに id で決める**(2026-10-04 の監査 H-14)。以前は番号だけで
    /// 並べ、同じ番号どうしの前後が取得の順任せで、起動のたびに入れ替わりえた(番号が重なる経路は作成・取り消しで塞いだが、既に
    /// 重なっている保存データもある)。
    static func orderedLibraries(_ libraries: [LibraryRow]) -> [LibraryRow] {
        libraries.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func invalidateLookupCaches() {
        syncAttentionCache = nil
        advanceItemOrderRevision()
    }

    /// 並び・出し入れが変わった(`itemOrderRevision` を進める)。古い番号の控えはその場で捨てる(2026-10-25 のリークの点検)。
    /// 控えはどれも読むときに番号を見て捨て直すので答えは変わらないが、以前は次に読まれるまで ―― ホームが出ていない間ずっと ――
    /// 消した行(CollectionItem・BookCollection)への参照を持ち続けた。
    private func advanceItemOrderRevision() {
        itemOrderRevision &+= 1
        leadingItemsMemo.removeAll()
        itemsMemo.removeAll()
        collectionsMemo.removeAll()
        itemCountMemo.removeAll()
        registeredBookIDsMemo = nil
    }

    private func allLibraries() -> [LibraryRow] {
        // 閉じた後のストアは何も持たない(下の読みの入口も同じ。releaseResources の後に終わった仕事が、コンテナの無い文脈を読んで落ちない
        // ように ―― テストで、閉じた後に書き終えた表紙の抽出が `item(withID:)` から読んで落ちた。2026-12-06)。
        guard !didRelease else { return [] }
        return rows.all(LibraryRow.self).map(\.row)
    }

    private func allCollections() -> [CollectionRow] {
        guard !didRelease else { return [] }
        return rows.all(CollectionRow.self).map(\.row)
    }

    /// 登録してあるすべての本(全コレクション横断)。
    func allItems() -> [CollectionItemRow] {
        guard !didRelease else { return [] }
        return rows.all(CollectionItemRow.self).map(\.row)
    }

    /// このライブラリのコレクション(並びは窓口の読み込み順。並べるのは呼ぶ側)。
    private func collectionsOf(_ libraryID: UUID) -> [CollectionRow] {
        guard !didRelease else { return [] }
        return rows.rows(CollectionRow.self, parent: libraryID).map(\.row)
    }

    /// このコレクションの本(並びは窓口の読み込み順)。
    private func itemsOf(_ collectionID: UUID) -> [CollectionItemRow] {
        guard !didRelease else { return [] }
        return rows.rows(CollectionItemRow.self, parent: collectionID).map(\.row)
    }

    // MARK: 書き込みの口(並びの控えと表紙の結果の印はここだけで決める ―― 段 8)
    //
    // コレクションの行は本の痕跡ではないので、窓口へはいつも「記録する」(`.kept`)を渡す(2026-12-16、要求 Q38。依頼者「コレクションは常に
    // シークレットではないと渡す」)。シークレットフォルダの本を入れないのは、追加の口の断り(`makePendingItems`)が受け持つ。

    /// 本の行を id で書き換える(保存は窓口が書いた回の終わりに送る)。下の口も同じ。
    ///
    /// 並びの控えを捨てるのは、表紙の状態・比のほかの欄が変わったときだけ(表紙の状態・比は抽出役が作る値で、並びも顔ぶれも変えない
    /// ―― `leadingItems` のコメント。以前は操作ごとに `invalidateLookupCaches` を呼び、表紙の結果かどうかは呼ぶ側が印を渡していた)。
    private func updateItem(_ id: UUID, _ change: (inout CollectionItemRow) -> Void) {
        let recordID = RecordID(value: id)
        let old = rows.row(CollectionItemRow.self, id: recordID)
        rows.update(CollectionItemRow.self, id: recordID, recording: .kept, change)
        guard let old, let new = rows.row(CollectionItemRow.self, id: recordID), new != old else { return }
        var coverOnly = old
        coverOnly.coverState = new.coverState
        coverOnly.coverAspect = new.coverAspect
        if coverOnly != new {
            didWriteMembership()
        } else {
            writesSinceNotice.any = true
            // 表紙待ちへ戻すのは「抽出して」の頼みで、抽出の結果ではない(抽出役に積み直させる)。
            if new.coverState == .pending { writesSinceNotice.onlyCoverResults = false }
        }
    }

    private func updateCollection(_ id: UUID, _ change: (inout CollectionRow) -> Void) {
        rows.update(CollectionRow.self, id: RecordID(value: id), recording: .kept, change)
        didWriteMembership()
    }

    private func updateLibrary(_ id: UUID, _ change: (inout LibraryRow) -> Void) {
        rows.update(LibraryRow.self, id: RecordID(value: id), recording: .kept, change)
        didWriteMembership()
    }

    /// ライブラリ・コレクションの行を足す。
    private func insertRow<R: UnownedRow>(_ row: R) {
        rows.insert(row, recording: .kept)
        didWriteMembership()
    }

    /// ライブラリ・コレクション・本の行を消す(親を消すと子と孫も窓口が消す)。
    private func deleteRows(_ ids: [RecordID]) {
        rows.delete(ids)
        didWriteMembership()
    }

    /// 本の付け替え(移動・名前の変更)で本の行の鍵を書き換える。
    private func rekeyItems(_ moves: [String: String], directoryBookIDs: Set<String>) {
        rows.rekeyBooks(moves, in: [CollectionItemRow.self], directoryBookIDs: directoryBookIDs)
        didWriteMembership()
    }

    /// 並び・顔ぶれ・コレクションとライブラリを書いた(並びの控えを捨てる。この操作の知らせは表紙の結果ではない)。
    private func didWriteMembership() {
        syncAttentionCache = nil
        advanceItemOrderRevision()
        writesSinceNotice = (any: true, onlyCoverResults: false)
    }

    /// 前の知らせから後の書き込み(`notifyChanged` が表紙の結果の印を決める)。
    private var writesSinceNotice = (any: false, onlyCoverResults: true)

    /// ライブラリが1つも無ければ既定のものを1つ作る。ウェルカム画面の帯は「必ず1つ以上」を
    /// 前提に描く(空の帯には何も選べず、コレクションの作り先も無い)。
    func ensureDefaultLibrary() {
        guard !didRelease, allLibraries().isEmpty else { return }
        // 名前は持たせるが、表示には使わない(BookLibrary.usesDefaultNameのコメント参照)。
        let library = LibraryRow(
            name: LibraryRow.defaultName(language: AppLanguage.currentLocale),
            sortOrder: 0, usesDefaultName: true
        )
        insertRow(library)
        libraries = [library]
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
            guard LibraryRow.allDefaultNames.contains(name) else { continue }
            var number = 2
            while hasLibraryNamed("\(name) \(number)") { number += 1 }
            updateLibrary(library.id) { $0.name = "\(name) \(number)" }
            didRename = true
        }
        guard didRename else { return }
        notifyChanged()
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
        in library: LibraryRow, sort: ItemSortOption, applyingPins: Bool = true
    ) -> [CollectionRow] {
        let sorted = sorted(collectionsOf(library.id), sort: sort)
        return applyingPins ? pinned(sorted, in: library) : sorted
    }

    /// このライブラリのコレクション(並べない。数・名前の重なり・書き出しの材料)。
    func collections(in library: LibraryRow) -> [CollectionRow] {
        collectionsOf(library.id)
    }

    /// 「常に先頭に表示」に指定されているコレクション(指定なし・指した先が既に無いときはnil)。
    ///
    /// **idから毎回引き直す。**指した先が削除された/別のライブラリへ移されたときに、
    /// 引けない = 指定なしとして静かに戻るようにするため(BookLibrary.pinnedFirstCollectionID
    /// のコメント参照)。
    func pinnedFirstCollection(in library: LibraryRow) -> CollectionRow? {
        collection(withID: currentLibrary(library)?.pinnedFirstCollectionID, in: library)
    }

    /// 「常に末尾に表示」に指定されているコレクション(同上)。
    func pinnedLastCollection(in library: LibraryRow) -> CollectionRow? {
        collection(withID: currentLibrary(library)?.pinnedLastCollectionID, in: library)
    }

    private func collection(withID id: UUID?, in library: LibraryRow) -> CollectionRow? {
        guard let id, let collection = collection(withID: id), collection.libraryID == library.id else { return nil }
        return collection
    }

    /// 渡された行の今の値(操作は渡された行の id だけを使い、今の値で判断する ―― 段 5。以前はモデルを受け取り、いつも今の値だった)。
    private func currentLibrary(_ library: LibraryRow) -> LibraryRow? { self.library(withID: library.id) }
    private func currentCollection(_ collection: CollectionRow) -> CollectionRow? { self.collection(withID: collection.id) }
    private func currentItem(_ item: CollectionItemRow) -> CollectionItemRow? { self.item(withID: item.id) }

    /// 常に先頭/末尾に表示するコレクションを決める(ユーザー要望 2026-09-10)。
    ///
    /// **先頭と末尾に同じコレクションは入れない。** 片方に指定したものをもう片方へ指定したら、
    /// 元の側は指定なしへ戻す ―― 「先頭かつ末尾」という置き場所の無い状態を作らないため
    /// (設定の面も候補から相手の選択を外すので、ここは二重の防御)。
    ///
    /// - Parameters:
    ///   - collection: 指定するコレクション。nilで指定なしへ戻す。
    ///   - atStart: trueなら先頭、falseなら末尾。
    func setPinnedCollection(
        _ collection: CollectionRow?, atStart: Bool, in library: LibraryRow
    ) {
        guard let library = currentLibrary(library) else { return }
        // 別のライブラリのコレクションは指定できない(設定の面はそのライブラリのぶんしか
        // 出さないので、ここも二重の防御)。
        guard collection == nil || collection.flatMap(currentCollection)?.libraryID == library.id else { return }
        let id = collection?.id
        if atStart {
            guard library.pinnedFirstCollectionID != id else { return }
            updateLibrary(library.id) { library in
                library.pinnedFirstCollectionID = id
                if id != nil, library.pinnedLastCollectionID == id {
                    library.pinnedLastCollectionID = nil
                }
            }
        } else {
            guard library.pinnedLastCollectionID != id else { return }
            updateLibrary(library.id) { library in
                library.pinnedLastCollectionID = id
                if id != nil, library.pinnedFirstCollectionID == id {
                    library.pinnedFirstCollectionID = nil
                }
            }
        }
        notifyChanged()
        reload()
    }

    /// このコレクションの本(指定した並び順)。「更新日時」の基準は本の追加日時(addedAt)で
    /// 解釈する ―― 本の行には「後から更新される」情報が無いため。
    ///
    /// 「名前」は登録した時点のファイル名(CollectionItem.title)、「タイトル」は書誌の
    /// タイトル(BookTitleResolver)で、この2つは別物。前者はDBの列を読むだけだが、後者は
    /// 未登録の本ではファイル名からの推測が走る(sortedByTitle参照)。
    func items(in collection: CollectionRow, sort: ItemSortOption) -> [CollectionItemRow] {
        sorted(itemsOf(collection.id), sort: sort)
    }

    /// このコレクションの本(並べない。数・重なり・書き出しの材料)。
    func items(in collection: CollectionRow) -> [CollectionItemRow] {
        itemsOf(collection.id)
    }

    /// このコレクションの本を並べたときの先頭 `limit` 冊(本棚の札が描く分)。答えは `items(in:sort:)` の先頭と**必ず同じ**。
    ///
    /// ■ なぜ控えるのか(2026-09-27、表示の切り替えの監査)
    /// 本棚の札は 1 枚ごとに `items(in:sort:)` でコレクションの全冊を並べてから先頭の数冊だけを使っていた。並べ替えは数千冊の
    /// コレクションで 1 回数百ミリ秒かかり(`itemsMemo` のコメント)、本棚の body は表紙を 1 冊抽出するたび(`revision`)・ホームへ
    /// 戻って作り直すたびに組み直されるので、札の数だけ全冊の並べ替えが繰り返され、戻った直後の本棚がもたついていた。
    ///
    /// 並べ直しの答えを変えうるものは、本の出し入れ・名前・追加日時・付け替え(どれも書き込みの口を通る → `itemOrderRevision`)、
    /// 日付(`fileDatesRevision`)、タイトル(`BookTitleResolver.stateToken`。タイトル順のときだけ)と並び順。**表紙の状態・比だけの
    /// 書き込み(抽出の結果)は並びを変えない**ので、書き込みの口(`updateItem`)は控えを残す ―― ここを捨てると
    /// 抽出 1 冊ごとに全札の並べ替えに戻る。上位 N 件だけを選ぶ方法にしなかったのは、同じ名前の本どうしの前後まで今の
    /// 全件の並べ替えと一致させるため(札の見た目を 1 冊も変えない)。
    func leadingItems(in collection: CollectionRow, sort: ItemSortOption, limit: Int) -> [CollectionItemRow] {
        let key = LeadingItemsMemoKey(collectionID: collection.id, sort: sort, limit: limit)
        let titleToken: String? = switch sort {
        case .titleAscending, .titleDescending: titleResolver.stateToken
        default: nil
        }
        if let memo = leadingItemsMemo[key], memo.itemOrderRevision == itemOrderRevision,
           memo.fileDatesRevision == fileDatesRevision, memo.titleToken == titleToken {
            return currentItems(memo.itemIDs)
        }
        // 古い控え(並びが変わった後のもの)は、消えた行を指していることがあるので持ち続けない。
        if leadingItemsMemoRevision != itemOrderRevision {
            leadingItemsMemo.removeAll()
            leadingItemsMemoRevision = itemOrderRevision
        }
        let result = Array(items(in: collection, sort: sort).prefix(limit))
        leadingItemsMemo[key] = LeadingItemsMemoEntry(
            itemOrderRevision: itemOrderRevision, fileDatesRevision: fileDatesRevision, titleToken: titleToken, itemIDs: result.map(\.id)
        )
        return result
    }

    /// 控えた id の並びを、窓口の今の行にして返す(段 5。控えは id だけを持ち、表紙の結果で控えを捨てない今の決まりのまま、表紙の状態は
    /// 今の値になる)。消えた行は飛ばす(控えは並びが変わる変更で捨てるので、ふつうは無い)。
    private func currentItems(_ ids: [UUID]) -> [CollectionItemRow] {
        guard !didRelease else { return [] }
        return ids.compactMap { rows.row(CollectionItemRow.self, id: RecordID(value: $0)) }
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
        let itemIDs: [UUID]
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
        in collection: CollectionRow, sort: ItemSortOption, matching query: LibrarySearchQuery?,
        keeping keptBookID: String? = nil
    ) -> [CollectionItemRow] {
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
        if let memoized = itemsMemo[key] { return currentItems(memoized) }
        let result: [CollectionItemRow]
        if let query {
            result = sorted(itemsOf(collection.id).filter { $0.bookID == kept || itemMatches($0, query: query) }, sort: sort)
        } else {
            result = items(in: collection, sort: sort)
        }
        rememberItems(result, for: key)
        return result
    }

    /// 並べた一覧の控え(2026-09-25 の監査)。
    ///
    /// コレクションの中の一覧は、`items(in:sort:matching:)` を 1 回の描き直しで 5〜6 回呼び、並べ替えは 1 回ごとに全冊の比較
    /// (名前順なら `localizedStandardCompare` と SwiftData の読み出し)をする。描き直しは表紙を 1 冊抽出するたび・選ぶたび・
    /// 検索の 1 文字ごとに起きるので、数千冊のコレクションではメインを 1 回あたり数百ミリ秒使っていた。
    ///
    /// 答えを変えうるものはすべて鍵に入れる: 中身・名前・追加日時・付け替え(`itemOrderRevision`。どれも書き込みの口を通る)、日付(`fileDatesRevision`)、タイトルと検索の文字列(`BookTitleResolver.stateToken`。
    /// タイトル順か検索中だけ ―― 名前順の並びはメタデータで変わらない)、並び順と検索語。
    ///
    /// **寿命は `itemOrderRevision`**(2026-10-05 の効率の監査 B8。札の先頭の控え `leadingItems` と同じ)。以前は鍵に `revision` を入れ、
    /// 控えを次のランループで捨てていた。`revision` は表紙を 1 冊抽出するたびにも進むので、選ぶ・矢印キー・表紙の大きさのスライダーの
    /// 1 コマ・抽出の 1 冊のたびに、数千冊のコレクションを全部並べ直していた(1 回数百ミリ秒)。抽出の結果(表紙の状態・比)は並びも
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
    private var itemsMemo: [ItemsMemoKey: [UUID]] = [:]
    private var itemsMemoRevision: UInt64 = 0
    private static let itemsMemoLimit = 16

    private func rememberItems(_ items: [CollectionItemRow], for key: ItemsMemoKey) {
        if itemsMemo.count >= Self.itemsMemoLimit { itemsMemo.removeAll() }
        itemsMemo[key] = items.map(\.id)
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
        in library: LibraryRow, sort: ItemSortOption, matching query: LibrarySearchQuery?
    ) -> [CollectionRow] {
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
        if let memoized = collectionsMemo[key] { return memoized.compactMap { collection(withID: $0) } }
        let all = collections(in: library, sort: sort)
        let result = query.map { query in
            all.filter { collection in
                query.matches(normalized: LibrarySearchQuery.normalized(collection.name))
                    || containsItem(in: collection, matching: query)
            }
        } ?? all
        if collectionsMemo.count >= Self.itemsMemoLimit { collectionsMemo.removeAll() }
        collectionsMemo[key] = result.map(\.id)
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
    private var collectionsMemo: [CollectionsMemoKey: [UUID]] = [:]
    private var collectionsMemoRevision: UInt64 = 0

    /// コレクションの冊数(札・見出し・インスペクタ)。窓口から親の子を全部引くので、出し入れの
    /// 番号(`itemOrderRevision`)が同じ間は控える(2026-10-05 の効率の監査 B8)。
    func itemCount(in collection: CollectionRow) -> Int {
        if itemCountMemoRevision != itemOrderRevision {
            itemCountMemo.removeAll()
            itemCountMemoRevision = itemOrderRevision
        }
        if let count = itemCountMemo[collection.id] { return count }
        let count = itemsOf(collection.id).count
        itemCountMemo[collection.id] = count
        return count
    }
    private var itemCountMemo: [UUID: Int] = [:]
    private var itemCountMemoRevision: UInt64 = 0

    /// このコレクションの中に、検索に一致する本が1冊でもあるか。
    ///
    /// 絞り込んだ一覧からコレクションを開くとき、検索を残すかどうかをこれで決める
    /// (WelcomeLibraryState.searchTextのコメント参照)。
    func containsItem(in collection: CollectionRow, matching query: LibrarySearchQuery) -> Bool {
        itemsOf(collection.id).contains { itemMatches($0, query: query) }
    }

    private func itemMatches(_ item: CollectionItemRow, query: LibrarySearchQuery) -> Bool {
        query.matches(normalized: titleResolver.searchableText(forBookID: item.bookID))
    }

    /// これらのコレクションを指している「常に先頭/末尾」の指定を、すべてのライブラリから外す。
    /// **削除・別のライブラリへの移動の前に呼ぶ**(知らせは呼び出し側の notifyChanged。保存は窓口が書いた回の終わりに送る)。
    ///
    /// 引く側(pinnedFirstCollection)はどのみちそのライブラリのコレクションの中からしか探さないので、
    /// これを呼ばなくても表示は正しい。それでも消しておくのは、設定の面に「指定なし」以外の
    /// 何かが残らないようにするためと、移したコレクションを元のライブラリへ戻したときに
    /// 固定が勝手に復活しないようにするため。
    private func clearPins(referencing collectionIDs: Set<UUID>) {
        guard !collectionIDs.isEmpty else { return }
        for library in allLibraries() {
            let clearsFirst = library.pinnedFirstCollectionID.map(collectionIDs.contains) ?? false
            let clearsLast = library.pinnedLastCollectionID.map(collectionIDs.contains) ?? false
            guard clearsFirst || clearsLast else { continue }
            updateLibrary(library.id) { library in
                if clearsFirst { library.pinnedFirstCollectionID = nil }
                if clearsLast { library.pinnedLastCollectionID = nil }
            }
        }
    }

    func library(withID id: UUID) -> LibraryRow? {
        guard !didRelease else { return nil }
        return rows.row(LibraryRow.self, id: RecordID(value: id))
    }

    func collection(withID id: UUID) -> CollectionRow? {
        guard !didRelease else { return nil }
        return rows.row(CollectionRow.self, id: RecordID(value: id))
    }

    /// 同じ id の行が 2 つあることは無い(作るたびに新しい UUID)が、あっても窓口が先に読んだほうを残す(以前の索引と同じ答え)。
    func item(withID id: UUID) -> CollectionItemRow? {
        guard !didRelease else { return nil }
        return rows.row(CollectionItemRow.self, id: RecordID(value: id))
    }

    /// このアプリのコレクションに登録されている本のbookID一覧(「このアプリが知っている本」を
    /// 横断的に集める用途)。
    func allRegisteredBookIDs() -> Set<String> {
        if let memo = registeredBookIDsMemo, memo.revision == itemOrderRevision { return memo.ids }
        let ids = Set(allItems().map(\.bookID))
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
    /// bookID を書き換える所はどれも書き込みの口で `itemOrderRevision` を進める)。
    private var registeredBookIDsMemo: (revision: UInt64, ids: Set<String>, normalized: Set<String>?)?

    /// 本の顔ぶれ(出し入れ・付け替え・名前)が変わるたびに進む番号(`itemOrderRevision`)。表紙の抽出の結果では進まない。
    /// 顔ぶれを写し取る側が、変わっていないときに写し直さないために読む(AppStores.recordCollectionBooks)。
    var itemMembershipRevision: UInt64 { itemOrderRevision }

    /// この本が登録されているコレクションの件数(同じ本を複数のコレクションへ入れられるため件数)。
    func membershipCount(forBookID bookID: String) -> Int {
        items(forBookID: bookID).count
    }

    /// この本を指すセキュリティスコープ付きブックマークのうち最初に見つかったもの
    /// (BookmarkStoreの同名メソッドと同じ用途)。
    func anyBookmarkData(forBookID bookID: String) -> Data? {
        guard !items(forBookID: bookID).isEmpty else { return nil }
        return records.anchorsNow(for: [bookID])[bookID]?.bookmarkData
    }

    /// 手がかり(窓口 C の記録)。
    var records: ItemRecords { ItemRecords(records: rows) }

    /// 同じライブラリの中に同じ名前のコレクションが既にあるか(前後の空白を除いた完全一致)。
    /// `excluding`にはリネーム中のコレクション自身を渡す(自分の名前とは衝突させない)。
    func hasCollectionNamed(
        _ name: String, in library: LibraryRow, excluding: CollectionRow? = nil
    ) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return collectionsOf(library.id).contains {
            $0.id != excluding?.id
                && $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
        }
    }

    /// 同じ名前のライブラリが既にあるか(ライブラリは1階層なので全体で見る)。
    func hasLibraryNamed(_ name: String, excluding: LibraryRow? = nil) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return allLibraries().contains {
            // 既定のライブラリは全言語の既定名を塞ぐ(LibraryRow.occupiedNames参照)。
            $0.id != excluding?.id && $0.occupiedNames.contains(trimmed)
        }
    }

    // MARK: - 並び順

    private func sorted(_ collections: [CollectionRow], sort: ItemSortOption) -> [CollectionRow] {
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
    private func pinned(_ collections: [CollectionRow], in library: LibraryRow) -> [CollectionRow] {
        let firstID = pinnedFirstCollection(in: library)?.id
        let lastID = pinnedLastCollection(in: library)?.id
        guard firstID != nil || lastID != nil else { return collections }
        var head: [CollectionRow] = []
        var tail: [CollectionRow] = []
        var middle: [CollectionRow] = []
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

    private func sorted(_ items: [CollectionItemRow], sort: ItemSortOption) -> [CollectionItemRow] {
        switch sort {
        // 比べる値は 1 冊 1 回だけ取り出す(2026-10-06 の応答性の点検 R4-4 ―― 当時は SwiftData の行の属性を読むたびに重かった。
        // 行の値になった今も形は変えない)。比べ方・入力の順は以前と同じなので並びも同じ。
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
        // (items(in:sort:)のコメント参照)。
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
        _ items: [CollectionItemRow], ascending: Bool, date: KeyPath<BookFileDates, Date?>
    ) -> [CollectionItemRow] {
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
    private func sortedByTitle(_ items: [CollectionItemRow], ascending: Bool) -> [CollectionItemRow] {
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
    func createLibrary(name: String) -> LibraryRow? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasLibraryNamed(trimmed) else { return nil }
        // 末尾の番号は「今ある番号の最大 + 1」(監査 H-14。以前は数を使い、取り消しで戻したライブラリの番号と重なりえた)。
        let library = LibraryRow(name: trimmed, sortOrder: (allLibraries().map(\.sortOrder).max() ?? -1) + 1)
        insertRow(library)
        notifyChanged()
        reload()
        return library
    }

    func rename(_ library: LibraryRow, to newName: String) {
        guard let library = currentLibrary(library) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasLibraryNamed(trimmed, excluding: library) else { return }
        // 名前を変えずに確定した(シートの初期値は表示している見出し ―― 既定のグループなら表示言語の既定名)なら何もしない。
        // 既定のグループのまま残す(2026-12-06 のコードレビュー。以前は読み込み直しの `adoptDefaultLibraryName` が既定へ戻していたが、
        // 名前で既定のグループに戻す仕組みは外した ―― 名前を変えずに OK を押しただけで、表示言語に付いていかなくなった)。
        guard trimmed != library.displayName(language: AppLanguage.currentLocale) else { return }
        updateLibrary(library.id) { library in
            library.name = trimmed
            // 名前が付いた時点で「既定のライブラリ」ではなくなる(以後は表示言語で変わらない。付けた名前が既定名と同じでも、付けた
            // 名前のまま ―― 既定のグループが別にあるときは、その名前は付けられない。hasLibraryNamed)。
            library.usesDefaultName = false
        }
        notifyChanged()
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
        var byID: [UUID: LibraryRow] = [:]
        for library in all { byID[library.id] = library }
        guard orderedIDs.allSatisfy({ byID[$0] != nil }) else { return }

        var didChange = false
        for (index, id) in orderedIDs.enumerated() {
            guard let library = byID[id], library.sortOrder != index else { continue }
            updateLibrary(id) { $0.sortOrder = index }
            didChange = true
        }
        guard didChange else { return }
        notifyChanged()
        reload()
    }

    /// このライブラリのカバーの見せ方(縦横比と、比が合わないときに残す位置・切るか余白を付けるか)を書き込む
    /// (ユーザー要望 2026-09-09、余白は 2026-09-24。歯車 → LibrarySettingsPopover)。
    ///
    /// カバー画像そのものは作り直さない ―― 保存してあるのは切っていない画像で、枠へ合わせるのは
    /// 表示のたびに行うため、切り替えは即時かつ無損失(CoverImageResolver.cropped(_:to:anchor:)
    /// のコメント参照)。`.collectionsDidChange`で他のウインドウの一覧も描き直される。
    func setCoverAppearance(
        _ library: LibraryRow, aspectRatio: CoverAspectRatio, anchor: CoverCropAnchor, fit: CoverFit
    ) {
        guard let library = currentLibrary(library) else { return }
        // 正方形の枠では「向きで切り替える」は選べない(CoverFit.byOrientation)。形を正方形へ変えたとき・読み込んだ値がそうなって
        // いるときは「切り取って埋める」へ戻す。
        let fit = fit.available(frameAspect: aspectRatio.value)
        guard library.coverAspectRatio != aspectRatio || library.coverCropAnchor != anchor
                || library.coverFit != fit else {
            return
        }
        updateLibrary(library.id) { library in
            library.coverAspectRatio = aspectRatio
            library.coverCropAnchor = anchor
            library.coverFit = fit
        }
        notifyChanged()
        reload()
    }


    /// ライブラリを削除する(配下のコレクション・本はカスケードで消える)。
    ///
    /// **ライブラリが1つしか無いときは何もしない。** 帯が空になると、コレクションの作り先が
    /// 無くなってウェルカム画面が操作不能になるため(ensureDefaultLibraryが次の起動で作り直す
    /// までの間、今開いている画面が壊れる)。UI側も2つ以上あるときだけ削除を出す。
    func delete(_ library: LibraryRow) {
        guard allLibraries().count > 1, currentLibrary(library) != nil else { return }
        // カスケードで消える前に、カバー画像のファイルを消すためのidを集めておく
        // (SwiftDataのcascadeはディスク上のファイルまでは面倒を見ない)。
        let collectionIDs = collectionsOf(library.id).map(\.id)
        let itemIDs = collectionIDs.flatMap { itemsOf($0).map(\.id) }
        deleteRows([RecordID(value: library.id)])
        notifyChanged()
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
        name: String, in library: LibraryRow, items: [PendingItem], allowsEmpty: Bool = false
    ) -> CollectionRow? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard currentLibrary(library) != nil, !trimmed.isEmpty, !hasCollectionNamed(trimmed, in: library),
              allowsEmpty || !items.isEmpty else {
            return nil
        }
        let collection = CollectionRow(name: trimmed, libraryID: library.id)
        // 本の行を先に決める(段 5)。1冊も入らなかった(ブックマークが作れない等)ら、何も書かずに終わる ―― 以前は作りかけの行を
        // 足してから消して保存していた。
        let planned = plannedItems(items, collectionID: collection.id, existing: [])
        guard allowsEmpty || !planned.rows.isEmpty else { return nil }
        insertRow(collection)
        insertPlannedItems(planned)
        notifyChanged()
        reload()
        return collection
    }

    func rename(_ collection: CollectionRow, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let collection = currentCollection(collection),
              let library = collection.libraryID.flatMap(library(withID:)),
              !hasCollectionNamed(trimmed, in: library, excluding: collection)
        else { return }
        updateCollection(collection.id) { collection in
            collection.name = trimmed
            collection.updatedAt = Date()
        }
        notifyChanged()
        reload()
    }

    func delete(_ collection: CollectionRow) {
        delete([collection])
    }

    /// コレクションをまとめて削除する(編集モードで選んだぶんをゴミ箱から)。
    /// 1件ずつ消すとそのたびにsave()と通知が走るため、まとめて消して保存は1回だけにする
    /// (removeItems(forBookID:)と同じ理由)。
    func delete(_ collections: [CollectionRow]) {
        let collections = collections.compactMap(currentCollection)
        guard !collections.isEmpty else { return }
        // カスケードで消える前に、カバー画像のファイルを消すためのidを集めておく
        // (SwiftDataのcascadeはディスク上のファイルまでは面倒を見ない)。
        let collectionIDs = collections.map(\.id)
        let itemIDs = collectionIDs.flatMap { itemsOf($0).map(\.id) }
        // 消える前に、常に先頭/末尾の指定から外しておく(clearPins(referencing:)参照)。
        clearPins(referencing: Set(collectionIDs))
        deleteRows(collectionIDs.map(RecordID.init(value:)))
        notifyChanged()
        removeCovers(itemIDs)
        removeTileImages(collectionIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
        reload()
    }

    /// コレクションを別のライブラリへ移す(ユーザー要望 2026-09-09。右クリック → 「移動」)。
    ///
    /// 移す先に同じ名前のコレクションがあるときは**何もしない** ―― 同じライブラリの中で名前が
    /// 重複しないという決まり(hasCollectionNamed)を、移動だけ例外にはできない。UI側は
    /// `canMove(_:to:)`で先に見て、その行を選べないようにする(押しても何も起きないボタンを
    /// 押させない)。
    @discardableResult
    func move(_ collection: CollectionRow, to library: LibraryRow) -> Bool {
        guard canMove(collection, to: library) else { return false }
        // 元のライブラリの「常に先頭/末尾」の指定から外す(clearPins(referencing:)参照)。
        clearPins(referencing: [collection.id])
        updateCollection(collection.id) { collection in
            collection.libraryID = library.id
            // 「更新順」の並びで、移したものが上に来るようにする(棚をいじった記録として素直)。
            collection.updatedAt = Date()
        }
        notifyChanged()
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
    /// どれが動いてどれが残ったのかが画面から読めない ―― 呼び出し側は`canMove(_:to:)`を
    /// 全部について先に見て、1つでも通らなければその行き先を選べないようにする。
    @discardableResult
    func move(_ collections: [CollectionRow], to library: LibraryRow) -> Bool {
        guard !collections.isEmpty,
              collections.allSatisfy({ canMove($0, to: library) })
        else { return false }
        clearPins(referencing: Set(collections.map(\.id)))
        let now = Date()
        for collection in collections {
            updateCollection(collection.id) { collection in
                collection.libraryID = library.id
                // 「更新順」の並びで、移したものが上に来るようにする(棚をいじった記録として素直)。
                collection.updatedAt = now
            }
        }
        notifyChanged()
        reload()
        return true
    }

    /// このコレクションをそのライブラリへ移せるか(いま居るライブラリと、名前が衝突する先を除く)。
    func canMove(_ collection: CollectionRow, to library: LibraryRow) -> Bool {
        guard let collection = currentCollection(collection), currentLibrary(library) != nil,
              collection.libraryID != library.id else { return false }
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
    }

    /// URLから登録の材料を作る。セキュリティスコープ付きブックマークが作れなければnil
    /// (アクセス権が無いURL)。
    ///
    /// `nonisolated`: ブックマークの生成はファイルへの問い合わせを伴い、1件あたりは短いが
    /// 千冊規模の棚では合計で秒に近づく。自動登録フォルダの走査はこれをメインアクターの外で
    /// 回す(CollectionAutoFolderScanner.finishScan参照)。ストアの状態には一切触れない。
    nonisolated static func makePendingItem(for url: URL) -> PendingItem? {
        // ブックマークから解決した URL(メタデータの編集・ビューアの「コレクションに登録」。2026-09-23)は、スコープを開けて
        // いないとブックマークを作れない。落とされた URL・対象フォルダの中の本では何もしない。
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        // StackNest の参照ファイルの本は、どの入口から来ても入れない(2026-10-18 のレビュー。守りを入口ごとに足すと漏れるので
        // ここで): 参照ファイルは StackNest が開くたびに書き直し期限が切れると消すファイルで、行が消えるパスを指し、表紙を作る
        // 待ち行列が鍵の付いた要求を StackNest へ出し続ける。名前だけでなく実ファイルかも見る(同じ名前のフォルダは、BookLoader と
        // 同じくフォルダの本)。
        if !isDirectory.boolValue, isStackNestReferenceFile(url.lastPathComponent) { return nil }
        // 手がかりは記録の共通の手順で作る(`BookRowAnchors.probeRequiringBookmark`。作れなければ入れない ―― 以前どおり)。
        guard let anchors = try? BookRowAnchors.probeRequiringBookmark(url), let bookmarkData = anchors.bookmarkData else { return nil }
        let title = itemTitle(for: url, isDirectory: isDirectory.boolValue)
        return PendingItem(
            url: url, bookmarkData: bookmarkData, title: title,
            identifier: anchors.fileNodeIdentifier,
            fileDates: BookFileDates.read(at: url)
        )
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
        // シークレットフォルダの一覧は FileIO に入る前に読む(テストの一覧 ―― タスクの値 ―― は FileIO の中へ届かない)。
        let secretFolders = SecretFolderStore.currentAppWideMatcher
        return await FileIO.perform {
            urls.filter { decidedNotSecret.contains($0.path) || !secretFolders.contains(path: $0.path) }.compactMap(makePendingItem(for:))
        }
    }

    /// 登録済みの本を、その登録のブックマークを引き継いで別のコレクションへ足すための材料(ファイルには触らない。
    /// WelcomeDropHandling.addKnownBooks)。**シークレットフォルダの本は外す**(`makePendingItems` と同じ ―― 開かずに本の
    /// パスを書く経路は、場所で決める。CLAUDE.md「Secret folders」)。アプリの一覧の写し(作り置きの照合役)で確かめる。
    func pendingItems(reusing items: [CollectionItemRow]) -> [PendingItem] {
        // 何冊も続けて確かめるので、照合役を 1 回だけ取り出す(CLAUDE.md「Secret folders」)。
        let secretFolders = SecretFolderStore.currentAppWideMatcher
        // 手がかりは記録から 1 回の問い合わせで(窓口 C)。
        let anchors = records.anchorsNow(for: items.map(\.bookID))
        return items.compactMap { item in
            guard !secretFolders.contains(path: item.bookID), let bookmark = anchors[item.bookID]?.bookmarkData else { return nil }
            return PendingItem(
                url: URL(filePath: item.bookID), bookmarkData: bookmark, title: item.title,
                identifier: anchors[item.bookID]?.fileNodeIdentifier)
        }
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
    func add(_ items: [PendingItem], to collection: CollectionRow) -> [CollectionItemRow] {
        guard currentCollection(collection) != nil else { return [] }
        let planned = plannedItems(items, collectionID: collection.id, existing: itemsOf(collection.id))
        guard !planned.rows.isEmpty else { return [] }
        insertPlannedItems(planned)
        updateCollection(collection.id) { $0.updatedAt = Date() }
        notifyChanged()
        return planned.rows
    }

    /// 足す本の行と記録の手がかり(`plannedItems` が決め、`insertPlannedItems` が書く)。
    private struct PlannedItems {
        var rows: [CollectionItemRow] = []
        var anchors: [String: BookRowAnchors?] = [:]
        var fileDates: [UUID: BookFileDates] = [:]
    }

    /// 足す本の行を決める(書かない。createCollection/addが共有する)。`existing` はそのコレクションに今ある本。
    private func plannedItems(_ items: [PendingItem], collectionID: UUID, existing: [CollectionItemRow]) -> PlannedItems {
        var existingPaths = Set(existing.map(\.bookID))
        // 識別子は記録から 1 回の問い合わせで(窓口 C)。
        var existingIdentifiers = Set(records.anchorsNow(for: Array(existingPaths)).values.compactMap(\.fileNodeIdentifier))
        var planned = PlannedItems()
        var nextSortOrder = existing.count

        for pending in items {
            let bookID = pending.url.path
            if existingPaths.contains(bookID) { continue }
            if let identifier = pending.identifier, existingIdentifiers.contains(identifier) { continue }
            let item = CollectionItemRow(bookID: bookID, title: pending.title, collectionID: collectionID, sortOrder: nextSortOrder)
            planned.anchors[bookID] = BookRowAnchors(fileNodeIdentifier: pending.identifier, bookmarkData: pending.bookmarkData)
            if let dates = pending.fileDates { planned.fileDates[item.id] = dates }
            existingPaths.insert(bookID)
            if let identifier = pending.identifier { existingIdentifiers.insert(identifier) }
            nextSortOrder += 1
            planned.rows.append(item)
        }
        return planned
    }

    /// 決めた本の行を書く(保存しない)。コレクションへのつなぎは窓口がまとめて 1 回で行う(2026-10-06 の応答性の点検 R4-3 ―― 1 冊ずつ
    /// つなぐと「足す冊数 × コレクションの冊数」になった。実測 1 万冊で 7.9 秒、まとめてつなぐと 0.8 秒)。
    private func insertPlannedItems(_ planned: PlannedItems) {
        guard !planned.rows.isEmpty else { return }
        // 手がかりは行ではなく記録へ(窓口 C。札は行を作る口がまとめて 1 回で付ける ―― 段 8)。
        rows.insert(planned.rows, anchors: planned.anchors, recording: .kept)
        didWriteMembership()
        for (id, dates) in planned.fileDates { fileDatesByItemID[id] = dates }
    }

    /// 多くの本をまとめてコレクションから外して消す(`remove(_:)`・`removeItems(forBookID:)`・`performRemoval`)。保存しない。
    /// コレクションの側からまとめて外すのは窓口(2026-10-06 の応答性の点検 R4-1 ―― 1 冊ずつ消すと「消す冊数 × コレクションの冊数」に
    /// なった。実測 1000/1 万冊で 6.4 秒 → 0.66 秒)。
    private func deleteItems(_ items: [CollectionItemRow]) {
        deleteRows(items.map { RecordID(value: $0.id) })
    }

    /// 本をコレクションから外す(カバー画像のファイルも消す)。
    func remove(_ item: CollectionItemRow) {
        guard let item = currentItem(item) else { return }
        let itemID = item.id
        let bookID = item.bookID
        deleteItems([item])
        if let collectionID = item.collectionID { updateCollection(collectionID) { $0.updatedAt = Date() } }
        notifyChanged(bookID: bookID)
        removeCovers([itemID])
        locationByItemID.removeValue(forKey: itemID)
    }

    /// 本をまとめてコレクションから外す(編集モードで選んだぶんをゴミ箱から)。
    ///
    /// `.collectionsDidChange`のuserInfoに**bookIDは付けない** ―― 複数の本にまたがるので
    /// 1冊ぶんしか入らない枠に何を入れても正しくない(Notification.Name.collectionsDidChangeの
    /// コメント参照。付けなければ受け手は「何かが変わった」として全体を見直す)。
    func remove(_ items: [CollectionItemRow]) {
        let items = items.compactMap(currentItem)
        guard !items.isEmpty else { return }
        let itemIDs = items.map(\.id)
        let now = Date()
        let touchedCollections = Set(items.compactMap(\.collectionID))
        deleteItems(items)
        for id in touchedCollections { updateCollection(id) { $0.updatedAt = now } }
        notifyChanged()
        removeCovers(itemIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
    }

    /// この本の登録をすべてのコレクションから外す(「本ごとの保存データを削除」から)。
    /// 1件ずつremove(_:)を呼ぶとそのたびにsave()が走るため、まとめて消して保存は1回にする。
    func removeItems(forBookID bookID: String) {
        removeItems(forBookIDs: [bookID])
    }

    /// 何冊ぶんかの登録をまとめて外す(`BookSavedDataEraser.deleteAllData`)。保存と通知は 1 回。
    ///
    /// 1 冊ずつ `removeItems(forBookID:)` を呼ぶと、外すたびに索引(`itemOrderRevision` の控え)が捨てられ、次の 1 冊が全登録を
    /// 取り直した(冊数 × 登録数。掃除のウインドウの「表示中をすべて削除」・シークレットフォルダの「データを削除」・起動時の
    /// NonBookFolderSweeper で、1000 冊 × 1 万件ならメインが数十秒止まりえた。2026-10-25 のハング・クラッシュの監査 #12)。
    func removeItems(forBookIDs bookIDs: [String]) {
        let wanted = Set(bookIDs)
        guard !wanted.isEmpty else { return }
        let targets = wanted.flatMap { items(forBookID: $0) }
        guard !targets.isEmpty else { return }
        let itemIDs = targets.map(\.id)
        let now = Date()
        let touchedCollections = Set(targets.compactMap(\.collectionID))
        deleteItems(targets)
        for id in touchedCollections { updateCollection(id) { $0.updatedAt = now } }
        // 1 冊なら従来どおりその本の知らせ。何冊もなら本を限らない知らせ(受け手は全体を見直す)。
        notifyChanged(bookID: wanted.count == 1 ? wanted.first : nil)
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

    func coverRevision(for item: CollectionItemRow) -> Int {
        coverRevisionByItemID[item.id] ?? 0
    }

    /// 抽出が終わり、新しいカバーを書き終えた(CollectionCoverExtractor.extract)。
    ///
    /// setCoverStatus(.ready, ...)と違って、**状態も比も変わっていなくても**描き直させる
    /// (coverRevisionByItemIDのコメント参照)。
    func setCoverReady(aspect: Double, for item: CollectionItemRow) {
        guard let item = currentItem(item) else { return }
        coverRevisionByItemID[item.id, default: 0] &+= 1
        guard item.coverState != .ready || item.coverAspect != aspect else {
            // DBは変わらないので保存はしない。描き直しの合図だけ出す。
            revision &+= 1
            return
        }
        updateItem(item.id) { item in
            item.coverState = .ready
            item.coverAspect = aspect
        }
        notifyChanged(bookID: item.bookID)
    }

    func setCoverStatus(
        _ status: CollectionCoverStatus, aspect: Double, for item: CollectionItemRow
    ) {
        guard let item = currentItem(item), item.coverState != status || item.coverAspect != aspect else { return }
        updateItem(item.id) { item in
            item.coverState = status
            item.coverAspect = aspect
        }
        // `.pending` へ戻すのは「抽出して」の頼みなので、抽出役に積み直させる(結果の印は付けない)。
        notifyChanged(bookID: item.bookID)
    }

    /// 抽出をやり直させる(カバーの上書きが変わったとき)。`.pending`へ戻すだけで、
    /// 実際の抽出はCollectionCoverExtractorが行う。
    func markCoversPending(forBookID bookID: String) {
        let targets = items(forBookID: bookID).filter { $0.coverState != .pending }
        guard !targets.isEmpty else { return }
        for item in targets { updateItem(item.id) { $0.coverState = .pending } }
        notifyChanged(bookID: bookID)
    }

    /// これらの本のうち、抽出に**失敗した**登録だけを`.pending`へ戻す(表紙を出している`.ready`の登録は触らない)。保存と通知は1回だけ。
    ///
    /// ライブラリ機能が OFF の間に表紙の指定を変えた本の作り直しから呼ぶ(CollectionCoverExtractor.redoCoversChangedWhileDisabled)。
    /// `.failed`は表紙の指定を変えるまで二度と抽出されない印なので、指定が変わった本は ON の間の経路(`markCoversPending`)と同じく
    /// 試し直させる(2026-09-21 の監査の L1)。
    /// - Returns: `.pending`へ戻した登録。
    @discardableResult
    func markFailedCoversPending(forBookIDs bookIDs: [String]) -> [CollectionItemRow] {
        let targets = bookIDs.flatMap { items(forBookID: $0) }.filter { $0.coverState == .failed }
        guard !targets.isEmpty else { return [] }
        for item in targets { updateItem(item.id) { $0.coverState = .pending } }
        notifyChanged()
        return targets.compactMap(currentItem)
    }

    /// 登録してある本すべてを、抽出のやり直し待ち(`.pending`)へ戻す。保存と通知は1回だけ。
    ///
    /// カバーの保存の仕方が変わったときの一度きりの移行(CollectionCoverExtractor.
    /// migrateCoverStorageIfNeeded)から呼ぶ。以前はbookIDごとにmarkCoversPending(forBookID:)を
    /// 回していたが、それだと冊数ぶんのsave()と通知が起動時(最初のウインドウが出る前)に走る
    /// (監査で指摘 2026-09-09)。
    func markAllCoversPending() {
        let targets = allItems().filter { $0.coverState != .pending }
        guard !targets.isEmpty else { return }
        for item in targets { updateItem(item.id) { $0.coverState = .pending } }
        notifyChanged()
    }

    /// まだ抽出できていない本(coverStatus == pending)。CollectionCoverExtractor.refill()が使う。
    func itemsAwaitingCover() -> [CollectionItemRow] {
        allItems().filter { $0.coverState == .pending }
    }

    /// 指定したbookIDの登録(全コレクション横断)。
    func items(forBookID bookID: String) -> [CollectionItemRow] {
        guard !didRelease else { return [] }
        return rows.rows(CollectionItemRow.self, bookID: bookID).map(\.row)
    }

    // MARK: - 自動登録フォルダ

    /// 自動登録フォルダとして書くパス(2026-12-06、利用者の決定)。**実体のパス**: 記号リンクを(途中の段も)解き、名前の書き方
    /// (大小文字・Unicode の正規化)をディスクのものに揃えたもの。作れるのは `canonical(_:)` だけなので、自動登録フォルダを書く
    /// 入り口(設定の欄・コレクションの作成・本を追加のパネル・保存データの読み込み)はすべて、ここを通ってから `setAutoFolder` へ来る。
    ///
    /// 実体のパスで持つのは、走査役が足す本のパス・本のブックマークが解ける先(どちらも実体のパスとディスクの綴り)と、同期の確認
    /// (本がフォルダの直下か)・ボリュームの記録(`autoFolderVolume`)を同じ綴りで比べるため。リンクの名前や打った綴りのまま持つと、
    /// 比べるたびにリンクを解き、大小文字を畳む必要があった(以前の作り)。
    ///
    /// **ネットワークのボリュームの段には触らない**(リンクを辿る途中で着いたら、そこまで解いたパスにして、そこから先は打ったまま ――
    /// 共有のボリュームを指すリンクの下は共有のボリュームのパスになり、本のブックマークが解ける先と揃う。応答しない共有で止まる ――
    /// CLAUDE.md、`FinderTagStore` と同じ辿り方)。綴りを直すのもローカルの上だけ。辿れないリンク(ループ・読めない)は、打ったままにする。
    nonisolated struct AutoFolder: Sendable, Equatable {
        let url: URL

        private init(url: URL) { self.url = url }

        /// 実体のパスにする(**ブロッキングする**ので `FileIO` の上で)。
        static func canonicalBlocking(_ url: URL, mounts: MountTable = .current()) -> AutoFolder {
            let isRemote = { (candidate: URL) in NetworkVolumeReading.isOnNetworkVolume(candidate, mounts: mounts) }
            guard let reached = FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed(url, mayRead: { !isRemote($0) })
            else { return AutoFolder(url: url) }
            // 共有の上は綴りを読みに行かない(上の型コメント)。
            return AutoFolder(url: isRemote(reached) ? reached : ItemFacts.onDiskSpelling(reached))
        }

        /// 実体のパスにする(`FileIO` の上で確かめる)。
        static func canonical(_ url: URL) async -> AutoFolder {
            await FileIO.perform { canonicalBlocking(url) }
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
    func setAutoFolder(_ folder: AutoFolder?, for collection: CollectionRow) {
        let path = folder?.url.path
        guard let current = currentCollection(collection), current.autoFolderPath != path else { return }
        updateCollection(collection.id) { $0.autoFolderPath = path }
        // ボリュームの記録はフォルダの記録(窓口 C)の値なので、別のフォルダになれば別の記録を見る(無ければ次に在るのを見たとき ――
        // recordSyncFolderVolumes)。
        notifyChanged()
        reload()
        // 同期しているコレクションのフォルダを替えたら、確かめ直す(フォルダの外になった本を確認の一覧に載せる ―― syncReviewSweep)。
        forgetSyncAttention(of: collection)
        if currentCollection(collection)?.isSynced == true { scheduleExistenceRefresh() }
    }

    /// 自動登録フォルダと同期するかを切り替える(`BookCollection.autoFolderSyncs`)。`updatedAt` は動かさない(棚の設定。
    /// setAutoFolder と同じ)。
    func setAutoFolderSyncs(_ syncs: Bool, for collection: CollectionRow) {
        guard let current = currentCollection(collection), current.autoFolderSyncs != syncs else { return }
        updateCollection(collection.id) { $0.autoFolderSyncs = syncs }
        notifyChanged()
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
        var moves: [String: String] = [:]
        for collection in allCollections() {
            guard let path = collection.autoFolderPath,
                  let moved = change.relocatedPath(for: path).map(MountTable.normalized), moved != path else { continue }
            updateCollection(collection.id) { $0.autoFolderPath = moved }
            moves[path] = moved
            changed = true
        }
        guard changed else { return false }
        // フォルダの記録(ボリュームの記録を持つ)も付け替える。別のボリュームへ移したら、ボリュームの記録は記録の側で消え、次に在るのを
        // 見たときに取り直す(recordSyncFolderVolumes。状況の表の「フォルダの指定を変えたら取り直す」)。フォルダの設定の控え
        // (FolderSettingBookmarks.relocate)が先に付け替えていれば、古い鍵にはもう記録が無く何もしない。
        records.rekey(moves)
        notifyChanged()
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

    /// 同期しているコレクションへ手で本を足そうとしたときの知らせ(`CollectionRow.isSynced`)。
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
    /// フォルダは打ったままの綴りで持つ ―― `AutoFolder`)と、頭の `/private` の有無(どちらも共通部品の `PlaceKey`)。
    ///
    /// 何冊もの本を同じフォルダと比べる(14 回目のコードレビュー): フォルダの鍵は 1 回だけ作り、本の親の
    /// 判定は親の文字列ごとに覚える(同じフォルダの本は親が同じ)。1 冊ごとにフォルダのパスを整え直すと、1 万冊の同期
    /// コレクションで走査のたび・設定の欄の 1 打鍵ごとに、メインアクターの上で万単位の正規化が走った。
    nonisolated struct DirectChildMatcher {
        private let folderKey: PlaceKey
        private var verdicts: [String: Bool] = [:]

        init(folderPath: String) {
            folderKey = PlaceKey(path: folderPath)
        }

        mutating func contains(_ bookID: String) -> Bool {
            let parent = (bookID as NSString).deletingLastPathComponent
            if let known = verdicts[parent] { return known }
            let verdict = PlaceKey(path: parent) == folderKey
            verdicts[parent] = verdict
            return verdict
        }
    }

    /// 自動登録フォルダが設定されているコレクション(走査役が使う)。
    ///
    /// 走査役が使う形のまま **idとURLの組**にして返す(以前はモデルをメインアクターの外へ渡せないためだった)。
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
    func unregisteredURLs(_ urls: [URL], in collection: CollectionRow) -> [URL] {
        let known = Set(itemsOf(collection.id).map(\.bookID))
        return urls.filter { !known.contains($0.path) }
    }

    // MARK: - 移動・リネームへの追従

    /// 同一ボリューム内での移動・リネームに追従する(LayoutStore・BookmarkStoreのreconcileBookIDIfMovedと
    /// 同じ考え方・同じ手順。AppState.open(url:)から本を開くたびに呼ばれる)。
    ///
    /// **パスだけでなくtitleも新しいファイル名へ書き換える**(ユーザー要望 2026-09-10)。
    /// 当時のお気に入りがtitleに触れなかったのは、あちらには表示名を自分で付け替える操作があり、
    /// ユーザーが付けた名前を上書きしてはいけなかったため。
    /// コレクションの本にその操作は無く、CollectionItemRow.titleは「そのファイル/フォルダの名前」
    /// そのものなので、iノードで同一ファイルと確定した以上は古い名前を残す理由がない
    /// (カバー下のキャプションを「ファイル名」にしているとリネーム前の名前が出たままになる)。
    /// ただし書き換えるのは、題が元のファイル名から作った題のときだけ(2026-12-15、DB の共通化の I9 ―― 依頼者「よい」)。
    /// 2026-12-14 まではいつも `book.title` で上書きし、保存データの読み込みが入れた題を消していた。アプリの中の移動
    /// (`applyBookRelocation`)と同じ比べ方にした。
    /// - Parameter candidates: この本と同じファイルノードを指す記録の鍵(LayoutStore の同名の引数のコメント)。
    /// - Parameter isDirectory: 開いた本がフォルダか(新しい題の作り方。AppState が開く前にメインの外で求めた値)。
    ///
    /// collection.updatedAtは**進めない**。あれは棚の並び「更新順」の基準で、ユーザーが本を
    /// 1冊開いただけで棚全体の順番が入れ替わるのは操作と結果が噛み合わない。
    /// - Returns: 付け替えた元の `bookID`(複数あれば 1 つ)。付け替えなかったら nil。AppState がこの元のパスで、4 つのストア・読書位置・記録をまとめて付け替える(`BookRecordRelocator.relocate`)。
    @discardableResult
    func reconcileBookIDIfMoved(book: MangaBook, candidates oldBookIDs: [String], isDirectory: Bool) -> String? {
        guard items(forBookID: book.id).isEmpty else { return nil }
        let sources = Set(oldBookIDs.filter { $0 != book.id && !items(forBookID: $0).isEmpty })
        guard let oldBookID = sources.sorted().first else { return nil }
        // 候補の全部を今のパスへ(本ごとに何行も持つ表なので、窓口は同じ行き先へ全部を動かす)。題の決まりは行の型(`relocateTitle`。
        // 段 7 ―― 以前はここで書き換え、新しい題は開いた本の題 `book.title` だった。記録を残す本の題は BookLoader がファイル名から作るので同じ値)。
        rekeyItems(Dictionary(uniqueKeysWithValues: sources.map { ($0, book.id) }), directoryBookIDs: isDirectory ? [book.id] : [])
        notifyChanged(bookID: book.id)
        return oldBookID
    }

    /// 行のある本の `bookID`(アプリ自身が移した本の付け替えの材料。BookRelocationPlan)。
    var knownBookIDs: Set<String> { Set(allItems().map(\.bookID)) }

    /// アプリ自身が移した・名前を変えた本の棚の行を新しいパスへ付け替える(BookRelocationPlan の型コメント)。
    /// **本そのものの名前が変わったときは、キャプション(`title`)も新しいファイル名にする**(`reconcileBookIDIfMoved` と同じ理由。
    /// 付いていたのがファイル名から決まる題のときだけ ―― 取り込みなどで別の題が入っている行は触らない。決まりは行の型の `relocateTitle`)。
    /// - Returns: 付け替えた本の数。
    @discardableResult
    func applyBookRelocation(_ plan: BookRelocationPlan) -> Int {
        // 実際に動かす組は、付け替えの後の姿で決める(BookRelocationPlan.moves。連なる改名・入れ替えで取り残さない。同じ行き先へ 2 つ来たら
        // 名前の順で先のほうだけ ―― 窓口は本ごとに何行も持つ表なら全部を動かすので、ここで絞ってから渡す。閉じた後は `allItems` が空なので動かさない)。
        let moves = plan.moves(present: knownBookIDs)
        guard !moves.isEmpty else { return 0 }
        rekeyItems(moves, directoryBookIDs: plan.directoryBookIDs)
        notifyChanged()
        return moves.count
    }

    // MARK: - 開く前のURL解決・存在確認

    /// ブックマークを解決して、在れば URL を返す。ブックマークの解決と存在確認はボリュームへの問い合わせなので、多くを続けて
    /// 確かめる所(一覧の並びをたどる「次の本へ」。`AppState.openInSequence`)は `FileIO` の上から呼ぶ。
    /// 「次の本へ」がたどるときは裏の解決(既定)―― 飛ばす本の共有へ繋ぎに行かない。
    ///
    /// 材料は記録の手がかり(ブックマーク・記録したパス・ボリュームの UUID)。ブックマークの無い本は記録したパスで見る(2026-12-13 の見直し。
    /// 以前は空のデータを「使えないブックマーク」として渡し、そこに在る本も開けなかった)。何冊も続けて確かめる所は `volumes` を 1 回作って渡す。
    nonisolated static func existingURL(
        fromBookmark data: Data?, recordedPath: String?, volumeUUID: String? = nil,
        purpose: BookmarkResolution.Purpose = .background, volumes: ItemStatus.Volumes? = nil
    ) -> URL? {
        // 場所の割り出しは窓口 C(`ItemStatus.judge`)。ゴミ箱の中まで追ったものは開かない(一覧で「見つからない」と出している本。
        // BookLocationResolver.resolve のコメント)。
        ItemStatus.judge(.init(recordedPath: recordedPath, bookmark: data, volumeUUID: volumeUUID),
                         volumes: volumes ?? .current(), purpose: purpose).presentURL
    }

    /// キャッシュ済みの存在確認結果。**ファイルアクセスを一切行わない**ので、一覧の描画から
    /// 自由に呼んでよい。まだ確認できていない項目は「存在する」として扱う
    /// (起動直後に全部が消えたように見せない)。
    func cachedFileExists(for item: CollectionItemRow) -> Bool {
        locationByItemID[item.id]?.exists ?? true
    }

    /// 確認済みの「どうなっているか」。まだ確認できていない本はnil
    /// (「本が見つかりません」の文言を理由ごとに変えるために使う)。
    func cachedLocation(for item: CollectionItemRow) -> BookLocation? {
        locationByItemID[item.id]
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
            // 全行の写し・控えも手放す(2026-10-25 のリークの点検。段 5 からは写しを窓口が持つので、窓口に手放させる)。OFF の間も保存データを
            // 正しく保つ仕事(BookRecordRelocator・KnownBooks)は `allItems()` を引くので、そのときにまた読む。
            invalidateLookupCaches()
            rows.release(CollectionItemRow.self)
            rows.release(CollectionRow.self)
            rows.release(LibraryRow.self)
        }
    }

    /// 全登録の実体確認を非同期に予約する。
    func scheduleExistenceRefresh() {
        // ライブラリ機能がOFFの間は確かめない(結果を見る画面がどこにも無い。isLibraryFeatureEnabledのコメント)。
        guard isLibraryFeatureEnabled, !didRelease else { return }
        guard !isRefreshingExistence else {
            needsAnotherExistenceRefresh = true
            return
        }
        isRefreshingExistence = true
        // メインアクターにいるうちに、確かめに要る値(UUIDとData)だけを写し取る。
        // 手がかりは記録から 1 回の問い合わせで(窓口 C)。記録にブックマークの無い本は記録したパスで見る。
        let items = allItems()
        let anchors = records.anchorsNow(for: items.map(\.bookID))
        let probes = items.map {
            BookLocationResolver.Probe(
                itemID: $0.id, bookmark: anchors[$0.bookID]?.bookmarkData, recordedPath: $0.bookID,
                volumeUUID: anchors[$0.bookID]?.fileNodeIdentifier?.volumeUUID
            )
        }
        // 同期しているコレクションの本(ゴミ箱の中かを確かめるのは、同期の確認の一覧に使うこれらだけ)。
        let syncedItemIDs = Set(allCollections().filter(\.isSynced).flatMap { itemsOf($0.id).map(\.id) })
        // 同期しているコレクションのフォルダ(パスと、フォルダの設定の控えのブックマーク ―― SyncFolderStatus)。
        // 記録したボリュームはフォルダの記録(窓口 C)から 1 回の問い合わせで。
        let recordedFolderVolumes = records.anchorsNow(for: allCollections().filter(\.isSynced).compactMap(\.autoFolderPath))
        let syncFolders: [UUID: SyncFolderProbe] = Dictionary(
            allCollections().compactMap { collection -> (UUID, SyncFolderProbe)? in
                guard collection.isSynced, let path = collection.autoFolderPath else { return nil }
                let normalized = MountTable.normalized(path)
                return (collection.id, SyncFolderProbe(
                    path: path, recordedVolume: recordedFolderVolumes[path]?.mountVolume,
                    isAccessible: syncFolderIsAccessible(normalized), bookmark: syncFolderBookmark(normalized)))
            }, uniquingKeysWith: { first, _ in first })
        guard !probes.isEmpty || !syncFolders.isEmpty else {
            isRefreshingExistence = false
            if !locationByItemID.isEmpty { locationByItemID = [:] }
            if !fileDatesByItemID.isEmpty { fileDatesByItemID = [:] }
            publishSyncAttention(folderStatuses: [:], inTrash: [])
            return
        }
        // [weak self]で受けたselfを、awaitをまたぐ前にguard letで強参照へ変換しておく
        // (理由はRecentFilesStore.scheduleRefresh()の同種のコメント参照)。
        // 確かめ(ブックマークの解決・日付の読み取り)はブロッキングする I/O なので FileIO の上で(2026-10-06 の応答性の点検 R7。以前は
        // `Task.detached` で、アクティブ化・ボリュームの着脱のたびに、応答しない共有の本があると協調スレッドプールのスレッドを冊数 ×
        // 30 秒塞いだ)。取り消し(ライブラリ機能を OFF にした)は FileIO が中の旗へ橋渡しする。
        existenceRefreshTask = Task { [weak self] in
            struct Outcome: Sendable {
                let locations: [UUID: BookLocation]
                let dates: [UUID: BookFileDates]
                /// 同期フォルダの様子(SyncFolderStatus)。
                let folderStatuses: [UUID: SyncFolderStatus]
                /// 在るのを見た同期フォルダのうち、ボリュームをまだ記録していないものの同定(フォルダの記録の `mountVolume`)。
                let folderVolumes: [UUID: String]
                /// `.missing` の本のうち、ブックマークがゴミ箱の中へ解けるもの(まだ戻せる)。
                let inTrash: Set<UUID>
            }
            let outcome = await FileIO.perform(qos: .utility) { () -> Outcome? in
                // マウント中のボリュームは1回だけ数えて使い回す(本ごとに数え直すと、
                // 数百冊の棚でマウント一覧の問い合わせがそのぶん繰り返される)。
                let volumes = ItemStatus.Volumes.current()
                let mountedVolumeUUIDs = volumes.mountedVolumeUUIDs
                var result: [UUID: BookLocation] = [:]
                var dates: [UUID: BookFileDates] = [:]
                var inTrash: Set<UUID> = []
                for probe in probes {
                    // 取り消し = ライブラリ機能を OFF にした(setLibraryFeatureEnabled)。残りは確かめない。
                    guard !Cancellation.isRequestedInCurrentScope else { return nil }
                    let status = BookLocationResolver.status(of: probe, volumes: volumes)
                    let location = BookLocationResolver.location(for: status)
                    result[probe.itemID] = location
                    // 見つからない本のうち、ゴミ箱の中にあるもの(戻せるので、同期でも尋ねない)。以前はブックマークをもう一度解いていた。
                    if case .inTrash = status, syncedItemIDs.contains(probe.itemID) {
                        inTrash.insert(probe.itemID)
                    }
                    // 実体に届いた本だけ、ついでに作成日・変更日を読む(fileDatesByItemIDのコメント)。
                    // 読むのは属性だけだが、サンドボックスの外の本なのでスコープを開けてから。
                    if let url = location.url {
                        let didStart = url.startAccessingSecurityScopedResource()
                        dates[probe.itemID] = BookFileDates.read(at: url)
                        if didStart { url.stopAccessingSecurityScopedResource() }
                    }
                }
                var folderStatuses: [UUID: SyncFolderStatus] = [:]
                var folderVolumes: [UUID: String] = [:]
                let mounts = MountTable.current()
                for (id, folder) in syncFolders {
                    guard !Cancellation.isRequestedInCurrentScope else { return nil }
                    let status = Self.syncFolderStatus(folder, mounts: mounts, mountedVolumeUUIDs: mountedVolumeUUIDs)
                    folderStatuses[id] = status
                    if status == .present, folder.recordedVolume == nil,
                       let volume = mounts.volumeIdentifier(URL(fileURLWithPath: folder.path, isDirectory: true)) {
                        folderVolumes[id] = volume
                    }
                }
                return Outcome(
                    locations: result, dates: dates, folderStatuses: folderStatuses,
                    folderVolumes: folderVolumes, inTrash: inTrash)
            }
            guard let self else { return }
            // 途中でやめた結果は一部の本しか含まないので、公開しない。
            guard let outcome, !Task.isCancelled else {
                self.abandonExistenceRefresh()
                return
            }
            let result = outcome.locations
            let dates = outcome.dates
            let recordedPaths = Dictionary(probes.map { ($0.itemID, $0.recordedPath) }, uniquingKeysWith: { first, _ in first })
            self.finishExistenceRefresh(result, fileDates: dates, recordedPaths: recordedPaths)
            // 確かめている間にフォルダや同期を替えたコレクションには、その回の結果を当てない(前のフォルダの様子で一覧に載せない)。
            let current = Set(self.allCollections().filter { collection in
                collection.isSynced && collection.autoFolderPath == syncFolders[collection.id]?.path
            }.map(\.id))
            var foundVolumes: [String: String] = [:]
            for (id, volume) in outcome.folderVolumes where current.contains(id) {
                if let path = syncFolders[id]?.path { foundVolumes[path] = volume }
            }
            self.recordSyncFolderVolumes(foundVolumes)
            self.publishSyncAttention(
                folderStatuses: outcome.folderStatuses.filter { current.contains($0.key) }, inTrash: outcome.inTrash)
        }
    }

    /// 途中でやめた存在確認の後始末。結果は捨て、やめている間に頼まれたぶん(すぐ ON へ戻された)があれば最初からやり直す。
    private func abandonExistenceRefresh() {
        isRefreshingExistence = false
        existenceRefreshTask = nil
        if needsAnotherExistenceRefresh {
            needsAnotherExistenceRefresh = false
            scheduleExistenceRefresh()
        }
    }

    /// 予約した存在確認が終わるまで待つ(**テストのための口**。時間ではなく仕事の終わりで待つ。
    /// ViewerViewModel.settleと同じ考え方)。待っている間に予約し直されたぶんも待つ。
    func settleExistenceRefresh() async {
        while let task = existenceRefreshTask {
            await task.value
        }
    }

    /// 実在確認で、記録したパスとは別の場所に見つかった本(アプリの外で名前を変えた・移した本)。保存データ一式の付け替え役
    /// (AppStores → BookRecordRelocator)へ渡す(2026-09-22、利用者の指示。以前は場所の辞書だけが新しい場所を知り、`bookID` は
    /// その本を開くまで古いままだった ―― キャプション・タイトル・並べ替え・検索が古い名前・古いメタデータで出た)。
    /// 渡し先は窓口 C の知らせ(`FoundMoves`。受け手は AppStores の 1 か所)。テストでは nil(付け替えを起こさない)。
    var foundMoves: FoundMoves?

    ///
    /// **確かめ始めた時点のパス(`recordedPaths`)と今の `bookID` が違う項目は知らせない**(2026-09-22 の監査): 確かめている
    /// 数秒の間にアプリの中で名前を変えると、行は既に新しいパスへ移っている。そこへ「確かめ始めた時点の場所に見つかった」を
    /// 知らせると、付け替えを逆向きに戻してしまう。
    private func reportBooksFoundAtNewPaths(_ result: [UUID: BookLocation], recordedPaths: [UUID: String]) {
        guard let foundMoves else { return }
        var relocations: [FileSystemChange.Relocation] = []
        var seen = Set<String>()
        for item in allItems() {
            guard recordedPaths[item.id] == item.bookID,
                  let url = result[item.id]?.url,
                  PlaceKey(url) != PlaceKey(path: item.bookID),
                  seen.insert(item.bookID).inserted
            else { continue }
            // 古いパスは文字列から作るだけ(`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する。2026-10-11 の規約監査)。向きは見つけた場所に揃える。
            relocations.append(.init(
                from: URL(filePath: item.bookID, directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory), to: url
            ))
        }
        foundMoves.report(relocations)
    }

    private func finishExistenceRefresh(
        _ result: [UUID: BookLocation], fileDates: [UUID: BookFileDates], recordedPaths: [UUID: String]
    ) {
        isRefreshingExistence = false
        existenceRefreshTask = nil
        defer {
            if needsAnotherExistenceRefresh {
                needsAnotherExistenceRefresh = false
                scheduleExistenceRefresh()
            }
        }
        reportBooksFoundAtNewPaths(result, recordedPaths: recordedPaths)
        // 消えた登録の「表紙を作り直した回数」は捨てる(2026-10-25 のリークの点検。消す所が無く、起動の間ずっと増えた)。
        // 確かめは全登録をなめるので、ここが全体を見直すのに合う。
        if !coverRevisionByItemID.isEmpty {
            let liveIDs = Set(allItems().map(\.id))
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

    /// 同期フォルダの設定の控えのブックマーク(パス → ブックマーク。AppStores が `FolderSettingBookmarks` から渡す)。
    /// 無ければ、そのフォルダが見つからなくても、動いたのか消えたのかを見分けられない(SyncFolderStatus.unknown)。
    var syncFolderBookmark: (String) -> Data? = { _ in nil }
    /// 同期フォルダを読む許可があるか(パス → 許可。AppStores が `FolderAccessStore.isPathCovered` を渡す)。
    var syncFolderIsAccessible: (String) -> Bool = { _ in true }

    /// 同期フォルダの様子を決める材料(メインアクターで写し取って `FileIO` へ渡す)。
    nonisolated struct SyncFolderProbe: Sendable {
        let path: String
        /// 記録したボリュームの同定(フォルダの記録の `mountVolume`)。
        let recordedVolume: String?
        let isAccessible: Bool
        let bookmark: Data?
    }

    /// 同期フォルダの様子(docs/14「同期」の状況の表)。
    nonisolated enum SyncFolderStatus: Sendable, Equatable {
        /// そのパスにフォルダが在る(表の 3)。フォルダの外の本・見つからない本を尋ねる。
        case present
        /// 削除された(表の 6: ボリュームは繋がっていて、パスに無く、ブックマークが「そのファイルは無い」)。コレクションを削除するか尋ねる。
        case missing
        /// それ以外: ボリュームが繋がっていない(1)・許可が無い(2)・動いた(4。既存の付け替えを待つ)・ゴミ箱の中(5)・
        /// 見分けられない(ボリュームの記録・ブックマークが無い)。何もしない。
        case unknown
    }

    /// 同期フォルダの様子を、状況の表の順に決める(**ブロッキングする**ので `FileIO` の上で)。順番は自動リネームの対象フォルダの
    /// 切り分け(`AutoRenameTargetProbe.availability`)と同じ ―― 消えていないのに消えたと判定しないよう、ボリュームの接続を同定まで
    /// 確かめてから、はじめてフォルダの有無を見る。動いた・ゴミ箱の中・削除されたは、同期フォルダのブックマークで見分ける
    /// (ブックマークはフォルダそのものを指すので、フォルダ自身の改名も、上のフォルダの改名も、同じく「動いた」)。
    nonisolated static func syncFolderStatus(
        _ probe: SyncFolderProbe, mounts: MountTable, mountedVolumeUUIDs: Set<String>
    ) -> SyncFolderStatus {
        let url = URL(fileURLWithPath: probe.path, isDirectory: true)
        func isPresent() -> Bool {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: probe.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        // 1. ボリュームが繋がっていない(記録したボリュームが、その位置に繋がっていない)。記録が無ければ、許可があって在るとき
        //    以外は見分けられない(2・3 の順は記録があるときと同じ)。
        guard let recordedVolume = probe.recordedVolume else { return probe.isAccessible && isPresent() ? .present : .unknown }
        if mounts.isOnAnUnmountedVolume(url) || mounts.volumeIdentifier(url) != recordedVolume { return .unknown }
        // 2. 許可が無い。
        guard probe.isAccessible else { return .unknown }
        // 3. 在る。
        if isPresent() { return .present }
        // 4・5. 動いた(ゴミ箱の外)・ゴミ箱の中: ブックマークが届く。どちらも何もしない。ブックマークが無ければ見分けられない。
        // 6. 削除された: ブックマークが「無い」と言う。場所の割り出しは窓口 C(`ItemStatus.judge`)。
        guard let bookmark = probe.bookmark else { return .unknown }
        // 「削除された」は窓口 C が「無い」と言い切ったときだけ(docs/14 の表の 6)。ブックマークが解けて先がスコープの中で無いと分かったもの
        // ―― 消えたフォルダ ―― は「無い」。解けた先が許可の外で見えなかったもの(動いた先に在るのかもしれない)は窓口が「無い」と言わない
        // (2026-12-13 の見直しで `ItemStatus.judge` を直した。以前はそれも「削除された」になった)。
        let status = ItemStatus.judge(.init(recordedPath: probe.path, bookmark: bookmark),
                                      volumes: .init(mounts: mounts, mountedVolumeUUIDs: mountedVolumeUUIDs))
        return status == .absent ? .missing : .unknown
    }

    /// 在るのを初めて見た同期フォルダのボリュームを、フォルダの記録(窓口 C の `mountVolume`、札 `.folderSetting`)に書く
    /// (以前は `BookCollection.autoFolderVolume`)。記録がもう値を持てば変えない(確かめる前に読んだ値が nil だったものだけが来る)。
    /// 画面に出る値ではないので、保存だけして知らせは出さない。
    /// - Parameter volumes: フォルダのパス → ボリューム。
    private func recordSyncFolderVolumes(_ volumes: [String: String]) {
        guard !volumes.isEmpty else { return }
        let known = records.anchorsNow(for: Array(volumes.keys))
        var entries: [String: BookRowAnchors?] = [:]
        for (path, volume) in volumes where known[path]?.mountVolume == nil {
            entries[path] = BookRowAnchors(mountVolume: volume)
        }
        if !entries.isEmpty { records.register(entries, owner: .folderSetting, recording: .kept) }
    }

    /// 以前の置き場所(`BookCollection.autoFolderVolume`)の値をフォルダの記録へ移して列を空にする(起動の後に 1 回。
    /// AppStores.prepareItemRecords)。記録が値を持っていれば記録を採る。`CollectionItem` は引かない(ライブラリ機能が OFF でも呼べる)。
    func adoptLegacyAutoFolderVolumes() {
        let legacy = allCollections().filter { $0.legacyAutoFolderVolume != nil }
        guard !legacy.isEmpty else { return }
        let known = records.anchorsNow(for: legacy.compactMap(\.autoFolderPath))
        var entries: [String: BookRowAnchors?] = [:]
        for collection in legacy {
            if let path = collection.autoFolderPath, known[path]?.mountVolume == nil {
                entries[path] = BookRowAnchors(mountVolume: collection.legacyAutoFolderVolume)
            }
            updateCollection(collection.id) { $0.legacyAutoFolderVolume = nil }
        }
        // 記録とコレクションの行は、窓口が書いた回の終わりに一緒に保存する(1 回)。
        records.register(entries, owner: .folderSetting, recording: .kept)
    }

    /// 同期フォルダが見つからないコレクション(確認の一覧に削除の候補として並べる)。
    @Published private(set) var missingSyncFolderCollectionIDs: Set<UUID> = []
    /// `.missing` の本のうち、ゴミ箱の中にあるもの(同期でも尋ねない ―― まだ戻せる)。
    @Published private(set) var inTrashItemIDs: Set<UUID> = []
    /// 同期フォルダがそのパスに在るコレクション。フォルダの外の本・見つからない本を尋ねるのはここだけ(フォルダが無い・読めない・
    /// 動いた間は尋ねない)。帯・左ペインの印が読むので、変わったら知らせる。
    @Published private var presentSyncFolderIDs: Set<UUID> = []

    /// フォルダ・同期の設定を替えたコレクションの、前の様子を忘れる(次の確認の結果が出るまで、帯・一覧に載せない)。
    private func forgetSyncAttention(of collection: CollectionRow) {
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
    func syncReviewItems(in collection: CollectionRow) -> [(item: CollectionItemRow, reason: MissingBookSweep.Reason)] {
        guard let collection = currentCollection(collection), collection.isSynced, let folderPath = collection.autoFolderPath,
              presentSyncFolderIDs.contains(collection.id)
        else { return [] }
        // 同期フォルダは実体のパス(AutoFolder)なので、見つかった場所(ブックマークが解けた実体のパス)とそのまま比べる。
        var matcher = DirectChildMatcher(folderPath: folderPath)
        return itemsOf(collection.id).compactMap { item in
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
    func needsSyncAttention(_ collection: CollectionRow) -> Bool {
        if syncAttentionCache == nil {
            syncAttentionCache = Set(allCollections().filter { isSyncFolderMissing($0) || !syncReviewItems(in: $0).isEmpty }.map(\.id))
        }
        return syncAttentionCache?.contains(collection.id) ?? false
    }
    private var syncAttentionCache: Set<UUID>?

    /// 同期フォルダが見つからないか。
    func isSyncFolderMissing(_ collection: CollectionRow) -> Bool {
        (currentCollection(collection)?.isSynced ?? false) && missingSyncFolderCollectionIDs.contains(collection.id)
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
        }
        enum Reason: Equatable {
            /// 同期フォルダの外に在る(フォルダの外へ移した・元から外に在った)。
            case outsideFolder
            /// 見つからない(削除した・ゴミ箱を空にした)。
            case missing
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

        var isEmpty: Bool { books.isEmpty && goneFolderCollections.isEmpty }
    }

    /// 掃除の候補を数える(何も消さない)。
    func missingBookSweep() -> MissingBookSweep {
        var sweep = MissingBookSweep()
        var missingCountByCollectionID: [UUID: Int] = [:]
        for item in allItems() {
            guard locationByItemID[item.id] == .missing else { continue }
            let collection = item.collectionID.flatMap(collection(withID:))
            // フォルダと同期しているコレクションの本は尋ねない(同期の確認の一覧で尋ねる ―― syncReviewSweep。ここで外すと、空に
            // なった同期のコレクションまで「全部なくなる」として削除する)。
            if collection?.isSynced == true { continue }
            sweep.books.append(
                MissingBookSweep.Book(
                    id: item.id, title: item.title, path: item.bookID,
                    collectionName: collection?.name ?? "", collectionID: collection?.id
                )
            )
            if let collection { missingCountByCollectionID[collection.id, default: 0] += 1 }
        }
        guard !sweep.books.isEmpty else { return sweep }
        // 「全部なくなる」の判定は、そのコレクションの冊数と突き合わせる。
        for collection in allCollections() {
            guard let missingCount = missingCountByCollectionID[collection.id],
                  missingCount == itemsOf(collection.id).count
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
                      collectionID: collection.id, reason: $0.reason)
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
    ) -> (items: [CollectionItemRow], collections: [CollectionRow]) {
        // 一覧を出している間に、同期を始めた・やめたコレクションの本は外さない(どちらの一覧で尋ねるかが変わった ―― 起動時の一覧は
        // 同期していないコレクション、同期の一覧は同期しているコレクションの本だけ。取り消しもそれに合わせて戻すので、変わったものを
        // 外すと戻せなくなる)。
        let items = sweep.books.filter { books?.contains($0.id) ?? true }.compactMap { item(withID: $0.id) }
            .filter { ($0.collectionID.flatMap(collection(withID:))?.isSynced ?? false) == sweep.includesSynced }
        var removedCountByCollection: [UUID: (collection: CollectionRow, count: Int)] = [:]
        for item in items {
            guard let collection = item.collectionID.flatMap(collection(withID:)) else { continue }
            let entry = removedCountByCollection[collection.id]
            removedCountByCollection[collection.id] = (collection, (entry?.count ?? 0) + 1)
        }
        let emptied = removedCountByCollection.values
            .filter { sweep.emptiedCollectionIDs.contains($0.collection.id) && $0.count == itemsOf($0.collection.id).count }
            .map(\.collection)
        // 一覧を出している間に、フォルダが戻った・同期を外した・別のウインドウで消したものは削除しない(今も同期フォルダが
        // 見つからないものだけ ―― 空になるコレクションと同じく、確認した後で変わったものを消さない)。
        let gone = sweep.goneFolderCollections
            .filter { collections?.contains($0.id) ?? true }
            .compactMap { collection(withID: $0.id) }
            .filter { isSyncFolderMissing($0) }
        return (items, emptied + gone)
    }

    /// 掃除を実行する(取り消しの積み場所が無いとき。ふだんは `DataUndoStack.applyMissingBookSweep`)。本をコレクションから外し、
    /// **中身が空になったコレクションは削除する**(ユーザーの指定。自動登録フォルダを持つコレクションも同じ扱い ―― フォルダの指定も
    /// 一緒に失われる点は承知の上での選択)。
    func applyMissingBookSweep(_ sweep: MissingBookSweep, books: Set<UUID>? = nil, collections: Set<UUID>? = nil) {
        let plan = missingBookSweepPlan(sweep, books: books, collections: collections)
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
        deleteItems(allItems())
        deleteRows(allCollections().map { RecordID(value: $0.id) })
        deleteRows(allLibraries().map { RecordID(value: $0.id) })
        notifyChanged()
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
        guard let collectionID = item(withID: itemID)?.collectionID else { return }
        await tileStore.invalidate(collectionIDs: [collectionID])
    }

    /// 起動時に一度、行の無いカバー画像を掃除する(CollectionCoverStore.sweepOrphans参照)。
    ///
    /// **表を読めなかったら掃除しない。** allItems()は読めなかった回を空配列に潰すので、そのまま渡すと
    /// 「行が1つも無い」と見なして全カバーを消してしまう(監査で指摘 2026-09-09)。ここだけは
    /// 読めなかった回を区別する口(`allIfReadable`)で読む。
    func sweepOrphanedCovers() {
        guard !didRelease, let items = rows.allIfReadable(CollectionItemRow.self) else { return }
        let ids = Set(items.map(\.row.id))
        let store = coverStore
        Task { await store.sweepOrphans(keeping: ids) }
    }

    /// 起動時に一度、行の無いコレクションの焼いた絵を掃除する(容量の刈り込みも同時に行う。
    /// CollectionTileImageStore.sweepOrphans参照)。**フェッチに失敗したら掃除しない**理由は
    /// sweepOrphanedCovers()と同じ。
    func sweepOrphanedTileImages() {
        guard !didRelease, let collections = rows.allIfReadable(CollectionRow.self) else { return }
        let ids = Set(collections.map(\.row.id))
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
        let collections: [CollectionSnapshot]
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

    /// ライブラリの控え(行の値。段 5 で列ごとの写しから替えた ―― 列を足したときの写し忘れが無い)。
    struct LibrarySnapshot {
        let row: LibraryRow

        init(_ library: LibraryRow) {
            row = library
        }

        var id: UUID { row.id }
        var name: String { row.name }
        var sortOrder: Int { row.sortOrder }
        var usesDefaultName: Bool { row.usesDefaultName }
    }

    struct CollectionSnapshot {
        /// 消した時点の行。同期フォルダのボリュームの移行の元の列(`legacyAutoFolderVolume`)は写さない(作り直したコレクションでは空 ――
        /// 以前の列ごとの写しと同じ)。
        let row: CollectionRow
        /// 戻せなかったときの一覧に出す、消した時点のコレクショングループの名前(DataUndoShortfall.place)。
        let libraryName: String
        let items: [ItemSnapshot]

        init(_ collection: CollectionRow, libraryName: String, items: [CollectionItemRow]) {
            var row = collection
            row.legacyAutoFolderVolume = nil
            self.row = row
            self.libraryName = libraryName
            self.items = items.map { ItemSnapshot($0, collectionName: collection.name) }
        }

        var id: UUID { row.id }
        var name: String { row.name }
        var libraryID: UUID? { row.libraryID }
    }

    struct ItemSnapshot {
        /// 外した時点の行。
        let row: CollectionItemRow
        /// 戻せなかったときの一覧に出す、外した時点のコレクションの名前(DataUndoShortfall.place)。
        let collectionName: String

        // 手がかり(ブックマーク・識別子)は写さない: 記録(窓口 C)は行を消しても起動の後の `keep` まで残り、移動にも付いていく。
        init(_ item: CollectionItemRow, collectionName: String) {
            row = item
            self.collectionName = collectionName
        }

        var id: UUID { row.id }
        var bookID: String { row.bookID }
        var title: String { row.title }
        var collectionID: UUID? { row.collectionID }

        /// 戻せなかったときの一覧の 1 行。
        func shortfall(_ reason: DataUndoShortfall.Reason) -> DataUndoShortfall {
            DataUndoShortfall(
                id: id, title: title, path: bookID, place: collectionName, collectionID: collectionID, reason: reason)
        }
    }

    /// コレクションの控え(中の本と、消す時点のグループの名前ごと)。
    private func snapshot(of collection: CollectionRow) -> CollectionSnapshot {
        CollectionSnapshot(
            collection, libraryName: collection.libraryID.flatMap(library(withID:))?.name ?? "", items: itemsOf(collection.id))
    }

    /// 本の控え(外す時点のコレクションの名前ごと)。
    private func snapshot(of item: CollectionItemRow) -> ItemSnapshot {
        ItemSnapshot(item, collectionName: item.collectionID.flatMap(collection(withID:))?.name ?? "")
    }

    /// コレクションからの削除の控え。
    struct ItemRemovalRecord {
        let items: [ItemSnapshot]
        /// 削除で書き換えた `BookCollection.updatedAt` の元の値(「更新日」の並びを戻すため)。
        let previousUpdatedAt: [UUID: Date]
        /// 外す前の「どうなっているか」(`restoreLocations`。2026-10-04 の監査 H-8)。
        var locations: [UUID: BookLocation] = [:]
        /// 同期しているコレクションの本も戻す・外し直すか(同期の「コレクションから外す」 ―― 利用者が尋ねられて外した本。ふだんの
        /// 「コレクションから削除」は同期しているコレクションに効かないので、取り消しも同期しているコレクションへは戻さない)。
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
    func deleteRecording(_ collections: [CollectionRow]) -> CollectionDeletionRecord? {
        let collections = collections.compactMap(currentCollection)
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
            library: nil, collections: collections.map(snapshot(of:)), clearedPins: clearedPins
        )
        record.locations = recordedLocations(record.itemIDs)
        performDeletion(of: collections)
        return record
    }

    /// `delete(_ library:)` と同じく消し、控えを返す(ライブラリが 1 つしか無ければ何もしない)。
    func deleteRecording(_ library: LibraryRow) -> CollectionDeletionRecord? {
        guard allLibraries().count > 1, let library = currentLibrary(library) else { return nil }
        let collections = collectionsOf(library.id)
        var record = CollectionDeletionRecord(
            library: LibrarySnapshot(library), collections: collections.map(snapshot(of:)),
            clearedPins: []
        )
        record.locations = recordedLocations(record.itemIDs)
        let collectionIDs = collections.map(\.id)
        deleteRows([RecordID(value: library.id)])
        notifyChanged()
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
        var libraryByID: [UUID: LibraryRow] = [:]
        let existingLibraries = Self.orderedLibraries(allLibraries())
        for library in existingLibraries { libraryByID[library.id] = library }
        if let snapshot = record.library, libraryByID[snapshot.id] == nil {
            var library = snapshot.row
            // 既定のグループは 1 つだけ: 戻す間に別の既定のグループができていたら、ふつうのグループとして戻す(名前がぶつからなくても
            // ―― 以前の既定名「ライブラリ」の行は、今の既定名とは重複しない)。
            if snapshot.usesDefaultName {
                // 既定のグループは 1 つだけ: 戻す間に別の既定のグループができていたら、ふつうのグループとして戻す。名前は利用者が
                // 見ていた表示名から取る(行に入っている名前は以前の既定名「ライブラリ」のことがあり、画面には出ていなかった)。
                // 既定のグループが無い間に、既定名を名乗るふつうのグループができていた場合も同じ(同じ名前が 2 つ並ぶ)。
                if existingLibraries.contains(where: {
                    $0.usesDefaultName
                        || LibraryRow.allDefaultNames.contains($0.name.trimmingCharacters(in: .whitespacesAndNewlines))
                }) {
                    library.name = uniqueName(LibraryRow.defaultName(language: AppLanguage.currentLocale)) { hasLibraryNamed($0) }
                    library.usesDefaultName = false
                }
            } else if hasLibraryNamed(snapshot.name) {
                library.name = uniqueName(snapshot.name) { hasLibraryNamed($0) }
            }
            // 元の位置へ差し込み、全体の番号を 0 から振り直す(監査 H-14。以前は元の番号のまま入れ、消した後に作ったライブラリの
            // 番号と重なって並びが取得の順任せになった)。
            var ordered = existingLibraries
            let position = min(max(snapshot.sortOrder, 0), ordered.count)
            library.sortOrder = position
            insertRow(library)
            libraryByID[snapshot.id] = library
            ordered.insert(library, at: position)
            for (index, each) in ordered.enumerated() where each.sortOrder != index {
                updateLibrary(each.id) { $0.sortOrder = index }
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
            var collection = snapshot.row
            if hasCollectionNamed(snapshot.name, in: library) {
                collection.name = uniqueName(snapshot.name) { hasCollectionNamed($0, in: library) }
            }
            insertRow(collection)
            restoreItems(snapshot.items)
            restoredItemIDs.formUnion(snapshot.items.map(\.id))
            restoredAny = true
        }
        for pin in record.clearedPins {
            guard let library = library(withID: pin.libraryID) else { continue }
            if pin.isFirst, library.pinnedFirstCollectionID == nil {
                updateLibrary(library.id) { $0.pinnedFirstCollectionID = pin.collectionID }
            } else if !pin.isFirst, library.pinnedLastCollectionID == nil {
                updateLibrary(library.id) { $0.pinnedLastCollectionID = pin.collectionID }
            }
        }
        guard restoredAny || record.library != nil else { return DataUndoOutcome(applied: false, shortfalls: shortfalls) }
        notifyChanged()
        reload()
        restoreLocations(record.locations, restoredIDs: restoredItemIDs)
        return DataUndoOutcome(applied: true, shortfalls: shortfalls)
    }

    /// もう一度消す(やり直し)。表紙のファイルは消さない。消す相手が 1 つも無ければ false。
    func reapply(_ record: CollectionDeletionRecord) -> Bool {
        if let snapshot = record.library {
            guard let library = library(withID: snapshot.id), allLibraries().count > 1 else { return false }
            let collectionIDs = collectionsOf(library.id).map(\.id)
            deleteRows([RecordID(value: library.id)])
            notifyChanged()
            removeTileImages(collectionIDs)
            reload()
            return true
        }
        let targets = record.collectionIDs.compactMap { collection(withID: $0) }
        guard !targets.isEmpty else { return false }
        performDeletion(of: targets)
        return true
    }

    /// 取り消せなくなった削除の後片付け: 表紙のファイルを消す(その id の本が今あれば ―― 取り消しで戻っていれば ―― 消さない)。
    func finalizeDeletion(_ record: CollectionDeletionRecord) {
        removeCovers(record.itemIDs.filter { item(withID: $0) == nil })
    }

    /// `remove(_ items:)` と同じくコレクションから外し、控えを返す(表紙のファイルは消さない)。
    func removeRecording(_ items: [CollectionItemRow], includesSynced: Bool = false) -> ItemRemovalRecord? {
        let items = items.compactMap(currentItem)
        guard !items.isEmpty else { return nil }
        var previousUpdatedAt: [UUID: Date] = [:]
        for item in items {
            if let collection = item.collectionID.flatMap(collection(withID:)), previousUpdatedAt[collection.id] == nil {
                previousUpdatedAt[collection.id] = collection.updatedAt
            }
        }
        var record = ItemRemovalRecord(items: items.map(snapshot(of:)), previousUpdatedAt: previousUpdatedAt)
        record.locations = recordedLocations(record.itemIDs)
        record.includesSynced = includesSynced
        performRemoval(of: items)
        return record
    }

    /// 外した本をコレクションへ戻す。**同じ本が今そのコレクションにあれば(自動登録フォルダが足し直した等)戻さない**(戻っているので、
    /// 戻せなかったものには入れない)。コレクションが無くなっていた・同期している本は戻せない(理由つきで返す)。1 冊も戻せなければ
    /// `applied` が false。
    func restore(_ record: ItemRemovalRecord) -> DataUndoOutcome {
        var restoredCollections: [UUID: CollectionRow] = [:]
        var restoredItemIDs = Set<UUID>()
        // 索引はループの後で 1 回だけ捨てる。以前は 1 冊戻すごとに捨てていて、次の 1 冊の `item(withID:)` が全件 fetch と索引の
        // 作り直しになり、「戻す冊数 × 全冊数」でメインが止まった(2026-10-06 の応答性の点検 R4-1。実測 200/2000 冊で 3.5 秒、
        // 1000/1 万冊で 110 秒)。ループの中で見るのは「戻す前からあった本か」だけなので、戻した本が索引に無くても答えは変わらない
        // (戻す本の id はどれも違う)。コレクションに今ある本(足し直された本を二重にしない)も、コレクションごとに 1 回だけ集める
        // (以前は 1 冊ごとに中の全冊をなめた)。
        var presentByCollection: [UUID: (bookIDs: Set<String>, nodes: Set<FileNodeIdentifier>)] = [:]
        // コレクションごとにまとめてつなぐ(`restoreItems`。1 冊ずつつなぐと逆の関係の写し直しで遅い ―― `insertItems` のコメント)。
        var restoredByCollection: [UUID: [ItemSnapshot]] = [:]
        var shortfalls: [DataUndoShortfall] = []
        // 識別子は記録から 1 回の問い合わせで(窓口 C)。
        let collectionIDs = Set(record.items.compactMap(\.collectionID))
        let anchors = records.anchorsNow(
            for: record.items.map(\.bookID) + collectionIDs.flatMap { itemsOf($0).map(\.bookID) })
        for snapshot in record.items {
            guard item(withID: snapshot.id) == nil else { continue }
            guard let collectionID = snapshot.collectionID, let collection = collection(withID: collectionID) else {
                shortfalls.append(snapshot.shortfall(.collectionGone))
                continue
            }
            // フォルダと同期しているコレクションへは戻さない(手では足せない。外した後で同期を ON にした場合 ―― 中身はフォルダが
            // 決める。4 回目のコードレビュー)。
            guard record.includesSynced || !collection.isSynced else {
                shortfalls.append(snapshot.shortfall(.collectionSynced))
                continue
            }
            var present = presentByCollection[collectionID]
                ?? (Set(itemsOf(collectionID).map(\.bookID)),
                    Set(itemsOf(collectionID).compactMap { anchors[$0.bookID]?.fileNodeIdentifier }))
            defer { presentByCollection[collectionID] = present }
            let node = anchors[snapshot.bookID]?.fileNodeIdentifier
            guard !present.bookIDs.contains(snapshot.bookID),
                  !(node.map(present.nodes.contains) ?? false)
            else { continue }
            restoredByCollection[collectionID, default: []].append(snapshot)
            present.bookIDs.insert(snapshot.bookID)
            if let node { present.nodes.insert(node) }
            restoredCollections[collectionID] = collection
            restoredItemIDs.insert(snapshot.id)
        }
        guard !restoredCollections.isEmpty else { return DataUndoOutcome(applied: false, shortfalls: shortfalls) }
        restoreItems(restoredByCollection.values.flatMap { $0 })
        for id in restoredCollections.keys {
            if let previous = record.previousUpdatedAt[id] { updateCollection(id) { $0.updatedAt = previous } }
        }
        notifyChanged()
        restoreLocations(record.locations, restoredIDs: restoredItemIDs)
        return DataUndoOutcome(applied: true, shortfalls: shortfalls)
    }

    /// もう一度外す(やり直し)。表紙のファイルは消さない。もう無い本は外れているので飛ばす。
    func reapply(_ record: ItemRemovalRecord) -> DataUndoOutcome {
        var targets: [CollectionItemRow] = []
        var shortfalls: [DataUndoShortfall] = []
        for snapshot in record.items {
            guard let item = item(withID: snapshot.id) else { continue }
            // フォルダと同期しているコレクションの本は外さない(`restore` と同じ)。
            guard record.includesSynced || item.collectionID.flatMap(collection(withID:))?.isSynced != true else {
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
        removeCovers(record.itemIDs.filter { item(withID: $0) == nil })
    }

    /// `delete(_ collections:)` の中身から、表紙のファイルを消すところを除いたもの。
    private func performDeletion(of collections: [CollectionRow]) {
        let collectionIDs = collections.map(\.id)
        let itemIDs = collectionIDs.flatMap { itemsOf($0).map(\.id) }
        clearPins(referencing: Set(collectionIDs))
        deleteRows(collectionIDs.map(RecordID.init(value:)))
        notifyChanged()
        removeTileImages(collectionIDs)
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
        reload()
    }

    /// `remove(_ items:)` の中身から、表紙のファイルを消すところを除いたもの。
    private func performRemoval(of items: [CollectionItemRow]) {
        let itemIDs = items.map(\.id)
        let now = Date()
        let touchedCollections = Set(items.compactMap(\.collectionID))
        deleteItems(items)
        for id in touchedCollections { updateCollection(id) { $0.updatedAt = now } }
        notifyChanged()
        for itemID in itemIDs { locationByItemID.removeValue(forKey: itemID) }
    }

    /// 控えから行を作り直してコレクションへつなぐ(保存しない)。つなぐのは窓口がコレクションごとにまとめて 1 回で行う
    /// (`insertPlannedItems` のコメント。2026-10-06 の応答性の点検 R4-1)。
    private func restoreItems(_ snapshots: [ItemSnapshot]) {
        guard !snapshots.isEmpty else { return }
        // 戻した本の記録にも札を付ける(段 8。以前は付けなかった。手がかりは控えに無いので札だけ)。
        rows.insert(snapshots.map(\.row), anchors: [:], recording: .kept)
        didWriteMembership()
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

    /// 変更を他のウインドウへ知らせる(保存は窓口が書いた回の終わりに送る)。`bookID`は**本に関わる変更**のときだけ渡す
    /// (Notification.Name.collectionsDidChangeのコメント参照)。
    ///
    /// 前の知らせから後の書き込みが本の行の表紙の結果(状態と比。表紙待ちへ戻したものを除く)だけなら、通知に
    /// `Notification.Name.collectionsDidChangeIsCoverResultKey` を付ける(抽出役の積み直し・シークレットフォルダの数え直しが読み飛ばす)。
    /// 決めるのは書き込みの口(段 8。以前は呼ぶ側が `isCoverResult` を渡していた)。並びの控えも書き込みの口が捨てる。
    private func notifyChanged(bookID: String? = nil) {
        let isCoverResult = writesSinceNotice.any && writesSinceNotice.onlyCoverResults
        writesSinceNotice = (any: false, onlyCoverResults: true)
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
