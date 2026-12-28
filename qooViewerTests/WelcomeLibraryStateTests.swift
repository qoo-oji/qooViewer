import Foundation
import Testing

@testable import qooViewer

/// ウェルカム画面の表示の状態(ViewModels/WelcomeLibraryState.swift)のうち、
/// **間違えると保存データが消える**選択の後始末だけを押さえる。
///
/// 編集モードのゴミ箱は「いま選ばれているもの」をまとめて削除する。選択が画面をまたいで
/// 残っていると、**目に見えていないものを消す**ことになるので、ライブラリ・モードを移ったとき・
/// コレクションの中へ入った/出たときに必ず捨てなければならない(選択の捨て方は didSet に
/// 集約してあり、画面側は自前で消さない)。編集モードの出入りでは捨てない(2026-09-27 から、選択はモードの外でもできる)。
///
/// 保存先は `SavedSettings.app` ではなくその場限りの suite
/// (テストは実物のアプリの中で走るため。PreferencesSuite のコメント参照)。
@MainActor
struct WelcomeLibraryStateTests {
    /// suite は最後まで生かしておく(deinit で領域ごと消えるため、テストの途中で解放されると
    /// 書き込み先が先に消える)。呼び出し側は `defer { withExtendedLifetime(suite) {} }` で
    /// 寿命をテストの終わりまで延ばす。
    private func makeState(_ label: String) -> (state: WelcomeLibraryState, suite: PreferencesSuite) {
        let suite = PreferencesSuite(label: label)
        return (WelcomeLibraryState(defaults: suite.defaults), suite)
    }

    @Test("クリックのたびに選択が入る/外れる")
    func selectionTogglesOnEachClick() {
        let (state, suite) = makeState("welcome-toggle")
        defer { withExtendedLifetime(suite) {} }
        let first = UUID()
        let second = UUID()

        state.toggleCollectionSelection(first)
        state.toggleCollectionSelection(second)
        #expect(state.collectionSelection.ids == [first, second])
        state.toggleCollectionSelection(first)
        #expect(state.collectionSelection.ids == [second])

        state.toggleItemSelection(first)
        #expect(state.itemSelection.ids == [first])
        state.toggleItemSelection(first)
        #expect(state.itemSelection.ids.isEmpty)
    }

    @Test("本を開いたときの後始末(endEditing)は、選択を残す(戻ってきたら同じ画面)")
    func endEditingKeepsTheSelection() {
        let (state, suite) = makeState("welcome-end-editing")
        defer { withExtendedLifetime(suite) {} }
        let collection = UUID()
        state.toggleCollectionSelection(collection)

        state.endEditing()
        #expect(state.collectionSelection.ids == [collection])
    }

    @Test("コレクションから一覧へ戻ると、出てきたコレクションが選ばれている")
    func leavingACollectionSelectsIt() {
        let (state, suite) = makeState("welcome-leave-collection")
        defer { withExtendedLifetime(suite) {} }
        let opened = UUID()
        state.openCollection(opened, keepingSearch: false)
        state.toggleItemSelection(UUID())

        state.leaveCollection()
        #expect(state.openedCollectionID == nil)
        #expect(state.collectionSelection.ids == [opened])
        #expect(state.itemSelection.ids.isEmpty)
        #expect(state.collectionSelection.cursor == opened)
    }

    @Test("モードを移ると選択を捨てる(見えていないものをゴミ箱が消さない)")
    func switchingModesClearsTheSelection() {
        let (state, suite) = makeState("welcome-mode-switch")
        defer { withExtendedLifetime(suite) {} }
        state.isLibraryFeatureEnabled = true
        state.isFileBrowserFeatureEnabled = true
        state.mode = .shelf
        state.toggleCollectionSelection(UUID())

        state.mode = .browser
        #expect(state.collectionSelection.ids.isEmpty)
    }

    @Test("コレクションの中へ入る/出ると、選択を捨てる")
    func movingBetweenTheGridAndACollectionClearsTheSelection() {
        let (state, suite) = makeState("welcome-navigate")
        defer { withExtendedLifetime(suite) {} }
        state.toggleCollectionSelection(UUID())

        state.openedCollectionID = UUID()
        #expect(state.collectionSelection.ids.isEmpty)

        state.toggleItemSelection(UUID())
        state.openedCollectionID = nil
        #expect(state.itemSelection.ids.isEmpty)

        // 場所が変わらない代入では何も起きない(@Published の再代入で選択を落とさない)。
        state.toggleItemSelection(UUID())
        state.openedCollectionID = nil
        #expect(state.itemSelection.ids.count == 1)
    }

