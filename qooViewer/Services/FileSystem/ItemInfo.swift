import Foundation

/// ファイルシステムの口が失敗した**事実**(ファイルシステムの窓口。計画 fs-commonization の表 3 の `ItemProblem`)。
///
/// errno・NSError の番号は窓口の中だけで読み、機能にはこの意味で渡す(機能が今分けている番号を 1 か所で写す ―― `init(errno:)`)。
/// 項目が消えたのか・ボリュームが繋がっていないのか・移ったのかの判定は同定の窓口(`ItemStatus`)のまま。
/// `other` の文は利用者に見せる・記録に残すためだけのもの(OS の説明。分岐に使わない)。
nonisolated enum ItemProblem: Error, Sendable, Equatable {
    case notFound
    case notPermitted
    case exists
    case noSpace
    case readOnlyVolume
    case nameTooLong
    case tooLarge
    case inUse
    case notSupported
    case tooManyLinks
    case invalid
    case ioError
    case timedOut(seconds: Double)
    /// 別のボリュームへの名前の変更(EXDEV)。写して消すかは呼んだ側(`FileItems`)が決める(段 6)。
    case crossesVolumes
    /// 写す口(`copyItem`)が、元が運ぶ間に変わったので置かずに止めた(`MoveVerification`。段 6)。
    case changedWhileCopying
    case other(message: String)

    /// errno の写し。機能が分けている番号だけを名前の付いた場合にし、残りは OS の説明を持つ `other`。
    /// `ETIMEDOUT` は機能が分けていない(2026-12-17 に grep で 0 件)ので `other` ―― `timedOut` は窓口の期限(`withDeadline`)が使う。
    /// - Parameter path: 失敗した項目(分かるとき。`ReadProgress.note`)。
    init(errno code: Int32, at path: String? = nil) {
        // 応答しない共有は、戻らないだけでなく、こうした失敗を返すことがある。
        switch code {
        case ETIMEDOUT, ENOTCONN, ECONNRESET, ECONNABORTED, ECONNREFUSED, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH:
            Cancellation.currentProgress?.note(.connection, at: path)
        case EIO, ENXIO, ENODEV, ESTALE: Cancellation.currentProgress?.note(.item, at: path)
        default: break
        }
        switch code {
        case ENOENT, ENOTDIR: self = .notFound
        case EACCES, EPERM: self = .notPermitted
        case EEXIST: self = .exists
        case ENOSPC, EDQUOT: self = .noSpace
        case EROFS: self = .readOnlyVolume
        case ENAMETOOLONG: self = .nameTooLong
        case EFBIG: self = .tooLarge
        case ENOTEMPTY, EBUSY: self = .inUse
        case ENOTSUP: self = .notSupported
        case ELOOP: self = .tooManyLinks
        case EINVAL: self = .invalid
        case EIO: self = .ioError
        case EXDEV: self = .crossesVolumes
        default: self = .other(message: NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription)
        }
    }
}

nonisolated extension ItemProblem: LocalizedError {
    /// 利用者に見せる説明(OS の説明。名前の付いた場合は、その代表の errno の説明)。
    var errorDescription: String? {
        if case .other(let message) = self { return message }
        // 期限(`FileSystem.withDeadline`)は、以前それを投げていた `FileOperationError.timedOut` と同じ文(段 6 で窓口の型へ)。
        if case .timedOut(let seconds) = self {
            let shown = seconds < 1 ? String(format: "%.1f", seconds) : String(Int(seconds))
            return AppLanguage.currentLocale.text("The volume didn’t respond within %@ seconds.", shown)
        }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(representativeErrno)).localizedDescription
    }

    /// 名前の付いた場合の代表の errno(`other` は `EIO`)。errno の文(`strerror`)で失敗を伝える所 ―― Finder のタグの書き込み ―― が使う。
    var representativeErrno: Int32 {
        switch self {
        case .notFound: ENOENT
        case .notPermitted: EACCES
        case .exists: EEXIST
        case .noSpace: ENOSPC
        case .readOnlyVolume: EROFS
        case .nameTooLong: ENAMETOOLONG
        case .tooLarge: EFBIG
        case .inUse: EBUSY
        case .notSupported: ENOTSUP
        case .tooManyLinks: ELOOP
        case .invalid: EINVAL
        case .ioError, .other, .changedWhileCopying: EIO
        case .timedOut: ETIMEDOUT
        case .crossesVolumes: EXDEV
        }
    }
}

// MARK: - 項目の情報(表 3 の info・ItemInfo)

