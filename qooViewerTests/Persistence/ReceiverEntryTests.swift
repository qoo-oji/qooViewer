import Combine
import Foundation
import Testing

@testable import qooViewer

/// 表 E の受け手を、**知らせから**確かめる(2026-12-08、保存データの読み書きの共通化の段 5g ―― 仕様 docs/plans/db-access-spec-2026-12-07.md の表 E、
/// 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g1・g5)。以前のテストは書き手の側(知らせを出したこと)だけを見るか、受け手の
/// 関数を直に呼んでいた。
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。知らせはアプリで 1 つの通知センターに出るので、パスはテストごとに分ける。
@MainActor
struct ReceiverEntryTests {
    // MARK: - 表 E の S8(`.bookMetadataDidChange`)

    @Test("表 E の S8: メタデータ生成は、メタデータの窓口が出した知らせ(.bookMetadataDidChange・.bookMetadataUnlockedRowsRelocated)で回り直し、ほかの持ち主の知らせでは回らない")
    func theGeneratorRerunsOnMetadataNotices() async throws {
        let library = try InMemoryLibrary(label: "receiver-generator-s8")
        defer { library.close() }
        let generator = library.makeMetadataGenerator(books: ["/架空/receiver-generator-s8/[架空工房] 月の庭 1.zip"])
        generator.start()
        defer { generator.stop() }
        #expect(await eventuallyHere { generator.hasCompletedRun })
        await generator.settle()
        let afterFirst = generator.completedRunCount

        // 受けるのはこのメタデータの窓口が出した知らせだけ(ほかの持ち主の知らせでは回らない)。最初の回の直後、まだ何も書いていない所で
        // 確かめる ―― 前の書き込みが頼んだ回が遅れて来ると、回らないことの確かめが誤って落ちる(段 5g のレビュー R5g-6)。
        NotificationCenter.default.post(name: .bookMetadataDidChange, object: nil)
        // 待ち: 起きないこと(回り直しのまとめの間隔 300 ms を十分に過ぎるまで。誤って通ることはあっても誤って落ちはしない)
        try? await Task.sleep(for: .milliseconds(800))
        #expect(generator.completedRunCount == afterFirst, "ほかの持ち主の知らせで回り直した")

        // ほかの所(インスペクタ・保存データの読み込み)がメタデータを書いた。生成には知らせだけが届く。
        library.metadata.upsertAll([.init(bookID: "/架空/receiver-generator-s8/外.zip", values: BookMetadataValues(title: "外の題"), state: .locked)])
        #expect(await eventuallyHere { generator.completedRunCount > afterFirst }, ".bookMetadataDidChange で回り直さない")

        // ロックしていない行を付け替えた知らせ(書き手の側は ExternalMoveTests.relocatedUnlockedRowsAreReparsed)。
        let afterWrite = generator.completedRunCount
        NotificationCenter.default.post(name: .bookMetadataUnlockedRowsRelocated, object: library.metadata)
        #expect(await eventuallyHere { generator.completedRunCount > afterWrite }, ".bookMetadataUnlockedRowsRelocated で回り直さない")
    }

    @Test("表 E の S8: サイドパネルの木は、メタデータが変わった知らせで本の行の名前(タイトル)を作り直す")
    func theSidePanelTreeRetitlesOnMetadataNotices() async throws {
        let library = try InMemoryLibrary(label: "receiver-side-panel-s8")
        defer { library.close() }
        let temporary = try TemporaryDirectory("receiver-side-panel-s8")
        let folder = temporary.file("book-folder")
        try FixtureFolder.make(at: folder, pages: [.init("001.png", number: 1)])
        let shelf = try #require(library.collections.libraries.first)
        let item = try #require(CollectionStore.makePendingItem(for: folder))
        let collection = try #require(library.collections.createCollection(name: "棚", inLibraryID: shelf.id, items: [item]))
        let bookID = try #require(library.collections.items(inCollectionID: collection.id).first?.bookID)

        let model = SidePanelLibraryTreeModel()
        model.attach(to: library.collections, inputs: SidePanelLibraryTreeModel.Inputs(
            expandedLibraryIDs: [shelf.id], expandedCollectionIDs: [collection.id],
            collectionSort: .nameAscending, itemSort: .nameAscending, captionStyle: .title,
            language: Locale(identifier: "en"), rulesHash: ""))
        #expect(model.rows.last?.title != "メタデータの題")
        // コレクションの実体の確かめ(場所・日付の控えが変わると木を作り直す)を終わらせ、作り直しの間隔も空ける ―― ほかの契機の作り直しが
        // メタデータを読んでしまうと、知らせの購読が無くても通ってしまう(2026-12-08、購読を外して通ったのを見て足した)。
        await library.collections.settleExistenceRefresh()
        // 待ち: 間隔(上の確かめが頼んだ作り直しが済み、次の作り直しが間隔に縛られない所まで)
        try? await Task.sleep(for: SidePanelLibraryTreeModel.minimumRebuildInterval + .milliseconds(100))
        #expect(model.rows.last?.title != "メタデータの題")

        library.metadata.upsertAll([.init(bookID: bookID, values: BookMetadataValues(title: "メタデータの題"), state: .locked)])
        #expect(await eventuallyHere { model.rows.last?.title == "メタデータの題" }, "メタデータの知らせで本の行の名前を作り直さない")
    }

