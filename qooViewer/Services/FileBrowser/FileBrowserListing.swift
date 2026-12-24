import Foundation
import UniformTypeIdentifiers

/// ファイルブラウザの一覧の1行(改善要望7 段階3、2026-09-13)。
///
/// サイドパネルのフォルダブラウザ(DirectoryBrowser.Entry)と同じく、**表示・並べ替え・絞り込みに
/// 要る値を読み込みの時点で全部持つ**。以後は画面の側で一切ディスクに触らない ―― 触ると、
/// 絞り込みの1文字ごと・行の描画ごとに全件のI/Oが走る(あちらで実際に起きた)。
///
/// あちらとの違い:
/// - **すべてのファイルを出す**(あちらは開ける本だけ)。Finderの代わりなので。
/// - **サブフォルダの中を見ない**(「直下に画像があるか」を調べない)。1フォルダを開くたびに
///   子フォルダの数だけ列挙が増えるうえ、`~/Library`の保護領域へ降りた瞬間にTCCのダイアログが
///   出る(qooLibraryで実際に「開くだけで次々出る」になった。検討メモ §3.3)。
///   画像フォルダかどうかは「開く」を選んだときに1回だけ調べる。
nonisolated struct FileBrowserEntry: Identifiable, Hashable, Sendable, FolderBrowserSortable {
    let url: URL
    let displayName: String
    /// フォルダ(パッケージも含む。`.app`は`true`)。
    let isDirectory: Bool
    /// パッケージ(`.app`、`.photoslibrary`など)。**中へは降りない**(Finderと同じ。
    /// 写真ライブラリの中を覗くと出るTCCも止まる)。
    let isPackage: Bool
    let isSymbolicLink: Bool
    /// コンピュータ(ボリューム一覧)の行。
    let isVolume: Bool
    /// ファイルのサイズ。フォルダは常に nil(Finderと同じく中身を合計しない)。
    let fileSize: Int64?
    /// Finderの「種類」。拡張子ごとに1回だけ問い合わせた値(FileBrowserListing.typeDescription)。
    let typeDescription: String?
    let creationDate: Date?
    let modificationDate: Date?
    /// 隠しファイル(名前が`.`で始まる・`UF_HIDDEN`)。「隠しファイルを表示」(⇧⌘.)にしているときだけ一覧に入り、
    /// Finder と同じく淡く描く(2026-09-27)。
    var isHidden = false
    /// Finder のエイリアス(`isAliasFileKey`。OS は記号リンクにも true を返す)。記号リンクと同じく、アイコンは先の項目のもの
    /// (`BookThumbnailer.Kind.alias`。2026-09-29)。ふつうのファイルとして扱う(コピー・削除・名前の変更は Finder と同じくファイル自身)。
    var isAliasFile = false
    /// コンピュータ(ボリューム一覧)の行で、アンマウントできるボリューム(`VolumeUnmounting.unmountableMountPoints`。外付け・
    /// ネットワーク越し)。右クリックの「“名前”を取り出す」とツリーの取り出しの印を出す(2026-10-27)。
    var isUnmountable = false

    /// 記号リンクか Finder のエイリアス。先の項目として扱う操作は `FileBrowserState.effective(_:)`(docs/15「記号リンクとエイリアスの先」)。
    var isLink: Bool { isSymbolicLink || isAliasFile }

    /// Finder のエイリアスのファイル(記号リンクではない)。圧縮では先の実体を入れる(ユーザーの判断 2026-09-29。docs/15「記号リンクとエイリアスの先」)。
    var isFinderAlias: Bool { isAliasFile && !isSymbolicLink }

    /// 「同じ項目のまま中身が変わっていないか」の鍵(パスと更新日時)。記号リンク・エイリアスの先の控え(`FileBrowserState.linkTargets`)と
    /// リストのシステムのアイコン(`FileBrowserListSystemIcons`)が同じ規則で使う(レビュー 2026-09-29: 3 か所で同じ式を書いていた)。
    var identityKey: String { "\(id)|\(modificationDate?.timeIntervalSinceReferenceDate ?? 0)" }

    /// 選択・スクロール先の鍵。**末尾の`/`を持たないパス**(FileBrowserState.id(for:))。
    /// 列挙はフォルダのURLを末尾`/`付きで返し、外から渡されるURLは付いていないことが多いので、
    /// URLの`==`で突き合わせると同じ項目が別物になる。
    var id: String { url.path }

    /// 中へ移動できるフォルダ(パッケージではないフォルダ)。
    var isNavigableFolder: Bool { isDirectory && !isPackage }

    /// 並べ替えの「フォルダを上に」でフォルダの側に寄せるか(パッケージはファイルの側。Finderと同じ)。
    var sortsAsFolder: Bool { isNavigableFolder }

    /// qooViewer で本として開けるファイル(書庫・PDF・EPUB・画像)。フォルダは含まない
    /// (画像フォルダかどうかは開くときに調べる。型コメント参照)。
    var opensAsBook: Bool {
        guard !isDirectory else { return false }
        let name = url.lastPathComponent
        return isArchiveFile(name) || isPDFFile(name) || isEpubFile(name) || isImageFile(name)
    }

    /// ファイルブラウザで展開できる書庫(zip / cbz / epub / rar / cbr / 7z / cb7。段階 6)。判定は拡張子だけ
    /// (中身が違えば展開するときに「読めません」と伝える)。
    var isExtractableArchive: Bool {
        !isDirectory && archiveKind(forFileName: url.lastPathComponent) != nil
    }
}

