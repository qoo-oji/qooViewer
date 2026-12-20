import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// zipからコレクション表紙を読み込むウインドウ(ユーザー要望 2026-09-11)。
///
/// 形は他の一覧ウインドウ(「メタデータの編集」「本ごとの保存データの削除」「履歴の削除」等)と
/// 共通 ―― 操作するものはツールバー、一覧はその下へスクロールして潜り、件数は下部中央の
/// ステータスバーに出る。
///
/// ■ 必ず確認を挟む
/// ファイルを選んだ瞬間に取り込まず、**どの画像がどの本に入るのかを一覧で見せてから**
/// 「読み込む」で確定する。名前での照合は当たり外れがあり(同じ名前の本、名前を変えた本)、
/// 黙って入れてしまうと、どの表紙がいつ差し替わったのか後から辿れない。
struct ShelfCoverImportWindow: View {
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.records) private var records

    var body: some View {
        OwnedWindowModel {
            ShelfCoverImportViewModel(
                sources: KnownBooks.Sources(
                    metadataStore: metadataStore, bookmarkStore: bookmarkStore,
                    layoutStore: layoutStore,
                    collectionStore: collectionStore, records: Records.required(records)
                ),
                preferences: preferences
            )
        } content: {
            ShelfCoverImportContentView(viewModel: $0)
        }
    }
}

private struct ShelfCoverImportContentView: View {
    @ObservedObject var viewModel: ShelfCoverImportViewModel
    @Environment(\.locale) private var locale

    @State private var columnCustomization = TableColumnCustomization<ShelfCoverImportViewModel.Row>()
    @State private var entryColumnWidth: CGFloat = ShelfCoverImportContentView.entryColumnMin
    @State private var bookColumnWidth: CGFloat = ShelfCoverImportContentView.bookColumnMin
    @State private var didAutoSizeColumns = false

    // 列の実測幅の上限は、**既定のウインドウ幅(760)に収まる合計**にしてある。
    // 合計がそれを超えると、SwiftUIがその理想幅に合わせてウインドウを広く開いてしまい、
    // ツールバーに空きができて検索欄が畳まれない(実測 2026-09-11: 上限が広すぎて900ptで
    // 開いていた)。足りないときは利用者が列の境目をドラッグして広げられる。
    private static let entryColumnMin: CGFloat = 160
    private static let entryColumnMax: CGFloat = 240
    private static let bookColumnMin: CGFloat = 220
    private static let bookColumnMax: CGFloat = 260
    private static let statusColumnWidth: CGFloat = 220

