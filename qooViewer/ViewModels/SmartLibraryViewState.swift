import Combine
import Foundation

/// スマートライブラリの画面の状態(ウインドウごと。画面が持つ)。2026-09-21。
///
/// 選んだスマートシェルフ・左ペインのブラウザと絞り込み・検索・並べ替えを持ち、それらと本の一覧から
/// **並べる本を作り置きする**(`visibleBooks`)。描き直しのたびに数千冊を絞り込み直さないため(メタデータの編集ウインドウの
/// 一覧と同じ考え方)。作り直すのは中身が変わったときだけで、同じランループの中の変更は 1 回にまとめる。
///
/// 絞り込みの重なり方: **スマートシェルフ → 絞り込み → ブラウザ → 検索**。すべて AND。ブラウザは欄ごとに複数の値を選べ、
/// 同じ欄の中は「いずれか」(`SmartFacetSelection`)。ブラウザの欄の候補と冊数は、**ほかの欄**の選択で絞った本から数える
/// (自分の欄で 2 つ目を選ぼうとしたら候補が消えていた、とならないように)。
///
/// 保存するもの(次に開いたときも同じ所から): 選んだスマートシェルフ・ブラウザのボタンの並び・並べ替え・表紙の大きさ・
/// 左ペインの幅。絞り込み・ブラウザで選んだ値・検索は保存しない(StackNest のフィルタと同じく、いまの作業のための一時的なもの)。
/// ピン留めはアプリで共有(`SmartLibraryStore.pins`)。
@MainActor
final class SmartLibraryViewState: ObservableObject {
    private enum Keys {
        static let selectedShelf = "qooViewer.smartLibrary.selectedShelf"
        /// ブラウザのボタンの並び(2026-09-22 から数が変えられる。以前の 3 列固定の鍵とは別)。
        static let facetFields = "qooViewer.smartLibrary.browserFields"
        static let sortKey = "qooViewer.smartLibrary.sortKey"
        static let sortAscending = "qooViewer.smartLibrary.sortAscending"
        static let coverSize = "qooViewer.smartLibrary.coverSize"
        static let sidebarWidth = "qooViewer.smartLibrary.sidebarWidth"
        static let grouping = "qooViewer.smartLibrary.grouping"
        static let viewMode = "qooViewer.smartLibrary.viewMode"
        /// 束ねる設定が「シリーズでまとめる」の ON/OFF だった頃の鍵(読むだけ。`grouping` が無いときの初期値に使う)。
        static let legacyGroupsBySeries = "qooViewer.smartLibrary.groupsBySeries"
    }

    /// グリッドとリストのスクロール位置の控え(本を開いて戻ってきても同じ所から。HomeScrollMemory、2026-09-27)。
    let scrollMemory = HomeScrollMemory()

    /// いまの場面(棚と開いている束)の、グリッド / リストの位置の鍵。
    func scrollKey(for mode: SmartLibraryViewMode) -> String {
        Self.scrollKey(mode: mode, shelf: selectedShelfID, group: openedGroup)
    }

    private static func scrollKey(mode: SmartLibraryViewMode, shelf: UUID?, group: String?) -> String {
        "\(mode.rawValue)|\(shelf?.uuidString ?? "all")|\(group ?? "")"
    }

    static let coverSizeRange: ClosedRange<CGFloat> = 80...300
    static let defaultCoverSize: CGFloat = 130
    static let sidebarWidthRange: ClosedRange<CGFloat> = 200...460
    static let defaultSidebarWidth: CGFloat = 270
    /// ブラウザのボタンの最初の並び(利用者の指示 2026-09-22: ジャンル・著者・シリーズ)。
    static let defaultFacetFields: [SmartFacetField] = [.genre, .authors, .series]

