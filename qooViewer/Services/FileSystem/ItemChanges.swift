import AppKit
import Foundation

// MARK: - 利用者の項目を変える口(計画 fs-commonization の表 3 の move・remove・setInfo の locked・trash・copy・synchronize。段 6)
//
// 段 6 の見直し(2026-12-18、依頼者「よい」・「同意する」): 利用者の項目の操作(`FileItems`)は窓口の外の共通部品
// (`Services/FileItems/`)にし、ファイルにはここの口だけで触る。errno の区別が要る手順(排他の改名とその縮退・一過性の削除失敗の
// 試し直し・ロックの付け外し)はこの窓口の中に置き、部品は `ItemProblem` だけを読む。呼んでよいのは表 1 の 8 の 3 つのフォルダ。

/// 移す口の置き換え方(表 3 の move の `Replacing`)。
nonisolated enum Replacing: Sendable {
    /// 宛先があれば失敗する(`.exists`)。別のボリュームへは写さずに `.crossesVolumes`(写して消すかは呼んだ側が決める)。
    case never
    /// 宛先の名前を黙って上書きする素の rename(2)。大文字小文字・正規化だけの名前の変更(宛先がその項目自身のとき)だけが使う。
    case overwriting
    /// 宛先の項目を差し替える(`replaceItemAt`。差し替えに失敗したら元を残す)。`keepingAttributes` なら、宛先にあった方の作成日・タグを
    /// 引き継ぐ(書き出し・保存)。引き継がないのはコピー・移動(写した側のもののまま)。
    case replaceItem(keepingAttributes: Bool)
}

/// 消す口の範囲(表 3 の remove の `RemoveScope`)。
nonisolated enum RemoveScope: Sendable {
    /// 中身ごと(`removeItem`)。
    case recursively
    /// ファイル・リンクだけ(unlink)。
    case fileOnly
    /// 空のフォルダだけ(rmdir。空でなければ、呼ばずに `.inUse`)。
    case emptyFolderOnly
}

