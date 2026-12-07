import Combine
import Foundation

/// **アプリ自身が**ファイルシステムを変えた、という知らせ 1 回ぶん(2026-09-19 の監査。docs/plans/fs-ui-consistency-audit.md)。
///
/// ■ なぜ要るか
/// ファイルブラウザができるまで、ファイルを動かすのは必ずアプリの外(Finder)だったので、棚・履歴・サイドパネルは
/// 「アクティブになったら確かめ直す」で足りた。いまはアプリがアクティブなまま自分でファイルを動かす(ファイルブラウザの操作・
/// 取り消し・やり直し・自動リネーム)。それを知るのが操作をしたウインドウの一覧だけだったので、ほかのウインドウ・サイドパネル・
/// 棚・保存データが古いままになった。FSEvents が補えるのはローカルのボリュームの、見張っているフォルダだけ。
///
/// ■ どこから出すか
/// `FileOperationService` の入り口(`changeObserver`)。実行も取り消しもやり直しも自動リネームも必ずそこを通るので、
/// 経路ごとに出し忘れない。**新旧のパスが分かる**(受領書)のが FSEvents との違いで、受け手はパスで覚えている状態
/// (表示中のフォルダ・履歴・よく使う項目・DB の bookID)を付け替えられる。
nonisolated struct FileSystemChange: Sendable, Equatable {
    /// 名前の変更・移動 1 件(別ボリュームへの移動も含む)。
    struct Relocation: Sendable, Equatable {
        let from: URL
        let to: URL
    }

    /// 名前が変わった・移った項目。**起きた順**(A → B、B → C と続いたら、この順に当てはめると A → C になる)。
    /// `relocationsAreSimultaneous` なら順は無い(下のコメント)。
    var relocations: [Relocation] = []
    /// `relocations` が**同じ時点の写し**か(2026-09-23 の 3 回目の監査の高 3)。
    ///
    /// アプリの中の操作は起きた順に届くので、`relocatedPath` は前の結果へ次を当ててつなぐ。一方、アプリの外での移動を
    /// 見つけた一覧(同定の記録の判定 `FileRecordStore` ―― コレクションの実在確認と起動後の見回りを含む ――・メタデータの編集ウインドウ)は、
    /// どの組も「記録したパス → 今のパス」で、互いに順を持たない。これをつなぐと、Finder で 2 巻 → 3 巻、1 巻 → 2 巻と振り
    /// 直したとき `[1 → 2, 2 → 3]` が `1 → 3` になり、1 巻の保存データが今の 3 巻に付いた(入れ替えは互いのデータが残った)。
    /// true なら、それぞれのパスにいちばん深く当たる組を 1 つだけ当てる(`foundOutsideTheApp`)。
    var relocationsAreSimultaneous = false
    /// その場所から無くなった項目(ゴミ箱へ送った・完全に削除した)。
    var removed: [URL] = []
    /// その場所にできた項目(コピー・新規フォルダ・圧縮・展開・ゴミ箱から戻した)。
    var created: [URL] = []
    /// 「置き換える」で、そこにあった項目を置き換えた場所(移動・コピーの行き先。`relocations`/`created` にも入っている)。
    /// そこにあった本の保存データは、新しい項目のものではない(2026-09-22 の監査)。置き換えられた項目がゴミ箱へ行ったものは
    /// `replacedIntoTrash` にも入り、`BookRecordRelocator` は保存データをゴミ箱の中のパスへ付け替える。ゴミ箱へ行かなかった
    /// (ゴミ箱の無い場所ですぐに消した・隠し項目として残した)ものだけ、付け替えの前に消す。
    var replaced: [URL] = []
    /// 「置き換える」で置き換えられ、ゴミ箱へ送った元の項目(行き先 → ゴミ箱の中。2026-09-23 の 3 回目の監査の中 1)。
    /// **保存データの付け替え役(`BookRecordRelocator`)だけが読む** ―― 一覧・よく使う項目などに「ゴミ箱へ移った」と
    /// 付いていかせないため `relocations` とは分ける。以前はこの本の保存データ一式(コレクションの所属・ブックマーク・ロック)を
    /// 消していて、⌘Z で項目をゴミ箱から戻してもデータは戻らなかった。
    var replacedIntoTrash: [Relocation] = []
    /// ゴミ箱から元の場所へ戻した項目(ゴミ箱の中 → 元の場所。取り消し)。`replacedIntoTrash` で付け替えた保存データを
    /// 元へ戻す(`BookRecordRelocator` だけが読む)。アプリの中でゴミ箱へ送った本の保存データは元のパスに残っているので、
    /// そちらには何も起きない。
    var returnedFromTrash: [Relocation] = []

    var isEmpty: Bool {
        relocations.isEmpty && removed.isEmpty && created.isEmpty && replaced.isEmpty
            && replacedIntoTrash.isEmpty && returnedFromTrash.isEmpty
    }

    /// アプリの外での移動を見つけた一覧(記録したパス → 今のパス)。組は同じ時点の写しで、互いにつながない
    /// (`relocationsAreSimultaneous`)。
    static func foundOutsideTheApp(_ relocations: [Relocation]) -> FileSystemChange {
        var change = FileSystemChange(relocations: relocations)
        change.relocationsAreSimultaneous = true
        return change
    }

    /// アプリの外での移動を見つけた一覧か(`foundOutsideTheApp` で作った知らせ ―― 判定が見つけた移動と「場所を指定…」)。アプリの
    /// 中の操作の知らせは同じ時点の写しにならないので、`relocationsAreSimultaneous` と同じ答え。受け手が「利用者が今の場所で確かめて
    /// いない」ことを扱いたいときに読む(自動リネームの対象は確認待ちにする ―― AutoRenameStore.relocateTargets。2026-12-06、段 6)。
    var isFoundOutsideTheApp: Bool { relocationsAreSimultaneous }

    mutating func merge(_ other: FileSystemChange) {
        relocations += other.relocations
        removed += other.removed
        created += other.created
        replaced += other.replaced
        replacedIntoTrash += other.replacedIntoTrash
        returnedFromTrash += other.returnedFromTrash
    }

    /// 中身が変わったフォルダ(変わった項目の親)のパス。末尾の `/` は持たない(`FileBrowserState.id(for:)` と同じ規則)。
    var affectedFolderPaths: Set<String> {
        var paths = Set<String>()
        for url in relocations.flatMap({ [$0.from, $0.to] }) + removed + created {
            paths.insert(Self.path(of: url.deletingLastPathComponent()))
        }
        return paths
    }

    /// `path`(またはその祖先)が移っていたら、移った先のパス。移っていなければ nil。
    func relocatedPath(for path: String) -> String? {
        if relocationsAreSimultaneous { return simultaneouslyRelocatedPath(for: path) }
        var current = MountTable.normalized(path)
        var changed = false
        for relocation in relocations {
            let from = Self.path(of: relocation.from)
            guard MountTable.path(current, isAtOrUnder: from) else { continue }
            current = Self.path(of: relocation.to) + current.dropFirst(from.count)
            changed = true
        }
        return changed ? current : nil
    }

    /// 同じ時点の写しの付け替え(`relocationsAreSimultaneous`): `path` にいちばん深く当たる組を 1 つだけ当てる(入れ子の
    /// フォルダと中の本の両方が見つかったら、本自身の組が勝つ)。
    private func simultaneouslyRelocatedPath(for path: String) -> String? {
        let current = MountTable.normalized(path)
        var best: (from: String, to: String)?
        for relocation in relocations {
            let from = Self.path(of: relocation.from)
            guard MountTable.path(current, isAtOrUnder: from), from.count > (best?.from.count ?? -1) else { continue }
            best = (from, Self.path(of: relocation.to))
        }
        guard let best else { return nil }
        return best.to + current.dropFirst(best.from.count)
    }

    /// 多くのパスを付け替えるときの口(2026-10-05 の効率の監査 A3)。`relocatedPath(for:)` は呼ぶたびに組を全部なめるので、選択の全部・
    /// 記録のある全冊に当てると「パスの数 × 組の数」になった(一括リネームの 2000 件で、選択の付け替えだけでメイン 2〜4 秒)。
    /// 移った元のパス → 組の番号の索引を 1 度だけ作り、1 つのパスにはその祖先(パスの深さぶん)を引いて答える。答えは
    /// `relocatedPath(for:)` と同じ(テスト `relocatorMatchesRelocatedPath`)。
    func relocator() -> Relocator { Relocator(self) }

    nonisolated struct Relocator: Sendable {
        /// 移った元のパス → その組の番号(起きた順)。
        private let indicesByFrom: [String: [Int]]
        private let froms: [String]
        private let tos: [String]
        private let isSimultaneous: Bool

        fileprivate init(_ change: FileSystemChange) {
            froms = change.relocations.map { FileSystemChange.path(of: $0.from) }
            tos = change.relocations.map { FileSystemChange.path(of: $0.to) }
            isSimultaneous = change.relocationsAreSimultaneous
            var index: [String: [Int]] = [:]
            for (position, from) in froms.enumerated() { index[from, default: []].append(position) }
            indicesByFrom = index
        }

        /// `FileSystemChange.relocatedPath(for:)` と同じ答え。
        func relocatedPath(for path: String) -> String? {
            guard !indicesByFrom.isEmpty else { return nil }
            var current = MountTable.normalized(path)
            if isSimultaneous {
                // いちばん深く当たる組(同じ元が並べば先のもの)を 1 つだけ。祖先を深い方から見るので、最初に当たったものがそれ。
                guard let position = firstMatch(for: current, after: -1) else { return nil }
                return tos[position] + current.dropFirst(froms[position].count)
            }
            // 起きた順に当てる: 今のパスの祖先が元である組のうち、前に当てた組より後のいちばん前のものを、無くなるまで繰り返す
            // (組を順になめて当てていく `relocatedPath(for:)` と同じ ―― 次に当たる組は、その時点のパスの祖先が元のものだけ)。
            var last = -1
            var changed = false
            while let position = firstMatch(for: current, after: last, earliest: true) {
                current = tos[position] + current.dropFirst(froms[position].count)
                last = position
                changed = true
            }
            return changed ? current : nil
        }

        /// `path`(normalized 済み)の祖先(自分を含む、"/" まで)のうち、元に当たる組の番号。`earliest` なら全部の祖先から番号の
        /// いちばん小さいもの(`after` より後)、そうでなければ最も深い祖先の、いちばん前の番号。
        private func firstMatch(for path: String, after: Int, earliest: Bool = false) -> Int? {
            var best: Int?
            var ancestor = path
            while true {
                if let positions = indicesByFrom[ancestor], let first = positions.first(where: { $0 > after }) {
                    if !earliest { return first }
                    if best.map({ first < $0 }) ?? true { best = first }
                }
                guard ancestor != "/", let slash = ancestor.lastIndex(of: "/") else { break }
                ancestor = slash == ancestor.startIndex ? "/" : String(ancestor[..<slash])
            }
            return best
        }
    }

    /// 移った元・消えた項目のパス(`mayAffect` に渡す。多くのパスを付け替えるとき、1 度だけ作る)。
    var displacedPathSet: Set<String> {
        Set((relocations.map(\.from) + removed).map(Self.path(of:)))
    }

    /// `path`(またはその祖先)が `displaced`(`displacedPathSet`)に入っているか。パスの深さぶんだけで答える ――
    /// 数千のパスへ `relocatedPath` / `displaces`(どちらも移動の件数ぶん回る)を当てる前の早い除外(2026-09-23 の 3 回目の監査の低:
    /// メタデータ生成の母体の記録の付け替えが、メインで「冊数 × 移動の件数」の比較をしていた)。
    static func mayAffect(_ path: String, displaced: Set<String>) -> Bool {
        MountTable.path(path, isAtOrUnderAnyOf: displaced)
    }

    /// この知らせで変わった項目のパス全部(移った元と先・消えた・できた・置き換えた・ゴミ箱との出入り)。`touchesAny(of:)` の材料。
    var touchedPathSet: Set<String> {
        var paths = Set<String>()
        for relocation in relocations + replacedIntoTrash + returnedFromTrash {
            paths.insert(Self.path(of: relocation.from))
            paths.insert(Self.path(of: relocation.to))
        }
        for url in removed + created + replaced {
            paths.insert(Self.path(of: url))
        }
        return paths
    }

    /// `bookPaths`(`MountTable.normalized` 済みの本のパス)のどれかに関わる変更か(2026-09-25 の監査)。関わるのは:
    /// - 本そのもの、またはその祖先が変わった(移った・消えた・置き換えた・できた)
    /// - 本(フォルダの本)の中の項目が変わった(フォルダの更新日時が変わるので、日付順の並びに効く)
    ///
    /// 棚・履歴の「実体があるか」の確かめ直し(全冊のブックマーク解決と stat)を、関わる変更のときだけにするために
    /// 使う。どちらもパスの深さぶんの辞書引きで答える(本の数 × 変わった項目の数の比較はしない)。
    func touchesAny(of bookPaths: Set<String>) -> Bool {
        guard !bookPaths.isEmpty else { return false }
        let touched = touchedPathSet
        guard !touched.isEmpty else { return false }
        // 変わった項目の祖先(自分自身を含む)に本がある = 本そのものか、本の中が変わった。
        if touched.contains(where: { MountTable.path($0, isAtOrUnderAnyOf: bookPaths) }) { return true }
        // 本の祖先(自分自身を含む)が変わった = 本の入ったフォルダごと移った・消えた。
        return bookPaths.contains { MountTable.path($0, isAtOrUnderAnyOf: touched) }
    }

    /// `paths` のうち、この変更でそれ自身か祖先が変わった(移った・消えた・できた・置き換わった)もの。アプリのファイル操作の後に
    /// 判定し直す記録を選ぶ(仕様 §3 の契機。AppStores.handleFileSystemChange)。中身が変わっただけのフォルダは入れない(在るかは変わらない)。
    func pathsDisplacedOrCreated(among paths: Set<String>) -> Set<String> {
        let touched = touchedPathSet
        guard !touched.isEmpty else { return [] }
        return paths.filter { MountTable.path($0, isAtOrUnderAnyOf: touched) }
    }

    /// `path`(またはその祖先)がその場所から無くなったか(移った・消えた)。
    func displaces(_ path: String) -> Bool {
        let path = MountTable.normalized(path)
        return (relocations.map(\.from) + removed).contains { MountTable.path(path, isAtOrUnder: Self.path(of: $0)) }
    }

    /// そのフォルダの一覧を読み直す必要があるか: 直下の項目が変わった、直下のフォルダの中身が変わった(そのフォルダの変更日が変わり、
    /// 変更日順の並びも変わる)、またはフォルダ自身か祖先がその場所から無くなった。
    func requiresReload(ofFolderAt path: String) -> Bool {
        let path = MountTable.normalized(path)
        let affected = affectedFolderPaths
        return affected.contains(path)
            || affected.contains { ($0 as NSString).deletingLastPathComponent == path }
            || displaces(path)
    }

    private static func path(of url: URL) -> String {
        MountTable.normalized(url.path)
    }
}

