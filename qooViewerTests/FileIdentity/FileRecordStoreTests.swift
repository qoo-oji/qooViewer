import Combine
import AppKit
import Foundation
import os
import SwiftData
import Testing

@testable import qooViewer

/// 同定の記録の表の持ち主(`FileRecordStore`)。既存の行からの写し取りは StoreHintMigrationTests。計画 docs/plans/file-identity-plan-2026-12-06.md §3。
@MainActor
struct FileRecordStoreTests {
    private func facts(_ path: String, isDirectory: Bool = false, bookmark: Data? = nil,
                       node: FileIdentityChecks.PersistentNode? = nil) -> FileRegistration.Facts {
        FileRegistration.Facts(path: path, isDirectory: isDirectory, bookmark: bookmark, node: node)
    }

    private func records(_ library: InMemoryLibrary) throws -> [FileRecord] {
        try library.context.fetch(FetchDescriptor<FileRecord>())
    }

    /// その場所の記録の行の同一性(窓口は値の写しを返すので、同じ行かはテストが保存先から行を引いて比べる ―― 2026-12-08、段 5f。仕様 M7 の許した形)。
    private func rowID(_ library: InMemoryLibrary, _ path: String?) throws -> PersistentIdentifier? {
        guard let path else { return nil }
        return try records(library).first { $0.path == MountTable.normalized(path) }?.persistentModelID
    }

    // MARK: - 登録

    @Test("同じパスの登録は 1 行にまとまり、作れなかったブックマークは前のものを残す")
    func registerKeepsOneRowPerPath() throws {
        let library = try InMemoryLibrary(label: "records-register")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/books/a.cbz", bookmark: Data([1])))
        store.register(facts("/books/a.cbz/", bookmark: nil, node: .init(inodeNumber: 42, volumeUUID: "V")))
        // 登録は値を返さない(段 5f のレビュー R5f-1)ので、登録の後に引く。
        let second = try #require(store.record(forPath: "/books/a.cbz"))

        // 同じ行(行は 1 つ ―― 窓口が返すのは値なので、行の数で見る。2026-12-08、段 5f)。
        #expect(try records(library).count == 1)
        #expect(second.bookmarkData == Data([1]))
        #expect(store.record(node: .init(inodeNumber: 42, volumeUUID: "V"))?.path == second.path)
        #expect(store.record(node: .init(inodeNumber: 42, volumeUUID: "other")) == nil)
    }

    @Test("番号の無い登録(フォルダの許可の追加など)は、記録が持っている番号を消さない(2026-12-07、PR #5 のレビュー)")
    func registeringWithoutANodeKeepsTheRecordedNode() throws {
        let library = try InMemoryLibrary(label: "records-register-keeps-node")
        defer { library.close() }
        let store = library.fileRecords
        let node = FileIdentityChecks.PersistentNode(inodeNumber: 7, volumeUUID: "V")
        store.register(facts("/books/folder", isDirectory: true, node: node))

        store.register(facts("/books/folder", isDirectory: true, bookmark: Data([3]), node: nil))
        let record = try #require(store.record(forPath: "/books/folder"))

        #expect(record.inodeNumber == 7)
        #expect(record.volumeUUID == "V")
        #expect(store.node(forPath: "/books/folder") == node)
        #expect(store.record(node: node) == record)
        #expect(record.bookmarkData == Data([3]))
    }

    @Test("使うときの判定で、待つ間に記録がそのパスを離れた(動いたと見つけて付け替えた)パスは、パスだけで確かめ直して「見つからない」と答える")
    func judgeForUseRechecksPathsWhoseRecordMovedAway() async throws {
        let library = try InMemoryLibrary(label: "records-judge-use-moved-away")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-judge-use-moved-away")
        let book = temporary.file("book.cbz")
        try Data("x".utf8).write(to: book)
        let store = library.fileRecords
        store.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.resolutionOptions = [.withoutUI, .withoutMounting]
            return context
        }
        let bookmark = try book.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        store.register(facts(book.path, bookmark: bookmark))
        try FileManager.default.moveItem(at: book, to: temporary.file("renamed.cbz"))
        // 見つけた移動を、アプリと同じくその場で付け替える(記録が古いパスを離れ、答えも消える)。
        store.onFoundRelocations = { [weak store] change in store?.relocate(change) }

