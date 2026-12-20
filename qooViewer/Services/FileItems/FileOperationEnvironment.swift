import Foundation

/// FileItems が外の世界(ゴミ箱)に触る 2 つの口。本物は窓口の `FileSystem.trash`・`FileAccess.trashNow`(段 6)。
///
/// **テストは実ゴミ箱に触れない**(開発機の `~/.Trash` がテストの残骸で埋まる。CLAUDE.md の
/// 「テストは共有の状態に触れない」)。テストは `.pseudoTrash(at:)` で一時フォルダをゴミ箱の代わりにし、
/// ゴミ箱の有無の判定と「戻す」の経路だけを確かめる(計画 §2.6)。例外は使い捨てボリュームの中だけ: `DisposableVolumeTrashTests` が
/// `live` をボリュームの中に限って使い、そのボリュームの `.Trashes` へ送る(2026-12-18、利用者の判断)。差し替えの口はこの部品の側に残る(表 3 の trash)。
nonisolated struct FileOperationEnvironment: Sendable {
    /// その場所にゴミ箱があるか。FileSystem の上で呼ばれる。
    var hasTrash: @Sendable (URL, borrowing FileAccess) -> Bool
    /// ゴミ箱へ送る。元の URL → ゴミ箱の中の URL の対応表と、失敗(一部だけ送れた場合も)を返す。
    /// 完了ハンドラが来ないことがある API なので、呼び出し側が期限を付ける。
    var recycle: @Sendable ([URL]) async -> (mapping: [URL: URL], problem: ItemProblem?)
    /// 「置き換える」で退避した元の項目をゴミ箱へ送る(同期。FileSystem の上で呼ばれる)。
    /// 送った先を返す。送れなければ nil(呼び出し側は完全削除へ落とす)。
    var trashItemSynchronously: @Sendable (URL, borrowing FileAccess) -> URL?
    /// 「置き換える」の退避の記録(ReplaceBackupJournal)。テストは自分の一時フォルダの記録を使う。
    var replaceJournal: ReplaceBackupJournal = .shared

    /// 本物。`FileManager.trashItem` ではなく `NSWorkspace.recycle` を使うのは、Finder の「戻す」と
    /// 互換にするため(qooLibrary と同じ)。
    static let live = FileOperationEnvironment(
        hasTrash: { TrashAvailability.hasTrash(for: $0, access: $1) },
        recycle: { urls in await FileSystem.trash(urls) },
        trashItemSynchronously: { url, access in access.trashNow(url) }
    )

    /// テスト用: `trashFolder` をゴミ箱の代わりにする。`hasTrash` は `hasTrash` で決める。
    /// 退避の記録は、指定が無ければゴミ箱の代わりのフォルダの隣に置く(本物の記録にもほかのテストの記録にも触れない)。
    static func pseudoTrash(
        at trashFolder: URL,
        hasTrash: @escaping @Sendable (URL, borrowing FileAccess) -> Bool = { _, _ in true },
        replaceJournal: ReplaceBackupJournal? = nil
    ) -> FileOperationEnvironment {
        @Sendable func moveIntoTrash(_ url: URL, _ access: borrowing FileAccess) -> URL? {
            let name = FileNameValidation.nextAvailableName(for: url.lastPathComponent) { candidate in
                access.exists(trashFolder.appendingPathComponent(candidate), followingLinks: false)
            }
            let destination = trashFolder.appendingPathComponent(name)
            guard (try? access.move(url, to: destination)) != nil else { return nil }
            return destination
        }
        return FileOperationEnvironment(
            hasTrash: hasTrash,
            recycle: { urls in
                await FileSystem.run { access in
                    var mapping: [URL: URL] = [:]
                    for url in urls {
                        guard let trashed = moveIntoTrash(url, access) else {
                            return (mapping, ItemProblem(foundationError: CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])))
                        }
                        mapping[url] = trashed
                    }
                    return (mapping, nil)
                }
            },
            trashItemSynchronously: { url, access in moveIntoTrash(url, access) },
            replaceJournal: replaceJournal ?? ReplaceBackupJournal(
                document: DocumentRef(folder: DocumentFolder(testRoot: trashFolder.deletingLastPathComponent()),
                                      name: "replace-backups-\(UUID().uuidString).json")
            )
        )
    }
}
