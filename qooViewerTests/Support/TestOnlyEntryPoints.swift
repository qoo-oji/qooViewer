import AppKit
import QooMetaKit
import StackNestViewerKit
import SwiftData
import SwiftUI
import Synchronization
@testable import qooViewer

// アプリのコードは使わず、テストだけが使う関数(2026-12-29、利用者の指示でアプリから移した)。非同期の仕事の終わりを待つ口・後始末・
// テストの中だけの差し替え。アプリの側に残るのは、ここから読む状態(`private(set)` か internal)だけ。

extension AppStores {
    /// 張った購読と裏の仕事をすべて畳む。**テストのための口**(アプリの AppStores は終了まで生きる)。InMemoryLibrary.close と
    /// 同じ理由で、deinit に任せず、コンテナを手放す前に呼ぶ(捨てられかけたストアが他のテストの知らせで目を覚まさないように)。
    func releaseResources() {
        fileSystemChangeSubscription = nil
        folderAccessGainedSubscription = nil
        libraryFeatureSubscription = nil
        fileBrowserFeatureSubscription = nil
        smartLibraryFeatureSubscription = nil
        metadataCorpusSubscriptions = []
        folderSettingFollowTask?.cancel()
        folderSettingFollowTask = nil
        folderSettingObservers = []
        collectionStore.foundMoves = nil
        metadataGenerator.stop()
        autoRenameService.stop()
        smartLibraryCatalog.setFeatureEnabled(false)
        collectionAutoFolderScanner.releaseResources()
        collectionCoverExtractor.releaseResources()
        collectionStore.releaseResources()
    }
}

extension CollectionStore {
    /// このストアが張った購読を外す。**テストのための口**(アプリのストアはアプリと同じ寿命。
    /// deinitでは間に合わない ―― 解放がメインスレッド以外で始まると通知の処理と重なり、テストホストごと落ちる。2026-09-06 に実測)。
    func releaseResources() {
        activationObserver = nil
        volumeObservation = nil
        // 走っている実体の確認は捨て、以後は予約も受けない(確認の後ろの仕事が、閉じた後のストアを読みに行かないように。テストで、
        // 閉じた後に終わった確認がコンテナの無い文脈を読んで落ちた)。
        didRelease = true
        existenceTurns.cancelAll()
        // 並べた id の控えも手放す(閉じた後は allItems などが空を返す ―― 読みの入口が `didRelease` を見る)。
        invalidateLookupCaches()
    }
}

extension CollectionAutoFolderScanner {
    /// このオブジェクトが張った購読と監視を外す(**テストのための口**。CollectionStore.
    /// releaseResources と同じ理由・同じ形)。
    func releaseResources() {
        didRelease = true
        recheckTask?.cancel()
        recheckTask = nil
        watcher?.tearDown()
        watcher = nil
        activationObserver = nil
        volumeObservation = nil
    }

    /// 走っている走査と、見送ったファイルの見直し(recheckDelay後の再走査)がすべて終わるまで
    /// 待つ(**テストのための口**。時間ではなく仕事の終わりで待つ。ViewerViewModel.settleと
    /// 同じ考え方)。見直しが次の走査を予約するので、両方が空になるまで繰り返す。
    func settle() async {
        while true {
            await scanTurns.settle()
            guard let task = recheckTask else { return }
            await task.value
        }
    }
}

extension CollectionCoverExtractor {
    /// 購読を外して待ち行列を空にする。**テストのための口**(CollectionStore.releaseResourcesと
    /// 同じ理由)。
    func releaseResources() {
        cancelAll()
        observers = []
        existenceCancellable = nil
    }

