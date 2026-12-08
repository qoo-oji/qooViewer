import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// ライブラリ・コレクション・その中の本(ViewModels/CollectionStore.swift)。
///
/// ここで押さえるのは、間違えると保存データが壊れる/画面が操作不能になるもの:
/// - ライブラリは**必ず1つ以上**(帯が空になるとコレクションの作り先が無くなる)
/// - 名前の一意性の範囲 ―― コレクションは「同じライブラリの中だけ」、ライブラリは全体
/// - 同じコレクションに同じ本を二重に入れない(パスでも iノードでも)
/// - 削除でディスク上のカバー画像まで消える(SwiftData の cascade はファイルを見ない)
@MainActor
struct CollectionStoreTests {
    /// 実体のあるフォルダの本を作る。セキュリティスコープ付きブックマークを作る必要があるため、
    /// コレクションへの登録は**実在するファイル/フォルダ**でないと失敗する(docs/13)。
    private func makeBookFolder(_ temporary: TemporaryDirectory, named name: String) throws -> URL {
        let directory = temporary.file(name)
        try FixtureFolder.make(at: directory, pages: [.init("001.jpg", number: 1)])
        return directory
    }

    private func pendingItems(_ urls: [URL]) -> [CollectionStore.PendingItem] {
        urls.compactMap { CollectionStore.makePendingItem(for: $0) }
    }

    /// 非同期に走る後始末(カバー画像の削除)を待つ。時間ではなく条件で待つ。
    private func waitUntil(_ condition: () -> Bool) async {
        if !(await eventuallyHere(condition)) { Issue.record("条件が満たされない") }
    }

    // MARK: - ライブラリ

    @Test("ストアを作った時点でライブラリが1つある(帯を空にしない)")
    func aDefaultLibraryAlwaysExists() throws {
        let library = try InMemoryLibrary(label: "collections-default")
        defer { library.close() }
        #expect(library.collections.libraries.count == 1)
    }

    @Test("ライブラリが1つしか無いときは削除できない")
    func theLastLibraryCannotBeDeleted() throws {
        let library = try InMemoryLibrary(label: "collections-last-library")
        defer { library.close() }
        let only = try #require(library.collections.libraries.first)
        library.collections.delete(libraryID: only.id)
        #expect(library.collections.libraries.count == 1)
    }

    @Test("既定のライブラリは名前を持たず、表示言語の見出しを出す")
    func theDefaultLibraryHasNoNameOfItsOwn() throws {
        let library = try InMemoryLibrary(label: "collections-default-name")
        defer { library.close() }
        let only = try #require(library.collections.libraries.first)

        #expect(only.usesDefaultName)
        #expect(only.displayName(language: Locale(identifier: "ja")) == "コレクショングループ")
        #expect(only.displayName(language: Locale(identifier: "en")) == "Collection Group")
    }

    @Test("既定名と同じ名前を付けても、既定のグループにはならない。既定のグループが在るのに既定名を名乗るグループには番号を付ける")
    func aGroupNamedLikeTheDefaultStaysAnOrdinaryGroup() throws {
        let library = try InMemoryLibrary(label: "collections-default-adopt")
        defer { library.close() }
        let store = library.collections
        let only = try #require(store.libraries.first)
        // グループが 1 つだけでも、名前を付けたらその名前のまま(既定名と同じでも、読み込み直しで既定のグループへ戻さない)。
        // 付けるのは、今の表示言語の見出しでない方の既定名 ―― 今の見出しのまま確定するのは「名前を変えない」扱い
        // (confirmingTheDefaultGroupsNameUnchangedKeepsItDefault)で、表示言語が英語の CI では "Collection Group" がそれに当たった。
        let shown = only.displayName(language: AppLanguage.currentLocale)
        let otherDefaultName = shown == "Collection Group" ? "コレクショングループ" : "Collection Group"
        store.rename(libraryID: only.id, to: otherDefaultName)
        store.reload()
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        var renamed = try #require(store.library(withID: only.id))
        #expect(!renamed.usesDefaultName)
        #expect(renamed.displayName(language: Locale(identifier: "ja")) == otherDefaultName)
        #expect(renamed.displayName(language: Locale(identifier: "en")) == otherDefaultName)
        store.rename(libraryID: only.id, to: "ライブラリ")
        store.reload()
        renamed = try #require(store.library(withID: only.id))
        #expect(renamed.displayName(language: Locale(identifier: "en")) == "ライブラリ")

        // 既定のグループが在るのに、ほかのグループが既定名を名乗っていたら(既定名を変える前に利用者が付けた名前)、番号を付ける。
        // その形は窓口の書く口では作れない(既定のグループは 1 つ・既定名は塞がれる)ので、保存先の行を直に書く(段 5e の決定 4 の形)。
        try library.context.libraryRowForTesting(only.id).usesDefaultName = true
        let other = try #require(store.createLibrary(name: "Other"))
        try library.context.libraryRowForTesting(other.id).name = "コレクショングループ"
        store.renameGroupsClashingWithDefaultName()
        #expect(try #require(store.library(withID: only.id)).usesDefaultName)
        let numbered = try #require(store.library(withID: other.id))
        #expect(!numbered.usesDefaultName)
        #expect(numbered.name == "コレクショングループ 2")
    }

    @Test("既定のグループの削除を取り消したとき、別の既定のグループが既にあれば、ふつうのグループとして戻る")
    func restoringTheDefaultGroupNeverMakesTwoDefaults() throws {
        let library = try InMemoryLibrary(label: "collections-default-restore")
        defer { library.close() }
        let store = library.collections
        let original = try #require(store.libraries.first)
        let other = try #require(store.createLibrary(name: "Other"))
        let record = try #require(store.deleteRecording(libraryID: original.id))
        // 残ったグループを既定のグループにする(別の窓で戻した・読み込んだ、などの代わり ―― 窓口の書く口では作れないので、保存先の行を直に
        // 書く。段 5e の決定 4 の形)。
        try library.context.libraryRowForTesting(other.id).usesDefaultName = true
        store.reload()

        #expect(store.restore(record).applied)
        #expect(store.libraries.filter(\.usesDefaultName).count == 1)
        let restored = try #require(store.libraries.first { $0.id == original.id })
        #expect(!restored.usesDefaultName)
    }

