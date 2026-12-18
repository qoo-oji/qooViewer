import Foundation
import Testing

@testable import qooViewer

/// ファイルシステムの窓口の「許可」の口(Services/FileSystem/Access.swift。段 3、2026-12-17)。
///
/// スコープの収支の確かめは以前の `SecurityScopedHandoffTests`(別のウインドウ/タブへ渡すあいだだけスコープを開けておく橋渡し)を
/// 移したもの。要は**収支** ―― 開けたものは必ず閉じ、開けなかったものには手を出さない。開きっぱなしは「カーネルリソースを漏らし、
/// 使い果たすとサンドボックスへ場所を追加する能力そのものを失う」と Apple が明記している。
///
/// 猶予(既定 10 秒)は引数で差し替え、解放の Task を `await` する。**時間で待たない**(docs/13 の段階 2)。
@MainActor
struct AccessTests {
    /// 作業フォルダと、その中の「スコープを開ける URL」。
    ///
    /// **開けるかどうかは環境で変わる。** 手元(署名あり = サンドボックスの中)では素の file URL は
    /// `startAccessingSecurityScopedResource()` が false を返し、スコープ付きブックマークを解決した
    /// URL だけが true を返す。ところが**サンドボックスの外(CI は署名無し)では素の file URL でも
    /// true が返る** ―― 消費するサンドボックスが無いため(2026-09-06 に CI で実測)。
    /// そのため期待値は決め打ちにせず、`opensScope` でその環境の答えを聞いてから組む。
    private struct Environment {
        let temp: TemporaryDirectory
        /// スコープを開ける URL(この環境で作れなければ空)。
        let scoped: [URL]
        /// スコープを開けない、ただの file URL。
        let plain: [URL]

        init(scopedCount: Int, plainCount: Int) throws {
            // 先にローカルへ作る ―― self のプロパティを初期化し終える前にクロージャへ
            // 渡すと「初期化前に捕まえた」とコンパイラに止められる。
            let temp = try TemporaryDirectory("handoff")
            var scoped: [URL] = []
            for index in 0..<scopedCount {
                let url = temp.file("scoped-\(index).txt")
                try Data("x".utf8).write(to: url)
                guard let resolved = Environment.resolvingSecurityScope(url) else { break }
                scoped.append(resolved)
            }
            var plain: [URL] = []
            for index in 0..<plainCount {
                let url = temp.file("plain-\(index).txt")
                try Data("x".utf8).write(to: url)
                plain.append(url)
            }
            self.temp = temp
            // 一部しか作れなかったときは「作れない環境」として扱う(中途半端な数で見ない)。
            self.scoped = scoped.count == scopedCount ? scoped : []
            self.plain = plain
        }

        /// セキュリティスコープ付きブックマークを作って解決し直した URL(窓口の口で)。作れなければ nil。
        private static func resolvingSecurityScope(_ url: URL) -> URL? {
            FileSystem.onCurrentThread { access -> URL? in
                guard let data = try? access.bookmark(for: url, use: .reopenLater),
                      let resolved = try? access.resolveBookmark(data, purpose: .userOpen).url,
                      Environment.opensScope(resolved)
                else { return nil }
                return resolved
            }
        }

        /// スコープを開けるか(開けたらその場で閉じる)。
        static func opensScope(_ url: URL) -> Bool {
            let scope = FileSystem.beginAccess(url)
            defer { scope.end() }
            return scope.isOpen
        }
    }

    @Test("渡す URL が無ければ、解放の Task も作らない")
    func anEmptyHandoffDoesNothing() {
        #expect(FileSystem.beginAccess([]).handOff(releaseAfter: .zero) == nil)
    }

    @Test("スコープを開けない URL しか無ければ、解放の Task は作らない")
    func plainURLsNeverStartATask() throws {
        let environment = try Environment(scopedCount: 0, plainCount: 3)
        // 素の file URL でもスコープが開ける環境(サンドボックスの外。CI がそう)では
        // 前提そのものが無いので何も見ない。
        guard environment.plain.allSatisfy({ !Environment.opensScope($0) }) else { return }

        #expect(FileSystem.beginAccess(environment.plain).handOff(releaseAfter: .zero) == nil)
    }

    @Test("開けた URL は、猶予のあとに 1 本の Task がまとめて閉じる")
    func everyOpenedURLIsReleasedByASingleTask() async throws {
        let environment = try Environment(scopedCount: 3, plainCount: 2)
        guard !environment.scoped.isEmpty else { return }
        let handedOver = environment.scoped + environment.plain
        // 閉じられるはずのものは「この環境で開ける URL」―― サンドボックスの中なら
        // スコープ付きの 3 つだけ、外なら素の 2 つも含めた 5 つ。
        let expected = handedOver.filter { Environment.opensScope($0) }

        // ここで見るのは「1 本の Task が、開けたものを全部閉じる」こと。
        let scope = FileSystem.beginAccess(handedOver)
        #expect(scope.urls.map(\.path) == expected.map(\.path))
        let task = try #require(scope.handOff(releaseAfter: .zero))
        await task.value

        #expect(!scope.isOpen)
        #expect(scope.urls.isEmpty)
    }

    @Test("URL 1 つの形も、同じ解放の経路を通る")
    func theSingleURLFormTakesTheSamePath() async throws {
        let environment = try Environment(scopedCount: 1, plainCount: 0)
        guard let url = environment.scoped.first else { return }

        let scope = FileSystem.beginAccess(url)
        #expect(scope.urls.map(\.path) == [url.path])
        let task = try #require(scope.handOff(releaseAfter: .zero))
        await task.value
        #expect(!scope.isOpen)
    }