    /// 待ち行列が空になり、走っている抽出が終わるまで待つ(**テストのための口**。
    /// ViewerViewModel.settleと同じく、時間ではなく仕事の終わりで待つ)。
    /// 待っている間に積まれたぶんも含めて、静かになるまで繰り返す。
    func waitUntilIdle() async {
        await waitUntilPrepared()
        var awaitedCancelled: Task<Void, Never>?
        while let task = currentTask ?? (lastCancelledTask == awaitedCancelled ? nil : lastCancelledTask) {
            await task.value
            if lastCancelledTask == task { awaitedCancelled = task }
        }
    }

    /// 一度きりの作り直しの判定が終わるまで待つ(**テストのための口**)。
    func settleOneTimeEvaluations() async {
        for evaluation in oneTimeEvaluations { await evaluation.value }
    }
}

nonisolated extension SmartShelfConditions {
    /// その本が条件に合うか。条件が 1 つも無ければ全部が合う(「すべての本」と同じ)。
    func matches(_ book: SmartBook, now: Date = Date()) -> Bool {
        matcher(now: now)(book)
    }
}

extension TypeSelect {
    mutating func match(_ characters: String, names: [String], current: Int?, now: Date = Date()) -> Int? {
        match(characters, count: names.count, current: current, now: now) { names[$0] }
    }
}

extension AutoRenameService {
    /// テストの待ち合わせ用: 予約済みの走査が終わるまで待つ。
    func waitUntilIdle() async {
        var awaitedRecheck: Task<Void, Never>?
        while true {
            await availabilityTurns.settle()
            if let runScheduled { await runScheduled.value; continue }
            if let runTask { await runTask.value; continue }
            if let missingRecheckTask { await missingRecheckTask.value; continue }
            if let availabilityRecheck, !availabilityRecheck.isCancelled, availabilityRecheck != awaitedRecheck {
                await availabilityRecheck.value
                awaitedRecheck = availabilityRecheck
                continue
            }
            break
        }
    }
}

nonisolated extension BookLoader {
    static func observeReferenceRoutingForTesting(under folder: URL, _ probe: @escaping @Sendable (URL) -> Void) {
        routingProbeLock.withLock { routingProbes[PlaceKey(folder)] = probe }
    }

    static func endObservingReferenceRoutingForTesting(under folder: URL) {
        routingProbeLock.withLock { routingProbes[PlaceKey(folder)] = nil }
    }
}

nonisolated extension BookThumbnailer {
    /// 絵を作る。作れなければ nil(画像が無い・読めない・壊れている・実体が手元に無い)。
    ///
    /// - Parameter maxPixelSize: 長辺の上限(画素)。これより小さい画像は拡大しない。
    static func thumbnail(of url: URL, kind: Kind, maxPixelSize: CGFloat, access: borrowing FileAccess) -> CGImage? {
        if case .image(let image) = make(of: url, kind: kind, maxPixelSize: maxPixelSize, access: access) { return image }
        return nil
    }
}

extension FileBrowserThumbnailProvider {
    /// 仕事がすべて終わるまで待つ(**テストのための口**)。リンクの先を解く頼みと、解けて先の仕事を積むまでのセルも含む。
    func waitUntilIdle() async {
        await Task.poll(every: .milliseconds(10)) {
            slots.active == 0 && remoteSlots.active == 0 && queue.isEmpty && aliasResolutionTask == nil && aliasResolutionWaiterCount == 0
        }
    }
}

extension FileBrowserVideoThumbnailWarmer {
    func stop() {
        sweepTask?.cancel()
    }

    /// いまの(止めたものを含む)掃引が降りるまで待つ(**テストのための口**)。
    func awaitCurrentSweep() async {
        await sweepTask?.value
    }
}

nonisolated extension NetworkVolumeReading {
    /// `folder` の下の書庫を「ネットワーク上」とみなす(テスト専用)。終わったら `endTreatingAsRemoteForTesting`。
    static func treatAsRemoteForTesting(_ folder: URL) {
        _ = testLock.withLock { testRemoteFolders.insert(PlaceKey(folder)) }
    }

    static func endTreatingAsRemoteForTesting(_ folder: URL) {
        _ = testLock.withLock { testRemoteFolders.remove(PlaceKey(folder)) }
    }
}

