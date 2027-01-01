import AppKit
import Combine
import SwiftUI

/// ホーム画面の一覧を**物理マウスホイール**で転がしたときの、1ノッチぶんのスクロール量
/// (ユーザー要望 2026-09-23)。リストは「行数」、アイコン/グリッドは「グリッドの行数」で決める
/// (環境設定「外観」→「ホーム」→「スクロール」。`AppearanceSettings.homeListWheelScrollRows` /
/// `homeGridWheelScrollRows`)。
///
/// ■ なぜ自前で動かすのか
/// 高解像度スクロールに対応したマウス(いまどきのものはたいていそう)は、物理ホイールでも
/// `hasPreciseScrollingDeltas == true`・`scrollingDeltaY = ±13.0` で届く。AppKitはその13ptを
/// そのまま動かすので、**行の高さやセルの大きさに関わらず1ノッチ13pt**にしかならず、行や
/// カバーの大きさを変えても手応えが変わらなかった。
///
/// ■ 対象は物理ホイールだけ
/// トラックパッド(とMagic Mouseの指でなぞる操作)は1回の操作が細かいイベントの連なりとして
/// 届くため「1回ぶん」に意味が無い。判定はこのアプリの他の箇所と同じ`phase`/`momentumPhase`で、
/// 実測値と以前の誤りの経緯は`isWheelOriginated`のコメントにある。ビューアのページ一覧も同じ部品を使う。
///
/// ■ 横方向は素通しする
/// ⇧を押しながらのホイール・チルトホイールは`deltaX`に載って届く。こちらは縦しか面倒を見ない
/// ので、横が載っているイベントはAppKitの標準の処理へ渡す(横を取りこぼさないため)。
enum HomeWheelScroll {
    /// このスクロールイベントが、トラックパッド(や Magic Mouse の指でなぞる操作)ではなく物理マウスホイールのノッチによるものか。
    ///
    /// 判定は`phase`/`momentumPhase`で行う(ViewerView.applyLifecycleHandlersの`isTrackpadOriginated`と同じ式)。指でなぞる操作だけが
    /// phaseを伴い、ホイールのノッチは解像度に関わらず常に空になる。
    ///
    /// バグ修正(ユーザー報告): ページ一覧は当初`!event.hasPreciseScrollingDeltas`で見ていて、「ホイール1ノッチのスクロール行数」が
    /// 一度も適用されていなかった。高解像度スクロールに対応した最近のマウス(報告者の環境はLogitech MX Anywhere 3S)は、
    /// 物理ホイールであっても`hasPreciseScrollingDeltas == true`で届くためである。統合ログで実測した1ノッチぶんの値:
    ///
    ///     precise=YES phase=0 momentum=0 scrollingDeltaY=-13.0 deltaY=-1.0
    static func isWheelOriginated(_ event: NSEvent) -> Bool {
        event.phase.isEmpty && event.momentumPhase.isEmpty
    }

    /// ホイールのノッチぶんだけ`scrollView`を動かす。動かしたらtrue(呼び出し側は標準の処理へ
    /// 渡さない ―― 渡すと二重になって設定した量の何倍も動く)。
    ///
    /// - Parameter distance: 1ノッチで動かす距離(pt)。0以下なら何もしない(= 標準の挙動のまま)。
    static func apply(_ event: NSEvent, to scrollView: NSScrollView?, distancePerNotch distance: CGFloat) -> Bool {
        guard distance > 0, isWheelOriginated(event), event.deltaY != 0, event.deltaX == 0 else { return false }
        // 見出しのある一覧(NSTableView / NSOutlineView)は、クリップビューの上の余白(contentInsets)に見出しが載り、一番上の
        // 位置が y = −見出しの高さになる(実測: 見出し 28pt で origin.y = −28)。`ScrollViewBounds` は 0 から数えるので、一番上で
        // 上へ回すと 1 行目が見出しの下へ隠れ、ホイールでは一番上へ戻れなかった(2026-09-23 の 3 回目の監査の低)。余白の
        // ある上下反転の一覧は、余白ぶんを含めて動かす。
        if let scrollView, let documentView = scrollView.documentView, documentView.isFlipped {
            let clip = scrollView.contentView
            let insets = clip.contentInsets
            if insets.top != 0 || insets.bottom != 0 {
                let minY = -insets.top
                let maxY = max(documentView.frame.height - clip.bounds.height + insets.bottom, minY)
                let y = (minY...maxY).clamping(clip.bounds.origin.y - event.deltaY * distance)
                clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: y))
                scrollView.reflectScrolledClipView(clip)
                return true
            }
        }
        guard let bounds = ScrollViewBounds(scrollView) else { return false }
        var position = bounds.position
        // ノッチ数は`scrollingDeltaY`ではなく`deltaY`から取る。`scrollingDeltaY`の単位は機器によって変わり(従来のホイールは
        // 「行」、高解像度ホイールは「ポイント」)、行の高さを掛けると1ノッチで13行ぶん飛ぶ。`deltaY`はどちらでも1ノッチ=±1。
        // 符号: deltaYは「ナチュラルなスクロール」を反映済みで、上へ回すと正。positionは下へ
        // 進むほど増える向きなので反転させる。速く回したときにAppKitがまとめてくる複数ノッチ分
        // (実測で-3〜-6)は、そのまま掛けて加速を活かす。
        position.y -= event.deltaY * distance
        // アニメーションは付けない(「1ノッチ = N行」をそのまま目に見える動きにするため。
        // 可動範囲へのクランプはscroll(to:)が行う)。
        bounds.scroll(to: position)
        return true
    }
}

