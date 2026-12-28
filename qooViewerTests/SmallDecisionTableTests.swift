import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// 画面の側から呼ばれる小さな決めごと(2026-12-28、カバレッジで見つけた、どの試験も通っていなかったもの)。
@MainActor
struct SmallDecisionTableTests {
    @Test("新しいウインドウの種類: 元のウインドウの性質を継ぐ。行き先で選んだ性質は、元のウインドウより優先する",
          arguments: [false, true])
    func windowGroups(isPrivate: Bool) {
        let source = AppState(isPrivateWindow: isPrivate)
        for (destination, book, folder) in [
            (BookOpenDestination.newWindow, isPrivate ? "private" : "book", isPrivate ? "private" : "normal"),
            (.newTab, isPrivate ? "private" : "book", isPrivate ? "private" : "normal"),
            (.newNormalWindow, "book", "normal"), (.newPrivateWindow, "private", "private"),
        ] {
            #expect(BookWindowGroup.id(for: destination, inheritingFrom: source) == book, "\(destination)")
            #expect(BookWindowGroup.id(forBrowsing: destination, inheritingFrom: source) == folder, "\(destination)")
        }
    }

    @Test("自動リネームの規則は、一覧のドラッグで落とした所へ動く")
    func movingAutoRenameRules() throws {
        let app = try AppStoresHarness(label: "move-rules")
        defer { app.close() }
        let store = app.stores.autoRenameStore
        let ids = (1...3).compactMap { _ in store.addRule()?.id }
        store.moveRules(fromOffsets: [0], toOffset: 3)
        #expect(store.rules.map(\.id) == [ids[1], ids[2], ids[0]])
        store.moveRules(fromOffsets: [2], toOffset: 0)
        #expect(store.rules.map(\.id) == ids)
    }

    @Test("メタデータの規則を JSON で直す: 読めない文は断って今の規則を残し、空にするとその半分だけ既定へ戻り、書き戻すと戻る")
    func editingRulesAsText() async throws {
        let temporary = try TemporaryDirectory("rules-text")
        let store = await MetadataRulesStore.loaded(
            document: DocumentRef(folder: DocumentFolder(testRoot: temporary.file("rules")), name: "settings.json"), legacyDefaults: nil)
        #expect(store.update { $0.setPolicy("ownSeries", for: "compilations") }.isEmpty)
        let changed = store.rulesDiff
        #expect(store.changedCount(.series) == 1)
        #expect(!store.setRulesDiff("{", for: .series).isEmpty)
        #expect(store.rulesDiff == changed)
        #expect(store.setRulesDiff("", for: .fileNames).isEmpty)
        #expect(store.changedCount(.series) == 1)
        #expect(store.setRulesDiff("", for: .series).isEmpty)
        #expect(store.changedCount(.series) == 0)
        #expect(store.setRulesDiff(changed, for: .series).isEmpty)
        #expect(store.changedCount(.series) == 1)
    }
}
