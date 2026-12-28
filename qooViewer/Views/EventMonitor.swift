import AppKit

extension NSEvent {
    /// いま押されている修飾キー。**処理中のマウスのイベントがあれば、そのイベントのものを読む。** `modifierFlags`(キーボードの今の
    /// 状態)は、ボタンを離した直後に ⌥ も離されていると、離した瞬間のイベントを処理している間にもう ⌥ なしを返した(ドロップが同じ
    /// フォルダへの移動 = 何もしない、に化けた。実機 2026-09-13)。合成したイベントの修飾キーも、そちらには現れない。
    static var modifiersOfCurrentMouseEvent: ModifierFlags {
        let mouseTypes: Set<EventType> = [.leftMouseDragged, .leftMouseUp, .leftMouseDown]
        return NSApp.currentEvent.flatMap { mouseTypes.contains($0.type) ? $0.modifierFlags : nil } ?? modifierFlags
    }
}

/// NSEvent のモニタ 1 つの持ち主(取り付け・取り外し・手放されたときの取り外し)。ホームのホイールとピンチ・⌘= の見張り・
/// ファイルブラウザの戻る/進むの手振り・名前をクリックして変える予約・欄の外のクリック・ビューアとページ一覧・サイドパネルのホバー・
/// 編集ウインドウのダブルクリックが、同じ「token を持ち、二重に付けず、外し、deinit でも外す」をそれぞれ写していたものをまとめた(2026-12-18。
/// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B30)。
///
/// `.onDisappear`はウインドウを閉じたときに必ず来るとは限らない。取り外し損ねても、持ち主が解放されれば外れる。
@MainActor
final class EventMonitor {
    /// deinitから外すためにnonisolated(unsafe)。触るのはメインスレッドだけ。
    nonisolated(unsafe) private var token: Any?

    var isInstalled: Bool { token != nil }

    /// このアプリ宛ての出来事を見張る。付いていれば何もしない。
    func install(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler)
    }

    /// 他のアプリ宛ての出来事を見張る。付いていれば何もしない。
    func installGlobal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) {
        guard token == nil else { return }
        token = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler)
    }

    func remove() {
        guard let token else { return }
        NSEvent.removeMonitor(token)
        self.token = nil
    }

    deinit {
        if let token { NSEvent.removeMonitor(token) }
    }

    /// 出来事がこのスクロールビューの上で起きたか(同じウインドウで、上に重なっているものではなくこのビューにヒットテストが当たる。
    /// 矩形の内外ではなくヒットテストで見るのは、上に重なっているもの ―― ホバーで浮かせたサイドパネルなど ―― を横取りしないため)。
    static func isEvent(_ event: NSEvent, over scrollView: NSScrollView?) -> Bool {
        // hitTest(_:)は「そのビューのsuperviewの座標系」で点を受け取る。contentViewのsuperviewはウインドウのフレームビューなので、
        // event.locationInWindowをそのまま渡せる。
        guard let scrollView, let window = scrollView.window, event.window === window,
              let contentView = window.contentView,
              let hitView = contentView.hitTest(event.locationInWindow)
        else { return false }
        return hitView.isDescendant(of: scrollView)
    }
}
