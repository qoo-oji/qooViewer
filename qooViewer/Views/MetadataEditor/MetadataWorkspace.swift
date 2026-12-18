import Combine
import Foundation
import Observation
import QooMetaKit
import QooMetaRules

/// 一覧の 1 冊(提案 + 利用者の修正)。画面はこれだけを見る。
///
/// qooMeta のアプリの `MetadataBookRow`(App/qooMeta/MetadataWorkspace.swift)を移したもの。違いは、本の ID がフルパス(qooViewer の
/// bookID)であることと、ロックしているか(`isLocked`)を持つこと。
nonisolated struct MetadataBookRow: Identifiable, Hashable, Sendable {
    /// 本の ID(bookID = フルパス)。
    let id: String
    /// 拡張子を除いたファイル名(型で読んだもの。隠せない列)。
    let fileName: String
    /// 名前が、どれかの型に合ったか。**型で読んだ結果そのもの(欄の位置など)は持たない** ―― 要るのは詳細に出す
    /// 1 冊ぶんだけで、その場で読み直せば済む。
    let matchedFormat: Bool
    /// 今の値(提案 + 利用者が直した欄。シリーズと巻は中核が導いたもの)。
    var metadata: QMBookMetadata
    /// 利用者の修正(欄・シリーズ・巻)。
    var confirmation: Confirmation
    var seriesID: SeriesID?
    var flags: Set<BookProposal.Flag>
    /// ロックしているか。鍵が掛かっている間は直せず、規則を変えても値が変わらない。
    let isLocked: Bool
    /// 本の実体が見つからない(灰色で出し、右クリックから保存データを削除できる)。
    let isMissing: Bool

    // 並べ替えの鍵(1 冊につき 1 度だけ作る。理由は qooMeta の MetadataBookRow のコメント)。
    private let authorsKey: String
    private let volumeKey: String
    private let seriesKey: String
    private let searchText: String
    /// ファイル名順での順位(小さいほうが先)。開いたときに 1 度だけ決める。
    let fileRank: Int
    /// 中身の見分け(1 冊につき 1 度だけ作る)。
    private let contentID: Int
    /// 2 段以上になる欄の段の数(1 段の欄は入れない。ほとんどの本は空)。一覧の行の高さを、欄の値を組み立てずに決めるため
    /// (qooMeta の `BookRow`)。段を持つのは著者・原作・情報だけ(`holdsSeveralInQooViewer`)。
    let tallFields: [QMBookMetadata.Field: Int]

    static func == (a: MetadataBookRow, b: MetadataBookRow) -> Bool { a.id == b.id && a.contentID == b.contentID }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(_ proposal: BookProposal, confirmation: Confirmation, isLocked: Bool, isMissing: Bool = false,
         fileRank: Int = 0) {
        self.fileRank = fileRank
        id = proposal.id
        fileName = proposal.name
        matchedFormat = proposal.reading.formatIndex != nil
        metadata = proposal.metadata
        self.confirmation = confirmation
        seriesID = proposal.seriesID
        flags = proposal.flags
        self.isLocked = isLocked
        self.isMissing = isMissing
        authorsKey = proposal.metadata.authors.count == 1 ? proposal.metadata.authors[0]
            : proposal.metadata.authors.joined(separator: "、")
        if let n = proposal.metadata.volumeSort {
            volumeKey = String(format: "%012.3f", n)
        } else {
            volumeKey = proposal.metadata.volume.isEmpty ? "\u{10FFFF}" : "~" + proposal.metadata.volume
        }
        seriesKey = proposal.metadata.series.isEmpty
            ? "\u{10FFFF}" + proposal.metadata.title : proposal.metadata.series + "\u{1}" + volumeKey
        // 検索欄の照合用に 1 度だけ畳む(LibrarySearchQuery。欄の区切りは語が当たらない文字)。
        searchText = LibrarySearchQuery.normalized(
            ([proposal.name] + QMBookMetadata.Field.allCases.flatMap { proposal.metadata.values($0) }).joined(separator: "\u{1}")
        )
        tallFields = Self.tallFields(of: proposal.metadata)
        var hasher = Hasher()
        hasher.combine(proposal.metadata)
        hasher.combine(confirmation)
        hasher.combine(proposal.seriesID)
        hasher.combine(proposal.flags)
        hasher.combine(proposal.name)
        hasher.combine(isLocked)
        hasher.combine(isMissing)
        contentID = hasher.finalize()
    }

    /// 提案はそのまま、確定した内容と登録の有無だけを替えた行。
    func with(confirmation: Confirmation, isLocked: Bool, isMissing: Bool) -> MetadataBookRow {
        MetadataBookRow(copying: self, confirmation: confirmation, isLocked: isLocked, isMissing: isMissing)
    }

    private init(copying row: MetadataBookRow, confirmation: Confirmation, isLocked: Bool, isMissing: Bool) {
        id = row.id
        fileName = row.fileName
        matchedFormat = row.matchedFormat
        metadata = row.metadata
        self.confirmation = confirmation
        seriesID = row.seriesID
        flags = row.flags
        self.isLocked = isLocked
        self.isMissing = isMissing
        authorsKey = row.authorsKey
        volumeKey = row.volumeKey
        seriesKey = row.seriesKey
        searchText = row.searchText
        tallFields = row.tallFields
        fileRank = row.fileRank
        var hasher = Hasher()
        hasher.combine(row.contentID)
        hasher.combine(confirmation)
        hasher.combine(isLocked)
        hasher.combine(isMissing)
        contentID = hasher.finalize()
    }

    func matches(_ query: LibrarySearchQuery) -> Bool { query.matches(normalized: searchText) }

    nonisolated private static func tallFields(of metadata: QMBookMetadata) -> [QMBookMetadata.Field: Int] {
        var tall: [QMBookMetadata.Field: Int] = [:]
        for field in QMBookMetadata.Field.allCases where field.holdsSeveralInQooViewer {
            let count = metadata.values(field).count
            if count > 1 { tall[field] = count }
        }
        return tall
    }

    /// 利用者が直した(確定した)欄。
    var edited: Set<QMBookMetadata.Field> { Set(confirmation.fields.values.keys) }

    /// 直した欄がある、ロックしていない本か(一覧で青く出す)。
    var hasUnlockedEdits: Bool { !isLocked && (!edited.isEmpty || hasConfirmedSeries || hasConfirmedVolumeSort) }

    /// 巻数(並べ替え用)を利用者が確定しているか。
    var hasConfirmedVolumeSort: Bool { confirmation.fields.volumeSort != nil }

    /// シリーズか巻を利用者が確定しているか(一覧と詳細の印)。
    var hasConfirmedSeries: Bool {
        switch confirmation {
        case .none, .fields: false
        case .series, .notInSeries: true
        }
    }

    var volumeSortText: String {
        metadata.volumeSort.map(QMBookMetadata.volumeSortText) ?? ""
    }

    subscript(sortKey field: QMBookMetadata.Field) -> String {
        switch field {
        case .authors: authorsKey
        case .volume: volumeKey
        case .series: seriesKey
        default: metadata[field]
        }
    }

    /// DB に書く値。
    var values: BookMetadataValues { BookMetadataValues(metadata) }
}

/// 絞り込みの値: 値か「(空)」。
nonisolated enum MetadataValueKey: Hashable, Comparable {
    case empty
    case value(String)

    var label: String {
        switch self {
        case .empty: "(empty)".ui
        case .value(let v): v
        }
    }
}

/// 「メタデータの編集」ウインドウの中身: メタデータ生成が並べている本の一覧と、それへの修正。
///
/// qooMeta のアプリの 3 ページ目(確認・編集)の `MetadataWorkspace` を移したもの(docs/plans/qoometa-smart-library-plan.md)。
///
/// ■ メタデータ生成の上で(2026-09-22、docs/plans/metadata-generator-plan.md)
/// 値を作って DB へ書くのは `MetadataGenerator` だけ。この窓が持つのは**行の形**(ロック・直した欄・ルールセット ――
/// `BookMetadataRowState`)で、直したら**その場で** DB へ書き、メタデータ生成に読み直してもらう(`update()`)。
/// 提案(値・型に合ったか・推定した巻・シリーズの組)はメタデータ生成の索引から受け取る(`updates`)。
/// 以前はこの窓が自分の索引で読んで値も書いていたので、スマートライブラリや本を開いたときの読みと食い違い、直しが DB へ
/// 届く前の知らせで直しが戻ることもあった(利用者の報告)。行の形はその場で書くので、その隙間はもう無い。
///
/// ■ qooViewer での違い
/// - 並ぶ本 = メタデータ生成が並べている本(すべて DB に登録されている。利用者の指示 2026-09-22)。
/// - ロックした本は**すべての欄を確定した内容**としてメタデータ生成に渡る(`BookMetadataValues.confirmation`)ので、規則を
///   変えても値は変わらず、鍵を外すまで直せない。**ロックした行の値は、ロックした時にしか書かない**。
/// - 取り消し(⌘Z)はロックしていない本の直しだけ。ロックと削除は歩みに入れない。
/// - ルールセットは本ごとに自動で選ぶ(qooMeta の段 2 の「自動」と同じ条件。決まらない本は既定のルールセット)。
///   右クリックの「ファイル名の解析ルール」で本ごとに替えられる(替えたルールセットも行に残る)。
@MainActor @Observable
final class MetadataWorkspace {
    private(set) var books: [MetadataBookRow] = []
    /// `books` が変わるたびに進む番号(規則の窓へ名前とルールセットを渡し直すきっかけ。監査 MD-5)。
    private(set) var booksRevision = 0
    /// 計算し直している最中か。
    var isWorking: Bool { working > 0 }
    private var working = 0

