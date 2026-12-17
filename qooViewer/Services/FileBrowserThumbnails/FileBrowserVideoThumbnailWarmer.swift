import Combine
import Foundation

/// ファイルブラウザの「よく使う項目」の中(サブフォルダも全部)にある**動画の絵を、起動している間に裏で先に作っておく**
/// (改善要望7 段階 7b、2026-09-14。qooLibrary の `BackgroundThumbnailWarmer` を写したもの)。アプリで 1 つ(AppStores)。
///
/// 動画の絵は QuickLook に頼むので 1 本あたりが本より重く、アイコン表示を開いてから作ると並ぶまで待たされる。
/// 作ったものは提供役(FileBrowserThumbnailProvider)と同じディスクキャッシュに入り、セルはそれを読むだけになる。
///
/// ■ いつ動くか
/// 起動時、よく使う項目が変わったとき、環境設定「動画のサムネイルを生成」かディスクキャッシュを ON にしたとき
/// (`update(roots:isEnabled:)`。合図が続けて来ても 2 秒待ってから 1 回だけ回る)。どちらかを OFF にしたら止める。
/// ディスクキャッシュが OFF だと作っても捨てるだけなので動かない。起動している間だけ(常駐はしない)。
/// 回っている間に増えた動画は、次に回るまで(またはアイコン表示で見えるまで)作らない。
///
/// ■ 控えめに
/// **1 本ずつ**・`.background` の Task・借りるスレッドは `.utility`。アイコン表示の頼み(同時 4 件)とは別に走り、
/// 同時に使うのは最大 1 本ぶん。作り済み(ディスクキャッシュにある)ものは JPEG を読まずに飛ばす。
///
/// ■ 形式ごとに諦める(この起動の間だけ)
/// 同じ拡張子が **1 度も成功しないまま 3 回失敗**したら、その拡張子はこの起動では試さない(作れる QuickLook 拡張が
/// 無い mkv が数百本並んでいても、1 本 8 秒の待ちを繰り返さない)。**覚えておかない** ―― 拡張があるかを尋ねる公開 API は
/// 無いので、「次の起動でまた試す」ことが「拡張を入れたら出るようになる」のいちばん確かな形になる(qooLibrary と同じ判断)。
///
/// ■ 辿らないところ
/// - ネットワーク越しのボリューム(ファイルを丸ごと読むので、共有への読み取りがいちばん増える)。よく使う項目そのものが
///   そうなら丸ごと、途中にマウントされたボリュームがあればその下
/// - TCC の保護下の場所(ホームを登録していても「デスクトップ」「書類」の中は読まない ―― 利用者が入ってもいないのに
///   許可のダイアログが出る)。**よく使う項目そのものが保護下の場所の中にあれば、同じ場所の中は辿る**(許可は済んでいる)
/// - 隠しファイル・隠しフォルダ(`~/Library` を含む)・パッケージの中・記号リンクの先
/// - 実体が手元に無いファイル・フォルダ(頼まれていないダウンロードを起こさない。失敗としても数えない)
///
/// ■ ディスクキャッシュの取り分
/// 1 回の掃引で書くのは、上限の半分から使用量を引いた残りまで(`FileBrowserThumbnailDiskCache.bytesAvailableForWarming`。2026-09-14 の
/// 2 回目の監査 22)。上限を超える量の動画があっても、刈り込みと作り直しを起動のたびに繰り返さない。
@MainActor
final class FileBrowserVideoThumbnailWarmer {
    /// 同じ拡張子で、1 度も成功しないまま何回失敗したら諦めるか。
    nonisolated static let formatFailureThreshold = 3
    nonisolated static let restartDebounce: Duration = .seconds(2)

    /// 1 回の掃引に要るもの。掃引はメインアクターの外で走るので、Sendable な値で渡す。
    nonisolated struct Dependencies: Sendable {
        let diskCache: FileBrowserThumbnailDiskCache
        let loader: any VideoThumbnailLoading
        let isRemote: @Sendable (URL) -> Bool
        let isDataless: @Sendable (URL) -> Bool
        let protectedPrefixes: [String]
        let formatFailureThreshold: Int

        static func live(diskCache: FileBrowserThumbnailDiskCache = .shared) -> Dependencies {
            let mounts = RecentMountTable()
            return Dependencies(
                diskCache: diskCache,
                loader: CompositeVideoThumbnailLoader(),
                // フォルダごとに呼ばれるので、マウント表は 1 秒に 1 回だけ写し直す(2026-09-14 の 2 回目の監査 23。以前はフォルダごとに
                // `getmntinfo_r_np` で写し直していた)。
                isRemote: { mounts.current().traits(of: $0).mayStall },
                isDataless: { VideoThumbnailer.isDataless($0) },
                protectedPrefixes: DirectoryProbe.protectedPrefixes,
                formatFailureThreshold: FileBrowserVideoThumbnailWarmer.formatFailureThreshold
            )
        }
    }

