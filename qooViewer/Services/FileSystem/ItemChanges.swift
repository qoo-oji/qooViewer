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
    /// 宛先の項目を差し替える(`replaceItemAt`。差し替えに失敗したら元を残す ―― 書き上げたファイルを置く `FileItems.place`)。
    case replaceItem
}

/// 消す口の範囲(表 3 の remove の `RemoveScope`)。
nonisolated enum RemoveScope: Sendable {
    /// 中身ごと(`removeItem`)。
    case recursively
    /// ファイル・リンクだけ(unlink)。
    case fileOnly
    /// 空のフォルダだけ(rmdir。空でなければ `.inUse` ―― ENOTEMPTY)。
    case emptyFolderOnly
}

nonisolated extension FileAccess {
    /// 移す(表 3 の move)。`.never`・`.overwriting` の失敗は `ItemProblem`、`.replaceItem` の失敗は Foundation のエラーのまま
    /// (書き出しの失敗の文を今と変えない ―― 置くのは書き出し・保存の結果で、ファイル操作の文(表 2 の 21)ではない)。
    func move(_ source: URL, to target: URL, replacing: Replacing) throws {
        switch replacing {
        case .never:
            let code = FileSystem.exclusiveRename(from: source, to: target)
            if code != 0 { throw ItemProblem(errno: code) }
        case .overwriting:
            guard Darwin.rename(source.path, target.path) == 0 else { throw ItemProblem(errno: errno) }
        case .replaceItem:
            _ = try FileManager.default.replaceItemAt(target, withItemAt: source)
        }
    }

    /// 消す(表 3 の remove の範囲つき)。**一過性の失敗は吸収して試し直す**: SMB では中身のあるフォルダの削除が 5 回に 1 回 EPERM で
    /// 失敗し、100ms 後には必ず通る(自分で消した子がサーバ側で片付くまでの隙間。qooLibrary 実測 6/6)。EBUSY も同じ。
    /// **ENOTEMPTY・EACCES は試し直さない** ―― 外のアプリが中のファイルを開いたままのときに出て、待っても直らない。
    /// `ItemProblem` は EPERM と EACCES、ENOTEMPTY と EBUSY を 1 つにするので、この区別は窓口の中だけで行う(段 6)。
    /// 消えていた(途中で誰かが消した)なら成功。中止されたら試し直さない。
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
                if (scope == .fileOnly ? unlink(url.path) : rmdir(url.path)) == 0 { return nil }
                let code = errno
                if code == ENOENT { return nil }
                return (ItemProblem(errno: code), code == EPERM || code == EBUSY)
            }
        }
    }

    /// 写す(表 3 の copy の利用者の項目の版。`FileCopyEngine.copy` の全体 ―― 一時名・クローンのやり直し・写した後の確かめ・
    /// RENAME_EXCL・書きかけの後始末)。宛先があれば `.exists`、元が運ぶ間に変わったら `.changedWhileCopying`。
    func copyItem(
        _ source: URL, to destination: URL, allowsCloning: Bool = true, onBytesCopied: @escaping (Int64) -> Void
    ) throws(ItemProblem) -> FileCopyEngine.Outcome {
        // 利用者が隠した項目の写しは隠したまま(一時名の印では区別できないので、写す前の元で見る)。
        let sourceIsHidden = (try? info(source, followingLinks: false, [.flags]).get())?.flags?.contains(.hidden) == true
        let outcome = try FileCopyEngine.copy(from: source, to: destination, allowsCloning: allowsCloning, onBytesCopied: onBytesCopied)
        if outcome.hasCompleteCopy, !sourceIsHidden { clearHiddenFlagLeftByTemporaryName(at: destination) }
        return outcome
    }

    /// 隠れた一時名(`.qooViewer-…`)から本来の名前へ置いた項目に残った「隠し」の印(UF_HIDDEN)を外す(2026-12-26、NAS へ写した動画
    /// 64 本が Finder でも Windows でも見えなくなった不具合)。SMB のサーバーは点で始まる名前を隠しとして見せ、**サンドボックスのアプリが
    /// 書いたものは、名前を変えてもその印が残る**(実機の NAS で実測。サンドボックスの外では残らない)。**置く前に外しても残る**ので、
    /// 置いた後に外す。外せなくても、項目は置けているので失敗にしない。本来の名前も点で始まるなら、隠しで正しいので触らない。
    func clearHiddenFlagLeftByTemporaryName(at url: URL) {
        guard !url.lastPathComponent.hasPrefix(".") else { return }
        var status = stat()
        guard lstat(url.path, &status) == 0, status.st_flags & UInt32(UF_HIDDEN) != 0 else { return }
        lchflags(url.path, status.st_flags & ~UInt32(UF_HIDDEN))
    }

    /// 1 つを今すぐゴミ箱へ送る(表 3 の trashNow。`FileManager.trashItem` ―― 「置き換える」で退避した元を送る)。送った先、送れなければ nil。
    func trashNow(_ url: URL) -> URL? {
        var resulting: NSURL?
        guard (try? FileManager.default.trashItem(at: url, resultingItemURL: &resulting)) != nil else { return nil }
        return resulting as URL?
    }

    /// エイリアスのファイルを書く(`URL.writeBookmarkData`。中身は `bookmark(for:use: .aliasFileContents)`)。宛先にあるファイルを
    /// 黙って置き換えるので、呼んだ側が一時の名前へ書いてから `move(_:to:replacing: .never)` で置く。
    func writeAlias(_ data: Data, to url: URL) throws(ItemProblem) {
        do {
            try URL.writeBookmarkData(data, to: url)
        } catch {
            throw ItemProblem(foundationError: error)
        }
    }

    /// 書き終えたファイルをディスクへ落とす(表 3 の synchronize。リンクを辿らずに開いて fsync し、閉じる)。fsync を持たない
    /// ファイルシステム(EINVAL・ENOTSUP)は失敗にしない。書くのが ZIPFoundation(`frameworkURL`)なので、書き手 `WritableFile` の口は使えない
    /// ―― 遅れて返る書き込みの失敗(ネットワークの共有)をここで拾う(今の `ZipCompressor.verifyWrittenArchive`)。
    func synchronize(_ url: URL) throws(ItemProblem) {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ItemProblem(errno: errno) }
        defer { close(descriptor) }
        if fsync(descriptor) != 0 {
            let code = errno
            if code != EINVAL, code != ENOTSUP { throw ItemProblem(errno: code) }
        }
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

    /// 消す試みを、一過性の失敗なら 0.1 秒おきに 3 回まで試し直す(`remove(_:_:)` のコメント)。`attempt` は済んだら nil、
    /// 失敗ならその答えと一過性か。**試し直しだけを切り離して確かめられるよう internal**(一過性の失敗は手元で起こせない)。
    static func retryingTransientRemoval(_ attempt: () -> (problem: ItemProblem, isTransient: Bool)?) throws(ItemProblem) {
        var retries = 0
        while let failure = attempt() {
            retries += 1
            guard retries <= 3, failure.isTransient, !Cancellation.isRequestedInCurrentScope else { throw failure.problem }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// 削除の失敗が一過性か(EPERM・EBUSY。`remove(_:_:)` のコメント)。
    static func isTransientRemovalFailure(_ error: any Error) -> Bool {
        let nsError = error as NSError
        let underlying = nsError.domain == NSPOSIXErrorDomain ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return false }
        return underlying.code == Int(EPERM) || underlying.code == Int(EBUSY)
    }

    /// 書きかけを片付ける。失敗しても投げない(呼び出し側は既に別の失敗・中止を伝えている)。
    /// **自分が書いたものにだけ使う**(`FileCopyEngine` の失敗時の片付け)。
    ///
    /// **書きかけに写った保護を外してから消し直す**(2026-09-14 の 2 回目の監査で実測)。copyfile はフォルダを写し終えるたびに
    /// そのフォルダの権限(0555 など)を掛け、ロック(`uchg`)も写すので、途中で止めた木は `removeItem` が EACCES / EPERM で
    /// 途中までしか消せず、宛先の名前のまま中途半端な木が残っていた(受領書が無いので取り消しでも誰も片付けない。
    /// 「置き換える」なら宛先を空けられず、元の項目が隠しフォルダに残ったままになった)。
    /// 保護を外すのは自分が書いた木だからできること ―― 他人の項目には使わない。
    static func removePartialWrite(at url: URL) {
        onCurrentThread { access in
            try? access.remove(url, .recursively)
            guard itemExists(at: url) else { return }
            liftWriteProtection(under: url)
            try? access.remove(url, .recursively)
        }
    }

    /// `root` と中の項目から、削除を断るもの(ロック・追記のみのフラグ、持ち主の書き込み・読み取り・実行権の無いフォルダ)を外す。
    /// **リンクを辿らない**(lstat / lchflags、chmod はフォルダにだけ)。フォルダは外してから中を読む(0000 のフォルダも開ける)。
    /// 再帰せずに自分のスタックで歩く(深い木でスレッドのスタックを使い切らない)。名前は `readdir` で(`._*` も拾う ―― FileManager は返さない)。
    static func liftWriteProtection(under root: URL) {
        let blockingFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
        var pending = [root.path]
        while let path = pending.popLast() {
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if info.st_flags & blockingFlags != 0 {
                lchflags(path, info.st_flags & ~blockingFlags)
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { continue }
            if info.st_mode & S_IRWXU != S_IRWXU {
                chmod(path, (info.st_mode & 0o7777) | S_IRWXU)
            }
            guard let children = try? entryNames(inFolderAt: path) else { continue }
            pending.append(contentsOf: children.map { (path as NSString).appendingPathComponent($0) })
        }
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
