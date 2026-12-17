import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

extension MetadataRulesStoreTests {
    @Test("規則の差分(settings.json)の保存は FileSystem の上で走り、続けて 2 回変えると後の中身が残る(段 8)")
    func rulesSaveOffTheMainThread() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("qooViewerTests.rules-save.\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = await MetadataRulesStore.loaded(document: .testFile(url), legacyDefaults: nil)
        #expect(store.update { $0.setPolicy("ownSeries", for: "compilations") }.isEmpty)
        let first = store.rules.contentHash
        #expect(store.update { $0.setPolicy("notInSeries", for: "compilations") }.isEmpty)
        let hash = store.rules.contentHash
        #expect(hash != first)
        // 書き終えるまで条件を待つ(読み直した規則が、後の変更を含む今の規則と同じになる)。
        #expect(await eventuallyHereAwaiting { await MetadataRulesStore.loaded(document: .testFile(url), legacyDefaults: nil).rules.contentHash == hash })
        #expect(store.storageIssue == nil)
    }
}