/// 項目の種類(`stat`・`lstat` の `st_mode`)。パッケージ・エイリアスかは `ItemInfo.isPackage`・`isAlias`(Foundation の判定)。
nonisolated enum ItemKind: Sendable, Equatable {
    case file
    case folder
    case symbolicLink
    case other
}

/// 項目の印(`st_flags`)。
nonisolated struct ItemFlags: OptionSet, Sendable, Equatable {
    let rawValue: UInt8
    /// UF_HIDDEN(点で始まる名前は含まない ―― それも含むのは `ItemInfo.isHidden`)。
    static let hidden = ItemFlags(rawValue: 1 << 0)
    /// UF_IMMUTABLE(Finder の「ロック」)。
    static let immutable = ItemFlags(rawValue: 1 << 1)
    /// SF_DATALESS(中身が手元に無い ―― iCloud などで追い出されたファイル)。
    static let dataless = ItemFlags(rawValue: 1 << 2)
    /// UF_APPEND。
    static let appendOnly = ItemFlags(rawValue: 1 << 3)
}

/// 時刻を秒とナノ秒のまま(`stat` の timespec)。保存データの指紋・比べる所は `Date` に直さずこれで比べる(丸めで値が変わらない)。
nonisolated struct ItemTimestamp: Sendable, Equatable, Hashable {
    let seconds: Int
    let nanoseconds: Int
}

/// `info` で読む欄。読む API は欄ごとに決まっていて(下)、読まない欄は `ItemInfo` で nil。
///
/// - `stat`・`lstat`(`followingLinks` が true なら `stat`、false なら `lstat`): `kind`・`size`・`node`・`flags`・`timestamps`・`permissions`
/// - 渡された URL の `resourceValues`(**リンクは辿らない** ―― Foundation の決まり。URL の持つ値の写しの扱いも今と同じ):
///   `package`・`alias`・`hidden`・`fileSize`・`totalSize`・`allocatedSize`・`dates`・`localizedName`・`nameOnDisk`・`typeDescription`
/// - `access(2)`(リンクを辿る): `accessibility`
nonisolated struct ItemFields: OptionSet, Sendable {
    let rawValue: UInt32
    static let kind = ItemFields(rawValue: 1 << 0)
    static let size = ItemFields(rawValue: 1 << 1)
    static let node = ItemFields(rawValue: 1 << 2)
    static let flags = ItemFields(rawValue: 1 << 3)
    static let timestamps = ItemFields(rawValue: 1 << 4)
    static let permissions = ItemFields(rawValue: 1 << 5)
    static let package = ItemFields(rawValue: 1 << 6)
    static let alias = ItemFields(rawValue: 1 << 7)
    static let hidden = ItemFields(rawValue: 1 << 8)
    static let fileSize = ItemFields(rawValue: 1 << 9)
    static let totalSize = ItemFields(rawValue: 1 << 10)
    static let allocatedSize = ItemFields(rawValue: 1 << 11)
    static let dates = ItemFields(rawValue: 1 << 12)
    static let localizedName = ItemFields(rawValue: 1 << 13)
    static let nameOnDisk = ItemFields(rawValue: 1 << 14)
    static let typeDescription = ItemFields(rawValue: 1 << 15)
    static let accessibility = ItemFields(rawValue: 1 << 16)
    static let volume = ItemFields(rawValue: 1 << 17)

    /// `stat`・`lstat` で読む欄。
    static let fromStatus: ItemFields = [.kind, .size, .node, .flags, .timestamps, .permissions]
    /// `resourceValues` で読む欄。
    static let fromResourceValues: ItemFields = [
        .package, .alias, .hidden, .fileSize, .totalSize, .allocatedSize, .dates, .localizedName, .nameOnDisk, .typeDescription,
        .volume,
    ]
}

