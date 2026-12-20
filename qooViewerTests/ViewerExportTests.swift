import CoreGraphics
import Foundation
import ImageIO
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// ビューアからの書き出し(`ViewerExport`)。保存パネルには `SheetScripting` の答える役が答える。
@MainActor
struct ViewerExportTests {
    /// 書き出した結合画像の、左半分と右半分の番号(PageImageFactory の R)。
    private func halves(of url: URL) throws -> (left: Int, right: Int) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let half = image.width / 2
        let left = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: half, height: image.height)))
        let right = try #require(image.cropping(to: CGRect(x: half, y: 0, width: half, height: image.height)))
        return (try #require(PageColorReader.number(in: left)), try #require(PageColorReader.number(in: right)))
    }

    private func isClose(_ value: Int, to expected: Int) -> Bool { abs(value - expected) <= 20 }

    @Test("結合した見開きは、渡した画面上の左右のとおりに書く")
    func mergedSpreadIsWrittenInReadingOrder() async throws {
        let harness = try ViewerHarness(label: "export-spread")
        defer { harness.close() }
        let book = try await harness.makeBook(pages: [.init("p01.png", number: 40), .init("p02.png", number: 200)])
        let viewer = await harness.open(book)
        let output = harness.temporary.file("spread.png")
        let responder = ScriptedSheetResponder(replies: [.choose([output])])
        let export = ViewerExport()
        SheetScripting.$responder.withValue(responder) {
            // 右から左へ読む本: 左に 2 ページ目、右に 1 ページ目。
            export.exportImage(.mergedSpread(leftIndex: 1, rightIndex: 0), from: viewer, preferences: harness.preferences, window: WeakWindowBox())
        }
        #expect(await eventuallyHere { FileManager.default.fileExists(atPath: output.path) || export.imageErrorMessage != nil })
        #expect(export.imageErrorMessage == nil)
        let written = try halves(of: output)
        #expect(isClose(written.left, to: 200) && isClose(written.right, to: 40))
        #expect(responder.presentations.map(\.kind) == [.savePanel])
    }

    @Test("待っている間にページの並びが変わっても、選んだページを書く(番号ではなく鍵で引き直す)")
    func exportedPageFollowsItsKeyWhenTheOrderChanges() async throws {
        let fixture = try StackNestTestBook(pageCount: 10, label: "export-order")
        defer { fixture.close() }
        for (index, number) in [(7, UInt8(40)), (8, UInt8(200))] {
            fixture.server.respond(
                .page(index),
                with: .status(200, headers: ["Content-Type": "image/png"], body: PageImageFactory.png(number: number)))
        }
        let harness = try ViewerHarness(label: "export-order")
        defer { harness.close() }
        harness.preferences.prefetchPageCount = 0
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let keys = viewer.book.pages.map(\.sortKey)
        let output = harness.temporary.file("spread.png")
        let gate = fixture.holdPage(7)
        defer { gate.open() }
        let export = ViewerExport()
        SheetScripting.$responder.withValue(ScriptedSheetResponder(replies: [.choose([output])])) {
            export.exportImage(.mergedSpread(leftIndex: 8, rightIndex: 7), from: viewer, preferences: harness.preferences, window: WeakWindowBox())
        }
        #expect(await FileSystem.run { _ in gate.waitForArrival() })
        harness.library.layouts.setPageOrderOverride(for: viewer.book, Array(keys.reversed()))
        #expect(await eventuallyHere { viewer.book.pages.map(\.sortKey) == keys.reversed() })
        gate.open()
        #expect(await eventuallyHere { FileManager.default.fileExists(atPath: output.path) || export.imageErrorMessage != nil })
        #expect(export.imageErrorMessage == nil)
        let written = try halves(of: output)
        #expect(isClose(written.left, to: 200) && isClose(written.right, to: 40))
    }

    @Test("StackNest の本の 1 ページは、保存先を尋ねる前に取り寄せ、そのバイト列をそのまま書く")
    func stackNestPageIsFetchedBeforeAskingWhereToSave() async throws {
        let fixture = try StackNestTestBook(pageCount: 10, label: "export-remote")
        defer { fixture.close() }
        let harness = try ViewerHarness(label: "export-remote")
        defer { harness.close() }
        harness.preferences.prefetchPageCount = 0
        let viewer = await harness.openInWindow(try await FixtureBook.load(fixture.referenceURL))
        let output = harness.temporary.file("page.png")
        let gate = fixture.holdPage(8)
        defer { gate.open() }
        let responder = ScriptedSheetResponder(replies: [.choose([output])])
        let export = ViewerExport()
        SheetScripting.$responder.withValue(responder) {
            export.exportImage(.singlePage(index: 8), from: viewer, preferences: harness.preferences, window: WeakWindowBox())
        }
        #expect(await FileSystem.run { _ in gate.waitForArrival() })
        #expect(export.isPreparingImage)
        #expect(responder.presentations.isEmpty, "取り寄せている間は、まだ尋ねない")
        gate.open()
        #expect(await eventuallyHere { FileManager.default.fileExists(atPath: output.path) || export.imageErrorMessage != nil })
        #expect(export.imageErrorMessage == nil && !export.isPreparingImage)
        #expect(try Data(contentsOf: output) == PageImageFactory.png(number: 9))
        #expect(fixture.pageRequestIndices.filter { $0 == 8 }.count == 1, "取り寄せは 1 回だけ")
    }

    /// 選んだ場合・決めてある場合は、アプリの記憶(`LastUsedFolderMemory`)を読み書きするので実機で確かめる。
    @Test("本の書き出しは先に保存先を尋ね、やめたら何も出さない")
    func bookExportRequestIsNotMadeWhenTheFolderPanelIsCancelled() async throws {
        let harness = try ViewerHarness(label: "export-book")
        defer { harness.close() }
        let book = try await harness.makeBook(pageCount: 2)
        let responder = ScriptedSheetResponder(replies: [.cancel])
        let request = await SheetScripting.$responder.withValue(responder) {
            await BookExportRequest.make(
                book: book, format: .cbz, preferences: harness.preferences, bookmarkStore: harness.library.bookmarks,
                layoutStore: harness.library.layouts, metadataStore: harness.library.metadata, usesPageListCache: false)
        }
        #expect(request == nil)
        #expect(responder.presentations.map(\.kind) == [.openPanel])
    }
}