    /// 少し前に写したマウント表(`live` の `isRemote`)。
    nonisolated final class RecentMountTable: @unchecked Sendable {
        private let lock = NSLock()
        private var table: VolumeTable?
        private var takenAt = ContinuousClock.now

        func current() -> VolumeTable {
            lock.lock()
            defer { lock.unlock() }
            if let table, ContinuousClock.now - takenAt < .seconds(1) { return table }
            let fresh = FileSystem.volumes()
            table = fresh
            takenAt = .now
            return fresh
        }
    }

    /// 1 回の掃引の結果(**テストのための口**。ログにも使う)。
    nonisolated struct SweepReport: Sendable, Equatable {
        var generated: [URL] = []
        var failed: [URL] = []
        var skippedExtensions: Set<String> = []
        /// ディスクキャッシュの先読み役の取り分(`FileBrowserThumbnailDiskCache.bytesAvailableForWarming`)を使い切って止めた。
        var stoppedForCacheBudget = false
    }

    private let dependencies: Dependencies
    private let debounce: Duration
    private var roots: [URL] = []
    private var isEnabled = false
    private var sweepTask: Task<Void, Never>?
    private(set) var lastReport: SweepReport?
    private var subscription: AnyCancellable?

    init(dependencies: Dependencies, debounce: Duration = FileBrowserVideoThumbnailWarmer.restartDebounce) {
        self.dependencies = dependencies
        self.debounce = debounce
    }

    /// よく使う項目と環境設定の変化を受け取って動かす(AppStores が 1 度だけ呼ぶ)。
    /// **テストの中の実物のアプリでは呼ばない**(開発機の本物のよく使う項目を読み、本物のキャッシュに書いてしまう)。
    func connect(favorites: FavoriteLocationStore, preferences: AppPreferences) {
        // ファイルブラウザ機能そのものがOFF(環境設定「ファイルブラウザを有効にする」)なら作らない ―― 見せる画面が無い。
        subscription = favorites.$items
            .combineLatest(
                preferences.$fileBrowserVideoThumbnailsEnabled, preferences.$fileBrowserThumbnailCacheEnabled,
                preferences.$fileBrowserFeatureEnabled
            )
            .sink { [weak self] items, videoEnabled, cacheEnabled, featureEnabled in
                MainActor.assumeIsolated {
                    self?.update(roots: items.map(\.url), isEnabled: videoEnabled && cacheEnabled && featureEnabled)
                }
            }
    }

    /// 対象と ON/OFF を渡す。変わっていなければ何もしない。変わっていれば止めて、ON なら(待ってから)回し直す。
    func update(roots newRoots: [URL], isEnabled newIsEnabled: Bool) {
        guard newRoots != roots || newIsEnabled != isEnabled || sweepTask == nil else { return }
        roots = newRoots
        isEnabled = newIsEnabled
        restart()
    }

    /// 回し直す(走っている掃引は止める)。
    func restart() {
        sweepTask?.cancel()
        guard isEnabled, !roots.isEmpty else {
            sweepTask = nil
            return
        }
        let roots = self.roots
        let dependencies = self.dependencies
        let debounce = self.debounce
        sweepTask = Task(priority: .background) { [weak self] in
            if debounce > .zero {
                try? await Task.sleep(for: debounce)
            }
            guard !Task.isCancelled else { return }
            let report = await Self.sweep(roots: roots, dependencies: dependencies)
            guard !Task.isCancelled else { return }
            self?.lastReport = report
        }
    }

    func stop() {
        sweepTask?.cancel()
    }

    /// いまの(止めたものを含む)掃引が降りるまで待つ(**テストのための口**)。
    func awaitCurrentSweep() async {
        await sweepTask?.value
    }

    // MARK: - 掃引(メインアクターの外)

