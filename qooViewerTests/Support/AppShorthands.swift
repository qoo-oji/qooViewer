import Foundation
import SwiftUI
@testable import qooViewer

// テストだけが使う短い書き方。アプリの側には呼ぶ所が無いので、アプリには置かない(中身はアプリの入口を呼ぶだけ)。

extension FileNameValidation {
    nonisolated static func isAcceptable(_ raw: String) -> Bool { (try? validated(raw)) != nil }
}

extension SmartShelfRule {
    nonisolated func matches(_ book: SmartBook, now: Date) -> Bool { matcher(now: now)(book) }
}

extension AutoRenameTarget {
    /// `folder` の直下の項目がこの対象に含まれるか(対象そのもの、または「サブフォルダを含める」ときの配下のフォルダ)。
    nonisolated func covers(folder: String) -> Bool {
        let folder = PlaceKey.spelling(of: folder)
        return folder == path || (includesSubfolders && PlaceKey.path(folder, isAtOrUnder: path))
    }
}

extension StagedFileSource {
    /// 残りを裏で取り寄せ始める(取りやめない頼み)。
    nonisolated func startBackgroundFill() { beginBackgroundFill() }
}

extension FileSystem {
    nonisolated static func volume(of url: URL) -> VolumeInfo? { volumes().volume(containing: url) }
}

extension ItemFacts {
    nonisolated static func read(path: String, followsLink: Bool, access: borrowing FileAccess) -> ItemFacts? {
        read(URL(filePath: path), followsLink: followsLink, access: access)
    }
}

extension EpubStructureResolver {
    nonisolated static func resolveMetadata(reader: ArchiveReading) -> SourceBookMetadata {
        resolveMetadataIfReadable(reader: reader) ?? SourceBookMetadata()
    }

    nonisolated static func resolveTableOfContents(reader: ArchiveReading, structure: EpubStructure) -> [TableOfContentsEntry] {
        resolveTableOfContentsIfReadable(reader: reader, structure: structure) ?? []
    }
}

extension PDFStructureResolver {
    nonisolated static func resolveMetadata(url: URL) -> SourceBookMetadata { resolveMetadataIfReadable(url: url) ?? SourceBookMetadata() }
    nonisolated static func resolveOutline(url: URL) -> [TableOfContentsEntry] { resolveOutlineIfReadable(url: url) ?? [] }
}

extension BookLocationResolver {
    nonisolated static func resolve(
        _ probe: Probe, mountedVolumeUUIDs: Set<String>, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
    ) -> BookLocation {
        location(for: status(of: probe, volumes: .init(mounts: mounts, mountedVolumeUUIDs: mountedVolumeUUIDs), access: access))
    }
}

extension ImageExporter {
    nonisolated static func defaultMergedFileName(leadingPage: PageRef, trailingPage: PageRef) -> String {
        defaultMergedFileName(
            leadingPage: leadingPage, trailingPage: trailingPage,
            fileExtension: mergedFileExtension(leadingPage: leadingPage, trailingPage: trailingPage))
    }
}

extension ViewerViewModel {
    @discardableResult
    func addBookmark() -> Bool { addBookmark(atIndex: currentIndex) }
}

extension AppPreferences {
    func setBookExportDestinationMode(_ mode: BookExportDestinationMode, for format: BookExportFormat) {
        bookExportDestinationModeBinding(for: format).wrappedValue = mode
    }
}

extension FileBrowserState {
    /// 起動時のフォルダ(コンピュータは nil)。
    func startupFolder() -> URL? { startupLocation().folder }
}

extension BookmarkStore {
    func rename(_ bookmark: BookmarkRow, to newName: String, recording: Recording) {
        rename(bookmarkID: bookmark.id, to: newName, recording: recording)
    }

    func delete(_ bookmark: BookmarkRow) { _ = deleteRecording([bookmark]) }
}

extension CollectionStore {
    func delete(_ collection: CollectionRow) { delete([collection]) }

    @discardableResult
    func move(_ collection: CollectionRow, to library: LibraryRow) -> Bool { move([collection], to: library) }

    func remove(_ item: CollectionItemRow) { remove([item]) }
    func removeItems(forBookID bookID: String) { removeItems(forBookIDs: [bookID]) }
}

extension FolderAccessStore {
    func remove(_ entry: Entry) {
        for grant in grants where grant.entry?.id == entry.id { remove(grant) }
    }
}

extension LayoutStore {
    func shelfCoverPageKey(forBookID bookID: String) -> String? { bookLayoutSettings(forBookID: bookID)?.shelfCoverPageKey }

    func pageOverride(forBookID bookID: String, pageKey: String) -> PageLayoutRow? {
        pageOverrides(forBookID: bookID).first { $0.pageKey == pageKey }
    }
}

extension SecretFolderStore {
    nonisolated static func contains(path: String, in folders: [String]) -> Bool { Matcher(folders).contains(path: path) }
}

extension SmartLibraryStore {
    func isPinned(_ value: SmartFacetValue, in field: SmartFacetField) -> Bool { pins[field]?.contains(value) ?? false }
}

extension WelcomeLibraryState {
    func toggleCollectionSelection(_ id: UUID) { collectionSelection.click(id, .toggle, order: []) }
    func toggleItemSelection(_ id: UUID) { itemSelection.click(id, .toggle, order: []) }
}

extension MemoryUsageItem {
    /// `PageLoader.memoryUsageItems()` と同じ 5 項目を、鍵の一覧まで写した統計から組む。
    nonisolated static func items(from statistics: PageCacheStatistics) -> [MemoryUsageItem] {
        [
            MemoryUsageItem(kind: .pageImages, usedBytes: statistics.pageImages.totalBytes,
                            limitBytes: statistics.pageImageLimitBytes, count: statistics.pageImages.count),
            MemoryUsageItem(kind: .thumbnails, usedBytes: statistics.thumbnails.totalBytes,
                            limitBytes: statistics.thumbnailLimitBytes, count: statistics.thumbnails.count),
            MemoryUsageItem(kind: .gridThumbnails, usedBytes: statistics.gridThumbnails.totalBytes,
                            limitBytes: statistics.gridThumbnailLimitBytes, count: statistics.gridThumbnails.count),
        ] + items(nestedArchives: statistics.nestedArchives)
    }
}

extension MetadataWorkspace {
    /// 直した欄を持つ、ロックしていない本。
    var unlockedEditedIDs: Set<String> { Set(books.lazy.filter(\.hasUnlockedEdits).map(\.id)) }
}
