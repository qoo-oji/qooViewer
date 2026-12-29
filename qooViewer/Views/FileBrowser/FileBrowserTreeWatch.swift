import Foundation

/// ツリーの開いている行のフォルダの見張り(`FileBrowserTreeView` の型コメント「外での変更」)。見張るフォルダを決め、FSEvents の知らせを
/// 行のパスへ読み替えて渡す。行そのものには触らない(開いている行を聞き、読み直す行を渡すだけ)。
@MainActor
final class FileBrowserTreeWatch {
    /// 開いている(子を読む)ローカルの行のパスと、そのうち根の行のパス。
    private let openRows: (VolumeTable) -> (rows: [String], roots: [String])
    /// 変わった行の id と、配下をすべて読み直す行の id。
    private let onChange: (_ ids: Set<String>, _ subtrees: [String]) -> Void
    private var watcher: FolderWatch?
    private let updateRequest = CoalescedWork()
    /// 見張るフォルダと、知らせのパスを行のパスへ読み替える表(`FileBrowserTreeWatchPlan`)。
    private var watchPlan = FileBrowserTreeWatchPlan.empty
    /// 開いている根の行の書き方(根の行のパス → 書き方。`setNeedsUpdate`)。
    private var rootSpellings: [String: FileBrowserTreeWatchPlan.RootSpellings] = [:]
    /// いま FileSystem の上で書き方を調べている根の行のパス。
    private var rootsBeingResolved: Set<String> = []
    /// 書き方を調べたときのマウント表(マウント先の並び)。変わったら調べ直す。
    private var rootSpellingsMountPoints: [String] = []
    /// 覚えた書き方を捨てた回数(捨てる前に始めた調べの結果を据えない)。
    private var rootSpellingsGeneration = 0

    init(
        openRows: @escaping (VolumeTable) -> (rows: [String], roots: [String]),
        onChange: @escaping (_ ids: Set<String>, _ subtrees: [String]) -> Void
    ) {
        self.openRows = openRows
        self.onChange = onChange
    }

    func start() {
        watcher = FileSystem.makeFolderWatch(onEvents: { [weak self] events in
            // ファイルの書き換えだけの知らせでは読み直さない(ツリーにはフォルダしか出ないので何も変わらない。
            // `FolderEvent.isFileModificationOnly`。2026-10-05 の効率の監査 B13)。
            let events = events.filter { !$0.isFileModificationOnly }
            guard !events.isEmpty else { return }
            // FSEvents 自身のキューから呼ばれる(FolderWatch.init のコメント)。
            Task { @MainActor [weak self] in
                // FSEvents が知らせたパス(ファイル単位)の親と、そのもの(フォルダ自身の中身の変化)の行を読み直す。知らせのパスは
                // 記号リンクを解いた書き方なので、リンクを含む根の下の行の書き方へも読み替えて当てる(`FileBrowserTreeWatchPlan`)。
                // **あふれた知らせ**(`mustScanSubdirectories`。個別の変更が省かれている)は、そのパスの配下の開いている行を全部読み直す
                // (右ペインの `eventsRequireReload` と同じ扱い。以前はそのパスと親の行しか読み直さなかった)。
                if let self {
                    var ids = Set<String>()
                    var subtrees: [String] = []
                    for event in events {
                        // **URL を作らずに文字列で親を求める**(2026-09-14 の 2 回目の監査 17)。`URL(fileURLWithPath:)` は `isDirectory:` を
                        // 渡さないとパスを stat するので、ダウンロードが続くフォルダでは FSEvents のパスごとにメインの上で stat が走っていた。
                        // 行の id は末尾の / を持たないパス(FileBrowserState.id(for:))なので、揃えて比べられる。
                        let path = PlaceKey.trimmingTrailingSlashes(event.path)
                        for spelling in watchPlan.rowPaths(forEventPath: path) {
                            ids.insert(spelling)
                            ids.insert((spelling as NSString).deletingLastPathComponent)
                            if event.mustScanSubdirectories { subtrees.append(spelling) }
                        }
                    }
                    onChange(ids, subtrees)
                }
            }
        })
    }

    func stop() {
        watcher?.tearDown()
        watcher = nil
    }

    /// 開いている行が変わったら、見張るフォルダを入れ替える。開閉が続いても 1 回にまとめる(次のランループで)。
    ///
    /// 根の行の書き方(記号リンクを解いたパス。`FileBrowserTreeWatchPlan`)は**根ごとに 1 回だけ** FileSystem の上で調べて覚える
    /// (2026-10-10 の監査の 1)。ここは行の子を読み終えるたび・右ペインの一覧を取り込むたびに呼ばれるので、以前は呼ばれるたびに
    /// すべての根を解き直していた ―― 何も変わらない回にもスレッドを起こし、リンクの先が応答しない共有なら 1 回 30 秒塞がった
    /// スレッドが積もった。覚えた書き方は、根をたたんだとき(開き直せば調べ直す)とマウント表が変わったときに捨てる。
    /// 調べている最中の根の配下の行は、調べ終えるまで見張らない(調べ終えたらもう一度ここを通る)。
    func setNeedsUpdate() {
        updateRequest.schedule { [weak self] in
            guard let self, let watcher = self.watcher else { return }
            let mounts = FileSystem.volumes()
            let mountPoints = mounts.all.map(\.rootPath)
            if mountPoints != self.rootSpellingsMountPoints {
                // マウントされた・外れた共有の上へリンクが向くようになったかもしれない。調べ直す(調べている最中の結果も捨てる)。
                self.rootSpellingsMountPoints = mountPoints
                self.rootSpellings = [:]
                self.rootSpellingsGeneration &+= 1
                self.rootsBeingResolved = []
            }
            let (rows, rootPaths) = self.openRows(mounts)
            let openRoots = Set(rootPaths)
            self.rootSpellings = self.rootSpellings.filter { openRoots.contains($0.key) }
            let unknown = rootPaths.filter { self.rootSpellings[$0] == nil && !self.rootsBeingResolved.contains($0) }
            if !unknown.isEmpty {
                // 根の書き方を FileSystem の上で調べ、覚えてから見張りを作り直す(`setNeedsUpdate`)。同じ根を重ねて調べない。
                self.rootsBeingResolved.formUnion(unknown)
                let generation = self.rootSpellingsGeneration
                Task { @MainActor [weak self] in
                    let resolved = await FileSystem.each(unknown, at: \.self, urgency: .soon) {
                        FileBrowserTreeWatchPlan.RootSpellings.make(rowPath: $0, mountTable: mounts, access: $1)
                    }.compactMap(\.self)
                    guard let self, self.rootSpellingsGeneration == generation else { return }
                    self.rootsBeingResolved.subtract(unknown)
                    for spellings in resolved { self.rootSpellings[spellings.rowPath] = spellings }
                    // 応答しなかった根は、次の変化のときに調べ直す(すぐに頼むと繰り返し続ける)。
                    if !resolved.isEmpty { self.setNeedsUpdate() }
                }
            }
            let plan = FileBrowserTreeWatchPlan.make(
                rows: rows, roots: rootPaths.compactMap { self.rootSpellings[$0] },
                pendingRoots: openRoots.subtracting(self.rootSpellings.keys), mountTable: mounts
            )
            self.watchPlan = plan
            await watcher.watch(plan.watchedPaths)
        }
    }
}
