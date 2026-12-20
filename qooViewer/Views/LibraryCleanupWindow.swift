import SwiftUI
import SwiftData
import AppKit

/// ユーザー要望: 検証用に開いただけの本など、DBに残ったままの不要なデータを個別に消したい。
/// チェックボックス・ファイルパス・ファイルが実在するかどうか・登録データのインジケータ・
/// 削除ボタンを持つ専用ウインドウ。「履歴の削除」(HistoryCleanupWindow)と対になる画面で、
/// クロームの置き方・件数表示の位置・文言の形はそちらと揃えてある。
/// 環境設定の「リセット」タブからのみ開ける
/// (ResetDataSettingsView参照。日常的に押す種類のボタンではないため、他の画面には置かない)。
struct LibraryCleanupWindow: View {
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var metadataStore: BookMetadataStore
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @Environment(\.records) private var records

    var body: some View {
        OwnedWindowModel {
            LibraryCleanupViewModel(
                collectionStore: collectionStore,
                bookmarkStore: bookmarkStore,
                layoutStore: layoutStore,
                metadataStore: metadataStore,
                folderAccess: folderAccess,
                records: Records.required(records)
            )
        } content: {
            LibraryCleanupContentView(viewModel: $0)
        }
    }
}

private struct LibraryCleanupContentView: View {
    @ObservedObject var viewModel: LibraryCleanupViewModel
    /// 列幅の実測に使う表示言語。環境設定で切り替わるので、OSのロケールではなくこれを見る
    /// (メタデータの編集ウインドウのactionColumnWidthと同じ理由・同じ書き方)。
    @Environment(\.locale) private var locale

    /// ユーザーがタイトル行の区切り線をドラッグして変えた列幅の保持先。他の一覧ウインドウ
    /// (メタデータの編集・書き出し3種)は列幅を自由に変えられるのに、このウインドウだけ
    /// 変えられなかった(ユーザー指摘: 似た構成なのに片方だけできないのはUXとしてだめ)。
    @State private var columnCustomization = TableColumnCustomization<LibraryCleanupViewModel.Row>()
    /// パス列の「開いた直後の幅」。実際に並ぶパスの長さを実測して決める。
    @State private var pathColumnWidth: CGFloat = ExportColumnWidthEstimator.pathColumnMin
    @State private var didAutoSizeColumns = false

    /// 削除確認の対象。nilの間は確認ダイアログを出さない。
    @State private var pendingDeletion: PendingListDeletion?

