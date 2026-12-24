import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// リソースモニタの「メモリ」の内訳(Services/MemoryUsageRegistry.swift、2026-10-11)。
///
/// 帳簿はアプリで 1 つの状態なので、**`MemoryUsageRegistry.shared` には触れない** ―― ここでは自前のインスタンスを作る
/// (アプリの中の届け出は `forCurrentProcess` を使い、テストでは nil になる)。
struct MemoryUsageRegistryTests {
    private func item(_ kind: MemoryUsageKind, _ bytes: Int, limit: Int? = nil) -> MemoryUsageItem {
        MemoryUsageItem(kind: kind, usedBytes: bytes, limitBytes: limit, count: 1)
    }

    @Test("テストの中では、アプリの中の届け出先は無い(共有の帳簿に触れない)")
    func theProcessRegistryIsAbsentUnderTests() {
        #expect(MemoryUsageRegistry.forCurrentProcess == nil)
    }

    @Test("届け出た順に持ち主ごとにまとめ、項目を足すだけの届け出は同じ持ち主の行へ足す")
    func ownersComeInRegistrationOrderWithExtrasMerged() async {
        let registry = MemoryUsageRegistry()
        let book = MemoryUsageRegistration()
        let zoom = MemoryUsageRegistration(ownerID: book.ownerID)
        let home = MemoryUsageRegistration()
        let pageImages = item(.pageImages, 10, limit: 100)
        let zoomImages = item(.zoomImages, 7)
        let thumbnails = item(.fileBrowserThumbnails, 3, limit: 50)
        book.activate(in: registry, role: .viewerBook(title: "fictional")) { [pageImages] in [pageImages] }
        home.activate(in: registry, role: .homeCaches) { [thumbnails] in [thumbnails] }
        zoom.activate(in: registry, role: nil) { [zoomImages] in [zoomImages] }

        let owners = await registry.report()
        #expect(owners.map(\.id) == [book.ownerID, home.ownerID])
        #expect(owners.first?.role == .viewerBook(title: "fictional"))
        #expect(owners.first?.items == [pageImages, zoomImages])
        #expect(owners.first?.totalBytes == 17)
        withExtendedLifetime((book, zoom, home)) {}
    }

    @Test("本体が外れたら、足すだけの届け出も出さない。end() と解放のどちらでも外れる")
    func endingOrReleasingARegistrationRemovesIt() async {
        let registry = MemoryUsageRegistry()
        let book = MemoryUsageRegistration()
        let zoom = MemoryUsageRegistration(ownerID: book.ownerID)
        book.activate(in: registry, role: .viewerBook(title: nil)) { [] }
        zoom.activate(in: registry, role: nil) { [] }
        #expect(registry.entryCount == 2)

        book.end()
        book.end()  // 何度呼んでもよい
        #expect(await registry.report().isEmpty)
        #expect(registry.entryCount == 1)

        var other: MemoryUsageRegistration? = MemoryUsageRegistration()
        other?.activate(in: registry, role: .actualSize) { [] }
        #expect(registry.entryCount == 2)
        other = nil
        #expect(registry.entryCount == 1)
        withExtendedLifetime(zoom) {}
    }

    @Test("届け出先が nil(テスト)なら何もしない")
    func activatingWithoutARegistryDoesNothing() async {
        let registration = MemoryUsageRegistration()
        registration.activate(in: nil, role: .exporting) { [] }
        registration.end()
    }

    @Test("内訳: 3 つの機能は空でも同じ順に並び、付け足しの持ち主は 0 なら出さない。見積もりは合計に足さない")
    func theBreakdownGroupsByFeature() {
        let book = MemoryUsageOwner(id: UUID(), role: .viewerBook(title: "a"), items: [item(.pageImages, 0, limit: 10)])
        let emptyCells = MemoryUsageOwner(id: UUID(), role: .pageListCells, items: [item(.cellImages, 0)])
        let cells = MemoryUsageOwner(id: UUID(), role: .smartLibraryCells, items: [item(.cellImages, 500)])
        let home = MemoryUsageOwner(id: UUID(), role: .homeCaches, items: [
            item(.fileBrowserThumbnails, 30, limit: 100), item(.collectionCovers, 20, limit: 100),
        ])
        let breakdown = MemoryUsageBreakdown(owners: [book, emptyCells, cells, home])
        #expect(breakdown.groups.map(\.feature) == [.viewer, .toolWindows, .home])
        #expect(breakdown.groups[0].owners.map(\.id) == [book.id], "本は 0 でも出す。0 の一覧は出さない")
        #expect(breakdown.groups[1].owners.isEmpty)
        #expect(breakdown.groups[2].owners.map(\.id) == [cells.id, home.id])
        #expect(breakdown.groups[2].totalBytes == 50, "一覧の見積もり(500)は足さない")
        #expect(breakdown.attributedBytes == 50)
        #expect(breakdown.bookReaderCount == 1)
    }