/// 一覧の読み込みに失敗した理由。右ペインの中央の案内を出し分ける。
nonisolated enum FileBrowserLoadError: Error, Equatable, Sendable {
    /// 読む権限が無い(サンドボックス・TCC)。「アクセスを許可…」を出す。
    case needsAccess
    /// フォルダが無い(消された・移された)。状態は祖先へ退避する。
    case notFound
    /// 繋がっていないボリューム上のフォルダ。
    case volumeUnavailable
    /// それ以外。`localizedDescription`をそのまま見せる。
    case other(String)

    static func classify(_ error: Error, folder: URL, mountTable: VolumeTable = FileSystem.volumes()) -> FileBrowserLoadError {
        if let loadError = error as? FileBrowserLoadError { return loadError }
        if let problem = error as? ItemProblem {
            switch problem {
            case .notPermitted: return .needsAccess
            case .notFound: return mountTable.isOnDisconnectedVolume(folder) ? .volumeUnavailable : .notFound
            default: return .other(problem.localizedDescription)
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileReadNoPermissionError:
                return .needsAccess
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return mountTable.isOnDisconnectedVolume(folder) ? .volumeUnavailable : .notFound
            default:
                break
            }
        }
        let posix = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
            $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil
        } ?? (nsError.domain == NSPOSIXErrorDomain ? Int32(nsError.code) : nil)
        switch posix {
        case EPERM, EACCES:
            return .needsAccess
        case ENOENT, ENOTDIR:
            return mountTable.isOnDisconnectedVolume(folder) ? .volumeUnavailable : .notFound
        default:
            return .other(nsError.localizedDescription)
        }
    }
}

