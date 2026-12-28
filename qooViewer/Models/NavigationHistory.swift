/// 戻る/進むの履歴(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B13)。ファイルブラウザとサイドパネルの
/// フォルダブラウザが同じ 2 本の積み場所と積み方(移ると進む先を捨てる・深さの上限・戻ると今の場所を進む先へ)をそれぞれ書いていた
/// のを、ここ 1 つにした。積む 1 件(場所・離れたときの位置・選んでいたもの)の中身は画面ごとに違うので型引数にする。
nonisolated struct NavigationHistory<Entry> {
    /// 戻る先の深さ(2026-10-25 のリークの点検 ―― 以前は上限が無く、1 つのウインドウで本を開くたび・フォルダを行き来するたびに増え、
    /// ファイル操作の知らせのたびに全部を付け替え直していた)。
    static var depth: Int { 100 }

    private var back: [Entry] = []
    private var forward: [Entry] = []

    /// - Parameter path: 辿ってきた道筋(古い順)。履歴を道筋ごと置き換えるときに渡す。
    init(path: [Entry] = []) {
        back = path
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    /// 戻る先の直前(上へ移るとき、そこが上の場所なら離れたときの位置へ戻すため)。
    var lastBack: Entry? { back.last }

    /// 別の場所へ移る(今の場所を戻る先へ積み、進む先を捨てる)。
    mutating func visit(leaving current: Entry) {
        pushBack(current)
        forward.removeAll()
    }

    /// 戻る。戻る先が無ければ nil(今の場所は積まない)。
    mutating func goBack(leaving current: @autoclosure () -> Entry) -> Entry? {
        guard let entry = back.popLast() else { return nil }
        forward.append(current())
        return entry
    }

    /// 進む。進む先が無ければ nil。
    mutating func goForward(leaving current: @autoclosure () -> Entry) -> Entry? {
        guard let entry = forward.popLast() else { return nil }
        pushBack(current())
        return entry
    }

    /// 積んである全部を付け替える(アプリ自身がファイルを動かした。名前が変わっただけで中身は同じなので位置は残す)。
    mutating func relocate(_ transform: (Entry) -> Entry) {
        back = back.map(transform)
        forward = forward.map(transform)
    }

    private mutating func pushBack(_ entry: Entry) {
        back.append(entry)
        if back.count > Self.depth { back.removeFirst() }
    }
}
