import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// コレクション表紙をzipにまとめて書き出す独立ウインドウ(ユーザー要望 2026-09-11)。
///
/// ■ 形は「コレクション表紙の読み込み」と対にしてある
/// 当初は小さなダイアログ(件数と保存ボタンだけ)だったが、**対になる読み込みが一覧ウインドウ
/// なのに、こちらだけ別物の形をしているのは分かりにくい**という指摘を受けて作り替えた。
/// 他の一覧ウインドウ(「メタデータの編集」「保存データの削除」「履歴の削除」等)と同じ形
/// ―― 操作するものはツールバー、一覧はその下へスクロールして潜り、件数は下部中央の
/// ステータスバー。列幅も実測して合わせる。
///
/// 一覧に出るのは**利用者が画像を指定した表紙だけ**(ShelfCoverArchiveの型コメント参照)。
/// 既定では全部にチェックが付く ―― 書き出しは「全部出す」のが普通の使い方で、外したい本が
/// あるときだけ外す。
struct ShelfCoverExportWindow: View {
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var preferences: AppPreferences

    var body: some View {
        OwnedWindowModel {
            ShelfCoverExportViewModel(layoutStore: layoutStore, preferences: preferences)
        } content: {
            ShelfCoverExportContentView(viewModel: $0)
        }
    }
}

private struct ShelfCoverExportContentView: View {
    @ObservedObject var viewModel: ShelfCoverExportViewModel
    @Environment(\.locale) private var locale

    @State private var columnCustomization = TableColumnCustomization<ShelfCoverExportViewModel.Row>()
    @State private var fileNameColumnWidth: CGFloat = ShelfCoverExportContentView.fileNameColumnMin
    @State private var bookColumnWidth: CGFloat = ShelfCoverExportContentView.bookColumnMin
    @State private var didAutoSizeColumns = false

    // 列の実測幅の上限は、**既定のウインドウ幅(760)に収まる合計**にしてある。
    // 合計がそれを超えると、SwiftUIがその理想幅に合わせてウインドウを広く開いてしまい、
    // ツールバーに空きができて検索欄が畳まれない(実測 2026-09-11: 上限が広すぎて900ptで
    // 開いていた)。足りないときは利用者が列の境目をドラッグして広げられる。
    private static let fileNameColumnMin: CGFloat = 180
    private static let fileNameColumnMax: CGFloat = 300
    private static let bookColumnMin: CGFloat = 260
    private static let bookColumnMax: CGFloat = 380

    var body: some View {
        ListWindow(searchText: $viewModel.searchText) {
            if viewModel.rows.isEmpty {
                ContentUnavailableView(
                    "No Collection Covers to Export",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(
                        "Only books whose collection cover is an image you chose are included. Covers taken from a page of the book can always be made again from the book itself."
                    )
                )
            } else if viewModel.shownRows.isEmpty {
                ContentUnavailableView(
                    "No Matching Books", systemImage: "magnifyingglass",
                    description: Text("No book matches the current search text.")
                )
            } else {
                rowTable
            }
        } status: {
            Text("\(viewModel.shownRows.count) of \(viewModel.rows.count) books shown")
            ListWindowSelectedCount(count: viewModel.selectedBookIDs.count)
            if !viewModel.skippedBookIDs.isEmpty {
                ListWindowStatusSeparator()
                Text("\(viewModel.skippedBookIDs.count) skipped")
                    .monospacedDigit()
            }
            ListWindowResult(message: viewModel.resultMessage, didSucceed: viewModel.didSucceed)
        } tools: {
            SelectAllToggle(isOn: $viewModel.isEveryShownRowSelected)
                .disabled(viewModel.shownRows.isEmpty)

            if viewModel.isExporting {
                ProgressView().controlSize(.small)
            }

            Button {
                exportButtonTapped()
            } label: {
                Label("Export Collection Covers…", systemImage: "square.and.arrow.up")
            }
            .labelStyle(.titleAndIcon)
            .disabled(viewModel.selectedBookIDs.isEmpty || viewModel.isExporting)
        }
        .autoSizesColumns(rowCount: viewModel.rows.count, isDone: $didAutoSizeColumns) {
            fileNameColumnWidth = ExportColumnWidthEstimator.idealWidth(
                for: viewModel.rows.map(\.fileName),
                minWidth: Self.fileNameColumnMin, maxWidth: Self.fileNameColumnMax, extraChrome: 12
            )
            bookColumnWidth = ExportColumnWidthEstimator.idealWidth(
                for: viewModel.rows.map(\.bookID),
                minWidth: Self.bookColumnMin, maxWidth: Self.bookColumnMax,
                extraChrome: 44 // 形式バッジぶんの余白
            )
        }
        // 開き直したら一覧を作り直す(ShelfCoverExportViewModel.setPresented。2026-10-04 の監査 TW-10)。
        .auxiliaryWindowPresence { viewModel.setPresented($0) }
    }

    // MARK: - 一覧

    private var rowTable: some View {
        Table(viewModel.shownRows, columnCustomization: $columnCustomization) {
            // 見出しの無いチェックボックス列。空のLocalizedStringKeyを文字列カタログへ
            // 登録させたくないためText(verbatim:)で書く(他の一覧ウインドウと同じ書き方)。
            TableColumn(Text(verbatim: "")) { row in
                ListSelectionCell(name: row.fileName, isOn: $viewModel.selectedBookIDs[contains: row.bookID])
            }
            .width(ListSelectionCell.width)
            .disabledCustomizationBehavior(.all)

            TableColumn("Image in the Zip") { row in
                Text(row.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.fileName)
            }
            .width(min: Self.fileNameColumnMin, ideal: fileNameColumnWidth)
            .customizationID("fileName")
            .disabledCustomizationBehavior([.reorder, .visibility])

            TableColumn("Book") { row in
                HStack(spacing: 4) {
                    Text(row.bookID)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.bookID)
                    FormatBadgeView(bookID: row.bookID)
                }
            }
            .width(min: Self.bookColumnMin, ideal: bookColumnWidth)
            .customizationID("book")
            .disabledCustomizationBehavior([.reorder, .visibility])
        }
        .id(didAutoSizeColumns)
    }

    // MARK: - 保存先を選ぶ

    private func exportButtonTapped() {
        let panel = ChoosingPanel.save(
            [.zip],
            name: locale.text("qooViewer Collection Covers.zip"),
            message: locale.text("Choose where to save the exported zip file."),
            startingAt: LastUsedFolderMemory.libraryIO.panelStartFolder()
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let url = urls?.first else { return }
            LastUsedFolderMemory.libraryIO.remember(url.deletingLastPathComponent())
            Task { await viewModel.export(to: url) }
        }
    }
}
