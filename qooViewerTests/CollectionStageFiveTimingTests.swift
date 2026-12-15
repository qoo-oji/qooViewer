import Foundation
import SwiftData
import Testing
@testable import qooViewer

/// 段 5 の「速さの確かめ方」の数(前の数は HEAD 38446019 の作業ツリーで同じテストを流して取った ―― 計画 docs/plans/db-commonization-plan-2026-12-14.md「段 5 の中身」)。
/// 結果はテストの添付(計画「速さの確かめ方」。CI では xcresult に残る)と、手元で読むための標準出力の `S5TIMING` の行。
/// 同じ 3 つの測り方を、段 5 の実装の中で後の数として取り直す。時間は合否にしない(テストは時間を待たない・時間で落とさない決まり。消す時間は同じ形でも 2〜30 秒に散る)。
@MainActor
@Suite(.serialized)
struct CollectionStageFiveTimingTests {
    /// 測った数を添付と標準出力に出す。
    private static func report(_ line: String) {
        Attachment.record(Data(("S5TIMING " + line).utf8), named: "S5TIMING.txt")
        print("S5TIMING " + line)
    }

    private static func pending(_ count: Int, prefix: String) -> [CollectionStore.PendingItem] {
        (0..<count).map {
            CollectionStore.PendingItem(
                url: URL(filePath: "/s5-books/\(prefix)/\($0).cbz"), bookmarkData: Data(), title: "題 \($0)", identifier: nil
            )
        }
    }

    /// 1: 1 万冊を 1 つのコレクションへまとめて足す・まとめて外す・足し直す・コレクションごと消す。
    @Test func tenThousandBooksBulk() throws {
        let library = try InMemoryLibrary(label: "s5-bulk")
        defer { library.close() }
        let store = library.collections
        let group = try #require(store.libraries.first)
        let clock = ContinuousClock()
        var collection: CollectionRow?
        let create = clock.measure {
            collection = store.createCollection(name: "c", in: group, items: Self.pending(10_000, prefix: "a"))
        }
        let made = try #require(collection)
        #expect(store.items(in: made).count == 10_000)
        let items = store.items(in: made, sort: .nameAscending)
        let remove = clock.measure { store.remove(items) }
        #expect(store.items(in: made).isEmpty)
        let add = clock.measure { _ = store.add(Self.pending(10_000, prefix: "b"), to: made) }
        #expect(store.items(in: made).count == 10_000)
        let delete = clock.measure { store.delete(made) }
        Self.report("bulk10k: create+add \(create), remove \(remove), add \(add), deleteCollection \(delete)")
    }

    /// 2: 3,000 冊のコレクションの中の一覧を引く(1 回目は控えを作る、2 回目は控えを返す)。
    @Test func threeThousandBookList() throws {
        let library = try InMemoryLibrary(label: "s5-list")
        defer { library.close() }
        let store = library.collections
        let group = try #require(store.libraries.first)
        let made = try #require(store.createCollection(name: "c", in: group, items: Self.pending(3_000, prefix: "l")))
        let clock = ContinuousClock()
        var count = 0
        let first = clock.measure { count = store.items(in: made, sort: .nameAscending).count }
        let second = clock.measure { count = store.items(in: made, sort: .nameAscending).count }
        #expect(count == 3_000)
        Self.report("list3000: first \(first), second \(second)")
    }

    /// 3: 起動の流れ(1 万冊・100 コレクション・3 グループ)。ディスクのストアを開き直し、計画の「メインの重さ」の A1 の順に呼ぶ:
    /// CollectionStore の init(reload と scheduleExistenceRefresh の取得)→ 表紙と札の掃除 → knownBookIDs → adoptLegacyAutoFolderVolumes。
    @Test func launchFlow() throws {
        let disk = try DisposableStore("s5-launch")
        do {
            let container = try disk.openCurrent()
            let context = container.mainContext
            var collectionIndex = 0
            for g in 0..<3 {
                let group = BookLibrary(name: "g\(g)", sortOrder: g, usesDefaultName: g == 0)
                context.insert(group)
                let perGroup = g < 1 ? 34 : 33
                for _ in 0..<perGroup {
                    let collection = BookCollection(name: "c\(collectionIndex)", library: group)
                    context.insert(collection)
                    var items: [CollectionItem] = []
                    for i in 0..<100 {
                        let item = CollectionItem(
                            bookID: "/s5-books/\(collectionIndex)/\(i).cbz", title: "題 \(i)", collection: nil, sortOrder: i
                        )
                        context.insert(item)
                        items.append(item)
                    }
                    collection.items.append(contentsOf: items)
                    collectionIndex += 1
                }
            }
            try context.save()
        }
        let container = try disk.openCurrent()
        let context = container.mainContext
        let rulesLease = TestDefaultsPool.checkout()
        let rows = Records(modelContext: context)
        let metadata = BookMetadataStore(modelContext: context, rows: rows)
        let rules = MetadataRulesStore(url: disk.file("settings.json"), legacyDefaults: rulesLease.defaults)
        let covers = CollectionCoverStore(directory: disk.file("covers"))
        let tiles = CollectionTileImageStore(coverStore: covers, directory: disk.file("tiles"))
        let resolver = BookTitleResolver(metadataStore: metadata, rulesStore: rules)
        let clock = ContinuousClock()
        var store: CollectionStore?
        let initTime = clock.measure {
            store = CollectionStore(modelContext: context, rows: rows, coverStore: covers, tileStore: tiles, titleResolver: resolver)
        }
        let collections = try #require(store)
        let sweeps = clock.measure {
            collections.sweepOrphanedCovers()
            collections.sweepOrphanedTileImages()
        }
        var known = 0
        let knownTime = clock.measure { known = collections.knownBookIDs.count }
        let adopt = clock.measure { collections.adoptLegacyAutoFolderVolumes() }
        #expect(known == 10_000)
        Self.report("launch10k: init \(initTime), sweeps \(sweeps), knownBookIDs \(knownTime), adoptLegacy \(adopt), "
              + "total \(initTime + sweeps + knownTime + adopt)")
        collections.releaseResources()
        rulesLease.release()
    }

}
