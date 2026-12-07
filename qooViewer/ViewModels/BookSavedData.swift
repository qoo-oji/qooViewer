import Combine
import Foundation

/// 本の ID で行を持つ窓口が満たす約束(2026-12-08、保存データの読み書きの共通化の段 4 ―― 仕様 M3)。
///
/// 本 1 冊ぶん全部に当てる操作(付け替え・本ごとの全削除・行のある本・同定の記録への補完)を `BookSavedData` が 1 か所で書き、この一覧を
/// 決まった順に回すだけにする。以前は呼ぶ側(付け替え役・本を開く流れ・削除役・知っている本の数え上げ)がストアを 1 つずつ名指しで並べていて、
/// 並べる順も並べる顔ぶれも呼ぶ側ごとに違った(開いて見つかった移動だけ表紙の抽出の控えを付け替えない、など ―― 仕様 V4)。
/// **本の ID で行を持つ窓口を新しく足したら、ここに適合させて `BookSavedData.stores` に並べる**(足し忘れる所を 1 つにする)。
@MainActor
protocol PerBookStore: AnyObject {
    /// 行のある本の ID(読みだけのメタデータの行も含む ―― 付け替え・置き換えの材料)。
    var bookIDsWithRows: Set<String> { get }
    /// アプリの中・外・開いて見つかった移動の付け替え(BookRelocationPlan の型コメント)。知らせは窓口が今どおり出す。
    func relocateRows(_ plan: BookRelocationPlan)
    /// 本ごとの全削除(本ごとの保存データの削除・本でないフォルダの掃除・置き換え)。
    func deleteAllRows(forBookIDs bookIDs: [String])
    /// 同定の記録への補完(本を開いたとき)。行があるときだけ、まだ無いものだけ ―― 条件は窓口ごとに今のまま。
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors)
}

extension BookmarkStore: PerBookStore {
    var bookIDsWithRows: Set<String> { knownBookIDs }
    func relocateRows(_ plan: BookRelocationPlan) { applyBookRelocation(plan) }
    func deleteAllRows(forBookIDs bookIDs: [String]) {
        for bookID in bookIDs { deleteAllBookmarks(forBookID: bookID) }
    }
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {
        guard let identifier else { return }
        backfillFileNodeIdentifier(forBookID: bookID, identifier: identifier)
    }
}

extension LayoutStore: PerBookStore {
    var bookIDsWithRows: Set<String> { knownBookIDs }
    func relocateRows(_ plan: BookRelocationPlan) { applyBookRelocation(plan) }
    /// 行ごと(コレクション表紙・補正も)。この操作は「その本の保存データをすべて消す」(LayoutStore.deleteLayoutRow)。
    func deleteAllRows(forBookIDs bookIDs: [String]) {
        for bookID in bookIDs { deleteLayoutRow(forBookID: bookID) }
    }
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {
        guard let identifier else { return }
        backfillFileNodeIdentifier(forBookID: bookID, identifier: identifier)
    }
}

extension BookMetadataStore: PerBookStore {
    var bookIDsWithRows: Set<String> { knownBookIDs }
    func relocateRows(_ plan: BookRelocationPlan) { applyBookRelocation(plan) }
    func deleteAllRows(forBookIDs bookIDs: [String]) {
        for bookID in bookIDs { delete(forBookID: bookID) }
    }
    /// メタデータは識別子の有無に関わらず、手がかり(ブックマークと識別子)を足す(EPUB・PDF の書き出しが今開いていない本の実体へ届くため。
    /// 以前の `AppState` の開く流れと同じ)。
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {
        backfillIdentifiers(forBookID: bookID, anchors: anchors)
    }
}

extension CollectionStore: PerBookStore {
    /// 控え(`allRegisteredBookIDs` ―― 本の出し入れ・付け替えで必ず作り直す)から。`knownBookIDs` は呼ぶたびに全登録の bookID を読むので使わない
    /// (掃除のウインドウ・シークレットフォルダの設定の数え直し・表紙の zip の照合のたびに 1 万件ぶん読んでいた ―― 段 4 のレビュー R4-1)。
    var bookIDsWithRows: Set<String> { allRegisteredBookIDs() }
    func relocateRows(_ plan: BookRelocationPlan) { applyBookRelocation(plan) }
    /// まとめて外す(1 冊ずつだと 1 冊ごとに全登録を取り直した。CollectionStore.removeItems(forBookIDs:))。
    func deleteAllRows(forBookIDs bookIDs: [String]) { removeItems(forBookIDs: bookIDs) }
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {
        guard let identifier else { return }
        backfillFileNodeIdentifier(forBookID: bookID, identifier: identifier)
    }
}

