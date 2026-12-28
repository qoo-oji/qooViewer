import Foundation
import CoreFoundation
import ZIPFoundation

@testable import qooViewer

/// zip / cbz を ZIPFoundation で読む ArchiveReading 実装。
///
/// **テストだけが使う**(2026-12-28 にアプリから移した。2026-10-25 から `makeArchiveReader` は zip をすべて `CentralDirectoryZipReader` で開く。
/// ZIPFoundation 0.9.20 は EOCD の無いファイルで全体を 1 バイトずつ遡り、細工された ZIP64 の値で trap する)。
/// `CentralDirectoryZipReader` が ZIPFoundation と同じ答えを返すことを確かめる基準として、テストから使う。
///
/// 昔の日本語Windows/Macで作られたzipは、ファイル名がUTF-8ではなくShift-JIS等の
/// レガシーな文字コードで格納されていることがある(ZIPの仕様上、UTF-8フラグが
/// 立っていないと ZIPFoundation は codepage437 として読んでしまい、文字化けする)。
/// ここでは、文字化けしていそうなパスを codepage437 として元のバイト列に戻し、
/// 文字コードを推定し直して正しいファイル名に補正している(EntryNameDecoder参照)。
/// nonisolated: PageLoader(actor、メインスレッド外)から呼ばれるため、Xcode 26既定の
/// MainActor自動分離の対象外にしている(詳細はArchiveReading.swift冒頭のコメント参照)。
nonisolated final class ZipArchiveReader: ArchiveReading {
    private let archive: Archive
    /// 補正後のパス -> 実際のZIPFoundationのEntry
    private var entryByCorrectedPath: [String: Entry] = [:]
    /// 全項目(フォルダ・リンクを含む)を書庫の中の順番で(展開用。entriesInArchiveOrder)。**初めて頼まれたときに作る**
    /// (2026-09-14 の監査。以前は開くたびに全項目ぶん作っていて、ページを読むだけの reader ―― PageLoader・一覧の絵 ―― では
    /// 使わない日時の変換を全項目で払っていた)。
    private var descriptors: [ArchiveEntryDescriptor]?
    private var allEntries: [Entry] = []
    private var nameDecoder: EntryNameDecoder?
    /// URL で開いたときの書庫の場所と許可(枠組みが読み終えるまで ―― 読み手の寿命の間 ―― 握る。表 1 の 8)。
    private var location: FrameworkFileURL?

    init(url: URL) throws {
        let location = FileSystem.frameworkURL(for: url)
        self.archive = try Archive(url: location.url, accessMode: .read)
        self.location = location
        indexEntries()
    }

    /// 入れ子になった書庫を、ディスクへ書き出さずメモリ上のDataから直接開く。ZIPFoundation自体が
    /// Data版のAPIを持っているため、一時ファイルが不要
    /// (NestedArchiveResolver、およびArchiveKind.opensFromMemory参照)。
    ///
    /// **渡すDataは必ず独立した実体にすること。** ZIPFoundationのMemoryFileはこのDataを
    /// 保持し続ける(funopenでFILE*を被せ、読み出しのたびにcopyBytesする実装)。ここへ
    /// 親書庫のバッファのsubrange(スライス)をそのまま渡すと、Swiftのスライスは元の
    /// バッファ全体を参照し続けるため、この小さな書庫を1つ開いているだけで**親の全バイトが
    /// 道連れで常駐する**。取り出した結果をそのまま渡すぶんには問題ない
    /// (ArchiveReading.data(at:)はどの実装も新しいDataを組み立てて返す)。
    ///
    /// **開けない Data は ZIPFoundation へ渡す前に自分で断る**(2026-10-25 のリークの点検、MemoryArchiveReleaseTests)。
    /// ZIPFoundation 0.9.20 の `Archive(data:)` は、終端レコード(EOCD)が見つからないと `funopen` した FILE* を閉じずに投げる
    /// (URL 版は `fclose` している)。`passRetained` した `MemoryFile` を手放すのは FILE* の close のコールバックだけなので、
    /// 名前だけ .cbz の RAR や壊れた入れ子の zip を開くたびに、その書庫のバイト列(入れ子の書庫の予算、既定で最大 256MB)が
    /// 二度と解放されなかった。判定は ZIPFoundation の `scanForEndOfCentralDirectoryRecord` と同じ答えを返す
    /// (`hasReadableEndOfCentralDirectory`)。
    init(data: Data) throws {
        guard Self.hasReadableEndOfCentralDirectory(data) else {
            throw Archive.ArchiveError.missingEndOfCentralDirectoryRecord
        }
        self.archive = try Archive(data: data, accessMode: .read)
        indexEntries()
    }

    /// ZIPFoundation の `Archive.scanForEndOfCentralDirectoryRecord` が成功するか(init(data:) のコメント)。
    ///
    /// 同じ探し方: 末尾 22 バイト目から 1 バイトずつ前へ、最初に見つかった署名(先頭まで探す)。見つかった終端レコードの
    /// コメントを読み切れなければ、前を探し直さずに失敗(ZIPFoundation もそこで nil を返す)。ZIP64 の部分はあっても無くても
    /// 成功するので見ない。ZIPFoundation はこれを fseek + fread で 1 バイトずつ行うので、ここで先に断るほうが速くもある。
    static func hasReadableEndOfCentralDirectory(_ data: Data) -> Bool {
        let recordSize = 22
        guard data.count >= recordSize else { return false }
        return data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Bool in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var position = bytes.count - recordSize
            while position >= 0 {
                if bytes[position] == 0x50, bytes[position + 1] == 0x4B, bytes[position + 2] == 0x05, bytes[position + 3] == 0x06 {
                    let commentLength = Int(bytes[position + 20]) | Int(bytes[position + 21]) << 8
                    return position + recordSize + commentLength <= bytes.count
                }
                position -= 1
            }
            return false
        }
    }

    private func indexEntries() {
        // 判定はエントリ単位ではなく書庫単位で行うため、先に全エントリを集めてから
        // まとめてデコーダを作る(EntryNameDecoderのコメント参照)。
        let all = Array(archive)
        let entries = all.filter { $0.type == .file }
        // 判定の標本はファイルだけ(以前から。フォルダの名前を足すと判定が変わりうる)。フォルダ・リンクの名前も同じデコーダで直す。
        let decoder = EntryNameDecoder(mangledPaths: entries.map(\.path))
        // 補正後に同じパスになるエントリが複数あれば、**先のものを採る**(rar / 7z と同じ。2026-09-14 の監査)。以前は後のもので
        // 上書きしていて、書庫の順に読み通す展開(`ArchiveExtractor` は同じパスの 2 つ目を読み飛ばす)で、1 つ目の名前に
        // 2 つ目の中身が書かれていた。
        for entry in entries {
            let path = decoder.correctedPath(for: entry.path)
            if entryByCorrectedPath[path] == nil { entryByCorrectedPath[path] = entry }
        }
        allEntries = all
        nameDecoder = decoder
    }

    func entriesInArchiveOrder() throws -> [ArchiveEntryDescriptor] {
        if let descriptors { return descriptors }
        let decoder = nameDecoder ?? EntryNameDecoder(mangledPaths: [])
        let made = allEntries.map { entry in
            let kind: ArchiveEntryDescriptor.Kind = switch entry.type {
            case .file: .file
            case .directory: .directory
            case .symlink: .symbolicLink
            }
            return ArchiveEntryDescriptor(
                path: decoder.correctedPath(for: entry.path), kind: kind, uncompressedSize: entry.uncompressedSize,
                modified: ZipDOSTime.localDate(fromZIPFoundation: entry.fileAttributes[.modificationDate] as? Date)
            )
        }
        descriptors = made
        return made
    }

    /// CRC は**照合されない**(2026-09-24 に確認)。ZIPFoundation の `Archive.extract(_:consumer:)` は CRC を計算して返すが、
    /// エントリの CRC と比べるのは `FileManager.unzipItem` だけ。以前ここに「ライブラリの既定どおり検証する」と書いていたのは誤り。
    /// 照合を足すと、今は表示・展開できている壊れかけの書庫のページが失敗に変わるので、挙動は変えていない。
    /// 照合しないので計算もさせない(`skipCRC32: true`。返すバイト列は同じ。2026-10-05 の効率の監査 C3。以前は捨てる CRC を
    /// ページ全体ぶん計算していた)。この型の取り出しはすべて同じ。
    func readEntry(at path: String, _ body: (Data) throws -> Void) throws {
        guard let entry = entryByCorrectedPath[path] else { throw ArchiveReaderError.entryNotFound }
        _ = try archive.extract(entry, bufferSize: 1 << 18, skipCRC32: true) { chunk in
            try body(chunk)
        }
    }

    func listFilePaths() throws -> [String] {
        Array(entryByCorrectedPath.keys)
    }

    /// zipのセントラルディレクトリはMS-DOS形式の更新日時しか持たず、作成日時という概念が無い
    /// ため、createdは常にnil(ArchiveReading.entryDates(at:)のコメント参照)。
    func entryDates(at path: String) -> (created: Date?, modified: Date?) {
        guard let entry = entryByCorrectedPath[path] else { return (nil, nil) }
        return (nil, ZipDOSTime.localDate(fromZIPFoundation: entry.fileAttributes[.modificationDate] as? Date))
    }

    /// セントラルディレクトリが持つ非圧縮サイズをそのまま返す(展開は伴わない)。
    func entryUncompressedSize(at path: String) -> Int64? {
        guard let entry = entryByCorrectedPath[path] else { return nil }
        // clampingで変換する理由はSevenZipArchiveReaderの同名メソッド参照。
        return Int64(clamping: entry.uncompressedSize)
    }
}