    /// 選んだスマートシェルフ(nil は「すべての本」)。
    @Published var selectedShelfID: UUID? {
        didSet {
            guard selectedShelfID != oldValue else { return }
            defaults.set(selectedShelfID?.uuidString, forKey: Keys.selectedShelf)
            // 棚が変わったら、ブラウザで選んだ値は外す(前の棚に無い値で空になるため)。開いていたシリーズからも出る。
            facetSelection = SmartFacetSelection()
            // 前の棚で開いていた束の控えも捨てる(下の `openedGroup = nil` の didSet は、もう新しい棚の鍵で捨てるため)。
            if let group = openedGroup {
                for mode in SmartLibraryViewMode.allCases {
                    scrollMemory.forget(Self.scrollKey(mode: mode, shelf: oldValue, group: group))
                }
            }
            // 棚を替えて束から出るのは「束から出る」ではない: 出てきた束を選ばず、束へ入る前の位置も戻さない(新しい棚は先頭から ――
            // `narrowingChanged`)。以前は `openedGroup` の didSet が新しい棚の鍵で控えを取り出し、新しい棚を前に見ていた位置で開いて
            // いた(2026-11-29 のレビュー)。
            isLeavingGroupForShelfChange = true
            openedGroup = nil
            isLeavingGroupForShelfChange = false
            narrowingChanged()
        }
    }
    @Published var quickFilter = SmartQuickFilter() { didSet { if quickFilter != oldValue { narrowingChanged() } } }
    /// ブラウザのボタンの並び(同じ欄は 1 度だけ)。
    @Published var facetFields: [SmartFacetField] {
        didSet {
            guard facetFields != oldValue else { return }
            defaults.set(facetFields.map(\.rawValue), forKey: Keys.facetFields)
            // 並びから消えた欄の選択は外す(見えない所で絞り込みが残らないように)。
            for field in SmartFacetField.arrangeable where !facetFields.contains(field) { facetSelection[field] = [] }
            narrowingChanged()
        }
    }
    @Published var facetSelection = SmartFacetSelection() {
        didSet { if facetSelection != oldValue { narrowingChanged() } }
    }
    @Published var searchText = "" { didSet { if searchText != oldValue { narrowingChanged() } } }
    @Published var sortKey: SmartSortKey {
        didSet {
            guard sortKey != oldValue else { return }
            defaults.set(sortKey.rawValue, forKey: Keys.sortKey)
            narrowingChanged()
        }
    }
    @Published var sortAscending: Bool {
        didSet {
            guard sortAscending != oldValue else { return }
            defaults.set(sortAscending, forKey: Keys.sortAscending)
            narrowingChanged()
        }
    }
    /// 同じシリーズ / 同じ著者の本を 1 つの束にまとめて並べるか(2026-09-22、利用者の指示。`SmartGrouping`)。保存する。
    @Published var grouping: SmartGrouping {
        didSet {
            guard grouping != oldValue else { return }
            defaults.set(grouping.rawValue, forKey: Keys.grouping)
            // 束ね方を変えたら、開いていた束からは出る(その束はもう無い。出た束を選び直すこともしない)。
            openedGroup = nil
            pendingSelectionID = nil
            pendingRevealRestoreY = nil
            narrowingChanged()
        }
    }
    /// 開いている束の名前(シリーズ名 / 著者名。nil なら束の一覧)。束を押すと入り、見出しの戻るで出る。保存しない。
    @Published var openedGroup: String? {
        didSet {
            guard openedGroup != oldValue else { return }
            // 出た束の位置の控えは捨てる(入り直したら先頭から ―― 今までどおり。HomeScrollMemory)。
            if let oldValue {
                for mode in SmartLibraryViewMode.allCases {
                    scrollMemory.forget(Self.scrollKey(mode: mode, shelf: selectedShelfID, group: oldValue))
                }
            }
            // 束から出たら、出てきた束を選んでおく(Finder で上のフォルダへ戻ったときと同じ。矢印キーの続きがそこから)。
            if let oldValue, openedGroup == nil, !isLeavingGroupForShelfChange {
                pendingSelectionID = SmartGridItem.groupID(grouping, name: oldValue)
                // 束へ入る前のグリッドの位置(束の一覧の鍵に、スクロールのたびに控えてある ―― 束の中はその束の鍵に控えるので残っている)。
                // リスト表示は束をその場で開くだけなので、グリッドのときだけ。
                pendingRevealRestoreY = viewMode == .grid
                    ? scrollMemory.take(for: Self.scrollKey(mode: .grid, shelf: selectedShelfID, group: nil))?.y : nil
                setNeedsRecompute()
            } else {
                // 束へ入ったら先頭から(出たときは、出てきた束が見える位置へ ―― `revealRequest`)。
                narrowingChanged()
            }
        }
    }
    /// リスト表示でその場に開いている束(`SmartGridItem.groupID`)。保存しないが、状態はウインドウが持つので、本を開いて
    /// 戻ってきたときも開いたまま(2026-09-24。リストの表は戻るたびに作り直される)。表が書き換えるだけで、画面は描き直さない。
    /// 閉じた束の中の本は見えなくなるので、選択から外す(`pruneSelection`。2026-10-04、監査 SL-2)。
    var expandedListGroupIDs: Set<String> = [] {
        didSet { if expandedListGroupIDs != oldValue { pruneSelection() } }
    }
    /// 表紙のグリッドかリストか(2026-09-22、利用者の指示)。保存する。選択・絞り込み・束はどちらでも同じものを使う。
    /// グリッドへ移ると束の中の本の行は見えなくなるので、その選択は束の選択へ置き換える(`pruneSelection`。監査 SL-2)。
    @Published var viewMode: SmartLibraryViewMode {
        didSet {
            guard viewMode != oldValue else { return }
            defaults.set(viewMode.rawValue, forKey: Keys.viewMode)
            pruneSelection()
        }
    }
    /// 環境設定「スマートライブラリ」→「先頭の著者だけを使う」(2026-09-23、利用者の要望。
    /// `AppPreferences.smartLibraryUsesFirstAuthorOnly` ―― 画面が渡す)。
    ///
    /// ON の間は、著者が複数ある本を**先頭の著者だけの本として受け取る**(`update(books:shelves:)` で写しを作る)。
    /// 著者を見る所 ―― ブラウザの「著者」のボタン(値と冊数・ピン留め)、スマートコレクションの条件と冊数、検索、
    /// 著者での並べ替え、リストの著者の列 ―― が、どれも同じ本を見るようにするため。所ごとに判定を足すと、
    /// ボタンでは消えた共著者が検索では当たる、といった食い違いが残る。**著者でまとめる**のは、もとから筆頭の著者で束ねる
    /// (`SmartGrouping.key`)ので変わらない。写しはこの画面の中だけのもので、DB のメタデータには触れない
    /// (スマートライブラリは読むだけ。SmartLibraryCatalog の型コメント)。
    ///
    /// 切り替えたら、ブラウザの「著者」で選んでいた値は外す(OFF → ON で共著者を選んでいたら、その値はボタンから消え、
    /// 見えない所で「0 冊」に絞り込んだままになる)。
    @Published var usesFirstAuthorOnly = false {
        didSet {
            guard usesFirstAuthorOnly != oldValue else { return }
            books = Self.applyingAuthorSetting(sourceBooks, firstAuthorOnly: usesFirstAuthorOnly)
            facetSelection[.authors] = []
            narrowingChanged()
        }
    }
    @Published var coverSize: CGFloat { didSet { defaults.set(Double(coverSize), forKey: Keys.coverSize) } }
    @Published var sidebarWidth: CGFloat { didSet { defaults.set(Double(sidebarWidth), forKey: Keys.sidebarWidth) } }

