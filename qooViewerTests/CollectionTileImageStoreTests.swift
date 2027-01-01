import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// 焼いたコレクションのタイル(Services/CollectionTileImageStore.swift)。
///
/// **保存先は必ず一時フォルダを渡すこと。** 既定は利用者の
/// `~/Library/Caches/<bundle id>/CollectionTiles/` で、テストはそこへ書いてはいけない
/// (CollectionCoverStoreTestsと同じ約束)。
struct CollectionTileImageStoreTests {
    private struct Harness {
        var covers: CollectionCoverStore
        var tiles: CollectionTileImageStore
        var directory: URL
        /// 解放されると消えるので、テストが終わるまで持っておくこと。
        var temporary: TemporaryDirectory
    }

    private func makeHarness(_ label: String) throws -> Harness {
        let temporary = try TemporaryDirectory(label)
        let covers = CollectionCoverStore(folder: DocumentFolder(testRoot: temporary.file("covers")))
        let directory = temporary.file("tiles")
        return Harness(
            covers: covers,
            tiles: CollectionTileImageStore(coverStore: covers, folder: DocumentFolder(testRoot: directory)),
            directory: directory, temporary: temporary
        )
    }

    /// 番号を色に埋めたカバーを`numbers`のぶんだけ書き、その注文書を返す。
    private func makeRequest(
        _ harness: Harness, collectionID: UUID = UUID(),
        aspectRatio: CoverAspectRatio = .portrait, numbers: [UInt8],
        anchor: CoverCropAnchor = .center
    ) async throws -> CollectionTileImageRequest {
        var cells: [CollectionTileImageRequest.Cell] = []
        for number in numbers {
            let itemID = UUID()
            try await harness.covers.write(PageImageFactory.cgImage(number: number), for: itemID)
            cells.append(
                .init(
                    itemID: itemID, anchor: anchor,
                    coverAspect: Double(PageImageFactory.width) / Double(PageImageFactory.height)
                )
            )
        }
        return CollectionTileImageRequest(
            collectionID: collectionID, aspectRatio: aspectRatio, cells: cells
        )
    }

    /// 焼いた1枚の`index`番目のセルに、どの番号のカバーが入っているか。
    private func number(inCell index: Int, of sheet: CGImage, aspectRatio: CoverAspectRatio) -> Int? {
        let rect = CollectionTileLayout.cellRect(
            index: index, inImageOfSize: (sheet.width, sheet.height), aspectRatio: aspectRatio
        )
        guard let cell = sheet.cropping(to: rect) else { return nil }
        return PageColorReader.number(in: cell)
    }

    private func fileCount(in directory: URL) -> Int {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
            .count ?? 0
    }

    // MARK: - 割り付け

    @Test("セルの矩形は、隙間も重なりも無く1枚を覆う", arguments: CoverAspectRatio.allCases)
    func theCellRectsTileTheSheet(aspectRatio: CoverAspectRatio) {
        let size = CollectionTileLayout.sheetPixelSize(aspectRatio)
        var covered = 0.0
        for index in 0..<aspectRatio.tileCellCount {
            let rect = CollectionTileLayout.cellRect(
                index: index, inImageOfSize: size, aspectRatio: aspectRatio
            )
            covered += rect.width * rect.height
            // どの矩形も画像からはみ出さない(cropping(to:)がnilを返す条件)。
            #expect(rect.minX >= 0 && rect.maxX <= Double(size.width))
            #expect(rect.minY >= 0 && rect.maxY <= Double(size.height))
        }
        #expect(covered == Double(size.width * size.height))
    }