    private(set) var rules: CompiledRules
    private(set) var formats: FormatPresets
    /// 本ごとの DB の行の形(ロック・直した欄・ルールセット)。この窓が書いた・DB から読んだもの。**これが持ちもの。**
    private var states: [String: BookMetadataRowState] = [:]
    /// 実体が見つからない本(窓を開いたあとに、画面の外で確かめた結果)。
    private var missing: Set<String> = []
    /// 並べている本(メタデータ生成の並び)。
    private var order: [String] = []
    private var positionByID: [String: Int] = [:]
    private var sortedPositions: [Int] = []
    private var fileRanks: [String: Int] = [:]
    private var isBatching = false
    private var pendingSearch: Task<Void, Never>?
    /// ロック・鍵を外したあとの絞り込みなど、順に流す仕事。
    private var tail: Task<Void, Never>?
    /// 行の手がかり(ブックマークと識別子)を外で作って入れる仕事(`commit`)。頼んだ順に 1 つずつ。`settle` が待つ。
    @ObservationIgnored private var locatorWork: Task<Void, Never>?
    @ObservationIgnored private let generator: MetadataGenerator
    @ObservationIgnored private let store: BookMetadataStore
    @ObservationIgnored private var subscription: AnyCancellable?
    /// いま DB へ書いている最中(その知らせで、自分の行を読み直さない)。
    @ObservationIgnored private(set) var isWritingBack = false

    var genreFilter: MetadataValueKey? { didSet { if genreFilter != oldValue { filtersChanged(countsToo: true) } } }
    var authorFilter: MetadataValueKey? { didSet { if authorFilter != oldValue { filtersChanged() } } }
    var stateFilter: StateFilter = .all { didSet { if stateFilter != oldValue { filtersChanged() } } }
    var searchText = "" { didSet { if searchText != oldValue { searchChanged() } } }
    var selection: Set<MetadataBookRow.ID> = [] { didSet { if selection != oldValue { selectionChanged() } } }
    var sortOrder: [KeyPathComparator<MetadataBookRow>] = [KeyPathComparator(\MetadataBookRow.fileRank)] {
        didSet { if sortOrder != oldValue { sortAll(); applyFilters() } }
    }

    private(set) var selectedBooks: [MetadataBookRow] = []
    private(set) var selectionToken = 0
    /// 何段もあるセルで選んだ段(絞り込みの帯の「上へ」「下へ」が動かす)。その本が選ばれていなくなったら外す。
    var lineSelection: LineSelection?
    /// 一覧のセルを書き換えている最中か(表が知らせる)。その間は段を動かさない ―― 書き換えている段は番号で覚えているので、
    /// 動かしたあとに確定すると、別の値を書き換えてしまう(2026-10-01 のレビュー: 著者 [A, B, C] の B を直しかけて ⌥⌘↑ を押し、
    /// Return で確定すると [B, X, C] になり A が消えた)。
    var isEditingCell = false
    /// 書き換えているセルを打った値で確定させる口(表が入れる。`MetadataBookTable.registerCellCommit`)。
    @ObservationIgnored var commitEditingCell: (() -> Void)?

    /// 書き換えているセルがあれば、先に確定させる(2026-10-04 の監査 MD-7)。ツールバー・右クリックの「ロック」「メタデータを
    /// 再生成」は、フィールドエディタの確定を起こさない(実測: 打ちかけのままツールバーのロックを押すと、書き換える前の値で
    /// ロックされ、続く Return で打った値が黙って捨てられた)。確定は `commit` → `edit` を通り DB へ書くので、続くロックは
    /// その読みが届いてから値を読む(`setLocked` の待ち)。鍵の列のボタンは、押すと表が焦点を取るので確定が先に届く。
    func commitEditingCellIfNeeded() {
        guard isEditingCell else { return }
        commitEditingCell?()
    }

    /// 1 冊の中の、ある欄の 1 段。
    struct LineSelection: Hashable {
        let id: MetadataBookRow.ID
        let column: LineColumn
        /// 上からの段の番号(0 が一番上)。
        var index: Int
    }

    /// 段を持つ欄(値をいくつも持てる欄 ―― 著者・原作・情報)。qooMeta はシリーズと巻数の組も段にする(足したシリーズ)が、
    /// qooViewer はシリーズを 1 つに固定したので持たない(利用者の判断 2026-10-01)。
    enum LineColumn: Hashable {
        case field(QMBookMetadata.Field)
    }
    /// 「この本を見える位置へ」の頼み(画面が受けて一覧をスクロールする。`reveal`)。同じ本へ 2 度頼めるよう通し番号を持つ
    /// (スマートライブラリの `SmartLibraryViewState.RevealRequest` と同じ形)。
    private(set) var revealRequest: RevealRequest?
    struct RevealRequest: Equatable {
        let id: String
        let serial: Int
    }
    private var revealSerial = 0
    private(set) var visiblePositions: [Int] = []
    var rows: [MetadataBookRow] { visiblePositions.map { books[$0] } }
    private(set) var genreValues: [(key: MetadataValueKey, count: Int)] = []
    private(set) var authorValues: [(key: MetadataValueKey, count: Int)] = []

    /// 本の状態での絞り込み(qooMeta の「シリーズを確定した本」は持たない ―― 確定という段階は、ロック = 登録と紛らわしいので
    /// 右クリックからも外した。利用者の指示 2026-09-21)。qooViewer では「型に合わなかった」(2 ページ目を持たない代わりの入口。利用者の指示
    /// 2026-09-21)と、登録の有無を足した。
    enum StateFilter: String, CaseIterable, Identifiable {
        case all, unmatched, missing, notLocked, locked, notInSeries, noVolume, edited
        var id: Self { self }
        var label: String {
            switch self {
            case .all: "All".ui
            case .unmatched: "Matched no file name format".ui
            case .missing: "Book not found".ui
            case .notLocked: "Not locked".ui
            case .locked: "Locked".ui
            case .notInSeries: "Not in a series".ui
            case .noVolume: "No volume".ui
            case .edited: "Edited but not locked".ui
            }
        }
        func contains(_ book: MetadataBookRow) -> Bool {
            switch self {
            case .all: true
            case .unmatched: !book.matchedFormat
            case .missing: book.isMissing
            case .notLocked: !book.isLocked
            case .locked: book.isLocked
            case .notInSeries: book.seriesID == nil && book.metadata.series.isEmpty
            case .noVolume: book.metadata.volume.isEmpty
            case .edited: book.hasUnlockedEdits
            }
        }
    }

    // MARK: - 開く

    private init(generator: MetadataGenerator, store: BookMetadataStore) {
        self.generator = generator
        self.store = store
        rules = generator.rules
        formats = generator.rules.formats
    }

    /// 開く(メタデータ生成が読み終えるのを待ってから並べる)。
    /// - Parameter reregistersDeletedBooks: 利用者が窓を開いたときだけ true。窓が自分で作り直すとき(`MetadataEditorModel.reopen`)は
    ///   false ―― 削除した本が、利用者が何もしないうちに戻ってこないように(2026-09-23 の 3 回目の監査の低)。
    static func open(
        generator: MetadataGenerator, store: BookMetadataStore, reregistersDeletedBooks: Bool = true
    ) async -> MetadataWorkspace {
        // メタデータを削除した本も、窓を開き直せばまた並べて登録する(利用者の指示 2026-09-22: 覚えてはおかない)。
        if reregistersDeletedBooks { generator.reregisterDeletedBooks() }
        await generator.update()
        let workspace = MetadataWorkspace(generator: generator, store: store)
        // 行を組む重い部分(名前順の順位・数千冊ぶんの行・並べ替え)は画面の外で行う(表示の切り替えの監査の 17、2026-09-27)。
        // 以前はここで reloadAll をメインで呼んでいて、窓を開いた直後にメインが止まり、読み込み中の表示(ProgressView)まで
        // 固まっていた(docs/plans/qoometa-smart-library-plan.md の実測: 2,500 冊で 0.7〜1.2 秒)。材料はメインで集め、
        // 組んだ結果をメインで入れる ―― 中身は reloadAll と同じ関数(buildRows)で作るので、結果は以前と変わらない。
        //
        // 組んでいる間にメタデータ生成の回が届いた・DB の行が変わった(revision が進んだ)ときは、組んだものを捨てて、
        // 以前と同じくメインで組み直す(材料が古いため)。購読は組む前に始め、その間に届いた知らせを取りこぼさない。
        let revisionBeforeBuilding = store.revision
        let input = workspace.rowsInput()
        workspace.isBuildingInitialRows = true
        workspace.subscription = generator.updates.sink { [weak workspace] update in
            MainActor.assumeIsolated {
                guard let workspace else { return }
                if workspace.isBuildingInitialRows {
                    workspace.missedUpdateWhileBuilding = true
                    return
                }
                workspace.generatorDidUpdate(update)
            }
        }
        let built = await Task.detached(priority: .userInitiated) { Self.buildRows(input) }.value
        workspace.isBuildingInitialRows = false
        if workspace.missedUpdateWhileBuilding || store.revision != revisionBeforeBuilding {
            workspace.reloadAll()
        } else {
            workspace.apply(built, from: input)
        }
        return workspace
    }

    /// 開いている最中(画面の外で最初の行を組んでいる間)か。その間に届いたメタデータ生成の知らせは、組み終えてから全部を
    /// 組み直すことで受ける(`open`)。
    @ObservationIgnored private var isBuildingInitialRows = false
    @ObservationIgnored private var missedUpdateWhileBuilding = false

    /// 行を組む材料(メインで集める。`buildRows` へ渡す)。
    private struct RowsInput: Sendable {
        let order: [String]
        let names: [(id: String, name: String)]
        /// 並びの順(提案の無い本は除く)。
        let proposals: [BookProposal]
        let states: [String: BookMetadataRowState]
        let missing: Set<String>
        let sortOrder: [KeyPathComparator<MetadataBookRow>]
    }

