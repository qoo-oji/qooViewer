import CoreGraphics
import Foundation
import QooMetaKit
@testable import qooViewer

// テストだけの、「記録する」(`.kept`)を既定にした窓口の書く口(2026-12-16、要求 Q38。計画 .claude/plans/write-permission-plan-2026-12-16.md
// の表 1 の 6)。アプリのコードは書く口ごとに `Recording` を必ず渡す ―― テストは行・記録・文書を用意するために書くだけなので、既存の
// テストの呼び出しを書き換えずにここで `.kept` を渡す。`.discarded` を確かめるテスト(RecordingTests)は引数のある口を直に呼ぶ。

extension Records {
    @discardableResult
    func insert<R: UnownedRow>(_ row: R) -> RecordID { insert(row, recording: .kept) }

    @discardableResult
    func insert<R: UnownedRow>(_ rows: [R]) -> [RecordID] { insert(rows, recording: .kept) }

    @discardableResult
    func insert<R: OwnedRow>(_ row: R, anchors: BookRowAnchors?) -> RecordID { insert(row, anchors: anchors, recording: .kept) }

    @discardableResult
    func insert<R: OwnedRow>(_ rows: [R], anchors: [String: BookRowAnchors?]) -> [RecordID] {
        insert(rows, anchors: anchors, recording: .kept)
    }

    func update<R: StoredRow>(_ type: R.Type, id: RecordID, _ change: (inout R) -> Void) {
        update(type, id: id, recording: .kept, change)
    }
}

extension ItemRecords {
    @discardableResult
    func register(_ key: String, anchors: BookRowAnchors?, owner: Owner, precedence: Precedence = .incoming) -> Bool {
        register(key, anchors: anchors, owner: owner, recording: .kept, precedence: precedence)
    }

    @discardableResult
    func register(_ entries: [String: BookRowAnchors?], owner: Owner, precedence: Precedence = .incoming) -> Bool {
        register(entries, owner: owner, recording: .kept, precedence: precedence)
    }

    func backfill(_ key: String, identifier: FileNodeIdentifier) { backfill(key, identifier: identifier, recording: .kept) }
}

extension DocumentFolder {
    func write(_ data: Data, as name: String, creatingFolders: Bool = true) throws {
        try FileSystem.onCurrentThread { try write(data, as: name, recording: .kept, creatingFolders: creatingFolders, using: $0) }
    }

    @MainActor func saveLatest(_ name: String, make: @escaping @Sendable () throws -> DocumentSave,
                    done: (@Sendable (Error?) -> Void)? = nil) {
        saveLatest(name, recording: .kept, make: { _ in try make() }, done: done)
    }
}

// ストアとキャッシュの書く口(同じ理由。アプリのコードは書く所ごとに `Recording` を渡す)。

extension BookPageListCache {
    func store(_ entry: Entry, forBookID bookID: String) async { await store(entry, forBookID: bookID, recording: .kept) }

    func storePageSizes(_ sizes: [String: [Int]], forBookID bookID: String, fingerprint: Entry.Fingerprint) async {
        await storePageSizes(sizes, forBookID: bookID, fingerprint: fingerprint, recording: .kept)
    }

    func storeSourceProbe(_ probe: Entry.SourceProbe, forBookID bookID: String, sourceURL: URL) async {
        await storeSourceProbe(probe, forBookID: bookID, sourceURL: sourceURL, recording: .kept)
    }
}

extension FileBrowserThumbnailDiskCache {
    func store(_ data: Data, for key: FileBrowserThumbnailKey) async { await store(data, for: key, recording: .kept) }
}

extension ThumbnailDiskCache {
    func store(_ image: CGImage, bookKey: BookKey, pageID: String) async {
        await store(image, bookKey: bookKey, pageID: pageID, recording: .kept)
    }
}

extension BookMetadataStore {
    @discardableResult
    func upsert(
        bookID: String, values: BookMetadataValues, anchors: BookRowAnchors? = nil,
        fieldsVersion: Int = BookMetadataRow.currentFieldsVersion
    ) -> BookMetadataRow? {
        upsert(bookID: bookID, values: values, anchors: anchors, fieldsVersion: fieldsVersion, recording: .kept)
    }