    @Test("コレクショングループを移ると選択を捨てる")
    func switchingGroupsClearsTheSelection() {
        let (state, suite) = makeState("welcome-library-switch")
        defer { withExtendedLifetime(suite) {} }
        state.selectedLibraryID = UUID()
        state.toggleCollectionSelection(UUID())

        state.selectedLibraryID = UUID()
        #expect(state.collectionSelection.ids.isEmpty)

        // 同じグループを選び直しただけなら何も起きない。
        let current = state.selectedLibraryID
        state.toggleCollectionSelection(UUID())
        state.selectedLibraryID = current
        #expect(state.collectionSelection.ids.count == 1)
    }

    // MARK: - 表示中の並びと操作の相手(2026-10-04、状態と画面の監査 H-1)

    @Test("並びが変わると選択を並びに絞り、操作の相手は表示中 ∩ 選択(表示順)")
    func showingANewOrderPrunesTheSelection() {
        let (state, suite) = makeState("welcome-prune-collections")
        defer { withExtendedLifetime(suite) {} }
        let (a, b, c) = (UUID(), UUID(), UUID())
        state.showCollections([a, b, c])
        state.collectionSelection.set([a, c], cursor: nil, order: [a, c])
        #expect(state.targetCollectionIDs == [a, c])

        // c が見えなくなった(検索から外れた・別のウインドウが別のライブラリへ移した)。ゴミ箱とメニューの相手から外れる。
        state.showCollections([b, a])
        #expect(state.collectionSelection.ids == [a])
        #expect(state.targetCollectionIDs == [a])

        // 戻ってきても、外した選択は戻らない(見えていない間に消す相手にならない)。
        state.showCollections([a, b, c])
        #expect(state.targetCollectionIDs == [a])
    }

    @Test("コレクションの中の本も同じ決まりで絞る")
    func showingANewItemOrderPrunesTheItemSelection() {
        let (state, suite) = makeState("welcome-prune-items")
        defer { withExtendedLifetime(suite) {} }
        let (a, b) = (UUID(), UUID())
        state.showItems([a, b])
        state.itemSelection.set([a, b], cursor: nil, order: [a, b])
        state.showItems([b])
        #expect(state.itemSelection.ids == [b])
        #expect(state.targetItemIDs == [b])
    }

    @Test("一覧へ戻ったとき、出てきた棚が一覧に出ないなら選択に残さない(以前は見えないまま選ばれていた)")
    func leavingACollectionThatIsNoLongerShownSelectsNothing() {
        let (state, suite) = makeState("welcome-leave-hidden")
        defer { withExtendedLifetime(suite) {} }
        let (opened, other) = (UUID(), UUID())
        state.showCollections([opened, other])
        state.openCollection(opened, keepingSearch: true)
        state.leaveCollection()
        #expect(state.collectionSelection.ids == [opened])

        // 中で外した本が検索に当たっていて、戻った一覧にはもう出ない。一覧が出た時点で外れる。
        state.showCollections([other])
        #expect(state.collectionSelection.ids.isEmpty)
        #expect(state.targetCollectionIDs.isEmpty)
    }

    @Test("チップとホーム ▸ ライブラリは同じ決まり: 見ているライブラリなら一覧へ戻って出てきた棚を選ぶ(2026-10-04 の監査 H-13)")
    func showingTheCurrentLibraryLeavesTheCollection() {
        let (state, suite) = makeState("welcome-show-library")
        defer { withExtendedLifetime(suite) {} }
        let (current, other) = (UUID(), UUID())
        let opened = UUID()
        state.selectedLibraryID = current
        state.showCollections([opened])
        state.openCollection(opened, keepingSearch: true)

        state.showLibrary(current, currentLibraryID: current)
        #expect(state.openedCollectionID == nil)
        #expect(state.collectionSelection.ids == [opened])

        // 別のライブラリへは移る(開いていたコレクションからは出る)。
        state.openCollection(opened, keepingSearch: true)
        state.showLibrary(other, currentLibraryID: current)
        #expect(state.selectedLibraryID == other)
        #expect(state.openedCollectionID == nil)
    }

    @Test("別のライブラリへ移したコレクションだけを選択から外し、関係ない選択は残す(監査 H-13)")
    func movingCollectionsAwayKeepsTheRestOfTheSelection() {
        let (state, suite) = makeState("welcome-moved-away")
        defer { withExtendedLifetime(suite) {} }
        let (first, second, third) = (UUID(), UUID(), UUID())
        state.showCollections([first, second, third])
        state.toggleCollectionSelection(first)
        state.toggleCollectionSelection(second)

        // 選択の外のタイル(third)を右クリックして移した。
        state.collectionsMovedAway([third])
        #expect(state.collectionSelection.ids == [first, second])

        state.collectionsMovedAway([first])
        #expect(state.collectionSelection.ids == [second])

        // 開いていたコレクションを移したら一覧へ戻る。
        state.openCollection(second, keepingSearch: true)
        state.collectionsMovedAway([second])
        #expect(state.openedCollectionID == nil)
    }
}