/// ファイルブラウザの一覧を読む(改善要望7 段階3)。**ブロッキングする処理なので必ず`FileSystem`の上から呼ぶ**
/// (`DirectoryBrowser.listingAsync`は`Task.detached`で、応答しない共有で協調プールごと止まる ――
/// FileSystemの型コメント)。
nonisolated enum FileBrowserListing {
    /// 一覧と一緒に読む欄(窓口が列挙と一緒に先読みさせる。**ここに無い欄を後から読むと、1件ごとの往復になる** ―― qooLibrary 実測)。
    /// 種類(`typeDescription`)だけは拡張子ごとに1回で済むので含めない。
    static let listedFields: ItemFields = [.kind, .package, .alias, .localizedName, .totalSize, .fileSize, .dates, .hidden]

    /// フォルダの直下を読む。隠しファイルは既定では出さない(Finderの既定と同じ)。
    ///
    /// `contentsOfDirectory`ではなく`enumerator`: APFSで約3倍速い(検討メモ §12)。その代わり、
    /// 列挙の入口で失敗したことは例外ではなくエラーハンドラで知らされるので、ここで拾って投げ直す。
    /// - Parameter includesHidden: 隠しファイルも出す(表示メニュー「隠しファイルを表示」⇧⌘.。2026-09-27)。そのときも
    ///   `.DS_Store`だけは出さない ―― Finder も隠しファイルを表示しているときに出さない、Finder 自身の控えのファイル。
    ///   **このアプリ自身の作業中のもの(`.qooViewer-` で始まる名前)も出さない**(2026-09-27 の監査): コピーの途中の写し・圧縮と
    ///   展開の途中・書き出しの途中の一時ファイル、「置き換え」で退避した元の項目(`ReplaceBackupJournal` が起動時に戻す)。
    ///   一覧に出すと、別のウインドウから動かす・消す・開くことができ、置き換えの取り消しや起動時の復旧が戻し先を失った。
    /// 隠しファイルを表示していても出さない名前(`entries(in:includesHidden:)` のコメント)。
    static func isHiddenEvenWhenShowingHidden(_ name: String) -> Bool {
        name == ".DS_Store" || name.hasPrefix(appWorkingItemPrefix)
    }

    /// このアプリの作業中の項目の名前の頭(FileCopyEngine.stagingPrefix・作業フォルダの `WorkPurpose.prefix`・
    /// FileItems.replaceHolderPrefix・書き出しの一時ファイルに共通)。
    static let appWorkingItemPrefix = ".qooViewer-"

    /// - Parameter foldersOnly: 中へ移動できるフォルダ(`isNavigableFolder`)の行だけを組み立てる(ツリーの子。ファイルの行は種類の
    ///   問い合わせまでして作ってから捨てていた ―― 2026-10-05 の効率の監査 B13)。返る行は、全部を組み立ててから `isNavigableFolder` で
    ///   絞ったものと同じ。
    static func entries(
        in folder: URL, includesHidden: Bool = false, foldersOnly: Bool = false, access: borrowing FileAccess
    ) throws -> [FileBrowserEntry] {
        var kindCache: [String: String] = [:]
        var result: [FileBrowserEntry] = []
        // 子の 1 件が読めないだけなら続ける(その行は属性の欠けた行になる)。根が無い・読めなければ窓口が投げる。
        try access.forEachItem(in: folder, ListOptions(includesHidden: includesHidden), listedFields) { item in
            if includesHidden, Self.isHiddenEvenWhenShowingHidden(item.name) { return .continue }
            // `makeEntry` と同じ決め方(先読み済みの値。読めなければ URL の綴り)。
            if foldersOnly, !(item.info.kind.map { $0 == .folder } ?? item.url.hasDirectoryPath) || item.info.isPackage == true {
                return .continue
            }
            result.append(makeEntry(item.url, info: item.info, kindCache: &kindCache, access: access))
            return .continue
        }
        // 読めないフォルダを空と取り違えない(列挙器がエラーハンドラを呼ばない場合への保険)。
        if result.isEmpty, case .success(let info) = access.info(folder, followingLinks: true, [.accessibility]),
           info.isReadable == false {
            throw ItemProblem.notPermitted
        }
        return result
    }

    /// 項目の表示名(2026-12-18 にまとめた。ファイルブラウザ・サイドパネルのフォルダ一覧・現在地の見出し・フォルダの許可の一覧が
    /// それぞれ同じ決め方を書いていた。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B13)。Finder の表示名
    /// (`localizedName`)が読めていればそれ、無ければ綴りの最後の成分(ボリュームのルートは "/" や空になるので、そのときはパス)。
    static func displayName(localizedName: String?, of url: URL) -> String {
        if let localizedName, !localizedName.isEmpty { return localizedName }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    /// 一覧を通さず 1 つの項目の表示名を求める(現在地の見出し・フォルダの許可の一覧)。**ブロッキングする**(FileSystem の上で)。
    /// ネットワークボリュームの上と、繋がっていないボリュームの上では問い合わせずに綴りの名前を使う(応答しない共有で止まらない ――
    /// 2026-10-04 の監査 ST-16。共有のルートはマウントポイントの名前 = 共有の名前で足りる)。
    static func displayName(of url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess) -> String {
        guard !mounts.traits(of: url).mayStall, !mounts.isOnDisconnectedVolume(url) else {
            return displayName(localizedName: nil, of: url)
        }
        return displayName(localizedName: (try? access.info(url, followingLinks: false, [.localizedName]).get())?.localizedName, of: url)
    }

    /// 1行ぶんを組み立てる(一覧が読んだ欄から。項目を 1 つだけ組むときは下の `makeEntry(_:kindCache:access:)`)。
    /// 読めなかった欄は URL の綴りで代える。
    static func makeEntry(_ url: URL, info: ItemInfo?, kindCache: inout [String: String], access: borrowing FileAccess) -> FileBrowserEntry {
        let isDirectory = info?.kind.map { $0 == .folder } ?? url.hasDirectoryPath
        let isPackage = info?.isPackage ?? false
        let name = displayName(localizedName: info?.localizedName, of: url)
        return FileBrowserEntry(
            url: url,
            displayName: name,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isSymbolicLink: info?.kind == .symbolicLink,
            isVolume: false,
            fileSize: isDirectory && !isPackage ? nil : (info?.totalSize ?? info?.fileSize).map(Int64.init),
            typeDescription: typeDescription(
                for: url, isDirectory: isDirectory, isPackage: isPackage, isLink: info?.isAlias ?? false,
                cache: &kindCache, access: access
            ),
            creationDate: info?.created,
            modificationDate: info?.modified,
            isHidden: info?.isHidden ?? url.lastPathComponent.hasPrefix("."),
            isAliasFile: info?.isAlias ?? false
        )
    }

    /// 項目 1 つの行(一覧の外から ―― 選んだ項目・最近の項目)。**ブロッキングする**(FileSystem の上で)。
    static func makeEntry(_ url: URL, kindCache: inout [String: String], access: borrowing FileAccess) -> FileBrowserEntry {
        let info = try? access.info(url, followingLinks: false, listedFields).get()
        return makeEntry(url, info: info, kindCache: &kindCache, access: access)
    }

    /// 「コンピュータ」に並べるボリューム。マウント表から作り、**ネットワーク越しのボリュームには
    /// 触らない**(名前の問い合わせも、応答しない共有では戻ってこない)。
    ///
    /// 出すのは起動ボリューム(`/`)と`/Volumes/`直下のうち、Finderに出すもの(`MNT_DONTBROWSE`でない)
    /// だけ。`/System/Volumes/Data`やTime Machineのスナップショット、`-nobrowse`で付けたディスク
    /// イメージは出ない(Finderと同じ)。アンマウントできるか(`isUnmountable`)もここで決める(ローカルのボリュームには
    /// 問い合わせるので、ほかと同じく **FileSystem の上で呼ぶ**)。
    static func volumeEntries(mountTable: VolumeTable, access: borrowing FileAccess) -> [FileBrowserEntry] {
        let volumeKind = UTType.volume.localizedDescription
        let entries: [FileBrowserEntry] = mountTable.browsable.compactMap { volume in
            guard volume.rootPath == "/" || PlaceKey.volumeRoot(of: volume.rootPath) == volume.rootPath else { return nil }
            let url = volume.root
            // 表示名は窓口が読んで持つもの(`VolumeInfo.name`。パスバー・ウインドウのタイトルと同じ出どころ)。読む前は綴りの名前。
            var name = volume.name ?? (volume.rootPath == "/" ? "/" : url.lastPathComponent)
            var creationDate: Date?
            var modificationDate: Date?
            if !volume.traits.mayStall,
               case .success(let info) = access.info(url, followingLinks: false, [.localizedName, .dates]) {
                if volume.name == nil, let localized = info.localizedName { name = localized }
                creationDate = info.created
                modificationDate = info.modified
            }
            return FileBrowserEntry(
                url: url, displayName: name, isDirectory: true, isPackage: false, isSymbolicLink: false,
                isVolume: true, fileSize: nil,
                typeDescription: volumeKind,
                creationDate: creationDate, modificationDate: modificationDate
            )
        }
        let unmountable = VolumeUnmounting.unmountableMountPoints(of: entries.map(\.url), mountTable: mountTable, access: access)
        guard !unmountable.isEmpty else { return entries }
        return entries.map { entry in
            var entry = entry
            entry.isUnmountable = unmountable.contains(entry.url.standardizedFileURL.path)
            return entry
        }
    }

    /// 絞り込み(検索欄。現フォルダの中だけ ―― 決定事項 Q9)。照合の規則はウェルカム画面の検索と同じ
    /// (LibrarySearchQuery)。
    static func filtered(_ entries: [FileBrowserEntry], by text: String) -> [FileBrowserEntry] {
        guard let query = LibrarySearchQuery(text) else { return entries }
        return entries.filter { query.matches(normalized: LibrarySearchQuery.normalized($0.displayName)) }
    }

    /// 上と同じ絞り込みを、照合用に畳んだ名前(`entries` と同じ並び)を受け取って行う(FileBrowserState が 1 度だけ畳んで使い回す ――
    /// 畳むのは 1 件数マイクロ秒で、数万件のフォルダでは 1 文字打つたびに数十ミリ秒になった。2026-09-25 の監査)。
    static func filtered(
        _ entries: [FileBrowserEntry], normalizedNames: [String], by text: String
    ) -> [FileBrowserEntry] {
        guard let query = LibrarySearchQuery(text) else { return entries }
        guard normalizedNames.count == entries.count else { return filtered(entries, by: text) }
        return zip(entries, normalizedNames).compactMap { query.matches(normalized: $1) ? $0 : nil }
    }

    /// 実際のホームフォルダ。**`FileManager.homeDirectoryForCurrentUser`はサンドボックスではコンテナを
    /// 返す**ので、パスワードデータベースから引く(qooLibrary 実測)。
    static func realHomeDirectory() -> URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// `url`から上へたどって、最初に実在するフォルダ。消えたフォルダを表示していたときの退避先。
    /// ボリュームごと外れていれば nil(= コンピュータへ)。**ブロッキングするのでFileSystemの上で。**
    static func nearestExistingAncestor(
        of url: URL, mountTable: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
    ) -> URL? {
        if mountTable.isOnDisconnectedVolume(url) { return nil }
        return FileOperationPreflight.nearestExistingFolder(atOrAbove: url.deletingLastPathComponent(), access: access)
    }

    /// Finderの「種類」。拡張子ごとに1回だけ LaunchServices へ問い合わせる(1 つの一覧に出る拡張子は数種類しかないのに、
    /// 問い合わせはファイル 1 件ごとになるので、数千件のフォルダでは控えの有無が体感差になる)。パッケージ(`.app` など。一覧からは
    /// フォルダとして返るが種類は別物)は素のフォルダと分ける。サイドパネルのフォルダ一覧(DirectoryBrowser)もこれを使う
    /// (2026-12-18 にまとめた。サイドパネルの写しはリンクの鍵を分けておらず、下の isLink の直しが届いていなかった)。
    ///
    /// **文字列はOSの言語で返る**(環境設定の表示言語には従わない)。LaunchServicesの説明文を
    /// アプリの言語で引く手段が無いため。Finderの「種類」列と同じ文字列になる、というほうを取った。
    /// - Parameter isLink: 記号リンク・エイリアス(`isAliasFileKey`)。種類は「エイリアス」で、拡張子には依らない ―― 鍵を分けないと、
    ///   同じ拡張子の実体とリンクが混じったとき先に出た方の種類が両方に付いた(記号リンク「a.cbz」の後の「book.cbz」が「エイリアス」。
    ///   レビュー 2026-09-29)。
    static func typeDescription(
        for url: URL, isDirectory: Bool, isPackage: Bool, isLink: Bool = false,
        cache: inout [String: String], access: borrowing FileAccess
    ) -> String? {
        let prefix = isLink ? "a:" : (isPackage ? "p:" : (isDirectory ? "d:" : "f:"))
        let key = prefix + (isLink ? "" : url.pathExtension.lowercased())
        if let cached = cache[key] { return cached }
        let description: String?
        if isDirectory, !isPackage, !isLink {
            description = UTType.folder.localizedDescription
        } else {
            description = (try? access.info(url, followingLinks: false, [.typeDescription]).get())?.typeDescription
        }
        if let description { cache[key] = description }
        return description
    }
}
