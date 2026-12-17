import Foundation
import Synchronization

/// qooViewerが作る一時ファイル(入れ子になった書庫の展開物)の置き場所と、その後始末。
///
/// ■ なぜ専用の仕組みが要るのか
/// 入れ子の書庫(書庫の中の書庫・フォルダの中に並んだ書庫)を1冊として開くとき、環境設定の
/// メモリ予算より大きい中の書庫は一時ファイルへ書き出す(NestedArchiveResolver参照。予算に
/// 収まるものはメモリのまま開けるのでディスクに出ない。2026-09まではrar/7zのライブラリが
/// ファイルパスを要求したため、この2形式は大きさによらず一時ファイルだった)。その削除は
/// 個々の所有者(現在はNestedArchiveResolverのTemporaryArchiveFile)の`deinit`に任せてあるが、
/// **本を開いたままアプリを終了すると`deinit`は走らない**(プロセスがそのまま消える)ため、
/// 終了のたびに数百MB〜1GB超の書庫が`~/Library/Containers/<bundle id>/Data/tmp`へ
/// 残り続けていた。実際に、11日ぶん・120個・8.4GBが溜まっているのを確認した。
/// OSはサンドボックスのこのディレクトリを自動では掃除しない(11日前のファイルが残っていた)。
///
/// なお、当時と違って今は「本1冊ぶんの入れ子書庫が全部ディスクに載る」ことは無く、
/// 同時に載るのはResolverの予算に収まる数本だけになっている。それでも、この3段構えは
/// **異常終了で取り残された残骸を拾う最後の網**として引き続き必要。
///
/// ■ 三段構え
/// 1. 一時ファイルはすべて**起動ごとのサブディレクトリ**(`tmp/qooViewer-<pid>/`)に置く。
///    どのファイルがどのプロセスのものかが名前だけで分かる。
/// 2. 起動時に`removeStaleSessionDirectories()`で、**生きていないプロセスのサブディレクトリ**を
///    まとめて削除する。クラッシュ・強制終了・停電など、どんな終わり方をしても次の起動で
///    片付く。以前の版が`tmp/`直下へ直接書いていた`<UUID>.<書庫拡張子>`も同時に片付ける。
/// 3. 正常終了時は`removeSessionDirectory()`(AppDelegate.applicationWillTerminate から `QooViewerApp.cleanUpAtTermination` がメインの外で)で自分の
///    ぶんをその場で消す。次回起動を待たずに空く。
///
/// 本を閉じたときの個別削除(NestedArchiveResolver.purgeAll → TemporaryArchiveFile.deinit)は
/// そのまま残してある(長く起動したままの利用ではそちらが主役で、ここは取りこぼしを拾う網)。
///
/// nonisolated: BookLoader(Task.detached内)とBookContentsBrowserState(MainActor)の両方から
/// 使うため(ArchiveReading.swift冒頭のコメント参照)。状態を持たないので隔離は要らない。
nonisolated enum TemporaryFileStore {
    private static let sessionDirectoryPrefix = "qooViewer-"

    /// このプロセス専用のディレクトリ。初回のmakeFileURL(extension:)で作られる。
    static let sessionDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(sessionDirectoryPrefix)\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    /// 一時ファイルの置き場所を1つ払い出す(ファイル自体はまだ作らない)。
    /// セッションのディレクトリが無ければここで作る。作成に失敗した場合は、呼び出し側の
    /// `Data.write(to:)`が失敗してその入れ子の書庫が飛ばされるだけで、他には影響しない
    /// (従来の、`tmp/`直下への書き込みに失敗した場合と同じ扱い)。
    static func makeFileURL(extension ext: String) -> URL {
        try? FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        return sessionDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
    }

    /// ネットワークボリュームの写しの拡張子(`StagedFileSource` が `makeFileURL(extension:)` へ渡す。`temporaryUsage` が写しを見分ける)。
    static let stagedFileExtension = "staged"

    /// 自分のセッションのディレクトリを丸ごと消す(正常終了時)。`directory` はテストが自分の一時フォルダを渡すための口(既定は自分のセッション)。
    static func removeSessionDirectory(_ directory: URL = sessionDirectory) {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 他のセッションが残した一時ファイルを消す(起動時)。
    ///
    /// - `qooViewer-<pid>/`: そのpidのプロセスが生きていなければ消す。生きているかどうかは
    ///   `kill(pid, 0)`で判定する(シグナルは送らない。成功、または権限エラー(EPERM)なら
    ///   存在している)。pidが別のプロセスに再利用されていた場合は「生きている」と見なして
    ///   消さないが、その場合も次回以降の起動で消える。安全側に倒す。
    /// - `tmp/`直下の`<UUID>.<書庫拡張子>`: セッションディレクトリを導入する前の版が
    ///   残したもの。現在の版はこの形で書かないので、見つかれば必ず残骸。
    ///
    /// ディレクトリの列挙と削除を伴うため、メインスレッドで呼ばないこと
    /// (窓口の `FileSystem.prepareAtLaunch` が FileSystem の上で呼ぶ)。`root` はテストが自分の一時フォルダを渡す口。
    static func removeStaleSessionDirectories(in root: URL = FileManager.default.temporaryDirectory) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return }

        for entry in entries {
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isStaleEntry(entry, isDirectory: isDirectory) else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }

    /// `tmp/`直下のエントリが、**他の(もう生きていない)セッションの残骸**か。
    /// 起動時の掃除(removeStaleSessionDirectories)と、リソースモニタの異常判定
    /// (StorageUsageScanner)が同じ基準で数えるために共有している。
    /// - `qooViewer-<pid>/`で、そのpidが生きていない
    /// - 旧形式の`<UUID>.<書庫拡張子>`
    static func isStaleEntry(_ url: URL, isDirectory: Bool) -> Bool {
        let name = url.lastPathComponent
        if isDirectory, name.hasPrefix(sessionDirectoryPrefix) {
            guard let pid = pid_t(name.dropFirst(sessionDirectoryPrefix.count)) else { return false }
            return pid != ProcessInfo.processInfo.processIdentifier && !isProcessAlive(pid)
        }
        return !isDirectory && isLegacyTemporaryArchive(name)
    }

    private static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// 以前の版が`tmp/`直下へ書いていた一時ファイルの名前か(`<UUID>.<書庫拡張子>`)。
    /// UUIDの形を厳密に見るのは、このディレクトリにある他のもの(OSの`TemporaryItems`、
    /// 状態復元の`savedState`、診断ログ等)を巻き込まないため。
    private static func isLegacyTemporaryArchive(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        return isArchiveFile(name) && UUID(uuidString: stem) != nil
    }
}