/// `FileSystemChange` を配る(アプリで 1 つ。`shared`)。
///
/// 出す側はどのスレッドからでも `report` する(`FileOperationService` は actor)。続けて届いた知らせは**起きた順のまま 1 つにまとめ**、
/// 少し間を置いてメインアクターで配る(一括リネームは 1 件ごとに届く)。操作を終えた側は `flush()` で待たずに配れる。
/// アプリの外での移動を見つけた知らせ(同じ時点の写し)はまとめず、届いた順のまま 1 つずつ配る(`ordered`)。
///
/// **テストは自分の箱を作って渡す**(`FileBrowserState` / `SidePanelBrowserState` は、テストの中では既定で自分だけの箱を持つ)。
/// `shared` を使うと、並んで走る別のテストの操作で一覧が読み直される。
nonisolated final class FileSystemChangeCenter: @unchecked Sendable {
    static let shared = FileSystemChangeCenter()

    /// まとめる間隔。人の目には即時で、一括リネームの数千件が 1 回になる。
    static let coalescingInterval: Duration = .milliseconds(80)

    private let lock = NSLock()
    private var pending = FileSystemChange()
    /// 配る順に並べた知らせ(`pending` の前に届いた分)。アプリの外での移動を見つけた知らせ(`isFoundOutsideTheApp`)は**まとめずに
    /// 1 つずつ置く**(2026-12-06、段 6 で発覚): 起きた順の知らせ(`pending`)と混ぜると「同じ時点の写し」の印
    /// (`relocationsAreSimultaneous`)が `merge` で落ち、つないで当てられる(`[1 → 2, 2 → 3]` が `1 → 3` になる ―― その印の型コメントの穴)。
    /// 受け手も外での移動だと分からなくなる(自動リネームの対象が確認待ちにならなかった)。
    ///
    /// **届いた順に配る**(2026-12-06 のブランチのレビュー)。以前はアプリの中の操作をいつも先に配っていたので、外での移動 A → B を
    /// 見つけた知らせの後、同じまとめる間に B → C の操作が届くと、B → C(B にはまだ何も無い)→ A → B の順に当たり、保存データが B に
    /// 残った。外での移動の知らせが届いたら、それまでにまとめていたアプリの中の知らせを先に並べてから置く。
    private var ordered: [FileSystemChange] = []
    private var isScheduled = false
    private let subject = PassthroughSubject<FileSystemChange, Never>()

    init() {}

    /// 知らせの流れ。**メインアクターで届く。**
    var changes: AnyPublisher<FileSystemChange, Never> { subject.eraseToAnyPublisher() }

    /// 状態ごとの既定の箱。テストの中で走るアプリでは、状態ごとに別の箱(型コメント)。
    static func defaultForState() -> FileSystemChangeCenter {
        RuntimeEnvironment.isRunningTests ? FileSystemChangeCenter() : shared
    }

    func report(_ change: FileSystemChange) {
        guard !change.isEmpty else { return }
        lock.lock()
        if change.isFoundOutsideTheApp {
            if !pending.isEmpty {
                ordered.append(pending)
                pending = FileSystemChange()
            }
            ordered.append(change)
        } else {
            pending.merge(change)
        }
        let schedules = !isScheduled
        isScheduled = true
        lock.unlock()
        guard schedules else { return }
        Task { @MainActor in
            try? await Task.sleep(for: Self.coalescingInterval)
            self.flush()
        }
    }

    /// 溜まっている知らせを今すぐ配る(操作を終えた直後。テストもこれで待たずに確かめる)。
    @MainActor
    func flush() {
        lock.lock()
        var changes = ordered
        if !pending.isEmpty { changes.append(pending) }
        pending = FileSystemChange()
        ordered = []
        isScheduled = false
        lock.unlock()
        for change in changes where !change.isEmpty { subject.send(change) }
    }
}
