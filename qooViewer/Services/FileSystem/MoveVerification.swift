import Foundation

/// **元を消す前に、運んだ結果が元と一致するかを確かめる**(別ボリュームへの移動 = コピーして元を消す)。
///
/// 更新日時と大きさだけで「運ぶ間に元が変わったか」を決めない理由(qooLibrary 実測):
/// - **SMB は書き込み直後の更新日時を数百 ms 後に差し替える**(fsync しても)ので、作ったばかりの
///   ファイルを続けて移動すると日時だけが変わり、誤って断る。
/// - FAT は日時が 2 秒精度で、同じ大きさの書き換えを見分けられない。
/// だから「大きさか実体が変わった」は変わった、それ以外は**中身の抜き取り(先頭・中央・末尾の 64KB)**で決める。
///
/// **ローカルのボリュームでは更新日時(ns)の違いも「変わった」に数える**(2026-09-14 の 2 回目の監査 7)。抜き取りだけだと、
/// 領域を先に確保してから書き続けるもの(ダウンロード・ディスクイメージ・仮想マシンのディスク)の窓の外の書き込みを見逃し、
/// 移動では元を消して書き込みを失った。日時を差し替えるのは SMB のサーバの都合なので、ネットワークの元だけ抜き取りに任せる。
nonisolated enum MoveVerification {
    struct Stamp: Equatable {
        let inode: UInt64
        let device: Int32
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
    }

    /// 窓口の外の部品(`ZipCompressor`)が、読む前後の `info`(`[.node, .size, .timestamps]`、リンクを辿らない)から作る姿。欄が欠ければ nil。
    static func stamp(_ info: ItemInfo) -> Stamp? {
        guard let inode = info.inode, let device = info.device, let size = info.size, let modified = info.modifiedStamp else { return nil }
        return Stamp(inode: inode, device: device, size: size, modifiedSeconds: modified.seconds, modifiedNanoseconds: modified.nanoseconds)
    }

    static func stamp(of url: URL) -> Stamp? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return Stamp(info)
    }

    /// 運ぶ前の姿 `before` と比べて、元が書き換えられたとみなすか。
    /// - Parameter trustsModificationDate: 元がローカルのボリュームにある(型コメント)。
    /// - Parameter written: 自分が写したファイルの数と大きさ。フォルダは宛先を数え直さずにこれと比べる(途中で他人が宛先に入れた項目 ――
    ///   Finder の `.DS_Store` など ―― で失敗にしない)。
    static func sourceWasModified(
        before: Stamp?, source: URL, destination: URL, written: TreeSummary, trustsModificationDate: Bool
    ) -> Bool {
        // 元が既に無い、または前の姿を取れていないなら比べようがない。断らない側に倒す。
        guard let before, let after = stamp(of: source) else { return false }
        if before.size != after.size || before.inode != after.inode || before.device != after.device { return true }
        if trustsModificationDate,
           before.modifiedSeconds != after.modifiedSeconds || before.modifiedNanoseconds != after.modifiedNanoseconds {
            return true
        }
        // フォルダは中身を読み直さず、構成(件数と合計バイト数)を突き合わせる。孫以下が同じ大きさのまま
        // 書き換わった場合は見分けられない(既知の限界)。
        return FileSystem.onCurrentThread { access in
            access.kind(of: source, followingLinks: false) == .folder
                ? treeSummary(of: source, access: access) != written
                : looksIdentical(source: source, destination: destination, access: access) == false
        }
    }

    private static let windowSize = 64 * 1024

    /// ファイル 1 つの中身。読めない等で判定できなければ nil(写した直後は一致とみなし、元を消す前は一致とみなさない)。中身の窓は窓口の素の読み(`LocalFileSource`、pread)で読む ―― 読み込み層
    /// (`FileSystem.openForReading`)は通さない: 各窓を 1 回読むだけで読み直しの得が無く、開くたびの空きの確かめ(約 15 ms)で、
    /// ネットワーク上のコピー 1 ファイルにつき約 30 ms 遅くなった(2026-12-18 の実測、依頼者の判断。以前は素の `FileHandle`)。
    static func looksIdentical(source: URL, destination: URL, access: borrowing FileAccess) -> Bool? {
        let original = try? access.info(source, followingLinks: false, [.kind, .fileSize]).get()
        if original?.kind == .symbolicLink { return true }
        guard let sourceSize = original?.fileSize,
              let destinationSize = try? access.info(destination, followingLinks: false, [.fileSize]).get().fileSize else { return nil }
        guard sourceSize == destinationSize else { return false }
        guard sourceSize > 0 else { return true }
        guard let a = try? LocalFileSource(url: source), let b = try? LocalFileSource(url: destination) else { return nil }
        let offsets = sourceSize <= windowSize
            ? [UInt64(0)]
            : Array(Set([0, UInt64(sourceSize / 2 - windowSize / 2), UInt64(sourceSize - windowSize)])).sorted()
        for offset in offsets {
            guard let left = try? a.read(at: offset, count: windowSize), let right = try? b.read(at: offset, count: windowSize)
            else { return nil }
            if left != right { return false }
        }
        return true
    }

    struct TreeSummary: Equatable {
        var count = 0
        var bytes: Int64 = 0

        /// `._*` は数えない(下の列挙が返さない)。
        mutating func add(name path: String, size: Int64) {
            guard !(path as NSString).lastPathComponent.hasPrefix("._") else { return }
            count += 1
            bytes += size
        }
    }

    private static func treeSummary(of url: URL, access: borrowing FileAccess) -> TreeSummary? {
        var summary = TreeSummary()
        do {
            try access.forEachItem(in: url, .wholeTree, [.kind, .fileSize]) { child in
                if child.info.kind == .file { summary.add(name: child.name, size: Int64(child.info.fileSize ?? 0)) }
                return .continue
            }
            return summary
        } catch {
            return nil
        }
    }
}

extension MoveVerification.Stamp {
    /// lstat の結果から(呼び出し側が既に lstat していれば、もう 1 回問い合わせない。ZipCompressor.add)。
    nonisolated init(_ info: stat) {
        self.init(
            inode: UInt64(info.st_ino), device: info.st_dev, size: Int64(info.st_size),
            modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec
        )
    }
}