    /// 組んだ行(`buildRows` の結果)。
    private struct BuiltRows: Sendable {
        let fileRanks: [String: Int]
        let rows: [MetadataBookRow]
        let sortedPositions: [Int]
    }

    /// 並びと行の形を読み直し、行をすべて作り直す(開いたとき・規則が変わったとき・並ぶ本が変わったとき)。
    private func reloadAll() {
        let input = rowsInput()
        apply(Self.buildRows(input), from: input)
    }

    /// 行を組む材料をメタデータ生成と DB から集める(メイン。辞書を引くだけ)。
    ///
    /// 行の形は `allRecords()`(revision が同じ間は控えを返す)から引く(表示の切り替えの監査の 17、2026-09-27)。以前は本ごとに
    /// `record(forBookID:)` を呼び、そのたびに直した欄の JSON を解き直していた。中身は同じもの(allRecords のコメント)。
    private func rowsInput() -> RowsInput {
        let order = generator.listedBookIDs
        let records = store.allRecords()
        var states: [String: BookMetadataRowState] = [:]
        for id in order { if let record = records[id] { states[id] = record.rowState } }
        let names = order.map { (id: $0, name: generator.input(for: $0)?.name ?? MetadataRulesStore.baseName(forBookID: $0)) }
        return RowsInput(order: order, names: names, proposals: order.compactMap { generator.proposal(for: $0) },
                         states: states, missing: missing.intersection(order), sortOrder: sortOrder)
    }

