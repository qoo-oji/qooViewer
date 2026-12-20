import CoreGraphics
import Foundation
import Testing

@testable import qooViewer

/// `PageLoader` の中だけで使う 2 つの値(`PageSizeTable`・`PDFDocumentCache`)の決まり。
struct PageLoaderPartsTests {
    private func page(_ name: String, inArchive: Bool) -> PageRef {
        let root = URL(filePath: "/synthetic/book.cbz", directoryHint: .notDirectory)
        return PageRef(
            id: name, sortKey: "key/\(name)",
            source: inArchive
                ? .archive(locator: ArchiveLocator(rootURL: root), entryPath: name)
                : .file(URL(filePath: "/synthetic/\(name)", directoryHint: .notDirectory))
        )
    }

    @Test("ディスクへ書く印は、書庫のページの新しい寸法だけで立つ。保存してあった寸法は、分かっているページを変えない")
    func pageSizeTableSavesOnlyNewArchiveSizes() {
        let archived = page("1.jpg", inArchive: true), saved = page("2.jpg", inArchive: true)
        let loose = page("3.jpg", inArchive: false)
        let pages = [archived, saved, loose]
        var table = PageSizeTable()

        table.note((30, 40), forPageID: loose.id, isArchive: false)
        #expect(!table.hasUnsaved)

        table.adoptSaved([saved.sortKey: [5, 6], loose.sortKey: [9, 9], archived.sortKey: [0, 7]], pages: pages)
        #expect(table.hadSaved && !table.hasUnsaved)
        #expect(table[saved.id]?.width == 5 && table[loose.id]?.width == 30)
        #expect(table[archived.id] == nil, "壊れた値は使わない")

        // 同じページの 2 回目は、印を立てない。
        table.note((5, 6), forPageID: saved.id, isArchive: true)
        #expect(!table.hasUnsaved)
        table.note((10, 20), forPageID: archived.id, isArchive: true)
        table.note((99, 99), forPageID: archived.id, isArchive: true, replacing: false)
        #expect(table.hasUnsaved)
        #expect(table.takeUnsaved(pages: pages) == [archived.sortKey: [10, 20], saved.sortKey: [5, 6]])
        #expect(!table.hasUnsaved)
    }

    @Test("書庫の中の PDF は 3 本まで持ち、使っていないものから手放す。ディスク上の PDF は数えず、手放さない")
    func pdfCacheDropsTheOldestInMemoryDocument() throws {
        let temporary = try TemporaryDirectory("pdf-cache")
        let url = temporary.file("one.pdf")
        var box = CGRect(x: 0, y: 0, width: 10, height: 10)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()

        let locator = ArchiveLocator(rootURL: URL(filePath: "/synthetic/book.zip", directoryHint: .notDirectory))
        var cache = PDFDocumentCache()
        var opened: [String] = []
        func use(_ container: PDFContainer) {
            #expect(cache.document(for: container) {
                opened.append(container.fileName)
                return CGPDFDocument(url as CFURL)
            } != nil)
        }
        func entry(_ name: String) -> PDFContainer { .entry(locator: locator, entryPath: name) }

        use(.file(url))
        for name in ["a.pdf", "b.pdf", "c.pdf"] { use(entry(name)) }
        use(entry("a.pdf"))
        use(entry("d.pdf"))
        #expect(opened == ["one.pdf", "a.pdf", "b.pdf", "c.pdf", "d.pdf"])
        // 最後に使ったのがいちばん前の b だけが手放されている。
        use(.file(url))
        use(entry("a.pdf"))
        use(entry("c.pdf"))
        #expect(opened.count == 5)
        use(entry("b.pdf"))
        #expect(opened.last == "b.pdf" && opened.count == 6)
        // 開けなければ覚えない。
        #expect(cache.document(for: entry("broken.pdf")) { nil } == nil)
    }
}