extension NSScrollView {
    /// 一覧を入れる、地も枠も描かないスクロールビュー。
    convenience init(document: NSView, scrollsHorizontally: Bool = false) {
        self.init()
        documentView = document
        hasVerticalScroller = true
        hasHorizontalScroller = scrollsHorizontally
        autohidesScrollers = true
        drawsBackground = false
        borderType = .noBorder
    }
}

/// `scrollWheel`を自前で扱う`NSScrollView`。ホーム画面のAppKitの一覧
/// (ファイルブラウザのリスト・フォルダツリー・アイコン表示、スマートライブラリのリスト)が使う。
///
/// 1ノッチぶんの距離は値で持つ(閉包にしない)。`NSViewRepresentable`の`updateNSView`が毎回
/// 入れ直すので、設定を動かせばその場で効き、**閉包がビューを捕まえてリークする心配も無い**
/// (.claude/rules/windows-and-leaks.md)。
final class HomeWheelScrollView: NSScrollView {
    /// ホイール1ノッチで動かす距離(pt)。0以下ならAppKitの標準の挙動。
    var wheelStepDistance: CGFloat = 0
    /// 戻す途中の位置(`restoreScrollOrigin`)。nil なら戻すものは無い。
    fileprivate(set) var pendingRestoreOrigin: CGPoint?
    /// 戻しの世代(新しく戻し始めた・戻し終えたら、古い試し直しを捨てる)。
    fileprivate var restoreSerial = 0
    /// 戻し終えたら(届かず諦めたときも)1 度だけ呼ぶ(`restoreScrollOrigin(_:then:)`)。新しく戻し始めたら捨てる。
    fileprivate var restoreCompletion: (() -> Void)?

    /// 中央に保つ行(`centerWhenLaidOut`)。
    private var pendingCenterRect: (() -> NSRect?)?
    /// 寄せたときの、見える枠と中身の大きさ。nil はまだ寄せていない。
    private var centeredSizes: [NSSize]?
    private var isCentering = false
    /// 中身の大きさの変化の知らせ(`centerWhenLaidOut` の間だけ)。
    private var documentSizeObserver: AnyCancellable?
    private let centerRequest = CoalescedWork()