// MARK: - 窓口の一時の場所(計画 fs-commonization の表 3「temporaryFile」。段 5)

/// 一時の項目の寿命の意味(表 3 の `TemporaryKind`)。機能は意味だけを選び、置き場・名前・権限は窓口が決める。
nonisolated enum TemporaryKind: Sendable, Equatable {
    /// この起動のセッションのフォルダ(`TemporaryFileStore.sessionDirectory`)。持ち主が手放したら消え、終わり損ねても次の起動で片付く。
    case untilNextLaunch
    /// 書き上げてから `FileItems.place` で `destination` へ置く。置き場は許可の形で窓口が決める: 宛先のフォルダに書ければ宛先の隣の隠し名
    /// (`placingPrefix`。以前の本の書き出しと同じ ―― 同じボリュームなので置くのは名前の付け替えだけ)、書けなければ(保存パネルで選んだ
    /// ファイル 1 つの許可 ―― サンドボックスが隣に作るのを断る)宛先と同じボリュームの置き換え用のフォルダ(以前の表紙の書き出しと同じ
    /// ―― ShelfCoverArchive の旧コメント)、それも取れなければこの起動のセッションのフォルダ。
    case forPlacing(at: URL)
}

/// 窓口が作った一時の項目(ファイルかフォルダ)。**持ち主が誰もいなくなったら窓口が消す**(`FileSystem.submit` の上で。待たない)。
/// 以前は持ち主ごとに消し方を書いていた(入れ子の書庫の `TemporaryArchiveFile.deinit`、本の中身ブラウザの `temporaryFileURLs`、
/// ウインドウの `removeTemporaryCopies`、書き出しの後片付け)ものを、この型の寿命 1 つにまとめた。ウインドウどうしで分け合う一時の写しは、
/// 同じ値を持ち合う(`TemporaryCopyRegistry`)。
///
/// 消すのは参照が消えたとき(ARC)なので、アプリの終了で消し損ねたものは、次の起動の片付け(`FileSystem.prepareAtLaunch`)が拾う。
nonisolated final class TemporaryFile: @unchecked Sendable {
    let url: URL
    /// 置き換え用のフォルダのように、この項目のために窓口が作った入れ物(項目と一緒に消す)。
    private let container: URL?
    /// 置いた(`FileItems.place`)・捨てた(`discard`)後は、手放しても消さない(置いた先は利用者のもの)。
    private let finished = Mutex(false)

    fileprivate init(url: URL, container: URL?) {
        self.url = url
        self.container = container
    }

    deinit {
        guard !finished.withLock({ $0 }) else { return }
        let url = url
        let container = container
        FileSystem.submit(urgency: .soon) { _ in TemporaryFileStore.remove(url, container: container) }
    }

    /// いま消す(取っ手の上で)。以後は手放しても何もしない。
    func discard(using access: borrowing FileAccess) {
        guard finish() else { return }
        TemporaryFileStore.remove(url, container: container)
    }

    /// 置き終えた(`FileItems.place` が呼ぶ)。項目はもう利用者の場所にあるので、入れ物だけを片付ける。
    func didPlace() {
        guard finish() else { return }
        if let container { FileSystem.submit(urgency: .soon) { _ in TemporaryFileStore.remove(container, container: nil) } }
    }

    private func finish() -> Bool {
        finished.withLock { done in
            defer { done = true }
            return !done
        }
    }
}

