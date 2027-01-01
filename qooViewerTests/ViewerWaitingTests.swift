import Combine
import Foundation
import StackNestViewerKitTesting
import Testing

@testable import qooViewer

/// ページの絵を待つ間の振る舞い: 本を替えるときの受け渡し(`ViewerHandoff`)と、ネットワークボリュームの上の本の続けたページ送り。
/// どちらも時間を決めず、読み終えた・読めなかった・待っている印が立った、の知らせで進む。
@MainActor
struct ViewerWaitingTests {
    /// 受け渡しを始め、作られたビューモデルを返す。
    private func handOver(_ book: MangaBook, to handoff: ViewerHandoff, in harness: ViewerHarness) throws -> ViewerViewModel {
        var made: ViewerViewModel?
        handoff.update(to: book) { book in
            let viewer = harness.makeViewerInWindow(book)
            made = viewer
            return viewer
        }
        return try #require(made)
    }

    @Test("最初の見開きが読めない本は、読めないと分かった時点でビューアに出る")
    func unreadableFirstSpreadIsShownAsSoonAsItFails() async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.preferences.prefetchPageCount = 0
        let book = try await harness.makeBook(pageCount: 4)
        try Data("壊れた画像".utf8).write(to: harness.temporary.file("book").appendingPathComponent("p01.png"))
        let handoff = ViewerHandoff()
        defer { handoff.discardPending() }

        let viewer = try handOver(book, to: handoff, in: harness)
        await viewer.settle()
        #expect(viewer.unreadablePageIndex == 0)
        #expect(handoff.shown?.model === viewer)
    }

    @Test("最初の見開きがなかなか届かない本は、待っている印が立つまで前の中身のまま。立ったらビューアに出る")
    func slowFirstSpreadIsShownWithTheWaitIndicator() async throws {
        let fixture = try StackNestTestBook(pageCount: 4, startPage: 0)
        defer { fixture.close() }
        let harness = try ViewerHarness()
        defer { harness.close() }
        harness.preferences.prefetchPageCount = 0
        let gates = (0..<4).map { fixture.holdPage($0) }
        defer { gates.forEach { $0.open() } }
        let handoff = ViewerHandoff()
        defer { handoff.discardPending() }

        let viewer = try handOver(try await FixtureBook.load(fixture.referenceURL), to: handoff, in: harness)
        // 出た瞬間の印を見る(`@Published` は入れる前に知らせるので、次のメインの周回で)。
        var wasWaitingWhenShown: Bool?
        let observation = handoff.$shown.dropFirst().first().receive(on: DispatchQueue.main).sink { _ in
            wasWaitingWhenShown = viewer.isWaitingForPageImage
        }
        defer { observation.cancel() }
        #expect(handoff.shown == nil)
        #expect(await eventuallyHere { wasWaitingWhenShown != nil })
        #expect(wasWaitingWhenShown == true)
        #expect(handoff.shown?.model === viewer)
        #expect(viewer.currentImages.isEmpty)

        gates.forEach { $0.open() }
        #expect(await eventuallyHere { !viewer.currentImages.isEmpty })
        #expect(!viewer.isWaitingForPageImage)
    }

    @Test("続けて送ったとき、ネットワークボリュームの上の本は通過するページを読まずに最後の目的地へ進む。手元の本は通過するページも見せる",
          arguments: [true, false])
    func queuedFlipsOnANetworkVolumeGoStraightToTheLastTarget(isRemote: Bool) async throws {
        let harness = try ViewerHarness()
        defer { harness.close() }
        if isRemote { NetworkVolumeReading.treatAsRemoteForTesting(harness.temporary.url) }
        defer { NetworkVolumeReading.endTreatingAsRemoteForTesting(harness.temporary.url) }
        harness.preferences.defaultDisplayMode = .spread
        harness.preferences.prefetchPageCount = 0
        let viewer = await harness.openInWindow(try await harness.makeBook(pageCount: 12))
        #expect(viewer.currentImages.count == 2)
        var visited: [Int] = []
        // 同じ番号の入れ直しは数えない(並んで走る別のテストの「全部の本が対象」のレイアウトの知らせでも、今の位置へ置き直す)。
        let observation = viewer.$currentIndex.removeDuplicates().dropFirst().sink { visited.append($0) }
        defer { observation.cancel() }

        // キーを続けて押した形(待ち行列に 2・4・6 が積まれる)。
        for _ in 0..<3 { viewer.advance(forward: true) }
        #expect(await eventuallyHere { viewer.currentImages.compactMap { PageColorReader.number(in: $0) } == [7, 8] })
        #expect(viewer.currentIndex == 6)
        #expect(visited == (isRemote ? [6] : [1, 2, 3, 4, 6]))
    }
}
