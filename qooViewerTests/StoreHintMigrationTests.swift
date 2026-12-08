import CoreData
import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 行の手がかりの列を同定の記録へ写してから消す(App/StoreHintMigration.swift。2026-12-06、同定の共通化の段 9b)。
/// ストアはどれも使い捨て(`DisposableStore`)。利用者の本物のストアには触らない。
@MainActor
struct StoreHintMigrationTests {
    /// 中間の定義から `BookLayoutSettings.externalCoverPath` を除いた、エンティティごとの版の指紋。
    private func bridgeHashesWithoutAddedColumn() throws -> [String: Data] {
        // SwiftData が返すモデルは書き換えられない(書き換えると NSInternalInconsistencyException で、テストホストごと落ちる ――
        // 2026-12-06 に 1 回落とした)。複製は書き換えられる。
        let source = try #require(NSManagedObjectModel.makeManagedObjectModel(for: StoreHintMigration.bridgeTypes))
        let model = try #require(source.copy() as? NSManagedObjectModel)
        let entity = try #require(model.entitiesByName["BookLayoutSettings"])
        entity.properties = entity.properties.filter { $0.name != "externalCoverPath" }
        return model.entityVersionHashesByName
    }

    @Test("中間の定義は世代 8 の写し(足した列を除いた指紋が世代 8 と一致する)")
    func bridgeIsAFrozenCopyOfGeneration8() throws {
        let fingerprint = StoreSchemaGuard.fingerprint(of: try bridgeHashesWithoutAddedColumn())
        #expect(fingerprint == StoreSchemaGuard.generations[StoreHintMigration.lastGenerationWithRowHints])
    }

    // MARK: - 写すかどうか(状態の表)

    @Test("写すのは、番人が通す世代 9 より前のストア(1.55 より前・世代 8・中間の定義)だけ")
    func gateFollowsTheStateTable() throws {
        let current = StoreSchemaGuard.currentHashes(for: QooViewerApp.modelTypes)
        let generation8 = try bridgeHashesWithoutAddedColumn()
        let bridge = StoreSchemaGuard.currentHashes(for: StoreHintMigration.bridgeTypes)
        let release154 = StoreSchemaGuard.currentHashes(for: SchemaSnapshot_1_54.types)
        // ストアが無い・いつもの定義(移し終えた)。
        #expect(!StoreHintMigration.shouldRun(storeHashes: nil, currentHashes: current, recordedGeneration: nil))
        #expect(!StoreHintMigration.shouldRun(storeHashes: current, currentHashes: current, recordedGeneration: 9))
        // 世代 8・中間の定義(写して保存した後に落ちた)・1.55 より前。
        #expect(StoreHintMigration.shouldRun(storeHashes: generation8, currentHashes: current, recordedGeneration: 8))
        #expect(StoreHintMigration.shouldRun(storeHashes: bridge, currentHashes: current, recordedGeneration: 8))
        #expect(StoreHintMigration.shouldRun(storeHashes: release154, currentHashes: current, recordedGeneration: nil))
        // 新しいアプリが使ったストア(番人が尋ねる。「それでも開く」でも写さない)。
        #expect(!StoreHintMigration.shouldRun(storeHashes: generation8, currentHashes: current, recordedGeneration: 99))
    }

    // MARK: - 写して消す

    /// 中間の定義(= 世代 8 の列を持つ)で、手がかりつきの行を書いたストア。
    private func writeBridgeStore(_ store: DisposableStore, coverBookmark: Data) throws {
        let container = try store.open(StoreHintMigration.bridgeTypes)
        let context = container.mainContext
        typealias B = StoreHintMigration.Bridge
        let library = B.BookLibrary(name: "Group")
        let collection = B.BookCollection(name: "Shelf", library: library)
        collection.autoFolderPath = "/books"
        collection.autoFolderVolume = "volume-1"
        context.insert(library)
        context.insert(collection)
        // コレクションの行のブックマークが先、番号はブックマークの行から(段 1 の写し取りと同じ順)。
        let item = B.CollectionItem(bookID: "/books/a.cbz", bookmarkData: Data([10]), title: "a", collection: collection)
        context.insert(item)
        let marked = B.Bookmark(bookID: "/books/a.cbz", pageIndex: 0, name: "p", bookmarkData: Data([20]))
        marked.inodeNumber = 7
        marked.volumeDeviceNumber = 1
        marked.volumeUUID = "V"
        context.insert(marked)
        // フォルダの本(拡張子が無い)・末尾の / は落とす。
        let folder = B.BookMetadata(bookID: "/books/folder-book/")
        folder.bookmarkData = Data([30])
        folder.title = "題"
        context.insert(folder)
        // 手がかりの無い本(読書位置だけ)には記録を作らない。
        context.insert(B.BookReadingState(bookID: "/books/read-only.zip"))
        // 外部のカバー画像。
        let layout = B.BookLayoutSettings(bookID: "/books/a.cbz")
        layout.externalCoverBookmarkData = coverBookmark
        layout.externalCoverFileName = "cover.png"
        layout.readingDirectionOverrideRaw = "leftToRight"
        context.insert(layout)
        // 既に記録の在るパス(写し取りより先に登録された)は飛ばす。
        context.insert(B.FileRecord(path: "/books/registered.cbz", bookmarkData: Data([1]), inodeNumber: nil, volumeUUID: nil,
                                    isDirectory: false, updatedAt: Date()))
        let registeredRow = B.BookMetadata(bookID: "/books/registered.cbz")
        registeredRow.bookmarkData = Data([99])
        context.insert(registeredRow)
        try context.save()
    }

