import Combine
import Foundation
import Synchronization

/// **アプリ自身が**ファイルシステムを変えた、という知らせ 1 回ぶん(2026-09-19 の監査。.claude/plans/fs-ui-consistency-audit.md)。
///
/// ■ なぜ要るか
/// ファイルブラウザができるまで、ファイルを動かすのは必ずアプリの外(Finder)だったので、棚・履歴・サイドパネルは
/// 「アクティブになったら確かめ直す」で足りた。いまはアプリがアクティブなまま自分でファイルを動かす(ファイルブラウザの操作・
/// 取り消し・やり直し・自動リネーム)。それを知るのが操作をしたウインドウの一覧だけだったので、ほかのウインドウ・サイドパネル・
/// 棚・保存データが古いままになった。FSEvents が補えるのはローカルのボリュームの、見張っているフォルダだけ。
///
/// ■ どこから出すか
/// `FileItems` の入り口(`changeObserver`)。実行も取り消しもやり直しも自動リネームも必ずそこを通るので、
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
    /// 見つけた一覧(`ExternalMoveSweeper`・コレクションの実在確認・`FolderSettingBookmarks`・メタデータの編集ウインドウ)は、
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
    /// (ゴミ箱の無い場所ですぐに消した)ものだけ、付け替えの前に消す。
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

    /// ゴミ箱との出入りも移動に数えた変更(`BookRecordRelocator` と記録の付け替えが使う。一覧・設定には渡さない ―― `replacedIntoTrash` の
    /// コメント)。置き換えられた本が先にゴミ箱へ出て、そこへ移してきた本が入る(起きた順につなぐ。`relocatedPath`)。
    var includingTrash: FileSystemChange {
        var change = FileSystemChange(relocations: replacedIntoTrash + relocations + returnedFromTrash)
        change.relocationsAreSimultaneous = relocationsAreSimultaneous
        return change
    }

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
    ///
    /// **比べるのは場所の鍵(`PlaceKey`)、返す綴りは元の綴り**(同定の共通部品の段 A-2、.claude/plans/identity-complete-plan-2026-12-13.md)。
    /// `/private/var/…` と `/var/…`、データ側の頭の付いた綴りで届いた知らせも同じ場所に当たる。返すパスは、移った先(`to`)の綴りに、
    /// `path` の元より下の成分を元の綴りのまま付けたもの(`PlaceKey.respell`)。
    func relocatedPath(for path: String) -> String? { relocator().relocatedPath(for: path) }

    /// 多くのパスを付け替えるときの口(2026-10-05 の効率の監査 A3)。`relocatedPath(for:)` は呼ぶたびに索引を作るので、選択の全部・
    /// 記録のある全冊に当てると「パスの数 × 組の数」になる(一括リネームの 2000 件で、選択の付け替えだけでメイン 2〜4 秒だった)。
    /// 移った元の鍵 → 組の番号の索引を 1 度だけ作り、1 つのパスにはその祖先(パスの深さぶん)を引いて答える。
    func relocator() -> Relocator { Relocator(self) }

    nonisolated struct Relocator: Sendable {
        /// 移った元の鍵 → その組の番号(起きた順)。
        private let indicesByFrom: [PlaceKey: [Int]]
        private let froms: [String]
        private let tos: [String]
        private let isSimultaneous: Bool

        fileprivate init(_ change: FileSystemChange) {
            froms = change.relocations.map { $0.from.path }
            tos = change.relocations.map { FileSystemChange.path(of: $0.to) }
            isSimultaneous = change.relocationsAreSimultaneous
            var index: [PlaceKey: [Int]] = [:]
            for (position, from) in froms.enumerated() { index[PlaceKey(path: from), default: []].append(position) }
            indicesByFrom = index
        }

        func relocatedPath(for path: String) -> String? {
            guard !indicesByFrom.isEmpty else { return nil }
            var current = PlaceKey.trimmingTrailingSlashes(path)
            if isSimultaneous {
                // いちばん深く当たる組(同じ元が並べば先のもの)を 1 つだけ(入れ子のフォルダと中の本の両方が見つかったら、本自身の組が勝つ)。
                // 祖先を深い方から見るので、最初に当たったものがそれ。
                guard let position = firstMatch(for: current, after: -1) else { return nil }
                return PlaceKey.respell(current, from: froms[position], to: tos[position])
            }
            // 起きた順に当てる: 今のパスの祖先が元である組のうち、前に当てた組より後のいちばん前のものを、無くなるまで繰り返す
            // (次に当たる組は、その時点のパスの祖先が元のものだけなので、組を順になめて当てていくのと同じ)。
            var last = -1
            var changed = false
            while let position = firstMatch(for: current, after: last, earliest: true),
                  let moved = PlaceKey.respell(current, from: froms[position], to: tos[position]) {
                current = moved
                last = position
                changed = true
            }
            return changed ? current : nil
        }

        /// `path` の鍵の祖先(自分を含む、"/" まで)のうち、元に当たる組の番号。`earliest` なら全部の祖先から番号の
        /// いちばん小さいもの(`after` より後)、そうでなければ最も深い祖先の、いちばん前の番号。
        private func firstMatch(for path: String, after: Int, earliest: Bool = false) -> Int? {
            var best: Int?
            for ancestor in PlaceKey(path: path).selfAndAncestors {
                if let positions = indicesByFrom[ancestor], let first = positions.first(where: { $0 > after }) {
                    if !earliest { return first }
                    if best.map({ first < $0 }) ?? true { best = first }
                }
            }
            return best
        }
    }

    /// 移った元・消えた項目の鍵(`mayAffect` に渡す。多くのパスを付け替えるとき、1 度だけ作る)。
    var displacedPathSet: Set<PlaceKey> {
        Set((relocations.map(\.from) + removed).map { PlaceKey($0) })
    }

    /// `path`(またはその祖先)が `displaced`(`displacedPathSet`)に入っているか。パスの深さぶんだけで答える ――
    /// 数千のパスへ `relocatedPath` / `displaces`(どちらも移動の件数ぶん回る)を当てる前の早い除外(2026-09-23 の 3 回目の監査の低:
    /// メタデータ生成の母体の記録の付け替えが、メインで「冊数 × 移動の件数」の比較をしていた)。
    static func mayAffect(_ path: String, displaced: Set<PlaceKey>) -> Bool {
        PlaceKey(path: path).isAtOrUnder(anyOf: displaced)
    }

    /// この知らせで変わった項目の鍵全部(移った元と先・消えた・できた・置き換えた・ゴミ箱との出入り)。`touchesAny(of:)` の材料。
    var touchedPathSet: Set<PlaceKey> {
        var keys = Set<PlaceKey>()
        for relocation in relocations + replacedIntoTrash + returnedFromTrash {
            keys.insert(PlaceKey(relocation.from))
            keys.insert(PlaceKey(relocation.to))
        }
        for url in removed + created + replaced {
            keys.insert(PlaceKey(url))
        }
        return keys
    }

    /// `bookPaths`(本のパス)のどれかに関わる変更か(2026-09-25 の監査)。関わるのは:
    /// - 本そのもの、またはその祖先が変わった(移った・消えた・置き換えた・できた)
    /// - 本(フォルダの本)の中の項目が変わった(フォルダの更新日時が変わるので、日付順の並びに効く)
    ///
    /// 棚・履歴の「実体があるか」の確かめ直し(全冊のブックマーク解決と stat)を、関わる変更のときだけにするために
    /// 使う。どちらもパスの深さぶんの辞書引きで答える(本の数 × 変わった項目の数の比較はしない)。
    func touchesAny(of bookPaths: Set<String>) -> Bool {
        guard !bookPaths.isEmpty else { return false }
        let touched = touchedPathSet
        guard !touched.isEmpty else { return false }
        let books = Set(bookPaths.map { PlaceKey(path: $0) })
        // 変わった項目の祖先(自分自身を含む)に本がある = 本そのものか、本の中が変わった。
        if touched.contains(where: { $0.isAtOrUnder(anyOf: books) }) { return true }
        // 本の祖先(自分自身を含む)が変わった = 本の入ったフォルダごと移った・消えた。
        return books.contains { $0.isAtOrUnder(anyOf: touched) }
    }

    /// `path`(またはその祖先)がその場所から無くなったか(移った・消えた)。
    func displaces(_ path: String) -> Bool {
        Self.mayAffect(path, displaced: displacedPathSet)
    }

    /// そのフォルダの一覧を読み直す必要があるか: 直下の項目が変わった、直下のフォルダの中身が変わった(そのフォルダの変更日が変わり、
    /// 変更日順の並びも変わる)、またはフォルダ自身か祖先がその場所から無くなった。
    func requiresReload(ofFolderAt path: String) -> Bool {
        let key = PlaceKey(path: path)
        let affected = Set(affectedFolderPaths.map { PlaceKey(path: $0) })
        return affected.contains(key)
            || affected.contains { $0.parent == key }
            || displaces(path)
    }

    private static func path(of url: URL) -> String {
        PlaceKey.trimmingTrailingSlashes(url.path)
    }
}

