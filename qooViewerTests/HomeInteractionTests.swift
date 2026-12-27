import AppKit
import Foundation
import SwiftUI
import Testing

@testable import qooViewer

/// ホームの操作の統一(2026-09-27。.claude/plans/home-interaction-design.md)のうち、画面を出さずに確かめられるもの。
///
/// - クリック・キーの読み方(HomeGridInteraction)―― 本棚の 2 画面とスマートライブラリが同じ規則で読む
/// - 頭文字で選ぶ(TypeSelect)
/// - 識別子の型を引数にした選択(GridSelection)
/// - 落としたものの下調べ(DroppedBooks)―― 開けないものを開きに行かない・複数の本を並びにする
@MainActor
struct HomeInteractionTests {
    // MARK: - クリック

    @Test("ふつうはクリックで選び、ダブルクリックで開く。⌘ で足す/外す、⇧ で範囲")
    func clicksSelectAndDoubleClicksOpen() {
        typealias I = HomeGridInteraction
        #expect(I.clickAction(clickCount: 1, modifiers: [], opensWithSingleClick: false) == .select(.plain))
        #expect(I.clickAction(clickCount: 2, modifiers: [], opensWithSingleClick: false) == .open)
        #expect(I.clickAction(clickCount: 1, modifiers: .command, opensWithSingleClick: false) == .select(.toggle))
        #expect(I.clickAction(clickCount: 1, modifiers: .shift, opensWithSingleClick: false) == .select(.extend))
    }

    @Test("「クリック 1 回で開く」ではクリックで開き、⌘ / ⇧ で選ぶ。ダブルクリックの 2 回目は捨てる(入った先の本を開かない)")
    func singleClickOpens() {
        typealias I = HomeGridInteraction
        #expect(I.clickAction(clickCount: 1, modifiers: [], opensWithSingleClick: true) == .open)
        #expect(I.clickAction(clickCount: 2, modifiers: [], opensWithSingleClick: true) == .ignore)
        #expect(I.clickAction(clickCount: 1, modifiers: .command, opensWithSingleClick: true) == .select(.toggle))
        #expect(I.clickAction(clickCount: 1, modifiers: .shift, opensWithSingleClick: true) == .select(.extend))
    }

    // MARK: - キー

    @Test("Return・Enter・⌘↓ で開き、⌘↑・Esc で出る。矢印・Home/End・Page は動く。⌥・⌃ 付きと ⌘ のほかのキーはメニューへ")
    func keys() {
        typealias I = HomeGridInteraction
        #expect(I.keyCommand(key: .return, characters: "\r", modifiers: []) == .open)
        #expect(I.keyCommand(key: KeyEquivalent("\u{03}"), characters: "\u{03}", modifiers: []) == .open)
        #expect(I.keyCommand(key: .downArrow, characters: "", modifiers: .command) == .open)
        #expect(I.keyCommand(key: .upArrow, characters: "", modifiers: .command) == .leave)
        #expect(I.keyCommand(key: .escape, characters: "\u{1B}", modifiers: []) == .leave)
        #expect(I.keyCommand(key: .leftArrow, characters: "", modifiers: []) == .move(.left, extending: false))
        #expect(I.keyCommand(key: .downArrow, characters: "", modifiers: .shift) == .move(.down, extending: true))
        #expect(I.keyCommand(key: .home, characters: "", modifiers: []) == .jump(.first, extending: false))
        #expect(I.keyCommand(key: .pageDown, characters: "", modifiers: .shift) == .jump(.pageDown, extending: true))
        #expect(I.keyCommand(key: KeyEquivalent("a"), characters: "a", modifiers: []) == .typeSelect("a"))
        #expect(I.keyCommand(key: KeyEquivalent("a"), characters: "a", modifiers: .command) == nil)
        #expect(I.keyCommand(key: .leftArrow, characters: "", modifiers: .option) == nil)
        #expect(I.keyCommand(key: .return, characters: "\r", modifiers: .command) == nil)
    }

    @Test("⌫(U+007F で届く)と ⌦ を削除のキーと読み、頭文字とは読まない", arguments: ["\u{7F}", "\u{F728}"] as [Character])
    func deleteKeys(character: Character) {
        let key = KeyEquivalent(character)
        #expect(HomeGridInteraction.isDelete(key))
        #expect(HomeGridInteraction.keyCommand(key: key, characters: String(character), modifiers: []) == nil)
    }

    // MARK: - 頭文字

