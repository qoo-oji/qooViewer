import Foundation
import SwiftData

// コレクションの 3 つの表の値の型(2026-12-15、DB 操作の共通部品化の段 5 ―― docs/plans/db-commonization-plan-2026-12-14.md の「段 5 の中身」)。
// 列の意味はモデル(BookLibrary・BookCollection・CollectionItem)のコメントのとおり。保存の都合の `…Raw` の列は列挙で持つ(提案 §6.9 の L1)。
// どれも自前の id を持ち(`IdentifiedRow`)、窓口の行の id はその値になる。

/// コレクショングループ(`BookLibrary`)。
nonisolated struct LibraryRow: Hashable, Identifiable {
    var id: UUID
    var name: String
    var sortOrder: Int
    var createdAt: Date
    /// 既定のグループか(`BookLibrary.usesDefaultName` のコメント。名前で既定と決めることはしない)。
    var usesDefaultName: Bool
    var coverAspectRatio: CoverAspectRatio
    var coverCropAnchor: CoverCropAnchor
    var coverFit: CoverFit
    var pinnedFirstCollectionID: UUID?
    var pinnedLastCollectionID: UUID?
    /// 余白の色(`AppearanceSettings` が読む生の値。グループの削除の控えが写し、⌘Z で戻す)。
    var coverBackgroundColorRaw: String?

    /// 新しいグループ(モデルの init と同じ既定: id は新しく、作成日は今、表紙の比・残す位置・収め方は列の既定)。
    init(name: String, sortOrder: Int = 0, usesDefaultName: Bool = false) {
        id = UUID()
        self.name = name
        self.sortOrder = sortOrder
        createdAt = Date()
        self.usesDefaultName = usesDefaultName
        coverAspectRatio = .portrait
        coverCropAnchor = .center
        coverFit = .crop
        pinnedFirstCollectionID = nil
        pinnedLastCollectionID = nil
        coverBackgroundColorRaw = nil
    }

    /// 表示・書き出し・重複判定に使う名前。既定のライブラリだけ、DBの文字列ではなく
    /// 表示言語の訳を返す(`BookLibrary.usesDefaultName` のコメント参照)。
    ///
    /// - Parameter language: 表示言語のLocale。ビューは`@Environment(\.locale)`、
    ///   それ以外は`AppLanguage.currentLocale`(Localization の決まりごと。CLAUDE.md)。
    func displayName(language: Locale) -> String {
        usesDefaultName ? Self.defaultName(language: language) : name
    }

    /// 既定のライブラリの見出し。
    static func defaultName(language: Locale) -> String {
        String(localized: "Collection Group", language: language)
    }

    /// 表示言語ごとの既定名すべて。
    static var allDefaultNames: Set<String> {
        Set(AppLanguage.allCases.map { defaultName(language: $0.locale) })
    }

    /// 2026-12-05 までの既定名(UI 名が「ライブラリ」だった頃。同じ日に「コレクショングループ」へ改めた)。
    ///
    /// 古い版が書き出した保存データ JSON には、既定のグループがこの文字列の名前で入っている。読み込みが合流させる名前
    /// (`importMergeNames`)に入れてあるので、読み込みは既定のグループへ混ぜる。**この名前の行を既定のグループとして扱うことは
    /// しない**(利用者が自分で付けた名前かもしれない)。
    static let legacyDefaultNames: Set<String> = ["Library", "ライブラリ"]

    /// 名前の重複判定(CollectionStore.hasLibraryNamed)で塞ぐ名前。
    ///
    /// 既定のライブラリは**すべての言語の既定名を塞ぐ**。日本語表示で「ライブラリ」を別に
    /// 作れてしまうと、表示言語を英語へ切り替えた瞬間に同じ名前が2つ帯に並ぶため。
    ///
    /// 既定のグループは、**行に保存してある名前を塞がない**(8 回目のコードレビュー): 既定のグループの行には、作ったときの
    /// 既定名(2026-12-05 までは「ライブラリ」)が保存されたままで、表示には使っていない。それを塞ぐと、画面のどこにも無い
    /// 「ライブラリ」という名前でグループを作れない。
    var occupiedNames: Set<String> {
        usesDefaultName ? Self.allDefaultNames : [name.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    /// 保存データの読み込みが、同じグループとして合流させる名前(LibraryImportExportService)。`occupiedNames` に、既定の
    /// グループでは**以前の既定名(「ライブラリ」/「Library」)も足したもの**(2026-12-05): 古い保存データ JSON の既定のグループは
    /// その名前で書き出されているので、手元の既定のグループへ混ぜる。**作成・改名の重複の判定(`occupiedNames`)には足さない**
    /// (7 回目のコードレビュー: 足していた間、画面に無い「ライブラリ」という名前が「既にあります」と断られた)。
    var importMergeNames: Set<String> {
        usesDefaultName
            ? occupiedNames.union(Self.legacyDefaultNames).union([name.trimmingCharacters(in: .whitespacesAndNewlines)])
            : occupiedNames
    }
}

nonisolated extension LibraryRow: IdentifiedRow, UnownedRow {
    typealias Model = BookLibrary

    init(model: BookLibrary) {
        id = model.id
        name = model.name
        sortOrder = model.sortOrder
        createdAt = model.createdAt
        usesDefaultName = model.usesDefaultName
        coverAspectRatio = model.coverAspectRatio
        coverCropAnchor = model.coverCropAnchor
        coverFit = model.coverFit
        pinnedFirstCollectionID = model.pinnedFirstCollectionID
        pinnedLastCollectionID = model.pinnedLastCollectionID
        coverBackgroundColorRaw = model.coverBackgroundColorRaw
    }

    func makeModel() -> BookLibrary {
        BookLibrary(name: name, sortOrder: sortOrder, usesDefaultName: usesDefaultName)
    }

    func write(to model: BookLibrary, changedFrom old: LibraryRow?) {
        // 作り直し(取り消しの書き戻し)でも元の行と同じ id・日付になるよう、old が nil なら全部を書く。
        if old?.id != id { model.id = id }
        if old?.name != name { model.name = name }
        if old?.sortOrder != sortOrder { model.sortOrder = sortOrder }
        if old?.createdAt != createdAt { model.createdAt = createdAt }
        if old?.usesDefaultName != usesDefaultName { model.usesDefaultName = usesDefaultName }
        if old?.coverAspectRatio != coverAspectRatio { model.coverAspectRatio = coverAspectRatio }
        if old?.coverCropAnchor != coverCropAnchor { model.coverCropAnchor = coverCropAnchor }
        if old?.coverFit != coverFit { model.coverFit = coverFit }
        if old == nil || old?.pinnedFirstCollectionID != pinnedFirstCollectionID { model.pinnedFirstCollectionID = pinnedFirstCollectionID }
        if old == nil || old?.pinnedLastCollectionID != pinnedLastCollectionID { model.pinnedLastCollectionID = pinnedLastCollectionID }
        if old == nil || old?.coverBackgroundColorRaw != coverBackgroundColorRaw { model.coverBackgroundColorRaw = coverBackgroundColorRaw }
    }
}

/// コレクション(`BookCollection`)。親はグループ。
nonisolated struct CollectionRow: Hashable, Identifiable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    /// 親のグループの id(`BookCollection.library`)。
    var libraryID: UUID?
    var autoFolderPath: String?
    var autoFolderSyncs: Bool
    /// 移行の元の列(`BookCollection.autoFolderVolume`。起動の後に 1 回読んで同定の記録へ移し空にする ―― 2026-12-13)。
    var legacyAutoFolderVolume: String?

    /// 新しいコレクション(モデルの init と同じ既定: id は新しく、作成日・更新日は今)。
    init(name: String, libraryID: UUID?) {
        id = UUID()
        self.name = name
        let now = Date()
        createdAt = now
        updatedAt = now
        self.libraryID = libraryID
        autoFolderPath = nil
        autoFolderSyncs = false
        legacyAutoFolderVolume = nil
    }

    /// フォルダと同期しているか(自動登録フォルダがあり、同期が ON)。同期しているコレクションの中身はそのフォルダの直下の本と
    /// 一致し続けるので、**手での本の追加・削除は受けない** ―― 入口はこれを見て淡色にするか、理由を知らせて断る
    /// (`CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal`)。
    var isSynced: Bool { autoFolderSyncs && autoFolderPath?.isEmpty == false }

    /// 自動登録フォルダ(nil = 自動登録なし)。パスから作るだけ(向きを渡すのでファイルに問い合わせない)。
    var autoFolderURL: URL? {
        get { autoFolderPath.map { URL(filePath: $0, directoryHint: .isDirectory) } }
        set { autoFolderPath = newValue?.path }
    }
}

nonisolated extension CollectionRow: ChildRow, UnownedRow {
    typealias Model = BookCollection
    typealias Parent = LibraryRow

    var parentID: UUID? {
        get { libraryID }
        set { libraryID = newValue }
    }

    static var children: ReferenceWritableKeyPath<BookLibrary, [BookCollection]> { \.collections }

    init(model: BookCollection) {
        id = model.id
        name = model.name
        createdAt = model.createdAt
        updatedAt = model.updatedAt
        libraryID = model.library?.id
        autoFolderPath = model.autoFolderPath
        autoFolderSyncs = model.autoFolderSyncs
        legacyAutoFolderVolume = model.autoFolderVolume
    }

    func makeModel() -> BookCollection {
        BookCollection(name: name, library: nil)
    }

    func write(to model: BookCollection, changedFrom old: CollectionRow?) {
        if old?.id != id { model.id = id }
        if old?.name != name { model.name = name }
        if old?.createdAt != createdAt { model.createdAt = createdAt }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
        if old == nil || old?.autoFolderPath != autoFolderPath { model.autoFolderPath = autoFolderPath }
        if old?.autoFolderSyncs != autoFolderSyncs { model.autoFolderSyncs = autoFolderSyncs }
        if old == nil || old?.legacyAutoFolderVolume != legacyAutoFolderVolume { model.autoFolderVolume = legacyAutoFolderVolume }
    }
}

/// コレクションに登録した本(`CollectionItem`)。親はコレクション。1 冊がいくつものコレクションに入るので、本ごとに何行も持つ。
/// 識別子とブックマークの旧列は出さない(同定の記録の移行だけが直に読む ―― 段 6)。差分の書き込みは持たない列に触れない。
nonisolated struct CollectionItemRow: Hashable, Identifiable {
    var id: UUID
    var bookID: String
    var title: String
    var addedAt: Date
    var sortOrder: Int
    var coverState: CollectionCoverStatus
    var coverAspect: Double
    /// 親のコレクションの id(`CollectionItem.collection`)。
    var collectionID: UUID?

    /// 新しい本の行(モデルの init と同じ既定: id は新しく、追加日は今、表紙はまだ)。
    init(bookID: String, title: String, collectionID: UUID?, sortOrder: Int = 0) {
        id = UUID()
        self.bookID = bookID
        self.title = title
        addedAt = Date()
        self.sortOrder = sortOrder
        coverState = .pending
        coverAspect = 0
        self.collectionID = collectionID
    }
}

nonisolated extension CollectionItemRow: OwnedRow, ChildRow {
    static var owner: ItemRecords.Owner { .collection }

    typealias Model = CollectionItem
    typealias Parent = CollectionRow

    static var rowsPerBook: RowsPerBook<CollectionItemRow> { .many }

    /// ページの鍵を持たない。
    mutating func relocatePageKeys(_ relocate: (String) -> String?) {}

    /// 題が元のファイル名から作った題(フォルダは名前そのまま、ファイルは拡張子を除く ―― どちらの作り方でも)のときだけ、新しい本の
    /// 題にする(2026-12-15、DB の共通化の I9。以前はアプリの中の移動と開いたときの付け替えが CollectionStore の中でそれぞれ書き換えていた)。
    mutating func relocateTitle(fromBookID old: String, toBookID new: String, isDirectory: Bool) {
        guard [false, true].contains(where: { title == BookRelocationPlan.derivedTitle(forBookID: old, isDirectory: $0) })
        else { return }
        title = BookRelocationPlan.derivedTitle(forBookID: new, isDirectory: isDirectory)
    }

    var parentID: UUID? {
        get { collectionID }
        set { collectionID = newValue }
    }

    static var children: ReferenceWritableKeyPath<BookCollection, [CollectionItem]> { \.items }

    init(model: CollectionItem) {
        id = model.id
        bookID = model.bookID
        title = model.title
        addedAt = model.addedAt
        sortOrder = model.sortOrder
        coverState = model.coverState
        coverAspect = model.coverAspect
        collectionID = model.collection?.id
    }

    func makeModel() -> CollectionItem {
        CollectionItem(bookID: bookID, title: title, collection: nil, sortOrder: sortOrder)
    }

    func write(to model: CollectionItem, changedFrom old: CollectionItemRow?) {
        if old?.id != id { model.id = id }
        if old?.bookID != bookID { model.bookID = bookID }
        if old?.title != title { model.title = title }
        if old?.addedAt != addedAt { model.addedAt = addedAt }
        if old?.sortOrder != sortOrder { model.sortOrder = sortOrder }
        if old == nil || old?.coverState != coverState { model.coverState = coverState }
        if old == nil || old?.coverAspect != coverAspect { model.coverAspect = coverAspect }
    }
}