    @Test("値を手放すとスコープが閉じる(閉じ忘れても収支が合う)")
    func accessScopeEndsOnRelease() throws {
        let environment = try Environment(scopedCount: 1, plainCount: 0)
        guard let url = environment.scoped.first else { return }

        var scope: AccessScope? = FileSystem.beginAccess(url)
        #expect(scope?.isOpen == true)
        weak let released = scope
        scope = nil
        #expect(released == nil)
        // 閉じた後は開き直せる(開いたまま残っていない ―― 残っていれば参照の数が釣り合わないだけで、ここでは見分けられない。
        // 見るのは解放で `end()` が走ること)。
        let again = FileSystem.beginAccess(url)
        defer { again.end() }
        #expect(again.isOpen)
    }

    @Test("枠組みへ渡す URL は元の URL のままで、値が生きている間スコープを握り、手放すと閉じる")
    func frameworkURLHoldsAccessScope() throws {
        let environment = try Environment(scopedCount: 1, plainCount: 0)
        guard let url = environment.scoped.first else { return }

        var target: FrameworkFileURL? = FileSystem.frameworkURL(for: url)
        #expect(target?.url == url)
        #expect(target?.holdsAccess == true)
        weak let released = target
        target = nil
        #expect(released == nil)
    }

    @Test("end() は 2 回呼んでも 1 回しか閉じない")
    func endTwiceClosesOnce() throws {
        let environment = try Environment(scopedCount: 1, plainCount: 0)
        guard let url = environment.scoped.first else { return }

        let scope = FileSystem.beginAccess(url)
        scope.end()
        scope.end()
        #expect(!scope.isOpen)
    }

    @Test("既定の猶予は、ウインドウの出現を待つポーリングよりずっと長い")
    func theDefaultDelayOutlastsTheWindowPolling() {
        // 受け取り側のウインドウが現れるのを待つ各所のポーリングは 25ms × 20 回 = 0.5 秒。
        // その間つながっていれば足りるので、猶予はそれより桁で長く取ってある。
        #expect(AccessScope.handOffDelay >= .seconds(5))
    }

    @Test("作ったブックマークを解くと同じ場所を指す。記録したパスは解かずに読める")
    func bookmarkThenResolve() throws {
        let temp = try TemporaryDirectory("bookmark")
        let url = temp.file("book.cbz")
        try Data("x".utf8).write(to: url)
        let data = try FileSystem.onCurrentThread { try $0.bookmark(for: url, use: .reopenLater) }
        let resolved = try FileSystem.onCurrentThread { access throws(BookmarkProblem) in
            try access.resolveBookmark(data, purpose: .background)
        }
        #expect(PlaceKey(resolved.url) == PlaceKey(url))
        #expect(FileSystem.bookmarkRecordedPath(data).map { PlaceKey(path: $0) } == PlaceKey(url))
    }

    @Test("ブックマークを解かずに、記録したパスだけを読む(消えたファイルでも読める)")
    func bookmarkRecordedPathWithoutResolving() throws {
        let temp = try TemporaryDirectory("bookmark-recorded")
        let url = temp.file("gone.cbz")
        try Data("x".utf8).write(to: url)
        let data = try FileSystem.onCurrentThread { try $0.bookmark(for: url, use: .reopenLater) }
        try FileManager.default.removeItem(at: url)
        #expect(FileSystem.bookmarkRecordedPath(data).map { PlaceKey(path: $0) } == PlaceKey(url))
        #expect(FileSystem.bookmarkRecordedPath(Data("not a bookmark".utf8)) == nil)
    }

    @Test("消えたファイルのブックマークは「無い」、壊れたデータは「読めない」で失敗する")
    func resolveBookmarkProblems() throws {
        let temp = try TemporaryDirectory("bookmark-problems")
        let url = temp.file("gone.cbz")
        try Data("x".utf8).write(to: url)
        let data = try FileSystem.onCurrentThread { try $0.bookmark(for: url, use: .reopenLater) }
        try FileManager.default.removeItem(at: url)
        for purpose in [BookmarkPurpose.background, .diagnosis] {
            let problem = FileSystem.onCurrentThread { access -> BookmarkProblem? in
                do throws(BookmarkProblem) {
                    _ = try access.resolveBookmark(data, purpose: purpose)
                    return nil
                } catch {
                    return error
                }
            }
            #expect(problem == .noSuchFile)
        }
        let broken = FileSystem.onCurrentThread { access -> BookmarkProblem? in
            do throws(BookmarkProblem) {
                _ = try access.resolveBookmark(Data("not a bookmark".utf8), purpose: .background)
                return nil
            } catch {
                return error
            }
        }
        #expect(broken == .unreadable)
    }

    @Test("裏の解決は繋がっていないボリュームへ繋ぎに行かず画面も出さない、開く操作は繋ぎに行く")
    func resolveBookmarkBackgroundDoesNotMount() {
        let background = FileAccess.options(for: .background)
        #expect(background.contains(.withSecurityScope))
        #expect(background.contains(.withoutMounting))
        #expect(background.contains(.withoutUI))
        let userOpen = FileAccess.options(for: .userOpen)
        #expect(userOpen.contains(.withSecurityScope))
        #expect(!userOpen.contains(.withoutMounting))
        let diagnosis = FileAccess.options(for: .diagnosis)
        #expect(!diagnosis.contains(.withSecurityScope))
        #expect(diagnosis.contains(.withoutMounting))
        #expect(diagnosis.contains(.withoutUI))
    }
}
