import Foundation
import Testing

@testable import qooViewer

/// セキュリティスコープ付きブックマークで場所を覚えておく 2 つの仕組み。
///
/// - `LastUsedFolderMemory`(Services/): 保存パネルが最後に開いたフォルダ、および「固定の保存先」。
/// - `LastActiveBookStore`(ViewModels/): 「起動時に前回開いていた本を自動的に開く」ための 1 冊。
///
/// どちらも**単なるパスの文字列では足りない**のが要点 ―― サンドボックスでは、次の起動でその
/// パスへアクセスする権限が無い。保存されるのがブックマークであること、そして解決が実在確認まで
/// 行うことを固定する。保存先はその場限りの suite(`PreferencesSuite`)に向ける。
@MainActor
struct FolderMemoryTests {
    private struct Fixture {
        let temporary: TemporaryDirectory
        let suite: PreferencesSuite
        let alpha: URL
        let beta: URL
        /// 前回の本のブックマークの置き場所(窓口 C の記録)。
        let records: ItemRecords

        init(_ label: String) throws {
            temporary = try TemporaryDirectory(label)
            suite = PreferencesSuite(label: label)
            records = try TestItemRecords.make()
            alpha = try temporary.directory("alpha")
            beta = try temporary.directory("beta")
        }
    }

    // MARK: - LastUsedFolderMemory

    private func memory(_ fixture: Fixture, key: String = "test.folder") -> LastUsedFolderMemory {
        LastUsedFolderMemory(defaultsKey: key, defaults: fixture.suite.defaults)
    }

    @Test("次のパネルは、選んだフォルダが同じままなら前に見ていた場所から、違えば決めない。見ていた場所が分からなければ選んだものの親")
    func panelStartsWhereTheLastOneClosed() throws {
        // 比較は文字列だけ(末尾の / と先頭の /private を揃える。実在しないパスでも同じ答え ―― 2026-09-27 の監査: 以前は
        // standardizedFileURL でパスを stat していて、応答しない共有の上だとメインが止まりえた)。
        func url(_ path: String) -> URL { URL(filePath: path, directoryHint: .isDirectory) }
        let seen = url("/nonexistent-root")
        let place = PanelPlace(chosen: url("/nonexistent-root/exports"), seen: seen)
        #expect(place.startDirectory(for: url("/nonexistent-root/exports/")) == seen)
        #expect(place.startDirectory(for: url("/nonexistent-root/export")) == nil)
        #expect(PanelPlace(chosen: url("/private/var/folders/x"), seen: seen).startDirectory(for: url("/var/folders/x")) == seen)
        #expect(PanelPlace(chosen: url("/a/b"), seen: nil).seen.path == "/a")

        // 書き出しのパネル(覚えはパスで残る)も同じ規則。
        let fixture = try Fixture("folder-memory-panel")
        let subject = memory(fixture)
        #expect(subject.folderPanelStartDirectory() == nil)
        #expect(subject.folderPanelStartDirectory(current: fixture.alpha)?.path == fixture.alpha.deletingLastPathComponent().path)
        subject.remember(PanelPlace(chosen: fixture.alpha, seen: fixture.beta))
        #expect(subject.folderPanelStartDirectory()?.path == fixture.beta.path)
        #expect(subject.folderPanelStartDirectory(current: fixture.alpha)?.path == fixture.beta.path)
        #expect(subject.folderPanelStartDirectory(current: fixture.beta)?.path == fixture.beta.deletingLastPathComponent().path)
    }

    @Test("何も覚えていなければ nil(初回はパネルが OS の既定の場所から始まる)")
    func afreshMemoryIsEmpty() async throws {
        let fixture = try Fixture("folder-memory-empty")
        let subject = memory(fixture)
        #expect(await subject.lastFolder(records: fixture.records) == nil)
        #expect(subject.lastFolderPath() == nil)
    }

