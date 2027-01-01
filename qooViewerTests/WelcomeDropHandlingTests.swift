import Foundation
import Testing

@testable import qooViewer

/// ウェルカム画面へのドロップの振り分け(Views/Welcome/WelcomeView.swift の
/// `WelcomeDropHandling`)。画面の値を捕まえずに済むよう View の外へ出してある部分で、
/// 状態(WelcomeLibraryState)とストアだけで動く。
///
/// 押さえるのは:
/// - 編集モードの外では引き受けない(本を開く経路へ回す)
/// - 一覧へのドロップは名前の入力待ち(`pendingCreations`)へ積む ―― ばらの本は 1 つに
///   まとめ、棚はフォルダ名を既定の名前に。自動登録フォルダの初期値は「全部が同じフォルダ」のときだけ
/// - コレクションの中へのドロップは、そのコレクションへ本を足す(棚は中の本へ展開する)
///
/// 振り分けはフォルダの列挙を伴うためメインアクターの外で走る。待ち合わせは
/// `onFinished`(テストのための口)で行い、時間では待たない。
@MainActor
struct WelcomeDropHandlingTests {
    struct Harness {
        let library: InMemoryLibrary
        let suite: PreferencesSuite
        let state: WelcomeLibraryState
        let preferences: AppPreferences
        let extractor: CollectionCoverExtractor

        init(_ label: String) throws {
            library = try InMemoryLibrary(label: label)
            suite = PreferencesSuite(label: label)
            state = WelcomeLibraryState(defaults: suite.defaults)
            preferences = suite.makePreferences()
            extractor = CollectionCoverExtractor(
                collectionStore: library.collections, coverStore: library.collectionCovers,
                layoutStore: library.layouts, cachesPageList: false, defaults: suite.defaults
            )
        }

        var context: CollectionAddingContext {
            CollectionAddingContext(collectionStore: library.collections, coverExtractor: extractor, preferences: preferences)
        }

        func close() {
            extractor.releaseResources()
            library.close()
        }

        /// 左ペインのコレクションの一覧(行の無い所)へ落とす。振り分けが終わるまで待って、引き受けたかどうかを返す。
        func drop(_ urls: [URL], notify: @escaping @MainActor (String) -> Void = { _ in }) async -> Bool {
            await withCheckedContinuation { continuation in
                let accepted = WelcomeDropHandling.createCollections(
                    fromDropped: urls, allowsEditing: true, state: state,
                    context: context, notify: notify, onFinished: { continuation.resume(returning: true) }
                )
                if !accepted { continuation.resume(returning: false) }
            }
        }

        /// 左ペインのコレクションの行へ落とす。足し終わるまで待つ。
        func drop(
            _ urls: [URL], onto collectionID: UUID, meanwhile: () -> Void = {},
            notify: @escaping @MainActor (String) -> Void = { _ in }
        ) async {
            let adding = context.add(foundIn: urls, to: collectionID, in: nil, report: notify)
            // 振り分けの Task はメインアクターの上で、待ち始めた後に走る ―― その前に変える。
            meanwhile()
            await adding?.value
        }
    }