    /// 枠が変わったら、戻す途中の位置を次のレイアウトで試す(`restoreScrollOrigin` の「最初のフレームより前に戻す」)。
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if pendingRestoreOrigin != nil || pendingCenterRect != nil { needsLayout = true }
    }

    /// レイアウトの中(描く前)で、中身を並べさせてから戻す。ここで届けば、作り直した一覧は最初のフレームから控えの位置で描かれる。
    override func layout() {
        super.layout()
        if pendingCenterRect != nil {
            documentView?.layoutSubtreeIfNeeded()
            applyPendingCenter()
        }
        guard pendingRestoreOrigin != nil, let documentView else { return }
        documentView.layoutSubtreeIfNeeded()
        applyPendingRestoreOrigin(isFinalAttempt: false)
    }

    /// 1ノッチ = 設定の行数ぶん(行の高さ + 行間)。行の高さは`rowSizeStyle`に従ってAppKitが決めることがあるので、表から読む。
    func setWheelStep(rows: Double) {
        guard let table = documentView as? NSTableView else { return }
        wheelStepDistance = (table.rowHeight + table.intercellSpacing.height) * CGFloat(rows)
    }

    override func scrollWheel(with event: NSEvent) {
        // 利用者が動かしたら、中央に保つのはやめる。
        stopCentering()
        if HomeWheelScroll.apply(event, to: self, distancePerNotch: wheelStepDistance) { return }
        super.scrollWheel(with: event)
    }

    /// 作り直した直後の一覧で、行(`rect`。中身の座標。まだ測れなければ nil)を見せる: 見えていなければ縦の中央へ寄せ、一覧や中身の
    /// 大きさが変わるたびに寄せ直す(2026-11-29 の実機: 作った直後の一覧は途中の大きさで測られ、寄せた後に一覧が伸びて、行が下のほうに
    /// 残っていた。行の高さ・中身の高さも後から決まり、それはこの枠のレイアウトを呼ばないことがある)。最初に測ったとき見えていれば
    /// 何もしない。
    ///
    /// やめるのは、大きさが同じまま位置が動いた(ホイール・つまみ・キー。`reflectScrolledClipView`)か、`stopCentering` を呼ばれたとき
    /// (選択・一覧の中身が変わった)。時間では決めない。
    func centerWhenLaidOut(_ rect: @escaping () -> NSRect?) {
        stopCentering()
        pendingCenterRect = rect
        documentSizeObserver = NotificationCenter.default.onMain(NSView.frameDidChangeNotification, object: documentView) { [weak self] _ in
            // 知らせは中身のレイアウトの途中で届くので、その場では測らない。
            self?.centerRequest.schedule { [weak self] in
                guard let self, pendingCenterRect != nil else { return }
                documentView?.layoutSubtreeIfNeeded()
                applyPendingCenter()
            }
        }
        needsLayout = true
        applyPendingCenter()
    }

    private var sizesForCentering: [NSSize] { [contentView.bounds.size, documentView?.frame.size ?? .zero] }

    private func applyPendingCenter() {
        guard contentView.bounds.height > 0, window != nil, let rect = pendingCenterRect?() else { return }
        if centeredSizes == nil {
            let clip = contentView
            let top = clip.bounds.minY + clip.contentInsets.top
            let bottom = clip.bounds.maxY - clip.contentInsets.bottom
            guard rect.minY < top - 0.5 || rect.maxY > bottom + 0.5 else { return stopCentering() }
        }
        isCentering = true
        scrollToCenterVertically(rect)
        isCentering = false
        centeredSizes = sizesForCentering
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        if !isCentering, let centeredSizes, centeredSizes == sizesForCentering { stopCentering() }
    }

    /// 行を中央に保つのをやめる。
    func stopCentering() {
        pendingCenterRect = nil
        centeredSizes = nil
        documentSizeObserver = nil
    }
}

extension View {
    /// SwiftUIのグリッド(ライブラリのコレクション一覧・コレクションの中・スマートライブラリ・ビューアのページ一覧)で、
    /// 物理マウスホイール1ノッチぶんのスクロール量を設定に従わせる。
    ///
    /// `NSScrollView`を自分で作れないので、`welcomeGridPinch`と同じくNSEventのローカルモニタで
    /// 受ける(ポインタの下にあるのがこのグリッドかをヒットテストで見る理由も、あちらと同じ)。
    ///
    /// - Parameters:
    ///   - scrollBox: グリッドの`NSScrollView`の入れ物(`ScrollViewAccessor`が入れる)。
    ///   - distancePerNotch: 1ノッチで動かす距離(pt)。0以下なら標準の挙動のまま。
    ///     **閉包ではなく値で渡す** ―― モニタは最初に現れたときの1回だけ取り付けるので、閉包にすると
    ///     グリッドの大きさや設定が変わっても古い値のままになる。また、閉包が`View`の値(= その先の
    ///     `SwiftData`のモデルや状態)を捕まえると、モニタの取り外しに一度でも失敗しただけで
    ///     プロセスの生存期間ずっと解放されない(ページ一覧なら、本ごとのPageLoaderと画像キャッシュまで)。
    ///     値なら、`body`が組み直されるたびに小さな箱へ入れ直すだけで済む。
    func homeGridWheelScroll(scrollBox: ScrollGeometryBox, distancePerNotch: CGFloat) -> some View {
        modifier(HomeGridWheelScroll(scrollBox: scrollBox, distancePerNotch: distancePerNotch))
    }
}

/// `homeGridWheelScroll`の実体(`WelcomeGridPinch`と同じ作り)。
private struct HomeGridWheelScroll: ViewModifier {
    let scrollBox: ScrollGeometryBox
    let distancePerNotch: CGFloat

    @State private var monitor = WheelMonitor()

