import Foundation

@testable import qooViewer

nonisolated extension FileOperationEnvironment {
    /// `trashFolder` をゴミ箱の代わりにする。`hasTrash` は `hasTrash` で決める。
    static func pseudoTrash(
        at trashFolder: URL,
        hasTrash: @escaping @Sendable (URL, borrowing FileAccess) -> Bool = { _, _ in true }
    ) -> FileOperationEnvironment {
        @Sendable func moveIntoTrash(_ url: URL, _ access: borrowing FileAccess) throws -> URL {
            let name = FileNameValidation.nextAvailableName(for: url.lastPathComponent) { candidate in
                access.exists(trashFolder.appendingPathComponent(candidate), followingLinks: false)
            }
            let destination = trashFolder.appendingPathComponent(name)
            // 別のボリュームの項目も送れるように(窓口の `move` は rename)。
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        return FileOperationEnvironment(
            hasTrash: hasTrash,
            recycle: { urls in
                await FileSystem.run { access in
                    var mapping: [URL: URL] = [:]
                    for url in urls {
                        guard let trashed = try? moveIntoTrash(url, access) else {
                            return (mapping, ItemProblem(foundationError: CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])))
                        }
                        mapping[url] = trashed
                    }
                    return (mapping, nil)
                }
            },
            trashItemSynchronously: { url, access in try moveIntoTrash(url, access) }
        )
    }
}
