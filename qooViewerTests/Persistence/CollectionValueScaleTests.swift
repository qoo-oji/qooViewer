import Foundation
import Testing

@testable import qooViewer

/// コレクションの窓口が値を返すようにしたこと(2026-12-08、保存データの読み書きの共通化の段 5e-I ―― レビュー R5eI-1・2、利用者の決定「重さは測る」)で、
/// 何千冊のコレクションの描き直しが冊数ぶんの仕事をしないこと。本の値を作った回数(`CollectionStore.itemValueBuildCount` ―― 行の属性を読む仕事)を数えて
/// 確かめ、かかった時間は記録に残す(CI の速さは揃わないので、時間では落とさない ―― `FileIdentityScaleTests` と同じ形)。
@MainActor
struct CollectionValueScaleTests {
    private static let count = 3000

    private func record(_ label: String, _ start: ContinuousClock.Instant) {
        let elapsed = ContinuousClock.now - start
        print("CollectionValueScale \(label): \(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) ms for \(Self.count)")
    }

    private func makeCollection(_ library: InMemoryLibrary, _ temporary: TemporaryDirectory) async throws -> BookCollectionValue {
        var urls: [URL] = []
        for index in 0..<Self.count {
            let url = temporary.file(String(format: "b%05d.cbz", index))
            try Data("x".utf8).write(to: url)
            urls.append(url)
        }
        let pending = await CollectionStore.makePendingItems(for: urls)
        let target = try #require(library.collections.libraries.first)
        return try #require(library.collections.createCollection(name: "Many", inLibraryID: target.id, items: pending))
    }

    @Test("段 5e-I: 表紙の結果の後の描き直し(本の一覧を 4 回・札の先頭・サイドパネルの木の並び)は、本の値を作り直さない。値は新しい")
    func redrawingAfterACoverResultBuildsNoValues() async throws {
        let library = try InMemoryLibrary(label: "collection-value-scale-redraw")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-scale-redraw")
        let collection = try await makeCollection(library, temporary)
        let store = library.collections
        // 最初の描き直し(控えを作る ―― 冊数ぶん値を作るのはここで 1 回)。
        var start = ContinuousClock.now
        let first = store.items(inCollectionID: collection.id, sort: .nameAscending, matching: nil)
        _ = store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: 6)
        record("first redraw", start)
        #expect(first.count == Self.count)
        let target = try #require(first.first)

        store.setCoverReady(aspect: 1.5, forItemID: target.id)
        let built = store.itemValueBuildCount
        start = ContinuousClock.now
        // コレクションの中の本体は 1 回の評価で 3〜4 回引く(見出し・変化の検知・格子・件数)。札は先頭の数冊。
        var last: [CollectionItemValue] = []
        for _ in 0..<4 { last = store.items(inCollectionID: collection.id, sort: .nameAscending, matching: nil) }
        let tile = store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: 6)
        // サイドパネルの木が開いたコレクションに引く並び(`SidePanelLibraryTreeModel.makeRows` と同じ引き方)。
        let tree = store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: .max)
        record("redraw after a cover result", start)
        #expect(store.itemValueBuildCount == built, "表紙の結果の後に本の値を作り直した")
        #expect(last.first?.coverState == .ready)
        #expect(tile.first?.coverState == .ready)
        #expect(tree.first?.coverState == .ready)
    }

    @Test("段 5e-I: 自動登録の走査・読み込みが見る本のパスは、本の値を作らない。取り消しの絞り込みはコレクションごとに 1 回引く")
    func narrowAccessorsBuildNoValues() async throws {
        let library = try InMemoryLibrary(label: "collection-value-scale-narrow")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-scale-narrow")
        let collection = try await makeCollection(library, temporary)
        let store = library.collections
        let built = store.itemValueBuildCount
        var start = ContinuousClock.now
        #expect(store.bookIDs(inCollectionID: collection.id).count == Self.count)
        record("bookIDs", start)
        #expect(store.itemValueBuildCount == built, "本のパスだけを見るのに本の値を作った")

        // 取り消しの積み場所の無い「外す」で何千冊を外す(同期しているかの絞り込みを含む)。
        let all = store.items(inCollectionID: collection.id, sort: .nameAscending)
        start = ContinuousClock.now
        DataUndoStack.removeItems(all, in: store, recordingOn: nil)
        record("removeItems (filter + remove)", start)
        #expect(store.itemCount(inCollectionID: collection.id) == 0)
    }

    @Test("段 5f: 何千冊のコレクションを作り、実体を確かめても、同定の記録の値を作らない(登録は値を返さない)")
    func registeringManyBooksBuildsNoRecordValues() async throws {
        let library = try InMemoryLibrary(label: "collection-value-scale-records")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-scale-records")
        let built = library.fileRecords.recordValueBuildCount
        var start = ContinuousClock.now
        let collection = try await makeCollection(library, temporary)
        record("makeCollection (files, pending items, create ― registers each book)", start)
        #expect(library.collections.itemCount(inCollectionID: collection.id) == Self.count)
        #expect(library.fileRecords.recordValueBuildCount == built, "登録のたびに記録の値を作った")
        start = ContinuousClock.now
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()
        record("existence refresh", start)
        #expect(library.fileRecords.recordValueBuildCount == built, "確かめで記録の値を作った")
    }
}

