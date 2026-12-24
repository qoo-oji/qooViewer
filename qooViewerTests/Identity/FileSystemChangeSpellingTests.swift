import Foundation
import Testing

@testable import qooViewer

/// アプリの中の変更の知らせを場所の鍵で照合する(同定の共通部品の段 A-2、.claude/plans/identity-complete-plan-2026-12-13.md)。
/// 比べるのは鍵、返す綴りは元の綴り。
struct FileSystemChangeSpellingTests {
    private func moved(_ from: String, _ to: String) -> FileSystemChange {
        FileSystemChange(relocations: [.init(from: URL(filePath: from), to: URL(filePath: to))])
    }

    @Test("/private の有無・データ側の頭の違いで届いた移動にも当たり、移った先の綴りに元の下の成分を付けて返す")
    func relocationMatchesOtherSpellings() {
        let change = moved("/private/var/qv-a/shelf", "/private/var/qv-a/renamed")
        #expect(change.relocatedPath(for: "/var/qv-a/shelf/Book.cbz") == "/private/var/qv-a/renamed/Book.cbz")
        let data = moved(FileBrowserState.dataVolumePrefix + "/Users/nobody/a", "/Users/nobody/b")
        #expect(data.relocatedPath(for: "/Users/nobody/a/x.zip") == "/Users/nobody/b/x.zip")
        #expect(data.relocator().relocatedPath(for: "/Users/nobody/a/x.zip") == "/Users/nobody/b/x.zip")
        #expect(data.relocatedPath(for: "/Users/nobody/ab/x.zip") == nil)
    }

    @Test("元より下の成分は NFC にしない(ファイルに触れる綴りは受け取ったまま)")
    func remainderKeepsItsNormalization() {
        let nfd = "cafe\u{0301}.cbz"
        let change = moved("/v/qv-old", "/v/qv-new")
        let result = change.relocatedPath(for: "/v/qv-old/" + nfd)
        #expect(result == "/v/qv-new/" + nfd)
        #expect(result.map { Array($0.utf8) } == Array(("/v/qv-new/" + nfd).utf8))
    }

    @Test("NFD で届いた元の綴りでも当たる")
    func nfdSourceMatches() {
        let change = moved("/v/cafe\u{0301}", "/v/qv-renamed")
        #expect(change.relocatedPath(for: "/v/caf\u{00E9}/1.zip") == "/v/qv-renamed/1.zip")
        #expect(change.displaces("/v/caf\u{00E9}/1.zip"))
    }

    @Test("同じ時点の写しは、別の綴りでもいちばん深い組を 1 つだけ当てる")
    func simultaneousUsesDeepestAcrossSpellings() {
        let change = FileSystemChange.foundOutsideTheApp([
            .init(from: URL(filePath: "/private/tmp/qv-s"), to: URL(filePath: "/tmp/qv-s2")),
            .init(from: URL(filePath: "/tmp/qv-s/book.zip"), to: URL(filePath: "/tmp/qv-other.zip")),
        ])
        #expect(change.relocatedPath(for: "/tmp/qv-s/book.zip") == "/tmp/qv-other.zip")
        #expect(change.relocatedPath(for: "/private/tmp/qv-s/next.zip") == "/tmp/qv-s2/next.zip")
        #expect(change.relocator().relocatedPath(for: "/tmp/qv-s/book.zip") == "/tmp/qv-other.zip")
    }

    @Test("touchesAny・requiresReload も別の綴りで当たる")
    func touchesAndReloadAcrossSpellings() {
        let change = FileSystemChange(created: [URL(filePath: "/private/var/qv-t/shelf/new.cbz")])
        #expect(change.touchesAny(of: ["/var/qv-t/shelf/new.cbz"]))
        #expect(change.requiresReload(ofFolderAt: "/var/qv-t/shelf"))
        #expect(!change.requiresReload(ofFolderAt: "/var/qv-t/other"))
    }
}
