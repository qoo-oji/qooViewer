import Foundation
import ImageIO
import Synchronization

// 文書の窓口(DB 段 10、2026-12-16。docs/06「文書の窓口」、計画 docs/plans/db-stage10-documents-plan-2026-12-16.md)。
//
// コンテナの中に永続化するファイル ―― 丸ごとの文書(規則・下書き・コーパス・スマートライブラリの一覧・置き換えの記録)、
// キャッシュ(ページのサムネイル・ファイルブラウザのサムネイル・ページ一覧・コレクションのタイル)、画像(コレクションの表紙・
// 表紙の元画像)―― の場所と読み書きを、ここに集める。機能が持つのは置き場(`DocumentFolder`)と文書の名前・`DocumentRef`
// だけで、コンテナの URL も `FileManager` の呼び出しも持たない(依頼者 2026-12-07「載せ替えても各機能に影響がないようにしたい」)。
//
// - 置き場の場所は今の場所のまま(名前・`<bundle id>` の段の有無・求められなかったときの倒し方)。場所を変えると利用者の
//   表紙・規則が見えなくなる。
// - 口は呼んだスレッドで動く同期の関数。**呼ぶ側は FileIO の中から呼ぶ**(.claude/rules/concurrency-io-sandbox-localization.md
//   「Blocking file I/O goes through FileIO」)。例外は、どれも以前からメインで同期だった 4 つ:
//   起動時のメインの同期の読み込み(規則・下書き・コーパスと、読めなかったときの写し `keepAside`。段 8 で依頼者が残すと決めた)、起動と終了の全削除の予約の実行(`QooViewerApp.performPendingStoreResetIfNeeded` の `removeAll`・`remove` と `RecordStoreFiles`。ストアを開く前・終了の最後に順に終える)、表紙の分離の一度きりの移行(`CollectionCoverExtractor.migrateShelfCoverSeparationIfNeeded`。段 10 の計画の表 7)、本のキャッシュ 2 つの置き場を最初に作る所(`AppStores.Dependencies.live` が起動の途中のメインで `BookDiskCaches.shared` に初めて触り、`makeDefaultFolder` がフォルダを作る。2026-12-17 に CI の起動の確かめで見つけた)。`saveLatest` だけは窓口が自分で FileIO の上へ出す。
//   例外の 4 つは `DocumentFolder.onMainThread` で包む。包まずにメインで呼ぶと、Debug のアプリ(テストのホストの外)が止まる
//   (2026-12-17。CI の起動の確かめ `scripts/ci/smoke-control-port.py` が Debug のアプリを動かすので、決まりの外れが CI で分かる)。
// - 書庫を読むための一時ファイル・ネットワークの写しなどの一時の作業ファイルは、永続化ではないのでここを通さない
//   (依頼者 2026-12-16「つまり、dbではないんだよね」)。

