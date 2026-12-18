import Foundation
import SevenZip
import Unrar

/// 書庫の展開(改善要望7 段階 6、2026-09-14)。zip / cbz / epub / rar / cbr / 7z / cb7。
/// **ブロッキングする**ので FileSystem の上で呼ぶ(段取りは FileItems の `extract`)。
///
/// ■ 読むのは既存の ArchiveReading
/// 形式ごとの違い(zip の文字コードの補正 = EntryNameDecoder、7z のストリーミング、rar のコールバック)は reader の中にある。
/// 展開のために別の読み方を持たない ―― 本として開いたときと展開したときで名前が食い違わない。
///
/// ■ 作業フォルダに全部書いてから置く
/// `FileItems` が展開先と同じフォルダに作った作業フォルダ(`.qooViewer-extract-<UUID>/`、`WorkFolder`)へ書き、書き終えてから
/// `FileItems` が最終の場所へ `renamex_np(RENAME_EXCL)` で置く(衝突は `name 2`)。中止・失敗なら作業フォルダごと消す ―― qooLibrary で
/// 「止めたのに 20MB の中途半端なフォルダが残り、成功として扱われていた」。同じフォルダに置くのは、最後の移動を rename で一瞬にするため
/// (別の場所から運ぶと、別のボリュームなら全部をもう一度コピーする)。段 5 までは置くのもここで行っていた。
///
/// ■ 書き込み
/// - ファイルは `open(O_CREAT | O_EXCL | O_NOFOLLOW)` で作る(`WorkFolder.create`)。作業フォルダは作ったばかりで記号リンクを 1 つも作らない
///   (ArchiveExtractionPlan が捨てる)ので、`..` を除いたパスが外へ出る道は無い。それでも既存の何かを辿って書かない形にしておく。
/// - **`FileHandle.write(contentsOf:)`(投げる版)**。投げない `write(_:)` はディスクフルで ObjC の例外になり、アプリが SIGABRT で落ちた(qooLibrary 実測)。
/// - 書いた量を自分で数え、限度(合計・圧縮比)を超えたらその場で止める。索引の宣言サイズは信じない。
nonisolated enum ArchiveExtractor {
    /// どこへ置くか。
    enum Placement: Sendable, Equatable {
        /// 展開先の直下に中身を並べる(「ここに展開」「展開先を選んで展開…」)。
        case contents
        /// 書庫の名前のフォルダを作ってその中へ(「〈名前〉に展開」)。同じ名前があれば `name 2`。
        case ownFolder
    }

    /// 展開する前に確かめ終えた 1 冊。
    struct Prepared: Sendable {
        let archive: URL
        let plan: ArchiveExtractionPlan
    }

    /// 開いて一覧を作り、限度を確かめる。1 バイトも書かない。
    static func prepare(_ archive: URL, limits: ArchiveExtractionLimits, access: borrowing FileAccess) throws -> Prepared {
        let reader = try openReader(archive)
        let entries: [ArchiveEntryDescriptor]
        do {
            entries = try reader.entriesInArchiveOrder()
        } catch {
            throw classify(error, archive: archive)
        }
        let plan = ArchiveExtractionPlan(entries: entries)
        if plan.hasEncryptedEntries { throw ArchiveOperationError.encrypted(archive: archive) }
        let archiveSize = Self.archiveSize(archive, access: access)
        try plan.checkLimits(limits, archiveSize: archiveSize, archive: archive)
        return Prepared(archive: archive, plan: plan)
    }

    /// 作業フォルダ(`FileItems` が出力先の隣に作って渡す ―― `FileAccess.makeWorkFolder(in:_:)`)へ展開する。置くのは `FileItems`。
    /// 中止されたら false(作業フォルダを片付けるのも `FileItems`)。
    static func extract(
        _ prepared: Prepared, into work: WorkFolder, limits: ArchiveExtractionLimits, tracker: ProgressTracker,
        access: borrowing FileAccess
    ) throws -> Bool {
        let archive = prepared.archive
        let reader = try openReader(archive)
        let archiveSize = Self.archiveSize(archive, access: access)
        var written: UInt64 = 0
        // 作った・フォルダだと確かめた場所(`makeDirectories`)。ファイルごとに親を頭から mkdir し直さない。
        var madeDirectories = Set<[UInt8]>()
        do {
            // フォルダは先に全部作る(空のフォルダも残す)。
            for item in prepared.plan.items where item.isDirectory {
                try makeDirectories(item.relativePath, in: work, made: &madeDirectories, access: access)
            }
            var pending = Dictionary(
                prepared.plan.items.filter { !$0.isDirectory }.map { ($0.sourcePath, $0) }, uniquingKeysWith: { first, _ in first }
            )
            var current: OpenEntry?
            do {
                // **書庫の順に 1 回だけ読む**(readEntriesInArchiveOrder の型コメント。ソリッドの rar を 1 項目ずつ読むと 2 乗になった)。
                try reader.readEntriesInArchiveOrder { path in
                    try current?.finish(tracker: tracker)
                    current = nil
                    if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                    // 計画に無いもの(__MACOSX・捨てたエントリ)と、同じパスの 2 つ目は読み飛ばす。
                    guard let item = pending.removeValue(forKey: path) else { return nil }
                    let target = try work.location(item.relativePath)
                    tracker.startEntry(named: target.lastPathComponent)
                    try makeDirectories((item.relativePath as NSString).deletingLastPathComponent, in: work, made: &madeDirectories, access: access)
                    let entry = try OpenEntry(item: item, in: work, access: access)
                    current = entry
                    return { chunk in
                        if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                        let (sum, overflow) = written.addingReportingOverflow(UInt64(chunk.count))
                        written = overflow ? .max : sum
                        guard written <= limits.maxTotalBytes else {
                            throw ArchiveOperationError.tooLarge(archive: archive, limit: limits.maxTotalBytes)
                        }
                        guard !limits.exceedsCompressionRatio(expandedBytes: written, archiveSize: archiveSize) else {
                            throw ArchiveOperationError.suspiciousCompressionRatio(archive: archive)
                        }
                        try entry.write(chunk)
                        tracker.addBytes(Int64(chunk.count))
                    }
                }
                try current?.finish(tracker: tracker)
                current = nil
            } catch {
                current?.abandon()
                throw classifyWhileReading(error, archive: archive)
            }
            // フォルダと最後のファイルの日時は中身を書き終えてから(書くたびに更新日時が変わる)。
            for item in prepared.plan.items {
                // 窓口の setInfo で(表 3。失敗は捨てる ―― 日時は「できれば」)。
                if let date = item.modified, let target = try? work.location(item.relativePath) {
                    try? access.setInfo(target, ItemInfoChange(modified: date))
                }
            }
            return true
        } catch is CancellationError {
            return false
        }
    }

    // MARK: - 下請け

    private static func openReader(_ archive: URL) throws -> ArchiveReading {
        do {
            return try makeArchiveReader(for: archive)
        } catch {
            throw classify(error, archive: archive)
        }
    }

    /// 書いている途中の 1 ファイル。
    ///
    /// ファイルは作業フォルダの `create`(`O_CREAT | O_EXCL | O_NOFOLLOW`)で作る(型コメント)。
    private final class OpenEntry {
        let item: ArchiveExtractionPlan.Item
        private let file: WritableFile

        init(item: ArchiveExtractionPlan.Item, in work: WorkFolder, access: borrowing FileAccess) throws {
            do {
                file = try work.create(item.relativePath, using: access)
            } catch {
                throw ArchiveExtractor.posixFailure(error, item: (try? work.location(item.relativePath)) ?? work.url)
            }
            self.item = item
        }

        func write(_ chunk: Data) throws {
            do {
                try file.write(chunk)
            } catch {
                throw WriteFailure(underlying: error, item: file.url)
            }
        }

        func finish(tracker: ProgressTracker) throws {
            do {
                try file.close()
            } catch {
                throw WriteFailure(underlying: error, item: file.url)
            }
            tracker.finishEntry()
        }

        func abandon() {
            try? file.close()
        }
    }

    /// 読んでいる間の失敗を、利用者に伝える形へ。書き込みの失敗は errno へ、それ以外(CRC・壊れたデータ・パスワード)は classify。
    private static func classifyWhileReading(_ error: any Error, archive: URL) -> Error {
        if let failure = error as? WriteFailure { return posixFailure(failure.underlying, item: failure.item) }
        return classify(error, archive: archive)
    }

    /// 書き込みの失敗を、reader の中を通っても見分けられるように包む。
    private struct WriteFailure: Error {
        let underlying: any Error
        let item: URL
    }

    /// 作業フォルダの中の `relativeFolder` を作る(途中も)。**既にあるのがフォルダでなければ失敗**(ファイルを辿らない ――
    /// `WorkFolder.createFolder`)。
    ///
    /// `made` は、この展開で作った・フォルダだと確かめた場所。そこは mkdir も lstat もし直さない(2026-10-05 の効率の監査 C6。以前は
    /// ファイル 1 つごとに、一時フォルダから下の階層の数だけ mkdir(EEXIST)と lstat をしていた ―― 展開先が共有なら 1 回ごとに往復)。
    /// 作業フォルダ(0700)に書くのはこの展開だけで、ファイルは `O_EXCL` で作るので、確かめたフォルダが後からファイルに変わることは無い。
    /// ファイルがある場所は `made` に入らないので、今までどおり mkdir(EEXIST)と lstat で断る。
    /// 鍵はパスの**バイト列**(`String` の比較は NFC と NFD を同じとみなすが、正規化を区別するボリューム ―― NFS・Linux の SMB ――
    /// では別の名前。書庫の中で綴りの違うフォルダの 2 つめの mkdir を飛ばし、その下のファイルが作れなかった ―― 2026-10-05 の
    /// コードレビュー)。
    private static func makeDirectories(
        _ relativeFolder: String, in work: WorkFolder, made: inout Set<[UInt8]>, access: borrowing FileAccess
    ) throws {
        var current = ""
        for component in relativeFolder.split(separator: "/") {
            current += current.isEmpty ? String(component) : "/" + component
            let key = Array(current.utf8)
            if made.contains(key) { continue }
            do {
                try work.createFolder(current, using: access)
            } catch {
                // フォルダが作れなかった所(フォルダではない)。
                throw posixFailure(error, item: FileSystem.fileURL(path: (try? work.location(current))?.path ?? work.url.path, isFolder: false))
            }
            made.insert(key)
        }
    }

    /// 「〈名前〉に展開」のフォルダ名。拡張子を 1 つ外す(`book.cbz` → `book`)。外すと空・ドットだけになるなら元の名前のまま。
    static func folderName(for archive: URL) -> String {
        let name = archive.lastPathComponent
        let base = (name as NSString).deletingPathExtension
        return base.isEmpty || base == name ? name : base
    }

    fileprivate static func posixFailure(_ error: any Error, item: URL) -> Error {
        let nsError = error as NSError
        let underlying = nsError.domain == NSPOSIXErrorDomain ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        if let underlying, underlying.domain == NSPOSIXErrorDomain {
            return FileOperationError.posixFailure(item: item, errnoCode: Int32(underlying.code))
        }
        return error
    }

    /// 書庫の大きさ(展開の限度の比に使う。読めなければ 0 ―― 以前の `resourceValues(.fileSizeKey)` と同じ)。
    private static func archiveSize(_ archive: URL, access: borrowing FileAccess) -> Int64 {
        ((try? access.info(archive, followingLinks: false, [.fileSize]).get())?.fileSize).map(Int64.init) ?? 0
    }

    /// reader の失敗を、利用者に伝える形へ。
    static func classify(_ error: any Error, archive: URL) -> Error {
        switch error {
        case is ArchiveOperationError, is FileOperationError, is CancellationError:
            return error
        case ArchiveReaderError.multiVolume:
            return ArchiveOperationError.multiVolume(archive: archive)
        case UnrarError.missingPassword:
            return ArchiveOperationError.encrypted(archive: archive)
        default:
            return ArchiveOperationError.unreadable(archive: archive)
        }
    }
}

