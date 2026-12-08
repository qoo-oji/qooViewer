import Combine
import Foundation

/// ホームのインスペクタのメタデータの欄(`HomeInspectorMetadataSection`)の下書き・読み込み・書き込み(2026-12-08、保存データの読み書きの共通化の
/// 段 5g でビューの @State と private の関数から**そのまま**移した ―― 表 E の「移動に付いていく画面」のインスペクタの欄を、テストから届くように
/// するため。利用者の決定「推奨で」(作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7.4 の A))。判定は移す前と同じ。移した行の
/// 突き合わせは作業表 §7.6。
///
/// ビューに残るのは、焦点(`@FocusState`)・書く 3 つのきっかけ(欄を離れた・ウインドウを閉じる・アプリを終える ―― どれもここの `commit` を
/// 1 行で呼ぶ)・入力欄を足す / 動かすときの焦点の付け替え・スマートライブラリと本棚に直している本を残させること。書く・読む規則の説明は
/// `HomeInspectorMetadataSection` の型コメント(「いつ書くか」「ほかの画面で変わったとき」「1 つの欄に値をいくつも」)。
@MainActor
final class HomeInspectorMetadataModel: ObservableObject {
    /// 値をいくつも持てる欄(著者・原作・情報)。鍵は著者のほかは `BookMetadataValues.moreValueKeys` と同じ qooMeta の欄の名前。
    enum LineKey: String, CaseIterable, Hashable {
        case authors, source, info
    }

    /// 書く・読むのに使う保存先(欄が出たときに画面から渡す ―― `attach`)。
    struct Stores {
        let metadataStore: BookMetadataStore
        let rulesStore: MetadataRulesStore
        /// シークレットフォルダ(その中の本はメタデータを書かない。SecretFolderStore)。
        let secretFolders: SecretFolderStore
    }

    /// 本の id(パス。BookLoader が付ける id)。
    let bookID: String
    /// 本の実体(行を作るときのブックマークと inode)。
    let sourceURL: URL
    /// 書けるか(シークレットウインドウでは false。欄は読むだけ)。
    let allowsEditing: Bool
    private var stores: Stores?

    /// 編集中の欄のうち、1 つに固定した欄(値をいくつも持てる欄は `lines`、巻数(並べ替え用)は `volumeSortText` で持つ)。
    @Published var draft = BookMetadataValues()
    /// 値をいくつも持てる欄の入力欄の文字(欄ごとに上から。無い欄は空の並び ―― 画面には空の入力欄を 1 つ出す)。
    @Published var lines: [LineKey: [String]] = [:]
    @Published var volumeSortText = ""
    /// 読み込んだ(または最後に書いた)ときの値。変えた欄だけを「直した欄」にする基準で、打ちかけかどうかの判定にも使う。
    private(set) var openedValues = BookMetadataValues()
    private(set) var openedLines: [LineKey: [String]] = [:]
    private(set) var openedVolumeSortText = ""
    /// ロックしている本か(欄を変えさせない)。
    @Published private(set) var isLocked = false
    /// 読み込んだときにロックしていたか(書くときに、ほかの画面で鍵が変わっていないかを見る)。
    private(set) var openedIsLocked = false
    private(set) var didLoad = false
    /// 最後に読み込んだときのこの本の行(行が無ければ nil)。DB の変化がこの本に関わるかを見る(型コメント「ほかの画面で変わったとき」)。
    private var loadedRow: LoadedRow?
    /// 欄が出ている間に本が付け替えられた先の bookID(2026-10-04 の監査 SL-1)。
    ///
    /// 欄は作ったときの `bookID` で書く。打ちかけの間に本が改名・移動されると、付け替えの**後**に欄が消えたときの書き込みが古いパスへ
    /// 行き、実在しない本の行ができた。別のウインドウで改名する経路は、窓がキーでなくなった時点で焦点が外れて先に書く(実測)ので起きないが、
    /// 窓を移らずに本が動く経路 ―― 自動リネーム、アプリの外での移動を見つけた付け替え ―― が残っていた。付け替えの知らせ
    /// (`BookRelocationNotice`)で引き直し、書くときはこちらを使う(`targetBookID`)。
    ///
    /// **引き直すのは付け替えの知らせだけ**(2026-10-04 のレビューの R4-1)。最初の直し(SL-1)はアプリの中の変更(`FileSystemChangeCenter`)
    /// でも引き直していたが、その知らせはストアの付け替え(`BookRecordRelocator.apply` ―― 計画をメインの外で作ってから当てる)より**先**に
    /// 届く。その間に欄が消える(一覧が選択を新しいパスへ書き換え、`.id(bookID)` で作り直される)と、行の無い新しいパスへ今打った欄だけを
    /// 直した欄とする行を作り、続く付け替えは「移った先に読みだけでない行がある」で古い行(ロック・直した欄・ルールセット)を動かさず、
    /// 実在しないパスに取り残した。付け替えの知らせはストアを書き換え終えた後に届くので、それまでの書き込みは古い bookID の行へ行き、
    /// 付け替えがその行ごと運ぶ(行の無い本で古い bookID に作った行も ―― `BookRecordRelocator.apply` は計画を作っている間に増えた行も拾う)。
    /// FSEvents でしか分からないアプリの外での改名は、旧 → 新が分からないので追えない(次の付け替えの知らせまで)。
    @Published private(set) var movedBookID: String?