    @Test("内訳の無いメモリは、使用量から内訳の合計を引いた残り。負になるなら nil(数えている間に手放された)")
    func theUnattributedMemoryIsWhatIsLeft() {
        let owner = MemoryUsageOwner(id: UUID(), role: .exporting, items: [item(.pageImages, 300, limit: 1000)])
        let breakdown = MemoryUsageBreakdown(owners: [owner])
        #expect(breakdown.unattributedBytes(memoryInUse: 1000) == 700)
        #expect(breakdown.unattributedBytes(memoryInUse: 300) == 0)
        #expect(breakdown.unattributedBytes(memoryInUse: 299) == nil)
    }

    @Test("画面表示の側と共有された領域(フットプリントから外れる)を見分ける")
    func sharedPixelStorageIsRecognized() throws {
        let length = 1 << 20
        let raw = try #require(mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0))
        defer { munmap(raw, length) }
        memset(raw, 1, length)
        let address = UInt(bitPattern: raw)
        #expect(!PagePixelBuffer.isShared(at: address))

        // CoreAnimation がするのと同じ、書くまで共有する写し(透明なテストの窓に出しても共有されないので、写しを直に作る)。
        var copy: mach_vm_address_t = 0
        var current: vm_prot_t = 0, maximum: vm_prot_t = 0
        #expect(mach_vm_remap(
            mach_task_self_, &copy, mach_vm_size_t(length), 0, VM_FLAGS_ANYWHERE, mach_task_self_,
            mach_vm_address_t(address), 1, &current, &maximum, VM_INHERIT_NONE) == KERN_SUCCESS)
        defer { mach_vm_deallocate(mach_task_self_, copy, mach_vm_size_t(length)) }
        #expect(PagePixelBuffer.isShared(at: address))
    }

    @Test("解放済みの番地は、次の領域が共有されていても共有ではない")
    func freedPixelStorageIsNotShared() throws {
        // 1 つの領域の後ろ半分だけを共有し、前の半分を解放する。写しを先に作るのは、解放した番地に写しが置かれないように。
        let half = 1 << 20
        let raw = try #require(mmap(nil, half * 2, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0))
        memset(raw, 1, half * 2)
        let address = UInt(bitPattern: raw)
        var copy: mach_vm_address_t = 0
        var current: vm_prot_t = 0, maximum: vm_prot_t = 0
        #expect(mach_vm_remap(
            mach_task_self_, &copy, mach_vm_size_t(half), 0, VM_FLAGS_ANYWHERE, mach_task_self_,
            mach_vm_address_t(address) + mach_vm_address_t(half), 1, &current, &maximum, VM_INHERIT_NONE) == KERN_SUCCESS)
        munmap(raw, half)
        defer {
            munmap(raw + half, half)
            mach_vm_deallocate(mach_task_self_, copy, mach_vm_size_t(half))
        }
        #expect(!PagePixelBuffer.isShared(at: address))
        #expect(PagePixelBuffer.isShared(at: address + UInt(half)))
    }

    @Test("共有された絵はフットプリントの外に数え、サムネイルを作って読み直したら数えず、次に絵を作ればまた数える")
    func rereadPixelStorageIsBackInTheFootprint() throws {
        let buffer = try #require(PagePixelBuffer(width: 1024, height: 1024, grayscale: false, display: nil) { context in
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        })
        let pixels = try #require(Mirror(reflecting: buffer).children.first { $0.label == "pixels" }?.value as? NSData)
        // この絵の領域だけを見る(全体の合計は、並んで走るテストやホストの窓の絵で動きうる)。
        let address = UInt(bitPattern: pixels.bytes)
        #expect(PagePixelBuffer.bytesOutsideFootprint(at: address) == 0)
        var copy: mach_vm_address_t = 0
        var current: vm_prot_t = 0, maximum: vm_prot_t = 0
        #expect(mach_vm_remap(
            mach_task_self_, &copy, mach_vm_size_t(pixels.length), 0, VM_FLAGS_ANYWHERE, mach_task_self_,
            mach_vm_address_t(address), 1, &current, &maximum, VM_INHERIT_NONE) == KERN_SUCCESS)
        defer { mach_vm_deallocate(mach_task_self_, copy, mach_vm_size_t(pixels.length)) }
        #expect(PagePixelBuffer.bytesOutsideFootprint(at: address) == buffer.byteCount)
        _ = buffer.downscaled(toFit: 100)
        #expect(PagePixelBuffer.bytesOutsideFootprint(at: address) == 0)
        let image = try #require(buffer.makeImage())
        #expect(PagePixelBuffer.bytesOutsideFootprint(at: address) == buffer.byteCount)
        // 見開きの結合(拡大鏡)も画素を読む。印を付けるのは拡大鏡の側。
        #expect(ImageExporter.combinedCGImage(leftImage: image, rightImage: image) != nil)
        PagePixelBuffer.didReadPixels(of: image)
        #expect(PagePixelBuffer.bytesOutsideFootprint(at: address) == 0)
    }

    @Test("本を読む PageLoader の統計から 5 つの項目を作る(ディスクの上の入れ子の書庫は入れない)")
    func pageLoaderStatisticsBecomeItems() {
        var statistics = ResourceSnapshotFactory.statistics(
            pageImages: (100, 1000, ["p0", "p1"]), thumbnails: (20, 200), gridThumbnails: (3, 300))
        statistics.nestedArchives.inMemoryBytes = 7
        statistics.nestedArchives.inMemoryLimitBytes = 70
        statistics.nestedArchives.inMemoryArchiveCount = 1
        statistics.nestedArchives.temporaryBytes = 5000
        statistics.nestedArchives.decompressionBufferBytes = 11
        let items = MemoryUsageItem.items(from: statistics)
        #expect(items.map(\.kind) == [.pageImages, .thumbnails, .gridThumbnails, .nestedArchives, .sevenZipDecoder])
        #expect(items.map(\.usedBytes) == [100, 20, 3, 7, 11])
        #expect(items.map(\.limitBytes) == [1000, 200, 300, 70, nil])
        #expect(items.reduce(0) { $0 + $1.usedBytes } == 141)
    }

    @Test("CGImage の並びはビットマップの大きさで数える")
    func imagesAreCountedByTheirBitmaps() throws {
        let context = try #require(CGContext(
            data: nil, width: 10, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let usage = MemoryUsageItem.images(.zoomImages, [image, image])
        #expect(usage.usedBytes == image.bytesPerRow * image.height * 2)
        #expect(usage.count == 2)
    }

    @Test("一覧の帳簿は、前回の作り直しから抱えた量を答え、作り直しで 0 へ戻る")
    @MainActor
    func theCellBudgetReportsWhatItHoldsSinceTheLastRebuild() {
        var budget = LazyCellImageBudget(byteBudget: 100)
        budget.note(retainedBytes: 40, minimumCellCount: 1)
        #expect(budget.retainedByteCount == 40)
        #expect(budget.retainedCells == 1)
        budget.note(retainedBytes: 70, minimumCellCount: 1)
        #expect(budget.epoch == 1)
        #expect(budget.retainedByteCount == 0)
    }
}

