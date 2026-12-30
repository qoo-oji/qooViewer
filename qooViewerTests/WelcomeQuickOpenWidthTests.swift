import Foundation
import SwiftUI
import Testing

@testable import qooViewer

/// ウェルカム画面の一覧の列幅(Views/Welcome/ClassicWelcomeView.swift の `WelcomeQuickOpenWidth`)。
///
/// ユーザー要望から生まれた計算 ―― 「列が狭くてファイル名が『…』で省略され、何の本か
/// 分からない」。実際に表示する名前の長さと、行末の形式バッジの幅を実測して決める。
/// ここで固定するのは寸法そのものではなく、**どんな入力でも守られるべき性質**:
/// 上限と下限、収まらないときはウインドウの内側に収めること、そして「窓がどれだけ狭くても下限は割らない」。
@MainActor
struct WelcomeQuickOpenWidthTests {
    private func item(_ title: String, bookID: String = "/books/a.cbz") -> WelcomeQuickOpenItem {
        WelcomeQuickOpenItem(id: title, title: title, bookID: bookID, locationText: bookID, action: {})
    }

    private func column(_ title: String, _ titles: [String],
                        bookID: String = "/books/a.cbz") -> WelcomeQuickOpenColumn {
        WelcomeQuickOpenColumn(title: title, items: titles.map { item($0, bookID: bookID) })
    }

    private func resolved(_ column: WelcomeQuickOpenColumn, width: CGFloat) -> CGFloat {
        WelcomeQuickOpenWidth.resolved(for: column, availableWidth: width, locale: Locale(identifier: "en_US"))
    }

    private let longNames = [String(repeating: "とても長いファイル名", count: 8)]

    @Test("短い名前でも下限を割らない")
    func shortNamesStillGetTheMinimumWidth() {
        #expect(resolved(column("履歴", ["a"]), width: 2000) >= WelcomeQuickOpenWidth.minColumn)
    }

    @Test("名前が極端に長くても上限で頭を押さえる(中央の塊が横に伸びすぎない)")
    func veryLongNamesAreCappedAtTheMaximum() {
        #expect(resolved(column("履歴", longNames), width: 5000) <= WelcomeQuickOpenWidth.maxColumn)
    }

    @Test("収まるなら希望幅そのまま(窓を広げても縮まない)")
    func aFittingLayoutKeepsTheIdealWidths() {
        let recent = column("履歴", ["a", "b", "c"])
        #expect(resolved(recent, width: 3000) == resolved(recent, width: 5000))
    }

    @Test("収まらないときは、ウインドウの内側に収める")
    func anOverflowingLayoutIsScaledDownToFit() {
        #expect(resolved(column("履歴", longNames), width: 400) == 400 - WelcomeQuickOpenWidth.windowMargin * 2)
    }

    @Test("窓がどれだけ狭くても下限は割らない(そのときだけ横へはみ出すのを許す)")
    func theMinimumWinsOverAVeryNarrowWindow() {
        #expect(resolved(column("履歴", longNames), width: 120) == WelcomeQuickOpenWidth.minColumn)
    }

    @Test("幅の実測が届く前(0 以下)は、従来の固定幅 520 で見積もる")
    func anUnknownWindowWidthFallsBackToTheAssumedWidth() {
        #expect(resolved(column("履歴", longNames), width: 0) == 520)
    }

    @Test("形式バッジのぶんも見込む(同じ名前でも、バッジが広い形式の列は広くなる)")
    func theFormatBadgeIsIncludedInTheEstimate() {
        // バッジの文字数が違う 2 つ ―― 「7Z」と「フォルダ」(拡張子なし)。
        let narrowBadge = column("履歴", ["同じ長さのファイル名"], bookID: "/books/a.7z")
        let wideBadge = column("履歴", ["同じ長さのファイル名"], bookID: "/books/no-extension")
        #expect(resolved(wideBadge, width: 2000) >= resolved(narrowBadge, width: 2000))
    }
}
