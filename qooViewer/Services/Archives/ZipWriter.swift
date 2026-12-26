import Foundation
import ZIPFoundation

/// アプリが zip を書く唯一の書き手(書庫の共通部品。2026-12-18、計画 .claude/plans/zip-writer-plan-2026-12-18.md)。本の書き出し(CBZ・EPUB)と
/// コレクション表紙の書き出しが使う。それまでは書き出し用の `ExportArchiveWriter` と表紙の `ShelfCoverArchive` の中に同じ書き方が 2 つあった。
/// ファイルブラウザの「圧縮」(`ZipCompressor`)はディスクのファイルを流し込む別の書き方で、これを使わない(計画の表 7)。
///
/// **口はどれも取っ手を受け取る**(`FileSystem` の上でしか呼べない。出力先は利用者が選んだフォルダで、応答しない共有の上なら書き込み
/// 1 回ごとにスレッドが塞がる ―― FileSystem の型コメント)。書き出しはページの取り出しで await を挟むので、1 エントリずつ自分の
/// `FileSystem.run` で呼ぶ(以前の `ExportArchiveWriter` が中で呼んでいたのと同じ回数)。表紙は 1 回の run の中で作って書いて閉じる。
///
/// `@unchecked Sendable`: `Archive` はスレッド安全でないが、書き出しは 1 エントリずつ待ってから次を書く(同時に 2 つの書き込みが
/// 走らない)ので、借りるスレッドが変わっても同時には触らない。
nonisolated final class ZipWriter: @unchecked Sendable {
    /// 書いている zip。`close(access:)` で手放す(最後の書き込みの吐き出しと `fclose` は `Archive` の deinit が行う)。
    private var archive: Archive?

    private init(archive: Archive) {
        self.archive = archive
    }

    /// 書いたエントリの数(置く前の確かめに使う ―― `Written.zip`)。
    private(set) var entryCount = 0

    /// `item` の場所に新しい zip を作る(在れば失敗)。
    static func create(at item: PendingItem, access: borrowing FileAccess) throws -> ZipWriter {
        ZipWriter(archive: try newArchive(at: item, access: access))
    }

    /// `item` の場所に作った空の `Archive`(「圧縮」と書き出しに共通)。ZIPFoundation の `.create` は、在るファイルを断って作る。
    static func newArchive(at item: PendingItem, access: borrowing FileAccess) throws -> Archive {
        let archive = try Archive(url: FileSystem.frameworkURL(writingTo: .pending(item)).url, accessMode: .create)
        item.didCreate(item.url.path)
        return archive
    }

    /// 無圧縮(格納)で入れる拡張子: 既に圧縮されている形式で、deflate しても数 % も縮まらず CPU 時間だけが積み上がる。
    /// CBZ の書き出しとファイルブラウザの「圧縮」が同じ一覧を使う(2026-12-18 に 2 つの一覧をまとめた。CBZ には heif・jxl が無く、
    /// 圧縮には jp2 が無かった)。
    static let storedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "jxl", "jp2",
        "zip", "cbz", "rar", "cbr", "7z", "cb7", "gz", "bz2", "xz", "zst", "lz4",
        "pdf", "epub",
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "mp3", "m4a", "aac", "flac", "ogg", "opus",
    ]

    /// エントリの名前の拡張子で決める: deflate するか(`storedExtensions` なら格納)。`addEntry(compressed:)` へ渡す形
    /// (書庫の外は ZIPFoundation の型を見ない ―― check-api-bans Q42)。
    static func compresses(_ entryPath: String) -> Bool {
        !storedExtensions.contains((entryPath as NSString).pathExtension.lowercased())
    }

    /// `compresses(_:)` を ZIPFoundation の圧縮の方式で(ファイルブラウザの「圧縮」が使う)。
    static func compressionMethod(for entryPath: String) -> CompressionMethod {
        compresses(entryPath) ? .deflate : .none
    }

    /// 1 エントリを書く。`compressed` が偽なら格納(無圧縮)。
    func addEntry(path: String, data: Data, compressed: Bool, access: borrowing FileAccess) throws {
        guard let archive else { throw CocoaError(.fileWriteUnknown) }
        try Self.namingWriteFailure { try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            // ZIPFoundation は日時を UTC として書くので、書き出す時刻が現地時刻で入るようにずらして渡す(ZipDOSTime)。
            // 省くと既定の「いま」が UTC のまま入り、日本では展開したファイルが 9 時間前の日時になる。
            modificationDate: ZipDOSTime.zipFoundationDate(forLocal: Date()),
            compressionMethod: compressed ? .deflate : .none,
            // 格納のエントリは 1MB ずつ渡す(既定の 16KB だと、写しと書き込みの呼び出しが 16KB ごとに 1 回。2026-10-05 の効率の監査 C5)。
            // 格納ではチャンクの切り方が中身・CRC・見出しに出ないので、書き出すバイト列は同じ(ZipWriterTests で確かめている。
            // 2026-12-18 までは EPUB だけ既定の 16KB だった)。deflate は既定のまま(圧縮の出力が入力の切り方に依らないことを確かめていない)。
            bufferSize: compressed ? defaultWriteChunkSize : 1 << 20
        ) { position, size in
            data.subdata(in: Int(position)..<(Int(position) + size))
        } }
        entryCount += 1
    }

    /// ZIPFoundation は、書けなかった理由(空きの不足など)を伝えない。`fwrite` が残した errno から補う。
    static func namingWriteFailure(_ write: () throws -> Void) throws {
        do { try write() } catch Data.DataError.unwritableFile { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// 書き終えた zip を閉じる。`Archive` の deinit が最後のバッファを吐き出して `fclose` するので、手放すのも取っ手の上で
    /// (呼ばずに捨てると、その時に走っているスレッドで閉じる ―― 失敗で抜けたときはそうなる)。閉じた後の `addEntry` は失敗する。
    func close(access: borrowing FileAccess) {
        archive = nil
    }
}
