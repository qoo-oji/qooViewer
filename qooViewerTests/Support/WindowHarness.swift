import AppKit
import SwiftUI
import Testing

@testable import qooViewer

/// 本物の画面を透明なウインドウの中に丸ごと組み立てて、出ているものを読み、ボタンを押す(2026-12-28。docs/02「画面を組み立てる試験」)。
///
/// 部品ごとの試験は、画面が部品をどう使うかを見ない。画面の側の条件を 1 つ間違えて StackNest の本でサイドパネルの下段が出なくなったとき、
/// 部品の試験はすべて通った。ここでは本物の `ContentView`(`openBookWindow`)か、道具のウインドウの中身(`show`)を載せる。
///
/// 読むのはアクセシビリティ(読み上げ)の木。SwiftUI は読み上げの問い合わせがアプリに届くまで木を作らないので、先に OS の口
/// (`AXUIElement`。相手が自分なので許可は要らない)で一度尋ね、中身は自分のプロセスの中のものを直にたどる。中身まで OS の口で読むと、
/// 画面がロックされている間はウインドウの識別子が伏せられて何も読めない(実測)。必ずメインで読む。
///
/// 保存先・設定・知らせの箱は `AppStoresHarness` のもの。表示言語は英語。**必ず `close()` すること**。
@MainActor
final class WindowHarness {
    let app: AppStoresHarness
    let window: NSWindow
    /// 本のウインドウ(`openBookWindow`)の状態。道具のウインドウでは使わない。
    private(set) var state: AppState!
    /// 主ウインドウの役を取らせない(主ウインドウは位置をアプリの設定に書く)。
    private let primary = AppState(isPrivateWindow: false)

    var stores: AppStores { app.stores }
    var preferences: AppPreferences { app.stores.preferences }

    init(label: String = "window", size: NSSize = NSSize(width: 1300, height: 900)) throws {
        app = try AppStoresHarness(label: label)
        window = TestWindows.window(size: size, styleMask: [.titled, .closable, .resizable])
        app.stores.preferences.displayLanguage = .english
        app.stores.launchCoordinator.primaryAppState = primary
    }

    /// 本のウインドウを載せる。
    static func openBookWindow(
        label: String = "window", isPrivate: Bool = false, size: NSSize = NSSize(width: 1300, height: 900),
        configure: (AppStoresHarness) throws -> Void = { _ in }
    ) async throws -> WindowHarness {
        let harness = try WindowHarness(label: label, size: size)
        try configure(harness.app)
        harness.show(ContentView(isPrivateWindow: isPrivate, defaults: harness.app.defaults))
        let coordinator = harness.stores.launchCoordinator
        try #require(await eventuallyHere { !coordinator.allOpenAppStates.isEmpty })
        harness.state = coordinator.allOpenAppStates.first
        return harness
    }

    func show(_ content: some View, locale: String = "en") {
        let size = window.contentLayoutRect.size
        window.contentView = NSHostingView(rootView: content.appEnvironment(app.stores, locale: Locale(identifier: locale)))
        window.setContentSize(size)
        TestWindows.show(window)
    }

    func close() {
        window.close()
        // ツールバーの項目は、ウインドウを閉じても中身(ボタンの閉包)を持ち続け、画面とストアが解放されない(実測 2027-01-01)。
        window.toolbar = nil
        window.contentView = nil
        app.close()
    }

