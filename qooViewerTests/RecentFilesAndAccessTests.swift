import Combine
import Foundation
import Testing

@testable import qooViewer

/// 「最近開いたファイル」(ViewModels/RecentFilesStore.swift)と、フォルダのアクセス権
/// (ViewModels/FolderAccessStore.swift)。
///
/// 設定はその場限りの suite へ向ける。履歴の行とブックマークはその場限りのストアの行の窓口(`TestItemRecords`。2026-12-16、DB 段 11
/// から履歴の行も窓口の表)。
@MainActor
struct RecentFilesAndAccessTests {

    // MARK: - 最近開いたファイル

    @Test("記録は新しい順に並び、同じパスは重複しない")
    func historyKeepsTheNewestFirstWithoutDuplicates() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)

        let first = temporary.file("first.cbz")
        let second = temporary.file("second.cbz")
        try Data().write(to: first)
        try Data().write(to: second)

        await store.recordInBackground(url: first).value
        await store.recordInBackground(url: second).value
        #expect(store.entries.map(\.path) == [second.path, first.path])

        // 同じ本をもう一度開いたら、増やさずに先頭へ持ち上げる。
        await store.recordInBackground(url: first).value
        #expect(store.entries.map(\.path) == [first.path, second.path])
    }

    @Test("保持件数を超えたぶんは古い順に落ちる")
    func historyIsCappedAtTheConfiguredLimit() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        // 件数の上限は環境設定の値を UserDefaults から直接読む(このストアは AppPreferences を
        // 参照しない)。同じ suite に書いておけば効く。
        suite.defaults.set(10.0, forKey: AppPreferences.recentFilesLimitDefaultsKey)
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)

        for index in 1...12 {
            let url = temporary.file(String(format: "book%02d.cbz", index))
            try Data().write(to: url)
            await store.recordInBackground(url: url).value
        }

        #expect(store.entries.count == 10)
        #expect(store.entries.first?.path == temporary.file("book12.cbz").path)
        #expect(store.entries.contains { $0.path.hasSuffix("book01.cbz") } == false)
    }

    /// 2026-12-13(窓口 C): 以前は UserDefaults に新旧 2 つの形式でブックマークの写しを書いていた。2026-12-16(段 11)から並びとパスも
    /// 行の窓口の表で、UserDefaults には何も書かない。
    @Test("記録したブックマークは項目の記録に置き、並びとパスは履歴の表に書く(UserDefaults には書かない)")
    func recordingKeepsTheBookmarkInTheItemRecord() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let url = temporary.file("book.cbz")
        try Data().write(to: url)

        await store.recordInBackground(url: url).value

        #expect(suite.storedDomain["recentBookEntries"] == nil)
        #expect(suite.storedDomain["recentBookBookmarks"] == nil)
        #expect(records.records.all(RecentBookRow.self).map(\.row.bookID) == [url.path])
        #expect(records.anchorsNow(for: [url.path])[url.path]?.bookmarkData != nil)
        // 記録の共通の手順(`BookRowAnchors.probeRequiringBookmark`)で、ファイル番号もいっしょに控える(2026-12-13)。
        #expect(records.anchorsNow(for: [url.path])[url.path]?.fileNodeIdentifier != nil)
        let opened = try await store.resolveForOpening(try #require(store.entries.first)).get()
        #expect(opened.standardizedFileURL.path == url.standardizedFileURL.path)
    }

    /// 2026-12-16(段 11): 以前は起動の準備(`adoptLegacyBookmarks`)が UserDefaults の行のブックマークを記録へ移し、行は UserDefaults に
    /// 残していた。今は行ごと履歴の表へ移し、元の鍵を消す。パスの無い行(v1.20 より前の形の名残)は移さない(計画の表 2 の 2)。
    @Test("以前の履歴は起動の移し替えで表へ移る: 記録が持っていればそちらのブックマークを残し、パスの無い行は移さず、元の鍵は消える")
    func historyMovesIntoRowsOnce() async throws {
        let suite = PreferencesSuite(label: "recent-adopt")
        let temporary = try TemporaryDirectory("recent-adopt")
        let records = try TestItemRecords.make()
        let first = temporary.file("first.cbz")
        let second = try temporary.directory("second")
        try Data().write(to: first)
        let firstBookmark = try first.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        // second は本の保存データの側で新しいブックマークを持っている(それを残す)。
        let newer = Data([0x0A, 0x0B])
        records.register(second.path, anchors: BookRowAnchors(bookmarkData: newer), owner: .layout)
        struct Stored: Codable { let bookmark: Data; let path: String; let isDirectory: Bool }
        let stored = [Stored(bookmark: firstBookmark, path: first.path, isDirectory: false),
                      Stored(bookmark: Data([0x01]), path: second.path, isDirectory: true),
                      Stored(bookmark: Data([0x02]), path: "", isDirectory: false)]
        suite.defaults.set(try JSONEncoder().encode(stored), forKey: "recentBookEntries")
        suite.defaults.set([Data([0x03])], forKey: "recentBookBookmarks")

        BookListMigration.migrateIfNeeded(records: records.records, settings: suite.defaults)
        let store = RecentFilesStore(defaults: suite.defaults, records: records)

        #expect(store.entries.map(\.path) == [first.path, second.path])
        #expect(store.entries.map(\.isDirectory) == [false, true])
        #expect(records.anchorsNow(for: [first.path])[first.path]?.bookmarkData == firstBookmark)
        #expect(records.anchorsNow(for: [second.path])[second.path]?.bookmarkData == newer)
        #expect(suite.storedDomain["recentBookEntries"] == nil)
        #expect(suite.storedDomain["recentBookBookmarks"] == nil)
        #expect(records.recordForTesting(first.path)?.owners.contains(",history,") == true)

        // 表に行があれば移さない(2 回目の起動。元の鍵は消す)。
        suite.defaults.set(try JSONEncoder().encode([Stored(bookmark: Data([0x04]), path: "/架空/別の本.cbz", isDirectory: false)]),
                           forKey: "recentBookEntries")
        BookListMigration.migrateIfNeeded(records: records.records, settings: suite.defaults)
        #expect(records.records.all(RecentBookRow.self).count == 2)
        #expect(suite.storedDomain["recentBookEntries"] == nil)
    }

    @Test("アプリの中での移動に行のパスが付いていき、付け替えた記録のブックマークで開ける")
    func historyFollowsInAppMoves() async throws {
        let suite = PreferencesSuite(label: "recent-move")
        let temporary = try TemporaryDirectory("recent-move")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let book = temporary.file("book.cbz")
        let moved = temporary.file("moved.cbz")
        try Data().write(to: book)
        await store.recordInBackground(url: book).value
        try FileManager.default.moveItem(at: book, to: moved)
        // アプリと同じ口: 付け替えの役が履歴の行と記録を同じ計画で動かし、知らせで一覧が作り直される(段 11)。
        await Self.relocator(records).apply(FileSystemChange(relocations: [.init(from: book, to: moved)])).value

        #expect(store.entries.map(\.path) == [moved.path])
        let opened = try await store.resolveForOpening(try #require(store.entries.first)).get()
        #expect(opened.standardizedFileURL.path == moved.standardizedFileURL.path)
    }

    /// 段 11 から、付け替えの役は履歴の行のある本も知っている本に数える(以前は履歴が自分で付け替え、記録を写していた)。
    @Test("保存データを持たない本の履歴も、移動の後に開ける(2026-12-13 のレビューの H1)")
    func historyFollowsMovesWithoutARekey() async throws {
        let suite = PreferencesSuite(label: "recent-move-alone")
        let temporary = try TemporaryDirectory("recent-move-alone")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let book = temporary.file("book.cbz")
        let moved = temporary.file("moved.cbz")
        try Data().write(to: book)
        await store.recordInBackground(url: book).value
        try FileManager.default.moveItem(at: book, to: moved)
        await Self.relocator(records).apply(FileSystemChange(relocations: [.init(from: book, to: moved)])).value

        let opened = try await store.resolveForOpening(try #require(store.entries.first)).get()
        #expect(opened.standardizedFileURL.path == moved.standardizedFileURL.path)
        #expect(store.entries.map(\.path) == [moved.path])
    }

    @Test("記録にブックマークが無い履歴の行は、記録したパスで開く(裏の確かめと同じ材料。2026-12-13 のレビューの H1b)")
    func historyWithoutABookmarkOpensByPath() async throws {
        let suite = PreferencesSuite(label: "recent-no-bookmark")
        let temporary = try TemporaryDirectory("recent-no-bookmark")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let book = temporary.file("book.cbz")
        try Data().write(to: book)
        await store.recordInBackground(url: book).value
        // 記録だけが失われた状態(履歴の行は残る)。
        records.keep([], owner: .history)
        #expect(records.anchorsNow(for: [book.path])[book.path] == nil)

        let opened = try await store.resolveForOpening(try #require(store.entries.first)).get()
        #expect(opened.standardizedFileURL.path == book.standardizedFileURL.path)
        #expect(store.entries.map(\.path) == [book.path])
    }

    @Test("ブックマークが使えなくても、記録したパスに在る本は開け、掃除でも行が残る(別の Mac へ移した・バックアップから戻した後)")
    func aBookWithAnUnusableBookmarkOpensFromItsPath() async throws {
        let suite = PreferencesSuite(label: "recent-unusable-bookmark")
        let temporary = try TemporaryDirectory("recent-unusable-bookmark")
        let book = temporary.file("book.cbz")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: book)
        let broken = Data([0xFF, 0x00, 0x01])
        let records = try TestItemRecords.make()
        Self.seedHistory(records, [(book.path, broken), (gone.path, broken)])
        let store = RecentFilesStore(defaults: suite.defaults, records: records)

        let entry = RecentFilesStore.Entry(path: book.path, isDirectory: false)
        let opened = try await store.resolveForOpening(entry).get()
        #expect(opened.standardizedFileURL.path == book.standardizedFileURL.path)

        // 使えないブックマークの本は、記録したパスにも無くても行が残る(消したのかどうか分からない。2026-12-27)。終わりは、消えたと分かる本の
        // 行が落ちたことで待つ。
        let removed = temporary.file("removed.cbz")
        try Data().write(to: removed)
        await store.recordInBackground(url: removed).value
        try FileManager.default.removeItem(at: removed)
        store.scheduleRefresh()
        _ = await eventuallyHere { !store.entries.contains(where: { $0.path == removed.path }) }
        #expect(store.entries.map(\.path) == [book.path, gone.path])
    }

    @Test("「すべて削除」で表の行が消える")
    func removeAllClearsStoredRows() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let book = temporary.file("book.cbz")
        try Data().write(to: book)
        await store.recordInBackground(url: book).value

        store.removeAll()

        #expect(store.entries.isEmpty)
        #expect(records.records.all(RecentBookRow.self).isEmpty)
    }

    @Test("繋がっていないボリュームの本は、確かめ直しで消さない(消えたファイルは消す。2026-09-22 の監査)")
    func revalidationKeepsBooksOnUnmountedVolumes() async throws {
        let suite = PreferencesSuite(label: "recent-unmounted")
        let temporary = try TemporaryDirectory("recent-unmounted")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: gone)
        let bookmark = try gone.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.removeItem(at: gone)
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/book.cbz"
        let records = try TestItemRecords.make()
        Self.seedHistory(records, [(offline, Data([0x01])), (gone.path, bookmark)])
        let store = RecentFilesStore(defaults: suite.defaults, records: records)

        store.scheduleRefresh()
        // 消えたファイルが落ちたら確かめ直しは済んでいる(待ち合わせの口が無いので、結果で待つ)。
        _ = await eventuallyHere { !store.entries.contains(where: { $0.path == gone.path }) }
        #expect(store.entries.map(\.path) == [offline])
    }

    /// 2026-10-04 の監査 SP-7 = M-4・H-6。以前は nil だけを返し、4 つの入口がどれも黙っていた。
    @Test("履歴の項目を開けないときは理由を返す: 繋がっていないボリュームは行を残し、消えた本は行を取り除く")
    func resolvingForOpeningReportsWhyItFailed() async throws {
        let suite = PreferencesSuite(label: "recent-open-failure")
        let temporary = try TemporaryDirectory("recent-open-failure")
        let present = temporary.file("present.cbz")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: present)
        try Data().write(to: gone)
        let goneBookmark = try gone.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.removeItem(at: gone)
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/book.cbz"
        let records = try TestItemRecords.make()
        Self.seedHistory(records, [(offline, Data([0x01])), (gone.path, goneBookmark)])
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        await store.recordInBackground(url: present).value
        try #require(store.entries.contains { $0.path == offline })

        let offlineEntry = try #require(store.entries.first { $0.path == offline })
        #expect(await store.resolveForOpening(offlineEntry) == .failure(.volumeNotConnected))
        #expect(store.entries.contains { $0.path == offline }, "繋がっていないボリュームの行を消した")

        let goneEntry = RecentFilesStore.Entry(path: gone.path, isDirectory: false)
        #expect(await store.resolveForOpening(goneEntry) == .failure(.missing))
        #expect(!store.entries.contains { $0.path == gone.path })

        let presentEntry = try #require(store.entries.first { $0.path == present.path })
        let resolved = try await store.resolveForOpening(presentEntry).get()
        #expect(resolved.standardizedFileURL.path == present.standardizedFileURL.path)

        // 知らせは理由ごとの文で、名前を含む。
        // 解決はメインの外(FileSystem)で、開けたら閉包を呼ぶ形(2026-10-04 の監査 §2-4)。開けなければ閉包は呼ばない。
        let window = AppState(usesPageListCache: false)
        var opened: [URL] = []
        await store.resolveForOpening(offlineEntry, reportingTo: window, replacesBook: false) { url, _ in opened.append(url) }.value
        #expect(opened.isEmpty)
        #expect(window.viewerNotice?.message.contains(offlineEntry.displayName) == true)
    }

    /// 2026-10-04 のレビューの R8a-3。以前は確かめの中で行を取り除いていたので、待つ間に別の本を開くと(`stillWanted` が false)、
    /// 消えた本の行だけが知らせなしで一覧から消えた。
    @Test("待つ間に別の本を頼んで結果を捨てるときは、消えた本の行も取り除かない(取り除くのは知らせるときだけ)")
    func aDroppedResolutionKeepsTheRowOfAMissingBook() async throws {
        let suite = PreferencesSuite(label: "recent-open-dropped")
        let temporary = try TemporaryDirectory("recent-open-dropped")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: gone)
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        await store.recordInBackground(url: gone).value
        let entry = try #require(store.entries.first { $0.path == gone.path })
        try FileManager.default.removeItem(at: gone)

        let window = AppState(usesPageListCache: false)
        var opened: [URL] = []
        let dropped = store.resolveForOpening(entry, reportingTo: window, replacesBook: true) { url, _ in opened.append(url) }
        _ = window.opening.beginOpenIntent()
        await dropped.value
        #expect(window.viewerNotice == nil)
        #expect(store.entries.contains { $0.path == gone.path }, "知らせずに行を取り除いた")

        // まだ頼まれているなら、取り除いて知らせる(段 6 の「押したら消えた」を戻さない)。
        await store.resolveForOpening(entry, reportingTo: window, replacesBook: true) { url, _ in opened.append(url) }.value
        #expect(opened.isEmpty)
        #expect(window.viewerNotice != nil)
        #expect(!store.entries.contains { $0.path == gone.path })
    }

    /// 履歴の行を並びのとおり(先頭が新しい)に置き、ブックマークを記録へ(以前のテストは UserDefaults に JSON で置いていた)。
    private static func seedHistory(_ records: ItemRecords, _ entries: [(path: String, bookmark: Data)]) {
        for (offset, entry) in entries.enumerated() {
            records.records.insert(
                RecentBookRow(bookID: entry.path, openedAt: Date(timeIntervalSinceNow: -Double(offset)), isDirectory: false),
                anchors: BookRowAnchors(bookmarkData: entry.bookmark))
        }
    }

    /// 履歴だけを持つ付け替えの役(4 つのストアは無し。読書位置と記録は窓口が動かす)。
    private static func relocator(_ records: ItemRecords) -> BookRecordRelocator {
        BookRecordRelocator(bookmarkStore: nil, layoutStore: nil, metadataStore: nil, collectionStore: nil, records: records.records)
    }

    /// 段 11 で並びが開いた時刻になっても、取り消しは消す前の位置へ戻す(段 11 より前と同じ。2026-12-16 の照合の指摘 1)。
    @Test("削除の取り消しは、消した後に別の本を開いていても消す前の位置へ戻す")
    func restoringPutsTheRowBackAtItsFormerPosition() async throws {
        let suite = PreferencesSuite(label: "recent-restore")
        let temporary = try TemporaryDirectory("recent-restore")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let books = try ["c", "b", "a", "d"].map { name in
            let url = temporary.file("\(name).cbz")
            try Data().write(to: url)
            return url
        }
        for url in books.prefix(3) { await store.recordInBackground(url: url).value }
        #expect(store.entries.map(\.path) == [books[2].path, books[1].path, books[0].path])

        let removing = try #require(store.entries.first { $0.path == books[1].path })
        let record = try #require(store.removeRecording([removing]))
        await store.recordInBackground(url: books[3]).value
        store.restore(record)

        #expect(store.entries.map(\.path) == [books[3].path, books[1].path, books[2].path, books[0].path])
    }

    @Test("1件だけの削除は、保存済みのデータからも消える")
    func removingOneEntryClearsItFromStorage() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let records = try TestItemRecords.make()
        let store = RecentFilesStore(defaults: suite.defaults, records: records)
        let keep = temporary.file("keep.cbz")
        let drop = temporary.file("drop.cbz")
        try Data().write(to: keep)
        try Data().write(to: drop)
        await store.recordInBackground(url: keep).value
        await store.recordInBackground(url: drop).value

        let target = try #require(store.entries.first { $0.path == drop.path })
        store.remove(target)

        #expect(store.entries.map(\.path) == [keep.path])
        #expect(RecentFilesStore(defaults: suite.defaults, records: records).entries.map(\.path) == [keep.path])
    }

    // MARK: - フォルダのアクセス権

    @Test("許可したフォルダの名前をアプリの中で変えると、新しいパスも許可の中と答える(2026-09-22 の監査)")
    func grantedFoldersFollowInAppRenames() async throws {
        let suite = PreferencesSuite(label: "access-rename")
        let temporary = try TemporaryDirectory("access-rename")
        let folder = try temporary.directory("granted")
        let store = FolderAccessStore(defaults: suite.defaults)
        #expect(await store.add(url: folder))
        let renamed = temporary.file("granted-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)
        #expect(!store.isPathCovered(renamed.appendingPathComponent("book.cbz")))

        store.handleFileSystemChange(FileSystemChange(relocations: [.init(from: folder, to: renamed)]))
        // 動いたフォルダは裏で解決し直す(ローカルのものも。計画 fs-commonization の段 3)。
        await store.waitForPendingResolutions()

        #expect(store.isPathCovered(renamed.appendingPathComponent("book.cbz")))
    }

    @Test("裏の解決を待つ間に許可が読み直されても、読み直した分が済むまで待つ", arguments: [false, true])
    func waitingForResolutionsCoversAReload(onlyCovering: Bool) async throws {
        let suite = PreferencesSuite(label: "access-reload")
        let temporary = try TemporaryDirectory("access-reload")
        let store = FolderAccessStore(defaults: suite.defaults)
        var moves: [FileSystemChange] = []
        for name in ["first", "second"] {
            let folder = try temporary.directory(name)
            #expect(await store.add(url: folder))
            let renamed = temporary.file(name + "-renamed")
            try FileManager.default.moveItem(at: folder, to: renamed)
            moves.append(FileSystemChange(relocations: [.init(from: folder, to: renamed)]))
        }
        let book = temporary.file("first-renamed").appendingPathComponent("book.cbz")

        store.handleFileSystemChange(moves[0])
        var hasStarted = false
        let waiting = Task {
            hasStarted = true
            // 解決の前の鍵は、記録した(名前を変える前の)パス。
            if onlyCovering {
                await store.waitForPendingResolutions(covering: temporary.file("first").appendingPathComponent("book.cbz"))
            } else {
                await store.waitForPendingResolutions()
            }
        }
        while !hasStarted { await Task.yield() }  // 待ち: 最初の待ちに入った直後を捉える(eventuallyHere の間隔では、その待ちが終わってしまう)
        store.handleFileSystemChange(moves[1])
        await waiting.value

        #expect(store.isPathCovered(book))
    }

    @Test("許可を足すフォルダが応答しなくなったら、見切って足さずに戻る")
    func addingAFolderThatStopsGivesUp() async throws {
        let suite = PreferencesSuite(label: "access-stalled")
        let temporary = try TemporaryDirectory("access-stalled")
        let folder = try temporary.directory("stalled")
        let store = FolderAccessStore(defaults: suite.defaults)
        let stall = StallTesting(holding: folder)
        defer { stall.release() }
        var isAdded: Bool?
        Task { isAdded = await FileSystem.$stalling.withValue(stall) { await store.add(url: folder) } }
        #expect(await eventuallyHere {
            stall.passStallLimitOfHeldReads()
            return isAdded != nil
        })
        #expect(isAdded == false)
        #expect(store.entries.isEmpty)
    }

    @Test("許可したフォルダは保存され、開き直しても残る")
    func grantedFoldersArePersisted() async throws {
        let suite = PreferencesSuite(label: "access")
        let temporary = try TemporaryDirectory("access")
        let folder = try temporary.directory("granted")
        let store = FolderAccessStore(defaults: suite.defaults)

        #expect(await store.add(url: folder))
        #expect(store.entries.map(\.url.path) == [folder.path])
        #expect(suite.storedDomain[FolderAccessStore.defaultsKey] != nil)

        let reopened = FolderAccessStore(defaults: suite.defaults)
        // 起動時(作った直後)の解決は裏で走る(2026-09-27、表示の切り替えの監査の 11。FolderAccessStore.reloadInBackground)。
        await reopened.waitForPendingResolutions()
        #expect(reopened.entries.map(\.url.path) == [folder.path])

        let entry = try #require(reopened.entries.first)
        reopened.remove(entry)
        #expect(reopened.entries.isEmpty)
    }

    @Test("ローカルの許可も起動時はメインの外で解決し、開けたら accessGained を送る(計画 fs-commonization の表 2 の 15)")
    func localGrantsResolveOffMainAtLaunch() async throws {
        let suite = PreferencesSuite(label: "access-local-launch")
        let temporary = try TemporaryDirectory("access-local-launch")
        let folder = try temporary.directory("granted")
        #expect(await FolderAccessStore(defaults: suite.defaults).add(url: folder))

        let reopened = FolderAccessStore(defaults: suite.defaults)
        var gained = 0
        let subscription = reopened.accessGained.sink { gained += 1 }
        defer { subscription.cancel() }
        // 作った直後(同じメインの周回)は、まだ開いていない(以前はローカルの許可をここでメインで解決していた)。
        #expect(reopened.entries.isEmpty)
        #expect(reopened.grants.map(\.status) == [.resolving])
        #expect(!reopened.isPathCovered(folder.appendingPathComponent("book.cbz")))

        await reopened.waitForPendingResolutions(covering: folder.appendingPathComponent("book.cbz"))
        #expect(reopened.isPathCovered(folder.appendingPathComponent("book.cbz")))
        #expect(gained == 1)
    }

    @Test("環境設定の一覧には、解決できない許可も状態つきで出て、取り消せる(2026-10-04 の監査 ST-3)")
    func unresolvableGrantsAreListedAndRemovable() async throws {
        let suite = PreferencesSuite(label: "access-grants")
        let temporary = try TemporaryDirectory("access-grants")
        let kept = try temporary.directory("kept")
        let gone = try temporary.directory("gone")
        let store = FolderAccessStore(defaults: suite.defaults)
        #expect(await store.add(url: kept))
        #expect(await store.add(url: gone))
        try FileManager.default.removeItem(at: gone)

        // 開き直す(起動)と、消えたフォルダは開けない。以前は一覧からも消え、取り消す手段が無かった。
        let reopened = FolderAccessStore(defaults: suite.defaults)
        await reopened.waitForPendingResolutions()
        #expect(reopened.entries.map(\.url.path) == [kept.path])
        #expect(reopened.grants.count == 2)
        let unresolved = try #require(reopened.grants.first { $0.status != .active })
        #expect(unresolved.status == .unresolvable)
        #expect(unresolved.entry == nil)
        #expect(reopened.grants.first { $0.status == .active }?.entry?.url.path == kept.path)

        reopened.remove(unresolved)
        #expect(reopened.grants.map(\.status) == [.active])
        #expect(reopened.entries.map(\.url.path) == [kept.path])
        #expect(FolderAccessStore(defaults: suite.defaults).grants.count == 1)
    }

    @Test("許可を足しても、ほかの許可(解決できないものも)は記録したパスで比べて残す(ST-16)")
    func addingAGrantKeepsUnrelatedGrants() async throws {
        let suite = PreferencesSuite(label: "access-add")
        let temporary = try TemporaryDirectory("access-add")
        let gone = try temporary.directory("gone")
        let other = try temporary.directory("other")
        let store = FolderAccessStore(defaults: suite.defaults)
        #expect(await store.add(url: gone))
        try FileManager.default.removeItem(at: gone)

        #expect(await store.add(url: other))
        #expect(store.isPathCovered(other.appendingPathComponent("book.cbz")))
        #expect(store.grants.count == 2)
    }

    @Test("許可したフォルダを動かした後で元の親を許可しても、動いた先の許可は残る(開いた今の場所で比べる。2026-10-04 のレビューの R8a-FA)")
    func addingTheOldParentOfAMovedGrantKeepsIt() async throws {
        let suite = PreferencesSuite(label: "access-moved")
        let temporary = try TemporaryDirectory("access-moved")
        let oldParent = try temporary.directory("old-parent")
        let newParent = try temporary.directory("new-parent")
        let folder = try temporary.directory("old-parent/granted")
        let store = FolderAccessStore(defaults: suite.defaults)
        #expect(await store.add(url: folder))
        let moved = newParent.appendingPathComponent("granted", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: moved)
        // アプリの中で移した(ブックマークは移動を追うので、開き直した許可は動いた先を開く。記録したパスは元のまま)。
        store.handleFileSystemChange(FileSystemChange(relocations: [.init(from: folder, to: moved)]))
        await store.waitForPendingResolutions()
        #expect(store.isPathCovered(moved.appendingPathComponent("book.cbz")))

        #expect(await store.add(url: oldParent))
        #expect(store.isPathCovered(moved.appendingPathComponent("book.cbz")), "動いた先の許可が「元の親の配下」として消えた")
        #expect(store.grants.count == 2)
        #expect(FolderAccessStore(defaults: suite.defaults).grants.count == 2)
    }

    @Test("既に許可済みのフォルダの配下は、重ねて許可しない")
    func aDescendantOfAGrantedFolderIsNotAddedAgain() async throws {
        let suite = PreferencesSuite(label: "access")
        let temporary = try TemporaryDirectory("access")
        let parent = try temporary.directory("parent")
        let child = try temporary.directory("parent/child")
        let store = FolderAccessStore(defaults: suite.defaults)

        #expect(await store.add(url: parent))
        // サンドボックスのアクセス許可は配下すべてに及ぶので、追加の処理は要らない。
        #expect(await store.add(url: child))
        #expect(store.entries.map(\.url.path) == [parent.path])
        // **実在しないファイル**で確かめる ―― この判定は「見つからない本」に対しても行われる。
        // `standardizedFileURL` は先頭の `/private` を実在するときだけ外すため、ここを実在する
        // ファイルにすると、両側とも同じ形に揃ってしまい食い違いを見逃す
        // (2026-09-06、作業フォルダが `/private/var/…` になる CI で実際に落ちた)。
        #expect(store.isPathCovered(child.appendingPathComponent("book.cbz")))
    }

    @Test("新しく許可したフォルダの配下にあたる既存の許可は、冗長なので取り除く")
    func grantingAnAncestorRemovesTheRedundantChildren() async throws {
        let suite = PreferencesSuite(label: "access")
        let temporary = try TemporaryDirectory("access")
        let parent = try temporary.directory("parent")
        let child = try temporary.directory("parent/child")
        let store = FolderAccessStore(defaults: suite.defaults)

        #expect(await store.add(url: child))
        #expect(await store.add(url: parent))
        #expect(store.entries.map(\.url.path) == [parent.path])
    }

    @Test("配下かどうかは、パスの区切りの単位で比べる")
    func coverageIsComparedComponentWise() async throws {
        let suite = PreferencesSuite(label: "access")
        let temporary = try TemporaryDirectory("access")
        let granted = try temporary.directory("cover")
        let sibling = try temporary.directory("coverage")
        let store = FolderAccessStore(defaults: suite.defaults)

        #expect(await store.add(url: granted))
        // 単純な前方一致だと "…/cover" が "…/coverage" にも一致してしまう。
        // ここも実在しないファイルで確かめる(上のテストのコメント参照)。
        #expect(store.isPathCovered(granted.appendingPathComponent("book.cbz")))
        #expect(store.isPathCovered(sibling.appendingPathComponent("book.cbz")) == false)
        // フォルダ自身も「配下」に含む(改めて許可し直す必要は無い)。
        #expect(store.isPathCovered(granted))
    }
}