    @Test("焼く1枚の縦横比は、札の大きさに依らない定数(列数 : 行数 ÷ 比)",
          arguments: CoverAspectRatio.allCases)
    func theSheetAspectDoesNotDependOnTheTileSize(aspectRatio: CoverAspectRatio) {
        let size = CollectionTileLayout.sheetPixelSize(aspectRatio)
        let expected = Double(aspectRatio.tileColumns) / Double(aspectRatio.tileRows) * aspectRatio.value
        let actual = Double(size.width) / Double(size.height)
        // 画素への丸め(cellPixelSizeの.rounded(.up))ぶんだけずれる。
        #expect(abs(actual - expected) < 0.01)
    }

    // MARK: - 指紋

    @Test("中身が同じなら指紋も同じ")
    func theSignatureIsStableForTheSameContent() {
        let id = UUID()
        let cells = [CollectionTileImageRequest.Cell(itemID: id, anchor: .center, coverAspect: 0.6667)]
        let first = CollectionTileImageRequest(
            collectionID: UUID(), aspectRatio: .portrait, cells: cells)
        let second = CollectionTileImageRequest(
            collectionID: UUID(), aspectRatio: .portrait, cells: cells)
        // コレクションのidは指紋に入らない(入れるとファイル名で二重に持つことになる)。
        #expect(first.signature == second.signature)
    }

    @Test("並び・切り出す位置・比・冊数が変われば指紋も変わる")
    func theSignatureFollowsEverythingThatChangesThePicture() {
        let first = UUID()
        let second = UUID()
        func request(
            _ cells: [CollectionTileImageRequest.Cell], _ aspectRatio: CoverAspectRatio = .portrait
        ) -> String {
            CollectionTileImageRequest(
                collectionID: first, aspectRatio: aspectRatio, cells: cells
            ).signature
        }
        let base = [
            CollectionTileImageRequest.Cell(itemID: first, anchor: .center, coverAspect: 0.6667),
            CollectionTileImageRequest.Cell(itemID: second, anchor: .center, coverAspect: 0.6667),
        ]
        #expect(request(base) != request(base.reversed()))
        #expect(request(base) != request(Array(base.dropLast())))
        #expect(request(base) != request(base, .square))
        var moved = base
        moved[0].anchor = .start
        #expect(request(base) != request(moved))
        var restretched = base
        restretched[1].coverAspect = 1.5
        #expect(request(base) != request(restretched))
    }

    // MARK: - 合成

