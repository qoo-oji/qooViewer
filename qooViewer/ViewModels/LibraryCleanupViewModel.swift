import Foundation
import SwiftUI
import SwiftData
import Combine

/// 「本ごとの保存データを削除」ウインドウのロジック。
///
/// ユーザー要望: 検証用に開いただけの本など、DBに残ったままの不要なデータが煩わしいので、
/// 任意の本だけを選んでDBから削除できるようにしたい。ファイルパス・ファイルが実在するか
/// どうか・どの種類のデータが登録されているかのインジケータ・削除ボタンを持つ専用ウインドウ
/// として用意する(環境設定「リセット」タブからのみ開ける)。
///
/// 環境設定「リセット」タブの一括削除(ResetDataSettingsView)がストアの実ファイルごと消す
/// 「最後の手段」なのに対して、こちらは日常的な掃除のための、本1冊単位の操作にあたる。
@MainActor
final class LibraryCleanupViewModel: ObservableObject {

    /// 元のファイル/フォルダが今も存在するかどうか。
    ///
    /// サンドボックス環境では、アクセス権を持たないパスに対する存在確認そのものが失敗しうる。
    /// 「無い」と「確認できない」を同じ表示にまとめてしまうと、外部ボリュームを外している
    /// だけの本を「消えた」と誤解して削除してしまうおそれがあるため、3値で区別する。
    enum FileExistence: Sendable {
        case exists
        case missing
        /// アクセス権が無く判定できない(外付けボリュームが未接続の場合などもここに入る)。
        case unknown
        /// まだ確認できていない(非同期スキャンの結果待ち)。
        ///
        /// 実在判定はセキュリティスコープ付きブックマークの解決を伴い、対象が未接続の外付け/
        /// ネットワークボリュームを指していると1件あたり秒単位ブロックしうる。以前はこれを
        /// reload()の中で登録済みの全件ぶん同期実行しており、ウインドウを開いた瞬間に
        /// メインスレッドが長時間止まっていた。現在はパス・件数などDBだけで分かる情報を先に
        /// 表示し、実在判定はメインアクターの外で走らせて後から差し込む。その待ち状態がこれ。
        case checking
    }

    /// 一覧の1行。
    struct Row: Identifiable, Equatable {
        /// MangaBook.id(フォルダ/アーカイブファイルのパス)。
        let bookID: String
        let fileName: String
        let existence: FileExistence
        /// この本が入っているコレクションの数(改善要望5)。
        let collectionCount: Int
        let bookmarkCount: Int
        let hasLayout: Bool
        let hasMetadata: Bool
        /// 「場所を指定…」を出すか(見つからない本で、ゴミ箱の中ではない ―― `FileJudgement.Status.offersLocating`)。
        var offersLocating = false

        var id: String { bookID }
        /// ファイルパス列に表示する文字列(bookIDそのもの)。
        var path: String { bookID }
    }

