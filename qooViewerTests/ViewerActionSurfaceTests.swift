import AppKit
import Testing

@testable import qooViewer

/// 割り当てられる操作(`ViewerAction`)が、本物のビューアで決めたとおりに効くこと(2026-12-28)。
@MainActor
@Suite(.serialized)
struct ViewerActionSurfaceTests {
    /// 操作の結果。
    private enum Effect {
        /// 5 ページ目(全 10 ページ・単ページ表示・左から右)から、このページへ移る。
        case page(Int)
        /// ページは替わらない(何も起きないことは待てないので、続けて 1 ページ進めて 6 ページ目になることで見る)。
        case stays
        /// メニューの写しが、こう変わる。
        case menu((ViewerMenuState) -> Bool)
        /// 画面がこう変わる。
        case screen(([WindowHarness.Element]) -> Bool)
        /// 別のウインドウ・シートを出す、アプリやタブを閉じる(利用者の画面に出るので、ここでは試さない)。
        case leavesTheWindow
    }

    /// **操作を足したら、ここに結果を書かないとビルドが通らない。**
    private func effect(of action: ViewerAction) -> Effect {
        switch action {
        case .spatialLeft, .movePrevious, .shiftOnePageLeft: .page(4)
        case .spatialRight, .moveNext, .shiftOnePageRight: .page(6)
        case .firstPage, .spatialEndLeft, .jumpToPercentile0: .page(1)
        case .lastPage, .spatialEndRight, .jumpToPercentile90: .page(10)
        case .jumpToPercentile10: .page(2)
        case .jumpToPercentile20: .page(3)
        case .jumpToPercentile30: .page(4)
        case .jumpToPercentile40: .page(5)
        case .jumpToPercentile50: .page(6)
        case .jumpToPercentile60: .page(7)
        case .jumpToPercentile70: .page(8)
        case .jumpToPercentile80: .page(9)
        // 画面に収まっているページでは、1 画面ぶんの送りは次のページへ進み、スクロールだけの操作は何もしない。
        case .scrollAndMoveNext, .scrollAndMoveSpatialRight: .page(6)
        case .scrollAndMovePrevious, .scrollAndMoveSpatialLeft: .page(4)
        case .scrollScreenDown, .scrollScreenUp, .scrollToPageStart, .scrollToPageEnd, .scrollUp, .scrollDown, .scrollLeft, .scrollRight:
            .stays
        case .nextBookmark: .page(9)
        case .previousBookmark: .page(2)
        case .toggleDisplayMode: .menu { $0.isSpreadMode }
        case .toggleReadingDirection: .menu { $0.isRightToLeft }
        case .cycleScalingMode: .menu { $0.scalingMode == .fitWidth }
        case .toggleContrastCorrection: .menu { $0.isContrastCorrectionEnabled }
        case .toggleSlideshow: .menu { $0.isSlideshowActive }
        case .toggleLoupe: .menu { $0.isLoupeActive }
        case .toggleBookmark: .screen { $0.button("Remove This Page from Bookmarks") != nil }
        case .showThumbnailGrid: .screen { $0.texts.contains("Page List (Total 10 pages)") }
        case .returnToWelcome: .screen { $0.button("Inspector") != nil && $0.button("Next Image") == nil }
        case .previousBook: .screen { $0.texts.contains("(1 / 1)") }
        case .nextBook: .screen { $0.texts.contains("(1 / 2)") }
        case .autoLayoutFromCurrentView, .showBookmarkList, .showActualSizeLeft, .showActualSizeRight, .closeWindow, .closeTab,
             .quitApplication, .none:
            .leavesTheWindow
        }
    }