/// 置き場(コンテナの中のフォルダ 1 つ)。種類ごとの `static` が今の場所を持つ。
nonisolated struct DocumentFolder: Hashable, Sendable {
    /// 置き場のフォルダ。**窓口の中(Services/Persistence/)とテストだけが読む**(使用量の集計 `StorageUsageScanner` と、
    /// テストが使い捨てのフォルダの中を確かめる所)。
    let url: URL

    private init(_ url: URL) {
        self.url = url.standardizedFileURL
    }

    /// テストの使い捨ての置き場。
    init(testRoot: URL) {
        self.init(testRoot)
    }

    static func == (lhs: DocumentFolder, rhs: DocumentFolder) -> Bool { lhs.url.path == rhs.url.path }
    func hash(into hasher: inout Hasher) { hasher.combine(url.path) }

    // MARK: - 置き場(場所は main のときと同じ)

    private static var applicationSupport: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    private static var caches: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private static var bundleID: String { Bundle.main.bundleIdentifier ?? "qooViewer" }

    /// メタデータの規則(settings.json)と、以前の下書き(drafts.json)。求められなければ一時フォルダへ倒す。
    static var metadataRules: DocumentFolder {
        DocumentFolder((applicationSupport ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("qooMeta", isDirectory: true))
    }

    /// メタデータ生成の母体の記録(corpus.json。消えても機能が記録し直す写し)。
    static var metadataCorpus: DocumentFolder? {
        applicationSupport.map { DocumentFolder($0.appendingPathComponent("MetadataCorpus", isDirectory: true)) }
    }

    /// スマートライブラリの前回の一覧(catalog.json)。**Caches には置かない** ―― 空きが足りないと macOS が消し、その回は
    /// 保存した一覧が無いまま探すことになる(ネットワークの対象フォルダでは長く待たされる)。
    static var smartLibrary: DocumentFolder? {
        applicationSupport.map { DocumentFolder($0.appendingPathComponent("SmartLibrary", isDirectory: true)) }
    }

    /// スマートライブラリの一覧の以前の置き場(Caches。2026-09-22 の 1 日だけ)。消すだけ。
    static var smartLibraryLegacyCache: DocumentFolder? {
        caches.map { DocumentFolder($0.appendingPathComponent("SmartLibrary", isDirectory: true)) }
    }

    /// 「置き換える」の退避の記録。テストのホストではプロセスごとの一時フォルダ(テストが実物の記録に触らない)。
    static var fileOperations: DocumentFolder {
        let base = RuntimeEnvironment.isRunningTests
            ? FileManager.default.temporaryDirectory
                .appendingPathComponent("qooViewerTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            : applicationSupport ?? FileManager.default.temporaryDirectory
        return DocumentFolder(base.appendingPathComponent("FileOperations", isDirectory: true))
    }

    /// コレクションの表紙(棚用に縮めた絵)。求められなければ `NSTemporaryDirectory()` へ倒す。
    static var collectionCovers: DocumentFolder { applicationSupportWithBundle("CollectionCovers") }

    /// 利用者が指定した表紙の元画像の複製。
    static var collectionCoverSources: DocumentFolder { applicationSupportWithBundle("CollectionCoverSources") }

    /// コレクションのタイル(作り直せる)。
    static var collectionTiles: DocumentFolder? { cachesWithBundle("CollectionTiles") }

    /// ページのサムネイル(作り直せる)。
    static var pageThumbnails: DocumentFolder? { cachesWithBundle("PageThumbnails") }

    /// ファイルブラウザのサムネイル(作り直せる)。
    static var browserThumbnails: DocumentFolder? { cachesWithBundle("FileBrowserThumbnails") }

    /// ページ一覧(作り直せる)。
    static var pageLists: DocumentFolder? { cachesWithBundle("BookPageLists") }

    /// 全削除(環境設定「リセット」の「すべて」)で消す置き場。並びは以前の `performPendingStoreResetIfNeeded` の既定値と同じ。
    static var resetTargets: [DocumentFolder] {
        [pageThumbnails, pageLists, collectionTiles, browserThumbnails].compactMap { $0 }
            + [collectionCovers, collectionCoverSources, metadataRules]
            + [smartLibrary, metadataCorpus].compactMap { $0 }
    }

    private static func applicationSupportWithBundle(_ name: String) -> DocumentFolder {
        let base = applicationSupport ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return DocumentFolder(base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true))
    }

    private static func cachesWithBundle(_ name: String) -> DocumentFolder? {
        caches.map {
            DocumentFolder($0.appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent(name, isDirectory: true))
        }
    }

    /// 下の置き場(`BookDiskCaches(directory:)` の 2 つの置き場)。
    func subfolder(_ name: String) -> DocumentFolder {
        DocumentFolder(url.appendingPathComponent(name, isDirectory: true))
    }

    // MARK: - 読み書き

    /// 文書の場所。名前は置き場の中の相対の名前(`ab/abcdef.png` のように 1 段下まで)。`..`・空の段・絶対の名前は受けない。
    private func location(_ name: String) -> URL? {
        Self.requireOffMain()
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !name.isEmpty, !name.hasPrefix("/"),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return url.appendingPathComponent(name, isDirectory: false)
    }

    func read(_ name: String, mapped: Bool = false) -> Data? {
        guard let file = location(name) else { return nil }
        return try? Data(contentsOf: file, options: mapped ? .mappedIfSafe : [])
    }

    /// 原子的に書く(読み手は前の中身か書き終えた中身のどちらかしか見ない)。`creatingFolders` が真なら、書く前に親のフォルダを作る
    /// (ページ一覧だけが偽 ―― 外から消されたら作り直さない、以前の書き方のまま)。`.discarded` なら書かずに戻る。
    func write(_ data: Data, as name: String, recording: Recording, creatingFolders: Bool = true) throws {
        guard recording == .kept else { return }
        guard let file = location(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        if creatingFolders {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try data.write(to: file, options: .atomic)
    }

    func remove(_ name: String) {
        guard let file = location(name) else { return }
        try? FileManager.default.removeItem(at: file)  // qoo-allow: COD-126 アプリの置き場の中の文書だけを扱う窓口(利用者のファイルには触れない。docs/06「文書の窓口」)
    }

    /// 置き場のフォルダごと消す。
    func removeAll() {
        Self.requireOffMain()
        try? FileManager.default.removeItem(at: url)  // qoo-allow: COD-126 アプリの置き場の中の文書だけを扱う窓口(利用者のファイルには触れない。docs/06「文書の窓口」)
    }

    /// 置き場のフォルダを作る。
    func create() throws {
        Self.requireOffMain()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func exists(_ name: String) -> Bool {
        guard let file = location(name) else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    /// 置き場の中身。`recursive` が偽なら直下だけ。
    func entries(recursive: Bool = false) -> [DocumentEntry] {
        Self.requireOffMain()
        let keys = Self.entryKeys
        let urls: [URL]
        if recursive {
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return [] }
            urls = enumerator.compactMap { $0 as? URL }
        } else {
            urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))) ?? []
        }
        let root = url.resolvingSymlinksInPath().path + "/"
        return urls.compactMap { item in
            guard let values = try? item.resourceValues(forKeys: keys) else { return nil }
            let path = item.resolvingSymlinksInPath().path
            let name = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : item.lastPathComponent
            return DocumentEntry(name: name, bytes: values.isRegularFile == true ? DiskFootprint.bytes(values) : 0,
                                 modified: values.contentModificationDate, isFolder: values.isDirectory == true)
        }
    }

    private static let entryKeys: Set<URLResourceKey> =
        DiskFootprint.resourceKeys.union([.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey])

    func move(_ name: String, to newName: String) throws {
        guard let from = location(name), let to = location(newName) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: from, to: to)  // qoo-allow: COD-126 アプリの置き場の中の文書だけを扱う窓口(利用者のファイルには触れない。docs/06「文書の窓口」)
    }

    /// 読めなかった文書の写しを隣に `<名前>.unreadable-<日時>.<拡張子>` で残し、その名前を返す。同じ中身の写しが既にあれば
    /// その名前を返して足さない。写せなければ nil(呼ぶ側が上書きを止めるかを決める ―― 規則の保存)。
    /// 規則の settings.json の以前の `keepCopy` の形を、下書きと置き換えの記録にも使う(段 10、表 2 の 2・3)。
    func keepAside(_ name: String) -> String? {
        guard let file = location(name) else { return nil }
        let base = (name as NSString).deletingPathExtension
        let fileExtension = (name as NSString).pathExtension
        let prefix = "\((base as NSString).lastPathComponent).unreadable-"
        let original = try? Data(contentsOf: file)
        let folder = file.deletingLastPathComponent()
        let kept = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
        let directory = (name as NSString).deletingLastPathComponent
        func relative(_ fileName: String) -> String { directory.isEmpty ? fileName : "\(directory)/\(fileName)" }
        if let original, let same = kept.first(where: { (try? Data(contentsOf: $0)) == original }) {
            return relative(same.lastPathComponent)
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let copyName = prefix + stamp + (fileExtension.isEmpty ? "" : ".\(fileExtension)")
        do {
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(copyName, isDirectory: false))
            return relative(copyName)
        } catch {
            return nil
        }
    }

    func setModified(_ name: String, to date: Date) throws {
        guard let file = location(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    /// 最終アクセスの印(更新日時)を付け直す。読むたびに書くとディスクへの書き込みが増えるので、`refreshInterval` より古い
    /// ときだけ付ける(刈り込み `trim` が日時の古いものから捨てる。以前の `DiskCacheAccessStamp`)。
    func touchIfStale(_ name: String, now: Date = Date()) {
        guard let file = location(name) else { return }
        var info = stat()
        if stat(file.path, &info) == 0 {
            let modified = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
            guard now.timeIntervalSince1970 - modified >= Self.accessStampRefreshInterval else { return }
        }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }

    /// 最終アクセスの印を付け直す間隔。
    static let accessStampRefreshInterval: TimeInterval = 60 * 60

    /// 置き場のファイルがディスクの上で確保している量(`DiskFootprint`)。
    func totalBytes(recursive: Bool = true) -> Int {
        Self.requireOffMain()
        let keys: Set<URLResourceKey> = DiskFootprint.resourceKeys.union([.isRegularFileKey])
        let urls: [URL]
        if recursive {
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
            var total = 0
            for case let item as URL in enumerator {
                guard let values = try? item.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
                total += DiskFootprint.bytes(values)
            }
            return total
        }
        urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.reduce(0) { total, item in
            guard let values = try? item.resourceValues(forKeys: keys), values.isRegularFile == true else { return total }
            return total + DiskFootprint.bytes(values)
        }
    }

    /// 上限を超えていたら、日時(最終アクセスの印)の古いものから上限の 8 割まで消す(削除のたびにすぐ上限へ戻らないように)。
    /// 大きさはディスクの上で確保されている量で数える(上限は「ディスクをどれだけ使ってよいか」)。
    func trim(toFit maxTotalBytes: Int, recursive: Bool = true) {
        Self.requireOffMain()
        var files: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        let keys: Set<URLResourceKey> = DiskFootprint.resourceKeys.union([.contentModificationDateKey, .isRegularFileKey])
        func add(_ item: URL) {
            guard let values = try? item.resourceValues(forKeys: keys), values.isRegularFile == true else { return }
            let size = DiskFootprint.bytes(values)
            files.append((item, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        if recursive {
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return }
            for case let item as URL in enumerator { add(item) }
        } else {
            guard let contents = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            else { return }
            contents.forEach(add)
        }
        guard total > maxTotalBytes else { return }
        let target = maxTotalBytes * 8 / 10
        for file in files.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? FileManager.default.removeItem(at: file.url)  // qoo-allow: COD-126 アプリの置き場の中の文書だけを扱う窓口(利用者のファイルには触れない。docs/06「文書の窓口」)
            total -= file.size
        }
    }

    /// 画像として開く(読み込みは ImageIO に任せる ―― 縮めた復号で全体を読まずに済む)。
    func imageSource(_ name: String) -> CGImageSource? {
        guard let file = location(name) else { return nil }
        return CGImageSourceCreateWithURL(file as CFURL, nil)
    }

    // MARK: - メインでの呼び出し

    /// メインで同期に呼んでよい例外の 4 つ(ファイルの先頭のコメント)だけが、口の呼び出しをこれで包む。
    @MainActor
    static func onMainThread<T>(_ body: () throws -> T) rethrows -> T {
        mainThreadAllowance += 1
        defer { mainThreadAllowance -= 1 }
        return try body()
    }

    /// `onMainThread` の中にいるか(入れ子を数える)。
    @MainActor private static var mainThreadAllowance = 0

    /// Debug のアプリだけで確かめる。テストは窓口を直にメインから呼ぶ(DocumentsTests など)ので、テストのホストでは確かめない。
    private static let checksMainThread: Bool = {
        #if DEBUG
        !RuntimeEnvironment.isRunningTests
        #else
        false
        #endif
    }()

    /// 口がメインで、`onMainThread` の外から呼ばれたら止める(Debug のアプリだけ)。
    private static func requireOffMain() {
        guard checksMainThread, Thread.isMainThread else { return }
        let isAllowed = MainActor.assumeIsolated { mainThreadAllowance > 0 }
        assert(isAllowed, "DocumentFolder was used on the main thread outside DocumentFolder.onMainThread (docs/06「文書の窓口」)")
    }

    // MARK: - 最新だけを保存する

    /// 同じ文書の保存は、走っている間に頼まれた**最後の 1 つ**にまとめ、FileIO の上で 1 つずつ `make` を呼んで書く
    /// (以前は規則・コーパス・スマートライブラリの一覧がそれぞれ同じことを持っていた ―― 頼まれるたびに写しを並べると、
    /// ディスクが遅いときに並んだ数だけ写しを持つ。2026-10-25 のリークの点検)。`done` は頼みごとに 1 回、書いた(または書けな
    /// かった)ときに FileIO のスレッドで呼ばれる。後の頼みにまとめられて書かなかった頼みは、そのときに nil で呼ばれる
    /// (保存を待つテストの口 `SmartLibraryCatalog.waitForPendingSaves` が数える)。
    /// `.discarded` なら書かず、`done` をすぐ nil で呼ぶ。
    func saveLatest(_ name: String, recording: Recording, make: @escaping @Sendable () throws -> DocumentSave,
                    done: (@Sendable (Error?) -> Void)? = nil) {
        guard recording == .kept else {
            done?(nil)
            return
        }
        let key = DocumentRef(folder: self, name: name)
        let job = SaveJob(make: make, done: done)
        let (startsNow, dropped) = Self.saving.withLock { table -> (Bool, SaveJob?) in
            if let running = table[key] {
                table[key] = .some(job)
                return (false, running)
            }
            table[key] = .some(nil)
            return (true, nil)
        }
        dropped?.done?(nil)
        guard startsNow else { return }
        FileIO.submit(qos: .utility) {
            var next: SaveJob? = job
            while let current = next {
                current.run(in: self, name: name)
                next = Self.saving.withLock { table -> SaveJob? in
                    guard let waiting = table[key] ?? nil else {
                        table[key] = nil
                        return nil
                    }
                    table[key] = .some(nil)
                    return waiting
                }
            }
        }
    }

    /// 走っている保存と、その後に待っている最新の頼み(`.some(nil)` は走っているが待ちが無い)。
    private static let saving = Mutex<[DocumentRef: SaveJob?]>([:])

    private struct SaveJob: Sendable {
        let make: @Sendable () throws -> DocumentSave
        let done: (@Sendable (Error?) -> Void)?

        func run(in folder: DocumentFolder, name: String) {
            do {
                switch try make() {
                case .write(let data): try folder.write(data, as: name, recording: .kept)  // 記録するかは saveLatest が決めた
                case .remove: folder.remove(name)
                case .keep: break
                }
                done?(nil)
            } catch {
                done?(error)
            }
        }
    }
}

/// 置き場の外の機能へ「どの文書か」を渡す値(表紙の画像の参照 ―― 以前の URL の代わり)と、丸ごとの文書の宣言。
nonisolated struct DocumentRef: Hashable, Sendable {
    let folder: DocumentFolder
    let name: String

    /// メタデータの規則の差分。
    static var metadataRules: DocumentRef { DocumentRef(folder: .metadataRules, name: "settings.json") }
    /// 以前のメタデータの下書き(移行のときだけ読む)。
    static var metadataDrafts: DocumentRef { DocumentRef(folder: .metadataRules, name: "drafts.json") }
    /// メタデータ生成の母体の記録。
    static var metadataCorpus: DocumentRef? { DocumentFolder.metadataCorpus.map { DocumentRef(folder: $0, name: "corpus.json") } }
    /// スマートライブラリの前回の一覧。
    static var smartLibraryCatalog: DocumentRef? {
        DocumentFolder.smartLibrary.map { DocumentRef(folder: $0, name: "catalog.json") }
    }
    /// 「置き換える」の退避の記録。
    static var replaceBackups: DocumentRef { DocumentRef(folder: .fileOperations, name: "replace-backups.json") }

    func read(mapped: Bool = false) -> Data? { folder.read(name, mapped: mapped) }
    func imageSource() -> CGImageSource? { folder.imageSource(name) }
    /// 名前の拡張子(書き出しの zip の中の名前に使う)。
    var fileExtension: String { (name as NSString).pathExtension }
}

/// 置き場の中身 1 つ。
nonisolated struct DocumentEntry: Sendable, Equatable {
    /// 置き場の中の相対の名前。
    let name: String
    /// ディスクの上で確保されている量(フォルダは 0)。
    let bytes: Int
    let modified: Date?
    let isFolder: Bool
}

/// `saveLatest` の中身。
nonisolated enum DocumentSave: Sendable {
    case write(Data)
    /// 文書を消す(スマートライブラリの対象が空になったとき)。
    case remove
    /// 書かない(前の中身と同じ)。
    case keep
}

/// `imageSource` から復号した絵を FileIO の閉包の外へ返す箱(CGImage は作った後は変わらない)。ページのサムネイル・表紙・タイルの
/// 3 つの読み出しが使う。
nonisolated struct DecodedImage: @unchecked Sendable {
    let image: CGImage
}
