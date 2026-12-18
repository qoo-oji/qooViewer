import Foundation
import SwiftData

/// ファイルがディスクの上で実際に占めている大きさ(2026-10-11 のリソースモニタの点検)。
///
/// 以前はどこも `fileSizeKey`(ファイルの見かけの長さ)で数えていた。ネットワークボリューム上の本の手元の写し
/// (StagedFileSource)は最初に本の大きさまで `ftruncate` するスパースファイルなので、1 GB の本を開いた直後に、まだ数 MB しか
/// 読んでいなくても「一時ファイル 1 GB」と出ていた。小さなファイルはブロック単位で場所を取るので、見かけより大きくなる
/// (サムネイルの JPEG で数 %)。モニタの容量・ディスクキャッシュの上限・環境設定「キャッシュ」の使用量は、すべてこちらで数える ――
/// 上限(「最大サイズ」)は、利用者から見ればディスクをどれだけ使ってよいかなので。
nonisolated enum DiskFootprint {
    /// 列挙・`resourceValues` で前もって読んでおく鍵。
    static let resourceKeys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]

    /// 確保されている大きさ(取れなければ見かけの長さ)。
    static func bytes(_ values: URLResourceValues) -> Int {
        values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
    }

    /// 窓口の情報で頼む欄(段 6 ―― 文書の窓口・容量の走査は窓口の一覧と情報で読む)。
    static let fields: ItemFields = [.allocatedSize, .fileSize]

    /// 確保されている大きさ(取れなければ見かけの長さ。上と同じ決め方)。
    static func bytes(_ info: ItemInfo) -> Int {
        info.allocatedSize ?? info.fileSize ?? 0
    }

    /// 1 つのファイルの、確保されている大きさ(読めなければ nil)。
    static func bytes(of url: URL, access: borrowing FileAccess) -> Int? {
        (try? access.info(url, followingLinks: false, fields).get()).map(bytes)
    }
}