    private var relocationSubscription: AnyCancellable?

    private struct LoadedRow: Equatable {
        let values: BookMetadataValues
        let isLocked: Bool

        init?(_ row: BookMetadataValue?) {
            guard let row else { return nil }
            values = row.values
            isLocked = row.isLocked
        }
    }

    init(bookID: String, sourceURL: URL, allowsEditing: Bool) {
        self.bookID = bookID
        self.sourceURL = sourceURL
        self.allowsEditing = allowsEditing
        // 本の保存データが付け替えられたら、書く相手を新しい bookID へ移す(movedBookID のコメント)。アプリの中の変更の知らせ
        // (`FileSystemChangeCenter`)では移さない ―― ストアの付け替えより先に届くので、その間の書き込みが新しいパスへ行き、
        // 古い行を取り残した(2026-10-04 のレビューの R4-1)。
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let notice = BookRelocationNotice(notification) else { return }
                    self.followMove(to: notice.newBookID(for: self.targetBookID))
                }
            }
    }

    /// 保存先を渡す(欄が出たとき。2 回目からは何もしない ―― 同じ本の欄は同じ保存先を使う)。
    func attach(_ stores: Stores) {
        guard self.stores == nil else { return }
        self.stores = stores
    }

    /// 書く・読む相手の bookID(付け替えに付いていく。`movedBookID`)。
    var targetBookID: String { movedBookID ?? bookID }
    /// 書く相手の実体。付け替えられていれば新しいパス。
    /// パスから作るだけ(`URL(fileURLWithPath:)` は向きを渡さないと lstat する。2026-10-11 の規約監査)。
    var targetSourceURL: URL { movedBookID.map { URL(filePath: $0) } ?? sourceURL }

    private func followMove(to newBookID: String?) {
        guard let newBookID, newBookID != targetBookID else { return }
        movedBookID = newBookID
        // 打ちかけが無ければ、移った先の行で見せ直す(付け替えで DB の revision も進むが、その `onChange` が引き直しより先に
        // 古い bookID で引くと、行が無いとして提案を出したままになる)。打ちかけは残す(書くときに移った先の行へ書く)。
        guard let stores else { return }
        if didLoad, !isDirty, LoadedRow(stores.metadataStore.metadata(forBookID: targetBookID)) != loadedRow { load() }
    }

    /// DB が変わった(`BookMetadataStore.revision`)。打ちかけの欄が無く、この本の行が変わっていれば読み直す(型コメント「ほかの画面で変わったとき」)。
    func storeDidChange() {
        guard let stores else { return }
        guard didLoad, !isDirty, LoadedRow(stores.metadataStore.metadata(forBookID: targetBookID)) != loadedRow else { return }
        load()
    }

    // MARK: - 状態

    /// 打ちかけの欄があるか(読み込んだ・最後に書いた値と違う。足しただけの空の入力欄も打ちかけ ―― その間に DB が変わって
    /// 読み直すと、足した入力欄が消えるので)。
    var isDirty: Bool {
        draft != openedValues || lines != openedLines || volumeSortText != openedVolumeSortText
    }

    /// 入力欄から組み立てた値(巻数(並べ替え用)は `draft` のまま。`commit` が決める)。
    var editedValues: BookMetadataValues {
        var values = draft
        for key in LineKey.allCases {
            let list = lines[key] ?? []
            if key == .authors {
                values.authors = list.flatMap { Self.authors(from: $0) }
            } else {
                values.setAllValues(key.rawValue, to: list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            }
        }
        return values
    }

    /// 鍵を掛けられるか(全欄が空なら行を作れないので掛けられない ―― `BookMetadataStore.applyUpsert`。メタデータの編集
    /// ウインドウの `setLocked` と同じ)。
    var canLock: Bool {
        !editedValues.trimmed.isEmpty && !isVolumeSortInvalid
    }

    var hasSeries: Bool { !draft.series.trimmingCharacters(in: .whitespaces).isEmpty }

    /// 巻数(並べ替え用)はシリーズの中の位置なので、シリーズ名のある本だけ(巻数(表示)は空でもよい)。
    var canEditVolumeSort: Bool { hasSeries }

    /// 直した巻数(並べ替え用)が数に読めない(書かない)。
    var isVolumeSortInvalid: Bool {
        canEditVolumeSort && volumeSortText != openedVolumeSortText
            && !volumeSortText.trimmingCharacters(in: .whitespaces).isEmpty
            && MetadataWorkspace.volumeSortNumber(volumeSortText) == nil
    }

    static func authors(from text: String) -> [String] {
        text.split(whereSeparator: { "、,，".contains($0) }).map(String.init)
    }

    // MARK: - 値ごとの入力欄

    /// 画面に出す入力欄(値の無い欄も空の入力欄を 1 つ)。
    func shownLines(_ key: LineKey) -> [String] {
        let list = lines[key] ?? []
        return list.isEmpty ? [""] : list
    }

    /// 空の入力欄を片付ける(焦点のある所は残す ―― 足したばかりで、これから書く所なので)。
    /// - Parameter focusedLine: 焦点のある入力欄(画面が渡す)。
    private func pruneEmptyLines(keeping focusedLine: (key: LineKey, index: Int)?) {
        for key in LineKey.allCases {
            guard let list = lines[key] else { continue }
            let kept = list.indices.filter { index in
                !list[index].trimmingCharacters(in: .whitespaces).isEmpty
                    || (focusedLine?.key == key && focusedLine?.index == index)
            }.map { list[$0] }
            if kept != list { lines[key] = kept }
        }
    }

    // MARK: - 読み込み

    /// 登録済みなら DB の値、未登録なら qooMeta で 1 冊だけ読んだ提案(同じ書き手のほかの本とは見比べないので、番号の無い
    /// シリーズは見つからない。一覧の窓なら見つかる)。
    func load() {
        guard let stores else { return }
        let row = stores.metadataStore.metadata(forBookID: targetBookID)
        draft = row?.values
            ?? BookMetadataValues(MetadataRulesStore.singleProposal(forBookID: targetBookID, rules: stores.rulesStore.rules))
        openedValues = draft
        isLocked = row?.isLocked == true
        openedIsLocked = isLocked
        lines = Dictionary(uniqueKeysWithValues: LineKey.allCases.map { key in
            (key, key == .authors ? draft.authors : draft.allValues(key.rawValue))
        })
        openedLines = lines
        volumeSortText = draft.volumeSort.map(MetadataWorkspace.volumeSortText) ?? ""
        openedVolumeSortText = volumeSortText
        loadedRow = LoadedRow(row)
        didLoad = true
    }

    // MARK: - 書く

    /// 鍵の掛け外し。押したときに書く(型コメント)。
    func toggleLock(keeping focusedLine: (key: LineKey, index: Int)?) {
        guard allowsEditing else { return }
        if isLocked {
            isLocked = false
        } else {
            guard canLock else { return }
            isLocked = true
        }
        commit(keeping: focusedLine)
    }

    /// 欄を DB へ書く。**変えた欄だけを「直した欄」にする**(ほかの欄はファイル名の読みに付いていく。メタデータの編集
    /// ウインドウで直したときと同じ。利用者の指示 2026-09-22)。行が無ければロックせずに作る。
    /// 鍵: 掛けたら欄の値をすべて確定してロックする。外したら、ファイル名の読みと違う欄だけを直した欄にする(ウインドウの
    /// `MetadataWorkspace.unlock` と同じ考え)。
    /// すべての欄が空のまま書くと、既存仕様どおり行そのものを消す。
    /// 1 冊ぶんのシート(`BookMetadataSheet.register`、2026-09-30 に廃止)の規則そのまま。
    ///
    /// **数に読めない巻数(並べ替え用)は書かず、ほかの欄は書く。** シートは「保存」を押せなくして何も捨てなかったが、インスペクタは
    /// 欄を離れるたび・消えるたびに書くので、その 1 欄のためにほかの直しまで黙って捨てることになる。読めない文字は欄に残し(赤い案内も
    /// 残る)、直せば次に書く。欄が消えたら捨てる(数でない値はもともと書けない)。
    /// - Parameter focusedLine: 焦点のある入力欄(画面が渡す。書かずに空の入力欄を片付けるとき、そこは残す)。
    func commit(keeping focusedLine: (key: LineKey, index: Int)?) {
        guard let stores else { return }
        let metadataStore = stores.metadataStore
        // 書く相手は付け替えに付いていく(movedBookID。2026-10-04 の監査 SL-1)。
        let bookID = targetBookID
        guard didLoad, allowsEditing, !stores.secretFolders.contains(path: bookID) else { return }
        guard isDirty || isLocked != openedIsLocked else { return }
        let invalidVolumeSortText = isVolumeSortInvalid ? self.volumeSortText : nil
        // ここから先は、読めない巻数(並べ替え用)を「変えていない」として扱う。
        let volumeSortText = invalidVolumeSortText == nil ? self.volumeSortText : openedVolumeSortText
        var values = editedValues
        // 読めない巻数のほかに変えたものが無ければ書かない(行の無い本に、提案の値そのままの行を作らない)。足しただけの空の
        // 入力欄・入れ替えて戻しただけの並びも「変えていない」(値の並びで比べる)。その片付けだけをする。
        guard values.trimmed != openedValues.trimmed || volumeSortText != openedVolumeSortText
                || isLocked != openedIsLocked else { return pruneEmptyLines(keeping: focusedLine) }
        let storedLocked = metadataStore.isLocked(forBookID: bookID)
        // 読み込んだあとにほかの画面で鍵が変わっていたら書かない(その画面の操作を上書きしない)。読み直して合わせる。
        guard storedLocked == openedIsLocked else { return load() }
        guard !(storedLocked && isLocked) else { return }
        // シリーズ名を空にしたら、巻も外す(シリーズの無い巻は持たせない。欄は入れられなくなっているが値は残っているので)。
        // シリーズ名を別の名前に変えたら、巻は新しいシリーズ名で読み直す(巻はシリーズの中の番号。2026-09-22、利用者の指示。
        // 表記だけを直したときは残す ―― `MetadataWorkspace.sameSeriesName`)。同じ書き込みで巻も入れ直していたら、入れた巻を使う。
        // 読み直しはメタデータ生成が行う(直した欄の巻の確定を外す。下の `reproposingVolume`)。
        let newSeries = values.series.trimmingCharacters(in: .whitespaces)
        let oldSeries = openedValues.series.trimmingCharacters(in: .whitespaces)
        let openedVolume = openedValues.volume
        let reproposesVolume = !newSeries.isEmpty && !oldSeries.isEmpty
            && !MetadataWorkspace.sameSeriesName(newSeries, oldSeries)
            && values.volume.trimmingCharacters(in: .whitespaces) == openedVolume
            && volumeSortText == openedVolumeSortText
        // 巻数(並べ替え用)を手で変えたら、その数(空なら無し ―― 表記から数として読み直される)。変えずに巻の表記だけを
        // 変えたら、qooMeta が導いた並べ替え用の数は捨てる(表記と食い違った数を残さない)。
        if volumeSortText != openedVolumeSortText, canEditVolumeSort {
            values.volumeSort = MetadataWorkspace.volumeSortNumber(volumeSortText)
        } else if values.volume.trimmingCharacters(in: .whitespaces) != openedVolume {
            values.volumeSort = nil
        }
        values = values.trimmed
        let current = metadataStore.rowState(forBookID: bookID) ?? BookMetadataRowState(isLocked: false)
        var state = current
        var narrowsEditsAfterUnlock = false
        if isLocked {
            // 掛ける: 値そのものが確定する(ロックした行は直した欄を持たない)。
            state = BookMetadataRowState(isLocked: true, ruleSet: current.ruleSet)
        } else if storedLocked {
            // 外す: まず全部の欄を直した欄にして値を変えず、メタデータ生成の読み(ほかの本と見比べた読み)と同じ欄だけを後で外す
            // (`narrowEditsAfterUnlock`。メタデータの編集ウインドウの `unlock` と同じ ―― この本だけを読んだ値と比べると、シリーズや
            // 巻数(並べ替え用)のように見比べで決まる欄が「読みと同じ」として外れ、鍵を外しただけで値が変わる。2026-09-23 の監査)。
            state = MetadataWorkspace.unlockedStateKeepingValues(values, ruleSet: current.ruleSet)
            narrowsEditsAfterUnlock = true
        } else {
            state.edits = MetadataParsing.edits(changing: openedValues.trimmed, to: values, in: current.edits)
        }
        if reproposesVolume, !state.isLocked {
            state.edits = MetadataParsing.reproposingVolume(state.edits)
            // 書く値の巻は、この本だけを読んだ提案で埋めておく(ほかの本と見比べた読みは、メタデータ生成がすぐ書き直す)。
            let proposed = MetadataParsing.values(forBookID: bookID, edits: state.edits, ruleSet: state.ruleSet,
                                                  rules: stores.rulesStore.rules)
            values.volume = proposed.volume
            values.volumeSort = proposed.volumeSort
            values = values.trimmed
        }
        metadataStore.upsertAll([BookMetadataStore.BatchEntry(bookID: bookID, values: values, state: state)])
        fillLocatorIfNeeded(bookID: bookID, url: targetSourceURL, metadataStore: metadataStore)
        if narrowsEditsAfterUnlock {
            MetadataWorkspace.narrowEditsAfterUnlock(bookID: bookID, values: values, written: state, store: metadataStore)
        }
        // 書いた値を新しい基準にする(DB から読み直す。行を消した・生成がすぐ読み直したときも、見えている値が DB と揃う)。
        load()
        // 書かなかった読めない巻数(並べ替え用)は欄に戻す(打ちかけとして残り、案内も出たまま)。
        if let invalidVolumeSortText { self.volumeSortText = invalidVolumeSortText }
    }

    /// 行に本の場所の手がかり(ブックマークと識別子)が無ければ、メインの外で作って後から入れる(`BookMetadataStore.fillLocators`。
    /// メタデータの編集ウインドウの `commit` と同じ)。以前は書き込みに本の URL を渡し、ストアがメインで作っていた ―― ネットワークの本でも
    /// 欄を確定するたびにメインでブックマークの作成と stat が走った(2026-10-11 の規約監査)。繋がっていないボリュームの本には触らない。
    private func fillLocatorIfNeeded(bookID: String, url: URL, metadataStore: BookMetadataStore) {
        guard metadataStore.metadata(forBookID: bookID) != nil, metadataStore.needsLocator(forBookID: bookID),
              !MountTable.current().isOnAnUnmountedVolume(url)
        else { return }
        Task { [metadataStore] in
            let anchors = await FileIO.perform(qos: .utility) { BookRowAnchors.probe(url) }
            metadataStore.fillLocators([bookID: (anchors.bookmarkData, anchors.fileNodeIdentifier)])
        }
    }
}