    @Test("世代 8 のストアは、手がかりを記録へ写してから列が消える(ほかのデータは残り、2 回目は何もしない)")
    func copiesHintsThenDropsTheColumns() throws {
        let store = try DisposableStore("hint-migration")
        let cover = store.file("cover.png")
        try Data([0]).write(to: cover)
        let coverBookmark = try cover.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        try writeBridgeStore(store, coverBookmark: coverBookmark)

        let outcome = StoreHintMigration.runIfNeeded(storeURL: store.url, recordedGeneration: 8)
        #expect(outcome.ran && !outcome.failed)
        #expect(outcome.covers == 1)
        #expect(outcome.records == 3, "a.cbz・folder-book・カバーの画像")

        do {
            let container = try store.openCurrent()
            let context = container.mainContext
            let records = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<FileRecord>()).map { ($0.path, $0) })
            let coverPath = try #require(StoreHintMigration.pathRecorded(in: coverBookmark))
            #expect(Set(records.keys) == ["/books/a.cbz", "/books/folder-book", "/books/registered.cbz", coverPath])
            #expect(records["/books/a.cbz"]?.bookmarkData == Data([10]))
            #expect(records["/books/a.cbz"]?.inodeNumber == 7 && records["/books/a.cbz"]?.volumeUUID == "V")
            #expect(records["/books/a.cbz"]?.isDirectory == false)
            #expect(records["/books/folder-book"]?.isDirectory == true)
            #expect(records["/books/folder-book"]?.bookmarkData == Data([30]))
            #expect(records["/books/registered.cbz"]?.bookmarkData == Data([1]), "在る記録は書き換えない")
            #expect(records[coverPath]?.bookmarkData == coverBookmark)
            // ほかのデータは残る。
            let layout = try #require(try context.fetch(FetchDescriptor<BookLayoutSettings>()).first)
            #expect(layout.externalCoverPath == coverPath)
            #expect(layout.externalCoverFileName == "cover.png")
            #expect(layout.readingDirectionOverrideRaw == "leftToRight")
            #expect(try context.fetch(FetchDescriptor<BookReadingState>()).map(\.bookID) == ["/books/read-only.zip"])
            let collection = try #require(try context.fetch(FetchDescriptor<BookCollection>()).first)
            #expect(collection.items.map(\.bookID) == ["/books/a.cbz"])
            #expect(collection.library?.name == "Group")
            #expect(try context.fetch(FetchDescriptor<BookMetadata>()).count == 2)
        }
        // 列はもう無い(ストアはいつもの定義の形)。次の起動では何もしない。
        #expect(StoreSchemaGuard.storeHashes(at: store.url) == StoreSchemaGuard.currentHashes(for: QooViewerApp.modelTypes))
        #expect(StoreHintMigration.runIfNeeded(storeURL: store.url, recordedGeneration: 9) == StoreHintMigration.Outcome())
    }

    @Test("写しは何度走っても同じ結果(中間の定義のまま落ちて、次の起動でもう一度走った場合)")
    func copyingTwiceChangesNothing() throws {
        let store = try DisposableStore("hint-migration-twice")
        let cover = store.file("cover.png")
        try Data([0]).write(to: cover)
        try writeBridgeStore(store, coverBookmark: try cover.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        let container = try store.open(StoreHintMigration.bridgeTypes)
        let context = ModelContext(container)
        let first = try StoreHintMigration.copyHints(in: context)
        try context.save()
        let second = try StoreHintMigration.copyHints(in: context)
        #expect(first.records == 3 && first.covers == 1)
        #expect(second.records == 0 && second.covers == 0)
    }

    @Test("1.55 より前(1.54)のストアの手がかりも写す")
    func copiesHintsFromA1_54Store() throws {
        let store = try DisposableStore("hint-migration-154")
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            let item = SchemaSnapshot_1_54.CollectionItem(bookID: "/books/old.cbz", collection: nil)
            item.bookmarkData = Data([5])
            item.inodeNumber = 11
            item.volumeUUID = "OLD"
            container.mainContext.insert(item)
            try container.mainContext.save()
        }
        #expect(StoreHintMigration.runIfNeeded(storeURL: store.url, recordedGeneration: nil).records == 1)
        let container = try store.openCurrent()
        let record = try #require(try container.mainContext.fetch(FetchDescriptor<FileRecord>()).first)
        #expect(record.path == "/books/old.cbz" && record.bookmarkData == Data([5]))
        #expect(record.inodeNumber == 11 && record.volumeUUID == "OLD")
    }

    @Test("2 万行のストアでも、写しは起動を長く止めない(桁の崩れだけを捕まえる上限)")
    func copyingManyRowsStaysWithinBounds() throws {
        let store = try DisposableStore("hint-migration-scale")
        let count = 20_000
        do {
            let container = try store.open(StoreHintMigration.bridgeTypes)
            let context = container.mainContext
            for index in 0..<count {
                let row = StoreHintMigration.Bridge.BookLayoutSettings(bookID: "/scale/book-\(index).cbz")
                row.bookmarkData = Data([UInt8(index % 256)])
                row.inodeNumber = Int64(index)
                row.volumeUUID = "V"
                context.insert(row)
            }
            try context.save()
        }
        let start = ContinuousClock.now
        let outcome = StoreHintMigration.runIfNeeded(storeURL: store.url, recordedGeneration: 8)
        let elapsed = ContinuousClock.now - start
        print("[hint-migration-scale] \(count) rows: \(elapsed)")
        #expect(outcome.records == count)
        #expect(elapsed < .seconds(30))
    }

    // MARK: - 外部のカバー画像(世代 9)

    @Test("外部のカバー画像は記録へ登録し、行にはパスだけ。動けば付いていき、リンクは断る")
    func externalCoverGoesThroughTheRecords() async throws {
        let library = try InMemoryLibrary(label: "external-cover-records")
        defer { library.close() }
        let temporary = try TemporaryDirectory("external-cover-records")
        let image = temporary.file("cover.png")
        try Data([0]).write(to: image)
        let canonical = try #require(await FileIO.perform { FileIdentityChecks.canonicalPath(of: image) })

        try await library.layouts.setExternalCover(forBookID: "/books/a.cbz", anchors: nil, fileURL: image)
        let settings = try #require(library.layouts.bookLayoutSettings(forBookID: "/books/a.cbz"))
        #expect(settings.externalCoverPath == canonical)
        #expect(settings.externalCoverFileName == "cover.png")
        #expect(library.fileRecords.record(forPath: canonical) != nil)
        #expect(await library.layouts.resolvedExternalCoverURL(forBookID: "/books/a.cbz") != nil)

        // アプリの中・外の移動の知らせで付いていく。
        let moved = temporary.file("moved.png")
        try FileManager.default.moveItem(at: image, to: moved)
        let movedPath = try #require(await FileIO.perform { FileIdentityChecks.canonicalPath(of: moved) })
        let change = FileSystemChange.foundOutsideTheApp([.init(from: URL(filePath: canonical), to: URL(filePath: movedPath))])
        library.fileRecords.relocate(change)
        library.layouts.relocateExternalCovers(using: change)
        // 値は写しなので窓口から取り直す(2026-12-08、段 5c ―― 以前は行そのもので、付け替えの後も同じ変数で新しい値が見えた)。
        #expect(library.layouts.bookLayoutSettings(forBookID: "/books/a.cbz")?.externalCoverPath == movedPath)
        #expect(await library.layouts.resolvedExternalCoverURL(forBookID: "/books/a.cbz")?.lastPathComponent == "moved.png")

        // 見つからなければ nil(書き出しは既定の表紙へ落ちる)。
        try FileManager.default.removeItem(at: moved)
        #expect(await library.layouts.resolvedExternalCoverURL(forBookID: "/books/a.cbz") == nil)

        // リンクは登録の決まりどおり断る。
        let target = temporary.file("target.png")
        try Data([0]).write(to: target)
        let link = temporary.file("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        await #expect(throws: LayoutStore.ExternalCoverError.refused(.symbolicLink)) {
            try await library.layouts.setExternalCover(forBookID: "/books/b.cbz", anchors: nil, fileURL: link)
        }
    }
}
