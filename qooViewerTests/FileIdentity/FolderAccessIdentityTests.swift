import Foundation
import SwiftData
import Testing

@testable import qooViewer

/// フォルダのアクセス許可を同定の記録の印にした後(計画 docs/plans/file-identity-plan-2026-12-06.md §12 = 段 10、作業表
/// docs/plans/file-identity-stage10-worktable-2026-12-07.md)。決定 1〜4 と、作業表 §4 の必ず動く場面のうち CI で見られるもの。
@MainActor
struct FolderAccessIdentityTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
    }

    private func judge(_ records: FileRecordStore) async {
        records.scheduleJudgement()
        await records.waitForJudgement()
    }

    /// 付け替えの知らせを受けた仕事(`BookRecordRelocator.apply` など)が終わるまで待つ。畳んだ後に、閉じた保存データを読まない
    /// ように(FileLocatingTests と同じ。待たずに畳んだら、テストホストが SwiftData の中で落ちた ―― 2026-12-07)。
    private func settle(_ stores: AppStores) async {
        await stores.lastFileSystemChangeHandling?.value
        await stores.collectionStore.settleExistenceRefresh()
    }

    // MARK: - 決定 1: 写し方とリセット

    @Test("以前の版の許可の一覧は、起動時に記録へ写して印を付け、一覧を消し、最初から開いている(段 10 の決定 1)")
    func legacyGrantsAreAdoptedAtLaunch() async throws {
        let temporary = try TemporaryDirectory("access-legacy")
        let folder = try temporary.directory("granted")
        let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let harness = try AppStoresHarness(label: "access-legacy") {
            $0.defaults.set([bookmark], forKey: FolderAccessStore.defaultsKey)
        }
        defer { harness.close() }
        let stores = harness.stores

        #expect(stores.fileRecords.isAccessGrant(folder.path))
        #expect(harness.defaults.object(forKey: FolderAccessStore.defaultsKey) == nil)
        #expect(stores.folderAccess.isPathCovered(folder.appendingPathComponent("book.cbz")))
        #expect(stores.folderAccess.grants.map(\.status) == [.active])
        await settle(stores)
    }

    @Test("リセットの前に書き出した許可は、ストアを消した後の起動で同じ手順が取り込み直す(段 10 の決定 1)")
    func grantsWrittenForResetAreAdoptedAgain() async throws {
        let temporary = try TemporaryDirectory("access-reset")
        let folder = try temporary.directory("granted")
        let first = try AppStoresHarness(label: "access-reset")
        defer { first.close() }
        #expect(first.stores.folderAccess.add(url: folder))
        // ふだんは UserDefaults に書かない(許可は記録の 1 か所だけ)。
        #expect(first.defaults.object(forKey: FolderAccessStore.defaultsKey) == nil)
        first.stores.folderAccess.writeGrantsForReset()
        let written = try #require(first.defaults.array(forKey: FolderAccessStore.defaultsKey) as? [Data])
        #expect(written.count == 1)

        // ストアを消した後の起動(空のストア + 書き出した一覧)。
        let second = try AppStoresHarness(label: "access-reset-after") {
            $0.defaults.set(written, forKey: FolderAccessStore.defaultsKey)
        }
        defer { second.close() }
        #expect(second.stores.fileRecords.isAccessGrant(folder.path))
        #expect(second.stores.folderAccess.isPathCovered(folder))
        await settle(first.stores)
        await settle(second.stores)
    }

    @Test("以前の一覧に同じフォルダの許可が何件もあれば、開けるものを後から足したほうから選ぶ。記録が在っても開ける許可へ差し替える")
    func duplicateLegacyGrantsKeepAUsableBookmark() throws {
        let library = try InMemoryLibrary(label: "access-legacy-duplicates")
        defer { library.close() }
        let temporary = try TemporaryDirectory("access-legacy-duplicates")
        let folder = try temporary.directory("granted")
        // 同じフォルダの、開けない古い許可(別のアプリの入れ物から写した保存データ)と開ける許可の代わり。
        let usable = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let broken = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #expect(usable != broken)
        let records = library.fileRecords

        records.adoptLegacyAccessGrants([usable, broken], isUsable: { $0 == usable })
        #expect(records.accessGrants == [.init(path: MountTable.normalized(folder.path), bookmark: usable)])

        let other = try temporary.directory("other")
        records.register(.init(path: MountTable.normalized(other.path), isDirectory: true, bookmark: Data([9]), node: nil))
        let otherUsable = try other.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        records.adoptLegacyAccessGrants([otherUsable], isUsable: { $0 == otherUsable })
        #expect(records.accessGrants.first { $0.path == MountTable.normalized(other.path) }?.bookmark == otherUsable)
    }

    @Test("ストアを SwiftData で開かずに消す経路(開けないストアの削除・予約した全削除を次の起動で果たす)でも、許可はストアのファイルから箱へ移る(PR #5 のレビュー)")
    func grantsAreRescuedFromTheStoreFileBeforeDeletion() throws {
        let store = try DisposableStore("access-rescue")
        do {
            let container = try store.openCurrent()
            let granted = FileRecord(path: "/granted", bookmarkData: Data([5, 6]), inodeNumber: nil, volumeUUID: nil, isDirectory: true)
            granted.keepsAccessOpen = true
            container.mainContext.insert(granted)
            container.mainContext.insert(FileRecord(path: "/other", bookmarkData: Data([7]), inodeNumber: nil, volumeUUID: nil,
                                                    isDirectory: true))
            try container.mainContext.save()
        }
        #expect(AccessGrantRescue.grantBookmarks(inStoreAt: store.url) == [Data([5, 6])])

        // 予約した全削除を次の起動で果たす(UserDefaults のドメインごと消しても、箱だけ書き戻す)。
        let suite = PreferencesSuite(label: "access-rescue")
        suite.defaults.set(true, forKey: QooViewerApp.pendingStoreResetDefaultsKey)
        suite.defaults.set(true, forKey: QooViewerApp.pendingFullResetDefaultsKey)
        let temporary = try TemporaryDirectory("access-rescue-caches")
        QooViewerApp.performPendingStoreResetIfNeeded(
            defaults: suite.defaults, storeURL: store.url, domainName: suite.name,
            cacheDirectories: [try temporary.directory("cache")], replaceBackupJournalURL: temporary.file("journal.json"))

        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        #expect((suite.storedDomain[FolderAccessStore.defaultsKey] as? [Data]) == [Data([5, 6])])
        // 読めないファイルからは何も書かない(箱に触らない)。
        let junk = temporary.file("junk.store")
        try Data("x".utf8).write(to: junk)
        #expect(AccessGrantRescue.grantBookmarks(inStoreAt: junk).isEmpty)
    }

    @Test("起動時の記録の掃除は、ほかに指されていない許可の記録も残す")
    func pruningKeepsGrants() throws {
        let library = try InMemoryLibrary(label: "access-prune")
        defer { library.close() }
        let granted = FileRecord(path: "/granted", bookmarkData: Data([1]), inodeNumber: nil, volumeUUID: nil, isDirectory: true)
        granted.keepsAccessOpen = true
        library.context.insert(granted)
        library.context.insert(FileRecord(path: "/other", bookmarkData: nil, inodeNumber: nil, volumeUUID: nil, isDirectory: true))
        try library.context.save()
        // 起動したばかりの表(この起動で触った記録が無い)。
        let records = FileRecordStore(modelContext: library.context)
        defer { records.releaseResources() }

        records.pruneUnreferenced(keeping: [])

        #expect(records.allPaths == ["/granted"])
        #expect(records.accessGrants == [.init(path: "/granted", bookmark: Data([1]))])
    }

    @Test("許可したフォルダを別の設定の記録が在る場所へ動かしたら、移った先の記録に印が移る")
    func relocatingAGrantOntoAnExistingRecordKeepsTheGrant() throws {
        let library = try InMemoryLibrary(label: "access-collide")
        defer { library.close() }
        let records = library.fileRecords
        records.grantAccess(.init(path: "/a", isDirectory: true, bookmark: Data([1]), node: nil))
        records.register(.init(path: "/b", isDirectory: true, bookmark: Data([2]), node: nil))

        records.relocate(FileSystemChange(relocations: [
            .init(from: URL(filePath: "/a", directoryHint: .isDirectory), to: URL(filePath: "/b", directoryHint: .isDirectory)),
        ]))

        #expect(records.isAccessGrant("/b"))
        #expect(!records.isAccessGrant("/a"))
        #expect(records.allPaths == ["/b"])
    }

    // MARK: - 共通の判定と付け替え

    @Test("Finder で名前を変えた許可フォルダに、判定で付いていく(以前は次の起動まで古いパス)")
    func grantsFollowOutsideRenamesThroughTheJudgement() async throws {
        let harness = try AppStoresHarness(label: "access-outside-rename")
        defer { harness.close() }
        let stores = harness.stores
        // 判定はアプリと同じ形(スコープ付きのブックマークを解き、取り直す)。素のブックマークで取り直すと、許可が開けない
        // (FolderAccessStore はスコープ付きで解く)。
        let folder = try harness.temporary.directory("granted")
        #expect(stores.folderAccess.add(url: folder))
        let renamed = harness.temporary.file("granted-renamed")
        try FileManager.default.moveItem(at: folder, to: renamed)

        await judge(stores.fileRecords)

        #expect(await eventuallyHere { stores.folderAccess.isPathCovered(renamed.appendingPathComponent("book.cbz")) })
        #expect(stores.folderAccess.grants.map(\.grantPath) == [canonical(renamed)])
        #expect(stores.folderAccess.grants.map(\.status) == [.active])
        await settle(stores)
    }

    @Test("ゴミ箱へ入れた許可フォルダは閉じて「ゴミ箱の中」になり、元へ戻せばまた開く(段 10 の決定 2)")
    func trashedGrantsCloseAndReopenWhenPutBack() async throws {
        let harness = try AppStoresHarness(label: "access-trash")
        defer { harness.close() }
        let stores = harness.stores
        // 判定はアプリと同じ形(スコープ付きのブックマークを解き、取り直す)。素のブックマークで取り直すと、許可が開けない
        // (FolderAccessStore はスコープ付きで解く)。
        let folder = try harness.temporary.directory("granted")
        #expect(stores.folderAccess.add(url: folder))
        let trashed = try harness.temporary.directory(".Trash").appendingPathComponent("granted", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: trashed)

        await judge(stores.fileRecords)

        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.inTrash] })
        #expect(!stores.folderAccess.isPathCovered(folder.appendingPathComponent("book.cbz")))
        #expect(!stores.folderAccess.isPathCovered(trashed.appendingPathComponent("book.cbz")), "ゴミ箱の中を開いた")
        // ゴミ箱の中は「見つからない項目…」に並べない(場所を指定…も出さない)。
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty)
        // 記録はゴミ箱の中へ付け替えない(印も残る)。
        #expect(stores.fileRecords.isAccessGrant(folder.path))

        try FileManager.default.moveItem(at: trashed, to: folder)
        await judge(stores.fileRecords)

        #expect(await eventuallyHere { stores.folderAccess.isPathCovered(folder.appendingPathComponent("book.cbz")) })
        #expect(stores.folderAccess.grants.map(\.status) == [.active])
        await settle(stores)
    }

    @Test("見つからない許可は閉じて「見つかりません」、「見つからない項目…」に並び、「場所を指定…」で新しい場所を開く(段 10 の決定 3)")
    func missingGrantsAreListedAndLocatable() async throws {
        let harness = try AppStoresHarness(label: "access-missing")
        defer { harness.close() }
        let stores = harness.stores
        // 判定はアプリと同じ形(スコープ付きのブックマークを解き、取り直す)。素のブックマークで取り直すと、許可が開けない
        // (FolderAccessStore はスコープ付きで解く)。
        let folder = try harness.temporary.directory("granted")
        #expect(stores.folderAccess.add(url: folder))
        // 写して消す(番号が変わるので、ブックマークでは追えない ―― 別のボリュームへ移したのと同じ形)。
        let moved = try harness.temporary.directory("elsewhere").appendingPathComponent("granted", isDirectory: true)
        try FileManager.default.copyItem(at: folder, to: moved)
        try FileManager.default.removeItem(at: folder)

        await judge(stores.fileRecords)

        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.missing] })
        #expect(!stores.folderAccess.isPathCovered(folder.appendingPathComponent("book.cbz")))
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.map(\.kind) == [.folderAccess])
        #expect(MissingBooksCleanupSheet.kindLabel(.folderAccess, locale: Locale(identifier: "en")) == "Folder access permission")

        // 「場所を指定…」(パネルの代わりに、選んだ先の確かめから付け替えの口までを直に通す ―― FileLocating と同じ口)。
        let facts = await FileIO.perform { () -> FileRegistration.Facts? in
            if case .accepted(let facts) = FileRegistration.inspect(moved, makesBookmark: true) { return facts }
            return nil
        }
        #expect(stores.fileRecords.relocateAtUserRequest([(from: folder.path, to: try #require(facts))]))

        #expect(await eventuallyHere { stores.folderAccess.isPathCovered(moved.appendingPathComponent("book.cbz")) })
        #expect(stores.folderAccess.grants.map(\.grantPath) == [canonical(moved)])
        #expect(stores.folderAccess.grants.map(\.status) == [.active])
        await settle(stores)
    }

    @Test("確かめられない許可は「確かめられません」と出し、「見つからない項目…」には並べない(段 10 の決定 4)")
    func unverifiableGrantsAreShownButNotListedAsMissing() async throws {
        let harness = try AppStoresHarness(label: "access-unverifiable")
        defer { harness.close() }
        let stores = harness.stores
        let share = harness.temporary.file("share/books")
        let sharePath = MountTable.normalized(share.path)
        // 開けない(ブックマークの無い)許可を、応答しない共有の上の物として判定させる。
        stores.fileRecords.grantAccess(.init(path: sharePath, isDirectory: true, bookmark: nil, node: nil))
        stores.fileRecords.judgeProbe = { probe, context in
            probe.path == sharePath ? .unverifiable : FileJudgement.judge(probe, context: context)
        }

        await judge(stores.fileRecords)

        #expect(await eventuallyHere { stores.folderAccess.grants.map(\.status) == [.unverifiable] })
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty)
        await settle(stores)
    }
}