    func makeArchive(_ url: URL, number: UInt8) throws {
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: number))
        try builder.write(to: url)
    }

    @Test("シークレットウインドウ・コレクションの機能が OFF の間は引き受けない")
    func dropsAreNotHandledWithoutWriteAccessOrTheFeature() async throws {
        let harness = try Harness("welcome-drop-not-allowed")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-not-allowed")
        let book = temporary.file("01.cbz")
        try makeArchive(book, number: 1)

        // シークレットウインドウ(allowsEditing == false)。
        #expect(
            WelcomeDropHandling.createCollections(
                fromDropped: [book], allowsEditing: false, state: harness.state,
                context: harness.context
            ) == false
        )
        // コレクションの機能が OFF。
        harness.state.isLibraryFeatureEnabled = false
        #expect(await harness.drop([book]) == false)
        #expect(harness.state.pendingCreations.isEmpty)
    }

    @Test("本が 1 つも無いドロップは知らせる。本でないものが混ざっていれば数を知らせる(2026-09-27。以前は黙っていた)")
    func dropsReportWhatWasNotAdded() async throws {
        let harness = try Harness("welcome-drop-notice")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-notice")
        let note = temporary.file("readme.txt")
        try Data("memo".utf8).write(to: note)
        let empty = try temporary.directory("empty")
        let book = temporary.file("01.cbz")
        try makeArchive(book, number: 1)
        let locale = harness.preferences.effectiveLocale

        // 閉包が書き換えるのは箱の中身(捕まえた変数そのものを書き換えると、CI の Swift だけが落ちる)。
        let received = MessageBox()
        #expect(await harness.drop([note, empty]) { received.messages.append($0) })
        #expect(harness.state.pendingCreations.isEmpty)
        #expect(received.messages == [WelcomeDropHandling.noBooksMessage(locale: locale)])

        received.messages = []
        #expect(await harness.drop([book, note, empty]) { received.messages.append($0) })
        #expect(harness.state.pendingCreations.count == 1)
        #expect(received.messages == [WelcomeDropHandling.skippedMessage(2, locale: locale)])
    }

    @Test("一覧へ落としたばらの本は 1 つの作成待ちにまとまり、同じフォルダなら自動登録フォルダの初期値になる")
    func looseBooksBecomeOnePendingCreation() async throws {
        let harness = try Harness("welcome-drop-loose")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-loose")
        let folder = try temporary.directory("downloads")
        let first = folder.appendingPathComponent("01.cbz")
        let second = folder.appendingPathComponent("02.cbz")
        try makeArchive(first, number: 1)
        try makeArchive(second, number: 2)
        // 対象外のものは黙って落とす。
        let note = folder.appendingPathComponent("readme.txt")
        try Data("memo".utf8).write(to: note)

        #expect(await harness.drop([first, note, second]))

        let creation = try #require(harness.state.pendingCreations.first)
        #expect(harness.state.pendingCreations.count == 1)
        #expect(creation.books == [first, second])
        #expect(creation.defaultName.isEmpty)
        #expect(creation.fromShelf == false)
        #expect(creation.autoFolder?.path == folder.path)
        // ドロップ由来なので、名前を決めたあとに「本を追加」パネルは出さない
        // (WelcomeView.creationSheet参照)。
        #expect(creation.fromDrop)
    }

    @Test("別々のフォルダから集めた本には自動登録フォルダの初期値を付けない")
    func booksFromDifferentFoldersGetNoAutoFolder() async throws {
        let harness = try Harness("welcome-drop-mixed-folders")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-mixed-folders")
        let first = try temporary.directory("a").appendingPathComponent("01.cbz")
        let second = try temporary.directory("b").appendingPathComponent("02.cbz")
        try makeArchive(first, number: 1)
        try makeArchive(second, number: 2)

        #expect(await harness.drop([first, second]))

        let creation = try #require(harness.state.pendingCreations.first)
        #expect(creation.books == [first, second])
        #expect(creation.autoFolder == nil)
    }

    @Test("棚はフォルダ名を既定の名前にした作成待ちになり、ばらの本の後ろに並ぶ")
    func aShelfBecomesItsOwnPendingCreation() async throws {
        let harness = try Harness("welcome-drop-shelf")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-shelf")
        let shelf = try temporary.directory("Comics")
        let shelfBook = shelf.appendingPathComponent("01.cbz")
        try makeArchive(shelfBook, number: 1)
        let loose = temporary.file("loose.cbz")
        try makeArchive(loose, number: 2)

        #expect(await harness.drop([shelf, loose]))

        #expect(harness.state.pendingCreations.count == 2)
        let looseCreation = try #require(harness.state.pendingCreations.first)
        #expect(looseCreation.books == [loose])
        #expect(looseCreation.fromShelf == false)
        let shelfCreation = try #require(harness.state.pendingCreations.last)
        #expect(shelfCreation.defaultName == "Comics")
        #expect(shelfCreation.books == [shelfBook])
        #expect(shelfCreation.fromShelf)
        #expect(shelfCreation.autoFolder?.path == shelf.path)
        // 棚もばらの本も、ドロップから来たことは同じ(looseCreation.fromDropも真)。
        #expect(looseCreation.fromDrop)
        #expect(shelfCreation.fromDrop)
    }

    @Test("コレクションの行へ落とすと、そのコレクションへ本が足される(棚は中の本へ展開する)")
    func dropsOnACollectionRowAddBooksToIt() async throws {
        let harness = try Harness("welcome-drop-into-collection")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-into-collection")
        let seed = temporary.file("seed.cbz")
        try makeArchive(seed, number: 1)
        let shelfLibrary = try #require(harness.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", in: shelfLibrary, items: [pending])
        )
        let shelf = try temporary.directory("more")
        let shelfBook = shelf.appendingPathComponent("02.cbz")
        try makeArchive(shelfBook, number: 2)
        await harness.drop([shelf, seed], onto: collection.id)
        await harness.extractor.waitUntilIdle()

        // 棚の中の本が足され、既に入っている本は二重にならない。作成待ちには積まない。
        #expect(Set(harness.library.collections.items(in: collection).map(\.bookID)) == [seed.path, shelfBook.path])
        #expect(harness.state.pendingCreations.isEmpty)
    }
}

