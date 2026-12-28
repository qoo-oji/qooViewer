import SwiftUI

/// ホームの一覧のスクロール位置の控え(ウインドウごと。publish しない)。
///
/// ■ なぜ要るのか(2026-09-27、利用者の報告)
/// 本を開いている間、ホームの画面は丸ごと捨てられ(`ContentView` が `WelcomeView` を `ViewerView` に差し替える)、ホームへ
/// 戻ると一覧はすべて作り直される。選択・開いているコレクションや束はウインドウの状態が持っているので戻るが、スクロールは
/// 一覧(SwiftUI の `ScrollView` / AppKit の `NSScrollView`)の中にしか無く、先頭から見せ直していた。
/// 位置を場面ごとの鍵(どのライブラリ・コレクション・棚・束か)で控え、同じ場面の一覧が作り直されたらそこから見せる。
///
/// - SwiftUI の一覧(コレクションの一覧と中身、スマートライブラリのグリッド)は、スクロールするたびに控えを書き換え
///   (`HomeShelfGrid`)、現れたときに戻す
/// - AppKit の一覧(スマートライブラリのリスト)は、捨てられるときに控え(`dismantleNSView`)、作られたときに戻す
///   (`HomeWheelScrollView.restoreScrollOrigin`)
/// - **戻す途中を見せない**(2026-09-27、表示の切り替えの監査)。SwiftUI の一覧は、作り直した ScrollView に最初から控えの位置を渡す
///   (`HomeShelfGrid.startingY`。2026-12-28 ―― それまでは戻し終えるまで透明にしていて、切り替えのたびに空か先頭のコマが見えた。
///   利用者の報告)。AppKit の一覧は、控えの位置に着くまで透明にしておく(`HomeWheelScrollView.restoreScrollOrigin`)
/// - AppKit の一覧は、戻したら控えを捨てる(`take`)。コレクションに入るとき・束から出るときは、その中の控えを捨てる
///   (入り直したら先頭から、という今までの見え方を変えないため。`forget`)
@MainActor
final class HomeScrollMemory {
    private var origins: [String: CGPoint] = [:]
    #if DEBUG
    /// 実機の検証(Debug の制御口)が読む、グリッドの寸法の控え(グリッドが入れる)。
    weak var debugGridTracker: PanelListScrollTracker?
    #endif

    func save(_ origin: CGPoint, for key: String) {
        origins[key] = origin
    }

    /// 控えを覗く(捨てない)。作り直したグリッドが最初の位置に使う(`HomeShelfGrid.startingY`)。
    func peek(for key: String) -> CGPoint? {
        origins[key]
    }

    /// 控えを取り出して捨てる。
    func take(for key: String) -> CGPoint? {
        origins.removeValue(forKey: key)
    }

    func forget(_ key: String) {
        origins.removeValue(forKey: key)
    }
}

/// SwiftUI の一覧の位置を控える(`HomeShelfGrid` が使う)。スクロールのたびに実測が届くので、`@State` の値ではなく参照型に持つ。
@MainActor
final class HomeScrollRestorer {
    struct Metrics: Equatable {
        var offsetY: CGFloat
        var contentHeight: CGFloat
        var visibleHeight: CGFloat

        init(_ geometry: ScrollGeometry) {
            offsetY = geometry.contentOffset.y
            contentHeight = geometry.contentSize.height
            visibleHeight = geometry.containerSize.height
        }

        init(offsetY: CGFloat, contentHeight: CGFloat, visibleHeight: CGFloat) {
            self.offsetY = offsetY
            self.contentHeight = contentHeight
            self.visibleHeight = visibleHeight
        }
    }

    private var isPlaced = false

    /// 一覧を作り直し、最初の位置を渡した。
    func begin() { isPlaced = false }

    /// 実測が届いた。控えを書き換える。渡した最初の位置に中身が届かなければ(離れている間に項目が減った)、届く所を返す(呼び出し側が
    /// 動かす)。中身の高さが 0 の実測(捨てる途中)は見ない。
    func observe(_ metrics: Metrics, key: String, memory: HomeScrollMemory) -> CGFloat? {
        guard metrics.contentHeight > 0, metrics.visibleHeight > 0 else { return nil }
        if !isPlaced {
            let reachable = max(0, metrics.contentHeight - metrics.visibleHeight)
            guard metrics.offsetY <= reachable + 0.5 else { return reachable }
            isPlaced = true
        }
        memory.save(CGPoint(x: 0, y: metrics.offsetY), for: key)
        return nil
    }
}