nonisolated extension FileAccess {
    /// 一時の項目の場所を 1 つ払い出す(表 3 の temporaryFile)。項目そのものは作らない(書くのは機能 ―― 書庫の取り出し・書き出し)。
    /// 置き場のフォルダはここで作る。作れなければ投げる。
    /// - Parameter fileExtension: 付ける拡張子(空なら付けない)。
    func temporaryFile(_ kind: TemporaryKind, extension fileExtension: String) throws -> TemporaryFile {
        func named(_ prefix: String, in folder: URL) -> URL {
            let url = folder.appendingPathComponent(prefix + UUID().uuidString, isDirectory: false)
            return fileExtension.isEmpty ? url : url.appendingPathExtension(fileExtension)
        }
        switch kind {
        case .untilNextLaunch:
            try FileManager.default.createDirectory(at: TemporaryFileStore.sessionDirectory, withIntermediateDirectories: true)
            return TemporaryFile(url: named("", in: TemporaryFileStore.sessionDirectory), container: nil)
        case .forPlacing(let destination):
            let folder = destination.deletingLastPathComponent()
            let beside = named(TemporaryFileStore.placingPrefix, in: folder)
            // 宛先の隣に作れるか(書く権限と、サンドボックスの許可の形)は、実際にその名前で作ってみて決める。作ったものはすぐ消して
            // 名前だけを渡す ―― ZIPFoundation の `.create` は在る項目へは書かない(`.withoutOverwriting`)。
            let descriptor = open(beside.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
            if descriptor >= 0 {
                close(descriptor)
                unlink(beside.path)
                return TemporaryFile(url: beside, container: nil)
            }
            if let replacement = try? FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true
            ) {
                return TemporaryFile(url: named(TemporaryFileStore.placingPrefix, in: replacement), container: replacement)
            }
            try FileManager.default.createDirectory(at: TemporaryFileStore.sessionDirectory, withIntermediateDirectories: true)
            return TemporaryFile(url: named(TemporaryFileStore.placingPrefix, in: TemporaryFileStore.sessionDirectory), container: nil)
        }
    }

    /// この起動の一時の場所を丸ごと消す(終了の時。`QooViewerApp.cleanUpAtTermination`)。`folder` はテストが自分の一時フォルダを渡す口。
    func removeTemporaryItemsOfThisLaunch(_ folder: URL = TemporaryFileStore.sessionDirectory) {
        TemporaryFileStore.removeSessionDirectory(folder)
    }
}

