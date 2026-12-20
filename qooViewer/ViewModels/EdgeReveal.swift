import AppKit
import Combine

/// ウインドウの端にカーソルを近づけたときだけ出すもの(隠す設定のツールバー・プログレスバー・サイドパネル)の出し入れ。
/// ウインドウごとに 1 つで、`AppState` が持つ(2026-12-20。それまでは `ViewerView` と `ContentView` が「待つ・取り消す・確かめ直す・出す」を
/// 3 回書き、`AppState` の値と閉包で譲り合っていた)。
///
/// 使う側は端ごとに規則(`setRule`)を渡し、「今この位置は帯の中か」だけを答える。ここが決めるのは:
/// - **待つ**: 環境設定「表示までの時間」(部品ごと。既定 0 = すぐ)だけ帯に留まってから出す。隠すほうは待たない(ユーザー要望: 別のウインドウや
///   メニューバーへ移動したいだけのときに、通りすがりで反応しないように)。
/// - **譲り合う**: 先に出ている端があれば、もう片方は新しく出さない。帯は角で重なるので、これが無いと、ツールバーの上を横へ動かしただけで
///   サイドパネルが出る・サイドパネルを出したまま上へ動かすとツールバーまで出る(ユーザー報告)。
/// - **ウインドウの外へ出たら全部隠す**(ユーザー要望)。
/// - **メニューを開いている間は出しも隠しもしない**: 開いたメニューはウインドウの外へはみ出すので、項目を選ぼうと動かした瞬間に、メニューを
///   載せているパネルごと消えてしまう。メニューの追跡中にビューを消すと macOS 26 ではメインメニューの再構築が走って落ちることもある
///   (ViewerView.pendingThumbnailGridDismissAfterMenu のコメント)。
///
/// マウスが動くたびに通る経路なので、`shown` は**変わるときだけ**書く(`@Published` は同じ値の代入でも発火し、ウインドウ全体が再評価される)。
@MainActor
final class EdgeReveal: ObservableObject {
    enum Part: Hashable {
        case toolbar, progressBar, sidePanel
    }

    /// 同時に反応する部品の組。ツールバーとプログレスバーは、上端・下端のどちらに入っても両方が対象(待つ時間だけが別)。
    /// 並びは、同じ 1 回の移動で両方の帯に入ったとき(ウインドウの角)に先に見る順。
    enum Edge: CaseIterable {
        case chrome, sidePanel

        var parts: Set<Part> {
            switch self {
            case .chrome: [.toolbar, .progressBar]
            case .sidePanel: [.sidePanel]
            }
        }
    }

    enum Answer: Equatable {
        /// 今は出しも閉じもしない(サイドパネルから開いた名前の変更のダイアログの間。ウインドウの外へ出ても全部そのままにする)。
        case hold
        case outside
        /// 帯の中。出す部品と、それぞれの待つ時間(ナノ秒)。
        case inside([Part: UInt64])
    }

    /// 位置はウインドウ座標(`NSEvent.locationInWindow` と同じ。原点は左下)。
    typealias Rule = (CGPoint, NSWindow) -> Answer

    /// 今出ている部品。1 つでもある間だけ、ほかのアプリの上の動きも見張る。グローバルモニタはこのアプリの外のマウス移動すべてで呼ばれるため。
    @Published private(set) var shown: Set<Part> = [] {
        didSet { updateOutsideMonitor() }
    }

    private var rules: [Edge: Rule] = [:]
    private var waits: [Part: Task<Void, Never>] = [:]
    private var window: (() -> NSWindow?)?
    private var isMenuTracking = false
    private let mouseMonitor = EventMonitor()
    private let outsideMonitor = EventMonitor()
    private let menuObservers = NotificationObserverTokens()

    private let cursor: () -> NSPoint
    private let isKeyWindow: @MainActor (NSWindow) -> Bool

    /// 引数はテストがカーソルの位置(スクリーン座標)とキーウインドウかを差し込む口。
    init(
        cursor: @escaping () -> NSPoint = { NSEvent.mouseLocation },
        isKeyWindow: @escaping @MainActor (NSWindow) -> Bool = { $0.isKeyWindow }
    ) {
        self.cursor = cursor
        self.isKeyWindow = isKeyWindow
    }

    func isShown(_ part: Part) -> Bool { shown.contains(part) }

    // MARK: - 登録

    /// 端の規則を登録する(nil で外す)。その端は隠した所から始まる。
    ///
    /// 規則はビューの写しを掴み、その写しは `AppState`(= この型の持ち主)を掴むので、外し忘れると閉じたウインドウが残る。ビューアは
    /// `activeViewerToken` の確かめの中で外す(古い本の片付けが、新しい本の規則と表示を消さないように)。
    func setRule(_ rule: Rule?, for edge: Edge) {
        rules[edge] = rule
        hide(edge)
    }

