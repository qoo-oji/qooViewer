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
///   外付けのフォルダは、同定の記録が覚えているボリュームの UUID が今のボリュームと一致するものだけ(UUID を覚えていない記録は
///   消さない)。
/// - 消すのは保存データ一式(`BookSavedDataEraser.deleteAllData`: コレクションの項目・ブックマーク・レイアウト・
///   メタデータ・読書位置)。本ではないので、どれも意味を持たない。
/// - ライブラリ機能が OFF でも走る(保存データを正しく保つ仕事。`AppStores.applyLibraryFeature` の型コメントの決まり)。
@MainActor
enum NonBookFolderSweeper {
    /// 消した本の数。
    @discardableResult
    static func sweep(
        collectionStore: CollectionStore, bookmarkStore: BookmarkStore,
        layoutStore: LayoutStore, metadataStore: BookMetadataStore, readingStates: ReadingStateStore
    ) async -> Int {
        let known = KnownBooks.collect(from: KnownBooks.Sources(
            metadataStore: metadataStore, bookmarkStore: bookmarkStore, layoutStore: layoutStore,
            collectionStore: collectionStore, readingStates: readingStates))
        let bookIDs = candidates(in: known)
        let records = metadataStore.fileRecords
        let probes = bookIDs.map { BookExistenceProbe.make(bookID: $0, records: records) }
        guard !probes.isEmpty else { return 0 }
        // 外付けの本は、記録したボリュームの UUID と今そこにあるボリュームの UUID が同じときだけ消す(2026-09-22 の監査。
        // `/Volumes/<名前>` の名前は別のディスクでも同じになりうるので、同じ名前の別のディスクのフォルダを見て消しかねない)。
        var recordedVolumesByBookID: [String: Set<String>] = [:]
        for bookID in bookIDs where MountTable.volumeRoot(of: bookID) != nil {
            // 同定の記録が覚えているボリューム: 番号の UUID と、ブックマークが覚えている UUID(段 9a。以前は 4 つの表の行の識別子も
            // 控えとして足していた ―― 世代 9 で列を外し、以前の版の値は StoreHintMigration が記録へ写した)。
            var volumes: Set<String> = []
            if let recorded = records?.node(forPath: bookID)?.volumeUUID { volumes.insert(recorded) }
            if let bookmark = records?.probe(forPath: bookID)?.bookmark,
               let uuid = FileIdentityChecks.volumeUUID(inBookmark: bookmark) { volumes.insert(uuid) }
            recordedVolumesByBookID[bookID] = volumes
        }
        // ファイルに触る(ブックマークの解決は繋がっていないボリュームで秒単位止まる)ので、メインの外で。FileIO の上で(CLAUDE.md の
        // FileIO の約束。以前は Task.detached。2026-10-05 の効率の監査)。
        let recordedVolumes = recordedVolumesByBookID
        let targets = await FileIO.perform(qos: .utility) {
            let context = FileJudgement.Context.current()
            let mounts = context.mounts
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
                return probe.isNonBookFolderAtRecordedPath(context: context)
            }.map(\.bookID)
        }
        guard !targets.isEmpty else { return 0 }
        BookSavedDataEraser(
            collectionStore: collectionStore, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, readingStates: readingStates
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
