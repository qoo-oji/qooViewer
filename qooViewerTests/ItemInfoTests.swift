import Foundation
import Testing

@testable import qooViewer

/// ファイルシステムの窓口の「情報と一覧」の口(Services/FileSystem/ItemInfo.swift・Listing.swift。段 4、2026-12-17)。
///
/// どれも「今の API と同じ答え」を確かめる ―― 窓口は欄・読み方ごとに今の API を選ぶだけで、答えを変えない(計画の表 3)。
struct ItemInfoTests {
    /// 一覧と情報の材料。ファイル・フォルダ・点で始まる名前・UF_HIDDEN・`._` で始まる名前・記号リンク・パッケージ・その中と下の階層。
    private final class Tree {
        let temp: TemporaryDirectory
        var root: URL { temp.url }

        init() throws {
            temp = try TemporaryDirectory("item-info")
            let manager = FileManager.default
            try Data("abc".utf8).write(to: temp.file("a.txt"))
            try Data("x".utf8).write(to: temp.file(".dot"))
            try Data("y".utf8).write(to: temp.file("._a.txt"))
            try Data("z".utf8).write(to: temp.file("flagged.txt"))
            #expect(chflags(temp.file("flagged.txt").path, UInt32(UF_HIDDEN)) == 0)
            try temp.directory("sub/deeper")
            try Data("1".utf8).write(to: temp.file("sub/inner.txt"))
            try Data("2".utf8).write(to: temp.file("sub/deeper/leaf.txt"))
            try temp.directory("hiddenfolder")
            #expect(chflags(temp.file("hiddenfolder").path, UInt32(UF_HIDDEN)) == 0)
            try temp.directory("Bundle.app/Contents")
            try Data("3".utf8).write(to: temp.file("Bundle.app/Contents/inside.txt"))
            try manager.createSymbolicLink(at: temp.file("link"), withDestinationURL: temp.file("a.txt"))
        }

        func relative(_ urls: [URL]) -> Set<String> {
            let prefix = root.standardizedFileURL.path(percentEncoded: false)
            return Set(urls.map {
                let path = $0.standardizedFileURL.path(percentEncoded: false)
                return String(path.dropFirst(prefix.hasSuffix("/") ? prefix.count : prefix.count + 1))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            })
        }
    }

    private func listed(_ tree: Tree, _ options: ListOptions) throws -> Set<String> {
        try tree.relative(FileSystem.onCurrentThread { access in try access.list(tree.root, options) }.map(\.url))
    }

    private func enumerated(_ tree: Tree, _ options: FileManager.DirectoryEnumerationOptions) -> Set<String> {
        let enumerator = FileManager.default.enumerator(at: tree.root, includingPropertiesForKeys: nil, options: options)
        return tree.relative((enumerator?.allObjects as? [URL]) ?? [])
    }