    @discardableResult
    func upsert(
        bookID: String, author: String, title: String, series: String, seriesIndex: String,
        volumeSort: Double? = nil, anchors: BookRowAnchors? = nil
    ) -> BookMetadataRow? {
        upsert(bookID: bookID, author: author, title: title, series: series, seriesIndex: seriesIndex,
               volumeSort: volumeSort, anchors: anchors, recording: .kept)
    }

    @discardableResult
    func importSourceMetadata(
        bookID: String, source: SourceBookMetadata, rules: CompiledRules, anchors: BookRowAnchors? = nil
    ) -> Bool {
        importSourceMetadata(bookID: bookID, source: source, rules: rules, anchors: anchors, recording: .kept)
    }

    func backfillIdentifiers(forBookID bookID: String, anchors: BookRowAnchors) {
        backfillIdentifiers(forBookID: bookID, anchors: anchors, recording: .kept)
    }
}

extension BookMetadataStore.BatchEntry {
    init(bookID: String, values: BookMetadataValues?, anchors: BookRowAnchors? = nil,
         fieldsVersion: Int = BookMetadataRow.currentFieldsVersion, state: BookMetadataRowState? = nil,
         onlyIfUnlocked: Bool = false) {
        self.init(bookID: bookID, values: values, anchors: anchors, fieldsVersion: fieldsVersion, state: state,
                  onlyIfUnlocked: onlyIfUnlocked, recording: .kept)
    }
}

extension BookmarkStore {
    /// 2026-12-16 までの引数名(`persists`)のまま。false は `.discarded`(書く口が行に触れない)。
    func resolveKeys(
        for targets: [BookmarkRow], legacyOrderedKeys: [String], currentOrderedKeys: [String], persists: Bool
    ) -> (resolved: [UUID: Int], didChange: Bool) {
        resolveKeys(for: targets, currentOrderedKeys: currentOrderedKeys, recording: persists ? .kept : .discarded) { legacyOrderedKeys }
    }

    @discardableResult
    func addBookmark(
        bookID: String, pageIndex: Int, pageKey: String? = nil, name: String,
        fileNodeIdentifier: FileNodeIdentifier? = nil
    ) -> Bool {
        addBookmark(bookID: bookID, pageIndex: pageIndex, pageKey: pageKey, name: name,
                    anchors: BookRowAnchors(fileNodeIdentifier: fileNodeIdentifier), recording: .kept)
    }

    @discardableResult
    func addBookmarks(
        bookID: String, entries: [(pageIndex: Int, pageKey: String?, name: String)],
        fileNodeIdentifier: FileNodeIdentifier? = nil
    ) -> Int {
        addBookmarks(entries.map { BookmarkRow(bookID: bookID, pageIndex: $0.pageIndex, pageKey: $0.pageKey, name: $0.name) },
                     forBookID: bookID, anchors: BookRowAnchors(fileNodeIdentifier: fileNodeIdentifier), recording: .kept)
    }

    @discardableResult
    func rename(bookmarkID: UUID, to newName: String) -> Bool { rename(bookmarkID: bookmarkID, to: newName, recording: .kept) }

    func rename(_ bookmark: BookmarkRow, to newName: String) { rename(bookmark, to: newName, recording: .kept) }

    @discardableResult
    func renameBookmarks(bookID: String, renames: [(bookmark: BookmarkRow, newName: String)]) -> Int {
        renameBookmarks(bookID: bookID, renames: renames, recording: .kept)
    }
}

extension LastActiveBookStore {
    @discardableResult
    static func record(url: URL, records: ItemRecords, defaults: SavedSettings = .app) -> Task<Void, Never> {
        record(url: url, records: records, recording: .kept, defaults: defaults)
    }
}

extension RecentFilesStore {
    @discardableResult
    func recordInBackground(url: URL, recording: Recording = .kept) -> Task<Void, Never> {
        recordInBackground(book: MangaBook(id: url.path, title: "", sourceURL: url, pages: []), recording: recording)
    }
}

