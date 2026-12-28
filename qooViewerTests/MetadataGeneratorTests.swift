import Combine
import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// メタデータ生成(`MetadataGenerator`)と、その母体の記録(`MetadataCorpusStore`)。2026-09-22、
/// .claude/plans/metadata-generator-plan.md。ファイル名からメタデータを作って DB へ書くのはメタデータ生成だけで、機能は本の一覧を
/// 記録するだけ・画面は読むだけ、を確かめる。
///
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct MetadataGeneratorTests {
    private let first = "/書庫/[架空工房] 月の庭 1.zip"
    private let second = "/書庫/[架空工房] 月の庭 2.zip"
    private let third = "/書庫/[架空工房] 月の庭 3.zip"

    @Test("allRecords の控えは、書いた本の項目だけを差し替えても、全行から作り直したときと同じ(2026-10-05 の効率の監査)")
    func allRecordsStayInStepWithWrites() throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let store = library.metadata
        func values(_ title: String) -> BookMetadataValues { BookMetadataValues(title: title, authors: ["架空作者"]) }
        _ = store.upsert(bookID: first, values: values("月の庭 1"))
        _ = store.upsert(bookID: second, values: values("月の庭 2"))
        func expectFresh(_ label: String) {
            let memo = store.allRecords()
            let rebuilt = Dictionary(uniqueKeysWithValues: store.registeredBookIDs.compactMap { id in
                store.record(forBookID: id).map { (id, $0) }
            })
            #expect(memo == rebuilt, "\(label)")
        }
        expectFresh("初め")
        // 1 冊の書き込み(notifyChanged)。
        _ = store.upsert(bookID: first, values: values("月の庭 1 改"))
        expectFresh("1 冊を直した")
        // まとめての書き込み(upsertAll): 足す・直す・外す。
        store.upsertAll([
            .init(bookID: third, values: values("月の庭 3"), anchors: nil, fieldsVersion: BookMetadataRow.currentFieldsVersion),
            .init(bookID: second, values: values("月の庭 2 改"), anchors: nil, fieldsVersion: BookMetadataRow.currentFieldsVersion),
            .init(bookID: first, values: nil, anchors: nil, fieldsVersion: BookMetadataRow.currentFieldsVersion),
        ])
        expectFresh("まとめて足す・直す・外す")
        #expect(store.allRecords()[first] == nil)
        #expect(store.allRecords()[third]?.values.title == "月の庭 3")
    }

    @Test("記録した本の一覧(スマートライブラリ・コレクション)は、確かめずに並べて登録する。機能の ON/OFF に関わらない")
    func recordedBooksAreRegistered() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.recordSmartLibraryScan(roots: ["/書庫"], bookIDs: [first, second], isTruncated: false)
        corpus.recordCollectionBooks([third])
        // 閉包から書き換える値は箱に入れる(捕まえた変数の書き換えは、古いコンパイラの CI だけ落ちる)。
        let probed = Box<[String]>([])
        let generator = MetadataGenerator(metadataStore: library.metadata, rulesStore: library.metadataRules,
                                          corpusStore: corpus, knownBooks: { [] },
                                          probe: { ids in probed.value += ids; return ids.reduce(into: [:]) { $0[$1] = true } })
        await generator.update()

        #expect(generator.listedBookIDs == [first, second, third])
        #expect(library.metadata.registeredBookIDs == [first, second, third])
        #expect(library.metadata.record(forBookID: second)?.values.series == "月の庭")
        #expect(library.metadata.record(forBookID: second)?.isLocked == false)
        // スマートライブラリの本は探したときに確かめ済み。コレクションの本は確かめる。
        #expect(probed.value == [third])
    }

    @Test("行の無い知っている本は、記録どおりの場所にあると確かめられた本だけを並べる(1 冊につき 1 度だけ確かめる)")
    func knownBooksAreProbedOnce() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let probes = Box(0)
        let first = first
        let generator = MetadataGenerator(metadataStore: library.metadata, rulesStore: library.metadataRules,
                                          corpusStore: MetadataCorpusStore(records: library.records), knownBooks: { [first, second] },
                                          probe: { ids in probes.value += 1; return ids.reduce(into: [:]) { $0[$1] = $1 == first } })
        await generator.update()
        #expect(generator.listedBookIDs == [first])
        #expect(library.metadata.registeredBookIDs == [first])
        await generator.update()
        #expect(probes.value == 1)
        // 開いた本は確かめ済み。
        generator.noteBookOpened(second)
        await generator.update()
        #expect(generator.listedBookIDs == [first, second])
        #expect(probes.value == 1)
    }

    @Test("場所を確かめている間に移った本は、元のパスに行を作らない")
    func booksMovedWhileBeingProbedAreNotRegisteredAtTheOldPath() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let known = Box<Set<String>>([first])
        let box = Box<MetadataGenerator?>(nil)
        let (old, new) = (first, "/別の書庫/" + (first as NSString).lastPathComponent)
        let generator = MetadataGenerator(
            metadataStore: library.metadata, rulesStore: library.metadataRules,
            corpusStore: MetadataCorpusStore(records: library.records), knownBooks: { known.value },
            probe: { ids in
                if known.value == [old] {
                    known.value = [new]
                    box.value?.relocate(using: FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))
                }
                return ids.reduce(into: [:]) { $0[$1] = true }
            })
        box.value = generator
        defer { box.value = nil }
        await generator.update()
        #expect(generator.listedBookIDs == [new])
        #expect(library.metadata.registeredBookIDs == [new])
    }

    @Test("移ったと聞いてから行の付け替えが済むまでに始まった回は、済んだ知らせで読み直し、元のパスに行を作らない")
    func runsStartedBeforeTheRekeyAreReadAgain() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let known = Box<Set<String>>([first])
        let (old, new) = (first, "/別の書庫/" + (first as NSString).lastPathComponent)
        let generator = MetadataGenerator(
            metadataStore: library.metadata, rulesStore: library.metadataRules,
            corpusStore: MetadataCorpusStore(records: library.records), knownBooks: { known.value },
            probe: { ids in
                if known.value == [old] {
                    known.value = [new]
                    BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))
                }
                return ids.reduce(into: [:]) { $0[$1] = true }
            })
        generator.start(initialDelay: .seconds(3600))
        defer { generator.stop() }
        await generator.update()
        #expect(library.metadata.registeredBookIDs == [new])
    }

    @Test("登録の途中で移った本は、元のパスに行を作らず、残りの本は次の回で登録する")
    func booksMovedWhileBeingWrittenAreNotRegisteredAtTheOldPath() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let count = BookMetadataStore.registrationBatchSize * 2
        let books = (0..<count).map { String(format: "/書庫/[架空工房] 星の本 %04d.zip", $0) }
        let last = try #require(books.last)
        let moved = "/別の書庫/" + (last as NSString).lastPathComponent
        let generator = library.makeMetadataGenerator(books: books)
        let hook = NotificationCenter.default.onMain(.bookMetadataDidChange, object: library.metadata) { _ in
            guard library.metadata.registeredBookIDs.count < count, !library.metadata.isRegistered(bookID: last) else { return }
            generator.relocate(using: FileSystemChange(relocations: [.init(from: URL(filePath: last), to: URL(filePath: moved))]))
        }
        defer { hook.cancel() }
        await generator.update()
        #expect(library.metadata.registeredBookIDs == Set(books.dropLast() + [moved]))
    }

    @Test("ロックした行・直した欄・ルールセットは書かない。ロックしていない行の値だけを読みに揃える")
    func writesOnlyUnlockedValues() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let edits = Confirmation.fields(ConfirmedFields([.info: ["直した付記"]]))
        library.metadata.upsertAll([
            .init(bookID: first, values: BookMetadataValues(title: "古い読み"),
                  state: BookMetadataRowState(isLocked: false, edits: edits, ruleSet: "選んだ規則")),
            .init(bookID: second, values: BookMetadataValues(title: "ロックした題"), state: .locked),
        ])
        await library.makeMetadataGenerator().update()

        let unlocked = try #require(library.metadata.record(forBookID: first))
        #expect(unlocked.values.title != "古い読み")
        #expect(unlocked.values.info == "直した付記")
        #expect(unlocked.edits == edits)
        #expect(unlocked.ruleSet == "選んだ規則")
        #expect(library.metadata.record(forBookID: second)?.values.title == "ロックした題")
        #expect(library.metadata.record(forBookID: second)?.isLocked == true)
    }

    @Test("シークレットフォルダの本は並べない。消した本は作り直さず、開き直す・窓を開き直すと登録し直す")
    func excludedAndDeletedBooks() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let generator = library.makeMetadataGenerator(books: [first, "/対象外/[架空工房] 星の本.zip"])
        library.secretFolders.add(URL(fileURLWithPath: "/対象外"))
        await generator.update()
        #expect(generator.listedBookIDs == [first])

        library.metadata.delete(forBookID: first)
        await generator.update()
        #expect(library.metadata.record(forBookID: first) == nil)
        #expect(generator.listedBookIDs.isEmpty)

        generator.reregisterDeletedBooks()
        await generator.update()
        #expect(library.metadata.record(forBookID: first) != nil)
    }

    @Test("全冊を 1 つの索引で読む: 直した本の変化は、ほかの本の提案と DB の値にも届き、変わった本を知らせる")
    func anchorsReachOtherBooks() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let generator = library.makeMetadataGenerator(books: [first, second])
        await generator.update()
        let updates = Box<[MetadataGenerator.Update]>([])
        let subscription = generator.updates.sink { updates.value.append($0) }
        defer { subscription.cancel() }

        library.metadata.upsertAll([.init(bookID: first, values: try #require(library.metadata.record(forBookID: first)).values,
                                          state: BookMetadataRowState(isLocked: false,
                                                                      edits: .series(name: "庭の本", volume: nil)))])
        await generator.update()
        #expect(library.metadata.record(forBookID: first)?.values.series == "庭の本")
        #expect(library.metadata.record(forBookID: second)?.values.series == "庭の本")
        #expect(updates.value.last?.changedIDs.isSuperset(of: [first, second]) == true)
    }

    @Test("スマートライブラリは読むだけ: 探した本を記録し、メタデータの行は作らない")
    func smartLibraryOnlyRecords() async throws {
        let library = try InMemoryLibrary(label: "smart-records")
        defer { library.close() }
        let suite = TestDefaultsPool.checkout()
        defer { suite.release() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.smartRecords.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["[架空工房] 月の庭 1.zip", "[架空工房] 月の庭 2.zip"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let store = SmartLibraryStore(defaults: suite.defaults)
        store.addFolder(root)
        let corpus = MetadataCorpusStore(records: library.records)
        let catalog = SmartLibraryCatalog(metadataStore: library.metadata, store: store, rulesStore: library.metadataRules,
                                          records: library.records, corpusStore: corpus,
                                          volumeChanges: Empty().eraseToAnyPublisher())
        catalog.activate()
        defer { catalog.deactivate() }
        #expect(await wait { catalog.hasLoaded })
        #expect(corpus.smartLibraryBookIDs.count == 2)
        #expect(library.metadata.registeredBookIDs.isEmpty)

        // メタデータ生成が記録を読んで登録する。
        await library.makeMetadataGenerator(corpus: corpus).update()
        #expect(library.metadata.registeredBookIDs.count == 2)
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        await eventuallyHere(condition)
    }
}

/// 閉包から書き換える値の箱。
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
struct MetadataCorpusStoreTests {
    @Test("対象フォルダごとに記録し、打ち切った回は足すだけ、外した対象フォルダは外す")
    func smartLibraryRecords() throws {
        let library = try InMemoryLibrary(label: "corpus-smart")
        defer { library.close() }
        let corpus = MetadataCorpusStore(records: library.records)
        corpus.recordSmartLibraryScan(roots: ["/a", "/b"], bookIDs: ["/a/1.zip", "/a/2.zip", "/b/3.zip"], isTruncated: false)
        #expect(corpus.smartLibraryBookIDs == ["/a/1.zip", "/a/2.zip", "/b/3.zip"])
        corpus.recordSmartLibraryScan(roots: ["/a"], bookIDs: ["/a/4.zip"], isTruncated: true)
        #expect(corpus.smartLibraryBookIDs == ["/a/1.zip", "/a/2.zip", "/a/4.zip", "/b/3.zip"])
        corpus.recordSmartLibraryScan(roots: ["/a"], bookIDs: ["/a/4.zip"], isTruncated: false)
        #expect(corpus.smartLibraryBookIDs == ["/a/4.zip", "/b/3.zip"])
        corpus.keepSmartLibraryRoots(["/b"])
        #expect(corpus.smartLibraryBookIDs == ["/b/3.zip"])
    }

    @Test("記録したコレクションの本かを答える。まだ何も記録していなければ、どの本も「そうかもしれない」(true)")
    func recordsCollectionBook() throws {
        let library = try InMemoryLibrary(label: "corpus-collection")
        defer { library.close() }
        let corpus = MetadataCorpusStore(records: library.records)
        #expect(corpus.recordsCollectionBook("/a/1.zip"))
        corpus.recordCollectionBooks(["/a/1.zip"])
        #expect(corpus.recordsCollectionBook("/a/1.zip"))
        #expect(!corpus.recordsCollectionBook("/a/2.zip"))
        // 記録が変わったら答えも変わる(控えを作り直す)。
        corpus.recordCollectionBooks(["/a/2.zip"])
        #expect(!corpus.recordsCollectionBook("/a/1.zip"))
        #expect(corpus.recordsCollectionBook("/a/2.zip"))
    }
}
