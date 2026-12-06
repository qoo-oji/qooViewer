import Foundation
import Testing

@testable import qooViewer

/// 綴りの対応表(Services/FileIdentity/PathSpellings.swift。2026-12-06、計画 §16-A1)。リンクのよく使う項目の下から届くリンク越しの
/// 綴りを、実体のパスで持つシークレットフォルダ・同期フォルダと比べられること。アプリの表(`appWide`)には触らない(自分の表を渡す)。
@MainActor
struct PathSpellingsTests {
    /// `real/秘密/a.zip` と、`real` を指すリンク `nas` を作る。
    private func makeLinkedRoot(_ temporary: TemporaryDirectory) throws -> (real: URL, link: URL, book: URL) {
        let real = try temporary.directory("real")
        let secret = try temporary.directory("real/秘密")
        let book = secret.appendingPathComponent("a.zip")
        try Data("x".utf8).write(to: book)
        let link = temporary.file("nas")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        return (real, link, book)
    }

    @Test("リンクのよく使う項目の下の綴りは、実体の綴りへ写して比べる(リンクでない根・循環するリンクは表に入れない)")
    func linkedRootsMapToTheirRealSpelling() throws {
        let temporary = try TemporaryDirectory("path-spellings")
        let (real, link, _) = try makeLinkedRoot(temporary)
        let plain = try temporary.directory("plain")
        let loopA = temporary.file("loop-a"), loopB = temporary.file("loop-b")
        try FileManager.default.createSymbolicLink(at: loopA, withDestinationURL: loopB)
        try FileManager.default.createSymbolicLink(at: loopB, withDestinationURL: loopA)

        let spellings = PathSpellings.make(roots: [link.path, plain.path, loopA.path])

        #expect(spellings.aliases.count == 1)
        #expect(spellings.comparable(link.path + "/秘密/a.zip") == spellings.comparable(real.path + "/秘密/a.zip"))
        #expect(spellings.comparable(link.path) == MountTable.comparable(real.path))
        // 表に無い綴りは今までの比べ方のまま(頭の /private・NFC・末尾の / を揃えるだけ)。
        #expect(spellings.comparable(plain.path + "/x/") == MountTable.comparable(plain.path + "/x"))
        // 名前が頭と同じで始まるだけの別のフォルダには当てない。
        #expect(spellings.comparable(link.path + "-other/a.zip") == MountTable.comparable(link.path + "-other/a.zip"))
        #expect(PathSpellings.empty.comparable(link.path + "/秘密") == MountTable.comparable(link.path + "/秘密"))
    }

    @Test("シークレットフォルダ(実体のパス)の照合に、リンク越しの綴りで届いた本も当たる")
    func secretFolderMatcherSeesThroughLinkedRoots() throws {
        let temporary = try TemporaryDirectory("path-spellings-secret")
        let (real, link, _) = try makeLinkedRoot(temporary)
        let spellings = PathSpellings.make(roots: [link.path])
        let secretFolder = real.path + "/秘密"
        let throughLink = link.path + "/秘密/a.zip"

        #expect(SecretFolderStore.Matcher([secretFolder], spellings: spellings).contains(path: throughLink))
        #expect(SecretFolderStore.Matcher([secretFolder], spellings: spellings).contains(path: real.path + "/秘密/a.zip"))
        // 以前の版のリンク越しの綴りのまま残った設定にも、実体のパスで届いた本が当たる。
        #expect(SecretFolderStore.Matcher([link.path + "/秘密"], spellings: spellings).contains(path: real.path + "/秘密/a.zip"))
        // 表が無ければ(作り終える前)今までどおり当たらない。
        #expect(!SecretFolderStore.Matcher([secretFolder], spellings: .empty).contains(path: throughLink))
    }

    @Test("同期フォルダの直下かも、リンク越しの綴りを実体の綴りへ写して見る")
    func directChildMatcherSeesThroughLinkedRoots() throws {
        let temporary = try TemporaryDirectory("path-spellings-sync")
        let (real, link, _) = try makeLinkedRoot(temporary)
        let spellings = PathSpellings.make(roots: [link.path])
        var matcher = CollectionStore.DirectChildMatcher(folderPath: real.path + "/秘密", spellings: spellings)
        let inside = matcher.contains(link.path + "/秘密/a.zip")
        let outside = matcher.contains(link.path + "/a.zip")
        #expect(inside)
        #expect(!outside)
    }
}