nonisolated extension FileAccess {
    /// 移す(表 3 の move)。`.never`・`.overwriting` の失敗は `ItemProblem`、`.replaceItem` の失敗は Foundation のエラーのまま
    /// (利用者に見せる文へ揃えるのは `FileItems.failure`)。
    func move(_ source: URL, to target: URL, replacing: Replacing) throws {
        switch replacing {
        case .never:
            let code = FileSystem.exclusiveRename(from: source, to: target)
            if code != 0 { throw ItemProblem(errno: code) }
        case .overwriting:
            guard Darwin.rename(source.path, target.path) == 0 else { throw ItemProblem(errno: errno) }
        case .replaceItem(let keepingAttributes):
            var old = stat(), new = stat()
            let wasHidden = keepingAttributes && lstat(target.path, &old) == 0 && old.st_flags & UInt32(UF_HIDDEN) != 0
            _ = try FileManager.default.replaceItemAt(
                target, withItemAt: source, options: keepingAttributes ? [] : .usingNewMetadataOnly
            )
            // `replaceItemAt` は、利用者が付けた隠しの印を引き継がない(実測)。
            if wasHidden, lstat(target.path, &new) == 0 { lchflags(target.path, new.st_flags | UInt32(UF_HIDDEN)) }
        }
    }

    /// 消す(表 3 の remove の範囲つき)。**一過性の失敗は吸収して試し直す**: SMB では、消したファイルをまだ誰かが開いていると、閉じられるまで
    /// 名前が残り、親のフォルダは空にならない(Apple の smbfs のソース `smbfs_delete_openfile`。NFS の silly rename と同じ)。残る名前は
    /// 「.smbdelete…」か、**書いている途中だったファイルなら元の名前のまま**(2026-12-27 に NAS で実測)なので、名前では見分けない。
    /// いつ閉じられるかは相手次第なので、少しだけ試し、だめなら失敗を返す。
    /// - `.emptyFolderOnly`: 空でなければ一過性とみなす。
    /// - `.recursively`: `FileManager` は ENOTEMPTY を EPERM に置き換えて返す(Foundation のソース、手元で 60/60)ので、EPERM で見る。
    ///   SMB では 5 回に 1 回そうなり、100ms 後には通った(qooLibrary 実測 6/6)。
    /// - EBUSY も一過性。EACCES は試し直さない。
    /// `ItemProblem` は EPERM と EACCES、ENOTEMPTY と EBUSY を 1 つにするので、この区別は窓口の中だけで行う(段 6)。
    /// 消えていた(途中で誰かが消した)なら成功。
    func remove(_ url: URL, _ scope: RemoveScope) throws(ItemProblem) {
        try FileSystem.retryingTransientRemoval {
            switch scope {
            case .recursively:
                do {
                    try FileManager.default.removeItem(at: url)
                    return nil
                } catch {
                    guard FileSystem.itemExists(at: url) else { return nil }
                    return (ItemProblem(foundationError: error), FileSystem.isTransientRemovalFailure(error))
                }
            case .fileOnly, .emptyFolderOnly:
                // 残っていれば rmdir を呼ばない: `._` だけが残った exFAT のフォルダへの rmdir はカーネルごと固まった(2026-09-15 の実測)。
                if scope == .emptyFolderOnly, (try? FileSystem.entryNames(inFolderAt: url.path))?.isEmpty == false { return (.inUse, true) }
                if (scope == .fileOnly ? unlink(url.path) : rmdir(url.path)) == 0 { return nil }
                let code = errno
                if code == ENOENT { return nil }
                return (ItemProblem(errno: code), code == EPERM || code == EBUSY)
            }
        }
    }

    /// 1 つを今すぐゴミ箱へ送る(表 3 の trashNow。`FileManager.trashItem` ―― 「置き換える」で置き換えられる元を送る)。送った先を返す。
    func trashNow(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let resulting else { throw ItemProblem.ioError }
        return resulting as URL
    }

    /// エイリアスのファイルを書く(`URL.writeBookmarkData`。中身は `bookmark(for:use: .aliasFileContents)`)。宛先にあるファイルを
    /// 黙って置き換えるので、呼んだ側が自分で作ったファイル(`PendingItem.createFile`)へ書く(同じ実体のまま中身が入る ―― 実測)。
    func writeAlias(_ data: Data, to url: URL) throws(ItemProblem) {
        do {
            try URL.writeBookmarkData(data, to: url)
        } catch {
            throw ItemProblem(foundationError: error)
        }
    }

    /// 書き終えたファイルをディスクへ落とす(表 3 の synchronize。リンクを辿らずに開いて fsync し、閉じる)。fsync を持たない
    /// ファイルシステム(EINVAL・ENOTSUP)は失敗にしない。書くのが ZIPFoundation(`frameworkURL`)なので、書き手 `WritableFile` の口は使えない
    /// ―― 遅れて返る書き込みの失敗(ネットワークの共有)をここで拾う。
    func synchronize(_ url: URL) throws(ItemProblem) {
        let descriptor = open(url.path, O_RDWR | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ItemProblem(errno: errno) }
        defer { close(descriptor) }
        let code = FileSystem.synchronize(descriptor)
        if code != 0 { throw ItemProblem(errno: code) }
    }

    /// `url` の載っている装置に、fsync 済みのものが全部ドライブの中まで落ちるのを待つ(元を消す前に。ファイルごとの fsync はそこまで
    /// 保証しない)。1 回の `F_FULLFSYNC` が、同じ装置へ先に fsync したもの全部を落とす(fcntl(2)。Git の `core.fsyncMethod=batch` と同じ)。
    /// 持たないファイルシステムは失敗にしない ―― SMB ではファイルごとの fsync がサーバーへ届いている。`sync_volume_np` はサンドボックスが
    /// 断る(1 = EPERM が返る。実測)。
    func synchronizeVolume(of url: URL) throws(ItemProblem) {
        // **まず読み書きで開く**: SMB のサーバーは、書けない開き方のファイルへの頼みを EACCES で断る(MS-SMB2 3.3.5.11。2026-12-26 に NAS で
        // 実測し、「置き換える」とファイルの移動が毎回失敗した)。書けない・読めない項目・リンクなら、読むだけ、置いてあるフォルダの順に。
        var code: Int32 = 0
        for (path, mode) in [(url.path, O_RDWR), (url.path, O_RDONLY), (url.deletingLastPathComponent().path, O_RDONLY)] {
            let descriptor = open(path, mode | (path == url.path ? O_NOFOLLOW : 0) | O_CLOEXEC)
            code = descriptor < 0 ? errno : 0
            guard descriptor >= 0 else { continue }
            defer { close(descriptor) }
            guard fcntl(descriptor, F_FULLFSYNC) == -1 else { return }
            code = errno
            if [EINVAL, ENOTSUP, ENOTTY].contains(code) { return }
            guard code == EACCES else { break }
        }
        throw ItemProblem(errno: code)
    }
}

