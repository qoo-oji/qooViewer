import Combine
import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// 起動と終了のファイルの仕事をメインの外へ移したこと(ファイルシステムの窓口の段 1、計画の表 2 の 6・7)。
struct LaunchAndTerminationFileWorkTests {
    /// 起動の読み込み(規則・下書き・corpus.json)は、作る所・起動の組み立てではファイルを読まず、読み終える・移し終えるのを
    /// 待ってから使う。読んだ中身は以前(メインで同期に読んでいた)と同じ。
    @Test("起動の読み込みはメインで読まず、読み終えてから中身が揃う")
    func launchDocumentsLoadOffMain() async throws {
        let temporary = try TemporaryDirectory("launch-documents")

        // 規則: 作った直後は読んでいない(読むのはメインの外の仕事で、まだ走っていない)。読み終えると中身が揃う。
        let rulesFolder = DocumentFolder(testRoot: temporary.file("rules"))
        struct StoredRules: Encodable { var rulesDiff = ""; var stamps: [MetadataStamp]; var excludedFolders: [String] = [] }
        let stamps = (0..<3).map { MetadataStamp(name: "s\($0)", values: [.title: ["t\($0)"]]) }
        try rulesFolder.write(try JSONEncoder().encode(StoredRules(stamps: stamps)), as: "settings.json")
        let rules = MetadataRulesStore(document: DocumentRef(folder: rulesFolder, name: "settings.json"), legacyDefaults: nil)
        #expect(!rules.isLoaded)
        #expect(rules.stamps.isEmpty)
        await rules.waitUntilLoaded()
        #expect(rules.isLoaded)
        #expect(rules.stamps.map(\.name) == ["s0", "s1", "s2"])

        // 規則を使う所は読み終えるのを待つ: 読む前のストアから保存データを書き出しても、書き出す規則はファイルの中身
        // (読む前の既定の規則ではない)。
        let library = try InMemoryLibrary(label: "launch-documents")
        defer { library.close() }
        let diffFolder = DocumentFolder(testRoot: temporary.file("rules-diff"))
        let writer = await MetadataRulesStore.loaded(document: DocumentRef(folder: diffFolder, name: "settings.json"), legacyDefaults: nil)
        #expect(writer.update { $0.setPolicy("ownSeries", for: "compilations") }.isEmpty)
        let savedDiff = writer.rulesDiff
        #expect(!savedDiff.isEmpty)
        #expect(await eventuallyHere {
            diffFolder.read("settings.json").map { String(decoding: $0, as: UTF8.self).contains("compilations") } ?? false
        })
        let reader = MetadataRulesStore(document: DocumentRef(folder: diffFolder, name: "settings.json"), legacyDefaults: nil)
        #expect(!reader.isLoaded)
        var stores = library.stores
        stores.metadataRules = reader
        let (exported, _) = await LibraryImportExportService.buildExportFile(
            selection: .everything, stores: stores, cachesPageList: false)
        #expect(exported.metadataRules == savedDiff)

        // 下書き: 作る所では読まず、移すときに読んで行へ移し、ファイルを消す。
        let draftsFolder = DocumentFolder(testRoot: temporary.file("drafts"))
        let draft = MetadataDraftStore.Draft(
            confirmation: .notInSeries(fields: ConfirmedFields([.title: ["架空の題"]])), preset: nil)
        try draftsFolder.write(try JSONEncoder().encode(["/launch-books/0.cbz": draft]), as: "drafts.json")
        let drafts = MetadataDraftStore(document: DocumentRef(folder: draftsFolder, name: "drafts.json"))
        #expect(library.metadata.record(forBookID: "/launch-books/0.cbz") == nil)
        await drafts.migrate(into: library.metadata, records: library.records, rules: library.metadataRules.rules)
        #expect(library.metadata.record(forBookID: "/launch-books/0.cbz") != nil)
        #expect(!draftsFolder.exists("drafts.json"))

        // corpus.json: 起動の組み立ての移行(同期)は触らず、別の移行(メインの外で読む)が移して消す。
        let suite = PreferencesSuite(label: "launch-documents")
        defer { withExtendedLifetime(suite) {} }
        let corpusFolder = DocumentFolder(testRoot: temporary.file("corpus"))
        try corpusFolder.write(
            Data(#"{"version":1,"collectionBookIDs":["/launch-books/0.cbz","/launch-books/1.cbz"],"smartLibrary":{}}"#.utf8),
            as: "corpus.json")
        BookListMigration.migrateIfNeeded(records: library.records, settings: suite.defaults)
        #expect(corpusFolder.exists("corpus.json"))
        #expect(MetadataCorpusStore(records: library.records).collectionBookIDs.isEmpty)
        await BookListMigration.migrateCorpus(records: library.records, document: DocumentRef(folder: corpusFolder, name: "corpus.json"))
        #expect(MetadataCorpusStore(records: library.records).collectionBookIDs.count == 2)
        #expect(!corpusFolder.exists("corpus.json"))
    }

    /// 終了の片付けはメインの外で行い、メインは上限までしか待たない。上限で待つのをやめたら予約は残し(次の起動でやり直す)、
    /// 片付けはそのままメインの外で終わる。上限までに済めば予約を取り下げる。
    /// 読み終える前の規則の変更は断る(2026-12-18 のレビュー。以前は Release では読んだ中身で黙って上書きされ、止めるのは Debug の
    /// assert だけだった)。読み終えた後の中身はファイルのまま。
    @Test("読み終える前の規則の変更は理由を返して何も変えず、読み終えた後の中身はファイルのまま")
    func rulesAreNotChangedBeforeTheFileIsRead() async throws {
        let temporary = try TemporaryDirectory("rules-before-load")
        let folder = DocumentFolder(testRoot: temporary.file("rules"))
        let document = DocumentRef(folder: folder, name: "settings.json")
        let writer = await MetadataRulesStore.loaded(document: document, legacyDefaults: nil)
        #expect(writer.update { $0.setPolicy("ownSeries", for: "compilations") }.isEmpty)
        let saved = writer.rulesDiff
        #expect(await eventuallyHere {
            folder.read("settings.json").map { String(decoding: $0, as: UTF8.self).contains("compilations") } ?? false
        })
        let fileBefore = folder.read("settings.json")

        let store = MetadataRulesStore(document: document, legacyDefaults: nil)
        #expect(!store.isLoaded)
        #expect(!store.setRulesDiff("").isEmpty)
        #expect(!store.resetRules(.fileNames).isEmpty)
        #expect(store.rulesDiff.isEmpty)
        await store.waitUntilLoaded()
        #expect(store.rulesDiff == saved)
        #expect(folder.read("settings.json") == fileBefore)
        // 読み終えた後は変えられる。
        #expect(store.setRulesDiff("").isEmpty)
        #expect(store.rulesDiff.isEmpty)
    }

    @Test("終了の知らせで変えた規則は、保存を待ち終えた時点でファイルに書けている")
    func rulesChangedAtTerminationAreSaved() async throws {
        let library = try InMemoryLibrary()
        defer { library.close() }
        let temporary = try TemporaryDirectory("termination-rules")
        let folder = DocumentFolder(testRoot: temporary.file("rules"))
        let store = await MetadataRulesStore.loaded(document: DocumentRef(folder: folder, name: "settings.json"), legacyDefaults: nil)
        // 規則の窓の打ちかけの数は、この知らせで当たる(`IntField`)。ここでは知らせのたびに、変えた規則と既定を入れ替える。
        let observer = NotificationCenter.default.onMain(Records.willFinishWritesNotification, object: library.records) { _ in
            _ = store.rulesDiff.isEmpty ? store.update { $0.setPolicy("ownSeries", for: "compilations") } : store.setRulesDiff("")
        }
        defer { observer.cancel() }
        var missed = 0
        for round in 1...60 {
            library.records.finishWritesBeforeTermination()
            store.waitForSavesAtTermination()
            #expect(store.rulesDiff.isEmpty == round.isMultiple(of: 2))
            let saved = folder.read("settings.json").map { String(decoding: $0, as: UTF8.self) } ?? ""
            if saved.contains("compilations") == store.rulesDiff.isEmpty { missed += 1 }
        }
        #expect(missed == 0)
    }

    @Test("終了の片付けはメインの外で済み、上限で待つのをやめる")
    func terminationCleanupOffMain() async throws {
        let temporary = try TemporaryDirectory("termination-cleanup")
        let session = temporary.file("session")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: session.appendingPathComponent("0.tmp"))
        let folder = DocumentFolder(testRoot: temporary.file("caches"))
        for index in 0..<3_000 { try folder.write(Data("x".utf8), as: "\(index).bin") }
        let suite = PreferencesSuite(label: "termination-cleanup")
        defer { withExtendedLifetime(suite) {} }
        suite.defaults.set(true, forKey: QooViewerApp.pendingStoreResetDefaultsKey)
        suite.defaults.set(true, forKey: QooViewerApp.pendingFullResetDefaultsKey)
        let cleanUp = { (limit: Duration) in
            QooViewerApp.cleanUpAtTermination(
                defaults: suite.defaults, storeURL: temporary.file("store/default.store"), folders: [folder],
                replaceBackups: DocumentRef(folder: folder, name: "replace-backups.json"), sessionDirectory: session, limit: limit)
        }

        // 上限 0: 片付け(3,000 ファイル)を待たずに戻り、予約は残る。片付けはメインの外でそのまま終わる。
        cleanUp(.zero)
        #expect(suite.defaults.value(forKey: QooViewerApp.pendingStoreResetDefaultsKey) as Bool? == true)
        #expect(await eventuallyHere { !folder.exists("2999.bin") && !FileManager.default.fileExists(atPath: session.path) })
        #expect(suite.defaults.value(forKey: QooViewerApp.pendingStoreResetDefaultsKey) as Bool? == true)

        // 上限まで待てば、済んでから予約を取り下げる。
        cleanUp(QooViewerApp.terminationCleanupLimit)
        #expect(suite.defaults.value(forKey: QooViewerApp.pendingStoreResetDefaultsKey) as Bool? == nil)
        #expect(suite.defaults.value(forKey: QooViewerApp.pendingFullResetDefaultsKey) as Bool? == nil)
    }
}
