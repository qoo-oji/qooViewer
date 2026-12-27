import SwiftUI
import AppKit

/// 「開いたファイルの履歴の削除」ウインドウ。
///
/// ユーザー要望: 「本ごとの保存データの削除」(LibraryCleanupWindow)と同じ、チェックボックスで
/// 複数選んでまとめて消せるインタフェースを、履歴についても環境設定の「リセット」タブから
/// 使えるようにしたい。**この2つは対になる画面なので、ウインドウの形・クロームの置き方・
/// 件数表示の位置・文言の形をすべて揃えてある**(ユーザー指摘: 似た機能なのに名前も見た目も
/// バラバラだった)。開ける場所も同じ「リセット」タブだけに限る。
///
/// 形そのものは「メタデータの編集」「EPUB/PDF/CBZの書き出し」「ブックマーク・レイアウトの編集」
/// と共通 ―― 操作するものはタイトルバー(ツールバー)、一覧はその下へ
/// スクロールして潜り、件数は下部中央のステータスバーに出る。
///
/// **一覧の表示ではセキュリティスコープ付きブックマークを一切解決しない。** RecentFilesStoreの
/// 型コメントにあるとおり、解決は対象が未接続の外付け/ネットワークボリュームを指していると
/// 1件で秒単位ブロックしうる。そのため「本ごとの保存データの削除」にある「ファイルが実在するか」
/// 列は、こちらには**意図的に無い** ―― 履歴の実在確認はRecentFilesStoreが自前の契機
/// (アプリのアクティブ化・ボリュームのマウント)で非同期に行っており、その結果は一覧に
/// 反映される。ここで独自に確認を走らせると、その設計をこの画面だけ壊すことになる。
///
/// LibraryCleanupWindowと違ってViewModelを持たない。表示するデータはRecentFilesStore.entriesの
/// ままでよく、この画面が固有に持つ状態は「検索文字列」と「チェックの付いている項目」だけの
/// ためである。
struct HistoryCleanupWindow: View {
    @EnvironmentObject private var recentFiles: RecentFilesStore
    /// 削除を取り消せるようにする積み場所(DataUndoStack。2026-09-27、監査 34)。
    @Environment(\.dataUndoStack) private var dataUndo
    @Environment(\.locale) private var locale

    @State private var columnCustomization = TableColumnCustomization<RecentFilesStore.Entry>()
    @State private var pathColumnWidth: CGFloat = ExportColumnWidthEstimator.pathColumnMin
    @State private var didAutoSizeColumns = false

    @State private var searchText = ""
    /// チェックの付いている項目(RecentFilesStore.Entry.id、すなわちパス)。
    ///
    /// 検索を変えても選択は保持する(LibraryCleanupViewModel.selectedBookIDsと同じ考え方・
    /// 同じ理由)。代わりに下部へ選択件数を常に出し、確認ダイアログでも件数を必ず見せる。
    @State private var selectedPaths: Set<String> = []
    /// 削除確認の対象。nilの間は確認ダイアログを出さない。
    @State private var pendingDeletion: PendingListDeletion?

    /// 検索で絞り込んだあとの一覧。並び順は履歴そのもの(新しい順)のまま変えない ――
    /// 「最近開いたファイル」メニューやサイドパネルの履歴モードと同じ並びで探せるほうが、
    /// 消したい項目に行き着きやすい。
    private var shownEntries: [RecentFilesStore.Entry] {
        // 履歴は高々 200 件(AppPreferences.recentFilesLimitRange)なので、打つたびに畳む。
        guard let query = LibrarySearchQuery(searchText) else { return recentFiles.entries }
        return recentFiles.entries.filter {
            query.matchesAny(normalized: [LibrarySearchQuery.normalized($0.displayName), LibrarySearchQuery.normalized($0.path)])
        }
    }

