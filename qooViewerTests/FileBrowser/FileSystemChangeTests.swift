import AppKit
import Combine
import Foundation
import Testing

@testable import qooViewer

/// アプリ自身がファイルを動かした知らせ(Services/FileOperations/FileSystemChange.swift、2026-09-19 の監査)。
///
/// 見るのは (1) 知らせの中身の読み方、(2) エンジン(`FileOperationService`)が済んだ分を漏れなく知らせること、
/// (3) ファイルブラウザの状態が、別のウインドウの操作で読み直す・表示中のフォルダの名前の変更に付いていくこと。
/// 状態はどれも `activate` しない(FSEvents を張らない)ので、読み直しは知らせだけが起こす。ただし読み直すのは
/// 「見えている」状態だけなので、`makeVisibleWithoutWatching` で見えていることにする。
@MainActor
struct FileSystemChangeTests {
    // MARK: 知らせの中身

    @Test("移った先のパスは、起きた順に当てはめる。祖先が移っていれば配下も移る")
    func relocatedPathFollowsChainsAndAncestors() {
        let change = FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/v/a"), to: URL(fileURLWithPath: "/v/b")),
            .init(from: URL(fileURLWithPath: "/v/b"), to: URL(fileURLWithPath: "/w/c")),
        ])
        #expect(change.relocatedPath(for: "/v/a") == "/w/c")
        #expect(change.relocatedPath(for: "/v/a/inner/book.zip") == "/w/c/inner/book.zip")
        #expect(change.relocatedPath(for: "/v/ab") == nil, "名前の途中までしか一致しないパスを動かした")
        #expect(change.relocatedPath(for: "/v/other") == nil)
        #expect(change.displaces("/v/a/inner"))
        #expect(!change.displaces("/w/c"))
    }

    @Test("索引で引く付け替え(relocator)は、組を順になめる relocatedPath と同じ答えを返す(起きた順・同じ時点の写しの両方。2026-10-05 の効率の監査)")
    func relocatorMatchesRelocatedPath() {
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let names = ["a", "b", "c", "ab", "a b", "d"]
        func randomPath() -> String {
            let depth = 1 + next(4)
            return "/" + (0..<depth).map { _ in names[next(names.count)] }.joined(separator: "/")
        }
        for round in 0..<200 {
            let relocations = (0..<(1 + next(8))).map { _ in
                FileSystemChange.Relocation(from: URL(fileURLWithPath: randomPath()), to: URL(fileURLWithPath: randomPath()))
            }
            var change = FileSystemChange(relocations: relocations)
            change.relocationsAreSimultaneous = round % 2 == 1
            let relocator = change.relocator()
            for _ in 0..<30 {
                let path = randomPath() + (next(3) == 0 ? "/" : "")
                #expect(relocator.relocatedPath(for: path) == change.relocatedPath(for: path), "\(relocations) \(path)")
            }
            #expect(relocator.relocatedPath(for: "/") == change.relocatedPath(for: "/"))
        }
        // 根(/)そのものが移ったとき(起こりえないが、祖先の辿りの終わりを確かめる)。
        let root = FileSystemChange(relocations: [.init(from: URL(fileURLWithPath: "/"), to: URL(fileURLWithPath: "/x"))])
        #expect(root.relocator().relocatedPath(for: "/a/b") == root.relocatedPath(for: "/a/b"))
    }

    @Test("読み直すのは、直下が変わった・直下のフォルダの中身が変わった・自身か祖先が無くなったフォルダだけ")
    func requiresReloadCoversChildrenGrandchildrenAndDisplacement() {
        let change = FileSystemChange(
            removed: [URL(fileURLWithPath: "/v/gone")], created: [URL(fileURLWithPath: "/v/shelf/sub/new.zip")]
        )
        #expect(change.requiresReload(ofFolderAt: "/v/shelf/sub"), "直下にできた")
        #expect(change.requiresReload(ofFolderAt: "/v/shelf"), "直下のフォルダの変更日が変わった")
        #expect(!change.requiresReload(ofFolderAt: "/v/shelf/other"))
        #expect(change.requiresReload(ofFolderAt: "/v"), "直下の項目が消えた")
        #expect(change.requiresReload(ofFolderAt: "/v/gone/inner"), "祖先が消えた")
        #expect(!change.requiresReload(ofFolderAt: "/elsewhere"))
    }

    @Test("本に関わる変更か: 本そのもの・祖先・本の中が変わったときだけ(実体の確かめ直しを絞る。2026-09-25)")
    func touchesAnyBookCoversTheBookItsAncestorsAndItsContents() {
        let books: Set<String> = ["/v/shelf/book.zip", "/v/shelf/folder-book"]
        // 本そのものが移った(付け替えの後の新しいパスでも当たる)。
        #expect(FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/v/shelf/book.zip"), to: URL(fileURLWithPath: "/v/other/book.zip")),
        ]).touchesAny(of: books))
        #expect(FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/v/old.zip"), to: URL(fileURLWithPath: "/v/shelf/book.zip")),
        ]).touchesAny(of: books))
        // 本の入ったフォルダごとゴミ箱へ。
        #expect(FileSystemChange(removed: [URL(fileURLWithPath: "/v/shelf")]).touchesAny(of: books))
        // フォルダの本の中に項目ができた(フォルダの更新日時が変わる)。
        #expect(FileSystemChange(created: [URL(fileURLWithPath: "/v/shelf/folder-book/001.png")]).touchesAny(of: books))
        // 置き換え・ゴミ箱との出入りも数える。
        #expect(FileSystemChange(replaced: [URL(fileURLWithPath: "/v/shelf/book.zip")]).touchesAny(of: books))
        var returned = FileSystemChange()
        returned.returnedFromTrash = [
            .init(from: URL(fileURLWithPath: "/Trash/book.zip"), to: URL(fileURLWithPath: "/v/shelf/book.zip")),
        ]
        #expect(returned.touchesAny(of: books))
        // 関わらない変更: 隣の項目・名前の途中まで一致するパス・別の場所。
        #expect(!FileSystemChange(created: [URL(fileURLWithPath: "/v/shelf/notes.txt")]).touchesAny(of: books))
        #expect(!FileSystemChange(removed: [URL(fileURLWithPath: "/v/shelf/book.zip.bak")]).touchesAny(of: books))
        #expect(!FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/w/a"), to: URL(fileURLWithPath: "/w/b")),
        ]).touchesAny(of: books))
        #expect(!FileSystemChange(created: [URL(fileURLWithPath: "/v/shelf/x")]).touchesAny(of: []))
    }

    @Test("箱は続けて届いた知らせを起きた順のまま 1 つにまとめて配る")
    func centerCoalescesInOrder() {
        let center = FileSystemChangeCenter()
        var received: [FileSystemChange] = []
        let subscription = center.changes.sink { received.append($0) }
        defer { subscription.cancel() }
        let a = URL(fileURLWithPath: "/v/a"), b = URL(fileURLWithPath: "/v/b"), c = URL(fileURLWithPath: "/v/c")
        center.report(FileSystemChange(relocations: [.init(from: a, to: b)]))
        center.report(FileSystemChange(relocations: [.init(from: b, to: c)]))
        center.report(FileSystemChange())
        center.flush()
        center.flush()
        #expect(received.count == 1)
        #expect(received.first?.relocatedPath(for: "/v/a") == "/v/c")
    }

    @Test("アプリの外での移動の知らせはまとめず、同じ時点の写しのまま配る(まとめると印が落ちてつないで当てていた。段 6)")
    func centerKeepsFoundChangesApart() {
        let center = FileSystemChangeCenter()
        var received: [FileSystemChange] = []
        let subscription = center.changes.sink { received.append($0) }
        defer { subscription.cancel() }
        let a = URL(fileURLWithPath: "/v/a"), b = URL(fileURLWithPath: "/v/b"), c = URL(fileURLWithPath: "/v/c")
        center.report(FileSystemChange(created: [a]))
        center.report(.foundOutsideTheApp([.init(from: a, to: b), .init(from: b, to: c)]))
        center.flush()
        #expect(received.count == 2)
        #expect(received.first?.isFoundOutsideTheApp == false)
        #expect(received.last?.isFoundOutsideTheApp == true)
        #expect(received.last?.relocatedPath(for: "/v/a") == "/v/b", "同じ時点の写しなのでつながない")
    }

    // MARK: エンジン

    @Test("エンジンは、済んだ操作を種類ごとに知らせる(作った・移した・名前を変えた・ゴミ箱へ送った・戻した)")
    func serviceReportsEveryKindOfChange() async throws {
        let temporary = try TemporaryDirectory("fs-change-service")
        let root = try temporary.directory("root")
        let other = try temporary.directory("other")
        let trash = try temporary.directory("PseudoTrash")
        let file = root.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        let center = FileSystemChangeCenter()
        var received = FileSystemChange()
        let subscription = center.changes.sink { received.merge($0) }
        defer { subscription.cancel() }
        let service = FileOperationService(environment: .pseudoTrash(at: trash), changeObserver: { center.report($0) })

        let folder = try await service.createDirectory(at: root.appendingPathComponent("made", isDirectory: true))
        let copied = try await service.copy([file], to: other)
        let renamed = try await service.rename(file, to: "b.txt")
        let moved = try await service.move([renamed.renamed], to: folder)
        let trashed = try await service.trash([try #require(copied.receipts.first).destination])
        let restored = await service.restoreFromTrash(trashed.receipts)
        center.flush()

        #expect(received.created.map(\.path) == [folder.path, other.appendingPathComponent("a.txt").path, other.appendingPathComponent("a.txt").path])
        #expect(restored.restored.count == 1)
        #expect(received.removed.map(\.path) == [other.appendingPathComponent("a.txt").path])
        let finalPath = try #require(moved.receipts.first).destination.path
        #expect(received.relocatedPath(for: file.path) == finalPath)
        #expect(received.relocations.count == 2)
    }

    @Test("早い除外(mayAffect)は祖先を辿って、移った元・消えた項目の配下だけを拾う(2026-09-23 の 3 回目の監査の低)")
    func mayAffectFollowsAncestors() {
        let change = FileSystemChange(
            relocations: [.init(from: URL(fileURLWithPath: "/V/A"), to: URL(fileURLWithPath: "/V/B"))],
            removed: [URL(fileURLWithPath: "/V/Gone/")]
        )
        let displaced = change.displacedPathSet
        #expect(FileSystemChange.mayAffect("/V/A", displaced: displaced))
        #expect(FileSystemChange.mayAffect("/V/A/book.cbz", displaced: displaced))
        #expect(FileSystemChange.mayAffect("/V/Gone/x/y.zip", displaced: displaced))
        #expect(!FileSystemChange.mayAffect("/V/AB/book.cbz", displaced: displaced))
        #expect(!FileSystemChange.mayAffect("/V", displaced: displaced))
        #expect(!FileSystemChange.mayAffect("/", displaced: displaced))
        #expect(!FileSystemChange.mayAffect("/V/A", displaced: []))
    }

    @Test("「置き換える」で移した・写した行き先は、replaced として知らせる(保存データの付け替え役が古い本の分を消すため)")
    func serviceReportsReplacedDestinations() async throws {
        let temporary = try TemporaryDirectory("fs-change-replace")
        let source = try temporary.directory("source")
        let destination = try temporary.directory("destination")
        let trash = try temporary.directory("PseudoTrash")
        for folder in [source, destination] { try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt")) }
        try Data("b".utf8).write(to: source.appendingPathComponent("b.txt"))
        let center = FileSystemChangeCenter()
        var received = FileSystemChange()
        let subscription = center.changes.sink { received.merge($0) }
        defer { subscription.cancel() }
        let service = FileOperationService(environment: .pseudoTrash(at: trash), changeObserver: { center.report($0) })

        _ = try await service.move([source.appendingPathComponent("a.txt"), source.appendingPathComponent("b.txt")],
                                   to: destination, options: FileOperationOptions(conflictPolicy: .replace))
        center.flush()

        #expect(received.replaced.map(\.lastPathComponent) == ["a.txt"], "置き換えなかった b.txt まで replaced に入った")
        #expect(received.relocations.count == 2)
        // ゴミ箱へ行った置き換えられた項目は、行き先 → ゴミ箱の中として知らせる(保存データはそこへ付いていく。中 1)。
        let intoTrash = try #require(received.replacedIntoTrash.first)
        #expect(received.replacedIntoTrash.count == 1)
        #expect(intoTrash.from == destination.appendingPathComponent("a.txt"))
        #expect(MountTable.path(MountTable.comparable(intoTrash.to.path), isAtOrUnder: MountTable.comparable(trash.path)))
    }

    // MARK: ファイルブラウザの状態

    @Test("別のウインドウの操作で、同じフォルダを表示している一覧も読み直す(FSEvents が無くても)")
    func anotherWindowsOperationReloadsThisList() async throws {
        let fixture = try Fixture("fs-change-windows")
        let a = fixture.makeState()
        let b = fixture.makeState()
        a.navigate(to: fixture.root)
        b.navigate(to: fixture.root)
        await a.settle()
        await b.settle()
        b.makeVisibleWithoutWatching()
        #expect(b.entries.map(\.url.lastPathComponent) == ["inner", "a.txt"])

        let target = try #require(a.entries.first { $0.url.lastPathComponent == "a.txt" })
        await a.operations.moveToTrash([target]).value
        await b.settle()
        #expect(b.entries.map(\.url.lastPathComponent) == ["inner"], "別のウインドウの一覧にゴミ箱へ送った項目が残った")

        // 取り消しで戻っても同じ。
        await a.operations.undo().value
        await b.settle()
        #expect(b.entries.map(\.url.lastPathComponent) == ["inner", "a.txt"])
    }

    @Test("表示中のフォルダの祖先の名前が変わったら、退避せずに付いていく。戻るの履歴も付け替える")
    func theDisplayedFolderFollowsARenamedAncestor() async throws {
        // 監査の M1: FSEvents は祖先の変化を知らせないので、以前はもう無いフォルダの一覧を出し続けた。
        let fixture = try Fixture("fs-change-follow")
        let a = fixture.makeState()
        let b = fixture.makeState()
        a.navigate(to: fixture.root)
        await a.settle()
        b.navigate(to: fixture.inner)
        b.navigate(to: fixture.leaf)
        await b.settle()
        b.makeVisibleWithoutWatching()

        let target = try #require(a.entries.first { $0.url.lastPathComponent == "inner" })
        await a.operations.rename(target, to: "renamed").value
        await b.settle()

        let renamedLeaf = fixture.root.appendingPathComponent("renamed/leaf")
        #expect(b.currentFolder?.path == renamedLeaf.path)
        #expect(b.loadError == nil)
        #expect(b.entries.map(\.url.lastPathComponent) == ["x.txt"])
        b.goBack()
        await b.settle()
        #expect(b.currentFolder?.path == fixture.root.appendingPathComponent("renamed").path, "戻るの履歴が古いパスのまま")
    }

    @Test("ファイルブラウザの最後のフォルダ(K17)は、そのフォルダを出している窓が付いていったときだけ新しいパスに書き換わる(db-access の台帳 B:E5 の画面の状態。2026-12-07 段 0)")
    func theLastFolderFollowsOnlyThroughAnOpenWindow() async throws {
        let fixture = try Fixture("fs-change-last-folder")
        let a = fixture.makeState()
        a.navigate(to: fixture.leaf)
        await a.settle()
        a.makeVisibleWithoutWatching()
        #expect(fixture.suite.defaults.string(forKey: "qooViewer.fileBrowser.lastFolderPath") == fixture.leaf.path)

        let operator_ = fixture.makeState()
        operator_.navigate(to: fixture.root)
        await operator_.settle()
        let target = try #require(operator_.entries.first { $0.url.lastPathComponent == "inner" })
        await operator_.operations.rename(target, to: "renamed").value
        await a.settle()
        // 名前を変えた窓は root を出しているので最後に書いたのは root。leaf を出していた窓が付いていくと、その窓が書き直す。
        let renamedLeaf = fixture.root.appendingPathComponent("renamed/leaf").path
        #expect(a.currentFolder?.path == renamedLeaf)
        #expect(await eventuallyHere {
            fixture.suite.defaults.string(forKey: "qooViewer.fileBrowser.lastFolderPath") == renamedLeaf
        })
    }

    @Test("カットの記憶はアプリで 1 つ: 別のウインドウでペーストしても移動になり、どちらの一覧の淡色も下りる")
    func cutInOneWindowMovesWhenPastedInAnother() async throws {
        // 監査の M2: 以前はウインドウごとの記憶だったので、コピーになって元も先も残り、カットした側は淡色のままだった。
        let fixture = try Fixture("fs-change-cut")
        let a = fixture.makeState()
        let b = fixture.makeState()
        a.navigate(to: fixture.root)
        b.navigate(to: fixture.inner)
        await a.settle()
        await b.settle()
        let target = try #require(a.entries.first { $0.url.lastPathComponent == "a.txt" })
        a.operations.cut([target])
        #expect(a.isCut(target))
        #expect(!b.cutPaths.isEmpty, "別のウインドウにカットが写っていない")

        await b.operations.paste(into: fixture.inner).value
        #expect(!FileManager.default.fileExists(atPath: target.url.path), "移動のつもりがコピーになった")
        #expect(FileManager.default.fileExists(atPath: fixture.inner.appendingPathComponent("a.txt").path))
        #expect(a.cutPaths.isEmpty)
        #expect(b.cutPaths.isEmpty)
    }

    @Test("カットの後でペーストボードがほかで書き換えられたら、確かめ直した時点で淡色を下ろす")
    func cutIsForgottenWhenThePasteboardChanges() async throws {
        let fixture = try Fixture("fs-change-cut-stale")
        let state = fixture.makeState()
        state.navigate(to: fixture.root)
        await state.settle()
        let target = try #require(state.entries.first { $0.url.lastPathComponent == "a.txt" })
        state.operations.cut([target])
        fixture.clipboard.validate(against: fixture.pasteboard)
        #expect(!state.cutPaths.isEmpty, "書き換えられていないのに下ろした")

        fixture.pasteboard.clearContents()
        fixture.pasteboard.setString("something else", forType: .string)
        fixture.clipboard.validate(against: fixture.pasteboard)
        #expect(state.cutPaths.isEmpty)
    }

    /// 2026-10-04 の監査 FBA-8。以前はペーストボードの写しを確かめ直す口(ウインドウがキーになったとき)では淡色を見ず、
    /// アプリの中の文字のコピーの後も淡色が残った。
    @Test("ペーストボードの写しを確かめ直すときにも、替わっていればカットの淡色を下ろす。カットの直後には下ろさない")
    func refreshingThePasteboardStateAlsoForgetsAStaleCut() async throws {
        let fixture = try Fixture("fs-change-cut-refresh")
        let state = fixture.makeState()
        state.navigate(to: fixture.root)
        await state.settle()
        let target = try #require(state.entries.first { $0.url.lastPathComponent == "a.txt" })
        state.operations.cut([target])
        state.refreshPasteboardState()
        #expect(!state.cutPaths.isEmpty, "カットした直後に下ろした")

        fixture.pasteboard.clearContents()
        fixture.pasteboard.setString("copied text", forType: .string)
        state.refreshPasteboardState()
        #expect(state.cutPaths.isEmpty)
    }

    /// 2026-10-04 の監査 FBA-4。以前は外れた項目だけを記憶から除き、残りは淡色のままなのに ⌘V はペーストボードとの不一致でコピーに
    /// なり、外れた項目の古いパスで全体が断られた。
    @Test("カットした項目の一部をアプリの中で動かしたら、記憶ごと下ろす(残りを淡色のままにしない)")
    func partlyDisplacedCutIsForgottenAsAWhole() async throws {
        let fixture = try Fixture("fs-change-cut-partial")
        let state = fixture.makeState()
        state.navigate(to: fixture.root)
        await state.settle()
        let text = try #require(state.entries.first { $0.url.lastPathComponent == "a.txt" })
        let folder = try #require(state.entries.first { $0.url.lastPathComponent == "inner" })
        state.operations.cut([text, folder])
        #expect(state.isCut(text) && state.isCut(folder))

        await state.operations.rename(text, to: "b.txt").value
        await state.settle()
        // 知らせは箱で最大 80ms まとめてから配られ、記憶の写し(`cutPaths`)はその購読の先でもう 1 回メインへ回る。
        // 箱を今すぐ配らせ、写しが届くまで待つ(届かなければ下の #expect が落ちる)。
        // CI で落ちたのは時間ではなく `/var` と `/private/var` の書き方の食い違いだった(下の `cutMemoryMatchesThePrivateSpelling`)。
        fixture.center.flush()
        _ = await eventuallyHere { state.cutPaths.isEmpty && fixture.clipboard.paths.isEmpty }
        #expect(state.cutPaths.isEmpty, "動かしていない項目が淡色のまま残った")
        #expect(fixture.clipboard.paths.isEmpty)
    }

    /// カットの記憶は `standardizedFileURL` の書き方(`/var/…`)、知らせは実体の書き方(`/private/var/…`)。書き方が違っても
    /// 外れた項目として下ろす(2026-10-04。サンドボックス無しで走る CI だけで `partlyDisplacedCutIsForgottenAsAWhole` が落ちた ――
    /// 手元はコンテナの tmp でリンクを含まない)。
    @Test("カットの記憶は /private の付いた書き方の知らせでも下ろす")
    func cutMemoryMatchesThePrivateSpelling() {
        let clipboard = FileCutClipboard()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        clipboard.set(["/var/folders/qv/T/root/a.txt", "/var/folders/qv/T/root/inner"], on: pasteboard)
        let change = FileSystemChange(relocations: [
            .init(from: URL(fileURLWithPath: "/private/var/folders/qv/T/root/a.txt"), to: URL(fileURLWithPath: "/private/var/folders/qv/T/root/b.txt"))
        ])
        clipboard.forget(displacedBy: change)
        #expect(clipboard.paths.isEmpty)
    }

    // MARK: - 部品

    /// 同じ箱と、その箱へ知らせるエンジンを共有する状態を作る。`root/{inner/leaf/x.txt, a.txt}`。
    @MainActor
    final class Fixture {
        let temporary: TemporaryDirectory
        let suite: PreferencesSuite
        let preferences: AppPreferences
        let center = FileSystemChangeCenter()
        let clipboard = FileCutClipboard()
        let pasteboard = NSPasteboard.withUniqueName()
        let service: FileOperationService
        let root: URL
        let inner: URL
        let leaf: URL

        init(_ label: String) throws {
            temporary = try TemporaryDirectory(label)
            suite = PreferencesSuite(label: label)
            preferences = suite.makePreferences()
            preferences.fileBrowserReadOnly = false
            root = try temporary.directory("root")
            inner = try temporary.directory("root/inner")
            leaf = try temporary.directory("root/inner/leaf")
            try Data("a".utf8).write(to: root.appendingPathComponent("a.txt"))
            try Data("x".utf8).write(to: leaf.appendingPathComponent("x.txt"))
            let center = center
            service = FileOperationService(
                environment: .pseudoTrash(at: try temporary.directory("PseudoTrash")), changeObserver: { center.report($0) }
            )
        }

        func makeState() -> FileBrowserState {
            let state = FileBrowserState(defaults: suite.defaults, changeCenter: center, cutClipboard: clipboard)
            state.preferences = preferences
            state.operations.fileOps = service
            state.operations.pasteboard = pasteboard
            state.operations.presenter = FileBrowserOperationsTests.ScriptedPresenter()
            return state
        }

        deinit {
            pasteboard.releaseGlobally()
        }
    }

    @Test("知らせは届いた順に配る(外での移動を見つけた後に届いたアプリの中の操作は、その後)")
    func changesAreDeliveredInReportOrder() {
        let center = FileSystemChangeCenter()
        var delivered: [FileSystemChange] = []
        let subscription = center.changes.sink { delivered.append($0) }
        defer { subscription.cancel() }
        let a = URL(filePath: "/books/a.cbz"), b = URL(filePath: "/books/b.cbz"), c = URL(filePath: "/books/c.cbz")
        let before = URL(filePath: "/books/x.cbz"), after = URL(filePath: "/books/y.cbz")
        center.report(FileSystemChange(relocations: [.init(from: before, to: after)]))
        center.report(.foundOutsideTheApp([.init(from: a, to: b)]))
        center.report(FileSystemChange(relocations: [.init(from: b, to: c)]))
        center.flush()

        #expect(delivered.count == 3)
        #expect(delivered.map { $0.relocations.first?.from.path } == [before.path, a.path, b.path])
        #expect(delivered.map(\.isFoundOutsideTheApp) == [false, true, false])
    }
}