/// PageLoader がリソースモニタへ毎秒届ける項目(`memoryUsageItems`)。鍵の一覧を写さない近道が、全部を写す `cacheStatistics()` からの
/// 項目と同じ値になること(2026-10-11 のレビュー)。
@MainActor
struct PageLoaderMemoryItemsTests {
    @Test("PageLoader の届ける項目は、cacheStatistics から組んだ項目と同じ")
    func memoryUsageItemsMatchTheFullStatistics() async throws {
        let temporary = try TemporaryDirectory("page-loader-memory-items")
        let directory = temporary.file("book")
        try FixtureFolder.make(at: directory, pages: (1...4).map { FixtureFolder.Page(String(format: "p%02d.png", $0), number: UInt8($0)) })
        let book = try await FixtureBook.load(directory)
        let loader = PageLoader(book: book, usesThumbnailDiskCache: false)
        _ = await loader.pageImage(at: 0)
        _ = await loader.thumbnail(at: 1)
        _ = await loader.gridThumbnail(at: 2, maxPixelSize: 128, usesDiskCache: false)

        let quick = await loader.memoryUsageItems()
        let full = MemoryUsageItem.items(from: await loader.cacheStatistics())
        #expect(quick == full)
        #expect(quick.first { $0.kind == .pageImages }?.count == 1)
        await loader.releaseAllResources()
    }
}