/// 項目の情報(表 3 の ItemInfo)。読まなかった欄・読めなかった欄は nil。
nonisolated struct ItemInfo: Sendable, Equatable {
    // `stat`・`lstat`
    var kind: ItemKind?
    /// `st_size`(フォルダ・リンクでも入る。ファイルだけの大きさは `fileSize`)。
    var size: Int64?
    /// ファイル番号とデバイス番号(`st_ino`・`st_dev`)。デバイス番号はマウント順で変わる ―― ボリュームを同定するのは `volumeUUID`。
    var inode: UInt64?
    var device: Int32?
    var flags: ItemFlags?
    var modifiedStamp: ItemTimestamp?
    var createdStamp: ItemTimestamp?
    var statusChangedStamp: ItemTimestamp?
    /// 権限の設定(所有者・グループ・その他のビット)だけで見て、書けるか(サンドボックスが断っているのかを `isWritable` と比べて知る)。
    var permissionsAllowWriting: Bool?
    /// 権限のビット(`st_mode` の下位 12 ビット。zip に書く ―― 段 6 の `ZipCompressor`)。
    var mode: UInt16?
    // `resourceValues`
    var isPackage: Bool?
    var isAlias: Bool?
    /// 隠し項目(点で始まる名前と UF_HIDDEN。`isHiddenKey`)。
    var isHidden: Bool?
    /// ファイルの大きさ(`fileSizeKey`。フォルダは nil)。
    var fileSize: Int?
    /// Finder と同じ大きさ(`totalFileSizeKey`)。
    var totalSize: Int?
    /// ディスクの使用量(`totalFileAllocatedSizeKey`、取れなければ `fileAllocatedSizeKey`)。
    var allocatedSize: Int?
    var created: Date?
    var modified: Date?
    var added: Date?
    var localizedName: String?
    /// ディスクに書かれた綴り(`nameKey`)。
    var nameOnDisk: String?
    var typeDescription: String?
    /// 載っているボリュームの UUID(`volumeUUIDStringKey`。持たないボリュームでは nil)。
    var volumeUUID: String?
    // `access(2)`
    var isReadable: Bool?
    var isWritable: Bool?
    var isTraversable: Bool?

    var isFolder: Bool { kind == .folder }
    /// Finder のエイリアスのファイルか(`isAliasFileKey` は記号リンクでも立つ)。
    var isAliasFile: Bool { isAlias == true && kind != .symbolicLink }
    /// 利用者に見せる大きさ(Finder と同じ数え方。取れなければファイルの大きさ)。
    var displaySize: Int64? { (totalSize ?? fileSize).map(Int64.init) }

    /// 書いている途中か、途中で止まった書きかけか(作成日の印。`PendingItem`)。欄は `timestamps` か `dates`。
    func isUnfinished(at url: URL) -> Bool {
        (createdStamp ?? created.map { ItemTimestamp($0) })?.marksUnfinished(at: url) ?? false
    }
}

