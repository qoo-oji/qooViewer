import Foundation

/// **ファイルへ同期に触ってよいことを示す取っ手**(ファイルシステムの窓口。`FileSystem` の型コメント)。
///
/// 作れるのは `FileSystem.run`・`submit`・`onCurrentThread` だけで、閉包へ借用で渡す。`~Copyable` なので閉包の外へ持ち出せず、
/// 写す・逃がす閉包で捕まえるとコンパイルが通らない ―― ファイルへ同期に触る口をこの型のメソッドにすれば、メインの上から
/// 触る呼び出しはコンパイラが止める(要求 Q41)。
nonisolated struct FileAccess: ~Copyable {
    init(_ grant: FileSystem.Grant) {}
}

nonisolated extension FileAccess {
    /// `body` の間だけ、**このスレッドの**読み取りが追い出されたファイルを落としてこないようにする
    /// (`setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, …_OFF)`)。そういうファイルの読み取りは
    /// 失敗する。FileSystem の借りたスレッドは使い回されうるので、終わったら元の方針へ戻す。
    /// ImageIO・CGPDFDocument の読み取りも `body` の中で同じスレッドの上で起きるので効く。
    /// (2026-09-14 の監査 6 で `DatalessFiles` に置いたもの。取っ手の上で走る読み取りにだけ掛けられるよう、段 4 で窓口へ移した。
    /// 中身が手元に無いかの判定は下の `isDataless`・`treeContainsDataless`。)
    func withoutDownloading<T>(_ body: () throws -> T) rethrows -> T {
        let previous = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        let changed = setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF
        ) == 0
        defer {
            if changed, previous >= 0 {
                setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previous)
            }
        }
        return try body()
    }

    /// 実体が手元に無い(`SF_DATALESS`。iCloud などに追い出された)か。判定できなければ false。lstat は実体を落としてこない。
    /// (2026-09-14 の監査 6 の `DatalessFiles` を段 4 で窓口へ。)
    ///
    /// 動画の絵は枠組み(AVFoundation・QuickLook)がファイルを読むので、追い出されたファイルに頼むと**頼まれていないダウンロードが始まる**
    /// (qooLibrary 実測: 1 件ずつ実際に落としてきた)。Finder も追い出されたファイルの絵は作らない。
    /// 本・画像・フォルダの絵も同じ判定を使う(2026-09-14 の監査 6 まで動画だけが見ていた)。
    func isDataless(_ url: URL) -> Bool {
        (try? info(url, followingLinks: false, [.flags]).get())?.flags?.contains(.dataless) ?? false
    }

    /// `root` 自身か、その中(リンクの先へは入らない)に実体が手元に無い項目があるか。**`lstat` と `readdir` だけで歩く**(実体を落としてこない
    /// ―― 付属の項目も数える一覧は窓口の中で `readdir`)。読めないフォルダは飛ばす。
    func treeContainsDataless(_ root: URL) -> Bool {
        guard case .success(let rootInfo) = info(root, followingLinks: false, [.kind, .flags]) else { return false }
        if rootInfo.flags?.contains(.dataless) == true { return true }
        guard rootInfo.kind == .folder else { return false }
        var found = false
        let options = ListOptions(
            descends: true, includesHidden: true, descendsIntoPackages: true, includesSystemCompanions: true
        )
        try? forEachItem(in: root, options, [.flags]) { item in
            guard item.info.flags?.contains(.dataless) == true else { return .continue }
            found = true
            return .stop
        }
        return found
    }
}

// MARK: - 記号リンク(エイリアスはブックマークなので Access.swift)

nonisolated extension FileAccess {
    /// 記号リンク `url` に書かれた先(`readlink` の字面のまま ―― 相対なら相対。絶対パスにするのは `ItemFacts.symbolicLinkTarget`)。
    /// 記号リンクでない・読めなければ投げる。書庫へ入れるリンクは字面のまま要るので、ここでは解かない。
    func linkTarget(of url: URL) throws -> String {
        try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }
}

// MARK: - 拡張属性

nonisolated extension FileAccess {
    /// 拡張属性 `name` の値。属性が無ければ `.success(nil)`(長さ 0 の値は空の `Data`)。失敗は意味の `ItemProblem`
    /// (拒否は `.notPermitted`、拡張属性の無いファイルシステムは `.notSupported`、項目が無ければ `.notFound`)。
    /// 大きさを聞いてから読む ―― その間に伸びると `ERANGE` なので数回だけ聞き直す(Finder が同時に書きうる。前身は `FinderTagStore` の読み方)。
    /// - Parameter followingLinks: false ならリンクそのものの属性(`XATTR_NOFOLLOW`)。
    func extendedAttribute(_ name: String, of url: URL, followingLinks: Bool = true) -> Result<Data?, ItemProblem> {
        defer { Cancellation.noteProgress() }
        let path = url.path
        let options: Int32 = followingLinks ? 0 : XATTR_NOFOLLOW
        for _ in 0..<4 {
            let size = getxattr(path, name, nil, 0, 0, options)
            if size < 0 {
                let code = errno
                return code == ENOATTR ? .success(nil) : .failure(ItemProblem(errno: code, at: path))
            }
            if size == 0 { return .success(Data()) }
            var buffer = [UInt8](repeating: 0, count: size)
            let got = getxattr(path, name, &buffer, size, 0, options)
            if got >= 0 { return .success(Data(buffer[0..<got])) }
            let code = errno
            if code == ENOATTR { return .success(nil) }
            if code != ERANGE { return .failure(ItemProblem(errno: code, at: path)) }
        }
        return .failure(ItemProblem(errno: ERANGE))
    }

    /// 拡張属性を書く(表 3 の setExtendedAttribute)。リンクは辿る(`extendedAttribute` の既定と同じ)。消す口は持たない ―― `removexattr` は
    /// SMB の NAS で成功を返すのに消えない(`FinderTagStore` の型コメント。タグを外すのは `setInfo` の空の一覧)。
    func setExtendedAttribute(_ name: String, _ value: Data, of url: URL) throws(ItemProblem) {
        let result = value.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, value.count, 0, 0) }
        if result != 0 { throw ItemProblem(errno: errno) }
    }
}
