import Foundation
import Synchronization

/// 利用者の場所に書いている途中の項目(2026-12-26)。`FileItems.beginPlacing` が渡し、書き手はこの場所にだけ作り、
/// `FileItems.finishPlacing` が書き終えたものを本来の姿にする。
///
/// - **隠しの名前を使わない**: 新しいものは本来の名前(`target`)へ直に書く。同じ名前の項目を置き換えるときだけ、隣の見える名前
///   (「元の名前.part」)に書く。
/// - **作ったものだけを片付ける**: 作ったものを 1 つずつ控え(`didCreate`)、置かずに手放したら、控えと同じ実体のものだけを消す。途中で他人が
///   入れた項目があるフォルダは残し、印だけを外す。
/// - **書きかけの印**: 作ってすぐ、作成日を「作業中」の日付にする(`ItemTimestamp.unfinished`)。アプリが落ちて残っても、完成品と見分けられる。
nonisolated final class PendingItem: @unchecked Sendable {
    /// 本来の名前の場所。
    let target: URL
    /// 書く場所。
    let url: URL
    /// 置き換えられる元の項目(`target` にあったもの)。新しく置くなら nil。
    let replaced: FileIdentity?
    /// 書くために macOS から受け取ったフォルダ(隣に書けないとき)。
    private let container: URL?
    /// 作ったもの(親が先)。置いた・片付けたら nil。
    private let made = Mutex<[(path: String, inode: UInt64, device: Int32, isFolder: Bool)]?>([])
    /// 書きかけの印の日付。最初に付けるときに決める(改名だけの項目で、ボリュームの表を読まない)。
    private let mark = Mutex<ItemTimestamp?>(nil)

    init(target: URL, url: URL? = nil, replaced: FileIdentity? = nil, container: URL? = nil) {
        self.target = target
        self.url = url ?? target
        self.replaced = replaced
        self.container = container
    }

    deinit { FileSystem.onCurrentThread { discard(using: $0) } }

    var hasCreatedItems: Bool { made.withLock { $0?.isEmpty == false } }

    /// `path` に作った。大きさを返す。
    /// - Parameter marking: 書きかけの印を付ける(一度で出来上がるクローン・リンクと、展開の中のフォルダには付けない)。
    @discardableResult
    func didCreate(_ path: String, marking: Bool = true) -> Int64 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        made.withLock {
            $0?.append((path: path, inode: UInt64(info.st_ino), device: info.st_dev, isFolder: FileAccess.kind(of: info.st_mode) == .folder))
        }
        if marking {
            let date = mark.withLock { held in
                let date = held ?? (FileSystem.volumes().traits(of: url).tracksStatusChange ? .unfinished : .unfinishedOnFAT)
                held = date
                return date
            }
            Self.setDates(path, created: date)
        }
        return Int64(info.st_size)
    }

    /// 中の場所(空ならこの項目そのもの)に新しいファイルを作って書く口を返す(在れば `.exists`。リンクを辿らない)。
    func createFile(_ relative: String = "", using access: borrowing FileAccess) throws -> WritableFile {
        let place = try FileSystem.location(relative, in: url)
        let file = try access.openForWriting(.anyPlace(place), .createNew)
        didCreate(place.path)
        return file
    }

    /// 中の場所(空ならこの項目そのもの)にフォルダを 1 つ作る(途中は作らない)。いちばん上は、書いている途中を他人に見せないよう 0o700 で
    /// 作り、在れば失敗。中は、既にあるのがフォルダなら成功(ファイル・リンクを辿らない)。
    func createFolder(_ relative: String = "", using access: borrowing FileAccess) throws {
        let path = try FileSystem.location(relative, in: url).path
        if mkdir(path, relative.isEmpty ? 0o700 : 0o755) == 0 {
            didCreate(path, marking: relative.isEmpty)
            return
        }
        let code = errno
        var info = stat()
        guard code == EEXIST, !relative.isEmpty, lstat(path, &info) == 0, FileAccess.kind(of: info.st_mode) == .folder else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// 中の場所(空ならこの項目そのもの)が書き上がった: 印を外し、日時を `source` のものにする。元の無いもの(書庫から出した・アプリが作った)は、
    /// 更新日を `modified`(nil なら書いた時のまま)に、作成日もそれにする。
    func complete(_ relative: String = "", likeItemAt source: URL? = nil, modified: Date? = nil) {
        guard let place = try? FileSystem.location(relative, in: url) else { return }
        var info = stat()
        let isRead = source.map { lstat($0.path, &info) == 0 } ?? false
        complete(at: place, like: isRead ? info : nil, modified: modified)
    }

    /// 上と同じ(場所で)。
    func complete(at place: URL, like source: stat?, modified: Date? = nil) {
        var info = stat()
        guard lstat(place.path, &info) == 0 else { return }
        // FAT・exFAT では、最初に中身を書いた時に番号が変わる。印を外す前に取り直す(`discard` が見分けられるように)。
        let isFolder = FileAccess.kind(of: info.st_mode) == .folder
        if !isFolder {
            made.withLock { items in
                if let index = items?.lastIndex(where: { $0.path == place.path }) { items?[index].inode = UInt64(info.st_ino) }
            }
        }
        let now = Date()
        let date = modified ?? ItemTimestamp(info.st_mtimespec).date
        let created = source.map { ItemTimestamp($0.st_birthtimespec) } ?? ItemTimestamp(min(date, now))
        let stamp = source.map { ItemTimestamp($0.st_mtimespec) } ?? modified.map { ItemTimestamp($0) }
        // 作ったフォルダは、書き終えるまで他人に見せない権限になっている(`createFolder`)。
        if place == url, isFolder { chmod(place.path, source.map { $0.st_mode & 0o7777 } ?? 0o755) }
        // 写ったロック・追記のみの印は、日時の変更も断る。属性の書き込みを拒む ACL も断るので、その間だけ外す(印が残ると、写し終えた項目が
        // 書きかけとして扱われる。2026-12-27 のレビュー)。
        _ = FileSystem.liftingProtection(of: place) {
            if !Self.setDates(place.path, created: created, modified: stamp), let acl = acl_get_link_np(place.path, ACL_TYPE_EXTENDED) {
                defer { acl_free(UnsafeMutableRawPointer(acl)) }
                if let none = acl_init(1) {
                    acl_set_link_np(place.path, ACL_TYPE_EXTENDED, none)
                    acl_free(UnsafeMutableRawPointer(none))
                    Self.setDates(place.path, created: created, modified: stamp)
                    acl_set_link_np(place.path, ACL_TYPE_EXTENDED, acl)
                }
            }
            return place
        }
    }

    /// 置き終えた。もう利用者のものなので、手放しても消さない。
    func didPlace() {
        made.withLock { $0 = nil }
        // 空のときだけ(置けなかったものが中に残っていれば、残す)。
        if let container { rmdir(container.path) }
    }

    /// 作ったものを片付ける。失敗しても投げない(呼び出し側は既に別の失敗・中止を伝えている)。
    ///
    /// 写ったロック(`uchg`)・削除を拒む ACL(macOS がホームの標準のフォルダに付けている)・0555 のフォルダは消すのを断るので、先に外す(自分が作ったものだからできる。2026-09-14 の監査で実測)。
    /// フォルダは**空のときだけ**消す(`FileAccess.remove` の `.emptyFolderOnly`)。
    func discard(using access: borrowing FileAccess) {
        let items = made.withLock { items in
            defer { items = nil }
            return items ?? []
        }
        let noACL = acl_init(1)
        defer { if let noACL { acl_free(UnsafeMutableRawPointer(noACL)) } }
        let ours = items.filter { item in
            var info = stat()
            // 番号が違っても、書きかけの印があれば自分のもの(FAT・exFAT の書いている途中のファイル。`complete`)。
            guard lstat(item.path, &info) == 0, info.st_dev == item.device,
                  UInt64(info.st_ino) == item.inode
                    || ItemTimestamp(info.st_birthtimespec).marksUnfinished(at: URL(filePath: item.path, directoryHint: .notDirectory))
            else { return false }
            if info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0 { lchflags(item.path, 0) }
            if let noACL { acl_set_link_np(item.path, ACL_TYPE_EXTENDED, noACL) }
            if item.isFolder, info.st_mode & S_IRWXU != S_IRWXU { chmod(item.path, (info.st_mode & 0o7777) | S_IRWXU) }
            return true
        }
        for item in ours.reversed() {
            let place = URL(filePath: item.path, directoryHint: .notDirectory)
            guard item.isFolder else {
                try? access.remove(place, .fileOnly)
                continue
            }
            let names = (try? FileSystem.entryNames(inFolderAt: item.path)) ?? []
            if names.allSatisfy({ $0.hasPrefix("._") }) {
                for name in names { unlink(item.path + "/" + name) }
            }
            do {
                try access.remove(place, .emptyFolderOnly)
            } catch {
                Self.setDates(item.path, created: ItemTimestamp(Date()))
            }
        }
        if let container { rmdir(container.path) }
    }

    /// 作成日と更新日(リンクを辿らない)。持てないファイルシステムでは何もしない ―― 日時は「できれば」。
    @discardableResult
    private static func setDates(_ path: String, created: ItemTimestamp, modified: ItemTimestamp? = nil) -> Bool {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_CRTIME) | (modified == nil ? 0 : attrgroup_t(ATTR_CMN_MODTIME))
        var values = [created, modified].compactMap { $0 }.map { timespec(tv_sec: $0.seconds, tv_nsec: $0.nanoseconds) }
        return setattrlist(path, &list, &values, values.count * MemoryLayout<timespec>.stride, UInt32(FSOPT_NOFOLLOW)) == 0
    }
}

nonisolated extension ItemTimestamp {
    init(_ date: Date) {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        self.init(seconds: Int(seconds), nanoseconds: Int((date.timeIntervalSince1970 - seconds) * 1_000_000_000))
    }
}