extension LayoutStore {
    func setCoverCropAnchor(forBookID bookID: String, anchors: BookRowAnchors?, anchor: CoverCropAnchor?) {
        setCoverCropAnchor(forBookID: bookID, anchors: anchors, anchor: anchor, recording: .kept)
    }

    func setReadingDirectionOverride(for book: MangaBook, _ direction: ReadingDirection?) {
        setReadingDirectionOverride(for: book, direction, recording: .kept)
    }

    func setForcedDisplayMode(for book: MangaBook, _ mode: DisplayMode?) {
        setForcedDisplayMode(for: book, mode, recording: .kept)
    }

    func setContrastCorrectionEnabled(for book: MangaBook, _ enabled: Bool) {
        setContrastCorrectionEnabled(for: book, enabled, recording: .kept)
    }

    func pinPageOrderIfNeeded(for book: MangaBook, allPageKeys: [String]) {
        pinPageOrderIfNeeded(for: book, allPageKeys: allPageKeys, recording: .kept)
    }

    func setPageOrderOverride(for book: MangaBook, _ order: [String]?) {
        setPageOrderOverride(for: book, order, recording: .kept)
    }

    func importSourceLayoutIfNeeded(for book: MangaBook) { importSourceLayoutIfNeeded(for: book, recording: .kept) }

    func setCoverPageKey(for book: MangaBook, pageKey: String, displayName: String) {
        setCoverPageKey(for: book, pageKey: pageKey, displayName: displayName, recording: .kept)
    }

    func setCoverPageKey(forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String) {
        applyCoverPageKey(
            to: existingOrNewSettings(forBookID: bookID, anchors: anchors, recording: .kept), bookID: bookID,
            pageKey: pageKey, displayName: displayName, recording: .kept)
    }

    func setExternalCover(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL) async throws {
        try await setExternalCover(forBookID: bookID, anchors: anchors, fileURL: fileURL, recording: .kept)
    }

    func setShelfCoverPageKey(forBookID bookID: String, anchors: BookRowAnchors?, pageKey: String, displayName: String) {
        setShelfCoverPageKey(forBookID: bookID, anchors: anchors, pageKey: pageKey, displayName: displayName, recording: .kept)
    }

    func setShelfCoverImage(forBookID bookID: String, anchors: BookRowAnchors?, fileURL: URL) async throws {
        try await setShelfCoverImage(forBookID: bookID, anchors: anchors, fileURL: fileURL, recording: .kept)
    }

    @discardableResult
    func setShelfCoverImage(forBookID bookID: String, anchors: BookRowAnchors?, data: Data) async throws -> Bool? {
        try await setShelfCoverImage(forBookID: bookID, anchors: anchors, data: data, recording: .kept)
    }

    func setPageLayoutState(for book: MangaBook, pageKey: String, state: PageLayoutState?) {
        guard let state else { return clearPageLayoutStates(for: book, pageKeys: [pageKey]) }
        setPageLayoutStates(for: book, [pageKey: state])
    }

    /// 並びは固定しない(固定も確かめるテストは、アプリと同じく `allPageKeys` を渡す)。
    func setPageLayoutStates(for book: MangaBook, _ changes: [String: PageLayoutState]) {
        setPageLayoutStates(for: book, changes, allPageKeys: [], recording: .kept)
    }

    func applyImportedLayout(
        for book: MangaBook, readingDirection: ReadingDirection?, forcedDisplayMode: DisplayMode?, pageOrder: [String]?,
        pageChanges: [String: PageLayoutState], rotationChanges: [String: Int] = [:]
    ) {
        applyImportedLayout(forBookID: book.id, book: book, readingDirection: readingDirection, forcedDisplayMode: forcedDisplayMode,
                            pageOrder: pageOrder, pageChanges: pageChanges, rotationChanges: rotationChanges, recording: .kept)
    }

    func setPageRotation(for book: MangaBook, pageKey: String, rotation: Int?) {
        setPageRotation(for: book, pageKey: pageKey, rotation: rotation, recording: .kept)
    }

    func acceptCurrentContent(book: MangaBook, fingerprint given: ContentFingerprint.Snapshot? = nil) {
        acceptCurrentContent(book: book, recording: .kept, fingerprint: given)
    }
}