    /// 名前順の順位・行・並べ替えを作る。純粋な計算で、画面の外でも呼べる(`open`)。
    nonisolated private static func buildRows(_ input: RowsInput) -> BuiltRows {
        let byName = input.names.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fileRanks = Dictionary(byName.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let rows = input.proposals.map { proposal in
            makeRow(proposal, state: input.states[proposal.id], isMissing: input.missing.contains(proposal.id),
                    fileRank: fileRanks[proposal.id] ?? 0)
        }
        return BuiltRows(fileRanks: fileRanks, rows: rows,
                         sortedPositions: sortedPositions(of: rows, by: input.sortOrder))
    }

    /// 組んだ行を入れる(以前の reloadAll の後半と同じ順)。
    private func apply(_ built: BuiltRows, from input: RowsInput) {
        rules = generator.rules
        formats = generator.rules.formats
        order = input.order
        states = input.states
        fileRanks = built.fileRanks
        let listed = Set(order)
        // 付け替えた本の選択・灰色・段の選択・取り消しの歩みを、新しい bookID の行へ移す(followRelocation)。絞る前に。
        carryRelocations(listed: listed)
        missing.formIntersection(listed)
        selection.formIntersection(listed)
        // 並べ替えは組んだときの sortOrder で済ませてある。入れるまでに変わっていたら(メインの外で組んだ間)並べ直す。
        replaceBooks(built.rows, sortedPositions: sortOrder == input.sortOrder ? built.sortedPositions : nil)
    }

    private func generatorDidUpdate(_ update: MetadataGenerator.Update) {
        if update.isFull || !Self.sameMembers(generator.listedBookIDs, order) {
            // 付け替えた本の歩みは、捨てる前に新しい bookID へ移す(followRelocation)。
            carryRelocations(listed: Set(generator.listedBookIDs))
            forgetUndo(for: Set(order).subtracting(generator.listedBookIDs))
            reloadAll()
            return
        }
        var changed: [Int] = []
        var books = self.books
        self.books = []
        for id in update.changedIDs {
            guard let position = positionByID[id], let proposal = generator.proposal(for: id) else { continue }
            books[position] = makeRow(proposal)
            changed.append(position)
        }
        self.books = books
        resort(changed)
        booksChanged()
    }

    private func makeRow(_ proposal: BookProposal) -> MetadataBookRow {
        let id = proposal.id
        return Self.makeRow(proposal, state: states[id], isMissing: missing.contains(id), fileRank: fileRanks[id] ?? 0)
    }

    /// 行を作る本体(画面の外で最初の行を組む `buildRows` と共有するため、持ちものを引数で受ける)。
    nonisolated private static func makeRow(_ proposal: BookProposal, state: BookMetadataRowState?, isMissing: Bool,
                                            fileRank: Int) -> MetadataBookRow {
        MetadataBookRow(proposal, confirmation: displayConfirmation(state, values: BookMetadataValues(proposal.metadata)),
                        isLocked: state?.isLocked == true, isMissing: isMissing, fileRank: fileRank)
    }

    /// 行に持たせる確定した内容(直した欄の青い字・確定したシリーズの印に使う)。ロックした本はすべての欄。
    private func displayConfirmation(_ id: String, values: BookMetadataValues) -> Confirmation {
        Self.displayConfirmation(states[id], values: values)
    }

    nonisolated private static func displayConfirmation(_ state: BookMetadataRowState?, values: BookMetadataValues) -> Confirmation {
        guard let state else { return .none }
        return state.isLocked ? values.confirmation : state.edits
    }

    /// 提案は変わらず、行の形(ロック・直した欄)や実体の有無だけが変わった本の行を作り直す。
    private func refreshRegistration(_ ids: some Sequence<String>) {
        var changed: [Int] = []
        for id in ids {
            guard let position = positionByID[id] else { continue }
            let old = books[position]
            let confirmation = displayConfirmation(id, values: old.values)
            guard old.isLocked != isLocked(id) || old.confirmation != confirmation || old.isMissing != missing.contains(id)
            else { continue }
            books[position] = old.with(confirmation: confirmation, isLocked: isLocked(id), isMissing: missing.contains(id))
            changed.append(position)
        }
        guard !changed.isEmpty else { return }
        resort(changed)
        booksChanged()
    }

    /// - Parameter sortedPositions: 今の `sortOrder` で並べ替え済みの位置(`buildRows` が画面の外で作ったもの)。nil ならここで並べる。
    private func replaceBooks(_ rows: [MetadataBookRow], sortedPositions presorted: [Int]? = nil) {
        books = rows
        positionByID = Dictionary(rows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        if let presorted, presorted.count == rows.count {
            sortedPositions = presorted
        } else {
            sortAll()
        }
        booksChanged()
    }

    private func booksChanged() {
        booksRevision &+= 1
        isBatching = true
        rebuildCounts()
        if let g = genreFilter, !genreValues.contains(where: { $0.key == g }) {
            genreFilter = nil
            rebuildCounts()
        }
        if let a = authorFilter, !authorValues.contains(where: { $0.key == a }) { authorFilter = nil }
        isBatching = false
        applyFilters()
    }

    // MARK: - DB へ書く

    /// 行の形を DB へ書き、メタデータ生成に読み直してもらう。値は、ロックを掛けた本(`lockValues`)なら見えている値、
    /// ほかは DB の今の値のまま(ロックしていない本の値はメタデータ生成が書く)。
    private func commit(_ ids: some Sequence<String>, lockValues: [String: BookMetadataValues] = [:]) {
        var mounts: VolumeTable?
        let sorted = Set(ids).sorted()
        // 手がかりはメインの外で作って後から入れる(`BookMetadataStore.fillLocators`。2026-09-23 の 3 回目の監査の低: 「すべて選択」
        // してロックすると、数千冊ぶんのブックマークの作成と stat をメインで行っていた。そのときは 20 冊までをその場(メイン)で
        // 作っていたが、それもやめて常に外で作る ―― 2026-10-11 の規約監査)。
        var deferred: [String] = []
        let entries = sorted.compactMap { id -> BookMetadataStore.BatchEntry? in
            // 付け替え済みでまだ組み直していない本は、新しい bookID の行へ書く(`writeID`。2026-10-04 のレビューの R4-2)。
            // 行の形・見えている値はこの一覧の id(古い bookID)のまま引く。
            let target = writeID(id)
            guard let state = states[id],
                  let values = lockValues[id] ?? store.record(forBookID: target)?.values ?? row(id)?.values
            else { return nil }
            // 利用者が手を入れた行(ロック・直した欄・ルールセット)には、本の場所の手がかり(識別子とブックマーク)を持たせる。
            // 無いと、アプリの外で名前を変えたときに行が古いパスに取り残される(開いたときの追従は識別子、起動後の追従は
            // ブックマークで探す。2026-09-22 の監査)。手がかりはストアが「まだ無いときだけ」書く。見つからない本とネットワークの
            // 本には触らない(外で作るにしても、応答しない共有で FileSystem のスレッドを塞がないように)。
            if state != BookMetadataRowState(isLocked: false), !missing.contains(id) {
                // `URL(fileURLWithPath:)`(isDirectory 無し)はフォルダかどうかを lstat する ―― 下のネットワークの判定より前に触っていた
                // (2026-10-06 の応答性の点検 R3-6)。パスから作るだけにする。
                let url = URL(filePath: target)
                if mounts == nil { mounts = FileSystem.volumes() }
                // 手がかりが足りているか(項目ごとの記録 ―― 窓口 C)は、下の仕事の中で確かめる。
                if let mounts, !mounts.isOnDisconnectedVolume(url), !mounts.traits(of: url).mayStall {
                    deferred.append(target)
                }
            }
            return BookMetadataStore.BatchEntry(
                bookID: target, values: values, state: state, recording: Recording.of(bookID: target, leavesNoRecord: false)
            )
        }
        guard !entries.isEmpty else { return }
        isWritingBack = true
        store.upsertAll(entries)
        isWritingBack = false
        if !deferred.isEmpty {
            let ids = deferred
            let previous = locatorWork
            locatorWork = Task { [store] in
                await previous?.value
                let recorded = await store.records.anchors(for: ids)
                let ids = ids.filter { BookRowAnchors.isIncomplete(recorded[$0]) }
                guard !ids.isEmpty else { return }
                let locators = await FileSystem.run(urgency: .soon) { access in
                    Dictionary(ids.map { ($0, BookMetadataStore.makeLocator(for: access.fileURL(path: $0), access: access)) },
                               uniquingKeysWith: { a, _ in a })
                }
                store.fillLocators(locators)
            }
        }
        refreshFromGenerator()
    }

    /// メタデータ生成に読み直してもらう(変わった本の提案は `updates` で届く)。
    private func refreshFromGenerator() {
        committed &+= 1
        let count = committed
        let previous = tail
        working += 1
        tail = Task { [generator] in
            await previous?.value
            await generator.update()
            self.reflected = max(self.reflected, count)
            self.working -= 1
        }
    }

    /// DB へ書いた回数と、そのうちメタデータ生成の読みが届いた回数(`setLocked` が、まだ届いていない直しを待つかを決める)。
    @ObservationIgnored private var committed = 0
    @ObservationIgnored private var reflected = 0

    // MARK: - ほかの画面が DB を変えたとき

    /// 1 冊ぶんのシート・保存データの読み込み・ビューアの取り込みなど、この窓の外で DB が変わったとき、その本の行の形を
    /// DB に合わせる(nil なら行が消えた ―― 一覧から外す)。取り消しの歩みには入れない。値はメタデータ生成が読み直して届ける。
    func applyExternalChanges(_ changes: [String: BookMetadataRecord?]) {
        var changedIDs: [String] = []
        var gone = Set<String>()
        for (id, record) in changes {
            guard positionByID[id] != nil else { continue }
            guard let record else {
                if states[id] != nil { gone.insert(id) }
                continue
            }
            let state = record.rowState
            if states[id] == state, !record.isLocked || row(id)?.values == record.values.trimmed { continue }
            states[id] = state
            changedIDs.append(id)
        }
        if !gone.isEmpty { removeBooks(gone) }
        guard !changedIDs.isEmpty else { return }
        forgetUndo(for: Set(changedIDs))
        refreshRegistration(changedIDs)
        // 外で書かれた直しも「DB へ書いたが、まだ読みが届いていない」に数える(2026-10-04 の監査 MD-14)。以前は `committed` を
        // 進めなかったので、インスペクタで直した直後(メタデータ生成の回 ―― 300ms 後 ―― の前)にこの窓でロックすると、`setLocked` が
        // 待たずに見えている古い値でロックし、直しが失われた(実測)。読みが届いてからロックする道に乗せる。
        refreshFromGenerator()
    }

    // MARK: - 本の付け替え

    /// 付け替えの知らせで分かった、並べている本の旧 → 新(まだ新しい bookID の行が来ていないもの)。
    @ObservationIgnored private var pendingRelocations: [String: String] = [:]
    /// 移し終えた旧 → 新(書き換えていたセルが古い bookID で確定しても、新しい行へ書く。`currentID`)。
    @ObservationIgnored private var carriedRelocations: [String: String] = [:]

    /// 一覧の本が付け替えられた(2026-10-04 の監査 MD-2。`BookRelocationNotice`)。並べている本のうち移ったものを覚え、メタデータ生成の
    /// 次の回が新しい bookID の行を並べたときに、選択・灰色・段の選択・取り消しの歩みをそちらへ移す(`carryRelocations`)。
    ///
    /// 以前は付け替えのたびに窓の中身を作り直していた(`MetadataEditorModel.reopen`)ので、書き換えていたセル・絞り込み・検索・
    /// 並べ替え・選択・取り消しが黙って消えた。行の入れ替えはメタデータ生成の回(`generatorDidUpdate` → `reloadAll`。行の形は DB から
    /// 読み直す)に任せ、絞り込み・検索・並べ替えはそのまま残る。
    /// - Returns: 移った、並べている本(古い bookID)。
    @discardableResult
    func followRelocation(_ notice: BookRelocationNotice) -> Set<String> {
        for (old, new) in pendingRelocations {
            if let newer = notice.newBookID(for: new) { pendingRelocations[old] = newer }
        }
        var moved = Set<String>()
        for id in order {
            guard let new = notice.newBookID(for: id) else { continue }
            pendingRelocations[id] = new
            moved.insert(id)
        }
        return moved
    }

    /// 付け替えを待っている本(古い bookID)。
    var relocatingBookIDs: Set<String> { Set(pendingRelocations.keys) }

    /// 新しい bookID が並んだ本の状態を移す(`followRelocation`)。
    private func carryRelocations(listed: Set<String>) {
        let ready = pendingRelocations.filter { listed.contains($0.value) && !listed.contains($0.key) }
        guard !ready.isEmpty else { return }
        for old in ready.keys { pendingRelocations[old] = nil }
        carriedRelocations.merge(ready) { _, new in new }
        func current(_ id: String) -> String { ready[id] ?? id }
        missing = Set(missing.map(current))
        pendingLockIDs = Set(pendingLockIDs.map(current))
        undoSteps = undoSteps.map { $0.rekeyed(current) }
        redoSteps = redoSteps.map { $0.rekeyed(current) }
        if let line = lineSelection, let new = ready[line.id] {
            lineSelection = LineSelection(id: new, column: line.column, index: line.index)
        }
        if let request = revealRequest, let new = ready[request.id] {
            revealRequest = RevealRequest(id: new, serial: request.serial)
        }
        let moved = Set(selection.map(current))
        if moved != selection { selection = moved }
    }

    /// 書き込みの相手の bookID。付け替えで移し終えた古い bookID なら新しいほう(セルの書き換えは始めたときの bookID で確定する)。
    private func currentID(_ id: String) -> String {
        positionByID[id] == nil ? (carriedRelocations[id] ?? id) : id
    }

    /// 一覧の id(`currentID` で引き直した後)の本を、**DB のどの bookID へ書くか**(2026-10-04 のレビューの R4-2)。
    ///
    /// 付け替えの知らせ(`followRelocation`)から、メタデータ生成の次の回が新しい bookID の行を並べる(`carryRelocations`)までの間
    /// (300ms の待ち + 生成 1 回 + 組み直し)は、一覧に古い bookID の行が残る。その間の書き込み(セルの確定・ツールバーの操作・
    /// 取り消し)を古い bookID へ書くと、付け替えで空いた実在しないパスに行を作り直し、次の回では古い ID も並ぶので
    /// `carryRelocations` の条件が外れて、直した値は孤児の行に残った。DB の行はもう新しい bookID にあるので、そちらへ書く。
    /// 古い bookID に行が残っている(移った先に行があって付け替えが動かさなかった)なら、古いほうのまま ―― その行が一覧の行。
    private func writeID(_ id: String) -> String {
        guard let new = pendingRelocations[id], store.metadata(forBookID: id) == nil else { return id }
        return new
    }

    /// 流している変更(DB への書き込みとメタデータ生成の読み直し)がすべて終わるまで待つ(テストと、書き出す前の確かめ用)。
    func settle() async {
        while let current = tail {
            await current.value
            if tail == current { break }
        }
        // 手がかりの書き込みも済ませる(以前は 20 冊まではその場で書いていた ―― `commit`。テストと窓を閉じる前の待ち合わせのため)。
        while let current = locatorWork {
            await current.value
            if locatorWork == current { break }
        }
        // 外の書き込みでメタデータ生成が待っている回(少し待ってから読む)も、ここで読ませる。
        await generator.update()
    }

    /// その本が一覧にあるか。
    func contains(_ id: String) -> Bool { positionByID[id] != nil }

    /// 一覧にある本の ID(外の変更を確かめるとき)。
    var bookIDs: [String] { order }

    // MARK: - まとめて書き換える

    func set(_ field: QMBookMetadata.Field, to newValues: [String], for ids: Set<MetadataBookRow.ID>) {
        let list = newValues.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // 1 つに固定した欄(タイトル・ジャンル・イベント・シリーズ・巻数)は先頭だけ(`holdsSeveralInQooViewer`)。
        let values = field.holdsSeveralInQooViewer ? list : Array(list.prefix(1))
        edit("Change %@".ui(field.labelKey.ui), ids) { input in
            var fields = input.confirmation.fields
            fields[field] = values
            input.confirmation = input.confirmation.withFields(fields)
        }
    }

    func revert(_ field: QMBookMetadata.Field, for ids: Set<MetadataBookRow.ID>) {
        edit("Revert %@ to the proposal".ui(field.labelKey.ui), ids) { input in
            var fields = input.confirmation.fields
            fields[field] = nil
            input.confirmation = input.confirmation.withFields(fields)
        }
    }

    // MARK: - シリーズの操作

    func suggestedSeriesName(for ids: Set<MetadataBookRow.ID>) -> String? {
        BulkEdit.suggestedSeriesName(forTitles: ids.compactMap { positionByID[$0] }.sorted().map { books[$0].metadata.title },
                                     rules: rules)
    }

    func setSeries(_ name: String, for ids: Set<MetadataBookRow.ID>) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        edit("Set the series to “%@”".ui(trimmed), ids) { input in
            guard let row = self.row(input.id) else { return }
            input.confirmation = Self.seriesConfirmation(trimmed, for: row, edits: input.confirmation)
        }
    }

    /// シリーズ名を `name` にしたときの直した欄。**シリーズが変わる本は、巻を新しいシリーズ名で読み直す**(巻数(表示)も
    /// 並べ替え用の巻数も確定を外し、qooMeta の提案に任せる ―― タイトルの新しいシリーズ名の後ろから読んだ巻、読めなければ推定。
    /// 2026-09-22、利用者の指示。巻はシリーズの中の番号なので、前のシリーズの巻をそのまま持ち越さない。いったんは巻を消していたが、
    /// 提案に戻すほうが望まれた)。名前が今のシリーズ名と同じ本(1 つのシリーズにまとめるとき、もとからそのシリーズの本)と、
    /// 表記だけを直した本(空白・記号・全角半角・大文字小文字の違いだけ。`sameSeriesName`)は、巻をそのまま残す。
    static func seriesConfirmation(_ name: String, for row: MetadataBookRow, edits: Confirmation) -> Confirmation {
        guard !sameSeriesName(name, currentSeriesName(row)) else {
            return .series(name: name, volume: confirmedVolume(row), fields: edits.fields)
        }
        var fields = fieldsForNewVolume(edits)
        fields[.volume] = nil
        return .series(name: name, volume: nil, fields: fields)
    }

    func removeFromSeries(_ ids: Set<MetadataBookRow.ID>) {
        edit("Remove from the series".ui, ids) { input in
            input.confirmation = .notInSeries(fields: input.confirmation.fields)
        }
    }

    func numberSequentially(_ orderedIDs: [MetadataBookRow.ID], start: Int = 1, step: Int = 1, width: Int = 0) {
        var numbers: [String: (name: String, volume: String)] = [:]
        var number = start
        for id in orderedIDs {
            guard let name = row(id).map(Self.currentSeriesName), !name.isEmpty else { continue }
            let digits = String(abs(number))
            numbers[id] = (name, (number < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - digits.count)) + digits)
            number += step
        }
        edit("Number the volumes again".ui, numbers.keys) { input in
            guard let (name, volume) = numbers[input.id] else { return }
            input.confirmation = .series(name: name, volume: volume, fields: Self.fieldsForNewVolume(input.confirmation))
        }
    }