/// `FileSystemChange` を配る(アプリで 1 つ。`shared`)。
///
/// 出す側はどのスレッドからでも `report` する(`FileItems` は actor)。知らせは**起きた順のまま 1 つにまとめ**、
/// 前に配ったぶんの保存データの付け替えが済んでいれば次のメインの周回で、済んでいなければ済みしだい配る。付け替えは 1 回ごとに
/// 全冊のパスを見るので、1 件ずつ配ると一括リネームの 2,000 件で 80 秒を超え、終わりに 1 回だと途中でアプリが落ちたときに全部が
/// 付け替わらずに残る(2027-01-01 に実測)。操作を終えた側は `flush()` で待たずに配れる。
///
/// **テストは自分の箱を作って渡す**(`FileBrowserState` / `SidePanelBrowserState` は、テストの中では既定で自分だけの箱を持つ)。
/// `shared` を使うと、並んで走る別のテストの操作で一覧が読み直される。
nonisolated final class FileSystemChangeCenter: @unchecked Sendable {
    static let shared = FileSystemChangeCenter()

    /// 保存データの付け替えの列(`BookRecordRelocator.pending` がこれを使う)。次を配る番もここで待つ。
    let relocations = SerialWork(counting: .save)
    private let pending = Mutex(FileSystemChange())
    private let delivery = CoalescedWork()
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
        pending.withLock { $0.merge(change) }
        delivery.schedule(at: .turn(in: relocations)) { self.flush() }
    }

    /// 溜まっている知らせを今すぐ配る(操作を終えた直後。テストもこれで待たずに確かめる)。
    @MainActor
    func flush() {
        let change = pending.withLock { pending in
            defer { pending = FileSystemChange() }
            return pending
        }
        guard !change.isEmpty else { return }
        subject.send(change)
    }
}