    @concurrent nonisolated static func sweep(roots: [URL], dependencies: Dependencies) async -> SweepReport {
        var report = SweepReport()
        var failuresByExtension: [String: Int] = [:]
        var succeededExtensions: Set<String> = []
        // よく使う項目が入れ子になっていても 1 本を 2 回見ない。
        var seen: Set<String> = []
        // この掃引で書いてよい量(上限の半分まで。刈り込みとの追いかけっこをしない)。
        var budget = await dependencies.diskCache.bytesAvailableForWarming()
        // シークレットフォルダの一覧は FileSystem に入る前に読む(テストの一覧 ―― タスクの値 ―― は FileSystem の中へ届かない)。
        let secretFolders = SecretFolderStore.currentAppWideMatcher

        for root in roots {
            if Task.isCancelled { return report }
            if dependencies.isRemote(root) { continue }
            let prefixes = dependencies.protectedPrefixes
            let isRemote = dependencies.isRemote
            let videos = await FileSystem.run(urgency: .soon) { _ in
                videoFiles(under: root, protectedPrefixes: prefixes, isRemote: isRemote, secretFolders: secretFolders)
            }
            // マウント表は場所ごとに 1 回だけ読む(2026-09-14 の監査。以前は動画 1 本ごとに `getmntinfo_r_np` で写し直していた)。
            let mountTable = FileSystem.volumes()
            for video in videos {
                if Task.isCancelled { return report }
                guard seen.insert(video.path).inserted else { continue }
                let ext = video.pathExtension.lowercased()
                if report.skippedExtensions.contains(ext) { continue }
                let isDataless = dependencies.isDataless
                let (key, dataless) = await FileSystem.run(urgency: .soon) { _ in
                    (FileBrowserThumbnailKey.ofVideo(video, mountTable: mountTable), isDataless(video))
                }
                // 追い出されたファイルは、失敗としても数えない(数えると形式ごとの諦めを誤って引き起こす)。
                guard !dataless, let key else { continue }
                if await dependencies.diskCache.contains(key) { continue }
                // 途中でディスクキャッシュが OFF になったら、作っても捨てるだけなのでやめる。
                guard await dependencies.diskCache.isEnabled else { return report }
                guard budget > 0 else {
                    report.stoppedForCacheBudget = true
                    return report
                }

                if let jpeg = await FileBrowserThumbnailProvider.videoThumbnailJPEG(of: video, loader: dependencies.loader) {
                    // 書く瞬間の判定で(列挙はシークレットフォルダへ入らないが、作っている間に足されうる ―― 要求 Q38)。
                    await dependencies.diskCache.store(
                        jpeg, for: key, recording: Recording.of(bookID: video.path, leavesNoRecord: false)
                    )
                    budget -= jpeg.count
                    report.generated.append(video)
                    succeededExtensions.insert(ext)
                } else {
                    report.failed.append(video)
                    failuresByExtension[ext, default: 0] += 1
                    if !succeededExtensions.contains(ext),
                       failuresByExtension[ext, default: 0] >= dependencies.formatFailureThreshold {
                        report.skippedExtensions.insert(ext)
                    }
                }
            }
        }
        return report
    }

    /// `root` の下の動画ファイル(並びはパスの自然順)。**ブロッキングするので FileSystem の上で呼ぶ。**
    /// 辿らないところは型コメント。
    /// - Parameter secretFolders: シークレットフォルダ(`SecretFolderStore.currentAppWideMatcher` を FileSystem の外で読んだもの)。
    nonisolated static func videoFiles(
        under root: URL, protectedPrefixes: [String], isRemote: (URL) -> Bool, secretFolders: SecretFolderStore.Matcher
    ) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey]
        // シークレットフォルダ(SecretFolderStore)の中の動画は先に作らない(絵がディスクに残る。2026-10-03、利用者の決定)。
        guard !secretFolders.contains(path: root.path) else { return [] }
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        let rootPrefix = DirectoryProbe.protectedPrefix(containing: root, prefixes: protectedPrefixes)
        // 拡張子ごとの判定(UTType の問い合わせ)を 1 回にする。
        var isVideoByExtension: [String: Bool] = [:]
        var results: [URL] = []
        for case let url as URL in enumerator {
            if Cancellation.isRequestedInCurrentScope { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                let prefix = DirectoryProbe.protectedPrefix(containing: url, prefixes: protectedPrefixes)
                // 実体が手元に無いフォルダ(iCloud などに追い出された)にも入らない ―― 中を列挙すると一覧を落としてくる
                // (2026-09-14 の 2 回目の監査 23)。
                if (prefix != nil && prefix != rootPrefix) || DatalessFiles.isDataless(url) || isRemote(url)
                    || secretFolders.contains(path: url.path) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            let isVideo = isVideoByExtension[ext] ?? {
                let answer = VideoThumbnailer.isVideoFile(url.lastPathComponent)
                isVideoByExtension[ext] = answer
                return answer
            }()
            if isVideo { results.append(url) }
        }
        results.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return results
    }
}