    func setVolumes(_ volume: String, for ids: Set<MetadataBookRow.ID>) {
        edit("Set the volume".ui, ids) { input in
            guard let name = self.row(input.id).map(Self.currentSeriesName), !name.isEmpty else { return }
            input.confirmation = .series(name: name, volume: volume, fields: Self.fieldsForNewVolume(input.confirmation))
        }
    }

    func clearVolumes(_ ids: Set<MetadataBookRow.ID>) {
        edit("Clear the volume".ui, ids) { input in
            guard let name = self.row(input.id).map(Self.currentSeriesName), !name.isEmpty else { return }
            input.confirmation = .series(name: name, volume: "", fields: Self.fieldsForNewVolume(input.confirmation))
        }
    }

    /// 巻数(並べ替え用)を確定する(nil なら確定を外し、巻の表記から読んだ数に戻す)。シリーズ名のある本だけ
    /// (2026-09-22、利用者の要望: 並べ替え用の巻数を直したい)。巻の表記とシリーズは確定しない ―― 並びの位置だけを直す。
    func setVolumeSort(_ value: Double?, for ids: Set<MetadataBookRow.ID>) {
        edit("Set the volume for sorting".ui, ids) { input in
            guard value == nil || self.row(input.id).map({ !Self.currentSeriesName($0).isEmpty }) == true else { return }
            var fields = input.confirmation.fields
            fields.volumeSort = value
            input.confirmation = input.confirmation.withFields(fields)
        }
    }

    /// 入れた文字を巻数(並べ替え用)の数として読む(全角の数字・小数点も)。数でなければ nil。
    nonisolated static func volumeSortNumber(_ text: String) -> Double? {
        let folded = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
        guard let number = Double(folded), number.isFinite else { return nil }
        return number
    }

    /// 巻数(並べ替え用)を欄に出す文字(一覧の列と同じ。整数なら小数点を付けない)。
    nonisolated static func volumeSortText(_ value: Double) -> String { QMBookMetadata.volumeSortText(value) }

    /// 巻の表記を変えるときの直した欄: 確定した巻数(並べ替え用)は外す(新しい表記と食い違った数を残さない。
    /// qooMeta の `BulkEdit` と同じ)。
    private static func fieldsForNewVolume(_ confirmation: Confirmation) -> ConfirmedFields {
        var fields = confirmation.fields
        fields.volumeSort = nil
        return fields
    }

    func revertSeries(_ ids: Set<MetadataBookRow.ID>) {
        edit("Revert the series to the proposal".ui, ids) { input in
            // 巻数(並べ替え用)もシリーズの中の位置なので、一緒に提案へ戻す。
            let fields = Self.fieldsForNewVolume(input.confirmation)
            input.confirmation = fields.isEmpty ? .none : .fields(fields)
        }
    }

    // MARK: - 段(値をいくつも持てる欄。qooMeta 0.3.0 の Workspace から移した。足したシリーズの操作は持たない)

    /// その本の欄の今の値。直した値は行の形から取る ―― 一覧の行はメタデータ生成の読み直しが届くまで古いので、続けて直した
    /// (Option+Return で次の段を足した)ときに、前の直しを上書きしないため。
    func currentValues(_ field: QMBookMetadata.Field, of id: MetadataBookRow.ID) -> [String] {
        states[id]?.edits.fields[field] ?? row(id)?.metadata.values(field) ?? []
    }

    /// 欄の 1 段を書き換える(`inserting` なら、その位置に段を足す)。空にした段は消える(下の段が繰り上がる)。
    /// 著者は「、」で区切って書くと、その場で何人かに分かれる(前からの入力の癖)。ほかの欄は区切らない
    /// ―― タイトルや情報には「、」がふつうに入る。
    ///
    /// - Parameter original: 書き換えを始めたときにその段にあった文字(セルの書き換えから)。渡されたら、確定の時点の並びで
    ///   その文字の段を探して書き換える ―― 同じ番号の段がもう同じ文字でなければ、いちばん近い同じ文字の段、見つからなければ
    ///   何もせず false(2026-10-04 の監査 MD-9 ―― 以前は番号だけで結んだので、書き換えている間にほかの窓・インスペクタ・
    ///   メタデータ生成の回で段が増減すると、確定が別の段を書き換えた)。空の文字(値の無い欄の空の 1 段)は値を足す。
    /// - Returns: 書いたか。
    @discardableResult
    func setLine(_ field: QMBookMetadata.Field, of id: MetadataBookRow.ID, at index: Int, to text: String,
                 inserting: Bool = false, replacing original: String? = nil) -> Bool {
        // 書き換えている間に本が付け替えられたら、新しい行へ書く(MD-2。currentID)。
        let id = currentID(id)
        let pieces = Self.linePieces(field, text)
        var list = currentValues(field, of: id)
        guard let at = Self.lineToReplace(in: list, at: index, original: inserting ? nil : original) else { return false }
        if inserting || at == list.count || original?.isEmpty == true {
            list.insert(contentsOf: pieces, at: min(at, list.count))
        } else {
            list.replaceSubrange(at...at, with: pieces)
        }
        set(field, to: list, for: [id])
        return true
    }

    /// 書き換える段の位置(`setLine` の `original` の説明)。`original` が nil なら番号のまま(端へ寄せる)、空なら末尾を越えない位置。
    nonisolated static func lineToReplace(in list: [String], at index: Int, original: String?) -> Int? {
        let at = min(max(index, 0), list.count)
        guard let original, !original.isEmpty else { return at }
        if at < list.count, list[at] == original { return at }
        return list.indices.filter { list[$0] == original }.min { abs($0 - at) < abs($1 - at) }
    }