    /// 一覧の絞り込み。掃除が目的の機能なので、「元ファイルが見つからない本」だけを
    /// すぐ抜き出せるようにしてある。
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case missingOnly

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            switch self {
            case .all: return "All Books"
            case .missingOnly: return "Missing Files Only"
            }
        }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var totalRowCount = 0
    /// 実在判定の非同期スキャンが進行中かどうか(ヘッダーに進捗表示を出すために使う)。
    @Published private(set) var isCheckingExistence = false
    @Published var searchText: String = "" {
        didSet { guard oldValue != searchText else { return }; rebuildRows() }
    }
    @Published var filter: Filter = .all {
        didSet { guard oldValue != filter else { return }; rebuildRows() }
    }

    /// チェックボックスで選ばれている本(ユーザー要望: 複数の本のデータを選んで一括で消したい)。
    ///
    /// **絞り込み・検索を変えても選択は保持する。** 「"検証" で絞って数冊選び、"tmp" で絞って
    /// さらに数冊選び、まとめて削除」という積み上げ方ができるようにするため(選択は一覧の
    /// 見え方ではなくユーザーの意思であって、絞り込みの副作用で消えるべきではない)。
    /// 代わりに、一覧に出ていない本が対象に含まれていても分かるよう、下部に選択件数を常に
    /// 表示し、確認ダイアログでも件数を必ず見せる。
    @Published var selectedBookIDs: Set<String> = []

    /// 本ごとの保存データの窓口(一覧の母体・削除 ―― 2026-12-08、段 4。以前は 4 つのストアと読書位置の窓口を受け取り、母体の数え上げと
    /// 削除役へ並べ直していた。表 D の D-27)。行ごとの数(コレクション・ブックマーク・レイアウト・メタデータ)は窓口の持つストアから読む。
    private let savedData: BookSavedData
    private var collectionStore: CollectionStore { savedData.collectionStore }
    private var bookmarkStore: BookmarkStore { savedData.bookmarkStore }
    private var layoutStore: LayoutStore { savedData.layoutStore }
    private var metadataStore: BookMetadataStore { savedData.metadataStore }
    private let folderAccess: FolderAccessStore

    /// 絞り込み前の全行。
    private var allRows: [Row] = []

    init(savedData: BookSavedData, folderAccess: FolderAccessStore) {
        self.savedData = savedData
        self.folderAccess = folderAccess
        reload()
    }

    // MARK: - 一覧の構築

    /// 「このアプリが何らかの保存データを持っている本」をすべて集め直す。
    ///
    /// 通知(bookmarksDidChange等)は購読していない。このウインドウ自身が唯一の変更源であり、
    /// 削除のたびに自分でreload()するため。ウインドウを開いたまま他のウインドウで本を開いた
    /// 場合に一覧へ即座に反映されないが、掃除のための画面であり、開き直せば最新になる
    /// (逆に、削除操作の最中に一覧が勝手に組み変わるほうが扱いにくい)。
    /// 「開き直せば最新になる」は `setPresented(true)` が作り直すことで成り立つ ―― 2026-10-04 の監査 TW-7 までは、この ViewModel が
    /// 閉じても残る(`Window` シーン)のに開き直しで何も読み直さず、一覧も実在の判定も最初に開いたときのままだった。
    ///
    /// 母体は本ごとの保存データの窓口の「保存データを持つ本」(`BookSavedData.bookIDsWithSavedData` ―― V5 の基。以前は `KnownBooks` に
    /// 手を入れたメタデータの行を足していた。補正・切り出し位置・指紋・印だけの本も出る ―― 仕様 §10 の Q1)。**ファイル名の読みだけの
    /// メタデータの行**(`isParsedOnly`)は「保存データ」に数えない(2026-09-22 の監査。解析した本はすべて行を持つので、数えると
    /// スマートライブラリの対象フォルダの全冊が並んだ)。
    func reload() {
        let bookIDs = savedData.bookIDsWithSavedData

        allRows = bookIDs
            .map { bookID in
                Row(
                    bookID: bookID,
                    fileName: URL(fileURLWithPath: bookID, isDirectory: false).lastPathComponent,
                    // 実在判定はここでは行わない(下のscheduleExistenceScanが後から埋める)。
                    // 既に判定済みならその結果を引き継ぎ、再スキャン中に表示が
                    // 「確認中」へ巻き戻らないようにする。
                    existence: existenceByBookID[bookID] ?? .checking,
                    collectionCount: collectionStore.membershipCount(forBookID: bookID),
                    bookmarkCount: bookmarkStore.bookmarks(forBookID: bookID).count,
                    hasLayout: layoutStore.hasSettingsRow(forBookID: bookID) || layoutStore.hasPageOverrides(forBookID: bookID),
                    hasMetadata: hasUserMetadata(bookID),
                    offersLocating: locatableBookIDs.contains(bookID)
                )
            }
            // 一覧に出すのはフルパス1列だけになったため、並び順もパス基準にする
            // (同じフォルダの本が固まって並ぶため、「この検証用フォルダの分は丸ごと不要」と
            // いった掃除がしやすい)。
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        totalRowCount = allRows.count
        // 保存データが無くなった本(直前の削除など)のチェックは自動的に外す。残しておくと
        // 一覧のどこにも出ていない本が削除対象に数えられ続けることになる。
        selectedBookIDs.formIntersection(allRows.map(\.bookID))
        rebuildRows()
        scheduleExistenceScan(for: allRows.map(\.bookID))
    }

    // MARK: - 開き直し

    /// ウインドウが出ているか(`setPresented`)。ViewModel を作るのは最初に出たときなので、「出ている」から始める。
    private var isPresented = true

    /// ウインドウが出た・閉じた(LibraryCleanupWindow の `auxiliaryWindowPresence` ―― 補助ウインドウの共通の決まり)。
    ///
    /// **出たら、一覧と実在の判定を作り直す**(2026-10-04 の監査 TW-7)。以前は閉じて開き直しても、最初に開いたときの一覧と判定を
    /// そのまま見せていた。Finder で一時的に動かしていた本が「見つかりません」と出た状態で閉じ、本を戻してから開き直すと、判定は
    /// 「見つかりません」のまま ―― 「見つからないファイルだけ」で絞って「すべて選択」→「削除」で、**実在する本の保存データを消させた**
    /// (取り消せない)。判定のキャッシュ(`existenceByBookID`)は削除した本のぶんしか捨てていなかったので、`reload()` を呼ぶだけでは
    /// 足りない ―― 全部捨てて判定し直す。
    ///
    /// **閉じたら、選択・絞り込み・検索を捨てる。** 次に開いたときは新しい一覧なので、前回のチェックが見えない本に残っていると
    /// 「削除」の件数に紛れ込む。
    func setPresented(_ presented: Bool) {
        guard presented != isPresented else { return }
        isPresented = presented
        if presented {
            existenceByBookID.removeAll()
            locatableBookIDs.removeAll()
            reload()
        } else {
            selectedBookIDs.removeAll()
            filter = .all
            searchText = ""
            // 削除の確認の相手も捨てる(赤いボタンで確認ごと窓を閉じた後に開き直すと、古い相手のまま確認が出直す恐れがあった。
            // 2026-10-04 のレビューの R1-5。2026-12-08、段 5g でウインドウの @State からここへ移した)。
            pendingDeletion = nil
            // 閉じたウインドウのために確かめ続けない(開き直したら全部やり直す)。
            existenceScanTask?.cancel()
            // 「場所を指定…」の後の待ちもやめる(閉じたウインドウの一覧は読み直さない)。
            relocationWaits.values.forEach { $0.cancel() }
            relocationWaits.removeAll()
            existenceScanTask = nil
            isCheckingExistence = false
        }
    }

    // MARK: - 選択

    /// 一覧に出ている行がすべて選ばれているか(下部の「表示中をすべて選択」の状態)。
    var isEveryShownRowSelected: Bool {
        !rows.isEmpty && rows.allSatisfy { selectedBookIDs.contains($0.bookID) }
    }

    /// 一覧に出ている行だけをまとめて選ぶ/選択解除する。
    ///
    /// **表示されていない行の選択には触れない。** 選択は絞り込みをまたいで積み上げられる
    /// 作りなので(selectedBookIDsのコメント参照)、ここで丸ごと空にすると、別の絞り込みで
    /// 付けたチェックまで巻き添えで消える。
    func setAllShownRowsSelected(_ isSelected: Bool) {
        let shown = rows.map(\.bookID)
        if isSelected {
            selectedBookIDs.formUnion(shown)
        } else {
            selectedBookIDs.subtract(shown)
        }
    }

    // MARK: - 場所を指定…

    /// 「見つかりません」の行の「場所を指定…」(2026-12-06、計画の段 4。仕様 §4・§6 ―― `FileLocating`)。付け替えが当たったら一覧を
    /// 作り直す(このウインドウは通知で作り直さない作りなので、自分の操作の結果だけは待って読み直す ―― `reload` のコメント)。
    func locate(_ row: Row, undo: DataUndoStack?, locale: Locale) {
        let locating = FileLocating(
            fileRecords: collectionStore.fileRecords, collectionStore: collectionStore, undo: undo, locale: locale)
        // 見張りは `locate` の前に作る(付け替えの知らせは、`locate` が外すかを尋ねている間に届きうる ―― FileLocating.RelocationWatch)。
        let watch = FileLocating.RelocationWatch()
        let waitID = UUID()
        Task { @MainActor [weak self] in
            guard case .relocated(_, _, let from) = await locating.locate(bookID: row.bookID, name: row.fileName),
                  let self, self.isPresented else { return }
            // 自分の付け替えの知らせを待つ(期限は置かない。閉じたら `setPresented(false)` が取り消す)。
            let wait = Task { await watch.wait(for: from) }
            self.relocationWaits[waitID] = wait
            await wait.value
            self.relocationWaits[waitID] = nil
            guard !wait.isCancelled, self.isPresented else { return }
            self.existenceByBookID[row.bookID] = nil
            self.locatableBookIDs.remove(row.bookID)
            self.reload()
        }
    }

    /// 「場所を指定…」の後の、付け替えの知らせの待ち(閉じたら取り消す ―― `setPresented(false)`)。
    private var relocationWaits: [UUID: Task<Void, Never>] = [:]

    private func rebuildRows() {
        var filtered = allRows
        if filter == .missingOnly {
            filtered = filtered.filter { $0.existence == .missing }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            filtered = filtered.filter {
                $0.fileName.localizedCaseInsensitiveContains(query)
                    || $0.path.localizedCaseInsensitiveContains(query)
            }
        }
        rows = filtered
    }

    /// 見つからないと判定された本の件数(絞り込み前の全体に対して)。
    var missingCount: Int {
        allRows.filter { $0.existence == .missing }.count
    }

    // MARK: - 実在判定(非同期)

    /// bookIDごとの実在判定の結果。まだ判定できていないものは入っていない。
    private var existenceByBookID: [String: FileExistence] = [:]
    /// 「場所を指定…」を出す本(判定が「見つからない」 ―― ゴミ箱の中は含めない)。
    private var locatableBookIDs: Set<String> = []

    /// 走行中のスキャンの世代番号。スキャンを開始するたびに1増やし、完了時に一致するものだけを
    /// 受け付ける。
    ///
    /// 削除のたびにreload()→スキャンが走るため、前のスキャンが終わらないうちに次が始まりうる。
    /// 世代を見ないと、先に始まった古いスキャンが後から完了して新しい結果を上書きしたり、
    /// まだ走行中なのに進捗表示だけ消えたりする。
    private var existenceScanGeneration = 0
    /// 走っている実在判定(新しい判定を始めた・ウインドウを閉じたら取り消す。scheduleExistenceScan のコメント)。
    private var existenceScanTask: Task<Void, Never>?

    /// 実在判定を非同期に走らせる。判定は同定の記録の判定(`FileRecordStore.judgeForUse`。2026-12-06、段 3d の 2)で、メタデータの
    /// 編集ウインドウと同じ答え: 在る(動いた物は付け替えで付いていくので「在る」)/ 見つからない(ゴミ箱の中を含む)/ 分からない
    /// (未接続・確かめられない ―― 応答しない共有の期限切れを含む)。以前はこのウインドウが 4 つの表の行のブックマークを集めて自前で
    /// 確かめていた(`BookExistenceProbe.evaluateAtRecordedPath`)。ファイルに触るのは FileIO の上だけ。
    ///
    /// 判定済みの本は対象から外す。以前は削除のたびのreload()が残り全冊を無条件に再判定していたため、1冊消すだけで全件のスキャンを
    /// やり直していた。
    private func scheduleExistenceScan(for bookIDs: [String]) {
        let pending = bookIDs.filter { existenceByBookID[$0] == nil }
        guard !pending.isEmpty else {
            isCheckingExistence = false
            return
        }
        existenceScanGeneration &+= 1
        let generation = existenceScanGeneration
        isCheckingExistence = true
        // 前の判定の答えは世代で捨てる(開き直すたびに新しく始める)。
        existenceScanTask?.cancel()
        let fileRecords = collectionStore.fileRecords
        existenceScanTask = Task { [weak self] in
            let statuses = await fileRecords.judgeForUse(paths: pending)
            guard let self, !Task.isCancelled else { return }
            var result: [String: FileExistence] = [:]
            var locatable: Set<String> = []
            for bookID in pending {
                switch statuses[bookID] {
                case .present?, .respelled?, .moved?: result[bookID] = .exists
                case let status? where status.isNotFoundForSavedData:
                    result[bookID] = .missing
                    if status.offersLocating { locatable.insert(bookID) }
                default: result[bookID] = .unknown
                }
            }
            self.applyExistence(result, locatable: locatable, among: Set(pending), generation: generation)
        }
    }

    /// スキャン結果を一覧へ差し込む。自分より新しいスキャンが既に始まっている場合は破棄する。
    private func applyExistence(
        _ result: [String: FileExistence], locatable: Set<String>, among judged: Set<String>, generation: Int
    ) {
        guard generation == existenceScanGeneration else { return }
        isCheckingExistence = false
        locatableBookIDs = locatableBookIDs.subtracting(judged).union(locatable)
        let locatableNow = locatableBookIDs
        // 今回判定したぶんだけを足す(前回までの判定結果は残す。この呼び出しは一部の本しか
        // 対象にしていないため、丸ごと置き換えると判定済みの本が「確認中…」へ巻き戻る)。
        existenceByBookID.merge(result) { _, new in new }
        let resolvedByBookID = existenceByBookID
        allRows = allRows.map { row in
            let resolved = resolvedByBookID[row.bookID] ?? .unknown
            let offersLocating = locatableNow.contains(row.bookID)
            guard row.existence != resolved || row.offersLocating != offersLocating else { return row }
            return Row(
                bookID: row.bookID,
                fileName: row.fileName,
                existence: resolved,
                collectionCount: row.collectionCount,
                bookmarkCount: row.bookmarkCount,
                hasLayout: row.hasLayout,
                hasMetadata: row.hasMetadata,
                offersLocating: offersLocating
            )
        }
        rebuildRows()
    }

    /// 利用者が手を入れたメタデータの行があるか(ロック・直した欄・ルールセット・ファイルの書誌の取り込み)。
    private func hasUserMetadata(_ bookID: String) -> Bool {
        // 4 属性だけ読む(2026-12-08、段 5d ―― 全冊を回る所なので、値を丸ごと写さず目的の欄だけ読む)。
        metadataStore.hasUserMetadata(forBookID: bookID)
    }

    // MARK: - 削除の確認(2026-12-08、保存データの読み書きの共通化の段 5g でウインドウの @State から移した ―― 確認の文と、確かめた後に
    // 消すことをテストから確かめるため。台帳 B:(E4 の続き) の「取り消せない(確認文「取り消せません」)」)

    /// 削除確認の対象。nilの間は確認ダイアログを出さない。
    /// 行の削除ボタンによる1冊だけの削除と、チェックボックスで選んだ複数冊の削除の両方を
    /// この1つの状態で扱う。
    struct PendingDeletion: Identifiable {
        /// 1冊だけの場合はその表示名、まとめて削除の場合はnil。
        let displayName: String?
        let bookIDs: [String]
        /// 確認ダイアログを出し分けるためだけの識別子。bookIDsを連結して作ると、
        /// 数千冊を選んだときに巨大な文字列が毎回できてしまうため、
        /// この構造体を作るときに1つ振る。
        let id = UUID()
    }

    @Published var pendingDeletion: PendingDeletion?

    /// 行の削除ボタン(1 冊)。
    func requestDeletion(of row: Row) {
        pendingDeletion = PendingDeletion(displayName: row.fileName, bookIDs: [row.bookID])
    }

    /// 「選んだものを削除…」(チェックした本)。
    func requestDeletionOfSelection() {
        pendingDeletion = PendingDeletion(displayName: nil, bookIDs: Array(selectedBookIDs))
    }

    /// 確認の「削除」。取り消しの積み場所には積まない(この操作は取り消せない ―― 確認の文がそう言う)。
    func confirmDeletion(_ deletion: PendingDeletion) {
        deleteAllData(forBookIDs: deletion.bookIDs)
    }

    /// 確認の見出し(1 冊なら名前、まとめてなら冊数)。
    static func deletionTitle(for deletion: PendingDeletion, locale: Locale) -> String {
        if let name = deletion.displayName {
            return String(localized: "Delete saved data for “\(name)”?", language: locale)
        }
        return String(localized: "Delete saved data for \(deletion.bookIDs.count) books?", language: locale)
    }

    /// 確認の説明。説明は結果が予想と違う所だけ(ダイアログの作法 ―― docs/09。以前は消すものの一覧と「ファイル自体には触れません」
    /// 「この操作は取り消せません」の 3 文だった。2026-10-24 の実機確認)。
    static func deletionMessage(locale: Locale) -> String {
        String(localized: "The book file isn’t deleted. You can’t undo this action.", language: locale)
    }

    // MARK: - 削除

    /// 指定した本に関する保存データを、種類を問わずすべて削除する。
    /// 1冊だけの削除(行の削除ボタン)と、一覧に出ている全件の削除(「表示中をすべて削除」)の
    /// どちらもこの1つの経路を通る。
    ///
    /// 読書履歴(BookReadingState)まで消すのは、これを残すと「メタデータの編集」ウインドウにも
    /// この掃除ウインドウにも、その本の行が出続けてしまうため(この機能の目的が果たせない)。
    /// コレクションの所属も対象に含めており、一覧のインジケータで登録の有無が分かるようにしてある
    /// (削除前に確認ダイアログで何が消えるのかを明示する。LibraryCleanupWindow参照)。
    func deleteAllData(forBookIDs bookIDs: [String]) {
        savedData.deleteAllData(forBookIDs: bookIDs)
        // 消した本の実在判定の結果は用済み。残しておくと、同じパスの本が後からまた
        // 現れたときに古い判定を引き継いでしまう。
        for bookID in bookIDs {
            existenceByBookID.removeValue(forKey: bookID)
            locatableBookIDs.remove(bookID)
        }
        reload()
    }
}
