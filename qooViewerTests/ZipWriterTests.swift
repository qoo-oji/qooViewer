import Foundation
import Testing
import ZIPFoundation

@testable import qooViewer

/// アプリが zip を書く唯一の書き手(Services/Archives/ZipWriter.swift、2026-12-18)。書き出し(CBZ・EPUB)と表紙の書き出しは
/// それぞれのテストが中身を確かめている。ここでは口そのものを確かめる。
struct ZipWriterTests {
    @Test("作って書いて閉じた zip は、渡した順・名前・中身・圧縮の指定で入り、日時は現地時刻へずらして入る。閉じた後は書けない")
    func writesEntriesAsAsked() throws {
        let temporary = try TemporaryDirectory("zip-writer")
        let url = temporary.file("out.zip")
        let stored = Data((0..<5000).map { UInt8($0 % 251) })
        let text = Data(String(repeating: "qooViewer ", count: 300).utf8)
        let before = Date()
        try FileSystem.onCurrentThread { access in
            let writer = try ZipWriter.create(at: .anyPlace(url), access: access)
            try writer.addEntry(path: "a/001.jpg", data: stored, compressed: false, access: access)
            try writer.addEntry(path: "note.txt", data: text, compressed: true, access: access)
            writer.close(access: access)
            #expect(throws: (any Error).self) {
                try writer.addEntry(path: "late.txt", data: text, compressed: true, access: access)
            }
        }
        let archive = try Archive(url: url, accessMode: .read)
        let entries = Array(archive)
        #expect(entries.map(\.path) == ["a/001.jpg", "note.txt"])
        #expect(entries.map(\.isCompressed) == [false, true])
        for (entry, expected) in zip(entries, [stored, text]) {
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            #expect(data == expected)
        }
        try ExportedZipTimestamps.expectWrittenInLocalTime(url, between: before, and: Date())
    }

    /// 格納のエントリは 1 MB ずつ渡す(ZipWriter.addEntry)。チャンクの切り方が中身・CRC・見出しに出ないことを、ZIPFoundation の既定の
    /// 大きさで書いた zip と比べて確かめる(2026-12-18 までは EPUB だけ既定の大きさだった)。比べる zip には、書き手が入れた日時を
    /// そのまま入れる(日時の欄まで同じバイト列で比べる)。
    @Test("格納のエントリは、ZIPFoundation の既定の大きさで書いたものと同じバイト列になる")
    func storedEntriesMatchTheLibraryDefault() throws {
        let temporary = try TemporaryDirectory("zip-writer-chunks")
        let payload = Data((0..<(3 << 20) + 12345).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let ours = temporary.file("ours.zip")
        try FileSystem.onCurrentThread { access in
            let writer = try ZipWriter.create(at: .anyPlace(ours), access: access)
            try writer.addEntry(path: "page.jpg", data: payload, compressed: false, access: access)
            writer.close(access: access)
        }
        // 同じエントリを、書き手が入れた日時のまま既定の大きさで書く。
        let written = try #require(Array(try Archive(url: ours, accessMode: .read)).first)
        let reference = temporary.file("reference.zip")
        let date = try #require(written.fileAttributes[.modificationDate] as? Date)
        do {
            // 既定の bufferSize(ZIPFoundation の defaultWriteChunkSize)。閉じるのは Archive の解放(この do を抜けるとき)。
            let archive = try Archive(url: reference, accessMode: .create)
            try archive.addEntry(
                with: "page.jpg", type: .file, uncompressedSize: Int64(payload.count),
                modificationDate: date, compressionMethod: .none
            ) { position, size in payload.subdata(in: Int(position)..<(Int(position) + size)) }
        }
        #expect(try Data(contentsOf: ours) == Data(contentsOf: reference))
    }
}