    /// 1 段に書いた文字を値に分ける(空なら値なし)。
    nonisolated static func linePieces(_ field: QMBookMetadata.Field, _ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let pieces = field.isList ? trimmed.split(whereSeparator: { "、,，".contains($0) }).map(String.init) : [trimmed]
        return pieces.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// その段の数(今の値で。段が 1 つも無い欄も、見た目は空の 1 段)。
    private func lineCount(_ column: LineColumn, of id: MetadataBookRow.ID) -> Int {
        switch column {
        case .field(let field): max(1, currentValues(field, of: id).count)
        }
    }

    /// その段を、その本の中で上 / 下へ動かせるか。ロックした本と、セルを書き換えている最中(`isEditingCell`)は動かさない。
    func canMoveLine(_ line: LineSelection, up: Bool) -> Bool {
        guard !isEditingCell, let row = row(line.id), !row.isLocked else { return false }
        let count = lineCount(line.column, of: line.id)
        let target = line.index + (up ? -1 : 1)
        return line.index < count && (0..<count).contains(target)
    }

    /// 選んだ段を、その本の中で 1 つ上 / 下へ動かす(取り消せる 1 歩)。動いた先を選び直す。
    func moveLine(up: Bool) {
        guard let line = lineSelection, canMoveLine(line, up: up) else { return }
        let target = line.index + (up ? -1 : 1)
        switch line.column {
        case .field(let field):
            var list = currentValues(field, of: line.id)
            list.swapAt(line.index, target)
            set(field, to: list, for: [line.id])
        }
        lineSelection?.index = target
    }

    /// ファイル名から解析・抽出し直す: 直した欄を捨てて、qooMeta の提案に戻す(ルールセットの選び直しは残す)。
    /// **ロックした本は触らない**。取り消せる 1 歩。
    /// 鍵を外した元の登録の値(以前のアプリで登録した、ジャンルなどが空の値)を、新しい解析でやり直すための口
    /// (利用者の指示 2026-09-21)。
    func reparseFromFileNames(_ ids: Set<MetadataBookRow.ID>) {
        // 打ちかけの値を先に確定させる(MD-7。確定した直しも、この再生成で提案へ戻る ―― 確かめの後に押したのは利用者)。
        commitEditingCellIfNeeded()
        edit("Redo parsing and extraction".ui, ids) { input in
            input.confirmation = .none
        }
    }

    /// 直した欄を持つ、ロックしていない本。
    var unlockedEditedIDs: Set<String> {
        Set(books.lazy.filter(\.hasUnlockedEdits).map(\.id))
    }

    /// ツールバーの「メタデータを再生成」の相手: **選んだ本のうち**ロックしていない本(選んでいなければ無し。一覧の全部に
    /// かけたいときは「すべて選択」してから。利用者の理解に合わせた 2026-09-21)。
    var regenerationTargets: Set<String> {
        Set(selectedBooks.lazy.filter { !$0.isLocked }.map(\.id))
    }

    /// 一覧に出ている本がすべて選ばれているか(ツールバーの全選択 / 全選択解除)。
    var isEveryVisibleBookSelected: Bool {
        !visiblePositions.isEmpty && selection.count >= visiblePositions.count
            && visiblePositions.allSatisfy { selection.contains(books[$0].id) }
    }

    /// その本だけを選び、一覧の見える位置まで運ぶ(編集メニューの「メタデータの編集…」で本を選んでいたとき。
    /// 2026-09-23、利用者の指示)。
    ///
    /// 一覧に無い本(DB に登録の無い本)なら何もしない ―― 窓はふつうに開くだけ。**絞り込み・検索で隠れているだけなら、
    /// それらを外してから選ぶ**(選んだ本が一覧に出ないまま、選択だけが変わるのを避ける)。
    @discardableResult
    func reveal(_ id: String) -> Bool {
        guard positionByID[id] != nil else { return false }
        if !visiblePositions.contains(where: { books[$0].id == id }) {
            searchText = ""
            isBatching = true
            genreFilter = nil
            authorFilter = nil
            stateFilter = .all
            isBatching = false
            rebuildCounts()
            applyFilters()
        }
        selection = [id]
        revealSerial += 1
        revealRequest = RevealRequest(id: id, serial: revealSerial)
        return true
    }

    /// 一覧に出ている本をすべて選ぶ。すでに全部選ばれていれば、選択を外す。
    func toggleSelectAll() {
        selection = isEveryVisibleBookSelected ? [] : Set(visiblePositions.map { books[$0].id })
    }

    func previewSetSeries(_ name: String, for ids: Set<MetadataBookRow.ID>) async -> SeriesChangePreview {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return SeriesChangePreview() }
        let changes = ids.sorted().compactMap { id -> BookChange? in
            guard var input = generator.input(for: id), let state = states[id], !state.isLocked else { return nil }
            guard let row = row(id) else { return nil }
            input.confirmation = Self.seriesConfirmation(trimmed, for: row, edits: state.edits)
            return .upsert(input)
        }
        let delta = await generator.preview(changes)
        var preview = SeriesChangePreview()
        for proposal in delta?.changed ?? [] {
            let old = row(proposal.id)?.metadata.series ?? ""
            guard old != proposal.metadata.series else { continue }
            if ids.contains(proposal.id) { preview.selected += 1 } else { preview.others += 1 }
            if old.isEmpty { preview.gained += 1 } else if proposal.metadata.series.isEmpty { preview.lost += 1 }
        }
        return preview
    }

    struct SeriesChangePreview: Hashable {
        var selected = 0
        var others = 0
        var gained = 0
        var lost = 0
        var isEmpty: Bool { selected == 0 && others == 0 }
    }

    func row(_ id: String) -> MetadataBookRow? { positionByID[id].map { books[$0] } }