    func body(content: Content) -> some View {
        // 値の入れ直しは`body`のたび(モニタの取り付けは最初の1回だけ)。`@State`を書くわけではないので
        // 「更新の最中に状態を変えた」警告にはならない。
        monitor.distance = distancePerNotch
        return content
            .onAppear { monitor.install(scrollBox: scrollBox) }
            .onDisappear { monitor.remove() }
    }
}

/// NSEventモニタの持ち主(`WelcomeGridPinch`の`MagnifyMonitor`と同じ理由で、モディファイアとは
/// 別の小さな箱に分けてある)。**`View`の値は一切持たない**。
@MainActor
private final class WheelMonitor {
    /// ホイール1ノッチで動かす距離(pt)。モディファイアの`body`が毎回入れ直す。
    var distance: CGFloat = 0
    private let monitor = EventMonitor()

    func install(scrollBox: ScrollGeometryBox) {
        monitor.install(matching: .scrollWheel) { [weak self, weak scrollBox] event in
            // トラックパッドの細かい出来事や横のホイールは、ヒットテストの前に素通しする(アプリ中のスクロールの出来事ごとに
            // hitTest を走らせない。2026-09-23 の 3 回目の監査の低)。
            guard let self, self.distance > 0, HomeWheelScroll.isWheelOriginated(event), event.deltaY != 0, event.deltaX == 0,
                  let scrollView = scrollBox?.scrollView, EventMonitor.isEvent(event, over: scrollView)
            else { return event }
            // 自前で動かしたらイベントは流さない(流すとAppKitの標準の処理と二重になり、
            // 設定した量の何倍も動く)。
            return HomeWheelScroll.apply(event, to: scrollView, distancePerNotch: distance) ? nil : event
        }
    }

    func remove() {
        monitor.remove()
    }
}

extension HomeWheelScrollView {
    /// 作り直した一覧を、前の一覧のスクロール位置(クリップビューの bounds の原点)へ戻す(`FileBrowserState.savedScrollOrigins`)。
    ///
    /// 作った直後は大きさが決まっていない(SwiftUI が枠を与え、表・格子が中身を並べるのはその後)ので、中身がその位置まで
    /// 届くようになったら戻す(届かなければ ―― 項目が減った ―― 届く所まで)。位置はクリップビューの制約
    /// (`constrainBoundsRect`。見出しの上の余白を含む)に通してから動かす。
    ///
    /// ■ 最初のフレームより前に戻す(2026-09-27、表示の切り替えの監査)
    /// 以前は `DispatchQueue.main.async` で次のランループから試していたので、作り直した一覧は少なくとも 1 フレーム先頭で
    /// 描かれ、それから控えの位置へ跳んでいた。いまは
    /// - SwiftUI が枠を与えた後の**レイアウトの中**(`layout()`。描く前に必ず通る)で中身を並べさせてから試し、届けばその場で戻す
    /// - 届かないうちは一覧を**透明にしておき**(`alphaValue`)、戻せたら見せる(先頭を見せてから跳ぶのを見せない)
    /// - レイアウトで届かなかったとき(中身が後から来る)のために、今までどおりランループを跨いで試し直す(長くて
    ///   `remainingAttempts` 回。尽きたら届く所まで動かして見せる)
    ///
    /// - Parameter completion: 戻し終えたら(届かず届く所まで動かしたときも)1 度だけ呼ぶ。戻す前に次の戻しが始まった・取り消した
    ///   (`cancelRestore`)なら呼ばない。**次の周回で呼び、呼び終えるまで透明のまま**(戻し終えるのはレイアウトの最中のことがあり、
    ///   そこで中身を並べ直してスクロールすると、進行中のレイアウトと食い合う ―― レビュー 2026-11-29)。ビューが持つので、Coordinator
    ///   などは弱く捕まえる。
    func restoreScrollOrigin(_ origin: CGPoint, remainingAttempts: Int = 20, then completion: (() -> Void)? = nil) {
        restoreSerial &+= 1
        pendingRestoreOrigin = origin
        restoreCompletion = completion
        alphaValue = 0
        if applyPendingRestoreOrigin(isFinalAttempt: false) { return }
        // 枠が与えられたら `layout()` が呼ばれるようにする(setFrameSize の上書きも同じ)。
        needsLayout = true
        retryRestore(serial: restoreSerial, remainingAttempts: remainingAttempts)
    }

    /// 戻す途中なら戻す先、そうでなければ今の位置。捨てる一覧の位置を控える側が使う(戻し終える前に捨てられたとき、
    /// 先頭を控えにして控えを失わないため)。
    var scrollOriginForSaving: CGPoint {
        pendingRestoreOrigin ?? contentView.bounds.origin
    }

