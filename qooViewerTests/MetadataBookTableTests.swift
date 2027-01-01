import AppKit
import QooMetaKit
import SwiftUI
import Testing

@testable import qooViewer

/// メタデータの編集の表(`MetadataBookTable`)を、本物のウインドウに載せて確かめる。本の名前はすべて架空。
@MainActor
struct MetadataBookTableTests {
    private struct Host: View {
        @Bindable var workspace: MetadataWorkspace

        var body: some View {
            MetadataBookTable(
                books: workspace.books, positions: workspace.visiblePositions, selection: $workspace.selection,
                sortOrder: $workspace.sortOrder, revealRequest: workspace.revealRequest,
                lineSelection: $workspace.lineSelection, isEditingCell: $workspace.isEditingCell,
                canEdit: { _, _, _ in true }, isEdited: { _, _, _ in false }, help: { _, _ in "" },
                commit: { _, _, _, _, _ in }, insert: { _, _, _, _ in }, awaitsCalculation: { false },
                contextMenu: { _ in [] }, toggleLock: { _ in }, coverView: { _ in AnyView(EmptyView()) }
            )
        }
    }

    /// 出ているセルの文字と行の高さが、`workspace` の並びのとおりか。
    private func matches(_ table: NSTableView, _ workspace: MetadataWorkspace) -> Bool {
        let rows = workspace.rows
        guard table.numberOfRows == rows.count else { return false }
        var isRight = true
        table.enumerateAvailableRowViews { _, row in
            guard rows.indices.contains(row) else { return }
            let lines = rows[row].tallFields.values.max() ?? 1
            if table.rect(ofRow: row).height != MetadataBookTable.rowHeight(lines: lines) + table.intercellSpacing.height { isRight = false }
            for (index, tableColumn) in table.tableColumns.enumerated() {
                guard let column = MetadataBookTable.Column(tableColumn.identifier),
                      let cell = table.view(atColumn: index, row: row, makeIfNecessary: false) as? MetadataBookTable.CellView
                else { continue }
                if cell.label(at: 0)?.stringValue != column.lines(of: rows[row]).first { isRight = false }
            }
        }
        return isRight
    }

    @Test("検索・絞り込みの解除・並べ替えで、見えているセルを作り直さずに中身だけ入れ替え、文字・行の高さ・選択が並びと合う")
    func changingTheListReusesTheVisibleCells() async throws {
        let harness = try WindowHarness(label: "metadata-table")
        defer { harness.close() }
        let library = try InMemoryLibrary()
        defer { library.close() }
        let books = (0..<200).map { "/書庫/[架空工房] \($0 % 2 == 0 ? "月の庭" : "星の本")\($0 / 20) \($0 % 20 + 1).zip" }
        let generator = library.makeMetadataGenerator(books: books)
        generator.start()
        defer { generator.stop() }
        let workspace = await MetadataWorkspace.open(generator: generator, store: library.metadata)
        // 1 冊は著者が 2 人(行が 2 段ぶんの高さになる)。
        workspace.set(.authors, to: ["架空の人", "別の人"], for: [books[3]])
        await workspace.settle()
        harness.show(Host(workspace: workspace))
        #expect(await eventuallyHere { harness.views(NSTableView.self).first?.numberOfRows == 200 })
        let table = try #require(harness.views(NSTableView.self).first)
        #expect(await eventuallyHere { matches(table, workspace) && !harness.views(MetadataBookTable.CellView.self).isEmpty })

        let star = try #require(workspace.rows.first { $0.id == books[3] })
        workspace.selection = [star.id]
        let steps: [(name: String, rows: Int, change: () -> Void)] = [
            ("検索", 100, { workspace.searchText = "星の本" }),
            ("検索をさらに絞る", 10, { workspace.searchText = "星の本0" }),
            ("検索を消す", 200, { workspace.searchText = "" }),
            ("並べ替え", 200, { workspace.sortOrder = [KeyPathComparator(\MetadataBookRow.fileRank, order: .reverse)] }),
        ]
        for step in steps {
            // セルそのものを持っておく(番地だけを控えると、捨てられた番地に作られた新しいセルを同じものと数える)。
            let before = harness.views(MetadataBookTable.CellView.self)
            step.change()
            #expect(await eventuallyHere { table.numberOfRows == step.rows && matches(table, workspace) }, "\(step.name)")
            let after = harness.views(MetadataBookTable.CellView.self)
            #expect(after.contains { cell in before.contains { $0 === cell } }, "\(step.name): 見えているセルがすべて作り直された")
            let selected = table.selectedRowIndexes.map { workspace.rows[$0].id }
            #expect(selected == [star.id], "\(step.name)")
        }
        workspace.searchText = "どの本にも無い名前"
        #expect(await eventuallyHere { table.numberOfRows == 0 })
        workspace.searchText = ""
        #expect(await eventuallyHere { table.numberOfRows == 200 && matches(table, workspace) })
        #expect(workspace.selection.isEmpty)
    }

    @Test("続けて打った検索は次の番に 1 回で絞り、最後の文字が必ず反映される。空にしたときはその場で戻る")
    func typingFiltersOnTheNextTurn() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let books = ["/書庫/[架空工房] 月の庭 1.zip", "/書庫/[架空工房] 星の本 1.zip"]
        let generator = library.makeMetadataGenerator(books: books)
        generator.start()
        defer { generator.stop() }
        let workspace = await MetadataWorkspace.open(generator: generator, store: library.metadata)
        for text in ["月", "月の", "星", "星の本"] { workspace.searchText = text }
        #expect(workspace.visibleCount == 2)
        await Task.after(.zero) {}.value
        #expect(workspace.rows.map(\.id) == [books[1]])
        workspace.searchText = ""
        #expect(workspace.visibleCount == 2)
    }
}
