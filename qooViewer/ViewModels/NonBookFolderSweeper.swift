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
///   (`isLocallyReachable`。ブックマークの解決が止まる・ディスクイメージを勝手にマウントしうる。2026-09-22 の監査)。
///   外付けのフォルダは、記録したボリュームの UUID が今のボリュームと一致するものだけ(UUID を記録していない記録は消さない)。
/// - 消すのは保存データ一式(`BookSavedDataEraser.deleteAllData`: コレクションの項目・ブックマーク・レイアウト・
///   メタデータ・読書位置)。本ではないので、どれも意味を持たない。
/// - ライブラリ機能が OFF でも走る(保存データを正しく保つ仕事。`AppStores.applyLibraryFeature` の型コメントの決まり)。
@MainActor
enum NonBookFolderSweeper {
    /// 消した本の数。
    @discardableResult
    static func sweep(
        collectionStore: CollectionStore, bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore, metadataStore: BookMetadataStore, folderAccess: FolderAccessStore,
        modelContext: ModelContext
    ) async -> Int {
        let known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, modelContext: modelContext))
        let bookIDs = candidates(in: known)
        let probes = bookIDs.map { bookID in
            BookExistenceProbe.make(
                bookID: bookID, metadataStore: metadataStore, layoutStore: layoutStore, bookmarkStore: bookmarkStore,
                collectionStore: collectionStore, folderAccess: folderAccess)
        }
        guard !probes.isEmpty else { return 0 }
        // 外付けの本は、記録したボリュームの UUID と今そこにあるボリュームの UUID が同じときだけ消す(2026-09-22 の監査。
        // `/Volumes/<名前>` の名前は別のディスクでも同じになりうるので、同じ名前の別のディスクのフォルダを見て消しかねない)。
        var recordedVolumesByBookID: [String: Set<String>] = [:]
        for bookID in bookIDs where MountTable.volumeRoot(of: bookID) != nil {
            // 同定の記録の番号のボリューム(段 8b から行は識別子を持たない)。以前の行の値も控えとして足す。
            let identifiers = [metadataStore.metadata(forBookID: bookID)?.fileNodeIdentifier,
                               layoutStore.bookLayoutSettings(forBookID: bookID)?.fileNodeIdentifier]
                + collectionStore.items(forBookID: bookID).map(\.fileNodeIdentifier)
            var volumes = Set(identifiers.compactMap { $0?.volumeUUID })
            if let recorded = metadataStore.fileRecords?.node(forPath: bookID)?.volumeUUID { volumes.insert(recorded) }
            recordedVolumesByBookID[bookID] = volumes
        }
        // ファイルに触る(ブックマークの解決は繋がっていないボリュームで秒単位止まる)ので、メインの外で。FileIO の上で(CLAUDE.md の
        // FileIO の約束。以前は Task.detached。2026-10-05 の効率の監査)。
        let recordedVolumes = recordedVolumesByBookID
        let targets = await FileIO.perform(qos: .utility) {
            let mounts = MountTable.current()
            var currentVolumes: [String: String?] = [:]
            return probes.filter { probe in
                guard isLocallyReachable(probe.bookID, mounts: mounts) else { return false }
                if let root = MountTable.volumeRoot(of: probe.bookID) {
                    if currentVolumes[root] == nil {
                        currentVolumes[root] = .some(mounts.volumeIdentifier(URL(fileURLWithPath: root, isDirectory: true)))
                    }
                    guard let current = currentVolumes[root] ?? nil,
                          recordedVolumes[probe.bookID]?.contains(current) == true else { return false }
                }
                return probe.isNonBookFolderAtRecordedPath()
            }.map(\.bookID)
        }
        guard !targets.isEmpty else { return 0 }
        BookSavedDataEraser(
            collectionStore: collectionStore, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, modelContext: modelContext
        ).deleteAllData(forBookIDs: targets.sorted())
        return targets.count
    }

    /// フォルダでありうる `bookID`(書庫・PDF・EPUB・StackNest の参照ファイルの名前のものは除く。数千冊のファイルの本に
    /// 触らないため)。
    nonisolated static func candidates(in bookIDs: Set<String>) -> [String] {
        bookIDs.filter { !isArchiveFile($0) && !isPDFFile($0) && !isEpubFile($0) && !isStackNestReferenceFile($0) }.sorted()
    }

    /// いま繋がっていて、ネットワーク越しでないボリュームの上の本か。マウントの表(`MountTable`)だけで決め、パスには触らない
    /// (`URL.standardizedFileURL` もパスの実在を見るので使わない)。(起動時の見回り ExternalMoveSweeper から移した。2026-12-06、
    /// 段 3d で見回りは同定の記録の判定に置き換わった)
    nonisolated static func isLocallyReachable(_ path: String, mounts: MountTable) -> Bool {
        // 向きを渡す(`URL(fileURLWithPath:)` は向きを知らないと、ディレクトリかを確かめにパスへ stat する)。答えはパスだけで決まる。
        let url = URL(fileURLWithPath: path, isDirectory: false)
        return !mounts.isOnAnUnmountedVolume(url) && !mounts.isRemote(url)
    }
}
