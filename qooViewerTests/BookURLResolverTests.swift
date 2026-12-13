import Foundation
import Testing

@testable import qooViewer

/// bookID から実際に開ける URL を解決する(Services/BookURLResolver.swift)。
///
/// 手がかりは項目ごとの記録 1 つ(窓口 C、2026-12-13)なので、候補は「記録のブックマーク 1 つ → 素のパス」。
/// メインアクターの外で回せることと、ブックマークが素のパスより先に効くことを固定する。
struct BookURLResolverTests {
    private struct Fixture {
        let temporary: TemporaryDirectory
        /// 実在するフォルダ 2 つ。どちらも本として開ける形にしてある。
        let alpha: URL
        let beta: URL

        init(_ label: String) throws {
            temporary = try TemporaryDirectory(label)
            alpha = temporary.file("alpha")
            beta = temporary.file("beta")
            for url in [alpha, beta] {
                try FixtureFolder.make(at: url, pages: [.init("001.png", number: 1)])
            }
        }

        func bookmark(_ url: URL) throws -> Data {
            try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }

        /// 実在しないパス。素のパスへのフォールバックが効かない状況を作る。
        var missingPath: String { temporary.file("gone").path }
    }

    private func candidates(bookID: String, bookmark: Data? = nil) -> BookURLResolver.Candidates {
        .init(bookID: bookID, bookmark: bookmark)
    }

    // MARK: - 素のパスへのフォールバック

    @Test("ブックマークが無くても、bookID のパスが実在すればそれを返す")
    func aBareExistingPathIsEnough() throws {
        let fixture = try Fixture("resolver-bare")
        let url = try #require(BookURLResolver.resolvedURL(candidates(bookID: fixture.alpha.path)))
        #expect(url.path == fixture.alpha.path)
    }

    @Test("ブックマークも無く、パスも実在しなければ nil")
    func nothingAtAllYieldsNil() throws {
        let fixture = try Fixture("resolver-nothing")
        #expect(BookURLResolver.resolvedURL(candidates(bookID: fixture.missingPath)) == nil)
    }

    // MARK: - 優先順位

    @Test("ブックマークが、素のパスより優先される(本が移動していても追える)")
    func aBookmarkWinsOverTheBarePath() throws {
        let fixture = try Fixture("resolver-priority")
        // bookID は alpha を指しているが、ブックマークは beta を指している。
        let resolved = try #require(BookURLResolver.resolvedURL(candidates(
            bookID: fixture.alpha.path, bookmark: try fixture.bookmark(fixture.beta)
        )))
        #expect(resolved.path == fixture.beta.path)
    }

    @Test("解決できないブックマークは飛ばして素のパスへ進む")
    func abrokenBookmarkFallsThrough() throws {
        let fixture = try Fixture("resolver-broken")
        let resolved = try #require(BookURLResolver.resolvedURL(candidates(
            bookID: fixture.alpha.path, bookmark: Data([0xFF, 0xFF, 0xFF])
        )))
        #expect(resolved.path == fixture.alpha.path)
    }

    @Test("指している先が消えているブックマークも飛ばす(実在確認まで行う)")
    func aBookmarkToADeletedFileIsSkipped() throws {
        let fixture = try Fixture("resolver-deleted")
        let bookmark = try fixture.bookmark(fixture.beta)
        try FileManager.default.removeItem(at: fixture.beta)

        // beta は消えたので、素のパス(alpha)へ落ちる。
        let resolved = try #require(BookURLResolver.resolvedURL(candidates(
            bookID: fixture.alpha.path, bookmark: bookmark
        )))
        #expect(resolved.path == fixture.alpha.path)
    }

    @Test("ブックマークが解決できず、パスも実在しなければ nil")
    func everyCandidateFailingYieldsNil() throws {
        let fixture = try Fixture("resolver-all-fail")
        #expect(BookURLResolver.resolvedURL(candidates(
            bookID: fixture.missingPath, bookmark: Data([0x01, 0x02, 0x03])
        )) == nil)
    }

    @Test("メインアクターの外から呼べる(一覧の絞り込みがウインドウを止めないための前提)")
    func theResolverRunsOffTheMainActor() async throws {
        let fixture = try Fixture("resolver-detached")
        let path = fixture.alpha.path
        let resolved = await Task.detached {
            BookURLResolver.resolvedURL(BookURLResolver.Candidates(bookID: path, bookmark: nil))
        }.value
        #expect(resolved?.path == path)
    }
}
