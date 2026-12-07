import Foundation
import os
import Testing

@testable import qooViewer

/// 場所を覚えておく 2 つの仕組み。
///
/// - `LastUsedFolderMemory`(Services/): 保存パネルが最後に開いたフォルダ、および「固定の保存先」。
/// - `LastActiveBookStore`(ViewModels/): 「起動時に前回開いていた本を自動的に開く」ための 1 冊。
///
/// 段 7(2026-12-06)から、どちらも**パスだけ**を持ち、次の起動で開く・書き込む権限は同定の記録のブックマークが持つ(書き込み先は
/// 覚えるときに記録へ登録する)。保存されるのがパスであること、記録から場所を求めること、付け替えに付いていくこと、以前の版の
/// ブックマークの移行を固定する。保存先はその場限りの suite(`PreferencesSuite`)と `InMemoryLibrary` の記録の表に向ける。
@MainActor
struct FolderMemoryTests {
    private struct Fixture {
        let temporary: TemporaryDirectory
        let suite: PreferencesSuite
        let alpha: URL
        let beta: URL

        init(_ label: String) throws {
            temporary = try TemporaryDirectory(label)
            suite = PreferencesSuite(label: label)
            alpha = try temporary.directory("alpha")
            beta = try temporary.directory("beta")
        }
    }

    // MARK: - LastUsedFolderMemory

    private func memory(_ fixture: Fixture, key: String = "test.folder") -> LastUsedFolderMemory {
        LastUsedFolderMemory(defaultsKey: key, defaults: fixture.suite.defaults)
    }

    @Test("同じフォルダかの比較は文字列だけで行う(末尾の / と先頭の /private を揃える。実在しないパスでも同じ答え)")
    func samePathComparesStringsOnly() {
        // 2026-09-27 の監査: 以前は standardizedFileURL でパスを stat していた(応答しない共有の上だとメインが止まりえた)。
        #expect(LastUsedFolderMemory.samePath("/nonexistent-root/exports", "/nonexistent-root/exports/"))
        #expect(LastUsedFolderMemory.samePath("/private/var/folders/x", "/var/folders/x"))
        #expect(!LastUsedFolderMemory.samePath("/nonexistent-root/exports", "/nonexistent-root/export"))
    }

    @Test("何も覚えていなければ nil(初回はパネルが OS の既定の場所から始まる)")
    func afreshMemoryIsEmpty() async throws {
        let fixture = try Fixture("folder-memory-empty")
        let library = try InMemoryLibrary(label: "folder-memory-empty")
        defer { library.close() }
        let subject = memory(fixture)
        #expect(await subject.lastFolder(records: library.fileRecords) == nil)
        #expect(subject.lastFolderPath() == nil)
    }

    @Test("書き込み先として覚えたフォルダを、同定の記録から求めて返す(段 7)")
    func aRememberedFolderComesBack() async throws {
        let fixture = try Fixture("folder-memory-round")
        let library = try InMemoryLibrary(label: "folder-memory-round")
        defer { library.close() }
        let subject = memory(fixture)
        #expect(await subject.rememberFolder(fixture.alpha, records: library.fileRecords))
        #expect(await subject.lastFolder(records: library.fileRecords)?.path == fixture.alpha.path)
    }

    @Test("保存されるのはパスだけ。書き込みの許可(ブックマーク)は同定の記録に入る(段 7)")
    func whatIsStoredIsAPathAndTheRecordHoldsTheBookmark() async throws {
        let fixture = try Fixture("folder-memory-bookmark")
        let library = try InMemoryLibrary(label: "folder-memory-bookmark")
        defer { library.close() }
        let subject = memory(fixture, key: "test.bookmarkShape")
        await subject.rememberFolder(fixture.alpha, records: library.fileRecords)

        #expect(fixture.suite.storedDomain["test.bookmarkShape"] == nil)
        #expect(subject.lastFolderPath() == fixture.alpha.path)
        #expect(library.fileRecords.probe(forPath: fixture.alpha.path)?.bookmark != nil)
    }

