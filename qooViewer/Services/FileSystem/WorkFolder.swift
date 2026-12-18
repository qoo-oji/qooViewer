import Foundation

// MARK: - 作業フォルダ(計画 fs-commonization の表 3 の WorkFolder・agreedFolder)

/// 窓口が作って渡す作業フォルダ、またはほかのプログラムと取り決めたフォルダ(`FileSystem.agreedFolder`)。機能(書庫の形式の部品・
/// Debug の制御口)は**この中でだけ**作る・書く・消す・権限を変える。相対パスは中から外へ出られない(`..`・絶対パスは断る)。
///
/// 圧縮・取り出しの作業フォルダは `FileItems` が出力先の隣に作り(`makeWorkFolder`)、出来たものを利用者のフォルダへ置くのも
/// `FileItems`(`placeExclusively`)。以前は `ArchiveExtractor`・`ZipCompressor` が mkdir・unlink・chmod・removeItem と
/// `exclusiveRename` で自分で行っていた(段 5)。
nonisolated struct WorkFolder: Sendable {
    let url: URL

    fileprivate init(url: URL) {
        self.url = url
    }

    /// 中の場所。空の相対パスはこのフォルダそのもの。外へ出るパスは断る(`EPERM`)。
    func location(_ relative: String) throws -> URL {
        let components = relative.split(separator: "/", omittingEmptySubsequences: true)
        guard !relative.hasPrefix("/"), !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw POSIXError(.EPERM)
        }
        return components.isEmpty ? url : url.appendingPathComponent(components.joined(separator: "/"))
    }

    /// フォルダを 1 つ作る(0o755。途中は作らない ―― 呼ぶ側が上から順に作る)。**既にあるのがフォルダなら成功、フォルダでなければ
    /// 失敗**(ファイル・リンクを辿らない)。失敗は errno の `POSIXError`。
    /// - Parameter intermediate: 途中(このフォルダそのものとその上も)を作る(取り決めたフォルダ ―― 置き場がまだ無いことがある)。
    func createFolder(_ relative: String, intermediate: Bool = false, using access: borrowing FileAccess) throws {
        if intermediate {
            try FileManager.default.createDirectory(at: try location(relative), withIntermediateDirectories: true)
            return
        }
        let path = try location(relative).path
        if mkdir(path, 0o755) == 0 { return }
        let code = errno
        var info = stat()
        guard code == EEXIST, lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// 新しいファイルを作って書く口を返す(`O_CREAT | O_EXCL | O_NOFOLLOW`、0o644 ―― 既存の何かを辿って書かない)。
    func create(_ relative: String, using access: borrowing FileAccess) throws -> WritableFile {
        try access.openForWriting(.anyPlace(try location(relative)), .createNew)
    }

    /// 中の項目を消す(ファイルなら unlink、空のフォルダなら rmdir。どちらでもなければ失敗)。
    func remove(_ relative: String, using access: borrowing FileAccess) throws {
        let path = try location(relative).path
        if unlink(path) == 0 { return }
        let code = errno
        if code == EPERM || code == EISDIR, rmdir(path) == 0 { return }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    /// 書かせる枠組み(ZIPFoundation の `.create`)へ渡す、中の場所の URL(表 3 の frameworkURL の書く側)。
    func frameworkURL(writing relative: String, using access: borrowing FileAccess) throws -> FrameworkFileURL {
        FileSystem.frameworkURL(writingTo: .anyPlace(try location(relative)))
    }

    /// アクセス権を変える(リンクの先 ―― `chmod`)。失敗は捨てる(今の使い方はどれも「できれば」)。
    func setPermissions(_ relative: String, _ mode: mode_t, using access: borrowing FileAccess) {
        guard let path = try? location(relative).path else { return }
        chmod(path, mode)
    }

    /// 直下の名前(`readdir`。`._*` も省かない ―― `FileSystem.entryNames(inFolderAt:)`)。
    func entryNames(_ relative: String = "", using access: borrowing FileAccess) throws -> [String] {
        try FileSystem.entryNames(inFolderAt: try location(relative).path)
    }

    /// 空になった作業フォルダを外す。FAT/exFAT でカーネルが作った AppleDouble(`._*`)は先に消し、**空のときだけ** `rmdir` する ――
    /// `._` だけが残った exFAT のフォルダへの `rmdir` はカーネルごと固まった(2026-09-15 の実測)。何か残っていれば外さない(隠しの
    /// 作業フォルダが残るだけ)。展開と圧縮の終わりで同じ。
    func removeIfEmpty(using access: borrowing FileAccess) {
        for name in (try? entryNames(using: access)) ?? [] where name.hasPrefix("._") {
            try? remove(name, using: access)
        }
        if (try? entryNames(using: access))?.isEmpty == true {
            rmdir(url.path)
        }
    }

    /// `data` を中の `relative` へ書く(`atomically` なら読む側が書きかけを読まない ―― 一時の名前から置き換える)。
    func write(_ data: Data, to relative: String, atomically: Bool = true, using access: borrowing FileAccess) throws {
        try access.write(data, to: .anyPlace(try location(relative)), atomically: atomically)
    }
}

/// 作業フォルダの用途(名前の頭は窓口が決める。一覧で隠す・写しの名前の長さを確かめる決まりは名前の頭に頼る ――
/// `FileBrowserListing.appWorkingItemPrefix`)。
nonisolated enum WorkPurpose: Sendable {
    case extracting
    case compressing

    var prefix: String {
        switch self {
        case .extracting: ".qooViewer-extract-"
        case .compressing: ".qooViewer-compress-"
        }
    }
}

nonisolated extension FileAccess {
    /// `folder` の中に作業フォルダを作る(所有者だけが読める 0o700 ―― 書いている途中を他人に見せない)。最後の移動を名前の付け替えで
    /// 一瞬にするため、置き先と同じフォルダに作る(別のボリュームから運ぶと全部をもう一度写す)。失敗は `ItemProblem`(利用者に見せる文へは
    /// 呼んだ `FileItems` が `folder` についての失敗として写す。段 6)。
    func makeWorkFolder(in folder: URL, _ purpose: WorkPurpose) throws(ItemProblem) -> WorkFolder {
        let url = folder.appendingPathComponent("\(purpose.prefix)\(UUID().uuidString)", isDirectory: true)
        guard mkdir(url.path, 0o700) == 0 else {
            throw ItemProblem(errno: errno)
        }
        return WorkFolder(url: url)
    }
}

nonisolated extension FileSystem {
    /// 置き場をほかのプログラムと取り決めたフォルダ(表 3 の agreedFolder。今使うのは Debug の制御口だけ ―― 外のスクリプトと決めた
    /// `QOO_DEBUG_CONTROL_DIR` か一時フォルダの `qooViewer-debug-control`)。作る・読む・書く・消すのはこの中だけ。
    static func agreedFolder(at url: URL) -> WorkFolder {
        WorkFolder(url: url)
    }

    /// 書かせる枠組み(ZIPFoundation の `.create`・CGPDFContext)へ渡す URL(表 3 の frameworkURL の書く側。読む側の
    /// `frameworkURL(for:)` と同じくファイルに触らないので取っ手を要らない)。書き先は一時の場所と作業フォルダの中だけ。返すのは元の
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

    /// 閉じる(閉じるときの失敗 ―― 遅れて返る書き込みの失敗 ―― を拾う)。
    func close() throws {
        try handle.close()
    }
}

nonisolated extension FileAccess {
    /// 書くために開く(表 3 の openForWriting)。書き先は `write` と同じく一時の場所と作業フォルダの中(`anyPlace` は窓口の中だけ)。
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
        return WritableFile(url: url, descriptor: descriptor)
    }

}
