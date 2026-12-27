import Foundation

/// スマートライブラリの対象フォルダの中の本を探す
/// (2026-09-21)。
///
/// 何を 1 冊と数えるかは qooViewer が開けるものと同じ: 書庫(zip・cbz・rar・cbr・7z・cb7)・PDF・EPUB と、
/// **直下に画像を持つフォルダ**(画像フォルダの本。その中のフォルダは同じ本の一部なので数えない)。読むのは名前と属性だけで、
/// 書庫の中は開かない。
///
/// ■ 入らない所
/// - 隠しファイル・パッケージの中(Finder と同じ)
/// - TCC の保護下の場所(`DirectoryProbe.protectedPrefixes`)。**起点がその中にあるときだけは入る**(利用者が選んだ場所)。
///   対象フォルダにホームフォルダを入れていても、デスクトップ・書類などを読みに行って確認のダイアログを次々に出さない
///   (docs/15「サンドボックスと TCC の約束」)
/// - 深さ `maxDepth` より下、見た項目の数が `maxEntries` を超えた先(ボリュームのルートを登録しても止まるように)
nonisolated enum SmartLibraryScanner {
    struct ScannedBook: Hashable, Sendable {
        let path: String
        let isFolder: Bool
        let creationDate: Date?
        let modificationDate: Date?
        let fileSize: Int64?
        /// そのフォルダへ入った日(Finder の「追加日」)。取れないボリュームでは nil。
        var addedDate: Date? = nil
        /// 表紙のディスクキャッシュの鍵(FileBrowserThumbnailKey。探したときの lstat から)。保存した一覧と一緒に持ち、
        /// 表紙を引くときに項目を読みに行かないために使う(SmartLibraryCatalog の型コメント「速さ」)。
        var thumbnailKey: FileBrowserThumbnailKey? = nil
        /// Finder のタグの名前(読めなければ nil。`SmartBook.tags`)。
        var tags: [String]? = nil
    }

    struct Result: Sendable {
        var books: [ScannedBook] = []
        /// 上限で打ち切ったか(画面に「一部だけ」と出す)。
        var isTruncated = false
        /// 応答しなかった起点(中の本は分からない。「無い」ではない)。
        var unansweredRoots: [String] = []
    }

    static let maxDepth = 12
    static let maxEntries = 400_000

    private static let fields: ItemFields = [.kind, .package, .dates, .fileSize]

    /// 列挙が返したパスを、起点の綴りへ戻す閉包。
    ///
    /// **macOS 27 の `FileManager.enumerator` は、起点の途中にあるシンボリックリンクを解決したパスを返す**(2026-09-23 に実測。
    /// `/var/folders/…` を起点にすると `/private/var/folders/…` が返る)。そのままでは起点との「配下か」の比べ方がすべて外れ、章ごとの
    /// フォルダの本が章ごとの別の本になった(CI のサンドボックス無しのテストホストで落ちて分かった。手元はコンテナの `tmp/` で素通り)。
    /// 本の id は利用者が登録した綴りのほうに揃える(保存データ・ほかの画面のパスと一致させる)。起点が解決できなければ何もしない。
    static func pathRespeller(root: String, access: borrowing FileAccess) -> (String) -> String {
        let spelled = PlaceKey.trimmingTrailingSlashes(root)
        // リンクの解決は窓口 B(2026-12-13 までは `realpath`)。起点が無ければ何もしない(`realpath` と同じ)。
        guard access.exists(URL(filePath: spelled), followingLinks: true),
              case .target(let resolvedURL) = ItemFacts.resolvingLinks(URL(filePath: spelled), access: access).outcome
        else { return { $0 } }
        let enumerated = PlaceKey.trimmingTrailingSlashes(resolvedURL.path(percentEncoded: false))
        guard enumerated != spelled else { return { $0 } }
        return { path in PlaceKey.respell(path, from: enumerated, to: spelled) ?? path }
    }

    /// 起点のフォルダ(重なっていてよい。同じ本は 1 度だけ返す)を探す。
    static func scan(roots: [String], protectedPrefixes: [String] = DirectoryProbe.protectedPrefixes, urgency: Urgency = .userIsWaiting) async -> Result {
        let mountTable = FileSystem.volumes()
        // 起点どうしが入れ子なら、外側だけを歩く。
        let normalizedRoots = Array(Set(roots.map(PlaceKey.trimmingTrailingSlashes))).sorted()
        let outermost = normalizedRoots.filter { root in
            !normalizedRoots.contains { $0 != root && PlaceKey.path(root, isAtOrUnder: $0) }
        }
        /// 見た項目の数(`maxEntries` は全部の起点の合計で数える)。
        let visited = ReadProgress()
        let found = await FileSystem.each(outermost, at: { $0 }, urgency: urgency) { root, access in
            // 起点がすでに保護下なら、その中は許す(利用者が選んだ)。
            let skips = protectedPrefixes.filter { !PlaceKey.path(root, isAtOrUnder: $0) }
            return scan(root: root, skipping: skips, mountTable: mountTable, visited: visited, access: access)
        }
        var result = Result()
        for (root, answer) in zip(outermost, found) {
            guard let part = answer else {
                result.unansweredRoots.append(root)
                continue
            }
            result.books += part.books
            result.isTruncated = result.isTruncated || part.isTruncated
        }
        result.books = await readingTags(of: result.books)
        return result
    }

    /// 本のタグを読んだもの(探した本だけ、1 冊に 1〜2 回の `getxattr`。ローカルも NAS も同じ扱い ―― 2026-11-03、利用者の決定)。
    /// 「タグを更新」もこれを呼ぶ。応答しなかった・止められた本は前の値のまま。
    static func readingTags(of books: [ScannedBook]) async -> [ScannedBook] {
        // 言語は 1 回だけ引く(古いラベルだけの本の名前に使う。本ごとに設定を読まない)。
        let localization = FinderTagColor.finderLocalization()
        let read = await FileSystem.each(books, at: \.path) { book, access -> [String]? in
            let url = URL(fileURLWithPath: book.path, isDirectory: book.isFolder)
            guard case .tags(let tags) = FinderTagStore.read(at: url, localization: localization, access: access) else { return nil }
            return tags.map(\.name)
        }
        return zip(books, read).map { book, tags in
            var book = book
            if let tags { book.tags = tags }
            return book
        }
    }

    private static func scan(root: String, skipping protectedPrefixes: [String], mountTable: VolumeTable, visited: ReadProgress,
                             access: borrowing FileAccess) -> Result {
        var result = Result()
        var seen = Set<String>()
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        let rootDepth = URL(filePath: PlaceKey.trimmingTrailingSlashes(root)).pathComponents.count
        /// フォルダ → そのフォルダの属性(直下に画像があれば本になる)。
        var folderFacts: [String: ScannedBook] = [:]
        var imageFolders = Set<String>()
        /// 書庫・PDF・EPUB を直下に持つフォルダ(規則 2 の「本のファイルが無い」を確かめる)。
        var bookFileFolders = Set<String>()
        var files: [ScannedBook] = []
        let respell = pathRespeller(root: root, access: access)
        do {
            // 読めない枝は飛ばして続ける(根が読めなければ何も無い)。
            try access.forEachItem(in: rootURL, ListOptions(descends: true), fields) { item in
                visited.note()
                if visited.value > maxEntries {
                    result.isTruncated = true
                    return .stop
                }
                let url = item.url
                let values = item.info
                // 書いている途中・途中で止まった項目は本にしない(`PendingItem`)。
                if values.isUnfinished(at: url) { return values.kind == .folder ? .skipDescendants : .continue }
                let path = respell(PlaceKey.trimmingTrailingSlashes(url.path))
                if values.kind == .folder, values.isPackage != true {
                    // 起点からの深さ(直下が 1 ―― 以前の列挙器の `level`)。登録した綴りに直したパスで数える(下の pathRespeller)。
                    if URL(filePath: path).pathComponents.count - rootDepth > maxDepth
                        || protectedPrefixes.contains(where: { PlaceKey.path(path, isAtOrUnder: $0) }) {
                        return .skipDescendants
                    }
                    folderFacts[path] = ScannedBook(path: path, isFolder: true, creationDate: values.created,
                                                    modificationDate: values.modified, fileSize: nil,
                                                    addedDate: values.added)
                    return .continue
                }
                guard values.kind != .symbolicLink else { return .continue }
                let name = item.name
                if isImageFile(name) {
                    imageFolders.insert((path as NSString).deletingLastPathComponent)
                } else if isArchiveFile(name) || isPDFFile(name) || isEpubFile(name) {
                    bookFileFolders.insert((path as NSString).deletingLastPathComponent)
                    files.append(ScannedBook(path: path, isFolder: false, creationDate: values.created,
                                             modificationDate: values.modified,
                                             fileSize: values.fileSize.map(Int64.init),
                                             addedDate: values.added))
                }
                return .continue
            }
        } catch {
            // 根が読めない(以前の列挙器も何も返さなかった)。
        }
        // 画像フォルダの本。その中のフォルダ(章ごとのフォルダなど)は同じ本の一部なので外す。起点そのものは本にしない
        // (登録したフォルダ = 本棚。フォルダ 1 つを 1 冊として登録したいなら、その親を登録する)。
        //
        // 本のフォルダの決まりはアプリのほかの所と同じ(ShelfFolderResolver の規則 1・2。2026-09-22 の監査 ―― 以前は直下に画像のある
        // フォルダだけを本にし、章ごとに画像フォルダを分けた本を章ごとの別の本として並べていた): 直下に画像がある(規則 1)か、
        // 直下に画像も本のファイルも無く、直下に画像フォルダがある(規則 2)。いちばん外側のものが本。
        let normalizedRoot = PlaceKey.trimmingTrailingSlashes(root)
        var candidates = imageFolders
        for folder in imageFolders {
            let parent = PlaceKey.trimmingTrailingSlashes((folder as NSString).deletingLastPathComponent)
            guard parent != normalizedRoot, PlaceKey.path(parent, isAtOrUnder: normalizedRoot),
                  !imageFolders.contains(parent), !bookFileFolders.contains(parent) else { continue }
            candidates.insert(parent)
        }
        let sortedImageFolders = candidates.filter { $0 != normalizedRoot }.sorted()
        // 祖先は子より先に並ぶ(並べ替え済み)ので、先に本にしたフォルダの配下なら外す。祖先を辿って確かめる(本のフォルダを
        // 1 つずつ比べると 2 乗になる。2026-09-23 の 3 回目の監査の低 ―― 下の書庫の除外も同じ)。
        var bookFolders: [String] = []
        var bookFolderSet = Set<String>()
        for folder in sortedImageFolders where !PlaceKey.path(folder, isAtOrUnderAnyOf: bookFolderSet) {
            if Cancellation.isRequestedInCurrentScope { return result }
            bookFolders.append(folder)
            bookFolderSet.insert(PlaceKey.trimmingTrailingSlashes(folder))
        }
        // 本にしたものだけ、表紙の鍵を作る(1 冊に 1 回の lstat。ネットワークでもフォルダを列挙した直後は属性のキャッシュに載っている)。
        for folder in bookFolders where seen.insert(folder).inserted {
            var book = folderFacts[folder] ?? ScannedBook(path: folder, isFolder: true, creationDate: nil,
                                                         modificationDate: nil, fileSize: nil)
            book.thumbnailKey = FileBrowserThumbnailKey.of(URL(fileURLWithPath: folder, isDirectory: true), mountTable: mountTable, access: access)
            result.books.append(book)
        }
        // 本のフォルダの中にある書庫・PDF・EPUB は、そのフォルダの本のページ(BookLoader はフォルダの本の中の書庫も読み込む)なので、
        // 別の本として重ねて並べない(2026-09-22 の監査。以前は「フォルダの本は画像だけを読む」として 1 冊ずつ数えていたが、誤り)。
        for var file in files where !PlaceKey.path(file.path, isAtOrUnderAnyOf: bookFolderSet)
            && seen.insert(file.path).inserted {
            file.thumbnailKey = FileBrowserThumbnailKey.of(URL(fileURLWithPath: file.path, isDirectory: false), mountTable: mountTable, access: access)
            result.books.append(file)
        }
        return result
    }
}
