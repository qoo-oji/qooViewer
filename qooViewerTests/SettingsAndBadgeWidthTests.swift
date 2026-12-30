import AppKit
import SwiftUI
import Testing

@testable import qooViewer

/// 文言の長さから割り出した幅が、実際に描いたものと合うか(表示言語ごと)。
@MainActor
struct SettingsAndBadgeWidthTests {
    private func width(_ view: some View, _ locale: Locale) -> CGFloat {
        NSHostingView(rootView: view.environment(\.locale, locale).fixedSize()).fittingSize.width
    }

    @Test("環境設定のウインドウを開くボタンは、短い文言でも、幅を揃える相手のいちばん長い文言の幅になる", arguments: ["ja", "en"])
    func settingsWindowButtonsShareTheWidth(language: String) {
        let locale = Locale(identifier: language)
        let short = SettingsWindowButtons.Item(title: "Delete History…", systemImage: "trash", windowID: "a")
        let long = SettingsWindowButtons.Item(title: "Import Collection Covers…", systemImage: "trash", windowID: "b", isDisabled: true)
        let shared = width(SettingsWindowButtons(items: [short], widthOf: [short, long]), locale)
        #expect(shared == width(SettingsWindowButtons(items: [long], widthOf: [short, long]), locale))
        #expect(shared > width(SettingsWindowButtons(items: [short], widthOf: [short]), locale))
    }

    @Test("形式のバッジの幅の見積もりは、描いたバッジより狭くない", arguments: ["ja", "en"])
    func badgeWidthCoversItsText(language: String) {
        let locale = Locale(identifier: language)
        for bookID in ["/b/a.cbz", "/b/a.epub", "/b/folder", "stacknest:b"] {
            let drawn = width(FormatBadgeView(bookID: bookID), locale)
            let estimated = FormatBadgeView.estimatedWidth(bookID: bookID, locale: locale)
            #expect(drawn > 10 && drawn <= estimated, "\(bookID): \(drawn) / \(estimated)")
        }
    }
}