    @Test("頭文字: 1 文字は今の位置の次から一巡、2 文字以上は先頭から。間が空いたら打ち直し。大小・全角半角は区別しない")
    func typeSelect() {
        var select = TypeSelect()
        let names = ["Alpha", "beta", "Bravo", "ｃｈａｒｌｉｅ"]
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(select.match("b", names: names, current: nil, now: start) == 1)
        #expect(select.match("b", names: names, current: 1, now: start.addingTimeInterval(0.1)) == 2)
        // 間が空いたので打ち直し(先頭から 2 文字)。
        #expect(select.match("b", names: names, current: nil, now: start.addingTimeInterval(5)) == 1)
        #expect(select.match("r", names: names, current: 1, now: start.addingTimeInterval(5.1)) == 2)
        #expect(select.match("CH", names: names, current: nil, now: start.addingTimeInterval(10)) == 3)
        #expect(select.match("z", names: names, current: nil, now: start.addingTimeInterval(20)) == nil)
    }

    // MARK: - 選択

    @Test("UUID の選択もスマートライブラリと同じ規則(⇧ で起点からの範囲、全選択、並びから消えたものを外す)")
    func uuidSelection() {
        let ids = (0..<5).map { _ in UUID() }
        var selection = GridSelection<UUID>()
        selection.click(ids[1], .plain, order: ids)
        selection.click(ids[3], .extend, order: ids)
        #expect(selection.ids == Set(ids[1...3]))
        let moved = selection.move(.right, extending: true, order: ids, columns: 5)
        #expect(moved == ids[4])
        #expect(selection.ids == Set(ids[1...4]))
        selection.prune(to: Array(ids[0...2]))
        #expect(selection.ids == Set(ids[1...2]))
        selection.selectAll(order: ids)
        #expect(selection.ids == Set(ids))
    }

    // MARK: - 落としたものの下調べ

    private func makeArchive(_ url: URL, number: UInt8) throws {
        var builder = ZipFixtureBuilder()
        builder.add("001.png", PageImageFactory.png(number: number))
        try builder.write(to: url)
    }

    @Test("1 件: 本・画像・棚・中間フォルダは開きに行き、空のフォルダ・対応しないファイルは開かない")
    func singleDroppedItem() throws {
        let temporary = try TemporaryDirectory("dropped-single")
        let book = temporary.file("01.cbz")
        try makeArchive(book, number: 1)
        let image = temporary.file("page.png")
        try PageImageFactory.png(number: 2).write(to: image)
        let note = temporary.file("readme.txt")
        try Data("memo".utf8).write(to: note)
        let empty = try temporary.directory("empty")
        let imageFolder = try temporary.directory("pictures")
        try PageImageFactory.png(number: 3).write(to: imageFolder.appendingPathComponent("001.png"))
        let shelf = try temporary.directory("shelf")
        try makeArchive(shelf.appendingPathComponent("a.cbz"), number: 4)
        let middle = try temporary.directory("middle/inner")
        try makeArchive(middle.appendingPathComponent("b.cbz"), number: 5)

        let order = SiblingBookOrder.byName
        #expect(DroppedBooks.single(book, order: order) == .open)
        #expect(DroppedBooks.single(image, order: order) == .open)
        #expect(DroppedBooks.single(imageFolder, order: order) == .open)
        #expect(DroppedBooks.single(shelf, order: order) == .open)
        #expect(DroppedBooks.single(temporary.file("middle"), order: order) == .open)
        #expect(DroppedBooks.single(note, order: order) == .nothing)
        #expect(DroppedBooks.single(empty, order: order) == .nothing)
    }

    @Test("複数: 本だけを自然順に並べ、棚は中の本に展開する。本でないもの(画像 1 枚・空のフォルダ・対応しないファイル)は数える")
    func multipleDroppedItems() async throws {
        let temporary = try TemporaryDirectory("dropped-multiple")
        let book10 = temporary.file("10.cbz")
        let book2 = temporary.file("2.cbz")
        try makeArchive(book10, number: 1)
        try makeArchive(book2, number: 2)
        let shelf = try temporary.directory("3 shelf")
        let shelfA = shelf.appendingPathComponent("a.cbz")
        let shelfB = shelf.appendingPathComponent("b.cbz")
        try makeArchive(shelfB, number: 3)
        try makeArchive(shelfA, number: 4)
        let note = temporary.file("readme.txt")
        try Data("memo".utf8).write(to: note)
        let image = temporary.file("page.png")
        try PageImageFactory.png(number: 5).write(to: image)
        let empty = try temporary.directory("empty")

        let found = await DroppedBooks.multiple([book10, note, shelf, empty, book2, image, book2], order: .byName)
        #expect(found.books.map(\.lastPathComponent) == ["2.cbz", "a.cbz", "b.cbz", "10.cbz"])
        #expect(found.skipped == 3)
    }