/// サンドボックスのコンテナ(`~/Library/Containers/<bundle id>/Data`)がディスク上で占めている
/// 容量の内訳。サイドパネル(とホームのインスペクタ)のリソースモニタが、機能ごとにまとめて表示する
/// (2026-10-11、利用者の要望: どの機能がどれだけディスクを使っているかを見えるように)。
///
/// すべて**ディスクの上で確保されているバイト数**(`DiskFootprint`)。`nil`は「測れなかった」(ディレクトリが無い・読めない)で、
/// 0とは区別する。
nonisolated struct StorageUsage: Equatable, Sendable {
    /// コンテナ全体(下の内訳の合計+その他)。
    var containerBytes: Int?

    // MARK: 一時ファイル(窓口の一時の場所 ―― `FileAccess.temporaryUsage`)

    /// 入れ子の書庫の展開物(予算より大きい中の書庫。「新しい本として開く」の一時コピーもここ)。
    var nestedTemporaryBytes: Int = 0
    var nestedTemporaryFileCount: Int = 0
    /// ネットワークボリューム上の本の手元の写し(StagedFileSource の `.staged`。スパースなので読んだぶんだけ)。
    var stagedTemporaryBytes: Int = 0
    var stagedTemporaryFileCount: Int = 0
    /// 他の(もう生きていない)セッションが残した一時ファイル。起動時に掃除されるので通常0。
    var staleTemporaryBytes: Int = 0
    var staleTemporaryEntryCount: Int = 0

    // MARK: ビューア

    /// サムネイルのディスクキャッシュ(ThumbnailDiskCache)。
    var thumbnailCacheBytes: Int?
    /// ページ一覧・構造・ページ寸法のキャッシュ(BookPageListCache)。
    var pageListCacheBytes: Int?

    // MARK: ライブラリ

    /// コレクション表紙: 表示用に焼いた768pxのJPEG(CollectionCoverStore)。
    ///
    /// **キャッシュではない。** 消えると登録してある本の全冊ぶんを読み直すことになるので、
    /// Cachesではなく Application Support に置いてある(CollectionCoverStoreの型コメント)。
    var collectionCoverBytes: Int?
    /// 利用者が表紙に指定した画像の複製(CollectionCoverSourceStore)。**作り直せない**(元のファイルはもう無いかもしれない)。
    /// 以前は上の表紙と 1 つの数にまとめていたが、性格が違う(上は本から作り直せる)ので分けた(2026-10-11)。
    var collectionCoverSourceBytes: Int?
    /// 焼いたコレクションのタイル(CollectionTileImageStore)。
    ///
    /// **こちらはキャッシュ。** カバー画像から数msで作り直せるので Caches に置いてあり、
    /// 上限(CollectionTileImageStore.maxTotalBytes)を超えたら古いものから捨てる。
    var collectionTileBytes: Int?

    // MARK: ファイルブラウザ・スマートライブラリ

    /// ファイルブラウザ・スマートライブラリ・インスペクタの絵のディスクキャッシュ(FileBrowserThumbnailDiskCache)。
    var fileBrowserThumbnailCacheBytes: Int?
    /// スマートライブラリの最後の一覧(Application Support/SmartLibrary。DocumentFolder.smartLibrary)。
    var smartLibraryCatalogBytes: Int?

    // MARK: メタデータ

    /// qooMeta の規則(Application Support/qooMeta。MetadataRulesStore)。
    var metadataRulesBytes: Int?
    /// メタデータの対象として機能が記録した本の一覧(Application Support/MetadataCorpus。MetadataCorpusStore)。
    var metadataCorpusBytes: Int?

    // MARK: 保存データ

    /// SwiftDataのストア(`default.store` + `-wal` + `-shm`)。
    var databaseBytes: Int?
    /// UserDefaults(Library/Preferences。環境設定・履歴・フォルダの許可・ウインドウの状態など)。
    var preferencesBytes: Int?

    var scannedAt: Date

    /// この起動の一時ファイルの合計。
    var sessionTemporaryBytes: Int { nestedTemporaryBytes + stagedTemporaryBytes }
    /// この起動の一時ファイルの個数。
    var sessionTemporaryFileCount: Int { nestedTemporaryFileCount + stagedTemporaryFileCount }

    /// 内訳として名前の付いているものの合計。
    var namedBytes: Int {
        let parts: [Int?] = [
            thumbnailCacheBytes, pageListCacheBytes, collectionCoverBytes, collectionCoverSourceBytes, collectionTileBytes,
            fileBrowserThumbnailCacheBytes, smartLibraryCatalogBytes, metadataRulesBytes, metadataCorpusBytes,
            databaseBytes, preferencesBytes,
        ]
        return sessionTemporaryBytes + staleTemporaryBytes + parts.reduce(0) { $0 + ($1 ?? 0) }
    }

    /// コンテナ全体から、内訳として名前の付いているものを除いた残り。
    var otherBytes: Int? {
        guard let containerBytes else { return nil }
        return max(containerBytes - namedBytes, 0)
    }
}

