import Foundation

// 事前検査と進捗の部品(改善要望7 段階 2、2026-09-13。qooLibrary の ProgressTracker / PathLimits /
// VolumeCapacity / NameLengthLimit / MoveVerification を 1 ファイルに写したもの)。
// どれも FileSystem のスレッドの上で同期に呼ぶ。

/// これから置くものの大きさと名前(`FileOperationPreflight.checkBeforePlacing`)。分からない値は nil(確かめない)。
nonisolated struct PlaceLoad: Sendable {
    let folder: URL
    /// 書くバイト数。
    var bytes: Int64?
    /// いちばん深い相対パス。
    var deepestPath: (path: String, item: URL)?
    /// いちばん大きいファイル。
    var largestFile: (size: Int64, item: URL)?
    /// いちばん長い名前(`nameBytesAtDestination` で比べる)。
    var longestName: (name: String, item: URL)?

    init(folder: URL, bytes: Int64? = nil) {
        self.folder = folder
        self.bytes = bytes
    }

    /// `target` に置く 1 項目。`bytes` は縮む前の合計などの見積もりなので、1 ファイルの上限とは比べない。
    init(_ target: URL, bytes: Int64? = nil) {
        self.init(folder: target.deletingLastPathComponent(), bytes: bytes)
        note(relativePath: target.lastPathComponent, item: target)
    }

    mutating func note(relativePath: String, item: URL) {
        if relativePath.utf8.count > (deepestPath?.path.utf8.count ?? -1) { deepestPath = (relativePath, item) }
        let name = relativePath.split(separator: "/").last.map(String.init) ?? relativePath
        // 元のバイト数を超えて長くなることは無いので、短い名前は正規化せずに飛ばす。
        guard let longest = longestName else { return longestName = (name, item) }
        let longestBytes = FileOperationPreflight.nameBytesAtDestination(longest.name)
        if name.utf8.count * 3 > longestBytes, FileOperationPreflight.nameBytesAtDestination(name) > longestBytes { longestName = (name, item) }
    }

    mutating func note(size: Int64, item: URL) {
        let (sum, overflow) = (bytes ?? 0).addingReportingOverflow(size)
        bytes = overflow ? .max : sum
        if size > (largestFile?.size ?? -1) { largestFile = (size, item) }
    }
}