    /// マウスとメニューの見張りを付ける。付いていれば何もしない。
    func start(window: @escaping () -> NSWindow?) {
        guard self.window == nil else { return }
        self.window = window
        mouseMonitor.install(matching: [.mouseMoved]) { [weak self] event in
            self?.cursorMoved(event)
            return event
        }
        menuObservers.add(NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTrackingChanged(true) }
        })
        menuObservers.add(NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTrackingChanged(false) }
        })
    }

    /// 見張り・規則・待ちをすべて外す。`.onDisappear` とウインドウの `willClose` の両方から呼ぶ(ウインドウごと閉じると `.onDisappear` が
    /// 来ないことがある)。2 度呼んでも何もしない。
    func stop() {
        hide()
        rules = [:]
        window = nil
        isMenuTracking = false
        mouseMonitor.remove()
        outsideMonitor.remove()
        menuObservers.removeAll()
    }

    // MARK: - 出し入れ

    private func cursorMoved(_ event: NSEvent) {
        // ウインドウの外へ出ていれば、帯の判定より先にすべて閉じる。このアプリのほかのウインドウ宛ての移動も、この確かめには使う。
        guard let window = window?(), !closeIfCursorLeft(), event.window === window else { return }
        for edge in Edge.allCases { follow(edge, at: event.locationInWindow) }
    }

    /// マウスが動いた先に合わせる。
    func follow(_ edge: Edge, at location: CGPoint) {
        guard !isMenuTracking, let window = window?(), let rule = rules[edge] else { return }
        switch rule(location, window) {
        case .hold:
            break
        case .outside:
            hide(edge)
        case .inside(let delays):
            guard isFree(for: edge) else { return cancelWaits(edge.parts) }
            reveal(delays, on: edge)
        }
    }

    /// **今のカーソルの位置**に、待たずに合わせる(本を開いたとき・フルスクリーンに出入りしたとき。マウスの移動を待つと、隠す設定なのに
    /// カーソルを一度動かすまで出たままになる。2026-09-27)。
    func settle(_ edge: Edge) {
        hide(edge)
        guard isFree(for: edge), case .inside(let delays) = answerAtCursor(edge) else { return }
        shown.formUnion(delays.keys)
    }

    /// 待ちも取り消して隠す。nil は全部。
    func hide(_ edge: Edge? = nil) {
        let parts = edge?.parts ?? Edge.allCases.reduce(into: []) { $0.formUnion($1.parts) }
        cancelWaits(parts)
        if !shown.isDisjoint(with: parts) { shown.subtract(parts) }
    }

    /// カーソルがウインドウの外に出ていれば全部隠し、true を返す。
    ///
    /// 呼ぶ側の知らせ ―― 自分宛ての移動・ほかのアプリ宛ての移動・メニューバーへ抜けたときの `WindowMouseExitAccessor` ―― はどれも「出たかも
    /// しれない」でしかないので、ここで実際の位置を見る。枠の中かだけで決め、ほかのアプリのウインドウが上に重なっている場合は外と見なさない
    /// (そのときはパネル自体が隠れていて実害が無い)。
    @discardableResult
    func closeIfCursorLeft() -> Bool {
        let location = cursor()
        guard let window = window?(), !window.frame.contains(location) else { return false }
        let locationInWindow = window.convertPoint(fromScreen: location)
        guard !isMenuTracking, !rules.values.contains(where: { $0(locationInWindow, window) == .hold }) else { return true }
        hide()
        return true
    }

    func menuTrackingChanged(_ isTracking: Bool) {
        isMenuTracking = isTracking
        // 閉じた時点でカーソルが本当に外にあれば、改めて閉じる。閉じた直後はまだメニューの後始末が走っていることがあるので、ビューを消しうる
        // 判定は次のループへ回す(型コメントの macOS 26 のクラッシュ)。
        if !isTracking { DispatchQueue.main.async { [weak self] in self?.closeIfCursorLeft() } }
    }

    private func reveal(_ delays: [Part: UInt64], on edge: Edge) {
        let hidden = delays.filter { !shown.contains($0.key) }
        let now = Set(hidden.filter { $0.value == 0 }.keys)
        cancelWaits(now)
        if !now.isEmpty { shown.formUnion(now) }
        // 既に待っているものは積み直さない。積み直すと、帯の中で動かし続けている限りいつまでも出ない。
        for (part, delay) in hidden where delay > 0 && waits[part] == nil {
            waits[part] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self else { return }
                waits[part] = nil
                // 待つ間にウインドウの外(メニューバー・ほかのアプリ)へ抜けると移動の知らせが届かず、待ちが取り消されないまま残ることがある。
                // それを避けるための設定なので、出す前に今の位置で確かめ直す。
                guard !isMenuTracking, isFree(for: edge),
                      case .inside(let delays) = answerAtCursor(edge), delays[part] != nil else { return }
                shown.insert(part)
            }
        }
    }

    private func cancelWaits(_ parts: Set<Part>) {
        for part in parts { waits.removeValue(forKey: part)?.cancel() }
    }

    /// ほかの端が出ていないか。
    private func isFree(for edge: Edge) -> Bool { shown.isSubset(of: edge.parts) }

    /// 今のカーソルの位置での答え。キーウインドウでない・カーソルがウインドウの外なら `.outside`。
    private func answerAtCursor(_ edge: Edge) -> Answer {
        let location = cursor()
        guard let window = window?(), isKeyWindow(window), window.frame.contains(location), let rule = rules[edge] else { return .outside }
        return rule(window.convertPoint(fromScreen: location), window)
    }

    /// 自分宛ての移動しか見ない `mouseMonitor` には、ほかのアプリの上へ出た後の動きが届かないので、それを補う。帯の判定には使わない
    /// (重なったほかのアプリの上でも、座標だけはこのウインドウの中になりうる)。
    private func updateOutsideMonitor() {
        guard !shown.isEmpty else { return outsideMonitor.remove() }
        outsideMonitor.installGlobal(matching: [.mouseMoved]) { [weak self] _ in self?.closeIfCursorLeft() }
    }
}
