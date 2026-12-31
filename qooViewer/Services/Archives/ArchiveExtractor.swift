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
/// ■ 本来の名前へ直に書く(2026-12-26)
/// 置く項目(いちばん上の名前)ごとに `FileItems.beginPlacing` で名前を取り(塞がっていれば `name 2`)、その中へ書く。中止・失敗なら、
/// 作ったものを全部片付ける(`PendingItem`) ―― qooLibrary で「止めたのに 20MB の中途半端なフォルダが残り、成功として扱われていた」。
///
/// ■ 書き込み
/// - ファイルもフォルダも、在れば失敗する作り方で作る(`PendingItem`)。記号リンクを 1 つも作らない(ArchiveExtractionPlan が捨てる)ので、
///   `..` を除いたパスが外へ出る道は無い。それでも既存の何かを辿って書かない形にしておく。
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
        // 途中までしか並ばない書庫は断る(2026-12-31 の監査)。以前は、途中から暗号化された zip でそこまでの項目だけを置いて成功と
        // 報告した ―― 利用者が展開できたと思って書庫を捨てると、残りの中身を失う。
        guard reader.listsAllEntries else { throw ArchiveOperationError.unreadable(archive: archive) }
        let plan = ArchiveExtractionPlan(entries: entries)
        if plan.hasEncryptedEntries { throw ArchiveOperationError.encrypted(archive: archive) }
        let archiveSize = Self.archiveSize(archive, access: access)
        try plan.checkLimits(limits, archiveSize: archiveSize, archive: archive)
        return Prepared(archive: archive, plan: plan)
    }

    /// `folder` へ展開し、置いた項目の受領書(名前順)を返す。失敗・中止(`CancellationError`)なら何も残さない。
    static func extract(
        _ prepared: Prepared, into folder: URL, placement: Placement, limits: ArchiveExtractionLimits, tracker: ProgressTracker,
        environment: FileOperationEnvironment, access: borrowing FileAccess
    ) throws -> [TransferReceipt] {
        let archive = prepared.archive
        let reader = try openReader(archive)
        let archiveSize = Self.archiveSize(archive, access: access)
        var written: UInt64 = 0
        /// 置く項目(書庫の中でのいちばん上の名前 → 書いている途中の項目)。
        var tops: [String: PendingItem] = [:]
        /// 作った・フォルダだと確かめた場所。ファイルごとに親を頭から mkdir し直さない(2026-10-05 の効率の監査 C6 ―― 展開先が共有なら
        /// 1 回ごとに往復)。鍵はパスの**バイト列**(`String` の比較は NFC と NFD を同じとみなすが、正規化を区別するボリューム ―― NFS・
        /// Linux の SMB ―― では別の名前。2026-10-05 のコードレビュー)。
        var made = Set<[UInt8]>()

        func place(_ name: String, isFolder: Bool, access: borrowing FileAccess, create: (PendingItem) throws -> Void) throws {
            let placing = Placing.numbered(for: name, isDirectory: isFolder)
            tops[name] = try FileItems.beginPlacing(folder.appendingPathComponent(name), placing, access: access, write: create)
        }
        /// フォルダ(途中も)。**既にあるのがフォルダでなければ失敗**(ファイルを辿らない)。
        func makeFolder(_ path: String, access: borrowing FileAccess) throws {
            let (name, relative) = split(path)
            if tops[name] == nil { try place(name, isFolder: true, access: access) { try $0.createFolder(using: access) } }
            guard let top = tops[name] else { return }
            var current = ""
            for component in relative.split(separator: "/") {
                current += current.isEmpty ? String(component) : "/" + component
                guard made.insert(Array((name + "/" + current).utf8)).inserted else { continue }
                try writing(to: top.url.appendingPathComponent(current)) { try top.createFolder(current, using: access) }
            }
        }
        func makeFile(_ path: String, access: borrowing FileAccess) throws -> WritableFile? {
            let (name, relative) = split(path)
            var file: WritableFile?
            if relative.isEmpty {
                try place(name, isFolder: false, access: access) { file = try $0.createFile(using: access) }
            } else {
                try makeFolder((path as NSString).deletingLastPathComponent, access: access)
                guard let top = tops[name] else { return nil }
                try writing(to: top.url.appendingPathComponent(relative)) { file = try top.createFile(relative, using: access) }
            }
            return file
        }

        // フォルダは先に全部作る(空のフォルダも残す)。
        if placement == .ownFolder { try makeFolder(folderName(for: archive), access: access) }
        for item in prepared.plan.items where item.isDirectory {
            try makeFolder(destinationPath(item.relativePath, of: archive, placement: placement), access: access)
        }
        var pending = Dictionary(
            prepared.plan.items.filter { !$0.isDirectory }.map { ($0.sourcePath, $0) }, uniquingKeysWith: { first, _ in first }
        )
        /// 書いている途中の 1 ファイル。
        var current: (file: WritableFile, path: String, modified: Date?)?
        func finishCurrent() throws {
            guard let (file, path, modified) = current else { return }
            current = nil
            try writing(to: file.url) { try file.closeSynchronized() }
            let (name, relative) = split(path)
            tops[name]?.complete(relative, modified: modified)
            tracker.finishEntry()
        }
        do {
            // **書庫の順に 1 回だけ読む**(readEntriesInArchiveOrder の型コメント。ソリッドの rar を 1 項目ずつ読むと 2 乗になった)。
            try reader.readEntriesInArchiveOrder { path in
                try finishCurrent()
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                // 計画に無いもの(__MACOSX・捨てたエントリ)と、同じパスの 2 つ目は読み飛ばす。
                guard let item = pending.removeValue(forKey: path) else { return nil }
                let target = destinationPath(item.relativePath, of: archive, placement: placement)
                tracker.startEntry(named: (target as NSString).lastPathComponent)
                guard let file = try makeFile(target, access: access) else { return nil }
                current = (file, target, item.modified)
                return { chunk in
                    if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                    written = written.addingClamped(UInt64(chunk.count))
                    guard written <= limits.maxTotalBytes else {
                        throw ArchiveOperationError.tooLarge(archive: archive, limit: limits.maxTotalBytes)
                    }
                    guard !limits.exceedsCompressionRatio(expandedBytes: written, archiveSize: archiveSize) else {
                        throw ArchiveOperationError.suspiciousCompressionRatio(archive: archive)
                    }
                    try writing(to: file.url) { try file.write(chunk) }
                    tracker.addBytes(Int64(chunk.count))
                }
            }
            try finishCurrent()
        } catch {
            throw classify(error, archive: archive)
        }
        // フォルダの日時は中身を書き終えてから(書くたびに更新日時が変わる)。深いほうから。
        for item in prepared.plan.items.reversed() where item.isDirectory && item.modified != nil {
            let (name, relative) = split(destinationPath(item.relativePath, of: archive, placement: placement))
            tops[name]?.complete(relative, modified: item.modified)
        }
        return try tops.values.sortedByName(\.target.lastPathComponent)
            .map { top in
                top.complete()
                return try FileItems.finishPlacing(top, .new, from: archive, written: .wholeItem, environment: environment, access: access)
            }
    }

    /// 展開先の中での、エントリの場所。
    static func destinationPath(_ relativePath: String, of archive: URL, placement: Placement) -> String {
        placement == .ownFolder ? folderName(for: archive) + "/" + relativePath : relativePath
    }

    // MARK: - 下請け

    private static func openReader(_ archive: URL) throws -> ArchiveReading {
        do {
            return try makeArchiveReader(for: archive)
        } catch {
            throw classify(error, archive: archive)
        }
    }

    /// いちばん上の名前と、その中の場所。
    private static func split(_ path: String) -> (name: String, relative: String) {
        let parts = path.split(separator: "/", maxSplits: 1)
        return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : "")
    }

    /// 書き込みの失敗を、reader の中を通っても見分けられる形(`FileOperationError`)で投げる(`classify` は書庫の失敗だけを言い換える)。
    private static func writing(to item: URL, _ body: () throws -> Void) throws {
        do { try body() } catch { throw FileItems.failure(error, item: item) }
    }

    /// 「〈名前〉に展開」のフォルダ名。拡張子を 1 つ外す(`book.cbz` → `book`)。外すと空・ドットだけになるなら元の名前のまま。
    static func folderName(for archive: URL) -> String {
        let name = archive.lastPathComponent
        let base = (name as NSString).deletingPathExtension
        return base.isEmpty || base == name ? name : base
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
            return locale.text("“%@” is protected with a password. qooViewer can’t extract encrypted archives.", archive.lastPathComponent)
        case let .multiVolume(archive):
            return locale.text("“%@” is split into several files. qooViewer can’t extract split archives.", archive.lastPathComponent)
        case let .unreadable(archive):
            return locale.text(
                "“%@” couldn’t be read. It may be damaged, encrypted, or compressed with a method qooViewer doesn’t support.",
                archive.lastPathComponent
            )
        case let .tooManyEntries(archive, count, limit):
            // 数は桁区切りで(「100001個」では読みにくかった ―― 2026-10-24 の実機確認)。
            return locale.text(
                "“%1$@” contains %2$@ files, more than qooViewer extracts at once (%3$@).",
                archive.lastPathComponent,
                count.formatted(.number.locale(locale)),
                limit.formatted(.number.locale(locale))
            )
        case let .tooLarge(archive, limit):
            return locale.text(
                "“%1$@” would expand to more than %2$@, so it wasn’t extracted.",
                archive.lastPathComponent,
                Int64(clamping: limit).byteCountText(locale: locale)
            )
        case let .suspiciousCompressionRatio(archive):
            return locale.text(
                "“%@” expands to far more than its size, which is typical of a damaged or malicious archive, so it wasn’t extracted.",
                archive.lastPathComponent
            )
        }
    }
}
