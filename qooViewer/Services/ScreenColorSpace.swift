import AppKit
import Combine
import Synchronization

/// 画面に出す絵を合わせる色空間 = 手前のウインドウがある画面のもの(`PagePixelBuffer.matchScreen`)。
///
/// 絵を頼む側に画面を渡させない: 引数にすると、渡し忘れた経路の絵だけが、画面に出すたびに CoreAnimation に複製を作られて変換される
/// (2026-12-22 までは、カラーの絵がすべてそうだった)。別の画面に出た絵は、これまでどおり CoreAnimation が変換する。
nonisolated enum ScreenColorSpace {
    private static let stored = Mutex<CGColorSpace?>(nil)
    @MainActor private static var observers: [AnyCancellable] = []

    /// どのスレッドからも読める。`follow()` を呼ぶまでは nil(元の色のまま)。テストは呼ばないので、結果が画面に左右されない。
    static var current: CGColorSpace? { stored.withLock { $0 } }

    /// 画面・手前のウインドウが変わるたびに読み直す。起動時に 1 度呼ぶ。
    @MainActor static func follow() {
        read()
        observers = [
            NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification,
            NSApplication.didChangeScreenParametersNotification, NSScreen.colorSpaceDidChangeNotification,
        ].map { name in NotificationCenter.default.onMain(name) { _ in read() } }
    }

    @MainActor private static func read() {
        let space = NSScreen.main?.colorSpace?.cgColorSpace
        stored.withLock { $0 = space }
    }
}