/// 一括の移動・コピーの進み具合を数え、100ms に間引いて報告する。
///
/// ■ 総量をいつ数えるか
/// 総バイト数はフォルダを再帰的に歩かないと分からない。**1 バイトも書かないと分かっている操作**
/// (同一ボリューム内の移動 = rename)と、**クローンで済むと分かるコピー**では数えない(数分かけて
/// 数えたあと一瞬で終わるのは本末転倒)。数えないときは件数だけを報告する。
///
/// ■ 間引き
/// 項目の切り替わりと完了は必ず送る。**項目の最初のバイトも間引かない** ―― 速いディスクでは 1 項目が
/// 100ms の窓に収まり、「最中」の報告が一度も出ない(qooLibrary の CI で踏んだ)。
///
/// ■ 参照型 + 鍵
/// copyfile の status callback は FileSystem のスレッドの上で同期に呼ばれ、await できない。
nonisolated final class ProgressTracker: @unchecked Sendable {
    private static let updateInterval: Duration = .milliseconds(100)

    private let lock = NSLock()
    private let sink: ProgressSink?
    private var progress: FileOperationProgress
    private var lastReportedAt: ContinuousClock.Instant?
    private var sentFirstBytesOfItem = false

    /// 前段で数えたもの(事前の確かめ用)。数えなかった・途中で中止されたなら、名前だけ。
    let load: PlaceLoad

    /// - Parameter mayClone: false ならクローンできる宛先でも数える(FileItems の `allowsCloning` ―― テスト用)。
    init(
        sink: ProgressSink?, items: [URL], destination: URL, writesNoBytes: Bool, mayClone: Bool = true, access: borrowing FileAccess
    ) {
        self.sink = sink
        var load = PlaceLoad(folder: destination)
        for item in items { load.note(relativePath: item.lastPathComponent, item: item) }
        if !writesNoBytes, !(mayClone && Self.willBeCloned(items: items, destination: destination, access: access)) {
            load = Self.walk(items, load, access: access)
        }
        self.load = load
        progress = FileOperationProgress(totalBytes: load.bytes ?? 0, totalItems: items.count)
    }

    /// 総量を呼び出し側が知っている操作(圧縮・展開。段階 6)。
    init(sink: ProgressSink?, load: PlaceLoad, totalItems: Int) {
        self.sink = sink
        self.load = load
        progress = FileOperationProgress(totalBytes: load.bytes ?? 0, totalItems: totalItems)
    }

    func begin() { mutate(force: true, beginsItem: true) { _ in } }

    /// 展開・圧縮の 1 エントリの始まりと終わり。**間引く**(小さなファイルが数万件ある書庫で、1 件ごとに
    /// メインアクターへ報告を投げない)。項目をまたいでも最初のバイトの例外は使わない。
    func startEntry(named name: String) {
        mutate(force: false, countsAsBytes: false) { $0.currentItemName = name }
    }

    func finishEntry() {
        mutate(force: false, countsAsBytes: false) { $0.completedItems += 1 }
    }

    func startItem(_ item: URL) {
        mutate(force: true, beginsItem: true) { $0.currentItemName = item.lastPathComponent }
    }

    /// 別スレッドから呼ばれる(copyfile の callback)。
    func addBytes(_ bytes: Int64) {
        mutate(force: false) { $0.completedBytes += bytes }
    }

    func finishItem() {
        mutate(force: true) { $0.completedItems += 1 }
    }

    /// 総量を数えている(前段でバイト数を数えた)か。クローンで済むコピーなどでは数えず、進み具合はバイトで示さない。
    var countsBytes: Bool {
        lock.lock()
        defer { lock.unlock() }
        return progress.totalBytes > 0
    }

    /// 前段で数えたが運ばないことにしたバイト数を、総量から外す(結合で宛先の方が新しいので残した項目。2026-10-24 のレビュー:
    /// 運んだことにして足すと、残り時間の見積もり ―― 運んだバイト数 ÷ 経過時間 ―― が、運んでいないバイトまで速さに数えた)。
    func excludeBytes(_ bytes: Int64) {
        guard bytes > 0 else { return }
        mutate(force: false, countsAsBytes: false) { $0.totalBytes = max($0.completedBytes, $0.totalBytes - bytes) }
    }

    /// 更新と報告の判定を 1 つの鍵の下で行い、**報告そのものは鍵の外で**呼ぶ(受け手が何をするか分からない)。
    /// - Parameter countsAsBytes: false なら「最初のバイトは間引かない」の例外を使わず、消費もしない(展開・圧縮のエントリの区切り。
    ///   消費させると、エントリの名前の報告が例外を使い切り、書き始めたバイトの報告が 100ms 待たされる)。
    private func mutate(
        force: Bool, beginsItem: Bool = false, countsAsBytes: Bool = true, _ change: (inout FileOperationProgress) -> Void
    ) {
        lock.lock()
        change(&progress)
        if beginsItem { sentFirstBytesOfItem = false }
        let now = ContinuousClock.now
        let shouldReport: Bool
        if !countsAsBytes {
            shouldReport = lastReportedAt.map { now - $0 >= Self.updateInterval } ?? true
        } else if force || !sentFirstBytesOfItem {
            shouldReport = true
        } else if let last = lastReportedAt, now - last < Self.updateInterval {
            shouldReport = false
        } else {
            shouldReport = true
        }
        if shouldReport {
            lastReportedAt = now
            if !force, countsAsBytes { sentFirstBytesOfItem = true }
        }
        let snapshot = progress
        lock.unlock()
        guard shouldReport, let sink else { return }
        sink.report(snapshot)
    }

    /// クローンで済む(バイトを運ばない)と分かるか。同じボリュームでも exFAT のようにクローンできない
    /// 形式があるので `volumeSupportsFileCloning` まで見る。
    /// ボリュームの UUID は窓口 B(`ItemFacts.volumeUUID`)で読む(2026-12-13 のレビューの L6c。複製に対応するかはボリュームの性質なので、ここで読む)。
    private static func willBeCloned(items: [URL], destination: URL, access: borrowing FileAccess) -> Bool {
        guard access.volumeDetails(of: destination)?.supportsCloning == true,
              let volume = ItemFacts.volumeUUID(of: destination, access: access)
        else { return false }
        return items.allSatisfy { ItemFacts.volumeUUID(of: $0, access: access) == volume }
    }

    /// 対象を 1 度だけ歩いて、`names`(名前だけ)に合計バイト数・いちばん深い相対パス・いちばん大きいファイル・いちばん長い名前を足す。
    /// 中止されたら `names` のまま返す(待たせ続けるより不定の進捗のほうがよい)。
    static func walk(_ items: [URL], _ names: PlaceLoad, access: borrowing FileAccess) -> PlaceLoad {
        var load = names
        for item in items {
            if Cancellation.isRequestedInCurrentScope { return names }
            let name = item.lastPathComponent
            let info = try? access.info(item, followingLinks: false, [.kind, .fileSize]).get()
            if info?.kind == .symbolicLink { continue } // リンクはリンクとして運ぶだけ
            guard info?.kind == .folder else {
                load.note(size: Int64(info?.fileSize ?? 0), item: item)
                continue
            }
            let rootPath = item.standardizedFileURL.path
            var cancelled = false
            // 隠し項目・パッケージの中も(今までの `enumerator(options: [])` と同じ)。
            try? access.forEachItem(
                in: item, ListOptions(descends: true, includesHidden: true, descendsIntoPackages: true), [.kind, .fileSize]
            ) { child in
                if Cancellation.isRequestedInCurrentScope {
                    cancelled = true
                    return .stop
                }
                // 一覧は相対パスを公開しないので、起点のパスを前から削る。
                let childPath = child.url.standardizedFileURL.path
                if childPath.hasPrefix(rootPath + "/") {
                    load.note(relativePath: name + "/" + childPath.dropFirst(rootPath.count + 1), item: child.url)
                }
                if child.info.kind == .file { load.note(size: Int64(child.info.fileSize ?? 0), item: child.url) }
                return .continue
            }
            if cancelled || Cancellation.isRequestedInCurrentScope { return names }
        }
        if load.bytes == 0 { load.bytes = nil }
        return load
    }
}

