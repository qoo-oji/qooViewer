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
/// 本そのものへの参照はセキュリティスコープ付き
/// ブックマーク(bookmarkData)として保持する ―― コレクションは「本を開いていない状態から
/// 後で開く」ためのものなので、パス文字列だけでは次回起動時にアクセス権が無い
/// (RecentFilesStore/FolderAccessStore/LastActiveBookStoreと同じ。履歴などはUserDefaultsに保存しているが、
/// コレクションは件数・並び順など扱うデータが多いため、SwiftDataのモデルとして持たせる)。
///
/// `@Attribute(.unique)`を付けない理由はBookmarkと同じ(詳細はBookmark.swiftのコメント)。同じコレクションの中での本の
/// 重複はCollectionStore.add(_:to:)がパス/iノードの両方で弾く。
@Model
nonisolated final class CollectionItem {
    /// この行のid。**カバー画像のファイル名にもそのまま使う**
    /// (~/Library/Application Support/<bundleID>/CollectionCovers/<id>.jpg。
    /// CollectionCoverStore参照)。
    var id: UUID
    /// 登録した時点でのMangaBook.id(フォルダ/アーカイブファイルのパス)。
    var bookID: String
    /// セキュリティスコープ付きブックマーク。開くときはこれを解決してURLを得る。
    /// **2026-12-13 から読み書きしない**(居場所の手がかりは項目ごとに 1 つの記録 `ItemRecords` へ移した。ここは記録の表が空の
    /// ときの移行の元 ―― `ItemRecords.migrateIfNeeded` が窓口の `Records.legacyAnchors(of:)` を通して ―― としてだけ読む。スキーマを変えないために列は残す)。
    var bookmarkData: Data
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

    /// 登録時点のファイルノード識別子。同一ボリューム内での移動・リネームに追従するために
    /// 使う(CollectionStore.reconcileBookIDIfMoved参照)。
    var inodeNumber: Int64?
    var volumeDeviceNumber: Int64?
    /// ボリュームのUUID。**デバイス番号だけではボリュームを同定できない**(マウント順で変わる)
    /// ことが実測で分かったため後から追加した。詳細はFileNodeIdentifierの型コメント参照。
    ///
    /// **後追加なのでOptional**(SwiftDataの軽量マイグレーション)。既存の行はnilで入り、
    /// (2026-12-13 から: 手がかりは項目ごとの記録 `ItemRecord` が持つ。)
    var volumeUUID: String?

    init(
        bookID: String,
        title: String,
        collection: BookCollection?,
        sortOrder: Int = 0
    ) {
        self.id = UUID()
        self.bookID = bookID
        // 列は必須なので空で埋める(上の列のコメント)。
        self.bookmarkData = Data()
        self.title = title
        self.collection = collection
        self.sortOrder = sortOrder
        self.addedAt = Date()
        self.coverStatus = CollectionCoverStatus.pending.rawValue
        self.coverAspect = 0
    }

    /// 移行の元だけ(`legacyAnchor` → `Records.legacyAnchors(of:)`)。inodeNumber/volumeDeviceNumberが両方揃っている場合のみ識別子として返す。
    var legacyFileNodeIdentifier: FileNodeIdentifier? {
        guard let inodeNumber, let volumeDeviceNumber else { return nil }
        return FileNodeIdentifier(
            inodeNumber: inodeNumber, volumeDeviceNumber: volumeDeviceNumber, volumeUUID: volumeUUID
        )
    }

    /// 保存済みのrawValueを列挙型として読む(未知の値は`.pending`として扱い、抽出をやり直させる)。
    var coverState: CollectionCoverStatus {
        get { CollectionCoverStatus(rawValue: coverStatus) ?? .pending }
        set { coverStatus = newValue.rawValue }
    }
}

// Identifiableへの明示的な適合は付けていない(SwiftUI側では`ForEach(..., id: \.id)`のように明示的にidを指定して使う)。

extension CollectionItem: HoldsLegacyAnchors {
    /// 旧列の値(移行の元だけ ―― `Records.legacyAnchors(of:)`)。
    var legacyAnchor: LegacyAnchor {
        LegacyAnchor(bookID: bookID, bookmarkData: bookmarkData, identifier: legacyFileNodeIdentifier, date: addedAt)
    }
}
