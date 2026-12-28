import Darwin
import Foundation
import Testing

@testable import qooViewer

/// 自動リネームの実行役(Services/AutoRename/)。一時フォルダ(コンテナの中)に合成名の項目を置き、本物の FSEvents と名前の変更で確かめる。
/// 設計は .claude/plans/auto-rename-study.md。
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct AutoRenameServiceTests {
    /// 1 テストぶんの道具一式。
    final class Harness {
        let temporary: TemporaryDirectory
        let suite = PreferencesSuite(label: "auto-rename")
        let preferences: AppPreferences
        let favorites: FavoriteLocationStore
        let records: ItemRecords
        let store: AutoRenameStore
        let log: AutoRenameActivityLog
        let service: AutoRenameService
        /// ビューアで開いている本の代わり。
        let openBooks = OpenBookPaths()
        var inUse: [String] {
            get { openBooks.paths }
            set { openBooks.paths = newValue }
        }
        var access = true
        /// 走査の計画を作った後、フォルダを読む前(開いている本を引くとき)に呼ぶ。
        let afterPlanning = Hook()
        @MainActor final class Hook { var run: (() -> Void)? }
        /// 対象の状態が分かった後、`locale` を引くたびに呼ぶ(移動の提案を作るとき → 確認待ちの対象を 1 つ調べるごと)。
        var whileChecking: (() -> Void)?
        /// 対象の有無を調べ始めるとき(対象を控えた後、`hasAccess` を引くとき)に呼ぶ。
        var whileProbing: (() -> Void)?

        init(_ label: String) throws {
            temporary = try TemporaryDirectory("auto-rename-\(label)")
            preferences = suite.makePreferences()
            preferences.fileBrowserReadOnly = false
            favorites = FavoriteLocationStore(defaults: suite.defaults)
            records = try TestItemRecords.make()
            store = AutoRenameStore(defaults: suite.defaults, records: records)
            log = AutoRenameActivityLog(defaults: suite.defaults)
            // 弱く持つ(2026-12-21)。強く持つと Harness → service → 閉包 → Harness の循環になり、Harness が解放されず
            // 一時フォルダ(TemporaryDirectory の deinit で消える)がテストのたびに残った ―― Debug のコンテナの tmp に 2 万件。
            // deinit の service.stop() も走らず、FSEvents の見張りがテストの実行の終わりまで残っていた。
            weak var box: Harness?
            var environment = FileOperationEnvironment.pseudoTrash(at: temporary.file("PseudoTrash"))
            environment.openBookPaths = { [openBooks, afterPlanning] in
                if Thread.isMainThread { MainActor.assumeIsolated { afterPlanning.run?() } }
                return openBooks.paths
            }
            service = AutoRenameService(
                store: store, log: log, favorites: favorites, preferences: preferences,
                fileOps: FileItems(environment: environment),
                hasAccess: { _ in
                    box?.whileProbing?()
                    return box?.access ?? true
                },
                locale: {
                    if let box, !box.service.availability.isEmpty { box.whileChecking?() }
                    return Locale(identifier: "en")
                }
            )
            service.coalescingDelay = 0.05
            service.recheckDelay = 0.2
            service.missingConfirmationDelay = 0.2
            service.inUseRecheckDelay = 0.3
            box = self
        }

        deinit {
            MainActor.assumeIsolated { service.stop() }
        }

        func folder(_ relative: String) throws -> URL {
            try temporary.directory(relative)
        }

        @discardableResult
        func file(_ relative: String, modifiedAgo: TimeInterval = 60) throws -> URL {
            let url = temporary.url.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: url)
            let date = Date().addingTimeInterval(-modifiedAgo)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            return url
        }

        func exists(_ relative: String) -> Bool {
            FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent(relative).path)
        }

        /// 規則を 1 つ足して対象を付ける。
        @discardableResult
        func addRule(
            find: String, replace: String, target: URL, includesSubfolders: Bool = true, includesFolders: Bool = false,
            confirmed: Bool = true
        ) -> AutoRenameRule {
            var rule = store.addRule()!
            rule.find = find
            rule.replaceWith = replace
            rule.includesFolders = includesFolders
            store.update(rule: rule)
            let anchors = AutoRenameService.anchors(for: target.path)
            var newTarget = AutoRenameTarget(path: target.path, includesSubfolders: includesSubfolders)
            let saved = store.rule(withID: rule.id)!
            if confirmed { newTarget.confirmedSignature = newTarget.signature(for: saved) }
            store.add(target: newTarget, anchors: anchors, toRule: rule.id)
            return store.rule(withID: rule.id)!
        }
    }

    /// 条件がそろうまで待つ(FSEvents と見直しは時間で届く。締め切りは TestPatience)。
    private func eventually(_ condition: () -> Bool) async -> Bool {
        await eventuallyHere(condition)
    }

    // MARK: - 計画

    @Test("計画: 出発点は祖先の対象だけ。対象の祖先へは降り、サブフォルダを含めない対象の下へは降りない")
    func planRootsAndDescent() {
        let text = AutoRename.RuleText(find: "a", replaceWith: "b")
        let plan = AutoRenamePlan(
            rules: [.init(id: UUID(), name: "1", text: text), .init(id: UUID(), name: "2", text: text)],
            targets: [
                .init(id: UUID(), ruleIndex: 0, path: "/Volumes/X/A", includesSubfolders: false),
                .init(id: UUID(), ruleIndex: 1, path: "/Volumes/X/A/B/C", includesSubfolders: true),
            ]
        )
        #expect(plan.roots == ["/Volumes/X/A"])
        #expect(plan.shouldDescend(into: "/Volumes/X/A/B"))
        #expect(!plan.shouldDescend(into: "/Volumes/X/A/Other"))
        #expect(plan.ruleIndices(forFolder: "/Volumes/X/A") == [0])
        #expect(plan.ruleIndices(forFolder: "/Volumes/X/A/B") == [])
        #expect(plan.ruleIndices(forFolder: "/Volumes/X/A/B/C/D") == [1])
    }

    /// 2026-10-04 のレビュー R3-2。よく使う項目そのもの(ホームも)を対象にできるので、規則がホームの標準のフォルダの名前を変えた。
    /// 本物の判定(`FileItems.isProtectedLocation`)は実際のホームのパスで答えるので、一時フォルダでは差し替えて確かめる
    /// (本物のホームを走査しない)。
    @Test("走査は macOS が要るフォルダの名前を変える候補にしない")
    func scannerLeavesProtectedLocationsAlone() throws {
        let temporary = try TemporaryDirectory("auto-rename-protected")
        let home = try temporary.directory("home")
        try temporary.directory("home/Movies [tag]")
        try temporary.directory("home/shelf [tag]")
        let text = AutoRename.RuleText(find: " [tag]", replaceWith: "", includesFolders: true)
        let plan = AutoRenamePlan(
            rules: [.init(id: UUID(), name: "1", text: text)],
            targets: [.init(id: UUID(), ruleIndex: 0, path: PlaceKey.spelling(of: home.path), includesSubfolders: false)]
        )
        let protected = PlaceKey.spelling(of: home.appendingPathComponent("Movies [tag]").path)
        let result = AutoRenameScanner.examine(
            folder: home.path, recursive: false, plan: plan, takesSnapshots: false, isProtected: { $0 == protected }
        )
        #expect(result.candidates.map(\.name) == ["shelf [tag]"])
        #expect(result.skips.isEmpty)
        // 本物の判定はホームの標準のフォルダを当てる(文字列だけ)。
        #expect(FileItems.isProtectedLocation(path: FileBrowserListing.realHomeDirectory().path + "/Movies"))
    }

    @Test("走査は、別の綴り(大文字小文字違い)で開いている本も候補にしない(2026-10-04 のレビューの R3-4)")
    func scannerMatchesOpenBooksIgnoringCase() throws {
        let temporary = try TemporaryDirectory("auto-rename-in-use-case")
        let shelf = try temporary.directory("shelf")
        try Data("x".utf8).write(to: shelf.appendingPathComponent("one [tag].zip"))
        try Data("x".utf8).write(to: shelf.appendingPathComponent("two [tag].zip"))
        let text = AutoRename.RuleText(find: " [tag]", replaceWith: "", includesFolders: true)
        let plan = AutoRenamePlan(
            rules: [.init(id: UUID(), name: "1", text: text)],
            targets: [.init(id: UUID(), ruleIndex: 0, path: PlaceKey.spelling(of: shelf.path), includesSubfolders: false)]
        )
        // ビューアは別の綴り(フォルダ名の大文字小文字違い)で開いている。大文字小文字を区別しないボリュームでは同じ本。
        let openSpelling = shelf.deletingLastPathComponent().appendingPathComponent("SHELF").appendingPathComponent("ONE [tag].zip").path
        let result = AutoRenameScanner.examine(
            folder: shelf.path, recursive: false, plan: plan, inUsePaths: [openSpelling], takesSnapshots: false,
            isProtected: { _ in false }
        )
        #expect(result.candidates.map(\.name) == ["two [tag].zip"])
        #expect(result.foldersWithItemsInUse == [PlaceKey.spelling(of: shelf.path)])
    }

    // MARK: - 名前の変更

    @Test("確認済みの対象では、今ある項目の名前をサブフォルダまで変え、実行ログに残す")
    func renamesExistingItemsOfConfirmedTargets() async throws {
        let harness = try Harness("existing")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        try harness.file("shelf/sub/two [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()

        #expect(await eventually { harness.exists("shelf/one.zip") && harness.exists("shelf/sub/two.zip") })
        #expect(!harness.exists("shelf/one [tag].zip"))
        // 実行ログはフォルダ 1 つぶんの結果ごとにまとめて書くので、名前が変わった直後にはまだ無いことがある。
        #expect(await eventually {
            harness.log.entries.contains { $0.originalName == "one [tag].zip" && $0.outcome == .renamed(newName: "one.zip") }
        })
    }

    @Test("未確認の対象は、変わる項目があれば確認を待ち、確認するまで変えない。変わる項目が無ければ黙って確認済みにする")
    func unconfirmedTargetsWaitForConfirmation() async throws {
        let harness = try Harness("confirm")
        let shelf = try harness.folder("shelf")
        let empty = try harness.folder("empty")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.favorites.add(empty)
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf, confirmed: false)
        let quiet = harness.addRule(find: " [tag]", replace: "", target: empty, confirmed: false)
        harness.service.start()
        let targetID = try #require(rule.targets.first?.id)

        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [targetID] })
        #expect(await eventually { harness.store.rule(withID: quiet.id)?.targets.first.map { $0.isConfirmed(for: quiet) } == true })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.exists("shelf/one [tag].zip"), "確認する前に変えた")

        let preview = try #require(await harness.service.preview(targetIDs: [targetID]))
        #expect(preview.map(\.newName) == ["one.zip"])
        harness.service.confirm(targetIDs: [targetID])
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    @Test("確認のシートの「名前を変更」は、見せた対象だけを、見せた規則のときだけ確認する(2026-10-04 の監査 TW-11)")
    func confirmingAPreviewOnlyCoversWhatWasShown() async throws {
        let harness = try Harness("confirm-preview")
        let shelf = try harness.folder("shelf")
        let later = try harness.folder("later")
        try harness.file("shelf/one [tag].zip")
        try harness.file("later/two [tag].zip")
        harness.favorites.add(shelf)
        harness.favorites.add(later)
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf, confirmed: false)
        harness.service.start()
        let shown = try #require(rule.targets.first?.id)
        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [shown] })

        // 開いた後で規則を変えた: 見せた一覧と違う変更になるので確認しない(呼び出し側は作り直して見せ直す)。
        let stale = try #require(await harness.service.previewForConfirmation(targetIDs: [shown]))
        #expect(stale.items.map(\.newName) == ["one.zip"])
        var edited = try #require(harness.store.rule(withID: rule.id))
        edited.replaceWith = " [x]"
        harness.store.update(rule: edited)
        #expect(!harness.service.confirm(stale))
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.confirmedSignature == nil)

        // 見せ直した一覧を確認する前に、同じ規則へ別の対象が足された(別のウインドウのファイルブラウザから)。
        let fresh = try #require(await harness.service.previewForConfirmation(targetIDs: [shown]))
        #expect(fresh.items.map(\.newName) == ["one [x].zip"])
        harness.store.add(
            target: AutoRenameTarget(path: later.path), anchors: AutoRenameService.anchors(for: later.path), toRule: rule.id
        )
        #expect(harness.service.confirm(fresh))
        #expect(await eventually { harness.exists("shelf/one [x].zip") })
        // 見せていない対象は確認していないので、その中の今ある項目は変えない。
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(600))
        #expect(harness.exists("later/two [tag].zip"), "プレビューに出ていない対象の項目を変えた")
        let added = try #require(harness.store.rule(withID: rule.id)?.targets.first { $0.path == PlaceKey.spelling(of: later.path) })
        #expect(added.confirmedSignature == nil)
    }

    /// 2026-10-04 のレビュー R1-1。計画が一致するかは確かめていたが、確認済みにしたのは開いた時点の確認待ちの写し全部だった。
    @Test("確認のシートを開いた後で使えなくなった対象は、「名前を変更」で確認済みにならず、使えるようになっても見せずに変えない")
    func confirmingAPreviewSkipsTargetsThatBecameUnavailable() async throws {
        let harness = try Harness("confirm-unavailable")
        let shelf = try harness.folder("shelf")
        let later = try harness.folder("later")
        try harness.file("shelf/one [tag].zip")
        try harness.file("later/two [tag].zip")
        harness.favorites.add(shelf)
        let laterFavorite = harness.favorites.add(later)
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf, confirmed: false)
        harness.store.add(target: AutoRenameTarget(path: later.path), anchors: AutoRenameService.anchors(for: later.path),
                          toRule: rule.id)
        let targets = try #require(harness.store.rule(withID: rule.id)?.targets)
        let shelfID = try #require(targets.first { $0.path == PlaceKey.spelling(of: shelf.path) }?.id)
        let laterID = try #require(targets.first { $0.path == PlaceKey.spelling(of: later.path) }?.id)
        harness.service.start()
        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [shelfID, laterID] })

        // シートを開いた(両方を見せた)後で、later が使えなくなった(取り出したボリューム。ここではよく使う項目から外す)。
        let opened = try #require(await harness.service.previewForConfirmation(targetIDs: [shelfID, laterID]))
        #expect(Set(opened.items.map(\.newName)) == ["one.zip", "two.zip"])
        harness.favorites.remove(id: laterFavorite.id)
        harness.service.refreshAvailability()
        #expect(await eventually { harness.service.availability[laterID] != .available })
        // 1 回目の「名前を変更」は計画が食い違うので確認しない。シートは同じ写しで一覧を作り直す(later は出ない)。
        #expect(!harness.service.confirm(opened))
        let rebuilt = try #require(await harness.service.previewForConfirmation(targetIDs: opened.targetIDs))
        #expect(rebuilt.items.map(\.newName) == ["one.zip"])
        #expect(harness.service.confirm(rebuilt))
        #expect(await eventually { harness.exists("shelf/one.zip") })
        let laterTarget = try #require(harness.store.rule(withID: rule.id)?.targets.first { $0.id == laterID })
        #expect(laterTarget.confirmedSignature == nil, "見せていない対象を確認済みにした")

        // 使えるようになっても、確認するまで中の今ある項目は変えない。
        harness.favorites.add(later)
        harness.service.refreshAvailability()
        #expect(await eventually { harness.service.availability[laterID] == .available })
        #expect(await eventually { harness.service.targetsAwaitingConfirmation.contains(laterID) })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(600))
        #expect(harness.exists("later/two [tag].zip"), "見せていない対象の項目を変えた")
    }

    @Test("取り込んだ規則は、変えるものが無くても確認を待ち、確認するまで後から届いた項目も変えない(2026-09-23 の 3 回目の監査の中 6)")
    func importedRulesWaitForReviewEvenWithoutChanges() async throws {
        let harness = try Harness("imported")
        let folder = try harness.folder("imported")
        harness.favorites.add(folder)
        harness.addRule(find: " [tag]", replace: "", target: folder, confirmed: true)
        // バックアップから戻した(確認の印は落ち、確認待ちの印が付く)。
        harness.store.importBackup(rules: harness.store.rules, replacingExisting: true)
        let target = try #require(harness.store.rules.first?.targets.first)
        #expect(target.confirmedSignature == nil)
        #expect(target.awaitsReviewAfterImport == true)
        harness.service.start()

        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [target.id] })
        try harness.file("imported/new [tag].zip")
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.exists("imported/new [tag].zip"), "確認する前に、取り込んだ規則が名前を変えた")
        #expect(harness.store.rules.first?.targets.first?.awaitsReviewAfterImport == true)

        harness.service.confirm(targetIDs: [target.id])
        #expect(harness.store.rules.first?.targets.first?.awaitsReviewAfterImport == nil)
        #expect(await eventually { harness.exists("imported/new.zip") })
    }

    @Test("新しく置かれた項目と、同じボリュームの中からフォルダごと移ってきた項目の中身を変える")
    func renamesNewItemsAndContentsOfMovedInFolders() async throws {
        let harness = try Harness("events")
        let shelf = try harness.folder("shelf")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        await harness.service.waitUntilIdle()

        try harness.file("shelf/new [tag].zip")
        #expect(await eventually { harness.exists("shelf/new.zip") })

        // 外で中身を作ってから、フォルダごと移す(中身のイベントは来ない ―― 検討メモ §9.1)。
        try harness.file("outside/series/inner [tag].zip")
        try FileManager.default.moveItem(
            at: harness.temporary.url.appendingPathComponent("outside/series"), to: shelf.appendingPathComponent("series")
        )
        #expect(await eventually { harness.exists("shelf/series/inner.zip") })
    }

    @Test("フォルダの名前は「フォルダの名前も変える」規則だけが変え、中身を変えてから変える。サブフォルダを含めなければ直下だけ")
    func folderRulesAndSubfolderScope() async throws {
        let harness = try Harness("folders")
        let shelf = try harness.folder("shelf")
        let flat = try harness.folder("flat")
        try harness.file("shelf/dir [tag]/page [tag].jpg")
        try harness.file("flat/top [tag].zip")
        try harness.file("flat/deep/inner [tag].zip")
        harness.favorites.add(shelf)
        harness.favorites.add(flat)
        harness.addRule(find: " [tag]", replace: "", target: shelf, includesFolders: true)
        harness.addRule(find: " [tag]", replace: "", target: flat, includesSubfolders: false)
        harness.service.start()

        #expect(await eventually { harness.exists("shelf/dir/page.jpg") })
        #expect(await eventually { harness.exists("flat/top.zip") })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.exists("flat/deep/inner [tag].zip"))
    }

    @Test("フォルダの名前も変える規則でも、規則の無いフォルダの名前は変えない(既定は OFF)")
    func foldersAreLeftAloneByDefault() async throws {
        let harness = try Harness("folders-off")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/dir [tag]/page.jpg")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.exists("shelf/dir [tag]/page.jpg"))
    }

    @Test("拡張子を置き換える規則と、テキストを追加する規則を順にかける")
    func extensionAndAddTextRules() async throws {
        let harness = try Harness("extension")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/book.zip")
        harness.favorites.add(shelf)
        var ext = harness.store.addRule()!
        ext.find = "zip"
        ext.replaceWith = "cbz"
        ext.replaceScope = .fileExtension
        harness.store.update(rule: ext)
        var add = harness.store.addRule()!
        add.operation = .addText
        add.addedText = "[x] "
        add.addPlacement = .beforeName
        harness.store.update(rule: add)
        for id in [ext.id, add.id] {
            harness.store.add(target: AutoRenameTarget(path: shelf.path), toRule: id)
        }
        harness.store.confirm(targetIDs: Set(harness.store.rules.flatMap(\.targets).map(\.id)))
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/[x] book.cbz") })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!harness.exists("shelf/[x] [x] book.cbz"), "付け直し続けた")
    }

    @Test("重なる名前は name 2 で避ける")
    func collisionsAreAvoided() async throws {
        let harness = try Harness("collision")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one.zip")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/one 2.zip") })
        #expect(harness.exists("shelf/one.zip"))
    }

    @Test("変え続ける規則は変えず、実行ログに 1 回だけ残す")
    func growingRuleIsLoggedOnce() async throws {
        let harness = try Harness("growing")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/a.zip")
        harness.favorites.add(shelf)
        harness.addRule(find: "a", replace: "aa", target: shelf)
        harness.service.start()
        #expect(await eventually { !harness.log.entries.isEmpty })
        harness.service.refreshAvailability(thenScanEverything: true)
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.exists("shelf/a.zip"))
        #expect(harness.log.entries.count == 1)
        guard case .skipped? = harness.log.entries.first?.outcome else {
            Issue.record("見送りとして残っていない")
            return
        }
    }

    @Test("実行ログから元の名前に戻すと、その項目は規則でまた変えない。別の項目に置き換わっていたら戻さない")
    func restoringFromTheLogExcludesTheItem() async throws {
        let harness = try Harness("restore")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        try harness.file("shelf/two [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/one.zip") && harness.exists("shelf/two.zip") })
        #expect(await eventually { harness.log.entries.filter(\.isRestorable).count == 2 })

        let one = try #require(harness.log.entries.first { $0.originalName == "one [tag].zip" })
        let two = try #require(harness.log.entries.first { $0.originalName == "two [tag].zip" })
        // two は名前を変えた後で別の項目に置き換える。
        try FileManager.default.removeItem(at: shelf.appendingPathComponent("two.zip"))
        try harness.file("shelf/two.zip")

        let problem = await harness.service.restore(entryIDs: [one.id, two.id])
        #expect(problem != nil)
        #expect(harness.exists("shelf/one [tag].zip"))
        #expect(harness.exists("shelf/two.zip"))
        #expect(harness.store.excludedPaths == [PlaceKey.spelling(of: shelf.appendingPathComponent("one [tag].zip").path)])
        #expect(harness.log.entries.first { $0.id == one.id }?.outcome == .restored(fromName: "one.zip"))

        // 規則をもう一度走らせても戻した名前は変えない。
        harness.service.refreshAvailability(thenScanEverything: true)
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.exists("shelf/one [tag].zip"))
    }

    /// 2026-10-04 の監査 TW-16。自動の改名は開いている本を飛ばすのに、「元の名前に戻す」だけが開いたまま名前を変えていた。
    @Test("実行ログから元の名前に戻すとき、ビューアで開いている本は戻さずにそう報告し、ほかの行は戻す")
    func restoringSkipsOpenBooks() async throws {
        let harness = try Harness("restore-open")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        try harness.file("shelf/two [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        #expect(await eventually { harness.log.entries.filter(\.isRestorable).count == 2 })
        let one = try #require(harness.log.entries.first { $0.originalName == "one [tag].zip" })
        let two = try #require(harness.log.entries.first { $0.originalName == "two [tag].zip" })

        harness.inUse = [shelf.appendingPathComponent("one.zip").path]
        let problem = await harness.service.restore(entryIDs: [one.id, two.id])
        #expect(problem != nil)
        #expect(harness.exists("shelf/one.zip"), "開いている本の名前を戻した")
        #expect(harness.exists("shelf/two [tag].zip"))
        #expect(harness.log.entries.first { $0.id == one.id }?.isRestorable == true)
        #expect(harness.store.excludedPaths == [PlaceKey.spelling(of: shelf.appendingPathComponent("two [tag].zip").path)])

        // 開いているフォルダの本の中の項目も、同じ規則(開いている本との照合)で戻さない。
        harness.inUse = [shelf.path]
        #expect(await harness.service.restore(entryIDs: [one.id]) != nil)
        #expect(harness.exists("shelf/one.zip"))
    }

    /// 2026-10-04 のレビュー R3-3。照合が実体の確かめ(FileSystem を待つ)より前だったので、待つ間に開いた本を戻していた。
    @Test("実行ログから元の名前に戻すとき、実体を確かめる間に開かれた本も戻さない")
    func restoringChecksOpenBooksRightBeforeRenaming() async throws {
        let harness = try Harness("restore-open-late")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        #expect(await eventually { harness.log.entries.filter(\.isRestorable).count == 1 })
        let one = try #require(harness.log.entries.first { $0.originalName == "one [tag].zip" })

        // `restore` はメインで動き、最初に手放すのは実体の確かめ(FileSystem)を待つところ。その前に積んだこの Task は、確かめから戻る前に
        // メインで走る(メインのキューは積んだ順)―― 別のウインドウで、確かめている間にその本を開いたのと同じ。
        let opened = shelf.appendingPathComponent("one.zip").path
        Task { harness.inUse = [opened] }
        let problem = await harness.service.restore(entryIDs: [one.id])
        #expect(harness.inUse == [opened])
        #expect(problem != nil)
        #expect(harness.exists("shelf/one.zip"), "確かめている間に開いた本の名前を戻した")
        #expect(harness.log.entries.first { $0.id == one.id }?.isRestorable == true)
        #expect(harness.store.excludedPaths.isEmpty)
    }

    /// 2026-09-21 の監査の L4。「元の名前に戻す」も名前の変更なのに、読み取り専用の間でも戻せていた。
    @Test("読み取り専用モードの間は、実行ログから元の名前に戻さず、そう報告する")
    func restoringIsRefusedInReadOnlyMode() async throws {
        let harness = try Harness("restore-read-only")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        #expect(await eventually { harness.log.entries.contains(where: \.isRestorable) })
        let one = try #require(harness.log.entries.first { $0.originalName == "one [tag].zip" })

        harness.preferences.fileBrowserReadOnly = true
        let problem = await harness.service.restore(entryIDs: [one.id])
        #expect(problem != nil)
        #expect(harness.exists("shelf/one.zip"))
        #expect(harness.store.excludedPaths.isEmpty)
        #expect(harness.log.entries.first { $0.id == one.id }?.isRestorable == true)
    }

    // MARK: - 変えない場面

    @Test("読み取り専用モードの間は変えず、OFF にしたら変える")
    func readOnlyModePauses() async throws {
        let harness = try Harness("read-only")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.preferences.fileBrowserReadOnly = true
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.service.isPausedForReadOnly)
        #expect(harness.exists("shelf/one [tag].zip"))

        harness.preferences.fileBrowserReadOnly = false
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    @Test("よく使う項目の外では止め、よく使う項目に戻されたら再開する")
    func outsideFavoritesPausesUntilReAdded() async throws {
        let harness = try Harness("favorites")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        let targetID = try #require(rule.targets.first?.id)
        #expect(await eventually { harness.service.availability[targetID] == .outsideFavorites })
        #expect(harness.exists("shelf/one [tag].zip"))
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.state == .enabled, "状態は変えない")

        harness.favorites.add(harness.temporary.url)
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    @Test("ビューアで開いている本は、閉じるまで変えない")
    func booksInUseWait() async throws {
        let harness = try Harness("in-use")
        let shelf = try harness.folder("shelf")
        let book = try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.inUse = [book.path]
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.exists("shelf/one [tag].zip"))
        harness.inUse = []
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    @Test("Finder のコピー中の印がある間は変えない")
    func finderCopyInProgressWaits() async throws {
        let harness = try Harness("finder-copy")
        let shelf = try harness.folder("shelf")
        let file = try harness.file("shelf/one [tag].zip")
        var info = [UInt8](repeating: 0, count: 32)
        info.replaceSubrange(0..<8, with: AutoRenameFileSystem.finderCopyMarker)
        #expect(setxattr(file.path, "com.apple.FinderInfo", info, info.count, 0, 0) == 0)
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(700))
        #expect(harness.exists("shelf/one [tag].zip"))
        #expect(removexattr(file.path, "com.apple.FinderInfo", 0) == 0)
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    @Test("確認待ちを調べている間に付け替わった対象は、見せていない項目があるのに確認済みにしない")
    func aTargetMovedWhileBeingCheckedIsNotConfirmed() async throws {
        let harness = try Harness("moved-while-checking")
        let library = try harness.folder("library")
        let first = try harness.folder("library/first")
        let second = try harness.folder("library/second")
        let moved = library.appendingPathComponent("moved")
        try harness.file("library/second/one [tag].zip")
        harness.favorites.add(library)
        harness.addRule(find: " [tag]", replace: "", target: first, confirmed: false)
        let rule = harness.addRule(find: " [tag]", replace: "", target: second, confirmed: false)
        let targetID = try #require(rule.targets.first?.id)
        var calls = 0
        harness.whileChecking = { [store = harness.store] in
            calls += 1
            guard calls == 2 else { return }  // 1 つ目の対象を調べ始めるとき
            try? FileManager.default.moveItem(at: second, to: moved)
            store.relocateTargets(using: FileSystemChange(relocations: [.init(from: second, to: moved)]), foundOutside: true)
        }
        harness.service.start()
        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [targetID] })
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.path == PlaceKey.spelling(of: moved.path))
        #expect(harness.exists("library/moved/one [tag].zip"))
    }

    @Test("調べている間に OFF にした規則は、見せていない項目があるのに確認済みにしない")
    func aRuleTurnedOffWhileBeingCheckedIsNotConfirmed() async throws {
        let harness = try Harness("off-while-checking")
        let library = try harness.folder("library")
        let first = try harness.folder("library/first"), second = try harness.folder("library/second")
        try harness.file("library/second/one [tag].zip")
        harness.favorites.add(library)
        harness.addRule(find: " [tag]", replace: "", target: first, confirmed: false)
        let rule = harness.addRule(find: " [tag]", replace: "", target: second, confirmed: false)
        func turn(on: Bool) {
            var changed = harness.store.rule(withID: rule.id)!
            changed.isEnabled = on
            harness.store.update(rule: changed)
        }
        var calls = 0
        harness.whileChecking = {
            calls += 1
            if calls == 2 { turn(on: false) }  // 1 つ目の対象を調べ始めるとき
        }
        harness.service.start()
        await harness.service.waitUntilIdle()
        #expect(calls > 2)
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.confirmedSignature == nil)
        turn(on: true)
        await harness.service.waitUntilIdle()
        #expect(harness.exists("library/second/one [tag].zip"))
    }

    @Test("名前を変え始めた後で規則を OFF にしたら、残りの項目は変えない")
    func turningARuleOffStopsTheRunningPass() async throws {
        let harness = try Harness("off-while-renaming")
        let library = try harness.folder("library")
        try harness.file("library/one [tag].zip")
        harness.favorites.add(library)
        let rule = harness.addRule(find: " [tag]", replace: "", target: library)
        harness.afterPlanning.run = { [unowned harness] in  // 計画を作った後、走査の前
            harness.afterPlanning.run = nil
            var off = harness.store.rule(withID: rule.id)!
            off.isEnabled = false
            harness.store.update(rule: off)
        }
        harness.service.start()
        #expect(await eventually { harness.store.rule(withID: rule.id)?.isEnabled == false })
        await harness.service.waitUntilIdle()
        #expect(harness.exists("library/one [tag].zip"))
    }

    @Test("有無を調べている間に付け替わった対象は、古い場所の結果で「見つからない」にしない")
    func aTargetMovedWhileBeingProbedStaysOn() async throws {
        let harness = try Harness("moved-while-probing")
        let library = try harness.folder("library")
        let shelf = try harness.folder("library/shelf")
        let moved = library.appendingPathComponent("moved")
        harness.favorites.add(library)
        let targetID = try #require(harness.addRule(find: " [tag]", replace: "", target: shelf).targets.first?.id)
        harness.service.start()
        #expect(await eventually { harness.service.availability[targetID] == .available })
        // 1 回目の「無い」の後、確かめ直している最中に付け替わる。
        harness.whileProbing = { [unowned harness] in
            guard harness.service.availability[targetID] == .missing else { return }
            harness.whileProbing = nil
            harness.store.relocateTargets(using: FileSystemChange(relocations: [.init(from: shelf, to: moved)]), foundOutside: true)
        }
        try FileManager.default.moveItem(at: shelf, to: moved)
        #expect(await eventually { harness.whileProbing == nil && harness.service.availability[targetID] != .missing })
        #expect(harness.store.rules[0].targets.map(\.state) == [.enabled])
        #expect(harness.store.rules[0].targets.map(\.path) == [PlaceKey.spelling(of: moved.path)])
    }

    // MARK: - 見つからない対象

    @Test("フォルダが消えたら、置いた時間の後にその対象だけを OFF にし、移動先を提案する。更新すると元の状態に戻り確認し直す")
    func missingTargetIsTurnedOffAndMoveIsSuggested() async throws {
        let harness = try Harness("missing")
        let library = try harness.folder("library")
        let shelf = try harness.folder("library/shelf")
        let other = try harness.folder("library/keep")
        try harness.file("library/shelf/one.zip")
        harness.favorites.add(library)
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.addRule(find: " [tag]", replace: "", target: other)
        harness.service.start()
        let targetID = try #require(rule.targets.first?.id)
        #expect(await eventually { harness.service.availability[targetID] == .available })

        try FileManager.default.moveItem(at: shelf, to: library.appendingPathComponent("moved"))
        #expect(await eventually { harness.store.rule(withID: rule.id)?.targets.first?.state == .disabledMissing })
        #expect(harness.store.rules[1].targets.first?.state == .enabled, "ほかの対象は変えない")
        #expect(await eventually { harness.service.moveSuggestions.first?.status == .updatable })
        let suggestion = try #require(harness.service.moveSuggestions.first)
        #expect(suggestion.foundPath == PlaceKey.spelling(of: library.appendingPathComponent("moved").path))

        await harness.service.applyMoveSuggestions([suggestion])
        let updated = try #require(harness.store.rule(withID: rule.id)?.targets.first)
        #expect(updated.path == PlaceKey.spelling(of: library.appendingPathComponent("moved").path))
        #expect(updated.state == .enabled)
        #expect(await eventually { harness.service.moveSuggestions.isEmpty })
    }

    @Test("ゴミ箱へ入れたフォルダは更新できない提案になる。同じ場所に戻っても自動では ON にしない")
    func trashedTargetIsNotUpdatable() async throws {
        let harness = try Harness("trash")
        let library = try harness.folder("library")
        let shelf = try harness.folder("library/shelf")
        harness.favorites.add(library)
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        try FileManager.default.createDirectory(at: library.appendingPathComponent(".Trash"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: shelf, to: library.appendingPathComponent(".Trash/shelf"))
        #expect(await eventually { harness.service.moveSuggestions.first?.status == .inTrash })

        try FileManager.default.moveItem(at: library.appendingPathComponent(".Trash/shelf"), to: shelf)
        harness.service.refreshAvailability()
        await harness.service.waitUntilIdle()
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.state == .disabledMissing)
    }

    /// 2026-12-13: 移った先は対象の記録(窓口 C)のブックマークを `ItemStatus.judge` で割り出す。消えたものは「見つからない」。
    @Test("消したフォルダは見つからない提案(移った先なし)。お気に入りの外へ移したものは更新できない提案")
    func deletedAndOutsideTargetsAreNotUpdatable() async throws {
        let harness = try Harness("deleted")
        let library = try harness.folder("library")
        let elsewhere = try harness.folder("elsewhere")
        let gone = try harness.folder("library/gone")
        let away = try harness.folder("library/away")
        harness.favorites.add(library)
        harness.addRule(find: " [tag]", replace: "", target: gone)
        harness.addRule(find: " [tag]", replace: "", target: away)
        harness.service.start()
        try FileManager.default.removeItem(at: gone)
        try FileManager.default.moveItem(at: away, to: elsewhere.appendingPathComponent("away"))

        #expect(await eventually { harness.service.moveSuggestions.count == 2 })
        let suggestions = harness.service.moveSuggestions
        let deleted = try #require(suggestions.first { $0.originalPath.hasSuffix("/library/gone") })
        #expect(deleted.status == .notFound)
        #expect(deleted.foundPath == nil)
        let moved = try #require(suggestions.first { $0.originalPath.hasSuffix("/library/away") })
        #expect(moved.status == .outsideFavorites)
        #expect(moved.foundPath == PlaceKey.spelling(of: elsewhere.appendingPathComponent("away").path))
    }

    @Test("登録したときと別のボリュームの上なら、フォルダが無くても削除扱いにしない")
    func otherVolumeIsNotConnectedRatherThanMissing() async throws {
        let harness = try Harness("volume")
        let library = try harness.folder("library")
        harness.favorites.add(library)
        var rule = harness.store.addRule()!
        rule.find = "x"
        harness.store.update(rule: rule)
        let target = AutoRenameTarget(path: library.appendingPathComponent("gone").path)
        harness.store.add(target: target, anchors: BookRowAnchors(mountVolume: "another-volume"), toRule: rule.id)
        harness.service.start()
        #expect(await eventually { harness.service.availability[target.id] == .volumeNotConnected })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(500))
        harness.service.refreshAvailability()
        await harness.service.waitUntilIdle()
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.state == .enabled)
    }

    @Test("権限の無い対象は止めるだけで OFF にしない")
    func noAccessPauses() async throws {
        let harness = try Harness("access")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.access = false
        let rule = harness.addRule(find: " [tag]", replace: "", target: shelf)
        harness.service.start()
        let targetID = try #require(rule.targets.first?.id)
        #expect(await eventually { harness.service.availability[targetID] == .noAccess })
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.exists("shelf/one [tag].zip"))
        #expect(harness.store.rule(withID: rule.id)?.targets.first?.state == .enabled)
    }

    // MARK: - 止める・また動かす(環境設定「ファイルブラウザを有効にする」。2026-09-21 の監査 .claude/plans/feature-toggle-audit.md の F1・F2)

    @Test("止まっている間は、外から状態の読み直しやイベントが届いても何もしない。公開している値も空にする")
    func doesNothingWhileStopped() async throws {
        let harness = try Harness("stopped")
        let shelf = try harness.folder("shelf")
        let pending = try harness.folder("pending")
        try harness.file("pending/old [tag].zip")
        harness.favorites.add(shelf)
        harness.favorites.add(pending)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        let unconfirmed = harness.addRule(find: " [tag]", replace: "", target: pending, confirmed: false)
        harness.service.start()
        #expect(await eventually { harness.service.targetsAwaitingConfirmation == [unconfirmed.targets[0].id] })
        await harness.service.waitUntilIdle()
        #expect(!harness.service.availability.isEmpty)

        harness.service.stop()
        #expect(!harness.service.isStarted)
        #expect(harness.service.availability.isEmpty)
        #expect(harness.service.targetsAwaitingConfirmation.isEmpty)

        // 設定ウインドウの「アクセスを許可」・移動の提案の「更新」が呼ぶ口と、遅れて届いた FSEvents。
        try harness.file("shelf/new [tag].zip")
        harness.service.refreshAvailability()
        harness.service.refreshAvailability(thenScanEverything: true)
        harness.service.handle([.init(path: shelf.appendingPathComponent("new [tag].zip").path, mustScanSubdirectories: false)])
        harness.service.handle([.init(path: shelf.path, mustScanSubdirectories: true)])
        await harness.service.waitUntilIdle()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.exists("shelf/new [tag].zip"), "止まっている間に名前を変えた")
        #expect(harness.service.availability.isEmpty)
        #expect(!harness.service.hasPendingRechecks)

        // また動かすと、止まっている間に置かれた項目を拾う。
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/new.zip") })
    }

    @Test("走査を予約した直後に止めても、また動かせば走査する(取り消した予約が残って二度と走らなくならない)")
    func restartsAfterStoppingWithScheduledWork() async throws {
        let harness = try Harness("restart")
        let shelf = try harness.folder("shelf")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)
        // 予約が確実に残っているうちに止められるよう、まとめる時間を長くする。
        harness.service.coalescingDelay = 0.5
        harness.service.start()
        await harness.service.waitUntilIdle()

        try harness.file("shelf/one [tag].zip")
        harness.service.handle([.init(path: shelf.appendingPathComponent("one [tag].zip").path, mustScanSubdirectories: false)])
        harness.service.stop()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(700))
        #expect(harness.exists("shelf/one [tag].zip"), "止めた後に予約が走った")

        harness.service.coalescingDelay = 0.05
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/one.zip") })
        // 再開した後の FSEvents でも走る(予約の変数が取り消した Task を指したままだと、ここが動かない)。
        await harness.service.waitUntilIdle()
        try harness.file("shelf/two [tag].zip")
        #expect(await eventually { harness.exists("shelf/two.zip") })
    }

    @Test("状態を確かめている最中に止めると、その結果で監視や走査を始めない。すぐ動かし直しても二重にならず動く")
    func stoppingDuringTheAvailabilityPass() async throws {
        let harness = try Harness("mid-pass")
        let shelf = try harness.folder("shelf")
        try harness.file("shelf/one [tag].zip")
        harness.favorites.add(shelf)
        harness.addRule(find: " [tag]", replace: "", target: shelf)

        // start の直後は最初のパスが FileSystem の上で待っている。
        harness.service.start()
        harness.service.stop()
        // 待ち: 起きないこと(何も起きないのを確かめる間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.exists("shelf/one [tag].zip"), "止めた後に名前を変えた")
        #expect(harness.service.availability.isEmpty)

        harness.service.start()
        harness.service.stop()
        harness.service.start()
        #expect(await eventually { harness.exists("shelf/one.zip") })
    }

    // MARK: - 保存

    @Test("元の名前に戻した除外は、親の名前の変更・移動に付いていき、項目自身の名前の変更では外れる(2026-09-22 の監査)")
    func excludedPathsFollowAncestorsButNotOwnRenames() throws {
        let suite = PreferencesSuite(label: "auto-rename-excluded")
        let records = try TestItemRecords.make()
        let store = AutoRenameStore(defaults: suite.defaults, records: records)
        store.exclude(path: "/Volumes/X/shelf/kept.cbz")
        store.exclude(path: "/Volumes/X/shelf/renamed.cbz")
        store.exclude(path: "/Volumes/X/other/moved.cbz")

        store.relocateExcludedPaths(using: FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/Volumes/X/shelf"), to: URL(fileURLWithPath: "/Volumes/X/shelf-2")),
            .init(from: URL(fileURLWithPath: "/Volumes/X/shelf-2/renamed.cbz"), to: URL(fileURLWithPath: "/Volumes/X/shelf-2/new-name.cbz")),
            .init(from: URL(fileURLWithPath: "/Volumes/X/other/moved.cbz"), to: URL(fileURLWithPath: "/Volumes/X/elsewhere/moved.cbz")),
        ]))

        #expect(store.excludedPaths == ["/Volumes/X/shelf-2/kept.cbz", "/Volumes/X/shelf/renamed.cbz", "/Volumes/X/elsewhere/moved.cbz"])
        #expect(AutoRenameStore(defaults: suite.defaults, records: records).excludedPaths == store.excludedPaths)
    }

    @Test("対象フォルダはアプリの中での名前の変更に付いていき、確認済みなら確認の印も付け直す(2026-09-22 の監査)")
    func targetsFollowInAppRenames() throws {
        let suite = PreferencesSuite(label: "auto-rename-relocate")
        let records = try TestItemRecords.make()
        let store = AutoRenameStore(defaults: suite.defaults, records: records)
        let temporary = try TemporaryDirectory("auto-rename-relocate")
        let folder = try temporary.directory("target")
        var rule = try #require(store.addRule())
        rule.find = "a"
        store.update(rule: rule)
        let current = try #require(store.rule(withID: rule.id))
        var target = AutoRenameTarget(path: folder.path)
        target.confirmedSignature = target.signature(for: current)
        let bookmark = Data("bookmark".utf8)
        #expect(store.add(target: target, anchors: BookRowAnchors(bookmarkData: bookmark, mountVolume: "VOLUME-1"), toRule: rule.id))
        let renamed = temporary.file("target-renamed")
        // 知らせは対象を登録したときと同じ綴りで届く(アプリの中では、よく使う項目の中のフォルダに `/private` は付かない)。
        // TemporaryDirectory は実体の `/private/var/…` を返すが、対象は `PlaceKey.spelling(of:)` で `/var/…` に揃えて持つので、
        // `/private/var/…` のまま知らせると当たらなかった(サンドボックスの無い CI でだけ落ちた。2026-09-23)。
        let spelledFolder = URL(fileURLWithPath: PlaceKey.spelling(of: folder.path), isDirectory: true)

        // 記録は呼ぶ側が、答えの組で付け替える(AppStores.relocateSettings)。
        let moves = store.relocateTargets(using: FileSystemChange(relocations: [.init(from: spelledFolder, to: renamed)]))
        #expect(moves == [target.path: PlaceKey.spelling(of: renamed.path)])
        records.rekey(moves)

        let relocated = try #require(store.rules.first?.targets.first)
        #expect(relocated.path == PlaceKey.spelling(of: renamed.path))
        #expect(relocated.confirmedSignature == relocated.signature(for: try #require(store.rule(withID: rule.id))))
        // 対象フォルダの記録(窓口 C)も付いていく。同じボリュームの中なのでボリュームの記録も残る。
        let anchors = try #require(records.anchorsNow(for: [relocated.path])[relocated.path])
        #expect(anchors.mountVolume == "VOLUME-1")
        #expect(anchors.bookmarkData == bookmark)
        #expect(records.anchorsNow(for: [target.path])[target.path] == nil)
    }

    @Test("以前の書き方(`/private/var/…`)で残っている対象も、同じ場所の対象として扱う")
    func aTargetInAnotherSpellingIsTheSameTarget() throws {
        let suite = PreferencesSuite(label: "auto-rename-spelling")
        var rule = AutoRenameRule()
        rule.targets = [AutoRenameTarget(path: "/private/var/qoo-spelling")]
        suite.defaults.encode([rule], forKey: AutoRenameStore.defaultsKey)
        let store = AutoRenameStore(defaults: suite.defaults, records: try TestItemRecords.make())
        #expect(store.ruleContains(path: "/var/qoo-spelling", ruleID: rule.id))
        #expect(!store.add(target: AutoRenameTarget(path: "/var/qoo-spelling"), toRule: rule.id))
        store.removeTarget(path: "/var/qoo-spelling", fromRule: rule.id)
        #expect(store.rules[0].targets.isEmpty)
    }

    @Test("以前の規則の対象ごとのボリュームとブックマークは、記録(窓口 C)へ移り、規則の JSON からは消える(2026-12-13)")
    func legacyTargetAnchorsMoveIntoRecords() async throws {
        let suite = PreferencesSuite(label: "auto-rename-legacy")
        let records = try TestItemRecords.make()
        let temporary = try TemporaryDirectory("auto-rename-legacy")
        let folder = try temporary.directory("target")
        let path = PlaceKey.spelling(of: folder.path)
        // 以前の版が書いた JSON(対象がボリュームとスコープの無いブックマークを持つ)。
        var legacy = AutoRenameTarget(path: path)
        legacy.volumeUUID = "VOLUME-OLD"
        legacy.bookmark = try URL(fileURLWithPath: path, isDirectory: true)
            .bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        var rule = AutoRenameRule()
        rule.find = "a"
        rule.targets = [legacy]
        suite.defaults.set(try JSONEncoder().encode([rule]), forKey: AutoRenameStore.defaultsKey)

        let store = AutoRenameStore(defaults: suite.defaults, records: records)
        // ボリュームは作った時点で移る(実行役が最初に対象を確かめるより前)。
        #expect(records.anchorsNow(for: [path])[path]?.mountVolume == "VOLUME-OLD")
        #expect(store.rules.first?.targets.first?.volumeUUID == nil)
        // ブックマークは作り直して移る(記録のブックマークはどれもセキュリティスコープ付き)。
        await store.adoptLegacyBookmarks()
        let data = try #require(records.anchorsNow(for: [path])[path]?.bookmarkData)
        #expect(data != legacy.bookmark)
        #expect(store.rules.first?.targets.first?.bookmark == nil)
        // 保存した JSON からも消える。
        let reloaded = AutoRenameStore(defaults: suite.defaults, records: records)
        #expect(reloaded.rules.first?.targets.first?.volumeUUID == nil)
        #expect(reloaded.rules.first?.targets.first?.bookmark == nil)
        #expect(reloaded.targetPaths == [path])
    }

    @Test("規則を OFF にすると確認の印が消える。保存して読み直せば同じ")
    func storePersistsAndClearsConfirmation() throws {
        let suite = PreferencesSuite(label: "auto-rename-store")
        let records = try TestItemRecords.make()
        let store = AutoRenameStore(defaults: suite.defaults, records: records)
        var rule = try #require(store.addRule())
        rule.find = "a"
        store.update(rule: rule)
        var target = AutoRenameTarget(path: "/Volumes/X/A")
        target.confirmedSignature = target.signature(for: try #require(store.rule(withID: rule.id)))
        #expect(store.add(target: target, toRule: rule.id))
        #expect(!store.add(target: AutoRenameTarget(path: "/Volumes/X/A/"), toRule: rule.id), "同じパスは足さない")

        var disabled = try #require(store.rule(withID: rule.id))
        disabled.isEnabled = false
        store.update(rule: disabled)
        #expect(store.rules.first?.targets.first?.confirmedSignature == nil)

        let reloaded = AutoRenameStore(defaults: suite.defaults, records: records)
        #expect(reloaded.rules == store.rules)
        for _ in 1..<AutoRename.maxRules { store.addRule() }
        #expect(store.addRule() == nil, "上限")
    }
}
