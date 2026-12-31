import AppKit
import Combine

/// ディスプレイが消えている間、ウインドウの開け閉めの動き(AppKit が付けるもの)を止める(2026-12-31)。
///
/// 消えている間はこの動きが進まず、1 回ごとに GCD のスレッドを 1 本握ったまま終わらない(点くと数秒で戻る)。上限の 64 本まで溜まると、
/// GCD を使う仕事が進まない ―― 「開く」パネルが作れなくなり、テストのアプリが落ちた。スクリプトやほかのアプリから本を次々に開かれれば、
/// 利用者の留守中にも溜まる。
///
/// 止めるのは、出す命令(`orderFront`)より前でないと効かない。命令の後に届く `didUpdate`・`didBecomeKey` では遅い(実測)。新しい
/// ウインドウは、出る前に位置と大きさが決まるときの知らせで受ける(`BookWindowOpener` が置き場所を当てるのと同じ)。
@MainActor
final class SleepingDisplayWindowAnimations {
    private var observers: [AnyCancellable] = []
    private var placements: [AnyCancellable] = []
    /// 止めたウインドウと、元の設定。
    private var paused: [(window: WeakWindowBox, behavior: NSWindow.AnimationBehavior)] = []

    init(
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        isAsleep: Bool = CGDisplayIsAsleep(CGMainDisplayID()) != 0
    ) {
        observers = [
            workspaceCenter.onMain(NSWorkspace.screensDidSleepNotification) { [weak self] _ in self?.pause() },
            workspaceCenter.onMain(NSWorkspace.screensDidWakeNotification) { [weak self] _ in
                guard let self else { return }
                placements = []
                for (box, behavior) in paused { box.window?.animationBehavior = behavior }
                paused = []
            }
        ]
        if isAsleep { pause() }
    }

    private func pause() {
        NSApp.windows.forEach(pause)
        placements = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map { name in
            NotificationCenter.default.onMain(name) { [weak self] notification in
                (notification.object as? NSWindow).map { self?.pause($0) }
            }
        }
    }

    private func pause(_ window: NSWindow) {
        guard window.animationBehavior != .none else { return }
        paused.append((WeakWindowBox(window: window), window.animationBehavior))
        window.animationBehavior = .none
    }
}