nonisolated extension FileSystem {
    /// `url` が窓口の一時の場所(この起動のセッションのフォルダ)の中か。**パスだけで決める**(ファイルに触らない)。
    /// 以前の `MangaBook.isTemporaryCopy` が `TemporaryFileStore.sessionDirectory` で見ていたこと。
    static func isTemporaryItem(_ url: URL) -> Bool {
        PlaceKey(url).isAtOrUnder(PlaceKey(TemporaryFileStore.sessionDirectory))
    }

    /// `folder` に残った、前の回の置くための一時の項目(`TemporaryKind.forPlacing` が宛先の隣に作ったもの)を消す。書き出しの途中で
    /// アプリが落ちると消す機会が無く、保存先に隠れたまま残る(数百 MB のこともある)。起動時にはそのフォルダへの許可が無いので、**次に
    /// そのフォルダへ置くとき**に片付ける(以前の `BookExportViewModel.sweepStaleTemporaryFiles`。2026-10-05)。消すのは名前の形が合い
    /// (`TemporaryFileStore.isPlacingLeftover`)、`staleAge` より古いものだけ ―― 走っているほかの書き出し(別のウインドウ)の一時ファイルを
    /// 消さない。
    static func sweepPlacingLeftovers(in folder: URL, now: Date = Date()) async {
        await run(urgency: .soon) { access in
            // 一時の項目は隠しファイル(名前がドットで始まる)。
            guard let listed = try? access.list(folder, ListOptions(includesHidden: true), [.dates]) else { return }
            for item in listed where TemporaryFileStore.isPlacingLeftover(item.name) {
                guard let modified = item.info.modified,
                      now.timeIntervalSince(modified) > TemporaryFileStore.placingLeftoverAge
                else { continue }
                try? FileManager.default.removeItem(at: item.url)
            }
        }
    }
}

nonisolated extension TemporaryFileStore {
    /// 宛先の隣に作る置くための一時の項目の名前の頭(以前の `BookExportViewModel.temporaryFilePrefix`。一覧で隠す頭
    /// `FileBrowserListing.appWorkingItemPrefix` で始まる)。
    static let placingPrefix = ".qooViewer-export-"
    /// 置くための一時の項目の残りとみなすまでの時間(`FileSystem.sweepPlacingLeftovers`)。
    static let placingLeftoverAge: TimeInterval = 24 * 60 * 60

    /// 置くための一時の項目の名前か(頭・UUID・拡張子が合うものだけ。利用者のファイルを消さない)。拡張子は書き出しの 3 形式と表紙の zip。
    static func isPlacingLeftover(_ name: String) -> Bool {
        guard name.hasPrefix(placingPrefix) else { return false }
        let rest = String(name.dropFirst(placingPrefix.count))
        let stem = (rest as NSString).deletingPathExtension
        let ext = (rest as NSString).pathExtension.lowercased()
        return UUID(uuidString: stem) != nil && ["cbz", "epub", "pdf", "zip"].contains(ext)
    }

    /// 一時の項目(と、そのために作った入れ物)を消す。失敗しても投げない。
    static func remove(_ url: URL, container: URL?) {
        try? FileManager.default.removeItem(at: url)
        if let container { try? FileManager.default.removeItem(at: container) }
    }
}

nonisolated extension FileSystem {
    /// この起動の一時の場所(`TemporaryKind.untilNextLaunch`)に、`fill` が渡すバイト列を順に書いたファイルを作る。書き終えたら返し、
    /// `fill` か書き込みが投げたら書きかけを消して投げる(持ち主が居なくなるので窓口が消す)。
    ///
    /// **読み手の例外の側**(表 1 の 6): 書庫の中の書庫を一時ファイルへ書き出すのは、本を読む所(ビューアの `PageLoader` の actor の上)で
    /// 起きる ―― 読み手 `ReadableFile` と同じく、呼んだ側のスレッドで書く。取っ手を受け取らないのはそのため(読みを actor の外へ出すのは
    /// 別の計画「開いた本」)。以前は書庫の部品が 1 つずつ(zip・セントラルディレクトリの zip・rar・7z)`createFile` と `FileHandle` で
    /// 書いていたものを、読み出し `readEntry` とこの書き込みの組へまとめた(段 5)。
    ///
    /// 書き込みは 1MB ずつまとめる(以前の zip の書き出しと同じ桁 ―― 2026-10-05 の効率の監査 C3。部品の読み出しは 256KB ずつ届く)。
    /// - Parameter folder: 置き場(テストが自分の一時フォルダを渡す口。既定はこの起動の場所)。
    static func spillToTemporaryFile(
        extension fileExtension: String, in folder: URL = TemporaryFileStore.sessionDirectory,
        _ fill: (_ write: (Data) throws -> Void) throws -> Void
    ) throws -> TemporaryFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(UUID().uuidString, isDirectory: false)
        if !fileExtension.isEmpty { url.appendPathExtension(fileExtension) }
        // 書き出しより先に持ち主を作る(この後どこで失敗しても、書きかけは手放した時点で消える)。
        let file = TemporaryFile(url: url, container: nil)
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw ItemProblem(errno: errno) }
        defer { close(descriptor) }
        let flushSize = 1 << 20
        var pending = Data()
        func flush() throws {
            var offset = 0
            while offset < pending.count {
                let written = pending.withUnsafeBytes { raw in
                    Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                }
                guard written >= 0 else {
                    let code = errno
                    if code == EINTR { continue }
                    throw ItemProblem(errno: code)
                }
                offset += written
            }
            pending.removeAll(keepingCapacity: true)
        }
        do {
            try fill { chunk in
                pending.append(chunk)
                if pending.count >= flushSize { try flush() }
            }
            try flush()
        } catch {
            // 書きかけは失敗を伝える前に消し終える(以前の書庫の `extract` と同じ ―― 手放すのを待つと、失敗の後も少しの間残る)。
            onCurrentThread { file.discard(using: $0) }
            throw error
        }
        return file
    }
}