    var body: some View {
        ListWindow(searchText: $viewModel.searchText) {
            if viewModel.rows.isEmpty {
                ContentUnavailableView(
                    viewModel.totalRowCount == 0 ? "No Saved Book Data" : "No Matching Books",
                    systemImage: viewModel.totalRowCount == 0 ? "internaldrive" : "magnifyingglass",
                    description: Text(
                        viewModel.totalRowCount == 0
                            ? "qooViewer isn't storing data for any book yet."
                            : "No book matches the current filter or search text."
                    )
                )
            } else {
                bookTable
            }
        } status: {
            // 実在確認の進行中表示と「見つからない件数」も、操作ではなく状態なのでここに出す。
            if viewModel.isCheckingExistence {
                ProgressView()
                    .controlSize(.small)
            }

            Text("\(viewModel.rows.count) of \(viewModel.totalRowCount) books shown")

            if viewModel.missingCount > 0 {
                ListWindowStatusSeparator()
                Text("\(viewModel.missingCount) missing")
                    .foregroundStyle(.orange)
            }

            ListWindowSelectedCount(count: viewModel.selectedBookIDs.count)
        } tools: {
            // 絞り込み。ツールバーの上ではLabel項目のPickerは既定だとアイコンだけに畳まれて
            // 選択中の文字が消えるため、.labelStyle(.titleAndIcon)を明示する
            // (BookmarkListViewの「Filter Books」と同じ書き方・同じ理由)。
            Picker(selection: $viewModel.filter) {
                ForEach(LibraryCleanupViewModel.Filter.allCases) { filter in
                    Label {
                        Text(filter.titleKey)
                    } icon: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                    .tag(filter)
                }
            } label: {
                Text("Filter Books")
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .labelStyle(.titleAndIcon)
            .fixedSize()
            .help("Filter Books")

            SelectAllToggle(isOn: $viewModel.isEveryShownRowSelected)
                .disabled(viewModel.rows.isEmpty)

            Button(role: .destructive) {
                pendingDeletion = PendingListDeletion(name: nil, ids: Array(viewModel.selectedBookIDs))
            } label: {
                Label("Delete Selected…", systemImage: "trash")
            }
            .labelStyle(.titleAndIcon)
            .help("Delete Selected…")
            .disabled(viewModel.selectedBookIDs.isEmpty)
        }
        .autoSizesColumns(rowCount: viewModel.totalRowCount, isDone: $didAutoSizeColumns) {
            pathColumnWidth = ExportColumnWidthEstimator.pathColumnWidth(for: viewModel.rows.map(\.path))
        }
        // 開き直したら一覧と実在の判定を作り直し、閉じたら選択を捨てる(LibraryCleanupViewModel.setPresented。2026-10-04 の監査 TW-7)。
        // 閉じたら削除の確認の相手も捨てる(赤いボタンで確認ごと窓を閉じた後に開き直すと、古い相手のまま確認が出直す恐れがあった。
        // 2026-10-04 のレビューの R1-5。相手は View の @State で、窓を閉じても残る ―― auxiliaryWindowPresence のコメント)。
        .auxiliaryWindowPresence { isPresented in
            viewModel.setPresented(isPresented)
            if !isPresented { pendingDeletion = nil }
        }
        .alert(item: $pendingDeletion) { deletion in
            Alert(
                title: Text(
                    deletion.name == nil
                        ? "Delete saved data for \(deletion.ids.count) books?"
                        : "Delete saved data for “\(deletion.name ?? "")”?"
                ),
                // 説明は結果が予想と違う所だけ(ダイアログの作法 ―― docs/09。以前は消すものの一覧と「ファイル自体には触れません」
                // 「この操作は取り消せません」の 3 文だった。2026-10-24 の実機確認)。
                message: Text("The book file isn’t deleted. You can’t undo this action."),
                primaryButton: .destructive(Text("Delete")) {
                    viewModel.deleteAllData(forBookIDs: deletion.ids)
                },
                secondaryButton: .cancel()
            )
        }
    }

    // MARK: - 一覧

    /// MetadataEditorWindowと同じくネイティブのTableを使う(ヘッダーと行が同一の列定義を
    /// 共有するため、区切り線がずれない。列幅のドラッグ変更も標準で効く)。
    private var bookTable: some View {
        Table(viewModel.rows, columnCustomization: $columnCustomization) {
            // 見出しの無いチェックボックス列(ユーザー要望: 複数の本を選んで一括削除したい)。
            // 空のLocalizedStringKeyを文字列カタログへ登録させたくないためText(verbatim:)で
            // 書く ―― EPUB/CBZ/PDF出力ウインドウの同じ列と同じ書き方(ExportWindowContent参照)。
            // TableColumnの見出しはTextしか置けないため、「すべて選択」はこの列の頭ではなく
            // ツールバーのトグルボタンにある(SelectAllToggle)。
            TableColumn(Text(verbatim: "")) { row in
                ListSelectionCell(name: row.fileName, isOn: $viewModel.selectedBookIDs[contains: row.bookID])
            }
            .width(ListSelectionCell.width)
            .disabledCustomizationBehavior(.all)

            // ユーザー指摘: パスの末尾はファイル名そのものなので、ファイル名の列は重複していた。
            // 列を1つに統合し、フルパスだけを見せる(形式バッジはこの列に残す)。
            TableColumn("Path") { row in
                HStack(spacing: 4) {
                    // 長いパスは中央を省略する。先頭(どのフォルダの下か)と末尾(ファイル名)は
                    // どちらも本を見分けるのに必要な情報のため、両端を残す。
                    // 全体はツールチップと、ドラッグ選択によるコピーで取れる。
                    Text(row.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(row.path)
                    FormatBadgeView(bookID: row.bookID)
                }
            }
            .width(min: ExportColumnWidthEstimator.pathColumnMin, ideal: pathColumnWidth)
            .customizationID("path")
            .disabledCustomizationBehavior([.reorder, .visibility])

            // ユーザー指摘: この2列と削除ボタン列だけ幅が決め打ちで、中身に対して無駄に広く、
            // ウインドウを広げると一緒に間延びしていた(他のウインドウは表示する文字列を
            // 実測して幅を決めている)。取りうる文言が有限で、後から長くなることもない列
            // なので、min/idealではなく**実測した固定幅**にする。余った幅はパス列が吸う。
            TableColumn("File") { row in
                existenceLabel(row.existence)
            }
            .width(existenceColumnWidth)
            .disabledCustomizationBehavior(.all)

            TableColumn("Saved Data") { row in
                savedDataIndicators(row)
            }
            .width(savedDataColumnWidth)
            .disabledCustomizationBehavior(.all)

            TableColumn(Text(verbatim: "")) { row in
                ListRowDeleteButton {
                    pendingDeletion = PendingListDeletion(name: row.fileName, ids: [row.bookID])
                }
            }
            .width(ListRowDeleteButton.columnWidth(locale))
            .disabledCustomizationBehavior(.all)
        }
        .id(didAutoSizeColumns)
    }

    /// 実在列の幅。「見つかりました」「見つかりません」「確認中…」「不明」のうち最も長いものが
    /// 省略されずに収まる幅を、アイコン1つ分の余白を足して見積もる。見出し(「ファイル」/「File」)も
    /// 一緒に測る ―― 見出しのほうが長いと、そちらが省略されてしまうため。
    private var existenceColumnWidth: CGFloat {
        ExportColumnWidthEstimator.idealWidth(
            for: [
                locale.text("Found"),
                locale.text("Missing"),
                locale.text("Checking…"),
                locale.text("Unknown"),
                locale.text("File")
            ],
            minWidth: 70,
            maxWidth: 200,
            extraChrome: ExportIndicatorIcon.slotWidth + ExportIndicatorIcon.slotSpacing
        )
    }

    /// 保存データ列の幅。中身はアイコン4つで固定なので、見出し(「保存データ」/「Saved Data」)が
    /// 収まるかどうかだけが効く。アイコン列の幅の出し方は書き出しウインドウと同じ部品を使う。
    private var savedDataColumnWidth: CGFloat {
        max(
            ExportIndicatorIcon.totalWidth(iconCount: 4) + 8,
            ExportColumnWidthEstimator.idealWidth(
                for: [locale.text("Saved Data")],
                minWidth: 0, maxWidth: 200
            )
        )
    }

    /// 元ファイルの実在。「見つからない」と「確認できない」を明確に描き分ける
    /// (LibraryCleanupViewModel.FileExistenceのコメント参照)。
    @ViewBuilder
    private func existenceLabel(_ existence: LibraryCleanupViewModel.FileExistence) -> some View {
        switch existence {
        case .exists:
            Label("Found", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .labelStyle(.titleAndIcon)
                .help("The original file or folder still exists.")
        case .missing:
            Label("Missing", systemImage: "xmark.circle.fill")
                .foregroundStyle(.orange)
                .labelStyle(.titleAndIcon)
                .help("The original file or folder could not be found.")
        case .checking:
            // 非同期スキャンの結果待ち(LibraryCleanupViewModel.FileExistence.checking参照)。
            Label("Checking…", systemImage: "clock")
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .help("qooViewer is still checking whether the original file or folder exists.")
        case .unknown:
            Label("Unknown", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .help(
                    "qooViewer doesn't have permission to check this location, so it can't tell whether the file still exists. Granting access to the folder in Settings › Access, or connecting the volume, will let it check."
                )
        }
    }

    /// この本について、どの種類のデータが保存されているかのインジケータ。
    /// 登録があるものだけを濃く描き、無いものは薄いままにする(EPUB出力ウインドウの
    /// レイアウト/ブックマークインジケータと同じ考え方)。
    private func savedDataIndicators(_ row: LibraryCleanupViewModel.Row) -> some View {
        HStack(spacing: 6) {
            indicator("books.vertical.fill", isOn: row.collectionCount > 0, help: "Is in a collection")
            indicator("bookmark.fill", isOn: row.bookmarkCount > 0, help: "Has bookmarks")
            indicator("rectangle.split.2x1", isOn: row.hasLayout, help: "Has page layout settings")
            indicator("tag.fill", isOn: row.hasMetadata, help: "Has metadata")
        }
    }

    private func indicator(_ systemName: String, isOn: Bool, help: LocalizedStringKey) -> some View {
        Image(systemName: systemName)
            .font(.caption)
            .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.secondary.opacity(0.25)))
            .help(help)
    }
}