    @Test("既定のグループの名前を変えずに確定しても、既定のグループのまま(2026-12-06)")
    func confirmingTheDefaultGroupsNameUnchangedKeepsItDefault() throws {
        let library = try InMemoryLibrary(label: "collections-default-rename-unchanged")
        defer { library.close() }
        let store = library.collections
        let group = try #require(store.libraries.first)
        #expect(group.usesDefaultName)

        store.rename(libraryID: group.id, to: group.displayName(language: AppLanguage.currentLocale))
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        #expect(try #require(store.library(withID: group.id)).usesDefaultName)
        store.rename(libraryID: group.id, to: "Mine")
        let renamed = try #require(store.library(withID: group.id))
        #expect(!renamed.usesDefaultName)
        #expect(renamed.name == "Mine")
    }

    @Test("名前を付けたら既定ではなくなる(表示言語を変えても付けた名前のまま)")
    func namingALibraryStopsItFromFollowingTheDisplayLanguage() throws {
        let library = try InMemoryLibrary(label: "collections-default-rename")
        defer { library.close() }
        let store = library.collections
        let only = try #require(store.libraries.first)

        store.rename(libraryID: only.id, to: "マンガ")

        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        let renamed = try #require(store.library(withID: only.id))
        #expect(renamed.usesDefaultName == false)
        #expect(renamed.displayName(language: Locale(identifier: "ja")) == "マンガ")
        #expect(renamed.displayName(language: Locale(identifier: "en")) == "マンガ")
    }

    @Test("既定のライブラリは、どの言語の既定名でも二重に作らせない")
    func theDefaultLibraryOccupiesItsNameInEveryLanguage() throws {
        let library = try InMemoryLibrary(label: "collections-default-unique")
        defer { library.close() }
        let store = library.collections

        // 表示言語が何であれ、「コレクショングループ」も「Collection Group」も既定のグループが塞いでいる
        // (許すと、表示言語を切り替えた瞬間に同じ名前が2つ帯に並ぶ)。
        #expect(store.hasLibraryNamed("コレクショングループ"))
        #expect(store.hasLibraryNamed("Collection Group"))
        #expect(store.createLibrary(name: "コレクショングループ") == nil)
        #expect(store.createLibrary(name: " Collection Group ") == nil)
        // 以前の既定名(「ライブラリ」)は塞がない(利用者が付けてよい名前。読み込みの合流にだけ使う ―― importMergeNames)。
        #expect(!store.hasLibraryNamed("ライブラリ"))
        #expect(try #require(store.libraries.first).importMergeNames.contains("ライブラリ"))
        // 既定のグループの行に保存してある名前(以前の版が作ったときの既定名)も塞がない ―― 表示には使っていない。
        // (以前の版が残した行の形は窓口の書く口では作れないので、保存先の行を直に書く ―― 段 5e の決定 4 の形。)
        try library.context.libraryRowForTesting(try #require(store.libraries.first).id).name = "ライブラリ"
        store.reload()
        #expect(!store.hasLibraryNamed("ライブラリ"))
        #expect(store.libraries.count == 1)
        // 関係のない名前は作れる。
        #expect(store.createLibrary(name: "Doujinshi") != nil)
    }

    @Test("ライブラリ名は全体で一意(前後の空白は無視する)")
    func libraryNamesAreUniqueAcrossTheWholeApp() throws {
        let library = try InMemoryLibrary(label: "collections-library-names")
        defer { library.close() }
        #expect(library.collections.createLibrary(name: "Doujinshi") != nil)
        #expect(library.collections.createLibrary(name: "  Doujinshi  ") == nil)
        #expect(library.collections.createLibrary(name: "   ") == nil)
        #expect(library.collections.libraries.filter { $0.name == "Doujinshi" }.count == 1)
    }

    // MARK: - 帯の並べ替え

    @Test("ライブラリの並びは、渡した順に付け替わる")
    func reorderingLibrariesFollowsTheGivenOrder() throws {
        let library = try InMemoryLibrary(label: "collections-reorder")
        defer { library.close() }
        let first = try #require(library.collections.libraries.first)
        let second = try #require(library.collections.createLibrary(name: "CG"))
        let third = try #require(library.collections.createLibrary(name: "資料"))
        #expect(library.collections.libraries.map(\.id) == [first.id, second.id, third.id])

        // 3 番目を先頭へ(チップを左端へ落としたとき)。
        library.collections.reorderLibraries([third.id, first.id, second.id])

        #expect(library.collections.libraries.map(\.id) == [third.id, first.id, second.id])
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        #expect(library.collections.library(withID: third.id)?.sortOrder == 0)
        #expect(library.collections.library(withID: first.id)?.sortOrder == 1)
        #expect(library.collections.library(withID: second.id)?.sortOrder == 2)
    }

    @Test("作成は末尾の番号の次、削除の取り消しは元の位置へ差し込んで振り直す ―― 番号が重ならない(2026-10-04 の監査 H-14)")
    func libraryOrderNumbersNeverCollide() throws {
        let library = try InMemoryLibrary(label: "collections-library-order")
        defer { library.close() }
        let first = try #require(library.collections.libraries.first)
        let second = try #require(library.collections.createLibrary(name: "Second"))
        let third = try #require(library.collections.createLibrary(name: "Third"))
        // 真ん中を消す(取り消せる形)。この後で作ったライブラリは、以前は数(2)を番号にして残りの「Third」(2)と重なった。
        let record = try #require(library.collections.deleteRecording(libraryID: second.id))
        let fourth = try #require(library.collections.createLibrary(name: "Fourth"))
        #expect(Set(library.collections.libraries.map(\.sortOrder)).count == 3)
        #expect(library.collections.libraries.map(\.id) == [first.id, third.id, fourth.id])

        // 取り消すと元の位置(2 番目)へ戻り、番号は 0 から振り直される。
        #expect(library.collections.restore(record).applied)
        let order = library.collections.libraries
        #expect(order.map(\.name) == [first.name, "Second", "Third", "Fourth"])
        #expect(order.map(\.sortOrder) == [0, 1, 2, 3])
    }

    @Test("数が合わない並びは黙って捨てる(別のウインドウが同時に増減させていた場合)")
    func apartialOrderIsIgnored() throws {
        let library = try InMemoryLibrary(label: "collections-reorder-partial")
        defer { library.close() }
        let first = try #require(library.collections.libraries.first)
        let second = try #require(library.collections.createLibrary(name: "CG"))
        let before = library.collections.libraries.map(\.id)

        // 1 つ足りない / 重複している / 知らない id が混ざっている、のいずれも何も起きない。
        library.collections.reorderLibraries([second.id])
        library.collections.reorderLibraries([second.id, second.id])
        library.collections.reorderLibraries([second.id, UUID()])

        #expect(library.collections.libraries.map(\.id) == before)
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e のレビュー R5eL-1 ―― 前に取った値を読むと必ず通った)。
        #expect(library.collections.library(withID: first.id)?.sortOrder == 0)
        #expect(library.collections.library(withID: second.id)?.sortOrder == 1)
    }

