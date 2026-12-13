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

        #expect(try library.context.fetchCount(FetchDescriptor<ItemRecord>()) == 1)
        let anchors = try #require(records.anchorsNow(for: ["/books/a"])["/books/a"])
        #expect(anchors.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors.bookmarkData == Self.bookmarkA)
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
        #expect(await records.bookmarks(sharing: Self.identifier(5)) == [Self.bookmarkA])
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
        #expect(try library.context.fetchCount(FetchDescriptor<ItemRecord>()) == 2)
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
        let context = library.context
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

        let records = library.layouts.records
        #expect(records.migrateIfNeeded() == 2)
        let anchors = records.anchorsNow(for: ["/books/a", "/books/z"])
        #expect(anchors["/books/a"]?.fileNodeIdentifier == Self.identifier(1))
        #expect(anchors["/books/a"]?.bookmarkData == Self.bookmarkA)
        #expect(anchors["/books/z"]?.bookmarkData == nil)
        #expect(records.migrateIfNeeded() == 0)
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
        records.save()

        var moves: [String: String] = [:]
        for index in 0..<count where index.isMultiple(of: 2) { moves["/books/\(index)"] = "/moved/\(index)" }
        records.rekey(moves)
        records.keep(Set((0..<count).filter { $0 < count / 2 }.map { "/books/\($0)" } + moves.values), owner: .collection)
        records.save()

        #expect(try library.context.fetchCount(FetchDescriptor<ItemRecord>()) == count / 2 + count / 4)
        #expect(records.keysNow(sharing: Self.identifier(4)) == ["/moved/4"])
        #expect(records.keysNow(sharing: Self.identifier(Int64(count - 1))).isEmpty)
    }
}