nonisolated extension StagedFileSource {
    /// 取り寄せをやめる。以後、手元に無い部分の読みは失敗する(本を閉じた後など)。
    func stop() {
        lock.withLock {
            stopped = true
            lock.broadcast()
        }
    }
}

nonisolated extension FileAccess {
    /// この起動の一時の場所(`TemporaryFileStore.sessionDirectory`)に、項目の場所を 1 つ払い出す(表 3 の temporaryFile)。項目そのものは
    /// 作らない(書くのは機能 ―― 書庫の取り出し)。持ち主が手放したら消え、終わり損ねても次の起動で片付く。
    /// - Parameter fileExtension: 付ける拡張子(空なら付けない)。
    func temporaryFile(extension fileExtension: String) throws -> TemporaryFile {
        TemporaryFile(url: try TemporaryFileStore.makeFileURL(extension: fileExtension))
    }
}

extension ItemRecords {
    /// テストだけ: 記録の今の値(アプリのコードは使わない)。
    func recordForTesting(_ key: String) -> ItemRecordRow? {
        records.rows(ItemRecordRow.self, where: \.key, equals: PlaceKey(path: key).value).first?.row
    }

    /// テストだけ: 記録を直に書き換える(古い行・マウント順の変化を作るため。アプリのコードは使わない)。
    func updateRecordForTesting(_ key: String, _ change: (inout ItemRecordRow) -> Void) {
        guard let found = records.rows(ItemRecordRow.self, where: \.key, equals: PlaceKey(path: key).value).first else { return }
        records.update(ItemRecordRow.self, id: found.id, recording: .kept, change)
    }
}

extension PageLoader {
    /// 走っている先読みが全部終わるまで待つ(**テストのための口**。フォルダの本のページは FileSystem の上で読むので、`Task.yield()` を
    /// 何回か回すだけでは終わりを待てない ―― 2026-10-11 の規約監査)。待つ間に始まった先読みも待つ。
    func waitForPrefetches() async {
        while !prefetchTasks.isEmpty {
            let tasks = prefetchTasks.values.map(\.task)
            for task in tasks { await task.value }
        }
    }

    /// テスト用: デコードの枠を、空いているぶんすべて塞ぐ(塞いだ数を返す)。待ち行列の順序を、デコードの速さに頼らずに見るため。
    func occupyDecodeSlotsForTesting() -> Int {
        var occupied = 0
        while decodeSlots.takeIfFree() { occupied += 1 }
        return occupied
    }

    /// テスト用: `occupyDecodeSlotsForTesting` で塞いだ枠を返す。
    func releaseOccupiedDecodeSlotsForTesting(_ count: Int) {
        for _ in 0..<count { decodeSlots.release() }
    }
}

nonisolated extension StackNestRequestGate {
    /// いま使っている数(試験用)。
    func inUseCount(_ lane: Lane) -> Int {
        slots.withLock { lane == .background ? $0.activeInBackground : $0.active - $0.activeInBackground }
    }

    /// 待っている数(試験用)。
    func waiterCount(_ lane: Lane) -> Int {
        slots.withLock { lane == .background ? $0.waiterCounts.background : $0.waiterCounts.display }
    }
}