nonisolated extension FileAccess {
    /// `url` の項目の種類(無い・読めないなら nil)。
    func kind(of url: URL, followingLinks: Bool) -> ItemKind? {
        (try? info(url, followingLinks: followingLinks, [.kind]).get())?.kind
    }

    /// パッケージ(.app など)か。リンクは辿らない。無い・読めないなら false。
    func isPackage(_ url: URL) -> Bool {
        (try? info(url, followingLinks: false, [.package]).get())?.isPackage == true
    }

    /// `url` の項目の情報(表 3 の info)。読む API は `ItemFields` のコメントのとおり欄ごとに決まっている。
    ///
    /// 失敗は `stat`・`lstat` の errno(`ItemFields.fromStatus` の欄を頼んだとき。頼まなかったときも、何も頼まなければ有無だけを
    /// `stat`・`lstat` で確かめる)。`resourceValues` の欄だけを頼んで読めなかったときは `.notFound` ではなく、Foundation の失敗を写す。
    func info(_ url: URL, followingLinks: Bool, _ fields: ItemFields = []) -> Result<ItemInfo, ItemProblem> {
        defer { Cancellation.noteProgress() }
        var info = ItemInfo()
        // パスは要るときだけ作る(`resourceValues` の欄だけなら作らない ―― 一覧が返した URL ではパスの組み立てが lstat より重く、
        // 2026-12-17 の段 4 の計測で、ボリュームの UUID だけを読む同定の識別子が前の 1.6 倍かかった)。
        // 窓口のパスは `path`(基準の URL を解いた絶対パス)。`path(percentEncoded:)` は macOS 15 では相対の URL(`Bundle` の
        // resourceURL から作った URL など)に相対の部分だけを返し、stat が「無い」になる(2026-12-18 の macOS 15 の CI。macOS 26 から解く)。
        lazy var path = url.path
        let readsStatus = !fields.isDisjoint(with: .fromStatus) || fields.isDisjoint(with: .fromResourceValues)
        if readsStatus {
            var status = stat()
            guard (followingLinks ? stat(path, &status) : lstat(path, &status)) == 0 else {
                return .failure(ItemProblem(errno: errno, at: path))
            }
            if fields.contains(.kind) { info.kind = Self.kind(of: status.st_mode) }
            if fields.contains(.size) { info.size = Int64(status.st_size) }
            if fields.contains(.node) {
                info.inode = UInt64(status.st_ino)
                info.device = status.st_dev
            }
            if fields.contains(.flags) {
                var flags: ItemFlags = []
                if status.st_flags & UInt32(UF_HIDDEN) != 0 { flags.insert(.hidden) }
                if status.st_flags & UInt32(UF_IMMUTABLE) != 0 { flags.insert(.immutable) }
                if status.st_flags & UInt32(SF_DATALESS) != 0 { flags.insert(.dataless) }
                if status.st_flags & UInt32(UF_APPEND) != 0 { flags.insert(.appendOnly) }
                info.flags = flags
            }
            if fields.contains(.timestamps) {
                info.modifiedStamp = ItemTimestamp(status.st_mtimespec)
                info.createdStamp = ItemTimestamp(status.st_birthtimespec)
                info.statusChangedStamp = ItemTimestamp(status.st_ctimespec)
            }
            if fields.contains(.permissions) {
                // モードビットだけで見た、このプロセスが書けるか(所有者ならその桁、グループの一員ならその桁、ほかはその他の桁。root は書ける)。
                // ACL は見ない(今の `FileBrowserOperations.posixModeAllowsWrite` と同じ)。
                let uid = geteuid()
                if uid == 0 {
                    info.permissionsAllowWriting = true
                } else {
                    if status.st_uid == uid {
                        info.permissionsAllowWriting = status.st_mode & S_IWUSR != 0
                    } else {
                        var groups = [gid_t](repeating: 0, count: Int(NGROUPS_MAX))
                        let count = getgroups(Int32(groups.count), &groups)
                        let isMember = status.st_gid == getegid() || (count > 0 && groups.prefix(Int(count)).contains(status.st_gid))
                        if isMember {
                            info.permissionsAllowWriting = status.st_mode & S_IWGRP != 0
                        } else {
                            info.permissionsAllowWriting = status.st_mode & S_IWOTH != 0
                        }
                    }
                }
                info.mode = UInt16(status.st_mode & 0o7777)
            }
        }
        let resourceFields = fields.intersection(.fromResourceValues)
        if !resourceFields.isEmpty {
            do {
                let values = try url.resourceValues(forKeys: Self.resourceKeys(for: resourceFields))
                Self.fill(&info, from: values, resourceFields)
            } catch {
                return .failure(ItemProblem(foundationError: error))
            }
        }
        if fields.contains(.accessibility) {
            info.isReadable = Foundation.access(path, R_OK) == 0
            info.isWritable = Foundation.access(path, W_OK) == 0
            info.isTraversable = Foundation.access(path, X_OK) == 0
        }
        return .success(info)
    }

    /// 向きの分からないパスから URL を作る。今までの向き無しの `URL(fileURLWithPath:)` そのもの(末尾が `/` ならそのままフォルダ、
    /// ほかは項目を確かめてフォルダなら末尾に `/`)。向き無しで作るのはアプリでここだけ(check-api-bans COD-35)。
    /// 自前の lstat で組み立てない: フォルダへのリンクの扱いが OS の版で違い(macOS 27 は辿らず `/` 無し、macOS 15 は辿って `/` 付き。
    /// 2026-12-18 の macOS 15 の CI)、今までと同じ URL にならない。向きの分かるパスは `FileSystem.fileURL(path:isFolder:)`(ファイルに触らない)。
    func fileURL(path: String) -> URL {
        URL(fileURLWithPath: path)
    }

    /// 在って書けないと分かるか(リンクの先で見る。書けるかは access(2))。無い・読めないなら false。
    func isKnownUnwritable(_ url: URL) -> Bool {
        (try? info(url, followingLinks: true, [.accessibility]).get())?.isWritable == false
    }

    /// 有無だけ(`info` の欄なし。`followingLinks` が true なら `stat` ―― 今の `fileExists(atPath:)` と同じ)。
    /// 項目そのものを問うなら false: リンクを辿ると、リンク切れのリンクを「無い」と誤る。
    func exists(_ url: URL, followingLinks: Bool) -> Bool {
        if case .success = info(url, followingLinks: followingLinks) { return true }
        return false
    }

    static func resourceKeys(for fields: ItemFields) -> Set<URLResourceKey> {
        var keys: Set<URLResourceKey> = []
        if fields.contains(.package) { keys.insert(.isPackageKey) }
        if fields.contains(.alias) { keys.insert(.isAliasFileKey) }
        if fields.contains(.hidden) { keys.insert(.isHiddenKey) }
        if fields.contains(.fileSize) { keys.insert(.fileSizeKey) }
        if fields.contains(.totalSize) { keys.insert(.totalFileSizeKey) }
        if fields.contains(.allocatedSize) { keys.formUnion([.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) }
        if fields.contains(.dates) { keys.formUnion([.creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]) }
        if fields.contains(.localizedName) { keys.insert(.localizedNameKey) }
        if fields.contains(.nameOnDisk) { keys.insert(.nameKey) }
        if fields.contains(.typeDescription) { keys.insert(.localizedTypeDescriptionKey) }
        if fields.contains(.volume) { keys.insert(.volumeUUIDStringKey) }
        return keys
    }

    /// `resourceValues` の欄を写す(`info` と、一覧が先読みした値の両方が使う)。
    static func fill(_ info: inout ItemInfo, from values: URLResourceValues, _ fields: ItemFields) {
        if fields.contains(.package) { info.isPackage = values.isPackage }
        if fields.contains(.alias) { info.isAlias = values.isAliasFile }
        if fields.contains(.hidden) { info.isHidden = values.isHidden }
        if fields.contains(.fileSize) { info.fileSize = values.fileSize }
        if fields.contains(.totalSize) { info.totalSize = values.totalFileSize }
        if fields.contains(.allocatedSize) {
            info.allocatedSize = values.totalFileAllocatedSize ?? values.fileAllocatedSize
        }
        if fields.contains(.dates) {
            info.created = values.creationDate
            info.modified = values.contentModificationDate
            info.added = values.addedToDirectoryDate
        }
        if fields.contains(.localizedName) { info.localizedName = values.localizedName }
        if fields.contains(.nameOnDisk) { info.nameOnDisk = values.name }
        if fields.contains(.typeDescription) { info.typeDescription = values.localizedTypeDescription }
        if fields.contains(.volume) { info.volumeUUID = values.volumeUUIDString }
    }
}

nonisolated extension ItemTimestamp {
    /// 書いている途中の項目の作成日(macOS の「作業中」の日付 ―― Finder.h の `kMagicBusyCreationDate`、0x4F3AFDB0)。
    static let unfinished = ItemTimestamp(seconds: -753_578_704, nanoseconds: 0)
    /// FAT32・exFAT は 1980 年より前を持てない(FAT32 では 2082 年に化けた ―― 実測)ので、1980 年 1 月 1 日の決まった時刻。
    static let unfinishedOnFAT = ItemTimestamp(seconds: 315_576_000, nanoseconds: 0)

    /// `url` の項目の作成日がこれなら、書いている途中か(`PendingItem`)。
    func marksUnfinished(at url: URL) -> Bool {
        seconds == Self.unfinished.seconds
            || seconds == Self.unfinishedOnFAT.seconds && !FileSystem.volumes().traits(of: url).tracksStatusChange
    }

    init(_ time: timespec) {
        seconds = time.tv_sec
        nanoseconds = time.tv_nsec
    }

    /// `FileManager.attributesOfItem` の日時と**ビットまで同じ** `Date`(基準日を先に引いてから足す ―― 1970 年起点で足すと
    /// 2 万件の実測で約半数が最下位の桁で違った、2026-12-17)。保存した日時(ページ一覧のキャッシュの指紋)と比べるので、ほかの式にしない。
    var date: Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(seconds) - Date.timeIntervalBetween1970AndReferenceDate
            + TimeInterval(nanoseconds) / 1_000_000_000.0)
    }
}