    @Test("焼いた1枚には、注文どおりの並びでカバーが入る")
    func theSheetHoldsTheCoversInOrder() async throws {
        let harness = try makeHarness("tiles-compose")
        let numbers: [UInt8] = [11, 22, 33, 44, 55, 66]
        let request = try await makeRequest(harness, numbers: numbers)
        let size = CollectionTileLayout.sheetPixelSize(.portrait)

        let sheet = try #require(
            await harness.tiles.image(for: request, pixelSize: max(size.width, size.height))
        )
        for (index, expected) in numbers.enumerated() {
            let read = try #require(number(inCell: index, of: sheet, aspectRatio: .portrait))
            let difference = abs(read - Int(expected))
            // JPEGの誤差(PageColorReader.matchesと同じ許容)。
            #expect(difference <= 2, "\(index)番目のセル")
        }
    }

    @Test("余白を付けるライブラリの札は、カバーを切らずにセルいっぱいへ引き伸ばして焼く(表示側が元の比へ戻す)")
    func aPaddedSheetKeepsTheWholeCover() async throws {
        let harness = try makeHarness("tiles-compose-pad")
        // 横長(3:1)で、左・中・右の 3 等分を赤・緑・青に塗ったカバー。2:3 の枠へ中央で切ると緑しか残らない。
        let cover = try #require(Self.threeBandImage(width: 300, height: 100))
        let itemID = UUID()
        try await harness.covers.write(cover, for: itemID)
        let cells = [CollectionTileImageRequest.Cell(itemID: itemID, anchor: .center, coverAspect: 3)]
        let size = CollectionTileLayout.sheetPixelSize(.portrait)
        let pixelSize = max(size.width, size.height)

        func sheet(_ fit: CoverFit) async throws -> CGImage {
            try #require(await harness.tiles.image(
                for: CollectionTileImageRequest(collectionID: UUID(), aspectRatio: .portrait, fit: fit, cells: cells),
                pixelSize: pixelSize
            ))
        }
        func edges(of sheet: CGImage) throws -> (left: Int, right: Int) {
            let rect = CollectionTileLayout.cellRect(
                index: 0, inImageOfSize: (sheet.width, sheet.height), aspectRatio: .portrait
            )
            let cell = try #require(sheet.cropping(to: rect))
            let y = cell.height / 2
            return (try #require(Self.dominantChannel(in: cell, x: 3, y: y)),
                    try #require(Self.dominantChannel(in: cell, x: cell.width - 4, y: y)))
        }

        let padded = try edges(of: try await sheet(.pad))
        #expect(padded.left == 0, "左端は赤")
        #expect(padded.right == 2, "右端は青")
        let cropped = try edges(of: try await sheet(.crop))
        #expect(cropped.left == 1 && cropped.right == 1, "切ると中央の緑だけが残る")
    }

    @Test("余白を付けるかどうかで指紋が変わる")
    func theSignatureFollowsTheFit() {
        let cells = [CollectionTileImageRequest.Cell(itemID: UUID(), anchor: .center, coverAspect: 1.5)]
        let id = UUID()
        let crop = CollectionTileImageRequest(collectionID: id, aspectRatio: .portrait, fit: .crop, cells: cells)
        let pad = CollectionTileImageRequest(collectionID: id, aspectRatio: .portrait, fit: .pad, cells: cells)
        // 切るときの指紋は、この設定を足す前(fit を渡さない)と同じ ―― 焼いてある札がそのまま使える。
        let legacy = CollectionTileImageRequest(collectionID: id, aspectRatio: .portrait, cells: cells)
        #expect(crop.signature == legacy.signature)
        #expect(crop.signature != pad.signature)
        let byOrientation = CollectionTileImageRequest(collectionID: id, aspectRatio: .portrait, fit: .byOrientation, cells: cells)
        #expect(byOrientation.signature != pad.signature)
        #expect(byOrientation.signature != crop.signature)
    }

    /// 左・中・右の 3 等分を赤・緑・青に塗った画像。
    private static func threeBandImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let band = CGFloat(width) / 3
        for (index, color) in [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)].enumerated() {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            context.fill(CGRect(x: band * CGFloat(index), y: 0, width: band, height: CGFloat(height)))
        }
        return context.makeImage()
    }

    /// 画像の (x, y)(左上原点)の画素で、いちばん強い色の成分(0 = 赤・1 = 緑・2 = 青)。
    private static func dominantChannel(in image: CGImage, x: Int, y: Int) -> Int? {
        guard let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        let channels = Array(bytes[0..<3])
        return channels.indices.max { channels[$0] < channels[$1] }
    }

    @Test("冊数が足りない札も焼ける(空きセルは表示側が描く)")
    func aPartlyFilledTileIsStillBaked() async throws {
        let harness = try makeHarness("tiles-partial")
        let request = try await makeRequest(harness, numbers: [7, 8])
        let size = CollectionTileLayout.sheetPixelSize(.portrait)

        let sheet = try #require(
            await harness.tiles.image(for: request, pixelSize: max(size.width, size.height))
        )
        let first = try #require(number(inCell: 0, of: sheet, aspectRatio: .portrait))
        let second = try #require(number(inCell: 1, of: sheet, aspectRatio: .portrait))
        #expect(abs(first - 7) <= 2)
        #expect(abs(second - 8) <= 2)
    }

    @Test("カバーが1枚でも読めなければ焼かない(穴の空いた絵を残さない)")
    func aMissingCoverAbortsTheWholeSheet() async throws {
        let harness = try makeHarness("tiles-missing-cover")
        let written = try await makeRequest(harness, numbers: [1, 2])
        // 3枚目だけ、カバーのファイルを書いていないitemを混ぜる。
        let request = CollectionTileImageRequest(
            collectionID: written.collectionID, aspectRatio: written.aspectRatio,
            cells: written.cells + [.init(itemID: UUID(), anchor: .center, coverAspect: 0.6667)]
        )

        #expect(await harness.tiles.image(for: request, pixelSize: 256) == nil)
        #expect(fileCount(in: harness.directory) == 0)
    }

    @Test("2回目はディスクにもメモリにも残っているので、カバーを消しても戻る")
    func theSecondReadComesFromTheCache() async throws {
        let harness = try makeHarness("tiles-cached")
        let request = try await makeRequest(harness, numbers: [3, 4])
        #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)

        // 材料(カバー)を消しても、焼いたものが残っている限り描ける。
        await harness.covers.remove(request.cells.map(\.itemID))
        #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)
        // 同期の覗き見(グリッド作り直し直後の最初のフレームが使う経路)でも返る。
        let key = CollectionTileImageStore.cacheKey(request, pixelSize: 256)
        #expect(harness.tiles.cachedImage(forKey: key) != nil)
    }

    @Test("同じ札を焼き直しても、ディスクに残るのは新しいほうから2枚まで")
    func onlyTheNewestSheetsPerCollectionSurvive() async throws {
        let harness = try makeHarness("tiles-prune")
        let collectionID = UUID()
        for numbers in [[1], [1, 2], [1, 2, 3], [1, 2, 3, 4]] {
            let request = try await makeRequest(
                harness, collectionID: collectionID, numbers: numbers.map(UInt8.init))
            #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)
        }
        #expect(fileCount(in: harness.directory) == 2)
    }

    @Test("容量の上限を超えたら、作った順ではなく、最後に使ったのが古いものから捨てる")
    func trimmingDropsTheLeastRecentlyUsedSheets() async throws {
        let harness = try makeHarness("tiles-trim")
        var requests: [CollectionTileImageRequest] = []
        for (number, daysAgo) in [(UInt8(1), 9.0), (2, 8), (3, 7)] {
            let request = try await makeRequest(harness, numbers: [number])
            #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)
            let file = harness.directory.appendingPathComponent(CollectionTileImageStore.entryName(for: request))
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -daysAgo * 86400)], ofItemAtPath: file.path)
            requests.append(request)
        }
        // 開き直した後(メモリには無い)、いちばん前に作ったものを使う。
        let reopened = CollectionTileImageStore(coverStore: harness.covers, folder: DocumentFolder(testRoot: harness.directory))
        #expect(await reopened.image(for: requests[0], pixelSize: 256) != nil)

        await reopened.configure(isEnabled: true, maxTotalBytes: await reopened.totalBytes() - 1)

        let left = try FileManager.default.contentsOfDirectory(atPath: harness.directory.path)
        #expect(Set(left) == Set([requests[0], requests[2]].map(CollectionTileImageStore.entryName)))
    }

    @Test("画像にできない壊れた札には「使った」印を付けない(2027-01-01)")
    func aBrokenSheetIsNotMarkedAsUsed() async throws {
        let harness = try makeHarness("tiles-broken")
        // 材料の表紙が無いので、焼き直せない。
        let cell = CollectionTileImageRequest.Cell(itemID: UUID(), anchor: .center, coverAspect: 0.6667)
        let request = CollectionTileImageRequest(collectionID: UUID(), aspectRatio: .portrait, cells: [cell])
        let file = harness.directory.appendingPathComponent(CollectionTileImageStore.entryName(for: request))
        try FileManager.default.createDirectory(at: harness.directory, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: file)
        let old = Date(timeIntervalSinceNow: -9 * 86400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)

        #expect(await harness.tiles.image(for: request, pixelSize: 256) == nil)
        let marked = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        #expect(abs(marked.timeIntervalSince(old)) < 1)
    }

    // MARK: - 後始末

    @Test("invalidate は、そのコレクションの札をディスクからもメモリからも捨てる")
    func invalidateDropsBothCopies() async throws {
        let harness = try makeHarness("tiles-invalidate")
        let collectionID = UUID()
        let request = try await makeRequest(harness, collectionID: collectionID, numbers: [5, 6])
        #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)

        await harness.tiles.invalidate(collectionIDs: [collectionID])

        let key = CollectionTileImageStore.cacheKey(request, pixelSize: 256)
        #expect(harness.tiles.cachedImage(forKey: key) == nil)
        #expect(fileCount(in: harness.directory) == 0)
        // 材料が残っているので、次に求められたときは焼き直せる。
        #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)
    }

    @Test("sweepOrphans は、行の残っていないコレクションの札だけを消す")
    func sweepOrphansKeepsOnlyTheLivingCollections() async throws {
        let harness = try makeHarness("tiles-sweep")
        let kept = UUID()
        let orphan = UUID()
        for collectionID in [kept, orphan] {
            let request = try await makeRequest(harness, collectionID: collectionID, numbers: [9])
            #expect(await harness.tiles.image(for: request, pixelSize: 256) != nil)
        }
        // このアプリが書いたものではないファイルには触らない(CollectionCoverStoreと同じ)。
        let foreign = harness.directory.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: foreign)

        await harness.tiles.sweepOrphans(keeping: [kept])

        let names = try FileManager.default.contentsOfDirectory(
            at: harness.directory, includingPropertiesForKeys: nil
        ).map(\.lastPathComponent)
        #expect(names.contains { $0.hasPrefix(kept.uuidString) })
        #expect(!names.contains { $0.hasPrefix(orphan.uuidString) })
        #expect(names.contains("notes.txt"))
    }

    // MARK: - 復号サイズの見積もり

    @Test("切って捨てるぶんを見込んだ復号サイズ")
    func theDecodeSizeAccountsForTheCrop() {
        let target = CoverAspectRatio.portrait.value
        // 比がぴったり合っていれば、欲しい幅から高さぶんだけ見込む(長辺 = 幅 ÷ 比)。
        #expect(
            CoverImageResolver.decodePixelSize(
                croppedWidth: 100, targetAspect: target, imageAspect: target) == 150
        )
        // 横長の画像は左右を切るので、切った後に100pxが残るよう大きめに求める。
        #expect(
            CoverImageResolver.decodePixelSize(
                croppedWidth: 100, targetAspect: target, imageAspect: 1.5) > 150
        )
        // まだ比が分からない(0)ときは、枠の比とみなす。
        #expect(
            CoverImageResolver.decodePixelSize(
                croppedWidth: 100, targetAspect: target, imageAspect: 0) == 150
        )
    }

    @Test("余白を付けるときの復号サイズは、枠へ収めた絵の長辺")
    func theDecodeSizeForPaddingIsTheFittedLongSide() {
        let target = CoverAspectRatio.portrait.value
        // 幅 100 の 2:3 の枠(高さ 150)。横長の絵は幅いっぱい(100 × 50)、縦長の絵は高さいっぱい(75 × 150)。
        #expect(CoverImageResolver.decodePixelSize(
            croppedWidth: 100, targetAspect: target, imageAspect: 2, fit: .pad) == 100)
        #expect(CoverImageResolver.decodePixelSize(
            croppedWidth: 100, targetAspect: target, imageAspect: 0.5, fit: .pad) == 150)
        // 切るより小さくて済む(捨てるぶんが無い)。
        #expect(CoverImageResolver.decodePixelSize(croppedWidth: 100, targetAspect: target, imageAspect: 2, fit: .pad)
            < CoverImageResolver.decodePixelSize(croppedWidth: 100, targetAspect: target, imageAspect: 2))
    }
}