nonisolated extension StackNestSessions {
    /// `folder` の下の参照ファイルから作るセッションに、`configuration`(部品の `StackNestStubServer.configuration()`)を使う。
    /// フォルダごとの登録なので、並行して走るほかの試験には効かない。**必ず `endUsingConfigurationForTesting(under:)` で外す。**
    func useConfigurationForTesting(_ configuration: StackNestBookSession.Configuration, under folder: URL) {
        lock.withLock { testConfigurations[PlaceKey.trimmingTrailingSlashes(folder.path)] = configuration }
    }

    func endUsingConfigurationForTesting(under folder: URL) {
        lock.withLock { testConfigurations[PlaceKey.trimmingTrailingSlashes(folder.path)] = nil }
    }

    /// `ticket` の本の渡し直しを、`configuration`(部品の `StackNestStubServer.reopenConfiguration()`)で頼む。nil で外す。
    /// 券は見立てごとに違うので、並行して走るほかの試験には効かない。
    func useReopenConfigurationForTesting(_ configuration: StackNestReopener.Configuration?, for ticket: StackNestReopenTicket) {
        lock.withLock { testReopenConfigurations[ticket] = configuration }
    }
}

extension TemporaryCopyRegistry {
    /// 持ち主の数(テストのための口)。
    func ownerCountForTesting(_ key: String) -> Int { ownerCounts[key] ?? 0 }
}

extension BookLayoutEditorViewModel {
    /// 読み込み済みの本から行を組む。**テストのための口**で、通常の経路は上の`load()`。
    ///
    /// `load()` はディスクキャッシュを読み、その先の `BookLoader.load(from:)` はそこへ書き戻す。`load()` を通すテストは
    /// init の `diskCaches` に一時フォルダのものを渡す(2026-10-11)。こちらは本を自分で用意したいテストのためのもので、
    /// 行の組み立てと `PageLoader` の用意は `load()` と同じ。
    ///
    /// - Parameter usesDiskCaches: `PageLoader` が共有のディスクキャッシュ(サムネイル・
    ///   ページ寸法)を使うか。既定はこれまでどおり使う。
    func load(book loaded: MangaBook, usesDiskCaches: Bool = true) {
        reloadLastShownReadingDirection()
        book = loaded
        startPageLoader(for: loaded, usesDiskCaches: usesDiskCaches, title: usesDiskCaches ? loaded.title : nil)
        rebuildRows(from: Self.descriptors(of: loaded))
        loadState = .loaded
    }
}

extension BookMetadataStore {
    /// メタデータを登録(既に登録済みなら上書き)する。
    ///
    /// 4項目すべてが空の内容で登録しようとした場合は、行を作らず(既にあれば削除して)
    /// 未登録状態へ戻す。「登録済みだが中身が何も無い」行は、一覧の色分け上は登録済みに
    /// 見えるのに実際には何の情報も持たないという分かりにくい状態になるため。
    ///
    /// - Parameter anchors: 分かる場合は本の場所の手がかり(セキュリティスコープ付きブックマークとファイルノード識別子)。
    ///   **メインの外で作ってから渡す**(`BookRowAnchors.gather` / `MangaBook.recordAnchors`。2026-10-11 の規約監査 ―― 以前は
    ///   本の URL を受け取り、ここでメインで作っていた)。一覧から登録する場合など、手元に無い場合はnilでよい。
    @discardableResult
    func upsert(bookID: String, values: BookMetadataValues, anchors: BookRowAnchors? = nil,
                fieldsVersion: Int = BookMetadataRow.currentFieldsVersion, recording: Recording) -> BookMetadataRow? {
        switch applyUpsert(bookID: bookID, values: values, anchors: anchors, fieldsVersion: fieldsVersion, recording: recording) {
        case .updated(let metadata):
            notifyChanged(bookID: bookID)
            return metadata
        case .removed:
            notifyChanged(bookID: bookID)
            return nil
        case .noChange:
            return nil
        }
    }

