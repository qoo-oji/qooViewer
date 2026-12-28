import Foundation

// MARK: - 取り決めたフォルダ(計画 fs-commonization の表 3 の agreedFolder)

/// ほかのプログラムと取り決めたフォルダ(`FileSystem.agreedFolder`。使うのは Debug の制御口だけ)。**この中でだけ**作る・書く・消す。
/// 相対パスは中から外へ出られない(`..`・絶対パスは断る)。
nonisolated struct WorkFolder: Sendable {
    let url: URL

    fileprivate init(url: URL) {
        self.url = url
    }

    private func location(_ relative: String) throws -> URL {
        try FileSystem.location(relative, in: url)
    }

    /// フォルダを作る(途中も ―― 置き場がまだ無いことがある)。
    func createFolder(_ relative: String, using access: borrowing FileAccess) throws {
        try FileManager.default.createDirectory(at: try location(relative), withIntermediateDirectories: true)
    }

    /// 中の項目を消す(ファイルなら unlink、空のフォルダなら rmdir。どちらでもなければ失敗)。
    func remove(_ relative: String, using access: borrowing FileAccess) throws {
        let path = try location(relative).path
        if unlink(path) == 0 { return }
        let code = errno
        if code == EPERM || code == EISDIR, rmdir(path) == 0 { return }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    /// 直下の名前(`readdir`。`._*` も省かない ―― `FileSystem.entryNames(inFolderAt:)`)。
    func entryNames(_ relative: String = "", using access: borrowing FileAccess) throws -> [String] {
        try FileSystem.entryNames(inFolderAt: try location(relative).path)
    }

    /// `data` を中の `relative` へ書く(`atomically` なら読む側が書きかけを読まない ―― 一時の名前から置き換える)。
    func write(_ data: Data, to relative: String, atomically: Bool = true, using access: borrowing FileAccess) throws {
        try access.write(data, to: .anyPlace(try location(relative)), atomically: atomically)
    }
}

nonisolated extension FileSystem {
    /// `folder` の中の場所。空の相対パスはそのフォルダそのもの。外へ出るパスは断る(`EPERM`)。
    static func location(_ relative: String, in folder: URL) throws -> URL {
        let components = relative.split(separator: "/", omittingEmptySubsequences: true)
        guard !relative.hasPrefix("/"), !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw POSIXError(.EPERM)
        }
        return components.isEmpty ? folder : folder.appendingPathComponent(components.joined(separator: "/"), isDirectory: false)
    }

    /// 置き場をほかのプログラムと取り決めたフォルダ(表 3 の agreedFolder。今使うのは Debug の制御口だけ ―― 外のスクリプトと決めた
    /// `QOO_DEBUG_CONTROL_DIR` か一時フォルダの `qooViewer-debug-control`)。作る・読む・書く・消すのはこの中だけ。
    static func agreedFolder(at url: URL) -> WorkFolder {
        WorkFolder(url: url)
    }

    /// 書かせる枠組み(ZIPFoundation の `.create`)へ渡す URL(表 3 の frameworkURL の書く側。読む側の
    /// `frameworkURL(for:)` と同じくファイルに触らないので取っ手を要らない)。書き先は一時の場所と書きかけの場所だけ。返すのは元の
    /// URL のままで、許可のスコープを寿命まで握るだけ。
    static func frameworkURL(writingTo target: WriteTarget) -> FrameworkFileURL {
        frameworkURL(for: target.url)
    }
}

// MARK: - 書く口(表 3 の openForWriting・WritableFile)

/// 開き方(表 3 の `WriteMode`)。
nonisolated enum WriteMode: Sendable {
    /// 新しく作る(在れば失敗。リンクを辿らない)。
    case createNew
    /// 作るか、在れば中身を空にして書く。
    case replace
    /// 在るファイルを読み書きする(追記・書き戻し ―― PDF の増分更新)。
    case update
}

/// 開いたファイル(`FileAccess.openForWriting`)。閉じるのは `close()` か解放のとき。
///
/// 書庫の部品が読み出しの途中(パッケージの閉包の中)で書くので、読み手 `ReadableFile` と同じく取っ手を受け取らず、呼んだ側の
/// スレッドで書く(表 3 の FileSystem の行の例外 ―― 開くのは取っ手の上)。失敗は OS のエラーのまま投げる(利用者に見せる文面を
/// 今と変えない)。
nonisolated final class WritableFile: @unchecked Sendable {
    let url: URL
    private let handle: FileHandle

    fileprivate init(url: URL, descriptor: Int32) {
        self.url = url
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// 今の位置へ書く(投げる版 ―― 投げない `write(_:)` はディスクフルで ObjC の例外になり、アプリが落ちた。qooLibrary 実測)。
    func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
    }

    /// `offset` から書く。
    func write(_ data: Data, at offset: UInt64) throws {
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: data)
    }

    /// `offset` から `count` バイト読む(`update` で開いたとき)。
    func read(at offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    /// 長さ(末尾の位置)。
    func length() throws -> UInt64 {
        try handle.seekToEnd()
    }

    /// `offset` で切り詰める。
    func truncate(at offset: UInt64) throws {
        try handle.truncate(atOffset: offset)
    }

    /// ディスクへ落としてから閉じる(遅れて返る書き込みの失敗を拾う ―― ネットワークの共有では、閉じるだけでは届かないものがある)。
    func closeSynchronized() throws {
        let code = FileSystem.synchronize(handle.fileDescriptor)
        try close()
        if code != 0 { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
    }

    /// 閉じる。
    func close() throws {
        try handle.close()
    }
}

nonisolated extension FileAccess {
    /// 書くために開く(表 3 の openForWriting)。書き先は `write` と同じく一時の場所と書きかけの場所(`anyPlace` は窓口の中だけ)。
    /// 開けなければ errno の `POSIXError`。
    func openForWriting(_ target: WriteTarget, _ mode: WriteMode) throws -> WritableFile {
        let url = target.url
        let flags: Int32 = switch mode {
        case .createNew: O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        case .replace: O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC
        case .update: O_RDWR | O_CLOEXEC
        }
        let descriptor = open(url.path, flags, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // 利用者の場所に作るもの: 書いた後で付ける日時を、SMB で保つため(`FileCopyEngine` の NOCACHE と同じ)。
        if case .anyPlace = target, case .createNew = mode { _ = fcntl(descriptor, F_NOCACHE, 1) }
        return WritableFile(url: url, descriptor: descriptor)
    }

}