    /// 同じシリーズ名か(表記の違い ―― 空白・記号・全角半角・大文字小文字 ―― を除いて比べる)。空の名前はどれとも同じでない。
    nonisolated static func sameSeriesName(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            String(String.UnicodeScalarView(s.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars.filter {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
            }))
        }
        let (x, y) = (key(a), key(b))
        return !x.isEmpty && x == y
    }

    static func currentSeriesName(_ book: MetadataBookRow) -> String {
        if case .series(let name, _, _) = book.confirmation { return name }
        return book.metadata.series
    }

    static func confirmedVolume(_ book: MetadataBookRow) -> String? {
        if case .series(_, let volume?, _) = book.confirmation { return volume }
        guard !book.metadata.volume.isEmpty, !book.flags.contains(.inferredVolume) else { return nil }
        return book.metadata.volume
    }

    // MARK: - ルールセット

    /// その本の名前を読んだ型の並び。
    func formats(for id: String) -> FilenameFormats { formats[generator.input(for: id)?.preset] }

    /// その本を読んでいるルールセットの名前(割り当てが無ければ既定のもの)。
    ///
    /// 行が消したルールセットを指したままなら既定の名前(読むのも既定 ―― `FormatPresets` の subscript)。2026-10-04 の監査 MD-13(a) ――
    /// 以前は消した名前をそのまま返し、右クリックの「ファイル名の解析ルール」でどの項目にも印が付かなかった。
    func presetName(for id: String) -> String {
        guard let name = generator.input(for: id)?.preset, formats.presets[name] != nil else { return formats.defaultName }
        return name
    }

    /// その本のルールセットを利用者が選んだか(自動ではなく)。
    func hasPresetOverride(_ id: String) -> Bool { states[id]?.ruleSet != nil }

    /// 選んだ本に使うルールセット(ファイル名の解析ルール)を切り替える(一覧の右クリック)。nil なら自動に戻す。
    /// **変更した値は捨てない** ―― 切り替えで変わるのは、変更していない欄の提案だけ。変更した値ごと読み直すのは
    /// 「メタデータを再生成」(利用者の指示 2026-09-21: 切り替えと再解析を分ける)。ロックした本は変えない。
    func setRuleSet(_ ids: Set<MetadataBookRow.ID>, to name: String?) {
        let title = name.map { "Use the rule set “%@”".ui(formats.displayName(of: $0)) } ?? "Choose the rule set automatically".ui
        edit(title, ids, presetChange: { _ in name }) { _ in }
    }

    // MARK: - ロック・実体・削除

    /// ロックしてあるか。
    func isLocked(_ id: String) -> Bool { states[id]?.isLocked == true }

    /// ロックする / 外す。
    /// - 掛ける: いま見えている値のまま、すべての欄を確定した内容にする(規則を変えても変わらない)。
    /// - 外す: 見えていた値のうち、**ファイル名の読みと違う欄だけ**を直した欄として残す(外しただけで値が変わらないように。
    ///   読みと同じ欄まで直した欄にすると、何も変えていないのに全部の欄が青く出た ―― 2026-09-22、利用者の報告)。
    ///   変えたい欄は直すか、「メタデータを再生成」でファイル名の読みに戻す。
    /// 取り消しの歩みには入れない。その本の前の歩みも捨てる。
    ///
    /// **欄がすべて空の本には掛けない**(2026-09-22 の監査で指摘)。DB は空の値の行を作らない(`BookMetadataStore.applyUpsert`)
    /// ので、掛けると鍵の印だけが付いて何も残らず、開き直すと外れていた。
    func setLocked(_ ids: Set<String>, _ lock: Bool) {
        commitEditingCellIfNeeded()
        // 外すのは、まだ読みを待っている鍵にも効かせる(待つ間に行の形が上書きされて「もう外れている」に見えても)。
        if !lock { pendingLockIDs.subtract(ids) }
        let targets = ids.filter { id in
            guard states[id] != nil, isLocked(id) != lock else { return false }
            return !lock || row(id)?.values.isEmpty == false
        }
        guard !targets.isEmpty else { return }
        guard lock else { return unlock(targets) }
        // 鍵の印はその場で付け(以後は直させない)、確定する値は、先に書いた直しをメタデータ生成が読み終えてから行の値を読む
        // (2026-09-22。欄を書き換えている途中で鍵を押すと、書き換えの確定と鍵が同じ操作で届き、以前はまだ届いていない
        // 古い行の値でロックして、直した値が消えた)。DB へは値と一緒に書く(ロックした行は直した欄を持たない)。
        // まだ読みの届いていない直しが無ければ、見えている値でその場でロックする(待つと、その間にほかの本を直した影響
        // ―― 錨でシリーズが変わるなど ―― まで入ってしまう)。
        if committed == reflected {
            var values: [String: BookMetadataValues] = [:]
            for id in targets { if let row = row(id) { values[id] = row.values } }
            for id in targets { states[id] = BookMetadataRowState(isLocked: true, ruleSet: states[id]?.ruleSet) }
            forgetUndo(for: targets)
            refreshRegistration(targets)
            commit(values.keys, lockValues: values)
            return
        }
        for id in targets { states[id] = BookMetadataRowState(isLocked: true, ruleSet: states[id]?.ruleSet) }
        forgetUndo(for: targets)
        refreshRegistration(targets)
        // 待っている間に、メタデータ生成の回(行の形を DB から読み直す)や外の変更の知らせ(`applyExternalChanges`)が、まだ DB に
        // 鍵の無い行の形で `states` を上書きする。以前は読みが届いた後に `isLocked(id)` で確かめ直していたので、書き換え中のセルを
        // 確定させた直後に鍵を押すと(2026-10-04 の監査 MD-7 の直しで、確定が鍵の直前に入るようになった)、上書きで鍵が外れ、
        // 押した鍵が黙って掛からなかった(実機で確認)。待っている鍵は別に覚え、利用者が外した(`unlock`)ものだけを除く。
        pendingLockIDs.formUnion(targets)
        let previous = tail
        working += 1
        tail = Task { [generator] in
            await previous?.value
            await generator.update()
            // 待つ間に付け替えで行が移っていたら、移った先の行へ掛ける(`currentID`。2026-10-04 のレビューの R4-2 ―― 待っている鍵も
            // `carryRelocations` が移す)。以前は古い bookID の行が無くなって、押した鍵が黙って掛からなかった。
            let lockTargets = Set(targets.map(self.currentID))
            let wanted = lockTargets.filter { self.pendingLockIDs.contains($0) && self.states[$0] != nil }
            self.pendingLockIDs.subtract(lockTargets)
            var values: [String: BookMetadataValues] = [:]
            for id in wanted {
                self.states[id] = BookMetadataRowState(isLocked: true, ruleSet: self.states[id]?.ruleSet)
                if let row = self.row(id) { values[id] = row.values }
            }
            self.working -= 1
            self.refreshRegistration(values.keys)
            self.commit(values.keys, lockValues: values)
        }
    }

    /// 鍵を押して、直しの読みが届くのを待っている本(`setLocked` の待つ道)。待っている間に `states` が DB の形で上書きされても
    /// 鍵を掛け直すために覚える。利用者が外したら(`unlock`)除く。
    @ObservationIgnored private var pendingLockIDs: Set<String> = []

    /// 鍵を外す。**その場で外し**、見えていた値をいったんすべて直した欄にする(外しただけで値が変わらないように。すぐに
    /// 直せるように)。続けて、直した欄を「見えていた値」と「確定を外して読んだ提案」(メタデータ生成の `preview`。ほかの本を
    /// 錨にした読みも含む)の違いだけに絞る ―― 同じ欄は提案のまま(青く出ない。2026-09-22、利用者の報告: 何も変えていないのに
    /// 全部の欄が青く出た)。絞る前に利用者がその本を直していたら(直した欄が外したときのものと違えば)、絞らない。
    private func unlock(_ targets: Set<String>) {
        pendingLockIDs.subtract(targets)
        var full: [String: Confirmation] = [:]
        for id in targets {
            guard let row = row(id) else { continue }
            let confirmation = row.values.confirmation
            states[id] = BookMetadataRowState(isLocked: false, edits: confirmation, ruleSet: states[id]?.ruleSet)
            full[id] = confirmation
        }
        forgetUndo(for: targets)
        refreshRegistration(targets)
        commit(full.keys)

        let previous = tail
        working += 1
        tail = Task { [generator] in
            await previous?.value
            await generator.settle()
            // 待つ間に付け替えで行が移っていたら、移った先の行を絞る(`currentID`。R4-2)。
            let shownFull = Dictionary(full.map { (self.currentID($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
            let changes = shownFull.keys.sorted().compactMap { id -> BookChange? in
                guard var input = generator.input(for: id), self.states[id]?.edits == shownFull[id] else { return nil }
                input.confirmation = .none
                return .upsert(input)
            }
            let delta = changes.isEmpty ? nil : await generator.preview(changes)
            // 提案が変わらなかった本は delta に入らない(見えている値がそのまま読みと同じ)。
            let proposed = Dictionary((delta?.changed ?? []).map { ($0.id, BookMetadataValues($0.metadata)) },
                                      uniquingKeysWith: { a, _ in a })
            var narrowed: [String] = []
            for case .upsert(let input) in changes {
                let id = input.id
                guard delta != nil, let state = self.states[id], !state.isLocked, state.edits == shownFull[id],
                      let row = self.row(id) else { continue }
                let shown = row.values.trimmed
                let edits = MetadataParsing.edits(from: proposed[id]?.trimmed ?? shown, to: shown)
                guard edits != shownFull[id] else { continue }
                self.states[id]?.edits = edits
                narrowed.append(id)
            }
            self.working -= 1
            guard !narrowed.isEmpty else { return }
            self.refreshRegistration(narrowed)
            self.commit(narrowed)
        }
    }

    /// 実体が見つからなかった本を知らせる(窓の持ち主が画面の外で確かめた結果)。
    /// - Parameter checked: 確かめた本(nil なら全冊 ―― `ids` 以外は見つかった)。一部だけを確かめ直したとき(窓を開いた後のファイルの
    ///   変化。2026-10-04 の監査 MD-3)は、確かめなかった本の灰色を残す。
    func setMissing(_ ids: Set<String>, among checked: Set<String>? = nil) {
        let next = checked.map { missing.subtracting($0).union(ids) } ?? ids
        let changed = next.symmetricDifference(missing)
        guard !changed.isEmpty else { return }
        missing = next
        refreshRegistration(changed)
    }

    /// 本のメタデータを削除して一覧から外す(右クリックの「メタデータを削除…」。利用者の指示 2026-09-22: 削除したら
    /// 一覧から消え、DB からも消える)。**覚えてはおかない** ―― 本を開き直す・窓を開き直すなどで解析されれば、また登録される
    /// (除外フォルダへ入れる前にそのフォルダの本のメタデータを消す、などが想定の使い方。利用者の指示 2026-09-22)。
    /// **DB へは先に直接書く** ―― 計算の列(`tail`)の後で書くと、そのときには一覧から外れた行を引けず、何も消えない。
    func deleteBooks(_ ids: Set<String>) {
        let targets = ids.filter { positionByID[$0] != nil }
        guard !targets.isEmpty else { return }
        isWritingBack = true
        // 付け替え済みでまだ組み直していない本は、新しい bookID の行を消す(`writeID`。R4-2)。
        // 消すだけ(`values` が nil)なので記録の判定は見られない。消すことは止めない(要求 Q38 ―― 消す口は引数を持たない)。
        store.upsertAll(targets.sorted().map {
            BookMetadataStore.BatchEntry(bookID: writeID($0), values: nil, recording: .kept)
        })
        isWritingBack = false
        removeBooks(targets)
        refreshFromGenerator()
    }

    /// 一覧から本を外す(保存データを削除した本)。取り消しの歩みからも除く。
    func removeBooks(_ ids: Set<String>) {
        let targets = ids.filter { positionByID[$0] != nil }
        guard !targets.isEmpty else { return }
        for id in targets {
            states[id] = nil
            missing.remove(id)
        }
        order.removeAll { targets.contains($0) }
        selection.subtract(targets)
        forgetUndo(for: targets)
        replaceBooks(books.filter { !targets.contains($0.id) })
    }


    // MARK: - 絞り込みと一覧

    static func keys(_ values: [String]) -> Set<MetadataValueKey> {
        values.isEmpty ? [.empty] : Set(values.map(MetadataValueKey.value))
    }

    static func matches(_ values: [String], _ key: MetadataValueKey) -> Bool {
        switch key {
        case .empty: values.isEmpty
        case .value(let value): values.contains(value)
        }
    }

    static func counts(_ books: [MetadataBookRow], _ values: (MetadataBookRow) -> [String]) -> [(key: MetadataValueKey, count: Int)] {
        var counts: [MetadataValueKey: Int] = [:]
        for book in books {
            let values = values(book)
            if values.count <= 1 { counts[values.first.map(MetadataValueKey.value) ?? .empty, default: 0] += 1 }
            else { for key in keys(values) { counts[key, default: 0] += 1 } }
        }
        return counts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func setGenreFilter(_ key: MetadataValueKey?) {
        isBatching = true
        genreFilter = key
        rebuildCounts()
        if let a = authorFilter, !authorValues.contains(where: { $0.key == a }) { authorFilter = nil }
        isBatching = false
        applyFilters()
    }

    var visibleCount: Int { visiblePositions.count }

    /// 型に合わなかった本の数(絞り込みの帯に出す)。
    var unmatchedCount: Int { books.lazy.filter { !$0.matchedFormat }.count }

    private func matchesGenre(_ book: MetadataBookRow) -> Bool {
        switch genreFilter {
        case nil: true
        case .empty?: book.metadata.genre.isEmpty
        case .value(let genre)?: book.metadata.genre == genre
        }
    }

    private func rebuildCounts() {
        // 同じなら入れ直さない(入れ直すと、値の数だけ項目を持つ絞り込みのメニューが描き直される。2026-10-05 の効率の監査 C15)。
        let genres = Self.counts(books) { $0.metadata.values(.genre) }
        if !Self.sameCounts(genres, genreValues) { genreValues = genres }
        let authors = Self.counts(genreFilter == nil ? books : books.filter(matchesGenre)) { $0.metadata.authors }
        if !Self.sameCounts(authors, authorValues) { authorValues = authors }
    }

    private static func sameCounts(
        _ lhs: [(key: MetadataValueKey, count: Int)], _ rhs: [(key: MetadataValueKey, count: Int)]
    ) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.key == $1.key && $0.count == $1.count }
    }

    /// 2 つの並びが同じ本の集まりか。並びまで同じ(ほとんどの更新)なら Set を作らずに答える(2026-10-05 の効率の監査 C15。以前は
    /// 更新のたびに 5 万件の Set を 2 つ作っていた)。
    private static func sameMembers(_ lhs: [String], _ rhs: [String]) -> Bool {
        lhs == rhs || Set(lhs) == Set(rhs)
    }

    private func filtersChanged(countsToo: Bool = false) {
        guard !isBatching else { return }
        if countsToo { rebuildCounts() }
        applyFilters()
    }

    private func searchChanged() {
        pendingSearch?.cancel()
        guard !searchText.isEmpty else { return applyFilters() }
        pendingSearch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.applyFilters()
        }
    }

    private func precedes(_ a: Int, _ b: Int) -> Bool {
        Self.precedes(a, b, in: books, by: sortOrder)
    }

    /// 並べ替えの比べ方の本体(画面の外で最初の行を組む `buildRows` と共有する)。
    nonisolated private static func precedes(_ a: Int, _ b: Int, in books: [MetadataBookRow],
                                             by sortOrder: [KeyPathComparator<MetadataBookRow>]) -> Bool {
        // ファイル名フォーマットと合致しなかった本は、並べ替えに関わらず上にまとめる(利用者の指示 2026-09-21)。
        if books[a].matchedFormat != books[b].matchedFormat { return !books[a].matchedFormat }
        for comparator in sortOrder {
            switch comparator.compare(books[a], books[b]) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: continue
            }
        }
        return a < b
    }

    /// 行全体の並べ替えた位置。
    ///
    /// 行と並べ方は手元の写しを使って比べる(表示の切り替えの監査の 17、2026-09-27)。以前は比べるたびに `books` と `sortOrder`
    /// (どちらも @Observable の見張られたプロパティ)を読んでいて、数千冊の並べ替えでは読むたびの見張りの記録が数万回走った。
    /// 比べ方(precedes)は同じなので、並びは変わらない。
    nonisolated private static func sortedPositions(of books: [MetadataBookRow],
                                                    by sortOrder: [KeyPathComparator<MetadataBookRow>]) -> [Int] {
        books.indices.sorted { precedes($0, $1, in: books, by: sortOrder) }
    }

    private func sortAll() {
        sortedPositions = Self.sortedPositions(of: books, by: sortOrder)
    }

    private func resort(_ changed: [Int]) {
        guard !changed.isEmpty else { return }
        guard sortedPositions.count == books.count, changed.count * 8 < books.count else { return sortAll() }
        let moving = Set(changed)
        sortedPositions.removeAll(where: moving.contains)
        for position in changed.sorted() {
            var low = 0, high = sortedPositions.count
            while low < high {
                let middle = (low + high) / 2
                if precedes(sortedPositions[middle], position) { low = middle + 1 } else { high = middle }
            }
            sortedPositions.insert(position, at: low)
        }
    }

    private func applyFilters() {
        pendingSearch?.cancel()
        let query = LibrarySearchQuery(searchText)
        let plain = genreFilter == nil && authorFilter == nil && stateFilter == .all && query == nil
        visiblePositions = plain ? sortedPositions : sortedPositions.filter { position in
            let book = books[position]
            guard matchesGenre(book) else { return false }
            if let a = authorFilter, !Self.matches(book.metadata.authors, a) { return false }
            guard stateFilter.contains(book) else { return false }
            return query.map(book.matches) ?? true
        }
        // 選択を見えている行へ絞る(Finder と同じ。2026-10-04、監査 MD-4)。以前は選択を残したまま `selectedBooks` だけを見えている
        // 行にしていたので、帯は隠れた本も数えて「10 冊選択」と出し、ツールバーのロック・再生成は見えている 3 冊にだけ効き、
        // 絞り込みを外すと残りの 7 冊が選ばれたまま未ロックで出てきた。`reveal` が「隠れた本を選ばない」ために絞り込みを外すのと
        // 同じ考え方(docs/14「選択の決まり」)。選択の didSet が `selectionChanged` を呼ぶ。
        let visibleIDs = Set(visiblePositions.lazy.map { self.books[$0].id })
        if selection.isSubset(of: visibleIDs) {
            selectionChanged()
        } else {
            selection.formIntersection(visibleIDs)
        }
    }

    private func selectionChanged() {
        if let line = lineSelection, !selection.contains(line.id) { lineSelection = nil }
        let picked = selection.isEmpty ? [] : visiblePositions.lazy.map { self.books[$0] }.filter { self.selection.contains($0.id) }
        if picked.map(\.id) != selectedBooks.map(\.id) { selectionToken += 1 }
        if picked != selectedBooks { selectedBooks = picked }
    }
    // MARK: - 取り消し

    /// 取り消せる操作。**持つのは、その操作で変わった本の、前の行の形(直した欄とルールセット)だけ**
    /// (qooMeta の Workspace.Step のコメント)。取り消せるのはロックしていない本の直しだけ ―― ロックと削除は歩みに入れず、
    /// その本の歩みは捨てる(`forgetUndo`)。
    private struct Step {
        let name: String
        let states: [String: BookMetadataRowState]

        /// 本が付け替えられた後の歩み(MD-2)。
        func rekeyed(_ current: (String) -> String) -> Step {
            Step(name: name, states: Dictionary(states.map { (current($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }))
        }

        /// その本を除いた歩み(残りが無ければ nil)。
        func removing(_ ids: Set<String>) -> Step? {
            let kept = states.filter { !ids.contains($0.key) }
            guard !kept.isEmpty else { return nil }
            return Step(name: name, states: kept)
        }
    }

    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    private static let undoLimit = 50

    var undoName: String? { undoSteps.last?.name }
    var redoName: String? { redoSteps.last?.name }
    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }

    /// その本の歩みを捨てる(ロック・削除・一覧から外したとき)。
    private func forgetUndo(for ids: Set<String>) {
        undoSteps = undoSteps.compactMap { $0.removing(ids) }
        redoSteps = redoSteps.compactMap { $0.removing(ids) }
    }

    /// 直す操作の相手(本と、その直した欄)。
    struct Draft {
        let id: String
        var confirmation: Confirmation
    }

    /// 本ごとの直した欄を書き換える操作を、取り消せる 1 歩として行う。**ロックした本は変えない**。書き換えたらその場で DB へ書く。
    /// `presetChange` は、その本のルールセットの選び直し(nil を返せば選択を外す)。
    private func edit(_ name: String, _ ids: some Sequence<String>,
                      presetChange: ((String) -> String?)? = nil, _ change: (inout Draft) -> Void) {
        var previous: [String: BookMetadataRowState] = [:]
        var changed: [String] = []
        for id in ids.map(currentID) {
            guard positionByID[id] != nil else { continue }
            let before = states[id] ?? BookMetadataRowState(isLocked: false)
            guard !before.isLocked else { continue }
            var draft = Draft(id: id, confirmation: before.edits)
            change(&draft)
            var after = before
            after.edits = draft.confirmation
            after.ruleSet = presetChange.map { $0(id) } ?? before.ruleSet
            guard after != before else { continue }
            previous[id] = before
            states[id] = after
            changed.append(id)
        }
        guard !changed.isEmpty else { return }
        pushUndo(Step(name: name, states: previous))
        refreshRegistration(changed)
        commit(changed)
    }

    private func pushUndo(_ step: Step) {
        undoSteps.append(step)
        if undoSteps.count > Self.undoLimit { undoSteps.removeFirst() }
        redoSteps.removeAll()
    }

    func undo() {
        guard let step = undoSteps.popLast() else { return }
        redoSteps.append(restore(step))
    }

    func redo() {
        guard let step = redoSteps.popLast() else { return }
        undoSteps.append(restore(step))
    }

    /// その操作の前へ戻し、逆向きの 1 歩(戻す前の形)を返す。
    private func restore(_ step: Step) -> Step {
        var current: [String: BookMetadataRowState] = [:]
        for (id, state) in step.states where !isLocked(id) && positionByID[id] != nil {
            current[id] = states[id] ?? BookMetadataRowState(isLocked: false)
            states[id] = state
        }
        let ids = order.filter { current[$0] != nil }
        refreshRegistration(ids)
        commit(ids)
        return Step(name: step.name, states: current)
    }
}

nonisolated extension Confirmation {
    /// 欄の値だけを入れ替える(シリーズと巻の確定はそのまま)。
    func withFields(_ fields: ConfirmedFields) -> Confirmation {
        switch self {
        case .none, .fields: fields.isEmpty ? .none : .fields(fields)
        case .series(let name, let volume, _): .series(name: name, volume: volume, fields: fields)
        case .notInSeries: .notInSeries(fields: fields)
        }
    }

    /// すべての欄とシリーズ・巻が確定しているか(登録済みの本を開いたときの形)。
    var isFullyConfirmed: Bool {
        let editable: [QooMetaKit.BookMetadata.Field] = [.title, .authors, .genre, .event, .source, .info]
        switch self {
        case .none, .fields: return false
        case .series(_, let volume, let fields):
            return volume != nil && editable.allSatisfy { fields[$0] != nil }
        case .notInSeries(let fields):
            return editable.allSatisfy { fields[$0] != nil }
        }
    }
}

// MARK: - インスペクタのメタデータの欄の鍵を外す(HomeInspectorMetadataSection。2026-09-30 までは 1 冊ぶんのシート BookMetadataSheet。
// あちらは QooMetaKit を読み込まない ―― `BookMetadata` の名前がぶつかる)

extension MetadataWorkspace {
    /// 鍵を外した直後の形: 全部の欄を直した欄にして、値を変えない(`narrowEditsAfterUnlock` が後で絞る)。
    static func unlockedStateKeepingValues(_ values: BookMetadataValues, ruleSet: String?) -> BookMetadataRowState {
        BookMetadataRowState(isLocked: false, edits: values.confirmation, ruleSet: ruleSet)
    }

    /// 鍵を外した本の直した欄を、メタデータ生成の読み(ほかの本と見比べた読み)と違う欄だけに絞る(この窓の `unlock` と同じ。
    /// 2026-09-23 の 3 回目の監査の低 ―― 以前のシートはこの本だけを読んだ値と比べ、見比べで決まる欄の値が鍵を外しただけで
    /// 変わった)。書いた後で行の形が変わっていたら(ほかの画面の操作)何もしない。
    static func narrowEditsAfterUnlock(
        bookID: String, values: BookMetadataValues, written: BookMetadataRowState, store: BookMetadataStore
    ) {
        guard let generator = MetadataGenerator.appWide else { return }
        Task { @MainActor in
            await generator.settle()
            guard store.metadata(forBookID: bookID)?.rowState == written.normalized,
                  var input = generator.input(for: bookID) else { return }
            input.confirmation = .none
            guard let delta = await generator.preview([.upsert(input)]) else { return }
            let shown = values.trimmed
            let proposed = delta.changed.first { $0.id == bookID }.map { BookMetadataValues($0.metadata).trimmed } ?? shown
            let edits = MetadataParsing.edits(from: proposed, to: shown)
            guard edits != written.edits, let row = store.metadata(forBookID: bookID), row.rowState == written.normalized
            else { return }
            var narrowed = written
            narrowed.edits = edits
            store.upsertAll([BookMetadataStore.BatchEntry(
                bookID: bookID, values: row.values, state: narrowed,
                recording: Recording.of(bookID: bookID, leavesNoRecord: false)
            )])
        }
    }
}
