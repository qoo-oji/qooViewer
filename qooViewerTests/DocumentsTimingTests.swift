import Foundation
import Testing
@testable import qooViewer

/// 段 10 の前後の計測(計画 .claude/plans/db-stage10-documents-plan-2026-12-16.md の表 1 の 5・表 6「読み書きのスレッド」)。
/// 前の数は 7b5b306e の作業ツリーで同じテストを流して取る(置き場の作り方の 1 行 `makeThumbnailCache` だけが違う)。
/// 結果はテストの添付と標準出力の `S10TIMING` の行。時間は合否にしない(テストは時間で落とさない決まり)。
@MainActor
@Suite(.serialized)
struct DocumentsTimingTests {
    private static func report(_ line: String) {
        Attachment.record(Data(("S10TIMING " + line).utf8), named: "S10TIMING.txt")
        print("S10TIMING " + line)
    }

    private static func makeThumbnailCache(_ directory: URL) -> ThumbnailDiskCache {
        ThumbnailDiskCache(folder: DocumentFolder(testRoot: directory))
    }

    /// 表紙の元画像 1,000 枚の削除(LayoutStore.clearShelfCover)と、規則の 1,000 回の保存(MetadataRulesStore.save)の間、
    /// メインが使った時間(合計と 1 回の最大)。
    @Test func documentWorkLeavesTheMainActorFree() async throws {
        let library = try InMemoryLibrary(label: "s10-main")
        defer { library.close() }
        let count = 1_000
        let image = PageImageFactory.jpeg(number: 1)
        let bookIDs = (0..<count).map { "/s10-books/\($0).cbz" }
        for bookID in bookIDs {
            try await library.layouts.setShelfCoverImage(forBookID: bookID, anchors: nil, data: image)
        }
        let clock = ContinuousClock()
        var longest = Duration.zero
        let clear = clock.measure {
            for bookID in bookIDs {
                let one = clock.measure { library.layouts.clearShelfCover(forBookID: bookID) }
                longest = max(longest, one)
            }
        }
        Self.report("clearShelfCover x\(count): main total \(clear), longest \(longest)")

        let rules = library.metadataRules
        var longestSave = Duration.zero
        let save = clock.measure {
            for _ in 0..<count {
                let one = clock.measure { rules.save() }
                longestSave = max(longestSave, one)
            }
        }
        Self.report("rules.save x\(count): main total \(save), longest \(longestSave)")
    }

    /// サムネイル 5,000 枚の書き込みと読み出しにかかった時間(協調スレッドプールから FileSystem へ移した前後)。
    @Test func cacheReadsThroughFileIO() async throws {
        let temporary = try TemporaryDirectory("s10-thumbnails")
        let cache = Self.makeThumbnailCache(temporary.file("thumbnails"))
        await cache.configure(isEnabled: true, maxTotalBytes: 2_000 * 1024 * 1024, generation: 1)
        let image = try #require(ImageDecoder.decode(PageImageFactory.png(number: 3), maxPixelSize: 240))
        let key = ThumbnailDiskCache.BookKey(
            bookID: "/s10-books/thumbnails.cbz", modificationDate: nil, fileSize: nil,
            contrastCorrectionEnabled: false, maxPixelSize: 240
        )
        let count = 5_000
        let clock = ContinuousClock()
        let write = await clock.measure {
            await withTaskGroup(of: Void.self) { group in
                for index in 0..<count {
                    group.addTask { await cache.store(image, bookKey: key, pageID: "\(index)") }
                }
            }
        }
        var hits = 0
        let read = await clock.measure {
            hits = await withTaskGroup(of: Bool.self) { group in
                for index in 0..<count {
                    group.addTask { await cache.thumbnail(bookKey: key, pageID: "\(index)") != nil }
                }
                return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
        }
        #expect(hits == count)
        Self.report("thumbnails x\(count): write \(write), read \(read)")
    }
}