nonisolated extension FileSystem {
    /// ゴミ箱へ送る(表 3 の trash。`NSWorkspace.recycle` ―― Finder の「戻す」と互換。**サンドボックスでも実ホームの `~/.Trash` が返り、
    /// 戻せる**(qooLibrary 実測))。完了ハンドラの非同期 API なので取っ手を受け取らず、`FileSystem.run` に載せない(待っているスレッドが
    /// 無い)。完了の知らせが来ないことがある(UI の文脈が無いプロセスでは永久に来ない ―― qooLibrary 実測)ので、呼んだ側が期限を付ける。
    /// 元の URL → ゴミ箱の中の URL の対応と、失敗(一部だけ送れた場合も)を返す。
    static func trash(_ urls: [URL]) async -> (mapping: [URL: URL], problem: ItemProblem?) {
        await withCheckedContinuation { continuation in
            // recycle は completionHandler をメインスレッドへ返す。呼ぶ側のスレッドは問わない。
            DispatchQueue.main.async {
                NSWorkspace.shared.recycle(urls) { mapping, error in
                    continuation.resume(returning: (mapping, error.map { ItemProblem(foundationError: $0) }))
                }
            }
        }
    }

    // MARK: 窓口の中の手順(errno を見るのはここだけ)

    /// 開いたファイルをディスクへ落とす。成功なら 0、失敗ならその errno(fsync を持たないファイルシステムは失敗にしない)。
    static func synchronize(_ descriptor: Int32) -> Int32 {
        guard fsync(descriptor) != 0, errno != EINVAL, errno != ENOTSUP else { return 0 }
        return errno
    }

    /// ロック・追記のみの印を外して `body` を行い、`body` が返した場所(失敗なら元の場所)で掛け直す。**この印は改名・日時の変更を
    /// EPERM で断る**。リンクは辿らない。
    static func liftingProtection(of url: URL, _ body: () throws -> URL) rethrows -> URL {
        let blocking = UInt32(UF_IMMUTABLE | UF_APPEND)
        var info = stat()
        let flags = lstat(url.path, &info) == 0 ? info.st_flags : 0
        let lifted = flags & blocking != 0 && lchflags(url.path, flags & ~blocking) == 0
        var place = url
        defer { if lifted { lchflags(place.path, flags) } }
        place = try body()
        return place
    }

    /// シンボリックリンク自体も「ある」と数える(lstat。fileExists はリンクを辿るので、リンク切れを「無い」と誤る)。
    static func itemExists(at url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    /// **宛先があれば失敗する改名。** 成功なら 0、失敗ならその errno。
    ///
    /// 素の rename(2) は宛先を黙って上書きする。`renamex_np(RENAME_EXCL)` を使い、**SMB では宛先が無いときに
    /// ENOTSUP が返る**(宛先があるときは EEXIST なので、衝突のケースしか測らないと「動く」と誤認する ――
    /// qooLibrary では共有の中の移動がすべて壊れていた)ので、そのときだけ lstat で確かめてから rename(2)。
    /// 縮退で失うのはアトミック性だけ(lstat と rename の間のマイクロ秒の窓)。
    static func exclusiveRename(from source: URL, to target: URL) -> Int32 {
        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let code = errno
        guard code == ENOTSUP || code == EOPNOTSUPP else { return code }
        return renameCheckingDestinationFirst(from: source, to: target)
    }

    /// `exclusiveRename` の縮退経路。**この経路だけを切り離して確かめられるよう internal**
    /// (非対応のボリュームは衝突時に EEXIST を返すので、exclusiveRename 越しの衝突テストは縮退経路へ入らない)。
    static func renameCheckingDestinationFirst(from source: URL, to target: URL) -> Int32 {
        var existing = stat()
        if lstat(target.path, &existing) == 0 { return EEXIST }
        return Darwin.rename(source.path, target.path) == 0 ? 0 : errno
    }

    /// 消す試みを、一過性の失敗なら 0.1 秒おきに 3 回まで試し直す(`remove(_:_:)` のコメント)。中止した後の片付けでも
    /// 要るので、中止は見ない。`attempt` は済んだら nil、失敗ならその答えと一過性か。**試し直しだけを切り離して確かめられるよう internal**(一過性の失敗は手元で起こせない)。
    static func retryingTransientRemoval(_ attempt: () -> (problem: ItemProblem, isTransient: Bool)?) throws(ItemProblem) {
        var retries = 0
        while let failure = attempt() {
            retries += 1
            guard retries <= 3, failure.isTransient else { throw failure.problem }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// `FileManager` の削除の失敗が一過性か(EPERM・EBUSY。`remove(_:_:)` のコメント)。
    static func isTransientRemovalFailure(_ error: any Error) -> Bool {
        let nsError = error as NSError
        let underlying = nsError.domain == NSPOSIXErrorDomain ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return false }
        return underlying.code == Int(EPERM) || underlying.code == Int(EBUSY)
    }

    /// フォルダの中の名前を `readdir` で(`.` と `..` を除き、**`._*` も含めて**)。開けなければ errno で投げる。窓口の中の手順だけが使う
    /// (部品は `FileAccess.list` の `includesSystemCompanions`)。
    static func entryNames(inFolderAt path: String) throws(ItemProblem) -> [String] {
        guard let directory = opendir(path) else { throw ItemProblem(errno: errno) }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }
}

nonisolated extension FileAccess {
    /// `url` のあるファイルシステムのパス全体の上限バイト数(`pathconf(_PC_PATH_MAX)`、終端の NUL を含む)。答えないファイルシステム
    /// (exFAT/FAT は -1)では nil。利用者の項目の操作の下調べ(`FileOperationPreflight.maxPathBytes`)が使う(段 6)。
    func pathLimit(at url: URL) -> Int? {
        let reported = url.withUnsafeFileSystemRepresentation { pointer -> Int in
            guard let pointer else { return -1 }
            let value = pathconf(pointer, _PC_PATH_MAX)
            return value > 0 ? Int(value) : -1
        }
        return reported > 0 ? reported : nil
    }
}