extension ReadingStateStore: PerBookStore {
    var bookIDsWithRows: Set<String> { bookIDs }
    func relocateRows(_ plan: BookRelocationPlan) { relocate(plan.bookIDs) }
    /// まとめて消して保存 1 回、`.bookReadingStatesDidDelete` を出す(開いているビューアは以後書かない)。1 冊ずつだと N 冊で保存が N 回走る。
    func deleteAllRows(forBookIDs bookIDs: [String]) { delete(forBookIDs: Set(bookIDs)) }
    /// 読書位置だけの本は補完しない(今と同じ ―― 台帳 A53:S1:O8)。
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {}
}

/// 本 1 冊ぶんの保存データ全部に同じ操作をする窓口(アプリで 1 つ。`AppStores` が作る ―― 2026-12-08、保存データの読み書きの共通化の段 4、仕様 M2)。
///
/// 付け替え・削除・名前の付いた削除・「行のある本」の集合・同定の記録への補完・古いページの鍵の直しを、ここで 1 回だけ書く(R3)。画面と仕事は、
/// ストアの組や `ModelContext` ではなくこれを受け取る(表 D の D-27)。以前の置き場所:
/// - 付け替え: `BookRecordRelocator.apply` と `AppState` の開く流れの 2 本(順と、表紙の抽出の控えの扱いが違った ―― V4)。
/// - 削除: `BookSavedDataEraser`(5 か所で組み立てていた)と `BookDataDeletion`(名前の付いた消し方)。
/// - 知っている本: `KnownBooks.collect` の 2 通りと `collectWithoutFeatures`、付け替え役の `knownBookIDs`(V5・Q3・Q4)。
/// - 補完と鍵の直し: `AppState` が 4 つ・2 つのストアを名指しで呼んでいた。
///
/// `ObservableObject` なのは画面へ `.environmentObject` で配るため(読書位置の窓口を配るシーンすべてに並べる ―― 入れ忘れは実行時に落ちるので規則で
/// 揃える。計画 §9.3)。何も publish しない(値は各窓口の知らせで取り直す)。
///
/// 開いている本を除く・記録しない文脈で呼ばない、の判定は今のまま呼ぶ側が持つ(仕様 §4「作らないもの」―― 窓口は窓を知らない)。
@MainActor
final class BookSavedData: ObservableObject {
    let bookmarkStore: BookmarkStore
    let layoutStore: LayoutStore
    let metadataStore: BookMetadataStore
    let collectionStore: CollectionStore
    let readingStates: ReadingStateStore
    /// ライブラリ機能が OFF の間に表紙の指定が変わった本の控え(中身はパス)を持っている。保存データではないが、パスで本を覚えているので、本が
    /// 移ったら控えも付け替える(2026-09-21 の監査 docs/plans/feature-toggle-audit.md の D2)。テストでは無いことがある。
    private weak var coverExtractor: CollectionCoverExtractor?
    /// 消す本のページ一覧を一緒に消すキャッシュ。既定はアプリのもの、テストの中では nil(共有のキャッシュに触らない)。消えることを確かめる
    /// テストは一時フォルダのもの(BookDiskCaches(directory:))を渡す。注入を `AppStores.Dependencies` へ寄せるのは段 7。
    var pageListCache: BookPageListCache?

    static var defaultPageListCache: BookPageListCache? {
        RuntimeEnvironment.isRunningTests ? nil : .shared
    }

    init(
        bookmarkStore: BookmarkStore, layoutStore: LayoutStore, metadataStore: BookMetadataStore,
        collectionStore: CollectionStore, readingStates: ReadingStateStore,
        coverExtractor: CollectionCoverExtractor? = nil,
        pageListCache: BookPageListCache?
    ) {
        self.bookmarkStore = bookmarkStore
        self.layoutStore = layoutStore
        self.metadataStore = metadataStore
        self.collectionStore = collectionStore
        self.readingStates = readingStates
        self.coverExtractor = coverExtractor
        self.pageListCache = pageListCache
    }

