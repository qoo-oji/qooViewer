import Foundation
import SwiftData

/// コレクションのカバー画像(登録時に1回だけ抽出したJPEG)の状態。
/// 生の`Int`としてCollectionItem.coverStatusに保存する(SwiftDataのモデルに列挙型をそのまま
/// 置くと、後から`case`を足したときの移行が面倒になるため。PageLayoutOverride.stateRawと
/// 同じ考え方)。
enum CollectionCoverStatus: Int, Sendable, CaseIterable {
    /// まだ抽出していない(CollectionCoverExtractorの待ち行列に入る)。
    case pending = 0
    /// 抽出済み。CollectionCoverStoreに`<itemID>.jpg`がある。
    case ready = 1
    /// 抽出を試みたが失敗した(壊れた本・実体が見つからない等)。灰色の枠と形式バッジで描く。
    case failed = 2
}

/// コレクションに入っている本1冊。
///
/// 本そのものへの参照は、本のパス(`bookID`)で引く同定の記録(`FileRecord`)のセキュリティスコープ付きブックマークで持つ
/// (2026-12-06 から。以前は行の `bookmarkData` に持っていた ―― 世代 9 で列を外した)。コレクションは「本を開いていない状態から
/// 後で開く」ためのものなので、パス文字列だけでは次回起動時にアクセス権が無い
/// (RecentFilesStore/FolderAccessStore/LastActiveBookStoreと同じ。履歴などはUserDefaultsに保存しているが、
/// コレクションは件数・並び順など扱うデータが多いため、SwiftDataのモデルとして持たせる)。
///
/// `@Attribute(.unique)`を付けない理由はBookmarkと同じ(詳細はBookmark.swiftのコメント)。同じコレクションの中での本の
/// 重複はCollectionStore.add(_:toCollectionID:)がパス/iノードの両方で弾く。
@Model
final class CollectionItem: CollectionItemFields {
    /// この行のid。**カバー画像のファイル名にもそのまま使う**
    /// (~/Library/Application Support/<bundleID>/CollectionCovers/<id>.jpg。
    /// CollectionCoverStore参照)。
    var id: UUID
    /// 登録した時点でのMangaBook.id(フォルダ/アーカイブファイルのパス)。
    var bookID: String
    // 世代 9 で手がかりの列 `bookmarkData`・`inodeNumber`・`volumeDeviceNumber`・`volumeUUID` を外した(2026-12-06) ―― 本の手がかりは
    // 同定の記録 `FileRecord` がパスごとに持つ。以前の版の値は `StoreHintMigration` が記録へ写してから消した。

    /// この本のファイル/フォルダ名(フォルダはそのまま、ファイルは拡張子を落とす。
    /// `CollectionStore.itemTitle(for:isDirectory:)`)。ツールチップ(`.help`)、
    /// 「本が見つかりません」のアラート、カバー下のキャプション(設定が「ファイル名」のとき)で使う。
    ///
    /// 登録時の名前で固定ではなく、**iノードで同一ファイルと確定したリネームには追従する**
    /// (`CollectionStore.reconcileBookIDIfMoved`。ユーザーが表示名を
    /// 付け替える操作は無いので、上書きして構わない)。
    var title: String
    var addedAt: Date
    /// コレクション内へ追加された順(小さいほど先)。表示順はCollectionStoreの並び替え設定に
    /// 従うため、現在は表示には使っていない(将来手動の並べ替えを足すときのために持っている)。
    var sortOrder: Int

    /// カバー画像の抽出状態(CollectionCoverStatusのrawValue)。
    var coverStatus: Int = 0
    /// 保存してあるカバー画像の縦横比(幅 ÷ 高さ)。0 = まだ抽出できていない。
    ///
    /// カバーは**切らずに**保存し、枠の比(ライブラリごと)へ合わせるのは表示のたびに行う
    /// (CoverImageResolver.cropped(_:to:anchor:)のコメント参照)。この値を行に持っておくのは、
    /// メタデータ編集で「残す位置」の指定が効くかどうかを、画像を復号せずに判定するため。
    var coverAspect: Double = 0

    /// 所属コレクション。
    var collection: BookCollection?

    /// 属するコレクションの id(段 5e-C ―― 行の関係 `collection` から読む。値の型 `CollectionItemValue` は欄として持つ ―― 約束 `CollectionItemFields`)。
    var collectionID: UUID? { collection?.id }

    init(bookID: String, title: String, collection: BookCollection?, sortOrder: Int = 0) {
        self.id = UUID()
        self.bookID = bookID
        self.title = title
        self.collection = collection
        self.sortOrder = sortOrder
        self.addedAt = Date()
        self.coverStatus = CollectionCoverStatus.pending.rawValue
        self.coverAspect = 0
    }


    /// 保存済みのrawValueを列挙型として読む(未知の値は`.pending`として扱い、抽出をやり直させる)。
    var coverState: CollectionCoverStatus {
        get { CollectionItemCoding.coverState(coverStatus) }
        set { coverStatus = newValue.rawValue }
    }
}

// Identifiableへの明示的な適合は付けていない(SwiftUI側では`ForEach(..., id: \.id)`のように明示的にidを指定して使う)。

/// コレクションの中の本の保存する欄(行 `CollectionItem` と値 `CollectionItemValue` が同じ約束に適合する ―― 2026-12-08、保存データの読み書きの
/// 共通化の段 5e-I。値の型は窓口が外へ渡す形で、行は窓口の中だけ)。隔離は既定(メイン)のまま(5c〜5e-C と同じ)。
protocol CollectionItemFields {
    var id: UUID { get }
    var bookID: String { get }
    var title: String { get }
    var addedAt: Date { get }
    var sortOrder: Int { get }
    var coverStatus: Int { get }
    var coverAspect: Double { get }
    /// 属するコレクションの id(行は関係 `collection` から読む)。
    var collectionID: UUID? { get }
    /// 表紙の状態(行は書けもする。読み方は `CollectionItemCoding`)。
    var coverState: CollectionCoverStatus { get }
}

/// 行と値が共有する読み方(段 5e-I)。
enum CollectionItemCoding {
    /// 保存済みのrawValueを列挙型として読む(未知の値は`.pending`として扱い、抽出をやり直させる)。
    nonisolated static func coverState(_ raw: Int) -> CollectionCoverStatus { CollectionCoverStatus(rawValue: raw) ?? .pending }
}

/// コレクションの中の本の値(窓口が外へ渡す形 ―― 段 5e-I)。保存する欄をすべて写す。**写し**なので、書いた後は窓口から取り直す(仕様 R14)。
/// 表紙の結果(状態・比)は、窓口が「id → 値」の索引と並べた一覧の控えのその 1 冊を差し替える(段 5e の決定 1 ―― 並べ直さない)。
struct CollectionItemValue: CollectionItemFields, Hashable, Identifiable, Sendable {
    let id: UUID
    let bookID: String
    let title: String
    let addedAt: Date
    let sortOrder: Int
    let coverStatus: Int
    let coverAspect: Double
    let collectionID: UUID?

    var coverState: CollectionCoverStatus { CollectionItemCoding.coverState(coverStatus) }
}

extension CollectionItem {
    /// 行の値(窓口が外へ渡す形 ―― 段 5e-I)。
    var value: CollectionItemValue {
        CollectionItemValue(
            id: id, bookID: bookID, title: title, addedAt: addedAt, sortOrder: sortOrder,
            coverStatus: coverStatus, coverAspect: coverAspect, collectionID: collectionID
        )
    }
}

