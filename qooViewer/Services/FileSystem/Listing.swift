import Foundation

// MARK: - フォルダの一覧(表 3 の list・forEachItem・ListOptions・ListedItem・ListVisit)

/// 一覧の読み方。機能は意味だけを選び、どの API で読むかは窓口が決める(下の `forEachItem` のコメント)。
nonisolated struct ListOptions: Sendable {
    /// 下の階層のフォルダが読めないとき(項目の欄が読めないときは、どちらでも欄の欠けた項目として続ける ―― 今のどの読み方も同じ)。
    enum ChildFailure: Sendable {
        /// 飛ばして続ける(根が読めないときだけ投げる ―― 今の `enumerator`)。
        case skip
        /// 投げる(今の `contentsOfDirectory` を階層ごとに呼ぶ所)。1 階層だけなら `.skip` と同じ答えで、読み方だけが違う。
        case fail
    }

    /// 下の階層まで歩く(`forEachItem` の `.skipDescendants` で枝ごとに止められる)。
    var descends = false
    /// 隠し項目(点で始まる名前と UF_HIDDEN)も出す。
    var includesHidden = false
    /// パッケージ(Finder が 1 つの項目として扱うフォルダ)の中へも降りる。パッケージそのものはどちらでも出る。
    var descendsIntoPackages = false
    /// システムが他のボリュームで作る付属の項目(名前が `._` で始まるもの)も、ディスクにあるとおりに出す(フォルダが空かの確かめ・
    /// 併合が使う。どのファイルシステムで出るかは機能は知らない)。
    var includesSystemCompanions = false
    /// この種類の項目だけを出す(nil は全部)。種類はディレクトリの項目に書かれたもので先に絞り、外れた項目には何も問い合わせない
    /// ―― ツリーの三角の確かめ(フォルダだけ)・フォルダの表紙(ファイルだけ)が、項目ごとに問い合わせないために使う(今の `readdir` の 2 か所)。
    var kinds: Set<ItemKind>?
    var childFailure: ChildFailure = .skip

    /// 下の全部(隠し項目もパッケージの中も)。
    static let wholeTree = ListOptions(descends: true, includesHidden: true, descendsIntoPackages: true)
}

/// 一覧の 1 項目。`info` は頼んだ欄だけ(`ItemFields`。項目そのもの ―― リンクは辿らない)。`.kind` は一覧が読んだ種類で、
/// 項目ごとに問い合わせない。
nonisolated struct ListedItem: Sendable {
    let url: URL
    var info: ItemInfo
    var name: String { url.lastPathComponent }
}

/// `forEachItem` の 1 項目ごとの続け方。
nonisolated enum ListVisit: Sendable {
    case `continue`
    /// この項目(フォルダ)の中へ降りない。
    case skipDescendants
    /// ここで終える。
    case stop
}

