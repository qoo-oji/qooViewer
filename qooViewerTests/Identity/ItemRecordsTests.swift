import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// 窓口 C(`ItemRecords`、項目ごとに 1 つの居場所の手がかりの記録)の決まりを、共用のストアの上で固定する。
/// ファイルには触れない(識別子は作った値で渡す)。
@MainActor
struct ItemRecordsTests {
    private static func identifier(_ inode: Int64, uuid: String? = "VOL-A", device: Int64 = 7) -> FileNodeIdentifier {
        FileNodeIdentifier(inodeNumber: inode, volumeDeviceNumber: device, volumeUUID: uuid)
    }

    private static let bookmarkA = Data("bookmark-a".utf8)
    private static let bookmarkB = Data("bookmark-b".utf8)

    @Test("同じ項目は 1 つの記録 ―― 別の綴り(末尾の / など)で登録しても、別の機能が登録しても増えない")
    func oneRecordPerItem() throws {
        let library = try InMemoryLibrary(label: "item-records-one")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(1)), owner: .layout)
        records.register("/books/a/", anchors: BookRowAnchors(bookmarkData: Self.bookmarkA), owner: .collection)

        #expect(library.records.all(ItemRecordRow.self).count == 1)
        let anchors = try #require(records.anchorsNow(for: ["/books/a"])["/books/a"])
        #expect(anchors.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors.bookmarkData == Self.bookmarkA)
    }

    @Test("引く値と同じ名前の変数で引いても、記録を引ける(I2 ―― 以前の #Predicate で 0 件になった形)")
    func lookupWithAVariableNamedLikeTheField() throws {
        let library = try InMemoryLibrary(label: "item-records-same-name")
        defer { library.close() }
        let records = library.layouts.records
        let key = "/books/a"
        let inodeNumber: Int64 = 5
        records.register(key, anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(inodeNumber)), owner: .layout)
        #expect(records.anchorsNow(for: [key])[key]?.fileNodeIdentifier == Self.identifier(inodeNumber))
        #expect(records.keysNow(sharing: Self.identifier(inodeNumber)) == [key])
    }

    @Test("識別子は、無いか UUID が無いときだけ書く(同じパスで入れ替わったファイルで上書きしない)。置き換えを頼まれたら置き換える")
    func theIdentifierIsOnlyBackfilled() throws {
        let library = try InMemoryLibrary(label: "item-records-backfill")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(1, uuid: nil)), owner: .layout)
        records.backfill("/books/a", identifier: Self.identifier(1))
        #expect(records.anchorsNow(for: ["/books/a"])["/books/a"]?.fileNodeIdentifier == Self.identifier(1))

        #expect(!records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(2)), owner: .layout))
        #expect(records.anchorsNow(for: ["/books/a"])["/books/a"]?.fileNodeIdentifier == Self.identifier(1))

        records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(2)), owner: .layout,
                         replacesIdentifier: true)
        #expect(records.anchorsNow(for: ["/books/a"])["/books/a"]?.fileNodeIdentifier == Self.identifier(2))
    }

    @Test("同じファイルノードを指す鍵を引ける(移動した本の元のパスを探す口)")
    func keysSharingAnIdentifier() async throws {
        let library = try InMemoryLibrary(label: "item-records-sharing")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/old", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(5), bookmarkData: Self.bookmarkA),
                         owner: .bookmark)
        records.register("/books/other", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(6)), owner: .bookmark)

        #expect(await records.keys(sharing: Self.identifier(5)) == ["/books/old"])
        #expect(records.bookmarksNow(sharing: Self.identifier(5)) == [Self.bookmarkA])
        // st_dev だけ変わった(挿す順番が変わった)同じボリュームの同じノードも同じもの。
        #expect(await records.keys(sharing: Self.identifier(5, device: 99)) == ["/books/old"])
        #expect(await records.keys(sharing: Self.identifier(5, uuid: "VOL-B")).isEmpty)
    }

    @Test("付け替え: 記録が新しい鍵へ移り、付け替え先の手がかりで置き換わる。先に記録があれば空欄を埋めて 1 つにまとめる")
    func rekeyMovesAndMerges() throws {
        let library = try InMemoryLibrary(label: "item-records-rekey")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(1), bookmarkData: Self.bookmarkA),
                         owner: .layout)
        records.register("/books/c", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(3)), owner: .layout)
        records.register("/books/d", anchors: nil, owner: .collection)

        records.rekey(["/books/a": "/books/b", "/books/c": "/books/d"],
                      locators: ["/books/b": BookRowAnchors(bookmarkData: Self.bookmarkB)])

        let anchors = records.anchorsNow(for: ["/books/a", "/books/b", "/books/c", "/books/d"])
        #expect(anchors["/books/a"] == nil)
        #expect(anchors["/books/c"] == nil)
        #expect(anchors["/books/b"]?.bookmarkData == Self.bookmarkB)
        #expect(anchors["/books/b"]?.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors["/books/d"]?.fileNodeIdentifier == Self.identifier(3))
        #expect(library.records.all(ItemRecordRow.self).count == 2)
        // まとめた記録は両方の札を持つ(片方の keep で消えない)。
        records.keep([], owner: .collection)
        #expect(records.anchorsNow(for: ["/books/d"])["/books/d"] != nil)
    }

    @Test("載っているボリューム(mountVolume)は渡したときだけ書き、同じボリュームの中の付け替えでは残り、別のボリュームへの付け替えでは消える")
    func mountVolumeFollowsOnlyWithinTheVolume() throws {
        let library = try InMemoryLibrary(label: "item-records-mount-volume")
        defer { library.close() }
        let records = library.layouts.records
        let mounts = MountTable(entries: [
            .init(mountPoint: "/", mountedFrom: "/dev/x", fileSystemType: "apfs", isLocal: true, isHiddenFromBrowsing: false),
            .init(mountPoint: "/Volumes/Other", mountedFrom: "/dev/y", fileSystemType: "apfs", isLocal: true, isHiddenFromBrowsing: false),
        ])
        records.register("/folders/a", anchors: BookRowAnchors(mountVolume: "VOLUME-1"), owner: .folderSetting)
        records.register("/folders/b", anchors: BookRowAnchors(mountVolume: "VOLUME-1"), owner: .autoRenameTarget)
        // 渡さなければ変えない。
        records.register("/folders/a", anchors: BookRowAnchors(bookmarkData: Self.bookmarkA), owner: .autoRenameTarget)
        #expect(records.anchorsNow(for: ["/folders/a"])["/folders/a"]?.mountVolume == "VOLUME-1")

        // パスはマウント先と名前を繋いで作る(実在しそうな絶対パスを書かない ―― check-private-terms.sh)。
        let otherVolumePath = mounts.entries[1].mountPoint + "/b"
        records.rekey(["/folders/a": "/folders/a-renamed", "/folders/b": otherVolumePath], mounts: mounts)
        #expect(records.anchorsNow(for: ["/folders/a-renamed"])["/folders/a-renamed"]?.mountVolume == "VOLUME-1")
        let moved = try #require(records.anchorsNow(for: [otherVolumePath])[otherVolumePath])
        #expect(moved.mountVolume == nil)
    }

    @Test("入れ替え(A→B, B→A)でも記録は入れ替わるだけで、混ざらない")
    func rekeySwap() throws {
        let library = try InMemoryLibrary(label: "item-records-swap")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/a", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(1)), owner: .layout)
        records.register("/books/b", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(2)), owner: .layout)

        records.rekey(["/books/a": "/books/b", "/books/b": "/books/a"])

        let anchors = records.anchorsNow(for: ["/books/a", "/books/b"])
        #expect(anchors["/books/a"]?.fileNodeIdentifier == Self.identifier(2))
        #expect(anchors["/books/b"]?.fileNodeIdentifier == Self.identifier(1))
    }

    @Test("keep: 札の鍵の一覧に無い記録からその札を外し、どの札も無くなった記録は消す")
    func keepDropsUnownedRecords() throws {
        let library = try InMemoryLibrary(label: "item-records-keep")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/a", anchors: nil, owner: .layout)
        records.register("/books/b", anchors: nil, owner: .layout)
        records.register("/books/b", anchors: nil, owner: .bookmark)

        records.keep(["/books/a/"], owner: .layout)

        let anchors = records.anchorsNow(for: ["/books/a", "/books/b"])
        #expect(anchors["/books/a"] != nil)
        #expect(anchors["/books/b"] != nil, "ブックマークの札が残っている")
        records.keep([], owner: .bookmark)
        #expect(records.anchorsNow(for: ["/books/b"])["/books/b"] == nil)
    }

    @Test("移行: 4 つの表の行の手がかりを 1 つの記録へまとめる(UUID つきの識別子・空でないブックマークを選ぶ)。記録があればしない")
    func migrationMergesTheFourTables() throws {
        let library = try InMemoryLibrary(label: "item-records-migrate")
        defer { library.close() }
        try library.storeContext { context in
            let layout = BookLayoutSettings(bookID: "/books/a")
            layout.inodeNumber = 1
            layout.volumeDeviceNumber = 7
            context.insert(layout)
            let item = CollectionItem(bookID: "/books/a/", title: "a", collection: nil)
            item.bookmarkData = Self.bookmarkA
            item.inodeNumber = 1
            item.volumeDeviceNumber = 7
            item.volumeUUID = "VOL-A"
            context.insert(item)
            let metadata = BookMetadata(bookID: "/books/z")
            metadata.bookmarkData = Data()
            context.insert(metadata)
            try context.save()
        }

        let records = library.layouts.records
        let defaults = library.backupDefaults
        #expect(records.migrateIfNeeded(defaults: defaults) == 2)
        let anchors = records.anchorsNow(for: ["/books/a", "/books/z"])
        #expect(anchors["/books/a"]?.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors["/books/a"]?.bookmarkData == Self.bookmarkA)
        #expect(anchors["/books/z"]?.bookmarkData == nil)
        #expect(records.migrateIfNeeded(defaults: defaults) == 0)
    }

    @Test("移行: 先に記録が書かれていても(自動リネーム・フォルダの設定の以前の値・起動直後に開いた本)、印が無ければ移し、先の記録は空欄だけ埋める(2026-12-13 のレビューの C1)")
    func migrationRunsEvenWhenRecordsWereWrittenFirst() throws {
        let library = try InMemoryLibrary(label: "item-records-migrate-late")
        defer { library.close() }
        try library.storeContext { context in
            let layout = BookLayoutSettings(bookID: "/books/a")
            layout.bookmarkData = Self.bookmarkA
            layout.inodeNumber = 1
            layout.volumeDeviceNumber = 7
            layout.volumeUUID = "VOL-A"
            context.insert(layout)
            let metadata = BookMetadata(bookID: "/books/b")
            metadata.bookmarkData = Self.bookmarkB
            context.insert(metadata)
            try context.save()
        }
        let records = library.layouts.records
        // 移行より先に書かれた記録: 別の項目(自動リネームの対象)と、同じ本(開いたときの新しいブックマーク)。
        records.register("/folders/target", anchors: BookRowAnchors(mountVolume: "VOL-T"), owner: .autoRenameTarget)
        let fresh = Data("fresh".utf8)
        records.register("/books/b", anchors: BookRowAnchors(bookmarkData: fresh), owner: .history)

        let defaults = library.backupDefaults
        #expect(records.migrateIfNeeded(defaults: defaults) == 2)
        let anchors = records.anchorsNow(for: ["/books/a", "/books/b", "/folders/target"])
        #expect(anchors["/books/a"]?.bookmarkData == Self.bookmarkA)
        #expect(anchors["/books/a"]?.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors["/books/b"]?.bookmarkData == fresh, "先に書いた新しいブックマークを残す")
        #expect(anchors["/folders/target"]?.mountVolume == "VOL-T")
        // 札も付いた(`keep` で外れない)。
        records.keep([], owner: .history)
        #expect(records.anchorsNow(for: ["/books/b"])["/books/b"] != nil, "メタデータの札が付いている")
        #expect(library.records.all(ItemRecordRow.self).count == 3)
        // 印が付いたので次の起動では動かない。
        #expect(records.migrateIfNeeded(defaults: defaults) == 0)
    }

    @Test("移行: 同じ本の行が複数あれば、日時がいちばん新しい行のブックマークを採る(2026-12-13 のレビューの M6)")
    func migrationTakesTheNewestBookmark() throws {
        let library = try InMemoryLibrary(label: "item-records-migrate-newest")
        defer { library.close() }
        try library.storeContext { context in
            let now = Date()
            let layout = BookLayoutSettings(bookID: "/books/a")
            layout.bookmarkData = Self.bookmarkA
            layout.updatedAt = now.addingTimeInterval(-3600)
            context.insert(layout)
            let bookmark = Bookmark(bookID: "/books/a", pageIndex: 0, name: "p1")
            bookmark.bookmarkData = Self.bookmarkB
            bookmark.updatedAt = now
            context.insert(bookmark)
            try context.save()
        }

        let records = library.layouts.records
        #expect(records.migrateIfNeeded(defaults: library.backupDefaults) == 1)
        #expect(records.anchorsNow(for: ["/books/a"])["/books/a"]?.bookmarkData == Self.bookmarkB)
    }

    @Test("付け替え: 別々の古い鍵 2 つが記録の無い同じ新しい鍵へ移っても、記録は 1 つ(2026-12-13 のレビューの L3)")
    func twoOldKeysLandingOnOneNewKeyMerge() throws {
        let library = try InMemoryLibrary(label: "item-records-merge-two")
        defer { library.close() }
        let records = library.layouts.records
        records.register("/books/x", anchors: BookRowAnchors(fileNodeIdentifier: Self.identifier(1)), owner: .layout)
        records.register("/books/y", anchors: BookRowAnchors(bookmarkData: Self.bookmarkA), owner: .collection)

        records.rekey(["/books/x": "/books/n", "/books/y": "/books/n"])

        #expect(library.records.all(ItemRecordRow.self).count == 1)
        let anchors = try #require(records.anchorsNow(for: ["/books/n"])["/books/n"])
        #expect(anchors.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors.bookmarkData == Self.bookmarkA)
        // 両方の札が残る。
        records.keep([], owner: .layout)
        #expect(records.anchorsNow(for: ["/books/n"])["/books/n"] != nil)
    }

    @Test("1 万件をまとめて登録・付け替え・keep しても、記録は鍵ごとに 1 つ")
    func manyKeysAtOnce() throws {
        let library = try InMemoryLibrary(label: "item-records-many")
        defer { library.close() }
        let records = library.layouts.records
        let count = 10_000
        var entries: [String: BookRowAnchors?] = [:]
        for index in 0..<count {
            entries["/books/\(index)"] = BookRowAnchors(fileNodeIdentifier: Self.identifier(Int64(index)))
        }
        #expect(records.register(entries, owner: .collection))

        var moves: [String: String] = [:]
        for index in 0..<count where index.isMultiple(of: 2) { moves["/books/\(index)"] = "/moved/\(index)" }
        records.rekey(moves)
        records.keep(Set((0..<count).filter { $0 < count / 2 }.map { "/books/\($0)" } + moves.values), owner: .collection)

        #expect(library.records.all(ItemRecordRow.self).count == count / 2 + count / 4)
        #expect(records.keysNow(sharing: Self.identifier(4)) == ["/moved/4"])
        #expect(records.keysNow(sharing: Self.identifier(Int64(count - 1))).isEmpty)
    }

    // MARK: - 札ごとの書き手と起動の片付け(2026-12-17、計画 test-ports-and-sync-folder-plan-2026-12-17 の表 1 の 3)

    /// その鍵の記録の札(`,layout,bookmark,` の形)。記録が無ければ nil。
    private static func owners(_ library: InMemoryLibrary, _ key: String) -> String? {
        library.records.all(ItemRecordRow.self).map(\.row).first { $0.key == PlaceKey(path: key).value }?.owners
    }

    @Test("書き出しの固定の保存先・書き出し用のカバー: 書き手が札を付け、本の付け替えでは動かず、起動の片付け(keep)に渡す一覧と同じ鍵になる")
    func exportFolderAndExternalCoverOwners() async throws {
        let library = try InMemoryLibrary(label: "item-records-export-owners")
        defer { library.close() }
        let records = library.layouts.records
        let folder = try TemporaryDirectory("item-records-export-owners")
        let exports = try folder.directory("exports")
        let cover = folder.file("cover.jpg")
        try Data("not really a jpeg".utf8).write(to: cover)
        let suite = PreferencesSuite(label: "item-records-export-owners")
        let memory = LastUsedFolderMemory(defaultsKey: "test.fixedExportFolder", defaults: suite.defaults)

        await memory.remember(exports, records: records)
        try await library.layouts.setExternalCover(forBookID: folder.file("book.cbz").path, anchors: nil, fileURL: cover)
        #expect(Self.owners(library, exports.path)?.contains(",exportFolder,") == true)
        #expect(Self.owners(library, cover.path)?.contains(",externalCover,") == true)

        // 付け替えない(record-owners.tsv の 2 つの札): 本の保存データの付け替えにこの 2 つの場所は入らず、覚えたパスはそのまま。
        let bookPath = folder.file("book.cbz").path
        await BookRecordRelocator(
            bookmarkStore: library.bookmarks, layoutStore: library.layouts,
            metadataStore: library.metadata, collectionStore: library.collections, records: library.records
        ).apply(FileSystemChange(relocations: [
            .init(from: exports, to: folder.file("exports-moved")), .init(from: cover, to: folder.file("cover-moved.jpg")),
        ])).value
        #expect(memory.lastFolderPath() == exports.path)
        #expect(library.layouts.bookLayoutSettings(forBookID: bookPath)?.externalCoverPath == cover.path)

        // 起動の片付け(AppStores.prepareItemRecords)が渡す一覧では残る。
        records.keep(Set([memory.lastFolderPath()].compactMap { $0 }), owner: .exportFolder)
        records.keep(library.layouts.externalCoverPaths, owner: .externalCover)
        #expect(Self.owners(library, exports.path) != nil)
        #expect(Self.owners(library, cover.path) != nil)

        // 使われなくなれば消える。
        records.keep([], owner: .exportFolder)
        records.keep([], owner: .externalCover)
        #expect(Self.owners(library, exports.path) == nil)
        #expect(Self.owners(library, cover.path) == nil)
    }

    @Test("起動の片付け: 前回の本・メタデータ・自動リネームの対象は、ストアの今の一覧にある鍵の記録が残り、無い鍵の記録は消える")
    func launchCleanupKeepsLiveOwners() async throws {
        let library = try InMemoryLibrary(label: "item-records-launch-keep")
        defer { library.close() }
        let records = library.layouts.records
        let folder = try TemporaryDirectory("item-records-launch-keep")
        let lastBook = folder.file("last.cbz")
        try Data("book".utf8).write(to: lastBook)
        let target = try folder.directory("target")
        let suite = PreferencesSuite(label: "item-records-launch-keep")

        await LastActiveBookStore.record(url: lastBook, records: records, defaults: suite.defaults).value
        _ = library.metadata.upsert(bookID: "/books/live", values: BookMetadataValues(title: "T"))
        let rule = try #require(library.autoRename.addRule())
        #expect(library.autoRename.add(target: AutoRenameTarget(path: target.path), anchors: BookRowAnchors(), toRule: rule.id))
        records.register("/gone/last.cbz", anchors: nil, owner: .lastBook)
        records.register("/gone/metadata.cbz", anchors: nil, owner: .metadata)
        records.register("/gone/target", anchors: nil, owner: .autoRenameTarget)

        // AppStores.prepareItemRecords と同じ一覧を渡す。
        records.keep(Set([LastActiveBookStore.recordedPath(defaults: suite.defaults)].compactMap { $0 }), owner: .lastBook)
        records.keep(library.metadata.knownBookIDs, owner: .metadata)
        records.keep(library.autoRename.targetPaths, owner: .autoRenameTarget)

        #expect(Self.owners(library, lastBook.path)?.contains(",lastBook,") == true)
        #expect(Self.owners(library, "/books/live")?.contains(",metadata,") == true)
        #expect(Self.owners(library, target.path)?.contains(",autoRenameTarget,") == true)
        #expect(Self.owners(library, "/gone/last.cbz") == nil)
        #expect(Self.owners(library, "/gone/metadata.cbz") == nil)
        #expect(Self.owners(library, "/gone/target") == nil)
    }
}
