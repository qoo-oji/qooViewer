import Foundation
import SwiftData
import QooMetaKit
import Testing

@testable import qooViewer

/// **ディスク上の使い捨てストア**で、「保存 → 閉じる → 開き直す」と「前のバージョンのストアからの
/// 移行」を通して確かめる(2026-09-13。DisposableStoreの型コメント)。
///
/// 2026-09-11にコレクション表紙の3列が消えた事故の後、原因を切り分けるために手作業でやった
/// 確認(1.54時代のストアの写しを開いて移行し、閉じて開き直す)を、そのまま自動にしたもの。
/// メモリ内のストア(InMemoryLibrary)のテストは「開き直したら何が残るか」を一度も通らない。
///
/// **足した列は、ここで開き直しを通すこと。** 新しい属性を足したら、下の
/// `layoutColumnsSurviveReopening`のように、書く → 閉じる → 開き直して読む、を1本足す。
@MainActor
struct StorePersistenceTests {
    @Test("1.54のスキーマの写しは、1.54時代の実物のストアと同じ指紋を持つ(写し間違いが無い)")
    func snapshotMatchesTheReleasedSchema() {
        let hashes = StoreSchemaGuard.currentHashes(for: SchemaSnapshot_1_54.types)
        #expect(StoreSchemaGuard.fingerprint(of: hashes) == StoreSchemaGuardTests.fingerprint1_54)
    }

    @Test("コレクション表紙と切り出し位置の列は、開き直しても残る")
    func layoutColumnsSurviveReopening() async throws {
        let store = try DisposableStore("layout-columns")
        let sources = CollectionCoverSourceStore(directory: store.file("CollectionCoverSources"))
        let imageData = PageImageFactory.jpeg(number: 7)
        var storedImageName: String?
        do {
            let container = try store.openCurrent()
            let layouts = LayoutStore(modelContext: container.mainContext, coverSourceStore: sources)
            layouts.setShelfCoverPageKey(
                forBookID: "/books/page", anchors: nil, pageKey: "003.jpg", displayName: "003.jpg"
            )
            // zipの読み込みと同じ入口(検査に通れば元のバイトのまま保存する)。
            try await layouts.setShelfCoverImage(forBookID: "/books/image", anchors: nil, data: imageData)
            layouts.setCoverCropAnchor(forBookID: "/books/image", anchors: nil, anchor: .end)
            storedImageName = layouts.shelfCoverImageFileName(forBookID: "/books/image")
        }
        let name = try #require(storedImageName)

        let container = try store.openCurrent()
        let layouts = LayoutStore(modelContext: container.mainContext, coverSourceStore: sources)
        #expect(layouts.shelfCoverPageKey(forBookID: "/books/page") == "003.jpg")
        #expect(layouts.shelfCoverImageFileName(forBookID: "/books/image") == name)
        #expect(layouts.bookLayoutSettings(forBookID: "/books/image")?.coverCropAnchor == .end)
        // 書き出しの一覧(ユーザー報告の画面)にも、開き直した後で出る。
        #expect(layouts.shelfCoverArchiveEntries().map(\.bookID) == ["/books/image"])
    }