    // MARK: - カバーの見せ方(ライブラリ単位)

    @Test("新しいライブラリのカバーは 2:3・中央から始まる")
    func anewLibraryStartsWithThePortraitDefaults() throws {
        let library = try InMemoryLibrary(label: "collections-cover-defaults")
        defer { library.close() }
        let target = try #require(library.collections.libraries.first)
        #expect(target.coverAspectRatio == .portrait)
        #expect(target.coverCropAnchor == .center)
        #expect(target.coverFit == .crop)
        #expect(target.coverAspectRatio.tileCellCount == 6)
    }

    @Test("カバーの縦横比と切り出し位置はライブラリごとに保存され、他のライブラリには移らない")
    func thecoverAppearanceIsPerLibrary() throws {
        let library = try InMemoryLibrary(label: "collections-cover-appearance")
        defer { library.close() }
        let first = try #require(library.collections.libraries.first)
        let second = try #require(library.collections.createLibrary(name: "CG"))

        library.collections.setCoverAppearance(libraryID: second.id, aspectRatio: .square, anchor: .start, fit: .pad)

        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        let secondAfter = try #require(library.collections.library(withID: second.id))
        let firstAfter = try #require(library.collections.library(withID: first.id))
        #expect(secondAfter.coverAspectRatio == .square)
        #expect(secondAfter.coverCropAnchor == .start)
        #expect(secondAfter.coverFit == .pad)
        // 1:1 の札は 2 列 2 段 = 4 冊(CoverAspectRatio.tileColumns)。
        #expect(secondAfter.coverAspectRatio.tileCellCount == 4)
        #expect(firstAfter.coverAspectRatio == .portrait)
        #expect(firstAfter.coverCropAnchor == .center)
        #expect(firstAfter.coverFit == .crop)
    }

    @Test("ライブラリの形を正方形にすると、「向きで切り替える」は「切り取って埋める」へ戻る")
    func squareAspectResetsByOrientation() throws {
        let library = try InMemoryLibrary(label: "collections-cover-fit-square")
        defer { library.close() }
        let target = try #require(library.collections.libraries.first)
        library.collections.setCoverAppearance(libraryID: target.id, aspectRatio: .portrait, anchor: .center, fit: .byOrientation)
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        let oriented = try #require(library.collections.library(withID: target.id))
        #expect(oriented.coverFit == .byOrientation)
        library.collections.setCoverAppearance(libraryID: target.id, aspectRatio: .square, anchor: .center, fit: oriented.coverFit)
        #expect(library.collections.library(withID: target.id)?.coverFit == .crop)
    }

    @Test("札の割り付けは、どの比でもほぼ正方形に収まる組み合わせになっている")
    func thetileLayoutStaysSquareForEveryRatio() {
        // セルの幅を w・間隔を s とすると、幅 = 列 × w + (列 - 1)s、
        // 高さ = 行 × (w / 比) + (行 - 1)s。ずれは間隔 1 本ぶんまで。
        let w: CGFloat = 60
        let s: CGFloat = 3
        for ratio in CoverAspectRatio.allCases {
            let width = CGFloat(ratio.tileColumns) * w + CGFloat(ratio.tileColumns - 1) * s
            let height = CGFloat(ratio.tileRows) * (w / ratio.value) + CGFloat(ratio.tileRows - 1) * s
            #expect(abs(width - height) <= s, "\(ratio.rawValue) は \(width) × \(height)")
        }
        #expect(CoverAspectRatio.landscape.tileColumns == 2)
        #expect(CoverAspectRatio.landscape.tileRows == 3)
    }