        let statuses = await store.judgeForUse(paths: [book.path])

        #expect(store.record(forPath: book.path) == nil)
        #expect(statuses[book.path] == .missing, "答えが無いと、呼ぶ側は「分からない」と読む(直前の本へ戻るが押せたままになった)")
    }

    @Test("流せなかった付け替えのブックマークは、後で同じ先へ動いた別の記録へ渡さない(元と先の組で控える。PR #5 のレビュー)")
    func keptBookmarksBelongToTheirOwnMove() throws {
        let library = try InMemoryLibrary(label: "records-kept-bookmark-pair")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/x/a.cbz", bookmark: Data([1])))
        store.register(facts("/y/c.cbz", bookmark: Data([3])))
        // 「場所を指定…」が a → b を流せなかった(開いている本だけだった、など)。
        store.onUserRelocations = { _ in false }
        #expect(!store.relocateAtUserRequest([(from: "/x/a.cbz", to: facts("/x/b.cbz", bookmark: Data([9])))]))

        // 後で別の本 c がアプリの中で b へ動いた。
        store.relocate(FileSystemChange(relocations: [
            .init(from: URL(filePath: "/y/c.cbz", directoryHint: .notDirectory), to: URL(filePath: "/x/b.cbz", directoryHint: .notDirectory)),
        ]))

        #expect(store.record(forPath: "/x/b.cbz")?.bookmarkData != Data([9]), "a のためのブックマークを c が受け取った")
        #expect(store.probe(forPath: "/x/b.cbz")?.bookmark != Data([9]))
    }

    @Test("「場所を指定…」の先に記録が在れば、パネルが渡したブックマークはその記録へ書く(利用者がいま選んだ許可を捨てない。PR #5 のレビュー)")
    func locatingOntoAnExistingRecordKeepsThePanelBookmark() throws {
        let library = try InMemoryLibrary(label: "records-locate-onto-existing")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/x/a.cbz", bookmark: Data([1])))
        store.register(facts("/x/b.cbz", bookmark: nil))
        store.onUserRelocations = { [weak store] change in store?.relocate(change); return true }

        #expect(store.relocateAtUserRequest([(from: "/x/a.cbz", to: facts("/x/b.cbz", bookmark: Data([9])))]))

        #expect(store.record(forPath: "/x/a.cbz") == nil)
        #expect(store.record(forPath: "/x/b.cbz")?.bookmarkData == Data([9]))
        #expect(store.probe(forPath: "/x/b.cbz")?.bookmark == Data([9]))
    }

    @Test("「場所を指定…」で付け替えた記録は、選んだ物の番号を持つ(見つからない元の物の番号を残さない。PR #5 のレビュー)")
    func locatingTakesTheChosenNode() throws {
        let library = try InMemoryLibrary(label: "records-locate-node")
        defer { library.close() }
        let store = library.fileRecords
        let oldNode = FileIdentityChecks.PersistentNode(inodeNumber: 1, volumeUUID: "A")
        let newNode = FileIdentityChecks.PersistentNode(inodeNumber: 2, volumeUUID: "B")
        store.register(facts("/x/a.cbz", bookmark: Data([1]), node: oldNode))
        store.onUserRelocations = { [weak store] change in store?.relocate(change); return true }

        #expect(store.relocateAtUserRequest([(from: "/x/a.cbz", to: facts("/y/a.cbz", bookmark: Data([2]), node: newNode))]))

        let record = try #require(store.record(forPath: "/y/a.cbz"))
        #expect(record.inodeNumber == 2)
        #expect(record.volumeUUID == "B")
        #expect(store.node(forPath: "/y/a.cbz") == newNode)
        #expect(store.record(node: oldNode) == nil, "元の物の番号で別の物を引いた")
    }

    @Test("番号を持たない物を「場所を指定…」で選んだら、付け替えた記録の番号を消す(元の物の番号を残さない。PR #5 の振り分け)")
    func locatingOntoANodelessFileClearsTheNode() throws {
        let library = try InMemoryLibrary(label: "records-locate-no-node")
        defer { library.close() }
        let store = library.fileRecords
        let oldNode = FileIdentityChecks.PersistentNode(inodeNumber: 1, volumeUUID: "A")
        store.register(facts("/x/a.cbz", bookmark: Data([1]), node: oldNode))
        store.onUserRelocations = { [weak store] change in store?.relocate(change); return true }

        #expect(store.relocateAtUserRequest([(from: "/x/a.cbz", to: facts("/nas/a.cbz", bookmark: Data([2]), node: nil))]))

        let record = try #require(store.record(forPath: "/nas/a.cbz"))
        #expect(record.inodeNumber == nil)
        #expect(record.volumeUUID == nil)
        #expect(store.node(forPath: "/nas/a.cbz") == nil)
        #expect(store.record(node: oldNode) == nil)
    }

    @Test("本を開いたときに見つけた外での移動は、記録をその場で付け替え、ほかの受け手へも判定と同じ道で流す(PR #5 のレビュー)")
    func movesFoundOnOpenAreDeliveredLikeJudgedMoves() throws {
        let library = try InMemoryLibrary(label: "records-found-on-open")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/x/old.cbz", bookmark: Data([1])))
        var delivered: [FileSystemChange] = []
        store.onFoundRelocations = { delivered.append($0) }
        let change = FileSystemChange.foundOutsideTheApp([
            .init(from: URL(filePath: "/x/old.cbz", directoryHint: .notDirectory), to: URL(filePath: "/x/new.cbz", directoryHint: .notDirectory)),
        ])

        store.relocateFoundOnOpen(change)

        #expect(store.record(forPath: "/x/new.cbz") != nil)
        #expect(store.record(forPath: "/x/old.cbz") == nil)
        #expect(delivered.count == 1)
        #expect(delivered.first?.relocations.map(\.to.path) == ["/x/new.cbz"])
    }

    @Test("保存データから場所を割り出すとき、フォルダかは記録の値を使う(画像のファイルをフォルダとして確かめない。PR #5 のレビュー)")
    func locatorUsesTheRecordedKind() async throws {
        let library = try InMemoryLibrary(label: "records-locator-kind")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-locator-kind")
        let cover = temporary.file("cover.jpg")
        try Data("x".utf8).write(to: cover)
        let store = library.fileRecords
        store.register(facts(cover.path, isDirectory: false, bookmark: nil))
        let material = StoredBookLocator.material(forRecordedPath: cover.path, records: store)
        #expect(material.isDirectory == false)

        let located = await FileIO.perform { StoredBookLocator.locateNow(material, purpose: .background) }

        guard case .found(let url) = located else {
            Issue.record("見つからなかった: \(located)")
            return
        }
        #expect(!url.hasDirectoryPath, "画像のファイルを末尾が / の URL で返した")
    }

    @Test("まとめて登録する所は保存せず(saving: false)、判定の材料の写しは保存を待たずに引ける")
    func batchRegistrationDefersTheSave() throws {
        let library = try InMemoryLibrary(label: "records-batch")
        defer { library.close() }
        let store = library.fileRecords
        try library.context.save()
        // 1 冊ごとに保存すると冊数の 2 乗になった(2026-12-06、段 2 の実機確認で 1 万冊が 10 分を超えた)。
        for index in 0..<3 { store.register(facts("/batch/\(index).cbz", bookmark: Data([UInt8(index)])), saving: false) }
        #expect(library.context.hasChanges)
        #expect(store.probe(forPath: "/batch/2.cbz") == FileJudgement.Probe(path: "/batch/2.cbz", isDirectory: false, bookmark: Data([2])))
        store.save()
        #expect(!library.context.hasChanges)
    }

    // MARK: - 場所を指定…

    @Test("記録の無い本の「場所を指定…」は、付け替えの後で選んだ先をブックマークごと登録する(許可を捨てない。PR #5 のレビュー)")
    func userRelocationRegistersAnUnrecordedBook() throws {
        let library = try InMemoryLibrary(label: "records-locate-unrecorded")
        defer { library.close() }
        let store = library.fileRecords
        var delivered: [FileSystemChange] = []
        store.onUserRelocations = { delivered.append($0); return true }
        store.register(facts("/old/recorded.cbz", bookmark: Data([1])))

        #expect(store.relocateAtUserRequest([
            (from: "/old/parsed-only.cbz", to: facts("/new/parsed-only.cbz", bookmark: Data([7]))),
        ]))

        #expect(delivered.count == 1)
        let registered = try #require(store.record(forPath: "/new/parsed-only.cbz"))
        #expect(registered.bookmarkData == Data([7]))
        #expect(store.record(forPath: "/old/parsed-only.cbz") == nil)
        // 付け替えを流せなかったら登録しない。
        store.onUserRelocations = { _ in false }
        #expect(!store.relocateAtUserRequest([(from: "/old/other.cbz", to: facts("/new/other.cbz", bookmark: Data([8])))]))
        #expect(store.record(forPath: "/new/other.cbz") == nil)
    }

    @Test("「ほかの見つからない本」の候補は、見つからない本だけ(ゴミ箱の中・本でない記録は入れず、本でない物を指したら探さない)")
    func otherMissingCandidatesAreMissingBooksOnly() async throws {
        let library = try InMemoryLibrary(label: "records-locate-candidates")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-locate-candidates")
        let shelf = try temporary.directory("shelf")
        let chosen = shelf.appending(path: "01.cbz"), sibling = shelf.appending(path: "02.cbz")
        let trashed = shelf.appending(path: "03.cbz")
        let setting = try temporary.directory("shelf/setting"), cover = shelf.appending(path: "cover.jpg")
        for url in [chosen, sibling, trashed, cover] { try Data("x".utf8).write(to: url) }
        let store = library.fileRecords
        store.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.resolutionOptions = [.withoutUI, .withoutMounting]
            return context
        }
        for url in [chosen, sibling, cover] { store.register(facts(url.path)) }
        store.register(facts(setting.path, isDirectory: true))
        // 03 はブックマークで追える形でゴミ箱へ(ゴミ箱の中と判定される)。
        let bookmark = try trashed.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        store.register(facts(trashed.path, bookmark: bookmark))
        let trash = try temporary.directory(".Trash")
        try FileManager.default.moveItem(at: trashed, to: trash.appending(path: "03.cbz"))
        for url in [chosen, sibling, cover, setting] { try FileManager.default.removeItem(at: url) }
        store.scheduleJudgement()
        await store.waitForJudgement()
        #expect(store.statusByPath[trashed.path] == .inTrash)
        #expect(store.statusByPath[setting.path] == .missing)
        store.nonBookPaths = { [setting.path, cover.path] }

        #expect(store.notFoundPaths(besides: chosen.path) == [sibling.path])
        #expect(store.notFoundPaths(besides: setting.path).isEmpty)
    }

    // MARK: - 付け替え

    @Test("フォルダの付け替えは、その下の記録もまとめて動かす")
    func relocateMovesDescendants() throws {
        let library = try InMemoryLibrary(label: "records-relocate")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/shelf", isDirectory: true))
        store.register(facts("/shelf/a.cbz"))
        store.register(facts("/shelf-other/b.cbz"))

        store.relocate(FileSystemChange(relocations: [.init(from: URL(filePath: "/shelf"), to: URL(filePath: "/moved"))]))

        #expect(store.allPaths == ["/moved", "/moved/a.cbz", "/shelf-other/b.cbz"])
        #expect(try records(library).count == 3)
    }

    @Test("移った先に記録があれば 1 つにまとめ、同定の値は動いてきた記録のものにする。置き換えでゴミ箱へ行かなかった物の記録は消す")
    func relocateIntoOccupiedPathAndReplaced() throws {
        let library = try InMemoryLibrary(label: "records-occupied")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/a.cbz", bookmark: Data([1])))
        store.register(facts("/b.cbz", bookmark: Data([2])))
        let occupantID = try #require(try rowID(library, "/b.cbz"))
        store.register(facts("/c.cbz"))

        var change = FileSystemChange(relocations: [.init(from: URL(filePath: "/a.cbz"), to: URL(filePath: "/b.cbz"))])
        change.replaced = [URL(filePath: "/c.cbz")]
        store.relocate(change)

        #expect(store.allPaths == ["/b.cbz"])
        #expect(try rowID(library, store.record(forPath: "/b.cbz")?.path) == occupantID)
        // 移った先に今在るのは動いてきた物(PR #5 の 9 回目のレビュー・利用者の判断)。
        #expect(store.record(forPath: "/b.cbz")?.bookmarkData == Data([1]))
    }

    @Test("""
        まとめるときは、ブックマーク・番号・フォルダか・判定の答えのどれも移った先の前の物のものを残さない。許可の印はどちらかにあれば残す \
        (消えた巻の記録が在る所へ、新しい写しの名前を変えて置いた。PR #5 の 9 回目のレビュー)
        """)
    func mergingTakesEveryIdentityValueFromTheMovingRecord() async throws {
        let library = try InMemoryLibrary(label: "records-merge-identity")
        defer { library.close() }
        let store = library.fileRecords
        let goneNode = FileIdentityChecks.PersistentNode(inodeNumber: 1, volumeUUID: "V")
        let copyNode = FileIdentityChecks.PersistentNode(inodeNumber: 2, volumeUUID: "V")
        // 消えた巻(見つからない)の記録と、新しい写しの記録。
        store.register(facts("/s/vol1.zip", isDirectory: true, bookmark: Data([1]), node: goneNode))
        store.grantAccess(facts("/s/vol1.zip", isDirectory: true, bookmark: Data([1]), node: goneNode))
        store.register(facts("/s/vol1 new.zip", bookmark: Data([2]), node: copyNode))
        store.judgeProbe = { _, _ in .missing }
        store.scheduleJudgement(paths: ["/s/vol1.zip"])
        await store.waitForJudgement()
        #expect(store.statusByPath["/s/vol1.zip"] == .missing)

        // 判定が見つけた外での移動(写しの名前を消えた巻の名前へ変えた)。
        store.relocate(.foundOutsideTheApp([.init(from: URL(filePath: "/s/vol1 new.zip"), to: URL(filePath: "/s/vol1.zip"))]))

        let merged = try #require(store.record(forPath: "/s/vol1.zip"))
        #expect(store.allPaths == ["/s/vol1.zip"])
        #expect(merged.bookmarkData == Data([2]))
        #expect(store.probe(forPath: "/s/vol1.zip")?.bookmark == Data([2]))
        #expect(merged.inodeNumber == 2)
        #expect(store.node(forPath: "/s/vol1.zip") == copyNode)
        #expect(store.record(node: goneNode) == nil, "消えた巻の番号で、写しの記録を引いた")
        #expect(store.record(node: copyNode) == merged)
        #expect(merged.isDirectory == false)
        #expect(store.probe(forPath: "/s/vol1.zip")?.isDirectory == false)
        #expect(store.statusByPath["/s/vol1.zip"] == nil, "消えた巻の「見つからない」が写しに残った")
        #expect(store.isAccessGrant("/s/vol1.zip"))
    }

    @Test("アプリの外での移動の写し(同じ時点)はつながない")
    func simultaneousRelocationsDoNotChain() throws {
        let library = try InMemoryLibrary(label: "records-simultaneous")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/v1.cbz", node: .init(inodeNumber: 1, volumeUUID: "V")))
        store.register(facts("/v2.cbz", node: .init(inodeNumber: 2, volumeUUID: "V")))
        let one = try #require(try rowID(library, "/v1.cbz"))
        let two = try #require(try rowID(library, "/v2.cbz"))

        store.relocate(.foundOutsideTheApp([
            .init(from: URL(filePath: "/v1.cbz"), to: URL(filePath: "/v2.cbz")),
            .init(from: URL(filePath: "/v2.cbz"), to: URL(filePath: "/v3.cbz")),
        ]))

        #expect(store.allPaths == ["/v2.cbz", "/v3.cbz"])
        #expect(try rowID(library, store.record(forPath: "/v2.cbz")?.path) == one)
        #expect(try rowID(library, store.record(forPath: "/v3.cbz")?.path) == two)
        // 番号の写しも入れ替わりについていく(本を開いたときの追従は番号で引く)。
        #expect(try rowID(library, store.record(node: .init(inodeNumber: 1, volumeUUID: "V"))?.path) == one)
        #expect(try rowID(library, store.record(node: .init(inodeNumber: 2, volumeUUID: "V"))?.path) == two)
    }

    // MARK: - 掃除

    @Test("起動時の掃除は、指されていない記録だけを消す(この起動で登録・付け替えた記録は消さない)")
    func pruningKeepsReferencedAndFreshRecords() throws {
        let library = try InMemoryLibrary(label: "records-prune")
        defer { library.close() }
        // 前の起動で作った記録(このストアの前に、別のストアが登録して保存した)。
        let previous = FileRecordStore(modelContext: library.context)
        for path in ["/books/kept.cbz", "/books/orphan.cbz"] {
            previous.register(FileRegistration.Facts(path: path, isDirectory: false, bookmark: Data([1]), node: nil), saving: false)
        }
        previous.save()
        // この起動のストア。開いたばかりの本(読書位置の行はまだ無い)を登録した。
        let store = FileRecordStore(modelContext: library.context)
        store.register(FileRegistration.Facts(path: "/books/just-opened.cbz", isDirectory: false, bookmark: Data([2]), node: nil))

        store.pruneUnreferenced(keeping: ["/books/kept.cbz/"])

        #expect(store.record(forPath: "/books/kept.cbz") != nil)
        #expect(store.record(forPath: "/books/just-opened.cbz") != nil)
        #expect(store.record(forPath: "/books/orphan.cbz") == nil)
        #expect(try records(library).map(\.path).sorted() == ["/books/just-opened.cbz", "/books/kept.cbz"])
    }

    // MARK: - 判定

    @Test("判定は状況を覚え、外で見つけた移動は渡し先があるときだけ流す")
    func judgementRecordsStatusesAndReportsMoves() async throws {
        let library = try InMemoryLibrary(label: "records-judge")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-judge")
        let present = temporary.file("present.cbz")
        let moving = temporary.file("moving.cbz")
        let gone = temporary.file("gone.cbz")
        for url in [present, moving, gone] { try Data("x".utf8).write(to: url) }
        let store = library.fileRecords
        store.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.resolutionOptions = [.withoutUI, .withoutMounting]
            return context
        }
        for url in [present, moving, gone] {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            store.register(facts(url.path, bookmark: bookmark))
        }
        let renamed = temporary.file("moved.cbz")
        try FileManager.default.moveItem(at: moving, to: renamed)
        try FileManager.default.removeItem(at: gone)

        // 渡し先が無い間(段 1): 状況だけ覚え、記録は動かさない。
        store.scheduleJudgement()
        await store.waitForJudgement()
        #expect(store.statusByPath[present.path] == .present)
        #expect(store.statusByPath[gone.path] == .missing)
        if case .moved(let destination)? = store.statusByPath[moving.path] {
            #expect(destination == renamed.path)
        } else {
            Issue.record("動いたと判定されなかった: \(String(describing: store.statusByPath[moving.path]))")
        }
        #expect(store.record(forPath: moving.path) != nil)

        // 渡し先があれば、同じ時点の写しとして流す。付け替えが届いても、判定が取り直したブックマークは控えない(2026-12-07、PR #5 の
        // 振り分け ―― 記録は今のブックマークのまま。新しい場所で作り直せれば、付け替えの後で裏で作り直す)。
        var reported: [FileSystemChange] = []
        store.onFoundRelocations = { reported.append($0) }
        store.scheduleJudgement(paths: [moving.path])
        await store.waitForJudgement()
        #expect(reported.count == 1)
        #expect(reported.first?.relocationsAreSimultaneous == true)
        #expect(reported.first?.relocations.map(\.to.path) == [renamed.path])
        let before = store.record(forPath: moving.path)?.bookmarkData
        store.relocate(try #require(reported.first))
        let moved = try #require(store.record(forPath: renamed.path))
        #expect(moved.bookmarkData != nil)
        _ = before
        #expect(store.statusByPath[moving.path] == nil)
    }

    @Test("判定の回が始まる前に頼まれた分は、その回にまとめる(同じ契機の全部とコレクションの分で 2 度なめない)")
    func requestsBeforeAPassStartsShareIt() async throws {
        let library = try InMemoryLibrary(label: "records-judge-merge")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-judge-merge")
        let first = temporary.file("first.cbz"), second = temporary.file("second.cbz")
        for url in [first, second] { try Data("x".utf8).write(to: url) }
        let store = library.fileRecords
        for url in [first, second] { store.register(facts(url.path, bookmark: nil)) }
        var finished = 0
        let subscription = store.judgementFinished.sink { finished += 1 }
        defer { subscription.cancel() }

        store.scheduleJudgement(paths: [first.path])
        store.scheduleJudgement(paths: [second.path])
        store.scheduleJudgement()
        await store.waitForJudgement()

        #expect(store.judgementPassCount == 1)
        #expect(finished == 1)
        #expect(store.statusByPath[first.path] == .present)
        #expect(store.statusByPath[second.path] == .present)
    }

    @Test("応答しない共有の上の記録は、期限で「確かめられない」にして、ほかの答えを待たせない。戻るまで次の回はそこに触らない")
    func aHungShareDoesNotHoldTheJudgement() async throws {
        let library = try InMemoryLibrary(label: "records-judge-hung")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-judge-hung")
        let share = temporary.file("share")
        try FileManager.default.createDirectory(at: share, withIntermediateDirectories: true)
        let local = temporary.file("local.cbz")
        let hung = share.appending(path: "hung.cbz"), sibling = share.appending(path: "sibling.cbz")
        for url in [local, hung, sibling] { try Data("x".utf8).write(to: url) }
        let store = library.fileRecords
        for url in [local, hung, sibling] { store.register(facts(url.path, bookmark: nil)) }
        // 一時フォルダの中の 1 つを、ネットワークのボリュームのマウント先に見せる。
        let shareMount = MountTable.Entry(mountPoint: share.path, mountedFrom: "//someone@server/share",
                                          fileSystemType: "smbfs", isLocal: false, isHiddenFromBrowsing: false)
        store.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.mounts = MountTable(entries: context.mounts.entries + [shareMount])
            return context
        }
        // 共有の上の 1 件目で止まる判定(合図で戻る)。止まった回数も数える。
        let release = DispatchSemaphore(value: 0)
        let hungCalls = OSAllocatedUnfairLock(initialState: 0)
        let hungPath = hung.path
        store.judgeProbe = { probe, context in
            if probe.path == hungPath {
                hungCalls.withLock { $0 += 1 }
                release.wait()  // 待ち: 応答しない共有の lstat の代わり。テストが合図するまで戻らない。
            }
            return FileJudgement.judge(probe, context: context)
        }
        store.remoteJudgementLimit = .milliseconds(200)
        defer { release.signal() }

        store.scheduleJudgement()
        await store.waitForJudgement()
        #expect(store.statusByPath[local.path] == .present)
        #expect(store.statusByPath[hung.path] == .unverifiable)
        #expect(store.statusByPath[sibling.path] == .unverifiable)
        #expect(store.isJudgementStillWaiting(onMount: share.path))

        // 戻るまでの回は、その共有に触らない(止まる糸を増やさない)。
        store.scheduleJudgement()
        await store.waitForJudgement()
        #expect(hungCalls.withLock { $0 } == 1)
        #expect(store.statusByPath[sibling.path] == .unverifiable)

        // 戻ったら、次の回はまた確かめる。
        release.signal()
        #expect(await eventuallyHere { !store.isJudgementStillWaiting(onMount: share.path) })
        store.judgeProbe = FileJudgement.judge
        store.scheduleJudgement()
        await store.waitForJudgement()
        #expect(store.statusByPath[hung.path] == .present)
        #expect(store.statusByPath[sibling.path] == .present)
    }

    @Test("使うときの判定: 記録の在る本はふだんの判定(移動は流れる)、記録の無い本はパスだけで確かめて返すだけ")
    func judgeForUseCoversRecordedAndUnrecordedPaths() async throws {
        let library = try InMemoryLibrary(label: "records-judge-use")
        defer { library.close() }
        let temporary = try TemporaryDirectory("records-judge-use")
        let moving = temporary.file("moving.cbz"), plain = temporary.file("plain.cbz")
        for url in [moving, plain] { try Data("x".utf8).write(to: url) }
        let gone = temporary.file("gone.cbz")
        let store = library.fileRecords
        store.makeJudgementContext = {
            var context = FileJudgement.Context.current()
            context.resolutionOptions = [.withoutUI, .withoutMounting]
            return context
        }
        let bookmark = try moving.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        store.register(facts(moving.path, bookmark: bookmark))
        let renamed = temporary.file("renamed.cbz")
        try FileManager.default.moveItem(at: moving, to: renamed)
        var reported: [FileSystemChange] = []
        store.onFoundRelocations = { reported.append($0) }

        let statuses = await store.judgeForUse(paths: [moving.path, plain.path, gone.path])

        if case .moved(let destination)? = statuses[moving.path] {
            #expect(destination == renamed.path)
        } else {
            Issue.record("動いたと判定されなかった: \(String(describing: statuses[moving.path]))")
        }
        #expect(statuses[plain.path] == .present)
        #expect(statuses[gone.path] == .missing)
        #expect(reported.flatMap(\.relocations).map(\.from.path) == [moving.path])
        // 記録の無い本には記録を作らず、状況も公開しない。
        #expect(store.record(forPath: plain.path) == nil)
        #expect(store.statusByPath[plain.path] == nil)

        // 流さない判定は、答えだけを返す。
        reported = []
        let quiet = await store.judgeWithoutFollowing(paths: [moving.path, gone.path])
        if case .moved? = quiet[moving.path] {} else { Issue.record("流さない判定が動いたと答えなかった") }
        #expect(quiet[gone.path] == .missing)
        #expect(reported.isEmpty)
    }

    // MARK: - 配線

    @Test("アプリの中の移動の知らせで、記録も付け替わる(AppStores の配線)")
    func appStoresRelocatesRecords() async throws {
        let harness = try AppStoresHarness(label: "records-wiring")
        defer { harness.close() }
        let records = harness.stores.fileRecords
        records.register(facts("/wiring/shelf", isDirectory: true))
        records.register(facts("/wiring/shelf/a.cbz"))

        await harness.report(FileSystemChange(relocations: [
            .init(from: URL(filePath: "/wiring/shelf"), to: URL(filePath: "/wiring/renamed")),
        ]))
        // 保存データの付け替え(BookRecordRelocator の Task)が済むまで待つ。待たずにハーネスを畳むと、手放したコンテナを
        // その Task が読んで SwiftData がトラップする(2026-12-06、このテストの最初の版で起きた)。
        await harness.stores.lastFileSystemChangeHandling?.value

        #expect(records.allPaths == ["/wiring/renamed", "/wiring/renamed/a.cbz"])
    }

    @Test("アプリへの切り替え・ボリュームの着脱の知らせで、全部の記録を判定し直す(起動時の 1 回も。テストの口: 知らせの箱)")
    func automaticJudgementFollowsActivationAndMounts() async throws {
        let library = try InMemoryLibrary(label: "records-judge-automatic")
        defer { library.close() }
        let store = library.fileRecords
        store.register(facts("/automatic/a.cbz"))
        store.judgeProbe = { _, _ in .present }
        let appCenter = NotificationCenter(), workspaceCenter = NotificationCenter()

        store.startAutomaticJudgement(appCenter: appCenter, workspaceCenter: workspaceCenter)
        await store.waitForJudgement()
        #expect(store.judgementPassCount == 1, "始めたときに 1 回")

        for (center, name) in [(appCenter, NSApplication.didBecomeActiveNotification),
                               (workspaceCenter, NSWorkspace.didMountNotification),
                               (workspaceCenter, NSWorkspace.didUnmountNotification)] {
            let before = store.judgementPassCount
            center.post(name: name, object: nil)
            await store.waitForJudgement()
            #expect(store.judgementPassCount == before + 1, "\(name.rawValue)")
        }
        // 手放した後は知らせが来ても判定しない。
        store.releaseResources()
        let after = store.judgementPassCount
        appCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await store.waitForJudgement()
        #expect(store.judgementPassCount == after)
    }
}
