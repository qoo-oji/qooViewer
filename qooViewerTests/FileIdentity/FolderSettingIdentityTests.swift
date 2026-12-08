import Combine
import Foundation
import Testing

@testable import qooViewer

/// フォルダの設定(自動登録・スマートライブラリの対象・シークレットフォルダ・よく使う項目)を同定の共通の部品へ移した後
/// (計画 docs/plans/file-identity-plan-2026-12-06.md §7 = 段 5)。登録の確かめ(仕様 §2)・外での移動(§5)・見つからない印(§4)。
@MainActor
struct FolderSettingIdentityTests {
    private func canonical(_ url: URL) -> String {
        FileIdentityChecks.canonicalPath(of: url) ?? url.path
    }

    // MARK: - 登録の確かめ

    @Test("設定を書く入口は実体のパスで受け、リンク・ゴミ箱の中は断り、在らないパスはそのまま受ける")
    func preparationUsesRealPathsAndRefusesLinksAndTrash() async throws {
        let temporary = try TemporaryDirectory("folder-setting-prepare")
        let real = try temporary.directory("real")
        let inner = try temporary.directory("real/inner")
        let link = temporary.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let trashed = try temporary.directory(".Trash/old")
        let absent = temporary.file("absent")
        let library = try InMemoryLibrary(label: "folder-setting-prepare")
        defer { library.close() }
        let records = library.collections.fileRecords

        let prepared = await FileRecordStore.prepareFolderSettings(
            [link.appendingPathComponent("inner", isDirectory: true), link, trashed, absent], registeringIn: records)

        #expect(prepared.accepted.map(\.path) == [canonical(inner), MountTable.normalized(absent.path)])
        #expect(prepared.refused == [.symbolicLink, .inTrash])
        #expect(records.record(forPath: canonical(inner)) != nil)
        #expect(records.record(forPath: absent.path) == nil)
    }

    @Test("記録の無い設定は起動時に登録し、在らないフォルダも「見つからない」と答えられる")
    func registeringSettingsLetsMissingFoldersBeJudged() async throws {
        let temporary = try TemporaryDirectory("folder-setting-register")
        let present = try temporary.directory("present")
        let absent = temporary.file("absent").path
        let library = try InMemoryLibrary(label: "folder-setting-register")
        defer { library.close() }
        let records = library.collections.fileRecords

        await records.registerFolderSettings([present.path, absent])
        await records.waitForJudgement()

        #expect(records.record(forPath: present.path)?.isDirectory == true)
        #expect(records.statusByPath[MountTable.normalized(present.path)] == .present)
        #expect(records.statusByPath[MountTable.normalized(absent)] == .missing)
    }

    @Test("ネットワークのボリュームの上の設定は共有に触らずパスだけで登録し(以前の控えのブックマークは使う)、確かめは判定に任せる(PR #5 のレビュー)")
    func remoteSettingsAreRegisteredByPathOnly() async throws {
        let temporary = try TemporaryDirectory("folder-setting-remote")
        let local = try temporary.directory("local")
        let share = try temporary.directory("share")
        let remote = try temporary.directory("share/books")
        let library = try InMemoryLibrary(label: "folder-setting-remote")
        defer { library.close() }
        let records = library.collections.fileRecords
        // 一時フォルダの中の 1 つを、ネットワークのボリュームのマウント先に見せる(判定と同じ口)。
        let shareMount = MountTable.Entry(mountPoint: share.path, mountedFrom: "//someone@server/share",
                                          fileSystemType: "smbfs", isLocal: false, isHiddenFromBrowsing: false)
        records.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.mounts = MountTable(entries: context.mounts.entries + [shareMount])
            return context
        }
        let legacy = Data([9, 9])

        await records.registerFolderSettings([local.path, remote.path], legacyBookmarks: [remote.path: legacy])
        await records.waitForJudgement()