    @Test("リンクそのものは書き込み先として覚えない(フォルダの設定と同じ確かめ。段 7)")
    func linksAreNotRememberedAsDestinations() async throws {
        let fixture = try Fixture("folder-memory-link")
        let library = try InMemoryLibrary(label: "folder-memory-link")
        defer { library.close() }
        let link = fixture.temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.alpha)
        let subject = memory(fixture)
        #expect(await subject.rememberFolder(link, records: library.fileRecords) == false)
        #expect(subject.lastFolderPath() == nil)
    }

    @Test("Finder で動かした書き込み先は、記録のブックマークで付いていき、付け替えの知らせで用途のパスも今の場所になる(段 7)")
    func aMovedDestinationIsFollowed() async throws {
        let fixture = try Fixture("folder-memory-moved")
        let library = try InMemoryLibrary(label: "folder-memory-moved")
        defer { library.close() }
        let subject = LastUsedFolderMemory.fixedExportFolder(.epub, defaults: fixture.suite.defaults)
        await subject.rememberFolder(fixture.alpha, records: library.fileRecords)
        let moved = fixture.temporary.file("alpha-moved")
        try FileManager.default.moveItem(at: fixture.alpha, to: moved)

        #expect(await subject.lastFolder(records: library.fileRecords).map { MountTable.normalized($0.path) }
            == MountTable.normalized(moved.path))
        // 書き換えたら知らせる(開いたままの環境設定の行が描き直す。2026-12-07 の実機確認)。知らせは自分の保存先の分だけ数える。
        let defaults = fixture.suite.defaults
        let notices = OSAllocatedUnfairLock(initialState: 0)
        let token = NotificationCenter.default.addObserver(
            forName: LastUsedFolderMemory.didRelocate, object: defaults, queue: nil) { _ in notices.withLock { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(token) }
        LastUsedFolderMemory.relocateAll(using: .foundOutsideTheApp([.init(from: fixture.alpha, to: moved)]),
                                         defaults: defaults)
        #expect(subject.lastFolderPath() == MountTable.normalized(moved.path))
        #expect(notices.withLock { $0 } == 1)
        // 何も書き換えない知らせでは届かない。
        LastUsedFolderMemory.relocateAll(using: .foundOutsideTheApp([.init(from: fixture.temporary.file("unrelated"), to: moved)]),
                                         defaults: defaults)
        #expect(notices.withLock { $0 } == 1)
    }

    @Test("前回開いていた本のパスも、付け替えの知らせで今の場所になる(PR #5 のレビュー)")
    func theLastActiveBookFollowsRelocations() {
        let suite = PreferencesSuite(label: "last-active-relocate")
        LastActiveBookStore.record(url: URL(filePath: "/x/shelf/book.cbz"), defaults: suite.defaults)
        LastActiveBookStore.relocate(using: .foundOutsideTheApp([
            .init(from: URL(filePath: "/x/shelf", directoryHint: .isDirectory), to: URL(filePath: "/x/renamed", directoryHint: .isDirectory)),
        ]), defaults: suite.defaults)
        #expect(LastActiveBookStore.recorded(defaults: suite.defaults) == .path("/x/renamed/book.cbz"))
        // 関わらない知らせでは変えない。
        LastActiveBookStore.relocate(using: .foundOutsideTheApp([
            .init(from: URL(filePath: "/y/a.cbz"), to: URL(filePath: "/y/b.cbz")),
        ]), defaults: suite.defaults)
        #expect(LastActiveBookStore.recorded(defaults: suite.defaults) == .path("/x/renamed/book.cbz"))
    }

    @Test("見つからない書き込み先は nil(パネルへ落ちる)")
    func aMissingDestinationIsNil() async throws {
        let fixture = try Fixture("folder-memory-missing")
        let library = try InMemoryLibrary(label: "folder-memory-missing")
        defer { library.close() }
        let subject = memory(fixture)
        await subject.rememberFolder(fixture.alpha, records: library.fileRecords)
        try FileManager.default.removeItem(at: fixture.alpha)
        #expect(await subject.lastFolder(records: library.fileRecords) == nil)
    }

    @Test("以前の版の固定の保存先のブックマークは、起動時の登録へ渡してから消す(段 7)")
    func legacyFixedFolderBookmarksAreHandedOverAndRemoved() async throws {
        let fixture = try Fixture("folder-memory-legacy")
        let defaults = fixture.suite.defaults
        let bookmark = try fixture.alpha.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(bookmark, forKey: "qooViewer.pref.fixedExportFolderBookmark.pdf")
        defaults.set(fixture.alpha.path, forKey: "qooViewer.pref.fixedExportFolderBookmark.pdf.path")
        defaults.set(Data([1]), forKey: "qooViewer.pref.lastEpubExportFolderBookmark")

        #expect(LastUsedFolderMemory.fixedExportFolderPaths(defaults: defaults) == [fixture.alpha.path])
        #expect(LastUsedFolderMemory.legacyFixedExportFolderBookmarks(defaults: defaults) == [fixture.alpha.path: bookmark])
        LastUsedFolderMemory.removeLegacyBookmarks(defaults: defaults)
        #expect(defaults.object(forKey: "qooViewer.pref.fixedExportFolderBookmark.pdf") == nil)
        #expect(defaults.object(forKey: "qooViewer.pref.lastEpubExportFolderBookmark") == nil)
        #expect(defaults.string(forKey: "qooViewer.pref.fixedExportFolderBookmark.pdf.path") == fixture.alpha.path)
    }

    @Test("表示用のパスは別のキーに、ブックマークを解決せずに読めるよう控える")
    func theDisplayPathIsStoredSeparately() async throws {
        let fixture = try Fixture("folder-memory-path")
        let subject = memory(fixture, key: "test.withPath")
        await subject.remember(fixture.alpha)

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
        await subject.remember(fixture.alpha, panelDirectory: fixture.temporary.url)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.temporary.url.path)
        // 前回選んだものと同じ保存先を渡されたときも同じ。
        #expect(subject.folderPanelStartDirectory(current: fixture.alpha)?.path == fixture.temporary.url.path)
    }

    @Test("選んだフォルダの中まで入って決めたなら、その中から始める")
    func theFolderPanelStartsInsideWhenItWasClosedInside() async throws {
        let fixture = try Fixture("folder-memory-panel-inside")
        let subject = memory(fixture)
        await subject.remember(fixture.alpha, panelDirectory: fixture.alpha)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.alpha.path)
    }

    @Test("前回このパネルで選んだものと違う保存先を渡されたら、その親から始める")
    func aDifferentCurrentFolderStartsAtItsParent() async throws {
        let fixture = try Fixture("folder-memory-panel-other")
        let subject = memory(fixture)
        let inner = try fixture.temporary.directory("beta/inner")
        await subject.remember(fixture.alpha, panelDirectory: fixture.alpha)
        #expect(subject.folderPanelStartDirectory(current: inner)?.path == fixture.beta.path)
    }

    @Test("閉じた場所を覚えていない(以前に選んだ・場所を渡さずに覚え直した)なら、選んだフォルダの親から始める")
    func withoutAPanelDirectoryTheParentIsUsed() async throws {
        let fixture = try Fixture("folder-memory-panel-legacy")
        let subject = memory(fixture)
        let inner = try fixture.temporary.directory("alpha/inner")
        await subject.remember(fixture.beta, panelDirectory: fixture.beta)
        // 場所を渡さずに覚え直すと、前の選択のときの場所は残らない。
        await subject.remember(inner)
        #expect(subject.folderPanelStartDirectory()?.path == fixture.alpha.path)
        #expect(memory(fixture, key: "test.nothing").folderPanelStartDirectory() == nil)
    }

    @Test("覚え直すと上書きされる")
    func rememberingAgainReplacesIt() async throws {
        let fixture = try Fixture("folder-memory-replace")
        let library = try InMemoryLibrary(label: "folder-memory-replace")
        defer { library.close() }
        let subject = memory(fixture)
        await subject.rememberFolder(fixture.alpha, records: library.fileRecords)
        await subject.rememberFolder(fixture.beta, records: library.fileRecords)
        #expect(await subject.lastFolder(records: library.fileRecords)?.path == fixture.beta.path)
        #expect(subject.lastFolderPath() == fixture.beta.path)
    }

    @Test("忘れるとキーが全部消える(「初期設定に戻す」がここまで届くように)")
    func forgettingClearsBothKeys() async throws {
        let fixture = try Fixture("folder-memory-forget")
        let subject = memory(fixture, key: "test.forgetting")
        await subject.remember(fixture.alpha, panelDirectory: fixture.temporary.url)
        subject.forget()

        #expect(await subject.lastFolder(records: nil) == nil)
        #expect(subject.lastFolderPath() == nil)
        #expect(fixture.suite.storedDomain["test.forgetting"] == nil)
        #expect(fixture.suite.storedDomain["test.forgetting.path"] == nil)
        #expect(fixture.suite.storedDomain["test.forgetting.panelDirectory"] == nil)
    }

    @Test("用途ごとに別のキーで、お互いに干渉しない")
    func eachPurposeKeepsItsOwnFolder() async throws {
        let fixture = try Fixture("folder-memory-keys")
        let library = try InMemoryLibrary(label: "folder-memory-keys")
        defer { library.close() }
        let records = library.fileRecords
        let epub = memory(fixture, key: "test.epub")
        let pdf = memory(fixture, key: "test.pdf")
        await epub.rememberFolder(fixture.alpha, records: records)
        await pdf.rememberFolder(fixture.beta, records: records)

        #expect(await epub.lastFolder(records: records)?.path == fixture.alpha.path)
        #expect(await pdf.lastFolder(records: records)?.path == fixture.beta.path)
        epub.forget()
        #expect(await epub.lastFolder(records: records) == nil)
        #expect(await pdf.lastFolder(records: records)?.path == fixture.beta.path)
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

    // MARK: - LastActiveBookStore(段 7 からパスだけ)

    @Test("何も記録していなければ nil(前回ウェルカム画面なら次回もウェルカム画面)")
    func noRecordedBookIsNil() async throws {
        let fixture = try Fixture("last-book-empty")
        #expect(LastActiveBookStore.recorded(defaults: fixture.suite.defaults) == nil)
    }

    @Test("記録はパスだけ。記録し直すと上書きされ、以前の版のブックマークは消える")
    func theRecordIsAPath() async throws {
        let fixture = try Fixture("last-book-path")
        let defaults = fixture.suite.defaults
        defaults.set(Data([1]), forKey: "qooViewer.lastActiveBookBookmark")
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .legacyBookmark(Data([1])))

        LastActiveBookStore.record(url: fixture.alpha, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .path(fixture.alpha.path))
        #expect(defaults.object(forKey: "qooViewer.lastActiveBookBookmark") == nil)
        LastActiveBookStore.record(url: fixture.beta, defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == .path(fixture.beta.path))
    }

    @Test("消すと記録も以前の版のブックマークも無くなる(ウェルカム画面へ戻ったときに呼ぶ)")
    func clearingRemovesEverything() async throws {
        let fixture = try Fixture("last-book-clear")
        let defaults = fixture.suite.defaults
        LastActiveBookStore.record(url: fixture.alpha, defaults: defaults)
        defaults.set(Data([1]), forKey: "qooViewer.lastActiveBookBookmark")
        LastActiveBookStore.clear(defaults: defaults)
        #expect(LastActiveBookStore.recorded(defaults: defaults) == nil)
    }

    @Test("起動時の場所は同定の記録から: 動いた本は付いていき、ゴミ箱の中・消えた本は開かない(段 7)")
    func theLaunchLocationComesFromTheIdentityRecord() async throws {
        let fixture = try Fixture("last-book-locate")
        let library = try InMemoryLibrary(label: "last-book-locate")
        defer { library.close() }
        let book = fixture.temporary.file("book.cbz")
        try Data().write(to: book)
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(book, makesBookmark: true) { return facts }
            return nil
        }
        library.fileRecords.register(try #require(facts))
        let material = StoredBookLocator.material(forRecordedPath: book.path, records: library.fileRecords)
        let moved = fixture.temporary.file("moved.cbz")
        try FileManager.default.moveItem(at: book, to: moved)
        let found = await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) }
        guard case .found(let url) = found else { Issue.record("動いた本が見つからない: \(found)"); return }
        #expect(MountTable.normalized(url.path) == MountTable.normalized(moved.path))

        try FileManager.default.createDirectory(at: fixture.temporary.file(".Trash"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: moved, to: fixture.temporary.file(".Trash/moved.cbz"))
        #expect(await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) } == .inTrash)
        try FileManager.default.removeItem(at: fixture.temporary.file(".Trash/moved.cbz"))
        #expect(await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) } == .missing)
    }

    @Test("以前の版の記録(ブックマーク)は、消えていれば nil(存在しない本を復元しようとしない)")
    func aLegacyRecordOfADeletedBookIsNil() async throws {
        let fixture = try Fixture("last-book-legacy-deleted")
        let data = try fixture.alpha.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #expect(LastActiveBookStore.resolve(bookmarkData: data)?.path == fixture.alpha.path)
        try FileManager.default.removeItem(at: fixture.alpha)
        #expect(LastActiveBookStore.resolve(bookmarkData: data) == nil)
    }
}