/// 一時の場所の使用量(表 3 の temporaryUsage。リソースモニタの内訳 ―― `StorageUsageScanner`)。どれもディスクの上で確保されている
/// バイト数(`DiskFootprint`)。
nonisolated struct TemporaryUsage: Equatable, Sendable {
    /// この起動の一時の項目のうち、入れ子の書庫の展開物(「新しい本として開く」の一時コピーも)。
    var nestedBytes = 0
    var nestedFileCount = 0
    /// この起動の一時の項目のうち、ネットワークボリュームの写し(スパースなので読んだぶんだけ)。
    var stagedBytes = 0
    var stagedFileCount = 0
    /// 前の(もう生きていない)起動が残したもの(`TemporaryFileStore.isStaleEntry`。起動時に片付くので通常 0)。
    var staleBytes = 0
    var staleEntryCount = 0
    /// 一時フォルダ全体(上のどれにも当たらない OS の置き土産も含む。コンテナの合計に足すため)。
    var totalBytes = 0
}

nonisolated extension FileAccess {
    /// 一時フォルダ(`root`)を 1 回走査して、この起動の一時の項目(`session`)と前の起動の残りの量を数える。シンボリックリンクは
    /// 辿らず数えない。取り消されたら nil。以前は `StorageUsageScanner` が一時フォルダの中を自分で数え、`isStaleEntry` で判定していた
    /// (段 5 で窓口へ)。`root` と `session` はテストが自分の木を渡す口(既定はこのプロセスのもの)。
    func temporaryUsage(
        root: URL = FileManager.default.temporaryDirectory, session: URL = TemporaryFileStore.sessionDirectory
    ) -> TemporaryUsage? {
        var usage = TemporaryUsage()
        // 前の起動の残りは直下の一覧で決める(`removeStaleSessionDirectories` と同じ基準)。中身の量は下の 1 回の走査で数える。
        var staleFolders: [String] = []
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard TemporaryFileStore.isStaleEntry(entry, isDirectory: isDirectory) else { continue }
                usage.staleEntryCount += 1
                if isDirectory { staleFolders.append(PlaceKey(entry).value) }
            }
        }
        let keys = DiskFootprint.resourceKeys.union([.isRegularFileKey, .isSymbolicLinkKey])
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [])
        else { return usage }
        let rootPath = PlaceKey(root).value
        let sessionPath = PlaceKey(session).value
        for case let url as URL in enumerator {
            if Cancellation.isRequestedInCurrentScope { return nil }
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true, values.isRegularFile == true
            else { continue }
            let size = DiskFootprint.bytes(values)
            usage.totalBytes += size
            let path = PlaceKey(url).value
            if path.hasPrefix(sessionPath + "/") {
                if url.pathExtension == TemporaryFileStore.stagedFileExtension {
                    usage.stagedBytes += size
                    usage.stagedFileCount += 1
                } else {
                    usage.nestedBytes += size
                    usage.nestedFileCount += 1
                }
            } else if staleFolders.contains(where: { path.hasPrefix($0 + "/") }) {
                usage.staleBytes += size
            } else if PlaceKey(url.deletingLastPathComponent()).value == rootPath,
                      TemporaryFileStore.isStaleEntry(url, isDirectory: false) {
                // 直下の旧形式の残骸(`<UUID>.<書庫拡張子>`)。
                usage.staleBytes += size
            }
        }
        return usage
    }
}