        // ローカルは確かめて番号を持つ。共有の上はパスだけ(番号は無く、ブックマークは以前の控え)。
        #expect(records.record(forPath: local.path)?.inodeNumber != nil)
        let recorded = try #require(records.record(forPath: remote.path))
        #expect(recorded.inodeNumber == nil)
        #expect(recorded.bookmarkData == legacy)
        #expect(recorded.isDirectory)
        // 確かめは判定(マウントごとの期限つき)が受け持つ。
        #expect(records.statusByPath[MountTable.normalized(remote.path)] == .present)
    }

    @Test("よく使う項目・スマートライブラリの対象が登録済みかは、/private の有無の違う綴りでも同じ物と答える(綴りの対応表の比べる形。PR #5 のレビュー)")
    func registeredFoldersMatchOtherSpellings() throws {
        let suite = PreferencesSuite(label: "folder-setting-spellings")
        let favorites = FavoriteLocationStore(defaults: suite.defaults)
        let smart = SmartLibraryStore(defaults: suite.defaults)
        // 実在しないパス(standardizedFileURL は在るパスでだけ /private を外す ―― 比べる形はファイルに触らずに揃える)。
        favorites.add(path: "/private/tmp/qv-spelling-favorite")
        smart.addFolder(path: "/private/tmp/qv-spelling-smart")

        #expect(favorites.contains(URL(filePath: "/tmp/qv-spelling-favorite", directoryHint: .isDirectory)))
        #expect(smart.containsFolder(URL(filePath: "/tmp/qv-spelling-smart", directoryHint: .isDirectory)))
        #expect(!favorites.contains(URL(filePath: "/tmp/qv-spelling-other", directoryHint: .isDirectory)))
    }

    // MARK: - 外での移動

    @Test("Finder で名前を変えたフォルダに、4 つの設定とも共通の判定で付いていく(よく使う項目も)")
    func allFolderSettingsFollowOutsideRenames() async throws {
        let harness = try AppStoresHarness(label: "folder-setting-follow")
        defer { harness.close() }
        let stores = harness.stores
        var folders: [String: URL] = [:]
        for name in ["auto", "smart", "secret", "favorite"] {
            folders[name] = try harness.temporary.directory(name)
        }
        let book = try #require(folders["auto"]).appendingPathComponent("01.cbz")
        try Data("x".utf8).write(to: book)
        let group = try #require(stores.collectionStore.libraries.first)
        let pending = try #require(CollectionStore.makePendingItem(for: book))
        let collection = try #require(stores.collectionStore.createCollection(name: "Shelf", inLibraryID: group.id, items: [pending]))
        stores.collectionStore.setAutoFolder(
            await CollectionStore.AutoFolder.prepared(try #require(folders["auto"]), registeringIn: nil).folder, forCollectionID: collection.id)
        stores.smartLibraryStore.addFolder(path: try #require(folders["smart"]).path)
        stores.secretFolderStore.add(paths: [try #require(folders["secret"]).path])
        stores.favoriteLocations.add(path: try #require(folders["favorite"]).path)
        await stores.registerFolderSettingsIfNeeded()
        await stores.fileRecords.waitForJudgement()

        var renamed: [String: URL] = [:]
        for (name, url) in folders {
            let destination = harness.temporary.file(name + "-renamed")
            try FileManager.default.moveItem(at: url, to: destination)
            renamed[name] = destination
        }
        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        stores.fileRecords.scheduleJudgement()
        _ = await delivered.wait()
        await stores.lastFileSystemChangeHandling?.value

        let path = { (name: String) in MountTable.normalized(renamed[name]?.path ?? "") }
        #expect(await eventuallyHere { stores.collectionStore.collection(withID: collection.id)?.autoFolderPath.map(MountTable.normalized) == path("auto") })
        #expect(stores.smartLibraryStore.folders.map(\.path) == [path("smart")])
        #expect(stores.secretFolderStore.folders.map(MountTable.normalized) == [path("secret")])
        #expect(stores.favoriteLocations.items.map { MountTable.normalized($0.path) } == [path("favorite")])
        // フォルダの中の本の保存データも同じ付け替えで付いていく(以前の relocateBooksMovedOutsideTheApp の役)。
        #expect(stores.collectionStore.items(inCollectionID: collection.id).map(\.bookID) == [path("auto") + "/01.cbz"])
        await stores.collectionStore.settleExistenceRefresh()
    }

    // MARK: - 見つからない印

    @Test("見つからない設定だけが一覧に並び、機能を OFF にした設定は並ばない。「場所を指定…」で直ると外れる")
    func missingSettingsAreListedAndLocatable() async throws {
        let harness = try AppStoresHarness(label: "folder-setting-missing")
        defer { harness.close() }
        let stores = harness.stores
        let smart = try harness.temporary.directory("smart")
        let favorite = try harness.temporary.directory("favorite")
        stores.smartLibraryStore.addFolder(path: smart.path)
        stores.favoriteLocations.add(path: favorite.path)
        await stores.registerFolderSettingsIfNeeded()
        await stores.fileRecords.waitForJudgement()
        #expect(stores.missingFolderSettings.entries.isEmpty)

        // 写して消す(番号が変わるので、記録のブックマークでは追えない ―― 別のボリュームへ移したのと同じ形)。
        let moved = harness.temporary.file("favorite-elsewhere")
        try FileManager.default.copyItem(at: favorite, to: moved)
        try FileManager.default.removeItem(at: favorite)
        try FileManager.default.removeItem(at: smart)
        stores.fileRecords.scheduleJudgement()
        await stores.fileRecords.waitForJudgement()
        stores.missingFolderSettings.refresh()
        #expect(Set(stores.missingFolderSettings.entries.map(\.kind)) == [.smartLibrary, .favorite])
        #expect(stores.missingFolderSettings.isMissing(favorite.path))

        stores.preferences.smartLibraryFeatureEnabled = false
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.map(\.kind) == [.favorite])

        let locating = FileLocating(fileRecords: stores.fileRecords, collectionStore: nil, undo: nil,
                                    locale: Locale(identifier: "en"))
        let responder = ScriptedSheetResponder(replies: [.choose([moved])])
        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        let outcome = await SheetScripting.$responder.withValue(responder) {
            await locating.locate(bookID: MountTable.normalized(favorite.path), name: "favorite")
        }
        #expect(outcome.relocatedCount == 1)
        #expect(responder.presentations.first?.kind == .openPanel)
        _ = await delivered.wait()
        await stores.lastFileSystemChangeHandling?.value
        #expect(stores.favoriteLocations.items.map { MountTable.normalized($0.path) } == [canonical(moved)])
        stores.missingFolderSettings.refresh()
        #expect(stores.missingFolderSettings.entries.isEmpty)
    }

    // MARK: - 自動リネームの対象(段 6)

    @Test("自動リネームの対象も起動時に登録され、Finder で名前を変えると付いていって確認待ちになる。見つからなければ一覧に並ぶ(段 6)")
    func autoRenameTargetsJoinTheSharedIdentity() async throws {
        let harness = try AppStoresHarness(label: "folder-setting-auto-rename")
        defer { harness.close() }
        let stores = harness.stores
        let watched = try harness.temporary.directory("watched")
        let gone = try harness.temporary.directory("gone")
        var rule = try #require(stores.autoRenameStore.addRule())
        rule.name = "Tags"
        rule.find = "x"
        stores.autoRenameStore.update(rule: rule)
        let saved = try #require(stores.autoRenameStore.rule(withID: rule.id))
        var confirmed = AutoRenameTarget(path: watched.path)
        confirmed.confirmedSignature = confirmed.signature(for: saved)
        #expect(stores.autoRenameStore.add(target: confirmed, toRule: rule.id))
        #expect(stores.autoRenameStore.add(target: AutoRenameTarget(path: gone.path), toRule: rule.id))
        await stores.registerFolderSettingsIfNeeded()
        await stores.fileRecords.waitForJudgement()
        #expect(stores.fileRecords.statusByPath[MountTable.normalized(watched.path)] == .present)

        let renamed = harness.temporary.file("watched-renamed")
        try FileManager.default.moveItem(at: watched, to: renamed)
        try FileManager.default.removeItem(at: gone)
        let delivered = OneShotSignal()
        let subscription = harness.changeCenter.changes.sink { _ in delivered.fire() }
        defer { subscription.cancel() }
        stores.fileRecords.scheduleJudgement()
        _ = await delivered.wait()
        await stores.lastFileSystemChangeHandling?.value

        let followed = try #require(stores.autoRenameStore.rule(withID: rule.id)?.targets.first { $0.id == confirmed.id })
        #expect(followed.path == canonical(renamed))
        #expect(followed.awaitsReview == true)
        #expect(followed.confirmedSignature == nil)
        stores.missingFolderSettings.refresh()
        // 規則の名前は文に置く形(付けた名前は “…” で囲む ―― AutoRenameRule.nameInSentence)。
        #expect(stores.missingFolderSettings.entries.map(\.kind) == [.autoRename(ruleNames: ["“Tags”"])])
        #expect(stores.missingFolderSettings.isMissing(gone.path))
    }
}