    // MARK: - 表 E の K7(メニューバー)

    @Test("表 E の K7: メニューバーの描き直し(MenuBarMenuRefresher)は、割り当て(KeyBindingStore)と履歴(RecentFilesStore)の変化で revision を進める")
    func theMenuBarRefreshesOnBindingAndHistoryChanges() async throws {
        let harness = try AppStoresHarness(label: "receiver-menu-bar-k7")
        defer { harness.close() }
        let refresher = MenuBarMenuRefresher(observing: harness.stores)

        let beforeBinding = refresher.revision
        let step = harness.stores.keyBindingStore.scrollStep(in: .fitToScreen)
        harness.stores.keyBindingStore.setScrollStep(step + 10, in: .fitToScreen)
        #expect(await eventuallyHere { refresher.revision != beforeBinding }, "割り当ての変化でメニューバーを描き直さない")

        let beforeHistory = refresher.revision
        let book = harness.temporary.file("receiver-menu-bar-k7.zip")
        try Data("x".utf8).write(to: book)
        await harness.stores.recentFiles.recordInBackground(url: book).value
        #expect(!harness.stores.recentFiles.entries.isEmpty, "前提: 履歴に書いた")
        #expect(await eventuallyHere { refresher.revision != beforeHistory }, "履歴の変化でメニューバーを描き直さない")
    }

    // MARK: - 表 E の S1・S3〜S7・S9(`.booksDidRelocate`)のメタデータの編集ウインドウ

    @Test("表 E の S1・S3〜S7・S9: メタデータの編集ウインドウは、付け替えの知らせ(.booksDidRelocate)を受けて、一覧を作り直さずに選択を移った先の本へ移す")
    func theEditorWindowFollowsARelocationNotice() async throws {
        let library = try InMemoryLibrary(label: "receiver-editor-relocation")
        defer { library.close() }
        let suite = PreferencesSuite(label: "receiver-editor-relocation")
        defer { withExtendedLifetime(suite) {} }
        let old = "/架空/receiver-editor-relocation/[架空工房] 月の庭 1.zip"
        let new = "/架空/receiver-editor-relocation/移した先/[架空工房] 月の庭 1.zip"
        let generator = library.makeMetadataGenerator(books: [old])
        generator.start()
        let model = MetadataEditorModel(
            metadataStore: library.metadata, rulesStore: library.metadataRules,
            stores: .init(savedData: library.savedData, folderAccess: FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults),
                          generator: generator),
            preferences: library.preferences, fileSystemChanges: FileSystemChangeCenter(),
            rulesPicked: MetadataRulesPicked())
        defer {
            model.close()
            generator.stop()
        }
        await model.open()
        let workspace = try #require(model.workspace)
        #expect(workspace.row(old) != nil)
        workspace.selection = [old]

        // アプリの中の移動と同じ順: 付け替え役がストア(とメタデータ生成)を書き換えてから、付け替えの知らせを出す。
        let change = FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))])
        library.metadata.applyBookRelocation(BookRelocationPlan(bookIDs: [old: new], directoryBookIDs: []))
        generator.relocate(using: change)
        BookRelocationNotice.post(change)
        // 知らせが届かなければ、行が消えたのを見て一覧を作り直し(`scheduleReopen`)、選択を失う ―― 下の 2 つで見分ける。

        #expect(await eventuallyHere { workspace.row(new) != nil && workspace.row(old) == nil }, "移った先の本を並べない")
        #expect(workspace.selection == [new], "選択を移った先へ移さない")
        #expect(model.workspace === workspace, "付け替えの知らせで一覧を作り直した")
    }
}