/// `StorageUsage`を実際に測る。ディレクトリの全走査を伴うので、**必ずメインアクターの外**
/// (`FileSystem`の上)で呼ぶこと。走査の重さはコンテナの中身に比例し、サムネイルキャッシュを
/// 上限いっぱい(2000MB、数万ファイル)まで使っていれば1秒前後かかりうる。
///
/// ■ シンボリックリンクは辿らない
/// コンテナの`Library/Application Support/`には`AddressBook`・`iCloud`など**コンテナの外を
/// 指すシンボリックリンク**がOSによって置かれている(実機で確認)。辿ると他所の容量を
/// 数えてしまうか、サンドボックスに拒否される。`FileManager.enumerator`はリンク先へ
/// 降りないが、リンク自体のサイズ(数十バイト)が乗るので、`isSymbolicLinkKey`で
/// 明示的に除外している。
///
/// nonisolated: 状態を持たない。`FileSystem`の上から呼ぶため。
nonisolated enum StorageUsageScanner {
    /// 内訳の切り分けに使う場所。走査はメインアクターの外で行うが、`QooViewerApp.modelConfiguration`の参照は
    /// メインアクターに縛られているため、呼び出し側がメインアクター上で作って渡す(アプリ本体は `appLocations`)。
    struct Locations: Sendable {
        var containerRoot: URL
        var sessionTemporaryDirectory: URL
        var temporaryRoot: URL
        var thumbnailCacheDirectory: URL?
        var pageListCacheDirectory: URL?
        var collectionCoverDirectory: URL?
        /// コレクション表紙に利用者が指定した画像の複製(CollectionCoverSourceStore)。
        var collectionCoverSourceDirectory: URL?
        var collectionTileDirectory: URL?
        var fileBrowserThumbnailCacheDirectory: URL? = nil
        var smartLibraryCatalogDirectory: URL? = nil
        var metadataRulesDirectory: URL? = nil
        var metadataCorpusDirectory: URL? = nil
        var preferencesDirectory: URL? = nil
        var databaseStoreURL: URL
    }

    /// アプリ本体の内訳の場所(リソースモニタが使う。段 10 ―― 以前は ResourceMonitorView.storageLocations が組んでいた)。
    /// 置き場は文書の窓口(`DocumentFolder`)の場所そのもの。ストアの場所はメインアクターに縛られている
    /// (`QooViewerApp.modelConfiguration`)ので、メインで作って走査へ渡す。
    @MainActor static var appLocations: Locations {
        let containerRoot = FileManager.default.homeDirectoryForCurrentUser
        return Locations(
            containerRoot: containerRoot,
            sessionTemporaryDirectory: TemporaryFileStore.sessionDirectory,
            temporaryRoot: FileManager.default.temporaryDirectory,
            thumbnailCacheDirectory: DocumentFolder.pageThumbnails?.url,
            pageListCacheDirectory: DocumentFolder.pageLists?.url,
            collectionCoverDirectory: DocumentFolder.collectionCovers.url,
            collectionCoverSourceDirectory: DocumentFolder.collectionCoverSources.url,
            collectionTileDirectory: DocumentFolder.collectionTiles?.url,
            fileBrowserThumbnailCacheDirectory: DocumentFolder.browserThumbnails?.url,
            smartLibraryCatalogDirectory: DocumentFolder.smartLibrary?.url,
            metadataRulesDirectory: DocumentFolder.metadataRules.url,
            metadataCorpusDirectory: DocumentFolder.metadataCorpus?.url,
            preferencesDirectory: containerRoot.appendingPathComponent("Library/Preferences", isDirectory: true),
            databaseStoreURL: QooViewerApp.modelConfiguration.url
        )
    }

    /// 内訳 1 つ(フォルダ 1 つ)。
    private struct Bucket {
        let directory: URL?
        var size: DirectorySize?
        /// コンテナの中にあれば、1 回の走査で振り分けるための接頭辞。
        var prefix: String?
    }

    /// 呼び出し側のTaskが取り消されたら、途中で打ち切ってnilを返す(ディレクトリの列挙の
    /// 途中で`Cancellation.isRequestedInCurrentScope`を見る)。「今すぐ更新」の連打で走査が丸ごと並走しないため。
    /// 呼び出し側は`FileSystem.run`の上で走らせる(2026-10-04 の監査 §2-4。以前は`Task.detached`で、借りたスレッドの外の
    /// `Task.isCancelled`を見ていた ―― FileSystem の上では`Task.isCancelled`は常に false なので、旗のほうを読む)。
    ///
    /// ■ コンテナは 1 回だけ辿る(2026-09-25 の監査)
    /// 内訳のフォルダはどれもコンテナの中にある。以前はコンテナ全体を辿った後、内訳のフォルダをもう一度 1 つずつ辿っていた
    /// (サムネイルのキャッシュの数万ファイルを 15 秒ごとに 2 度ずつ stat)。今はコンテナを辿りながら、ファイルをそれが入っている
    /// 内訳へ振り分ける。コンテナの外にある内訳(テストや、サンドボックスでない実行)だけ、今までどおり別に辿る。
    /// 「無い」(nil)と「空」(0)の区別は、内訳のフォルダがあるかどうかで決める(今までと同じ)。
    ///
    /// ■ この起動の一時ファイルは 2 つに分ける(2026-10-11)
    /// `.staged`(ネットワークボリュームの本の手元の写し。StagedFileSource)とそれ以外(入れ子の書庫の展開物)。以前は 1 つの
    /// 「一時ファイル」で、説明は入れ子の書庫のことしか書いていなかった。
    static func scan(_ locations: Locations, using access: borrowing FileAccess) -> StorageUsage? {
        let rootPath = comparablePath(locations.containerRoot)
        // 内訳のフォルダがあれば 0 から数え始める。コンテナの中にあれば、下の 1 回の走査で振り分けるための接頭辞を持つ。
        func bucket(_ directory: URL?, _ access: borrowing FileAccess) -> Bucket {
            guard let directory, isExistingDirectory(directory, access) else { return Bucket(directory: directory) }
            let path = comparablePath(directory)
            guard path.hasPrefix(rootPath + "/") else { return Bucket(directory: directory, size: directorySize(at: directory, access)) }
            return Bucket(directory: directory, size: DirectorySize(bytes: 0, fileCount: 0), prefix: path)
        }
        enum Name: CaseIterable {
            case thumbnails, pageLists, covers, coverSources, tiles, fileBrowserThumbnails,
                 smartLibrary, metadataRules, metadataCorpus, preferences
        }
        func directory(_ name: Name) -> URL? {
            switch name {
            case .thumbnails: locations.thumbnailCacheDirectory
            case .pageLists: locations.pageListCacheDirectory
            case .covers: locations.collectionCoverDirectory
            case .coverSources: locations.collectionCoverSourceDirectory
            case .tiles: locations.collectionTileDirectory
            case .fileBrowserThumbnails: locations.fileBrowserThumbnailCacheDirectory
            case .smartLibrary: locations.smartLibraryCatalogDirectory
            case .metadataRules: locations.metadataRulesDirectory
            case .metadataCorpus: locations.metadataCorpusDirectory
            case .preferences: locations.preferencesDirectory
            }
        }
        var buckets: [Name: Bucket] = [:]
        for name in Name.allCases { buckets[name] = bucket(directory(name), access) }
        // 一時フォルダ(この起動の一時の項目・前の起動の残り)は窓口が 1 回の走査で数える(`FileAccess.temporaryUsage`。段 5 ――
        // 以前はここで一時フォルダの中を数え、残りの判定もしていた)。コンテナの中にあれば、下の走査ではその下へ降りずに合計へ足す。
        guard let temporary = access.temporaryUsage(
            root: locations.temporaryRoot, session: locations.sessionTemporaryDirectory
        ) else { return nil }
        let temporaryRootPath = comparablePath(locations.temporaryRoot)
        let temporaryIsInside = temporaryRootPath.hasPrefix(rootPath + "/")
        let prefixed = Name.allCases.compactMap { name in buckets[name]?.prefix.map { (name, $0) } }

        var container: DirectorySize?
        if isExistingDirectory(locations.containerRoot, access) {
            var total = DirectorySize(bytes: temporaryIsInside ? temporary.totalBytes : 0, fileCount: 0)
            do {
                try access.forEachItem(in: locations.containerRoot, Self.walkOptions, Self.sizeFields) { item in
                    if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                    // 種類を読めなかった項目とリンクは数えない(以前の `resourceValues` の失敗・`isSymbolicLink` と同じ)。
                    guard let kind = item.info.kind, kind != .symbolicLink else { return .continue }
                    guard kind == .file else {
                        return temporaryIsInside && comparablePath(item.url) == temporaryRootPath ? .skipDescendants : .continue
                    }
                    let size = DiskFootprint.bytes(item.info)
                    total.bytes += size
                    total.fileCount += 1
                    let path = comparablePath(item.url)
                    if let (name, _) = prefixed.first(where: { path.hasPrefix($0.1 + "/") }) {
                        buckets[name]?.size?.bytes += size
                        buckets[name]?.size?.fileCount += 1
                    }
                    return .continue
                }
                container = total
            } catch is CancellationError {
                return nil
            } catch {
                // コンテナを辿れなかった(以前の `enumerator` が nil)。
            }
        }
        guard !Cancellation.isRequestedInCurrentScope else { return nil }
        func bytes(_ name: Name) -> Int? { buckets[name]?.size?.bytes }
        return StorageUsage(
            containerBytes: container.map(\.bytes),
            nestedTemporaryBytes: temporary.nestedBytes,
            nestedTemporaryFileCount: temporary.nestedFileCount,
            stagedTemporaryBytes: temporary.stagedBytes,
            stagedTemporaryFileCount: temporary.stagedFileCount,
            staleTemporaryBytes: temporary.staleBytes,
            staleTemporaryEntryCount: temporary.staleEntryCount,
            thumbnailCacheBytes: bytes(.thumbnails),
            pageListCacheBytes: bytes(.pageLists),
            collectionCoverBytes: bytes(.covers),
            collectionCoverSourceBytes: bytes(.coverSources),
            collectionTileBytes: bytes(.tiles),
            fileBrowserThumbnailCacheBytes: bytes(.fileBrowserThumbnails),
            smartLibraryCatalogBytes: bytes(.smartLibrary),
            metadataRulesBytes: bytes(.metadataRules),
            metadataCorpusBytes: bytes(.metadataCorpus),
            databaseBytes: databaseSize(storeURL: locations.databaseStoreURL, access),
            preferencesBytes: bytes(.preferences),
            scannedAt: Date()
        )
    }

    /// 前方一致で比べるためのパス。揃え方(`/private` の有無・末尾の `/` ほか)は共通部品の `PlaceKey`(2026-12-13 に引き取った)。
    private static func comparablePath(_ url: URL) -> String {
        PlaceKey(url).value
    }

    /// フォルダがあるか(リンクの先で見る ―― 以前の `fileExists(atPath:isDirectory:)` と同じ)。
    private static func isExistingDirectory(_ url: URL, _ access: borrowing FileAccess) -> Bool {
        (try? access.info(url, followingLinks: true, [.kind]).get())?.kind == .folder
    }

    private struct DirectorySize {
        var bytes: Int
        var fileCount: Int
    }

    /// 辿り方(以前の `enumerator(options: [])` と同じく隠し項目もパッケージの中も)と読む欄。
    private static let walkOptions = ListOptions(descends: true, includesHidden: true, descendsIntoPackages: true)
    private static let sizeFields: ItemFields = DiskFootprint.fields.union(.kind)

    /// ディレクトリが存在しなければnil(「無い」と「空」を区別する)。
    private static func directorySize(at directory: URL, _ access: borrowing FileAccess) -> DirectorySize? {
        guard isExistingDirectory(directory, access) else { return nil }
        var total = 0
        var count = 0
        do {
            try access.forEachItem(in: directory, walkOptions, sizeFields) { item in
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                guard item.info.kind == .file else { return .continue }
                total += DiskFootprint.bytes(item.info)
                count += 1
                return .continue
            }
        } catch {
            // 中止なら nil。辿れなかった(以前の `enumerator` が nil)のも nil。
            return nil
        }
        return DirectorySize(bytes: total, fileCount: count)
    }

    /// ストア本体が無ければnil。WAL/SHMは無いことも普通なので、あるぶんだけ足す。
    private static func databaseSize(storeURL: URL, _ access: borrowing FileAccess) -> Int? {
        guard let base = DiskFootprint.bytes(of: storeURL, access: access) else { return nil }
        let directory = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        return base
            + (DiskFootprint.bytes(of: directory.appendingPathComponent(name + "-wal"), access: access) ?? 0)
            + (DiskFootprint.bytes(of: directory.appendingPathComponent(name + "-shm"), access: access) ?? 0)
    }
}
