import Foundation
import Testing

@testable import qooViewer

/// 取り決めたフォルダ(Services/FileSystem/WorkFolder.swift。計画 fs-commonization の表 3 の agreedFolder)。
/// Debug の制御口が、この中でだけ作る・書く・消す。中から外へ出られないこと、作る・消すの答えが errno どおりであること。
struct WorkFolderTests {
    @Test("中の場所: 空の相対パスはフォルダそのもの、`..`・`.`・絶対パスは断る(EPERM)")
    func locationStaysInside() throws {
        let temporary = try TemporaryDirectory("work-folder-location")
        #expect(try FileSystem.location("", in: temporary.url) == temporary.url)
        #expect(try FileSystem.location("a/b", in: temporary.url).path == temporary.url.appendingPathComponent("a/b").path)
        for outside in ["../x", "a/../../x", "./x", "/etc/hosts"] {
            #expect(throws: POSIXError(.EPERM)) { try FileSystem.location(outside, in: temporary.url) }
        }
    }

    @Test("フォルダを作る: 在るのがフォルダなら成功、ファイルなら失敗、途中が無ければ作る")
    func createFolderAnswers() throws {
        let temporary = try TemporaryDirectory("work-folder-create")
        let folder = FileSystem.agreedFolder(at: temporary.url.appendingPathComponent("agreed", isDirectory: true))
        // 取り決めたフォルダそのものがまだ無い(制御口の置き場と同じ)。途中ごと作る。
        try FileSystem.onCurrentThread { try folder.createFolder("inbox", using: $0) }
        try FileSystem.onCurrentThread { try folder.createFolder("inbox", using: $0) }
        try Data("x".utf8).write(to: folder.url.appendingPathComponent("file"))
        #expect(throws: (any Error).self) { try FileSystem.onCurrentThread { try folder.createFolder("file", using: $0) } }
        try FileSystem.onCurrentThread { try folder.createFolder("a/b", using: $0) }
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("a/b").path))
    }

    @Test("書く・並べる・消す: ファイルは unlink、空のフォルダは rmdir、中身のあるフォルダは消さない")
    func writeListAndRemove() throws {
        let temporary = try TemporaryDirectory("work-folder-write")
        let folder = FileSystem.agreedFolder(at: temporary.url)
        try FileSystem.onCurrentThread { access in
            try folder.createFolder("outbox", using: access)
            try folder.write(Data("{}".utf8), to: "outbox/reply.json", using: access)
            try folder.write(Data("a".utf8), to: "outbox/._reply.json", atomically: false, using: access)
        }
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("outbox/reply.json")) == Data("{}".utf8))
        let names = try FileSystem.onCurrentThread { try folder.entryNames("outbox", using: $0) }
        #expect(Set(names) == ["reply.json", "._reply.json"], "`._*` も省かない")
        // 中身のあるフォルダは消さずに失敗する。投げる errno は今は先に試した unlink の EPERM(rmdir の ENOTEMPTY ではない)。呼ぶ所は
        // どれも `try?` で理由を見せないので見える違いは無い ―― 2026-12-18 の網羅の点検で見つけ、直すかは別に伺う。
        #expect(throws: POSIXError.self) { try FileSystem.onCurrentThread { try folder.remove("outbox", using: $0) } }
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("outbox/reply.json").path))
        try FileSystem.onCurrentThread { access in
            try folder.remove("outbox/reply.json", using: access)
            try folder.remove("outbox/._reply.json", using: access)
            try folder.remove("outbox", using: access)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("outbox").path))
        #expect(throws: POSIXError(.ENOENT)) { try FileSystem.onCurrentThread { try folder.remove("outbox", using: $0) } }
    }

}