    /// 従来の 4 つの欄だけを登録する入り口(EPUB/PDF/ComicInfo からの取り込みなど、4 つの欄しか持たない経路)。
    /// **ほかの欄(ジャンル・原作・2 人目以降の著者など)は、既にある行の値を保つ**(4 つの欄の取り込みで消さない)。
    ///
    /// `volumeSort` は巻数(並べ替え用)。EPUB/PDF/ComicInfo からの取り込みは、ファイルに書かれた巻数が
    /// 「シリーズの中の位置」の数なので、それを渡す(書き出しは並べ替え用の数を書くため、書き出したファイルを
    /// 読み込み直したときに並べ替え用の数として戻す。BookMetadataRow.exportableVolumeSort)。nil なら、巻数が
    /// 変わったときに捨てるだけ。
    @discardableResult
    func upsert(
        bookID: String,
        author: String,
        title: String,
        series: String,
        seriesIndex: String,
        volumeSort: Double? = nil,
        anchors: BookRowAnchors? = nil,
        recording: Recording
    ) -> BookMetadataRow? {
        // 4 つの欄だけの登録は、以前の版の欄の登録と同じ扱い(空の欄を埋めるかを、メタデータの編集ウインドウで尋ねる)。
        // 既にいまの版の行なら、その版のまま。
        // 4 つの欄を、既にある行のほかの欄に重ねたもの。
        var values = metadata(forBookID: bookID)?.values ?? BookMetadataValues()
        var authors = values.authors
        if let author = author.nonBlank {
            if authors.first != author { authors = [author] + authors.dropFirst() }
        } else {
            authors = []
        }
        values.authors = authors
        values.title = title
        values.series = series
        if values.volume != seriesIndex.trimmed { values.volumeSort = nil }
        values.volume = seriesIndex
        if let volumeSort { values.volumeSort = volumeSort }
        let mergedLegacyValues = values
        return upsert(bookID: bookID, values: mergedLegacyValues,
               anchors: anchors, fieldsVersion: metadata(forBookID: bookID)?.fieldsVersion ?? 0, recording: recording)
    }
}

extension FileBrowserOperations {
    /// 走っている(または待っている)操作が全部終わるまで待つ。**テストのための口。**
    func settle() async {
        while let task = queueTail {
            await task.value
            if queueTail == task { return }
        }
    }
}

extension FileBrowserState {
    /// リンクの先を解き終わるまで待つ(**テストのための口**)。
    func waitForLinkTargets() async {
        await linkTargetsTask?.value
    }

    /// 見えていることにする(FSEvents は張らない)。**テストのための口** ―― アプリ自身の変更の知らせ(`handleFileSystemChange`)だけで
    /// 読み直すことを確かめる。
    func makeVisibleWithoutWatching() {
        isVisible = true
    }
}

extension RecentFilesStore {
    /// 頼まれた記録がすべて書き終わるまで待つ。**テストのための口**(本を開き終えた直後に履歴を確かめるテストが、裏で書いている
    /// 記録を待つ)。通常の経路からは呼ばない。
    func waitForPendingRecords() async {
        while let task = pendingRecord {
            await task.value
            if pendingRecord == task { return }
        }
    }
}

extension SidePanelBrowserState {
    /// 読み込みが(消えたフォルダからの退避による読み直しを含めて)片付くまで待つ。**テストのための口。**
    func settle() async {
        while let task = reloadTask {
            await task.value
            if reloadTask == task { break }
        }
        // 規則 2 の下調べ(reload)も待つ。
        while let task = chapterProbeTask {
            await task.value
            if chapterProbeTask == task { return }
        }
    }
}

extension SmartLibraryCatalog {
    /// 頼まれた保存がすべて終わるまで待つ(**テストのための口**)。窓口の `saveLatest` は頼みごとに 1 回 `done` を呼ぶ(後の頼みに
    /// まとめられた頼みも)ので、その数が 0 になれば足りる。「書かなかったこと」も、集め直しが一覧を出した時点で保存を頼むかは
    /// 決まっているので、これを待てば時間で待たずに確かめられる。
    func waitForPendingSaves() async {
        guard pendingSaves > 0 else { return }
        await saveWaiters.wait()
    }