/// 事前検査の判定。**判断できないときは検査しない**(誤って断ると正当な操作ができなくなるのに対し、
/// 通しても失敗は errno として理由付きで捕まる ―― 害の非対称。qooLibrary と同じ判断)。
nonisolated enum FileOperationPreflight {
    /// **1 バイトも書く前に、分かる失敗はここで全部断る。** 置く操作は、コピーも書き出しも新規フォルダも、全部ここを通る。
    static func checkBeforePlacing(_ load: PlaceLoad, access: borrowing FileAccess) throws {
        let folder = load.folder
        guard FileItems.itemExists(at: folder, access: access) else { throw FileOperationError.itemMissing(folder) }
        try checkWritable(folder, access: access)
        try checkFits(load, access: access)
    }

    /// パスと名前の長さ・ファイルの大きさ・空き容量が、宛先に収まるか。
    static func checkFits(_ load: PlaceLoad, access: borrowing FileAccess) throws {
        let folder = load.folder
        if let deepest = load.deepestPath {
            let limit = maxPathBytes(at: folder, access: access)
            let bytes = resultingPathBytes(destination: folder, relativePath: deepest.path)
            guard bytes <= limit else { throw FileOperationError.pathTooLong(item: deepest.item, resultingBytes: bytes, limitBytes: limit) }
        }
        if let longest = load.longestName { try checkNameFits(longest.name, at: folder, mounts: FileSystem.volumes()) }
        if let largest = load.largestFile, let limit = maximumFileSize(at: folder, access: access), largest.size > limit {
            throw FileOperationError.fileTooLargeForDestination(item: largest.item, size: largest.size, limit: limit)
        }
        // 足りないと分かっているなら書かずに断る(4GB を空き 2.8GB へ運んで 2.91GB 書いてから失敗していた。qooLibrary)。
        // 見せる「必要な量」は余裕を足した値(比べた値と同じ)。足さずに見せると「1.5 GB 必要ですが、空きは 1.5 GB です」と
        // 足りているように読めた(2026-09-14、圧縮の実機検証)。
        guard let bytes = load.bytes, let available = availableCapacity(at: folder, access: access) else { return }
        let (sum, overflow) = bytes.addingReportingOverflow(freeSpaceMargin(at: folder, access: access))
        let needed = overflow ? .max : sum
        guard available >= needed else {
            throw FileOperationError.insufficientFreeSpace(required: needed, available: available, destination: folder)
        }
    }

    /// パス全体の上限バイト数(終端の NUL を除く)。全形式で 1024(PATH_MAX)。exFAT/FAT は pathconf が
    /// -1 を返すので PATH_MAX へ落とす(実測で同値、qooLibrary)。
    static func maxPathBytes(at url: URL, access: borrowing FileAccess) -> Int {
        (access.pathLimit(at: url) ?? Int(PATH_MAX)) - 1
    }

    static func resultingPathBytes(destination: URL, relativePath: String) -> Int {
        destination.path.utf8.count + 1 + relativePath.utf8.count
    }

    /// 宛先の空き容量(窓口の `volumeDetails` ―― 2 つの値の大きい方。`volumeAvailableCapacityForImportantUsage` は**小さなボリュームでは
    /// 0 を返し**(200MB の空のイメージで 0。qooLibrary 実測)、大きなボリュームでも Finder の表示よりずっと小さいことがあった(ユーザー報告:
    /// 空き 2.52TB の出力先に 101MB の本を書き出そうとして「空き容量不足」と誤警告)。計画 fs-commonization の表 2 の 12)。
    static func availableCapacity(at url: URL, access: borrowing FileAccess) -> Int64? {
        access.availableCapacity(of: nearestExistingFolder(atOrAbove: url, access: access))
    }

    /// 空き容量の検査に足す余裕。固定 64MB だと空きが 64MB を下回るボリュームでどんな小さなコピーも
    /// 断ってしまう(qooLibrary で発覚)ので、ボリューム全体の 5% を上限にする。
    static func freeSpaceMargin(at url: URL, access: borrowing FileAccess) -> Int64 {
        let requested: Int64 = 64 * 1024 * 1024
        guard let total = access.volumeDetails(of: nearestExistingFolder(atOrAbove: url, access: access))?.totalCapacity, total > 0
        else { return requested }
        return min(requested, Int64(total) / 20)
    }

    /// 1 ファイルの上限(FAT32 は 4GB 弱)。答えない形式では nil。
    static func maximumFileSize(at url: URL, access: borrowing FileAccess) -> Int64? {
        access.volumeDetails(of: url)?.maximumFileSize
    }

    /// 名前の上限を**バイトで**数える宛先か(`VolumeTraits.maxNameLength`。実測したのは `smbfs` の UTF-8 255 バイトだけなので、
    /// 窓口の表もそれだけ持つ)。APFS/HFS+/exFAT は FileNameValidation の入口の規則と同じかそれより緩い。
    static func nameByteLimit(at url: URL, mounts: VolumeTable) -> Int? {
        mounts.traits(of: url).maxNameLength
    }

    /// 名前を上限と比べるときのバイト数。**合成済み(NFC)に直してから数える**: macOS の SMB クライアントは名前を
    /// NFC に直してから送るので、サーバーに書かれるのはその形。手元の名前が分解済み(NFD。HFS+ 由来や書庫の展開物)だと
    /// 濁点付きのカナが 1 文字 3 → 6 バイトに膨らみ、Finder では入る名前を「長すぎる」と断っていた(2026-10-24、
    /// NFC 248 / NFD 263 バイトの名前)。Apple の合成は厳密な NFC と一部の範囲(CJK 互換漢字など)で違うが、
    /// ずれても少なく数える側にしか倒れず、そのときは書き込みの errno が理由付きで捕まる(この型の「判断できないときは
    /// 検査しない」と同じ向き)。
    static func nameBytesAtDestination(_ name: String) -> Int {
        name.precomposedStringWithCanonicalMapping.utf8.count
    }

    /// 運ぶ項目そのもの(中の項目は見ない)のうち、名前が宛先の上限を超えるもの。上限を持たない宛先では空。
    static func itemsWithNamesTooLong(_ items: [URL], destination: URL, mounts: VolumeTable) -> [URL] {
        guard let limit = nameByteLimit(at: destination, mounts: mounts) else { return [] }
        return items.filter { nameBytesAtDestination($0.lastPathComponent) > limit }
    }

    /// 名前が宛先の上限に収まるか。上限を持たない宛先では何もしない。見せるバイト数も比べた値(NFC)。
    static func checkNameFits(_ name: String, at folder: URL, mounts: VolumeTable) throws {
        guard let limit = nameByteLimit(at: folder, mounts: mounts) else { return }
        let bytes = nameBytesAtDestination(name)
        guard bytes > limit else { return }
        throw FileOperationError.nameTooLongForDestination(name: name, lengthBytes: bytes, limitBytes: limit)
    }

    /// 書き込み先に実際に書けるか。`volumeIsReadOnly` を見たうえで `access(W_OK)`。SMB ではモードビットも
    /// volumeIsReadOnly も嘘をつき、access(2) だけが正しかった(qooLibrary 実測)。
    static func checkWritable(_ folder: URL, access: borrowing FileAccess) throws {
        if access.volumeDetails(of: folder)?.isReadOnly == true {
            throw FileOperationError.destinationIsReadOnly(folder)
        }
        // 無ければ見ない(今までの `fileExists` ―― リンクを辿る)。書けるかは access(2)(`ItemInfo.isWritable`)。
        guard let info = try? access.info(folder, followingLinks: true, [.accessibility]).get(), info.isWritable == false else { return }
        throw FileOperationError.destinationNotWritable(folder, errnoCode: EACCES)
    }

    /// 宛先が、運ぶフォルダ自身かその配下でないこと。
    static func checkNotInsideSource(_ item: URL, destination: URL, access: borrowing FileAccess) throws {
        guard (try? access.info(item, followingLinks: false, [.kind]).get())?.kind == .folder else { return }
        // リンクは窓口 B で解き、場所の鍵で比べる(`/private` の有無を同じとみなす。2026-12-13 までは Foundation の
        // `resolvingSymlinksInPath` で両側の `/private` を外して文字列で比べていた)。
        let source = PlaceKey(ItemFacts.resolvingLinks(item.standardizedFileURL, access: access).reached)
        let target = PlaceKey(ItemFacts.resolvingLinks(destination.standardizedFileURL, access: access).reached)
        if target.isAtOrUnder(source) {
            throw FileOperationError.destinationInsideSource(source: item, destination: destination)
        }
    }

    /// `url` かその祖先のうち、最初に実在するフォルダ。ルートで止める(`/..` で無限ループしない)。
    /// これから作る場所の空き容量の問い合わせと、ファイルブラウザ・サイドパネルが消えたフォルダからの退避先
    /// (`FileBrowserListing.nearestExistingAncestor`)が使う(2026-12-18 に 2 つの写しをまとめた。B14)。**ブロッキングするのでFileSystemの上で。**
    static func nearestExistingFolder(atOrAbove url: URL, access: borrowing FileAccess) -> URL {
        var target = url
        while target.pathComponents.count > 1 {
            if case .success(let info) = access.info(target, followingLinks: true, [.kind]), info.kind == .folder { return target }
            target = target.deletingLastPathComponent()
        }
        return target
    }
}
