import Foundation
import CoreGraphics
import ZIPFoundation

/// コレクション表紙をzipにまとめて書き出す/読み戻すための、ファイル側の役
/// (ユーザー要望 2026-09-11)。
///
/// ■ 何を出すのか
/// **利用者が画像を指定した表紙だけ**(`BookLayoutSettings.shelfCoverImageFileName`)。既定
/// (本の先頭ページ)や、本の中のページを選んだだけの表紙は、その本さえあればいつでも作り直せる
/// ので出す意味が無い。出す価値があるのは「利用者が外から持ってきた絵」で、しかもそれは
/// 元ファイルが失われていることがある(2026-09-11の実測では131冊すべてが失われていた)。
/// **このzipが、その絵の唯一の控えになりうる。**
///
/// ■ なぜ変換しないのか
/// 保管庫(CollectionCoverSourceStore)が既にJPEGなので、**バイトのまま複製するだけでよい**
/// (ユーザー判断 2026-09-11)。復号も再エンコードもしないので劣化せず、速く、本体が未接続の
/// ボリューム上にあっても書き出せる。zipのエントリも無圧縮で入れる(JPEGは既に圧縮済み)。
///
/// ■ ファイル名
/// 本の名前(フォルダはフォルダ名、ファイルは拡張子を落としたもの。
/// `MetadataRulesStore.baseName(forBookID:)`)に`.jpg`を付ける。同じ名前の本が複数あれば
/// ` (2)`と番号を足す。名前は本を指し示すための**照合の手がかり**でもあるので、
/// `manifest.json`にエントリ名とbookIDの対応も一緒に入れておく ―― 読み込み側は、名前を
/// 付け替えられていなければmanifestで正確に、付け替えられていれば名前で照合する。
nonisolated enum ShelfCoverArchive {
    /// zipに入れる1件。
    struct Entry: Sendable {
        /// zipの中でのファイル名(拡張子込み)。
        let fileName: String
        /// この表紙が紐付いている本(manifestに書く)。
        let bookID: String
        /// 保管庫の中の実体(文書の窓口の参照。段 10)。
        let source: DocumentRef
    }

    struct ExportResult: Sendable {
        /// 実際に書き出せた件数。
        let written: Int
        /// 実体が読めずに飛ばした本のbookID(ウインドウ下部に出す)。
        let skipped: [String]
    }

    /// manifestのファイル名。**この名前のエントリは表紙として扱わない**(読み込み側も同じ)。
    static let manifestFileName = "qooViewer-covers.json"

    /// manifestの中身。読み込み側が知らない版を読まされたときに気づけるよう`version`を持つ。
    struct Manifest: Codable, Sendable {
        struct Item: Codable, Sendable {
            let fileName: String
            let bookID: String
        }
        var version: Int = 1
        var generator: String = "qooViewer"
        var exportedAt: Date
        var items: [Item]
    }

    // MARK: - 書き出し

    /// zipを1つ作る。`destination`に既にファイルがあれば置き換える(保存パネルが上書きの確認を
    /// 済ませている)。
    ///
    /// 途中で失敗したときに、書きかけのzipを保存先に残さない ―― 窓口の一時の場所(`TemporaryKind.forPlacing`: 保存先と同じフォルダの
    /// 隠しファイル、だめなら同じボリュームの置き換え用フォルダ)へ作ってから `FileItems.place` で置く(計画 fs-commonization の表 2 の 14。
    /// 以前はここで置き換え用フォルダを取り、自分で差し替えていた)。置くのは **消してから移さない**(監査で指摘 2026-09-13: 以前は既存の
    /// ファイルを先に消していたので、その後の移動が失敗すると、置き換えるはずだった前のzip ―― 表紙の唯一の控えかもしれない ―― だけが
    /// 消えていた。`place` は差し替えに失敗したら元のファイルを残す)。失敗したら結果を返す前に書きかけを消し終える。
    /// - Parameter fileItems: 置く窓口(アプリは `.shared` ―― ファイルブラウザ・サイドパネルへ変更が届く。テストは自前のもの)。
    static func write(entries: [Entry], to destination: URL, placingWith fileItems: FileItems) async throws -> ExportResult {
        let (result, temporary) = try await FileSystem.run { access in
            let temporary = try access.temporaryFile(.forPlacing(at: destination), extension: "zip")
            do {
                return (try writeArchive(entries: entries, at: .temporary(temporary), access: access), temporary)
            } catch {
                temporary.discard(using: access)
                throw error
            }
        }
        try await fileItems.place(temporary, at: destination)
        return result
    }

    /// `target`(窓口が払い出したばかりの一時の項目)へzipを書く。取っ手の上で呼ぶ。書かせる枠組み(ZIPFoundation の `.create`)へは、
    /// 書き先の許可を握った URL で(表 3 の frameworkURL の書く側。本の書き出しの `ExportArchiveWriter.create` と同じ)。
    private static func writeArchive(entries: [Entry], at target: WriteTarget, access: borrowing FileAccess) throws -> ExportResult {
        let workURL = FileSystem.frameworkURL(writingTo: target)
        let archive = try Archive(url: workURL.url, accessMode: .create)
        var written: [Manifest.Item] = []
        var skipped: [String] = []
        for entry in entries {
            guard let data = entry.source.read(mapped: true, using: access) else {
                // 保管庫のファイルが消えている(ストアを作り直した等)。1件で全体を止めない。
                skipped.append(entry.bookID)
                continue
            }
            try addEntry(to: archive, path: entry.fileName, data: data, compressed: false)
            written.append(Manifest.Item(fileName: entry.fileName, bookID: entry.bookID))
        }

        let manifest = Manifest(exportedAt: Date(), items: written)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try addEntry(
            to: archive, path: manifestFileName, data: try encoder.encode(manifest), compressed: true
        )

        return ExportResult(written: written.count, skipped: skipped)
    }

    /// 本の名前から、zipの中で使うファイル名を決める。同じ名前が既にあれば` (2)`と足す。
    ///
    /// 名前はNFCへ揃える(CbzExporter/EpubExporterと同じ理由。`nfcNormalizedForExport`の
    /// コメント参照 ―― APFSはNFDのまま返すので、揃えないとWindowsで濁点が分離して見える)。
    /// 制御文字とパス区切りは落とす。**先頭のドットも落とす**(不可視ファイルにしない)。
    static func uniqueFileName(
        forBaseName baseName: String, extension ext: String, used: inout Set<String>
    ) -> String {
        let cleaned = sanitized(baseName)
        var candidate = "\(cleaned).\(ext)"
        var suffix = 2
        // 大文字小文字を区別しないファイルシステムでぶつからないよう、畳んで比べる。
        while used.contains(candidate.lowercased()) {
            candidate = "\(cleaned) (\(suffix)).\(ext)"
            suffix += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    private static func sanitized(_ baseName: String) -> String {
        var value = nfcNormalizedForExport(baseName)
        value = String(value.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && scalar != "/" && scalar != "\\"
        })
        value = value.trimmingCharacters(in: .whitespaces)
        while value.hasPrefix(".") { value.removeFirst() }
        // 長すぎる名前はファイルシステムが受け取れない(255バイト)。拡張子と連番のぶんを残す。
        while value.utf8.count > 200, !value.isEmpty { value.removeLast() }
        return value.isEmpty ? "book" : value
    }

    // MARK: - 読み込み

    /// zipから読み出した表紙1件。
    ///
    /// **画像のバイト列は持たない**(監査で指摘 2026-09-13)。以前は全エントリのDataをここに
    /// 入れ、それが一覧の行(ShelfCoverImportViewModel.Row)へそのまま渡っていた ―― 上限
    /// (maxTotalBytes = 1GB)ぶんまで、ウインドウが開いている間ずっとメモリに残り、取り込んだ
    /// 後も解放されなかった。判定に要るのは検査の結果だけなので、ここでは結果と在処だけを返し、
    /// 実際に取り込むときにreadEntries(zipAt:paths:)で読み直す。
    struct ImportedEntry: Sendable {
        /// zipの中でのパス(フォルダ込み)。**読み直すためだけに使う**(照合にもディスクのパスにも
        /// 使わない)。
        let path: String
        /// zipの中でのファイル名。**照合にしか使わない。** 保管庫へ書くときの名前は
        /// こちらが振るUUIDなので、この文字列がディスクのパスへ流れ込むことは無い
        /// (CollectionCoverSourceStoreの型コメント参照。これでZip Slipは構造的に起きない)。
        let entryName: String
        /// 拡張子を落とした照合用の名前。
        let baseName: String
        /// 読み出した時点のバイト数(取り込むときに、まとめて読み直す量を見積もるために使う)。
        let byteCount: Int
        /// そのまま持てるか、焼き直しが要るか、取り込めないか。
        let verdict: ImageIntegrityCheck.Verdict
        /// manifestに書かれていた本(名前を付け替えられていればnil)。
        let bookIDFromManifest: String?
    }

    struct ReadResult: Sendable {
        var entries: [ImportedEntry] = []
        /// 中身を見るまでもなく飛ばしたエントリ(大きすぎる・フォルダ・Finderの残骸)。
        var ignored: [String] = []
    }

    /// 読み込むzipの上限。細工されたzip(いわゆるzip爆弾)で、展開しただけでメモリと
    /// ディスクを食い尽くされないようにするためのもの。表紙は1冊1枚の小さな画像なので、
    /// 実用上これに引っかかる正当なzipは無い。
    static let maxEntryCount = 5000
    static let maxEntryBytes: Int64 = 32 * 1024 * 1024
    static let maxTotalBytes: Int64 = 1024 * 1024 * 1024

    /// zipを読み、中の画像を検査して返す。**必ずメインアクターの外から呼ぶこと。**
    ///
    /// 展開はすべてメモリ上で行う(一時ファイルを作らない)。取り込むかどうかの判断と
    /// 保管庫への書き込みは呼び出し側(画面)が行う ―― ここは「何が入っていたか」を返すだけ。
    static func read(zipAt url: URL, maxPixelSize: CGFloat) throws -> ReadResult {
        let reader = try makeArchiveReader(for: url)
        let paths = try reader.listFilePaths()
        var result = ReadResult()
        var total: Int64 = 0
        var manifestByEntryName: [String: String] = [:]

        // manifestを先に読む(あれば、名前ではなくこちらで正確に照合できる)。
        if let manifestPath = paths.first(where: { lastComponent($0) == manifestFileName }),
           let data = boundedData(reader, at: manifestPath, limit: maxEntryBytes) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let manifest = try? decoder.decode(Manifest.self, from: data), manifest.version == 1 {
                for item in manifest.items { manifestByEntryName[item.fileName] = item.bookID }
            }
        }

        for path in paths.prefix(maxEntryCount) {
            let name = lastComponent(path)
            // manifest自身・Finderの残骸・隠しファイルは表紙ではない。
            guard name != manifestFileName, !isAppleDoubleEntry(path), !isHiddenArchiveEntry(path)
            else { continue }
            guard let data = boundedData(reader, at: path, limit: maxEntryBytes), !data.isEmpty else {
                result.ignored.append(name)
                continue
            }
            total += Int64(data.count)
            guard total <= maxTotalBytes else { break }
            result.entries.append(
                ImportedEntry(
                    path: path,
                    entryName: name,
                    baseName: (name as NSString).deletingPathExtension,
                    byteCount: data.count,
                    verdict: ImageIntegrityCheck.inspect(data, maxPixelSize: maxPixelSize),
                    bookIDFromManifest: manifestByEntryName[name]
                )
            )
        }
        if paths.count > maxEntryCount {
            result.ignored.append(contentsOf: paths.dropFirst(maxEntryCount).map(lastComponent))
        }
        return result
    }

    /// `path` の中身を**伸長しながら数えて** `limit` バイトまで読む。超えた・読めなければ nil(2026-10-05 の監査の範囲外の指摘)。
    ///
    /// 索引の申告サイズ(`entryUncompressedSize`)は細工されたzipでは実際と食い違う。以前は申告だけを見てから `data(at:)` で丸ごと
    /// 読んでいて、manifest は申告すら見ていなかった ―― 小さく申告して大きく伸びるエントリ1つで、上限に関係なくメモリを食い尽くせた
    /// (NestedArchiveResolver の書き出しが「展開しながら数える」のと同じ理由。ArchiveReading.extract のコメント)。
    private static func boundedData(_ reader: ArchiveReading, at path: String, limit: Int64) -> Data? {
        if let size = reader.entryUncompressedSize(at: path), size > limit { return nil }
        struct TooLarge: Error {}
        var data = Data()
        do {
            try reader.readEntry(at: path) { chunk in
                guard Int64(data.count) + Int64(chunk.count) <= limit else { throw TooLarge() }
                data.append(chunk)
            }
        } catch {
            return nil
        }
        return data
    }

    /// 取り込むエントリだけを読み直す(read(zipAt:maxPixelSize:)が返したImportedEntry.pathで指す)。
    /// **必ずメインアクターの外から呼ぶこと。**
    ///
    /// 呼び出し側はこれを**少しずつ**(maxBatchBytes程度ごとに)呼び、読んだぶんを取り込んでから
    /// 次を読む ―― まとめて読むと、read側でバイト列を持たないようにした意味が無くなる。
    /// 読めなかった・大きさの上限を超えたエントリは結果に入らない(読み込んだ後にzipが
    /// 差し替えられていても、取り込み側がもう一度検査する)。
    static func readEntries(zipAt url: URL, paths: [String]) throws -> [String: Data] {
        let reader = try makeArchiveReader(for: url)
        var result: [String: Data] = [:]
        for path in paths {
            guard let data = boundedData(reader, at: path, limit: maxEntryBytes), !data.isEmpty else { continue }
            result[path] = data
        }
        return result
    }

    /// 取り込むときに一度に読み直す量の目安。
    static let maxBatchBytes = 64 * 1024 * 1024

    /// zipのエントリ名から最後の要素だけを取る。**フォルダに入ったzipも受け取れるようにする**
    /// ため ―― Finderの「圧縮」はフォルダごと固めると`表紙/第1巻.jpg`のような名前になる。
    /// パス部分はここで完全に捨てるので、以降どこにも渡らない。
    private static func lastComponent(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    // MARK: - ZIPFoundationへの書き込み

    private static func addEntry(
        to archive: Archive, path: String, data: Data, compressed: Bool
    ) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            // ZIPFoundation は日時を UTC として書くので、書き出す時刻が現地時刻で入るようにずらして渡す(ZipDOSTime)。
            // 省くと既定の「いま」が UTC のまま入り、日本では展開したファイルが 9 時間前の日時になる。
            modificationDate: ZipDOSTime.zipFoundationDate(forLocal: Date()),
            compressionMethod: compressed ? .deflate : .none,
            // 格納のエントリは 1MB ずつ渡す(既定の 16KB だと、写しと書き込みの呼び出しが 16KB ごとに 1 回。2026-10-05 の効率の監査 C5)。
            // 格納ではチャンクの切り方が中身・CRC・見出しに出ないので、書き出すバイト列は同じ。deflate は既定のまま(圧縮の出力が
            // 入力の切り方に依らないことを確かめていない)。
            bufferSize: compressed ? defaultWriteChunkSize : 1 << 20
        ) { position, size in
            data.subdata(in: Int(position)..<(Int(position) + size))
        }
    }
}
