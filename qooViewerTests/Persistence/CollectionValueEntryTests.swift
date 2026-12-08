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
}
