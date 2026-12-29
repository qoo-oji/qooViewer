import AppKit
import SwiftUI

/// トラックパッドの左右フリックとマウスのサイドボタンで、ファイルブラウザの「戻る」「進む」を行う(ユーザー要望 2026-09-21)。
/// 何をどちら向きに読むかは FileBrowserNavigationGesture.swift。ファイルブラウザのペインに 1 つ付ける。
///
/// 操作は一覧のキー(⌘[ / ⌘])と同じ口(`FileBrowserEditResponding`)へ渡すので、戻り先が無いときは何も起きない。
struct FileBrowserNavigationGestures: ViewModifier {
    let appState: AppState
    let actions: FileBrowserActions

    @State private var monitor = FileBrowserNavigationGestureMonitor()

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.install(appState: appState, actions: actions) }
            .onDisappear { monitor.remove() }
    }
}

/// NSEventモニタの持ち主(モディファイアに直に持たせない理由は WelcomeGridPinch の MagnifyMonitor と同じ)。
///
/// ■ 受け取る範囲は「このウインドウ」
/// ローカルモニタにはアプリ全体のイベントが届くので、宛先が自分のウインドウのものだけを見る(タブは別の NSWindow)。
/// ペインが出ている間だけ取り付けてあるので、同じウインドウで本を開いている間や本棚の間は働かない。シートが出ている間も
/// 働かない(確認のシートの後ろでフォルダが変わらないように)。ウインドウの中での位置は問わない ―― Finder と同じく、
/// ツリーの上でも操作列の上でも効く。
///
/// ■ イベントは消費しない
/// 一覧のスクロールや、ほかのモニタ(FileBrowserNameClickRename の押し下げの監視)をそのまま働かせる。例外は、移動を
/// 起こしたフリックの**慣性のぶん**だけ ―― 通すと、移った先の一覧が勢いで横へ流れる。
@MainActor
final class FileBrowserNavigationGestureMonitor {
    private let monitor = EventMonitor()
    private var tracker = FileBrowserSwipeTracker()
    /// 移動を起こしたフリックの慣性を捨てている最中か。
    private var isSwallowingMomentum = false
    /// 押し下げを自分のウインドウで見たサイドボタン(離したときに同じボタンなら移動する)。
    private var pressedButton: Int?

    func install(appState: AppState, actions: FileBrowserActions) {
        monitor.install(matching: [.scrollWheel, .swipe, .otherMouseDown, .otherMouseUp]) { [weak self, weak appState, weak actions] event in
            guard let self, let window = appState?.hostWindow, event.window === window,
                  window.attachedSheet == nil
            else { return event }
            switch event.type {
            case .scrollWheel:
                if !event.phase.isEmpty { self.isSwallowingMomentum = false }
                if self.isSwallowingMomentum, !event.momentumPhase.isEmpty {
                    if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                        self.isSwallowingMomentum = false
                    }
                    return nil
                }
                let command = self.tracker.feed(
                    phase: event.phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                    horizontalRoom: {
                        // ポインタの下の一覧が、いま左・右へまだスクロールできるか(FileBrowserSwipeTracker のコメント)。
                        let horizontalRoom: (towardLeft: Bool, towardRight: Bool)
                        let locationInWindow = event.locationInWindow
                        var view = window.contentView?.hitTest(locationInWindow)
                        while let current = view, !(current is NSScrollView) { view = current.superview }
                        if let scrollView = view as? NSScrollView, let document = scrollView.documentView {
                            let visible = scrollView.documentVisibleRect
                            // 0.5pt 未満の端数は「端にいる」とみなす。
                            horizontalRoom = (visible.minX > document.bounds.minX + 0.5, visible.maxX < document.bounds.maxX - 0.5)
                        } else {
                            horizontalRoom = (false, false)
                        }
                        return horizontalRoom
                    }
                )
                if let command, actions?.canPerform(command) == true {
                    actions?.perform(command)
                    self.isSwallowingMomentum = true
                }
            case .swipe:
                // 「ページ間をスワイプ」が3本指/4本指のときの専用イベント。1 回のスワイプにつき 1 個届く。
                if let command = FileBrowserNavigationGesture.command(forSwipeDeltaX: event.deltaX) {
                    actions?.perform(command)
                }
            case .otherMouseDown:
                self.pressedButton = event.buttonNumber
            case .otherMouseUp:
                defer { self.pressedButton = nil }
                if self.pressedButton == event.buttonNumber,
                   let command = FileBrowserNavigationGesture.command(forMouseButton: event.buttonNumber) {
                    actions?.perform(command)
                }
            default:
                break
            }
            return event
        }
    }

    func remove() {
        guard monitor.isInstalled else { return }
        monitor.remove()
        tracker = FileBrowserSwipeTracker()
        isSwallowingMomentum = false
        pressedButton = nil
    }
}
