import Foundation
import Testing

@testable import qooViewer

/// コレクションの窓口が値を返すようにしたこと(2026-12-08、保存データの読み書きの共通化の段 5e ―― 作業表
/// docs/plans/db-access-stage5-worktable-2026-12-08.md §5)で見え方が変わらないことと、決まったこと(§5.3)を、入口から確かめる。
@MainActor
struct CollectionValueEntryTests {
    @Test("段 5e-L: 窓口が返すグループは値の写し。書いた後は取り直すと新しい値で、取った値は変わらない")
    func librariesAreSnapshots() throws {
        let library = try InMemoryLibrary(label: "collection-value-library-snapshot")
        defer { library.close() }
        let store = library.collections
        let created = try #require(store.createLibrary(name: "架空のグループ"))
        store.rename(libraryID: created.id, to: "架空のグループ 改")
        store.setCoverAppearance(libraryID: created.id, aspectRatio: .square, anchor: .end, fit: .pad)
        #expect(created.name == "架空のグループ")
        #expect(created.coverAspectRatio == .portrait)
        let after = try #require(store.library(withID: created.id))
        #expect(after.name == "架空のグループ 改")
        #expect(after.coverAspectRatio == .square)
        #expect(after.coverCropAnchor == .end)
        #expect(after.coverFit == .pad)
        #expect(store.libraries.first { $0.id == created.id } == after)
    }

    @Test("段 5e-L: 書く口は id で受けて今の行に書く(決定 2)。今の値から欄を組めば直前の変更は残り、消したグループの id へ書いても何も起きない")
    func writesTakeIDsAndActOnTheCurrentRow() throws {
        let library = try InMemoryLibrary(label: "collection-value-library-by-id")
        defer { library.close() }
        let store = library.collections
        let stale = try #require(store.createLibrary(name: "架空のグループ"))
        // 形を変えた後、古い写しの欄を基にもう 1 つの欄だけを変える(グループの設定の吹き出しが欄ごとに書く形)。窓口は今の行を引くので、
        // 吹き出しが今の値(`current`)から組めば、形は戻らない。
        store.setCoverAppearance(libraryID: stale.id, aspectRatio: .square, anchor: stale.coverCropAnchor, fit: stale.coverFit)
        let current = try #require(store.library(withID: stale.id))
        store.setCoverAppearance(libraryID: stale.id, aspectRatio: current.coverAspectRatio, anchor: .start, fit: current.coverFit)
        let after = try #require(store.library(withID: stale.id))
        #expect(after.coverAspectRatio == .square, "直前に変えた形が戻った")
        #expect(after.coverCropAnchor == .start)
        // 消したグループの id へ書いても何も起きない(落ちない)。
        let other = try #require(store.createLibrary(name: "消すグループ"))
        store.delete(libraryID: other.id)
        store.rename(libraryID: other.id, to: "何か")
        #expect(store.library(withID: other.id) == nil)
        #expect(store.collections(inLibraryID: other.id).isEmpty)
        #expect(store.collectionCount(inLibraryID: other.id) == 0)
    }

    @Test("段 5e-L: 名前を確定してから作るまでの間に作る先のグループが消えていたら、作らずに知らせる(決定 3)")
    func creatingIntoAVanishedGroupIsRefusedWithANotice() throws {
        let library = try InMemoryLibrary(label: "collection-value-vanished-group")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-vanished-group")
        let store = library.collections
        let group = try #require(store.createLibrary(name: "架空のグループ"))
        let book = temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        // 待っている間に、別の窓などでグループが消された。
        store.delete(libraryID: group.id)
        let locale = Locale(identifier: "ja")
        let outcome = WelcomeDropHandling.createCollection(
            named: "棚", inLibraryID: group.id, libraryName: group.displayName(language: locale), items: [pending], store: store, locale: locale)
        #expect(outcome.collection == nil)
        #expect(outcome.notice == CollectionStore.libraryMissingForCreationMessage(libraryName: "架空のグループ", locale: locale))
        #expect(outcome.notice?.contains("架空のグループ") == true)
        #expect(store.libraries.allSatisfy { store.collectionCount(inLibraryID: $0.id) == 0 }, "どこかに作った")

        // グループが在れば作り、知らせは無い。名前が重なって作れないときも知らせない(今までどおり)。
        let kept = try #require(store.createLibrary(name: "残るグループ"))
        let made = WelcomeDropHandling.createCollection(
            named: "棚", inLibraryID: kept.id, libraryName: kept.displayName(language: locale), items: [pending], store: store, locale: locale)
        #expect(made.collection != nil)
        #expect(made.notice == nil)
        let duplicate = WelcomeDropHandling.createCollection(
            named: "棚", inLibraryID: kept.id, libraryName: kept.displayName(language: locale), items: [pending], store: store, locale: locale)
        #expect(duplicate.collection == nil)
        #expect(duplicate.notice == nil)
    }