    @Test("Dock・Finder から渡されたもの: 本は並びにして先頭を開き、本でないものは数える。全部が画像なら 1 冊、本が無ければ開かない")
    func externalOpenPreparation() async throws {
        let temporary = try TemporaryDirectory("external-open")
        let book1 = temporary.file("1.cbz")
        let book2 = temporary.file("2.cbz")
        try makeArchive(book1, number: 1)
        try makeArchive(book2, number: 2)
        let note = temporary.file("readme.txt")
        try Data("memo".utf8).write(to: note)
        let image1 = temporary.file("a.png")
        let image2 = temporary.file("b.png")
        try PageImageFactory.png(number: 3).write(to: image1)
        try PageImageFactory.png(number: 4).write(to: image2)

        // LaunchServices が種類ごとに分けて届けた回をまとめたもの(テキストが先に来る)。
        let mixed = await ExternalOpenPreparation.prepare([note, book2, book1], order: .byName)
        #expect(mixed.request?.urls == [book1])
        #expect(mixed.request?.sequence?.entries.map(\.path) == [book1.path, book2.path])
        #expect(mixed.skipped == 1)

        let noteOnly = await ExternalOpenPreparation.prepare([note], order: .byName)
        #expect(noteOnly.request == nil)
        #expect(noteOnly.skipped == 1)

        let images = await ExternalOpenPreparation.prepare([image2, image1], order: .byName)
        #expect(images.request?.urls == [image1, image2])
        #expect(images.skipped == 0)

        let single = await ExternalOpenPreparation.prepare([book2], order: .byName)
        #expect(single.request?.urls == [book2])
        #expect(single.request?.sequence == nil)
    }

    /// 2026-10-04 の監査 O-6。「新規ウインドウで開く…」は以前、本が 1 冊も見つからないと下調べ前の要求のまま窓を作ってエラーを出した。
    /// 今は Dock・Finder と同じ下調べを通し、要求が無ければ窓を作らない。メニューがパネルの後に呼ぶ `prepareForNewWindow` を通す
    /// (2026-10-04 のレビューの R6-6 ―― 以前のテストは `prepare` の規則だけを見ていた)。パネルと窓を作るところは実機で確かめる。
    @Test("「新規ウインドウで開く…」の下調べ: 空のフォルダ 1 つ・本でないものだけなら窓を作らずに知らせ、本なら開く")
    func newWindowOpenRefusesNonBooksBeforeMakingAWindow() async throws {
        let temporary = try TemporaryDirectory("new-window-open")
        let empty = try temporary.directory("empty")
        let note = temporary.file("readme.txt")
        try Data("memo".utf8).write(to: note)
        let book = temporary.file("book.cbz")
        try makeArchive(book, number: 1)
        let locale = Locale(identifier: "en")

        guard case .refuse(let single) = await ExternalOpenPreparation.prepareForNewWindow([empty], order: .byName, locale: locale) else {
            Issue.record("空のフォルダ 1 つで窓を作ろうとした")
            return
        }
        #expect(single == locale.text("“%@” can’t be opened as a book.", "empty"))
        guard case .refuse(let several) = await ExternalOpenPreparation.prepareForNewWindow([empty, note], order: .byName, locale: locale) else {
            Issue.record("本でないものだけで窓を作ろうとした")
            return
        }
        #expect(several == locale.text("None of the items can be opened as a book."))
        guard case .open(let request) = await ExternalOpenPreparation.prepareForNewWindow([empty, book], order: .byName, locale: locale) else {
            Issue.record("本を開かなかった")
            return
        }
        #expect(request.urls.map(\.lastPathComponent) == ["book.cbz"])
    }

