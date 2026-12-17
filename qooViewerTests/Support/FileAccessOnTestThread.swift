import Foundation

@testable import qooViewer

// テストから、ファイルへ触る取っ手(`FileAccess`)を受け取る口を、取っ手なしの形で呼ぶための写し(ファイルシステムの窓口の段 3、
// 2026-12-17)。アプリでは取っ手は `FileSystem.run` の閉包の中でしか得られない(要求 Q41)が、テストは同期の確かめを
// テストの糸の上でそのまま行う(以前と同じ)。中身はどれも `FileSystem.onCurrentThread` で取っ手を作って本物を呼ぶだけで、答えは変えない。

nonisolated extension BookRowAnchors {
    static func probe(_ url: URL) -> BookRowAnchors {
        FileSystem.onCurrentThread { probe(url, access: $0) }
    }
}

nonisolated extension CollectionStore {
    nonisolated static func makePendingItem(for url: URL) -> PendingItem? {
        FileSystem.onCurrentThread { makePendingItem(for: url, access: $0) }
    }

    nonisolated static func existingURL(
        fromBookmark data: Data?, recordedPath: String?, volumeUUID: String? = nil,
        purpose: BookmarkPurpose = .background, volumes: ItemStatus.Volumes? = nil
    ) -> URL? {
        FileSystem.onCurrentThread {
            existingURL(fromBookmark: data, recordedPath: recordedPath, volumeUUID: volumeUUID, purpose: purpose,
                        volumes: volumes, access: $0)
        }
    }

    nonisolated static func syncFolderStatus(_ probe: SyncFolderProbe, volumes: ItemStatus.Volumes) -> SyncFolderStatus {
        FileSystem.onCurrentThread { syncFolderStatus(probe, volumes: volumes, access: $0) }
    }
}

nonisolated extension BookLocationResolver {
    static func resolve(
        _ probe: Probe, mountedVolumeUUIDs: Set<String>, mounts: VolumeTable = FileSystem.volumes()
    ) -> BookLocation {
        FileSystem.onCurrentThread { resolve(probe, mountedVolumeUUIDs: mountedVolumeUUIDs, mounts: mounts, access: $0) }
    }
}

nonisolated extension BookURLResolver {
    static func resolvedURL(
        _ candidates: Candidates, purpose: BookmarkPurpose = .background, volumes: ItemStatus.Volumes = .current()
    ) -> URL? {
        FileSystem.onCurrentThread { resolvedURL(candidates, purpose: purpose, volumes: volumes, access: $0) }
    }
}

nonisolated extension BookExistenceProbe {
    func evaluate(volumes: ItemStatus.Volumes = .current()) -> Result {
        FileSystem.onCurrentThread { evaluate(volumes: volumes, access: $0) }
    }

    func evaluateAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> Result {
        FileSystem.onCurrentThread { evaluateAtRecordedPath(volumes: volumes, access: $0) }
    }

    func locateAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> (result: Result, movedTo: String?) {
        FileSystem.onCurrentThread { locateAtRecordedPath(volumes: volumes, access: $0) }
    }

    func isNonBookFolderAtRecordedPath(volumes: ItemStatus.Volumes = .current()) -> Bool {
        FileSystem.onCurrentThread { isNonBookFolderAtRecordedPath(volumes: volumes, access: $0) }
    }
}

nonisolated extension AutoRenameService {
    nonisolated static func anchors(for path: String) -> BookRowAnchors {
        FileSystem.onCurrentThread { anchors(for: path, access: $0) }
    }
}

nonisolated extension BookExportViewModel {
    nonisolated static func totalSourceSize(of materials: [(direct: URL?, material: StoredBookLocator.Material)]) -> Int64 {
        FileSystem.onCurrentThread { totalSourceSize(of: materials, access: $0) }
    }
}

nonisolated extension BookRowAnchors {
    static func probeRequiringBookmark(_ url: URL) throws -> BookRowAnchors {
        try FileSystem.onCurrentThread { try probeRequiringBookmark(url, access: $0) }
    }
}

nonisolated extension ItemStatus {
    static func judge(
        _ material: Material, volumes: Volumes, purpose: BookmarkPurpose = .background, files: FileProbe = .live
    ) -> ItemStatus {
        FileSystem.onCurrentThread { judge(material, volumes: volumes, purpose: purpose, files: files, access: $0) }
    }

    static func judgeFolder(
        atPath path: String, recordedVolume: String?, hasAccess: Bool, bookmark: Data?, followsLink: Bool,
        volumes: Volumes, files: FileProbe = .live
    ) -> ItemStatus {
        FileSystem.onCurrentThread {
            judgeFolder(atPath: path, recordedVolume: recordedVolume, hasAccess: hasAccess, bookmark: bookmark,
                        followsLink: followsLink, volumes: volumes, files: files, access: $0)
        }
    }
}

nonisolated extension LastActiveBookStore {
    static func resolve(bookmarkData data: Data) -> URL? {
        FileSystem.onCurrentThread { resolve(bookmarkData: data, access: $0) }
    }
}
