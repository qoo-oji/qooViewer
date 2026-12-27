import Foundation
import SwiftData

/// 本ではないフォルダ(棚・中間のフォルダ・空のフォルダ)の保存データを、起動時に消す(2026-09-22、利用者の指示)。
///
/// 棚(本が並んでいるだけのフォルダ)を開くと、今は中の先頭の本を開く(`ShelfFolderResolver`、2026-09-06 から)。それより前は
/// 棚をまるごと 1 冊として開いていたので、そのときの読書位置などがフォルダのパスで残っている。それを「このアプリが知っている本」
/// (`KnownBooks`)として、メタデータの編集ウインドウが並べ・登録し直し、削除しても戻ってきた。
///
/// - 対象は、書庫・PDF・EPUB の名前ではない `bookID` のうち、**その場所にあって中を読めて、本ではないと確かめられたフォルダ**
///   だけ(`BookExistenceProbe.isNonBookFolderAtRecordedPath`)。無い・読めない・繋がっていないボリュームのものは消さない
///   (本かどうか分からない)。繋がっていないボリュームとネットワークのボリュームのフォルダは調べもしない
///   (`ExternalMoveSweeper.isLocallyReachable`。ブックマークの解決が止まる・ディスクイメージを勝手にマウントしうる。2026-09-22 の監査)。
///   外付けのフォルダは、記録したボリュームの UUID が今のボリュームと一致するものだけ(UUID を記録していない記録は消さない)。
/// - 消すのは保存データ一式(`BookSavedDataEraser.deleteAllData`: コレクションの項目・ブックマーク・レイアウト・
///   メタデータ・読書位置)。本ではないので、どれも意味を持たない。
/// - ライブラリ機能が OFF でも走る(保存データを正しく保つ仕事。`AppStores.applyLibraryFeature` の型コメントの決まり)。
@MainActor
enum NonBookFolderSweeper {
    /// 本ではないと確かめたフォルダの数(ビューアで開いているものは、数に入るが消さない ―― BookSavedDataEraser)。
    @discardableResult
    static func sweep(
        collectionStore: CollectionStore, bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore, metadataStore: BookMetadataStore, folderAccess: FolderAccessStore,
        records: Records
    ) async -> Int {
        let known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, records: records))
        let bookIDs = candidates(in: known)
        let probes = BookExistenceProbe.make(bookIDs: bookIDs, records: metadataStore.records, folderAccess: folderAccess)
        guard !probes.isEmpty else { return 0 }
        // 外付けの本は、記録したボリュームの UUID と今そこにあるボリュームの UUID が同じときだけ消す(2026-09-22 の監査。
        // `/Volumes/<名前>` の名前は別のディスクでも同じになりうるので、同じ名前の別のディスクのフォルダを見て消しかねない)。
        // 記録したボリュームは項目ごとの記録(窓口 C)から 1 回の問い合わせで。
        var recordedVolumesByBookID: [String: Set<String>] = [:]
        let externalBookIDs = bookIDs.filter { PlaceKey.volumeRoot(of: $0) != nil }
        let anchors = metadataStore.records.anchorsNow(for: externalBookIDs)
        for bookID in externalBookIDs {
            recordedVolumesByBookID[bookID] = Set([anchors[bookID]?.fileNodeIdentifier?.volumeUUID].compactMap { $0 })
        }
        // ファイルに触る(ブックマークの解決は繋がっていないボリュームで秒単位止まる)ので、メインの外で。FileSystem の上で(CLAUDE.md の
        // FileSystem の約束。以前は Task.detached。2026-10-05 の効率の監査)。
        let recordedVolumes = recordedVolumesByBookID
        let volumes = ItemStatus.Volumes.current()
        // ネットワークのボリュームは見ない(フォルダごとに中を全部読むので、起動のたびの往復が多すぎる)。
        let local = probes.filter {
            let url = URL(fileURLWithPath: $0.bookID, isDirectory: false)
            return !volumes.mounts.isOnDisconnectedVolume(url) && !volumes.mounts.traits(of: url).mayStall
        }
        let isNonBook = await FileSystem.each(local, at: \.bookID, urgency: .soon) { probe, access in
            var seen: [String: String?] = [:]
            return ItemStatus.isOnRecordedVolume(
                probe.bookID, recordedVolumeUUIDs: recordedVolumes[probe.bookID] ?? [], mounts: volumes.mounts, seen: &seen, access: access)
                && probe.isNonBookFolderAtRecordedPath(volumes: volumes, access: access)
        }
        let targets = zip(local, isNonBook).filter { $1 == true }.map(\.0.bookID)
        guard !targets.isEmpty else { return 0 }
        BookSavedDataEraser(
            collectionStore: collectionStore, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, records: records
        ).deleteAllData(forBookIDs: targets.sorted())
        return targets.count
    }

    /// フォルダでありうる `bookID`(書庫・PDF・EPUB の名前のものは除く。数千冊のファイルの本に触らないため)。
    nonisolated static func candidates(in bookIDs: Set<String>) -> [String] {
        bookIDs.filter { !isArchiveFile($0) && !isPDFFile($0) && !isEpubFile($0) }.sorted()
    }
}