    // MARK: 作り置き

    /// 棚の条件に合う本(絞り込み・ブラウザ・検索の前)。
    @Published private(set) var shelfBookCount = 0
    /// 並べる本(すべての絞り込みと並べ替えの後)。
    @Published private(set) var visibleBooks: [SmartBook] = []
    /// グリッドの枠(束ねていなければ 1 冊ずつ、束ねていれば束と 1 冊、シリーズを開いていればその中の本)。
    @Published private(set) var gridItems: [SmartGridItem] = [] {
        didSet { gridItemIDs = gridItems.map(\.id) }
    }
    /// ブラウザの欄ごとの、値と冊数(ほかの欄の選択で絞った本から数える)。
    @Published private(set) var facetValues: [SmartFacetField: [(value: SmartFacetValue, count: Int)]] = [:]
    /// スマートシェルフごとの冊数(左ペインに出す)。nil のキーは「すべての本」。
    @Published private(set) var shelfCounts: [UUID?: Int] = [:]

    // MARK: 選択(2026-09-22。`SmartGridSelection`。保存しない)

    /// グリッドで選んでいる枠。並びが変わるたびに、並びから消えたものを外す(`recompute`)。
    @Published private(set) var selection = SmartGridSelection()
    /// 「この枠を見える位置へ」の頼み(画面が受けてスクロールする)。キー操作の移動は画面がその場でスクロールするので、
    /// これは画面の外から選び直したとき(束から出た)だけ。同じ枠へ 2 度頼めるよう通し番号を持つ。
    @Published private(set) var revealRequest: RevealRequest?
    struct RevealRequest: Equatable {
        let id: String
        let serial: Int
        /// 束から出たときの、束へ入る前のグリッドの位置(`HomeScrollMemory` の控え)。画面はまずこの位置へ戻し、そこで出てきた束が
        /// 見えていなければ中央へ寄せる(2026-11-29、利用者の要望 ―― 以前は束の中の位置のまま最小限に動かし、出てきた束が
        /// グリッドの一番下に来ていた。実機で測った)。nil なら今の位置から(見えていなければ中央へ)。
        var restoringY: CGFloat?
    }
    /// 次に並べ直したときに選ぶ枠(束から出たときの、その束)。
    private var pendingSelectionID: String?
    /// 束から出たときに戻すグリッドの位置(`RevealRequest.restoringY`)。
    private var pendingRevealRestoreY: CGFloat?
    /// 棚を替えたために束から出ている最中(`selectedShelfID` の didSet)。そのときは束から出た扱いをしない。
    private var isLeavingGroupForShelfChange = false
    #if DEBUG
    /// 実機の検証(Debug の制御口)が読む、グリッドの寸法の控え(グリッドが入れる)。
    weak var debugGridScrollTracker: PanelListScrollTracker?
    #endif
    /// 「一覧を先頭へ戻して」の合図(通し番号。画面が受けてスクロールする)。**絞り込み・検索・並べ替え・棚・束ね方を
    /// 利用者が変えたときだけ**進め、裏で集め直した結果が届いただけのとき(`update(books:shelves:)`)は進めない
    /// (StackNest と同じ区別。深く流した所で検索すると結果の途中から見える・空に見える、を防ぎ、読み込み直しで
    /// 位置が飛ぶのは防ぐ)。
    @Published private(set) var scrollResetSerial = 0
    private var pendingScrollReset = false
    /// type-select の溜めた文字と、最後に打った時刻(ファイルブラウザのアイコン表示と同じ規則。`typeSelect`)。
    private var typeSelectBuffer = ""
    private var typeSelectLastInput: Date?
    private var revealSerial = 0

    private let defaults: UserDefaults
    /// 本を集める役(SmartLibraryCatalog)に付けた「出ている」印を外す口。ペインが出たときに置く(SmartLibraryPane)。
    var catalogActivationRelease: (() -> Void)?

    /// 本を集める役に付けた印を外す(ウインドウを閉じたとき。ContentView の willClose ―― onDisappear が来ないことがある)。
    /// 付けていなければ何もしない。
    func releaseCatalogActivation() {
        catalogActivationRelease?()
    }

    /// 画面から渡された本の一覧(集めたまま)。
    private var sourceBooks: [SmartBook] = []
    /// 絞り込み・並べ替えに使う本(`sourceBooks` に著者の設定を当てたもの。`usesFirstAuthorOnly`)。
    private var books: [SmartBook] = [] {
        didSet {
            // 本が変われば、棚の数え・ブラウザの冊数・並び・検索の文字列の控えは作り直す(`recompute` の控え)。
            booksVersion &+= 1
            shelfMatches = nil
            facetMemo = nil
            sortedOrder = nil
            searchHaystacks = nil
        }
    }
    private var shelves: [SmartShelf] = [] {
        didSet {
            guard shelves != oldValue else { return }
            shelfMatches = nil
            facetMemo = nil
        }
    }
    private var recomputeTask: Task<Void, Never>?

