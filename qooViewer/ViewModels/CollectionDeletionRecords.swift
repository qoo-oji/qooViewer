import Foundation

/// コレクション・本の削除を取り消すための控えの型。控えを取る・戻すのは `CollectionStore`(「取り消せる削除」)。
extension CollectionStore {
    /// コレクション(とライブラリ)の削除の控え。
    struct CollectionDeletionRecord {
        /// ライブラリごと消したときだけ入る。
        let library: LibrarySnapshot?
        var collections: [CollectionSnapshot]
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
        /// どちらの指定か(常に先頭 / 常に末尾)。
        let slot: WritableKeyPath<LibraryRow, UUID?>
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
        /// 消した時点の行。同期フォルダのボリュームはフォルダの記録にあり、ここには写さない(記録はコレクションを消しても起動時の片付けまで残る)。
        var row: CollectionRow
        /// 戻せなかったときの一覧に出す、消した時点のコレクショングループの名前(DataUndoShortfall.place)。
        let libraryName: String
        var items: [ItemSnapshot]

        init(_ collection: CollectionRow, libraryName: String, items: [CollectionItemRow]) {
            self.row = collection
            self.libraryName = libraryName
            self.items = items.map { ItemSnapshot($0, collectionName: collection.name) }
        }

        var id: UUID { row.id }
        var name: String { row.name }
        var libraryID: UUID? { row.libraryID }
    }

    struct ItemSnapshot {
        /// 外した時点の行。
        fileprivate(set) var row: CollectionItemRow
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

    /// コレクションからの削除の控え。
    struct ItemRemovalRecord {
        var items: [ItemSnapshot]
        /// 削除で書き換えた `BookCollection.updatedAt` の元の値(「更新日」の並びを戻すため)。
        let previousUpdatedAt: [UUID: Date]
        /// 外す前の「どうなっているか」(`restoreLocations`。2026-10-04 の監査 H-8)。
        var locations: [UUID: BookLocation] = [:]
        /// 同期しているコレクションの本も戻す・外し直すか(同期の「コレクションから外す」 ―― 利用者が尋ねられて外した本。ふだんの
        /// 「コレクションから削除」は同期しているコレクションに効かないので、取り消しも同期しているコレクションへは戻さない)。
        var includesSynced = false

        var itemIDs: [UUID] { items.map(\.id) }
    }
}

extension [CollectionStore.ItemSnapshot] {
    /// 動いた本を新しい場所へ。
    @MainActor
    mutating func follow(_ notice: BookRelocationNotice, in records: ItemRecords) {
        for (index, row) in notice.following(map(\.row), in: records).enumerated() { self[index].row = row }
    }
}