    /// 本の ID で行を持つ窓口。**当てる順はこの並び**(以前のアプリの中・外の移動の付け替えの順。開いて見つかった移動も揃えた ―― V4)。
    private var stores: [any PerBookStore] {
        [bookmarkStore, layoutStore, metadataStore, collectionStore, readingStates]
    }

    /// 同定の記録の窓口(どのストアも同じ 1 つの表を持つ)。保存データから本の場所を割り出す口(`StoredBookLocator`)へ渡す。
    var fileRecords: FileRecordStore { collectionStore.fileRecords }

    // MARK: - 付け替え(V4)

    /// 本の保存データを `plan` のとおり付け替える。アプリの中・外の移動(`BookRecordRelocator`)と本を開いて見つかった移動(`AppState`)の
    /// どちらもここを通る。開いている本を除くのは呼ぶ側(付け替え役は閉じるまで待ち、開く流れは開く本そのもの)。
    func relocate(_ plan: BookRelocationPlan) {
        guard !plan.isEmpty else { return }
        for store in stores { store.relocateRows(plan) }
        coverExtractor?.relocateBooksChangedWhileDisabled(plan.bookIDs)
    }

    // MARK: - 削除

    /// 本に関する保存データを、種類を問わずすべて削除する(コレクションの登録・ブックマーク・レイアウトの行ごと・メタデータ・読書位置)と、
    /// ページ一覧のキャッシュ(本のパスとページ名を持つ ―― 2026-09-22 の監査)。「本ごとの保存データを削除」ウインドウ・シークレットフォルダの設定・
    /// 本でないフォルダの掃除・置き換えでゴミ箱へ行かなかった本が使う。取り消せない(確認文で言う)。
    ///
    /// 読書位置まで消すのは、これを残すと掃除のウインドウにも、その本の行が出続けてしまうため(LibraryCleanupViewModel.deleteAllData のコメント)。
    ///
    /// - Returns: ページ一覧のキャッシュを消している裏の仕事(キャッシュを持たないときは nil)。呼び出し側は待たなくてよい。
    @discardableResult
    func deleteAllData(forBookIDs bookIDs: [String]) -> Task<Void, Never>? {
        for store in stores { store.deleteAllRows(forBookIDs: bookIDs) }
        guard let pageListCache else { return nil }
        return Task { await pageListCache.remove(forBookIDs: bookIDs) }
    }

    /// 利用者が本 1 冊ぶんの「レイアウトをすべて削除」(ブックマーク・レイアウトの編集ウインドウの確認の後)。消すのは狭義のレイアウト
    /// (読み方向・見開き・ページ順・ページ単位の設定 ―― `LayoutStore.discardPageLayout`)で、コレクション表紙・切り出し位置・書き出し用の
    /// カバー・補正は残す(2026-10-04 の監査 BE-2 / §3 の決定 7。以前の `BookDataDeletion`)。
    func deleteLayout(forBookID bookID: String) {
        layoutStore.discardPageLayout(forBookID: bookID)
    }

    /// 「ブックマークおよびレイアウトをすべて削除」(確認の後)。レイアウトは `deleteLayout` と同じ狭義のもの。
    func deleteBookmarksAndLayout(forBookID bookID: String) {
        bookmarkStore.deleteAllBookmarks(forBookID: bookID)
        layoutStore.discardPageLayout(forBookID: bookID)
    }

    /// 書き出した本の保存データの片付け(環境設定の書き出しの「保存データ」が「削除」のとき)。ブックマーク・狭義のレイアウト・メタデータ・
    /// 読書位置を消し、コレクション・コレクション表紙は残す(設定の説明文のとおり)。片付けの時点にあるものをすべて消す(仕様 §10 の Q2 で B)。
    ///
    /// 読書位置は窓口が消して `.bookReadingStatesDidDelete` を出し、開いているビューア(書き出した窓も、同じ本を開いているほかの窓も)は以後
    /// その行へ書かない(V2)。以前は書き出した窓のビューアが自分で `discardReadingState` を呼んでいた(表 D の D-22)。
    func deleteAfterExport(forBookID bookID: String) {
        bookmarkStore.deleteAllBookmarks(forBookID: bookID)
        layoutStore.discardPageLayout(forBookID: bookID)
        metadataStore.delete(forBookID: bookID)
        readingStates.delete(forBookIDs: [bookID])
    }