nonisolated extension FileAccess {
    /// フォルダの中の名前全部(隠し項目も、`._*` も)。1 つでも読めなければ投げる(「読み切って」確かめるため)。
    func allNames(in folder: URL) throws -> [String] {
        try list(folder, ListOptions(includesHidden: true, includesSystemCompanions: true)).map(\.name)
    }

    /// フォルダの中の項目(表 3 の list)。並びはディスクの順(機能が並べる)。
    func list(_ folder: URL, _ options: ListOptions = ListOptions(), _ fields: ItemFields = []) throws -> [ListedItem] {
        var items: [ListedItem] = []
        try forEachItem(in: folder, options, fields) { item in
            items.append(item)
            return .continue
        }
        return items
    }

    /// フォルダの中の項目を 1 つずつ(表 3 の forEachItem)。出す項目の 256 件ごとに `Cancellation` を見て `CancellationError` を投げる。
    ///
    /// 読む API は次の順で 1 つに決まる(今の所がそれぞれを選んだ理由を保つ):
    /// - `includesSystemCompanions` か `kinds` を頼んだ → `readdir`(`._*` を省かない唯一の手段。種類で先に絞れば項目ごとの `lstat` が要らない)
    /// - そうでなく `childFailure` が `.fail` → `contentsOfDirectory(at:)`(1 つでも読めなければ投げる)
    /// - それ以外 → `enumerator`(APFS で `contentsOfDirectory` の約 3 倍速く、途中で打ち切れ、根の失敗を拾える。1 階層でも
    ///   `.skipsSubdirectoryDescendants` で)
    ///
    /// 根が無い・フォルダでない・読めないときは `ItemProblem` を投げる。`.skip` で飛ばした、読めない下の階層ごとに `childFailed` を呼ぶ
    /// (欠けた一覧を全部と思ってはいけない所が使う)。
    func forEachItem(
        in folder: URL, _ options: ListOptions = ListOptions(), _ fields: ItemFields = [], childFailed: (() -> Void)? = nil,
        _ visit: (ListedItem) throws -> ListVisit
    ) throws {
        var counter = 0
        if options.includesSystemCompanions || options.kinds != nil {
            // `readdir` で。種類はディレクトリの項目の `d_type`(分からないファイルシステムの `DT_UNKNOWN` だけ `lstat`)。
            // 隠し項目を出さないときは、点で始まる名前を先に落とし、`kinds` に入った項目だけ `lstat` で UF_HIDDEN を見る
            // (引けなければ隠れていない側 ―― 今のツリーの三角の確かめと同じ)。
            //
            // **再帰しない**(2026-12-18 のレビュー。ハング・クラッシュの監査 A3-3 と同じ明示の積み上げ ―― 段 4 で 1 段ごとに自分を呼び直す形に
            // なり、深い木で FileSystem のスレッドのスタックと、開いたままのフォルダ(深さの数)を使い切りえた。以前の `DatalessFiles` と
            // 自動リネームの控えは自前のスタックで歩いていた)。降りるときは、フォルダの名前と種類を読み終えて閉じてから 1 つずつ出すので、
            // 開いているのは読む間の 1 つだけ。出す順は再帰のときと同じ(項目を出し、降りるならその中を出し終えてから次の項目)。
            // **降りない一覧は読みながら出す**(ツリーの三角・フォルダの表紙の確かめは最初に当たった項目で `.stop` する ―― 大きなフォルダ・
            // 共有の上で残りの名前を読まない)。
            // 1 つの項目を絞り込んで出す。出さなかったら nil。
            func offer(_ url: URL, _ entryKind: ItemKind?, _ counter: inout Int) throws -> (ListVisit, ItemKind?)? {
                var kind = entryKind
                var status = stat()
                var statusRead = false
                if kind == nil {
                    guard lstat(url.path, &status) == 0 else { return nil }
                    statusRead = true
                    kind = Self.kind(of: status.st_mode)
                }
                if let kinds = options.kinds, let kind, !kinds.contains(kind) { return nil }
                if !options.includesHidden {
                    if !statusRead, lstat(url.path, &status) == 0 { statusRead = true }
                    if statusRead, status.st_flags & UInt32(UF_HIDDEN) != 0 { return nil }
                }
                try checkCancellation(&counter)
                // 一覧の項目の欄。種類は一覧が読んだもの、残りは `info`(リンクを辿らない。読めなければ欠けたまま)。何も頼まれなければ問い合わせない。
                let listedInfo: ItemInfo
                do {
                    let kind: ItemKind? = kind
                    let rest = fields.subtracting(.kind)
                    var info = ItemInfo()
                    if !rest.isEmpty, case .success(let read) = self.info(url, followingLinks: false, rest) { info = read }
                    if fields.contains(.kind) { info.kind = kind }
                    listedInfo = info
                }
                return (try visit(ListedItem(url: url, info: listedInfo)), kind)
            }
            guard options.descends else {
                try Self.forEachDirectoryEntry(folder, options) { url, kind in
                    try offer(url, kind, &counter)?.0 != .stop
                }
                return
            }
            func entries(of folder: URL) throws -> [(URL, ItemKind?)] {
                var entries: [(URL, ItemKind?)] = []
                try Self.forEachDirectoryEntry(folder, options) { url, kind in
                    entries.append((url, kind))
                    return true
                }
                return entries
            }
            var stack = [try entries(of: folder).makeIterator()]
            while !stack.isEmpty {
                guard let (url, entryKind) = stack[stack.count - 1].next() else {
                    stack.removeLast()
                    continue
                }
                guard let (answer, kind) = try offer(url, entryKind, &counter) else { continue }
                if answer == .stop { return }
                if answer == .continue, kind == .folder, descends(into: url, options) {
                    // 降りた先が読めないときは、`.skip` なら飛ばす(根ではない)。
                    do {
                        stack.append(try entries(of: url).makeIterator())
                    } catch let problem as ItemProblem where options.childFailure == .skip {
                        _ = problem
                        childFailed?()
                    }
                }
            }
        } else if options.childFailure == .fail {
            // 1 階層ずつ `contentsOfDirectory(at:)` で。`descends` なら自分で降りる(パッケージは `descendsIntoPackages` のときだけ)。
            // 降りるのは明示の積み上げで(上と同じ。再帰しない)。
            let reading = PrefetchedReading(fields)
            let keys = Array(reading.keys.union(options.descends ? [.isPackageKey] : []))
            func children(of folder: URL) throws -> [URL] {
                do {
                    return try FileManager.default.contentsOfDirectory(
                        at: folder, includingPropertiesForKeys: keys, options: options.includesHidden ? [] : [.skipsHiddenFiles]
                    )
                } catch {
                    throw Self.listingProblem(from: error)
                }
            }
            var stack = [try children(of: folder).makeIterator()]
            while !stack.isEmpty {
                guard let url = stack[stack.count - 1].next() else {
                    stack.removeLast()
                    continue
                }
                try checkCancellation(&counter)
                var kind: ItemKind?
                let item = ListedItem(url: url, info: reading.info(of: url, access: self, kind: &kind))
                let answer = try visit(item)
                if answer == .stop { return }
                if answer == .continue, options.descends, kind == .folder, descends(into: url, options) {
                    stack.append(try children(of: url).makeIterator())
                }
            }
        } else {
            var rootError: (any Error)?
            var enumeratorOptions: FileManager.DirectoryEnumerationOptions = []
            if !options.descends { enumeratorOptions.insert(.skipsSubdirectoryDescendants) }
            if !options.includesHidden { enumeratorOptions.insert(.skipsHiddenFiles) }
            if !options.descendsIntoPackages { enumeratorOptions.insert(.skipsPackageDescendants) }
            let reading = PrefetchedReading(fields)
            guard let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(reading.keys), options: enumeratorOptions,
                errorHandler: { url, error in
                    // 子の 1 件が読めないだけなら続ける(その項目は欄の欠けた項目になる)。
                    if PlaceKey(url) == PlaceKey(folder) { rootError = error } else { childFailed?() }
                    _ = ItemProblem(foundationError: error)  // 場所の失敗なら `FileSystem.each` に伝わる(途中までの一覧を全部と思わない)
                    return true
                }
            ) else {
                // 以前の一覧(FileBrowserListing.entries)と同じ文(`CocoaError(.fileReadUnknown)`)。
                throw ItemProblem.other(message: CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: folder.path]).localizedDescription)
            }
            var visited = 0
            while let url = enumerator.nextObject() as? URL {
                try checkCancellation(&counter)
                visited += 1
                var kind: ItemKind?
                let item = ListedItem(url: url, info: reading.info(of: url, access: self, kind: &kind))
                switch try visit(item) {
                case .continue: break
                case .skipDescendants: enumerator.skipDescendants()
                case .stop: return
                }
            }
            if let rootError { throw Self.listingProblem(from: rootError) }
            // 列挙器は無いフォルダでも空の列挙を返すことがあるので、空のときだけ確かめる(中身があるなら在る。1 回の stat)。
            if visited == 0 {
                // 根が無い・フォルダでない。stat の失敗はどの番号でも「無い」(以前の一覧の `fileExists(atPath:isDirectory:)` と同じ)。
                var status = stat()
                guard stat(folder.path, &status) == 0 else {
                    _ = ItemProblem(errno: errno, at: folder.path)  // 場所の失敗なら `FileSystem.each` に伝わる
                    throw ItemProblem.notFound
                }
                guard Self.kind(of: status.st_mode) == .folder else { throw ItemProblem.notFound }
            }
        }
    }

    // MARK: 読み方ごと

    private static let enumeratorKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]

    /// フォルダの項目の URL と `d_type` の種類(`DT_UNKNOWN` は nil)を読みながら渡す(`forEachItem`)。`body` が false を返したら
    /// やめる。名前による絞り込み(点で始まる名前・付属の項目 `._*`)はここで。開けない・読み切れなければ `ItemProblem` を投げる。
    private static func forEachDirectoryEntry(
        _ folder: URL, _ options: ListOptions, _ body: (URL, ItemKind?) throws -> Bool
    ) throws {
        let folderPath = folder.path
        let entries = try DirectoryEntries(folderPath)
        let base = URL(filePath: folderPath, directoryHint: .isDirectory)
        while let (name, type) = try entries.next() {
            if !options.includesHidden, name.hasPrefix(".") { continue }
            if options.includesHidden, !options.includesSystemCompanions, name.hasPrefix("._") { continue }
            let kind: ItemKind?
            switch type {
            case DT_REG: kind = .file
            case DT_DIR: kind = .folder
            case DT_LNK: kind = .symbolicLink
            case DT_UNKNOWN: kind = nil
            default: kind = .other
            }
            let isDirectory = kind == .folder || kind == nil
            guard try body(base.appending(path: name, directoryHint: isDirectory ? .isDirectory : .notDirectory), kind) else { return }
        }
    }

    /// フォルダ `url` の中へ降りるか(パッケージは `descendsIntoPackages` のときだけ)。
    private func descends(into url: URL, _ options: ListOptions) -> Bool {
        options.descendsIntoPackages || !isPackage(url)
    }

    // MARK: 補助

    private func checkCancellation(_ counter: inout Int) throws {
        Cancellation.noteProgress()
        counter += 1
        if counter % 256 == 0, Cancellation.isRequestedInCurrentScope { throw CancellationError() }
    }

    /// Foundation の一覧の失敗の写し。機能が分ける「無い」「許可が無い」だけを名前の付いた場合にし、ほかは Foundation の文のまま
    /// (`other`)。以前の一覧は Foundation の失敗をそのまま投げ、画面はその `localizedDescription` を出していた(ファイルブラウザ・
    /// サイドパネルの「読めない」の文)ので、文を変えない。
    static func listingProblem(from error: any Error) -> ItemProblem {
        let problem = ItemProblem(foundationError: error)
        switch problem {
        case .notFound, .notPermitted: return problem
        default: return .other(message: (error as NSError).localizedDescription)
        }
    }

    /// 列挙器・`contentsOfDirectory` が先読みした値から項目の欄を作る(項目ごとに `resourceValues` を 1 回 ―― 種類も `resourceValues` の欄も
    /// 同じ値から。2026-12-17 の段 4 の計測で、種類と欄を別々に問い合わせ、キーの組を項目ごとに作り直していた分、インスペクタの大きさの
    /// 合計が前の 2.5 倍かかっていた)。`stat` の欄を頼まれたときだけ、ほかに `info`(リンクを辿らない)。
    /// どちらかが読めなければ、種類のほかは欠けたまま(`listedInfo` と同じ。種類は先読みの値が読めたときだけ)。
    private struct PrefetchedReading {
        let keys: Set<URLResourceKey>
        let fields: ItemFields
        let resourceFields: ItemFields
        let statusFields: ItemFields

        init(_ fields: ItemFields) {
            self.fields = fields
            resourceFields = fields.intersection(.fromResourceValues)
            statusFields = fields.subtracting(.kind).subtracting(.fromResourceValues)
            keys = Set(FileAccess.enumeratorKeys).union(FileAccess.resourceKeys(for: resourceFields))
        }

        func info(of url: URL, access: borrowing FileAccess, kind: inout ItemKind?) -> ItemInfo {
            let values = try? url.resourceValues(forKeys: keys)
            kind = values.map {
                $0.isSymbolicLink == true ? .symbolicLink : $0.isDirectory == true ? .folder : $0.isRegularFile == true ? .file : .other
            }
            var info = ItemInfo()
            var complete = true
            if !statusFields.isEmpty {
                if case .success(let read) = access.info(url, followingLinks: false, statusFields) { info = read } else { complete = false }
            }
            if complete, !resourceFields.isEmpty {
                if let values { FileAccess.fill(&info, from: values, resourceFields) } else { complete = false }
            }
            if !complete { info = ItemInfo() }
            if fields.contains(.kind) { info.kind = kind }
            return info
        }
    }

    static func kind(of mode: mode_t) -> ItemKind {
        switch mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .folder
        case S_IFLNK: .symbolicLink
        default: .other
        }
    }
}

/// 開いたフォルダの項目の名前と `d_type`(`readdir`。`.` と `..` は出さない)。開けない・読み切れなければ errno で投げる。
nonisolated final class DirectoryEntries {
    private let directory: UnsafeMutablePointer<DIR>
    private let path: String

    init(_ path: String) throws(ItemProblem) {
        guard let directory = opendir(path) else { throw ItemProblem(errno: errno, at: path) }
        self.directory = directory
        self.path = path
    }

    deinit { closedir(directory) }

    /// 次の項目。終わりなら nil。**途中で読めなくなったら投げる** ―― `readdir` は失敗でも終わりと同じ NULL を返し、違いは `errno` にしか
    /// 出ない。以前は見ておらず、読む間にボリュームが外れると途中までの一覧を全部と思った(2026-12-31 の監査。フォルダの結合が
    /// 足りないまま成功になり、新規フォルダの取り消しが中身のあるフォルダを空とみなしえた)。
    func next() throws(ItemProblem) -> (name: String, type: Int32)? {
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                let code = errno
                guard code == 0 else { throw ItemProblem(errno: code, at: path) }
                return nil
            }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { return (name, Int32(entry.pointee.d_type)) }
        }
    }
}
