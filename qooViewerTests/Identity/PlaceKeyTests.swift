import Foundation
import Testing

@testable import qooViewer

/// 場所の鍵(同定・追従の窓口 A。.claude/plans/identity-minimal-design-2026-12-13.md §4)。ファイルに触れない問いなので、実在しない
/// パスで確かめる(実在するかどうかで答えが変わらないことも、ここで見ている)。
struct PlaceKeyTests {
    private func same(_ a: String, _ b: String) -> Bool { PlaceKey(path: a) == PlaceKey(path: b) }

    @Test("E1: 末尾のスラッシュは同じ場所")
    func trailingSlashes() {
        #expect(same("/Users/nobody/books/", "/Users/nobody/books"))
        #expect(same("/Users/nobody/books///", "/Users/nobody/books"))
        #expect(PlaceKey(path: "/").value == "/")
    }

    @Test("E2: データ側の頭は外す。頭そのものは / と同じにしない")
    func dataVolumePrefix() {
        #expect(same(FileBrowserState.dataVolumePrefix + "/Users/x", "/Users/x"))
        #expect(!same(FileBrowserState.dataVolumePrefix, "/"))
        #expect(!same(FileBrowserState.dataVolumePrefix + "X/Users", "/Users"))
    }

    @Test("E3: /private の var・tmp・etc だけを外す")
    func privateLinks() {
        #expect(same("/private/var/folders/a", "/var/folders/a"))
        #expect(same("/private/tmp", "/tmp"))
        #expect(same("/private/etc/hosts", "/etc/hosts"))
        #expect(same(FileBrowserState.dataVolumePrefix + "/private/var/a", "/var/a"))
        // /private をすべて外す規則は正しくない同値なので入れない
        #expect(!same("/private/tftpboot", "/tftpboot"))
        #expect(!same("/private", "/"))
        #expect(!same("/Volumes/X/private/var", "/Volumes/X/var"))
    }

    @Test("E5: . と .. は文字列で畳む")
    func dotComponents() {
        #expect(same("/Users/nobody/./books/../comics", "/Users/nobody/comics"))
        #expect(same("/../Users", "/Users"))
    }

    @Test("E6: NFC と NFD は同じ鍵。鍵のバイト列も同じ(辞書・DB に入れても同じ答え)")
    func unicodeNormalization() {
        let nfc = "/Users/nobody/caf\u{00E9}", nfd = "/Users/nobody/cafe\u{0301}"
        #expect(PlaceKey(path: nfc) == PlaceKey(path: nfd))
        #expect(Array(PlaceKey(path: nfd).value.utf8) == Array(nfc.utf8))
        #expect((PlaceKey(path: nfd).value as NSString).isEqual(to: PlaceKey(path: nfc).value))
    }

    @Test("大文字小文字は場所の鍵では区別し、「同じかもしれない」の鍵でだけ畳む")
    func caseFolding() {
        #expect(!same("/Volumes/X/Book.zip", "/Volumes/X/book.zip"))
        #expect(PlaceKey.Candidate(path: "/Volumes/X/Book.zip") == PlaceKey.Candidate(path: "/volumes/x/BOOK.ZIP"))
        #expect(PlaceKey.Candidate(path: "/Volumes/X/Stra\u{00DF}e") == PlaceKey.Candidate(path: "/Volumes/X/STRASSE"))
        let nfd = PlaceKey.Candidate(path: "/Volumes/X/E\u{0301}"), nfc = PlaceKey.Candidate(path: "/volumes/x/\u{00E9}")
        #expect(nfd == nfc)
        #expect(Array(nfd.value.utf8) == Array(nfc.value.utf8))
        #expect(PlaceKey.Candidate(path: "/Volumes/X/A").mayOverlap(PlaceKey.Candidate(path: "/volumes/x/a/b")))
        #expect(!PlaceKey.Candidate(path: "/Volumes/X/A").mayOverlap(PlaceKey.Candidate(path: "/Volumes/X/AB")))
    }

    @Test("下にあるか: 区切りまで見る。祖先の集合でも同じ答え")
    func atOrUnder() {
        let root = PlaceKey(path: "/Volumes/XA")
        #expect(PlaceKey(path: "/Volumes/XA").isAtOrUnder(root))
        #expect(PlaceKey(path: "/Volumes/XA/b/c").isAtOrUnder(root))
        #expect(!PlaceKey(path: "/Volumes/XAB").isAtOrUnder(root))
        #expect(PlaceKey(path: "/x").isAtOrUnder(PlaceKey(path: "/")))
        #expect(PlaceKey(path: "/private/var/a/b").isAtOrUnder(PlaceKey(path: "/var/a")))
        let ancestors: Set = [PlaceKey(path: "/Volumes/XA"), PlaceKey(path: "/Users/nobody/books")]
        #expect(PlaceKey(path: "/Users/nobody/books/one").isAtOrUnder(anyOf: ancestors))
        #expect(PlaceKey(path: FileBrowserState.dataVolumePrefix + "/Users/nobody/books").isAtOrUnder(anyOf: ancestors))
        #expect(!PlaceKey(path: "/Users/nobody/bookshelf").isAtOrUnder(anyOf: ancestors))
        #expect(PlaceKey(path: "/anything").isAtOrUnder(anyOf: [PlaceKey(path: "/")]))
        #expect(!PlaceKey(path: "/anything").isAtOrUnder(anyOf: []))
    }

    @Test("綴りは鍵と同じ同値を当てるが、文字の形(NFD)はそのまま")
    func spellingKeepsTheForm() {
        let nfd = FileBrowserState.dataVolumePrefix + "/private/tmp/cafe\u{0301}/"
        #expect(Array(PlaceKey.spelling(of: nfd).utf8) == Array("/tmp/cafe\u{0301}".utf8))
        #expect(PlaceKey.spelling(of: "relative/path/") == "relative/path")
        #expect(PlaceKey.spelling(of: URL(filePath: "/private/var/a b/", directoryHint: .isDirectory)) == "/var/a b")
    }

    @Test("綴りの書き直し: 解いた根の下を利用者の綴りの根の下へ")
    func respelling() {
        #expect(PlaceKey.respell("/Volumes/XNAS/books/a.zip", from: "/Volumes/XNAS", to: "/Users/nobody/nas") == "/Users/nobody/nas/books/a.zip")
        #expect(PlaceKey.respell("/Volumes/XNAS", from: "/Volumes/XNAS/", to: "/Users/nobody/nas/") == "/Users/nobody/nas")
        #expect(PlaceKey.respell("/private/var/t/a", from: "/var/t", to: "/link") == "/link/a")
        #expect(PlaceKey.respell("/Volumes/XNASX/a", from: "/Volumes/XNAS", to: "/n") == nil)
        #expect(PlaceKey.respell("/a/b", from: "/", to: "/r") == "/r/a/b")
        let nfd = "/Volumes/XNAS/cafe\u{0301}"
        #expect(Array(PlaceKey.respell(nfd, from: "/Volumes/XNAS", to: "/n")!.utf8) == Array("/n/cafe\u{0301}".utf8))
    }
}
