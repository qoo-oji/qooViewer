import Combine
import Foundation

/// コレクション表紙をzipへ書き出す画面の状態(ユーザー要望 2026-09-11)。
///
/// **読み込み側(ShelfCoverImportViewModel)と対になる画面**なので、持ちものの形・並べ方・
/// 件数の数え方をそちらと揃えてある ―― 一覧・検索文字列・チェックの付いている本・
/// 結果の文言。ユーザー指摘「書き出しと読み込みでウインドウ構成がまったく違うのは気になる」を
/// 受けて、小さなダイアログから一覧ウインドウへ作り替えた際に用意したもの。
@MainActor
final class ShelfCoverExportViewModel: ObservableObject {
    /// 一覧の1行 = 書き出す表紙1枚 = 本1冊。
    struct Row: Identifiable, Sendable {
        /// bookIDがそのままid(本1冊につき表紙は高々1枚)。
        var id: String { bookID }
        let bookID: String
        /// zipの中で付くファイル名。
        let fileName: String
        /// 保管庫の中の実体。
        let source: DocumentRef
        /// 検索欄の照合用に畳んだファイル名と bookID(LibrarySearchQuery.matchesAny。行を組むときに 1 度だけ)。
        let searchFields: [String]
    }

    @Published private(set) var rows: [Row] = []
    @Published var searchText: String = ""
    /// チェックの付いている本。既定は全部(書き出しは「全部出す」が普通の使い方)。
    @Published var selectedBookIDs: Set<String> = []
    @Published private(set) var isExporting = false
    @Published private(set) var resultMessage: String?
    @Published private(set) var didSucceed = false
    /// 保管庫の実体が読めずに飛ばした本(ステータスバーに件数、一覧では出さない)。
    @Published private(set) var skippedBookIDs: [String] = []

    private let layoutStore: LayoutStore
    private let preferences: AppPreferences

    init(layoutStore: LayoutStore, preferences: AppPreferences) {
        self.layoutStore = layoutStore
        self.preferences = preferences
        reload()
    }

    /// 対象を集め直す(ウインドウを開いたとき・開き直したとき(`setPresented`)・書き出したあと)。
    ///
    /// 2026-10-04 の監査 TW-10 までは、このコメントに反して init でしか呼ばれていなかった。ViewModel は閉じても残る(`Window` シーン)
    /// ので、一覧は最初に開いたときのまま ―― 後から設定した表紙は一覧にも zip にも入らず、それでいて「N 枚書き出しました」と成功に
    /// 見えた(コレクション表紙の zip は保存データの JSON と組でバックアップになる。CLAUDE.md)。
    ///
    /// ファイル名の連番はbookID順で決まる(LayoutStore.shelfCoverArchiveEntries参照)。
    /// **一部だけを選んで書き出しても名前は変えない** ―― 一覧に出ている名前と、実際にzipへ
    /// 入る名前が食い違わないほうが分かりやすい(同じ名前の本が複数ある場合に、選ばなかった
    /// ぶんの番号が飛ぶことはある)。
    ///
    /// - Parameter keepingSelection: 今のチェックを残す(書き出したあと)。残っている行は今のチェックのまま、新しく現れた行だけ
    ///   既定どおりチェックを付ける。以前は書き出しのたびに全部へ戻り、一部だけを選んで書き出した直後に別の zip を作ると全部が
    ///   入った(2026-10-04 のレビューの R1-3)。false(開き直したとき)は既定の「全部」へ。
    func reload(keepingSelection: Bool = false) {
        let previousIDs = Set(rows.map(\.bookID))
        rows = layoutStore.shelfCoverArchiveEntries().map {
            Row(
                bookID: $0.bookID, fileName: $0.fileName, source: $0.source,
                searchFields: [LibrarySearchQuery.normalized($0.fileName), LibrarySearchQuery.normalized($0.bookID)]
            )
        }
        let currentIDs = Set(rows.map(\.bookID))
        if keepingSelection {
            selectedBookIDs = selectedBookIDs.intersection(currentIDs).union(currentIDs.subtracting(previousIDs))
        } else {
            selectedBookIDs = currentIDs
        }
    }

