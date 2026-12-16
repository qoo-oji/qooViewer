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
        let sources = CollectionCoverSourceStore(folder: DocumentFolder(testRoot: store.file("CollectionCoverSources")))
        let imageData = PageImageFactory.jpeg(number: 7)
        var storedImageName: String?
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let layouts = LayoutStore(rows: rows, coverSourceStore: sources)
            layouts.setShelfCoverPageKey(
                forBookID: "/books/page", anchors: nil, pageKey: "003.jpg", displayName: "003.jpg"
            )
            // zipの読み込みと同じ入口(検査に通れば元のバイトのまま保存する)。
            try await layouts.setShelfCoverImage(forBookID: "/books/image", anchors: nil, data: imageData)
            layouts.setCoverCropAnchor(forBookID: "/books/image", anchors: nil, anchor: .end)
            storedImageName = layouts.shelfCoverImageFileName(forBookID: "/books/image")
            #expect(rows.waitForWrites())
        }
        let name = try #require(storedImageName)

        let container = try store.openCurrent()
        let layouts = LayoutStore(rows: Records(container: container), coverSourceStore: sources)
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
        do {
            let container = try store.open(SchemaSnapshot_1_54.types)
            let context = container.mainContext
            let external = SchemaSnapshot_1_54.BookLayoutSettings(bookID: "/books/external")
            external.externalCoverBookmarkData = Data([1, 2, 3])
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
        // 1.55以降で開く(ここで軽量マイグレーションが走る)。移行の本体をアプリと同じ関数で。
        do {
            let container = try store.openCurrent()
            let layouts = LayoutStore(
                rows: Records(container: container),
                coverSourceStore: CollectionCoverSourceStore(folder: DocumentFolder(testRoot: store.file("CollectionCoverSources")))
            )
            let result = layouts.migrateCoverSeparation { _ in "migrated.jpg" }
            #expect(result.images == 1)
            #expect(result.pages == 1)
            // 読めて保存できたので済み(以前と同じく、読めなかった・保存できなかった回は false ―― 段 3後)。
            #expect(result.completed)
        }
        // 開き直す。
        let container = try store.openCurrent()
        let rows = try container.mainContext.fetch(FetchDescriptor<BookLayoutSettings>())
        let external = try #require(rows.first { $0.bookID == "/books/external" })
        let page = try #require(rows.first { $0.bookID == "/books/page" })
        #expect(external.shelfCoverImageFileName == "migrated.jpg")
        #expect(external.externalCoverBookmarkData == nil)
        #expect(page.shelfCoverPageKey == "002.jpg")
        #expect(page.coverPageKey == "002.jpg")
        // 移行と無関係なデータ(コレクション)も残っている。
        let items = try container.mainContext.fetch(FetchDescriptor<CollectionItem>())
        #expect(items.map(\.bookID) == ["/books/external"])
        #expect(items.first?.collection?.library?.name == "Shelf")
    }

    @Test("項目ごとの居場所の記録(ItemRecord、窓口 C)は、開き直しても残り、同じノードの鍵を引ける")
    func itemRecordsSurviveReopening() throws {
        let store = try DisposableStore("item-records")
        let identifier = FileNodeIdentifier(inodeNumber: 42, volumeDeviceNumber: 7, volumeUUID: "VOL-A")
        let bookmark = Data("bookmark".utf8)
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let records = ItemRecords(records: rows)
            records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: identifier, bookmarkData: bookmark),
                             owner: .layout)
            records.register("/books/a", anchors: nil, owner: .collection)
            #expect(rows.waitForWrites())
        }

        let container = try store.openCurrent()
        let rows = Records(container: container)
        let records = ItemRecords(records: rows)
        let anchors = try #require(records.anchorsNow(for: ["/books/a"])["/books/a"])
        #expect(anchors.fileNodeIdentifier == identifier)
        #expect(anchors.bookmarkData == bookmark)
        #expect(records.keysNow(sharing: identifier) == ["/books/a"])
        // 札も残る(片方の札を外しても、もう片方で記録は残る)。
        records.keep([], owner: .layout)
        #expect(records.anchorsNow(for: ["/books/a"])["/books/a"] != nil)
        // 使い捨てのストアを消す前に、札を外した書き込みの保存を済ませる(消した後に保存が走ると I/O エラーを記録する)。
        #expect(rows.waitForWrites())
    }

    @Test("メタデータの qooMeta の欄(著者の並び・ジャンルなど)は、開き直しても残る")
    func metadataColumnsSurviveReopening() throws {
        let store = try DisposableStore("metadata-columns")
        let values = BookMetadataValues(title: "題名", authors: ["著者1", "著者2", "著者3"], genre: "ジャンル",
                                        event: "催し", source: "原作", info: "付記", series: "題名",
                                        volume: "総集編1", volumeSort: 101)
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let metadata = BookMetadataStore(rows: rows)
            metadata.upsert(bookID: "/books/meta", values: values)
            #expect(rows.waitForWrites())
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(rows: Records(container: container))
        let row = try #require(metadata.metadata(forBookID: "/books/meta"))
        #expect(row.values == values)
        // 先頭の著者は従来の列にも入っている(先頭だけを読む書き出し・古い版のため)。
        #expect(row.author == "著者1")
    }

    @Test("ストアが同定の記録だけを書いた回(行は変えない)も、ストアの保存で記録が残る(段 6 ―― 以前はコンテキストを直に保存していた)")
    func recordOnlyWritesAreSavedByTheStore() throws {
        let store = try DisposableStore("record-only-writes")
        let identifier = FileNodeIdentifier(inodeNumber: 42, volumeDeviceNumber: 7, volumeUUID: "VOL-A")
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let metadata = BookMetadataStore(rows: rows)
            metadata.upsert(bookID: "/books/meta", values: BookMetadataValues(title: "題名"))
            metadata.fillLocators(["/books/meta": BookRowAnchors(fileNodeIdentifier: identifier)])
            #expect(rows.waitForWrites())
        }
        let container = try store.openCurrent()
        let records = ItemRecords(records: Records(container: container))
        #expect(records.anchorsNow(for: ["/books/meta"])["/books/meta"]?.fileNodeIdentifier == identifier)
    }

    @Test("メタデータの情報の 2 つ目からの値は、開き直しても残る(2026-10-01、qooMeta 0.3.0)")
    func metadataExtraValuesSurviveReopening() throws {
        let store = try DisposableStore("metadata-extra-values")
        var values = BookMetadataValues(title: "題名", authors: ["著者1"], info: "付記1", series: "題名", volume: "2")
        values.setAllValues("info", to: ["付記1", "付記2"])
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let metadata = BookMetadataStore(rows: rows)
            metadata.upsert(bookID: "/books/extra", values: values)
            metadata.upsert(bookID: "/books/plain", values: BookMetadataValues(title: "題名だけ"))
            #expect(rows.waitForWrites())
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(rows: Records(container: container))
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
        let metadata = BookMetadataStore(rows: Records(container: container))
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
            let rows = Records(container: container)
            let metadata = BookMetadataStore(rows: rows)
            metadata.upsertAll([
                .init(bookID: "/books/unlocked", values: BookMetadataValues(title: "直した題"),
                      state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "doujinshi")),
                .init(bookID: "/books/locked", values: BookMetadataValues(title: "ロックした題"), state: .locked),
            ])
            // 行は値の型なので、取り込み済みの印はストアの口で付ける(段 4。以前はモデルを直に書き換えていた)。
            metadata.markSourceMetadataImported(["/books/unlocked"])
            #expect(rows.waitForWrites())
        }
        let container = try store.openCurrent()
        let metadata = BookMetadataStore(rows: Records(container: container))
        let unlocked = try #require(metadata.metadata(forBookID: "/books/unlocked"))
        #expect(!unlocked.isLocked)
        #expect(unlocked.edits == edits)
        #expect(unlocked.ruleSet == "doujinshi")
        #expect(unlocked.didImportSourceMetadata)
        #expect(metadata.metadata(forBookID: "/books/locked")?.isLocked == true)
    }

    @Test("コレクションの「フォルダと同期する」は開き直しても残り(既定は足すだけ)、以前の列の同期フォルダのボリュームは記録へ移る")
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
            synced.autoFolderVolume = "volume-1"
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
        #expect(CollectionRow(model: synced).isSynced)
        #expect(!addOnly.autoFolderSyncs)
        #expect(!CollectionRow(model: addOnly).isSynced)
        // 以前の列(移行の元だけ)も開き直して読める。
        #expect(synced.autoFolderVolume == "volume-1")
    }

    @Test("以前の列の同期フォルダのボリュームは、フォルダの記録(窓口 C)へ移って列は空になる(2026-12-13)")
    func legacyAutoFolderVolumeMovesIntoRecords() throws {
        let library = try InMemoryLibrary(label: "legacy-auto-folder-volume")
        defer { library.close() }
        let group = LibraryRow(name: "Group")
        library.records.insert(group)
        var synced = CollectionRow(name: "Synced", libraryID: group.id)
        synced.autoFolderPath = "/books/synced"
        synced.autoFolderSyncs = true
        synced.legacyAutoFolderVolume = "volume-1"
        library.records.insert(synced)
        library.collections.reload()
        let legacyVolume = { library.collections.collection(withID: synced.id)?.legacyAutoFolderVolume }

        library.collections.adoptLegacyAutoFolderVolumes()
        #expect(legacyVolume() == nil)
        let records = library.collections.records
        #expect(records.anchorsNow(for: ["/books/synced"])["/books/synced"]?.mountVolume == "volume-1")
        // 記録が値を持っていれば記録を採る(移行は値の写しだけ。2 回目は何もしない)。
        records.register("/books/synced", anchors: BookRowAnchors(mountVolume: "volume-2"), owner: .folderSetting)
        library.records.update(CollectionRow.self, id: RecordID(value: synced.id)) { $0.legacyAutoFolderVolume = "volume-1" }
        library.collections.adoptLegacyAutoFolderVolumes()
        #expect(records.anchorsNow(for: ["/books/synced"])["/books/synced"]?.mountVolume == "volume-2")
        #expect(legacyVolume() == nil)
    }

    @Test("記録の載っているボリューム(mountVolume)と、カバーの専用ファイルのパスは、開き直しても残る(2026-12-13)")
    func mountVolumeAndExternalCoverPathSurviveReopening() throws {
        let store = try DisposableStore("mount-volume")
        do {
            let container = try store.openCurrent()
            let rows = Records(container: container)
            let records = ItemRecords(records: rows)
            records.register("/books/folder", anchors: BookRowAnchors(mountVolume: "volume-1"), owner: .folderSetting)
            #expect(rows.waitForWrites())
            let row = BookLayoutSettings(bookID: "/books/a")
            row.externalCoverPath = "/images/cover.jpg"
            container.mainContext.insert(row)
            try container.mainContext.save()
        }
        let container = try store.openCurrent()
        let records = ItemRecords(records: Records(container: container))
        #expect(records.anchorsNow(for: ["/books/folder"])["/books/folder"]?.mountVolume == "volume-1")
        let rows = try container.mainContext.fetch(FetchDescriptor<BookLayoutSettings>())
        #expect(rows.first?.externalCoverPath == "/images/cover.jpg")
        #expect(rows.first.map { BookLayoutRow(model: $0).hasCoverOverride } == true)
    }
}
