import Foundation

/// 実際にバイトを運ぶところ(改善要望7 段階 2、2026-09-13。qooLibrary の `FileCopyEngine` を写したもの)。
/// FileItems のコピーと、別ボリュームへの移動だけが使う。
///
/// ■ `FileManager.copyItem` をやめた理由
/// 進捗を報告せず中断もできない。
///
/// ■ 本来の名前へ直に写す(2026-12-26)
/// 以前は隠れた一時名へ写してから改名していた。途中で落ちると書きかけが利用者に見えず、SMB では隠しの印が残って、写した動画が
/// Finder でも Windows でも見えなくなった。いまは渡された場所(`PendingItem.url`)へ直に書き、作ったものを `PendingItem` に控える。
///
/// `COPYFILE_EXCL | COPYFILE_RECURSIVE` は、宛先に**同名のフォルダがあると失敗せず、その中へ合流して書く**(実測)。だからいちばん上の
/// フォルダは自分で `mkdir` し(在れば失敗)、中のフォルダは作る直前に、もう在れば止める。
///
/// ■ ファイルは 1 つずつ自分で作る
/// 木をたどるのとフォルダの権限・属性は `copyfile(3)` に任せ、ファイルは知らせの中で作って `COPYFILE_SKIP` を返す。
/// - まずクローンを試す(APFS の同じボリュームなら 1GB が 0ms。`COPYFILE_CLONE` を木に付けないのは、中身のある 0555 のフォルダや
///   ロックされたフォルダを含む木が必ず失敗するため。2026-09-14 実測)。
/// - できなければ、作る → 書きかけの印(`PendingItem.didCreate`)→ 中身と属性 → ディスクへ落とす → 閉じる
///   → 日時(`PendingItem.complete`)。`copyfile(3)` は作成日を写さず更新日にしてしまう(実測。クローンだけは写る)ので、中のフォルダも含めて
///   自分で元のものにする。
///
/// nonisolated: FileSystem のスレッドの上で同期に走る。
nonisolated enum FileCopyEngine {
    /// `source` を `pending` の場所へ複製する。false は中止。失敗・中止の片付けは `pending` の持ち主が行う。
    ///
    /// **写し終えたら、元が運ぶ間に変わっていないかを確かめる**(`MoveVerification`。変わっていたら `.changedWhileCopying`)。
    ///
    /// - Parameter allowsCloning: false で必ず実コピーにする。**テストのための逃げ道**
    ///   (進捗と中断が働くのはクローンできない経路だけなので)。本番は指定しない。
    /// - Parameter onBytesCopied: 実コピーのときだけ、増分のバイト数で呼ばれる。
    static func copy(
        from source: URL, to pending: PendingItem, allowsCloning: Bool = true, onBytesCopied: @escaping (Int64) -> Void
    ) throws(ItemProblem) -> Bool {
        let info = try FileSystem.onCurrentThread { $0.info(source, followingLinks: false, MoveVerification.stampFields.union(.kind)) }.get()
        let destination = pending.url.path
        let isFolder = info.kind == .folder
        // 末尾の `/` は、作っておいたフォルダの「中へ」写させるため(付けないと `宛先/名前/…` になる)。
        let context = CallbackContext(
            pending: pending, root: isFolder ? source.path + "/" : source.path, allowsCloning: allowsCloning, onBytesCopied: onBytesCopied
        )
        let result: Int32
        if info.kind == .file {
            result = context.copyFile(from: source.path, to: destination) ? 0 : -1
        } else {
            if isFolder {
                guard mkdir(destination, 0o700) == 0 else { throw ItemProblem(errno: errno) }
                pending.didCreate(destination)
            }
            let state = copyfile_state_alloc()
            defer { copyfile_state_free(state) }
            context.observe(state)
            // - NOFOLLOW: シンボリックリンクはリンクとして複製する(FileManager.copyItem と同じ)。
            // - EXCL: 宛先があれば失敗する。
            result = copyfile(
                context.root, destination, state, copyfile_flags_t(COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW | COPYFILE_RECURSIVE)
            )
            if result != 0, context.failure == 0 { context.failure = errno }
            if result == 0, !isFolder { pending.didCreate(destination, marking: false) }
        }
        if context.didCancel { return false }
        guard result == 0 else { throw ItemProblem(errno: context.failure) }
        if MoveVerification.sourceWasModified(
            before: MoveVerification.stamp(info), source: source, destination: pending.url, written: context.written,
            trustsModificationDate: FileSystem.volumes().traits(of: source).trustsModificationDate
        ) {
            // 比べている途中の中止は、木を数え終えられず「変わった」に見える(2026-12-28 のレビュー)。
            if Cancellation.isRequestedInCurrentScope { return false }
            throw .changedWhileCopying
        }
        // いちばん上のフォルダは、作った印と、中へ書いて変わった更新日が残っている。
        if isFolder { pending.complete(likeItemAt: source) }
        return true
    }

    /// status callback が読み書きする箱。copyfile は呼び出し元のスレッドで同期に走るので並行アクセスは無い。
    private final class CallbackContext {
        let pending: PendingItem
        let root: String
        let onBytesCopied: (Int64) -> Void
        /// クローンできないと分かったら(別のボリューム・持たない形式)、以後のファイルでは試さない。
        var allowsCloning: Bool
        var didCancel = false
        var failure: Int32 = 0
        /// 今のファイルで報告したバイト数(`COPYFILE_STATE_COPIED` は今のファイルの累計)。
        var reported: Int64 = 0
        /// 書いたファイルの数と大きさ(元の木と比べる。`MoveVerification`)。
        var written = MoveVerification.TreeSummary()

        init(pending: PendingItem, root: String, allowsCloning: Bool, onBytesCopied: @escaping (Int64) -> Void) {
            self.pending = pending
            self.root = root
            self.allowsCloning = allowsCloning
            self.onBytesCopied = onBytesCopied
        }

        func observe(_ state: copyfile_state_t?) {
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(statusCallback, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
        }

        /// 1 つのファイル(型コメント「ファイルは 1 つずつ自分で作る」)。失敗・中止なら false。
        func copyFile(from source: String, to destination: String) -> Bool {
            if allowsCloning {
                if clonefile(source, destination, UInt32(CLONE_NOFOLLOW | CLONE_ACL)) == 0 {
                    written.add(name: source, size: pending.didCreate(destination, marking: false))
                    return true
                }
                failure = errno
                if failure == EEXIST { return false }
                if failure == EXDEV || failure == ENOTSUP { allowsCloning = false }
            }
            let input = open(source, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard input >= 0 else { failure = errno; return false }
            defer { close(input) }
            let output = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard output >= 0 else { failure = errno; return false }
            pending.didCreate(destination)
            reported = 0
            let state = copyfile_state_alloc()
            defer { copyfile_state_free(state) }
            observe(state)
            // `copyfile(パス)` が自分でしていること(Apple のソース)。`fcopyfile` はしないので、SMB では、閉じた後に付けた更新日が、遅れて届く
            // 書き込みで「今」に戻った(2026-12-26、NAS で実測)。`COPYFILE_NOCACHE` は使わない ―― macOS 26.4 からで、それより前には無い。
            _ = fcntl(input, F_NOCACHE, 1)
            _ = fcntl(output, F_NOCACHE, 1)
            var code = fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_ALL)) == 0 ? 0 : errno
            var size = stat()
            fstat(output, &size)
            if code == 0 { code = FileSystem.synchronize(output) }
            // 閉じるときに返る失敗(ネットワークの共有の、遅れて分かる書き込みの失敗)も拾う。
            if close(output) != 0, code == 0 { code = errno }
            failure = code
            written.add(name: source, size: Int64(size.st_size))
            guard code == 0, !didCancel else { return false }
            var original = stat()
            if fstat(input, &original) == 0 { pending.complete(at: URL(filePath: destination, directoryHint: .notDirectory), like: original) }
            return true
        }
    }

    /// **アクター隔離された型の内側に置かない** ―― C の関数ポインタへ変換されるクロージャが
    /// 隔離付きとみなされ、実行アクターの表明で落ちる。nonisolated enum の static なので安全。
    private static let statusCallback: copyfile_callback_t = { what, stage, state, source, destination, contextPointer in
        guard let contextPointer else { return COPYFILE_CONTINUE }
        let context = Unmanaged<CallbackContext>.fromOpaque(contextPointer).takeUnretainedValue()

        // リンクなどは copyfile が作る。中断を受ける前に控える(控えずに止まると、片付けから漏れて残る)。
        if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_FINISH, let destination {
            context.pending.didCreate(String(cString: destination), marking: false)
        }
        // 中断はどの段階でも受ける(大きな 1 ファイルの途中でも止まれる)。
        if Cancellation.isRequestedInCurrentScope {
            context.didCancel = true
            return COPYFILE_QUIT
        }
        if what == COPYFILE_COPY_DATA {
            guard stage == COPYFILE_PROGRESS else { return stage == COPYFILE_ERR ? COPYFILE_QUIT : COPYFILE_CONTINUE }
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            context.onBytesCopied(Int64(copied) - context.reported)
            context.reported = Int64(copied)
            return COPYFILE_CONTINUE
        }
        let isRoot = source.map { strcmp($0, context.root) == 0 } ?? false
        // **エラー段階で COPYFILE_CONTINUE を返さない。** それは「その失敗は無視して続けろ」の指示で、
        // 戻り値まで成功になる ―― EXCL の拒否も権限エラーもディスク不足も黙って握り潰された
        // (qooLibrary の回帰テストが捕まえた)。QUIT なら -1 と errno が返る。例外は、自分で先に作っておいたフォルダだけ。
        if stage == COPYFILE_ERR {
            let code = errno
            if what == COPYFILE_RECURSE_DIR, code == EEXIST { return COPYFILE_CONTINUE }
            context.failure = code
            return COPYFILE_QUIT
        }
        // 自分で作ったフォルダには、copyfile が拡張属性(タグ・アイコンなど)と ACL を写さない(上の EEXIST で飛ばす)。中を写し終えてから、
        // 権限とロックが写る前に写す(先に写すと、書き込みを拒む ACL が中を写すのを妨げる)。
        if what == COPYFILE_RECURSE_DIR_CLEANUP, stage == COPYFILE_START,
           copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL | COPYFILE_NOFOLLOW)) != 0 {
            context.failure = errno
            return COPYFILE_QUIT
        }
        guard !isRoot, let source, let destination else { return COPYFILE_CONTINUE }
        let isStart = stage == COPYFILE_START
        var info = stat()
        if what == COPYFILE_RECURSE_DIR, isStart {
            // 他人が先に作ったフォルダへ合流させない(型コメント)。
            guard lstat(destination, &info) != 0 else {
                context.failure = EEXIST
                return COPYFILE_QUIT
            }
            // 控えるのは作る前(作った後の知らせは、中を写し終えるまで来ない)。同じものかは片付けるときに見る。
            guard mkdir(destination, 0o700) == 0 else {
                context.failure = errno
                return COPYFILE_QUIT
            }
            context.pending.didCreate(String(cString: destination))
        } else if what == COPYFILE_RECURSE_DIR_CLEANUP, stage == COPYFILE_FINISH, lstat(source, &info) == 0 {
            context.pending.complete(at: URL(filePath: String(cString: destination), directoryHint: .isDirectory), like: info)
        } else if what == COPYFILE_RECURSE_FILE, isStart, lstat(source, &info) == 0, FileAccess.kind(of: info.st_mode) == .file {
            return context.copyFile(from: String(cString: source), to: String(cString: destination)) ? COPYFILE_SKIP : COPYFILE_QUIT
        }
        return COPYFILE_CONTINUE
    }
}