    @Test("まとめ直しの回は、先の回でシークレットウインドウへ回した本を入れない。全部が回した本なら何も開かず、数えもしない(O-9)")
    func externalOpenPreparationLeavesOutBooksRoutedPrivately() async throws {
        let temporary = try TemporaryDirectory("external-open-routed")
        let routedBook = temporary.file("1.cbz")
        let normalBook = temporary.file("2.cbz")
        try makeArchive(routedBook, number: 1)
        try makeArchive(normalBook, number: 2)

        // 先の回で 1.cbz を回した。まとめ直した [1, 2] からは 2 だけを開く(以前は並びの先頭の 1 がまた回され、2 はどこにも開かれなかった)。
        let merged = await ExternalOpenPreparation.prepare([routedBook, normalBook], order: .byName, excluding: [routedBook.path])
        #expect(merged.request?.urls == [normalBook])
        #expect(merged.request?.sequence == nil)
        #expect(merged.skipped == 0)

        let nothingLeft = await ExternalOpenPreparation.prepare([routedBook], order: .byName, excluding: [routedBook.path])
        #expect(nothingLeft.request == nil)
        #expect(nothingLeft.skipped == 0)
    }

    /// 2026-10-04 のレビューの R6-3。以前は回した要求の本だけを控えたので、並びの 2 冊目がまとめ直しの回でまた回され、
    /// ふつうの本がノーマルの窓で開かれなかった。
    @Test("先の回で並びごとシークレットウインドウへ回したら、まとめ直しの回は並びの本を全部除き、残りのふつうの本を開く")
    func externalOpenPreparationLeavesOutTheWholeRoutedSequence() async throws {
        let temporary = try TemporaryDirectory("external-open-routed-sequence")
        let secret1 = temporary.file("1.cbz")
        let secret2 = temporary.file("2.cbz")
        let normal = temporary.file("3.cbz")
        for (index, url) in [secret1, secret2, normal].enumerated() { try makeArchive(url, number: UInt8(index + 1)) }

        // 先の回: 1・2 が届き、並び [1, 2] の要求として回した。
        let firstBatch = await ExternalOpenPreparation.prepare([secret2, secret1], order: .byName)
        let routedRequest = try #require(firstBatch.request)
        let routed = ExternalOpenPreparation.routedPaths(of: routedRequest)
        #expect(routed == [secret1.path, secret2.path])

        // まとめ直しの回: [1, 2, 3] から 3 だけを開く。
        let merged = await ExternalOpenPreparation.prepare([secret2, secret1, normal], order: .byName, excluding: routed)
        #expect(merged.request?.urls == [normal])
        #expect(merged.request?.sequence == nil)
    }

    /// 2026-10-05 の実機確認: シークレットフォルダの本 2 冊とふつうの本 1 冊を**1 回で**まとめて受けた(先の回の下調べが終わる前に
    /// 次の回が届き、先の回が取り消された)とき、並びの先頭がシークレットの本だと並びごと回され、ふつうの本はシークレットウインドウの
    /// 「次の本へ」の先にしか無かった。並びをシークレットの本とそれ以外に分ける。
    @Test("混ざった並びはシークレットフォルダの本とそれ以外に分ける")
    func externalOpenSplitsAMixedSequenceBySecrecy() async throws {
        let temporary = try TemporaryDirectory("external-open-split-secrecy")
        let secretFolder = try temporary.directory("secret")
        let secret1 = secretFolder.appendingPathComponent("1.cbz")
        let secret2 = secretFolder.appendingPathComponent("2.cbz")
        let normal = temporary.file("3.cbz")
        for (index, url) in [secret1, secret2, normal].enumerated() { try makeArchive(url, number: UInt8(index + 1)) }
        let isSecret: (URL) -> Bool = { PlaceKey.path($0.path, isAtOrUnder: secretFolder.path) }

        let prepared = await ExternalOpenPreparation.prepare([normal, secret2, secret1], order: .byName)
        let request = try #require(prepared.request)
        let split = try #require(ExternalOpenPreparation.splitBySecrecy(request, isSecret: isSecret))
        #expect(split.secret.urls.map(\.path) == [secret1.path])
        #expect(split.secret.sequence?.entries.map(\.path) == [secret1.path, secret2.path])
        #expect(split.other.urls.map(\.path) == [normal.path])
        #expect(split.other.sequence == nil)

        // 混ざっていなければ分けない(1 つの要求のまま)。
        let onlySecret = try #require(await ExternalOpenPreparation.prepare([secret1, secret2], order: .byName).request)
        #expect(ExternalOpenPreparation.splitBySecrecy(onlySecret, isSecret: isSecret) == nil)
        let single = try #require(await ExternalOpenPreparation.prepare([normal], order: .byName).request)
        #expect(ExternalOpenPreparation.splitBySecrecy(single, isSecret: isSecret) == nil)
    }
}
