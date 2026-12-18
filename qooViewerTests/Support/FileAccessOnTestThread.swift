import AppKit
import CoreGraphics
import Foundation

@testable import qooViewer

// テストから、ファイルへ触る取っ手(`FileAccess`)を受け取る口を、取っ手なしの形で呼ぶための写し(ファイルシステムの窓口の段 3、
// 2026-12-17)。アプリでは取っ手は `FileSystem.run` の閉包の中でしか得られない(要求 Q41)が、テストは同期の確かめを
// テストの糸の上でそのまま行う(以前と同じ)。中身はどれも `FileSystem.onCurrentThread` で取っ手を作って本物を呼ぶだけで、答えは変えない。

nonisolated extension BookDiskCaches {
    init(folder: DocumentFolder) {
        self = FileSystem.onCurrentThread { BookDiskCaches(folder: folder, access: $0) }
    }
}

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
        _ material: Material, volumes: Volumes, purpose: BookmarkPurpose = .background, files: FileProbe? = nil
    ) -> ItemStatus {
        FileSystem.onCurrentThread { judge(material, volumes: volumes, purpose: purpose, files: files, access: $0) }
    }

    static func judgeFolder(
        atPath path: String, recordedVolume: String?, hasAccess: Bool, bookmark: Data?, followsLink: Bool,
        volumes: Volumes, files: FileProbe? = nil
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

nonisolated extension BookThumbnailer {
    static func thumbnail(of url: URL, kind: Kind, maxPixelSize: CGFloat) -> CGImage? {
        FileSystem.onCurrentThread { thumbnail(of: url, kind: kind, maxPixelSize: maxPixelSize, access: $0) }
    }
}

// 段 4(読む側)で取っ手を受け取るようになった口。

nonisolated extension ItemFacts {
    static func resolvingLinks(
        _ path: URL, maxHops: Int = maxLinkHops, mayRead: (URL) -> Bool = { _ in true }
    ) -> (outcome: LinkOutcome, reached: URL) {
        FileSystem.onCurrentThread { resolvingLinks(path, maxHops: maxHops, access: $0, mayRead: mayRead) }
    }

    static func resolvingParentLinks(_ url: URL) -> URL {
        FileSystem.onCurrentThread { resolvingParentLinks(url, access: $0) }
    }

    static func symbolicLinkTarget(_ destination: String, linkAt link: URL) -> URL {
        FileSystem.onCurrentThread { symbolicLinkTarget(destination, linkAt: link, access: $0) }
    }

    static func realPath(_ url: URL, mounts: VolumeTable) -> URL {
        FileSystem.onCurrentThread { realPath(url, mounts: mounts, access: $0) }
    }
}

nonisolated extension FileBrowserLinkResolver {
    static func symbolicLinkTarget(_ destination: String, linkAt link: URL) -> URL {
        FileSystem.onCurrentThread { symbolicLinkTarget(destination, linkAt: link, access: $0) }
    }

    static func backgroundTarget(
        of url: URL, currentFolder: URL?, mountTable: VolumeTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> URL? {
        FileSystem.onCurrentThread {
            backgroundTarget(
                of: url, currentFolder: currentFolder, mountTable: mountTable,
                protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes, access: $0
            )
        }
    }

    static func backgroundOutcome(
        of url: URL, currentFolder: URL?, mountTable: VolumeTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> Outcome {
        FileSystem.onCurrentThread {
            backgroundOutcome(
                of: url, currentFolder: currentFolder, mountTable: mountTable,
                protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes, access: $0
            )
        }
    }

    static func openingTargetInfo(of url: URL) -> Target? {
        FileSystem.onCurrentThread { openingTargetInfo(of: url, access: $0) }
    }
}

nonisolated extension FileBrowserTreeWatchPlan {
    static func resolvedWithoutTouchingRemoteVolumes(_ path: String, mountTable: VolumeTable) -> String? {
        FileSystem.onCurrentThread { resolvedWithoutTouchingRemoteVolumes(path, mountTable: mountTable, access: $0) }
    }
}

nonisolated extension FileBrowserTreeWatchPlan.RootSpellings {
    static func make(rowPath: String, mountTable: VolumeTable = FileSystem.volumes()) -> Self {
        FileSystem.onCurrentThread { make(rowPath: rowPath, mountTable: mountTable, access: $0) }
    }
}

nonisolated extension FileBrowserQuickLook {
    static func previewItems(
        for entries: [FileBrowserEntry], currentFolder: URL?, mountTable: VolumeTable,
        protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes,
        categoryPrefixes: Set<String> = DirectoryProbe.categoryProtectedPrefixes
    ) -> [(url: URL, title: String)] {
        FileSystem.onCurrentThread {
            previewItems(
                for: entries, currentFolder: currentFolder, mountTable: mountTable,
                protectedPrefixes: protectedPrefixes, categoryPrefixes: categoryPrefixes, access: $0
            )
        }
    }
}

nonisolated extension FinderTagStore {
    static func read(at url: URL, localization: String = FinderTagColor.finderLocalization()) -> Reading {
        FileSystem.onCurrentThread { read(at: url, localization: localization, access: $0) }
    }

    static func leadsToNetworkVolume(_ url: URL, mounts: VolumeTable = FileSystem.volumes()) -> Bool {
        FileSystem.onCurrentThread { leadsToNetworkVolume(url, mounts: mounts, access: $0) }
    }

    static func location(of url: URL, mounts: VolumeTable = FileSystem.volumes()) -> Location {
        FileSystem.onCurrentThread { location(of: url, mounts: mounts, access: $0) }
    }

    @discardableResult
    static func apply(
        _ edit: FinderTagEdit, at url: URL, localization: String = FinderTagColor.finderLocalization()
    ) throws -> [FinderTag] {
        try FileSystem.onCurrentThread { try apply(edit, at: url, localization: localization, access: $0) }
    }
}

nonisolated extension SmartLibraryScanner {
    static func scan(roots: [String], protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes) -> Result {
        FileSystem.onCurrentThread { scan(roots: roots, protectedPrefixes: protectedPrefixes, access: $0) }
    }

    static func readTags(of books: inout [ScannedBook], read: (URL, String) -> FinderTagStore.Reading) {
        FileSystem.onCurrentThread { readTags(of: &books, access: $0) { url, localization, _ in read(url, localization) } }
    }
}

nonisolated extension AutoRenameScanner {
    static func examine(
        folder: String, recursive: Bool, plan: AutoRenamePlan, inUsePaths: [String] = [], takesSnapshots: Bool,
        isRegistered: @escaping (String) -> Bool = BulkRename.isRegisteredExtension,
        isProtected: (String) -> Bool = FileItems.isProtectedLocation(path:)
    ) -> Result {
        FileSystem.onCurrentThread {
            examine(
                folder: folder, recursive: recursive, plan: plan, inUsePaths: inUsePaths, takesSnapshots: takesSnapshots,
                isRegistered: isRegistered, isProtected: isProtected, access: $0
            )
        }
    }
}

nonisolated extension AutoRenameFileSystem {
    static func snapshot(of url: URL, isDirectory: Bool) -> AutoRename.ItemSnapshot? {
        FileSystem.onCurrentThread { snapshot(of: url, isDirectory: isDirectory, access: $0) }
    }
}

nonisolated extension ZipCompressor {
    /// 固めて置くまで(窓口の `FileItems.compressPlacing` ―― 作業フォルダに固め、確かめ、置く)。
    static func compress(
        _ sources: [Source], into folder: URL, baseName: String, fileExtension: String, tracker: ProgressTracker
    ) throws -> URL? {
        try FileSystem.onCurrentThread {
            try FileItems.compressPlacing(sources, into: folder, baseName: baseName, fileExtension: fileExtension, tracker: tracker, access: $0)
        }
    }
}

nonisolated extension FileItems {
    // 段 6(2026-12-18): 利用者の項目の部品へ移した問い合わせ(取っ手を受け取る)。
    @discardableResult
    static func setLocked(_ url: URL, _ locked: Bool) -> Bool {
        FileSystem.onCurrentThread { setLocked(url, locked, access: $0) }
    }

    static func isLocked(_ url: URL) -> Bool {
        FileSystem.onCurrentThread { isLocked(url, access: $0) }
    }

    static func itemExists(at url: URL) -> Bool {
        FileSystem.onCurrentThread { itemExists(at: url, access: $0) }
    }

    static func lockedItems(atOrUnder url: URL, stopAtFirst: Bool = false) -> [URL] {
        FileSystem.onCurrentThread { lockedItems(atOrUnder: url, stopAtFirst: stopAtFirst, access: $0) }
    }

    static func removeTransferredSource(_ source: URL, copiedTo copy: URL, changeCheck: SourceChangeCheck = .none) throws {
        try FileSystem.onCurrentThread { try removeTransferredSource(source, copiedTo: copy, changeCheck: changeCheck, access: $0) }
    }

    static func directoryEntryNames(atPath path: String) throws -> [String] {
        try FileSystem.onCurrentThread { try directoryEntryNames(FileSystem.fileURL(path: path, isFolder: true), access: $0) }
    }

    static func firstUnremovableFolder(under item: URL) -> URL? {
        FileSystem.onCurrentThread { firstUnremovableFolder(under: item, access: $0) }
    }

    static func isMergeableFolder(_ url: URL) -> Bool {
        FileSystem.onCurrentThread { isMergeableFolder(url, access: $0) }
    }

    static func removePartialWrite(at url: URL) {
        FileSystem.removePartialWrite(at: url)
    }

    static func isTransientRemovalFailure(_ error: any Error) -> Bool {
        FileSystem.isTransientRemovalFailure(error)
    }

    static func movingIsBlockedByLock(_ item: URL, to folder: URL, mounts: VolumeTable) -> Bool {
        FileSystem.onCurrentThread { movingIsBlockedByLock(item, to: folder, mounts: mounts, access: $0) }
    }

    static func isOnSameVolume(_ item: URL, _ folder: URL, mounts: VolumeTable) -> Bool {
        FileSystem.onCurrentThread { isOnSameVolume(item, folder, mounts: mounts, access: $0) }
    }

    static func replaceRefusal(for target: URL, protectedPaths: [String]) -> FileOperationError? {
        FileSystem.onCurrentThread { replaceRefusal(for: target, protectedPaths: protectedPaths, access: $0) }
    }

    static func replacedItemOverlaps(_ target: URL, anyOf paths: [String]) -> Bool {
        FileSystem.onCurrentThread { replacedItemOverlaps(target, anyOf: paths, access: $0) }
    }
}

nonisolated extension FileBrowserListing {
    static func volumeEntries(mountTable: VolumeTable) -> [FileBrowserEntry] {
        FileSystem.onCurrentThread { volumeEntries(mountTable: mountTable, access: $0) }
    }
}

nonisolated extension ZipCompressor {
    static func collect(_ items: [URL]) throws -> [Source] {
        try FileSystem.onCurrentThread { try collect(items, access: $0) }
    }

    static func verifyWrittenArchive(at url: URL, expectedEntryCount: Int, reportingAs reportedItem: URL) throws {
        try FileSystem.onCurrentThread {
            try verifyWrittenArchive(at: url, expectedEntryCount: expectedEntryCount, reportingAs: reportedItem, access: $0)
        }
    }
}

nonisolated extension FileBrowserOperations {
    static func canPutBack(_ item: URL) -> Bool {
        FileSystem.onCurrentThread { canPutBack(item, access: $0) }
    }
}

nonisolated extension FileOperationPreflight {
    static func maximumFileSize(at url: URL) -> Int64? {
        FileSystem.onCurrentThread { maximumFileSize(at: url, access: $0) }
    }
}

nonisolated extension RecordStoreFiles {
    static func storeFolderCannotBeWritten(storeURL: URL) -> Bool {
        FileSystem.onCurrentThread { storeFolderCannotBeWritten(storeURL: storeURL, access: $0) }
    }
}

nonisolated extension VolumeUnmounting {
    static func unmountableMountPoints(of volumes: [URL], mountTable: VolumeTable) -> Set<String> {
        FileSystem.onCurrentThread { unmountableMountPoints(of: volumes, mountTable: mountTable, access: $0) }
    }
}

nonisolated extension ComicInfoResolver {
    static func lookup(bookAt url: URL) -> Lookup {
        FileSystem.onCurrentThread { lookup(bookAt: url, access: $0) }
    }

    static func resolve(bookAt url: URL) -> ComicInfo? {
        FileSystem.onCurrentThread { resolve(bookAt: url, access: $0) }
    }
}

nonisolated extension MediaContainerSniffer {
    static func sniff(fileAt url: URL) -> MediaContainer? {
        FileSystem.onCurrentThread { sniff(fileAt: url, access: $0) }
    }
}

nonisolated extension MatroskaDimensionReader {
    static func dimensions(of url: URL) -> CGSize? {
        FileSystem.onCurrentThread { dimensions(of: url, access: $0) }
    }
}

nonisolated extension FileBrowserSystemIcon {
    static func aliasBadge() -> NSImage? {
        FileSystem.onCurrentThread { aliasBadge(access: $0) }
    }
}

nonisolated extension FileBrowserListing {
    static func entries(in folder: URL, includesHidden: Bool = false, foldersOnly: Bool = false) throws -> [FileBrowserEntry] {
        try FileSystem.onCurrentThread { try entries(in: folder, includesHidden: includesHidden, foldersOnly: foldersOnly, access: $0) }
    }

    static func nearestExistingAncestor(of url: URL, mountTable: VolumeTable = FileSystem.volumes()) -> URL? {
        FileSystem.onCurrentThread { nearestExistingAncestor(of: url, mountTable: mountTable, access: $0) }
    }

    static func makeEntry(_ url: URL, kindCache: inout [String: String]) -> FileBrowserEntry {
        var cache = kindCache
        let entry = FileSystem.onCurrentThread { makeEntry(url, kindCache: &cache, access: $0) }
        kindCache = cache
        return entry
    }
}

nonisolated extension DirectoryProbe {
    static func hasSubdirectory(at url: URL, includesHidden: Bool = false, protectedPrefixes: [String] = protectedPrefixes) -> Bool? {
        FileSystem.onCurrentThread { hasSubdirectory(at: url, includesHidden: includesHidden, protectedPrefixes: protectedPrefixes, access: $0) }
    }
}

nonisolated extension BookThumbnailer {
    static func firstImageFile(inFolder url: URL) -> URL? {
        FileSystem.onCurrentThread { firstImageFile(inFolder: url, access: $0) }
    }
}

nonisolated extension FileBrowserVideoThumbnailWarmer {
    static func videoFiles(
        under root: URL, protectedPrefixes: [String], isRemote: (URL) -> Bool, secretFolders: SecretFolderStore.Matcher
    ) -> [URL] {
        FileSystem.onCurrentThread {
            videoFiles(under: root, protectedPrefixes: protectedPrefixes, isRemote: isRemote, secretFolders: secretFolders, access: $0)
        }
    }
}

nonisolated extension FileBrowserOperations {
    static func posixModeAllowsWrite(_ folder: URL) -> Bool {
        FileSystem.onCurrentThread { posixModeAllowsWrite(folder, access: $0) }
    }
}

nonisolated extension DirectoryBrowser {
    static func entries(in directory: URL, sort: FolderBrowserSort) throws -> [Entry] {
        try FileSystem.onCurrentThread { try entries(in: directory, sort: sort, access: $0) }
    }

    static func listing(in directory: URL, sort: FolderBrowserSort) throws -> Listing {
        try FileSystem.onCurrentThread { try listing(in: directory, sort: sort, access: $0) }
    }

    static func directlyContainsImageFile(_ directory: URL) -> Bool {
        FileSystem.onCurrentThread { directlyContainsImageFile(directory, access: $0) }
    }
}

nonisolated extension FileBrowserListing {
    static func displayName(of url: URL) -> String {
        FileSystem.onCurrentThread { displayName(of: url, access: $0) }
    }
}

nonisolated extension SiblingFinder {
    static func siblingBookURLs(of url: URL, order: SiblingBookOrder) -> [URL] {
        FileSystem.onCurrentThread { siblingBookURLs(of: url, order: order, access: $0) }
    }
}

nonisolated extension ShelfFolderResolver {
    static func resolvedBookURL(for url: URL, order: SiblingBookOrder) -> URL {
        FileSystem.onCurrentThread { resolvedBookURL(for: url, order: order, access: $0) }
    }

    static func role(of url: URL, order: SiblingBookOrder) -> FolderRole {
        FileSystem.onCurrentThread { role(of: url, order: order, access: $0) }
    }

    static func isSingleBookFolder(_ url: URL, protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes) -> Bool {
        FileSystem.onCurrentThread { isSingleBookFolder(url, protectedPrefixes: protectedPrefixes, access: $0) }
    }
}

nonisolated extension DroppedBooks {
    static func single(_ url: URL, order: SiblingBookOrder) -> Single {
        FileSystem.onCurrentThread { single(url, order: order, access: $0) }
    }

    static func multiple(_ urls: [URL], order: SiblingBookOrder) -> Multiple {
        FileSystem.onCurrentThread { multiple(urls, order: order, access: $0) }
    }
}

nonisolated extension ExternalOpenPreparation {
    static func prepare(_ urls: [URL], order: SiblingBookOrder, excluding routed: Set<String> = []) -> Prepared {
        FileSystem.onCurrentThread { prepare(urls, order: order, excluding: routed, access: $0) }
    }

    static func prepareForNewWindow(_ urls: [URL], order: SiblingBookOrder, locale: Locale) -> NewWindowOpen {
        FileSystem.onCurrentThread { prepareForNewWindow(urls, order: order, locale: locale, access: $0) }
    }

    static func splitBySecrecy(
        _ request: BookOpenRequest, isSecret: (URL) -> Bool
    ) -> (secret: BookOpenRequest, other: BookOpenRequest)? {
        FileSystem.onCurrentThread { splitBySecrecy(request, isSecret: isSecret, access: $0) }
    }
}

nonisolated extension CollectionDropClassifier {
    static func classify(_ urls: [URL], order: SiblingBookOrder) -> [Item] {
        FileSystem.onCurrentThread { classify(urls, order: order, access: $0) }
    }
}

nonisolated extension CollectionAutoFolderScan {
    static func books(in folder: URL, order: SiblingBookOrder) -> [URL] {
        FileSystem.onCurrentThread { books(in: folder, order: order, access: $0) }
    }

    static func snapshot(of url: URL) -> Snapshot? {
        FileSystem.onCurrentThread { snapshot(of: url, access: $0) }
    }
}

nonisolated extension BookPageListCache.Entry.Fingerprint {
    static func current(for url: URL) -> Self? {
        FileSystem.onCurrentThread { current(for: url, access: $0) }
    }
}

nonisolated extension BookInternalBrowsing {
    static func entries(at level: BookEntryLevel, pageOrder: [String: Int]) throws -> [Entry] {
        try FileSystem.onCurrentThread { try entries(at: level, pageOrder: pageOrder, access: $0) }
    }
}

nonisolated extension ThumbnailDiskCache.BookKey {
    init(
        sourceURL: URL, bookID: String, contrastCorrectionEnabled: Bool, maxPixelSize: CGFloat,
        containsPDFPages: Bool = false
    ) {
        self = FileSystem.onCurrentThread {
            ThumbnailDiskCache.BookKey(
                sourceURL: sourceURL, bookID: bookID, contrastCorrectionEnabled: contrastCorrectionEnabled,
                maxPixelSize: maxPixelSize, containsPDFPages: containsPDFPages, access: $0
            )
        }
    }
}

nonisolated extension FileBrowserThumbnailKey {
    static func of(_ url: URL, mountTable: VolumeTable) -> FileBrowserThumbnailKey? {
        FileSystem.onCurrentThread { of(url, mountTable: mountTable, access: $0) }
    }

    static func ofVideo(_ url: URL, mountTable: VolumeTable) -> FileBrowserThumbnailKey? {
        FileSystem.onCurrentThread { ofVideo(url, mountTable: mountTable, access: $0) }
    }
}

nonisolated extension SmartBookOpenProbe {
    static func presence(atPath path: String, mounts: VolumeTable = FileSystem.volumes()) -> Presence {
        FileSystem.onCurrentThread { presence(atPath: path, mounts: mounts, access: $0) }
    }
}

nonisolated extension ItemStatus.FileProbe {
    /// テストの差し替えが「本物に任せる」ときの答え(アプリは差し替えを渡さず窓口の `info` で見る。こちらはテストの中だけの写し)。
    static let live = ItemStatus.FileProbe { path, followsLink in
        var info = stat()
        let result = followsLink ? stat(path, &info) : lstat(path, &info)
        return result == 0 ? 0 : errno
    }
}

nonisolated extension ItemStatus {
    static func judgePath(
        _ url: URL, mounts: VolumeTable, followsLink: Bool = true, scoped: Bool = false, files: FileProbe? = nil
    ) -> ItemStatus {
        FileSystem.onCurrentThread {
            judgePath(url, mounts: mounts, followsLink: followsLink, scoped: scoped, files: files, access: $0)
        }
    }
}

nonisolated extension ItemStatus.Volumes {
    var mountedVolumeUUIDs: Set<String> {
        FileSystem.onCurrentThread { mountedVolumeUUIDs(access: $0) }
    }

    static func readLocalVolumeUUIDs(in mounts: VolumeTable) -> Set<String> {
        FileSystem.onCurrentThread { readLocalVolumeUUIDs(in: mounts, access: $0) }
    }
}

nonisolated extension ItemFacts {
    static func read(_ url: URL, followsLink: Bool) -> ItemFacts? {
        FileSystem.onCurrentThread { read(url, followsLink: followsLink, access: $0) }
    }

    static func read(path: String, followsLink: Bool) -> ItemFacts? {
        FileSystem.onCurrentThread { read(path: path, followsLink: followsLink, access: $0) }
    }

    static func volumeUUID(of url: URL) -> String? {
        FileSystem.onCurrentThread { volumeUUID(of: url, access: $0) }
    }

    static func isSameEntry(_ lhs: URL, _ rhs: URL) -> Bool {
        FileSystem.onCurrentThread { isSameEntry(lhs, rhs, access: $0) }
    }

    static func onDiskSpelling(_ url: URL) -> URL {
        FileSystem.onCurrentThread { onDiskSpelling(url, access: $0) }
    }
}

nonisolated extension FileNodeIdentifier {
    static func current(for url: URL) -> FileNodeIdentifier? {
        FileSystem.onCurrentThread { current(for: url, access: $0) }
    }
}

nonisolated extension VolumeTable {
    func volumeIdentifier(of url: URL) -> String? {
        FileSystem.onCurrentThread { volumeIdentifier(of: url, access: $0) }
    }
}

nonisolated extension FileIdentity {
    static func of(_ url: URL) -> FileIdentity? {
        FileSystem.onCurrentThread { of(url, access: $0) }
    }

    static func matches(_ url: URL, _ expected: FileIdentity?) -> Bool {
        FileSystem.onCurrentThread { matches(url, expected, access: $0) }
    }
}

nonisolated extension LastBookPresence {
    static func probe(_ urls: [URL], mounts: VolumeTable = FileSystem.volumes()) -> LastBookPresence {
        FileSystem.onCurrentThread { probe(urls, mounts: mounts, access: $0) }
    }
}

extension AutoRenameStore {
    @discardableResult
    func importBackup(rules: [AutoRenameRule], replacingExisting: Bool) -> Int {
        let importable = FileSystem.onCurrentThread { access in
            let mounts = FileSystem.volumes()
            return Set(rules.flatMap { $0.targets.map(\.path) }.filter {
                BackupFolderPaths.shouldImport($0, mounts: mounts, access: access)
            })
        }
        return importBackup(rules: rules, replacingExisting: replacingExisting, importable: importable)
    }
}

nonisolated extension ReplaceBackupJournal {
    func recoverAll() -> [Outcome] {
        FileSystem.onCurrentThread { recoverAll(access: $0) }
    }
}

nonisolated extension HomeInspectorFolderSize {
    static func sum(_ folder: URL) -> Outcome {
        FileSystem.onCurrentThread { sum(folder, access: $0) }
    }
}

nonisolated extension PDFCatalogAugmenter {
    /// テストの PDF へ(取っ手の上で。書き先は任意の場所 ―― 窓口の中の口をテストから)。
    static func apply(_ augmentation: Augmentation, to url: URL) throws {
        try FileSystem.onCurrentThread { try apply(augmentation, to: .anyPlace(url), access: $0) }
    }
}

nonisolated extension ReplaceBackupJournal {
    func record(backup: URL, target: URL) {
        FileSystem.onCurrentThread { record(backup: backup, target: target, access: $0) }
    }

    func forget(backup: URL) {
        FileSystem.onCurrentThread { forget(backup: backup, access: $0) }
    }

    func pendingBackupCount() -> Int {
        FileSystem.onCurrentThread { pendingBackupCount(access: $0) }
    }
}

// 保存物の窓口の書く口(段 5 から取っ手を受け取る)。テストは用意と確かめのために、テストの糸の上でそのまま呼ぶ。
nonisolated extension DocumentFolder {
    func write(_ data: Data, as name: String, recording: Recording, creatingFolders: Bool = true) throws {
        try FileSystem.onCurrentThread { try write(data, as: name, recording: recording, creatingFolders: creatingFolders, using: $0) }
    }
    func remove(_ name: String) { FileSystem.onCurrentThread { remove(name, using: $0) } }
    func removeAll() { FileSystem.onCurrentThread { removeAll(using: $0) } }
    func create() throws { try FileSystem.onCurrentThread { try create(using: $0) } }
    func move(_ name: String, to newName: String) throws { try FileSystem.onCurrentThread { try move(name, to: newName, using: $0) } }
    func keepAside(_ name: String) -> String? { FileSystem.onCurrentThread { keepAside(name, using: $0) } }
    func setModified(_ name: String, to date: Date) throws { try FileSystem.onCurrentThread { try setModified(name, to: date, using: $0) } }
    func touchIfStale(_ name: String, now: Date = Date()) { FileSystem.onCurrentThread { touchIfStale(name, now: now, using: $0) } }
    func trim(toFit maxTotalBytes: Int, recursive: Bool = true) {
        FileSystem.onCurrentThread { trim(toFit: maxTotalBytes, recursive: recursive, using: $0) }
    }
    // 段 6 から読む口も取っ手を受け取る。
    func read(_ name: String, mapped: Bool = false) -> Data? { FileSystem.onCurrentThread { read(name, mapped: mapped, using: $0) } }
    func exists(_ name: String) -> Bool { FileSystem.onCurrentThread { exists(name, using: $0) } }
    func entries(recursive: Bool = false) -> [DocumentEntry] { FileSystem.onCurrentThread { entries(recursive: recursive, using: $0) } }
    func totalBytes(recursive: Bool = true) -> Int { FileSystem.onCurrentThread { totalBytes(recursive: recursive, using: $0) } }
}

nonisolated extension DocumentRef {
    func read(mapped: Bool = false) -> Data? { FileSystem.onCurrentThread { read(mapped: mapped, using: $0) } }
}

nonisolated extension RecordStoreFiles {
    static func deleteStoreFiles(at url: URL) { FileSystem.onCurrentThread { deleteStoreFiles(at: url, using: $0) } }
    static func removeOrphanedAuxiliaryStoreFiles(at url: URL) {
        FileSystem.onCurrentThread { removeOrphanedAuxiliaryStoreFiles(at: url, using: $0) }
    }
}

nonisolated extension StoreSchemaGuard {
    static func storeHashes(at url: URL) -> [String: Data]? { FileSystem.onCurrentThread { storeHashes(at: url, using: $0) } }
}

nonisolated extension CollectionCoverSourceStore {
    func sweepOrphans(keeping fileNames: Set<String>, now: Date = Date()) {
        FileSystem.onCurrentThread { sweepOrphans(keeping: fileNames, now: now, access: $0) }
    }
}