nonisolated extension ItemProblem {
    /// 失敗(か、その元の失敗)の POSIX の番号。
    static func posixCode(of error: any Error) -> Int32? {
        let ns = error as NSError
        return [ns.userInfo[NSUnderlyingErrorKey] as? NSError, ns].compactMap { $0 }.first { $0.domain == NSPOSIXErrorDomain }.map { Int32($0.code) }
    }

    /// Foundation の失敗(`resourceValues` など)の写し。中の POSIX の番号があればそれ、無ければ説明を持つ `other`。
    init(foundationError error: any Error) {
        let ns = error as NSError
        let path = ns.userInfo[NSFilePathErrorKey] as? String
        if let problem = error as? ItemProblem {
            self = problem
        } else if let code = Self.posixCode(of: error) {
            self.init(errno: code, at: path)
        } else if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError {
            self = .notFound
        } else if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteFileExistsError {
            self = .exists
        } else if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError {
            self = .noSpace
        } else if (ns.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(ns.code))
            || (ns.domain == NSOSStatusErrorDomain && ns.code == -5000) {
            // -5000(afpAccessDenied)は、許可の外の項目へのタグの書き込み(`NSURL` の `tagNames`。実測)。
            self = .notPermitted
        } else {
            self = .other(message: ns.localizedDescription)
        }
    }
}