    // MARK: 作り直しの控え(`recompute`)
    //
    // 2026-09-25 の監査で棚の数えと検索の文字列を控えたが、まだ操作のたびに全冊ぶんやり直していた(2026-10-05 の効率の監査 A2。
    // 5 万冊で、検索の 1 文字ごとにブラウザの冊数の数え直し約 0.23 秒と全冊の並べ替え約 0.37 秒、棚を選び替えるたびに全部の棚の数え直し、
    // ホームへ戻るたびに同じ本の一覧でも全部を捨てた)。どれも入力が同じなら答えが同じ計算なので、入力を鍵に控える。
    // 本は `books` の位置(番号)で扱う(絞り込みの途中で本の写しを作らない)。

    /// `books` を入れ替えた回数(控えの鍵)。
    private var booksVersion = 0
    /// スマートシェルフごとの、条件に合う本の位置(`books` の順)。本・シェルフが同じ間は数え直さない。時刻で答えが変わる条件
    /// (何日以内)を持つシェルフがあるときだけ、分が変わったら数え直す(`minute` が nil なら分を問わない)。選んでいるシェルフを
    /// 替えても数え直さない(以前は鍵に入っていて、棚を選び替えるたびに全部の棚を数え直していた)。
    private var shelfMatches: (minute: Int?, matched: [UUID: [Int]])?
    /// ブラウザの欄ごとの値と冊数の控えの鍵(`facetValues` を作ったときの入力)。
    private struct FacetMemoKey: Equatable {
        let booksVersion: Int
        let selectedShelfID: UUID?
        let shelfMinute: Int?
        /// 絞り込みに日数の条件があるときだけ(無ければ分を問わない)。
        let minute: Int?
        let quickFilter: SmartQuickFilter
        let facetSelection: SmartFacetSelection
        let facetFields: [SmartFacetField]
    }
    private var facetMemo: FacetMemoKey?
    /// 全冊を今の並べ方で並べた位置(`books` の位置)。絞り込んだ本はこの並びから取り出す(並べ替えは安定なので、絞ってから
    /// 並べた以前と同じ並び)。
    private var sortedOrder: (key: SmartSortKey, ascending: Bool, order: [Int])?
    /// 検索に当てる文字列(本ごと。`recompute`)。本が変わるまで使い回す(打つたびに全冊の欄を畳み直していた)。
    private var searchHaystacks: [String: String]?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selectedShelfID = defaults.string(forKey: Keys.selectedShelf).flatMap(UUID.init(uuidString:))
        if let stored = defaults.stringArray(forKey: Keys.facetFields) {
            var fields: [SmartFacetField] = []
            for field in stored.compactMap(SmartFacetField.init(rawValue:)) where field != .tags && !fields.contains(field) { fields.append(field) }
            facetFields = fields
        } else {
            facetFields = Self.defaultFacetFields
        }
        sortKey = SmartSortKey(rawValue: defaults.string(forKey: Keys.sortKey) ?? "") ?? .title
        sortAscending = defaults.object(forKey: Keys.sortAscending) as? Bool ?? true
        grouping = SmartGrouping(rawValue: defaults.string(forKey: Keys.grouping) ?? "")
            ?? (defaults.bool(forKey: Keys.legacyGroupsBySeries) ? .series : .none)
        viewMode = SmartLibraryViewMode(rawValue: defaults.string(forKey: Keys.viewMode) ?? "") ?? .grid
        coverSize = (defaults.object(forKey: Keys.coverSize) as? Double)
            .map { Self.coverSizeRange.clamping(CGFloat($0)) } ?? Self.defaultCoverSize
        sidebarWidth = (defaults.object(forKey: Keys.sidebarWidth) as? Double)
            .map { Self.sidebarWidthRange.clamping(CGFloat($0)) } ?? Self.defaultSidebarWidth
    }

    /// 本の一覧・保存したスマートシェルフが変わった(画面から渡す)。
    func update(books: [SmartBook], shelves: [SmartShelf]) {
        // 同じ本の一覧なら(ホームへ戻ったときの `onAppear` など)、控えを捨てない(2026-10-05 の効率の監査 A2。配列の比較は、
        // 同じバッファなら一瞬)。
        if books != sourceBooks {
            sourceBooks = books
            self.books = Self.applyingAuthorSetting(books, firstAuthorOnly: usesFirstAuthorOnly)
        }
        self.shelves = shelves
        // 消されたスマートシェルフを選んでいたら「すべての本」へ。
        if let id = selectedShelfID, !shelves.contains(where: { $0.id == id }) { selectedShelfID = nil }
        // 本の一覧が届いたら**その場で**作り直す(次のコマへ回すと、本はあるのに並べる本がまだ空のコマができ、
        // 「条件に合う本がありません」が一瞬出る)。絞り込みの操作のほうは今までどおり 1 コマにまとめる。
        recompute()
    }

    /// スマートライブラリ機能を OFF にした(ContentView)。本の一覧の写しと作り直しの控えを手放す(2026-10-25 の機能の ON/OFF の監査:
    /// 以前は、ペインを出していないウインドウでは誰も空にせず、全冊の写しを数通り ―― 集めたまま・著者の設定を当てたもの・並べる本・
    /// 枠 ―― と検索の文字列・ブラウザの冊数・並びの控えを、ウインドウを閉じるまで持ち続けた)。
    ///
    /// 選んだ棚・絞り込み・並べ方・ブラウザのボタンは残す(ON へ戻せばペインの onAppear がまた本を渡す)。`update(books: [], shelves: [])`
    /// は使わない ―― 空のシェルフの一覧は「消されたシェルフ」として選んだ棚を「すべての本」へ戻してしまう。グリッドの選択は並びに
    /// 合わせて外れる(`recompute` → `pruneSelection`。選択は並んでいるものだけ)。
    func releaseBooks() {
        recomputeTask?.cancel()
        recomputeTask = nil
        guard !sourceBooks.isEmpty || !books.isEmpty else { return }
        sourceBooks = []
        books = []
        recompute()
    }

    var selectedShelf: SmartShelf? { selectedShelfID.flatMap { id in shelves.first { $0.id == id } } }

    /// 絞り込み・ブラウザ・検索のどれかが効いているか(「すべて解除」を出すか)。
    var isNarrowing: Bool {
        quickFilter.isActive || facetSelection.isActive || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func clearNarrowing() {
        quickFilter = SmartQuickFilter()
        facetSelection = SmartFacetSelection()
        searchText = ""
    }

    // MARK: ブラウザのボタン

    func toggleFacet(_ value: SmartFacetValue, in field: SmartFacetField) {
        facetSelection.toggle(value, in: field)
    }

    func clearFacet(_ field: SmartFacetField) {
        facetSelection[field] = []
    }

    /// ボタンを足す(並びの最後へ)。
    func addFacetField(_ field: SmartFacetField) {
        guard field != .tags, !facetFields.contains(field) else { return }
        facetFields.append(field)
    }

    func removeFacetField(_ field: SmartFacetField) {
        facetFields.removeAll { $0 == field }
    }

    /// ボタンの欄を替える(替えた先の欄が別のボタンにあれば、2 つを入れ替える)。
    func replaceFacetField(_ old: SmartFacetField, with new: SmartFacetField) {
        guard old != new, new != .tags, let index = facetFields.firstIndex(of: old) else { return }
        var fields = facetFields
        if let other = fields.firstIndex(of: new) { fields[other] = old }
        fields[index] = new
        facetSelection[old] = []
        facetSelection[new] = []
        facetFields = fields
    }

    // MARK: 選択

    /// 並びの識別子(選択の計算に渡す順)。並びが変わったときに 1 度だけ作る(クリック・矢印キーのたびに全部の識別子を
    /// 作り直していた。2026-10-05 の効率の監査 A2)。
    private(set) var gridItemIDs: [String] = []

    /// いま画面に出ていて選べるものの識別子: 並び(`gridItemIDs`)と、**リスト表示で開いている束の中の本の行**。
    ///
    /// 以前は表示形式に関わらず束の中の本をすべて残していたので、リストで束の中の本を選んでからアイコン表示へ移ると、グリッドには
    /// 何も選ばれていないのに、インスペクタとメニューバーの「Finder で表示」「メタデータの編集…」がその本に効き、Return は黙って
    /// 何もしなかった(2026-10-04、監査 SL-2)。
    var selectableItemIDs: [String] { selectableIDs(in: gridItems) }

    /// `items` を並べたときに選べるものの識別子(`selectableItemIDs` の中身。組み直しの途中でも問えるように並びを受け取る)。
    private func selectableIDs(in items: [SmartGridItem]) -> [String] {
        var ids = items.map(\.id)
        guard viewMode == .list, !expandedListGroupIDs.isEmpty else { return ids }
        for item in items {
            guard case .group(_, _, let books) = item, expandedListGroupIDs.contains(item.id) else { continue }
            ids.append(contentsOf: books.map { SmartGridItem.book($0).id })
        }
        return ids
    }

    /// 選択を、いま選べるもの(`selectableItemIDs`)へ絞る。見えなくなった束の中の本の選択は、**その束の選択に置き換える**
    /// (グリッドへ移ったときに、選んでいた本の入った束が選ばれて見える ―― 選択がただ消えるより、どこにいたかが分かる)。
    /// 並びの変化・表示形式の切り替え・リストの束の開閉で呼ぶ(docs/14「選択の決まり」)。
    func pruneSelection() {
        // 何も選んでいなければ絞るものが無い(並びの全部の識別子と Set を作らない。2026-10-05 の効率の監査 A2)。
        guard !selection.isEmpty || selection.anchor != nil || selection.cursor != nil else { return }
        let selectable = selectableItemIDs
        let present = Set(selectable)
        let prefix = SmartGridItem.bookIDPrefix
        let hiddenPaths = Set(selection.ids.lazy.filter { !present.contains($0) && $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) })
        var replacements: [String] = []
        if !hiddenPaths.isEmpty {
            for item in gridItems {
                guard case .group(_, _, let books) = item, books.contains(where: { hiddenPaths.contains($0.id) }) else { continue }
                replacements.append(item.id)
            }
        }
        var pruned = selection
        pruned.prune(to: selectable)
        if !replacements.isEmpty {
            pruned.set(pruned.ids.union(replacements), cursor: pruned.cursor ?? replacements.first)
        }
        if pruned != selection { selection = pruned }
    }

    /// 選んでいる本のパス(束は含めない。リストで開いた束の中の本は含める)。メニューバーの項目の相手
    /// (WelcomeLibraryState.smartSelectedBookPaths。2026-09-23)。
    ///
    /// **多くても 2 つ**(2026-09-23 の 3 回目の監査の低)。メニューバーが見るのは「1 冊だけか」(`HomeMenuState.singleSmartBookTarget`)
    /// だけで、画面を描き直すたびに `onChange` がこれを読むので、以前は「すべて選択」の数千冊を描き直しのたびに並べ替え、その全部を
    /// メニューの値として比べていた。2 冊以上のときは「複数」を表す 2 つだけを返す(小さい順で固定 ―― 値が揺れないように)。
    ///
    /// **束を含む選択は空**(2026-10-04、監査 SL-11)。以前は束を数えなかったので、本と束をまとめて選ぶとインスペクタは「2 項目」
    /// なのに、メニューバーは選択の中の本 1 冊を相手にした。メニューが相手にするのは「選択がちょうど本 1 冊」のときだけ
    /// (右クリックも選択の数で 1 つかを決める ―― SmartLibraryPane.contextMenu)。
    var selectedBookPaths: [String] {
        let prefix = SmartGridItem.bookIDPrefix
        var found: [String] = []
        for id in selection.ids {
            guard id.hasPrefix(prefix) else { return [] }
            let path = String(id.dropFirst(prefix.count))
            found.append(path)
            found.sort()
            if found.count > 2 { found.removeLast() }
        }
        return found
    }

    /// 選んでいる枠(並びの順)。
    var selectedItems: [SmartGridItem] {
        selection.isEmpty ? [] : gridItems.filter { selection.contains($0.id) }
    }

    func click(_ id: String, _ click: SmartGridSelection.Click) {
        selection.click(id, click, order: gridItemIDs)
    }

    /// 矢印キー。動いた先(画面がスクロールする相手)を返す。
    func moveSelection(_ direction: GridKeyboardNavigation.Direction, extending: Bool, columns: Int) -> String? {
        selection.move(direction, extending: extending, order: gridItemIDs, columns: columns)
    }

    /// Home / End / PageUp / PageDown。動いた先を返す。
    func jumpSelection(_ jump: SmartGridSelection.Jump, extending: Bool) -> String? {
        selection.jump(jump, extending: extending, order: gridItemIDs)
    }

    func selectAll() {
        selection.selectAll(order: gridItemIDs)
    }

    /// リスト表示が選んだもの(束の中の本の行も入る ―― その識別子は並び `gridItems` には無いので、束を閉じる・グリッドへ移ると
    /// その束の選択に置き換わる。`pruneSelection`)。
    func setSelection(_ ids: Set<String>, cursor: String?) {
        guard ids != selection.ids || cursor != selection.cursor else { return }
        selection.set(ids, cursor: cursor)
    }

    func clearSelection() {
        guard !selection.isEmpty else { return }
        selection.clear()
    }

    /// type-select(2026-09-22)。打った文字を表示名の先頭に持つ枠を 1 つだけ選び、その枠を返す(画面がスクロールする)。
    /// 見つからなければ選択は変えず nil。規則はファイルブラウザのアイコン表示と同じ(`FileBrowserState.typeSelect`):
    /// 前の入力から `FileBrowserState.typeSelectResetInterval` 過ぎたら打ち直し、1 文字(同じ文字の連打を含む)は今の選択の
    /// 次から一巡、2 文字以上は先頭から。大小文字・濁点の有無・全角半角は区別しない。表示名は表紙の下の 1 行目
    /// (本は題 ―― 著者でまとめた一覧では著者名、束は束の名前)。
    func typeSelect(_ characters: String, now: Date = Date()) -> String? {
        guard !characters.isEmpty else { return nil }
        if let last = typeSelectLastInput, now.timeIntervalSince(last) < FileBrowserState.typeSelectResetInterval {
            typeSelectBuffer += characters
        } else {
            typeSelectBuffer = characters
        }
        typeSelectLastInput = now
        guard !gridItems.isEmpty else { return nil }
        let buffer = typeSelectBuffer
        let isSingleCharacter = Set(buffer.lowercased()).count == 1
        let needle = isSingleCharacter ? String(buffer.prefix(1)) : buffer
        let current = selection.cursor.flatMap { cursor in
            selection.contains(cursor) ? gridItems.firstIndex(where: { $0.id == cursor }) : nil
        } ?? gridItems.firstIndex(where: { selection.contains($0.id) })
        let start = isSingleCharacter ? ((current ?? -1) + 1) : 0
        let options: String.CompareOptions = [.anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let authorOnly = grouping == .author && openedGroup == nil
        for offset in 0..<gridItems.count {
            let item = gridItems[(start + offset) % gridItems.count]
            guard displayName(of: item, authorOnly: authorOnly).range(of: needle, options: options) != nil else { continue }
            selection.select(item.id)
            return item.id
        }
        return nil
    }

    /// 表紙の下の 1 行目(`SmartBookCell` / `SmartGroupCell` と同じ決め方)。
    private func displayName(of item: SmartGridItem, authorOnly: Bool) -> String {
        switch item {
        case .book(let book):
            if authorOnly, let author = book.metadata.authors.first, !author.isEmpty { return author }
            return book.displayTitle
        case .group(_, let name, _):
            return name
        }
    }

    /// 本を開くときに渡す一覧の並び(`BookSequence`。2026-09-22、利用者の指示)。**いま見えている並び**(絞り込み・検索・
    /// 並べ替えの後)で、束はその位置に中の本を巻の順に並べて展開する(束の中を開いているときはその中の本だけ)。
    /// 「次の本へ」「前の本へ」がこの並びをたどる。`book` が並びに無ければ nil(同じフォルダの本をたどる従来の動き)。
    func sequence(opening book: SmartBook) -> BookSequence? {
        var paths: [String] = []
        for item in gridItems {
            switch item {
            case .book(let book): paths.append(book.id)
            case .group(_, _, let books): paths.append(contentsOf: books.map(\.id))
            }
        }
        guard let position = paths.firstIndex(of: book.id) else { return nil }
        return BookSequence(entries: paths.map { .file(path: $0) }, position: position)
    }

    /// 右クリックした枠を相手にする操作の対象。**右クリックした枠が選択に入っていれば選択の全部、入っていなければ
    /// その枠だけ**(Finder と同じ。コレクションの中のカバーの `contextTargets` とも同じ)。
    func contextTargets(for item: SmartGridItem) -> [SmartGridItem] {
        guard selection.contains(item.id), selection.ids.count > 1 else { return [item] }
        return selectedItems
    }

    func resizeCovers(byMagnification magnification: CGFloat) {
        coverSize = Self.coverSizeRange.clamping(coverSize * magnification)
    }

    /// インスペクタのメタデータの欄に焦点がある間、絞り込みから外れても並びに残す本(`SmartBook.id`。2026-10-04 の監査 SL-3・決定 5)。
    ///
    /// 直した値が今の絞り込み(棚の条件・クイックフィルタ・ブラウザのボタン・検索・開いている束)から外れると、約 0.4 秒後の集め直しで
    /// 本が並びから消え、選択が外れてインスペクタが「選択されていません」になり、次の欄へ打っていた焦点と続きの打鍵を失った。
    /// 欄に焦点がある間は残し、焦点が離れたら(`stopKeepingWhileEditing`)ふつうに絞る。ブラウザのボタンの件数には足さない
    /// (件数は本当に当てはまる冊数のまま)。
    private(set) var bookKeptWhileEditing: String?

    /// 欄に焦点が入った(`HomeInspectorMetadataSection`)。並びは今のままなので組み直さない。
    func keepWhileEditing(_ bookID: String) {
        bookKeptWhileEditing = bookID
    }

    /// 欄から焦点が離れた・欄が消えた。ほかの本の欄が既に入れ替えていれば何もしない。
    func stopKeepingWhileEditing(_ bookID: String) {
        guard bookKeptWhileEditing == bookID else { return }
        bookKeptWhileEditing = nil
        setNeedsRecompute()
    }

    /// 利用者が絞り込み・並べ方を変えた(並べ直しと、一覧を先頭へ戻す合図)。
    private func narrowingChanged() {
        pendingScrollReset = true
        setNeedsRecompute()
    }

    private func setNeedsRecompute() {
        guard recomputeTask == nil else { return }
        recomputeTask = Task { @MainActor [weak self] in
            self?.recomputeTask = nil
            self?.recompute()
        }
    }

    /// 検索に当てる、この本の文字列(ファイル名と主な欄を畳んで改行でつないだもの)。
    private static func searchHaystack(of book: SmartBook) -> String {
        LibrarySearchQuery.normalized(
            ([book.fileName, book.metadata.title] + book.metadata.authors
                + [book.metadata.series, book.metadata.genre, book.metadata.source, book.metadata.event,
                   book.metadata.info])
                .filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// 著者の設定を当てた本の一覧(`usesFirstAuthorOnly`)。OFF なら渡されたまま、ON なら著者が 2 人以上の本だけ先頭の 1 人にする。
    nonisolated static func applyingAuthorSetting(_ books: [SmartBook], firstAuthorOnly: Bool) -> [SmartBook] {
        guard firstAuthorOnly else { return books }
        return books.map { book in
            guard book.metadata.authors.count > 1 else { return book }
            var copy = book
            copy.metadata.authors = Array(book.metadata.authors.prefix(1))
            return copy
        }
    }

    /// 並べる本を作り直す(型コメントの順に絞る)。入力が同じ部分は控えから(「作り直しの控え」)。
    func recompute(now: Date = Date()) {
        let minute = Int((now.timeIntervalSinceReferenceDate / 60).rounded(.down))
        // 1. スマートシェルフ(全部の棚の冊数と、棚ごとの本の位置)。
        let shelfMinute: Int? = shelves.contains(where: { $0.conditions.dependsOnTime }) ? minute : nil
        if shelfMatches == nil || shelfMatches?.minute != shelfMinute {
            var matched: [UUID: [Int]] = [:]
            for shelf in shelves {
                let matches = shelf.conditions.matcher(now: now)
                matched[shelf.id] = books.indices.filter { matches(books[$0]) }
            }
            shelfMatches = (shelfMinute, matched)
            facetMemo = nil
            var counts: [UUID?: Int] = [nil: books.count]
            for shelf in shelves { counts[shelf.id] = matched[shelf.id]?.count ?? 0 }
            if counts != shelfCounts { shelfCounts = counts }
        }
        var current: [Int] = selectedShelf.flatMap { shelfMatches?.matched[$0.id] } ?? Array(books.indices)
        shelfBookCount = current.count
        // 2. 絞り込み。
        if quickFilter.isActive { current = current.filter { quickFilter.matches(books[$0], now: now) } }
        // 3. ブラウザ(欄ごとの値と冊数は、ほかの欄の選択で絞った本から数える)。入力が同じなら数え直さない。
        let selection = facetSelection
        let facetKey = FacetMemoKey(
            booksVersion: booksVersion, selectedShelfID: selectedShelfID, shelfMinute: shelfMinute,
            minute: quickFilter.addedWithinDays != nil || quickFilter.readWithinDays != nil ? minute : nil,
            quickFilter: quickFilter, facetSelection: selection, facetFields: facetFields
        )
        if facetMemo != facetKey {
            var values: [SmartFacetField: [(value: SmartFacetValue, count: Int)]] = [:]
            // タグは「タグ」の節に固定で出す(`SmartFacetField.arrangeable`)。
            for field in facetFields + [.tags] {
                // ほかの欄に選択が無ければ、絞らずに数える(写しを作らない)。
                let narrowedByOthers = selection.values.contains { $0.key != field && !$0.value.isEmpty }
                let indices = narrowedByOthers ? current.filter { selection.matches(books[$0], except: field) } : current
                values[field] = SmartFacets.counts(indices.lazy.map { self.books[$0] }, field: field)
            }
            facetValues = values
            facetMemo = facetKey
        }
        if selection.isActive { current = current.filter { selection.matches(books[$0]) } }
        // 4. 検索。
        if let query = LibrarySearchQuery(searchText) {
            var haystacks = searchHaystacks ?? [:]
            current = current.filter { index in
                let book = books[index]
                let haystack = haystacks[book.id] ?? Self.searchHaystack(of: book)
                haystacks[book.id] = haystack
                return query.matches(normalized: haystack)
            }
            searchHaystacks = haystacks
        }
        // インスペクタで直している本は、絞り込みから外れても残す(`bookKeptWhileEditing`。監査 SL-3)。
        let kept = bookKeptWhileEditing
        if let kept, !current.contains(where: { books[$0].id == kept }), let index = books.firstIndex(where: { $0.id == kept }) {
            current.append(index)
        }
        // 5. 並べ替え: 全冊の並びを控え、そこから絞った本を取り出す。
        if sortedOrder == nil || sortedOrder?.key != sortKey || sortedOrder?.ascending != sortAscending {
            sortedOrder = (sortKey, sortAscending, SmartSort.sortedIndices(books, by: sortKey, ascending: sortAscending))
        }
        let order = sortedOrder?.order ?? []
        if current.count == books.count {
            visibleBooks = order.map { books[$0] }
        } else {
            var isShown = [Bool](repeating: false, count: books.count)
            for index in current { isShown[index] = true }
            visibleBooks = order.compactMap { isShown[$0] ? books[$0] : nil }
        }
        if let openedGroup {
            // 束の中は シリーズ → 巻 の順(束の並びと同じ)。絞り込みで 1 冊も残らなければ空のまま(戻れば束の一覧)。
            // 直している本は、束の鍵(著者・シリーズ)を書き換えても残す(上と同じ)。
            gridItems = SmartSort.sorted(visibleBooks.filter { grouping.key(of: $0) == openedGroup || $0.id == kept },
                                         by: .series, ascending: true).map(SmartGridItem.book)
        } else {
            var items = grouping.grouped(visibleBooks)
            // 直している本が束へ隠れるなら(束ねた一番上で、直した著者・シリーズが別の本と揃った・リストで開いた束から閉じた束へ
            // 移った)、その本だけ束に入れずに出す。以前は `pruneSelection` が隠れた本の選択を束の選択に置き換え、インスペクタが
            // 束の表示になって、次の欄の焦点と打ちかけの文字が消えた(2026-10-04 のレビューの R2-1)。選択を「見えない本」のまま
            // 残す案は、グリッドに何も選ばれていないのにインスペクタが本を見せる食い違い(監査 SL-2)に戻るので採らなかった。
            // 隠れないときは束のまま(焦点が入っただけで本が束から飛び出さないように)。
            if let kept, visibleBooks.contains(where: { $0.id == kept }),
               !selectableIDs(in: items).contains(SmartGridItem.bookIDPrefix + kept) {
                items = grouping.grouped(visibleBooks, keepingSeparate: kept)
            }
            gridItems = items
        }
        if pendingScrollReset {
            pendingScrollReset = false
            scrollResetSerial += 1
        }
        // 上の `selection` は絞り込みの写し(ローカル)。グリッドの選択は self の。
        pruneSelection()
        if let pending = pendingSelectionID {
            pendingSelectionID = nil
            let restoringY = pendingRevealRestoreY
            pendingRevealRestoreY = nil
            if gridItemIDs.contains(pending) {
                self.selection.select(pending)
                revealSerial += 1
                revealRequest = RevealRequest(id: pending, serial: revealSerial, restoringY: restoringY)
            }
        }
    }
}

private extension ClosedRange where Bound == CGFloat {
    func clamping(_ value: CGFloat) -> CGFloat { Swift.min(upperBound, Swift.max(lowerBound, value)) }
}