    /// 本を開き、最初の見開きが出るまで待つ。
    func open(_ url: URL) async throws {
        state.opening.open(request: BookOpenRequest(url))
        let place = PlaceKey(url)
        try #require(await eventuallyHere {
            self.state.currentBook.map { PlaceKey($0.sourceURL) == place } == true && self.state.viewer != nil
                && self.state.currentBookPages.contains { self.state.currentVisiblePageSortKeys.contains($0.sortKey) }
        }, "本が開かなかった: \(state.errorMessage ?? "")")
    }

    /// いちばん広い一覧(ホームのグリッド)。
    var largestScrollView: NSScrollView? {
        views(NSScrollView.self).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// 画面の中の、その型の AppKit のビュー(上から)。
    func views<V: NSView>(_ type: V.Type) -> [V] {
        func all(in view: NSView) -> [V] { [view as? V].compactMap(\.self) + view.subviews.flatMap(all) }
        return window.contentView.map(all) ?? []
    }

    // MARK: - 出ているもの

    struct Element {
        let role: String
        let text: String
        let isEnabled: Bool
        let frame: CGRect
        fileprivate let element: NSObject
    }

    /// いま出ているもの(上から順)。
    func screen() -> [Element] { AccessibilityTree.elements(in: window) }

    /// ビュー 1 つの中の文字(一覧の行など)。
    func texts(in view: NSView) -> [String] { AccessibilityTree.elements(in: view).texts }

    /// 条件に合う画面になるまで待つ。合わなければ、最後に見た画面を添えて失敗にする。
    @discardableResult
    func waitForScreen(
        _ expectation: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: ([Element]) -> Bool
    ) async throws -> [Element] {
        var last: [Element] = []
        let isMet = await eventuallyHere {
            last = self.screen()
            return condition(last)
        }
        try #require(isMet, "\(expectation)\n出ていたもの: \(last.map { "\($0.role)「\($0.text)」" })", sourceLocation: sourceLocation)
        return last
    }

    /// `texts` がすべて出るまで待つ。
    @discardableResult
    func waitForTexts(_ texts: String..., sourceLocation: SourceLocation = #_sourceLocation) async throws -> [Element] {
        try await waitForScreen("\(texts) が出ない", sourceLocation: sourceLocation) { screen in
            texts.allSatisfy { text in screen.contains { $0.text == text } }
        }
    }

    /// 名前が `label` のボタンを(押せるようになるまで待って)押す。スイッチ(`NSSwitch`)は、読み上げからは押せない ―― `views` で取って押す。
    func press(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let screen = try await waitForScreen("「\(label)」を押せない", sourceLocation: sourceLocation) { screen in
            screen.contains { $0.isButton && $0.text == label && $0.isEnabled }
        }
        let button = try #require(screen.first { $0.isButton && $0.text == label && $0.isEnabled }, sourceLocation: sourceLocation)
        try #require(button.element.responds(to: #selector(NSView.accessibilityPerformPress)), "「\(label)」を押せない", sourceLocation: sourceLocation)
        button.element.perform(#selector(NSView.accessibilityPerformPress))
    }

    /// 欄に焦点を入れ、中身を `text` に打ち替える(焦点は入ったまま)。返すのは打っているエディタ。
    @discardableResult
    func type(_ text: String, into field: NSTextField) throws -> NSTextView {
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        return editor
    }
}

@MainActor
extension WindowHarness.Element {
    var isButton: Bool { [kAXButtonRole, kAXMenuButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole].contains(role) }
}

@MainActor
extension [WindowHarness.Element] {
    func buttonCount(_ label: String) -> Int { count { $0.isButton && $0.text == label } }
    var texts: [String] { map(\.text) }
    func button(_ label: String) -> Element? { first { $0.isButton && $0.text == label } }
}

@MainActor
private enum AccessibilityTree {
    static func elements(in root: NSObject) -> [WindowHarness.Element] {
        // 読み上げの問い合わせが一度アプリに届くまで、SwiftUI は木を作らない。
        var windows: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows)
        var found: [WindowHarness.Element] = []
        walk(root, into: &found, depth: 0)
        return found
    }

    /// 読み上げの口の値。AppKit のビュー・セル・SwiftUI の節は `accessibility…` で、表の行と列の代理だけは以前の口(属性の名前)で答える。
    private static func value(_ name: String, _ attribute: String, of element: NSObject) -> Any? {
        if element.responds(to: NSSelectorFromString(name)) { return element.value(forKey: name) }
        let old = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: old) ? element.perform(old, with: attribute)?.takeUnretainedValue() : nil
    }

    private static func walk(_ element: NSObject, into found: inout [WindowHarness.Element], depth: Int) {
        guard depth < 60 else { return }
        let texts = [
            ("accessibilityLabel", kAXDescriptionAttribute), ("accessibilityTitle", kAXTitleAttribute), ("accessibilityValue", kAXValueAttribute),
        ].lazy.compactMap { value($0, $1, of: element) as? String }
        found.append(.init(
            role: value("accessibilityRole", kAXRoleAttribute, of: element) as? String ?? "", text: texts.first { !$0.isEmpty } ?? "",
            isEnabled: value("isAccessibilityEnabled", kAXEnabledAttribute, of: element) as? Bool ?? false,
            frame: value("accessibilityFrame", "AXFrame", of: element) as? NSRect ?? .zero, element: element
        ))
        for child in value("accessibilityChildren", kAXChildrenAttribute, of: element) as? [NSObject] ?? [] {
            walk(child, into: &found, depth: depth + 1)
        }
    }
}