/// 圧縮・展開の失敗(FileOperationError に無いもの)。
nonisolated enum ArchiveOperationError: Error, Sendable, Equatable {
    case encrypted(archive: URL)
    case multiVolume(archive: URL)
    /// 開けない・壊れている・対応していない方式。
    case unreadable(archive: URL)
    case tooManyEntries(archive: URL, count: Int, limit: Int)
    case tooLarge(archive: URL, limit: UInt64)
    case suspiciousCompressionRatio(archive: URL)
}

extension ArchiveOperationError: LocalizedError {
    nonisolated var errorDescription: String? {
        let locale = AppLanguage.currentLocale
        switch self {
        case let .encrypted(archive):
            return String(format: String(localized: "“%@” is protected with a password. qooViewer can’t extract encrypted archives.", language: locale),
                          archive.lastPathComponent)
        case let .multiVolume(archive):
            return String(format: String(localized: "“%@” is split into several files. qooViewer can’t extract split archives.", language: locale),
                          archive.lastPathComponent)
        case let .unreadable(archive):
            return String(format: String(localized: "“%@” couldn’t be read. It may be damaged, encrypted, or compressed with a method qooViewer doesn’t support.", language: locale),
                          archive.lastPathComponent)
        case let .tooManyEntries(archive, count, limit):
            // 数は桁区切りで(「100001個」では読みにくかった ―― 2026-10-24 の実機確認)。
            return String(format: String(localized: "“%1$@” contains %2$@ files, more than qooViewer extracts at once (%3$@).", language: locale),
                          archive.lastPathComponent, count.formatted(.number.locale(locale)), limit.formatted(.number.locale(locale)))
        case let .tooLarge(archive, limit):
            let formatter = ByteCountFormatter()
            return String(format: String(localized: "“%1$@” would expand to more than %2$@, so it wasn’t extracted.", language: locale),
                          archive.lastPathComponent, formatter.string(fromByteCount: Int64(clamping: limit)))
        case let .suspiciousCompressionRatio(archive):
            return String(format: String(localized: "“%@” expands to far more than its size, which is typical of a damaged or malicious archive, so it wasn’t extracted.", language: locale),
                          archive.lastPathComponent)
        }
    }
}