    private func retryRestore(serial: Int, remainingAttempts: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.restoreSerial == serial, self.pendingRestoreOrigin != nil else { return }
            // 今の大きさで中身を並べ終えてから測る(アイコン表示は幅で段数が変わる。古い幅の高さで測ると、並べ直したあとに
            // 位置がずれる)。
            self.layoutSubtreeIfNeeded()
            if self.applyPendingRestoreOrigin(isFinalAttempt: remainingAttempts <= 0) { return }
            self.retryRestore(serial: serial, remainingAttempts: remainingAttempts - 1)
        }
    }

    /// 戻す途中の位置へ、中身が届いていれば動かして見せる。動かした(または諦めて見せた)ら true。
    /// - Parameter isFinalAttempt: 届かなくても届く所まで動かして終える。
    @discardableResult
    func applyPendingRestoreOrigin(isFinalAttempt: Bool) -> Bool {
        guard let origin = pendingRestoreOrigin else { return true }
        guard documentView != nil else {
            if isFinalAttempt { finishRestore() }
            return isFinalAttempt
        }
        let clip = contentView
        guard clip.bounds.height > 0 else {
            if isFinalAttempt { finishRestore() }
            return isFinalAttempt
        }
        let target = constrained(origin)
        let reaches = abs(target.y - origin.y) < 0.5 && abs(target.x - origin.x) < 0.5
        guard reaches || isFinalAttempt else { return false }
        clip.scroll(to: target)
        reflectScrolledClipView(clip)
        finishRestore()
        return true
    }

    private func finishRestore() {
        pendingRestoreOrigin = nil
        restoreSerial &+= 1
        guard let completion = restoreCompletion else {
            alphaValue = 1
            return
        }
        restoreCompletion = nil
        let serial = restoreSerial
        DispatchQueue.main.async { [weak self] in
            // 間に次の戻しが始まった・取り消された(どちらも世代が進む)なら、見せるのもそちらに任せる。
            guard let self, self.restoreSerial == serial else { return }
            completion()
            self.alphaValue = 1
        }
    }

    /// 戻す途中なら取りやめて見せる(表示するフォルダが変わった ―― 前のフォルダの位置を次のフォルダの一覧へ当てない。レビュー 2026-11-29)。
    /// 戻し終えた後の後始末(`restoreScrollOrigin(_:then:)` の completion)もまだなら捨てる。
    func cancelRestore() {
        guard pendingRestoreOrigin != nil || alphaValue < 1 else { return }
        pendingRestoreOrigin = nil
        restoreCompletion = nil
        restoreSerial &+= 1
        alphaValue = 1
    }
}

extension NSScrollView {
    /// 中身の座標の `rect` が縦に見えきっていれば何もせず、見えていなければその中央が見える範囲の縦の中央に来るよう動かす
    /// (`FileBrowserRequests.ScrollPlacement.centeredIfHidden`)。見える範囲は、クリップビューの上下の余白(リスト表示の見出し)を除いた所。
    /// 上下反転の中身(NSTableView・NSCollectionView)だけを扱う。
    func scrollToCenterVerticallyIfHidden(_ rect: NSRect) {
        guard let documentView, documentView.isFlipped else { return }
        let clip = contentView
        let insets = clip.contentInsets
        let visibleTop = clip.bounds.minY + insets.top
        let visibleHeight = clip.bounds.height - insets.top - insets.bottom
        guard visibleHeight > 0 else { return }
        if rect.minY >= visibleTop - 0.5, rect.maxY <= visibleTop + visibleHeight + 0.5 { return }
        scrollToCenterVertically(rect)
    }

    /// `rect` の中央が見える範囲の縦の中央に来るよう動かす(届く所まで)。見えているかは見ない。
    func scrollToCenterVertically(_ rect: NSRect) {
        guard let documentView, documentView.isFlipped else { return }
        let clip = contentView
        let insets = clip.contentInsets
        let visibleHeight = clip.bounds.height - insets.top - insets.bottom
        guard visibleHeight > 0 else { return }
        scrollConstrained(toY: rect.midY - visibleHeight / 2 - insets.top)
    }

    /// クリップビューの原点を `y` へ(届く所まで)。
    func scrollConstrained(toY y: CGFloat) {
        contentView.scroll(to: constrained(CGPoint(x: contentView.bounds.origin.x, y: y)))
        reflectScrolledClipView(contentView)
    }

    /// クリップビューの制約(見出しの上の余白を含む)に通した原点。
    func constrained(_ origin: CGPoint) -> CGPoint {
        contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin
    }
}