    @Test("段 5e-L: 本を追加するパネルで最初の 1 冊を入れるときに作る先のグループが消えていたら、作らずに名前を添えて知らせる(レビュー R5eL-6)")
    func theAddBooksPanelRefusesAVanishedGroupWithANotice() throws {
        let library = try InMemoryLibrary(label: "collection-value-add-books-vanished")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-add-books-vanished")
        let store = library.collections
        let group = try #require(store.createLibrary(name: "架空のグループ"))
        let book = temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let locale = Locale(identifier: "ja")
        // パネルが持つのはグループの id と、開いたときの表示名(AddBooksTarget.libraryName)。
        store.delete(libraryID: group.id)
        let outcome = WelcomeDropHandling.createCollection(
            named: "棚", inLibraryID: group.id, libraryName: "架空のグループ", items: [pending], store: store, locale: locale)
        #expect(outcome.collection == nil)
        #expect(outcome.notice == CollectionStore.libraryMissingForCreationMessage(libraryName: "架空のグループ", locale: locale))
        #expect(outcome.notice?.contains("「架空のグループ」") == true, "トーストの日本語の括りは「」")
    }

    @Test("段 5e-C: 窓口が返すコレクションは値の写し。書いた後は取り直すと新しい値で、並べた一覧は名前を変えると並べ直して新しい値を返す")
    func collectionsAreSnapshots() throws {
        let library = try InMemoryLibrary(label: "collection-value-collection-snapshot")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-collection-snapshot")
        let store = library.collections
        let group = try #require(store.libraries.first)
        let book = temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let created = try #require(store.createCollection(name: "B 架空の棚", inLibraryID: group.id, items: [pending]))
        let other = try #require(store.createCollection(name: "C 架空の棚", inLibraryID: group.id, items: [pending]))
        // 並べた一覧の控えを作っておく。名前を変えたら作り直されること ―― 並びが入れ替わる名前にして確かめる(控えが捨てられなければ、値は
        // 新しくても並びは古いまま。レビュー R5eC-4)。
        #expect(store.collections(inLibraryID: group.id, sort: .nameAscending, matching: nil).map(\.id) == [created.id, other.id])
        store.rename(collectionID: created.id, to: "D 架空の棚")
        #expect(store.collections(inLibraryID: group.id, sort: .nameAscending, matching: nil).map(\.id) == [other.id, created.id])
        store.setAutoFolder(.recorded(path: temporary.url.path), forCollectionID: created.id)
        store.setAutoFolderSyncs(true, forCollectionID: created.id)
        #expect(created.name == "B 架空の棚")
        #expect(!created.isSynced)
        let after = try #require(store.collection(withID: created.id))
        #expect(after.name == "D 架空の棚")
        #expect(after.autoFolderPath == temporary.url.path)
        #expect(after.isSynced)
        #expect(after.libraryID == group.id)
        #expect(store.collections(inLibraryID: group.id, sort: .nameAscending, matching: nil).last == after)
        #expect(Set(store.collections(inLibraryID: group.id).map(\.id)) == [created.id, other.id])
        #expect(store.itemCount(inCollectionID: created.id) == 1)
        #expect(store.items(inCollectionID: created.id).map(\.bookID) == [book.path])
    }

    @Test("段 5e-C: 書く口は id で受け、消したコレクションの id へ書いても何も起きない。まとめて移すのは全部か無しか")
    func collectionWritesTakeIDs() throws {
        let library = try InMemoryLibrary(label: "collection-value-collection-by-id")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-collection-by-id")
        let store = library.collections
        let home = try #require(store.libraries.first)
        let away = try #require(store.createLibrary(name: "別のグループ"))
        let book = temporary.file("book")
        try FixtureFolder.make(at: book, pages: [.init("001.png", number: 1)])
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let kept = try #require(store.createCollection(name: "残す棚", inLibraryID: home.id, items: [pending]))
        let gone = try #require(store.createCollection(name: "消す棚", inLibraryID: home.id, items: [pending]))
        store.delete(collectionID: gone.id)
        store.rename(collectionID: gone.id, to: "何か")
        store.setAutoFolderSyncs(true, forCollectionID: gone.id)
        #expect(store.collection(withID: gone.id) == nil)
        #expect(store.add([pending], toCollectionID: gone.id).isEmpty)
        #expect(store.itemCount(inCollectionID: gone.id) == 0)
        #expect(!store.needsSyncAttention(collectionID: gone.id))
        // 消えた id が混ざっていれば、まとめて移すのは何もしない(移せるかの確かめと同じく全部か無しか)。
        #expect(!store.move(collectionIDs: [kept.id, gone.id], toLibraryID: away.id))
        #expect(store.collection(withID: kept.id)?.libraryID == home.id)
        #expect(store.move(collectionIDs: [kept.id], toLibraryID: away.id))
        #expect(store.collection(withID: kept.id)?.libraryID == away.id)
    }