    @Test("カバーの見せ方を変えても、抽出済みのカバーは作り直しにならない")
    func changingTheCoverAppearanceDoesNotInvalidateCovers() throws {
        let library = try InMemoryLibrary(label: "collections-cover-appearance-keeps")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-cover-appearance-keeps")
        let target = try #require(library.collections.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let collection = try #require(library.collections.createCollection(
            name: "Shelf", inLibraryID: target.id, items: pendingItems([book])
        ))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        library.collections.setCoverStatus(.ready, aspect: 1.6, forItemID: item.id)

        library.collections.setCoverAppearance(libraryID: target.id, aspectRatio: .square, anchor: .end, fit: .pad)

        // 保存してあるのは切っていない画像なので、比を変えても抽出待ちには戻らない
        // (CoverImageResolver.cropped(_:to:anchor:) のコメント)。
        #expect(library.collections.item(withID: item.id)?.coverState == .ready)
        #expect(library.collections.item(withID: item.id)?.coverAspect == 1.6)
        #expect(library.collections.itemsAwaitingCover().isEmpty)
    }

    // MARK: - コレクション

    @Test("全件を pending へ戻すのは save 1 回(保存の世代の移行が使う)")
    func markingEveryCoverPendingSavesOnce() throws {
        let library = try InMemoryLibrary(label: "collections-mark-all-pending")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-mark-all-pending")
        let shelf = try #require(library.collections.libraries.first)
        let items = pendingItems([
            try makeBookFolder(temporary, named: "a"), try makeBookFolder(temporary, named: "b"),
        ])
        let collection = try #require(
            library.collections.createCollection(name: "Shelf", inLibraryID: shelf.id, items: items)
        )
        for item in library.collections.items(inCollectionID: collection.id) {
            library.collections.setCoverStatus(.ready, aspect: 1.5, forItemID: item.id)
        }
        let revisionBefore = library.collections.revision

        library.collections.markAllCoversPending()

        #expect(library.collections.items(inCollectionID: collection.id).allSatisfy { $0.coverState == .pending })
        // 通し番号は save のたびに 1 進む。2 冊で 1 回だけ。
        #expect(library.collections.revision == revisionBefore + 1)
        // 戻すものが無ければ save も通知もしない。
        library.collections.markAllCoversPending()
        #expect(library.collections.revision == revisionBefore + 1)
    }

    @Test("起動時の掃除は、行の無いカバー画像だけを消す")
    func sweepingOrphanedCoversKeepsTheLivingOnes() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-orphans")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep-orphans")
        let shelf = try #require(library.collections.libraries.first)
        let collection = try #require(
            library.collections.createCollection(
                name: "Shelf", inLibraryID: shelf.id,
                items: pendingItems([try makeBookFolder(temporary, named: "a")])
            )
        )
        let living = try #require(library.collections.items(inCollectionID: collection.id).first)
        let orphanID = UUID()
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: living.id)
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 2), for: orphanID)

        library.collections.sweepOrphanedCovers()
        // 掃除は保管庫の actor へ非同期に渡る。消えたことを条件に待つ(時間では待たない)。
        _ = await eventually { await library.collectionCovers.image(for: orphanID) == nil }

        #expect(await library.collectionCovers.image(for: living.id) != nil)
        #expect(await library.collectionCovers.image(for: orphanID) == nil)
    }

    @Test("コレクション名は同じライブラリの中だけで一意(別のライブラリなら同名でよい)")
    func collectionNamesAreUniqueWithinTheirLibrary() throws {
        let library = try InMemoryLibrary(label: "collections-names")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-names")
        let book = try makeBookFolder(temporary, named: "book-a")
        let first = try #require(library.collections.libraries.first)
        let second = try #require(library.collections.createLibrary(name: "Second"))

        #expect(library.collections.createCollection(
            name: "Series", inLibraryID: first.id, items: pendingItems([book])
        ) != nil)
        // 同じライブラリの同名は作れない(前後の空白・大文字小文字はそのまま比べる)。
        #expect(library.collections.createCollection(
            name: " Series ", inLibraryID: first.id, items: pendingItems([book])
        ) == nil)
        #expect(library.collections.hasCollectionNamed("series", inLibraryID: first.id) == false)
        // 別のライブラリなら同じ名前でよい。
        #expect(library.collections.createCollection(
            name: "Series", inLibraryID: second.id, items: pendingItems([book])
        ) != nil)
    }

    @Test("本が1冊も入らないコレクションは作らない")
    func anEmptyCollectionIsNeverCreated() throws {
        let library = try InMemoryLibrary(label: "collections-empty")
        defer { library.close() }
        let target = try #require(library.collections.libraries.first)
        #expect(library.collections.createCollection(name: "Empty", inLibraryID: target.id, items: []) == nil)
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).isEmpty)
    }

    @Test("同じコレクションに同じ本は1つだけ(パス一致・iノード一致のどちらでも)")
    func aBookIsAddedToACollectionOnlyOnce() throws {
        let library = try InMemoryLibrary(label: "collections-duplicates")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-duplicates")
        let book = try makeBookFolder(temporary, named: "book-a")
        let other = try makeBookFolder(temporary, named: "book-b")
        let target = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems([book, book, other])
        ))
        #expect(library.collections.itemCount(inCollectionID: collection.id) == 2)

        // 同じパスをもう一度。
        #expect(library.collections.add(pendingItems([book]), toCollectionID: collection.id).isEmpty)
        #expect(library.collections.itemCount(inCollectionID: collection.id) == 2)

        // パスは違うが同じ実体(iノードが一致する)を指すブックマークも弾く。
        let identifier = try #require(FileNodeIdentifier.current(for: book))
        let sameNodeDifferentPath = CollectionStore.PendingItem(
            url: temporary.file("moved-away"),
            bookmarkData: Data([0x01]), title: "moved-away", identifier: identifier
        )
        #expect(library.collections.add([sameNodeDifferentPath], toCollectionID: collection.id).isEmpty)
        #expect(library.collections.itemCount(inCollectionID: collection.id) == 2)
    }

    // MARK: - 移動

    @Test("コレクションは別のライブラリへ移せる。同名が居る先へは移せない")
    func acollectionMovesBetweenLibraries() throws {
        let library = try InMemoryLibrary(label: "collections-move-collection")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-move-collection")
        let home = try #require(library.collections.libraries.first)
        let away = try #require(library.collections.createLibrary(name: "CG"))
        let book = try makeBookFolder(temporary, named: "book")
        let shelf = try #require(library.collections.createCollection(
            name: "シリーズ", inLibraryID: home.id, items: pendingItems([book])
        ))

        #expect(library.collections.canMove(collectionID: shelf.id, toLibraryID: away.id))
        #expect(library.collections.move(collectionID: shelf.id, toLibraryID: away.id))
        #expect(library.collections.collections(inLibraryID: home.id, sort: .nameAscending).isEmpty)
        #expect(library.collections.collections(inLibraryID: away.id, sort: .nameAscending).map(\.name) == ["シリーズ"])
        // 中の本は付いていく。
        #expect(library.collections.itemCount(inCollectionID: shelf.id) == 1)

        // 移した先に同名が居るときは動かさない(同じライブラリ内で名前は重複させない)。
        let other = try makeBookFolder(temporary, named: "other")
        let clash = try #require(library.collections.createCollection(
            name: "シリーズ", inLibraryID: home.id, items: pendingItems([other])
        ))
        #expect(library.collections.canMove(collectionID: clash.id, toLibraryID: away.id) == false)
        #expect(library.collections.move(collectionID: clash.id, toLibraryID: away.id) == false)
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e-C ―― 前に取った値を読むと必ず通った)。
        #expect(library.collections.collection(withID: clash.id)?.libraryID == home.id)

        // いま居るライブラリへは移せない。
        #expect(library.collections.canMove(collectionID: shelf.id, toLibraryID: away.id) == false)
    }

    @Test("コレクションはまとめて移せる。1つでも同名が居たら1つも動かさない")
    func collectionsMoveTogetherOrNotAtAll() throws {
        let library = try InMemoryLibrary(label: "collections-move-many")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-move-many")
        let home = try #require(library.collections.libraries.first)
        let away = try #require(library.collections.createLibrary(name: "CG"))
        let first = try #require(library.collections.createCollection(
            name: "A", inLibraryID: home.id, items: pendingItems([try makeBookFolder(temporary, named: "a")])
        ))
        let second = try #require(library.collections.createCollection(
            name: "B", inLibraryID: home.id, items: pendingItems([try makeBookFolder(temporary, named: "b")])
        ))

        #expect(library.collections.move(collectionIDs: [first.id, second.id], toLibraryID: away.id))
        #expect(library.collections.collections(inLibraryID: home.id, sort: .nameAscending).isEmpty)
        #expect(
            library.collections.collections(inLibraryID: away.id, sort: .nameAscending).map(\.name) == ["A", "B"]
        )

        // 移した先に同名が1つでも居たら、選んだぶんは1つも動かさない。
        let third = try #require(library.collections.createCollection(
            name: "A", inLibraryID: home.id, items: pendingItems([try makeBookFolder(temporary, named: "c")])
        ))
        let fourth = try #require(library.collections.createCollection(
            name: "C", inLibraryID: home.id, items: pendingItems([try makeBookFolder(temporary, named: "d")])
        ))
        #expect(library.collections.move(collectionIDs: [third.id, fourth.id], toLibraryID: away.id) == false)
        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e-C ―― 前に取った値を読むと必ず通った)。
        #expect(library.collections.collection(withID: third.id)?.libraryID == home.id)
        #expect(library.collections.collection(withID: fourth.id)?.libraryID == home.id)

        // 空の指定は何もしない。
        #expect(library.collections.move(collectionIDs: [], toLibraryID: away.id) == false)
    }

    // MARK: - 自動登録フォルダ

    @Test("自動登録フォルダは設定・変更・クリアでき、クリアしても中の本は残る")
    func theAutoAddFolderIsStoredAndClearedWithoutTouchingTheBooks() async throws {
        let library = try InMemoryLibrary(label: "collections-auto-folder")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-auto-folder")
        let home = try #require(library.collections.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let shelf = try temporary.directory("shelf")
        let collection = try #require(library.collections.createCollection(
            name: "Shelf", inLibraryID: home.id, items: pendingItems([book])
        ))
        #expect(collection.autoFolderURL == nil)
        #expect(library.collections.autoFolderTargets().isEmpty)

        library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(shelf, registeringIn: nil).folder, forCollectionID: collection.id)

        #expect(library.collections.collection(withID: collection.id)?.autoFolderURL?.path == shelf.path)
        let targets = library.collections.autoFolderTargets()
        #expect(targets.count == 1)
        #expect(targets.first?.id == collection.id)
        #expect(targets.first?.folder.path == shelf.path)

        // アプリの中で名前を変えたら付いていく(2026-09-22 の監査)。
        let renamed = temporary.file("shelf-renamed")
        #expect(library.collections.relocateAutoFolders(using: FileSystemChange(relocations: [.init(from: shelf, to: renamed)])))
        #expect(library.collections.collection(withID: collection.id)?.autoFolderURL?.path == renamed.path)

        library.collections.setAutoFolder(nil, forCollectionID: collection.id)

        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e-C ―― 前に取った値を読むと必ず通った)。
        #expect(library.collections.collection(withID: collection.id)?.autoFolderURL == nil)
        #expect(library.collections.autoFolderTargets().isEmpty)
        // クリアは設定を外すだけ。それまでに入った本はそのまま残る。
        #expect(library.collections.itemCount(inCollectionID: collection.id) == 1)
    }

    @Test("走査が渡すURLからは、既に入っている本が落ちる")
    func alreadyRegisteredBooksAreFilteredOutBeforeMakingBookmarks() throws {
        let library = try InMemoryLibrary(label: "collections-auto-folder-filter")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-auto-folder-filter")
        let home = try #require(library.collections.libraries.first)
        let first = try makeBookFolder(temporary, named: "first")
        let second = try makeBookFolder(temporary, named: "second")
        let collection = try #require(library.collections.createCollection(
            name: "Shelf", inLibraryID: home.id, items: pendingItems([first])
        ))

        #expect(
            library.collections.unregisteredURLs([first, second], inCollectionID: collection.id).map(\.path)
                == [second.path]
        )

        _ = library.collections.add(pendingItems([second]), toCollectionID: collection.id)

        #expect(library.collections.unregisteredURLs([first, second], inCollectionID: collection.id).isEmpty)
    }

    // MARK: - 削除

    @Test("ライブラリを消すと、配下のコレクション・本・カバー画像まで消える")
    func deletingALibraryCascadesToItsCoversOnDisk() async throws {
        let library = try InMemoryLibrary(label: "collections-cascade")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-cascade")
        let book = try makeBookFolder(temporary, named: "book-a")
        // 消される側のライブラリ。既定のライブラリが残るので削除が通る。
        let target = try #require(library.collections.createLibrary(name: "Doomed"))
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems([book])
        ))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)
        try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: item.id)
        let coverURL = library.collectionCovers.url(for: item.id)
        #expect(FileManager.default.fileExists(atPath: coverURL.path))

        library.collections.delete(libraryID: target.id)

        #expect(library.collections.libraries.contains { $0.id == target.id } == false)
        #expect(library.collections.collection(withID: collection.id) == nil)
        #expect(library.collections.item(withID: item.id) == nil)
        await waitUntil { !FileManager.default.fileExists(atPath: coverURL.path) }
    }

    @Test("コレクションをまとめて削除すると、選んだぶんだけがカバー画像ごと消える")
    func deletingSeveralCollectionsAtOnceLeavesTheRestAlone() async throws {
        let library = try InMemoryLibrary(label: "collections-bulk-delete")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-bulk-delete")
        let target = try #require(library.collections.libraries.first)

        var doomedCoverURLs: [URL] = []
        var doomed: [BookCollectionValue] = []
        for name in ["A", "B"] {
            let book = try makeBookFolder(temporary, named: "book-\(name)")
            let collection = try #require(library.collections.createCollection(
                name: name, inLibraryID: target.id, items: pendingItems([book])
            ))
            let item = try #require(library.collections.items(inCollectionID: collection.id).first)
            try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: item.id)
            doomedCoverURLs.append(library.collectionCovers.url(for: item.id))
            doomed.append(collection)
        }
        let keptBook = try makeBookFolder(temporary, named: "book-kept")
        let kept = try #require(library.collections.createCollection(
            name: "Kept", inLibraryID: target.id, items: pendingItems([keptBook])
        ))
        #expect(doomedCoverURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        library.collections.delete(collectionIDs: doomed.map(\.id))

        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name) == ["Kept"])
        #expect(library.collections.collection(withID: kept.id) != nil)
        await waitUntil {
            doomedCoverURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    @Test("本をまとめてコレクションから外しても、外さなかった本とその実体は残る")
    func removingSeveralBooksAtOnceLeavesTheRestAlone() async throws {
        let library = try InMemoryLibrary(label: "collections-bulk-remove")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-bulk-remove")
        let books = try ["a", "b", "c"].map { try makeBookFolder(temporary, named: "book-\($0)") }
        let target = try #require(library.collections.libraries.first)
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems(books)
        ))
        let removed = Array(library.collections.items(inCollectionID: collection.id, sort: .nameAscending).prefix(2))
        let coverURLs = removed.map { library.collectionCovers.url(for: $0.id) }
        for item in removed {
            try await library.collectionCovers.write(PageImageFactory.cgImage(number: 1), for: item.id)
        }

        library.collections.remove(itemIDs: removed.map(\.id))

        #expect(library.collections.items(inCollectionID: collection.id, sort: .nameAscending).map(\.title) == ["book-c"])
        await waitUntil { coverURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } }
        // 本の実体には触れない(コレクションから外すだけ)。
        #expect(books.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test("「保存データの削除」からの一括削除は、その本の登録だけを全コレクションから外す")
    func removingABookLeavesTheOtherBooksAlone() throws {
        let library = try InMemoryLibrary(label: "collections-remove-book")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-remove-book")
        let book = try makeBookFolder(temporary, named: "book-a")
        let other = try makeBookFolder(temporary, named: "book-b")
        let target = try #require(library.collections.libraries.first)
        let first = try #require(library.collections.createCollection(
            name: "A", inLibraryID: target.id, items: pendingItems([book, other])
        ))
        let second = try #require(library.collections.createCollection(
            name: "B", inLibraryID: target.id, items: pendingItems([book])
        ))
        #expect(library.collections.membershipCount(forBookID: book.path) == 2)

        library.collections.removeItems(forBookID: book.path)

        #expect(library.collections.membershipCount(forBookID: book.path) == 0)
        #expect(library.collections.items(inCollectionID: first.id).map(\.bookID) == [other.path])
        #expect(library.collections.items(inCollectionID: second.id).isEmpty)
    }

    @Test("deleteAll はライブラリ・コレクション・本をすべて消し、既定のライブラリを作り直す")
    func deleteAllStartsOverWithOneLibrary() throws {
        let library = try InMemoryLibrary(label: "collections-delete-all")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-delete-all")
        let book = try makeBookFolder(temporary, named: "book-a")
        let target = try #require(library.collections.createLibrary(name: "Doujinshi"))
        _ = library.collections.createCollection(name: "Series", inLibraryID: target.id, items: pendingItems([book]))

        library.collections.deleteAll()

        #expect(library.collections.libraries.count == 1)
        #expect(library.collections.allRegisteredBookIDs().isEmpty)
    }

    // MARK: - 移動・リネームへの追従

    // MARK: - 見つからない本の掃除

    @Test("掃除の対象は、ボリュームが健在で実体が無い本だけ")
    func theSweepOnlyTakesBooksThatAreTrulyGone() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep")
        let target = try #require(library.collections.libraries.first)
        let gone = try makeBookFolder(temporary, named: "gone")
        let alive = try makeBookFolder(temporary, named: "alive")
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems([gone, alive])
        ))
        try FileManager.default.removeItem(at: gone)

        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()

        let sweep = library.collections.missingBookSweep()
        #expect(sweep.books.map(\.title) == ["gone"])
        #expect(sweep.books.first?.collectionName == "Series")
        // 1冊残るのでコレクションは消えない。
        #expect(sweep.emptiedCollectionNames.isEmpty)

        library.collections.applyMissingBookSweep(sweep)
        #expect(library.collections.items(inCollectionID: collection.id).map(\.title) == ["alive"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).count == 1)
    }

    @Test("本が全部なくなるコレクションは、コレクションごと消える(自動登録フォルダがあっても)")
    func anEmptiedCollectionIsRemovedToo() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-empty")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep-empty")
        let target = try #require(library.collections.libraries.first)
        let gone = try makeBookFolder(temporary, named: "gone")
        let other = try makeBookFolder(temporary, named: "kept")
        let emptied = try #require(library.collections.createCollection(
            name: "Emptied", inLibraryID: target.id, items: pendingItems([gone])
        ))
        // 自動登録フォルダを持つコレクションも同じ扱いにする(ユーザーの指定 2026-09-10。
        // フォルダの指定も一緒に失われることは承知の上)。
        library.collections.setAutoFolder(await CollectionStore.AutoFolder.prepared(temporary.url, registeringIn: nil).folder, forCollectionID: emptied.id)
        _ = try #require(library.collections.createCollection(
            name: "Kept", inLibraryID: target.id, items: pendingItems([other])
        ))
        try FileManager.default.removeItem(at: gone)

        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()

        let sweep = library.collections.missingBookSweep()
        #expect(sweep.emptiedCollectionNames == ["Emptied"])

        library.collections.applyMissingBookSweep(sweep)
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name) == ["Kept"])
    }

    @Test("掃除の一覧はチェックした本だけを外し、本が残るコレクションは消さない。⌘Z 1 回で全部戻る")
    func theSweepRemovesOnlyCheckedBooksAndIsUndoable() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-checked")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep-checked")
        let target = try #require(library.collections.libraries.first)
        let first = try makeBookFolder(temporary, named: "first")
        let second = try makeBookFolder(temporary, named: "second")
        let lone = try makeBookFolder(temporary, named: "lone")
        let pair = try #require(library.collections.createCollection(
            name: "Pair", inLibraryID: target.id, items: pendingItems([first, second])))
        _ = try #require(library.collections.createCollection(
            name: "Lone", inLibraryID: target.id, items: pendingItems([lone])))
        for url in [first, second, lone] { try FileManager.default.removeItem(at: url) }
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()

        let sweep = library.collections.missingBookSweep()
        #expect(Set(sweep.emptiedCollectionNames) == ["Pair", "Lone"])
        // 「second」のチェックを外す: Pair は本が残るので消えない。Lone は空になって消える。
        let checked = Set(sweep.books.filter { $0.title != "second" }.map(\.id))
        let undo = DataUndoStack()
        DataUndoStack.applyMissingBookSweep(
            sweep, books: checked, collections: [], in: library.collections, recordingOn: undo)
        #expect(library.collections.items(inCollectionID: pair.id).map(\.title) == ["second"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name) == ["Pair"])

        undo.undo()
        #expect(Set(library.collections.items(inCollectionID: pair.id).map(\.title)) == ["first", "second"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name) == ["Lone", "Pair"])
    }

    @Test("ボリュームを外しているだけの本は掃除に入らない")
    func booksOnAnAbsentVolumeAreNeverSwept() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-volume")
        defer { library.close() }
        let target = try #require(library.collections.libraries.first)
        // 外付けにある本を再現する ―― 付いていない /Volumes/<名前> の下の本(2026-12-06 から、ボリュームの有無は同定の記録の
        // 判定が、ブックマークのデータ → 記録したパスの順で見る。ブックマークは読めないものにして、パスで見させる)。
        let absent = URL(filePath: "/Volumes/qooViewerTest-absent-\(UUID().uuidString)/on-external", directoryHint: .isDirectory)
        let pending = CollectionStore.PendingItem(
            url: absent, bookmarkData: Data(repeating: 0xAB, count: 64), title: "on-external", identifier: nil)
        let collection = try #require(library.collections.createCollection(name: "Series", inLibraryID: target.id, items: [pending]))
        let item = try #require(library.collections.items(inCollectionID: collection.id).first)

        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()

        #expect(library.collections.cachedLocation(forItemID: item.id) == .volumeUnavailable)
        #expect(library.collections.missingBookSweep().isEmpty)
    }

    @Test("掃除を実行するまでに消えていた本は飛ばす(別のウインドウが先に消した場合)")
    func theSweepSkipsBooksThatAreAlreadyGoneFromTheCollection() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-race")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep-race")
        let target = try #require(library.collections.libraries.first)
        let gone = try makeBookFolder(temporary, named: "gone")
        let alive = try makeBookFolder(temporary, named: "alive")
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems([gone, alive])
        ))
        try FileManager.default.removeItem(at: gone)
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()
        let sweep = library.collections.missingBookSweep()

        // 確認シートを開いている間に、その本が別のウインドウで外された。
        let goneItem = try #require(library.collections.items(inCollectionID: collection.id).first { $0.title == "gone" })
        library.collections.remove(itemIDs: [goneItem.id])

        // 残っている本を巻き込まない(数え直さず、idで引けたものだけを消す)。
        library.collections.applyMissingBookSweep(sweep)
        #expect(library.collections.items(inCollectionID: collection.id).map(\.title) == ["alive"])
    }

    @Test("シートで名指ししていないコレクションは、実行までに空になっても消さない(2026-10-04 の監査 H-12)")
    func theSweepDeletesOnlyTheCollectionsItNamed() async throws {
        let library = try InMemoryLibrary(label: "collections-sweep-named")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sweep-named")
        let target = try #require(library.collections.libraries.first)
        let gone = try makeBookFolder(temporary, named: "gone")
        let alive = try makeBookFolder(temporary, named: "alive")
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems([gone, alive])
        ))
        try FileManager.default.removeItem(at: gone)
        library.collections.scheduleExistenceRefresh()
        await library.collections.settleExistenceRefresh()
        let sweep = library.collections.missingBookSweep()
        // 1 冊残るので、シートは「コレクションも消える」とは言っていない。
        #expect(sweep.emptiedCollectionNames.isEmpty)

        // 確認シートを開いている間に、残りの本が別のウインドウで外された。
        let aliveItem = try #require(library.collections.items(inCollectionID: collection.id).first { $0.title == "alive" })
        library.collections.remove(itemIDs: [aliveItem.id])

        library.collections.applyMissingBookSweep(sweep)
        #expect(library.collections.items(inCollectionID: collection.id).isEmpty)
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name) == ["Series"])
    }

    // MARK: - 並び順

    @Test("コレクションと本の並びは、指定した基準と向きに従う")
    func sortingFollowsTheRequestedOrder() throws {
        let library = try InMemoryLibrary(label: "collections-sort")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sort")
        let target = try #require(library.collections.libraries.first)
        let bookB = try makeBookFolder(temporary, named: "b-book")
        let bookA = try makeBookFolder(temporary, named: "a-book")

        // 作成順は Zebra → Alpha。追加順は b → a。
        let zebra = try #require(library.collections.createCollection(
            name: "Zebra", inLibraryID: target.id, items: pendingItems([bookB])
        ))
        _ = library.collections.add(pendingItems([bookA]), toCollectionID: zebra.id)
        _ = try #require(library.collections.createCollection(
            name: "Alpha", inLibraryID: target.id, items: pendingItems([bookA])
        ))

        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name)
            == ["Alpha", "Zebra"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameDescending).map(\.name)
            == ["Zebra", "Alpha"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .dateAddedAscending).map(\.name)
            == ["Zebra", "Alpha"])
        #expect(library.collections.collections(inLibraryID: target.id, sort: .dateAddedDescending).map(\.name)
            == ["Alpha", "Zebra"])

        #expect(library.collections.items(inCollectionID: zebra.id, sort: .nameAscending).map(\.title)
            == ["a-book", "b-book"])
        #expect(library.collections.items(inCollectionID: zebra.id, sort: .dateAddedAscending).map(\.title)
            == ["b-book", "a-book"])
        // 本には「更新日時」が無いので、追加日時と同じ並びになる(items(inCollectionID:sort:) のコメント)。
        #expect(library.collections.items(inCollectionID: zebra.id, sort: .dateUpdatedAscending).map(\.title)
            == ["b-book", "a-book"])
    }

    @Test("「タイトル」順は書誌のタイトルで並び、登録し直せばその場で並びが変わる")
    func sortingByTitleFollowsTheBookMetadata() throws {
        let library = try InMemoryLibrary(label: "collections-sort-title")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sort-title")
        let target = try #require(library.collections.libraries.first)
        let books = try ["a-book", "b-book", "c-book"].map {
            try makeBookFolder(temporary, named: $0)
        }
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems(books)
        ))
        let bookID = { (name: String) -> String in
            library.collections.items(inCollectionID: collection.id).first { $0.title == name }?.bookID ?? ""
        }

        // まだ何も登録していないので、タイトルはファイル名からの推測値(= ファイル名)。
        // ここで一度並べて、キャッシュに推測値を載せておく(下で捨てられることを見るため)。
        #expect(library.collections.items(inCollectionID: collection.id, sort: .titleAscending).map(\.title)
            == ["a-book", "b-book", "c-book"])

        // 「a-book」に Zulu、「c-book」に Alpha を登録すると、ファイル名の並びとは逆になる。
        library.metadata.upsert(
            bookID: bookID("a-book"), author: "", title: "Zulu", series: "", seriesIndex: ""
        )
        library.metadata.upsert(
            bookID: bookID("c-book"), author: "", title: "Alpha", series: "", seriesIndex: ""
        )

        #expect(library.collections.items(inCollectionID: collection.id, sort: .titleAscending).map(\.title)
            == ["c-book", "b-book", "a-book"])
        // 降順はその逆(同じ基準で向きだけが変わる)。
        #expect(library.collections.items(inCollectionID: collection.id, sort: .titleDescending).map(\.title)
            == ["a-book", "b-book", "c-book"])
        // 「名前」はファイル名のままで、タイトルの登録に影響されない。
        #expect(library.collections.items(inCollectionID: collection.id, sort: .nameAscending).map(\.title)
            == ["a-book", "b-book", "c-book"])
    }

    @Test("タイトルを空にして登録した本は、ファイル名で並ぶ(空文字で固まらない)")
    func aBookRegisteredWithoutATitleSortsByItsFileName() throws {
        let library = try InMemoryLibrary(label: "collections-sort-title-empty")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-sort-title-empty")
        let target = try #require(library.collections.libraries.first)
        let books = try ["m-book", "z-book"].map { try makeBookFolder(temporary, named: $0) }
        let collection = try #require(library.collections.createCollection(
            name: "Series", inLibraryID: target.id, items: pendingItems(books)
        ))
        let zBookID = try #require(library.collections.items(inCollectionID: collection.id).first { $0.title == "z-book" }?.bookID)

        // 著者だけを登録した本(タイトルは空)。空文字のまま並べると先頭へ回ってしまうため、
        // 拡張子を除いたファイル名へ落ちる(BookTitleResolverの型コメント参照)。
        library.metadata.upsert(
            bookID: zBookID, author: "著者", title: "", series: "", seriesIndex: ""
        )

        #expect(library.collections.items(inCollectionID: collection.id, sort: .titleAscending).map(\.title)
            == ["m-book", "z-book"])
    }

    // MARK: - 常に先頭/末尾に表示

    @Test("常に先頭/末尾に指定したコレクションは、並び順の向きに関わらず端に出る")
    func pinnedCollectionsStayAtTheEnds() throws {
        let library = try InMemoryLibrary(label: "collections-pin")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-pin")
        let target = try #require(library.collections.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let names = ["Alpha", "Middle", "Zebra", "未分類"]
        var created: [String: BookCollectionValue] = [:]
        for name in names {
            // #require の結果を辞書へ直に入れない ―― 代入先が Optional なので、マクロが
            // 「元から非 Optional」と誤って判断して「この #require は不要」の警告を出す
            // (CI は警告をエラーにする)。いったん let で受ける。
            let collection = try #require(library.collections.createCollection(
                name: name, inLibraryID: target.id, items: pendingItems([book])
            ))
            created[name] = collection
        }

        library.collections.setPinnedCollection(collectionID: created["未分類"]?.id, atStart: true, inLibraryID: target.id)
        library.collections.setPinnedCollection(collectionID: created["Zebra"]?.id, atStart: false, inLibraryID: target.id)

        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameAscending).map(\.name)
            == ["未分類", "Alpha", "Middle", "Zebra"])
        // 向きを逆にしても端の2つは動かない(間だけが入れ替わる)。
        #expect(library.collections.collections(inLibraryID: target.id, sort: .nameDescending).map(\.name)
            == ["未分類", "Middle", "Alpha", "Zebra"])
        // 書き出しが使う「指定を無視した純粋な並び」(applyingPins: false)。
        #expect(
            library.collections
                .collections(inLibraryID: target.id, sort: .nameAscending, applyingPins: false).map(\.name)
                == ["Alpha", "Middle", "Zebra", "未分類"]
        )
    }

    @Test("同じコレクションを先頭と末尾の両方には指定できない(元の側が外れる)")
    func aCollectionCannotBePinnedToBothEnds() throws {
        let library = try InMemoryLibrary(label: "collections-pin-both")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-pin-both")
        let target = try #require(library.collections.libraries.first)
        let book = try makeBookFolder(temporary, named: "book")
        let collection = try #require(library.collections.createCollection(
            name: "未分類", inLibraryID: target.id, items: pendingItems([book])
        ))

        library.collections.setPinnedCollection(collectionID: collection.id, atStart: true, inLibraryID: target.id)
        library.collections.setPinnedCollection(collectionID: collection.id, atStart: false, inLibraryID: target.id)

        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。
        #expect(library.collections.library(withID: target.id)?.pinnedFirstCollectionID == nil)
        #expect(library.collections.pinnedLastCollection(inLibraryID: target.id)?.name == "未分類")
    }

    @Test("指定したコレクションを削除・別のライブラリへ移すと、指定は外れる")
    func pinsAreClearedWhenTheCollectionLeaves() throws {
        let library = try InMemoryLibrary(label: "collections-pin-clear")
        defer { library.close() }
        let temporary = try TemporaryDirectory("collections-pin-clear")
        let home = try #require(library.collections.libraries.first)
        let away = try #require(library.collections.createLibrary(name: "別の棚"))
        let book = try makeBookFolder(temporary, named: "book")
        let moving = try #require(library.collections.createCollection(
            name: "移すほう", inLibraryID: home.id, items: pendingItems([book])
        ))
        let deleting = try #require(library.collections.createCollection(
            name: "消すほう", inLibraryID: home.id, items: pendingItems([book])
        ))

        library.collections.setPinnedCollection(collectionID: moving.id, atStart: true, inLibraryID: home.id)
        library.collections.setPinnedCollection(collectionID: deleting.id, atStart: false, inLibraryID: home.id)
        // 前提: 指定が入った(後で外れたことが、写しの古い値で通ってしまわないように ―― 段 5e)。
        #expect(library.collections.library(withID: home.id)?.pinnedFirstCollectionID == moving.id)
        #expect(library.collections.library(withID: home.id)?.pinnedLastCollectionID == deleting.id)

        #expect(library.collections.move(collectionID: moving.id, toLibraryID: away.id))
        library.collections.delete(collectionID: deleting.id)

        // 窓口が返すのは値の写しなので、書いた後は取り直す(2026-12-08、段 5e)。指定は書いてから取り直した値で確かめる(前提)。
        let homeAfter = try #require(library.collections.library(withID: home.id))
        #expect(homeAfter.pinnedFirstCollectionID == nil)
        #expect(homeAfter.pinnedLastCollectionID == nil)
        // 移した先で勝手に固定されることもない。
        #expect(library.collections.library(withID: away.id)?.pinnedFirstCollectionID == nil)
    }
}