    var body: some View {
        ListWindow(searchText: $searchText) {
            if shownEntries.isEmpty {
                ContentUnavailableView(
                    recentFiles.entries.isEmpty ? "No History Entries" : "No Matching Books",
                    systemImage: recentFiles.entries.isEmpty ? "clock" : "magnifyingglass",
                    description: Text(
                        recentFiles.entries.isEmpty
                            ? "qooViewer hasn't recorded any book you opened yet."
                            : "No book matches the current search text."
                    )
                )
            } else {
                entryTable
            }
        } status: {
            // 履歴に並ぶのもフォルダ/書庫/PDF/EPUB=「本」なので、数え方も文言も
            // 「保存データの削除」と**同じ文字列**を使う(ユーザー指摘: 同じものを
            // 「冊」と「件」で数え分けていた)。
            Text("\(shownEntries.count) of \(recentFiles.entries.count) books shown")
            ListWindowSelectedCount(count: selectedPaths.count)
        } tools: {
            // 「本ごとの保存データの削除」の同名の項目と、順番もアイコンも文言も揃えてある
            // (あちらにある絞り込みは、履歴には絞り込む軸が無いので置かない)。
            SelectAllToggle(isOn: $selectedPaths[containsEvery: shownEntries.map(\.id)])
                .disabled(shownEntries.isEmpty)

            Button("Delete Selected…", systemImage: "trash", role: .destructive) {
                pendingDeletion = PendingListDeletion(name: nil, ids: Array(selectedPaths))
            }
            .labelStyle(.titleAndIcon)
            .toolTip("Delete Selected…")
            .disabled(selectedPaths.isEmpty)
        }
        .autoSizesColumns(rowCount: recentFiles.entries.count, isDone: $didAutoSizeColumns) {
            pathColumnWidth = ExportColumnWidthEstimator.pathColumnWidth(for: recentFiles.entries.map(\.path))
        }
        // 削除の結果として消えた項目のチェックを外す。ここで外しておかないと、次に開いた同じ
        // ファイルが履歴の先頭へ戻ってきたとき(パスが同じなのでidも同じ)、身に覚えのない
        // チェックが付いた状態で現れることになる。
        .onChange(of: recentFiles.entries) { _, entries in
            selectedPaths.formIntersection(entries.map(\.id))
        }
        // 閉じたら、確認の相手・選択・検索を捨てる(`Window` シーンは閉じても @State が残る ―― LibraryCleanupWindow と同じ)。
        .auxiliaryWindowPresence { isPresented in
            guard !isPresented else { return }
            pendingDeletion = nil
            selectedPaths = []
            searchText = ""
        }
        .alert(item: $pendingDeletion) { deletion in
            Alert(
                title: Text(
                    deletion.name == nil
                        ? "Remove \(deletion.ids.count) books from the history?"
                        : "Remove “\(deletion.name ?? "")” from the history?"
                ),
                // 説明は 1 文(ダイアログの作法 ―― docs/09。取り消し方の案内は書かない)。取り消せる(DataUndoStack)ので赤くせず、
                // 「取り除く」を既定にする(取り消せない操作だけを赤く・既定なしにする決まり。2026-10-24)。
                message: Text("Book files aren’t deleted."),
                primaryButton: .default(Text("Remove")) {
                    let ids = Set(deletion.ids)
                    DataUndoStack.removeHistory(
                        recentFiles.entries.filter { ids.contains($0.id) }, in: recentFiles, recordingOn: dataUndo
                    )
                },
                secondaryButton: .cancel()
            )
        }
    }

    // MARK: - 一覧

    /// 「本ごとの保存データの削除」と同じくネイティブのTableで描く(ヘッダーと行が同一の列定義を
    /// 共有するため区切り線がずれない。列幅のドラッグ変更も標準で効く)。列の並び
    /// (チェックボックス → 内容 → 行ごとの削除ボタン)もあちらと揃えてある。
    private var entryTable: some View {
        Table(shownEntries, columnCustomization: $columnCustomization) {
            // 見出しの無いチェックボックス列。空のLocalizedStringKeyを文字列カタログへ
            // 登録させたくないためText(verbatim:)で書く(LibraryCleanupWindow/
            // ExportWindowContentの同じ列と同じ書き方)。
            TableColumn(Text(verbatim: "")) { entry in
                ListSelectionCell(name: entry.displayName, isOn: $selectedPaths[contains: entry.id])
            }
            .width(ListSelectionCell.width)
            .disabledCustomizationBehavior(.all)

            // 表示するのはフルパス1列だけ(「本ごとの保存データの削除」でファイル名の列が
            // パスの末尾と重複していたという指摘を受けた形に揃える)。
            // 長いパスは中央を省略する。先頭(どのフォルダの下か)と末尾(ファイル名)は
            // どちらも項目を見分けるのに必要なため、両端を残す。
            TableColumn("Path") { entry in
                HStack(spacing: 4) {
                    // フォルダとファイルの区別。entry.isDirectoryはキャッシュ済みの値で、
                    // 参照してもファイルアクセスは発生しない(RecentFilesStore.Entry参照)。
                    Image(systemName: entry.isDirectory ? "folder" : "doc")
                        .foregroundStyle(.secondary)
                    Text(entry.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .toolTip(entry.path)
                    FormatBadgeView(bookID: entry.path)
                }
            }
            .width(min: ExportColumnWidthEstimator.pathColumnMin, ideal: pathColumnWidth)
            .customizationID("path")
            .disabledCustomizationBehavior([.reorder, .visibility])

            TableColumn(Text(verbatim: "")) { entry in
                ListRowDeleteButton {
                    pendingDeletion = PendingListDeletion(name: entry.displayName, ids: [entry.id])
                }
            }
            .width(ListRowDeleteButton.columnWidth(locale))
            .disabledCustomizationBehavior(.all)
        }
        .id(didAutoSizeColumns)
    }
}