    var body: some View {
        ListWindow(searchText: $viewModel.searchText) {
            if !viewModel.rows.isEmpty {
                rowTable
            } else if viewModel.isLoading {
                ProgressView()
            } else {
                ContentUnavailableView(
                    "No Collection Covers Loaded",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(
                        "Choose a zip file of collection covers. Each image is matched to a book by its file name, and you can check the result before importing."
                    )
                )
            }
        } status: {
            Text("\(viewModel.shownRows.count) of \(viewModel.rows.count) images shown")

            if viewModel.importableCount > 0 {
                ListWindowStatusSeparator()
                Text("\(viewModel.importableCount) will be imported")
                    .monospacedDigit()
            }
            if !viewModel.ignoredEntryNames.isEmpty {
                ListWindowStatusSeparator()
                Text("\(viewModel.ignoredEntryNames.count) skipped")
                    .monospacedDigit()
            }
            ListWindowResult(message: viewModel.resultMessage, didSucceed: viewModel.didSucceed)
        } tools: {
            Button {
                chooseFile()
            } label: {
                Label("Choose File…", systemImage: "doc.badge.plus")
            }
            .labelStyle(.titleAndIcon)
            .disabled(viewModel.isLoading || viewModel.isApplying)

            SelectAllToggle(isOn: $viewModel.isEveryMatchedRowSelected)
                // 取り込みの最中は選び直させない(監査 TW-19。ShelfCoverImportViewModel.setSelection のコメント)。
                .disabled(viewModel.rows.isEmpty || viewModel.isApplying)

            if viewModel.isApplying {
                ProgressView().controlSize(.small)
            }

            Button {
                Task { await viewModel.apply() }
            } label: {
                Label("Import Collection Covers", systemImage: "square.and.arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .disabled(viewModel.importableCount == 0 || viewModel.isApplying)
        }
        .autoSizesColumns(rowCount: viewModel.rows.count, isDone: $didAutoSizeColumns) {
            entryColumnWidth = ExportColumnWidthEstimator.idealWidth(
                for: viewModel.rows.map(\.entryName),
                minWidth: Self.entryColumnMin, maxWidth: Self.entryColumnMax, extraChrome: 12
            )
            bookColumnWidth = ExportColumnWidthEstimator.idealWidth(
                for: viewModel.rows.map { $0.selectedBookID ?? $0.candidates.first ?? "" },
                minWidth: Self.bookColumnMin, maxWidth: Self.bookColumnMax,
                extraChrome: 32 // メニューの矢印ぶん
            )
        }
        // 閉じたら読み込んだ zip と一覧を捨てる(ShelfCoverImportViewModel.setPresented。2026-10-04 の監査 TW-22)。
        .auxiliaryWindowPresence { viewModel.setPresented($0) }
    }

    // MARK: - 一覧

    private var rowTable: some View {
        Table(viewModel.shownRows, columnCustomization: $columnCustomization) {
            TableColumn("Image in the Zip") { row in
                Text(row.entryName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.entryName)
            }
            .width(min: Self.entryColumnMin, ideal: entryColumnWidth)
            .customizationID("entry")
            .disabledCustomizationBehavior([.reorder, .visibility])

            TableColumn("Status") { row in
                Text(viewModel.statusText(for: row))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(statusColor(for: row))
            }
            .width(Self.statusColumnWidth)
            .disabledCustomizationBehavior(.all)

            TableColumn("Book") { row in
                ShelfCoverImportBookCell(row: row, viewModel: viewModel)
            }
            .width(min: Self.bookColumnMin, ideal: bookColumnWidth)
            .customizationID("book")
            .disabledCustomizationBehavior([.reorder, .visibility])
        }
        .id(didAutoSizeColumns)
    }

    private func statusColor(for row: ShelfCoverImportViewModel.Row) -> Color {
        if case .rejected = row.verdict { return .orange }
        if row.candidates.isEmpty { return .secondary }
        if row.selectedBookID == nil { return .orange }
        return .primary
    }

    // MARK: - ファイルを選ぶ

    private func chooseFile() {
        let panel = ChoosingPanel.open(
            .files([.zip]),
            message: locale.text("Choose a zip file of collection covers to import."),
            startingAt: LastUsedFolderMemory.libraryIO.panelStartFolder()
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let url = urls?.first else { return }
            LastUsedFolderMemory.libraryIO.remember(url.deletingLastPathComponent())
            Task {
                await viewModel.load(zipAt: url)
                // 選び直した zip の名前で測り直す。
                didAutoSizeColumns = false
            }
        }
    }
}

/// 「本」列のセル。候補から選び直せるメニューを出す。
///
/// 候補が1つでもメニューにしてあるのは、**取り込まない**という選択を必ず残すため
/// (名前が偶然一致しただけの本に、意図せず表紙が入るのを防ぐ)。
private struct ShelfCoverImportBookCell: View {
    let row: ShelfCoverImportViewModel.Row
    @ObservedObject var viewModel: ShelfCoverImportViewModel
    @Environment(\.locale) private var locale

    var body: some View {
        if case .rejected = row.verdict {
            Text(verbatim: "—")
                .foregroundStyle(.secondary)
        } else if row.candidates.isEmpty {
            Text(verbatim: "—")
                .foregroundStyle(.secondary)
        } else {
            Menu {
                Button("Don't Import") {
                    viewModel.setSelection(nil, for: row.id)
                }
                Divider()
                ForEach(row.candidates, id: \.self) { bookID in
                    Button {
                        viewModel.setSelection(bookID, for: row.id)
                    } label: {
                        if row.selectedBookID == bookID {
                            Label(bookID, systemImage: "checkmark")
                        } else {
                            Text(bookID)
                        }
                    }
                }
            } label: {
                // 表示言語で引く(同じメニューの中の `Button("Don't Import")` は表示言語。2026-10-04 の監査 M-7 まで `language:` が無く、
                // 起動時の言語のまま残った)。
                Text(row.selectedBookID ?? locale.text("Don't Import"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(row.selectedBookID == nil ? Color.secondary : Color.primary)
            }
            .menuStyle(.borderlessButton)
            .disabled(viewModel.isApplying)
            .help(row.selectedBookID ?? "")
        }
    }
}