extension WelcomeDropHandlingTests {
    /// 一覧へ落としてから、振り分けを待つ前に `meanwhile` を走らせ、振り分けが終わるまで待つ(待つ間に起きた変化の確かめ用)。
    private func drop(_ urls: [URL], into harness: Harness, meanwhile: () -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let accepted = WelcomeDropHandling.createCollections(
                fromDropped: urls, allowsEditing: true, state: harness.state,
                context: harness.context,
                onFinished: { continuation.resume(returning: true) }
            )
            // 振り分けの Task はメインアクターの上で、ここから戻った後に走る ―― その前に変える。
            meanwhile()
            if !accepted { continuation.resume(returning: false) }
        }
    }

    @Test("振り分けを待つ間にコレクションの機能が OFF になった・ホームから離れたら、作成の待ち行列に積まない(2026-10-04、監査 H-3)")
    func creationsAreNotQueuedAfterTheFeatureWentAway() async throws {
        let harness = try Harness("welcome-drop-feature-off")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-feature-off")
        let book = temporary.file("01.cbz")
        try makeArchive(book, number: 1)

        #expect(await drop([book], into: harness) { harness.state.isLibraryFeatureEnabled = false })
        #expect(harness.state.pendingCreations.isEmpty)

        // ホームから離れた(本を開いた)・ほかの画面へ移った場合も積まない(戻ったときに、覚えのないシートを出さない)。
        harness.state.isLibraryFeatureEnabled = true
        #expect(await drop([book], into: harness) { harness.state.endEditing() })
        #expect(harness.state.pendingCreations.isEmpty)
        #expect(await drop([book], into: harness) { harness.state.mode = .browser })
        #expect(harness.state.pendingCreations.isEmpty)
        // 何も起きなければ積まれる。
        harness.state.mode = .shelf
        #expect(await drop([book], into: harness) {})
        #expect(harness.state.pendingCreations.count == 1)
    }

    @Test("登録済みの本を別のコレクションの行へ落とすと、登録のブックマークを引き継いで足す(元のコレクションからは外さない)")
    func knownBooksAreAddedFromTheirExistingRows() async throws {
        let harness = try Harness("welcome-drop-known")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-known")
        let book = temporary.file("01.cbz")
        try makeArchive(book, number: 1)
        let other = temporary.file("02.cbz")
        try makeArchive(other, number: 2)
        let store = harness.library.collections
        let group = try #require(store.libraries.first)
        // `#require` の中に `#require` を入れると、マクロが再帰的に展開されて通らない。
        let bookItem = try #require(CollectionStore.makePendingItem(for: book))
        let otherItem = try #require(CollectionStore.makePendingItem(for: other))
        let source = try #require(store.createCollection(name: "A", in: group, items: [bookItem]))
        let target = try #require(store.createCollection(name: "B", in: group, items: [otherItem]))

        // 呼び出しは #expect の外で: 中に置くと、マクロが閉包を Sendable でない引数として渡し直して警告になる。
        let tookKnown = WelcomeDropHandling.addKnownBooks(
            [book], toCollection: target.id, context: harness.context, notify: { _ in })
        #expect(tookKnown)
        #expect(Set(store.items(in: target).map(\.bookID)) == [book.path, other.path])
        #expect(store.items(in: source).map(\.bookID) == [book.path])

        // 登録の無いファイルが混ざっていれば引き受けない(外から運んできたファイルとして、ふつうの経路へ)。
        let stranger = temporary.file("03.cbz")
        try makeArchive(stranger, number: 3)
        let tookStranger = WelcomeDropHandling.addKnownBooks(
            [book, stranger], toCollection: target.id, context: harness.context, notify: { _ in })
        #expect(!tookStranger)
    }

    @Test("落とした先のコレクションが待つ間に消えたら、新しいコレクションを作らずに知らせる(2026-10-04、監査 H-9)")
    func droppingIntoAVanishedCollectionCreatesNothing() async throws {
        let harness = try Harness("welcome-drop-vanished")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-vanished")
        let seed = temporary.file("seed.cbz")
        try makeArchive(seed, number: 1)
        let book = temporary.file("02.cbz")
        try makeArchive(book, number: 2)
        let shelfLibrary = try #require(harness.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(
            harness.library.collections.createCollection(name: "Shelf", in: shelfLibrary, items: [pending])
        )
        let locale = harness.preferences.effectiveLocale
        let received = MessageBox()
        let collectionID = collection.id

        await harness.drop([book], onto: collectionID, meanwhile: {
            harness.library.collections.delete([collection])
        }, notify: { received.messages.append($0) })

        // 以前は一覧へのドロップと同じく、名前を訊く作成待ちへ回っていた。
        #expect(harness.state.pendingCreations.isEmpty)
        #expect(harness.library.collections.collections(in: shelfLibrary, sort: .nameAscending, matching: nil).isEmpty)
        #expect(received.messages == [WelcomeDropHandling.collectionGoneMessage(locale: locale)])

        // 右クリックの「コレクションに登録」(どの入口も同じ `CollectionBookAdding`)も、黙らずに同じ文で言う。
        let result = await CollectionBookAdding.add(
            [book], to: collectionID, in: nil, context: harness.context)
        #expect(result?.message(locale: locale) == WelcomeDropHandling.collectionGoneMessage(locale: locale))
    }

    @Test("左ペインのコレクションへ落とした本は、調べている間にコレクションの機能が OFF になったら足さず、知らせも出さない(2027-01-01)")
    func droppingWhileTheFeatureIsTurnedOffAddsNothing() async throws {
        let harness = try Harness("welcome-drop-off")
        defer { harness.close() }
        let temporary = try TemporaryDirectory("welcome-drop-off")
        let seed = temporary.file("seed.cbz")
        try makeArchive(seed, number: 1)
        let book = temporary.file("02.cbz")
        try makeArchive(book, number: 2)
        let group = try #require(harness.library.collections.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: seed))
        let collection = try #require(harness.library.collections.createCollection(name: "Shelf", in: group, items: [pending]))
        let received = MessageBox()

        await harness.drop([book], onto: collection.id, meanwhile: {
            harness.preferences.libraryFeatureEnabled = false
        }, notify: { received.messages.append($0) })

        #expect(harness.library.collections.items(in: collection).count == 1)
        #expect(received.messages.isEmpty)
    }
}

/// 知らせを受け取る箱(dropsReportWhatWasNotAdded)。
@MainActor
private final class MessageBox {
    var messages: [String] = []
}