    /// ウインドウが出ているか(`setPresented`)。ViewModel を作るのは最初に出たときなので、「出ている」から始める。
    private var isPresented = true

    /// ウインドウが出た・閉じた(ShelfCoverExportWindow の `auxiliaryWindowPresence` ―― 補助ウインドウの共通の決まり)。
    /// 出たら一覧を作り直し(選択も既定の「全部」へ)、前回の結果を消す。書き出しの途中で閉じて開き直したときは、
    /// 終わるまで一覧に触らない(終わったら `export` が読み直す)。
    func setPresented(_ presented: Bool) {
        guard presented != isPresented else { return }
        isPresented = presented
        guard presented, !isExporting else { return }
        resultMessage = nil
        didSucceed = false
        skippedBookIDs = []
        searchText = ""
        reload()
    }

    var shownRows: [Row] {
        guard let query = LibrarySearchQuery(searchText) else { return rows }
        return rows.filter { query.matchesAny(normalized: $0.searchFields) }
    }

    var isEveryShownRowSelected: Bool {
        let shown = shownRows
        return !shown.isEmpty && shown.allSatisfy { selectedBookIDs.contains($0.bookID) }
    }

    func setAllShownSelected(_ isSelected: Bool) {
        let shown = shownRows.map(\.bookID)
        if isSelected {
            selectedBookIDs.formUnion(shown)
        } else {
            selectedBookIDs.subtract(shown)
        }
    }

    func setSelected(_ isSelected: Bool, bookID: String) {
        if isSelected {
            selectedBookIDs.insert(bookID)
        } else {
            selectedBookIDs.remove(bookID)
        }
    }

    // MARK: - 書き出し

    /// 選ばれている行をzipへ書き出す。
    ///
    /// 複製とzipの書き込みはメインアクターの外(FileSystem の上 ―― ShelfCoverArchive.write の中)で行う(数百件のファイル複製が
    /// 画面を止めないように)。
    func export(to url: URL) async {
        let entries = rows
            .filter { selectedBookIDs.contains($0.bookID) }
            .map {
                ShelfCoverArchive.Entry(
                    fileName: $0.fileName, bookID: $0.bookID, source: $0.source
                )
            }
        guard !entries.isEmpty else { return }
        isExporting = true
        resultMessage = nil
        skippedBookIDs = []
        // ⌘Q の確認のために数える(RunningWorkRegistry)。
        let workToken = RunningWorkRegistry.forCurrentProcess?.begin()
        defer {
            isExporting = false
            if let workToken { RunningWorkRegistry.forCurrentProcess?.end(workToken) }
        }

        let locale = preferences.effectiveLocale
        // ブロッキングする書き込みは FileSystem の上で(`ShelfCoverArchive.write` の中。2026-10-05 の監査の範囲外の指摘 ―― 以前は Task.detached で、
        // 保存先が応答しない共有だと協調スレッドを塞いだ)。置くのは FileItems を通して(変更の知らせが届く)。
        let outcome: Result<ShelfCoverArchive.ExportResult, Error>
        do {
            outcome = .success(try await ShelfCoverArchive.write(entries: entries, to: url, placingWith: .shared))
        } catch {
            outcome = .failure(error)
        }
        switch outcome {
        case .success(let result):
            didSucceed = result.skipped.isEmpty
            resultMessage = String(
                format: String(localized: "Exported %lld collection covers.", language: locale),
                Int64(result.written)
            )
            skippedBookIDs = result.skipped
        case .failure(let error):
            didSucceed = false
            resultMessage = String(
                format: String(localized: "Export failed: %@", language: locale),
                error.localizedDescription
            )
        }
        // 書き出している間に変わった表紙(消した・設定した)を一覧へ映す(`reload` のコメント)。結果の文言とチェックは残す。
        reload(keepingSelection: true)
    }
}