    @Test("1.54のストアを開いて表紙の分離を移行し、閉じて開き直しても結果が残る")
    func upgradeFrom1_54KeepsTheMigratedCovers() throws {
        let store = try DisposableStore("upgrade-1.54")
        // 1.54が書いたストア: 外部ファイルを指定した本と、本の中のページを指定した本、
        // それぞれがコレクションに入っている。
        // 外部ファイルのブックマークは本物の形で(移行は中身からパスを読む)。指していたファイルは消してある(実データでは 131 冊すべての
        // 元ファイルが失われていた)。
        let lostCover = store.file("lost-cover.webp")
        try Data([0]).write(to: lostCover)
        let lostCoverBookmark = try lostCover.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.removeItem(at: lostCover)
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            let context = container.mainContext
            let external = SchemaSnapshot_1_54.BookLayoutSettings(bookID: "/books/external")
            external.externalCoverBookmarkData = lostCoverBookmark
            external.externalCoverFileName = "cover.webp"
            let page = SchemaSnapshot_1_54.BookLayoutSettings(bookID: "/books/page")
            page.coverPageKey = "002.jpg"
            page.coverPageDisplayName = "002.jpg"
            let library = SchemaSnapshot_1_54.BookLibrary(name: "Shelf")
            let collection = SchemaSnapshot_1_54.BookCollection(name: "Books", library: library)
            context.insert(external)
            context.insert(page)
            context.insert(library)
            context.insert(collection)
            context.insert(SchemaSnapshot_1_54.CollectionItem(bookID: "/books/external", collection: collection))
            try context.save()
        }
        // 1.55以降で開く(ここで軽量マイグレーションが走る)。アプリと同じ順に、先に行の手がかり・外部のカバーを写し
        // (StoreHintMigration。世代 9 から外部のカバーは画像のパスで持つ)、移行の本体をアプリと同じ関数で。
        #expect(StoreHintMigration.runIfNeeded(storeURL: store.url, recordedGeneration: nil).covers == 1)
        do {
            let container = try store.openCurrent()
            let layouts = LayoutStore(
                modelContext: container.mainContext,
                coverSourceStore: CollectionCoverSourceStore(directory: store.file("CollectionCoverSources"))
            )
            let result = layouts.migrateCoverSeparation { _ in "migrated.jpg" }
            #expect(result.images == 1)
            #expect(result.pages == 1)
        }
        // 開き直す。
        let container = try store.openCurrent()
        let rows = try container.mainContext.fetch(FetchDescriptor<BookLayoutSettings>())
        let external = try #require(rows.first { $0.bookID == "/books/external" })
        let page = try #require(rows.first { $0.bookID == "/books/page" })
        #expect(external.shelfCoverImageFileName == "migrated.jpg")
        #expect(external.externalCoverPath == nil)
        #expect(page.shelfCoverPageKey == "002.jpg")
        #expect(page.coverPageKey == "002.jpg")
        // 移行と無関係なデータ(コレクション)も残っている。
        let items = try container.mainContext.fetch(FetchDescriptor<CollectionItem>())
        #expect(items.map(\.bookID) == ["/books/external"])
        #expect(items.first?.collection?.library?.name == "Shelf")
    }

    @Test("メタデータの qooMeta の欄(著者の並び・ジャンルなど)は、開き直しても残る")
    func metadataColumnsSurviveReopening() throws {
        let store = try DisposableStore("metadata-columns")
        let values = BookMetadataValues(title: "題名", authors: ["著者1", "著者2", "著者3"], genre: "ジャンル",
                                        event: "催し", source: "原作", info: "付記", series: "題名",
                                        volume: "総集編1", volumeSort: 101)
        do {
            let container = try store.openCurrent()
            let metadata = BookMetadataStore(modelContext: container.mainContext)
            metadata.upsert(bookID: "/books/meta", values: values)
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(modelContext: container.mainContext)
        let row = try #require(metadata.metadata(forBookID: "/books/meta"))
        #expect(row.values == values)
        // 先頭の著者は従来の列にも入っている(先頭だけを読む書き出し・古い版のため)。
        #expect(row.author == "著者1")
    }

    @Test("メタデータの情報の 2 つ目からの値は、開き直しても残る(2026-10-01、qooMeta 0.3.0)")
    func metadataExtraValuesSurviveReopening() throws {
        let store = try DisposableStore("metadata-extra-values")
        var values = BookMetadataValues(title: "題名", authors: ["著者1"], info: "付記1", series: "題名", volume: "2")
        values.setAllValues("info", to: ["付記1", "付記2"])
        do {
            let container = try store.openCurrent()
            let metadata = BookMetadataStore(modelContext: container.mainContext)
            metadata.upsert(bookID: "/books/extra", values: values)
            metadata.upsert(bookID: "/books/plain", values: BookMetadataValues(title: "題名だけ"))
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(modelContext: container.mainContext)
        let row = try #require(metadata.metadata(forBookID: "/books/extra"))
        #expect(row.values == values)
        // 先頭の値は従来の列にある(先頭だけを読む書き出し・古い版のため)。
        #expect(row.info == "付記1")
        // 1 つずつしか持たない本は、新しい列を使わない。
        #expect(metadata.metadata(forBookID: "/books/plain")?.extraValuesData == nil)
    }

    @Test("読書位置の「最後のページが写っていた」は、開き直しても残る")
    func readingStateLastPageSurvivesReopening() throws {
        let store = try DisposableStore("reading-last-page")
        do {
            let container = try store.openCurrent()
            let state = BookReadingState(bookID: "/books/finished", lastPageIndex: 8)
            state.isAtLastPage = true
            container.mainContext.insert(state)
            container.mainContext.insert(BookReadingState(bookID: "/books/reading", lastPageIndex: 2))
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let states = try container.mainContext.fetch(FetchDescriptor<BookReadingState>())
        #expect(Dictionary(uniqueKeysWithValues: states.map { ($0.bookID, $0.isAtLastPage) })
            == ["/books/finished": true, "/books/reading": false])
    }

    @Test("ライブラリの「形の合わせ方」は、開き直しても残る")
    func libraryCoverFitSurvivesReopening() throws {
        let store = try DisposableStore("library-cover-fit")
        do {
            let container = try store.openCurrent()
            let padded = BookLibrary(name: "Padded")
            padded.coverFit = .pad
            container.mainContext.insert(padded)
            container.mainContext.insert(BookLibrary(name: "Cropped"))
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let libraries = try container.mainContext.fetch(FetchDescriptor<BookLibrary>())
        #expect(Dictionary(uniqueKeysWithValues: libraries.map { ($0.name, $0.coverFit) })
            == ["Padded": .pad, "Cropped": .crop])
    }

    @Test("1.54のストアのライブラリは、「形の合わせ方」の列を足した後は「切り取る」で入る")
    func libraryFrom1_54StartsCropping() throws {
        let store = try DisposableStore("library-cover-fit-1.54")
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            container.mainContext.insert(SchemaSnapshot_1_54.BookLibrary(name: "Shelf"))
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let library = try #require(try container.mainContext.fetch(FetchDescriptor<BookLibrary>()).first)
        #expect(library.name == "Shelf")
        #expect(library.coverFit == .crop)
    }

    @Test("お気に入りの表を持つストアは、お気に入りを削除した後も開け、ほかの行は残り、表は落ちる(2026-10-24)")
    func favoritesTablesAreDroppedOnOpening() throws {
        let store = try DisposableStore("favorites-dropped")
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            let folder = SchemaSnapshot_1_54.FavoriteFolder(name: "作者A")
            let favorite = SchemaSnapshot_1_54.FavoriteBook(bookID: "/books/favorite")
            favorite.folder = folder
            container.mainContext.insert(folder)
            container.mainContext.insert(favorite)
            let bookmark = SchemaSnapshot_1_54.Bookmark(bookID: "/books/favorite")
            bookmark.name = "残る"
            container.mainContext.insert(bookmark)
            try container.mainContext.save()
        }
        do {
            let container = try store.openCurrent()
            let bookmarks = try container.mainContext.fetch(FetchDescriptor<Bookmark>())
            #expect(bookmarks.map(\.name) == ["残る"])
        }
        // 開いた時点でストアのスキーマはいまのものになり、お気に入りの表は無い。
        let hashes = try #require(StoreSchemaGuard.storeHashes(at: store.url))
        #expect(hashes.keys.contains("FavoriteBook") == false)
        #expect(hashes.keys.contains("FavoriteFolder") == false)
        #expect(hashes == StoreSchemaGuard.currentHashes(for: QooViewerApp.modelTypes))
    }

    @Test("1.54のストアのメタデータは、欄を足した後も同じ値で読め、足した欄は空")
    func metadataFrom1_54KeepsItsValues() throws {
        let store = try DisposableStore("metadata-1.54")
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            let old = SchemaSnapshot_1_54.BookMetadata(bookID: "/books/old")
            old.author = "著者"
            old.title = "題名"
            old.series = "シリーズ"
            old.seriesIndex = "3"
            container.mainContext.insert(old)
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(modelContext: container.mainContext)
        let row = try #require(metadata.metadata(forBookID: "/books/old"))
        #expect(row.values == BookMetadataValues(title: "題名", authors: ["著者"], series: "シリーズ", volume: "3"))
        // それまでの行はどれも利用者が登録したもの。ロックした行として入る(2026-09-22)。
        #expect(row.isLocked)
        #expect(!row.didImportSourceMetadata)
    }

    @Test("メタデータのロック・直した欄・ルールセット・取り込み済みの印は、開き直しても残る")
    func metadataLockAndEditsSurviveReopening() throws {
        let store = try DisposableStore("metadata-lock")
        let edits = Confirmation.series(name: "直したシリーズ", volume: "2", fields: ConfirmedFields([.title: ["直した題"]]))
        do {
            let container = try store.openCurrent()
            let metadata = BookMetadataStore(modelContext: container.mainContext)
            metadata.upsertAll([
                .init(bookID: "/books/unlocked", values: BookMetadataValues(title: "直した題"),
                      state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "doujinshi")),
                .init(bookID: "/books/locked", values: BookMetadataValues(title: "ロックした題"), state: .locked),
            ])
            // 取り込みの印は窓口の口で立てる(2026-12-08、段 5d ―― 窓口が返すのは値の写しなので、外から行を書き換えない)。
            metadata.markSourceMetadataImported(["/books/unlocked"])
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(modelContext: container.mainContext)
        let unlocked = try #require(metadata.metadata(forBookID: "/books/unlocked"))
        #expect(!unlocked.isLocked)
        #expect(unlocked.edits == edits)
        #expect(unlocked.ruleSet == "doujinshi")
        #expect(unlocked.didImportSourceMetadata)
        #expect(metadata.metadata(forBookID: "/books/locked")?.isLocked == true)
    }

    @Test("コレクションの「フォルダと同期する」は、開き直しても残る(既定は足すだけ)")
    func collectionSyncChoiceSurvivesReopening() throws {
        let store = try DisposableStore("collection-sync")
        do {
            let container = try store.openCurrent()
            let context = container.mainContext
            let library = BookLibrary(name: "Group", sortOrder: 0)
            context.insert(library)
            let synced = BookCollection(name: "Synced", library: library)
            synced.autoFolderPath = "/books/synced"
            synced.autoFolderSyncs = true
            let addOnly = BookCollection(name: "AddOnly", library: library)
            addOnly.autoFolderPath = "/books/add-only"
            context.insert(synced)
            context.insert(addOnly)
            try context.save()
        }
        let container = try store.openCurrent()
        let collections = try container.mainContext.fetch(FetchDescriptor<BookCollection>())
        let synced = try #require(collections.first { $0.name == "Synced" })
        let addOnly = try #require(collections.first { $0.name == "AddOnly" })
        #expect(synced.autoFolderSyncs)
        #expect(synced.isSynced)
        #expect(!addOnly.autoFolderSyncs)
        #expect(!addOnly.isSynced)
    }

    @Test("同定の記録(パス・ブックマーク・inode + UUID・種類・許可の印)は、開き直しても残る(2026-12-06。印は 2026-12-07)")
    func fileRecordsSurviveReopening() throws {
        let store = try DisposableStore("file-records")
        do {
            let container = try store.openCurrent()
            container.mainContext.insert(FileRecord(path: "/books/a.cbz", bookmarkData: Data([1, 2]), inodeNumber: 42,
                                                    volumeUUID: "volume-1", isDirectory: false))
            let shelf = FileRecord(path: "/books/shelf", bookmarkData: nil, inodeNumber: nil, volumeUUID: nil, isDirectory: true)
            // フォルダのアクセス許可の印(段 10、世代 10)。
            shelf.keepsAccessOpen = true
            container.mainContext.insert(shelf)
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let records = try container.mainContext.fetch(FetchDescriptor<FileRecord>()).sorted { $0.path < $1.path }
        #expect(records.map(\.path) == ["/books/a.cbz", "/books/shelf"])
        #expect(records[0].bookmarkData == Data([1, 2]))
        #expect(records[0].inodeNumber == 42)
        #expect(records[0].volumeUUID == "volume-1")
        #expect(!records[0].isDirectory)
        #expect(records[1].bookmarkData == nil)
        #expect(records[1].isDirectory)
        #expect(!records[0].keepsAccessOpen)
        #expect(records[1].keepsAccessOpen)
    }
}