    @Test("どの操作も、決めた結果になる")
    func everyActionHasItsEffect() async throws {
        let window = try await WindowHarness.openBookWindow(label: "actions") { app in
            app.stores.preferences.defaultDisplayMode = .single
            app.stores.preferences.defaultReadingDirectionSetting = .leftToRight
            for (name, count) in [("Book 1", 1), ("Book 2", 10), ("Book 3", 2)] {
                try FixtureFolder.make(at: app.temporary.file("shelf/\(name)"), pages: (1...count).map {
                    .init(String(format: "%02d.png", $0), number: UInt8($0))
                })
            }
        }
        defer { window.close() }
        let book = window.app.temporary.file("shelf/Book 2")
        try await window.open(book)
        for (index, name) in [(1, "02"), (8, "09")] {
            window.stores.bookmarkStore.addBookmark(
                bookID: book.path, pageIndex: index, pageKey: book.appendingPathComponent("\(name).png").path, name: name, anchors: nil,
                recording: .kept)
        }
        for action in ViewerAction.allCases {
            let name = String(describing: action)
            // 5 ページ目・単ページ・左から右から始める。
            if window.state.currentBook?.sourceURL.lastPathComponent != "Book 2" { try await window.open(book) }
            window.state.viewer?.jumpToPageIndex(4)
            try await window.waitForTexts("(5 / 10)")
            let before = window.state.menu.viewer
            switch effect(of: action) {
            case .leavesTheWindow:
                continue
            case .page(let page):
                window.state.viewer?.performViewerAction(action)
                try await window.waitForScreen("\(name): \(page) ページ目にならない") { $0.texts.contains("(\(page) / 10)") }
            case .stays:
                window.state.viewer?.performViewerAction(action)
                window.state.viewer?.performViewerAction(.moveNext)
                try await window.waitForScreen("\(name): ページが替わった") { $0.texts.contains("(6 / 10)") }
            case .menu(let isDone):
                #expect(!isDone(before), "\(name)")
                window.state.viewer?.performViewerAction(action)
                #expect(await eventuallyHere { isDone(window.state.menu.viewer) }, "\(name)")
                // もう一度で戻る(表示モードは 4 つを一巡りして戻る)。
                for _ in 0..<(action == .cycleScalingMode ? 3 : 1) { window.state.viewer?.performViewerAction(action) }
                #expect(await eventuallyHere { !isDone(window.state.menu.viewer) }, "\(name): 戻らない")
            case .screen(let isDone):
                #expect(!isDone(window.screen()), "\(name)")
                window.state.viewer?.performViewerAction(action)
                try await window.waitForScreen("\(name) の結果が出ない", isDone)
                // 次の操作のために戻す。
                if [.toggleBookmark, .showThumbnailGrid].contains(action) { window.state.viewer?.performViewerAction(action) }
            }
        }
    }

    @Test("見開きで 1 ページだけずらすと、組の相手が替わる。右から左では、左右の操作の向きが逆になる")
    func shiftingAndDirectionInSpreads() async throws {
        let window = try await WindowHarness.openBookWindow(label: "actions-spread") { app in
            app.stores.preferences.defaultDisplayMode = .spread
            app.stores.preferences.defaultReadingDirectionSetting = .rightToLeft
            try FixtureFolder.make(at: app.temporary.file("Book"), pages: (1...8).map { .init("0\($0).png", number: UInt8($0)) })
        }
        defer { window.close() }
        try await window.open(window.app.temporary.file("Book"))
        func pages() -> [Int] {
            window.state.currentBookPages.enumerated().filter { window.state.currentVisiblePageSortKeys.contains($0.element.sortKey) }
                .map { $0.offset + 1 }
        }
        #expect(await eventuallyHere { pages() == [1, 2] })
        for (action, expected) in [
            (ViewerAction.spatialLeft, [3, 4]), (.shiftOnePageLeft, [4, 5]), (.shiftOnePageRight, [3, 4]), (.spatialRight, [1, 2]),
            (.spatialEndLeft, [8]), (.spatialEndRight, [1, 2]),
        ] {
            window.state.viewer?.performViewerAction(action)
            #expect(await eventuallyHere { pages() == expected }, "\(action): \(pages())")
        }
    }
}
