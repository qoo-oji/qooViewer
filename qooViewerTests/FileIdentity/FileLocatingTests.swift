import AppKit
import Combine
import Foundation
import Testing

@testable import qooViewer

/// 「場所を指定…」(計画 docs/plans/file-identity-plan-2026-12-06.md §6 = 段 4。仕様 §6)。パネル・問い合わせは
/// `SheetScripting.$responder` で答える。付け替えはアプリの中の移動と同じ知らせの道(`AppStoresHarness` の箱)を通る。
@MainActor
struct FileLocatingTests {
    private func write(_ url: URL) throws {
        try Data("x".utf8).write(to: url)
    }

    /// 本を棚から別のフォルダへ「写して消す」(番号が変わるので、記録のブックマークでは追えない ―― 別のボリュームへ移したのと同じ形)。
    private func moveWithoutTrail(_ book: URL, to destination: URL) throws {
        try FileManager.default.copyItem(at: book, to: destination)
        try FileManager.default.removeItem(at: book)
    }

    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? url.path
    }

    private struct Fixture {
        let harness: AppStoresHarness
        let shelf: URL
        let elsewhere: URL
        let collection: BookCollectionValue
        var stores: AppStores { harness.stores }

        func locating() -> FileLocating {
            FileLocating(fileRecords: stores.fileRecords, collectionStore: stores.collectionStore, undo: nil,
                         locale: Locale(identifier: "en"))
        }
    }

    /// 棚の本(名前の並び)を 1 つのコレクションに入れ、確かめを済ませる。
    private func makeFixture(_ label: String, books: [String]) async throws -> Fixture {
        let harness = try AppStoresHarness(label: label)
        let shelf = try harness.temporary.directory("shelf")
        let elsewhere = try harness.temporary.directory("elsewhere")
        var pending: [CollectionStore.PendingItem] = []
        for name in books {
            let url = shelf.appendingPathComponent(name)
            try write(url)
            pending.append(try #require(CollectionStore.makePendingItem(for: url)))
        }
        let group = try #require(harness.stores.collectionStore.libraries.first)
        let collection = try #require(harness.stores.collectionStore.createCollection(name: "Series", inLibraryID: group.id, items: pending))
        await harness.stores.collectionStore.settleExistenceRefresh()
        return Fixture(harness: harness, shelf: shelf, elsewhere: elsewhere, collection: collection)
    }

    private func judge(_ fixture: Fixture) async {
        fixture.stores.collectionStore.scheduleExistenceRefresh()
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    /// 「場所を指定…」を答えつきで走らせ、付け替えの知らせが受け手へ届いて当たり終えるまで待つ(畳んだ後に付け替えの仕事が閉じた
    /// 保存データを読まないように ―― 知らせはまとめる間隔の後に届く)。
    private func locate(
        _ fixture: Fixture, _ locating: FileLocating, bookID: String, name: String, replies: [ScriptedSheetResponder.Reply]
    ) async -> (FileLocating.Outcome, ScriptedSheetResponder) {
        let responder = ScriptedSheetResponder(replies: replies)
        let delivered = OneShotSignal()
        let subscription = fixture.harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        let outcome = await SheetScripting.$responder.withValue(responder) {
            await locating.locate(bookID: bookID, name: name)
        }
        if case .relocated = outcome {
            _ = await delivered.wait()
            await fixture.stores.lastFileSystemChangeHandling?.value
        }
        return (outcome, responder)
    }

    @Test("見つからない本に新しい場所を指すと、コレクションの行と同定の記録が付け替わる")
    func locatingMovesTheRowAndTheRecord() async throws {
        let fixture = try await makeFixture("locate-one", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first?.bookID)
        // 本ごとの保存データも付いていく(網羅表 B3 の S4 ―― 「場所を指定…」は外での移動と同じ知らせで保存データを運ぶ)。
        #expect(fixture.stores.bookmarkStore.addBookmark(bookID: old, pageIndex: 0, name: "p1"))
        let moved = fixture.elsewhere.appendingPathComponent("volume.cbz")
        try moveWithoutTrail(fixture.shelf.appendingPathComponent("volume.cbz"), to: moved)
        await judge(fixture)
        #expect(fixture.stores.fileRecords.statusByPath[old] == .missing)
        // 見つからない本の行には「場所を指定…」が出る(共通の扱い FileJudgement.Status.offersLocating)。
        #expect(fixture.stores.collectionStore.missingBookSweep().books.map(\.offersLocating) == [true])
        #expect(fixture.stores.fileRecords.offersLocating(forMissingPath: old))

        let (outcome, responder) = await locate(
            fixture, fixture.locating(), bookID: old, name: "volume", replies: [.choose([moved])])

        #expect(outcome.relocatedCount == 1)
        // パネルの文言と、初期位置(在るいちばん近い上のフォルダ = 棚)。
        let panel = try #require(responder.presentations.first)
        #expect(panel.kind == .openPanel)
        #expect(panel.messageText == "Choose the new location of “volume”.")
        #expect(panel.directoryURL.map(canonical) == canonical(fixture.shelf))
        let destination = canonical(moved)
        #expect(await eventuallyHere { fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).map(\.bookID) == [destination] })
        await fixture.stores.lastFileSystemChangeHandling?.value
        #expect(fixture.stores.fileRecords.record(forPath: destination) != nil)
        #expect(fixture.stores.fileRecords.record(forPath: old) == nil)
        #expect(await eventuallyHere { fixture.stores.bookmarkStore.bookmarks(forBookID: destination).count == 1 })
        #expect(fixture.stores.bookmarkStore.bookmarks(forBookID: old).isEmpty)
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    @Test("同じフォルダに在った見つからない本が新しいフォルダに同じ名前で在れば 1 回尋ね、「変更」でまとめて付け替える")
    func otherMissingBooksAreOfferedOnce() async throws {
        let fixture = try await makeFixture("locate-others", books: ["01.cbz", "02.cbz", "03.cbz"])
        defer { fixture.harness.close() }
        // 01 と 02 は新しいフォルダへ、03 はどこにも無い。
        for name in ["01.cbz", "02.cbz"] {
            try moveWithoutTrail(fixture.shelf.appendingPathComponent(name), to: fixture.elsewhere.appendingPathComponent(name))
        }
        try FileManager.default.removeItem(at: fixture.shelf.appendingPathComponent("03.cbz"))
        await judge(fixture)
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first { $0.bookID.hasSuffix("01.cbz") }?.bookID)

        let (outcome, responder) = await locate(
            fixture, fixture.locating(), bookID: old, name: "01", replies: [
            .choose([fixture.elsewhere.appendingPathComponent("01.cbz")]), .response(.OK),
        ])

        #expect(outcome.relocatedCount == 2)
        // 一覧が行を消すのに使う元のパスは、一緒に付け替えた本も含む(2026-12-06 の実機確認)。
        #expect(outcome.relocatedFromPaths.count == 2)
        #expect(outcome.relocatedFromPaths.contains(old))
        #expect(responder.presentations.map(\.kind) == [.openPanel, .sheetWindow])
        #expect(responder.presentations.last?.messageText == "Change the location of 1 other book to “elsewhere” too?")
        let elsewhere = canonical(fixture.elsewhere)
        #expect(await eventuallyHere {
            fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).filter { $0.bookID.hasPrefix(elsewhere + "/") }.count == 2
        })
        // 新しいフォルダに無い本は付け替えない。
        #expect(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).contains { $0.bookID.hasSuffix("/shelf/03.cbz") })
        await fixture.stores.lastFileSystemChangeHandling?.value
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    @Test("「ほかの本」には、ブックマークを作れた(開ける)本だけを並べる。作れなかった本は付け替えない")
    func otherBooksWithoutABookmarkAreLeftOut() async throws {
        let fixture = try await makeFixture("locate-others-no-bookmark", books: ["01.cbz", "02.cbz", "03.cbz"])
        defer { fixture.harness.close() }
        for name in ["01.cbz", "02.cbz", "03.cbz"] {
            try moveWithoutTrail(fixture.shelf.appendingPathComponent(name), to: fixture.elsewhere.appendingPathComponent(name))
        }
        await judge(fixture)
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first { $0.bookID.hasSuffix("01.cbz") }?.bookID)
        // 03 は許可の外にある(ブックマークを作れない)ものとして確かめる。
        var locating = fixture.locating()
        locating.inspectOther = { url in
            guard case .accepted(var facts) = FileRegistration.inspect(url, makesBookmark: true) else { return .notFound }
            if url.lastPathComponent == "03.cbz" { facts.bookmark = nil }
            return .accepted(facts)
        }

        let (outcome, responder) = await locate(
            fixture, locating, bookID: old, name: "01", replies: [
            .choose([fixture.elsewhere.appendingPathComponent("01.cbz")]), .response(.OK),
        ])

        #expect(outcome.relocatedCount == 2)
        #expect(responder.presentations.last?.messageText == "Change the location of 1 other book to “elsewhere” too?")
        await fixture.stores.lastFileSystemChangeHandling?.value
        #expect(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).contains { $0.bookID.hasSuffix("/shelf/03.cbz") }, "開けない本を付け替えた")
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    @Test("「ほかの本も」を取り消すと、指した 1 冊だけを付け替える")
    func decliningOthersMovesOnlyTheChosenBook() async throws {
        let fixture = try await makeFixture("locate-others-declined", books: ["01.cbz", "02.cbz"])
        defer { fixture.harness.close() }
        for name in ["01.cbz", "02.cbz"] {
            try moveWithoutTrail(fixture.shelf.appendingPathComponent(name), to: fixture.elsewhere.appendingPathComponent(name))
        }
        await judge(fixture)
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first { $0.bookID.hasSuffix("01.cbz") }?.bookID)

        let (outcome, _) = await locate(
            fixture, fixture.locating(), bookID: old, name: "01", replies: [
            .choose([fixture.elsewhere.appendingPathComponent("01.cbz")]), .response(.cancel),
        ])

        #expect(outcome.relocatedCount == 1)
        let destination = canonical(fixture.elsewhere.appendingPathComponent("01.cbz"))
        #expect(await eventuallyHere { fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).contains { $0.bookID == destination } })
        #expect(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).contains { $0.bookID.hasSuffix("/shelf/02.cbz") })
        await fixture.stores.lastFileSystemChangeHandling?.value
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    @Test("ゴミ箱の中の物は理由を添えて断り、何も付け替えない。パネルを取り消せば何もしない")
    func trashAndCancelChangeNothing() async throws {
        let fixture = try await makeFixture("locate-refuse", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first?.bookID)
        let trashed = try fixture.harness.temporary.directory(".Trashes/501").appendingPathComponent("volume.cbz")
        try moveWithoutTrail(fixture.shelf.appendingPathComponent("volume.cbz"), to: trashed)
        await judge(fixture)
        let locating = fixture.locating()
        // ゴミ箱の中の本には「場所を指定…」を出さない(戻せば判定が付いていく)。ここはブックマークで追えないので「見つからない」の
        // ままの本で、断る経路だけを確かめる。
        #expect(fixture.stores.fileRecords.statusByPath[old] == .missing)

        let refusing = ScriptedSheetResponder(replies: [.choose([trashed]), .button(0)])
        let refused = await SheetScripting.$responder.withValue(refusing) {
            await locating.locate(bookID: old, name: "volume")
        }
        #expect(refused == .refused)
        #expect(refusing.presentations.last?.kind == .alert)
        #expect(refusing.presentations.last?.messageText == "“volume.cbz” can’t be used because it’s in the Trash.")

        let cancelling = ScriptedSheetResponder(replies: [.cancel])
        let cancelled = await SheetScripting.$responder.withValue(cancelling) {
            await locating.locate(bookID: old, name: "volume")
        }
        #expect(cancelled == .cancelled)
        #expect(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).map(\.bookID) == [old])
    }

    @Test("フォルダの本に本でないフォルダ(棚)を指すと、理由を添えて断り、何も付け替えない(次の起動の掃除で保存データが消えないように。PR #5 のレビュー)")
    func folderBookRefusesANonBookFolder() async throws {
        let fixture = try await makeFixture("locate-nonbook", books: ["other.cbz"])
        defer { fixture.harness.close() }
        let book = fixture.shelf.appendingPathComponent("folder-book", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        try write(book.appendingPathComponent("001.jpg"))
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        _ = fixture.stores.collectionStore.add([pending], toCollectionID: fixture.collection.id)
        await fixture.stores.collectionStore.settleExistenceRefresh()
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).map(\.bookID).first { $0.hasSuffix("/folder-book") })
        try moveWithoutTrail(book, to: fixture.elsewhere.appendingPathComponent("folder-book", isDirectory: true))
        // 本のファイルが並んだ棚(`BookExistenceProbe.isNonBookFolder` が「本でない」と言い切る形)。
        let rack = fixture.elsewhere.appendingPathComponent("rack", isDirectory: true)
        try FileManager.default.createDirectory(at: rack, withIntermediateDirectories: true)
        try write(rack.appendingPathComponent("volume.cbz"))
        await judge(fixture)
        #expect(fixture.stores.fileRecords.statusByPath[old] == .missing)

        let (outcome, responder) = await locate(
            fixture, fixture.locating(), bookID: old, name: "folder-book", replies: [.choose([rack]), .button(0)])

        #expect(outcome == .refused)
        #expect(responder.presentations.last?.kind == .alert)
        #expect(responder.presentations.last?.messageText == "“rack” can’t be used because it isn’t a book.")
        #expect(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).map(\.bookID).contains(old))
        #expect(fixture.stores.fileRecords.record(forPath: canonical(rack)) == nil)
    }

    @Test("選んだ先の本がすでにコレクションにあれば、付け替えられなかった本を理由つきの一覧で尋ね、「外す」で外す(⌘Z で戻る)")
    func blockedBooksAreOfferedForRemovalWithAReason() async throws {
        let fixture = try await makeFixture("locate-already", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let store = fixture.stores.collectionStore
        let old = try #require(store.items(inCollectionID: fixture.collection.id).first?.bookID)
        let moved = fixture.elsewhere.appendingPathComponent("volume.cbz")
        try moveWithoutTrail(fixture.shelf.appendingPathComponent("volume.cbz"), to: moved)
        // 新しい場所の本は、別にコレクションへ足してある(自動登録フォルダが拾った、など)。
        let group = try #require(store.libraries.first)
        let pickedUp = try #require(CollectionStore.makePendingItem(for: moved))
        _ = try #require(store.createCollection(name: "Picked Up", inLibraryID: group.id, items: [pickedUp]))
        await judge(fixture)

        let undo = DataUndoStack()
        let locating = FileLocating(fileRecords: fixture.stores.fileRecords, collectionStore: store, undo: undo,
                                    locale: Locale(identifier: "en"))
        let (outcome, responder) = await locate(
            fixture, locating, bookID: old, name: "volume", replies: [.choose([moved]), .response(.OK)])

        #expect(outcome.relocatedCount == 1)
        #expect(responder.presentations.map(\.kind) == [.openPanel, .sheetWindow])
        #expect(responder.presentations.last?.messageText == "Remove these books from their collections?")
        #expect(store.items(inCollectionID: fixture.collection.id).isEmpty)
        // 外しても、コレクションは削除しない(名指ししていない)。
        #expect(store.collection(withID: fixture.collection.id) != nil)
        undo.undo()
        #expect(store.items(inCollectionID: fixture.collection.id).map(\.bookID) == [old])
        await fixture.stores.lastFileSystemChangeHandling?.value
        await store.settleExistenceRefresh()
    }

    @Test("コレクション機能が OFF なら、付け替えられなかったコレクションの本は尋ねず、外さない(OFF の間は CollectionItem を引かない)")
    func blockedBooksAreNotOfferedWhileTheLibraryFeatureIsOff() async throws {
        let fixture = try await makeFixture("locate-already-off", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let store = fixture.stores.collectionStore
        let old = try #require(store.items(inCollectionID: fixture.collection.id).first?.bookID)
        let moved = fixture.elsewhere.appendingPathComponent("volume.cbz")
        try moveWithoutTrail(fixture.shelf.appendingPathComponent("volume.cbz"), to: moved)
        let group = try #require(store.libraries.first)
        let pickedUp = try #require(CollectionStore.makePendingItem(for: moved))
        _ = try #require(store.createCollection(name: "Picked Up", inLibraryID: group.id, items: [pickedUp]))
        await judge(fixture)
        store.setLibraryFeatureEnabled(false)
        defer { store.setLibraryFeatureEnabled(true) }

        let locating = FileLocating(fileRecords: fixture.stores.fileRecords, collectionStore: store, undo: DataUndoStack(),
                                    locale: Locale(identifier: "en"))
        let (outcome, responder) = await locate(fixture, locating, bookID: old, name: "volume", replies: [.choose([moved])])

        // 付け替え(保存データを正しく保つ側)は OFF でも流れる。尋ねるのはパネルだけ。
        #expect(outcome.relocatedCount == 1)
        #expect(responder.presentations.map(\.kind) == [.openPanel])
        // 外さない: 行は古いパスのまま残る(ON に戻すと起動時の見つからない本の確認に出る)。
        #expect(store.items(inCollectionID: fixture.collection.id).map(\.bookID) == [old])
        await fixture.stores.lastFileSystemChangeHandling?.value
    }

    @Test("ゴミ箱へ入れた本は一覧で「見つからない」に並ぶが、「場所を指定…」は出さない")
    func trashedBooksAreNotOfferedLocating() async throws {
        let fixture = try await makeFixture("locate-trashed", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first?.bookID)
        // ブックマークが追える形でゴミ箱へ(名前を変えずに移す)。
        let trash = try fixture.harness.temporary.directory(".Trash")
        try FileManager.default.moveItem(at: fixture.shelf.appendingPathComponent("volume.cbz"),
                                         to: trash.appendingPathComponent("volume.cbz"))
        await judge(fixture)
        #expect(fixture.stores.fileRecords.statusByPath[old] == .inTrash)
        #expect(fixture.stores.collectionStore.missingBookSweep().books.map(\.offersLocating) == [false])
        #expect(!fixture.stores.fileRecords.offersLocating(forMissingPath: old))
    }

    @Test("付け替えられなかった本の一覧は、理由とコレクションを本ごとに持つ")
    func alreadyInCollectionSweepCarriesTheReason() async throws {
        let fixture = try await makeFixture("locate-already-sweep", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first?.bookID)
        let sweep = fixture.stores.collectionStore.alreadyInCollectionSweep(bookIDs: [old])
        #expect(sweep.books.map(\.reason) == [.alreadyInCollection])
        #expect(sweep.books.map(\.collectionName) == ["Series"])
        #expect(sweep.books.map(\.wasSynced) == [false])
        #expect(sweep.books.map(\.offersLocating) == [false])
        #expect(sweep.emptiedCollectionIDs.isEmpty)
        #expect(!sweep.includesSynced)
    }

    @Test("同期しているコレクションの本をゴミ箱へ入れただけなら「見つからない項目…」は押せない(一覧と同じ決まり。PR #5 のレビュー)")
    func trashedSyncedBookLeavesNothingToReview() async throws {
        let fixture = try await makeFixture("locate-synced-trash", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let store = fixture.stores.collectionStore
        store.setAutoFolder(await CollectionStore.AutoFolder.prepared(fixture.shelf, registeringIn: nil).folder, forCollectionID: fixture.collection.id)
        store.setAutoFolderSyncs(true, forCollectionID: fixture.collection.id)
        let trash = try fixture.harness.temporary.directory(".Trash")
        try FileManager.default.moveItem(at: fixture.shelf.appendingPathComponent("volume.cbz"),
                                         to: trash.appendingPathComponent("volume.cbz"))
        let old = try #require(store.items(inCollectionID: fixture.collection.id).first?.bookID)
        await judge(fixture)
        #expect(await eventuallyHere { fixture.stores.fileRecords.statusByPath[old] == .inTrash })
        await judge(fixture)

        #expect(store.homeMenuReviewSweep().books.isEmpty)
        #expect(!store.hasItemsToReview)
    }

    @Test("同期を始めてフォルダの外の本が分かったら、「見つからない項目…」の写しも押せるようになる(本の場所が変わらなくても。PR #5 のレビュー)")
    func missingItemsMenuFollowsSyncAttention() async throws {
        let fixture = try await makeFixture("locate-synced-menu", books: ["volume.cbz"])
        defer { fixture.harness.close() }
        let store = fixture.stores.collectionStore
        let directory = fixture.stores.homeMenuDirectory
        #expect(!directory.directory.hasItemsToReview)

        // 空のフォルダと同期させる(棚の本はフォルダの外 = 確認の一覧に並ぶ。本の場所の答えは変わらない)。
        store.setAutoFolder(await CollectionStore.AutoFolder.prepared(fixture.elsewhere, registeringIn: nil).folder, forCollectionID: fixture.collection.id)
        store.setAutoFolderSyncs(true, forCollectionID: fixture.collection.id)
        #expect(await eventuallyHere {
            store.scheduleExistenceRefresh()
            return store.needsSyncAttention(collectionID: fixture.collection.id)
        })
        await store.settleExistenceRefresh()
        #expect(await eventuallyHere { directory.directory.hasItemsToReview })
    }

    @Test("選んだ 1 冊の先へ動くことになる「ほかの本」は並べない(2 冊を 1 つのファイルへ付け替えない。PR #5 のレビュー)")
    func otherBooksNeverShareTheChosenDestination() async throws {
        let fixture = try await makeFixture("locate-others-same-destination", books: ["a.cbz", "b.cbz"])
        defer { fixture.harness.close() }
        // b は新しいフォルダへ、a は消えた。a の新しい場所として、利用者が(間違えて)b を選ぶ。
        try moveWithoutTrail(fixture.shelf.appendingPathComponent("b.cbz"), to: fixture.elsewhere.appendingPathComponent("b.cbz"))
        try FileManager.default.removeItem(at: fixture.shelf.appendingPathComponent("a.cbz"))
        await judge(fixture)
        let old = try #require(fixture.stores.collectionStore.items(inCollectionID: fixture.collection.id).first { $0.bookID.hasSuffix("/a.cbz") }?.bookID)

        let (outcome, responder) = await locate(
            fixture, fixture.locating(), bookID: old, name: "a", replies: [
            .choose([fixture.elsewhere.appendingPathComponent("b.cbz")]), .response(.OK),
        ])

        // 「ほかの 1 冊も…」は尋ねない(b の先は、選んだ 1 冊の先と同じ)。
        #expect(outcome.relocatedCount == 1)
        #expect(!responder.presentations.contains { $0.messageText.contains("other book") }, "同じ先へ動く本を並べた")
        await fixture.stores.lastFileSystemChangeHandling?.value
        await fixture.stores.collectionStore.settleExistenceRefresh()
    }

    @Test("付け替えを止める開いている本は、付け替えの入口と同じ重なりで見る(先のフォルダの中で読んでいる本でも理由を出す。PR #5 のレビュー)")
    func openBooksBlockByOverlapNotOnlyByPath() {
        let moves = [(from: "/Volumes/X/Comics", to: "/Volumes/X/Manga")]
        #expect(FileLocating.openBookBlocking(moves, openBookIDs: ["/Volumes/X/Manga/book.cbz"]) == "/Volumes/X/Manga/book.cbz")
        #expect(FileLocating.openBookBlocking(moves, openBookIDs: ["/Volumes/X/Comics/old.cbz"]) == "/Volumes/X/Comics/old.cbz")
        #expect(FileLocating.openBookBlocking([(from: "/a/01.cbz", to: "/b/01.cbz")], openBookIDs: ["/b/01.cbz"]) == "/b/01.cbz")
        #expect(FileLocating.openBookBlocking(moves, openBookIDs: ["/Volumes/X/Other/book.cbz"]) == nil)
        #expect(FileLocating.openBookBlocking(moves, openBookIDs: []) == nil)
        // 付け替えの入口と答えが揃う。
        let relocations = moves.map { FileSystemChange.Relocation(from: URL(filePath: $0.from), to: URL(filePath: $0.to)) }
        #expect(BookRecordRelocator.excludingOpenBooks(relocations, openBookIDs: ["/Volumes/X/Manga/book.cbz"]).isEmpty)
    }

    @Test("ホームのメニューの「見つからない項目…」は、並べるものがあり、書き込める窓のホームでだけ押せる")
    func missingItemsMenuEnabling() {
        var directory = HomeMenuDirectory()
        var home = HomeMenuState()
        home.isShown = true
        home.allowsEditing = true
        #expect(!home.canShowMissingItems(in: directory))
        directory.hasItemsToReview = true
        #expect(home.canShowMissingItems(in: directory))
        home.allowsEditing = false
        #expect(!home.canShowMissingItems(in: directory))
        home.allowsEditing = true
        home.isShown = false
        #expect(!home.canShowMissingItems(in: directory))
    }
}