    @Test("覚えたフォルダを解決して返す")
    func aRememberedFolderComesBack() async throws {
        let fixture = try Fixture("folder-memory-round")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)
        #expect(await subject.lastFolder(records: fixture.records)?.path == fixture.alpha.path)
    }

    /// 2026-12-13: 場所の割り出しは窓口 C(`ItemStatus.judge`)。在るときだけ使い、ほかはパネル(nil)へ落とす。
    @Test("覚えたフォルダは動いた先で返し、消えた・ゴミ箱へ移したフォルダは nil(パネルへ落とす)")
    func theRememberedFolderIsJudgedByTheCommonProcedure() async throws {
        let fixture = try Fixture("folder-memory-judged")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)
        let moved = fixture.temporary.file("alpha-moved")
        try FileManager.default.moveItem(at: fixture.alpha, to: moved)
        #expect(await subject.lastFolder(records: fixture.records)?.path == moved.path)

        // 本物のゴミ箱には触らない(.claude/rules/tests-and-verification-ports.md)。`.Trash` という名前のフォルダへ移すと、綴りの判定が同じに働く。
        let trash = try fixture.temporary.directory(".Trash")
        try FileManager.default.moveItem(at: moved, to: trash.appendingPathComponent("alpha"))
        #expect(await subject.lastFolder(records: fixture.records) == nil)

        await subject.remember(PanelPlace(chosen: fixture.beta), records: fixture.records)
        try FileManager.default.removeItem(at: fixture.beta)
        #expect(await subject.lastFolder(records: fixture.records) == nil)
    }

    @Test("固定の保存先は、記録の共通の手順でファイル番号もいっしょに控え、無いフォルダは覚えない")
    func theFixedFolderRecordCarriesItsIdentifier() async throws {
        let fixture = try Fixture("folder-memory-anchors")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)
        let anchors = try #require(fixture.records.anchors(for: fixture.alpha.path))
        #expect(anchors.fileNodeIdentifier != nil)
        #expect(anchors.bookmarkData != nil)

        let missing = fixture.temporary.file("missing")
        await subject.remember(PanelPlace(chosen: missing), records: fixture.records)
        #expect(subject.lastFolderPath() == fixture.alpha.path)
        #expect(fixture.records.anchors(for: [missing.path]).isEmpty)
    }

    @Test("保存されるのはパスの文字列ではなくブックマーク(サンドボックスで次の起動でも開けるように)")
    func whatIsStoredIsABookmark() async throws {
        let fixture = try Fixture("folder-memory-bookmark")
        let subject = memory(fixture, key: "test.bookmarkShape")
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)

        // 置き場所は項目の記録(窓口 C。2026-12-13)。UserDefaults にはパスだけ。
        #expect(fixture.suite.storedDomain["test.bookmarkShape"] == nil)
        let data = try #require(fixture.records.anchors(for: fixture.alpha.path)?.bookmarkData)
        // ブックマークとして解決でき、同じ場所を指す。
        var isStale = false
        let resolved = try URL(
            resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        #expect(resolved.path == fixture.alpha.path)
    }

    @Test("パネルの場所だけの記憶はブックマークを作らない。以前のブックマークは、固定の保存先なら記録へ移し、ほかは消す")
    func panelMemoriesKeepNoBookmark() async throws {
        let fixture = try Fixture("folder-memory-panel-only")
        let panelOnly = memory(fixture, key: "test.panelOnly")
        panelOnly.remember(PanelPlace(chosen: fixture.alpha, seen: fixture.temporary.url))
        #expect(fixture.suite.storedDomain["test.panelOnly"] == nil)
        #expect(panelOnly.lastFolderPath() == fixture.alpha.path)
        #expect(fixture.records.anchors(for: [fixture.alpha.path]).isEmpty)

        // 以前の形: ブックマークとパスを UserDefaults に。
        let legacy = try fixture.beta.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        for key in ["test.fixed", "test.panelOnly"] {
            fixture.suite.defaults.set(legacy, forKey: key)
            fixture.suite.defaults.set(fixture.beta.path, forKey: key + ".path")
        }
        let fixed = memory(fixture, key: "test.fixed")
        fixed.adoptLegacyBookmark(into: fixture.records)
        panelOnly.adoptLegacyBookmark(into: nil)
        #expect(fixture.suite.storedDomain["test.fixed"] == nil)
        #expect(fixture.suite.storedDomain["test.panelOnly"] == nil)
        #expect(await fixed.lastFolder(records: fixture.records)?.path == fixture.beta.path)
    }

    @Test("表示用のパスは別のキーに、ブックマークを解決せずに読めるよう控える")
    func theDisplayPathIsStoredSeparately() async throws {
        let fixture = try Fixture("folder-memory-path")
        let subject = memory(fixture, key: "test.withPath")
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)

        // 未接続のボリュームで秒単位ブロックしうる解決を、環境設定の画面のためだけに走らせない。
        #expect(subject.lastFolderPath() == fixture.alpha.path)
        #expect(fixture.suite.storedDomain["test.withPath.path"] as? String == fixture.alpha.path)
        #expect(subject.defaultsKeys == ["test.withPath", "test.withPath.path", "test.withPath.panelDirectory"])
    }

    // フォルダを選ぶパネルの開始位置(2026-09-17、よく使う項目の「＋」に揃えた)。選んだフォルダの中に入った状態で開かない。

    @Test("前回パネルを閉じた時点で見ていた場所から始める(選んだフォルダの中ではない)")
    func theFolderPanelStartsWhereThePanelWasClosed() async throws {
        let fixture = try Fixture("folder-memory-panel-start")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha, seen: fixture.temporary.url), records: fixture.records)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.temporary.url.path)
        // 前回選んだものと同じ保存先を渡されたときも同じ。
        #expect(subject.folderPanelStartDirectory(current: fixture.alpha)?.path == fixture.temporary.url.path)
    }

    @Test("選んだフォルダの中まで入って決めたなら、その中から始める")
    func theFolderPanelStartsInsideWhenItWasClosedInside() async throws {
        let fixture = try Fixture("folder-memory-panel-inside")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha, seen: fixture.alpha), records: fixture.records)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.alpha.path)
    }

    @Test("前回このパネルで選んだものと違う保存先を渡されたら、その親から始める")
    func aDifferentCurrentFolderStartsAtItsParent() async throws {
        let fixture = try Fixture("folder-memory-panel-other")
        let subject = memory(fixture)
        let inner = try fixture.temporary.directory("beta/inner")
        await subject.remember(PanelPlace(chosen: fixture.alpha, seen: fixture.alpha), records: fixture.records)
        #expect(subject.folderPanelStartDirectory(current: inner)?.path == fixture.beta.path)
    }

    @Test("閉じた場所を覚えていない(以前に選んだ・場所を渡さずに覚え直した)なら、選んだフォルダの親から始める")
    func withoutAPanelDirectoryTheParentIsUsed() async throws {
        let fixture = try Fixture("folder-memory-panel-legacy")
        let subject = memory(fixture)
        let inner = try fixture.temporary.directory("alpha/inner")
        await subject.remember(PanelPlace(chosen: fixture.beta, seen: fixture.beta), records: fixture.records)
        // 場所を渡さずに覚え直すと、前の選択のときの場所は残らない。
        await subject.remember(PanelPlace(chosen: inner), records: fixture.records)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.alpha.path)
        #expect(memory(fixture, key: "test.nothing").folderPanelStartDirectory() == nil)
    }

    @Test("覚え直すと上書きされる")
    func rememberingAgainReplacesIt() async throws {
        let fixture = try Fixture("folder-memory-replace")
        let subject = memory(fixture)
        await subject.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)
        await subject.remember(PanelPlace(chosen: fixture.beta), records: fixture.records)
        #expect(await subject.lastFolder(records: fixture.records)?.path == fixture.beta.path)
        #expect(subject.lastFolderPath() == fixture.beta.path)
    }

    @Test("用途ごとに別のキーで、お互いに干渉しない")
    func eachPurposeKeepsItsOwnFolder() async throws {
        let fixture = try Fixture("folder-memory-keys")
        let epub = memory(fixture, key: "test.epub")
        let pdf = memory(fixture, key: "test.pdf")
        await epub.remember(PanelPlace(chosen: fixture.alpha), records: fixture.records)
        await pdf.remember(PanelPlace(chosen: fixture.beta), records: fixture.records)

        #expect(await epub.lastFolder(records: fixture.records)?.path == fixture.alpha.path)
        #expect(await pdf.lastFolder(records: fixture.records)?.path == fixture.beta.path)
    }

    @Test("出荷時の用途が使うキーは、保存済みの設定の識別子なので変えられない")
    func theShippedKeysAreFrozen() {
        #expect(LastUsedFolderMemory.libraryIO.defaultsKeys
                == ["qooViewer.pref.lastLibraryIOFolderBookmark",
                    "qooViewer.pref.lastLibraryIOFolderBookmark.path",
                    "qooViewer.pref.lastLibraryIOFolderBookmark.panelDirectory"])
        #expect(LastUsedFolderMemory.epubExport.defaultsKeys.first
                == "qooViewer.pref.lastEpubExportFolderBookmark")
        #expect(LastUsedFolderMemory.pdfExport.defaultsKeys.first
                == "qooViewer.pref.lastPdfExportFolderBookmark")
        #expect(LastUsedFolderMemory.cbzExport.defaultsKeys.first
                == "qooViewer.pref.lastCbzExportFolderBookmark")
    }

    @Test("「固定の保存先」はパネルの記憶とは別のキー(パネル操作で黙って変わらない)")
    func theFixedDestinationDoesNotShareTheePanelsKey() {
        for format in BookExportFormat.allCases {
            let fixed = LastUsedFolderMemory.fixedExportFolder(format).defaultsKeys
            #expect(fixed.first == "qooViewer.pref.fixedExportFolderBookmark.\(format.rawValue)")
            #expect(!LastUsedFolderMemory.epubExport.defaultsKeys.contains(fixed[0]))
            #expect(!LastUsedFolderMemory.pdfExport.defaultsKeys.contains(fixed[0]))
            #expect(!LastUsedFolderMemory.cbzExport.defaultsKeys.contains(fixed[0]))
        }
    }

    // MARK: - LastActiveBookStore

    @Test("何も記録していなければ nil(前回ウェルカム画面なら次回もウェルカム画面)")
    func noRecordedBookResolvesToNil() async throws {
        let fixture = try Fixture("last-book-empty")
        #expect(resolveLastBook(fixture) == nil)
    }

    @Test("記録した本を解決して返す")
    func aRecordedBookComesBack() async throws {
        let fixture = try Fixture("last-book-round")
        // 記録(ブックマークを作る)は裏で行う(2026-09-27、表示の切り替えの監査の 11)。終わるのを待つ。
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        #expect(resolveLastBook(fixture)?.path == fixture.alpha.path)
    }

    @Test("記録し直すと上書きされる(最後にアクティブだった 1 冊だけを持つ)")
    func recordingAgainReplacesTheBook() async throws {
        let fixture = try Fixture("last-book-replace")
        // 続けて記録したら、先の記録の終わりを待たなくても後のものが残る(LastActiveBookStore.recordGenerations)。
        LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults)
        await LastActiveBookStore.record(url: fixture.beta, records: fixture.records, defaults: fixture.suite.defaults).value
        #expect(resolveLastBook(fixture)?.path == fixture.beta.path)
    }

    @Test("同じ本の記録は作り直さないが、同じパスに置き換えられた本は記録し直す(2026-10-05 のコードレビュー)")
    func aBookReplacedAtTheSamePathIsRecordedAgain() async throws {
        let fixture = try Fixture("last-book-same-path")
        let defaults = fixture.suite.defaults
        let records = fixture.records
        let path = fixture.alpha.path
        func bookmark() -> Data? { records.anchors(for: path)?.bookmarkData }
        await LastActiveBookStore.record(url: fixture.alpha, records: records, defaults: defaults).value
        let first = try #require(bookmark())
        // 何も変わっていなければ書き直さない(効率の監査 C9)。目印の値に変えておき、残ることを確かめる。
        records.register(path, anchors: BookRowAnchors(bookmarkData: Data([1])), owner: .lastBook)
        await LastActiveBookStore.record(url: fixture.alpha, records: records, defaults: defaults).value
        #expect(bookmark() == Data([1]))
        // 同じパスへ別のもの(別のファイルノード)が置かれたら、記録し直す。
        records.register(path, anchors: BookRowAnchors(bookmarkData: first), owner: .lastBook)
        try FileManager.default.removeItem(at: fixture.alpha)
        try FileManager.default.createDirectory(at: fixture.alpha, withIntermediateDirectories: false)
        await LastActiveBookStore.record(url: fixture.alpha, records: records, defaults: defaults).value
        let second = try #require(bookmark())
        #expect(second != first)
        #expect(resolveLastBook(fixture)?.path == fixture.alpha.path)
    }

    @Test("消すと解決しなくなる(ウェルカム画面へ戻ったときに呼ぶ)")
    func clearingStopsTheResolution() async throws {
        let fixture = try Fixture("last-book-clear")
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        LastActiveBookStore.clear(defaults: fixture.suite.defaults)
        #expect(resolveLastBook(fixture) == nil)
    }

    @Test("記録した本が消えていたら nil(存在しない本を復元しようとしない)")
    func aDeletedBookResolvesToNil() async throws {
        let fixture = try Fixture("last-book-deleted")
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        try FileManager.default.removeItem(at: fixture.alpha)
        #expect(resolveLastBook(fixture) == nil)
    }

    /// 2026-12-13(窓口 C): ブックマークは項目の記録に置き、UserDefaults にはパスだけを書く。
    @Test("保存されるのはブックマーク(パスの文字列では次の起動で開けない)。置き場所は項目の記録")
    func theRecordedBookIsStoredAsABookmark() async throws {
        let fixture = try Fixture("last-book-bookmark")
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        let stored = fixture.suite.storedDomain
        #expect(stored["qooViewer.lastActiveBookBookmark"] == nil)
        #expect(stored["qooViewer.lastActiveBookPath"] as? String == fixture.alpha.path)
        let data = try #require(fixture.records.anchors(for: fixture.alpha.path)?.bookmarkData)
        var isStale = false
        let resolved = try URL(
            resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        #expect(resolved.path == fixture.alpha.path)
        // 記録の共通の手順(`BookRowAnchors.probeRequiringBookmark`)で、ファイル番号もいっしょに控える。
        #expect(fixture.records.anchors(for: fixture.alpha.path)?.fileNodeIdentifier != nil)
    }

    @Test("以前の形(ブックマークだけ)の記録も、次に記録するまでは開き直せる")
    func aLegacyRecordStillResolves() async throws {
        let fixture = try Fixture("last-book-legacy")
        let data = try fixture.alpha.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        fixture.suite.defaults.set(data, forKey: "qooViewer.lastActiveBookBookmark")
        #expect(resolveLastBook(fixture)?.path == fixture.alpha.path)
        await LastActiveBookStore.record(url: fixture.beta, records: fixture.records, defaults: fixture.suite.defaults).value
        #expect(fixture.suite.storedDomain["qooViewer.lastActiveBookBookmark"] == nil)
        #expect(resolveLastBook(fixture)?.path == fixture.beta.path)
    }

    @Test("アプリの中での移動に記録のパスが付いていき、付け替えた記録のブックマークで開き直せる")
    func theLastBookFollowsInAppMoves() async throws {
        let fixture = try Fixture("last-book-move")
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        let moved = fixture.temporary.url.appending(path: "gamma", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: fixture.alpha, to: moved)
        // アプリと同じ順: 行のパスの付け替え → 記録の付け替え(AppStores.relocateSettings)。
        fixture.records.rekey(LastActiveBookStore.relocate(
            using: FileSystemChange(relocations: [.init(from: fixture.alpha, to: moved)]), defaults: fixture.suite.defaults))
        #expect(LastActiveBookStore.recordedPath(defaults: fixture.suite.defaults) == moved.path)
        #expect(resolveLastBook(fixture)?.standardizedFileURL.path == moved.standardizedFileURL.path)
    }

    @Test("保存データを持たない本(記録の付け替えが来ない)でも、移動の後に開き直せる(2026-12-13 のレビューの H1)")
    func theLastBookFollowsMovesWithoutARekey() async throws {
        let fixture = try Fixture("last-book-move-alone")
        await LastActiveBookStore.record(url: fixture.alpha, records: fixture.records, defaults: fixture.suite.defaults).value
        let moved = fixture.temporary.url.appending(path: "gamma", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: fixture.alpha, to: moved)
        fixture.records.rekey(LastActiveBookStore.relocate(
            using: FileSystemChange(relocations: [.init(from: fixture.alpha, to: moved)]), defaults: fixture.suite.defaults))
        #expect(LastActiveBookStore.recordedBookmarkData(records: fixture.records, defaults: fixture.suite.defaults) != nil)
        #expect(resolveLastBook(fixture)?.standardizedFileURL.path == moved.standardizedFileURL.path)
    }

    /// 起動時の開き直しと同じ読み方(記録を読んでから解決。テストなのでメインのまま)。
    private func resolveLastBook(_ fixture: Fixture) -> URL? {
        LastActiveBookStore.recordedBookmarkData(records: fixture.records, defaults: fixture.suite.defaults)
            .flatMap { LastActiveBookStore.resolve(bookmarkData: $0) }
    }
}