    @Test("段 5e-I: 表紙の結果を書くと、並べた一覧は同じ並びのまま、その 1 冊の値が新しくなる(決定 1)。ほかの書き込みの後も取り直すと新しい値")
    func coverResultsRefreshOneValueInTheSameOrder() throws {
        let library = try InMemoryLibrary(label: "collection-value-item-cover")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-item-cover")
        let store = library.collections
        let group = try #require(store.libraries.first)
        let books = try ["a", "b"].map { name -> URL in
            let url = temporary.file("book-\(name)")
            try FixtureFolder.make(at: url, pages: [.init("001.png", number: 1)])
            return url
        }
        let pending = books.compactMap { CollectionStore.makePendingItem(for: $0) }
        let collection = try #require(store.createCollection(name: "棚", inLibraryID: group.id, items: pending))
        let before = store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: 6)
        let first = try #require(before.first)
        #expect(first.coverState == .pending)
        // 表紙の結果を書く。並べた一覧は同じ並びのまま、その 1 冊の値が新しい(窓口は控えを捨てずに索引と控えのその 1 冊を差し替える ――
        // 差し替えを外すと古い値が返ることを確かめた。控えを捨てていないことそのものは `CollectionValueScaleTests` が値を作った回数で見る)。
        store.setCoverReady(aspect: 1.5, forItemID: first.id)
        let after = store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: 6)
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after.first?.coverState == .ready)
        #expect(after.first?.coverAspect == 1.5)
        #expect(store.items(inCollectionID: collection.id, sort: .nameAscending).first?.coverState == .ready)
        #expect(store.item(withID: first.id)?.coverState == .ready)
        #expect(first.coverState == .pending, "取った値は写し")
        // 状態の失敗の結果も同じ。
        let second = try #require(before.last)
        store.setCoverStatus(.failed, aspect: 0, forItemID: second.id)
        #expect(store.leadingItems(inCollectionID: collection.id, sort: .nameAscending, limit: 6).last?.coverState == .failed)
        // 抽出待ちへ戻すのは結果ではない(並びの番号を進める)が、取り直すと新しい値。
        store.markCoversPending(forBookID: first.bookID)
        #expect(store.item(withID: first.id)?.coverState == .pending)
    }

    @Test("段 5e-I: 本の書く口は id で受け、消した本の id は飛ばす")
    func itemWritesTakeIDs() throws {
        let library = try InMemoryLibrary(label: "collection-value-item-by-id")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collection-value-item-by-id")
        let store = library.collections
        let group = try #require(store.libraries.first)
        let books = try ["a", "b"].map { name -> URL in
            let url = temporary.file("book-\(name)")
            try FixtureFolder.make(at: url, pages: [.init("001.png", number: 1)])
            return url
        }
        let collection = try #require(store.createCollection(
            name: "棚", inLibraryID: group.id, items: books.compactMap { CollectionStore.makePendingItem(for: $0) }))
        let items = store.items(inCollectionID: collection.id, sort: .nameAscending)
        let gone = try #require(items.first)
        let kept = try #require(items.last)
        store.remove(itemIDs: [gone.id])
        #expect(store.item(withID: gone.id) == nil)
        // 消した本の id へ書いても何も起きない(描き直しの番号も表紙の差し替えの数も進まない)。混ざっていても、残りは外す。
        let revisionBefore = store.revision
        store.setCoverReady(aspect: 1, forItemID: gone.id)
        #expect(store.revision == revisionBefore, "消した本へ書いて描き直させた")
        #expect(store.coverRevision(forItemID: gone.id) == 0)
        #expect(store.bookmarkData(forItemID: gone.id) == nil)
        #expect(store.locatorMaterial(forItemID: gone.id) == nil)
        #expect(store.pendingItems(reusingItemIDs: [gone.id]).isEmpty)
        store.remove(itemIDs: [gone.id, kept.id])
        #expect(store.itemCount(inCollectionID: collection.id) == 0)
    }
}