    private func readdirNames(_ url: URL) -> Set<String> {
        guard let directory = opendir(url.path) else { return [] }
        defer { closedir(directory) }
        var names: Set<String> = []
        while let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.insert(name) }
        }
        return names
    }

    @Test("一覧はオプションの組み合わせごとに、今の enumerator・contentsOfDirectory・readdir と同じ項目")
    func listMatchesEachExistingReading() throws {
        let tree = try Tree()
        let oneLevel: FileManager.DirectoryEnumerationOptions = [.skipsSubdirectoryDescendants, .skipsPackageDescendants]
        // enumerator(既定の読み方)
        let visible = enumerated(tree, oneLevel.union(.skipsHiddenFiles))
        #expect(try listed(tree, ListOptions()) == visible)
        let withHidden = enumerated(tree, oneLevel)
        #expect(try listed(tree, ListOptions(includesHidden: true)) == withHidden)
        #expect(try listed(tree, ListOptions(descends: true)) == enumerated(tree, [.skipsHiddenFiles, .skipsPackageDescendants]))
        #expect(
            try listed(tree, ListOptions(descends: true, descendsIntoPackages: true)) == enumerated(tree, [.skipsHiddenFiles])
        )
        // contentsOfDirectory(1 つでも読めなければ投げる読み方)
        let contents = try FileManager.default.contentsOfDirectory(at: tree.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        #expect(try listed(tree, ListOptions(childFailure: .fail)) == tree.relative(contents))
        let contentsWithHidden = try FileManager.default.contentsOfDirectory(at: tree.root, includingPropertiesForKeys: nil)
        #expect(try listed(tree, ListOptions(includesHidden: true, childFailure: .fail)) == tree.relative(contentsWithHidden))
        // 名前だけの contentsOfDirectory(atPath:) も同じ顔ぶれ(付属の項目 `._*` を省く)
        #expect(try listed(tree, ListOptions(includesHidden: true, childFailure: .fail)) == Set(try FileManager.default.contentsOfDirectory(atPath: tree.root.path)))
        // readdir(付属の項目も出す読み方)
        #expect(try listed(tree, ListOptions(includesHidden: true, includesSystemCompanions: true)) == readdirNames(tree.root))
        // 種類で絞る読み方(readdir)は、絞らない読み方から同じ種類を取り出したものと同じ
        let allKinds: Set<ItemKind> = [.file, .folder, .symbolicLink, .other]
        #expect(try listed(tree, ListOptions(kinds: allKinds)) == visible)
        #expect(try listed(tree, ListOptions(includesHidden: true, kinds: allKinds)) == withHidden)
        let folders = try FileSystem.onCurrentThread { access in
            try access.list(tree.root, ListOptions(), [.kind]).filter { $0.info.kind == .folder }.map(\.url)
        }
        #expect(try listed(tree, ListOptions(kinds: [.folder])) == tree.relative(folders))
        // 根が無いときは投げる(列挙器は空を返すことがある)
        #expect(throws: ItemProblem.notFound) {
            try FileSystem.onCurrentThread { access in try access.list(tree.temp.file("missing"), ListOptions()) }
        }
    }

    @Test("一覧の種類と欄は、項目ごとの lstat・resourceValues と同じ")
    func listedFieldsMatchPerItemReading() throws {
        let tree = try Tree()
        let items = try FileSystem.onCurrentThread { access in
            try access.list(tree.root, ListOptions(includesHidden: true), [.kind, .package, .size])
        }
        #expect(items.count == withHiddenCount(tree))
        for item in items {
            var status = stat()
            #expect(lstat(item.url.path, &status) == 0)
            #expect(item.info.kind == FileAccess.kind(of: status.st_mode))
            #expect(item.info.size == Int64(status.st_size))
            #expect(item.info.isPackage == (try item.url.resourceValues(forKeys: [.isPackageKey])).isPackage)
        }
    }

    private func withHiddenCount(_ tree: Tree) -> Int {
        enumerated(tree, [.skipsSubdirectoryDescendants, .skipsPackageDescendants]).count
    }

    @Test("情報の番号・大きさ・日時・フラグ・種類は、リンクを辿らなければ lstat、辿れば stat と同じ")
    func infoMatchesLstatAndStat() throws {
        let tree = try Tree()
        for (url, follows) in [(tree.temp.file("link"), false), (tree.temp.file("link"), true), (tree.temp.file("flagged.txt"), false)] {
            var status = stat()
            #expect((follows ? stat(url.path, &status) : lstat(url.path, &status)) == 0)
            let info = try FileSystem.onCurrentThread { access in
                try access.info(url, followingLinks: follows, [.kind, .size, .node, .flags, .timestamps]).get()
            }
            #expect(info.kind == FileAccess.kind(of: status.st_mode))
            #expect(info.size == Int64(status.st_size))
            #expect(info.inode == UInt64(status.st_ino))
            #expect(info.device == status.st_dev)
            #expect(info.flags?.contains(.hidden) == (status.st_flags & UInt32(UF_HIDDEN) != 0))
            #expect(info.modifiedStamp == ItemTimestamp(status.st_mtimespec))
            #expect(info.createdStamp == ItemTimestamp(status.st_birthtimespec))
            #expect(info.statusChangedStamp == ItemTimestamp(status.st_ctimespec))
        }
        #expect(try FileSystem.onCurrentThread { access in try access.info(tree.temp.file("link"), followingLinks: false, [.kind]).get().kind } == .symbolicLink)
        // 無い項目は notFound、欄を頼まなくても有無を確かめる
        let missing = FileSystem.onCurrentThread { access in access.info(tree.temp.file("missing"), followingLinks: true) }
        #expect(throws: ItemProblem.notFound) { try missing.get() }
        #expect(FileSystem.onCurrentThread { access in access.exists(tree.temp.file("a.txt"), followingLinks: true) })
        // 先の無いリンクは、辿らなければ在り、辿れば無い(今の lstat と fileExists(atPath:) と同じ)
        try FileManager.default.createSymbolicLink(at: tree.temp.file("dangling"), withDestinationURL: tree.temp.file("gone"))
        #expect(FileSystem.onCurrentThread { access in access.exists(tree.temp.file("dangling"), followingLinks: false) })
        #expect(FileSystem.onCurrentThread { access in access.exists(tree.temp.file("dangling"), followingLinks: true) } == false)
        #expect(FileManager.default.fileExists(atPath: tree.temp.file("dangling").path) == false)
    }

    @Test("resourceValues の欄は、今の resourceValues と同じ値")
    func infoMatchesResourceValues() throws {
        let tree = try Tree()
        let keys: Set<URLResourceKey> = [
            .isPackageKey, .isAliasFileKey, .isHiddenKey, .fileSizeKey, .totalFileSizeKey, .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey, .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey, .localizedNameKey,
            .nameKey, .localizedTypeDescriptionKey,
        ]
        for name in ["a.txt", "flagged.txt", ".dot", "Bundle.app", "sub", "link"] {
            let url = tree.temp.file(name)
            let values = try url.resourceValues(forKeys: keys)
            let info = try FileSystem.onCurrentThread { access in
                try access.info(url, followingLinks: false, ItemFields.fromResourceValues).get()
            }
            #expect(info.isPackage == values.isPackage)
            #expect(info.isAlias == values.isAliasFile)
            #expect(info.isHidden == values.isHidden)
            #expect(info.fileSize == values.fileSize)
            #expect(info.totalSize == values.totalFileSize)
            #expect(info.allocatedSize == (values.totalFileAllocatedSize ?? values.fileAllocatedSize))
            #expect(info.created == values.creationDate)
            #expect(info.modified == values.contentModificationDate)
            #expect(info.added == values.addedToDirectoryDate)
            #expect(info.localizedName == values.localizedName)
            #expect(info.nameOnDisk == values.name)
            #expect(info.typeDescription == values.localizedTypeDescription)
        }
    }

    @Test("権限の設定で書けるかは、自分が持ち主の項目では持ち主の書き込みのビットと同じ。読める・書けるは access と同じ")
    func permissionsAllowWritingMatchesModeBits() throws {
        let tree = try Tree()
        let url = tree.temp.file("a.txt")
        for mode: mode_t in [0o444, 0o644, 0o464, 0o446, 0o000] {
            #expect(chmod(url.path, mode) == 0)
            let info = try FileSystem.onCurrentThread { access in
                try access.info(url, followingLinks: true, [.permissions, .accessibility]).get()
            }
            #expect(info.permissionsAllowWriting == (mode & 0o200 != 0))
            #expect(info.isReadable == (access(url.path, R_OK) == 0))
            #expect(info.isWritable == (access(url.path, W_OK) == 0))
        }
        #expect(chmod(url.path, 0o644) == 0)
    }

    /// 木を降りる一覧(readdir・contentsOfDirectory の読み方)は再帰せず、開いているフォルダは読む間の 1 つだけ。出す順は再帰のときと
    /// 同じ(フォルダの中を出し終えてから次の項目。2026-12-18 のレビュー、A3-3 と同じ明示の積み上げ)。
    @Test("深い木も、開いている記述子を深さで増やさずに、再帰のときと同じ順で全部出す")
    func deepTreesAreWalkedOneFolderAtATime() throws {
        let temp = try TemporaryDirectory("item-deep")
        let depth = 300
        var folder = temp.url
        var expected: Set<String> = []
        var relative = ""
        for _ in 0..<depth {
            try Data().write(to: folder.appendingPathComponent("f"))
            expected.insert(relative + "f")
            folder = folder.appendingPathComponent("d", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            relative += "d"
            expected.insert(relative)
            relative += "/"
        }
        let root = temp.url.standardizedFileURL.path(percentEncoded: false)
        /// この木の中で開いている記述子の数(プロセス全体を数えると、並んで走るほかのテストの開いたファイルが混ざる)。
        let place = try #require(realpath(temp.url.path, nil).map { String(cString: $0) })
        func openDescriptors() -> Int {
            withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(PATH_MAX)) { buffer in
                (0..<getdtablesize()).count { fcntl($0, F_GETPATH, buffer.baseAddress!) != -1 && strncmp(buffer.baseAddress!, place, strlen(place)) == 0 }
            }
        }
        // 数えられること(読む側は項目を渡す前にフォルダを閉じるので、下の答えは 0 が正しい)。
        let opened = open(temp.url.path, O_RDONLY)
        #expect(openDescriptors() == 1)
        close(opened)
        for options in [
            ListOptions(descends: true, includesHidden: true, includesSystemCompanions: true),
            ListOptions(descends: true, childFailure: .fail),
        ] {
            let before = openDescriptors()
            var mostOpen = before
            var order: [String] = []
            try FileSystem.onCurrentThread { access in
                try access.forEachItem(in: temp.url, options) { item in
                    mostOpen = max(mostOpen, openDescriptors())
                    let path = item.url.standardizedFileURL.path(percentEncoded: false)
                    order.append(String(path.dropFirst(root.hasSuffix("/") ? root.count : root.count + 1))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                    return .continue
                }
            }
            #expect(Set(order) == expected)
            #expect(order.count == expected.count)
            #expect(mostOpen - before <= 2, "開いたままのフォルダが深さで増えた: \(mostOpen - before)")
            // 再帰のときと同じ順: どのフォルダも、その中の項目はフォルダのすぐ後に切れ目無く並ぶ。
            for (index, item) in order.enumerated() where !item.hasSuffix("f") {
                let inside = order.indices.filter { order[$0].hasPrefix(item + "/") }
                #expect(inside == Array((index + 1)..<(index + 1 + inside.count)), "\(item) の中が続いて出ていない")
            }
        }
    }

    /// `readdir` は途中の失敗(ボリュームが外れた・入出力エラー)でも、終わりと同じ nil を返す。以前は `errno` を見ず、途中までの一覧を
    /// 全部として返していた(3,000 件のフォルダを読む間に外すと 205 件で終わった。2026-12-31 の監査)。
    @Test("readdir の一覧は、途中で読めなくなったら短い一覧を返さずに投げる")
    func interruptedListingThrows() throws {
        let temp = try TemporaryDirectory("item-interrupted")
        for index in 0..<2000 { try Data().write(to: temp.file("f\(index)")) }
        var visits = 0
        #expect(throws: ItemProblem.self) {
            try FileSystem.onCurrentThread { access in
                try access.forEachItem(in: temp.url, ListOptions(includesSystemCompanions: true)) { _ in
                    visits += 1
                    if visits == 1 { try Self.breakOpenDescriptor(of: temp.url) }
                    return .continue
                }
            }
        }
        #expect(visits > 0 && visits < 2000)
    }

    /// このテストだけのフォルダ `folder` を開いている記述子を、フォルダではないものに差し替える(次の `readdir` が失敗する)。
    private static func breakOpenDescriptor(of folder: URL) throws {
        var target = stat(), info = stat()
        try #require(stat(folder.path, &target) == 0)
        let descriptor = try #require((0..<getdtablesize()).first {
            fstat($0, &info) == 0 && info.st_ino == target.st_ino && info.st_dev == target.st_dev
        })
        let null = open("/dev/null", O_RDONLY)
        defer { close(null) }
        try #require(dup2(null, descriptor) == descriptor)
    }

    @Test("一覧は 256 件ごとに中止を見て、そこで投げる")
    func forEachItemStopsOnCancellation() throws {
        let temp = try TemporaryDirectory("item-cancel")
        for index in 0..<600 { try Data().write(to: temp.file("f\(index)")) }
        for options in [ListOptions(), ListOptions(childFailure: .fail), ListOptions(includesSystemCompanions: true)] {
            let scope = Cancellation()
            var visits = 0
            #expect(throws: CancellationError.self) {
                try Cancellation.withScope(scope) {
                    try FileSystem.onCurrentThread { access in
                        try access.forEachItem(in: temp.url, options) { _ in
                            visits += 1
                            if visits == 1 { scope.request() }
                            return .continue
                        }
                    }
                }
            }
            #expect(visits == 255)
        }
    }

    @Test("一覧の失敗は「無い」「許可が無い」だけを名前で分け、ほかは Foundation の文のまま(以前の一覧が画面に出した文を変えない)")
    func listingFailuresKeepFoundationText() {
        let path = "/tmp/listing-failure-example"
        let ioFailure = CocoaError(.fileReadUnknown, userInfo: [
            NSFilePathErrorKey: path, NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)),
        ])
        #expect(FileAccess.listingProblem(from: ioFailure) == .other(message: (ioFailure as NSError).localizedDescription))
        let missing = CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        #expect(FileAccess.listingProblem(from: missing) == .notFound)
        let denied = CocoaError(.fileReadNoPermission, userInfo: [
            NSFilePathErrorKey: path, NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
        ])
        #expect(FileAccess.listingProblem(from: denied) == .notPermitted)
    }

    /// 計画の表 3 の fileURL。向きを渡す口はファイルに触らない(実在しないパスでも向きのとおり)。向きの分からない口は、今までの
    /// 向き無しの `URL(fileURLWithPath:)` と同じ URL(フォルダなら末尾に `/`、末尾の `/` はそのまま。フォルダへのリンクに `/` が付くかは
    /// OS の版で違う ―― macOS 27 は付かず、macOS 15 は付く。2026-12-18 の macOS 15 の CI ―― ので、形は比べず同じ URL であることだけ)。
    @Test("fileURL は向きのとおりで、取っ手の fileURL は向き無しの URL(fileURLWithPath:) と同じ")
    func fileURLDoesNotTouchFileSystem() throws {
        let missing = "/qooViewer-test-nowhere-\(UUID().uuidString)/item"
        #expect(FileSystem.fileURL(path: missing, isFolder: true).hasDirectoryPath)
        #expect(!FileSystem.fileURL(path: missing, isFolder: false).hasDirectoryPath)
        #expect(FileSystem.fileURL(path: missing, isFolder: false).path == missing)

        let temp = try TemporaryDirectory("fileurl")
        let folder = temp.url.appending(path: "folder"), file = temp.url.appending(path: "file")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: file)
        try FileManager.default.createSymbolicLink(atPath: temp.url.path + "/link", withDestinationPath: folder.path)
        let paths = [folder.path, file.path, temp.url.path + "/link", missing, folder.path + "/", missing + "/"]
        let made = FileSystem.onCurrentThread { access in paths.map { access.fileURL(path: $0) } }
        #expect(made == paths.map { URL(fileURLWithPath: $0) })
        #expect([0, 1, 3, 4, 5].map { made[$0].hasDirectoryPath } == [true, false, false, true, true])
    }

    /// 基準の URL を持つ相対の URL(`Bundle` の resourceURL から作った URL など)も、窓口は絶対パスで読む。`path(percentEncoded:)` は
    /// macOS 15 では相対の部分だけを返し、同梱の書庫がすべて「無い」になった(2026-12-18 の macOS 15 の CI)。
    @Test("相対の URL も窓口は基準を解いたパスで読む")
    func relativeURLsAreReadAtTheirAbsolutePath() throws {
        let temp = try TemporaryDirectory("relative")
        let folder = temp.url.appending(path: "folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1, 2, 3]).write(to: folder.appending(path: "file"))
        let relativeFolder = URL(fileURLWithPath: "folder", isDirectory: true, relativeTo: temp.url)
        let relativeFile = relativeFolder.appendingPathComponent("file", isDirectory: false)
        #expect(relativeFile.baseURL != nil)
        let (size, exists, head, names) = FileSystem.onCurrentThread { access in
            let size = (try? access.info(relativeFile, followingLinks: true, [.kind, .size]).get())?.size
            let exists = access.exists(relativeFile, followingLinks: false)
            let head = try? access.read(relativeFile, range: 0..<2)
            var names: [String] = []
            try? access.forEachItem(in: relativeFolder, ListOptions()) { item in
                names.append(item.url.lastPathComponent)
                return .continue
            }
            return (size, exists, head, names)
        }
        #expect(size == 3)
        #expect(exists)
        #expect(head == Data([1, 2]))
        #expect(names == ["file"])
    }
}