    /// 索引を使わずに全冊を読んで組み立てる(テストの口。結果は `rebuild` と同じ)。
    nonisolated static func assemble(snapshot: Snapshot, scan: SmartLibraryScanner.Result, rules: CompiledRules) -> [SmartBook] {
        let inputs = MetadataGenerator.inputs(for: scan.books.map(\.path), records: snapshot.records, reusing: [:], rules: rules)
        let set = proposeSync(inputs.ordered, rules: rules, dictionaries: MetadataRulesStore.dictionaries)
        let proposals = Dictionary(set.proposals.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        return assemble(snapshot: snapshot, scan: scan, proposals: proposals)
    }
}

extension ViewerViewModel {
    /// 本を開いた直後に投げたTask(最初の表示・本全体の横長判定・自動レイアウト・ファイル側の
    /// 取り込み)と、ページ送り/再読込のTaskを待ち合わせる。**テストのための口**で、通常の
    /// 経路からは呼ばない。
    ///
    /// 時間で待つ(`Task.sleep`)テストは、並行して走るテストが増えると壊れる(段階 2 の実測。
    /// docs/13 参照)。完了の合図は処理そのものから出す、というのがこの口の趣旨。
    ///
    /// 待っている間に新しいTaskが積まれる(表示 → 取り込み → 再読込)ため、積まれなくなるまで
    /// 繰り返す。回数に上限を設けてあるのは、何かが延々とTaskを積み続けてもテストが止まらない
    /// ようにするため。
    func settle() async {
        var awaited = 0
        for _ in 0..<32 {
            let pending = startupTasks.dropFirst(awaited)
            awaited += pending.count
            let flip = pageFlipTask
            // レイアウト変更通知のデバウンス(約1フレーム)は、時間で待つのではなくTaskの完了を待つ。
            // 終わるとreloadLayoutDataが描き直しのTask(redrawTasks)を積むので、そちらより先に待つ。
            let debounce = layoutReloadDebounceTask
            // reloadTaskは終わってもnilに戻らない(「前のを止める」ためだけのハンドル)ので、
            // 待ち終えたかどうかは表示の世代(loadGeneration)が進んだかどうかで見る。
            let generationBefore = loadGeneration
            await flip?.value
            await debounce?.value
            await reloadTask?.value
            for task in pending { await task.value }
            let redraws = Array(redrawTasks.values)
            for task in redraws { await task.value }
            if pending.isEmpty, flip == nil, debounce == nil, redraws.isEmpty, startupTasks.count <= awaited,
               pageFlipTask == nil, layoutReloadDebounceTask == nil, redrawTasks.isEmpty,
               loadGeneration == generationBefore {
                return
            }
        }
    }
}

extension MetadataEditorModel {
    /// 走っている実在の確かめがすべて終わるまで待つ(テスト用)。
    func waitForExistenceChecks() async {
        while let task = existenceTasks.values.first {
            await task.value
        }
    }
}

extension MetadataWorkspace {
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
}

extension WindowSheet {
    /// `begin(_:for:completion:)`の async 版。
    static func run(_ panel: NSSavePanel, for window: NSWindow? = nil) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            begin(panel, for: window) { continuation.resume(returning: $0) }
        }
    }
}

extension Records {
    /// テストだけが使う: 実行者の上で、窓口と同じコンテキストを渡す(テストが SwiftData のモデルを直に組み・読むため。別のコンテキストで
    /// 読むと、そのコンテキストが前に読んだモデルの古い値を返しうる)。アプリのコードからは呼ばない(台帳で確かめる)。
    func withStoreContextForTesting<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try executor.withContext(body)
    }
}

nonisolated extension RecordExecutor {
    /// テストだけが使う: このキューの上でコンテキストを渡す(`Records.withStoreContextForTesting`)。
    func withContext<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try queue.sync { try body(context) }
    }
}

extension MetadataGenerator {
    func stop() {
        subscriptions = []
        scheduled?.cancel()
        scheduled = nil
    }
}
