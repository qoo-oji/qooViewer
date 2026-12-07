import Foundation
import Testing

@testable import qooViewer

/// 「最近開いたファイル」(ViewModels/RecentFilesStore.swift)と、フォルダのアクセス権
/// (ViewModels/FolderAccessStore.swift)。
///
/// どちらも保存先が `UserDefaults` で、`init(defaults:)` でその場限りの suite へ向ける。
@MainActor
struct RecentFilesAndAccessTests {

    // MARK: - 最近開いたファイル

    @Test("記録は新しい順に並び、同じパスは重複しない")
    func historyKeepsTheNewestFirstWithoutDuplicates() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let store = RecentFilesStore(defaults: suite.defaults)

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
        let store = RecentFilesStore(defaults: suite.defaults)

        for index in 1...12 {
            let url = temporary.file(String(format: "book%02d.cbz", index))
            try Data().write(to: url)
            await store.recordInBackground(url: url).value
        }

        #expect(store.entries.count == 10)
        #expect(store.entries.first?.path == temporary.file("book12.cbz").path)
        #expect(store.entries.contains { $0.path.hasSuffix("book01.cbz") } == false)
    }

    @Test("記録はパスと種類だけ。旧形式(ブックマークの配列)は書かない(段 7)")
    func recordingWritesPathsOnly() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let store = RecentFilesStore(defaults: suite.defaults)
        let url = temporary.file("book.cbz")
        try Data().write(to: url)

        await store.recordInBackground(url: url).value

        let data = try #require(suite.storedDomain["recentBookEntries"] as? Data)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"path\""))
        #expect(!json.contains("bookmark"))
        #expect(suite.storedDomain["recentBookBookmarks"] == nil)
    }

    @Test("以前の版の行のブックマークは、起動時に同定の記録へ写して行と旧形式から消す(段 7)")
    func legacyBookmarksMoveIntoTheIdentityRecords() async throws {
        let suite = PreferencesSuite(label: "recent-legacy")
        let temporary = try TemporaryDirectory("recent-legacy")
        let library = try InMemoryLibrary(label: "recent-legacy")
        defer { library.close() }
        let book = temporary.file("book.cbz")
        try Data().write(to: book)
        let bookmark = try book.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        struct Stored: Codable { let bookmark: Data; let path: String; let isDirectory: Bool }
        suite.defaults.set(try JSONEncoder().encode([Stored(bookmark: bookmark, path: book.path, isDirectory: false)]),
                           forKey: "recentBookEntries")
        suite.defaults.set([bookmark], forKey: "recentBookBookmarks")
        let store = RecentFilesStore(defaults: suite.defaults)
        store.attach(fileRecords: library.fileRecords)

        store.adoptLegacyBookmarks()

        #expect(library.fileRecords.probe(forPath: book.path)?.bookmark == bookmark)
        #expect(store.entries.map(\.path) == [book.path])
        #expect(suite.storedDomain["recentBookBookmarks"] == nil)
        let json = try #require((suite.storedDomain["recentBookEntries"] as? Data).flatMap { String(data: $0, encoding: .utf8) })
        #expect(!json.contains("bookmark"))
    }

    @Test("一覧が空でも、保存済みの履歴は「すべて削除」で消える")
    func removeAllClearsStoredDataEvenWhenTheListLooksEmpty() async throws {
        let suite = PreferencesSuite(label: "recent")
        // 旧形式(ブックマークの配列)だけがある状態。移行直後はパスが未解決なので、
        // 表示用の一覧には出てこない。
        suite.defaults.set([Data([0x01, 0x02])], forKey: "recentBookBookmarks")
        let store = RecentFilesStore(defaults: suite.defaults)
        #expect(store.entries.isEmpty)

        store.removeAll()

        // 一覧の空を見て打ち切ると、「消したはずの履歴が次回起動で復活する」。
        #expect(suite.storedDomain["recentBookBookmarks"] == nil)
        #expect(suite.storedDomain["recentBookEntries"] == nil)
    }

    @Test("判定の答えで行を落とす: 見つからない・ゴミ箱の中は落とし、未接続・確かめられない・記録の無い行は残す(段 7)")
    func theSharedJudgementPrunesRows() async throws {
        let suite = PreferencesSuite(label: "recent-judgement")
        let temporary = try TemporaryDirectory("recent-judgement")
        let library = try InMemoryLibrary(label: "recent-judgement")
        defer { library.close() }
        let records = library.fileRecords
        let names = ["present", "gone", "trashed", "offline", "unverifiable", "unrecorded"]
        var paths: [String: String] = [:]
        for name in names {
            let url = temporary.file(name + ".cbz")
            try Data().write(to: url)
            paths[name] = url.path
        }
        let statuses: [String: FileJudgement.Status] = [
            paths["present"]!: .present, paths["gone"]!: .missing, paths["trashed"]!: .inTrash,
            paths["offline"]!: .offline, paths["unverifiable"]!: .unverifiable,
        ]
        records.judgeProbe = { probe, _ in statuses[probe.path] ?? .present }
        for name in names where name != "unrecorded" {
            records.register(FileRegistration.Facts(path: paths[name]!, isDirectory: false, bookmark: nil, node: nil))
        }
        let store = RecentFilesStore(defaults: suite.defaults)
        for name in names { await store.recordInBackground(url: URL(filePath: paths[name]!)).value }
        store.attach(fileRecords: records)

        records.scheduleJudgement()
        await records.waitForJudgement()

        #expect(Set(store.entries.map(\.path)) == Set(["present", "offline", "unverifiable", "unrecorded"].map { paths[$0]! }))
        #expect(Set(RecentFilesStore(defaults: suite.defaults).entries.map(\.path)) == Set(store.entries.map(\.path)))
    }

    @Test("行は共通の付け替えの知らせで新しいパスへ移る(アプリの中の移動・外での移動とも)。移った先に行があれば上の行を残す(段 7)")
    func rowsFollowRelocations() async throws {
        let suite = PreferencesSuite(label: "recent-relocate")
        let store = RecentFilesStore(defaults: suite.defaults)
        let temporary = try TemporaryDirectory("recent-relocate")
        let a = temporary.file("a.cbz"), b = temporary.file("b.cbz"), folder = try temporary.directory("shelf")
        let inside = folder.appendingPathComponent("c.cbz")
        for url in [a, b, inside] { try Data().write(to: url) }
        for url in [inside, b, a] { await store.recordInBackground(url: url).value }

        #expect(store.relocate(using: FileSystemChange(relocations: [
            .init(from: folder, to: temporary.file("shelf-2")),
        ])))
        #expect(store.entries.map(\.path) == [a.path, b.path, temporary.file("shelf-2").appendingPathComponent("c.cbz").path])

        #expect(store.relocate(using: .foundOutsideTheApp([.init(from: a, to: b)])))
        #expect(store.entries.map(\.path).filter { $0 == b.path }.count == 1)
        #expect(store.entries.first?.path == b.path)
    }

    /// 2026-10-04 の監査 SP-7 = M-4・H-6。以前は nil だけを返し、4 つの入口がどれも黙っていた。
    @Test("履歴の項目を開けないときは理由を返す: 繋がっていないボリュームは行を残し、消えた本は行を取り除く(場所は共通の判定から。段 7)")
    func resolvingForOpeningReportsWhyItFailed() async throws {
        let suite = PreferencesSuite(label: "recent-open-failure")
        let temporary = try TemporaryDirectory("recent-open-failure")
        let present = temporary.file("present.cbz")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: present)
        try Data().write(to: gone)
        try FileManager.default.removeItem(at: gone)
        let offline = "/Volumes/qooViewer-no-such-volume-\(UUID().uuidString)/book.cbz"
        struct Stored: Codable { let path: String; let isDirectory: Bool }
        let stored = [Stored(path: offline, isDirectory: false), Stored(path: gone.path, isDirectory: false)]
        suite.defaults.set(try JSONEncoder().encode(stored), forKey: "recentBookEntries")
        let store = RecentFilesStore(defaults: suite.defaults)
        await store.recordInBackground(url: present).value
        try #require(store.entries.contains { $0.path == offline })

        let offlineEntry = try #require(store.entries.first { $0.path == offline })
        #expect(await store.resolveForOpening(offlineEntry) == .failure(.volumeNotConnected))
        #expect(store.entries.contains { $0.path == offline }, "繋がっていないボリュームの行を消した")

        let goneEntry = try #require(store.entries.first { $0.path == gone.path })
        #expect(await store.resolveForOpening(goneEntry) == .failure(.missing))
        #expect(!store.entries.contains { $0.path == gone.path })

        let presentEntry = try #require(store.entries.first { $0.path == present.path })
        let resolved = try await store.resolveForOpening(presentEntry).get()
        #expect(resolved.standardizedFileURL.path == present.standardizedFileURL.path)

        // 知らせは理由ごとの文で、名前を含む。
        let reported = OpenFailureReports()
        // 解決はメインの外(FileIO)で、開けたら閉包を呼ぶ形(2026-10-04 の監査 §2-4)。開けなければ閉包は呼ばない。
        await store.resolveForOpening(
            offlineEntry, locale: Locale(identifier: "en"), report: { reported.messages.append($0) },
            then: { reported.opened.append($0) }
        ).value
        #expect(reported.opened.isEmpty)
        #expect(reported.messages.count == 1)
        #expect(reported.messages.first?.contains(offlineEntry.displayName) == true)
    }

    @Test("履歴を開くときは同定の記録のブックマークを使う: 動いた本はその場所で開く。確かめられない本は「見つかりません」の文で行を残す(段 7)")
    func openingUsesTheIdentityRecord() async throws {
        let suite = PreferencesSuite(label: "recent-open-record")
        let temporary = try TemporaryDirectory("recent-open-record")
        let library = try InMemoryLibrary(label: "recent-open-record")
        defer { library.close() }
        let old = temporary.file("old.cbz"), locked = temporary.file("locked.cbz")
        for url in [old, locked] { try Data().write(to: url) }
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(old, makesBookmark: true) { return facts }
            return nil
        }
        library.fileRecords.register(try #require(facts))
        let store = RecentFilesStore(defaults: suite.defaults)
        store.attach(fileRecords: library.fileRecords)
        await store.recordInBackground(url: old).value
        await store.recordInBackground(url: locked).value
        let new = temporary.file("new.cbz")
        try FileManager.default.moveItem(at: old, to: new)

        let movedEntry = try #require(store.entries.first { $0.path == old.path })
        let opened = try await store.resolveForOpening(movedEntry).get()
        #expect(MountTable.normalized(opened.path) == MountTable.normalized(new.path))

        // 許可が無くて見られない(判定の「確かめられない」)は、テストホストでは作れない(Xcode が / の読み取りの例外を足す ―― docs/12)。
        // 理由から行の扱いと文への当て方だけを確かめる。
        let name = try #require(store.entries.first { $0.path == locked.path }).displayName
        let english = Locale(identifier: "en")
        #expect(RecentFilesStore.OpenFailure.unverifiable.removesEntry == false)
        #expect(RecentFilesStore.OpenFailure.unverifiable.message(name: name, locale: english)
            == RecentFilesStore.OpenFailure.missing.message(name: name, locale: english))
    }

    /// 2026-10-04 のレビューの R8a-3。以前は確かめの中で行を取り除いていたので、待つ間に別の本を開くと(`stillWanted` が false)、
    /// 消えた本の行だけが知らせなしで一覧から消えた。
    @Test("待つ間に別の本を頼んで結果を捨てるときは、消えた本の行も取り除かない(取り除くのは知らせるときだけ)")
    func aDroppedResolutionKeepsTheRowOfAMissingBook() async throws {
        let suite = PreferencesSuite(label: "recent-open-dropped")
        let temporary = try TemporaryDirectory("recent-open-dropped")
        let gone = temporary.file("gone.cbz")
        try Data().write(to: gone)
        let store = RecentFilesStore(defaults: suite.defaults)
        await store.recordInBackground(url: gone).value
        let entry = try #require(store.entries.first { $0.path == gone.path })
        try FileManager.default.removeItem(at: gone)

        let reported = OpenFailureReports()
        await store.resolveForOpening(
            entry, locale: Locale(identifier: "en"), report: { reported.messages.append($0) },
            stillWanted: { false }, then: { reported.opened.append($0) }
        ).value
        #expect(reported.messages.isEmpty)
        #expect(store.entries.contains { $0.path == gone.path }, "知らせずに行を取り除いた")

        // まだ頼まれているなら、取り除いて知らせる(段 6 の「押したら消えた」を戻さない)。
        await store.resolveForOpening(
            entry, locale: Locale(identifier: "en"), report: { reported.messages.append($0) },
            then: { reported.opened.append($0) }
        ).value
        #expect(reported.messages.count == 1)
        #expect(!store.entries.contains { $0.path == gone.path })
    }

    @MainActor
    private final class OpenFailureReports {
        var messages: [String] = []
        var opened: [URL] = []
    }

    @Test("1件だけの削除は、保存済みのデータからも消える")
    func removingOneEntryClearsItFromStorage() async throws {
        let suite = PreferencesSuite(label: "recent")
        let temporary = try TemporaryDirectory("recent")
        let store = RecentFilesStore(defaults: suite.defaults)
        let keep = temporary.file("keep.cbz")
        let drop = temporary.file("drop.cbz")
        try Data().write(to: keep)
        try Data().write(to: drop)
        await store.recordInBackground(url: keep).value
        await store.recordInBackground(url: drop).value

        let target = try #require(store.entries.first { $0.path == drop.path })
        store.remove(target)

        #expect(store.entries.map(\.path) == [keep.path])
        #expect(RecentFilesStore(defaults: suite.defaults).entries.map(\.path) == [keep.path])
    }

    // MARK: - フォルダのアクセス権

    @Test("許可したフォルダの名前をアプリの中で変えると、新しいパスも許可の中と答える(2026-09-22 の監査)")
    func grantedFoldersFollowInAppRenames() async throws {
        let suite = PreferencesSuite(label: "access-rename")
        let library = try InMemoryLibrary(label: "access-rename")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access-rename")
        let folder = try temporary.directory("granted")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        #expect(await store.add(url: folder).coversFolder)
        let renamed = temporary.file("granted-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)
        #expect(!store.isPathCovered(renamed.appendingPathComponent("book.cbz")))

        // アプリと同じ順(AppStores.handleFileSystemChange): 記録を付け替えてから、許可が開き直す(段 10)。
        let change = FileSystemChange(relocations: [.init(from: folder, to: renamed)])
        library.fileRecords.relocate(change)
        store.handleFileSystemChange(change)

        #expect(store.isPathCovered(renamed.appendingPathComponent("book.cbz")))
        #expect(store.grants.map(\.grantPath) == [MountTable.normalized(renamed.path)])
    }

    @Test("許可したフォルダは保存され、開き直しても残る")
    func grantedFoldersArePersisted() async throws {
        let suite = PreferencesSuite(label: "access")
        let library = try InMemoryLibrary(label: "access")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access")
        let folder = try temporary.directory("granted")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)

        #expect(await store.add(url: folder).coversFolder)
        #expect(store.entries.map(\.url.path) == [folder.path])
        // 許可は同定の記録の印(段 10)。UserDefaults の一覧には書かない。
        #expect(library.fileRecords.isAccessGrant(folder.path))
        #expect(suite.storedDomain[FolderAccessStore.defaultsKey] == nil)

        let reopened = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        // 起動時(作った直後)の解決は裏で走る(2026-09-27、表示の切り替えの監査の 11。FolderAccessStore.reloadInBackground)。
        await reopened.waitForPendingResolutions()
        #expect(reopened.entries.map(\.url.path) == [folder.path])

        let entry = try #require(reopened.entries.first)
        reopened.remove(entry)
        #expect(reopened.entries.isEmpty)
    }

    @Test("環境設定の一覧には、解決できない許可も状態つきで出て、取り消せる(2026-10-04 の監査 ST-3)")
    func unresolvableGrantsAreListedAndRemovable() async throws {
        let suite = PreferencesSuite(label: "access-grants")
        let library = try InMemoryLibrary(label: "access-grants")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access-grants")
        let kept = try temporary.directory("kept")
        let gone = try temporary.directory("gone")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        #expect(await store.add(url: kept).coversFolder)
        #expect(await store.add(url: gone).coversFolder)
        try FileManager.default.removeItem(at: gone)

        // 開き直す(起動)と、消えたフォルダは開けない。以前は一覧からも消え、取り消す手段が無かった。
        let reopened = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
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
        #expect(FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults).grants.count == 1)
    }

    @Test("許可を足しても、ほかの許可(解決できないものも)は記録したパスで比べて残す(ST-16)")
    func addingAGrantKeepsUnrelatedGrants() async throws {
        let suite = PreferencesSuite(label: "access-add")
        let library = try InMemoryLibrary(label: "access-add")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access-add")
        let gone = try temporary.directory("gone")
        let other = try temporary.directory("other")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        #expect(await store.add(url: gone).coversFolder)
        try FileManager.default.removeItem(at: gone)

        #expect(await store.add(url: other).coversFolder)
        #expect(store.isPathCovered(other.appendingPathComponent("book.cbz")))
        #expect(store.grants.count == 2)
    }

    @Test("許可したフォルダを動かした後で元の親を許可しても、動いた先の許可は残る(開いた今の場所で比べる。2026-10-04 のレビューの R8a-FA)")
    func addingTheOldParentOfAMovedGrantKeepsIt() async throws {
        let suite = PreferencesSuite(label: "access-moved")
        let library = try InMemoryLibrary(label: "access-moved")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access-moved")
        let oldParent = try temporary.directory("old-parent")
        let newParent = try temporary.directory("new-parent")
        let folder = try temporary.directory("old-parent/granted")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)
        #expect(await store.add(url: folder).coversFolder)
        let moved = newParent.appendingPathComponent("granted", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: moved)
        // アプリの中で移した(ブックマークは移動を追うので、開き直した許可は動いた先を開く。記録したパスは元のまま)。
        let change = FileSystemChange(relocations: [.init(from: folder, to: moved)])
        library.fileRecords.relocate(change)
        store.handleFileSystemChange(change)
        #expect(store.isPathCovered(moved.appendingPathComponent("book.cbz")))

        #expect(await store.add(url: oldParent).coversFolder)
        #expect(store.isPathCovered(moved.appendingPathComponent("book.cbz")), "動いた先の許可が「元の親の配下」として消えた")
        #expect(store.grants.count == 2)
        #expect(FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults).grants.count == 2)
    }

    @Test("既に許可済みのフォルダの配下は、重ねて許可しない")
    func aDescendantOfAGrantedFolderIsNotAddedAgain() async throws {
        let suite = PreferencesSuite(label: "access")
        let library = try InMemoryLibrary(label: "access")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access")
        let parent = try temporary.directory("parent")
        let child = try temporary.directory("parent/child")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)

        #expect(await store.add(url: parent).coversFolder)
        // サンドボックスのアクセス許可は配下すべてに及ぶので、追加の処理は要らない。
        #expect(await store.add(url: child).coversFolder)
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
        let library = try InMemoryLibrary(label: "access")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access")
        let parent = try temporary.directory("parent")
        let child = try temporary.directory("parent/child")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)

        #expect(await store.add(url: child).coversFolder)
        #expect(await store.add(url: parent).coversFolder)
        #expect(store.entries.map(\.url.path) == [parent.path])
    }

    @Test("配下かどうかは、パスの区切りの単位で比べる")
    func coverageIsComparedComponentWise() async throws {
        let suite = PreferencesSuite(label: "access")
        let library = try InMemoryLibrary(label: "access")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access")
        let granted = try temporary.directory("cover")
        let sibling = try temporary.directory("coverage")
        let store = FolderAccessStore(fileRecords: library.fileRecords, defaults: suite.defaults)

        #expect(await store.add(url: granted).coversFolder)
        // 単純な前方一致だと "…/cover" が "…/coverage" にも一致してしまう。
        // ここも実在しないファイルで確かめる(上のテストのコメント参照)。
        #expect(store.isPathCovered(granted.appendingPathComponent("book.cbz")))
        #expect(store.isPathCovered(sibling.appendingPathComponent("book.cbz")) == false)
        // フォルダ自身も「配下」に含む(改めて許可し直す必要は無い)。
        #expect(store.isPathCovered(granted))
    }
}
