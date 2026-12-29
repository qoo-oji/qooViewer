import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// 表紙の指定(`CoverOverrideController`): 表示名・プレビュー・ページと画像の指定・既定へ戻す・切り取るときに残す位置(2026-12-28)。
@MainActor
struct CoverOverrideControllerTests {
    @Test("表紙: 既定は先頭ページ。ページ・画像を指定すると名前とプレビューが替わり、既定へ戻すと戻る",
          arguments: [CoverOverrideController.Target.collectionCover, .coverImage])
    func choosingAndResettingACover(target: CoverOverrideController.Target) async throws {
        let library = try InMemoryLibrary(label: "cover-override")
        defer { library.close() }
        let temporary = try TemporaryDirectory("cover-override")
        let url = try FixtureFolder.make(at: temporary.file("book"), pages: (1...3).map { .init("00\($0).png", number: UInt8($0 * 10)) })
        let image = try FixtureFolder.make(at: temporary.file("images"), pages: [.init("chosen.png", number: 90)]).appendingPathComponent("chosen.png")
        let controller = CoverOverrideController(
            target: target, layoutStore: library.layouts, preferences: library.preferences, resolveURL: { _ in url })
        controller.usesPageListCache = false
        controller.diskCaches = BookDiskCaches(folder: DocumentFolder(testRoot: temporary.file("caches")))

        /// 表示名と、プレビューに写っているページの番号。
        func shown() async throws -> (name: String, number: Int?) {
            let preview = await controller.coverPreviewImage(forBookID: url.path, maxPixelSize: 200)
            // 指定を変えた知らせが後から届くと名前の控えを捨てるので、画面(`coverNameTaskID`)と同じく求め直す。
            #expect(await eventuallyHereAwaiting {
                await controller.refreshCoverName(forBookID: url.path)
                return controller.resolvedCoverNames[url.path] != nil
            })
            return (controller.coverDisplayName(forBookID: url.path), PageColorReader.number(in: try #require(preview)))
        }
        #expect(try await shown() == ("001.png", 10))

        let book = try #require(await controller.loadBookForCoverPicker(bookID: url.path))
        defer { controller.endCoverPicker(bookID: url.path) }
        controller.setCover(forBookID: url.path, book: book, page: book.pages[1])
        #expect(controller.coverPageKey(forBookID: url.path) == book.pages[1].sortKey)
        #expect(try await shown() == ("002.png", 20))

        let responder = ScriptedSheetResponder(replies: [.choose([image])])
        SheetScripting.$responder.withValue(responder) {
            controller.chooseCoverFile(forBookID: url.path, locale: Locale(identifier: "en"))
        }
        #expect(await eventuallyHere {
            let settings = library.layouts.bookLayoutSettings(forBookID: url.path)
            return (target == .coverImage ? settings?.externalCoverFileName : settings?.shelfCoverImageFileName) != nil
        })
        let chosen = try await shown()
        #expect(chosen.name == (target == .coverImage ? "chosen.png" : library.preferences.effectiveLocale.text("Selected Image")))
        #expect(chosen.number == 90)

        controller.resetCover(forBookID: url.path)
        #expect(controller.coverPageKey(forBookID: url.path) == nil)
        #expect(try await shown() == ("001.png", 10))
    }

    @Test("切り取るときに残す位置: まだ行の無い本でもすぐ反映され、待つ間に選び直せば最後の値が残る。「指定なし」で戻る")
    func cropAnchor() async throws {
        let library = try InMemoryLibrary(label: "cover-anchor")
        defer { library.close() }
        let temporary = try TemporaryDirectory("cover-anchor")
        let url = try FixtureFolder.make(at: temporary.file("book"), pages: [.init("001.png", number: 1)])
        let controller = CoverOverrideController(
            target: .collectionCover, layoutStore: library.layouts, preferences: library.preferences, resolveURL: { _ in url })
        controller.setCropAnchor(forBookID: url.path, .start)
        #expect(controller.cropAnchor(forBookID: url.path) == .start)
        controller.setCropAnchor(forBookID: url.path, .end)
        #expect(controller.cropAnchor(forBookID: url.path) == .end)
        #expect(await eventuallyHere { library.layouts.coverCropAnchor(forBookID: url.path) == .end })
        controller.setCropAnchor(forBookID: url.path, nil)
        #expect(controller.cropAnchor(forBookID: url.path) == nil)
        #expect(library.layouts.coverCropAnchor(forBookID: url.path) == nil)
    }
}