    // MARK: - 行のある本(V5・Q3・Q4)

    /// どこかの窓口に行がある本すべて(読みだけのメタデータの行の本も含む ―― 仕様 §10 の Q3 で A)。付け替え・置き換え・起動時の同定の記録の
    /// 掃除で残すパス・コレクション表紙の zip の照合・シークレットフォルダの設定の削除・本でないフォルダの掃除が使う。
    var bookIDsWithRows: Set<String> {
        var ids = Set<String>()
        for store in stores { ids.formUnion(store.bookIDsWithRows) }
        return ids
    }

    /// 保存データを持つ本(V5 の基): 行のある本から、**ファイル名から読んだだけのメタデータの行しか無い本**を除いたもの。本ごとの保存データの
    /// 削除ウインドウの一覧(2026-09-22 の監査: 解析した本はすべて行を持つので、数えるとスマートライブラリの対象フォルダの全冊が並んだ)。
    /// 補正・切り出し位置・指紋・取り込み済みの印だけを持つ本も入る(仕様 §10 の Q1 で A)。
    var bookIDsWithSavedData: Set<String> {
        var ids = metadataStore.bookIDsWithUserMetadata
        for store in stores where !(store is BookMetadataStore) { ids.formUnion(store.bookIDsWithRows) }
        return ids
    }

    /// 機能に属さない保存データを持つ本: 狭義のレイアウト・書き出し用のカバーの指定・コレクション表紙・ブックマーク・読書位置(仕様 §10 の Q4 で A
    /// ―― 以前の `KnownBooks.collectWithoutFeatures` / `collect(includingMetadata: false)` と同じ顔ぶれ。補正などだけの本は入れない)。
    ///
    /// - Parameter includingCollections: コレクションの本も入れるか。**メタデータ生成の母体は false**(コレクションの本は記録した一覧
    ///   `MetadataCorpusStore` から足す ―― ライブラリ機能が OFF の間も `CollectionItem` を読まないため)。**起動時の読みだけの行の掃除で残す本は
    ///   true**(メタデータの行のほかに本を覚えている理由。メタデータの行を入れると、行があるから一覧に出て一覧に出るから行が残る、の輪になる)。
    func bookIDsWithFeatureFreeData(includingCollections: Bool) -> Set<String> {
        var ids = layoutStore.layoutBookIDs
        ids.formUnion(layoutStore.coverOverrideBookIDs())
        ids.formUnion(layoutStore.shelfCoverBookIDs())
        ids.formUnion(bookmarkStore.groups.map(\.bookID))
        if includingCollections { ids.formUnion(collectionStore.allRegisteredBookIDs()) }
        ids.formUnion(readingStates.bookIDs)
        return ids
    }

    // MARK: - 本を開いたとき(補完・鍵の直し)

    /// 同定の記録への補完(段 8b から行には書かず、記録にだけ足す ―― まだ無いときだけ)。手がかりはメインの外で作ったもの(R9)。
    /// 記録しない文脈・ゴミ箱の中の本では呼ばない(呼ぶ側 ―― `AppState` の開く流れ)。
    func backfillIdentity(forBookID bookID: String, identifier: FileNodeIdentifier?, anchors: BookRowAnchors) {
        for store in stores { store.backfillIdentity(forBookID: bookID, identifier: identifier, anchors: anchors) }
    }

    /// 付け替え漏れのページの鍵(2026-09-21 より前に移したフォルダの本)を、ページが分かったいま直す(PageKeyRelocation.repairs。フォルダの本で
    /// なければ何もしない)。ページの鍵を持つのはレイアウトとブックマーク(読書位置の最後のページの鍵は付け替えで直す ―― 今と同じ)。
    func repairStalePageKeys(forBookID bookID: String, currentPageKeys: [String]) {
        layoutStore.repairStalePageKeys(forBookID: bookID, currentPageKeys: currentPageKeys)
        bookmarkStore.repairStalePageKeys(forBookID: bookID, currentPageKeys: currentPageKeys)
    }
}
