import Combine
import Foundation
import Testing

@testable import qooViewer

/// サイドパネルのライブラリのツリーの値の写し(ViewModels/SidePanelLibraryTreeModel.swift。2026-10-04 の監査 §2-4・SP-9)。
///
/// - ツリーは CollectionStore を購読せず、この写しから描く。表紙の抽出のように行の見た目に関わらない変化では publish しない
/// - 本の行の名前は、ホームのカバーの下の文字の設定(「表示しない」なら並び順)に揃える
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct SidePanelLibraryTreeModelTests {
    private func makeBookFolder(_ temporary: TemporaryDirectory, named name: String) throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.jpg", number: 1)])
        return directory
    }

    /// 写しの作り直しは 1 ランループ待ってから。時間ではなく条件で待つ。
    private func waitUntil(_ condition: () -> Bool) async {
        if !(await eventuallyHere(condition)) { Issue.record("条件が満たされない") }
    }

    /// 次のメインの周回に予約された作り直しを走らせる。
    private func settle() async {
        for _ in 0..<5 {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
    }

    private func inputs(
        libraries: Set<UUID> = [], collections: Set<UUID> = [], itemSort: ItemSortOption = .nameAscending,
        caption: CollectionCoverCaptionStyle = .none
    ) -> SidePanelLibraryTreeModel.Inputs {
        SidePanelLibraryTreeModel.Inputs(
            expandedLibraryIDs: libraries, expandedCollectionIDs: collections,
            collectionSort: .nameAscending, itemSort: itemSort, captionStyle: caption,
            language: Locale(identifier: "en"), rulesHash: ""
        )
    }

    @Test("開いた行だけを並べ、表紙の状態の変化では publish しない。本が増えたら作り直す")
    func theTreeIsAValueCopyThatIgnoresCoverChanges() async throws {
        let library = try InMemoryLibrary(label: "side-panel-tree")
        defer { library.close() }
        let temporary = try TemporaryDirectory("side-panel-tree")
        let shelf = try #require(library.collections.libraries.first)
        let first = try #require(CollectionStore.makePendingItem(for: try makeBookFolder(temporary, named: "b-book")))
        let second = try #require(CollectionStore.makePendingItem(for: try makeBookFolder(temporary, named: "a-book")))
        let collection = try #require(library.collections.createCollection(name: "Shelf", in: shelf, items: [first, second]))

        let model = SidePanelLibraryTreeModel()
        model.attach(to: library.collections, inputs: inputs())
        // 閉じている間はライブラリの行だけ。
        #expect(model.rows.map(\.objectID) == [shelf.id])

        model.update(inputs(libraries: [shelf.id], collections: [collection.id]))
        #expect(model.rows.map(\.depth) == [0, 1, 2, 2])
        #expect(model.rows.suffix(2).map(\.title) == ["a-book", "b-book"])

        // 表紙の抽出の結果(1 枚ごとに知らせが来る)では、作り直しもしない(2026-10-05 の監査 A7-1)。
        // 本の所在の確かめ(裏で読む)が初めて届くときの作り直しは、数え始める前に済ませる。
        await library.collections.settleExistenceRefresh()
        await settle()
        let rebuildsBefore = model.rebuildCount
        for item in library.collections.items(in: collection) {
            library.collections.setCoverStatus(.ready, aspect: 1.5, for: item)
            library.collections.setCoverReady(aspect: 1.5, for: item)
            await settle()
        }
        #expect(model.rebuildCount == rebuildsBefore)

        let third = try #require(CollectionStore.makePendingItem(for: try makeBookFolder(temporary, named: "c-book")))
        _ = library.collections.add([third], to: collection)
        await waitUntil { model.rows.count == 5 }
        #expect(model.rows.last?.title == "c-book")
    }

    @Test("本の行の名前はカバーの下の文字の設定に従い、「表示しない」のときは並び順に合わせる(2026-10-04 の監査 SP-9)")
    func bookNamesFollowTheCaptionSetting() {
        #expect(SidePanelLibraryTreeModel.showsMetadataTitle(captionStyle: .title, itemSort: .nameAscending))
        #expect(!SidePanelLibraryTreeModel.showsMetadataTitle(captionStyle: .fileName, itemSort: .titleAscending))
        #expect(SidePanelLibraryTreeModel.showsMetadataTitle(captionStyle: .none, itemSort: .titleDescending))
        #expect(!SidePanelLibraryTreeModel.showsMetadataTitle(captionStyle: .none, itemSort: .dateAddedAscending))
    }
}
